; =============================================================================
;  Girino - app.asm: la base comune delle applicazioni (Loto, Raganella)
;
;  Girino e' un solo eseguibile con piu' nomi: main.asm guarda il nome con cui e'
;  stato lanciato (app_tab) e chiama la funzione dell'applicazione. Qui c'e' cio' che
;  le applicazioni hanno in comune:
;   - una finestra Wayland propria (come Stagno: un solo pool grande quanto lo schermo,
;     ridimensionare crea solo un wl_buffer nuovo; si ridisegna al ritmo dei frame callback)
;   - un ciclo degli eventi con richiami (ap_cb_*), un timer (il valore di ap_cb_tick)
;     e un descrittore in piu' da sorvegliare (ap_xfd: un figlio che decodifica)
;   - disegno: rettangoli e testo di girino (fill_rect/draw_text di ui.asm, sul nostro
;     buffer), icone disegnate, pulsanti, cursori, zone cliccabili, immagini scalate
;   - schermata senza finestra (ap_shot: --shot delle applicazioni, per le prove)
;   - elenco dei file di una cartella con certe estensioni, in ordine di nome
;
;  Richiami (0 = nessuno): ap_cb_draw()                     ridisegna tutta la finestra
;                          ap_cb_key(edi = tasto evdev, esi = carattere Unicode o 0)
;                          ap_cb_button(edi = x, esi = y, edx = BTN_*, ecx = 1 premuto)
;                          ap_cb_motion(edi = x, esi = y)
;                          ap_cb_wheel(edi = scatti, positivo = in basso)
;                          ap_cb_tick() -> eax = ms prima del prossimo giro (-1: nessun timer)
;                          ap_cb_xfd()                       ap_xfd e' leggibile
;  Stato: ap_w, ap_h (finestra), ap_ptr_x/y, ap_mods (1 Shift, 4 Ctrl, 8 Alt), ap_btn (sinistro
;  premuto), ap_dbl (l'ultimo clic sinistro e' doppio), ap_full (schermo intero chiesto).
; =============================================================================
bits 64
default rel
%include "g.inc"

extern pix, win_w, win_h, clip_x0, clip_x1, clip_y0, clip_y1, g_color, g_scale, g_prop, g_fs, g_bold
extern fill_rect, draw_text, adv_char, cstr_len, str_eq_c, env_ptr, keymap_path, perm_alloc

W_MAX       equ 1920
H_MAX       equ 1200
POOLSZ      equ W_MAX * H_MAX * 4
ZMAX        equ 96
LMAX        equ 8192            ; file al massimo in un elenco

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
POOL        equ 20
BUF0        equ 21

global ap_open, ap_run, ap_title, ap_fullscreen, ap_dirty, ap_quit, ap_now
global ap_w, ap_h, ap_ptr_x, ap_ptr_y, ap_mods, ap_btn, ap_dbl, ap_full, ap_xfd, ap_running
global ap_cb_draw, ap_cb_key, ap_cb_button, ap_cb_motion, ap_cb_wheel, ap_cb_tick, ap_cb_xfd
global ap_rect, ap_text, ap_textz, ap_textw, ap_maxw, ap_icon, ap_button, ap_slider, ap_tri
global ap_zone_reset, ap_zone_add, ap_zone_hit, ap_zone_fx, ap_disc
global ap_blit, ap_bl_src, ap_bl_sw, ap_bl_sh, ap_bl_x, ap_bl_y, ap_bl_w, ap_bl_h, ap_bl_q, ap_bl_alpha
global ap_fmt_time, ap_fmt_num, ap_shot, ap_clip_all, ap_getenv
global ap_list_dir, ap_files, ap_nfiles, ap_cur, ap_ext_is, ap_basename, ap_shared

section .bss
alignb 8
ap_cb_draw:     resq 1
ap_cb_key:      resq 1
ap_cb_button:   resq 1
ap_cb_motion:   resq 1
ap_cb_wheel:    resq 1
ap_cb_tick:     resq 1
ap_cb_xfd:      resq 1
ap_files:       resq 1          ; elenco: puntatori a stringhe C (percorsi completi)
ap_nfiles:      resd 1
ap_cur:         resd 1
ap_w:           resd 1
ap_h:           resd 1
ap_ptr_x:       resd 1
ap_ptr_y:       resd 1
ap_mods:        resd 1
ap_xfd:         resd 1
ap_maxw:        resd 1          ; ap_text: larghezza massima (0 = nessuna), oltre si tronca con "..."
ap_zone_fx:     resd 1          ; ap_zone_hit: x dentro la zona, in 1/65536 della larghezza
ap_bl_src:      resq 1          ; ap_blit: sorgente ARGB, misure, rettangolo di arrivo, qualita'
ap_bl_sw:       resd 1
ap_bl_sh:       resd 1
ap_bl_x:        resd 1
ap_bl_y:        resd 1
ap_bl_w:        resd 1
ap_bl_h:        resd 1
ap_bl_q:        resd 1          ; 0 il piu' vicino, 1 bilineare
ap_bl_alpha:    resd 1          ; 1 = mescola con cio' che c'e' sotto secondo l'alfa
ap_btn:         resb 1
ap_dbl:         resb 1
ap_full:        resb 1
ap_running:     resb 1
ap_dirty:       resb 1
alignb 8
wlfd:       resd 1
outn:       resd 1
msg0:       resd 1
have:       resd 1
bufid:      resd 1
pend_w:     resd 1
pend_h:     resd 1
rep_key:    resd 1
rep_rate:   resd 1
rep_delay:  resd 1
locked:     resd 1
alignb 8
rep_at:     resq 1
click_at:   resq 1
click_x:    resd 1
click_y:    resd 1
gname:      resd 16
configured: resb 1
waiting:    resb 1
synced:     resb 1
alignb 8
out:        resb 8192
inb:        resb 16384
cbuf:       resb 128
mh:         resq 8
iov:        resq 2
sun:        resb 112
pfd:        resd 4
ts:         resq 2
keytab:     resb 1024
zones:      resd ZMAX * 5
nzones:     resd 1
txt_tmp:    resb 512
bl_xs:      resd 4096           ; ap_blit: per ogni colonna, colonna della sorgente (e frazione)
bl_fx:      resd 4096

section .rodata
s_wl:       db "/wayland-0", 0
s_xdg:      db "XDG_RUNTIME_DIR=", 0
s_tmp:      db "/tmp", 0
s_comp:     db "wl_compositor", 0
s_shm:      db "wl_shm", 0
s_wm:       db "xdg_wm_base", 0
s_seat:     db "wl_seat", 0
s_memfd:    db "app", 0
s_dots:     db "..."
s_nowl:     db "manca il compositore Wayland ($XDG_RUNTIME_DIR/wayland-0)", 10
nowl_n      equ $ - s_nowl

section .text

; ap_getenv: rdi = "NOME=" -> rax = valore (0 se manca)
ap_getenv:
    push rbx
    push r12
    mov r12, rdi
    call cstr_len
    mov rdx, rax
    mov rbx, [env_ptr]
    test rbx, rbx
    jz .no
.l:
    mov rdi, [rbx]
    test rdi, rdi
    jz .no
    mov rsi, r12
    mov rcx, rdx
    repe cmpsb
    je .y
    add rbx, 8
    jmp .l
.y:
    mov rax, rdi
    jmp .r
.no:
    xor eax, eax
.r:
    pop r12
    pop rbx
    ret

ap_now:                         ; -> rax millisecondi (CLOCK_MONOTONIC)
    push rcx
    push rdx
    push rsi
    push rdi
    push r11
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
    pop r11
    pop rdi
    pop rsi
    pop rdx
    pop rcx
    ret

; ---------------------------------------------------------------- Wayland: richieste
w_req:                          ; edi = oggetto, esi = richiesta
    mov eax, [outn]
    cmp eax, 7000
    jb .ok
    push rdi
    push rsi
    mov edi, -1
    call flush
    pop rsi
    pop rdi
    xor eax, eax
.ok:
    mov [msg0], eax
    lea rdx, [out]
    mov [rdx + rax], edi
    mov [rdx + rax + 4], esi
    add eax, 8
    mov [outn], eax
    ret
w_put:
    mov eax, [outn]
    lea rdx, [out]
    mov [rdx + rax], edi
    add eax, 4
    mov [outn], eax
    ret
w_str:                          ; rsi = stringa C
    push rsi
    mov rdi, rsi
    call cstr_len
    pop rsi
    lea ecx, [rax + 1]
    mov edi, ecx
    push rcx
    push rsi
    call w_put
    pop rsi
    pop rcx
    mov eax, [outn]
    lea rdi, [out]
    add rdi, rax
    lea edx, [rcx + 3]
    and edx, -4
    add [outn], edx
    mov dword [rdi + rdx - 4], 0
    rep movsb
    ret
