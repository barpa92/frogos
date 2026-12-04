; =============================================================================
;  Frog OS - gui.asm: schermo grafico, finestre, mouse
;  Il compositore sta nel kernel: niente processo "server", niente cambi di
;  contesto tra chi disegna e chi mostra.
;    - schermo: Bochs VBE (la VGA di QEMU), 1024x768 a 32 bit, framebuffer
;      lineare preso dal BAR 0 della scheda PCI
;    - composizione "a righe": si ricompongono solo i rettangoli cambiati, una
;      riga per volta in un buffer di 4 KiB (sta nella cache), poi la riga va
;      sullo schermo. Niente copia intera dello schermo in RAM.
;    - i pixel delle finestre si leggono direttamente dalla memoria condivisa
;      del programma (zero copie): vedi shm.asm e wl.asm
;    - la console di testo del kernel diventa una finestra: le sue celle si
;      disegnano al volo col font della VGA (letto all'avvio dal piano 2)
;    - mouse PS/2 (IRQ 12); la tastiera arriva da keyboard.asm (gui_key)
;  Tutto gira a interrupt disabilitati, come la rete.
; =============================================================================
bits 64
%include "vfs.inc"
%include "gui.inc"

extern kmalloc, kfree, irq_install, mmio_map, inode_put, ticks
extern vga_base, cur_x, cur_y, con_dirty, kbd_altgr
extern wl_ptr_enter, wl_ptr_leave, wl_ptr_motion, wl_ptr_button, wl_ptr_axis
extern wl_kbd_enter, wl_kbd_leave, wl_kbd_key, wl_kbd_mods, wl_close
extern wl_frame_tick, emit_str, emit_dec, wl_configure, wl_popup_done, wl_toggle_max, shm_kcopy
extern frogkey_fire, wl_tile_toggle, wl_retile, tile_on, wl_tile_new, wl_tile_promote

DMG_MAX     equ 16
CON_W       equ 640
CON_H       equ 400

COL_BORDER    equ 0x00101810
COL_TITLE_ON  equ 0x002E7D32        ; verde rana: la finestra che riceve i tasti
COL_TITLE_OFF equ 0x00505850
COL_CLOSE     equ 0x00B03A2E
COL_MINBTN    equ 0x00708070        ; il bottone che riduce a icona
COL_DOCK      equ 0x00182018        ; il dock delle finestre ridotte
COL_DOCK_EDGE equ 0x0060A060
COL_DOCK_ITEM equ 0x00303A30
COL_DOCK_HOV  equ 0x00507050
COL_DOCK_TEXT equ 0x00E8F0E8

DOCK_H      equ 56              ; il dock: in basso, al centro, sopra le finestre
DOCK_Y      equ SCR_H - DOCK_H
DOCK_PAD    equ 6
DOCK_IH     equ DOCK_H - 2 * DOCK_PAD   ; una voce: tessera con l'iniziale e titolo
DOCK_IW     equ 168
DOCK_TILE   equ 32
DOCK_AWAY   equ 40              ; piu' su di cosi' (sopra il dock) si nasconde

PART_TITLE   equ 1
PART_CONTENT equ 2
PART_CLOSE   equ 3
PART_RESIZE  equ 4
PART_MIN     equ 5

section .data
global gfx_on, kfocus, kmods, klock, mouse_x, mouse_y
gfx_on:     db 0
            align 8
kfocus:     dq 0                ; finestra che riceve la tastiera
pfocus:     dq 0                ; finestra (di un programma) sotto il puntatore
win_list:   dq 0                ; dal fondo alla cima
win_list_p: dq win_list         ; (per wl.asm: il tiling la scorre)
con_win:    dq 0
drag_win:   dq 0
fb_ptr:     dq 0
mouse_x:    dd SCR_W / 2
mouse_y:    dd SCR_H / 2
mouse_btn:  dd 0
grab:       dd 0                ; 1 = tasto premuto su un programma, 2 = trascinamento
drag_dx:    dd 0
drag_dy:    dd 0
dmg_n:      dd 0
win_seq:    dd 0
cur_custom: dd 0                ; 0 = freccia, 1 = cursore del programma, 2 = nascosto
cur_w:      dd 0
cur_h:      dd 0
cur_hx:     dd 0
cur_hy:     dd 0
hit_edges:  dd 0
res_edges:  dd 0
res_x0:     dd 0
res_y0:     dd 0
res_w0:     dd 0
res_h0:     dd 0
res_lw:     dd 0
res_lh:     dd 0
last_click_t:   dq 0
last_click_win: dq 0
kheld:      dd 0                ; modificatori premuti (un bit per tasto)
kmods:      dd 0                ; gli stessi nel formato di xkb
klock:      dd 0                ; Caps Lock
seen_cx:    dq 0
mpkt_t:     dq 0
seen_cy:    dq 0
mpkt_n:     db 0
mpkt_len:   db 3                ; 4 se il mouse ha la rotella (IntelliMouse)
ge0:        db 0
super_only: db 0                ; Super premuto e nessun altro tasto da allora
tile_redo:  db 0
sc_held:    db 0                ; tasto di una scorciatoia (Super+...) ancora premuto
dock_on:    db 0                ; il dock si vede
dock_n:     dd 0                ; voci (finestre ridotte)
dock_x0:    dd 0                ; colonne del dock
dock_x1:    dd 0
dock_iw:    dd DOCK_IW          ; larghezza di una voce
dock_hover: dd -1               ; la voce sotto il puntatore

section .rodata
%include "cursor.inc"
align 4
vgapal:     dd 0x000000, 0x0000AA, 0x00AA00, 0x00AAAA, 0xAA0000, 0xAA00AA, 0xAA5500, 0xAAAAAA
            dd 0x555555, 0x5555FF, 0x55FF55, 0x55FFFF, 0xFF5555, 0xFF55FF, 0xFFFF55, 0xFFFFFF
; tasti con prefisso E0: scancode -> codice evdev
e0map:      db 0x1C, 96, 0x1D, 97, 0x35, 98, 0x38, 100, 0x47, 102, 0x48, 103
            db 0x49, 104, 0x4B, 105, 0x4D, 106, 0x4F, 107, 0x50, 108, 0x51, 109
            db 0x52, 110, 0x53, 111, 0x5B, 125, 0x5C, 126, 0x5D, 127, 0
; modificatori: codice evdev, bit in kheld
modkeys:    db 42, 1, 54, 2, 29, 4, 97, 8, 56, 16, 100, 32, 125, 64, 126, 64, 0
s_console:  db "Console", 0
t_screen:   db "schermo ", 0
t_off:      db "schermo spento", 10, 0
t_ptr:      db "puntatore ", 0
t_win:      db "finestra ", 0
t_pfocus:   db "puntatore sulla finestra ", 0
t_tiled:    db "tiling ", 0
t_mini:     db "ridotta ", 0
t_dock:     db "dock ", 0
dock_pal:   dd 0x2E7D32, 0x1565C0, 0xC62828, 0x6A1B9A, 0xEF6C00, 0x00838F, 0x6D4C41, 0xAD1457
t_inreg:    db "input ", 0
t_focus:    db " *", 0

section .bss
linebuf:    resd SCR_W + 16
font:       resb 256 * 16
con_shadow: resb 4000           ; lo schermo di testo, quando la VGA e' in grafica
            resb 8
con_seen:   resb 4000           ; cio' che e' gia' stato disegnato
            resb 8
dmg:        resd DMG_MAX * 4
mpkt:       resb 4
cur_pix:    resd 64 * 64

section .text
global font
global gui_init, gfx_enable, gui_tick, gui_key, gui_emit
global win_create, win_destroy, win_damage, win_damage_rect, gui_start_move, win_place_children
global win_list_p, win_minimize

; ============================================================================
;  Avvio: font e mouse
; ============================================================================
%macro VGAREG 3                 ; porta, indice, valore
    mov dx, %1
    mov ax, (%3 << 8) | %2
    out dx, ax
%endmacro

gui_init:
    ; il font 8x16 della VGA sta nel piano 2: lo si legge una volta sola
    VGAREG 0x3C4, 0x02, 0x04
    VGAREG 0x3C4, 0x04, 0x07
    VGAREG 0x3CE, 0x04, 0x02
    VGAREG 0x3CE, 0x05, 0x00
    VGAREG 0x3CE, 0x06, 0x04
    mov rsi, HHDM + 0xA0000
    mov rdi, font
    mov edx, 256
.glyph:
    mov ecx, 16
    rep movsb
    add rsi, 16                 ; ogni carattere occupa 32 byte
    dec edx
    jnz .glyph
    VGAREG 0x3C4, 0x02, 0x03    ; di nuovo modo testo
    VGAREG 0x3C4, 0x04, 0x03
    VGAREG 0x3CE, 0x04, 0x00
    VGAREG 0x3CE, 0x05, 0x10
    VGAREG 0x3CE, 0x06, 0x0E
    ; mouse PS/2: seconda porta dell'8042, interrupt, flusso di pacchetti
    call wait_w
    mov al, 0xA8
    out 0x64, al
    call wait_w
    mov al, 0x20
    out 0x64, al
    call wait_r
    jz .nomouse
    in al, 0x60
    or al, 2
    and al, ~0x20
    push rax
    call wait_w
    mov al, 0x60
    out 0x64, al
    call wait_w
    pop rax
    out 0x60, al
    mov al, 0xF6
    call mouse_cmd
    mov al, 0xF3                ; frequenza 200, 100, 80: la sequenza che
    call mouse_cmd              ; accende la rotella (IntelliMouse)
    mov al, 200
    call mouse_cmd
    mov al, 0xF3
    call mouse_cmd
    mov al, 100
    call mouse_cmd
    mov al, 0xF3
    call mouse_cmd
    mov al, 80
    call mouse_cmd
    mov al, 0xF2                ; chi sei? 3 = con la rotella
    call mouse_cmd
    call wait_r
    jz .noid
    in al, 0x60
    cmp al, 3
    jne .noid
    mov byte [mpkt_len], 4
.noid:
    mov al, 0xF4
    call mouse_cmd
.drain:                         ; niente byte rimasti indietro dall'8042
    in al, 0x64
    test al, 1
    jz .clean
    in al, 0x60
    jmp .drain
.clean:
    mov edi, 12
    mov rsi, mouse_irq
    call irq_install
.nomouse:
    ret

wait_w:
    mov ecx, 100000
.l:
    in al, 0x64
    test al, 2
    jz .ok
    dec ecx
    jnz .l
.ok:
    ret

wait_r:                         ; ZF = 1: nessun dato
    mov ecx, 100000
.l:
    in al, 0x64
    test al, 1
    jnz .ok
    dec ecx
    jnz .l
.ok:
    ret

mouse_cmd:
    push rax
    call wait_w
    mov al, 0xD4
    out 0x64, al
    call wait_w
    pop rax
    out 0x60, al
    call wait_r
    jz .ret
    in al, 0x60                 ; conferma (0xFA)
.ret:
    ret

; ============================================================================
;  Accensione dello schermo grafico (alla prima connessione di un programma,
;  o col comando "gui" del kernel). eax = 1 se lo schermo c'e'.
; ============================================================================
%macro VBE 2
    mov dx, 0x1CE
    mov ax, %1
    out dx, ax
    mov dx, 0x1CF
    mov ax, %2
    out dx, ax
%endmacro

gfx_enable:
    mov eax, 1
    cmp byte [gfx_on], 0
    jne .ret
    push rbx
    pushfq
    cli
    mov dx, 0x1CE               ; c'e' la scheda Bochs/QEMU?
    xor eax, eax
    out dx, ax
    mov dx, 0x1CF
    in ax, dx
    and ax, 0xFFF0
    cmp ax, 0xB0C0
    jne .fail
    xor ebx, ebx                ; il suo framebuffer: BAR 0 della scheda video
.scan:
    mov eax, ebx
    shl eax, 11
    or eax, 0x80000008
    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    in eax, dx
    shr eax, 16
    cmp eax, 0x0300
    je .found
    inc ebx
    cmp ebx, 32
    jb .scan
    jmp .fail
.found:
    mov eax, ebx
    shl eax, 11
    or eax, 0x80000010
    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    in eax, dx
    and eax, 0xFFFFFFF0
    jz .fail
    mov edi, eax
    mov esi, SCR_W * SCR_H * 4
    call mmio_map
    test rax, rax
    jz .fail
    mov [fb_ptr], rax
    mov rsi, [vga_base]         ; la console continua su una copia in RAM
    mov rdi, con_shadow
    mov ecx, 500
    rep movsq
    mov qword [vga_base], con_shadow
    VBE 4, 0
    VBE 1, SCR_W
    VBE 2, SCR_H
    VBE 3, 32
    VBE 4, 0x41                 ; acceso, con framebuffer lineare
    mov byte [gfx_on], 1
    xor edi, edi                ; la finestra della console
    xor esi, esi
    mov edx, CON_W
    mov ecx, CON_H
    xor r8d, r8d
    xor r9d, r9d
    call win_create
    test rax, rax
    jz .nocon
    mov [con_win], rax
    or dword [rax + W_FLAGS], WF_CONSOLE
    mov dword [rax + W_X], 24
    mov dword [rax + W_Y], 40
    mov rax, 'Console'
    mov rcx, [con_win]
    mov [rcx + W_TITLE], rax
.nocon:
    xor edi, edi
    xor esi, esi
    mov edx, SCR_W
    mov ecx, SCR_H
    call damage_add
    popfq
    pop rbx
    mov eax, 1
.ret:
    ret
.fail:
    popfq
    pop rbx
    xor eax, eax
    ret

; ============================================================================
;  Danni: i rettangoli dello schermo da ricomporre
; ============================================================================
; damage_add: edi = x0, esi = y0, edx = x1, ecx = y1 (esclusi). Tiene i registri
; preservati dalle chiamate.
damage_add:
    test edi, edi
    jns .a
    xor edi, edi
.a:
    test esi, esi
    jns .b
    xor esi, esi
.b:
    cmp edx, SCR_W
    jle .c
    mov edx, SCR_W
.c:
    cmp ecx, SCR_H
    jle .d
    mov ecx, SCR_H
.d:
    cmp edi, edx
    jge .ret
    cmp esi, ecx
    jge .ret
    mov eax, [dmg_n]
    cmp eax, DMG_MAX
    jb .add
    mov r8d, 1                  ; troppi: tutti nel rettangolo che li contiene
.merge:
    mov r9d, r8d
    shl r9d, 4
    mov eax, [dmg + r9]
    cmp eax, [dmg]
    jge .m1
    mov [dmg], eax
.m1:
    mov eax, [dmg + r9 + 4]
    cmp eax, [dmg + 4]
    jge .m2
    mov [dmg + 4], eax
.m2:
    mov eax, [dmg + r9 + 8]
    cmp eax, [dmg + 8]
    jle .m3
    mov [dmg + 8], eax
.m3:
    mov eax, [dmg + r9 + 12]
    cmp eax, [dmg + 12]
    jle .m4
    mov [dmg + 12], eax
.m4:
    inc r8d
    cmp r8d, DMG_MAX
    jb .merge
    mov eax, 1
.add:
    mov r8d, eax
    shl r8d, 4
    mov [dmg + r8], edi
    mov [dmg + r8 + 4], esi
    mov [dmg + r8 + 8], edx
    mov [dmg + r8 + 12], ecx
    inc eax
    mov [dmg_n], eax
.ret:
    ret

; win_damage: rdi = finestra -> tutta, cornice compresa
win_damage:
    mov eax, [rdi + W_X]
    mov esi, [rdi + W_Y]
    mov edx, [rdi + W_W]
    mov ecx, [rdi + W_H]
    add edx, eax
    add ecx, esi
    test dword [rdi + W_FLAGS], WF_NOFRAME
    jnz .bare
    add edx, BORDER
    add ecx, BORDER
    sub eax, BORDER
    sub esi, TITLE_H + BORDER
.bare:
    mov edi, eax
    jmp damage_add

; win_damage_rect: rdi = finestra, esi = x, edx = y, ecx = larghezza,
; r8d = altezza (coordinate del contenuto)
win_damage_rect:
    test esi, esi
    jns .a
    add ecx, esi
    xor esi, esi
.a:
    test edx, edx
    jns .b
    add r8d, edx
    xor edx, edx
.b:
    mov eax, [rdi + W_W]
    sub eax, esi
    jle .ret
    cmp ecx, eax
    jle .c
    mov ecx, eax
.c:
    mov eax, [rdi + W_H]
    sub eax, edx
    jle .ret
    cmp r8d, eax
    jle .d
    mov r8d, eax
.d:
    test ecx, ecx
    jle .ret
    test r8d, r8d
    jle .ret
    add esi, [rdi + W_X]
    add edx, [rdi + W_Y]
    mov edi, esi
    mov esi, edx
    lea edx, [rdi + rcx]
    lea ecx, [rsi + r8]
    jmp damage_add
.ret:
    ret

; ============================================================================
;  Composizione
; ============================================================================
compose:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    xor ebp, ebp
.rect:
    cmp ebp, [dmg_n]
    jae .done
    mov eax, ebp
    shl eax, 4
    mov r13d, [dmg + rax]
    mov r12d, [dmg + rax + 4]
    mov r14d, [dmg + rax + 8]
    mov r15d, [dmg + rax + 12]
.row:
    cmp r12d, r15d
    jge .next
    call compose_row
    inc r12d
    jmp .row
.next:
    inc ebp
    jmp .rect
.done:
    mov dword [dmg_n], 0
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; compose_row: r12d = riga, r13d..r14d = colonne
compose_row:
    push rbx
    mov eax, r12d               ; sfondo: verde che schiarisce verso il basso
    shr eax, 3
    add eax, 40
    shl eax, 8
    mov ecx, r12d
    shr ecx, 4
    add ecx, 24
    or eax, ecx
    mov ecx, r12d
    shr ecx, 5
    add ecx, 12
    shl ecx, 16
    or eax, ecx
    lea rdi, [linebuf + r13*4]
    mov ecx, r14d
    sub ecx, r13d
    rep stosd
    mov rbx, [win_list]
.w:
    test rbx, rbx
    jz .cursor
    call draw_win_row
    mov rbx, [rbx + W_NEXT]
    jmp .w
.cursor:
    cmp byte [dock_on], 0
    je .cur0
    cmp r12d, DOCK_Y
    jl .cur0
    call dock_row
.cur0:
    cmp dword [cur_custom], 1
    je .custom
    ja .blit                    ; nascosto
    mov eax, r12d
    sub eax, [mouse_y]
    cmp eax, CUR_H
    jae .blit
    movzx edx, word [cur_mask + rax*2]
    movzx esi, word [cur_white + rax*2]
    mov edi, [mouse_x]
    mov ecx, CUR_W
.c:
    test dx, 0x8000
    jz .cn
    cmp edi, r13d
    jl .cn
    cmp edi, r14d
    jge .cn
    xor eax, eax
    test si, 0x8000
    jz .cs
    mov eax, 0x00FFFFFF
.cs:
    mov [linebuf + rdi*4], eax
.cn:
    shl dx, 1
    shl si, 1
    inc edi
    dec ecx
    jnz .c
    jmp .blit
.custom:                        ; il cursore scelto dal programma, con la trasparenza
    mov eax, r12d
    sub eax, [mouse_y]
    add eax, [cur_hy]
    cmp eax, [cur_h]
    jae .blit
    imul eax, [cur_w]
    lea rsi, [cur_pix + rax*4]
    mov edi, [mouse_x]
    sub edi, [cur_hx]
    mov ecx, [cur_w]
.cl:
    mov edx, [rsi]
    add rsi, 4
    cmp edi, r13d
    jl .cln
    cmp edi, r14d
    jge .cln
    mov eax, edx
    shr eax, 24
    jz .cln
    movsxd r10, edi
    cmp eax, 255
    je .clo
    mov r9d, 255
    sub r9d, eax
    mov r8d, [linebuf + r10*4]
    mov eax, r8d
    and eax, 0x00FF00FF
    imul eax, r9d
    shr eax, 8
    and eax, 0x00FF00FF
    and r8d, 0x0000FF00
    imul r8d, r9d
    shr r8d, 8
    and r8d, 0x0000FF00
    or eax, r8d
    add edx, eax                ; il programma manda colori gia' moltiplicati
.clo:
    and edx, 0x00FFFFFF
    mov [linebuf + r10*4], edx
.cln:
    inc edi
    dec ecx
    jnz .cl
.blit:
    mov eax, r12d
    imul eax, eax, SCR_W * 4
    mov rdi, [fb_ptr]
    add rdi, rax
    lea rdi, [rdi + r13*4]
    lea rsi, [linebuf + r13*4]
    mov ecx, r14d
    sub ecx, r13d
    rep movsd
    pop rbx
    ret

; fill_span: edi..esi = colonne, eax = colore (ritagliato su r13d..r14d)
fill_span:
    cmp edi, r13d
    jge .a
    mov edi, r13d
.a:
    cmp esi, r14d
    jle .b
    mov esi, r14d
.b:
    mov ecx, esi
    sub ecx, edi
    jle .ret
    mov edi, edi
    lea rdi, [linebuf + rdi*4]
    rep stosd
.ret:
    ret

; glyph_row: al = carattere, edi = colonna, ecx = riga del carattere, edx = colore
glyph_row:
    movzx eax, al
    shl eax, 4
    add eax, ecx
    movzx eax, byte [font + rax]
    mov ecx, 8
.l:
    test al, 0x80
    jz .n
    cmp edi, r13d
    jl .n
    cmp edi, r14d
    jge .n
    mov esi, edi
    mov [linebuf + rsi*4], edx
.n:
    shl al, 1
    inc edi
    dec ecx
    jnz .l
    ret

; draw_win_row: rbx = finestra; la sua parte della riga r12d
draw_win_row:
    mov rax, rbx                ; ridotta a icona (lei o la madre): non si vede
    call win_hidden
    jnz .ret
    mov r8d, [rbx + W_X]
    mov r9d, [rbx + W_Y]
    mov r10d, [rbx + W_W]
    add r10d, r8d
    mov r11d, [rbx + W_H]
    add r11d, r9d
    test dword [rbx + W_FLAGS], WF_NOFRAME
    jz .framed
    cmp r12d, r9d               ; senza cornice: solo il contenuto
    jl .ret
    cmp r12d, r11d
    jge .ret
    cmp r10d, r13d
    jle .ret
    cmp r8d, r14d
    jge .ret
    jmp .content
.framed:
    lea eax, [r9 - TITLE_H - BORDER]
    cmp r12d, eax
    jl .ret
    lea eax, [r11 + BORDER]
    cmp r12d, eax
    jge .ret
    lea eax, [r10 + BORDER]
    cmp eax, r13d
    jle .ret
    lea eax, [r8 - BORDER]
    cmp eax, r14d
    jge .ret
    lea eax, [r9 - TITLE_H]
    cmp r12d, eax
    jl .edge
    cmp r12d, r11d
    jge .edge
    lea edi, [r8 - BORDER]      ; i due lati
    mov esi, r8d
    mov eax, COL_BORDER
    call fill_span
    mov edi, r10d
    lea esi, [r10 + BORDER]
    mov eax, COL_BORDER
    call fill_span
    cmp r12d, r9d
    jl .title
.content:
    mov edi, r8d                ; il contenuto
    cmp edi, r13d
    jge .x0
    mov edi, r13d
.x0:
    mov esi, r10d
    cmp esi, r14d
    jle .x1
    mov esi, r14d
.x1:
    cmp edi, esi
    jge .ret
    test dword [rbx + W_FLAGS], WF_CONSOLE
    jnz con_row
    jmp buf_row
.edge:
    lea edi, [r8 - BORDER]
    lea esi, [r10 + BORDER]
    mov eax, COL_BORDER
    jmp fill_span
.title:
    mov eax, COL_TITLE_OFF
    cmp rbx, [kfocus]
    jne .tc
    mov eax, COL_TITLE_ON
.tc:
    mov edi, r8d
    mov esi, r10d
    call fill_span
    mov eax, r12d
    sub eax, r9d
    add eax, TITLE_H - 3        ; riga del carattere (0..15)
    cmp eax, 16
    jae .ret
    push rbp
    push r15
    mov ebp, eax
    test dword [rbx + W_FLAGS], WF_CONSOLE
    jnz .text
    lea edi, [r10 - 20]         ; il bottone di chiusura
    lea esi, [r10 - 4]
    mov eax, COL_CLOSE
    call fill_span
    mov al, 'x'
    lea edi, [r10 - 16]
    mov ecx, ebp
    mov edx, 0x00FFFFFF
    call glyph_row
    lea edi, [r10 - 40]         ; e quello che riduce a icona (nel dock)
    lea esi, [r10 - 24]
    mov eax, COL_MINBTN
    call fill_span
    mov al, '_'
    lea edi, [r10 - 36]
    mov ecx, ebp
    mov edx, 0x00FFFFFF
    call glyph_row
    sub r10d, 20
.text:
    lea r15, [rbx + W_TITLE]
    lea r9d, [r8 + 8]
    sub r10d, 32
.ch:
    mov al, [r15]
    test al, al
    jz .tdone
    lea ecx, [r9 + 8]
    cmp ecx, r10d
    jg .tdone
    mov edi, r9d
    mov ecx, ebp
    mov edx, 0x00FFFFFF
    call glyph_row
    inc r15
    add r9d, 8
    jmp .ch
.tdone:
    pop r15
    pop rbp
.ret:
    ret

; con_row: la console di testo. edi..esi = colonne visibili, r8d/r9d = angolo
con_row:
    push rbp
    push r15
    push rbx
    mov eax, r12d
    sub eax, r9d
    mov ebp, eax
    and ebp, 15                 ; riga dentro il carattere
    shr eax, 4                  ; riga di testo
    cmp eax, 25
    jae .out
    mov r10d, eax
    imul eax, eax, 160
    lea r15, [con_shadow + rax]
    mov r11d, edi
    sub r11d, r8d
    shr r11d, 3                 ; prima colonna di testo
    mov r9d, esi
.col:
    cmp r11d, 80
    jae .out
    lea edi, [r8 + r11*8]
    cmp edi, r9d
    jge .out
    movzx eax, word [r15 + r11*2]
    mov ecx, eax
    shr ecx, 8
    mov edx, ecx
    and edx, 15
    mov edx, [vgapal + rdx*4]   ; colore del carattere
    shr ecx, 4
    and ecx, 7
    mov ebx, [vgapal + rcx*4]   ; colore dello sfondo
    movzx eax, al
    shl eax, 4
    add eax, ebp
    movzx eax, byte [font + rax]
    cmp r10, [cur_y]            ; il cursore: un trattino sotto la cella
    jne .nc
    cmp r11, [cur_x]
    jne .nc
    cmp ebp, 13
    jb .nc
    mov al, 0xFF
    mov edx, 0x00C0C0C0
.nc:
    mov ecx, 8
.px:
    mov esi, ebx
    test al, 0x80
    jz .bg
    mov esi, edx
.bg:
    cmp edi, r13d
    jl .n
    cmp edi, r14d
    jge .n
    mov [linebuf + rdi*4], esi
.n:
    shl al, 1
    inc edi
    dec ecx
    jnz .px
    inc r11d
    jmp .col
.out:
    pop rbx
    pop r15
    pop rbp
    ret

; buf_row: la finestra di un programma. I pixel arrivano dritti dalle pagine
; della sua memoria condivisa.
buf_row:
    push rbp
    push r15
    mov r15, [rbx + W_INODE]
    mov ecx, esi
    sub ecx, edi
    shl ecx, 2
    mov ebp, ecx                ; byte da copiare
    mov eax, r12d
    sub eax, r9d
    mov edx, [rbx + W_STRIDE]
    imul rax, rdx
    add rax, [rbx + W_OFF]
    mov ecx, edi
    sub ecx, r8d
    lea r10, [rax + rcx*4]      ; posizione nel file
    mov edi, edi
    lea rdi, [linebuf + rdi*4]
    test r15, r15
    jz .zero
.l:
    test ebp, ebp
    jz .out
    cmp r10, [r15 + I_SIZE]
    jae .zero
    mov rax, r10
    shr rax, 12
    mov rsi, [r15 + I_DATA]
    mov rsi, [rsi + rax*8]
    mov eax, r10d
    and eax, 4095
    mov ecx, 4096
    sub ecx, eax
    cmp ecx, ebp
    jbe .n
    mov ecx, ebp
.n:
    sub ebp, ecx
    add r10, rcx
    test rsi, rsi
    jz .hole
    add rsi, rax
    mov rax, HHDM
    add rsi, rax
    rep movsb
    jmp .l
.hole:
    xor eax, eax
    rep stosb
    jmp .l
.zero:
    mov ecx, ebp
    xor eax, eax
    rep stosb
.out:
    pop r15
    pop rbp
    ret

; ============================================================================
;  Il battito: 100 volte al secondo, dal timer
; ============================================================================
gui_tick:
    cmp byte [gfx_on], 0
    je .ret
    cmp byte [con_dirty], 0
    je .nocon
    mov byte [con_dirty], 0
    call con_scan
.nocon:
    cmp dword [dmg_n], 0
    je .nodmg
    call compose
.nodmg:
    test byte [ticks], 1        ; i programmi ridisegnano 50 volte al secondo
    jnz .ret
    jmp wl_frame_tick
.ret:
    ret

; con_scan: quali righe di testo sono cambiate dall'ultima volta?
con_scan:
    push rbx
    push r12
    mov rbx, [con_win]
    test rbx, rbx
    jz .out
    xor r12d, r12d
.row:
    cmp r12d, 25
    jae .cur
    imul eax, r12d, 160
    lea rsi, [con_shadow + rax]
    lea rdi, [con_seen + rax]
    mov ecx, 20
    repe cmpsq
    je .next
    imul eax, r12d, 160
    lea rsi, [con_shadow + rax]
    lea rdi, [con_seen + rax]
    mov ecx, 20
    rep movsq
    mov eax, r12d
    call .dmg
.next:
    inc r12d
    jmp .row
.cur:
    mov rax, [cur_x]
    mov rdx, [cur_y]
    cmp rax, [seen_cx]
    jne .moved
    cmp rdx, [seen_cy]
    je .out
.moved:
    mov [seen_cx], rax
    xchg rdx, [seen_cy]
    mov eax, edx
    call .dmg
    mov eax, [seen_cy]
    call .dmg
.out:
    pop r12
    pop rbx
    ret
.dmg:                           ; eax = riga di testo
    cmp eax, 25
    jae .dret
    shl eax, 4
    mov edi, [rbx + W_X]
    mov esi, [rbx + W_Y]
    add esi, eax
    lea edx, [rdi + CON_W]
    lea ecx, [rsi + 16]
    jmp damage_add
.dret:
    ret

; ============================================================================
;  Finestre
; ============================================================================
; win_create: rdi = programma, rsi = superficie, edx = larghezza, ecx = altezza
; -> rax = finestra in cima, visibile e con la tastiera (0 = niente memoria)
win_create:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    sub rsp, 8
    mov r12, rdi
    mov r13, rsi
    mov r14d, edx
    mov r15d, ecx
    mov ebp, r8d
    mov [rsp], r9
    mov edi, W_SIZEOF
    call kmalloc
    test rax, rax
    jz .out
    mov rbx, rax
    mov rdi, rax
    xor eax, eax
    mov ecx, W_SIZEOF / 8
    rep stosq
    mov [rbx + W_CLIENT], r12
    mov [rbx + W_SURF], r13
    mov [rbx + W_W], r14d
    mov [rbx + W_H], r15d
    mov [rbx + W_FLAGS], ebp
    mov eax, [win_seq]
    inc eax
    mov [win_seq], eax
    mov [rbx + W_ID], eax
    mov rdx, [rsp]
    test rdx, rdx
    jz .top
    mov [rbx + W_PARENT], rdx   ; figlia: dove dice la superficie, rispetto alla madre
    mov eax, [r13 + SU_PX]
    mov [rbx + W_RX], eax
    mov eax, [r13 + SU_PY]
    mov [rbx + W_RY], eax
    mov rdi, rbx
    call child_xy
    mov rdi, rbx
    call win_append
    jmp .shown
.top:
    and eax, 7                  ; a cascata
    imul ecx, eax, 36
    add ecx, 150
    lea edx, [rcx + r14 + BORDER]
    cmp edx, SCR_W
    jle .xok
    mov ecx, SCR_W - BORDER
    sub ecx, r14d
    cmp ecx, BORDER
    jge .xok
    mov ecx, BORDER
.xok:
    mov [rbx + W_X], ecx
    imul ecx, eax, 30
    add ecx, 120
    lea edx, [rcx + r15 + BORDER]
    cmp edx, SCR_H
    jle .yok
    mov ecx, SCR_H - BORDER
    sub ecx, r15d
    cmp ecx, TITLE_H + BORDER
    jge .yok
    mov ecx, TITLE_H + BORDER
.yok:
    mov [rbx + W_Y], ecx
    mov rdi, rbx
    call win_append
    mov rdi, rbx
    call set_focus
.shown:
    mov rdi, rbx
    call win_damage
    mov rax, rbx
.out:
    add rsp, 8
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

win_append:
    mov qword [rdi + W_NEXT], 0
    mov rax, win_list           ; W_NEXT sta all'offset 0
.l:
    mov rcx, [rax]
    test rcx, rcx
    jz .put
    mov rax, rcx
    jmp .l
.put:
    mov [rax], rdi
    ret

win_unlink:
    mov rax, win_list
.l:
    mov rcx, [rax]
    test rcx, rcx
    jz .ret
    cmp rcx, rdi
    je .cut
    mov rax, rcx
    jmp .l
.cut:
    mov rcx, [rdi + W_NEXT]
    mov [rax], rcx
.ret:
    ret

win_raise:
    push rbx
    mov rbx, rdi
    cmp qword [rbx + W_NEXT], 0
    je .kids
    call win_unlink
    mov rdi, rbx
    call win_append
    mov rdi, rbx
    call win_damage
.kids:                          ; le figlie restano sopra la madre
    mov rdi, [win_list]
.k:
    cmp rdi, rbx
    je .out
    test rdi, rdi
    jz .out
    cmp [rdi + W_PARENT], rbx
    je .raise
    mov rdi, [rdi + W_NEXT]
    jmp .k
.raise:
    call win_raise
    jmp .kids
.out:
    pop rbx
    ret

; win_root: rdi = finestra -> rax = la finestra principale a cui appartiene
win_root:
    mov rax, rdi
.l:
    mov rdx, [rax + W_PARENT]
    test rdx, rdx
    jz .ret
    mov rax, rdx
    jmp .l
.ret:
    ret

; win_place_children: rdi = finestra che si e' mossa -> le figlie la seguono
win_place_children:
    push rbx
    push r12
    mov r12, rdi
    mov rbx, [win_list]
.l:
    test rbx, rbx
    jz .out
    cmp [rbx + W_PARENT], r12
    jne .n
    mov rdi, rbx
    call win_damage
    mov rdi, rbx
    call child_xy
    mov rdi, rbx
    call win_damage
    mov rdi, rbx
    call win_place_children
.n:
    mov rbx, [rbx + W_NEXT]
    jmp .l
.out:
    pop r12
    pop rbx
    ret

; child_xy: rdi = finestra figlia -> W_X/W_Y dalla madre e da W_RX/W_RY. Un
; popup e' rispetto alla geometria della madre (W_X, W_Y); una sottosuperficie
; rispetto all'origine della sua superficie, che sta W_GX/W_GY prima (le ombre
; che Firefox disegna attorno a una finestra non massimizzata)
child_xy:
    mov rdx, [rdi + W_PARENT]
    mov eax, [rdx + W_X]
    add eax, [rdi + W_RX]
    mov ecx, [rdx + W_Y]
    add ecx, [rdi + W_RY]
    mov r8, [rdi + W_SURF]
    test r8, r8
    jz .set
    cmp dword [r8 + SU_ROLE], SR_SUB
    jne .set
    sub eax, [rdx + W_GX]
    sub ecx, [rdx + W_GY]
