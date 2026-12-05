; =============================================================================
;  Girino - vp8l.asm: WebP senza perdita (VP8L, RFC 9649)
;
;  vp8l_decode(rdi = dati del pezzo VP8L, rsi = byte) -> rax = pixel ARGB, edx = larghezza, ecx = altezza
;  vp8l_alpha(rdi, rsi, edx = larghezza, ecx = altezza, r8 = uscita 1 byte/pixel) -> eax = 1 se ok
;    (il canale alfa compresso di una WebP con perdita: flusso VP8L senza intestazione, conta il verde)
;  Codici prefissi canonici (tabella rapida a 8 bit), cache dei colori, LZ77 con la mappa delle
;  distanze 2D, codici a gruppi (immagine dei meta-codici) e le quattro trasformazioni inverse.
; =============================================================================
bits 64
default rel
%include "g.inc"

global vp8l_decode, vp8l_alpha
extern img_alloc

MAXPIX      equ 16 * 1024 * 1024
HC_SINGLE   equ 0               ; dword: simbolo unico (-1 = no)
HC_COUNT    equ 4               ; word x 16: codici per lunghezza
HC_FAST     equ 64              ; dword x 256: simbolo | lunghezza << 16 (0 = via lenta)
HC_SYM      equ 1088            ; word x HC_ALPHA: simboli in ordine canonico
HC_ALPHA    equ 2328            ; 256 + 24 + 2048
HC_SIZE     equ HC_SYM + HC_ALPHA * 2 + 16
GRP_SIZE    equ HC_SIZE * 5

section .rodata
cl_order:   db 17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15
; mappa delle distanze: (yi << 4) | (8 - xi)
plane:      db 0x18, 0x07, 0x17, 0x19, 0x28, 0x06, 0x27, 0x29, 0x16, 0x1a
            db 0x26, 0x2a, 0x38, 0x05, 0x37, 0x39, 0x15, 0x1b, 0x36, 0x3a
            db 0x25, 0x2b, 0x48, 0x04, 0x47, 0x49, 0x14, 0x1c, 0x35, 0x3b
            db 0x46, 0x4a, 0x24, 0x2c, 0x58, 0x45, 0x4b, 0x34, 0x3c, 0x03
            db 0x57, 0x59, 0x13, 0x1d, 0x56, 0x5a, 0x23, 0x2d, 0x44, 0x4c
            db 0x55, 0x5b, 0x33, 0x3d, 0x68, 0x02, 0x67, 0x69, 0x12, 0x1e
            db 0x66, 0x6a, 0x22, 0x2e, 0x54, 0x5c, 0x43, 0x4d, 0x65, 0x6b
            db 0x32, 0x3e, 0x78, 0x01, 0x77, 0x79, 0x53, 0x5d, 0x11, 0x1f
            db 0x64, 0x6c, 0x42, 0x4e, 0x76, 0x7a, 0x21, 0x2f, 0x75, 0x7b
            db 0x31, 0x3f, 0x63, 0x6d, 0x52, 0x5e, 0x00, 0x74, 0x7c, 0x41
            db 0x4f, 0x10, 0x20, 0x62, 0x6e, 0x30, 0x73, 0x7d, 0x51, 0x5f
            db 0x40, 0x72, 0x7e, 0x61, 0x6f, 0x50, 0x71, 0x7f, 0x60, 0x70

section .bss
b_p:        resq 1              ; lettore di bit (dal meno significativo)
b_end:      resq 1
b_buf:      resq 1
b_cnt:      resd 1
b_err:      resd 1
b_ph:       resd 1
lens:       resw HC_ALPHA
cl_code:    resb HC_SIZE        ; codice delle lunghezze dei codici
tr_n:       resd 1              ; trasformazioni lette
tr_type:    resd 4
tr_bits:    resd 4
tr_w:       resd 4              ; larghezza dell'immagine quando la trasformazione si applica
tr_data:    resq 4              ; sotto-immagine (o tavolozza)
tr_size:    resd 4              ; colori della tavolozza
tr_h:       resd 1              ; altezza dell'immagine

section .text

; ---------------------------------------------------------------------------
;  Bit
; ---------------------------------------------------------------------------
b_fill:
    mov ecx, [b_cnt]
.l:
    cmp ecx, 56
    ja .r
    mov rax, [b_p]
    cmp rax, [b_end]
    jae .eof
    movzx edx, byte [rax]
    inc qword [b_p]
    shl rdx, cl
    or [b_buf], rdx
    add ecx, 8
    jmp .l
.eof:
    cmp ecx, 32                 ; finiti i dati: zeri finti (b_ph), guasto solo se li si consuma
    jae .r
    add ecx, 32
    add dword [b_ph], 32
    cmp dword [b_ph], 256       ; si legge ben oltre la fine: basta
    jb .r
    mov dword [b_err], 1
.r:
    mov [b_cnt], ecx
    ret

; b_bad: -> ZF = 0 se si sono letti bit oltre la fine dei dati (o c'e' stato un guasto)
b_bad:
    push rax
    mov eax, [b_cnt]
    cmp eax, [b_ph]
    jae .ok
    mov dword [b_err], 1
.ok:
    cmp dword [b_err], 0
    pop rax
    ret

