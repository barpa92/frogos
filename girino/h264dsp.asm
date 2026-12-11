; =============================================================================
;  Girino - h264dsp.asm: parti numeriche del decodificatore H.264 (h264.asm)
;
;  Tradotte dal modello C tools/h264/h264c.c con gli stessi nomi e argomenti
;  (convenzione System V), cosi' si provano dentro il modello (tools/h264/ibrido.sh).
;  Interpolazione, combinazione delle predizioni e bordo usano SSE2.
; =============================================================================
bits 64
default rel
%include "h264off.inc"

global emu_edge, mc_luma_blk, mc_chroma_blk, put_pred, idct4_add, idct8_add, pad_plane

section .rodata
align 16
w_20:   times 8 dw 20
w_5:    times 8 dw 5
w_16:   times 8 dw 16
w_32:   times 8 dw 32
d_512:  times 4 dd 512
w_1m5:  times 4 dw 1, -5
w_2020: times 4 dw 20, 20
w_m51:  times 4 dw -5, 1
align 8
mcl_tab: dq mcl0, mcl1, mcl2, mcl3, mcl4, mcl5, mcl6, mcl7
         dq mcl8, mcl9, mcl10, mcl11, mcl12, mcl13, mcl14, mcl15

section .text

; -----------------------------------------------------------------------------
; emu_edge(rdi dst, esi ds, rdx pl, ecx ps, r8d pw, r9d ph, [x, y, w, h])
; copia un blocco limitando le coordinate al piano
emu_edge:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r10d, [rsp + 48]        ; x
    mov r11d, [rsp + 56]        ; y
    mov r12d, [rsp + 64]        ; w
    mov r13d, [rsp + 72]        ; h
    movsxd rsi, esi
    movsxd rcx, ecx
    dec r8d                     ; pw - 1
    dec r9d                     ; ph - 1
    xor r14d, r14d              ; j
.row:
    cmp r14d, r13d
    jge .done
    lea eax, [r11 + r14]
    test eax, eax
    jns .y1
    xor eax, eax
.y1:
    cmp eax, r9d
    jle .y2
    mov eax, r9d
.y2:
    imul rax, rcx
    lea rbx, [rdx + rax]        ; riga del piano
    xor r15d, r15d              ; i
.col:
    cmp r15d, r12d
    jge .ncol
    lea eax, [r10 + r15]
    test eax, eax
    jns .x1
    xor eax, eax
.x1:
    cmp eax, r8d
    jle .x2
    mov eax, r8d
.x2:
    movzx eax, byte [rbx + rax]
    mov [rdi + r15], al
    inc r15d
    jmp .col
.ncol:
    add rdi, rsi
    inc r14d
    jmp .row
.done:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; -----------------------------------------------------------------------------
; pad_plane(rdi pl, esi st, edx w, ecx h, r8d pad): ripete i campioni dei lati
pad_plane:
    push rbx
    push r12
    push r13
    push r14
    push r15
    movsxd rsi, esi
    mov r12d, edx               ; w
    mov r13d, ecx               ; h
    mov r14d, r8d               ; pad
    mov rbx, rdi
    ; lati sinistro e destro
    mov r15, rdi
    mov r9d, r13d
.lr:
    movzx eax, byte [r15]
    mov rdi, r15
    sub rdi, r14
    mov ecx, r14d
    rep stosb
    movzx eax, byte [r15 + r12 - 1]
    lea rdi, [r15 + r12]
    mov ecx, r14d
    rep stosb
    add r15, rsi
    dec r9d
    jnz .lr
    ; sopra e sotto
    lea r8d, [r12 + 2 * r14]    ; larghezza con i bordi
    mov r10, rbx
    sub r10, r14                ; inizio della prima riga
    mov eax, r13d
    dec eax
    imul rax, rsi
    lea r11, [r10 + rax]        ; inizio dell'ultima riga
    mov r9d, 1
