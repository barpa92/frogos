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

; =============================================================================
;  Residuo del macroblocco (7.3.5.3)
; =============================================================================
NNZ_NA equ 0x80
%define CI(x, y) (8 * ((y) + 1) + (x) + 1)

; nc_of(rdi H, esi plane, edx x, ecx y) -> eax
FN(nc_of)
nc_of:
    imul esi, esi, 40
    lea eax, [rcx * 8 + rdx + 8]    ; CI(x - 1, y)
    add eax, esi
    movzx r8d, byte [rdi + H_NNZ_CACHE + rax]
    lea eax, [rcx * 8 + rdx + 1]    ; CI(x, y - 1)
    add eax, esi
    movzx r9d, byte [rdi + H_NNZ_CACHE + rax]
    cmp r8d, NNZ_NA
    je .na
    cmp r9d, NNZ_NA
    je .a
    lea eax, [r8 + r9 + 1]
    shr eax, 1
    ret
.a:
    mov eax, r8d
    ret
.na:
    xor eax, eax
    cmp r9d, NNZ_NA
    cmovne eax, r9d
    ret

; cbf_inc(rdi H, esi plane, edx x, ecx y, r8d intra) -> eax
FN(cbf_inc)
cbf_inc:
    imul esi, esi, 40
    lea eax, [rcx * 8 + rdx + 8]
    add eax, esi
    movzx r9d, byte [rdi + H_NNZ_CACHE + rax]
    lea eax, [rcx * 8 + rdx + 1]
    add eax, esi
    movzx r10d, byte [rdi + H_NNZ_CACHE + rax]
    mov eax, r8d
    cmp r9d, NNZ_NA
    je .b
    xor eax, eax
    test r9d, r9d
    setnz al
.b:
    mov edx, r8d
    cmp r10d, NNZ_NA
    je .c
    xor edx, edx
    test r10d, r10d
    setnz dl
.c:
    lea eax, [rax + rdx * 2]
    ret

; dc_inc(rdi H, esi bit, edx intra) -> eax
FN(dc_inc)
dc_inc:
    mov ecx, esi
    mov r8, [rdi + H_MA]
    call .one
    mov r9d, eax
    mov r8, [rdi + H_MB]
    call .one
    lea eax, [r9 + rax * 2]
    ret
.one:
    mov eax, edx
    test r8, r8
    jz .r
    mov eax, 1
    test dword [r8 + MBI_TYPE], 8   ; PCM
    jnz .r
    movzx eax, byte [r8 + MBI_DCF]
    shr eax, cl
    and eax, 1
.r:
    ret

; chiama cabac_block: %1 coef (indirizzo), %2 scansione, %3 cat, %4 maxnum, %5 start; eax = cbf_inc
%macro CABC 5
    mov r9d, eax
    mov rdi, rbx
    lea rsi, %1
    lea rdx, [%2]
    mov ecx, %3
    mov r8d, %4
    sub rsp, 16
    mov dword [rsp], %5
    call cabac_block
    add rsp, 16
%endmacro
; chiama cavlc_block: %1 coef, %2 scansione, %3 start, %4 end, %5 maxnum; eax = nc
%macro CAVL 5
    mov r10d, eax
    mov rdi, rbx
    lea rsi, %1
    lea rdx, [%2]
    mov ecx, %3
    mov r8d, %4
    mov r9d, %5
    sub rsp, 16
    mov [rsp], r10d
    call cavlc_block
    add rsp, 16
%endmacro

RS_TMP equ 0
RS_B8 equ 32
RS_K equ 36
RS_BX equ 40
RS_BY equ 44
RS_X8 equ 48
RS_Y8 equ 52
RS_SZ equ 56
; residual(rdi H, rsi m) -> eax 0 / -1
FN(residual)
residual:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, RS_SZ
    mov rbx, rdi
    mov r12, rsi
    mov rax, [rbx + H_P]
    mov r13d, [rax + PPS_CABAC]
    mov eax, [r12 + MBI_TYPE]
    xor r14d, r14d
    test eax, 15
    setnz r14b                      ; intra
    mov r15d, eax
    and r15d, 4                     ; I16
    mov ebp, [rbx + H_CBP]
    mov byte [r12 + MBI_DCF], 0
    test r15d, r15d
    jz .luma
    test r13d, r13d
    jz .dcv
    mov rdi, rbx
    xor esi, esi
    mov edx, 1
    call dc_inc
    CABC [rbx + H_DC], ht_zz4, 0, 16, 0
    jmp .dcd
.dcv:
    mov rdi, rbx
    xor esi, esi
    xor edx, edx
    xor ecx, ecx
    call nc_of
    CAVL [rbx + H_DC], ht_zz4, 0, 15, 16
.dcd:
    test eax, eax
    js .err
    jz .luma
    or byte [r12 + MBI_DCF], 1
.luma:
    mov dword [rsp + RS_B8], 0
.b8:
    mov eax, [rsp + RS_B8]
    mov ecx, eax
    and ecx, 1
    add ecx, ecx
    mov [rsp + RS_X8], ecx
    shr eax, 1
    add eax, eax
    mov [rsp + RS_Y8], eax
    lea eax, [rax * 8 + rcx + 9]    ; CI(x8, y8)
    mov ecx, [rsp + RS_B8]
    bt ebp, ecx
    jc .coded
    mov word [rbx + H_NNZ_CACHE + rax], 0
    mov word [rbx + H_NNZ_CACHE + rax + 8], 0
    jmp .n8
.coded:
    cmp dword [rbx + H_T8X8], 0
    je .k4
    test r13d, r13d
    jz .k4
    mov r11d, [rsp + RS_B8]
    shl r11d, 7
    lea r11, [rbx + r11 + H_COEF]
    xor eax, eax
    CABC [r11], ht_zz8, 5, 64, 0
    test eax, eax
    js .err
    mov ecx, [rsp + RS_Y8]
    mov edx, [rsp + RS_X8]
    lea ecx, [rcx * 8 + rdx + 9]
    mov ah, al
    mov [rbx + H_NNZ_CACHE + rcx], ax
    mov [rbx + H_NNZ_CACHE + rcx + 8], ax
    jmp .n8
.k4:
    mov dword [rsp + RS_K], 0
