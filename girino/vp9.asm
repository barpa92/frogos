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

; =============================================================================
;  Residuo di un blocco (specifica 6.4.21)
; =============================================================================
RS_PL    equ 0
RS_TX    equ 4
RS_STEP  equ 8
RS_W4    equ 12
RS_H4    equ 16
RS_BX    equ 20
RS_BY    equ 24
RS_MAXX  equ 28
RS_MAXY  equ 32
RS_X     equ 36
RS_Y     equ 40
RS_BLK   equ 44
RS_SX    equ 48
RS_SY    equ 52
RS_NZ    equ 56
RS_AN    equ 64
RS_LN    equ 72
RS_FR    equ 104                        ; 16 byte di argomenti in pila + variabili
global residual
residual:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, RS_FR + 8
    lea rbp, [rsp + 16]
    mov dword [rbp + RS_PL], 0
.plane:
    mov r12d, [rbp + RS_PL]
    ; txSz del piano
    mov eax, [V + V_TX_SIZE]
    mov r13d, [V + V_MI_SIZE]
    test r12d, r12d
    jz .t1
    xor eax, eax
    cmp r13d, BLOCK_8X8
    jb .t1
    lea rcx, [vt_uv_bsize]
    movzx ecx, byte [rcx + r13]
    lea rdx, [vt_max_tx]
    movzx ecx, byte [rdx + rcx]
    mov eax, [V + V_TX_SIZE]
    cmp eax, ecx
    cmova eax, ecx
.t1:
    mov [rbp + RS_TX], eax
    mov ecx, eax
    mov eax, 1
    shl eax, cl
    mov [rbp + RS_STEP], eax
    ; dimensione del blocco nel piano
    cmp r13d, BLOCK_8X8
    jae .b1
    mov r13d, BLOCK_8X8
.b1:
    test r12d, r12d
    jz .b2
    lea rcx, [vt_uv_bsize]
    movzx r13d, byte [rcx + r13]
.b2:
    lea rcx, [vt_n4w]
    movzx eax, byte [rcx + r13]
    mov [rbp + RS_W4], eax
    lea rcx, [vt_n4h]
    movzx eax, byte [rcx + r13]
    mov [rbp + RS_H4], eax
    xor eax, eax
    xor edx, edx
    test r12d, r12d
    jz .b3
    mov eax, [V + V_SUBX]
    mov edx, [V + V_SUBY]
.b3:
    mov [rbp + RS_SX], eax
    mov [rbp + RS_SY], edx
    mov ecx, eax
    mov eax, [V + V_MI_COL]
    shl eax, 3
    shr eax, cl
    mov [rbp + RS_BX], eax
    mov eax, [V + V_MI_COLS]
    shl eax, 3
    shr eax, cl
    mov [rbp + RS_MAXX], eax
    mov ecx, edx
    mov eax, [V + V_MI_ROW]
    shl eax, 3
    shr eax, cl
    mov [rbp + RS_BY], eax
    mov eax, [V + V_MI_ROWS]
    shl eax, 3
    shr eax, cl
    mov [rbp + RS_MAXY], eax
    mov eax, r12d
    imul eax, VP9_MAXMIC * 2
    lea rax, [V + V_ABOVE_NZ + rax]
    mov [rbp + RS_AN], rax
    imul eax, r12d, 48
    lea rax, [V + V_LEFT_NZ + rax]
    mov [rbp + RS_LN], rax
    ; predizione inter di tutto il blocco
    cmp dword [V + V_IS_INTER], 0
    je .tx
    cmp dword [V + V_MI_SIZE], BLOCK_8X8
    jae .pi8
    xor r14d, r14d                      ; y
.pi1:
    xor r15d, r15d                      ; x
.pi2:
    mov edi, r12d
    mov esi, [rbp + RS_BX]
    lea esi, [rsi + r15 * 4]
    mov edx, [rbp + RS_BY]
    lea edx, [rdx + r14 * 4]
    mov ecx, 4
    mov r8d, 4
    mov r9d, r14d
    imul r9d, [rbp + RS_W4]
    add r9d, r15d
    call predict_inter
    inc r15d
    cmp r15d, [rbp + RS_W4]
    jb .pi2
    inc r14d
    cmp r14d, [rbp + RS_H4]
    jb .pi1
    jmp .tx
.pi8:
    mov edi, r12d
    mov esi, [rbp + RS_BX]
    mov edx, [rbp + RS_BY]
    mov ecx, [rbp + RS_W4]
    shl ecx, 2
    mov r8d, [rbp + RS_H4]
    shl r8d, 2
    xor r9d, r9d
    call predict_inter
.tx:
    mov dword [rbp + RS_BLK], 0
    mov dword [rbp + RS_Y], 0
.ty:
    mov dword [rbp + RS_X], 0
.tx1:
    mov r14d, [rbp + RS_X]
    shl r14d, 2
    add r14d, [rbp + RS_BX]             ; sX
    mov r15d, [rbp + RS_Y]
    shl r15d, 2
    add r15d, [rbp + RS_BY]             ; sY
    mov dword [rbp + RS_NZ], 0
    cmp r14d, [rbp + RS_MAXX]
    jae .ctx
    cmp r15d, [rbp + RS_MAXY]
    jae .ctx
    cmp dword [V + V_IS_INTER], 0
    jne .coef
    ; predizione intra
    mov eax, [V + V_UV_MODE]
    test r12d, r12d
    jnz .m1
    mov eax, [V + V_Y_MODE]
    cmp dword [V + V_MI_SIZE], BLOCK_8X8
    jae .m1
    mov ecx, [rbp + RS_BLK]
    movzx eax, byte [V + V_SUB_MODES + rcx]
.m1:
    mov [rsp + 8], eax                  ; modo
    mov eax, [rbp + RS_TX]
    mov [rsp], eax                      ; txSz
    mov edi, r12d
    mov esi, r14d
    mov edx, r15d
    xor ecx, ecx
    cmp dword [V + V_AVAIL_L], 0
    setne cl
    cmp dword [rbp + RS_X], 0
    je .m2
    mov ecx, 1
.m2:
    xor r8d, r8d
    cmp dword [V + V_AVAIL_U], 0
    setne r8b
    cmp dword [rbp + RS_Y], 0
    je .m3
    mov r8d, 1
.m3:
    mov eax, [rbp + RS_X]
    add eax, [rbp + RS_STEP]
    xor r9d, r9d
    cmp eax, [rbp + RS_W4]
    setb r9b
    call predict_intra
.coef:
    cmp dword [V + V_SKIP], 0
    jne .ctx
    mov edi, r12d
    mov esi, r14d
    mov edx, r15d
    mov ecx, [rbp + RS_TX]
    mov r8d, [rbp + RS_BLK]
    call tokens
    test eax, eax
    jz .ctx
    mov dword [rbp + RS_NZ], 1
    inc dword [V + V_EOB_TOTAL]
    mov r8d, eax
    mov edi, r12d
    mov esi, r14d
    mov edx, r15d
    mov ecx, [rbp + RS_TX]
    call reconstruct
.ctx:
    ; contesti dei coefficienti sopra e a sinistra
    mov eax, [rbp + RS_NZ]
    mov ecx, [rbp + RS_STEP]
    mov rdi, [rbp + RS_AN]
    mov edx, r14d
    shr edx, 2
    add rdi, rdx
    rep stosb
    mov ecx, [rbp + RS_STEP]
    mov rdi, [rbp + RS_LN]
    mov edx, r15d
    shr edx, 2
    and edx, 15
    add rdi, rdx
    rep stosb
    inc dword [rbp + RS_BLK]
    mov eax, [rbp + RS_STEP]
    add [rbp + RS_X], eax
    mov eax, [rbp + RS_X]
    cmp eax, [rbp + RS_W4]
    jb .tx1
    mov eax, [rbp + RS_STEP]
    add [rbp + RS_Y], eax
    mov eax, [rbp + RS_Y]
    cmp eax, [rbp + RS_H4]
    jb .ty
    inc dword [rbp + RS_PL]
    cmp dword [rbp + RS_PL], 3
    jb .plane
    add rsp, RS_FR + 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; =============================================================================
;  Informazioni di modo (specifica 6.4.5 - 6.4.20)
; =============================================================================
; mi_ptr: eax = riga, ecx = colonna -> rax = &V.mi[riga][colonna]
mi_ptr:
    imul eax, [V + V_MI_STRIDE]
    add eax, ecx
    cdqe
    shl rax, 6
    add rax, [V + V_MI]
    ret
; mi_above / mi_left -> rax = blocco sopra / a sinistra, o 0
mi_above:
    xor eax, eax
    cmp dword [V + V_AVAIL_U], 0
    je .r
    mov eax, [V + V_MI_ROW]
    dec eax
    mov ecx, [V + V_MI_COL]
    jmp mi_ptr
.r:
    ret
mi_left:
    xor eax, eax
    cmp dword [V + V_AVAIL_L], 0
    je .r
    mov eax, [V + V_MI_ROW]
    mov ecx, [V + V_MI_COL]
    dec ecx
    jmp mi_ptr
.r:
    ret
; seg_active: ecx = caratteristica -> ZF = 0 se attiva (cambia eax)
seg_active:
    cmp dword [V + V_SEG_EN], 0
    je .r
    mov eax, [V + V_SEGMENT_ID]
    shl eax, 2
    add eax, ecx
    cmp dword [V + V_SEG_FEAT_EN + rax * 4], 0
.r:
    ret

; read_skip
read_skip:
    push rbx
    mov ecx, 3                          ; SEG_LVL_SKIP
    call seg_active
    jz .read
    mov dword [V + V_SKIP], 1
    pop rbx
    ret
.read:
    xor ebx, ebx
    call mi_above
    test rax, rax
    jz .r1
    movzx ebx, byte [rax + MI_SKIP]
.r1:
    call mi_left
    test rax, rax
    jz .r2
    movzx eax, byte [rax + MI_SKIP]
    add ebx, eax
.r2:
    movzx esi, byte [V + V_FC2 + FC2_SKIP + rbx]
    lea rdi, [V + V_BD]
    call bd_read
    mov [V + V_SKIP], eax
    lea eax, [rbx * 2 + rax]
    inc dword [V + V_CNT + CN_SKIP + rax * 4]
    pop rbx
    ret

; read_tx_size: edi = permesso di scegliere
read_tx_size:
    push rbx
    push r12
    push r13
    mov r12d, edi
    mov eax, [V + V_MI_SIZE]
    lea rcx, [vt_max_tx]
    movzx ebx, byte [rcx + rax]         ; maxTx
    test r12d, r12d
    jz .fixed
    cmp dword [V + V_TX_MODE], TX_MODE_SELECT
    jne .fixed
    cmp dword [V + V_MI_SIZE], BLOCK_8X8
    jb .fixed
    mov r12d, ebx                       ; above
    mov r13d, ebx                       ; left
    call mi_above
    mov r8, rax
    test rax, rax
    jz .a1
    cmp byte [rax + MI_SKIP], 0
    jne .a1
    movzx r12d, byte [rax + MI_TX_SIZE]
.a1:
    push r8
    call mi_left
    pop r8
    test rax, rax
    jz .l1
    cmp byte [rax + MI_SKIP], 0
    jne .l2
    movzx r13d, byte [rax + MI_TX_SIZE]
    jmp .l2
.l1:
    mov r13d, r12d                      ; !l: left = above
.l2:
    test r8, r8
    jnz .l3
    mov r12d, r13d                      ; !a: above = left
.l3:
    add r12d, r13d
    xor r13d, r13d
    cmp r12d, ebx
    seta r13b                           ; ctx
    lea rsi, [vt_t_tx8]
    lea rax, [vt_t_tx16]
    cmp ebx, TX_16X16
    cmove rsi, rax
    lea rax, [vt_t_tx32]
    cmp ebx, TX_32X32
    cmove rsi, rax
    lea eax, [rbx * 2 + r13]
    lea eax, [rax * 2 + rax]
    lea rdx, [V + V_FC2 + FC2_TX + rax]
    lea rdi, [V + V_BD]
    call bd_tree
    mov [V + V_TX_SIZE], eax
    lea ecx, [rbx * 2 + r13]
    lea ecx, [rax + rcx * 4]
    inc dword [V + V_CNT + CN_TX_SIZE + rcx * 4]
    jmp .ret
.fixed:
    mov eax, [V + V_TX_MODE]
    lea rcx, [vt_txmode_max]
    movzx eax, byte [rcx + rax]
    cmp eax, ebx
    cmova eax, ebx
    mov [V + V_TX_SIZE], eax
.ret:
    pop r13
    pop r12
    pop rbx
    ret

; legge segment_id con l'albero
read_seg_tree:
    lea rdi, [V + V_BD]
    lea rsi, [vt_t_segment]
    lea rdx, [V + V_SEG_TREE]
    call bd_tree
    mov [V + V_SEGMENT_ID], eax
    ret

; intra_frame_mode_info: blocco di un fotogramma intra
global intra_frame_mode_info
intra_frame_mode_info:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov dword [V + V_SEGMENT_ID], 0
    cmp dword [V + V_SEG_EN], 0
    je .s1
    cmp dword [V + V_SEG_MAP], 0
    je .s1
    call read_seg_tree
.s1:
    call read_skip
    mov edi, 1
    call read_tx_size
    mov dword [V + V_REF_FRAME], 0
    mov dword [V + V_REF_FRAME + 4], -1
    mov dword [V + V_IS_INTER], 0
    call mi_above
    mov r14, rax                        ; a
    call mi_left
    mov r15, rax                        ; l
    cmp dword [V + V_MI_SIZE], BLOCK_8X8
    jb .sub
    xor eax, eax
    test r14, r14
    jz .y1
    movzx eax, byte [r14 + MI_SUB_MODES + 2]
.y1:
    xor ecx, ecx
    test r15, r15
    jz .y2
    movzx ecx, byte [r15 + MI_SUB_MODES + 1]
.y2:
    call .kfy
    mov [V + V_Y_MODE], eax
    imul eax, eax, 0x01010101
    mov [V + V_SUB_MODES], eax
    jmp .uv
.sub:
    mov eax, [V + V_MI_SIZE]
    lea rcx, [vt_n4w]
    movzx r12d, byte [rcx + rax]        ; w
    lea rcx, [vt_n4h]
    movzx r13d, byte [rcx + rax]        ; h
    xor ebx, ebx                        ; idy
.sy:
    xor ebp, ebp                        ; idx
.sx:
    ; am = idy ? sub_modes[idx] : (a ? a->sub_modes[2 + idx] : DC)
    test ebx, ebx
    jz .am1
    movzx eax, byte [V + V_SUB_MODES + rbp]
    jmp .am3
.am1:
    xor eax, eax
    test r14, r14
    jz .am3
    movzx eax, byte [r14 + MI_SUB_MODES + 2 + rbp]
.am3:
    ; lm = idx ? sub_modes[idy * 2] : (l ? l->sub_modes[1 + idy * 2] : DC)
    test ebp, ebp
    jz .lm1
    movzx ecx, byte [V + V_SUB_MODES + rbx * 2]
    jmp .lm3
.lm1:
    xor ecx, ecx
    test r15, r15
    jz .lm3
    movzx ecx, byte [r15 + MI_SUB_MODES + 1 + rbx * 2]
.lm3:
    call .kfy
    mov [V + V_Y_MODE], eax
    ; riempie sub_modes[(idy + y2) * 2 + idx + x2]
    xor r8d, r8d