w_end:
    mov eax, [outn]
    mov ecx, [msg0]
    sub eax, ecx
    shl eax, 16
    lea rdx, [out]
    or [rdx + rcx + 4], eax
    ret

; flush: edi = descrittore da passare (-1 nessuno)
flush:
    mov eax, [outn]
    test eax, eax
    jz .r
    lea rsi, [mh]
    xor ecx, ecx
    mov [rsi], rcx
    mov [rsi + 8], rcx
    lea rdx, [iov]
    mov [rsi + 16], rdx
    mov qword [rsi + 24], 1
    mov [rsi + 32], rcx
    mov [rsi + 40], rcx
    mov [rsi + 48], rcx
    lea rcx, [out]
    mov [rdx], rcx
    mov [rdx + 8], rax
    test edi, edi
    js .send
    lea rdx, [cbuf]
    mov qword [rdx], 20
    mov dword [rdx + 8], 1
    mov dword [rdx + 12], 1
    mov [rdx + 16], edi
    mov [rsi + 32], rdx
    mov qword [rsi + 40], 24
.send:
    mov edi, [wlfd]
    mov edx, 0x4000
    SYS 46
    test rax, rax
    js die
    mov dword [outn], 0
.r:
    ret

die:
    mov edi, 1
    SYS 231

; ---------------------------------------------------------------- Wayland: eventi
wl_read:                        ; -> eax = 0 se il compositore ha chiuso
    push rbx
    push r12
    push r13
    lea rsi, [mh]
    xor ecx, ecx
    mov [rsi], rcx
    mov [rsi + 8], rcx
    lea rdx, [iov]
    mov [rsi + 16], rdx
    mov qword [rsi + 24], 1
    lea rax, [cbuf]
    mov [rsi + 32], rax
    mov qword [rsi + 40], 128
    mov [rsi + 48], rcx
    mov qword [cbuf], 0
    mov eax, [have]
    lea rcx, [inb]
    add rcx, rax
    mov [rdx], rcx
    mov ecx, 16384
    sub ecx, eax
    mov [rdx + 8], rcx
    mov edi, [wlfd]
    xor edx, edx
    SYS 47
    test rax, rax
    jle .zero
    add [have], eax
    lea rbx, [cbuf]             ; i descrittori ricevuti (la mappa xkb) non servono
    mov r12, [mh + 40]
    add r12, rbx
.cm:
    lea rax, [rbx + 16]
    cmp rax, r12
    ja .ev
    mov r13, [rbx]
    cmp r13, 16
    jb .ev
    cmp dword [rbx + 12], 1
    jne .nx
    push rbx
    lea rax, [rbx + r13]
    push rax
    add rbx, 16
.cl:
    lea rax, [rbx + 4]
    cmp rax, [rsp]
    ja .cld
    mov edi, [rbx]
    SYS 3
    add rbx, 4
    jmp .cl
.cld:
    pop rax
    pop rbx
.nx:
    add r13, 7
    and r13, -8
    add rbx, r13
    jmp .cm
.ev:
    xor ebx, ebx
.m:
    mov eax, [have]
    sub eax, ebx
    cmp eax, 8
    jb .mv
    lea rsi, [inb]
    movzx r12d, word [rsi + rbx + 6]
    cmp r12d, 8
    jb .mv
    cmp eax, r12d
    jb .mv
    mov edi, [rsi + rbx]
    movzx eax, word [rsi + rbx + 4]
    lea rdx, [rsi + rbx + 8]
    mov esi, eax
    call handle
    add ebx, r12d
    jmp .m
.mv:
    mov ecx, [have]
    sub ecx, ebx
    mov [have], ecx
    lea rdi, [inb]
    lea rsi, [rdi + rbx]
    rep movsb
    mov eax, 1
    jmp .r
.zero:
    xor eax, eax
.r:
    pop r13
    pop r12
    pop rbx
    ret

%macro CB 1                     ; chiama il richiamo %1 se c'e'
    mov rax, [%1]
    test rax, rax
    jz %%no
    call rax
%%no:
%endmacro

handle:                         ; edi = oggetto, esi = evento, rdx = argomenti
    push rbx
    mov rbx, rdx
    cmp edi, REGISTRY
    je .reg
    cmp edi, DISPLAY
    je .disp
    cmp edi, POINTER
    je .ptr
    cmp edi, KEYBOARD
    je .kbd
    cmp edi, FRAME
    je .frame
    cmp edi, XDG
    je .xdg
    cmp edi, TOP
    je .top
    cmp edi, WM
    je .wm
    cmp edi, SYNC
    je .sync
.r:
    pop rbx
    ret
.disp:
    test esi, esi
    jnz .r
    jmp die
.sync:
    mov byte [synced], 1
    jmp .r
.frame:
    mov byte [waiting], 0
    jmp .r
.wm:
    test esi, esi
    jnz .r
    mov edi, WM
    mov esi, 3
    call w_req
    mov edi, [rbx]
    call w_put
    call w_end
    jmp .r
.xdg:
    test esi, esi
    jnz .r
    mov edi, XDG
    mov esi, 4
    call w_req
    mov edi, [rbx]
    call w_put
    call w_end
    call apply_size
    mov byte [configured], 1
    mov byte [ap_dirty], 1
    jmp .r
.top:
    cmp esi, 1
    je .close
    test esi, esi
    jnz .r
    mov eax, [rbx]
    mov [pend_w], eax
    mov eax, [rbx + 4]
    mov [pend_h], eax
    jmp .r
.close:
    mov byte [ap_running], 0
    jmp .r
.reg:
    test esi, esi
    jnz .r
    lea rsi, [s_comp]
    mov ecx, COMPOSITOR
    call .chk
    lea rsi, [s_shm]
    mov ecx, SHM
    call .chk
    lea rsi, [s_wm]
    mov ecx, WM
    call .chk
    lea rsi, [s_seat]
    mov ecx, SEAT
    call .chk
    jmp .r
.chk:
    push rcx
    lea rdi, [rbx + 8]
    mov edx, [rbx + 4]
    dec edx
    call str_eq_c
    pop rcx
    test eax, eax
    jz .chkr
    mov eax, [rbx]
    lea rdx, [gname]
    mov [rdx + rcx * 4], eax
.chkr:
    ret
.ptr:
    cmp esi, 2
    je .motion
    test esi, esi
    je .enter
    cmp esi, 3
    je .button
    cmp esi, 4
    je .axis
    jmp .r
.enter:
    mov eax, [rbx + 8]
    sar eax, 8
    mov [ap_ptr_x], eax
    mov eax, [rbx + 12]
    sar eax, 8
    mov [ap_ptr_y], eax
    jmp .r
.motion:
    mov eax, [rbx + 4]
    sar eax, 8
    mov [ap_ptr_x], eax
    mov edi, eax
    mov eax, [rbx + 8]
    sar eax, 8
    mov [ap_ptr_y], eax
    mov esi, eax
    CB ap_cb_motion
    jmp .r
.button:
    mov edx, [rbx + 8]
    mov ecx, [rbx + 12]
    cmp edx, 0x110
    jne .bcall
    mov [ap_btn], cl
    test ecx, ecx
    jz .bcall
    mov byte [ap_dbl], 0        ; doppio clic: entro 400 ms e pochi pixel
    call ap_now
    mov rdi, rax
    sub rax, [click_at]
    mov [click_at], rdi
    cmp rax, 400
    ja .bset
    mov eax, [ap_ptr_x]
    sub eax, [click_x]
    add eax, 4
    cmp eax, 8
    ja .bset
    mov eax, [ap_ptr_y]
    sub eax, [click_y]
    add eax, 4
    cmp eax, 8
    ja .bset
    mov byte [ap_dbl], 1
    mov qword [click_at], 0
.bset:
    mov eax, [ap_ptr_x]
    mov [click_x], eax
    mov eax, [ap_ptr_y]
    mov [click_y], eax
    mov edx, 0x110
    mov ecx, 1
.bcall:
    mov edi, [ap_ptr_x]
    mov esi, [ap_ptr_y]
    CB ap_cb_button
    jmp .r
.axis:
    cmp dword [rbx + 4], 0
    jne .r
    mov eax, [rbx + 8]
    cdq
    mov ecx, 10 << 8
    idiv ecx
    test eax, eax
    jnz .ax
    mov eax, 1
    cmp dword [rbx + 8], 0
    jg .ax
    jl .neg
    jmp .r
.neg:
    neg eax
.ax:
    mov edi, eax
    CB ap_cb_wheel
    jmp .r
