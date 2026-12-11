; =============================================================================
;  Girino - h264dsp.asm: parti numeriche del decodificatore H.264 (h264.asm)
;
;  Inclusa da h264.asm. Tradotte dal modello C tools/h264/h264c.c con gli stessi nomi e argomenti
;  (convenzione System V), cosi' si provano dentro il modello (tools/h264/ibrido.sh).
;  Interpolazione, combinazione delle predizioni e bordo usano SSE2.
; =============================================================================

%ifdef IBRIDO
global emu_edge, mc_luma_blk, mc_chroma_blk, put_pred, idct4_add, idct8_add, pad_plane
%endif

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

; =============================================================================
;  Predizione intra (8.3). T[-1..], L[-1..]: interi (T[-1] = L[-1] = angolo)
; =============================================================================
%ifdef IBRIDO
global pred_nxn, pred_16, pred_chroma, filter8
%endif

; eax = (base[rcx] + 2 base[rcx+1] + base[rcx+2] + 2) >> 2   (cambia r10... no: usa solo eax, edx)
%macro F3 1
    mov eax, [%1 + rcx * 4]
    mov edx, [%1 + rcx * 4 + 4]
    lea eax, [rax + rdx * 2 + 2]
    add eax, [%1 + rcx * 4 + 8]
    shr eax, 2
%endmacro
%macro F2 1
    mov eax, [%1 + rcx * 4]
    add eax, [%1 + rcx * 4 + 4]
    inc eax
    shr eax, 1
%endmacro
; eax = (T[0] + 2 T[-1] + L[0] + 2) >> 2
%macro CORNER 0
    mov eax, [r12]
    mov edx, [r12 - 4]
    lea eax, [rax + rdx * 2 + 2]
    add eax, [r13]
    shr eax, 2
%endmacro

; pred_nxn(rdi dst, esi stride, edx n, ecx mode, r8 T, r9 L, [availT], [availL])
pred_nxn:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    movsxd rbp, esi
    mov r14d, edx               ; n
    mov r12, r8
    mov r13, r9
    cmp ecx, 2
    je .dc
    mov r15d, ecx               ; modo
    xor r10d, r10d              ; y
.y:
    xor r11d, r11d              ; x
.x:
    mov eax, r15d
    cmp eax, 0
    je .m0
    cmp eax, 1
    je .m1
    cmp eax, 3
    je .m3
    cmp eax, 4
    je .m4
    cmp eax, 5
    je .m5
    cmp eax, 6
    je .m6
    cmp eax, 7
    je .m7
    jmp .m8
.m0:
    mov eax, [r12 + r11 * 4]
    jmp .put
.m1:
    mov eax, [r13 + r10 * 4]
    jmp .put
.m3:                            ; diagonale in basso a sinistra
    lea ecx, [r14 - 1]
    cmp r11d, ecx
    jne .m3n
    cmp r10d, ecx
    jne .m3n
    lea ecx, [r14 * 2 - 2]
    mov eax, [r12 + rcx * 4]
    mov edx, [r12 + rcx * 4 + 4]
    lea eax, [rax + rdx * 2 + 2]
    add eax, edx
    shr eax, 2
    jmp .put
.m3n:
    lea ecx, [r11 + r10]
    F3 r12
    jmp .put
.m4:                            ; diagonale in basso a destra
    mov ecx, r11d
    sub ecx, r10d
    jz .corner
    js .m4l
    sub ecx, 2
    movsxd rcx, ecx
    F3 r12
    jmp .put
.m4l:
    neg ecx
    sub ecx, 2
    movsxd rcx, ecx
    F3 r13
    jmp .put
.corner:
    CORNER
    jmp .put
.m5:                            ; verticale a destra: z = 2x - y
    lea ecx, [r11 * 2]
    sub ecx, r10d
    js .m5n
    mov eax, r10d
    shr eax, 1
    mov edx, r11d
    sub edx, eax                ; k = x - (y >> 1)
    test ecx, 1
    jnz .m5o
    lea ecx, [rdx - 1]
    movsxd rcx, ecx
    F2 r12
    jmp .put
.m5o:
    lea ecx, [rdx - 2]
    movsxd rcx, ecx
    F3 r12
    jmp .put
.m5n:
    cmp ecx, -1
    je .corner
    mov ecx, r10d
    sub ecx, r11d
    sub ecx, r11d
    sub ecx, 3                  ; m - 3, m = y - 2x
    movsxd rcx, ecx
    F3 r13
    jmp .put
.m6:                            ; orizzontale in basso: z = 2y - x
    lea ecx, [r10 * 2]
    sub ecx, r11d
    js .m6n
    mov eax, r11d
    shr eax, 1
    mov edx, r10d
    sub edx, eax                ; k = y - (x >> 1)
    test ecx, 1
    jnz .m6o
    lea ecx, [rdx - 1]
    movsxd rcx, ecx
    F2 r13
    jmp .put
.m6o:
    lea ecx, [rdx - 2]
    movsxd rcx, ecx
    F3 r13
    jmp .put
.m6n:
    cmp ecx, -1
    je .corner
    mov ecx, r11d
    sub ecx, r10d
    sub ecx, r10d
    sub ecx, 3                  ; m - 3, m = x - 2y
    movsxd rcx, ecx
    F3 r12
    jmp .put
