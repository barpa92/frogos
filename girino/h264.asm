; =============================================================================
;  Girino - h264.asm: decodificatore video H.264/AVC
;
;  Profili Constrained Baseline, Main e High, 8 bit, 4:2:0, immagini progressive
;  (fotogrammi; niente campi PAFF/MBAFF, FMO/ASO, fette SP/SI). Tradotto funzione per
;  funzione dal modello C tools/h264/h264c.c (stessi nomi e strutture: gli scostamenti
;  vengono da h264off.inc, generato da tools/h264/h264inc.py). Con -DIBRIDO le funzioni
;  sono globali e si collegano al posto di quelle del modello (tools/h264/ibrido.sh).
;
;  API (convenzione System V; i registri rbx, rbp, r12-r15 si conservano):
;    h264_new()                    -> rax = decodificatore (0 se manca memoria).
;                                     Tutta la memoria (stato, figure) e' sua (mmap).
;    h264_avcc(rdi dec, rsi p, rdx n) -> eax 0 / -1: legge un avcC (MP4: SPS, PPS e
;                                     lunghezza dei prefissi, poi usata da h264_decode
;                                     con flags bit 1).
;    h264_decode(rdi dec, rsi dati, rdx n, rcx pts, r8d flags) -> eax 0 / -1 (errore):
;                                     flags bit 0 = unita' di accesso completa (la figura
;                                     si chiude subito), bit 1 = NAL con prefisso di
;                                     lunghezza (avcC), altrimenti flusso Annex B (00 00 01).
;                                     Il pts accompagna la figura che comincia in questi dati.
;    h264_frame(rdi dec)           -> rax = figura pronta in ordine di uscita, o 0.
;                                     Resta valida fino alla prossima h264_decode/h264_flush.
;    h264_flush(rdi dec)           : fine del flusso; poi h264_frame restituisce le rimanenti.
;    h264_free(rdi dec)            : libera tutto.
;  Figura (scostamenti PIC_* di h264off.inc): PIC_Y, PIC_U, PIC_V puntatori ai piani gia'
;  spostati sul ritaglio; PIC_STRIDE (luma), PIC_CSTRIDE (croma); PIC_CROP_W, PIC_CROP_H
;  dimensioni mostrate; PIC_PTS il pts passato con i dati. I campi sono interi a 32 bit
;  (PIC_PTS 64).
; =============================================================================
bits 64
default rel
%include "h264off.inc"

%ifdef IBRIDO
%define FN(x) global x
%else
%define FN(x)
%endif

SL_P equ 0
SL_B equ 1
SL_I equ 2
SL_SP equ 3
SL_SI equ 4

section .rodata
%include "h264tab.inc"
align 4
cbf_base: dd 85, 89, 93, 97, 101
sig_base: dd 105, 120, 134, 149, 152, 402
last_base: dd 166, 181, 195, 210, 213, 417
abs_base: dd 227, 237, 247, 257, 266, 426

section .text

; =============================================================================
;  Lettore di bit (rbx = H). Il buffer ha 64 byte di zeri dopo la fine.
; =============================================================================
; rax = 64 bit dalla posizione corrente (cambia rcx)
br_peek:
    mov rcx, [rbx + H_BR + 8]
    mov rax, rcx
    shr rax, 3
    add rax, [rbx + H_BR]
    mov rax, [rax]
    bswap rax
    and ecx, 7
    shl rax, cl
    ret

; ecx = n (0..32) -> eax (cambia rcx, rdx)
rd_bits:
    test ecx, ecx
    jz .z
    mov edx, ecx
    call br_peek
    add [rbx + H_BR + 8], rdx
    mov ecx, 64
    sub ecx, edx
    shr rax, cl
    ret
.z:
    xor eax, eax
    ret

; eax = un bit (cambia rcx)
rd_bit:
    call br_peek
    inc qword [rbx + H_BR + 8]
    shr rax, 63
    ret

; eax = ue(v) (cambia rcx, rdx)
rd_ue:
    call br_peek
    bsr rdx, rax
    jz .err
    xor edx, 63                 ; zeri iniziali
    cmp edx, 31
    ja .err
    lea ecx, [rdx * 2 + 1]
    add [rbx + H_BR + 8], rcx
    neg ecx
    add ecx, 64
    shr rax, cl
    dec eax
    ret