.kbd:
    cmp esi, 3
    je .key
    cmp esi, 4
    je .mods
    test esi, esi
    jz .keymap
    cmp esi, 2
    je .unfocus
    cmp esi, 5
    je .rep
    jmp .r
.keymap:
    call load_keymap
    jmp .r
.unfocus:
    mov dword [rep_key], 0
    mov dword [ap_mods], 0
    jmp .r
.mods:
    mov eax, [rbx + 4]
    mov [ap_mods], eax
    mov eax, [rbx + 12]
    mov [locked], eax
    jmp .r
.rep:
    mov eax, [rbx]
    test eax, eax
    jnz .rr
    mov eax, 25
.rr:
    mov [rep_rate], eax
    mov eax, [rbx + 4]
    mov [rep_delay], eax
    jmp .r
.key:
    mov edi, [rbx + 8]
    cmp dword [rbx + 12], 0
    je .up
    push rdi
    call key_call
    pop rdi
    call repeatable
    jz .r
    mov [rep_key], edi
    call ap_now
    mov ecx, [rep_delay]
    add rax, rcx
    mov [rep_at], rax
    jmp .r
.up:
    cmp [rep_key], edi
    jne .r
    mov dword [rep_key], 0
    jmp .r

; repeatable: edi = tasto -> zf = 0 se si ripete tenendolo premuto (frecce, + e -)
repeatable:
    cmp edi, 103
    je .y
    cmp edi, 105
    je .y
    cmp edi, 106
    je .y
    cmp edi, 108
    je .y
    cmp edi, 12
    je .y
    cmp edi, 13
    je .y
    cmp edi, 74
    je .y
    cmp edi, 78
    je .y
    xor eax, eax
    ret
.y:
    or edi, edi
    ret

; key_call: edi = tasto -> ap_cb_key(tasto, carattere)
key_call:
    xor esi, esi
    cmp edi, 128
    jae .c
    mov eax, [ap_mods]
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
    lea rax, [keytab]
    movzx esi, word [rax + rcx * 2]
    cmp esi, 32
    jae .c
    xor esi, esi
.c:
    CB ap_cb_key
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

; ---------------------------------------------------------------- dimensioni e buffer
apply_size:
    mov eax, [pend_w]
    mov ecx, [pend_h]
    test eax, eax
    jle .keep
    test ecx, ecx
    jle .keep
    cmp eax, 200
    jge .a
    mov eax, 200
.a:
    cmp eax, W_MAX
    jle .b
    mov eax, W_MAX
.b:
    cmp ecx, 120
    jge .c
    mov ecx, 120
.c:
    cmp ecx, H_MAX
    jle .d
    mov ecx, H_MAX
.d:
    cmp eax, [ap_w]
    jne .new
    cmp ecx, [ap_h]
    jne .new
.keep:
    cmp dword [bufid], 0
    jne .r
    mov eax, [ap_w]
    mov ecx, [ap_h]
.new:
    mov [ap_w], eax
    mov [ap_h], ecx
    mov eax, [bufid]
    test eax, eax
    jz .mk
    mov edi, eax                ; wl_buffer.destroy
    xor esi, esi
    call w_req
    call w_end
    inc dword [bufid]
    jmp .mk2
.mk:
    mov dword [bufid], BUF0
.mk2:
    mov edi, POOL
    xor esi, esi
    call w_req
    mov edi, [bufid]
    call w_put
    xor edi, edi
    call w_put
    mov edi, [ap_w]
    call w_put
    mov edi, [ap_h]
    call w_put
    mov edi, [ap_w]
    shl edi, 2
    call w_put
    mov edi, 1                  ; XRGB8888
    call w_put
    call w_end
.r:
    ret

; ap_clip_all: il disegno di girino sul nostro buffer, ritaglio = tutta la finestra
ap_clip_all:
    mov eax, [ap_w]
    mov [win_w], eax
    mov [clip_x1], eax
    mov eax, [ap_h]
    mov [win_h], eax
    mov [clip_y1], eax
    xor eax, eax
    mov [clip_x0], eax
    mov [clip_y0], eax
    ret

; ---------------------------------------------------------------- apertura
; ap_open: rdi = titolo, rsi = app_id, edx = larghezza, ecx = altezza -> eax = 0 se c'e' la finestra
ap_open:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13, rsi
    mov [ap_w], edx
    mov [ap_h], ecx
    mov dword [rep_rate], 25
    mov dword [rep_delay], 600
    mov dword [ap_xfd], -1
    mov byte [ap_running], 1
    call load_keymap
    lea rdi, [s_xdg]
    call ap_getenv
    test rax, rax
    jnz .x
    lea rax, [s_tmp]
.x:
    lea rdi, [sun]
    mov word [rdi], 1
    add rdi, 2
    mov rsi, rax
    mov ecx, 90
.xc:
    lodsb
    test al, al
    jz .xd
    stosb
    loop .xc
.xd:
    lea rsi, [s_wl]
.xe:
    lodsb
    stosb
    test al, al
    jnz .xe
    mov edi, 1
    mov esi, 0x80001
    xor edx, edx
    SYS 41
    test eax, eax
    js .nowl
    mov [wlfd], eax
    mov edi, eax
    lea rsi, [sun]
    mov edx, 110
    SYS 42
    test eax, eax
    js .nowl
    mov edi, DISPLAY
    mov esi, 1
    call w_req
    mov edi, REGISTRY
    call w_put
    call w_end
    mov edi, DISPLAY
    xor esi, esi
    call w_req
    mov edi, SYNC
    call w_put
    call w_end
    mov edi, -1
    call flush
.sy:
    cmp byte [synced], 0
    jne .bind
    call wl_read
    test eax, eax
    jz .nowl
    jmp .sy
.bind:
    lea rbx, [gname]
    cmp dword [rbx + COMPOSITOR * 4], 0
    je .nowl
    cmp dword [rbx + SHM * 4], 0
    je .nowl
    cmp dword [rbx + WM * 4], 0
    je .nowl
    mov r14d, COMPOSITOR
    lea r15, [s_comp]
    mov ebx, 4
    call .bindone
    mov r14d, SHM
    lea r15, [s_shm]
    mov ebx, 1
    call .bindone
    mov r14d, WM
    lea r15, [s_wm]
    mov ebx, 1
    call .bindone
    lea rax, [gname]
    cmp dword [rax + SEAT * 4], 0
    je .noseat
    mov r14d, SEAT
    lea r15, [s_seat]
    mov ebx, 5
    call .bindone
.noseat:
    lea rdi, [s_memfd]          ; il pool: una volta per tutte
    mov esi, 1
    SYS 319
    test eax, eax
    js die
    mov r15d, eax
    mov edi, eax
    mov esi, POOLSZ
    SYS 77
    test eax, eax
    js die
    xor edi, edi
    mov esi, POOLSZ
    mov edx, 3
    mov r10d, 1
    mov r8d, r15d
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    ja die
    mov [pix], rax
    mov edi, SHM
    xor esi, esi
    call w_req
    mov edi, POOL
    call w_put
    mov edi, POOLSZ
    call w_put
    call w_end
    mov edi, r15d
    call flush
    mov edi, r15d
    SYS 3
    mov edi, COMPOSITOR
    xor esi, esi
    call w_req
    mov edi, SURFACE
    call w_put
    call w_end
    mov edi, WM
    mov esi, 2
    call w_req
    mov edi, XDG
    call w_put
    mov edi, SURFACE
    call w_put
    call w_end
    mov edi, XDG
    mov esi, 1
    call w_req
    mov edi, TOP
    call w_put
    call w_end
    mov edi, TOP                ; app_id
    mov esi, 3
    call w_req
    mov rsi, r13
    call w_str
    call w_end
    mov rdi, r12
    call ap_title
    lea rax, [gname]
    cmp dword [rax + SEAT * 4], 0
    je .ns2
    mov edi, SEAT
    xor esi, esi
    call w_req
    mov edi, POINTER
    call w_put
    call w_end
    mov edi, SEAT
    mov esi, 1
    call w_req
    mov edi, KEYBOARD
    call w_put
    call w_end
.ns2:
    mov edi, SURFACE            ; commit senza buffer: il compositore risponde con configure
    mov esi, 6
    call w_req
    call w_end
    mov edi, -1
    call flush
    mov byte [ap_dirty], 1
    xor eax, eax
    jmp .out
.nowl:
    mov edi, 2
    lea rsi, [s_nowl]
    mov edx, nowl_n
    SYS 1
    mov eax, 1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.bindone:                       ; r14d = oggetto, r15 = interfaccia, ebx = versione
    mov edi, REGISTRY
    xor esi, esi
    call w_req
    lea rax, [gname]
    mov edi, [rax + r14 * 4]
    call w_put
    mov rsi, r15
    call w_str
    mov edi, ebx
    call w_put
    mov edi, r14d
    call w_put
    jmp w_end

