; =============================================================================
;  Girino - loto.asm: Loto, il visualizzatore di immagini
;
;    loto [file|cartella]          la finestra
;    loto --shot FILE [L A] > raw  disegna senza finestra (larghezza, altezza e pixel ARGB, come --shot)
;
;  PNG, JPEG, GIF (anche animate), WebP, SVG, BMP, ICO: i decodificatori di girino (img_decode).
;  La decodifica la fa un processo figlio, in una memoria condivisa (due zone: si decodifica nell'altra
;  mentre si guarda quella attuale); la finestra resta viva e il figlio di un'immagine lasciata a meta'
;  si ferma. Vista: adatta alla finestra (mai ingrandita) o zoom libero, trascinamento, rotazione a
;  passi di 90 gradi, schermo intero. Le frecce passano all'immagine precedente/seguente della cartella.
; =============================================================================
bits 64
default rel
%include "g.inc"

extern ap_open, ap_run, ap_title, ap_fullscreen, ap_dirty, ap_quit, ap_now
extern ap_w, ap_h, ap_ptr_x, ap_ptr_y, ap_mods, ap_btn, ap_dbl, ap_full, ap_xfd
extern ap_cb_draw, ap_cb_key, ap_cb_button, ap_cb_motion, ap_cb_wheel, ap_cb_tick, ap_cb_xfd
extern ap_rect, ap_text, ap_textz, ap_textw, ap_maxw, ap_icon, ap_button
extern ap_zone_reset, ap_zone_add, ap_zone_hit
extern ap_blit, ap_bl_src, ap_bl_sw, ap_bl_sh, ap_bl_x, ap_bl_y, ap_bl_w, ap_bl_h, ap_bl_q, ap_bl_alpha
extern ap_fmt_num, ap_shot, ap_list_dir, ap_files, ap_nfiles, ap_cur, ap_basename, ap_shared
extern clip_y0, clip_y1
extern read_file, img_decode, anim_find, page_reset, cstr_len, parse_uint

global loto_main, loto_exts

SHM_SZ      equ 256 << 20       ; una zona: intestazione e fotogrammi
HDR         equ 4096
H_ST        equ 0               ; 0 in corso, 1 pronta, 2 errore
H_W         equ 4
H_H         equ 8
H_N         equ 12              ; fotogrammi
H_FSZ       equ 16              ; byte di un fotogramma
H_DEL       equ 64              ; tempi dei fotogrammi (ms, dword)
NF_MAX      equ 512
TB          equ 40              ; barra in alto
BTN         equ 32
C_BAR       equ 0x2E6B3F
C_BG        equ 0x1B1F1C
C_BTN       equ 0x3E8A54
Z_PREV      equ 1
Z_NEXT      equ 2
Z_ZOUT      equ 3
Z_ZIN       equ 4
Z_FIT       equ 5
Z_ONE       equ 6
Z_ROT       equ 7
Z_FULL      equ 8

section .rodata
loto_exts:  db "png", 0, "jpg", 0, "jpeg", 0, "jpe", 0, "gif", 0, "webp", 0, "svg", 0, "bmp", 0, "ico", 0, 0
s_shot:     db "--shot", 0
s_title:    db "Loto", 0
s_appid:    db "loto", 0
s_sfx:      db " - Loto", 0
s_load:     db "Caricamento...", 0
s_err:      db "Non riesco a leggere questa immagine", 0
s_none:     db "Nessuna immagine", 0
s_hint:     db "loto FILE o CARTELLA: PNG, JPEG, GIF, WebP, SVG", 0
s_x:        db " x ", 0
s_sep:      db "   ", 0
s_pct:      db "%", 0
s_slash:    db "/", 0

section .bss
alignb 8
zone:       resq 2              ; le due zone condivise
zcur:       resd 1              ; zona mostrata (0/1)
zready:     resd 1              ; 1 = la zona mostrata ha un'immagine
loading:    resd 1              ; 1 = un figlio sta decodificando nell'altra zona
lpid:       resd 1
lpipe:      resd 2
fr:         resd 1              ; fotogramma mostrato
alignb 8
next_at:    resq 1
rbuf:       resq 1              ; fotogramma ruotato
rbuf_cap:   resq 1
rb_key:     resd 1              ; fotogramma*4 + rotazione di rbuf (-1 nessuno)
rot:        resd 1
fit:        resd 1              ; 1 = adatta alla finestra
zk:         resd 1              ; scala in 1/1024
ox:         resd 1              ; immagine rispetto alla vista
oy:         resd 1
drag:       resd 1
dx0:        resd 1
dy0:        resd 1
ox0:        resd 1
oy0:        resd 1
img_cw:       resd 1              ; immagine come si vede (dopo la rotazione)
img_ch:       resd 1
cpix:       resq 1
shotmode:   resd 1
mip_key:    resd 1              ; per quale fotogramma/rotazione sono le riduzioni (-1 nessuno)
mip_n:      resd 1
mip_w:      resd 8
mip_h:      resd 8
alignb 8
mip_pix:    resq 8              ; riduzioni a meta', a un quarto... (per rimpicciolire senza seghettature)
tbuf:       resb 512
tlen:       resd 1

