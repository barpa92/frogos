; stagno: il file manager di Frog. Tutto in assembly, nessuna libreria:
; solo chiamate di sistema e protocollo Wayland parlato a mano.
;   - font e tastiera sono quelli del kernel (/proc/font, /proc/keymap)
;   - un solo pool di memoria condivisa grande quanto lo schermo: cambiare
;     dimensione alla finestra crea solo un wl_buffer nuovo, niente mmap
;   - si ridisegnano solo le righe cambiate, al ritmo dei frame callback
;   - una cartella = un getdents64 + un fstatat per voce, ordinamento Shell
;   stagno [cartella]
; Tasti: frecce, PagSu/PagGiu, Inizio/Fine, Invio apre, Backspace sale,
; F2 rinomina, F7 nuova cartella, Canc elimina, F4 vi, F5 ricarica,
; Ctrl-H nascosti, Ctrl-T terminale, Ctrl-Q esce, F1 aiuto; lettere: salta.
bits 64
default rel

W_MAX   equ 1024
H_MAX   equ 768
POOLSZ  equ W_MAX * H_MAX * 4
HDR     equ 26                  ; barra del percorso
ROWH    equ 20                  ; altezza di una riga
FTR     equ 22                  ; barra di stato
NAMEX   equ 32                  ; dove inizia il nome
MAXE    equ 16384               ; voci al massimo
NAMESZ  equ 1 << 20             ; byte per i nomi
MAXROWS equ 64

; oggetti Wayland (id scelti da noi)
DISPLAY    equ 1
REGISTRY   equ 2
COMPOSITOR equ 3
SHM        equ 4
WM         equ 5
SEAT       equ 6
SURFACE    equ 7
XDG        equ 8
TOP        equ 9
POINTER    equ 10
KEYBOARD   equ 11
SYNC       equ 12
FRAME      equ 13
POOL       equ 20
BUF0       equ 21

; voce: +0 posizione del nome, +4 lunghezza, +6 tipo, +8 dimensione
T_FILE  equ 0
T_DIR   equ 1
T_EXEC  equ 2
T_LINK  equ 16

; parti da ridisegnare
D_HDR   equ 1
D_FTR   equ 2
D_ALL   equ 4

; modi
M_LIST  equ 0
M_REN   equ 1
M_MKDIR equ 2
M_DEL   equ 3
M_HELP  equ 4

; colori
C_HDR   equ 0x2E6B3F
C_SEL   equ 0x2F7D4A
C_SELNF equ 0x8AA894
C_ODD   equ 0xF2F6F3
C_TEXT  equ 0x1E1E1E
C_DIM   equ 0x707870
C_FTR   equ 0xE4E8E5
C_ASK   equ 0xFFF1B8
C_ERR   equ 0xA02020

section .rodata
s_font:   db "/proc/font", 0
s_keymap: db "/proc/keymap", 0
s_xdg:    db "XDG_RUNTIME_DIR=", 0
s_fontv:  db "STAGNO_FONT=", 0
s_tmp:    db "/tmp", 0
s_wl:     db "/wayland-0", 0
s_comp:   db "wl_compositor", 0
s_shm:    db "wl_shm", 0
s_wm:     db "xdg_wm_base", 0
s_seat:   db "wl_seat", 0
s_memfd:  db "stagno", 0
s_title:  db "Stagno - ", 0
s_dot:    db ".", 0
s_dotdot: db "..", 0
s_term:   db "/bin/frogterm", 0
s_e:      db "-e", 0
s_less:   db "/bin/less", 0
s_vi:     db "/bin/vi", 0
s_girino: db "/bin/girino", 0
s_nofont: db "stagno: manca /proc/font", 10
nofont_n  equ $ - s_nofont
s_nowl:   db "stagno: nessun compositore Wayland", 10
nowl_n    equ $ - s_nowl
s_elem:   db " elementi", 0
s_elem1:  db " elemento", 0
s_hid:    db ", nascosti: ", 0
s_f1:     db "F1 aiuto", 0
s_ren:    db "Nuovo nome: ", 0
s_mk:     db "Nuova cartella: ", 0
s_del1:   db "Eliminare ", 0
s_del2:   db "? (s/n)", 0
s_open:   db "Aperto: ", 0
s_e_cd:   db "Non entro", 0
s_e_ren:  db "Non rinomino", 0
s_e_mk:   db "Non creo la cartella", 0
s_e_del:  db "Non elimino", 0
s_e_dir:  db "Non leggo la cartella", 0
s_many:   db "Troppe voci: mostrate le prime", 0
s_errno:  db ": errore ", 0
; spiegazioni per gli errori piu' comuni: numero, testo
errtab:   db 2, "non esiste", 0
          db 13, "permesso negato", 0
          db 17, "esiste gia'", 0
          db 20, "non e' una cartella", 0
          db 21, "e' una cartella", 0
          db 30, "sola lettura", 0
          db 39, "la cartella non e' vuota", 0
          db 18, "dispositivi diversi", 0
          db 22, "nome non valido", 0
          db 0
; estensioni che apre girino
exttab:   db "html", 0, "htm", 0, "png", 0, "jpg", 0, "jpeg", 0, "svg", 0, 0
help:     db "Stagno, il file manager di Frog", 0
          db "", 0
          db "Frecce, PagSu/PagGiu   muoversi", 0
          db "Inizio/Fine            prima/ultima voce", 0
          db "Invio, destra, 2 clic  apri", 0
          db "Backspace, sinistra    cartella sopra", 0
          db "clic sul percorso      vai a quella cartella", 0
          db "una lettera            salta al nome", 0
          db "F2 rinomina            F7, Ctrl-N  nuova cartella", 0
          db "Canc elimina           F4  modifica con vi", 0
          db "F5, Ctrl-R ricarica    Ctrl-H  file nascosti", 0
          db "Ctrl-T terminale qui   Ctrl-Q  esci", 0
          db "", 0
          db "Cartelle: si entra. Pagine e immagini: girino.", 0
          db "Eseguibili: frogterm. Il resto: less.", 0
          db 1
HELPW     equ 50
; Unicode -> carattere del font (CP437), per i simboli piu' comuni
umap:     dw 0xE0,0x85, 0xE8,0x8A, 0xE9,0x82, 0xEC,0x8D, 0xF2,0x95, 0xF9,0x97, 0xE7,0x87
          dw 0xC7,0x80, 0xC9,0x90, 0xFC,0x81, 0xF6,0x94, 0xE4,0x84, 0xC4,0x8E, 0xD6,0x99, 0xDC,0x9A
          dw 0xF1,0xA4, 0xD1,0xA5, 0xDF,0xE1, 0xB0,0xF8, 0xA3,0x9C, 0xA7,0x15, 0xE2,0x83, 0xEA,0x88
          dw 0xEE,0x8C, 0xF4,0x93, 0xFB,0x96, 0xE1,0xA0, 0xED,0xA1, 0xF3,0xA2, 0xFA,0xA3, 0xC0,0x41
          dw 0xC8,0x45, 0xCC,0x49, 0xD2,0x4F, 0xD9,0x55, 0x20AC,0xEE, 0xB5,0xE6, 0xAB,0xAE, 0xBB,0xAF
          dw 0x2018,0x27, 0x2019,0x27, 0x201C,0x22, 0x201D,0x22, 0x2013,0x2D, 0x2014,0x2D, 0xA0,0x20
          dw 0
units:    db "KMGT"
modkeys:  db 29, 42, 54, 56, 58, 97, 100, 125, 126, 0

section .bss
alignb 16
out:      resb 8192             ; richieste da spedire
inb:      resb 16384            ; eventi ricevuti
cbuf:     resb 128              ; dati di controllo (descrittori)
mh:       resq 7                ; msghdr
iov:      resq 2
font:     resb 4096
keytab:   resw 512              ; [4 livelli][128 tasti] -> Unicode
cwd:      resb 4096
path:     resb 4096             ; percorso assoluto da aprire / da raggiungere
want:     resb 4096             ; nome da selezionare dopo il caricamento
sbuf:     resb 512              ; costruzione dei testi
msgbuf:   resb 512
inp:      resb 256              ; riga di inserimento
statb:    resb 256
sun:      resb 112              ; sockaddr_un
pfd:      resq 1                ; pollfd
ts:       resq 2
argv:     resq 8
tment:    resq 2
gname:    resd 8                ; nomi globali del registro
dbuf:     resb 32768            ; getdents64
ents:     resb MAXE * 16
names:    resb NAMESZ
rowdirty: resb MAXROWS
alignb 8
envp:     resq 1
pix:      resq 1
rep_at:   resq 1
click_at: resq 1
outn:     resd 1
msg0:     resd 1
have:     resd 1
wlfd:     resd 1
winw:     resd 1
winh:     resd 1
pend_w:   resd 1
pend_h:   resd 1
bufid:    resd 1
clipx:    resd 1
nent:     resd 1
namen:    resd 1
nhid:     resd 1
sel:      resd 1
top:      resd 1
mode:     resd 1
inpn:     resd 1
sbn:      resd 1
msgn:     resd 1
msgcol:   resd 1
cwdn:     resd 1
mods:     resd 1
locked:   resd 1
rep_key:  resd 1
rep_rate: resd 1
rep_delay: resd 1
ptr_x:    resd 1
ptr_y:    resd 1
click_row: resd 1
dirt:     resd 1
hdr_from: resd 1                ; primo carattere del percorso mostrato
configured: resb 1
waiting:  resb 1
running:  resb 1
synced:   resb 1
hidden:   resb 1
focused:  resb 1