.err:
    add qword [rbx + H_BR + 8], 32
    xor eax, eax
    ret

; eax = se(v) (cambia rcx, rdx)
rd_se:
    call rd_ue
    mov edx, eax
    shr eax, 1
    test edx, 1
    jz .neg
    inc eax
    ret
.neg:
    neg eax
    ret

; codice con tabella a zeri iniziali: rsi = tabella -> eax valore o -1 (cambia rcx, rdx)
vlc_read:
    call br_peek
    mov rdx, rax
    bsr rcx, rax
    jz .z
    xor ecx, 63
    cmp ecx, 15
    jbe .ok
.z:
    mov ecx, 15
.ok:
    shl rdx, cl
    shl rdx, 1
    shr rdx, 60
    shl ecx, 4
    add edx, ecx
    movzx ecx, byte [rsi + rdx * 2]
    test ecx, ecx
    jz .err
    add [rbx + H_BR + 8], rcx
    movzx eax, byte [rsi + rdx * 2 + 1]
    ret
.err:
    mov eax, -1
    ret

; =============================================================================
;  CABAC (9.3.3.2): rbx = H; cambiano rax, rcx, rdx, rsi, rdi
; =============================================================================
; esi = indice del contesto -> eax = bin
cabac_dec:
    movzx edi, byte [rbx + H_CTX + rsi]
    mov eax, [rbx + H_C_RANGE]
    mov edx, eax
    shr edx, 6
    and edx, 3
    mov ecx, edi
    shr ecx, 1
    lea edx, [rdx + rcx * 4]
    lea rcx, [ht_range_lps]
    movzx edx, byte [rcx + rdx]     ; rLPS
    sub eax, edx
    cmp [rbx + H_C_OFF], eax
    jae .lps
    mov [rbx + H_C_RANGE], eax
    mov ecx, edi
    shr ecx, 1
    lea rdx, [ht_trans_mps]
    movzx ecx, byte [rdx + rcx]
    and edi, 1
    lea ecx, [rcx * 2 + rdi]
    mov [rbx + H_CTX + rsi], cl
    cmp eax, 256
    jae .ret
    jmp .renorm
.lps:
    sub [rbx + H_C_OFF], eax
    mov eax, edx
    mov [rbx + H_C_RANGE], eax
    mov edx, edi
    shr edx, 1                      ; s
    lea rcx, [ht_trans_lps]
    movzx ecx, byte [rcx + rdx]
    shl ecx, 1
    and edi, 1                      ; mps
    xor edi, 1                      ; bin = !mps
    test edx, edx
    jnz .k
    or ecx, edi                     ; s = 0: mps si inverte (= bin)
    jmp .st
.k:
    mov edx, edi
    xor edx, 1
    or ecx, edx
.st:
    mov [rbx + H_CTX + rsi], cl
.renorm:
    bsr ecx, eax
    neg ecx
    add ecx, 8
    shl eax, cl
    mov [rbx + H_C_RANGE], eax
    shl dword [rbx + H_C_OFF], cl
    call rd_bits
    or [rbx + H_C_OFF], eax
.ret:
    mov eax, edi
    ret

; eax = bin di bypass
cabac_bypass:
    call rd_bit
    mov edx, [rbx + H_C_OFF]
    lea edx, [rdx * 2 + rax]
    xor eax, eax
    cmp edx, [rbx + H_C_RANGE]
    jb .z
    sub edx, [rbx + H_C_RANGE]
    inc eax
.z:
    mov [rbx + H_C_OFF], edx
    ret

; eax = bin di terminazione
cabac_term:
    mov eax, [rbx + H_C_RANGE]
    sub eax, 2
    mov [rbx + H_C_RANGE], eax
    cmp [rbx + H_C_OFF], eax
    jae .one
    cmp eax, 256
    jae .zero
    mov ecx, 1
    shl eax, 1
    mov [rbx + H_C_RANGE], eax
    shl dword [rbx + H_C_OFF], 1
    call rd_bit
    or [rbx + H_C_OFF], eax
