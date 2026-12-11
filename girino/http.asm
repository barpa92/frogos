; =============================================================================
;  Girino - http.asm: DNS (UDP) e HTTP/1.1 (TCP)
;  Nessuna libreria: socket, poll, read e write di Linux. Il nome si risolve
;  chiedendo al server di /etc/resolv.conf; la pagina si scarica con
;  "Connection: close", si decodificano le risposte "chunked" e si seguono
;  i reindirizzamenti (fino a 6). HTTPS con tls.asm (TLS 1.3 e 1.2).
; =============================================================================
bits 64
%include "g.inc"

extern page_ptr
extern inflate, brotli_decode
extern palloc, read_file, url_resolve, copy_cstr, cstr_len, mem_eq
extern cookie_init, cookie_set, cookie_get, cookie_cross
extern cache_init, cache_get, cache_copy, cache_cond, cache_put, cache_touch

RMAX        equ 24 << 20        ; massimo di una risposta (spazio di indirizzi: le pagine arrivano all'uso)
TIMEOUT     equ 10000           ; ms senza dati
CONN_MS     equ 10000           ; ms per stabilire la connessione

section .bss
global page_referrer, net_msg, final_url, ref_url, doc_ref, sent_ref, set_referrer, req_method, req_headers, req_body, req_blen, resp_status, resp_hdr, resp_hlen
net_msg:    resq 1
final_url:  resq 1
http_url:   resb 2048
use_tls:    resd 1
tmp_url2:   resb 2048
host_buf:   resb 256
path_buf:   resb 2048
req_buf:    resb 24576          ; richiesta (intestazioni, cookie compresi)
num_buf:    resb 32
ref_url:    resb 2048           ; documento che fa la richiesta (per Referer) o ""
doc_ref:    resb 2048
sent_ref:   resb 2048           ; Referer mandato nell'ultima richiesta ("" = nessuno)           ; document.referrer della pagina attuale
req_method: resq 1              ; metodo (stringa C) o 0 = GET
req_headers: resq 1             ; intestazioni in piu' ("Nome: valore\r\n"...) o 0
req_body:   resq 1              ; corpo da mandare o 0
req_blen:   resq 1
resp_status: resd 2             ; dopo http_fetch: codice di stato
resp_hdr:   resq 1              ; e intestazioni della risposta (dalla riga di stato alla riga vuota)
resp_hlen:  resq 1
dns_buf:    resb 512
sockaddr:   resb 16
dns_ip:     resd 1
recv_buf:   resq 1              ; buffer della risposta in corso (0 = nessuno)
tls_msgbuf: resb 96
port:       resd 1
kc_fd1:     resd 1              ; connessione tenuta aperta (keep-alive): descrittore + 1, 0 = nessuna
kc_port:    resd 1
kc_tls:     resd 1
kc_reused:  resd 1              ; la richiesta in corso usa una connessione riusata
c_try:      resd 1              ; esito di cache_get per la richiesta in corso (0, 1 fresca, 2 da riconvalidare)
kc_done:    resd 1              ; la risposta e' finita da sola (lunghezza nota): la connessione si puo' tenere
sig_done:   resd 1
kc_host:    resb 256

section .rodata
m_tls:      db "Connessione sicura (TLS) non riuscita (errore -", 0
m_tlsal:    db ", allarme ", 0
m_tls12:    db "Il server accetta solo versioni vecchie e insicure di TLS (1.0/1.1), che Girino non supporta (allarme 70).", 0
m_tls40:    db "Il server ha rifiutato la connessione sicura (allarme 40): nessun cifrario in comune (Girino offre solo ECDHE con AES-GCM o ChaCha20).", 0
m_cert:     db "Il certificato del server non e' valido o non e' fidato: connessione rifiutata.", 0
m_name:     db "Il certificato non appartiene a questo sito: connessione rifiutata.", 0
m_nocert:   db "Nessuna autorita' di certificazione installata: impossibile verificare il sito.", 0
m_tlsun:    db "Il server usa una cifratura che Girino non supporta ancora.", 0
m_dns:      db "Non riesco a trovare il server: nome non risolto.", 0
m_conn:     db "Connessione rifiutata o server irraggiungibile.", 0
m_time:     db "Il server non risponde (tempo scaduto).", 0
m_bad:      db "Risposta non valida dal server.", 0
m_loop:     db "Troppi reindirizzamenti.", 0
m_big:      db "Indirizzo non valido.", 0
s_http:     db "http://", 0
s_https:    db "https://", 0
r_get:      db "GET ", 0
r_mid:      db " HTTP/1.1", 13, 10, "Host: ", 0
r_tail:     db 13, 10, "User-Agent: Girino/0.2 (FrogOS; x86_64)", 13, 10
            db "Accept: text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", 13, 10
            db "Accept-Language: it-IT,it;q=0.9,en-US;q=0.6,en;q=0.4", 13, 10
            db "Accept-Encoding: gzip, deflate, br", 13, 10
            db "Connection: keep-alive", 13, 10, 0
r_clen:     db "Content-Length: ", 0
r_ref:      db "Referer: ", 0
r_cookie:   db "Cookie: ", 0
h_setck:    db "set-cookie:", 0
r_crlf:     db 13, 10, 0
s_resolv:   db "/etc/resolv.conf", 0
k_nameserver: db "nameserver", 0
h_location: db "location:", 0
h_te:       db "transfer-encoding:", 0
h_clen:     db "content-length:", 0
h_cenc:     db "content-encoding:", 0
h_conn:     db "connection:", 0
r_origin:   db "Origin: ", 0
r_onull:    db "Origin: null", 13, 10, 0
m_enc:      db "Risposta compressa non valida o in una codifica non supportata.", 0
k_chunked:  db "chunked", 0

section .text
global http_fetch, kc_drop, hdr_find
global resolve_host, tcp_connect     ; anche per Libellula (IMAP e SMTP)
extern tls_connect, tls_send, tls_recv, tls_alert

; --- piccoli attrezzi -------------------------------------------------------------------
; parse_ip: rsi = testo, rdx = fine -> eax = indirizzo (come va in rete), CF se non e' a.b.c.d
parse_ip:
    xor r8d, r8d                ; indirizzo costruito
    xor r9d, r9d                ; quanti numeri
.n:
    xor eax, eax
    xor ecx, ecx
.d:
    cmp rsi, rdx
    jae .end
    movzx r10d, byte [rsi]
    sub r10d, '0'
    cmp r10d, 9
    ja .end
    imul eax, eax, 10
    add eax, r10d
    cmp eax, 255
    ja .bad
    inc rsi
    inc ecx
    jmp .d
.end:
    test ecx, ecx
    jz .bad
    mov r10d, r9d               ; il numero va al byte r9 (ordine di rete: il primo e' il piu' basso)
    shl r10d, 3
    push rcx
    mov ecx, r10d
    shl eax, cl
    pop rcx
    or r8d, eax
    inc r9d
    cmp r9d, 4
    je .four
    cmp rsi, rdx
    jae .bad
    cmp byte [rsi], '.'
    jne .bad
    inc rsi
    jmp .n
.four:
    cmp rsi, rdx
    jne .bad
    mov eax, r8d
    clc
    ret
.bad:
    stc
    ret

; poll_in: edi = fd, esi = ms -> eax > 0 se ci sono dati, 0 scaduto, < 0 errore
poll_in:
    sub rsp, 16
    mov [rsp], edi
    mov dword [rsp + 4], 1
    mov rdi, rsp
    mov edx, esi
    mov esi, 1
    SYS 7
    add rsp, 16
    ret

; tcp_connect: edi = socket, rsi = sockaddr (16 byte) -> eax = 0, -110 tempo scaduto, altro < 0 errore.
; Non bloccante con un tempo massimo: un host che non risponde costava i 2 minuti del kernel.
tcp_connect:
    push rbx
    push r12
    sub rsp, 16
    mov ebx, edi
    mov r12, rsi
    mov edi, ebx
    mov esi, 4                  ; F_SETFL
    mov edx, 0x800              ; O_NONBLOCK
    SYS 72
    mov edi, ebx
    mov rsi, r12
    mov edx, 16
    SYS 42
    test eax, eax
    jz .back
    cmp eax, -115               ; EINPROGRESS: si aspetta che diventi scrivibile
    jne .back
    mov [rsp], ebx
    mov dword [rsp + 4], 4      ; POLLOUT
    mov rdi, rsp
    mov esi, 1
    mov edx, CONN_MS
    SYS 7
    test eax, eax
    js .back
    jnz .chk
    mov eax, -110               ; ETIMEDOUT
    jmp .back
.chk:
    mov dword [rsp + 8], 0      ; SO_ERROR: com'e' andata
    mov dword [rsp + 12], 4
    mov edi, ebx
    mov esi, 1                  ; SOL_SOCKET
    mov edx, 4                  ; SO_ERROR
    lea r10, [rsp + 8]
    lea r8, [rsp + 12]
    SYS 55
    test eax, eax
    js .back
    mov eax, [rsp + 8]
    neg eax
.back:
    push rax
    mov edi, ebx                ; di nuovo bloccante: il resto del codice se lo aspetta
    mov esi, 4
    xor edx, edx
    SYS 72
    pop rax
    add rsp, 16
    pop r12
    pop rbx
    ret

; ============================================================================
;  DNS
; ============================================================================
; nameserver: -> eax = indirizzo del server di /etc/resolv.conf (10.0.2.3 se manca)
nameserver:
    push rbx
    push r12
    mov rdi, s_resolv
    call read_file
    test rax, rax
    jz .def
    test rdx, rdx
    jz .def
    mov rsi, rax
    lea r12, [rax + rdx]
.line:
    cmp rsi, r12
    jae .def
    mov rdi, rsi
    mov ecx, 10
    mov r8, k_nameserver
.cmp:
    mov al, [rdi]
    cmp al, [r8]
    jne .skip
    inc rdi
    inc r8
    dec ecx
    jnz .cmp
.sp:
    cmp byte [rdi], ' '
    jne .got
    inc rdi
    jmp .sp
.got:
    mov rsi, rdi                ; fino a fine riga
    mov rdx, rsi
.e:
    cmp rdx, r12
    jae .p
    cmp byte [rdx], ' '
    jbe .p
    inc rdx
    jmp .e
.p:
    call parse_ip
    jc .def
    jmp .out
.skip:
    cmp rsi, r12
    jae .def
    cmp byte [rsi], 10
    je .nl
    inc rsi
    jmp .skip
.nl:
    inc rsi
    jmp .line
.def:
    mov eax, 0x0302000A
.out:
    pop r12
    pop rbx
    ret

; resolve: rdi = nome (stringa C) -> eax = indirizzo, CF se non si trova
resolve_host:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rdi
    call cstr_len
    mov rdx, rax
    add rdx, r12
    mov rsi, r12
    call parse_ip               ; gia' un numero?
    jnc .ok
    ; ---- richiesta DNS ----
    lea rdi, [dns_buf]
    mov dword [rdi], 0x00014752 ; id 0x5247, flags 0x0100 (ricorsione voluta)
    mov word [rdi + 4], 0x0100  ; una domanda
    mov dword [rdi + 6], 0
    mov word [rdi + 10], 0
    lea rdi, [dns_buf + 12]
    mov rsi, r12
.lab:
    mov rdx, rdi                ; posizione della lunghezza
    inc rdi
    xor ecx, ecx
.ch:
    mov al, [rsi]
    test al, al
    jz .lend
    cmp al, '.'
    je .lend
    mov [rdi], al
    inc rdi
    inc rsi
    inc ecx
    cmp ecx, 63
    jb .ch
.lend:
    test ecx, ecx
    jz .badname
    mov [rdx], cl
    cmp byte [rsi], '.'
    jne .qend
    inc rsi
    jmp .lab
.qend:
    mov byte [rdi], 0
    mov dword [rdi + 1], 0x01000100     ; tipo A, classe IN
    add rdi, 5
    lea rax, [dns_buf]
    sub rdi, rax
    mov r13, rdi                ; lunghezza del pacchetto
    call nameserver
    mov r14d, eax
    mov edi, 2
    mov esi, 2                  ; UDP
    xor edx, edx
    SYS 41
    test eax, eax
    js .fail
    mov ebx, eax
    lea rdx, [sockaddr]
    mov word [rdx], 2
    mov word [rdx + 2], 0x3500  ; porta 53
    mov [rdx + 4], r14d
    mov qword [rdx + 8], 0
    mov r12d, 2                 ; due tentativi
.try:
    mov edi, ebx
    lea rsi, [dns_buf]
    mov rdx, r13
    xor r10d, r10d
    lea r8, [sockaddr]
    mov r9d, 16
    SYS 44
    test rax, rax
    js .close
    mov edi, ebx
    mov esi, 3000
    call poll_in
    test eax, eax
    jg .recv
    dec r12d
    jnz .try
    jmp .close
.recv:
    mov edi, ebx
    lea rsi, [dns_buf + 256]
    mov edx, 256
    xor r10d, r10d
    xor r8d, r8d
    xor r9d, r9d
    SYS 45
    test rax, rax
    jle .close
    lea rsi, [dns_buf + 256]
    lea rdx, [rsi + rax]
    mov edi, ebx
    push rdx
    push rsi
    SYS 3
    pop rsi
    pop rdx
    call dns_answer
    jc .fail
    jmp .ok
.close:
    mov edi, ebx
    SYS 3
.fail:
.badname:
    stc
    jmp .out
.ok:
    clc
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; dns_answer: rsi = risposta, rdx = fine -> eax = primo indirizzo A, CF se non ce n'e'
dns_answer:
    lea rax, [rsi + 12]
    cmp rax, rdx
    ja .no
    cmp word [rsi], 0x4752
    jne .no
    movzx r8d, word [rsi + 6]   ; numero di risposte (ordine di rete)
    rol r8w, 8
    movzx r8d, r8w
    movzx r9d, word [rsi + 4]   ; domande
    rol r9w, 8
    movzx r9d, r9w
    mov rdi, rax
.q:
    test r9d, r9d
    jz .a
    call .skipname
    jc .no
    add rdi, 4
    dec r9d
    jmp .q
.a:
    test r8d, r8d
    jz .no
    call .skipname
    jc .no
    lea rax, [rdi + 10]
    cmp rax, rdx
    ja .no
    movzx ecx, word [rdi]       ; tipo
    rol cx, 8
    movzx r10d, word [rdi + 8]  ; lunghezza dati
    rol r10w, 8
    movzx r10d, r10w
    add rdi, 10
    lea rax, [rdi + r10]
    cmp rax, rdx
    ja .no
    cmp cx, 1
    jne .next
    cmp r10d, 4
    jne .next
    mov eax, [rdi]
    clc
    ret
.next:
    add rdi, r10
    dec r8d
    jmp .a
.no:
    stc
    ret
; .skipname: rdi = inizio del nome -> rdi dopo il nome (anche se compresso)
.skipname:
    cmp rdi, rdx
    jae .sn_bad
    movzx eax, byte [rdi]
    test eax, eax
    jz .sn_zero
    cmp al, 0xC0
    jae .sn_ptr
    lea rdi, [rdi + rax + 1]
    jmp .skipname
.sn_ptr:
    add rdi, 2
    clc
    ret
.sn_zero:
    inc rdi
    clc
    ret
.sn_bad:
    stc
    ret

; ============================================================================
;  HTTP
; ============================================================================
; decode_body: rdi = inizio della risposta (intestazioni), rsi = corpo, rdx = lunghezza
; -> rax = corpo decodificato, rdx = lunghezza; CF se la codifica non va
decode_body:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rsi
    mov r13, rdx
    mov rbx, rdi
    mov rsi, rdi                ; intestazioni: fino al corpo
    mov rdx, r12
    mov rdi, h_cenc
    call hdr_find
    test rax, rax
    jz .same
    mov edx, [rax]
    or edx, 0x20202020
    cmp rcx, 8
    jb .ng
    cmp edx, 'iden'             ; identity
    je .same
.ng:
    cmp rcx, 2
    jne .ng2
    and edx, 0xFFFF
    cmp edx, 'br'
    je .br
.ng2:
    cmp rcx, 4
    jb .bad
    cmp edx, 'gzip'
    je .gzip
    cmp edx, 'x-gz'
    je .gzip
    cmp rcx, 7
    jb .bad
    cmp edx, 'defl'
    je .defl
    jmp .bad
.gzip:                          ; 1f 8b 08 flag mtime(4) xfl os [extra] [nome] [commento] [crc16]
    cmp r13, 18
    jb .bad
    cmp word [r12], 0x8B1F
    jne .bad
    cmp byte [r12 + 2], 8
    jne .bad
    movzx ecx, byte [r12 + 3]
    lea rsi, [r12 + 10]
    lea r8, [r12 + r13]
    test cl, 4                  ; FEXTRA
    jz .g1
    movzx eax, word [rsi]
    lea rsi, [rsi + rax + 2]
.g1:
    test cl, 8                  ; FNAME
    jz .g2
    call .skipz
.g2:
    test cl, 16                 ; FCOMMENT
    jz .g3
    call .skipz
.g3:
    test cl, 2                  ; FHCRC
    jz .g4
    add rsi, 2
.g4:
    lea rax, [r8 - 8]
    cmp rsi, rax
    ja .bad
    mov r14d, [r8 - 4]          ; ISIZE: la lunghezza originale (mod 2^32)
    mov rdx, rax
    sub rdx, rsi
    cmp r14, 256 << 20
    ja .bad
    jmp .inf
.defl:                          ; zlib (78 xx) o deflate puro
    mov rsi, r12
    mov rdx, r13
    cmp r13, 2
    jb .bad
    movzx eax, byte [r12]
    and eax, 0x0F
    cmp eax, 8
    jne .raw
    movzx eax, byte [r12]
    shl eax, 8
    mov al, [r12 + 1]
    xor edx, edx
    mov ecx, 31
    div ecx
    test edx, edx               ; (CMF*256 + FLG) multiplo di 31: intestazione zlib
    mov rsi, r12
    mov rdx, r13
    jnz .raw
    add rsi, 2
    sub rdx, 2
.raw:
    mov r14, r13                ; capienza: 30 volte, tra 64 KiB e 64 MiB
    imul r14, r14, 30
    cmp r14, 64 << 10
    jae .r1
    mov r14d, 64 << 10
.r1:
    cmp r14, 64 << 20
    jbe .inf
    mov r14d, 64 << 20
.inf:                           ; rsi = dati deflate, rdx = lunghezza, r14 = capienza
    push rsi
    push rdx
    lea rdi, [r14 + 16]
    call palloc
    mov rbx, rax
    pop rdx
    pop rsi
    mov rdi, rbx
    mov rcx, r14
    call inflate
    test rax, rax
    js .bad
    lea rcx, [rbx + rax + 16]   ; dell'arena si tiene solo cio' che e' scritto
    and rcx, -16
    mov [page_ptr], rcx
    mov rdx, rax
    mov rax, rbx
    clc
    jmp .out
.br:                            ; Brotli: capienza 40 volte (tra 64 KiB e 64 MiB), poi 64 MiB
    mov r14, r13
    imul r14, r14, 40
    cmp r14, 64 << 10
    jae .b1
    mov r14d, 64 << 10
.b1:
    cmp r14, 64 << 20
    jbe .b2
    mov r14d, 64 << 20
.b2:
    lea rdi, [r14 + 16]
    call palloc
    mov rbx, rax
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    mov rcx, r14
    call brotli_decode
    test rax, rax
    jns .bok
    mov [page_ptr], rbx         ; non bastava? si riprova una volta con il massimo
    cmp r14, 64 << 20
    jae .bad
    mov r14d, 64 << 20
    jmp .b2
.bok:
    lea rcx, [rbx + rax + 16]
    and rcx, -16
    mov [page_ptr], rcx
    mov rdx, rax
    mov rax, rbx
    clc
    jmp .out
.same:
    mov rax, r12
    mov rdx, r13
    clc
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.bad:
    stc
    jmp .out
.skipz:                         ; rsi su una stringa terminata da 0 -> dopo lo 0
    cmp rsi, r8
    jae .sz
    lodsb
    test al, al
    jnz .skipz
.sz:
    ret

; resp_complete: rdi = risposta, rsi = byte arrivati -> eax = 1 se e' gia' tutta
; (Content-Length raggiunto, ultimo pezzo "chunked", 204/304 senza corpo). Serve con i
; server che tengono aperta la connessione nonostante "Connection: close".
resp_complete:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    lea r12, [rdi + rsi]        ; fine dei dati
    cmp rsi, 16
    jb .no
.h:                             ; fine delle intestazioni
    lea rax, [rdi + 3]
    cmp rax, r12
    jae .no
    cmp dword [rdi], 0x0A0D0A0D
    je .hend
    inc rdi
    jmp .h
.hend:
    lea r13, [rdi + 4]          ; inizio del corpo
    cmp word [rbx + 9], '20'    ; 204 e 304: niente corpo
    jne .s3
    cmp byte [rbx + 11], '4'
    je .yes
.s3:
    cmp word [rbx + 9], '30'
    jne .cl
    cmp byte [rbx + 11], '4'
    je .yes
.cl:
    mov rsi, rbx
    mov rdx, r13
    mov rdi, h_te               ; chunked prima di Content-Length (come HTTP/1.1)
    call hdr_find
    test rax, rax
    jnz .chunked
    mov rsi, rbx
    mov rdx, r13
    mov rdi, h_clen
    call hdr_find
    test rax, rax
    jz .no                      ; ne' l'uno ne' l'altro: si legge fino alla chiusura
    xor r14d, r14d
.dg:
    test rcx, rcx
    jz .cmpl
    movzx edx, byte [rax]
    sub edx, '0'
    cmp edx, 9
    ja .cmpl
    imul r14, r14, 10
    add r14, rdx
    inc rax
    dec rcx
    jmp .dg
.cmpl:
    mov rax, r12
    sub rax, r13
    cmp rax, r14
    jae .yes
    jmp .no
.chunked:                       ; si percorrono i pezzi: dimensione esadecimale, dati, CRLF
    mov rdi, r13
.ck:
    xor r14d, r14d
    xor ecx, ecx                ; cifre lette
.hx:
    cmp rdi, r12
    jae .no
    movzx eax, byte [rdi]
    mov edx, eax
    sub edx, '0'
    cmp edx, 9
    jbe .dig
    or eax, 0x20
    sub eax, 'a'
    cmp eax, 5
    ja .hxe
    lea edx, [rax + 10]
.dig:
    cmp ecx, 15                 ; dimensioni assurde: si legge fino alla chiusura
    jae .no
    shl r14, 4
    add r14, rdx
    inc ecx
    inc rdi
    jmp .hx
.hxe:
    test ecx, ecx
    jz .no
.tl:                            ; fino a fine riga (estensioni comprese)
    cmp rdi, r12
    jae .no
    cmp byte [rdi], 10
    je .lf
    inc rdi
    jmp .tl
.lf:
    inc rdi
    test r14, r14
    jz .last
    lea rdi, [rdi + r14 + 2]
    cmp rdi, r12
    ja .no
    jmp .ck
.last:                          ; dopo il pezzo vuoto: una riga vuota (senza trailer)
    lea rax, [rdi + 2]
    cmp rax, r12
    jbe .yes
.no:
    xor eax, eax
    jmp .out
.yes:
    mov eax, 1
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; hdr_find: rsi = inizio intestazioni, rdx = fine, rdi = nome minuscolo con ':'
; -> rax = valore (senza spazi iniziali), rcx = lunghezza; rax = 0 se non c'e'
hdr_find:
    push rbx
    push r12
    mov r12, rdi
.line:
    cmp rsi, rdx
    jae .none
    mov rbx, rsi
    mov rdi, r12
.cmp:
    mov al, [rdi]
    test al, al
    jz .found
    mov cl, [rsi]
    or cl, 0x20
    cmp cl, al
    jne .skip
    inc rsi
    inc rdi
    jmp .cmp
.skip:
    mov rsi, rbx
.sk:
    cmp rsi, rdx
    jae .none
    cmp byte [rsi], 10
    je .nl
    inc rsi
    jmp .sk
.nl:
    inc rsi
    jmp .line
.found:
.sp:
    cmp rsi, rdx
    jae .none
    cmp byte [rsi], ' '
    jne .v
    inc rsi
    jmp .sp
.v:
    mov rax, rsi
.ve:
    cmp rsi, rdx
    jae .vend
    cmp byte [rsi], 13
    je .vend
    cmp byte [rsi], 10
    je .vend
    inc rsi
    jmp .ve
.vend:
    mov rcx, rsi
    sub rcx, rax
    jmp .out
.none:
    xor eax, eax
    xor ecx, ecx
.out:
    pop r12
    pop rbx
    ret

; dechunk: rsi = corpo, rdx = fine -> rax = nuova lunghezza (decodifica sul posto)
dechunk:
    mov rdi, rsi                ; scrittura
    mov r8, rsi                 ; inizio, per la lunghezza
.l:
    xor eax, eax                ; dimensione in esadecimale
    xor ecx, ecx
.h:
    cmp rsi, rdx
    jae .end
    movzx r9d, byte [rsi]
    mov r10d, r9d
    sub r9d, '0'
    cmp r9d, 9
    jbe .dg
    mov r9d, r10d
    or r9d, 0x20
    sub r9d, 'a' - 10
    cmp r9d, 10
    jb .hend
    cmp r9d, 15
    ja .hend
.dg:
    shl rax, 4
    add rax, r9
    inc rsi
    inc ecx
    jmp .h
.hend:
.eol:                           ; fino a fine riga (salta le estensioni)
    cmp rsi, rdx
    jae .end
    cmp byte [rsi], 10
    je .data
    inc rsi
    jmp .eol
.data:
    inc rsi
    test ecx, ecx
    jz .end
    test rax, rax
    jz .end                     ; ultimo pezzo
    lea r9, [rsi + rax]
    cmp r9, rdx
    jbe .copy
    mov rax, rdx
    sub rax, rsi
.copy:
    mov rcx, rax
    push rsi
    rep movsb
    pop rsi
    add rsi, rax
    ; dopo i dati: CRLF
    cmp rsi, rdx
    jae .end
    cmp byte [rsi], 13
    jne .nocr
    inc rsi
.nocr:
    cmp rsi, rdx
    jae .end
    cmp byte [rsi], 10
    jne .l
    inc rsi
    jmp .l
.end:
    mov byte [rdi], 0
    mov rax, rdi
    sub rax, r8
    ret

; http_fetch: rdi = indirizzo http(s) -> rax = corpo (nell'arena), rdx = byte; rax = 0 se fallisce
; (net_msg dice perche'; final_url = indirizzo finale dopo i reindirizzamenti)
http_fetch:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov qword [net_msg], 0
    mov qword [final_url], 0
    mov byte [sent_ref], 0
    mov dword [resp_status], 0
    mov qword [resp_hdr], 0
    mov qword [resp_hlen], 0
    call cookie_init            ; nel processo principale, prima dei figli del precaricamento
    call ignore_sigpipe
    call cache_init
    mov rsi, rdi
    lea rdi, [http_url]
    call copy_cstr
    mov r15d, 6                 ; reindirizzamenti ancora permessi
.again:
    mov dword [use_tls], 0
    lea rdi, [http_url]
    mov rsi, s_https
    mov ecx, 8
    call .prefix
    test eax, eax
    jz .plain
    mov dword [use_tls], 1
    mov dword [port], 443
    lea rsi, [http_url + 8]
    jmp .parse
.plain:
    lea rdi, [http_url]
    mov rsi, s_http
    mov ecx, 7
    call .prefix
    test eax, eax
    jnz .parse1
    mov qword [net_msg], m_big
    jmp .fail
.parse1:
    mov dword [port], 80
    lea rsi, [http_url + 7]
.parse:
    lea rdi, [host_buf]
    xor ecx, ecx
.h:
    mov al, [rsi]
    test al, al
    jz .hend
    cmp al, ':'
    je .hend
    cmp al, '/'
    je .hend
    cmp al, '?'
    je .hend
    cmp al, '#'
    je .hend
    cmp ecx, 250
    jae .bigname
    mov [rdi], al
    inc rdi
    inc rsi
    inc ecx
    jmp .h
.bigname:
    mov qword [net_msg], m_big
    jmp .fail
.hend:
    mov byte [rdi], 0
    test ecx, ecx
    jz .bigname
    cmp byte [rsi], ':'
    jne .path
    inc rsi
    xor eax, eax
.pn:
    movzx ecx, byte [rsi]
    sub ecx, '0'
    cmp ecx, 9
    ja .pend
    imul eax, eax, 10
    add eax, ecx
    cmp eax, 65535
    ja .bigname
    inc rsi
    jmp .pn
.pend:
    test eax, eax
    jz .bigname
    mov [port], eax
.path:
    lea rdi, [path_buf]
    cmp byte [rsi], '/'
    je .pcopy
    mov byte [rdi], '/'
    inc rdi
.pcopy:
    mov al, [rsi]
    test al, al
    jz .pend2
    cmp al, '#'
    je .pend2
    mov [rdi], al
    inc rdi
    inc rsi
    jmp .pcopy
.pend2:
    mov byte [rdi], 0
    mov dword [c_try], 0        ; GET semplice gia' in memoria e ancora fresca: niente rete
    cmp qword [req_method], 0
    jne .nocache
    cmp qword [req_headers], 0
    jne .nocache
    lea rdi, [http_url]
    call cache_get
    mov [c_try], eax
    cmp eax, 1
    jne .nocache
    call cache_copy
    test rax, rax
    jz .nocache0
    mov r12, rax
    mov r13, rdx
    jmp .resp
.nocache0:
    mov dword [c_try], 0
.nocache:
    call kc_take                ; connessione gia' aperta con lo stesso server?
    jc .newconn
    mov ebx, eax
    mov dword [kc_reused], 1
    jmp .req
.newconn:
    mov dword [kc_reused], 0
    ; indirizzo del server
    lea rdi, [host_buf]
    call resolve_host
    jnc .haveip
    mov qword [net_msg], m_dns
    jmp .fail
.haveip:
    mov r14d, eax
    mov edi, 2
    mov esi, 1                  ; TCP
    xor edx, edx
    SYS 41
    test eax, eax
    jns .sock
    mov qword [net_msg], m_conn
    jmp .fail
.sock:
    mov ebx, eax
    lea rsi, [sockaddr]
    mov word [rsi], 2
    mov eax, [port]
    xchg al, ah
    mov [rsi + 2], ax
    mov [rsi + 4], r14d
    mov qword [rsi + 8], 0
    mov edi, ebx
    call tcp_connect
    test eax, eax
    jz .connected
    mov qword [net_msg], m_conn
    cmp eax, -110
    jne .closefail
    mov qword [net_msg], m_time
    jmp .closefail
.connected:
    cmp dword [use_tls], 0
    je .req
    mov edi, ebx
    lea rsi, [host_buf]
    call tls_connect
    test eax, eax
    jz .req
    call tls_errmsg
    cmp eax, -2
    jne .t1
    mov qword [net_msg], m_time
.t1:
    cmp eax, -7
    jne .t2
    mov qword [net_msg], m_tlsun
.t2:
    cmp eax, -8
    jne .t3
    mov qword [net_msg], m_cert
.t3:
    cmp eax, -10
    jne .t4
    mov qword [net_msg], m_cert
.t4:
    cmp eax, -9
    jne .t5
    mov qword [net_msg], m_name
.t5:
    cmp eax, -11
    jne .t6
    mov qword [net_msg], m_nocert
.t6:
    jmp .closefail
.req:
    ; richiesta
    lea rdi, [req_buf]
    mov rsi, r_get
    mov rax, [req_method]
    test rax, rax
    jz .meth
    mov rsi, rax
    call copy_cstr
    mov byte [rdi], ' '
    inc rdi
    jmp .meth2
.meth:
    call copy_cstr
.meth2:
    lea rsi, [path_buf]
    call copy_cstr
    mov rsi, r_mid
    call copy_cstr
    lea rsi, [host_buf]
    call copy_cstr
    mov eax, 80
    cmp dword [use_tls], 0
    je .dp
    mov eax, 443
.dp:
    cmp [port], eax
    je .nop
    mov byte [rdi], ':'
    inc rdi
    mov eax, [port]
    call .put_num
.nop:
    mov rsi, r_tail
    call copy_cstr
    call .referer
    call .origin
    call .cookies
    cmp dword [c_try], 2        ; copia scaduta: If-None-Match / If-Modified-Since
    jne .nocond
    call cache_cond
.nocond:
    mov rsi, [req_headers]      ; intestazioni della pagina (fetch/XHR), se ci stanno
    test rsi, rsi
    jz .xh
    push rdi
    mov rdi, rsi
    call cstr_len
    pop rdi
    lea rcx, [req_buf + 24000]
    sub rcx, rdi
    cmp rax, rcx
    jae .xh
    mov rsi, [req_headers]
    call copy_cstr
.xh:
    cmp qword [req_body], 0
    je .nob
    mov rsi, r_clen
    call copy_cstr
    mov rax, [req_blen]
    call .put_num
    mov rsi, r_crlf
    call copy_cstr
.nob:
    mov rsi, r_crlf
    call copy_cstr
    lea rsi, [req_buf]
    mov rdx, rdi
    sub rdx, rsi
    call .send
    jc .closefail
    mov rsi, [req_body]         ; il corpo
    test rsi, rsi
    jz .sent
    mov rdx, [req_blen]
    test rdx, rdx
    jz .sent
    call .send
    jc .closefail
.sent:
    mov dword [kc_done], 0
    mov edi, RMAX
    call palloc
    mov [recv_buf], rax
    mov r12, rax                ; buffer
    xor r13d, r13d              ; byte ricevuti
    cmp dword [use_tls], 0
    je .recv
.trecv:                         ; ricezione cifrata: tls_recv fa da se' l'attesa
    lea rdi, [r12 + r13]
    mov esi, RMAX - 1
    sub esi, r13d
    jz .done
    call tls_recv
    test eax, eax
    jg .tgot
    jz .done
    test r13, r13               ; errore: va bene se qualcosa e' gia' arrivato
    jnz .done
    call tls_errmsg
    cmp eax, -2
    jne .te
    mov qword [net_msg], m_time
.te:
    jmp .closefail
.tgot:
    add r13, rax
    mov rdi, r12
    mov rsi, r13
    call resp_complete
    mov [kc_done], eax
    test eax, eax
    jnz .done
    jmp .trecv
.recv:
    mov edi, ebx
    mov esi, TIMEOUT
    call poll_in
    test eax, eax
    jg .read
    jz .timeout
    jmp .done
.read:
    mov edi, ebx
    lea rsi, [r12 + r13]
    mov edx, RMAX - 1
    sub edx, r13d
    jz .done
    SYS 0
    test rax, rax
    jle .done
    add r13, rax
    mov rdi, r12
    mov rsi, r13
    call resp_complete
    mov [kc_done], eax
    test eax, eax
    jnz .done
    jmp .recv
.timeout:
    test r13, r13
    jnz .done
    mov qword [net_msg], m_time
    jmp .closefail
.done:
    test r13, r13               ; connessione riusata ma chiusa dal server: si rifa' da capo
    jnz .dkeep
    cmp dword [kc_reused], 0
    jne .retry
.dkeep:
    call .keep_or_close
    lea rax, [r12 + r13 + 16]   ; dell'arena si tiene solo cio' che e' arrivato
    and rax, -16                ; (piu' lo zero finale): il resto torna libero
    mov [page_ptr], rax
    mov qword [recv_buf], 0
    cmp r13, 12
    jb .resp
    cmp dword [c_try], 2        ; 304: vale la copia in memoria
    jne .cput
    cmp dword [r12 + 8], ' 304'
    jne .cput
    mov rsi, r12
    mov rdx, r13
    call cache_touch
    call cache_copy
    test rax, rax
    jz .resp
    mov r12, rax
    mov r13, rdx
    jmp .resp
.cput:
    cmp dword [kc_done], 0      ; solo risposte complete (lunghezza nota) di GET semplici
    je .resp
    cmp qword [req_method], 0
    jne .resp
    cmp qword [req_headers], 0
    jne .resp
    lea rdi, [http_url]
    mov rsi, r12
    mov rdx, r13
    call cache_put
.resp:
    ; risposta: "HTTP/1.x NNN"
    cmp r13, 12
    jb .badresp
    cmp dword [r12], 'HTTP'
    jne .badresp
    movzx eax, byte [r12 + 9]
    sub eax, '0'
    imul eax, eax, 10
    movzx ecx, byte [r12 + 10]
    sub ecx, '0'
    add eax, ecx
    imul eax, eax, 10
    movzx ecx, byte [r12 + 11]
    sub ecx, '0'
    add eax, ecx
    mov ebp, eax                ; codice di stato
    mov [resp_status], eax
    ; fine delle intestazioni
    mov rsi, r12
    lea rdx, [r12 + r13]
.hdr:
    lea rax, [rsi + 4]
    cmp rax, rdx
    ja .badresp
    cmp dword [rsi], 0x0A0D0A0D
    je .hdrend
    inc rsi
    jmp .hdr
.hdrend:
    lea r14, [rsi + 4]          ; corpo
    push rsi                    ; Set-Cookie (anche nei reindirizzamenti)
    call .setcookies
    pop rsi
    mov [resp_hdr], r12
    lea rax, [rsi + 2]
    sub rax, r12
    mov [resp_hlen], rax
    mov rdx, rsi                ; fine intestazioni
    mov rsi, r12
    ; reindirizzamento?
    cmp ebp, 301
    je .redir
    cmp ebp, 302
    je .redir
    cmp ebp, 303
    je .redir
    cmp ebp, 307
    je .redir
    cmp ebp, 308
    jne .body
.redir:
    push rdx
    mov rsi, r12
    mov rdi, h_location
    call hdr_find
    pop rdx
    test rax, rax
    jz .body
    dec r15d
    jz .loop
    cmp ebp, 307
    jae .keep
    mov qword [req_method], 0   ; 301/302/303: si continua con GET, senza corpo (ne' il suo Content-Type)
    mov qword [req_body], 0
    mov qword [req_blen], 0
    mov qword [req_headers], 0
.keep:
    mov rdx, rax
    mov rcx, rcx
    lea rdi, [tmp_url2]
    lea rsi, [http_url]
    call url_resolve
    lea rdi, [http_url]
    lea rsi, [tmp_url2]
    call copy_cstr
    jmp .again
.loop:
    mov qword [net_msg], m_loop
    jmp .fail
.body:
    push rdx
    mov rsi, r12
    mov rdi, h_te
    call hdr_find
    pop rdx
    mov r8d, 0
    test rax, rax
    jz .nochunk
    cmp rcx, 7
    jb .nochunk
    cmp dword [rax], 'chun'
    je .ischunk
    mov ecx, [rax]
    or ecx, 0x20202020
    cmp ecx, 'chun'
    jne .nochunk
.ischunk:
    mov r8d, 1
.nochunk:
    lea rdx, [r12 + r13]        ; fine dei dati
    mov rsi, r14
    test r8d, r8d
    jz .plainbody
    call dechunk
    mov rdx, rax
    jmp .ret
.plainbody:
    mov rdx, rdx
    sub rdx, rsi
.ret:
    mov rdi, r12                ; Content-Encoding: gzip/deflate
    mov rsi, r14
    call decode_body
    jc .badenc
    mov r14, rax
    mov rax, r14
    lea rcx, [http_url]
    mov [final_url], rcx
    jmp .out
.badenc:
    mov qword [net_msg], m_enc
    jmp .fail
.badresp:
    mov qword [net_msg], m_bad
    jmp .fail
.closefail:
    cmp dword [kc_reused], 0
    jne .retry
    mov edi, ebx
    SYS 3
    mov rax, [recv_buf]         ; errore prima di ricevere: il buffer
    test rax, rax               ; (ancora a zero) torna libero
    jz .fail
    mov [page_ptr], rax
    mov qword [recv_buf], 0
.fail:
    xor eax, eax
    xor edx, edx
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
; .retry: la connessione riusata non va piu': la si chiude e si ricomincia con una nuova
.retry:
    mov dword [kc_reused], 0
    mov qword [net_msg], 0
    mov edi, ebx
    SYS 3
    mov rax, [recv_buf]
    test rax, rax
    jz .again
    mov [page_ptr], rax
    mov qword [recv_buf], 0
    jmp .again
; .keep_or_close: risposta finita (r12, r13 byte; ebx = socket): HTTP/1.1, lunghezza nota e niente
; "Connection: close" -> la connessione resta aperta per la prossima richiesta allo stesso server
.keep_or_close:
    cmp dword [kc_done], 0
    je .kclose
    cmp r13, 12
    jb .kclose
    cmp dword [r12 + 4], '/1.1'
    jne .kclose
    mov rsi, r12
    lea rdx, [r12 + r13]
    mov rdi, h_conn
    call hdr_find
    test rax, rax
    jz .kkeep
    cmp rcx, 5
    jb .kkeep
    mov edx, [rax]
    or edx, 0x20202020
    cmp edx, 'clos'
    je .kclose
.kkeep:
    lea eax, [rbx + 1]
    mov [kc_fd1], eax
    mov eax, [port]
    mov [kc_port], eax
    mov eax, [use_tls]
    mov [kc_tls], eax
    lea rdi, [kc_host]
    lea rsi, [host_buf]
    call copy_cstr
    ret
.kclose:
    mov edi, ebx
    SYS 3
    ret
; .cookies: rdi = fine della richiesta -> aggiunge "Cookie: ..." se ce ne sono; rdi avanza
.cookies:
    push rbx
    push r12
    mov r12, rdi
    lea rdi, [ref_url]          ; da un altro sito: niente SameSite=Strict (e niente Lax se non e' GET)
    lea rsi, [http_url]
    call cookie_cross
    xor ecx, ecx
    test eax, eax
    jz .ck1
    mov ecx, 2
    cmp qword [req_method], 0
    je .ck1
    mov ecx, 6
.ck1:
    lea rdi, [r12 + 8]
    mov esi, 8192
    lea rdx, [http_url]
    call cookie_get
    mov rdi, r12
    test rax, rax
    jz .ck2
    mov rbx, rax
    mov rsi, r_cookie           ; "Cookie: " davanti al valore gia' scritto
    mov rcx, [rsi]
    mov [rdi], rcx
    lea rdi, [rdi + rbx + 8]
    mov word [rdi], 0x0A0D
    add rdi, 2
    mov byte [rdi], 0
.ck2:
    pop r12
    pop rbx
    ret
; .setcookies: r12 = risposta, rsi = fine delle intestazioni: ogni Set-Cookie nel barattolo
.setcookies:
    push rbx
    push r13
    mov r13, rsi
    mov rbx, r12
.sk1:
    mov rsi, rbx
    mov rdx, r13
    mov rdi, h_setck
    call hdr_find
    test rax, rax
    jz .sk2
    lea rbx, [rax + rcx]
    mov rdi, rax
    mov rsi, rcx
    lea rdx, [http_url]
    xor ecx, ecx
    call cookie_set
    jmp .sk1
.sk2:
    pop r13
    pop rbx
    ret
; .send: rsi = dati, rdx = byte (ebx = socket) -> CF se non riesce
; .referer: rdi = fine della richiesta -> aggiunge "Referer: ..." secondo la politica predefinita
; dei browser (strict-origin-when-cross-origin): stessa origine -> indirizzo intero senza #frammento,
; altra origine -> solo l'origine e "/", da https a http -> niente. rdi avanza.
.referer:
    push rbx
    push r12
    push r13
    lea rbx, [ref_url]
    mov eax, [rbx]
    or eax, 0x20202020
    cmp eax, 'http'
    jne .rfno
    xor r12d, r12d              ; lunghezza dell'origine del referente ("https://host:porta")
    mov al, [rbx + 4]
    or al, 0x20
    cmp al, 's'
    jne .rfh
    cmp dword [use_tls], 0      ; da https a http: niente Referer
    je .rfno
.rfh:
    mov rsi, rbx                ; trova la fine dell'origine: il primo / ? # dopo "://"
.rfs:
    cmp byte [rsi], ':'
    je .rfs2
    cmp byte [rsi], 0
    je .rfno
    inc rsi
    jmp .rfs
.rfs2:
    add rsi, 3
.rfo:
    mov al, [rsi]
    test al, al
    jz .rfoe
    cmp al, '/'
    je .rfoe
    cmp al, '?'
    je .rfoe
    cmp al, '#'
    je .rfoe
    cmp al, '@'                 ; credenziali: il referente non ne ha (le scartiamo tutte)
    je .rfno
    inc rsi
    jmp .rfo
.rfoe:
    mov r12, rsi
    sub r12, rbx
    ; stessa origine? confronta con http_url (senza maiuscole/minuscole)
    xor ecx, ecx
.rfc:
    cmp rcx, r12
    je .rfc2
    mov al, [rbx + rcx]
    mov dl, [http_url + rcx]
    test dl, dl
    jz .rfcross
    or al, 0x20
    or dl, 0x20
    cmp al, dl
    jne .rfcross
    inc rcx
    jmp .rfc
.rfc2:
    mov dl, [http_url + rcx]    ; l'origine di http_url deve finire qui
    test dl, dl
    jz .rfsame
    cmp dl, '/'
    je .rfsame
    cmp dl, '?'
    je .rfsame
    cmp dl, '#'
    je .rfsame
.rfcross:
    mov rsi, r_ref
    call copy_cstr
    mov r13, rdi                ; inizio del valore
    mov rsi, rbx
    mov rcx, r12
    rep movsb
    mov byte [rdi], '/'
    inc rdi
    jmp .rfend
.rfsame:
    mov rsi, r_ref
    call copy_cstr
    mov r13, rdi
    mov rsi, rbx
    xor ecx, ecx
.rfcp:
    mov al, [rsi]
    test al, al
    jz .rfcpe
    cmp al, '#'
    je .rfcpe
    mov [rdi], al
    inc rdi
    inc rsi
    inc ecx
    cmp ecx, 1500               ; non oltre lo spazio della richiesta
    jb .rfcp
.rfcpe:
.rfend:
    mov rsi, r13                ; il valore mandato diventa document.referrer (se e' la pagina)
    mov rcx, rdi
    sub rcx, r13
    push rdi
    lea rdi, [sent_ref]
    rep movsb
    mov byte [rdi], 0
    pop rdi
    mov byte [rdi], 13
    mov byte [rdi + 1], 10
    add rdi, 2
    mov byte [rdi], 0
.rfno:
    pop r13
    pop r12
    pop rbx
    ret

; .origin: richieste non GET (moduli POST, fetch): "Origin: schema://host[:porta]" della pagina che le fa
; (molti siti la controllano contro il CSRF); senza pagina "null"
.origin:
    cmp qword [req_method], 0
    je .orr
    lea rsi, [ref_url]
    mov eax, [rsi]
    or eax, 0x20202020
    cmp eax, 'http'
    jne .onull
    mov rcx, rsi
.ors:
    cmp byte [rcx], ':'
    je .ors2
    cmp byte [rcx], 0
    je .onull
    inc rcx
    jmp .ors
.ors2:
    add rcx, 3
.oro:
    mov al, [rcx]
    test al, al
    jz .oroe
    cmp al, '/'
    je .oroe
    cmp al, '?'
    je .oroe
    cmp al, '#'
    je .oroe
    cmp al, '@'
    je .onull
    inc rcx
    jmp .oro
.oroe:
    sub rcx, rsi
    cmp rcx, 300
    ja .onull
    push rsi
    push rcx
    mov rsi, r_origin
    call copy_cstr
    pop rcx
    pop rsi
.orc:
    mov al, [rsi]               ; schema e host in minuscolo
    cmp al, 'A'
    jb .orc2
    cmp al, 'Z'
    ja .orc2
    or al, 0x20
.orc2:
    mov [rdi], al
    inc rdi
    inc rsi
    dec rcx
    jnz .orc
    mov byte [rdi], 13
    mov byte [rdi + 1], 10
    add rdi, 2
    mov byte [rdi], 0
    ret
.onull:
    mov rsi, r_onull
    call copy_cstr
.orr:
    ret

.send:
    cmp dword [use_tls], 0
    je .sp
    mov rdi, rsi
    mov rsi, rdx
    call tls_send
    test eax, eax
    js .serr
    clc
    ret
.sp:
    test rdx, rdx
    jz .sok
    push rsi
    push rdx
    mov edi, ebx
    mov eax, 1
    syscall
    pop rdx
    pop rsi
    test rax, rax
    jle .serr
    add rsi, rax
    sub rdx, rax
    jmp .sp
.sok:
    clc
    ret
.serr:
    mov qword [net_msg], m_conn
    stc
    ret
; .prefix: rdi (stringa C) comincia con rsi (ecx byte)? -> eax
.prefix:
    xor eax, eax
.pl:
    mov dl, [rdi]
    or dl, 0x20
    mov r8b, [rsi]
    or r8b, 0x20
    cmp dl, r8b
    jne .pnx
    inc rdi
    inc rsi
    dec ecx
    jnz .pl
    mov eax, 1
.pnx:
    ret
; .put_num: eax -> cifre decimali in rdi
.put_num:
    lea rsi, [num_buf + 24]
    mov ecx, 10
    mov r8, rsi
.pd:
    xor edx, edx
    div ecx
    add dl, '0'
    dec rsi
    mov [rsi], dl
    test eax, eax
    jnz .pd
.pc:
    mov al, [rsi]
    mov [rdi], al
    inc rsi
    inc rdi
    cmp rsi, r8
    jb .pc
    ret

; tls_errmsg: eax = errore del TLS (< 0) -> net_msg = messaggio con il codice
; (e l'allarme ricevuto, se -5). eax resta com'era.
tls_errmsg:
    push rax
    push rbx
    mov ebx, eax
    lea rax, [m_tls12]
    cmp ebx, -5
    jne .gen
    cmp dword [tls_alert], 70   ; protocol_version: ne 1.3 ne 1.2
    je .set
    lea rax, [m_tls40]
    cmp dword [tls_alert], 40   ; handshake_failure: nessun cifrario o gruppo in comune
    je .set
.gen:
    lea rdi, [tls_msgbuf]
    lea rsi, [m_tls]
    call copy_cstr
    mov eax, ebx
    neg eax
    call .dec
    cmp ebx, -5
    jne .end
    lea rsi, [m_tlsal]
    call copy_cstr
    mov eax, [tls_alert]
    call .dec
.end:
    mov word [rdi], ').'
    mov byte [rdi + 2], 0
    lea rax, [tls_msgbuf]
.set:
    mov [net_msg], rax
    pop rbx
    pop rax
    ret
.dec:                           ; eax (< 1000) in decimale a rdi
    mov ecx, 100
.d1:
    cmp eax, ecx
    jae .d2
    cmp ecx, 1
    je .d2
    push rax
    xor edx, edx
    mov eax, ecx
    mov ecx, 10
    div ecx
    mov ecx, eax
    pop rax
    jmp .d1
.d2:
    xor edx, edx
    div ecx
    add al, '0'
    mov [rdi], al
    inc rdi
    mov eax, edx
    cmp ecx, 1
    je .dret
    push rax
    xor edx, edx
    mov eax, ecx
    mov ecx, 10
    div ecx
    mov ecx, eax
    pop rax
    jmp .d2
.dret:
    ret

; kc_take: (host_buf, port, use_tls) -> CF = 0 e eax = descrittore se la connessione tenuta aperta e'
; con lo stesso server ed e' ancora viva (niente dati ne' chiusura in attesa); altrimenti la chiude, CF = 1
kc_take:
    mov eax, [kc_fd1]
    test eax, eax
    jz .no
    mov eax, [port]
    cmp eax, [kc_port]
    jne .drop
    mov eax, [use_tls]
    cmp eax, [kc_tls]
    jne .drop
    lea rsi, [host_buf]
    lea rdi, [kc_host]
.c: mov al, [rsi]
    cmp al, [rdi]
    jne .drop
    inc rsi
    inc rdi
    test al, al
    jnz .c
    mov edi, [kc_fd1]
    dec edi
    xor esi, esi
    call poll_in                ; qualcosa da leggere ora = chiusa (o spazzatura): non si usa
    test eax, eax
    jnz .drop
    mov eax, [kc_fd1]
    dec eax
    mov dword [kc_fd1], 0
    clc
    ret
.drop:
    call kc_drop
.no:
    stc
    ret

; kc_drop: chiude la connessione tenuta aperta (anche nei figli del precaricamento, che ne hanno una copia)
kc_drop:
    mov edi, [kc_fd1]
    test edi, edi
    jz .r
    dec edi
    SYS 3
    mov dword [kc_fd1], 0
.r: ret

; ignore_sigpipe: scrivere su una connessione chiusa dal server non deve uccidere Girino
ignore_sigpipe:
    cmp dword [sig_done], 0
    jne .r
    mov dword [sig_done], 1
    sub rsp, 40
    mov qword [rsp], 1          ; SIG_IGN
    mov qword [rsp + 8], 0
    mov qword [rsp + 16], 0
    mov qword [rsp + 24], 0
    push rdi
    mov edi, 13                 ; SIGPIPE
    lea rsi, [rsp + 8]
    xor edx, edx
    mov r10d, 8
    SYS 13
    pop rdi
    add rsp, 40
.r: ret

; set_referrer: rdi = indirizzo (C) o 0: da ora le richieste partono da questo documento
set_referrer:
    mov rsi, rdi
    lea rdi, [ref_url]
    mov byte [rdi], 0
    test rsi, rsi
    jz .r
    mov ecx, 2047
.l:
    mov al, [rsi]
    mov [rdi], al
    test al, al
    jz .r
    inc rsi
    inc rdi
    dec ecx
    jnz .l
    mov byte [rdi], 0
.r:
    ret

; page_referrer: la pagina e' stata scaricata: document.referrer = il Referer mandato,
; e da ora le richieste (script, immagini, fetch) partono dalla pagina stessa
extern cur_url
page_referrer:
    lea rdi, [doc_ref]
    lea rsi, [sent_ref]
    call copy_cstr
    lea rdi, [cur_url]
    jmp set_referrer