; ap_title: rdi = titolo (stringa C)
ap_title:
    cmp dword [wlfd], 0
    je .r
    push rdi
    mov edi, TOP
    mov esi, 2
    call w_req
    pop rsi
    call w_str
    call w_end
.r:
    ret

; ap_fullscreen: edi = 1 schermo intero, 0 no (il compositore di Frog lo tratta come "massimizza")
ap_fullscreen:
    mov [ap_full], dil
    cmp dword [wlfd], 0
    je .r
    mov esi, 12                 ; unset_fullscreen
    test edi, edi
    jz .s
    mov esi, 11                 ; set_fullscreen(output = nessuno)
.s:
    push rsi
    mov edi, TOP
    call w_req
    pop rsi
    cmp esi, 11
    jne .e
    xor edi, edi
    call w_put
.e:
    call w_end
    mov byte [ap_dirty], 1
.r:
    ret

ap_quit:
    mov byte [ap_running], 0
    ret

; ---------------------------------------------------------------- il ciclo
present:                        ; disegna e consegna il fotogramma
    call ap_clip_all
    CB ap_cb_draw
    mov edi, SURFACE            ; attach, damage, frame, commit
    mov esi, 1
    call w_req
    mov edi, [bufid]
    call w_put
    xor edi, edi
    call w_put
    xor edi, edi
    call w_put
    call w_end
    mov edi, SURFACE
    mov esi, 2
    call w_req
    xor edi, edi
    call w_put
    xor edi, edi
    call w_put
    mov edi, [ap_w]
    call w_put
    mov edi, [ap_h]
    call w_put
    call w_end
    mov edi, SURFACE
    mov esi, 3
    call w_req
    mov edi, FRAME
    call w_put
    call w_end
    mov edi, SURFACE
    mov esi, 6
    call w_req
    call w_end
    mov byte [waiting], 1
    mov byte [ap_dirty], 0
    ret

ap_run:
    push rbx
    push r12
.loop:
    cmp byte [ap_running], 0
    je .bye
    mov r12d, -1                ; attesa (ms)
    mov rax, [ap_cb_tick]
    test rax, rax
    jz .nt
    call rax
    mov r12d, eax
.nt:
    cmp byte [ap_running], 0
    je .bye
    cmp byte [ap_dirty], 0
    je .fl
    cmp byte [configured], 0
    je .fl
    cmp byte [waiting], 0
    jne .fl
    call present
.fl:
    mov edi, -1
    call flush
    mov eax, [wlfd]
    mov [pfd], eax
    mov dword [pfd + 4], 1
    mov esi, 1
    mov eax, [ap_xfd]
    test eax, eax
    js .p1
    mov [pfd + 8], eax
    mov dword [pfd + 12], 1
    mov esi, 2
.p1:
    mov ebx, esi
    cmp dword [rep_key], 0
    je .poll
    call ap_now
    mov rdx, [rep_at]
    sub rdx, rax
    jns .rk
    xor edx, edx
.rk:
    test r12d, r12d
    js .rk1
    cmp edx, r12d
    jge .poll
.rk1:
    mov r12d, edx
.poll:
    lea rdi, [pfd]
    mov esi, ebx
    movsxd rdx, r12d
    SYS 7
    push rax
    cmp dword [rep_key], 0
    je .ev
    call ap_now
    cmp rax, [rep_at]
    jb .ev
    mov rcx, rax
    mov eax, 1000
    xor edx, edx
    div dword [rep_rate]
    add rax, rcx
    mov [rep_at], rax
    mov edi, [rep_key]
    call key_call
.ev:
    pop rax
    test eax, eax
    jle .loop
    cmp ebx, 2
    jb .wl
    test word [pfd + 14], 0x19
    jz .wl
    CB ap_cb_xfd
.wl:
    test word [pfd + 6], 0x19
    jz .loop
    call wl_read
    test eax, eax
    jnz .loop
.bye:
    pop r12
    pop rbx
    ret

; ap_shot: edi = larghezza, esi = altezza: disegna senza finestra e scrive su stdout larghezza,
; altezza (dword) e i pixel (come girino --shot)
ap_shot:
    push rbx
    mov [ap_w], edi
    mov [ap_h], esi
    imul edi, esi
    lea rbx, [rdi * 4]
    mov rsi, rbx
    xor edi, edi
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    SYS 9
    mov [pix], rax
    call ap_clip_all
    CB ap_cb_draw
    sub rsp, 16
    mov eax, [ap_w]
    mov [rsp], eax
    mov eax, [ap_h]
    mov [rsp + 4], eax
    mov edi, 1
    mov rsi, rsp
    mov edx, 8
    SYS 1
    add rsp, 16
    mov rsi, [pix]
.w:
    test rbx, rbx
    jle .d
    mov edi, 1
    mov rdx, rbx
    push rsi
    SYS 1
    pop rsi
    test rax, rax
    jle .d
    add rsi, rax
    sub rbx, rax
    jmp .w
.d:
    pop rbx
    ret

; ============================================================================
;  Disegno
; ============================================================================
; ap_rect: edi = x, esi = y, edx = larghezza, ecx = altezza, r8d = colore (byte alto: trasparenza)
ap_rect:
    jmp fill_rect

; ap_textw: rdi = testo, esi = byte, edx = corpo in px -> eax = larghezza
ap_textw:
    push rbx
    push r12
    push r13
    mov r12d, edx
    mov esi, esi
    lea r13, [rdi + rsi]
    mov rsi, rdi
    xor ebx, ebx
.l:
    cmp rsi, r13
    jae .d
    mov rdx, r13
    call adv_char
    add ebx, eax
    jmp .l
.d:
    mov eax, ebx
    imul eax, r12d
    add eax, 8
    shr eax, 4
    pop r13
    pop r12
    pop rbx
    ret

; ap_text: rdi = testo, esi = byte, edx = x, ecx = y (cima), r8d = colore, r9d = corpo (16 = font del kernel)
;   -> eax = x dopo il testo. Con ap_maxw > 0 il testo piu' largo si tronca con "..."
ap_text:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    mov r14d, edx
    mov r15d, ecx
    mov ebp, r9d
    mov [g_color], r8d
    mov dword [g_scale], 1
    mov dword [g_prop], 1
    mov dword [g_bold], 0
    xor eax, eax
    cmp ebp, 16
    je .fs
    mov eax, ebp
.fs:
    mov [g_fs], eax
    mov rdi, r12
    mov esi, r13d
    mov edx, ebp
    call ap_textw
    mov ebx, eax
    mov ecx, [ap_maxw]
    test ecx, ecx
    jz .draw
    cmp eax, ecx
    jle .draw
    ; si toglie un carattere alla volta finche' testo + "..." ci sta
    lea rdi, [s_dots]
    mov esi, 3
    mov edx, ebp
    call ap_textw
    mov ebx, [ap_maxw]
    sub ebx, eax                ; spazio per il testo
.cut:
    test r13d, r13d
    jz .cd
    dec r13d
    mov eax, r13d               ; non a meta' di un carattere UTF-8
    movzx eax, byte [r12 + rax]
    and al, 0xC0
    cmp al, 0x80
    je .cut
    mov rdi, r12
    mov esi, r13d
    mov edx, ebp
    call ap_textw
    cmp eax, ebx
    jg .cut
.cd:
    lea rdi, [txt_tmp]
    mov rsi, r12
    mov ecx, r13d
    cmp ecx, 500
    jbe .cp
    mov ecx, 500
.cp:
    mov r13d, ecx
    rep movsb
    mov word [rdi], '..'
    mov byte [rdi + 2], '.'
    add r13d, 3
    lea r12, [txt_tmp]
    mov rdi, r12
    mov esi, r13d
    mov edx, ebp
    call ap_textw
    mov ebx, eax
.draw:
    mov rsi, r12
    mov edx, r13d
    mov edi, r14d
    mov r9d, r15d
    call draw_text
    mov dword [g_fs], 0
    lea eax, [r14 + rbx]
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ap_textz: come ap_text con rdi = stringa C (esi ignorato)
ap_textz:
    push rdi
    push rdx
    push rcx
    push r8
    push r9
    call cstr_len
    mov esi, eax
    pop r9
    pop r8
    pop rcx
    pop rdx
    pop rdi
    jmp ap_text

; ap_tri: edi = x, esi = y, edx = larghezza, ecx = altezza, r8d = colore, r9d = 0 punta a destra, 1 a sinistra
ap_tri:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13d, esi
    mov r14d, edx
    mov r15d, ecx
    mov ebp, r9d
    xor ebx, ebx