.set:
    mov [rdi + W_X], eax
    mov [rdi + W_Y], ecx
    ret

; win_destroy: rdi = finestra -> sparisce dallo schermo e dalla memoria
win_destroy:
    push rbx
    mov rbx, rdi
    test dword [rbx + W_FLAGS], WF_TILED ; nel tiling: le altre si ridispongono
    jz .kids
    mov byte [tile_redo], 1
.kids:                          ; prima le figlie (popup, sottosuperfici)
    mov rdi, [win_list]
.k:
    test rdi, rdi
    jz .self
    cmp [rdi + W_PARENT], rbx
    je .kill
    mov rdi, [rdi + W_NEXT]
    jmp .k
.kill:
    mov rax, [rdi + W_SURF]
    test rax, rax
    jz .k1
    mov qword [rax + SU_WIN], 0
.k1:
    call win_destroy
    jmp .kids
.self:
    mov rdi, rbx
    call win_damage
    mov rdi, rbx
    call win_unlink
    cmp [drag_win], rbx
    jne .nd
    mov qword [drag_win], 0
    mov dword [grab], 0
.nd:
    cmp [last_click_win], rbx
    jne .nl
    mov qword [last_click_win], 0
.nl:
    cmp [pfocus], rbx
    jne .np
    mov qword [pfocus], 0
    mov dword [grab], 0
