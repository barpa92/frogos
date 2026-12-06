; =============================================================================
;  Girino - x509.asm: certificati X.509 (ASN.1 DER), radici fidate (PEM), catena, nome del server,
;  firma di CertificateVerify (TLS 1.3).
;
;    x509_check(rdi = corpo del messaggio Certificate, esi = lunghezza, rdx = nome del server) -> eax:
;        0 ok | -8 catena non valida (firma, date, nessuna radice fidata) | -9 nome non corrispondente | -11 radici mancanti
;    x509_cv(edi = algoritmo di firma TLS, rsi = firma, edx = lunghezza, rcx = hash della trascrizione (32 byte)) -> eax = 1 valida
;    x509_sig(edi = algoritmo di firma TLS, rsi = firma, edx = lunghezza, rcx = messaggio, r8 = sua lunghezza)
;        -> eax = 1 valida (firma della foglia su un messaggio qualunque: ServerKeyExchange del TLS 1.2)
;    x509_set_ca(rdi = percorso del file PEM con le radici)
; =============================================================================
bits 64
default rel

extern pk_verify

; struttura di un certificato analizzato
C_TBS       equ 0               ; (tutti i puntatori sono nel DER originale)
C_TBSLEN    equ 8
C_FMT       equ 16              ; formato della firma (1 PKCS1, 3 ECDSA) o 0
C_HASH      equ 24
C_SIG       equ 32
C_SIGLEN    equ 40
C_ISS       equ 48              ; Name dell'emittente (TLV completo)
C_ISSLEN    equ 56
C_SUB       equ 64
C_SUBLEN    equ 72
C_NB        equ 80              ; validita' (secondi dal 1970)
C_NA        equ 88
C_KT        equ 96              ; 1 RSA, 2 P-256, 3 P-384, 0 altro
C_K1        equ 104
C_K1L       equ 112
C_K2        equ 120
C_K2L       equ 128
C_SAN       equ 136
C_SANLEN    equ 144
C_CA        equ 152             ; 0 non dichiarato, 1 CA, 2 non CA
C_PATH      equ 160             ; pathLenConstraint o -1
C_SIZE      equ 168

MAXCERTS    equ 8
MAXROOTS    equ 400
CLOCK_MIN   equ 1672531200      ; 2023-01-01: un orologio piu' indietro non e' stato impostato

section .rodata
default_ca: db "/etc/ssl/certs/ca-certificates.crt", 0
pem_begin:  db "-----BEGIN CERTIFICATE-----"
pem_end:    db "-----END CERTIFICATE-----"
oid_rsa:    db 0x2a,0x86,0x48,0x86,0xf7,0x0d,0x01,0x01,0x01
oid_ec:     db 0x2a,0x86,0x48,0xce,0x3d,0x02,0x01
oid_p256:   db 0x2a,0x86,0x48,0xce,0x3d,0x03,0x01,0x07
oid_p384:   db 0x2b,0x81,0x04,0x00,0x22
oid_san:    db 0x55,0x1d,0x11
oid_bc:     db 0x55,0x1d,0x13
; algoritmi di firma: OID (lunghezza fissa 9 byte per RSA, 8 per ECDSA)
oid_rsa256: db 0x2a,0x86,0x48,0x86,0xf7,0x0d,0x01,0x01,0x0b
oid_rsa384: db 0x2a,0x86,0x48,0x86,0xf7,0x0d,0x01,0x01,0x0c
oid_rsa512: db 0x2a,0x86,0x48,0x86,0xf7,0x0d,0x01,0x01,0x0d
oid_ec256:  db 0x2a,0x86,0x48,0xce,0x3d,0x04,0x03,0x02
oid_ec384:  db 0x2a,0x86,0x48,0xce,0x3d,0x04,0x03,0x03
oid_ec512:  db 0x2a,0x86,0x48,0xce,0x3d,0x04,0x03,0x04
cv_ctx:     db "TLS 1.3, server CertificateVerify"
cv_ctx_len  equ $ - cv_ctx
b64:        db "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

section .bss
align 16
ca_path:    resq 1
roots_state: resd 1             ; 0 non caricate, 1 caricate, 2 errore
roots_n:    resd 1
roots:      resb C_SIZE * MAXROOTS
certs:      resb C_SIZE * MAXCERTS
ncerts:     resd 1
leaf_kt:    resq 1
leaf_k1:    resb 520
leaf_k1l:   resq 1
leaf_k2:    resb 16
leaf_k2l:   resq 1
req:        resq 12
cvmsg:      resb 160
dnow:       resq 1

section .text
global x509_check, x509_cv, x509_set_ca, x509_sig

x509_set_ca:
    mov [ca_path], rdi
    mov dword [roots_state], 0
    ret

