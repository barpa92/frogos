; =============================================================================
;  Girino - ui.asm: la finestra
;  Wayland a mano (come frogterm): un solo buffer condiviso, ridisegnato al
;  ritmo dei frame callback. Barra in alto (indietro, ricarica, indirizzo),
;  pagina sotto, barra di scorrimento a destra, indirizzo del link sotto il
;  mouse in basso.
; =============================================================================
bits 64
%include "g.inc"

extern set_referrer, page_referrer, dump_items, out_flush
extern rt_init, palloc, page_reset, cstr_len, str_eq_c, utf8_next, memcpy_
extern html_parse, get_attr, css_reset, css_collect, page_layout, page_h, page_bg, items_head
extern js_page_init, js_lib_init, js_dom_init, dom_run_scripts, dom_fire_load, dom_click, dom_key, focus_node, focus_col, focus_line
extern timers_run, timers_delay, nav_pending, pending_nav, dom_root, dom_dirty, nav_post_arm
extern req_method, req_headers, req_body, req_blen
extern img_reset, view_w, media_h, pf_page, media_reset, media_redraw
extern fetch, url_resolve, copy_cstr, err_page, err_tail, err_mid, net_msg, final_url

TOOL_H      equ 32
SB_W        equ 10
DISPLAY     equ 1
REGISTRY    equ 2
COMPOSITOR  equ 3
SHM         equ 4
WM          equ 5
SEAT        equ 6
SURFACE     equ 7
XDG         equ 8
TOP         equ 9
POINTER     equ 10
KEYBOARD    equ 11
SYNC        equ 12
FRAME       equ 13
POOL0       equ 20
HIST_MAX    equ 32
URL_MAX     equ 2048

section .bss
wl:         resd 1
wo:         resd 2048
wo_n:       resd 1
msg0:       resd 1
wi:         resb 16384
have:       resd 1
names:      resd 8
win_w:      resd 1
win_h:      resd 1
pix:        resq 1
pix_fd:     resd 1
pix_size:   resd 1
buffer_id:  resd 1
pool_id:    resd 1
clip_y0:    resd 1
clip_y1:    resd 1
g_scale:    resd 1
g_color:    resd 1
g_bold:     resd 1
scroll:     resd 1
mods:       resd 1
locked:     resd 1
rep_key:    resd 1
rep_rate:   resd 1
rep_delay:  resd 1
rep_at:     resq 1
ptr_x:      resd 1
ptr_y:      resd 1
addr_len:   resd 1
hist_n:     resd 1
root:       resq 1
items:      resq 1
hover_node: resq 1
envp:       resq 1
configured: resb 1
waiting:    resb 1
dirty:      resb 1
running:    resb 1
sync_done:  resb 1
focus_addr: resb 1
addr_fresh: resb 1
drag:       resb 1
font:       resb 4096
lbear:      resb 256            ; colonne vuote a sinistra del glifo (testo proporzionale)
adv:        resb 256            ; avanzamento di ogni carattere del font (testo proporzionale)
g_prop:     resd 1              ; 1 = draw_text usa gli avanzamenti proporzionali
keytab:     resb 1024
cur_url:    resb URL_MAX
tmp_url:    resb URL_MAX
addr:       resb URL_MAX
hover_url:  resb URL_MAX
title_buf:  resb 256
hist:       resb HIST_MAX * URL_MAX
sa:         resb 128
ts:         resq 2

section .rodata
%include "umap.inc"
s_font:     db "/proc/font", 0
s_keymap:   db "/proc/keymap", 0
s_memfd:    db "girino", 0
s_wayland:  db "/wayland-0", 0
s_xdg:      db "XDG_RUNTIME_DIR=", 0
s_tmp:      db "/tmp", 0
s_compositor: db "wl_compositor", 0
s_shm:      db "wl_shm", 0
s_wm:       db "xdg_wm_base", 0
s_seat:     db "wl_seat", 0
s_appid:    db "girino", 0
s_suffix:   db " - Girino", 0
s_nofont:   db "girino: manca /proc/font (serve Frog)", 10
s_nofont_e:
s_http:     db "http://", 0
s_file:     db "file:", 0
s_about:    db "about:", 0
a_href:     db "href", 0
s_back:     db 0x11, 0
s_reload:   db "R", 0

section .text
global gui_main, cur_url, win_w, win_h, adv_char, font_adv_init, font_load

; ============================================================================
;  Protocollo Wayland
; ============================================================================
wl_req:                         ; edi = oggetto, esi = codice
    mov eax, [wo_n]
    mov [msg0], eax
    mov [wo + rax*4], edi
    mov [wo + rax*4 + 4], esi
    add eax, 2
    mov [wo_n], eax
    ret

wl_put:                         ; edi = valore
    mov eax, [wo_n]
    mov [wo + rax*4], edi
    inc eax
    mov [wo_n], eax
    ret

wl_end:
    mov eax, [wo_n]
    mov ecx, [msg0]
    sub eax, ecx
    shl eax, 18                 ; byte nella parte alta
    or [wo + rcx*4 + 4], eax
    ret

wl_puts:                        ; rsi = stringa C
    push rbx
    push rbp
    mov rbp, rsi
    mov rdi, rsi
    call cstr_len
    lea ebx, [rax + 1]
    mov edi, ebx
    call wl_put
    mov eax, [wo_n]
    lea rdi, [wo + rax*4]
    push rdi
    lea ecx, [rbx + 3]
    shr ecx, 2
    add [wo_n], ecx
    xor eax, eax
    rep stosd
    pop rdi
    mov rsi, rbp
    mov ecx, ebx
    rep movsb
    pop rbp
    pop rbx
    ret

wl_flush:                       ; edi = fd da passare, o -1
    cmp byte [frame_mode], 0    ; iframe: niente Wayland, le richieste si buttano
    je .wl
    mov dword [wo_n], 0
    ret
.wl:
    mov eax, [wo_n]
    test eax, eax
    jz .ret
    sub rsp, 136
    lea rcx, [wo]
    mov [rsp], rcx
    shl eax, 2
    mov [rsp + 8], rax
    xor eax, eax
    mov [rsp + 16], rax
    mov [rsp + 24], rax
    mov [rsp + 32], rsp
    mov qword [rsp + 40], 1
    mov [rsp + 48], rax
    mov [rsp + 56], rax
    mov [rsp + 64], rax
    test edi, edi
    js .send
    lea rax, [rsp + 80]
    mov [rsp + 48], rax
    mov qword [rsp + 56], 24
    mov qword [rsp + 80], 20
    mov dword [rsp + 88], 1
    mov dword [rsp + 92], 1
    mov [rsp + 96], edi
    mov dword [rsp + 100], 0
.send:
    mov edi, [wl]
    lea rsi, [rsp + 16]
    mov edx, 0x4000
    SYS 46
    add rsp, 136
    test rax, rax
    jns .sent
    neg eax
    mov edi, eax
    SYS 231
.sent:
    mov dword [wo_n], 0
.ret:
    ret

die:
    mov edi, 1
    SYS 231
%macro DIE 1
    mov edi, %1
    SYS 231
%endmacro

; wl_read: legge e smista gli eventi -> eax = 0 se la connessione e' chiusa
wl_read:
    push rbx
    push r12
    sub rsp, 160
    mov eax, [have]
    lea rcx, [wi + rax]
    mov [rsp], rcx
    mov edx, 16384
    sub edx, eax
    mov [rsp + 8], rdx
    xor eax, eax
    mov [rsp + 16], rax
    mov [rsp + 24], rax
    mov [rsp + 32], rsp
    mov qword [rsp + 40], 1
    lea rcx, [rsp + 80]
    mov [rsp + 48], rcx
    mov qword [rsp + 56], 64
    mov [rsp + 64], rax
    mov edi, [wl]
    lea rsi, [rsp + 16]
    xor edx, edx
    SYS 47
    test rax, rax
    jle .closed
    add [have], eax
    cmp qword [rsp + 56], 16    ; descrittori ricevuti (la mappa xkb): non servono
    jb .msgs
    mov rcx, [rsp + 80]
    sub rcx, 16
    shr rcx, 2
    lea r12, [rsp + 96]
.fds:
    test rcx, rcx
    jz .msgs
    push rcx
    mov edi, [r12]
    SYS 3
    pop rcx
    add r12, 4
    dec rcx
    jmp .fds
.msgs:
    xor ebx, ebx
