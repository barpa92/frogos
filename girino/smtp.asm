; =============================================================================
;  Libellula - smtp.asm: invio (RFC 5321) e composizione dei messaggi (RFC 5322, MIME)
;    TLS implicito (465) o STARTTLS (587, 25: obbligatorio, la password non va mai in chiaro);
;    AUTH PLAIN o LOGIN; MAIL/RCPT/DATA con i punti raddoppiati.
;    msg_build: dalla bozza (campi di posta.asm) il messaggio: Date, Message-ID, In-Reply-To,
;    References, testo UTF-8 in quoted-printable, allegati in base64 (multipart/mixed).
; =============================================================================
bits 64
default rel
%include "g.inc"
%include "posta.inc"

extern cn_open, cn_starttls, cn_send, cn_sendsb, cn_sendcs, cn_line, cn_close, cn_err
extern sb_new, sb_add, sb_cs, sb_ch, sb_num, sb_z, sb_clr, ci_starts, ci_find, u2s, now_s
extern b64_enc, qp_enc, hdr_enc, addr_enc, file_load, cstr_len, starttls_port, cn_tls

global smtp_send, sm_errmsg, msg_build, mb_from, mb_name, mb_to, mb_cc, mb_subj, mb_irt, mb_refs
global mb_body, mb_atts, mb_msg, fmt_rfcdate

section .bss
sm_errmsg:  resq 1
sm_caps:    resd 1              ; 1 STARTTLS, 2 AUTH PLAIN, 4 AUTH LOGIN
sm_sb:      resq 3
sm_tmp:     resq 3
sm_line:    resb 512
; campi del messaggio da comporre (stringhe C; 0 = vuoto)
mb_from:    resq 1
mb_name:    resq 1
mb_to:      resq 1
mb_cc:      resq 1
mb_subj:    resq 1
mb_irt:     resq 1
mb_refs:    resq 1
mb_body:    resq 1
mb_atts:    resq 1              ; percorsi separati da virgole
mb_msg:     resq 3              ; il messaggio composto (SB)
mb_rnd:     resb 16
mb_bound:   resb 48
dbuf:       resb 40

section .rodata
crlf:       db 13, 10, 0
c_ehlo:     db "EHLO libellula.frog", 13, 10, 0
c_starttls: db "STARTTLS", 13, 10, 0
c_authp:    db "AUTH PLAIN ", 0
c_authl:    db "AUTH LOGIN", 13, 10, 0
c_mail:     db "MAIL FROM:<", 0
c_rcpt:     db "RCPT TO:<", 0
c_gtcrlf:   db ">", 13, 10, 0
c_data:     db "DATA", 13, 10, 0
c_dot:      db ".", 13, 10, 0
c_quit:     db "QUIT", 13, 10, 0
k_starttls: db "STARTTLS", 0
k_auth:     db "AUTH", 0
k_plain:    db "PLAIN", 0
k_login:    db "LOGIN", 0
m_said:     db "Il server SMTP ha risposto: ", 0
m_notls:    db "Il server SMTP non offre STARTTLS: la password non si manda in chiaro.", 0
m_noauth:   db "Il server SMTP non accetta AUTH PLAIN ne' LOGIN.", 0
m_noatt:    db "Allegato non trovato: ", 0
days:       db "SunMonTueWedThuFriSat"
mons:       db "JanFebMarAprMayJunJulAugSepOctNovDec"
h_date:     db "Date: ", 0
h_from:     db "From: ", 0
h_to:       db "To: ", 0
h_cc:       db "Cc: ", 0
h_subj:     db "Subject: ", 0
h_mid:      db "Message-ID: <", 0
h_irt:      db "In-Reply-To: ", 0
h_refs:     db "References: ", 0
h_mime:     db "MIME-Version: 1.0", 13, 10, "User-Agent: Libellula/0.1 (FrogOS)", 13, 10, 0
h_plain:    db "Content-Type: text/plain; charset=UTF-8", 13, 10
            db "Content-Transfer-Encoding: quoted-printable", 13, 10, 0