; getbits: ecx = n (0..24) -> eax (tiene tutti gli altri registri tranne rax)
getbits:
    push rcx
    push rdx
    cmp [b_cnt], ecx
    jae .h
    push rcx
    call b_fill
    pop rcx
.h:
    mov rax, [b_buf]
    shr qword [b_buf], cl
    sub [b_cnt], ecx
    mov edx, 1
    shl rdx, cl
    dec rdx
    and rax, rdx
    pop rdx
    pop rcx
    ret

%macro GETB 1
    mov ecx, %1
    call getbits
%endmacro

; ---------------------------------------------------------------------------
;  Codici prefissi
; ---------------------------------------------------------------------------
; hc_build: rdi = codice, esi = alfabeto (lunghezze in lens) -> CF se non valido
hc_build:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12d, esi
    lea rdi, [rbx + HC_COUNT]
    xor eax, eax
    mov ecx, 8
    rep stosd
    lea rdi, [rbx + HC_FAST]
    mov ecx, 256
    rep stosd
    mov dword [rbx + HC_SINGLE], -1
    xor ecx, ecx                ; conta per lunghezza, e un simbolo qualunque
    xor r13d, r13d              ; simboli con lunghezza
    mov r8d, -1
.c:
    cmp ecx, r12d
    jae .cd
    movzx eax, word [lens + rcx * 2]
    test eax, eax
    jz .cn
    cmp eax, 15
    ja .bad
    inc word [rbx + HC_COUNT + rax * 2]
    inc r13d
    mov r8d, ecx
.cn:
    inc ecx
    jmp .c
.cd:
    test r13d, r13d
    jz .zero
    cmp r13d, 1
    jne .multi
    mov [rbx + HC_SINGLE], r8d  ; un simbolo solo: zero bit
    jmp .ok
.zero:                          ; nessun simbolo: si legge sempre 0
    mov dword [rbx + HC_SINGLE], 0
    jmp .ok
.multi:
    ; posizioni di partenza per lunghezza (simboli in ordine canonico)
    sub rsp, 64
    xor eax, eax
    mov ecx, 1
.o:
    mov [rsp + rcx * 4], eax
    movzx edx, word [rbx + HC_COUNT + rcx * 2]
    add eax, edx
    inc ecx
    cmp ecx, 16
    jb .o
    xor ecx, ecx
.s:
    cmp ecx, r12d
    jae .sd
    movzx eax, word [lens + rcx * 2]
    test eax, eax
    jz .sn
    mov edx, [rsp + rax * 4]
    mov [rbx + HC_SYM + rdx * 2], cx
    inc dword [rsp + rax * 4]
.sn:
    inc ecx
    jmp .s
