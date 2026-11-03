; =============================================================================
;  Frog OS - console.asm
;  Output su schermo VGA testuale (80x25) e porta seriale COM1 in parallelo.
;  Convenzione: argomenti in rdi/rsi, rax rcx rdx rsi rdi r8-r11 sporcabili.
; =============================================================================
bits 64

VGA         equ 0xFFFF8000000B8000    ; 0xB8000 visto dalla mappa diretta
VGA_COLS    equ 80
VGA_ROWS    equ 25
COM1        equ 0x3F8

section .data
cur_x:      dq 0
cur_y:      dq 0
color:      db 0x0A             ; verde chiaro su nero (è una rana!)
ansi_cls:   db 27, "[2J", 27, "[H", 0

section .bss
numbuf:     resb 32

section .text
global console_init, putc, puts, put_dec, put_dec_w, put_hex, cls, set_color

; ----------------------------------------------------------------------------
console_init:
    mov dx, COM1 + 1            ; niente interrupt
    xor al, al
    out dx, al
    mov dx, COM1 + 3            ; DLAB = 1
    mov al, 0x80
    out dx, al
    mov dx, COM1                ; divisore 1 -> 115200 baud
    mov al, 1
    out dx, al
    mov dx, COM1 + 1
    xor al, al
    out dx, al
    mov dx, COM1 + 3            ; 8N1
    mov al, 0x03
    out dx, al
    mov dx, COM1 + 2            ; FIFO
    mov al, 0xC7
    out dx, al
    mov dx, COM1 + 4            ; DTR + RTS
    mov al, 0x03
    out dx, al
    jmp cls

; ----------------------------------------------------------------------------
; serial_putc: al = carattere
serial_putc:
    push rdx
    push rax
    mov dx, COM1 + 5
.wait:
    in al, dx
    test al, 0x20               ; THR vuoto?
    jz .wait
    pop rax
    mov dx, COM1
    out dx, al
    pop rdx
    ret

; ----------------------------------------------------------------------------
; set_color: dil = attributo VGA
set_color:
    mov [color], dil
    ret

; ----------------------------------------------------------------------------
; putc: dil = carattere
putc:
    push rbx
    movzx eax, dil
    cmp al, 10
    jne .to_serial
    push rax
    mov al, 13
    call serial_putc
    pop rax
.to_serial:
    call serial_putc

    cmp al, 10
    je .newline
    cmp al, 8
    je .backspace
    cmp al, 13
    je .done

    mov rbx, [cur_y]
    imul rbx, VGA_COLS
    add rbx, [cur_x]
    mov ah, [color]
    mov rdx, VGA
    mov [rdx + rbx*2], ax
    inc qword [cur_x]
    cmp qword [cur_x], VGA_COLS
    jb .done
.newline:
    mov qword [cur_x], 0
    inc qword [cur_y]
    cmp qword [cur_y], VGA_ROWS
    jb .done
    call scroll
    jmp .done
.backspace:
    cmp qword [cur_x], 0
    je .done
    dec qword [cur_x]
.done:
    call update_cursor
    pop rbx
    ret

; ----------------------------------------------------------------------------
scroll:
    push rsi
    push rdi
    push rcx
    mov rsi, VGA + VGA_COLS*2
    mov rdi, VGA
    mov rcx, VGA_COLS*(VGA_ROWS-1)*2/8
    rep movsq
    mov rdi, VGA + VGA_COLS*(VGA_ROWS-1)*2
    mov ax, 0x0720              ; riga nuova sempre su sfondo nero, non col colore corrente

    mov rcx, VGA_COLS
    rep stosw
    mov qword [cur_y], VGA_ROWS-1
    pop rcx
    pop rdi
    pop rsi
    ret

; ----------------------------------------------------------------------------
update_cursor:
    push rdx
    push rbx
    mov rbx, [cur_y]
    imul rbx, VGA_COLS
    add rbx, [cur_x]
    mov dx, 0x3D4
    mov al, 0x0F
    out dx, al
    inc dx
    mov al, bl
    out dx, al
    dec dx
    mov al, 0x0E
    out dx, al
    inc dx
    mov al, bh
    out dx, al
    pop rbx
    pop rdx
    ret

; ----------------------------------------------------------------------------
cls:
    push rdi
    push rcx
    mov rdi, VGA
    mov ah, [color]
    mov al, ' '
    mov rcx, VGA_COLS*VGA_ROWS
    rep stosw
    mov qword [cur_x], 0
    mov qword [cur_y], 0
    call update_cursor
    ; pulisce anche il terminale seriale (solo seriale, non VGA)
    push rsi
    mov rsi, ansi_cls
.ser:
    lodsb
    test al, al
    jz .ser_done
    call serial_putc
    jmp .ser
.ser_done:
    pop rsi
    pop rcx
    pop rdi
    ret

; ----------------------------------------------------------------------------
; puts: rsi = stringa terminata da 0
puts:
    push rbx
    mov rbx, rsi
.loop:
    movzx edi, byte [rbx]
    test edi, edi
    jz .end
    call putc
    inc rbx
    jmp .loop
.end:
    pop rbx
    ret

; ----------------------------------------------------------------------------
; put_dec: rdi = numero senza segno
put_dec:
    mov rax, rdi
    lea rsi, [numbuf + 31]
    mov byte [rsi], 0
    mov rcx, 10
.digit:
    xor edx, edx
    div rcx
    add dl, '0'
    dec rsi
    mov [rsi], dl
    test rax, rax
    jnz .digit
    jmp puts

; ----------------------------------------------------------------------------
; put_dec_w: rdi = numero, esi = larghezza minima (allineato a destra)
put_dec_w:
    mov r8d, esi
    mov rax, rdi
    lea rsi, [numbuf + 31]
    mov byte [rsi], 0
    mov rcx, 10
.digit:
    xor edx, edx
    div rcx
    add dl, '0'
    dec rsi
    mov [rsi], dl
    test rax, rax
    jnz .digit
    lea rax, [numbuf + 31]
    sub rax, rsi                ; cifre scritte
    sub r8, rax
    jle .print
.pad:
    dec rsi
    mov byte [rsi], ' '
    dec r8
    jnz .pad
.print:
    jmp puts

; ----------------------------------------------------------------------------
; put_hex: rdi = numero (stampa 0x + 16 cifre)
put_hex:
    mov rax, rdi
    lea rsi, [numbuf + 31]
    mov byte [rsi], 0
    mov rcx, 16
.nib:
    mov dl, al
    and dl, 0x0F
    add dl, '0'
    cmp dl, '9'
    jbe .ok
    add dl, 7
.ok:
    dec rsi
    mov [rsi], dl
    shr rax, 4
    loop .nib
    dec rsi
    mov byte [rsi], 'x'
    dec rsi
    mov byte [rsi], '0'
    jmp puts
