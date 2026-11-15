; =============================================================================
;  Girino - vp9.asm: decodificatore video VP9 (profilo 0: 8 bit, 4:2:0)
;
;  Tradotto dal modello C tools/vp9/vp9c.c, a sua volta verificato bit per bit
;  contro ffmpeg e contro tools/vp9/vp9ref.c (la specifica VP9 v0.6 alla lettera).
;  Lo stato sta tutto nella struttura V (scostamenti in vp9off.inc, generati da
;  vp9c.h); le funzioni hanno gli stessi nomi e argomenti del modello C, cosi' si
;  possono provare una alla volta dentro il decodificatore C (tools/vp9/ibrido.sh).
;
;  vp9_decode_chunk(rdi = dati, rsi = byte, rdx = funzione da chiamare per ogni
;      fotogramma da mostrare o 0) -> eax = 0 o errore (< 0). Il fotogramma mostrato
;      e' V.bufs[V.shown]: vedi vp9_frame.
; =============================================================================
bits 64
default rel
%include "vp9off.inc"

%ifdef IBRIDO
extern V
%else
section .bss
alignb 64
global V
V:          resb V_SIZE
%endif

section .rodata
%include "vp9tab.inc"
align 8
vt_idct:    dq vp9_idct4, vp9_idct8, vp9_idct16, vp9_idct32
vt_iadst:   dq vp9_iadst4, vp9_iadst8, vp9_iadst16, vp9_idct32

section .text
global bd_fill, bd_init, bd_read, bd_lit, bd_tree, reconstruct
global vp9_idct4, vp9_idct8, vp9_idct16, vp9_idct32, vp9_iadst4, vp9_iadst8, vp9_iadst16

; --- costanti (come nel modello) ----------------------------------------------
BLOCK_8X8   equ 3
BLOCK_16X16 equ 6
BLOCK_64X64 equ 12
DCT_DCT     equ 0
ADST_DCT    equ 1
DCT_ADST    equ 2
TX_4X4      equ 0
TX_8X8      equ 1
TX_16X16    equ 2
TX_32X32    equ 3
TX_MODE_SELECT equ 4
SWITCHABLE  equ 4
NEARESTMV   equ 10
NEARMV      equ 11
ZEROMV      equ 12
NEWMV       equ 13

; satura eax in 0..255
%macro CLIP255 1
    test %1, ~255
    jz %%ok
    not %1
    sar %1, 31
    and %1, 255
%%ok:
%endmacro

; =============================================================================
;  Decodificatore booleano: finestra di 64 bit allineata in alto (BD_VALUE),
;  BD_COUNT = bit validi oltre gli 8 in uso
; =============================================================================
; bd_fill: rdi = BD (cambia rax, rcx, rdx, r8)
bd_fill:
    mov ecx, 48
    sub ecx, [rdi + BD_COUNT]           ; dove va il prossimo byte
    mov r8, [rdi + BD_BUF]
    mov rdx, [rdi + BD_VALUE]
.l:
    test ecx, ecx
    js .done
    cmp r8, [rdi + BD_END]
    jae .eof
    movzx eax, byte [r8]
    inc r8
    shl rax, cl
    or rdx, rax
    add dword [rdi + BD_COUNT], 8
    sub ecx, 8
    jmp .l
.eof:
    add dword [rdi + BD_COUNT], 0x4000  ; dopo la fine si leggono zeri
.done:
    mov [rdi + BD_BUF], r8
    mov [rdi + BD_VALUE], rdx
    ret

; bd_init: rdi = BD, rsi = dati, rdx = byte
bd_init:
    mov [rdi + BD_BUF], rsi
    add rdx, rsi
    mov [rdi + BD_END], rdx
    mov qword [rdi + BD_VALUE], 0
    mov dword [rdi + BD_COUNT], -8
    mov dword [rdi + BD_RANGE], 255
    jmp bd_fill

; bd_read: rdi = BD, esi = probabilita' -> eax = bit (cambia rcx, rdx, r8)
bd_read:
    mov edx, [rdi + BD_RANGE]
    lea eax, [rdx - 1]
    imul eax, esi
    shr eax, 8
    inc eax                             ; split
    mov rcx, rax
    shl rcx, 56
    mov r8, [rdi + BD_VALUE]
    cmp r8, rcx
    jae .one
    mov edx, eax
    xor eax, eax
    cmp edx, 128
    jb .norm
    mov [rdi + BD_RANGE], edx
    ret
.one:
    sub r8, rcx
    sub edx, eax
    mov eax, 1
    cmp edx, 128
    jae .st
.norm:
    bsr ecx, edx
    neg ecx
    add ecx, 7
    shl edx, cl
    shl r8, cl
    sub [rdi + BD_COUNT], ecx
    js .fill
.st:
    mov [rdi + BD_RANGE], edx
    mov [rdi + BD_VALUE], r8
    ret
.fill:
    mov [rdi + BD_RANGE], edx
    mov [rdi + BD_VALUE], r8
    push rax
    call bd_fill
    pop rax
    ret