; ============================================================================
;  DER
; ============================================================================
; der_tlv: rsi = posizione, rdx = fine -> eax = tag, rdi = contenuto, rcx = lunghezza, rsi = dopo; CF = errore
der_tlv:
    lea rax, [rsi + 2]
    cmp rax, rdx
    ja .err
    movzx eax, byte [rsi]
    movzx ecx, byte [rsi + 1]
    lea rdi, [rsi + 2]
    cmp ecx, 0x80
    jb .have
    je .err
    cmp ecx, 0x83
    ja .err
    and ecx, 0x7F
    mov r8d, ecx
    lea r9, [rdi + r8]
    cmp r9, rdx
    ja .err
    xor ecx, ecx
.l:
    shl ecx, 8
    movzx r9d, byte [rdi]
    or ecx, r9d
    inc rdi
    dec r8d
    jnz .l
.have:
    lea r8, [rdi + rcx]
    cmp r8, rdx
    ja .err
    mov rsi, r8
    clc
    ret
.err:
    stc
    ret

%macro TLV 1                    ; atteso il tag %1 (altrimenti .bad)
    call der_tlv
    jc .bad
    cmp eax, %1
    jne .bad
%endmacro

; ct_eq: rdi, rsi, rcx byte -> ZF
; (usa repe cmpsb)

; parse_time: eax = tag, rdi = testo, rcx = lunghezza -> rax = secondi dal 1970 (o -1). Tiene rsi, rdx.
parse_time:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push rsi
    push rdx
    cmp eax, 0x17
    je .utc
    cmp eax, 0x18
    jne .bad
    cmp ecx, 15
    jne .bad
    call .d2
    jc .bad
    imul ebx, eax, 100
    call .d2
    jc .bad
    add ebx, eax
    jmp .rest
.utc:
    cmp ecx, 13
    jne .bad
    call .d2
    jc .bad
    mov ebx, eax
    cmp ebx, 50
    jae .19
    add ebx, 2000
    jmp .rest
.19:
    add ebx, 1900
.rest:
    call .d2
    jc .bad
    mov ebp, eax                ; mese
    call .d2
    jc .bad
    mov r12d, eax               ; giorno
    call .d2
    jc .bad
    mov r13d, eax               ; ora
    call .d2
    jc .bad
    mov r14d, eax               ; minuti
    call .d2
    jc .bad
    mov r8d, eax                ; secondi
    cmp byte [rdi], 'Z'
    jne .bad
    lea eax, [rbp - 1]
    cmp eax, 11
    ja .bad
    lea eax, [r12 - 1]
    cmp eax, 30
    ja .bad
    ; giorni dal 1970 (days_from_civil)
    mov eax, ebx
    cmp ebp, 2
    jg .y
    dec eax
.y:
    xor edx, edx
    mov ecx, 400
    div ecx
    mov r9d, eax                ; era
    mov r10d, edx               ; anno nell'era
    lea eax, [rbp - 3]
    cmp ebp, 2
    jg .m
    lea eax, [rbp + 9]
.m:
    imul eax, eax, 153
    add eax, 2
    xor edx, edx
    mov ecx, 5
    div ecx
    lea r11d, [rax + r12 - 1]   ; doy
    imul esi, r10d, 365
    mov eax, r10d
    shr eax, 2
    add esi, eax
    mov eax, r10d
    xor edx, edx
    mov ecx, 100
    div ecx
    sub esi, eax
    add esi, r11d               ; doe
    imul r9d, r9d, 146097
    lea eax, [rsi + r9]
    sub eax, 719468
    imul rax, rax, 86400
    imul r13, r13, 3600
    add rax, r13
    imul r14, r14, 60
    add rax, r14
    add rax, r8
    jmp .out
.bad:
    mov rax, -1
.out:
    pop rdx
    pop rsi
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.d2:
    movzx eax, byte [rdi]
    sub eax, '0'
    cmp eax, 9
    ja .de
    movzx edx, byte [rdi + 1]
    sub edx, '0'
    cmp edx, 9
    ja .de
    imul eax, eax, 10
    add eax, edx
    add rdi, 2
    clc
    ret
.de:
    stc
    ret

; ============================================================================
;  x509_parse: rdi = DER, rsi = lunghezza, rdx = struttura -> eax = 1 / 0
; ============================================================================
x509_parse:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 64
    mov r12, rdx
    mov r13, rdi
    mov r14, rsi
    mov rdi, r12
    xor eax, eax
    mov ecx, C_SIZE / 8
    rep stosq
    mov qword [r12 + C_PATH], -1
    mov rsi, r13
    lea rdx, [r13 + r14]
    TLV 0x30                    ; certificato
    mov rsi, rdi
    lea rdx, [rdi + rcx]
    mov [rsp + 32], rdx         ; fine del certificato
    mov [r12 + C_TBS], rsi
    TLV 0x30                    ; tbsCertificate
    mov rax, rsi
    sub rax, [r12 + C_TBS]
    mov [r12 + C_TBSLEN], rax
    mov [rsp + 8], rsi          ; dopo il tbs
    mov rbx, rdi
    lea rbp, [rdi + rcx]
    cmp byte [rbx], 0xA0        ; versione (opzionale)
    jne .ser
    mov rsi, rbx
    mov rdx, rbp
    TLV 0xA0
    mov rbx, rsi
