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
global vga_base, cur_x, cur_y, con_dirty
vga_base:   dq VGA              ; in modalita' grafica: una copia in RAM (gui.asm)
con_dirty:  db 0                ; lo schermo di testo e' cambiato
            align 8
cur_x:      dq 0
cur_y:      dq 0
color:      db 0x0A             ; verde chiaro su nero (è una rana!)
ansi_cls:   db 27, "[2J", 27, "[H", 0
; ordine ANSI (nero rosso verde giallo blu magenta ciano bianco) -> colori VGA
ansi_vga:   db 0, 4, 2, 6, 1, 5, 3, 7

section .bss
numbuf:     resb 32
ansi_par:   resq 4              ; parametri della sequenza CSI
ansi_n:     resq 1
ansi_state: resb 1              ; 0 normale, 1 dopo ESC, 2 dentro "ESC ["

section .text
extern gfx_on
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
    call serial_putc            ; la seriale riceve i byte cosi' come sono

    cmp byte [ansi_state], 0    ; dentro una sequenza ANSI?
    jne .ansi
    cmp al, 27
    je .esc
    cmp al, 10
    je .newline
    cmp al, 8
    je .backspace
    cmp al, 13
    je .cr
    cmp al, 7                   ; campanello: niente
    je .done

    mov rbx, [cur_y]
    imul rbx, VGA_COLS
    add rbx, [cur_x]
    mov ah, [color]
    mov rdx, [vga_base]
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
    jmp .done
.cr:
    mov qword [cur_x], 0
    jmp .done
.esc:
    mov byte [ansi_state], 1
    jmp .done
.ansi:
    call ansi_char
.done:
    call update_cursor
    pop rbx
    ret

; ----------------------------------------------------------------------------
; ansi_char: al = carattere di una sequenza di escape (solo per lo schermo VGA).
; Riconosce "ESC [ parametri lettera": cursore (A B C D H f), cancellazione
; (J K) e colori (m), che bastano a ls --color e all'editor di riga di BusyBox.
ansi_char:
    cmp byte [ansi_state], 1
    jne .csi
    mov byte [ansi_state], 0
    cmp al, '['
    jne .out                    ; altre sequenze ESC: ignorate
    mov byte [ansi_state], 2
    xor ecx, ecx
    mov [ansi_n], rcx
    mov [ansi_par], rcx
    mov [ansi_par + 8], rcx
    mov [ansi_par + 16], rcx
    mov [ansi_par + 24], rcx
    ret
.csi:
    cmp al, '0'
    jb .notdigit
    cmp al, '9'
    ja .notdigit
    mov rcx, [ansi_n]
    mov rdx, [ansi_par + rcx*8]
    imul rdx, rdx, 10
    sub al, '0'
    movzx eax, al
    add rdx, rax
    mov [ansi_par + rcx*8], rdx
    ret
.notdigit:
    cmp al, ';'
    jne .notsep
    cmp qword [ansi_n], 3
    jae .out_keep
    inc qword [ansi_n]
.out_keep:
    ret
.notsep:
    cmp al, '?'                 ; sequenze private: si ignorano i parametri
    je .out_keep
    mov byte [ansi_state], 0
    mov rcx, [ansi_par]         ; n = primo parametro, 1 se assente
    mov rdx, rcx
    test rdx, rdx
    jnz .n
    mov edx, 1
.n:
    cmp al, 'A'
    je .up
    cmp al, 'B'
    je .down
    cmp al, 'C'
    je .right
    cmp al, 'D'
    je .left
    cmp al, 'H'
    je .pos
    cmp al, 'f'
    je .pos
    cmp al, 'J'
    je .clear
    cmp al, 'K'
    je .eline
    cmp al, 'm'
    je .sgr
.out:
    ret
.up:
    sub [cur_y], rdx
    jns .out
    mov qword [cur_y], 0
    ret
.down:
    add [cur_y], rdx
    cmp qword [cur_y], VGA_ROWS - 1
    jbe .out
    mov qword [cur_y], VGA_ROWS - 1
    ret
.right:
    add [cur_x], rdx
    cmp qword [cur_x], VGA_COLS - 1
    jbe .out
    mov qword [cur_x], VGA_COLS - 1
    ret
.left:
    sub [cur_x], rdx
    jns .out
    mov qword [cur_x], 0
    ret
.pos:                           ; riga;colonna, contate da 1
    mov rax, rdx
    dec rax
    cmp rax, VGA_ROWS - 1
    jbe .py
    mov eax, VGA_ROWS - 1
.py:
    mov [cur_y], rax
    mov rax, [ansi_par + 8]
    test rax, rax
    jz .px
    dec rax
.px:
    cmp rax, VGA_COLS - 1
    jbe .pxs
    mov eax, VGA_COLS - 1
.pxs:
    mov [cur_x], rax
    ret
.clear:                         ; J: da qui alla fine (0) o tutto lo schermo (2)
    push rdi
    mov rdi, [cur_y]
    imul rdi, VGA_COLS
    add rdi, [cur_x]
    cmp rcx, 2
    jne .cl
    xor edi, edi
.cl:
    mov rcx, VGA_COLS * VGA_ROWS
    sub rcx, rdi
    jmp .fill
.eline:                         ; K: da qui alla fine della riga (0) o tutta (2)
    push rdi
    mov rdi, [cur_y]
    imul rdi, VGA_COLS
    mov rdx, VGA_COLS
    cmp rcx, 2
    je .el
    add rdi, [cur_x]
    sub rdx, [cur_x]
.el:
    mov rcx, rdx
.fill:
    shl rdi, 1
    mov rax, [vga_base]
    add rdi, rax
    mov ah, [color]
    and ah, 0x0F                ; sfondo nero
    mov al, ' '
    rep stosw
    pop rdi
    ret
.sgr:                           ; colori: 0 normale, 1 brillante, 30-37 testo
    xor ecx, ecx
.sgr_next:
    mov rax, [ansi_par + rcx*8]
    test rax, rax
    jnz .sgr1
    mov byte [color], 0x07
    jmp .sgr_cont
.sgr1:
    cmp rax, 1
    jne .sgr2
    or byte [color], 0x08
    jmp .sgr_cont
.sgr2:
    cmp rax, 39
    jne .sgr3
    and byte [color], 0xF8
    or byte [color], 0x07
    jmp .sgr_cont
.sgr3:
    sub rax, 30
    cmp rax, 7
    ja .sgr_cont
    movzx eax, byte [ansi_vga + rax]
    and byte [color], 0xF8
    or [color], al
.sgr_cont:
    inc ecx
    cmp rcx, [ansi_n]
    jbe .sgr_next
    ret

; ----------------------------------------------------------------------------
scroll:
    push rsi
    push rdi
    push rcx
    mov rdi, [vga_base]
    lea rsi, [rdi + VGA_COLS*2]
    mov rcx, VGA_COLS*(VGA_ROWS-1)*2/8
    rep movsq
    mov rdi, [vga_base]
    add rdi, VGA_COLS*(VGA_ROWS-1)*2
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
    mov byte [con_dirty], 1
    cmp byte [gfx_on], 0        ; in grafica il cursore lo disegna il compositore
    jne .ret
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
.ret:
    ret

; ----------------------------------------------------------------------------
cls:
    push rdi
    push rcx
    mov rdi, [vga_base]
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