h_mixed:    db "Content-Type: multipart/mixed; boundary=", 34, 0
h_pre:      db "Messaggio in piu' parti (MIME).", 13, 10, 0
h_ctype:    db "Content-Type: ", 0
h_cname:    db "; name=", 34, 0
h_disp:     db "Content-Disposition: attachment; filename=", 34, 0
h_disp2:    db "Content-Disposition: attachment; filename*=UTF-8''", 0
h_b64:      db "Content-Transfer-Encoding: base64", 13, 10, 0
s_q:        db 34, 0
s_dd:       db "--", 0
s_at:       db "@", 0
s_bpre:     db "=_libellula_", 0
s_hexd:     db "0123456789abcdef"
s_octet:    db "application/octet-stream", 0
; estensione -> tipo
mtypes:     db "pdf", 0, "application/pdf", 0
            db "png", 0, "image/png", 0
            db "jpg", 0, "image/jpeg", 0
            db "jpeg", 0, "image/jpeg", 0
            db "gif", 0, "image/gif", 0
            db "webp", 0, "image/webp", 0
            db "svg", 0, "image/svg+xml", 0
            db "txt", 0, "text/plain; charset=UTF-8", 0
            db "html", 0, "text/html; charset=UTF-8", 0
            db "htm", 0, "text/html; charset=UTF-8", 0
            db "csv", 0, "text/csv; charset=UTF-8", 0
            db "zip", 0, "application/zip", 0
            db "gz", 0, "application/gzip", 0
            db "tar", 0, "application/x-tar", 0
            db "mp3", 0, "audio/mpeg", 0
            db "ogg", 0, "audio/ogg", 0
            db "webm", 0, "video/webm", 0
            db "odt", 0, "application/vnd.oasis.opendocument.text", 0
            db "ods", 0, "application/vnd.oasis.opendocument.spreadsheet", 0
            db "doc", 0, "application/msword", 0
            db "docx", 0, "application/vnd.openxmlformats-officedocument.wordprocessingml.document", 0
            db "xlsx", 0, "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", 0
            db 0

section .text

sbinit:
    cmp qword [sm_sb], 0
    jne .r
    lea rdi, [sm_sb]
    mov esi, 1 << 20
    call sb_new
    lea rdi, [sm_tmp]
    mov esi, 1 << 20
    call sb_new
    lea rdi, [mb_msg]
    mov esi, 256 << 20
    call sb_new
.r: ret