.ser:
    mov rsi, rbx
    mov rdx, rbp
    TLV 0x02
    mov rbx, rsi
    TLV 0x30                    ; algoritmo interno (si usa quello esterno)
    mov rbx, rsi
    mov [r12 + C_ISS], rbx
    TLV 0x30
    mov rax, rsi
    sub rax, rbx
    mov [r12 + C_ISSLEN], rax
    mov rbx, rsi
    mov rdx, rbp
    TLV 0x30                    ; validita'
    mov rbx, rsi
    mov rsi, rdi
    lea rdx, [rdi + rcx]
    call der_tlv
    jc .bad
    call parse_time
    cmp rax, -1
    je .bad
    mov [r12 + C_NB], rax
    call der_tlv
    jc .bad
    call parse_time
    cmp rax, -1
    je .bad
    mov [r12 + C_NA], rax
    mov rsi, rbx
    mov rdx, rbp
    mov [r12 + C_SUB], rsi
    TLV 0x30                    ; soggetto
    mov rax, rsi
    sub rax, [r12 + C_SUB]
    mov [r12 + C_SUBLEN], rax
    mov rbx, rsi
    TLV 0x30                    ; subjectPublicKeyInfo
    mov rbx, rsi
    mov [rsp + 40], rbx
    ; --- chiave pubblica
    mov rsi, rdi
    lea rdx, [rdi + rcx]
    mov [rsp + 16], rdx         ; fine dello SPKI
    TLV 0x30                    ; AlgorithmIdentifier
    mov [rsp + 24], rsi         ; dopo l'algoritmo
    mov rsi, rdi
    lea rdx, [rdi + rcx]
    TLV 0x06
    mov r15, rsi                ; parametri
    lea r14, [rdx]              ; fine dell'AlgorithmIdentifier
    cmp ecx, 9
    jne .noRSA
    lea rsi, [oid_rsa]
    mov ecx, 9
    repe cmpsb
    jne .kdone
    mov dword [r12 + C_KT], 1
    jmp .kbits
.noRSA:
    cmp ecx, 7
    jne .kdone
    lea rsi, [oid_ec]
    mov ecx, 7
    repe cmpsb
    jne .kdone
    mov rsi, r15
    mov rdx, r14
    TLV 0x06
    cmp ecx, 8
    jne .c384
    lea rsi, [oid_p256]
    mov ecx, 8
    repe cmpsb
    jne .kdone
    mov dword [r12 + C_KT], 2
    jmp .kbits
.c384:
    cmp ecx, 5
    jne .kdone
    lea rsi, [oid_p384]
    mov ecx, 5
    repe cmpsb
    jne .kdone
    mov dword [r12 + C_KT], 3
.kbits:
    mov rsi, [rsp + 24]
    mov rdx, [rsp + 16]
    TLV 0x03
    test rcx, rcx
    jz .bad
    cmp byte [rdi], 0
    jne .bad
    inc rdi
    dec rcx
    cmp dword [r12 + C_KT], 1
    jne .ecpt
    mov rsi, rdi
    lea rdx, [rdi + rcx]
    TLV 0x30
    mov rsi, rdi
    lea rdx, [rdi + rcx]
    TLV 0x02                    ; n
    cmp byte [rdi], 0
    jne .nz
    inc rdi
    dec rcx
.nz:
    mov [r12 + C_K1], rdi
    mov [r12 + C_K1L], rcx
    TLV 0x02                    ; e
    cmp byte [rdi], 0
    jne .ez
    cmp rcx, 1
    je .ez
    inc rdi
    dec rcx
.ez:
    mov [r12 + C_K2], rdi
    mov [r12 + C_K2L], rcx
    jmp .kdone
.ecpt:
    mov eax, 65
    cmp dword [r12 + C_KT], 2
    je .el
    mov eax, 97
.el:
    cmp rcx, rax
    jne .bad
    cmp byte [rdi], 4
    jne .bad
    inc rdi
    mov [r12 + C_K1], rdi
    dec rcx
    mov [r12 + C_K1L], rcx
.kdone:
    ; --- estensioni
    mov rbx, [rsp + 40]
    lea rbp, [rbx]
.skipu:
    cmp rbx, [rsp + 8]
    jae .noext
    cmp byte [rbx], 0xA3
    je .ext
    mov rsi, rbx
    mov rdx, [rsp + 8]
    call der_tlv
    jc .bad
    mov rbx, rsi
    jmp .skipu
