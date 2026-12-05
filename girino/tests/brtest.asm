bits 64
default rel
extern brotli_decode
section .bss
src: resb 1<<22
dst: resb 1<<24
section .text
global _start
_start:
    xor r12d, r12d
.rd: xor edi, edi
    lea rsi, [src]
    add rsi, r12
    mov edx, 1<<20
    xor eax, eax
    syscall
    test rax, rax
    jle .go
    add r12, rax
    jmp .rd
.go:
    lea rdi, [dst]
    lea rsi, [src]
    mov rdx, r12
    mov rcx, 1<<24
    call brotli_decode
    test rax, rax
    js .bad
    mov rdx, rax
    mov edi, 1
    lea rsi, [dst]
    mov eax, 1
    syscall
    xor edi, edi
    mov eax, 60
    syscall
.bad:
    mov edi, 3
    mov eax, 60
    syscall
