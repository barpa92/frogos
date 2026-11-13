; prova della crittografia: legge stdin, argv[1] sceglie la funzione
;   sha: scrive lo SHA-256 dell'input
;   hmac: input = 1 byte lunghezza chiave | chiave | messaggio
bits 64
default rel
extern sha256, hmac_sha256, x25519, aead_seal, aead_open
section .bss
buf: resb 1<<20
out: resb 256
section .text
global _start
_start:
    mov rbx, [rsp + 16]         ; argv[1]
    xor r12d, r12d
.rd:
    xor edi, edi
    lea rsi, [buf]
    add rsi, r12
    mov edx, 1<<20
    sub rdx, r12
    xor eax, eax
    syscall                     ; read (a pezzi, se arriva da una pipe)
    test rax, rax
    jle .rdone
    add r12, rax
    jmp .rd
.rdone:
    mov al, [rbx]
    cmp al, 'x'
    jne .nx
    lea rdi, [out]              ; x: 32 byte scalare + 32 byte punto
    lea rsi, [buf]
    lea rdx, [buf + 32]
    call x25519
    mov edx, 32
    jmp .w
.nx:
    cmp al, 'e'                 ; e/d: chiave 32 | nonce 12 | aadlen 1 | aad | dati  (cifra/decifra)
    je .aead
    cmp al, 'd'
    je .aead
    cmp al, 's'
    jne .hmac
    lea rdi, [buf]
    mov rsi, r12
    lea rdx, [out]
    call sha256
    mov edx, 32
    jmp .w
.aead:
    lea rdi, [buf]
    lea rsi, [buf + 32]
    movzx r13d, byte [buf + 44]
    lea rdx, [buf + 45]
    mov rcx, r13
    lea r8, [rdx + r13]         ; dati
    mov r9, r12
    sub r9, 45
    sub r9, r13
    mov r14, r8
    mov r15, r9
    cmp al, 'd'
    je .dec
    call aead_seal
    lea rsi, [r14]
    lea rdx, [r15 + 16]
    jmp .wr
.dec:
    sub r9, 16
    mov r15, r9
    call aead_open
    test eax, eax
    jnz .bad
    mov rsi, r14
    mov rdx, r15
    jmp .wr
.bad:
    mov edi, 1
    mov eax, 60
    syscall
.wr:
    mov edi, 1
    mov eax, 1
    syscall
    xor edi, edi
    mov eax, 60
    syscall
.hmac:
    movzx esi, byte [buf]
    lea rdi, [buf + 1]
    lea rdx, [rdi + rsi]
    mov rcx, r12
    sub rcx, rsi
    dec rcx
    lea r8, [out]
    call hmac_sha256
    mov edx, 32
.w: mov edi, 1
    lea rsi, [out]
    mov eax, 1
    syscall
    mov edi, 0
    mov eax, 60
    syscall