.ext:
    mov rsi, rbx
    mov rdx, [rsp + 8]
    TLV 0xA3
    mov rsi, rdi
    lea rdx, [rdi + rcx]
    TLV 0x30
    mov r14, rsi                ; (non serve)
    mov rbx, rdi
    lea rbp, [rdi + rcx]
.e1:
    cmp rbx, rbp
    jae .noext
    mov rsi, rbx
    mov rdx, rbp
    TLV 0x30
    mov rbx, rsi
    mov rsi, rdi
    lea rdx, [rdi + rcx]
    mov r15, rdx                ; fine dell'estensione
    TLV 0x06
    mov r14, rdi                ; OID
    mov r13, rcx                ; lunghezza OID
    mov rdx, r15
    cmp byte [rsi], 1           ; critical (opzionale)
    jne .nocrit
    TLV 0x01
.nocrit:
    TLV 0x04
    cmp r13, 3
    jne .e1
    mov rax, rdi
    mov r8, rcx
    mov rdi, r14
    lea rsi, [oid_san]
    mov ecx, 3
    repe cmpsb
    jne .notsan
    mov [r12 + C_SAN], rax
    mov [r12 + C_SANLEN], r8
    jmp .e1
.notsan:
    mov rdi, r14
    lea rsi, [oid_bc]
    mov ecx, 3
    repe cmpsb
    jne .e1
    ; basicConstraints: SEQ { BOOLEAN cA, INTEGER pathLen }
    mov rsi, rax
    lea rdx, [rax + r8]
    TLV 0x30
    mov dword [r12 + C_CA], 2
    mov rsi, rdi
    lea rdx, [rdi + rcx]
    cmp rsi, rdx
    jae .e1
    cmp byte [rsi], 1
    jne .bcint
    TLV 0x01
    cmp ecx, 1
    jne .bad
    cmp byte [rdi], 0
    je .bcint
    mov dword [r12 + C_CA], 1
.bcint:
    cmp rsi, rdx
    jae .e1
    cmp byte [rsi], 2
    jne .e1
    TLV 0x02
    cmp ecx, 1
    jne .e1
    movzx eax, byte [rdi]
    mov [r12 + C_PATH], rax
    jmp .e1
.noext:
    ; --- algoritmo e valore della firma
    mov rsi, [rsp + 8]
    mov rdx, [rsp + 32]
    TLV 0x30
    mov r14, rsi                ; dopo l'algoritmo
    mov rsi, rdi
    lea rdx, [rdi + rcx]
    TLV 0x06
    cmp ecx, 9
    jne .ecsig
    mov r8, rdi
    lea rsi, [oid_rsa256]
    mov ebx, 0
.rs:
    mov rdi, r8
    mov ecx, 9
    push rsi
    repe cmpsb
    pop rsi
    je .rsf
    add rsi, 9
    inc ebx
    cmp ebx, 3
    jb .rs
    jmp .sigv
.rsf:
    mov qword [r12 + C_FMT], 1
    mov [r12 + C_HASH], rbx
    jmp .sigv
.ecsig:
    cmp ecx, 8
    jne .sigv
    mov r8, rdi
    lea rsi, [oid_ec256]
    xor ebx, ebx
.es:
    mov rdi, r8
    mov ecx, 8
    push rsi
    repe cmpsb
    pop rsi
    je .esf
    add rsi, 8
    inc ebx
    cmp ebx, 3
    jb .es
    jmp .sigv
.esf:
    mov qword [r12 + C_FMT], 3
    mov [r12 + C_HASH], rbx
.sigv:
    mov rsi, r14
    mov rdx, [rsp + 32]
    TLV 0x03
    test rcx, rcx
    jz .bad
    cmp byte [rdi], 0
    jne .bad
    inc rdi
    dec rcx
    mov [r12 + C_SIG], rdi
    mov [r12 + C_SIGLEN], rcx
    mov eax, 1
    jmp .out
.bad:
    xor eax, eax
.out:
    add rsp, 64
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ============================================================================
;  Radici fidate: file PEM
; ============================================================================
; roots_load: -> eax = 1 se ci sono radici
roots_load:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 32
    cmp dword [roots_state], 1
    je .ok
    cmp dword [roots_state], 2
    je .fail
    mov dword [roots_state], 2
    mov dword [roots_n], 0
    mov rdi, [ca_path]
    test rdi, rdi
    jnz .op
    lea rdi, [default_ca]
.op:
    xor esi, esi
    mov eax, 2
    syscall
    test rax, rax
    js .fail
    mov r12d, eax               ; fd
    ; buffer di lettura (2 MiB) e di decodifica (1 MiB)
    xor edi, edi
    mov esi, 3 << 20
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    mov eax, 9
    syscall
    cmp rax, -4096
    jae .fail
    mov r13, rax                ; testo PEM
    lea r14, [rax + (2 << 20)]  ; DER
    xor ebx, ebx                ; byte letti
