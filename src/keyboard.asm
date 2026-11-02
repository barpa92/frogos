; =============================================================================
;  Frog OS - keyboard.asm
;  Input da tastiera PS/2 (scancode set 1, layout US) e da porta seriale COM1.
;  Per ora in polling; gli interrupt arriveranno con IDT + PIC/APIC.
; =============================================================================
bits 64

COM1        equ 0x3F8

section .data
shift_down: db 0

section .rodata
; scancode set 1, 0x00..0x39
keymap:
    db 0, 27, "1234567890-=", 8, 9
    db "qwertyuiop[]", 10, 0
    db "asdfghjkl;'", 0x60, 0, 0x5C
    db "zxcvbnm,./", 0, '*', 0, ' '
keymap_shift:
    db 0, 27, "!@#$%^&*()_+", 8, 9
    db "QWERTYUIOP{}", 10, 0
    db 'ASDFGHJKL:"~', 0, '|'
    db "ZXCVBNM<>?", 0, '*', 0, ' '
KEYMAP_LEN equ keymap_shift - keymap

section .text
global getc

; getc: attende un carattere, lo restituisce in al (\n per invio, 8 per backspace)
getc:
.poll:
    ; --- seriale ---
    mov dx, COM1 + 5
    in al, dx
    test al, 1
    jz .keyboard
    mov dx, COM1
    in al, dx
    cmp al, 13
    jne .s1
    mov al, 10
.s1:
    cmp al, 127
    jne .s2
    mov al, 8
.s2:
    ret

    ; --- tastiera PS/2 ---
.keyboard:
    in al, 0x64
    test al, 1
    jz .idle
    test al, 0x20               ; dato del mouse: scartalo
    jnz .discard
    in al, 0x60
    cmp al, 0x2A
    je .shift_on
    cmp al, 0x36
    je .shift_on
    cmp al, 0xAA
    je .shift_off
    cmp al, 0xB6
    je .shift_off
    test al, 0x80               ; rilascio tasto
    jnz .poll
    movzx ecx, al
    cmp ecx, KEYMAP_LEN
    jae .poll
    cmp byte [shift_down], 0
    jne .shifted
    mov al, [keymap + rcx]
    jmp .got
.shifted:
    mov al, [keymap_shift + rcx]
.got:
    test al, al
    jz .poll
    ret

.shift_on:
    mov byte [shift_down], 1
    jmp .poll
.shift_off:
    mov byte [shift_down], 0
    jmp .poll
.discard:
    in al, 0x60
    jmp .poll
.idle:
    pause
    jmp .poll
