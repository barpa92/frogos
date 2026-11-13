; =============================================================================
;  Girino - sha256.asm: SHA-256 e HMAC-SHA256 (base del TLS 1.3).
;  Convenzione System V: rdi, rsi, rdx, rcx, r8; si preservano rbx, rbp, r12-r15.
;  Contesto (112 byte): stato 8 dword | blocco 64 byte | lunghezza totale (q) | byte nel blocco (d)
; =============================================================================
bits 64
default rel

CTX_STATE equ 0
CTX_BUF   equ 32
CTX_LEN   equ 96
CTX_BLEN  equ 104
CTX_SIZE  equ 112

section .rodata
align 16
K256:
    dd 0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5
    dd 0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174
    dd 0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da
    dd 0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967
    dd 0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85
    dd 0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070
    dd 0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3
    dd 0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2
H0:
    dd 0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19

section .text
global sha256_init, sha256_update, sha256_final, sha256, hmac_sha256

sha256_init:                    ; rdi = contesto
    lea rsi, [H0]
    mov ecx, 8
.l: mov eax, [rsi]
    mov [rdi], eax
    add rsi, 4
    add rdi, 4
    loop .l
    ; azzera lunghezza e byte nel blocco (rdi ora punta a CTX_BUF)
    mov qword [rdi + 64], 0
    mov dword [rdi + 72], 0
    ret

; comprime un blocco: rdi = stato, rsi = 64 byte. Distrugge rax, rcx, rdx, rsi.
compress:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 256
    mov rbp, rsp
    xor ecx, ecx
.ld:                            ; W[0..15] dal blocco, big endian
    mov eax, [rsi + rcx*4]
    bswap eax
    mov [rbp + rcx*4], eax
    inc ecx
    cmp ecx, 16
    jne .ld
.sch:                           ; W[16..63]
    mov eax, [rbp + rcx*4 - 60] ; W[i-15]
    mov edx, eax
    mov esi, eax
    ror eax, 7
    ror edx, 18
    shr esi, 3
    xor eax, edx
    xor eax, esi                ; s0
    mov edx, [rbp + rcx*4 - 8]  ; W[i-2]
    mov esi, edx
    mov ebx, edx
    ror edx, 17
    ror esi, 19
    shr ebx, 10
    xor edx, esi
    xor edx, ebx                ; s1
    add eax, edx
    add eax, [rbp + rcx*4 - 64] ; W[i-16]
    add eax, [rbp + rcx*4 - 28] ; W[i-7]
    mov [rbp + rcx*4], eax
    inc ecx
    cmp ecx, 64
    jne .sch
    mov r8d,  [rdi]
    mov r9d,  [rdi + 4]
    mov r10d, [rdi + 8]
    mov r11d, [rdi + 12]
    mov r12d, [rdi + 16]
    mov r13d, [rdi + 20]
    mov r14d, [rdi + 24]
    mov r15d, [rdi + 28]
    xor ecx, ecx
.rnd:
    mov eax, r12d
    ror eax, 6
    mov ebx, r12d
    ror ebx, 11
    xor eax, ebx
    mov ebx, r12d
    ror ebx, 25
    xor eax, ebx                ; S1(e)
    mov ebx, r14d
    mov esi, r13d
    xor esi, r14d
    and esi, r12d
    xor ebx, esi                ; Ch
    add eax, ebx
    add eax, r15d
    lea rdx, [K256]
    add eax, [rdx + rcx*4]
    add eax, [rbp + rcx*4]      ; T1
    mov ebx, r8d
    ror ebx, 2
    mov esi, r8d
    ror esi, 13
    xor ebx, esi
    mov esi, r8d
    ror esi, 22
    xor ebx, esi                ; S0(a)
    mov esi, r8d
    or  esi, r9d
    and esi, r10d
    mov edx, r8d
    and edx, r9d
    or  esi, edx                ; Maj
    add ebx, esi                ; T2
    mov r15d, r14d
    mov r14d, r13d
    mov r13d, r12d
    lea r12d, [r11 + rax]
    mov r11d, r10d
    mov r10d, r9d
    mov r9d, r8d
    lea r8d, [rax + rbx]
    inc ecx
    cmp ecx, 64
    jne .rnd
    add [rdi],      r8d
    add [rdi + 4],  r9d
    add [rdi + 8],  r10d
    add [rdi + 12], r11d
    add [rdi + 16], r12d
    add [rdi + 20], r13d
    add [rdi + 24], r14d
    add [rdi + 28], r15d
    add rsp, 256
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

