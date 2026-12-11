; =============================================================================
;  Libellula - posta.asm: il client di posta di FrogOS (girino lanciato come "libellula")
;    conti in ~/.config/libellula/conti (0600), comandi senza finestra per le prove,
;    bozze (testo modificato con ninfea), processo di servizio per ogni conto (la rete non
;    blocca mai la finestra: pwin.asm parla con lui su un socketpair).
;
;    libellula [mailto:...]              la finestra (pwin.asm)
;    libellula --saluta SERVER PORTA     TLS e saluto (CAPABILITY / EHLO), senza accesso
;    libellula --elenca [CARTELLA] [N]   cartelle e ultimi N messaggi (conto $LIBELLULA_CONTO, 0)
;    libellula --leggi CARTELLA UID      intestazioni, testo e allegati
;    libellula --html CARTELLA UID       l'HTML che la finestra mostrerebbe
;    libellula --cerca CARTELLA TESTO    ricerca sul server
;    libellula --salva CARTELLA UID N [CARTELLA_LOCALE]  salva l'allegato N
;    libellula --segna CARTELLA UID +|-  segna letto / non letto
;    libellula --elimina CARTELLA UID    nel cestino (o via, se gia' li')
;    libellula --invia BOZZA             invia una bozza (formato di sotto) e la copia in Inviata
;    libellula --mime FILE.eml [html]    analizza un messaggio locale
;    libellula --shot L A FILE [CARTELLA] schermata della finestra senza Wayland (pwin.asm)
; =============================================================================
bits 64
default rel
%include "g.inc"
%include "posta.inc"

extern starttls_port, pu_envp, env_get, file_load, file_save, wr_all, mkdir_p, sb_new, sb_add, sb_cs, sb_ch, sb_num
extern sb_z, sb_clr, ci_starts, ci_eqn, ci_find, cstr_len, now_s, u2s
extern out_str, out_cstr, out_char, out_num, out_flush
extern cn_open, cn_line, cn_send, cn_close, cn_err, cn_starttls, cn_tls
extern im_open, im_close, im_select, im_hdrs, im_hdrs_uid, im_body, im_flag, im_trash, im_search
extern im_append, im_noop, im_list, im_caps, im_text, im_out, im_exists, im_uidv, im_uidnext, im_errmsg
extern mp_parse, mp_n, mp_parts, mp_render, mp_att_n, mp_att, mp_cid, mp_decode, mp_text, hdr_dec, mh_find
extern addr_list, smtp_send, sm_errmsg, msg_build, mb_from, mb_name, mb_to, mb_cc, mb_subj, mb_irt
extern mb_refs, mb_body, mb_atts, mb_msg, put_cp
extern pw_main, pw_shot

global posta_main, acc, acc_n, cfg_save, cfg_load, home_dir, draft_parse, draft_rcpt, p_tmp
global hdr_get, att_save, att_size, att_name, wk_start, fold_special, ac_ptr, prov_fill, note
global argv_p, argc_p, mv_sb, mv_html, rcpt_sb, p_tmp2, ac_init, wk_close_fd, cfg_path

ACC_MAX     equ 4
FSLOT       equ 256             ; byte per campo
NFIELD      equ 6

; protocollo col processo di servizio: [dd byte totali][dd tipo][dd gen] poi i dati
Q_LIST      equ 1
Q_SELECT    equ 2
Q_HDRS      equ 3
Q_BODY      equ 4
Q_FLAG      equ 5
Q_TRASH     equ 6
Q_SEARCH    equ 7
Q_SEND      equ 8
Q_NOOP      equ 9
R_EXISTS    equ 0x40            ; avviso spontaneo: nuovi messaggi

section .data
wk_close_fd: dd -1
section .bss
acc:        resb ACC_MAX * AC_SIZE
acc_n:      resd 1
acc_str:    resb ACC_MAX * NFIELD * FSLOT
acc_spec:   resb ACC_MAX * 3 * FSLOT    ; nomi delle cartelle speciali
home_dir:   resb 512
cfg_path:   resb 600
p_tmp:      resq 3
p_tmp2:     resq 3
mv_sb:      resq 3              ; messaggio grezzo (per --leggi e la finestra)
mv_html:    resq 3
rcpt_sb:    resq 3
note:       resb 600            ; ultimo messaggio di stato (stringa C)
argc_:      resq 1
argv_:      resq 1
argv_p      equ argv_
argc_p      equ argc_
wk_fd:      resd 1
wk_gen:     resd 1
wk_ok:      resd 1              ; 1 = collegato
wk_sel:     resb 1024           ; cartella selezionata (per ricollegarsi)
wk_hdr:     resb 16
wk_req:     resq 3
wk_rep:     resq 3
pathbuf:    resb 1200

section .rodata
s_home:     db "HOME=", 0
s_root:     db "/root", 0
s_confenv:  db "LIBELLULA_CONF=", 0
s_contoenv: db "LIBELLULA_CONTO=", 0
s_cfgrel:   db "/.config/libellula", 0
s_conti:    db "/conti", 0
s_sect:     db "[conto]", 0
s_inbox:    db "INBOX", 0
; chiavi del file dei conti: nome, campo, 0 testo / 1 numero
cfgkeys:    dq k_ind, AC_ADDR, 0, k_nome, AC_NAME, 0, k_ut, AC_USER, 0, k_pw, AC_PASS, 0
            dq k_imap, AC_IHOST, 0, k_smtp, AC_SHOST, 0, k_pi, AC_IPORT, 1, k_ps, AC_SPORT, 1, 0
k_ind:      db "indirizzo", 0
k_nome:     db "nome", 0
k_ut:       db "utente", 0
k_pw:       db "password", 0
k_imap:     db "imap", 0
k_smtp:     db "smtp", 0
k_pi:       db "porta_imap", 0
k_ps:       db "porta_smtp", 0
s_cfghead:  db "# Libellula: conti di posta. Attenzione: la password e' scritta qui in chiaro", 10
            db "# (il file e' leggibile solo dal proprietario, permessi 0600).", 10, 0
s_eq:       db " = ", 0
o_saluta:   db "--saluta", 0
o_elenca:   db "--elenca", 0
o_leggi:    db "--leggi", 0
o_html:     db "--html", 0
o_cerca:    db "--cerca", 0
o_salva:    db "--salva", 0
o_segna:    db "--segna", 0
o_elimina:  db "--elimina", 0
o_invia:    db "--invia", 0
o_mime:     db "--mime", 0
o_shot:     db "--shot", 0
m_noacc:    db "libellula: nessun conto configurato (", 0
m_noacc2:   db "). Apri la finestra di Libellula per aggiungerne uno.", 0
m_err:      db "errore: ", 0
m_caps:     db "capacita': ", 0
m_greet:    db "saluto: ", 0
m_ok:       db "ok", 0
m_exists:   db "messaggi: ", 0
m_uidv:     db " uidvalidity: ", 0
m_found:    db "trovati: ", 0
m_sent:     db "inviato; copia in ", 0
m_nosent:   db "inviato (nessuna cartella Inviata trovata: nessuna copia)", 0
m_saved:    db "salvato: ", 0
m_noatt:    db "allegato inesistente", 0
m_nofile:   db "file non trovato", 0
m_usage:    db "uso: libellula [mailto:...] | --saluta SERVER PORTA | --elenca [CARTELLA] [N] | --leggi CARTELLA UID", 10
            db "     --html CARTELLA UID | --cerca CARTELLA TESTO | --salva CARTELLA UID N [DIR] | --segna CARTELLA UID +|-", 10
            db "     --elimina CARTELLA UID | --invia BOZZA | --mime FILE [html] | --shot L A FILE [CARTELLA]", 0
s_ehlo:     db "EHLO libellula.frog", 13, 10, 0
s_capcmd:   db "a CAPABILITY", 13, 10, 0
s_logout:   db "b LOGOUT", 13, 10, 0
s_quit:     db "QUIT", 13, 10, 0
h_from:     db "from", 0
h_to:       db "to", 0
h_cc:       db "cc", 0
h_date:     db "date", 0
h_subj:     db "subject", 0
h_mid:      db "message-id", 0
h_refs:     db "references", 0
h_replyto:  db "reply-to", 0
l_from:     db "Da: ", 0
l_to:       db "A: ", 0
l_cc:       db "Cc: ", 0
l_date:     db "Data: ", 0
l_subj:     db "Oggetto: ", 0
l_text:     db "--- testo ---", 0
l_att:      db "--- allegati ---", 0
l_sep:      db " | ", 0
s_seen:     db "\Seen", 0
s_scar:     db "/Scaricati", 0
; bozze: chiavi delle intestazioni
d_to:       db "a:", 0
d_cc:       db "cc:", 0
d_bcc:      db "ccn:", 0
d_subj:     db "oggetto:", 0
d_att:      db "allegati:", 0
d_irt:      db "in-reply-to:", 0
d_refs:     db "references:", 0
; nomi delle cartelle speciali senza SPECIAL-USE
sp_sent:    db "Sent", 0, "Sent Items", 0, "Sent Messages", 0, "Sent Mail", 0, "Inviata", 0, "Posta inviata", 0
            db "Inviati", 0, "Elementi inviati", 0, "Messaggi inviati", 0, 0