.row:
    cmp ebx, r15d
    jae .d
    ; larghezza = w * (h - |2i + 1 - h|) / h
    lea eax, [rbx * 2 + 1]
    sub eax, r15d
    cdq
    xor eax, edx
    sub eax, edx
    mov ecx, r15d
    sub ecx, eax
    imul ecx, r14d
    mov eax, ecx
    xor edx, edx
    div r15d
    mov edx, eax
    mov edi, r12d
    test ebp, ebp
    jz .rt
    add edi, r14d
    sub edi, edx
.rt:
    lea esi, [r13 + rbx]
    mov ecx, 1
    push r8
    call fill_rect
    pop r8
    inc ebx
    jmp .row
.d:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ap_disc: edi = centro x, esi = centro y, edx = raggio, ecx = raggio interno (0 = pieno), r8d = colore
;   r9d = 0 tutto, altrimenti si salta il quarto in alto a destra (per l'icona "ruota")
ap_disc:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 16
    mov r12d, edi
    mov r13d, esi
    mov r14d, edx
    mov [rsp], ecx
    mov [rsp + 4], r9d
    mov ebp, r8d
    mov ebx, r14d
    neg ebx                     ; riga dy da -r a r
.row:
    cmp ebx, r14d
    jg .d
    mov eax, r14d               ; meta' larghezza esterna: dx^2 + dy^2 <= r^2 + r (bordo piu' tondo)
    imul eax, eax
    add eax, r14d
    mov ecx, ebx
    imul ecx, ecx
    sub eax, ecx
    call isqrt
    mov r15d, eax
    mov eax, [rsp]
    imul eax, eax
    add eax, [rsp]
    mov ecx, ebx
    imul ecx, ecx
    sub eax, ecx
    jle .full
    call isqrt                  ; meta' larghezza interna
    mov [rsp + 8], eax
    ; sinistra: da -r15 a -inner, destra: da inner a r15
    mov edi, r12d
    sub edi, r15d
    lea esi, [r13 + rbx]
    mov edx, r15d
    sub edx, [rsp + 8]
    mov ecx, 1
    mov r8d, ebp
    push rdx
    call fill_rect
    pop rdx
    cmp dword [rsp + 4], 0
    je .rr
    test ebx, ebx
    js .nx
.rr:
    mov edi, r12d
    add edi, [rsp + 8]
    lea esi, [r13 + rbx]
    mov edx, r15d
    sub edx, [rsp + 8]
    inc edx
    mov ecx, 1
    mov r8d, ebp
    call fill_rect
    jmp .nx
.full:
    mov edi, r12d
    sub edi, r15d
    lea esi, [r13 + rbx]
    lea edx, [r15 * 2 + 1]
    cmp dword [rsp + 4], 0
    je .f1
    test ebx, ebx
    jns .f1
    lea edx, [r15 + 1]
.f1:
    mov ecx, 1
    mov r8d, ebp
    call fill_rect
.nx:
    inc ebx
    jmp .row
.d:
    add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

isqrt:                          ; eax >= 0 -> eax = floor(sqrt)
    test eax, eax
    jle .z
    cvtsi2sd xmm0, eax
    sqrtsd xmm0, xmm0
    cvttsd2si eax, xmm0
    ret
.z:
    xor eax, eax
    ret

; ap_icon: edi = x, esi = y, edx = lato, ecx = icona (IC_*), r8d = colore
;   1 play, 2 pausa, 3 precedente, 4 seguente, 5 volume, 6 muto, 7 schermo intero, 8 zoom +, 9 zoom -,
;   10 adatta, 11 ruota, 12 freccia sinistra, 13 freccia destra, 14 1:1
ap_icon:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13d, esi
    mov r14d, edx
    mov ebp, r8d
    mov eax, edx                ; u = lato / 8
    shr eax, 3
    jnz .u
    mov eax, 1
.u:
    mov r15d, eax
    lea rax, [.tab]
    cmp ecx, 14
    ja .out
    jmp [rax + rcx * 8]
.tab:
    dq .out, .play, .pause, .prev, .next, .vol, .mute, .full, .zin, .zout, .fit, .rot, .left, .right, .one
.play:
    lea edi, [r12 + r15 * 2 + 1]
    lea esi, [r13 + r15 * 2 - 1]
    lea edx, [r15 * 4 + 2]
    lea ecx, [r15 * 4 + 2]
    mov r8d, ebp
    xor r9d, r9d
    call ap_tri
    jmp .out
.pause:
    lea edi, [r12 + r15 * 2]
    lea esi, [r13 + r15 * 2]
    lea edx, [r15 + 1]
    lea ecx, [r15 * 4]
    mov r8d, ebp
    call fill_rect
    lea edi, [r12 + r15 * 4 + 1]
    add edi, r15d
    lea esi, [r13 + r15 * 2]
    lea edx, [r15 + 1]
    lea ecx, [r15 * 4]
    mov r8d, ebp
    call fill_rect
    jmp .out
.prev:
    lea edi, [r12 + r15 * 2]
    lea esi, [r13 + r15 * 2]
    mov edx, r15d
    lea ecx, [r15 * 4]
    mov r8d, ebp
    call fill_rect
    lea edi, [r12 + r15 * 2]
    add edi, r15d
    lea esi, [r13 + r15 * 2]
    lea edx, [r15 * 2 + 1]
    add edx, r15d
    lea ecx, [r15 * 4]
    mov r8d, ebp
    mov r9d, 1
    call ap_tri
    jmp .out
.next:
    lea edi, [r12 + r15 * 2]
    lea esi, [r13 + r15 * 2]
    lea edx, [r15 * 2 + 1]
    add edx, r15d
    lea ecx, [r15 * 4]
    mov r8d, ebp
    xor r9d, r9d
    call ap_tri
    lea edi, [r12 + r15 * 4]
    add edi, r15d
    lea esi, [r13 + r15 * 2]
    mov edx, r15d
    lea ecx, [r15 * 4]
    mov r8d, ebp
    call fill_rect
    jmp .out
.vol:
.mute:
    push rcx
    lea edi, [r12 + r15]        ; altoparlante: rettangolo e cono
    lea esi, [r13 + r15 * 2]
    add esi, r15d
    lea edx, [r15 + 1]
    lea ecx, [r15 * 2]
    mov r8d, ebp
    call fill_rect
    lea edi, [r12 + r15 * 2]
    lea esi, [r13 + r15]
    lea edx, [r15 * 2]
    imul ecx, r15d, 6
    mov r8d, ebp
    mov r9d, 1
    call ap_tri
    lea edi, [r12 + r15 * 2]
    lea esi, [r13 + r15 * 2]
    add esi, r15d
    mov edx, r15d
    lea ecx, [r15 * 2]
    mov r8d, ebp
    call fill_rect
    pop rcx
    cmp ecx, 6
    je .mx
    lea edi, [r12 + r15 * 4]    ; onde
    add edi, r15d
    lea esi, [r13 + r15 * 2]
    add esi, r15d
    mov edx, r15d
    shr edx, 1
    inc edx
    lea ecx, [r15 * 2]
    mov r8d, ebp
    call fill_rect
    imul edi, r15d, 6
    add edi, r12d
    add edi, r15d
    lea esi, [r13 + r15 * 2]
    mov edx, r15d
    shr edx, 1
    inc edx
    lea ecx, [r15 * 4]
    mov r8d, ebp
    call fill_rect
    jmp .out
.mx:
    xor ebx, ebx                ; una X di quadretti
.mxl:
    cmp ebx, r15d
    jg .out
    lea edi, [r12 + r15 * 4]
    add edi, r15d
    add edi, ebx
    add edi, ebx
    lea esi, [r13 + r15 * 2]
    add esi, ebx
    add esi, ebx
    mov edx, 2
    mov ecx, 2
    mov r8d, ebp
    call fill_rect
    lea edi, [r12 + r15 * 4]
    add edi, r15d
    add edi, ebx
    add edi, ebx
    lea esi, [r13 + r15 * 4]
    add esi, r15d
    sub esi, ebx
    sub esi, ebx
    mov edx, 2
    mov ecx, 2
    mov r8d, ebp
    call fill_rect
    inc ebx
    jmp .mxl
.full:                          ; quattro angoli a L tra u e 7u
    mov ebx, r15d
    shr ebx, 1
    cmp ebx, 2
    jae .ft
    mov ebx, 2                  ; spessore
.ft:
    xor ecx, ecx
.fl:
    cmp ecx, 4
    jae .out
    push rcx
    mov edi, r15d               ; x della barra orizzontale: u o 5u
    test ecx, 1
    jz .f1
    imul edi, r15d, 5