; bd_lit: rdi = BD, esi = bit -> eax (dal piu' significativo)
bd_lit:
    push rbx
    push r12
    push r13
    mov r12d, esi
    xor ebx, ebx
.l:
    test r12d, r12d
    jz .d
    mov esi, 128
    call bd_read
    lea ebx, [rbx * 2 + rax]
    dec r12d
    jmp .l
.d:
    mov eax, ebx
    pop r13
    pop r12
    pop rbx
    ret

; bd_tree: rdi = BD, rsi = albero (byte con segno), rdx = probabilita' -> eax = foglia
bd_tree:
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13, rdx
    xor ebx, ebx
.l:
    mov eax, ebx
    shr eax, 1
    movzx esi, byte [r13 + rax]
    call bd_read
    add eax, ebx
    movsx ebx, byte [r12 + rax]
    test ebx, ebx
    jg .l
    neg ebx
    mov eax, ebx
    pop r13
    pop r12
    pop rbx
    ret

; macro per il decodificatore del fotogramma (V.bd)
%macro RB 1                             ; eax = bit con probabilita' %1
    lea rdi, [V + V_BD]
    mov esi, %1
    call bd_read
%endmacro
%macro RL 1                             ; eax = %1 bit letterali
    lea rdi, [V + V_BD]
    mov esi, %1
    call bd_lit
%endmacro
%macro RT 2                             ; eax = albero %1, probabilita' %2 (indirizzi)
    lea rdi, [V + V_BD]
    lea rsi, [%1]
    lea rdx, [%2]
    call bd_tree
%endmacro

; =============================================================================
;  Trasformate inverse
; =============================================================================
%include "vp9tx.inc"

; rbx <- indirizzo della struttura Buf del fotogramma corrente (cambia eax)
%macro CURBUF 0
    mov eax, [V + V_CUR]
    imul eax, BF_SIZE
    lea rbx, [V + V_BUFS + rax]
%endmacro

; reconstruct: edi = piano, esi = x, edx = y, ecx = txSz, r8d = eob
; somma la trasformata inversa dei coefficienti V.coef al fotogramma e li azzera
reconstruct:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 168                        ; t[32], funzioni, scorrimento
    mov r14d, ecx                       ; txSz
    mov ebp, r8d                        ; eob
    CURBUF
    movsxd r13, dword [rbx + BF_STRIDE]
    test edi, edi
    jz .p0
    movsxd r13, dword [rbx + BF_CSTRIDE]
.p0:
    mov r12, [rbx + BF_P + rdi * 8]
    movsxd rax, edx
    imul rax, r13
    add r12, rax
    movsxd rax, esi
    add r12, rax                        ; r12 = destinazione
    mov r15, [V + V_COEF]
    cmp dword [V + V_LOSSLESS], 0
    jne .lossless
    ; scorrimento finale: min(6, n + 2) con n = txSz + 2
    lea ecx, [r14 + 4]
    cmp ecx, 6
    jbe .sh
    mov ecx, 6
.sh:
    mov [rsp + 144], ecx
    cmp ebp, 1
    jne .full
    cmp dword [V + V_TX_TYPE], DCT_DCT
    jne .full
    ; solo DC: un valore uguale per tutto il blocco
    mov eax, [r15]
    imul eax, eax, 11585
    add eax, 8192
    sar eax, 14
    imul eax, eax, 11585
    add eax, 8192
    sar eax, 14
    mov edx, 1
    shl edx, cl
    shr edx, 1
    add eax, edx
    sar eax, cl                         ; eax = valore da sommare
    mov dword [r15], 0
    mov r8d, 4
    mov ecx, r14d
    shl r8d, cl                         ; lato
    mov r9d, r8d                        ; righe
.dcr:
    xor ecx, ecx
.dcc:
    movzx edx, byte [r12 + rcx]
    add edx, eax
    CLIP255 edx
    mov [r12 + rcx], dl
    inc ecx
    cmp ecx, r8d
    jb .dcc
    add r12, r13
    dec r9d
    jnz .dcr
    jmp .ret
.full:
    ; funzioni delle righe e delle colonne
    mov eax, [V + V_TX_TYPE]
    lea rcx, [vt_idct]
    lea rdx, [vt_iadst]
    mov rsi, rcx                        ; righe: DCT se DCT_DCT o ADST_DCT
    cmp eax, DCT_ADST
    jb .r1
    mov rsi, rdx
.r1:
    mov rdi, rcx                        ; colonne: DCT se DCT_DCT o DCT_ADST
    test eax, eax
    jz .c1
    cmp eax, DCT_ADST
    je .c1
    mov rdi, rdx
.c1:
    mov rax, [rsi + r14 * 8]
    mov [rsp + 128], rax                ; funzione delle righe
    mov rax, [rdi + r14 * 8]
    mov [rsp + 136], rax                ; funzione delle colonne
    mov ebp, 4
    mov ecx, r14d
    shl ebp, cl                         ; ebp = n0
    ; righe (salta quelle nulle)
    xor ebx, ebx
.row:
    mov eax, ebx
    imul eax, ebp
    lea rdi, [r15 + rax * 4]
    xor eax, eax
    xor ecx, ecx
.nz:
    or eax, [rdi + rcx * 4]
    inc ecx
    cmp ecx, ebp
    jb .nz
    test eax, eax
    jz .rnext
    call [rsp + 128]
.rnext:
    inc ebx
    cmp ebx, ebp
    jb .row
    ; colonne
    xor ebx, ebx                        ; colonna j
.col:
    xor ecx, ecx
    lea rsi, [r15 + rbx * 4]
.g:
    mov eax, [rsi]
    mov [rsp + rcx * 4], eax
    lea rsi, [rsi + rbp * 4]
    inc ecx
    cmp ecx, ebp
    jb .g
    mov rdi, rsp
    call [rsp + 136]
    mov ecx, [rsp + 144]
    mov r8d, 1
    shl r8d, cl
    shr r8d, 1                          ; arrotondamento
    lea rsi, [r12 + rbx]
    xor r9d, r9d
.a:
    mov eax, [rsp + r9 * 4]
    add eax, r8d
    sar eax, cl
    movzx edx, byte [rsi]
    add edx, eax
    CLIP255 edx
    mov [rsi], dl
    add rsi, r13
    inc r9d
    cmp r9d, ebp
    jb .a
    inc ebx
    cmp ebx, ebp
    jb .col
    ; azzera i coefficienti
    mov rdi, r15
    mov ecx, ebp
    imul ecx, ebp
    shr ecx, 1
    xor eax, eax
    rep stosq
    jmp .ret
.lossless:
    ; Walsh-Hadamard 4x4: righe con scorrimento 2, colonne senza
    xor ebx, ebx
.wr:
    lea rdi, [r15 + rbx * 4]
    mov ecx, 2
    call iwht4
    add ebx, 4
    cmp ebx, 16
    jb .wr
    xor ebx, ebx
.wc:
    mov eax, [r15 + rbx * 4]
    mov [rsp], eax
    mov eax, [r15 + rbx * 4 + 16]
    mov [rsp + 4], eax
    mov eax, [r15 + rbx * 4 + 32]
    mov [rsp + 8], eax
    mov eax, [r15 + rbx * 4 + 48]
    mov [rsp + 12], eax
    mov rdi, rsp
    xor ecx, ecx
    call iwht4
    lea rsi, [r12 + rbx]
    xor r9d, r9d
.wa:
    movzx edx, byte [rsi]
    add edx, [rsp + r9 * 4]
    CLIP255 edx
    mov [rsi], dl
    add rsi, r13
    inc r9d
    cmp r9d, 4
    jb .wa
    inc ebx
    cmp ebx, 4
    jb .wc
    xor eax, eax
    mov rdi, r15
    mov ecx, 8
    rep stosq
.ret:
    add rsp, 168
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; iwht4: rdi = int32 t[4], ecx = scorrimento iniziale (cambia eax, edx, esi, r8d)
iwht4:
    mov eax, [rdi]                      ; a
    sar eax, cl
    mov esi, [rdi + 4]                  ; c
    sar esi, cl
    mov edx, [rdi + 8]                  ; d
    sar edx, cl
    mov r8d, [rdi + 12]                 ; b
    sar r8d, cl
    add eax, esi                        ; a += c
    sub edx, r8d                        ; d -= b
    mov ecx, eax
    sub ecx, edx
    sar ecx, 1                          ; e
    mov r9d, ecx
    sub r9d, r8d                        ; b = e - b
    sub ecx, esi                        ; c = e - c
    sub eax, r9d                        ; a -= b
    add edx, ecx                        ; d += c
    mov [rdi], eax
    mov [rdi + 4], r9d
    mov [rdi + 8], ecx
    mov [rdi + 12], edx
    ret

; =============================================================================
;  Predizione intra (specifica 8.5.1)
; =============================================================================
; predict_intra: edi = piano, esi = x, edx = y, ecx = haveLeft, r8d = haveAbove,
;   r9d = notOnRight, [rsp+8] = txSz, [rsp+16] = modo. Scrive la predizione nel fotogramma.
PI_AR       equ 16                      ; above[80]: ar = rsp + 16 (ar[-1] valido)
PI_LEFT     equ 80
PI_Z        equ 112                     ; 96 byte di appoggio
PI_HL       equ 208
PI_HA       equ 212
PI_NR       equ 216
PI_MAXX     equ 220
PI_MAXY     equ 224
PI_X        equ 228
PI_Y        equ 232
PI_FRAME    equ 264
global predict_intra
predict_intra:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, PI_FRAME
    mov ebp, [rsp + PI_FRAME + 56]      ; txSz
    mov r15d, [rsp + PI_FRAME + 64]     ; modo
    mov [rsp + PI_HL], ecx
    mov [rsp + PI_HA], r8d
    mov [rsp + PI_NR], r9d
    mov [rsp + PI_X], esi
    mov [rsp + PI_Y], edx
    ; maxX, maxY
    mov eax, [V + V_MI_COLS]
    shl eax, 3
    mov r8d, [V + V_MI_ROWS]
    shl r8d, 3
    test edi, edi
    jz .m0
    mov ecx, [V + V_SUBX]
    shr eax, cl
    mov ecx, [V + V_SUBY]
    shr r8d, cl
.m0:
    dec eax
    mov [rsp + PI_MAXX], eax
    dec r8d
    mov [rsp + PI_MAXY], r8d
    mov r10d, edi
    CURBUF
    movsxd r13, dword [rbx + BF_STRIDE]
    test r10d, r10d
    jz .s0
    movsxd r13, dword [rbx + BF_CSTRIDE]
.s0:
    mov r12, [rbx + BF_P + r10 * 8]
    movsxd rax, dword [rsp + PI_Y]
    imul rax, r13
    add r12, rax
    movsxd rax, dword [rsp + PI_X]
    add r12, rax                        ; r12 = dst
    mov r14d, 4
    mov ecx, ebp
    shl r14d, cl                        ; r14 = size
    ; --- riga sopra ---
    cld
    lea rdi, [rsp + PI_AR]
    cmp dword [rsp + PI_HA], 0
    je .noabove
    mov rsi, r12
    sub rsi, r13                        ; s = dst - stride
    mov ebx, r14d                       ; n = size
    cmp dword [rsp + PI_NR], 0
    je .n1
    test ebp, ebp
    jnz .n1
    add ebx, ebx                        ; n = 2 * size
.n1:
    mov eax, [rsp + PI_X]
    lea eax, [rax + rbx - 1]
    cmp eax, [rsp + PI_MAXX]
    jg .part
    mov ecx, ebx
    push rsi
    rep movsb
    pop rsi
    jmp .ar2
.part:
    mov ecx, [rsp + PI_MAXX]
    sub ecx, [rsp + PI_X]
    inc ecx                             ; k
    mov edx, ebx
    sub edx, ecx                        ; n - k
    push rsi
    rep movsb
    movzx eax, byte [rdi - 1]
    mov ecx, edx
    rep stosb
    pop rsi
.ar2:
    cmp ebx, r14d
    jne .ar3
    lea rdi, [rsp + PI_AR + r14]
    movzx eax, byte [rdi - 1]
    mov ecx, r14d
    rep stosb
.ar3:
    mov al, 129
    cmp dword [rsp + PI_HL], 0
    je .ar4
    mov al, [rsi - 1]
.ar4:
    mov [rsp + PI_AR - 1], al
    jmp .left
.noabove:
    mov al, 127
    lea ecx, [r14 * 2]
    rep stosb
    mov byte [rsp + PI_AR - 1], 127
.left:
    lea rdi, [rsp + PI_LEFT]
    cmp dword [rsp + PI_HL], 0
    je .noleft
    mov ecx, [rsp + PI_MAXY]
    sub ecx, [rsp + PI_Y]
    inc ecx
    cmp ecx, r14d
    jbe .l1
    mov ecx, r14d
.l1:
    lea rsi, [r12 - 1]
    xor edx, edx
.l2:
    mov al, [rsi]
    mov [rdi + rdx], al
    add rsi, r13
    inc edx
    cmp edx, ecx
    jb .l2
.l3:
    cmp edx, r14d
    jae .modes
    mov [rdi + rdx], al
    inc edx
    jmp .l3
.noleft:
    mov al, 129
    mov ecx, r14d
    rep stosb
.modes:
    lea rbx, [rsp + PI_AR]              ; rbx = ar
    lea r10, [rsp + PI_LEFT]            ; r10 = left
    cmp r15d, 9
    ja .dc
    lea rax, [.jt]
    movsxd rcx, dword [rax + r15 * 4]
    add rax, rcx
    jmp rax
.jt:
    dd .dc - .jt, .v - .jt, .h - .jt, .d45 - .jt, .d135 - .jt
    dd .d117 - .jt, .d153 - .jt, .d207 - .jt, .d63 - .jt, .tm - .jt

; copia r14 byte da rsi in ogni riga: macro di comodo per le righe da un vettore
%macro ROWCOPY 0                        ; rsi = sorgente della riga, rdi = riga di dst
    mov ecx, r14d
    rep movsb
%endmacro

.v:
    mov rdx, r12
    xor r8d, r8d
.v1:
    mov rdi, rdx
    mov rsi, rbx
    ROWCOPY
    add rdx, r13
    inc r8d
    cmp r8d, r14d
    jb .v1
    jmp .ret
.h:
    mov rdx, r12
    xor r8d, r8d
.h1:
    mov rdi, rdx
    movzx eax, byte [r10 + r8]
    mov ecx, r14d
    rep stosb
    add rdx, r13
    inc r8d
    cmp r8d, r14d
    jb .h1
    jmp .ret
.tm:
    movzx r9d, byte [rbx - 1]
    mov rdx, r12
    xor r8d, r8d
.tm1:
    movzx r11d, byte [r10 + r8]
    sub r11d, r9d                       ; left[i] - ar[-1]
    xor ecx, ecx
.tm2:
    movzx eax, byte [rbx + rcx]
    add eax, r11d
    CLIP255 eax
    mov [rdx + rcx], al
    inc ecx
    cmp ecx, r14d
    jb .tm2
    add rdx, r13
    inc r8d
    cmp r8d, r14d
    jb .tm1
    jmp .ret
.dc:
    xor eax, eax
    xor ecx, ecx
    mov r8d, [rsp + PI_HL]
    mov r9d, [rsp + PI_HA]
.dc1:
    test r8d, r8d
    jz .dc2
    movzx edx, byte [r10 + rcx]
    add eax, edx
.dc2:
    test r9d, r9d
    jz .dc3
    movzx edx, byte [rbx + rcx]
    add eax, edx
.dc3:
    inc ecx
    cmp ecx, r14d
    jb .dc1
    lea ecx, [rbp + 2]                  ; log2Size
    test r8d, r9d
    jnz .dcboth
    mov edx, r8d
    or edx, r9d
    jz .dcnone
    mov edx, r14d
    shr edx, 1
    add eax, edx
    shr eax, cl
    jmp .dcfill
.dcboth:
    add eax, r14d
    inc ecx
    shr eax, cl
    jmp .dcfill
.dcnone:
    mov eax, 128
.dcfill:
    mov rdx, r12
    xor r8d, r8d
.dcf:
    mov rdi, rdx
    mov ecx, r14d
    rep stosb
    add rdx, r13
    inc r8d
    cmp r8d, r14d
    jb .dcf
    jmp .ret
.d207:
    ; z[2k] = col0[k], z[2k+1] = col1[k], z[m] = left[size-1] per m >= 2*size;
    ; pred[i][j] = z[2i + j]
    lea rdi, [rsp + PI_Z]
    movzx r9d, byte [r10 + r14 - 1]     ; left[size-1]
    xor ecx, ecx
.d207a:
    lea edx, [rcx + 1]
    cmp edx, r14d
    jae .d207last
    movzx eax, byte [r10 + rcx]
    movzx edx, byte [r10 + rcx + 1]
    lea r8d, [rax + rdx + 1]
    shr r8d, 1
    mov [rdi + rcx * 2], r8b            ; col0
    lea edx, [rcx + 2]
    cmp edx, r14d
    jae .d207pen
    movzx edx, byte [r10 + rcx + 1]
    lea eax, [rax + rdx * 2 + 2]
    movzx edx, byte [r10 + rcx + 2]
    add eax, edx
    shr eax, 2
    mov [rdi + rcx * 2 + 1], al         ; col1
    inc ecx
    jmp .d207a
.d207pen:
    ; col1[size-2] = (left[size-2] + 3 * left[size-1] + 2) >> 2
    lea eax, [r9 * 3 + 2]
    movzx edx, byte [r10 + rcx]
    add eax, edx
    shr eax, 2
    mov [rdi + rcx * 2 + 1], al
    inc ecx
    jmp .d207a
.d207last:
    lea r8d, [rcx * 2]                  ; da 2*(size-1) in poi: left[size-1]
.d207f:
    mov [rdi + r8], r9b
    inc r8d
    cmp r8d, 96
    jb .d207f
    mov rdx, r12
    xor r8d, r8d
.d207r:
    mov rdi, rdx
    lea rsi, [rsp + PI_Z + r8 * 2]
    ROWCOPY
    add rdx, r13
    inc r8d
    cmp r8d, r14d
    jb .d207r
    jmp .ret
.d45:
    ; e[m] = m + 2 < 2*size ? AVG3(ar[m], ar[m+1], ar[m+2]) : ar[2*size-1]; pred[i][j] = e[i+j]
    lea rdi, [rsp + PI_Z]
    lea r9d, [r14 * 2]
    movzx r11d, byte [rbx + r9 - 1]
    xor ecx, ecx
.d45a:
    lea edx, [rcx + 2]
    mov eax, r11d
    cmp edx, r9d
    jae .d45b
    movzx eax, byte [rbx + rcx]
    movzx edx, byte [rbx + rcx + 1]
    lea eax, [rax + rdx * 2 + 2]
    movzx edx, byte [rbx + rcx + 2]
    add eax, edx
    shr eax, 2
.d45b:
    mov [rdi + rcx], al
    inc ecx
    cmp ecx, r9d
    jb .d45a
    mov rdx, r12
    xor r8d, r8d
.d45r:
    mov rdi, rdx
    lea rsi, [rsp + PI_Z + r8]
    ROWCOPY
    add rdx, r13
    inc r8d
    cmp r8d, r14d
    jb .d45r
    jmp .ret
.d63:
    ; e2[m] = AVG2(ar[m], ar[m+1]) in z, e3[m] = AVG3(...) in z+48
    lea rdi, [rsp + PI_Z]
    xor ecx, ecx
    mov r9d, r14d
    shr r9d, 1
    add r9d, r14d                       ; m fino a 1.5*size
.d63a:
    movzx eax, byte [rbx + rcx]
    movzx edx, byte [rbx + rcx + 1]
    lea r8d, [rax + rdx + 1]
    shr r8d, 1
    mov [rdi + rcx], r8b
    lea eax, [rax + rdx * 2 + 2]
    movzx edx, byte [rbx + rcx + 2]
    add eax, edx
    shr eax, 2
    mov [rdi + rcx + 48], al
    inc ecx
    cmp ecx, r9d
    jb .d63a
    mov rdx, r12
    xor r8d, r8d
.d63r:
    mov rdi, rdx
    mov eax, r8d
    shr eax, 1
    lea rsi, [rsp + PI_Z + rax]
    test r8d, 1
    jz .d63s
    add rsi, 48
.d63s:
    ROWCOPY
    add rdx, r13
    inc r8d
    cmp r8d, r14d
    jb .d63r
    jmp .ret

; AVG3 di tre byte: %1 = destinazione (registro a 32 bit), %2 %3 %4 = sorgenti (memoria byte)
%macro AVG3M 4                         ; %1 = eax
    movzx eax, byte %2
    movzx r11d, byte %3
    lea eax, [rax + r11 * 2 + 2]
    movzx r11d, byte %4
    add eax, r11d
    shr eax, 2
%endmacro
%macro AVG2M 3                          ; %1 = eax
    movzx eax, byte %2
    movzx r11d, byte %3
    lea eax, [rax + r11 + 1]
    shr eax, 1
%endmacro

.d117:
    ; riga 0: AVG2(ar[j-1], ar[j]); riga 1: D(1,0) = AVG3(left0, ar-1, ar0), poi AVG3(ar[j-2..j])
    xor ecx, ecx
.d117a:
    AVG2M eax, [rbx + rcx - 1], [rbx + rcx]
    mov [r12 + rcx], al
    inc ecx
    cmp ecx, r14d
    jb .d117a
    lea rdx, [r12 + r13]                ; riga 1
    AVG3M eax, [r10], [rbx - 1], [rbx]
    mov [rdx], al
    mov ecx, 1
.d117b:
    AVG3M eax, [rbx + rcx - 2], [rbx + rcx - 1], [rbx + rcx]
    mov [rdx + rcx], al
    inc ecx
    cmp ecx, r14d
    jb .d117b
    ; colonna 0 dalla riga 2: D(2,0) = AVG3(ar-1, left0, left1), D(i,0) = AVG3(left[i-3..i-1])
    lea rdx, [rdx + r13]
    AVG3M eax, [rbx - 1], [r10], [r10 + 1]
    mov [rdx], al
    mov r8d, 3
    lea rdi, [rdx + r13]
.d117c:
    cmp r8d, r14d
    jae .d117d
    AVG3M eax, [r10 + r8 - 3], [r10 + r8 - 2], [r10 + r8 - 1]
    mov [rdi], al
    add rdi, r13
    inc r8d
    jmp .d117c
.d117d:
    ; D(i, j) = D(i-2, j-1) per i >= 2
    mov r8d, 2
    lea rdx, [r12 + r13 * 2]
.d117e:
    lea rdi, [rdx + 1]
    mov rsi, rdx
    sub rsi, r13
    sub rsi, r13
    lea ecx, [r14 - 1]
    rep movsb
    add rdx, r13
    inc r8d
    cmp r8d, r14d
    jb .d117e
    jmp .ret
.d135:
    AVG3M eax, [r10], [rbx - 1], [rbx]
    mov [r12], al
    mov ecx, 1
.d135a:
    AVG3M eax, [rbx + rcx - 2], [rbx + rcx - 1], [rbx + rcx]
    mov [r12 + rcx], al
    inc ecx
    cmp ecx, r14d
    jb .d135a
    lea rdx, [r12 + r13]
    AVG3M eax, [rbx - 1], [r10], [r10 + 1]
    mov [rdx], al
    mov r8d, 2
    lea rdi, [rdx + r13]
.d135b:
    AVG3M eax, [r10 + r8 - 2], [r10 + r8 - 1], [r10 + r8]
    mov [rdi], al
    add rdi, r13
    inc r8d
    cmp r8d, r14d
    jb .d135b
    ; D(i, j) = D(i-1, j-1)
    mov r8d, 1
    lea rdx, [r12 + r13]
.d135c:
    lea rdi, [rdx + 1]
    mov rsi, rdx
    sub rsi, r13
    lea ecx, [r14 - 1]
    rep movsb
    add rdx, r13
    inc r8d
    cmp r8d, r14d
    jb .d135c
    jmp .ret
.d153:
    AVG2M eax, [r10], [rbx - 1]
    mov [r12], al
    lea rdi, [r12 + r13]
    mov r8d, 1
.d153a:
    AVG2M eax, [r10 + r8 - 1], [r10 + r8]
    mov [rdi], al
    add rdi, r13
    inc r8d
    cmp r8d, r14d
    jb .d153a
    AVG3M eax, [r10], [rbx - 1], [rbx]
    mov [r12 + 1], al
    AVG3M eax, [rbx - 1], [r10], [r10 + 1]
    mov [r12 + r13 + 1], al
    lea rdi, [r12 + r13 * 2 + 1]
    mov r8d, 2
.d153b:
    AVG3M eax, [r10 + r8 - 2], [r10 + r8 - 1], [r10 + r8]
    mov [rdi], al
    add rdi, r13
    inc r8d
    cmp r8d, r14d
    jb .d153b
    mov ecx, 2
.d153c:
    AVG3M eax, [rbx + rcx - 3], [rbx + rcx - 2], [rbx + rcx - 1]
    mov [r12 + rcx], al
    inc ecx
    cmp ecx, r14d
    jb .d153c
    ; D(i, j) = D(i-1, j-2) per j >= 2
    mov r8d, 1
    lea rdx, [r12 + r13]
.d153d:
    lea rdi, [rdx + 2]
    mov rsi, rdx
    sub rsi, r13
    lea ecx, [r14 - 2]
    rep movsb
    add rdx, r13
    inc r8d
    cmp r8d, r14d
    jb .d153d
.ret:
    add rsp, PI_FRAME
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; =============================================================================
;  Predizione inter (specifica 8.5.2)
; =============================================================================
section .bss
alignb 16
vp_emu:     resb 72 * 72                ; blocco col bordo ripetuto
vp_tmp:     resb 2 * 64 * 64            ; due predizioni del compound
vp_itmp:    resw 80 * 64                ; primo passo del filtro (int16, 64 per riga)
section .rodata
align 16
vp_r64:     times 4 dd 64
section .text

; carica i coefficienti del filtro: eax = filtro, ecx = frazione -> xmm8..xmm11 (coppie)
mc_taps:
    shl eax, 4
    add eax, ecx
    shl eax, 4                          ; 16 byte per frazione
    lea rcx, [vt_subpel]
    add rcx, rax
    movd xmm8, [rcx]
    pshufd xmm8, xmm8, 0
    movd xmm9, [rcx + 4]
    pshufd xmm9, xmm9, 0
    movd xmm10, [rcx + 8]
    pshufd xmm10, xmm10, 0
    movd xmm11, [rcx + 12]
    pshufd xmm11, xmm11, 0
    ret

; f8b: 8 risultati da byte: rax = primo campione (t = 0), r10 = passo fra i tap
;   -> xmm0 (8 byte bassi) = clip((somma + 64) >> 7). Cambia rax, xmm0-xmm3
f8b:
    movq xmm0, [rax]
    movq xmm1, [rax + r10]
    punpcklbw xmm0, xmm1
    movdqa xmm2, xmm0
    punpcklbw xmm0, xmm15
    punpckhbw xmm2, xmm15
    pmaddwd xmm0, xmm8
    pmaddwd xmm2, xmm8
    lea rax, [rax + r10 * 2]
%assign k 9
%rep 3
    movq xmm1, [rax]
    movq xmm3, [rax + r10]
    punpcklbw xmm1, xmm3
    movdqa xmm3, xmm1
    punpcklbw xmm1, xmm15
    punpckhbw xmm3, xmm15
    pmaddwd xmm1, xmm %+ k
    pmaddwd xmm3, xmm %+ k
    paddd xmm0, xmm1
    paddd xmm2, xmm3
    lea rax, [rax + r10 * 2]
%assign k k + 1
%endrep
    paddd xmm0, xmm12
    paddd xmm2, xmm12
    psrad xmm0, 7
    psrad xmm2, 7
    packssdw xmm0, xmm2
    packuswb xmm0, xmm0
    ret

; f8w: come f8b ma da parole (int16): rax = primo, r10 = passo in byte
f8w:
    movdqu xmm0, [rax]
    movdqu xmm1, [rax + r10]
    movdqa xmm2, xmm0
    punpcklwd xmm0, xmm1
    punpckhwd xmm2, xmm1
    pmaddwd xmm0, xmm8
    pmaddwd xmm2, xmm8
    lea rax, [rax + r10 * 2]
%assign k 9
%rep 3
    movdqu xmm1, [rax]
    movdqu xmm4, [rax + r10]
    movdqa xmm3, xmm1
    punpcklwd xmm1, xmm4
    punpckhwd xmm3, xmm4
    pmaddwd xmm1, xmm %+ k
    pmaddwd xmm3, xmm %+ k
    paddd xmm0, xmm1
    paddd xmm2, xmm3
    lea rax, [rax + r10 * 2]
%assign k k + 1
%endrep
    paddd xmm0, xmm12
    paddd xmm2, xmm12
    psrad xmm0, 7
    psrad xmm2, 7
    packssdw xmm0, xmm2
    packuswb xmm0, xmm0
    ret

; scrive 4 o 8 byte di xmm0 in [rdi + rcx] (r8d = larghezza)
%macro ST8 0
    cmp r8d, 4
    jne %%q
    movd [rdi + rcx], xmm0
    jmp %%e
%%q:
    movq [rdi + rcx], xmm0
%%e:
%endmacro

; mc: rdi = dst, rsi = passo dst, rdx = src (pixel x0, y0), rcx = passo src,
;   r8d = w, r9d = h, [rsp+8] = fx, [rsp+16] = fy, [rsp+24] = filtro
global mc
mc:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15, rcx
    mov ebx, [rsp + 64]                 ; fx
    mov ebp, [rsp + 72]                 ; fy
    pxor xmm15, xmm15
    movdqa xmm12, [vp_r64]
    mov eax, ebx
    or eax, ebp
    jnz .filt
    ; copia
.cp:
    mov rsi, r14
    mov rdi, r12
    mov ecx, r8d
    rep movsb
    add r14, r15
    add r12, r13
    dec r9d
    jnz .cp
    jmp .ret
.filt:
    test ebp, ebp
    jnz .v
    ; solo orizzontale
    mov eax, [rsp + 80]
    mov ecx, ebx
    call mc_taps
    mov r10d, 1
.h1:
    xor ecx, ecx
.h2:
    lea rax, [r14 + rcx - 3]
    call f8b
    mov rdi, r12
    ST8
    add ecx, 8
    cmp ecx, r8d
    jb .h2
    add r14, r15
    add r12, r13
    dec r9d
    jnz .h1
    jmp .ret
.v:
    test ebx, ebx
    jnz .hv
    ; solo verticale
    mov eax, [rsp + 80]
    mov ecx, ebp
    call mc_taps
    mov r10, r15
    mov rdx, r15
    imul rdx, 3
    sub r14, rdx                        ; riga -3
.v1:
    xor ecx, ecx
.v2:
    lea rax, [r14 + rcx]
    call f8b
    mov rdi, r12
    ST8
    add ecx, 8
    cmp ecx, r8d
    jb .v2
    add r14, r15
    add r12, r13
    dec r9d
    jnz .v1
    jmp .ret
.hv:
    ; primo passo orizzontale su h + 7 righe (da -3) in vp_itmp
    mov eax, [rsp + 80]
    mov ecx, ebx
    call mc_taps
    mov r10d, 1
    mov rdx, r15
    imul rdx, 3
    mov rsi, r14
    sub rsi, rdx
    lea rdi, [vp_itmp]
    lea r11d, [r9 + 7]
.hv1:
    xor ecx, ecx
.hv2:
    lea rax, [rsi + rcx - 3]
    call f8b
    punpcklbw xmm0, xmm15
    movdqu [rdi + rcx * 2], xmm0
    add ecx, 8
    cmp ecx, r8d
    jb .hv2
    add rsi, r15
    add rdi, 128
    dec r11d
    jnz .hv1
    ; secondo passo verticale
    mov eax, [rsp + 80]
    mov ecx, ebp
    call mc_taps
    mov r10d, 128
    lea rsi, [vp_itmp]
.hv3:
    xor ecx, ecx
.hv4:
    lea rax, [rsi + rcx * 2]
    call f8w
    mov rdi, r12
    ST8
    add ecx, 8
    cmp ecx, r8d
    jb .hv4
    add rsi, 128
    add r12, r13
    dec r9d
    jnz .hv3
.ret:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; mc_scaled: riferimento di dimensioni diverse, la specifica alla lettera
;   rdi = dst, esi = passo dst, rdx = Buf del riferimento, ecx = piano, r8d = startX,
;   r9d = startY, [rsp+8] stepX, [+16] stepY, [+24] w, [+32] h, [+40] lastX, [+48] lastY,
;   [+56] filtro
MS_DST equ 0
MS_DS  equ 8
MS_RP  equ 16
MS_RS  equ 24
MS_SX  equ 32
MS_SY  equ 36
MS_IH  equ 40
MS_F   equ 48
MS_FR  equ 64
global mc_scaled
mc_scaled:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, MS_FR + 8
%define MSA(k) [rsp + MS_FR + 8 + 56 + (k) * 8]
    mov [rsp + MS_DST], rdi
    movsxd rsi, esi
    mov [rsp + MS_DS], rsi
    mov rax, [rdx + BF_P + rcx * 8]
    mov [rsp + MS_RP], rax
    movsxd rax, dword [rdx + BF_STRIDE]
    test ecx, ecx
    jz .s0
    movsxd rax, dword [rdx + BF_CSTRIDE]
.s0:
    mov [rsp + MS_RS], rax
    mov [rsp + MS_SX], r8d
    mov [rsp + MS_SY], r9d
    mov eax, MSA(6)                     ; filtro
    shl eax, 8                          ; 16 frazioni x 8 tap x 2 byte
    lea rcx, [vt_subpel]
    add rax, rcx
    mov [rsp + MS_F], rax
    ; ih = (((h - 1) * stepY + 15) >> 4) + 8
    mov eax, MSA(3)
    dec eax
    imul eax, MSA(1)
    add eax, 15
    sar eax, 4
    add eax, 8
    mov [rsp + MS_IH], eax
    ; primo passo
    xor r12d, r12d                      ; r
.p1:
    mov eax, [rsp + MS_SY]
    sar eax, 4
    lea eax, [rax + r12 - 3]
    xor edx, edx
    test eax, eax
    cmovs eax, edx
    cmp eax, MSA(5)
    jle .p1y
    mov eax, MSA(5)
.p1y:
    imul rax, [rsp + MS_RS]
    mov rbx, [rsp + MS_RP]
    add rbx, rax                        ; riga del riferimento
    xor r13d, r13d                      ; c
.p1c:
    mov r14d, MSA(0)
    imul r14d, r13d
    add r14d, [rsp + MS_SX]             ; p
    mov eax, r14d
    and eax, 15
    shl eax, 4
    mov r15, [rsp + MS_F]
    add r15, rax                        ; tap della frazione
    sar r14d, 4
    sub r14d, 3
    xor ebp, ebp                        ; somma
    xor ecx, ecx
.p1t:
    lea eax, [r14 + rcx]
    xor edx, edx
    test eax, eax
    cmovs eax, edx
    cmp eax, MSA(4)
    jle .p1x
    mov eax, MSA(4)
.p1x:
    movzx eax, byte [rbx + rax]
    movsx edx, word [r15 + rcx * 2]
    imul eax, edx
    add ebp, eax
    inc ecx
    cmp ecx, 8
    jb .p1t
    add ebp, 64
    sar ebp, 7
    CLIP255 ebp
    mov eax, r12d
    shl eax, 6
    add eax, r13d
    lea rdx, [vp_itmp]
    mov [rdx + rax * 2], bp
    inc r13d
    cmp r13d, MSA(2)
    jb .p1c
    inc r12d
    cmp r12d, [rsp + MS_IH]
    jb .p1
    ; secondo passo
    xor r12d, r12d
.p2:
    mov r14d, MSA(1)
    imul r14d, r12d
    mov eax, [rsp + MS_SY]
    and eax, 15
    add r14d, eax                       ; p
    mov eax, r14d
    and eax, 15
    shl eax, 4
    mov r15, [rsp + MS_F]
    add r15, rax
    sar r14d, 4                         ; prima riga
    xor r13d, r13d
.p2c:
    xor ebp, ebp
    xor ecx, ecx
.p2t:
    lea eax, [r14 + rcx]
    shl eax, 6
    add eax, r13d
    lea rdx, [vp_itmp]
    movzx eax, word [rdx + rax * 2]
    movsx edx, word [r15 + rcx * 2]
    imul eax, edx
    add ebp, eax
    inc ecx
    cmp ecx, 8
    jb .p2t
    add ebp, 64
    sar ebp, 7
    CLIP255 ebp
    mov rax, [rsp + MS_DST]
    mov [rax + r13], bpl
    inc r13d
    cmp r13d, MSA(2)
    jb .p2c
    mov rax, [rsp + MS_DS]
    add [rsp + MS_DST], rax
    inc r12d
    cmp r12d, MSA(3)
    jb .p2
    add rsp, MS_FR + 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
%undef MSA

; predict_inter: edi = piano, esi = x, edx = y, ecx = w, r8d = h, r9d = blockIdx
PN_X     equ 0
PN_Y     equ 4
PN_W     equ 8
PN_H     equ 12
PN_PL    equ 16
PN_BLK   equ 20
PN_COMP  equ 24
PN_RL    equ 28
PN_DST   equ 32
PN_DS    equ 40
PN_SX    equ 48
PN_SY    equ 52
PN_MV0   equ 56
PN_MV1   equ 60
PN_OUT   equ 64
PN_OS    equ 72
PN_LX    equ 80
PN_LY    equ 84
PN_REF   equ 88
PN_RI    equ 96
PN_FR    equ 232                        ; argomenti in pila (112 byte) + variabili
global predict_inter
predict_inter:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, PN_FR
    lea rax, [rsp + 64 + 48]            ; le variabili stanno sopra gli argomenti in pila
    mov rbp, rax
    mov [rbp + PN_X], esi
    mov [rbp + PN_Y], edx
    mov [rbp + PN_W], ecx
    mov [rbp + PN_H], r8d
    mov [rbp + PN_PL], edi
    mov [rbp + PN_BLK], r9d
    xor eax, eax
    mov [rbp + PN_SX], eax
    mov [rbp + PN_SY], eax
    test edi, edi
    jz .s0
    mov eax, [V + V_SUBX]
    mov [rbp + PN_SX], eax
    mov eax, [V + V_SUBY]
    mov [rbp + PN_SY], eax
.s0:
    mov r10d, edi
    CURBUF
    movsxd r13, dword [rbx + BF_STRIDE]
    test r10d, r10d
    jz .s1
    movsxd r13, dword [rbx + BF_CSTRIDE]
.s1:
    mov [rbp + PN_DS], r13
    mov r12, [rbx + BF_P + r10 * 8]
    movsxd rax, dword [rbp + PN_Y]
    imul rax, r13
    add r12, rax
    movsxd rax, dword [rbp + PN_X]
    add r12, rax
    mov [rbp + PN_DST], r12
    xor eax, eax
    cmp dword [V + V_REF_FRAME + 4], 0
    setg al
    mov [rbp + PN_COMP], eax
    mov dword [rbp + PN_RL], 0
.rl:
    ; vettore: del sottoblocco, o media dei 4 per il croma dei blocchi < 8x8
    mov r14d, [rbp + PN_RL]
    shl r14d, 5                         ; 32 byte per lista
    lea r15, [V + V_BLOCK_MVS + r14]
    cmp dword [rbp + PN_PL], 0
    je .mvb
    cmp dword [V + V_MI_SIZE], BLOCK_8X8
    jae .mvb
    xor ecx, ecx
.mvq:
    mov eax, [r15 + rcx * 4]
    add eax, [r15 + rcx * 4 + 8]
    add eax, [r15 + rcx * 4 + 16]
    add eax, [r15 + rcx * 4 + 24]
    ; (v < 0 ? v - 2 : v + 2) / 4, divisione troncata
    mov edx, eax
    add eax, 2
    test edx, edx
    jns .mvq1
    sub eax, 4
.mvq1:
    cdq
    and edx, 3
    add eax, edx
    sar eax, 2
    mov [rbp + PN_MV0 + rcx * 4], eax
    inc ecx
    cmp ecx, 2
    jb .mvq
    jmp .clamp
.mvb:
    mov eax, [rbp + PN_BLK]
    mov ecx, [r15 + rax * 8]
    mov [rbp + PN_MV0], ecx
    mov ecx, [r15 + rax * 8 + 4]
    mov [rbp + PN_MV1], ecx
.clamp:
    ; limiti (8.5.2.2)
    mov eax, [V + V_MI_SIZE]
    lea rcx, [vt_n8h]
    movzx r8d, byte [rcx + rax]         ; bh
    lea rcx, [vt_n8w]
    movzx r9d, byte [rcx + rax]         ; bw
    ; righe
    mov ecx, [rbp + PN_SY]
    mov eax, [V + V_MI_ROW]
    shl eax, 7                          ; * 8 * 16
    neg eax
    sar eax, cl                         ; top
    mov edx, [V + V_MI_ROWS]
    sub edx, r8d
    sub edx, [V + V_MI_ROW]
    shl edx, 7
    sar edx, cl                         ; bottom
    lea r10d, [r8 * 8]
    shr r10d, cl
    add r10d, 4
    shl r10d, 4                         ; spelTop
    sub eax, r10d                       ; min
    lea edx, [rdx + r10 - 16]           ; max
    mov r11d, [rbp + PN_MV0]
    add r11d, r11d
    sar r11d, cl
    cmp r11d, eax
    cmovl r11d, eax
    cmp r11d, edx
    cmovg r11d, edx
    mov [rbp + PN_MV0], r11d
    ; colonne
    mov ecx, [rbp + PN_SX]
    mov eax, [V + V_MI_COL]
    shl eax, 7
    neg eax
    sar eax, cl
    mov edx, [V + V_MI_COLS]
    sub edx, r9d
    sub edx, [V + V_MI_COL]
    shl edx, 7
    sar edx, cl
    lea r10d, [r9 * 8]
    shr r10d, cl
    add r10d, 4
    shl r10d, 4
    sub eax, r10d
    lea edx, [rdx + r10 - 16]
    mov r11d, [rbp + PN_MV1]
    add r11d, r11d
    sar r11d, cl
    cmp r11d, eax
    cmovl r11d, eax
    cmp r11d, edx
    cmovg r11d, edx
    mov [rbp + PN_MV1], r11d
    ; riferimento
    mov eax, [rbp + PN_RL]
    mov eax, [V + V_REF_FRAME + rax * 4]
    mov eax, [V + V_REF_IDX + rax * 4 - 4]
    mov [rbp + PN_RI], eax
    mov ecx, [V + V_STORE + rax * 4]
    imul ecx, BF_SIZE
    lea rbx, [V + V_BUFS + rcx]
    mov [rbp + PN_REF], rbx
    mov edx, [V + V_REF_W + rax * 4]
    mov ecx, [rbp + PN_SX]
    add edx, ecx
    shr edx, cl
    dec edx
    mov [rbp + PN_LX], edx
    mov edx, [V + V_REF_H + rax * 4]
    mov ecx, [rbp + PN_SY]
    add edx, ecx
    shr edx, cl
    dec edx
    mov [rbp + PN_LY], edx
    ; uscita: dst o la predizione temporanea del compound
    mov rdi, [rbp + PN_DST]
    mov rsi, [rbp + PN_DS]
    cmp dword [rbp + PN_COMP], 0
    je .o1
    mov ecx, [rbp + PN_RL]
    shl ecx, 12
    lea rdi, [vp_tmp + rcx]
    mov esi, 64
.o1:
    mov [rbp + PN_OUT], rdi
    mov [rbp + PN_OS], rsi
    mov eax, [rbp + PN_RI]
    mov edx, [V + V_REF_W + rax * 4]
    cmp edx, [V + V_WIDTH]
    jne .scaled
    mov edx, [V + V_REF_H + rax * 4]
    cmp edx, [V + V_HEIGHT]
    jne .scaled
    ; --- stessa dimensione ---
    mov eax, [rbp + PN_X]
    shl eax, 4
    add eax, [rbp + PN_MV1]             ; sX
    mov r8d, eax
    and r8d, 15                         ; fx
    sar eax, 4                          ; x0
    mov r14d, eax
    mov eax, [rbp + PN_Y]
    shl eax, 4
    add eax, [rbp + PN_MV0]
    mov r9d, eax
    and r9d, 15                         ; fy
    sar eax, 4                          ; y0
    mov r15d, eax
    mov [rsp], r8d                      ; fx (argomenti di mc in pila)
    mov [rsp + 8], r9d                  ; fy
    mov eax, [V + V_INTERP]
    mov [rsp + 16], eax
    mov rbx, [rbp + PN_REF]
    mov ecx, [rbp + PN_PL]
    mov r12, [rbx + BF_P + rcx * 8]
    movsxd r13, dword [rbx + BF_STRIDE]
    test ecx, ecx
    jz .s2
    movsxd r13, dword [rbx + BF_CSTRIDE]
.s2:
    ; dentro? x0-3 >= 0, x0+w+4 <= lastX, y0-3 >= 0, y0+h+4 <= lastY
    lea eax, [r14 - 3]
    test eax, eax
    js .emu
    mov eax, r14d
    add eax, [rbp + PN_W]
    add eax, 4
    cmp eax, [rbp + PN_LX]
    jg .emu
    lea eax, [r15 - 3]
    test eax, eax
    js .emu
    mov eax, r15d
    add eax, [rbp + PN_H]
    add eax, 4
    cmp eax, [rbp + PN_LY]
    jg .emu
    movsxd rax, r15d
    imul rax, r13
    lea rdx, [r12 + rax]
    movsxd rax, r14d
    add rdx, rax
    mov rcx, r13
    jmp .domc
.emu:
    ; blocco (h + 7) x (w + 7) con le coordinate limitate al riferimento
    xor r10d, r10d                      ; r
    lea rdi, [vp_emu]
.e1:
    lea eax, [r15 + r10 - 3]
    xor edx, edx
    test eax, eax
    cmovs eax, edx
    cmp eax, [rbp + PN_LY]
    jle .e2
    mov eax, [rbp + PN_LY]
.e2:
    movsxd rax, eax
    imul rax, r13
    lea rsi, [r12 + rax]                ; riga del riferimento
    xor r11d, r11d                      ; c
.e3:
    lea eax, [r14 + r11 - 3]
    xor edx, edx
    test eax, eax
    cmovs eax, edx
    cmp eax, [rbp + PN_LX]
    jle .e4
    mov eax, [rbp + PN_LX]
.e4:
    movzx eax, byte [rsi + rax]
    mov [rdi + r11], al
    inc r11d
    mov eax, [rbp + PN_W]
    add eax, 7
    cmp r11d, eax
    jb .e3
    add rdi, 72
    inc r10d
    mov eax, [rbp + PN_H]
    add eax, 7
    cmp r10d, eax
    jb .e1
    lea rdx, [vp_emu + 3 * 72 + 3]
    mov ecx, 72
.domc:
    mov rdi, [rbp + PN_OUT]
    mov rsi, [rbp + PN_OS]
    mov r8d, [rbp + PN_W]
    mov r9d, [rbp + PN_H]
    call mc
    jmp .next
.scaled:
    ; xScale = (refW << 14) / W, yScale = (refH << 14) / H
    mov eax, [rbp + PN_RI]
    mov r8d, [V + V_REF_W + rax * 4]
    shl r8d, 14
    mov eax, r8d
    xor edx, edx
    div dword [V + V_WIDTH]
    mov r10d, eax                       ; xScale
    mov eax, [rbp + PN_RI]
    mov eax, [V + V_REF_H + rax * 4]
    shl eax, 14
    xor edx, edx
    div dword [V + V_HEIGHT]
    mov r11d, eax                       ; yScale
    ; startX = (((x * xScale) >> 14) << 4) + ((cmv1 * xScale) >> 14) + fracX
    movsxd rax, dword [rbp + PN_X]
    imul rax, r10
    sar rax, 14
    shl eax, 4
    mov r8d, eax
    movsxd rax, dword [rbp + PN_MV1]
    imul rax, r10
    sar rax, 14
    add r8d, eax
    mov eax, [rbp + PN_X]
    mov ecx, [rbp + PN_SX]
    shl eax, cl                         ; lumaX
    movsxd rax, eax
    imul rax, r10
    shl rax, 4
    sar rax, 14
    and eax, 15
    add r8d, eax                        ; startX
    movsxd rax, dword [rbp + PN_Y]
    imul rax, r11
    sar rax, 14
    shl eax, 4
    mov r9d, eax
    movsxd rax, dword [rbp + PN_MV0]
    imul rax, r11
    sar rax, 14
    add r9d, eax
    mov eax, [rbp + PN_Y]
    mov ecx, [rbp + PN_SY]
    shl eax, cl
    movsxd rax, eax
    imul rax, r11
    shl rax, 4
    sar rax, 14
    and eax, 15
    add r9d, eax                        ; startY
    mov eax, r10d
    shr eax, 10                         ; stepX = 16 * xScale >> 14
    mov [rsp], eax
    mov eax, r11d
    shr eax, 10
    mov [rsp + 8], eax
    mov eax, [rbp + PN_W]
    mov [rsp + 16], eax
    mov eax, [rbp + PN_H]
    mov [rsp + 24], eax
    mov eax, [rbp + PN_LX]
    mov [rsp + 32], eax
    mov eax, [rbp + PN_LY]
    mov [rsp + 40], eax
    mov eax, [V + V_INTERP]
    mov [rsp + 48], eax
    mov rdi, [rbp + PN_OUT]
    mov rsi, [rbp + PN_OS]
    mov rdx, [rbp + PN_REF]
    mov ecx, [rbp + PN_PL]
    call mc_scaled
.next:
    inc dword [rbp + PN_RL]
    mov eax, [rbp + PN_RL]
    cmp eax, [rbp + PN_COMP]
    jbe .rl
    cmp dword [rbp + PN_COMP], 0
    je .ret
    ; media delle due predizioni: (a + b + 1) >> 1 = pavgb
    mov rdi, [rbp + PN_DST]
    mov rsi, [rbp + PN_DS]
    lea rdx, [vp_tmp]
    mov r9d, [rbp + PN_H]
    mov r8d, [rbp + PN_W]
.av1:
    xor ecx, ecx
.av2:
    movq xmm0, [rdx + rcx]
    movq xmm1, [rdx + rcx + 4096]
    pavgb xmm0, xmm1
    ST8
    add ecx, 8
    cmp ecx, r8d
    jb .av2
    add rdi, rsi
    add rdx, 64
    dec r9d
    jnz .av1
.ret:
    add rsp, PN_FR
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; =============================================================================
;  Filtro di blocco (specifica 8.8)
; =============================================================================
; lf_init: livelli V.lvl[segmento][riferimento][modo]
global lf_init
lf_init:
    push rbx
    push r12
    mov ecx, [V + V_LF_LEVEL]
    shr ecx, 5                          ; scorrimento dei delta
    xor r8d, r8d                        ; segmento
.s:
    mov eax, [V + V_LF_LEVEL]
    cmp dword [V + V_SEG_EN], 0
    je .s1
    mov edx, r8d
    shl edx, 4
    cmp dword [V + V_SEG_FEAT_EN + rdx + 4], 0     ; [s][SEG_LVL_ALT_L]
    je .s1
    mov eax, [V + V_SEG_FEAT + rdx + 4]
    cmp dword [V + V_SEG_ABS], 0
    jne .s0
    add eax, [V + V_LF_LEVEL]
.s0:
    call .clip
.s1:
    mov r9d, eax                        ; livello del segmento
    mov r10d, r8d
    imul r10d, 32                       ; lvl[s]: 4 x 2 dword
    lea r11, [V + V_LVL + r10]
    cmp dword [V + V_LF_DELTA_EN], 0
    jne .d
    xor edx, edx
.n:
    mov [r11 + rdx * 4], r9d
    inc edx
    cmp edx, 8
    jb .n
    jmp .next
.d:
    mov eax, [V + V_LF_REF]
    shl eax, cl
    add eax, r9d
    call .clip
    mov [r11], eax
    mov [r11 + 4], eax
    mov r12d, 1                         ; riferimento
.d1:
    xor ebx, ebx                        ; modo
.d2:
    mov eax, [V + V_LF_REF + r12 * 4]
    shl eax, cl
    mov edx, [V + V_LF_MODE + rbx * 4]
    shl edx, cl
    add eax, edx
    add eax, r9d
    call .clip
    lea edx, [r12 * 2 + rbx]
    mov [r11 + rdx * 4], eax
    inc ebx
    cmp ebx, 2
    jb .d2
    inc r12d
    cmp r12d, 4
    jb .d1
.next:
    inc r8d
    cmp r8d, 8
    jb .s
    pop r12
    pop rbx
    ret
.clip:                                  ; eax in 0..63
    test eax, eax
    jns .c1
    xor eax, eax
.c1:
    cmp eax, 63
    jle .c2
    mov eax, 63
.c2:
    ret

; |%1 - %2| in eax (cambia edx)
%macro AD 2
    mov eax, %1
    sub eax, %2
    mov edx, eax
    neg edx
    cmovns eax, edx
%endmacro
; satura %1 in -128..127
%macro FCL 1
    cmp %1, -128
    jge %%a
    mov %1, -128
%%a:
    cmp %1, 127
    jle %%b
    mov %1, 127
%%b:
%endmacro

; lf_edge: rdi = q0 del primo campione, esi = passo attraverso il bordo, edx = passo lungo
;   il bordo, ecx = campioni, r8d = dimensione del filtro, r9d = limit, [rsp+8] = blimit,
;   [rsp+16] = thresh
LE_ALONG equ 0
LE_CNT   equ 8
LE_FS    equ 12
LE_LIM   equ 16
LE_BLIM  equ 20
LE_TH    equ 24
LE_S     equ 32                         ; s[16] dword: s[i + 8] = campione i (q0 = 0)
LE_F     equ 96                         ; F[16]
LE_FR    equ 168
global lf_edge
lf_edge:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, LE_FR
    movsxd rsi, esi
    movsxd rdx, edx
    mov [rsp + LE_ALONG], rdx
    mov [rsp + LE_CNT], ecx
    mov [rsp + LE_FS], r8d
    mov [rsp + LE_LIM], r9d
    mov eax, [rsp + LE_FR + 56]
    mov [rsp + LE_BLIM], eax
    mov eax, [rsp + LE_FR + 64]
    mov [rsp + LE_TH], eax
    mov rbx, rsi                        ; across
    neg rsi                             ; -across
.k:
    cmp dword [rsp + LE_CNT], 0
    jle .ret
    ; p3 p2 p1 p0 q0 q1 q2 q3 -> r8 r9 r10 r11 r12 r13 r14 r15
    lea rbp, [rdi + rsi]                ; p0
    movzx r11d, byte [rbp]
    movzx r10d, byte [rbp + rsi]
    lea rcx, [rbp + rsi * 2]
    movzx r9d, byte [rcx]
    movzx r8d, byte [rcx + rsi]
    movzx r12d, byte [rdi]
    movzx r13d, byte [rdi + rbx]
    movzx r14d, byte [rdi + rbx * 2]
    lea rcx, [rdi + rbx * 2]
    movzx r15d, byte [rcx + rbx]
    mov ecx, [rsp + LE_LIM]
    AD r8d, r9d
    cmp eax, ecx
    ja .next
    AD r9d, r10d
    cmp eax, ecx
    ja .next
    AD r10d, r11d
    cmp eax, ecx
    ja .next
    AD r13d, r12d
    cmp eax, ecx
    ja .next
    AD r14d, r13d
    cmp eax, ecx
    ja .next
    AD r15d, r14d
    cmp eax, ecx
    ja .next
    AD r11d, r12d
    lea ecx, [rax * 2]
    AD r10d, r13d
    shr eax, 1
    add eax, ecx
    cmp eax, [rsp + LE_BLIM]
    ja .next
    ; piatto (4 campioni per lato)?
    cmp dword [rsp + LE_FS], TX_4X4
    je .narrow
    AD r10d, r11d
    cmp eax, 1
    ja .narrow
    AD r13d, r12d
    cmp eax, 1
    ja .narrow
    AD r9d, r11d
    cmp eax, 1
    ja .narrow
    AD r14d, r12d
    cmp eax, 1
    ja .narrow
    AD r8d, r11d
    cmp eax, 1
    ja .narrow
    AD r15d, r12d
    cmp eax, 1
    ja .narrow
    ; filtro largo: n = 3 (8) o 7 (16 se anche gli 8 campioni per lato sono piatti)
    mov ecx, 3
    cmp dword [rsp + LE_FS], TX_16X16
    jb .wide
    lea rax, [rbp + rsi * 4]            ; p4
    lea rdx, [rdi + rbx * 4]            ; q4
    mov r13d, 4
.f2:
    movzx r9d, byte [rax]
    sub r9d, r11d
    mov r10d, r9d
    neg r10d
    cmovns r9d, r10d
    cmp r9d, 1
    ja .wide
    movzx r9d, byte [rdx]
    sub r9d, r12d
    mov r10d, r9d
    neg r10d
    cmovns r9d, r10d
    cmp r9d, 1
    ja .wide
    add rax, rsi
    add rdx, rbx
    inc r13d
    cmp r13d, 8
    jb .f2
    mov ecx, 7
.wide:
    ; s[i + 8] per i = -(n+1)..n, somma scorrevole come nel modello (indici a 64 bit)
    mov r8, rcx                         ; n
    lea r9, [rcx + 1]
    neg r9                              ; i = -(n+1)
    mov rax, rbx
    imul rax, r9
    add rax, rdi
.w1:
    movzx edx, byte [rax]
    mov [rsp + LE_S + 32 + r9 * 4], edx
    add rax, rbx
    inc r9
    cmp r9, r8
    jle .w1
    mov r15d, 3                         ; l2
    cmp r8, 3
    je .w2
    mov r15d, 4
.w2:
    lea r14, [r8 + 1]
    neg r14                             ; -(n+1)
    ; sum = somma di s[clip(-n + j)] per j = -n..n
    xor r12d, r12d
    mov r9, r8
    neg r9                              ; j
.w3:
    mov rax, r9
    sub rax, r8
    cmp rax, r14
    cmovl rax, r14
    cmp rax, r8
    cmovg rax, r8
    add r12d, [rsp + LE_S + 32 + rax * 4]
    inc r9
    cmp r9, r8
    jle .w3
    mov r13d, 1
    mov ecx, r15d
    shl r13d, cl
    shr r13d, 1                         ; arrotondamento
    mov r9, r8
    neg r9                              ; i = -n
.w4:
    mov eax, [rsp + LE_S + 32 + r9 * 4]
    add eax, r12d
    add eax, r13d
    sar eax, cl
    mov [rsp + LE_F + 32 + r9 * 4], eax
    ; sum += s[min(n, i + n + 1)] - s[max(-(n+1), i - n)]
    lea rax, [r9 + r8 + 1]
    cmp rax, r8
    cmovg rax, r8
    add r12d, [rsp + LE_S + 32 + rax * 4]
    mov rax, r9
    sub rax, r8
    cmp rax, r14
    cmovl rax, r14
    sub r12d, [rsp + LE_S + 32 + rax * 4]
    inc r9
    cmp r9, r8
    jl .w4
    ; scrive F[i] per i = -n..n-1
    mov r9, r8
    neg r9
    mov rax, rbx
    imul rax, r9
    add rax, rdi
.w5:
    mov edx, [rsp + LE_F + 32 + r9 * 4]
    mov [rax], dl
    add rax, rbx
    inc r9
    cmp r9, r8
    jl .w5
    jmp .next
.narrow:
    ; hev = |p1 - p0| > thresh || |q1 - q0| > thresh
    xor r15d, r15d
    AD r10d, r11d
    cmp eax, [rsp + LE_TH]
    seta r15b
    AD r13d, r12d
    cmp eax, [rsp + LE_TH]
    seta al
    or r15b, al
    sub r10d, 128                       ; ps1
    sub r11d, 128                       ; ps0
    sub r12d, 128                       ; qs0
    sub r13d, 128                       ; qs1
    xor eax, eax
    test r15d, r15d
    jz .n1
    mov eax, r10d
    sub eax, r13d
    FCL eax
.n1:
    mov edx, r12d
    sub edx, r11d
    lea eax, [rax + rdx * 2]
    add eax, edx
    FCL eax                             ; filter
    lea r8d, [rax + 4]
    FCL r8d
    sar r8d, 3                          ; filter1
    lea r9d, [rax + 3]
    FCL r9d
    sar r9d, 3                          ; filter2
    mov eax, r12d
    sub eax, r8d
    FCL eax
    add eax, 128
    mov [rdi], al
    mov eax, r11d
    add eax, r9d
    FCL eax
    add eax, 128
    mov [rbp], al
    test r15d, r15d
    jnz .next
    lea edx, [r8 + 1]
    sar edx, 1
    mov eax, r13d
    sub eax, edx
    FCL eax
    add eax, 128
    mov [rdi + rbx], al
    mov eax, r10d
    add eax, edx
    FCL eax
    add eax, 128
    mov [rbp + rsi], al
.next:
    add rdi, [rsp + LE_ALONG]
    dec dword [rsp + LE_CNT]
    jmp .k
.ret:
    add rsp, LE_FR
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; lf_sb: edi = piano, esi = passata (0 bordi verticali, 1 orizzontali), edx = riga, ecx = colonna
;   (in blocchi 8x8, multipli di 8)
LS_PL    equ 0
LS_PASS  equ 4
LS_ROW   equ 8
LS_COL   equ 12
LS_SUBX  equ 16
LS_SUBY  equ 20
LS_SUB   equ 24
LS_ELEN  equ 28
LS_EDGE  equ 32
LS_I0    equ 36
LS_X     equ 40
LS_Y     equ 44
LS_STR   equ 48
LS_BASE  equ 56
LS_CNT   equ 64
LS_FR    equ 104                        ; + 16 per gli argomenti di lf_edge in pila
global lf_sb
lf_sb:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, LS_FR + 24
    lea rbp, [rsp + 16]                 ; variabili sopra gli argomenti in pila
    mov [rbp + LS_PL], edi
    mov [rbp + LS_PASS], esi
    mov [rbp + LS_ROW], edx
    mov [rbp + LS_COL], ecx
    xor eax, eax
    mov [rbp + LS_SUBX], eax
    mov [rbp + LS_SUBY], eax
    test edi, edi
    jz .p0
    mov eax, [V + V_SUBX]
    mov [rbp + LS_SUBX], eax
    mov eax, [V + V_SUBY]
    mov [rbp + LS_SUBY], eax
.p0:
    mov r10d, edi
    CURBUF
    movsxd rax, dword [rbx + BF_STRIDE]
    test r10d, r10d
    jz .p1
    movsxd rax, dword [rbx + BF_CSTRIDE]
.p1:
    mov [rbp + LS_STR], rax
    mov rax, [rbx + BF_P + r10 * 8]
    mov [rbp + LS_BASE], rax
    ; sub, edgeLen
    mov eax, [rbp + LS_SUBX]
    mov ecx, [rbp + LS_SUBY]
    cmp dword [rbp + LS_PASS], 0
    je .p2
    xchg eax, ecx
.p2:
    mov [rbp + LS_SUB], eax
    mov edx, 64
    shr edx, cl
    mov [rbp + LS_ELEN], edx
    mov dword [rbp + LS_EDGE], 0
.edge:
    mov dword [rbp + LS_I0], 0
.grp:
    ; x, y in luma
    mov eax, [rbp + LS_COL]
    shl eax, 3
    mov edx, [rbp + LS_ROW]
    shl edx, 3
    cmp dword [rbp + LS_PASS], 0
    jne .g1
    mov r8d, 4
    mov ecx, [rbp + LS_SUBX]
    shl r8d, cl
    imul r8d, [rbp + LS_EDGE]
    add eax, r8d                        ; x = col*8 + edge*(4 << subX)
    mov r8d, [rbp + LS_I0]
    mov ecx, [rbp + LS_SUBY]
    shl r8d, cl
    add edx, r8d                        ; y = row*8 + (i0 << subY)
    jmp .g2
.g1:
    mov r8d, [rbp + LS_I0]
    mov ecx, [rbp + LS_SUBX]
    shl r8d, cl
    add eax, r8d
    mov r8d, 4
    mov ecx, [rbp + LS_SUBY]
    shl r8d, cl
    imul r8d, [rbp + LS_EDGE]
    add edx, r8d
.g2:
    mov [rbp + LS_X], eax
    mov [rbp + LS_Y], edx
    mov r12d, [V + V_MI_COLS]
    shl r12d, 3                         ; 8 * mi_cols
    mov r13d, [V + V_MI_ROWS]
    shl r13d, 3
    cmp eax, r12d
    jge .gnext
    cmp edx, r13d
    jge .gnext
    cmp dword [rbp + LS_PASS], 0
    jne .g3
    test eax, eax
    jz .gnext
    ; cnt = min(8, (8*mi_rows - y + (1 << subY) - 1) >> subY)
    mov ecx, [rbp + LS_SUBY]
    mov r8d, r13d
    sub r8d, edx
    jmp .g4
.g3:
    test edx, edx
    jz .gnext
    mov ecx, [rbp + LS_SUBX]
    mov r8d, r12d
    sub r8d, eax
.g4:
    mov r9d, 1
    shl r9d, cl
    lea r8d, [r8 + r9 - 1]
    shr r8d, cl
    cmp r8d, 8
    jbe .g5
    mov r8d, 8
.g5:
    mov [rbp + LS_CNT], r8d
    ; blocco: loopRow, loopCol
    mov r8d, eax
    shr r8d, 3
    mov ecx, [rbp + LS_SUBX]
    shr r8d, cl
    shl r8d, cl                         ; loopCol
    mov r9d, edx
    shr r9d, 3
    mov ecx, [rbp + LS_SUBY]
    shr r9d, cl
    shl r9d, cl                         ; loopRow
    imul r9d, [V + V_MI_STRIDE]
    add r9d, r8d
    shl r9, 6                           ; * MI_SIZE (64)
    mov rbx, [V + V_MI]
    add rbx, r9                         ; rbx = MI
    movzx r14d, byte [rbx + MI_MI_SIZE]
    movzx r15d, byte [rbx + MI_TX_SIZE]
    cmp dword [rbp + LS_PL], 0
    je .t1
    xor r15d, r15d
    cmp r14d, BLOCK_8X8
    jb .t1
    lea rcx, [vt_uv_bsize]
    movzx ecx, byte [rcx + r14]
    lea rdx, [vt_max_tx]
    movzx ecx, byte [rdx + rcx]
    movzx r15d, byte [rbx + MI_TX_SIZE]
    cmp r15d, ecx
    cmova r15d, ecx
.t1:
    ; r15 = txSz; sbSize
    mov r9d, r14d
    cmp dword [rbp + LS_SUB], 0
    je .t2
    cmp r9d, BLOCK_16X16
    jae .t2
    mov r9d, BLOCK_16X16
.t2:
    ; blockEdge
    xor r10d, r10d
    cmp dword [rbp + LS_PASS], 0
    jne .t3
    lea rcx, [vt_n8w]
    movzx ecx, byte [rcx + r9]
    shl ecx, 3
    dec ecx
    test [rbp + LS_X], ecx
    jmp .t4
.t3:
    lea rcx, [vt_n8h]
    movzx ecx, byte [rcx + r9]
    shl ecx, 3
    dec ecx
    test [rbp + LS_Y], ecx
.t4:
    setz r10b                           ; blockEdge
    ; txEdge
    xor r11d, r11d
    cmp dword [rbp + LS_PASS], 1
    jne .t5
    cmp dword [rbp + LS_SUBX], 0
    je .t5
    test byte [V + V_MI_COLS], 1
    jz .t5
    test byte [rbp + LS_EDGE], 1
    jz .t5
    mov eax, [rbp + LS_X]
    add eax, 8
    cmp eax, r12d
    jge .t6                             ; txEdge = 0
.t5:
    mov ecx, r15d
    mov eax, 1
    shl eax, cl
    dec eax
    test [rbp + LS_EDGE], eax
    setz r11b
.t6:
    test r10d, r10d
    jnz .apply
    test r11d, r11d
    jz .gnext
    cmp byte [rbx + MI_REF], 0
    jle .apply                          ; intra
    cmp byte [rbx + MI_SKIP], 0
    jne .gnext
.apply:
    ; dimensione del filtro
    mov r8d, r15d
    cmp r8d, TX_16X16
    jbe .f1
    mov r8d, TX_16X16
.f1:
    test r15d, r15d
    jnz .f2
    test byte [rbp + LS_EDGE], 7
    jnz .f2
    mov r8d, TX_8X8
.f2:
    cmp r8d, TX_16X16
    jne .f4
    cmp dword [rbp + LS_PASS], 0
    jne .f3
    cmp dword [rbp + LS_SUBX], 0
    je .f4
    mov eax, [rbp + LS_X]
    shr eax, 3
    inc eax
    cmp eax, [V + V_MI_COLS]
    jne .f4
    mov r8d, TX_8X8
    jmp .f4
.f3:
    cmp dword [rbp + LS_SUBY], 0
    je .f4
    mov eax, [rbp + LS_Y]
    shr eax, 3
    inc eax
    cmp eax, [V + V_MI_ROWS]
    jne .f4
    mov r8d, TX_8X8
.f4:
    ; livello
    movzx eax, byte [rbx + MI_Y_MODE]
    xor ecx, ecx
    cmp eax, NEARESTMV
    je .l1
    cmp eax, NEARMV
    je .l1
    cmp eax, NEWMV
    jne .l2
.l1:
    mov ecx, 1
.l2:
    movzx eax, byte [rbx + MI_SEG_ID]
    shl eax, 3
    movsx edx, byte [rbx + MI_REF]
    lea eax, [rax + rdx * 2]
    add eax, ecx
    mov eax, [V + V_LVL + rax * 4]      ; lvl
    test eax, eax
    jz .gnext
    ; shift, limit, blimit, thresh
    mov ecx, [V + V_LF_SHARP]
    xor edx, edx
    cmp ecx, 0
    je .l3
    mov edx, 1
    cmp ecx, 4
    jle .l3
    mov edx, 2
.l3:
    mov r9d, eax
    mov ecx, edx
    shr r9d, cl                         ; lvl >> shift
    mov ecx, [V + V_LF_SHARP]
    test ecx, ecx
    jz .l4
    mov edx, 9
    sub edx, ecx
    cmp r9d, edx
    cmova r9d, edx
.l4:
    cmp r9d, 1
    jge .l5
    mov r9d, 1
.l5:
    lea edx, [rax * 2 + 4]
    add edx, r9d
    mov [rsp], edx                      ; blimit
    shr eax, 4
    mov [rsp + 8], eax                  ; thresh
    ; p
    mov eax, [rbp + LS_Y]
    mov ecx, [rbp + LS_SUBY]
    shr eax, cl
    imul rax, [rbp + LS_STR]
    mov rdi, [rbp + LS_BASE]
    add rdi, rax
    mov eax, [rbp + LS_X]
    mov ecx, [rbp + LS_SUBX]
    shr eax, cl
    add rdi, rax
    mov ecx, [rbp + LS_CNT]
    mov esi, 1
    mov edx, [rbp + LS_STR]
    cmp dword [rbp + LS_PASS], 0
    je .call
    xchg esi, edx
.call:
    call lf_edge
.gnext:
    add dword [rbp + LS_I0], 8
    mov eax, [rbp + LS_I0]
    cmp eax, [rbp + LS_ELEN]
    jb .grp
    inc dword [rbp + LS_EDGE]
    mov eax, 16
    mov ecx, [rbp + LS_SUB]
    shr eax, cl
    cmp [rbp + LS_EDGE], eax
    jb .edge
    add rsp, LS_FR + 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; loop_filter: tutto il fotogramma, superblocco per superblocco
global loop_filter
loop_filter:
    push rbx
    push r12
    push r13
    push r14
    push r15
    call lf_init
    xor r12d, r12d                      ; riga
.r:
    cmp r12d, [V + V_MI_ROWS]
    jge .ret
    xor r13d, r13d                      ; colonna
.c:
    cmp r13d, [V + V_MI_COLS]
    jge .rn
    xor r14d, r14d                      ; piano
.p:
    xor r15d, r15d                      ; passata
.ps:
    mov edi, r14d
    mov esi, r15d
    mov edx, r12d
    mov ecx, r13d
    call lf_sb
    inc r15d
    cmp r15d, 2
    jb .ps
    inc r14d
    cmp r14d, 3
    jb .p
    add r13d, 8
    jmp .c
.rn:
    add r12d, 8
    jmp .r
.ret:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; =============================================================================
;  Coefficienti (specifica 6.4.24, 9.3)
; =============================================================================
section .rodata
align 8
vt_scans:   dq vt_scan0_0, vt_scan0_1, vt_scan0_2, vt_scan1_0, vt_scan1_1, vt_scan1_2
            dq vt_scan2_0, vt_scan2_1, vt_scan2_2, vt_scan3_0, vt_scan3_0, vt_scan3_0
vt_nbs:     dq vt_nb0_0, vt_nb0_1, vt_nb0_2, vt_nb1_0, vt_nb1_1, vt_nb1_2
            dq vt_nb2_0, vt_nb2_1, vt_nb2_2, vt_nb3_0, vt_nb3_0, vt_nb3_0
section .text

; tokens: edi = piano, esi = x, edx = y, ecx = txSz, r8d = blockIdx -> eax = eob
;   (coefficienti dequantizzati in V.coef, tipo di trasformata in V.tx_type)
TK_SEGEOB equ 0
TK_CHECK  equ 4
TK_DQS    equ 8
TK_QDC    equ 12
TK_QAC    equ 16
TK_TC     equ 24
TK_COEF   equ 32
TK_CM     equ 40
TK_CT     equ 48
TK_PROBS  equ 56
TK_P      equ 64
TK_BAND   equ 72
TK_PLANE  equ 80
TK_TX     equ 84
TK_FR     equ 104
global tokens
tokens:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, TK_FR
    mov [rsp + TK_PLANE], edi
    mov [rsp + TK_TX], ecx
    mov r9d, esi                        ; x
    mov r10d, edx                       ; y
    ; tipo di trasformata
    xor eax, eax                        ; DCT_DCT
    test edi, edi
    jnz .tt
    cmp ecx, TX_32X32
    je .tt
    cmp ecx, TX_4X4
    jne .tt8
    cmp dword [V + V_LOSSLESS], 0
    jne .tt
    cmp dword [V + V_IS_INTER], 0
    jne .tt
    mov edx, [V + V_Y_MODE]
    cmp dword [V + V_MI_SIZE], BLOCK_8X8
    jae .tt1
    movzx edx, byte [V + V_SUB_MODES + r8]
    jmp .tt1
.tt8:
    mov edx, [V + V_Y_MODE]
.tt1:
    lea rax, [vt_mode2txfm]
    movzx eax, byte [rax + rdx]
.tt:
    mov [V + V_TX_TYPE], eax
    ; tipo di scansione: 1 se DCT_ADST, 2 se ADST_DCT, altrimenti 0
    xor edx, edx
    cmp eax, DCT_ADST
    jne .sk1
    mov edx, 1
.sk1:
    cmp eax, ADST_DCT
    jne .sk2
    mov edx, 2
.sk2:
    lea eax, [rcx * 2 + rcx]
    add eax, edx
    lea rdx, [vt_scans]
    mov r12, [rdx + rax * 8]            ; r12 = scansione (int16)
    lea rdx, [vt_nbs]
    mov r13, [rdx + rax * 8]            ; r13 = vicini (2 x int16)
    lea rax, [vt_band4]
    lea rdx, [vt_band8]
    test ecx, ecx
    cmovnz rax, rdx
    mov [rsp + TK_BAND], rax
    mov eax, 16
    shl eax, cl
    shl eax, cl
    mov [rsp + TK_SEGEOB], eax
    xor eax, eax
    cmp ecx, TX_32X32
    sete al
    mov [rsp + TK_DQS], eax
    ; quantizzatori del segmento
    mov eax, [V + V_SEGMENT_ID]
    lea rdx, [V + V_YQ + rax * 8]
    test edi, edi
    jz .q1
    lea rdx, [V + V_UVQ + rax * 8]
.q1:
    mov eax, [rdx]
    mov [rsp + TK_QDC], eax
    mov eax, [rdx + 4]
    mov [rsp + TK_QAC], eax
    ; probabilita' e conteggi per [txSz][piano > 0][is_inter]
    xor eax, eax
    test edi, edi
    setnz al
    lea eax, [rcx * 2 + rax]
    add eax, eax
    add eax, [V + V_IS_INTER]           ; (tx*2 + ptype)*2 + ref
    imul edx, eax, 108                  ; 6*6*3 byte
    lea rdx, [V + V_FC + FC_COEF + rdx]
    mov [rsp + TK_PROBS], rdx
    imul edx, eax, 6 * 6 * 4 * 4
    lea rdx, [V + V_CNT + CN_TOKEN + rdx]
    mov [rsp + TK_CT], rdx
    imul edx, eax, 6 * 6 * 2 * 4
    lea rdx, [V + V_CNT + CN_MORE_COEFS + rdx]
    mov [rsp + TK_CM], rdx
    mov rax, [V + V_TOKEN_CACHE]
    mov [rsp + TK_TC], rax
    mov rax, [V + V_COEF]
    mov [rsp + TK_COEF], rax
    ; contesto iniziale: sopra e a sinistra
    xor eax, eax
    xor edx, edx
    test edi, edi
    jz .c0
    mov eax, [V + V_SUBX]
    mov edx, [V + V_SUBY]
.c0:
    mov r11d, eax                       ; sx
    mov ecx, eax
    mov eax, [V + V_MI_COLS]
    add eax, eax
    shr eax, cl                         ; maxX
    mov ecx, edx
    mov edx, [V + V_MI_ROWS]
    add edx, edx
    shr edx, cl                         ; maxY
    shr r9d, 2                          ; x4
    shr r10d, 2                         ; y4
    mov ecx, [rsp + TK_TX]
    mov r8d, 1
    shl r8d, cl                         ; numpts
    mov esi, edi
    imul esi, VP9_MAXMIC * 2
    lea rsi, [V + V_ABOVE_NZ + rsi]
    lea r14, [V + V_LEFT_NZ]
    imul edi, edi, 48
    add r14, rdi
    xor ebx, ebx                        ; above | left
    xor ebp, ebp
    xor ecx, ecx
.c1:
    lea edi, [r9 + rcx]
    cmp edi, eax
    jae .c2
    or bl, [rsi + rdi]
.c2:
    lea edi, [r10 + rcx]
    cmp edi, edx
    jae .c3
    and edi, 15
    or bpl, [r14 + rdi]
.c3:
    inc ecx
    cmp ecx, r8d
    jb .c1
    movzx ebx, bl
    movzx ebp, bpl
    add ebp, ebx                        ; ctx
    mov dword [rsp + TK_CHECK], 1
    xor ebx, ebx                        ; c
    mov r14, [rsp + TK_BAND]
.loop:
    cmp ebx, [rsp + TK_SEGEOB]
    jae .done
    movzx r15d, byte [r14 + rbx]        ; banda
    test ebx, ebx
    jz .l1
    mov rax, [rsp + TK_TC]
    movzx ecx, word [r13 + rbx * 4]
    movzx edx, word [r13 + rbx * 4 + 2]
    movzx ecx, byte [rax + rcx]
    movzx edx, byte [rax + rdx]
    lea ebp, [rcx + rdx + 1]
    shr ebp, 1
.l1:
    ; r15 = banda * 6 + ctx
    imul r15d, r15d, 6
    add r15d, ebp
    lea eax, [r15 * 2 + r15]
    mov rdx, [rsp + TK_PROBS]
    add rdx, rax
    mov [rsp + TK_P], rdx
    cmp dword [rsp + TK_CHECK], 0
    je .tok
    movzx esi, byte [rdx]
    lea rdi, [V + V_BD]
    call bd_read
    mov rdx, [rsp + TK_CM]
    lea ecx, [r15 * 2 + rax]
    inc dword [rdx + rcx * 4]
    test eax, eax
    jz .done
.tok:
    mov rdx, [rsp + TK_P]
    movzx esi, byte [rdx + 1]
    lea rdi, [V + V_BD]
    call bd_read
    mov rdx, [rsp + TK_CT]
    lea ecx, [r15 * 4]
    movzx r8d, word [r12 + rbx * 2]     ; pos
    test eax, eax
    jnz .nz
    inc dword [rdx + rcx * 4]           ; ZERO_TOKEN
    mov rax, [rsp + TK_TC]
    mov byte [rax + r8], 0
    mov dword [rsp + TK_CHECK], 0
    inc ebx
    jmp .loop
.nz:
    mov dword [rsp + TK_CHECK], 1
    push r8
    push rcx
    mov rdx, [rsp + TK_P + 16]
    movzx esi, byte [rdx + 2]
    lea rdi, [V + V_BD]
    call bd_read
    pop rcx
    pop r8
    mov rdx, [rsp + TK_CT]
    test eax, eax
    jnz .big
    inc dword [rdx + rcx * 4 + 4]       ; ONE_TOKEN
    mov rax, [rsp + TK_TC]
    mov byte [rax + r8], 1
    mov r9d, 1
    jmp .deq
.big:
    inc dword [rdx + rcx * 4 + 8]
    push r8
    push r8
    ; resto dell'albero dal nodo 4 con le probabilita' di pareto
    mov rdx, [rsp + TK_P + 16]
    movzx eax, byte [rdx + 2]
    lea rdx, [vt_pareto8]
    lea r9, [rdx + rax * 8]             ; pp
    mov r10d, 4                         ; nn
.tr:
    mov eax, r10d
    shr eax, 1
    movzx esi, byte [r9 + rax - 2]
    lea rdi, [V + V_BD]
    push r9
    push r10
    call bd_read
    pop r10
    pop r9
    add eax, r10d
    lea rdx, [vt_t_token]
    movsx r10d, byte [rdx + rax]
    test r10d, r10d
    jg .tr
    neg r10d                            ; token
    pop r8
    pop r8
    mov rax, [rsp + TK_TC]
    lea rdx, [vt_energy]
    movzx edx, byte [rdx + r10]
    mov [rax + r8], dl
    mov r9d, r10d                       ; coef = token (fino a FOUR_TOKEN)
    cmp r10d, 4
    jbe .deq
    ; categorie: base + bit extra
    push r8
    push r12
    push r13
    push r14
    lea rax, [vt_extra_bits]
    lea r10d, [r10 * 2 + r10]
    movzx r12d, byte [rax + r10]        ; cat
    movzx r13d, byte [rax + r10 + 1]    ; numExtra
    movzx r14d, byte [rax + r10 + 2]    ; coef
    imul r12d, r12d, 14
    lea rax, [vt_cat_probs]
    add r12, rax
.cat:
    test r13d, r13d
    jz .catd
    movzx esi, byte [r12]
    inc r12
    lea rdi, [V + V_BD]
    call bd_read
    dec r13d
    mov ecx, r13d
    shl eax, cl
    add r14d, eax
    jmp .cat
.catd:
    mov r9d, r14d
    pop r14
    pop r13
    pop r12
    pop r8
.deq:
    ; v = (coef * q) >> dqs, segno da un bit a 128
    mov eax, [rsp + TK_QAC]
    test ebx, ebx
    jnz .d1
    mov eax, [rsp + TK_QDC]
.d1:
    imul r9d, eax
    mov ecx, [rsp + TK_DQS]
    shr r9d, cl
    push r8
    push r9
    mov esi, 128
    lea rdi, [V + V_BD]
    call bd_read
    pop r9
    pop r8
    test eax, eax
    jz .d2
    neg r9d
.d2:
    mov rax, [rsp + TK_COEF]
    mov [rax + r8 * 4], r9d
    inc ebx
    jmp .loop
.done:
    mov eax, ebx
    add rsp, TK_FR
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