.m7:                            ; verticale a sinistra
    mov ecx, r10d
    shr ecx, 1
    add ecx, r11d
    test r10d, 1
    jnz .m7o
    F2 r12
    jmp .put
.m7o:
    F3 r12
    jmp .put
.m8:                            ; orizzontale in alto: z = x + 2y
    lea eax, [r11 + r10 * 2]
    lea edx, [r14 * 2 - 3]
    cmp eax, edx
    jg .m8last
    je .m8eq
    mov ecx, r11d
    shr ecx, 1
    add ecx, r10d               ; k = y + (x >> 1)
    test eax, 1
    jnz .m8o
    F2 r13
    jmp .put
.m8o:
    F3 r13
    jmp .put
.m8eq:
    mov eax, [r13 + r14 * 4 - 8]
    mov edx, [r13 + r14 * 4 - 4]
    lea eax, [rax + rdx * 2 + 2]
    add eax, edx
    shr eax, 2
    jmp .put
.m8last:
    mov eax, [r13 + r14 * 4 - 4]
.put:
    mov rdx, r10
    imul rdx, rbp
    add rdx, rbx
    mov [rdx + r11], al
    inc r11d
    cmp r11d, r14d
    jl .x
    inc r10d
    cmp r10d, r14d
    jl .y
    jmp .end
.dc:
    xor eax, eax                ; somma sopra
    xor edx, edx                ; somma a sinistra
    xor ecx, ecx
.dcs:
    add eax, [r12 + rcx * 4]
    add edx, [r13 + rcx * 4]
    inc ecx
    cmp ecx, r14d
    jl .dcs
    mov ecx, 3                  ; log2(n) + 1 per n = 4, 4 per n = 8
    cmp r14d, 4
    je .dcn
    mov ecx, 4
.dcn:
    mov r8d, [rsp + 56]         ; availT
    mov r9d, [rsp + 64]         ; availL
    test r8d, r8d
    jz .dct0
    test r9d, r9d
    jz .dctop
    add eax, edx
    add eax, r14d
    shr eax, cl
    jmp .dcf
.dctop:
    mov edx, r14d
    shr edx, 1
    add eax, edx
    dec ecx
    shr eax, cl
    jmp .dcf
.dct0:
    test r9d, r9d
    jz .dc128
    mov eax, edx
    mov edx, r14d
    shr edx, 1
    add eax, edx
    dec ecx
    shr eax, cl
    jmp .dcf
.dc128:
    mov eax, 128
.dcf:
    xor r10d, r10d
.dcy:
    mov rdx, r10
    imul rdx, rbp
    add rdx, rbx
    xor r11d, r11d
.dcx:
    mov [rdx + r11], al
    inc r11d
    cmp r11d, r14d
    jl .dcx
    inc r10d
    cmp r10d, r14d
    jl .dcy
.end:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; riempie un quadrato n x n (r8d) di dst (rdi, passo rsi) col byte al
fill_sq:
    push rdi
    mov r9d, r8d
.y:
    xor ecx, ecx
.x:
    mov [rdi + rcx], al
    inc ecx
    cmp ecx, r8d
    jl .x
    add rdi, rsi
    dec r9d
    jnz .y
    pop rdi
    ret

; pred_16(rdi dst, esi stride, edx mode, rcx T, r8 L, r9d availT, [availL]): 0 V, 1 H, 2 DC, 3 piano
pred_16:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    movsxd rbp, esi
    mov r12, rcx
    mov r13, r8
    mov r14d, r9d               ; availT
    mov r15d, [rsp + 56]        ; availL
    cmp edx, 2
    je .dc
    jb .vh
    ; --- piano ---
    xor eax, eax                ; H
    xor r8d, r8d                ; V
    xor ecx, ecx
.ps:
    lea r9d, [rcx + 1]
    mov r10d, ecx
    neg r10
    mov r11d, [r12 + rcx * 4 + 32]
    sub r11d, [r12 + r10 * 4 + 24]
    imul r11d, r9d
    add eax, r11d
    mov r11d, [r13 + rcx * 4 + 32]
    sub r11d, [r13 + r10 * 4 + 24]
    imul r11d, r9d
    add r8d, r11d
    inc ecx
    cmp ecx, 8
    jl .ps
    imul eax, 5
    add eax, 32
    sar eax, 6                  ; b
    imul r8d, 5
    add r8d, 32
    sar r8d, 6                  ; c
    mov r9d, [r13 + 60]
    add r9d, [r12 + 60]
    shl r9d, 4                  ; a
    ; v(x, y) = a + b (x - 7) + c (y - 7) + 16
    imul r10d, eax, -7
    imul r11d, r8d, -7
    add r9d, r10d
    add r9d, r11d
    add r9d, 16
    xor ecx, ecx                ; y
.py:
    mov r10d, r9d               ; valore a x = 0
    xor edx, edx
.px:
    mov r11d, r10d
    sar r11d, 5
    test r11d, ~255
    jz .pok
    not r11d
    sar r11d, 31
    and r11d, 255
.pok:
    mov [rbx + rdx], r11b
    add r10d, eax
    inc edx
    cmp edx, 16
    jl .px
    add r9d, r8d
    add rbx, rbp
    inc ecx
    cmp ecx, 16
    jl .py
    jmp .end
.vh:
    xor ecx, ecx                ; y
.vy:
    xor r8d, r8d
.vx:
    test edx, edx
    jnz .vhh
    mov eax, [r12 + r8 * 4]
    jmp .vp
