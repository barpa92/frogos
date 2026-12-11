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
;  Figura (scostamenti PIC_* di h264off.inc, campi a 32 bit salvo i puntatori e PIC_PTS a 64):
;  PIC_Y, PIC_U, PIC_V puntatori ai piani interi (con bordo), PIC_STRIDE passo del luma,
;  PIC_CSTRIDE del croma; parte da mostrare: PIC_CROP_L, PIC_CROP_T (in campioni di luma, pari),
;  PIC_CROP_W x PIC_CROP_H; PIC_PTS il pts dato a h264_decode con i dati della figura.
;  Con h264_avcc la lunghezza dei prefissi (1, 2 o 4 byte) viene dall'avcC, altrimenti e' 4.
;  Errori: i NAL non gestiti (interlacciato, FMO, SP/SI, 4:2:2...) fanno restituire -1 con un
;  messaggio su stderr; il decodificatore resta usabile.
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
    test ecx, 15
    jnz .q8g
    mov rax, [rbx + H_COEF + rcx * 2]
    or rax, [rbx + H_COEF + rcx * 2 + 8]
    or rax, [rbx + H_COEF + rcx * 2 + 16]
    or rax, [rbx + H_COEF + rcx * 2 + 24]
    jnz .q8g
    add ecx, 16
    cmp ecx, 256
    jl .q8
    jmp .chroma
.q8g:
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
    test ecx, 15
    jnz .q4g
    mov rax, [rbx + H_COEF + rcx * 2]
    or rax, [rbx + H_COEF + rcx * 2 + 8]
    or rax, [rbx + H_COEF + rcx * 2 + 16]
    or rax, [rbx + H_COEF + rcx * 2 + 24]
    jnz .q4g
    add ecx, 16
    cmp ecx, 256
    jl .q4l
    jmp .chroma
.q4g:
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

; =============================================================================
;  Vicini, cache e predizione del moto (8.4.1)
; =============================================================================
NA equ -2
PADY equ H264_PADY

; fill_caches(rdi H)
FN(fill_caches)
fill_caches:
    PROLOG 0
    mov rbx, rdi
    mov r12d, [rbx + H_MB_ADDR]
    mov r13d, [rbx + H_MB_W]
    mov r14d, [rbx + H_SLICE_NUM]
    mov r15, [rbx + H_MBI]
    xor ebp, ebp                    ; avail
    xor eax, eax
    mov [rbx + H_MA], rax
    mov [rbx + H_MB], rax
    mov [rbx + H_MC], rax
    mov [rbx + H_MD], rax
    mov ecx, [rbx + H_MB_X]
    mov edx, [rbx + H_MB_Y]
    test ecx, ecx
    jz .na
    lea eax, [r12 - 1]
    call .chk
    jz .na
    mov [rbx + H_MA], rax
    or ebp, 1
.na:
    test edx, edx
    jz .nd
    mov eax, r12d
    sub eax, r13d
    call .chk
    jz .nb
    mov [rbx + H_MB], rax
    or ebp, 2
.nb:
    lea eax, [r13 - 1]
    cmp ecx, eax
    jge .nc
    mov eax, r12d
    sub eax, r13d
    inc eax
    call .chk
    jz .nc
    mov [rbx + H_MC], rax
    or ebp, 4
.nc:
    test ecx, ecx
    jz .nd
    mov eax, r12d
    sub eax, r13d
    dec eax
    call .chk
    jz .nd
    mov [rbx + H_MD], rax
    or ebp, 8
.nd:
    mov [rbx + H_AVAIL], ebp
    ; modi intra
    mov rax, [rbx + H_P]
    mov r8d, [rax + PPS_CONSTRAINED_INTRA_PRED]
    xor ecx, ecx
.ipm:
    mov rax, [rbx + H_MA]
    lea edx, [rcx * 4 + 3]
    call .ipv
    mov [rbx + H_IPM_CACHE + rcx * 8 + 8], dl
    mov rax, [rbx + H_MB]
    lea edx, [rcx + 12]
    call .ipv
    mov [rbx + H_IPM_CACHE + rcx + 1], dl
    inc ecx
    cmp ecx, 4
    jl .ipm
    ; coefficienti
    pxor xmm0, xmm0
    lea rdi, [rbx + H_NNZ_CACHE]
    movdqu [rdi], xmm0
    movdqu [rdi + 16], xmm0
    movdqu [rdi + 32], xmm0
    movdqu [rdi + 48], xmm0
    movdqu [rdi + 64], xmm0
    movdqu [rdi + 80], xmm0
    movdqu [rdi + 96], xmm0
    movq [rdi + 112], xmm0
    mov rsi, [rbx + H_MA]
    mov r9, [rbx + H_MB]
    xor ecx, ecx
.nz:
    mov al, NNZ_NA
    test rsi, rsi
    jz .nz1
    mov al, [rsi + MBI_NNZ + rcx * 4 + 3]
.nz1:
    mov [rdi + rcx * 8 + 8], al
    mov al, NNZ_NA
    test r9, r9
    jz .nz2
    mov al, [r9 + MBI_NNZ + rcx + 12]
.nz2:
    mov [rdi + rcx + 1], al
    inc ecx
    cmp ecx, 4
    jl .nz
    ; croma: c (0/1), i (0/1)
    xor ecx, ecx
.nzc:
    mov edx, ecx
    shr edx, 1                      ; c
    mov r8d, ecx
    and r8d, 1                      ; i
    imul r10d, edx, 40
    lea r10, [rdi + r10 + 40]       ; nnz_cache[1 + c]
    lea r11d, [rdx * 4 + 16]        ; 16 + 4c
    mov al, NNZ_NA
    test rsi, rsi
    jz .nzc1
    lea eax, [r11 + r8 * 2 + 1]
    mov al, [rsi + MBI_NNZ + rax]
.nzc1:
    mov [r10 + r8 * 8 + 8], al
    mov al, NNZ_NA
    test r9, r9
    jz .nzc2
    lea eax, [r11 + r8 + 2]
    mov al, [r9 + MBI_NNZ + rax]
.nzc2:
    mov [r10 + r8 + 1], al
    inc ecx
    cmp ecx, 4
    jl .nzc
    ; moto
    xor r14d, r14d                  ; l
.ml:
    imul eax, r14d, 40
    lea rdi, [rbx + H_REF_CACHE + rax]      ; rc
    mov rax, 0xfefefefefefefefe
    mov [rdi], rax
    mov [rdi + 8], rax
    mov [rdi + 16], rax
    mov [rdi + 24], rax
    mov [rdi + 32], rax
    imul eax, r14d, 160
    lea rsi, [rbx + H_MV_CACHE + rax]       ; mc
    pxor xmm0, xmm0
    xor ecx, ecx
.mz:
    movdqu [rsi + rcx], xmm0
    add ecx, 16
    cmp ecx, 160
    jl .mz
    imul eax, r14d, 80
    lea r8, [rbx + H_MVD_CACHE + rax]       ; md
    xor ecx, ecx
.mdz:
    movdqu [r8 + rcx], xmm0
    add ecx, 16
    cmp ecx, 80
    jl .mdz
    mov rax, [rbx + H_CUR]
    mov r9, [rax + PIC_REFI + r14 * 8]      ; refi[l]
    mov r10, [rax + PIC_MV + r14 * 8]       ; mv[l]
    mov r11d, r14d
    shl r11d, 5                     ; l * 32 (mvd[l] nella MBI)
    ; A
    mov rax, [rbx + H_MA]
    test rax, rax
    jz .mb
    lea r15d, [r12 - 1]             ; m
    xor ecx, ecx
.ma:
    mov edx, ecx
    shr edx, 1
    lea edx, [rdx * 2 + 1]
    lea edx, [rdx + r15 * 4]
    mov dl, [r9 + rdx]
    mov [rdi + rcx * 8 + 8], dl
    mov edx, r15d
    shl edx, 4
    lea edx, [rdx + rcx * 4 + 3]
    mov edx, [r10 + rdx * 4]
    mov ebp, ecx
    shl ebp, 5
    mov [rsi + rbp + 32], edx
    lea edx, [rcx * 4 + 3]
    lea edx, [r11 + rdx * 2]
    mov dx, [rax + MBI_MVD + rdx]
    mov ebp, ecx
    shl ebp, 4
    mov [r8 + rbp + 16], dx
    inc ecx
    cmp ecx, 4
    jl .ma
.mb:
    mov rax, [rbx + H_MB]
    test rax, rax
    jz .mc
    mov r15d, r12d
    sub r15d, r13d
    xor ecx, ecx
.mbl:
    mov edx, ecx
    shr edx, 1
    lea edx, [rdx + r15 * 4 + 2]
    mov dl, [r9 + rdx]
    mov [rdi + rcx + 1], dl
    mov edx, r15d
    shl edx, 4
    lea edx, [rdx + rcx + 12]
    mov edx, [r10 + rdx * 4]
    mov [rsi + rcx * 4 + 4], edx
    lea edx, [rcx + 12]
    lea edx, [r11 + rdx * 2]
    mov dx, [rax + MBI_MVD + rdx]
    mov [r8 + rcx * 2 + 2], dx
    inc ecx
    cmp ecx, 4
    jl .mbl
.mc:
    cmp qword [rbx + H_MC], 0
    je .md
    mov r15d, r12d
    sub r15d, r13d
    inc r15d
    mov dl, [r9 + r15 * 4 + 2]
    mov [rdi + 5], dl
    shl r15d, 4
    mov edx, [r10 + r15 * 4 + 48]
    mov [rsi + 20], edx
.md:
    cmp qword [rbx + H_MD], 0
    je .mn
    mov r15d, r12d
    sub r15d, r13d
    dec r15d
    mov dl, [r9 + r15 * 4 + 3]
    mov [rdi], dl
    shl r15d, 4
    mov edx, [r10 + r15 * 4 + 60]
    mov [rsi], edx
.mn:
    inc r14d
    cmp r14d, 2
    jl .ml
    ; diretti
    lea rdi, [rbx + H_DIRECT_CACHE]
    xor eax, eax
    mov [rdi], rax
    mov [rdi + 8], rax
    mov [rdi + 16], rax
    mov [rdi + 24], rax
    mov [rdi + 32], rax
    mov rsi, [rbx + H_MA]
    mov r9, [rbx + H_MB]
    xor ecx, ecx
.dl:
    test rsi, rsi
    jz .dl1
    movzx eax, byte [rsi + MBI_DIRECT]
    push rcx
    shr ecx, 1
    lea ecx, [rcx * 2 + 1]
    shr eax, cl
    pop rcx
    and eax, 1
    mov [rdi + rcx * 8 + 8], al
.dl1:
    test r9, r9
    jz .dl2
    movzx eax, byte [r9 + MBI_DIRECT]
    push rcx
    shr ecx, 1
    add ecx, 2
    shr eax, cl
    pop rcx
    and eax, 1
    mov [rdi + rcx + 1], al
.dl2:
    inc ecx
    cmp ecx, 4
    jl .dl
    EPILOG 0
; eax = indice del MB -> rax = MBI se della stessa fetta, altrimenti 0 (ZF)
.chk:
    cdqe
    shl rax, 7
    add rax, r15
    cmp [rax + MBI_SLICE], r14d
    je .chk1
    xor eax, eax
.chk1:
    test rax, rax
    ret
; modo intra del vicino rax, blocco edx -> dl (r8d = constrained_intra_pred)
.ipv:
    test rax, rax
    jz .ipn
    test dword [rax + MBI_TYPE], 3
    jz .ip2
    mov dl, [rax + MBI_IPM + rdx]
    ret
.ip2:
    test r8d, r8d
    jz .ip3
    test dword [rax + MBI_TYPE], 15
    jz .ipn
.ip3:
    mov dl, 2
    ret
.ipn:
    mov dl, -1
    ret

; fill_rect8(rdi c, esi x, edx y, ecx w, r8d ht, r9d v)
FN(fill_rect8)
fill_rect8:
    lea eax, [rdx * 8 + rsi + 9]
    add rdi, rax
.y:
    xor eax, eax
.x:
    mov [rdi + rax], r9b
    inc eax
    cmp eax, ecx
    jl .x
    add rdi, 8
    dec r8d
    jnz .y
    ret

; fill_mv(rdi c, esi x, edx y, ecx w, r8d ht, r9d mx, [my])
FN(fill_mv)
fill_mv:
    mov eax, [rsp + 8]
    shl eax, 16
    mov r10d, r9d
    and r10d, 0xffff
    or r10d, eax
    lea eax, [rdx * 8 + rsi + 9]
    lea rdi, [rdi + rax * 4]
.y:
    xor eax, eax
.x:
    mov [rdi + rax * 4], r10d
    inc eax
    cmp eax, ecx
    jl .x
    add rdi, 32
    dec r8d
    jnz .y
    ret

; fill_mvd(rdi c, esi x, edx y, ecx w, r8d ht, r9d mx, [my]): |mvd| limitati a 255
FN(fill_mvd)
fill_mvd:
    mov eax, [rsp + 8]
    mov r10d, eax
    neg r10d
    cmovs r10d, eax
    mov eax, 255
    cmp r10d, eax
    cmova r10d, eax
    shl r10d, 8
    mov eax, r9d
    neg eax
    cmovs eax, r9d
    mov r11d, 255
    cmp eax, r11d
    cmova eax, r11d
    or r10d, eax
    lea eax, [rdx * 8 + rsi + 9]
    lea rdi, [rdi + rax * 2]
.y:
    xor eax, eax
.x:
    mov [rdi + rax * 2], r10w
    inc eax
    cmp eax, ecx
    jl .x
    add rdi, 16
    dec r8d
    jnz .y
    ret

; mediana di eax, edx, ecx -> eax (cambia r10, r11)
med3:
    mov r10d, eax
    cmp eax, edx
    cmovg eax, edx                  ; min(a, b)
    cmp r10d, edx
    cmovl r10d, edx                 ; max(a, b)
    cmp r10d, ecx
    cmovg r10d, ecx                 ; min(max, c)
    cmp eax, r10d
    cmovl eax, r10d
    ret

; pred_mv(rdi H, esi l, edx ref, ecx x, r8d y, r9d w, [shape], [mx*], [my*])
FN(pred_mv)
pred_mv:
    push rbx
    push r12
    push r13
    push r14
    push r15
    imul eax, esi, 40
    lea r10, [rdi + H_REF_CACHE + rax]
    imul eax, esi, 160
    lea r11, [rdi + H_MV_CACHE + rax]
    mov ebx, edx                    ; ref
    lea eax, [r8 * 8 + rcx]
    lea r12d, [rax + 8]             ; iA
    lea r13d, [rax + 1]             ; iB
    lea r14d, [rax + r9 + 1]        ; iC
    cmp byte [r10 + r14], NA
    jne .c
    mov r14d, eax                   ; CI(x - 1, y - 1)
.c:
    ; vettori (0 se riferimento < 0) in r12, r13, r14 (parte alta: rif.)
    movsx ecx, byte [r10 + r12]
    xor eax, eax
    test ecx, ecx
    js .a
    mov eax, [r11 + r12 * 4]
.a:
    mov r12d, eax
    shl rcx, 32
    or r12, rcx
    movsx ecx, byte [r10 + r13]
    xor eax, eax
    test ecx, ecx
    js .b
    mov eax, [r11 + r13 * 4]
.b:
    mov r13d, eax
    shl rcx, 32
    or r13, rcx
    movsx ecx, byte [r10 + r14]
    xor eax, eax
    test ecx, ecx
    js .cc
    mov eax, [r11 + r14 * 4]
.cc:
    mov r14d, eax
    shl rcx, 32
    or r14, rcx
    ; riferimenti in r8d (A), r9d (B), r10d (C)
    mov r8, r12
    sar r8, 32
    mov r9, r13
    sar r9, 32
    mov r10, r14
    sar r10, 32
    mov eax, [rsp + 48]             ; shape
    mov r15, r12                    ; risultato predefinito: A
    cmp eax, 1
    jne .s2
    cmp r9d, ebx
    jne .gen
    mov r15, r13
    jmp .out
.s2:
    cmp eax, 2
    je .s23
    cmp eax, 3
    jne .s4
.s23:
    cmp r8d, ebx
    jne .gen
    jmp .out
.s4:
    cmp eax, 4
    jne .gen
    cmp r10d, ebx
    jne .gen
    mov r15, r14
    jmp .out
.gen:
    cmp r9d, NA
    jne .n
    cmp r10d, NA
    jne .n
    cmp r8d, NA
    jne .out
.n:
    xor eax, eax
    xor ecx, ecx
    cmp r8d, ebx
    jne .n1
    inc eax
.n1:
    cmp r9d, ebx
    jne .n2
    inc eax
    mov r15, r13
    inc ecx
.n2:
    cmp r10d, ebx
    jne .n3
    inc eax
    mov r15, r14
.n3:
    cmp eax, 1
    jne .med
    cmp r8d, ebx
    jne .n4
    mov r15, r12
    jmp .out
.n4:
    test ecx, ecx
    jz .out                         ; e' C
    mov r15, r13
    jmp .out
.med:
    movsx eax, r12w
    movsx edx, r13w
    movsx ecx, r14w
    call med3
    mov r8d, eax
    mov eax, r12d
    sar eax, 16
    mov edx, r13d
    sar edx, 16
    mov ecx, r14d
    sar ecx, 16
    call med3
    mov rcx, [rsp + 56]
    mov [rcx], r8d
    mov rcx, [rsp + 64]
    mov [rcx], eax
    jmp .ret
.out:
    movsx eax, r15w
    mov rcx, [rsp + 56]
    mov [rcx], eax
    mov eax, r15d
    sar eax, 16
    mov rcx, [rsp + 64]
    mov [rcx], eax
.ret:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; pred_pskip(rdi H, rsi mx*, rdx my*)
FN(pred_pskip)
pred_pskip:
    movsx eax, byte [rdi + H_REF_CACHE + 8]     ; rA
    movsx ecx, byte [rdi + H_REF_CACHE + 1]     ; rB
    cmp eax, NA
    je .z
    cmp ecx, NA
    je .z
    test eax, eax
    jnz .b
    cmp dword [rdi + H_MV_CACHE + 32], 0
    je .z
.b:
    test ecx, ecx
    jnz .p
    cmp dword [rdi + H_MV_CACHE + 4], 0
    je .z
.p:
    sub rsp, 40
    mov qword [rsp], 0              ; shape
    mov [rsp + 8], rsi
    mov [rsp + 16], rdx
    xor esi, esi
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    mov r9d, 4
    call pred_mv
    add rsp, 40
    ret
.z:
    mov dword [rsi], 0
    mov dword [rdx], 0
    ret

; colocated(rdi H, esi b, rdx ref*, rcx mx*, r8 my*, r9 refid*)
FN(colocated)
colocated:
    push rbx
    mov r10, [rdi + H_LIST + 33 * 8]   ; list[1][0]
    mov r11d, [rdi + H_MB_ADDR]
    mov eax, esi
    shr eax, 3
    add eax, eax
    mov ebx, esi
    and ebx, 3
    shr ebx, 1
    add eax, ebx
    lea eax, [rax + r11 * 4]        ; m * 4 + b8
    mov rbx, [r10 + PIC_REFI]
    xor edi, edi                    ; l
    cmp byte [rbx + rax], 0
    jge .l
    inc edi
.l:
    push rdx
    mov rdx, [r10 + PIC_REFI + rdi * 8]
    movsx edx, byte [rdx + rax]
    mov rbx, [r10 + PIC_REFID + rdi * 8]
    mov ebx, [rbx + rax * 4]
    mov [r9], ebx
    pop rbx                         ; ref*
    test edx, edx
    jns .mv
    mov dword [rbx], -1
    mov dword [rcx], 0
    mov dword [r8], 0
    pop rbx
    ret
.mv:
    mov [rbx], edx
    mov rdx, [r10 + PIC_MV + rdi * 8]
    shl r11d, 4
    add r11d, esi
    movsx eax, word [rdx + r11 * 4]
    mov [rcx], eax
    movsx eax, word [rdx + r11 * 4 + 2]
    mov [r8], eax
    pop rbx
    ret

; min_pos(eax, edx) -> eax
minpos:
    test eax, eax
    js .max
    test edx, edx
    js .max
    cmp eax, edx
    cmovg eax, edx
    ret
.max:
    cmp eax, edx
    cmovl eax, edx
    ret

; pred_direct(rdi H, esi mask): moto diretto dei blocchi 8x8 di mask nella cache
PD_REF equ 0
PD_MVP equ 8
PD_CR equ 24
PD_CX equ 28
PD_CY equ 32
PD_CID equ 36
PD_ZERO equ 40
PD_LT equ 44
PD_B8 equ 48
PD_K equ 52
PD_CI equ 56
PD_SZ equ 64
FN(pred_direct)
pred_direct:
    PROLOG PD_SZ
    mov rbx, rdi
    mov r12d, esi
    mov rax, [rbx + H_S]
    mov r13d, [rax + SPS_DIRECT_8X8_INFERENCE]
    mov r14d, [rbx + HSH(DIRECT_SPATIAL)]
    test r14d, r14d
    jz .loop0
    ; --- spaziale: riferimenti e predittori ---
    xor r15d, r15d
.sl:
    imul ecx, r15d, 40
    lea rcx, [rbx + H_REF_CACHE + rcx]
    mov edi, 5
    cmp byte [rcx + 5], NA
    jne .sc
    xor edi, edi
.sc:
    movsx eax, byte [rcx + 1]
    movsx edx, byte [rcx + rdi]
    call minpos
    mov edx, eax
    movsx eax, byte [rcx + 8]
    call minpos
    cmp eax, -1
    jge .sr
    mov eax, -1
.sr:
    mov [rsp + PD_REF + r15 * 4], eax
    inc r15d
    cmp r15d, 2
    jl .sl
    xor eax, eax
    mov [rsp + PD_ZERO], eax
    mov [rsp + PD_MVP], rax
    mov [rsp + PD_MVP + 8], rax
    mov eax, [rsp + PD_REF]
    and eax, [rsp + PD_REF + 4]
    jns .nz
    mov qword [rsp + PD_REF], 0
    mov dword [rsp + PD_ZERO], 1
    jmp .lt
.nz:
    xor r15d, r15d
.pm:
    mov edx, [rsp + PD_REF + r15 * 4]
    test edx, edx
    js .pmn
    sub rsp, 32
    mov qword [rsp], 0
    lea rax, [rsp + 32 + PD_MVP + r15 * 8]
    mov [rsp + 8], rax
    add rax, 4
    mov [rsp + 16], rax
    mov rdi, rbx
    mov esi, r15d
    xor ecx, ecx
    xor r8d, r8d
    mov r9d, 4
    call pred_mv
    add rsp, 32
.pmn:
    inc r15d
    cmp r15d, 2
    jl .pm
.lt:
    mov rax, [rbx + H_LIST + 33 * 8]
    xor ecx, ecx
    cmp dword [rax + PIC_REF], 2
    sete cl
    mov [rsp + PD_LT], ecx