.rd:
    mov edi, r12d
    lea rsi, [r13 + rbx]
    mov edx, (2 << 20) - 1
    sub rdx, rbx
    jz .rdd
    xor eax, eax
    syscall
    test rax, rax
    jle .rdd
    add rbx, rax
    jmp .rd
.rdd:
    mov edi, r12d
    mov eax, 3
    syscall
    mov byte [r13 + rbx], 0
    lea r15, [r13 + rbx]        ; fine del testo
    mov rbp, r13                ; cursore
    mov [rsp], r14              ; scrittura DER
.cert:
    ; cerca "-----BEGIN CERTIFICATE-----"
    mov rdi, rbp
.find:
    lea rax, [rdi + 27]
    cmp rax, r15
    ja .done
    cmp byte [rdi], '-'
    jne .fn
    push rdi
    lea rsi, [pem_begin]
    mov ecx, 27
    repe cmpsb
    pop rdi
    je .found
.fn:
    inc rdi
    jmp .find
.found:
    lea rbp, [rdi + 27]
    mov r8, [rsp]               ; inizio del DER di questo certificato
    mov rdi, r8
    xor r9d, r9d                ; accumulatore
    xor r10d, r10d              ; bit nell'accumulatore
.b64:
    cmp rbp, r15
    jae .done
    movzx eax, byte [rbp]
    inc rbp
    cmp al, '-'
    je .endpem
    cmp al, '='
    je .b64
    cmp al, 33
    jb .b64
    cmp al, 'A'
    jb .nA
    cmp al, 'Z'
    ja .nA
    sub eax, 'A'
    jmp .got
.nA:
    cmp al, 'a'
    jb .n9
    cmp al, 'z'
    ja .n9
    sub eax, 'a' - 26
    jmp .got
.n9:
    cmp al, '0'
    jb .np
    cmp al, '9'
    ja .np
    sub eax, '0' - 52
    jmp .got
.np:
    cmp al, '+'
    jne .ns
    mov eax, 62
    jmp .got
.ns:
    cmp al, '/'
    jne .b64
    mov eax, 63
.got:
    shl r9d, 6
    or r9d, eax
    add r10d, 6
    cmp r10d, 8
    jb .b64
    sub r10d, 8
    mov ecx, r10d
    mov eax, r9d
    shr eax, cl
    mov [rdi], al
    inc rdi
    jmp .b64
.endpem:
    ; salta "END CERTIFICATE-----"
.skipend:
    cmp rbp, r15
    jae .parse
    cmp byte [rbp], 10
    je .parse
    inc rbp
    jmp .skipend
.parse:
    mov [rsp + 8], rdi          ; fine di questo DER
    mov rsi, rdi
    sub rsi, r8                 ; lunghezza
    mov rdi, r8
    mov eax, [roots_n]
    cmp eax, MAXROOTS
    jae .done
    imul rdx, rax, C_SIZE
    lea rcx, [roots]
    add rdx, rcx
    push r8
    call x509_parse
    pop r8
    test eax, eax
    jz .cert2
    inc dword [roots_n]
    mov rax, [rsp + 8]
    mov [rsp], rax              ; il prossimo DER segue
    jmp .cert
.cert2:
    mov [rsp], r8               ; scarta e riusa lo spazio
    jmp .cert
.done:
    cmp dword [roots_n], 0
    je .fail
    mov dword [roots_state], 1
.ok:
    mov eax, 1
    jmp .out
.fail:
    xor eax, eax
.out:
    add rsp, 32
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ============================================================================
;  Verifica della firma di un certificato con la chiave di un altro
; ============================================================================
; verify_cert: rdi = certificato, rsi = emittente -> eax = 1
verify_cert:
    cmp qword [rdi + C_FMT], 0
    je .no
    mov eax, [rsi + C_KT]
    test eax, eax
    jz .no
    mov rdx, [rdi + C_FMT]
    cmp rdx, 3
    je .ec
    cmp eax, 1                  ; PKCS1: serve una chiave RSA
    jne .no
    jmp .go
.ec:
    cmp eax, 2
    jb .no
.go:
    mov [req + 0], rax
    mov rax, [rsi + C_K1]
    mov [req + 8], rax
    mov rax, [rsi + C_K1L]
    mov [req + 16], rax
    mov rax, [rsi + C_K2]
    mov [req + 24], rax
    mov rax, [rsi + C_K2L]
    mov [req + 32], rax
    mov rax, [rdi + C_FMT]
    mov [req + 40], rax
    mov rax, [rdi + C_HASH]
    mov [req + 48], rax
    mov rax, [rdi + C_SIG]
    mov [req + 56], rax
    mov rax, [rdi + C_SIGLEN]
    mov [req + 64], rax
    mov rax, [rdi + C_TBS]
    mov [req + 72], rax
    mov rax, [rdi + C_TBSLEN]
    mov [req + 80], rax
    lea rdi, [req]
    jmp pk_verify