.vhh:
    mov eax, [r13 + rcx * 4]
.vp:
    mov [rbx + r8], al
    inc r8d
    cmp r8d, 16
    jl .vx
    add rbx, rbp
    inc ecx
    cmp ecx, 16
    jl .vy
    jmp .end
.dc:
    xor eax, eax
    xor edx, edx
    xor ecx, ecx
.ds:
    add eax, [r12 + rcx * 4]
    add edx, [r13 + rcx * 4]
    inc ecx
    cmp ecx, 16
    jl .ds
    test r14d, r14d
    jz .dnt
    test r15d, r15d
    jz .dtop
    add eax, edx
    add eax, 16
    shr eax, 5
    jmp .dput
.dtop:
    add eax, 8
    shr eax, 4
    jmp .dput
.dnt:
    test r15d, r15d
    jz .d128
    lea eax, [rdx + 8]
    shr eax, 4
    jmp .dput
.d128:
    mov eax, 128
.dput:
    mov rdi, rbx
    mov rsi, rbp
    mov r8d, 16
    call fill_sq
.end:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; pred_chroma(rdi dst, esi stride, edx mode, rcx T, r8 L, r9d availT, [availL]): 0 DC, 1 H, 2 V, 3 piano
pred_chroma:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    movsxd rbp, esi
    mov r12, rcx
    mov r13, r8
    mov r14d, r9d               ; availT
    mov r15d, [rsp + 56]        ; availL
    test edx, edx
    jz .dc
    cmp edx, 3
    je .plane
    xor ecx, ecx
.vy:
    xor r8d, r8d
.vx:
    cmp edx, 2
    jne .vhh
    mov eax, [r12 + r8 * 4]
    jmp .vp
.vhh:
    mov eax, [r13 + rcx * 4]
.vp:
    mov [rbx + r8], al
    inc r8d
    cmp r8d, 8
    jl .vx
    add rbx, rbp
    inc ecx
    cmp ecx, 8
    jl .vy
    jmp .end
.plane:
    xor eax, eax
    xor r8d, r8d
    xor ecx, ecx
.ps:
    lea r9d, [rcx + 1]
    mov r10d, ecx
    neg r10
    mov r11d, [r12 + rcx * 4 + 16]
    sub r11d, [r12 + r10 * 4 + 8]
    imul r11d, r9d
    add eax, r11d
    mov r11d, [r13 + rcx * 4 + 16]
    sub r11d, [r13 + r10 * 4 + 8]
    imul r11d, r9d
    add r8d, r11d
    inc ecx
    cmp ecx, 4
    jl .ps
    imul eax, 34
    add eax, 32
    sar eax, 6                  ; b
    imul r8d, 34
    add r8d, 32
    sar r8d, 6                  ; c
    mov r9d, [r13 + 28]
    add r9d, [r12 + 28]
    shl r9d, 4
    imul r10d, eax, -3
    imul r11d, r8d, -3
    add r9d, r10d
    add r9d, r11d
    add r9d, 16
    xor ecx, ecx
.py:
    mov r10d, r9d
    xor edx, edx
.px:
    mov r11d, r10d
    sar r11d, 5
    test r11d, ~255
    jz .pok
    not r11d
    sar r11d, 31
    and r11d, 255
.pok:
    mov [rbx + rdx], r11b
    add r10d, eax
    inc edx
    cmp edx, 8
    jl .px
    add r9d, r8d
    add rbx, rbp
    inc ecx
    cmp ecx, 8
    jl .py
    jmp .end
.dc:                            ; quattro blocchi 4x4
    xor ecx, ecx                ; blocco
.db:
    mov r9d, ecx
    and r9d, 1                  ; bx
    mov r10d, ecx
    shr r10d, 1                 ; by
    ; st = somma T[bx*4..+3], sl = somma L[by*4..+3]
    xor eax, eax
    xor edx, edx
    xor r11d, r11d
.dsum:
    lea r8d, [r9 * 4 + r11]
    add eax, [r12 + r8 * 4]
    lea r8d, [r10 * 4 + r11]
    add edx, [r13 + r8 * 4]
    inc r11d
    cmp r11d, 4
    jl .dsum
    ; regola: (0,0) e (1,1): entrambi; (1,0): sopra prima; (0,1): sinistra prima
    mov r8d, r9d
    xor r8d, r10d
    jz .both
    test r9d, r9d
    jnz .topfirst
    test r15d, r15d             ; (0,1)
    jnz .left
    test r14d, r14d
    jnz .top
    jmp .c128
.topfirst:
    test r14d, r14d
    jnz .top
    test r15d, r15d
    jnz .left
    jmp .c128
.both:
    test r14d, r14d
    jz .nb
    test r15d, r15d
    jz .top
    add eax, edx
    add eax, 4
    shr eax, 3
    jmp .dput
.nb:
    test r15d, r15d
    jnz .left
.c128:
    mov eax, 128
    jmp .dput
.top:
    add eax, 2
    shr eax, 2
    jmp .dput
.left:
    lea eax, [rdx + 2]
    shr eax, 2
.dput:
    mov rdi, r10
    shl rdi, 2
    imul rdi, rbp
    add rdi, rbx
    lea rdi, [rdi + r9 * 4]
    mov rsi, rbp
    mov r8d, 4
    push rcx
    call fill_sq
    pop rcx
    inc ecx
    cmp ecx, 4
    jl .db