.loop0:
    mov dword [rsp + PD_B8], 0
.b8:
    mov ecx, [rsp + PD_B8]
    bt r12d, ecx
    jnc .nb8
    mov dword [rsp + PD_K], 0
.k:
    ; bx, by, blocco co-locato
    mov eax, [rsp + PD_B8]
    mov ecx, eax
    and ecx, 1
    add ecx, ecx                    ; x8
    shr eax, 1
    add eax, eax                    ; y8
    mov edx, [rsp + PD_K]
    mov r8d, edx
    and r8d, 1
    add r8d, ecx                    ; bx
    shr edx, 1
    add edx, eax                    ; by
    lea r9d, [rdx * 8 + r8 + 9]
    mov [rsp + PD_CI], r9d
    test r13d, r13d
    jz .cbr
    xor esi, esi
    test eax, eax
    jz .cb1
    mov esi, 12
.cb1:
    test ecx, ecx
    jz .cb2
    add esi, 3
.cb2:
    jmp .col
.cbr:
    lea esi, [rdx * 4 + r8]
.col:
    mov rdi, rbx
    lea rdx, [rsp + PD_CR]
    lea rcx, [rsp + PD_CX]
    lea r8, [rsp + PD_CY]
    lea r9, [rsp + PD_CID]
    call colocated
    mov r15d, [rsp + PD_CI]
    test r14d, r14d
    jz .temp
    ; colzero
    xor r10d, r10d
    cmp dword [rsp + PD_LT], 0
    jne .cz
    cmp dword [rsp + PD_CR], 0
    jne .cz
    mov eax, [rsp + PD_CX]
    inc eax
    cmp eax, 2
    ja .cz
    mov eax, [rsp + PD_CY]
    inc eax
    cmp eax, 2
    ja .cz
    inc r10d
.cz:
    xor ecx, ecx                    ; l
.sll:
    mov edx, [rsp + PD_REF + rcx * 4]
    xor eax, eax
    cmp dword [rsp + PD_ZERO], 0
    jne .sv
    test edx, edx
    js .sv
    jnz .sv1
    test r10d, r10d
    jnz .sv
.sv1:
    mov eax, [rsp + PD_MVP + rcx * 8 + 4]
    shl eax, 16
    movzx r11d, word [rsp + PD_MVP + rcx * 8]
    or eax, r11d
.sv:
    imul r11d, ecx, 40
    add r11d, r15d
    mov [rbx + H_REF_CACHE + r11], dl
    mov [rbx + H_MV_CACHE + r11 * 4], eax
    mov word [rbx + H_MVD_CACHE + r11 * 2], 0
    inc ecx
    cmp ecx, 2
    jl .sll
    jmp .dset
.temp:
    ; r0: indice in list[0] del riferimento co-locato
    xor ebp, ebp
    cmp dword [rsp + PD_CR], 0
    jl .t0
    xor ecx, ecx
.tl:
    cmp ecx, [rbx + H_LIST_LEN]
    jge .t0
    mov rax, [rbx + H_LIST + rcx * 8]
    mov eax, [rax + PIC_SERIAL]
    lea eax, [rax * 4 + 3]
    cmp eax, [rsp + PD_CID]
    je .tf
    inc ecx
    jmp .tl
.tf:
    mov ebp, ecx
.t0:
    mov r8, [rbx + H_LIST + rbp * 8]        ; p0
    mov r9, [rbx + H_LIST + 33 * 8]         ; p1
    mov eax, [r9 + PIC_POC]
    sub eax, [r8 + PIC_POC]
    call .clip128                   ; td
    mov r10d, [rsp + PD_CX]
    mov r11d, [rsp + PD_CY]
    cmp dword [r8 + PIC_REF], 2
    je .tlt
    test eax, eax
    jz .tlt
    mov edi, eax                    ; td
    mov rax, [rbx + H_CUR]
    mov eax, [rax + PIC_POC]
    sub eax, [r8 + PIC_POC]
    call .clip128
    mov esi, eax                    ; tb
    mov eax, edi
    cdq
    sub eax, edx
    sar eax, 1                      ; td / 2
    mov edx, eax
    neg edx
    cmovs edx, eax
    lea eax, [rdx + 16384]
    cdq
    idiv edi                        ; tx
    imul eax, esi
    add eax, 32
    sar eax, 6
    mov edx, -1024
    cmp eax, edx
    cmovl eax, edx
    mov edx, 1023
    cmp eax, edx
    cmovg eax, edx                  ; dsf
    mov ecx, eax
    imul eax, r10d
    add eax, 128
    sar eax, 8                      ; m0x
    imul ecx, r11d
    add ecx, 128
    sar ecx, 8                      ; m0y
    mov edx, eax
    sub edx, r10d                   ; m1x
    mov edi, ecx
    sub edi, r11d                   ; m1y
    jmp .tset
.tlt:
    mov eax, r10d
    mov ecx, r11d
    xor edx, edx
    xor edi, edi
.tset:
    shl ecx, 16
    movzx eax, ax
    or eax, ecx
    shl edi, 16
    movzx edx, dx
    or edx, edi
    mov [rbx + H_REF_CACHE + r15], bpl
    mov byte [rbx + H_REF_CACHE + 40 + r15], 0
    mov [rbx + H_MV_CACHE + r15 * 4], eax
    mov [rbx + H_MV_CACHE + 160 + r15 * 4], edx
    mov word [rbx + H_MVD_CACHE + r15 * 2], 0
    mov word [rbx + H_MVD_CACHE + 80 + r15 * 2], 0
.dset:
    mov byte [rbx + H_DIRECT_CACHE + r15], 1
    inc dword [rsp + PD_K]
    cmp dword [rsp + PD_K], 4
    jl .k
.nb8:
    inc dword [rsp + PD_B8]
    cmp dword [rsp + PD_B8], 4
    jl .b8
    EPILOG PD_SZ
.clip128:
    mov edx, -128
    cmp eax, edx
    cmovl eax, edx
    mov edx, 127
    cmp eax, edx
    cmovg eax, edx
    ret

; store_mb(rdi H, rsi m): scrive il macroblocco nelle strutture della figura
FN(store_mb)
store_mb:
    PROLOG 0
    mov rbx, rdi
    mov r12, rsi
    mov r13, [rbx + H_CUR]
    mov r14d, [rbx + H_MB_ADDR]
    mov ebp, [r12 + MBI_TYPE]
    and ebp, 15                     ; intra
    xor r15d, r15d                  ; l
.l:
    xor ecx, ecx                    ; i = y * 4 + x
.i:
    mov eax, ecx
    shr eax, 2
    mov edx, ecx
    and edx, 3
    lea r8d, [rax * 8 + rdx + 9]    ; CI(x, y)
    imul r9d, r15d, 40
    add r9d, r8d                    ; l * 40 + ci
    mov r10d, -1
    test ebp, ebp
    jnz .r
    movsx r10d, byte [rbx + H_REF_CACHE + r9]
    test r10d, r10d
    jns .r
    mov r10d, -1
.r:
    ; blocchi 8x8: x, y pari
    test ecx, 0b0101
    jnz .nb8
    shr eax, 1
    shr edx, 1
    lea eax, [rax * 2 + rdx]
    lea eax, [rax + r14 * 4]
    mov rdx, [r13 + PIC_REFI + r15 * 8]
    mov [rdx + rax], r10b
    mov r11d, -1
    test r10d, r10d
    js .rid
    imul r11d, r15d, 33
    add r11d, r10d
    mov r11, [rbx + H_LIST + r11 * 8]
    mov r11d, [r11 + PIC_SERIAL]
    lea r11d, [r11 * 4 + 3]
.rid:
    mov rdx, [r13 + PIC_REFID + r15 * 8]
    mov [rdx + rax * 4], r11d
.nb8:
    xor eax, eax
    test r10d, r10d
    js .mv
    mov eax, [rbx + H_MV_CACHE + r9 * 4]
.mv:
    mov rdx, [r13 + PIC_MV + r15 * 8]
    mov r11d, r14d
    shl r11d, 4
    add r11d, ecx
    mov [rdx + r11 * 4], eax
    xor eax, eax
    test ebp, ebp
    jnz .md
    mov ax, [rbx + H_MVD_CACHE + r9 * 2]
.md:
    mov edx, r15d
    shl edx, 4
    add edx, ecx
    mov [r12 + MBI_MVD + rdx * 2], ax
    inc ecx
    cmp ecx, 16
    jl .i
    inc r15d
    cmp r15d, 2
    jl .l
    ; coefficienti
    xor edx, edx                    ; nzmask
    xor ecx, ecx
.nz:
    mov eax, ecx
    shr eax, 2
    mov r8d, ecx
    and r8d, 3
    lea eax, [rax * 8 + r8 + 9]
    mov al, [rbx + H_NNZ_CACHE + rax]
    mov [r12 + MBI_NNZ + rcx], al
    test al, al
    jz .nz1
    bts edx, ecx
.nz1:
    inc ecx
    cmp ecx, 16
    jl .nz
    cmp dword [rbx + H_T8X8], 0
    je .nz3
    mov r8d, 0x33
    xor ecx, ecx
.nz2:
    test edx, r8d
    jz .nz2n
    or edx, r8d
.nz2n:
    shl r8d, 2
    cmp ecx, 1
    jne .nz2m
    shl r8d, 4                      ; dopo il secondo: 0x33 << 8
.nz2m:
    inc ecx
    cmp ecx, 4
    jl .nz2
.nz3:
    mov [r12 + MBI_NZMASK], dx
    ; croma
    mov al, [rbx + H_NNZ_CACHE + 40 + 9]
    mov [r12 + MBI_NNZ + 16], al
    mov al, [rbx + H_NNZ_CACHE + 40 + 10]
    mov [r12 + MBI_NNZ + 17], al
    mov al, [rbx + H_NNZ_CACHE + 40 + 17]
    mov [r12 + MBI_NNZ + 18], al
    mov al, [rbx + H_NNZ_CACHE + 40 + 18]
    mov [r12 + MBI_NNZ + 19], al
    mov al, [rbx + H_NNZ_CACHE + 80 + 9]
    mov [r12 + MBI_NNZ + 20], al
    mov al, [rbx + H_NNZ_CACHE + 80 + 10]
    mov [r12 + MBI_NNZ + 21], al
    mov al, [rbx + H_NNZ_CACHE + 80 + 17]
    mov [r12 + MBI_NNZ + 22], al
    mov al, [rbx + H_NNZ_CACHE + 80 + 18]
    mov [r12 + MBI_NNZ + 23], al
    ; diretti
    xor eax, eax
    cmp byte [rbx + H_DIRECT_CACHE + CI(0, 0)], 0
    je .d1
    or eax, 1
.d1:
    cmp byte [rbx + H_DIRECT_CACHE + CI(2, 0)], 0
    je .d2
    or eax, 2
.d2:
    cmp byte [rbx + H_DIRECT_CACHE + CI(0, 2)], 0
    je .d3
    or eax, 4
.d3:
    cmp byte [rbx + H_DIRECT_CACHE + CI(2, 2)], 0
    je .d4
    or eax, 8
.d4:
    mov [r12 + MBI_DIRECT], al
    mov eax, [rbx + H_T8X8]
    mov [r12 + MBI_T8X8], al
    mov eax, [rbx + H_MB_QP]
    mov [r12 + MBI_QP], al
    mov ecx, [rbx + H_CHROMA_QP + rax * 4]
    mov [r12 + MBI_QPC], cl
    mov ecx, [rbx + H_CHROMA_QP + 52 * 4 + rax * 4]
    mov [r12 + MBI_QPC + 1], cl
    mov eax, [rbx + HSH(DBIDC)]
    mov [r12 + MBI_DBIDC], al
    mov eax, [rbx + HSH(ALPHA_OFF)]
    mov [r12 + MBI_ALPHA], al
    mov eax, [rbx + HSH(BETA_OFF)]
    mov [r12 + MBI_BETA], al
    EPILOG 0

; =============================================================================
;  Predizione inter (8.4.2)
; =============================================================================
MP_P equ 0                          ; p[2][3][256]
MP_EMU equ 1536                     ; 32 x 24
MP_X equ 2304
MP_Y equ 2308
MP_W equ 2312
MP_HT equ 2316
MP_REF equ 2320                     ; [2]
MP_L equ 2328
MP_C equ 2332
MP_MX equ 2336
MP_MY equ 2340
MP_CX equ 2344
MP_CY equ 2348
MP_WM equ 2352
MP_SZ equ 2368
MP_ARG equ MP_SZ + 8 + 48 + 8       ; ref1, mv0*, mv1*
; mc_part(rdi H, esi x, edx y, ecx w, r8d ht, r9d ref0, [ref1], [mv0*], [mv1*])
FN(mc_part)
mc_part:
    PROLOG MP_SZ
    mov rbx, rdi
    mov eax, [rbx + H_MB_X]
    shl eax, 4
    add eax, esi
    mov [rsp + MP_X], eax
    mov eax, [rbx + H_MB_Y]
    shl eax, 4
    add eax, edx
    mov [rsp + MP_Y], eax
    mov [rsp + MP_W], ecx
    mov [rsp + MP_HT], r8d
    mov [rsp + MP_REF], r9d
    mov eax, [rsp + MP_ARG]
    mov [rsp + MP_REF + 4], eax
    mov dword [rsp + MP_L], 0
.l:
    mov ecx, [rsp + MP_L]
    movsxd rax, dword [rsp + MP_REF + rcx * 4]
    test eax, eax
    js .ln
    imul edx, ecx, 33
    add eax, edx
    mov rbp, [rbx + H_LIST + rax * 8]       ; r
    mov rax, [rsp + MP_ARG + 8 + rcx * 8]   ; mv
    movsx edx, word [rax]
    mov [rsp + MP_MX], edx
    movsx edx, word [rax + 2]
    mov [rsp + MP_MY], edx
    ; luma
    mov r12d, [rsp + MP_MX]
    sar r12d, 2
    add r12d, [rsp + MP_X]
    sub r12d, 2                     ; sx
    mov r13d, [rsp + MP_MY]
    sar r13d, 2
    add r13d, [rsp + MP_Y]
    sub r13d, 2                     ; sy
    movsxd r15, dword [rbp + PIC_STRIDE]
    cmp r12d, -PADY
    jl .le
    cmp r13d, -PADY
    jl .le
    mov eax, [rbp + PIC_W]
    add eax, PADY - 5
    sub eax, [rsp + MP_W]
    cmp r12d, eax
    jg .le
    mov eax, [rbp + PIC_H]
    add eax, PADY - 5
    sub eax, [rsp + MP_HT]
    cmp r13d, eax
    jg .le
    lea eax, [r13 + 2]
    cdqe
    imul rax, r15
    movsxd rdx, r12d
    add rax, rdx
    mov r14, [rbp + PIC_Y]
    lea r14, [r14 + rax + 2]
    jmp .lm
.le:
    lea rdi, [rsp + MP_EMU]
    mov esi, 32
    mov rdx, [rbp + PIC_Y]
    mov ecx, r15d
    mov r8d, [rbp + PIC_W]
    mov r9d, [rbp + PIC_H]
    mov eax, [rsp + MP_W]
    add eax, 5
    mov r10d, [rsp + MP_HT]
    add r10d, 5
    sub rsp, 32
    mov [rsp], r12d
    mov [rsp + 8], r13d
    mov [rsp + 16], eax
    mov [rsp + 24], r10d
    call emu_edge
    add rsp, 32
    lea r14, [rsp + MP_EMU + 2 * 32 + 2]
    mov r15d, 32
.lm:
    imul edi, [rsp + MP_L], 768
    lea rdi, [rsp + MP_P + rdi]
    mov esi, 16
    mov rdx, r14
    mov ecx, r15d
    mov r8d, [rsp + MP_W]
    mov r9d, [rsp + MP_HT]
    mov eax, [rsp + MP_MX]
    and eax, 3
    mov r10d, [rsp + MP_MY]
    and r10d, 3
    sub rsp, 16
    mov [rsp], eax
    mov [rsp + 8], r10d
    call mc_luma_blk
    add rsp, 16
    ; croma
    mov eax, [rsp + MP_X]
    shr eax, 1
    mov edx, [rsp + MP_MX]
    sar edx, 3
    add eax, edx
    mov [rsp + MP_CX], eax
    mov eax, [rsp + MP_Y]
    shr eax, 1
    mov edx, [rsp + MP_MY]
    sar edx, 3
    add eax, edx
    mov [rsp + MP_CY], eax
    mov dword [rsp + MP_C], 0
.c:
    mov r14, [rbp + PIC_U]
    cmp dword [rsp + MP_C], 0
    je .cu
    mov r14, [rbp + PIC_V]
.cu:
    movsxd r15, dword [rbp + PIC_CSTRIDE]
    mov r12d, [rsp + MP_CX]
    mov r13d, [rsp + MP_CY]
    cmp r12d, -(PADY / 2)
    jl .ce
    cmp r13d, -(PADY / 2)
    jl .ce
    mov eax, [rbp + PIC_W]
    shr eax, 1
    add eax, PADY / 2 - 1
    mov edx, [rsp + MP_W]
    shr edx, 1
    sub eax, edx
    cmp r12d, eax
    jg .ce
    mov eax, [rbp + PIC_H]
    shr eax, 1
    add eax, PADY / 2 - 1
    mov edx, [rsp + MP_HT]
    shr edx, 1
    sub eax, edx
    cmp r13d, eax
    jg .ce
    movsxd rax, r13d
    imul rax, r15
    movsxd rdx, r12d
    add rax, rdx
    add r14, rax
    jmp .cm
.ce:
    lea rdi, [rsp + MP_EMU]
    mov esi, 32
    mov rdx, r14
    mov ecx, r15d
    mov r8d, [rbp + PIC_W]
    shr r8d, 1
    mov r9d, [rbp + PIC_H]
    shr r9d, 1
    mov eax, [rsp + MP_W]
    shr eax, 1
    inc eax
    mov r10d, [rsp + MP_HT]
    shr r10d, 1
    inc r10d
    sub rsp, 32
    mov [rsp], r12d
    mov [rsp + 8], r13d
    mov [rsp + 16], eax
    mov [rsp + 24], r10d
    call emu_edge
    add rsp, 32
    lea r14, [rsp + MP_EMU]
    mov r15d, 32
.cm:
    imul edi, [rsp + MP_L], 768
    mov eax, [rsp + MP_C]
    inc eax
    shl eax, 8
    add edi, eax
    lea rdi, [rsp + MP_P + rdi]
    mov esi, 16
    mov rdx, r14
    mov ecx, r15d
    mov r8d, [rsp + MP_W]
    shr r8d, 1
    mov r9d, [rsp + MP_HT]
    shr r9d, 1
    mov eax, [rsp + MP_MX]
    and eax, 7
    mov r10d, [rsp + MP_MY]
    and r10d, 7
    sub rsp, 16
    mov [rsp], eax
    mov [rsp + 8], r10d
    call mc_chroma_blk
    add rsp, 16
    inc dword [rsp + MP_C]
    cmp dword [rsp + MP_C], 2
    jl .c
.ln:
    inc dword [rsp + MP_L]
    cmp dword [rsp + MP_L], 2
    jl .l
    ; --- pesi ---
    mov rax, [rbx + H_P]
    mov ecx, [rax + PPS_WEIGHTED_PRED]
    cmp dword [rbx + HSH(SLICE_TYPE)], SL_B
    jne .wm
    mov ecx, [rax + PPS_WEIGHTED_BIPRED_IDC]
.wm:
    cmp ecx, 2
    jne .wm1
    mov eax, [rsp + MP_REF]
    or eax, [rsp + MP_REF + 4]
    jns .wm1
    xor ecx, ecx
.wm1:
    mov [rsp + MP_WM], ecx
    mov dword [rsp + MP_C], 0
.pc:
    mov r12d, 0                     ; logwd
    mov r13d, 1                     ; w0
    mov r14d, 1                     ; w1
    xor r15d, r15d                  ; o0
    xor ebp, ebp                    ; o1
    mov ecx, [rsp + MP_C]
    cmp dword [rsp + MP_WM], 1
    jne .w2
    mov r12d, [rbx + HSH(LUMA_LOG2_WD)]
    test ecx, ecx
    jz .w1a
    mov r12d, [rbx + HSH(CHROMA_LOG2_WD)]
.w1a:
    mov eax, [rsp + MP_REF]
    test eax, eax
    js .w1b
    imul eax, eax, 3
    add eax, ecx
    movsx r13d, word [rbx + HSH(WT) + rax * 4]
    movsx r15d, word [rbx + HSH(WT) + rax * 4 + 2]
.w1b:
    mov eax, [rsp + MP_REF + 4]
    test eax, eax
    js .wd
    add eax, 32
    imul eax, eax, 3
    add eax, ecx
    movsx r14d, word [rbx + HSH(WT) + rax * 4]
    movsx ebp, word [rbx + HSH(WT) + rax * 4 + 2]
    jmp .wd
.w2:
    cmp dword [rsp + MP_WM], 2
    jne .wd
    mov r12d, 5
    mov eax, [rsp + MP_REF]
    shl eax, 5
    add eax, [rsp + MP_REF + 4]
    mov r13d, [rbx + H_IMPLICIT_W + rax * 4]
    mov r14d, 64
    sub r14d, r13d
.wd:
    ; destinazione
    mov rax, [rbx + H_CUR]
    test ecx, ecx
    jnz .dc
    movsxd rsi, dword [rax + PIC_STRIDE]
    mov rdi, [rax + PIC_Y]
    mov edx, [rsp + MP_Y]
    imul rdx, rsi
    add rdi, rdx
    mov edx, [rsp + MP_X]
    add rdi, rdx
    mov r8d, [rsp + MP_W]
    mov r9d, [rsp + MP_HT]
    jmp .dd
.dc:
    movsxd rsi, dword [rax + PIC_CSTRIDE]
    mov rdi, [rax + PIC_U]
    cmp ecx, 1
    je .dc1
    mov rdi, [rax + PIC_V]
.dc1:
    mov edx, [rsp + MP_Y]
    shr edx, 1
    imul rdx, rsi
    add rdi, rdx
    mov edx, [rsp + MP_X]
    shr edx, 1
    add rdi, rdx
    mov r8d, [rsp + MP_W]
    shr r8d, 1
    mov r9d, [rsp + MP_HT]
    shr r9d, 1
.dd:
    shl ecx, 8
    xor edx, edx
    cmp dword [rsp + MP_REF], 0
    jl .p0
    lea rdx, [rsp + MP_P + rcx]
.p0:
    xor r10d, r10d
    cmp dword [rsp + MP_REF + 4], 0
    jl .p1
    lea r10, [rsp + MP_P + 768 + rcx]