.m:
    mov eax, [have]
    sub eax, ebx
    cmp eax, 8
    jb .done
    mov r12d, [wi + rbx + 4]
    shr r12d, 16
    cmp r12d, 8
    jb .done
    cmp eax, r12d
    jb .done
    mov edi, [wi + rbx]
    mov esi, [wi + rbx + 4]
    and esi, 0xFFFF
    lea rdx, [wi + rbx + 8]
    call handle
    add ebx, r12d
    jmp .m
.done:
    mov ecx, [have]
    sub ecx, ebx
    mov [have], ecx
    lea rsi, [wi + rbx]
    lea rdi, [wi]
    rep movsb
    mov eax, 1
    jmp .out
.closed:
    xor eax, eax
.out:
    add rsp, 160
    pop r12
    pop rbx
    ret

; handle: edi = oggetto, esi = codice, rdx = argomenti
handle:
    cmp edi, REGISTRY
    je .reg
    cmp edi, DISPLAY
    je .display
    cmp edi, XDG
    je .xdg
    cmp edi, TOP
    je .top
    cmp edi, WM
    je .wm
    cmp edi, FRAME
    je .frame
    cmp edi, SYNC
    je .sync
    cmp edi, KEYBOARD
    je .kbd
    cmp edi, POINTER
    je .ptr
    ret
.sync:
    mov byte [sync_done], 1
    ret
.display:
    test esi, esi
    jz .dispevt
    ret                         ; delete_id: nulla da fare
.dispevt:                       ; errore del protocollo: oggetto, codice, messaggio
    mov edi, 2
    lea rsi, [rdx + 12]
    mov edx, [rdx + 8]
    SYS 1
    mov edi, 50
    SYS 231
.frame:
    mov byte [waiting], 0
    ret
.wm:
    test esi, esi
    jnz .r
    push rdx
    mov edi, WM
    mov esi, 3
    call wl_req
    pop rdx
    mov edi, [rdx]
    call wl_put
    call wl_end
.r:
    ret
.xdg:
    test esi, esi
    jnz .r
    push rdx
    mov edi, XDG
    mov esi, 4
    call wl_req
    pop rdx
    mov edi, [rdx]
    call wl_put
    call wl_end
    mov byte [configured], 1
    mov byte [dirty], 1
    ret
.top:
    cmp esi, 1
    jne .topcfg
    mov byte [running], 0
    ret
.topcfg:
    test esi, esi
    jnz .r
    mov eax, [rdx]
    mov ecx, [rdx + 4]
    test eax, eax
    jle .r
    test ecx, ecx
    jle .r
    cmp eax, 200
    jge .w1
    mov eax, 200
.w1:
    cmp ecx, 120
    jge .h1
    mov ecx, 120
.h1:
    cmp eax, [win_w]
    jne .newsize
    cmp ecx, [win_h]
    je .r
.newsize:
    mov [win_w], eax
    mov [win_h], ecx
    call make_buffer
    call relayout
    mov byte [dirty], 1
    ret
.reg:
    test esi, esi
    jnz .r
    mov ecx, [rdx + 4]
    dec ecx
    lea r8, [rdx + 8]
    push rdx
    mov rdi, r8
    mov edx, ecx
    mov rsi, s_compositor
    call str_eq_c
    mov r9d, COMPOSITOR
    test eax, eax
    jnz .bind
    mov rdx, [rsp]
    mov ecx, [rdx + 4]
    dec ecx
    lea rdi, [rdx + 8]
    mov edx, ecx
    mov rsi, s_shm
    call str_eq_c
    mov r9d, SHM
    test eax, eax
    jnz .bind
    mov rdx, [rsp]
    mov ecx, [rdx + 4]
    dec ecx
    lea rdi, [rdx + 8]
    mov edx, ecx
    mov rsi, s_wm
    call str_eq_c
    mov r9d, WM
    test eax, eax
    jnz .bind
    mov rdx, [rsp]
    mov ecx, [rdx + 4]
    dec ecx
    lea rdi, [rdx + 8]
    mov edx, ecx
    mov rsi, s_seat
    call str_eq_c
    mov r9d, SEAT
    test eax, eax
    jnz .bind
    pop rdx
    ret
.bind:
    pop rdx
    mov eax, [rdx]
    mov [names + r9*4], eax
    ret
.kbd:
    cmp esi, 0
    je load_keymap
    cmp esi, 3
    je .key
    cmp esi, 4
    je .mods
    cmp esi, 5
    je .rep
    ret
.mods:
    mov eax, [rdx + 4]
    mov [mods], eax
    mov eax, [rdx + 12]
    mov [locked], eax
    ret
.rep:
    mov eax, [rdx]
    test eax, eax
    jnz .rr
    mov eax, 25
.rr:
    mov [rep_rate], eax
    mov eax, [rdx + 4]
    mov [rep_delay], eax
    ret
.key:
    mov edi, [rdx + 8]
    cmp dword [rdx + 12], 0
    jne .down
    push rdi
    call key_up
    pop rdi
    cmp edi, [rep_key]
    jne .r
    mov dword [rep_key], 0
    ret
.down:
    push rdi
    call key_press
    pop rdi
    cmp edi, 28
    je .r
    cmp edi, 1
    je .r
    mov [rep_key], edi
    call now_ms
    mov ecx, [rep_delay]
    add rax, rcx
    mov [rep_at], rax
    ret
.ptr:
    cmp esi, 0
    je .penter
    cmp esi, 2
    je .pmove
    cmp esi, 3
    je .pbutton
    ret
.penter:
    mov eax, [rdx + 8]
    sar eax, 8
    mov [ptr_x], eax
    mov eax, [rdx + 12]
    sar eax, 8
    mov [ptr_y], eax
    ret
.pmove:
    mov eax, [rdx + 4]
    sar eax, 8
    mov [ptr_x], eax
    mov eax, [rdx + 8]
    sar eax, 8
    mov [ptr_y], eax
    jmp pointer_moved
.pbutton:
    cmp dword [rdx + 8], 272
    jne .r
    cmp dword [rdx + 12], 0
    jne pointer_down
    mov byte [drag], 0
    jmp frame_release

now_ms:                         ; -> rax millisecondi
    mov edi, 1
    lea rsi, [ts]
    SYS 228
    mov rax, [ts + 8]
    xor edx, edx
    mov ecx, 1000000
    div rcx
    mov rcx, rax
    mov rax, [ts]
    imul rax, 1000
    add rax, rcx
    ret

load_keymap:
    mov edi, s_keymap
    xor esi, esi
    SYS 2
    test eax, eax
    js .r
    push rax
    mov edi, eax
    lea rsi, [keytab]
    mov edx, 1024
    SYS 0
    pop rdi
    SYS 3
.r:
    ret

; ============================================================================
;  Buffer condiviso
; ============================================================================
make_buffer:
    cmp qword [pix], 0
    je .new
    mov rdi, [pix]
    mov esi, [pix_size]
    SYS 11
    mov edi, [pix_fd]
    SYS 3
    mov edi, [buffer_id]
    xor esi, esi
    call wl_req
    call wl_end
    mov edi, [pool_id]
    mov esi, 1
    call wl_req
    call wl_end
    add dword [pool_id], 2
.new:
    mov eax, [win_w]
    imul eax, [win_h]
    shl eax, 2
    mov [pix_size], eax
    mov edi, s_memfd
    xor esi, esi
    SYS 319
    test eax, eax
    jns .m1
    DIE 21
.m1:
    mov [pix_fd], eax
    mov edi, eax
    mov esi, [pix_size]
    SYS 77
    test eax, eax
    jz .m2
    DIE 22
.m2:
    xor edi, edi
    mov esi, [pix_size]
    mov edx, 3
    mov r10d, 1
    mov r8d, [pix_fd]
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    jbe .m3
    DIE 23
.m3:
    mov [pix], rax
    mov eax, [pool_id]
    inc eax
    mov [buffer_id], eax
    mov edi, SHM
    xor esi, esi
    call wl_req
    mov edi, [pool_id]
    call wl_put
    mov edi, [pix_size]
    call wl_put
    call wl_end
    mov edi, [pix_fd]
    call wl_flush
    mov edi, [pool_id]
    xor esi, esi
    call wl_req
    mov edi, [buffer_id]
    call wl_put
    xor edi, edi
    call wl_put
    mov edi, [win_w]
    call wl_put
    mov edi, [win_h]
    call wl_put
    mov edi, [win_w]
    shl edi, 2
    call wl_put
    mov edi, 1
    call wl_put
    call wl_end
    ret

; ============================================================================
;  Disegno
; ============================================================================
; fill_rect: edi = x, esi = y, edx = larghezza, ecx = altezza, r8d = colore
fill_rect:
    test edi, edi
    jns .x1
    add edx, edi
    xor edi, edi