section .text

; loto_main: edi = argc, rsi = argv
loto_main:
    push rbx
    push r12
    push r13
    mov r12d, edi
    mov r13, rsi
    mov dword [rb_key], -1
    mov dword [mip_key], -1
    mov dword [fit], 1
    mov dword [zk], 1024
    mov edi, SHM_SZ
    call ap_shared
    mov [zone], rax
    mov edi, SHM_SZ
    call ap_shared
    mov [zone + 8], rax
    test rax, rax
    jz .bye
    lea rax, [draw]
    mov [ap_cb_draw], rax
    lea rax, [on_key]
    mov [ap_cb_key], rax
    lea rax, [on_button]
    mov [ap_cb_button], rax
    lea rax, [on_motion]
    mov [ap_cb_motion], rax
    lea rax, [on_wheel]
    mov [ap_cb_wheel], rax
    lea rax, [on_tick]
    mov [ap_cb_tick], rax
    lea rax, [on_child]
    mov [ap_cb_xfd], rax
    cmp r12d, 3                 ; loto --shot FILE [L A]
    jb .win
    mov rdi, [r13 + 8]
    lea rsi, [s_shot]
    call streq
    jnz .win
    mov dword [shotmode], 1
    mov rdi, [r13 + 16]
    lea rsi, [loto_exts]
    call ap_list_dir
    mov rdi, [zone]             ; decodifica qui, subito
    mov rsi, [r13 + 16]
    call decode_into
    mov dword [zcur], 0
    call take
    mov ebx, 800
    mov r14d, 600
    cmp r12d, 5
    jb .sh
    mov rdi, [r13 + 24]
    call num_arg
    mov ebx, eax
    mov rdi, [r13 + 32]
    call num_arg
    mov r14d, eax
.sh:
    mov edi, ebx
    mov esi, r14d
    call ap_shot
    jmp .bye
.win:
    cmp r12d, 2
    jb .nof
    mov rdi, [r13 + 8]
    lea rsi, [loto_exts]
    call ap_list_dir
.nof:
    lea rdi, [s_title]
    lea rsi, [s_appid]
    mov edx, 800
    mov ecx, 600
    call ap_open
    test eax, eax
    jnz .bye
    call start_load
    call ap_run
.bye:
    xor edi, edi
    SYS 231

streq:                          ; rdi, rsi = stringhe C -> ZF se uguali
.l:
    mov al, [rdi]
    cmp al, [rsi]
    jne .r
    test al, al
    jz .r
    inc rdi
    inc rsi
    jmp .l
.r:
    ret

