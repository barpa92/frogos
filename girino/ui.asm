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
extern html_parse, get_attr, css_reset, css_collect, page_layout_sh, page_layout, page_h, page_bg, items_head
extern js_page_init, js_lib_init, js_dom_init, dom_run_scripts, dom_fire_load, dom_click, dom_key, focus_node, focus_col, focus_line
extern dom_hist_go
extern timers_run, timers_delay, nav_pending, pending_nav, dom_root, dom_dirty, nav_post_arm
extern req_method, req_headers, req_body, req_blen
extern bg_init, bg_reset
extern img_reset, view_w, media_h, pf_page, media_reset, media_redraw
extern fetch, url_resolve, copy_cstr, err_page, err_tail, err_mid, net_msg, final_url
extern env_ptr, read_file, resp_hdr, resp_hlen, anim_find, an_cnt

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

section .rodata
%include "ufont.inc"
TOFU        equ 256 + UF_N      ; riquadro vuoto: caratteri che il font non ha (emoji, CJK...)
ZWG         equ TOFU + 1        ; invisibile e largo 0 (diacritici combinanti, ZWJ, selettori...)
GLYPHS      equ ZWG + 1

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
clip_x0:    resd 1              ; ritaglio orizzontale: solo durante draw_page
section .data
clip_x1:    dd OVF_MAX
section .bss
g_scale:    resd 1
g_color:    resd 1
g_bold:     resd 1
scroll:     resd 1
alignb 8
sync_t0:    resq 1              ; layout_sync: inizio del secondo in corso e ms gia' spesi
sync_ms:    resq 1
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
lbear:      resb GLYPHS         ; colonne vuote a sinistra del glifo (testo proporzionale)
adv:        resb GLYPHS         ; avanzamento di ogni carattere del font (testo proporzionale)
g_prop:     resd 1              ; 1 = draw_text usa gli avanzamenti proporzionali
g_fs:       resd 1              ; corpo in px se non e' un multiplo di 16 (0 = scala intera g_scale)
aa_cw:      resd 1              ; larghezza del glifo ridimensionato
aa_xs:      resb 4 * 160        ; colonna del glifo 8x16 per ogni campione (4 per pixel)
aa_ys:      resb 4 * 256        ; riga del glifo per ogni campione
keytab:     resb 1024
cur_url:    resb URL_MAX
tmp_url:    resb URL_MAX
addr:       resb URL_MAX
hover_url:  resb URL_MAX
title_buf:  resb 256
ev_hook:    resq 1              ; Libellula (pwin.asm)
gui_hook:   resq 1
zbuf:       resq 1              ; pagina disegnata a parte per lo zoom
zbuf_size:  resq 1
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

extern fix_items
section .text
global gui_main, cur_url, win_w, win_h, adv_char, font_adv_init, font_load
; Libellula (posta.asm, il client di posta) usa la stessa finestra e lo stesso disegno
global wl_req, wl_put, wl_end, wl_puts, wl_flush, make_buffer, fill_rect, draw_text, draw_page, link_at, key_cp
global load_keymap, now_ms, wl, pix, pool_id, buffer_id, items, g_color, g_bold, g_scale, g_prop, g_fs, mods
global clip_x0, clip_x1, clip_y0, clip_y1, uni_cp, adv, wl_read, configured, ev_hook, gui_hook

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
    cmp qword [rsp + 56], 16    ; descrittori ricevuti: in coda per gli eventi che li usano
    jb .msgs
    mov rcx, [rsp + 80]
    sub rcx, 16
    shr rcx, 2
    lea r12, [rsp + 96]
.fds:
    test rcx, rcx
    jz .msgs
    mov eax, [rx_n]
    cmp eax, 16
    jae .fclose
    mov edx, [r12]
    mov [rx_fds + rax * 4], edx
    inc dword [rx_n]
    jmp .fn
.fclose:
    push rcx
    mov edi, [r12]
    SYS 3
    pop rcx
.fn:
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
    mov eax, [rx_pos]           ; i descrittori non presi si chiudono
.fc:
    cmp eax, [rx_n]
    jae .fcd
    push rax
    mov edi, [rx_fds + rax * 4]
    SYS 3
    pop rax
    inc eax
    jmp .fc
