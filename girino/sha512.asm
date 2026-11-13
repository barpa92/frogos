; =============================================================================
;  Girino - sha512.asm: SHA-512 e SHA-384 (firme dei certificati X.509 e CertificateVerify)
;    sha512(rdi = dati, rsi = lunghezza, rdx = uscita, ecx = 0 (SHA-512, 64 byte) | 1 (SHA-384, 48 byte))
; =============================================================================
bits 64
default rel

section .rodata
align 16
K512:
    dq 0x428a2f98d728ae22,0x7137449123ef65cd,0xb5c0fbcfec4d3b2f,0xe9b5dba58189dbbc
    dq 0x3956c25bf348b538,0x59f111f1b605d019,0x923f82a4af194f9b,0xab1c5ed5da6d8118
    dq 0xd807aa98a3030242,0x12835b0145706fbe,0x243185be4ee4b28c,0x550c7dc3d5ffb4e2
    dq 0x72be5d74f27b896f,0x80deb1fe3b1696b1,0x9bdc06a725c71235,0xc19bf174cf692694
    dq 0xe49b69c19ef14ad2,0xefbe4786384f25e3,0x0fc19dc68b8cd5b5,0x240ca1cc77ac9c65
    dq 0x2de92c6f592b0275,0x4a7484aa6ea6e483,0x5cb0a9dcbd41fbd4,0x76f988da831153b5
    dq 0x983e5152ee66dfab,0xa831c66d2db43210,0xb00327c898fb213f,0xbf597fc7beef0ee4
    dq 0xc6e00bf33da88fc2,0xd5a79147930aa725,0x06ca6351e003826f,0x142929670a0e6e70
    dq 0x27b70a8546d22ffc,0x2e1b21385c26c926,0x4d2c6dfc5ac42aed,0x53380d139d95b3df
    dq 0x650a73548baf63de,0x766a0abb3c77b2a8,0x81c2c92e47edaee6,0x92722c851482353b
    dq 0xa2bfe8a14cf10364,0xa81a664bbc423001,0xc24b8b70d0f89791,0xc76c51a30654be30
    dq 0xd192e819d6ef5218,0xd69906245565a910,0xf40e35855771202a,0x106aa07032bbd1b8
    dq 0x19a4c116b8d2d0c8,0x1e376c085141ab53,0x2748774cdf8eeb99,0x34b0bcb5e19b48a8
    dq 0x391c0cb3c5c95a63,0x4ed8aa4ae3418acb,0x5b9cca4f7763e373,0x682e6ff3d6b2b8a3
    dq 0x748f82ee5defb2fc,0x78a5636f43172f60,0x84c87814a1f0ab72,0x8cc702081a6439ec
    dq 0x90befffa23631e28,0xa4506cebde82bde9,0xbef9a3f7b2c67915,0xc67178f2e372532b
    dq 0xca273eceea26619c,0xd186b8c721c0c207,0xeada7dd6cde0eb1e,0xf57d4f7fee6ed178
    dq 0x06f067aa72176fba,0x0a637dc5a2c898a6,0x113f9804bef90dae,0x1b710b35131c471b
    dq 0x28db77f523047d84,0x32caab7b40c72493,0x3c9ebe0a15c9bebc,0x431d67c49c100d4c
    dq 0x4cc5d4becb3e42b6,0x597f299cfc657e2a,0x5fcb6fab3ad6faec,0x6c44198c4a475817
H512:
    dq 0x6a09e667f3bcc908,0xbb67ae8584caa73b,0x3c6ef372fe94f82b,0xa54ff53a5f1d36f1
    dq 0x510e527fade682d1,0x9b05688c2b3e6c1f,0x1f83d9abfb41bd6b,0x5be0cd19137e2179
H384:
    dq 0xcbbb9d5dc1059ed8,0x629a292a367cd507,0x9159015a3070dd17,0x152fecd8f70e5939
    dq 0x67332667ffc00b31,0x8eb44a8768581511,0xdb0c2e0d64f98fa7,0x47b5481dbefa4fa4

section .text
global sha512, hmac_sha384

; sha512_block: rdi = stato (8 qword), rsi = blocco (128 byte)
sha512_block:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 640
    xor ecx, ecx
.w1:
    mov rax, [rsi + rcx * 8]
    bswap rax
    mov [rsp + rcx * 8], rax
    inc ecx
    cmp ecx, 16
    jb .w1
.w2:
    mov rax, [rsp + rcx * 8 - 16]
    mov rdx, rax
    ror rax, 19
    mov rbx, rdx
    ror rbx, 61
    xor rax, rbx
    shr rdx, 6
    xor rax, rdx
    add rax, [rsp + rcx * 8 - 56]
    mov rdx, [rsp + rcx * 8 - 120]
    mov rbx, rdx
    ror rdx, 1
    mov rbp, rbx
    ror rbp, 8
    xor rdx, rbp
    shr rbx, 7
    xor rdx, rbx
    add rax, rdx
    add rax, [rsp + rcx * 8 - 128]
    mov [rsp + rcx * 8], rax
    inc ecx
    cmp ecx, 80
    jb .w2
    mov r8, [rdi]
    mov r9, [rdi + 8]
    mov r10, [rdi + 16]
    mov r11, [rdi + 24]
    mov r12, [rdi + 32]
    mov r13, [rdi + 40]
    mov r14, [rdi + 48]
    mov r15, [rdi + 56]
    lea rsi, [K512]
    xor ecx, ecx
