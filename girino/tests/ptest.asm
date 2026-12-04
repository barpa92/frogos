; prova della crittografia a chiave pubblica: legge stdin, argv[1] sceglie la funzione
;   m: 2 byte (lunghezza L del modulo, big endian) | modulo | base (L byte) | esponente (L byte) -> base^exp mod modulo (L byte)
;   h: 1 byte (0 = SHA-512, 1 = SHA-384) + dati -> digest
bits 64
default rel
extern sha512, hmac_sha384, mc_init, mc_exp, bn_from_be, bn_to_be, pk_verify, x509_set_ca, x509_check, x509_cv, p256_ecdh
section .bss
buf: resb 1<<20
out: resb 4096
req: resq 16
section .text
global _start
_start:
    mov rbx, [rsp + 16]
    xor r12d, r12d
.rd:
    xor edi, edi
    lea rsi, [buf]
    add rsi, r12
    mov edx, 1<<20
    sub rdx, r12
    xor eax, eax
    syscall
    test rax, rax
    jle .rdone
    add r12, rax
    jmp .rd
.rdone:
    mov al, [rbx]
    cmp al, 'h'
    jne .n1
    lea rdi, [buf + 1]
    lea rsi, [r12 - 1]
    lea rdx, [out]
    movzx ecx, byte [buf]
    call sha512
    mov edx, 64
    cmp byte [buf], 0
    je .w
    mov edx, 48
    jmp .w
.n1:
    cmp al, 'e'                 ; e: scalare (32) [punto x||y (64)] -> k*P (o k*G) x||y, o niente se non valido
    jne .n1e
    lea rdi, [buf]
    xor esi, esi
    cmp r12, 96
    jb .eg
    lea rsi, [buf + 32]
.eg:
    lea rdx, [out]
    call p256_ecdh
    xor edx, edx
    test eax, eax
    jz .w
    mov edx, 64
    jmp .w
.n1e:
    cmp al, 'M'                 ; M: klen(1) chiave dati -> HMAC-SHA384
    jne .n1b
    movzx esi, byte [buf]
    lea rdi, [buf + 1]
    lea rdx, [rdi + rsi]
    lea rcx, [r12 - 1]
    sub rcx, rsi
    lea r8, [out]
    call hmac_sha384
    mov edx, 48
    jmp .w
.n1b:
    cmp al, 'm'
    jne .n2
    movzx r13d, byte [buf]
    shl r13d, 8
    movzx eax, byte [buf + 1]
    or r13d, eax                ; L
    lea r14d, [r13 + 7]
    shr r14d, 3                 ; limbi
    sub rsp, 8192
    mov rbp, rsp                ; mc (1040) | N .. usiamo regioni distinte
    lea rdi, [rbp + 1536]
    lea rsi, [buf + 2]
    mov rdx, r13
    mov ecx, r14d
    call bn_from_be             ; N
    mov rdi, rbp
    lea rsi, [rbp + 1536]
    mov edx, r14d
    call mc_init
    lea rdi, [rbp + 2048]
    lea rsi, [buf + 2]
    add rsi, r13
    mov rdx, r13
    mov ecx, r14d
    call bn_from_be             ; base
    lea rdi, [rbp + 2560]
    lea rsi, [buf + 2]
    lea rsi, [rsi + r13 * 2]
    mov rdx, r13
    mov ecx, r14d
    call bn_from_be             ; esponente
    mov rdi, rbp
    lea rsi, [rbp + 3072]
    lea rdx, [rbp + 2048]
    lea rcx, [rbp + 2560]
    mov r8d, r14d
    call mc_exp
    lea rdi, [out]
    lea rsi, [rbp + 3072]
    mov rdx, r13
    call bn_to_be
    mov rdx, r13
    jmp .w
.n2:
    cmp al, 'v'
    jne .n3
    ; v: tipo(1) formato(1) hash(1) l1(2) l2(2) lsig(2) lmsg(2) | chiave1 | chiave2 | firma | messaggio
    lea rdi, [req]
    movzx eax, byte [buf]
    mov [rdi], rax
    movzx eax, byte [buf + 1]
    mov [rdi + 40], rax
    movzx eax, byte [buf + 2]
    mov [rdi + 48], rax
    movzx eax, word [buf + 3]
    xchg al, ah
    mov [rdi + 16], rax
    movzx eax, word [buf + 5]
    xchg al, ah
    mov [rdi + 32], rax
    movzx eax, word [buf + 7]
    xchg al, ah
    mov [rdi + 64], rax
    movzx eax, word [buf + 9]
    xchg al, ah
    mov [rdi + 80], rax
    lea rax, [buf + 11]
    mov [rdi + 8], rax
    add rax, [rdi + 16]
    mov [rdi + 24], rax
    add rax, [rdi + 32]
    mov [rdi + 56], rax
    add rax, [rdi + 64]
    mov [rdi + 72], rax
    call pk_verify
    mov [out], al
    mov edx, 1
    jmp .w
.n3:
    cmp al, 'c'
    jne .n4
    ; c: lpath(1) path\0 | lhost(1) host\0 | sigalg(2) lsig(2) sig | lhash(1) thash | messaggio Certificate
    lea rbx, [buf]
    movzx eax, byte [rbx]
    lea rdi, [rbx + 1]
    lea rbx, [rbx + rax + 2]
    call x509_set_ca
    mov rbp, rbx                ; host
    movzx eax, byte [rbx]
    inc rbp
    lea rbx, [rbx + rax + 2]
    movzx r13d, word [rbx]      ; sigalg (be)
    xchg r13b, r13b
    rol r13w, 8
    movzx r14d, word [rbx + 2]
    rol r14w, 8
    lea r15, [rbx + 4]          ; firma
    movzx ecx, byte [r15 + r14] ; lunghezza dell'hash (32 o 48)
    mov [out + 8], ecx
    lea rbx, [r15 + r14 + 1]
    add rbx, rcx                ; messaggio
    lea rax, [buf]
    add rax, r12
    sub rax, rbx
    mov rdi, rbx
    mov esi, eax
    mov rdx, rbp
    call x509_check
    mov [out], al
    mov byte [out + 1], 2
    test eax, eax
    jnz .cdone
    mov edi, r13d
    mov rsi, r15
    mov edx, r14d
    lea rcx, [r15 + r14 + 1]
    mov r8d, [out + 8]
    call x509_cv
    mov [out + 1], al
.cdone:
    mov edx, 2
    jmp .w
.n4:
    mov edi, 2
    jmp .exit
.w:
    mov edi, 1
    lea rsi, [out]
    mov eax, 1
    syscall
    xor edi, edi
.exit:
    mov eax, 60
    syscall