.f1:
    xor r9d, r9d
.f2:
    lea ecx, [rbx + r8]
    lea ecx, [rcx * 2 + rbp]
    add ecx, r9d
    mov [V + V_SUB_MODES + rcx], al
    inc r9d
    cmp r9d, r12d
    jb .f2
    inc r8d
    cmp r8d, r13d
    jb .f1
    add ebp, r12d
    cmp ebp, 2
    jb .sx
    add ebx, r13d
    cmp ebx, 2
    jb .sy
.uv:
    mov eax, [V + V_Y_MODE]
    imul eax, eax, 9
    lea rdx, [vt_kf_uv_mode]
    add rdx, rax
    lea rdi, [V + V_BD]
    lea rsi, [vt_t_intra]
    call bd_tree
    mov [V + V_UV_MODE], eax
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.kfy:                                   ; eax = sopra, ecx = sinistra -> eax = modo
    imul eax, eax, 90
    imul ecx, ecx, 9
    add eax, ecx
    lea rdx, [vt_kf_y_mode]
    add rdx, rax
    lea rdi, [V + V_BD]
    lea rsi, [vt_t_intra]
    jmp bd_tree

; inter_segment_id
inter_segment_id:
    push rbx
    push r12
    push r13
    cmp dword [V + V_SEG_EN], 0
    jne .en
    mov dword [V + V_SEGMENT_ID], 0
    jmp .ret
.en:
    ; predetto: minimo di prev_seg sul blocco visibile
    mov eax, [V + V_MI_SIZE]
    lea rcx, [vt_n8w]
    movzx r8d, byte [rcx + rax]
    lea rcx, [vt_n8h]
    movzx r9d, byte [rcx + rax]
    mov eax, [V + V_MI_COLS]
    sub eax, [V + V_MI_COL]
    cmp r8d, eax
    cmova r8d, eax                      ; xm
    mov eax, [V + V_MI_ROWS]
    sub eax, [V + V_MI_ROW]
    cmp r9d, eax
    cmova r9d, eax                      ; ym
    mov ebx, 7
    mov eax, [V + V_MI_ROW]
    imul eax, [V + V_MI_STRIDE]
    add eax, [V + V_MI_COL]
    mov rsi, [V + V_PREV_SEG]
    add rsi, rax
    xor ecx, ecx
.py:
    xor edx, edx
.px:
    movzx eax, byte [rsi + rdx]
    cmp eax, ebx
    cmovb ebx, eax
    inc edx
    cmp edx, r8d
    jb .px
    movsxd rax, dword [V + V_MI_STRIDE]
    add rsi, rax
    inc ecx
    cmp ecx, r9d
    jb .py
    cmp dword [V + V_SEG_MAP], 0
    jne .map
    mov [V + V_SEGMENT_ID], ebx
    jmp .ret
.map:
    cmp dword [V + V_SEG_TEMPORAL], 0
    jne .temp
    call read_seg_tree
    jmp .ret
.temp:
    mov eax, [V + V_MI_ROW]
    and eax, 7
    movzx ecx, byte [V + V_LEFT_SEG + rax]
    mov eax, [V + V_MI_COL]
    movzx eax, byte [V + V_ABOVE_SEG + rax]
    add eax, ecx
    movzx esi, byte [V + V_SEG_PRED + rax]
    lea rdi, [V + V_BD]
    call bd_read
    mov r12d, eax                       ; seg_id_predicted
    test eax, eax
    jz .t1
    mov [V + V_SEGMENT_ID], ebx
    jmp .t2
.t1:
    call read_seg_tree
.t2:
    mov eax, [V + V_MI_SIZE]
    lea rcx, [vt_n8w]
    movzx ecx, byte [rcx + rax]
    mov edx, [V + V_MI_COL]
    lea rdi, [V + V_ABOVE_SEG + rdx]
    mov eax, r12d
    rep stosb
    mov eax, [V + V_MI_SIZE]
    lea rcx, [vt_n8h]
    movzx ecx, byte [rcx + rax]
    mov edx, [V + V_MI_ROW]
.t3:
    mov eax, edx
    and eax, 7
    mov [V + V_LEFT_SEG + rax], r12b
    inc edx
    dec ecx
    jnz .t3
.ret:
    pop r13
    pop r12
    pop rbx
    ret

; intra_block_mode_info: blocco intra in un fotogramma inter
intra_block_mode_info:
    push rbx
    push rbp
    push r12
    push r13
    sub rsp, 8
    mov dword [V + V_REF_FRAME], 0
    mov dword [V + V_REF_FRAME + 4], -1
    mov eax, [V + V_MI_SIZE]
    cmp eax, BLOCK_8X8
    jb .sub
    lea rcx, [vt_size_group]
    movzx ebx, byte [rcx + rax]         ; ctx
    call .ym
    mov [V + V_Y_MODE], eax
    imul eax, eax, 0x01010101
    mov [V + V_SUB_MODES], eax
    jmp .uv
.sub:
    lea rcx, [vt_n4w]
    movzx r12d, byte [rcx + rax]
    lea rcx, [vt_n4h]
    movzx r13d, byte [rcx + rax]
    xor ebp, ebp                        ; idy
.sy:
    xor r8d, r8d                        ; idx
.sx:
    push r8
    push r8
    xor ebx, ebx
    call .ym
    pop r8
    pop r8
    mov [V + V_Y_MODE], eax
    xor r9d, r9d
.f1:
    xor r10d, r10d
.f2:
    lea ecx, [rbp + r9]
    lea ecx, [rcx * 2 + r8]
    add ecx, r10d
    mov [V + V_SUB_MODES + rcx], al
    inc r10d
    cmp r10d, r12d
    jb .f2
    inc r9d
    cmp r9d, r13d
    jb .f1
    add r8d, r12d
    cmp r8d, 2
    jb .sx
    add ebp, r13d
    cmp ebp, 2
    jb .sy
.uv:
    mov ebx, [V + V_Y_MODE]
    imul eax, ebx, 9
    lea rdx, [V + V_FC + FC_UV_MODE + rax]
    lea rdi, [V + V_BD]
    lea rsi, [vt_t_intra]
    call bd_tree
    mov [V + V_UV_MODE], eax
    imul ecx, ebx, 10
    add ecx, eax
    inc dword [V + V_CNT + CN_UV_MODE + rcx * 4]
    add rsp, 8
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.ym:                                    ; ebx = ctx -> eax = modo (e conteggio)
    imul eax, ebx, 9
    lea rdx, [V + V_FC + FC_Y_MODE + rax]
    lea rdi, [V + V_BD]
    lea rsi, [vt_t_intra]
    call bd_tree
    imul ecx, ebx, 10
    add ecx, eax
    inc dword [V + V_CNT + CN_INTRA_MODE + rcx * 4]
    ret

; stato di un vicino per le tabelle dei contesti: 0 assente, 1 + ref0 * 5 + ref1 + 1
; -> eax = stato sopra * 21 + stato a sinistra
ref_ctx_index:
    xor eax, eax
    cmp dword [V + V_AVAIL_U], 0
    je .a
    imul eax, [V + V_ABOVE_REF], 5
    add eax, [V + V_ABOVE_REF + 4]
    add eax, 2
.a:
    imul eax, eax, 21
    cmp dword [V + V_AVAIL_L], 0
    je .l
    imul ecx, [V + V_LEFT_REF], 5
    add ecx, [V + V_LEFT_REF + 4]
    lea eax, [rax + rcx + 2]
.l:
    ret
; indice della configurazione dei segni (sign_bias[1..3]) * 441
sign_index:
    mov ecx, [V + V_SIGN_BIAS + 4]
    mov edx, [V + V_SIGN_BIAS + 8]
    lea ecx, [rcx + rdx * 2]
    mov edx, [V + V_SIGN_BIAS + 12]
    lea ecx, [rcx + rdx * 4]
    imul ecx, ecx, 441
    ret

; read_ref_frames
read_ref_frames:
    push rbx
    push r12
    push r13
    mov ecx, 2                          ; SEG_LVL_REF_FRAME
    call seg_active
    jz .read
    mov eax, [V + V_SEGMENT_ID]
    shl eax, 4
    mov eax, [V + V_SEG_FEAT + rax + 8]
    mov [V + V_REF_FRAME], eax
    mov dword [V + V_REF_FRAME + 4], -1
    jmp .ret
.read:
    call ref_ctx_index
    mov r12d, eax                       ; indice dei contesti
    mov ebx, [V + V_REF_MODE]           ; comp_mode
    cmp ebx, 2                          ; REFERENCE_MODE_SELECT
    jne .c1
    call sign_index
    lea eax, [r12 + rcx]
    lea rdx, [vt_ctx_cm]
    movzx r13d, byte [rdx + rax]
    movzx esi, byte [V + V_FC + FC_COMP_MODE + r13]
    lea rdi, [V + V_BD]
    call bd_read
    mov ebx, eax
    lea eax, [r13 * 2 + rax]
    inc dword [V + V_CNT + CN_COMP_MODE + rax * 4]
.c1:
    cmp ebx, 1                          ; COMPOUND_REFERENCE
    jne .single
    call sign_index
    lea eax, [r12 + rcx]
    lea rdx, [vt_ctx_cr]
    movzx r13d, byte [rdx + rax]
    movzx esi, byte [V + V_FC + FC_COMP_REF + r13]
    lea rdi, [V + V_BD]
    call bd_read
    lea ecx, [r13 * 2 + rax]
    inc dword [V + V_CNT + CN_COMP_REF + rcx * 4]
    mov ecx, [V + V_COMP_FIXED]
    mov edx, [V + V_SIGN_BIAS + rcx * 4]   ; idx
    mov [V + V_REF_FRAME + rdx * 4], ecx
    xor edx, 1
    mov eax, [V + V_COMP_VAR + rax * 4]
    mov [V + V_REF_FRAME + rdx * 4], eax
    jmp .ret
.single:
    lea rdx, [vt_ctx_p1]
    movzx r13d, byte [rdx + r12]
    movzx esi, byte [V + V_FC + FC_SINGLE_REF + r13 * 2]
    lea rdi, [V + V_BD]
    call bd_read
    lea ecx, [r13 * 4 + rax]            ; [ctx][0][bit]
    inc dword [V + V_CNT + CN_SINGLE_REF + rcx * 4]
    mov ebx, 1                          ; LAST_FRAME
    test eax, eax
    jz .s1
    lea rdx, [vt_ctx_p2]
    movzx r13d, byte [rdx + r12]
    movzx esi, byte [V + V_FC + FC_SINGLE_REF + r13 * 2 + 1]
    lea rdi, [V + V_BD]
    call bd_read
    lea ecx, [r13 * 4 + rax + 2]        ; [ctx][1][bit]
    inc dword [V + V_CNT + CN_SINGLE_REF + rcx * 4]
    lea ebx, [rax + 2]                  ; GOLDEN o ALTREF
.s1:
    mov [V + V_REF_FRAME], ebx
    mov dword [V + V_REF_FRAME + 4], -1
.ret:
    pop r13
    pop r12
    pop rbx
    ret

; --- predizione dei vettori (6.5) ---
; clamp_row: eax = valore, ecx = bordo -> eax
clamp_row:
    push rbx
    mov edx, [V + V_MI_SIZE]
    lea rbx, [vt_n8h]
    movzx edx, byte [rbx + rdx]
    mov ebx, [V + V_MI_ROWS]
    sub ebx, edx
    sub ebx, [V + V_MI_ROW]
    shl ebx, 6
    add ebx, ecx                        ; massimo
    mov edx, [V + V_MI_ROW]
    shl edx, 6
    neg edx
    sub edx, ecx                        ; minimo
    cmp eax, edx
    cmovl eax, edx
    cmp eax, ebx
    cmovg eax, ebx
    pop rbx
    ret
clamp_col:
    push rbx
    mov edx, [V + V_MI_SIZE]
    lea rbx, [vt_n8w]
    movzx edx, byte [rbx + rdx]
    mov ebx, [V + V_MI_COLS]
    sub ebx, edx
    sub ebx, [V + V_MI_COL]
    shl ebx, 6
    add ebx, ecx
    mov edx, [V + V_MI_COL]
    shl edx, 6
    neg edx
    sub edx, ecx
    cmp eax, edx
    cmovl eax, edx
    cmp eax, ebx
    cmovg eax, ebx
    pop rbx
    ret
; add_ref: eax = riga, edx = colonna (cambia ecx)
add_ref:
    mov ecx, [V + V_REF_COUNT]
    cmp ecx, 2
    jae .r
    test ecx, ecx
    jz .add
    cmp eax, [V + V_REF_LIST]
    jne .add
    cmp edx, [V + V_REF_LIST + 4]
    je .r
.add:
    mov [V + V_REF_LIST + rcx * 8], eax
    mov [V + V_REF_LIST + rcx * 8 + 4], edx
    inc dword [V + V_REF_COUNT]
.r:
    ret
; add_same: rsi = blocco, edi = riferimento
add_same:
    movsx eax, byte [rsi + MI_REF]
    cmp eax, edi
    jne .j1
    movsx eax, word [rsi + MI_MV + 12]
    movsx edx, word [rsi + MI_MV + 14]
    jmp add_ref
.j1:
    movsx eax, byte [rsi + MI_REF + 1]
    cmp eax, edi
    jne .r
    movsx eax, word [rsi + MI_MV + 16 + 12]
    movsx edx, word [rsi + MI_MV + 16 + 14]
    jmp add_ref
.r:
    ret
; add_diff: rsi = blocco, edi = riferimento (cambia rax, rcx, rdx, r8, r9, r10)
add_diff:
    movsx r8d, byte [rsi + MI_REF]
    movsx r9d, byte [rsi + MI_REF + 1]
    mov eax, [rsi + MI_MV + 12]
    xor r10d, r10d
    cmp eax, [rsi + MI_MV + 16 + 12]
    sete r10b                           ; stessi vettori
    test r8d, r8d
    jle .s
    cmp r8d, edi
    je .s
    movsx eax, word [rsi + MI_MV + 12]
    movsx edx, word [rsi + MI_MV + 14]
    mov ecx, [V + V_SIGN_BIAS + r8 * 4]
    cmp ecx, [V + V_SIGN_BIAS + rdi * 4]
    je .a1
    neg eax
    neg edx
.a1:
    call add_ref
.s:
    test r9d, r9d
    jle .r
    cmp r9d, edi
    je .r
    test r10d, r10d
    jnz .r
    movsx eax, word [rsi + MI_MV + 16 + 12]
    movsx edx, word [rsi + MI_MV + 16 + 14]
    mov ecx, [V + V_SIGN_BIAS + r9 * 4]
    cmp ecx, [V + V_SIGN_BIAS + rdi * 4]
    je .a2
    neg eax
    neg edx
.a2:
    jmp add_ref
.r:
    ret

; find_mv_refs: edi = riferimento, esi = sottoblocco (-1 = tutto il blocco)
FM_CAND  equ 0                          ; 8 puntatori
FM_REF   equ 64
FM_BLK   equ 68
FM_DIFF  equ 72
FM_CNT   equ 76
FM_FR    equ 88
global find_mv_refs
find_mv_refs:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, FM_FR
    mov [rsp + FM_REF], edi
    mov [rsp + FM_BLK], esi
    xor eax, eax
    mov [V + V_REF_COUNT], eax
    mov [rsp + FM_DIFF], eax
    mov [rsp + FM_CNT], eax
    mov [V + V_REF_LIST], rax
    mov [V + V_REF_LIST + 8], rax
    mov eax, [V + V_MI_SIZE]
    shl eax, 4
    lea r12, [vt_mv_ref_blocks]
    add r12, rax                        ; r12 = posizioni (riga, colonna) con segno
    xor ebx, ebx