.p1:
    mov rcx, r10
    xor eax, eax
    cmp dword [rsp + MP_WM], 0
    setne al
    sub rsp, 48
    mov [rsp], r12d
    mov [rsp + 8], r13d
    mov [rsp + 16], r14d
    mov [rsp + 24], r15d
    mov [rsp + 32], ebp
    mov [rsp + 40], eax
    call put_pred
    add rsp, 48
    inc dword [rsp + MP_C]
    cmp dword [rsp + MP_C], 3
    jl .pc
    EPILOG MP_SZ

; mc_cache(rdi H, esi x, edx y, ecx w, r8d ht): in blocchi 4x4
FN(mc_cache)
mc_cache:
    sub rsp, 40
    lea eax, [rdx * 8 + rsi + 9]
    lea r10, [rdi + H_MV_CACHE + rax * 4]
    mov [rsp + 8], r10
    add r10, 160
    mov [rsp + 16], r10
    movsx r10d, byte [rdi + H_REF_CACHE + 40 + rax]
    mov [rsp], r10d
    movsx r9d, byte [rdi + H_REF_CACHE + rax]
    shl esi, 2
    shl edx, 2
    shl ecx, 2
    shl r8d, 2
    call mc_part
    add rsp, 40
    ret

; inter_pred_mb(rdi H, rsi m)
FN(inter_pred_mb)
inter_pred_mb:
    PROLOG 0
    mov rbx, rdi
    mov r12d, [rsi + MBI_TYPE]
    mov rax, [rbx + H_S]
    mov r13d, [rax + SPS_DIRECT_8X8_INFERENCE]
    mov r14d, [rbx + HSH(SLICE_TYPE)]
%macro MCC 4
    mov rdi, rbx
    mov esi, %1
    mov edx, %2
    mov ecx, %3
    mov r8d, %4
    call mc_cache
%endmacro
    test r12d, 0x200
    jz .n1
    xor r15d, r15d
.d8:
    mov ebp, r15d
    and ebp, 1
    add ebp, ebp                    ; x
    mov eax, r15d
    shr eax, 1
    add eax, eax
    mov r12d, eax                   ; y
    test r13d, r13d
    jz .d4
    MCC ebp, r12d, 2, 2
    jmp .d8n
.d4:
    MCC ebp, r12d, 1, 1
    lea eax, [rbp + 1]
    MCC eax, r12d, 1, 1
    lea eax, [r12 + 1]
    MCC ebp, eax, 1, 1
    lea eax, [rbp + 1]
    lea edx, [r12 + 1]
    MCC eax, edx, 1, 1
.d8n:
    inc r15d
    cmp r15d, 4
    jl .d8
    jmp .ret
.n1:
    test r12d, 0x10
    jz .n2
    MCC 0, 0, 4, 4
    jmp .ret
.n2:
    test r12d, 0x20
    jz .n3
    MCC 0, 0, 4, 2
    MCC 0, 2, 4, 2
    jmp .ret
.n3:
    test r12d, 0x40
    jz .n4
    MCC 0, 0, 2, 4
    MCC 2, 0, 2, 4
    jmp .ret
.n4:
    xor r15d, r15d
.s8:
    mov ebp, r15d
    and ebp, 1
    add ebp, ebp                    ; x
    mov eax, r15d
    shr eax, 1
    add eax, eax
    mov r12d, eax                   ; y
    mov eax, [rbx + H_SUB_TYPE + r15 * 4]
    cmp r14d, SL_B
    jne .sp
    test eax, eax
    jnz .sb
    mov eax, 3
    test r13d, r13d
    jz .sd
    xor eax, eax
    jmp .sd
.sb:
    lea rcx, [ht_b_sub]
    movzx eax, byte [rcx + rax * 2]
    jmp .sd
.sp:
    lea rcx, [ht_p_sub]
    movzx eax, byte [rcx + rax * 2]
.sd:
    test eax, eax
    jnz .s1
    MCC ebp, r12d, 2, 2
    jmp .s8n
.s1:
    cmp eax, 1
    jne .s2
    MCC ebp, r12d, 2, 1
    lea eax, [r12 + 1]
    MCC ebp, eax, 2, 1
    jmp .s8n
.s2:
    cmp eax, 2
    jne .s3
    MCC ebp, r12d, 1, 2
    lea eax, [rbp + 1]
    MCC eax, r12d, 1, 2
    jmp .s8n
.s3:
    MCC ebp, r12d, 1, 1
    lea eax, [rbp + 1]
    MCC eax, r12d, 1, 1
    lea eax, [r12 + 1]
    MCC ebp, eax, 1, 1
    lea eax, [rbp + 1]
    lea edx, [r12 + 1]
    MCC eax, edx, 1, 1
.s8n:
    inc r15d
    cmp r15d, 4
    jl .s8
.ret:
    EPILOG 0

; =============================================================================
;  CABAC: inizializzazione (9.3.1)
; =============================================================================
; cabac_init_ctx(rdi H)
FN(cabac_init_ctx)
cabac_init_ctx:
    push rbx
    mov rbx, rdi
    xor ecx, ecx                    ; k
    mov eax, [rbx + HSH(SLICE_TYPE)]
    cmp eax, SL_I
    je .k
    cmp eax, SL_SI
    je .k
    mov ecx, [rbx + HSH(CABAC_INIT_IDC)]
    inc ecx
.k:
    imul ecx, ecx, 460 * 2
    lea r8, [ht_cabac_mn]
    add r8, rcx
    mov rax, [rbx + H_P]
    mov r9d, [rax + PPS_PIC_INIT_QP]
    add r9d, [rbx + HSH(QP_DELTA)]
    xor eax, eax
    cmp r9d, 0
    cmovl r9d, eax
    mov eax, 51
    cmp r9d, eax
    cmovg r9d, eax                  ; qp
    xor ecx, ecx
.l:
    movsx eax, byte [r8 + rcx * 2]  ; m
    imul eax, r9d
    sar eax, 4
    movsx edx, byte [r8 + rcx * 2 + 1]
    add eax, edx                    ; pre
    mov edx, 1
    cmp eax, edx
    cmovl eax, edx
    mov edx, 126
    cmp eax, edx
    cmovg eax, edx
    cmp eax, 63
    jg .hi
    mov edx, 63
    sub edx, eax
    add edx, edx
    jmp .st
.hi:
    lea edx, [rax - 64]
    lea edx, [rdx * 2 + 1]
.st:
    mov [rbx + H_CTX + rcx], dl
    inc ecx
    cmp ecx, 460
    jl .l
    pop rbx
    ret

; cabac_init_engine(rdi H)
FN(cabac_init_engine)
cabac_init_engine:
    push rbx
    mov rbx, rdi
    mov rax, [rbx + H_BR + 8]
    add rax, 7
    and rax, -8
    mov [rbx + H_BR + 8], rax
    mov dword [rbx + H_C_RANGE], 510
    mov ecx, 9
    call rd_bits
    mov [rbx + H_C_OFF], eax
    pop rbx
    ret

; =============================================================================
;  Macroblocco (7.3.5)
; =============================================================================
DM_T equ 0
DM_IT equ 4
DM_NREF equ 8                       ; [2]
DM_ALL8 equ 16
DM_DMASK equ 20
DM_I equ 24
DM_L equ 28
DM_P equ 32
DM_X equ 36
DM_Y equ 40
DM_W equ 44
DM_HH equ 48
DM_SHAPE equ 52
DM_MX equ 56
DM_MY equ 60
DM_DX equ 64
DM_DY equ 68
DM_SAVE1 equ 72
DM_SAVE3 equ 76
DM_SUB equ 80
DM_LISTS equ 84
DM_R equ 88
DM_J equ 92
DM_N equ 96
DM_SZ equ 112

; chiama fill_rect8(ref_cache[%1], %2, %3, %4, %5, %6)
%macro FREF 6
    mov edi, %1
    imul edi, edi, 40
    lea rdi, [rbx + H_REF_CACHE + rdi]
    mov esi, %2
    mov edx, %3
    mov ecx, %4
    mov r8d, %5
    mov r9d, %6
    call fill_rect8
%endmacro

; legge rif. e vettore di una partizione: l in DM_L, x, y, w, hh, shape nei locali, r in DM_R
dm_mv:
    ; pred_mv(H, l, r, x, y, w, shape, &mx, &my)
    sub rsp, 32
    mov eax, [rsp + 8 + 32 + DM_SHAPE]
    mov [rsp], eax
    lea rax, [rsp + 8 + 32 + DM_MX]
    mov [rsp + 8], rax
    lea rax, [rsp + 8 + 32 + DM_MY]
    mov [rsp + 16], rax
    mov rdi, rbx
    mov esi, [rsp + 8 + 32 + DM_L]
    mov edx, [rsp + 8 + 32 + DM_R]
    mov ecx, [rsp + 8 + 32 + DM_X]
    mov r8d, [rsp + 8 + 32 + DM_Y]
    mov r9d, [rsp + 8 + 32 + DM_W]
    call pred_mv
    mov rdi, rbx
    mov esi, [rsp + 8 + 32 + DM_L]
    xor edx, edx
    mov ecx, [rsp + 8 + 32 + DM_X]
    mov r8d, [rsp + 8 + 32 + DM_Y]
    call read_mvd
    mov [rsp + 8 + 32 + DM_DX], eax
    mov rdi, rbx
    mov esi, [rsp + 8 + 32 + DM_L]
    mov edx, 1
    mov ecx, [rsp + 8 + 32 + DM_X]
    mov r8d, [rsp + 8 + 32 + DM_Y]
    call read_mvd
    mov [rsp + 8 + 32 + DM_DY], eax
    ; fill_mv
    imul edi, [rsp + 8 + 32 + DM_L], 160
    lea rdi, [rbx + H_MV_CACHE + rdi]
    mov esi, [rsp + 8 + 32 + DM_X]
    mov edx, [rsp + 8 + 32 + DM_Y]
    mov ecx, [rsp + 8 + 32 + DM_W]
    mov r8d, [rsp + 8 + 32 + DM_HH]
    mov r9d, [rsp + 8 + 32 + DM_MX]
    add r9d, [rsp + 8 + 32 + DM_DX]
    mov eax, [rsp + 8 + 32 + DM_MY]
    add eax, [rsp + 8 + 32 + DM_DY]
    mov [rsp], eax
    call fill_mv
    imul edi, [rsp + 8 + 32 + DM_L], 80
    lea rdi, [rbx + H_MVD_CACHE + rdi]
    mov esi, [rsp + 8 + 32 + DM_X]
    mov edx, [rsp + 8 + 32 + DM_Y]
    mov ecx, [rsp + 8 + 32 + DM_W]
    mov r8d, [rsp + 8 + 32 + DM_HH]
    mov r9d, [rsp + 8 + 32 + DM_DX]
    mov eax, [rsp + 8 + 32 + DM_DY]
    mov [rsp], eax
    call fill_mvd
    add rsp, 32
    ret

align 4
p_types: dd 0x1010, 0x5020, 0x5040, 0x80, 0x480

; decode_mb(rdi H, esi skip) -> eax 0 / -1
FN(decode_mb)
decode_mb:
    PROLOG DM_SZ
    mov rbx, rdi
    mov ebp, esi                    ; skip
    movsxd r12, dword [rbx + H_MB_ADDR]
    shl r12, 7
    add r12, [rbx + H_MBI]          ; m
    mov r13d, [rbx + HSH(SLICE_TYPE)]
    mov rax, [rbx + H_P]
    mov r14d, [rax + PPS_CABAC]
    ; azzera coefficienti e DC
    pxor xmm0, xmm0
    xor eax, eax
.z:
    movdqu [rbx + H_COEF + rax], xmm0
    add eax, 16
    cmp eax, 864
    jl .z
    xor eax, eax
    mov [rbx + H_T8X8], eax
    mov [rbx + H_CBP], eax
    mov [r12 + MBI_CPM], al
    mov [r12 + MBI_CBP], al
    mov [r12 + MBI_DCF], al
    mov rax, -1
    mov [r12 + MBI_IPM], rax
    mov [r12 + MBI_IPM + 8], rax
    ; interno delle cache
    xor ecx, ecx
.ic:
    lea eax, [rcx * 8 + 9]
    mov dword [rbx + H_REF_CACHE + rax], -0x01010102
    mov dword [rbx + H_REF_CACHE + 40 + rax], -0x01010102
    mov qword [rbx + H_MVD_CACHE + rax * 2], 0
    mov qword [rbx + H_MVD_CACHE + 80 + rax * 2], 0
    mov dword [rbx + H_DIRECT_CACHE + rax], 0
    inc ecx
    cmp ecx, 4
    jl .ic
    test ebp, ebp
    jz .coded
    ; --- saltato ---
    cmp r13d, SL_B
    jne .skp
    mov dword [r12 + MBI_TYPE], 0x310
    mov rdi, rbx
    mov esi, 15
    call pred_direct
    jmp .skd
.skp:
    mov dword [r12 + MBI_TYPE], 0x1110
    mov rdi, rbx
    lea rsi, [rsp + DM_MX]
    lea rdx, [rsp + DM_MY]
    call pred_pskip
    FREF 0, 0, 0, 4, 4, 0
    lea rdi, [rbx + H_MV_CACHE]
    xor esi, esi
    xor edx, edx
    mov ecx, 4
    mov r8d, 4
    mov r9d, [rsp + DM_MX]
    mov eax, [rsp + DM_MY]
    sub rsp, 16
    mov [rsp], eax
    call fill_mv
    add rsp, 16
    FREF 1, 0, 0, 4, 4, -1
.skd:
    mov dword [rbx + H_LAST_DQP], 0
    pxor xmm0, xmm0
    lea rdi, [rbx + H_NNZ_CACHE]
    xor eax, eax
.skz:
    movdqu [rdi + rax], xmm0
    add eax, 16
    cmp eax, 112
    jl .skz
    movq [rdi + 112], xmm0
    mov rdi, rbx
    mov rsi, r12
    call inter_pred_mb
    mov rdi, rbx
    mov rsi, r12
    call store_mb
    jmp .ok
.coded:
    mov rdi, rbx
    call read_mb_type
    mov [rsp + DM_T], eax
    mov ecx, -1                     ; it
    cmp r13d, SL_I
    jne .t1
    mov ecx, eax
    jmp .t3
.t1:
    cmp r13d, SL_B
    je .t2
    cmp r13d, SL_SI
    je .tsi
    cmp eax, 5
    jl .t3
    lea ecx, [rax - 5]
    jmp .t3
.t2:
    cmp eax, 23
    jl .t3
    lea ecx, [rax - 23]
    jmp .t3
.tsi:
    test eax, eax
    jz .err
    lea ecx, [rax - 1]
.t3:
    mov [rsp + DM_IT], ecx
    cmp ecx, 25
    jg .err
    cmp r13d, SL_B
    jne .t4
    cmp eax, 48
    jg .err
.t4:
    cmp r13d, SL_P
    jne .t5
    cmp eax, 30
    jg .err
.t5:
    cmp ecx, 25
    jne .npcm
    ; --- I_PCM ---
    mov dword [r12 + MBI_TYPE], 8
    mov rax, [rbx + H_BR + 8]
    add rax, 7
    and rax, -8
    mov rsi, rax
    shr rsi, 3
    add rsi, [rbx + H_BR]           ; byte dei campioni
    add rax, 384 * 8
    mov [rbx + H_BR + 8], rax
    mov r8, [rbx + H_CUR]
    movsxd r9, dword [r8 + PIC_STRIDE]
    mov rdi, [r8 + PIC_Y]
    mov eax, [rbx + H_MB_Y]
    shl eax, 4
    imul rax, r9
    add rdi, rax
    mov eax, [rbx + H_MB_X]
    shl eax, 4
    add rdi, rax
    mov ecx, 16
.pcy:
    movdqu xmm0, [rsi]
    movdqu [rdi], xmm0
    add rsi, 16
    add rdi, r9
    dec ecx
    jnz .pcy
    movsxd r9, dword [r8 + PIC_CSTRIDE]
    mov rdi, [r8 + PIC_U]
    call .pcc
    mov rdi, [r8 + PIC_V]
    call .pcc
    test r14d, r14d
    jz .pcn
    mov rdi, rbx
    call cabac_init_engine
.pcn:
    mov eax, 0x10101010
    xor ecx, ecx
.pcz:
    lea edx, [rcx * 8 + 9]
    mov [rbx + H_NNZ_CACHE + rdx], eax
    mov [rbx + H_NNZ_CACHE + 40 + rdx], eax
    mov [rbx + H_NNZ_CACHE + 80 + rdx], eax
    inc ecx
    cmp ecx, 4
    jl .pcz
    mov byte [r12 + MBI_DCF], 7
    mov byte [r12 + MBI_CBP], 0x2f
    mov dword [rbx + H_LAST_DQP], 0
    mov rdi, rbx
    mov rsi, r12
    call store_mb
    mov byte [r12 + MBI_QP], 0
    mov eax, [rbx + H_CHROMA_QP]
    mov [r12 + MBI_QPC], al
    mov eax, [rbx + H_CHROMA_QP + 52 * 4]
    mov [r12 + MBI_QPC + 1], al
    mov word [r12 + MBI_NZMASK], 0xffff
    jmp .ok
.npcm:
    test ecx, ecx
    js .inter
    ; --- intra ---
    test ecx, ecx
    jnz .i16
    mov dword [r12 + MBI_TYPE], 1
    mov rax, [rbx + H_P]
    cmp dword [rax + PPS_TRANSFORM_8X8_MODE], 0
    je .i4
    mov rdi, rbx
    call read_t8x8
    test eax, eax
    jz .i4
    mov dword [rbx + H_T8X8], 1
    mov dword [r12 + MBI_TYPE], 2
.i4:
    mov dword [rsp + DM_I], 0
.ipl:
    mov eax, [rsp + DM_I]
    cmp dword [rbx + H_T8X8], 0
    je .ip4
    mov ecx, eax
    and ecx, 1
    add ecx, ecx
    shr eax, 1
    add eax, eax
    jmp .ipx
.ip4:
    lea rcx, [ht_blk_order]
    movzx eax, byte [rcx + rax]
    mov ecx, eax
    and ecx, 3
    shr eax, 2
.ipx:
    mov [rsp + DM_X], ecx
    mov [rsp + DM_Y], eax
    lea edx, [rax * 8 + rcx + 9]    ; CI(x, y)
    movsx esi, byte [rbx + H_IPM_CACHE + rdx - 1]
    movsx eax, byte [rbx + H_IPM_CACHE + rdx - 8]
    mov ecx, esi
    or ecx, eax
    js .ip2
    cmp esi, eax
    cmovg esi, eax
    jmp .ipr
.ip2:
    mov esi, 2
.ipr:
    mov rdi, rbx
    call read_ipm
    mov ecx, [rsp + DM_X]
    mov edx, [rsp + DM_Y]
    lea r8d, [rdx * 8 + rcx + 9]
    lea r9d, [rdx * 4 + rcx]
    mov [rbx + H_IPM_CACHE + r8], al
    mov [r12 + MBI_IPM + r9], al
    cmp dword [rbx + H_T8X8], 0
    je .ipn
    mov [rbx + H_IPM_CACHE + r8 + 1], al
    mov [rbx + H_IPM_CACHE + r8 + 8], al
    mov [rbx + H_IPM_CACHE + r8 + 9], al
    mov [r12 + MBI_IPM + r9 + 1], al
    mov [r12 + MBI_IPM + r9 + 4], al
    mov [r12 + MBI_IPM + r9 + 5], al
.ipn:
    inc dword [rsp + DM_I]
    mov eax, 16
    cmp dword [rbx + H_T8X8], 0
    je .ipc
    mov eax, 4
.ipc:
    cmp [rsp + DM_I], eax
    jl .ipl
    jmp .icm
.i16:
    mov dword [r12 + MBI_TYPE], 4
    lea eax, [rcx - 1]
    mov edx, eax
    and edx, 3
    mov [rbx + H_MB_TYPE_I16_MODE], edx
    shr eax, 2
    xor edx, edx
    mov r8d, 3
    div r8d
    shl edx, 4
    cmp ecx, 13
    jl .i16c
    or edx, 15
.i16c:
    mov [rbx + H_CBP], edx
.icm:
    mov rdi, rbx
    call read_chroma_mode
    cmp eax, 3
    ja .err
    mov [rbx + H_INTRA_CHROMA], eax
    mov [r12 + MBI_CPM], al
    FREF 0, 0, 0, 4, 4, -1
    FREF 1, 0, 0, 4, 4, -1
    jmp .cbp
.inter:
    ; --- inter ---
    mov eax, [rsp + DM_T]
    cmp r13d, SL_B
    jne .ptp
    mov ecx, 0x210
    test eax, eax
    jz .tset
    mov ecx, 0x80
    cmp eax, 22
    je .tset
    lea rcx, [ht_b_types]
    mov ecx, [rcx + rax * 4]
    jmp .tset
.ptp:
    lea rcx, [p_types]
    mov ecx, [rcx + rax * 4]
.tset:
    mov [r12 + MBI_TYPE], ecx
    mov eax, [rbx + HSH(NUM_REF_IDX_ACTIVE)]
    mov [rsp + DM_NREF], eax
    mov eax, [rbx + HSH(NUM_REF_IDX_ACTIVE) + 4]
    mov [rsp + DM_NREF + 4], eax
    mov dword [rsp + DM_ALL8], 1
    mov rax, [rbx + H_S]
    mov r15d, [rax + SPS_DIRECT_8X8_INFERENCE]
    test ecx, 0x200
    jz .n8
    mov rdi, rbx
    mov esi, 15
    call pred_direct
    test r15d, r15d
    jnz .icbp
    mov dword [rsp + DM_ALL8], 0
    jmp .icbp
.n8:
    test ecx, 0x80
    jz .parts
    ; --- 8x8 ---
    mov dword [rsp + DM_DMASK], 0
    mov dword [rsp + DM_I], 0
.st:
    mov rdi, rbx
    call read_sub_type
    mov ecx, [rsp + DM_I]
    mov [rbx + H_SUB_TYPE + rcx * 4], eax
    cmp r13d, SL_B
    jne .stp
    cmp eax, 12
    ja .err
    test eax, eax
    jnz .stb
    bts dword [rsp + DM_DMASK], ecx
    test r15d, r15d
    jnz .stn
    mov dword [rsp + DM_ALL8], 0
    jmp .stn
.stb:
    lea rdx, [ht_b_sub]
    cmp byte [rdx + rax * 2], 0
    je .stn
    mov dword [rsp + DM_ALL8], 0
    jmp .stn
.stp:
    cmp eax, 3
    ja .err
    lea rdx, [ht_p_sub]
    cmp byte [rdx + rax * 2], 0
    je .stn
    mov dword [rsp + DM_ALL8], 0
.stn:
    inc dword [rsp + DM_I]
    cmp dword [rsp + DM_I], 4
    jl .st
    mov esi, [rsp + DM_DMASK]
    test esi, esi
    jz .s8r
    mov rdi, rbx
    call pred_direct
.s8r:
    ; riferimenti
    mov dword [rsp + DM_L], 0
.s8rl:
    mov dword [rsp + DM_I], 0