sha256_update:                  ; rdi = ctx, rsi = dati, rdx = lunghezza
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    add [rbx + CTX_LEN], rdx
    mov eax, [rbx + CTX_BLEN]
    test eax, eax
    jz .direct
    mov ecx, 64
    sub ecx, eax                ; spazio nel blocco
    cmp rcx, r13
    cmova rcx, r13              ; min(spazio, lunghezza)
    lea rdi, [rbx + CTX_BUF]
    add rdi, rax
    mov rsi, r12
    add r12, rcx
    sub r13, rcx
    add eax, ecx
    mov [rbx + CTX_BLEN], eax
    rep movsb
    cmp eax, 64
    jne .done
    mov rdi, rbx
    lea rsi, [rbx + CTX_BUF]
    call compress
    mov dword [rbx + CTX_BLEN], 0
.direct:
    cmp r13, 64
    jb .tail
    mov rdi, rbx
    mov rsi, r12
    call compress
    add r12, 64
    sub r13, 64
    jmp .direct
.tail:
    test r13, r13
    jz .done
    lea rdi, [rbx + CTX_BUF]
    mov rsi, r12
    mov rcx, r13
    rep movsb
    mov [rbx + CTX_BLEN], r13d
.done:
    pop r13
    pop r12
    pop rbx
    ret

sha256_final:                   ; rdi = ctx, rsi = 32 byte in uscita
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    mov rax, [rbx + CTX_LEN]
    shl rax, 3
    bswap rax
    push rax                    ; lunghezza in bit, big endian
    mov ecx, [rbx + CTX_BLEN]
    mov byte [rbx + CTX_BUF + rcx], 0x80
    inc ecx
    cmp ecx, 56
    jbe .pad
    mov edx, 64                 ; non c'e' posto per la lunghezza: chiudi questo blocco
    sub edx, ecx
    lea rdi, [rbx + CTX_BUF]
    add rdi, rcx
    mov ecx, edx
    xor eax, eax
    rep stosb
    mov rdi, rbx
    lea rsi, [rbx + CTX_BUF]
    call compress
    xor ecx, ecx
.pad:
    mov edx, 56
    sub edx, ecx
    lea rdi, [rbx + CTX_BUF]
    add rdi, rcx
    mov ecx, edx
    xor eax, eax
    rep stosb
    pop rax
    mov [rbx + CTX_BUF + 56], rax
    mov rdi, rbx
    lea rsi, [rbx + CTX_BUF]
    call compress
    xor ecx, ecx
.out:
    mov eax, [rbx + rcx*4]
    bswap eax
    mov [r12 + rcx*4], eax
    inc ecx
    cmp ecx, 8
    jne .out
    pop r12
    pop rbx
    ret

sha256:                         ; rdi = dati, rsi = lunghezza, rdx = 32 byte in uscita
    push rbx
    push r12
    push r13
    sub rsp, CTX_SIZE
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rdi, rsp
    call sha256_init
    mov rdi, rsp
    mov rsi, rbx
    mov rdx, r12
    call sha256_update
    mov rdi, rsp
    mov rsi, r13
    call sha256_final
    add rsp, CTX_SIZE
    pop r13
    pop r12
    pop rbx
    ret

; hmac_sha256(rdi = chiave, rsi = lung. chiave, rdx = messaggio, rcx = lung., r8 = 32 byte in uscita)
hmac_sha256:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, CTX_SIZE + 64 + 32
    ; [rsp] contesto, [rsp+112] blocco chiave (64), [rsp+176] hash interno (32)
    mov r12, rdx
    mov r13, rcx
    mov r14, r8
    lea rbp, [rsp + CTX_SIZE]
    mov rbx, rdi
    mov r15, rsi
    lea rdi, [rbp]              ; chiave a zero
    xor eax, eax
    mov ecx, 8
    rep stosq
    cmp r15, 64
    jbe .short
    mov rdi, rbx                ; chiave lunga: si usa il suo hash
    mov rsi, r15
    mov rdx, rbp
    call sha256
    jmp .keyed
.short:
    mov rsi, rbx
    mov rdi, rbp
    mov rcx, r15
    rep movsb
.keyed:
    mov rax, 0x3636363636363636 ; ipad
    mov ecx, 8
.i: xor [rbp + rcx*8 - 8], rax
    loop .i
    mov rdi, rsp
    call sha256_init
    mov rdi, rsp
    mov rsi, rbp
    mov edx, 64
    call sha256_update
    mov rdi, rsp
    mov rsi, r12
    mov rdx, r13
    call sha256_update
    mov rdi, rsp
    lea rsi, [rbp + 64]
    call sha256_final
    mov rax, 0x6a6a6a6a6a6a6a6a ; da ipad a opad: 0x36 ^ 0x5c = 0x6a
    mov ecx, 8
.o: xor [rbp + rcx*8 - 8], rax
    loop .o
    mov rdi, rsp
    call sha256_init
    mov rdi, rsp
    mov rsi, rbp
    mov edx, 64
    call sha256_update
    mov rdi, rsp
    lea rsi, [rbp + 64]
    mov edx, 32
    call sha256_update
    mov rdi, rsp
    mov rsi, r14
    call sha256_final
    add rsp, CTX_SIZE + 64 + 32
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