.cand:
    movsx eax, byte [r12 + rbx * 2]
    add eax, [V + V_MI_ROW]
    movsx ecx, byte [r12 + rbx * 2 + 1]
    add ecx, [V + V_MI_COL]
    mov qword [rsp + FM_CAND + rbx * 8], 0
    test eax, eax
    js .cn
    cmp eax, [V + V_MI_ROWS]
    jge .cn
    cmp ecx, [V + V_COL_START]
    jl .cn
    cmp ecx, [V + V_COL_END]
    jge .cn
    call mi_ptr
    mov [rsp + FM_CAND + rbx * 8], rax
.cn:
    inc ebx
    cmp ebx, 8
    jb .cand
    ; i primi due: vettore del sottoblocco e contatore dei modi
    mov edi, [rsp + FM_REF]
    xor ebx, ebx
.f2:
    mov rsi, [rsp + FM_CAND + rbx * 8]
    test rsi, rsi
    jz .f2n
    mov dword [rsp + FM_DIFF], 1
    movzx eax, byte [rsi + MI_Y_MODE]
    lea rcx, [vt_mode_2_counter]
    movzx eax, byte [rcx + rax]
    add [rsp + FM_CNT], eax
    xor r13d, r13d                      ; j
.f2j:
    movsx eax, byte [rsi + MI_REF + r13]
    cmp eax, edi
    jne .f2jn
    mov eax, 3
    mov ecx, [rsp + FM_BLK]
    test ecx, ecx
    js .f2i
    xor edx, edx
    cmp byte [r12 + rbx * 2 + 1], 0
    sete dl
    lea ecx, [rcx * 2 + rdx]
    lea rdx, [vt_idx_n_col]
    movzx eax, byte [rdx + rcx]
.f2i:
    mov ecx, r13d
    shl ecx, 4
    lea rcx, [rcx + rax * 4]
    movsx eax, word [rsi + MI_MV + rcx]
    movsx edx, word [rsi + MI_MV + rcx + 2]
    call add_ref
    jmp .f2n
.f2jn:
    inc r13d
    cmp r13d, 2
    jb .f2j
.f2n:
    inc ebx
    cmp ebx, 2
    jb .f2
    ; gli altri vicini con lo stesso riferimento
.f3:
    mov rsi, [rsp + FM_CAND + rbx * 8]
    test rsi, rsi
    jz .f3n
    mov dword [rsp + FM_DIFF], 1
    call add_same
.f3n:
    inc ebx
    cmp ebx, 8
    jb .f3
    ; il blocco nello stesso posto del fotogramma precedente
    xor r14d, r14d
    cmp dword [V + V_USE_PREV_MVS], 0
    je .p1
    mov eax, [V + V_MI_ROW]
    imul eax, [V + V_MI_STRIDE]
    add eax, [V + V_MI_COL]
    cdqe
    shl rax, 6
    mov r14, [V + V_PREV_MI]
    add r14, rax
    mov rsi, r14
    call add_same
.p1:
    cmp dword [rsp + FM_DIFF], 0
    je .p2
    xor ebx, ebx
.f4:
    mov rsi, [rsp + FM_CAND + rbx * 8]
    test rsi, rsi
    jz .f4n
    call add_diff
.f4n:
    inc ebx
    cmp ebx, 8
    jb .f4
.p2:
    test r14, r14
    jz .p3
    mov rsi, r14
    call add_diff
.p3:
    mov eax, [rsp + FM_CNT]
    lea rcx, [vt_counter_to_ctx]
    movzx eax, byte [rcx + rax]
    mov [V + V_MODE_CTX + rdi * 4], eax
    xor ebx, ebx
.cl:
    mov eax, [V + V_REF_LIST + rbx * 8]
    mov ecx, 128                        ; MV_BORDER
    call clamp_row
    mov [V + V_REF_LIST + rbx * 8], eax
    mov eax, [V + V_REF_LIST + rbx * 8 + 4]
    mov ecx, 128
    call clamp_col
    mov [V + V_REF_LIST + rbx * 8 + 4], eax
    inc ebx
    cmp ebx, 2
    jb .cl
    add rsp, FM_FR
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; use_hp: eax = riga, edx = colonna -> eax = 1 se la precisione di 1/8 e' usabile (cambia ecx)
use_hp:
    mov ecx, eax
    neg ecx
    cmovs ecx, eax
    shr ecx, 3
    cmp ecx, 8
    jae .no
    mov ecx, edx
    neg ecx
    cmovs ecx, edx
    shr ecx, 3
    cmp ecx, 8
    jae .no
    mov eax, 1
    ret
.no:
    xor eax, eax
    ret

; find_best_ref_mvs: edi = lista
find_best_ref_mvs:
    push rbx
    push r12
    push r13
    mov r12d, edi
    xor ebx, ebx
.l:
    mov r8d, [V + V_REF_LIST + rbx * 8]
    mov r9d, [V + V_REF_LIST + rbx * 8 + 4]
    cmp dword [V + V_ALLOW_HP], 0
    je .round
    mov eax, r8d
    mov edx, r9d
    call use_hp
    test eax, eax
    jnz .cl
.round:
    ; numeri dispari verso lo zero
    test r8d, 1
    jz .r1
    mov eax, -1
    mov ecx, 1
    test r8d, r8d
    cmovs eax, ecx
    add r8d, eax
.r1:
    test r9d, 1
    jz .cl
    mov eax, -1
    mov ecx, 1
    test r9d, r9d
    cmovs eax, ecx
    add r9d, eax
.cl:
    mov eax, r8d
    mov ecx, (160 - 4) << 3
    push r9
    call clamp_row
    pop r9
    mov [V + V_REF_LIST + rbx * 8], eax
    mov eax, r9d
    mov ecx, (160 - 4) << 3
    call clamp_col
    mov [V + V_REF_LIST + rbx * 8 + 4], eax
    inc ebx
    cmp ebx, 2
    jb .l
    mov rax, [V + V_REF_LIST]
    mov [V + V_NEAREST + r12 * 8], rax
    mov [V + V_BEST + r12 * 8], rax
    mov rax, [V + V_REF_LIST + 8]
    mov [V + V_NEAR + r12 * 8], rax
    pop r13
    pop r12
    pop rbx
    ret

; append_sub8x8_mvs: edi = sottoblocco, esi = lista
append_sub8x8_mvs:
    push rbx
    push rbp
    push r12
    push r13
    sub rsp, 40                         ; sub[3] (qword) + appoggio
    mov r12d, edi
    mov r13d, esi
    mov edi, [V + V_REF_FRAME + rsi * 4]
    mov esi, r12d
    call find_mv_refs
    mov ebp, r13d
    shl ebp, 5                          ; block_mvs[lista]
    xor ebx, ebx                        ; dst
    test r12d, r12d
    jnz .b1
    mov rax, [V + V_REF_LIST]
    mov [rsp], rax
    mov rax, [V + V_REF_LIST + 8]
    mov [rsp + 8], rax
    mov ebx, 2
    jmp .tail
.b1:
    cmp r12d, 2
    ja .b3
    mov rax, [V + V_BLOCK_MVS + rbp]
    mov [rsp], rax
    mov ebx, 1
    jmp .tail
.b3:
    mov rax, [V + V_BLOCK_MVS + rbp + 16]
    mov [rsp], rax
    mov ebx, 1
    mov ecx, 1                          ; idx = 1, 0
.b4:
    cmp ebx, 2
    jae .tail
    mov rax, [V + V_BLOCK_MVS + rbp + rcx * 8]
    cmp rax, [rsp]
    je .b5
    mov [rsp + rbx * 8], rax
    inc ebx
.b5:
    dec ecx
    jns .b4
.tail:
    xor ecx, ecx
.t1:
    cmp ebx, 2
    jae .t3
    cmp ecx, 2
    jae .t2
    mov rax, [V + V_REF_LIST + rcx * 8]
    cmp rax, [rsp]
    je .t1n
    mov [rsp + rbx * 8], rax
    inc ebx
.t1n:
    inc ecx
    jmp .t1
.t2:
    mov qword [rsp + rbx * 8], 0
.t3:
    mov rax, [rsp]
    mov [V + V_NEAREST + r13 * 8], rax
    mov rax, [rsp + 8]
    mov [V + V_NEAR + r13 * 8], rax
    add rsp, 40
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; read_mv_component: edi = componente -> eax
read_mv_component:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    sub rsp, 16
    mov ebx, edi                        ; comp
    movzx esi, byte [V + V_FC + FC_MV_SIGN + rbx]
    lea rdi, [V + V_BD]
    call bd_read
    mov r14d, eax                       ; segno
    lea ecx, [rbx * 2 + rax]
    inc dword [V + V_CNT + CN_MV_SIGN + rcx * 4]
    imul eax, ebx, 10
    lea rdx, [V + V_FC + FC_MV_CLASS + rax]
    lea rdi, [V + V_BD]
    lea rsi, [vt_t_mv_class]
    call bd_tree
    mov ebp, eax                        ; classe
    imul ecx, ebx, 11
    add ecx, eax
    inc dword [V + V_CNT + CN_MV_CLASS + rcx * 4]
    test ebp, ebp
    jnz .big
    movzx esi, byte [V + V_FC + FC_MV_CLASS0_BIT + rbx]
    lea rdi, [V + V_BD]
    call bd_read
    mov r12d, eax                       ; b0
    lea ecx, [rbx * 2 + rax]
    inc dword [V + V_CNT + CN_MV_CLASS0_BIT + rcx * 4]
    lea eax, [rbx * 2 + r12]
    imul eax, eax, 3
    lea rdx, [V + V_FC + FC_MV_CLASS0_FR + rax]
    lea rdi, [V + V_BD]
    lea rsi, [vt_t_mv_fr]
    call bd_tree
    mov r13d, eax                       ; fr
    lea ecx, [rbx * 2 + r12]
    lea ecx, [rax + rcx * 4]
    inc dword [V + V_CNT + CN_MV_CLASS0_FR + rcx * 4]
    mov eax, 1
    cmp dword [V + V_USE_HP], 0
    je .h0
    movzx esi, byte [V + V_FC + FC_MV_CLASS0_HP + rbx]
    lea rdi, [V + V_BD]
    call bd_read
.h0:
    lea ecx, [rbx * 2 + rax]
    inc dword [V + V_CNT + CN_MV_CLASS0_HP + rcx * 4]
    ; mag = ((b0 << 3) | (fr << 1) | hp) + 1
    shl r12d, 3
    lea r12d, [r12 + r13 * 2]
    or r12d, eax
    lea eax, [r12 + 1]
    jmp .sign
.big:
    xor r12d, r12d                      ; d
    xor r13d, r13d                      ; i
.bits:
    cmp r13d, ebp
    jae .bd
    imul eax, ebx, 10
    add eax, r13d
    movzx esi, byte [V + V_FC + FC_MV_BITS + rax]
    lea rdi, [V + V_BD]
    call bd_read
    imul ecx, ebx, 10
    add ecx, r13d
    lea ecx, [rcx * 2 + rax]
    inc dword [V + V_CNT + CN_MV_BITS + rcx * 4]
    mov ecx, r13d
    shl eax, cl
    or r12d, eax
    inc r13d
    jmp .bits
.bd:
    imul eax, ebx, 3
    lea rdx, [V + V_FC + FC_MV_FR + rax]
    lea rdi, [V + V_BD]
    lea rsi, [vt_t_mv_fr]
    call bd_tree
    mov r13d, eax                       ; fr
    lea ecx, [rbx * 4 + rax]
    inc dword [V + V_CNT + CN_MV_FR + rcx * 4]
    mov eax, 1
    cmp dword [V + V_USE_HP], 0
    je .h1
    movzx esi, byte [V + V_FC + FC_MV_HP + rbx]
    lea rdi, [V + V_BD]
    call bd_read
.h1:
    lea ecx, [rbx * 2 + rax]
    inc dword [V + V_CNT + CN_MV_HP + rcx * 4]
    ; mag = (2 << (cls + 2)) + ((d << 3) | (fr << 1) | hp) + 1
    shl r12d, 3
    lea r12d, [r12 + r13 * 2]
    or r12d, eax
    mov ecx, ebp
    add ecx, 2
    mov eax, 2
    shl eax, cl
    lea eax, [rax + r12 + 1]
    jmp .sign
.sign:
    test r14d, r14d
    jz .ret
    neg eax
.ret:
    add rsp, 16
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; read_mv: edi = lista
read_mv:
    push rbx
    push r12
    push r13
    mov ebx, edi
    xor eax, eax
    cmp dword [V + V_ALLOW_HP], 0
    je .h
    mov eax, [V + V_BEST + rbx * 8]
    mov edx, [V + V_BEST + rbx * 8 + 4]
    call use_hp
.h:
    mov [V + V_USE_HP], eax
    lea rdi, [V + V_BD]
    lea rsi, [vt_t_mv_joint]
    lea rdx, [V + V_FC + FC_MV_JOINT]
    call bd_tree
    inc dword [V + V_CNT + CN_MV_JOINT + rax * 4]
    mov r13d, eax                       ; joint
    xor r12d, r12d                      ; d0
    cmp r13d, 2
    jb .c1
    xor edi, edi
    call read_mv_component
    mov r12d, eax
.c1:
    xor eax, eax                        ; d1
    test r13d, 1
    jz .c2
    mov edi, 1
    call read_mv_component
.c2:
    add eax, [V + V_BEST + rbx * 8 + 4]
    mov [V + V_MV + rbx * 8 + 4], eax
    add r12d, [V + V_BEST + rbx * 8]
    mov [V + V_MV + rbx * 8], r12d
    pop r13
    pop r12
    pop rbx
    ret

; assign_mv: edi = compound
assign_mv:
    push rbx
    push r12
    sub rsp, 8
    mov r12d, edi
    mov qword [V + V_MV + 8], 0
    xor ebx, ebx
.l:
    mov eax, [V + V_Y_MODE]
    cmp eax, NEWMV
    jne .a1
    mov edi, ebx
    call read_mv
    jmp .n
.a1:
    xor ecx, ecx
    cmp eax, NEARESTMV
    jne .a2
    mov rcx, [V + V_NEAREST + rbx * 8]
.a2:
    cmp eax, NEARMV
    jne .a3
    mov rcx, [V + V_NEAR + rbx * 8]
.a3:
    mov [V + V_MV + rbx * 8], rcx
.n:
    inc ebx
    cmp ebx, r12d
    jbe .l
    add rsp, 8
    pop r12
    pop rbx
    ret

; read_inter_mode -> eax = 0..3 (da sommare a NEARESTMV)
read_inter_mode:
    push rbx
    mov eax, [V + V_REF_FRAME]
    mov ebx, [V + V_MODE_CTX + rax * 4]
    imul eax, ebx, 3
    lea rdx, [V + V_FC + FC_INTER_MODE + rax]
    lea rdi, [V + V_BD]
    lea rsi, [vt_t_inter_mode]
    call bd_tree
    lea ecx, [rbx * 4 + rax]
    inc dword [V + V_CNT + CN_INTER_MODE + rcx * 4]
    pop rbx
    ret

; inter_block_mode_info
inter_block_mode_info:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    call read_ref_frames
    xor ebx, ebx