.fcd:
    mov dword [rx_n], 0
    mov dword [rx_pos], 0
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
    mov rax, [ev_hook]          ; Libellula: i suoi eventi (eax != 0: gestito)
    test rax, rax
    jz .hk
    push rdi
    push rsi
    push rdx
    call rax
    pop rdx
    pop rsi
    pop rdi
    test eax, eax
    jz .hk
    ret
.hk:
    cmp byte [host_mode], 0
    je .h0
    push rdi
    push rsi
    push rdx
    call host_event
    pop rdx
    pop rsi
    pop rdi
.h0:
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
    cmp byte [host_mode], 0
    jne tabs_resize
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
    mov rdx, [rsp]
    mov ecx, [rdx + 4]
    dec ecx
    lea rdi, [rdx + 8]
    mov edx, ecx
    mov rsi, s_ddm
    call str_eq_c
    pop rdx
    test eax, eax
    jz .r
    mov eax, [rdx]
    mov [ddm_name], eax
    ret
.bind:
    pop rdx
    mov eax, [rdx]
    mov [names + r9*4], eax
    ret
.kbd:
    cmp esi, 0
    je .keymap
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
.keymap:
    mov eax, [rx_pos]           ; il suo descrittore non serve (si legge /proc/keymap)
    cmp eax, [rx_n]
    jae load_keymap
    inc dword [rx_pos]
    jmp load_keymap
.key:
    mov eax, [rdx]
    mov [serial], eax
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
    cmp esi, 1
    je .pleave
    cmp esi, 2
    je .pmove
    cmp esi, 3
    je .pbutton
    cmp esi, 4
    je .paxis
    ret
.pleave:
    mov dword [ptr_y], -1
    cmp byte [host_mode], 0
    je pointer_moved
    cmp byte [ptr_in], 0
    je .r
    mov byte [ptr_in], 0
    mov esi, FM_LEAVE
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    jmp tab_cur_send
.paxis:
    cmp dword [rdx + 4], 0      ; solo verticale
    jne .r
    mov eax, [rdx + 8]          ; 10.0 (in 24.8) per scatto
    cdq
    mov ecx, 2560
    idiv ecx
    test eax, eax
    jnz .ax
    mov eax, 1
    cmp dword [rdx + 8], 0
    jg .ax
    mov eax, -1
    cmp dword [rdx + 8], 0
    je .r
.ax:
    mov edi, eax
    cmp byte [host_mode], 0
    jne host_wheel
    jmp wheel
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
    mov eax, [rdx]
    mov [serial], eax
    mov eax, [rdx + 8]
    xor ecx, ecx                ; 272 sinistro, 273 destro, 274 centrale
    cmp eax, 272
    je .pb
    mov ecx, 2
    cmp eax, 273
    je .pb
    mov ecx, 1
    cmp eax, 274
    jne .r
.pb:
    mov esi, [rdx + 12]
    cmp byte [host_mode], 0
    je .pb1
    cmp esi, 0                  ; il pulsante del rilascio e' quello premuto
    je host_button
    mov [btn], ecx
    jmp host_button
.pb1:
    test esi, esi
    jz pointer_up
    mov [btn], ecx
    jmp pointer_down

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
    mov rdi, [keymap_path]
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
    mov eax, [clip_x0]          ; mai negativo
    cmp edi, eax
    jge .x1
    sub eax, edi
    sub edx, eax
    mov edi, [clip_x0]
.x1:
    mov eax, edi
    add eax, edx
    mov r9d, [win_w]
    cmp r9d, [clip_x1]
    cmovg r9d, [clip_x1]
    cmp eax, r9d
    jle .x2
    mov edx, r9d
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

uni_cp:                         ; eax = Unicode -> eax = glifo: 0..255 font del kernel, 256.. ufont.inc,
    cmp eax, 0x80               ; TOFU (riquadro vuoto) o ZWG (invisibile, largo 0). Tocca solo rcx, r8.
    jb .r
    cmp eax, 0x300              ; segni diacritici combinanti, selettori di variante, ZWJ...: niente
    jb .m
    cmp eax, 0x370
    jb .zw
    cmp eax, 0x200B
    jb .m
    cmp eax, 0x2010
    jb .zw
    cmp eax, 0x2060
    je .zw
    cmp eax, 0xFE00
    jb .m
    cmp eax, 0xFE10
    jb .zw
    cmp eax, 0xFEFF
    je .zw
    cmp eax, 0x1F3FB            ; tonalita' della pelle delle emoji
    jb .m
    cmp eax, 0x1F400
    jb .zw
    cmp eax, 0xE0000            ; etichette
    jae .zw