num_arg:                        ; rdi = stringa C -> eax (almeno 64, al piu' 4096)
    push rdi
    call cstr_len
    pop rsi
    lea rdx, [rsi + rax]
    call parse_uint
    cmp eax, 64
    jge .a
    mov eax, 64
.a:
    cmp eax, 4096
    jle .b
    mov eax, 4096
.b:
    ret

; ---------------------------------------------------------------- decodifica
; decode_into: rdi = zona, rsi = percorso: legge, decodifica e copia i fotogrammi nella zona
decode_into:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov dword [rbx + H_ST], 0
    mov rdi, rsi
    call read_file
    test rax, rax
    jz .err
    mov rdi, rax
    mov rsi, rdx
    call img_decode
    test rax, rax
    jz .err
    mov [rbx + H_W], edx
    mov [rbx + H_H], ecx
    mov r12, rax                ; primo fotogramma
    imul edx, ecx
    shl rdx, 2
    mov r14, rdx                ; byte di un fotogramma
    mov r13d, 1                 ; fotogrammi
    xor r15d, r15d              ; tempi
    mov rdi, rax
    call anim_find
    test rax, rax
    jz .one
    mov r12, rax
    mov r13d, ecx
    mov r15, rdx
    mov r14d, r8d
.one:
    cmp r13d, NF_MAX
    jbe .n1
    mov r13d, NF_MAX
.n1:
    mov rax, SHM_SZ - HDR       ; quanti ci stanno
    xor edx, edx
    div r14
    cmp r13, rax
    jbe .n2
    mov r13d, eax
.n2:
    test r13d, r13d
    jz .err
    mov [rbx + H_N], r13d
    mov [rbx + H_FSZ], r14d
    xor ecx, ecx
.dl:
    cmp ecx, r13d
    jae .dd
    mov eax, 100
    test r15, r15
    jz .ds
    mov eax, [r15 + rcx * 4]
.ds:
    mov [rbx + H_DEL + rcx * 4], eax
    inc ecx
    jmp .dl
.dd:
    lea rdi, [rbx + HDR]
    mov rsi, r12
    mov rcx, r14
    imul rcx, r13
    shr rcx, 3
    rep movsq
    mov dword [rbx + H_ST], 1
    jmp .out
.err:
    mov dword [rbx + H_ST], 2
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; start_load: ferma un figlio in corso e ne fa partire uno per ap_files[ap_cur] nell'altra zona
start_load:
    push rbx
    call stop_load
    cmp dword [ap_nfiles], 0
    je .r
    call set_title
    lea rdi, [lpipe]            ; pipe2(O_CLOEXEC)
    mov esi, 0x80000
    SYS 293
    test eax, eax
    js .r
    mov eax, [zcur]
    xor eax, 1
    mov rbx, [zone + rax * 8]
    mov dword [rbx + H_ST], 0
    SYS 57
    test eax, eax
    js .r
    jz .child
    mov [lpid], eax
    mov dword [loading], 1
    mov edi, [lpipe + 4]
    SYS 3
    mov eax, [lpipe]
    mov [ap_xfd], eax
    mov byte [ap_dirty], 1
.r:
    pop rbx
    ret
.child:
    mov ecx, [ap_cur]
    mov rax, [ap_files]
    mov rsi, [rax + rcx * 8]
    mov rdi, rbx
    call decode_into
    mov edi, [lpipe + 4]
    lea rsi, [lpipe]
    mov edx, 1
    SYS 1
    xor edi, edi
    SYS 231

stop_load:
    cmp dword [loading], 0
    je .r
    mov edi, [lpid]
    mov esi, 9
    SYS 62
    call reap
.r:
    ret

reap:                           ; il figlio ha finito (o e' stato fermato): via descrittore e zombie
    mov edi, [lpid]
    xor esi, esi
    xor edx, edx
    xor r10d, r10d
    SYS 61
    mov edi, [lpipe]
    SYS 3
    mov dword [ap_xfd], -1
    mov dword [loading], 0
    ret

on_child:                       ; il figlio ha scritto: l'immagine e' pronta (o guasta)
    call reap
    xor dword [zcur], 1
    call take
    mov byte [ap_dirty], 1
    ret

; take: la zona zcur diventa l'immagine mostrata: vista adatta, rotazione 0, primo fotogramma
take:
    mov eax, [zcur]
    mov rax, [zone + rax * 8]
    xor ecx, ecx
    cmp dword [rax + H_ST], 1
    sete cl
    mov [zready], ecx
    mov dword [fr], 0
    mov dword [rot], 0
    mov dword [fit], 1
    mov dword [rb_key], -1
    call mip_free
    call ap_now
    mov rcx, [zone]
    mov edx, [zcur]
    mov rcx, [zone + rdx * 8]
    mov edx, [rcx + H_DEL]
    call fix_delay
    add rax, rdx
    mov [next_at], rax
    ret

fix_delay:                      ; edx = ms del fotogramma -> edx (come i browser: sotto 20 ms vale 100)
    cmp edx, 20
    jae .r
    mov edx, 100
.r:
    ret

set_title:
    push rbx
    mov ecx, [ap_cur]
    mov rax, [ap_files]
    mov rdi, [rax + rcx * 8]
    call ap_basename
    mov rsi, rax
    lea rdi, [tbuf]
    mov ecx, 400
.c:
    lodsb
    test al, al
    jz .d
    stosb
    loop .c
.d:
    lea rsi, [s_sfx]
.e:
    lodsb
    stosb
    test al, al
    jnz .e
    lea rdi, [tbuf]
    call ap_title
    pop rbx
    ret

; ---------------------------------------------------------------- vista
; frame_pix: -> cpix, cw, ch: il fotogramma corrente come si vede (ruotato se serve); CF se niente
frame_pix:
    push rbx
    push r12
    push r13
    push r14
    push r15
    cmp dword [zready], 0
    je .none
    mov eax, [zcur]
    mov rbx, [zone + rax * 8]
    mov r12d, [rbx + H_W]
    mov r13d, [rbx + H_H]
    mov eax, [fr]
    imul eax, [rbx + H_FSZ]
    lea r14, [rbx + HDR + rax]  ; pixel del fotogramma
    cmp dword [rot], 0
    jne .rot
    mov [cpix], r14
    mov [img_cw], r12d
    mov [img_ch], r13d
    jmp .ok
.rot:
    mov eax, [fr]
    shl eax, 2
    or eax, [rot]
    mov ecx, r12d
    mov edx, r13d
    test dword [rot], 1
    jz .sz
    xchg ecx, edx
.sz:
    mov [img_cw], ecx
    mov [img_ch], edx
    cmp eax, [rb_key]
    je .have
    mov [rb_key], eax
    mov eax, r12d
    imul rax, r13
    shl rax, 2
    cmp rax, [rbuf_cap]
    jbe .big
    push rax
    mov rdi, [rbuf]             ; vecchio buffer: via
    test rdi, rdi
    jz .nb
    mov rsi, [rbuf_cap]
    SYS 11
.nb:
    pop rsi
    add rsi, 0xFFFF
    and rsi, -65536
    mov [rbuf_cap], rsi
    xor edi, edi
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    jb .mk
    mov qword [rbuf_cap], 0
    mov qword [rbuf], 0
    jmp .none
.mk:
    mov [rbuf], rax
.big:
    ; per ogni pixel di arrivo (x, y) in cw x ch: la sorgente
    mov rdi, [rbuf]
    xor r15d, r15d              ; y
.ry:
    cmp r15d, [img_ch]
    jae .have
    xor ecx, ecx                ; x
.rx:
    cmp ecx, [img_cw]
    jae .rn
    mov eax, [rot]
    cmp eax, 1
    je .r1
    cmp eax, 2
    je .r2
    ; 270: sorgente (w-1-y, x)
    mov eax, ecx
    imul eax, r12d
    add eax, r12d
    dec eax
    sub eax, r15d
    jmp .rg
.r1:                            ; 90 a destra: sorgente (y, h-1-x)
    mov eax, r13d
    dec eax
    sub eax, ecx
    imul eax, r12d
    add eax, r15d
    jmp .rg
.r2:                            ; 180: (w-1-x, h-1-y)
    mov eax, r13d
    dec eax
    sub eax, r15d
    imul eax, r12d
    add eax, r12d
    dec eax
    sub eax, ecx
.rg:
    mov eax, [r14 + rax * 4]
    stosd
    inc ecx
    jmp .rx
.rn:
    inc r15d
    jmp .ry
.have:
    mov rax, [rbuf]
    mov [cpix], rax
.ok:
    clc
    jmp .out
.none:
    stc
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

view_top:                       ; -> eax = altezza della barra (0 a schermo intero)
    xor eax, eax
    cmp byte [ap_full], 0
    jne .r
    mov eax, TB
.r:
    ret

; use_mip: sotto meta' grandezza si parte da una riduzione (media di 2x2, ripetuta) invece che
; dall'originale: la bilineare da sola salta pixel e le righe sottili diventano seghettate
use_mip:
    push rbx
    push r12
    push r13
    mov eax, [fr]
    shl eax, 2
    or eax, [rot]
    cmp eax, [mip_key]
    je .have
    push rax
    call mip_free
    pop rax
    mov [mip_key], eax
.have:
    mov ebx, [zk]
    xor r12d, r12d              ; livello
.lv:
    cmp ebx, 512
    jae .got
    cmp r12d, 7
    jae .got
    shl ebx, 1
    inc r12d
    jmp .lv
.got:
    test r12d, r12d
    jz .out
    ; si costruiscono i livelli che mancano
.mk:
    cmp [mip_n], r12d
    jae .use
    mov eax, [mip_n]
    test eax, eax
    jnz .from
    mov rdi, [cpix]
    mov esi, [img_cw]
    mov edx, [img_ch]
    jmp .h
.from:
    dec eax
    mov rdi, [mip_pix + rax * 8]
    mov esi, [mip_w + rax * 4]
    mov edx, [mip_h + rax * 4]
.h:
    cmp esi, 2
    jb .use
    cmp edx, 2
    jb .use
    call halve
    test rax, rax
    jz .use
    mov ecx, [mip_n]
    mov [mip_pix + rcx * 8], rax
    mov [mip_w + rcx * 4], edx
    mov [mip_h + rcx * 4], esi
    inc dword [mip_n]
    jmp .mk
.use:
    mov eax, [mip_n]
    cmp r12d, eax
    jbe .u
    mov r12d, eax
.u:
    test r12d, r12d
    jz .out
    dec r12d
    mov rax, [mip_pix + r12 * 8]
    mov [ap_bl_src], rax
    mov eax, [mip_w + r12 * 4]
    mov [ap_bl_sw], eax
    mov eax, [mip_h + r12 * 4]
    mov [ap_bl_sh], eax
.out:
    pop r13
    pop r12
    pop rbx
    ret

mip_free:
    push rbx
    xor ebx, ebx
.l:
    cmp ebx, [mip_n]
    jae .d
    mov rdi, [mip_pix + rbx * 8]
    mov esi, [mip_w + rbx * 4]
    imul esi, [mip_h + rbx * 4]
    shl rsi, 2
    add rsi, 4095
    and rsi, -4096
    SYS 11
    inc ebx
    jmp .l
.d:
    mov dword [mip_n], 0
    mov dword [mip_key], -1
    pop rbx
    ret

; halve: rdi = pixel, esi = w, edx = h -> rax = nuovi pixel (w/2 x h/2, media di 2x2), edx = w/2, esi = h/2
halve:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    mov r14d, edx
    shr esi, 1
    shr edx, 1
    mov ebx, esi
    mov ebp, edx
    imul esi, edx
    shl rsi, 2
    add rsi, 4095
    and rsi, -4096
    xor edi, edi
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    jb .ok
    xor eax, eax
    jmp .out
.ok:
    mov r15, rax
    mov rdi, rax
    xor r8d, r8d                ; y
.y:
    cmp r8d, ebp
    jae .done
    lea eax, [r8 * 2]
    imul rax, r13
    lea rsi, [r12 + rax * 4]    ; riga 2y
    lea r9, [rsi + r13 * 4]     ; riga 2y+1
    xor ecx, ecx
.x:
    cmp ecx, ebx
    jae .yn
    ; somma per canale di 4 pixel: (rb e ag separati, 10 bit per canale bastano)
    mov eax, [rsi + rcx * 8]
    mov edx, [rsi + rcx * 8 + 4]
    mov r10d, [r9 + rcx * 8]
    mov r11d, [r9 + rcx * 8 + 4]
    push rbx
    mov ebx, eax
    and ebx, 0x00FF00FF
    push rbp
    mov ebp, edx
    and ebp, 0x00FF00FF
    add ebx, ebp
    mov ebp, r10d
    and ebp, 0x00FF00FF
    add ebx, ebp
    mov ebp, r11d
    and ebp, 0x00FF00FF
    add ebx, ebp
    add ebx, 0x00020002
    shr ebx, 2
    and ebx, 0x00FF00FF
    shr eax, 8
    and eax, 0x00FF00FF
    shr edx, 8
    and edx, 0x00FF00FF
    add eax, edx
    shr r10d, 8
    and r10d, 0x00FF00FF
    add eax, r10d
    shr r11d, 8
    and r11d, 0x00FF00FF
    add eax, r11d
    add eax, 0x00020002
    shl eax, 6
    and eax, 0xFF00FF00
    or eax, ebx
    pop rbp
    pop rbx
    stosd
    inc ecx
    jmp .x
.yn:
    inc r8d
    jmp .y
.done:
    mov rax, r15
    mov edx, ebx
    mov esi, ebp
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; place: cw/ch, finestra -> zk (se adatta), ox/oy centrati o tenuti dentro; eax = larghezza, edx = altezza mostrate
place:
    push rbx
    call view_top
    mov ebx, [ap_h]
    sub ebx, eax                ; altezza della vista
    cmp dword [fit], 0
    je .sc
    mov eax, [ap_w]             ; k = min(1024, vw*1024/cw, vh*1024/ch)
    shl rax, 10
    xor edx, edx
    div dword [img_cw]
    mov ecx, eax
    mov eax, ebx
    shl rax, 10
    xor edx, edx
    div dword [img_ch]
    cmp eax, ecx
    cmova eax, ecx
    cmp eax, 1024
    jbe .k
    mov eax, 1024
.k:
    cmp eax, 8
    jae .k2
    mov eax, 8
.k2:
    mov [zk], eax
.sc:
    mov eax, [img_cw]
    mov r8d, [zk]
    imul rax, r8
    shr rax, 10
    test eax, eax
    jnz .w1
    inc eax
.w1:
    mov ecx, [img_ch]
    mov r8d, [zk]
    imul rcx, r8
    shr rcx, 10
    test ecx, ecx
    jnz .h1
    inc ecx
.h1:
    ; x: se ci sta, al centro; altrimenti tra vw-dw e 0
    mov edx, [ap_w]
    sub edx, eax
    jl .xb
    sar edx, 1
    mov [ox], edx
    jmp .y
.xb:
    cmp [ox], edx
    jge .x1
    mov [ox], edx
.x1:
    cmp dword [ox], 0
    jle .y
    mov dword [ox], 0
.y:
    mov edx, ebx
    sub edx, ecx
    jl .yb
    sar edx, 1
    mov [oy], edx
    jmp .d
.yb:
    cmp [oy], edx
    jge .y1
    mov [oy], edx
.y1:
    cmp dword [oy], 0
    jle .d
    mov dword [oy], 0
.d:
    mov edx, ecx
    pop rbx
    ret

; zoom: edi = 1 ingrandisci, 0 riduci; esi, edx = punto nella vista
zoom:
    push r12
    push r13
    mov r12d, esi
    mov r13d, edx
    cmp dword [zready], 0
    je .r
    mov eax, [zk]
    test edi, edi
    jz .out
    imul eax, 5
    shr eax, 2
    jmp .go
.out:
    shl eax, 2
    xor edx, edx
    mov ecx, 5
    div ecx
.go:
    mov edi, eax
    mov esi, r12d
    mov edx, r13d
    call zoom_to
    mov byte [ap_dirty], 1
.r:
    pop r13
    pop r12
    ret

zoom_to:                        ; edi = scala, esi = x, edx = y (nella vista)
    cmp edi, 16
    jge .a
    mov edi, 16
.a:
    cmp edi, 32768
    jle .b
    mov edi, 32768
.b:
    mov r8d, [zk]
    mov dword [fit], 0
    mov [zk], edi
    movsxd rdi, edi
    mov r9d, edx
    mov eax, esi
    sub eax, [ox]
    movsxd rax, eax
    imul rax, rdi
    cqo
    idiv r8
    sub esi, eax
    mov [ox], esi
    mov eax, r9d
    sub eax, [oy]
    movsxd rax, eax
    imul rax, rdi
    cqo
    idiv r8
    sub r9d, eax
    mov [oy], r9d
    ret

center_zoom:                    ; edi = 1 / 0: zoom attorno al centro della vista
    push rdi
    call view_top
    mov edx, [ap_h]
    sub edx, eax
    shr edx, 1
    mov esi, [ap_w]
    shr esi, 1
    pop rdi
    jmp zoom

; ---------------------------------------------------------------- disegno
draw:
    push rbx
    push r12
    push r13
    push r14
    push r15
    call ap_zone_reset
    xor edi, edi
    xor esi, esi
    mov edx, [ap_w]
    mov ecx, [ap_h]
    mov r8d, C_BG
    call ap_rect
    call view_top
    mov r15d, eax               ; cima della vista
    mov [clip_y0], eax
    call frame_pix
    jc .noimg
    call place
    mov r12d, eax
    mov r13d, edx
    ; scacchiera sotto l'immagine (si vede la trasparenza)
    mov edi, [ox]
    lea esi, [r15 + 0]
    add esi, [oy]
    mov edx, r12d
    mov ecx, r13d
    call checker
    mov rax, [cpix]
    mov [ap_bl_src], rax
    mov eax, [img_cw]
    mov [ap_bl_sw], eax
    mov eax, [img_ch]
    mov [ap_bl_sh], eax
    mov eax, [ox]
    mov [ap_bl_x], eax
    mov eax, [oy]
    add eax, r15d
    mov [ap_bl_y], eax
    mov [ap_bl_w], r12d
    mov [ap_bl_h], r13d
    mov dword [ap_bl_alpha], 1
    call use_mip
    xor eax, eax                ; bilineare salvo ingrandimenti forti (pixel netti) e animazioni grandi
    cmp dword [zk], 2048
    jg .q
    mov eax, 1
.q:
    mov [ap_bl_q], eax
    call ap_blit
    jmp .bar
.noimg:
    lea rdi, [s_none]
    cmp dword [ap_nfiles], 0
    je .msg
    lea rdi, [s_load]
    cmp dword [loading], 0
    jne .msg
    lea rdi, [s_err]
.msg:
    mov rbx, rdi
    call cstr_len
    mov esi, eax
    mov rdi, rbx
    mov edx, 16
    call ap_textw
    mov edx, [ap_w]
    sub edx, eax
    sar edx, 1
    mov ecx, [ap_h]
    add ecx, r15d
    sar ecx, 1
    sub ecx, 8
    mov rdi, rbx
    mov r8d, 0xD8E0DA
    mov r9d, 16
    call ap_textz
    cmp dword [ap_nfiles], 0
    jne .bar
    lea rdi, [s_hint]
    call cstr_len
    mov esi, eax
    lea rdi, [s_hint]
    mov edx, 16
    call ap_textw
    mov edx, [ap_w]
    sub edx, eax
    sar edx, 1
    mov ecx, [ap_h]
    add ecx, r15d
    sar ecx, 1
    add ecx, 16
    lea rdi, [s_hint]
    mov r8d, 0x8A968D
    mov r9d, 16
    call ap_textz
.bar:
    mov dword [clip_y0], 0
    cmp byte [ap_full], 0
    jne .out
    call draw_bar
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; checker: edi = x, esi = y, edx = w, ecx = h: scacchi grigi da 8 px (ritagliati alla finestra)
checker:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13d, esi
    lea r14d, [rdi + rdx]
    lea r15d, [rsi + rcx]
    mov eax, [clip_y0]          ; solo la parte visibile
    cmp r13d, eax
    jge .y0
    mov r13d, eax
.y0:
    cmp r15d, [ap_h]
    jle .y1
    mov r15d, [ap_h]
.y1:
    test r12d, r12d
    jns .x0
    xor r12d, r12d
.x0:
    cmp r14d, [ap_w]
    jle .x1
    mov r14d, [ap_w]
.x1:
    mov ebx, r13d
.row:
    cmp ebx, r15d
    jge .d
    mov ebp, r12d
.col:
    cmp ebp, r14d
    jge .rn
    mov edx, ebp                ; fino al prossimo multiplo di 8
    or edx, 7
    inc edx
    cmp edx, r14d
    cmovg edx, r14d
    sub edx, ebp
    mov ecx, ebx
    or ecx, 7
    inc ecx
    cmp ecx, r15d
    cmovg ecx, r15d
    sub ecx, ebx
    mov eax, ebp
    xor eax, ebx
    mov r8d, 0x9A9A9A
    test eax, 8
    jz .c
    mov r8d, 0x6A6A6A
.c:
    mov edi, ebp
    mov esi, ebx
    push rdx
    call ap_rect
    pop rdx
    add ebp, edx
    jmp .col
.rn:
    or ebx, 7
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

draw_bar:
    push rbx
    push r12
    push r13
    xor edi, edi
    xor esi, esi
    mov edx, [ap_w]
    mov ecx, TB
    mov r8d, C_BAR
    call ap_rect
    mov edi, 4
    mov esi, 4
    mov edx, BTN
    mov ecx, 12
    mov r8d, Z_PREV
    mov r9d, C_BTN
    call ap_button
    mov edi, 40
    mov esi, 4
    mov edx, BTN
    mov ecx, 13
    mov r8d, Z_NEXT
    mov r9d, C_BTN
    call ap_button
    ; a destra: zoom -, zoom +, adatta, 1:1, ruota, schermo intero
    mov ebx, [ap_w]
    sub ebx, 6 * 36 + 4
    mov r13d, Z_ZOUT
.bl:
    mov edi, ebx
    mov esi, 4
    mov edx, BTN
    mov ecx, [.icons + r13 * 4 - 12]
    mov r8d, r13d
    mov r9d, C_BTN
    call ap_button
    add ebx, 36
    inc r13d
    cmp r13d, Z_FULL
    jbe .bl
    ; testo: nome, misure, indice, zoom
    lea rdi, [tbuf]
    mov dword [tlen], 0
    cmp dword [ap_nfiles], 0
    je .txt
    mov ecx, [ap_cur]
    mov rax, [ap_files]
    mov rdi, [rax + rcx * 8]
    call ap_basename
    mov rsi, rax
    call tput
    cmp dword [zready], 0
    je .idx
    lea rsi, [s_sep]
    call tput
    mov eax, [img_cw]
    call tnum
    lea rsi, [s_x]
    call tput
    mov eax, [img_ch]
    call tnum
    lea rsi, [s_sep]
    call tput
    mov eax, [zk]               ; percentuale
    imul eax, 100
    add eax, 512
    shr eax, 10
    call tnum
    lea rsi, [s_pct]
    call tput
.idx:
    lea rsi, [s_sep]
    call tput
    mov eax, [ap_cur]
    inc eax
    call tnum
    lea rsi, [s_slash]
    call tput
    mov eax, [ap_nfiles]
    call tnum
.txt:
    mov eax, [ap_w]
    sub eax, 6 * 36 + 4 + 80 + 12
    jg .mw
    mov eax, 1
.mw:
    mov [ap_maxw], eax
    lea rdi, [tbuf]
    mov esi, [tlen]
    mov edx, 80
    mov ecx, 12
    mov r8d, 0xFFFFFF
    mov r9d, 16
    call ap_text
    mov dword [ap_maxw], 0
    pop r13
    pop r12
    pop rbx
    ret
.icons:
    dd 9, 8, 10, 14, 11, 7

tput:                           ; rsi = stringa C in coda a tbuf
    mov eax, [tlen]
    lea rdi, [tbuf]
    add rdi, rax
.l:
    cmp dword [tlen], 500
    jae .r
    lodsb
    test al, al
    jz .r
    stosb
    inc dword [tlen]
    jmp .l
.r:
    ret

tnum:                           ; eax = numero in coda a tbuf
    mov ecx, [tlen]
    cmp ecx, 480
    jae .r
    lea rdi, [tbuf]
    add rdi, rcx
    call ap_fmt_num
    add [tlen], eax
.r:
    ret

; ---------------------------------------------------------------- eventi
go_to:                          ; edi = indice
    cmp dword [ap_nfiles], 0
    je .r
    test edi, edi
    jns .a
    mov edi, [ap_nfiles]
    dec edi
.a:
    cmp edi, [ap_nfiles]
    jb .b
    xor edi, edi
.b:
    mov [ap_cur], edi
    call start_load
.r:
    ret

go_rel:                         ; edi = +1 / -1
    cmp dword [ap_nfiles], 1
    jbe .r
    add edi, [ap_cur]
    jmp go_to
.r:
    ret

rotate:                         ; edi = 1 a destra, 3 a sinistra
    add edi, [rot]
    and edi, 3
    mov [rot], edi
    mov dword [fit], 1
    mov byte [ap_dirty], 1
    ret

toggle_full:
    movzx edi, byte [ap_full]
    xor edi, 1
    call ap_fullscreen
    mov dword [fit], 1
    ret

on_key:                         ; edi = tasto, esi = carattere
    cmp edi, 105                ; sinistra, PagSu, Backspace: indietro
    je .prev
    cmp edi, 104
    je .prev
    cmp edi, 14
    je .prev
    cmp edi, 106                ; destra, PagGiu, spazio: avanti
    je .next
    cmp edi, 109
    je .next
    cmp edi, 57
    je .next
    cmp edi, 102                ; Inizio, Fine
    je .first
    cmp edi, 107
    je .last
    cmp edi, 87                 ; F11
    je toggle_full
    cmp edi, 1                  ; Esc: esce dallo schermo intero, o chiude
    je .esc
    cmp edi, 78                 ; + e - del tastierino
    je .zin
    cmp edi, 74
    je .zout
    cmp edi, 103                ; su/giu': scorre
    je .up
    cmp edi, 108
    je .down
    test dword [ap_mods], 4     ; Ctrl-Q, Ctrl-W
    jz .ch
    cmp esi, 'q'
    je ap_quit
    cmp esi, 'w'
    je ap_quit
    ret
.ch:
    cmp esi, '+'
    je .zin
    cmp esi, '='
    je .zin
    cmp esi, '-'
    je .zout
    cmp esi, '0'
    je .fit
    cmp esi, '1'
    je .one
    cmp esi, 'r'
    je .rr
    cmp esi, 'R'
    je .rl
    cmp esi, 'f'
    je toggle_full
    cmp esi, 'q'
    je ap_quit
    ret
.prev:
    mov edi, -1
    jmp go_rel
.next:
    mov edi, 1
    jmp go_rel
.first:
    xor edi, edi
    jmp go_to
.last:
    mov edi, [ap_nfiles]
    dec edi
    jmp go_to
.esc:
    cmp byte [ap_full], 0
    jne toggle_full
    jmp ap_quit
.zin:
    mov edi, 1
    jmp center_zoom
.zout:
    xor edi, edi
    jmp center_zoom
.fit:
    mov dword [fit], 1
    mov byte [ap_dirty], 1
    ret
.one:
    call view_top
    mov edx, [ap_h]
    sub edx, eax
    shr edx, 1
    mov esi, [ap_w]
    shr esi, 1
    mov edi, 1024
    call zoom_to
    mov byte [ap_dirty], 1
    ret
.rr:
    mov edi, 1
    jmp rotate
.rl:
    mov edi, 3
    jmp rotate
.up:
    mov eax, [ap_h]
    shr eax, 3
    add [oy], eax
    mov byte [ap_dirty], 1
    ret
.down:
    mov eax, [ap_h]
    shr eax, 3
    sub [oy], eax
    mov byte [ap_dirty], 1
    ret

on_button:                      ; edi = x, esi = y, edx = tasto, ecx = premuto
    cmp edx, 0x110
    jne .r
    test ecx, ecx
    jz .up
    push rdi
    push rsi
    call ap_zone_hit
    pop rsi
    pop rdi
    test eax, eax
    jnz .zone
    call view_top
    cmp esi, eax
    jl .r
    cmp byte [ap_dbl], 0
    jne toggle_full
    mov dword [drag], 1
    mov [dx0], edi
    mov [dy0], esi
    mov eax, [ox]
    mov [ox0], eax
    mov eax, [oy]
    mov [oy0], eax
    ret
.up:
    mov dword [drag], 0
.r:
    ret
.zone:
    cmp eax, Z_PREV
    je on_key.prev
    cmp eax, Z_NEXT
    je on_key.next
    cmp eax, Z_ZOUT
    je on_key.zout
    cmp eax, Z_ZIN
    je on_key.zin
    cmp eax, Z_FIT
    je on_key.fit
    cmp eax, Z_ONE
    je on_key.one
    cmp eax, Z_ROT
    je on_key.rr
    cmp eax, Z_FULL
    je toggle_full
    ret

on_motion:                      ; edi = x, esi = y
    cmp byte [ap_full], 0       ; i pulsanti si schiariscono sotto il puntatore
    jne .d
    cmp esi, TB + 8
    jg .d
    mov byte [ap_dirty], 1
.d:
    cmp dword [drag], 0
    je .r
    cmp byte [ap_btn], 0
    je .stop
    sub edi, [dx0]
    add edi, [ox0]
    mov [ox], edi
    sub esi, [dy0]
    add esi, [oy0]
    mov [oy], esi
    mov byte [ap_dirty], 1
.r:
    ret
.stop:
    mov dword [drag], 0
    ret

on_wheel:                       ; edi = scatti (in basso = riduci)
    push rdi
    call view_top
    mov edx, [ap_ptr_y]
    sub edx, eax
    mov esi, [ap_ptr_x]
    pop rdi
    xor eax, eax
    test edi, edi
    setl al
    mov edi, eax
    jmp zoom

on_tick:                        ; GIF animate: il prossimo fotogramma -> eax = ms di attesa
    cmp dword [zready], 0
    je .none
    mov eax, [zcur]
    mov rcx, [zone + rax * 8]
    cmp dword [rcx + H_N], 1
    jbe .none
    call ap_now
    mov rdx, [next_at]
    sub rdx, rax
    jg .wait
    mov eax, [fr]               ; e' ora: avanti di uno
    inc eax
    cmp eax, [rcx + H_N]
    jb .f
    xor eax, eax
.f:
    mov [fr], eax
    mov edx, [rcx + H_DEL + rax * 4]
    call fix_delay
    add [next_at], rdx
    call ap_now                 ; molto indietro (finestra ferma): si riparte da adesso
    mov rcx, [next_at]
    sub rcx, rax
    jg .ok
    add rax, rdx
    mov [next_at], rax
.ok:
    mov byte [ap_dirty], 1
    mov eax, 1
    ret
.wait:
    mov eax, edx
    ret
.none:
    mov eax, -1
    ret