.k:
    mov eax, [rsp + RS_K]
    mov ecx, eax
    and ecx, 1
    add ecx, [rsp + RS_X8]
    mov [rsp + RS_BX], ecx
    shr eax, 1
    add eax, [rsp + RS_Y8]
    mov [rsp + RS_BY], eax
    cmp dword [rbx + H_T8X8], 0
    je .b4
    ; CAVLC 8x8: quattro blocchi intercalati
    pxor xmm0, xmm0
    movdqu [rsp + RS_TMP], xmm0
    movdqu [rsp + RS_TMP + 16], xmm0
    mov rdi, rbx
    xor esi, esi
    mov edx, [rsp + RS_BX]
    mov ecx, [rsp + RS_BY]
    call nc_of
    CAVL [rsp + RS_TMP], ht_ident, 0, 15, 16
    test eax, eax
    js .err
    mov r8d, eax
    mov r9d, [rsp + RS_B8]
    shl r9d, 7
    lea r9, [rbx + r9 + H_COEF]
    xor ecx, ecx
    lea r10, [ht_zz8]
.sc:
    movsx eax, word [rsp + RS_TMP + rcx * 2]
    test eax, eax
    jz .sc1
    lea edx, [rcx * 4]
    add edx, [rsp + RS_K]
    movzx edx, byte [r10 + rdx]
    mov [r9 + rdx * 2], ax
.sc1:
    inc ecx
    cmp ecx, 16
    jl .sc
    mov eax, r8d
    jmp .kset
.b4:
    mov r11d, [rsp + RS_BY]
    shl r11d, 2
    add r11d, [rsp + RS_BX]
    shl r11d, 5
    lea r11, [rbx + r11 + H_COEF]
    mov rdi, rbx
    xor esi, esi
    mov edx, [rsp + RS_BX]
    mov ecx, [rsp + RS_BY]
    test r13d, r13d
    jz .b4v
    mov r8d, r14d
    push r11
    push r11
    call cbf_inc
    pop r11
    pop r11
    test r15d, r15d
    jz .b4c
    CABC [r11], ht_zz4, 1, 15, 1
    jmp .b4d
.b4c:
    CABC [r11], ht_zz4, 2, 16, 0
    jmp .b4d
.b4v:
    push r11
    push r11
    call nc_of
    pop r11
    pop r11
    test r15d, r15d
    jz .b4vc
    CAVL [r11], ht_zz4, 1, 15, 15
    jmp .b4d
.b4vc:
    CAVL [r11], ht_zz4, 0, 15, 16
.b4d:
    test eax, eax
    js .err
.kset:
    mov ecx, [rsp + RS_BY]
    mov edx, [rsp + RS_BX]
    lea ecx, [rcx * 8 + rdx + 9]
    mov [rbx + H_NNZ_CACHE + rcx], al
    inc dword [rsp + RS_K]
    cmp dword [rsp + RS_K], 4
    jl .k
.n8:
    inc dword [rsp + RS_B8]
    cmp dword [rsp + RS_B8], 4
    jl .b8
    ; --- DC del croma ---
    mov dword [rsp + RS_K], 0       ; c
.cdc:
    cmp ebp, 16
    jb .cdn
    mov r11d, [rsp + RS_K]
    shl r11d, 5
    lea r11, [rbx + r11 + H_DC + 32]
    test r13d, r13d
    jz .cdv
    mov rdi, rbx
    mov esi, [rsp + RS_K]
    inc esi
    mov edx, r14d
    call dc_inc
    CABC [r11], ht_ident, 3, 4, 0
    jmp .cdd
.cdv:
    mov eax, -1
    CAVL [r11], ht_ident, 0, 3, 4
.cdd:
    test eax, eax
    js .err
    jz .cdn
    mov ecx, [rsp + RS_K]
    mov eax, 2
    shl eax, cl
    or [r12 + MBI_DCF], al
.cdn:
    inc dword [rsp + RS_K]
    cmp dword [rsp + RS_K], 2
    jl .cdc
    ; --- AC del croma ---
    mov dword [rsp + RS_B8], 0      ; c
.cc:
    mov dword [rsp + RS_K], 0
.ck:
    mov eax, [rsp + RS_K]
    mov ecx, eax
    and ecx, 1
    mov [rsp + RS_BX], ecx
    shr eax, 1
    mov [rsp + RS_BY], eax
    xor eax, eax
    mov ecx, ebp
    shr ecx, 4
    cmp ecx, 2
    jne .ckset
    mov r11d, [rsp + RS_B8]
    shl r11d, 2
    add r11d, [rsp + RS_K]
    shl r11d, 5
    lea r11, [rbx + r11 + H_COEF + 512]
    mov rdi, rbx
    mov esi, [rsp + RS_B8]
    inc esi
    mov edx, [rsp + RS_BX]
    mov ecx, [rsp + RS_BY]
    test r13d, r13d
    jz .ckv
    mov r8d, r14d
    push r11
    push r11
    call cbf_inc
    pop r11
    pop r11
    CABC [r11], ht_zz4, 4, 15, 1
    jmp .ckd
.ckv:
    push r11
    push r11
    call nc_of
    pop r11
    pop r11
    CAVL [r11], ht_zz4, 1, 15, 15
.ckd:
    test eax, eax
    js .err
.ckset:
    mov ecx, [rsp + RS_BY]
    mov edx, [rsp + RS_BX]
    lea ecx, [rcx * 8 + rdx + 9]
    imul edx, [rsp + RS_B8], 40
    add ecx, edx
    mov [rbx + H_NNZ_CACHE + 40 + rcx], al
    inc dword [rsp + RS_K]
    cmp dword [rsp + RS_K], 4
    jl .ck
    inc dword [rsp + RS_B8]
    cmp dword [rsp + RS_B8], 2
    jl .cc
    xor eax, eax
    jmp .ret
.err:
    mov eax, -1
.ret:
    add rsp, RS_SZ
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; =============================================================================
;  Ricostruzione
; =============================================================================
; ZF = 0 se i %2 byte a [%1] non sono tutti zero (cambia rax, rcx, xmm0, xmm1)
nzblk:                              ; rdi = coef, ecx = byte (multiplo di 32) -> eax != 0 se c'e' qualcosa
    pxor xmm0, xmm0
.l:
    movdqu xmm1, [rdi + rcx - 16]
    por xmm0, xmm1
    sub ecx, 16
    jnz .l
    pxor xmm1, xmm1
    pcmpeqb xmm0, xmm1
    pmovmskb eax, xmm0
    xor eax, 0xffff
    ret

; intra_ok: rax = MBI o 0 -> CF... restituisce eax 0/1 (cambia eax)
FN(intra_ok)
intra_ok:                           ; (rdi H, rsi m)
    xor eax, eax
    test rsi, rsi
    jz .r
    mov rax, [rdi + H_P]
    cmp dword [rax + PPS_CONSTRAINED_INTRA_PRED], 0
    mov eax, 1
    je .r
    test dword [rsi + MBI_TYPE], 15
    setnz al