.s8ri:
    mov ecx, [rsp + DM_I]
    bt dword [rsp + DM_DMASK], ecx
    jc .s8rn
    call .sub                       ; eax = sub, edx = liste
    mov eax, ecx
    and eax, 1
    add eax, eax
    mov [rsp + DM_X], eax
    mov eax, ecx
    shr eax, 1
    add eax, eax
    mov [rsp + DM_Y], eax
    mov eax, -1
    mov ecx, [rsp + DM_L]
    bt edx, ecx
    jnc .s8rs
    xor eax, eax
    cmp dword [rsp + DM_NREF + rcx * 4], 1
    jle .s8rs
    test dword [r12 + MBI_TYPE], 0x400
    jnz .s8rs
    mov rdi, rbx
    mov esi, ecx
    mov edx, [rsp + DM_X]
    mov ecx, [rsp + DM_Y]
    call read_ref
.s8rs:
    mov ecx, [rsp + DM_L]
    test eax, eax
    jle .s8rf
    cmp eax, [rsp + DM_NREF + rcx * 4]
    jge .err
.s8rf:
    mov [rsp + DM_R], eax
    FREF ecx, [rsp + DM_X], [rsp + DM_Y], 2, 2, [rsp + DM_R]
.s8rn:
    inc dword [rsp + DM_I]
    cmp dword [rsp + DM_I], 4
    jl .s8ri
    inc dword [rsp + DM_L]
    cmp dword [rsp + DM_L], 2
    jl .s8rl
    ; vettori
    mov dword [rsp + DM_L], 0
.s8ml:
    imul eax, [rsp + DM_L], 40
    lea r15, [rbx + H_REF_CACHE + rax]      ; rc
    movsx eax, byte [r15 + CI(2, 0)]
    mov [rsp + DM_SAVE1], eax
    movsx eax, byte [r15 + CI(2, 2)]
    mov [rsp + DM_SAVE3], eax
    mov byte [r15 + CI(2, 0)], NA
    mov byte [r15 + CI(2, 2)], NA
    mov dword [rsp + DM_I], 0
.s8mi:
    mov ecx, [rsp + DM_I]
    cmp ecx, 1
    jne .r1
    mov eax, [rsp + DM_SAVE1]
    mov [r15 + CI(2, 0)], al
.r1:
    cmp ecx, 3
    jne .r3
    mov eax, [rsp + DM_SAVE3]
    mov [r15 + CI(2, 2)], al
.r3:
    bt dword [rsp + DM_DMASK], ecx
    jc .s8mn
    call .sub
    mov [rsp + DM_SUB], eax
    mov ecx, [rsp + DM_L]
    bt edx, ecx
    jnc .s8mn
    mov ecx, [rsp + DM_I]
    mov eax, ecx
    and eax, 1
    add eax, eax
    mov r8d, eax                    ; x
    mov eax, ecx
    shr eax, 1
    add eax, eax                    ; y
    lea ecx, [rax * 8 + r8 + 9]
    movsx ecx, byte [r15 + rcx]
    mov [rsp + DM_R], ecx
    mov [rsp + DM_N], eax           ; (y temporaneo)
    mov [rsp + DM_P], r8d           ; (x temporaneo)
    mov dword [rsp + DM_J], 0
.s8j:
    mov eax, [rsp + DM_P]
    mov [rsp + DM_X], eax
    mov eax, [rsp + DM_N]
    mov [rsp + DM_Y], eax
    mov dword [rsp + DM_W], 2
    mov dword [rsp + DM_HH], 2
    mov dword [rsp + DM_SHAPE], 0
    mov eax, [rsp + DM_SUB]
    mov ecx, [rsp + DM_J]
    cmp eax, 1
    jne .j2
    add [rsp + DM_Y], ecx
    mov dword [rsp + DM_HH], 1
    jmp .jm
.j2:
    cmp eax, 2
    jne .j3
    add [rsp + DM_X], ecx
    mov dword [rsp + DM_W], 1
    jmp .jm
.j3:
    cmp eax, 3
    jne .jm
    mov edx, ecx
    and edx, 1
    add [rsp + DM_X], edx
    shr ecx, 1
    add [rsp + DM_Y], ecx
    mov dword [rsp + DM_W], 1
    mov dword [rsp + DM_HH], 1
.jm:
    call dm_mv
    inc dword [rsp + DM_J]
    mov eax, [rsp + DM_SUB]
    mov ecx, 1
    test eax, eax
    jz .jc
    mov ecx, 4
    cmp eax, 3
    je .jc
    mov ecx, 2
.jc:
    cmp [rsp + DM_J], ecx
    jl .s8j
.s8mn:
    inc dword [rsp + DM_I]
    cmp dword [rsp + DM_I], 4
    jl .s8mi
    inc dword [rsp + DM_L]
    cmp dword [rsp + DM_L], 2
    jl .s8ml
    jmp .icbp
.parts:
    ; --- 16x16, 16x8, 8x16 ---
    mov dword [rsp + DM_L], 0
.prl:
    mov dword [rsp + DM_P], 0
.prp:
    call .geom
    mov eax, -1
    mov ecx, [rsp + DM_L]
    mov edx, 0x1000
    cmp dword [rsp + DM_P], 0
    je .pf
    mov edx, 0x4000
.pf:
    shl edx, cl
    test [r12 + MBI_TYPE], edx
    jz .prs
    xor eax, eax
    cmp dword [rsp + DM_NREF + rcx * 4], 1
    jle .prs
    mov rdi, rbx
    mov esi, ecx
    mov edx, [rsp + DM_X]
    mov ecx, [rsp + DM_Y]
    call read_ref
.prs:
    mov ecx, [rsp + DM_L]
    test eax, eax
    jle .prf
    cmp eax, [rsp + DM_NREF + rcx * 4]
    jge .err
.prf:
    mov [rsp + DM_R], eax
    FREF ecx, [rsp + DM_X], [rsp + DM_Y], [rsp + DM_W], [rsp + DM_HH], [rsp + DM_R]
    inc dword [rsp + DM_P]
    call .np
    cmp [rsp + DM_P], eax
    jl .prp
    inc dword [rsp + DM_L]
    cmp dword [rsp + DM_L], 2
    jl .prl
    mov dword [rsp + DM_L], 0
.pml:
    mov dword [rsp + DM_P], 0
.pmp:
    call .geom
    mov ecx, [rsp + DM_L]
    mov edx, 0x1000
    cmp dword [rsp + DM_P], 0
    je .pmf
    mov edx, 0x4000
.pmf:
    shl edx, cl
    test [r12 + MBI_TYPE], edx
    jz .pmn
    imul eax, ecx, 40
    mov edx, [rsp + DM_Y]
    lea edx, [rdx * 8 + 9]
    add edx, [rsp + DM_X]
    add eax, edx
    movsx eax, byte [rbx + H_REF_CACHE + rax]
    mov [rsp + DM_R], eax
    call dm_mv
.pmn:
    inc dword [rsp + DM_P]
    call .np
    cmp [rsp + DM_P], eax
    jl .pmp
    inc dword [rsp + DM_L]
    cmp dword [rsp + DM_L], 2
    jl .pml
.icbp:
    mov rdi, rbx
    xor esi, esi
    call read_cbp
    test eax, eax
    js .err
    mov [rbx + H_CBP], eax
    test eax, 15
    jz .cbp
    mov rax, [rbx + H_P]
    cmp dword [rax + PPS_TRANSFORM_8X8_MODE], 0
    je .cbp
    cmp dword [rsp + DM_ALL8], 0
    je .cbp
    mov rdi, rbx
    call read_t8x8
    mov [rbx + H_T8X8], eax
.cbp:
    cmp dword [rsp + DM_IT], 0
    jne .cbs
    mov rdi, rbx
    mov esi, 1
    call read_cbp
    test eax, eax
    js .err
    mov [rbx + H_CBP], eax
.cbs:
    mov eax, [rbx + H_CBP]
    mov [r12 + MBI_CBP], al
    test dword [r12 + MBI_TYPE], 2
    jz .t8
    mov byte [r12 + MBI_T8X8], 1
.t8:
    test eax, eax
    jnz .res
    test dword [r12 + MBI_TYPE], 4
    jnz .res
    mov dword [rbx + H_LAST_DQP], 0
    xor ecx, ecx
.nzz:
    lea edx, [rcx * 8 + 9]
    mov dword [rbx + H_NNZ_CACHE + rdx], 0
    mov dword [rbx + H_NNZ_CACHE + 40 + rdx], 0
    mov dword [rbx + H_NNZ_CACHE + 80 + rdx], 0
    inc ecx
    cmp ecx, 4
    jl .nzz
    jmp .rec
.res:
    mov rdi, rbx
    call read_dqp
    cmp eax, -26
    jl .err
    cmp eax, 25
    jg .err
    mov [rbx + H_LAST_DQP], eax
    add eax, [rbx + H_MB_QP]
    add eax, 52
    xor edx, edx
    mov ecx, 52
    div ecx
    mov [rbx + H_MB_QP], edx
    mov rdi, rbx
    mov rsi, r12
    call residual
    test eax, eax
    js .err
.rec:
    mov rdi, rbx
    mov rsi, r12
    call dequant
    test dword [r12 + MBI_TYPE], 15
    jz .rint
    mov rdi, rbx
    mov rsi, r12
    call recon_intra_luma
    mov rdi, rbx
    call recon_intra_chroma
    jmp .radd
.rint:
    mov rdi, rbx
    mov rsi, r12
    call inter_pred_mb
.radd:
    mov rdi, rbx
    mov rsi, r12
    call add_residual
    mov rdi, rbx
    mov rsi, r12
    call store_mb
.ok:
    xor eax, eax
    jmp .ret
.err:
    mov eax, -1
.ret:
    EPILOG DM_SZ
; I_PCM: 8 righe di 8 byte da rsi a rdi (passo r9)
.pcc:
    mov eax, [rbx + H_MB_Y]
    shl eax, 3
    imul rax, r9
    add rdi, rax
    mov eax, [rbx + H_MB_X]
    lea rdi, [rdi + rax * 8]
    mov ecx, 8
.pcl:
    mov rax, [rsi]
    mov [rdi], rax
    add rsi, 8
    add rdi, r9
    dec ecx
    jnz .pcl
    ret
; sotto-tipo del blocco ecx -> eax tipo di partizione, edx liste (cambia r8)
.sub:
    mov eax, [rbx + H_SUB_TYPE + rcx * 4]
    lea r8, [ht_p_sub]
    cmp r13d, SL_B
    jne .sub1
    lea r8, [ht_b_sub]
.sub1:
    movzx edx, byte [r8 + rax * 2 + 1]
    movzx eax, byte [r8 + rax * 2]
    ret
; geometria della partizione DM_P (pila spostata di 8)
.geom:
    xor eax, eax
    mov [rsp + 8 + DM_X], eax
    mov [rsp + 8 + DM_Y], eax
    mov [rsp + 8 + DM_SHAPE], eax
    mov dword [rsp + 8 + DM_W], 4
    mov dword [rsp + 8 + DM_HH], 4
    mov ecx, [rsp + 8 + DM_P]
    mov eax, [r12 + MBI_TYPE]
    test eax, 0x20
    jz .g1
    lea edx, [rcx * 2]
    mov [rsp + 8 + DM_Y], edx
    mov dword [rsp + 8 + DM_HH], 2
    lea edx, [rcx + 1]
    mov [rsp + 8 + DM_SHAPE], edx
.g1:
    test eax, 0x40
    jz .g2
    lea edx, [rcx * 2]
    mov [rsp + 8 + DM_X], edx
    mov dword [rsp + 8 + DM_W], 2
    lea edx, [rcx + 3]
    mov [rsp + 8 + DM_SHAPE], edx
.g2:
    ret
; eax = numero di partizioni
.np:
    mov eax, 1
    test dword [r12 + MBI_TYPE], 0x10
    jnz .np1
    mov eax, 2
.np1:
    ret

; =============================================================================
;  Parametri: SPS, PPS (7.3.2.1, 7.3.2.2), matrici di quantizzazione
; =============================================================================
%macro UE 0
    call rd_ue
%endmacro
%macro SE 0
    call rd_se
%endmacro
%macro BIT 0
    call rd_bit
%endmacro
%macro BITS 1
    mov ecx, %1
    call rd_bits
%endmacro

; messaggio su stderr: rsi testo, edx lunghezza (cambia rax, rcx, rdi, r11)
h264_msg:
    mov edi, 2
    mov eax, 1
    syscall
    ret
%macro MSG 1
    [section .rodata]
%%m: db %1, 10
%%e:
    __SECT__
    push rsi
    push rdx
    lea rsi, [%%m]
    mov edx, %%e - %%m
    call h264_msg
    pop rdx
    pop rsi
%endmacro

; scaling_list(rdi BR (= H), rsi l, edx n, rcx present*)
FN(scaling_list)
scaling_list:
    PROLOG 0
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    mov r14, rcx
    mov dword [r14], 1
    mov ebp, 8                      ; last
    mov r15d, 8                     ; next
    xor r8d, r8d                    ; j
.l:
    test r15d, r15d
    jz .s
    SE
    add eax, ebp
    add eax, 256
    and eax, 255
    mov r15d, eax
    test r8d, r8d
    jnz .s
    test eax, eax
    jnz .s
    mov dword [r14], 2
    jmp .ret
.s:
    test r15d, r15d
    jz .s1
    mov ebp, r15d
.s1:
    mov [r12 + r8], bpl
    inc r8d
    cmp r8d, r13d
    jl .l
.ret:
    EPILOG 0

; hrd(rdi BR)
FN(hrd)
hrd:
    PROLOG 0
    mov rbx, rdi
    UE
    lea r12d, [rax + 1]
    BITS 8
.l:
    UE
    UE
    BIT
    dec r12d
    jnz .l
    BITS 20
    EPILOG 0

; matrici di scala: rcx = vettore di presenza (dword), r8 = liste 4x4, r9 = liste 8x8, edx = numero
; di liste (8 o 12) -> legge quelle presenti (r12 = base della struttura)
read_lists:
    PROLOG 64
    mov r13, rcx
    mov r14, r8
    mov r15, r9
    mov ebp, edx
    xor r12d, r12d
.l:
    BIT
    test eax, eax
    jz .n
    mov rdi, rbx
    lea rcx, [r13 + r12 * 4]
    cmp r12d, 6
    jae .l8
    mov rsi, r12
    shl rsi, 4
    add rsi, r14
    mov edx, 16
    call scaling_list
    jmp .n
.l8:
    cmp r12d, 8
    jae .lx
    lea rsi, [r12 - 6]
    shl rsi, 6
    add rsi, r15
    mov edx, 64
    call scaling_list
    jmp .n
.lx:
    mov rsi, rsp
    lea rcx, [rsp + 60]
    mov edx, 64
    call scaling_list
.n:
    inc r12d
    cmp r12d, ebp
    jl .l
    EPILOG 64

SPSZ equ (SPS_SIZE + 15) & ~15
; parse_sps(rdi H) -> eax 0 / -1
FN(parse_sps)
parse_sps:
    PROLOG SPSZ
    mov rbx, rdi
    mov r12, rsp                    ; SPS temporaneo
    mov rdi, rsp
    mov ecx, SPSZ
    xor eax, eax
    rep stosb
    BITS 8
    mov [r12 + SPS_PROFILE_IDC], eax
    mov r13d, eax
    BITS 8
    BITS 8
    mov [r12 + SPS_LEVEL_IDC], eax
    UE
    cmp eax, 31
    ja .err
    mov r14d, eax                   ; id
    mov dword [r12 + SPS_CHROMA_FORMAT_IDC], 1
    mov dword [r12 + SPS_BIT_DEPTH_LUMA], 8
    mov dword [r12 + SPS_BIT_DEPTH_CHROMA], 8
    lea rsi, [.prof]
.pl:
    movzx eax, byte [rsi]
    test eax, eax
    jz .nohi
    inc rsi
    cmp eax, r13d
    jne .pl
    UE
    mov [r12 + SPS_CHROMA_FORMAT_IDC], eax
    cmp eax, 3
    jne .c3
    BIT
.c3:
    UE
    add eax, 8
    mov [r12 + SPS_BIT_DEPTH_LUMA], eax
    UE
    add eax, 8
    mov [r12 + SPS_BIT_DEPTH_CHROMA], eax
    BIT
    mov [r12 + SPS_TRANSFORM_BYPASS], eax
    BIT
    mov [r12 + SPS_SCALING_PRESENT], eax
    test eax, eax
    jz .nohi
    lea rcx, [r12 + SPS_SL_PRESENT]
    lea r8, [r12 + SPS_SL4]
    lea r9, [r12 + SPS_SL8]
    mov edx, 8
    cmp dword [r12 + SPS_CHROMA_FORMAT_IDC], 3
    jne .rl
    mov edx, 12
.rl:
    call read_lists
.nohi:
    UE
    add eax, 4
    mov [r12 + SPS_LOG2_MAX_FRAME_NUM], eax
    UE
    mov [r12 + SPS_POC_TYPE], eax
    test eax, eax
    jnz .p1
    UE
    add eax, 4
    mov [r12 + SPS_LOG2_MAX_POC_LSB], eax
    jmp .p2
.p1:
    cmp eax, 1
    jne .p2
    BIT
    mov [r12 + SPS_DELTA_PIC_ORDER_ALWAYS_ZERO], eax
    SE
    mov [r12 + SPS_OFFSET_FOR_NON_REF_PIC], eax
    SE
    mov [r12 + SPS_OFFSET_FOR_TOP_TO_BOTTOM_FIELD], eax
    UE
    mov [r12 + SPS_NUM_REF_FRAMES_IN_POC_CYCLE], eax
    cmp eax, 255
    ja .err
    xor r15d, r15d
.oc:
    cmp r15d, [r12 + SPS_NUM_REF_FRAMES_IN_POC_CYCLE]
    jge .p2
    SE
    mov [r12 + SPS_OFFSET_FOR_REF_FRAME + r15 * 4], eax
    inc r15d
    jmp .oc
.p2:
    UE
    mov [r12 + SPS_MAX_NUM_REF_FRAMES], eax
    BIT
    mov [r12 + SPS_GAPS_ALLOWED], eax
    UE
    inc eax
    mov [r12 + SPS_MB_WIDTH], eax
    UE
    lea r15d, [rax + 1]             ; map_h
    BIT
    mov [r12 + SPS_FRAME_MBS_ONLY], eax
    mov ecx, 2
    sub ecx, eax
    imul r15d, ecx
    mov [r12 + SPS_MB_HEIGHT], r15d
    test eax, eax
    jnz .fm
    BIT
    mov [r12 + SPS_MBAFF], eax
.fm:
    BIT
    mov [r12 + SPS_DIRECT_8X8_INFERENCE], eax
    BIT
    test eax, eax
    jz .ncrop
    ; cx = chroma ? 2 : 1, cy = (chroma == 1 ? 2 : 1) * (2 - frame_mbs_only)
    mov r13d, 1
    cmp dword [r12 + SPS_CHROMA_FORMAT_IDC], 0
    je .cx
    mov r13d, 2
.cx:
    mov r15d, 1
    cmp dword [r12 + SPS_CHROMA_FORMAT_IDC], 1
    jne .cy
    mov r15d, 2
.cy:
    mov eax, 2
    sub eax, [r12 + SPS_FRAME_MBS_ONLY]
    imul r15d, eax
    UE
    imul eax, r13d
    mov [r12 + SPS_CROP_LEFT], eax
    UE
    imul eax, r13d
    mov [r12 + SPS_CROP_RIGHT], eax
    UE
    imul eax, r15d
    mov [r12 + SPS_CROP_TOP], eax
    UE
    imul eax, r15d
    mov [r12 + SPS_CROP_BOTTOM], eax
.ncrop:
    BIT
    test eax, eax
    jz .chk
    ; VUI
    BIT
    test eax, eax
    jz .v1
    BITS 8
    cmp eax, 255
    jne .v1
    BITS 32
.v1:
    BIT
    test eax, eax
    jz .v2
    BIT
.v2:
    BIT
    test eax, eax
    jz .v3
    BITS 4
    BIT
    test eax, eax
    jz .v3
    BITS 24
.v3:
    BIT
    test eax, eax
    jz .v4
    UE
    UE
.v4:
    BIT
    test eax, eax
    jz .v5
    BITS 32
    BITS 32
    BIT
.v5:
    BIT
    mov r13d, eax                   ; nal
    test eax, eax
    jz .v6
    mov rdi, rbx
    call hrd
.v6:
    BIT
    or r13d, eax                    ; vcl
    test eax, eax
    jz .v7
    mov rdi, rbx
    call hrd
.v7:
    test r13d, r13d
    jz .v8
    BIT
.v8:
    BIT
    mov rax, [rbx + H_BR + 8]
    cmp rax, [rbx + H_BR + 16]
    jge .chk
    BIT
    test eax, eax
    jz .chk
    mov dword [r12 + SPS_BITSTREAM_RESTRICTION], 1
    BIT
    UE
    UE
    UE
    UE
    UE
    mov [r12 + SPS_NUM_REORDER_FRAMES], eax
    UE
    mov [r12 + SPS_MAX_DEC_FRAME_BUFFERING], eax
.chk:
    cmp dword [r12 + SPS_CHROMA_FORMAT_IDC], 1
    jne .fmt
    cmp dword [r12 + SPS_BIT_DEPTH_LUMA], 8
    jne .fmt
    cmp dword [r12 + SPS_BIT_DEPTH_CHROMA], 8
    jne .fmt
    cmp dword [r12 + SPS_MB_WIDTH], 256
    jg .err
    cmp dword [r12 + SPS_MB_HEIGHT], 256
    jg .err
    mov dword [r12 + SPS_VALID], 1
    imul edi, r14d, SPS_SIZE
    lea rdi, [rbx + H_SPS + rdi]
    mov rsi, r12
    mov ecx, SPS_SIZE
    rep movsb
    xor eax, eax
    jmp .ret
.fmt:
    MSG "h264: formato non gestito (solo 4:2:0 a 8 bit)"
.err:
    mov eax, -1
.ret:
    EPILOG SPSZ
.prof: db 100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134, 135, 0

PPSZ equ (PPS_SIZE + 15) & ~15
; parse_pps(rdi H) -> eax 0 / -1
FN(parse_pps)
parse_pps:
    PROLOG PPSZ
    mov rbx, rdi
    mov r12, rsp
    mov rdi, rsp
    mov ecx, PPSZ
    xor eax, eax
    rep stosb
    UE
    cmp eax, 255
    ja .err
    mov r14d, eax
    UE
    cmp eax, 31
    ja .err
    mov [r12 + PPS_SPS_ID], eax
    BIT
    mov [r12 + PPS_CABAC], eax
    BIT
    mov [r12 + PPS_BOTTOM_FIELD_PIC_ORDER_IN_FRAME_PRESENT], eax
    UE
    inc eax
    mov [r12 + PPS_NUM_SLICE_GROUPS], eax
    cmp eax, 1
    jbe .sg
    MSG "h264: gruppi di fette (FMO) non gestiti"
    jmp .err