.no:
    xor eax, eax
    ret

; valid_now: rdi = certificato -> eax = 1 se e' valido adesso (o se l'orologio non e' impostato)
valid_now:
    mov rax, [dnow]
    cmp rax, CLOCK_MIN
    jb .ok
    cmp rax, [rdi + C_NB]
    jl .no
    cmp rax, [rdi + C_NA]
    jg .no
.ok:
    mov eax, 1
    ret
.no:
    xor eax, eax
    ret

; name_eq: rdi = struttura a, rsi = struttura b, a.issuer == b.subject? -> eax: rdx = puntatori
; issuer_is: rdi = certificato (emittente cercato), rsi = candidato (soggetto) -> eax = 1 se uguali
issuer_is:
    mov rcx, [rdi + C_ISSLEN]
    cmp rcx, [rsi + C_SUBLEN]
    jne .no
    mov r8, rsi
    mov rsi, [rdi + C_ISS]
    mov rdi, [r8 + C_SUB]
    repe cmpsb
    jne .no
    mov eax, 1
    ret
.no:
    xor eax, eax
    ret

; ============================================================================
;  Nome del server
; ============================================================================
; host_match: rdi = struttura del certificato, rsi = nome (stringa C) -> eax = 1
host_match:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 16
    mov r12, rdi
    mov r13, rsi
    mov rax, [r12 + C_SAN]
    test rax, rax
    jz .no
    ; lunghezza del nome e controllo "a.b.c.d"
    xor r14d, r14d
.len:
    cmp byte [r13 + r14], 0
    je .lend
    inc r14
    jmp .len
.lend:
    test r14, r14
    jz .no
    ; IPv4?
    xor ebx, ebx                ; quanti numeri
    xor ebp, ebp                ; valore costruito (big endian)
    xor ecx, ecx                ; posizione
    xor r8d, r8d                ; numero corrente
    xor r9d, r9d                ; cifre
.ip:
    cmp rcx, r14
    jae .ipend
    movzx eax, byte [r13 + rcx]
    inc rcx
    cmp al, '.'
    je .dot
    sub eax, '0'
    cmp eax, 9
    ja .dns
    imul r8d, r8d, 10
    add r8d, eax
    inc r9d
    cmp r8d, 255
    ja .dns
    jmp .ip
.dot:
    test r9d, r9d
    jz .dns
    shl ebp, 8
    or ebp, r8d
    xor r8d, r8d
    xor r9d, r9d
    inc ebx
    jmp .ip
.ipend:
    test r9d, r9d
    jz .dns
    shl ebp, 8
    or ebp, r8d
    inc ebx
    cmp ebx, 4
    jne .dns
    bswap ebp                   ; ora i byte sono a.b.c.d in ordine di memoria
    mov [rsp], ebp
    mov r15d, 1                 ; cerca iPAddress
    jmp .san
.dns:
    xor r15d, r15d
.san:
    mov rsi, [r12 + C_SAN]
    mov rdx, rsi
    add rdx, [r12 + C_SANLEN]
    mov rbx, rsi
    mov rsi, rbx
    call der_tlv                ; SEQUENCE GeneralNames
    jc .no
    mov rbx, rdi
    lea rbp, [rdi + rcx]
.e:
    cmp rbx, rbp
    jae .no
    mov rsi, rbx
    mov rdx, rbp
    call der_tlv
    jc .no
    mov rbx, rsi
    test r15d, r15d
    jnz .ipe
    cmp eax, 0x82
    jne .e
    ; dNSName: rdi, rcx
    mov rsi, rdi
    mov r8, rcx
    mov rdi, r13
    mov rdx, r14
    call dns_match
    test eax, eax
    jz .e
    jmp .yes
.ipe:
    cmp eax, 0x87
    jne .e
    cmp ecx, 4
    jne .e
    mov eax, [rdi]
    cmp eax, [rsp]
    jne .e
.yes:
    mov eax, 1
    jmp .out
.no:
    xor eax, eax
.out:
    add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; dns_match: rsi = modello, r8 = lunghezza, rdi = nome, rdx = lunghezza -> eax = 1
dns_match:
    push rbx
    cmp r8, 2
    jb .exact
    cmp byte [rsi], '*'
    jne .exact
    cmp byte [rsi + 1], '.'
    jne .exact
    ; jolly: il nome deve avere un'etichetta non vuota, poi ".resto"
    xor ecx, ecx
.f:
    cmp rcx, rdx
    jae .no
    cmp byte [rdi + rcx], '.'
    je .fd
    inc rcx
    jmp .f
.fd:
    test rcx, rcx
    jz .no
    add rdi, rcx
    sub rdx, rcx
    inc rsi
    dec r8
    ; il resto del modello deve avere almeno un punto oltre a quello iniziale
    xor ebx, ebx
    mov rax, 1