.r:
    ret

; edges: rbx = H, esi piano, edx x0, ecx y0, r8d n, r9d mbn, r10 T, r11 L
;  -> eax bit 0 aT, 1 aL, 2 aD, 3 aC; scrive T[-1..2n-1], L[-1..n-1] (interi)
edges:
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r14d, edx                   ; x0
    mov r15d, ecx                   ; y0
    ; ok di A, B, C, D in r12d
    xor r12d, r12d
    xor ecx, ecx
.ok:
    mov rdi, rbx
    push rsi
    mov rsi, [rbx + H_MA + rcx * 8]
    call intra_ok
    pop rsi
    shl eax, cl
    or r12d, eax
    inc ecx
    cmp ecx, 4
    jl .ok
    xor ebp, ebp                    ; risultato
    ; aT = y0 > 0 || okB
    test r15d, r15d
    jnz .t1
    test r12d, 2
    jz .t0
.t1:
    or ebp, 1
.t0:
    test r14d, r14d
    jnz .l1
    test r12d, 1
    jz .l0
.l1:
    or ebp, 2
.l0:
    ; aD
    test r14d, r14d
    jz .dx0
    test r15d, r15d
    jnz .d1
    test r12d, 2                    ; y0 == 0, x0 > 0: okB
    jnz .d1
    jmp .d0
.dx0:
    test r15d, r15d
    jz .dxy0
    test r12d, 1                    ; x0 == 0, y0 > 0: okA
    jnz .d1
    jmp .d0
.dxy0:
    test r12d, 8
    jz .d0
.d1:
    or ebp, 4
.d0:
    ; aC
    test r15d, r15d
    jnz .c0
    lea eax, [r14 + r8]
    mov edx, 4                      ; okB
    cmp eax, r9d
    jl .cb
    mov edx, 8                      ; okC (bit 2)
.cb:
    shr edx, 1
    test r12d, edx
    jz .c0
    or ebp, 8
.c0:
    ; puntatore
    mov rax, [rbx + H_CUR]
    mov rdi, [rax + PIC_Y]
    movsxd rdx, dword [rax + PIC_STRIDE]
    test esi, esi
    jz .pl
    mov rdi, [rax + PIC_U]
    cmp esi, 1
    je .pc
    mov rdi, [rax + PIC_V]
.pc:
    movsxd rdx, dword [rax + PIC_CSTRIDE]
.pl:
    mov eax, [rbx + H_MB_Y]
    imul eax, r9d
    add eax, r15d
    imul rax, rdx
    add rdi, rax
    mov eax, [rbx + H_MB_X]
    imul eax, r9d
    add eax, r14d
    add rdi, rax                    ; p
    mov rsi, rdi
    sub rsi, rdx                    ; riga sopra
    ; T
    lea ecx, [r8 * 2]
    xor eax, eax
.tl:
    mov r13d, 128
    test ebp, 1
    jz .ts
    movzx r13d, byte [rsi + rax]
.ts:
    mov [r10 + rax * 4], r13d
    inc eax
    cmp eax, ecx
    jl .tl
    ; L
    xor eax, eax
    lea rcx, [rdi - 1]
.ll:
    mov r13d, 128
    test ebp, 2
    jz .ls
    movzx r13d, byte [rcx]
.ls:
    mov [r11 + rax * 4], r13d
    add rcx, rdx
    inc eax
    cmp eax, r8d
    jl .ll
    mov r13d, 128
    test ebp, 4
    jz .cs
    movzx r13d, byte [rsi - 1]
.cs:
    mov [r10 - 4], r13d
    mov [r11 - 4], r13d
    mov eax, ebp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    ret

; recon_intra_luma(rdi H, rsi m)
RL_T equ 4                          ; Tb[34]: T = rsp + 4
RL_L equ 144                        ; Lb[18]: L = rsp + 144
RL_I equ 220
RL_F equ 224
RL_D equ 232
RL_SZ equ 248
FN(recon_intra_luma)
recon_intra_luma:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, RL_SZ
    mov rbx, rdi
    mov r12, rsi
    mov rax, [rbx + H_CUR]
    movsxd rbp, dword [rax + PIC_STRIDE]
    mov r13, [rax + PIC_Y]
    mov eax, [rbx + H_MB_Y]
    shl eax, 4
    imul rax, rbp
    add r13, rax
    mov eax, [rbx + H_MB_X]
    shl eax, 4
    add r13, rax                    ; dst del MB
    mov eax, [r12 + MBI_TYPE]
    test eax, 1
    jnz .i4
    test eax, 2
    jnz .i8
    ; 16x16
    xor esi, esi
    xor edx, edx
    xor ecx, ecx
    mov r8d, 16
    mov r9d, 16
    lea r10, [rsp + RL_T]
    lea r11, [rsp + RL_L]
    call edges
    mov rdi, r13
    mov esi, ebp
    mov edx, [rbx + H_MB_TYPE_I16_MODE]
    lea rcx, [rsp + RL_T]
    lea r8, [rsp + RL_L]
    mov r9d, eax
    and r9d, 1
    shr eax, 1
    and eax, 1
    sub rsp, 16
    mov [rsp], eax
    call pred_16
    add rsp, 16
    jmp .ret
.i4:
    xor r14d, r14d                  ; i
.i4l:
    lea rax, [ht_blk_order]
    movzx r15d, byte [rax + r14]    ; b
    mov edx, r15d
    and edx, 3
    shl edx, 2                      ; bx * 4
    mov ecx, r15d
    shr ecx, 2
    shl ecx, 2                      ; by * 4
    xor esi, esi
    mov r8d, 4
    mov r9d, 16
    lea r10, [rsp + RL_T]
    lea r11, [rsp + RL_L]
    call edges
    mov [rsp + RL_F], eax
    ; by > 0: aC = bx < 3 && ordine(vicino) < i
    cmp r15d, 4
    jb .i4c
    and dword [rsp + RL_F], ~8
    mov eax, r15d
    and eax, 3
    cmp eax, 3
    je .i4c
    lea eax, [r15 - 3]              ; (by-1)*4 + bx + 1
    lea rcx, [ht_blk_order]
    movzx eax, byte [rcx + rax]
    cmp eax, r14d
    jae .i4c
    or dword [rsp + RL_F], 8
.i4c:
    ; d
    mov eax, r15d
    shr eax, 2
    shl eax, 2
    imul rax, rbp
    mov ecx, r15d
    and ecx, 3
    lea rax, [rax + rcx * 4]
    add rax, r13
    mov [rsp + RL_D], rax
    ; T[4..7]
    test dword [rsp + RL_F], 8
    jz .i4n
    mov rcx, rax
    sub rcx, rbp
    xor edx, edx
