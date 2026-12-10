; =============================================================================
;  Girino - chrome.inc (incluso da ui.asm): l'interfaccia di tutti i giorni
;
;  Barra: indietro, avanti, ricarica/stop, pagina iniziale, indirizzo (con lucchetto per HTTPS,
;  ricerca se il testo non e' un indirizzo), stella dei segnalibri. Cronologia e segnalibri su disco
;  (profilo in /mnt/.girino se il disco e' montato, altrimenti in $HOME/.config/girino), pagine
;  interne about:home, about:cronologia, about:segnalibri. Rotella e tastiera con scorrimento morbido,
;  cerca nella pagina (Ctrl-F), selezione del testo e copia (Ctrl-C), menu del tasto destro,
;  salvataggio di immagini e pagine (Scaricati), zoom (Ctrl +/-/0).
; =============================================================================

BTN_BACK    equ 4               ; x dei pulsanti della barra (24 x 24)
BTN_FWD     equ 30
BTN_RELOAD  equ 56
BTN_HOME    equ 82
ADDR_X      equ 110             ; inizio della casella dell'indirizzo
FIND_H      equ 26              ; barra della ricerca (in basso)
MENU_W      equ 250
MENU_IH     equ 20
SEL_COLOR   equ 0xB4D5FE
FIND_COLOR  equ 0xFF9632
FIND_OTHER  equ 0xFFF176
TEXT_CAP    equ 27000           ; testo copiato al massimo

MA_NEWTAB   equ 1               ; voci del menu
MA_COPYLINK equ 2
MA_IMGTAB   equ 3
MA_SAVEIMG  equ 4
MA_COPYIMG  equ 5
MA_COPY     equ 6
MA_BACK     equ 7
MA_FWD      equ 8
MA_RELOAD   equ 9
MA_STAR     equ 10
MA_SAVEPAGE equ 11
MA_SELALL   equ 12

section .data
hist_p:     dq hist
fwd_p:      dq fwd
zoom:       dd 100

section .bss
fwd_n:      resd 1
fwd:        resb HIST_MAX * URL_MAX
starred:    resb 1
loading:    resb 1
selecting:  resb 1
sel_on:     resb 1
find_on:    resb 1
find_focus: resb 1
menu_on:    resb 1
btn:        resd 1
serial:     resd 1
scroll_tgt: resd 1
scroll_last: resd 1
anim:       resb 1
sel_ax:     resd 1              ; selezione: da (ax, ay) a (bx, by), coordinate della pagina
sel_ay:     resd 1
sel_bx:     resd 1
sel_by:     resd 1
find_buf:   resb 256
find_len:   resd 1
find_item:  resq 1              ; corrispondenza attuale: elemento di testo, scostamento
find_off:   resd 1
find_cnt:   resd 1              ; quante in tutto
find_idx:   resd 1              ; e quale (da 1)
menu_x:     resd 1
menu_y:     resd 1
menu_n:     resd 1
menu_hover: resd 1
menu_act:   resd 16
menu_link:  resb URL_MAX        ; il link e l'immagine sotto il tasto destro
menu_img:   resb URL_MAX
note_buf:   resb 512            ; avviso in basso (salvataggi)
note_until: resq 1
prof_dir:   resb 512
dl_dir:     resb 512
path_buf:   resb 1024
line_buf:   resb 4096
text_buf:   resb TEXT_CAP + 16

section .rodata
%include "icone.inc"
s_search:   db "https://html.duckduckgo.com/html/?q=", 0
s_home:     db "about:home", 0
s_hist_pg:  db "about:cronologia", 0
s_bm_pg:    db "about:segnalibri", 0
s_mnt:      db "/mnt/lost+found", 0
s_mntdir:   db "/mnt/.girino", 0
s_mntdl:    db "/mnt/Scaricati", 0
s_homeenv:  db "HOME="
s_cfg1:     db "/.config", 0
s_cfg2:     db "/girino", 0
s_dl:       db "/Scaricati", 0
s_f_hist:   db "/cronologia", 0
s_f_bm:     db "/segnalibri", 0
s_root:     db "/root", 0
s_find:     db "Cerca:", 0
s_findhelp: db "Invio: successivo   Maiusc+Invio: precedente   Esc: chiudi", 0
s_nomatch:  db "nessun risultato", 0
s_di:       db " di ", 0
s_saved:    db "Salvato in ", 0
s_savefail: db "Salvataggio non riuscito: ", 0
s_bytes:    db " byte", 0
s_defname:  db "pagina.html", 0
s_ctype:    db "content-type:", 0
s_zoom:     db "Zoom ", 0
s_pct:      db "%", 0
m_newtab:   db "Apri il link in una nuova scheda", 0
m_copylink: db "Copia l'indirizzo del link", 0
m_imgtab:   db "Apri l'immagine in una nuova scheda", 0
m_saveimg:  db "Salva l'immagine", 0
m_copyimg:  db "Copia l'indirizzo dell'immagine", 0
m_copy:     db "Copia", 0
m_back:     db "Indietro", 0
m_fwd:      db "Avanti", 0
m_reload:   db "Ricarica", 0
m_star:     db "Aggiungi ai segnalibri", 0
m_unstar:   db "Togli dai segnalibri", 0
m_savepage: db "Salva la pagina", 0
m_selall:   db "Seleziona tutto", 0
a_src2:     db "src", 0
a_target:   db "target", 0
s_blank:    db "_blank", 0
zoom_steps: dd 30, 50, 67, 80, 90, 100, 110, 125, 150, 175, 200, 250, 300, 0

; pagine interne
pg_head:    db "<html><head><meta charset=utf-8><title>", 0
pg_style:   db "</title><style>body{margin:24px auto;max-width:720px;background:#f4f8ec;font-family:sans-serif}"
            db "h1{color:#2e7d32}h2{color:#2e7d32;font-size:1.2em;margin-top:24px}"
            db ".c{border:1px solid #2e7d32;padding:10px;background:#fff}"
            db "li{margin:3px 0}.u{color:#777}a{color:#1a4fa0}</style></head><body>", 0
pg_home_t:  db "Nuova scheda", 0
pg_home_b:  db "<h1>Girino</h1><form class=c action='https://html.duckduckgo.com/html/' method=get>"
            db "Cerca con DuckDuckGo: <input name=q size=40> <input type=submit value=Cerca></form>"
            db "<p>Scrivi un indirizzo o delle parole nella barra in alto. "
            db "Ctrl-T nuova scheda, Ctrl-W chiudi, Ctrl-Tab scheda dopo, Ctrl-L indirizzo, Ctrl-F cerca, "
            db "Ctrl-D segnalibro, Ctrl-H cronologia, Ctrl +/- zoom, tasto centrale: link in una nuova scheda.</p>", 0
pg_bm_h:    db "<h2>Segnalibri</h2><ul>", 0
pg_rec_h:   db "<h2>Visitati di recente</h2><ul>", 0
pg_ul_e:    db "</ul>", 0
pg_more_h:  db "<p><a href='about:cronologia'>Tutta la cronologia</a> &middot; <a href='about:segnalibri'>Tutti i segnalibri</a></p>", 0
pg_none:    db "<li class=u>(ancora nessuno)", 0
pg_hist_t:  db "Cronologia", 0
pg_hist_b:  db "<h1>Cronologia</h1><ul>", 0
pg_bm_t:    db "Segnalibri", 0
pg_bm_b:    db "<h1>Segnalibri</h1><p>Ctrl-D o la stella aggiungono o tolgono la pagina attuale.</p><ul>", 0
pg_li_a:    db "<li><a href=", 34, 0
pg_li_b:    db 34, ">", 0
pg_li_c:    db "</a> <span class=u>", 0
pg_li_d:    db "</span>", 0
pg_tail:    db "</body></html>", 0
pg_stop_t:  db "Caricamento interrotto", 0
pg_stop_b:  db "<h1>Caricamento interrotto</h1><p class=c>Hai fermato il caricamento di <b>", 0
pg_crash_t: db "Scheda chiusa", 0
pg_crash_b: db "<h1>La scheda si e' chiusa</h1><p class=c>Qualcosa e' andato storto mentre si mostrava <b>", 0
pg_retry:   db "</b>.<br>Premi F5 o il pulsante Ricarica per riprovare.</p>", 0
pg_img_t:   db "Immagine", 0
pg_img_a:   db "<div style='text-align:center'><img src=", 34, 0
pg_dl_t:    db "Scaricamento", 0
pg_dl_b:    db "<h1>Scaricamento</h1><p class=c>", 0
pg_img_b:   db 34, "></div></body></html>", 0

section .text

; ============================================================================
;  Cronologia della scheda (indietro / avanti)
; ============================================================================
; hpush: rdi = pila, rsi = &contatore, rdx = indirizzo -> in cima (la piu' vecchia esce se e' piena)
hpush:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    cmp dword [r12], HIST_MAX
    jb .p
    mov rdi, rbx
    lea rsi, [rbx + URL_MAX]
    mov ecx, (HIST_MAX - 1) * URL_MAX
    rep movsb
    mov dword [r12], HIST_MAX - 1
.p:
    mov eax, [r12]
    imul edi, eax, URL_MAX
    add rdi, rbx
    mov rsi, r13
    mov ecx, URL_MAX - 1
.c:
    mov al, [rsi]
    mov [rdi], al
    test al, al
    jz .e
    inc rsi
    inc rdi
    dec ecx
    jnz .c
    mov byte [rdi], 0
.e:
    inc dword [r12]
    pop r13
    pop r12
    pop rbx
    ret

; hpop: rdi = pila, rsi = &contatore, rdx = destinazione (il contatore deve essere > 0)
hpop:
    mov eax, [rsi]
    dec eax
    mov [rsi], eax
    imul eax, eax, URL_MAX
    lea rsi, [rdi + rax]
    mov rdi, rdx
    jmp copy_cstr

go_back:
    cmp dword [hist_n], 0
    je .r
    mov rdi, [fwd_p]
    lea rsi, [fwd_n]
    lea rdx, [cur_url]
    call hpush
    mov rdi, [hist_p]
    lea rsi, [hist_n]
    lea rdx, [tmp_url]
    call hpop
    mov edi, -1
    jmp go_hist
.r:
    ret

; go_hist: edi = -1 indietro / 1 avanti verso tmp_url (pile gia' aggiornate): se la voce l'ha creata
; pushState nello stesso documento, lo script riceve popstate e non si ricarica nulla
go_hist:
    lea rsi, [tmp_url]
    call dom_hist_go
    test eax, eax
    jz .nav
    lea rdi, [tmp_url]
    mov esi, 4
    jmp url_same_doc
.nav:
    lea rdi, [tmp_url]
    xor esi, esi
    jmp navigate

go_forward:
    cmp dword [fwd_n], 0
    je .r
    mov rdi, [hist_p]
    lea rsi, [hist_n]
    lea rdx, [cur_url]
    call hpush
    mov rdi, [fwd_p]
    lea rsi, [fwd_n]
    lea rdx, [tmp_url]
    call hpop
    mov edi, 1
    jmp go_hist
.r:
    ret

reload:
    lea rdi, [tmp_url]
    lea rsi, [cur_url]
    call copy_cstr
    lea rdi, [tmp_url]
    xor esi, esi
    jmp navigate

go_home:
    lea rdi, [tmp_url]
    mov rsi, s_home
    call copy_cstr
    lea rdi, [tmp_url]
    mov esi, 1
    jmp navigate

; ============================================================================
;  Barra degli indirizzi
; ============================================================================
; open_typed: l'indirizzo scritto nella barra. Parole (spazi, nessun punto) -> ricerca
open_typed:
    mov eax, [addr_len]
    lea rsi, [addr]
    mov byte [rsi + rax], 0
.trim:                          ; via gli spazi in testa
    cmp byte [rsi], ' '
    jne .t1
    inc rsi
    jmp .trim
.t1:
    cmp byte [rsi], 0
    je .ret
    xor ecx, ecx                ; primo segmento: c'e' un punto? c'e' ':'?
    xor r8d, r8d                ; punto
    xor r9d, r9d                ; due punti
    xor r10d, r10d              ; spazio (in tutto il testo)
.s:
    mov dl, [rsi + rcx]
    test dl, dl
    jz .end
    cmp dl, ' '
    jne .s1
    mov r10d, 1
.s1:
    cmp dl, '/'
    je .slash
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
.slash:                         ; dopo la prima '/' contano solo gli spazi
    mov dl, [rsi + rcx]
    test dl, dl
    jz .end
    cmp dl, ' '
    jne .sl1
    mov r10d, 1
.sl1:
    inc ecx
    jmp .slash
.end:
    cmp byte [rsi], '/'
    je .rel
    test r9d, r9d
    jz .nosch
    test r10d, r10d             ; "a: b c" con spazi: ricerca; "about:x", "http://..." no
    jz .rel
    cmp byte [rsi + 1], ':'
    jne .search
    jmp .rel
.nosch:
    test r10d, r10d
    jnz .search
    test r8d, r8d
    jz .search                  ; una parola sola senza punti: ricerca
    ; "nome.estensione": htm/html/txt sono file, il resto e' un sito
    mov ecx, [addr_len]
    lea rdx, [addr]
    add rdx, rcx                ; fine
    sub rdx, rsi
    mov ecx, edx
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
.search:
    lea rdi, [tmp_url]
    push rsi
    mov rsi, s_search
    call copy_cstr
    pop rsi
    lea r8, [tmp_url + URL_MAX - 8]
.q:                             ; codifica del modulo: spazio -> +, il resto %XX
    movzx eax, byte [rsi]
    test eax, eax
    jz .qe
    cmp rdi, r8
    jae .qe
    inc rsi
    cmp al, ' '
    jne .q1
    mov byte [rdi], '+'
    inc rdi
    jmp .q
.q1:
    cmp al, '0'
    jb .pct
    cmp al, '9'
    jbe .lit
    cmp al, 'A'
    jb .pct
    cmp al, 'Z'
    jbe .lit
    cmp al, 'a'
    jb .pct
    cmp al, 'z'
    jbe .lit
.pct:
    cmp al, '-'
    je .lit
    cmp al, '.'
    je .lit
    cmp al, '_'
    je .lit
    mov byte [rdi], '%'
    mov edx, eax
    shr edx, 4
    mov dl, [hexd + rdx]
    mov [rdi + 1], dl
    and eax, 15
    mov al, [hexd + rax]
    mov [rdi + 2], al
    add rdi, 3
    jmp .q
.lit:
    mov [rdi], al
    inc rdi
    jmp .q
.qe:
    mov byte [rdi], 0
    jmp .go
.rel:
    mov rdx, rsi
    lea rcx, [addr]
    sub rcx, rsi
    add ecx, [addr_len]
    lea rdi, [tmp_url]
    lea rsi, [cur_url]
    call url_resolve
.go:
    lea rdi, [tmp_url]
    mov esi, 1
    jmp navigate
.ret:
    ret

section .rodata
hexd:       db "0123456789ABCDEF"
section .text

focus_address:
    mov byte [focus_addr], 1
    mov byte [addr_fresh], 1
    mov byte [dirty], 1
    ret

; ============================================================================
;  Disegno della barra
; ============================================================================
; draw_icon: edi = x, esi = y, rdx = 16 parole (bit 15 = colonna 0), r8d = colore
draw_icon:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13d, esi
    mov rbx, rdx
    mov r14d, r8d
    xor r15d, r15d              ; riga
.r:
    movzx eax, word [rbx + r15 * 2]
    test eax, eax
    jz .nr
    xor ecx, ecx
.c:
    bt eax, 15
    jnc .nc
    push rax
    push rcx
    lea edi, [r12 + rcx]
    lea esi, [r13 + r15]
    mov edx, 1
    mov ecx, 1
    mov r8d, r14d
    call fill_rect
    pop rcx
    pop rax
.nc:
    shl eax, 1
    and eax, 0xFFFF
    inc ecx
    test eax, eax
    jnz .c
.nr:
    inc r15d
    cmp r15d, 16
    jb .r
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; tool_button: edi = x, rdx = icona, ecx = 1 attivo / 0 spento
tool_button:
    push rdi
    push rdx
    push rcx
    mov esi, 4
    mov edx, 24
    mov ecx, 24
    mov r8d, 0xEEEEEE
    call fill_rect
    pop rcx
    pop rdx
    pop rdi
    add edi, 4
    mov esi, 8
    mov r8d, 0x303030
    test ecx, ecx
    jnz .on
    mov r8d, 0xA8A8A8
.on:
    jmp draw_icon

; addr_w: -> eax = larghezza della casella dell'indirizzo
addr_w:
    mov eax, [win_w]
    sub eax, ADDR_X + 34
    ret

draw_toolbar:
    push rbx
    mov dword [clip_y0], 0
    mov dword [clip_y1], TOOL_H
    xor edi, edi
    xor esi, esi
    mov edx, [win_w]
    mov ecx, TOOL_H
    mov r8d, 0xD8D8D8
    call fill_rect
    xor edi, edi
    mov esi, TOOL_H - 1
    mov edx, [win_w]
    mov ecx, 1
    mov r8d, 0xA0A0A0
    call fill_rect
    mov dword [g_scale], 1
    mov dword [g_bold], 0
    mov dword [g_prop], 0
    mov dword [g_color], 0x000000
    mov edi, BTN_BACK
    lea rdx, [ic_back]
    xor ecx, ecx
    cmp dword [hist_n], 0
    setne cl
    call tool_button
    mov edi, BTN_FWD
    lea rdx, [ic_fwd]
    xor ecx, ecx
    cmp dword [fwd_n], 0
    setne cl
    call tool_button
    mov edi, BTN_RELOAD
    lea rdx, [ic_reload]
    cmp byte [loading], 0
    je .rl
    lea rdx, [ic_stop]
.rl:
    mov ecx, 1
    call tool_button
    mov edi, BTN_HOME
    lea rdx, [ic_home]
    mov ecx, 1
    call tool_button
    ; stella
    mov edi, [win_w]
    sub edi, 30
    lea rdx, [ic_star]
    cmp byte [starred], 0
    je .st
    lea rdx, [ic_starf]
.st:
    mov ecx, 1
    call tool_button
    cmp byte [starred], 0
    je .st2
    mov edi, [win_w]
    sub edi, 26
    mov esi, 8
    lea rdx, [ic_starf]
    mov r8d, 0xE0A800
    call draw_icon
.st2:
    ; casella dell'indirizzo
    call addr_w
    mov edx, eax
    mov edi, ADDR_X
    mov esi, 4
    mov ecx, 24
    mov r8d, 0x909090
    cmp byte [focus_addr], 0
    je .b
    mov r8d, 0x2060D0
.b:
    call fill_rect
    call addr_w
    lea edx, [rax - 2]
    mov edi, ADDR_X + 1
    mov esi, 5
    mov ecx, 22
    mov r8d, 0xFFFFFF
    call fill_rect
    mov ebx, ADDR_X + 5         ; x del testo
    cmp byte [focus_addr], 0
    jne .nolock
    cmp dword [cur_url], 'http'
    jne .nolock
    cmp byte [cur_url + 4], 's'
    jne .nolock
    mov edi, ADDR_X + 2
    mov esi, 8
    lea rdx, [ic_lock]
    mov r8d, 0x2E7D32
    call draw_icon
    add ebx, 16
.nolock:
    ; testo: se e' piu' lungo dello spazio si vede la fine
    call addr_w
    add eax, ADDR_X - 6
    sub eax, ebx
    shr eax, 3
    mov edx, eax                ; caratteri che ci stanno
    lea rsi, [addr]
    mov ecx, [addr_len]
    mov eax, ecx
    sub eax, edx
    jle .full
    add rsi, rax
    mov ecx, edx
.full:
    cmp byte [focus_addr], 0
    je .nosel
    cmp byte [addr_fresh], 0    ; tutto selezionato: si sostituisce scrivendo
    je .nosel
    push rsi
    push rcx
    mov edi, ebx
    mov esi, 7
    lea edx, [rcx * 8]
    mov ecx, 18
    mov r8d, SEL_COLOR
    call fill_rect
    pop rcx
    pop rsi
.nosel:
    push rcx
    mov edi, ebx
    mov r9d, 8
    mov rdx, rcx
    call draw_text
    pop rcx
    cmp byte [focus_addr], 0
    je .ret
    lea edi, [rbx + rcx * 8]
    mov esi, 7
    mov edx, 1
    mov ecx, 18
    xor r8d, r8d
    call fill_rect
.ret:
    pop rbx
    ret

; draw_overlays: dopo la pagina: indirizzo del link, ricerca, avviso, menu
draw_overlays:
    push rbx
    mov dword [clip_y0], TOOL_H
    mov eax, [win_h]
    mov [clip_y1], eax
    mov dword [g_scale], 1
    mov dword [g_bold], 0
    mov dword [g_prop], 0
    ; indirizzo del link sotto il mouse
    cmp qword [hover_node], 0
    je .nohover
    lea rdi, [hover_url]
    call cstr_len
    mov ebx, eax
    shl ebx, 3
    add ebx, 8
    mov eax, [win_w]
    sub eax, SB_W
    cmp ebx, eax
    jle .hw
    mov ebx, eax
.hw:
    xor edi, edi
    mov esi, [win_h]
    sub esi, 18
    cmp byte [find_on], 0
    je .hy
    sub esi, FIND_H
.hy:
    push rsi
    mov edx, ebx
    mov ecx, 18
    mov r8d, 0xEEEEEE
    call fill_rect
    pop r9
    add r9d, 1
    mov dword [g_color], 0x202020
    lea rsi, [hover_url]
    mov edi, 4
    call text_c
.nohover:
    ; avviso (salvataggi)
    cmp byte [note_buf], 0
    je .nonote
    call now_ms
    cmp rax, [note_until]
    jl .note
    mov byte [note_buf], 0
    jmp .nonote
.note:
    lea rdi, [note_buf]
    call cstr_len
    lea edx, [rax * 8 + 16]
    mov edi, 8
    mov esi, TOOL_H + 8
    mov ecx, 24
    mov r8d, 0x2E7D32
    call fill_rect
    mov dword [g_color], 0xFFFFFF
    lea rsi, [note_buf]
    mov edi, 16
    mov r9d, TOOL_H + 12
    call text_c
.nonote:
    cmp byte [find_on], 0
    je .nofind
    call draw_findbar
.nofind:
    cmp byte [menu_on], 0
    je .nomenu
    call draw_menu
.nomenu:
    pop rbx
    ret

draw_findbar:
    push rbx
    xor edi, edi
    mov esi, [win_h]
    sub esi, FIND_H
    mov edx, [win_w]
    mov ecx, FIND_H
    mov r8d, 0xD8D8D8
    call fill_rect
    xor edi, edi
    mov esi, [win_h]
    sub esi, FIND_H
    mov edx, [win_w]
    mov ecx, 1
    mov r8d, 0xA0A0A0
    call fill_rect
    mov dword [g_color], 0
    lea rsi, [s_find]
    mov edi, 8
    mov r9d, [win_h]
    sub r9d, FIND_H - 5
    call text_c
    mov edi, 64                 ; casella
    mov esi, [win_h]
    sub esi, FIND_H - 3
    mov edx, 220
    mov ecx, 20
    mov r8d, 0x2060D0
    cmp byte [find_focus], 0
    jne .fb
    mov r8d, 0x909090
.fb:
    call fill_rect
    mov edi, 65
    mov esi, [win_h]
    sub esi, FIND_H - 4
    mov edx, 218
    mov ecx, 18
    mov r8d, 0xFFFFFF
    cmp dword [find_cnt], 0
    jne .fc
    cmp dword [find_len], 0
    je .fc
    mov r8d, 0xFFD0D0           ; niente trovato: rosa
.fc:
    call fill_rect
    mov ecx, [find_len]
    lea rsi, [find_buf]
    cmp ecx, 26
    jbe .fl
    sub ecx, 26
    add rsi, rcx
    mov ecx, 26
.fl:
    mov ebx, ecx
    mov rdx, rcx
    mov edi, 68
    mov r9d, [win_h]
    sub r9d, FIND_H - 5
    call draw_text
    cmp byte [find_focus], 0
    je .nc
    lea edi, [rbx * 8 + 68]
    mov esi, [win_h]
    sub esi, FIND_H - 5
    mov edx, 1
    mov ecx, 16
    xor r8d, r8d
    call fill_rect
.nc:
    ; "3 di 12" o "nessun risultato"
    lea rdi, [line_buf]
    cmp dword [find_len], 0
    je .help
    cmp dword [find_cnt], 0
    jne .cnt
    mov rsi, s_nomatch
    call copy_cstr
    jmp .show
.cnt:
    mov eax, [find_idx]
    call utoa_d
    mov rsi, s_di
    call copy_cstr
    mov eax, [find_cnt]
    call utoa_d
    jmp .show
.help:
    mov rsi, s_findhelp
    call copy_cstr
.show:
    mov dword [g_color], 0x303030
    lea rsi, [line_buf]
    mov edi, 296
    mov r9d, [win_h]
    sub r9d, FIND_H - 5
    call text_c
    pop rbx
    ret

; utoa_d: eax = numero, rdi = destinazione -> rdi alla fine (stringa C)
utoa_d:
    push rdi
    call fr_utoa
    pop rdi
.e:
    cmp byte [rdi], 0
    je .r
    inc rdi
    jmp .e
.r:
    ret

; ============================================================================
;  Scorrimento (rotella, tastiera, morbido)
; ============================================================================
; scroll_to: ecx = destinazione (si arriva per gradi)
scroll_to:
    call view_h
    mov edx, [page_h]
    sub edx, eax
    jns .m
    xor edx, edx
.m:
    cmp ecx, edx
    jle .n
    mov ecx, edx
.n:
    test ecx, ecx
    jns .s
    xor ecx, ecx
.s:
    cmp byte [anim], 0
    jne .a
    mov eax, [scroll]
    mov [scroll_last], eax
.a:
    mov [scroll_tgt], ecx
    mov byte [anim], 1
    ret

; wheel: edi = scatti (positivo = in basso)
wheel:
    cmp byte [menu_on], 0
    je .w
    mov byte [menu_on], 0
    mov byte [dirty], 1
.w:
    mov ecx, [scroll]
    cmp byte [anim], 0
    je .b
    mov ecx, [scroll_tgt]
.b:
    imul edi, edi, 60
    add ecx, edi
    call scroll_to
    jmp pointer_moved           ; sotto il mouse c'e' un altro link

; scroll_step: un passo dello scorrimento morbido (a ogni giro)
scroll_step:
    cmp byte [anim], 0
    je .r
    mov eax, [scroll]
    cmp eax, [scroll_last]      ; qualcun altro ha spostato la pagina: si smette
    jne .stop
    mov ecx, [scroll_tgt]
    sub ecx, eax
    jz .stop
    mov edx, ecx
    sar edx, 2                  ; un quarto della distanza, almeno 3 px
    test ecx, ecx
    js .neg
    cmp edx, 3
    jge .ok
    mov edx, 3
    cmp edx, ecx
    jle .ok
    mov edx, ecx
    jmp .ok
.neg:
    cmp edx, -3
    jle .ok
    mov edx, -3
    cmp edx, ecx
    jge .ok
    mov edx, ecx
.ok:
    add eax, edx
    mov [scroll], eax
    call clamp_scroll
    mov eax, [scroll]
    mov [scroll_last], eax
    mov byte [dirty], 1
    ret
.stop:
    mov byte [anim], 0
.r:
    ret

; anim_delay: eax = attesa chiesta dai timer (-1 = nessuna) -> eax (16 ms se si sta scorrendo)
anim_delay:
    cmp byte [anim], 0
    jne .a
    mov ecx, 50                 ; GIF animate
    cmp dword [an_cnt], 0
    jne .m
    cmp byte [note_buf], 0
    je .r
    mov ecx, 500
    jmp .m
.a:
    mov ecx, 16
.m:
    cmp eax, -1
    je .set
    cmp eax, ecx
    jle .r
.set:
    mov eax, ecx
.r:
    ret

; ============================================================================
;  Coordinate: puntatore -> pagina (con lo zoom)
; ============================================================================
; page_xy: edi = x, esi = y nella finestra -> edi, esi nella pagina
page_xy:
    mov eax, edi
    imul eax, eax, 100
    cdq
    idiv dword [zoom]
    mov edi, eax
    mov eax, esi
    sub eax, TOOL_H
    imul eax, eax, 100
    cdq
    idiv dword [zoom]
    add eax, [scroll]
    mov esi, eax
    ret

; ============================================================================
;  Misura del testo degli elementi (selezione, ricerca)
; ============================================================================
; item_adv: rbx = elemento di testo, rsi = testo, rdx = fine -> eax = avanzamento, rsi avanti
item_adv:
    test dword [rbx + I_FLAGS], 0x80
    jnz .fixed
    call adv_char
    jmp .sc
.fixed:
    call utf8_next
    mov eax, 8
.sc:
    mov ecx, [rbx + I_FLAGS]
    shr ecx, 8
    and ecx, 0xFF
    jnz .s
    mov ecx, 1
.s:
    imul eax, ecx
    ret

; item_x_of: rbx = elemento, ecx = scostamento in byte -> eax = x nella pagina
item_x_of:
    push r12
    push r13
    push r14
    mov r12d, [rbx + I_X]
    mov rsi, [rbx + I_TEXT]
    lea r13, [rsi + rcx]
    mov r14, [rbx + I_TEXT]
    add r14, [rbx + I_TLEN]
    cmp r13, r14
    jbe .l
    mov r13, r14
.l:
    cmp rsi, r13
    jae .e
    mov rdx, r14
    call item_adv
    add r12d, eax
    jmp .l
.e:
    mov eax, r12d
    pop r14
    pop r13
    pop r12
    ret

; item_off_at: rbx = elemento, edi = x nella pagina -> eax = scostamento del carattere piu' vicino
item_off_at:
    push r12
    push r13
    push r14
    push r15
    mov r12d, [rbx + I_X]
    mov r15d, edi
    mov rsi, [rbx + I_TEXT]
    mov r14, rsi
    add r14, [rbx + I_TLEN]
.l:
    cmp rsi, r14
    jae .e
    mov r13, rsi
    mov rdx, r14
    call item_adv
    mov ecx, eax
    shr ecx, 1
    add ecx, r12d
    cmp r15d, ecx
    jl .found
    add r12d, eax
    jmp .l
.found:
    mov rsi, r13
.e:
    mov rax, rsi
    sub rax, [rbx + I_TEXT]
    pop r15
    pop r14
    pop r13
    pop r12
    ret

; sel_range: rbx = elemento di testo -> eax = inizio, edx = fine della parte selezionata (eax = -1: niente)
sel_range:
    push r12
    push r13
    push r14
    push r15
    mov r12d, [sel_ax]          ; A = il punto che viene prima (per riga, poi per x)
    mov r13d, [sel_ay]
    mov r14d, [sel_bx]
    mov r15d, [sel_by]
    cmp r13d, r15d
    jl .ord
    jg .swap
    cmp r12d, r14d
    jle .ord
.swap:
    xchg r12d, r14d
    xchg r13d, r15d
.ord:
    mov eax, [rbx + I_Y]
    add eax, [rbx + I_H]
    cmp eax, r13d
    jle .none                   ; tutto sopra A
    cmp [rbx + I_Y], r15d
    jg .none                    ; tutto sotto B
    xor r8d, r8d                ; inizio
    cmp [rbx + I_Y], r13d
    jg .s1                      ; riga dopo quella di A: da capo
    mov edi, r12d
    push r8
    call item_off_at
    pop r8
    mov r8d, eax
.s1:
    mov r9, [rbx + I_TLEN]      ; fine
    mov eax, [rbx + I_Y]
    add eax, [rbx + I_H]
    cmp eax, r15d
    jle .s2                     ; riga prima di quella di B: fino in fondo
    mov edi, r14d
    push r8
    call item_off_at
    pop r8
    mov r9d, eax
.s2:
    cmp r8d, r9d
    jle .ok
    xchg r8d, r9d
.ok:
    cmp r8d, r9d
    je .none
    mov eax, r8d
    mov edx, r9d
    jmp .out
.none:
    mov eax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    ret

; mark_text: rbx = elemento, eax = inizio, edx = fine (byte), r13d = y sullo schermo, r8d = colore
mark_text:
    push r12
    push r14
    push r15
    mov r14d, edx
    mov r15d, r8d
    mov ecx, eax
    call item_x_of
    mov r12d, eax
    mov ecx, r14d
    call item_x_of
    sub eax, r12d
    jle .r
    mov edi, r12d
    mov esi, r13d
    mov edx, eax
    mov ecx, [rbx + I_H]
    mov r8d, r15d
    call fill_rect
.r:
    pop r15
    pop r14
    pop r12
    ret

; text_marks: draw_all, prima del testo: rbx = elemento di testo, r13d = y sullo schermo
text_marks:
    cmp byte [sel_on], 0
    je .f
    call sel_range
    cmp eax, -1
    je .f
    mov r8d, SEL_COLOR
    call mark_text
.f:
    cmp byte [find_on], 0
    je .r
    cmp dword [find_len], 0
    je .r
    cmp [find_item], rbx
    jne .r
    mov eax, [find_off]
    mov edx, eax
    add edx, [find_len]
    mov r8d, FIND_COLOR
    call mark_text
.r:
    ret

; ============================================================================
;  Selezione e copia
; ============================================================================
; sel_text: -> text_buf = testo selezionato, eax = byte
sel_text:
    push rbx
    push r12
    push r13
    push r14
    lea r12, [text_buf]
    xor r13, r13                ; elemento precedente
    mov rbx, [items]
.l:
    test rbx, rbx
    jz .e
    cmp dword [rbx + I_TYPE], IT_TEXT
    jne .n
    call sel_range
    cmp eax, -1
    je .n
    test r13, r13
    jz .cp
    mov ecx, [r13 + I_Y]
    add ecx, [r13 + I_H]
    cmp [rbx + I_Y], ecx        ; riga nuova
    jl .same
    mov byte [r12], 10
    inc r12
    jmp .cp
.same:
    push rax
    push rdx
    mov ecx, [r13 + I_TLEN]
    push rbx
    mov rbx, r13
    call item_x_of
    pop rbx
    pop rdx
    mov ecx, eax                ; fine del precedente
    pop rax
    mov r8d, [rbx + I_X]
    sub r8d, ecx
    cmp r8d, 2
    jl .cp
    cmp byte [r12 - 1], ' '
    je .cp
    mov byte [r12], ' '
    inc r12
.cp:
    mov rsi, [rbx + I_TEXT]
    add rsi, rax
    mov ecx, edx
    sub ecx, eax
    lea r14, [text_buf + TEXT_CAP]
    sub r14, r12
    cmp rcx, r14
    jbe .c2
    mov rcx, r14
.c2:
    mov rdi, r12
    rep movsb
    mov r12, rdi
    mov r13, rbx
.n:
    mov rbx, [rbx + I_NEXT]
    jmp .l
.e:
    lea rax, [text_buf]
    sub r12, rax
    mov eax, r12d
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; copy_out: rsi = testo, edx = byte -> agli appunti (attraverso il padre)
copy_out:
    cmp byte [tab_mode], 0
    je .r
    cmp edx, TEXT_MAX
    jbe .ok
    mov edx, TEXT_MAX
.ok:
    push rdx
    mov rdi, [fr_shm]
    add rdi, H_TEXT
    mov ecx, edx
    rep movsb
    pop rdx
    mov esi, FM_COPY
    jmp tab_msg
.r:
    ret

copy_selection:
    cmp byte [sel_on], 0
    je .r
    call sel_text
    mov edx, eax
    lea rsi, [text_buf]
    jmp copy_out
.r:
    ret

select_all:
    mov dword [sel_ax], 0
    mov dword [sel_ay], 0
    mov dword [sel_bx], 100000
    mov eax, [page_h]
    add eax, 100000
    mov [sel_by], eax
    mov byte [sel_on], 1
    mov byte [dirty], 1
    ret

; paste_text: edi = byte in H_PASTE -> nella barra, nella ricerca o nel campo col fuoco
paste_text:
    push rbx
    push r12
    push r13
    mov r12d, edi
    cmp r12d, TEXT_MAX
    jbe .l
    mov r12d, TEXT_MAX
.l:
    mov rbx, [fr_shm]
    add rbx, H_PASTE
    lea r13, [rbx + r12]
    cmp byte [focus_addr], 0
    jne .addr
    cmp byte [find_focus], 0
    jne .find
.page:                          ; un carattere alla volta, come se si scrivesse
    cmp rbx, r13
    jae .done
    mov rsi, rbx
    mov rdx, r13
    call utf8_next
    mov rbx, rsi
    cmp eax, 10
    je .page
    cmp eax, 13
    je .page
    xor edi, edi
    mov esi, eax
    mov edx, [mods]
    and edx, ~4                 ; niente Ctrl: e' un carattere
    xor ecx, ecx
    call dom_key
    jmp .page
.addr:
    cmp byte [addr_fresh], 0
    je .a1
    mov dword [addr_len], 0
    mov byte [addr_fresh], 0
.a1:
    cmp rbx, r13
    jae .done
    mov al, [rbx]
    inc rbx
    cmp al, 32
    jb .a1
    mov ecx, [addr_len]
    cmp ecx, URL_MAX - 8
    jae .done
    mov [addr + rcx], al
    inc dword [addr_len]
    jmp .a1
.find:
    cmp rbx, r13
    jae .fdone
    mov al, [rbx]
    inc rbx
    cmp al, 32
    jb .find
    mov ecx, [find_len]
    cmp ecx, 200
    jae .fdone
    mov [find_buf + rcx], al
    inc dword [find_len]
    jmp .find
.fdone:
    call find_run
.done:
    call after_js
    mov byte [dirty], 1
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  Cerca nella pagina
; ============================================================================
; find_at: rbx = elemento, ecx = da dove -> eax = scostamento della prossima corrispondenza (-1)
find_at:
    mov r8d, [find_len]
    test r8d, r8d
    jz .no
    mov rsi, [rbx + I_TEXT]
    mov r9, [rbx + I_TLEN]
    sub r9, r8                  ; ultimo inizio possibile
    js .no
.l:
    cmp rcx, r9
    jg .no
    xor edx, edx
.c:
    lea rax, [rcx + rdx]
    movzx eax, byte [rsi + rax]
    movzx r10d, byte [find_buf + rdx]
    cmp al, 'A'
    jb .c1
    cmp al, 'Z'
    ja .c1
    or al, 0x20
.c1:
    cmp r10b, 'A'
    jb .c2
    cmp r10b, 'Z'
    ja .c2
    or r10b, 0x20
.c2:
    cmp al, r10b
    jne .next
    inc edx
    cmp edx, r8d
    jb .c
    mov eax, ecx
    ret
.next:
    inc rcx
    jmp .l
.no:
    mov eax, -1
    ret

; find_count: -> find_cnt (tutte), find_idx (posizione di quella attuale)
find_count:
    push rbx
    push r12
    xor r12d, r12d
    mov dword [find_idx], 0
    mov rbx, [items]
.l:
    test rbx, rbx
    jz .e
    cmp dword [rbx + I_TYPE], IT_TEXT
    jne .n
    xor ecx, ecx
.f:
    push rcx
    call find_at
    pop rcx
    cmp eax, -1
    je .n
    inc r12d
    cmp [find_item], rbx
    jne .f1
    cmp eax, [find_off]
    jne .f1
    mov [find_idx], r12d
.f1:
    lea ecx, [rax + 1]
    jmp .f
.n:
    mov rbx, [rbx + I_NEXT]
    jmp .l
.e:
    mov [find_cnt], r12d
    pop r12
    pop rbx
    ret

; find_run: cerca dalla cima della parte visibile
find_run:
    push rbx
    mov qword [find_item], 0
    mov rbx, [items]
.l:
    test rbx, rbx
    jz .wrap
    cmp dword [rbx + I_TYPE], IT_TEXT
    jne .n
    mov eax, [rbx + I_Y]
    cmp eax, [scroll]
    jl .n
    xor ecx, ecx
    call find_at
    cmp eax, -1
    jne .got
.n:
    mov rbx, [rbx + I_NEXT]
    jmp .l
.wrap:
    pop rbx
    xor edi, edi
    jmp find_next_from          ; dall'inizio della pagina
.got:
    mov [find_item], rbx
    mov [find_off], eax
    pop rbx
    jmp find_show

; find_next: edi = 1 avanti, -1 indietro
find_next:
    cmp qword [find_item], 0
    jne .have
    xor edi, edi
    jmp find_next_from
.have:
    cmp edi, 0
    jl find_prev
    push rbx
    mov rbx, [find_item]
    mov ecx, [find_off]
    inc ecx
.l:
    call find_at
    cmp eax, -1
    jne .got
.n:
    mov rbx, [rbx + I_NEXT]
    test rbx, rbx
    jz .wrap
    cmp dword [rbx + I_TYPE], IT_TEXT
    jne .n
    xor ecx, ecx
    jmp .l
.wrap:
    pop rbx
    xor edi, edi
    jmp find_next_from
.got:
    mov [find_item], rbx
    mov [find_off], eax
    pop rbx
    jmp find_show

; find_next_from: la prima corrispondenza della pagina
find_next_from:
    push rbx
    mov qword [find_item], 0
    mov rbx, [items]
.l:
    test rbx, rbx
    jz .none
    cmp dword [rbx + I_TYPE], IT_TEXT
    jne .n
    xor ecx, ecx
    call find_at
    cmp eax, -1
    jne .got
.n:
    mov rbx, [rbx + I_NEXT]
    jmp .l
.got:
    mov [find_item], rbx
    mov [find_off], eax
.none:
    pop rbx
    jmp find_show

; find_prev: la corrispondenza prima di quella attuale (l'ultima se non ce n'e')
find_prev:
    push rbx
    push r12
    push r13
    push r14
    mov r12, [find_item]
    mov r13d, [find_off]
    xor r14, r14                ; ultima vista prima dell'attuale
    xor r8d, r8d
    mov rbx, [items]
.l:
    test rbx, rbx
    jz .e
    cmp dword [rbx + I_TYPE], IT_TEXT
    jne .n
    xor ecx, ecx
.f:
    push rcx
    call find_at
    pop rcx
    cmp eax, -1
    je .n
    cmp rbx, r12
    jne .keep
    cmp eax, r13d
    jne .keep
    test r14, r14               ; e' l'attuale: se prima non c'era nulla si continua fino all'ultima
    jnz .e
    jmp .skip
.keep:
    mov r14, rbx
    mov [find_off], eax
.skip:
    lea ecx, [rax + 1]
    jmp .f
.n:
    mov rbx, [rbx + I_NEXT]
    jmp .l
.e:
    test r14, r14
    jz .r
    mov [find_item], r14
.r:
    pop r14
    pop r13
    pop r12
    pop rbx
    jmp find_show

; find_show: conta e porta la corrispondenza attuale nella parte visibile
find_show:
    call find_count
    mov rax, [find_item]
    test rax, rax
    jz .r
    mov ecx, [rax + I_Y]
    mov edx, [scroll]
    cmp ecx, edx
    jl .move
    call view_h
    mov rcx, [find_item]
    mov ecx, [rcx + I_Y]
    mov edx, [scroll]
    add edx, eax
    sub edx, FIND_H + 40
    cmp ecx, edx
    jl .r
.move:
    call view_h
    shr eax, 2
    mov rcx, [find_item]
    mov ecx, [rcx + I_Y]
    sub ecx, eax
    call scroll_to
.r:
    mov byte [dirty], 1
    ret

; find_key: tasti mentre si scrive nella ricerca (edi = codice) -> eax = 1 se usato
find_key:
    cmp edi, 1                  ; Esc: chiude
    jne .k1
    mov byte [find_on], 0
    mov byte [find_focus], 0
    mov byte [dirty], 1
    mov eax, 1
    ret
.k1:
    cmp edi, 28
    je .enter
    cmp edi, 96
    je .enter
    cmp edi, 14
    je .bs
    call key_cp
    test eax, eax
    jz .no
    mov ecx, [find_len]
    cmp ecx, 200
    jae .yes
    cmp eax, 0x80               ; UTF-8
    jb .a1
    cmp eax, 0x800
    jb .a2
    mov edx, eax
    shr edx, 12
    or dl, 0xE0
    mov [find_buf + rcx], dl
    mov edx, eax
    shr edx, 6
    and dl, 63
    or dl, 0x80
    mov [find_buf + rcx + 1], dl
    and al, 63
    or al, 0x80
    mov [find_buf + rcx + 2], al
    add dword [find_len], 3
    jmp .run
.a2:
    mov edx, eax
    shr edx, 6
    or dl, 0xC0
    mov [find_buf + rcx], dl
    and al, 63
    or al, 0x80
    mov [find_buf + rcx + 1], al
    add dword [find_len], 2
    jmp .run
.a1:
    mov [find_buf + rcx], al
    inc dword [find_len]
.run:
    call find_run
.yes:
    mov byte [dirty], 1
    mov eax, 1
    ret
.bs:
    mov ecx, [find_len]
.bs1:
    test ecx, ecx
    jz .bs2
    dec ecx
    mov al, [find_buf + rcx]
    and al, 0xC0
    cmp al, 0x80
    je .bs1
.bs2:
    mov [find_len], ecx
    jmp .run
.enter:
    mov edi, 1
    test byte [mods], 1
    jz .e1
    mov edi, -1
.e1:
    call find_next
    jmp .yes
.no:
    xor eax, eax
    ret

open_find:
    mov byte [find_on], 1
    mov byte [find_focus], 1
    mov byte [focus_addr], 0
    mov byte [dirty], 1
    cmp dword [find_len], 0
    je .r
    jmp find_run
.r:
    ret

; ============================================================================
;  Mouse
; ============================================================================
pointer_moved:
    cmp byte [host_mode], 0
    jne host_motion
    cmp byte [drag], 0
    jne .drag
    cmp byte [menu_on], 0
    jne .menu
    cmp byte [selecting], 0
    jne .sel
    call frame_ptr              ; sopra un iframe: lo gestisce il figlio
    test eax, eax
    jnz .ret
    jmp .hover
.drag:
    mov edi, [ptr_y]
    jmp set_scroll_from_y
.menu:
    call menu_hit
    cmp eax, [menu_hover]
    je .ret
    mov [menu_hover], eax
    mov byte [dirty], 1
    ret
.sel:
    mov edi, [ptr_x]
    mov esi, [ptr_y]
    call page_xy
    mov [sel_bx], edi
    mov [sel_by], esi
    mov byte [sel_on], 1
    mov byte [dirty], 1
    call view_h                 ; trascinando oltre il bordo la pagina scorre
    mov ecx, [ptr_y]
    sub ecx, TOOL_H
    js .up
    cmp ecx, eax
    jl .ret
    mov ecx, [scroll]
    add ecx, 24
    jmp .sc
.up:
    mov ecx, [scroll]
    sub ecx, 24
.sc:
    mov [scroll], ecx
    call clamp_scroll
    ret
.hover:
    mov eax, [ptr_y]
    cmp eax, TOOL_H
    jl .none
    mov edi, [ptr_x]
    mov esi, eax
    call page_xy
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

; pointer_up: pulsante rilasciato
pointer_up:
    mov byte [drag], 0
    cmp byte [selecting], 0
    je .f
    mov byte [selecting], 0
    mov eax, [sel_ax]           ; un clic senza trascinare non seleziona niente
    sub eax, [sel_bx]
    mov ecx, [sel_ay]
    sub ecx, [sel_by]
    or eax, ecx
    jnz .f
    mov byte [sel_on], 0
    mov byte [dirty], 1
.f:
    jmp frame_release

; img_at: edi, esi = punto nella pagina -> rax = elemento <img> sotto (0 se nessuno)
img_at:
    xor eax, eax
    mov rcx, [items]
.l:
    test rcx, rcx
    jz .r
    cmp dword [rcx + I_TYPE], IT_IMAGE
    jne .n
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
    cmp dword [rdx + N_TAG], T_IMG
    jne .n
    mov rax, rdx
.n:
    mov rcx, [rcx + I_NEXT]
    jmp .l
.r:
    ret

; link_url: rdi = elemento con href/src (rsi = nome dell'attributo) -> rdx = destinazione URL_MAX
link_url:
    push rdx
    call get_attr
    mov rcx, rdx
    mov rdx, rax
    pop rdi
    lea rsi, [cur_url]
    jmp url_resolve

; new_tab_url: rsi = indirizzo, edx = 1 in primo piano -> scheda nuova (dal padre)
new_tab_url:
    cmp byte [tab_mode], 0
    je .same
    push rdx
    mov rdi, [fr_shm]
    add rdi, H_REQ
    call copy_cstr
    pop rdx
    mov esi, FM_NEWTAB
    jmp tab_msg
.same:                          ; senza schede: nella stessa finestra
    lea rdi, [tmp_url]
    cmp rdi, rsi
    je .go
    call copy_cstr
.go:
    lea rdi, [tmp_url]
    mov esi, 1
    jmp navigate

pointer_down:
    cmp byte [menu_on], 0
    jne menu_click
    mov eax, [ptr_y]
    cmp eax, TOOL_H
    jge .page
    cmp dword [btn], 0
    jne .ret
    mov ecx, [ptr_x]
    cmp ecx, ADDR_X
    jge .addr
    cmp ecx, BTN_HOME
    jge go_home
    cmp ecx, BTN_RELOAD
    jge reload
    cmp ecx, BTN_FWD
    jge go_forward
    cmp ecx, BTN_BACK
    jge go_back
    ret
.addr:
    mov eax, [win_w]
    sub eax, 30
    cmp ecx, eax
    jge toggle_star
    cmp byte [focus_addr], 0
    jne .ret
    mov byte [focus_addr], 1
    mov byte [addr_fresh], 1
    mov byte [find_focus], 0
    mov byte [dirty], 1
.ret:
    ret
.page:
    cmp byte [find_on], 0       ; la barra della ricerca
    je .nofind
    mov eax, [win_h]
    sub eax, FIND_H
    cmp [ptr_y], eax
    jl .nofind
    mov byte [find_focus], 1
    mov byte [focus_addr], 0
    mov byte [dirty], 1
    ret
.nofind:
    mov byte [find_focus], 0
    cmp byte [focus_addr], 0
    je .nofocus
    mov byte [focus_addr], 0
    call addr_from_cur
    mov byte [dirty], 1
.nofocus:
    cmp dword [btn], 2
    je context_menu
    cmp dword [btn], 1
    je .middle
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
    cmp byte [sel_on], 0
    je .c0
    mov byte [sel_on], 0
    mov byte [dirty], 1
.c0:
    mov edi, [ptr_x]
    mov esi, [ptr_y]
    call page_xy
    push rsi
    push rdi
    call link_at                ; Ctrl+clic su un link: scheda nuova
    pop rdi
    pop rsi
    test rax, rax
    jz .js
    test byte [mods], 4
    jnz .newtab
    push rax
    push rdi
    push rsi
    mov rdi, rax                ; target=_blank: scheda nuova in primo piano
    mov rsi, a_target
    call get_attr
    test rax, rax
    jz .nb
    cmp rdx, 6
    jne .nb
    mov rdi, rax
    mov rsi, s_blank
    call str_eq_c
    test eax, eax
    jz .nb
    pop rsi
    pop rdi
    pop rax
    mov rdi, rax
    lea rsi, [a_href]
    lea rdx, [tmp_url]
    call link_url
    lea rsi, [tmp_url]
    mov edx, 1
    jmp new_tab_url
.nb:
    pop rsi
    pop rdi
    pop rax
.js:
    push rdi
    push rsi
    call node_at
    pop rdx
    pop rsi
    test rax, rax
    jz .nojs
    push rsi
    push rdx
    mov rdi, rax
    call dom_click
    pop rsi
    pop rdi
    test eax, eax
    jnz .ret
    jmp .link
.nojs:
    mov edi, esi
    mov esi, edx
.link:
    push rdi
    push rsi
    call link_at
    pop rsi
    pop rdi
    test rax, rax
    jz .select
    mov rdi, rax
    lea rsi, [a_href]
    lea rdx, [tmp_url]
    call link_url
    lea rdi, [tmp_url]
    mov esi, 1
    jmp navigate
.select:                        ; nessun link: comincia una selezione
    mov [sel_ax], edi
    mov [sel_ay], esi
    mov [sel_bx], edi
    mov [sel_by], esi
    mov byte [selecting], 1
    ret
.middle:
    mov edi, [ptr_x]
    mov esi, [ptr_y]
    call page_xy
    call link_at
    test rax, rax
    jz .ret
.newtab:
    mov rdi, rax
    lea rsi, [a_href]
    lea rdx, [tmp_url]
    call link_url
    lea rsi, [tmp_url]
    xor edx, edx                ; in secondo piano
    jmp new_tab_url

; ============================================================================
;  Menu del tasto destro
; ============================================================================
; menu_add: edi = azione
menu_add:
    mov eax, [menu_n]
    cmp eax, 15
    jae .r
    mov [menu_act + rax * 4], edi
    inc dword [menu_n]
.r:
    ret

context_menu:
    push rbx
    mov dword [menu_n], 0
    mov byte [menu_link], 0
    mov byte [menu_img], 0
    mov edi, [ptr_x]
    mov esi, [ptr_y]
    call page_xy
    push rdi
    push rsi
    call link_at
    test rax, rax
    jz .nolink
    mov rdi, rax
    lea rsi, [a_href]
    lea rdx, [menu_link]
    call link_url
    mov edi, MA_NEWTAB
    call menu_add
    mov edi, MA_COPYLINK
    call menu_add
.nolink:
    pop rsi
    pop rdi
    call img_at
    test rax, rax
    jz .noimg
    mov rdi, rax
    lea rsi, [a_src2]
    lea rdx, [menu_img]
    call link_url
    mov edi, MA_IMGTAB
    call menu_add
    mov edi, MA_SAVEIMG
    call menu_add
    mov edi, MA_COPYIMG
    call menu_add
.noimg:
    cmp byte [sel_on], 0
    je .nosel
    mov edi, MA_COPY
    call menu_add
.nosel:
    mov edi, MA_BACK
    call menu_add
    mov edi, MA_FWD
    call menu_add
    mov edi, MA_RELOAD
    call menu_add
    mov edi, MA_STAR
    call menu_add
    mov edi, MA_SAVEPAGE
    call menu_add
    mov edi, MA_SELALL
    call menu_add
    mov eax, [ptr_x]            ; dentro la finestra
    mov ecx, [win_w]
    sub ecx, MENU_W + 2
    cmp eax, ecx
    jle .x
    mov eax, ecx
.x:
    mov [menu_x], eax
    mov eax, [menu_n]
    imul eax, eax, MENU_IH
    add eax, 4
    mov ecx, [win_h]
    sub ecx, eax
    mov eax, [ptr_y]
    cmp eax, ecx
    jle .y
    mov eax, ecx
.y:
    mov [menu_y], eax
    mov dword [menu_hover], -1
    mov byte [menu_on], 1
    mov byte [dirty], 1
    pop rbx
    ret

; menu_hit: -> eax = voce sotto il puntatore (-1 nessuna)
menu_hit:
    mov eax, [ptr_x]
    sub eax, [menu_x]
    js .no
    cmp eax, MENU_W
    jge .no
    mov eax, [ptr_y]
    sub eax, [menu_y]
    sub eax, 2
    js .no
    xor edx, edx
    mov ecx, MENU_IH
    div ecx
    cmp eax, [menu_n]
    jae .no
    ret
.no:
    mov eax, -1
    ret

; menu_label: edi = azione -> rsi = testo
menu_label:
    lea rax, [menu_texts]
    mov rsi, [rax + rdi * 8 - 8]
    cmp edi, MA_STAR
    jne .r
    cmp byte [starred], 0
    je .r
    mov rsi, m_unstar
.r:
    ret

section .data
menu_texts: dq m_newtab, m_copylink, m_imgtab, m_saveimg, m_copyimg, m_copy, m_back, m_fwd
            dq m_reload, m_star, m_savepage, m_selall
section .text

draw_menu:
    push rbx
    push r12
    mov dword [clip_y0], 0
    mov eax, [win_h]
    mov [clip_y1], eax
    mov edi, [menu_x]
    add edi, 3
    mov esi, [menu_y]
    add esi, 3
    mov edx, MENU_W
    mov ecx, [menu_n]
    imul ecx, ecx, MENU_IH
    add ecx, 4
    mov r8d, 0xA0000000         ; ombra
    call fill_rect
    mov edi, [menu_x]
    mov esi, [menu_y]
    mov edx, MENU_W
    mov ecx, [menu_n]
    imul ecx, ecx, MENU_IH
    add ecx, 4
    mov r8d, 0x808080
    call fill_rect
    mov edi, [menu_x]
    inc edi
    mov esi, [menu_y]
    inc esi
    mov edx, MENU_W - 2
    mov ecx, [menu_n]
    imul ecx, ecx, MENU_IH
    add ecx, 2
    mov r8d, 0xFAFAFA
    call fill_rect
    xor ebx, ebx
.l:
    cmp ebx, [menu_n]
    jae .e
    imul r12d, ebx, MENU_IH
    add r12d, [menu_y]
    add r12d, 2
    cmp ebx, [menu_hover]
    jne .t
    mov edi, [menu_x]
    inc edi
    mov esi, r12d
    mov edx, MENU_W - 2
    mov ecx, MENU_IH
    mov r8d, 0x2060D0
    call fill_rect
.t:
    mov dword [g_color], 0x202020
    cmp ebx, [menu_hover]
    jne .t2
    mov dword [g_color], 0xFFFFFF
.t2:
    mov edi, [menu_act + rbx * 4]
    call menu_label
    mov edi, [menu_x]
    add edi, 10
    lea r9d, [r12 + 2]
    call text_c
    inc ebx
    jmp .l
.e:
    pop r12
    pop rbx
    ret

menu_click:
    mov byte [menu_on], 0
    mov byte [dirty], 1
    cmp dword [btn], 0
    jne .r
    call menu_hit
    cmp eax, -1
    je .r
    mov eax, [menu_act + rax * 4]
    cmp eax, MA_NEWTAB
    je .newtab
    cmp eax, MA_COPYLINK
    je .copylink
    cmp eax, MA_IMGTAB
    je .imgtab
    cmp eax, MA_SAVEIMG
    je .saveimg
    cmp eax, MA_COPYIMG
    je .copyimg
    cmp eax, MA_COPY
    je copy_selection
    cmp eax, MA_BACK
    je go_back
    cmp eax, MA_FWD
    je go_forward
    cmp eax, MA_RELOAD
    je reload
    cmp eax, MA_STAR
    je toggle_star
    cmp eax, MA_SAVEPAGE
    je .savepage
    cmp eax, MA_SELALL
    je select_all
.r:
    ret
.newtab:
    lea rsi, [menu_link]
    xor edx, edx
    jmp new_tab_url
.imgtab:
    lea rsi, [menu_img]
    xor edx, edx
    jmp new_tab_url
.copylink:
    lea rsi, [menu_link]
    jmp .copys
.copyimg:
    lea rsi, [menu_img]
.copys:
    push rsi
    mov rdi, rsi
    call cstr_len
    mov edx, eax
    pop rsi
    jmp copy_out
.saveimg:
    lea rdi, [menu_img]
    jmp save_url
.savepage:
    lea rdi, [cur_url]
    jmp save_url

; ============================================================================
;  Tastiera
; ============================================================================
; key_up: edi = codice. Inoltra il rilascio alla pagina
key_up:
    cmp byte [host_mode], 0
    je .k
    xor esi, esi
    jmp host_key
.k:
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
    cmp byte [find_focus], 0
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
    cmp byte [host_mode], 0
    je .k
    mov esi, 1
    jmp host_key
.k:
    cmp byte [menu_on], 0
    je .nomenu
    mov byte [menu_on], 0
    mov byte [dirty], 1
    cmp edi, 1
    je .ret
.nomenu:
    push rdi
    mov esi, 1
    call frame_key              ; l'iframe col fuoco riceve i tasti
    pop rdi
    test eax, eax
    jz .own
    ret
.own:
    mov eax, [mods]
    test al, 4                  ; Ctrl+...
    jz .noctrl
    cmp edi, 38                 ; L
    je focus_address
    cmp edi, 33                 ; F
    je open_find
    cmp edi, 32                 ; D
    je toggle_star
    cmp edi, 35                 ; H
    je .history
    cmp edi, 19                 ; R
    je reload
    cmp edi, 13                 ; + (=)
    je zoom_in
    cmp edi, 78                 ; + del tastierino
    je zoom_in
    cmp edi, 27                 ; + della tastiera italiana
    je zoom_in
    cmp edi, 12                 ; -
    je zoom_out
    cmp edi, 53                 ; - della tastiera italiana
    je zoom_out
    cmp edi, 74
    je zoom_out
    cmp edi, 11                 ; 0
    je zoom_reset
    cmp edi, 46                 ; C
    jne .c1
    cmp byte [focus_addr], 0
    je copy_selection
    lea rsi, [addr]
    mov edx, [addr_len]
    jmp copy_out
.c1:
    cmp edi, 30                 ; A
    jne .noctrl
    cmp byte [focus_addr], 0
    jne .selall_addr
    cmp qword [focus_node], 0
    je select_all
    jmp .noctrl
.selall_addr:
    mov byte [addr_fresh], 1
    mov byte [dirty], 1
    ret
.noctrl:
    cmp edi, 64                 ; F6
    je focus_address
    cmp edi, 63                 ; F5
    je reload
    cmp edi, 61                 ; F3: prossima corrispondenza
    jne .k0
    cmp byte [find_on], 0
    je open_find
    mov edi, 1
    jmp find_next
.k0:
    test al, 8                  ; Alt+frecce: indietro, avanti; Alt+Home: pagina iniziale
    jz .k2
    cmp edi, 105
    je go_back
    cmp edi, 106
    je go_forward
    cmp edi, 102
    je go_home
.k2:
    cmp byte [focus_addr], 0
    jne .addr
    cmp byte [find_focus], 0
    je .page
    call find_key
    test eax, eax
    jnz .ret
.page:
    cmp edi, 1                  ; Esc: via selezione e ricerca
    jne .p1
    cmp byte [find_on], 0
    je .p0
    mov byte [find_on], 0
    mov byte [dirty], 1
.p0:
    cmp byte [sel_on], 0
    je .p1
    mov byte [sel_on], 0
    mov byte [dirty], 1
.p1:
    push rdi                    ; la pagina vede il tasto prima del default (campi di testo, keydown)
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
    cmp byte [anim], 0
    je .k4
    mov ecx, [scroll_tgt]
.k4:
    call view_h
    lea edx, [rax - 40]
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
    jmp scroll_to
.down:
    add ecx, 48
    jmp scroll_to
.pgup:
    sub ecx, edx
    jmp scroll_to
.pgdn:
    add ecx, edx
    jmp scroll_to
.space:
    test byte [mods], 1
    jz .pgdn
    jmp .pgup
.home:
    xor ecx, ecx
    jmp scroll_to
.end:
    mov ecx, [page_h]
    jmp scroll_to
.history:
    lea rdi, [tmp_url]
    mov rsi, s_hist_pg
    call copy_cstr
    lea rsi, [tmp_url]
    mov edx, 1
    jmp new_tab_url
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
    call key_cp
    test eax, eax
    jz .ret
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

; ============================================================================
;  Zoom
; ============================================================================
zoom_in:
    mov eax, [zoom]
    lea rcx, [zoom_steps]
.l:
    mov edx, [rcx]
    test edx, edx
    jz .r
    add rcx, 4
    cmp edx, eax
    jle .l
    mov eax, edx
    jmp zoom_set
.r:
    ret

zoom_out:
    mov eax, [zoom]
    lea rcx, [zoom_steps]
    xor r8d, r8d
.l:
    mov edx, [rcx]
    test edx, edx
    jz .d
    cmp edx, eax
    jge .d
    mov r8d, edx
    add rcx, 4
    jmp .l
.d:
    test r8d, r8d
    jz .r
    mov eax, r8d
    jmp zoom_set
.r:
    ret

zoom_reset:
    mov eax, 100
; zoom_set: eax = percentuale -> reimpagina alla larghezza nuova
zoom_set:
    cmp eax, [zoom]
    je .r
    mov ecx, [scroll]           ; la stessa parte della pagina resta in vista (all'incirca)
    imul ecx, [zoom]
    mov [zoom], eax
    mov eax, ecx
    cdq
    idiv dword [zoom]
    mov [scroll], eax
    mov byte [anim], 0
    call relayout
    lea rdi, [note_buf]
    mov rsi, s_zoom
    call copy_cstr
    mov eax, [zoom]
    call utoa_d
    mov rsi, s_pct
    call copy_cstr
    call now_ms
    add rax, 1500
    mov [note_until], rax
    mov byte [dirty], 1
    call tab_flags
.r:
    ret

; zoom_view: -> eax = larghezza dell'impaginazione (area della pagina / zoom)
zoom_lw:
    mov eax, [win_w]
    sub eax, SB_W
    imul eax, eax, 100
    cdq
    idiv dword [zoom]
    ret

; ============================================================================
;  Profilo: cronologia e segnalibri su disco
; ============================================================================
; prof_init: sceglie le cartelle del profilo e degli scaricamenti (e le crea)
prof_init:
    push rbx
    lea rdi, [s_mnt]            ; disco dati montato? (ext2: c'e' lost+found)
    xor esi, esi
    SYS 21                      ; access
    test eax, eax
    jnz .home
    lea rdi, [prof_dir]
    mov rsi, s_mntdir
    call copy_cstr
    lea rdi, [dl_dir]
    mov rsi, s_mntdl
    call copy_cstr
    jmp .mk
.home:
    mov rbx, [env_ptr]          ; $HOME (se manca: /root)
    mov rsi, s_root
    test rbx, rbx
    jz .hset
.he:
    mov rdi, [rbx]
    test rdi, rdi
    jz .hdef
    lea rsi, [s_homeenv]
    mov ecx, 5
    repe cmpsb
    je .hgot
    add rbx, 8
    jmp .he
.hgot:
    mov rsi, rdi
    jmp .hset
.hdef:
    mov rsi, s_root
.hset:
    push rsi
    lea rdi, [dl_dir]
    call copy_cstr
    mov rsi, s_dl
    call copy_cstr
    pop rsi
    lea rdi, [prof_dir]
    call copy_cstr
    mov rsi, s_cfg1
    call copy_cstr
    lea rdi, [prof_dir]         ; $HOME/.config
    mov esi, 0o755
    SYS 83
    lea rdi, [prof_dir]
    call cstr_len
    lea rdi, [prof_dir + rax]
    mov rsi, s_cfg2
    call copy_cstr
.mk:
    lea rdi, [prof_dir]
    mov esi, 0o755
    SYS 83
    pop rbx
    ret

; prof_path: rsi = nome del file ("/cronologia") -> rdi = path_buf completo
prof_path:
    push rsi
    lea rdi, [path_buf]
    lea rsi, [prof_dir]
    call copy_cstr
    pop rsi
    call copy_cstr
    lea rdi, [path_buf]
    ret

; prof_append: rsi = nome del file, rdi = indirizzo -> aggiunge "indirizzo<TAB>titolo\n"
prof_append:
    push rbx
    push r12
    mov r12, rdi
    call prof_path
    mov esi, 0x441              ; O_WRONLY | O_CREAT | O_APPEND
    mov edx, 0o644
    SYS 2
    test eax, eax
    js .r
    mov ebx, eax
    lea rdi, [line_buf]         ; la riga intera, poi una sola write
    mov rsi, r12
    mov ecx, URL_MAX
.u:
    mov al, [rsi]
    test al, al
    jz .ue
    cmp al, 32
    jb .ue
    mov [rdi], al
    inc rsi
    inc rdi
    dec ecx
    jnz .u
.ue:
    mov byte [rdi], 9
    inc rdi
    lea rsi, [title_buf]
    mov ecx, 255
.t:
    mov al, [rsi]
    test al, al
    jz .te
    cmp byte [rsi + 9], 0       ; senza " - Girino"
    jne .tc
    cmp dword [rsi], ' - G'
    je .te
.tc:
    cmp al, 32
    jae .tok
    mov al, ' '
.tok:
    mov [rdi], al
    inc rsi
    inc rdi
    dec ecx
    jnz .t
.te:
    mov byte [rdi], 10
    inc rdi
    lea rsi, [line_buf]
    mov rdx, rdi
    sub rdx, rsi
    mov edi, ebx
    SYS 1
    mov edi, ebx
    SYS 3
.r:
    pop r12
    pop rbx
    ret

; prof_read: rsi = nome del file -> rax = contenuto (nell'arena della pagina), rdx = byte (0 se manca)
prof_read:
    call prof_path
    call read_file
    test rax, rax
    jnz .r
    xor edx, edx
.r:
    ret

; line_url_eq: rsi = riga, rdi = indirizzo (C) -> eax = 1 se la riga comincia con indirizzo + TAB
line_url_eq:
.l:
    mov al, [rdi]
    test al, al
    jz .end
    cmp al, [rsi]
    jne .no
    inc rdi
    inc rsi
    jmp .l
.end:
    cmp byte [rsi], 9
    jne .no
    mov eax, 1
    ret
.no:
    xor eax, eax
    ret

; bm_find: -> rax = inizio della riga del segnalibro di cur_url nel file letto (0 se non c'e'),
; r12 = contenuto, r13 = byte
bm_find:
    mov rsi, s_f_bm
    call prof_read
    mov r12, rax
    mov r13, rdx
    xor r8d, r8d
.l:
    cmp r8, r13
    jae .no
    lea rsi, [r12 + r8]
    lea rdi, [cur_url]
    push r8
    call line_url_eq
    pop r8
    test eax, eax
    jnz .yes
.nl:                            ; riga dopo
    cmp r8, r13
    jae .no
    cmp byte [r12 + r8], 10
    je .nl1
    inc r8
    jmp .nl
.nl1:
    inc r8
    jmp .l
.yes:
    lea rax, [r12 + r8]
    ret
.no:
    xor eax, eax
    ret

; star_check: starred = 1 se cur_url e' fra i segnalibri
star_check:
    push r12
    push r13
    mov byte [starred], 0
    cmp byte [tab_mode], 0
    je .r
    call bm_find
    test rax, rax
    setnz byte [starred]
.r:
    pop r13
    pop r12
    ret

; toggle_star: aggiunge cur_url ai segnalibri, o lo toglie se c'e' gia'
toggle_star:
    push rbx
    push r12
    push r13
    cmp byte [cur_url], 0
    je .r
    call bm_find
    test rax, rax
    jnz .remove
    lea rdi, [cur_url]
    mov rsi, s_f_bm
    call prof_append
    mov byte [starred], 1
    jmp .done
.remove:                        ; si riscrive il file senza quella riga
    mov rbx, rax
    mov rsi, s_f_bm
    call prof_path
    mov esi, 0x241              ; O_WRONLY | O_CREAT | O_TRUNC
    mov edx, 0o644
    SYS 2
    test eax, eax
    js .done
    push rax
    mov edi, eax
    mov rsi, r12
    mov rdx, rbx
    sub rdx, r12
    SYS 1
    mov rsi, rbx                ; dopo la riga tolta
.f:
    lea rax, [r12 + r13]
    cmp rsi, rax
    jae .w
    cmp byte [rsi], 10
    je .f1
    inc rsi
    jmp .f
.f1:
    inc rsi
.w:
    lea rdx, [r12 + r13]
    sub rdx, rsi
    mov edi, [rsp]
    SYS 1
    pop rdi
    SYS 3
    mov byte [starred], 0
.done:
    call tab_flags
    call tab_notify
    mov byte [dirty], 1
.r:
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  Pagine interne
; ============================================================================
; pg_esc: rsi = testo, rcx = byte, rdi = uscita -> rdi dopo (con &<>" sostituiti)
pg_esc:
    test rcx, rcx
    jz .r
    mov al, [rsi]
    inc rsi
    dec rcx
    cmp al, '&'
    je .amp
    cmp al, '<'
    je .lt
    cmp al, '>'
    je .gt
    cmp al, 34
    je .q
    mov [rdi], al
    inc rdi
    jmp pg_esc
.amp:
    mov dword [rdi], '&amp'
    mov byte [rdi + 4], ';'
    add rdi, 5
    jmp pg_esc
.lt:
    mov dword [rdi], '&lt;'
    add rdi, 4
    jmp pg_esc
.gt:
    mov dword [rdi], '&gt;'
    add rdi, 4
    jmp pg_esc
.q:
    mov dword [rdi], '&quo'
    mov word [rdi + 4], 't;'
    add rdi, 6
    jmp pg_esc
.r:
    ret

; pg_list: rsi = nome del file, rdi = uscita, edx = voci al massimo (dalle piu' recenti),
; ecx = 1 senza doppioni -> rdi dopo. Ogni riga "indirizzo<TAB>titolo" diventa un <li> con il link
pg_list:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    sub rsp, 16
    mov rbx, rdi
    mov r14d, edx
    mov [rsp], ecx
    call prof_read
    mov r12, rax
    mov r13, rdx
    mov dword [rsp + 4], 0      ; voci scritte
    mov r15, r13                ; dalla fine all'inizio
.line:
    cmp r14d, [rsp + 4]
    jbe .end
    test r15, r15
    jz .end
    lea rbp, [r15 - 1]          ; fine della riga (il \n)
.b:                             ; inizio della riga
    test rbp, rbp
    jz .bs
    cmp byte [r12 + rbp - 1], 10
    je .bs
    dec rbp
    jmp .b
.bs:
    mov r8, rbp                 ; [r8, r15) la riga, \n compreso
    mov r9, r8                  ; TAB
.t:
    cmp r9, r15
    jae .skip
    cmp byte [r12 + r9], 9
    je .tf
    inc r9
    jmp .t
.tf:
    cmp dword [rsp], 0          ; doppione di una riga piu' recente?
    je .emit
    mov r10, r15                ; righe dopo questa
.d:
    lea rax, [r10]
    cmp rax, r13
    jae .emit
    ; confronta [r8, r9] (indirizzo e TAB) con la riga a r10
    xor ecx, ecx
.dc:
    lea rax, [r8 + rcx]
    cmp rax, r9
    ja .dup
    lea rax, [r10 + rcx]
    cmp rax, r13
    jae .dn
    lea r11, [r12 + r8]
    mov al, [r11 + rcx]
    lea r11, [r12 + r10]
    cmp al, [r11 + rcx]
    jne .dn
    inc ecx
    jmp .dc
.dn:                            ; riga successiva
    cmp r10, r13
    jae .emit
    cmp byte [r12 + r10], 10
    je .dn1
    inc r10
    jmp .dn
.dn1:
    inc r10
    jmp .d
.dup:
    jmp .skip
.emit:
    mov rdi, rbx
    mov rsi, pg_li_a
    call copy_cstr
    lea rsi, [r12 + r8]
    mov rcx, r9
    sub rcx, r8
    push r8
    push r9
    call pg_esc
    mov rsi, pg_li_b
    call copy_cstr
    pop r9
    pop r8
    lea rsi, [r12 + r9 + 1]     ; il titolo (o l'indirizzo se manca)
    mov rcx, r15
    sub rcx, r9
    sub rcx, 2
    jg .ti
    lea rsi, [r12 + r8]
    mov rcx, r9
    sub rcx, r8
.ti:
    push r8
    push r9
    call pg_esc
    mov rsi, pg_li_c
    call copy_cstr
    pop r9
    pop r8
    lea rsi, [r12 + r8]
    mov rcx, r9
    sub rcx, r8
    cmp rcx, 70
    jbe .ul
    mov ecx, 70
.ul:
    call pg_esc
    mov rsi, pg_li_d
    call copy_cstr
    mov rbx, rdi
    inc dword [rsp + 4]
.skip:
    mov r15, rbp
    jmp .line
.end:
    cmp dword [rsp + 4], 0
    jne .out
    mov rdi, rbx
    mov rsi, pg_none
    call copy_cstr
    mov rbx, rdi
.out:
    mov rdi, rbx
    add rsp, 16
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; pg_begin: rsi = titolo -> rdi = buffer nuovo con l'inizio della pagina, rbx = inizio
pg_begin:
    push rsi
    mov edi, 1 << 20
    call palloc
    mov rbx, rax
    mov rdi, rax
    mov rsi, pg_head
    call copy_cstr
    pop rsi
    call copy_cstr
    mov rsi, pg_style
    jmp copy_cstr

; page_fetch: come fetch (rdi = indirizzo) ma con le pagine interne -> rax = dati, rdx = byte
page_fetch:
    push rbx
    cmp byte [tab_mode], 0
    je .net
    mov rsi, s_home
    call .is
    je .home
    mov rsi, s_hist_pg
    call .is
    je .hist
    mov rsi, s_bm_pg
    call .is
    je .bm
.net:
    call fetch
    pop rbx
    ret
.home:
    mov rsi, pg_home_t
    call pg_begin
    mov rsi, pg_home_b
    call copy_cstr
    mov rsi, pg_bm_h
    call copy_cstr
    mov rsi, s_f_bm
    mov edx, 30
    mov ecx, 1
    call pg_list
    mov rsi, pg_ul_e
    call copy_cstr
    mov rsi, pg_rec_h
    call copy_cstr
    mov rsi, s_f_hist
    mov edx, 12
    mov ecx, 1
    call pg_list
    mov rsi, pg_ul_e
    call copy_cstr
    mov rsi, pg_more_h
    call copy_cstr
    jmp .tail
.hist:
    mov rsi, pg_hist_t
    call pg_begin
    mov rsi, pg_hist_b
    call copy_cstr
    mov rsi, s_f_hist
    mov edx, 1000
    xor ecx, ecx
    call pg_list
    jmp .ul
.bm:
    mov rsi, pg_bm_t
    call pg_begin
    mov rsi, pg_bm_b
    call copy_cstr
    mov rsi, s_f_bm
    mov edx, 2000
    mov ecx, 1
    call pg_list
.ul:
    mov rsi, pg_ul_e
    call copy_cstr
.tail:
    mov rsi, pg_tail
    call copy_cstr
    mov rax, rbx
    mov rdx, rdi
    sub rdx, rbx
    mov qword [net_msg], 0
    mov qword [final_url], 0
    pop rbx
    ret
; .is: rdi = indirizzo, rsi = nome -> ZF se uguali (rdi conservato)
.is:
    push rdi
    call fr_streq
    pop rdi
    cmp eax, 1
    ret

; tab_special: rdi = indirizzo, esi = 1 interrotto / 2 la scheda di prima e' caduta
; -> mostra la pagina che lo dice (l'indirizzo resta nella barra, F5 riprova)
tab_special:
    push rbx
    push r12
    push r13
    mov r12d, esi
    lea rsi, [rdi]
    lea rdi, [cur_url]
    call copy_cstr
    call page_reset
    call css_reset
    call img_reset
    mov rsi, pg_stop_t
    cmp r12d, 1
    je .t
    mov rsi, pg_crash_t
.t:
    call pg_begin
    mov rsi, pg_stop_b
    cmp r12d, 1
    je .b
    mov rsi, pg_crash_b
.b:
    call copy_cstr
    lea rsi, [cur_url]
    push rdi
    lea rdi, [cur_url]
    call cstr_len
    mov rcx, rax
    pop rdi
    call pg_esc
    mov rsi, pg_retry
    call copy_cstr
    mov rsi, pg_tail
    call copy_cstr
    mov rsi, rbx
    mov rdx, rdi
    sub rdx, rbx
    call show_doc
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  Scaricamenti: salva un indirizzo in Scaricati
; ============================================================================
; save_url: rdi = indirizzo -> scaricato in Scaricati (avviso in alto)
save_url:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    call dl_name
    mov edi, 1                  ; la linguetta mostra il caricamento
    call dl_busy
    mov rdi, rbx
    call fetch
    mov r12, rax
    mov r13, rdx
    xor edi, edi
    call dl_busy
    xor eax, eax
    test r12, r12
    jz .note
    cmp qword [net_msg], 0
    jne .note
    mov rsi, r12
    mov rdx, r13
    call dl_write
.note:
    call dl_note
    pop r13
    pop r12
    pop rbx
    ret

; dl_name: rdi = indirizzo -> path_buf = Scaricati/nome (l'ultimo pezzo del percorso, senza ? e #)
dl_name:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    lea rdi, [dl_dir]
    mov esi, 0o755
    SYS 83
    mov rsi, rbx
    xor r12, r12                ; inizio del nome
.n:
    mov al, [rsi]
    test al, al
    jz .ne
    cmp al, '?'
    je .ne
    cmp al, '#'
    je .ne
    cmp al, '/'
    jne .n1
    lea r12, [rsi + 1]
.n1:
    inc rsi
    jmp .n
.ne:
    mov r13, rsi
    lea rdi, [path_buf]
    lea rsi, [dl_dir]
    call copy_cstr
    mov byte [rdi], '/'
    inc rdi
    mov r14, rdi
    test r12, r12
    jz .def
    mov rcx, r13
    sub rcx, r12
    jle .def
    cmp rcx, 120
    jbe .cp
    mov ecx, 120
.cp:
    mov al, [r12]
    inc r12
    cmp al, '.'                 ; niente nomi nascosti o strani
    jne .cp1
    cmp rdi, r14
    je .cpn
.cp1:
    cmp al, 32
    jbe .cpn
    cmp al, 92                  ; barra rovescia
    je .cpn
    mov [rdi], al
    inc rdi
.cpn:
    dec rcx
    jnz .cp
    cmp rdi, r14
    jne .named
.def:
    mov rdi, r14
    mov rsi, s_defname
    call copy_cstr
.named:
    mov byte [rdi], 0
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; dl_write: rsi = dati, rdx = byte -> nel file path_buf; eax = byte scritti (-1 se non si puo')
dl_write:
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13, rdx
    lea rdi, [path_buf]
    mov esi, 0x241              ; O_WRONLY | O_CREAT | O_TRUNC
    mov edx, 0o644
    SYS 2
    test eax, eax
    js .fail
    mov ebx, eax
    mov rsi, r12
    mov rdx, r13
.w:
    test rdx, rdx
    jz .wd
    mov edi, ebx
    push rsi
    push rdx
    SYS 1
    pop rdx
    pop rsi
    test rax, rax
    jle .wd
    add rsi, rax
    sub rdx, rax
    jmp .w
.wd:
    mov edi, ebx
    SYS 3
    mov eax, r13d
    jmp .r
.fail:
    mov eax, -1
.r:
    pop r13
    pop r12
    pop rbx
    ret

; dl_note: eax = byte scritti (-1 / 0 = errore) -> avviso in note_buf (rdi = fine del testo)
dl_note:
    push rbx
    mov ebx, eax
    lea rdi, [note_buf]
    test ebx, ebx
    jle .fail
    mov rsi, s_saved
    call copy_cstr
    lea rsi, [path_buf]
    call copy_cstr
    mov byte [rdi], ' '
    mov byte [rdi + 1], '('
    add rdi, 2
    mov eax, ebx
    call utoa_d
    mov rsi, s_bytes
    call copy_cstr
    mov byte [rdi], ')'
    mov byte [rdi + 1], 0
    inc rdi
    jmp .t
.fail:
    mov rsi, s_savefail
    call copy_cstr
    lea rsi, [path_buf]
    call copy_cstr
.t:
    push rdi
    call now_ms
    add rax, 6000
    mov [note_until], rax
    mov byte [dirty], 1
    pop rdi
    pop rbx
    ret

; dl_busy: edi = 1 comincia / 0 finisce un'attesa (indicatore di caricamento della scheda)
dl_busy:
    cmp byte [tab_mode], 0
    je .r
    mov rax, [fr_shm]
    and dword [rax + H_FLAGS], ~HF_LOADING
    test edi, edi
    jz .n
    or dword [rax + H_FLAGS], HF_LOADING
.n:
    jmp tab_notify
.r:
    ret

; is_download: dopo fetch -> eax = 1 se la risposta non e' da mostrare (application/..., non testo)
; e eax = 2 se e' un'immagine
is_download:
    mov rsi, [resp_hdr]
    test rsi, rsi
    jz .no
    mov rcx, [resp_hlen]
.l:                             ; cerca "content-type:" (senza maiuscole)
    cmp rcx, 14
    jb .no
    xor edx, edx
.c:
    mov al, [rsi + rdx]
    cmp al, 'A'
    jb .c1
    cmp al, 'Z'
    ja .c1
    or al, 0x20
.c1:
    cmp al, [s_ctype + rdx]
    jne .n
    inc edx
    cmp edx, 13
    jb .c
    add rsi, 13
    sub rcx, 13
.sp:
    cmp byte [rsi], ' '
    jne .v
    inc rsi
    dec rcx
    jmp .sp
.v:
    mov eax, [rsi]
    or eax, 0x20202020
    cmp eax, 'imag'
    je .img
    cmp eax, 'appl'
    jne .no
    mov eax, [rsi + 12]         ; application/xhtml+xml, json, javascript: si mostrano
    or eax, 0x20202020
    cmp eax, 'xhtm'
    je .no
    cmp eax, 'json'
    je .no
    cmp eax, 'java'
    je .no
    and eax, 0xFFFFFF
    cmp eax, 'xml'
    je .no
    mov eax, 1
    ret
.img:
    mov eax, 2
    ret
.n:
    inc rsi
    dec rcx
    jmp .l
.no:
    xor eax, eax
    ret

; ============================================================================
;  GIF animate: a ogni giro il fotogramma giusto per l'ora
; ============================================================================
anim_tick:
    cmp dword [an_cnt], 0
    je .r
    push rbx
    push r12
    push r13
    call now_ms
    mov r12, rax
    mov rbx, [items]
.l:
    test rbx, rbx
    jz .d
    cmp dword [rbx + I_TYPE], IT_IMAGE
    jne .n
    mov rdi, [rbx + I_TEXT]
    call anim_find
    test rax, rax
    jz .n
    mov r13, rax                ; primo fotogramma
    xor r9d, r9d                ; durata del giro
    xor r10d, r10d
.s:
    cmp r10d, ecx
    jae .s1
    add r9d, [rdx + r10 * 4]
    inc r10d
    jmp .s
.s1:
    test r9d, r9d
    jz .n
    push rdx
    mov rax, r12
    xor edx, edx
    div r9                      ; rdx = istante nel giro
    mov rax, rdx
    pop rdx
    xor r10d, r10d
.f:
    cmp r10d, ecx
    jae .n
    mov r11d, [rdx + r10 * 4]
    cmp rax, r11
    jb .got
    sub rax, r11
    inc r10d
    jmp .f
.got:
    mov rax, [rbx + I_TEXT]     ; stesso punto dentro il fotogramma
    sub rax, r13
    xor edx, edx
    div r8
    mov rax, r10
    imul rax, r8
    add rax, rdx
    add rax, r13
    cmp rax, [rbx + I_TEXT]
    je .n
    mov [rbx + I_TEXT], rax
    mov byte [dirty], 1
.n:
    mov rbx, [rbx + I_NEXT]
    jmp .l
.d:
    pop r13
    pop r12
    pop rbx
.r:
    ret
