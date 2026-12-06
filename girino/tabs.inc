; =============================================================================
;  Girino - tabs.inc (incluso da ui.asm): la finestra con le schede
;
;  "girino [URL]" apre la finestra Wayland e, per ogni scheda, un processo figlio
;  "girino --tab URL L A MODO" (vedi tab_main in frame.inc): la scheda disegna barra e pagina in una
;  memoria condivisa, il padre mostra le linguette e sotto il fotogramma della scheda attiva, e le
;  passa mouse e tastiera. Cosi' una pagina lenta o bloccata non ferma la finestra, e se una scheda
;  cade le altre restano. Il padre tiene anche gli appunti (wl_data_device) per tutte le schede.
;    Ctrl-T nuova scheda, Ctrl-W chiude, Ctrl-Tab / Ctrl-Maiusc-Tab (o Ctrl-PagGiu/PagSu) cambia,
;    Ctrl-1..8 la scheda n, Ctrl-9 l'ultima, Ctrl-Maiusc-T riapre l'ultima chiusa, Esc o il
;    pulsante di stop fermano il caricamento, clic centrale su una linguetta la chiude.
; =============================================================================

TAB_MAX     equ 16
TAB_H       equ 28              ; altezza della fila di linguette
TB_SHM      equ 0               ; memoria condivisa (FR_BYTES)
TB_PID      equ 8
TB_SOCK     equ 12
TB_FD       equ 16              ; memfd della memoria condivisa (resta per le rinascite)
TB_DEAD     equ 20              ; 1 = processo finito (e non rinato)
TB_T0       equ 24              ; quando e' nato (ms)
TB_SIZE     equ 32
DDM         equ 14              ; wl_data_device_manager
DDEV        equ 15              ; wl_data_device
SRC0        equ 3000            ; id delle wl_data_source (3000..3999: il compositore ne accetta < 4096)
CLIP_MAX    equ 65536

section .bss
host_mode:  resb 1
host_grab:  resb 1              ; la pagina ha avuto la pressione: anche il rilascio va a lei
ptr_in:     resb 1              ; il puntatore e' sulla pagina
tabs:       resb TAB_MAX * TB_SIZE
tab_n:      resd 1
tab_cur:    resd 1
tab_hover:  resd 1
ddm_name:   resd 1
src_id:     resd 1              ; la nostra wl_data_source attuale (0 = nessuna)
src_next:   resd 1
sel_offer:  resd 1              ; offerta degli appunti di un altro programma
rx_fds:     resd 16             ; descrittori arrivati con gli eventi
rx_n:       resd 1
rx_pos:     resd 1
clip_len:   resd 1
clip_buf:   resb CLIP_MAX
closed_url: resb URL_MAX        ; ultima scheda chiusa (Ctrl-Maiusc-T)
tab_arg:    resb URL_MAX
tab_mode_s: resb 4

section .rodata
s_otab:     db "--tab", 0
s_ddm:      db "wl_data_device_manager", 0
s_mime1:    db "text/plain;charset=utf-8", 0
s_mime2:    db "text/plain", 0
s_mime3:    db "UTF8_STRING", 0
s_newtab:   db "Nuova scheda", 0
s_tabdead:  db "La scheda non risponde. Ctrl-W per chiuderla.", 0
s_spin:     db "|/-\"

section .text

; tab_ptr: eax = indice -> rax = scheda
tab_ptr:
    imul eax, eax, TB_SIZE
    lea rax, [tabs + rax]
    ret

; tab_cur_ptr: -> rax = scheda attiva (0 se non ce ne sono)
tab_cur_ptr:
    xor eax, eax
    cmp dword [tab_n], 0
    je .r
    mov eax, [tab_cur]
    jmp tab_ptr
.r:
    ret

; tab_page_size: -> edx = larghezza, ecx = altezza della pagina nella scheda
tab_page_size:
    mov edx, [win_w]
    mov ecx, [win_h]
    sub ecx, TAB_H + TOOL_H
    ret

; tab_spawn: rbx = scheda, rsi = indirizzo, edx = modo (0, 1, 2) -> processo figlio
tab_spawn:
    push r12
    push r13
    push r14
    push r15
    mov r12, rsi
    add edx, '0'
    mov [tab_mode_s], dl
    mov byte [tab_mode_s + 1], 0
    lea rdi, [tab_arg]          ; l'indirizzo puo' stare nella memoria della scheda: se ne fa una copia
    cmp rdi, r12
    je .cp
    mov rsi, r12
    mov ecx, URL_MAX - 1
.c:
    mov al, [rsi]
    mov [rdi], al
    test al, al
    jz .cp
    inc rsi
    inc rdi
    dec ecx
    jnz .c
    mov byte [rdi], 0