section .text
global _start

; ---------------------------------------------------------------- piccole utilita'
; strlen: rdi = stringa -> rax
strlen:
    mov rax, rdi
.l: cmp byte [rax], 0
    je .e
    inc rax
    jmp .l
.e: sub rax, rdi
    ret

; strcmp: rdi, rsi -> eax = 0 se uguali (zf)
strcmp:
.l: mov al, [rdi]
    cmp al, [rsi]
    jne .ne
    inc rdi
    inc rsi
    test al, al
    jnz .l
    xor eax, eax
    ret
.ne: mov eax, 1
    test eax, eax
    ret

; getenv: rdi = "NOME=" -> rax = valore o 0
getenv:
    push rbx
    push r12
    mov r12, rdi
    mov rbx, [envp]
.l: mov rsi, [rbx]
    test rsi, rsi
    jz .no
    add rbx, 8
    mov rdi, r12
.c: mov al, [rdi]
    test al, al
    jz .yes
    cmp al, [rsi]
    jne .l
    inc rdi
    inc rsi
    jmp .c
.yes: mov rax, rsi
    jmp .r
.no: xor eax, eax
.r: pop r12
    pop rbx
    ret

now_ms:
    mov eax, 228                ; clock_gettime(CLOCK_MONOTONIC)
    mov edi, 1
    lea rsi, [ts]
    syscall
    imul rax, [ts], 1000
    mov rcx, [ts + 8]
    imul rcx, rcx, 4295         ; ~ / 1000000 (moltiplica e sposta)
    shr rcx, 32
    add rax, rcx
    ret

; ---------------------------------------------------------------- testi (sbuf)
sb_reset:
    mov dword [sbn], 0
    ret
; sb_mem: rsi = byte, ecx = quanti
sb_mem:
    mov eax, [sbn]
    lea edx, [rax + rcx]
    cmp edx, 500
    jbe .ok
    mov ecx, 500
    sub ecx, eax
    mov edx, 500
.ok: lea rdi, [sbuf]
    add rdi, rax
    mov [sbn], edx
    rep movsb
    mov byte [rdi], 0
    ret
sb_str:                         ; rsi = stringa con zero
    mov rdi, rsi
    call strlen
    mov ecx, eax
    jmp sb_mem
sb_num:                         ; rax = numero
    lea rsi, [tment + 15]
    mov ecx, 10
.l: xor edx, edx
    div rcx
    add dl, '0'
    dec rsi
    mov [rsi], dl
    test rax, rax
    jnz .l
    lea rcx, [tment + 15]
    sub rcx, rsi
    jmp sb_mem
; sb_size: rax = byte -> "123 B", "1,5 K", "120 M"
sb_size:
    push rbx
    cmp rax, 1024
    jae .big
    call sb_num
    lea rsi, [.b]
    mov ecx, 2
    call sb_mem
    pop rbx
    ret
.big: xor ebx, ebx              ; unita': K
.u: cmp rax, 1024 * 1024
    jb .f
    cmp ebx, 3
    jae .f
    shr rax, 10
    inc ebx
    jmp .u
.f: imul rax, rax, 10           ; decimi di unita'
    shr rax, 10
    xor edx, edx
    mov ecx, 10
    div rcx                     ; rax = intera, rdx = decimi
    push rdx
    push rax
    call sb_num
    pop rax
    pop rdx
    cmp rax, 100
    jae .nd
    lea rsi, [sbuf]
    mov ecx, [sbn]
    mov byte [rsi + rcx], ','
    add dl, '0'
    mov [rsi + rcx + 1], dl
    add dword [sbn], 2
.nd: lea rsi, [sbuf]
    mov ecx, [sbn]
    mov byte [rsi + rcx], ' '
    lea rax, [units]
    mov al, [rax + rbx]
    mov [rsi + rcx + 1], al
    add dword [sbn], 2
    pop rbx
    ret
.b: db " B"

; sb_err: rsi = prefisso, eax = -errno -> messaggio d'errore in rosso
sb_err:
    push rbx
    mov ebx, eax
    neg ebx
    call sb_reset
    call sb_str
    lea rsi, [s_errno]
    call sb_str
    lea rsi, [errtab]
.t: movzx eax, byte [rsi]
    test eax, eax
    jz .num
    inc rsi
    cmp eax, ebx
    je .txt
.s: lodsb
    test al, al
    jnz .s
    jmp .t
.txt: sub dword [sbn], 7        ; via "errore ": resta ": " + spiegazione
    call sb_str
    jmp .done
.num: mov eax, ebx
    call sb_num
.done: mov dword [msgcol], C_ERR
    pop rbx
    jmp set_msg
; set_msg: sbuf diventa il messaggio della barra di stato
set_msg:
    mov ecx, [sbn]
    mov [msgn], ecx
    lea rsi, [sbuf]
    lea rdi, [msgbuf]
    rep movsb
    or dword [dirt], D_FTR
    ret

; ---------------------------------------------------------------- Wayland: richieste
; w_req: edi = oggetto, esi = richiesta
w_req:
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
.ok: mov [msg0], eax
    lea rdx, [out]
    mov [rdx + rax], edi
    mov [rdx + rax + 4], esi
    add eax, 8
    mov [outn], eax
    ret
w_put:                          ; edi = parola
    mov eax, [outn]
    lea rdx, [out]
    mov [rdx + rax], edi
    add eax, 4
    mov [outn], eax
    ret
w_str:                          ; rsi = stringa con zero
    mov rdi, rsi
    call strlen
    lea ecx, [rax + 1]
    mov edi, ecx
    call w_put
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
    mov qword [rdx], 20         ; CMSG_LEN(4)
    mov dword [rdx + 8], 1      ; SOL_SOCKET
    mov dword [rdx + 12], 1     ; SCM_RIGHTS
    mov [rdx + 16], edi
    mov [rsi + 32], rdx
    mov qword [rsi + 40], 24
.send: mov edi, [wlfd]
    mov edx, 0x4000             ; MSG_NOSIGNAL
    mov eax, 46                 ; sendmsg
    syscall
    test rax, rax
    js die
    mov dword [outn], 0
.r: ret

die:
    mov edi, 1
    mov eax, 231
    syscall

; ---------------------------------------------------------------- Wayland: eventi
; wl_read: -> eax = 0 se il compositore ha chiuso
wl_read:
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
    mov qword [cbuf], 0         ; nessun descrittore finche' il kernel non li scrive
    mov eax, [have]
    lea rcx, [inb]
    add rcx, rax
    mov [rdx], rcx
    mov ecx, 16384
    sub ecx, eax
    mov [rdx + 8], rcx
    mov edi, [wlfd]
    xor edx, edx
    mov eax, 47                 ; recvmsg
    syscall
    test rax, rax
    jle .zero
    add [have], eax
    ; i descrittori ricevuti (la mappa xkb) non servono: si chiudono
    lea rbx, [cbuf]
    mov r12, [mh + 40]
    add r12, rbx
.cm: lea rax, [rbx + 16]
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
.cl: lea rax, [rbx + 4]
    cmp rax, [rsp]
    ja .cld
    mov edi, [rbx]
    mov eax, 3
    syscall
    add rbx, 4
    jmp .cl
.cld: pop rax
    pop rbx
.nx: add r13, 7
    and r13, -8
    add rbx, r13
    jmp .cm
.ev: xor ebx, ebx               ; posizione nel buffer
.m: mov eax, [have]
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
.mv: mov ecx, [have]            ; il resto va all'inizio
    sub ecx, ebx
    mov [have], ecx
    lea rdi, [inb]
    lea rsi, [rdi + rbx]
    rep movsb
    mov eax, 1
    jmp .r
.zero: xor eax, eax
.r: pop r13
    pop r12
    pop rbx
    ret

; handle: edi = oggetto, esi = evento, rdx = argomenti
handle:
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
.r: pop rbx
    ret
.disp: test esi, esi            ; errore del protocollo: fine
    jnz .r
    jmp die
.sync: mov byte [synced], 1
    jmp .r
.frame: mov byte [waiting], 0
    jmp .r
.wm: test esi, esi              ; ping -> pong
    jnz .r
    mov edi, WM
    mov esi, 3
    call w_req
    mov edi, [rbx]
    call w_put
    call w_end
    jmp .r
.xdg: test esi, esi             ; configure: si conferma e si applica
    jnz .r
    mov edi, XDG
    mov esi, 4
    call w_req
    mov edi, [rbx]
    call w_put
    call w_end
    call apply_size
    mov byte [configured], 1
    jmp .r
.top: cmp esi, 1
    je .close
    test esi, esi
    jnz .r
    mov eax, [rbx]
    mov [pend_w], eax
    mov eax, [rbx + 4]
    mov [pend_h], eax
    jmp .r
