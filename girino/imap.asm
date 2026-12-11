; =============================================================================
;  Libellula - imap.asm: client IMAP4rev1 (RFC 3501)
;    TLS implicito (993) o STARTTLS (143); AUTHENTICATE PLAIN (con SASL-IR se c'e') o LOGIN;
;    LIST con SPECIAL-USE, SELECT, FETCH di ENVELOPE/FLAGS/INTERNALDATE/RFC822.SIZE/BODYSTRUCTURE
;    a blocchi, BODY.PEEK[], STORE, MOVE (o COPY + \Deleted + EXPUNGE), SEARCH, APPEND, NOOP.
;  Le risposte si leggono intere (letterali {n} compresi) in im_resp, poi si analizzano con
;  un lettore di simboli (tk_next). I risultati per l'interfaccia vanno in im_out (posta.inc).
; =============================================================================
bits 64
default rel
%include "g.inc"
%include "posta.inc"

extern cn_open, cn_starttls, cn_send, cn_sendsb, cn_line, cn_readn, cn_close, cn_err
extern sb_new, sb_add, sb_cs, sb_ch, sb_num, sb_z, sb_clr, ci_eqn, ci_starts, ci_find, lc_byte, u2s
extern hdr_dec, utf7_dec, b64_enc, cstr_len, starttls_port

global im_open, im_close, im_select, im_hdrs, im_hdrs_uid, im_body, im_flag, im_trash, im_search
global im_append, im_noop, im_list, im_caps, im_text, im_out, im_exists, im_uidv, im_uidnext, im_resp
global im_cmd, im_cmdsb, im_errmsg

T_EOL       equ 0
T_ATOM      equ 1
T_STR       equ 2
T_NIL       equ 3
T_LP        equ 4
T_RP        equ 5
T_END       equ 6