.zero:
    xor eax, eax
    ret
.one:
    mov eax, 1
    ret

; =============================================================================
;  Blocchi di coefficienti
; =============================================================================
; cavlc_block(rdi H, rsi coef, rdx scan, ecx start, r8d end, r9d maxnum, [nc]) -> eax totale o -1
CV_NC equ 56 + 8                ; argomento sulla pila (dopo 6 push e l'indirizzo)
CV_LEV equ 0                    ; level[16] (dword)
CV_RUN equ 64                   ; run[16]
CV_TOT equ 128
CV_T1 equ 132
CV_SL equ 136
CV_I equ 140
CV_ZER equ 144
CV_SZ equ 152
FN(cavlc_block)
cavlc_block:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, CV_SZ
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14d, ecx
    mov r15d, r8d
    mov ebp, r9d
    mov eax, [rsp + CV_SZ + 56]     ; nc
    ; colonna: nc < 0 -> 4, < 2 -> 0, < 4 -> 1, < 8 -> 2, altrimenti 3
    mov ecx, 4
    test eax, eax
    js .col
    xor ecx, ecx
    cmp eax, 2
    jl .col
    inc ecx
    cmp eax, 4
    jl .col
    inc ecx
    cmp eax, 8
    jl .col
    ; colonna 3: codice fisso di 6 bit
    mov ecx, 6
    call rd_bits
    mov edx, eax
    and edx, 3                      ; t1
    shr eax, 2
    inc eax                         ; total
    cmp edx, 3
    jne .c3
    cmp eax, 1
    jne .c3
    xor eax, eax
    xor edx, edx
    jmp .ct
.c3:
    cmp eax, 16
    jg .err
    jmp .ct
.col:
    shl ecx, 9                      ; 256 voci di 2 byte
    lea rsi, [ht_vlc]
    add rsi, rcx
    call vlc_read
    test eax, eax
    js .err
    mov edx, eax
    and edx, 3
    shr eax, 2
.ct:
    mov [rsp + CV_TOT], eax
    mov [rsp + CV_T1], edx
    test eax, eax
    jz .ret0
    cmp eax, ebp
    jg .err
    ; suffix_len = total > 10 && t1 < 3
    xor ecx, ecx
    cmp eax, 10
    jle .s0
    cmp edx, 3
    jge .s0
    inc ecx
.s0:
    mov [rsp + CV_SL], ecx
    xor r8d, r8d                    ; i
.lev:
    cmp r8d, [rsp + CV_TOT]
    jge .levd
    cmp r8d, [rsp + CV_T1]
    jge .lv
    call rd_bit
    add eax, eax
    neg eax
    inc eax                         ; 1 - 2 bit
    mov [rsp + CV_LEV + r8 * 4], eax
    inc r8d
    jmp .lev
.lv:
    ; prefisso: zeri prima di un 1
    call br_peek
    bsr rcx, rax
    jz .err
    xor ecx, 63                     ; prefix
    cmp ecx, 32
    jg .err
    lea rdx, [rcx + 1]
    add [rbx + H_BR + 8], rdx
    mov r9d, ecx                    ; prefix
    ; ssize
    mov r10d, [rsp + CV_SL]
    mov ecx, r10d
    cmp r9d, 14
    jne .sz1
    test r10d, r10d
    jnz .sz1
    mov ecx, 4
.sz1:
    cmp r9d, 15
    jl .sz2
    lea ecx, [r9 - 3]
.sz2:
    ; code = (min(15, prefix) << suffix_len) + bits(ssize)
    mov r11d, r9d
    cmp r11d, 15
    jle .m15
    mov r11d, 15
.m15:
    push rcx
    mov ecx, r10d
    shl r11d, cl
    pop rcx
    call rd_bits
    add r11d, eax
    cmp r9d, 15
    jl .nc15
    test r10d, r10d
    jnz .nc15
    add r11d, 15
.nc15:
    cmp r9d, 16
    jl .nc16
    lea ecx, [r9 - 3]
    mov eax, 1
    shl eax, cl
    add r11d, eax
    sub r11d, 4096
.nc16:
    cmp r8d, [rsp + CV_T1]
    jne .np2
    cmp dword [rsp + CV_T1], 3
    jge .np2
    add r11d, 2
.np2:
    ; level = code & 1 ? (-code - 1) >> 1 : (code + 2) >> 1
    test r11d, 1
    jz .ev
    mov eax, r11d
    not eax
    sar eax, 1
    jmp .lset
.ev:
    lea eax, [r11 + 2]
    sar eax, 1
.lset:
    mov [rsp + CV_LEV + r8 * 4], eax
    test r10d, r10d
    jnz .sl1
    mov r10d, 1
.sl1:
    ; |level| > (3 << (suffix_len - 1)) && suffix_len < 6 -> suffix_len++
    mov edx, eax
    neg edx
    cmovs edx, eax
    lea ecx, [r10 - 1]
    mov eax, 3
    shl eax, cl
    cmp edx, eax
    jle .sl2
    cmp r10d, 6
    jge .sl2
    inc r10d
.sl2:
    mov [rsp + CV_SL], r10d
    inc r8d
    jmp .lev
.levd:
    ; zeri totali
    xor eax, eax
    mov ecx, r15d
    sub ecx, r14d
    inc ecx
    mov edx, [rsp + CV_TOT]
    cmp edx, ecx
    jge .zd
    dec edx
    cmp ebp, 4
    jne .tz
    add edx, 20                     ; T_TZC
    jmp .tzr
.tz:
    add edx, 5                      ; T_TZ
.tzr:
    shl edx, 9
    lea rsi, [ht_vlc]
    add rsi, rdx
    call vlc_read
    test eax, eax
    js .err
.zd:
    mov [rsp + CV_ZER], eax
    ; run
    xor r8d, r8d
.run:
    mov eax, [rsp + CV_TOT]
    dec eax
    cmp r8d, eax
    jge .rund
    mov edx, [rsp + CV_ZER]
    xor eax, eax
    test edx, edx
    jle .rset
    cmp edx, 7
    jle .r7
    mov edx, 7
.r7:
    add edx, 22                     ; T_RB - 1
    shl edx, 9
    lea rsi, [ht_vlc]
    add rsi, rdx
    call vlc_read
    test eax, eax
    js .err
    sub [rsp + CV_ZER], eax
    js .err
.rset:
    mov [rsp + CV_RUN + r8 * 4], eax
    inc r8d
    jmp .run
.rund:
    mov eax, [rsp + CV_ZER]
    mov [rsp + CV_RUN + r8 * 4], eax
    ; posa i coefficienti
    mov ecx, -1                     ; pos
    mov r8d, [rsp + CV_TOT]
.put:
    dec r8d
    js .done
    add ecx, [rsp + CV_RUN + r8 * 4]
    inc ecx
    lea eax, [r14 + rcx]
    cmp eax, r15d
    jg .err
    movzx eax, byte [r13 + rax]
    mov edx, [rsp + CV_LEV + r8 * 4]
    mov [r12 + rax * 2], dx
    jmp .put
.done:
    mov eax, [rsp + CV_TOT]
    jmp .ret
.ret0:
    xor eax, eax
    jmp .ret
.err:
    mov eax, -1
.ret:
    add rsp, CV_SZ
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; cabac_block(rdi H, rsi coef, rdx scan, ecx cat, r8d maxnum, r9d cbf_inc, [start]) -> eax n o -1
CB_SIG equ 0                    ; sig[64] (byte)
CB_N equ 64
CB_EQ1 equ 68
CB_GT1 equ 72
CB_ABS equ 76
CB_START equ 80
CB_SZ equ 88
FN(cabac_block)
cabac_block:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, CB_SZ
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14d, ecx                   ; cat
    mov r15d, r8d                   ; maxnum
    mov eax, [rsp + CB_SZ + 56]
    mov [rsp + CB_START], eax
    lea rbp, [cbf_base]
    cmp r14d, 5
    je .sig
    mov esi, [rbp + r14 * 4]
    add esi, r9d
    call cabac_dec
    test eax, eax
    jz .ret
.sig:
    xor r8d, r8d                    ; n
    lea r9d, [r15 - 1]              ; last
    xor r10d, r10d                  ; i
    lea rax, [abs_base]
    mov eax, [rax + r14 * 4]
    mov [rsp + CB_ABS], eax
    lea rax, [sig_base]
    mov r11d, [rax + r14 * 4]       ; base sig
    lea rax, [last_base]
    mov ebp, [rax + r14 * 4]        ; base last
.sl:
    lea eax, [r15 - 1]
    cmp r10d, eax
    jge .sld
    ; si, li
    mov esi, r10d
    mov edi, r10d
    cmp r14d, 5
    jne .s3
    lea rax, [ht_sig8]
    movzx esi, byte [rax + r10]
    lea rax, [ht_last8]
    movzx edi, byte [rax + r10]
    jmp .sd
.s3:
    cmp r14d, 3
    jne .sd
    cmp esi, 2
    jle .sd
    mov esi, 2
    mov edi, 2
.sd:
    push rdi
    add esi, r11d
    push r8
    push r9
    push r10
    push r11
    call cabac_dec
    pop r11
    pop r10
    pop r9
    pop r8
    pop rdi
    test eax, eax
    jz .snext
    mov [rsp + CB_SIG + r8], r10b
    inc r8d
    lea esi, [rdi + rbp]
    push r8
    push r9
    push r10
    push r11
    call cabac_dec
    pop r11
    pop r10
    pop r9
    pop r8
    test eax, eax
    jz .snext
    mov r9d, -1
    jmp .sld
.snext:
    inc r10d
    jmp .sl
.sld:
    test r9d, r9d
    js .lv0
    mov [rsp + CB_SIG + r8], r9b
    inc r8d
.lv0:
    mov [rsp + CB_N], r8d
    mov dword [rsp + CB_EQ1], 0
    mov dword [rsp + CB_GT1], 0
    lea r15d, [r8 - 1]              ; k
.lv:
    test r15d, r15d
    js .done
    ; inc = gt1 ? 0 : min(4, 1 + eq1)
    xor esi, esi
    cmp dword [rsp + CB_GT1], 0
    jne .i0
    mov esi, [rsp + CB_EQ1]
    inc esi
    cmp esi, 4
    jle .i0
    mov esi, 4
.i0:
    add esi, [rsp + CB_ABS]
    call cabac_dec
    mov ebp, 1                      ; v
    test eax, eax
    jz .vset
    ; ci = abs + 5 + min(4 - (cat == 3), gt1)
    mov r10d, 4
    cmp r14d, 3
    jne .c4
    dec r10d
.c4:
    mov eax, [rsp + CB_GT1]
    cmp eax, r10d
    cmovl r10d, eax
    add r10d, [rsp + CB_ABS]
    add r10d, 5
    mov ebp, 2
.gl:
    cmp ebp, 15
    jge .eg
    mov esi, r10d
    push r10
    call cabac_dec
    pop r10
    test eax, eax
    jz .vset
    inc ebp
    jmp .gl
.eg:                                ; suffisso Exp-Golomb k = 0
    xor r10d, r10d                  ; k2
.eg1:
    call cabac_bypass
    test eax, eax
    jz .eg2
    mov ecx, r10d
    mov eax, 1
    shl eax, cl
    add ebp, eax
    inc r10d
    cmp r10d, 30
    jg .err
    jmp .eg1
.eg2:
    dec r10d
    js .vset
    call cabac_bypass
    mov ecx, r10d
    shl eax, cl
    add ebp, eax
    jmp .eg2
.vset:
    cmp ebp, 1
    jne .g1
    inc dword [rsp + CB_EQ1]
    jmp .sg
.g1:
    inc dword [rsp + CB_GT1]
.sg:
    call cabac_bypass
    test eax, eax
    jz .pos
    neg ebp
.pos:
    movzx eax, byte [rsp + CB_SIG + r15]
    add eax, [rsp + CB_START]
    movzx eax, byte [r13 + rax]
    mov [r12 + rax * 2], bp
    dec r15d
    jmp .lv
.done:
    mov eax, [rsp + CB_N]
    jmp .ret
.err:
    mov eax, -1
.ret:
    add rsp, CB_SZ
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

%include "h264dsp.asm"
