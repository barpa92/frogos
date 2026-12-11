; =============================================================================
;  Girino - md5.asm: MD5 (RFC 1321), per le prove dei decodificatori (girino --h264)
;  Contesto MD5_CTX byte: 4 parole di stato, contatore di byte, 64 byte di blocco.
; =============================================================================
bits 64
default rel
global md5_init, md5_update, md5_final
MD5_CTX equ 96
M_ST equ 0
M_N equ 16
M_BUF equ 24

section .rodata
align 4
md5_k:
    dd 0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501
    dd 0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821
    dd 0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa, 0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8
    dd 0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed, 0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a
    dd 0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70
    dd 0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665
    dd 0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1
    dd 0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1, 0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391

section .text
; md5_init(rdi ctx)
md5_init:
    mov dword [rdi], 0x67452301
    mov dword [rdi + 4], 0xefcdab89
    mov dword [rdi + 8], 0x98badcfe
    mov dword [rdi + 12], 0x10325476
    mov qword [rdi + M_N], 0
    ret

; md5_block(rdi ctx, rsi 64 byte)
md5_block:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r8d, [rdi]
    mov r9d, [rdi + 4]
    mov r10d, [rdi + 8]
    mov r11d, [rdi + 12]
    lea r15, [md5_k]
    mov eax, r10d
    xor eax, r11d
    and eax, r9d
    xor eax, r11d
    add eax, r8d
    add eax, [r15 + 0]
    add eax, [rsi + 0]
    rol eax, 7
    add eax, r9d
    mov r8d, eax
    mov eax, r9d
    xor eax, r10d
    and eax, r8d
    xor eax, r10d
    add eax, r11d
    add eax, [r15 + 4]
    add eax, [rsi + 4]
    rol eax, 12
    add eax, r8d
    mov r11d, eax
    mov eax, r8d
    xor eax, r9d
    and eax, r11d
    xor eax, r9d
    add eax, r10d
    add eax, [r15 + 8]
    add eax, [rsi + 8]
    rol eax, 17
    add eax, r11d
    mov r10d, eax
    mov eax, r11d
    xor eax, r8d
    and eax, r10d
    xor eax, r8d
    add eax, r9d
    add eax, [r15 + 12]
    add eax, [rsi + 12]
    rol eax, 22
    add eax, r10d
    mov r9d, eax
    mov eax, r10d
    xor eax, r11d
    and eax, r9d
    xor eax, r11d
    add eax, r8d
    add eax, [r15 + 16]
    add eax, [rsi + 16]
    rol eax, 7
    add eax, r9d
    mov r8d, eax
    mov eax, r9d
    xor eax, r10d
    and eax, r8d
    xor eax, r10d
    add eax, r11d
    add eax, [r15 + 20]
    add eax, [rsi + 20]
    rol eax, 12
    add eax, r8d
    mov r11d, eax
    mov eax, r8d
    xor eax, r9d
    and eax, r11d
    xor eax, r9d
    add eax, r10d
    add eax, [r15 + 24]
    add eax, [rsi + 24]
    rol eax, 17
    add eax, r11d
    mov r10d, eax
    mov eax, r11d
    xor eax, r8d
    and eax, r10d
    xor eax, r8d
    add eax, r9d
    add eax, [r15 + 28]
    add eax, [rsi + 28]
    rol eax, 22
    add eax, r10d
    mov r9d, eax
    mov eax, r10d
    xor eax, r11d
    and eax, r9d
    xor eax, r11d
    add eax, r8d
    add eax, [r15 + 32]
    add eax, [rsi + 32]
    rol eax, 7
    add eax, r9d
    mov r8d, eax
    mov eax, r9d
    xor eax, r10d
    and eax, r8d
    xor eax, r10d
    add eax, r11d
    add eax, [r15 + 36]
    add eax, [rsi + 36]
    rol eax, 12
    add eax, r8d
    mov r11d, eax
    mov eax, r8d
    xor eax, r9d
    and eax, r11d
    xor eax, r9d
    add eax, r10d
    add eax, [r15 + 40]
    add eax, [rsi + 40]
    rol eax, 17
    add eax, r11d
    mov r10d, eax
    mov eax, r11d
    xor eax, r8d
    and eax, r10d
    xor eax, r8d
    add eax, r9d
    add eax, [r15 + 44]
    add eax, [rsi + 44]
    rol eax, 22
    add eax, r10d
    mov r9d, eax
    mov eax, r10d
    xor eax, r11d
    and eax, r9d
    xor eax, r11d
    add eax, r8d
    add eax, [r15 + 48]
    add eax, [rsi + 48]
    rol eax, 7
    add eax, r9d
    mov r8d, eax
    mov eax, r9d
    xor eax, r10d
    and eax, r8d
    xor eax, r10d
    add eax, r11d
    add eax, [r15 + 52]
    add eax, [rsi + 52]
    rol eax, 12
    add eax, r8d
    mov r11d, eax
    mov eax, r8d
    xor eax, r9d
    and eax, r11d
    xor eax, r9d
    add eax, r10d
    add eax, [r15 + 56]
    add eax, [rsi + 56]
    rol eax, 17
    add eax, r11d
    mov r10d, eax
    mov eax, r11d
    xor eax, r8d
    and eax, r10d
    xor eax, r8d
    add eax, r9d
    add eax, [r15 + 60]
    add eax, [rsi + 60]
    rol eax, 22
    add eax, r10d
    mov r9d, eax
    mov eax, r9d
    xor eax, r10d
    and eax, r11d
    xor eax, r10d
    add eax, r8d
    add eax, [r15 + 64]
    add eax, [rsi + 4]
    rol eax, 5
    add eax, r9d
    mov r8d, eax
    mov eax, r8d
    xor eax, r9d
    and eax, r10d
    xor eax, r9d
    add eax, r11d
    add eax, [r15 + 68]
    add eax, [rsi + 24]
    rol eax, 9
    add eax, r8d
    mov r11d, eax
    mov eax, r11d
    xor eax, r8d
    and eax, r9d
    xor eax, r8d
    add eax, r10d
    add eax, [r15 + 72]
    add eax, [rsi + 44]
    rol eax, 14
    add eax, r11d
    mov r10d, eax
    mov eax, r10d
    xor eax, r11d
    and eax, r8d
    xor eax, r11d
    add eax, r9d
    add eax, [r15 + 76]
    add eax, [rsi + 0]
    rol eax, 20
    add eax, r10d
    mov r9d, eax
    mov eax, r9d
    xor eax, r10d
    and eax, r11d
    xor eax, r10d
    add eax, r8d
    add eax, [r15 + 80]
    add eax, [rsi + 20]
    rol eax, 5
    add eax, r9d
    mov r8d, eax
    mov eax, r8d
    xor eax, r9d
    and eax, r10d
    xor eax, r9d
    add eax, r11d
    add eax, [r15 + 84]
    add eax, [rsi + 40]
    rol eax, 9
    add eax, r8d
    mov r11d, eax
    mov eax, r11d
    xor eax, r8d
    and eax, r9d
    xor eax, r8d
    add eax, r10d
    add eax, [r15 + 88]
    add eax, [rsi + 60]
    rol eax, 14
    add eax, r11d
    mov r10d, eax
    mov eax, r10d
    xor eax, r11d
    and eax, r8d
    xor eax, r11d
    add eax, r9d
    add eax, [r15 + 92]
    add eax, [rsi + 16]
    rol eax, 20
    add eax, r10d
    mov r9d, eax
    mov eax, r9d
    xor eax, r10d
    and eax, r11d
    xor eax, r10d
    add eax, r8d
    add eax, [r15 + 96]
    add eax, [rsi + 36]
    rol eax, 5
    add eax, r9d
    mov r8d, eax
    mov eax, r8d
    xor eax, r9d
    and eax, r10d
    xor eax, r9d
    add eax, r11d
    add eax, [r15 + 100]
    add eax, [rsi + 56]
    rol eax, 9
    add eax, r8d
    mov r11d, eax
    mov eax, r11d
    xor eax, r8d
    and eax, r9d
    xor eax, r8d
    add eax, r10d
    add eax, [r15 + 104]
    add eax, [rsi + 12]
    rol eax, 14
    add eax, r11d
    mov r10d, eax
    mov eax, r10d
    xor eax, r11d
    and eax, r8d
    xor eax, r11d
    add eax, r9d
    add eax, [r15 + 108]
    add eax, [rsi + 32]
    rol eax, 20
    add eax, r10d
    mov r9d, eax
    mov eax, r9d
    xor eax, r10d
    and eax, r11d
    xor eax, r10d
    add eax, r8d
    add eax, [r15 + 112]
    add eax, [rsi + 52]
    rol eax, 5
    add eax, r9d
    mov r8d, eax
    mov eax, r8d
    xor eax, r9d
    and eax, r10d
    xor eax, r9d
    add eax, r11d
    add eax, [r15 + 116]
    add eax, [rsi + 8]
    rol eax, 9
    add eax, r8d
    mov r11d, eax
    mov eax, r11d
    xor eax, r8d
    and eax, r9d
    xor eax, r8d
    add eax, r10d
    add eax, [r15 + 120]
    add eax, [rsi + 28]
    rol eax, 14
    add eax, r11d
    mov r10d, eax
    mov eax, r10d
    xor eax, r11d
    and eax, r8d
    xor eax, r11d
    add eax, r9d
    add eax, [r15 + 124]
    add eax, [rsi + 48]
    rol eax, 20
    add eax, r10d
    mov r9d, eax
    mov eax, r9d
    xor eax, r10d
    xor eax, r11d
    add eax, r8d
    add eax, [r15 + 128]
    add eax, [rsi + 20]
    rol eax, 4
    add eax, r9d
    mov r8d, eax
    mov eax, r8d
    xor eax, r9d
    xor eax, r10d
    add eax, r11d
    add eax, [r15 + 132]
    add eax, [rsi + 32]
    rol eax, 11
    add eax, r8d
    mov r11d, eax
    mov eax, r11d
    xor eax, r8d
    xor eax, r9d
    add eax, r10d
    add eax, [r15 + 136]
    add eax, [rsi + 44]
    rol eax, 16
    add eax, r11d
    mov r10d, eax
    mov eax, r10d
    xor eax, r11d
    xor eax, r8d
    add eax, r9d
    add eax, [r15 + 140]
    add eax, [rsi + 56]
    rol eax, 23
    add eax, r10d
    mov r9d, eax
    mov eax, r9d
    xor eax, r10d
    xor eax, r11d
    add eax, r8d
    add eax, [r15 + 144]
    add eax, [rsi + 4]
    rol eax, 4
    add eax, r9d
    mov r8d, eax
    mov eax, r8d
    xor eax, r9d
    xor eax, r10d
    add eax, r11d
    add eax, [r15 + 148]
    add eax, [rsi + 16]
    rol eax, 11
    add eax, r8d
    mov r11d, eax
    mov eax, r11d
    xor eax, r8d
    xor eax, r9d
    add eax, r10d
    add eax, [r15 + 152]
    add eax, [rsi + 28]
    rol eax, 16
    add eax, r11d
    mov r10d, eax
    mov eax, r10d
    xor eax, r11d
    xor eax, r8d
    add eax, r9d
    add eax, [r15 + 156]
    add eax, [rsi + 40]
    rol eax, 23
    add eax, r10d
    mov r9d, eax
    mov eax, r9d
    xor eax, r10d
    xor eax, r11d
    add eax, r8d
    add eax, [r15 + 160]
    add eax, [rsi + 52]
    rol eax, 4
    add eax, r9d
    mov r8d, eax
    mov eax, r8d
    xor eax, r9d
    xor eax, r10d
    add eax, r11d
    add eax, [r15 + 164]
    add eax, [rsi + 0]
    rol eax, 11
    add eax, r8d
    mov r11d, eax
    mov eax, r11d
    xor eax, r8d
    xor eax, r9d
    add eax, r10d
    add eax, [r15 + 168]
    add eax, [rsi + 12]
    rol eax, 16
    add eax, r11d
    mov r10d, eax
    mov eax, r10d
    xor eax, r11d
    xor eax, r8d
    add eax, r9d
    add eax, [r15 + 172]
    add eax, [rsi + 24]
    rol eax, 23
    add eax, r10d
    mov r9d, eax
    mov eax, r9d
    xor eax, r10d
    xor eax, r11d
    add eax, r8d
    add eax, [r15 + 176]
    add eax, [rsi + 36]
    rol eax, 4
    add eax, r9d
    mov r8d, eax
    mov eax, r8d
    xor eax, r9d
    xor eax, r10d
    add eax, r11d
    add eax, [r15 + 180]
    add eax, [rsi + 48]
    rol eax, 11
    add eax, r8d
    mov r11d, eax
    mov eax, r11d
    xor eax, r8d
    xor eax, r9d
    add eax, r10d
    add eax, [r15 + 184]
    add eax, [rsi + 60]
    rol eax, 16
    add eax, r11d
    mov r10d, eax
    mov eax, r10d
    xor eax, r11d
    xor eax, r8d
    add eax, r9d
    add eax, [r15 + 188]
    add eax, [rsi + 8]
    rol eax, 23
    add eax, r10d
    mov r9d, eax
    mov eax, r11d
    not eax
    or eax, r9d
    xor eax, r10d
    add eax, r8d
    add eax, [r15 + 192]
    add eax, [rsi + 0]
    rol eax, 6
    add eax, r9d
    mov r8d, eax
    mov eax, r10d
    not eax
    or eax, r8d
    xor eax, r9d
    add eax, r11d
    add eax, [r15 + 196]
    add eax, [rsi + 28]
    rol eax, 10
    add eax, r8d
    mov r11d, eax
    mov eax, r9d
    not eax
    or eax, r11d
    xor eax, r8d
    add eax, r10d
    add eax, [r15 + 200]
    add eax, [rsi + 56]
    rol eax, 15
    add eax, r11d
    mov r10d, eax
    mov eax, r8d
    not eax
    or eax, r10d
    xor eax, r11d
    add eax, r9d
    add eax, [r15 + 204]
    add eax, [rsi + 20]
    rol eax, 21
    add eax, r10d
    mov r9d, eax
    mov eax, r11d
    not eax
    or eax, r9d
    xor eax, r10d
    add eax, r8d
    add eax, [r15 + 208]
    add eax, [rsi + 48]
    rol eax, 6
    add eax, r9d
    mov r8d, eax
    mov eax, r10d
    not eax
    or eax, r8d
    xor eax, r9d
    add eax, r11d
    add eax, [r15 + 212]
    add eax, [rsi + 12]
    rol eax, 10
    add eax, r8d
    mov r11d, eax
    mov eax, r9d
    not eax
    or eax, r11d
    xor eax, r8d
    add eax, r10d
    add eax, [r15 + 216]
    add eax, [rsi + 40]
    rol eax, 15
    add eax, r11d
    mov r10d, eax
    mov eax, r8d
    not eax
    or eax, r10d
    xor eax, r11d
    add eax, r9d
    add eax, [r15 + 220]
    add eax, [rsi + 4]
    rol eax, 21
    add eax, r10d
    mov r9d, eax
    mov eax, r11d
    not eax
    or eax, r9d
    xor eax, r10d
    add eax, r8d
    add eax, [r15 + 224]
    add eax, [rsi + 32]
    rol eax, 6
    add eax, r9d
    mov r8d, eax
    mov eax, r10d
    not eax
    or eax, r8d
    xor eax, r9d
    add eax, r11d
    add eax, [r15 + 228]
    add eax, [rsi + 60]
    rol eax, 10
    add eax, r8d
    mov r11d, eax
    mov eax, r9d
    not eax
    or eax, r11d
    xor eax, r8d
    add eax, r10d
    add eax, [r15 + 232]
    add eax, [rsi + 24]
    rol eax, 15
    add eax, r11d
    mov r10d, eax
    mov eax, r8d
    not eax
    or eax, r10d
    xor eax, r11d
    add eax, r9d
    add eax, [r15 + 236]
    add eax, [rsi + 52]
    rol eax, 21
    add eax, r10d
    mov r9d, eax
    mov eax, r11d
    not eax
    or eax, r9d
    xor eax, r10d
    add eax, r8d
    add eax, [r15 + 240]
    add eax, [rsi + 16]
    rol eax, 6
    add eax, r9d
    mov r8d, eax
    mov eax, r10d
    not eax
    or eax, r8d
    xor eax, r9d
    add eax, r11d
    add eax, [r15 + 244]
    add eax, [rsi + 44]
    rol eax, 10
    add eax, r8d
    mov r11d, eax
    mov eax, r9d
    not eax
    or eax, r11d
    xor eax, r8d
    add eax, r10d
    add eax, [r15 + 248]
    add eax, [rsi + 8]
    rol eax, 15
    add eax, r11d
    mov r10d, eax
    mov eax, r8d
    not eax
    or eax, r10d
    xor eax, r11d
    add eax, r9d
    add eax, [r15 + 252]
    add eax, [rsi + 36]
    rol eax, 21
    add eax, r10d
    mov r9d, eax
    add [rdi], r8d
    add [rdi + 4], r9d
    add [rdi + 8], r10d
    add [rdi + 12], r11d
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; md5_update(rdi ctx, rsi dati, rdx n)
md5_update:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
.l:
    test r13, r13
    jz .r
    mov rax, [rbx + M_N]
    and eax, 63
    mov ecx, 64
    sub ecx, eax                    ; spazio nel blocco
    cmp rcx, r13
    jbe .c
    mov rcx, r13
