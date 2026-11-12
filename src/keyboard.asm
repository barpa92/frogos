; =============================================================================
;  Frog OS - keyboard.asm
;  Input a interrupt: tastiera PS/2 (IRQ1, scancode set 1, layout US) e porta
;  seriale COM1 (IRQ4). I caratteri finiscono in un buffer circolare; getc
;  dorme con hlt finché il buffer è vuoto, quindi la CPU resta a riposo.
; =============================================================================
bits 64

extern signal_pending, gui_key
extern irq_install, sleep_on, wakeup, kbd_chan, poll_chan, cur_task, tty_intr, tty_lflag, putc
T_KILL equ 88

COM1        equ 0x3F8

KBUF_SIZE   equ 4096

section .bss
kbuf:       resb KBUF_SIZE      ; come il buffer di riga di Linux (4096)
kbuf_head:  resw 1              ; prossima posizione di scrittura
kbuf_tail:  resw 1              ; prossima posizione di lettura
shift_down: resb 1
ctrl_down:  resb 1
caps_on:    resb 1
e0:         resb 1
swallow:    resb 1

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
; tasti con prefisso E0 -> carattere finale della sequenza "ESC ["
e0seq:      db 0x48, 'A', 0x50, 'B', 0x4D, 'C', 0x4B, 'D', 0x47, 'H', 0x4F, 'F'
            db 0x53, '3', 0x49, '5', 0x51, '6', 0x52, '2', 0

section .text
global kbd_init, getc, kbd_avail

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
; kbuf_push: al = carattere (chiamata solo dagli IRQ, interrupt già spenti).
; Ctrl-C non entra nel buffer: diventa SIGINT per il gruppo in primo piano.
kbuf_push:
    cmp al, 3
    jne .store
    test dword [tty_lflag], 1   ; ISIG
    jz .store
    mov edi, '^'
    call putc
    mov edi, 'C'
    call putc
    mov edi, 10
    call putc
    jmp tty_intr
.store:
    movzx ecx, word [kbuf_head]
    lea edx, [ecx + 1]
    and edx, KBUF_SIZE - 1
    cmp dx, [kbuf_tail]
    je .full                    ; buffer pieno: il carattere va perso
    mov [kbuf + rcx], al
    mov [kbuf_head], dx
    mov rdi, kbd_chan           ; sveglia chi aspetta un tasto
    call wakeup
    mov rdi, poll_chan
    call wakeup
.full:
    ret

; ----------------------------------------------------------------------------
kbd_irq:
    in al, 0x60
    push rax
    movzx edi, al
    call gui_key                ; in grafica il tasto puo' essere di una finestra
    mov [swallow], al
    pop rax
    cmp al, 0xE0                ; prefisso dei tasti "estesi" (frecce ecc.)
    jne .noe0
    mov byte [e0], 1
    ret
.noe0:
    cmp byte [e0], 0
    je .norm
    mov byte [e0], 0
    cmp al, 0x1D                ; Ctrl destro
    je .ctrl_on
    cmp al, 0x9D
    je .ctrl_off
    cmp byte [swallow], 0
    jne .done
    mov rsi, e0seq              ; frecce, Home, Fine, Canc: sequenze ANSI
.e0l:
    mov ah, [rsi]
    test ah, ah
    jz .done
    cmp ah, al
    je .e0hit
    add rsi, 2
    jmp .e0l
.e0hit:
    movzx eax, byte [rsi + 1]
    push rax
    mov al, 27
    call kbuf_push
    mov al, '['
    call kbuf_push
    pop rax
    cmp al, '0'                 ; "ESC [ n ~" oppure "ESC [ lettera"
    jb .e0one
    cmp al, '9'
    ja .e0one
    call kbuf_push
    mov al, '~'
.e0one:
    jmp kbuf_push
.norm:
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
    cmp al, 0x1D
    je .ctrl_on
    cmp al, 0x9D
    je .ctrl_off
    test al, 0x80               ; rilascio tasto
    jnz .done
    cmp byte [swallow], 0       ; il tasto e' andato a un programma grafico
    jne .done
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
    cmp byte [ctrl_down], 0     ; Ctrl + lettera = codice di controllo
    je kbuf_push
    mov cl, al
    or cl, 0x20
    cmp cl, 'a'
    jb kbuf_push
    cmp cl, 'z'
    ja kbuf_push
    mov al, cl
    and al, 0x1F
    jmp kbuf_push
.ctrl_on:
    mov byte [ctrl_down], 1
    ret
.ctrl_off:
    mov byte [ctrl_down], 0
    ret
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
; kbd_avail: eax = 1 se ci sono caratteri da leggere
kbd_avail:
    xor eax, eax
    mov cx, [kbuf_tail]
    cmp cx, [kbuf_head]
    setne al
    ret

; getc: restituisce in al il prossimo carattere. Se il buffer e' vuoto il
; processo dorme finche' l'IRQ della tastiera o della seriale non lo sveglia.
; rax = -1 se un segnale fatale interrompe l'attesa.
getc:
    cli
    movzx ecx, word [kbuf_tail]
    cmp cx, [kbuf_head]
    jne .take
    call signal_pending
    test rax, rax
    jnz .intr
    mov rdi, kbd_chan
    call sleep_on
    jmp getc
.take:
    movzx eax, byte [kbuf + rcx]
    inc ecx
    and ecx, KBUF_SIZE - 1
    mov [kbuf_tail], cx
    sti
    ret
.intr:
    sti
    mov rax, -1
    ret