.cp:
    mov dword [rbx + TB_DEAD], 1
    cmp qword [rbx + TB_SHM], 0
    jne .shm
    lea rdi, [s_argv0]          ; memoria condivisa
    mov esi, 1                  ; MFD_CLOEXEC
    SYS 319
    test eax, eax
    js .fail
    mov r13d, eax
    mov edi, eax
    mov esi, FR_BYTES
    SYS 77
    test eax, eax
    jnz .failm
    xor edi, edi
    mov esi, FR_BYTES
    mov edx, 3
    mov r10d, 1                 ; MAP_SHARED
    mov r8d, r13d
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    ja .failm
    mov [rbx + TB_SHM], rax
    mov [rbx + TB_FD], r13d
.shm:
    sub rsp, 16                 ; socket
    mov edi, 1                  ; AF_UNIX
    mov esi, 0x80001            ; SOCK_STREAM | SOCK_CLOEXEC
    xor edx, edx
    mov r10, rsp
    SYS 53
    mov r14d, [rsp]             ; il nostro capo
    mov r15d, [rsp + 4]         ; quello del figlio
    add rsp, 16
    test eax, eax
    jnz .fail
    mov [rbx + TB_SOCK], r14d
    call tab_page_size
    push rcx
    mov eax, edx
    lea rdi, [fr_num]
    call fr_utoa
    pop rax
    lea rdi, [fr_num + 32]
    call fr_utoa
    SYS 57                      ; fork
    test eax, eax
    js .failf
    jz .child
    mov [rbx + TB_PID], eax
    mov edi, r15d
    SYS 3
    mov dword [rbx + TB_DEAD], 0
    call now_ms
    mov [rbx + TB_T0], eax
    jmp .out
.child:
    mov edi, r15d
    mov esi, 3
    SYS 33                      ; dup2: i duplicati non hanno CLOEXEC
    mov edi, [rbx + TB_FD]
    mov esi, 4
    SYS 33
    sub rsp, 64
    lea rax, [s_argv0]
    mov [rsp], rax
    lea rax, [s_otab]
    mov [rsp + 8], rax
    lea rax, [tab_arg]
    mov [rsp + 16], rax
    lea rax, [fr_num]
    mov [rsp + 24], rax
    lea rax, [fr_num + 32]
    mov [rsp + 32], rax
    lea rax, [tab_mode_s]
    mov [rsp + 40], rax
    mov qword [rsp + 48], 0
    lea rdi, [s_selfexe]
    mov rsi, rsp
    mov rdx, [envp]
    SYS 59
    mov edi, 127
    SYS 60
.failf:
    mov edi, r14d
    SYS 3
    mov edi, r15d
    SYS 3
    jmp .fail
.failm:
    mov edi, r13d
    SYS 3
.fail:
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    ret

; tab_stop_proc: rbx = scheda -> il processo finisce (la memoria condivisa resta)
tab_stop_proc:
    cmp dword [rbx + TB_DEAD], 0
    jne .r
    mov edi, [rbx + TB_PID]
    mov esi, 9
    SYS 62
    mov edi, [rbx + TB_PID]
    xor esi, esi
    xor edx, edx
    xor r10d, r10d
    SYS 61                      ; wait4: niente processi zombi
    mov edi, [rbx + TB_SOCK]
    SYS 3
    mov dword [rbx + TB_DEAD], 1
.r:
    ret

; tab_new: rsi = indirizzo, edx = 1 in primo piano -> scheda nuova dopo quella attiva
tab_new:
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13d, edx
    mov eax, [tab_n]
    cmp eax, TAB_MAX
    jae .r
    mov ecx, [tab_cur]          ; posto: dopo l'attiva (la prima va a 0)
    inc ecx
    test eax, eax
    jnz .pos
    xor ecx, ecx
.pos:
    push rcx
    mov eax, [tab_n]            ; si fa spazio spostando quelle dopo
.mv:
    cmp eax, ecx
    jle .mvd
    push rax
    push rcx
    dec eax
    call tab_ptr
    mov rsi, rax
    lea rdi, [rax + TB_SIZE]
    mov ecx, TB_SIZE
    rep movsb
    pop rcx
    pop rax
    dec eax
    jmp .mv
.mvd:
    mov eax, [rsp]
    call tab_ptr
    mov rbx, rax
    mov rdi, rax
    xor eax, eax
    mov ecx, TB_SIZE
    rep stosb
    inc dword [tab_n]
    pop rcx
    cmp dword [tab_n], 1
    je .fg
    test r13d, r13d
    jz .bg
.fg:
    mov [tab_cur], ecx
    jmp .sp
.bg:
    cmp ecx, [tab_cur]          ; in secondo piano: l'attiva resta quella
    ja .sp
    inc dword [tab_cur]
.sp:
    mov rsi, r12
    xor edx, edx
    call tab_spawn
    call host_title
    mov byte [dirty], 1
.r:
    pop r13
    pop r12
    pop rbx
    ret

