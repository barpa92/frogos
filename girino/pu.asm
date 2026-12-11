; =============================================================================
;  Libellula - pu.asm: utilita' del client di posta
;    memoria (mmap pigre), buffer di testo che crescono (SB), file, ambiente,
;    e la connessione con il server (TCP, TLS implicito o STARTTLS) letta a righe.
;  Convenzione: argomenti in rdi, rsi, rdx, rcx, r8; si conservano rbx, rbp, r12-r15.
;
;  SB (24 byte): +0 dati, +8 lunghezza, +16 capienza (spazio riservato: le pagine arrivano all'uso)
; =============================================================================
bits 64
default rel
%include "g.inc"

extern resolve_host, tcp_connect, tls_connect, tls_send, tls_recv, tls_alert, cstr_len

global pu_mmap, sb_new, sb_add, sb_cs, sb_ch, sb_num, sb_z, sb_clr, sb_esc
global ci_eqn, ci_starts, ci_find, lc_byte, u2s
global file_load, file_save, wr_all, env_get, pu_envp, mkdir_p, now_s
global cn_open, cn_starttls, cn_send, cn_sendcs, cn_sendsb, cn_line, cn_readn, cn_close, cn_err, cn_tls, cn_fd
global tls_msg, starttls_port

RBUF        equ 65536

section .bss
pu_envp:    resq 1
cn_fd:      resd 1
cn_tls:     resd 1
cn_err:     resq 1              ; messaggio dell'ultimo errore (stringa C)
cn_rpos:    resd 1
cn_rend:    resd 1
cn_rbuf:    resb RBUF
cn_lsb:     resq 3              ; la riga letta (SB)
cn_sa:      resb 16
u2s_buf:    resb 24

section .rodata
m_dns:      db "Server non trovato (DNS): controlla il nome del server.", 0
m_conn:     db "Connessione rifiutata o server irraggiungibile: controlla server e porta.", 0
m_time:     db "Il server non risponde (tempo scaduto).", 0
m_closed:   db "Il server ha chiuso la connessione.", 0
m_tls1:     db "TLS: errore di rete durante la cifratura.", 0
m_tls3:     db "TLS: risposta del server non valida (protocollo).", 0
m_tls4:     db "TLS: dati cifrati alterati (firma del record).", 0
m_tls5:     db "TLS: il server ha rifiutato la connessione (allarme TLS; 70 = vuole TLS 1.0/1.1, 40 = nessun cifrario in comune).", 0
m_tls6:     db "TLS: Finished errato.", 0
m_tls7:     db "TLS: il server usa una cifratura non supportata (serve TLS 1.3 o TLS 1.2 con ECDHE e AES-GCM/ChaCha20).", 0
m_tls8:     db "Certificato del server non valido o non fidato: connessione rifiutata.", 0
m_tls9:     db "Il certificato non appartiene a questo server (nome diverso): connessione rifiutata.", 0
m_tls10:    db "TLS: firma del server (CertificateVerify) errata.", 0
m_tls11:    db "Nessuna autorita' di certificazione installata: impossibile verificare il server.", 0
tls_msgs:   dq m_tls1, m_time, m_tls3, m_tls4, m_tls5, m_tls6, m_tls7, m_tls8, m_tls9, m_tls10, m_tls11

section .text

; pu_mmap: rdi = byte -> rax = memoria anonima riservata (0 se manca)
pu_mmap:
    mov rsi, rdi
    xor edi, edi
    mov edx, 3
    mov r10d, 0x4022            ; MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE
    mov r8, -1
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    jb .r
    xor eax, eax
.r: ret

; sb_new: rdi = SB, rsi = capienza
sb_new:
    push rdi
    push rsi
    mov rdi, rsi
    call pu_mmap
    pop rsi
    pop rdi
    mov [rdi], rax
    mov qword [rdi + 8], 0
    mov [rdi + 16], rsi
    test rax, rax
    jnz .r
    mov qword [rdi + 16], 0
.r: ret

sb_clr:
    mov qword [rdi + 8], 0
    ret

; sb_add: rdi = SB, rsi = dati, rdx = byte (oltre la capienza si tronca)
sb_add:
    mov rax, [rdi + 8]
    lea rcx, [rax + rdx]
    cmp rcx, [rdi + 16]
    jae .r
    mov [rdi + 8], rcx
    add rax, [rdi]
    mov rcx, rdx
    mov rdi, rax
    rep movsb
.r: ret

; sb_cs: rdi = SB, rsi = stringa C
sb_cs:
    push rdi
    push rsi
    mov rdi, rsi
    call cstr_len
    mov rdx, rax
    pop rsi
    pop rdi
    jmp sb_add

; sb_ch: rdi = SB, esi = byte
sb_ch:
    mov rax, [rdi + 8]
    lea rcx, [rax + 1]
    cmp rcx, [rdi + 16]
    jae .r
    mov [rdi + 8], rcx
    add rax, [rdi]
    mov [rax], sil
.r: ret

; sb_z: uno zero dopo il contenuto (non contato)
sb_z:
    mov rax, [rdi + 8]
    cmp rax, [rdi + 16]
    jae .r
    add rax, [rdi]
    mov byte [rax], 0
.r: ret

; sb_num: rdi = SB, rsi = numero senza segno
sb_num:
    push rdi
    mov rax, rsi
    call u2s
    mov rsi, rax
    pop rdi
    jmp sb_add

; u2s: rax = numero -> rax = cifre (buffer statico), rdx = quante
u2s:
    lea rcx, [u2s_buf + 23]
    mov byte [rcx], 0
    mov r8d, 10
.l: xor edx, edx
    div r8
    add dl, '0'
    dec rcx
    mov [rcx], dl
    test rax, rax
    jnz .l
    lea rdx, [u2s_buf + 23]
    sub rdx, rcx
    mov rax, rcx
    ret

; sb_esc: rdi = SB, rsi = testo, rdx = byte: aggiunge il testo con & < > " scritti come entita' HTML
sb_esc:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    lea r13, [rsi + rdx]
.l: cmp r12, r13
    jae .e
    movzx esi, byte [r12]
    inc r12
    cmp esi, '&'
    je .amp
    cmp esi, '<'
    je .lt
    cmp esi, '>'
    je .gt
    cmp esi, '"'
    je .qu
    test esi, esi
    jz .l
    mov rdi, rbx
    call sb_ch
    jmp .l
.amp: lea rsi, [e_amp]
    jmp .put
.lt: lea rsi, [e_lt]
    jmp .put
.gt: lea rsi, [e_gt]
    jmp .put
.qu: lea rsi, [e_qu]
.put:
    mov rdi, rbx
    call sb_cs
    jmp .l
.e: pop r13
    pop r12
    pop rbx
    ret
section .rodata
e_amp: db "&amp;", 0
e_lt:  db "&lt;", 0
e_gt:  db "&gt;", 0
e_qu:  db "&quot;", 0
section .text

; lc_byte: al -> al minuscolo (ASCII)
lc_byte:
    cmp al, 'A'
    jb .r
    cmp al, 'Z'
    ja .r
    or al, 0x20
.r: ret

; ci_eqn: rdi = a, rsi = b, rdx = byte -> eax = 1 se uguali senza badare alle maiuscole
ci_eqn:
    xor ecx, ecx
.l: cmp rcx, rdx
    jae .y
    mov al, [rdi + rcx]
    call lc_byte
    mov r8b, al
    mov al, [rsi + rcx]
    call lc_byte
    cmp al, r8b
    jne .n
    inc rcx
    jmp .l
.y: mov eax, 1
    ret
.n: xor eax, eax
    ret

; ci_starts: rdi = testo, rdx = byte, rsi = stringa C -> eax = 1 se il testo comincia cosi'
ci_starts:
    xor ecx, ecx
.l: mov al, [rsi + rcx]
    test al, al
    jz .y
    cmp rcx, rdx
    jae .n
    call lc_byte
    mov r8b, al
    mov al, [rdi + rcx]
    call lc_byte
    cmp al, r8b
    jne .n
    inc rcx
    jmp .l
.y: mov eax, 1
    ret
.n: xor eax, eax
    ret

; ci_find: rdi = testo, rsi = byte, rdx = stringa C -> rax = posizione (-1 se non c'e')
ci_find:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    xor ebx, ebx
.l: cmp rbx, r13
    jae .n
    lea rdi, [r12 + rbx]
    mov rdx, r13
    sub rdx, rbx
    mov rsi, r14
    call ci_starts
    test eax, eax
    jnz .y
    inc rbx
    jmp .l
.y: mov rax, rbx
    jmp .o
.n: mov rax, -1
.o: pop r14
    pop r13
    pop r12
    pop rbx
    ret

; env_get: rdi = "NOME=" -> rax = valore (stringa C) o 0
env_get:
    push rbx
    push r12
    mov r12, rdi
    mov rbx, [pu_envp]
    test rbx, rbx
    jz .n
.l: mov rdi, [rbx]
    test rdi, rdi
    jz .n
    mov rsi, r12
.c: mov al, [rsi]
    test al, al
    jz .y
    cmp al, [rdi]
    jne .x
    inc rsi
    inc rdi
    jmp .c
.x: add rbx, 8
    jmp .l
.y: mov rax, rdi
    jmp .o
.n: xor eax, eax
.o: pop r12
    pop rbx
    ret

; now_s: -> rax = secondi dal 1970
now_s:
    sub rsp, 16
    xor edi, edi
    mov rsi, rsp
    SYS 228
    mov rax, [rsp]
    add rsp, 16
    ret

; wr_all: edi = fd, rsi = dati, rdx = byte -> eax = 0 o < 0
wr_all:
    push rbx
    push r12
    push r13
    mov ebx, edi
    mov r12, rsi
    mov r13, rdx
.l: test r13, r13
    jz .ok
    mov edi, ebx
    mov rsi, r12
    mov rdx, r13
    SYS 1
    cmp rax, -4                 ; EINTR
    je .l
    test rax, rax
    jle .err
    add r12, rax
    sub r13, rax
    jmp .l
.ok: xor eax, eax
    jmp .o
.err:
    mov eax, -1
.o: pop r13
    pop r12
    pop rbx
    ret

; file_load: rdi = percorso -> rax = contenuto (memoria propria, con uno zero dopo), rdx = byte; rax = 0 se manca
file_load:
    push rbx
    push r12
    push r13
    sub rsp, 144
    xor esi, esi
    SYS 2
    test eax, eax
    js .n
    mov ebx, eax
    mov edi, eax
    mov rsi, rsp
    SYS 5                       ; fstat
    mov r12, [rsp + 48]         ; st_size
    lea rdi, [r12 + 4096]
    call pu_mmap
    test rax, rax
    jz .cl
    mov r13, rax
    xor ecx, ecx
.rd:
    cmp rcx, r12
    jae .done
    push rcx
    mov edi, ebx
    lea rsi, [r13 + rcx]
    mov rdx, r12
    sub rdx, rcx
    SYS 0
    pop rcx
    test rax, rax
    jle .done
    add rcx, rax
    jmp .rd
.done:
    mov byte [r13 + rcx], 0
    push rcx
    mov edi, ebx
    SYS 3
    pop rdx
    mov rax, r13
    jmp .o
.cl: mov edi, ebx
    SYS 3
.n: xor eax, eax
    xor edx, edx
.o: add rsp, 144
    pop r13
    pop r12
    pop rbx
    ret

; file_save: rdi = percorso, rsi = dati, rdx = byte, ecx = permessi -> eax = 0 o < 0
file_save:
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13, rdx
    mov edx, ecx
    mov esi, 0x241              ; O_WRONLY | O_CREAT | O_TRUNC
    SYS 2
    test eax, eax
    js .o
    mov ebx, eax
    mov edi, eax
    mov rsi, r12
    mov rdx, r13
    call wr_all
    push rax
    mov edi, ebx
    SYS 3
    pop rax
.o: pop r13
    pop r12
    pop rbx
    ret

; mkdir_p: rdi = percorso (stringa C modificabile), esi = permessi: crea anche le cartelle intermedie
mkdir_p:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13d, esi
    lea rbx, [rdi + 1]
.l: mov al, [rbx]
    test al, al
    jz .last
    cmp al, '/'
    jne .n
    mov byte [rbx], 0
    mov rdi, r12
    mov esi, r13d
    SYS 83
    mov byte [rbx], '/'
.n: inc rbx
    jmp .l
.last:
    mov rdi, r12
    mov esi, r13d
    SYS 83
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  Connessione con il server
; ============================================================================
; starttls_port: edi = porta -> eax = 1 se si comincia in chiaro e poi STARTTLS (143, 587, 25;
;   anche 10143, 10587... per le prove senza privilegi)
starttls_port:
    mov eax, edi
    xor edx, edx
    mov ecx, 10000
    div ecx
    xor eax, eax
    cmp edx, 143
    je .y
    cmp edx, 587
    je .y
    cmp edx, 25
    jne .r
.y: mov eax, 1
.r: ret

; tls_msg: eax = errore del TLS (< 0) -> rax = messaggio
tls_msg:
    neg eax
    dec eax
    cmp eax, 10
    jbe .ok
    mov eax, 2
.ok:
    lea rcx, [tls_msgs]
    mov rax, [rcx + rax * 8]
    ret

; cn_open: rdi = server (stringa C), esi = porta, edx = 1 TLS subito, 0 in chiaro -> eax = 0 o < 0 (cn_err)
cn_open:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rdi
    mov r13d, esi
    mov r14d, edx
    mov dword [cn_fd], -1
    mov dword [cn_tls], 0
    mov dword [cn_rpos], 0
    mov dword [cn_rend], 0
    cmp qword [cn_lsb], 0
    jne .hl
    lea rdi, [cn_lsb]
    mov esi, 64 << 20
    call sb_new
.hl:
    mov rdi, r12
    call resolve_host
    jnc .ip
    lea rax, [m_dns]
    mov [cn_err], rax
    mov eax, -1
    jmp .o
.ip:
    mov ebx, eax
    mov edi, 2
    mov esi, 0x80001            ; SOCK_STREAM | SOCK_CLOEXEC
    xor edx, edx
    SYS 41
    test eax, eax
    js .cerr
    mov [cn_fd], eax
    lea rsi, [cn_sa]
    mov word [rsi], 2
    mov eax, r13d
    xchg al, ah
    mov [rsi + 2], ax
    mov [rsi + 4], ebx
    mov qword [rsi + 8], 0
    mov edi, [cn_fd]
    call tcp_connect
    test eax, eax
    jz .conn
    push rax
    call cn_close
    pop rax
    lea rcx, [m_conn]
    cmp eax, -110
    jne .ce
    lea rcx, [m_time]
.ce:
    mov [cn_err], rcx
    mov eax, -1
    jmp .o
.conn:
    test r14d, r14d
    jz .ok
    mov rdi, r12
    call cn_starttls
    jmp .o
.ok:
    xor eax, eax
.o: pop r14
    pop r13
    pop r12
    pop rbx
    ret
.cerr:
    lea rax, [m_conn]
    mov [cn_err], rax
    mov eax, -1
    jmp .o

; cn_starttls: rdi = nome del server -> eax = 0 o codice del TLS (< 0, cn_err)
cn_starttls:
    mov rsi, rdi
    mov edi, [cn_fd]
    call tls_connect
    test eax, eax
    jnz .err
    mov dword [cn_tls], 1
    mov dword [cn_rpos], 0
    mov dword [cn_rend], 0
    ret
.err:
    push rax
    call tls_msg
    mov [cn_err], rax
    call cn_close
    pop rax
    ret

cn_close:
    mov edi, [cn_fd]
    test edi, edi
    js .r
    SYS 3
    mov dword [cn_fd], -1
.r: mov dword [cn_tls], 0
    ret

; cn_send: rdi = dati, rsi = byte -> eax = 0 o < 0
cn_send:
    cmp dword [cn_fd], 0
    jl .err
    cmp dword [cn_tls], 0
    je .plain
    push rsi
    call tls_send
    pop rsi
    test eax, eax
    js .err
    xor eax, eax
    ret
.plain:
    mov rdx, rsi
    mov rsi, rdi
    mov edi, [cn_fd]
    call wr_all
    test eax, eax
    jnz .err
    ret
.err:
    lea rax, [m_closed]
    mov [cn_err], rax
    mov eax, -1
    ret

cn_sendcs:                      ; rdi = stringa C
    push rdi
    call cstr_len
    mov rsi, rax
    pop rdi
    jmp cn_send

cn_sendsb:                      ; rdi = SB
    mov rsi, [rdi + 8]
    mov rdi, [rdi]
    jmp cn_send

; cn_fill: legge altri byte nel buffer -> eax = byte (> 0) o <= 0 (chiusa / errore, cn_err)
; Aspetta fino a 2 minuti: un SEARCH su una cartella grande puo' metterci.
cn_fill:
    push rbx
    mov ebx, 12
    mov dword [cn_rpos], 0
    mov dword [cn_rend], 0
.again:
    cmp dword [cn_tls], 0
    je .plain
    lea rdi, [cn_rbuf]
    mov esi, RBUF
    call tls_recv
    cmp eax, -2                 ; 10 s senza nulla: si riprova (il record non era cominciato)
    jne .got
    dec ebx
    jnz .again
    jmp .to
.plain:
    sub rsp, 16
    mov eax, [cn_fd]
    mov [rsp], eax
    mov dword [rsp + 4], 1
    mov rdi, rsp
    mov esi, 1
    mov edx, 10000
    SYS 7
    add rsp, 16
    test eax, eax
    jnz .rd
    dec ebx
    jnz .plain
    jmp .to
.rd:
    mov edi, [cn_fd]
    lea rsi, [cn_rbuf]
    mov edx, RBUF
    SYS 0
.got:
    test eax, eax
    jle .closed
    mov [cn_rend], eax
    jmp .o
.to:
    lea rax, [m_time]
    mov [cn_err], rax
    mov eax, -2
    jmp .o
.closed:
    push rax
    lea rax, [m_closed]
    mov [cn_err], rax
    pop rax
    test eax, eax
    jnz .o
    mov eax, -1
.o: pop rbx
    ret

; cn_line: -> rax = riga senza CRLF (stringa C, valida fino alla prossima), rdx = byte; rax = 0 se errore
cn_line:
    lea rdi, [cn_lsb]
    call sb_clr
.l: mov eax, [cn_rpos]
    cmp eax, [cn_rend]
    jb .have
    call cn_fill
    test eax, eax
    jle .err
    jmp .l
.have:
    mov ecx, [cn_rend]
    lea rsi, [cn_rbuf + rax]
    mov edx, ecx
    sub edx, eax                ; byte disponibili
    mov rdi, rsi
    push rdx
    mov ecx, edx
    mov al, 10
    repne scasb
    pop rdx
    jne .part
    mov rdx, rdi
    sub rdx, rsi                ; fino al LF compreso
    add [cn_rpos], edx
    lea rdi, [cn_lsb]
    call sb_add
    jmp .done
.part:
    add [cn_rpos], edx
    lea rdi, [cn_lsb]
    call sb_add
    jmp .l
.done:
    mov rax, [cn_lsb]
    mov rdx, [cn_lsb + 8]
    test rdx, rdx
    jz .z
    cmp byte [rax + rdx - 1], 10
    jne .z
    dec rdx
    jz .z
    cmp byte [rax + rdx - 1], 13
    jne .z
    dec rdx
.z: mov [cn_lsb + 8], rdx
    mov byte [rax + rdx], 0
    ret
.err:
    xor eax, eax
    xor edx, edx
    ret

; cn_readn: rdi = SB, rsi = byte da leggere e aggiungere -> eax = 0 o < 0
cn_readn:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
.l: test r12, r12
    jz .ok
    mov eax, [cn_rpos]
    cmp eax, [cn_rend]
    jb .have
    call cn_fill
    test eax, eax
    jle .err
    jmp .l
.have:
    mov edx, [cn_rend]
    sub edx, eax
    cmp rdx, r12
    cmova rdx, r12
    lea rsi, [cn_rbuf + rax]
    add [cn_rpos], edx
    sub r12, rdx
    mov rdi, rbx
    call sb_add
    jmp .l
.ok: xor eax, eax
    jmp .o
.err:
    mov eax, -1
.o: pop r12
    pop rbx
    ret