.i4t:
    movzx r8d, byte [rcx + rdx + 4]
    mov [rsp + RL_T + 16 + rdx * 4], r8d
    inc edx
    cmp edx, 4
    jl .i4t
    jmp .i4p
.i4n:
    mov r8d, [rsp + RL_T + 12]
    mov [rsp + RL_T + 16], r8d
    mov [rsp + RL_T + 20], r8d
    mov [rsp + RL_T + 24], r8d
    mov [rsp + RL_T + 28], r8d
.i4p:
    mov rdi, [rsp + RL_D]
    mov esi, ebp
    mov edx, 4
    movsx ecx, byte [r12 + MBI_IPM + r15]
    lea r8, [rsp + RL_T]
    lea r9, [rsp + RL_L]
    mov eax, [rsp + RL_F]
    mov r10d, eax
    and r10d, 1
    shr eax, 1
    and eax, 1
    sub rsp, 16
    mov [rsp], r10d
    mov [rsp + 8], eax
    call pred_nxn
    add rsp, 16
    mov edi, r15d
    shl edi, 5
    lea rdi, [rbx + rdi + H_COEF]
    mov ecx, 32
    call nzblk
    test eax, eax
    jz .i4z
    mov rdx, rdi
    mov rdi, [rsp + RL_D]
    mov esi, ebp
    call idct4_add
.i4z:
    inc r14d
    cmp r14d, 16
    jl .i4l
    jmp .ret
.i8:
    xor r14d, r14d                  ; b8
.i8l:
    mov edx, r14d
    and edx, 1
    shl edx, 3                      ; bx
    mov ecx, r14d
    shr ecx, 1
    shl ecx, 3                      ; by
    push rdx
    push rcx
    xor esi, esi
    mov r8d, 8
    mov r9d, 16
    lea r10, [rsp + 16 + RL_T]
    lea r11, [rsp + 16 + RL_L]
    call edges
    pop rcx
    pop rdx
    test ecx, ecx
    jz .i8c
    and eax, ~8
    test edx, edx
    jnz .i8c
    or eax, 8
.i8c:
    mov [rsp + RL_F], eax
    mov rax, rcx
    imul rax, rbp
    add rax, rdx
    add rax, r13
    mov [rsp + RL_D], rax
    ; modo: ipm[(by/4)*4 + bx/4]
    shr ecx, 2
    shl ecx, 2
    shr edx, 2
    add ecx, edx
    movsx r15d, byte [r12 + MBI_IPM + rcx]
    test dword [rsp + RL_F], 8
    jz .i8n
    mov rcx, rax
    sub rcx, rbp
    xor edx, edx
.i8t:
    movzx r8d, byte [rcx + rdx + 8]
    mov [rsp + RL_T + 32 + rdx * 4], r8d
    inc edx
    cmp edx, 8
    jl .i8t
    jmp .i8f
.i8n:
    mov r8d, [rsp + RL_T + 28]
    xor edx, edx
.i8nl:
    mov [rsp + RL_T + 32 + rdx * 4], r8d
    inc edx
    cmp edx, 8
    jl .i8nl
.i8f:
    lea rdi, [rsp + RL_T]
    lea rsi, [rsp + RL_L]
    mov eax, [rsp + RL_F]
    mov edx, eax
    and edx, 1
    mov ecx, eax
    shr ecx, 1
    and ecx, 1
    mov r8d, eax
    shr r8d, 2
    and r8d, 1
    mov r9d, eax
    shr r9d, 3
    and r9d, 1
    call filter8
    mov rdi, [rsp + RL_D]
    mov esi, ebp
    mov edx, 8
    mov ecx, r15d
    lea r8, [rsp + RL_T]
    lea r9, [rsp + RL_L]
    mov eax, [rsp + RL_F]
    mov r10d, eax
    and r10d, 1
    shr eax, 1
    and eax, 1
    sub rsp, 16
    mov [rsp], r10d
    mov [rsp + 8], eax
    call pred_nxn
    add rsp, 16
    mov edi, r14d
    shl edi, 7
    lea rdi, [rbx + rdi + H_COEF]
    mov ecx, 128
    call nzblk
    test eax, eax
    jz .i8z
    mov rdx, rdi
    mov rdi, [rsp + RL_D]
    mov esi, ebp
    call idct8_add
.i8z:
    inc r14d
    cmp r14d, 4
    jl .i8l
.ret:
    add rsp, RL_SZ
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; recon_intra_chroma(rdi H)
FN(recon_intra_chroma)
recon_intra_chroma:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, RL_SZ
    mov rbx, rdi
    mov r14d, 1
.pl:
    mov esi, r14d
    xor edx, edx
    xor ecx, ecx
    mov r8d, 8
    mov r9d, 8
    lea r10, [rsp + RL_T]
    lea r11, [rsp + RL_L]
    call edges
    mov r15d, eax
    mov rax, [rbx + H_CUR]
    movsxd rsi, dword [rax + PIC_CSTRIDE]
    mov rdi, [rax + PIC_U]
    cmp r14d, 1
    je .u
    mov rdi, [rax + PIC_V]
.u:
    mov eax, [rbx + H_MB_Y]
    shl eax, 3
    imul rax, rsi
    add rdi, rax
    mov eax, [rbx + H_MB_X]
    lea rdi, [rdi + rax * 8]
    mov edx, [rbx + H_INTRA_CHROMA]
    lea rcx, [rsp + RL_T]
    lea r8, [rsp + RL_L]
    mov r9d, r15d
    and r9d, 1
    shr r15d, 1
    and r15d, 1
    sub rsp, 16
    mov [rsp], r15d
    call pred_chroma
    add rsp, 16
    inc r14d
    cmp r14d, 3
    jl .pl
    add rsp, RL_SZ
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; dequant(rdi H, rsi m)
FN(dequant)
dequant:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 136
    mov rbx, rdi
    mov r12d, [rsi + MBI_TYPE]
    xor r13d, r13d
    test r12d, 15
    setnz r13b                      ; intra
    mov r14d, [rbx + H_MB_QP]
    test r12d, 4
    jz .ac
    ; DC di I16: trasformata di Hadamard 4x4
    xor ecx, ecx