.f1:
    add edi, r12d
    mov esi, r15d               ; y: u o 7u - t
    test ecx, 2
    jz .f2
    imul esi, r15d, 7
    sub esi, ebx
.f2:
    add esi, r13d
    lea edx, [r15 * 2]
    mov ecx, ebx
    mov r8d, ebp
    call fill_rect
    mov rcx, [rsp]
    mov edi, r15d               ; barra verticale: x = u o 7u - t, y = u o 5u
    test ecx, 1
    jz .f3
    imul edi, r15d, 7
    sub edi, ebx
.f3:
    add edi, r12d
    mov esi, r15d
    test ecx, 2
    jz .f4
    imul esi, r15d, 5
.f4:
    add esi, r13d
    mov edx, ebx
    lea ecx, [r15 * 2]
    mov r8d, ebp
    call fill_rect
    pop rcx
    inc ecx
    jmp .fl
.zin:
    mov eax, r15d
    shr eax, 1
    lea edi, [r12 + r15 * 4]
    sub edi, eax
    lea esi, [r13 + r15 * 2]
    mov edx, r15d
    inc edx
    lea ecx, [r15 * 4]
    mov r8d, ebp
    call fill_rect
.zout:
    lea edi, [r12 + r15 * 2]
    lea esi, [r13 + r15 * 4]
    mov eax, r15d
    shr eax, 1
    sub esi, eax
    lea edx, [r15 * 4]
    mov ecx, r15d
    inc ecx
    mov r8d, ebp
    call fill_rect
    jmp .out
.fit:                           ; una cornice
    lea edi, [r12 + r15 * 2]
    lea esi, [r13 + r15 * 2]
    lea edx, [r15 * 4]
    mov ecx, r15d
    shr ecx, 1
    inc ecx
    mov r8d, ebp
    call fill_rect
    lea edi, [r12 + r15 * 2]
    imul esi, r15d, 6
    add esi, r13d
    mov eax, r15d
    shr eax, 1
    inc eax
    sub esi, eax
    lea edx, [r15 * 4]
    mov ecx, eax
    mov r8d, ebp
    call fill_rect
    lea edi, [r12 + r15 * 2]
    lea esi, [r13 + r15 * 2]
    mov edx, r15d
    shr edx, 1
    inc edx
    lea ecx, [r15 * 4]
    mov r8d, ebp
    call fill_rect
    imul edi, r15d, 6
    add edi, r12d
    mov eax, r15d
    shr eax, 1
    inc eax
    sub edi, eax
    lea esi, [r13 + r15 * 2]
    mov edx, eax
    lea ecx, [r15 * 4]
    mov r8d, ebp
    call fill_rect
    jmp .out
.rot:                           ; anello aperto in alto a destra, con la punta
    mov edi, r14d
    shr edi, 1
    add edi, r12d
    mov esi, r14d
    shr esi, 1
    add esi, r13d
    lea edx, [r15 * 2]
    add edx, r15d
    lea ecx, [r15 * 2]
    mov r8d, ebp
    mov r9d, 1
    call ap_disc
    mov edi, r14d               ; punta: triangolo verso destra sulla cima dell'anello
    shr edi, 1
    add edi, r12d
    mov esi, r13d
    mov eax, r15d
    shr eax, 1
    add esi, eax
    lea edx, [r15 * 2]
    lea ecx, [r15 * 2]
    mov r8d, ebp
    xor r9d, r9d
    call ap_tri
    jmp .out
.left:
    lea edi, [r12 + r15 * 2]
    add edi, r15d
    lea esi, [r13 + r15 * 2]
    lea edx, [r15 * 2]
    lea ecx, [r15 * 4]
    mov r8d, ebp
    mov r9d, 1
    call ap_tri
    jmp .out
.right:
    lea edi, [r12 + r15 * 2]
    add edi, r15d
    lea esi, [r13 + r15 * 2]
    lea edx, [r15 * 2]
    lea ecx, [r15 * 4]
    mov r8d, ebp
    xor r9d, r9d
    call ap_tri
    jmp .out
.one:
    lea rdi, [s_one]
    mov esi, 3
    mov edx, 16
    call ap_textw
    mov edx, r14d
    sub edx, eax
    sar edx, 1
    add edx, r12d
    mov ecx, r14d
    sub ecx, 16
    sar ecx, 1
    add ecx, r13d
    lea rdi, [s_one]
    mov esi, 3
    mov r8d, ebp
    mov r9d, 16
    mov eax, [ap_maxw]
    push rax
    mov dword [ap_maxw], 0
    call ap_text
    pop rax
    mov [ap_maxw], eax
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

section .rodata
s_one:  db "1:1"
section .text

; ap_button: edi = x, esi = y, edx = lato, ecx = icona, r8d = zona; colore del fondo in r9d (sotto il
;   puntatore si schiarisce)
ap_button:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov r12d, edi
    mov r13d, esi
    mov r14d, edx
    mov ebx, ecx
    mov ebp, r9d
    mov ecx, edx
    call ap_zone_add            ; edi, esi, edx, ecx, r8d
    mov eax, [ap_ptr_x]         ; sotto il puntatore?
    sub eax, r12d
    cmp eax, r14d
    jae .nh
    mov eax, [ap_ptr_y]
    sub eax, r13d
    cmp eax, r14d
    jae .nh
    add ebp, 0x181818
.nh:
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    shr edx, 1
    mov ecx, edx
    add edi, edx
    add esi, edx
    xor ecx, ecx
    mov r8d, ebp
    xor r9d, r9d
    call ap_disc
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    mov ecx, ebx
    mov r8d, 0xFFFFFF
    call ap_icon
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ap_slider: edi = x, esi = y, edx = larghezza, ecx = altezza della zona, r8d = valore 0..65536, r9d = zona
;   binario sottile al centro della zona, parte piena e pomello
ap_slider:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13d, esi
    mov r14d, edx
    mov r15d, ecx
    mov ebp, r8d
    mov r8d, r9d
    call ap_zone_add
    mov eax, r14d               ; piena fino a x + w * v
    imul rax, rbp
    shr rax, 16
    mov ebx, eax
    mov esi, r15d
    shr esi, 1
    add esi, r13d
    sub esi, 2
    mov edi, r12d
    mov edx, r14d
    mov ecx, 4
    mov r8d, 0x5A6B5E
    push rsi
    call fill_rect
    pop rsi
    mov edi, r12d
    mov edx, ebx
    mov ecx, 4
    mov r8d, 0x8FD19E
    push rsi
    call fill_rect
    pop rsi
    lea edi, [r12 + rbx]
    add esi, 2
    mov edx, 6
    xor ecx, ecx
    mov r8d, 0xFFFFFF
    xor r9d, r9d
    call ap_disc
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ---------------------------------------------------------------- zone cliccabili
ap_zone_reset:
    mov dword [nzones], 0
    ret

; ap_zone_add: edi = x, esi = y, edx = larghezza, ecx = altezza, r8d = numero (> 0)
ap_zone_add:
    mov eax, [nzones]
    cmp eax, ZMAX
    jae .r
    lea rax, [rax * 5]
    lea r9, [zones]
    lea r9, [r9 + rax * 4]
    mov [r9], edi
    mov [r9 + 4], esi
    mov [r9 + 8], edx
    mov [r9 + 12], ecx
    mov [r9 + 16], r8d
    inc dword [nzones]
.r:
    ret