.r:
    mov edi, [V + V_REF_FRAME + rbx * 4]
    test edi, edi
    jle .rn
    mov esi, -1
    call find_mv_refs
    mov edi, ebx
    call find_best_ref_mvs
.rn:
    inc ebx
    cmp ebx, 2
    jb .r
    xor r15d, r15d
    cmp dword [V + V_REF_FRAME + 4], 0
    setg r15b                           ; compound
    mov ecx, 3                          ; SEG_LVL_SKIP
    call seg_active
    jz .m1
    mov dword [V + V_Y_MODE], ZEROMV
    jmp .m2
.m1:
    cmp dword [V + V_MI_SIZE], BLOCK_8X8
    jb .m2
    call read_inter_mode
    add eax, NEARESTMV
    mov [V + V_Y_MODE], eax
.m2:
    ; filtro di interpolazione
    mov eax, [V + V_INTERP_FILTER]
    cmp eax, SWITCHABLE
    jne .f9
    mov r12d, 3                         ; li
    cmp dword [V + V_LEFT_REF], 0
    jle .f1
    call mi_left
    test rax, rax
    jz .f1
    movzx r12d, byte [rax + MI_INTERP]
.f1:
    mov r13d, 3                         ; ai
    cmp dword [V + V_ABOVE_REF], 0
    jle .f2
    call mi_above
    test rax, rax
    jz .f2
    movzx r13d, byte [rax + MI_INTERP]
.f2:
    mov ebx, r12d                       ; li == ai -> li
    cmp r12d, r13d
    je .f3
    mov ebx, r13d
    cmp r12d, 3                         ; li == 3 (ai != 3) -> ai
    je .f3
    mov ebx, r12d
    cmp r13d, 3                         ; ai == 3 -> li
    je .f3
    mov ebx, 3
.f3:
    lea eax, [rbx * 2]
    lea rdx, [V + V_FC + FC_INTERP_FILTER + rax]
    lea rdi, [V + V_BD]
    lea rsi, [vt_t_interp]
    call bd_tree
    imul ecx, ebx, 3
    add ecx, eax
    inc dword [V + V_CNT + CN_INTERP_FILTER + rcx * 4]
.f9:
    mov [V + V_INTERP], eax
    ; vettori dei sottoblocchi
    xor eax, eax
    lea rdi, [V + V_BLOCK_MVS]
    mov ecx, 8
    rep stosq
    mov eax, [V + V_MI_SIZE]
    cmp eax, BLOCK_8X8
    jae .big
    lea rcx, [vt_n4w]
    movzx r12d, byte [rcx + rax]        ; w
    lea rcx, [vt_n4h]
    movzx r13d, byte [rcx + rax]        ; h
    xor ebp, ebp                        ; idy
.sy:
    xor r14d, r14d                      ; idx
.sx:
    call read_inter_mode
    add eax, NEARESTMV
    mov [V + V_Y_MODE], eax
    cmp eax, NEARMV
    ja .s1
    xor ebx, ebx
.s0:
    lea edi, [rbp * 2 + r14]
    mov esi, ebx
    call append_sub8x8_mvs
    inc ebx
    cmp ebx, r15d
    jbe .s0
.s1:
    mov edi, r15d
    call assign_mv
    ; block_mvs[rl][(idy + y2) * 2 + idx + x2] = mv[rl]
    xor r8d, r8d
.s2:
    xor r9d, r9d
.s3:
    lea ecx, [rbp + r8]
    lea ecx, [rcx * 2 + r14]
    add ecx, r9d
    mov rax, [V + V_MV]
    mov [V + V_BLOCK_MVS + rcx * 8], rax
    test r15d, r15d
    jz .s4
    mov rax, [V + V_MV + 8]
    mov [V + V_BLOCK_MVS + 32 + rcx * 8], rax
.s4:
    inc r9d
    cmp r9d, r12d
    jb .s3
    inc r8d
    cmp r8d, r13d
    jb .s2
    add r14d, r12d
    cmp r14d, 2
    jb .sx
    add ebp, r13d
    cmp ebp, 2
    jb .sy
    jmp .ret
.big:
    mov edi, r15d
    call assign_mv
    mov rax, [V + V_MV]
    xor ecx, ecx
.b1:
    mov [V + V_BLOCK_MVS + rcx * 8], rax
    inc ecx
    cmp ecx, 4
    jb .b1
    test r15d, r15d
    jz .ret
    mov rax, [V + V_MV + 8]
.b2:
    mov [V + V_BLOCK_MVS + rcx * 8], rax
    inc ecx
    cmp ecx, 8
    jb .b2
.ret:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; inter_frame_mode_info: blocco di un fotogramma inter
global inter_frame_mode_info
inter_frame_mode_info:
    push rbx
    push r12
    push r13
    call mi_above
    mov r12, rax
    call mi_left
    mov r13, rax
    ; riferimenti dei vicini
    xor eax, eax
    mov ecx, -1
    test r13, r13
    jz .l1
    movsx eax, byte [r13 + MI_REF]
    movsx ecx, byte [r13 + MI_REF + 1]
.l1:
    mov [V + V_LEFT_REF], eax
    mov [V + V_LEFT_REF + 4], ecx
    xor edx, edx
    test eax, eax
    setle dl
    mov [V + V_LEFT_INTRA], edx
    xor edx, edx
    cmp ecx, -1
    setle dl
    mov [V + V_LEFT_SINGLE], edx
    xor eax, eax
    mov ecx, -1
    test r12, r12
    jz .a1
    movsx eax, byte [r12 + MI_REF]
    movsx ecx, byte [r12 + MI_REF + 1]
.a1:
    mov [V + V_ABOVE_REF], eax
    mov [V + V_ABOVE_REF + 4], ecx
    xor edx, edx
    test eax, eax
    setle dl
    mov [V + V_ABOVE_INTRA], edx
    xor edx, edx
    cmp ecx, -1
    setle dl
    mov [V + V_ABOVE_SINGLE], edx
    call inter_segment_id
    call read_skip
    ; is_inter
    mov ecx, 2                          ; SEG_LVL_REF_FRAME
    call seg_active
    jz .i1
    mov eax, [V + V_SEGMENT_ID]
    shl eax, 4
    xor ecx, ecx
    cmp dword [V + V_SEG_FEAT + rax + 8], 0
    setne cl
    mov [V + V_IS_INTER], ecx
    jmp .i9
.i1:
    xor ebx, ebx                        ; ctx
    test r12, r12
    jz .i3
    test r13, r13
    jz .i2
    ; entrambi: (L && A) ? 3 : (L || A)
    mov eax, [V + V_LEFT_INTRA]
    mov ecx, [V + V_ABOVE_INTRA]
    mov ebx, eax
    or ebx, ecx
    and eax, ecx
    jz .i5
    mov ebx, 3
    jmp .i5
.i2:
    mov ebx, [V + V_ABOVE_INTRA]
    add ebx, ebx
    jmp .i5
.i3:
    test r13, r13
    jz .i5
    mov ebx, [V + V_LEFT_INTRA]
    add ebx, ebx
.i5:
    movzx esi, byte [V + V_FC + FC_IS_INTER + rbx]
    lea rdi, [V + V_BD]
    call bd_read
    mov [V + V_IS_INTER], eax
    lea ecx, [rbx * 2 + rax]
    inc dword [V + V_CNT + CN_IS_INTER + rcx * 4]
.i9:
    ; read_tx_size(!skip || !is_inter)
    xor edi, edi
    cmp dword [V + V_SKIP], 0
    sete dil
    cmp dword [V + V_IS_INTER], 0
    jne .t1
    mov edi, 1
.t1:
    call read_tx_size
    cmp dword [V + V_IS_INTER], 0
    je .intra
    call inter_block_mode_info
    jmp .ret
.intra:
    call intra_block_mode_info
.ret:
    pop r13
    pop r12
    pop rbx
    ret

; =============================================================================
;  Blocchi, partizioni, tile (specifica 6.4)
; =============================================================================
; decode_block: edi = riga, esi = colonna, edx = dimensione
global decode_block
decode_block:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 72                         ; MI temporaneo (64) + allineamento
    mov r12d, edi
    mov r13d, esi
    mov r14d, edx
    mov [V + V_MI_ROW], edi
    mov [V + V_MI_COL], esi
    mov [V + V_MI_SIZE], edx
    xor eax, eax
    test edi, edi
    setg al
    mov [V + V_AVAIL_U], eax
    xor eax, eax
    cmp esi, [V + V_COL_START]
    setg al
    mov [V + V_AVAIL_L], eax
    cmp dword [V + V_INTRA], 0
    je .inter
    call intra_frame_mode_info
    jmp .res
.inter:
    call inter_frame_mode_info
.res:
    mov dword [V + V_EOB_TOTAL], 0
    call residual
    cmp dword [V + V_IS_INTER], 0
    je .mi
    cmp r14d, BLOCK_8X8
    jb .mi
    cmp dword [V + V_EOB_TOTAL], 0
    jne .mi
    mov dword [V + V_SKIP], 1
.mi:
    ; MI del blocco
    mov rdi, rsp
    xor eax, eax
    mov ecx, 8
    rep stosq
    mov eax, [V + V_SKIP]
    mov [rsp + MI_SKIP], al
    mov eax, [V + V_TX_SIZE]
    mov [rsp + MI_TX_SIZE], al
    mov [rsp + MI_MI_SIZE], r14b
    mov eax, [V + V_Y_MODE]
    mov [rsp + MI_Y_MODE], al
    mov eax, [V + V_SEGMENT_ID]
    mov [rsp + MI_SEG_ID], al
    mov eax, [V + V_UV_MODE]
    mov [rsp + MI_UV_MODE], al
    mov eax, [V + V_REF_FRAME]
    mov [rsp + MI_REF], al
    mov eax, [V + V_REF_FRAME + 4]
    mov [rsp + MI_REF + 1], al
    cmp dword [V + V_IS_INTER], 0
    je .intra
    mov eax, [V + V_INTERP]
    mov [rsp + MI_INTERP], al
    xor ecx, ecx
.mv:
    mov eax, [V + V_BLOCK_MVS + rcx * 4]
    mov [rsp + MI_MV + rcx * 2], ax
    inc ecx
    cmp ecx, 16
    jb .mv
    jmp .store
.intra:
    mov eax, [V + V_SUB_MODES]
    mov [rsp + MI_SUB_MODES], eax
.store:
    lea rcx, [vt_n8w]
    movzx ebx, byte [rcx + r14]         ; bw
    lea rcx, [vt_n8h]
    movzx ebp, byte [rcx + r14]         ; bh
    mov eax, [V + V_MI_COLS]
    sub eax, r13d
    cmp ebx, eax
    cmova ebx, eax                      ; xm
    mov eax, [V + V_MI_ROWS]
    sub eax, r12d
    cmp ebp, eax
    cmova ebp, eax                      ; ym
    movdqu xmm0, [rsp]
    movdqu xmm1, [rsp + 16]
    movdqu xmm2, [rsp + 32]
    movdqu xmm3, [rsp + 48]
    mov r15d, [V + V_SEGMENT_ID]
    xor r8d, r8d                        ; y
.sy:
    lea eax, [r12 + r8]
    imul eax, [V + V_MI_STRIDE]
    add eax, r13d
    cdqe
    mov rsi, [V + V_CUR_SEG]
    add rsi, rax
    shl rax, 6
    add rax, [V + V_MI]
    xor ecx, ecx
.sx:
    movdqu [rax], xmm0
    movdqu [rax + 16], xmm1
    movdqu [rax + 32], xmm2
    movdqu [rax + 48], xmm3
    mov [rsi + rcx], r15b
    add rax, 64
    inc ecx
    cmp ecx, ebx
    jb .sx
    inc r8d
    cmp r8d, ebp
    jb .sy
    add rsp, 72
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; decode_partition: edi = riga, esi = colonna, edx = dimensione
global decode_partition
decode_partition:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    mov r12d, edi                       ; r
    mov r13d, esi                       ; c
    mov r14d, edx                       ; bsize
    cmp edi, [V + V_MI_ROWS]
    jge .ret
    cmp esi, [V + V_MI_COLS]
    jge .ret
    lea rax, [vt_n8w]
    movzx ebx, byte [rax + r14]         ; num8x8
    mov ebp, ebx
    shr ebp, 1                          ; half
    ; contesto: bit (3 - bsl) di sopra e sinistra
    lea rax, [vt_miwlog2]
    movzx r15d, byte [rax + r14]        ; bsl
    xor eax, eax                        ; above
    xor edx, edx                        ; left
    xor ecx, ecx
.c1:
    lea r8d, [r13 + rcx]
    or al, [V + V_ABOVE_PART + r8]
    lea r8d, [r12 + rcx]
    and r8d, 7
    or dl, [V + V_LEFT_PART + r8]
    inc ecx
    cmp ecx, ebx
    jb .c1
    mov ecx, 3
    sub ecx, r15d
    shr eax, cl
    and eax, 1
    shr edx, cl
    and edx, 1
    lea eax, [rax + rdx * 2]
    lea r15d, [rax + r15 * 4]           ; ctx
    mov [rsp], r15d
    imul eax, r15d, 3
    lea rdx, [vt_kf_partition + rax]
    lea rcx, [V + V_FC + FC_PARTITION + rax]
    cmp dword [V + V_INTRA], 0
    cmove rdx, rcx                      ; probabilita'
    ; hasRows, hasCols
    lea eax, [r12 + rbp]
    xor r8d, r8d
    cmp eax, [V + V_MI_ROWS]
    setl r8b
    lea eax, [r13 + rbp]
    xor r9d, r9d
    cmp eax, [V + V_MI_COLS]
    setl r9b
    test r8d, r9d
    jz .p1
    lea rdi, [V + V_BD]
    lea rsi, [vt_t_partition]
    call bd_tree
    jmp .p9
.p1:
    test r9d, r9d
    jz .p2
    movzx esi, byte [rdx + 1]
    lea rdi, [V + V_BD]
    call bd_read
    lea eax, [rax * 2 + 1]              ; 1 HORZ, 3 SPLIT
    jmp .p9
.p2:
    mov eax, 3
    test r8d, r8d
    jz .p9
    movzx esi, byte [rdx + 2]
    lea rdi, [V + V_BD]
    call bd_read
    add eax, 2                          ; 2 VERT, 3 SPLIT
.p9:
    mov r15d, eax                       ; partizione
    mov ecx, [rsp]
    lea ecx, [rax + rcx * 4]
    inc dword [V + V_CNT + CN_PARTITION + rcx * 4]
    imul eax, r15d, 13
    add eax, r14d
    lea rcx, [vt_subsize]
    movzx eax, byte [rcx + rax]
    mov [rsp + 4], eax                  ; sub
    cmp eax, BLOCK_8X8
    jb .one
    test r15d, r15d
    jz .one
    cmp r15d, 1
    je .horz
    cmp r15d, 2
    je .vert
    ; split
    mov edi, r12d
    mov esi, r13d
    mov edx, [rsp + 4]
    call decode_partition
    mov edi, r12d
    lea esi, [r13 + rbp]
    mov edx, [rsp + 4]
    call decode_partition
    lea edi, [r12 + rbp]
    mov esi, r13d
    mov edx, [rsp + 4]
    call decode_partition
    lea edi, [r12 + rbp]
    lea esi, [r13 + rbp]
    mov edx, [rsp + 4]
    call decode_partition
    jmp .ctx
.one:
    mov edi, r12d
    mov esi, r13d
    mov edx, eax
    call decode_block
    jmp .ctx