.np:
    cmp [kfocus], rbx
    jne .nk
    mov qword [kfocus], 0
    call focus_top              ; la tastiera passa alla finestra principale in cima
.nk:
    mov rdi, [rbx + W_INODE]
    test rdi, rdi
    jz .ni
    dec qword [rdi + I_REFS]
    call inode_put
.ni:
    mov rdi, rbx
    call kfree
    xor esi, esi
    call ptr_refocus
    cmp byte [tile_redo], 0
    je .nt
    mov byte [tile_redo], 0
    call wl_retile
.nt:
    call dock_refresh           ; se era nel dock, una voce in meno
    pop rbx
    ret

; focus_top: la tastiera alla finestra principale in cima (non ridotta)
focus_top:
    mov rax, [win_list]
    xor edi, edi
.l: test rax, rax
    jz .set
    test dword [rax + W_FLAGS], WF_CHILD | WF_MIN
    jnz .n
    mov rdi, rax
.n: mov rax, [rax + W_NEXT]
    jmp .l
.set:
    jmp set_focus

; win_hidden: rax = finestra -> zf = 0 se lei o una madre e' ridotta a icona
win_hidden:
    test dword [rax + W_FLAGS], WF_MIN
    jnz .r
    mov rax, [rax + W_PARENT]
    test rax, rax
    jnz win_hidden