.hr:
    movsx eax, word [rbx + H_DC + rcx * 8]
    movsx edx, word [rbx + H_DC + rcx * 8 + 2]
    movsx r8d, word [rbx + H_DC + rcx * 8 + 4]
    movsx r9d, word [rbx + H_DC + rcx * 8 + 6]
    lea r10d, [rax + rdx]           ; a + b
    mov r11d, eax
    sub r11d, edx                   ; a - b
    lea ebp, [r8 + r9]              ; d + e
    mov r15d, r8d
    sub r15d, r9d                   ; d - e
    mov rdi, rcx
    shl rdi, 4
    lea eax, [r10 + rbp]
    mov [rsp + rdi], eax
    mov eax, r10d
    sub eax, ebp
    mov [rsp + rdi + 4], eax
    mov eax, r11d
    sub eax, r15d
    mov [rsp + rdi + 8], eax
    lea eax, [r11 + r15]
    mov [rsp + rdi + 12], eax
    inc ecx
    cmp ecx, 4
    jl .hr
    imul eax, r14d, 64
    mov r8d, [rbx + H_DQ4 + rax]    ; dq4[0][qp][0]
    xor ecx, ecx
.hc:
    mov eax, [rsp + rcx * 4]
    mov edx, [rsp + rcx * 4 + 16]
    mov r9d, [rsp + rcx * 4 + 32]
    mov r10d, [rsp + rcx * 4 + 48]
    lea r11d, [rax + rdx]
    sub eax, edx
    lea ebp, [r9 + r10]
    sub r9d, r10d
    ; f[j] = ab+de, f[4+j] = ab-de, f[8+j] = (a-b)-(d-e), f[12+j] = (a-b)+(d-e)
    lea edx, [r11 + rbp]
    imul edx, r8d
    add edx, 32
    sar edx, 6
    mov edi, ecx
    shl edi, 5
    mov [rbx + H_COEF + rdi], dx
    mov edx, r11d
    sub edx, ebp
    imul edx, r8d
    add edx, 32
    sar edx, 6
    mov [rbx + H_COEF + rdi + 4 * 32], dx
    mov edx, eax
    sub edx, r9d
    imul edx, r8d
    add edx, 32
    sar edx, 6
    mov [rbx + H_COEF + rdi + 8 * 32], dx
    lea edx, [rax + r9]
    imul edx, r8d
    add edx, 32
    sar edx, 6
    mov [rbx + H_COEF + rdi + 12 * 32], dx
    inc ecx
    cmp ecx, 4
    jl .hc
    pxor xmm0, xmm0
    movdqu [rbx + H_DC], xmm0
    movdqu [rbx + H_DC + 16], xmm0
.ac:
    cmp dword [rbx + H_T8X8], 0
    je .q4
    mov eax, r13d
    xor eax, 1
    imul eax, eax, 52
    add eax, r14d
    shl eax, 8                      ; * 64 * 4
    lea r8, [rbx + H_DQ8 + rax]
    xor ecx, ecx
.q8:
    movsx eax, word [rbx + H_COEF + rcx * 2]
    test eax, eax
    jz .q8n
    mov edx, ecx
    and edx, 63
    imul eax, [r8 + rdx * 4]
    add eax, 32
    sar eax, 6
    mov [rbx + H_COEF + rcx * 2], ax
.q8n:
    inc ecx
    cmp ecx, 256
    jl .q8
    jmp .chroma
.q4:
    mov eax, r13d
    xor eax, 1
    imul eax, eax, 3 * 52
    add eax, r14d
    shl eax, 6
    lea r8, [rbx + H_DQ4 + rax]
    xor ecx, ecx
.q4l:
    movsx eax, word [rbx + H_COEF + rcx * 2]
    test eax, eax
    jz .q4n
    mov edx, ecx
    and edx, 15
    jnz .q4m
    test r12d, 4
    jnz .q4n
.q4m:
    imul eax, [r8 + rdx * 4]
    add eax, 8
    sar eax, 4
    mov [rbx + H_COEF + rcx * 2], ax
.q4n:
    inc ecx
    cmp ecx, 256
    jl .q4l
.chroma:
    xor r15d, r15d                  ; c
.cl:
    mov eax, r15d
    imul eax, eax, 52
    add eax, r14d
    mov eax, [rbx + H_CHROMA_QP + rax * 4]     ; qpc
    lea edx, [r15 + 4]
    test r13d, r13d
    jz .cq
    lea edx, [r15 + 1]
.cq:
    imul edx, edx, 52
    add eax, edx
    shl eax, 6
    lea r8, [rbx + H_DQ4 + rax]     ; q
    mov edi, r15d
    shl edi, 5
    lea r9, [rbx + H_DC + 32 + rdi] ; d
    mov edi, r15d
    shl edi, 7
    lea r10, [rbx + H_COEF + 512 + rdi]     ; cf
    movsx eax, word [r9]
    movsx edx, word [r9 + 2]
    movsx ecx, word [r9 + 4]
    movsx r11d, word [r9 + 6]
    mov edi, eax
    or edi, edx
    or edi, ecx
    or edi, r11d
    jz .cac
    lea ebp, [rax + rdx]            ; d0 + d1
    sub eax, edx                    ; d0 - d1
    lea edx, [rcx + r11]            ; d2 + d3
    sub ecx, r11d                   ; d2 - d3
    mov r11d, [r8]
    lea edi, [rbp + rdx]
    imul edi, r11d
    sar edi, 5
    mov [r10], di
    lea edi, [rax + rcx]
    imul edi, r11d
    sar edi, 5
    mov [r10 + 32], di
    mov edi, ebp
    sub edi, edx
    imul edi, r11d
    sar edi, 5
    mov [r10 + 64], di
    mov edi, eax
    sub edi, ecx
    imul edi, r11d
    sar edi, 5
    mov [r10 + 96], di
    mov qword [r9], 0
.cac:
    xor ecx, ecx
.cal:
    test ecx, 15
    jz .can
    movsx eax, word [r10 + rcx * 2]
    test eax, eax
    jz .can
    mov edx, ecx
    and edx, 15
    imul eax, [r8 + rdx * 4]
    add eax, 8
    sar eax, 4
    mov [r10 + rcx * 2], ax
.can:
    inc ecx
    cmp ecx, 64
    jl .cal
    inc r15d
    cmp r15d, 2
    jl .cl
    add rsp, 136
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; add_residual(rdi H, rsi m)
FN(add_residual)
add_residual:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov rbx, rdi
    mov rax, [rbx + H_CUR]
    movsxd rbp, dword [rax + PIC_STRIDE]
    test dword [rsi + MBI_TYPE], 3
    jnz .chroma
    mov r12, [rax + PIC_Y]
    mov eax, [rbx + H_MB_Y]
    shl eax, 4
    imul rax, rbp
    add r12, rax
    mov eax, [rbx + H_MB_X]
    shl eax, 4
    add r12, rax
    cmp dword [rbx + H_T8X8], 0
    je .b4
    xor r13d, r13d