.close: mov byte [running], 0
    jmp .r
.reg: test esi, esi
    jnz .r
    lea rdi, [rbx + 8]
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
.chk: push rdi
    push rcx
    call strcmp
    pop rcx
    pop rdi
    jnz .chkr
    mov eax, [rbx]
    lea rdx, [gname]
    mov [rdx + rcx * 4], eax
.chkr: ret
.ptr: cmp esi, 2
    je .motion
    test esi, esi
    je .enter
    cmp esi, 3
    je .button
    cmp esi, 4
    je .axis
    jmp .r
.enter: mov eax, [rbx + 8]
    sar eax, 8
    mov [ptr_x], eax
    mov eax, [rbx + 12]
    sar eax, 8
    mov [ptr_y], eax
    jmp .r
.motion: mov eax, [rbx + 4]
    sar eax, 8
    mov [ptr_x], eax
    mov eax, [rbx + 8]
    sar eax, 8
    mov [ptr_y], eax
    jmp .r
.button: cmp dword [rbx + 8], 0x110     ; BTN_LEFT
    jne .r
    cmp dword [rbx + 12], 1
    jne .r
    call click
    jmp .r
.axis: cmp dword [rbx + 4], 0           ; solo verticale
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
.neg: neg eax
.ax: imul edi, eax, 3
    call scroll_by
    jmp .r
.kbd: cmp esi, 3
    je .key
    cmp esi, 4
    je .mods
    test esi, esi
    jz .keymap
    cmp esi, 1
    je .focus
    cmp esi, 2
    je .unfocus
    cmp esi, 5
    je .rep
    jmp .r
.keymap: call load_keymap
    jmp .r
.focus: mov byte [focused], 1
    call mark_sel
    jmp .r
.unfocus: mov byte [focused], 0
    mov dword [rep_key], 0
    call mark_sel
    jmp .r
.mods: mov eax, [rbx + 4]
    mov [mods], eax
    mov eax, [rbx + 12]
    mov [locked], eax
    jmp .r
.rep: mov eax, [rbx]
    test eax, eax
    jnz .rr
    mov eax, 25
.rr: mov [rep_rate], eax
    mov eax, [rbx + 4]
    mov [rep_delay], eax
    jmp .r
.key: mov edi, [rbx + 8]
    cmp dword [rbx + 12], 0
    je .up
    push rdi
    call key_press
    pop rdi
    call repeatable
    jz .r
    mov [rep_key], edi
    call now_ms
    mov ecx, [rep_delay]
    add rax, rcx
    mov [rep_at], rax
    jmp .r
.up: cmp [rep_key], edi
    jne .r
    mov dword [rep_key], 0
    jmp .r

; repeatable: edi = tasto -> zf = 0 se si ripete tenendolo premuto
repeatable:
    cmp edi, 28                 ; Invio
    je .no
    cmp edi, 96
    je .no
    cmp edi, 111                ; Canc
    je .no
    cmp edi, 1                  ; Esc
    je .no
    cmp edi, 59                 ; F1..F10
    jb .yes
    cmp edi, 68
    jbe .no
.yes: or edi, edi               ; edi != 0: zf = 0
    ret
.no: xor eax, eax
    ret

load_keymap:
    mov eax, 2
    lea rdi, [s_keymap]
    xor esi, esi
    syscall
    test eax, eax
    js .r
    push rax
    mov edi, eax
    lea rsi, [keytab]
    mov edx, 1024
    xor eax, eax
    syscall
    pop rdi
    mov eax, 3
    syscall
.r: ret

; ---------------------------------------------------------------- dimensioni e buffer
apply_size:
    mov eax, [pend_w]
    mov ecx, [pend_h]
    test eax, eax
    jle .keep
    test ecx, ecx
    jle .keep
    cmp eax, 240
    jge .a
    mov eax, 240
.a: cmp eax, W_MAX
    jle .b
    mov eax, W_MAX
.b: cmp ecx, 120
    jge .c
    mov ecx, 120
.c: cmp ecx, H_MAX
    jle .d
    mov ecx, H_MAX
.d: cmp eax, [winw]
    jne .new
    cmp ecx, [winh]
    jne .new
.keep: cmp dword [bufid], 0
    jne .r
    mov eax, [winw]
    mov ecx, [winh]
.new: mov [winw], eax
    mov [winh], ecx
    mov eax, [bufid]
    test eax, eax
    jz .mk
    mov edi, eax                ; wl_buffer.destroy
    xor esi, esi
    call w_req
    call w_end
    inc dword [bufid]
    jmp .mk2
.mk: mov dword [bufid], BUF0
.mk2: mov edi, POOL             ; wl_shm_pool.create_buffer
    xor esi, esi
    call w_req
    mov edi, [bufid]
    call w_put
    xor edi, edi
    call w_put
    mov edi, [winw]
    call w_put
    mov edi, [winh]
    call w_put
    mov edi, [winw]
    shl edi, 2
    call w_put
    mov edi, 1                  ; XRGB8888
    call w_put
    call w_end
    call fix_top
    or dword [dirt], D_HDR | D_FTR | D_ALL
.r: ret

; ---------------------------------------------------------------- disegno
; fill: edi = x, esi = y, edx = larghezza, ecx = altezza, r8d = colore
fill:
    test edi, edi
    jns .x0
    add edx, edi
    xor edi, edi
.x0: test esi, esi
    jns .y0
    add ecx, esi
    xor esi, esi
.y0: mov eax, [winw]
    sub eax, edi
    cmp edx, eax
    jle .w
    mov edx, eax
.w: mov eax, [winh]
    sub eax, esi
    cmp ecx, eax
    jle .h
    mov ecx, eax
.h: test edx, edx
    jle .r
    test ecx, ecx
    jle .r
    mov r9d, ecx
    imul esi, [winw]
    add esi, edi
    mov r10, [pix]
    lea r10, [r10 + rsi * 4]
    mov r11d, [winw]
    shl r11, 2
    mov eax, r8d
.l: mov rdi, r10
    mov ecx, edx
    rep stosd
    add r10, r11
    dec r9d
    jnz .l
.r: ret

; glyph: edi = x, esi = y, edx = carattere, ecx = colore (solo i punti accesi)
glyph:
    test edi, edi
    js .r
    test esi, esi
    js .r
    lea eax, [rdi + 8]
    cmp eax, [clipx]
    jg .r
    lea eax, [rsi + 16]
    cmp eax, [winh]
    jg .r
    movzx edx, dl
    shl edx, 4
    lea r8, [font]
    add r8, rdx
    imul esi, [winw]
    add esi, edi
    mov r9, [pix]
    lea r9, [r9 + rsi * 4]
    mov r10d, [winw]
    shl r10, 2
    mov r11d, 16
.row: movzx eax, byte [r8]
    inc r8
    test eax, eax
    jz .nx
%assign b 0
%rep 8
    mov edx, [r9 + b * 4]       ; senza salti: legge, sceglie, scrive
    test al, 0x80 >> b
    cmovnz edx, ecx
    mov [r9 + b * 4], edx
%assign b b + 1
%endrep
.nx: add r9, r10
    dec r11d
    jnz .row
.r: ret

; text: edi = x, esi = y, rdx = byte (UTF-8), ecx = quanti, r8d = colore
;       -> eax = x dopo l'ultimo carattere
text:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13d, esi
    mov rbx, rdx
    lea r14, [rdx + rcx]
    mov r15d, r8d
.l: cmp rbx, r14
    jae .done
    mov eax, [clipx]
    sub eax, 8
    cmp r12d, eax
    jg .done
    movzx eax, byte [rbx]
    inc rbx
    cmp eax, 0x80
    jb .put
    cmp eax, 0xC0
    jb .bad
    mov ebp, eax
    mov ecx, 1
    and ebp, 31
    cmp eax, 0xE0
    jb .cont
    mov ecx, 2
    and ebp, 15
    cmp eax, 0xF0
    jb .cont
    mov ecx, 3
    and ebp, 7
.cont: cmp rbx, r14
    jae .bad
    movzx eax, byte [rbx]
    mov edx, eax
    and edx, 0xC0
    cmp edx, 0x80
    jne .bad
    inc rbx
    shl ebp, 6
    and eax, 63
    or ebp, eax
    dec ecx
    jnz .cont
    lea rsi, [umap]             ; codice Unicode -> font
.u: movzx eax, word [rsi]
    test eax, eax
    jz .bad
    add rsi, 4
    cmp eax, ebp
    jne .u
    movzx eax, word [rsi - 2]
    jmp .put
.bad: mov eax, '?'
.put: mov edi, r12d
    mov esi, r13d
    mov edx, eax
    mov ecx, r15d
    call glyph
    add r12d, 8
    jmp .l
.done: mov eax, r12d
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; textz: edi = x, esi = y, rdx = stringa con zero, r8d = colore
textz:
    push rdi
    mov rdi, rdx
    call strlen
    mov ecx, eax
    pop rdi
    jmp text

rows_vis:                       ; -> eax = righe intere visibili
    mov eax, [winh]
    sub eax, HDR + FTR
    xor edx, edx
    mov ecx, ROWH
    div ecx
    cmp eax, 1
    jge .a
    mov eax, 1