.sg:
    UE
    inc eax
    mov [r12 + PPS_NUM_REF_IDX_DEFAULT], eax
    UE
    inc eax
    mov [r12 + PPS_NUM_REF_IDX_DEFAULT + 4], eax
    BIT
    mov [r12 + PPS_WEIGHTED_PRED], eax
    BITS 2
    mov [r12 + PPS_WEIGHTED_BIPRED_IDC], eax
    SE
    add eax, 26
    mov [r12 + PPS_PIC_INIT_QP], eax
    SE
    add eax, 26
    mov [r12 + PPS_PIC_INIT_QS], eax
    SE
    mov [r12 + PPS_CHROMA_QP_INDEX_OFFSET], eax
    mov [r12 + PPS_SECOND_CHROMA_QP_INDEX_OFFSET], eax
    BIT
    mov [r12 + PPS_DEBLOCKING_FILTER_CONTROL_PRESENT], eax
    BIT
    mov [r12 + PPS_CONSTRAINED_INTRA_PRED], eax
    BIT
    mov [r12 + PPS_REDUNDANT_PIC_CNT_PRESENT], eax
    mov rax, [rbx + H_BR + 8]
    cmp rax, [rbx + H_BR + 16]
    jge .ok
    BIT
    mov [r12 + PPS_TRANSFORM_8X8_MODE], eax
    BIT
    mov [r12 + PPS_SCALING_PRESENT], eax
    test eax, eax
    jz .sc
    ; cf = sps valido ? chroma_format_idc : 1; liste = 6 + (cf != 3 ? 2 : 6) * t8x8
    mov eax, [r12 + PPS_SPS_ID]
    imul eax, eax, SPS_SIZE
    mov ecx, 1
    cmp dword [rbx + H_SPS + rax + SPS_VALID], 0
    je .cf
    mov ecx, [rbx + H_SPS + rax + SPS_CHROMA_FORMAT_IDC]
.cf:
    mov edx, 2
    cmp ecx, 3
    jne .cf2
    mov edx, 6
.cf2:
    imul edx, [r12 + PPS_TRANSFORM_8X8_MODE]
    add edx, 6
    lea rcx, [r12 + PPS_SL_PRESENT]
    lea r8, [r12 + PPS_SL4]
    lea r9, [r12 + PPS_SL8]
    call read_lists
.sc:
    SE
    mov [r12 + PPS_SECOND_CHROMA_QP_INDEX_OFFSET], eax
.ok:
    mov dword [r12 + PPS_VALID], 1
    imul edi, r14d, PPS_SIZE
    lea rdi, [rbx + H_PPS + rdi]
    mov rsi, r12
    mov ecx, PPS_SIZE
    rep movsb
    xor eax, eax
    jmp .ret
.err:
    mov eax, -1
.ret:
    EPILOG PPSZ

; copia ecx byte da rsi a rdi (cambia rcx, rsi, rdi)
%macro CPY 3
    lea rdi, %1
    lea rsi, %2
    mov ecx, %3
    rep movsb
%endmacro

; setup_dequant(rdi H)
SD_S4 equ 0
SD_S8 equ 96
SD_P4 equ 224
SD_P8 equ 320
SD_SZ equ 448
FN(setup_dequant)
setup_dequant:
    PROLOG SD_SZ
    mov rbx, rdi
    mov r12, [rbx + H_S]
    mov r13, [rbx + H_P]
    ; liste dell'SPS
    xor r14d, r14d
.s4:
    mov r15, r14
    shl r15, 4
    cmp dword [r12 + SPS_SCALING_PRESENT], 0
    jne .s4a
    lea rdi, [rsp + SD_S4 + r15]
    mov al, 16
    mov ecx, 16
    rep stosb
    jmp .s4n
.s4a:
    mov eax, [r12 + SPS_SL_PRESENT + r14 * 4]
    cmp eax, 1
    jne .s4b
    CPY [rsp + SD_S4 + r15], [r12 + SPS_SL4 + r15], 16
    jmp .s4n
.s4b:
    cmp eax, 2
    je .s4d
    test r14d, r14d
    jz .s4d
    cmp r14d, 3
    je .s4d
    CPY [rsp + SD_S4 + r15], [rsp + SD_S4 + r15 - 16], 16
    jmp .s4n
.s4d:
    call .def4
    CPY [rsp + SD_S4 + r15], [rsi], 16
.s4n:
    inc r14d
    cmp r14d, 6
    jl .s4
    xor r14d, r14d
.s8:
    mov r15, r14
    shl r15, 6
    cmp dword [r12 + SPS_SCALING_PRESENT], 0
    jne .s8a
    lea rdi, [rsp + SD_S8 + r15]
    mov al, 16
    mov ecx, 64
    rep stosb
    jmp .s8n
.s8a:
    cmp dword [r12 + SPS_SL_PRESENT + 24 + r14 * 4], 1
    jne .s8d
    CPY [rsp + SD_S8 + r15], [r12 + SPS_SL8 + r15], 64
    jmp .s8n
.s8d:
    call .def8
    CPY [rsp + SD_S8 + r15], [rsi], 64
.s8n:
    inc r14d
    cmp r14d, 2
    jl .s8
    ; liste del PPS
    cmp dword [r13 + PPS_SCALING_PRESENT], 0
    jne .pp
    CPY [rsp + SD_P4], [rsp + SD_S4], 224
    jmp .tab
.pp:
    xor r14d, r14d
.p4:
    mov r15, r14
    shl r15, 4
    mov eax, [r13 + PPS_SL_PRESENT + r14 * 4]
    cmp eax, 1
    jne .p4b
    CPY [rsp + SD_P4 + r15], [r13 + PPS_SL4 + r15], 16
    jmp .p4n
.p4b:
    cmp eax, 2
    jne .p4c
    call .def4
    CPY [rsp + SD_P4 + r15], [rsi], 16
    jmp .p4n
.p4c:
    test r14d, r14d
    jz .p4s
    cmp r14d, 3
    je .p4s
    CPY [rsp + SD_P4 + r15], [rsp + SD_P4 + r15 - 16], 16
    jmp .p4n
.p4s:
    CPY [rsp + SD_P4 + r15], [rsp + SD_S4 + r15], 16
.p4n:
    inc r14d
    cmp r14d, 6
    jl .p4
    xor r14d, r14d
.p8:
    mov r15, r14
    shl r15, 6
    mov eax, [r13 + PPS_SL_PRESENT + 24 + r14 * 4]
    cmp eax, 1
    jne .p8b
    CPY [rsp + SD_P8 + r15], [r13 + PPS_SL8 + r15], 64
    jmp .p8n
.p8b:
    cmp eax, 2
    jne .p8c
    call .def8
    CPY [rsp + SD_P8 + r15], [rsi], 64
    jmp .p8n
.p8c:
    CPY [rsp + SD_P8 + r15], [rsp + SD_S8 + r15], 64
.p8n:
    inc r14d
    cmp r14d, 2
    jl .p8
.tab:
    ; dq4[l][qp][pos] = (p4[l][k] * norm4[qp % 6][n]) << (qp / 6)
    xor r14d, r14d                  ; l
.tl:
    xor r15d, r15d                  ; qp
.tq:
    mov eax, r15d
    xor edx, edx
    mov ecx, 6
    div ecx
    mov ebp, eax                    ; qp / 6
    imul r12d, edx, 3               ; norm4[qp % 6]
    imul r13d, edx, 6               ; norm8[qp % 6]
    xor r8d, r8d                    ; k
.tk:
    lea rax, [ht_zz4]
    movzx r9d, byte [rax + r8]      ; pos
    mov eax, r9d
    and eax, 3
    mov edx, r9d
    shr edx, 2
    ; n: 0 se x, y pari; 1 se dispari; 2 altrimenti
    mov ecx, eax
    or ecx, edx
    test ecx, 1
    jz .n0
    mov ecx, eax
    and ecx, edx
    test ecx, 1
    jz .n2
    mov ecx, 1
    jmp .nn
.n0:
    xor ecx, ecx
    jmp .nn
.n2:
    mov ecx, 2
.nn:
    add ecx, r12d
    lea rax, [ht_norm4]
    movzx eax, byte [rax + rcx]
    mov rdx, r14
    shl rdx, 4
    add rdx, r8
    movzx edx, byte [rsp + SD_P4 + rdx]
    imul eax, edx
    mov ecx, ebp
    shl eax, cl
    imul edx, r14d, 52
    add edx, r15d
    shl edx, 4
    add edx, r9d
    mov [rbx + H_DQ4 + rdx * 4], eax
    inc r8d
    cmp r8d, 16
    jl .tk
    cmp r14d, 2
    jge .tqn
    ; 8x8
    xor r8d, r8d
.t8:
    lea rax, [ht_zz8]
    movzx r9d, byte [rax + r8]
    mov eax, r9d
    and eax, 7                      ; x
    mov edx, r9d
    shr edx, 3                      ; y
    call .cls8                      ; ecx = n
    add ecx, r13d
    lea rax, [ht_norm8]
    movzx eax, byte [rax + rcx]
    mov rdx, r14
    shl rdx, 6
    add rdx, r8
    movzx edx, byte [rsp + SD_P8 + rdx]
    imul eax, edx
    mov ecx, ebp
    shl eax, cl
    imul edx, r14d, 52
    add edx, r15d
    shl edx, 6
    add edx, r9d
    mov [rbx + H_DQ8 + rdx * 4], eax
    inc r8d
    cmp r8d, 64
    jl .t8
.tqn:
    inc r15d
    cmp r15d, 52
    jl .tq
    inc r14d
    cmp r14d, 6
    jl .tl
    ; QP del croma
    mov r13, [rbx + H_P]
    xor ecx, ecx
.cq:
    mov r8d, [r13 + PPS_CHROMA_QP_INDEX_OFFSET]
    test ecx, ecx
    jz .cq1
    mov r8d, [r13 + PPS_SECOND_CHROMA_QP_INDEX_OFFSET]
.cq1:
    xor edx, edx
.cqq:
    lea eax, [rdx + r8]
    xor r9d, r9d
    cmp eax, 0
    cmovl eax, r9d
    mov r9d, 51
    cmp eax, r9d
    cmovg eax, r9d
    lea r9, [ht_qpc]
    movzx eax, byte [r9 + rax]
    imul r9d, ecx, 52
    add r9d, edx
    mov [rbx + H_CHROMA_QP + r9 * 4], eax
    inc edx
    cmp edx, 52
    jl .cqq
    inc ecx
    cmp ecx, 2
    jl .cq
    EPILOG SD_SZ
; rsi = lista 4x4 predefinita per l'indice r14
.def4:
    lea rsi, [ht_def4_intra]
    cmp r14d, 3
    jb .d4
    lea rsi, [ht_def4_inter]
.d4:
    ret
.def8:
    lea rsi, [ht_def8_intra]
    test r14d, r14d
    jz .d8
    lea rsi, [ht_def8_inter]
.d8:
    ret
; classe della posizione 8x8 (x = eax, y = edx) -> ecx (cambia r10, r11)
.cls8:
    mov r10d, eax
    and r10d, 3
    mov r11d, edx
    and r11d, 3
    xor ecx, ecx
    test r10d, r10d
    jnz .c1
    test r11d, r11d
    jz .cr                          ; (x&3)==0 && (y&3)==0
.c1:
    mov ecx, 1
    test eax, 1
    jz .c2
    test edx, 1
    jnz .cr                         ; x, y dispari
.c2:
    mov ecx, 2
    cmp r10d, 2
    jne .c3
    cmp r11d, 2
    je .cr
.c3:
    mov ecx, 3
    test r10d, r10d
    jnz .c31
    test edx, 1
    jnz .cr
.c31:
    test eax, 1
    jz .c4
    test r11d, r11d
    jz .cr
.c4:
    mov ecx, 4
    test r10d, r10d
    jnz .c41
    cmp r11d, 2
    je .cr
.c41:
    cmp r10d, 2
    jne .c5
    test r11d, r11d
    jz .cr
.c5:
    mov ecx, 5
.cr:
    ret

; =============================================================================
;  Intestazione della fetta (7.3.3)
; =============================================================================
; parse_slice_header(rdi H, rsi sh, edx nut, ecx nri) -> eax 0 / -1
FN(parse_slice_header)
parse_slice_header:
    PROLOG 16
    mov rbx, rdi
    mov r12, rsi
    mov [rsp], edx
    mov [rsp + 4], ecx
    mov rdi, r12
    mov ecx, SH_MMCO
    xor eax, eax
    rep stosb
    mov eax, [rsp]
    mov [r12 + SH_NAL_UNIT_TYPE], eax
    xor ecx, ecx
    cmp eax, 5
    sete cl
    mov [r12 + SH_IDR], ecx
    mov eax, [rsp + 4]
    mov [r12 + SH_NAL_REF_IDC], eax
    UE
    mov [r12 + SH_FIRST_MB], eax
    UE
    xor edx, edx
    mov ecx, 5
    div ecx
    mov [r12 + SH_SLICE_TYPE], edx
    mov r15d, edx
    UE
    mov [r12 + SH_PPS_ID], eax
    cmp eax, 255
    ja .err
    imul eax, eax, PPS_SIZE
    lea r13, [rbx + H_PPS + rax]
    cmp dword [r13 + PPS_VALID], 0
    je .err
    imul eax, [r13 + PPS_SPS_ID], SPS_SIZE
    lea r14, [rbx + H_SPS + rax]
    cmp dword [r14 + SPS_VALID], 0
    je .err
    BITS [r14 + SPS_LOG2_MAX_FRAME_NUM]
    mov [r12 + SH_FRAME_NUM], eax
    cmp dword [r14 + SPS_FRAME_MBS_ONLY], 0
    jne .f1
    BIT
    mov [r12 + SH_FIELD_PIC], eax
    test eax, eax
    jz .f1
    BIT
    mov [r12 + SH_BOTTOM_FIELD], eax
.f1:
    cmp dword [r12 + SH_IDR], 0
    je .f2
    UE
    mov [r12 + SH_IDR_PIC_ID], eax
.f2:
    mov eax, [r14 + SPS_POC_TYPE]
    test eax, eax
    jnz .f3
    BITS [r14 + SPS_LOG2_MAX_POC_LSB]
    mov [r12 + SH_POC_LSB], eax
    call .bfp
    jz .f4
    SE
    mov [r12 + SH_DELTA_POC_BOTTOM], eax
    jmp .f4
.f3:
    cmp eax, 1
    jne .f4
    cmp dword [r14 + SPS_DELTA_PIC_ORDER_ALWAYS_ZERO], 0
    jne .f4
    SE
    mov [r12 + SH_DELTA_POC], eax
    call .bfp
    jz .f4
    SE
    mov [r12 + SH_DELTA_POC + 4], eax
.f4:
    cmp dword [r13 + PPS_REDUNDANT_PIC_CNT_PRESENT], 0
    je .f5
    UE
    mov [r12 + SH_REDUNDANT_PIC_CNT], eax
.f5:
    cmp r15d, SL_B
    jne .f6
    BIT
    mov [r12 + SH_DIRECT_SPATIAL], eax
.f6:
    mov eax, [r13 + PPS_NUM_REF_IDX_DEFAULT]
    mov [r12 + SH_NUM_REF_IDX_ACTIVE], eax
    mov eax, [r13 + PPS_NUM_REF_IDX_DEFAULT + 4]
    mov [r12 + SH_NUM_REF_IDX_ACTIVE + 4], eax
    cmp r15d, SL_I
    je .f7
    cmp r15d, SL_SI
    je .f7
    BIT
    test eax, eax
    jz .f7
    UE
    inc eax
    mov [r12 + SH_NUM_REF_IDX_ACTIVE], eax
    cmp r15d, SL_B
    jne .f7
    UE
    inc eax
    mov [r12 + SH_NUM_REF_IDX_ACTIVE + 4], eax
.f7:
    cmp r15d, SL_B
    je .f8
    mov dword [r12 + SH_NUM_REF_IDX_ACTIVE + 4], 0
.f8:
    cmp r15d, SL_I
    je .f9
    cmp r15d, SL_SI
    jne .f10
.f9:
    mov dword [r12 + SH_NUM_REF_IDX_ACTIVE], 0
.f10:
    mov eax, 16
    cmp dword [r12 + SH_FIELD_PIC], 0
    je .f11
    mov eax, 32
.f11:
    cmp [r12 + SH_NUM_REF_IDX_ACTIVE], eax
    ja .err
    cmp [r12 + SH_NUM_REF_IDX_ACTIVE + 4], eax
    ja .err
    ; modifica delle liste
    mov qword [r12 + SH_N_MOD], 0
    xor ebp, ebp                    ; numero di liste
    cmp r15d, SL_B
    jne .m1
    mov ebp, 2
    jmp .m3
.m1:
    cmp r15d, SL_I
    je .m3
    cmp r15d, SL_SI
    je .m3
    mov ebp, 1
.m3:
    xor r8d, r8d                    ; l
.ml:
    cmp r8d, ebp
    jge .md
    push r8
    push r8
    BIT
    pop r8
    pop r8
    test eax, eax
    jz .mn
.mi:
    push r8
    push r8
    UE
    pop r8
    pop r8
    cmp eax, 3
    je .mn
    ja .err
    mov ecx, [r12 + SH_N_MOD + r8 * 4]
    cmp ecx, 40
    jge .err
    imul edx, r8d, 40
    add edx, ecx
    mov [r12 + SH_MOD + rdx * 8], eax
    push rdx
    push r8
    UE
    pop r8
    pop rdx
    mov [r12 + SH_MOD + rdx * 8 + 4], eax
    inc dword [r12 + SH_N_MOD + r8 * 4]
    jmp .mi
.mn:
    inc r8d
    jmp .ml
.md:
    ; pesi espliciti
    cmp r15d, SL_B
    je .wb
    cmp r15d, SL_I
    je .wn
    cmp r15d, SL_SI
    je .wn
    cmp dword [r13 + PPS_WEIGHTED_PRED], 0
    je .wn
    mov ebp, 1
    jmp .w
.wb:
    cmp dword [r13 + PPS_WEIGHTED_BIPRED_IDC], 1
    jne .wn
    mov ebp, 2