.m:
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
.q:                             ; ricerca binaria tra i glifi in piu'
    cmp eax, 0xFFFF
    ja .tofu
    push r9
    push r10
    xor ecx, ecx
    mov r8d, UF_N
.bs:
    cmp ecx, r8d
    jae .bsno
    lea r9d, [rcx + r8]
    shr r9d, 1
    movzx r10d, word [uf_cp + r9 * 2]
    cmp eax, r10d
    je .hit
    jb .lo
    lea ecx, [r9 + 1]
    jmp .bs
.lo:
    mov r8d, r9d
    jmp .bs
.hit:
    lea eax, [r9 + 256]
    pop r10
    pop r9
    ret
.bsno:
    pop r10
    pop r9
.tofu:
    mov eax, TOFU
    ret
.zw:
    mov eax, ZWG
.r:
    ret

; glyph_ptr: edx = glifo -> rax = i suoi 16 byte (tocca solo rax)
glyph_ptr:
    cmp edx, 256
    jae .x
    mov eax, edx
    shl eax, 4
    lea rax, [font + rax]
    ret
.x:
    lea eax, [rdx - 256]
    shl eax, 4
    lea rax, [uf_glyph + rax]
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
    call glyph_ptr
    mov r14, rax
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
    cmp dword [g_fs], 0
    jne draw_text_aa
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
    cmp eax, ZWG
    je .l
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

; draw_text_aa: come draw_text, ma con un corpo qualunque (g_fs px): ogni glifo 8x16 si ridimensiona
; contando 4x4 campioni per pixel (antialiasing). Il carattere n comincia a x + (avanzamenti*g_fs+8)/16,
; come misura text_px nell'impaginazione.
draw_text_aa:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rsi
    lea r13, [rsi + rdx]
    mov ebx, edi
    mov ebp, r9d
    xor r14d, r14d              ; avanzamenti sommati (a scala 1)
    mov r15d, [g_fs]
    mov eax, r15d               ; tabelle dei campioni: sorgente = (8t + 2k + 1) * 2 / fs
    inc eax
    shr eax, 1
    cmp eax, 160
    jbe .cw
    mov eax, 160
.cw:
    mov [aa_cw], eax
    xor ecx, ecx
.tx:
    mov eax, [aa_cw]
    shl eax, 2
    cmp ecx, eax
    jae .ty0
    lea eax, [rcx * 2 + 1]      ; t*8 + 2k + 1 con t = ecx/4, k = ecx%4
    shl eax, 1
    xor edx, edx
    div r15d
    cmp eax, 255
    jbe .tx1
    mov eax, 255
.tx1:
    mov [aa_xs + rcx], al
    inc ecx
    jmp .tx
.ty0:
    xor ecx, ecx
.ty:
    cmp ecx, 1024
    jae .l
    mov eax, r15d
    shl eax, 2
    cmp ecx, eax
    jae .l
    lea eax, [rcx * 2 + 1]
    shl eax, 1
    xor edx, edx
    div r15d
    cmp eax, 255
    jbe .ty1
    mov eax, 255
.ty1:
    mov [aa_ys + rcx], al
    inc ecx
    jmp .ty
.l:
    cmp r12, r13
    jae .out
    mov rsi, r12
    mov rdx, r13
    call utf8_next
    mov r12, rsi
    call uni_cp
    cmp eax, ZWG
    je .l
    mov edx, eax
    mov eax, r14d
    imul eax, r15d
    add eax, 8
    sar eax, 4
    lea edi, [rbx + rax]
    cmp dword [g_prop], 0
    je .np
    movzx eax, byte [lbear + rdx]
    imul eax, r15d
    add eax, 8
    shr eax, 4
    sub edi, eax
.np:
    mov esi, ebp
    push rdx
    push rdi
    call aa_glyph
    pop rdi
    pop rdx
    cmp dword [g_bold], 0
    je .nb
    inc edi
    mov esi, ebp
    push rdx
    call aa_glyph
    pop rdx