.r: ret

; win_damage_tree: rdi = finestra principale -> lei e le sue figlie da ridisegnare
win_damage_tree:
    push rbx
    push r12
    mov r12, rdi
    mov rbx, [win_list]
.l: test rbx, rbx
    jz .out
    mov rdi, rbx
    call win_root
    cmp rax, r12
    jne .n
    mov rdi, rbx
    call win_damage
.n: mov rbx, [rbx + W_NEXT]
    jmp .l
.out:
    pop r12
    pop rbx
    ret

; win_minimize: rdi = finestra di un programma -> ridotta a icona: sparisce
; dallo schermo (con popup e sottosuperfici), esce dal tiling e va nel dock
win_minimize:
    push rbx
    call win_root
    mov rbx, rax
    cmp qword [rbx + W_CLIENT], 0       ; la console no
    je .out
    test dword [rbx + W_FLAGS], WF_MIN
    jnz .out
    mov rdi, [win_list]         ; i suoi menu aperti si chiudono
.pop:
    test rdi, rdi
    jz .popd
    test dword [rdi + W_FLAGS], WF_GRAB
    jz .popn
    push rdi
    call win_root
    pop rdi
    cmp rax, rbx
    jne .popn
    and dword [rdi + W_FLAGS], ~WF_GRAB
    push rdi
    call wl_popup_done
    pop rdi
.popn:
    mov rdi, [rdi + W_NEXT]
    jmp .pop
.popd:
    mov rdi, rbx
    call win_damage_tree
    or dword [rbx + W_FLAGS], WF_MIN
    cmp dword [grab], 2         ; la si stava trascinando o ridimensionando
    jb .ng
    mov rdi, [drag_win]
    call win_root
    cmp rax, rbx
    jne .ng
    mov qword [drag_win], 0
    mov dword [grab], 0
.ng:
    cmp dword [grab], 1         ; un tasto premuto su di lei: non lo si rilascera'
    jne .nk
    mov rdi, [pfocus]
    test rdi, rdi
    jz .nk
    call win_root
    cmp rax, rbx
    jne .nk
    mov dword [grab], 0