.a: cmp eax, MAXROWS
    jle .r
    mov eax, MAXROWS
.r: ret

draw_header:
    xor edi, edi
    xor esi, esi
    mov edx, [winw]
    mov ecx, HDR
    mov r8d, C_HDR
    call fill
    mov eax, [winw]
    mov [clipx], eax
    ; se il percorso non ci sta se ne mostra la fine, dopo "..."
    mov eax, [winw]
    sub eax, 16
    shr eax, 3
    mov ecx, [cwdn]
    xor edx, edx
    cmp ecx, eax
    jbe .fit
    mov edx, ecx
    sub edx, eax
    add edx, 3
.fit: mov [hdr_from], edx
    mov edi, 8
    test edx, edx
    jz .p
    lea rdx, [.dots]
    mov ecx, 3
    mov esi, 5
    mov r8d, 0xBFD8C4
    call text
    mov edi, eax
.p: mov edx, [hdr_from]
    mov ecx, [cwdn]
    sub ecx, edx
    lea rax, [cwd]
    add rdx, rax
    mov esi, 5
    mov r8d, 0xFFFFFF
    jmp text
.dots: db "..."

; draw_row: edi = riga sullo schermo
draw_row:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    imul r13d, edi, ROWH
    add r13d, HDR
    mov ebx, [top]
    add ebx, edi
    mov r14d, C_TEXT
    mov r15d, C_DIM
    mov r8d, 0xFFFFFF
    test r12d, 1
    jz .bg
    mov r8d, C_ODD
.bg: cmp ebx, [sel]
    jne .fill
    cmp ebx, [nent]
    jae .fill
    mov r8d, C_SEL
    cmp byte [focused], 0
    jne .s
    mov r8d, C_SELNF
.s: mov r14d, 0xFFFFFF
    mov r15d, 0xD8ECDC
.fill: xor edi, edi
    mov esi, r13d
    mov edx, [winw]
    mov ecx, ROWH
    call fill
    cmp ebx, [nent]
    jae .r
    mov ebp, ebx
    shl rbp, 4
    lea rax, [ents]
    add rbp, rax
    ; icona
    movzx eax, byte [rbp + 6]
    and eax, 15
    cmp eax, T_DIR
    jne .file
    mov edi, 8
    lea esi, [r13 + 4]
    mov edx, 7
    mov ecx, 3
    mov r8d, 0xD39A22
    call fill
    mov edi, 8
    lea esi, [r13 + 6]
    mov edx, 17
    mov ecx, 11
    mov r8d, 0xD39A22
    call fill
    mov edi, 9
    lea esi, [r13 + 8]
    mov edx, 15
    mov ecx, 8
    mov r8d, 0xF2C75C
    call fill
    jmp .link
.file: mov edi, 11
    lea esi, [r13 + 2]
    mov edx, 12
    mov ecx, 16
    mov r8d, 0x88929C
    call fill
    movzx eax, byte [rbp + 6]
    and eax, 15
    mov r8d, 0xFFFFFF
    cmp eax, T_EXEC
    jne .w
    mov r8d, 0x7DCB82
.w: mov edi, 12
    lea esi, [r13 + 3]
    mov edx, 10
    mov ecx, 14
    call fill
.link: test byte [rbp + 6], T_LINK
    jz .name
    mov edi, 19
    lea esi, [r13 + 12]
    mov edx, 6
    mov ecx, 6
    mov r8d, 0x00838F
    call fill
.name: mov eax, [winw]
    sub eax, 88
    mov [clipx], eax
    mov edi, NAMEX
    lea esi, [r13 + 2]
    mov edx, [rbp]
    lea rax, [names]
    add rdx, rax
    movzx ecx, word [rbp + 4]
    mov r8d, r14d
    call text
    mov eax, [winw]
    mov [clipx], eax
    ; dimensione, allineata a destra (non per le cartelle)
    movzx eax, byte [rbp + 6]
    and eax, 15
    cmp eax, T_DIR
    je .r
    call sb_reset
    mov rax, [rbp + 8]
    call sb_size
    mov edi, [winw]
    sub edi, 10
    mov eax, [sbn]
    shl eax, 3
    sub edi, eax
    lea esi, [r13 + 2]
    lea rdx, [sbuf]
    mov ecx, [sbn]
    mov r8d, r15d
    call text
.r: pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

draw_footer:
    push rbx
    push r12
    mov ebx, [winh]
    sub ebx, FTR
    mov r8d, C_FTR
    mov eax, [mode]
    cmp eax, M_REN
    jb .bg
    cmp eax, M_DEL
    ja .bg
    mov r8d, C_ASK
.bg: xor edi, edi
    mov esi, ebx
    mov edx, [winw]
    mov ecx, FTR
    call fill
    xor edi, edi
    mov esi, ebx
    mov edx, [winw]
    mov ecx, 1
    mov r8d, 0xB4C0B7
    call fill
    mov eax, [winw]
    mov [clipx], eax
    add ebx, 4
    call sb_reset
    mov eax, [mode]
    cmp eax, M_REN
    je .ren
    cmp eax, M_MKDIR
    je .mk
    cmp eax, M_DEL
    je .del
    cmp dword [msgn], 0
    jne .msg
    ; stato: quante voci, quante nascoste; a destra l'aiuto
    mov eax, [nent]
    lea rcx, [ents]
    movzx edx, word [rcx + 4]
    mov ecx, [rcx]
    lea rsi, [names]
    cmp eax, 0
    je .cnt
    cmp edx, 2
    jne .cnt
    cmp word [rsi + rcx], '..'
    jne .cnt
    dec eax
.cnt: push rax
    call sb_num
    pop rax
    lea rsi, [s_elem]
    cmp eax, 1
    jne .pl
    lea rsi, [s_elem1]
.pl: call sb_str
    cmp dword [nhid], 0
    je .st
    lea rsi, [s_hid]
    call sb_str
    mov eax, [nhid]
    call sb_num
.st: mov edi, 8
    mov esi, ebx
    lea rdx, [sbuf]
    mov ecx, [sbn]
    mov r8d, 0x404840
    call text
    cmp dword [mode], M_LIST
    jne .r
    mov edi, [winw]
    sub edi, 8 + 8 * 8
    mov esi, ebx
    lea rdx, [s_f1]
    mov r8d, C_DIM
    call textz
    jmp .r
.msg: mov edi, 8
    mov esi, ebx
    lea rdx, [msgbuf]
    mov ecx, [msgn]
    mov r8d, [msgcol]
    call text
    jmp .r
.del: lea rsi, [s_del1]
    call sb_str
    call sel_ent
    mov esi, [rax]
    lea rcx, [names]
    add rsi, rcx
    movzx ecx, word [rax + 4]
    call sb_mem
    lea rsi, [s_del2]
    call sb_str
    jmp .st
.ren: lea rsi, [s_ren]
    jmp .ask
.mk: lea rsi, [s_mk]
.ask: call sb_str
    lea rsi, [inp]
    mov ecx, [inpn]
    call sb_mem
    mov edi, 8
    mov esi, ebx
    lea rdx, [sbuf]
    mov ecx, [sbn]
    mov r8d, C_TEXT
    call text
    mov edi, eax                ; il cursore
    mov esi, ebx
    mov edx, 8
    mov ecx, 16
    mov r8d, C_TEXT
    call fill
.r: pop r12
    pop rbx
    ret

draw_help:
    push rbx
    push r12
    push r13
    mov eax, [winw]
    mov [clipx], eax
    mov r12d, [winw]            ; x della cornice
    sub r12d, HELPW * 8 + 24
    sar r12d, 1
    mov r13d, HDR + 10
    mov edi, r12d
    mov esi, r13d
    mov edx, HELPW * 8 + 24
    mov ecx, 15 * 18 + 20
    mov r8d, C_HDR
    call fill
    lea edi, [r12 + 2]
    lea esi, [r13 + 2]
    mov edx, HELPW * 8 + 20
    mov ecx, 15 * 18 + 16
    mov r8d, 0xFFFFF4
    call fill
    lea rbx, [help]
    add r13d, 10
.l: cmp byte [rbx], 1
    je .r
    lea edi, [r12 + 12]
    mov esi, r13d
    mov rdx, rbx
    mov r8d, C_TEXT
    call textz
    mov rdi, rbx
    call strlen
    lea rbx, [rbx + rax + 1]
    add r13d, 18
    jmp .l
.r: pop r13
    pop r12
    pop rbx
    ret

; redraw: disegna cio' che e' cambiato e lo consegna al compositore
redraw:
    cmp byte [configured], 0
    je .ret
    cmp byte [waiting], 0
    jne .ret
    push rbx
    push r12
    push r13
    push r14
    mov r12d, [winh]            ; danno: da r12d a r13d
    xor r13d, r13d
    mov eax, [dirt]
    test eax, D_HDR | D_ALL
    jz .rows
    call draw_header
    xor r12d, r12d
    mov r13d, HDR
.rows: call rows_vis
    mov r14d, eax
    xor ebx, ebx
