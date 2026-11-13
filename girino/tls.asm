; =============================================================================
;  Girino - tls.asm: client TLS 1.3 (RFC 8446) con X25519 + ChaCha20-Poly1305.
;
;    tls_connect(edi = socket gia' connesso, rsi = nome del server) -> eax = 0 o codice d'errore (< 0)
;    tls_send(rdi = dati, rsi = lunghezza)                          -> eax = lunghezza o < 0
;    tls_recv(rdi = buffer, rsi = massimo)                          -> eax = byte (> 0), 0 = chiusa, < 0 errore
;
;  Errori: -1 rete, -2 tempo scaduto, -3 protocollo, -4 firma del record errata,
;          -5 allarme del server, -6 "Finished" errato, -7 non supportato,
;          -8 certificato non valido / catena non fidata, -9 nome non corrispondente,
;          -10 CertificateVerify errato, -11 nessuna radice fidata caricata.
;  Il certificato e' verificato (x509.asm) salvo tls_insecure = 1; tls_verified = 1 se lo e' stato.
; =============================================================================
bits 64
default rel
%include "g.inc"

extern sha256, hmac_sha256, sha512, hmac_sha384
extern x25519, x25519_base, aead_seal, aead_open
extern x509_check, x509_cv, gcm_seal, gcm_open, gcm256_seal, gcm256_open

TLS_TIMEOUT equ 10000
HS_MAX      equ 65536
TRMAX       equ 131072
REC_MAX     equ 16384 + 256

section .rodata
l_derived: db "derived", 0
l_chs:     db "c hs traffic", 0
l_shs:     db "s hs traffic", 0
l_cap:     db "c ap traffic", 0
l_sap:     db "s ap traffic", 0
l_fin:     db "finished", 0
l_key:     db "key", 0
l_iv:      db "iv", 0
l_upd:     db "traffic upd", 0
ccs_rec:   db 20, 3, 3, 0, 1, 1
sigalgs:   db 0x04,0x03, 0x05,0x03, 0x08,0x04, 0x08,0x05, 0x08,0x06, 0x04,0x01, 0x05,0x01

section .bss
global tls_verified, tls_insecure, tls_alert
tls_alert:  resd 1              ; descrizione dell'ultimo allarme ricevuto
tls_verified: resd 1
tls_insecure: resd 1
t_cipher:   resd 1             ; 0 = ChaCha20-Poly1305, 1 = AES-128-GCM, 2 = AES-256-GCM
t_klen:     resd 1             ; lunghezza della chiave: 32 o 16
t_hl:       resd 1             ; lunghezza dell'hash: 32 (SHA-256) o 48 (SHA-384)
tr_len:     resd 1
tr_over:    resd 1
cert_ok:    resd 1
cv_ok:      resd 1
srv_name:   resq 1
t_fd:       resd 1
renc:       resd 1
t_open:     resd 1
got_ks:     resd 1
pt_len:     resd 1
rec_len:    resd 1
hs_len:     resd 1
rseq:       resq 1
wseq:       resq 1
rec_ptr:    resq 1
pt_ptr:     resq 1
rnd:        resb 96             ; chiave privata | random | session id
pubkey:     resb 32
srvkey:     resb 32
shared:     resb 32
early:      resb 48
hs_secret:  resb 48
c_hs:       resb 48
s_hs:       resb 48
master:     resb 48
c_ap:       resb 48
s_ap:       resb 48
tmp32:      resb 48
thash:      resb 48
empty_hash: resb 48
zeros:      resb 48
wkey:       resb 32
rkey:       resb 32
wiv:        resb 16
riv:        resb 16
nonce:      resb 16
trbuf:      resb TRMAX
ch_buf:     resb 1024
recbuf:     resb REC_MAX + 16
outbuf:     resb 16400 + 64
hs_buf:     resb HS_MAX

section .text
global tls_connect, tls_send, tls_recv

; --- rete --------------------------------------------------------------------------
read_exact:                     ; rdi = buffer, rsi = byte -> eax = 0 / -1 / -2
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
.l: test r13, r13
    jz .ok
    sub rsp, 16
    mov eax, [t_fd]
    mov [rsp], eax
    mov dword [rsp + 4], 1
    mov rdi, rsp
    mov esi, 1
    mov edx, TLS_TIMEOUT
    SYS 7
    add rsp, 16
    test eax, eax
    jz .to
    js .io
    mov edi, [t_fd]
    mov rsi, r12
    mov rdx, r13
    SYS 0
    test rax, rax
    jle .io
    add r12, rax
    sub r13, rax
    jmp .l
.ok:
    xor eax, eax
    jmp .r
.to:
    mov eax, -2
    jmp .r
.io:
    mov eax, -1
.r: pop r13
    pop r12
    pop rbx
    ret

write_all:                      ; rdi = dati, rsi = lunghezza -> eax = 0 / -1
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
.l: test r13, r13
    jz .ok
    mov edi, [t_fd]
    mov rsi, r12
    mov rdx, r13
    SYS 1
    test rax, rax
    jle .io
    add r12, rax
    sub r13, rax
    jmp .l
.ok:
    xor eax, eax
    jmp .r
.io:
    mov eax, -1
.r: pop r13
    pop r12
    ret

; --- trascrizione e derivazione delle chiavi ------------------------------------------
tr_update:                      ; rdi = dati, rsi = lunghezza: accoda alla trascrizione (grezza)
    mov eax, [tr_len]
    lea rdx, [rax + rsi]
    cmp rdx, TRMAX
    jbe .ok
    mov dword [tr_over], 1
    ret
.ok:
    mov [tr_len], edx
    mov rcx, rsi
    mov rsi, rdi
    lea rdi, [trbuf]
    add rdi, rax
    rep movsb
    ret

hash_h:                         ; rdi = dati, rsi = lunghezza, rdx = uscita (hash scelto dal cifrario)
    cmp dword [t_hl], 48
    je .h384
    jmp sha256
.h384:
    mov ecx, 1
    jmp sha512

tr_hash:                        ; rdi = uscita ([t_hl] byte): hash della trascrizione fin qui
    mov rdx, rdi
    lea rdi, [trbuf]
    mov esi, [tr_len]
    jmp hash_h

hmac_h:                         ; come hmac_sha256, con l'hash scelto
    cmp dword [t_hl], 48
    je hmac_sha384
    jmp hmac_sha256

; HKDF-Expand-Label: rdi = segreto (32), rsi = etichetta, rdx = contesto, rcx = lung. contesto,
;                    r8 = uscita, r9d = lunghezza richiesta (<= 32)
expand_label:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 192
    mov r12, rdi
    mov r13, r8
    mov r14d, r9d
    mov rbx, rdx
    mov r15, rcx
    mov byte [rsp], 0
    mov [rsp + 1], r14b
    xor ecx, ecx
.sl: cmp byte [rsi + rcx], 0
    je .se
    inc ecx
    jmp .sl
.se:
    lea eax, [rcx + 6]
    mov [rsp + 2], al
    mov dword [rsp + 3], 'tls1'
    mov word [rsp + 7], '3 '
    lea rdi, [rsp + 9]
    rep movsb
    mov [rdi], r15b
    inc rdi
    mov rsi, rbx
    mov rcx, r15
    rep movsb
    mov byte [rdi], 1
    inc rdi
    mov rcx, rdi
    sub rcx, rsp
    mov rdx, rsp
    mov rdi, r12
    mov esi, [t_hl]
    lea r8, [rsp + 128]
    call hmac_h
    lea rsi, [rsp + 128]
    mov rdi, r13
    mov ecx, r14d
    rep movsb
    add rsp, 192
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; chiave e iv di un segreto di traffico: rdi = segreto, rsi = chiave (32), rdx = iv (12)
traffic_keys:
    push r12
    push r13
    push r14
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov rdi, r12
    lea rsi, [l_key]
    xor edx, edx
    xor ecx, ecx
    mov r8, r13
    mov r9d, [t_klen]
    call expand_label
    mov rdi, r12
    lea rsi, [l_iv]
    xor edx, edx
    xor ecx, ecx
    mov r8, r14
    mov r9d, 12
    call expand_label
    pop r14
    pop r13
    pop r12
    ret

tls_open:                       ; stessa interfaccia di aead_open
    mov eax, [t_cipher]
    test eax, eax
    jz aead_open
    cmp eax, 1
    je gcm_open
    jmp gcm256_open
tls_seal:
    mov eax, [t_cipher]
    test eax, eax
    jz aead_seal
    cmp eax, 1
    je gcm_seal
    jmp gcm256_seal

make_nonce:                     ; rdi = uscita (12), rsi = iv, rdx = numero di sequenza
    mov rax, [rsi]
    mov [rdi], rax
    mov eax, [rsi + 8]
    mov [rdi + 8], eax
    bswap rdx
    xor [rdi + 4], rdx
    ret

key_schedule_hs:
    lea rdi, [zeros]            ; hash della stringa vuota, con l'hash del cifrario
    xor esi, esi
    lea rdx, [empty_hash]
    call hash_h
    lea rdi, [zeros]
    xor esi, esi
    lea rdx, [zeros]
    mov ecx, [t_hl]
    lea r8, [early]
    call hmac_h
    lea rdi, [early]
    lea rsi, [l_derived]
    lea rdx, [empty_hash]
    mov ecx, [t_hl]
    lea r8, [tmp32]
    mov r9d, [t_hl]
    call expand_label
    lea rdi, [tmp32]
    mov esi, [t_hl]
    lea rdx, [shared]
    mov ecx, 32                 ; il segreto X25519 e' sempre di 32 byte
    lea r8, [hs_secret]
    call hmac_h
    lea rdi, [thash]
    call tr_hash
    lea rdi, [hs_secret]
    lea rsi, [l_chs]
    lea rdx, [thash]
    mov ecx, [t_hl]
    lea r8, [c_hs]
    mov r9d, [t_hl]
    call expand_label
    lea rdi, [hs_secret]
    lea rsi, [l_shs]
    lea rdx, [thash]
    mov ecx, [t_hl]
    lea r8, [s_hs]
    mov r9d, [t_hl]
    call expand_label
    lea rdi, [hs_secret]
    lea rsi, [l_derived]
    lea rdx, [empty_hash]
    mov ecx, [t_hl]
    lea r8, [tmp32]
    mov r9d, [t_hl]
    call expand_label
    lea rdi, [tmp32]
    mov esi, [t_hl]
    lea rdx, [zeros]
    mov ecx, [t_hl]
    lea r8, [master]
    call hmac_h
    lea rdi, [c_hs]
    lea rsi, [wkey]
    lea rdx, [wiv]
    call traffic_keys
    lea rdi, [s_hs]
    lea rsi, [rkey]
    lea rdx, [riv]
    call traffic_keys
    mov qword [wseq], 0
    mov qword [rseq], 0
    mov dword [renc], 1
    ret

; --- record --------------------------------------------------------------------------
; legge un record; eax = tipo del contenuto (22 handshake, 23 dati, 21 allarme) o errore < 0;
; contenuto in [rec_ptr], lunghezza [rec_len]
read_record:
.again:
    lea rdi, [recbuf]
    mov esi, 5
    call read_exact
    test eax, eax
    jnz .ret
    movzx ecx, word [recbuf + 3]
    rol cx, 8
    cmp ecx, REC_MAX
    ja .proto
    mov [rec_len], ecx
    lea rdi, [recbuf + 5]
    mov esi, ecx
    call read_exact
    test eax, eax
    jnz .ret
    movzx eax, byte [recbuf]
    cmp eax, 20                 ; ChangeCipherSpec di compatibilita': si ignora
    je .again
    cmp eax, 23
    je .enc
    cmp eax, 21
    je .alert0
    lea rdx, [recbuf + 5]
    mov [rec_ptr], rdx
    jmp .ret
.alert0:
    cmp dword [renc], 0
    jne .proto
    movzx eax, byte [recbuf + 6]
    mov [tls_alert], eax
    mov eax, -5
    jmp .ret
.enc:
    cmp dword [renc], 0
    je .proto
    mov ecx, [rec_len]
    cmp ecx, 17
    jb .proto
    lea rdi, [nonce]
    lea rsi, [riv]
    mov rdx, [rseq]
    call make_nonce
    lea rdi, [rkey]
    lea rsi, [nonce]
    lea rdx, [recbuf]
    mov ecx, 5
    lea r8, [recbuf + 5]
    mov r9d, [rec_len]
    sub r9d, 16
    call tls_open
    test eax, eax
    jnz .mac
    inc qword [rseq]
    mov ecx, [rec_len]
    sub ecx, 16                 ; lunghezza di contenuto + tipo + riempimento
.z: test ecx, ecx
    jz .proto
    dec ecx
    cmp byte [recbuf + 5 + rcx], 0
    je .z
    movzx eax, byte [recbuf + 5 + rcx]
    mov [rec_len], ecx          ; il contenuto e' lungo ecx
    lea rdx, [recbuf + 5]
    mov [rec_ptr], rdx
    jmp .ret
.mac:
    mov eax, -4
    jmp .ret
.proto:
    mov eax, -3
.ret:
    ret

send_rec:                       ; rdi = dati, rsi = lunghezza, edx = tipo -> eax = 0 / -1
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    lea rdi, [outbuf + 5]
    mov rsi, rbx
    mov rcx, r12
    rep movsb
    mov [rdi], r13b
    mov byte [outbuf], 23
    mov word [outbuf + 1], 0x0303
    lea eax, [r12 + 17]
    rol ax, 8
    mov [outbuf + 3], ax
    lea rdi, [nonce]
    lea rsi, [wiv]
    mov rdx, [wseq]
    call make_nonce
    lea rdi, [wkey]
    lea rsi, [nonce]
    lea rdx, [outbuf]
    mov ecx, 5
    lea r8, [outbuf + 5]
    lea r9, [r12 + 1]
    call tls_seal
    inc qword [wseq]
    lea rdi, [outbuf]
    lea rsi, [r12 + 22]
    call write_all
    pop r13
    pop r12
    pop rbx
    ret

; --- ClientHello ---------------------------------------------------------------------
%macro PUT8 1
    mov byte [rdi], %1
    inc rdi
%endmacro
%macro PUT16 1
    mov word [rdi], ((%1 & 0xff) << 8) | ((%1 >> 8) & 0xff)
    add rdi, 2
%endmacro

; costruisce il record in ch_buf: rsi = nome del server; -> rax = lunghezza totale
build_hello:
    push rbx
    push r12
    mov r12, rsi
    lea rdi, [ch_buf]
    PUT8 22
    PUT16 0x0301
    add rdi, 2                  ; lunghezza del record (dopo)
    PUT8 1
    add rdi, 3                  ; lunghezza del messaggio (dopo)
    PUT16 0x0303
    lea rsi, [rnd + 32]         ; random
    mov ecx, 32
    rep movsb
    PUT8 32                     ; session id (modo di compatibilita')
    lea rsi, [rnd + 64]
    mov ecx, 32
    rep movsb
    PUT16 6                     ; cifrari: ChaCha20-Poly1305, AES-128-GCM (SHA-256), AES-256-GCM (SHA-384)
    PUT16 0x1303
    PUT16 0x1301
    PUT16 0x1302
    PUT8 1                      ; compressione: nessuna
    PUT8 0
    mov rbx, rdi                ; qui va la lunghezza delle estensioni
    add rdi, 2
    ; server_name
    xor ecx, ecx
.hl: cmp byte [r12 + rcx], 0
    je .he
    inc ecx
    jmp .hl
.he:
    PUT16 0
    lea eax, [rcx + 5]
    rol ax, 8
    mov [rdi], ax
    add rdi, 2
    lea eax, [rcx + 3]
    rol ax, 8
    mov [rdi], ax
    add rdi, 2
    PUT8 0
    mov eax, ecx
    rol ax, 8
    mov [rdi], ax
    add rdi, 2
    mov rsi, r12
    rep movsb
    ; supported_groups: x25519
    PUT16 10
    PUT16 4
    PUT16 2
    PUT16 0x001d
    ; signature_algorithms
    PUT16 13
    PUT16 16
    PUT16 14
    lea rsi, [sigalgs]
    mov ecx, 14
    rep movsb
    ; supported_versions: TLS 1.3
    PUT16 43
    PUT16 3
    PUT8 2
    PUT16 0x0304
    ; psk_key_exchange_modes
    PUT16 45
    PUT16 2
    PUT8 1
    PUT8 1
    ; key_share
    PUT16 51
    PUT16 38
    PUT16 36
    PUT16 0x001d
    PUT16 32
    lea rsi, [pubkey]
    mov ecx, 32
    rep movsb
    ; lunghezze
    lea rax, [rbx + 2]
    mov rcx, rdi
    sub rcx, rax
    rol cx, 8
    mov [rbx], cx
    lea rax, [ch_buf + 9]
    mov rcx, rdi
    sub rcx, rax                ; corpo del messaggio
    mov rax, rcx
    shr eax, 16
    mov [ch_buf + 6], al
    mov eax, ecx
    rol ax, 8
    mov [ch_buf + 7], ax
    lea rax, [ch_buf + 5]
    mov rcx, rdi
    sub rcx, rax
    rol cx, 8
    mov [ch_buf + 3], cx
    mov rax, rdi
    lea rcx, [ch_buf]
    sub rax, rcx
    pop r12
    pop rbx
    ret

; ServerHello nel record corrente -> eax = 0 o errore; lascia la chiave del server in srvkey
parse_sh:
    mov rsi, [rec_ptr]
    mov ecx, [rec_len]
    cmp ecx, 4 + 2 + 32 + 1
    jb .bad
    cmp byte [rsi], 2
    jne .bad
    movzx eax, byte [rsi + 1]
    shl eax, 16
    movzx edx, byte [rsi + 2]
    shl edx, 8
    or eax, edx
    movzx edx, byte [rsi + 3]
    or eax, edx
    lea ebx, [rax + 4]
    cmp ebx, ecx
    ja .bad
    push rsi
    mov rdi, rsi
    mov esi, ebx
    call tr_update
    pop rsi
    mov rax, [rsi + 6]
    mov rdx, 0x11619ae574ad21cf ; random speciale di HelloRetryRequest
    cmp rax, rdx
    je .unsup
    movzx eax, byte [rsi + 38]
    lea edx, [rax + 39 + 5]
    cmp edx, ebx
    ja .bad
    lea rdi, [rsi + 39 + rax]
    mov dword [t_cipher], 0
    mov dword [t_klen], 32
    mov dword [t_hl], 32
    cmp word [rdi], 0x0313
    je .cipher_ok
    cmp word [rdi], 0x0113
    je .c128
    cmp word [rdi], 0x0213
    jne .unsup
    mov dword [t_cipher], 2
    mov dword [t_hl], 48
    jmp .cipher_ok
.c128:
    mov dword [t_cipher], 1
    mov dword [t_klen], 16
.cipher_ok:
    movzx ecx, word [rdi + 3]
    rol cx, 8
    add edx, ecx
    cmp edx, ebx
    ja .bad
    add rdi, 5
    mov dword [got_ks], 0
.ext:
    cmp ecx, 4
    jb .end
    movzx eax, word [rdi]
    rol ax, 8
    movzx edx, word [rdi + 2]
    rol dx, 8
    lea r8d, [rdx + 4]
    cmp r8d, ecx
    ja .bad
    cmp ax, 0x33
    jne .nxt
    cmp edx, 36
    jne .bad
    cmp word [rdi + 4], 0x1d00
    jne .unsup
    cmp word [rdi + 6], 0x2000
    jne .bad
    lea rsi, [rdi + 8]
    push rdi
    push rcx
    lea rdi, [srvkey]
    mov ecx, 32
    rep movsb
    pop rcx
    pop rdi
    mov dword [got_ks], 1
.nxt:
    add rdi, r8
    sub ecx, r8d
    jmp .ext
.end:
    cmp dword [got_ks], 1
    jne .bad
    xor eax, eax
    ret
.bad:
    mov eax, -3
    ret
.unsup:
    mov eax, -7
    ret

; accoda il record corrente al buffer dell'handshake e ne elabora i messaggi completi
; -> eax = 0 si continua, 1 finito (Finished del server verificato), < 0 errore
hs_feed:
    push rbx
    push r12
    mov eax, [hs_len]
    add eax, [rec_len]
    cmp eax, HS_MAX
    ja .bad
    lea rdi, [hs_buf]
    mov ecx, [hs_len]
    add rdi, rcx
    mov rsi, [rec_ptr]
    mov ecx, [rec_len]
    rep movsb
    mov [hs_len], eax
    xor r12d, r12d              ; esito
.msg:
    mov eax, [hs_len]
    cmp eax, 4
    jb .out
    movzx ecx, byte [hs_buf + 1]
    shl ecx, 16
    movzx edx, byte [hs_buf + 2]
    shl edx, 8
    or ecx, edx
    movzx edx, byte [hs_buf + 3]
    or ecx, edx
    lea ebx, [rcx + 4]          ; lunghezza totale del messaggio
    cmp ebx, eax
    ja .out
    cmp byte [hs_buf], 20
    je .fin
    cmp byte [hs_buf], 11
    je .cert
    cmp byte [hs_buf], 15
    je .cver
    jmp .add
.cert:                          ; Certificate: catena, radice fidata, nome
    mov esi, ecx
    lea rdi, [hs_buf + 4]
    mov rdx, [srv_name]
    call x509_check
    test eax, eax
    jz .cert_ok
    cmp dword [tls_insecure], 0
    je .ret_eax
    jmp .add
.cert_ok:
    mov dword [cert_ok], 1
    jmp .add
.cver:                          ; CertificateVerify: firma della trascrizione con la chiave della foglia
    cmp ecx, 4
    jb .bad
    movzx eax, byte [hs_buf + 6]
    shl eax, 8
    movzx edx, byte [hs_buf + 7]
    or eax, edx
    add eax, 4
    cmp eax, ecx
    jne .bad
    sub eax, 4
    lea rdi, [thash]
    push rax
    call tr_hash                ; senza questo messaggio
    pop rdx
    cmp dword [cert_ok], 0
    je .cv_fail
    movzx edi, byte [hs_buf + 4]
    shl edi, 8
    movzx eax, byte [hs_buf + 5]
    or edi, eax
    lea rsi, [hs_buf + 8]
    lea rcx, [thash]
    mov r8d, [t_hl]
    call x509_cv
    test eax, eax
    jz .cv_fail
    mov dword [cv_ok], 1
    jmp .add
.cv_fail:
    cmp dword [tls_insecure], 0
    jne .add
    mov eax, -10
    jmp .r
.ret_eax:
    jmp .r
.fin:
    cmp ecx, [t_hl]
    jne .bad
    cmp dword [tls_insecure], 0
    jne .fin_go
    cmp dword [cert_ok], 0
    je .bad8
    cmp dword [cv_ok], 0
    je .bad10
.fin_go:
    lea rdi, [s_hs]
    lea rsi, [l_fin]
    xor edx, edx
    xor ecx, ecx
    lea r8, [tmp32]
    mov r9d, [t_hl]
    call expand_label
    lea rdi, [thash]
    call tr_hash
    lea rdi, [tmp32]
    mov esi, [t_hl]
    lea rdx, [thash]
    mov ecx, [t_hl]
    sub rsp, 48
    mov r8, rsp
    call hmac_h
    xor eax, eax
    xor ecx, ecx
.cmpf:
    movzx edx, byte [rsp + rcx]
    xor dl, [hs_buf + 4 + rcx]
    or al, dl
    inc ecx
    cmp ecx, [t_hl]
    jb .cmpf
    lea rsp, [rsp + 48]
    test al, al
    jnz .badfin
    mov r12d, 1
    mov eax, [cert_ok]
    and eax, [cv_ok]
    mov [tls_verified], eax
.add:
    lea rdi, [hs_buf]
    mov esi, ebx
    call tr_update
    cmp dword [tr_over], 0
    jne .bad
    lea rsi, [hs_buf]
    add rsi, rbx
    lea rdi, [hs_buf]
    mov ecx, [hs_len]
    sub ecx, ebx
    mov [hs_len], ecx
    rep movsb
    test r12d, r12d
    jz .msg
.out:
    mov eax, r12d
    jmp .r
.badfin:
    mov eax, -6
    jmp .r
.bad8:
    mov eax, -8
    jmp .r
.bad10:
    mov eax, -10
    jmp .r
.bad:
    mov eax, -3
.r: pop r12
    pop rbx
    ret

; --- interfaccia -------------------------------------------------------------------------
tls_connect:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov [t_fd], edi
    mov r12, rsi
    mov [srv_name], rsi
    mov dword [cert_ok], 0
    mov dword [cv_ok], 0
    mov dword [renc], 0
    mov dword [t_open], 0
    mov dword [pt_len], 0
    mov dword [hs_len], 0
    mov dword [tls_verified], 0
    mov qword [rseq], 0
    mov qword [wseq], 0
    mov dword [tr_len], 0
    mov dword [tr_over], 0
    mov dword [t_hl], 32
    lea rdi, [rnd]
    mov esi, 96
    xor edx, edx
    SYS 318
    cmp rax, 96
    jne .io
    lea rdi, [pubkey]
    lea rsi, [rnd]
    call x25519_base
    mov rsi, r12
    call build_hello
    mov r13, rax
    lea rdi, [ch_buf + 5]
    lea rsi, [r13 - 5]
    call tr_update
    lea rdi, [ch_buf]
    mov rsi, r13
    call write_all
    test eax, eax
    jnz .ret
    call read_record
    test eax, eax
    js .ret
    cmp eax, 22
    jne .proto
    call parse_sh
    test eax, eax
    jnz .ret
    lea rdi, [shared]
    lea rsi, [rnd]
    lea rdx, [srvkey]
    call x25519
    mov rax, [shared]           ; segreto nullo = punto debole: si rifiuta
    or rax, [shared + 8]
    or rax, [shared + 16]
    or rax, [shared + 24]
    jz .proto
    call key_schedule_hs
.hs:
    call read_record
    test eax, eax
    js .ret
    cmp eax, 21
    je .alert
    cmp eax, 22
    jne .proto
    call hs_feed
    test eax, eax
    js .ret
    jz .hs
    ; Finished del server verificato: tocca a noi
    lea rdi, [thash]
    call tr_hash                ; trascrizione fino al Finished del server
    lea rdi, [c_hs]
    lea rsi, [l_fin]
    xor edx, edx
    xor ecx, ecx
    lea r8, [tmp32]
    mov r9d, [t_hl]
    call expand_label
    sub rsp, 64
    mov eax, [t_hl]
    shl eax, 24
    or eax, 0x14                ; Finished: tipo 20, lunghezza = lunghezza dell'hash
    mov [rsp], eax
    lea rdi, [tmp32]
    mov esi, [t_hl]
    lea rdx, [thash]
    mov ecx, [t_hl]
    lea r8, [rsp + 4]
    call hmac_h
    lea rdi, [ccs_rec]
    mov esi, 6
    call write_all
    test eax, eax
    jnz .finerr
    mov rdi, rsp
    mov esi, [t_hl]
    add esi, 4
    mov edx, 22
    call send_rec
.finerr:
    add rsp, 64
    test eax, eax
    jnz .ret
    lea rdi, [master]
    lea rsi, [l_cap]
    lea rdx, [thash]
    mov ecx, [t_hl]
    lea r8, [c_ap]
    mov r9d, [t_hl]
    call expand_label
    lea rdi, [master]
    lea rsi, [l_sap]
    lea rdx, [thash]
    mov ecx, [t_hl]
    lea r8, [s_ap]
    mov r9d, [t_hl]
    call expand_label
    lea rdi, [c_ap]
    lea rsi, [wkey]
    lea rdx, [wiv]
    call traffic_keys
    lea rdi, [s_ap]
    lea rsi, [rkey]
    lea rdx, [riv]
    call traffic_keys
    mov qword [wseq], 0
    mov qword [rseq], 0
    mov dword [t_open], 1
    xor eax, eax
    jmp .ret
.alert:
    mov rsi, [rec_ptr]
    movzx eax, byte [rsi + 1]
    mov [tls_alert], eax
    mov eax, -5
    jmp .ret
.io:
    mov eax, -1
    jmp .ret
.proto:
    mov eax, -3
.ret:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

tls_send:                       ; rdi = dati, rsi = lunghezza
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rsi
.l: test r12, r12
    jz .ok
    mov rsi, 16000
    cmp rsi, r12
    cmova rsi, r12
    mov rdi, rbx
    mov edx, 23
    push rsi
    call send_rec
    pop rsi
    test eax, eax
    jnz .ret
    add rbx, rsi
    sub r12, rsi
    jmp .l
.ok:
    mov eax, r13d
.ret:
    pop r13
    pop r12
    pop rbx
    ret

tls_recv:                       ; rdi = buffer, rsi = massimo
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
.chk:
    cmp dword [pt_len], 0
    jne .copy
.rd:
    call read_record
    test eax, eax
    js .ret
    cmp eax, 23
    je .app
    cmp eax, 21
    je .alert
    cmp eax, 22
    jne .rd
    mov rsi, [rec_ptr]
    cmp byte [rsi], 24          ; KeyUpdate: nuove chiavi di lettura
    jne .rd
    lea rdi, [s_ap]
    lea rsi, [l_upd]
    xor edx, edx
    xor ecx, ecx
    lea r8, [s_ap]
    mov r9d, [t_hl]
    call expand_label
    lea rdi, [s_ap]
    lea rsi, [rkey]
    lea rdx, [riv]
    call traffic_keys
    mov qword [rseq], 0
    jmp .rd
.app:
    mov rax, [rec_ptr]
    mov [pt_ptr], rax
    mov eax, [rec_len]
    mov [pt_len], eax
    test eax, eax
    jz .rd
.copy:
    mov ecx, [pt_len]
    cmp rcx, r13
    cmova rcx, r13
    mov rsi, [pt_ptr]
    mov rdi, r12
    mov eax, ecx
    add [pt_ptr], rcx
    sub [pt_len], ecx
    rep movsb
    jmp .ret
.alert:
    mov rsi, [rec_ptr]
    xor eax, eax
    cmp byte [rsi + 1], 0       ; close_notify: fine normale
    je .ret
    mov eax, -5
.ret:
    pop r13
    pop r12
    pop rbx
    ret
