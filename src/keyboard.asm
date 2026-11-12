; =============================================================================
;  Frog OS - keyboard.asm
;  Input a interrupt: tastiera PS/2 (IRQ1, scancode set 1, layout US) e porta
;  seriale COM1 (IRQ4). I caratteri finiscono in un buffer circolare; getc
;  dorme con hlt finché il buffer è vuoto, quindi la CPU resta a riposo.
; =============================================================================
bits 64

extern signal_pending, gui_key, wl_keymap_changed, boot_cmdline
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
altgr_down: resb 1
e0:         resb 1
swallow:    resb 1

section .data
global kbd_layout, kbd_altgr, keytab_cur, kbd_set_layout
keytab_cur: dq keytab_us
kbd_layout: dd 0                ; 0 = us, 1 = it
kbd_altgr:  db 0                ; il layout usa AltGr (Alt destro) per il terzo livello

section .rodata
; scancode set 1, 0x00..0x39
%include "keytab.inc"
s_kbdopt:   db "kbd=it", 0
; tasti con prefisso E0 -> carattere finale della sequenza "ESC ["
e0seq:      db 0x48, 'A', 0x50, 'B', 0x4D, 'C', 0x4B, 'D', 0x47, 'H', 0x4F, 'F'
            db 0x53, '3', 0x49, '5', 0x51, '6', 0x52, '2', 0

section .text
global kbd_init, getc, kbd_avail

; ----------------------------------------------------------------------------
; kbd_set_layout: edi = 0 (us) o 1 (it) -> rax = 0 / -EINVAL
kbd_set_layout:
    cmp edi, 1
    ja .inval
    mov [kbd_layout], edi
    mov rax, keytab_us
    mov cl, KBD_ALTGR_US
    test edi, edi
    jz .set
    mov rax, keytab_it
    mov cl, KBD_ALTGR_IT
.set:
    mov [keytab_cur], rax
    mov [kbd_altgr], cl
    mov byte [altgr_down], 0
    call wl_keymap_changed      ; i programmi grafici ricevono la mappa nuova
    xor eax, eax
    ret
.inval:
    mov rax, -22
    ret

kbd_init:
    mov rsi, boot_cmdline       ; "kbd=it" sulla riga di comando del kernel
.opt:
    cmp byte [rsi], 0
    je .optdone
    mov rdi, s_kbdopt
    mov rdx, rsi
.optc:
    mov al, [rdi]
    test al, al
    jz .optit
    cmp al, [rdx]
    jne .optn
    inc rdi
    inc rdx
    jmp .optc
.optn:
    inc rsi
    jmp .opt
.optit:
    mov edi, 1
    call kbd_set_layout
.optdone:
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
    cmp al, 0x38                ; AltGr (solo nei layout che lo usano)
    jne .noag
    mov cl, [kbd_altgr]
    mov [altgr_down], cl
    ret
.noag:
    cmp al, 0xB8
    jne .noag2
    mov byte [altgr_down], 0
    ret
.noag2:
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
    movzx eax, byte [shift_down]
    movzx edx, byte [altgr_down]
    lea eax, [rax + rdx*2]      ; livello: Maiusc, AltGr o tutti e due
    shl eax, 8
    add rax, [keytab_cur]
    movzx eax, word [rax + rcx*2]
    test eax, eax
    jz .done
    cmp byte [caps_on], 0       ; Caps Lock inverte solo le lettere
    je .ctrl
    mov ecx, eax
    or ecx, 0x20
    cmp ecx, 'a'
    jb .ctrl
    cmp ecx, 'z'
    ja .ctrl
    xor eax, 0x20
.ctrl:
    cmp byte [ctrl_down], 0     ; Ctrl + lettera = codice di controllo
    je .utf8
    mov ecx, eax
    or ecx, 0x20
    cmp ecx, 'a'
    jb .utf8
    cmp ecx, 'z'
    ja .utf8
    mov eax, ecx
    and eax, 0x1F
    jmp kbuf_push
.utf8:                          ; alla console arrivano byte UTF-8, come su Linux
    cmp eax, 0x80
    jb kbuf_push
    push rbx
    mov ebx, eax
    cmp eax, 0x800
    jae .three
    shr eax, 6
    or al, 0xC0
    call kbuf_push
    jmp .last
.three:
    shr eax, 12
    or al, 0xE0
    call kbuf_push
    mov eax, ebx
    shr eax, 6
    and al, 0x3F
    or al, 0x80
    call kbuf_push
.last:
    mov eax, ebx
    and al, 0x3F
    or al, 0x80
    pop rbx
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