.rl: cmp ebx, r14d
    jae .gap
    lea rax, [rowdirty]
    test dword [dirt], D_ALL
    jnz .dr
    cmp byte [rax + rbx], 0
    je .rn
.dr: mov byte [rax + rbx], 0
    mov edi, ebx
    call draw_row
    imul eax, ebx, ROWH
    add eax, HDR
    cmp eax, r12d
    jae .d1
    mov r12d, eax
.d1: add eax, ROWH
    cmp eax, r13d
    jbe .rn
    mov r13d, eax
.rn: inc ebx
    jmp .rl
.gap: test dword [dirt], D_ALL
    jz .ftr
    imul esi, r14d, ROWH        ; tra l'ultima riga e la barra di stato
    add esi, HDR
    mov ecx, [winh]
    sub ecx, FTR
    sub ecx, esi
    xor edi, edi
    mov edx, [winw]
    mov r8d, 0xFFFFFF
    call fill
    cmp dword [mode], M_HELP
    jne .full
    call draw_help
.full: xor r12d, r12d
    mov r13d, [winh]
    or dword [dirt], D_FTR
.ftr: test dword [dirt], D_FTR
    jz .commit
    call draw_footer
    mov eax, [winh]
    sub eax, FTR
    cmp eax, r12d
    jae .f1
    mov r12d, eax
.f1: mov r13d, [winh]
.commit: mov dword [dirt], 0
    cmp r13d, r12d
    jbe .done
    mov edi, SURFACE            ; frame: avvisami quando l'hai mostrato
    mov esi, 3
    call w_req
    mov edi, FRAME
    call w_put
    call w_end
    mov edi, SURFACE            ; attach
    mov esi, 1
    call w_req
    mov edi, [bufid]
    call w_put
    xor edi, edi
    call w_put
    xor edi, edi
    call w_put
    call w_end
    mov edi, SURFACE            ; damage
    mov esi, 2
    call w_req
    xor edi, edi
    call w_put
    mov edi, r12d
    call w_put
    mov edi, [winw]
    call w_put
    mov edi, r13d
    sub edi, r12d
    call w_put
    call w_end
    mov edi, SURFACE            ; commit
    mov esi, 6
    call w_req
    call w_end
    mov byte [waiting], 1
.done: pop r14
    pop r13
    pop r12
    pop rbx
.ret: ret

; ---------------------------------------------------------------- selezione
; mark_row: edi = indice della voce -> la sua riga va ridisegnata
mark_row:
    sub edi, [top]
    js .r
    cmp edi, MAXROWS
    jae .r
    lea rax, [rowdirty]
    mov byte [rax + rdi], 1
.r: ret
mark_sel:
    mov edi, [sel]
    jmp mark_row

; fix_top: selezione dentro i limiti e visibile
fix_top:
    mov eax, [sel]
    mov ecx, [nent]
    dec ecx
    cmp eax, ecx
    jle .a
    mov eax, ecx
.a: test eax, eax
    jns .b
    xor eax, eax
.b: mov [sel], eax
    call rows_vis
    mov ecx, eax                ; righe
    mov eax, [top]
    mov edx, [sel]
    cmp edx, eax
    jge .c
    mov eax, edx
.c: lea esi, [rax + rcx]
    cmp edx, esi
    jl .d
    mov eax, edx
    sub eax, ecx
    inc eax
.d: mov edx, [nent]             ; niente vuoto in fondo
    sub edx, ecx
    jns .e
    xor edx, edx
.e: cmp eax, edx
    jle .f
    mov eax, edx
.f: test eax, eax
    jns .g
    xor eax, eax
.g: cmp eax, [top]
    je .r
    mov [top], eax
    or dword [dirt], D_ALL
.r: ret

; set_sel: edi = nuova voce selezionata
set_sel:
    push rbx
    push r12
    mov ebx, [sel]
    mov r12d, [top]
    mov [sel], edi
    call fix_top
    cmp r12d, [top]
    jne .r
    mov edi, ebx
    call mark_row
    call mark_sel
.r: pop r12
    pop rbx
    ret

; scroll_by: edi = righe (positivo = in basso)
scroll_by:
    call rows_vis
    mov ecx, [nent]
    sub ecx, eax
    jns .a
    xor ecx, ecx
.a: mov eax, [top]
    add eax, edi
    cmp eax, ecx
    jle .b
    mov eax, ecx
.b: test eax, eax
    jns .c
    xor eax, eax
.c: cmp eax, [top]
    je .r
    mov [top], eax
    or dword [dirt], D_ALL
.r: ret

; sel_ent: -> rax = voce selezionata
sel_ent:
    mov eax, [sel]
    shl rax, 4
    lea rcx, [ents]
    add rax, rcx
    ret

; is_dotdot: rax = voce -> zf = 1 se e' ".."
is_dotdot:
    cmp word [rax + 4], 2
    jne .r
    mov ecx, [rax]
    lea rdx, [names]
    cmp word [rdx + rcx], '..'
.r: ret

; ---------------------------------------------------------------- la cartella
; add_ent: rsi = nome con zero
add_ent:
    push rbx
    push r12
    mov eax, [nent]
    cmp eax, MAXE
    jae .full
    mov rdi, rsi
    push rsi
    call strlen
    pop rsi
    mov r12d, eax
    mov ecx, [namen]
    lea edx, [rcx + rax + 1]
    cmp edx, NAMESZ
    ja .full
    mov [namen], edx
    mov ebx, [nent]
    shl rbx, 4
    lea rax, [ents]
    add rbx, rax
    mov [rbx], ecx
    mov [rbx + 4], r12w
    mov byte [rbx + 6], T_FILE
    mov qword [rbx + 8], 0
    lea rdi, [names]
    add rdi, rcx
    lea ecx, [r12 + 1]
    rep movsb
    inc dword [nent]
    ; tipo e dimensione: senza seguire i link, poi seguendoli
    mov eax, 262                ; newfstatat
    mov edi, -100
    mov esi, [rbx]
    lea rdx, [names]
    add rsi, rdx
    lea rdx, [statb]
    mov r10d, 0x100             ; AT_SYMLINK_NOFOLLOW
    push rsi
    syscall
    pop rsi
    test eax, eax
    js .r
    mov eax, [statb + 24]
    and eax, 0xF000
    cmp eax, 0xA000
    jne .typ
    mov byte [rbx + 6], T_LINK
    mov eax, 262
    mov edi, -100
    lea rdx, [statb]
    xor r10d, r10d
    syscall
    test eax, eax
    js .r
.typ: mov eax, [statb + 24]
    mov rcx, [statb + 48]
    mov [rbx + 8], rcx
    mov ecx, eax
    and ecx, 0xF000
    cmp ecx, 0x4000
    jne .reg
    or byte [rbx + 6], T_DIR
    jmp .r
.reg: cmp ecx, 0x8000
    jne .r
    test eax, 0o111
    jz .r
    or byte [rbx + 6], T_EXEC
.r: pop r12
    pop rbx
    ret
.full: mov byte [.warn], 1
    jmp .r
section .data
add_ent.warn: db 0
section .text

; cmp_ent: rdi, rsi = voci -> eax < 0 se la prima viene prima
cmp_ent:
    movzx eax, byte [rdi + 6]
    and eax, 15
    cmp eax, T_DIR
    sete al
    movzx ecx, byte [rsi + 6]
    and ecx, 15
    cmp ecx, T_DIR
    sete cl
    cmp al, cl
    je .name
    movzx eax, al
    movzx ecx, cl
    sub ecx, eax
    mov eax, ecx
    ret
.name: movzx r8d, word [rdi + 4]
    movzx r9d, word [rsi + 4]
    lea r10, [names]
    mov eax, [rdi]
    lea rdi, [r10 + rax]
    mov eax, [rsi]
    lea rsi, [r10 + rax]
    xor edx, edx
.l: cmp edx, r8d
    je .len
    cmp edx, r9d
    je .len
    movzx eax, byte [rdi + rdx]
    movzx ecx, byte [rsi + rdx]
    lea r10d, [rax - 'A']
    cmp r10d, 26
    jae .a
    or eax, 32
.a: lea r10d, [rcx - 'A']
    cmp r10d, 26
    jae .b
    or ecx, 32
.b: inc edx
    sub eax, ecx
    jz .l
    ret
.len: mov eax, r8d
    sub eax, r9d
    ret

; sort: edi = prima voce da ordinare (Shell sort, salti 3h+1)
sort:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r13d, [nent]
    sub r13d, edi
    cmp r13d, 2
    jl .r
    mov r12d, edi
    shl r12, 4
    lea rax, [ents]
    add r12, rax                ; base
    mov r14d, 1
.h: mov eax, r13d
    xor edx, edx
    mov ecx, 3
    div ecx
    cmp r14d, eax
    jae .pass
    lea r14d, [r14 * 2 + r14 + 1]
    jmp .h
.pass: mov r15d, r14d           ; i
.i: cmp r15d, r13d
    jae .nexth
    mov eax, r15d
    shl rax, 4
    mov rcx, [r12 + rax]
    mov rdx, [r12 + rax + 8]
    mov [tment], rcx
    mov [tment + 8], rdx
    mov ebx, r15d               ; j
