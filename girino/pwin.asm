; =============================================================================
;  Libellula - pwin.asm: la finestra del client di posta
;    a sinistra conti e cartelle, al centro l'elenco dei messaggi, sotto il messaggio
;    (l'HTML lo impagina girino, senza JavaScript e senza rete se non lo chiedi).
;    La rete e' nei processi di servizio (posta.asm, uno per conto): la finestra non
;    aspetta mai il server.
; =============================================================================
bits 64
default rel
%include "g.inc"
%include "posta.inc"

; da ui.asm
extern gui_main, wl_req, wl_put, wl_end, wl_puts, wl_flush, make_buffer, fill_rect, draw_text, draw_page
extern link_at, key_cp, now_ms, wl, pix, items, g_color, g_bold, g_scale, g_prop, g_fs, mods
extern clip_x0, clip_x1, clip_y0, clip_y1, adv_char, wl_read, configured, ev_hook, gui_hook
extern win_w, win_h, scroll
; motore
extern html_parse, get_attr, css_reset, css_collect, page_layout_sh, page_h, page_bg, img_reset
extern page_reset, view_w, fetch_hook, cur_url, copy_cstr
; posta
extern acc, acc_n, cfg_save, home_dir, draft_parse, p_tmp, p_tmp2, hdr_get, att_save, att_size, att_name
extern wk_start, fold_special, ac_ptr, ac_init, prov_fill, note, mv_sb, mv_html, rcpt_sb, wk_close_fd
extern cfg_path, pathbuf
extern pu_envp, env_get, file_load, file_save, wr_all, mkdir_p, sb_new, sb_add, sb_cs, sb_ch, sb_num
extern sb_z, sb_clr, ci_starts, cstr_len, u2s
extern im_out, mp_parse, mp_render, mp_att_n, mp_cid, mp_text, addr_list
extern msg_build, mb_from, mb_name, mb_to, mb_cc, mb_subj, mb_atts, mb_msg, sm_errmsg

global pw_main, pw_shot

TOOL_H      equ 32              ; (ui.asm: draw_page disegna da qui in giu')
TB_H        equ 38              ; barra degli strumenti
ST_H        equ 24              ; barra di stato
SIDE_W      equ 200
ROW_H       equ 22
SB_W        equ 10
ACC_MAX     equ 4
HZ_MAX      equ 160
FLD_N       equ 8
FLD_SZ      equ 256

Q_LIST      equ 1
Q_SELECT    equ 2
Q_HDRS      equ 3
Q_BODY      equ 4
Q_FLAG      equ 5
Q_TRASH     equ 6
Q_SEARCH    equ 7
Q_SEND      equ 8
Q_NOOP      equ 9
R_EXISTS    equ 0x40

; colori (quelli di Stagno)
C_HDR       equ 0x2E6B3F
C_SEL       equ 0x2F7D4A
C_ODD       equ 0xF2F6F3
C_TEXT      equ 0x1E1E1E
C_DIM       equ 0x707870
C_FTR       equ 0xE4E8E5
C_ASK       equ 0xFFF1B8
C_ERR       equ 0xA02020
C_BTN       equ 0x3E8A54
C_DIS       equ 0x6F9C7C
C_SIDE      equ 0xEDF1EE
C_SELTX     equ 0xB7D9C0
C_WHITE     equ 0xFFFFFF
C_LINE      equ 0xC8D0CA

; azioni delle zone cliccabili
A_COMPOSE   equ 1
A_REPLY     equ 2
A_REPLYALL  equ 3
A_FWD       equ 4
A_DEL       equ 5
A_READ      equ 6
A_REFRESH   equ 7
A_SEARCH    equ 8
A_ACCOUNTS  equ 9
A_FOLDER    equ 10
A_ATT       equ 11
A_REMOTE    equ 12
A_ACCHDR    equ 13
A_ADDACC    equ 14
A_FIELD     equ 20
A_DSAVE     equ 21
A_DCANCEL   equ 22
A_DNEW      equ 23
A_DDEL      equ 24
A_SEND      equ 30
A_EDIT      equ 31
A_DISCARD   equ 32
A_MODAL     equ 40              ; il fondo di una finestra modale: assorbe il clic

K_ESC       equ 1
K_BS        equ 14
K_TAB       equ 15
K_Q         equ 16
K_R         equ 19
K_ENTER     equ 28
K_F         equ 33
K_L         equ 38
K_N         equ 49
K_SPACE     equ 57
K_F5        equ 63
K_HOME      equ 102
K_UP        equ 103
K_PGUP      equ 104
K_END       equ 107
K_DOWN      equ 108
K_PGDN      equ 109
K_DEL       equ 111

section .bss
running:    resb 1
dirty:      resb 1
waiting:    resb 1
shot_mode:  resb 1
px:         resd 1
py:         resd 1
rep_key:    resd 1
rep_at:     resq 1
hz:         resb HZ_MAX * 24
hz_n:       resd 1
; conti: processo di servizio, ricezione, cartelle, stato
wfd:        resd ACC_MAX
wpid:       resd ACC_MAX
wrx:        resq 3 * ACC_MAX
fl:         resq 3 * ACC_MAX
acc_st:     resd ACC_MAX        ; 0 niente, 1 collegamento, 2 pronto, -1 errore
acc_err:    resb ACC_MAX * 300
; cartella e messaggi
cur_acc:    resd 1
cur_fold:   resb 1024
want_fold:  resq 1
g_view:     resd 1
g_body:     resd 1
loading:    resd 1
hdr_kind:   resd 1
exists:     resd 1
uidv:       resd 1
in_search:  resd 1
list_err:   resb 300
ent_sb:     resq 3
idx_sb:     resq 3
sel:        resd 1
list_top:   resd 1
; messaggio
body_st:    resd 1              ; 0 niente, 1 in arrivo, 2 pronto, 3 errore
body_err:   resb 300
msg_uid:    resd 1
msg_items:  resq 1
msg_h:      resd 1
msg_bg:     resd 1
msg_scroll: resd 1
lay_w:      resd 1
remote_ok:  resd 1
blk_remote: resd 1
h_subj:     resq 3
h_from:     resq 3
h_to:       resq 3
h_cc:       resq 3
h_date:     resq 3
att_sz:     resq 64
obuf:       resq 1
obuf_sz:    resq 1
bx0:        resd 1              ; il corpo del messaggio sullo schermo
by0:        resd 1
bw:         resd 1
bhh:         resd 1
; geometria
lx0:        resd 1
ly0:        resd 1
lw:         resd 1
lh:         resd 1
my0:        resd 1
mh:         resd 1
; campo di ricerca e finestre modali
focus:      resd 1              ; 1 = ricerca
srch:       resb FLD_SZ
dlg_on:     resd 1
dlg_idx:    resd 1
dlg_foc:    resd 1
dlg_err:    resq 1
dlg_f:      resb FLD_N * FLD_SZ
dlg_ac:     resb AC_SIZE        ; conto finto per prov_fill
cfm_on:     resd 1
; composizione
ed_pid:     resd 1
cmp_acc:    resd 1
dr_path:    resb 1200
dr_dir:     resb 1100
dr_mt:      resq 2              ; mtime e dimensione prima dell'editor
dr_sb:      resq 3
req_sb:     resq 3
tmpb:       resb 1200
mailto_arg: resq 1
note_err:   resd 1
stbuf:      resb 144
shot_arg:   resq 1

section .rodata
s_title:    db "Libellula", 0
s_appid:    db "libellula", 0
s_inbox:    db "INBOX", 0
s_aboutm:   db "about:mail", 0
s_href:     db "href", 0
s_mailto:   db "mailto:", 0
s_girino:   db "girino", 0
s_selfexe:  db "/proc/self/exe", 0
s_ninfea:   db "/bin/ninfea", 0
s_nin:      db "ninfea", 0
s_sh:       db "/bin/sh", 0
s_dashc:    db "-c", 0
s_edcmd:    db 'exec $LIBELLULA_EDITOR "$0"', 0
s_edenv:    db "LIBELLULA_EDITOR=", 0
s_bozza:    db "/bozza-", 0
s_txt:      db ".txt", 0
s_inoltro:  db "/inoltro", 0
s_seen:     db "\Seen", 0
; etichette
b_scrivi:   db "Scrivi", 0
b_risp:     db "Rispondi", 0
b_tutti:    db "A tutti", 0
b_inoltra:  db "Inoltra", 0
b_elimina:  db "Elimina", 0
b_letto:    db "Letto", 0
b_nonletto: db "Non letto", 0
b_aggiorna: db "Aggiorna", 0
b_conti:    db "Conti", 0
b_salva:    db "Salva", 0
b_annulla:  db "Annulla", 0
b_nuovo:    db "Nuovo conto", 0
b_delacc:   db "Elimina conto", 0
b_invia:    db "Invia", 0
b_modifica: db "Modifica", 0
b_scarta:   db "Scarta", 0
b_mostra:   db "Mostra immagini", 0
t_cerca:    db "Cerca (Ctrl-F)", 0
t_inbox:    db "In arrivo", 0
t_sent:     db "Inviata", 0
t_trash:    db "Cestino", 0
t_drafts:   db "Bozze", 0
t_junk:     db "Indesiderata", 0
t_addacc:   db "+ Aggiungi un conto", 0
t_conn:     db "collegamento...", 0
t_noconn:   db "non collegato: clic qui", 0
t_loading:  db "Caricamento dei messaggi...", 0
t_more:     db "Caricamento di altri messaggi...", 0
t_empty:    db "Nessun messaggio.", 0
t_nofold:   db "Collegamento al server...", 0
t_noacc:    db "Nessun conto: aggiungine uno con il pulsante Conti.", 0
t_nosel:    db "Nessun messaggio selezionato.", 0
t_msgload:  db "Caricamento del messaggio...", 0
t_da:       db "Da: ", 0
t_a:        db "A: ", 0
t_cc:       db "Cc: ", 0
t_data:     db "Data: ", 0
t_ogg:      db "Oggetto: ", 0
t_all:      db "Allegati: ", 0
t_remote:   db "Le immagini remote sono bloccate (rivelano al mittente che hai letto il messaggio).", 0
t_msgs:     db " messaggi", 0
t_found:    db " trovati", 0
t_dlgtit:   db "Conto di posta", 0
t_cfmtit:   db "Inviare il messaggio?", 0
t_kb:       db " KB", 0
t_b:        db " byte", 0
f_labels:   dq l_f0, l_f1, l_f2, l_f3, l_f4, l_f5, l_f6, l_f7
l_f0:       db "Indirizzo e-mail", 0
l_f1:       db "Nome", 0
l_f2:       db "Password", 0
l_f3:       db "Utente (se diverso)", 0
l_f4:       db "Server IMAP", 0
l_f5:       db "Porta IMAP", 0
l_f6:       db "Server SMTP", 0
l_f7:       db "Porta SMTP", 0
; campo del dialogo -> campo del conto (0 = numero: porta)
f_acoff:    dd AC_ADDR, AC_NAME, AC_PASS, AC_USER, AC_IHOST, AC_IPORT, AC_SHOST, AC_SPORT
f_isnum:    db 0, 0, 0, 0, 0, 1, 0, 1
t_hint1:    db "Gmail: serve una password per le app (Account Google > Sicurezza >", 0
t_hint2:    db "Verifica in due passaggi > Password per le app).", 0
t_hint3:    db "Outlook/Hotmail personali vogliono OAuth2: non ancora supportato.", 0
t_hint4:    db "Porte: 993 e 465 TLS subito; 143 e 587 con STARTTLS.", 0
t_hint5:    db "La password resta in chiaro in ~/.config/libellula/conti (permessi 0600).", 0
e_addr:     db "Indirizzo non valido.", 0
e_pass:     db "Manca la password.", 0
e_max:      db "Al massimo 4 conti.", 0
e_save:     db "Impossibile scrivere il file dei conti.", 0
n_saved:    db "Conto salvato: collegamento in corso.", 0
n_sent:     db "Messaggio inviato.", 0
n_sent2:    db "Messaggio inviato, ma la copia in Inviata non e' riuscita: ", 0
n_sendf:    db "Invio non riuscito: ", 0
n_sending:  db "Invio in corso...", 0
n_draft:    db " (la bozza resta in ", 0
n_paren:    db ")", 0
n_trash:    db "Messaggio spostato nel cestino.", 0
n_gone:     db "Messaggio eliminato.", 0
n_err:      db "Errore: ", 0
n_saved_a:  db "Allegato salvato: ", 0
n_savefail: db "Impossibile salvare l'allegato.", 0
n_noed:     db "Editor non trovato (ninfea o $LIBELLULA_EDITOR).", 0
n_edbusy:   db "Stai gia' scrivendo un messaggio: chiudi l'editor.", 0
n_nochange: db "Bozza non modificata: niente da inviare.", 0
n_norcpt:   db "Nessun destinatario (riga A:): la bozza resta in ", 0
n_found:    db "Risultati della ricerca: ", 0
n_new:      db "Nuovi messaggi: ", 0
n_editing:  db "Scrivi il messaggio nell'editor; salva e chiudi per inviarlo.", 0
n_noacc:    db "Prima aggiungi un conto.", 0
n_imgs:     db "Caricamento delle immagini remote...", 0
n_accerr:   db "Conto non collegato: ", 0
d_head1:    db "# Libellula: scrivi il testo sotto la riga vuota, poi salva e chiudi.", 10
            db "# A, Cc, Ccn: indirizzi separati da virgole. Allegati: percorsi separati da virgole.", 10, 0
d_a:        db "A: ", 0
d_cc:       db "Cc: ", 0
d_ccn:      db "Ccn: ", 10, 0
d_ogg:      db "Oggetto: ", 0
d_all:      db "Allegati: ", 0
d_irt:      db "In-Reply-To: ", 0
d_refs:     db "References: ", 0
d_re:       db "Re: ", 0
d_fwd:      db "Fwd: ", 0
d_il:       db "Il ", 0
d_scritto:  db " ha scritto:", 10, 0
d_inol:     db "-------- Messaggio inoltrato --------", 10, 0
d_comma:    db ", ", 0
h_mid:      db "message-id", 0
h_refs:     db "references", 0
h_replyto:  db "reply-to", 0
p_re:       db "re:", 0
p_fwd:      db "fwd:", 0
p_subject:  db "subject=", 0
p_body:     db "body=", 0
p_cc:       db "cc=", 0
o_dialogo:  db "dialogo", 0
o_nuovo:    db "nuovo", 0
o_invia:    db "invia", 0

section .text

; ============================================================================
;  Avvio
; ============================================================================
; pw_main: rdi = argomento (mailto:...) o 0
pw_main:
    mov [mailto_arg], rdi
    call pw_init
    lea rax, [pw_event]
    mov [ev_hook], rax
    lea rax, [pw_start]
    mov [gui_hook], rax
    xor edi, edi
    mov rsi, [pu_envp]
    jmp gui_main                ; collega Wayland, poi salta a pw_start

pw_init:
    sub rsp, 40                 ; SIGPIPE ignorato (un processo di servizio puo' morire)
    mov qword [rsp], 1
    mov qword [rsp + 8], 0
    mov qword [rsp + 16], 0
    mov edi, 13
    mov rsi, rsp
    xor edx, edx
    mov r10d, 8
    SYS 13
    add rsp, 40
    lea rax, [pw_fetch]
    mov [fetch_hook], rax
    xor ecx, ecx
.w: mov dword [wfd + rcx * 4], -1
    mov dword [wpid + rcx * 4], 0
    inc ecx
    cmp ecx, ACC_MAX
    jb .w
    xor ebx, ebx
.s: lea rdi, [wrx]
    imul eax, ebx, 24
    add rdi, rax
    mov esi, 64 << 20
    call sb_new
    lea rdi, [fl]
    imul eax, ebx, 24
    add rdi, rax
    mov esi, 4 << 20
    call sb_new
    inc ebx
    cmp ebx, ACC_MAX
    jb .s
    lea rdi, [ent_sb]
    mov esi, 64 << 20
    call sb_new
    lea rdi, [idx_sb]
    mov esi, 8 << 20
    call sb_new
    lea rdi, [dr_sb]
    mov esi, 64 << 20
    call sb_new
    lea rdi, [req_sb]
    mov esi, 256 << 20
    call sb_new
    lea rbx, [h_subj]
.h: lea rdi, [rbx]
    mov esi, 1 << 20
    call sb_new
    add rbx, 24
    lea rax, [h_date + 24]
    cmp rbx, rax
    jb .h
    mov dword [cur_acc], -1
    mov dword [sel], -1
    mov dword [ed_pid], 0
    mov byte [running], 1
    mov byte [dirty], 1
    ; cartella delle bozze: quella del file dei conti
    lea rdi, [dr_dir]
    lea rsi, [cfg_path]
    call cpy
    lea rax, [dr_dir]
.sl: cmp rdi, rax
    jbe .sd
    dec rdi
    cmp byte [rdi], '/'
    jne .sl
.sd: mov byte [rdi], 0
    ret

pw_start:
    mov eax, [wl]
    mov [wk_close_fd], eax
    mov dword [win_w], 960
    mov dword [win_h], 660
    call make_buffer
    mov edi, 9                  ; TOP: set_title, set_app_id
    mov esi, 2
    call wl_req
    lea rsi, [s_title]
    call wl_puts
    call wl_end
    mov edi, 9
    mov esi, 3
    call wl_req
    lea rsi, [s_appid]
    call wl_puts
    call wl_end
    mov edi, 7                  ; SURFACE commit
    mov esi, 6
    call wl_req
    call wl_end
    mov edi, -1
    call wl_flush
    call start_all
    cmp dword [acc_n], 0
    jne .a
    mov edi, 0
    call dlg_open
.a: mov rdi, [mailto_arg]
    test rdi, rdi
    jz .loop
    call compose_mailto
.loop:
    call redraw
    mov edi, -1
    call wl_flush
    mov edi, 1
    call poll_once
    cmp byte [running], 0
    jne .loop
    call quit

quit:
    xor ebx, ebx
.k: mov edi, [wpid + rbx * 4]
    test edi, edi
    jz .n
    mov esi, 15
    SYS 62
.n: inc ebx
    cmp ebx, ACC_MAX
    jb .k
    xor edi, edi
    SYS 231

; start_all: un processo di servizio per conto, e l'elenco delle cartelle
start_all:
    push rbx
    xor ebx, ebx
.l: cmp ebx, [acc_n]
    jae .o
    mov edi, ebx
    call acc_restart
    inc ebx
    jmp .l
.o: pop rbx
    ret

; acc_restart: edi = conto -> nuovo processo di servizio e LIST
acc_restart:
    push rbx
    mov ebx, edi
    call wk_kill
    lea rdi, [fl]
    imul eax, ebx, 24
    add rdi, rax
    call sb_clr
    mov dword [acc_st + rbx * 4], 1
    mov edi, ebx
    mov esi, Q_LIST
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call rq
    pop rbx
    ret

wk_kill:                        ; edi = conto
    push rbx
    mov ebx, edi
    mov edi, [wfd + rbx * 4]
    test edi, edi
    js .p
    SYS 3
    mov dword [wfd + rbx * 4], -1
.p: mov edi, [wpid + rbx * 4]
    test edi, edi
    jz .o
    mov esi, 15
    SYS 62
    mov dword [wpid + rbx * 4], 0
.o: pop rbx
    ret

; ============================================================================
;  Utilita'
; ============================================================================
cpy:                            ; rdi = destinazione, rsi = stringa C -> rdi sul terminatore
    mov al, [rsi]
    mov [rdi], al
    test al, al
    jz .r
    inc rsi
    inc rdi
    jmp cpy
.r: ret

seq:                            ; rdi, rsi stringhe C -> eax = 1 se uguali
    xor ecx, ecx
.l: mov al, [rdi + rcx]
    cmp al, [rsi + rcx]
    jne .n
    test al, al
    jz .y
    inc rcx
    jmp .l
.y: mov eax, 1
    ret
.n: xor eax, eax
    ret

atoi:
    xor eax, eax
.l: movzx ecx, byte [rdi]
    sub ecx, '0'
    cmp ecx, 9
    ja .r
    imul eax, eax, 10
    add eax, ecx
    inc rdi
    jmp .l
.r: ret

; set_note: rsi = testo, rdx = seconda parte (o 0), edi = 1 errore
set_note:
    mov [note_err], edi
    lea rdi, [note]
    lea r8, [note + 590]
.a: mov al, [rsi]
    test al, al
    jz .b
    cmp rdi, r8
    jae .z
    mov [rdi], al
    inc rsi
    inc rdi
    jmp .a
.b: test rdx, rdx
    jz .z
    mov rsi, rdx
    xor edx, edx
    jmp .a
.z: mov byte [rdi], 0
    mov byte [dirty], 1
    ret

; sbp: eax = indice, rcx = base di un vettore di SB -> rdi = SB
sbp:
    imul eax, eax, 24
    lea rdi, [rcx + rax]
    ret

; ============================================================================
;  Processi di servizio
; ============================================================================
; rq: edi = conto, esi = tipo, edx = gen, rcx = dati, r8 = byte
rq:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 16
    mov ebx, edi
    mov r12d, esi
    mov r13d, edx
    mov r14, rcx
    mov r15, r8
    cmp dword [wfd + rbx * 4], 0
    jge .have
    mov edi, ebx
    call wk_start
    test eax, eax
    js .o
    mov [wfd + rbx * 4], eax
    mov [wpid + rbx * 4], edx
    mov eax, ebx
    lea rcx, [wrx]
    call sbp
    call sb_clr
.have:
    lea eax, [r15 + 12]
    mov [rsp], eax
    mov [rsp + 4], r12d
    mov [rsp + 8], r13d
    mov edi, [wfd + rbx * 4]
    mov rsi, rsp
    mov edx, 12
    call wr_all
    test r15, r15
    jz .o
    mov edi, [wfd + rbx * 4]
    mov rsi, r14
    mov rdx, r15
    call wr_all
.o: add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; poll_once: edi = 1 anche Wayland -> aspetta e smista un giro di eventi
poll_once:
    push rbx
    push r12
    push r13
    sub rsp, 8 * (ACC_MAX + 1) + 8 + 16
    mov r13d, edi
    xor r12d, r12d              ; voci
    test r13d, r13d
    jz .w
    mov eax, [wl]
    mov [rsp], eax
    mov dword [rsp + 4], 1
    inc r12d
.w: xor ebx, ebx
.wl: cmp ebx, ACC_MAX
    jae .t
    mov eax, [wfd + rbx * 4]
    test eax, eax
    js .wn
    mov [rsp + r12 * 8], eax
    mov dword [rsp + r12 * 8 + 4], 1
    inc r12d
.wn: inc ebx
    jmp .wl
.t: ; quanto aspettare
    mov edx, -1
    cmp dword [ed_pid], 0
    je .t1
    mov edx, 300
.t1: test r13d, r13d
    jnz .t2
    mov edx, 200
.t2: cmp dword [rep_key], 0
    je .p
    push rdx
    call now_ms
    pop rdx
    mov rcx, [rep_at]
    sub rcx, rax
    jg .t3
    xor ecx, ecx
.t3: cmp edx, -1
    je .t4
    cmp ecx, edx
    jae .p
.t4: mov edx, ecx
.p: mov rdi, rsp
    mov esi, r12d
    SYS 7
    test eax, eax
    jle .after
    ; Wayland
    xor ecx, ecx
    test r13d, r13d
    jz .ws
    test word [rsp + 6], 0x19   ; POLLIN | POLLERR | POLLHUP
    jz .ws0
    call wl_read
    test eax, eax
    jnz .ws0
    mov byte [running], 0
.ws0: mov ecx, 1
.ws: ; processi di servizio, nello stesso ordine
    xor ebx, ebx
.wsl: cmp ebx, ACC_MAX
    jae .after
    cmp dword [wfd + rbx * 4], 0
    jl .wsn
    movzx eax, word [rsp + rcx * 8 + 6]
    inc ecx
    test eax, 0x19
    jz .wsn
    push rcx
    mov edi, ebx
    call wk_in
    pop rcx
.wsn: inc ebx
    jmp .wsl
.after:
    ; ripetizione dei tasti
    cmp dword [rep_key], 0
    je .ed
    call now_ms
    cmp rax, [rep_at]
    jl .ed
    add rax, 40
    mov [rep_at], rax
    mov edi, [rep_key]
    call key_down
.ed: call reap
    add rsp, 8 * (ACC_MAX + 1) + 8 + 16
    pop r13
    pop r12
    pop rbx
    ret

; reap: figli finiti (l'editor, i processi di servizio, i girino dei collegamenti)
reap:
    push rbx
    sub rsp, 16
.l: mov edi, -1
    mov rsi, rsp
    mov dword [rsp], 0
    mov edx, 1                  ; WNOHANG
    xor r10d, r10d
    SYS 61
    test eax, eax
    jle .o
    cmp eax, [ed_pid]
    jne .w
    mov dword [ed_pid], 0
    mov ebx, [rsp]
    shr ebx, 8
    and ebx, 0xFF
    cmp ebx, 127
    jne .ok
    lea rsi, [n_noed]
    xor edx, edx
    mov edi, 1
    call set_note
    jmp .l
.ok: call editor_done
    jmp .l
.w: xor ecx, ecx                ; un processo di servizio morto
.wl: cmp ecx, ACC_MAX
    jae .l
    cmp eax, [wpid + rcx * 4]
    jne .wn
    mov dword [wpid + rcx * 4], 0
.wn: inc ecx
    jmp .wl
.o: add rsp, 16
    pop rbx
    ret

; wk_in: edi = conto -> legge cio' che e' arrivato e smista le risposte complete
wk_in:
    push rbx
    push r12
    push r13
    mov ebx, edi
    mov eax, ebx
    lea rcx, [wrx]
    call sbp
    mov r12, rdi
    mov rax, [r12 + 16]
    sub rax, [r12 + 8]
    cmp rax, 65536
    jb .full
    mov edi, [wfd + rbx * 4]
    mov rsi, [r12]
    add rsi, [r12 + 8]
    mov rdx, rax
    SYS 0
    cmp rax, -4
    je .o
    cmp rax, -11
    je .o
    test rax, rax
    jle .dead
    add [r12 + 8], rax
.fr: mov rax, [r12 + 8]
    cmp rax, 16
    jb .o
    mov rsi, [r12]
    mov ecx, [rsi]
    cmp rax, rcx
    jb .o
    mov r13, rcx
    mov edi, ebx
    call wk_frame
    ; via la risposta
    mov rdi, [r12]
    mov rsi, rdi
    add rsi, r13
    mov rcx, [r12 + 8]
    sub rcx, r13
    mov [r12 + 8], rcx
    rep movsb
    jmp .fr
.full:                          ; (non succede: 64 MB)
.dead:
    mov edi, [wfd + rbx * 4]
    SYS 3
    mov dword [wfd + rbx * 4], -1
    mov dword [acc_st + rbx * 4], -1
    cmp dword [wpid + rbx * 4], 0
    je .o
    mov edi, [wpid + rbx * 4]
    mov esi, 15
    SYS 62
    mov dword [wpid + rbx * 4], 0
.o: pop r13
    pop r12
    pop rbx
    ret

; wk_frame: edi = conto, rsi = risposta [dd byte][dd tipo][dd gen][dd esito][msg\0][dati]
wk_frame:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov ebx, edi
    mov r12, rsi
    lea r13, [rsi + 16]         ; messaggio
    mov rdi, r13
    call cstr_len
    lea r14, [r13 + rax + 1]    ; dati
    mov r15d, [r12]
    add r15, r12
    sub r15, r14                ; byte dei dati
    mov byte [dirty], 1
    mov eax, [r12 + 4]
    and eax, 0x7F
    mov ebp, [r12 + 12]         ; esito
    cmp eax, Q_LIST
    je .list
    cmp eax, R_EXISTS
    je .exists
    cmp eax, Q_SEND
    je .send
    cmp ebx, [cur_acc]          ; il resto riguarda la cartella aperta
    jne .o
    cmp eax, Q_BODY
    je .body
    cmp eax, Q_FLAG
    je .flag
    cmp eax, Q_TRASH
    je .trash
    mov ecx, [r12 + 8]
    cmp ecx, [g_view]
    jne .o
    cmp eax, Q_SELECT
    je .select
    cmp eax, Q_HDRS
    je .hdrs
    cmp eax, Q_SEARCH
    je .search
    cmp eax, Q_NOOP
    je .noop
    jmp .o
.list:
    test ebp, ebp
    jz .l1
    mov dword [acc_st + rbx * 4], -1
    imul edi, ebx, 300
    lea rax, [acc_err]
    add rdi, rax
    mov rsi, r13
    mov ecx, 298
.le: mov al, [rsi]
    mov [rdi], al
    test al, al
    jz .le1
    inc rsi
    inc rdi
    dec ecx
    jnz .le
    mov byte [rdi], 0
.le1: lea rsi, [n_accerr]
    mov rdx, r13
    mov edi, 1
    call set_note
    jmp .o
.l1: mov dword [acc_st + rbx * 4], 2
    mov eax, ebx
    lea rcx, [fl]
    call sbp
    push rdi
    call sb_clr
    mov rdi, [rsp]
    mov rsi, r14
    mov rdx, r15
    call sb_add
    pop rdi
    mov rax, [rdi]              ; le cartelle speciali (fold_special legge im_out)
    mov [im_out], rax
    mov rax, [rdi + 8]
    mov [im_out + 8], rax
    mov eax, ebx
    call ac_ptr
    mov rdi, rax
    call fold_special
    cmp dword [cur_acc], 0
    jge .o
    mov edi, ebx                ; la prima cartella da aprire
    call first_folder
    jmp .o
.exists:
    cmp ebx, [cur_acc]
    jne .o
    mov edi, [r14]
    call got_exists
    jmp .o
.noop:
    test ebp, ebp
    jnz .err
    mov edi, [r14]
    call got_exists
    jmp .o
.select:
    test ebp, ebp
    jz .s1
    mov dword [loading], 0
    lea rdi, [list_err]
    mov rsi, r13
    call cpy300
    jmp .o
.s1: mov eax, [r14]
    mov [exists], eax
    mov eax, [r14 + 4]
    mov [uidv], eax
    mov eax, [exists]
    test eax, eax
    jnz .s2
    mov dword [loading], 0
    jmp .o
.s2: mov esi, eax
    lea edi, [rax - 49]
    cmp edi, 1
    jge .s3
    mov edi, 1
.s3: mov edx, 1
    call req_hdrs
    jmp .o
.hdrs:
    mov dword [loading], 0
    test ebp, ebp
    jnz .err
    mov rdi, r14
    mov rsi, r15
    mov edx, [hdr_kind]
    call add_entries
    call maybe_more
    jmp .o
.search:
    mov dword [loading], 0
    test ebp, ebp
    jnz .err
    mov rdi, r14
    mov rsi, r15
    mov edx, 1
    call add_entries
    mov dword [in_search], 1
    mov eax, [idx_sb + 8]
    shr eax, 2
    call u2s
    mov rdx, rax
    lea rsi, [n_found]
    xor edi, edi
    call set_note
    jmp .o
.body:
    mov ecx, [r12 + 8]
    cmp ecx, [g_body]
    jne .o
    test ebp, ebp
    jz .b1
    mov dword [body_st], 3
    lea rdi, [body_err]
    mov rsi, r13
    call cpy300
    jmp .o
.b1: lea rdi, [mv_sb]
    call sb_clr
    lea rdi, [mv_sb]
    mov rsi, r14
    mov rdx, r15
    call sb_add
    call msg_prepare
    jmp .o
.flag:
    test ebp, ebp
    jnz .err
    jmp .o
.trash:
    test ebp, ebp
    jz .o
    lea rsi, [n_err]
    mov rdx, r13
    mov edi, 1
    call set_note
    call reopen
    jmp .o
.send:
    cmp ebp, 1
    je .sf
    cmp ebp, 2
    je .s2b
    lea rdi, [dr_path]          ; inviato: la bozza non serve piu'
    SYS 87
    lea rsi, [n_sent]
    xor edx, edx
    xor edi, edi
    call set_note
    jmp .o
.s2b: lea rdi, [dr_path]
    SYS 87
    lea rsi, [n_sent2]
    mov rdx, r13
    mov edi, 1
    call set_note
    jmp .o
.sf: lea rdi, [tmpb]
    lea rsi, [n_sendf]
    call cpy
    mov rsi, r13
    call cpy
    lea rsi, [n_draft]
    call cpy
    lea rsi, [dr_path]
    call cpy
    lea rsi, [n_paren]
    call cpy
    lea rsi, [tmpb]
    xor edx, edx
    mov edi, 1
    call set_note
    jmp .o
.err:
    lea rsi, [n_err]
    mov rdx, r13
    mov edi, 1
    call set_note
.o: pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

cpy300:                         ; rdi = destinazione (300), rsi = stringa C
    mov ecx, 298
.l: mov al, [rsi]
    mov [rdi], al
    test al, al
    jz .r
    inc rsi
    inc rdi
    dec ecx
    jnz .l
    mov byte [rdi], 0
.r: ret

; req_hdrs: edi = da, esi = a, edx = tipo (1 sostituisce, 2 piu' vecchi in coda, 3 nuovi in testa)
req_hdrs:
    sub rsp, 8
    mov [hdr_kind], edx
    mov dword [loading], 1
    mov [rsp], edi
    mov [rsp + 4], esi
    mov edi, [cur_acc]
    mov esi, Q_HDRS
    mov edx, [g_view]
    mov rcx, rsp
    mov r8d, 8
    call rq
    add rsp, 8
    ret

; got_exists: edi = messaggi nella cartella secondo il server
got_exists:
    cmp dword [in_search], 0
    jne .r
    cmp dword [loading], 0
    jne .r
    mov eax, [exists]
    cmp edi, eax
    je .r
    jb reopen
    mov ecx, edi
    sub ecx, eax                ; quanti nuovi
    push rcx
    lea esi, [rdi]
    lea edi, [rax + 1]
    mov [exists], esi
    mov edx, 3
    call req_hdrs
    pop rax
    call u2s
    mov rdx, rax
    lea rsi, [n_new]
    xor edi, edi
    jmp set_note
.r: ret

; add_entries: rdi = record (in ordine crescente), rsi = byte, edx = tipo
add_entries:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    cmp r13d, 1
    jne .keep
    lea rdi, [ent_sb]
    call sb_clr
    lea rdi, [idx_sb]
    call sb_clr
    mov dword [sel], -1
    mov dword [list_top], 0
.keep:
    mov r14, [ent_sb + 8]       ; primo nuovo record
    lea rdi, [ent_sb]
    mov rsi, rbx
    mov rdx, r12
    call sb_add
    ; quanti
    xor r15d, r15d
    mov rax, r14
.c: cmp rax, [ent_sb + 8]
    jae .cd
    mov rcx, [ent_sb]
    mov ecx, [rcx + rax]
    test ecx, ecx
    jz .cd
    add rax, rcx
    inc r15d
    jmp .c
.cd: test r15d, r15d
    jz .o
    cmp r13d, 3
    jne .tail
    ; nuovi in testa: spazio davanti
    mov rcx, [idx_sb + 8]
    lea rax, [rcx + r15 * 4]
    cmp rax, [idx_sb + 16]
    ja .o
    mov rsi, [idx_sb]
    lea rsi, [rsi + rcx - 1]
    lea rdi, [rsi + r15 * 4]
    std
    rep movsb
    cld
    mov rax, [idx_sb]           ; offset dal piu' nuovo
    lea rdi, [rax + r15 * 4 - 4]
    shl r15, 2
    add [idx_sb + 8], r15
    shr r15, 2
    mov rax, r14
.h: cmp rax, [ent_sb + 8]
    jae .hd
    mov [rdi], eax
    sub rdi, 4
    mov rcx, [ent_sb]
    mov ecx, [rcx + rax]
    test ecx, ecx
    jz .hd
    add rax, rcx
    jmp .h
.hd: cmp dword [sel], 0
    jl .h2
    add [sel], r15d
.h2: cmp dword [list_top], 0
    je .o
    add [list_top], r15d
    jmp .o
.tail:                          ; in coda, dal piu' nuovo
    mov rcx, [idx_sb + 8]
    lea rax, [rcx + r15 * 4]
    cmp rax, [idx_sb + 16]
    ja .o
    mov rdi, [idx_sb]
    add rdi, rax
    sub rdi, 4
    mov [idx_sb + 8], rax
    mov rax, r14
.t: cmp rax, [ent_sb + 8]
    jae .o
    mov [rdi], eax
    sub rdi, 4
    mov rcx, [ent_sb]
    mov ecx, [rcx + rax]
    test ecx, ecx
    jz .o
    add rax, rcx
    jmp .t
.o: pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

ent_n:                          ; -> eax messaggi caricati
    mov rax, [idx_sb + 8]
    shr rax, 2
    ret

ent_at:                         ; eax = indice -> rax = record
    mov rcx, [idx_sb]
    mov eax, [rcx + rax * 4]
    add rax, [ent_sb]
    ret

; maybe_more: vicino alla fine dell'elenco carica i 100 precedenti
maybe_more:
    cmp dword [loading], 0
    jne .r
    cmp dword [in_search], 0
    jne .r
    cmp dword [cur_acc], 0
    jl .r
    call ent_n
    test eax, eax
    jz .r
    mov r8d, eax                ; (rows_vis non tocca r8)
    call rows_vis
    add eax, [list_top]
    add eax, 5
    cmp eax, r8d
    jb .r
    lea eax, [r8 - 1]
    call ent_at
    mov esi, [rax + ER_SEQ]
    cmp esi, 1
    jbe .r
    dec esi
    lea edi, [rsi - 99]
    cmp edi, 1
    jge .q
    mov edi, 1
.q: mov edx, 2
    jmp req_hdrs
.r: ret

rows_vis:                       ; -> eax righe visibili nell'elenco
    mov eax, [lh]
    xor edx, edx
    mov ecx, ROW_H
    div ecx
    test eax, eax
    jnz .r
    inc eax
.r: ret

; first_folder: edi = conto -> apre want_fold, o INBOX, o la prima selezionabile
first_folder:
    push rbx
    push r12
    push r13
    mov ebx, edi
    mov eax, ebx
    lea rcx, [fl]
    call sbp
    mov r12, [rdi]
    mov r13, r12
    add r13, [rdi + 8]
    mov rsi, [want_fold]
    test rsi, rsi
    jnz .open
    mov rax, r12
.f: cmp rax, r13
    jae .any
    test dword [rax + FR_FLAGS], FF_INBOX
    jnz .hit
    mov ecx, [rax + FR_LEN]
    add rax, rcx
    jmp .f
.any: mov rax, r12
.a: cmp rax, r13
    jae .def
    test dword [rax + FR_FLAGS], FF_NOSEL
    jz .hit
    mov ecx, [rax + FR_LEN]
    add rax, rcx
    jmp .a
.def: lea rsi, [s_inbox]
    jmp .open
.hit: lea rsi, [rax + FR_STR]
.open:
    mov edi, ebx
    call open_folder
    pop r13
    pop r12
    pop rbx
    ret

; open_folder: edi = conto, rsi = nome IMAP
open_folder:
    push rbx
    mov [cur_acc], edi
    lea rdi, [cur_fold]
    call cpy
    inc dword [g_view]
    mov dword [in_search], 0
    mov byte [srch], 0
    mov dword [focus], 0
    lea rdi, [ent_sb]
    call sb_clr
    lea rdi, [idx_sb]
    call sb_clr
    mov dword [sel], -1
    mov dword [list_top], 0
    mov dword [body_st], 0
    inc dword [g_body]
    mov dword [exists], 0
    mov dword [loading], 1
    mov byte [list_err], 0
    mov byte [dirty], 1
    lea rdi, [cur_fold]
    call cstr_len
    lea r8, [rax + 1]
    mov edi, [cur_acc]
    mov esi, Q_SELECT
    mov edx, [g_view]
    lea rcx, [cur_fold]
    call rq
    pop rbx
    ret

reopen:                         ; la cartella aperta da capo
    cmp dword [cur_acc], 0
    jl .r
    mov edi, [cur_acc]
    lea rsi, [tmpb]
    push rdi
    lea rdi, [tmpb]
    lea rsi, [cur_fold]
    call cpy
    pop rdi
    lea rsi, [tmpb]
    jmp open_folder
.r: ret

; open_msg: eax = indice nell'elenco
open_msg:
    push rbx
    push r12
    mov ebx, eax
    call geom
    call ent_n
    cmp ebx, eax
    jae .o
    mov [sel], ebx
    ; visibile
    cmp ebx, [list_top]
    jae .v1
    mov [list_top], ebx
.v1: call rows_vis
    mov ecx, [list_top]
    add ecx, eax
    cmp ebx, ecx
    jb .v2
    mov ecx, ebx
    sub ecx, eax
    inc ecx
    mov [list_top], ecx
.v2: mov eax, ebx
    call ent_at
    mov r12, rax
    mov eax, [r12 + ER_UID]
    mov [msg_uid], eax
    inc dword [g_body]
    mov dword [body_st], 1
    mov dword [remote_ok], 0
    mov dword [msg_scroll], 0
    mov byte [dirty], 1
    mov edi, [cur_acc]
    mov esi, Q_BODY
    mov edx, [g_body]
    lea rcx, [msg_uid]
    mov r8d, 4
    call rq
    test dword [r12 + ER_FLAGS], MF_SEEN
    jnz .m
    or dword [r12 + ER_FLAGS], MF_SEEN
    mov edi, [r12 + ER_UID]
    mov esi, 1
    call req_flag
.m: call maybe_more
.o: pop r12
    pop rbx
    ret

; req_flag: edi = uid, esi = 1 aggiunge / 0 toglie \Seen
req_flag:
    sub rsp, 24
    mov [rsp], edi
    mov [rsp + 4], esi
    lea rdi, [rsp + 8]
    lea rsi, [s_seen]
    call cpy
    mov edi, [cur_acc]
    mov esi, Q_FLAG
    xor edx, edx
    mov rcx, rsp
    mov r8d, 14
    call rq
    add rsp, 24
    ret

; ============================================================================
;  Il messaggio
; ============================================================================
msg_prepare:
    push rbx
    mov rdi, [mv_sb]
    mov rsi, [mv_sb + 8]
    call mp_parse
    lea rbx, [hdr_tab]
.h: mov rdi, [rbx + 8]
    test rdi, rdi
    jz .r
    call sb_clr
    mov rdi, [rbx]
    mov rsi, [rbx + 8]
    call hdr_get
    mov rdi, [rbx + 8]
    call sb_z
    add rbx, 16
    jmp .h
.r: lea rdi, [mv_html]
    call sb_clr
    lea rdi, [mv_html]
    call mp_render
    lea rdi, [mv_html]
    call sb_z
    xor ebx, ebx
.a: cmp ebx, [mp_att_n]
    jae .ad
    cmp ebx, 64
    jae .ad
    mov edi, ebx
    call att_size
    mov [att_sz + rbx * 8], rax
    inc ebx
    jmp .a
.ad: mov dword [body_st], 2
    mov dword [lay_w], 0        ; si impagina al disegno, con la larghezza giusta
    mov dword [msg_scroll], 0
    pop rbx
    ret
section .rodata
hdr_tab: dq h_subj_n, h_subj, h_from_n, h_from, h_to_n, h_to, h_cc_n, h_cc, h_date_n, h_date, 0, 0
h_subj_n: db "subject", 0
h_from_n: db "from", 0
h_to_n:   db "to", 0
h_cc_n:   db "cc", 0
h_date_n: db "date", 0
section .text

; msg_render: edi = larghezza -> impagina l'HTML del messaggio (senza script; rete solo se permessa)
msg_render:
    push rbx
    push r12
    mov ebx, edi
    mov [lay_w], edi
    mov dword [blk_remote], 0
    lea rdi, [p_tmp]
    call sb_clr
    lea rdi, [p_tmp]
    mov rsi, [mv_html]
    mov rdx, [mv_html + 8]
    call sb_add
    lea rdi, [p_tmp]
    call sb_z
    call page_reset
    call css_reset
    call img_reset
    mov [view_w], ebx
    lea rdi, [cur_url]
    lea rsi, [s_aboutm]
    call copy_cstr
    mov rsi, [p_tmp]
    mov rdx, [p_tmp + 8]
    xor edi, edi
    call html_parse
    mov r12, rax
    mov rdi, rax
    call css_collect
    mov rdi, r12
    mov esi, ebx
    call page_layout_sh
    mov [msg_items], rax
    mov eax, [page_h]
    mov [msg_h], eax
    mov eax, [page_bg]
    mov [msg_bg], eax
    pop r12
    pop rbx
    ret

; pw_fetch: rdi = indirizzo -> CF = 0: rax, rdx (0 = niente); CF = 1: rete normale
pw_fetch:
    mov eax, [rdi]
    or eax, 0x20202020
    cmp eax, 'cid:'
    je mp_cid
    cmp eax, 'data'
    je .net
    cmp eax, 'http'
    jne .no
    cmp dword [remote_ok], 0
    jne .net
    mov dword [blk_remote], 1
.no: xor eax, eax
    xor edx, edx
    clc
    ret
.net:
    stc
    ret

; ============================================================================
;  Eventi di Wayland (chiamato da handle in ui.asm): eax != 0 se gestito
; ============================================================================
pw_event:
    cmp edi, 13                 ; FRAME
    je .frame
    cmp edi, 9                  ; TOP
    je .top
    cmp edi, 11                 ; KEYBOARD
    je .kbd
    cmp edi, 10                 ; POINTER
    je .ptr
    cmp edi, 8                  ; XDG configure: ui.asm risponde, qui si ridisegna
    jne .no
    mov byte [dirty], 1
.no: xor eax, eax
    ret
.frame:
    mov byte [waiting], 0
    jmp .yes
.top:
    cmp esi, 1
    jne .tc
    mov byte [running], 0
    jmp .yes
.tc: test esi, esi
    jnz .yes
    mov eax, [rdx]
    mov ecx, [rdx + 4]
    test eax, eax
    jle .yes
    test ecx, ecx
    jle .yes
    cmp eax, 560
    jge .w1
    mov eax, 560
.w1: cmp ecx, 360
    jge .h1
    mov ecx, 360
.h1: cmp eax, [win_w]
    jne .ns
    cmp ecx, [win_h]
    je .yes
.ns: mov [win_w], eax
    mov [win_h], ecx
    call make_buffer
    mov byte [dirty], 1
    jmp .yes
.kbd:
    cmp esi, 3
    jne .no
    mov edi, [rdx + 8]
    cmp dword [rdx + 12], 0
    jne .down
    cmp edi, [rep_key]
    jne .yes
    mov dword [rep_key], 0
    jmp .yes
.down:
    mov dword [rep_key], 0
    cmp edi, 29                 ; i modificatori non si ripetono
    je .kd
    cmp edi, 97
    je .kd
    cmp edi, 42
    je .kd
    cmp edi, 54
    je .kd
    cmp edi, 56
    je .kd
    cmp edi, 100
    je .kd
    cmp edi, 125
    je .kd
    cmp edi, K_ENTER
    je .kd
    cmp edi, K_ESC
    je .kd
    mov [rep_key], edi
    push rdi
    call now_ms
    add rax, 500
    mov [rep_at], rax
    pop rdi
.kd: call key_down
    jmp .yes
.ptr:
    cmp esi, 0
    je .penter
    cmp esi, 2
    je .pmove
    cmp esi, 3
    je .pbtn
    cmp esi, 4
    je .paxis
    jmp .yes
.penter:
    mov eax, [rdx + 8]
    sar eax, 8
    mov [px], eax
    mov eax, [rdx + 12]
    sar eax, 8
    mov [py], eax
    jmp .yes
.pmove:
    mov eax, [rdx + 4]
    sar eax, 8
    mov [px], eax
    mov eax, [rdx + 8]
    sar eax, 8
    mov [py], eax
    jmp .yes
.pbtn:
    cmp dword [rdx + 8], 272
    jne .yes
    cmp dword [rdx + 12], 0
    je .yes
    mov edi, [px]
    mov esi, [py]
    call click
    jmp .yes
.paxis:
    cmp dword [rdx + 4], 0
    jne .yes
    mov eax, [rdx + 8]
    cdq
    mov ecx, 2560
    idiv ecx
    test eax, eax
    jnz .ax
    mov eax, 1
    cmp dword [rdx + 8], 0
    jg .ax
    mov eax, -1
.ax: mov edi, eax
    call wheel
.yes:
    mov eax, 1
    ret

; ============================================================================
;  Mouse
; ============================================================================
; hz_add: edi = x, esi = y, edx = larghezza, ecx = altezza, r8d = azione, r9d = argomento
hz_add:
    mov eax, [hz_n]
    cmp eax, HZ_MAX
    jae .r
    imul eax, eax, 24
    lea r10, [hz]
    add rax, r10
    mov [rax], edi
    mov [rax + 4], esi
    add edx, edi
    mov [rax + 8], edx
    add ecx, esi
    mov [rax + 12], ecx
    mov [rax + 16], r8d
    mov [rax + 20], r9d
    inc dword [hz_n]
.r: ret

; hz_find: edi = x, esi = y -> eax = azione (0 nessuna), edx = argomento
hz_find:
    mov ecx, [hz_n]
.l: test ecx, ecx
    jz .no
    dec ecx
    imul eax, ecx, 24
    lea r8, [hz]
    add r8, rax
    cmp edi, [r8]
    jl .l
    cmp edi, [r8 + 8]
    jge .l
    cmp esi, [r8 + 4]
    jl .l
    cmp esi, [r8 + 12]
    jge .l
    mov eax, [r8 + 16]
    mov edx, [r8 + 20]
    ret
.no: xor eax, eax
    ret

click:
    push rbx
    push r12
    mov ebx, edi
    mov r12d, esi
    mov byte [dirty], 1
    call hz_find
    test eax, eax
    jz .area
    cmp eax, A_SEARCH
    je .act
    cmp eax, A_FIELD
    je .act
    mov dword [focus], 0
.act:
    mov edi, eax
    mov esi, edx
    call action
    jmp .o
.area:
    mov dword [focus], 0
    cmp dword [dlg_on], 0
    jne .o
    cmp dword [cfm_on], 0
    jne .o
    ; l'elenco
    cmp ebx, [lx0]
    jl .o
    mov eax, [ly0]
    cmp r12d, eax
    jl .o
    add eax, [lh]
    cmp r12d, eax
    jge .body
    mov eax, r12d
    sub eax, [ly0]
    xor edx, edx
    mov ecx, ROW_H
    div ecx
    add eax, [list_top]
    call open_msg
    jmp .o
.body:                          ; un collegamento nel messaggio
    cmp dword [body_st], 2
    jne .o
    mov eax, [by0]
    cmp r12d, eax
    jl .o
    add eax, [bhh]
    cmp r12d, eax
    jge .o
    mov edi, ebx
    sub edi, [bx0]
    js .o
    cmp edi, [bw]
    jge .o
    mov esi, r12d
    sub esi, [by0]
    add esi, [msg_scroll]
    mov rax, [msg_items]
    mov [items], rax
    call link_at
    test rax, rax
    jz .o
    mov rdi, rax
    lea rsi, [s_href]
    call get_attr
    test rax, rax
    jz .o
    cmp rdx, 1000
    jae .o
    lea rdi, [tmpb]             ; stringa C
    mov rsi, rax
    mov rcx, rdx
    rep movsb
    mov byte [rdi], 0
    lea rdi, [tmpb]
    mov rdx, 7
    lea rsi, [s_mailto]
    call ci_starts
    test eax, eax
    jz .web
    lea rdi, [tmpb]
    call compose_mailto
    jmp .o
.web:
    mov eax, [tmpb]
    or eax, 0x20202020
    cmp eax, 'http'
    jne .o
    lea rdi, [tmpb]
    call open_web
.o: pop r12
    pop rbx
    ret

; open_web: rdi = indirizzo -> girino in un processo nuovo
open_web:
    push rbx
    sub rsp, 32
    mov rbx, rdi
    SYS 57
    test eax, eax
    jnz .o
    lea rax, [s_girino]
    mov [rsp], rax
    mov [rsp + 8], rbx
    mov qword [rsp + 16], 0
    lea rdi, [s_selfexe]
    mov rsi, rsp
    mov rdx, [pu_envp]
    SYS 59
    mov edi, 127
    SYS 231
.o: add rsp, 32
    pop rbx
    ret

wheel:                          ; edi = scatti (positivi = giu')
    mov byte [dirty], 1
    cmp dword [dlg_on], 0
    jne .r
    mov eax, [px]
    cmp eax, [lx0]
    jl .r
    mov eax, [py]
    mov ecx, [ly0]
    add ecx, [lh]
    cmp eax, ecx
    jge .msg
    imul edi, edi, 3
    add edi, [list_top]
    call ent_n
    mov ecx, eax
    sub ecx, 1
    cmp edi, ecx
    jle .l1
    mov edi, ecx
.l1: test edi, edi
    jns .l2
    xor edi, edi
.l2: mov [list_top], edi
    jmp maybe_more
.msg:
    imul edi, edi, 48
    jmp msg_scroll_by
.r: ret

msg_scroll_by:                  ; edi = pixel
    add edi, [msg_scroll]
    mov eax, [msg_h]
    sub eax, [bhh]
    jns .m
    xor eax, eax
.m: cmp edi, eax
    jle .a
    mov edi, eax
.a: test edi, edi
    jns .b
    xor edi, edi
.b: mov [msg_scroll], edi
    mov byte [dirty], 1
    ret

; action: edi = azione, esi = argomento
action:
    push rbx
    mov ebx, esi
    cmp edi, A_COMPOSE
    je .compose
    cmp edi, A_REPLY
    je .reply
    cmp edi, A_REPLYALL
    je .replyall
    cmp edi, A_FWD
    je .fwd
    cmp edi, A_DEL
    je .del
    cmp edi, A_READ
    je .read
    cmp edi, A_REFRESH
    je .refresh
    cmp edi, A_SEARCH
    je .search
    cmp edi, A_ACCOUNTS
    je .accounts
    cmp edi, A_FOLDER
    je .folder
    cmp edi, A_ATT
    je .att
    cmp edi, A_REMOTE
    je .remote
    cmp edi, A_ACCHDR
    je .acchdr
    cmp edi, A_ADDACC
    je .addacc
    cmp edi, A_FIELD
    je .field
    cmp edi, A_DSAVE
    je .dsave
    cmp edi, A_DCANCEL
    je .dcancel
    cmp edi, A_DNEW
    je .addacc
    cmp edi, A_DDEL
    je .ddel
    cmp edi, A_SEND
    je .send
    cmp edi, A_EDIT
    je .edit
    cmp edi, A_DISCARD
    je .discard
    jmp .o
.compose:
    xor edi, edi
    call compose
    jmp .o
.reply:
    mov edi, 1
    call compose
    jmp .o
.replyall:
    mov edi, 2
    call compose
    jmp .o
.fwd:
    mov edi, 3
    call compose
    jmp .o
.del:
    call del_msg
    jmp .o
.read:
    call toggle_read
    jmp .o
.refresh:
    call refresh
    jmp .o
.search:
    mov dword [focus], 1
    jmp .o
.accounts:
    mov edi, [cur_acc]
    test edi, edi
    jns .ac1
    xor edi, edi
.ac1: call dlg_open
    jmp .o
.acchdr:
    mov edi, ebx
    call dlg_open
    jmp .o
.addacc:
    mov edi, [acc_n]
    call dlg_open
    jmp .o
.folder:
    mov edi, ebx
    shr edi, 24
    and ebx, 0xFFFFFF
    mov eax, edi
    push rdi
    lea rcx, [fl]
    call sbp
    mov rsi, [rdi]
    pop rdi
    lea rsi, [rsi + rbx + FR_STR]
    call open_folder
    jmp .o
.att:
    mov edi, ebx
    xor esi, esi
    call att_save
    test eax, eax
    jnz .attf
    lea rsi, [n_saved_a]
    lea rdx, [pathbuf]
    xor edi, edi
    call set_note
    jmp .o
.attf:
    lea rsi, [n_savefail]
    xor edx, edx
    mov edi, 1
    call set_note
    jmp .o
.remote:
    mov dword [remote_ok], 1
    lea rsi, [n_imgs]
    xor edx, edx
    xor edi, edi
    call set_note
    mov dword [lay_w], 0
    jmp .o
.field:
    call dlg_leave
    mov [dlg_foc], ebx
    jmp .o
.dsave:
    call dlg_save
    jmp .o
.dcancel:
    mov dword [dlg_on], 0
    jmp .o
.ddel:
    call dlg_delete
    jmp .o
.send:
    call send_draft
    jmp .o
.edit:
    mov dword [cfm_on], 0
    call spawn_editor
    jmp .o
.discard:
    mov dword [cfm_on], 0
    lea rdi, [dr_path]
    SYS 87
.o: mov byte [dirty], 1
    pop rbx
    ret

; del_msg: il messaggio selezionato nel cestino (o via, se si e' nel cestino)
del_msg:
    push rbx
    push r12
    push r13
    mov eax, [sel]
    test eax, eax
    js .o
    call ent_at
    mov r12, rax
    sub rsp, 1040
    mov eax, [r12 + ER_UID]
    mov [rsp], eax
    mov eax, [cur_acc]
    call ac_ptr
    mov r13, rax
    mov rsi, [r13 + AC_TRASH]
    lea rdi, [rsp + 4]
    mov byte [rdi], 0
    cmp byte [rsi], 0
    je .q
    push rsi
    lea rdi, [cur_fold]
    call seq
    pop rsi
    lea rdi, [rsp + 4]
    test eax, eax
    jnz .q
    call cpy
.q: lea rdi, [rsp + 4]
    call cstr_len
    lea r8, [rax + 5]
    lea rsi, [n_trash]
    cmp byte [rsp + 4], 0
    jne .n
    lea rsi, [n_gone]
.n: push r8
    xor edx, edx
    xor edi, edi
    call set_note
    pop r8
    mov edi, [cur_acc]
    mov esi, Q_TRASH
    xor edx, edx
    mov rcx, rsp
    call rq
    add rsp, 1040
    ; via dall'elenco: i numeri di sequenza dopo scendono di 1
    mov ebx, [r12 + ER_SEQ]
    xor ecx, ecx
.f: mov rax, [idx_sb + 8]
    shr rax, 2
    cmp ecx, eax
    jae .rm
    mov rdx, [idx_sb]
    mov eax, [rdx + rcx * 4]
    add rax, [ent_sb]
    cmp [rax + ER_SEQ], ebx
    jbe .f1
    dec dword [rax + ER_SEQ]
.f1: inc ecx
    jmp .f
.rm: mov eax, [sel]
    mov rdi, [idx_sb]
    lea rdi, [rdi + rax * 4]
    lea rsi, [rdi + 4]
    mov rcx, [idx_sb + 8]
    shr rcx, 2
    sub ecx, eax
    dec ecx
    rep movsd
    sub qword [idx_sb + 8], 4
    dec dword [exists]
    mov dword [body_st], 0
    inc dword [g_body]
    call ent_n
    mov ecx, [sel]
    cmp ecx, eax
    jb .open
    lea ecx, [rax - 1]
.open:
    mov dword [sel], -1
    test ecx, ecx
    js .o
    mov eax, ecx
    call open_msg
.o: pop r13
    pop r12
    pop rbx
    ret

toggle_read:
    mov eax, [sel]
    test eax, eax
    js .r
    call ent_at
    xor dword [rax + ER_FLAGS], MF_SEEN
    mov esi, [rax + ER_FLAGS]
    and esi, MF_SEEN
    mov edi, [rax + ER_UID]
    jmp req_flag
.r: ret

refresh:
    cmp dword [acc_n], 0
    je .r
    cmp dword [cur_acc], 0
    jl .all
    mov eax, [cur_acc]
    cmp dword [acc_st + rax * 4], 2
    jne .all
    mov edi, [cur_acc]
    mov esi, Q_NOOP
    mov edx, [g_view]
    xor ecx, ecx
    xor r8d, r8d
    jmp rq
.all:                           ; conti non collegati: da capo
    push rbx
    xor ebx, ebx
.l: cmp ebx, [acc_n]
    jae .o
    cmp dword [acc_st + rbx * 4], 2
    je .n
    mov edi, ebx
    call acc_restart
.n: inc ebx
    jmp .l
.o: pop rbx
.r: ret

do_search:
    cmp dword [cur_acc], 0
    jl .r
    cmp byte [srch], 0
    je .clear
    inc dword [g_view]
    mov dword [loading], 1
    mov dword [body_st], 0
    lea rdi, [srch]
    call cstr_len
    mov r8, rax
    mov edi, [cur_acc]
    mov esi, Q_SEARCH
    mov edx, [g_view]
    lea rcx, [srch]
    jmp rq
.clear:
    cmp dword [in_search], 0
    jne reopen
.r: ret

; ============================================================================
;  Tastiera
; ============================================================================
; key_down: edi = tasto
key_down:
    push rbx
    push r12
    mov ebx, edi
    mov byte [dirty], 1
    mov r12d, [mods]
    cmp dword [dlg_on], 0
    jne .dlg
    cmp dword [cfm_on], 0
    jne .cfm
    test r12d, 4
    jnz .ctrl
    cmp dword [focus], 1
    je .srch
    cmp ebx, K_UP
    je .up
    cmp ebx, K_DOWN
    je .down
    cmp ebx, K_PGDN
    je .pgdn
    cmp ebx, K_SPACE
    je .pgdn
    cmp ebx, K_PGUP
    je .pgup
    cmp ebx, K_HOME
    je .home
    cmp ebx, K_END
    je .end
    cmp ebx, K_DEL
    je .del
    cmp ebx, K_F5
    je .f5
    cmp ebx, K_ESC
    je .esc
    mov edi, ebx
    call key_cp
    cmp eax, 'm'
    je .read
    cmp eax, '/'
    je .sf
    jmp .o
.ctrl:
    cmp ebx, K_N
    je .new
    cmp ebx, K_R
    je .reply
    cmp ebx, K_L
    je .fwd
    cmp ebx, K_F
    je .sf
    cmp ebx, K_Q
    je .quit
    jmp .o
.new: xor edi, edi
    call compose
    jmp .o
.reply:
    mov edi, 1
    test r12d, 1
    jz .r1
    mov edi, 2
.r1: call compose
    jmp .o
.fwd: mov edi, 3
    call compose
    jmp .o
.sf: mov dword [focus], 1
    jmp .o
.quit:
    mov byte [running], 0
    jmp .o
.read:
    call toggle_read
    jmp .o
.del:
    call del_msg
    jmp .o
.f5: call refresh
    jmp .o
.esc:
    cmp dword [in_search], 0
    je .o
    mov byte [srch], 0
    call reopen
    jmp .o
.up: mov eax, [sel]
    test eax, eax
    jle .up0
    dec eax
    call open_msg
    jmp .o
.up0: xor eax, eax
    call open_msg
    jmp .o
.down:
    mov eax, [sel]
    inc eax
    call open_msg
    jmp .o
.pgdn:
    mov edi, [bhh]
    sub edi, 40
    call msg_scroll_by
    jmp .o
.pgup:
    mov edi, 40
    sub edi, [bhh]
    call msg_scroll_by
    jmp .o
.home:
    mov dword [msg_scroll], 0
    jmp .o
.end:
    mov edi, 0x3FFFFFFF
    call msg_scroll_by
    jmp .o
.srch:
    cmp ebx, K_ENTER
    je .sgo
    cmp ebx, K_ESC
    je .sesc
    cmp ebx, K_TAB
    je .sesc
    lea rdi, [srch]
    mov esi, ebx
    call ed_key
    jmp .o
.sgo: mov dword [focus], 0
    call do_search
    jmp .o
.sesc:
    mov dword [focus], 0
    cmp ebx, K_ESC
    jne .o
    mov byte [srch], 0
    cmp dword [in_search], 0
    je .o
    call reopen
    jmp .o
.dlg:
    cmp ebx, K_ESC
    je .dclose
    cmp ebx, K_ENTER
    je .dsave
    cmp ebx, K_TAB
    je .dtab
    test r12d, 4
    jz .dk
    cmp ebx, 31                 ; Ctrl-S
    je .dsave
    jmp .o
.dk: mov eax, [dlg_foc]
    shl eax, 8
    lea rdi, [dlg_f]
    add rdi, rax
    mov esi, ebx
    call ed_key
    jmp .o
.dclose:
    cmp dword [acc_n], 0
    je .o
    mov dword [dlg_on], 0
    jmp .o
.dsave:
    call dlg_save
    jmp .o
.dtab:
    call dlg_leave
    mov eax, [dlg_foc]
    test r12d, 1
    jnz .dprev
    inc eax
    cmp eax, FLD_N
    jb .dt
    xor eax, eax
    jmp .dt
.dprev:
    dec eax
    jns .dt
    mov eax, FLD_N - 1
.dt: mov [dlg_foc], eax
    jmp .o
.cfm:
    cmp ebx, K_ENTER
    je .csend
    cmp ebx, K_ESC
    jne .o
    mov dword [cfm_on], 0
    lea rsi, [n_draft + 2]      ; "la bozza resta in ..."
    lea rdx, [dr_path]
    xor edi, edi
    call set_note
    jmp .o
.csend:
    call send_draft
.o: pop r12
    pop rbx
    ret

; ed_key: rdi = campo (FLD_SZ), esi = tasto -> modifica il testo
ed_key:
    push rbx
    push r12
    mov rbx, rdi
    mov r12d, esi
    call cstr_len
    cmp r12d, K_BS
    jne .ch
    test rax, rax
    jz .o
.bs: dec rax                    ; via un carattere UTF-8 intero
    jz .z
    mov cl, [rbx + rax]
    and cl, 0xC0
    cmp cl, 0x80
    je .bs
.z: mov byte [rbx + rax], 0
    jmp .o
.ch: push rax
    mov edi, r12d
    call key_cp
    pop rcx
    cmp eax, 32
    jb .o
    cmp eax, 127
    je .o
    cmp rcx, FLD_SZ - 5
    jae .o
    lea rdi, [rbx + rcx]
    cmp eax, 0x80
    jae .u2
    mov [rdi], al
    mov byte [rdi + 1], 0
    jmp .o
.u2: cmp eax, 0x800
    jae .u3
    mov edx, eax
    shr edx, 6
    or dl, 0xC0
    mov [rdi], dl
    and al, 0x3F
    or al, 0x80
    mov [rdi + 1], al
    mov byte [rdi + 2], 0
    jmp .o
.u3: cmp eax, 0x10000
    jae .o
    mov edx, eax
    shr edx, 12
    or dl, 0xE0
    mov [rdi], dl
    mov edx, eax
    shr edx, 6
    and dl, 0x3F
    or dl, 0x80
    mov [rdi + 1], dl
    and al, 0x3F
    or al, 0x80
    mov [rdi + 2], al
    mov byte [rdi + 3], 0
.o: pop r12
    pop rbx
    ret

; ============================================================================
;  Conti: la finestra di impostazione
; ============================================================================
fld:                            ; eax = campo -> rdi = testo
    shl eax, 8
    lea rdi, [dlg_f]
    add rdi, rax
    ret

; dlg_open: edi = conto (acc_n = nuovo)
dlg_open:
    push rbx
    push r12
    mov [dlg_idx], edi
    mov dword [dlg_on], 1
    mov dword [dlg_foc], 0
    mov qword [dlg_err], 0
    mov dword [focus], 0
    cmp edi, [acc_n]
    jb .ex
    xor ebx, ebx
.c: mov eax, ebx
    call fld
    mov byte [rdi], 0
    inc ebx
    cmp ebx, FLD_N
    jb .c
    jmp .o
.ex: mov eax, edi
    call ac_ptr
    mov r12, rax
    xor ebx, ebx
.f: mov eax, ebx
    call fld
    lea rax, [f_acoff]
    mov eax, [rax + rbx * 4]
    lea rcx, [f_isnum]
    cmp byte [rcx + rbx], 0
    jne .num
    mov rsi, [r12 + rax]
    call cpy
    jmp .n
.num: push rdi
    mov eax, [r12 + rax]
    call u2s
    pop rdi
    mov rsi, rax
    call cpy
.n: inc ebx
    cmp ebx, FLD_N
    jb .f
    ; utente uguale all'indirizzo: si mostra vuoto
    mov eax, 3
    call fld
    push rdi
    xor eax, eax
    call fld
    mov rsi, rdi
    pop rdi
    push rdi
    call seq
    pop rdi
    test eax, eax
    jz .o
    mov byte [rdi], 0
.o: pop r12
    pop rbx
    ret

; dlg_leave: uscendo dall'indirizzo, i server del provider (se vuoti)
dlg_leave:
    cmp dword [dlg_foc], 0
    jne .r
    jmp dlg_fill
.r: ret

dlg_fill:
    push rbx
    lea rbx, [dlg_ac]
    mov eax, 4
    call fld
    cmp byte [rdi], 0
    je .go
    mov eax, 6
    call fld
    cmp byte [rdi], 0
    jne .o
.go: xor eax, eax
    call fld
    mov [rbx + AC_ADDR], rdi
    mov eax, 4
    call fld
    mov [rbx + AC_IHOST], rdi
    mov eax, 6
    call fld
    mov [rbx + AC_SHOST], rdi
    mov dword [rbx + AC_IPORT], 993
    mov dword [rbx + AC_SPORT], 465
    mov rdi, rbx
    call prov_fill
    mov eax, 5
    call fld
    push rdi
    mov eax, [rbx + AC_IPORT]
    call u2s
    pop rdi
    mov rsi, rax
    call cpy
    mov eax, 7
    call fld
    push rdi
    mov eax, [rbx + AC_SPORT]
    call u2s
    pop rdi
    mov rsi, rax
    call cpy
.o: pop rbx
    ret

dlg_save:
    push rbx
    push r12
    push r13
    xor eax, eax                ; un '@' e qualcosa dopo
    call fld
.at: mov al, [rdi]
    test al, al
    jz .badaddr
    inc rdi
    cmp al, '@'
    jne .at
    cmp byte [rdi], 0
    je .badaddr
    mov eax, 2
    call fld
    cmp byte [rdi], 0
    je .nopass
    call dlg_fill
    mov ebx, [dlg_idx]
    cmp ebx, [acc_n]
    jb .have
    cmp ebx, ACC_MAX
    jae .max
    mov eax, ebx
    call ac_init
    inc dword [acc_n]
.have:
    mov eax, ebx
    call ac_ptr
    mov r12, rax
    xor r13d, r13d
.f: mov eax, r13d
    call fld
    lea rax, [f_acoff]
    mov eax, [rax + r13 * 4]
    lea rcx, [f_isnum]
    cmp byte [rcx + r13], 0
    jne .num
    mov rsi, rdi
    mov rdi, [r12 + rax]
    call cpy
    jmp .n
.num: push rax
    call atoi
    pop rcx
    test eax, eax
    jnz .pn
    mov eax, 993
    cmp r13d, 5
    je .pn
    mov eax, 465
.pn: mov [r12 + rcx], eax
.n: inc r13d
    cmp r13d, FLD_N
    jb .f
    mov rdi, [r12 + AC_USER]
    cmp byte [rdi], 0
    jne .us
    mov rsi, [r12 + AC_ADDR]
    call cpy
.us: call cfg_save
    test eax, eax
    js .wfail
    mov dword [dlg_on], 0
    cmp ebx, [cur_acc]
    jne .rs
    mov dword [cur_acc], -1
.rs: mov edi, ebx
    call acc_restart
    lea rsi, [n_saved]
    xor edx, edx
    xor edi, edi
    call set_note
    jmp .o
.badaddr:
    lea rax, [e_addr]
    jmp .e
.nopass:
    lea rax, [e_pass]
    jmp .e
.max:
    lea rax, [e_max]
    jmp .e
.wfail:
    lea rax, [e_save]
.e: mov [dlg_err], rax
.o: pop r13
    pop r12
    pop rbx
    ret

dlg_delete:
    push rbx
    push r12
    mov ebx, [dlg_idx]
    cmp ebx, [acc_n]
    jae .o
    xor r12d, r12d              ; tutti i processi di servizio via
.k: cmp r12d, ACC_MAX
    jae .sh
    mov edi, r12d
    call wk_kill
    mov dword [acc_st + r12 * 4], 0
    inc r12d
    jmp .k
.sh: lea r12d, [rbx + 1]        ; i conti dopo scalano di uno
.s: cmp r12d, [acc_n]
    jae .sd
    lea edi, [r12 - 1]
    mov esi, r12d
    call ac_copy
    inc r12d
    jmp .s
.sd: dec dword [acc_n]
    call cfg_save
    mov dword [cur_acc], -1
    lea rdi, [ent_sb]
    call sb_clr
    lea rdi, [idx_sb]
    call sb_clr
    mov dword [sel], -1
    mov dword [body_st], 0
    mov dword [dlg_on], 0
    call start_all
    cmp dword [acc_n], 0
    jne .o
    xor edi, edi
    call dlg_open
.o: pop r12
    pop rbx
    ret

ac_copy:                        ; edi = destinazione, esi = sorgente
    push rbx
    push r12
    push r13
    mov eax, edi
    call ac_ptr
    mov rbx, rax
    mov eax, esi
    call ac_ptr
    mov r12, rax
    xor r13d, r13d
.f: mov rdi, [rbx + r13 * 8]
    mov rsi, [r12 + r13 * 8]
    call cpy
    inc r13d
    cmp r13d, 6
    jb .f
    mov eax, [r12 + AC_IPORT]
    mov [rbx + AC_IPORT], eax
    mov eax, [r12 + AC_SPORT]
    mov [rbx + AC_SPORT], eax
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  Scrivere: bozza, editor, conferma, invio
; ============================================================================
dsb_cs:                         ; rsi = stringa C nella bozza
    lea rdi, [dr_sb]
    jmp sb_cs
dsb_ch:                         ; esi = carattere
    lea rdi, [dr_sb]
    jmp sb_ch

; dsb_hdr: rdi = intestazione (minuscola) -> valore decodificato su una riga
dsb_hdr:
    push rbx
    push rdi
    lea rdi, [p_tmp2]
    call sb_clr
    pop rdi
    lea rsi, [p_tmp2]
    call hdr_get
    mov rbx, [p_tmp2]
    mov rcx, [p_tmp2 + 8]
    test rcx, rcx
    jz .o
.l: mov al, [rbx]
    cmp al, 13
    je .sp
    cmp al, 10
    je .sp
    cmp al, 9
    jne .w
.sp: mov al, ' '
.w: mov [rbx], al
    inc rbx
    dec rcx
    jnz .l
    lea rdi, [dr_sb]
    mov rsi, [p_tmp2]
    mov rdx, [p_tmp2 + 8]
    call sb_add
.o: pop rbx
    ret

; compose: edi = 0 nuovo, 1 risposta, 2 risposta a tutti, 3 inoltro
compose:
    push rbx
    push r12
    push r13
    mov ebx, edi
    cmp dword [acc_n], 0
    jne .a
    lea rsi, [n_noacc]
    xor edx, edx
    mov edi, 1
    call set_note
    jmp .o
.a: cmp dword [ed_pid], 0
    je .b
    lea rsi, [n_edbusy]
    xor edx, edx
    mov edi, 1
    call set_note
    jmp .o
.b: test ebx, ebx
    jz .c
    cmp dword [body_st], 2      ; serve il messaggio
    jne .o
.c: mov eax, [cur_acc]
    test eax, eax
    jns .c1
    xor eax, eax
.c1: mov [cmp_acc], eax
    lea rdi, [dr_sb]
    call sb_clr
    lea rsi, [d_head1]
    call dsb_cs
    lea rsi, [d_a]
    call dsb_cs
    test ebx, ebx
    jz .to0
    cmp ebx, 3
    je .to0
    ; destinatario: Reply-To, se no From
    lea rdi, [p_tmp2]
    call sb_clr
    lea rdi, [h_replyto]
    lea rsi, [p_tmp2]
    call hdr_get
    lea rdi, [h_replyto]
    cmp qword [p_tmp2 + 8], 0
    jne .rt
    lea rdi, [h_from_n]
.rt: mov r13, rdi
    call dsb_hdr
.to0:
    mov esi, 10
    call dsb_ch
    lea rsi, [d_cc]
    call dsb_cs
    cmp ebx, 2
    jne .cc0
    mov rdi, r13
    call cc_all
.cc0:
    mov esi, 10
    call dsb_ch
    lea rsi, [d_ccn]
    call dsb_cs
    lea rsi, [d_ogg]
    call dsb_cs
    test ebx, ebx
    jz .s0
    ; Re: / Fwd: se non c'e' gia'
    lea r12, [d_re]
    lea rsi, [p_re]
    cmp ebx, 3
    jne .s1
    lea r12, [d_fwd]
    lea rsi, [p_fwd]
.s1: push rsi
    lea rdi, [h_subj]
    mov rdi, [rdi]
    mov rdx, [h_subj + 8]
    pop rsi
    call ci_starts
    test eax, eax
    jnz .s2
    mov rsi, r12
    call dsb_cs
.s2: lea rdi, [h_subj_n]
    call dsb_hdr
.s0: mov esi, 10
    call dsb_ch
    lea rsi, [d_all]
    call dsb_cs
    cmp ebx, 3
    jne .al0
    call fwd_atts
.al0:
    mov esi, 10
    call dsb_ch
    test ebx, ebx
    jz .body
    cmp ebx, 3
    je .body
    lea rsi, [d_irt]
    call dsb_cs
    lea rdi, [h_mid]
    call dsb_hdr
    mov esi, 10
    call dsb_ch
    lea rsi, [d_refs]
    call dsb_cs
    mov r12, [dr_sb + 8]
    lea rdi, [h_refs]
    call dsb_hdr
    cmp [dr_sb + 8], r12        ; lo spazio solo se c'erano gia' riferimenti
    je .nref
    mov esi, ' '
    call dsb_ch
.nref:
    lea rdi, [h_mid]
    call dsb_hdr
    mov esi, 10
    call dsb_ch
.body:
    mov esi, 10
    call dsb_ch
    test ebx, ebx
    jz .write
    mov esi, 10
    call dsb_ch
    mov esi, 10
    call dsb_ch
    cmp ebx, 3
    je .fbody
    lea rsi, [d_il]
    call dsb_cs
    lea rdi, [h_date_n]
    call dsb_hdr
    lea rsi, [d_comma]
    call dsb_cs
    lea rdi, [h_from_n]
    call dsb_hdr
    lea rsi, [d_scritto]
    call dsb_cs
    call quote_text
    jmp .write
.fbody:
    lea rsi, [d_inol]
    call dsb_cs
    lea r12, [fwd_tab]
.fh: mov rsi, [r12]
    test rsi, rsi
    jz .fh1
    call dsb_cs
    mov rdi, [r12 + 8]
    call dsb_hdr
    mov esi, 10
    call dsb_ch
    add r12, 16
    jmp .fh
.fh1: mov esi, 10
    call dsb_ch
    lea rdi, [p_tmp2]
    call sb_clr
    lea rdi, [p_tmp2]
    call mp_text
    lea rdi, [dr_sb]
    mov rsi, [p_tmp2]
    mov rdx, [p_tmp2 + 8]
    call sb_add
.write:
    call write_draft
.o: pop r13
    pop r12
    pop rbx
    ret
section .rodata
fwd_tab: dq t_da, h_from_n, t_data, h_date_n, t_ogg, h_subj_n, t_a, h_to_n, 0
section .text

; cc_all: rdi = intestazione del destinatario principale -> in Cc gli altri (A e Cc), senza di te
cc_all:
    push rbx
    push r12
    push r13
    push r14
    ; indirizzo del destinatario principale (da non ripetere)
    push rdi
    lea rdi, [p_tmp2]
    call sb_clr
    pop rdi
    lea rsi, [p_tmp2]
    call hdr_get
    lea rdi, [tmpb]
    mov byte [rdi], 0
    lea rdi, [rcpt_sb]
    call sb_clr
    mov rdi, [p_tmp2]
    mov rsi, [p_tmp2 + 8]
    lea rdx, [rcpt_sb]
    call addr_list
    lea rdi, [rcpt_sb]
    call sb_z
    lea rdi, [tmpb]             ; il primo
    mov rsi, [rcpt_sb]
.c0: mov al, [rsi]
    cmp al, 10
    je .c1
    test al, al
    jz .c1
    mov [rdi], al
    inc rsi
    inc rdi
    jmp .c0
.c1: mov byte [rdi], 0
    ; A e Cc
    lea rdi, [p_tmp2]
    call sb_clr
    lea rdi, [h_to_n]
    lea rsi, [p_tmp2]
    call hdr_get
    lea rdi, [p_tmp2]
    mov esi, ','
    call sb_ch
    lea rdi, [h_cc_n]
    lea rsi, [p_tmp2]
    call hdr_get
    lea rdi, [rcpt_sb]
    call sb_clr
    mov rdi, [p_tmp2]
    mov rsi, [p_tmp2 + 8]
    lea rdx, [rcpt_sb]
    call addr_list
    lea rdi, [rcpt_sb]
    call sb_z
    mov eax, [cmp_acc]
    call ac_ptr
    mov r14, [rax + AC_ADDR]
    mov rbx, [rcpt_sb]
    xor r13d, r13d              ; gia' scritti
.l: cmp byte [rbx], 0
    je .o
    mov r12, rbx
.e: cmp byte [rbx], 10
    je .e1
    cmp byte [rbx], 0
    je .e1
    inc rbx
    jmp .e
.e1: mov al, [rbx]
    mov byte [rbx], 0
    push rax
    mov rdi, r12
    mov rsi, r14
    call seq_ci
    test eax, eax
    jnz .skip
    mov rdi, r12
    lea rsi, [tmpb]
    call seq_ci
    test eax, eax
    jnz .skip
    test r13d, r13d
    jz .w
    lea rsi, [d_comma]
    call dsb_cs
.w: mov rsi, r12
    call dsb_cs
    inc r13d
.skip:
    pop rax
    mov [rbx], al
    test al, al
    jz .o
    inc rbx
    jmp .l
.o: pop r14
    pop r13
    pop r12
    pop rbx
    ret

seq_ci:                         ; rdi, rsi -> eax = 1 se uguali senza badare alle maiuscole
    xor ecx, ecx
.l: movzx eax, byte [rdi + rcx]
    movzx edx, byte [rsi + rcx]
    lea r8d, [rax - 'A']
    cmp r8d, 25
    ja .a
    or eax, 0x20
.a: lea r8d, [rdx - 'A']
    cmp r8d, 25
    ja .b
    or edx, 0x20
.b: cmp eax, edx
    jne .n
    test eax, eax
    jz .y
    inc rcx
    jmp .l
.y: mov eax, 1
    ret
.n: xor eax, eax
    ret

; quote_text: il testo del messaggio, citato con "> "
quote_text:
    push rbx
    push r12
    lea rdi, [p_tmp2]
    call sb_clr
    lea rdi, [p_tmp2]
    call mp_text
    mov rbx, [p_tmp2]
    mov r12, rbx
    add r12, [p_tmp2 + 8]
.line:
    cmp rbx, r12
    jae .o
    mov esi, '>'
    call dsb_ch
    cmp byte [rbx], '>'
    je .l
    mov esi, ' '
    call dsb_ch
.l: cmp rbx, r12
    jae .o
    movzx esi, byte [rbx]
    inc rbx
    cmp esi, 13
    je .l
    push rsi
    call dsb_ch
    pop rsi
    cmp esi, 10
    je .line
    jmp .l
.o: mov esi, 10
    call dsb_ch
    pop r12
    pop rbx
    ret

; fwd_atts: gli allegati del messaggio salvati a parte, elencati nella riga Allegati
fwd_atts:
    push rbx
    push r12
    lea rdi, [tmpb]
    lea rsi, [dr_dir]
    call cpy
    lea rsi, [s_inoltro]
    call cpy
    xor ebx, ebx
    xor r12d, r12d
.l: cmp ebx, [mp_att_n]
    jae .o
    mov edi, ebx
    lea rsi, [tmpb]
    call att_save
    test eax, eax
    jnz .n
    test r12d, r12d
    jz .w
    lea rsi, [d_comma]
    call dsb_cs
.w: lea rsi, [pathbuf]
    call dsb_cs
    inc r12d
.n: inc ebx
    jmp .l
.o: pop r12
    pop rbx
    ret

; compose_mailto: rdi = "mailto:indirizzo?subject=...&body=..."
compose_mailto:
    push rbx
    push r12
    mov rbx, rdi
    cmp dword [acc_n], 0
    jne .a
    lea rsi, [n_noacc]
    xor edx, edx
    mov edi, 1
    call set_note
    jmp .o
.a: mov eax, [cur_acc]
    test eax, eax
    jns .a1
    xor eax, eax
.a1: mov [cmp_acc], eax
    lea rdi, [dr_sb]
    call sb_clr
    lea rsi, [d_head1]
    call dsb_cs
    lea rsi, [d_a]
    call dsb_cs
    add rbx, 7
    mov rdi, rbx
    mov esi, '?'
    call pct_add
    mov rbx, rdi
    mov esi, 10
    call dsb_ch
    lea rsi, [d_cc]
    call dsb_cs
    lea rsi, [p_cc]
    mov rdi, rbx
    call mt_param
    mov esi, 10
    call dsb_ch
    lea rsi, [d_ccn]
    call dsb_cs
    lea rsi, [d_ogg]
    call dsb_cs
    lea rsi, [p_subject]
    mov rdi, rbx
    call mt_param
    mov esi, 10
    call dsb_ch
    lea rsi, [d_all]
    call dsb_cs
    mov esi, 10
    call dsb_ch
    mov esi, 10
    call dsb_ch
    lea rsi, [p_body]
    mov rdi, rbx
    call mt_param
    call write_draft
.o: pop r12
    pop rbx
    ret

; mt_param: rdi = parametri ("?a=b&c=d"), rsi = "nome=" -> il valore decodificato nella bozza
mt_param:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
.l: mov al, [rbx]
    test al, al
    jz .o
    inc rbx
    cmp al, '?'
    je .t
    cmp al, '&'
    jne .l
.t: mov rdi, rbx
    push rdi
    call cstr_len
    mov rdx, rax
    pop rdi
    mov rsi, r12
    call ci_starts
    test eax, eax
    jz .l
    mov rdi, r12
    call cstr_len
    lea rdi, [rbx + rax]
    mov esi, '&'
    call pct_add
.o: pop r12
    pop rbx
    ret

; pct_add: rdi = testo, esi = carattere di fine -> decodifica %XX (e + = spazio) nella bozza, rdi alla fine
pct_add:
    push rbx
    push r12
    mov rbx, rdi
    mov r12d, esi
.l: movzx eax, byte [rbx]
    test eax, eax
    jz .o
    cmp eax, r12d
    je .o
    inc rbx
    cmp eax, '%'
    jne .c
    movzx ecx, byte [rbx]
    call .hex
    js .c
    mov edx, ecx
    movzx ecx, byte [rbx + 1]
    call .hex
    js .c
    shl edx, 4
    or edx, ecx
    mov eax, edx
    add rbx, 2
    cmp eax, 13                 ; i ritorni a capo restano a capo
    je .l
.c: mov esi, eax
    call dsb_ch
    jmp .l
.o: mov rdi, rbx
    pop r12
    pop rbx
    ret
.hex:                           ; ecx = cifra -> ecx valore (SF se non lo e')
    sub ecx, '0'
    cmp ecx, 9
    jbe .hy
    or ecx, 0x20
    sub ecx, 'a' - '0' - 10
    cmp ecx, 10
    jb .hn
    cmp ecx, 15
    ja .hn
.hy: test ecx, ecx
    ret
.hn: or ecx, -1
    ret

; write_draft: la bozza in dr_sb nel file e l'editor
write_draft:
    lea rdi, [dr_dir]
    mov esi, 0o700
    call mkdir_p
    lea rdi, [dr_path]
    lea rsi, [dr_dir]
    call cpy
    lea rsi, [s_bozza]
    call cpy
    push rdi
    SYS 39
    call u2s
    pop rdi
    mov rsi, rax
    call cpy
    lea rsi, [s_txt]
    call cpy
    lea rdi, [dr_path]
    mov rsi, [dr_sb]
    mov rdx, [dr_sb + 8]
    mov ecx, 0o600
    call file_save
    jmp spawn_editor

; spawn_editor: ninfea (o $LIBELLULA_EDITOR) sulla bozza
spawn_editor:
    push rbx
    sub rsp, 48
    call draft_stat
    mov [dr_mt], rax
    mov [dr_mt + 8], rdx
    lea rdi, [s_edenv]
    call env_get
    mov rbx, rax
    SYS 57
    test eax, eax
    js .o
    jnz .parent
    test rbx, rbx
    jz .nin
    cmp byte [rbx], 0
    je .nin
    lea rax, [s_sh]
    mov [rsp], rax
    lea rax, [s_dashc]
    mov [rsp + 8], rax
    lea rax, [s_edcmd]
    mov [rsp + 16], rax
    lea rax, [dr_path]
    mov [rsp + 24], rax
    mov qword [rsp + 32], 0
    lea rdi, [s_sh]
    jmp .ex
.nin: lea rax, [s_nin]
    mov [rsp], rax
    lea rax, [dr_path]
    mov [rsp + 8], rax
    mov qword [rsp + 16], 0
    lea rdi, [s_ninfea]
.ex: mov rsi, rsp
    mov rdx, [pu_envp]
    SYS 59
    mov edi, 127
    SYS 231
.parent:
    mov [ed_pid], eax
    lea rsi, [n_editing]
    xor edx, edx
    xor edi, edi
    call set_note
.o: add rsp, 48
    pop rbx
    ret

draft_stat:                     ; -> rax = mtime (ns), rdx = dimensione
    lea rdi, [dr_path]
    lea rsi, [stbuf]
    SYS 4
    test eax, eax
    js .z
    mov rax, [stbuf + 88]
    imul rax, rax, 1000000000
    add rax, [stbuf + 96]
    mov rdx, [stbuf + 48]
    ret
.z: xor eax, eax
    xor edx, edx
    ret

; editor_done: l'editor e' finito -> la bozza va confermata
editor_done:
    call draft_stat
    cmp rax, [dr_mt]
    jne .ch
    cmp rdx, [dr_mt + 8]
    jne .ch
    lea rsi, [n_nochange]
    xor edx, edx
    xor edi, edi
    jmp set_note
.ch:
    lea rdi, [dr_path]
    call file_load
    test rax, rax
    jz .r
    mov rdi, rax
    mov rsi, rdx
    call draft_parse
    test eax, eax
    jnz .ok
    lea rsi, [n_norcpt]
    lea rdx, [dr_path]
    mov edi, 1
    jmp set_note
.ok: mov dword [cfm_on], 1
    mov byte [dirty], 1
.r: ret

send_draft:
    push rbx
    mov dword [cfm_on], 0
    mov eax, [cmp_acc]
    call ac_ptr
    mov rbx, rax
    mov rax, [rbx + AC_ADDR]
    mov [mb_from], rax
    mov rax, [rbx + AC_NAME]
    mov [mb_name], rax
    call msg_build
    test eax, eax
    jz .b
    lea rsi, [n_sendf]
    mov rdx, [sm_errmsg]
    mov edi, 1
    call set_note
    jmp .o
.b: lea rdi, [req_sb]
    call sb_clr
    lea rdi, [req_sb]
    mov rsi, [rbx + AC_ADDR]
    call sb_cs
    lea rdi, [req_sb]
    xor esi, esi
    call sb_ch
    lea rdi, [req_sb]
    mov rsi, [rcpt_sb]
    call sb_cs
    lea rdi, [req_sb]
    xor esi, esi
    call sb_ch
    lea rdi, [req_sb]
    mov rsi, [rbx + AC_SENT]
    call sb_cs
    lea rdi, [req_sb]
    xor esi, esi
    call sb_ch
    lea rdi, [req_sb]
    mov rsi, [mb_msg]
    mov rdx, [mb_msg + 8]
    call sb_add
    mov edi, [cmp_acc]
    mov esi, Q_SEND
    xor edx, edx
    mov rcx, [req_sb]
    mov r8, [req_sb + 8]
    call rq
    lea rsi, [n_sending]
    xor edx, edx
    xor edi, edi
    call set_note
.o: pop rbx
    ret

; ============================================================================
;  Disegno
; ============================================================================
redraw:
    cmp byte [configured], 0
    je .r
    cmp byte [waiting], 0
    jne .r
    cmp byte [dirty], 0
    je .r
    mov byte [dirty], 0
    call draw_all
    mov edi, 7                  ; SURFACE frame, attach, damage, commit
    mov esi, 3
    call wl_req
    mov edi, 13
    call wl_put
    call wl_end
    mov edi, 7
    mov esi, 1
    call wl_req
    extern buffer_id
    mov edi, [buffer_id]
    call wl_put
    xor edi, edi
    call wl_put
    xor edi, edi
    call wl_put
    call wl_end
    mov edi, 7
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
    mov edi, 7
    mov esi, 6
    call wl_req
    call wl_end
    mov byte [waiting], 1
.r: ret

tnorm:                          ; testo normale: scala 1, proporzionale
    mov dword [g_scale], 1
    mov dword [g_prop], 1
    mov dword [g_fs], 0
    mov dword [g_bold], 0
    mov dword [g_color], C_TEXT
    ret

clip_all:
    mov dword [clip_x0], 0
    mov dword [clip_y0], 0
    mov eax, [win_w]
    mov [clip_x1], eax
    mov eax, [win_h]
    mov [clip_y1], eax
    ret

; clip_x: edi = x0, esi = x1 (in verticale tutta la finestra)
clip_x:
    mov [clip_x0], edi
    mov [clip_x1], esi
    mov dword [clip_y0], 0
    mov eax, [win_h]
    mov [clip_y1], eax
    ret

rect:                           ; edi x, esi y, edx w, ecx h, r8d colore (salva i registri)
    push rax
    push rcx
    push rdx
    push rsi
    push rdi
    push r8
    push r9
    push r10
    push r11
    call fill_rect
    pop r11
    pop r10
    pop r9
    pop r8
    pop rdi
    pop rsi
    pop rdx
    pop rcx
    pop rax
    ret

; tw: rsi = testo, rdx = byte -> eax = larghezza
tw:
    push rbx
    push r12
    xor ebx, ebx
    lea r12, [rsi + rdx]
.l: cmp rsi, r12
    jae .o
    mov rdx, r12
    call adv_char
    add ebx, eax
    jmp .l
.o: mov eax, ebx
    pop r12
    pop rbx
    ret

twc:                            ; rsi = stringa C -> eax larghezza
    push rsi
    mov rdi, rsi
    call cstr_len
    mov rdx, rax
    pop rsi
    jmp tw

; txtn: rsi = testo, rdx = byte, edi = x, r9d = y -> eax = x alla fine
txtn:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rsi
    mov r12, rdx
    mov r13d, edi
    mov r14d, r9d
    call draw_text
    mov rsi, rbx
    mov rdx, r12
    call tw
    add eax, r13d
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

txt:                            ; rsi = stringa C, edi = x, r9d = y -> eax = x alla fine
    push rsi
    push rdi
    mov rdi, rsi
    call cstr_len
    mov rdx, rax
    pop rdi
    pop rsi
    jmp txtn

; txt1: rsi = stringa C, edi = x, r9d = y: solo la prima riga (oggetti con a capo)
txt1:
    push rsi
    push rdi
    xor edx, edx
.l: mov al, [rsi + rdx]
    test al, al
    jz .e
    cmp al, 10
    je .e
    cmp al, 13
    je .e
    inc rdx
    jmp .l
.e: pop rdi
    pop rsi
    jmp txtn

; btn: rsi = etichetta, edi = x, esi' = y in r9d, edx = azione, ecx = 1 disattivo -> eax = x dopo
btn:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rsi
    mov r12d, edi
    mov r13d, r9d
    mov r14d, edx
    mov r15d, ecx
    call twc
    add eax, 20
    push rax
    mov edi, r12d
    mov esi, r13d
    mov edx, eax
    mov ecx, 26
    mov r8d, C_BTN
    test r15d, r15d
    jz .c
    mov r8d, C_DIS
.c: call rect
    mov dword [g_color], C_WHITE
    test r15d, r15d
    jz .c2
    mov dword [g_color], 0xD8E8DC
.c2: mov dword [g_bold], 0
    mov rsi, rbx
    lea edi, [r12 + 10]
    lea r9d, [r13 + 5]
    call txt
    pop rdx
    test r15d, r15d
    jnz .n
    mov edi, r12d
    mov esi, r13d
    mov ecx, 26
    mov r8d, r14d
    xor r9d, r9d
    push rdx
    call hz_add
    pop rdx
.n: lea eax, [r12 + rdx + 6]
    mov dword [g_color], C_TEXT
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

geom:
    mov dword [lx0], SIDE_W
    mov dword [ly0], TB_H
    mov eax, [win_w]
    sub eax, SIDE_W
    mov [lw], eax
    mov eax, [win_h]
    sub eax, TB_H + ST_H
    mov ecx, eax
    imul eax, eax, 2
    xor edx, edx
    push rcx
    mov ecx, 5
    div ecx
    pop rcx
    cmp eax, ROW_H * 4
    jge .g1
    mov eax, ROW_H * 4
.g1: xor edx, edx               ; righe intere
    push rcx
    mov ecx, ROW_H
    div ecx
    imul eax, eax, ROW_H
    pop rcx
    mov [lh], eax
    lea edx, [rax + TB_H + 1]
    mov [my0], edx
    sub ecx, eax
    dec ecx
    mov [mh], ecx
    ret

draw_all:
    push rbx
    mov dword [hz_n], 0
    call geom
    call tnorm
    call clip_all
    xor edi, edi
    xor esi, esi
    mov edx, [win_w]
    mov ecx, [win_h]
    mov r8d, C_WHITE
    call fill_rect
    call draw_list
    call draw_msg
    call tnorm
    call clip_all
    call draw_side
    call draw_tools
    call draw_status
    cmp dword [dlg_on], 0
    je .c
    call draw_dlg
.c: cmp dword [cfm_on], 0
    je .o
    call draw_cfm
.o: pop rbx
    ret

draw_tools:
    push rbx
    push r12
    call clip_all
    xor edi, edi
    xor esi, esi
    mov edx, [win_w]
    mov ecx, TB_H
    mov r8d, C_HDR
    call fill_rect
    ; disattivi: niente conto, niente messaggio
    xor r12d, r12d
    cmp dword [acc_n], 0
    jne .a
    mov r12d, 1
.a: lea rsi, [b_scrivi]
    mov edi, 8
    mov r9d, 6
    mov edx, A_COMPOSE
    mov ecx, r12d
    call btn
    mov ebx, eax
    xor r12d, r12d
    cmp dword [body_st], 2
    je .b
    mov r12d, 1
.b: lea rsi, [b_risp]
    mov edi, ebx
    mov r9d, 6
    mov edx, A_REPLY
    mov ecx, r12d
    call btn
    mov ebx, eax
    lea rsi, [b_tutti]
    mov edi, ebx
    mov r9d, 6
    mov edx, A_REPLYALL
    mov ecx, r12d
    call btn
    mov ebx, eax
    lea rsi, [b_inoltra]
    mov edi, ebx
    mov r9d, 6
    mov edx, A_FWD
    mov ecx, r12d
    call btn
    lea ebx, [rax + 10]
    xor r12d, r12d
    cmp dword [sel], 0
    jge .c
    mov r12d, 1
.c: lea rsi, [b_elimina]
    mov edi, ebx
    mov r9d, 6
    mov edx, A_DEL
    mov ecx, r12d
    call btn
    mov ebx, eax
    lea rsi, [b_letto]
    test r12d, r12d
    jnz .d
    mov eax, [sel]
    call ent_at
    test dword [rax + ER_FLAGS], MF_SEEN
    jz .d
    lea rsi, [b_nonletto]
.d: mov edi, ebx
    mov r9d, 6
    mov edx, A_READ
    mov ecx, r12d
    call btn
    lea ebx, [rax + 10]
    xor ecx, ecx
    cmp dword [acc_n], 0
    jne .e
    inc ecx
.e: lea rsi, [b_aggiorna]
    mov edi, ebx
    mov r9d, 6
    mov edx, A_REFRESH
    call btn
    mov ebx, eax
    lea rsi, [b_conti]
    mov edi, ebx
    mov r9d, 6
    mov edx, A_ACCOUNTS
    xor ecx, ecx
    call btn
    mov ebx, eax
    ; ricerca, a destra
    mov r12d, [win_w]
    sub r12d, 230
    cmp r12d, ebx
    jge .f
    mov r12d, ebx
.f: mov edi, r12d
    mov esi, 6
    mov edx, 220
    mov ecx, 26
    mov r8d, C_WHITE
    cmp dword [focus], 1
    jne .g
    mov r8d, C_SELTX
    call rect
    lea edi, [r12 + 2]
    mov esi, 8
    mov edx, 216
    mov ecx, 22
    mov r8d, C_WHITE
.g: call rect
    mov edi, r12d
    mov esi, 6
    mov edx, 220
    mov ecx, 26
    mov r8d, A_SEARCH
    xor r9d, r9d
    call hz_add
    lea edi, [r12 + 6]
    lea esi, [r12 + 214]
    call clip_x
    lea rsi, [srch]
    mov dword [g_color], C_TEXT
    cmp byte [rsi], 0
    jne .h
    cmp dword [focus], 1
    je .h
    lea rsi, [t_cerca]
    mov dword [g_color], C_DIM
.h: lea edi, [r12 + 8]
    mov r9d, 11
    call txt
    cmp dword [focus], 1
    jne .o
    mov edi, eax
    mov esi, 9
    mov edx, 1
    mov ecx, 18
    mov r8d, C_TEXT
    call rect
.o: call clip_all
    mov dword [g_color], C_TEXT
    pop r12
    pop rbx
    ret

; fold_label: rdi = record della cartella -> rax = nome da mostrare, edx = profondita'
fold_label:
    mov eax, [rdi + FR_FLAGS]
    xor edx, edx
    test eax, FF_INBOX
    jz .s
    lea rax, [t_inbox]
    ret
.s: push rdi
    lea rdi, [rdi + FR_STR]     ; profondita': i separatori nel nome
    movzx ecx, byte [rdi - FR_STR + FR_DELIM]
.d: mov al, [rdi]
    test al, al
    jz .d1
    inc rdi
    test ecx, ecx
    jz .d
    cmp al, cl
    jne .d
    inc edx
    jmp .d
.d1: lea rsi, [rdi + 1]          ; il nome da mostrare viene dopo
    pop rdi
    mov eax, [rdi + FR_FLAGS]
    test eax, FF_SENT
    jz .t1
    lea rax, [t_sent]
    ret
.t1: test eax, FF_TRASH
    jz .t2
    lea rax, [t_trash]
    ret
.t2: test eax, FF_DRAFTS
    jz .t3
    lea rax, [t_drafts]
    ret
.t3: test eax, FF_JUNK
    jz .t4
    lea rax, [t_junk]
    ret
.t4: mov rax, rsi                ; l'ultimo pezzo
    movzx ecx, byte [rdi + FR_DELIM]
    test ecx, ecx
    jz .r
.l: mov r8b, [rsi]
    test r8b, r8b
    jz .r
    inc rsi
    cmp r8b, cl
    jne .l
    mov rax, rsi
    jmp .l
.r: ret

draw_side:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    xor edi, edi
    mov esi, TB_H
    mov edx, SIDE_W
    mov ecx, [win_h]
    sub ecx, TB_H + ST_H
    mov r8d, C_SIDE
    call rect
    mov edi, SIDE_W - 1
    mov esi, TB_H
    mov edx, 1
    mov ecx, [win_h]
    sub ecx, TB_H + ST_H
    mov r8d, C_LINE
    call rect
    mov edi, 0
    mov esi, SIDE_W - 2
    call clip_x
    mov r15d, TB_H + 8           ; y
    xor ebx, ebx
.acc:
    cmp ebx, [acc_n]
    jae .add
    ; il conto
    mov dword [g_bold], 1
    mov dword [g_color], C_HDR
    mov eax, ebx
    call ac_ptr
    mov rsi, [rax + AC_ADDR]
    mov edi, 8
    lea r9d, [r15 + 3]
    call txt
    mov dword [g_bold], 0
    xor edi, edi
    mov esi, r15d
    mov edx, SIDE_W
    mov ecx, ROW_H
    mov r8d, A_ACCHDR
    mov r9d, ebx
    call hz_add
    add r15d, ROW_H
    mov eax, [acc_st + rbx * 4]
    cmp eax, 2
    je .fl
    lea rsi, [t_conn]
    mov dword [g_color], C_DIM
    cmp eax, -1
    jne .st
    lea rsi, [t_noconn]
    mov dword [g_color], C_ERR
    xor edi, edi
    mov esi, r15d
    mov edx, SIDE_W
    mov ecx, ROW_H
    mov r8d, A_ACCHDR
    mov r9d, ebx
    call hz_add
    lea rsi, [t_noconn]
.st: mov edi, 16
    lea r9d, [r15 + 3]
    call txt
    add r15d, ROW_H
    jmp .nacc
.fl: mov eax, ebx
    lea rcx, [fl]
    call sbp
    mov r12, [rdi]
    mov r13, r12
    add r13, [rdi + 8]
    mov rbp, r12                ; base (per l'offset)
.f: cmp r12, r13
    jae .nacc
    mov eax, [win_h]
    sub eax, ST_H + ROW_H
    cmp r15d, eax
    jg .o
    mov rdi, r12
    call fold_label
    mov r14, rax
    imul edx, edx, 12
    add edx, 16
    push rdx
    ; selezionata?
    xor eax, eax
    cmp ebx, [cur_acc]
    jne .ns
    lea rdi, [r12 + FR_STR]
    lea rsi, [cur_fold]
    call seq
.ns: test eax, eax
    jz .nsel
    xor edi, edi
    mov esi, r15d
    mov edx, SIDE_W - 1
    mov ecx, ROW_H
    mov r8d, C_SEL
    call rect
    mov dword [g_color], C_WHITE
    jmp .lab
.nsel:
    mov dword [g_color], C_TEXT
    test dword [r12 + FR_FLAGS], FF_NOSEL
    jz .lab
    mov dword [g_color], C_DIM
.lab: pop rdi
    mov rsi, r14
    lea r9d, [r15 + 3]
    call txt
    test dword [r12 + FR_FLAGS], FF_NOSEL
    jnz .fn
    xor edi, edi
    mov esi, r15d
    mov edx, SIDE_W
    mov ecx, ROW_H
    mov r8d, A_FOLDER
    mov r9, r12
    sub r9, rbp
    mov eax, ebx
    shl eax, 24
    or r9d, eax
    call hz_add
.fn: add r15d, ROW_H
    mov eax, [r12 + FR_LEN]
    add r12, rax
    jmp .f
.nacc:
    add r15d, 6
    inc ebx
    jmp .acc
.add:
    cmp dword [acc_n], ACC_MAX
    jae .o
    mov dword [g_color], C_DIM
    lea rsi, [t_addacc]
    mov edi, 8
    lea r9d, [r15 + 3]
    call txt
    xor edi, edi
    mov esi, r15d
    mov edx, SIDE_W
    mov ecx, ROW_H
    mov r8d, A_ADDACC
    xor r9d, r9d
    call hz_add
.o: call clip_all
    mov dword [g_color], C_TEXT
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

draw_list:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    call ent_n
    mov r14d, eax
    test eax, eax
    jnz .rows
    ; vuoto: perche'?
    mov dword [g_color], C_DIM
    lea rsi, [t_noacc]
    cmp dword [acc_n], 0
    je .msg
    lea rsi, [t_nofold]
    cmp dword [cur_acc], 0
    jl .accerr
    lea rsi, [t_loading]
    cmp dword [loading], 0
    jne .msg
    lea rsi, [t_empty]
    cmp byte [list_err], 0
    je .msg
    lea rsi, [list_err]
    mov dword [g_color], C_ERR
    jmp .msg
.accerr:
    cmp dword [acc_st], -1
    jne .msg
    lea rsi, [acc_err]
    mov dword [g_color], C_ERR
.msg: push rsi
    mov edi, [lx0]
    add edi, 16
    mov esi, [win_w]
    call clip_x
    pop rsi
    mov edi, [lx0]
    add edi, 16
    mov r9d, [ly0]
    add r9d, 16
    call txt
    jmp .line
.rows:
    mov ebp, [list_top]
    mov r15d, [ly0]
.r: cmp ebp, r14d
    jae .more
    mov eax, [ly0]
    add eax, [lh]
    cmp r15d, eax
    jge .bar
    mov eax, ebp
    call ent_at
    mov r12, rax
    ; sfondo
    mov r8d, C_WHITE
    test ebp, 1
    jz .bg
    mov r8d, C_ODD
.bg: mov dword [g_color], C_TEXT
    cmp ebp, [sel]
    jne .bg1
    mov r8d, C_SEL
    mov dword [g_color], C_WHITE
.bg1: call clip_all
    mov edi, [lx0]
    mov esi, r15d
    mov edx, [lw]
    mov ecx, ROW_H
    call rect
    mov dword [g_bold], 0
    test dword [r12 + ER_FLAGS], MF_SEEN
    jnz .rd
    mov dword [g_bold], 1
    mov edi, [lx0]              ; un pallino per i non letti
    add edi, 6
    lea esi, [r15 + 8]
    mov edx, 6
    mov ecx, 6
    mov r8d, C_BTN
    cmp ebp, [sel]
    jne .dot
    mov r8d, C_WHITE
.dot: call rect
.rd: ; colonne: mittente 28%, oggetto, data
    mov ebx, [lw]
    sub ebx, SB_W
    imul eax, ebx, 28
    xor edx, edx
    mov ecx, 100
    div ecx
    mov r13d, eax               ; larghezza del mittente
    lea rsi, [r12 + ER_STR]     ; data
    push rsi
    mov rdi, rsi
    call cstr_len
    pop rsi
    lea rsi, [rsi + rax + 1]    ; mittente
    push rsi
    mov edi, [lx0]
    add edi, 18
    mov esi, edi
    add esi, r13d
    sub esi, 8
    call clip_x
    mov rsi, [rsp]
    mov edi, [lx0]
    add edi, 18
    lea r9d, [r15 + 3]
    call txt1
    pop rsi
    mov rdi, rsi
    push rsi
    call cstr_len
    pop rsi
    lea rsi, [rsi + rax + 1]    ; oggetto
    push rsi
    mov edi, [lx0]
    add edi, 18
    add edi, r13d
    mov esi, [lx0]
    add esi, ebx
    sub esi, 150
    push rdi
    call clip_x
    pop rdi
    pop rsi
    lea r9d, [r15 + 3]
    call txt1
    ; allegato: un fermaglio stilizzato
    test dword [r12 + ER_FLAGS], MF_ATT
    jz .nd
    mov edi, [lx0]
    add edi, ebx
    sub edi, 144
    lea esi, [r15 + 6]
    mov edx, 2
    mov ecx, 11
    mov r8d, [g_color]
    call rect
    add edi, 4
    call rect
    sub edi, 4
    mov edx, 6
    mov ecx, 2
    add esi, 10
    call rect
.nd: mov dword [g_bold], 0
    mov edi, [lx0]
    add edi, ebx
    sub edi, 132
    mov esi, [lx0]
    add esi, ebx
    call clip_x
    mov edi, [lx0]
    add edi, ebx
    sub edi, 130
    lea rsi, [r12 + ER_STR]
    lea r9d, [r15 + 3]
    call txt
    add r15d, ROW_H
    inc ebp
    jmp .r
.more:
    cmp dword [loading], 0
    je .bar
    mov eax, [ly0]
    add eax, [lh]
    cmp r15d, eax
    jge .bar
    mov dword [g_color], C_DIM
    mov edi, [lx0]
    mov esi, [win_w]
    call clip_x
    mov edi, [lx0]
    add edi, 18
    lea r9d, [r15 + 3]
    lea rsi, [t_more]
    call txt
.bar: ; barra di scorrimento dell'elenco
    call clip_all
    mov eax, r14d
    test eax, eax
    jz .line
    mov edi, [win_w]
    sub edi, SB_W
    mov esi, [ly0]
    mov edx, SB_W
    mov ecx, [lh]
    mov r8d, C_ODD
    call rect
    call rows_vis
    cmp eax, r14d
    jae .line
    ; pollice: proporzionale
    mov ecx, [lh]
    imul ecx, eax
    xor edx, edx
    push rax
    mov eax, ecx
    div r14d
    mov ecx, eax
    pop rax
    cmp ecx, 20
    jge .t1
    mov ecx, 20
.t1: push rcx
    mov eax, [list_top]
    imul eax, [lh]
    xor edx, edx
    div r14d
    pop rcx
    mov esi, [ly0]
    add esi, eax
    mov edi, [win_w]
    sub edi, SB_W - 2
    mov edx, SB_W - 4
    mov r8d, C_DIS
    call rect
.line:
    call clip_all
    mov edi, [lx0]
    mov esi, [my0]
    dec esi
    mov edx, [lw]
    mov ecx, 1
    mov r8d, C_LINE
    call rect
    mov dword [g_bold], 0
    mov dword [g_color], C_TEXT
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; hline: rsi = etichetta, rdi = SB del valore, r15d = y (avanza di 18 se c'e' il valore)
hline:
    cmp qword [rdi + 8], 0
    je .r
    push rbx
    mov rbx, rdi
    mov dword [g_color], C_DIM
    mov edi, [lx0]
    add edi, 14
    lea r9d, [r15]
    call txt
    mov dword [g_color], C_TEXT
    mov edi, eax
    mov rsi, [rbx]
    lea r9d, [r15]
    call txt1
    add r15d, 18
    pop rbx
.r: ret

draw_msg:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov edi, [lx0]
    mov esi, [win_w]
    call clip_x
    mov r15d, [my0]
    add r15d, 8
    cmp dword [sel], 0
    jge .s
    mov dword [g_color], C_DIM
    lea rsi, [t_nosel]
    mov edi, [lx0]
    add edi, 16
    lea r9d, [r15 + 8]
    call txt
    jmp .o
.s: cmp dword [body_st], 2
    je .full
    ; in arrivo o errore: le righe dell'elenco
    mov eax, [sel]
    call ent_at
    mov r12, rax
    lea rsi, [r12 + ER_STR]
    mov rdi, rsi
    call cstr_len
    lea r13, [r12 + ER_STR + rax + 1]   ; mittente
    mov rdi, r13
    call cstr_len
    lea r14, [r13 + rax + 1]            ; oggetto
    mov dword [g_bold], 1
    mov rsi, r14
    mov edi, [lx0]
    add edi, 14
    mov r9d, r15d
    call txt1
    mov dword [g_bold], 0
    add r15d, 22
    mov dword [g_color], C_DIM
    lea rsi, [t_da]
    mov edi, [lx0]
    add edi, 14
    mov r9d, r15d
    call txt
    mov edi, eax
    mov rsi, r13
    mov r9d, r15d
    call txt
    add r15d, 28
    lea rsi, [t_msgload]
    cmp dword [body_st], 3
    jne .lt
    mov dword [g_color], C_ERR
    lea rsi, [body_err]
.lt: mov edi, [lx0]
    add edi, 14
    mov r9d, r15d
    call txt
    jmp .o
.full:
    ; intestazioni
    mov dword [g_bold], 1
    mov rsi, [h_subj]
    mov edi, [lx0]
    add edi, 14
    mov r9d, r15d
    call txt1
    mov dword [g_bold], 0
    add r15d, 22
    lea rsi, [t_da]
    lea rdi, [h_from]
    call hline
    lea rsi, [t_a]
    lea rdi, [h_to]
    call hline
    lea rsi, [t_cc]
    lea rdi, [h_cc]
    call hline
    lea rsi, [t_data]
    lea rdi, [h_date]
    call hline
    ; allegati
    cmp dword [mp_att_n], 0
    je .na
    add r15d, 2
    mov ebx, [lx0]
    add ebx, 14
    xor r12d, r12d
.att:
    cmp r12d, [mp_att_n]
    jae .attd
    cmp r12d, 64
    jae .attd
    ; etichetta: nome (dimensione)
    mov edi, r12d
    call att_name
    lea rdi, [tmpb]
    mov rsi, rax
    mov ecx, 120
.an: mov al, [rsi]
    test al, al
    jz .an1
    mov [rdi], al
    inc rsi
    inc rdi
    dec ecx
    jnz .an
.an1: mov byte [rdi], ' '
    mov byte [rdi + 1], '('
    add rdi, 2
    mov rax, [att_sz + r12 * 8]
    lea rsi, [t_b]
    cmp rax, 2048
    jb .sz
    add rax, 512
    shr rax, 10
    lea rsi, [t_kb]
.sz: push rsi
    push rdi
    call u2s
    pop rdi
    mov rsi, rax
    call cpy
    pop rsi
    call cpy
    mov byte [rdi], ')'
    mov byte [rdi + 1], 0
    lea rsi, [tmpb]
    call twc
    add eax, 16
    mov r13d, eax
    lea ecx, [rbx + rax]
    mov edx, [win_w]
    sub edx, SB_W
    cmp ecx, edx
    jle .af
    mov edx, [lx0]
    add edx, 14
    cmp ebx, edx
    je .af
    mov ebx, edx
    add r15d, 26
.af: mov edi, ebx
    mov esi, r15d
    mov edx, r13d
    mov ecx, 22
    mov r8d, C_SELTX
    call rect
    mov r8d, A_ATT
    mov r9d, r12d
    call hz_add
    mov dword [g_color], C_TEXT
    lea rsi, [tmpb]
    lea edi, [rbx + 8]
    lea r9d, [r15 + 3]
    call txt
    lea ebx, [rbx + r13 + 6]
    inc r12d
    jmp .att
.attd:
    add r15d, 28
.na:
    ; immagini remote bloccate
    cmp dword [lay_w], 0        ; impaginare prima, per sapere se ce ne sono
    jne .lw
    jmp .lay
.lw: mov eax, [win_w]
    sub eax, [lx0]
    sub eax, SB_W + 1
    cmp eax, [lay_w]
    je .laid
.lay: mov edi, [win_w]
    sub edi, [lx0]
    sub edi, SB_W + 1
    call msg_render
    call tnorm
    call clip_all
.laid:
    cmp dword [blk_remote], 0
    je .nr
    cmp dword [remote_ok], 0
    jne .nr
    mov edi, [lx0]
    mov esi, r15d
    mov edx, [lw]
    mov ecx, 32
    mov r8d, C_ASK
    call rect
    mov edi, [lx0]
    mov esi, [win_w]
    sub esi, 150
    call clip_x
    mov dword [g_color], C_TEXT
    lea rsi, [t_remote]
    mov edi, [lx0]
    add edi, 14
    lea r9d, [r15 + 8]
    call txt
    call clip_all
    lea rsi, [b_mostra]
    mov edi, [win_w]
    sub edi, 146
    lea r9d, [r15 + 3]
    mov edx, A_REMOTE
    xor ecx, ecx
    call btn
    add r15d, 32
.nr: mov edi, [lx0]
    mov esi, r15d
    mov edx, [lw]
    mov ecx, 1
    mov r8d, C_LINE
    call rect
    inc r15d
    ; il corpo
    mov eax, [lx0]
    inc eax
    mov [bx0], eax
    mov [by0], r15d
    mov eax, [lay_w]
    mov [bw], eax
    mov eax, [win_h]
    sub eax, ST_H
    sub eax, r15d
    jle .o
    mov [bhh], eax
    mov edi, 0                  ; non oltre la fine
    call msg_scroll_by
    call draw_body
    ; barra di scorrimento
    call clip_all
    mov edi, [win_w]
    sub edi, SB_W
    mov esi, [by0]
    mov edx, SB_W
    mov ecx, [bhh]
    mov r8d, C_ODD
    call rect
    mov eax, [msg_h]
    cmp eax, [bhh]
    jle .o
    mov ecx, [bhh]
    imul ecx, ecx
    xor edx, edx
    mov eax, ecx
    div dword [msg_h]
    mov ecx, eax
    cmp ecx, 20
    jge .t1
    mov ecx, 20
.t1: push rcx
    mov eax, [msg_scroll]
    imul eax, [bhh]
    xor edx, edx
    div dword [msg_h]
    pop rcx
    mov esi, [by0]
    add esi, eax
    mov edi, [win_w]
    sub edi, SB_W - 2
    mov edx, SB_W - 4
    mov r8d, C_DIS
    call rect
.o: call clip_all
    call tnorm
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; draw_body: il messaggio impaginato, disegnato a parte e copiato in (bx0, by0)
draw_body:
    push rbx
    push r12
    push r13
    push r14
    mov ebx, [bw]
    mov r12d, [bhh]
    test ebx, ebx
    jle .o
    lea eax, [r12 + TOOL_H]
    imul eax, ebx
    shl rax, 2
    cmp rax, [obuf_sz]
    jbe .have
    push rax
    mov rdi, [obuf]
    test rdi, rdi
    jz .new
    mov rsi, [obuf_sz]
    SYS 11
.new: mov rsi, [rsp]
    xor edi, edi
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    SYS 9
    pop rcx
    cmp rax, -4096
    ja .o
    mov [obuf], rax
    mov [obuf_sz], rcx
.have:
    push qword [pix]
    push qword [win_w]          ; win_w e win_h insieme
    mov rax, [obuf]
    mov [pix], rax
    mov [win_w], ebx
    lea eax, [r12 + TOOL_H]
    mov [win_h], eax
    mov rax, [msg_items]
    mov [items], rax
    mov eax, [msg_scroll]
    mov [scroll], eax
    mov eax, [msg_bg]
    mov [page_bg], eax
    mov dword [clip_x0], 0
    mov [clip_x1], ebx
    call draw_page
    pop qword [win_w]
    pop qword [pix]
    ; copia
    xor r13d, r13d
.row:
    cmp r13d, r12d
    jge .o
    lea eax, [r13 + TOOL_H]
    imul eax, ebx
    shl rax, 2
    mov rsi, [obuf]
    add rsi, rax
    mov eax, [by0]
    add eax, r13d
    imul eax, [win_w]
    add eax, [bx0]
    shl rax, 2
    mov rdi, [pix]
    add rdi, rax
    mov ecx, ebx
    rep movsd
    inc r13d
    jmp .row
.o: pop r14
    pop r13
    pop r12
    pop rbx
    ret

draw_status:
    push rbx
    mov esi, [win_h]
    sub esi, ST_H
    xor edi, edi
    mov edx, [win_w]
    mov ecx, ST_H
    mov r8d, C_FTR
    call rect
    ; a destra: quanti messaggi
    xor ebx, ebx
    cmp dword [cur_acc], 0
    jl .n
    lea rdi, [tmpb]
    mov eax, [exists]
    lea rsi, [t_msgs]
    cmp dword [in_search], 0
    je .c
    call ent_n
    lea rsi, [t_found]
.c: push rsi
    push rdi
    call u2s
    pop rdi
    mov rsi, rax
    call cpy
    pop rsi
    call cpy
    lea rsi, [tmpb]
    call twc
    mov edi, [win_w]
    sub edi, eax
    sub edi, 12
    mov ebx, edi
    mov dword [g_color], C_DIM
    lea rsi, [tmpb]
    mov r9d, [win_h]
    sub r9d, ST_H - 4
    call txt
.n: mov edi, 8
    mov esi, ebx
    sub esi, 10
    test ebx, ebx
    jnz .cx
    mov esi, [win_w]
.cx: call clip_x
    mov dword [g_color], C_TEXT
    cmp dword [note_err], 0
    je .t
    mov dword [g_color], C_ERR
.t: lea rsi, [note]
    mov edi, 8
    mov r9d, [win_h]
    sub r9d, ST_H - 4
    call txt
    call clip_all
    mov dword [g_color], C_TEXT
    pop rbx
    ret

; panel: edi = larghezza, esi = altezza, rdx = titolo -> ebx = x, r12d = y (finestra modale al centro)
panel:
    push r13
    push r14
    push r15
    mov r13d, edi
    mov r14d, esi
    mov r15, rdx
    mov dword [hz_n], 0         ; sotto non si clicca
    xor edi, edi
    xor esi, esi
    mov edx, [win_w]
    mov ecx, [win_h]
    mov r8d, A_MODAL
    xor r9d, r9d
    call hz_add
    mov ebx, [win_w]
    sub ebx, r13d
    sar ebx, 1
    jns .x
    xor ebx, ebx
.x: mov r12d, [win_h]
    sub r12d, r14d
    sar r12d, 1
    jns .y
    xor r12d, r12d
.y: lea edi, [rbx - 2]
    lea esi, [r12 - 2]
    lea edx, [r13 + 4]
    lea ecx, [r14 + 4]
    mov r8d, C_HDR
    call rect
    mov edi, ebx
    mov esi, r12d
    mov edx, r13d
    mov ecx, r14d
    mov r8d, C_WHITE
    call rect
    mov edx, r13d
    mov ecx, 30
    mov r8d, C_HDR
    call rect
    mov dword [g_color], C_WHITE
    mov dword [g_bold], 1
    mov rsi, r15
    lea edi, [rbx + 12]
    lea r9d, [r12 + 7]
    call txt
    mov dword [g_bold], 0
    mov dword [g_color], C_TEXT
    pop r15
    pop r14
    pop r13
    ret

draw_dlg:
    push rbx
    push r12
    push r13
    push r14
    push r15
    call clip_all
    mov edi, 640
    mov esi, 30 + FLD_N * 32 + 20 + 5 * 18 + 70
    lea rdx, [t_dlgtit]
    call panel
    lea r15d, [r12 + 44]
    xor r13d, r13d
.f: cmp r13d, FLD_N
    jae .fd
    lea rax, [f_labels]
    mov rsi, [rax + r13 * 8]
    lea edi, [rbx + 16]
    lea r9d, [r15 + 4]
    mov dword [g_color], C_TEXT
    call txt
    ; casella
    lea edi, [rbx + 180]
    mov esi, r15d
    mov edx, 440
    mov ecx, 24
    mov r8d, C_LINE
    cmp r13d, [dlg_foc]
    jne .b
    mov r8d, C_SEL
.b: call rect
    lea edi, [rbx + 181]
    lea esi, [r15 + 1]
    mov edx, 438
    mov ecx, 22
    mov r8d, C_WHITE
    call rect
    lea edi, [rbx + 180]
    mov esi, r15d
    mov edx, 440
    mov ecx, 24
    mov r8d, A_FIELD
    mov r9d, r13d
    call hz_add
    lea edi, [rbx + 184]
    lea esi, [rbx + 616]
    call clip_x
    mov eax, r13d
    call fld
    mov rsi, rdi
    cmp r13d, 2                 ; la password non si vede
    jne .t
    lea rdi, [tmpb]
    xor ecx, ecx
.pw: mov al, [rsi]
    test al, al
    jz .pw1
    inc rsi
    and al, 0xC0
    cmp al, 0x80
    je .pw
    mov byte [rdi], '*'
    inc rdi
    jmp .pw
.pw1: mov byte [rdi], 0
    lea rsi, [tmpb]
.t: lea edi, [rbx + 186]
    lea r9d, [r15 + 4]
    call txt
    cmp r13d, [dlg_foc]
    jne .nc
    mov edi, eax
    lea esi, [r15 + 4]
    mov edx, 1
    mov ecx, 16
    mov r8d, C_TEXT
    call rect
.nc: call clip_all
    add r15d, 32
    inc r13d
    jmp .f
.fd: ; suggerimenti
    add r15d, 4
    mov dword [g_color], C_DIM
    lea r14, [hints]
.h: mov rsi, [r14]
    test rsi, rsi
    jz .hd
    lea edi, [rbx + 16]
    mov r9d, r15d
    call txt
    add r15d, 18
    add r14, 8
    jmp .h
.hd: cmp qword [dlg_err], 0
    je .be
    mov dword [g_color], C_ERR
    mov rsi, [dlg_err]
    lea edi, [rbx + 16]
    lea r9d, [r15 + 2]
    call txt
.be: add r15d, 24
    mov dword [g_color], C_TEXT
    lea rsi, [b_salva]
    lea edi, [rbx + 16]
    mov r9d, r15d
    mov edx, A_DSAVE
    xor ecx, ecx
    call btn
    mov r13d, eax
    cmp dword [acc_n], 0
    je .nb
    lea rsi, [b_annulla]
    mov edi, r13d
    mov r9d, r15d
    mov edx, A_DCANCEL
    xor ecx, ecx
    call btn
    mov r13d, eax
.nb: mov eax, [dlg_idx]
    cmp eax, [acc_n]
    jae .o
    lea rsi, [b_nuovo]
    lea edi, [r13 + 20]
    mov r9d, r15d
    mov edx, A_DNEW
    xor ecx, ecx
    call btn
    mov r13d, eax
    lea rsi, [b_delacc]
    mov edi, r13d
    mov r9d, r15d
    mov edx, A_DDEL
    xor ecx, ecx
    call btn
.o: call clip_all
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
section .rodata
hints: dq t_hint1, t_hint2, t_hint3, t_hint4, t_hint5, 0
section .text

draw_cfm:
    push rbx
    push r12
    push r13
    push r14
    push r15
    call clip_all
    mov edi, 600
    mov esi, 30 + 5 * 20 + 60
    lea rdx, [t_cfmtit]
    call panel
    lea edi, [rbx + 12]
    lea esi, [rbx + 588]
    call clip_x
    lea r15d, [r12 + 42]
    lea r14, [cfm_tab]
.l: mov rsi, [r14]
    test rsi, rsi
    jz .b
    mov dword [g_color], C_DIM
    lea edi, [rbx + 16]
    mov r9d, r15d
    call txt
    mov rsi, [r14 + 8]
    mov rsi, [rsi]
    mov dword [g_color], C_TEXT
    lea edi, [rbx + 110]
    mov r9d, r15d
    call txt1
    add r15d, 20
    add r14, 16
    jmp .l
.b: mov dword [g_color], C_DIM
    lea rsi, [t_da]
    lea edi, [rbx + 16]
    mov r9d, r15d
    call txt
    mov eax, [cmp_acc]
    call ac_ptr
    mov rsi, [rax + AC_ADDR]
    mov dword [g_color], C_TEXT
    lea edi, [rbx + 110]
    mov r9d, r15d
    call txt
    add r15d, 30
    call clip_all
    lea rsi, [b_invia]
    lea edi, [rbx + 16]
    mov r9d, r15d
    mov edx, A_SEND
    xor ecx, ecx
    call btn
    lea rsi, [b_modifica]
    mov edi, eax
    mov r9d, r15d
    mov edx, A_EDIT
    xor ecx, ecx
    call btn
    lea rsi, [b_scarta]
    mov edi, eax
    mov r9d, r15d
    mov edx, A_DISCARD
    xor ecx, ecx
    call btn
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
section .rodata
cfm_tab: dq t_a, mb_to, t_cc, mb_cc, t_ogg, mb_subj, t_all, mb_atts, 0
section .text

; ============================================================================
;  --shot L A FILE [CARTELLA] [N | dialogo | nuovo | invia]: la finestra senza Wayland
; ============================================================================
pw_shot:
    push rbx
    push r12
    push r13
    push r14
    extern argv_p, argc_p
    call pw_init
    mov byte [shot_mode], 1
    mov byte [configured], 1
    mov rbx, [rsp + 40]         ; (non usato)
    mov rbx, [argv_p]
    mov rdi, [rbx + 16]
    call atoi
    mov [win_w], eax
    mov rdi, [rbx + 24]
    call atoi
    mov [win_h], eax
    imul eax, [win_w]
    shl rax, 2
    mov rsi, rax
    xor edi, edi
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    SYS 9
    mov [pix], rax
    mov qword [shot_arg], 0
    cmp qword [argc_p], 6
    jb .na
    mov rax, [rbx + 40]         ; cartella
    mov [want_fold], rax
    cmp qword [argc_p], 7
    jb .na
    mov rax, [rbx + 48]
    mov [shot_arg], rax
.na:
    call start_all
    cmp dword [acc_n], 0
    jne .w
    xor edi, edi
    call dlg_open
    jmp .draw
.w: ; aspetta l'elenco dei messaggi (al massimo 60 s)
    call now_ms
    lea r12, [rax + 60000]
    mov r13d, 0                 ; fase: 0 elenco, 1 messaggio
.wait:
    call now_ms
    cmp rax, r12
    jge .draw
    xor edi, edi
    call poll_once
    cmp dword [acc_st], -1
    je .draw
    test r13d, r13d
    jnz .w2
    cmp dword [cur_acc], 0
    jl .wait
    cmp dword [loading], 0
    jne .wait
    ; arrivato: cosa mostrare
    mov rdi, [shot_arg]
    test rdi, rdi
    jz .draw
    lea rsi, [o_dialogo]
    call seq
    test eax, eax
    jz .s1
    xor edi, edi
    call dlg_open
    jmp .draw
.s1: mov rdi, [shot_arg]
    lea rsi, [o_nuovo]
    call seq
    test eax, eax
    jz .s2
    mov edi, [acc_n]
    call dlg_open
    jmp .draw
.s2: mov rdi, [shot_arg]
    call atoi
    call open_msg
    mov r13d, 1
    jmp .wait
.w2: cmp dword [body_st], 1
    je .wait
    cmp dword [loading], 0
    jne .wait
    mov rdi, [shot_arg]         ; "N+": con le immagini remote
.d: mov al, [rdi]
    inc rdi
    test al, al
    jz .draw
    cmp al, '+'
    jne .d
    mov dword [remote_ok], 1
    mov dword [lay_w], 0
.draw:
    call draw_all
    ; il file: larghezza, altezza, pixel BGRA
    mov rdi, [rbx + 32]
    mov esi, 0x241
    mov edx, 0o644
    SYS 2
    test eax, eax
    js .err
    mov r14d, eax
    sub rsp, 16
    mov eax, [win_w]
    mov [rsp], eax
    mov eax, [win_h]
    mov [rsp + 4], eax
    mov edi, r14d
    mov rsi, rsp
    mov edx, 8
    call wr_all
    add rsp, 16
    mov eax, [win_w]
    imul eax, [win_h]
    shl rax, 2
    mov rdx, rax
    mov edi, r14d
    mov rsi, [pix]
    call wr_all
    mov edi, r14d
    SYS 3
    ; il messaggio di stato, per le prove
    extern out_cstr, out_char
    lea rsi, [note]
    call out_cstr
    mov al, 10
    call out_char
    xor ebx, ebx
.k: mov edi, [wpid + rbx * 4]
    test edi, edi
    jz .kn
    mov esi, 15
    SYS 62
.kn: inc ebx
    cmp ebx, ACC_MAX
    jb .k
    xor eax, eax
    jmp .o
.err:
    mov eax, 1
.o: pop r14
    pop r13
    pop r12
    pop rbx
    ret