.horz:
    mov edi, r12d
    mov esi, r13d
    mov edx, eax
    call decode_block
    lea eax, [r12 + rbp]
    cmp eax, [V + V_MI_ROWS]
    jge .ctx
    mov edi, eax
    mov esi, r13d
    mov edx, [rsp + 4]
    call decode_block
    jmp .ctx
.vert:
    mov edi, r12d
    mov esi, r13d
    mov edx, eax
    call decode_block
    lea eax, [r13 + rbp]
    cmp eax, [V + V_MI_COLS]
    jge .ctx
    mov edi, r12d
    mov esi, eax
    mov edx, [rsp + 4]
    call decode_block
.ctx:
    cmp r14d, BLOCK_8X8
    je .c2
    cmp r15d, 3
    je .ret
.c2:
    mov eax, [rsp + 4]
    lea rcx, [vt_b_wlog2]
    movzx ecx, byte [rcx + rax]
    mov edx, 15
    shr edx, cl                         ; sopra
    lea rcx, [vt_b_hlog2]
    movzx ecx, byte [rcx + rax]
    mov eax, 15
    shr eax, cl                         ; sinistra
    xor ecx, ecx
.c3:
    lea r8d, [r13 + rcx]
    mov [V + V_ABOVE_PART + r8], dl
    lea r8d, [r12 + rcx]
    and r8d, 7
    mov [V + V_LEFT_PART + r8], al
    inc ecx
    cmp ecx, ebx
    jb .c3
.ret:
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; tile_off: edi = k, esi = mis, ecx = log2 -> eax
tile_off:
    lea eax, [rsi + 7]
    shr eax, 3
    imul eax, edi
    shr eax, cl
    shl eax, 3
    cmp eax, esi
    cmova eax, esi
    ret

; decode_tiles: rdi = dati, rsi = byte -> eax = 0 o -1
global decode_tiles
decode_tiles:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov r12, rdi                        ; p
    mov r13, rsi                        ; sz
    lea rdi, [V + V_ABOVE_NZ]
    mov ecx, 3 * VP9_MAXMIC * 2
    xor eax, eax
    rep stosb
    lea rdi, [V + V_ABOVE_PART]
    mov ecx, VP9_MAXMIC
    rep stosb
    lea rdi, [V + V_ABOVE_SEG]
    mov ecx, VP9_MAXMIC
    rep stosb
    xor r14d, r14d                      ; riga di tile
.tr:
    xor r15d, r15d                      ; colonna di tile
.tc:
    ; ultimo tile: tutto il resto
    mov eax, 1
    mov ecx, [V + V_TILE_ROWS_LOG2]
    shl eax, cl
    dec eax
    cmp r14d, eax
    jne .sized
    mov eax, 1
    mov ecx, [V + V_TILE_COLS_LOG2]
    shl eax, cl
    dec eax
    cmp r15d, eax
    jne .sized
    mov rbx, r13
    jmp .t1
.sized:
    cmp r13, 4
    jb .err
    mov ebx, [r12]
    bswap ebx
    add r12, 4
    sub r13, 4
    cmp rbx, r13
    ja .err
.t1:
    mov edi, r14d
    mov esi, [V + V_MI_ROWS]
    mov ecx, [V + V_TILE_ROWS_LOG2]
    call tile_off
    mov [V + V_ROW_START], eax
    lea edi, [r14 + 1]
    call tile_off
    mov [V + V_ROW_END], eax
    mov edi, r15d
    mov esi, [V + V_MI_COLS]
    mov ecx, [V + V_TILE_COLS_LOG2]
    call tile_off
    mov [V + V_COL_START], eax
    lea edi, [r15 + 1]
    call tile_off
    mov [V + V_COL_END], eax
    lea rdi, [V + V_BD]
    mov rsi, r12
    mov rdx, rbx
    call bd_init
    RB 128                              ; bit marcatore
    test eax, eax
    jnz .err
    mov ebp, [V + V_ROW_START]
.sbr:
    cmp ebp, [V + V_ROW_END]
    jge .tdone
    xor eax, eax
    lea rdi, [V + V_LEFT_NZ]
    mov ecx, 3 * 48
    rep stosb
    mov qword [V + V_LEFT_PART], 0
    mov qword [V + V_LEFT_PART + 8], 0
    mov qword [V + V_LEFT_SEG], 0
    mov qword [V + V_LEFT_SEG + 8], 0
    mov eax, [V + V_COL_START]
    mov [rsp], eax
.sbc:
    mov esi, [rsp]
    cmp esi, [V + V_COL_END]
    jge .sbn
    mov edi, ebp
    mov edx, BLOCK_64X64
    call decode_partition
    add dword [rsp], 8
    jmp .sbc
.sbn:
    add ebp, 8
    jmp .sbr
.tdone:
    add r12, rbx
    sub r13, rbx
    inc r15d
    mov eax, 1
    mov ecx, [V + V_TILE_COLS_LOG2]
    shl eax, cl
    cmp r15d, eax
    jb .tc
    inc r14d
    mov eax, 1
    mov ecx, [V + V_TILE_ROWS_LOG2]
    shl eax, cl
    cmp r14d, eax
    jb .tr
    xor eax, eax
    jmp .ret
.err:
    mov eax, -1
.ret:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; =============================================================================
;  Intestazione compressa (specifica 6.3)
; =============================================================================
; diff_update_prob: edi = probabilita' -> eax
diff_update_prob:
    push rbx
    push r12
    sub rsp, 8
    mov ebx, edi
    RB 252
    test eax, eax
    jz .same
    RL 1
    test eax, eax
    jnz .d1
    RL 4
    jmp .dd
.d1:
    RL 1
    test eax, eax
    jnz .d2
    RL 4
    add eax, 16
    jmp .dd
.d2:
    RL 1
    test eax, eax
    jnz .d3
    RL 5
    add eax, 32
    jmp .dd
.d3:
    RL 7
    cmp eax, 65
    jae .d4
    add eax, 64
    jmp .dd
.d4:
    lea r12d, [rax * 2 - 1]
    RL 1
    add eax, r12d
.dd:
    lea rcx, [vt_inv_map]
    movzx eax, byte [rcx + rax]         ; v
    lea edx, [rbx - 1]                  ; m
    lea ecx, [rdx * 2]
    cmp ecx, 255
    ja .hi
    call .irn
    inc eax
    jmp .ret
.hi:
    mov ecx, 254
    sub ecx, edx
    mov edx, ecx
    call .irn
    mov ecx, 255
    sub ecx, eax
    mov eax, ecx
    jmp .ret
.same:
    mov eax, ebx
.ret:
    add rsp, 8
    pop r12
    pop rbx
    ret
.irn:                                   ; inv_recenter_nonneg(v = eax, m = edx) -> eax
    lea ecx, [rdx * 2]
    cmp eax, ecx
    ja .i1
    test eax, 1
    jz .i2
    inc eax
    shr eax, 1
    sub edx, eax
    mov eax, edx
    ret
.i2:
    shr eax, 1
    add eax, edx
.i1:
    ret

; upd: rdi = probabilita', esi = quante (diff_update_prob su ognuna)
upd:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13d, esi
.l:
    test r13d, r13d
    jz .r
    movzx edi, byte [r12]
    call diff_update_prob
    mov [r12], al
    inc r12
    dec r13d
    jmp .l
.r:
    pop r13
    pop r12
    pop rbx
    ret
; upd_mv: rdi, esi: aggiornamento dei vettori (7 bit, dispari)
upd_mv:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13d, esi
.l:
    test r13d, r13d
    jz .r
    RB 252
    test eax, eax
    jz .n
    RL 7
    lea eax, [rax * 2 + 1]
    mov [r12], al
.n:
    inc r12
    dec r13d
    jmp .l
.r:
    pop r13
    pop r12
    pop rbx
    ret

%macro UPD 2                            ; indirizzo, quante
    lea rdi, [%1]
    mov esi, %2
    call upd
%endmacro
%macro UPDMV 2
    lea rdi, [%1]
    mov esi, %2
    call upd_mv
%endmacro

global compressed_header
compressed_header:
    push rbx
    push r12
    push r13
    xor eax, eax
    cmp dword [V + V_LOSSLESS], 0
    jne .tm
    RL 2
    cmp eax, 3                          ; ALLOW_32X32
    jne .tm
    mov ebx, eax
    RL 1
    add eax, ebx
.tm:
    mov [V + V_TX_MODE], eax
    cmp eax, TX_MODE_SELECT
    jne .coef
    UPD V + V_FC2 + FC2_TX + 6, 1       ; tx[1][0]
    UPD V + V_FC2 + FC2_TX + 9, 1       ; tx[1][1]
    UPD V + V_FC2 + FC2_TX + 12, 2
    UPD V + V_FC2 + FC2_TX + 15, 2
    UPD V + V_FC2 + FC2_TX + 18, 3
    UPD V + V_FC2 + FC2_TX + 21, 3
.coef:
    mov eax, [V + V_TX_MODE]
    lea rcx, [vt_txmode_max]
    movzx r12d, byte [rcx + rax]        ; maxTx
    xor ebx, ebx                        ; t
.c1:
    RL 1
    test eax, eax
    jz .c4
    ; per i, j: k = 0 -> 3*3 byte, k = 1..5 -> 6*3
    imul r13d, ebx, 432                 ; 4 x 108 byte per t
.c2:
    lea rdi, [V + V_FC + FC_COEF + r13]
    mov esi, 9
    call upd
    xor ecx, ecx
    push rcx
    push rcx
.c3:
    mov eax, [rsp]
    inc eax
    mov [rsp], eax
    imul eax, eax, 18
    lea rdi, [V + V_FC + FC_COEF + r13 + rax]
    mov esi, 18
    call upd
    cmp dword [rsp], 5
    jb .c3
    pop rcx
    pop rcx
    add r13d, 108
    imul eax, ebx, 432
    add eax, 432
    cmp r13d, eax
    jb .c2
.c4:
    inc ebx
    cmp ebx, r12d
    jbe .c1
    UPD V + V_FC2 + FC2_SKIP, 3
    cmp dword [V + V_INTRA], 0
    jne .ret
    UPD V + V_FC + FC_INTER_MODE, 21
    cmp dword [V + V_INTERP_FILTER], SWITCHABLE
    jne .i1
    UPD V + V_FC + FC_INTERP_FILTER, 8
.i1:
    UPD V + V_FC + FC_IS_INTER, 4
    ; modo dei riferimenti
    mov dword [V + V_REF_MODE], 0
    mov eax, [V + V_SIGN_BIAS + 4]
    cmp eax, [V + V_SIGN_BIAS + 8]
    jne .r1
    cmp eax, [V + V_SIGN_BIAS + 12]
    je .r3
.r1:
    RL 1
    test eax, eax
    jz .r3
    RL 1
    inc eax                             ; 1 = sempre compound, 2 = a scelta
    mov [V + V_REF_MODE], eax
    mov eax, [V + V_SIGN_BIAS + 4]
    cmp eax, [V + V_SIGN_BIAS + 8]
    jne .r2a
    mov dword [V + V_COMP_FIXED], 3
    mov dword [V + V_COMP_VAR], 1
    mov dword [V + V_COMP_VAR + 4], 2
    jmp .r3
.r2a:
    cmp eax, [V + V_SIGN_BIAS + 12]
    jne .r2b
    mov dword [V + V_COMP_FIXED], 2
    mov dword [V + V_COMP_VAR], 1
    mov dword [V + V_COMP_VAR + 4], 3
    jmp .r3
.r2b:
    mov dword [V + V_COMP_FIXED], 1
    mov dword [V + V_COMP_VAR], 2
    mov dword [V + V_COMP_VAR + 4], 3
.r3:
    cmp dword [V + V_REF_MODE], 2
    jne .r4
    UPD V + V_FC + FC_COMP_MODE, 5
.r4:
    cmp dword [V + V_REF_MODE], 1
    je .r5
    UPD V + V_FC + FC_SINGLE_REF, 10
.r5:
    cmp dword [V + V_REF_MODE], 0
    je .r6
    UPD V + V_FC + FC_COMP_REF, 5
.r6:
    UPD V + V_FC + FC_Y_MODE, 36
    UPD V + V_FC + FC_PARTITION, 48
    UPDMV V + V_FC + FC_MV_JOINT, 3
    xor ebx, ebx
.mv1:
    lea rdi, [V + V_FC + FC_MV_SIGN + rbx]
    mov esi, 1
    call upd_mv
    imul eax, ebx, 10
    lea rdi, [V + V_FC + FC_MV_CLASS + rax]
    mov esi, 10
    call upd_mv
    lea rdi, [V + V_FC + FC_MV_CLASS0_BIT + rbx]
    mov esi, 1
    call upd_mv
    imul eax, ebx, 10
    lea rdi, [V + V_FC + FC_MV_BITS + rax]
    mov esi, 10
    call upd_mv
    inc ebx
    cmp ebx, 2
    jb .mv1
    xor ebx, ebx
.mv2:
    imul eax, ebx, 6
    lea rdi, [V + V_FC + FC_MV_CLASS0_FR + rax]
    mov esi, 6
    call upd_mv
    imul eax, ebx, 3
    lea rdi, [V + V_FC + FC_MV_FR + rax]
    mov esi, 3
    call upd_mv
    inc ebx
    cmp ebx, 2
    jb .mv2
    cmp dword [V + V_ALLOW_HP], 0
    je .ret
    xor ebx, ebx
.mv3:
    lea rdi, [V + V_FC + FC_MV_CLASS0_HP + rbx]
    mov esi, 1
    call upd_mv
    lea rdi, [V + V_FC + FC_MV_HP + rbx]
    mov esi, 1
    call upd_mv
    inc ebx
    cmp ebx, 2
    jb .mv3
.ret:
    pop r13
    pop r12
    pop rbx
    ret

; =============================================================================
;  Adattamento delle probabilita' (specifica 8.4)
; =============================================================================
; merge_prob: edi = pre, esi = ct0, edx = ct1, ecx = sat, r8d = fattore massimo -> eax
merge_prob:
    push rbx
    mov r9d, esi
    add r9d, edx                        ; den
    mov r10d, 128
    jz .p1
    mov eax, esi
    shl rax, 8
    mov r11d, r9d
    shr r11d, 1
    add rax, r11
    xor edx, edx
    mov r11d, r9d
    div r11
    mov r10d, eax
    cmp r10d, 1
    jge .c1
    mov r10d, 1
.c1:
    cmp r10d, 255
    jle .p1
    mov r10d, 255
.p1:
    mov eax, r9d
    cmp eax, ecx
    cmova eax, ecx                      ; count
    imul eax, r8d
    xor edx, edx
    div ecx                             ; factor
    mov ebx, eax
    mov eax, 256
    sub eax, ebx
    imul eax, edi
    imul r10d, ebx
    add eax, r10d
    add eax, 128
    shr eax, 8
    pop rbx
    ret

; merge_probs: rdi = albero, esi = i, rdx = probabilita', rcx = conteggi, r8d = sat,
;   r9d = fattore -> eax = somma dei conteggi
merge_probs:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov r12, rdi
    mov ebx, esi
    mov r13, rdx
    mov r14, rcx
    mov [rsp], r8d
    mov [rsp + 4], r9d
    movsx eax, byte [r12 + rbx]
    test eax, eax
    jg .l1
    neg eax
    mov ebp, [r14 + rax * 4]
    jmp .l2