.c:
    lea rdi, [rbx + M_BUF + rax]
    mov rsi, r12
    add r12, rcx
    sub r13, rcx
    add [rbx + M_N], rcx
    rep movsb
    test qword [rbx + M_N], 63
    jnz .l
    mov rdi, rbx
    lea rsi, [rbx + M_BUF]
    call md5_block
    jmp .l
.r:
    pop r13
    pop r12
    pop rbx
    ret

; md5_final(rdi ctx, rsi 16 byte di uscita)
md5_final:
    push rbx
    push r12
    sub rsp, 80
    mov rbx, rdi
    mov r12, rsi
    mov rax, [rbx + M_N]
    shl rax, 3
    mov [rsp + 64], rax             ; lunghezza in bit
    mov byte [rsp], 0x80
    mov rdi, rsp
    inc rdi
    mov ecx, 63
    xor eax, eax
    rep stosb
    ; riempimento fino a 56 mod 64
    mov rax, [rbx + M_N]
    and eax, 63
    mov edx, 56
    sub edx, eax
    cmp eax, 56
    jb .p
    add edx, 64
.p:
    mov rdi, rbx
    mov rsi, rsp
    call md5_update
    mov rdi, rbx
    lea rsi, [rsp + 64]
    mov edx, 8
    call md5_update
    mov rax, [rbx]
    mov [r12], rax
    mov rax, [rbx + 8]
    mov [r12 + 8], rax
    add rsp, 80
    pop r12
    pop rbx
    ret