.sd:
    add rsp, 64
    ; tabella rapida: codici canonici fino a 8 bit, rovesciati (il flusso e' dal bit basso)
    xor r9d, r9d                ; codice
    xor r10d, r10d              ; indice nei simboli
    mov ecx, 1                  ; lunghezza
.fl:
    cmp ecx, 8
    ja .ok
    movzx r11d, word [rbx + HC_COUNT + rcx * 2]
.fs:
    test r11d, r11d
    jz .fln
    ; rovescia r9d su ecx bit
    xor eax, eax
    mov edx, r9d
    push rcx
.rv:
    shl eax, 1
    mov r8d, edx
    and r8d, 1
    or eax, r8d
    shr edx, 1
    dec ecx
    jnz .rv
    pop rcx
    movzx edx, word [rbx + HC_SYM + r10 * 2]
    mov r8d, ecx
    shl r8d, 16
    or edx, r8d
    mov r8d, 1
    shl r8d, cl                 ; passo
.ff:
    cmp eax, 256
    jae .ffd
    mov [rbx + HC_FAST + rax * 4], edx
    add eax, r8d
    jmp .ff
.ffd:
    inc r9d
    inc r10d
    dec r11d
    jmp .fs
.fln:
    shl r9d, 1
    inc ecx
    jmp .fl
.ok:
    clc
    jmp .r
.bad:
    stc
.r:
    pop r13
    pop r12
    pop rbx
    ret

; hc_read: rdi = codice -> eax = simbolo (tiene rbx, rsi, rdi, r8-r15)
hc_read:
    mov eax, [rdi + HC_SINGLE]
    cmp eax, -1
    jne .r
    cmp dword [b_cnt], 16
    jae .h
    push rdi
    push rsi
    call b_fill
    pop rsi
    pop rdi
.h:
    mov rax, [b_buf]
    movzx ecx, al
    mov eax, [rdi + HC_FAST + rcx * 4]
    test eax, eax
    jz .slow
    mov ecx, eax
    shr ecx, 16
    shr qword [b_buf], cl
    sub [b_cnt], ecx
    and eax, 0xFFFF
.r:
    ret
.slow:                          ; un bit alla volta (canonico)
    push rbx
    push rdx
    push r12
    xor edx, edx                ; codice
    xor ebx, ebx                ; primo codice della lunghezza
    xor r12d, r12d              ; indice
    mov ecx, 1
.sl:
    mov rax, [b_buf]
    and eax, 1
    shl edx, 1
    or edx, eax
    shr qword [b_buf], 1
    dec dword [b_cnt]
    movzx eax, word [rdi + HC_COUNT + rcx * 2]
    mov r11d, edx
    sub r11d, ebx
    cmp r11d, eax
    jb .found
    add r12d, eax
    add ebx, eax
    shl ebx, 1
    inc ecx
    cmp ecx, 15
    jbe .sl
    mov dword [b_err], 1
    xor eax, eax
    jmp .sr
.found:
    add r12d, r11d
    movzx eax, word [rdi + HC_SYM + r12 * 2]
.sr:
    pop r12
    pop rdx
    pop rbx
    ret

; hc_read_code: rdi = codice, esi = alfabeto -> letto dal flusso (CF se guasto)
hc_read_code:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12d, esi
    lea rdi, [lens]
    xor eax, eax
    mov ecx, HC_ALPHA / 2
    rep stosd
    GETB 1
    test eax, eax
    jz .normal
    GETB 1                      ; semplice: 1 o 2 simboli
    mov r13d, eax
    GETB 1
    mov ecx, 1
    test eax, eax
    jz .s1
    mov ecx, 8
.s1:
    call getbits
    cmp eax, r12d
    jae .bad
    mov word [lens + rax * 2], 1
    test r13d, r13d
    jz .build
    GETB 8
    cmp eax, r12d
    jae .bad
    mov word [lens + rax * 2], 1
    jmp .build
.normal:
    GETB 4
    lea r13d, [rax + 4]         ; lunghezze del codice delle lunghezze
    cmp r13d, 19
    ja .bad
    xor r14d, r14d
.cl:
    cmp r14d, r13d
    jae .cld
    GETB 3
    movzx ecx, byte [cl_order + r14]
    mov [lens + rcx * 2], ax
    inc r14d
    jmp .cl
.cld:
    lea rdi, [cl_code]
    mov esi, 19
    call hc_build
    jc .bad
    lea rdi, [lens]             ; ora le lunghezze vere
    xor eax, eax
    mov ecx, HC_ALPHA / 2
    rep stosd
    mov r15d, r12d              ; simboli da leggere al massimo
    GETB 1
    test eax, eax
    jz .nomax
    GETB 3
    lea ecx, [rax * 2 + 2]
    call getbits
    lea r15d, [rax + 2]
    cmp r15d, r12d
    ja .bad
.nomax:
    xor r14d, r14d              ; simbolo
    mov r13d, 8                 ; lunghezza precedente
.ln:
    cmp r14d, r12d
    jae .build
    test r15d, r15d
    jz .build
    dec r15d
    lea rdi, [cl_code]
    call hc_read
    cmp eax, 16
    jae .rep
    mov [lens + r14 * 2], ax
    inc r14d
    test eax, eax
    jz .ln
    mov r13d, eax
    jmp .ln
.rep:
    mov r8d, r13d               ; 16: ripete la precedente
    cmp eax, 16
    jne .z
    GETB 2
    add eax, 3
    jmp .fill
.z:
    xor r8d, r8d
    cmp eax, 17
    jne .z18
    GETB 3
    add eax, 3
    jmp .fill
.z18:
    GETB 7
    add eax, 11
.fill:
    lea ecx, [r14 + rax]
    cmp ecx, r12d
    ja .bad
.f:
    test eax, eax
    jz .ln
    mov [lens + r14 * 2], r8w
    inc r14d
    dec eax
    jmp .f
.build:
    call b_bad
    jne .bad
    mov rdi, rbx
    mov esi, r12d
    call hc_build
    jmp .r
.bad:
    stc
.r:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ---------------------------------------------------------------------------
;  Un'immagine (flusso di entropia)
; ---------------------------------------------------------------------------
; lz_val: eax = codice prefisso -> eax = valore (lunghezza o distanza)
lz_val:
    cmp eax, 4
    jae .x
    inc eax
    ret
.x:
    push rbx
    mov ebx, eax
    lea ecx, [rax - 2]
    shr ecx, 1                  ; bit in piu'
    mov eax, ebx
    and eax, 1
    add eax, 2
    shl eax, cl
    mov ebx, eax
    call getbits
    lea eax, [rbx + rax + 1]
    pop rbx
    ret

; img_stream: edi = larghezza, esi = altezza, edx = 1 per l'immagine principale (meta-codici)
; -> rax = pixel (img_alloc, 0 se guasto)
img_stream:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 120
    mov [rsp], edi              ; larghezza
    mov [rsp + 4], esi          ; altezza
    mov [rsp + 8], edx
    mov qword [rsp + 16], 0     ; pixel
    mov qword [rsp + 24], 0     ; cache
    mov dword [rsp + 32], 0     ; bit della cache
    mov qword [rsp + 40], 0     ; immagine dei meta-codici
    mov dword [rsp + 48], 0     ; suoi bit
    mov dword [rsp + 52], 1     ; gruppi
    mov qword [rsp + 56], 0     ; codici
    mov dword [rsp + 64], 0     ; larghezza dei meta
    GETB 1                      ; cache dei colori
    test eax, eax
    jz .nocache
    GETB 4
    cmp eax, 1
    jb .fail
    cmp eax, 11
    ja .fail
    mov [rsp + 32], eax
    mov ecx, eax
    mov edi, 4
    shl edi, cl
    call img_alloc
    test rax, rax
    jz .fail
    mov [rsp + 24], rax
.nocache:
    cmp dword [rsp + 8], 0
    je .nometa
    GETB 1
    test eax, eax
    jz .nometa
    GETB 3
    add eax, 2
    mov [rsp + 48], eax
    mov ecx, eax
    mov edi, [rsp]
    mov eax, 1
    shl eax, cl
    dec eax
    add edi, eax
    shr edi, cl
    mov [rsp + 64], edi
    mov esi, [rsp + 4]
    add esi, eax
    shr esi, cl
    xor edx, edx
    call img_stream
    test rax, rax
    jz .fail
    mov [rsp + 40], rax
    ; gruppi = massimo meta-codice + 1
    mov ecx, [rsp + 48]
    mov esi, [rsp + 4]
    mov eax, 1
    shl eax, cl
    dec eax
    add esi, eax
    shr esi, cl
    imul esi, [rsp + 64]
    xor edx, edx
    xor ecx, ecx
.mx:
    cmp ecx, esi
    jae .mxd
    mov eax, [rax + rcx * 4]
    mov rax, [rsp + 40]
    mov eax, [rax + rcx * 4]
    shr eax, 8
    and eax, 0xFFFF
    cmp eax, edx
    jbe .mn
    mov edx, eax
.mn:
    inc ecx
    mov rax, [rsp + 40]
    jmp .mx
.mxd:
    inc edx
    mov [rsp + 52], edx
.nometa:
    ; i codici di tutti i gruppi
    mov edi, [rsp + 52]
    imul rdi, rdi, GRP_SIZE
    call img_alloc
    test rax, rax
    jz .fail
    mov [rsp + 56], rax
    mov r12, rax
    xor r13d, r13d
.grp:
    cmp r13d, [rsp + 52]
    jae .grpd
    mov esi, 256 + 24           ; verde + lunghezze + cache
    mov ecx, [rsp + 32]
    test ecx, ecx
    jz .g0
    mov eax, 1
    shl eax, cl
    add esi, eax
.g0:
    mov rdi, r12
    call hc_read_code
    jc .fail
    lea rdi, [r12 + HC_SIZE]
    mov esi, 256
    call hc_read_code
    jc .fail
    lea rdi, [r12 + HC_SIZE * 2]
    mov esi, 256
    call hc_read_code
    jc .fail
    lea rdi, [r12 + HC_SIZE * 3]
    mov esi, 256
    call hc_read_code
    jc .fail
    lea rdi, [r12 + HC_SIZE * 4]
    mov esi, 40
    call hc_read_code
    jc .fail
    add r12, GRP_SIZE
    inc r13d
    jmp .grp
.grpd:
    ; i pixel
    mov edi, [rsp]
    imul edi, [rsp + 4]
    cmp edi, MAXPIX
    ja .fail
    shl rdi, 2
    call img_alloc
    test rax, rax
    jz .fail
    mov [rsp + 16], rax
    mov r14, rax                ; posizione
    mov r15d, [rsp]
    imul r15d, [rsp + 4]
    lea r15, [rax + r15 * 4]    ; fine
    xor ebx, ebx                ; x
    xor ebp, ebp                ; y
    mov r12, [rsp + 56]         ; gruppo attuale
    mov [rsp + 72], r14         ; primo pixel non ancora nella cache
.px:
    cmp r14, r15
    jae .done
    call b_bad
    jne .fail
    cmp qword [rsp + 40], 0     ; gruppo del blocco
    je .g
    mov ecx, [rsp + 48]
    mov eax, ebp
    shr eax, cl
    imul eax, [rsp + 64]
    mov edx, ebx
    shr edx, cl
    add eax, edx
    mov rdx, [rsp + 40]
    mov eax, [rdx + rax * 4]
    shr eax, 8
    and eax, 0xFFFF
    imul rax, rax, GRP_SIZE
    add rax, [rsp + 56]
    mov r12, rax
.g:
    mov rdi, r12
    call hc_read
    cmp eax, 256
    jb .lit
    cmp eax, 256 + 24
    jb .copy
    ; dalla cache
    sub eax, 256 + 24
    mov rdx, [rsp + 24]
    test rdx, rdx
    jz .fail
    call .cache_up              ; i pixel prima entrano nella cache
    mov eax, [rdx + rax * 4]
    mov [r14], eax
    jmp .adv1
.lit:
    mov r13d, eax               ; verde
    lea rdi, [r12 + HC_SIZE]
    call hc_read
    shl eax, 16
    or r13d, eax                ; rosso (verde << 8 dopo)
    lea rdi, [r12 + HC_SIZE * 2]
    call hc_read
    mov r8d, eax                ; blu
    lea rdi, [r12 + HC_SIZE * 3]
    call hc_read
    shl eax, 24
    mov ecx, r13d
    and ecx, 0xFF
    shl ecx, 8
    or eax, ecx
    and r13d, 0xFF0000
    or eax, r13d
    or eax, r8d
    mov [r14], eax
.adv1:
    add r14, 4
    inc ebx
    cmp ebx, [rsp]
    jb .px
    xor ebx, ebx
    inc ebp
    jmp .px
.copy:
    sub eax, 256
    call lz_val
    mov r13d, eax               ; lunghezza
    lea rdi, [r12 + HC_SIZE * 4]
    call hc_read
    call lz_val                 ; codice della distanza
    cmp eax, 120
    ja .far
    dec eax
    movzx eax, byte [plane + rax]
    mov ecx, eax
    shr ecx, 4                  ; yi
    and eax, 15
    neg eax
    add eax, 8                  ; xi
    imul ecx, [rsp]
    add eax, ecx
    cmp eax, 1
    jge .dok
    mov eax, 1
    jmp .dok
.far:
    sub eax, 120
.dok:
    movsxd rax, eax
    shl rax, 2
    mov rsi, r14
    sub rsi, rax
    cmp rsi, [rsp + 16]
    jb .fail
    mov eax, r13d
    shl rax, 2
    add rax, r14
    cmp rax, r15
    jbe .cl
    mov rax, r15
.cl:
    cmp r14, rax
    jae .cpd
    mov ecx, [rsi]
    mov [r14], ecx
    add rsi, 4
    add r14, 4
    inc ebx
    cmp ebx, [rsp]
    jb .cl
    xor ebx, ebx
    inc ebp
    jmp .cl
.cpd:
    jmp .px
.done:
    mov rax, [rsp + 16]
    jmp .out
.fail:
    mov rdi, [rsp + 16]
    test rdi, rdi
    jz .f0
    mov esi, [rsp]
    imul esi, [rsp + 4]
    shl rsi, 2
    call vfree
.f0:
    xor eax, eax
.out:
    mov [rsp + 80], rax
    mov rdi, [rsp + 24]         ; via cache, meta e codici
    test rdi, rdi
    jz .o1
    mov ecx, [rsp + 32]
    mov esi, 4
    shl esi, cl
    call vfree
.o1:
    mov rdi, [rsp + 40]
    test rdi, rdi
    jz .o2
    mov ecx, [rsp + 48]
    mov esi, [rsp + 4]
    mov eax, 1
    shl eax, cl
    dec eax
    add esi, eax
    shr esi, cl
    imul esi, [rsp + 64]
    shl rsi, 2
    call vfree
.o2:
    mov rdi, [rsp + 56]
    test rdi, rdi
    jz .o3
    mov esi, [rsp + 52]
    imul rsi, rsi, GRP_SIZE
    call vfree
.o3:
    mov rax, [rsp + 80]
    add rsp, 120
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
; .cache_up: inserisce nella cache i pixel da [rsp+72] fino a r14 escluso (rdx = cache)
; (lo stack ha il ritorno: i locali sono a +8). Tiene eax e rdx.
.cache_up:
    push rax
    mov rsi, [rsp + 16 + 72]
    mov ecx, 32
    sub ecx, [rsp + 16 + 32]
.cu:
    cmp rsi, r14
    jae .cud
    mov eax, [rsi]
    mov r8d, eax
    imul eax, eax, 0x1e35a7bd
    shr eax, cl
    mov [rdx + rax * 4], r8d
    add rsi, 4
    jmp .cu
.cud:
    mov [rsp + 16 + 72], r14
    pop rax
    ret

; vfree: rdi = memoria, rsi = byte
vfree:
    add rsi, 4095
    and rsi, -4096
    SYS 11
    ret

; ---------------------------------------------------------------------------
;  Trasformazioni
; ---------------------------------------------------------------------------
; read_transforms: edi = larghezza -> eax = larghezza per il flusso principale (CF se guasto)
read_transforms:
    push rbx
    push r12
    push r13
    mov r12d, edi
    mov dword [tr_n], 0
.l:
    GETB 1
    test eax, eax
    jz .done
    cmp dword [tr_n], 4
    jae .bad
    GETB 2
    mov r13d, [tr_n]
    mov [tr_type + r13 * 4], eax
    mov [tr_w + r13 * 4], r12d
    mov qword [tr_data + r13 * 8], 0
    inc dword [tr_n]
    cmp eax, 2
    je .l                       ; sottrai il verde: niente dati
    cmp eax, 3
    je .idx
    GETB 3                      ; predittori o colore: blocchi 2^bits
    add eax, 2
    mov [tr_bits + r13 * 4], eax
    mov ecx, eax
    mov edx, 1
    shl edx, cl
    dec edx
    lea edi, [r12 + rdx]
    shr edi, cl
    mov esi, [tr_h]
    add esi, edx
    shr esi, cl
    xor edx, edx
    call img_stream
    test rax, rax
    jz .bad
    mov [tr_data + r13 * 8], rax
    jmp .l
.idx:
    GETB 8
    inc eax
    mov [tr_size + r13 * 4], eax
    mov edi, eax
    mov esi, 1
    xor edx, edx
    call img_stream
    test rax, rax
    jz .bad
    mov [tr_data + r13 * 8], rax
    mov ecx, [tr_size + r13 * 4]    ; tavolozza a differenze
    mov edx, 1
.dl:
    cmp edx, ecx
    jae .dd
    mov r8d, [rax + rdx * 4 - 4]
    mov r9d, [rax + rdx * 4]
    call add_px
    mov [rax + rdx * 4], r9d
    inc edx
    jmp .dl
.dd:
    mov eax, [tr_size + r13 * 4]
    xor ecx, ecx
    cmp eax, 16
    ja .wb
    mov ecx, 1
    cmp eax, 4
    ja .wb
    mov ecx, 2
    cmp eax, 2
    ja .wb
    mov ecx, 3
.wb:
    mov [tr_bits + r13 * 4], ecx
    mov eax, 1
    shl eax, cl
    dec eax
    add r12d, eax
    shr r12d, cl
    jmp .l
.done:
    mov eax, r12d
    clc
    jmp .r
.bad:
    stc
.r:
    pop r13
    pop r12
    pop rbx
    ret

; add_px: r9d += r8d canale per canale (mod 256) -> r9d (tiene gli altri)
add_px:
    push rax
    push rcx
    mov eax, r9d
    and eax, 0x00FF00FF
    mov ecx, r8d
    and ecx, 0x00FF00FF
    add eax, ecx
    and eax, 0x00FF00FF
    and r9d, 0xFF00FF00
    and r8d, 0xFF00FF00
    add r9d, r8d
    and r9d, 0xFF00FF00
    or r9d, eax
    pop rcx
    pop rax
    ret

; avg2: r8d, r9d -> eax = media canale per canale
avg2:
    mov eax, r8d
    xor eax, r9d
    and eax, 0xFEFEFEFE
    shr eax, 1
    push rcx
    mov ecx, r8d
    and ecx, r9d
    add eax, ecx
    pop rcx
    ret

; inverse: applica le trasformazioni a rovescio. rdi = pixel (larghezza ridotta), esi = altezza
; -> rax = pixel finali (larghezza piena)
inverse:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    sub rsp, 40
    mov r12, rdi
    mov r13d, esi
    mov ebx, [tr_n]
.l:
    test ebx, ebx
    jz .done
    dec ebx
    mov eax, [tr_type + rbx * 4]
    cmp eax, 0
    je .pred
    cmp eax, 1
    je .color
    cmp eax, 2
    je .green
    ; tavolozza: da indici impacchettati a colori, larghezza piena
    mov r14d, [tr_w + rbx * 4]
    mov edi, r14d
    imul edi, r13d
    shl rdi, 2
    call img_alloc
    test rax, rax
    jz .fail
    mov r15, rax
    mov ecx, [tr_bits + rbx * 4]
    mov [rsp], ecx
    mov eax, r14d               ; larghezza ridotta
    mov edx, 1
    shl edx, cl
    dec edx
    add eax, edx
    shr eax, cl
    mov [rsp + 4], eax
    mov eax, 8                  ; bit per indice
    shr eax, cl
    mov [rsp + 8], eax
    xor r8d, r8d                ; y
.iy:
    cmp r8d, r13d
    jae .idone
    xor r9d, r9d                ; x
.ix:
    cmp r9d, r14d
    jae .iyn
    mov ecx, [rsp]
    mov eax, r9d
    shr eax, cl
    mov edx, r8d
    imul edx, [rsp + 4]
    add eax, edx
    mov eax, [r12 + rax * 4]
    shr eax, 8
    and eax, 0xFF               ; il verde porta gli indici
    mov edx, 1
    shl edx, cl
    dec edx
    and edx, r9d
    imul edx, [rsp + 8]
    mov ecx, edx
    shr eax, cl
    mov ecx, [rsp + 8]
    mov edx, 1
    shl edx, cl
    dec edx
    and eax, edx
    xor edx, edx
    cmp eax, [tr_size + rbx * 4]
    jae .ic
    mov rdx, [tr_data + rbx * 8]
    mov edx, [rdx + rax * 4]
.ic:
    mov eax, r8d
    imul eax, r14d
    add eax, r9d
    mov [r15 + rax * 4], edx
    inc r9d
    jmp .ix
.iyn:
    inc r8d
    jmp .iy
.idone:
    mov rdi, r12
    mov esi, [rsp + 4]
    imul esi, r13d
    shl rsi, 2
    call vfree
    mov r12, r15
    jmp .l
.green:
    mov ecx, [tr_w + rbx * 4]
    imul ecx, r13d
    xor edx, edx
.gl:
    cmp edx, ecx
    jae .l
    mov eax, [r12 + rdx * 4]
    mov r8d, eax
    shr r8d, 8
    and r8d, 0xFF               ; verde
    mov r9d, r8d
    shl r9d, 16
    or r9d, r8d                 ; verde in rosso e blu
    mov r8d, eax
    and eax, 0x00FF00FF
    add eax, r9d
    and eax, 0x00FF00FF
    and r8d, 0xFF00FF00
    or eax, r8d
    mov [r12 + rdx * 4], eax
    inc edx
    jmp .gl
.color:
    mov r14d, [tr_w + rbx * 4]
    mov ecx, [tr_bits + rbx * 4]
    mov eax, 1
    shl eax, cl
    dec eax
    add eax, r14d
    shr eax, cl
    mov [rsp + 4], eax          ; larghezza in blocchi
    xor r8d, r8d
.cy:
    cmp r8d, r13d
    jae .l
    xor r9d, r9d
.cx:
    cmp r9d, r14d
    jae .cyn
    mov ecx, [tr_bits + rbx * 4]
    mov eax, r8d
    shr eax, cl
    imul eax, [rsp + 4]
    mov edx, r9d
    shr edx, cl
    add eax, edx
    mov rdx, [tr_data + rbx * 8]
    mov r10d, [rdx + rax * 4]   ; elemento: g2r = byte 0, g2b = byte 1, r2b = byte 2
    mov eax, r8d
    imul eax, r14d
    add eax, r9d
    lea r11, [r12 + rax * 4]
    mov eax, [r11]
    movsx ecx, ah               ; verde (con segno)
    movsx edx, r10b             ; green_to_red
    imul edx, ecx
    sar edx, 5
    mov esi, eax
    shr esi, 16
    add esi, edx
    and esi, 0xFF               ; rosso nuovo
    mov edx, r10d
    shr edx, 8
    movsx edx, dl               ; green_to_blue
    imul edx, ecx
    sar edx, 5
    mov edi, eax
    and edi, 0xFF
    add edi, edx
    mov edx, r10d
    shr edx, 16
    movsx edx, dl               ; red_to_blue
    movsx ecx, sil              ; rosso nuovo con segno
    imul edx, ecx
    sar edx, 5
    add edi, edx
    and edi, 0xFF
    and eax, 0xFF00FF00
    shl esi, 16
    or eax, esi
    or eax, edi
    mov [r11], eax
    inc r9d
    jmp .cx
.cyn:
    inc r8d
    jmp .cy
.pred:
    mov r14d, [tr_w + rbx * 4]
    mov ecx, [tr_bits + rbx * 4]
    mov eax, 1
    shl eax, cl
    dec eax
    add eax, r14d
    shr eax, cl
    mov [rsp + 4], eax
    xor r15d, r15d              ; y
.py:
    cmp r15d, r13d
    jae .l
    xor ebp, ebp                ; x
.px:
    cmp ebp, r14d
    jae .pyn
    mov eax, r15d
    imul eax, r14d
    add eax, ebp
    lea r11, [r12 + rax * 4]    ; pixel attuale
    mov r9d, [r11]              ; residuo
    test r15d, r15d
    jnz .p1
    test ebp, ebp
    jnz .pl
    mov r8d, 0xFF000000         ; il primo
    jmp .padd
.pl:
    mov r8d, [r11 - 4]
    jmp .padd
.p1:
    test ebp, ebp
    jnz .p2
    mov rax, r14
    neg rax
    mov r8d, [r11 + rax * 4]    ; sopra
    jmp .padd
.p2:
    mov ecx, [tr_bits + rbx * 4]
    mov eax, r15d
    shr eax, cl
    imul eax, [rsp + 4]
    mov edx, ebp
    shr edx, cl
    add eax, edx
    mov rdx, [tr_data + rbx * 8]
    mov eax, [rdx + rax * 4]
    shr eax, 8
    and eax, 15
    mov [rsp + 12], r9d
    call predict
    mov r9d, [rsp + 12]
.padd:
    call add_px
    mov [r11], r9d
    inc ebp
    jmp .px
.pyn:
    inc r15d
    jmp .py
.done:
    mov rax, r12
    jmp .out
.fail:
    xor eax, eax
.out:
    add rsp, 40
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; predict: eax = modo, r11 = pixel attuale, r14d = larghezza -> r8d = predizione
predict:
    push rbx
    push rdx
    push rsi
    push rdi
    mov rbx, r14
    neg rbx
    lea rbx, [r11 + rbx * 4]    ; sopra
    mov esi, [r11 - 4]          ; L
    mov edi, [rbx]              ; T
    cmp eax, 13
    ja .m0
    lea rdx, [.tab]
    movsxd rax, dword [rdx + rax * 4]
    add rax, rdx
    jmp rax
.tab:
    dd .m0 - .tab, .m1 - .tab, .m2 - .tab, .m3 - .tab, .m4 - .tab, .m5 - .tab, .m6 - .tab
    dd .m7 - .tab, .m8 - .tab, .m9 - .tab, .m10 - .tab, .m11 - .tab, .m12 - .tab, .m13 - .tab
.m0:
    mov r8d, 0xFF000000
    jmp .r
.m1:
    mov r8d, esi
    jmp .r
.m2:
    mov r8d, edi
    jmp .r
.m3:
    mov r8d, [rbx + 4]          ; TR
    jmp .r
.m4:
    mov r8d, [rbx - 4]          ; TL
    jmp .r
.m5:
    mov r8d, esi
    mov r9d, [rbx + 4]
    call avg2
    mov r8d, eax
    mov r9d, edi
    call avg2
    mov r8d, eax
    jmp .r
.m6:
    mov r8d, esi
    mov r9d, [rbx - 4]
    jmp .avg
.m7:
    mov r8d, esi
    mov r9d, edi
    jmp .avg
.m8:
    mov r8d, [rbx - 4]
    mov r9d, edi
    jmp .avg
.m9:
    mov r8d, edi
    mov r9d, [rbx + 4]
.avg:
    call avg2
    mov r8d, eax
    jmp .r
.m10:
    mov r8d, esi
    mov r9d, [rbx - 4]
    call avg2
    mov edx, eax
    mov r8d, edi
    mov r9d, [rbx + 4]
    call avg2
    mov r8d, edx
    mov r9d, eax
    jmp .avg
.m11:                           ; Select
    mov r10d, [rbx - 4]         ; TL
    xor edx, edx                ; pL
    xor r9d, r9d                ; pT
    mov ecx, 24
.sel:
    mov eax, esi
    shr eax, cl
    and eax, 0xFF               ; l
    push rax
    mov eax, edi
    shr eax, cl
    and eax, 0xFF               ; t
    push rax
    mov eax, r10d
    shr eax, cl
    and eax, 0xFF               ; tl
    ; stima = l + t - tl; pL += |stima - l| = |t - tl|; pT += |stima - t| = |l - tl|
    mov r8d, [rsp]              ; t
    sub r8d, eax
    jns .s1
    neg r8d
.s1:
    add edx, r8d
    mov r8d, [rsp + 8]          ; l
    sub r8d, eax
    jns .s2
    neg r8d
.s2:
    add r9d, r8d
    add rsp, 16
    sub ecx, 8
    jns .sel
    mov r8d, esi                ; pL < pT: L, altrimenti T
    cmp edx, r9d
    jl .r
    mov r8d, edi
    jmp .r
.m12:                           ; clamp(L + T - TL)
    mov r10d, [rbx - 4]
    xor r8d, r8d
    mov ecx, 24
.c12:
    mov eax, esi
    shr eax, cl
    and eax, 0xFF
    mov edx, edi
    shr edx, cl
    and edx, 0xFF
    add eax, edx
    mov edx, r10d
    shr edx, cl
    and edx, 0xFF
    sub eax, edx
    call .clamp
    shl eax, cl
    or r8d, eax
    sub ecx, 8
    jns .c12
    jmp .r
.m13:                           ; clamp(a + (a - TL) / 2), a = media(L, T)
    mov r8d, esi
    mov r9d, edi
    call avg2
    mov esi, eax                ; a
    mov r10d, [rbx - 4]
    xor r8d, r8d
    mov ecx, 24
.c13:
    mov eax, esi
    shr eax, cl
    and eax, 0xFF
    mov edx, r10d
    shr edx, cl
    and edx, 0xFF
    neg edx
    add edx, eax                ; a - tl
    push rax
    mov eax, edx
    cdq
    sub eax, edx                ; divisione per 2 verso lo zero
    sar eax, 1
    mov edx, eax
    pop rax
    add eax, edx
    call .clamp
    shl eax, cl
    or r8d, eax
    sub ecx, 8
    jns .c13
.r:
    pop rdi
    pop rsi
    pop rdx
    pop rbx
    ret
.clamp:
    test eax, eax
    jns .k1
    xor eax, eax
    ret
.k1:
    cmp eax, 255
    jle .k2
    mov eax, 255
.k2:
    ret

; ---------------------------------------------------------------------------
;  Ingressi
; ---------------------------------------------------------------------------
; stream_wh: edi = larghezza, esi = altezza -> rax = pixel finali (0 se guasto)
stream_wh:
    push rbx
    push r12
    push r13
    mov r12d, edi
    mov r13d, esi
    mov dword [b_err], 0
    mov [tr_h], r13d
    call read_transforms
    jc .bad
    mov edi, eax
    mov esi, r13d
    mov edx, 1
    call img_stream
    test rax, rax
    jz .bad
    mov rdi, rax
    mov esi, r13d
    call inverse
    jmp .r
.bad:
    xor eax, eax
.r:
    pop r13
    pop r12
    pop rbx
    ret

b_init:                         ; rdi = dati, rsi = byte
    mov [b_p], rdi
    add rsi, rdi
    mov [b_end], rsi
    mov qword [b_buf], 0
    mov dword [b_cnt], 0
    mov dword [b_err], 0
    mov dword [b_ph], 0
    ret

vp8l_decode:
    push rbx
    push r12
    push r13
    cmp rsi, 5
    jb .bad
    cmp byte [rdi], 0x2F
    jne .bad
    inc rdi
    dec rsi
    call b_init
    GETB 14
    lea r12d, [rax + 1]
    GETB 14
    lea r13d, [rax + 1]
    GETB 1                      ; alfa usata (solo un suggerimento)
    GETB 3
    test eax, eax
    jnz .bad
    mov eax, r12d
    imul eax, r13d
    cmp eax, MAXPIX
    ja .bad
    mov edi, r12d
    mov esi, r13d
    call stream_wh
    test rax, rax
    jz .bad
    mov edx, r12d
    mov ecx, r13d
    jmp .r
.bad:
    xor eax, eax
.r:
    pop r13
    pop r12
    pop rbx
    ret

vp8l_alpha:
    push rbx
    push r12
    push r13
    push r14
    mov r12d, edx
    mov r13d, ecx
    mov r14, r8
    call b_init
    mov edi, r12d
    mov esi, r13d
    call stream_wh
    test rax, rax
    jz .bad
    mov rbx, rax
    mov ecx, r12d
    imul ecx, r13d
    xor edx, edx
.c:
    cmp edx, ecx
    jae .cd
    mov eax, [rbx + rdx * 4]
    shr eax, 8
    mov [r14 + rdx], al
    inc edx
    jmp .c
.cd:
    mov rdi, rbx
    mov esi, r12d
    imul esi, r13d
    shl rsi, 2
    call vfree
    mov eax, 1
    jmp .r
.bad:
    xor eax, eax
.r:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
