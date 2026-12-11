; =============================================================================
;  Girino - tls.asm: client TLS 1.3 (RFC 8446) e TLS 1.2 (RFC 5246, solo ECDHE + AEAD).
;    TLS 1.3: X25519; ChaCha20-Poly1305, AES-128-GCM, AES-256-GCM.
;    TLS 1.2: ECDHE (X25519 o P-256) con firma RSA (PKCS#1 o PSS) o ECDSA; AES-GCM o ChaCha20-Poly1305;
;             extended master secret (RFC 7627), renegotiation_info (RFC 5746, rinegoziazione mai accettata),
;             sentinella anti-declassamento del TLS 1.3 controllata.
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
extern x509_check, x509_cv, x509_sig, gcm_seal, gcm_open, gcm256_seal, gcm256_open, p256_ecdh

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
sigalgs:   db 0x04,0x03, 0x05,0x03, 0x06,0x03, 0x08,0x04, 0x08,0x05, 0x08,0x06, 0x04,0x01, 0x05,0x01, 0x06,0x01
SIGALGS_LEN equ $ - sigalgs
; cifrari offerti: TLS 1.3, poi TLS 1.2 (ECDHE, solo AEAD)
suites:    db 0x13,0x03, 0x13,0x01, 0x13,0x02
           db 0xc0,0x2b, 0xc0,0x2f, 0xcc,0xa9, 0xcc,0xa8, 0xc0,0x2c, 0xc0,0x30
SUITES_LEN equ $ - suites
l_ms:      db "master secret", 0
l_ems:     db "extended master secret", 0
l_kexp:    db "key expansion", 0
l_cfin:    db "client finished", 0
l_sfin:    db "server finished", 0

section .bss
global tls_verified, tls_insecure, tls_alert
tls_alert:  resd 1              ; descrizione dell'ultimo allarme ricevuto
creq:       resd 1              ; il server ha chiesto un certificato (TLS 1.3)
creq_n:     resd 1
creq_ctx:   resb 256
creq_msg:   resb 272
fhash:      resb 48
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
rnd:        resb 128            ; chiave privata X25519 | random | session id | chiave privata P-256
t_v12:      resd 1              ; 1 = si parla TLS 1.2
t_ems:      resd 1              ; 1.2: extended master secret accettato dal server
t_auth:     resd 1              ; 1.2: firma del cifrario (1 RSA, 2 ECDSA)
t_group:    resd 1              ; 1.2: gruppo dello scambio (0x1d X25519, 0x17 P-256)
t_ivl:      resd 1              ; 1.2: lunghezza dell'iv implicito (4 GCM, 12 ChaCha20)
want_cert:  resd 1              ; 1.2: il server chiede un certificato (gli si manda un elenco vuoto)
ske_ok:     resd 1              ; 1.2: firma del ServerKeyExchange verificata
ske_seen:   resd 1
sh_used:    resd 1              ; byte del ServerHello nel primo record
srv_rand:   resb 32
srvpt:      resb 64             ; punto P-256 del server (x || y)
cli_pub:    resb 72             ; chiave pubblica mandata nel ClientKeyExchange (04 || x || y)
kblock:     resb 128
aad12:      resb 16
sigmsg:     resb 256            ; random del client || random del server || parametri ECDH
hs12out:    resb 128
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
cbuf:       resb 2 * HS_MAX     ; Certificate del TLS 1.2 riscritto nella forma del TLS 1.3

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
    cmp eax, 20                 ; ChangeCipherSpec: nel 1.3 di compatibilita', si ignora
    jne .nccs
    cmp dword [t_v12], 0
    je .again
    cmp dword [renc], 0         ; nel 1.2: da qui il server scrive cifrato (una volta sola)
    jne .proto
    cmp dword [rec_len], 1
    jne .proto
    mov dword [renc], 1
    mov qword [rseq], 0
    jmp .again
.nccs:
    cmp dword [t_v12], 0
    jne .v12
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
.v12:                           ; TLS 1.2: il tipo e' nell'intestazione, cifrato dopo il CCS
    cmp dword [renc], 0
    jne .dec12
    cmp eax, 21
    je .alert0
    cmp eax, 22
    jne .proto
    lea rdx, [recbuf + 5]
    mov [rec_ptr], rdx
    jmp .ret
.dec12:
    mov r10d, [rec_len]
    lea rdi, [nonce]
    cmp dword [t_cipher], 0
    je .dchacha
    sub r10d, 24                ; GCM: nonce esplicito (8) | dati | etichetta (16)
    jb .proto
    mov ecx, [riv]
    mov [nonce], ecx
    mov rcx, [recbuf + 5]
    mov [nonce + 4], rcx
    lea r11, [recbuf + 13]
    jmp .dgo
.dchacha:
    sub r10d, 16
    jb .proto
    lea rsi, [riv]
    mov rdx, [rseq]
    call make_nonce
    lea r11, [recbuf + 5]
.dgo:
    mov rax, [rseq]             ; dati aggiuntivi: seq | tipo | versione | lunghezza in chiaro
    bswap rax
    mov [aad12], rax
    mov al, [recbuf]
    mov [aad12 + 8], al
    mov word [aad12 + 9], 0x0303
    mov eax, r10d
    xchg al, ah
    mov [aad12 + 11], ax
    mov [rec_ptr], r11
    mov [rec_len], r10d
    lea rdi, [rkey]
    lea rsi, [nonce]
    lea rdx, [aad12]
    mov ecx, 13
    mov r8, r11
    mov r9d, r10d
    call tls_open
    test eax, eax
    jnz .mac
    inc qword [rseq]
    movzx eax, byte [recbuf]
    cmp eax, 21                 ; allarme cifrato: lo si annota, decide il chiamante
    jne .ret
    cmp dword [rec_len], 2
    jb .proto
    mov rdx, [rec_ptr]
    movzx ecx, byte [rdx + 1]
    mov [tls_alert], ecx
    jmp .ret

send_rec:                       ; rdi = dati, rsi = lunghezza, edx = tipo -> eax = 0 / -1
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    cmp dword [t_v12], 0
    jne .v12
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
.out:
    pop r13
    pop r12
    pop rbx
    ret
.v12:                           ; TLS 1.2: intestazione col tipo vero
    mov [outbuf], r13b
    mov word [outbuf + 1], 0x0303
    mov rax, [wseq]
    bswap rax
    mov [aad12], rax
    mov [aad12 + 8], r13b
    mov word [aad12 + 9], 0x0303
    mov eax, r12d
    xchg al, ah
    mov [aad12 + 11], ax
    lea rdi, [nonce]
    cmp dword [t_cipher], 0
    je .wchacha
    mov rax, [aad12]            ; GCM: nonce esplicito = numero di sequenza
    mov [outbuf + 5], rax
    mov [nonce + 4], rax
    mov eax, [wiv]
    mov [nonce], eax
    lea r8, [outbuf + 13]
    lea eax, [r12 + 24]
    jmp .wgo
.wchacha:
    lea rsi, [wiv]
    mov rdx, [wseq]
    call make_nonce
    lea r8, [outbuf + 5]
    lea eax, [r12 + 16]
.wgo:
    push rax
    rol ax, 8
    mov [outbuf + 3], ax
    mov rdi, r8
    mov rsi, rbx
    mov rcx, r12
    rep movsb
    lea rdi, [wkey]
    lea rsi, [nonce]
    lea rdx, [aad12]
    mov ecx, 13
    mov r9, r12
    call tls_seal
    inc qword [wseq]
    pop rsi
    add rsi, 5
    lea rdi, [outbuf]
    call write_all
    jmp .out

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
    PUT16 SUITES_LEN            ; cifrari (TLS 1.3 e 1.2)
    lea rsi, [suites]
    mov ecx, SUITES_LEN
    rep movsb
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
    ; supported_groups: x25519, secp256r1
    PUT16 10
    PUT16 6
    PUT16 4
    PUT16 0x001d
    PUT16 0x0017
    ; ec_point_formats: solo non compressi (TLS 1.2)
    PUT16 11
    PUT16 2
    PUT8 1
    PUT8 0
    ; signature_algorithms
    PUT16 13
    PUT16 SIGALGS_LEN + 2
    PUT16 SIGALGS_LEN
    lea rsi, [sigalgs]
    mov ecx, SIGALGS_LEN
    rep movsb
    ; supported_versions: TLS 1.3, TLS 1.2
    PUT16 43
    PUT16 5
    PUT8 4
    PUT16 0x0304
    PUT16 0x0303
    ; extended_master_secret (TLS 1.2)
    PUT16 23
    PUT16 0
    ; renegotiation_info vuota: rinegoziazione sicura, mai fatta
    PUT16 0xff01
    PUT16 1
    PUT8 0
    ; psk_key_exchange_modes
    PUT16 45
    PUT16 2
    PUT8 1
    PUT8 1
    ; key_share: X25519 e P-256 (come Firefox: i server senza X25519 non chiedono un HelloRetryRequest)
    PUT16 51
    PUT16 107
    PUT16 105
    PUT16 0x001d
    PUT16 32
    lea rsi, [pubkey]
    mov ecx, 32
    rep movsb
    PUT16 0x0017
    PUT16 65
    lea rsi, [cli_pub]
    mov ecx, 65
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

; ServerHello nel record corrente -> eax = 0 o errore. Decide la versione (t_v12) e il cifrario;
; nel 1.3 lascia la chiave del server in srvkey. [sh_used] = byte del messaggio (nel 1.2 nello stesso
; record possono seguire Certificate, ServerKeyExchange...).
parse_sh:
    push rbx
    push r12
    push r13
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
    mov [sh_used], ebx
    push rsi
    mov rdi, rsi
    mov esi, ebx
    call tr_update
    pop rsi
    mov rax, [rsi + 6]
    mov rdx, 0x11619ae574ad21cf ; random speciale di HelloRetryRequest
    cmp rax, rdx
    je .unsup
    lea rdi, [srv_rand]         ; random del server
    push rsi
    lea rsi, [rsi + 6]
    mov ecx, 32
    rep movsb
    pop rsi
    lea r12, [rsi + rbx]        ; fine del messaggio
    movzx eax, byte [rsi + 38]  ; session id
    cmp eax, 32
    ja .bad
    lea rdi, [rsi + 39 + rax]
    lea rax, [rdi + 3]
    cmp rax, r12
    ja .bad
    movzx r13d, word [rdi]      ; cifrario (big endian)
    rol r13w, 8
    cmp byte [rdi + 2], 0       ; compressione: nessuna
    jne .bad
    add rdi, 3
    mov dword [got_ks], 0
    mov dword [t_ems], 0
    xor r8d, r8d                ; versione da supported_versions
    cmp rdi, r12
    je .noext                   ; il TLS 1.2 puo' non avere estensioni
    lea rax, [rdi + 2]
    cmp rax, r12
    ja .bad
    movzx ecx, word [rdi]
    rol cx, 8
    add rdi, 2
    lea rax, [rdi + rcx]
    cmp rax, r12
    jne .bad
.ext:
    cmp ecx, 4
    jb .extend
    movzx eax, word [rdi]
    rol ax, 8
    movzx edx, word [rdi + 2]
    rol dx, 8
    lea r9d, [rdx + 4]
    cmp r9d, ecx
    ja .bad
    cmp ax, 43                  ; supported_versions
    jne .e1
    cmp edx, 2
    jne .bad
    movzx r8d, word [rdi + 4]
    rol r8w, 8
    jmp .nxt
.e1:
    cmp ax, 23                  ; extended_master_secret
    jne .e2
    test edx, edx
    jnz .bad
    mov dword [t_ems], 1
    jmp .nxt
.e2:
    cmp ax, 0xff01              ; renegotiation_info: vuota alla prima negoziazione
    jne .e3
    cmp edx, 1
    jne .bad
    cmp byte [rdi + 4], 0
    jne .bad
    jmp .nxt
.e3:
    cmp ax, 0x33
    jne .nxt
    cmp word [rdi + 4], 0x1700  ; P-256: 04 || x || y
    jne .ks25519
    cmp edx, 69
    jne .bad
    cmp word [rdi + 6], 0x4100
    jne .bad
    cmp byte [rdi + 8], 4
    jne .bad
    push rdi
    push rcx
    lea rsi, [rdi + 9]
    lea rdi, [srvpt]
    mov ecx, 64
    rep movsb
    pop rcx
    pop rdi
    mov dword [t_group], 0x17
    mov dword [got_ks], 1
    jmp .nxt
.ks25519:
    cmp edx, 36
    jne .bad
    cmp word [rdi + 4], 0x1d00
    jne .unsup
    cmp word [rdi + 6], 0x2000
    jne .bad
    mov dword [t_group], 0x1d
    push rdi
    push rcx
    lea rsi, [rdi + 8]
    lea rdi, [srvkey]
    mov ecx, 32
    rep movsb
    pop rcx
    pop rdi
    mov dword [got_ks], 1
.nxt:
    add rdi, r9
    sub ecx, r9d
    jmp .ext
.extend:
    test ecx, ecx
    jnz .bad
.noext:
    cmp r8d, 0x0304
    je .v13
    test r8d, r8d
    jnz .bad                    ; supported_versions con altro: mai offerto
    mov rsi, [rec_ptr]
    cmp word [rsi + 4], 0x0303  ; TLS 1.2
    jne .unsup
    mov rax, 0x014452474E574F44 ; "DOWNGRD\x01": il server sa il 1.3, qualcuno ha tolto la nostra offerta
    cmp [srv_rand + 24], rax
    je .bad
    mov rax, 0x004452474E574F44
    cmp [srv_rand + 24], rax
    je .bad
    mov dword [t_v12], 1
    mov dword [t_ivl], 4
    mov dword [t_cipher], 1     ; AES-128-GCM
    mov dword [t_klen], 16
    mov dword [t_hl], 32
    mov dword [t_auth], 2
    cmp r13d, 0xc02b
    je .ok
    mov dword [t_auth], 1
    cmp r13d, 0xc02f
    je .ok
    mov dword [t_cipher], 2     ; AES-256-GCM, SHA-384
    mov dword [t_klen], 32
    mov dword [t_hl], 48
    cmp r13d, 0xc030
    je .ok
    mov dword [t_auth], 2
    cmp r13d, 0xc02c
    je .ok
    mov dword [t_cipher], 0     ; ChaCha20-Poly1305, SHA-256
    mov dword [t_hl], 32
    mov dword [t_ivl], 12
    cmp r13d, 0xcca9
    je .ok
    mov dword [t_auth], 1
    cmp r13d, 0xcca8
    je .ok
    jmp .unsup
.v13:
    mov dword [t_cipher], 0
    mov dword [t_klen], 32
    mov dword [t_hl], 32
    cmp r13d, 0x1303
    je .cipher_ok
    cmp r13d, 0x1301
    je .c128
    cmp r13d, 0x1302
    jne .unsup
    mov dword [t_cipher], 2
    mov dword [t_hl], 48
    jmp .cipher_ok
.c128:
    mov dword [t_cipher], 1
    mov dword [t_klen], 16
.cipher_ok:
    cmp dword [got_ks], 1
    jne .bad
.ok:
    xor eax, eax
    jmp .r
.bad:
    mov eax, -3
    jmp .r
.unsup:
    mov eax, -7
.r: pop r13
    pop r12
    pop rbx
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
    cmp byte [hs_buf], 13
    je .creq
    jmp .add
.creq:                          ; CertificateRequest: niente certificato nostro, ma si risponde
    movzx ecx, byte [hs_buf + 4] ; (Certificate vuoto) con lo stesso contesto
    lea rdi, [creq_ctx]
    lea rsi, [hs_buf + 5]
    mov [creq_n], ecx
    rep movsb
    mov dword [creq], 1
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
    mov dword [t_v12], 0
    mov dword [want_cert], 0
    mov dword [ske_ok], 0
    mov dword [ske_seen], 0
    lea rdi, [rnd]
    mov esi, 128
    xor edx, edx
    SYS 318
    cmp rax, 128
    jne .io
    and byte [rnd + 96], 0x7F   ; chiave P-256 < n (n comincia con ff ff ff ff)
    lea rdi, [pubkey]
    lea rsi, [rnd]
    call x25519_base
    mov byte [cli_pub], 4       ; chiave pubblica P-256 (key_share del 1.3, ClientKeyExchange del 1.2)
    lea rdi, [rnd + 96]
    xor esi, esi
    lea rdx, [cli_pub + 1]
    call p256_ecdh
    test eax, eax
    jz .proto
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
    cmp dword [t_v12], 0
    je .v13
    call tls12_hs
    jmp .ret
.v13:
    mov dword [creq], 0
    cmp dword [t_group], 0x17
    jne .x13
    lea rdi, [rnd + 96]         ; P-256: il segreto e' la x del punto comune
    lea rsi, [srvpt]
    lea rdx, [sigmsg]
    call p256_ecdh
    test eax, eax
    jz .proto
    lea rsi, [sigmsg]
    lea rdi, [shared]
    mov ecx, 32
    rep movsb
    jmp .k13
.x13:
    lea rdi, [shared]
    lea rsi, [rnd]
    lea rdx, [srvkey]
    call x25519
.k13:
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
    lea rdi, [fhash]            ; il nostro Finished: dopo il nostro Certificate, se chiesto
    lea rsi, [thash]
    mov ecx, 48
    rep movsb
    cmp dword [creq], 0
    je .nocr
    mov ecx, [creq_n]           ; Certificate: tipo 11, contesto, lista vuota
    lea eax, [rcx + 4]
    mov byte [creq_msg], 11
    mov byte [creq_msg + 1], 0
    mov byte [creq_msg + 2], 0
    mov [creq_msg + 3], al
    mov [creq_msg + 4], cl
    lea rdi, [creq_msg + 5]
    lea rsi, [creq_ctx]
    rep movsb
    mov byte [rdi], 0
    mov byte [rdi + 1], 0
    mov byte [rdi + 2], 0
    lea rdi, [creq_msg]
    mov esi, [creq_n]
    add esi, 8
    call tr_update
    lea rdi, [fhash]
    call tr_hash
.nocr:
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
    lea rdx, [fhash]
    mov ecx, [t_hl]
    lea r8, [rsp + 4]
    call hmac_h
    lea rdi, [ccs_rec]
    mov esi, 6
    call write_all
    test eax, eax
    jnz .finerr
    cmp dword [creq], 0
    je .nocr2
    lea rdi, [creq_msg]
    mov esi, [creq_n]
    add esi, 8
    mov edx, 22
    call send_rec
    test eax, eax
    jnz .finerr
.nocr2:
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
    cmp dword [t_v12], 0        ; 1.2: HelloRequest e simili si ignorano (niente rinegoziazione)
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

; =============================================================================
;  TLS 1.2
; =============================================================================
; prf12: PRF del TLS 1.2 (P_hash con l'HMAC del cifrario)
;   rdi = segreto, esi = sua lunghezza, rdx = etichetta (C), rcx = seme, r8d = sua lunghezza,
;   r9 = uscita, eax = byte richiesti
prf12:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 256
    mov r12, rdi
    mov r13d, esi
    mov r14, r9
    mov r15d, eax
    lea rdi, [rsp + 48]         ; etichetta || seme, subito dopo A
    mov rsi, rdx
.lc:
    lodsb
    test al, al
    jz .le
    stosb
    jmp .lc
.le:
    mov rsi, rcx
    mov ecx, r8d
    rep movsb
    lea rax, [rsp + 48]
    sub rdi, rax
    mov ebp, edi                ; lunghezza di etichetta || seme
    mov eax, 48
    sub eax, [t_hl]
    lea rbx, [rsp + rax]        ; A(i), contiguo a etichetta || seme
    mov rdi, r12                ; A(1) = HMAC(segreto, etichetta || seme)
    mov esi, r13d
    lea rdx, [rsp + 48]
    mov ecx, ebp
    mov r8, rbx
    call hmac_h
.blk:
    mov rdi, r12                ; blocco = HMAC(segreto, A(i) || etichetta || seme)
    mov esi, r13d
    mov rdx, rbx
    mov ecx, ebp
    add ecx, [t_hl]
    lea r8, [rsp + 192]
    call hmac_h
    mov ecx, [t_hl]
    cmp ecx, r15d
    jbe .cp
    mov ecx, r15d
.cp:
    sub r15d, ecx
    lea rsi, [rsp + 192]
    mov rdi, r14
    rep movsb
    mov r14, rdi
    test r15d, r15d
    jz .done
    mov rdi, r12                ; A(i+1) = HMAC(segreto, A(i))
    mov esi, r13d
    mov rdx, rbx
    mov ecx, [t_hl]
    lea r8, [rsp + 192]
    call hmac_h
    lea rsi, [rsp + 192]
    mov rdi, rbx
    mov ecx, [t_hl]
    rep movsb
    jmp .blk
.done:
    add rsp, 256
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; get24: rsi = 3 byte big endian -> eax
%macro GET24 1
    movzx eax, byte [%1]
    shl eax, 16
    movzx edx, byte [%1 + 1]
    shl edx, 8
    or eax, edx
    movzx edx, byte [%1 + 2]
    or eax, edx
%endmacro

; hs_feed12: come hs_feed, per i messaggi in chiaro del server nel TLS 1.2
; (Certificate, CertificateStatus, ServerKeyExchange, CertificateRequest, ServerHelloDone)
; -> eax = 0 si continua, 1 ServerHelloDone arrivato, < 0 errore
hs_feed12:
    push rbx
    push r12
    push r13
    push r14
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
    xor r12d, r12d
.msg:
    test r12d, r12d
    jnz .out
    mov eax, [hs_len]
    cmp eax, 4
    jb .out
    mov r13d, eax
    GET24 hs_buf + 1
    mov ecx, eax                ; lunghezza del corpo
    lea ebx, [rax + 4]
    cmp ebx, r13d
    ja .out
    movzx eax, byte [hs_buf]
    cmp eax, 11
    je .cert
    cmp eax, 12
    je .ske
    cmp eax, 13
    je .creq
    cmp eax, 14
    je .done
    cmp eax, 22                 ; CertificateStatus (OCSP): non chiesto, si ignora
    je .add
    jmp .bad
.done:
    test ecx, ecx
    jnz .bad
    mov r12d, 1
    jmp .add
.creq:
    mov dword [want_cert], 1
    jmp .add
.cert:                          ; elenco di ASN.1Cert -> forma del 1.3 (contesto, estensioni vuote)
    cmp ecx, 3
    jb .bad
    lea rsi, [hs_buf + 7]       ; primo certificato
    lea r8, [hs_buf + 4]
    add r8, rcx                 ; fine
    GET24 hs_buf + 4
    add eax, 3
    cmp eax, ecx
    jne .bad
    lea rdi, [cbuf + 4]         ; contesto (1) | lunghezza dell'elenco (3) | voci
    mov byte [cbuf], 0
.cl:
    cmp rsi, r8
    jae .cend
    lea rax, [rsi + 3]
    cmp rax, r8
    ja .bad
    GET24 rsi
    lea rdx, [rsi + rax + 3]
    cmp rdx, r8
    ja .bad
    lea rcx, [rax + 3]
    rep movsb                   ; lunghezza e certificato
    mov word [rdi], 0           ; estensioni: nessuna
    add rdi, 2
    jmp .cl
.cend:
    lea rax, [cbuf + 4]
    mov rcx, rdi
    sub rcx, rax
    mov [cbuf + 3], cl
    mov [cbuf + 2], ch
    shr ecx, 16
    mov [cbuf + 1], cl
    lea rsi, [cbuf]
    sub rdi, rsi
    mov esi, edi
    lea rdi, [cbuf]
    mov rdx, [srv_name]
    call x509_check
    test eax, eax
    jz .cert_ok
    cmp dword [tls_insecure], 0
    je .r
    jmp .add
.cert_ok:
    mov dword [cert_ok], 1
    jmp .add
.ske:                           ; ServerKeyExchange: curva con nome, punto, firma
    cmp ecx, 4
    jb .bad
    cmp byte [hs_buf + 4], 3    ; named_curve
    jne .unsup
    movzx r14d, byte [hs_buf + 7]   ; lunghezza del punto
    lea eax, [r14 + 4 + 4]
    cmp eax, ecx
    ja .bad
    movzx eax, word [hs_buf + 5]
    rol ax, 8
    mov [t_group], eax
    cmp eax, 0x1d
    je .sx
    cmp eax, 0x17
    jne .unsup
    cmp r14d, 65                ; P-256: 04 || x || y
    jne .bad
    cmp byte [hs_buf + 8], 4
    jne .bad
    lea rsi, [hs_buf + 9]
    lea rdi, [srvpt]
    mov ecx, 64
    rep movsb
    jmp .sig
.sx:
    cmp r14d, 32
    jne .bad
    lea rsi, [hs_buf + 8]
    lea rdi, [srvkey]
    mov ecx, 32
    rep movsb
.sig:
    mov dword [ske_seen], 1
    ; messaggio firmato: random del client || random del server || parametri
    lea rdi, [sigmsg]
    lea rsi, [rnd + 32]
    mov ecx, 32
    rep movsb
    lea rsi, [srv_rand]
    mov ecx, 32
    rep movsb
    lea rsi, [hs_buf + 4]
    lea ecx, [r14 + 4]
    rep movsb
    lea r13d, [r14 + 4 + 64]    ; lunghezza del messaggio firmato
    lea rsi, [hs_buf + 8]
    add rsi, r14                ; algoritmo (2) | lunghezza (2) | firma
    lea eax, [r14 + 4 + 4]
    mov ecx, ebx
    sub ecx, 4                  ; corpo
    sub ecx, eax                ; byte della firma
    movzx edx, word [rsi + 2]
    rol dx, 8
    cmp edx, ecx
    jne .bad
    movzx edi, word [rsi]
    rol di, 8
    mov eax, edi                ; l'algoritmo deve andare col cifrario
    cmp dword [t_auth], 2
    je .aec
    cmp ah, 8
    je .aok
    cmp al, 1
    jne .sbad
    jmp .aok
.aec:
    cmp al, 3
    jne .sbad
.aok:
    cmp dword [cert_ok], 0
    je .sbad
    add rsi, 4
    lea rcx, [sigmsg]
    mov r8d, r13d
    call x509_sig
    test eax, eax
    jz .sbad
    mov dword [ske_ok], 1
    jmp .add
.sbad:
    cmp dword [tls_insecure], 0
    jne .add
    mov eax, -10
    jmp .r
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
    jmp .msg
.out:
    mov eax, r12d
    jmp .r
.unsup:
    mov eax, -7
    jmp .r
.bad:
    mov eax, -3
.r: pop r14
    pop r13
    pop r12
    pop rbx
    ret

; tls12_hs: il resto dell'handshake del TLS 1.2 dopo il ServerHello -> eax = 0 o errore
tls12_hs:
    push rbx
    push r12
    push r13
    mov eax, [sh_used]          ; nel record del ServerHello c'e' altro?
    mov ecx, [rec_len]
    sub ecx, eax
    jz .rd
    add [rec_ptr], rax
    mov [rec_len], ecx
    call hs_feed12
    test eax, eax
    js .ret
    jnz .shd
.rd:
    call read_record
    test eax, eax
    js .ret
    cmp eax, 22
    jne .proto
    call hs_feed12
    test eax, eax
    js .ret
    jz .rd
.shd:                           ; ServerHelloDone: controlli
    cmp dword [hs_len], 0
    jne .proto
    cmp dword [ske_seen], 0
    je .proto
    cmp dword [tls_insecure], 0
    jne .go
    mov eax, -8
    cmp dword [cert_ok], 0
    je .ret
    mov eax, -10
    cmp dword [ske_ok], 0
    je .ret
.go:
    ; segreto condiviso e nostra chiave pubblica
    lea r12, [hs12out]
    cmp dword [want_cert], 0
    je .nocert
    mov dword [r12], 0x0300000b ; Certificate vuoto
    mov word [r12 + 4], 0
    mov byte [r12 + 6], 0
    add r12, 7
.nocert:
    cmp dword [t_group], 0x17
    je .p256
    lea rdi, [shared]
    lea rsi, [rnd]
    lea rdx, [srvkey]
    call x25519
    mov rax, [shared]
    or rax, [shared + 8]
    or rax, [shared + 16]
    or rax, [shared + 24]
    jz .proto
    mov dword [r12], 0x21000010 ; ClientKeyExchange: 33 byte
    mov byte [r12 + 4], 32
    lea rdi, [r12 + 5]
    lea rsi, [pubkey]
    mov ecx, 32
    rep movsb
    jmp .cke
.p256:
    lea rdi, [rnd + 96]
    lea rsi, [srvpt]
    lea rdx, [sigmsg]           ; (x || y del segreto: serve solo x)
    call p256_ecdh
    test eax, eax
    jz .proto
    lea rsi, [sigmsg]
    lea rdi, [shared]
    mov ecx, 32
    rep movsb
    mov dword [r12], 0x42000010 ; ClientKeyExchange: 66 byte
    mov byte [r12 + 4], 65
    mov byte [r12 + 5], 4
    lea rdi, [r12 + 6]
    lea rsi, [cli_pub + 1]
    mov ecx, 64
    rep movsb
.cke:
    mov r13, rdi                ; fine dei messaggi
    lea rdi, [hs12out]
    mov rsi, r13
    sub rsi, rdi
    call tr_update
    ; master secret
    cmp dword [t_ems], 0
    je .noems
    lea rdi, [thash]
    call tr_hash                ; hash della sessione: fino al ClientKeyExchange
    lea rdi, [shared]
    mov esi, 32
    lea rdx, [l_ems]
    lea rcx, [thash]
    mov r8d, [t_hl]
    lea r9, [master]
    mov eax, 48
    call prf12
    jmp .keys
.noems:
    lea rdi, [sigmsg]           ; random del client || del server
    lea rsi, [rnd + 32]
    mov ecx, 32
    rep movsb
    lea rsi, [srv_rand]
    mov ecx, 32
    rep movsb
    lea rdi, [shared]
    mov esi, 32
    lea rdx, [l_ms]
    lea rcx, [sigmsg]
    mov r8d, 64
    lea r9, [master]
    mov eax, 48
    call prf12
.keys:
    lea rdi, [sigmsg]           ; random del server || del client
    lea rsi, [srv_rand]
    mov ecx, 32
    rep movsb
    lea rsi, [rnd + 32]
    mov ecx, 32
    rep movsb
    lea rdi, [master]
    mov esi, 48
    lea rdx, [l_kexp]
    lea rcx, [sigmsg]
    mov r8d, 64
    lea r9, [kblock]
    mov eax, 128
    call prf12
    ; chiave di scrittura | di lettura | iv di scrittura | iv di lettura
    lea rsi, [kblock]
    lea rdi, [wkey]
    mov ecx, [t_klen]
    rep movsb
    lea rdi, [rkey]
    mov ecx, [t_klen]
    rep movsb
    xor eax, eax
    mov [wiv], rax
    mov [wiv + 8], rax
    mov [riv], rax
    mov [riv + 8], rax
    lea rdi, [wiv]
    mov ecx, [t_ivl]
    rep movsb
    lea rdi, [riv]
    mov ecx, [t_ivl]
    rep movsb
    ; Certificate? + ClientKeyExchange in chiaro, ChangeCipherSpec
    lea rdi, [outbuf + 5]
    lea rsi, [hs12out]
    mov rcx, r13
    sub rcx, rsi
    mov rbx, rcx
    rep movsb
    mov dword [outbuf], 0x00030316
    mov eax, ebx
    xchg al, ah
    mov [outbuf + 3], ax
    lea rdi, [outbuf]
    lea rsi, [rbx + 5]
    call write_all
    test eax, eax
    jnz .ret
    lea rdi, [ccs_rec]
    mov esi, 6
    call write_all
    test eax, eax
    jnz .ret
    mov qword [wseq], 0
    ; Finished del client
    lea rdi, [thash]
    call tr_hash
    mov dword [hs12out], 0x0c000014
    lea rdi, [master]
    mov esi, 48
    lea rdx, [l_cfin]
    lea rcx, [thash]
    mov r8d, [t_hl]
    lea r9, [hs12out + 4]
    mov eax, 12
    call prf12
    lea rdi, [hs12out]
    mov esi, 16
    call tr_update
    lea rdi, [hs12out]
    mov esi, 16
    mov edx, 22
    call send_rec
    test eax, eax
    jnz .ret
    ; ChangeCipherSpec e Finished del server
.fin:
    call read_record
    test eax, eax
    js .ret
    cmp eax, 21
    je .alert
    cmp eax, 22
    jne .proto
    cmp dword [renc], 0
    je .proto                   ; prima del CCS il server non deve mandare altro
    mov rsi, [rec_ptr]
    cmp dword [rec_len], 16
    jne .proto
    cmp dword [rsi], 0x0c000014
    jne .proto
    lea rdi, [thash]
    call tr_hash
    lea rdi, [master]
    mov esi, 48
    lea rdx, [l_sfin]
    lea rcx, [thash]
    mov r8d, [t_hl]
    lea r9, [hs12out]
    mov eax, 12
    call prf12
    mov rsi, [rec_ptr]
    mov rax, [hs12out]
    xor rax, [rsi + 4]
    mov ecx, [hs12out + 8]
    xor ecx, [rsi + 12]
    or rax, rcx
    jnz .badfin
    mov eax, [cert_ok]
    and eax, [ske_ok]
    mov [tls_verified], eax
    mov dword [t_open], 1
    mov dword [pt_len], 0
    xor eax, eax
    jmp .ret
.alert:
    mov eax, -5
    jmp .ret
.badfin:
    mov eax, -6
    jmp .ret
.proto:
    mov eax, -3
.ret:
    pop r13
    pop r12
    pop rbx
    ret