.b8:
    mov edi, r13d
    shl edi, 7
    lea rdi, [rbx + H_COEF + rdi]
    mov ecx, 128
    call nzblk
    test eax, eax
    jz .b8n
    mov rdx, rdi
    mov eax, r13d
    shr eax, 1
    shl eax, 3
    imul rax, rbp
    mov ecx, r13d
    and ecx, 1
    shl ecx, 3
    add rax, rcx
    lea rdi, [r12 + rax]
    mov esi, ebp
    call idct8_add
.b8n:
    inc r13d
    cmp r13d, 4
    jl .b8
    jmp .chroma
.b4:
    xor r13d, r13d
.b4l:
    mov edi, r13d
    shl edi, 5
    lea rdi, [rbx + H_COEF + rdi]
    mov ecx, 32
    call nzblk
    test eax, eax
    jz .b4n
    mov rdx, rdi
    mov eax, r13d
    shr eax, 2
    shl eax, 2
    imul rax, rbp
    mov ecx, r13d
    and ecx, 3
    lea rax, [rax + rcx * 4]
    lea rdi, [r12 + rax]
    mov esi, ebp
    call idct4_add
.b4n:
    inc r13d
    cmp r13d, 16
    jl .b4l
.chroma:
    mov rax, [rbx + H_CUR]
    movsxd rbp, dword [rax + PIC_CSTRIDE]
    xor r14d, r14d                  ; piano
.pl:
    mov rax, [rbx + H_CUR]
    mov r12, [rax + PIC_U]
    test r14d, r14d
    jz .u
    mov r12, [rax + PIC_V]
.u:
    mov eax, [rbx + H_MB_Y]
    shl eax, 3
    imul rax, rbp
    add r12, rax
    mov eax, [rbx + H_MB_X]
    lea r12, [r12 + rax * 8]
    xor r13d, r13d
.cb:
    mov edi, r14d
    shl edi, 2
    add edi, r13d
    shl edi, 5
    lea rdi, [rbx + H_COEF + 512 + rdi]
    mov ecx, 32
    call nzblk
    test eax, eax
    jz .cbn
    mov rdx, rdi
    mov eax, r13d
    shr eax, 1
    shl eax, 2
    imul rax, rbp
    mov ecx, r13d
    and ecx, 1
    lea rax, [rax + rcx * 4]
    lea rdi, [r12 + rax]
    mov esi, ebp
    call idct4_add
.cbn:
    inc r13d
    cmp r13d, 4
    jl .cb
    inc r14d
    cmp r14d, 2
    jl .pl
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; =============================================================================
;  Elementi sintattici del macroblocco (7.3.5, 9.3.3.1.1)
; =============================================================================
; prologo/epilogo: salva i 6 registri e riserva %1 byte (multiplo di 16; pila allineata)
%macro PROLOG 1
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, %1 + 8
%endmacro
%macro EPILOG 1
    add rsp, %1 + 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
%endmacro
; eax = bin del contesto %1
%macro DEC 1
    mov esi, %1
    call cabac_dec
%endmacro
%define HSH(x) (H_SH + SH_ %+ x)

; cabac_intra_type(rdi H, esi base, edx islice) -> eax
FN(cabac_intra_type)
cabac_intra_type:
    PROLOG 0
    mov rbx, rdi
    mov r12d, esi
    test edx, edx
    jz .p
    xor esi, esi
    mov rax, [rbx + H_MA]
    test rax, rax
    jz .a
    test dword [rax + MBI_TYPE], 3
    jnz .a
    inc esi
.a:
    mov rax, [rbx + H_MB]
    test rax, rax
    jz .b
    test dword [rax + MBI_TYPE], 3
    jnz .b
    inc esi
.b:
    add esi, 3
    call cabac_dec
    test eax, eax
    jz .ret
    mov r12d, 6
    call cabac_term
    test eax, eax
    jnz .r25
    DEC r12d
    imul r13d, eax, 12
    inc r13d
    lea esi, [r12 + 1]
    call cabac_dec
    test eax, eax
    jz .i1
    lea esi, [r12 + 2]
    call cabac_dec
    lea r13d, [r13 + rax * 4 + 4]
.i1:
    lea esi, [r12 + 3]
    call cabac_dec
    lea r13d, [r13 + rax * 2]
    lea esi, [r12 + 4]
    call cabac_dec
    add eax, r13d
    jmp .ret
.p:
    DEC r12d
    test eax, eax
    jz .ret
    call cabac_term
    test eax, eax
    jnz .r25
    lea esi, [r12 + 1]
    call cabac_dec
    imul r13d, eax, 12
    inc r13d
    lea esi, [r12 + 2]
    call cabac_dec
    test eax, eax
    jz .p1
    lea esi, [r12 + 2]
    call cabac_dec
    lea r13d, [r13 + rax * 4 + 4]
.p1:
    lea esi, [r12 + 3]
    call cabac_dec
    lea r13d, [r13 + rax * 2]
    lea esi, [r12 + 3]
    call cabac_dec
    add eax, r13d
    jmp .ret
.r25:
    mov eax, 25
.ret:
    EPILOG 0

; read_mb_type(rdi H) -> eax
FN(read_mb_type)
read_mb_type:
    PROLOG 0
    mov rbx, rdi
    mov rax, [rbx + H_P]
    cmp dword [rax + PPS_CABAC], 0
    jne .cabac
    call rd_ue
    jmp .ret
.cabac:
    mov eax, [rbx + HSH(SLICE_TYPE)]
    cmp eax, SL_I
    jne .np
    mov rdi, rbx
    mov esi, 3
    mov edx, 1
    call cabac_intra_type
    jmp .ret
.np:
    cmp eax, SL_P
    jne .b
    DEC 14
    test eax, eax
    jnz .pi
    DEC 15
    test eax, eax
    jnz .p2
    DEC 16
    imul eax, eax, 3
    jmp .ret
.p2:
    DEC 17
    neg eax
    add eax, 2
    jmp .ret
.pi:
    mov rdi, rbx
    mov esi, 17
    xor edx, edx
    call cabac_intra_type
    add eax, 5
    jmp .ret
.b:
    xor esi, esi
    mov rax, [rbx + H_MA]
    test rax, rax
    jz .ba
    test dword [rax + MBI_TYPE], 0x200
    jnz .ba
    inc esi
.ba:
    mov rax, [rbx + H_MB]
    test rax, rax
    jz .bb
    test dword [rax + MBI_TYPE], 0x200
    jnz .bb
    inc esi