.j: cmp ebx, r14d
    jb .put
    mov ebp, ebx
    sub ebp, r14d
    mov edi, ebp
    shl rdi, 4
    add rdi, r12
    lea rsi, [tment]
    call cmp_ent
    test eax, eax
    jle .put
    mov eax, ebp
    shl rax, 4
    mov rcx, [r12 + rax]
    mov rdx, [r12 + rax + 8]
    mov eax, ebx
    shl rax, 4
    mov [r12 + rax], rcx
    mov [r12 + rax + 8], rdx
    mov ebx, ebp
    jmp .j
.put: mov eax, ebx
    shl rax, 4
    mov rcx, [tment]
    mov rdx, [tment + 8]
    mov [r12 + rax], rcx
    mov [r12 + rax + 8], rdx
    inc r15d
    jmp .i
.nexth: cmp r14d, 1
    je .r
    mov eax, r14d
    xor edx, edx
    mov ecx, 3
    div ecx
    mov r14d, eax
    jmp .pass
.r: pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; load_dir: legge la cartella corrente; poi seleziona il nome in want
load_dir:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov eax, 79                 ; getcwd
    lea rdi, [cwd]
    mov esi, 4096
    syscall
    lea rdi, [cwd]
    test rax, rax
    jg .cw
    mov word [rdi], '/'
.cw: call strlen
    mov [cwdn], eax
    xor eax, eax
    mov [nent], eax
    mov [namen], eax
    mov [nhid], eax
    mov [add_ent.warn], al
    xor ebp, ebp                ; prima voce da ordinare
    cmp dword [cwdn], 1
    je .open
    lea rsi, [s_dotdot]
    call add_ent
    mov ebp, 1
.open: mov eax, 2
    lea rdi, [s_dot]
    mov esi, 0x90000            ; O_RDONLY | O_DIRECTORY | O_CLOEXEC
    syscall
    test eax, eax
    jns .ok
    lea rsi, [s_e_dir]
    call sb_err
    jmp .sort
.ok: mov r12d, eax
.rd: mov eax, 217               ; getdents64
    mov edi, r12d
    lea rsi, [dbuf]
    mov edx, 32768
    syscall
    test eax, eax
    jle .end
    lea r13, [dbuf]
    lea r14, [r13 + rax]
.e: cmp r13, r14
    jae .rd
    movzx ebx, word [r13 + 16]
    lea rsi, [r13 + 19]
    cmp byte [rsi], '.'
    jne .add
    cmp byte [rsi + 1], 0
    je .skip
    cmp word [rsi + 1], '.'     ; ".." seguito da zero
    je .skip
    cmp byte [hidden], 0
    jne .add
    inc dword [nhid]
    jmp .skip
.add: call add_ent
.skip: add r13, rbx
    jmp .e
.end: mov edi, r12d
    mov eax, 3
    syscall
.sort: mov edi, ebp
    call sort
    cmp byte [add_ent.warn], 0
    je .sel
    call sb_reset
    lea rsi, [s_many]
    call sb_str
    mov dword [msgcol], C_ERR
    call set_msg
.sel: ; il nome voluto, altrimenti la prima voce vera
    mov [sel], ebp
    cmp byte [want], 0
    je .fix
    lea rdi, [want]
    call strlen
    mov r12d, eax
    xor ebx, ebx
.f: cmp ebx, [nent]
    jae .fix
    mov eax, ebx
    shl rax, 4
    lea rcx, [ents]
    add rax, rcx
    movzx ecx, word [rax + 4]
    cmp ecx, r12d
    jne .fn
    mov esi, [rax]
    lea rdx, [names]
    add rsi, rdx
    lea rdi, [want]
    repe cmpsb
    jne .fn
    mov [sel], ebx
    jmp .fix
.fn: inc ebx
    jmp .f
.fix: mov byte [want], 0
    call fix_top
    or dword [dirt], D_HDR | D_FTR | D_ALL
    call set_title
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; set_title: "Stagno - nome della cartella"
set_title:
    call sb_reset
    lea rsi, [s_title]
    call sb_str
    lea rsi, [cwd]
    mov ecx, [cwdn]
    lea rdi, [rsi + rcx]
.b: cmp rdi, rsi
    je .c
    cmp byte [rdi - 1], '/'
    je .c
    dec rdi
    jmp .b
.c: mov rsi, rdi
    cmp byte [rsi], 0
    jne .d
    lea rsi, [cwd]
.d: call sb_str
    mov edi, TOP
    mov esi, 2
    call w_req
    lea rsi, [sbuf]
    call w_str
    jmp w_end

; keep_sel: il nome selezionato va in want (per ritrovarlo dopo)
keep_sel:
    cmp dword [nent], 0
    je .r
    call sel_ent
    mov esi, [rax]
    lea rcx, [names]
    add rsi, rcx
    movzx ecx, word [rax + 4]
    lea rdi, [want]
    rep movsb
    mov byte [rdi], 0
.r: ret

reload:
    call keep_sel
    jmp load_dir

; go_up: alla cartella sopra, selezionando quella da cui si viene
go_up:
    cmp dword [cwdn], 1
    je .r
    lea rsi, [cwd]
    mov ecx, [cwdn]
    lea rdi, [rsi + rcx]
.b: cmp byte [rdi - 1], '/'
    je .c
    dec rdi
    jmp .b
.c: mov rsi, rdi
    lea rdi, [want]
.cp: lodsb
    stosb
    test al, al
    jnz .cp
    mov eax, 80                 ; chdir("..")
    lea rdi, [s_dotdot]
    syscall
    test eax, eax
    js .r
    mov dword [top], 0
    jmp load_dir
.r: ret

; enter_dir: rdi = cartella; want = nome da selezionare dentro
enter_dir:
    mov eax, 80
    syscall
    test eax, eax
    js .err
    mov dword [top], 0
    jmp load_dir
.err: mov byte [want], 0
    lea rsi, [s_e_cd]
    jmp sb_err

; sel_path: path = percorso assoluto della voce selezionata -> rax = nome
sel_path:
    lea rdi, [path]
    lea rsi, [cwd]
    mov ecx, [cwdn]
    rep movsb
    cmp dword [cwdn], 1
    je .n
    mov byte [rdi], '/'
    inc rdi
.n: push rdi
    call sel_ent
    mov esi, [rax]
    lea rcx, [names]
    add rsi, rcx
    movzx ecx, word [rax + 4]
    pop rdi
    push rsi
    rep movsb
    mov byte [rdi], 0
    pop rax
    ret

; spawn: argv pronto -> programma staccato (doppio fork: niente zombie)
spawn:
    mov eax, 57                 ; fork
    syscall
    test eax, eax
    js .r
    jnz .wait
    mov eax, 57
    syscall
    test eax, eax
    jnz .quit
    mov eax, 112                ; setsid
    syscall
    lea rsi, [argv]
    mov rdi, [rsi]
    mov rdx, [envp]
    mov eax, 59                 ; execve
    syscall
    mov edi, 127
    mov eax, 231
    syscall
.quit: xor edi, edi
    mov eax, 231
    syscall
.wait: mov edi, eax
    xor esi, esi
    xor edx, edx
    xor r10d, r10d
    mov eax, 61                 ; wait4
    syscall
.r: ret

; open_sel: apre la voce selezionata
open_sel:
    push rbx
    cmp dword [nent], 0
    je .r
    call sel_ent
    mov rbx, rax
    call is_dotdot
    je .up
    movzx eax, byte [rbx + 6]
    and eax, 15
    cmp eax, T_DIR
    jne .file
    mov edi, [rbx]
    lea rax, [names]
    add rdi, rax
    mov byte [want], 0
    call enter_dir
    jmp .r
.up: call go_up
    jmp .r
.file: call sel_path
    ; estensione: dopo l'ultimo punto, in minuscolo
    movzx ecx, word [rbx + 4]
    lea rsi, [rax + rcx]
.dot: cmp rsi, rax
    je .other
    dec rsi
    cmp byte [rsi], '.'
    jne .dot
    inc rsi
    lea rdx, [exttab]
.ext: cmp byte [rdx], 0
    je .other
    xor ecx, ecx
.ec: movzx eax, byte [rsi + rcx]
    lea r8d, [rax - 'A']
    cmp r8d, 26
    jae .lo
    or eax, 32
.lo: cmp al, [rdx + rcx]
    jne .en
    inc ecx
    test al, al
    jnz .ec
    lea rax, [s_girino]         ; pagina o immagine
    mov [argv], rax
    lea rax, [path]
    mov [argv + 8], rax
    mov qword [argv + 16], 0
    jmp .go
.en: inc rdx                     ; prossima estensione
    cmp byte [rdx - 1], 0
    jne .en
    jmp .ext
.other: lea rax, [s_term]
    mov [argv], rax
    lea rax, [s_e]
    mov [argv + 8], rax
    lea rax, [path]
    mov [argv + 16], rax
    mov qword [argv + 24], 0
    movzx eax, byte [rbx + 6]
    and eax, 15
    cmp eax, T_EXEC
    je .go
    lea rax, [s_less]           ; frogterm -e less file
    mov [argv + 16], rax
    lea rax, [path]
    mov [argv + 24], rax
    mov qword [argv + 32], 0