.cd:
    cmp rax, r8
    jae .cdd
    cmp byte [rsi + rax], '.'
    jne .cn
    mov ebx, 1
.cn:
    inc rax
    jmp .cd
.cdd:
    test ebx, ebx
    jz .no
.exact:
    cmp r8, rdx
    jne .no
    xor ecx, ecx
.c:
    cmp rcx, r8
    jae .yes
    movzx eax, byte [rsi + rcx]
    movzx ebx, byte [rdi + rcx]
    cmp al, 'A'
    jb .a
    cmp al, 'Z'
    ja .a
    add al, 32
.a:
    cmp bl, 'A'
    jb .b
    cmp bl, 'Z'
    ja .b
    add bl, 32
.b:
    cmp al, bl
    jne .no
    inc rcx
    jmp .c
.yes:
    mov eax, 1
    pop rbx
    ret
.no:
    xor eax, eax
    pop rbx
    ret

; ============================================================================
;  x509_check
; ============================================================================
x509_check:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 48
    mov [rsp], rdx              ; nome del server
    mov r12, rdi
    mov eax, esi
    lea r13, [rdi + rax]        ; fine
    mov eax, 201                ; time(NULL)
    xor edi, edi
    syscall
    mov [dnow], rax
    cmp r12, r13
    jae .bad
    movzx eax, byte [r12]       ; contesto della richiesta
    lea r12, [r12 + rax + 1]
    lea rax, [r12 + 3]
    cmp rax, r13
    ja .bad
    movzx eax, byte [r12]
    shl eax, 16
    movzx ecx, byte [r12 + 1]
    shl ecx, 8
    or eax, ecx
    movzx ecx, byte [r12 + 2]
    or eax, ecx
    add r12, 3
    lea r14, [r12 + rax]        ; fine dell'elenco
    cmp r14, r13
    ja .bad
    xor ebx, ebx
.ent:
    cmp r12, r14
    jae .got
    lea rax, [r12 + 3]
    cmp rax, r14
    ja .bad
    movzx eax, byte [r12]
    shl eax, 16
    movzx ecx, byte [r12 + 1]
    shl ecx, 8
    or eax, ecx
    movzx ecx, byte [r12 + 2]
    or eax, ecx
    add r12, 3
    lea rcx, [r12 + rax]
    cmp rcx, r14
    ja .bad
    cmp ebx, MAXCERTS
    jae .bad
    mov r15, rcx                ; dopo il certificato
    mov rdi, r12
    mov esi, eax
    imul rdx, rbx, C_SIZE
    lea rcx, [certs]
    add rdx, rcx
    call x509_parse
    test eax, eax
    jz .bad
    inc ebx
    mov r12, r15
    lea rax, [r12 + 2]
    cmp rax, r14
    ja .bad
    movzx eax, byte [r12]
    shl eax, 8
    movzx ecx, byte [r12 + 1]
    or eax, ecx
    lea r12, [r12 + rax + 2]    ; estensioni
    jmp .ent
.got:
    test ebx, ebx
    jz .bad
    mov [ncerts], ebx
    ; chiave della foglia (per CertificateVerify)
    lea r12, [certs]
    mov rax, [r12 + C_KT]
    mov [leaf_kt], rax
    mov rcx, [r12 + C_K1L]
    cmp rcx, 520
    ja .bad
    mov [leaf_k1l], rcx
    mov rsi, [r12 + C_K1]
    lea rdi, [leaf_k1]
    rep movsb
    mov rcx, [r12 + C_K2L]
    cmp rcx, 16
    ja .bad
    mov [leaf_k2l], rcx
    mov rsi, [r12 + C_K2]
    lea rdi, [leaf_k2]
    rep movsb
    call roots_load
    test eax, eax
    jnz .chain0
    mov eax, -11
    jmp .out
.chain0:
    xor ebx, ebx
.chain:
    imul r12, rbx, C_SIZE
    lea rax, [certs]
    add r12, rax
    mov rdi, r12
    call valid_now
    test eax, eax
    jz .bad
    xor r13d, r13d
.rl:
    cmp r13d, [roots_n]
    jae .noroot
    imul r14, r13, C_SIZE
    lea rax, [roots]
    add r14, rax
    inc r13d
    mov rdi, r12
    mov rsi, r14
    call issuer_is
    test eax, eax
    jz .rl
    mov rdi, r14
    call valid_now
    test eax, eax
    jz .rl
    mov rdi, r12
    mov rsi, r14
    call verify_cert
    test eax, eax
    jz .rl
    jmp .trusted