.bb:
    add esi, 27
    call cabac_dec
    test eax, eax
    jz .ret
    DEC 30
    test eax, eax
    jnz .b3
    DEC 32
    inc eax
    jmp .ret
.b3:
    DEC 31
    lea r12d, [rax * 8]
    DEC 32
    lea r12d, [r12 + rax * 4]
    DEC 32
    lea r12d, [r12 + rax * 2]
    DEC 32
    add r12d, eax
    cmp r12d, 8
    jge .b4
    lea eax, [r12 + 3]
    jmp .ret
.b4:
    cmp r12d, 13
    jne .b5
    mov rdi, rbx
    mov esi, 32
    xor edx, edx
    call cabac_intra_type
    add eax, 23
    jmp .ret
.b5:
    mov eax, 11
    cmp r12d, 14
    je .ret
    mov eax, 22
    cmp r12d, 15
    je .ret
    DEC 32
    lea eax, [r12 * 2 + rax - 4]
.ret:
    EPILOG 0

; read_sub_type(rdi H) -> eax
FN(read_sub_type)
read_sub_type:
    PROLOG 0
    mov rbx, rdi
    mov rax, [rbx + H_P]
    cmp dword [rax + PPS_CABAC], 0
    jne .cabac
    call rd_ue
    jmp .ret
.cabac:
    cmp dword [rbx + HSH(SLICE_TYPE)], SL_P
    jne .b
    DEC 21
    test eax, eax
    jz .p1
    xor eax, eax
    jmp .ret
.p1:
    DEC 22
    test eax, eax
    jnz .p2
    mov eax, 1
    jmp .ret
.p2:
    DEC 23
    neg eax
    add eax, 3                      ; 1 -> 2, 0 -> 3
    jmp .ret
.b:
    DEC 36
    test eax, eax
    jz .ret
    DEC 37
    test eax, eax
    jnz .b2
    DEC 39
    inc eax
    jmp .ret
.b2:
    mov r12d, 3
    DEC 38
    test eax, eax
    jz .b3
    DEC 39
    test eax, eax
    jz .b4
    DEC 39
    add eax, 11
    jmp .ret
.b4:
    add r12d, 4
.b3:
    DEC 39
    lea r12d, [r12 + rax * 2]
    DEC 39
    add eax, r12d
.ret:
    EPILOG 0

; read_ref(rdi H, esi l, edx x, ecx y) -> eax
FN(read_ref)
read_ref:
    PROLOG 0
    mov rbx, rdi
    mov rax, [rbx + H_P]
    cmp dword [rax + PPS_CABAC], 0
    jne .cabac
    cmp dword [rbx + HSH(NUM_REF_IDX_ACTIVE) + rsi * 4], 2
    jne .ue
    call rd_bit
    xor eax, 1
    jmp .ret
.ue:
    call rd_ue
    jmp .ret
.cabac:
    imul r8d, esi, 40
    lea r9d, [rcx * 8 + rdx + 8]    ; CI(x - 1, y)
    lea r10d, [rcx * 8 + rdx + 1]   ; CI(x, y - 1)
    xor r11d, r11d
    cmp dword [rbx + HSH(SLICE_TYPE)], SL_B
    sete r11b
    xor esi, esi
    lea eax, [r8 + r9]
    cmp byte [rbx + H_REF_CACHE + rax], 0
    jle .a
    test r11d, r11d
    jz .a1
    cmp byte [rbx + H_DIRECT_CACHE + r9], 0
    jne .a
.a1:
    inc esi
.a:
    lea eax, [r8 + r10]
    cmp byte [rbx + H_REF_CACHE + rax], 0
    jle .b
    test r11d, r11d
    jz .b1
    cmp byte [rbx + H_DIRECT_CACHE + r10], 0
    jne .b
.b1:
    add esi, 2
.b:
    add esi, 54
    call cabac_dec
    test eax, eax
    jz .ret
    mov r12d, 1
    DEC 58
.l:
    test eax, eax
    jz .d
    inc r12d
    cmp r12d, 32
    jg .d
    DEC 59
    jmp .l
.d:
    mov eax, r12d
.ret:
    EPILOG 0

; read_mvd(rdi H, esi l, edx comp, ecx x, r8d y) -> eax
FN(read_mvd)
read_mvd:
    PROLOG 0
    mov rbx, rdi
    mov rax, [rbx + H_P]
    cmp dword [rax + PPS_CABAC], 0
    jne .cabac
    call rd_se
    jmp .ret
.cabac:
    mov r12d, 40
    test edx, edx
    jz .c0
    mov r12d, 47
.c0:
    imul esi, esi, 80
    add esi, edx
    lea eax, [r8 * 8 + rcx + 8]     ; CI(x - 1, y)
    lea eax, [rsi + rax * 2]
    movzx r9d, byte [rbx + H_MVD_CACHE + rax]
    lea eax, [r8 * 8 + rcx + 1]
    lea eax, [rsi + rax * 2]
    movzx eax, byte [rbx + H_MVD_CACHE + rax]
    add eax, r9d
    xor esi, esi
    cmp eax, 3
    jl .i
    inc esi
    cmp eax, 32
    jle .i
    inc esi
.i:
    add esi, r12d
    call cabac_dec
    test eax, eax
    jz .ret
    mov r13d, 1                     ; v
.u:
    cmp r13d, 9
    jge .eg
    lea esi, [r13 + 2]              ; incs: 3, 4, 5, 6, 6...
    cmp esi, 6
    jle .u1
    mov esi, 6
.u1:
    add esi, r12d
    call cabac_dec
    test eax, eax
    jz .sg
    inc r13d
    jmp .u
.eg:
    mov r14d, 3
.eg1:
    call cabac_bypass
    test eax, eax
    jz .eg2
    mov ecx, r14d
    mov eax, 1
    shl eax, cl
    add r13d, eax
    inc r14d
    cmp r14d, 30
    jle .eg1
.eg2:
    dec r14d
    js .sg
    call cabac_bypass
    mov ecx, r14d
    shl eax, cl
    add r13d, eax
    jmp .eg2
.sg:
    call cabac_bypass
    mov edx, r13d
    neg edx
    test eax, eax
    mov eax, r13d
    cmovnz eax, edx
.ret:
    EPILOG 0

; read_cbp(rdi H, esi intra) -> eax (-1 se errato)
FN(read_cbp)
read_cbp:
    PROLOG 0
    mov rbx, rdi
    mov rax, [rbx + H_P]
    cmp dword [rax + PPS_CABAC], 0
    jne .cabac
    mov r12d, esi
    call rd_ue
    cmp eax, 47
    ja .err
    lea rcx, [ht_cbp_inter]
    test r12d, r12d
    jz .t
    lea rcx, [ht_cbp_intra]