.w:
    UE
    mov [r12 + SH_LUMA_LOG2_WD], eax
    cmp eax, 7
    ja .err
    UE
    mov [r12 + SH_CHROMA_LOG2_WD], eax
    cmp eax, 7
    ja .err
    xor r14d, r14d                  ; l (r14 non serve piu')
.wl:
    xor r13d, r13d                  ; i
.wi:
    cmp r13d, [r12 + SH_NUM_REF_IDX_ACTIVE + r14 * 4]
    jge .wln
    mov eax, r14d
    shl eax, 5
    add eax, r13d
    mov [rsp + 8], eax              ; l * 32 + i
    imul eax, eax, 12
    lea rax, [r12 + SH_WT + rax]
    mov [rsp], eax                  ; (non usato)
    ; luma
    mov ecx, [r12 + SH_LUMA_LOG2_WD]
    mov edx, 1
    shl edx, cl
    mov [rax], dx
    mov word [rax + 2], 0
    mov ecx, [r12 + SH_CHROMA_LOG2_WD]
    mov edx, 1
    shl edx, cl
    mov [rax + 4], dx
    mov word [rax + 6], 0
    mov [rax + 8], dx
    mov word [rax + 10], 0
    BIT
    test eax, eax
    jz .wc
    call .wfl
    SE
    call .wpt
    mov [rax], dx
    SE
    call .wpt
    mov [rax + 2], dx
.wc:
    BIT
    test eax, eax
    jz .win
    call .wfl
    SE
    call .wpt
    mov [rax + 4], dx
    SE
    call .wpt
    mov [rax + 6], dx
    SE
    call .wpt
    mov [rax + 8], dx
    SE
    call .wpt
    mov [rax + 10], dx
.win:
    inc r13d
    jmp .wi
.wln:
    inc r14d
    cmp r14d, ebp
    jl .wl
.wn:
    ; marcatura dei riferimenti
    mov dword [r12 + SH_N_MMCO], 0
    cmp dword [r12 + SH_NAL_REF_IDC], 0
    je .cab
    cmp dword [r12 + SH_IDR], 0
    je .am
    BIT
    mov [r12 + SH_NO_OUTPUT_OF_PRIOR_PICS], eax
    BIT
    mov [r12 + SH_LONG_TERM_REFERENCE_FLAG], eax
    jmp .cab
.am:
    BIT
    mov [r12 + SH_ADAPTIVE_MARKING], eax
    test eax, eax
    jz .cab
.mm:
    UE
    test eax, eax
    jz .cab
    cmp eax, 6
    ja .err
    mov ecx, [r12 + SH_N_MMCO]
    cmp ecx, 66
    jge .err
    inc dword [r12 + SH_N_MMCO]
    imul ecx, ecx, 12
    lea rbp, [r12 + SH_MMCO + rcx]
    mov [rbp], eax
    mov qword [rbp + 4], 0
    mov r13d, eax
    cmp eax, 1
    je .m1v
    cmp eax, 2
    je .m1v
    cmp eax, 3
    je .m1v
    cmp eax, 4
    jne .m2v
.m1v:
    UE
    mov [rbp + 4], eax
.m2v:
    cmp r13d, 3
    je .m2r
    cmp r13d, 6
    jne .mm
.m2r:
    UE
    mov [rbp + 8], eax
    jmp .mm
.cab:
    mov rax, [rbx + H_PPS]          ; (segnaposto: r13 e' stato riusato)
    mov eax, [r12 + SH_PPS_ID]
    imul eax, eax, PPS_SIZE
    lea r13, [rbx + H_PPS + rax]
    cmp dword [r13 + PPS_CABAC], 0
    je .qp
    cmp r15d, SL_I
    je .qp
    cmp r15d, SL_SI
    je .qp
    UE
    mov [r12 + SH_CABAC_INIT_IDC], eax
    cmp eax, 2
    ja .err
.qp:
    SE
    mov [r12 + SH_QP_DELTA], eax
    cmp r15d, SL_SP
    je .sp
    cmp r15d, SL_SI
    jne .db
    jmp .qs
.sp:
    BIT
    mov [r12 + SH_SP_FOR_SWITCH], eax
.qs:
    SE
    mov [r12 + SH_QS_DELTA], eax
.db:
    cmp dword [r13 + PPS_DEBLOCKING_FILTER_CONTROL_PRESENT], 0
    je .ok
    UE
    mov [r12 + SH_DBIDC], eax
    cmp eax, 2
    ja .err
    cmp eax, 1
    je .ok
    SE
    add eax, eax
    mov [r12 + SH_ALPHA_OFF], eax
    SE
    add eax, eax
    mov [r12 + SH_BETA_OFF], eax
.ok:
    xor eax, eax
    jmp .ret
.err:
    mov eax, -1
.ret:
    EPILOG 16
; ZF = 0 se c'e' il delta del campo inferiore (pps e !field_pic)
.bfp:
    cmp dword [r13 + PPS_BOTTOM_FIELD_PIC_ORDER_IN_FRAME_PRESENT], 0
    je .bf0
    cmp dword [r12 + SH_FIELD_PIC], 0
    jne .bf0
    or eax, 1                       ; ZF = 0
    ret
.bf0:
    xor eax, eax                    ; ZF = 1
    ret
; wflag[l][i] = 1 (pila spostata di 8)
.wfl:
    mov eax, [rsp + 8 + 8]
    mov dword [r12 + SH_WFLAG + rax * 4], 1
    ret
; edx = eax; rax = &wt[l][i] (pila spostata di 8)
.wpt:
    mov edx, eax
    mov eax, [rsp + 8 + 8]
    imul eax, eax, 12
    lea rax, [r12 + SH_WT + rax]
    ret

; =============================================================================
;  Memoria, figure e riferimenti (8.2.4, 8.2.5, C.4)
; =============================================================================
MAXPIC equ H264_MAXPIC
MAXREF equ H264_MAXREF
%define PICP(i) (H_PICS + (i) * PIC_SIZE)

; mmap anonima: rsi = byte -> rax (0 se manca memoria); cambia rcx, rdx, rdi, r8-r11
h_mmap:
    xor edi, edi
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    mov eax, 9
    syscall
    test rax, rax
    jns .ok
    xor eax, eax
.ok:
    ret
; rdi = indirizzo (0: niente), rsi = byte
h_munmap:
    test rdi, rdi
    jz .r
    mov eax, 11
    syscall
.r:
    ret

; pic_release_mem(rdi Pic)
FN(pic_release_mem)
pic_release_mem:
    push rbx
    mov rbx, rdi
    mov rdi, [rbx + PIC_MEM]
    movsxd rsi, dword [rbx + PIC_CAP]
    call h_munmap
    mov rdi, rbx
    mov ecx, PIC_SIZE
    xor eax, eax
    rep stosb
    pop rbx
    ret

; pic_alloc(rdi H) -> rax Pic (0 se manca memoria o la riserva e' esaurita)
FN(pic_alloc)
pic_alloc:
    PROLOG 0
    mov rbx, rdi
    lea r12, [rbx + H_PICS]
    mov ecx, MAXPIC
.f1:
    cmp dword [r12 + PIC_USED], 0
    jne .n1
    cmp dword [r12 + PIC_HELD], 0
    jne .n1
    cmp qword [r12 + PIC_MEM], 0
    je .n1
    mov eax, [r12 + PIC_W]
    cmp eax, [rbx + H_WIDTH]
    jne .n1
    mov eax, [r12 + PIC_H]
    cmp eax, [rbx + H_HEIGHT]
    je .got
.n1:
    add r12, PIC_SIZE
    dec ecx
    jnz .f1
    lea r12, [rbx + H_PICS]
    mov ecx, MAXPIC
.f2:
    cmp dword [r12 + PIC_USED], 0
    jne .n2
    cmp dword [r12 + PIC_HELD], 0
    je .new
.n2:
    add r12, PIC_SIZE
    dec ecx
    jnz .f2
    MSG "h264: riserva di fotogrammi esaurita"
    xor eax, eax
    jmp .ret
.new:
    mov rdi, r12
    call pic_release_mem
    mov r13d, [rbx + H_WIDTH]
    add r13d, 2 * PADY              ; stride
    mov r14d, [rbx + H_HEIGHT]
    add r14d, 2 * PADY              ; righe
    mov eax, r13d
    imul eax, r14d                  ; luma
    mov r15d, r13d
    shr r15d, 1
    mov ecx, r14d
    shr ecx, 1
    imul ecx, r15d                  ; un piano di croma
    lea ebp, [rax + rcx * 2 + 64 + 63]
    and ebp, ~63                    ; inizio dei vettori
    imul esi, [rbx + H_MBS], 168
    add esi, ebp
    push rsi
    push rcx
    push rax
    call h_mmap
    pop rdx                         ; luma
    pop rcx                         ; croma
    pop rsi
    test rax, rax
    jz .nomem
    mov [r12 + PIC_MEM], rax
    mov [r12 + PIC_CAP], esi
    mov [r12 + PIC_STRIDE], r13d
    mov [r12 + PIC_CSTRIDE], r15d
    ; y = mem + PADY * stride + PADY
    mov edi, r13d
    imul edi, PADY
    lea rdi, [rax + rdi + PADY]
    mov [r12 + PIC_Y], rdi
    ; u = mem + luma + (PADY / 2) * cstride + PADY / 2
    mov edi, r15d
    imul edi, PADY / 2
    add rdi, rdx
    lea rdi, [rax + rdi + PADY / 2]
    mov [r12 + PIC_U], rdi
    add rdi, rcx
    mov [r12 + PIC_V], rdi
    mov edi, [rbx + H_WIDTH]
    mov [r12 + PIC_W], edi
    mov edi, [rbx + H_HEIGHT]
    mov [r12 + PIC_H], edi
    lea rdi, [rax + rbp]
    mov ecx, [rbx + H_MBS]
    mov [r12 + PIC_MV], rdi
    shl ecx, 6
    add rdi, rcx
    mov [r12 + PIC_MV + 8], rdi
    add rdi, rcx
    mov [r12 + PIC_REFI], rdi
    shr ecx, 4                      ; mbs * 4
    add rdi, rcx
    mov [r12 + PIC_REFI + 8], rdi
    add rdi, rcx
    mov [r12 + PIC_REFID], rdi
    shl ecx, 2                      ; mbs * 16
    add rdi, rcx
    mov [r12 + PIC_REFID + 8], rdi
.got:
    mov dword [r12 + PIC_USED], 1
    xor eax, eax
    mov [r12 + PIC_REF], eax
    mov [r12 + PIC_OUTPUT], eax
    mov [r12 + PIC_NONEXIST], eax
    mov [r12 + PIC_IDR], eax
    mov [r12 + PIC_MMCO5], eax
    inc dword [rbx + H_CUR_SERIAL]
    mov eax, [rbx + H_CUR_SERIAL]
    mov [r12 + PIC_SERIAL], eax
    mov rax, r12
    jmp .ret
.nomem:
    MSG "h264: memoria esaurita"
    xor eax, eax
.ret:
    EPILOG 0

; output_pic(rdi H, rsi p): consegna un fotogramma
FN(output_pic)
output_pic:
    mov dword [rsi + PIC_OUTPUT], 0
    mov dword [rsi + PIC_HELD], 1
    mov eax, [rdi + H_OUTQ_R]
    add eax, [rdi + H_OUTQ_N]
    inc dword [rdi + H_OUTQ_N]
    xor edx, edx
    mov ecx, MAXPIC
    div ecx
    mov [rdi + H_OUTQ + rdx * 8], rsi
    cmp dword [rsi + PIC_REF], 0
    jne .r
    mov dword [rsi + PIC_USED], 0
.r:
    ret

; dpb_fullness(rdi H) -> eax
FN(dpb_fullness)
dpb_fullness:
    xor eax, eax
    lea rsi, [rdi + H_PICS]
    mov rdx, [rdi + H_CUR]
    mov ecx, MAXPIC
.l:
    cmp dword [rsi + PIC_USED], 0
    je .n
    cmp rsi, rdx
    je .n
    inc eax
.n:
    add rsi, PIC_SIZE
    dec ecx
    jnz .l
    ret

; bump(rdi H) -> eax 1 se ha mostrato un fotogramma
FN(bump)
bump:
    xor r8d, r8d                    ; migliore
    lea rsi, [rdi + H_PICS]
    mov rdx, [rdi + H_CUR]
    mov ecx, MAXPIC
.l:
    cmp dword [rsi + PIC_USED], 0
    je .n
    cmp dword [rsi + PIC_OUTPUT], 0
    je .n
    cmp rsi, rdx
    je .n
    test r8, r8
    jz .b
    mov eax, [rsi + PIC_POC]
    cmp eax, [r8 + PIC_POC]
    jge .n
.b:
    mov r8, rsi
.n:
    add rsi, PIC_SIZE
    dec ecx
    jnz .l
    xor eax, eax
    test r8, r8
    jz .r
    mov rsi, r8
    call output_pic
    mov eax, 1
.r:
    ret

; free_unused(rdi H)
FN(free_unused)
free_unused:
    lea rsi, [rdi + H_PICS]
    mov rdx, [rdi + H_CUR]
    mov ecx, MAXPIC
.l:
    cmp rsi, rdx
    je .n
    cmp dword [rsi + PIC_REF], 0
    jne .n
    cmp dword [rsi + PIC_OUTPUT], 0
    jne .n
    mov dword [rsi + PIC_USED], 0
.n:
    add rsi, PIC_SIZE
    dec ecx
    jnz .l
    ret

; unmark_all(rdi H)
FN(unmark_all)
unmark_all:
    lea rsi, [rdi + H_PICS]
    mov rdx, [rdi + H_CUR]
    mov ecx, MAXPIC
.l:
    cmp rsi, rdx
    je .n
    mov dword [rsi + PIC_REF], 0
.n:
    add rsi, PIC_SIZE
    dec ecx
    jnz .l
    ret

; sliding_window(rdi H)
FN(sliding_window)
sliding_window:
    xor r8d, r8d                    ; ns
    xor r9d, r9d                    ; nl
    xor r10d, r10d                  ; il piu' vecchio
    lea rsi, [rdi + H_PICS]
    mov rdx, [rdi + H_CUR]
    mov ecx, MAXPIC
.l:
    cmp dword [rsi + PIC_USED], 0
    je .n
    cmp rsi, rdx
    je .n
    mov eax, [rsi + PIC_REF]
    cmp eax, 1
    jne .lt
    inc r8d
    test r10, r10
    jz .o
    mov eax, [rsi + PIC_FRAME_NUM_WRAP]
    cmp eax, [r10 + PIC_FRAME_NUM_WRAP]
    jge .n
.o:
    mov r10, rsi
    jmp .n
.lt:
    cmp eax, 2
    jne .n
    inc r9d
.n:
    add rsi, PIC_SIZE
    dec ecx
    jnz .l
    test r8d, r8d
    jz .r
    mov rax, [rdi + H_S]
    mov eax, [rax + SPS_MAX_NUM_REF_FRAMES]
    mov ecx, 1
    cmp eax, ecx
    cmovl eax, ecx
    add r8d, r9d
    cmp r8d, eax
    jl .r
    mov dword [r10 + PIC_REF], 0
.r:
    ret

; calc_frame_num_wrap(rdi H, esi frame_num)
FN(calc_frame_num_wrap)
calc_frame_num_wrap:
    lea rdx, [rdi + H_PICS]
    mov ecx, MAXPIC
.l:
    cmp dword [rdx + PIC_USED], 0
    je .n
    cmp dword [rdx + PIC_REF], 1
    jne .n
    mov eax, [rdx + PIC_FRAME_NUM]
    cmp eax, esi
    jle .s
    sub eax, [rdi + H_MAX_FRAME_NUM]
.s:
    mov [rdx + PIC_FRAME_NUM_WRAP], eax
.n:
    add rdx, PIC_SIZE
    dec ecx
    jnz .l
    ret

; mmco(rdi H, rsi sh): marcatura adattiva (8.2.5.4)
FN(mmco)
mmco:
    PROLOG 0
    mov rbx, rdi
    mov r12, rsi
    mov r13, [rbx + H_CUR]
    xor r14d, r14d                  ; k
.k:
    cmp r14d, [r12 + SH_N_MMCO]
    jge .ret
    imul eax, r14d, 12
    lea r15, [r12 + SH_MMCO + rax]  ; m
    mov eax, [r15]
    cmp eax, 1
    je .o13
    cmp eax, 3
    je .o13
    cmp eax, 2
    je .o2
    cmp eax, 4
    je .o4
    cmp eax, 5
    je .o5
    cmp eax, 6
    je .o6
    jmp .kn
.o13:
    mov ebp, [r12 + SH_FRAME_NUM]
    sub ebp, [r15 + 4]
    dec ebp                         ; pn
    lea rsi, [rbx + H_PICS]
    mov ecx, MAXPIC
.o13l:
    cmp dword [rsi + PIC_USED], 0
    je .o13n
    cmp rsi, r13
    je .o13n
    cmp dword [rsi + PIC_REF], 1
    jne .o13n
    cmp [rsi + PIC_FRAME_NUM_WRAP], ebp
    jne .o13n
    cmp dword [r15], 1
    jne .o3
    mov dword [rsi + PIC_REF], 0
    jmp .o13n
.o3:
    mov eax, [r15 + 8]
    call .unlt
    mov dword [rsi + PIC_REF], 2
    mov [rsi + PIC_LONG_TERM_IDX], eax
.o13n:
    add rsi, PIC_SIZE
    dec ecx
    jnz .o13l
    jmp .kn
.o2:
    mov eax, [r15 + 4]
    lea rsi, [rbx + H_PICS]
    mov ecx, MAXPIC
.o2l:
    cmp dword [rsi + PIC_USED], 0
    je .o2n
    cmp rsi, r13
    je .o2n
    cmp dword [rsi + PIC_REF], 2
    jne .o2n
    cmp [rsi + PIC_LONG_TERM_IDX], eax
    jne .o2n
    mov dword [rsi + PIC_REF], 0
.o2n:
    add rsi, PIC_SIZE
    dec ecx
    jnz .o2l
    jmp .kn
.o4:
    mov eax, [r15 + 4]
    dec eax
    mov [rbx + H_MAX_LONG_TERM_IDX], eax
    lea rsi, [rbx + H_PICS]
    mov ecx, MAXPIC
.o4l:
    cmp rsi, r13
    je .o4n
    cmp dword [rsi + PIC_REF], 2
    jne .o4n
    cmp [rsi + PIC_LONG_TERM_IDX], eax
    jle .o4n
    mov dword [rsi + PIC_REF], 0
.o4n:
    add rsi, PIC_SIZE
    dec ecx
    jnz .o4l
    jmp .kn
.o5:
    mov rdi, rbx
    call unmark_all
    mov dword [rbx + H_MAX_LONG_TERM_IDX], -1
    mov dword [r13 + PIC_MMCO5], 1
    jmp .kn
.o6:
    mov eax, [r15 + 8]
    call .unlt
    mov dword [r13 + PIC_REF], 2
    mov [r13 + PIC_LONG_TERM_IDX], eax
.kn:
    inc r14d
    jmp .k
.ret:
    EPILOG 0
; toglie i lungo termine con indice eax (tranne la corrente); cambia rdx, r8
.unlt:
    lea rdx, [rbx + H_PICS]
    mov r8d, MAXPIC
.ul:
    cmp rdx, r13
    je .un
    cmp dword [rdx + PIC_REF], 2
    jne .un
    cmp [rdx + PIC_LONG_TERM_IDX], eax
    jne .un
    mov dword [rdx + PIC_REF], 0
.un:
    add rdx, PIC_SIZE
    dec r8d
    jnz .ul
    ret

; ordinamento per inserzione: rdi = Pic*[], esi = n, edx = scostamento del campo, ecx = 1 crescente / 0 decrescente
isort:
    push rbx
    push r12
    mov r8d, 1                      ; i
.i:
    cmp r8d, esi
    jge .r
    mov r9, [rdi + r8 * 8]          ; chiave
    mov r10d, [r9 + rdx]
    mov r11d, r8d                   ; j
.j:
    test r11d, r11d
    jz .put
    mov rbx, [rdi + r11 * 8 - 8]
    mov r12d, [rbx + rdx]
    test ecx, ecx
    jz .desc
    cmp r12d, r10d
    jle .put
    jmp .mv
.desc:
    cmp r12d, r10d
    jge .put
.mv:
    mov [rdi + r11 * 8], rbx
    dec r11d
    jmp .j
.put:
    mov [rdi + r11 * 8], r9
    inc r8d
    jmp .i
.r:
    pop r12
    pop rbx
    ret

; init_lists(rdi H, rsi sh): liste iniziali (8.2.4.2) e modifica (8.2.4.3)
IL_ST equ 0                         ; st[40]
IL_LT equ 320                       ; lt[40]
IL_INIT equ 640                     ; init[2][80]
IL_BEF equ 1920                     ; before[40]
IL_AFT equ 2240                     ; after[40]
IL_NS equ 2560
IL_NL equ 2564
IL_LEN equ 2568                     ; [2]
IL_NB equ 2576
IL_NA equ 2580
IL_L equ 2584
IL_N equ 2588
IL_PRED equ 2592
IL_IDX equ 2596
IL_K equ 2600
IL_SZ equ 2608
FN(init_lists)
init_lists:
    PROLOG IL_SZ
    mov rbx, rdi
    mov r12, rsi
    xor eax, eax
    mov [rsp + IL_NS], eax
    mov [rsp + IL_NL], eax
    mov [rsp + IL_LEN], rax
    lea rsi, [rbx + H_PICS]
    mov ecx, MAXPIC
.c:
    cmp dword [rsi + PIC_USED], 0
    je .cn
    cmp rsi, [rbx + H_CUR]
    je .cn
    mov eax, [rsi + PIC_REF]
    cmp eax, 1
    jne .c2
    mov edx, [rsp + IL_NS]
    mov [rsp + IL_ST + rdx * 8], rsi
    inc dword [rsp + IL_NS]
    jmp .cn
.c2:
    cmp eax, 2
    jne .cn
    mov edx, [rsp + IL_NL]
    mov [rsp + IL_LT + rdx * 8], rsi
    inc dword [rsp + IL_NL]
.cn:
    add rsi, PIC_SIZE
    dec ecx
    jnz .c
    lea rdi, [rsp + IL_LT]
    mov esi, [rsp + IL_NL]
    mov edx, PIC_LONG_TERM_IDX
    mov ecx, 1
    call isort
    mov eax, [r12 + SH_SLICE_TYPE]
    cmp eax, SL_P
    je .p
    cmp eax, SL_SP
    je .p
    cmp eax, SL_B
    jne .lists
    ; --- B ---
    xor eax, eax
    mov [rsp + IL_NB], eax
    mov [rsp + IL_NA], eax
    mov rax, [rbx + H_CUR]
    mov r8d, [rax + PIC_POC]
    xor ecx, ecx
.bs:
    cmp ecx, [rsp + IL_NS]
    jge .bsd
    mov rsi, [rsp + IL_ST + rcx * 8]
    cmp [rsi + PIC_POC], r8d
    jg .ba
    mov edx, [rsp + IL_NB]
    mov [rsp + IL_BEF + rdx * 8], rsi
    inc dword [rsp + IL_NB]
    jmp .bn
.ba:
    mov edx, [rsp + IL_NA]
    mov [rsp + IL_AFT + rdx * 8], rsi
    inc dword [rsp + IL_NA]
.bn:
    inc ecx
    jmp .bs
.bsd:
    lea rdi, [rsp + IL_BEF]
    mov esi, [rsp + IL_NB]
    mov edx, PIC_POC
    xor ecx, ecx
    call isort
    lea rdi, [rsp + IL_AFT]
    mov esi, [rsp + IL_NA]
    mov edx, PIC_POC
    mov ecx, 1
    call isort
    lea rdi, [rsp + IL_INIT]
    lea rsi, [rsp + IL_BEF]
    mov ecx, [rsp + IL_NB]
    call .app
    lea rsi, [rsp + IL_AFT]
    mov ecx, [rsp + IL_NA]
    call .app
    lea rsi, [rsp + IL_LT]
    mov ecx, [rsp + IL_NL]
    call .app
    mov [rsp + IL_LEN], eax
    lea rdi, [rsp + IL_INIT + 640]
    lea rsi, [rsp + IL_AFT]
    mov ecx, [rsp + IL_NA]
    call .app
    lea rsi, [rsp + IL_BEF]
    mov ecx, [rsp + IL_NB]
    call .app
    lea rsi, [rsp + IL_LT]
    mov ecx, [rsp + IL_NL]
    call .app
    mov [rsp + IL_LEN + 4], eax
    ; liste uguali con piu' di una voce: scambia le prime due di L1
    cmp eax, 1
    jle .lists
    cmp eax, [rsp + IL_LEN]
    jne .lists
    xor ecx, ecx
.same:
    mov rdx, [rsp + IL_INIT + rcx * 8]
    cmp rdx, [rsp + IL_INIT + 640 + rcx * 8]
    jne .lists
    inc ecx
    cmp ecx, eax
    jl .same
    mov rdx, [rsp + IL_INIT + 640]
    mov rcx, [rsp + IL_INIT + 648]
    mov [rsp + IL_INIT + 640], rcx
    mov [rsp + IL_INIT + 648], rdx
    jmp .lists
.p:
    lea rdi, [rsp + IL_ST]
    mov esi, [rsp + IL_NS]
    mov edx, PIC_FRAME_NUM_WRAP
    xor ecx, ecx
    call isort
    lea rdi, [rsp + IL_INIT]
    lea rsi, [rsp + IL_ST]
    mov ecx, [rsp + IL_NS]
    call .app
    lea rsi, [rsp + IL_LT]
    mov ecx, [rsp + IL_NL]
    call .app
    mov [rsp + IL_LEN], eax
.lists:
    mov dword [rsp + IL_L], 0
.l:
    mov r15d, [rsp + IL_L]
    imul eax, r15d, MAXREF * 8
    lea r13, [rbx + H_LIST + rax]   ; list[l]
    mov eax, [r12 + SH_NUM_REF_IDX_ACTIVE + r15 * 4]
    mov [rsp + IL_N], eax
    mov r14d, eax                   ; n
    mov rdi, r13
    mov ecx, MAXREF * 8
    xor eax, eax
    rep stosb
    xor ecx, ecx
    imul edx, r15d, 640
.cp:
    cmp ecx, r14d
    jge .cpd
    cmp ecx, [rsp + IL_LEN + r15 * 4]
    jge .cpd
    lea rax, [rsp + IL_INIT + rdx]
    mov rax, [rax + rcx * 8]
    mov [r13 + rcx * 8], rax
    inc ecx
    jmp .cp
.cpd:
    mov [rbx + H_LIST_LEN + r15 * 4], r14d
    ; modifica
    mov eax, [r12 + SH_FRAME_NUM]
    mov [rsp + IL_PRED], eax
    xor eax, eax
    mov [rsp + IL_IDX], eax
    mov [rsp + IL_K], eax
.mk:
    mov ecx, [rsp + IL_K]
    cmp ecx, [r12 + SH_N_MOD + r15 * 4]
    jge .mkd
    imul eax, r15d, 40
    add eax, ecx
    mov r8d, [r12 + SH_MOD + rax * 8]       ; idc
    mov r9d, [r12 + SH_MOD + rax * 8 + 4]   ; v
    xor ebp, ebp                    ; pic
    cmp r8d, 2
    jge .mlt
    mov eax, [rsp + IL_PRED]
    inc r9d
    test r8d, r8d
    jnz .madd
    sub eax, r9d
    jmp .mw
.madd:
    add eax, r9d
.mw:
    mov ecx, [rbx + H_MAX_FRAME_NUM]
    test eax, eax
    jns .mw1
    add eax, ecx
.mw1:
    cmp eax, ecx
    jl .mw2
    sub eax, ecx
.mw2:
    mov [rsp + IL_PRED], eax
    cmp eax, [r12 + SH_FRAME_NUM]
    jle .mw3
    sub eax, ecx                    ; pn
.mw3:
    xor ecx, ecx
.ms:
    cmp ecx, [rsp + IL_NS]
    jge .mfound
    mov rdx, [rsp + IL_ST + rcx * 8]
    cmp [rdx + PIC_FRAME_NUM_WRAP], eax
    jne .ms1
    mov rbp, rdx
.ms1:
    inc ecx
    jmp .ms
.mlt:
    xor ecx, ecx
.ml:
    cmp ecx, [rsp + IL_NL]
    jge .mfound
    mov rdx, [rsp + IL_LT + rcx * 8]
    cmp [rdx + PIC_LONG_TERM_IDX], r9d
    jne .ml1
    mov rbp, rdx
.ml1:
    inc ecx
    jmp .ml
.mfound:
    test rbp, rbp
    jz .mkn
    mov eax, [rsp + IL_IDX]
    cmp eax, r14d
    jge .mkn
    ; sposta in avanti e inserisce
    mov ecx, r14d
.sh:
    cmp ecx, eax
    jle .shd
    mov rdx, [r13 + rcx * 8 - 8]
    mov [r13 + rcx * 8], rdx
    dec ecx
    jmp .sh
.shd:
    mov [r13 + rax * 8], rbp
    inc eax
    mov [rsp + IL_IDX], eax
    mov edx, eax                    ; ni
    mov ecx, eax
.cmp:
    cmp ecx, r14d
    jg .mkn
    mov r8, [r13 + rcx * 8]
    cmp r8, rbp
    je .cmn
    mov [r13 + rdx * 8], r8
    inc edx
.cmn:
    inc ecx
    jmp .cmp
.mkn:
    inc dword [rsp + IL_K]
    jmp .mk
.mkd:
    mov qword [r13 + r14 * 8], 0
    ; voci mancanti: la prima presente
    xor eax, eax
    xor ecx, ecx
.any:
    cmp ecx, r14d
    jge .any2
    mov rax, [r13 + rcx * 8]
    test rax, rax
    jnz .any3
    inc ecx
    jmp .any
.any2:
    mov rax, [rbx + H_CUR]
.any3:
    xor ecx, ecx
.fill:
    cmp ecx, r14d
    jge .ln
    cmp qword [r13 + rcx * 8], 0
    jne .fn
    mov [r13 + rcx * 8], rax
.fn:
    inc ecx
    jmp .fill
.ln:
    inc dword [rsp + IL_L]
    cmp dword [rsp + IL_L], 2
    jl .l
    EPILOG IL_SZ
; accoda ecx puntatori da rsi a rdi (rdi avanza); eax = lunghezza totale (dal primo .app della lista)
.app:
    test ecx, ecx
    jz .apr
.apl:
    mov rdx, [rsi]
    mov [rdi], rdx
    add rsi, 8
    add rdi, 8
    dec ecx
    jnz .apl
.apr:
    ; eax = (rdi - inizio della lista) / 8
    lea rax, [rsp + 8 + IL_INIT]
    mov rdx, rdi
    sub rdx, rax
    cmp rdx, 640
    jb .ap0
    sub rdx, 640
.ap0:
    shr rdx, 3
    mov eax, edx
    ret

; =============================================================================
;  Inizio e fine di una figura
; =============================================================================
; flush_all(rdi H)
FN(flush_all)
flush_all:
    push rbx
    mov rbx, rdi
.b:
    mov rdi, rbx
    call bump
    test eax, eax
    jnz .b
    lea rsi, [rbx + H_PICS]
    mov ecx, MAXPIC
.l:
    cmp rsi, [rbx + H_CUR]
    je .n
    mov dword [rsi + PIC_USED], 0
    mov dword [rsi + PIC_REF], 0
.n:
    add rsi, PIC_SIZE
    dec ecx
    jnz .l
    pop rbx
    ret

; activate_sps(rdi H, esi id) -> eax 0 / -1
FN(activate_sps)
activate_sps:
    PROLOG 0
    mov rbx, rdi
    mov r13d, esi
    imul eax, esi, SPS_SIZE
    lea r12, [rbx + H_SPS + rax]    ; s
    mov r14d, [r12 + SPS_MB_WIDTH]
    shl r14d, 4                     ; w
    mov r15d, [r12 + SPS_MB_HEIGHT]
    shl r15d, 4                     ; ht
    xor ebp, ebp                    ; 1 se cambiano le dimensioni
    cmp [rbx + H_WIDTH], r14d
    jne .ch
    cmp [rbx + H_HEIGHT], r15d
    je .same
.ch:
    inc ebp
.same:
    cmp qword [rbx + H_S], 0
    je .set
    test ebp, ebp
    jnz .fl
    cmp [rbx + H_SPS_ID_ACTIVE], r13d
    jne .set
    mov [rbx + H_S], r12
    xor eax, eax
    jmp .ret
.fl:
    mov rdi, rbx
    call flush_all
.set:
    mov [rbx + H_S], r12
    mov [rbx + H_SPS_ID_ACTIVE], r13d
    test ebp, ebp
    jz .dims
    mov rdi, [rbx + H_MBI]
    movsxd rsi, dword [rbx + H_MBS]
    shl rsi, 7
    call h_munmap
    mov qword [rbx + H_MBI], 0
    mov eax, [r12 + SPS_MB_WIDTH]
    mov [rbx + H_MB_W], eax
    mov ecx, [r12 + SPS_MB_HEIGHT]
    mov [rbx + H_MB_H], ecx
    imul eax, ecx
    mov [rbx + H_MBS], eax
    mov [rbx + H_WIDTH], r14d
    mov [rbx + H_HEIGHT], r15d
    movsxd rsi, eax
    shl rsi, 7
    call h_mmap
    mov [rbx + H_MBI], rax
    test rax, rax
    jnz .dims
    mov dword [rbx + H_MBS], 0
    mov dword [rbx + H_WIDTH], 0
    mov dword [rbx + H_HEIGHT], 0
    mov eax, -1
    jmp .ret
.dims:
    mov ecx, [r12 + SPS_LOG2_MAX_FRAME_NUM]
    mov eax, 1
    shl eax, cl
    mov [rbx + H_MAX_FRAME_NUM], eax
    xor ecx, ecx                    ; dpb
    lea rsi, [ht_maxdpb]
.lv:
    mov eax, [rsi]
    test eax, eax
    jz .lvd
    cmp eax, [r12 + SPS_LEVEL_IDC]
    jne .lvn
    mov eax, [rsi + 4]
    xor edx, edx
    div dword [rbx + H_MBS]
    mov ecx, eax
.lvn:
    add rsi, 8
    jmp .lv
.lvd:
    test ecx, ecx
    jnz .d1
    mov ecx, 16
.d1:
    mov eax, 16
    cmp ecx, eax
    cmovg ecx, eax
    cmp dword [r12 + SPS_BITSTREAM_RESTRICTION], 0
    je .d2
    mov ecx, [r12 + SPS_MAX_DEC_FRAME_BUFFERING]
    mov eax, 1
    cmp ecx, eax
    cmovl ecx, eax
.d2:
    mov eax, [r12 + SPS_MAX_NUM_REF_FRAMES]
    cmp ecx, eax
    cmovl ecx, eax
    mov [rbx + H_DPB_SIZE], ecx
    xor eax, eax
.ret:
    EPILOG 0

; compute_poc(rdi H, rsi sh, rdx p): POC (8.2.1)
FN(compute_poc)
compute_poc:
    PROLOG 0
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, [rbx + H_S]
    xor r15d, r15d                  ; fno
    mov eax, [r14 + SPS_POC_TYPE]
    test eax, eax
    jnz .t12
    mov ecx, [r14 + SPS_LOG2_MAX_POC_LSB]
    mov ebp, 1
    shl ebp, cl                     ; max
    xor r8d, r8d                    ; msb_prev
    xor r9d, r9d                    ; lsb_prev
    cmp dword [r12 + SH_IDR], 0
    jne .t0
    cmp dword [rbx + H_PREV_MMCO5], 0
    je .t0b
    cmp dword [rbx + H_PREV_REF_BOTTOM], 0
    jne .t0
    mov r9d, [rbx + H_PREV_REF_TOP_POC]
    jmp .t0
.t0b:
    mov r8d, [rbx + H_POC_MSB_PREV]
    mov r9d, [rbx + H_POC_LSB_PREV]
.t0:
    mov eax, [r12 + SH_POC_LSB]     ; lsb
    mov ecx, ebp
    shr ecx, 1                      ; max / 2
    mov edx, r8d                    ; msb
    cmp eax, r9d
    jge .t0c
    mov r10d, r9d
    sub r10d, eax
    cmp r10d, ecx
    jl .t0e
    add edx, ebp
    jmp .t0e
.t0c:
    je .t0e
    mov r10d, eax
    sub r10d, r9d
    cmp r10d, ecx
    jle .t0e
    sub edx, ebp
.t0e:
    mov [rbx + H_CUR_MSB], edx
    add eax, edx
    mov [r13 + PIC_TOP_POC], eax
    add eax, [r12 + SH_DELTA_POC_BOTTOM]
    mov [r13 + PIC_BOTTOM_POC], eax
    jmp .done
.t12:
    mov ecx, [rbx + H_FRAME_NUM_OFFSET_PREV]
    cmp dword [rbx + H_PREV_MMCO5], 0
    je .pf
    xor ecx, ecx
.pf:
    cmp dword [r12 + SH_IDR], 0
    jne .fz
    mov r15d, ecx
    mov eax, [rbx + H_PREV_FRAME_NUM]
    cmp eax, [r12 + SH_FRAME_NUM]
    jle .fz
    add r15d, [rbx + H_MAX_FRAME_NUM]
.fz:
    cmp dword [r14 + SPS_POC_TYPE], 1
    jne .t2
    ; tipo 1
    mov ebp, [r14 + SPS_NUM_REF_FRAMES_IN_POC_CYCLE]   ; n
    xor r8d, r8d                    ; abs
    test ebp, ebp
    jz .a1
    lea r8d, [r15 + 0]
    add r8d, [r12 + SH_FRAME_NUM]
.a1:
    cmp dword [r12 + SH_NAL_REF_IDC], 0
    jne .a2
    test r8d, r8d
    jle .a2
    dec r8d
.a2:
    xor r9d, r9d                    ; exp
    test r8d, r8d
    jle .a4
    xor r10d, r10d                  ; delta
    xor ecx, ecx
.a3:
    cmp ecx, ebp
    jge .a3d
    add r10d, [r14 + SPS_OFFSET_FOR_REF_FRAME + rcx * 4]
    inc ecx
    jmp .a3
.a3d:
    lea eax, [r8 - 1]
    xor edx, edx
    div ebp                         ; eax cyc, edx in
    imul eax, r10d
    mov r9d, eax
    xor ecx, ecx
.a5:
    cmp ecx, edx
    jg .a4
    add r9d, [r14 + SPS_OFFSET_FOR_REF_FRAME + rcx * 4]
    inc ecx
    jmp .a5
.a4:
    cmp dword [r12 + SH_NAL_REF_IDC], 0
    jne .a6
    add r9d, [r14 + SPS_OFFSET_FOR_NON_REF_PIC]
.a6:
    add r9d, [r12 + SH_DELTA_POC]
    mov [r13 + PIC_TOP_POC], r9d
    add r9d, [r14 + SPS_OFFSET_FOR_TOP_TO_BOTTOM_FIELD]
    add r9d, [r12 + SH_DELTA_POC + 4]
    mov [r13 + PIC_BOTTOM_POC], r9d
    jmp .done
.t2:
    xor eax, eax
    cmp dword [r12 + SH_IDR], 0
    jne .t2s
    lea eax, [r15 + 0]
    add eax, [r12 + SH_FRAME_NUM]
    add eax, eax
    cmp dword [r12 + SH_NAL_REF_IDC], 0
    jne .t2s
    dec eax
.t2s:
    mov [r13 + PIC_TOP_POC], eax
    mov [r13 + PIC_BOTTOM_POC], eax
.done:
    mov [rbx + H_CUR_FNO], r15d
    mov eax, [r13 + PIC_TOP_POC]
    mov ecx, [r13 + PIC_BOTTOM_POC]
    cmp eax, ecx
    cmovg eax, ecx
    mov [r13 + PIC_POC], eax
    EPILOG 0

; fill_gap(rdi H, rsi sh) -> eax 0 / -1: fotogrammi "non esistenti" (8.2.5.2)
SHZ equ (SH_SIZE + 15) & ~15
FN(fill_gap)
fill_gap:
    PROLOG SHZ
    mov rbx, rdi
    mov r12, rsi
    cmp dword [r12 + SH_IDR], 0
    jne .ok
    mov eax, [r12 + SH_FRAME_NUM]
    cmp eax, [rbx + H_PREV_REF_FRAME_NUM]
    je .ok
    mov eax, [rbx + H_PREV_REF_FRAME_NUM]
    inc eax
    xor edx, edx
    div dword [rbx + H_MAX_FRAME_NUM]
    mov r13d, edx                   ; unused
.l:
    cmp r13d, [r12 + SH_FRAME_NUM]
    je .ok
    mov rdi, rbx
    call pic_alloc
    test rax, rax
    jz .err
    mov r14, rax                    ; p
    mov r15, [rbx + H_CUR]          ; save
    mov [rbx + H_CUR], r14
    mov dword [r14 + PIC_NONEXIST], 1
    mov [r14 + PIC_FRAME_NUM], r13d
    mov rdi, rsp
    mov rsi, r12
    mov ecx, SH_SIZE
    rep movsb
    mov [rsp + SH_FRAME_NUM], r13d
    mov dword [rsp + SH_NAL_REF_IDC], 1
    mov dword [rsp + SH_IDR], 0
    mov qword [rsp + SH_DELTA_POC], 0
    mov rdi, rbx
    mov rsi, rsp
    mov rdx, r14
    call compute_poc
    mov rax, [rbx + H_S]
    cmp dword [rax + SPS_POC_TYPE], 0
    jne .p
    xor eax, eax
    mov [r14 + PIC_POC], eax
    mov [r14 + PIC_TOP_POC], eax
    mov [r14 + PIC_BOTTOM_POC], eax
.p:
    mov rdi, rbx
    mov esi, r13d
    call calc_frame_num_wrap
    mov rdi, rbx
    call sliding_window
    mov rdi, rbx
    call free_unused
.bp:
    mov rdi, rbx
    call dpb_fullness
    cmp eax, [rbx + H_DPB_SIZE]
    jl .bpd
    mov rdi, rbx
    call bump
    test eax, eax
    jnz .bp
.bpd:
    mov dword [r14 + PIC_REF], 1
    mov dword [r14 + PIC_OUTPUT], 0
    mov rdi, [r14 + PIC_REFI]
    mov ecx, [rbx + H_MBS]
    shl ecx, 3                      ; refi[0] e refi[1] sono contigui
    mov al, -1
    rep stosb
    mov [rbx + H_CUR], r15
    mov [rbx + H_PREV_FRAME_NUM], r13d
    mov [rbx + H_PREV_REF_FRAME_NUM], r13d
    mov eax, [rbx + H_CUR_FNO]
    mov [rbx + H_FRAME_NUM_OFFSET_PREV], eax
    mov dword [rbx + H_PREV_MMCO5], 0
    lea eax, [r13 + 1]
    xor edx, edx
    div dword [rbx + H_MAX_FRAME_NUM]
    mov r13d, edx
    jmp .l
.ok:
    xor eax, eax
    jmp .ret
.err:
    mov eax, -1
.ret:
    EPILOG SHZ

; start_picture(rdi H, rsi sh) -> eax 0 / -1
FN(start_picture)
start_picture:
    PROLOG 0
    mov rbx, rdi
    mov r12, rsi
    imul eax, [r12 + SH_PPS_ID], PPS_SIZE
    mov esi, [rbx + H_PPS + rax + PPS_SPS_ID]
    mov rdi, rbx
    call activate_sps
    test eax, eax
    js .err
    cmp dword [r12 + SH_IDR], 0
    jne .ng
    cmp dword [rbx + H_PREV_REF_FRAME_NUM], 0
    jl .ng
    mov rdi, rbx
    mov rsi, r12
    call fill_gap
    test eax, eax
    js .err
.ng:
    mov rdi, rbx
    call pic_alloc
    test rax, rax
    jz .err
    mov r13, rax
    mov [rbx + H_CUR], rax
    mov eax, [r12 + SH_FRAME_NUM]
    mov [r13 + PIC_FRAME_NUM], eax
    mov eax, [r12 + SH_IDR]
    mov [r13 + PIC_IDR], eax
    mov rax, [rbx + H_PTS]
    mov [r13 + PIC_PTS], rax
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call compute_poc
    mov rax, [rbx + H_S]
    mov ecx, [rax + SPS_CROP_LEFT]
    mov [r13 + PIC_CROP_L], ecx
    mov edx, [rbx + H_WIDTH]
    sub edx, ecx
    sub edx, [rax + SPS_CROP_RIGHT]
    mov [r13 + PIC_CROP_W], edx
    mov ecx, [rax + SPS_CROP_TOP]
    mov [r13 + PIC_CROP_T], ecx
    mov edx, [rbx + H_HEIGHT]
    sub edx, ecx
    sub edx, [rax + SPS_CROP_BOTTOM]
    mov [r13 + PIC_CROP_H], edx
    mov rdi, rbx
    mov esi, [r12 + SH_FRAME_NUM]
    call calc_frame_num_wrap
    mov rdi, [rbx + H_MBI]
    mov ecx, [rbx + H_MBS]
    test ecx, ecx
    jz .s
.sl:
    mov dword [rdi + MBI_SLICE], -1
    add rdi, MBI_SIZE
    dec ecx
    jnz .sl
.s:
    mov dword [rbx + H_SLICE_NUM], 0
    lea rdi, [rbx + H_SH0]
    mov rsi, r12
    mov ecx, SH_SIZE
    rep movsb
    mov dword [rbx + H_PIC_STARTED], 1
    xor eax, eax
    jmp .ret
.err:
    mov eax, -1
.ret:
    EPILOG 0

; deblock_picture(rdi H)
FN(deblock_picture)
deblock_picture:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    xor r12d, r12d
.l:
    cmp r12d, [rbx + H_MBS]
    jge .r
    mov rdi, rbx
    mov esi, r12d
    call deblock_mb
    inc r12d
    jmp .l
.r:
    pop r13
    pop r12
    pop rbx
    ret

; pad_picture(rdi H, rsi p)
FN(pad_picture)
pad_picture:
    push rbx
    mov rbx, rsi
    mov rdi, [rbx + PIC_Y]
    mov esi, [rbx + PIC_STRIDE]
    mov edx, [rbx + PIC_W]
    mov ecx, [rbx + PIC_H]
    mov r8d, PADY
    call pad_plane
    mov rdi, [rbx + PIC_U]
    call .c
    mov rdi, [rbx + PIC_V]
    call .c
    pop rbx
    ret
.c:
    mov esi, [rbx + PIC_CSTRIDE]
    mov edx, [rbx + PIC_W]
    shr edx, 1
    mov ecx, [rbx + PIC_H]
    shr ecx, 1
    mov r8d, PADY / 2
    jmp pad_plane

; finish_picture(rdi H)
FN(finish_picture)
finish_picture:
    PROLOG 0
    mov rbx, rdi
    cmp dword [rbx + H_PIC_STARTED], 0
    je .ret
    mov dword [rbx + H_PIC_STARTED], 0
    lea r12, [rbx + H_SH0]          ; sh
    mov r13, [rbx + H_CUR]          ; cur
    mov rdi, rbx
    call deblock_picture
    mov rdi, rbx
    mov rsi, r13
    call pad_picture
    ; marcatura (8.2.5)
    cmp dword [r12 + SH_NAL_REF_IDC], 0
    je .mk
    cmp dword [r12 + SH_IDR], 0
    je .nidr
    mov rdi, rbx
    call unmark_all
    cmp dword [r12 + SH_LONG_TERM_REFERENCE_FLAG], 0
    je .st
    mov dword [r13 + PIC_REF], 2
    mov dword [r13 + PIC_LONG_TERM_IDX], 0
    mov dword [rbx + H_MAX_LONG_TERM_IDX], 0
    jmp .mk
.st:
    mov dword [r13 + PIC_REF], 1
    mov dword [rbx + H_MAX_LONG_TERM_IDX], -1
    jmp .mk
.nidr:
    mov dword [r13 + PIC_REF], 1
    cmp dword [r12 + SH_ADAPTIVE_MARKING], 0
    je .sw
    mov rdi, rbx
    mov rsi, r12
    call mmco
    jmp .m2
.sw:
    mov rdi, rbx
    call sliding_window
.m2:
    cmp dword [r13 + PIC_REF], 2
    je .mk
    mov dword [r13 + PIC_REF], 1
.mk:
    cmp dword [r13 + PIC_MMCO5], 0
    je .pm
    mov eax, [r13 + PIC_TOP_POC]
    mov ecx, [r13 + PIC_BOTTOM_POC]
    cmp eax, ecx
    cmovg eax, ecx
    sub [r13 + PIC_TOP_POC], eax
    sub [r13 + PIC_BOTTOM_POC], eax
    mov dword [r13 + PIC_POC], 0
    mov dword [r13 + PIC_FRAME_NUM], 0
.pm:
    ; memoria del POC e di frame_num
    mov eax, [r13 + PIC_MMCO5]
    mov [rbx + H_PREV_MMCO5], eax
    xor ecx, ecx
    test eax, eax
    jnz .pf
    mov ecx, [r12 + SH_FRAME_NUM]
.pf:
    mov [rbx + H_PREV_FRAME_NUM], ecx
    mov eax, [rbx + H_CUR_FNO]
    mov [rbx + H_FRAME_NUM_OFFSET_PREV], eax
    cmp dword [r12 + SH_NAL_REF_IDC], 0
    je .dpb
    mov [rbx + H_PREV_REF_FRAME_NUM], ecx
    mov eax, [rbx + H_CUR_MSB]
    mov [rbx + H_POC_MSB_PREV], eax
    mov eax, [r12 + SH_POC_LSB]
    mov [rbx + H_POC_LSB_PREV], eax
    mov dword [rbx + H_PREV_REF_BOTTOM], 0
    mov eax, [r13 + PIC_TOP_POC]
    mov [rbx + H_PREV_REF_TOP_POC], eax
    cmp dword [r13 + PIC_MMCO5], 0
    je .dpb
    mov dword [rbx + H_POC_MSB_PREV], 0
    mov [rbx + H_POC_LSB_PREV], eax
.dpb:
    ; memorizzazione nel DPB (C.4.4, C.4.5)
    cmp dword [r12 + SH_IDR], 0
    je .d1
    cmp dword [r12 + SH_NO_OUTPUT_OF_PRIOR_PICS], 0
    je .d1
    lea rsi, [rbx + H_PICS]
    mov ecx, MAXPIC
.np:
    cmp rsi, r13
    je .npn
    mov dword [rsi + PIC_USED], 0
    mov dword [rsi + PIC_OUTPUT], 0
.npn:
    add rsi, PIC_SIZE
    dec ecx
    jnz .np
.d1:
    mov rdi, rbx
    call free_unused
    cmp dword [r12 + SH_IDR], 0
    jne .bf
    cmp dword [r13 + PIC_MMCO5], 0
    je .d2
.bf:
    mov rdi, rbx
    call bump
    test eax, eax
    jnz .bf
    mov rdi, rbx
    call free_unused
.d2:
    mov dword [r13 + PIC_OUTPUT], 1
    cmp dword [r13 + PIC_REF], 0
    je .nref
.rb:
    mov rdi, rbx
    call dpb_fullness
    cmp eax, [rbx + H_DPB_SIZE]
    jl .end
    mov rdi, rbx
    call bump
    test eax, eax
    jnz .rb
    jmp .end
.nref:
    mov rdi, rbx
    call dpb_fullness
    cmp eax, [rbx + H_DPB_SIZE]
    jl .end
    ; c'e' un fotogramma da mostrare con POC <= di quello corrente?
    lea rsi, [rbx + H_PICS]
    mov ecx, MAXPIC
    mov edx, [r13 + PIC_POC]
.lw:
    cmp dword [rsi + PIC_USED], 0
    je .lwn
    cmp rsi, r13
    je .lwn
    cmp dword [rsi + PIC_OUTPUT], 0
    je .lwn
    cmp [rsi + PIC_POC], edx
    jle .bmp
.lwn:
    add rsi, PIC_SIZE
    dec ecx
    jnz .lw
    mov rdi, rbx
    mov rsi, r13
    call output_pic
    jmp .end
.bmp:
    mov rdi, rbx
    call bump
    jmp .nref
.end:
    mov qword [rbx + H_CUR], 0
.ret:
    EPILOG 0

; =============================================================================
;  Fetta, NAL, API
; =============================================================================
; decode_slice(rdi H) -> eax 0 / -1
FN(decode_slice)
decode_slice:
    PROLOG 0
    mov rbx, rdi
    lea r12, [rbx + H_SH]
    imul eax, [r12 + SH_PPS_ID], PPS_SIZE
    lea rax, [rbx + H_PPS + rax]
    mov [rbx + H_P], rax
    mov rdi, rbx
    call setup_dequant
    mov r13d, [r12 + SH_SLICE_TYPE]
    cmp r13d, SL_I
    je .nl
    cmp r13d, SL_SI
    je .nl
    mov rdi, rbx
    mov rsi, r12
    call init_lists
    xor ecx, ecx                    ; l
.ck:
    xor edx, edx
.cki:
    cmp edx, [rbx + H_LIST_LEN + rcx * 4]
    jge .ckn
    imul eax, ecx, MAXREF
    add eax, edx
    cmp qword [rbx + H_LIST + rax * 8], 0
    je .err
    inc edx
    jmp .cki
.ckn:
    inc ecx
    cmp r13d, SL_B
    jne .nl
    cmp ecx, 2
    jl .ck
.nl:
    ; pesi impliciti
    cmp r13d, SL_B
    jne .qp
    mov rax, [rbx + H_P]
    cmp dword [rax + PPS_WEIGHTED_BIPRED_IDC], 2
    jne .qp
    xor r14d, r14d                  ; i
.iw:
    cmp r14d, [rbx + H_LIST_LEN]
    jge .qp
    xor r15d, r15d                  ; j
.jw:
    cmp r15d, [rbx + H_LIST_LEN + 4]
    jge .iwn
    mov r8, [rbx + H_LIST + r14 * 8]
    lea eax, [r15 + MAXREF]
    mov r9, [rbx + H_LIST + rax * 8]
    mov ebp, 32                     ; w
    mov eax, [r9 + PIC_POC]
    sub eax, [r8 + PIC_POC]
    call .clip128
    test eax, eax
    jz .ws
    cmp dword [r8 + PIC_REF], 2
    je .ws
    cmp dword [r9 + PIC_REF], 2
    je .ws
    mov edi, eax                    ; td
    mov rax, [rbx + H_CUR]
    mov eax, [rax + PIC_POC]
    sub eax, [r8 + PIC_POC]
    call .clip128
    mov esi, eax                    ; tb
    mov eax, edi
    cdq
    sub eax, edx
    sar eax, 1
    mov edx, eax
    neg edx
    cmovs edx, eax
    lea eax, [rdx + 16384]
    cdq
    idiv edi
    imul eax, esi
    add eax, 32
    sar eax, 6
    mov edx, -1024
    cmp eax, edx
    cmovl eax, edx
    mov edx, 1023
    cmp eax, edx
    cmovg eax, edx
    sar eax, 2
    cmp eax, -64
    jl .ws
    cmp eax, 128
    jg .ws
    mov ebp, 64
    sub ebp, eax
.ws:
    mov eax, r14d
    shl eax, 5
    add eax, r15d
    mov [rbx + H_IMPLICIT_W + rax * 4], ebp
    inc r15d
    jmp .jw
.iwn:
    inc r14d
    jmp .iw
.qp:
    mov rax, [rbx + H_P]
    mov ecx, [rax + PPS_PIC_INIT_QP]
    add ecx, [r12 + SH_QP_DELTA]
    mov [rbx + H_MB_QP], ecx
    cmp ecx, 51
    ja .err
    mov dword [rbx + H_LAST_DQP], 0
    mov r14d, [rax + PPS_CABAC]     ; cabac
    xor r15d, r15d                  ; islice
    cmp r13d, SL_I
    je .is
    cmp r13d, SL_SI
    jne .nis
.is:
    inc r15d
.nis:
    test r14d, r14d
    jz .nc
    mov rdi, rbx
    call cabac_init_ctx
    mov rdi, rbx
    call cabac_init_engine
.nc:
    mov ebp, [r12 + SH_FIRST_MB]    ; addr
    cmp ebp, [rbx + H_MBS]
    jae .err
.mb:
    test r15d, r15d
    jnz .one
    test r14d, r14d
    jnz .one
    ; CAVLC: mb_skip_run
    call rd_ue
    mov ecx, [rbx + H_MBS]
    sub ecx, ebp
    cmp eax, ecx
    ja .err
    mov [rsp], eax                  ; (spazio dell'allineamento)
.run:
    cmp dword [rsp], 0
    je .rund
    dec dword [rsp]
    call .pos
    mov rdi, rbx
    call fill_caches
    mov rdi, rbx
    mov esi, 1
    call decode_mb
    inc ebp
    jmp .run
.rund:
    mov rax, [rbx + H_BR + 8]
    cmp rax, [rbx + H_BR + 16]
    jge .ok
    cmp ebp, [rbx + H_MBS]
    jge .err
.one:
    call .pos
    mov rdi, rbx
    call fill_caches
    xor esi, esi
    test r15d, r15d
    jnz .dm
    test r14d, r14d
    jz .dm
    xor esi, esi
    mov rax, [rbx + H_MA]
    test rax, rax
    jz .s1
    test dword [rax + MBI_TYPE], 0x100
    jnz .s1
    inc esi
.s1:
    mov rax, [rbx + H_MB]
    test rax, rax
    jz .s2
    test dword [rax + MBI_TYPE], 0x100
    jnz .s2
    inc esi
.s2:
    add esi, 11
    cmp r13d, SL_B
    jne .s3
    add esi, 13
.s3:
    call cabac_dec
    mov esi, eax
.dm:
    mov rdi, rbx
    call decode_mb
    test eax, eax
    js .mberr
    inc ebp
    test r14d, r14d
    jz .mv
    call cabac_term
    test eax, eax
    jnz .ok
    jmp .more
.mv:
    mov rax, [rbx + H_BR + 8]
    cmp rax, [rbx + H_BR + 16]
    jge .ok
.more:
    cmp ebp, [rbx + H_MBS]
    jge .err
    jmp .mb
.mberr:
    MSG "h264: errore in un macroblocco"
.err:
    mov eax, -1
    jmp .ret
.ok:
    xor eax, eax
.ret:
    EPILOG 0
; posizione del macroblocco ebp (pila spostata di 8)
.pos:
    mov [rbx + H_MB_ADDR], ebp
    mov eax, ebp
    xor edx, edx
    div dword [rbx + H_MB_W]
    mov [rbx + H_MB_X], edx
    mov [rbx + H_MB_Y], eax
    movsxd rax, ebp
    shl rax, 7
    add rax, [rbx + H_MBI]
    mov ecx, [rbx + H_SLICE_NUM]
    mov [rax + MBI_SLICE], ecx
    ret
.clip128:
    mov edx, -128
    cmp eax, edx
    cmovl eax, edx
    mov edx, 127
    cmp eax, edx
    cmovg eax, edx
    ret

; new_picture(rdi H, rsi a) -> eax 1 se la fetta comincia un fotogramma nuovo (7.4.1.2.4)
FN(new_picture)
new_picture:
    mov eax, 1
    cmp dword [rdi + H_PIC_STARTED], 0
    je .r
    lea rdx, [rdi + H_SH0]          ; b
    mov ecx, [rsi + SH_FRAME_NUM]
    cmp ecx, [rdx + SH_FRAME_NUM]
    jne .r
    mov ecx, [rsi + SH_PPS_ID]
    cmp ecx, [rdx + SH_PPS_ID]
    jne .r
    mov ecx, [rsi + SH_FIELD_PIC]
    cmp ecx, [rdx + SH_FIELD_PIC]
    jne .r
    mov ecx, [rsi + SH_BOTTOM_FIELD]
    cmp ecx, [rdx + SH_BOTTOM_FIELD]
    jne .r
    xor ecx, ecx
    cmp dword [rsi + SH_NAL_REF_IDC], 0
    sete cl
    xor r8d, r8d
    cmp dword [rdx + SH_NAL_REF_IDC], 0
    sete r8b
    cmp ecx, r8d
    jne .r
    mov ecx, [rsi + SH_IDR]
    cmp ecx, [rdx + SH_IDR]
    jne .r
    imul ecx, [rsi + SH_PPS_ID], PPS_SIZE
    mov ecx, [rdi + H_PPS + rcx + PPS_SPS_ID]
    imul ecx, ecx, SPS_SIZE
    mov ecx, [rdi + H_SPS + rcx + SPS_POC_TYPE]
    test ecx, ecx
    jnz .p1
    mov r8d, [rsi + SH_POC_LSB]
    cmp r8d, [rdx + SH_POC_LSB]
    jne .r
    mov r8d, [rsi + SH_DELTA_POC_BOTTOM]
    cmp r8d, [rdx + SH_DELTA_POC_BOTTOM]
    jne .r
.p1:
    cmp ecx, 1
    jne .p2
    mov r8, [rsi + SH_DELTA_POC]
    cmp r8, [rdx + SH_DELTA_POC]
    jne .r
.p2:
    cmp dword [rsi + SH_IDR], 0
    je .z
    mov ecx, [rsi + SH_IDR_PIC_ID]
    cmp ecx, [rdx + SH_IDR_PIC_ID]
    jne .r
.z:
    xor eax, eax
.r:
    ret

; nal_unescape(rdi H, rsi d, rdx n) -> eax 0 / -1: toglie i byte di emulazione e trova il bit di stop
FN(nal_unescape)
nal_unescape:
    PROLOG 0
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    lea rax, [r13 + 64]
    cmp [rbx + H_RBSP_CAP], rax
    jge .have
    mov rdi, [rbx + H_RBSP]
    mov rsi, [rbx + H_RBSP_CAP]
    call h_munmap
    lea rsi, [r13 + 4096]
    mov [rbx + H_RBSP_CAP], rsi
    call h_mmap
    mov [rbx + H_RBSP], rax
    test rax, rax
    jnz .have
    mov qword [rbx + H_RBSP_CAP], 0
    mov eax, -1
    jmp .ret
.have:
    mov rdi, [rbx + H_RBSP]
    xor ecx, ecx                    ; i
    xor edx, edx                    ; zeri consecutivi
    mov r8, rdi                     ; uscita
.l:
    cmp rcx, r13
    jge .e
    movzx eax, byte [r12 + rcx]
    inc rcx
    cmp edx, 2
    jl .c
    cmp eax, 3
    jne .c
    xor edx, edx
    jmp .l
.c:
    inc edx
    test eax, eax
    jz .s
    xor edx, edx
.s:
    mov [r8], al
    inc r8
    jmp .l
.e:
    pxor xmm0, xmm0
    movdqu [r8], xmm0
    movdqu [r8 + 16], xmm0
    movdqu [r8 + 32], xmm0
    movdqu [r8 + 48], xmm0
    ; toglie gli zeri finali
.t:
    cmp r8, rdi
    je .t0
    cmp byte [r8 - 1], 0
    jne .t0
    dec r8
    jmp .t
.t0:
    mov [rbx + H_BR], rdi
    mov qword [rbx + H_BR + 8], 0
    sub r8, rdi                     ; o
    xor eax, eax
    test r8, r8
    jz .end
    movzx ecx, byte [rdi + r8 - 1]
    bsf ecx, ecx
    lea rax, [r8 * 8 - 1]
    sub rax, rcx
.end:
    mov [rbx + H_BR + 16], rax
    xor eax, eax
.ret:
    EPILOG 0

; decode_nal(rdi H, rsi d, rdx n) -> eax 0 / -1
FN(decode_nal)
decode_nal:
    PROLOG SHZ
    mov rbx, rdi
    xor eax, eax
    test rdx, rdx
    jle .ret
    movzx r12d, byte [rsi]
    mov r13d, r12d
    shr r13d, 5
    and r13d, 3                     ; nri
    and r12d, 31                    ; nut
    inc rsi
    dec rdx
    mov rdi, rbx
    call nal_unescape
    test eax, eax
    js .ret
    cmp r12d, 1
    je .slice
    cmp r12d, 5
    je .slice
    cmp r12d, 7
    je .sps
    cmp r12d, 8
    je .pps
    cmp r12d, 9
    jb .z
    cmp r12d, 11
    ja .z
    mov rdi, rbx
    call finish_picture
.z:
    xor eax, eax
    jmp .ret
.sps:
    mov rdi, rbx
    call parse_sps
    jmp .ret
.pps:
    mov rdi, rbx
    call parse_pps
    jmp .ret
.slice:
    mov rdi, rbx
    mov rsi, rsp
    mov edx, r12d
    mov ecx, r13d
    call parse_slice_header
    test eax, eax
    js .ret
    xor eax, eax
    cmp dword [rsp + SH_REDUNDANT_PIC_CNT], 0
    jg .ret
    cmp dword [rsp + SH_SLICE_TYPE], SL_SP
    jb .nsp
    MSG "h264: fette SP/SI non gestite"
    mov eax, -1
    jmp .ret
.nsp:
    imul eax, [rsp + SH_PPS_ID], PPS_SIZE
    mov r14d, [rbx + H_PPS + rax + PPS_SPS_ID]  ; sps della fetta
    cmp r14d, [rbx + H_SPS_ID_ACTIVE]
    je .s1
    mov rdi, rbx
    call finish_picture
.s1:
    imul eax, r14d, SPS_SIZE
    cmp dword [rsp + SH_FIELD_PIC], 0
    jne .il
    cmp dword [rbx + H_SPS + rax + SPS_MBAFF], 0
    je .s2
.il:
    MSG "h264: interlacciato non gestito"
    mov eax, -1
    jmp .ret
.s2:
    mov rdi, rbx
    mov rsi, rsp
    call new_picture
    test eax, eax
    jz .same
    mov rdi, rbx
    call finish_picture
    mov rdi, rbx
    mov rsi, rsp
    call start_picture
    test eax, eax
    js .ret
    jmp .cp
.same:
    inc dword [rbx + H_SLICE_NUM]
.cp:
    lea rdi, [rbx + H_SH]
    mov rsi, rsp
    mov ecx, SH_SIZE
    rep movsb
    mov eax, -1
    cmp r14d, [rbx + H_SPS_ID_ACTIVE]
    jne .ret
    mov rdi, rbx
    call decode_slice
.ret:
    EPILOG SHZ

; h264_new() -> rax decodificatore (0 se manca memoria)
global h264_new
h264_new:
    push rbx
    mov esi, H_SIZE
    call h_mmap
    test rax, rax
    jz .r
    mov dword [rax + H_PREV_REF_FRAME_NUM], -1
    mov dword [rax + H_MAX_LONG_TERM_IDX], -1
    mov dword [rax + H_SPS_ID_ACTIVE], -1
    mov dword [rax + H_NAL_LEN], 4
.r:
    pop rbx
    ret

; release_held(rdi H)
FN(release_held)
release_held:
    lea rsi, [rdi + H_PICS]
    mov ecx, MAXPIC
.l:
    cmp dword [rsi + PIC_HELD], 2
    jne .n
    mov dword [rsi + PIC_HELD], 0
.n:
    add rsi, PIC_SIZE
    dec ecx
    jnz .l
    ret

; h264_decode(rdi H, rsi dati, rdx n, rcx pts, r8d flags) -> eax 0 / -1
global h264_decode
h264_decode:
    PROLOG 16
    mov rbx, rdi
    mov r12, rsi                    ; dati
    mov r13, rdx                    ; n
    mov [rsp], r8d                  ; flags
    mov dword [rsp + 4], 0          ; errore
    mov [rbx + H_PTS], rcx
    mov rdi, rbx
    call release_held
    test dword [rsp], 2
    jz .annexb
    ; NAL con prefisso di lunghezza (1, 2 o 4 byte)
    xor r14d, r14d                  ; i
.lp:
    mov ecx, [rbx + H_NAL_LEN]
    lea rax, [r14 + rcx]
    cmp rax, r13
    jg .end
    xor r15d, r15d
.lb:
    shl r15, 8
    movzx eax, byte [r12 + r14]
    or r15, rax
    inc r14
    dec ecx
    jnz .lb
    mov rax, r13
    sub rax, r14
    cmp r15, rax
    jg .end
    mov rdi, rbx
    lea rsi, [r12 + r14]
    mov rdx, r15
    call decode_nal
    or [rsp + 4], eax
    add r14, r15
    jmp .lp
.annexb:
    xor r14d, r14d                  ; i
    mov r15, -1                     ; inizio del NAL
.ab:
    lea rax, [r14 + 2]
    cmp rax, r13
    jge .abe
    cmp byte [r12 + r14 + 2], 1
    ja .ab3                         ; byte > 1: il codice non puo' finire prima di i + 3
    jne .ab1
    cmp word [r12 + r14], 0
    jne .ab1
    ; codice d'inizio in i
    test r15, r15
    js .abs
    mov rbp, r14                    ; fine
.abz:
    cmp rbp, r15
    jle .abd
    cmp byte [r12 + rbp - 1], 0
    jne .abd
    dec rbp
    jmp .abz
.abd:
    mov rdi, rbx
    lea rsi, [r12 + r15]
    mov rdx, rbp
    sub rdx, r15
    call decode_nal
    or [rsp + 4], eax
.abs:
    add r14, 3
    mov r15, r14
    jmp .ab
.ab3:
    add r14, 3
    jmp .ab
.ab1:
    inc r14
    jmp .ab
.abe:
    test r15, r15
    js .end
    mov rdi, rbx
    lea rsi, [r12 + r15]
    mov rdx, r13
    sub rdx, r15
    call decode_nal
    or [rsp + 4], eax
.end:
    test dword [rsp], 1
    jz .ret
    mov rdi, rbx
    call finish_picture
.ret:
    mov eax, [rsp + 4]
    sar eax, 31                     ; 0 o -1
    EPILOG 16

; h264_frame(rdi H) -> rax figura o 0
global h264_frame
h264_frame:
    xor eax, eax
    cmp dword [rdi + H_OUTQ_N], 0
    je .r
    mov ecx, [rdi + H_OUTQ_R]
    mov rax, [rdi + H_OUTQ + rcx * 8]
    inc ecx
    cmp ecx, MAXPIC
    jl .w
    xor ecx, ecx
.w:
    mov [rdi + H_OUTQ_R], ecx
    dec dword [rdi + H_OUTQ_N]
    mov dword [rax + PIC_HELD], 2
.r:
    ret

; h264_flush(rdi H)
global h264_flush
h264_flush:
    push rbx
    mov rbx, rdi
    call finish_picture
.b:
    mov rdi, rbx
    call bump
    test eax, eax
    jnz .b
    pop rbx
    ret

; h264_free(rdi H)
global h264_free
h264_free:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    test rbx, rbx
    jz .r
    lea r12, [rbx + H_PICS]
    mov r13d, MAXPIC
.l:
    mov rdi, r12
    call pic_release_mem
    add r12, PIC_SIZE
    dec r13d
    jnz .l
    mov rdi, [rbx + H_MBI]
    movsxd rsi, dword [rbx + H_MBS]
    shl rsi, 7
    call h_munmap
    mov rdi, [rbx + H_RBSP]
    mov rsi, [rbx + H_RBSP_CAP]
    call h_munmap
    mov rdi, rbx
    mov esi, H_SIZE
    call h_munmap
.r:
    pop r13
    pop r12
    pop rbx
    ret

; h264_avcc(rdi H, rsi p, rdx n) -> eax 0 / -1: AVCDecoderConfigurationRecord (ISO 14496-15)
global h264_avcc
h264_avcc:
    PROLOG 0
    mov rbx, rdi
    mov r12, rsi
    lea r13, [rsi + rdx]            ; fine
    cmp rdx, 7
    jl .err
    cmp byte [r12], 1
    jne .err
    movzx eax, byte [r12 + 4]
    and eax, 3
    inc eax
    cmp eax, 3
    je .err
    mov [rbx + H_NAL_LEN], eax
    movzx r14d, byte [r12 + 5]
    and r14d, 31                    ; SPS
    add r12, 6
    xor ebp, ebp                    ; errore
    call .sets
    jc .err
    cmp r12, r13
    jae .err
    movzx r14d, byte [r12]          ; PPS
    inc r12
    call .sets
    jc .err
    mov eax, ebp
    jmp .ret
.err:
    mov eax, -1
.ret:
    EPILOG 0
; r14d insiemi di parametri (lunghezza a 16 bit + NAL) da r12; CF se fuori dai dati
.sets:
    test r14d, r14d
    jz .so
    lea rax, [r12 + 2]
    cmp rax, r13
    ja .sx
    movzx r15d, byte [r12]
    shl r15d, 8
    movzx eax, byte [r12 + 1]
    or r15d, eax
    add r12, 2
    lea rax, [r12 + r15]
    cmp rax, r13
    ja .sx
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r15
    call decode_nal
    or ebp, eax
    add r12, r15
    dec r14d
    jmp .sets
.so:
    clc
    ret
.sx:
    stc
    ret

%include "h264dsp.asm"