sp_trash:   db "Trash", 0, "Deleted Items", 0, "Deleted Messages", 0, "Cestino", 0, "Posta eliminata", 0
            db "Elementi eliminati", 0, "Bin", 0, 0
sp_drafts:  db "Drafts", 0, "Bozze", 0, 0
; provider noti: dominio, server IMAP, porta, server SMTP, porta
provs:      db "gmail.com", 0, "imap.gmail.com", 0, "smtp.gmail.com", 0
            dw 993, 465
            db "googlemail.com", 0, "imap.gmail.com", 0, "smtp.gmail.com", 0
            dw 993, 465
            db "outlook.com", 0, "outlook.office365.com", 0, "smtp-mail.outlook.com", 0
            dw 993, 587
            db "outlook.it", 0, "outlook.office365.com", 0, "smtp-mail.outlook.com", 0
            dw 993, 587
            db "hotmail.com", 0, "outlook.office365.com", 0, "smtp-mail.outlook.com", 0
            dw 993, 587
            db "hotmail.it", 0, "outlook.office365.com", 0, "smtp-mail.outlook.com", 0
            dw 993, 587
            db "live.com", 0, "outlook.office365.com", 0, "smtp-mail.outlook.com", 0
            dw 993, 587
            db "live.it", 0, "outlook.office365.com", 0, "smtp-mail.outlook.com", 0
            dw 993, 587
            db "libero.it", 0, "imapmail.libero.it", 0, "smtp.libero.it", 0
            dw 993, 465
            db "iol.it", 0, "imapmail.libero.it", 0, "smtp.libero.it", 0
            dw 993, 465
            db "inwind.it", 0, "imapmail.libero.it", 0, "smtp.libero.it", 0
            dw 993, 465
            db "blu.it", 0, "imapmail.libero.it", 0, "smtp.libero.it", 0
            dw 993, 465
            db "virgilio.it", 0, "in.virgilio.it", 0, "out.virgilio.it", 0
            dw 993, 465
            db "tiscali.it", 0, "imap.tiscali.it", 0, "smtp.tiscali.it", 0
            dw 993, 465
            db "fastmail.com", 0, "imap.fastmail.com", 0, "smtp.fastmail.com", 0
            dw 993, 465
            db "fastmail.fm", 0, "imap.fastmail.com", 0, "smtp.fastmail.com", 0
            dw 993, 465
            db "yahoo.com", 0, "imap.mail.yahoo.com", 0, "smtp.mail.yahoo.com", 0
            dw 993, 465
            db "yahoo.it", 0, "imap.mail.yahoo.com", 0, "smtp.mail.yahoo.com", 0
            dw 993, 465
            db "icloud.com", 0, "imap.mail.me.com", 0, "smtp.mail.me.com", 0
            dw 993, 587
            db "me.com", 0, "imap.mail.me.com", 0, "smtp.mail.me.com", 0
            dw 993, 587
            db "gmx.com", 0, "imap.gmx.com", 0, "mail.gmx.com", 0
            dw 993, 465
            db "gmx.net", 0, "imap.gmx.net", 0, "mail.gmx.net", 0
            dw 993, 465
            db "posteo.de", 0, "posteo.de", 0, "posteo.de", 0
            dw 993, 465
            db "mailbox.org", 0, "imap.mailbox.org", 0, "smtp.mailbox.org", 0
            dw 993, 465
            db "zoho.com", 0, "imap.zoho.com", 0, "smtp.zoho.com", 0
            dw 993, 465
            db 0
s_imapdot:  db "imap.", 0
s_smtpdot:  db "smtp.", 0

section .text

; ============================================================================
;  Avvio
; ============================================================================
; posta_main: rdi = argc, rsi = argv, rdx = ambiente
posta_main:
    mov [argc_], rdi
    mov [argv_], rsi
    mov [pu_envp], rdx
    and rsp, -16
    lea rdi, [p_tmp]
    mov esi, 64 << 20
    call sb_new
    lea rdi, [p_tmp2]
    mov esi, 16 << 20
    call sb_new
    lea rdi, [mv_sb]
    mov esi, 256 << 20
    call sb_new
    lea rdi, [mv_html]
    mov esi, 256 << 20
    call sb_new
    lea rdi, [rcpt_sb]
    mov esi, 1 << 20
    call sb_new
    lea rdi, [wk_req]
    mov esi, 256 << 20
    call sb_new
    lea rdi, [wk_rep]
    mov esi, 256 << 20
    call sb_new
    call find_home
    call cfg_load
    mov r12, [argc_]
    mov r13, [argv_]
    cmp r12, 2
    jb .gui
    mov rdi, [r13 + 8]
    cmp word [rdi], '--'
    jne .gui
    lea rbx, [cmds]
.c: mov rsi, [rbx]
    test rsi, rsi
    jz .usage
    mov rdi, [r13 + 8]
    call streq
    test eax, eax
    jnz .run
    add rbx, 24
    jmp .c