.end:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; filter8(rdi T, rsi L, edx aT, ecx aL, r8d aD, r9d aC): filtro dei riferimenti dell'intra 8x8
;  (T[-1] = L[-1] = angolo; T ha 16 campioni, L 8)
filter8:
    sub rsp, 104                ; t[1..16] a rsp, l[0..8] a rsp + 64
    test r8d, r8d
    jz .t
    mov eax, [rdi - 4]          ; angolo
    test edx, edx
    jz .d1
    test ecx, ecx
    jz .d2
    mov r10d, [rdi]
    lea r10d, [r10 + rax * 2 + 2]
    add r10d, [rsi]
    shr r10d, 2
    jmp .ds
.d2:
    lea r10d, [rax * 2 + rax + 2]
    add r10d, [rdi]
    shr r10d, 2
    jmp .ds
.d1:
    test ecx, ecx
    jz .d3
    lea r10d, [rax * 2 + rax + 2]
    add r10d, [rsi]
    shr r10d, 2
    jmp .ds
.d3:
    mov r10d, eax
.ds:
    mov [rsp + 64], r10d
.t:
    test edx, edx
    jz .l
    mov eax, [rdi]
    test r8d, r8d
    jz .t0n
    mov r10d, [rdi - 4]
    lea r10d, [r10 + rax * 2 + 2]
    jmp .t0s
.t0n:
    lea r10d, [rax * 2 + rax + 2]
.t0s:
    add r10d, [rdi + 4]
    shr r10d, 2
    mov [rsp], r10d
    mov r11d, 1
.tl:
    mov eax, [rdi + r11 * 4 - 4]
    mov r10d, [rdi + r11 * 4]
    lea eax, [rax + r10 * 2 + 2]
    add eax, [rdi + r11 * 4 + 4]
    shr eax, 2
    mov [rsp + r11 * 4], eax
    inc r11d
    cmp r11d, 15
    jl .tl
    mov eax, [rdi + 56]
    mov r10d, [rdi + 60]
    lea r10d, [r10 * 2 + r10 + 2]
    add eax, r10d
    shr eax, 2
    mov [rsp + 60], eax
.l:
    test ecx, ecx
    jz .w
    mov eax, [rsi]
    test r8d, r8d
    jz .l0n
    mov r10d, [rsi - 4]
    lea r10d, [r10 + rax * 2 + 2]
    jmp .l0s
.l0n:
    lea r10d, [rax * 2 + rax + 2]
.l0s:
    add r10d, [rsi + 4]
    shr r10d, 2
    mov [rsp + 68], r10d
    mov r11d, 1
.ll:
    mov eax, [rsi + r11 * 4 - 4]
    mov r10d, [rsi + r11 * 4]
    lea eax, [rax + r10 * 2 + 2]
    add eax, [rsi + r11 * 4 + 4]
    shr eax, 2
    mov [rsp + r11 * 4 + 68], eax
    inc r11d
    cmp r11d, 7
    jl .ll
    mov eax, [rsi + 24]
    mov r10d, [rsi + 28]
    lea r10d, [r10 * 2 + r10 + 2]
    add eax, r10d
    shr eax, 2
    mov [rsp + 96], eax
.w:
    test edx, edx
    jz .wl
    movdqu xmm0, [rsp]
    movdqu xmm1, [rsp + 16]
    movdqu xmm2, [rsp + 32]
    movdqu xmm3, [rsp + 48]
    movdqu [rdi], xmm0
    movdqu [rdi + 16], xmm1
    movdqu [rdi + 32], xmm2
    movdqu [rdi + 48], xmm3
.wl:
    test ecx, ecx
    jz .wd
    movdqu xmm0, [rsp + 68]
    movdqu xmm1, [rsp + 84]
    movdqu [rsi], xmm0
    movdqu [rsi + 16], xmm1
.wd:
    test r8d, r8d
    jz .e
    mov eax, [rsp + 64]
    mov [rdi - 4], eax
    mov [rsi - 4], eax
.e:
    add rsp, 104
    ret

; =============================================================================
;  Filtro di deblocking (8.7)
; =============================================================================
%ifdef IBRIDO
global mv_bs, filter_line, deblock_mb
%endif
MB_INTRA equ 15

; eax = 1 se i vettori in [r10] e [r11] differiscono di 4 o piu' (quarti di campione)
mvdiff:
    push rcx
    movsx eax, word [r10]
    movsx ecx, word [r11]
    sub eax, ecx
    add eax, 3
    cmp eax, 6
    ja .one
    movsx eax, word [r10 + 2]
    movsx ecx, word [r11 + 2]
    sub eax, ecx
    add eax, 3
    cmp eax, 6
    ja .one
    xor eax, eax
    pop rcx
    ret
.one:
    mov eax, 1
    pop rcx
    ret

