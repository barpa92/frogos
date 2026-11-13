; prova del TLS: tlstest PORTA  -> si collega a 127.0.0.1, fa GET / e scrive la risposta
bits 64
default rel
extern tls_connect, tls_send, tls_recv, x509_set_ca, tls_insecure
section .rodata
req: db "GET ", " HTTP/1.0", 13, 10, "Host: localhost", 13, 10, 13, 10
reqend:
host: db "localhost", 0
section .bss
sa: resb 16
rq: resb 512
buf: resb 65536
section .text
global _start
_start:
    mov rsi, [rsp + 16]         ; argv[1] = porta
    xor eax, eax
.p: movzx ecx, byte [rsi]
    sub ecx, '0'
    cmp ecx, 9
    ja .pd
    imul eax, eax, 10
    add eax, ecx
    inc rsi
    jmp .p
.pd:
    xchg al, ah
    mov [sa + 2], ax
    mov word [sa], 2
    mov dword [sa + 4], 0x0100007f
    mov edi, 2
    mov esi, 1
    xor edx, edx
    mov eax, 41
    syscall
    mov ebx, eax
    mov edi, ebx
    lea rsi, [sa]
    mov edx, 16
    mov eax, 42
    syscall
    test eax, eax
    jnz .fail
    mov rax, [rsp]              ; argv[3] = nome (opz.), argv[4] = file delle radici (opz.), argv[5] = insecure
    lea rsi, [host]
    cmp rax, 3
    jbe .nh
    mov rsi, [rsp + 32]
.nh:
    push rsi
    cmp rax, 4
    jbe .nca
    mov rdi, [rsp + 8 + 40]
    call x509_set_ca
.nca:
    mov rax, [rsp + 8]
    cmp rax, 5
    jbe .nin
    mov dword [tls_insecure], 1
.nin:
    pop rsi
    mov edi, ebx
    call tls_connect
    test eax, eax
    jnz .fail
    lea rdi, [rq]               ; richiesta: GET <argv[2]> HTTP/1.0 ...
    mov dword [rdi], 'GET '
    add rdi, 4
    mov rsi, [rsp + 24]
.cp: lodsb
    test al, al
    jz .cd
    stosb
    jmp .cp
.cd:
    lea rsi, [req + 4]
    mov ecx, reqend - req - 4
    rep movsb
    lea rsi, [rq]
    mov rdx, rdi
    sub rdx, rsi
    mov rdi, rsi
    mov rsi, rdx
    call tls_send
    test eax, eax
    js .fail
.r: lea rdi, [buf]
    mov esi, 65536
    call tls_recv
    test eax, eax
    jle .end
    mov edx, eax
    mov edi, 1
    lea rsi, [buf]
    mov eax, 1
    syscall
    jmp .r
.end:
    xor edi, edi
    mov eax, 60
    syscall
.fail:
    neg eax
    mov edi, eax
    add edi, 100
    mov eax, 60
    syscall