.r:
    mov rax, r12
    ror rax, 14
    mov rdx, r12
    ror rdx, 18
    xor rax, rdx
    mov rdx, r12
    ror rdx, 41
    xor rax, rdx
    mov rdx, r13
    xor rdx, r14
    and rdx, r12
    xor rdx, r14
    add rax, rdx
    add rax, r15
    add rax, [rsi + rcx * 8]
    add rax, [rsp + rcx * 8]
    mov rdx, r8
    ror rdx, 28
    mov rbx, r8
    ror rbx, 34
    xor rdx, rbx
    mov rbx, r8
    ror rbx, 39
    xor rdx, rbx
    mov rbx, r8
    or rbx, r9
    and rbx, r10
    mov rbp, r8
    and rbp, r9
    or rbx, rbp
    add rdx, rbx
    mov r15, r14
    mov r14, r13
    mov r13, r12
    lea r12, [r11 + rax]
    mov r11, r10
    mov r10, r9
    mov r9, r8
    lea r8, [rax + rdx]
    inc ecx
    cmp ecx, 80
    jb .r
    add [rdi], r8
    add [rdi + 8], r9
    add [rdi + 16], r10
    add [rdi + 24], r11
    add [rdi + 32], r12
    add [rdi + 40], r13
    add [rdi + 48], r14
    add [rdi + 56], r15
    add rsp, 640
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

sha512:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 64 + 256
    mov r12, rdi                ; dati
    mov r13, rsi                ; lunghezza
    mov r14, rdx                ; uscita
    mov r15d, ecx
    lea rbx, [rsp + 64]         ; coda (fino a 2 blocchi)
    mov rsi, [H512 + 0]
    lea rsi, [H512]
    test r15d, r15d
    jz .i
    lea rsi, [H384]
.i:
    mov rdi, rsp
    mov ecx, 8
    rep movsq
    mov rbp, r13
.blk:
    cmp rbp, 128
    jb .tail
    mov rdi, rsp
    mov rsi, r12
    call sha512_block
    add r12, 128
    sub rbp, 128
    jmp .blk
.tail:
    mov rdi, rbx
    xor eax, eax
    mov ecx, 32
    rep stosq
    mov rdi, rbx
    mov rsi, r12
    mov rcx, rbp
    rep movsb
    mov byte [rbx + rbp], 0x80
    mov ecx, 128
    cmp rbp, 112
    jb .l
    mov ecx, 256
.l:
    mov rax, r13
    shl rax, 3
    bswap rax
    mov [rbx + rcx - 8], rax
    mov rax, r13
    shr rax, 61
    bswap rax
    mov [rbx + rcx - 16], rax
    mov rbp, rcx
    xor r12d, r12d
.t:
    mov rdi, rsp
    lea rsi, [rbx + r12]
    call sha512_block
    add r12d, 128
    cmp r12, rbp
    jb .t
    mov ecx, 8
    test r15d, r15d
    jz .o8
    mov ecx, 6                  ; SHA-384: solo 48 byte
.o8:
    mov rdi, r14
    xor esi, esi
.o:
    mov rax, [rsp + rsi * 8]
    bswap rax
    mov [rdi + rsi * 8], rax
    inc esi
    cmp esi, ecx
    jb .o
    add rsp, 64 + 256
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; HMAC-SHA384 (RFC 2104): rdi = chiave (<= 128 byte), esi = lunghezza chiave, rdx = dati, ecx = lunghezza dati (<= 512),
;                          r8 = 48 byte in uscita
hmac_sha384:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 832
    mov rbx, rdi
    mov r9d, esi
    mov r12, rdx
    mov r13, rcx
    mov r14, r8
    mov rdi, rsp
    xor eax, eax
    mov ecx, 16
    rep stosq
    mov rdi, rsp
    mov rsi, rbx
    mov ecx, r9d
    rep movsb
    xor ecx, ecx
.k: mov al, [rsp + rcx]
    mov dl, al
    xor al, 0x36
    mov [rsp + rcx], al
    xor dl, 0x5c
    mov [rsp + 640 + rcx], dl
    inc ecx
    cmp ecx, 128
    jb .k
    lea rdi, [rsp + 128]
    mov rsi, r12
    mov rcx, r13
    rep movsb
    mov rdi, rsp
    lea rsi, [r13 + 128]
    lea rdx, [rsp + 768]
    mov ecx, 1
    call sha512
    lea rdi, [rsp + 640]
    mov esi, 176
    mov rdx, r14
    mov ecx, 1
    call sha512
    add rsp, 832
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
