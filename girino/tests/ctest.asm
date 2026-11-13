; prova della crittografia: legge stdin, argv[1] sceglie la funzione
;   sha: scrive lo SHA-256 dell'input
;   hmac: input = 1 byte lunghezza chiave | chiave | messaggio
bits 64
default rel
extern sha256_init, sha256_update, sha256_final, sha256, hmac_sha256, x25519, aead_seal, aead_open, gcm_seal, gcm_open, gcm256_seal, gcm256_open, gcm_hw
section .bss
buf: resb 1<<20
out: resb 256
section .text
global _start
_start:
    cmp qword [rsp], 3          ; argv[2] presente: GCM solo software
    jb .nosw
    mov dword [gcm_hw], 0
.nosw:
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
    cmp al, 'E'                 ; E/D: come e/d ma AES-128-GCM (chiave: i primi 16 byte)
    je .aead
    cmp al, 'D'
    je .aead
    cmp al, 'F'                 ; F/G: AES-256-GCM (chiave: 32 byte)
    je .aead
    cmp al, 'G'
    je .aead
    cmp al, 'i'                 ; i: 1 byte = dimensione dei pezzi, poi i dati: SHA-256 a pezzi
    je .inc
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
    cmp al, 'D'
    je .gdec
    cmp al, 'G'
    je .g2dec
    cmp al, 'F'
    jne .c1
    call gcm256_seal
    jmp .sd
.c1:
    cmp al, 'E'
    jne .chs
    call gcm_seal
    jmp .sd
.chs:
    call aead_seal
.sd:
    lea rsi, [r14]
    lea rdx, [r15 + 16]
    jmp .wr
.g2dec:
    sub r9, 16
    mov r15, r9
    call gcm256_open
    jmp .dc
.gdec:
    sub r9, 16
    mov r15, r9
    call gcm_open
    jmp .dc
.dec:
    sub r9, 16
    mov r15, r9
    call aead_open
.dc:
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
.inc:
    sub rsp, 112
    mov rdi, rsp
    call sha256_init
    movzx r13d, byte [buf]
    lea r14, [buf + 1]
    lea r15, [r12 - 1]
.ic:
    test r15, r15
    jz .id
    mov rdx, r13
    cmp rdx, r15
    cmova rdx, r15
    mov rdi, rsp
    mov rsi, r14
    push rdx
    call sha256_update
    pop rdx
    add r14, rdx
    sub r15, rdx
    jmp .ic
.id:
    mov rdi, rsp
    lea rsi, [out]
    call sha256_final
    add rsp, 112
    mov edx, 32
    jmp .w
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