.nb:
    mov eax, 8
    cmp dword [g_prop], 0
    je .adv
    movzx eax, byte [adv + rdx]
    test eax, eax
    jnz .adv
    mov eax, 8
.adv:
    add r14d, eax
    jmp .l
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; aa_glyph: edi = x, esi = y, edx = glifo; corpo g_fs, colore g_color, tabelle aa_xs/aa_ys
aa_glyph:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13d, esi
    mov eax, esi
    add eax, [g_fs]
    cmp eax, [clip_y0]
    jle .out
    cmp esi, [clip_y1]
    jge .out
    call glyph_ptr
    mov r14, rax
    xor ebx, ebx                ; riga di arrivo
.row:
    cmp ebx, [g_fs]
    jae .out
    cmp ebx, 256
    jae .out
    xor ebp, ebp                ; colonna di arrivo
.col:
    cmp ebp, [aa_cw]
    jae .nrow
    xor r15d, r15d              ; campioni accesi
    xor ecx, ecx
.sj:
    movzx eax, byte [aa_ys + rbx * 4 + rcx]
    cmp eax, 16
    jae .nj
    movzx r8d, byte [r14 + rax]
    shl r8d, 24                 ; colonna 0 = bit 31
    xor r9d, r9d
.si:
    movzx eax, byte [aa_xs + rbp * 4 + r9]
    cmp eax, 8
    jae .ni
    bt r8d, 31
    jnc .ni0
.ni0:
    mov r10d, r8d
    xchg eax, ecx
    shl r10d, cl
    xchg eax, ecx
    shr r10d, 31
    add r15d, r10d
.ni:
    inc r9d
    cmp r9d, 4
    jb .si
.nj:
    inc ecx
    cmp ecx, 4
    jb .sj
    test r15d, r15d
    jz .ncol
    imul eax, r15d, 255
    shr eax, 4
    mov r8d, 255
    sub r8d, eax                ; trasparenza: 0 pieno
    mov eax, [g_color]
    shr eax, 24                 ; colore gia' trasparente: si somma
    jz .op
    imul r8d, eax               ; t = 1 - (1-t1)(1-t2) circa
    shr r8d, 8
    add r8d, eax
    cmp r8d, 255
    jbe .op
    mov r8d, 255
.op:
    shl r8d, 24
    mov eax, [g_color]
    and eax, 0xFFFFFF
    or r8d, eax
    lea edi, [r12 + rbp]
    lea esi, [r13 + rbx]
    mov edx, 1
    mov ecx, 1
    call fill_rect
.ncol:
    inc ebp
    jmp .col
.nrow:
    inc ebx
    jmp .row
.out:
    pop r15
    pop r14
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
    cmp ecx, GLYPHS
    jae .d
    mov edx, ecx
    call glyph_ptr
    mov rsi, rax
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
    cmp eax, ZWG
    je .z
    movzx eax, byte [adv + rax]
    test eax, eax
    jnz .r
    mov eax, 8
.r:
    ret
.z:
    xor eax, eax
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