; sm_reply: legge una risposta (anche su piu' righe "250-...") -> eax = codice (-1 rete);
;   sm_caps dalle righe di EHLO; sm_line = ultima riga
sm_reply:
    push rbx
.l: call cn_line
    test rax, rax
    jz .net
    mov rbx, rax
    push rdx
    lea rdi, [sm_line]          ; copia dell'ultima riga (per gli errori)
    mov rsi, rbx
    mov ecx, 500
.cp: mov al, [rsi]
    mov [rdi], al
    test al, al
    jz .cpd
    inc rsi
    inc rdi
    dec ecx
    jnz .cp
    mov byte [rdi], 0
.cpd: pop rdx
    cmp rdx, 4
    jb .net
    ; capacita' (EHLO): "250-STARTTLS", "250-AUTH PLAIN LOGIN"
    lea rdi, [rbx + 4]
    sub rdx, 4
    push rdx
    lea rsi, [k_starttls]
    call ci_starts
    pop rdx
    test eax, eax
    jz .na
    or dword [sm_caps], 1
.na: lea rdi, [rbx + 4]
    push rdx
    lea rsi, [k_auth]
    call ci_starts
    pop rdx
    test eax, eax
    jz .nb
    lea rdi, [rbx + 4]
    mov rsi, rdx
    push rdx
    lea rdx, [k_plain]
    call ci_find
    pop rdx
    test rax, rax
    js .nb1
    or dword [sm_caps], 2
.nb1: lea rdi, [rbx + 4]
    mov rsi, rdx
    lea rdx, [k_login]
    call ci_find
    test rax, rax
    js .nb
    or dword [sm_caps], 4
.nb: cmp byte [rbx + 3], '-'
    je .l
    xor eax, eax                ; codice di tre cifre
    xor ecx, ecx
.d: movzx edx, byte [rbx + rcx]
    sub edx, '0'
    cmp edx, 9
    ja .net
    imul eax, eax, 10
    add eax, edx
    inc ecx
    cmp ecx, 3
    jb .d
    jmp .o
.net:
    mov eax, -1
.o: pop rbx
    ret

; said: sm_errmsg = "Il server SMTP ha risposto: <riga>"
said:
    lea rdi, [sm_tmp]
    call sb_clr
    lea rdi, [sm_tmp]
    lea rsi, [m_said]
    call sb_cs
    lea rdi, [sm_tmp]
    lea rsi, [sm_line]
    call sb_cs
    lea rdi, [sm_tmp]
    call sb_z
    mov rax, [sm_tmp]
    mov [sm_errmsg], rax
    ret

; cmd: rdi = stringa C da mandare, esi = codice atteso (cifra delle centinaia) -> CF se diverso
cmd:
    push rbx
    mov ebx, esi
    call cn_sendcs
    test eax, eax
    jnz .bad
    call sm_reply
    test eax, eax
    js .bad
    xor edx, edx
    mov ecx, 100
    div ecx
    cmp eax, ebx
    jne .bad
    clc
    pop rbx
    ret
.bad:
    stc
    pop rbx
    ret

; smtp_send: rdi = conto, rsi = mittente (indirizzo), rdx = destinatari (uno per riga), rcx = messaggio,
;   r8 = byte -> eax = 0, -1 rete (sm_errmsg), 1 rifiutato (sm_errmsg)
smtp_send:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov r15, r8
    call sbinit
    mov dword [sm_caps], 0
    mov edi, [rbx + AC_SPORT]   ; 587, 25: in chiaro poi STARTTLS; il resto (465) TLS subito
    call starttls_port
    mov edx, eax
    xor edx, 1
    mov rdi, [rbx + AC_SHOST]
    mov esi, [rbx + AC_SPORT]
    call cn_open
    test eax, eax
    jnz .net
    call sm_reply               ; 220
    cmp eax, 220
    jne .said
    lea rdi, [c_ehlo]
    mov esi, 2
    call cmd
    jc .said0
    cmp dword [cn_tls], 0
    jne .auth
    test dword [sm_caps], 1
    jz .notls
    lea rdi, [c_starttls]
    mov esi, 2
    call cmd
    jc .said0
    mov rdi, [rbx + AC_SHOST]
    call cn_starttls
    test eax, eax
    jnz .net
    mov dword [sm_caps], 0
    lea rdi, [c_ehlo]
    mov esi, 2
    call cmd
    jc .said0
.auth:
    test dword [sm_caps], 2
    jnz .plain
    test dword [sm_caps], 4
    jnz .login
    lea rax, [m_noauth]
    mov [sm_errmsg], rax
    jmp .refused
.plain:
    lea rdi, [sm_tmp]
    call sb_clr
    lea rdi, [sm_tmp]
    xor esi, esi
    call sb_ch
    lea rdi, [sm_tmp]
    mov rsi, [rbx + AC_USER]
    call sb_cs
    lea rdi, [sm_tmp]
    xor esi, esi
    call sb_ch
    lea rdi, [sm_tmp]
    mov rsi, [rbx + AC_PASS]
    call sb_cs
    lea rdi, [sm_sb]
    call sb_clr
    lea rdi, [sm_sb]
    lea rsi, [c_authp]
    call sb_cs
    lea rdi, [sm_sb]
    mov rsi, [sm_tmp]
    mov rdx, [sm_tmp + 8]
    xor ecx, ecx
    call b64_enc
    lea rdi, [sm_sb]
    lea rsi, [crlf]
    call sb_cs
    lea rdi, [sm_sb]
    call sb_z
    mov rdi, [sm_sb]
    mov esi, 2
    call cmd
    jc .said0
    jmp .mail
.login:
    lea rdi, [c_authl]
    mov esi, 3
    call cmd
    jc .said0
    mov rsi, [rbx + AC_USER]
    call .b64line
    mov esi, 3
    call cmd
    jc .said0
    mov rsi, [rbx + AC_PASS]
    call .b64line
    mov esi, 2
    call cmd
    jc .said0
.mail:
    lea rdi, [sm_sb]
    call sb_clr
    lea rdi, [sm_sb]
    lea rsi, [c_mail]
    call sb_cs
    lea rdi, [sm_sb]
    mov rsi, r12
    call sb_cs
    lea rdi, [sm_sb]
    lea rsi, [c_gtcrlf]
    call sb_cs
    lea rdi, [sm_sb]
    call sb_z
    mov rdi, [sm_sb]
    mov esi, 2
    call cmd
    jc .said0
    ; un RCPT per riga
.rc: cmp byte [r13], 0
    je .data
    lea rdi, [sm_sb]
    call sb_clr
    lea rdi, [sm_sb]
    lea rsi, [c_rcpt]
    call sb_cs
.rc1: movzx esi, byte [r13]
    test esi, esi
    jz .rc2
    inc r13
    cmp esi, 10
    je .rc2
    lea rdi, [sm_sb]
    call sb_ch
    jmp .rc1
.rc2: lea rdi, [sm_sb]
    lea rsi, [c_gtcrlf]
    call sb_cs
    lea rdi, [sm_sb]
    call sb_z
    mov rdi, [sm_sb]
    mov esi, 2
    call cmd
    jc .said0
    jmp .rc
.data:
    lea rdi, [c_data]
    mov esi, 3
    call cmd
    jc .said0
    ; il messaggio: righe CRLF, "." in testa raddoppiato
    lea rdi, [sm_sb]
    call sb_clr
    mov rsi, r14
    lea r8, [r14 + r15]
    mov ecx, 1                  ; inizio di riga
.dl: cmp rsi, r8
    jae .dend
    movzx eax, byte [rsi]
    inc rsi
    cmp eax, 13
    je .dl
    cmp eax, 10
    je .dnl
    test ecx, ecx
    jz .dput
    cmp eax, '.'
    jne .dput
    push rsi
    push r8
    push rax
    lea rdi, [sm_sb]
    mov esi, '.'
    call sb_ch
    pop rax
    pop r8
    pop rsi
.dput:
    push rsi
    push r8
    lea rdi, [sm_sb]
    mov esi, eax
    call sb_ch
    pop r8
    pop rsi
    xor ecx, ecx
    jmp .dl
.dnl: push rsi
    push r8
    lea rdi, [sm_sb]
    lea rsi, [crlf]
    call sb_cs
    pop r8
    pop rsi
    mov ecx, 1
    jmp .dl
.dend:
    test ecx, ecx
    jnz .d2
    lea rdi, [sm_sb]
    lea rsi, [crlf]
    call sb_cs
.d2: lea rdi, [sm_sb]
    lea rsi, [c_dot]
    call sb_cs
    lea rdi, [sm_sb]
    call cn_sendsb
    test eax, eax
    jnz .net
    call sm_reply
    cmp eax, 250
    jne .said
    lea rdi, [c_quit]
    call cn_sendcs
    call cn_close
    xor eax, eax
    jmp .o
.notls:
    lea rax, [m_notls]
    mov [sm_errmsg], rax
    jmp .refused
.said0:
    cmp byte [sm_line], 0
    je .net
.said:
    test eax, eax
    js .net
    call said
.refused:
    call cn_close
    mov eax, 1
    jmp .o
.net:
    mov rax, [cn_err]
    mov [sm_errmsg], rax
    call cn_close
    mov eax, -1
.o: pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.b64line:                       ; rsi = stringa C -> rdi = sua riga in base64 con CRLF (stringa C)
    push rsi
    lea rdi, [sm_sb]
    call sb_clr
    pop rsi
    push rsi
    mov rdi, rsi
    call cstr_len
    mov rdx, rax
    pop rsi
    lea rdi, [sm_sb]
    xor ecx, ecx
    call b64_enc
    lea rdi, [sm_sb]
    lea rsi, [crlf]
    call sb_cs
    lea rdi, [sm_sb]
    call sb_z
    mov rdi, [sm_sb]
    ret

; ============================================================================
;  Composizione
; ============================================================================
; fmt_rfcdate: rax = secondi dal 1970 -> rax = "Thu, 10 Dec 2026 22:00:00 +0000" (buffer statico)
fmt_rfcdate:
    push rbx
    push r12
    push r13
    xor edx, edx
    mov ecx, 86400
    div rcx
    mov r12, rdx                ; secondi nel giorno
    mov r13, rax                ; giorni
    lea rdi, [dbuf]
    lea rax, [r13 + 4]          ; giorno della settimana (1/1/1970 = giovedi')
    xor edx, edx
    mov ecx, 7
    div rcx
    lea rsi, [days + rdx * 2]
    add rsi, rdx
    movsw
    movsb
    mov word [rdi], ', '
    add rdi, 2
    ; data civile (H. Hinnant)
    lea rax, [r13 + 719468]
    xor edx, edx
    mov ecx, 146097
    div rcx
    mov r8, rax                 ; era
    mov r9, rdx                 ; doe
    mov rax, r9
    xor edx, edx
    mov ecx, 1460
    div rcx
    mov r10, r9
    sub r10, rax
    mov rax, r9
    xor edx, edx
    mov ecx, 36524
    div rcx
    add r10, rax
    mov rax, r9
    xor edx, edx
    mov ecx, 146096
    div rcx
    sub r10, rax
    mov rax, r10
    xor edx, edx
    mov ecx, 365
    div rcx
    mov r10, rax                ; yoe
    imul rbx, r8, 400
    add rbx, r10                ; y
    imul rax, r10, 365
    mov rcx, r10
    shr rcx, 2
    add rax, rcx
    push rax
    mov rax, r10
    xor edx, edx
    mov ecx, 100
    div rcx
    mov rcx, rax
    pop rax
    sub rax, rcx
    mov r11, r9
    sub r11, rax                ; doy
    imul rax, r11, 5
    add rax, 2
    xor edx, edx
    mov ecx, 153
    div rcx
    mov r8, rax                 ; mp
    imul rax, r8, 153
    add rax, 2
    xor edx, edx
    mov ecx, 5
    div rcx
    mov r9, r11
    sub r9, rax
    inc r9                      ; giorno
    lea r10, [r8 + 3]
    cmp r8, 10
    jb .m
    lea r10, [r8 - 9]
.m: cmp r10, 2
    ja .y
    inc rbx
.y: mov rax, r9
    call .two
    mov byte [rdi], ' '
    inc rdi
    lea rsi, [mons + r10 * 2 - 2]
    add rsi, r10
    dec rsi
    movsw
    movsb
    mov byte [rdi], ' '
    inc rdi
    mov rax, rbx
    push rdi
    call u2s
    pop rdi
    mov rsi, rax
    mov rcx, rdx
    rep movsb
    mov byte [rdi], ' '
    inc rdi
    mov rax, r12
    xor edx, edx
    mov ecx, 3600
    div rcx
    push rdx
    call .two
    mov byte [rdi], ':'
    inc rdi
    pop rax
    xor edx, edx
    mov ecx, 60
    div rcx
    push rdx
    call .two
    mov byte [rdi], ':'
    inc rdi
    pop rax
    call .two
    mov dword [rdi], ' +00'
    mov word [rdi + 4], '00'
    mov byte [rdi + 6], 0
    lea rax, [dbuf]
    pop r13
    pop r12
    pop rbx
    ret
.two:                           ; rax < 100 -> due cifre in rdi
    xor edx, edx
    mov ecx, 10
    div rcx
    add al, '0'
    add dl, '0'
    mov [rdi], al
    mov [rdi + 1], dl
    add rdi, 2
    ret

; mb_hex: rsi = byte casuali, ecx = quanti -> esadecimale in mb_msg
mb_hex:
    push rbx
    push r12
    mov rbx, rsi
    mov r12d, ecx
.l: movzx eax, byte [rbx]
    inc rbx
    push rax
    shr eax, 4
    lea rcx, [s_hexd]
    movzx esi, byte [rcx + rax]
    lea rdi, [mb_msg]
    call sb_ch
    pop rax
    and eax, 15
    lea rcx, [s_hexd]
    movzx esi, byte [rcx + rax]
    lea rdi, [mb_msg]
    call sb_ch
    dec r12d
    jnz .l
    pop r12
    pop rbx
    ret

; hdr: rsi = nome dell'intestazione, rdi = valore (stringa C, 0 o "" = niente), edx = 1 codifica come testo,
;   2 come elenco di indirizzi, 0 com'e'
hdr:
    test rdi, rdi
    jz .r
    cmp byte [rdi], 0
    je .r
    push rbx
    push r12
    mov rbx, rdi
    mov r12d, edx
    lea rdi, [mb_msg]
    call sb_cs
    mov rdi, rbx
    call cstr_len
    mov rdx, rax
    mov rsi, rbx
    lea rdi, [mb_msg]
    cmp r12d, 1
    je .t
    cmp r12d, 2
    je .a
    call sb_add
    jmp .e
.t: call hdr_enc
    jmp .e
.a: call addr_enc
.e: lea rdi, [mb_msg]
    lea rsi, [crlf]
    call sb_cs
    pop r12
    pop rbx
.r: ret

; msg_build: i campi mb_* -> mb_msg = messaggio completo -> eax = 0, 1 allegato mancante (sm_errmsg)
msg_build:
    push rbx
    push r12
    push r13
    push r14
    push r15
    call sbinit
    lea rdi, [mb_msg]
    call sb_clr
    lea rdi, [mb_rnd]
    mov esi, 16
    xor edx, edx
    SYS 318
    call now_s
    call fmt_rfcdate
    mov rdi, rax
    lea rsi, [h_date]
    xor edx, edx
    call hdr
    ; From: "Nome <indirizzo>"
    lea rdi, [sm_tmp]
    call sb_clr
    mov rsi, [mb_name]
    test rsi, rsi
    jz .nn
    cmp byte [rsi], 0
    je .nn
    lea rdi, [sm_tmp]
    call sb_cs
    lea rdi, [sm_tmp]
    mov esi, ' '
    call sb_ch
.nn: lea rdi, [sm_tmp]
    mov esi, '<'
    call sb_ch
    lea rdi, [sm_tmp]
    mov rsi, [mb_from]
    call sb_cs
    lea rdi, [sm_tmp]
    mov esi, '>'
    call sb_ch
    lea rdi, [sm_tmp]
    call sb_z
    mov rdi, [sm_tmp]
    lea rsi, [h_from]
    mov edx, 2
    call hdr
    mov rdi, [mb_to]
    lea rsi, [h_to]
    mov edx, 2
    call hdr
    mov rdi, [mb_cc]
    lea rsi, [h_cc]
    mov edx, 2
    call hdr
    mov rdi, [mb_subj]
    lea rsi, [h_subj]
    mov edx, 1
    call hdr
    ; Message-ID: <esadecimale@dominio del mittente>
    lea rdi, [mb_msg]
    lea rsi, [h_mid]
    call sb_cs
    lea rsi, [mb_rnd]
    mov ecx, 12
    call mb_hex
    lea rdi, [mb_msg]
    mov rsi, [mb_from]
    call sb_dom
    lea rdi, [mb_msg]
    mov esi, '>'
    call sb_ch
    lea rdi, [mb_msg]
    lea rsi, [crlf]
    call sb_cs
    mov rdi, [mb_irt]
    lea rsi, [h_irt]
    xor edx, edx
    call hdr
    mov rdi, [mb_refs]
    lea rsi, [h_refs]
    xor edx, edx
    call hdr
    lea rdi, [mb_msg]
    lea rsi, [h_mime]
    call sb_cs
    ; allegati?
    mov rax, [mb_atts]
    test rax, rax
    jz .single
    mov rdi, rax
    call skip_sep
    cmp byte [rdi], 0
    jne .multi
.single:
    lea rdi, [mb_msg]
    lea rsi, [h_plain]
    call sb_cs
    lea rdi, [mb_msg]
    lea rsi, [crlf]
    call sb_cs
    call body_qp
    xor eax, eax
    jmp .o
.multi:
    ; boundary
    lea rdi, [mb_bound]
    lea rsi, [s_bpre]
.bc: lodsb
    test al, al
    jz .bd
    stosb
    jmp .bc
.bd: lea rsi, [mb_rnd + 12]
    mov ecx, 4
.bh: movzx eax, byte [rsi]
    inc rsi
    push rax
    shr eax, 4
    lea rdx, [s_hexd]
    mov al, [rdx + rax]
    stosb
    pop rax
    and eax, 15
    mov al, [rdx + rax]
    stosb
    dec ecx
    jnz .bh
    mov byte [rdi], 0
    lea rdi, [mb_msg]
    lea rsi, [h_mixed]
    call sb_cs
    lea rdi, [mb_msg]
    lea rsi, [mb_bound]
    call sb_cs
    lea rdi, [mb_msg]
    lea rsi, [s_q]
    call sb_cs
    lea rdi, [mb_msg]
    lea rsi, [crlf]
    call sb_cs
    lea rdi, [mb_msg]
    lea rsi, [crlf]
    call sb_cs
    lea rdi, [mb_msg]
    lea rsi, [h_pre]
    call sb_cs
    call delim
    lea rdi, [mb_msg]
    lea rsi, [h_plain]
    call sb_cs
    lea rdi, [mb_msg]
    lea rsi, [crlf]
    call sb_cs
    call body_qp
    lea rdi, [mb_msg]
    lea rsi, [crlf]
    call sb_cs
    ; ogni allegato
    mov rbx, [mb_atts]
.att:
    mov rdi, rbx
    call skip_sep
    mov rbx, rdi
    cmp byte [rbx], 0
    je .close
    mov r12, rbx                ; percorso fino a ',' (spazi finali via)
.a1: mov al, [rbx]
    test al, al
    jz .a2
    cmp al, ','
    je .a2
    inc rbx
    jmp .a1
.a2: mov r13, rbx
.a3: cmp r13, r12
    jbe .att
    cmp byte [r13 - 1], ' '
    ja .a4
    dec r13
    jmp .a3
.a4: mov r14b, [r13]            ; il percorso diventa una stringa C per un momento
    mov byte [r13], 0
    mov rdi, r12
    call file_load
    mov [r13], r14b
    test rax, rax
    jz .missing
    mov r14, rax
    mov r15, rdx
    call delim
    ; nome = dopo l'ultima '/'
    mov rsi, r12
    mov rcx, r12
.nm: cmp rcx, r13
    jae .nmd
    cmp byte [rcx], '/'
    jne .nm1
    lea rsi, [rcx + 1]
.nm1: inc rcx
    jmp .nm
.nmd: push rsi
    lea rdi, [mb_msg]
    lea rsi, [h_ctype]
    call sb_cs
    mov rdi, [rsp]
    mov rsi, r13
    call mime_of
    mov rsi, rax
    lea rdi, [mb_msg]
    call sb_cs
    ; ASCII: name="..." e filename="...", se no filename*=UTF-8''%XX
    mov rsi, [rsp]
    xor eax, eax
.as: cmp rsi, r13
    jae .asd
    mov cl, [rsi]
    cmp cl, 0x80
    jae .na
    cmp cl, '"'
    je .na
    cmp cl, ' '
    jb .na
    inc rsi
    jmp .as
.asd: lea rdi, [mb_msg]
    lea rsi, [h_cname]
    call sb_cs
    lea rdi, [mb_msg]
    mov rsi, [rsp]
    mov rdx, r13
    sub rdx, rsi
    call sb_add
    lea rdi, [mb_msg]
    lea rsi, [s_q]
    call sb_cs
    lea rdi, [mb_msg]
    lea rsi, [crlf]
    call sb_cs
    lea rdi, [mb_msg]
    lea rsi, [h_disp]
    call sb_cs
    lea rdi, [mb_msg]
    mov rsi, [rsp]
    mov rdx, r13
    sub rdx, rsi
    call sb_add
    lea rdi, [mb_msg]
    lea rsi, [s_q]
    call sb_cs
    jmp .ad
.na: lea rdi, [mb_msg]
    lea rsi, [crlf]
    call sb_cs
    lea rdi, [mb_msg]
    lea rsi, [h_disp2]
    call sb_cs
    mov rsi, [rsp]
.pc: cmp rsi, r13
    jae .ad
    movzx eax, byte [rsi]
    inc rsi
    push rsi
    cmp eax, 0x80
    jae .pe
    cmp eax, ' '
    jbe .pe
    cmp eax, '%'
    je .pe
    cmp eax, "'"
    je .pe
    cmp eax, '"'
    je .pe
    cmp eax, ';'
    je .pe
    lea rdi, [mb_msg]
    mov esi, eax
    call sb_ch
    pop rsi
    jmp .pc
.pe: push rax
    lea rdi, [mb_msg]
    mov esi, '%'
    call sb_ch
    mov rax, [rsp]
    shr eax, 4
    lea rcx, [hexu]
    movzx esi, byte [rcx + rax]
    lea rdi, [mb_msg]
    call sb_ch
    pop rax
    and eax, 15
    lea rcx, [hexu]
    movzx esi, byte [rcx + rax]
    lea rdi, [mb_msg]
    call sb_ch
    pop rsi
    jmp .pc
.ad: add rsp, 8
    lea rdi, [mb_msg]
    lea rsi, [crlf]
    call sb_cs
    lea rdi, [mb_msg]
    lea rsi, [h_b64]
    call sb_cs
    lea rdi, [mb_msg]
    lea rsi, [crlf]
    call sb_cs
    lea rdi, [mb_msg]
    mov rsi, r14
    mov rdx, r15
    mov ecx, 76
    call b64_enc
    mov rdi, r14                ; la copia del file non serve piu'
    lea rsi, [r15 + 4096]
    SYS 11
    jmp .att
.close:
    lea rdi, [mb_msg]
    lea rsi, [s_dd]
    call sb_cs
    lea rdi, [mb_msg]
    lea rsi, [mb_bound]
    call sb_cs
    lea rdi, [mb_msg]
    lea rsi, [s_dd]
    call sb_cs
    lea rdi, [mb_msg]
    lea rsi, [crlf]
    call sb_cs
    xor eax, eax
    jmp .o
.missing:
    lea rdi, [sm_tmp]
    call sb_clr
    lea rdi, [sm_tmp]
    lea rsi, [m_noatt]
    call sb_cs
    lea rdi, [sm_tmp]
    mov rsi, r12
    mov rdx, r13
    sub rdx, r12
    call sb_add
    lea rdi, [sm_tmp]
    call sb_z
    mov rax, [sm_tmp]
    mov [sm_errmsg], rax
    mov eax, 1
.o: pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
section .rodata
hexu: db "0123456789ABCDEF"
section .text

delim:                          ; "--boundary\r\n"
    lea rdi, [mb_msg]
    lea rsi, [s_dd]
    call sb_cs
    lea rdi, [mb_msg]
    lea rsi, [mb_bound]
    call sb_cs
    lea rdi, [mb_msg]
    lea rsi, [crlf]
    jmp sb_cs

body_qp:                        ; il testo della bozza in quoted-printable (con l'a capo finale)
    mov rsi, [mb_body]
    test rsi, rsi
    jz .r
    push rsi
    mov rdi, rsi
    call cstr_len
    mov rdx, rax
    pop rsi
    push rdx
    push rsi
    lea rdi, [mb_msg]
    call qp_enc
    pop rsi
    pop rdx
    test rdx, rdx
    jz .r
    cmp byte [rsi + rdx - 1], 10
    je .r
    lea rdi, [mb_msg]
    lea rsi, [crlf]
    jmp sb_cs
.r: ret

; skip_sep: rdi = testo -> rdi dopo spazi e virgole
skip_sep:
    mov al, [rdi]
    cmp al, ' '
    je .n
    cmp al, ','
    je .n
    cmp al, 9
    jne .r
.n: inc rdi
    jmp skip_sep
.r: ret

; sb_dom: rdi = SB, rsi = indirizzo -> aggiunge "@dominio" (o "@libellula.frog")
sb_dom:
    push rdi
.l: mov al, [rsi]
    test al, al
    jz .def
    cmp al, '@'
    je .got
    inc rsi
    jmp .l
.def: lea rsi, [s_defdom]
.got: pop rdi
    jmp sb_cs
section .rodata
s_defdom: db "@libellula.frog", 0
section .text

; mime_of: rdi = nome, rsi = fine -> rax = tipo MIME dall'estensione
mime_of:
    push rbx
    push r12
    push r13
    mov r12, rsi
    xor r13d, r13d              ; ultimo '.'
.d: cmp rdi, r12
    jae .dd
    cmp byte [rdi], '.'
    jne .d1
    lea r13, [rdi + 1]
.d1: inc rdi
    jmp .d
.dd: test r13, r13
    jz .def
    lea rbx, [mtypes]
.l: cmp byte [rbx], 0
    je .def
    mov rdi, rbx
    call cstr_len
    mov rcx, r12
    sub rcx, r13
    cmp rax, rcx
    jne .n
    push rax
    mov rdi, r13
    mov rsi, rbx
    mov rdx, rax
    call ci_eq2
    pop rcx
    test eax, eax
    jnz .y
.n: mov rdi, rbx                ; estensione, poi tipo
    call cstr_len
    lea rbx, [rbx + rax + 1]
    mov rdi, rbx
    call cstr_len
    lea rbx, [rbx + rax + 1]
    jmp .l
.y: lea rax, [rbx + rcx + 1]
    jmp .o
.def: lea rax, [s_octet]
.o: pop r13
    pop r12
    pop rbx
    ret

ci_eq2:                         ; rdi, rsi, rdx -> eax = 1 se uguali (maiuscole ignorate)
    xor ecx, ecx
.l: cmp rcx, rdx
    jae .y
    mov al, [rdi + rcx]
    or al, 0x20
    mov r8b, [rsi + rcx]
    or r8b, 0x20
    cmp al, r8b
    jne .n
    inc rcx
    jmp .l
.y: mov eax, 1
    ret
.n: xor eax, eax
    ret