.go: call spawn
    call sb_reset
    lea rsi, [s_open]
    call sb_str
    mov esi, [rbx]
    lea rax, [names]
    add rsi, rax
    movzx ecx, word [rbx + 4]
    call sb_mem
    mov dword [msgcol], C_DIM
    call set_msg
.r: pop rbx
    ret

edit_sel:
    cmp dword [nent], 0
    je .r
    call sel_ent
    movzx ecx, byte [rax + 6]
    and ecx, 15
    cmp ecx, T_DIR
    je .r
    call sel_path
    lea rax, [s_term]
    mov [argv], rax
    lea rax, [s_e]
    mov [argv + 8], rax
    lea rax, [s_vi]
    mov [argv + 16], rax
    lea rax, [path]
    mov [argv + 24], rax
    mov qword [argv + 32], 0
    jmp spawn
.r: ret

terminal:
    lea rax, [s_term]
    mov [argv], rax
    mov qword [argv + 8], 0
    jmp spawn

; inp_z: la riga inserita con lo zero in fondo -> rdi
inp_z:
    lea rdi, [inp]
    mov eax, [inpn]
    mov byte [rdi + rax], 0
    ret

; do_ask: Invio nella riga di inserimento
do_ask:
    cmp dword [inpn], 0
    je .cancel
    cmp dword [mode], M_MKDIR
    je .mk
    call sel_ent                ; rinomina
    mov r8d, [rax]
    call inp_z
    mov rsi, rdi
    lea rdi, [names]
    add rdi, r8
    mov eax, 82                 ; rename
    syscall
    lea rsi, [s_e_ren]
    jmp .done
.mk: call inp_z
    mov esi, 0o755
    mov eax, 83                 ; mkdir
    syscall
    lea rsi, [s_e_mk]
.done: mov dword [mode], M_LIST
    or dword [dirt], D_FTR
    test eax, eax
    js sb_err
    call inp_z                  ; si ricarica e si seleziona il nome nuovo
    mov rsi, rdi
    lea rdi, [want]
    mov ecx, [inpn]
    inc ecx
    rep movsb
    jmp load_dir
.cancel: mov dword [mode], M_LIST
    or dword [dirt], D_FTR
    ret

do_delete:
    call sel_ent
    mov rdx, rax
    mov edi, [rax]
    lea rcx, [names]
    add rdi, rcx
    mov eax, 87                 ; unlink
    movzx ecx, byte [rdx + 6]
    cmp ecx, T_DIR              ; cartella vera (non un link): rmdir
    jne .go
    mov eax, 84
.go: syscall
    test eax, eax
    jns .ok
    lea rsi, [s_e_del]
    jmp sb_err
.ok: push qword [sel]
    mov byte [want], 0
    call load_dir
    pop rax                     ; la selezione resta allo stesso posto
    mov [sel], eax
    jmp fix_top

; ---------------------------------------------------------------- tastiera e mouse
; key_char: edi = tasto -> eax = carattere Unicode (0 se nessuno)
key_char:
    xor eax, eax
    cmp edi, 128
    jae .r
    mov ecx, [mods]
    mov edx, ecx
    and ecx, 1                  ; Shift
    test edx, 0x80              ; AltGr
    jz .l
    or ecx, 2
.l: shl ecx, 7
    add ecx, edi
    lea rdx, [keytab]
    movzx eax, word [rdx + rcx * 2]
    test dword [locked], 2      ; BlocMaiusc
    jz .r
    mov ecx, eax
    or ecx, 32
    sub ecx, 'a'
    cmp ecx, 26
    jae .r
    xor eax, 32
.r: ret

; key_press: edi = tasto premuto
key_press:
    push rbx
    mov ebx, edi
    lea rax, [modkeys]          ; i modificatori da soli non fanno nulla
.mk0: movzx ecx, byte [rax]
    test ecx, ecx
    jz .m0
    inc rax
    cmp ecx, ebx
    jne .mk0
    pop rbx
    ret
.m0:
    cmp dword [msgn], 0
    je .m
    mov dword [msgn], 0
    or dword [dirt], D_FTR
.m: mov eax, [mode]
    cmp eax, M_HELP
    je .help_off
    cmp eax, M_DEL
    je .del
    cmp eax, M_LIST
    jne .ask
    test dword [mods], 4        ; Ctrl
    jnz .ctrl
    cmp ebx, 103
    je .up
    cmp ebx, 108
    je .down
    cmp ebx, 104
    je .pgup
    cmp ebx, 109
    je .pgdn
    cmp ebx, 102
    je .home
    cmp ebx, 107
    je .end
    cmp ebx, 28
    je .open
    cmp ebx, 96
    je .open
    cmp ebx, 106
    je .open
    cmp ebx, 14
    je .back
    cmp ebx, 105
    je .back
    cmp ebx, 111
    je .delask
    cmp ebx, 60
    je .ren
    cmp ebx, 65
    je .mk
    cmp ebx, 63
    je .reload
    cmp ebx, 62
    je .edit
    cmp ebx, 59
    je .help
    ; una lettera: la prossima voce che comincia cosi'
    mov edi, ebx
    call key_char
    cmp eax, ' '
    jbe .r
    cmp eax, 0x80
    jae .r
    call jump_to
    jmp .r
.up: mov edi, [sel]
    dec edi
    jmp .set
.down: mov edi, [sel]
    inc edi
    jmp .set
.pgup: call rows_vis
    mov edi, [sel]
    sub edi, eax
    inc edi
    jmp .set
.pgdn: call rows_vis
    mov edi, [sel]
    add edi, eax
    dec edi
    jmp .set
.home: xor edi, edi
    jmp .set
.end: mov edi, [nent]
    dec edi
.set: call set_sel
    jmp .r
.open: call open_sel
    jmp .r
.back: call go_up
    jmp .r
.reload: call reload
    jmp .r
.edit: call edit_sel
    jmp .r
.help: mov dword [mode], M_HELP
    or dword [dirt], D_ALL
    jmp .r
.help_off: mov dword [mode], M_LIST
    or dword [dirt], D_ALL
    jmp .r
.delask: cmp dword [nent], 0
    je .r
    call sel_ent
    call is_dotdot
    je .r
    mov dword [mode], M_DEL
    or dword [dirt], D_FTR
    jmp .r
.ren: cmp dword [nent], 0
    je .r
    call sel_ent
    call is_dotdot
    je .r
    movzx ecx, word [rax + 4]
    cmp ecx, 250
    ja .r
    mov [inpn], ecx
    mov esi, [rax]
    lea rax, [names]
    add rsi, rax
    lea rdi, [inp]
    rep movsb
    mov dword [mode], M_REN
    or dword [dirt], D_FTR
    jmp .r
.mk: mov dword [inpn], 0
    mov dword [mode], M_MKDIR
    or dword [dirt], D_FTR
    jmp .r
.ctrl: lea rax, [keytab]        ; Ctrl + lettera (livello senza Shift)
    cmp ebx, 128
    jae .r
    movzx eax, word [rax + rbx * 2]
    or eax, 32
    cmp eax, 'q'
    je .quit
    cmp eax, 'h'
    je .hid
    cmp eax, 't'
    je .term
    cmp eax, 'r'
    je .reload
    cmp eax, 'n'
    je .mk
    jmp .r
.quit: mov byte [running], 0
    jmp .r
.hid: xor byte [hidden], 1
    jmp .reload
.term: call terminal
    jmp .r
.del: mov dword [mode], M_LIST
    or dword [dirt], D_FTR
    mov edi, ebx
    call key_char
    or eax, 32
    cmp eax, 's'
    je .yes
    cmp eax, 'y'
    jne .r
.yes: call do_delete
    jmp .r
.ask: cmp ebx, 1                ; Esc
    je .cancel
    cmp ebx, 28
    je .enter
    cmp ebx, 96
    je .enter
    or dword [dirt], D_FTR
    cmp ebx, 14
    je .bs
    mov edi, ebx
    call key_char
    cmp eax, ' '
    jb .r
    cmp eax, '/'
    je .r
    mov ecx, [inpn]             ; in UTF-8 in fondo alla riga
    cmp ecx, 250
    ja .r
    lea rdx, [inp]
    add rdx, rcx
    cmp eax, 0x80
    jae .u2
    mov [rdx], al
    inc dword [inpn]
    jmp .r
.u2: cmp eax, 0x800
    jae .u3
    mov ecx, eax
    shr ecx, 6
    or cl, 0xC0
    mov [rdx], cl
    and al, 63
    or al, 0x80
    mov [rdx + 1], al
    add dword [inpn], 2
    jmp .r
.u3: mov ecx, eax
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
    add dword [inpn], 3
    jmp .r
.bs: mov ecx, [inpn]            ; via l'ultimo carattere intero
    lea rdx, [inp]
.bl: test ecx, ecx
    jz .bd
    dec ecx
    mov al, [rdx + rcx]
    and al, 0xC0
    cmp al, 0x80
    je .bl
.bd: mov [inpn], ecx
    jmp .r