.t:
    movzx eax, byte [rcx + rax]
    jmp .ret
.err:
    mov eax, -1
    jmp .ret
.cabac:
    xor r12d, r12d                  ; cbp
    xor r13d, r13d                  ; b8
.l:
    ; ca
    test r13d, 1
    jz .al
    lea ecx, [r13 - 1]
    mov eax, r12d
    shr eax, cl
    not eax
    and eax, 1
    mov r14d, eax
    jmp .bt
.al:
    mov rax, [rbx + H_MA]
    lea ecx, [r13 + 1]
    call .nb
    mov r14d, eax
.bt:
    cmp r13d, 2
    jb .bb
    lea ecx, [r13 - 2]
    mov eax, r12d
    shr eax, cl
    not eax
    and eax, 1
    jmp .bd
.bb:
    mov rax, [rbx + H_MB]
    lea ecx, [r13 + 2]
    call .nb
.bd:
    lea esi, [r14 + rax * 2 + 73]
    call cabac_dec
    mov ecx, r13d
    shl eax, cl
    or r12d, eax
    inc r13d
    cmp r13d, 4
    jl .l
    ; croma
    mov rax, [rbx + H_MA]
    xor ecx, ecx
    call .cn
    mov r14d, eax
    mov rax, [rbx + H_MB]
    xor ecx, ecx
    call .cn
    lea esi, [r14 + rax * 2 + 77]
    call cabac_dec
    test eax, eax
    jz .cd
    mov rax, [rbx + H_MA]
    mov ecx, 1
    call .cn
    mov r14d, eax
    mov rax, [rbx + H_MB]
    mov ecx, 1
    call .cn
    lea esi, [r14 + rax * 2 + 81]
    call cabac_dec
    inc eax
    shl eax, 4
    or r12d, eax
.cd:
    mov eax, r12d
.ret:
    EPILOG 0
; vicino rax, bit ecx del suo cbp -> eax = condTerm (0 se manca o PCM, 1 se skip, altrimenti !bit)
.nb:
    test rax, rax
    jz .nb0
    mov edx, [rax + MBI_TYPE]
    test edx, 8
    jnz .nb0
    test edx, 0x100
    jnz .nb1
    movzx eax, byte [rax + MBI_CBP]
    shr eax, cl
    not eax
    and eax, 1
    ret
.nb0:
    xor eax, eax
    ret
.nb1:
    mov eax, 1
    ret
; croma: rax vicino, ecx 0 (cbp>>4 != 0) o 1 (cbp>>4 == 2) -> eax
.cn:
    test rax, rax
    jz .nb0
    mov edx, [rax + MBI_TYPE]
    test edx, 8
    jnz .nb1
    test edx, 0x100
    jnz .nb0
    movzx eax, byte [rax + MBI_CBP]
    shr eax, 4
    test ecx, ecx
    jnz .cn2
    test eax, eax
    setnz al
    ret
.cn2:
    cmp eax, 2
    sete al
    movzx eax, al
    ret

; read_dqp(rdi H) -> eax
FN(read_dqp)
read_dqp:
    PROLOG 0
    mov rbx, rdi
    mov rax, [rbx + H_P]
    cmp dword [rax + PPS_CABAC], 0
    jne .cabac
    call rd_se
    jmp .ret
.cabac:
    xor esi, esi
    cmp dword [rbx + H_LAST_DQP], 0
    setne sil
    add esi, 60
    call cabac_dec
    test eax, eax
    jz .ret
    mov r12d, 1
    DEC 62
.l:
    test eax, eax
    jz .d
    inc r12d
    cmp r12d, 102
    jg .z
    DEC 63
    jmp .l
.z:
    xor eax, eax
    jmp .ret
.d:
    mov eax, r12d
    shr eax, 1
    test r12d, 1
    jz .n
    inc eax
    jmp .ret
.n:
    neg eax
.ret:
    EPILOG 0

; read_t8x8(rdi H) -> eax
FN(read_t8x8)
read_t8x8:
    PROLOG 0
    mov rbx, rdi
    mov rax, [rbx + H_P]
    cmp dword [rax + PPS_CABAC], 0
    jne .cabac
    call rd_bit
    jmp .ret
.cabac:
    xor esi, esi
    mov rax, [rbx + H_MA]
    test rax, rax
    jz .a
    movzx eax, byte [rax + MBI_T8X8]
    add esi, eax
.a:
    mov rax, [rbx + H_MB]
    test rax, rax
    jz .b
    movzx eax, byte [rax + MBI_T8X8]
    add esi, eax
.b:
    add esi, 399
    call cabac_dec
.ret:
    EPILOG 0

; read_chroma_mode(rdi H) -> eax
FN(read_chroma_mode)
read_chroma_mode:
    PROLOG 0
    mov rbx, rdi
    mov rax, [rbx + H_P]
    cmp dword [rax + PPS_CABAC], 0
    jne .cabac
    call rd_ue
    jmp .ret
.cabac:
    xor esi, esi
    mov rax, [rbx + H_MA]
    call .c
    mov rax, [rbx + H_MB]
    call .c
    add esi, 64
    call cabac_dec
    test eax, eax
    jz .ret
    DEC 67
    test eax, eax
    jz .r1
    DEC 67
    add eax, 2
    jmp .ret
.r1:
    mov eax, 1
.ret:
    EPILOG 0
.c:
    test rax, rax
    jz .cr
    mov edx, [rax + MBI_TYPE]
    test edx, 15
    jz .cr
    test edx, 8
    jnz .cr
    cmp byte [rax + MBI_CPM], 0
    je .cr
    inc esi
.cr:
    ret

; read_ipm(rdi H, esi pred) -> eax
FN(read_ipm)
read_ipm:
    PROLOG 0
    mov rbx, rdi
    mov r12d, esi
    mov rax, [rbx + H_P]
    cmp dword [rax + PPS_CABAC], 0
    jne .cabac
    call rd_bit
    test eax, eax
    jnz .pred
    mov ecx, 3
    call rd_bits
    jmp .rem
.cabac:
    DEC 68
    test eax, eax
    jnz .pred
    DEC 69
    mov r13d, eax
    DEC 69
    lea r13d, [r13 + rax * 2]
    DEC 69
    lea eax, [r13 + rax * 4]
.rem:
    cmp eax, r12d
    jl .ret
    inc eax
    jmp .ret
.pred:
    mov eax, r12d
.ret:
    EPILOG 0

%include "h264dsp.asm"