.run:
    mov rax, [rbx + 16]         ; argomenti richiesti (oltre all'opzione)
    add rax, 2
    cmp r12, rax
    jb .usage
    call [rbx + 8]
    push rax
    call out_flush
    pop rdi
    SYS 231
.usage:
    lea rsi, [m_usage]
    call out_cstr
    mov al, 10
    call out_char
    call out_flush
    mov edi, 2
    SYS 231
.gui:
    xor edi, edi                ; mailto: dalla riga di comando
    cmp r12, 2
    jb .g1
    mov rdi, [r13 + 8]
.g1: call pw_main
    xor edi, edi
    SYS 231

section .rodata
cmds:   dq o_saluta, c_saluta, 2, o_elenca, c_elenca, 0, o_leggi, c_leggi, 2, o_html, c_html, 2
        dq o_cerca, c_cerca, 2, o_salva, c_salva, 3, o_segna, c_segna, 3, o_elimina, c_elimina, 2
        dq o_invia, c_invia, 1, o_mime, c_mime, 1, o_shot, c_shot, 3, 0
section .text

; streq: rdi, rsi stringhe C -> eax = 1 se uguali
streq:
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

; arg: ecx = indice -> rax = argv[i]
arg:
    mov rax, [argv_]
    mov rax, [rax + rcx * 8]
    ret

; atoi: rdi = stringa C -> eax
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

cpy:                            ; rdi = destinazione, rsi = stringa C -> rdi sul terminatore
    mov al, [rsi]
    mov [rdi], al
    test al, al
    jz .r
    inc rsi
    inc rdi
    jmp cpy
.r: ret

; find_home: home_dir = $HOME (o /root); cfg_path = $LIBELLULA_CONF o ~/.config/libellula/conti
find_home:
    lea rdi, [s_home]
    call env_get
    test rax, rax
    jz .def
    cmp byte [rax], 0
    jne .h
.def: lea rax, [s_root]
.h: lea rdi, [home_dir]
    mov rsi, rax
    call cpy
    lea rdi, [s_confenv]
    call env_get
    test rax, rax
    jz .std
    lea rdi, [cfg_path]
    mov rsi, rax
    jmp cpy
.std:
    lea rdi, [cfg_path]
    lea rsi, [home_dir]
    call cpy
    lea rsi, [s_cfgrel]
    call cpy
    lea rsi, [s_conti]
    jmp cpy

; ac_ptr: eax = indice -> rax = conto
ac_ptr:
    imul eax, eax, AC_SIZE
    lea rcx, [acc]
    add rax, rcx
    ret

; ac_init: eax = indice -> conto vuoto con i campi che puntano ai suoi spazi
ac_init:
    push rbx
    push r12
    mov r12d, eax
    call ac_ptr
    mov rbx, rax
    mov rdi, rax
    xor eax, eax
    mov ecx, AC_SIZE / 8
    rep stosq
    imul eax, r12d, NFIELD * FSLOT
    lea rcx, [acc_str]
    add rax, rcx
    xor ecx, ecx
.l: mov [rbx + rcx * 8], rax
    mov byte [rax], 0
    add rax, FSLOT
    inc ecx
    cmp ecx, NFIELD
    jb .l
    imul eax, r12d, 3 * FSLOT
    lea rcx, [acc_spec]
    add rax, rcx
    mov [rbx + AC_SENT], rax
    mov byte [rax], 0
    add rax, FSLOT
    mov [rbx + AC_TRASH], rax
    mov byte [rax], 0
    add rax, FSLOT
    mov [rbx + AC_DRAFTS], rax
    mov byte [rax], 0
    mov dword [rbx + AC_IPORT], 993
    mov dword [rbx + AC_SPORT], 465
    pop r12
    pop rbx
    ret

; ============================================================================
;  File dei conti
; ============================================================================
cfg_load:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov dword [acc_n], 0
    lea rdi, [cfg_path]
    call file_load
    test rax, rax
    jz .o
    mov r12, rax
    lea r13, [rax + rdx]
    mov r15d, -1                ; conto in corso
.line:
    cmp r12, r13
    jae .o
    mov rbx, r12                ; riga rbx..r14
.f: cmp r12, r13
    jae .fe
    cmp byte [r12], 10
    je .fe
    inc r12
    jmp .f
.fe: mov r14, r12
    mov byte [r12], 0
    inc r12
.t0: cmp rbx, r14               ; spazi in testa
    jae .line
    cmp byte [rbx], ' '
    ja .t1
    inc rbx
    jmp .t0
.t1: cmp r14, rbx               ; spazi in coda (e \r)
    jbe .line
    cmp byte [r14 - 1], ' '
    ja .t2
    dec r14
    mov byte [r14], 0
    jmp .t1
.t2: cmp byte [rbx], '#'
    je .line
    mov rdi, rbx
    lea rsi, [s_sect]
    call streq
    test eax, eax
    jz .kv
    mov eax, [acc_n]
    cmp eax, ACC_MAX
    jae .o
    mov r15d, eax
    inc dword [acc_n]
    call ac_init
    jmp .line
.kv: test r15d, r15d
    js .line
    ; chiave = valore
    mov rcx, rbx
.k: cmp rcx, r14
    jae .line
    cmp byte [rcx], '='
    je .k1
    inc rcx
    jmp .k
.k1: mov rdx, rcx               ; fine della chiave (spazi via)
.k2: cmp rdx, rbx
    jbe .line
    cmp byte [rdx - 1], ' '
    ja .k3
    dec rdx
    jmp .k2
.k3: mov byte [rdx], 0
    lea rsi, [rcx + 1]
.v: cmp byte [rsi], ' '
    jne .v1
    inc rsi
    jmp .v
.v1: push rsi
    lea r8, [cfgkeys]
.kk: mov rsi, [r8]
    test rsi, rsi
    jz .kn
    mov rdi, rbx
    push r8
    call streq
    pop r8
    test eax, eax
    jnz .kf
    add r8, 24
    jmp .kk
.kn: pop rsi
    jmp .line
.kf: pop rsi
    mov eax, r15d
    push rsi
    push r8
    call ac_ptr
    pop r8
    pop rsi
    mov rcx, [r8 + 8]
    cmp qword [r8 + 16], 0
    jne .num
    mov rdi, [rax + rcx]
    mov edx, FSLOT - 1
.cp: mov r9b, [rsi]
    test r9b, r9b
    jz .cpe
    mov [rdi], r9b
    inc rsi
    inc rdi
    dec edx
    jnz .cp
.cpe: mov byte [rdi], 0
    jmp .line
.num: push rax
    push rcx
    mov rdi, rsi
    call atoi
    pop rcx
    pop rdx
    mov [rdx + rcx], eax
    jmp .line
.o: ; utente vuoto = indirizzo
    xor ebx, ebx
.u: cmp ebx, [acc_n]
    jae .ud
    mov eax, ebx
    call ac_ptr
    mov rdi, [rax + AC_USER]
    cmp byte [rdi], 0
    jne .un
    mov rsi, [rax + AC_ADDR]
    call cpy
.un: inc ebx
    jmp .u
.ud: pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; cfg_save: scrive tutti i conti (cartella 0700, file 0600) -> eax = 0 o < 0
cfg_save:
    push rbx
    push r12
    lea rdi, [pathbuf]          ; la cartella
    lea rsi, [cfg_path]
    call cpy
    lea rax, [pathbuf]
.sl: cmp rdi, rax
    jbe .mk
    dec rdi
    cmp byte [rdi], '/'
    jne .sl
    mov byte [rdi], 0
.mk: lea rdi, [pathbuf]
    mov esi, 0o700
    call mkdir_p
    lea rdi, [p_tmp]
    call sb_clr
    lea rdi, [p_tmp]
    lea rsi, [s_cfghead]
    call sb_cs
    xor ebx, ebx
.a: cmp ebx, [acc_n]
    jae .w
    lea rdi, [p_tmp]
    mov esi, 10
    call sb_ch
    lea rdi, [p_tmp]
    lea rsi, [s_sect]
    call sb_cs
    lea rdi, [p_tmp]
    mov esi, 10
    call sb_ch
    mov eax, ebx
    call ac_ptr
    mov r12, rax
    lea r8, [cfgkeys]
.k: mov rsi, [r8]
    test rsi, rsi
    jz .an
    push r8
    lea rdi, [p_tmp]
    call sb_cs
    lea rdi, [p_tmp]
    lea rsi, [s_eq]
    call sb_cs
    mov r8, [rsp]
    mov rcx, [r8 + 8]
    cmp qword [r8 + 16], 0
    jne .kn
    mov rsi, [r12 + rcx]
    lea rdi, [p_tmp]
    call sb_cs
    jmp .ke
.kn: mov esi, [r12 + rcx]
    lea rdi, [p_tmp]
    call sb_num
.ke: lea rdi, [p_tmp]
    mov esi, 10
    call sb_ch
    pop r8
    add r8, 24
    jmp .k
.an: inc ebx
    jmp .a
.w: lea rdi, [cfg_path]
    mov rsi, [p_tmp]
    mov rdx, [p_tmp + 8]
    mov ecx, 0o600
    call file_save
    push rax
    lea rdi, [cfg_path]         ; se c'era gia' con altri permessi
    mov esi, 0o600
    SYS 90
    pop rax
    pop r12
    pop rbx
    ret

; prov_fill: rdi = conto -> se i server sono vuoti, quelli del provider (dal dominio) o imap./smtp.dominio
prov_fill:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, [rbx + AC_ADDR]
.at: mov al, [r12]
    test al, al
    jz .o
    inc r12
    cmp al, '@'
    jne .at
    lea r13, [provs]
.p: cmp byte [r13], 0
    je .gen
    mov rdi, r12
    mov rsi, r13
    call streq_ci
    test eax, eax
    jnz .hit
    call .skip                  ; dominio, imap, smtp, porte
    call .skip
    call .skip
    add r13, 4
    jmp .p
.hit:
    call .skip
    mov rdi, [rbx + AC_IHOST]
    cmp byte [rdi], 0
    jne .h1
    mov rsi, r13
    call cpy
.h1: call .skip
    mov rdi, [rbx + AC_SHOST]
    cmp byte [rdi], 0
    jne .h2
    mov rsi, r13
    call cpy
.h2: call .skip
    movzx eax, word [r13]
    mov [rbx + AC_IPORT], eax
    movzx eax, word [r13 + 2]
    mov [rbx + AC_SPORT], eax
    jmp .o
.gen:
    mov rdi, [rbx + AC_IHOST]
    cmp byte [rdi], 0
    jne .g1
    lea rsi, [s_imapdot]
    call cpy
    mov rsi, r12
    call cpy
.g1: mov rdi, [rbx + AC_SHOST]
    cmp byte [rdi], 0
    jne .o
    lea rsi, [s_smtpdot]
    call cpy
    mov rsi, r12
    call cpy
.o: pop r13
    pop r12
    pop rbx
    ret
.skip:
    mov rdi, r13
    call cstr_len
    lea r13, [r13 + rax + 1]
    ret

streq_ci:                       ; rdi, rsi stringhe C -> eax = 1 se uguali (maiuscole ignorate)
    push rdi
    push rsi
    call cstr_len
    mov rdx, rax
    mov rdi, [rsp]
    call cstr_len
    pop rsi
    pop rdi
    cmp rax, rdx
    jne .n
    jmp ci_eqn
.n: xor eax, eax
    ret

; ============================================================================
;  Utilita' per i comandi
; ============================================================================
prl:                            ; rsi = stringa C, poi a capo
    call out_cstr
    mov al, 10
    jmp out_char

; cur_acc: -> rax = conto scelto ($LIBELLULA_CONTO, se no il primo); esce se non ce ne sono
cur_acc:
    lea rdi, [s_contoenv]
    call env_get
    xor ecx, ecx
    test rax, rax
    jz .z
    mov rdi, rax
    call atoi
    mov ecx, eax
.z: cmp ecx, [acc_n]
    jb .ok
    lea rsi, [m_noacc]
    call out_cstr
    lea rsi, [cfg_path]
    call out_cstr
    lea rsi, [m_noacc2]
    call prl
    call out_flush
    mov edi, 3
    SYS 231
.ok: mov eax, ecx
    jmp ac_ptr

; die_err: rsi = messaggio -> stampa "errore: ..." ed esce con 1
die_err:
    push rsi
    lea rsi, [m_err]
    call out_cstr
    pop rsi
    test rsi, rsi
    jz .n
    call out_cstr
.n: mov al, 10
    call out_char
    call out_flush
    mov edi, 1
    SYS 231

; login: -> conto aperto (esce se non va)
login:
    call cur_acc
    push rax
    mov rdi, rax
    call fold_ac_set
    pop rdi
    call im_open
    test eax, eax
    jz .r
    mov rsi, [im_errmsg]
    jmp die_err
.r: ret

; sel_arg: ecx = indice dell'argomento con la cartella -> SELECT (esce se non va)
sel_arg:
    call arg
    mov rdi, rax
    call im_select
    test eax, eax
    jz .r
    mov rsi, [im_errmsg]
    jmp die_err
.r: ret

; pr_entries: stampa i record di im_out
pr_entries:
    push rbx
    push r12
    mov rbx, [im_out]
    mov r12, rbx
    add r12, [im_out + 8]
.l: cmp rbx, r12
    jae .o
    mov eax, [rbx + ER_UID]
    call out_num
    mov al, ' '
    call out_char
    mov eax, [rbx + ER_FLAGS]
    mov al, '-'
    test dword [rbx + ER_FLAGS], MF_SEEN
    jz .f1
    mov al, 'L'
.f1: call out_char
    mov al, '-'
    test dword [rbx + ER_FLAGS], MF_ATT
    jz .f2
    mov al, 'A'
.f2: call out_char
    mov al, '-'
    test dword [rbx + ER_FLAGS], MF_FLAG
    jz .f3
    mov al, '*'
.f3: call out_char
    mov al, ' '
    call out_char
    lea rsi, [rbx + ER_STR]
    call .str
    call .str
    call .str
    mov al, 10
    call out_char
    mov eax, [rbx + ER_LEN]
    add rbx, rax
    jmp .l
.o: pop r12
    pop rbx
    ret
.str:                           ; rsi = stringa C: la stampa con " | " e passa alla seguente
    push rsi
    call out_cstr
    lea rsi, [l_sep]
    call out_cstr
    mov rdi, [rsp]
    call cstr_len
    pop rsi
    lea rsi, [rsi + rax + 1]
    ret

; hdr_get: rdi = nome (minuscolo), rsi = SB -> valore decodificato aggiunto (intestazioni del messaggio)
hdr_get:
    push rbx
    mov rbx, rsi
    mov rdx, rdi
    mov rdi, [mp_parts + 0]     ; PT_HDR della parte 0
    mov rsi, [mp_parts + 8]
    call mh_find
    test rax, rax
    jz .o
    mov rdi, rbx
    mov rsi, rax
    call hdr_dec
.o: pop rbx
    ret

; pr_hdr: rdi = nome, rsi = etichetta
pr_hdr:
    push rdi
    push rsi
    lea rdi, [p_tmp2]
    call sb_clr
    pop rsi
    call out_cstr
    pop rdi
    lea rsi, [p_tmp2]
    call hdr_get
    mov rsi, [p_tmp2]
    mov rdx, [p_tmp2 + 8]
    call out_str
    mov al, 10
    jmp out_char

; pr_msg: rdi = messaggio, rsi = byte, edx = 1 HTML / 0 testo
pr_msg:
    push rbx
    push r12
    mov r12d, edx
    call mp_parse
    test r12d, r12d
    jz .txt
    lea rdi, [mv_html]
    call sb_clr
    lea rdi, [mv_html]
    call mp_render
    mov rsi, [mv_html]
    mov rdx, [mv_html + 8]
    call out_str
    mov al, 10
    call out_char
    jmp .o
.txt:
    lea rdi, [h_from]
    lea rsi, [l_from]
    call pr_hdr
    lea rdi, [h_to]
    lea rsi, [l_to]
    call pr_hdr
    lea rdi, [h_cc]
    lea rsi, [l_cc]
    call pr_hdr
    lea rdi, [h_date]
    lea rsi, [l_date]
    call pr_hdr
    lea rdi, [h_subj]
    lea rsi, [l_subj]
    call pr_hdr
    lea rsi, [l_text]
    call prl
    lea rdi, [p_tmp]
    call sb_clr
    lea rdi, [p_tmp]
    call mp_text
    mov rsi, [p_tmp]
    mov rdx, [p_tmp + 8]
    call out_str
    mov al, 10
    call out_char
    ; gli allegati (la resa li sceglie)
    lea rdi, [mv_html]
    call sb_clr
    lea rdi, [mv_html]
    call mp_render
    lea rsi, [l_att]
    call prl
    xor ebx, ebx
.a: cmp ebx, [mp_att_n]
    jae .o
    mov eax, ebx
    call out_num
    mov al, ' '
    call out_char
    mov edi, ebx
    call att_name
    mov rsi, rax
    call out_cstr
    mov al, ' '
    call out_char
    mov eax, ebx
    lea rcx, [mp_att]
    mov eax, [rcx + rax * 4]
    imul eax, eax, 96
    lea rcx, [mp_parts]
    mov rsi, [rcx + rax + 32]   ; PT_TYPE
    call out_cstr
    mov al, ' '
    call out_char
    mov edi, ebx
    call att_size
    call out_num
    mov al, 10
    call out_char
    inc ebx
    jmp .a
.o: pop r12
    pop rbx
    ret

; att_name: edi = allegato -> rax = nome (stringa C; "allegato-N" se non ne ha)
att_name:
    lea rcx, [mp_att]
    mov eax, [rcx + rdi * 4]
    mov edx, eax
    imul eax, eax, 96
    lea rcx, [mp_parts]
    mov rax, [rcx + rax + 40]   ; PT_NAME
    test rax, rax
    jz .gen
    cmp byte [rax], 0
    je .gen
    ret
.gen:
    push rdx
    lea rdi, [att_gen]
    lea rsi, [s_allegato]
    call cpy
    pop rax
    push rdi
    call u2s
    pop rdi
    mov rsi, rax
    mov rcx, rdx
    rep movsb
    mov byte [rdi], 0
    lea rax, [att_gen]
    ret
section .rodata
s_allegato: db "allegato-", 0
section .bss
att_gen: resb 32
section .text

; att_size: edi = allegato -> rax = byte decodificati
att_size:
    lea rcx, [mp_att]
    mov eax, [rcx + rdi * 4]
    push rax
    lea rdi, [p_tmp2]
    call sb_clr
    pop rdi
    lea rsi, [p_tmp2]
    call mp_decode
    mov rax, [p_tmp2 + 8]
    ret

; att_save: edi = allegato, rsi = cartella (0 = ~/Scaricati) -> eax = 0 e pathbuf = percorso, o < 0
;   (non sovrascrive: nome-1, nome-2...)
att_save:
    push rbx
    push r12
    push r13
    push r14
    mov ebx, edi
    mov r12, rsi
    lea rdi, [pathbuf]
    test r12, r12
    jnz .d
    lea rsi, [home_dir]
    call cpy
    lea rsi, [s_scar]
    call cpy
    jmp .d1
.d: mov rsi, r12
    call cpy
.d1: push rdi
    lea rdi, [pathbuf]
    mov esi, 0o755
    call mkdir_p
    pop rdi
    mov byte [rdi], '/'
    inc rdi
    mov r13, rdi                ; inizio del nome
    push rdi
    mov edi, ebx
    call att_name
    pop rdi
    mov rsi, rax
.cp: mov al, [rsi]              ; niente '/' nel nome
    test al, al
    jz .cpe
    cmp al, '/'
    jne .cp1
    mov al, '_'
.cp1: mov [rdi], al
    inc rsi
    inc rdi
    jmp .cp
.cpe: mov byte [rdi], 0
    mov r14, rdi                ; fine del nome
    lea rdi, [p_tmp2]
    call sb_clr
    lea rcx, [mp_att]
    mov edi, [rcx + rbx * 4]
    lea rsi, [p_tmp2]
    call mp_decode
    xor ebx, ebx                ; tentativo
.try:
    lea rdi, [pathbuf]
    mov esi, 0xC1               ; O_WRONLY | O_CREAT | O_EXCL
    mov edx, 0o644
    SYS 2
    cmp eax, -17                ; EEXIST: un altro nome
    jne .open
    inc ebx
    cmp ebx, 100
    jae .fail
    ; nome-N.ext: prima dell'ultimo '.'
    mov rdi, r14
    mov rcx, r14
.dot: cmp rcx, r13
    jbe .nodot
    dec rcx
    cmp byte [rcx], '.'
    jne .dot
    jmp .ins
.nodot: mov rcx, r14
.ins:
    ; si riscrive da rcx: "-N" + estensione salvata
    push rcx
    lea rdi, [att_gen]
    mov rsi, rcx
    call cpy                    ; estensione (o "")
    pop rdi
    mov byte [rdi], '-'
    inc rdi
    mov eax, ebx
    push rdi
    call u2s
    pop rdi
    mov rsi, rax
    mov rcx, rdx
    rep movsb
    lea rsi, [att_gen]
    call cpy
    ; il nome base per il prossimo giro: si toglie "-N" (semplice: si ricomincia dall'originale)
    mov r14, rdi
    ; (per i giri seguenti la base contiene gia' -N: va bene, i nomi restano distinti)
    jmp .try
.open:
    test eax, eax
    js .fail
    push rax
    mov edi, eax
    mov rsi, [p_tmp2]
    mov rdx, [p_tmp2 + 8]
    call wr_all
    pop rdi
    push rax
    SYS 3
    pop rax
    jmp .o
.fail:
    mov eax, -1
.o: pop r14
    pop r13
    pop r12
    pop rbx
    ret
global pathbuf

; ============================================================================
;  Cartelle speciali
; ============================================================================
; fold_special: rdi = conto -> AC_SENT/TRASH/DRAFTS dai record di im_out (SPECIAL-USE o nomi noti)
fold_special:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov rax, [rbx + AC_SENT]
    mov byte [rax], 0
    mov rax, [rbx + AC_TRASH]
    mov byte [rax], 0
    mov rax, [rbx + AC_DRAFTS]
    mov byte [rax], 0
    ; prima i flag
    mov r12, [im_out]
    mov r13, r12
    add r13, [im_out + 8]
.f: cmp r12, r13
    jae .names
    mov eax, [r12 + FR_FLAGS]
    lea rsi, [r12 + FR_STR]
    test eax, FF_SENT
    jz .f1
    mov rdi, [rbx + AC_SENT]
    call cpy
.f1: lea rsi, [r12 + FR_STR]
    mov eax, [r12 + FR_FLAGS]
    test eax, FF_TRASH
    jz .f2
    mov rdi, [rbx + AC_TRASH]
    call cpy
.f2: lea rsi, [r12 + FR_STR]
    mov eax, [r12 + FR_FLAGS]
    test eax, FF_DRAFTS
    jz .f3
    mov rdi, [rbx + AC_DRAFTS]
    call cpy
.f3: mov eax, [r12 + FR_LEN]
    add r12, rax
    jmp .f
.names:                         ; poi per nome, se manca
    mov rdi, [rbx + AC_SENT]
    lea rsi, [sp_sent]
    mov edx, FF_SENT
    call .byname
    mov rdi, [rbx + AC_TRASH]
    lea rsi, [sp_trash]
    mov edx, FF_TRASH
    call .byname
    mov rdi, [rbx + AC_DRAFTS]
    lea rsi, [sp_drafts]
    mov edx, FF_DRAFTS
    call .byname
    pop r13
    pop r12
    pop rbx
    ret
.byname:                        ; rdi = destinazione, rsi = nomi, edx = flag da dare
    cmp byte [rdi], 0
    jne .bn_r
    push r14
    push r15
    push rbp
    mov r14, rdi
    mov r15, rsi
    mov ebp, edx
    mov r12, [im_out]
.bl: cmp r12, r13
    jae .bn_o
    ; ultimo pezzo del nome da mostrare
    lea rdi, [r12 + FR_STR]
    call cstr_len
    lea rsi, [r12 + FR_STR + rax + 1]   ; nome da mostrare
    mov rdi, rsi
    movzx ecx, byte [r12 + FR_DELIM]
.lp: mov al, [rdi]
    test al, al
    jz .lpe
    inc rdi
    test ecx, ecx
    jz .lp
    cmp al, cl
    jne .lp
    mov rsi, rdi
    jmp .lp
.lpe: mov rdx, r15
.nl: cmp byte [rdx], 0
    je .bn
    mov rdi, rsi
    push rsi
    push rdx
    mov rsi, rdx
    call streq_ci
    pop rdx
    pop rsi
    test eax, eax
    jnz .hit
    mov rdi, rdx
    push rsi
    call cstr_len
    pop rsi
    lea rdx, [rdx + rax + 1]
    jmp .nl
.hit: or [r12 + FR_FLAGS], ebp
    mov rdi, r14
    lea rsi, [r12 + FR_STR]
    call cpy
    jmp .bn_o
.bn: mov eax, [r12 + FR_LEN]
    add r12, rax
    jmp .bl
.bn_o: pop rbp
    pop r15
    pop r14
.bn_r: ret

; fold_ac_set: rdi = conto (per i comandi che devono conoscere le cartelle speciali: si fa piu' tardi)
fold_ac_set:
    ret

; ============================================================================
;  Comandi senza finestra
; ============================================================================
; --saluta SERVER PORTA: TLS (implicito su 993/465, STARTTLS su 143/587/25) e saluto, nessun accesso
c_saluta:
    push rbx
    push r12
    mov ecx, 3
    call arg
    mov rdi, rax
    call atoi
    mov ebx, eax
    mov ecx, 2
    call arg
    mov r12, rax
    mov edi, ebx
    call starttls_port
    mov edx, eax
    xor edx, 1
    mov rdi, r12
    mov esi, ebx
    call cn_open
    test eax, eax
    jnz .err
    call cn_line
    test rax, rax
    jz .err
    push rax
    push rax
    lea rsi, [m_greet]
    call out_cstr
    pop rsi
    call prl
    mov rax, [rsp]              ; "* OK" = IMAP, "220" = SMTP
    cmp byte [rax], '*'
    jne .smtp
    cmp dword [cn_tls], 0
    je .imaps
    jmp .imap
.smtp:
    ; SMTP: EHLO (e STARTTLS se in chiaro)
    lea rdi, [s_ehlo]
    call send_cs
    call pr_smtp
    cmp dword [cn_tls], 0       ; gia' cifrato (465): basta
    jne .quit
    lea rdi, [s_starttls_s]
    call send_cs
    call pr_smtp
    mov rdi, r12
    call cn_starttls
    test eax, eax
    jnz .err
    lea rdi, [s_ehlo]
    call send_cs
    call pr_smtp
.quit:
    lea rdi, [s_quit]
    call send_cs
    jmp .ok
.imaps:
    lea rdi, [s_starttls_i]
    call send_cs
    call cn_line
    test rax, rax
    jz .err
    mov rsi, rax
    call prl
    mov rdi, r12
    call cn_starttls
    test eax, eax
    jnz .err
.imap:
    lea rdi, [s_capcmd]
    call send_cs
.il: call cn_line
    test rax, rax
    jz .err
    mov rsi, rax
    push rax
    call prl
    pop rax
    cmp byte [rax], 'a'
    jne .il
    lea rdi, [s_logout]
    call send_cs
.ok: call cn_close
    lea rsi, [m_tlsok]
    call prl
    xor eax, eax
    pop rcx
    pop r12
    pop rbx
    ret
.err:
    mov rsi, [cn_err]
    jmp die_err
section .rodata
s_starttls_s: db "STARTTLS", 13, 10, 0
s_starttls_i: db "s STARTTLS", 13, 10, 0
m_tlsok: db "TLS e certificato: ok", 0
section .text

send_cs:
    push rdi
    call cstr_len
    mov rsi, rax
    pop rdi
    jmp cn_send

pr_smtp:                        ; stampa la risposta SMTP (righe "250-" fino a "250 ")
.l: call cn_line
    test rax, rax
    jz .r
    push rax
    mov rsi, rax
    call prl
    pop rax
    cmp byte [rax + 3], '-'
    je .l
.r: ret

; --elenca [CARTELLA] [N]
c_elenca:
    push rbx
    call login
    call im_list
    test eax, eax
    jnz .err
    call cur_acc
    mov rdi, rax
    call fold_special
    ; le cartelle
    mov rbx, [im_out]
.f: mov rax, [im_out]
    add rax, [im_out + 8]
    cmp rbx, rax
    jae .fd
    lea rsi, [m_cart]
    call out_cstr
    mov eax, [rbx + FR_FLAGS]
    call out_num
    mov al, ' '
    call out_char
    lea rsi, [rbx + FR_STR]
    call out_cstr
    lea rsi, [l_sep]
    call out_cstr
    lea rdi, [rbx + FR_STR]
    call cstr_len
    lea rsi, [rbx + FR_STR + rax + 1]
    call prl
    mov eax, [rbx + FR_LEN]
    add rbx, rax
    jmp .f
.fd: call cur_acc
    mov rbx, rax
    lea rsi, [m_spec]
    call out_cstr
    mov rsi, [rbx + AC_SENT]
    call out_cstr
    lea rsi, [l_sep]
    call out_cstr
    mov rsi, [rbx + AC_TRASH]
    call out_cstr
    lea rsi, [l_sep]
    call out_cstr
    mov rsi, [rbx + AC_DRAFTS]
    call prl
    ; la cartella
    lea rdi, [s_inbox]
    cmp qword [argc_], 3
    jb .s
    mov ecx, 2
    call arg
    mov rdi, rax
.s: call im_select
    test eax, eax
    jnz .err
    lea rsi, [m_exists]
    call out_cstr
    mov eax, [im_exists]
    call out_num
    lea rsi, [m_uidv]
    call out_cstr
    mov eax, [im_uidv]
    call out_num
    mov al, 10
    call out_char
    mov ebx, 20
    cmp qword [argc_], 4
    jb .n
    mov ecx, 3
    call arg
    mov rdi, rax
    call atoi
    mov ebx, eax
.n: mov esi, [im_exists]
    test esi, esi
    jz .done
    mov edi, esi
    sub edi, ebx
    inc edi
    cmp edi, 1
    jge .h
    mov edi, 1
.h: call im_hdrs
    test eax, eax
    jnz .err
    call pr_entries
.done:
    call im_close
    xor eax, eax
    pop rbx
    ret
.err:
    mov rsi, [im_errmsg]
    jmp die_err
section .rodata
m_cart: db "cartella ", 0
m_spec: db "speciali: ", 0
section .text

; body_arg: login, SELECT argv[2], corpo dell'UID argv[3] -> rax, rdx
body_arg:
    call login
    mov ecx, 2
    call sel_arg
    mov ecx, 3
    call arg
    mov rdi, rax
    call atoi
    mov edi, eax
    call im_body
    push rax
    push rdx
    test eax, eax
    pop rdx
    pop rax
    test rdx, rdx
    jnz .ok
    lea rsi, [m_nomsg]
    jmp die_err
.ok:
    ; copia fuori da im_resp
    push rax
    push rdx
    lea rdi, [mv_sb]
    call sb_clr
    pop rdx
    pop rsi
    lea rdi, [mv_sb]
    call sb_add
    mov rax, [mv_sb]
    mov rdx, [mv_sb + 8]
    ret
section .rodata
m_nomsg: db "messaggio non trovato", 0
section .text

c_leggi:
    call body_arg
    mov rdi, rax
    mov rsi, rdx
    xor edx, edx
    call pr_msg
    call im_close
    xor eax, eax
    ret

c_html:
    call body_arg
    mov rdi, rax
    mov rsi, rdx
    mov edx, 1
    call pr_msg
    call im_close
    xor eax, eax
    ret

c_mime:
    mov ecx, 2
    call arg
    mov rdi, rax
    call file_load
    test rax, rax
    jnz .ok
    lea rsi, [m_nofile]
    jmp die_err
.ok: mov rdi, rax
    mov rsi, rdx
    xor edx, edx
    cmp qword [argc_], 4
    jb .t
    mov edx, 1
.t: call pr_msg
    xor eax, eax
    ret

c_cerca:
    push rbx
    call login
    mov ecx, 2
    call sel_arg
    mov ecx, 3
    call arg
    mov rbx, rax
    mov rdi, rax
    call cstr_len
    mov rsi, rax
    mov rdi, rbx
    call im_search
    test eax, eax
    jnz .err
    push rdx
    lea rsi, [m_found]
    call out_cstr
    pop rax
    call out_num
    mov al, 10
    call out_char
    test eax, eax
    jz .d
    ; im_out = "u1,u2,..." -> copia e FETCH
    lea rdi, [p_tmp2]
    call sb_clr
    lea rdi, [p_tmp2]
    mov rsi, [im_out]
    mov rdx, [im_out + 8]
    call sb_add
    lea rdi, [p_tmp2]
    call sb_z
    cmp qword [p_tmp2 + 8], 0
    je .d
    mov rdi, [p_tmp2]
    call im_hdrs_uid
    test eax, eax
    jnz .err
    call pr_entries
.d: call im_close
    xor eax, eax
    pop rbx
    ret
.err:
    mov rsi, [im_errmsg]
    jmp die_err

c_salva:
    call body_arg
    mov rdi, rax
    mov rsi, rdx
    call mp_parse
    lea rdi, [mv_html]
    call sb_clr
    lea rdi, [mv_html]
    call mp_render
    mov ecx, 4
    call arg
    mov rdi, rax
    call atoi
    cmp eax, [mp_att_n]
    jb .ok
    lea rsi, [m_noatt]
    jmp die_err
.ok: push rax
    xor esi, esi
    cmp qword [argc_], 6
    jb .d
    mov ecx, 5
    call arg
    mov rsi, rax
.d: pop rdi
    call att_save
    test eax, eax
    jz .s
    lea rsi, [m_nofile]
    jmp die_err
.s: lea rsi, [m_saved]
    call out_cstr
    lea rsi, [pathbuf]
    call prl
    call im_close
    xor eax, eax
    ret

c_segna:
    push rbx
    call login
    mov ecx, 2
    call sel_arg
    mov ecx, 3
    call arg
    mov rdi, rax
    call atoi
    mov ebx, eax
    mov ecx, 4
    call arg
    xor esi, esi
    cmp byte [rax], '+'
    jne .m
    mov esi, 1
.m: mov edi, ebx
    lea rdx, [s_seen]
    call im_flag
    test eax, eax
    jnz .err
    lea rsi, [m_ok]
    call prl
    call im_close
    xor eax, eax
    pop rbx
    ret
.err:
    mov rsi, [im_errmsg]
    jmp die_err

c_elimina:
    push rbx
    call login
    call im_list
    test eax, eax
    jnz .err
    call cur_acc
    mov rbx, rax
    mov rdi, rax
    call fold_special
    mov ecx, 2
    call sel_arg
    mov ecx, 3
    call arg
    mov rdi, rax
    call atoi
    mov edi, eax
    mov rsi, [rbx + AC_TRASH]
    cmp byte [rsi], 0
    je .nt
    push rdi
    push rsi
    mov ecx, 2                  ; gia' nel cestino: via davvero
    call arg
    mov rdi, rax
    mov rsi, [rsp]
    call streq
    pop rsi
    pop rdi
    test eax, eax
    jz .tr
.nt: xor esi, esi
.tr: call im_trash
    test eax, eax
    jnz .err
    lea rsi, [m_ok]
    call prl
    call im_close
    xor eax, eax
    pop rbx
    ret
.err:
    mov rsi, [im_errmsg]
    jmp die_err

c_shot:
    jmp pw_shot

; ============================================================================
;  Bozze
; ============================================================================
; Formato (il file che ninfea modifica):
;   # righe di commento
;   A: indirizzi, separati da virgole
;   Cc: ...
;   Ccn: ...
;   Oggetto: ...
;   Allegati: percorsi, separati da virgole
;   In-Reply-To: / References: (nelle risposte)
;   <riga vuota>
;   testo
; draft_parse: rdi = testo (modificabile, con lo zero finale), rsi = byte -> mb_* (mb_from/mb_name
;   restano a chi chiama); rcpt_sb = destinatari (A, Cc, Ccn), eax = quanti
draft_parse:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    lea r12, [rdi + rsi]
    lea rax, [empty]
    mov [mb_to], rax
    mov [mb_cc], rax
    mov [mb_subj], rax
    mov [mb_atts], rax
    mov [mb_irt], rax
    mov [mb_refs], rax
    mov [mb_body], rax
    mov qword [d_bccp], rax
.line:
    cmp rbx, r12
    jae .nobody
    mov r13, rbx                ; fine della riga
.f: cmp r13, r12
    jae .fe
    cmp byte [r13], 10
    je .fe
    inc r13
    jmp .f
.fe: ; riga vuota (o solo \r): comincia il testo
    mov rax, r13
    sub rax, rbx
    jz .body
    cmp rax, 1
    jne .h
    cmp byte [rbx], 13
    je .body
.h: mov byte [r13], 0
    cmp r13, rbx
    jbe .h0
    cmp byte [r13 - 1], 13
    jne .h0
    mov byte [r13 - 1], 0
.h0: cmp byte [rbx], '#'
    je .next
    lea r8, [dkeys]
.k: mov rsi, [r8]
    test rsi, rsi
    jz .next
    mov rdi, rbx
    mov rdx, r13
    sub rdx, rbx
    push r8
    call ci_starts
    pop r8
    test eax, eax
    jnz .kf
    add r8, 16
    jmp .k
.kf: mov rdi, [r8]
    push r8
    call cstr_len
    pop r8
    lea rsi, [rbx + rax]
.sp: cmp byte [rsi], ' '
    jne .sp1
    inc rsi
    jmp .sp
.sp1: mov rdi, [r8 + 8]
    mov [rdi], rsi
.next:
    lea rbx, [r13 + 1]
    jmp .line
.body:
    lea rax, [r13 + 1]
    cmp rax, r12
    jbe .b1
    mov rax, r12
.b1: mov [mb_body], rax
.nobody:
    lea rdi, [rcpt_sb]
    call sb_clr
    xor ebx, ebx
    mov rdi, [mb_to]
    call .al
    mov rdi, [mb_cc]
    call .al
    mov rdi, [d_bccp]
    call .al
    lea rdi, [rcpt_sb]
    call sb_z
    mov eax, ebx
    pop r13
    pop r12
    pop rbx
    ret
.al: push rdi
    call cstr_len
    mov rsi, rax
    pop rdi
    lea rdx, [rcpt_sb]
    call addr_list
    add ebx, eax
    ret
section .rodata
empty: db 0
dkeys: dq d_to, mb_to, d_cc, mb_cc, d_bcc, d_bccp, d_subj, mb_subj, d_att, mb_atts, d_irt, mb_irt
       dq d_refs, mb_refs, 0
section .bss
d_bccp: resq 1
section .text

; draft_rcpt: -> rax = destinatari (righe), per chi invia
draft_rcpt:
    mov rax, [rcpt_sb]
    ret

; --invia BOZZA: compone, invia con SMTP e copia in Inviata con APPEND
c_invia:
    push rbx
    push r12
    call cur_acc
    mov rbx, rax
    mov ecx, 2
    call arg
    mov rdi, rax
    call file_load
    test rax, rax
    jnz .ld
    lea rsi, [m_nofile]
    jmp die_err
.ld: mov rdi, rax
    mov rsi, rdx
    call draft_parse
    test eax, eax
    jnz .hasr
    lea rsi, [m_norcpt]
    jmp die_err
.hasr:
    mov rax, [rbx + AC_ADDR]
    mov [mb_from], rax
    mov rax, [rbx + AC_NAME]
    mov [mb_name], rax
    call msg_build
    test eax, eax
    jz .built
    mov rsi, [sm_errmsg]
    jmp die_err
.built:
    mov rdi, rbx
    mov rsi, [rbx + AC_ADDR]
    mov rdx, [rcpt_sb]
    mov rcx, [mb_msg]
    mov r8, [mb_msg + 8]
    call smtp_send
    test eax, eax
    jz .sent
    mov rsi, [sm_errmsg]
    jmp die_err
.sent:
    ; copia in Inviata
    mov rdi, rbx
    call im_open
    test eax, eax
    jnz .nocopy
    call im_list
    test eax, eax
    jnz .nocopy
    mov rdi, rbx
    call fold_special
    mov rdi, [rbx + AC_SENT]
    cmp byte [rdi], 0
    je .nocopy
    mov rsi, [mb_msg]
    mov rdx, [mb_msg + 8]
    call im_append
    test eax, eax
    jnz .err
    lea rsi, [m_sent]
    call out_cstr
    mov rsi, [rbx + AC_SENT]
    call prl
    call im_close
    xor eax, eax
    pop r12
    pop rbx
    ret
.nocopy:
    lea rsi, [m_nosent]
    call prl
    xor eax, eax
    pop r12
    pop rbx
    ret
.err:
    mov rsi, [im_errmsg]
    jmp die_err
section .rodata
m_norcpt: db "nessun destinatario (riga A:)", 0
section .text

; ============================================================================
;  Processo di servizio (uno per conto): esegue le richieste della finestra
; ============================================================================
; wk_start: edi = conto -> eax = socket per parlargli (o < 0), edx = pid
wk_start:
    push rbx
    push r12
    sub rsp, 16
    mov ebx, edi
    mov edi, 1                  ; AF_UNIX
    mov esi, 0x80001            ; SOCK_STREAM | SOCK_CLOEXEC
    xor edx, edx
    mov r10, rsp
    SYS 53                      ; socketpair
    test eax, eax
    js .o
    SYS 57                      ; fork
    test eax, eax
    js .o
    jz .child
    mov r12d, eax
    mov edi, [rsp + 4]
    SYS 3
    mov eax, [rsp]
    mov edx, r12d
    jmp .o
.child:
    mov edi, [rsp]
    SYS 3
    mov edi, [wk_close_fd]      ; la connessione Wayland della finestra
    test edi, edi
    js .c1
    SYS 3
.c1:
    mov eax, [rsp + 4]
    mov [wk_fd], eax
    mov edi, ebx
    call wk_main                ; non torna
.o: add rsp, 16
    pop r12
    pop rbx
    ret

; rd_all: rdi = buffer, rsi = byte -> eax = 0 o < 0 (dal socket della finestra)
rd_all:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
.l: test r12, r12
    jz .ok
    mov edi, [wk_fd]
    mov rsi, rbx
    mov rdx, r12
    SYS 0
    cmp rax, -4
    je .l
    test rax, rax
    jle .err
    add rbx, rax
    sub r12, rax
    jmp .l
.ok: xor eax, eax
    jmp .o
.err:
    mov eax, -1
.o: pop r12
    pop rbx
    ret

; wk_reply: edi = tipo, esi = esito, rdx = messaggio d'errore (o 0), rcx = dati, r8 = byte
;   [dd byte][dd tipo|0x80][dd gen][dd esito][messaggio\0][dati]
wk_reply:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov ebx, edi
    mov r12d, esi
    mov r13, rdx
    mov r14, rcx
    mov r15, r8
    lea rdi, [wk_rep]
    call sb_clr
    lea rdi, [wk_rep]
    lea rsi, [zero16]
    mov edx, 16
    call sb_add
    mov rax, [wk_rep]
    mov ecx, ebx
    or ecx, 0x80
    mov [rax + 4], ecx
    mov ecx, [wk_gen]
    mov [rax + 8], ecx
    mov [rax + 12], r12d
    test r13, r13
    jz .nm
    lea rdi, [wk_rep]
    mov rsi, r13
    call sb_cs
.nm: lea rdi, [wk_rep]
    xor esi, esi
    call sb_ch
    test r15, r15
    jz .nd
    lea rdi, [wk_rep]
    mov rsi, r14
    mov rdx, r15
    call sb_add
.nd: mov rax, [wk_rep]
    mov rcx, [wk_rep + 8]
    mov [rax], ecx
    mov edi, [wk_fd]
    mov rsi, rax
    mov rdx, rcx
    call wr_all
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
section .rodata
zero16: times 16 db 0
section .text

; wk_main: edi = conto
wk_main:
    mov eax, edi
    call ac_ptr
    mov r15, rax                ; il conto (per tutta la vita del processo)
    mov dword [wk_ok], 0
    mov byte [wk_sel], 0
    sub rsp, 16                 ; SIGPIPE ignorato
    mov qword [rsp], 1
    mov qword [rsp + 8], 0
    mov edi, 13
    mov rsi, rsp
    xor edx, edx
    mov r10d, 8
    SYS 13
    add rsp, 16
.loop:
    ; aspetta una richiesta; collegato e con una cartella: NOOP ogni 60 s (nuova posta)
    sub rsp, 16
    mov eax, [wk_fd]
    mov [rsp], eax
    mov dword [rsp + 4], 1
    mov rdi, rsp
    mov esi, 1
    mov edx, -1
    cmp dword [wk_ok], 0
    je .p
    cmp byte [wk_sel], 0
    je .p
    mov edx, 60000
.p: SYS 7
    add rsp, 16
    test eax, eax
    jnz .req
    ; nessuna richiesta: NOOP
    mov ebx, [im_exists]
    call im_noop
    test eax, eax
    jz .nn
    mov dword [wk_ok], 0
    call cn_close
    jmp .loop
.nn: cmp [im_exists], ebx
    je .loop
    mov dword [wk_gen], 0
    mov eax, [im_exists]
    mov [wk_hdr], eax
    mov edi, R_EXISTS
    xor esi, esi
    xor edx, edx
    lea rcx, [wk_hdr]
    mov r8d, 4
    call wk_reply
    jmp .loop
.req:
    lea rdi, [wk_hdr]
    mov esi, 12
    call rd_all
    test eax, eax
    jnz .exit
    lea rdi, [wk_req]
    call sb_clr
    mov eax, [wk_hdr]
    sub eax, 12
    jb .exit
    mov rbx, rax
    mov rdi, [wk_req]
    mov rsi, rax
    call rd_all
    test eax, eax
    jnz .exit
    mov [wk_req + 8], rbx
    lea rdi, [wk_req]
    call sb_z
    mov eax, [wk_hdr + 8]
    mov [wk_gen], eax
    mov r14d, 2                 ; tentativi (se la connessione era caduta)
.again:
    cmp dword [wk_ok], 0
    jne .conn
    mov rdi, r15
    call im_open
    test eax, eax
    jnz .openfail
    mov dword [wk_ok], 1
    cmp byte [wk_sel], 0
    je .conn
    lea rdi, [wk_sel]
    call im_select
.conn:
    call wk_do
    cmp eax, -1                 ; rete: ci si ricollega e si riprova una volta
    jne .loop
    mov dword [wk_ok], 0
    call cn_close
    dec r14d
    jnz .again
    mov edi, [wk_hdr + 4]
    mov esi, -1
    mov rdx, [im_errmsg]
    xor ecx, ecx
    xor r8d, r8d
    call wk_reply
    jmp .loop
.openfail:
    mov edi, [wk_hdr + 4]
    mov esi, eax
    mov rdx, [im_errmsg]
    xor ecx, ecx
    xor r8d, r8d
    call wk_reply
    jmp .loop
.exit:
    xor edi, edi
    SYS 231

; wk_do: esegue la richiesta (wk_hdr, wk_req) -> eax = -1 se la rete e' caduta (non risponde), se no 0
wk_do:
    push rbx
    push r12
    mov ebx, [wk_hdr + 4]
    mov r12, [wk_req]
    cmp ebx, Q_LIST
    je .list
    cmp ebx, Q_SELECT
    je .select
    cmp ebx, Q_HDRS
    je .hdrs
    cmp ebx, Q_BODY
    je .body
    cmp ebx, Q_FLAG
    je .flag
    cmp ebx, Q_TRASH
    je .trash
    cmp ebx, Q_SEARCH
    je .search
    cmp ebx, Q_SEND
    je .send
    cmp ebx, Q_NOOP
    je .noop
    xor eax, eax
    jmp .o
.list:
    call im_list
    test eax, eax
    js .net
    mov rcx, [im_out]
    mov r8, [im_out + 8]
    jmp .rep
.select:
    lea rdi, [wk_sel]
    mov rsi, r12
    call cpy
    mov rdi, r12
    call im_select
    test eax, eax
    js .net
    jz .s1
    mov byte [wk_sel], 0
.s1: lea rcx, [wk_hdr]
    mov edx, [im_exists]
    mov [rcx], edx
    mov edx, [im_uidv]
    mov [rcx + 4], edx
    mov edx, [im_uidnext]
    mov [rcx + 8], edx
    mov r8d, 12
    jmp .rep
.hdrs:
    mov edi, [r12]
    mov esi, [r12 + 4]
    call im_hdrs
    test eax, eax
    js .net
    mov rcx, [im_out]
    mov r8, [im_out + 8]
    jmp .rep
.body:
    mov edi, [r12]
    call im_body
    test ecx, ecx
    js .net
    jnz .bfail
    mov rcx, rax
    mov r8, rdx
    xor eax, eax
    test r8, r8
    jnz .rep
    lea rax, [m_nomsg]
    mov [im_errmsg], rax
    mov eax, 1
    jmp .rep
.bfail:
    mov eax, ecx
    jmp .rep0
.flag:
    mov edi, [r12]
    mov esi, [r12 + 4]
    lea rdx, [r12 + 8]
    call im_flag
    test eax, eax
    js .net
    xor r8d, r8d
    jmp .rep
.trash:
    mov edi, [r12]
    lea rsi, [r12 + 4]
    cmp byte [rsi], 0
    jne .t1
    xor esi, esi
.t1: call im_trash
    test eax, eax
    js .net
    xor r8d, r8d
    jmp .rep
.search:
    mov rdi, r12
    mov rsi, [wk_req + 8]
    call im_search
    test eax, eax
    js .net
    jnz .rep0
    test edx, edx
    jz .empty
    lea rdi, [p_tmp2]
    call sb_clr
    lea rdi, [p_tmp2]
    mov rsi, [im_out]
    mov rdx, [im_out + 8]
    call sb_add
    lea rdi, [p_tmp2]
    call sb_z
    mov rdi, [p_tmp2]
    call im_hdrs_uid
    test eax, eax
    js .net
    mov rcx, [im_out]
    mov r8, [im_out + 8]
    jmp .rep
.empty:
    xor eax, eax
    xor r8d, r8d
    jmp .rep
.noop:
    call im_noop
    test eax, eax
    js .net
    lea rcx, [wk_hdr]
    mov edx, [im_exists]
    mov [rcx], edx
    mov r8d, 4
    jmp .rep
.send:                          ; mittente\0 destinatari\0 inviata\0 messaggio
    call wk_send
    jmp .o
.rep0:
    xor r8d, r8d
.rep:
    mov esi, eax
    xor edx, edx
    test eax, eax
    jz .r1
    mov rdx, [im_errmsg]
.r1: mov edi, ebx
    call wk_reply
    xor eax, eax
    jmp .o
.net:
    mov eax, -1
.o: pop r12
    pop rbx
    ret

; wk_send: l'SMTP in un processo figlio (il TLS di girino ha uno stato solo: quello dell'IMAP resta),
;   poi APPEND nella cartella Inviata
wk_send:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 16
    mov rbx, [wk_req]           ; mittente
    mov rdi, rbx
    call cstr_len
    lea r12, [rbx + rax + 1]    ; destinatari
    mov rdi, r12
    call cstr_len
    lea r13, [r12 + rax + 1]    ; cartella Inviata
    mov rdi, r13
    call cstr_len
    lea r14, [r13 + rax + 1]    ; messaggio
    mov rdi, rsp                ; pipe per l'esito
    xor esi, esi
    SYS 293
    test eax, eax
    js .fail
    SYS 57
    test eax, eax
    js .fail
    jnz .parent
    mov edi, [rsp]
    SYS 3
    mov rdi, r15
    mov rsi, rbx
    mov rdx, r12
    mov rcx, r14
    mov r8, [wk_req]
    add r8, [wk_req + 8]
    sub r8, r14
    call smtp_send
    mov ebx, eax
    test eax, eax
    jz .cok
    mov rdi, [sm_errmsg]
    call cstr_len
    mov edi, [rsp + 4]
    mov rsi, [sm_errmsg]
    mov rdx, rax
    call wr_all
.cok: mov edi, ebx
    and edi, 0xFF
    SYS 231
.parent:
    push rax
    mov edi, [rsp + 8 + 4]
    SYS 3
    lea rdi, [p_tmp2]
    call sb_clr
.rd: mov edi, [rsp + 8]
    mov rsi, [p_tmp2]
    add rsi, [p_tmp2 + 8]
    mov edx, 4096
    SYS 0
    test rax, rax
    jle .rdd
    add [p_tmp2 + 8], rax
    jmp .rd
.rdd: mov edi, [rsp + 8]
    SYS 3
    lea rdi, [p_tmp2]
    call sb_z
    pop rdi                     ; aspetta il figlio
    sub rsp, 16
    lea rsi, [rsp]
    mov dword [rsi], 0
    xor edx, edx
    xor r10d, r10d
    SYS 61
    mov eax, [rsp]
    add rsp, 16
    shr eax, 8
    and eax, 0xFF
    test eax, eax
    jnz .smtpfail
    ; APPEND (se c'e' la cartella)
    cmp byte [r13], 0
    je .ok
    cmp dword [wk_ok], 0
    je .ok
    mov rdi, r13
    mov rsi, r14
    mov rdx, [wk_req]
    add rdx, [wk_req + 8]
    sub rdx, r14
    call im_append
    test eax, eax
    jz .ok
    mov edi, Q_SEND
    mov esi, 2                  ; inviato, ma la copia non e' riuscita
    mov rdx, [im_errmsg]
    xor ecx, ecx
    xor r8d, r8d
    call wk_reply
    jmp .o
.ok: mov edi, Q_SEND
    xor esi, esi
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call wk_reply
    jmp .o
.smtpfail:
    mov edi, Q_SEND
    mov esi, 1
    mov rdx, [p_tmp2]
    xor ecx, ecx
    xor r8d, r8d
    call wk_reply
    jmp .o
.fail:
    mov edi, Q_SEND
    mov esi, 1
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call wk_reply
.o: xor eax, eax
    add rsp, 16
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
