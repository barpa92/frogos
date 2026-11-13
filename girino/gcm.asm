; =============================================================================
;  Girino - gcm.asm: AES-128-GCM e AES-256-GCM (NIST SP 800-38D), cifrature del TLS 1.3.
;  AES a byte con S-box (senza tabelle T, ne' istruzioni AES-NI), GHASH bit a bit
;  con maschere (nessun salto dipendente dai dati).
;
;  Stessa interfaccia di chacha.asm, ma con chiave di 16 byte (gcm_seal/gcm_open) o di 32 (gcm256_seal/gcm256_open):
;    gcm_seal(rdi = chiave 16, rsi = nonce 12, rdx = aad, rcx = lung. aad, r8 = buffer, r9 = lung.)
;             cifra sul posto e scrive il tag di 16 byte dopo il testo
;    gcm_open(stessi argomenti, r9 = lung. senza tag)  eax = 0 se il tag e' valido (e decifra sul posto), -1 altrimenti
; =============================================================================
bits 64
default rel

section .rodata
sbox:
    db 0x63, 0x7c, 0x77, 0x7b, 0xf2, 0x6b, 0x6f, 0xc5, 0x30, 0x01, 0x67, 0x2b, 0xfe, 0xd7, 0xab, 0x76
    db 0xca, 0x82, 0xc9, 0x7d, 0xfa, 0x59, 0x47, 0xf0, 0xad, 0xd4, 0xa2, 0xaf, 0x9c, 0xa4, 0x72, 0xc0
    db 0xb7, 0xfd, 0x93, 0x26, 0x36, 0x3f, 0xf7, 0xcc, 0x34, 0xa5, 0xe5, 0xf1, 0x71, 0xd8, 0x31, 0x15
    db 0x04, 0xc7, 0x23, 0xc3, 0x18, 0x96, 0x05, 0x9a, 0x07, 0x12, 0x80, 0xe2, 0xeb, 0x27, 0xb2, 0x75
    db 0x09, 0x83, 0x2c, 0x1a, 0x1b, 0x6e, 0x5a, 0xa0, 0x52, 0x3b, 0xd6, 0xb3, 0x29, 0xe3, 0x2f, 0x84
    db 0x53, 0xd1, 0x00, 0xed, 0x20, 0xfc, 0xb1, 0x5b, 0x6a, 0xcb, 0xbe, 0x39, 0x4a, 0x4c, 0x58, 0xcf
    db 0xd0, 0xef, 0xaa, 0xfb, 0x43, 0x4d, 0x33, 0x85, 0x45, 0xf9, 0x02, 0x7f, 0x50, 0x3c, 0x9f, 0xa8
    db 0x51, 0xa3, 0x40, 0x8f, 0x92, 0x9d, 0x38, 0xf5, 0xbc, 0xb6, 0xda, 0x21, 0x10, 0xff, 0xf3, 0xd2
    db 0xcd, 0x0c, 0x13, 0xec, 0x5f, 0x97, 0x44, 0x17, 0xc4, 0xa7, 0x7e, 0x3d, 0x64, 0x5d, 0x19, 0x73
    db 0x60, 0x81, 0x4f, 0xdc, 0x22, 0x2a, 0x90, 0x88, 0x46, 0xee, 0xb8, 0x14, 0xde, 0x5e, 0x0b, 0xdb
    db 0xe0, 0x32, 0x3a, 0x0a, 0x49, 0x06, 0x24, 0x5c, 0xc2, 0xd3, 0xac, 0x62, 0x91, 0x95, 0xe4, 0x79
    db 0xe7, 0xc8, 0x37, 0x6d, 0x8d, 0xd5, 0x4e, 0xa9, 0x6c, 0x56, 0xf4, 0xea, 0x65, 0x7a, 0xae, 0x08
    db 0xba, 0x78, 0x25, 0x2e, 0x1c, 0xa6, 0xb4, 0xc6, 0xe8, 0xdd, 0x74, 0x1f, 0x4b, 0xbd, 0x8b, 0x8a
    db 0x70, 0x3e, 0xb5, 0x66, 0x48, 0x03, 0xf6, 0x0e, 0x61, 0x35, 0x57, 0xb9, 0x86, 0xc1, 0x1d, 0x9e
    db 0xe1, 0xf8, 0x98, 0x11, 0x69, 0xd9, 0x8e, 0x94, 0x9b, 0x1e, 0x87, 0xe9, 0xce, 0x55, 0x28, 0xdf
    db 0x8c, 0xa1, 0x89, 0x0d, 0xbf, 0xe6, 0x42, 0x68, 0x41, 0x99, 0x2d, 0x0f, 0xb0, 0x54, 0xbb, 0x16
shiftidx: db 0, 5, 10, 15, 4, 9, 14, 3, 8, 13, 2, 7, 12, 1, 6, 11

section .text
section .data
global gcm_hw
gcm_hw:  dd -1                  ; -1 da scoprire, 0 software, 1 AES-NI + PCLMULQDQ (le prove possono forzarlo)
section .bss
nrounds: resd 1
section .text
global gcm_seal, gcm_open, gcm256_seal, gcm256_open

; gcm_detect: CPUID.1:ECX bit 25 (AES), 1 (PCLMULQDQ), 9 (SSSE3)
gcm_detect:
    push rbx
    mov eax, 1
    cpuid
    xor eax, eax
    and ecx, (1 << 25) | (1 << 1) | (1 << 9)
    cmp ecx, (1 << 25) | (1 << 1) | (1 << 9)
    jne .s
    mov eax, 1
.s: mov [gcm_hw], eax
    pop rbx
    ret

%macro SUBW 0                   ; eax = SubWord(eax) (usa edx, edi; r9 = sbox)
    movzx edx, al
    movzx edi, byte [r9 + rdx]
    movzx edx, ah
    movzx edx, byte [r9 + rdx]
    shl edx, 8
    or edi, edx
    shr eax, 16
    movzx edx, al
    movzx edx, byte [r9 + rdx]
    shl edx, 16
    or edi, edx
    movzx edx, ah
    movzx edx, byte [r9 + rdx]
    shl edx, 24
    or edi, edx
    mov eax, edi
%endmacro

; espansione della chiave: rdi = chiave, rsi = chiavi di round, edx = parole della chiave (4 o 8)
aes_expand:
    mov r11d, edx
    xor ecx, ecx
.cp:
    mov eax, [rdi + rcx * 4]
    mov [rsi + rcx * 4], eax
    inc ecx
    cmp ecx, r11d
    jb .cp
    lea r10d, [r11 + 7]
    shl r10d, 2                 ; parole totali: 44 o 60
    mov r8d, 1
    lea r9, [sbox]
.l: mov eax, [rsi + rcx * 4 - 4]
    mov edx, r11d
    dec edx
    and edx, ecx
    test edx, edx
    jnz .m
    ror eax, 8
    SUBW
    xor eax, r8d
    shl r8d, 1
    mov edx, r8d
    shr edx, 8
    imul edx, edx, 0x11b
    xor r8d, edx
    jmp .x
.m: cmp edx, 4
    jne .x
    cmp r11d, 8
    jne .x
    SUBW
.x: mov edx, ecx
    sub edx, r11d
    xor eax, [rsi + rdx * 4]
    mov [rsi + rcx * 4], eax
    inc ecx
    cmp ecx, r10d
    jb .l
    ret

%macro XT 2                     ; %1 = xtime per byte di %2 (usa ebx)
    mov %1, %2
    and %1, 0x7f7f7f7f
    add %1, %1
    mov ebx, %2
    shr ebx, 7
    and ebx, 0x01010101
    imul ebx, ebx, 0x1b
    xor %1, ebx
%endmacro

; un blocco: rdi = chiavi di round, rsi = ingresso (16), rdx = uscita (16)
aes_enc:
    cmp dword [gcm_hw], 1
    je aes_enc_hw
    push rbx
    push rbp
    sub rsp, 48
    mov [rsp + 32], rdx
    mov rax, [rsi]
    xor rax, [rdi]
    mov [rsp], rax
    mov rax, [rsi + 8]
    xor rax, [rdi + 8]
    mov [rsp + 8], rax
    mov ebp, 1
    lea r8, [sbox]
    lea r9, [shiftidx]
.round:
    xor ecx, ecx
.sb:
    movzx eax, byte [r9 + rcx]
    movzx eax, byte [rsp + rax]
    movzx eax, byte [r8 + rax]
    mov [rsp + 16 + rcx], al
    inc ecx
    cmp ecx, 16
    jb .sb
    mov rsi, rbp
    shl rsi, 4
    add rsi, rdi
    cmp ebp, [nrounds]
    je .last
    xor ecx, ecx
.col:
    mov r10d, [rsp + 16 + rcx * 4]
    XT r11d, r10d
    mov eax, r10d
    ror eax, 8
    xor r11d, eax
    XT edx, eax
    xor r11d, edx
    mov eax, r10d
    ror eax, 16
    xor r11d, eax
    mov eax, r10d
    ror eax, 24
    xor r11d, eax
    xor r11d, [rsi + rcx * 4]
    mov [rsp + rcx * 4], r11d
    inc ecx
    cmp ecx, 4
    jb .col
    inc ebp
    jmp .round
.last:
    mov rdx, [rsp + 32]
    mov rax, [rsp + 16]
    xor rax, [rsi]
    mov [rdx], rax
    mov rax, [rsp + 24]
    xor rax, [rsi + 8]
    mov [rdx + 8], rax
    add rsp, 48
    pop rbp
    pop rbx
    ret

; Y = Y * H in GF(2^128): rdi = Y, rsi = H (due qword: meta' alta, meta' bassa, ordine "numerico")
ghash_mul:
    cmp dword [gcm_hw], 1
    je ghash_mul_hw
    push rbx
    mov r8, [rdi]
    mov r9, [rdi + 8]
    mov r10, [rsi]
    mov r11, [rsi + 8]
    xor eax, eax
    xor edx, edx
    mov ecx, 128
.l: mov rbx, r8
    sar rbx, 63
    mov rsi, r10
    and rsi, rbx
    xor rax, rsi
    mov rsi, r11
    and rsi, rbx
    xor rdx, rsi
    shld r8, r9, 1
    shl r9, 1
    mov rbx, r11
    and ebx, 1
    neg rbx
    shrd r11, r10, 1
    shr r10, 1
    mov rsi, 0xe100000000000000
    and rsi, rbx
    xor r10, rsi
    dec ecx
    jnz .l
    mov [rdi], rax
    mov [rdi + 8], rdx
    pop rbx
    ret

; aes_enc_hw: come aes_enc, con AES-NI (le chiavi di round hanno gia' l'ordine dei byte giusto)
aes_enc_hw:
    movdqu xmm0, [rsi]
    movdqu xmm1, [rdi]
    pxor xmm0, xmm1
    mov ecx, 1
    mov r8d, [nrounds]
    lea rax, [rdi + 16]
.l: movdqu xmm1, [rax]
    aesenc xmm0, xmm1
    add rax, 16
    inc ecx
    cmp ecx, r8d
    jb .l
    movdqu xmm1, [rax]
    aesenclast xmm0, xmm1
    movdqu [rdx], xmm0
    ret

; ghash_mul_hw: Y = Y * H con PCLMULQDQ (Gueron e Kounavis, "Intel carry-less multiplication", algoritmo 5)
; Y e H in memoria come (meta' alta, meta' bassa): pshufd 0x4E li rende interi a 128 bit
ghash_mul_hw:
    movdqu xmm0, [rdi]
    pshufd xmm0, xmm0, 0x4E
    movdqu xmm1, [rsi]
    pshufd xmm1, xmm1, 0x4E
    movdqa xmm3, xmm0
    pclmulqdq xmm3, xmm1, 0x00
    movdqa xmm4, xmm0
    pclmulqdq xmm4, xmm1, 0x10
    movdqa xmm5, xmm0
    pclmulqdq xmm5, xmm1, 0x01
    movdqa xmm6, xmm0
    pclmulqdq xmm6, xmm1, 0x11
    pxor xmm4, xmm5
    movdqa xmm5, xmm4
    psrldq xmm4, 8
    pslldq xmm5, 8
    pxor xmm3, xmm5
    pxor xmm6, xmm4
    movdqa xmm7, xmm3
    movdqa xmm8, xmm6
    pslld xmm3, 1
    pslld xmm6, 1
    psrld xmm7, 31
    psrld xmm8, 31
    movdqa xmm9, xmm7
    pslldq xmm8, 4
    pslldq xmm7, 4
    psrldq xmm9, 12
    por xmm3, xmm7
    por xmm6, xmm8
    por xmm6, xmm9
    movdqa xmm7, xmm3
    movdqa xmm8, xmm3
    movdqa xmm9, xmm3
    pslld xmm7, 31
    pslld xmm8, 30
    pslld xmm9, 25
    pxor xmm7, xmm8
    pxor xmm7, xmm9
    movdqa xmm8, xmm7
    pslldq xmm7, 12
    psrldq xmm8, 4
    pxor xmm3, xmm7
    movdqa xmm2, xmm3
    movdqa xmm4, xmm3
    movdqa xmm5, xmm3
    psrld xmm2, 1
    psrld xmm4, 2
    psrld xmm5, 7
    pxor xmm2, xmm4
    pxor xmm2, xmm5
    pxor xmm2, xmm8
    pxor xmm3, xmm2
    pxor xmm6, xmm3
    pshufd xmm6, xmm6, 0x4E
    movdqu [rdi], xmm6
    ret

; rdi = Y, rsi = H, rdx = dati, rcx = lunghezza (l'ultimo blocco e' completato con zeri)
ghash_data:
    push r12
    push r13
    push r14
    push r15
    sub rsp, 16
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15, rcx
.full:
    cmp r15, 16
    jb .tail
    mov rax, [r14]
    bswap rax
    xor [r12], rax
    mov rax, [r14 + 8]
    bswap rax
    xor [r12 + 8], rax
    mov rdi, r12
    mov rsi, r13
    call ghash_mul
    add r14, 16
    sub r15, 16
    jmp .full
.tail:
    test r15, r15
    jz .done
    xor eax, eax
    mov [rsp], rax
    mov [rsp + 8], rax
    mov rsi, r14
    mov rdi, rsp
    mov rcx, r15
    rep movsb
    mov rax, [rsp]
    bswap rax
    xor [r12], rax
    mov rax, [rsp + 8]
    bswap rax
    xor [r12 + 8], rax
    mov rdi, r12
    mov rsi, r13
    call ghash_mul
.done:
    add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    ret

; CTR sul posto: rbx = dati, rbp = lunghezza; contatore a [rsp + 208 + 8]
; (chiamata con la cornice di gcm_core: rsp = base)
%define RK    0
%define HH    240
%define YY    256
%define CTR   272
%define KS    288
%define TMP   304
%define EJ0   320
%define MODE  352

gcm_seal:
    xor eax, eax
    jmp gcm_core
gcm_open:
    mov eax, 1
    jmp gcm_core
gcm256_seal:
    mov eax, 2
    jmp gcm_core
gcm256_open:
    mov eax, 3
gcm_core:
    cmp dword [gcm_hw], -1
    jne .det
    push rax
    push rdi
    push rsi
    push rdx
    push rcx
    push r8
    push r9
    call gcm_detect
    pop r9
    pop r8
    pop rcx
    pop rdx
    pop rsi
    pop rdi
    pop rax
.det:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 368
    mov [rsp + MODE], eax
    mov rbx, r8
    mov rbp, r9
    mov r12, rdx
    mov r13, rcx
    mov rax, [rsi]
    mov [rsp + CTR], rax
    mov eax, [rsi + 8]
    mov [rsp + CTR + 8], eax
    mov dword [rsp + CTR + 12], 0x01000000
    lea rsi, [rsp + RK]
    mov dword [nrounds], 10
    mov edx, 4
    test dword [rsp + MODE], 2
    jz .k128
    mov dword [nrounds], 14
    mov edx, 8
.k128:
    call aes_expand
    xor eax, eax
    mov [rsp + TMP], rax
    mov [rsp + TMP + 8], rax
    mov [rsp + YY], rax
    mov [rsp + YY + 8], rax
    lea rdi, [rsp + RK]
    lea rsi, [rsp + TMP]
    lea rdx, [rsp + HH]
    call aes_enc
    mov rax, [rsp + HH]
    bswap rax
    mov [rsp + HH], rax
    mov rax, [rsp + HH + 8]
    bswap rax
    mov [rsp + HH + 8], rax
    lea rdi, [rsp + RK]
    lea rsi, [rsp + CTR]
    lea rdx, [rsp + EJ0]
    call aes_enc
    lea rdi, [rsp + YY]
    lea rsi, [rsp + HH]
    mov rdx, r12
    mov rcx, r13
    call ghash_data
    test dword [rsp + MODE], 1
    jnz .gh
    call .ctr
.gh:
    lea rdi, [rsp + YY]
    lea rsi, [rsp + HH]
    mov rdx, rbx
    mov rcx, rbp
    call ghash_data
    lea rax, [r13 * 8]
    bswap rax
    mov [rsp + TMP], rax
    lea rax, [rbp * 8]
    bswap rax
    mov [rsp + TMP + 8], rax
    lea rdi, [rsp + YY]
    lea rsi, [rsp + HH]
    lea rdx, [rsp + TMP]
    mov ecx, 16
    call ghash_data
    mov rax, [rsp + YY]
    bswap rax
    xor rax, [rsp + EJ0]
    mov rdx, [rsp + YY + 8]
    bswap rdx
    xor rdx, [rsp + EJ0 + 8]
    test dword [rsp + MODE], 1
    jnz .chk
    mov [rbx + rbp], rax
    mov [rbx + rbp + 8], rdx
    xor eax, eax
    jmp .out
.chk:
    mov rcx, [rbx + rbp]
    xor rcx, rax
    mov rsi, [rbx + rbp + 8]
    xor rsi, rdx
    or rcx, rsi
    jnz .bad
    call .ctr
    xor eax, eax
    jmp .out
.bad:
    mov eax, -1
.out:
    add rsp, 368
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
; cifra/decifra il buffer (rbx, rbp) con il contatore; cornice di gcm_core + 8 (indirizzo di ritorno)
.ctr:
    mov r14, rbx
    mov r15, rbp
.cl:
    test r15, r15
    jz .cd
    mov eax, [rsp + 8 + CTR + 12]
    bswap eax
    inc eax
    bswap eax
    mov [rsp + 8 + CTR + 12], eax
    lea rdi, [rsp + 8 + RK]
    lea rsi, [rsp + 8 + CTR]
    lea rdx, [rsp + 8 + KS]
    call aes_enc
    mov rcx, 16
    cmp r15, rcx
    jae .cx
    mov rcx, r15
.cx:
    xor eax, eax
.cb:
    mov dl, [rsp + 8 + KS + rax]
    xor [r14 + rax], dl
    inc eax
    cmp eax, ecx
    jb .cb
    add r14, rcx
    sub r15, rcx
    jmp .cl
.cd:
    ret