; tab_close: eax = indice
tab_close:
    push rbx
    push r12
    mov r12d, eax
    call tab_ptr
    mov rbx, rax
    mov rsi, [rbx + TB_SHM]     ; per Ctrl-Maiusc-T
    test rsi, rsi
    jz .k
    add rsi, H_URL
    lea rdi, [closed_url]
    call copy_cstr
.k:
    call tab_stop_proc
    mov rdi, [rbx + TB_SHM]
    test rdi, rdi
    jz .nm
    mov esi, FR_BYTES
    SYS 11
    mov edi, [rbx + TB_FD]
    SYS 3
.nm:
    lea rdi, [rbx]              ; le schede dopo tornano indietro di un posto
    lea rsi, [rbx + TB_SIZE]
    mov eax, [tab_n]
    dec eax
    sub eax, r12d
    imul ecx, eax, TB_SIZE
    rep movsb
    dec dword [tab_n]
    jz .last
    mov eax, [tab_cur]
    cmp r12d, eax
    ja .t
    jb .dec
    mov eax, [tab_n]            ; era l'attiva: la successiva (o l'ultima)
    dec eax
    cmp r12d, eax
    jbe .t
    mov [tab_cur], eax
    jmp .t
.dec:
    dec dword [tab_cur]
.t:
    call host_title
    mov byte [dirty], 1
    pop r12
    pop rbx
    ret
.last:                          ; chiusa l'ultima: si chiude la finestra
    mov byte [running], 0
    pop r12
    pop rbx
    ret

; tab_select: eax = indice
tab_select:
    cmp eax, [tab_n]
    jae .r
    cmp eax, [tab_cur]
    je .r
    push rax
    call tab_cur_ptr            ; la scheda lasciata: il puntatore non c'e' piu'
    mov rdi, rax
    mov esi, FM_LEAVE
    call tab_send
    pop rax
    mov [tab_cur], eax
    mov byte [ptr_in], 0
    call host_title
    mov byte [dirty], 1
.r:
    ret

; tab_send: rdi = scheda, esi = tipo, edx, ecx, r8d = dati
tab_send:
    test rdi, rdi
    jz .r
    cmp dword [rdi + TB_DEAD], 0
    jne .r
    mov [fr_msg], esi
    mov [fr_msg + 4], edx
    mov [fr_msg + 8], ecx
    mov [fr_msg + 12], r8d
    mov edi, [rdi + TB_SOCK]
    lea rsi, [fr_msg]
    mov edx, 16
    mov r10d, 0x4040            ; MSG_DONTWAIT | MSG_NOSIGNAL
    xor r8d, r8d
    xor r9d, r9d
    SYS 44
.r:
    ret

; tab_cur_send: esi = tipo, edx, ecx, r8d -> alla scheda attiva
tab_cur_send:
    push rsi
    push rdx
    push rcx
    push r8
    call tab_cur_ptr
    mov rdi, rax
    pop r8
    pop rcx
    pop rdx
    pop rsi
    jmp tab_send

; tab_restart: rbx = scheda, esi = modo (1 interrotta, 2 caduta) -> rinasce sullo stesso indirizzo
tab_restart:
    push r12
    mov r12d, esi
    call tab_stop_proc
    mov rsi, [rbx + TB_SHM]
    and dword [rsi + H_FLAGS], ~HF_LOADING
    add rsi, H_URL
    mov edx, r12d
    call tab_spawn
    mov byte [dirty], 1
    pop r12
    ret

; tab_stop: ferma il caricamento della scheda attiva
tab_stop:
    push rbx
    call tab_cur_ptr
    test rax, rax
    jz .r
    mov rbx, rax
    mov rax, [rbx + TB_SHM]
    test dword [rax + H_FLAGS], HF_LOADING
    jz .r
    mov esi, 1
    call tab_restart
.r:
    pop rbx
    ret

; tabs_resize: la finestra ha cambiato misura -> tutte le schede
tabs_resize:
    push rbx
    push r12
    xor r12d, r12d
.l:
    cmp r12d, [tab_n]
    jae .r
    mov eax, r12d
    call tab_ptr
    mov rdi, rax
    call tab_page_size
    mov esi, FM_SIZE
    xor r8d, r8d
    call tab_send
    inc r12d
    jmp .l
.r:
    pop r12
    pop rbx
    ret

; tabs_pollfds: rdi = posto per le struct pollfd -> eax = quante
tabs_pollfds:
    xor eax, eax
    xor ecx, ecx
.l:
    cmp ecx, [tab_n]
    jae .r
    imul edx, ecx, TB_SIZE
    lea rsi, [tabs + rdx]
    cmp dword [rsi + TB_DEAD], 0
    jne .n
    mov edx, [rsi + TB_SOCK]
    mov [rdi + rax * 8], edx
    mov dword [rdi + rax * 8 + 4], 1
    inc eax