; mv_bs(rdi H, esi mp, edx bp, ecx mq, r8d bq) -> eax 0/1
mv_bs:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rdi, [rdi + H_CUR]
    ; indici 8x8
    mov eax, edx
    shr eax, 3
    add eax, eax
    mov r9d, edx
    and r9d, 3
    shr r9d, 1
    add eax, r9d
    lea eax, [rax + rsi * 4]    ; mp*4 + b8p
    mov r9d, r8d
    shr r9d, 3
    add r9d, r9d
    mov r10d, r8d
    and r10d, 3
    shr r10d, 1
    add r9d, r10d
    lea r9d, [r9 + rcx * 4]     ; mq*4 + b8q
    mov r10, [rdi + PIC_REFID]
    mov r11, [rdi + PIC_REFID + 8]
    mov ebx, [r10 + rax * 4]    ; rp0
    mov ebp, [r11 + rax * 4]    ; rp1
    mov r12d, [r10 + r9 * 4]    ; rq0
    mov r13d, [r11 + r9 * 4]    ; rq1
    ; puntatori ai vettori: p0 r14, p1 r15, q0 rsi, q1 rcx
    shl esi, 4
    add esi, edx
    shl ecx, 4
    add ecx, r8d
    mov r10, [rdi + PIC_MV]
    mov r11, [rdi + PIC_MV + 8]
    lea r14, [r10 + rsi * 4]
    lea r15, [r11 + rsi * 4]
    lea rsi, [r10 + rcx * 4]
    lea rcx, [r11 + rcx * 4]
    ; np, nq
    mov eax, ebx
    not eax
    shr eax, 31
    mov edx, ebp
    not edx
    shr edx, 31
    add eax, edx                ; np
    mov edx, r12d
    not edx
    shr edx, 31
    mov r8d, r13d
    not r8d
    shr r8d, 31
    add edx, r8d                ; nq
    cmp eax, edx
    jne .one
    test eax, eax
    jz .zero
    cmp eax, 1
    jne .two
    ; una lista per parte
    mov r10, r14
    mov eax, ebx
    test ebx, ebx
    jns .p1
    mov r10, r15
    mov eax, ebp
.p1:
    mov r11, rsi
    mov edx, r12d
    test r12d, r12d
    jns .q1
    mov r11, rcx
    mov edx, r13d
.q1:
    cmp eax, edx
    jne .one
    call mvdiff
    jmp .end
.two:
    cmp ebx, r12d
    jne .x
    cmp ebp, r13d
    je .same
.x:
    cmp ebx, r13d
    jne .one
    cmp ebp, r12d
    jne .one
.same:
    cmp ebx, ebp
    je .eq
    cmp ebx, r12d
    jne .cross
    mov r10, r14
    mov r11, rsi
    call mvdiff
    test eax, eax
    jnz .end
    mov r10, r15
    mov r11, rcx
    call mvdiff
    jmp .end
.cross:
    mov r10, r14
    mov r11, rcx
    call mvdiff
    test eax, eax
    jnz .end
    mov r10, r15
    mov r11, rsi
    call mvdiff
    jmp .end
.eq:                            ; stessi riferimenti nelle due liste
    mov r10, r14
    mov r11, rsi
    call mvdiff
    test eax, eax
    jnz .eq2
    mov r10, r15
    mov r11, rcx
    call mvdiff
    test eax, eax
    jz .end
.eq2:
    mov r10, r14
    mov r11, rcx
    call mvdiff
    test eax, eax
    jnz .end
    mov r10, r15
    mov r11, rsi
    call mvdiff
    jmp .end
.zero:
    xor eax, eax
    jmp .end
.one:
    mov eax, 1
.end:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; limita %1 a 0..255
%macro CLIPB 1
    test %1, ~255
    jz %%ok
    not %1
    sar %1, 31
    and %1, 255
%%ok:
%endmacro
; %1 = |%1|
%macro ABS 2
    mov %2, %1
    neg %2
    cmovns %1, %2
%endmacro

; filter_line(rdi p, rsi step, edx bs, ecx alpha, r8d beta, r9d ia, [chroma])
filter_line:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    movsxd rsi, esi
    mov r10, rdi
    sub r10, rsi
    movzx eax, byte [r10]       ; p0
    sub r10, rsi
    movzx ebx, byte [r10]       ; p1
    movzx r12d, byte [rdi]      ; q0
    movzx r13d, byte [rdi + rsi] ; q1
    mov r14d, eax
    sub r14d, r12d
    ABS r14d, r15d
    cmp r14d, ecx
    jge .end
    mov r14d, ebx
    sub r14d, eax
    ABS r14d, r15d
    cmp r14d, r8d
    jge .end
    mov r14d, r13d
    sub r14d, r12d
    ABS r14d, r15d
    cmp r14d, r8d
    jge .end
    mov r15d, [rsp + 56]        ; chroma
    cmp edx, 4
    jge .strong
    ; --- bs < 4 ---
    lea r10d, [r9 * 2 + r9]
    lea r10d, [r10 + rdx - 1]
    lea r11, [ht_tc0]
    movzx r10d, byte [r11 + r10] ; tc0
    push rcx
    mov ecx, r10d
    inc ecx                     ; tc croma
    xor ebp, ebp                ; bit 0 ap<beta, bit 1 aq<beta
    test r15d, r15d
    jnz .tcok
    mov ecx, r10d
    mov r11, rdi
    sub r11, rsi
    sub r11, rsi
    sub r11, rsi
    movzx r11d, byte [r11]      ; p2
    sub r11d, eax
    ABS r11d, r14d
    cmp r11d, r8d
    jge .na
    inc ecx
    or ebp, 1
.na:
    movzx r11d, byte [rdi + rsi * 2] ; q2
    sub r11d, r12d
    ABS r11d, r14d
    cmp r11d, r8d
    jge .tcok
    inc ecx
    or ebp, 2