.nk:
    cmp [kfocus], rbx
    jne .nf
    call focus_top
.nf:
    test dword [rbx + W_FLAGS], WF_TILED ; le altre si prendono il suo posto
    jz .nt
    call wl_retile
.nt:
    call dock_refresh
    xor esi, esi
    call ptr_refocus
.out:
    pop rbx
    ret

; win_unminimize: rdi = finestra ridotta -> di nuovo sullo schermo, in cima e
; con la tastiera; col tiling acceso rientra nella disposizione (in fondo)
win_unminimize:
    push rbx
    mov rbx, rdi
    test dword [rbx + W_FLAGS], WF_MIN
    jz .out
    and dword [rbx + W_FLAGS], ~WF_MIN
    mov rdi, rbx
    call win_raise
    mov rdi, rbx
    call set_focus
    mov rdi, rbx
    call win_damage_tree
    mov rdi, rbx
    call wl_tile_new
    call dock_refresh
    xor esi, esi
    call ptr_refocus
.out:
    pop rbx
    ret

; ============================================================================
;  Dock delle finestre ridotte a icona: compare quando il puntatore tocca il
;  bordo basso dello schermo (se ce n'e' almeno una), si nasconde quando il
;  puntatore si allontana. Una voce per finestra (nell'ordine della pila):
;  tessera colorata con l'iniziale e titolo. Clic: torna com'era.
; ============================================================================
; dock_layout: conta le ridotte e calcola le colonne del dock
dock_layout:
    xor ecx, ecx
    mov rax, [win_list]
.c: test rax, rax
    jz .n
    test dword [rax + W_FLAGS], WF_MIN
    jz .cn
    inc ecx
.cn:
    mov rax, [rax + W_NEXT]
    jmp .c
.n: mov [dock_n], ecx
    test ecx, ecx
    jz .r
    mov eax, DOCK_IW + DOCK_PAD ; tutte, se ci stanno; se no si stringono
    imul eax, ecx
    add eax, DOCK_PAD
    mov edx, DOCK_IW
    cmp eax, SCR_W - 16
    jle .fit
    mov eax, SCR_W - 16 - DOCK_PAD
    xor edx, edx
    div ecx
    lea edx, [rax - DOCK_PAD]
.fit:
    mov [dock_iw], edx
    lea eax, [rdx + DOCK_PAD]
    imul eax, ecx
    add eax, DOCK_PAD           ; larghezza del dock
    mov edx, SCR_W
    sub edx, eax
    shr edx, 1
    mov [dock_x0], edx
    add edx, eax
    mov [dock_x1], edx
.r: ret

dock_damage:
    xor edi, edi
    mov esi, DOCK_Y
    mov edx, SCR_W
    mov ecx, SCR_H
    jmp damage_add

; dock_refresh: le finestre ridotte sono cambiate: il dock si ridisegna (e se
; non ne resta nessuna sparisce)
dock_refresh:
    cmp byte [dock_on], 0
    je .r
    call dock_damage
    call dock_layout
    mov dword [dock_hover], -1
    cmp dword [dock_n], 0
    jne .r
    mov byte [dock_on], 0
.r: ret

; dock_motion: il puntatore si e' mosso (nessun tasto premuto)
dock_motion:
    cmp byte [dock_on], 0
    jne .on
    cmp dword [mouse_y], SCR_H - 2      ; tocca il bordo basso
    jl .r
    call dock_layout
    cmp dword [dock_n], 0
    je .r
    mov byte [dock_on], 1
    mov dword [dock_hover], -1
    call dock_damage
    jmp .hov
.on:
    cmp dword [mouse_y], DOCK_Y - DOCK_AWAY
    jge .hov
    mov byte [dock_on], 0       ; lontano: via
    jmp dock_damage
.hov:
    call dock_item_at
    cmp eax, [dock_hover]
    je .r
    mov [dock_hover], eax
    jmp dock_damage
.r: ret

; dock_item_at: -> eax = voce sotto il puntatore (-1 = nessuna)
dock_item_at:
    mov eax, -1
    cmp byte [dock_on], 0
    je .r
    mov ecx, [mouse_y]
    cmp ecx, DOCK_Y + DOCK_PAD
    jl .r
    cmp ecx, SCR_H - DOCK_PAD
    jge .r
    mov eax, [mouse_x]
    sub eax, [dock_x0]
    sub eax, DOCK_PAD
    js .none
    mov ecx, [dock_iw]
    add ecx, DOCK_PAD
    xor edx, edx
    div ecx
    cmp edx, [dock_iw]
    jae .none
    cmp eax, [dock_n]
    jb .r
.none:
    mov eax, -1
.r: ret

; dock_click: edi = tasto (0 = sinistro) -> eax = 1 se il clic e' sul dock
dock_click:
    xor eax, eax
    cmp byte [dock_on], 0
    je .r
    mov ecx, [mouse_y]
    cmp ecx, DOCK_Y
    jl .r
    mov ecx, [mouse_x]
    cmp ecx, [dock_x0]
    jl .r
    cmp ecx, [dock_x1]
    jge .r
    test edi, edi
    jnz .yes
    call dock_item_at
    test eax, eax
    js .yes
    mov rdi, [win_list]         ; la voce eax: la eax-esima ridotta
.f: test rdi, rdi
    jz .yes
    test dword [rdi + W_FLAGS], WF_MIN
    jz .fn
    dec eax
    js .hit
.fn:
    mov rdi, [rdi + W_NEXT]
    jmp .f
.hit:
    call win_unminimize
.yes:
    mov eax, 1
.r: ret

; dock_row: la riga r12d del dock (colonne r13d..r14d)
dock_row:
    push rbx
    push rbp
    push r15
    mov ebp, r12d
    sub ebp, DOCK_Y             ; riga dentro il dock
    mov edi, [dock_x0]
    mov esi, [dock_x1]
    mov eax, COL_DOCK
    cmp ebp, 2                  ; il bordo in alto
    jae .bg
    mov eax, COL_DOCK_EDGE
.bg:
    call fill_span
    sub ebp, DOCK_PAD
    cmp ebp, DOCK_IH
    jae .out                    ; (anche sopra: senza segno)
    xor r15d, r15d
    mov rbx, [win_list]
.it:
    test rbx, rbx
    jz .out
    test dword [rbx + W_FLAGS], WF_MIN
    jz .nx
    cmp r15d, [dock_n]
    jae .out
    call dock_item_row
    inc r15d
.nx:
    mov rbx, [rbx + W_NEXT]
    jmp .it
.out:
    pop r15
    pop rbp
    pop rbx
    ret

; dock_item_row: rbx = finestra, r15d = voce, ebp = riga dentro la voce
dock_item_row:
    mov eax, [dock_iw]
    add eax, DOCK_PAD
    imul eax, r15d
    add eax, [dock_x0]
    add eax, DOCK_PAD
    mov r8d, eax                ; colonne della voce: r8d..r9d
    add eax, [dock_iw]
    mov r9d, eax
    mov edi, r8d
    mov esi, r9d
    mov eax, COL_DOCK_ITEM
    cmp r15d, [dock_hover]
    jne .bg
    mov eax, COL_DOCK_HOV
.bg:
    call fill_span
    mov eax, ebp                ; la tessera, con l'iniziale grande il doppio
    sub eax, (DOCK_IH - DOCK_TILE) / 2
    cmp eax, DOCK_TILE
    jae .text
    mov r10d, eax
    lea edi, [r8 + DOCK_PAD]
    lea esi, [r8 + DOCK_PAD + DOCK_TILE]
    cmp esi, r9d
    jle .t1
    mov esi, r9d
.t1:
    xor eax, eax                ; il colore: dalla somma delle lettere del titolo
    lea rcx, [rbx + W_TITLE]
.sum:
    movzx edx, byte [rcx]
    test edx, edx
    jz .col
    add eax, edx
    inc rcx
    jmp .sum
.col:
    and eax, 7
    mov eax, [dock_pal + rax*4]
    call fill_span
    movzx eax, byte [rbx + W_TITLE]
    cmp al, 'a'
    jb .up
    cmp al, 'z'
    ja .up
    sub al, 32
.up:
    test al, al
    jnz .g
    mov al, '?'
.g:
    mov ecx, r10d
    shr ecx, 1
    lea edi, [r8 + DOCK_PAD + (DOCK_TILE - 16) / 2]
    mov edx, 0x00FFFFFF
    call glyph_row2
.text:
    mov eax, ebp                ; il titolo, finche' ci sta
    sub eax, (DOCK_IH - 16) / 2
    cmp eax, 16
    jae .ret
    mov r10d, eax
    lea r11, [rbx + W_TITLE]
    add r8d, 2 * DOCK_PAD + DOCK_TILE
.ch:
    mov al, [r11]
    test al, al
    jz .ret
    lea ecx, [r8 + 8 + 4]
    cmp ecx, r9d
    jg .ret
    mov edi, r8d
    mov ecx, r10d
    mov edx, COL_DOCK_TEXT
    call glyph_row
    inc r11
    add r8d, 8
    jmp .ch
.ret:
    ret

; glyph_row2: come glyph_row, ma largo il doppio (la riga ecx la sceglie chi chiama)
glyph_row2:
    movzx eax, al
    shl eax, 4
    add eax, ecx
    movzx eax, byte [font + rax]
    mov ecx, 16
.l:
    test al, 0x80
    jz .n
    cmp edi, r13d
    jl .n
    cmp edi, r14d
    jge .n
    mov esi, edi
    mov [linebuf + rsi*4], edx
.n:
    test ecx, 1                 ; ogni punto del font due volte
    jz .k
    shl al, 1
.k:
    inc edi
    dec ecx
    jnz .l
    ret

; set_focus: rdi = finestra che riceve la tastiera (0 = nessuna)
set_focus:
    cmp rdi, [kfocus]
    je .ret
    push rbx
    mov rbx, rdi
    mov rdi, [kfocus]
    test rdi, rdi
    jz .n
    push rdi
    call win_damage
    pop rdi
    cmp qword [rdi + W_CLIENT], 0
    je .n
    call wl_kbd_leave
.n:
    mov [kfocus], rbx
    test rbx, rbx
    jz .out
    mov rdi, rbx
    call win_damage
    cmp qword [rbx + W_CLIENT], 0
    je .out
    mov rdi, rbx
    call wl_kbd_enter
.out:
    pop rbx
.ret:
    ret

; win_at: finestra sotto il puntatore -> rax (0 = sfondo), edx = PART_*
win_at:
    xor eax, eax
    xor edx, edx
    mov rcx, [win_list]
    mov r8d, [mouse_x]
    mov r9d, [mouse_y]
    cmp byte [dock_on], 0       ; sul dock: nessuna finestra
    je .l
    cmp r9d, DOCK_Y
    jl .l
    cmp r8d, [dock_x0]
    jl .l
    cmp r8d, [dock_x1]
    jl .ret
.l:
    test rcx, rcx
    jz .ret
    push rax                    ; ridotta a icona: come se non ci fosse
    mov rax, rcx
    call win_hidden
    pop rax
    jnz .n
    mov r10d, [rcx + W_X]
    mov r11d, [rcx + W_Y]
    mov edi, [rcx + W_W]
    add edi, r10d               ; X + W
    mov esi, [rcx + W_H]
    add esi, r11d               ; Y + H
    test dword [rcx + W_FLAGS], WF_NOFRAME
    jnz .bare
    sub r10d, BORDER
    cmp r8d, r10d
    jl .n
    add r10d, BORDER
    sub r11d, TITLE_H + BORDER
    cmp r9d, r11d
    jl .n
    add r11d, TITLE_H + BORDER
    add edi, BORDER
    cmp r8d, edi
    jge .n
    sub edi, BORDER
    add esi, BORDER
    cmp r9d, esi
    jge .n
    sub esi, BORDER
    mov rax, rcx
    mov edx, PART_TITLE
    cmp r9d, r11d
    jl .tb
    mov dword [hit_edges], 0
    cmp r8d, r10d
    jl .n                       ; lato sinistro: si trascina
    cmp r8d, edi
    jl .e1
    or dword [hit_edges], 8     ; lato destro
.e1:
    cmp r9d, esi
    jl .e2
    or dword [hit_edges], 2     ; lato basso
.e2:
    cmp dword [hit_edges], 0
    jne .edge
    mov edx, PART_CONTENT
    jmp .n
.edge:
    test dword [rcx + W_FLAGS], WF_CONSOLE
    jnz .n
    mov edx, PART_RESIZE
    sub edi, 16                 ; vicino all'angolo: tutti e due i lati
    cmp r8d, edi
    jl .e3
    or dword [hit_edges], 8
.e3:
    sub esi, 16
    cmp r9d, esi
    jl .n
    or dword [hit_edges], 2
    jmp .n
.tb:
    test dword [rcx + W_FLAGS], WF_CONSOLE
    jnz .n
    sub edi, 20
    cmp r8d, edi
    jl .tb2
    mov edx, PART_CLOSE
    jmp .n
.tb2:
    sub edi, 20                 ; il bottone che riduce: 16 punti, 4 prima
    cmp r8d, edi
    jl .n
    add edi, 16
    cmp r8d, edi
    jge .n
    mov edx, PART_MIN
    jmp .n
.bare:
    cmp r8d, r10d
    jl .n
    cmp r9d, r11d
    jl .n
    cmp r8d, edi
    jge .n
    cmp r9d, esi
    jge .n
    mov rdi, [rcx + W_SURF]     ; fuori dalla regione di input: i clic passano sotto
    test rdi, rdi
    jz .in
    test dword [rdi + SU_FLAGS], SUF_INREG
    jz .in
    mov esi, r8d                ; in coordinate della superficie
    sub esi, r10d
    add esi, [rcx + W_GX]
    cmp esi, [rdi + SU_IX0]
    jl .n
    cmp esi, [rdi + SU_IX1]
    jge .n
    mov esi, r9d
    sub esi, r11d
    add esi, [rcx + W_GY]
    cmp esi, [rdi + SU_IY0]
    jl .n
    cmp esi, [rdi + SU_IY1]
    jge .n
.in:
    mov rax, rcx
    mov edx, PART_CONTENT
.n:
    mov rcx, [rcx + W_NEXT]
    jmp .l
.ret:
    ret

; ptr_refocus: esi = 1 se il puntatore si e' mosso. Decide quale programma
; riceve il puntatore e glielo dice (enter, leave, motion).
ptr_refocus:
    push rbx
    push r12
    mov r12d, esi
    call win_at
    xor ebx, ebx
    cmp edx, PART_CONTENT
    jne .t
    cmp qword [rax + W_CLIENT], 0
    je .t
    mov rbx, rax
.t:
    cmp rbx, [pfocus]
    je .same
    xor edi, edi                ; il cursore torna la freccia: il nuovo
    call gui_cursor_mode        ; programma, se vuole, ne mette uno suo
    mov rdi, [pfocus]
    test rdi, rdi
    jz .e
    call wl_ptr_leave
.e:
    mov [pfocus], rbx
    test rbx, rbx
    jz .out
    mov rdi, rbx
    call local_xy
    call wl_ptr_enter
    jmp .out
.same:
    test rbx, rbx
    jz .out
    test r12d, r12d
    jz .out
    mov rdi, rbx
    call local_xy
    call wl_ptr_motion
.out:
    pop r12
    pop rbx
    ret

; ptr_reenter: rdi = programma che ha appena chiesto il puntatore: se questo
; sta gia' sopra una sua finestra, glielo si dice ora
global ptr_reenter
ptr_reenter:
    mov rax, [pfocus]
    test rax, rax
    jz .ret
    cmp [rax + W_CLIENT], rdi
    jne .ret
    cmp dword [grab], 0
    jne .ret
    mov qword [pfocus], 0
    xor esi, esi
    jmp ptr_refocus
.ret:
    ret

; gui_start_move: rdi = finestra il cui programma chiede di essere trascinato
; (xdg_toplevel.move). Vale solo mentre il tasto e' premuto su di lei.
gui_start_move:
    cmp dword [grab], 1
    jne start_drag.ret
    cmp rdi, [pfocus]
    jne start_drag.ret
    test dword [mouse_btn], 1
    jz start_drag.ret
    push rdi
    call wl_ptr_leave
    pop rdi
    mov qword [pfocus], 0
start_drag:
    test dword [rdi + W_FLAGS], WF_CHILD | WF_MAX | WF_TILED  ; nel tiling: ferma
    jnz .ret
    mov [drag_win], rdi
    mov eax, [mouse_x]
    sub eax, [rdi + W_X]
    mov [drag_dx], eax
    mov eax, [mouse_y]
    sub eax, [rdi + W_Y]
    mov [drag_dy], eax
    mov dword [grab], 2
.ret:
    ret

; ============================================================================
;  Mouse
; ============================================================================
mouse_irq:
    in al, 0x60
    mov rdx, [ticks]            ; i tre byte arrivano insieme: dopo una pausa
    mov rcx, rdx                ; si ricomincia da capo (mai fuori passo a lungo)
    sub rcx, [mpkt_t]
    mov [mpkt_t], rdx
    cmp rcx, 2
    jbe .cont
    mov byte [mpkt_n], 0
.cont:
    movzx ecx, byte [mpkt_n]
    test ecx, ecx
    jnz .store
    test al, 8                  ; il primo byte ha sempre il bit 3
    jz .ret
.store:
    mov [mpkt + rcx], al
    inc ecx
    mov [mpkt_n], cl
    cmp cl, [mpkt_len]
    jb .ret
    mov byte [mpkt_n], 0
    movzx edx, byte [mpkt]
    test dl, 0xC0               ; traboccato: pacchetto da buttare
    jnz .ret
    movzx edi, byte [mpkt + 1]
    test dl, 0x10
    jz .xp
    sub edi, 256
.xp:
    movzx esi, byte [mpkt + 2]
    test dl, 0x20
    jz .yp
    sub esi, 256
.yp:
    neg esi                     ; sullo schermo y cresce verso il basso
    and edx, 7
    cmp byte [mpkt_len], 4
    jne mouse_event
    movzx eax, byte [mpkt + 3]  ; rotella: 4 bit con segno, positivo = verso di se'
    shl al, 4
    sar al, 4
    movsx eax, al
    push rax
    call mouse_event
    pop rdi
    test edi, edi
    jnz mouse_wheel
.ret:
    ret

; mouse_wheel: edi = scatti della rotella (positivo = in basso) -> a chi ha il puntatore
mouse_wheel:
    cmp byte [gfx_on], 0
    je .ret
    cmp dword [grab], 1
    ja .ret                     ; mentre si trascina o si ridimensiona: niente
    mov esi, edi
    mov rdi, [pfocus]
    test rdi, rdi
    jz .ret
    jmp wl_ptr_axis
.ret:
    ret

; mouse_event: edi = dx, esi = dy, edx = tasti (bit 0 sinistro, 1 destro, 2 centrale)
mouse_event:
    cmp byte [gfx_on], 0
    je .ret0
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r14d, edx
    mov r12d, [mouse_x]
    mov r13d, [mouse_y]
    add edi, r12d
    jns .x0
    xor edi, edi
.x0:
    cmp edi, SCR_W - 1
    jle .x1
    mov edi, SCR_W - 1
.x1:
    add esi, r13d
    jns .y0
    xor esi, esi
.y0:
    cmp esi, SCR_H - 1
    jle .y1
    mov esi, SCR_H - 1
.y1:
    cmp edi, r12d
    jne .moved
    cmp esi, r13d
    je .buttons
.moved:
    push rdi
    push rsi
    call cursor_damage          ; dov'era
    pop rsi
    pop rdi
    mov [mouse_x], edi
    mov [mouse_y], esi
    call cursor_damage          ; dov'e' ora
    cmp dword [grab], 2
    jne .noresize0
    mov rbx, [drag_win]         ; la finestra segue il puntatore
    mov rdi, rbx
    call win_damage
    mov eax, [mouse_x]
    sub eax, [drag_dx]
    mov [rbx + W_X], eax
    mov eax, [mouse_y]
    sub eax, [drag_dy]
    test dword [rbx + W_FLAGS], WF_NOFRAME
    jnz .yk
    cmp eax, TITLE_H + BORDER
    jge .yk
    mov eax, TITLE_H + BORDER
.yk:
    mov [rbx + W_Y], eax
    mov rdi, rbx
    call win_damage
    mov rdi, rbx
    call win_place_children
    jmp .buttons
.noresize0:
    cmp dword [grab], 3
    jne .nomove
    call resize_step            ; il programma riceve la dimensione voluta
    jmp .buttons
.nomove:
    cmp dword [grab], 1
    jne .hover
    mov rdi, [pfocus]
    test rdi, rdi
    jz .buttons
    call local_xy
    call wl_ptr_motion
    jmp .buttons
.hover:
    call dock_motion
    mov esi, 1
    call ptr_refocus
.buttons:
    mov r15d, r14d
    xor r15d, [mouse_btn]
    mov [mouse_btn], r14d
    xor r12d, r12d
.b:
    cmp r12d, 3
    jae .out
    bt r15d, r12d
    jnc .bn
    bt r14d, r12d
    jc .press
    cmp dword [grab], 2         ; --- rilascio
    jb .r1
    test r12d, r12d
    jnz .bn
    cmp dword [grab], 3
    jne .r0
    mov rdi, [drag_win]         ; fine del ridimensionamento
    mov esi, [res_lw]
    mov edx, [res_lh]
    xor ecx, ecx
    call wl_configure
.r0:
    mov dword [grab], 0
    xor esi, esi
    call ptr_refocus
    jmp .bn
.r1:
    cmp dword [grab], 1
    jne .bn
    mov rdi, [pfocus]
    test rdi, rdi
    jz .r2
    lea esi, [r12 + 0x110]
    xor edx, edx
    call wl_ptr_button
.r2:
    test r14d, 7
    jnz .bn
    mov dword [grab], 0
    xor esi, esi
    call ptr_refocus
    jmp .bn
.press:                         ; --- pressione
    cmp dword [grab], 1
    jne .p0
    mov rdi, [pfocus]
    test rdi, rdi
    jz .bn
    lea esi, [r12 + 0x110]
    mov edx, 1
    call wl_ptr_button
    jmp .bn
.p0:
    cmp dword [grab], 0
    jne .bn
    mov edi, r12d               ; sul dock: lo gestisce lui
    call dock_click
    test eax, eax
    jnz .bn
    call popup_dismiss          ; un clic fuori dai menu aperti li chiude
    call win_at
    test rax, rax
    jz .bn
    mov rbx, rax
    push rdx
    mov rdi, rbx                ; un clic porta la finestra in cima e le da' la tastiera
    call win_root
    push rax
    mov rdi, rax
    call win_raise
    pop rdi
    call set_focus
    pop rdx
    cmp edx, PART_CONTENT
    jne .p1
    cmp qword [rbx + W_CLIENT], 0
    je .bn
    xor esi, esi
    call ptr_refocus
    cmp [pfocus], rbx
    jne .bn
    mov dword [grab], 1
    mov rdi, rbx
    lea esi, [r12 + 0x110]
    mov edx, 1
    call wl_ptr_button
    jmp .bn
.p1:
    test r12d, r12d
    jnz .bn
    cmp edx, PART_CLOSE
    jne .pm
    mov rdi, rbx
    call wl_close
    jmp .bn
.pm:
    cmp edx, PART_MIN
    jne .p2
    mov rdi, rbx
    call win_minimize
    jmp .bn
.p2:
    push rdx
    mov rdi, [pfocus]
    test rdi, rdi
    jz .p3
    call wl_ptr_leave
    mov qword [pfocus], 0
.p3:
    pop rdx
    cmp edx, PART_RESIZE
    jne .p4
    mov rdi, rbx
    mov esi, [hit_edges]
    call start_resize
    jmp .bn
.p4:
    mov rax, [ticks]            ; doppio clic sul titolo: massimizza / ripristina
    mov rcx, rax
    sub rcx, [last_click_t]
    mov [last_click_t], rax
    cmp rcx, 50                 ; mezzo secondo
    ja .p5
    cmp [last_click_win], rbx
    jne .p5
    mov qword [last_click_win], 0
    mov rdi, rbx
    call wl_toggle_max
    jmp .bn
.p5:
    mov [last_click_win], rbx
    mov rdi, rbx
    call start_drag
.bn:
    inc r12d
    jmp .b
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
.ret0:
    ret

; local_xy: rdi = finestra -> esi, edx = puntatore nelle coordinate della superficie
local_xy:
    mov esi, [mouse_x]
    sub esi, [rdi + W_X]
    add esi, [rdi + W_GX]
    mov edx, [mouse_y]
    sub edx, [rdi + W_Y]
    add edx, [rdi + W_GY]
    ret

; cursor_damage: la zona dello schermo coperta dal cursore
cursor_damage:
    mov edi, [mouse_x]
    mov esi, [mouse_y]
    cmp dword [cur_custom], 1
    je .custom
    lea edx, [rdi + CUR_W]
    lea ecx, [rsi + CUR_H]
    jmp damage_add
.custom:
    sub edi, [cur_hx]
    sub esi, [cur_hy]
    mov edx, edi
    add edx, [cur_w]
    mov ecx, esi
    add ecx, [cur_h]
    jmp damage_add

; gui_cursor_mode: edi = 0 freccia del compositore, 2 nascosto
global gui_cursor_mode, gui_set_cursor, gui_start_resize, win_maximize, win_restore, pfocus
gui_cursor_mode:
    cmp edi, [cur_custom]
    je .ret
    push rdi
    call cursor_damage
    pop rdi
    mov [cur_custom], edi
    jmp cursor_damage
.ret:
    ret

; gui_set_cursor: rdi = file dei pixel, rsi = posizione, edx = stride,
; ecx = larghezza, r8d = altezza, r9d = punto caldo (x | y << 16).
; L'immagine (al massimo 64x64) viene copiata: il buffer torna subito libero.
gui_set_cursor:
    cmp ecx, 64
    ja .ret
    cmp r8d, 64
    ja .ret
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    mov r14d, ecx
    mov r15d, r8d
    mov ebp, r9d
    call cursor_damage
    mov [cur_w], r14d
    mov [cur_h], r15d
    movzx eax, bp
    mov [cur_hx], eax
    shr ebp, 16
    mov [cur_hy], ebp
    mov dword [cur_custom], 1
    mov rbp, cur_pix
.row:
    test r15d, r15d
    jz .done
    mov rdi, rbx
    mov rsi, r12
    mov rdx, rbp
    lea ecx, [r14*4]
    call shm_kcopy
    add r12, r13
    lea rbp, [rbp + r14*4]
    dec r15d
    jmp .row
.done:
    call cursor_damage
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
.ret:
    ret

; popup_dismiss: clic mentre c'e' un popup con presa (un menu): se cade
; fuori dalle finestre di quel programma, i suoi popup si chiudono
popup_dismiss:
    push rbx
    push r12
    xor r12d, r12d
    mov rbx, [win_list]
.find:
    test rbx, rbx
    jz .found
    test dword [rbx + W_FLAGS], WF_GRAB
    jz .fn
    mov r12, rbx
.fn:
    mov rbx, [rbx + W_NEXT]
    jmp .find
.found:
    test r12, r12
    jz .out
    call win_at
    test rax, rax
    jz .close
    mov rcx, [rax + W_CLIENT]
    cmp rcx, [r12 + W_CLIENT]
    je .out
.close:
    mov rbx, [win_list]
.c:
    test rbx, rbx
    jz .out
    test dword [rbx + W_FLAGS], WF_GRAB
    jz .cn
    and dword [rbx + W_FLAGS], ~WF_GRAB
    mov rdi, rbx
    call wl_popup_done
.cn:
    mov rbx, [rbx + W_NEXT]
    jmp .c
.out:
    pop r12
    pop rbx
    ret

; start_resize: rdi = finestra, esi = lati (2 = basso, 8 = destro)
start_resize:
    test dword [rdi + W_FLAGS], WF_CONSOLE | WF_CHILD | WF_MAX | WF_TILED
    jnz .ret
    and esi, 10
    jz .ret
    mov [drag_win], rdi
    mov [res_edges], esi
    mov eax, [mouse_x]
    mov [res_x0], eax
    mov eax, [mouse_y]
    mov [res_y0], eax
    mov eax, [rdi + W_W]
    mov [res_w0], eax
    mov [res_lw], eax
    mov eax, [rdi + W_H]
    mov [res_h0], eax
    mov [res_lh], eax
    mov dword [grab], 3
.ret:
    ret

; gui_start_resize: il programma chiede di essere ridimensionato (xdg_toplevel.resize)
gui_start_resize:
    cmp dword [grab], 1
    jne start_resize.ret
    cmp rdi, [pfocus]
    jne start_resize.ret
    push rdi
    push rsi
    call wl_ptr_leave
    pop rsi
    pop rdi
    mov qword [pfocus], 0
    jmp start_resize

resize_step:
    mov rdi, [drag_win]
    mov esi, [res_w0]
    test dword [res_edges], 8
    jz .h
    add esi, [mouse_x]
    sub esi, [res_x0]
    cmp esi, 96
    jge .h
    mov esi, 96
.h:
    mov edx, [res_h0]
    test dword [res_edges], 2
    jz .send
    add edx, [mouse_y]
    sub edx, [res_y0]
    cmp edx, 48
    jge .send
    mov edx, 48
.send:
    cmp esi, [res_lw]
    jne .go
    cmp edx, [res_lh]
    je .ret
.go:
    mov [res_lw], esi
    mov [res_lh], edx
    mov ecx, 1                  ; "ti sto ridimensionando"
    jmp wl_configure
.ret:
    ret

; win_maximize: rdi = finestra -> a tutto schermo (meno la cornice);
; esi, edx = la dimensione che il contenuto deve prendere
win_maximize:
    push rbx
    mov rbx, rdi
    test dword [rbx + W_FLAGS], WF_MAX
    jnz .size
    call win_damage
    mov eax, [rbx + W_X]
    mov [rbx + W_SX], eax
    mov eax, [rbx + W_Y]
    mov [rbx + W_SY], eax
    mov eax, [rbx + W_W]
    mov [rbx + W_SW], eax
    mov eax, [rbx + W_H]
    mov [rbx + W_SH], eax
    or dword [rbx + W_FLAGS], WF_MAX
    mov dword [rbx + W_X], 0
    mov dword [rbx + W_Y], 0
    test dword [rbx + W_FLAGS], WF_NOFRAME
    jnz .moved
    mov dword [rbx + W_X], BORDER
    mov dword [rbx + W_Y], TITLE_H + BORDER
.moved:
    mov rdi, rbx
    call win_damage
    mov rdi, rbx
    call win_place_children
.size:
    mov esi, SCR_W
    mov edx, SCR_H
    test dword [rbx + W_FLAGS], WF_NOFRAME
    jnz .out
    mov esi, SCR_W - 2 * BORDER
    mov edx, SCR_H - TITLE_H - 2 * BORDER
.out:
    pop rbx
    ret

; win_restore: rdi = finestra massimizzata -> torna dov'era; esi, edx = dimensione di prima
win_restore:
    push rbx
    mov rbx, rdi
    xor esi, esi
    xor edx, edx
    test dword [rbx + W_FLAGS], WF_MAX
    jz .out
    call win_damage
    and dword [rbx + W_FLAGS], ~WF_MAX
    mov eax, [rbx + W_SX]
    mov [rbx + W_X], eax
    mov eax, [rbx + W_SY]
    mov [rbx + W_Y], eax
    mov rdi, rbx
    call win_damage
    mov rdi, rbx
    call win_place_children
    mov esi, [rbx + W_SW]
    mov edx, [rbx + W_SH]
.out:
    pop rbx
    ret

; ============================================================================
;  Tastiera: edi = scancode (set 1). eax = 1 se il tasto e' andato a un
;  programma grafico, 0 se tocca alla console di testo.
; ============================================================================
gui_key:
    cmp edi, 0xE0
    jne .n0
    mov byte [ge0], 1
    jmp .focus
.n0:
    mov ecx, edi
    and ecx, 0x7F               ; codice
    mov edx, edi
    shr edx, 7
    xor edx, 1                  ; 1 = premuto
    cmp byte [ge0], 0
    je .plain
    mov byte [ge0], 0
    mov rsi, e0map
.e0:
    mov al, [rsi]
    test al, al
    jz .focus                   ; tasto E0 sconosciuto (o finto Shift): niente
    cmp al, cl
    je .e0hit
    add rsi, 2
    jmp .e0
.e0hit:
    movzx ecx, byte [rsi + 1]
.plain:
    push rbx
    mov r8d, [kmods]
    mov r9d, [klock]
    mov rsi, modkeys            ; e' un modificatore?
.m:
    mov al, [rsi]
    test al, al
    jz .caps
    cmp al, cl
    je .mhit
    add rsi, 2
    jmp .m
.mhit:
    movzx eax, byte [rsi + 1]
    test edx, edx
    jz .mrel
    test [kheld], eax           ; gia' premuto: ripetizione automatica
    jnz .mset
    mov byte [super_only], 0    ; Super da solo, premuto e lasciato: tasto globale
    cmp eax, 64
    jne .mon
    mov byte [super_only], 1
.mon:
    or [kheld], eax
    mov r10d, [kheld]           ; Super + Alt (in un ordine o nell'altro): tiling
    test r10d, 64
    jz .mset
    test r10d, 16 | 32
    jz .mset
    mov byte [super_only], 0    ; (e Super non apre la ricerca)
    push rax
    push rcx
    push rdx
    push r8
    push r9
    call wl_tile_toggle
    pop r9
    pop r8
    pop rdx
    pop rcx
    pop rax
    jmp .mset
.mrel:
    cmp eax, 64
    jne .moff
    cmp byte [super_only], 0
    je .moff
    mov byte [super_only], 0
    push rax
    push rcx
    push rdx
    push r8
    push r9
    call frogkey_fire
    pop r9
    pop r8
    pop rdx
    pop rcx
    pop rax
.moff:
    not eax
    and [kheld], eax
.mset:
    mov eax, [kheld]
    xor ebx, ebx
    test eax, 3
    jz .m1
    or ebx, 1                   ; Shift
.m1:
    test eax, 12
    jz .m2
    or ebx, 4                   ; Control
.m2:
    test eax, 16
    jz .m2b
    or ebx, 8                   ; Alt (Mod1)
.m2b:
    test eax, 32                ; Alt destro: Alt, oppure AltGr (Mod5) se il layout lo usa
    jz .m3
    or ebx, 8
    cmp byte [kbd_altgr], 0
    je .m3
    xor ebx, 8 | 0x80
.m3:
    test eax, 64
    jz .m4
    or ebx, 64                  ; Logo (Mod4)
.m4:
    mov [kmods], ebx
    jmp .send
.caps:
    cmp [sc_held], cl           ; il tasto di una scorciatoia: ripetizione e
    jne .sc0                    ; rilascio restano al compositore
    test edx, edx
    jnz .eat
    mov byte [sc_held], 0
    jmp .eat
.sc0:
    test edx, edx               ; un altro tasto premuto: Super non e' piu' da solo
    jz .c0
    mov byte [super_only], 0
    test dword [kheld], 64      ; Super+Invio: la finestra attiva diventa la master
    jz .c0                      ; del tiling; Super+H: riduce a icona
    cmp byte [gfx_on], 0
    je .c0
    cmp ecx, 28
    je .promote
    cmp ecx, 96
    je .promote
    cmp ecx, 35
    jne .c0
    mov [sc_held], cl
    mov rdi, [kfocus]
    test rdi, rdi
    jz .eat
    call win_minimize
    jmp .eat
.promote:
    mov [sc_held], cl
    mov rdi, [kfocus]
    call wl_tile_promote
.eat:
    mov eax, 1
    pop rbx
    ret
.c0:
    cmp ecx, 58
    jne .send
    test edx, edx
    jz .send
    xor dword [klock], 2
.send:
    mov rbx, [kfocus]
    xor eax, eax
    cmp byte [gfx_on], 0
    je .out
    test rbx, rbx
    jz .out
    cmp qword [rbx + W_CLIENT], 0
    je .out
    push r8
    push r9
    mov rdi, rbx
    mov esi, ecx
    call wl_kbd_key             ; edx = stato
    pop r9
    pop r8
    cmp r8d, [kmods]
    jne .mods
    cmp r9d, [klock]
    je .took
.mods:
    mov rdi, rbx
    call wl_kbd_mods
.took:
    mov eax, 1
.out:
    pop rbx
    ret
.focus:                         ; prefisso o tasto ignorato: chi ha la tastiera?
    xor eax, eax
    cmp byte [gfx_on], 0
    je .fret
    mov rcx, [kfocus]
    test rcx, rcx
    jz .fret
    cmp qword [rcx + W_CLIENT], 0
    setne al
.fret:
    ret

; ============================================================================
;  /proc/gui: rdi = cursore del testo
; ============================================================================
gui_emit:
    push rbx
    cmp byte [gfx_on], 0
    jne .on
    mov rsi, t_off
    call emit_str
    jmp .out
.on:
    mov rsi, t_screen
    call emit_str
    mov eax, SCR_W
    call emit_dec
    mov al, 'x'
    stosb
    mov eax, SCR_H
    call emit_dec
    mov al, 10
    stosb
    mov rsi, t_ptr
    call emit_str
    mov eax, [mouse_x]
    call emit_dec
    mov al, ' '
    stosb
    mov eax, [mouse_y]
    call emit_dec
    mov al, ' '
    stosb
    mov eax, [mouse_btn]
    call emit_dec
    mov al, 10
    stosb
    mov rbx, [win_list]
    mov edx, 24
.w:
    test rbx, rbx
    jz .dock
    dec edx
    js .dock
    push rdx
    mov rsi, t_win
    call emit_str
    mov eax, [rbx + W_ID]
    call emit_dec
    mov al, ' '
    stosb
    movsxd rax, dword [rbx + W_X]
    call .sdec
    movsxd rax, dword [rbx + W_Y]
    call .sdec
    mov eax, [rbx + W_W]
    call emit_dec
    mov al, ' '
    stosb
    mov eax, [rbx + W_H]
    call emit_dec
    mov al, ' '
    stosb
    lea rsi, [rbx + W_TITLE]
    call emit_str
    cmp rbx, [kfocus]
    jne .nf
    mov rsi, t_focus
    call emit_str
.nf:
    mov al, 10
    stosb
    test dword [rbx + W_FLAGS], WF_TILED ; "tiling N": disposta da Super+Alt
    jz .nt
    mov rsi, t_tiled
    call emit_str
    mov eax, [rbx + W_ID]
    call emit_dec
    mov al, 10
    stosb
.nt:
    test dword [rbx + W_FLAGS], WF_MIN ; "ridotta N": nel dock
    jz .nm
    mov rsi, t_mini
    call emit_str
    mov eax, [rbx + W_ID]
    call emit_dec
    mov al, 10
    stosb
.nm:
    cmp rbx, [pfocus]           ; righe a parte (il titolo arriva a fine riga):
    jne .np                     ; "puntatore sulla finestra N"...
    mov rsi, t_pfocus
    call emit_str
    mov eax, [rbx + W_ID]
    call emit_dec
    mov al, 10
    stosb
.np:
    mov r8, [rbx + W_SURF]      ; ...e "input N x0 y0 x1 y1", la regione di input
    test r8, r8
    jz .ni
    test dword [r8 + SU_FLAGS], SUF_INREG
    jz .ni
    mov rsi, t_inreg
    call emit_str
    mov eax, [rbx + W_ID]
    call emit_dec
    mov al, ' '
    stosb
    movsxd rax, dword [r8 + SU_IX0]
    call .sdec
    movsxd rax, dword [r8 + SU_IY0]
    call .sdec
    movsxd rax, dword [r8 + SU_IX1]
    call .sdec
    movsxd rax, dword [r8 + SU_IY1]
    call .sdec
    dec rdi                     ; via l'ultimo spazio
    mov al, 10
    stosb
.ni:
    pop rdx
    mov rbx, [rbx + W_NEXT]
    jmp .w
.dock:
    cmp byte [dock_on], 0       ; "dock N": si vede, con N voci
    je .out
    mov rsi, t_dock
    call emit_str
    mov eax, [dock_n]
    call emit_dec
    mov al, 10
    stosb
.out:
    pop rbx
    ret
.sdec:
    test rax, rax
    jns .pos
    push rax
    mov al, '-'
    stosb
    pop rax
    neg rax
.pos:
    call emit_dec
    mov al, ' '
    stosb
    ret
