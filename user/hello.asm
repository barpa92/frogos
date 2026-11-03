; hello - programma Linux x86-64 in assembly puro: nessuna libreria.
; Gira identico su Linux e su Frog.
bits 64
section .rodata
msg:    db "Ciao da un ELF Linux scritto in assembly!", 10
len     equ $ - msg

section .text
global _start
_start:
    mov eax, 1          ; write
    mov edi, 1          ; stdout
    lea rsi, [rel msg]
    mov edx, len
    syscall
    mov eax, 60         ; exit
    xor edi, edi
    syscall