.tcok:
    ; d = clip3(-tc, tc, (((q0 - p0) << 2) + (p1 - q1) + 4) >> 3)
    mov r11d, r12d
    sub r11d, eax
    shl r11d, 2
    add r11d, ebx
    sub r11d, r13d
    add r11d, 4
    sar r11d, 3
    cmp r11d, ecx
    cmovg r11d, ecx
    neg ecx
    cmp r11d, ecx
    cmovl r11d, ecx
    pop rcx
    lea r14d, [rax + r11]
    CLIPB r14d
    mov r15, rdi
    sub r15, rsi
    mov [r15], r14b
    mov r14d, r12d
    sub r14d, r11d
    CLIPB r14d
    mov [rdi], r14b
    ; p1, q1 (solo luma)
    lea r11d, [rax + r12 + 1]
    shr r11d, 1                 ; (p0 + q0 + 1) >> 1
    test ebp, 1
    jz .nq1
    sub r15, rsi
    sub r15, rsi
    movzx r14d, byte [r15]      ; p2
    add r14d, r11d
    sub r14d, ebx
    sub r14d, ebx
    sar r14d, 1
    cmp r14d, r10d
    cmovg r14d, r10d
    mov ecx, r10d
    neg ecx
    cmp r14d, ecx
    cmovl r14d, ecx
    add r14d, ebx
    add r15, rsi
    mov [r15], r14b
.nq1:
    test ebp, 2
    jz .end
    movzx r14d, byte [rdi + rsi * 2] ; q2
    add r14d, r11d
    sub r14d, r13d
    sub r14d, r13d
    sar r14d, 1
    cmp r14d, r10d
    cmovg r14d, r10d
    neg r10d
    cmp r14d, r10d
    cmovl r14d, r10d
    add r14d, r13d
    mov [rdi + rsi], r14b
    jmp .end
.strong:
    mov r10, rdi
    sub r10, rsi                ; &p0
    test r15d, r15d
    jz .sl
    lea r14d, [rbx * 2 + rax + 2]
    add r14d, r13d
    shr r14d, 2
    mov [r10], r14b
    lea r14d, [r13 * 2 + r12 + 2]
    add r14d, ebx
    shr r14d, 2
    mov [rdi], r14b
    jmp .end
.sl:
    ; strong = |p0 - q0| < (alpha >> 2) + 2
    mov r9d, eax
    sub r9d, r12d
    ABS r9d, r14d
    shr ecx, 2
    add ecx, 2
    xor ebp, ebp
    cmp r9d, ecx
    setl bpl                    ; ebp = strong
    mov r11, r10
    sub r11, rsi
    sub r11, rsi                ; &p2
    movzx r9d, byte [r11]       ; p2
    movzx edx, byte [rdi + rsi * 2] ; q2
    ; lato p
    mov r14d, r9d
    sub r14d, eax
    ABS r14d, r15d
    cmp r14d, r8d
    jge .pw
    test ebp, ebp
    jz .pw
    ; p0' = (p2 + 2p1 + 2p0 + 2q0 + q1 + 4) >> 3
    lea r14d, [rbx + rax]
    add r14d, r12d
    add r14d, r14d
    add r14d, r9d
    add r14d, r13d
    add r14d, 4
    shr r14d, 3
    push r14
    ; p1' = (p2 + p1 + p0 + q0 + 2) >> 2
    lea r14d, [r9 + rbx + 2]
    add r14d, eax
    add r14d, r12d
    shr r14d, 2
    push r14
    ; p2' = (2p3 + 3p2 + p1 + p0 + q0 + 4) >> 3
    mov r15, r11
    sub r15, rsi
    movzx r15d, byte [r15]      ; p3
    lea r14d, [r9 * 2 + r9 + 4]
    lea r14d, [r14 + r15 * 2]
    add r14d, ebx
    add r14d, eax
    add r14d, r12d
    shr r14d, 3
    mov [r11], r14b
    pop r14
    mov r15, r10
    sub r15, rsi
    mov [r15], r14b
    pop r14
    mov [r10], r14b
    jmp .q
.pw:
    lea r14d, [rbx * 2 + rax + 2]
    add r14d, r13d
    shr r14d, 2
    mov [r10], r14b
.q:
    mov r14d, edx
    sub r14d, r12d
    ABS r14d, r15d
    cmp r14d, r8d
    jge .qw
    test ebp, ebp
    jz .qw
    ; q0' = (p1 + 2p0 + 2q0 + 2q1 + q2 + 4) >> 3
    lea r14d, [rax + r12]
    add r14d, r13d
    add r14d, r14d
    add r14d, ebx
    add r14d, edx
    add r14d, 4
    shr r14d, 3
    mov r9d, r14d
    ; q1' = (p0 + q0 + q1 + q2 + 2) >> 2
    lea r14d, [rax + r12 + 2]
    add r14d, r13d
    add r14d, edx
    shr r14d, 2
    mov [rdi + rsi], r14b
    ; q2' = (2q3 + 3q2 + q1 + q0 + p0 + 4) >> 3
    lea r15, [rdi + rsi * 2]
    movzx r11d, byte [r15 + rsi] ; q3
    lea r14d, [rdx * 2 + rdx + 4]
    lea r14d, [r14 + r11 * 2]
    add r14d, r13d
    add r14d, r12d
    add r14d, eax
    shr r14d, 3
    mov [r15], r14b
    mov [rdi], r9b
    jmp .end