.noroot:
    lea eax, [rbx + 1]
    cmp eax, [ncerts]
    jae .bad
    lea r14, [r12 + C_SIZE]
    mov rdi, r12
    mov rsi, r14
    call issuer_is
    test eax, eax
    jz .bad
    cmp qword [r14 + C_CA], 1
    jne .bad
    mov rax, [r14 + C_PATH]
    cmp rax, -1
    je .nopl
    cmp rax, rbx
    jl .bad
.nopl:
    mov rdi, r12
    mov rsi, r14
    call verify_cert
    test eax, eax
    jz .bad
    inc ebx
    jmp .chain
.trusted:
    lea rdi, [certs]
    mov rsi, [rsp]
    call host_match
    test eax, eax
    jnz .okk
    mov eax, -9
    jmp .out
.okk:
    xor eax, eax
    jmp .out
.bad:
    mov eax, -8
.out:
    add rsp, 48
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; x509_cv: edi = algoritmo di firma TLS, rsi = firma, edx = lunghezza, rcx = hash della trascrizione, r8d = sua lunghezza (32 o 48) -> eax = 1
x509_cv:
    push rbx
    push r12
    push r13
    mov r12d, edi
    mov rbx, rsi
    mov r13d, r8d
    mov r8d, edx
    lea rdi, [cvmsg]
    mov r9, rcx
    mov al, 0x20
    mov ecx, 64
    rep stosb
    lea rsi, [cv_ctx]
    mov ecx, cv_ctx_len
    rep movsb
    mov byte [rdi], 0
    inc rdi
    mov rsi, r9
    mov ecx, r13d
    rep movsb
    mov rax, [leaf_kt]
    xor ecx, ecx                ; hash
    mov edx, 2                  ; formato PSS
    cmp r12d, 0x0804
    je .go
    inc ecx
    cmp r12d, 0x0805
    je .go
    inc ecx
    cmp r12d, 0x0806
    je .go
    mov edx, 3
    xor ecx, ecx
    cmp r12d, 0x0403
    jne .e2
    cmp rax, 2
    je .go
    jmp .no
.e2:
    mov ecx, 1
    cmp r12d, 0x0503
    jne .no
    cmp rax, 3
    jne .no
.go:
    cmp edx, 2
    jne .req
    cmp rax, 1                  ; PSS: chiave RSA
    jne .no
.req:
    mov [req + 0], rax
    lea rax, [leaf_k1]
    mov [req + 8], rax
    mov rax, [leaf_k1l]
    mov [req + 16], rax
    lea rax, [leaf_k2]
    mov [req + 24], rax
    mov rax, [leaf_k2l]
    mov [req + 32], rax
    mov [req + 40], rdx
    mov [req + 48], rcx
    mov [req + 56], rbx
    mov eax, r8d
    mov [req + 64], rax
    lea rax, [cvmsg]
    mov [req + 72], rax
    lea rax, [r13 + 64 + cv_ctx_len + 1]
    mov [req + 80], rax
    lea rdi, [req]
    call pk_verify
    jmp .out
.no:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; x509_sig: edi = algoritmo TLS, rsi = firma, edx = lunghezza, rcx = messaggio, r8 = lunghezza -> eax = 1
; Algoritmi: rsa_pkcs1_sha256/384/512 (0401/0501/0601), ecdsa_sha256/384/512 (0403/0503/0603, curva
; della chiave qualunque, come vuole il TLS 1.2), rsa_pss_rsae_sha256/384/512 (0804/0805/0806).
x509_sig:
    mov rax, [leaf_kt]
    mov r9d, edi
    and r9d, 0xFF               ; firma: 01 PKCS1, 03 ECDSA
    mov r10d, edi
    shr r10d, 8                 ; hash: 4, 5, 6 (o 8 = PSS)
    cmp r10d, 8
    je .pss
    sub r10d, 4
    cmp r10d, 2
    ja .no
    cmp r9d, 1
    je .pkcs1
    cmp r9d, 3
    jne .no
    cmp rax, 2                  ; ECDSA: chiave P-256 o P-384
    jb .no
    cmp rax, 3
    ja .no
    mov r9d, 3
    jmp .req
.pkcs1:
    cmp rax, 1
    jne .no
    mov r9d, 1
    jmp .req
.pss:
    cmp rax, 1
    jne .no
    mov r10d, r9d
    sub r10d, 4
    cmp r10d, 2
    ja .no
    mov r9d, 2
.req:
    mov [req + 0], rax
    lea rax, [leaf_k1]
    mov [req + 8], rax
    mov rax, [leaf_k1l]
    mov [req + 16], rax
    lea rax, [leaf_k2]
    mov [req + 24], rax
    mov rax, [leaf_k2l]
    mov [req + 32], rax
    mov [req + 40], r9
    mov [req + 48], r10
    mov [req + 56], rsi
    mov eax, edx
    mov [req + 64], rax
    mov [req + 72], rcx
    mov [req + 80], r8
    lea rdi, [req]
    jmp pk_verify
.no:
    xor eax, eax
    ret
