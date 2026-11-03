; =============================================================================
;  Frog OS - keyboard.asm
;  Input a interrupt: tastiera PS/2 (IRQ1, scancode set 1, layout US) e porta
;  seriale COM1 (IRQ4). I caratteri finiscono in un buffer circolare; getc
;  dorme con hlt finché il buffer è vuoto, quindi la CPU resta a riposo.
; =============================================================================
bits 64

extern irq_install

COM1        equ 0x3F8

section .bss
kbuf:       resb 256            ; indici a 8 bit: il wrap è automatico
kbuf_head:  resb 1              ; prossima posizione di scrittura
kbuf_tail:  resb 1              ; prossima posizione di lettura
shift_down: resb 1
caps_on:    resb 1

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
global kbd_init, getc

; ----------------------------------------------------------------------------
kbd_init:
    ; svuota il controller 8042 da eventuali byte rimasti dal BIOS
.flush:
    in al, 0x64
    test al, 1
    jz .flushed
    in al, 0x60
    jmp .flush
.flushed:
    ; COM1: interrupt su dato ricevuto, OUT2 attivo (instrada l'IRQ al PIC)
    mov dx, COM1 + 4
    mov al, 0x0B
    out dx, al
    mov dx, COM1 + 1
    mov al, 0x01
    out dx, al
    mov edi, 1
    mov rsi, kbd_irq
    call irq_install
    mov edi, 4
    mov rsi, serial_irq
    jmp irq_install

; ----------------------------------------------------------------------------
; kbuf_push: al = carattere (chiamata solo dagli IRQ, interrupt già spenti)
kbuf_push:
    movzx ecx, byte [kbuf_head]
    lea edx, [ecx + 1]
    cmp dl, [kbuf_tail]
    je .full                    ; buffer pieno: il carattere va perso
    mov [kbuf + rcx], al
    mov [kbuf_head], dl
.full:
    ret

; ----------------------------------------------------------------------------
kbd_irq:
    in al, 0x60
    cmp al, 0x2A
    je .shift_on
    cmp al, 0x36
    je .shift_on
    cmp al, 0xAA
    je .shift_off
    cmp al, 0xB6
    je .shift_off
    cmp al, 0x3A
    je .caps
    test al, 0x80               ; rilascio tasto
    jnz .done
    movzx ecx, al
    cmp ecx, KEYMAP_LEN
    jae .done
    cmp byte [shift_down], 0
    jne .shifted
    mov al, [keymap + rcx]
    jmp .got
.shifted:
    mov al, [keymap_shift + rcx]
.got:
    test al, al
    jz .done
    cmp byte [caps_on], 0       ; Caps Lock inverte solo le lettere
    je .push
    mov cl, al
    or cl, 0x20
    cmp cl, 'a'
    jb .push
    cmp cl, 'z'
    ja .push
    xor al, 0x20
.push:
    jmp kbuf_push
.shift_on:
    mov byte [shift_down], 1
    ret
.shift_off:
    mov byte [shift_down], 0
    ret
.caps:
    xor byte [caps_on], 1
.done:
    ret

; ----------------------------------------------------------------------------
serial_irq:
.more:
    mov dx, COM1 + 5
    in al, dx
    test al, 1
    jz .done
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
    call kbuf_push
    jmp .more
.done:
    ret

; ----------------------------------------------------------------------------
; getc: restituisce in al il prossimo carattere, dormendo se non ce ne sono
getc:
    cli
    movzx ecx, byte [kbuf_tail]
    cmp cl, [kbuf_head]
    jne .take
    sti
    hlt                         ; sti+hlt è atomico: nessun IRQ perso
    jmp getc
.take:
    mov al, [kbuf + rcx]
    inc cl
    mov [kbuf_tail], cl
    sti
    ret