.qw:
    lea r14d, [r13 * 2 + r12 + 2]
    add r14d, ebx
    shr r14d, 2
    mov [rdi], r14b
.end:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; deblock_mb(rdi H, esi mb)
;  pila: [rsp] bs[4][4] (byte), +16 dir, +20 mbn, +24 avail, +28 e, +32 st, +36 cs, +40 i, +48 C
DB_BS equ 0
DB_DIR equ 16
DB_MBN equ 20
DB_AV equ 24
DB_E equ 28
DB_ST equ 32
DB_CS equ 36
DB_I equ 40
DB_C equ 48
DB_PL equ 56
DB_SZ equ 72
deblock_mb:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, DB_SZ
    mov rbx, rdi
    mov r13d, esi
    movsxd rax, esi
    shl rax, 7                  ; MBI_SIZE = 128
    mov r12, [rbx + H_MBI]
    add r12, rax
    cmp byte [r12 + MBI_DBIDC], 1
    je .ret
    cmp dword [r12 + MBI_SLICE], 0
    jl .ret
    mov rbp, [rbx + H_CUR]
    mov eax, r13d
    xor edx, edx
    div dword [rbx + H_MB_W]    ; eax = my, edx = mx
    mov r8d, [rbp + PIC_STRIDE]
    mov [rsp + DB_ST], r8d
    mov r9d, [rbp + PIC_CSTRIDE]
    mov [rsp + DB_CS], r9d
    mov r10d, eax
    shl r10d, 4
    imul r10d, r8d
    lea r11d, [rdx * 8]
    lea r10d, [r10 + r11 * 2]
    mov r14, [rbp + PIC_Y]
    add r14, r10                ; Y
    mov r10d, eax
    shl r10d, 3
    imul r10d, r9d
    add r10d, r11d
    mov r15, [rbp + PIC_U]
    add r15, r10                ; U
    mov rbp, [rbp + PIC_V]
    add rbp, r10                ; V
    mov [rsp + DB_I], eax       ; my (temporaneo)
    mov [rsp + DB_E], edx       ; mx (temporaneo)
    mov dword [rsp + DB_DIR], 0
.dir:
    ; mbn, avail
    mov eax, r13d
    cmp dword [rsp + DB_DIR], 0
    jne .dv
    dec eax
    mov ecx, [rsp + DB_E]
    jmp .da
.dv:
    sub eax, [rbx + H_MB_W]
    mov ecx, [rsp + DB_I]
.da:
    mov [rsp + DB_MBN], eax
    xor edx, edx
    test ecx, ecx
    jz .avs
    mov edx, 1
    cmp byte [r12 + MBI_DBIDC], 2
    jne .avs
    movsxd rax, eax
    shl rax, 7
    add rax, [rbx + H_MBI]
    mov ecx, [rax + MBI_SLICE]
    cmp ecx, [r12 + MBI_SLICE]
    je .avs
    xor edx, edx
.avs:
    mov [rsp + DB_AV], edx
    ; --- forze dei bordi ---
    xor r8d, r8d                ; e
.be:
    xor r9d, r9d                ; k
.bk:
    ; bq = dir ? e*4 + k : k*4 + e
    cmp dword [rsp + DB_DIR], 0
    jne .bq1
    lea r10d, [r9 * 4 + r8]
    jmp .bq2
.bq1:
    lea r10d, [r8 * 4 + r9]
.bq2:
    mov esi, r13d               ; mp
    test r8d, r8d
    jnz .inner
    xor eax, eax
    cmp dword [rsp + DB_AV], 0
    je .bset
    mov esi, [rsp + DB_MBN]
    cmp dword [rsp + DB_DIR], 0
    jne .bp1
    lea r11d, [r9 * 4 + 3]
    jmp .bpk
.bp1:
    lea r11d, [r9 + 12]
    jmp .bpk
.inner:
    mov r11d, r10d
    sub r11d, 1
    cmp dword [rsp + DB_DIR], 0
    je .bpk
    sub r11d, 3
.bpk:
    ; r11d = bp, r10d = bq, esi = mp
    movsxd rax, esi
    shl rax, 7
    add rax, [rbx + H_MBI]      ; pm
    test dword [r12 + MBI_TYPE], MB_INTRA
    jnz .bintra
    test dword [rax + MBI_TYPE], MB_INTRA
    jnz .bintra
    movzx ecx, word [r12 + MBI_NZMASK]
    bt ecx, r10d
    jc .b2
    movzx ecx, word [rax + MBI_NZMASK]
    bt ecx, r11d
    jc .b2
    push r8
    push r9
    mov rdi, rbx
    mov edx, r11d
    mov ecx, r13d
    mov r8d, r10d
    call mv_bs
    pop r9
    pop r8
    jmp .bset
.b2:
    mov eax, 2
    jmp .bset
.bintra:
    mov eax, 3
    test r8d, r8d
    jnz .bset
    mov eax, 4
.bset:
    lea ecx, [r8 * 4 + r9]
    mov [rsp + DB_BS + rcx], al
    inc r9d
    cmp r9d, 4
    jl .bk
    inc r8d
    cmp r8d, 4
    jl .be
    ; --- luma ---
    xor r8d, r8d
.le:
    mov [rsp + DB_E], r8d
    test r8d, r8d
    jnz .l1
    cmp dword [rsp + DB_AV], 0
    je .lnext