.tb:
    cmp r9d, r14d
    jg .done
    mov rax, rsi
    imul rax, r9
    mov rdi, r10
    sub rdi, rax
    mov rcx, r8
    push rsi
    mov rsi, r10
    rep movsb
    pop rsi
    mov rax, rsi
    imul rax, r9
    lea rdi, [r11 + rax]
    mov rcx, r8
    push rsi
    mov rsi, r11
    rep movsb
    pop rsi
    inc r9d
    jmp .tb
.done:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; -----------------------------------------------------------------------------
;  Interpolazione del luma. Aiutanti: rdi dst, rsi ds, rdx src, rcx ss, r8 w, r9 h
;  (64 bit, gia' estesi); cambiano rax, r10, r11, xmm0-7. Lavorano a gruppi di 8
;  colonne (con w = 4 calcolano 8 colonne e ne scrivono 4).
; -----------------------------------------------------------------------------
; scrive i 4/8 byte bassi di xmm0 in [rdi + r10] secondo w (r8)
%macro STORE8 0
    cmp r8d, 4
    jne %%q
    movd [rdi + r10], xmm0
    jmp %%e
%%q:
    movq [rdi + r10], xmm0
%%e:
%endmacro

; xmm%1 = 8 byte di [%2] estesi a parole (xmm7 = 0)
%macro LDW 2
    movq xmm%1, [%2]
    punpcklbw xmm%1, xmm7
%endmacro

; xmm0 = a + f - 5 (b + e) + 20 (c + d), parole; xmm1..xmm6 = a..f (cambia xmm1, xmm2, xmm3)
%macro TAP6W 0
    paddw xmm3, xmm4            ; c + d
    pmullw xmm3, [w_20]
    paddw xmm2, xmm5            ; b + e
    pmullw xmm2, [w_5]
    movdqa xmm0, xmm1
    paddw xmm0, xmm6            ; a + f
    paddw xmm0, xmm3
    psubw xmm0, xmm2
%endmacro

; mezzo campione orizzontale (b)
lh_h:
    pxor xmm7, xmm7
    xor r11d, r11d              ; riga
.r:
    xor r10d, r10d              ; colonna
.c:
    lea rax, [rdx + r10]
    LDW 1, rax - 2
    LDW 2, rax - 1
    LDW 3, rax
    LDW 4, rax + 1
    LDW 5, rax + 2
    LDW 6, rax + 3
    TAP6W
    paddw xmm0, [w_16]
    psraw xmm0, 5
    packuswb xmm0, xmm0
    STORE8
    add r10d, 8
    cmp r10d, r8d
    jl .c
    add rdi, rsi
    add rdx, rcx
    inc r11d
    cmp r11d, r9d
    jl .r
    ret

; mezzo campione verticale (h)
lh_v:
    pxor xmm7, xmm7
    push rbx
    mov rbx, rcx
    add rbx, rcx                ; 2 ss
    xor r11d, r11d
.r:
    xor r10d, r10d
.c:
    lea rax, [rdx + r10]
    sub rax, rbx
    LDW 1, rax
    LDW 2, rax + rcx
    add rax, rbx
    LDW 3, rax
    LDW 4, rax + rcx
    add rax, rbx
    LDW 5, rax
    LDW 6, rax + rcx
    TAP6W
    paddw xmm0, [w_16]
    psraw xmm0, 5
    packuswb xmm0, xmm0
    STORE8
    add r10d, 8
    cmp r10d, r8d
    jl .c
    add rdi, rsi
    add rdx, rcx
    inc r11d
    cmp r11d, r9d
    jl .r
    pop rbx
    ret

; centro (j): prima b1 (non limitato) per le righe -2..h+2 in parole, poi il filtro verticale a 32 bit
lh_hv:
    push rbx
    push r12
    push r13
    sub rsp, 21 * 32 + 8
    pxor xmm7, xmm7
    mov r12, rdx
    sub r12, rcx
    sub r12, rcx                ; src - 2 ss
    lea r13d, [r9 + 5]          ; righe di b1
    mov rbx, rsp
    xor r11d, r11d
.r1:
    xor r10d, r10d
.c1:
    lea rax, [r12 + r10]
    LDW 1, rax - 2
    LDW 2, rax - 1
    LDW 3, rax
    LDW 4, rax + 1
    LDW 5, rax + 2
    LDW 6, rax + 3
    TAP6W
    movdqu [rbx + r10 * 2], xmm0
    add r10d, 8
    cmp r10d, r8d
    jl .c1
    add rbx, 32
    add r12, rcx
    inc r11d
    cmp r11d, r13d
    jl .r1
    ; filtro verticale: righe k..k+5 di b1
    mov rbx, rsp
    xor r11d, r11d
.r2:
    xor r10d, r10d
.c2:
    lea rax, [rbx + r10 * 2]
    movdqu xmm0, [rax]
    movdqu xmm1, [rax + 32]
    movdqu xmm2, [rax + 64]
    movdqu xmm3, [rax + 96]
    movdqu xmm4, [rax + 128]
    movdqu xmm5, [rax + 160]
    movdqa xmm6, xmm0
    punpcklwd xmm0, xmm1        ; (r0, r1) bassi
    punpckhwd xmm6, xmm1        ; alti
    pmaddwd xmm0, [w_1m5]
    pmaddwd xmm6, [w_1m5]
    movdqa xmm1, xmm2
    punpcklwd xmm2, xmm3
    punpckhwd xmm1, xmm3
    pmaddwd xmm2, [w_2020]
    pmaddwd xmm1, [w_2020]
    paddd xmm0, xmm2
    paddd xmm6, xmm1
    movdqa xmm1, xmm4
    punpcklwd xmm4, xmm5
    punpckhwd xmm1, xmm5
    pmaddwd xmm4, [w_m51]
    pmaddwd xmm1, [w_m51]
    paddd xmm0, xmm4
    paddd xmm6, xmm1
    paddd xmm0, [d_512]
    paddd xmm6, [d_512]
    psrad xmm0, 10
    psrad xmm6, 10
    packssdw xmm0, xmm6
    packuswb xmm0, xmm0
    STORE8
    add r10d, 8
    cmp r10d, r8d
    jl .c2
    add rbx, 32
    add rdi, rsi
    inc r11d
    cmp r11d, r9d
    jl .r2
    add rsp, 21 * 32 + 8
    pop r13
    pop r12
    pop rbx
    ret

; copia: rdi dst, rsi ds, rdx src, rcx ss, r8 w, r9 h
lh_copy:
    xor r11d, r11d
.r:
    cmp r8d, 16
    jne .n16
    movdqu xmm0, [rdx]
    movdqu [rdi], xmm0
    jmp .n
.n16:
    cmp r8d, 8
    jne .n8
    mov rax, [rdx]
    mov [rdi], rax
    jmp .n
.n8:
    cmp r8d, 4
    jne .n4
    mov eax, [rdx]
    mov [rdi], eax
    jmp .n
.n4:
    mov ax, [rdx]
    mov [rdi], ax
.n:
    add rdi, rsi
    add rdx, rcx
    inc r11d
    cmp r11d, r9d
    jl .r
    ret

; media: rdi dst, rsi ds, rdx a, rcx as, r12 b, r13 bs, r8 w, r9 h (cambia rax, r11, r12, xmm0, xmm1)
lh_avg:
    xor r11d, r11d
.r:
    cmp r8d, 16
    jne .n16
    movdqu xmm0, [rdx]
    movdqu xmm1, [r12]
    pavgb xmm0, xmm1
    movdqu [rdi], xmm0
    jmp .n
.n16:
    movq xmm0, [rdx]
    movq xmm1, [r12]
    pavgb xmm0, xmm1
    cmp r8d, 8
    jne .n8
    movq [rdi], xmm0
    jmp .n
.n8:
    cmp r8d, 4
    jne .n4
    movd [rdi], xmm0
    jmp .n
.n4:
    movd eax, xmm0
    mov [rdi], ax
.n:
    add rdi, rsi
    add rdx, rcx
    add r12, r13
    inc r11d
    cmp r11d, r9d
    jl .r
    ret

; -----------------------------------------------------------------------------
; mc_luma_blk(rdi dst, esi ds, rdx src, ecx ss, r8d w, r9d h, [xf], [yf])
mc_luma_blk:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 2 * 16 * 16 + 8
    mov eax, [rsp + 2 * 16 * 16 + 8 + 56]   ; xf
    mov r10d, [rsp + 2 * 16 * 16 + 8 + 64]  ; yf
    lea eax, [rax + r10 * 4]
    movsxd rsi, esi
    movsxd rcx, ecx
    mov r8d, r8d
    mov r9d, r9d
    mov rbx, rdi                ; dst
    mov rbp, rsi                ; ds
    mov r14, rdx                ; src
    mov r15, rcx                ; ss
    lea r10, [mcl_tab]
    jmp [r10 + rax * 8]
%define TA rsp
%define TB rsp + 256
; chiama l'aiutante %1 su (%2 dst, %3 ds, %4 src)
%macro HELP 4
    mov rdi, %2
    mov rsi, %3
    mov rdx, %4
    mov rcx, r15
    call %1
%endmacro
; media di (%1 a, %2 as) e (%3 b, %4 bs) in dst
%macro AVG 4
    mov r12, %3
    mov r13, %4
    mov rdi, rbx
    mov rsi, rbp
    mov rdx, %1
    mov rcx, %2
    call lh_avg
%endmacro
mcl0:
    HELP lh_copy, rbx, rbp, r14
    jmp mcl_end
mcl2:
    HELP lh_h, rbx, rbp, r14
    jmp mcl_end
mcl8:
    HELP lh_v, rbx, rbp, r14
    jmp mcl_end
mcl10:
    HELP lh_hv, rbx, rbp, r14
    jmp mcl_end
mcl1:
    lea rax, [TA]
    HELP lh_h, rax, 16, r14
    lea rax, [TA]
    AVG rax, 16, r14, r15
    jmp mcl_end
mcl3:
    lea rax, [TA]
    HELP lh_h, rax, 16, r14
    lea rax, [TA]
    lea rdx, [r14 + 1]
    AVG rax, 16, rdx, r15
    jmp mcl_end
mcl4:
    lea rax, [TA]
    HELP lh_v, rax, 16, r14
    lea rax, [TA]
    AVG rax, 16, r14, r15
    jmp mcl_end
mcl12:
    lea rax, [TA]
    HELP lh_v, rax, 16, r14
    lea rax, [TA]
    lea rdx, [r14 + r15]
    AVG rax, 16, rdx, r15
    jmp mcl_end
; due mezzi campioni: %1 su src + %2, %3 su src + %4
%macro TWO 4
    lea rax, [TA]
    lea rdx, [r14 + %2]
    HELP %1, rax, 16, rdx
    lea rax, [TB]
    lea rdx, [r14 + %4]
    HELP %3, rax, 16, rdx
    lea rax, [TA]
    lea rdx, [TB]
    AVG rax, 16, rdx, 16
    jmp mcl_end
%endmacro
mcl5:
    TWO lh_h, 0, lh_v, 0
mcl7:
    TWO lh_h, 0, lh_v, 1
mcl13:
    TWO lh_v, 0, lh_h, r15
mcl15:
    TWO lh_v, 1, lh_h, r15
mcl6:
    TWO lh_h, 0, lh_hv, 0
mcl14:
    TWO lh_hv, 0, lh_h, r15
mcl9:
    TWO lh_v, 0, lh_hv, 0
mcl11:
    TWO lh_hv, 0, lh_v, 1
mcl_end:
    add rsp, 2 * 16 * 16 + 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; -----------------------------------------------------------------------------
; mc_chroma_blk(rdi dst, esi ds, rdx src, ecx ss, r8d w, r9d h, [xf], [yf])
mc_chroma_blk:
    mov eax, [rsp + 8]          ; xf
    mov r10d, [rsp + 16]        ; yf
    movsxd rsi, esi
    movsxd rcx, ecx
    ; pesi a = (8-xf)(8-yf), b = xf(8-yf), c = (8-xf)yf, d = xf yf
    mov r11d, 8
    sub r11d, eax               ; 8 - xf
    push rbx
    mov ebx, 8
    sub ebx, r10d               ; 8 - yf
    push r12
    mov r12d, r11d
    imul r12d, ebx              ; a
    movd xmm4, r12d
    mov r12d, eax
    imul r12d, ebx              ; b
    movd xmm5, r12d
    mov r12d, r11d
    imul r12d, r10d             ; c
    movd xmm6, r12d
    imul eax, r10d              ; d
    movd xmm3, eax
    pshuflw xmm4, xmm4, 0
    punpcklqdq xmm4, xmm4
    pshuflw xmm5, xmm5, 0
    punpcklqdq xmm5, xmm5
    pshuflw xmm6, xmm6, 0
    punpcklqdq xmm6, xmm6
    pshuflw xmm3, xmm3, 0
    punpcklqdq xmm3, xmm3
    pxor xmm7, xmm7
    xor r11d, r11d
.r:
    LDW 0, rdx
    LDW 1, rdx + 1
    LDW 2, rdx + rcx
    lea rax, [rdx + rcx + 1]
    LDW 8, rax
    pmullw xmm0, xmm4
    pmullw xmm1, xmm5
    pmullw xmm2, xmm6
    pmullw xmm8, xmm3
    paddw xmm0, xmm1
    paddw xmm2, xmm8
    paddw xmm0, xmm2
    paddw xmm0, [w_32]
    psrlw xmm0, 6
    packuswb xmm0, xmm0
    cmp r8d, 8
    jne .n8
    movq [rdi], xmm0
    jmp .n
.n8:
    cmp r8d, 4
    jne .n4
    movd [rdi], xmm0
    jmp .n
.n4:
    movd eax, xmm0
    mov [rdi], ax
.n:
    add rdi, rsi
    add rdx, rcx
    inc r11d
    cmp r11d, r9d
    jl .r
    pop r12
    pop rbx
    ret

; -----------------------------------------------------------------------------
; put_pred(rdi dst, esi ds, rdx p0, rcx p1, r8d w, r9d h, [logwd, w0, w1, o0, o1, wm])
;  p0, p1: blocchi a passo 16 (0 se la lista non si usa)
put_pred:
    push rbx
    movsxd rsi, esi
    mov r10d, [rsp + 16]        ; logwd
    mov eax, [rsp + 56]         ; wm
    test rdx, rdx
    jz .one1
    test rcx, rcx
    jz .one0
    ; --- due liste ---
    test eax, eax
    jnz .wbi
    xor r11d, r11d
.ar:
    movdqu xmm0, [rdx]
    movdqu xmm1, [rcx]
    pavgb xmm0, xmm1
    call .store
    add rdx, 16
    add rcx, 16
    add rdi, rsi
    inc r11d
    cmp r11d, r9d
    jl .ar
    pop rbx
    ret
.wbi:                           ; ((a w0 + b w1 + 2^logwd) >> (logwd + 1)) + ((o0 + o1 + 1) >> 1)
    mov rbx, rcx                ; p1
    mov eax, [rsp + 24]         ; w0
    mov r11d, [rsp + 32]        ; w1
    shl r11d, 16
    movzx eax, ax
    or eax, r11d
    movd xmm4, eax
    pshufd xmm4, xmm4, 0
    mov eax, 1
    mov ecx, r10d
    shl eax, cl
    movd xmm5, eax
    pshufd xmm5, xmm5, 0
    lea eax, [r10 + 1]
    movd xmm6, eax
    mov eax, [rsp + 40]
    add eax, [rsp + 48]
    inc eax
    sar eax, 1
    movd xmm3, eax
    pshuflw xmm3, xmm3, 0
    punpcklqdq xmm3, xmm3
    pxor xmm7, xmm7
    xor r11d, r11d
.wr:
    xor r10d, r10d
.wc:
    movq xmm0, [rdx + r10]
    movq xmm1, [rbx + r10]
    punpcklbw xmm0, xmm7
    punpcklbw xmm1, xmm7
    movdqa xmm2, xmm0
    punpcklwd xmm0, xmm1
    punpckhwd xmm2, xmm1
    pmaddwd xmm0, xmm4
    pmaddwd xmm2, xmm4
    paddd xmm0, xmm5
    paddd xmm2, xmm5
    psrad xmm0, xmm6
    psrad xmm2, xmm6
    packssdw xmm0, xmm2
    paddsw xmm0, xmm3
    packuswb xmm0, xmm0
    call .store8
    add r10d, 8
    cmp r10d, r8d
    jl .wc
    add rdx, 16
    add rbx, 16
    add rdi, rsi
    inc r11d
    cmp r11d, r9d
    jl .wr
    pop rbx
    ret
.one1:
    mov rdx, rcx                ; usa p1
    mov ebx, [rsp + 32]         ; w1
    mov ecx, [rsp + 48]         ; o1
    jmp .one
.one0:
    mov ebx, [rsp + 24]         ; w0
    mov ecx, [rsp + 40]         ; o0
.one:
    test eax, eax
    jnz .w1
    xor r11d, r11d
.cr:
    movdqu xmm0, [rdx]
    call .store
    add rdx, 16
    add rdi, rsi
    inc r11d
    cmp r11d, r9d
    jl .cr
    pop rbx
    ret
.w1:                            ; ((s w + 2^(logwd-1)) >> logwd) + o  (logwd = 0: s w + o)
    movd xmm4, ebx
    pshuflw xmm4, xmm4, 0
    punpcklqdq xmm4, xmm4
    movd xmm3, ecx
    pshuflw xmm3, xmm3, 0
    punpcklqdq xmm3, xmm3
    xor eax, eax
    test r10d, r10d
    jz .nr
    lea ecx, [r10 - 1]
    mov eax, 1
    shl eax, cl
.nr:
    movd xmm5, eax
    pshuflw xmm5, xmm5, 0
    punpcklqdq xmm5, xmm5
    movd xmm6, r10d
    pxor xmm7, xmm7
    xor r11d, r11d
.w1r:
    xor r10d, r10d
.w1c:
    movq xmm0, [rdx + r10]
    punpcklbw xmm0, xmm7
    pmullw xmm0, xmm4
    paddw xmm0, xmm5
    psraw xmm0, xmm6
    paddsw xmm0, xmm3
    packuswb xmm0, xmm0
    call .store8
    add r10d, 8
    cmp r10d, r8d
    jl .w1c
    add rdx, 16
    add rdi, rsi
    inc r11d
    cmp r11d, r9d
    jl .w1r
    pop rbx
    ret
; scrive w (r8) byte di xmm0 in [rdi]
.store:
    cmp r8d, 16
    jne .s8
    movdqu [rdi], xmm0
    ret
.s8:
    cmp r8d, 8
    jne .s4
    movq [rdi], xmm0
    ret
.s4:
    cmp r8d, 4
    jne .s2
    movd [rdi], xmm0
    ret
.s2:
    movd eax, xmm0
    mov [rdi], ax
    ret
; scrive al piu' 8 byte di xmm0 in [rdi + r10] (gruppo di colonne r10 di w)
.store8:
    push r8
    sub r8d, r10d
    cmp r8d, 8
    jl .s8b
    movq [rdi + r10], xmm0
    pop r8
    ret
.s8b:
    cmp r8d, 4
    jne .s2b
    movd [rdi + r10], xmm0
    pop r8
    ret
.s2b:
    movd eax, xmm0
    mov [rdi + r10], ax
    pop r8
    ret

; -----------------------------------------------------------------------------
; idct4_add(rdi dst, esi stride, rdx coef): trasformata 4x4 (8.5.12.2), somma e azzera coef
idct4_add:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 64
    movsxd rsi, esi
    ; righe
    xor ecx, ecx
.rw:
    movsx eax, word [rdx + rcx * 8]         ; s0
    movsx ebx, word [rdx + rcx * 8 + 2]     ; s1
    movsx r8d, word [rdx + rcx * 8 + 4]     ; s2
    movsx r9d, word [rdx + rcx * 8 + 6]     ; s3
    lea r10d, [rax + r8]        ; e0
    sub eax, r8d                ; e1
    mov r11d, ebx
    sar r11d, 1
    sub r11d, r9d               ; e2
    sar r9d, 1
    add r9d, ebx                ; e3
    mov r13, rcx
    shl r13, 4
    add r13, rsp
    lea r12d, [r10 + r9]
    mov [r13], r12d
    lea r12d, [rax + r11]
    mov [r13 + 4], r12d
    sub eax, r11d
    mov [r13 + 8], eax
    sub r10d, r9d
    mov [r13 + 12], r10d
    inc ecx
    cmp ecx, 4
    jl .rw
    ; colonne
    xor ecx, ecx
.cl:
    mov eax, [rsp + rcx * 4]
    mov ebx, [rsp + rcx * 4 + 32]
    lea r10d, [rax + rbx]       ; g0
    sub eax, ebx                ; g1
    mov r11d, [rsp + rcx * 4 + 16]
    mov r9d, [rsp + rcx * 4 + 48]
    mov r12d, r11d
    sar r12d, 1
    sub r12d, r9d               ; g2
    sar r9d, 1
    add r9d, r11d               ; g3
    lea r13, [rdi + rcx]
%macro ADDPIX 1
    add %1, 32
    sar %1, 6
    movzx r14d, byte [r13]
    add %1, r14d
    test %1, ~255
    jz %%ok
    not %1
    sar %1, 31
    and %1, 255
%%ok:
    mov [r13], r8b
    add r13, rsi
%endmacro
    lea r8d, [r10 + r9]
    ADDPIX r8d
    lea r8d, [rax + r12]
    ADDPIX r8d
    mov r8d, eax
    sub r8d, r12d
    ADDPIX r8d
    mov r8d, r10d
    sub r8d, r9d
    ADDPIX r8d
    inc ecx
    cmp ecx, 4
    jl .cl
    pxor xmm0, xmm0
    movdqu [rdx], xmm0
    movdqu [rdx + 16], xmm0
    add rsp, 64
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; idct8_1d: rdi = 8 interi a passo rsi byte (cambia rax, rcx, rdx, r8-r11, xmm)
;  e0..e7 in r8..r15 non bastano: si usa la pila
idct8_1d:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov eax, [rdi]              ; d0
    mov ebx, [rdi + rsi]        ; d1
    mov ecx, [rdi + rsi * 2]    ; d2
    lea r8, [rdi + rsi * 2]
    mov edx, [r8 + rsi]         ; d3
    mov ebp, [r8 + rsi * 2]     ; d4
    lea r8, [r8 + rsi * 2]
    mov r9d, [r8 + rsi]         ; d5
    mov r10d, [r8 + rsi * 2]    ; d6
    lea r8, [r8 + rsi * 2]
    mov r11d, [r8 + rsi]        ; d7
    ; e0 = d0 + d4, e2 = d0 - d4
    lea r12d, [rax + rbp]       ; e0
    sub eax, ebp                ; e2 (in eax)
    ; e4 = (d2 >> 1) - d6, e6 = d2 + (d6 >> 1)
    mov ebp, ecx
    sar ebp, 1
    sub ebp, r10d               ; e4
    sar r10d, 1
    add r10d, ecx               ; e6
    ; f0 = e0 + e6, f6 = e0 - e6, f2 = e2 + e4, f4 = e2 - e4
    lea r13d, [r12 + r10]       ; f0
    sub r12d, r10d              ; f6
    lea r14d, [rax + rbp]       ; f2
    sub eax, ebp                ; f4
    ; e1 = -d3 + d5 - d7 - (d7 >> 1)
    mov ecx, r9d
    sub ecx, edx
    sub ecx, r11d
    mov ebp, r11d
    sar ebp, 1
    sub ecx, ebp                ; e1
    ; e3 = d1 + d7 - d3 - (d3 >> 1)
    lea r15d, [rbx + r11]
    sub r15d, edx
    mov ebp, edx
    sar ebp, 1
    sub r15d, ebp               ; e3
    ; e5 = -d1 + d7 + d5 + (d5 >> 1)
    mov r10d, r11d
    sub r10d, ebx
    add r10d, r9d
    mov ebp, r9d
    sar ebp, 1
    add r10d, ebp               ; e5
    ; e7 = d3 + d5 + d1 + (d1 >> 1)
    add edx, r9d
    add edx, ebx
    sar ebx, 1
    add edx, ebx                ; e7
    ; f1 = e1 + (e7 >> 2), f7 = e7 - (e1 >> 2), f3 = e3 + (e5 >> 2), f5 = (e3 >> 2) - e5
    mov ebx, edx
    sar ebx, 2
    add ebx, ecx                ; f1
    sar ecx, 2
    sub edx, ecx                ; f7
    mov ecx, r10d
    sar ecx, 2
    add ecx, r15d               ; f3
    sar r15d, 2
    sub r15d, r10d              ; f5
    ; uscite
    mov r8, rdi
    lea ebp, [r13 + rdx]
    mov [r8], ebp               ; f0 + f7
    lea ebp, [r14 + r15]
    mov [r8 + rsi], ebp         ; f2 + f5
    lea ebp, [rax + rcx]
    mov [r8 + rsi * 2], ebp     ; f4 + f3
    lea r8, [r8 + rsi * 2]
    lea ebp, [r12 + rbx]
    mov [r8 + rsi], ebp         ; f6 + f1
    sub r12d, ebx
    mov [r8 + rsi * 2], r12d    ; f6 - f1
    lea r8, [r8 + rsi * 2]
    sub eax, ecx
    mov [r8 + rsi], eax         ; f4 - f3
    sub r14d, r15d
    mov [r8 + rsi * 2], r14d    ; f2 - f5
    lea r8, [r8 + rsi * 2]
    sub r13d, edx
    mov [r8 + rsi], r13d        ; f0 - f7
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; idct8_add(rdi dst, esi stride, rdx coef)
idct8_add:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 256 + 8
    mov r12, rdi
    movsxd r13, esi
    mov r14, rdx
    xor ecx, ecx
.cp:
    movsx eax, word [r14 + rcx * 2]
    mov [rsp + rcx * 4], eax
    inc ecx
    cmp ecx, 64
    jl .cp
    xor ebx, ebx
.rows:
    lea rdi, [rsp + rbx * 4]
    mov esi, 4
    call idct8_1d
    add ebx, 8
    cmp ebx, 64
    jl .rows
    xor ebx, ebx
.cols:
    lea rdi, [rsp + rbx * 4]
    mov esi, 32
    call idct8_1d
    inc ebx
    cmp ebx, 8
    jl .cols
    xor ecx, ecx                ; i
.ar:
    xor r8d, r8d                ; j
.ac:
    mov eax, ecx
    shl eax, 3
    add eax, r8d
    mov eax, [rsp + rax * 4]
    add eax, 32
    sar eax, 6
    mov r9, rcx
    imul r9, r13
    add r9, r12
    movzx r10d, byte [r9 + r8]
    add eax, r10d
    test eax, ~255
    jz .ok
    not eax
    sar eax, 31
    and eax, 255
.ok:
    mov [r9 + r8], al
    inc r8d
    cmp r8d, 8
    jl .ac
    inc ecx
    cmp ecx, 8
    jl .ar
    pxor xmm0, xmm0
    xor ecx, ecx
.z:
    movdqu [r14 + rcx], xmm0
    add ecx, 16
    cmp ecx, 128
    jl .z
    add rsp, 256 + 8
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