section .bss
im_caps:    resd 1
im_tagn:    resd 1
im_exists:  resd 1
im_uidv:    resd 1
im_uidnext: resd 1
im_resp:    resq 3
im_cmdsb:   resq 3
im_wire:    resq 3
im_out:     resq 3
im_tmp:     resq 3
im_tmp2:    resq 3
im_text:    resb 512            ; testo della risposta finale (OK/NO/BAD ...)
im_tag:     resb 16
im_errmsg:  resq 1              ; messaggio per l'utente dell'ultimo errore
tk_p:       resq 1
tk_e:       resq 1
tk_s:       resq 1              ; valore del simbolo
tk_n:       resq 1
tk_q:       resd 1              ; 1 = stringa fra virgolette (puo' avere \)
e_seq:      resd 1
e_uid:      resd 1
e_flags:    resd 1
e_size:     resd 1
e_date:     resb 32
e_from:     resq 3              ; SB
e_subj:     resq 3              ; SB
im_bodyp:   resq 1
im_bodyn:   resq 1

section .rodata
c_cap:      db "CAPABILITY", 0
c_starttls: db "STARTTLS", 0
c_login:    db "LOGIN ", 0
c_auth:     db "AUTHENTICATE PLAIN", 0
c_select:   db "SELECT ", 0
c_list:     db 'LIST "" "*"', 0
c_fetch:    db "FETCH ", 0
c_ufetch:   db "UID FETCH ", 0
c_items:    db " (UID FLAGS INTERNALDATE RFC822.SIZE ENVELOPE BODYSTRUCTURE)", 0
c_peek:     db " BODY.PEEK[]", 0
c_ustore:   db "UID STORE ", 0
c_addf:     db " +FLAGS.SILENT (", 0
c_remf:     db " -FLAGS.SILENT (", 0
c_umove:    db "UID MOVE ", 0
c_ucopy:    db "UID COPY ", 0
c_uexp:     db "UID EXPUNGE ", 0
c_expunge:  db "EXPUNGE", 0
c_search:   db "UID SEARCH CHARSET UTF-8 TEXT ", 0
c_searcha:  db "UID SEARCH TEXT ", 0
c_append:   db "APPEND ", 0
c_appf:     db " (\Seen)", 0
c_noop:     db "NOOP", 0
c_logout:   db "LOGOUT", 0
f_deleted:  db "\Deleted", 0
k_auth_plain: db "AUTH=PLAIN", 0
k_logindis: db "LOGINDISABLED", 0
k_move:     db "MOVE", 0
k_uidplus:  db "UIDPLUS", 0
k_idle:     db "IDLE", 0
k_special:  db "SPECIAL-USE", 0
k_litplus:  db "LITERAL+", 0
k_saslir:   db "SASL-IR", 0
k_starttls: db "STARTTLS", 0
k_nil:      db "NIL", 0
k_fetch:    db "FETCH", 0
k_exists:   db "EXISTS", 0
k_expunge:  db "EXPUNGE", 0
k_list:     db "LIST", 0
k_search:   db "SEARCH", 0
k_uid:      db "UID", 0
k_flags:    db "FLAGS", 0
k_idate:    db "INTERNALDATE", 0
k_size:     db "RFC822.SIZE", 0
k_env:      db "ENVELOPE", 0
k_bs:       db "BODYSTRUCTURE", 0
k_body:     db "BODY[", 0
k_uidv:     db "[UIDVALIDITY ", 0
k_uidn:     db "[UIDNEXT ", 0
k_ok:       db "OK", 0
k_no:       db "NO", 0
k_bye:      db "* BYE", 0
k_preauth:  db "* PREAUTH", 0
k_attach:   db "attachment", 0
k_mixed:    db "MIXED", 0
k_inbox:    db "INBOX", 0
fl_seen:    db "\Seen", 0
fl_answ:    db "\Answered", 0
fl_flag:    db "\Flagged", 0
fl_del:     db "\Deleted", 0
fl_draft:   db "\Draft", 0
ff_tab:     dq k_nosel, FF_NOSEL, k_nonex, FF_NOSEL, k_sent, FF_SENT, k_trash, FF_TRASH, k_drafts, FF_DRAFTS
            dq k_junk, FF_JUNK, k_arch, FF_ARCH, k_all, FF_ALL, 0, 0
k_nosel:    db "\Noselect", 0
k_nonex:    db "\NonExistent", 0
k_sent:     db "\Sent", 0
k_trash:    db "\Trash", 0
k_drafts:   db "\Drafts", 0
k_junk:     db "\Junk", 0
k_arch:     db "\Archive", 0
k_all:      db "\All", 0
months:     db "JanFebMarAprMayJunJulAugSepOctNovDec"
crlf:       db 13, 10, 0
m_greet:    db "Il server non ha salutato come un server IMAP.", 0
m_nostls:   db "Il server ha rifiutato STARTTLS.", 0
m_proto:    db "Risposta IMAP non valida.", 0
m_login:    db "Accesso rifiutato: ", 0
m_nologin:  db "Il server non accetta il login con password (LOGINDISABLED senza AUTH=PLAIN).", 0
m_no:       db "Il server ha risposto: ", 0

section .text

; ============================================================================
;  Comandi e risposte
; ============================================================================
sbinit:                         ; gli SB alla prima chiamata
    cmp qword [im_resp], 0
    jne .r
    lea rdi, [im_resp]
    mov esi, 256 << 20
    call sb_new
    lea rdi, [im_cmdsb]
    mov esi, 1 << 20
    call sb_new
    lea rdi, [im_wire]
    mov esi, 128 << 20
    call sb_new
    lea rdi, [im_out]
    mov esi, 64 << 20
    call sb_new
    lea rdi, [im_tmp]
    mov esi, 1 << 20
    call sb_new
    lea rdi, [im_tmp2]
    mov esi, 1 << 20
    call sb_new
    lea rdi, [e_from]
    mov esi, 1 << 20
    call sb_new
    lea rdi, [e_subj]
    mov esi, 1 << 20
    call sb_new
.r: ret

; cmd_start: im_cmdsb = "" (si scrive il comando, poi im_cmd)
cmd_start:
    call sbinit
    lea rdi, [im_cmdsb]
    jmp sb_clr

cmd_cs:                         ; rsi = stringa C da aggiungere al comando
    lea rdi, [im_cmdsb]
    jmp sb_cs

; cmd_q: rsi = stringa C -> aggiunge "stringa" fra virgolette (con \ e " protetti)
cmd_q:
    push rbx
    mov rbx, rsi
    lea rdi, [im_cmdsb]
    mov esi, '"'
    call sb_ch
.l: movzx esi, byte [rbx]
    test esi, esi
    jz .e
    inc rbx
    cmp esi, '"'
    je .esc
    cmp esi, '\'
    jne .p
.esc: push rsi
    lea rdi, [im_cmdsb]
    mov esi, '\'
    call sb_ch
    pop rsi
.p: lea rdi, [im_cmdsb]
    call sb_ch
    jmp .l
.e: lea rdi, [im_cmdsb]
    mov esi, '"'
    call sb_ch
    pop rbx
    ret

cmd_num:                        ; esi = numero
    lea rdi, [im_cmdsb]
    jmp sb_num

; im_send_cmd: manda "tag comando\r\n"
im_send_cmd:
    inc dword [im_tagn]
    lea rdi, [im_tag]
    mov byte [rdi], 'L'
    inc rdi
    mov eax, [im_tagn]
    push rdi
    call u2s
    pop rdi
    mov rsi, rax
    mov rcx, rdx
    rep movsb
    mov byte [rdi], 0
    lea rdi, [im_wire]
    call sb_clr
    lea rdi, [im_wire]
    lea rsi, [im_tag]
    call sb_cs
    lea rdi, [im_wire]
    mov esi, ' '
    call sb_ch
    lea rdi, [im_wire]
    mov rsi, [im_cmdsb]
    mov rdx, [im_cmdsb + 8]
    call sb_add
    lea rdi, [im_wire]
    lea rsi, [crlf]
    call sb_cs
    lea rdi, [im_wire]
    jmp cn_sendsb

; im_read: legge le risposte fino a quella col nostro tag (o a una richiesta di continuazione "+")
;   -> eax = 0 OK, 1 NO, 2 BAD, 3 continuazione, -1 rete; im_resp = risposte senza tag, im_text = testo
im_read:
    push rbx
    push r12
    lea rdi, [im_resp]
    call sb_clr
    lea rdi, [im_tag]
    call cstr_len
    mov rbx, rax
.line:
    call cn_line
    test rax, rax
    jz .net
    mov r12, rax
    cmp byte [r12], '+'
    je .cont
    mov rdi, r12
    mov rsi, rdx
    push rdx
    lea rdi, [im_tag]           ; il tag e' in testa?
    mov rsi, r12
    mov rdx, rbx
    call tag_eq
    pop rdx
    test eax, eax
    jnz .tagged
.untagged:                      ; riga (e letterali che la continuano) in im_resp
    lea rdi, [im_resp]
    mov rsi, r12
    call sb_add
    mov rax, [im_resp]
    add rax, [im_resp + 8]
    cmp byte [rax - 1], '}'
    jne .eol
    ; {n} alla fine: seguono n byte
    lea rsi, [rax - 1]
    xor ecx, ecx
    mov r8d, 1
.dg: dec rsi
    movzx edx, byte [rsi]
    cmp edx, '+'
    je .dg
    cmp edx, '{'
    je .dgd
    sub edx, '0'
    cmp edx, 9
    ja .eol
    imul edx, r8d
    add ecx, edx
    imul r8d, r8d, 10
    jmp .dg
.dgd:
    push rcx
    lea rdi, [im_resp]
    lea rsi, [crlf]
    call sb_cs
    pop rsi
    lea rdi, [im_resp]
    call cn_readn
    test eax, eax
    jnz .net
    call cn_line                ; il resto della riga
    test rax, rax
    jz .net
    mov r12, rax
    jmp .untagged
.eol:
    lea rdi, [im_resp]
    lea rsi, [crlf]
    call sb_cs
    jmp .line
.cont:
    mov eax, 3
    jmp .o
.tagged:
    lea rsi, [r12 + rbx + 1]    ; "OK ..." / "NO ..." / "BAD ..."
    lea rdi, [im_text]
    mov ecx, 500
.cp: mov al, [rsi]
    test al, al
    jz .cpd
    mov [rdi], al
    inc rsi
    inc rdi
    dec ecx
    jnz .cp
.cpd: mov byte [rdi], 0
    lea rdi, [im_resp]
    call sb_z
    call scan_exists
    movzx eax, byte [r12 + rbx + 1]
    or eax, 0x20
    cmp eax, 'o'
    je .ok
    cmp eax, 'n'
    je .no
    mov eax, 2
    jmp .o
.ok: xor eax, eax
    jmp .o
.no: mov eax, 1
    jmp .o
.net:
    mov eax, -1
.o: pop r12
    pop rbx
    ret

; tag_eq: rdi = tag, rsi = riga, rdx = lunghezza del tag -> eax = 1 se la riga comincia con "tag "
tag_eq:
    xor ecx, ecx
.l: cmp rcx, rdx
    jae .sp
    mov al, [rsi + rcx]
    cmp al, [rdi + rcx]
    jne .n
    inc rcx
    jmp .l
.sp: cmp byte [rsi + rcx], ' '
    jne .n
    mov eax, 1
    ret
.n: xor eax, eax
    ret

; im_cmd: manda il comando in im_cmdsb e legge la risposta -> eax come im_read; im_errmsg se non OK
im_cmd:
    call im_send_cmd
    test eax, eax
    jnz .net
    call im_read
    jmp set_err
.net:
    mov eax, -1
    jmp set_err

; set_err: eax = esito -> im_errmsg (la stringa del server o della rete); eax invariato
set_err:
    test eax, eax
    jz .r
    push rax
    js .net
    lea rax, [im_text]
    mov [im_errmsg], rax
    pop rax
    ret
.net:
    mov rax, [cn_err]
    mov [im_errmsg], rax
    pop rax
.r: ret

; im_cmd_lit: im_cmdsb = comando fino al letterale; rdi = dati, rsi = byte -> manda "{n}" e i dati
im_cmd_lit:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    lea rdi, [im_cmdsb]
    mov esi, '{'
    call sb_ch
    lea rdi, [im_cmdsb]
    mov rsi, r12
    call sb_num
    test dword [im_caps], CAP_LITPLUS
    jz .wait
    lea rdi, [im_cmdsb]
    mov esi, '+'
    call sb_ch
    lea rdi, [im_cmdsb]
    mov esi, '}'
    call sb_ch
    lea rdi, [im_cmdsb]
    lea rsi, [crlf]
    call sb_cs
    lea rdi, [im_cmdsb]
    mov rsi, rbx
    mov rdx, r12
    call sb_add
    call im_cmd
    jmp .o
.wait:
    lea rdi, [im_cmdsb]
    mov esi, '}'
    call sb_ch
    call im_send_cmd
    test eax, eax
    jnz .net
    call im_read
    cmp eax, 3
    jne .done
    mov rdi, rbx
    mov rsi, r12
    call cn_send
    test eax, eax
    jnz .net
    lea rdi, [crlf]
    mov esi, 2
    call cn_send
    test eax, eax
    jnz .net
    call im_read
.done:
    call set_err
    jmp .o
.net:
    mov eax, -1
    call set_err
.o: pop r12
    pop rbx
    ret

; scan_exists: cerca "* n EXISTS" e "* n EXPUNGE" nelle risposte -> im_exists
scan_exists:
    push rbx
    mov rax, [im_resp]
    mov [tk_p], rax
    add rax, [im_resp + 8]
    mov [tk_e], rax
.line:
    call tk_next
    cmp eax, T_END
    je .o
    cmp eax, T_ATOM
    jne .skip
    call tk_next
    cmp eax, T_ATOM
    jne .skip
    call tk_num
    jc .skip
    mov ebx, eax
    call tk_next
    cmp eax, T_ATOM
    jne .skip
    lea rsi, [k_exists]
    call tk_is
    jz .ne
    mov [im_exists], ebx
    jmp .skip
.ne: lea rsi, [k_expunge]
    call tk_is
    jz .skip
    cmp dword [im_exists], 0
    je .skip
    dec dword [im_exists]
.skip:
    call tk_eol
    jmp .line
.o: pop rbx
    ret

; ============================================================================
;  Simboli delle risposte
; ============================================================================
; tk_next: -> eax = T_*; tk_s, tk_n = valore (atomi e stringhe)
tk_next:
    mov rsi, [tk_p]
    mov rdx, [tk_e]
.sp: cmp rsi, rdx
    jae .end
    movzx eax, byte [rsi]
    cmp eax, ' '
    jne .ns
    inc rsi
    jmp .sp
.ns: cmp eax, 13
    je .eol
    cmp eax, 10
    je .eol
    cmp eax, '('
    je .lp
    cmp eax, ')'
    je .rp
    cmp eax, '"'
    je .q
    cmp eax, '{'
    je .lit
    ; atomo (con [...] dentro, spazi compresi)
    mov [tk_s], rsi
    xor ecx, ecx
.a: cmp rsi, rdx
    jae .ae
    movzx eax, byte [rsi]
    cmp eax, '['
    jne .a1
    inc ecx
.a1: cmp eax, ']'
    jne .a2
    dec ecx
.a2: test ecx, ecx
    jnz .an
    cmp eax, ' '
    je .ae
    cmp eax, '('
    je .ae
    cmp eax, ')'
    je .ae
.an: cmp eax, 13
    je .ae
    cmp eax, 10
    je .ae
    inc rsi
    jmp .a
.ae: mov [tk_p], rsi
    sub rsi, [tk_s]
    mov [tk_n], rsi
    mov dword [tk_q], 0
    cmp rsi, 3
    jne .atom
    mov rdi, [tk_s]
    mov rdx, 3
    lea rsi, [k_nil]
    call ci_starts
    test eax, eax
    jz .atom
    mov eax, T_NIL
    ret
.atom:
    mov eax, T_ATOM
    ret
.eol:
    inc rsi
    cmp eax, 13
    jne .e1
    cmp rsi, rdx
    jae .e1
    cmp byte [rsi], 10
    jne .e1
    inc rsi
.e1: mov [tk_p], rsi
    mov eax, T_EOL
    ret
.lp: inc rsi
    mov [tk_p], rsi
    mov eax, T_LP
    ret
.rp: inc rsi
    mov [tk_p], rsi
    mov eax, T_RP
    ret
.q: inc rsi
    mov [tk_s], rsi
.q1: cmp rsi, rdx
    jae .qe
    movzx eax, byte [rsi]
    cmp eax, '\'
    jne .q2
    add rsi, 2
    jmp .q1
.q2: cmp eax, '"'
    je .qe
    inc rsi
    jmp .q1
.qe: mov rax, rsi
    sub rax, [tk_s]
    mov [tk_n], rax
    inc rsi
    cmp rsi, rdx
    jbe .qe1
    mov rsi, rdx
.qe1: mov [tk_p], rsi
    mov dword [tk_q], 1
    mov eax, T_STR
    ret
.lit:                           ; {n}\r\n e n byte
    inc rsi
    xor ecx, ecx
.l1: cmp rsi, rdx
    jae .end
    movzx eax, byte [rsi]
    inc rsi
    cmp eax, '}'
    je .l2
    sub eax, '0'
    cmp eax, 9
    ja .l1
    imul rcx, rcx, 10
    add rcx, rax
    jmp .l1
.l2: cmp rsi, rdx
    jae .l3
    cmp byte [rsi], 13
    jne .l2a
    inc rsi
.l2a: cmp rsi, rdx
    jae .l3
    cmp byte [rsi], 10
    jne .l3
    inc rsi
.l3: mov [tk_s], rsi
    add rsi, rcx
    cmp rsi, rdx
    jbe .l4
    mov rsi, rdx
.l4: mov [tk_p], rsi
    sub rsi, [tk_s]
    mov [tk_n], rsi
    mov dword [tk_q], 0
    mov eax, T_STR
    ret
.end:
    mov [tk_p], rdx
    mov eax, T_END
    ret

; tk_eol: salta fino alla fine della riga (simboli compresi, letterali interi)
tk_eol:
    call tk_next
    cmp eax, T_EOL
    je .r
    cmp eax, T_END
    jne tk_eol
.r: ret

; tk_skipv: eax = simbolo appena letto -> salta il valore (le liste intere)
tk_skipv:
    cmp eax, T_LP
    jne .r
    push rbx
    mov ebx, 1
.l: call tk_next
    cmp eax, T_LP
    jne .l1
    inc ebx
.l1: cmp eax, T_RP
    jne .l2
    dec ebx
    jz .e
.l2: cmp eax, T_EOL
    je .e
    cmp eax, T_END
    jne .l
.e: pop rbx
.r: ret

; tk_is: rsi = parola (stringa C) -> ZF = 0 se il simbolo e' uguale (senza badare alle maiuscole)
tk_is:
    push rsi
    mov rdi, rsi
    call cstr_len
    pop rsi
    cmp rax, [tk_n]
    jne .n
    mov rdi, [tk_s]
    mov rdx, rax
    call ci_eqn
    test eax, eax
    ret
.n: xor eax, eax
    test eax, eax
    ret

; tk_num: -> eax = numero del simbolo (CF se non e' un numero)
tk_num:
    mov rsi, [tk_s]
    mov rcx, [tk_n]
    test rcx, rcx
    jz .no
    xor eax, eax
.l: movzx edx, byte [rsi]
    sub edx, '0'
    cmp edx, 9
    ja .no
    imul eax, eax, 10
    add eax, edx
    inc rsi
    dec rcx
    jnz .l
    clc
    ret
.no: stc
    ret

; tk_val: -> rsi = valore senza le \ delle virgolette (im_tmp), rdx = byte
tk_val:
    cmp dword [tk_q], 0
    jne .q
    mov rsi, [tk_s]
    mov rdx, [tk_n]
    ret
.q: push rbx
    push r12
    lea rdi, [im_tmp]
    call sb_clr
    mov rbx, [tk_s]
    mov r12, rbx
    add r12, [tk_n]
.l: cmp rbx, r12
    jae .e
    movzx esi, byte [rbx]
    inc rbx
    cmp esi, '\'
    jne .p
    cmp rbx, r12
    jae .e
    movzx esi, byte [rbx]
    inc rbx
.p: lea rdi, [im_tmp]
    call sb_ch
    jmp .l
.e: mov rsi, [im_tmp]
    mov rdx, [im_tmp + 8]
    pop r12
    pop rbx
    ret

; resp_start: il lettore all'inizio di im_resp
resp_start:
    mov rax, [im_resp]
    mov [tk_p], rax
    add rax, [im_resp + 8]
    mov [tk_e], rax
    ret

; ============================================================================
;  Connessione e accesso
; ============================================================================
; im_open: rdi = conto -> eax = 0, -1 rete (cn_err), 1 accesso rifiutato o altro errore (im_errmsg)
im_open:
    push rbx
    push r12
    mov rbx, rdi
    call sbinit
    mov dword [im_caps], 0
    mov dword [im_exists], 0
    mov edi, [rbx + AC_IPORT]
    call starttls_port
    mov r12d, eax
    mov edx, eax
    xor edx, 1
    mov rdi, [rbx + AC_IHOST]
    mov esi, [rbx + AC_IPORT]
    call cn_open
    test eax, eax
    jnz .net
    call cn_line                ; saluto
    test rax, rax
    jz .net
    mov rdi, rax
    lea rsi, [k_ok]
    cmp byte [rdi], '*'
    jne .badg
    cmp byte [rdi + 1], ' '
    jne .badg
    add rdi, 2
    sub rdx, 2
    call ci_starts
    test eax, eax
    jnz .greet
    mov rdi, [cn_err]
    jmp .badg
.greet:
    test r12d, r12d
    jz .caps
    call cmd_start
    lea rsi, [c_starttls]
    call cmd_cs
    call im_cmd
    test eax, eax
    jnz .nostls
    mov rdi, [rbx + AC_IHOST]
    call cn_starttls
    test eax, eax
    jnz .net
.caps:
    call get_caps
    test eax, eax
    jnz .fail
    test dword [im_caps], CAP_PLAIN
    jnz .plain
    test dword [im_caps], CAP_LOGINDIS
    jnz .nologin
    ; LOGIN "utente" "password"
    call cmd_start
    lea rsi, [c_login]
    call cmd_cs
    mov rsi, [rbx + AC_USER]
    call cmd_q
    lea rdi, [im_cmdsb]
    mov esi, ' '
    call sb_ch
    mov rsi, [rbx + AC_PASS]
    call cmd_q
    call im_cmd
    jmp .authd
.plain:                         ; AUTHENTICATE PLAIN base64("\0utente\0password")
    lea rdi, [im_tmp2]
    call sb_clr
    lea rdi, [im_tmp2]
    xor esi, esi
    call sb_ch
    lea rdi, [im_tmp2]
    mov rsi, [rbx + AC_USER]
    call sb_cs
    lea rdi, [im_tmp2]
    xor esi, esi
    call sb_ch
    lea rdi, [im_tmp2]
    mov rsi, [rbx + AC_PASS]
    call sb_cs
    call cmd_start
    lea rsi, [c_auth]
    call cmd_cs
    test dword [im_caps], CAP_SASLIR
    jz .noir
    lea rdi, [im_cmdsb]
    mov esi, ' '
    call sb_ch
    lea rdi, [im_cmdsb]
    mov rsi, [im_tmp2]
    mov rdx, [im_tmp2 + 8]
    xor ecx, ecx
    call b64_enc
    call im_cmd
    jmp .authd
.noir:
    call im_send_cmd
    test eax, eax
    jnz .net
    call im_read
    cmp eax, 3
    jne .authd0
    lea rdi, [im_wire]
    call sb_clr
    lea rdi, [im_wire]
    mov rsi, [im_tmp2]
    mov rdx, [im_tmp2 + 8]
    xor ecx, ecx
    call b64_enc
    lea rdi, [im_wire]
    lea rsi, [crlf]
    call sb_cs
    lea rdi, [im_wire]
    call cn_sendsb
    test eax, eax
    jnz .net
    call im_read
.authd0:
    call set_err
.authd:
    test eax, eax
    js .net
    jnz .refused
    call get_caps               ; dopo l'accesso le capacita' possono cambiare
    test eax, eax
    jnz .fail
    xor eax, eax
    jmp .o
.refused:
    call login_msg
    mov eax, 1
    jmp .o
.nologin:
    lea rax, [m_nologin]
    mov [im_errmsg], rax
    mov eax, 1
    jmp .o
.nostls:
    lea rax, [m_nostls]
    mov [im_errmsg], rax
    call cn_close
    mov eax, 1
    jmp .o
.badg:
    lea rax, [m_greet]
    mov [im_errmsg], rax
    call cn_close
    mov eax, 1
    jmp .o
.fail:
    js .net
    mov eax, 1
    jmp .o
.net:
    mov rax, [cn_err]
    mov [im_errmsg], rax
    call cn_close
    mov eax, -1
.o: pop r12
    pop rbx
    ret

; login_msg: im_errmsg = "Accesso rifiutato: " + testo del server
login_msg:
    lea rdi, [im_tmp2]
    call sb_clr
    lea rdi, [im_tmp2]
    lea rsi, [m_login]
    call sb_cs
    lea rdi, [im_tmp2]
    lea rsi, [im_text + 3]      ; dopo "NO "
    call sb_cs
    lea rdi, [im_tmp2]
    call sb_z
    mov rax, [im_tmp2]
    mov [im_errmsg], rax
    ret

; get_caps: CAPABILITY -> im_caps
get_caps:
    push rbx
    call cmd_start
    lea rsi, [c_cap]
    call cmd_cs
    call im_cmd
    test eax, eax
    jnz .o
    mov dword [im_caps], 0
    call resp_start
.l: call tk_next
    cmp eax, T_END
    je .ok
    cmp eax, T_ATOM
    jne .l
    lea rbx, [captab]
.c: mov rsi, [rbx]
    test rsi, rsi
    jz .l
    call tk_is
    jz .cn
    mov eax, [rbx + 8]
    or [im_caps], eax
.cn: add rbx, 16
    jmp .c
.ok: xor eax, eax
.o: pop rbx
    ret
section .rodata
captab: dq k_auth_plain, CAP_PLAIN, k_logindis, CAP_LOGINDIS, k_move, CAP_MOVE, k_uidplus, CAP_UIDPLUS
        dq k_idle, CAP_IDLE, k_special, CAP_SPECIAL, k_litplus, CAP_LITPLUS, k_saslir, CAP_SASLIR
        dq k_starttls, CAP_STARTTLS, 0, 0
section .text

im_close:
    call cmd_start
    lea rsi, [c_logout]
    call cmd_cs
    call im_send_cmd
    jmp cn_close

im_noop:
    call cmd_start
    lea rsi, [c_noop]
    call cmd_cs
    jmp im_cmd

; ============================================================================
;  Cartelle
; ============================================================================
; im_list: -> eax esito; im_out = record delle cartelle (FR_*), INBOX per prima
im_list:
    push rbx
    push r12
    push r13
    push r14
    call cmd_start
    lea rsi, [c_list]
    call cmd_cs
    call im_cmd
    test eax, eax
    jnz .o
    lea rdi, [im_out]
    call sb_clr
    xor r14d, r14d              ; passata: 0 solo INBOX, 1 le altre
.pass:
    call resp_start
.line:
    call tk_next
    cmp eax, T_END
    je .pdone
    cmp eax, T_ATOM             ; "*"
    jne .skip
    call tk_next
    cmp eax, T_ATOM
    jne .skip
    lea rsi, [k_list]
    call tk_is
    jz .skip
    call tk_next
    cmp eax, T_LP
    jne .skip
    xor ebx, ebx                ; flag
.fl: call tk_next
    cmp eax, T_RP
    je .fld
    cmp eax, T_ATOM
    jne .skip
    lea r12, [ff_tab]
.ft: mov rsi, [r12]
    test rsi, rsi
    jz .fl
    call tk_is
    jz .ftn
    or ebx, [r12 + 8]
.ftn: add r12, 16
    jmp .ft
.fld:
    call tk_next                ; separatore
    xor r13d, r13d
    cmp eax, T_STR
    jne .nod
    cmp qword [tk_n], 0
    je .nod
    call tk_val
    movzx r13d, byte [rsi]
.nod:
    call tk_next                ; nome
    cmp eax, T_STR
    je .nm
    cmp eax, T_ATOM
    jne .skip
.nm: call tk_val
    ; INBOX (qualunque maiuscola)
    push rsi
    push rdx
    cmp rdx, 5
    jne .ni
    mov rdi, rsi
    lea rsi, [k_inbox]
    call ci_starts
    test eax, eax
    jz .ni
    or ebx, FF_INBOX
.ni: pop rdx
    pop rsi
    test ebx, FF_INBOX
    setnz al
    movzx eax, al
    xor eax, 1
    cmp eax, r14d               ; passata 0: solo INBOX; 1: le altre
    jne .skip
    ; record: lunghezza, flag, separatore, nome, nome da mostrare
    mov r12, [im_out + 8]
    push rsi
    push rdx
    lea rdi, [im_out]
    lea rsi, [z8]
    mov edx, FR_STR
    call sb_add
    mov rax, [im_out]
    add rax, r12
    mov [rax + FR_FLAGS], ebx
    mov [rax + FR_DELIM], r13b
    pop rdx
    pop rsi
    push rsi
    push rdx
    lea rdi, [im_out]
    call sb_add
    lea rdi, [im_out]
    xor esi, esi
    call sb_ch
    pop rdx
    pop rsi
    test ebx, FF_INBOX
    jz .u7
    lea rsi, [k_inbox]          ; "INBOX" e' INBOX comunque si scriva
    mov edx, 5
.u7: lea rdi, [im_out]
    call utf7_dec
    lea rdi, [im_out]
    xor esi, esi
    call sb_ch
    mov rax, [im_out + 8]
    sub rax, r12
    mov rcx, [im_out]
    mov [rcx + r12 + FR_LEN], eax
.skip:
    call tk_eol
    jmp .line
.pdone:
    inc r14d
    cmp r14d, 2
    jb .pass
    xor eax, eax
.o: pop r14
    pop r13
    pop r12
    pop rbx
    ret
section .rodata
z8: times 16 db 0
section .text

; im_select: rdi = nome IMAP -> eax esito; im_exists, im_uidv, im_uidnext
im_select:
    push rbx
    push rdi
    call cmd_start
    lea rsi, [c_select]
    call cmd_cs
    pop rsi
    call cmd_q
    mov dword [im_exists], 0
    mov dword [im_uidv], 0
    mov dword [im_uidnext], 0
    call im_cmd
    test eax, eax
    jnz .o
    call resp_start
.line:
    call tk_next
    cmp eax, T_END
    je .ok
    call tk_next                ; numero o OK
    cmp eax, T_ATOM
    jne .skip
    lea rsi, [k_ok]
    call tk_is
    jz .skip
    call tk_next
    cmp eax, T_ATOM
    jne .skip
    mov rdi, [tk_s]
    mov rdx, [tk_n]
    lea rsi, [k_uidv]
    call ci_starts
    test eax, eax
    jz .un
    mov rsi, [tk_s]
    add rsi, 13
    call parse_n
    mov [im_uidv], eax
    jmp .skip
.un: mov rdi, [tk_s]
    mov rdx, [tk_n]
    lea rsi, [k_uidn]
    call ci_starts
    test eax, eax
    jz .skip
    mov rsi, [tk_s]
    add rsi, 9
    call parse_n
    mov [im_uidnext], eax
.skip:
    call tk_eol
    jmp .line
.ok: xor eax, eax
.o: pop rbx
    ret

parse_n:                        ; rsi = cifre -> eax
    xor eax, eax
.l: movzx ecx, byte [rsi]
    sub ecx, '0'
    cmp ecx, 9
    ja .r
    imul eax, eax, 10
    add eax, ecx
    inc rsi
    jmp .l
.r: ret

; ============================================================================
;  Messaggi
; ============================================================================
; im_hdrs: edi = primo numero, esi = ultimo -> eax esito; im_out = record (ER_*)
im_hdrs:
    push rbx
    push r12
    mov ebx, edi
    mov r12d, esi
    call cmd_start
    lea rsi, [c_fetch]
    call cmd_cs
    mov esi, ebx
    call cmd_num
    lea rdi, [im_cmdsb]
    mov esi, ':'
    call sb_ch
    mov esi, r12d
    call cmd_num
    lea rsi, [c_items]
    call cmd_cs
    call im_cmd
    test eax, eax
    jnz .o
    call parse_fetch
    xor eax, eax
.o: pop r12
    pop rbx
    ret

; im_hdrs_uid: rdi = insieme di UID (stringa C, "1,5,7:9") -> come im_hdrs
im_hdrs_uid:
    push rdi
    call cmd_start
    lea rsi, [c_ufetch]
    call cmd_cs
    pop rsi
    call cmd_cs
    lea rsi, [c_items]
    call cmd_cs
    call im_cmd
    test eax, eax
    jnz .o
    call parse_fetch
    xor eax, eax
.o: ret

; im_body: edi = UID -> eax esito; rax = messaggio (in im_resp), rdx = byte (0 se il server non l'ha dato)
im_body:
    push rbx
    mov ebx, edi
    call cmd_start
    lea rsi, [c_ufetch]
    call cmd_cs
    mov esi, ebx
    call cmd_num
    lea rsi, [c_peek]
    call cmd_cs
    mov qword [im_bodyn], 0
    mov qword [im_bodyp], 0
    call im_cmd
    test eax, eax
    jnz .o
    call parse_fetch
    xor eax, eax
.o: mov ecx, eax                ; ecx = esito
    mov rax, [im_bodyp]
    mov rdx, [im_bodyn]
    pop rbx
    ret

; parse_fetch: le righe "* n FETCH (...)" di im_resp -> record in im_out (e il corpo BODY[], se c'e')
parse_fetch:
    push rbx
    push r12
    push r13
    lea rdi, [im_out]
    call sb_clr
    call resp_start
.line:
    call tk_next
    cmp eax, T_END
    je .o
    cmp eax, T_ATOM
    jne .skip
    call tk_next
    cmp eax, T_ATOM
    jne .skip
    call tk_num
    jc .skip
    mov [e_seq], eax
    call tk_next
    cmp eax, T_ATOM
    jne .skip
    lea rsi, [k_fetch]
    call tk_is
    jz .skip
    call tk_next
    cmp eax, T_LP
    jne .skip
    mov dword [e_uid], 0
    mov dword [e_flags], 0
    mov dword [e_size], 0
    mov byte [e_date], 0
    lea rdi, [e_from]
    call sb_clr
    lea rdi, [e_subj]
    call sb_clr
    xor r13d, r13d              ; 1 = c'era ENVELOPE (record da scrivere)
.item:
    call tk_next
    cmp eax, T_RP
    je .done
    cmp eax, T_ATOM
    jne .skipl
    lea rsi, [k_uid]
    call tk_is
    jnz .uid
    lea rsi, [k_flags]
    call tk_is
    jnz .flags
    lea rsi, [k_idate]
    call tk_is
    jnz .idate
    lea rsi, [k_size]
    call tk_is
    jnz .size
    lea rsi, [k_env]
    call tk_is
    jnz .env
    lea rsi, [k_bs]
    call tk_is
    jnz .bs
    mov rdi, [tk_s]
    mov rdx, [tk_n]
    lea rsi, [k_body]
    call ci_starts
    test eax, eax
    jnz .body
    call tk_next                ; sconosciuto: si salta il valore
    call tk_skipv
    jmp .item
.uid:
    call tk_next
    call tk_num
    mov [e_uid], eax
    jmp .item
.size:
    call tk_next
    call tk_num
    mov [e_size], eax
    jmp .item
.idate:
    call tk_next
    call fmt_date
    jmp .item
.flags:
    call tk_next
    cmp eax, T_LP
    jne .item
.fl: call tk_next
    cmp eax, T_RP
    je .item
    cmp eax, T_ATOM
    jne .skipl
    lea rbx, [mftab]
.ft: mov rsi, [rbx]
    test rsi, rsi
    jz .fl
    call tk_is
    jz .ftn
    mov eax, [rbx + 8]
    or [e_flags], eax
.ftn: add rbx, 16
    jmp .ft
.env:
    mov r13d, 1
    call parse_env
    jmp .item
.bs:                            ; allegati: "attachment" o MIXED da qualche parte
    call tk_next
    cmp eax, T_LP
    jne .item
    mov ebx, 1
.b1: call tk_next
    cmp eax, T_LP
    jne .b2
    inc ebx
    jmp .b1
.b2: cmp eax, T_RP
    jne .b3
    dec ebx
    jz .item
    jmp .b1
.b3: cmp eax, T_EOL
    je .done
    cmp eax, T_END
    je .done
    cmp eax, T_STR
    jne .b1
    lea rsi, [k_attach]
    call tk_is
    jnz .batt
    lea rsi, [k_mixed]
    call tk_is
    jz .b1
.batt:
    or dword [e_flags], MF_ATT
    jmp .b1
.body:
    call tk_next
    cmp eax, T_STR
    jne .item
    mov rax, [tk_s]
    mov [im_bodyp], rax
    mov rax, [tk_n]
    mov [im_bodyn], rax
    jmp .item
.done:
    test r13d, r13d
    jz .skip
    ; record
    mov r12, [im_out + 8]
    lea rdi, [im_out]
    lea rsi, [z8]
    mov edx, ER_STR
    call sb_add
    mov rax, [im_out]
    add rax, r12
    mov ecx, [e_seq]
    mov [rax + ER_SEQ], ecx
    mov ecx, [e_uid]
    mov [rax + ER_UID], ecx
    mov ecx, [e_flags]
    mov [rax + ER_FLAGS], ecx
    mov ecx, [e_size]
    mov [rax + ER_SIZE], ecx
    lea rdi, [im_out]
    lea rsi, [e_date]
    call sb_cs
    lea rdi, [im_out]
    xor esi, esi
    call sb_ch
    lea rdi, [im_out]
    mov rsi, [e_from]
    mov rdx, [e_from + 8]
    call sb_add
    lea rdi, [im_out]
    xor esi, esi
    call sb_ch
    lea rdi, [im_out]
    mov rsi, [e_subj]
    mov rdx, [e_subj + 8]
    call sb_add
    lea rdi, [im_out]
    xor esi, esi
    call sb_ch
    mov rax, [im_out + 8]
    sub rax, r12
    mov rcx, [im_out]
    mov [rcx + r12 + ER_LEN], eax
    jmp .skip
.skipl:
    cmp eax, T_EOL
    je .line
    cmp eax, T_END
    je .o
.skip:
    call tk_eol
    jmp .line
.o: pop r13
    pop r12
    pop rbx
    ret
section .rodata
mftab: dq fl_seen, MF_SEEN, fl_answ, MF_ANSW, fl_flag, MF_FLAG, fl_del, MF_DEL, fl_draft, MF_DRAFT, 0, 0
section .text

; parse_env: dopo "ENVELOPE": (data oggetto da mittente rispondi-a a cc ccn in-reply-to message-id)
parse_env:
    push rbx
    call tk_next
    cmp eax, T_LP
    jne .o
    call tk_next                ; data
    call tk_skipv
    call tk_next                ; oggetto
    cmp eax, T_STR
    jne .nos
    call tk_val
    lea rdi, [e_subj]
    call hdr_dec
.nos:
    call tk_next                ; da: ((nome adl casella dominio) ...)
    cmp eax, T_LP
    jne .rest
    call tk_next
    cmp eax, T_LP
    jne .fend
    call tk_next                ; nome
    cmp eax, T_STR
    jne .noname
    call tk_val
    lea rdi, [e_from]
    call hdr_dec
.noname:
    call tk_next                ; adl
    call tk_next                ; casella
    mov ebx, eax
    cmp qword [e_from + 8], 0
    jne .hn
    cmp ebx, T_STR
    jne .hn
    call tk_val
    lea rdi, [e_from]
    call sb_add
    lea rdi, [e_from]
    mov esi, '@'
    call sb_ch
    call tk_next                ; dominio
    cmp eax, T_STR
    jne .ad
    call tk_val
    lea rdi, [e_from]
    call sb_add
    jmp .ad
.hn: call tk_next
.ad: call tk_next               ; ")" dell'indirizzo
    ; gli altri indirizzi fino alla ")" dell'elenco
.fl: call tk_next
    cmp eax, T_RP
    je .rest
    cmp eax, T_EOL
    je .o
    cmp eax, T_END
    je .o
    call tk_skipv
    jmp .fl
.fend:
    call tk_skipv
.rest:                          ; il resto della busta fino alla ")"
    call tk_next
    cmp eax, T_RP
    je .o
    cmp eax, T_EOL
    je .o
    cmp eax, T_END
    je .o
    call tk_skipv
    jmp .rest
.o: pop rbx
    ret

; fmt_date: simbolo = "17-Jul-1996 02:44:25 -0700" -> e_date = "17/07/1996 02:44"
fmt_date:
    mov byte [e_date], 0
    cmp eax, T_STR
    jne .r
    cmp qword [tk_n], 17
    jb .r
    mov rsi, [tk_s]
    lea rdi, [e_date]
    mov al, [rsi]               ; giorno (" 6" o "06")
    cmp al, ' '
    jne .d
    mov al, '0'
.d: mov [rdi], al
    mov al, [rsi + 1]
    mov [rdi + 1], al
    mov byte [rdi + 2], '/'
    ; mese
    lea r8, [months]
    xor ecx, ecx
.m: cmp ecx, 12
    jae .r
    mov ax, [rsi + 3]
    cmp ax, [r8]
    jne .mn
    mov al, [rsi + 5]
    cmp al, [r8 + 2]
    je .mf
.mn: add r8, 3
    inc ecx
    jmp .m
.mf: inc ecx
    mov eax, ecx
    xor edx, edx
    mov r9d, 10
    div r9d
    add al, '0'
    add dl, '0'
    mov [rdi + 3], al
    mov [rdi + 4], dl
    mov byte [rdi + 5], '/'
    mov eax, [rsi + 7]          ; anno
    mov [rdi + 6], eax
    mov byte [rdi + 10], ' '
    mov eax, [rsi + 12]         ; hh:m
    mov [rdi + 11], eax
    mov al, [rsi + 16]
    mov [rdi + 15], al
    mov byte [rdi + 16], 0
.r: ret

; im_flag: edi = UID, esi = 1 aggiunge / 0 toglie, rdx = flag ("\Seen") -> eax esito
im_flag:
    push rbx
    push r12
    push r13
    mov ebx, edi
    mov r12d, esi
    mov r13, rdx
    call cmd_start
    lea rsi, [c_ustore]
    call cmd_cs
    mov esi, ebx
    call cmd_num
    lea rsi, [c_addf]
    test r12d, r12d
    jnz .a
    lea rsi, [c_remf]
.a: call cmd_cs
    mov rsi, r13
    call cmd_cs
    lea rdi, [im_cmdsb]
    mov esi, ')'
    call sb_ch
    call im_cmd
    pop r13
    pop r12
    pop rbx
    ret

; im_trash: edi = UID, rsi = cestino (nome IMAP, 0 = nessuno) -> eax esito
;   con il cestino: MOVE (o COPY + \Deleted + EXPUNGE); senza (o dentro il cestino): \Deleted + EXPUNGE
im_trash:
    push rbx
    push r12
    mov ebx, edi
    mov r12, rsi
    test r12, r12
    jz .del
    test dword [im_caps], CAP_MOVE
    jz .copy
    call cmd_start
    lea rsi, [c_umove]
    call cmd_cs
    mov esi, ebx
    call cmd_num
    lea rdi, [im_cmdsb]
    mov esi, ' '
    call sb_ch
    mov rsi, r12
    call cmd_q
    call im_cmd
    jmp .o
.copy:
    call cmd_start
    lea rsi, [c_ucopy]
    call cmd_cs
    mov esi, ebx
    call cmd_num
    lea rdi, [im_cmdsb]
    mov esi, ' '
    call sb_ch
    mov rsi, r12
    call cmd_q
    call im_cmd
    test eax, eax
    jnz .o
.del:
    mov edi, ebx
    mov esi, 1
    lea rdx, [f_deleted]
    call im_flag
    test eax, eax
    jnz .o
    call cmd_start
    test dword [im_caps], CAP_UIDPLUS
    jz .exp
    lea rsi, [c_uexp]
    call cmd_cs
    mov esi, ebx
    call cmd_num
    call im_cmd
    jmp .o
.exp:
    lea rsi, [c_expunge]
    call cmd_cs
    call im_cmd
.o: pop r12
    pop rbx
    ret

; im_search: rdi = testo (UTF-8), rsi = byte -> eax esito; im_out = "uid,uid,..." (gli ultimi 200,
;   stringa C) e edx = quanti
im_search:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    call cmd_start
    xor ecx, ecx                ; ASCII senza " e \ ? fra virgolette, se no letterale UTF-8
.chk: cmp rcx, r12
    jae .ascii
    movzx eax, byte [rbx + rcx]
    cmp eax, 0x80
    jae .lit
    cmp eax, '"'
    je .lit
    cmp eax, '\'
    je .lit
    cmp eax, ' '
    jb .lit
    inc rcx
    jmp .chk
.ascii:
    lea rsi, [c_searcha]
    call cmd_cs
    lea rdi, [im_cmdsb]
    mov esi, '"'
    call sb_ch
    lea rdi, [im_cmdsb]
    mov rsi, rbx
    mov rdx, r12
    call sb_add
    lea rdi, [im_cmdsb]
    mov esi, '"'
    call sb_ch
    call im_cmd
    jmp .res
.lit:
    lea rsi, [c_search]
    call cmd_cs
    mov rdi, rbx
    mov rsi, r12
    call im_cmd_lit
.res:
    test eax, eax
    jnz .o
    ; "* SEARCH u1 u2 ...": si contano, poi si scrivono gli ultimi 200
    lea rdi, [im_out]
    call sb_clr
    xor r13d, r13d
    mov ebx, 2                  ; passata 1 conta, passata 2 scrive
.pass:
    call resp_start
    xor r12d, r12d              ; indice
.line:
    call tk_next
    cmp eax, T_END
    je .pd
    call tk_next
    cmp eax, T_ATOM
    jne .skip
    lea rsi, [k_search]
    call tk_is
    jz .skip
.num:
    call tk_next
    cmp eax, T_ATOM
    jne .lend
    call tk_num
    jc .num
    inc r12d
    cmp ebx, 2
    je .num
    mov ecx, r13d
    sub ecx, 200
    cmp r12d, ecx
    jle .num
    push rax
    cmp qword [im_out + 8], 0
    je .first
    lea rdi, [im_out]
    mov esi, ','
    call sb_ch
.first:
    pop rsi
    lea rdi, [im_out]
    call sb_num
    jmp .num
.lend:
    cmp eax, T_EOL
    je .line
    cmp eax, T_END
    je .pd
.skip:
    call tk_eol
    jmp .line
.pd: cmp ebx, 2
    jne .pd2
    mov r13d, r12d
    dec ebx
    jmp .pass
.pd2:
    lea rdi, [im_out]
    call sb_z
    mov edx, r13d
    cmp edx, 200
    jbe .n
    mov edx, 200
.n: xor eax, eax
.o: pop r13
    pop r12
    pop rbx
    ret

; im_append: rdi = cartella (nome IMAP), rsi = messaggio, rdx = byte -> eax esito (con \Seen)
im_append:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    call cmd_start
    lea rsi, [c_append]
    call cmd_cs
    mov rsi, rbx
    call cmd_q
    lea rsi, [c_appf]
    call cmd_cs
    lea rdi, [im_cmdsb]
    mov esi, ' '
    call sb_ch
    mov rdi, r12
    mov rsi, r13
    call im_cmd_lit
    pop r13
    pop r12
    pop rbx
    ret