.l1:
    test r8d, 1
    jz .l2
    cmp byte [r12 + MBI_T8X8], 0
    jne .lnext
.l2:
    cmp dword [rsp + DB_BS + r8 * 4], 0
    je .lnext
    call .pm                    ; rax = pm
    movzx ecx, byte [rax + MBI_QP]
    movzx edx, byte [r12 + MBI_QP]
    lea ecx, [rcx + rdx + 1]
    shr ecx, 1
    call .ab                    ; ecx alpha, r8d beta, r9d ia
    mov dword [rsp + DB_I], 0
.li:
    mov eax, [rsp + DB_I]
    mov r10d, [rsp + DB_E]
    shr eax, 2
    lea eax, [r10 * 4 + rax]
    movzx edx, byte [rsp + DB_BS + rax]
    test edx, edx
    jz .lin
    ; p = dir ? Y + e*4*st + i : Y + i*st + e*4
    mov eax, [rsp + DB_I]
    movsxd rsi, dword [rsp + DB_ST]
    cmp dword [rsp + DB_DIR], 0
    jne .lv
    imul rax, rsi
    lea rdi, [r14 + rax]
    lea rdi, [rdi + r10 * 4]
    mov esi, 1
    jmp .lf
.lv:
    lea rdi, [r14 + rax]
    lea eax, [r10 * 4]
    imul rax, rsi
    add rdi, rax
.lf:
    push rcx
    push r8
    push r9
    push 0
    call filter_line
    add rsp, 8
    pop r9
    pop r8
    pop rcx
.lin:
    inc dword [rsp + DB_I]
    cmp dword [rsp + DB_I], 16
    jl .li
.lnext:
    mov r8d, [rsp + DB_E]
    inc r8d
    cmp r8d, 4
    jl .le
    ; --- croma ---
    xor r8d, r8d
.ce:
    mov [rsp + DB_E], r8d
    test r8d, r8d
    jnz .c1
    cmp dword [rsp + DB_AV], 0
    je .cnext
.c1:
    cmp dword [rsp + DB_BS + r8 * 4], 0
    je .cnext
    mov dword [rsp + DB_PL], 0
.cpl:
    call .pm
    mov edx, [rsp + DB_PL]
    movzx ecx, byte [rax + MBI_QPC + rdx]
    movzx eax, byte [r12 + MBI_QPC + rdx]
    lea ecx, [rcx + rax + 1]
    shr ecx, 1
    call .ab
    mov rax, r15
    cmp dword [rsp + DB_PL], 0
    je .cu
    mov rax, rbp
.cu:
    mov [rsp + DB_C], rax
    mov dword [rsp + DB_I], 0
.ci:
    mov eax, [rsp + DB_I]
    mov r10d, [rsp + DB_E]
    shr eax, 1
    lea eax, [r10 * 4 + rax]
    movzx edx, byte [rsp + DB_BS + rax]
    test edx, edx
    jz .cin
    shr r10d, 1                 ; e / 2
    mov eax, [rsp + DB_I]
    movsxd rsi, dword [rsp + DB_CS]
    mov rdi, [rsp + DB_C]
    cmp dword [rsp + DB_DIR], 0
    jne .cv
    imul rax, rsi
    add rdi, rax
    lea rdi, [rdi + r10 * 4]
    mov esi, 1
    jmp .cf
.cv:
    add rdi, rax
    lea eax, [r10 * 4]
    imul rax, rsi
    add rdi, rax
.cf:
    push rcx
    push r8
    push r9
    push 1
    call filter_line
    add rsp, 8
    pop r9
    pop r8
    pop rcx
.cin:
    inc dword [rsp + DB_I]
    cmp dword [rsp + DB_I], 8
    jl .ci
    inc dword [rsp + DB_PL]
    cmp dword [rsp + DB_PL], 2
    jl .cpl
.cnext:
    mov r8d, [rsp + DB_E]
    add r8d, 2
    cmp r8d, 4
    jl .ce
    ; ripristina mx, my per il secondo giro
    mov eax, r13d
    xor edx, edx
    div dword [rbx + H_MB_W]
    mov [rsp + DB_I], eax
    mov [rsp + DB_E], edx
    inc dword [rsp + DB_DIR]
    cmp dword [rsp + DB_DIR], 2
    jl .dir
.ret:
    add rsp, DB_SZ
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
; rax = MBI del lato p (mbn per e = 0, altrimenti m); la pila e' spostata di 8
.pm:
    mov rax, r12
    cmp dword [rsp + 8 + DB_E], 0
    jne .pmr
    movsxd rax, dword [rsp + 8 + DB_MBN]
    shl rax, 7
    add rax, [rbx + H_MBI]
.pmr:
    ret
; ecx = qp medio -> ecx alpha, r8d beta, r9d ia
.ab:
    movsx eax, byte [r12 + MBI_ALPHA]
    lea r9d, [rcx + rax]
    movsx eax, byte [r12 + MBI_BETA]
    lea r8d, [rcx + rax]
    xor eax, eax
    mov edx, 51
    cmp r9d, 0
    cmovl r9d, eax
    cmp r9d, 51
    cmovg r9d, edx
    cmp r8d, 0
    cmovl r8d, eax
    cmp r8d, 51
    cmovg r8d, edx
    lea rax, [ht_alpha]
    movzx ecx, byte [rax + r9]
    lea rax, [ht_beta]
    movzx r8d, byte [rax + r8]
    ret