.l1:
    mov rdi, r12
    mov esi, eax
    mov rdx, r13
    mov rcx, r14
    mov r8d, [rsp]
    mov r9d, [rsp + 4]
    call merge_probs
    mov ebp, eax
.l2:
    movsx eax, byte [r12 + rbx + 1]
    test eax, eax
    jg .r1
    neg eax
    mov r15d, [r14 + rax * 4]
    jmp .r2
.r1:
    mov rdi, r12
    mov esi, eax
    mov rdx, r13
    mov rcx, r14
    mov r8d, [rsp]
    mov r9d, [rsp + 4]
    call merge_probs
    mov r15d, eax
.r2:
    mov eax, ebx
    shr eax, 1
    lea rbx, [r13 + rax]
    movzx edi, byte [rbx]
    mov esi, ebp
    mov edx, r15d
    mov ecx, [rsp]
    mov r8d, [rsp + 4]
    call merge_prob
    mov [rbx], al
    lea eax, [rbp + r15]
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; adp: rdi = probabilita' (byte), rsi = conteggi [2]
adp:
    push rbx
    mov rbx, rdi
    movzx edi, byte [rbx]
    mov edx, [rsi + 4]
    mov esi, [rsi]
    mov ecx, 20
    mov r8d, 128
    call merge_prob
    mov [rbx], al
    pop rbx
    ret
%macro ADP 2
    lea rdi, [%1]
    lea rsi, [%2]
    call adp
%endmacro
%macro ADT 3                            ; albero, probabilita', conteggi
    lea rdi, [%1]
    xor esi, esi
    lea rdx, [%2]
    lea rcx, [%3]
    mov r8d, 20
    mov r9d, 128
    call merge_probs
%endmacro

global adapt_coef_probs
adapt_coef_probs:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov ebp, 112
    cmp dword [V + V_INTRA], 0
    jne .uf
    cmp dword [V + V_LAST_FRAME_TYPE], 0
    jne .uf
    mov ebp, 128
.uf:
    lea r12, [V + V_FC + FC_COEF]       ; probabilita' (3 byte)
    lea r13, [V + V_CNT + CN_TOKEN]     ; 4 dword
    lea r14, [V + V_CNT + CN_MORE_COEFS] ; 2 dword
    xor ebx, ebx                        ; (t, i, j) x k x l = 16 x 36
.l:
    mov eax, ebx
    xor edx, edx
    mov ecx, 6
    div ecx                             ; edx = l, eax = (.., k)
    xor edx, edx
    div ecx                             ; edx = k
    test edx, edx
    jnz .go
    mov eax, ebx
    xor edx, edx
    mov ecx, 6
    div ecx
    cmp edx, 3                          ; k = 0: solo l < 3
    jae .next
.go:
    movzx edi, byte [r12]
    mov esi, [r14]
    mov edx, [r14 + 4]
    mov ecx, 24
    mov r8d, ebp
    call merge_prob
    mov [r12], al
    movzx edi, byte [r12 + 1]
    mov esi, [r13]
    mov edx, [r13 + 4]
    add edx, [r13 + 8]
    mov ecx, 24
    mov r8d, ebp
    call merge_prob
    mov [r12 + 1], al
    movzx edi, byte [r12 + 2]
    mov esi, [r13 + 4]
    mov edx, [r13 + 8]
    mov ecx, 24
    mov r8d, ebp
    call merge_prob
    mov [r12 + 2], al
.next:
    add r12, 3
    add r13, 16
    add r14, 8
    inc ebx
    cmp ebx, 16 * 36
    jb .l
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

global adapt_noncoef_probs
adapt_noncoef_probs:
    push rbx
    push r12
    push r13
    xor ebx, ebx
.a1:
    ADP V + V_FC + FC_IS_INTER + rbx, V + V_CNT + CN_IS_INTER + rbx * 8
    inc ebx
    cmp ebx, 4
    jb .a1
    xor ebx, ebx
.a2:
    ADP V + V_FC + FC_COMP_MODE + rbx, V + V_CNT + CN_COMP_MODE + rbx * 8
    ADP V + V_FC + FC_COMP_REF + rbx, V + V_CNT + CN_COMP_REF + rbx * 8
    inc ebx
    cmp ebx, 5
    jb .a2
    xor ebx, ebx
.a3:
    ADP V + V_FC + FC_SINGLE_REF + rbx, V + V_CNT + CN_SINGLE_REF + rbx * 8
    inc ebx
    cmp ebx, 10
    jb .a3
    xor ebx, ebx
.a4:
    imul r12d, ebx, 3
    mov r13d, ebx
    shl r13d, 4
    ADT vt_t_inter_mode, V + V_FC + FC_INTER_MODE + r12, V + V_CNT + CN_INTER_MODE + r13
    inc ebx
    cmp ebx, 7
    jb .a4
    xor ebx, ebx
.a5:
    imul r12d, ebx, 9
    imul r13d, ebx, 40
    ADT vt_t_intra, V + V_FC + FC_Y_MODE + r12, V + V_CNT + CN_INTRA_MODE + r13
    inc ebx
    cmp ebx, 4
    jb .a5
    xor ebx, ebx
.a6:
    imul r12d, ebx, 9
    imul r13d, ebx, 40
    ADT vt_t_intra, V + V_FC + FC_UV_MODE + r12, V + V_CNT + CN_UV_MODE + r13
    inc ebx
    cmp ebx, 10
    jb .a6
    xor ebx, ebx
.a7:
    imul r12d, ebx, 3
    mov r13d, ebx
    shl r13d, 4
    ADT vt_t_partition, V + V_FC + FC_PARTITION + r12, V + V_CNT + CN_PARTITION + r13
    inc ebx
    cmp ebx, 16
    jb .a7
    xor ebx, ebx
.a8:
    ADP V + V_FC2 + FC2_SKIP + rbx, V + V_CNT + CN_SKIP + rbx * 8
    inc ebx
    cmp ebx, 3
    jb .a8
    cmp dword [V + V_INTERP_FILTER], SWITCHABLE
    jne .a10
    xor ebx, ebx
.a9:
    lea r12d, [rbx * 2]
    imul r13d, ebx, 12
    ADT vt_t_interp, V + V_FC + FC_INTERP_FILTER + r12, V + V_CNT + CN_INTERP_FILTER + r13
    inc ebx
    cmp ebx, 4
    jb .a9
.a10:
    cmp dword [V + V_TX_MODE], TX_MODE_SELECT
    jne .a12
    xor ebx, ebx
.a11:
    ; tx[k][i]: (k * 2 + i) * 3 byte; conteggi tx_size[k][i]: (k * 2 + i) * 16
    lea r12d, [rbx + 2]                 ; k = 1
    imul r12d, r12d, 3
    lea r13d, [rbx + 2]
    shl r13d, 4
    ADT vt_t_tx8, V + V_FC2 + FC2_TX + r12, V + V_CNT + CN_TX_SIZE + r13
    lea r12d, [rbx + 4]
    imul r12d, r12d, 3
    lea r13d, [rbx + 4]
    shl r13d, 4
    ADT vt_t_tx16, V + V_FC2 + FC2_TX + r12, V + V_CNT + CN_TX_SIZE + r13
    lea r12d, [rbx + 6]
    imul r12d, r12d, 3
    lea r13d, [rbx + 6]
    shl r13d, 4
    ADT vt_t_tx32, V + V_FC2 + FC2_TX + r12, V + V_CNT + CN_TX_SIZE + r13
    inc ebx
    cmp ebx, 2
    jb .a11
.a12:
    ADT vt_t_mv_joint, V + V_FC + FC_MV_JOINT, V + V_CNT + CN_MV_JOINT
    xor ebx, ebx
.m1:
    ADP V + V_FC + FC_MV_SIGN + rbx, V + V_CNT + CN_MV_SIGN + rbx * 8
    imul r12d, ebx, 10
    imul r13d, ebx, 44
    ADT vt_t_mv_class, V + V_FC + FC_MV_CLASS + r12, V + V_CNT + CN_MV_CLASS + r13
    ADP V + V_FC + FC_MV_CLASS0_BIT + rbx, V + V_CNT + CN_MV_CLASS0_BIT + rbx * 8
    xor r12d, r12d
.m2:
    imul eax, ebx, 10
    add eax, r12d
    lea rdi, [V + V_FC + FC_MV_BITS + rax]
    lea rsi, [V + V_CNT + CN_MV_BITS + rax * 8]
    call adp
    inc r12d
    cmp r12d, 10
    jb .m2
    imul r12d, ebx, 6
    mov r13d, ebx
    shl r13d, 5
    ADT vt_t_mv_fr, V + V_FC + FC_MV_CLASS0_FR + r12, V + V_CNT + CN_MV_CLASS0_FR + r13
    ADT vt_t_mv_fr, V + V_FC + FC_MV_CLASS0_FR + r12 + 3, V + V_CNT + CN_MV_CLASS0_FR + r13 + 16
    imul r12d, ebx, 3
    mov r13d, ebx
    shl r13d, 4
    ADT vt_t_mv_fr, V + V_FC + FC_MV_FR + r12, V + V_CNT + CN_MV_FR + r13
    cmp dword [V + V_ALLOW_HP], 0
    je .m3
    ADP V + V_FC + FC_MV_CLASS0_HP + rbx, V + V_CNT + CN_MV_CLASS0_HP + rbx * 8
    ADP V + V_FC + FC_MV_HP + rbx, V + V_CNT + CN_MV_HP + rbx * 8
.m3:
    inc ebx
    cmp ebx, 2
    jb .m1
    pop r13
    pop r12
    pop rbx
    ret

; =============================================================================
;  Intestazione non compressa (specifica 6.2) e fotogramma
; =============================================================================
section .bss
alignb 16
vp_coef:    resd 1024
vp_tc:      resb 1024
section .text