.x1:
    mov eax, edi
    add eax, edx
    cmp eax, [win_w]
    jle .x2
    mov edx, [win_w]
    sub edx, edi
.x2:
    test edx, edx
    jle .ret
    mov eax, [clip_y0]
    cmp esi, eax
    jge .y1
    sub eax, esi
    sub ecx, eax
    mov esi, [clip_y0]
.y1:
    mov eax, esi
    add eax, ecx
    cmp eax, [clip_y1]
    jle .y2
    mov ecx, [clip_y1]
    sub ecx, esi
.y2:
    test ecx, ecx
    jle .ret
    mov eax, esi
    imul eax, [win_w]
    add eax, edi
    shl rax, 2
    mov r9, [pix]
    add r9, rax
    mov r10d, [win_w]
    shl r10, 2
    mov eax, r8d
    shr eax, 24                 ; byte alto = trasparenza (rgba): 0 pieno, 255 niente
    jnz .alpha
    mov eax, r8d
.rows:
    mov rdi, r9
    push rcx
    mov ecx, edx
    rep stosd
    pop rcx
    add r9, r10
    dec ecx
    jnz .rows
.ret:
    ret
.alpha:                         ; out = (sotto * t + colore * (255 - t)) / 255, canale per canale
    cmp eax, 255
    jae .ret
    push rbx
    push r12
    push r13
    push r14
    mov r11d, eax               ; t
    mov r12d, 255
    sub r12d, eax               ; 255 - t
.arow:
    mov rdi, r9
    mov r13d, edx
.apx:
    mov ebx, [rdi]
    xor r14d, r14d
    push rcx
    mov ecx, 16
.ach:
    mov eax, ebx
    shr eax, cl
    and eax, 0xFF
    imul eax, r11d
    mov esi, r8d
    shr esi, cl
    and esi, 0xFF
    imul esi, r12d
    add eax, esi
    add eax, 128
    mov esi, eax
    shr esi, 8
    add eax, esi
    shr eax, 8
    shl eax, cl
    or r14d, eax
    sub ecx, 8
    jns .ach
    pop rcx
    mov [rdi], r14d
    add rdi, 4
    dec r13d
    jnz .apx
    add r9, r10
    dec ecx
    jnz .arow
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

uni_cp:                         ; eax = Unicode -> eax = carattere del font
    cmp eax, 0x80
    jb .r
    lea r8, [umap]
.l:
    movzx ecx, word [r8]
    test ecx, ecx
    jz .q
    cmp ecx, eax
    je .f
    add r8, 4
    jmp .l
.f:
    movzx eax, byte [r8 + 2]
    ret
.q:
    mov eax, '?'
.r:
    ret

draw_glyph:                     ; edi = x, esi = y, edx = carattere (g_scale, g_color)
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13d, esi
    mov eax, [g_scale]
    shl eax, 4
    add eax, esi
    cmp eax, [clip_y0]
    jle .out
    cmp esi, [clip_y1]
    jge .out
    shl edx, 4
    lea r14, [font + rdx]
    xor ebx, ebx
.row:
    movzx r15d, byte [r14 + rbx]
    xor ebp, ebp
.col:
    test r15b, 0x80
    jz .nx
    mov edi, ebp
    imul edi, [g_scale]
    add edi, r12d
    mov esi, ebx
    imul esi, [g_scale]
    add esi, r13d
    mov edx, [g_scale]
    mov ecx, edx
    mov r8d, [g_color]
    call fill_rect
.nx:
    shl r15b, 1
    inc ebp
    cmp ebp, 8
    jb .col
    inc ebx
    cmp ebx, 16
    jb .row
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

draw_text:                      ; rsi = testo, rdx = byte, edi = x, esi' = y in r9d
    push rbx
    push rbp
    push r12
    push r13
    mov r12, rsi
    lea r13, [rsi + rdx]
    mov ebx, edi
    mov ebp, r9d
.l:
    cmp r12, r13
    jae .out
    mov rsi, r12
    mov rdx, r13
    call utf8_next
    mov r12, rsi
    call uni_cp
    mov edx, eax
    mov edi, ebx
    cmp dword [g_prop], 0
    je .np
    movzx eax, byte [lbear + rdx]
    imul eax, [g_scale]
    sub edi, eax
.np:
    mov esi, ebp
    push rdx
    push rdi
    call draw_glyph
    pop rdi
    pop rdx
    cmp dword [g_bold], 0
    je .nb
    inc edi
    mov esi, ebp
    push rdx
    call draw_glyph
    pop rdx
.nb:
    mov eax, [g_scale]
    shl eax, 3
    cmp dword [g_prop], 0
    je .adv
    movzx eax, byte [adv + rdx]
    test eax, eax
    jnz .a2
    mov eax, 8
.a2:
    imul eax, [g_scale]
.adv:
    add ebx, eax
    jmp .l
.out:
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; font_load: rdi = percorso di un font 8x16 (4096 byte) -> eax = 1 se caricato (e avanzamenti calcolati)
font_load:
    xor esi, esi
    SYS 2
    test eax, eax
    js .no
    mov edi, eax
    push rax
    lea rsi, [font]
    mov edx, 4096
    SYS 0
    pop rdi
    push rax
    SYS 3
    pop rax
    cmp eax, 4096
    jne .no
    call font_adv_init
    mov eax, 1
    ret
.no:
    xor eax, eax
    ret

; font_adv_init: ricava da ogni glifo 8x16 l'avanzamento (ingombro a destra + 2 px, da 3 a 8)
font_adv_init:
    xor ecx, ecx
.c:
    cmp ecx, 256
    jae .d
    lea rsi, [font]
    mov edx, ecx
    shl edx, 4
    add rsi, rdx
    xor eax, eax
    xor edx, edx
.r:
    or al, [rsi + rdx]
    inc edx
    cmp edx, 16
    jb .r
    test al, al
    jz .blank
    bsr edx, eax                ; bit piu' alto = colonna piu' a sinistra (7 - colonna)
    neg edx
    add edx, 7
    mov [lbear + rcx], dl
    bsf eax, eax
    neg eax
    add eax, 7                  ; colonna piu' a destra
    sub eax, edx
    add eax, 2                  ; larghezza dell'inchiostro + 1 px di spazio
    cmp eax, 3
    jae .s
    mov eax, 3
    jmp .s
.blank:
    mov byte [lbear + rcx], 0
    mov eax, 4
.s:
    mov [adv + rcx], al
    inc ecx
    jmp .c
.d:
    ret