; ap_zone_hit: edi = x, esi = y -> eax = numero della zona (0 nessuna; vince l'ultima aggiunta),
;   ap_zone_fx = posizione orizzontale nella zona (0..65536)
ap_zone_hit:
    mov ecx, [nzones]
.l:
    dec ecx
    js .no
    lea eax, [rcx * 5]
    lea r9, [zones]
    lea r9, [r9 + rax * 4]
    mov eax, edi
    sub eax, [r9]
    cmp eax, [r9 + 8]
    jae .l
    mov edx, esi
    sub edx, [r9 + 4]
    cmp edx, [r9 + 12]
    jae .l
    shl rax, 16
    xor edx, edx
    mov r8d, [r9 + 8]
    test r8d, r8d
    jz .z
    div r8
.z:
    mov [ap_zone_fx], eax
    mov eax, [r9 + 16]
    ret
.no:
    xor eax, eax
    ret

; ---------------------------------------------------------------- immagini
; ap_blit: disegna ap_bl_src (ap_bl_sw x ap_bl_sh, ARGB) scalata nel rettangolo ap_bl_x/y/w/h
;   (che puo' uscire dalla finestra: si ritaglia), il piu' vicino (ap_bl_q = 0) o bilineare
ap_blit:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 40
    mov eax, [ap_bl_w]
    test eax, eax
    jle .out
    mov eax, [ap_bl_h]
    test eax, eax
    jle .out
    cmp dword [ap_bl_sw], 0
    jle .out
    cmp dword [ap_bl_sh], 0
    jle .out
    ; colonne visibili: [x0, x1)
    mov eax, [ap_bl_x]
    mov ecx, [clip_x0]
    cmp eax, ecx
    cmovl eax, ecx
    mov [rsp], eax              ; x0
    mov eax, [ap_bl_x]
    add eax, [ap_bl_w]
    mov ecx, [clip_x1]
    cmp ecx, [win_w]
    cmovg ecx, [win_w]
    cmp eax, ecx
    cmovg eax, ecx
    mov [rsp + 4], eax          ; x1
    sub eax, [rsp]
    jle .out
    cmp eax, 4096
    jg .out
    mov eax, [ap_bl_y]
    mov ecx, [clip_y0]
    cmp eax, ecx
    cmovl eax, ecx
    mov [rsp + 8], eax          ; y0
    mov eax, [ap_bl_y]
    add eax, [ap_bl_h]
    mov ecx, [clip_y1]
    cmp eax, ecx
    cmovg eax, ecx
    mov [rsp + 12], eax         ; y1
    cmp eax, [rsp + 8]
    jle .out
    ; tabella delle colonne: sorgente in 24.8 (bilineare: centri dei pixel)
    mov ecx, [rsp]
    xor ebx, ebx
.cx:
    cmp ecx, [rsp + 4]
    jae .cxd
    mov eax, ecx
    sub eax, [ap_bl_x]
    call src_coord              ; eax = posizione nella destinazione -> rax 24.8 nella sorgente
    mov edx, [ap_bl_sw]
    call clamp_coord
    lea r8, [bl_xs]
    mov [r8 + rbx * 4], eax
    lea r8, [bl_fx]
    mov [r8 + rbx * 4], edx
    inc ebx
    inc ecx
    jmp .cx
.cxd:
    mov r15d, [rsp + 8]         ; riga
.row:
    cmp r15d, [rsp + 12]
    jae .out
    mov eax, r15d
    sub eax, [ap_bl_y]
    push rcx
    mov ecx, 1                  ; verticale
    call src_coord
    pop rcx
    mov edx, [ap_bl_sh]
    call clamp_coord
    mov [rsp + 16], eax         ; riga della sorgente
    mov [rsp + 20], edx         ; frazione (0..256), rsp+24 riga seguente
    inc eax
    cmp eax, [ap_bl_sh]
    jb .ny
    dec eax
.ny:
    mov [rsp + 24], eax
    mov eax, r15d               ; destinazione
    imul eax, [win_w]
    add eax, [rsp]
    mov r14, [pix]
    lea r14, [r14 + rax * 4]
    mov eax, [rsp + 16]
    mov r8d, [ap_bl_sw]
    imul rax, r8
    mov r12, [ap_bl_src]
    lea r12, [r12 + rax * 4]    ; riga della sorgente
    mov eax, [rsp + 24]
    mov r8d, [ap_bl_sw]
    imul rax, r8
    mov r13, [ap_bl_src]
    lea r13, [r13 + rax * 4]    ; riga seguente
    mov ecx, [rsp + 4]
    sub ecx, [rsp]
    xor ebx, ebx
.px:
    cmp ebx, ecx
    jae .rn
    lea r8, [bl_xs]
    mov eax, [r8 + rbx * 4]
    mov edx, [r12 + rax * 4]
    cmp dword [ap_bl_q], 0
    je .put
    ; bilineare: p00 p10 / p01 p11
    lea r8, [bl_fx]
    mov r9d, [r8 + rbx * 4]     ; fx
    mov r10d, eax
    inc r10d
    cmp r10d, [ap_bl_sw]
    jb .nx
    mov r10d, eax
.nx:
    mov esi, [r12 + r10 * 4]
    call lerp                   ; edx, esi, r9d -> edx
    mov edi, edx
    mov edx, [r13 + rax * 4]
    mov esi, [r13 + r10 * 4]
    call lerp
    mov esi, edx
    mov edx, edi
    mov r9d, [rsp + 20]
    call lerp
.put:
    cmp dword [ap_bl_alpha], 0
    je .st
    mov eax, edx
    shr eax, 24
    cmp eax, 255
    je .st
    mov esi, edx                ; sotto * (255 - a) + sopra * a
    mov edx, [r14 + rbx * 4]
    lea r9d, [rax + 1]
    call lerp
.st:
    or edx, 0xFF000000
    mov [r14 + rbx * 4], edx
    inc ebx
    jmp .px
.rn:
    inc r15d
    jmp .row
.out:
    add rsp, 40
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; src_coord: eax = posizione nel rettangolo di arrivo, ecx = 0 orizzontale / 1 verticale
;   -> rax = posizione nella sorgente in 24.8 (con segno)
src_coord:
    push rcx
    movsxd rax, eax
    mov r8d, [ap_bl_sw]
    mov r9d, [ap_bl_w]
    test ecx, ecx
    jz .h
    mov r8d, [ap_bl_sh]
    mov r9d, [ap_bl_h]
.h:
    cmp dword [ap_bl_q], 0
    je .near
    ; ((2p + 1) * s * 128) / d - 128
    lea rax, [rax * 2 + 1]
    imul rax, r8
    shl rax, 7
    cqo
    idiv r9
    sub rax, 128
    pop rcx
    ret
.near:
    imul rax, r8
    shl rax, 8
    cqo
    idiv r9
    pop rcx
    ret

; clamp_coord: rax = 24.8, edx = misura -> eax = indice in [0, misura), edx = frazione 0..256
clamp_coord:
    test rax, rax
    jns .p
    xor eax, eax
    xor edx, edx
    ret
.p:
    mov r8, rax
    shr r8, 8
    cmp r8d, edx
    jb .in
    lea eax, [rdx - 1]
    xor edx, edx
    ret
.in:
    and eax, 255
    mov edx, eax
    mov eax, r8d
    ret

; lerp: edx = a, esi = b, r9d = f (0..256) -> edx = a + (b - a) * f / 256, canale per canale
lerp:
    push rax
    push rcx
    push r11
    mov eax, 256
    sub eax, r9d                ; 256 - f
    mov ecx, edx
    and ecx, 0x00FF00FF
    imul rcx, rax
    mov r11d, esi
    and r11d, 0x00FF00FF
    imul r11, r9
    add rcx, r11
    shr rcx, 8
    and ecx, 0x00FF00FF
    shr edx, 8
    and edx, 0x00FF00FF
    imul rdx, rax
    mov r11d, esi
    shr r11d, 8
    and r11d, 0x00FF00FF
    imul r11, r9
    add rdx, r11
    and edx, 0xFF00FF00
    or edx, ecx
    pop r11
    pop rcx
    pop rax
    ret

; ---------------------------------------------------------------- numeri e tempi
; ap_fmt_num: rdi = buffer, eax = numero (>= 0) -> rax = byte scritti
ap_fmt_num:
    push rbx
    mov rbx, rdi
    sub rsp, 24
    lea rsi, [rsp + 23]
    mov ecx, 10
.d:
    xor edx, edx
    div ecx
    add dl, '0'
    mov [rsi], dl
    dec rsi
    test eax, eax
    jnz .d
    inc rsi
    lea rcx, [rsp + 24]
    sub rcx, rsi
    mov rax, rcx
    mov rdi, rbx
    rep movsb
    add rsp, 24
    pop rbx
    ret

; ap_fmt_time: rdi = buffer, eax = secondi -> rax = byte ("m:ss" o "h:mm:ss")
ap_fmt_time:
    push rbx
    push r12
    mov r12, rdi
    mov rbx, rdi
    xor edx, edx
    mov ecx, 60
    div ecx
    push rdx                    ; secondi
    xor edx, edx
    div ecx                     ; eax ore, edx minuti
    push rdx
    test eax, eax
    jz .m
    mov rdi, rbx
    call ap_fmt_num
    add rbx, rax
    mov byte [rbx], ':'
    inc rbx
    pop rax
    call .two
    jmp .s
.m:
    pop rax
    mov rdi, rbx
    call ap_fmt_num
    add rbx, rax
.s:
    mov byte [rbx], ':'
    inc rbx
    pop rax
    call .two
    mov rax, rbx
    sub rax, r12
    pop r12
    pop rbx
    ret
.two:
    xor edx, edx
    mov ecx, 10
    div ecx
    add al, '0'
    add dl, '0'
    mov [rbx], al
    mov [rbx + 1], dl
    add rbx, 2
    ret

; ---------------------------------------------------------------- file e cartelle
; ap_basename: rdi = percorso -> rax = nome dopo l'ultima '/'
ap_basename:
    mov rax, rdi
.l:
    mov cl, [rdi]
    test cl, cl
    jz .r
    inc rdi
    cmp cl, '/'
    jne .l
    cmp byte [rdi], 0
    je .r
    mov rax, rdi
    jmp .l
.r:
    ret

; ap_ext_is: rdi = nome, rsi = estensioni minuscole separate da zero, finite da un altro zero
;   -> eax = 1 se il nome finisce con ".estensione" (senza badare alle maiuscole)
ap_ext_is:
    push rbx
    mov rbx, rdi
    call cstr_len
    lea r8, [rbx + rax]         ; fine del nome
.e:
    cmp byte [rsi], 0
    je .no
    mov rdi, rsi
    call cstr_len
    mov rcx, rax                ; lunghezza dell'estensione
    lea rdx, [r8 - 1]
    sub rdx, rcx                ; dove dovrebbe stare il punto
    cmp rdx, rbx
    jb .nx
    cmp byte [rdx], '.'
    jne .nx
    inc rdx
    xor r9d, r9d
.c:
    cmp r9, rcx
    jae .yes
    mov al, [rdx + r9]
    cmp al, 'A'
    jb .c1
    cmp al, 'Z'
    ja .c1
    or al, 0x20
.c1:
    cmp al, [rsi + r9]
    jne .nx
    inc r9
    jmp .c
.nx:
    lea rsi, [rsi + rcx + 1]
    jmp .e
.yes:
    mov eax, 1
    pop rbx
    ret
.no:
    xor eax, eax
    pop rbx
    ret

; ap_shared: rdi = byte -> rax = memoria anonima condivisa coi figli (pagine pigre), 0 se no
ap_shared:
    mov rsi, rdi
    xor edi, edi
    mov edx, 3
    mov r10d, 0x4021            ; MAP_SHARED | MAP_ANONYMOUS | MAP_NORESERVE
    mov r8, -1
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    jb .r
    xor eax, eax
.r:
    ret

; ap_list_dir: rdi = file o cartella, rsi = estensioni (come ap_ext_is)
;   -> ap_files/ap_nfiles: i file della cartella con quelle estensioni, in ordine di nome (senza badare
;   alle maiuscole); ap_cur = indice del file dato (0 se era una cartella o non e' in elenco).
;   eax = file trovati. Memoria: perm_alloc (resta per tutta la vita del programma)
ap_list_dir:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 168
    mov r12, rdi
    mov r13, rsi
    mov dword [ap_nfiles], 0
    mov dword [ap_cur], 0
    mov edi, LMAX * 8
    call perm_alloc
    mov [ap_files], rax
    ; e' una cartella? stat
    mov rdi, r12
    lea rsi, [rsp + 16]
    SYS 4
    test eax, eax
    js .file
    mov eax, [rsp + 16 + 24]    ; st_mode
    and eax, 0xF000
    cmp eax, 0x4000
    jne .file
    mov r14, r12                ; cartella = percorso dato
    mov rdi, r12
    call cstr_len
    mov r15, rax
    xor ebp, ebp                ; nessun file scelto
    jmp .open
.file:
    mov rdi, r12                ; cartella = tutto fino all'ultima '/'
    call ap_basename
    mov rbp, rax
    mov r15, rax
    sub r15, r12
    mov r14, r12
    test r15, r15
    jnz .open
    lea r14, [s_dot]            ; nessuna '/': la cartella corrente
.open:
    ; percorso della cartella in [rsp+8] (stringa C)
    lea rdi, [r15 + 2]
    call perm_alloc
    mov rbx, rax
    mov rdi, rax
    mov rsi, r14
    mov rcx, r15
    cmp r14, r12
    je .cp
    mov ecx, 1
.cp:
    mov r15, rcx
    rep movsb
    mov byte [rdi], 0
    mov [rsp + 8], rbx
    mov rdi, rbx
    mov esi, 0x10000            ; O_RDONLY | O_DIRECTORY
    SYS 2
    test eax, eax
    js .only
    mov [rsp], eax
.rd:
    mov edi, [rsp]
    lea rsi, [dent_buf]
    mov edx, 32768
    SYS 217                     ; getdents64
    test eax, eax
    jle .close
    mov r14d, eax
    xor ebx, ebx
.ent:
    cmp ebx, r14d
    jae .rd
    lea rax, [dent_buf]
    add rax, rbx
    movzx ecx, word [rax + 16]
    add ebx, ecx
    lea rdi, [rax + 19]
    cmp byte [rdi], '.'         ; niente nascosti
    je .ent
    push rdi
    mov rsi, r13
    call ap_ext_is
    pop rdi
    test eax, eax
    jz .ent
    cmp dword [ap_nfiles], LMAX
    jae .ent
    push rdi                    ; percorso completo: cartella/nome
    call cstr_len
    lea rdi, [rax + r15 + 2]
    call perm_alloc
    pop rsi
    mov rdi, rax
    mov ecx, [ap_nfiles]
    mov rdx, [ap_files]
    mov [rdx + rcx * 8], rax
    inc dword [ap_nfiles]
    push rsi
    mov rsi, [rsp + 16]         ; la cartella ([rsp + 8] prima del push)
    mov rcx, r15
    rep movsb
    pop rsi
    cmp byte [rdi - 1], '/'
    je .cn
    mov byte [rdi], '/'
    inc rdi
.cn:
    lodsb
    stosb
    test al, al
    jnz .cn
    jmp .ent
.close:
    mov edi, [rsp]
    SYS 3
.only:
    test rbp, rbp               ; un file dato che non e' tra quelli trovati: si aggiunge
    jz .sort
    mov rdi, rbp
    call .find
    jns .sort
    mov ecx, [ap_nfiles]
    mov rdx, [ap_files]
    mov [rdx + rcx * 8], r12
    inc dword [ap_nfiles]
.sort:
    call sort_files
    test rbp, rbp
    jz .done
    mov rdi, rbp
    call .find
    js .done
    mov [ap_cur], eax
.done:
    mov eax, [ap_nfiles]
    add rsp, 168
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.find:                          ; rdi = nome base -> eax = indice (SF se manca)
    push rbx
    push r12
    mov r12, rdi
    xor ebx, ebx
.fl:
    cmp ebx, [ap_nfiles]
    jae .fno
    mov rax, [ap_files]
    mov rdi, [rax + rbx * 8]
    call ap_basename
    mov rsi, rax
    mov rdi, r12
.fc:
    mov al, [rsi]
    cmp al, [rdi]
    jne .fn
    test al, al
    jz .fy
    inc rsi
    inc rdi
    jmp .fc
.fn:
    inc ebx
    jmp .fl
.fy:
    mov eax, ebx
    test eax, eax
    pop r12
    pop rbx
    ret
.fno:
    mov eax, -1
    test eax, eax
    pop r12
    pop rbx
    ret

; sort_files: ordinamento Shell di ap_files per nome base, senza badare alle maiuscole
sort_files:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov r14, [ap_files]
    mov ebp, [ap_nfiles]
    mov ebx, ebp
.gap:
    shr ebx, 1
    jz .d
    mov r12d, ebx               ; i
.i:
    cmp r12d, ebp
    jae .gap
    mov r13d, r12d              ; j
.j:
    cmp r13d, ebx
    jb .ni
    mov eax, r13d
    sub eax, ebx
    mov rdi, [r14 + rax * 8]
    mov rsi, [r14 + r13 * 8]
    call name_cmp
    jle .ni
    mov eax, r13d
    sub eax, ebx
    mov rdi, [r14 + rax * 8]
    mov rsi, [r14 + r13 * 8]
    mov [r14 + rax * 8], rsi
    mov [r14 + r13 * 8], rdi
    sub r13d, ebx
    jmp .j
.ni:
    inc r12d
    jmp .i
.d:
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

name_cmp:                       ; rdi, rsi = percorsi -> flag come cmp(a, b) (nomi senza maiuscole)
    push rsi
    call ap_basename
    pop rdi
    push rax
    call ap_basename
    mov rsi, rax
    pop rdi
.l:
    movzx eax, byte [rdi]
    movzx ecx, byte [rsi]
    cmp eax, 'A'
    jb .a
    cmp eax, 'Z'
    ja .a
    or eax, 0x20
.a:
    cmp ecx, 'A'
    jb .b
    cmp ecx, 'Z'
    ja .b
    or ecx, 0x20
.b:
    cmp eax, ecx
    jne .r
    test eax, eax
    jz .r
    inc rdi
    inc rsi
    jmp .l
.r:
    ret

section .rodata
s_dot:  db "."
section .bss
dent_buf:   resb 32768