view_h:                         ; -> eax altezza della pagina visibile (unita' della pagina, con lo zoom)
    mov eax, [win_h]
    sub eax, TOOL_H
    cmp dword [zoom], 100
    je .r
    imul eax, eax, 100
    cdq
    idiv dword [zoom]
.r:
    ret

; layout_sync: lo script chiede una misura e il DOM e' cambiato: si impagina subito, come i browser.
; Al massimo SYNC_MS millisecondi ogni secondo: chi alterna scritture e misure riceve quelle di prima.
; Conserva tutti i registri generali
SYNC_MS     equ 300
global layout_sync
layout_sync:
    cmp byte [dom_dirty], 0
    jne .go
    ret
.go:
    push rax
    push rcx
    push rdx
    push rbx
    push rsi
    push rdi
    push rbp
    push r8
    push r9
    push r10
    push r11
    push r12
    push r13
    push r14
    push r15
    call now_ms
    mov r12, rax
    mov rcx, rax
    sub rcx, [sync_t0]
    cmp rcx, 1000
    jb .w
    mov [sync_t0], rax
    mov qword [sync_ms], 0
.w:
    cmp qword [sync_ms], SYNC_MS
    jae .out
    mov byte [dom_dirty], 0
    cmp dword [win_h], 0
    je .run
    call relayout
    mov byte [dirty], 1
    jmp .t
.run:                           ; --run: niente finestra
    mov rdi, [dom_root]
    test rdi, rdi
    jz .out
    mov esi, [view_w]
    call page_layout_sh
.t:
    call now_ms
    sub rax, r12
    add [sync_ms], rax
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop r11
    pop r10
    pop r9
    pop r8
    pop rbp
    pop rdi
    pop rsi
    pop rbx
    pop rdx
    pop rcx
    pop rax
    ret

; scroll_js: lo script ha cambiato [scroll]
global scroll, scroll_js
scroll_js:
    cmp dword [win_h], 0        ; --run: niente finestra, si limita alla pagina
    je .r
    call clamp_scroll
    mov byte [dirty], 1
    ret
.r:
    cmp dword [scroll], 0
    jge .r2
    mov dword [scroll], 0
.r2:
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
global ui_shot, shot_fd
section .data
global keymap_path
keymap_path: dq s_keymap      ; /proc/keymap o $GIRINO_KEYMAP
shot_fd:    dd 1                ; dove scrive --shot (--runshot: la copia di stdout)
section .text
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
    mov edi, [shot_fd]
    mov rsi, rsp
    mov edx, 8
    SYS 1
    add rsp, 16
    mov r8d, [pix_size]
    mov rsi, [pix]
.w:
    test r8d, r8d
    jle .d
    mov edi, [shot_fd]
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
    cmp byte [host_mode], 0     ; la finestra con le schede: linguette e fotogramma della scheda
    jne host_draw
    cmp dword [zoom], 100
    jne .zoomed
    call draw_page
    jmp .chrome
.zoomed:
    call draw_zoomed
.chrome:
    call draw_scrollbar
    call draw_toolbar
    jmp draw_overlays

; draw_zoomed: la pagina disegnata a parte (larghezza dell'impaginazione) e ingrandita sullo schermo
draw_zoomed:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    call zoom_lw
    mov r12d, eax
    call view_h
    mov r13d, eax
    lea eax, [r13 + TOOL_H]
    imul eax, r12d
    shl rax, 2
    cmp rax, [zbuf_size]
    jbe .have
    push rax
    mov rdi, [zbuf]
    test rdi, rdi
    jz .new
    mov rsi, [zbuf_size]
    SYS 11
.new:
    mov rsi, [rsp]
    xor edi, edi
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    SYS 9
    pop rcx
    cmp rax, -4096
    ja .out
    mov [zbuf], rax
    mov [zbuf_size], rcx
.have:
    push qword [pix]
    push qword [win_w]          ; win_w e win_h insieme
    mov rax, [zbuf]
    mov [pix], rax
    mov [win_w], r12d
    lea eax, [r13 + TOOL_H]
    mov [win_h], eax
    call draw_page
    pop qword [win_w]
    pop qword [pix]
    mov dword [clip_y0], TOOL_H
    mov eax, [win_h]
    mov [clip_y1], eax
    mov eax, 100 << 16
    xor edx, edx
    div dword [zoom]
    mov ebp, eax                ; passo (16.16) dallo schermo all'immagine
    xor r14d, r14d              ; riga dello schermo (dalla pagina in giu')
.row:
    mov eax, [win_h]
    sub eax, TOOL_H
    cmp r14d, eax
    jge .out
    mov eax, r14d
    imul rax, rbp
    shr rax, 16
    cmp eax, r13d
    jl .sy
    lea eax, [r13 - 1]
.sy:
    add eax, TOOL_H
    imul eax, r12d
    shl rax, 2
    add rax, [zbuf]
    mov rsi, rax                ; riga di partenza
    lea eax, [r14 + TOOL_H]
    imul eax, [win_w]
    shl rax, 2
    add rax, [pix]
    mov rdi, rax
    mov ecx, [win_w]
    sub ecx, SB_W
    xor r15d, r15d              ; x sullo schermo
    xor r8, r8                  ; x nell'immagine (16.16)
.col:
    cmp r15d, ecx
    jge .nr
    mov rax, r8
    shr rax, 16
    cmp eax, r12d
    jl .sx
    lea eax, [r12 - 1]
.sx:
    mov eax, [rsi + rax * 4]
    mov [rdi + r15 * 4], eax
    add r8, rbp
    inc r15d
    jmp .col
.nr:
    inc r14d
    jmp .row
.out:
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; draw_page: sfondo, elementi della lista di disegno e fuoco (coordinate della finestra, zoom 100)
draw_page:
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
    mov rdi, [items]
    mov esi, [scroll]
    call fix_items              ; fixed: fermi nella finestra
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
    mov eax, [rbx + I_CY0]      ; ritaglio di overflow, in coordinate dello schermo
    sub eax, r12d
    add eax, TOOL_H
    cmp eax, TOOL_H
    jge .cy0
    mov eax, TOOL_H
.cy0:
    mov [clip_y0], eax
    mov eax, [rbx + I_CY1]
    sub eax, r12d
    add eax, TOOL_H
    cmp eax, [win_h]
    jle .cy1
    mov eax, [win_h]
.cy1:
    mov [clip_y1], eax
    cmp eax, [clip_y0]
    jle .next
    mov eax, [rbx + I_CX0]
    xor ecx, ecx
    test eax, eax
    cmovs eax, ecx
    mov [clip_x0], eax
    mov ecx, [rbx + I_CX1]
    mov [clip_x1], ecx
    cmp ecx, eax
    jle .next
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
    call text_marks             ; selezione e ricerca, dietro al testo
    mov eax, [rbx + I_FLAGS]
    mov ecx, eax
    shr ecx, 8
    and ecx, 0xFF
    jnz .t2
    mov ecx, 1
.t2:
    mov [g_scale], ecx
    mov ecx, eax                ; bit 16..23: corpo in px (non multiplo di 16)
    shr ecx, 16
    and ecx, 0xFF
    mov [g_fs], ecx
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
    mov dword [g_fs], 0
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
    mov dword [clip_x0], 0
    mov dword [clip_x1], OVF_MAX
    mov dword [clip_y0], TOOL_H
    mov eax, [win_h]
    mov [clip_y1], eax
    call draw_focus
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
    mov r11d, eax               ; parte visibile (unita' della pagina)
    mov ecx, [page_h]
    cmp ecx, eax
    jle .ret
    push r11
    mov edi, [win_w]
    sub edi, SB_W
    mov esi, TOOL_H
    mov edx, SB_W
    mov ecx, [win_h]
    sub ecx, TOOL_H
    mov r8d, 0xEDEDED
    call fill_rect
    pop r11
    ; pollice: altezza = schermo * vista / pagina (almeno 24)
    mov eax, [win_h]
    sub eax, TOOL_H
    mov r9d, eax                ; altezza della guida
    imul eax, r11d
    xor edx, edx
    div dword [page_h]
    cmp eax, 24
    jge .t1
    mov eax, 24
.t1:
    mov r10d, eax               ; altezza del pollice
    mov ecx, [page_h]
    sub ecx, r11d               ; scorrimento massimo
    mov eax, r9d
    sub eax, r10d
    imul eax, [scroll]
    xor edx, edx
    div ecx
    add eax, TOOL_H
    mov esi, eax
    mov edi, [win_w]
    sub edi, SB_W
    add edi, 2
    mov edx, SB_W - 4
    mov ecx, r10d
    mov r8d, 0xA0A0A0
    cmp byte [drag], 0
    je .c
    mov r8d, 0x707070
.c:
    call fill_rect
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

; mailto_spawn: rdi = "mailto:..." -> libellula in un processo nuovo
mailto_spawn:
    push rbx
    sub rsp, 32
    mov rbx, rdi
    SYS 57
    test eax, eax
    jnz .o
    lea rax, [s_libellula_n]
    mov [rsp], rax
    mov [rsp + 8], rbx
    mov qword [rsp + 16], 0
    lea rdi, [s_selfexe_n]
    mov rsi, rsp
    mov rdx, [envp]
    SYS 59
    mov edi, 127
    SYS 231
.o: add rsp, 32
    pop rbx
    ret
section .rodata
s_libellula_n: db "libellula", 0
s_selfexe_n:   db "/proc/self/exe", 0
section .text

; ============================================================================
;  Pagina
; ============================================================================
relayout:
    cmp qword [root], 0
    je .ret
    call view_h                 ; la finestra puo' essere cambiata: vh, media query, innerHeight
    mov [media_h], eax
    call zoom_lw
    mov [view_w], eax
    mov rdi, [root]
    mov esi, eax
    call page_layout_sh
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
; (2 = iframe appena avviato: il referente e' gia' quello del padre)
navigate:
    mov eax, [rdi]              ; mailto: si apre in Libellula, il client di posta
    or eax, 0x20202020
    cmp eax, 'mail'
    jne .nomail
    movzx eax, word [rdi + 4]
    or eax, 0x2020
    cmp eax, 'to'
    jne .nomail
    cmp byte [rdi + 6], ':'
    jne .nomail
    jmp mailto_spawn
.nomail:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12d, esi
    cmp r12d, 2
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
    lea rdi, [cur_url]          ; la stessa pagina non si ripete nella cronologia
    mov rsi, rbx
    call fr_streq
    test eax, eax
    jnz .load
    mov rdi, [hist_p]
    lea rsi, [hist_n]
    lea rdx, [cur_url]
    call hpush
    mov dword [fwd_n], 0        ; una pagina nuova cancella l'"avanti"
.load:
    lea rdi, [cur_url]          ; l'indirizzo diventa quello attuale (se non e' gia' lui)
    cmp rdi, rbx
    je .got
    mov rsi, rbx
    call copy_cstr
.got:
    mov byte [sel_on], 0
    mov byte [selecting], 0
    mov byte [menu_on], 0
    mov byte [anim], 0
    mov qword [find_item], 0
    mov byte [focus_addr], 0
    mov edi, 1                  ; la scheda mostra il caricamento (e il pulsante di stop)
    call tab_loading
    call frames_reset
    call page_reset
    call css_reset
    call img_reset
    call bg_reset
    call nav_post_arm           ; modulo inviato con POST: metodo e corpo per questa richiesta
    lea rdi, [cur_url]
    call page_fetch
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
    mov rsi, r13
    mov rdx, rdi
    sub rdx, r13
    call show_doc
    jmp .out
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
    cmp byte [tab_mode], 0      ; scheda: file da scaricare e immagini
    je .show
    cmp dword [cur_url], 'http'
    jne .show
    push rax
    push rdx
    call is_download
    mov r13d, eax
    pop rdx
    pop rax
    cmp r13d, 1
    je .download
    cmp r13d, 2
    je .image
.show:
    mov rsi, rax
    call show_doc
    cmp byte [tab_mode], 0      ; nella cronologia su disco (non le pagine interne)
    je .out
    cmp dword [cur_url], 'abou'
    je .out
    lea rdi, [cur_url]
    mov rsi, s_f_hist
    call prof_append
.out:
    pop r13
    pop r12
    pop rbx
    ret
.download:                      ; si salva in Scaricati e lo si dice
    push rax
    push rdx
    lea rdi, [cur_url]
    call dl_name
    pop rdx
    pop rsi
    call dl_write
    call dl_note
    mov rsi, pg_dl_t            ; una pagina col solo avviso
    call pg_begin
    mov rsi, pg_dl_b
    call copy_cstr
    lea rsi, [note_buf]
    push rdi
    lea rdi, [note_buf]
    call cstr_len
    mov rcx, rax
    pop rdi
    call pg_esc
    mov rsi, pg_tail
    call copy_cstr
    jmp .gen
.image:                         ; un'immagine da sola: una pagina che la mostra
    mov rsi, pg_img_t
    call pg_begin
    mov rsi, pg_img_a
    call copy_cstr
    lea rsi, [cur_url]
    push rdi
    lea rdi, [cur_url]
    call cstr_len
    mov rcx, rax
    pop rdi
    call pg_esc
    mov rsi, pg_img_b
    call copy_cstr
.gen:
    mov rsi, rbx
    mov rdx, rdi
    sub rdx, rbx
    call show_doc
    jmp .out

; show_doc: rsi = HTML, rdx = byte -> documento, stili, script, impaginazione, stato della scheda
show_doc:
    push rbx
    push rsi
    push rdx
    call page_referrer
    pop rdx
    pop rsi
    xor edi, edi
    call html_parse
    mov [root], rax
    mov [dom_root], rax
    call zoom_lw                ; media query: l'area della pagina
    mov [view_w], eax
    mov eax, [win_h]
    sub eax, TOOL_H
    imul eax, eax, 100
    cdq
    idiv dword [zoom]
    mov [media_h], eax
    call media_reset            ; i suoni della pagina di prima si fermano
    mov rdi, [root]             ; fogli, script e immagini in parallelo
    call pf_page
    mov rdi, [root]
    call css_collect
    call js_page_init           ; il mondo JavaScript della pagina, poi gli script
    call js_lib_init
    call js_dom_init
    mov byte [dom_dirty], 1     ; non ancora impaginata: le misure lo chiedono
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
    xor edi, edi
    call tab_loading
    call star_check
    call tab_publish
    pop rbx
    ret

; url_same_doc: rdi = indirizzo assoluto (stringa C), esi = modo: 1 pushState (la pagina attuale va nella
; cronologia), 0 replaceState, 2 indietro e 3 avanti dentro lo stesso documento (history.back() dello script).
; Cambia cur_url senza ricaricare e aggiorna la barra.
global url_same_doc
url_same_doc:
    push rbx
    push r12
    mov rbx, rdi
    mov r12d, esi
    cmp r12d, 2
    je .back
    cmp r12d, 3
    je .fwd
    cmp r12d, 4                 ; 4: pile gia' sistemate (indietro/avanti della barra)
    je .cp
    test r12d, r12d
    jz .cp
    cmp byte [cur_url], 0
    je .cp
    lea rdi, [cur_url]
    mov rsi, rbx
    call fr_streq
    test eax, eax
    jnz .cp
    mov rdi, [hist_p]
    lea rsi, [hist_n]
    lea rdx, [cur_url]
    call hpush
    mov dword [fwd_n], 0
    jmp .cp
.back:
    cmp dword [hist_n], 0
    je .cp
    mov rdi, [fwd_p]
    lea rsi, [fwd_n]
    lea rdx, [cur_url]
    call hpush
    mov eax, [hist_n]
    dec eax
    mov [hist_n], eax
    jmp .cp
.fwd:
    cmp dword [fwd_n], 0
    je .cp
    mov rdi, [hist_p]
    lea rsi, [hist_n]
    lea rdx, [cur_url]
    call hpush
    mov eax, [fwd_n]
    dec eax
    mov [fwd_n], eax
.cp:
    lea rdi, [cur_url]
    cmp rdi, rbx
    je .pub
    mov rsi, rbx
    call copy_cstr
.pub:
    cmp byte [focus_addr], 0    ; chi sta scrivendo nella barra non perde il testo
    jne .nf
    call addr_from_cur
.nf:
    call star_check
    call tab_publish
    mov byte [dirty], 1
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
    mov eax, [win_h]
    sub eax, TOOL_H
    mov r8d, eax                ; altezza della guida
    test r8d, r8d
    jz .ret
    mov eax, edi
    sub eax, TOOL_H
    imul eax, [page_h]
    cdq
    idiv r8d
    push rax
    call view_h
    mov ecx, eax
    pop rax
    shr ecx, 1
    sub eax, ecx
    mov [scroll], eax
    call clamp_scroll
    mov byte [anim], 0
    mov byte [dirty], 1
.ret:
    ret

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
    cmp dword [ddm_name], 0     ; appunti
    je .noddm
    mov edi, REGISTRY
    xor esi, esi
    call wl_req
    mov edi, [ddm_name]
    call wl_put
    mov rsi, s_ddm
    call wl_puts
    mov edi, 3
    call wl_put
    mov edi, DDM
    call wl_put
    call wl_end
    mov edi, DDM
    mov esi, 1                  ; get_data_device(id, seat)
    call wl_req
    mov edi, DDEV
    call wl_put
    mov edi, SEAT
    call wl_put
    call wl_end
.noddm:
    mov rax, [gui_hook]         ; Libellula: la sua finestra al posto delle schede
    test rax, rax
    jz .nogh
    pop rdi
    jmp rax
.nogh:
    ; prima scheda
    pop rdi
    test rdi, rdi
    jnz .turl
    mov rdi, s_aboutname
.turl:
    mov rsi, rdi
    mov edx, 1
    jmp host_main
    ; (finestra senza schede: non piu' usata)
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
    cmp eax, [clip_x0]
    jl .nextcol
    cmp eax, [clip_x1]
    jge .nextrow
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
%include "chrome.inc"
%include "tabs.inc"