; adv_char: rsi = testo, rdx = fine -> eax = avanzamento in px a scala 1, rsi avanzato di un carattere (8 se il font non e' caricato)
adv_char:
    call utf8_next
    call uni_cp
    movzx eax, byte [adv + rax]
    test eax, eax
    jnz .r
    mov eax, 8
.r:
    ret

; text_at: rsi = stringa C, edi = x, r9d = y (scala 1, colore e grassetto dai globali)
text_c:
    push rsi
    push rdi
    mov rdi, rsi
    call cstr_len
    mov rdx, rax
    pop rdi
    pop rsi
    jmp draw_text

view_h:                         ; -> eax altezza della pagina visibile
    mov eax, [win_h]
    sub eax, TOOL_H
    ret

clamp_scroll:
    call view_h
    mov ecx, [page_h]
    sub ecx, eax
    jns .m
    xor ecx, ecx
.m:
    mov eax, [scroll]
    cmp eax, ecx
    jle .n
    mov eax, ecx
.n:
    test eax, eax
    jns .s
    xor eax, eax
.s:
    mov [scroll], eax
    ret

; ui_shot: rdi = lista di disegno, esi = larghezza, edx = altezza della pagina -> scrive su stdout larghezza, altezza (dword) e i pixel
global ui_shot
ui_shot:
    mov [items], rdi
    mov [win_w], esi
    add edx, TOOL_H
    mov [win_h], edx
    mov dword [scroll], 0
    imul edx, esi
    shl edx, 2
    mov [pix_size], edx
    xor edi, edi
    mov esi, edx
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    SYS 9
    mov [pix], rax
    call draw_all
    sub rsp, 16
    mov eax, [win_w]
    mov [rsp], eax
    mov eax, [win_h]
    mov [rsp + 4], eax
    mov edi, 1
    mov rsi, rsp
    mov edx, 8
    SYS 1
    add rsp, 16
    mov r8d, [pix_size]
    mov rsi, [pix]
.w:
    test r8d, r8d
    jle .d
    mov edi, 1
    mov edx, r8d
    cmp edx, 65536
    jbe .w1
    mov edx, 65536
.w1:
    push rsi
    push r8
    push rdx
    SYS 1
    pop rdx
    pop r8
    pop rsi
    test rax, rax
    jle .d
    add rsi, rax
    sub r8d, eax
    jmp .w
.d:
    ret

draw_all:
    push rbx
    push r12
    push r13
    mov dword [clip_y0], TOOL_H
    mov eax, [win_h]
    mov [clip_y1], eax
    xor edi, edi
    mov esi, TOOL_H
    mov edx, [win_w]
    mov ecx, [win_h]
    sub ecx, TOOL_H
    mov r8d, [page_bg]
    call fill_rect
    mov rbx, [items]
    mov r12d, [scroll]
.item:
    test rbx, rbx
    jz .bar
    mov r13d, [rbx + I_Y]
    sub r13d, r12d
    add r13d, TOOL_H            ; y sullo schermo
    mov eax, r13d
    add eax, [rbx + I_H]
    cmp eax, TOOL_H
    jle .next
    cmp r13d, [win_h]
    jge .next
    mov eax, [rbx + I_TYPE]
    cmp eax, IT_RECT
    je .rect
    cmp eax, IT_BORDER
    je .border
    cmp eax, IT_IMAGE
    je .image
    ; testo
    mov eax, [rbx + I_BG]
    cmp eax, NOCOLOR
    je .t1
    mov edi, [rbx + I_X]
    mov esi, r13d
    mov edx, [rbx + I_W]
    mov ecx, [rbx + I_H]
    mov r8d, eax
    call fill_rect
.t1:
    mov eax, [rbx + I_FLAGS]
    mov ecx, eax
    shr ecx, 8
    and ecx, 0xFF
    jnz .t2
    mov ecx, 1
.t2:
    mov [g_scale], ecx
    mov edx, eax
    and edx, 1
    mov [g_bold], edx
    mov edx, eax
    and edx, 0x80               ; bit 7 = a passo fisso (pre, campi)
    xor edx, 0x80
    shr edx, 7
    mov [g_prop], edx
    mov edx, [rbx + I_COLOR]
    mov [g_color], edx
    push rax
    mov rsi, [rbx + I_TEXT]
    mov rdx, [rbx + I_TLEN]
    mov edi, [rbx + I_X]
    mov r9d, r13d
    call draw_text
    mov dword [g_prop], 0
    pop rax
    test al, 4
    jz .next
    mov edi, [rbx + I_X]
    mov esi, r13d
    add esi, [rbx + I_H]
    dec esi
    mov edx, [rbx + I_W]
    mov ecx, 1
    mov r8d, [rbx + I_COLOR]
    call fill_rect
    jmp .next
.rect:
    mov edi, [rbx + I_X]
    mov esi, r13d
    mov edx, [rbx + I_W]
    mov ecx, [rbx + I_H]
    mov r8d, [rbx + I_COLOR]
    call fill_rect
    jmp .next
.image:
    mov edi, r13d
    call draw_image
    jmp .next

.border:
    mov r8d, [rbx + I_COLOR]
    mov eax, [rbx + I_FLAGS]    ; spessore
    mov edi, [rbx + I_X]
    mov esi, r13d
    mov edx, [rbx + I_W]
    mov ecx, eax
    push rax
    call fill_rect              ; alto
    pop rax
    mov edi, [rbx + I_X]
    mov esi, r13d
    add esi, [rbx + I_H]
    sub esi, eax
    mov edx, [rbx + I_W]
    mov ecx, eax
    mov r8d, [rbx + I_COLOR]
    push rax
    call fill_rect              ; basso
    pop rax
    mov edi, [rbx + I_X]
    mov esi, r13d
    mov edx, eax
    mov ecx, [rbx + I_H]
    mov r8d, [rbx + I_COLOR]
    push rax
    call fill_rect              ; sinistra
    pop rax
    mov edi, [rbx + I_X]
    add edi, [rbx + I_W]
    sub edi, eax
    mov esi, r13d
    mov edx, eax
    mov ecx, [rbx + I_H]
    mov r8d, [rbx + I_COLOR]
    call fill_rect              ; destra
.next:
    mov rbx, [rbx + I_NEXT]
    jmp .item
.bar:
    call draw_focus
    call draw_scrollbar
    call draw_toolbar
    pop r13
    pop r12
    pop rbx
    ret

; draw_focus: bordo e cursore del campo che ha il fuoco
draw_focus:
    mov rax, [focus_node]
    test rax, rax
    jz .ret
    push rbx
    push r12
    push r13
    mov rbx, [items]
    xor r12d, r12d              ; cornice
    xor r13d, r13d              ; testo
.l:
    test rbx, rbx
    jz .d
    cmp [rbx + I_NODE], rax
    jne .n
    cmp dword [rbx + I_TYPE], IT_BORDER
    jne .t
    test r12, r12
    cmovz r12, rbx
    jmp .n
.t:
    cmp dword [rbx + I_TYPE], IT_TEXT
    jne .n
    test r13, r13
    cmovz r13, rbx
.n:
    mov rbx, [rbx + I_NEXT]
    jmp .l
.d:
    test r12, r12
    jz .out
    mov r8d, [r12 + I_Y]
    sub r8d, [scroll]
    add r8d, TOOL_H             ; y della cornice sullo schermo
    ; bordo a 2 pixel
    mov edi, [r12 + I_X]
    mov esi, r8d
    mov edx, [r12 + I_W]
    mov ecx, 2
    push r8
    mov r8d, 0x2060D0
    call fill_rect
    pop r8
    mov edi, [r12 + I_X]
    mov esi, r8d
    add esi, [r12 + I_H]
    sub esi, 2
    mov edx, [r12 + I_W]
    mov ecx, 2
    push r8
    mov r8d, 0x2060D0
    call fill_rect
    pop r8
    mov edi, [r12 + I_X]
    mov esi, r8d
    mov edx, 2
    mov ecx, [r12 + I_H]
    push r8
    mov r8d, 0x2060D0
    call fill_rect
    pop r8
    mov edi, [r12 + I_X]
    add edi, [r12 + I_W]
    sub edi, 2
    mov esi, r8d
    mov edx, 2
    mov ecx, [r12 + I_H]
    push r8
    mov r8d, 0x2060D0
    call fill_rect
    pop r8
    ; cursore
    mov edi, [r12 + I_X]
    add edi, 4
    test r13, r13
    jz .cx
    mov edi, [r13 + I_X]
.cx:
    mov eax, [focus_col]
    shl eax, 3
    add edi, eax
    mov eax, [focus_line]
    test eax, eax
    js .one
    shl eax, 4
    lea esi, [r8 + rax + 3]
    jmp .cy
.one:
    mov esi, [r12 + I_H]
    sub esi, 16
    shr esi, 1
    add esi, r8d
.cy:
    mov edx, 1
    mov ecx, 16
    mov r8d, 0
    call fill_rect
.out:
    pop r13
    pop r12
    pop rbx
.ret:
    ret

draw_scrollbar:
    call view_h
    mov ecx, [page_h]
    cmp ecx, eax
    jle .ret
    mov edi, [win_w]
    sub edi, SB_W
    mov esi, TOOL_H
    mov edx, SB_W
    mov ecx, eax
    mov r8d, 0xE8E8E8
    push rax
    call fill_rect
    pop rax
    ; pollice: altezza = vista * vista / pagina (almeno 20)
    mov r9d, eax
    imul eax, r9d
    xor edx, edx
    div dword [page_h]
    cmp eax, 20
    jge .t1
    mov eax, 20
.t1:
    mov r10d, eax               ; altezza del pollice
    mov ecx, [page_h]
    sub ecx, r9d                ; scorrimento massimo
    mov eax, r9d
    sub eax, r10d
    imul eax, [scroll]
    xor edx, edx
    div ecx
    add eax, TOOL_H
    mov esi, eax
    mov edi, [win_w]
    sub edi, SB_W
    add edi, 1
    mov edx, SB_W - 2
    mov ecx, r10d
    mov r8d, 0x909090
    call fill_rect
.ret:
    ret

draw_toolbar:
    mov dword [clip_y0], 0
    xor edi, edi
    xor esi, esi
    mov edx, [win_w]
    mov ecx, TOOL_H
    mov r8d, 0xD8D8D8
    call fill_rect
    mov dword [g_scale], 1
    mov dword [g_bold], 0
    mov dword [g_color], 0x000000
    ; pulsanti
    mov edi, 4
    mov esi, 4
    mov edx, 24
    mov ecx, 24
    mov r8d, 0xF0F0F0
    call fill_rect
    mov edi, 32
    mov esi, 4
    mov edx, 24
    mov ecx, 24
    mov r8d, 0xF0F0F0
    call fill_rect
    mov rsi, s_back
    mov edi, 12
    mov r9d, 8
    call text_c
    mov rsi, s_reload
    mov edi, 40
    mov r9d, 8
    call text_c
    ; indirizzo
    mov edi, 64
    mov esi, 4
    mov edx, [win_w]
    sub edx, 68
    mov ecx, 24
    mov r8d, 0x808080
    cmp byte [focus_addr], 0
    je .b
    mov r8d, 0x2060D0
.b:
    call fill_rect
    mov edi, 65
    mov esi, 5
    mov edx, [win_w]
    sub edx, 70
    mov ecx, 22
    mov r8d, 0xFFFFFF
    call fill_rect
    ; testo: se e' piu' lungo dello spazio si vede la fine
    mov edx, [win_w]
    sub edx, 84
    shr edx, 3                  ; caratteri che ci stanno
    lea rsi, [addr]
    mov ecx, [addr_len]
    mov eax, ecx
    sub eax, edx
    jle .full
    add rsi, rax
    mov ecx, edx
.full:
    mov edi, 69
    mov r9d, 8
    mov rdx, rcx
    call draw_text
    cmp byte [focus_addr], 0
    je .hover
    mov edi, [addr_len]
    mov edx, [win_w]
    sub edx, 84
    shr edx, 3
    cmp edi, edx
    cmovg edi, edx
    shl edi, 3
    add edi, 69
    mov esi, 7
    mov edx, 1
    mov ecx, 18
    xor r8d, r8d
    call fill_rect
.hover:
    cmp qword [hover_node], 0
    je .ret
    mov eax, [win_h]
    sub eax, 16
    mov [clip_y1], eax
    mov dword [clip_y0], 0
    mov dword [clip_y1], 100000
    xor edi, edi
    mov esi, [win_h]
    sub esi, 16
    mov edx, [win_w]
    mov ecx, 16
    mov r8d, 0xEEEEEE
    call fill_rect
    lea rsi, [hover_url]
    mov edi, 4
    mov r9d, [win_h]
    sub r9d, 16
    call text_c
.ret:
    ret

redraw:
    cmp byte [frame_mode], 0    ; iframe: si disegna nella memoria condivisa col padre
    je .wl
    cmp byte [dirty], 0
    je .ret
    mov byte [dirty], 0
    call draw_all
    jmp fr_present
.wl:
    cmp byte [configured], 0
    je .ret
    cmp byte [waiting], 0
    jne .ret
    cmp byte [dirty], 0
    je .ret
    mov byte [dirty], 0
    call draw_all
    mov edi, SURFACE
    mov esi, 3
    call wl_req
    mov edi, FRAME
    call wl_put
    call wl_end
    mov edi, SURFACE
    mov esi, 1
    call wl_req
    mov edi, [buffer_id]
    call wl_put
    xor edi, edi
    call wl_put
    xor edi, edi
    call wl_put
    call wl_end
    mov edi, SURFACE
    mov esi, 2
    call wl_req
    xor edi, edi
    call wl_put
    xor edi, edi
    call wl_put
    mov edi, [win_w]
    call wl_put
    mov edi, [win_h]
    call wl_put
    call wl_end
    mov edi, SURFACE
    mov esi, 6
    call wl_req
    call wl_end
    mov byte [waiting], 1
.ret:
    ret

; ============================================================================
;  Pagina
; ============================================================================
relayout:
    cmp qword [root], 0
    je .ret
    mov rdi, [root]
    mov esi, [win_w]
    sub esi, SB_W
    call page_layout
    mov [items], rax
    call clamp_scroll
.ret:
    ret

; find_tag: rdi = nodo, esi = tag -> rax = primo elemento con quel tag (0 se non c'e')
find_tag:
    push rbx
    push r12
    mov rbx, rdi
    mov r12d, esi
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    jne .k
    cmp [rbx + N_TAG], r12d
    je .found
.k:
    mov rbx, [rbx + N_FIRST]
.l:
    test rbx, rbx
    jz .no
    mov rdi, rbx
    mov esi, r12d
    call find_tag
    test rax, rax
    jnz .out
    mov rbx, [rbx + N_NEXT]
    jmp .l
.found:
    mov rax, rbx
    jmp .out
.no:
    xor eax, eax
.out:
    pop r12
    pop rbx
    ret

set_title:
    push rbx
    lea rdi, [title_buf]
    xor eax, eax
    mov rbx, [root]
    test rbx, rbx
    jz .url
    mov rdi, rbx
    mov esi, T_TITLE
    call find_tag
    test rax, rax
    jz .url
    mov rax, [rax + N_FIRST]
    test rax, rax
    jz .url
    mov rsi, [rax + N_TEXT]
    mov rdx, [rax + N_TLEN]
    cmp rdx, 190
    jbe .c
    mov edx, 190
.c:
    lea rdi, [title_buf]
.cp:
    test rdx, rdx
    jz .suf
    mov al, [rsi]
    cmp al, ' '
    jae .ok
    mov al, ' '
.ok:
    mov [rdi], al
    inc rsi
    inc rdi
    dec rdx
    jmp .cp
.url:
    lea rdi, [title_buf]
    lea rsi, [cur_url]
    call copy_cstr
    jmp .send
.suf:
    mov byte [rdi], 0
    lea rdi, [rdi]
    mov rsi, s_suffix
    call copy_cstr
.send:
    mov edi, TOP
    mov esi, 2
    call wl_req
    lea rsi, [title_buf]
    call wl_puts
    call wl_end
    pop rbx
    ret

; navigate: rdi = indirizzo completo (stringa C), esi = 1 se va ricordata la pagina attuale
navigate:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12d, esi
    cmp r12d, 2                 ; 2 = iframe appena avviato: il referente e' gia' quello del padre
    je .load
    xor edi, edi                ; Referer: la pagina da cui si parte (link, script), non l'indirizzo scritto a mano
    test r12d, r12d
    jz .nref
    lea rdi, [cur_url]
.nref:
    call set_referrer
    test r12d, r12d
    jz .load
    cmp byte [cur_url], 0
    je .load
    mov eax, [hist_n]
    cmp eax, HIST_MAX
    jb .push
    lea rdi, [hist]             ; troppo piena: via la piu' vecchia
    lea rsi, [hist + URL_MAX]
    mov ecx, (HIST_MAX - 1) * URL_MAX
    rep movsb
    mov eax, HIST_MAX - 1
.push:
    imul edi, eax, URL_MAX
    lea rdi, [hist + rdi]
    lea rsi, [cur_url]
    call copy_cstr
    inc dword [hist_n]
.load:
    lea rdi, [cur_url]          ; l'indirizzo diventa quello attuale (se non e' gia' lui)
    cmp rdi, rbx
    je .got
    mov rsi, rbx
    call copy_cstr
.got:
    call frames_reset
    call page_reset
    call css_reset
    call img_reset
    call nav_post_arm           ; modulo inviato con POST: metodo e corpo per questa richiesta
    lea rdi, [cur_url]
    call fetch
    xor ecx, ecx
    mov [req_method], rcx
    mov [req_headers], rcx
    mov [req_body], rcx
    mov [req_blen], rcx
    test rax, rax
    jnz .parse
    lea rdi, [cur_url]
    call cstr_len
    lea rdi, [rax + 1024]
    call palloc
    mov r13, rax
    mov rdi, rax
    mov rsi, err_page
    call copy_cstr
    lea rsi, [cur_url]
    call copy_cstr
    mov rsi, [net_msg]
    test rsi, rsi
    jz .nomsg
    push rsi
    mov rsi, err_mid
    call copy_cstr
    pop rsi
    call copy_cstr
.nomsg:
    mov rsi, err_tail
    call copy_cstr
    mov rax, r13
    mov rdx, rdi
    sub rdx, r13
.parse:
    mov rsi, [final_url]        ; dopo i reindirizzamenti l'indirizzo e' un altro
    test rsi, rsi
    jz .noredir
    push rax
    push rdx
    lea rdi, [cur_url]
    call copy_cstr
    pop rdx
    pop rax
.noredir:
    push rax
    push rdx
    call page_referrer
    pop rdx
    pop rax
    mov rsi, rax
    xor edi, edi
    call html_parse
    mov [root], rax
    mov [dom_root], rax
    mov ecx, [win_w]            ; media query: l'area della pagina
    sub ecx, SB_W
    mov [view_w], ecx
    mov ecx, [win_h]
    sub ecx, TOOL_H
    mov [media_h], ecx
    call media_reset            ; i suoni della pagina di prima si fermano
    mov rdi, [root]             ; fogli, script e immagini in parallelo
    call pf_page
    mov rdi, [root]
    call css_collect
    call js_page_init           ; il mondo JavaScript della pagina, poi gli script
    call js_lib_init
    call js_dom_init
    mov rdi, [root]
    call dom_run_scripts
    call dom_fire_load
    mov byte [dom_dirty], 0
    mov dword [scroll], 0
    mov qword [hover_node], 0
    call set_title
    call relayout
    lea rsi, [cur_url]
    call addr_from_cur
    mov byte [dirty], 1
    pop r13
    pop r12
    pop rbx
    ret

addr_from_cur:
    lea rdi, [addr]
    lea rsi, [cur_url]
    call copy_cstr
    lea rax, [addr]
    sub rdi, rax
    mov [addr_len], edi
    ret

go_back:
    mov eax, [hist_n]
    test eax, eax
    jz .ret
    dec eax
    mov [hist_n], eax
    imul edi, eax, URL_MAX
    lea rdi, [hist + rdi]
    xor esi, esi
    jmp navigate
.ret:
    ret

; open_typed: l'indirizzo scritto nella barra
open_typed:
    mov eax, [addr_len]
    lea rsi, [addr]
    mov byte [rsi + rax], 0
    xor ecx, ecx                ; primo segmento: c'e' un punto? c'e' ':'?
    xor r8d, r8d                ; punto
    xor r9d, r9d                ; due punti
.s:
    mov dl, [rsi + rcx]
    test dl, dl
    jz .end
    cmp dl, '/'
    je .end
    cmp dl, '.'
    jne .c
    mov r8d, 1
.c:
    cmp dl, ':'
    jne .n
    mov r9d, 1
.n:
    inc ecx
    jmp .s
.end:
    cmp byte [rsi], '/'
    je .rel
    test r9d, r9d
    jnz .rel
    test r8d, r8d
    jz .rel
    ; "nome.estensione": htm/html/txt sono file, il resto e' un sito
    mov ecx, eax
    cmp ecx, 4
    jb .site
    mov edx, [rsi + rcx - 4]
    or edx, 0x20202020
    cmp edx, '.htm'
    je .rel
    cmp edx, '.txt'
    je .rel
    cmp ecx, 5
    jb .site
    mov edx, [rsi + rcx - 4]
    or edx, 0x20202020
    cmp edx, 'html'
    jne .site
    cmp byte [rsi + rcx - 5], '.'
    je .rel
.site:
    lea rdi, [tmp_url]
    push rsi
    mov rsi, s_http
    call copy_cstr
    pop rsi
    call copy_cstr
    jmp .go
.rel:
    lea rdi, [tmp_url]
    lea rsi, [cur_url]
    lea rdx, [addr]
    mov ecx, [addr_len]
    call url_resolve
.go:
    lea rdi, [tmp_url]
    mov esi, 1
    jmp navigate

; link_at: edi = x, esi = y nella pagina -> rax = elemento <a href> sotto il punto (0 se nessuno)
link_at:
    push rbx
    push r12
    xor r12d, r12d              ; ultimo trovato
    mov rbx, [items]
.l:
    test rbx, rbx
    jz .end
    cmp edi, [rbx + I_X]
    jl .n
    mov eax, [rbx + I_X]
    add eax, [rbx + I_W]
    cmp edi, eax
    jge .n
    cmp esi, [rbx + I_Y]
    jl .n
    mov eax, [rbx + I_Y]
    add eax, [rbx + I_H]
    cmp esi, eax
    jge .n
    mov rax, [rbx + I_NODE]
    xor r12d, r12d
.up:
    test rax, rax
    jz .n
    cmp dword [rax + N_TYPE], NT_ELEMENT
    jne .u
    cmp dword [rax + N_TAG], T_A
    jne .u
    push rax
    push rdi
    push rsi
    mov rdi, rax
    mov rsi, a_href
    call get_attr
    pop rsi
    pop rdi
    pop rcx
    test rax, rax
    jz .u2
    mov r12, rcx
    jmp .n
.u2:
    mov rax, rcx
.u:
    mov rax, [rax + N_PARENT]
    jmp .up
.n:
    mov rbx, [rbx + I_NEXT]
    jmp .l
.end:
    mov rax, r12
    pop r12
    pop rbx
    ret

pointer_moved:
    cmp byte [drag], 0
    jne .drag
    call frame_ptr              ; sopra un iframe: lo gestisce il figlio
    test eax, eax
    jnz .ret
    jmp .hover
.drag:
    mov edi, [ptr_y]
    jmp set_scroll_from_y
.hover:
    mov eax, [ptr_y]
    cmp eax, TOOL_H
    jl .none
    mov edi, [ptr_x]
    mov esi, eax
    sub esi, TOOL_H
    add esi, [scroll]
    call link_at
    cmp rax, [hover_node]
    je .ret
    mov [hover_node], rax
    mov byte [dirty], 1
    test rax, rax
    jz .ret
    mov rdi, rax
    call resolve_link_to_hover
    ret
.none:
    cmp qword [hover_node], 0
    je .ret
    mov qword [hover_node], 0
    mov byte [dirty], 1
.ret:
    ret

; resolve_link_to_hover: rdi = <a>: hover_url = indirizzo completo
resolve_link_to_hover:
    mov rsi, a_href
    call get_attr
    mov rcx, rdx
    mov rdx, rax
    lea rdi, [hover_url]
    lea rsi, [cur_url]
    call url_resolve
    ret

set_scroll_from_y:              ; edi = y del mouse: pollice centrato su quel punto
    call view_h
    mov r8d, eax
    mov eax, edi
    sub eax, TOOL_H
    imul eax, [page_h]
    xor edx, edx
    test r8d, r8d
    jz .ret
    div r8d
    mov ecx, r8d
    shr ecx, 1
    sub eax, ecx
    mov [scroll], eax
    call clamp_scroll
    mov byte [dirty], 1
.ret:
    ret

pointer_down:
    mov eax, [ptr_y]
    cmp eax, TOOL_H
    jge .page
    mov ecx, [ptr_x]
    cmp ecx, 64
    jge .addr
    cmp ecx, 28
    jl .back
    cmp ecx, 32
    jl .ret
    cmp ecx, 56
    jge .ret
    jmp reload
.back:
    cmp ecx, 4
    jl .ret
    jmp go_back
.addr:
    cmp byte [focus_addr], 0
    jne .ret
    mov byte [focus_addr], 1
    mov byte [addr_fresh], 1
    mov byte [dirty], 1
.ret:
    ret
.page:
    cmp byte [focus_addr], 0
    je .nofocus
    mov byte [focus_addr], 0
    call addr_from_cur
    mov byte [dirty], 1
.nofocus:
    call frame_click            ; dentro un iframe: al figlio
    test eax, eax
    jnz .ret
    mov edi, [ptr_x]
    mov eax, [win_w]
    sub eax, SB_W
    cmp edi, eax
    jl .click
    call view_h
    cmp [page_h], eax
    jle .ret
    mov byte [drag], 1
    mov edi, [ptr_y]
    jmp set_scroll_from_y
.click:
    mov edi, [ptr_x]
    mov esi, [ptr_y]
    sub esi, TOOL_H
    add esi, [scroll]
    call node_at
    test rax, rax
    jz .nojs
    mov rdi, rax
    mov esi, [ptr_x]
    mov edx, [ptr_y]
    sub edx, TOOL_H
    add edx, [scroll]
    call dom_click
    test eax, eax
    jnz .ret
.nojs:
    mov edi, [ptr_x]
    mov esi, [ptr_y]
    sub esi, TOOL_H
    add esi, [scroll]
    call link_at
    test rax, rax
    jz .ret
    mov rdi, rax
    mov rsi, a_href
    call get_attr
    mov rcx, rdx
    mov rdx, rax
    lea rdi, [tmp_url]
    lea rsi, [cur_url]
    call url_resolve
    lea rdi, [tmp_url]
    mov esi, 1
    jmp navigate

; after_js: dopo script, timer ed eventi: navigazioni richieste e pagina cambiata
after_js:
    cmp byte [media_redraw], 0  ; un video ha un fotogramma nuovo: solo ridisegno
    je .nr
    mov byte [media_redraw], 0
    mov byte [dirty], 1
.nr:
    call nav_pending
    cmp eax, 1
    je .nav
    cmp eax, 2
    je .back
    cmp byte [dom_dirty], 0
    je .r
    mov byte [dom_dirty], 0
    call relayout
    mov byte [dirty], 1
.r:
    ret
.nav:
    lea rdi, [pending_nav]
    mov esi, 1
    call navigate
    mov byte [dom_dirty], 0
    ret
.back:
    call go_back
    mov byte [dom_dirty], 0
    ret

; node_at: edi = x, esi = y nella pagina -> rax = elemento piu' in alto sotto il punto (0 se nessuno)
node_at:
    xor eax, eax
    mov rcx, [items]
.l:
    test rcx, rcx
    jz .end
    cmp edi, [rcx + I_X]
    jl .n
    mov edx, [rcx + I_X]
    add edx, [rcx + I_W]
    cmp edi, edx
    jge .n
    cmp esi, [rcx + I_Y]
    jl .n
    mov edx, [rcx + I_Y]
    add edx, [rcx + I_H]
    cmp esi, edx
    jge .n
    mov rdx, [rcx + I_NODE]
    test rdx, rdx
    jz .n
    mov rax, rdx
.n:
    mov rcx, [rcx + I_NEXT]
    jmp .l
.end:
    test rax, rax
    jz .r
    cmp dword [rax + N_TYPE], NT_ELEMENT
    je .r
    mov rax, [rax + N_PARENT]
.r:
    ret

reload:
    lea rdi, [tmp_url]
    lea rsi, [cur_url]
    call copy_cstr
    lea rdi, [tmp_url]
    xor esi, esi
    jmp navigate

; ============================================================================
;  Tastiera
; ============================================================================
; key_cp: edi = codice -> eax = carattere Unicode che produce (0 se nessuno o se c'e' Ctrl)
key_cp:
    xor eax, eax
    cmp edi, 128
    jae .r
    mov eax, [mods]
    test al, 4
    jnz .z
    xor ecx, ecx
    test al, 1
    jz .l1
    mov ecx, 1
.l1:
    test al, 0x80
    jz .l2
    or ecx, 2
.l2:
    shl ecx, 7
    add ecx, edi
    movzx eax, word [keytab + rcx*2]
    cmp eax, 32
    jb .z
    cmp eax, 127
    je .z
.r:
    ret
.z:
    xor eax, eax
    ret

; key_up: edi = codice. Inoltra il rilascio alla pagina
key_up:
    push rdi
    xor esi, esi
    call frame_key
    pop rdi
    test eax, eax
    jz .own
    ret
.own:
    cmp byte [focus_addr], 0
    jne .r
    push rdi
    xor esi, esi
    mov edx, [mods]
    mov ecx, 1
    call dom_key
    pop rdi
.r:
    ret

key_press:                      ; edi = codice
    push rdi
    mov esi, 1
    call frame_key              ; l'iframe col fuoco riceve i tasti
    pop rdi
    test eax, eax
    jz .own
    ret
.own:
    mov eax, [mods]
    cmp edi, 38                 ; Ctrl+L
    jne .k1
    test al, 4
    jz .k1
    jmp focus_address
.k1:
    cmp edi, 64                 ; F6
    je focus_address
    cmp edi, 63                 ; F5
    je reload
    cmp edi, 105                ; Alt+freccia sinistra
    jne .k2
    test al, 8
    jz .k2
    jmp go_back
.k2:
    cmp byte [focus_addr], 0
    jne .addr
    push rdi                    ; la pagina vede il tasto prima del defaul (campi di testo, keydown)
    call key_cp
    mov esi, eax
    mov edi, [rsp]
    mov edx, [mods]
    xor ecx, ecx
    call dom_key
    push rax
    call after_js
    pop rax
    pop rdi
    test eax, eax
    jz .k3
    ret
.k3:
    mov ecx, [scroll]
    call view_h
    lea edx, [rax - 32]
    cmp edi, 103
    je .up
    cmp edi, 108
    je .down
    cmp edi, 104
    je .pgup
    cmp edi, 109
    je .pgdn
    cmp edi, 57
    je .space
    cmp edi, 102
    je .home
    cmp edi, 107
    je .end
    cmp edi, 14
    je go_back
    ret
.up:
    sub ecx, 48
    jmp .set
.down:
    add ecx, 48
    jmp .set
.pgup:
    sub ecx, edx
    jmp .set
.pgdn:
    add ecx, edx
    jmp .set
.space:
    test byte [mods], 1
    jz .pgdn
    jmp .pgup
.home:
    xor ecx, ecx
    jmp .set
.end:
    mov ecx, [page_h]
.set:
    mov [scroll], ecx
    call clamp_scroll
    mov byte [dirty], 1
    ret
.addr:
    cmp edi, 1
    je .esc
    cmp edi, 28
    je .enter
    cmp edi, 96
    je .enter
    cmp edi, 14
    je .bs
    cmp edi, 128
    jae .ret
    mov eax, [mods]
    xor ecx, ecx
    test al, 1
    jz .l1
    mov ecx, 1
.l1:
    test al, 0x80
    jz .l2
    or ecx, 2
.l2:
    shl ecx, 7
    add ecx, edi
    movzx eax, word [keytab + rcx*2]
    cmp eax, 32
    jb .ret
    cmp eax, 127
    je .ret
    test byte [mods], 4
    jnz .ret
    cmp byte [addr_fresh], 0
    je .app
    mov dword [addr_len], 0
    mov byte [addr_fresh], 0
.app:
    mov ecx, [addr_len]
    cmp ecx, URL_MAX - 8
    jae .ret
    lea rdx, [addr + rcx]
    cmp eax, 0x80
    jb .a1
    cmp eax, 0x800
    jb .a2
    mov ecx, eax
    shr ecx, 12
    or cl, 0xE0
    mov [rdx], cl
    mov ecx, eax
    shr ecx, 6
    and cl, 63
    or cl, 0x80
    mov [rdx + 1], cl
    and al, 63
    or al, 0x80
    mov [rdx + 2], al
    add dword [addr_len], 3
    jmp .adone
.a2:
    mov ecx, eax
    shr ecx, 6
    or cl, 0xC0
    mov [rdx], cl
    and al, 63
    or al, 0x80
    mov [rdx + 1], al
    add dword [addr_len], 2
    jmp .adone
.a1:
    mov [rdx], al
    inc dword [addr_len]
.adone:
    mov byte [dirty], 1
.ret:
    ret
.bs:
    cmp byte [addr_fresh], 0
    je .bs1
    mov dword [addr_len], 0
    mov byte [addr_fresh], 0
    mov byte [dirty], 1
    ret
.bs1:
    mov ecx, [addr_len]
.bs2:
    test ecx, ecx
    jz .bs3
    dec ecx
    mov al, [addr + rcx]
    and al, 0xC0
    cmp al, 0x80
    je .bs2
.bs3:
    mov [addr_len], ecx
    mov byte [dirty], 1
    ret
.esc:
    mov byte [focus_addr], 0
    call addr_from_cur
    mov byte [dirty], 1
    ret
.enter:
    mov byte [focus_addr], 0
    mov byte [dirty], 1
    jmp open_typed

focus_address:
    mov byte [focus_addr], 1
    mov byte [addr_fresh], 1
    mov byte [dirty], 1
    ret

; ============================================================================
;  Avvio
; ============================================================================
; gui_main: rdi = indirizzo iniziale (stringa C, o 0), rsi = envp
gui_main:
    mov [envp], rsi
    push rdi
    mov dword [win_w], 800
    mov dword [win_h], 600
    mov dword [rep_rate], 25
    mov dword [rep_delay], 600
    mov dword [pool_id], POOL0
    mov byte [running], 1
    mov byte [gui_on], 1
    ; font e tastiera dal kernel
    mov edi, s_font
    xor esi, esi
    SYS 2
    test eax, eax
    js .nofont
    mov edi, eax
    push rax
    lea rsi, [font]
    mov edx, 4096
    SYS 0
    pop rdi
    push rax
    SYS 3
    pop rax
    cmp eax, 4096
    jne .nofont
    call font_adv_init
    call load_keymap
    ; connessione
    mov rbx, [envp]
.env:
    mov rdi, [rbx]
    test rdi, rdi
    jz .notenv
    mov rsi, s_xdg
    mov ecx, 16
.cmp:
    mov al, [rdi]
    cmp al, [rsi]
    jne .nextenv
    inc rdi
    inc rsi
    dec ecx
    jnz .cmp
    jmp .haveenv
.nextenv:
    add rbx, 8
    jmp .env
.notenv:
    mov rdi, s_tmp
.haveenv:
    lea rdx, [sa]
    mov word [rdx], 1
    lea rax, [rdx + 2]
    push rax
    mov rax, rdi
    pop rdi
    mov rsi, rax
    call copy_cstr
    mov rsi, s_wayland
    call copy_cstr
    lea rdx, [sa]
    sub rdi, rdx
    inc rdi
    push rdi
    mov edi, 1
    mov esi, 0x80001            ; AF_UNIX... SOCK_STREAM | SOCK_CLOEXEC
    xor edx, edx
    mov edi, 1
    SYS 41
    test eax, eax
    jns .s1
    DIE 31
.s1:
    mov [wl], eax
    mov edi, eax
    lea rsi, [sa]
    pop rdx
    SYS 42
    test eax, eax
    jz .s2
    neg eax
    mov edi, eax
    SYS 231
.s2:
    mov edi, DISPLAY
    mov esi, 1
    call wl_req
    mov edi, REGISTRY
    call wl_put
    call wl_end
    mov edi, DISPLAY
    xor esi, esi
    call wl_req
    mov edi, SYNC
    call wl_put
    call wl_end
    xor edi, edi
    dec edi
    call wl_flush
.sync:
    cmp byte [sync_done], 0
    jne .bind
    call wl_read
    test eax, eax
    jnz .sync
    DIE 51
    jmp .sync
.bind:
    mov r12d, 3
.b:
    cmp dword [names + r12*4], 0
    jne .nm
    DIE 40
.nm:
    inc r12d
    cmp r12d, 7
    jb .b
    mov r12d, COMPOSITOR
    mov r13, s_compositor
    mov r14d, 4
    call .one
    mov r12d, SHM
    mov r13, s_shm
    mov r14d, 1
    call .one
    mov r12d, WM
    mov r13, s_wm
    mov r14d, 1
    call .one
    mov r12d, SEAT
    mov r13, s_seat
    mov r14d, 5
    call .one
    call make_buffer
    mov edi, COMPOSITOR
    xor esi, esi
    call wl_req
    mov edi, SURFACE
    call wl_put
    call wl_end
    mov edi, WM
    mov esi, 2
    call wl_req
    mov edi, XDG
    call wl_put
    mov edi, SURFACE
    call wl_put
    call wl_end
    mov edi, XDG
    mov esi, 1
    call wl_req
    mov edi, TOP
    call wl_put
    call wl_end
    mov edi, TOP
    mov esi, 3
    call wl_req
    mov rsi, s_appid
    call wl_puts
    call wl_end
    mov edi, SEAT
    mov esi, 1
    call wl_req
    mov edi, KEYBOARD
    call wl_put
    call wl_end
    mov edi, SEAT
    xor esi, esi
    call wl_req
    mov edi, POINTER
    call wl_put
    call wl_end
    mov edi, SURFACE
    mov esi, 6
    call wl_req
    call wl_end
    ; prima pagina
    pop rdi
    test rdi, rdi
    jnz .url
    lea rdi, [tmp_url]
    mov rsi, s_aboutname
    call copy_cstr
    lea rdi, [tmp_url]
    jmp .nav
.url:
    mov rsi, rdi
    lea rdi, [tmp_url]
    call copy_cstr
    lea rdi, [tmp_url]
.nav:
    xor esi, esi
    call navigate
    xor edi, edi
    dec edi
    call wl_flush
.loop:
    call redraw
    xor edi, edi
    dec edi
    call wl_flush
    sub rsp, 8 * (FR_MAX + 1) + 8
    mov eax, [wl]
    mov [rsp], eax
    mov dword [rsp + 4], 1      ; POLLIN
    lea rdi, [rsp + 8]          ; e i socket degli iframe
    call frames_pollfds
    inc eax
    mov [fr_nfds], eax
    mov edx, -1
    cmp dword [rep_key], 0
    je .poll
    call now_ms
    mov rcx, [rep_at]
    sub rcx, rax
    mov edx, 0
    jle .poll
    mov edx, ecx
.poll:
    push rdx
    call timers_delay
    pop rdx
    cmp eax, -1
    je .gopoll
    cmp edx, -1
    je .usetimer
    cmp eax, edx
    jge .gopoll
.usetimer:
    mov edx, eax
.gopoll:
    mov rdi, rsp
    mov esi, [fr_nfds]
    SYS 7
    movzx r12d, word [rsp + 6]
    test eax, eax
    jle .nofr
    lea rdi, [rsp + 8]
    call frames_dispatch
.nofr:
    add rsp, 8 * (FR_MAX + 1) + 8
    cmp dword [rep_key], 0
    je .ev
    call now_ms
    cmp rax, [rep_at]
    jl .ev
    push rax
    mov edi, [rep_key]
    call key_press
    pop rax
    mov ecx, [rep_rate]
    mov r8d, 1000
    xchg eax, r8d
    xor edx, edx
    div ecx
    movsxd rcx, eax
    call now_ms
    add rax, rcx
    mov [rep_at], rax
.ev:
    test r12d, r12d
    jz .chk
    call wl_read
    test eax, eax
    jz .exit
.chk:
    call timers_run
    call after_js
    cmp byte [running], 0
    jne .loop
.exit:
    xor edi, edi
    SYS 231
.nofont:
    mov edi, 2
    mov esi, s_nofont
    mov edx, s_nofont_e - s_nofont
    SYS 1
    mov edi, 1
    SYS 231
; .one: r12d = id, r13 = nome interfaccia, r14d = versione
.one:
    mov edi, REGISTRY
    xor esi, esi
    call wl_req
    mov edi, [names + r12*4]
    call wl_put
    mov rsi, r13
    call wl_puts
    mov edi, r14d
    call wl_put
    mov edi, r12d
    call wl_put
    call wl_end
    ret

section .rodata
s_aboutname: db "about:home", 0


section .text
; draw_image: rbx = elemento IT_IMAGE, edi = y sullo schermo (ridimensiona a I_W x I_H, con alfa)
draw_image:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    sub rsp, 40
    mov r12d, edi               ; y di partenza
    mov r14d, [rbx + I_W]
    mov r15d, [rbx + I_H]
    test r14d, r14d
    jz .ret
    test r15d, r15d
    jz .ret
    mov eax, [rbx + I_COLOR]
    shl rax, 16
    xor edx, edx
    div r14
    mov [rsp], rax              ; passo in x (16.16)
    mov eax, [rbx + I_FLAGS]
    shl rax, 16
    xor edx, edx
    div r15
    mov [rsp + 8], rax          ; passo in y
    mov dword [rsp + 24], 0     ; dy
.row:
    mov ebp, [rsp + 24]
    cmp ebp, r15d
    jae .ret
    lea eax, [r12 + rbp]        ; y sullo schermo
    cmp eax, [clip_y0]
    jl .nextrow
    cmp eax, [clip_y1]
    jge .ret
    mov [rsp + 16], eax
    mov rax, [rsp + 8]
    imul rax, rbp
    shr rax, 16                 ; riga dell'originale
    mov ecx, [rbx + I_TLEN]     ; passo fra le righe (0 = la larghezza)
    test ecx, ecx
    jnz .stride
    mov ecx, [rbx + I_COLOR]
.stride:
    imul rax, rcx
    shl rax, 2
    add rax, [rbx + I_TEXT]
    mov r8, rax                 ; riga di partenza
    mov eax, [rsp + 16]
    imul eax, [win_w]
    shl rax, 2
    add rax, [pix]
    mov r9, rax                 ; riga di destinazione
    xor r13d, r13d              ; dx
.col:
    cmp r13d, r14d
    jae .nextrow
    mov eax, [rbx + I_X]
    add eax, r13d
    js .nextcol
    cmp eax, [win_w]
    jge .nextrow
    mov r10d, eax
    mov rax, [rsp]
    imul rax, r13
    shr rax, 16
    mov edx, [r8 + rax * 4]     ; pixel ARGB
    mov eax, edx
    shr eax, 24
    jz .nextcol
    cmp eax, 255
    je .store
    mov [rsp + 32], eax         ; alfa
    mov r11d, [r9 + r10 * 4]    ; sfondo
    mov esi, 255
    sub esi, eax
    xor edi, edi                ; risultato
    mov ecx, 16
.mix:
    mov eax, edx
    shr eax, cl
    movzx eax, al
    imul eax, [rsp + 32]
    mov ebp, eax
    mov eax, r11d
    shr eax, cl
    movzx eax, al
    imul eax, esi
    add eax, ebp
    add eax, 128
    mov ebp, eax
    shr ebp, 8
    add eax, ebp
    shr eax, 8
    shl eax, cl
    or edi, eax
    sub ecx, 8
    jns .mix
    mov edx, edi
.store:
    mov [r9 + r10 * 4], edx
.nextcol:
    inc r13d
    jmp .col
.nextrow:
    inc dword [rsp + 24]
    jmp .row
.ret:
    add rsp, 40
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

%include "frame.inc"