.cancel: mov dword [mode], M_LIST
    or dword [dirt], D_FTR
    jmp .r
.enter: call do_ask
.r: pop rbx
    ret

; jump_to: eax = carattere -> la prossima voce che comincia con esso
jump_to:
    or eax, 32
    mov r8d, eax
    mov ecx, [nent]
    test ecx, ecx
    jz .r
    mov edx, 1
.l: cmp edx, ecx
    ja .r
    mov eax, [sel]
    add eax, edx
    push rdx
    xor edx, edx
    div ecx
    mov edi, edx                ; (sel + k) % n
    pop rdx
    mov eax, edi
    shl rax, 4
    lea rsi, [ents]
    mov eax, [rsi + rax]
    lea rsi, [names]
    movzx eax, byte [rsi + rax]
    or eax, 32
    cmp eax, r8d
    je set_sel
    inc edx
    jmp .l
.r: ret

; click: tasto sinistro in (ptr_x, ptr_y)
click:
    push rbx
    cmp dword [msgn], 0
    je .c0
    mov dword [msgn], 0
    or dword [dirt], D_FTR
.c0:
    cmp dword [mode], M_LIST
    je .m
    mov dword [mode], M_LIST    ; un clic chiude aiuto e domande
    or dword [dirt], D_ALL | D_FTR
    jmp .r
.m: mov eax, [ptr_y]
    cmp eax, HDR
    jl .hdr
    mov ecx, [winh]
    sub ecx, FTR
    cmp eax, ecx
    jge .r
    sub eax, HDR
    xor edx, edx
    mov ecx, ROWH
    div ecx
    add eax, [top]
    cmp eax, [nent]
    jae .r
    mov ebx, eax
    call now_ms
    mov rcx, rax
    sub rcx, [click_at]
    mov [click_at], rax
    cmp ebx, [sel]
    jne .one
    cmp ebx, [click_row]
    jne .one
    cmp rcx, 450
    ja .one
    mov qword [click_at], 0     ; doppio clic
    call open_sel
    jmp .r
.one: mov [click_row], ebx
    mov edi, ebx
    call set_sel
    jmp .r
.hdr: ; clic sul percorso: si va alla cartella su cui si e' cliccato
    cmp dword [hdr_from], 0
    jne .r
    mov eax, [ptr_x]
    sub eax, 8
    js .r
    shr eax, 3
    mov ecx, [cwdn]
    cmp eax, ecx
    jae .r
    lea rsi, [cwd]
.s: cmp eax, ecx                ; fine del pezzo cliccato
    jae .r
    cmp byte [rsi + rax], '/'
    je .cut
    inc eax
    jmp .s
.cut: mov ebx, eax
    test ebx, ebx
    jnz .c1
    inc ebx                     ; "/"
.c1: lea rdi, [path]
    mov ecx, ebx
    rep movsb
    mov byte [rdi], 0
    ; dentro si seleziona il pezzo seguente
    lea rsi, [cwd]
    lea rsi, [rsi + rax + 1]
    cmp eax, 0
    jne .w
    lea rsi, [cwd + 1]
.w: lea rdi, [want]
.wl: lodsb
    cmp al, '/'
    je .wd
    test al, al
    jz .wd
    stosb
    jmp .wl
.wd: mov byte [rdi], 0
    lea rdi, [path]
    call enter_dir
.r: pop rbx
    ret

; ---------------------------------------------------------------- avvio
_start:
    mov rax, [rsp]
    lea rbx, [rsp + 8]
    lea rcx, [rbx + rax * 8 + 8]
    mov [envp], rcx
    mov byte [running], 1
    mov byte [focused], 1
    mov dword [winw], 640
    mov dword [winh], 480
    mov dword [rep_rate], 25
    mov dword [rep_delay], 600
    cmp rax, 2
    jb .font
    mov rdi, [rbx + 8]          ; stagno cartella
    mov eax, 80
    syscall
.font: lea rdi, [s_fontv]       ; STAGNO_FONT=file (fuori da Frog)
    call getenv
    test rax, rax
    jnz .fo
    lea rax, [s_font]
.fo: mov rdi, rax
    mov eax, 2
    xor esi, esi
    syscall
    test eax, eax
    js .nofont
    mov ebx, eax
    mov edi, eax
    lea rsi, [font]
    mov edx, 4096
    xor eax, eax
    syscall
    cmp eax, 4096
    jne .nofont
    mov edi, ebx
    mov eax, 3
    syscall
    call load_keymap
    ; il compositore: $XDG_RUNTIME_DIR/wayland-0
    lea rdi, [s_xdg]
    call getenv
    test rax, rax
    jnz .x
    lea rax, [s_tmp]
.x: lea rdi, [sun]
    mov word [rdi], 1           ; AF_UNIX
    add rdi, 2
    mov rsi, rax
    mov ecx, 90
.xc: lodsb
    test al, al
    jz .xd
    stosb
    loop .xc
.xd: lea rsi, [s_wl]
.xe: lodsb
    stosb
    test al, al
    jnz .xe
    mov eax, 41                 ; socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC)
    mov edi, 1
    mov esi, 0x80001
    xor edx, edx
    syscall
    test eax, eax
    js .nowl
    mov [wlfd], eax
    mov edi, eax
    mov eax, 42                 ; connect
    lea rsi, [sun]
    mov edx, 110
    syscall
    test eax, eax
    js .nowl
    mov edi, DISPLAY            ; get_registry, poi sync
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
.sy: cmp byte [synced], 0
    jne .bind
    call wl_read
    test eax, eax
    jz .nowl
    jmp .sy
.bind: lea rbx, [gname]
    cmp dword [rbx + COMPOSITOR * 4], 0
    je .nowl
    cmp dword [rbx + SHM * 4], 0
    je .nowl
    cmp dword [rbx + WM * 4], 0
    je .nowl
    cmp dword [rbx + SEAT * 4], 0
    je .nowl
    mov r12d, COMPOSITOR
    lea r13, [s_comp]
    mov r14d, 4
    call .bindone
    mov r12d, SHM
    lea r13, [s_shm]
    mov r14d, 1
    call .bindone
    mov r12d, WM
    lea r13, [s_wm]
    mov r14d, 1
    call .bindone
    mov r12d, SEAT
    lea r13, [s_seat]
    mov r14d, 5
    call .bindone
    ; il pool: grande quanto lo schermo, una volta per tutte
    mov eax, 319                ; memfd_create(MFD_CLOEXEC)
    lea rdi, [s_memfd]
    mov esi, 1
    syscall
    test eax, eax
    js die
    mov r15d, eax
    mov edi, eax
    mov esi, POOLSZ
    mov eax, 77                 ; ftruncate
    syscall
    test eax, eax
    js die
    xor edi, edi
    mov esi, POOLSZ
    mov edx, 3                  ; PROT_READ | PROT_WRITE
    mov r10d, 1                 ; MAP_SHARED
    mov r8d, r15d
    xor r9d, r9d
    mov eax, 9
    syscall
    test rax, rax
    js die
    mov [pix], rax
    mov edi, SHM                ; create_pool (il descrittore viaggia a parte)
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
    mov eax, 3
    syscall
    ; la finestra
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
    lea rsi, [s_memfd]
    call w_str
    call w_end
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
    call load_dir               ; anche il titolo
    mov edi, SURFACE
    mov esi, 6
    call w_req
    call w_end
    mov edi, -1
    call flush

.loop: cmp byte [running], 0
    je .bye
    call redraw
    mov edi, -1
    call flush
    mov eax, [wlfd]
    mov [pfd], eax
    mov dword [pfd + 4], 1      ; POLLIN
    mov edx, -1
    cmp dword [rep_key], 0
    je .poll
    call now_ms
    mov rdx, [rep_at]
    sub rdx, rax
    jns .poll
    xor edx, edx
.poll: mov eax, 7
    lea rdi, [pfd]
    mov esi, 1
    syscall
    mov ebx, eax
    cmp dword [rep_key], 0      ; tasto tenuto premuto
    je .ev
    call now_ms
    cmp rax, [rep_at]
    jb .ev
    mov ecx, 1000
    xor edx, edx
    push rax
    mov eax, ecx
    div dword [rep_rate]
    pop rcx
    add rax, rcx
    mov [rep_at], rax
    mov edi, [rep_key]
    call key_press
.ev: test ebx, ebx
    jle .loop
    call wl_read
    test eax, eax
    jnz .loop
.bye: xor edi, edi
    mov eax, 231
    syscall

.bindone:                       ; r12d = oggetto, r13 = interfaccia, r14d = versione
    mov edi, REGISTRY
    xor esi, esi
    call w_req
    lea rax, [gname]
    mov edi, [rax + r12 * 4]
    call w_put
    mov rsi, r13
    call w_str
    mov edi, r14d
    call w_put
    mov edi, r12d
    call w_put
    jmp w_end

.nofont: mov eax, 1
    mov edi, 2
    lea rsi, [s_nofont]
    mov edx, nofont_n
    syscall
    jmp die
.nowl: mov eax, 1
    mov edi, 2
    lea rsi, [s_nowl]
    mov edx, nowl_n
    syscall
    jmp die