; hb: edi = bit -> eax (dal piu' significativo; oltre la fine zeri)
global hb
hb:
    xor eax, eax
    test edi, edi
    jz .r
    mov r8, [V + V_HBUF]
    mov r9, [V + V_HPOS]
    mov r10, [V + V_HLEN]
.l:
    mov rdx, r9
    shr rdx, 3
    xor ecx, ecx
    cmp rdx, r10
    jae .z
    movzx ecx, byte [r8 + rdx]
    mov edx, r9d
    and edx, 7
    xchg ecx, edx
    neg ecx
    add ecx, 7
    shr edx, cl
    and edx, 1
    mov ecx, edx
.z:
    lea eax, [rax * 2 + rcx]
    inc r9
    dec edi
    jnz .l
    mov [V + V_HPOS], r9
.r:
    ret
%macro HB 1
    mov edi, %1
    call hb
%endmacro
; hs: edi = bit -> eax con segno (valore poi segno)
hs:
    push rbx
    call hb
    mov ebx, eax
    HB 1
    test eax, eax
    jz .p
    neg ebx
.p:
    mov eax, ebx
    pop rbx
    ret

; mmap anonimo: rsi = byte -> rax (0 se manca memoria)
vp_mmap:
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
vp_munmap:                              ; rdi, rsi
    test rdi, rdi
    jz .r
    mov eax, 11
    syscall
.r:
    ret

; mi_alloc: (ri)alloca mi, prev_mi, prev_seg, cur_seg -> CF se manca memoria
mi_alloc:
    push rbx
    push r12
    mov eax, [V + V_MI_COLS]
    add eax, 16
    mov [V + V_MI_STRIDE], eax
    mov ebx, [V + V_MI_ROWS]
    add ebx, 16
    imul ebx, eax                       ; need
    cmp ebx, [V + V_MI_CAP]
    jbe .ok
    movsxd r12, dword [V + V_MI_CAP]
    mov rdi, [V + V_MI]
    mov rsi, r12
    shl rsi, 6
    call vp_munmap
    mov rdi, [V + V_PREV_MI]
    mov rsi, r12
    shl rsi, 6
    call vp_munmap
    mov rdi, [V + V_PREV_SEG]
    mov rsi, r12
    call vp_munmap
    mov rdi, [V + V_CUR_SEG]
    mov rsi, r12
    call vp_munmap
    xor eax, eax
    mov [V + V_MI], rax
    mov [V + V_PREV_MI], rax
    mov [V + V_PREV_SEG], rax
    mov [V + V_CUR_SEG], rax
    mov [V + V_MI_CAP], eax
    mov rsi, rbx
    shl rsi, 6
    call vp_mmap
    mov [V + V_MI], rax
    test rax, rax
    jz .err
    mov rsi, rbx
    shl rsi, 6
    call vp_mmap
    mov [V + V_PREV_MI], rax
    test rax, rax
    jz .err
    mov rsi, rbx
    call vp_mmap
    mov [V + V_PREV_SEG], rax
    test rax, rax
    jz .err
    mov rsi, rbx
    call vp_mmap
    mov [V + V_CUR_SEG], rax
    test rax, rax
    jz .err
    mov [V + V_MI_CAP], ebx
.ok:
    clc
    pop r12
    pop rbx
    ret
.err:
    stc
    pop r12
    pop rbx
    ret

; buf_get: edi = w, esi = h -> eax = indice del fotogramma libero (-1 se nessuno)
buf_get:
    push rbx
    push r12
    push r13
    push r14
    lea ebx, [rdi + 63]
    and ebx, ~63
    add ebx, 32                         ; aw
    lea r12d, [rsi + 63]
    and r12d, ~63
    add r12d, 32                        ; ah
    mov r13d, edi
    mov r14d, esi
    xor ecx, ecx
.l:
    imul eax, ecx, BF_SIZE
    cmp dword [V + V_BUFS + rax + BF_REFS], 0
    je .found
    inc ecx
    cmp ecx, VP9_NBUF
    jb .l
    mov eax, -1
    jmp .ret
.found:
    push rcx
    push rcx
    lea r8, [V + V_BUFS + rax]          ; Buf
    mov eax, ebx
    imul eax, r12d                      ; need
    cmp eax, [r8 + BF_CAP]
    jbe .have
    push r8
    push rax
    mov rdi, [r8 + BF_P]
    movsxd rsi, dword [r8 + BF_CAP]
    mov rdx, rsi
    shr rdx, 1
    add rsi, rdx
    call vp_munmap
    mov rsi, [rsp]
    mov rdx, rsi
    shr rdx, 1
    add rsi, rdx
    call vp_mmap
    pop rdx
    pop r8
    mov [r8 + BF_P], rax
    mov dword [r8 + BF_CAP], 0
    test rax, rax
    jz .nomem
    mov [r8 + BF_CAP], edx
.have:
    mov [r8 + BF_STRIDE], ebx
    mov eax, ebx
    shr eax, 1
    mov [r8 + BF_CSTRIDE], eax
    mov rax, [r8 + BF_P]
    mov edx, ebx
    imul edx, r12d
    add rax, rdx
    mov [r8 + BF_P + 8], rax
    mov edx, ebx
    shr edx, 1
    mov ecx, r12d
    shr ecx, 1
    imul edx, ecx
    add rax, rdx
    mov [r8 + BF_P + 16], rax
    mov [r8 + BF_W], r13d
    mov [r8 + BF_H], r14d
    mov dword [r8 + BF_REFS], 1
    pop rcx
    pop rax
    jmp .ret
.nomem:
    pop rcx
    pop rcx
    mov eax, -1
.ret:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; buf_unref: edi = indice (o -1)
buf_unref:
    test edi, edi
    js .r
    imul edi, edi, BF_SIZE
    dec dword [V + V_BUFS + rdi + BF_REFS]
.r:
    ret

setup_default_probs:
    lea rsi, [vt_default_fc]
    lea rdi, [V + V_FC]
    mov ecx, FC_SIZE
    rep movsb
    lea rsi, [vt_default_fc2]
    lea rdi, [V + V_FC2]
    mov ecx, FC2_SIZE
    rep movsb
    ret

setup_past_independence:
    xor eax, eax
    lea rdi, [V + V_SEG_FEAT]
    mov ecx, 32
    rep stosd
    lea rdi, [V + V_SEG_FEAT_EN]
    mov ecx, 32
    rep stosd
    mov [V + V_SEG_ABS], eax
    mov rdi, [V + V_PREV_SEG]
    test rdi, rdi
    jz .s1
    mov ecx, [V + V_MI_CAP]
    rep stosb
.s1:
    mov dword [V + V_LF_DELTA_EN], 1
    mov dword [V + V_LF_REF], 1
    mov dword [V + V_LF_REF + 4], 0
    mov dword [V + V_LF_REF + 8], -1
    mov dword [V + V_LF_REF + 12], -1
    mov qword [V + V_LF_MODE], 0
    xor eax, eax
    mov [V + V_SIGN_BIAS], rax
    mov [V + V_SIGN_BIAS + 8], rax
    jmp setup_default_probs

; save_probs: edi = contesto
save_probs:
    imul eax, edi, FC_SIZE
    lea rdi, [V + V_SAVED + rax]
    lea rsi, [V + V_FC]
    mov ecx, FC_SIZE
    rep movsb
    shr eax, 0
    ret
save_probs2:                            ; edi = contesto
    imul eax, edi, FC2_SIZE
    lea rdi, [V + V_SAVED2 + rax]
    lea rsi, [V + V_FC2]
    mov ecx, FC2_SIZE
    rep movsb
    ret
save_all:                               ; edi = contesto: fc e fc2
    push rbx
    mov ebx, edi
    call save_probs
    mov edi, ebx
    call save_probs2
    pop rbx
    ret

compute_image_size:
    push rbx
    mov eax, [V + V_WIDTH]
    add eax, 7
    shr eax, 3
    mov [V + V_MI_COLS], eax
    add eax, 7
    shr eax, 3
    mov [V + V_SB_COLS], eax
    mov eax, [V + V_HEIGHT]
    add eax, 7
    shr eax, 3
    mov [V + V_MI_ROWS], eax
    add eax, 7
    shr eax, 3
    mov [V + V_SB_ROWS], eax
    xor ebx, ebx                        ; changed
    cmp dword [V + V_FIRST_SIZE], 0
    jne .ch
    mov eax, [V + V_WIDTH]
    cmp eax, [V + V_LAST_W]
    jne .ch
    mov eax, [V + V_HEIGHT]
    cmp eax, [V + V_LAST_H]
    je .noch
.ch:
    mov ebx, 1
    call mi_alloc
    jc .err
    xor eax, eax
    mov rdi, [V + V_PREV_SEG]
    mov ecx, [V + V_MI_CAP]
    rep stosb
    mov rdi, [V + V_CUR_SEG]
    mov ecx, [V + V_MI_CAP]
    rep stosb
.noch:
    xor eax, eax
    test ebx, ebx
    jnz .u
    cmp dword [V + V_LAST_SHOW], 0
    je .u
    cmp dword [V + V_ERROR_RES], 0
    jne .u
    cmp dword [V + V_INTRA], 0
    jne .u
    mov eax, 1
.u:
    mov [V + V_USE_PREV_MVS], eax
    mov dword [V + V_FIRST_SIZE], 0
    mov eax, [V + V_WIDTH]
    mov [V + V_LAST_W], eax
    mov eax, [V + V_HEIGHT]
    mov [V + V_LAST_H], eax
    mov eax, [V + V_SHOW_FRAME]
    mov [V + V_LAST_SHOW], eax
    clc
.err:
    pop rbx
    ret

frame_size:
    HB 16
    inc eax
    mov [V + V_WIDTH], eax
    HB 16
    inc eax
    mov [V + V_HEIGHT], eax
    jmp compute_image_size

color_config:
    mov dword [V + V_BITDEPTH], 8
    cmp dword [V + V_PROFILE], 2
    jb .c1
    HB 1
    lea eax, [rax * 2 + 10]
    mov [V + V_BITDEPTH], eax
.c1:
    HB 3
    cmp eax, 7                          ; CS_RGB
    je .rgb
    HB 1
    mov eax, [V + V_PROFILE]
    and eax, 1
    jz .c2
    HB 1
    mov [V + V_SUBX], eax
    HB 1
    mov [V + V_SUBY], eax
    HB 1
    ret
.c2:
    mov dword [V + V_SUBX], 1
    mov dword [V + V_SUBY], 1
    ret
.rgb:
    mov eax, [V + V_PROFILE]
    and eax, 1
    jz .r1
    mov dword [V + V_SUBX], 0
    mov dword [V + V_SUBY], 0
    HB 1
.r1:
    ret

; uncompressed_header -> eax = 0 o errore
global uncompressed_header
uncompressed_header:
    push rbx
    push r12
    push r13
    HB 2
    cmp eax, 2
    jne .e1
    HB 1
    mov ebx, eax
    HB 1
    lea eax, [rax * 2 + rbx]
    mov [V + V_PROFILE], eax
    cmp eax, 3
    jne .p1
    HB 1
.p1:
    HB 1
    mov [V + V_SHOW_EXISTING], eax
    test eax, eax
    jz .new
    HB 3
    mov [V + V_SHOW_IDX], eax
    xor eax, eax
    mov [V + V_HEADER_SIZE], eax
    mov [V + V_REFRESH_FLAGS], eax
    mov [V + V_LF_LEVEL], eax
    jmp .ret
.new:
    mov eax, [V + V_FRAME_TYPE]
    mov [V + V_LAST_FRAME_TYPE], eax
    HB 1
    mov [V + V_FRAME_TYPE], eax
    HB 1
    mov [V + V_SHOW_FRAME], eax
    HB 1
    mov [V + V_ERROR_RES], eax
    cmp dword [V + V_FRAME_TYPE], 0
    jne .nonkey
    HB 24
    cmp eax, 0x498342
    jne .e2
    call color_config
    mov dword [V + V_INTRA], 1
    mov dword [V + V_INTRA_ONLY], 0
    call frame_size
    jc .e8
    HB 1                                ; render_size
    test eax, eax
    jz .k1
    HB 32
.k1:
    mov dword [V + V_REFRESH_FLAGS], 0xff
    jmp .common
.nonkey:
    xor eax, eax
    cmp dword [V + V_SHOW_FRAME], 0
    jne .n1
    HB 1
.n1:
    mov [V + V_INTRA_ONLY], eax
    mov [V + V_INTRA], eax
    xor eax, eax
    cmp dword [V + V_ERROR_RES], 0
    jne .n2
    HB 2
.n2:
    mov [V + V_RESET_CTX], eax
    cmp dword [V + V_INTRA_ONLY], 0
    je .inter
    HB 24
    cmp eax, 0x498342
    jne .e2
    cmp dword [V + V_PROFILE], 0
    je .n3
    call color_config
    jmp .n4
.n3:
    mov dword [V + V_SUBX], 1
    mov dword [V + V_SUBY], 1
    mov dword [V + V_BITDEPTH], 8
.n4:
    HB 8
    mov [V + V_REFRESH_FLAGS], eax
    call frame_size
    jc .e8
    HB 1
    test eax, eax
    jz .common
    HB 32
    jmp .common
.inter:
    HB 8
    mov [V + V_REFRESH_FLAGS], eax
    xor ebx, ebx
.i1:
    HB 3
    mov [V + V_REF_IDX + rbx * 4], eax
    HB 1
    mov [V + V_SIGN_BIAS + 4 + rbx * 4], eax
    inc ebx
    cmp ebx, 3
    jb .i1
    xor ebx, ebx
.i2:
    HB 1
    test eax, eax
    jnz .found
    inc ebx
    cmp ebx, 3
    jb .i2
    call frame_size
    jc .e8
    jmp .i3
.found:
    mov eax, [V + V_REF_IDX + rbx * 4]
    mov ecx, [V + V_REF_W + rax * 4]
    mov [V + V_WIDTH], ecx
    mov ecx, [V + V_REF_H + rax * 4]
    mov [V + V_HEIGHT], ecx
    call compute_image_size
    jc .e8
.i3:
    HB 1
    test eax, eax
    jz .i4
    HB 32
.i4:
    HB 1
    mov [V + V_ALLOW_HP], eax
    HB 1
    mov ecx, SWITCHABLE
    test eax, eax
    jnz .i5
    HB 2
    lea rcx, [vt_literal_to_type]
    movzx ecx, byte [rcx + rax]
.i5:
    mov [V + V_INTERP_FILTER], ecx
.common:
    cmp dword [V + V_ERROR_RES], 0
    jne .er1
    HB 1
    mov [V + V_REFRESH_CTX], eax
    HB 1
    mov [V + V_PARALLEL], eax
    jmp .er2
.er1:
    mov dword [V + V_REFRESH_CTX], 0
    mov dword [V + V_PARALLEL], 1
.er2:
    HB 2
    mov [V + V_CTX_IDX], eax
    mov eax, [V + V_INTRA]
    or eax, [V + V_ERROR_RES]
    jz .lf
    call setup_past_independence
    cmp dword [V + V_FRAME_TYPE], 0
    je .all
    cmp dword [V + V_ERROR_RES], 0
    jne .all
    cmp dword [V + V_RESET_CTX], 3
    je .all
    cmp dword [V + V_RESET_CTX], 2
    jne .z
    mov edi, [V + V_CTX_IDX]
    call save_all
    jmp .z
.all:
    xor ebx, ebx
.a1:
    mov edi, ebx
    call save_all
    inc ebx
    cmp ebx, 4
    jb .a1
.z:
    mov dword [V + V_CTX_IDX], 0
.lf:
    ; filtro
    HB 6
    mov [V + V_LF_LEVEL], eax
    HB 3
    mov [V + V_LF_SHARP], eax
    HB 1
    mov [V + V_LF_DELTA_EN], eax
    test eax, eax
    jz .q
    HB 1
    mov [V + V_LF_DELTA_UPD], eax
    test eax, eax
    jz .q
    xor ebx, ebx
.lf1:
    HB 1
    test eax, eax
    jz .lf2
    mov edi, 6
    call hs
    mov [V + V_LF_REF + rbx * 4], eax
.lf2:
    inc ebx
    cmp ebx, 4
    jb .lf1
    xor ebx, ebx
.lf3:
    HB 1
    test eax, eax
    jz .lf4
    mov edi, 6
    call hs
    mov [V + V_LF_MODE + rbx * 4], eax
.lf4:
    inc ebx
    cmp ebx, 2
    jb .lf3
.q:
    ; quantizzazione
    HB 8
    mov [V + V_BASE_Q], eax
    mov r12d, eax
    xor ebx, ebx
.q1:
    HB 1
    test eax, eax
    jz .q2
    mov edi, 4
    call hs
.q2:
    mov [V + V_DQ_YDC + rbx * 4], eax
    or r12d, eax
    inc ebx
    cmp ebx, 3
    jb .q1
    xor eax, eax
    test r12d, r12d
    sete al
    mov [V + V_LOSSLESS], eax
    ; segmentazione
    HB 1
    mov [V + V_SEG_EN], eax
    mov dword [V + V_SEG_MAP], 0
    test eax, eax
    jz .tile
    HB 1
    mov [V + V_SEG_MAP], eax
    test eax, eax
    jz .sd
    xor ebx, ebx
.sm1:
    call .prob
    mov [V + V_SEG_TREE + rbx], al
    inc ebx
    cmp ebx, 7
    jb .sm1
    HB 1
    mov [V + V_SEG_TEMPORAL], eax
    xor ebx, ebx
.sm2:
    mov eax, 255
    cmp dword [V + V_SEG_TEMPORAL], 0
    je .sm3
    call .prob
.sm3:
    mov [V + V_SEG_PRED + rbx], al
    inc ebx
    cmp ebx, 3
    jb .sm2
.sd:
    HB 1
    test eax, eax
    jz .tile
    HB 1
    mov [V + V_SEG_ABS], eax
    xor ebx, ebx                        ; i * 4 + j
.sd1:
    xor r13d, r13d                      ; valore
    HB 1
    mov [V + V_SEG_FEAT_EN + rbx * 4], eax
    test eax, eax
    jz .sd3
    mov eax, ebx
    and eax, 3
    lea rcx, [vt_seg_bits]
    movzx edi, byte [rcx + rax]
    call hb
    mov r13d, eax
    mov eax, ebx
    and eax, 3
    lea rcx, [vt_seg_signed]
    cmp byte [rcx + rax], 0
    je .sd3
    HB 1
    test eax, eax
    jz .sd3
    neg r13d
.sd3:
    mov [V + V_SEG_FEAT + rbx * 4], r13d
    inc ebx
    cmp ebx, 32
    jb .sd1
.tile:
    ; minLog2: (64 << m) < sb_cols; maxLog2: (sb_cols >> m) >= 4
    xor ebx, ebx
.t1:
    mov eax, 64
    mov ecx, ebx
    shl eax, cl
    cmp eax, [V + V_SB_COLS]
    jae .t2
    inc ebx
    jmp .t1
.t2:
    mov r12d, 1
.t3:
    mov eax, [V + V_SB_COLS]
    mov ecx, r12d
    shr eax, cl
    cmp eax, 4
    jb .t4
    inc r12d
    jmp .t3
.t4:
    dec r12d                            ; maxLog2
.t5:
    cmp ebx, r12d
    jge .t6
    HB 1
    test eax, eax
    jz .t6
    inc ebx
    jmp .t5
.t6:
    mov [V + V_TILE_COLS_LOG2], ebx
    HB 1
    mov ebx, eax
    test eax, eax
    jz .t7
    HB 1
    add ebx, eax
.t7:
    mov [V + V_TILE_ROWS_LOG2], ebx
    HB 16
    mov [V + V_HEADER_SIZE], eax
    xor eax, eax
    jmp .ret
.prob:                                  ; read_prob -> eax
    HB 1
    test eax, eax
    jz .pr1
    HB 8
    ret
.pr1:
    mov eax, 255
    ret
.e1:
    mov eax, -1
    jmp .ret
.e2:
    mov eax, -2
    jmp .ret
.e8:
    mov eax, -8
.ret:
    pop r13
    pop r12
    pop rbx
    ret

; setup_quant: quantizzatori per segmento
setup_quant:
    push rbx
    xor ebx, ebx
.s:
    mov eax, [V + V_BASE_Q]
    cmp dword [V + V_SEG_EN], 0
    je .s2
    mov ecx, ebx
    shl ecx, 4
    cmp dword [V + V_SEG_FEAT_EN + rcx], 0
    je .s2
    mov eax, [V + V_SEG_FEAT + rcx]
    cmp dword [V + V_SEG_ABS], 0
    jne .s1
    add eax, [V + V_BASE_Q]
.s1:
    call .clip
.s2:
    mov r8d, eax                        ; q
    lea rdx, [vt_dc_q]
    lea r9, [vt_ac_q]
    mov eax, r8d
    add eax, [V + V_DQ_YDC]
    call .clip
    movzx eax, word [rdx + rax * 2]
    mov [V + V_YQ + rbx * 8], eax
    mov eax, r8d
    call .clip
    movzx eax, word [r9 + rax * 2]
    mov [V + V_YQ + rbx * 8 + 4], eax
    mov eax, r8d
    add eax, [V + V_DQ_UVDC]
    call .clip
    movzx eax, word [rdx + rax * 2]
    mov [V + V_UVQ + rbx * 8], eax
    mov eax, r8d
    add eax, [V + V_DQ_UVAC]
    call .clip
    movzx eax, word [r9 + rax * 2]
    mov [V + V_UVQ + rbx * 8 + 4], eax
    inc ebx
    cmp ebx, 8
    jb .s
    pop rbx
    ret
.clip:
    test eax, eax
    jns .c1
    xor eax, eax
.c1:
    cmp eax, 255
    jle .c2
    mov eax, 255
.c2:
    ret

; vp9_decode_frame: rdi = dati, rsi = byte -> eax = 0 (V.shown = fotogramma da mostrare o -1)
global vp9_decode_frame
vp9_decode_frame:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov r12, rdi
    mov r13, rsi
    mov [V + V_HBUF], rdi
    mov qword [V + V_HPOS], 0
    mov [V + V_HLEN], rsi
    mov edi, [V + V_SHOWN]
    call buf_unref
    mov dword [V + V_SHOWN], -1
    call uncompressed_header
    test eax, eax
    jnz .ret
    cmp dword [V + V_SHOW_EXISTING], 0
    je .f1
    mov eax, [V + V_SHOW_IDX]
    mov eax, [V + V_STORE + rax * 4]
    test eax, eax
    js .e6
    mov [V + V_SHOWN], eax
    imul eax, eax, BF_SIZE
    inc dword [V + V_BUFS + rax + BF_REFS]
    xor eax, eax
    jmp .ret
.f1:
    mov eax, -3
    cmp dword [V + V_HEADER_SIZE], 0
    je .ret
    mov eax, -4
    cmp dword [V + V_SUBX], 1
    jne .ret
    cmp dword [V + V_SUBY], 1
    jne .ret
    cmp dword [V + V_BITDEPTH], 8
    jne .ret
    mov eax, -5
    cmp dword [V + V_WIDTH], VP9_MAXCOLS
    ja .ret
    cmp dword [V + V_INTRA], 0
    jne .f2
    xor ecx, ecx
.f1a:
    mov eax, [V + V_REF_IDX + rcx * 4]
    cmp dword [V + V_STORE + rax * 4], 0
    jl .e6
    inc ecx
    cmp ecx, 3
    jb .f1a
.f2:
    mov rbx, [V + V_HPOS]
    add rbx, 7
    shr rbx, 3                          ; byte dell'intestazione
    mov eax, [V + V_HEADER_SIZE]
    lea rax, [rbx + rax]
    cmp rax, r13
    ja .e7
    mov edi, [V + V_WIDTH]
    mov esi, [V + V_HEIGHT]
    call buf_get
    mov [V + V_CUR], eax
    test eax, eax
    js .e8
    ; probabilita' del contesto
    imul eax, [V + V_CTX_IDX], FC_SIZE
    lea rsi, [V + V_SAVED + rax]
    lea rdi, [V + V_FC]
    mov ecx, FC_SIZE
    rep movsb
    imul eax, [V + V_CTX_IDX], FC2_SIZE
    lea rsi, [V + V_SAVED2 + rax]
    lea rdi, [V + V_FC2]
    mov ecx, FC2_SIZE
    rep movsb
    lea rdi, [V + V_CNT]
    mov ecx, CN_SIZE
    xor eax, eax
    rep stosb
    lea rdi, [V + V_BD]
    lea rsi, [r12 + rbx]
    mov edx, [V + V_HEADER_SIZE]
    call bd_init
    RB 128
    test eax, eax
    jnz .e9
    call compressed_header
    call setup_quant
    mov eax, [V + V_HEADER_SIZE]
    add rbx, rax
    lea rdi, [r12 + rbx]
    mov rsi, r13
    sub rsi, rbx
    call decode_tiles
    test eax, eax
    jnz .e10
    ; adattamento
    cmp dword [V + V_ERROR_RES], 0
    jne .rp
    cmp dword [V + V_PARALLEL], 0
    jne .rp
    imul eax, [V + V_CTX_IDX], FC_SIZE
    lea rsi, [V + V_SAVED + rax]
    lea rdi, [V + V_FC]
    mov ecx, FC_SIZE
    rep movsb
    call adapt_coef_probs
    cmp dword [V + V_INTRA], 0
    jne .rp
    imul eax, [V + V_CTX_IDX], FC2_SIZE
    lea rsi, [V + V_SAVED2 + rax]
    lea rdi, [V + V_FC2]
    mov ecx, FC2_SIZE
    rep movsb
    call adapt_noncoef_probs
.rp:
    cmp dword [V + V_REFRESH_CTX], 0
    je .lf
    mov edi, [V + V_CTX_IDX]
    call save_all
.lf:
    cmp dword [V + V_LF_LEVEL], 0
    je .seg
    call loop_filter
.seg:
    cmp dword [V + V_SEG_EN], 0
    je .refs
    cmp dword [V + V_SEG_MAP], 0
    je .refs
    mov rsi, [V + V_CUR_SEG]
    mov rdi, [V + V_PREV_SEG]
    mov ecx, [V + V_MI_CAP]
    rep movsb
.refs:
    xor ebx, ebx
.r1:
    bt dword [V + V_REFRESH_FLAGS], ebx
    jnc .r2
    mov edi, [V + V_STORE + rbx * 4]
    call buf_unref
    mov eax, [V + V_CUR]
    mov [V + V_STORE + rbx * 4], eax
    imul eax, eax, BF_SIZE
    inc dword [V + V_BUFS + rax + BF_REFS]
    mov eax, [V + V_WIDTH]
    mov [V + V_REF_W + rbx * 4], eax
    mov eax, [V + V_HEIGHT]
    mov [V + V_REF_H + rbx * 4], eax
.r2:
    inc ebx
    cmp ebx, 8
    jb .r1
    cmp dword [V + V_SHOW_FRAME], 0
    je .r3
    mov eax, [V + V_CUR]
    mov [V + V_SHOWN], eax
    imul eax, eax, BF_SIZE
    inc dword [V + V_BUFS + rax + BF_REFS]
.r3:
    mov edi, [V + V_CUR]
    call buf_unref
    mov rax, [V + V_MI]
    mov rcx, [V + V_PREV_MI]
    mov [V + V_MI], rcx
    mov [V + V_PREV_MI], rax
    xor eax, eax
    jmp .ret
.e6:
    mov eax, -6
    jmp .ret
.e7:
    mov eax, -7
    jmp .ret
.e8:
    mov eax, -8
    jmp .ret
.e9:
    mov edi, [V + V_CUR]
    call buf_unref
    mov eax, -9
    jmp .ret
.e10:
    mov edi, [V + V_CUR]
    call buf_unref
    mov eax, -10
.ret:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; vp9_reset: dimentica i fotogrammi (nuovo video)
global vp9_reset
vp9_reset:
    xor ecx, ecx
.l:
    imul eax, ecx, BF_SIZE
    mov dword [V + V_BUFS + rax + BF_REFS], 0
    inc ecx
    cmp ecx, VP9_NBUF
    jb .l
    xor ecx, ecx
.s:
    mov dword [V + V_STORE + rcx * 4], -1
    inc ecx
    cmp ecx, 8
    jb .s
    mov dword [V + V_SHOWN], -1
    mov dword [V + V_CUR], -1
    mov dword [V + V_FIRST_SIZE], 1
    mov dword [V + V_FRAME_TYPE], 0
    lea rax, [vp_coef]
    mov [V + V_COEF], rax
    lea rax, [vp_tc]
    mov [V + V_TOKEN_CACHE], rax
    ret
global vp9_init_tables
vp9_init_tables:
    jmp vp9_reset

; vp9_decode_chunk: rdi = dati, rsi = byte, rdx = funzione per ogni fotogramma mostrato (o 0)
;   -> eax = 0 o errore. Gestisce i superframe (allegato B).
global vp9_decode_chunk
vp9_decode_chunk:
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
    mov eax, -1
    test r13, r13
    jz .ret
    movzx ebx, byte [r12 + r13 - 1]     ; ultimo byte
    mov eax, ebx
    and eax, 0xe0
    cmp eax, 0xc0
    jne .single
    mov ebp, ebx
    shr ebp, 3
    and ebp, 3
    inc ebp                             ; byte per dimensione
    mov r15d, ebx
    and r15d, 7
    inc r15d                            ; fotogrammi
    mov eax, r15d
    imul eax, ebp
    add eax, 2                          ; byte dell'indice
    cmp rax, r13
    ja .single
    mov rcx, r13
    sub rcx, rax
    cmp [r12 + rcx], bl
    jne .single
    ; [rsp]: posizione nell'indice; r13 = fine dei dati dei fotogrammi
    lea rdx, [r12 + rcx + 1]
    mov [rsp], rdx
    mov r13, rcx
    xor ebx, ebx                        ; scostamento
.sf:
    test r15d, r15d
    jz .ok
    mov rdx, [rsp]
    xor eax, eax
    mov ecx, ebp
.sz:
    dec ecx
    movzx r8d, byte [rdx + rcx]
    shl eax, 8
    or eax, r8d
    test ecx, ecx
    jnz .sz
    add rdx, rbp
    mov [rsp], rdx
    dec r15d
    lea rcx, [rbx + rax]
    cmp rcx, r13
    ja .bad
    test eax, eax
    jz .sf
    push rax
    push rax
    lea rdi, [r12 + rbx]
    mov esi, eax
    call vp9_decode_frame
    pop rcx
    pop rcx
    test eax, eax
    jnz .ret
    add rbx, rcx
    call .show
    jmp .sf
.single:
    mov rdi, r12
    mov rsi, r13
    call vp9_decode_frame
    test eax, eax
    jnz .ret
    call .show
.ok:
    xor eax, eax
    jmp .ret
.bad:
    mov eax, -1
.ret:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.show:
    cmp dword [V + V_SHOWN], 0
    jl .s1
    test r14, r14
    jz .s1
    sub rsp, 8
    call r14
    add rsp, 8
.s1:
    ret

; =============================================================================
;  Prove: girino --vp8 FILE con un IVF "VP90" o un WebM V_VP9
; =============================================================================
section .bss
vp_out:     resq 1                      ; memoria per un fotogramma in I420
vp_outsz:   resq 1
section .text

; vp9_dump: scrive V.bufs[V.shown] in I420 (parte visibile) sull'uscita standard
global vp9_dump
vp9_dump:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov eax, [V + V_SHOWN]
    test eax, eax
    js .r
    imul eax, eax, BF_SIZE
    lea rbx, [V + V_BUFS + rax]
    mov r12d, [rbx + BF_W]
    mov r13d, [rbx + BF_H]
    mov eax, r12d
    imul eax, r13d
    lea rax, [rax * 2 + rax]            ; abbondante: 3 * w * h
    cmp rax, [vp_outsz]
    jbe .have
    push rax
    mov rdi, [vp_out]
    mov rsi, [vp_outsz]
    call vp_munmap
    pop rsi
    mov [vp_outsz], rsi
    call vp_mmap
    mov [vp_out], rax
    test rax, rax
    jz .r
.have:
    mov rdi, [vp_out]
    mov rsi, [rbx + BF_P]
    movsxd r8, dword [rbx + BF_STRIDE]
    mov ecx, r12d
    mov edx, r13d
    call .plane
    lea r14d, [r12 + 1]
    shr r14d, 1
    lea r15d, [r13 + 1]
    shr r15d, 1
    mov rsi, [rbx + BF_P + 8]
    movsxd r8, dword [rbx + BF_CSTRIDE]
    mov ecx, r14d
    mov edx, r15d
    call .plane
    mov rsi, [rbx + BF_P + 16]
    movsxd r8, dword [rbx + BF_CSTRIDE]
    mov ecx, r14d
    mov edx, r15d
    call .plane
    mov rsi, [vp_out]
    mov rdx, rdi
    sub rdx, rsi
.w:
    test rdx, rdx
    jle .r
    push rsi
    push rdx
    mov edi, 1
    mov eax, 1
    syscall
    pop rdx
    pop rsi
    test rax, rax
    jle .r
    add rsi, rax
    sub rdx, rax
    jmp .w
.r:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.plane:                                 ; rdi avanza, rsi = piano, ecx = larghezza, edx = righe, r8 = passo
    test edx, edx
    jz .pr
    push rsi
    push rcx
    rep movsb
    pop rcx
    pop rsi
    add rsi, r8
    dec edx
    jmp .plane
.pr:
    ret

; vp9_ivf: rdi = file IVF, rsi = byte -> eax = 0 se tutto decodificato
global vp9_ivf
vp9_ivf:
    push rbx
    push r12
    push r13
    mov r12, rdi
    lea r13, [rdi + rsi]
    call vp9_reset
    movzx eax, word [r12 + 6]
    add r12, rax
.fr:
    lea rax, [r12 + 12]
    cmp rax, r13
    ja .done
    mov ebx, [r12]
    add r12, 12
    lea rax, [r12 + rbx]
    cmp rax, r13
    ja .done
    mov rdi, r12
    mov rsi, rbx
    lea rdx, [vp9_dump]
    call vp9_decode_chunk
    test eax, eax
    jnz .bad
    add r12, rbx
    jmp .fr
.done:
    xor eax, eax
    jmp .r
.bad:
    mov eax, 1
.r:
    pop r13
    pop r12
    pop rbx
    ret

; =============================================================================
;  Servizi per media.asm
; =============================================================================
; vp9_is_key: rdi = pacchetto, rsi = byte -> eax = 1 se inizia con un fotogramma chiave
global vp9_is_key
vp9_is_key:
    xor eax, eax
    test rsi, rsi
    jz .r
    movzx ecx, byte [rdi]
    mov edx, ecx
    and edx, 0xc0
    cmp edx, 0x80                       ; frame_marker = 2
    jne .r
    mov edx, ecx
    shr edx, 4
    and edx, 3                          ; profilo = (alto << 1) | basso: bit 5 basso, bit 4 alto
    cmp edx, 3
    jne .p
    shl ecx, 1                          ; profilo 3: un bit riservato in piu'
.p:
    test ecx, 0x08                      ; show_existing_frame
    jnz .r
    test ecx, 0x04                      ; frame_type: 0 = chiave
    jnz .r
    mov eax, 1
.r:
    ret

; vp9_planes: rdi = 7 qword (y, u, v, passo y, passo uv, larghezza, altezza)
;   del fotogramma mostrato -> eax = 1, o 0 se non ce n'e'
global vp9_planes
vp9_planes:
    xor eax, eax
    mov ecx, [V + V_SHOWN]
    test ecx, ecx
    js .r
    imul ecx, ecx, BF_SIZE
    lea rsi, [V + V_BUFS + rcx]
    mov rax, [rsi + BF_P]
    mov [rdi], rax
    mov rax, [rsi + BF_P + 8]
    mov [rdi + 8], rax
    mov rax, [rsi + BF_P + 16]
    mov [rdi + 16], rax
    movsxd rax, dword [rsi + BF_STRIDE]
    mov [rdi + 24], rax
    movsxd rax, dword [rsi + BF_CSTRIDE]
    mov [rdi + 32], rax
    movsxd rax, dword [rsi + BF_W]
    mov [rdi + 40], rax
    movsxd rax, dword [rsi + BF_H]
    mov [rdi + 48], rax
    mov eax, 1
.r:
    ret