.n:
    inc ecx
    jmp .l
.r:
    ret

; tabs_dispatch: rdi = le struct pollfd riempite (stesso ordine di tabs_pollfds)
tabs_dispatch:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    xor r13d, r13d              ; indice nelle pollfd
    xor r14d, r14d              ; scheda
.l:
    cmp r14d, [tab_n]
    jae .r
    mov eax, r14d
    call tab_ptr
    mov rbx, rax
    cmp dword [rbx + TB_DEAD], 0
    jne .n
    movzx eax, word [r12 + r13 * 8 + 6]
    inc r13d
    test eax, eax
    jz .n
    mov edi, [rbx + TB_SOCK]
    lea rsi, [fr_in]
    mov edx, 256
    SYS 0
    test rax, rax
    jle .dead
    mov r15, rax
    xor ecx, ecx
.msg:                           ; i messaggi arrivati (16 byte l'uno)
    lea rax, [rcx + 16]
    cmp rax, r15
    ja .n
    push rcx
    push qword [tab_n]
    lea rsi, [fr_in + rcx]
    call tab_msg_in
    pop rax
    pop rcx
    cmp eax, [tab_n]            ; schede chiuse o aggiunte: le pollfd non valgono piu'
    jne .r
    add ecx, 16
    jmp .msg
.dead:                          ; il figlio e' finito da solo: e' caduto
    mov edi, [rbx + TB_SOCK]
    SYS 3
    mov edi, [rbx + TB_PID]
    xor esi, esi
    xor edx, edx
    xor r10d, r10d
    SYS 61
    mov dword [rbx + TB_DEAD], 1
    mov byte [dirty], 1
    call now_ms
    sub eax, [rbx + TB_T0]
    cmp eax, 3000               ; caduto appena nato: non si riprova (sarebbe un giro infinito)
    jl .n
    mov esi, 2
    call tab_restart
.n:
    inc r14d
    jmp .l
.r:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; tab_msg_in: rbx = scheda, rsi = messaggio, r14d = suo indice
tab_msg_in:
    mov eax, [rsi]
    cmp eax, FM_FRAME
    je .frame
    cmp eax, FM_STATE
    je .state
    cmp eax, FM_NEWTAB
    je .newtab
    cmp eax, FM_COPY
    je .copy
    cmp eax, FM_CLOSE
    je .close
    ret
.frame:
    cmp r14d, [tab_cur]
    jne .r
    mov byte [dirty], 1
.r:
    ret
.state:
    mov byte [dirty], 1         ; la linguetta cambia
    cmp r14d, [tab_cur]
    jne .r
    jmp host_title
.newtab:
    mov edx, [rsi + 4]
    mov rsi, [rbx + TB_SHM]
    add rsi, H_REQ
    jmp tab_new
.copy:
    mov ecx, [rsi + 4]
    cmp ecx, TEXT_MAX
    jbe .c1
    mov ecx, TEXT_MAX
.c1:
    mov [clip_len], ecx
    mov rsi, [rbx + TB_SHM]
    add rsi, H_TEXT
    lea rdi, [clip_buf]
    rep movsb
    jmp clip_offer
.close:
    mov eax, r14d
    jmp tab_close

; ----------------------------------------------------------------------------
;  Disegno
; ----------------------------------------------------------------------------
; tab_w: -> eax = larghezza di una linguetta
tab_w:
    mov eax, [win_w]
    sub eax, 40
    xor edx, edx
    mov ecx, [tab_n]
    test ecx, ecx
    jz .m
    div ecx
.m:
    cmp eax, 220
    jle .r
    mov eax, 220
.r:
    ret

host_draw:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov dword [clip_y0], 0
    mov eax, [win_h]
    mov [clip_y1], eax
    mov dword [g_scale], 1
    mov dword [g_bold], 0
    mov dword [g_prop], 0
    xor edi, edi
    xor esi, esi
    mov edx, [win_w]
    mov ecx, TAB_H
    mov r8d, 0x8FA88A
    call fill_rect
    call tab_w
    mov r15d, eax
    xor r12d, r12d
.tab:
    cmp r12d, [tab_n]
    jae .plus
    mov eax, r12d
    call tab_ptr
    mov rbx, rax
    mov r13d, r15d              ; x della linguetta
    imul r13d, r12d
    add r13d, 4
    mov edi, r13d
    mov esi, 4
    lea edx, [r15 - 3]
    mov ecx, TAB_H - 4
    mov r8d, 0xBFCFBA
    cmp r12d, [tab_cur]
    jne .bg
    mov r8d, 0xD8D8D8           ; l'attiva ha il colore della barra
    mov esi, 3
    mov ecx, TAB_H - 3
.bg:
    call fill_rect
    mov dword [g_color], 0x202020
    mov rsi, [rbx + TB_SHM]
    lea r14, [rsi + H_TITLE]
    cmp byte [r14], 0
    jne .tt
    lea r14, [rsi + H_URL]
    cmp byte [r14], 0
    jne .tt
    lea r14, [s_newtab]
.tt:
    lea edi, [r13 + 8]
    test dword [rsi + H_FLAGS], HF_LOADING
    jz .nl
    call now_ms                 ; caricamento: una rotellina
    shr eax, 7
    and eax, 3
    lea rsi, [s_spin + rax]
    mov edx, 1
    lea edi, [r13 + 6]
    mov r9d, 9
    mov dword [g_color], 0x2E7D32
    call draw_text
    mov dword [g_color], 0x202020
    lea edi, [r13 + 20]
.nl:
    mov eax, r15d               ; caratteri che ci stanno
    add eax, r13d
    sub eax, edi
    sub eax, 24
    jle .nt
    shr eax, 3
    mov rsi, r14
    push rdi
    push rax
    mov rdi, rsi
    call cstr_len
    pop rcx
    pop rdi
    cmp rax, rcx
    jbe .tl
    mov rax, rcx
.tl:
    mov rdx, rax
    mov rsi, r14
    mov r9d, 9
    call draw_text
.nt:
    lea edi, [r13 + r15 - 22]   ; x di chiusura
    mov esi, 6
    lea rdx, [ic_x]
    mov r8d, 0x505050
    cmp r12d, [tab_hover]
    jne .x
    mov r8d, 0xC03030
.x:
    call draw_icon
    inc r12d
    jmp .tab
.plus:
    mov edi, r15d
    imul edi, [tab_n]
    add edi, 8
    mov esi, 6
    lea rdx, [ic_plus]
    mov r8d, 0x203020
    call draw_icon
    ; la scheda attiva
    call tab_cur_ptr
    test rax, rax
    jz .out
    mov rbx, rax
    mov rsi, [rbx + TB_SHM]
    mov r12d, [rsi]             ; misure del fotogramma
    mov r13d, [rsi + 4]
    test r12d, r12d
    jz .empty
    cmp dword [rbx + TB_DEAD], 0
    jne .empty
    call fr_front
    mov r14, rax                ; pixel della scheda
    xor r15d, r15d              ; riga
.row:
    mov eax, [win_h]
    sub eax, TAB_H
    cmp r15d, eax
    jge .fill
    cmp r15d, r13d
    jge .fill
    mov eax, r15d
    imul eax, r12d
    lea rsi, [r14 + rax * 4]
    lea eax, [r15 + TAB_H]
    imul eax, [win_w]
    mov rdi, [pix]
    lea rdi, [rdi + rax * 4]
    mov ecx, r12d
    cmp ecx, [win_w]
    jbe .cw
    mov ecx, [win_w]
.cw:
    rep movsd
    mov eax, [win_w]            ; a destra del fotogramma (finestra appena allargata)
    sub eax, r12d
    jle .nr
    mov ecx, eax
    mov eax, 0xFFFFFF
    rep stosd
.nr:
    inc r15d
    jmp .row
.fill:
    lea esi, [r15 + TAB_H]
    xor edi, edi
    mov edx, [win_w]
    mov ecx, [win_h]
    sub ecx, esi
    mov r8d, 0xFFFFFF
    call fill_rect
    jmp .load
.empty:
    xor edi, edi
    mov esi, TAB_H
    mov edx, [win_w]
    mov ecx, [win_h]
    sub ecx, TAB_H
    mov r8d, 0xFFFFFF
    call fill_rect
    cmp dword [rbx + TB_DEAD], 0
    je .load
    mov dword [g_color], 0x802020
    lea rsi, [s_tabdead]
    mov edi, 16
    mov r9d, TAB_H + TOOL_H + 16
    call text_c
.load:
    mov rsi, [rbx + TB_SHM]     ; caricamento: una striscia che corre sotto la barra
    test dword [rsi + H_FLAGS], HF_LOADING
    jz .out
    xor edi, edi
    mov esi, TAB_H + TOOL_H - 3
    mov edx, [win_w]
    mov ecx, 3
    mov r8d, 0xC8E6C9
    call fill_rect
    call now_ms
    xor edx, edx
    mov ecx, [win_w]
    add ecx, 200
    imul rax, rax, 1            ; 1 px al ms
    shr rax, 1
    div rcx
    lea edi, [rdx - 200]
    mov esi, TAB_H + TOOL_H - 3
    mov edx, 200
    mov ecx, 3
    mov r8d, 0x2E7D32
    call fill_rect
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; host_title: titolo della finestra = titolo della scheda attiva
host_title:
    call tab_cur_ptr
    test rax, rax
    jz .r
    mov rsi, [rax + TB_SHM]
    add rsi, H_TITLE
    lea rdi, [title_buf]
    mov ecx, 200
.c:
    mov al, [rsi]
    test al, al
    jz .e
    mov [rdi], al
    inc rsi
    inc rdi
    dec ecx
    jnz .c
.e:
    lea rax, [title_buf]
    cmp rdi, rax
    jne .s
    mov rsi, s_newtab
    call copy_cstr
.s:
    mov rsi, s_suffix
    call copy_cstr
    mov edi, TOP
    mov esi, 2
    call wl_req
    lea rsi, [title_buf]
    call wl_puts
    call wl_end
.r:
    ret

; tab_any_loading: -> eax = 1 se la scheda attiva sta caricando
tab_any_loading:
    call tab_cur_ptr
    test rax, rax
    jz .r
    mov rax, [rax + TB_SHM]
    mov eax, [rax + H_FLAGS]
    and eax, HF_LOADING
.r:
    ret

; ----------------------------------------------------------------------------
;  Ingressi
; ----------------------------------------------------------------------------
; tab_at: -> eax = linguetta sotto il puntatore (-1 nessuna, -2 il "+"), edx = 1 se sulla x
tab_at:
    xor edx, edx
    mov eax, [ptr_y]
    cmp eax, TAB_H
    jge .no
    call tab_w
    mov ecx, eax
    mov eax, [ptr_x]
    sub eax, 4
    js .no
    push rcx
    xor edx, edx
    div ecx
    pop rcx
    cmp eax, [tab_n]
    jae .plus
    mov r8d, edx                ; x dentro la linguetta
    xor edx, edx
    sub ecx, 24
    cmp r8d, ecx
    jl .r
    mov edx, 1
.r:
    ret
.plus:
    mov eax, [tab_n]            ; subito dopo l'ultima
    imul eax, ecx
    add eax, 4
    mov ecx, [ptr_x]
    sub ecx, eax
    cmp ecx, 28
    jae .no
    mov eax, -2
    xor edx, edx
    ret
.no:
    mov eax, -1
    xor edx, edx
    ret

host_motion:
    mov eax, [ptr_y]
    cmp eax, TAB_H
    jl .strip
    cmp byte [ptr_in], 0
    jne .mv
    mov byte [ptr_in], 1
    cmp dword [tab_hover], -1
    je .mv
    mov dword [tab_hover], -1
    mov byte [dirty], 1
.mv:
    mov esi, FM_MOVE
    mov edx, [ptr_x]
    mov ecx, [ptr_y]
    sub ecx, TAB_H
    xor r8d, r8d
    jmp tab_cur_send
.strip:
    cmp byte [host_grab], 0     ; trascinando dalla pagina il puntatore resta suo
    jne .mv
    cmp byte [ptr_in], 0
    je .h
    mov byte [ptr_in], 0
    mov esi, FM_LEAVE
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call tab_cur_send
.h:
    call tab_at
    test edx, edx
    jnz .hx
    mov eax, -1
.hx:
    cmp eax, [tab_hover]
    je .r
    mov [tab_hover], eax
    mov byte [dirty], 1
.r:
    ret

; host_button: esi = 1 premuto / 0 rilasciato (btn = 0 sinistro, 1 centrale, 2 destro)
host_button:
    test esi, esi
    jz .up
    mov eax, [ptr_y]
    cmp eax, TAB_H
    jl .strip
    cmp dword [btn], 0          ; stop mentre la scheda e' bloccata a caricare
    jne .fwd
    sub eax, TAB_H
    cmp eax, 4
    jl .fwd
    cmp eax, 28
    jge .fwd
    mov eax, [ptr_x]
    cmp eax, BTN_RELOAD
    jl .fwd
    cmp eax, BTN_RELOAD + 24
    jge .fwd
    call tab_any_loading
    test eax, eax
    jz .fwd
    jmp tab_stop
.fwd:
    mov byte [host_grab], 1
    mov esi, FM_MOVE
    mov edx, [ptr_x]
    mov ecx, [ptr_y]
    sub ecx, TAB_H
    xor r8d, r8d
    call tab_cur_send
    mov esi, FM_BUTTON
    mov edx, 1
    mov ecx, [btn]
    xor r8d, r8d
    jmp tab_cur_send
.up:
    cmp byte [host_grab], 0
    je .r
    mov byte [host_grab], 0
    mov esi, FM_BUTTON
    xor edx, edx
    mov ecx, [btn]
    xor r8d, r8d
    jmp tab_cur_send
.strip:
    call tab_at
    cmp eax, -1
    je .r
    cmp eax, -2
    je .plus
    cmp dword [btn], 1          ; centrale: chiude
    je .close
    cmp dword [btn], 0
    jne .r
    test edx, edx
    jnz .close
    jmp tab_select
.close:
    jmp tab_close
.plus:
    cmp dword [btn], 0
    jne .r
    mov rsi, s_home
    mov edx, 1
    jmp tab_new
.r:
    ret

; host_wheel: edi = scatti
host_wheel:
    mov eax, [ptr_y]
    cmp eax, TAB_H
    jl .strip
    mov esi, FM_WHEEL
    mov edx, edi
    xor ecx, ecx
    xor r8d, r8d
    jmp tab_cur_send
.strip:                         ; sulla fila delle linguette: cambia scheda
    mov eax, [tab_cur]
    add eax, edi
    js .r
    jmp tab_select
.r:
    ret

; host_key: edi = codice, esi = 1 premuto / 0 rilasciato
host_key:
    test esi, esi
    jz .fwd
    mov eax, [mods]
    test al, 4
    jz .noctrl
    cmp edi, 20                 ; T
    je .t
    cmp edi, 17                 ; W
    je .w
    cmp edi, 15                 ; Tab
    je .tab
    cmp edi, 109                ; PagGiu
    je .next
    cmp edi, 104                ; PagSu
    je .prev
    cmp edi, 47                 ; V
    je host_paste
    cmp edi, 2
    jb .noctrl
    cmp edi, 10
    ja .noctrl
    je .lastt
    lea eax, [rdi - 2]          ; Ctrl-1..8
    jmp tab_select
.lastt:
    mov eax, [tab_n]
    dec eax
    jmp tab_select
.noctrl:
    cmp edi, 1                  ; Esc durante un caricamento: stop
    jne .fwd
    call tab_any_loading
    test eax, eax
    jnz tab_stop
    mov edi, 1
    mov esi, 1
.fwd:
    mov edx, edi
    mov ecx, esi
    mov r8d, [mods]
    mov esi, FM_KEY
    jmp tab_cur_send
.t:
    test al, 1                  ; Ctrl-Maiusc-T: riapre l'ultima chiusa
    jz .tn
    cmp byte [closed_url], 0
    je .tn
    lea rsi, [closed_url]
    mov edx, 1
    call tab_new
    mov byte [closed_url], 0
    ret
.tn:
    mov rsi, s_home
    mov edx, 1
    jmp tab_new
.w:
    mov eax, [tab_cur]
    jmp tab_close
.tab:
    test al, 1
    jnz .prev
.next:
    mov eax, [tab_cur]
    inc eax
    cmp eax, [tab_n]
    jb .sel
    xor eax, eax
.sel:
    jmp tab_select
.prev:
    mov eax, [tab_cur]
    dec eax
    jns .sel
    mov eax, [tab_n]
    dec eax
    jmp tab_select

; ----------------------------------------------------------------------------
;  Appunti (wl_data_device)
; ----------------------------------------------------------------------------
; clip_offer: clip_buf diventa la selezione degli appunti
clip_offer:
    cmp dword [ddm_name], 0
    je .r
    mov eax, [src_id]
    test eax, eax
    jz .new
    mov edi, eax                ; la vecchia sorgente non serve piu'
    mov esi, 1
    call wl_req
    call wl_end
.new:
    mov eax, [src_next]
    inc eax
    cmp eax, 1000
    jb .sn
    xor eax, eax
.sn:
    mov [src_next], eax
    add eax, SRC0
    mov [src_id], eax
    mov edi, DDM
    xor esi, esi
    call wl_req
    mov edi, [src_id]
    call wl_put
    call wl_end
    mov rsi, s_mime1
    call .offer
    mov rsi, s_mime2
    call .offer
    mov rsi, s_mime3
    call .offer
    mov edi, DDEV
    mov esi, 1                  ; set_selection(sorgente, serial)
    call wl_req
    mov edi, [src_id]
    call wl_put
    mov edi, [serial]
    call wl_put
    call wl_end
.r:
    ret
.offer:
    push rsi
    mov edi, [src_id]
    xor esi, esi
    call wl_req
    pop rsi
    call wl_puts
    jmp wl_end

; host_paste: Ctrl-V -> il testo degli appunti alla scheda attiva
host_paste:
    push rbx
    push r12
    call tab_cur_ptr
    test rax, rax
    jz .r
    mov rbx, rax
    cmp dword [src_id], 0       ; gli appunti sono nostri
    je .other
    mov ecx, [clip_len]
    mov r12d, ecx
    lea rsi, [clip_buf]
    jmp .send
.other:
    mov eax, [sel_offer]
    test eax, eax
    jz .r
    sub rsp, 16
    mov rdi, rsp
    mov esi, 0x80000            ; O_CLOEXEC
    SYS 293                     ; pipe2
    test eax, eax
    jnz .nopipe
    mov edi, [sel_offer]
    mov esi, 1                  ; receive(mime, fd)
    call wl_req
    mov rsi, s_mime1
    call wl_puts
    call wl_end
    mov edi, [rsp + 4]
    call wl_flush
    mov edi, [rsp + 4]
    SYS 3
    xor r12d, r12d              ; byte letti
.rd:
    mov eax, [rsp]
    mov [rsp + 8], eax
    mov dword [rsp + 12], 1     ; POLLIN
    lea rdi, [rsp + 8]
    mov esi, 1
    mov edx, 1000
    SYS 7
    test eax, eax
    jle .rdone
    mov edi, [rsp]
    lea rsi, [clip_buf + r12]
    mov edx, TEXT_MAX
    sub edx, r12d
    jle .rdone
    SYS 0
    test rax, rax
    jle .rdone
    add r12d, eax
    jmp .rd
.rdone:
    mov edi, [rsp]
    SYS 3
.nopipe:
    add rsp, 16
    lea rsi, [clip_buf]
    mov ecx, r12d
.send:
    cmp ecx, TEXT_MAX
    jbe .s1
    mov ecx, TEXT_MAX
    mov r12d, ecx
.s1:
    mov rdi, [rbx + TB_SHM]
    add rdi, H_PASTE
    rep movsb
    mov rdi, rbx
    mov esi, FM_PASTE
    mov edx, r12d
    xor ecx, ecx
    xor r8d, r8d
    call tab_send
.r:
    pop r12
    pop rbx
    ret

; host_event: edi = oggetto, esi = codice, rdx = argomenti (eventi che solo il padre riceve)
host_event:
    cmp edi, DDEV
    je .ddev
    cmp edi, [src_id]
    je .src
    ret
.ddev:
    cmp esi, 5                  ; selection(offerta o 0)
    jne .r
    mov eax, [sel_offer]
    test eax, eax
    jz .s
    cmp eax, [rdx]
    je .r
    push rdx
    mov edi, eax                ; via la vecchia offerta
    mov esi, 2
    call wl_req
    call wl_end
    pop rdx
.s:
    mov eax, [rdx]
    mov [sel_offer], eax
.r:
    ret
.src:
    cmp esi, 1                  ; send(mime, fd): il testo va scritto nel descrittore
    je .send
    cmp esi, 2                  ; cancelled: un altro programma ha preso gli appunti
    jne .r
    mov edi, [src_id]
    mov esi, 1
    call wl_req
    call wl_end
    mov dword [src_id], 0
    ret
.send:
    mov eax, [rx_pos]
    cmp eax, [rx_n]
    jae .r
    inc dword [rx_pos]
    mov eax, [rx_fds + rax * 4]
    push rax
    lea rsi, [clip_buf]
    mov edx, [clip_len]
.w:
    test edx, edx
    jle .wd
    mov edi, [rsp]
    push rsi
    push rdx
    SYS 1
    pop rdx
    pop rsi
    test rax, rax
    jle .wd
    add rsi, rax
    sub edx, eax
    jmp .w
.wd:
    pop rdi
    SYS 3
    ret

; host_main: dopo la connessione Wayland -> prima scheda e giro degli eventi (non torna)
host_main:
    mov dword [tab_hover], -1
    mov byte [host_mode], 1
    call tab_new                ; rsi = indirizzo, edx = 1
    xor edi, edi
    dec edi
    call wl_flush
.loop:
    call redraw
    xor edi, edi
    dec edi
    call wl_flush
    sub rsp, 8 * (TAB_MAX + 1) + 8
    mov eax, [wl]
    mov [rsp], eax
    mov dword [rsp + 4], 1      ; POLLIN
    lea rdi, [rsp + 8]
    call tabs_pollfds
    inc eax
    mov [fr_nfds], eax
    mov edx, -1
    cmp dword [rep_key], 0
    je .anim
    call now_ms
    mov rcx, [rep_at]
    sub rcx, rax
    mov edx, 0
    jle .poll
    mov edx, ecx
.anim:
    push rdx
    call tab_any_loading        ; la rotellina gira
    pop rdx
    test eax, eax
    jz .poll
    cmp edx, -1
    je .a1
    cmp edx, 60
    jle .poll
.a1:
    mov edx, 60
    mov byte [dirty], 1
.poll:
    mov rdi, rsp
    mov esi, [fr_nfds]
    SYS 7
    movzx r12d, word [rsp + 6]
    test eax, eax
    jle .nofr
    lea rdi, [rsp + 8]
    call tabs_dispatch
.nofr:
    add rsp, 8 * (TAB_MAX + 1) + 8
    cmp dword [rep_key], 0
    je .ev
    call now_ms
    cmp rax, [rep_at]
    jl .ev
    mov edi, [rep_key]
    call key_press
    mov ecx, [rep_rate]
    mov eax, 1000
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
    cmp byte [running], 0
    jne .loop
.exit:
    xor ebx, ebx                ; le schede finiscono con la finestra
.k:
    cmp ebx, [tab_n]
    jae .x
    mov eax, ebx
    call tab_ptr
    push rbx
    mov rbx, rax
    call tab_stop_proc
    pop rbx
    inc ebx
    jmp .k
.x:
    xor edi, edi
    SYS 231
