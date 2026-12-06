; =============================================================================
;  Girino - pk.asm: verifica di firme a chiave pubblica (RSA PKCS#1 v1.5 e PSS, ECDSA P-256 / P-384)
;
;    pk_verify(rdi = richiesta) -> eax = 1 se la firma e' valida, 0 altrimenti
;    richiesta (qword):  0 tipo chiave (1 RSA, 2 P-256, 3 P-384)   8 chiave1 (RSA: n | EC: punto x||y senza 0x04)
;      16 lunghezza chiave1   24 chiave2 (RSA: e)   32 lunghezza chiave2
;      40 formato (1 PKCS1 v1.5, 2 PSS con sale = lunghezza dell'hash, 3 ECDSA con firma DER)
;      48 hash (0 SHA-256, 1 SHA-384, 2 SHA-512)   56 firma   64 lunghezza firma   72 messaggio   80 lunghezza messaggio
; =============================================================================
bits 64
default rel
%include "g.inc"

extern sha256, sha512, mc_init, mc_mul, mc_add, mc_sub, mc_exp, mc_tomont, mc_frommont, bn_from_be, bn_to_be, bn_cmp

MC_SIZE     equ 16 + 1024

section .rodata
pk_pre:     db 0x30,0x31,0x30,0x0d,0x06,0x09,0x60,0x86,0x48,0x01,0x65,0x03,0x04,0x02,0x01,0x05,0x00,0x04,0x20
            db 0x30,0x41,0x30,0x0d,0x06,0x09,0x60,0x86,0x48,0x01,0x65,0x03,0x04,0x02,0x02,0x05,0x00,0x04,0x30
            db 0x30,0x51,0x30,0x0d,0x06,0x09,0x60,0x86,0x48,0x01,0x65,0x03,0x04,0x02,0x03,0x05,0x00,0x04,0x40
p256_p: db 0xff,0xff,0xff,0xff,0x00,0x00,0x00,0x01,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff
p256_n: db 0xff,0xff,0xff,0xff,0x00,0x00,0x00,0x00,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xbc,0xe6,0xfa,0xad,0xa7,0x17,0x9e,0x84,0xf3,0xb9,0xca,0xc2,0xfc,0x63,0x25,0x51
p256_b: db 0x5a,0xc6,0x35,0xd8,0xaa,0x3a,0x93,0xe7,0xb3,0xeb,0xbd,0x55,0x76,0x98,0x86,0xbc,0x65,0x1d,0x06,0xb0,0xcc,0x53,0xb0,0xf6,0x3b,0xce,0x3c,0x3e,0x27,0xd2,0x60,0x4b
p256_gx: db 0x6b,0x17,0xd1,0xf2,0xe1,0x2c,0x42,0x47,0xf8,0xbc,0xe6,0xe5,0x63,0xa4,0x40,0xf2,0x77,0x03,0x7d,0x81,0x2d,0xeb,0x33,0xa0,0xf4,0xa1,0x39,0x45,0xd8,0x98,0xc2,0x96
p256_gy: db 0x4f,0xe3,0x42,0xe2,0xfe,0x1a,0x7f,0x9b,0x8e,0xe7,0xeb,0x4a,0x7c,0x0f,0x9e,0x16,0x2b,0xce,0x33,0x57,0x6b,0x31,0x5e,0xce,0xcb,0xb6,0x40,0x68,0x37,0xbf,0x51,0xf5
p384_p: db 0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xfe,0xff,0xff,0xff,0xff,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0xff,0xff,0xff,0xff
p384_n: db 0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xc7,0x63,0x4d,0x81,0xf4,0x37,0x2d,0xdf,0x58,0x1a,0x0d,0xb2,0x48,0xb0,0xa7,0x7a,0xec,0xec,0x19,0x6a,0xcc,0xc5,0x29,0x73
p384_b: db 0xb3,0x31,0x2f,0xa7,0xe2,0x3e,0xe7,0xe4,0x98,0x8e,0x05,0x6b,0xe3,0xf8,0x2d,0x19,0x18,0x1d,0x9c,0x6e,0xfe,0x81,0x41,0x12,0x03,0x14,0x08,0x8f,0x50,0x13,0x87,0x5a,0xc6,0x56,0x39,0x8d,0x8a,0x2e,0xd1,0x9d,0x2a,0x85,0xc8,0xed,0xd3,0xec,0x2a,0xef
p384_gx: db 0xaa,0x87,0xca,0x22,0xbe,0x8b,0x05,0x37,0x8e,0xb1,0xc7,0x1e,0xf3,0x20,0xad,0x74,0x6e,0x1d,0x3b,0x62,0x8b,0xa7,0x9b,0x98,0x59,0xf7,0x41,0xe0,0x82,0x54,0x2a,0x38,0x55,0x02,0xf2,0x5d,0xbf,0x55,0x29,0x6c,0x3a,0x54,0x5e,0x38,0x72,0x76,0x0a,0xb7
p384_gy: db 0x36,0x17,0xde,0x4a,0x96,0x26,0x2c,0x6f,0x5d,0x9e,0x98,0xbf,0x92,0x92,0xdc,0x29,0xf8,0xf4,0x1d,0xbd,0x28,0x9a,0x14,0x7c,0xe9,0xda,0x31,0x13,0xb5,0xf0,0xb8,0xc0,0x0a,0x60,0xb1,0xce,0x1d,0x7e,0x81,0x9d,0x7a,0x43,0x1d,0x7c,0x90,0xea,0x0e,0x5f


section .bss
align 16
rq:         resq 1
dg:         resb 64             ; digest del messaggio
dg_len:     resd 1
em:         resb 520
mcx:        resb MC_SIZE
bnN:        resq 64
bnS:        resq 64
bnE:        resq 64
bnR:        resq 64

; ECC
ec_mcp:     resb MC_SIZE
ec_mcn:     resb MC_SIZE
ec_L:       resq 1              ; byte per coordinata (32 / 48)
ec_nl:      resq 1              ; limbi (4 / 6)
ec_b:       resq 8
ec_mone:    resq 8              ; 1 in forma di Montgomery (mod p)
ec_pm2:     resq 8              ; p - 2
ec_nm2:     resq 8              ; n - 2
ec_nord:    resq 8              ; n (limbi)
ec_gx:      resq 8
ec_gy:      resq 8
ec_qx:      resq 8
ec_qy:      resq 8
ec_e:       resq 8
ec_r:       resq 8
ec_s:       resq 8
ec_w:       resq 8
ec_u1:      resq 8
ec_u2:      resq 8
ec_tmp:     resq 8
pt_a:       resq 24             ; X | Y | Z, 8 limbi ciascuno
pt_b:       resq 24
pt_s:       resq 24
t0:         resq 8
t1:         resq 8
t2:         resq 8
t3:         resq 8
t4:         resq 8
t5:         resq 8
t6:         resq 8
t7:         resq 8
t8:         resq 8
t9:         resq 8

section .text
global pk_verify

; hash_alg: eax = algoritmo, rdi = dati, rsi = lunghezza, rdx = uscita -> eax = lunghezza del digest
hash_alg:
    cmp eax, 1
    je .384
    ja .512
    call sha256
    mov eax, 32
    ret
.384:
    mov ecx, 1
    call sha512
    mov eax, 48
    ret
.512:
    xor ecx, ecx
    call sha512
    mov eax, 64
    ret

; ============================================================================
;  RSA
; ============================================================================
; rsa_pub: calcola em = firma^e mod n (k byte) -> eax = 1 / 0. Usa la richiesta [rq].
rsa_pub:
    push rbx
    push r12
    push r13
    mov r12, [rq]
    mov r13, [r12 + 16]         ; k = lunghezza di n
    cmp r13, 64
    jb .bad
    cmp r13, 512
    ja .bad
    cmp [r12 + 64], r13         ; la firma e' lunga quanto n
    jne .bad
    mov rax, [r12 + 8]
    test byte [rax + r13 - 1], 1
    jz .bad                     ; n pari
    cmp byte [rax], 0
    je .bad                     ; (n senza zeri in testa)
    lea rbx, [r13 + 7]
    shr rbx, 3                  ; limbi
    lea rdi, [bnN]
    mov rsi, [r12 + 8]
    mov rdx, r13
    mov ecx, ebx
    call bn_from_be
    lea rdi, [bnS]
    mov rsi, [r12 + 56]
    mov rdx, r13
    mov ecx, ebx
    call bn_from_be
    lea rdi, [bnS]
    lea rsi, [bnN]
    mov ecx, ebx
    call bn_cmp
    test eax, eax
    jns .bad                    ; firma >= n
    mov rcx, [r12 + 32]         ; e
    test rcx, rcx
    jz .bad
    cmp rcx, 8
    ja .bad
    lea rdi, [bnE]
    mov rsi, [r12 + 24]
    mov rdx, rcx
    mov ecx, 1
    call bn_from_be
    cmp qword [bnE], 3
    jb .bad
    lea rdi, [mcx]
    lea rsi, [bnN]
    mov edx, ebx
    call mc_init
    lea rdi, [mcx]
    lea rsi, [bnR]
    lea rdx, [bnS]
    lea rcx, [bnE]
    mov r8d, 1
    call mc_exp
    lea rdi, [em]
    lea rsi, [bnR]
    mov rdx, r13
    call bn_to_be
    mov eax, 1
    jmp .r
.bad:
    xor eax, eax
.r:
    pop r13
    pop r12
    pop rbx
    ret

; rsa_pkcs1: dopo rsa_pub, controlla 00 01 FF.. 00 prefisso digest
rsa_pkcs1:
    push rbx
    mov rbx, [rq]
    mov rcx, [rbx + 16]         ; k
    mov eax, [dg_len]
    lea rdx, [rax + 19]         ; tlen
    lea r8, [rdx + 11]
    cmp rcx, r8
    jb .bad
    cmp byte [em], 0
    jne .bad
    cmp byte [em + 1], 1
    jne .bad
    mov r8, rcx
    sub r8, rdx
    sub r8, 3                   ; lunghezza del riempimento
    mov r9d, 2
    lea r10, [r8 + 2]
.ff:
    cmp byte [em + r9], 0xFF
    jne .bad
    inc r9d
    cmp r9, r10
    jb .ff
    cmp byte [em + r9], 0
    jne .bad
    inc r9
    mov rax, [rbx + 48]         ; indice del prefisso
    imul rax, 19
    lea rsi, [pk_pre]
    add rsi, rax
    lea rdi, [em + r9]
    mov ecx, 19
    repe cmpsb
    jne .bad
    lea rsi, [dg]
    mov ecx, [dg_len]
    repe cmpsb
    jne .bad
    mov eax, 1
    pop rbx
    ret
.bad:
    xor eax, eax
    pop rbx
    ret

; mgf1: rdi = seme (h), esi = lunghezza del seme (hash), rdx = uscita, rcx = lunghezza maschera; usa [rq] per l'hash
mgf1:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 192
    mov r12, rdi
    mov r13d, esi
    mov r14, rdx
    mov r15, rcx
    xor ebx, ebx                ; contatore
.l:
    test r15, r15
    jz .d
    mov rdi, rsp
    mov rsi, r12
    mov ecx, r13d
    rep movsb
    mov eax, ebx
    bswap eax
    mov [rsp + r13], eax
    mov rax, [rq]
    mov eax, [rax + 48]
    mov rdi, rsp
    lea esi, [r13 + 4]
    lea rdx, [rsp + 100]
    call hash_alg
    mov ecx, eax
    cmp rcx, r15
    jbe .c
    mov rcx, r15
.c:
    lea rsi, [rsp + 100]
    mov rdi, r14
    add r14, rcx
    sub r15, rcx
    rep movsb
    inc ebx
    jmp .l
.d:
    add rsp, 192
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; rsa_pss: dopo rsa_pub. Sale = lunghezza dell'hash.
rsa_pss:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 640
    mov rbx, [rq]
    mov r12, [rbx + 16]         ; k
    lea r13, [r12 * 8]
    mov rax, [rbx + 8]
    movzx edx, byte [rax]
    bsr edx, edx
    neg edx
    add edx, 7                  ; zeri in testa nel primo byte
    sub r13, rdx                ; modBits
    lea r14, [r13 - 1]          ; emBits
    add r14, 7
    shr r14, 3                  ; emLen
    mov r15d, [dg_len]          ; hLen
    lea rax, [r15 * 2 + 2]
    cmp r14, rax
    jb .bad
    ; EM = ultimi emLen byte di em
    mov rsi, r12
    sub rsi, r14
    lea rbp, [em + rsi]         ; rbp = EM
    test rsi, rsi
    jz .emok
    cmp byte [em], 0
    jne .bad
.emok:
    cmp byte [rbp + r14 - 1], 0xBC
    jne .bad
    mov rcx, r14
    sub rcx, r15
    dec rcx                     ; dbLen
    mov [rsp + 600], rcx
    ; mgf1(seme = H, lunghezza seme = hLen, uscita = rsp, lunghezza = dbLen)
    mov rdi, [rsp + 600]
    lea rdi, [rbp + rdi]        ; H
    mov esi, r15d
    mov rdx, rsp
    mov rcx, [rsp + 600]
    call mgf1
    mov rcx, [rsp + 600]
    xor edx, edx
.x:
    mov al, [rsp + rdx]
    xor [rbp + rdx], al
    inc edx
    cmp rdx, rcx
    jb .x
    ; azzera i bit alti: 8*emLen - emBits
    mov rax, r14
    shl rax, 3
    lea rdx, [r13 - 1]
    sub rax, rdx                ; da 0 a 7
    mov ecx, eax
    mov eax, 0xFF
    shr eax, cl
    and [rbp], al
    ; DB = 00.. 01 salt
    mov rcx, [rsp + 600]
    sub rcx, r15                ; posizione del byte 0x01
    dec rcx
    xor edx, edx
.z:
    cmp rdx, rcx
    jae .zd
    cmp byte [rbp + rdx], 0
    jne .bad
    inc edx
    jmp .z
.zd:
    cmp byte [rbp + rcx], 1
    jne .bad
    ; M' = 8 zeri | mHash | sale
    lea rdi, [rsp + 256]
    xor eax, eax
    mov ecx, 8
    rep stosb
    lea rsi, [dg]
    mov ecx, r15d
    rep movsb
    mov rsi, [rsp + 600]
    lea rsi, [rbp + rsi]
    sub rsi, r15                ; sale = ultimi hLen byte di DB
    mov ecx, r15d
    rep movsb
    mov rax, [rq]
    mov eax, [rax + 48]
    lea rdi, [rsp + 256]
    lea esi, [r15 * 2 + 8]
    lea rdx, [rsp + 500]
    call hash_alg
    mov rax, [rsp + 600]
    lea rsi, [rbp + rax]        ; H
    lea rdi, [rsp + 500]
    mov ecx, r15d
    repe cmpsb
    jne .bad
    mov eax, 1
    jmp .r
.bad:
    xor eax, eax
.r:
    add rsp, 640
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ============================================================================
;  ECDSA
; ============================================================================
%macro FM 3                     ; out = a * b
    lea rdi, [%1]
    lea rsi, [%2]
    lea rdx, [%3]
    call fmul
%endmacro
%macro FA 3
    lea rdi, [%1]
    lea rsi, [%2]
    lea rdx, [%3]
    call fadd
%endmacro
%macro FS 3
    lea rdi, [%1]
    lea rsi, [%2]
    lea rdx, [%3]
    call fsub
%endmacro

fmul:
    mov rcx, rdx
    mov rdx, rsi
    mov rsi, rdi
    lea rdi, [ec_mcp]
    jmp mc_mul
fadd:
    mov rcx, rdx
    mov rdx, rsi
    mov rsi, rdi
    lea rdi, [ec_mcp]
    jmp mc_add
fsub:
    mov rcx, rdx
    mov rdx, rsi
    mov rsi, rdi
    lea rdi, [ec_mcp]
    jmp mc_sub

; is_zero: rdi = elemento -> eax = 1 se zero
is_zero:
    mov rcx, [ec_nl]
.l:
    cmp qword [rdi + rcx * 8 - 8], 0
    jne .n
    dec rcx
    jnz .l
    mov eax, 1
    ret
.n:
    xor eax, eax
    ret

; eq_elem: rdi, rsi -> eax = 1 se uguali
eq_elem:
    mov rcx, [ec_nl]
.l:
    mov rax, [rdi + rcx * 8 - 8]
    cmp rax, [rsi + rcx * 8 - 8]
    jne .n
    dec rcx
    jnz .l
    mov eax, 1
    ret
.n:
    xor eax, eax
    ret

; copia di n limbi: rdi = destinazione, rsi = sorgente
cp_elem:
    mov rcx, [ec_nl]
    rep movsq
    ret

; copia di un punto (3 elementi da 8 limbi): rdi, rsi
cp_pt:
    mov ecx, 24
    rep movsq
    ret

; ec_dbl: pt_a = 2 * pt_a
ec_dbl:
    push rbx
    lea rdi, [pt_a + 128]
    call is_zero
    test eax, eax
    jnz .out
    FM t0, pt_a + 128, pt_a + 128           ; delta = Z^2
    FM t1, pt_a + 64, pt_a + 64             ; gamma = Y^2
    FM t2, pt_a, t1                         ; beta = X * gamma
    FS t3, pt_a, t0
    FA t4, pt_a, t0
    FM t3, t3, t4
    FA t4, t3, t3
    FA t3, t4, t3                           ; alpha = 3 (X - delta)(X + delta)
    FM t4, t3, t3
    FA t5, t2, t2
    FA t5, t5, t5                           ; 4 beta
    FA t6, t5, t5                           ; 8 beta
    FS t4, t4, t6                           ; X3
    FA t6, pt_a + 64, pt_a + 128
    FM t6, t6, t6
    FS t6, t6, t1
    FS t6, t6, t0                           ; Z3
    FS t5, t5, t4
    FM t5, t3, t5
    FM t7, t1, t1
    FA t7, t7, t7
    FA t7, t7, t7
    FA t7, t7, t7                           ; 8 gamma^2
    FS t5, t5, t7                           ; Y3
    lea rdi, [pt_a]
    lea rsi, [t4]
    call cp_elem
    lea rdi, [pt_a + 64]
    lea rsi, [t5]
    call cp_elem
    lea rdi, [pt_a + 128]
    lea rsi, [t6]
    call cp_elem
.out:
    pop rbx
    ret

; ec_add: pt_a = pt_a + pt_b
ec_add:
    push rbx
    lea rdi, [pt_a + 128]
    call is_zero
    test eax, eax
    jz .a1
    lea rdi, [pt_a]
    lea rsi, [pt_b]
    call cp_pt
    jmp .out
.a1:
    lea rdi, [pt_b + 128]
    call is_zero
    test eax, eax
    jnz .out
    FM t0, pt_a + 128, pt_a + 128           ; Z1^2
    FM t1, pt_b + 128, pt_b + 128           ; Z2^2
    FM t2, pt_a, t1                         ; U1
    FM t3, pt_b, t0                         ; U2
    FM t4, pt_a + 64, pt_b + 128
    FM t4, t4, t1                           ; S1
    FM t5, pt_b + 64, pt_a + 128
    FM t5, t5, t0                           ; S2
    FS t3, t3, t2                           ; H
    FS t5, t5, t4                           ; S2 - S1
    lea rdi, [t3]
    call is_zero
    test eax, eax
    jz .gen
    lea rdi, [t5]
    call is_zero
    test eax, eax
    jz .inf
    call ec_dbl
    jmp .out
.inf:
    lea rdi, [pt_a + 128]
    xor eax, eax
    mov ecx, 8
    rep stosq
    jmp .out
.gen:
    FA t5, t5, t5                           ; r
    FA t6, t3, t3
    FM t6, t6, t6                           ; I
    FM t7, t3, t6                           ; J
    FM t6, t2, t6                           ; V
    FM t8, t5, t5
    FS t8, t8, t7
    FS t8, t8, t6
    FS t8, t8, t6                           ; X3
    FS t6, t6, t8
    FM t6, t5, t6
    FM t4, t4, t7
    FA t4, t4, t4
    FS t6, t6, t4                           ; Y3
    FA t9, pt_a + 128, pt_b + 128
    FM t9, t9, t9
    FS t9, t9, t0
    FS t9, t9, t1
    FM t9, t9, t3                           ; Z3
    lea rdi, [pt_a]
    lea rsi, [t8]
    call cp_elem
    lea rdi, [pt_a + 64]
    lea rsi, [t6]
    call cp_elem
    lea rdi, [pt_a + 128]
    lea rsi, [t9]
    call cp_elem
.out:
    pop rbx
    ret

; ec_mul: pt_a = k * pt_b; rsi = scalare (limbi)
ec_mul:
    push rbx
    push r12
    mov r12, rsi
    lea rdi, [pt_a]
    xor eax, eax
    mov ecx, 24
    rep stosq
    mov rbx, [ec_nl]
    shl rbx, 6
.l:
    test rbx, rbx
    jz .d
    dec rbx
    call ec_dbl
    mov rax, rbx
    shr rax, 6
    mov rcx, rbx
    and ecx, 63
    mov rax, [r12 + rax * 8]
    shr rax, cl
    test al, 1
    jz .l
    call ec_add
    jmp .l
.d:
    pop r12
    pop rbx
    ret

; ecdsa: richiesta in [rq] -> eax
ecdsa:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 256
    mov r12, [rq]
    mov rax, [r12]
    cmp rax, 2
    jne .p384
    mov qword [ec_L], 32
    mov qword [ec_nl], 4
    lea r13, [p256_p]
    jmp .cv
.p384:
    mov qword [ec_L], 48
    mov qword [ec_nl], 6
    lea r13, [p384_p]
.cv:
    ; r13 -> p | n | b | gx | gy (ognuno L byte)
    mov r14, [ec_L]
    mov rax, [r12 + 16]
    lea rdx, [r14 * 2]
    cmp rax, rdx
    jne .bad
    ; DER: SEQ { INT r, INT s } -> r, s in limbi
    mov rsi, [r12 + 56]
    mov rcx, [r12 + 64]
    cmp rcx, 8
    jb .bad
    cmp byte [rsi], 0x30
    jne .bad
    movzx eax, byte [rsi + 1]
    mov edx, 2
    test al, 0x80
    jz .sl
    cmp al, 0x81
    jne .bad
    movzx eax, byte [rsi + 2]
    mov edx, 3
.sl:
    lea r8, [rax + rdx]
    cmp r8, rcx
    jne .bad
    lea r9, [rsi + rdx]         ; r9 = posizione corrente
    lea r10, [rsi + rcx]        ; fine
    xor ebx, ebx
.int:
    lea rax, [r9 + 2]
    cmp rax, r10
    ja .bad
    cmp byte [r9], 2
    jne .bad
    movzx eax, byte [r9 + 1]
    cmp eax, 0x80
    jae .bad
    lea r11, [r9 + 2]
    lea rdx, [r11 + rax]
    cmp rdx, r10
    ja .bad
    test eax, eax
    jz .bad
    test byte [r11], 0x80
    jnz .bad                    ; negativo
    cmp byte [r11], 0
    jne .nz
    cmp eax, 1
    je .nz
    inc r11
    dec eax
.nz:
    cmp rax, r14
    ja .bad
    mov [rsp + 248], rdx        ; prossimo
    lea rdi, [ec_r]
    test ebx, ebx
    jz .ld
    lea rdi, [ec_s]
.ld:
    mov rsi, r11
    mov rdx, rax
    mov rcx, [ec_nl]
    push r9
    push r10
    push rbx
    call bn_from_be
    pop rbx
    pop r10
    pop r9
    mov r9, [rsp + 248]
    inc ebx
    cmp ebx, 2
    jb .int
    cmp r9, r10
    jne .bad
    ; costanti
    lea rdi, [ec_nord]
    lea rsi, [r13 + r14]
    mov rdx, r14
    mov rcx, [ec_nl]
    call bn_from_be
    lea rdi, [t0]
    mov rsi, r13
    mov rdx, r14
    mov rcx, [ec_nl]
    call bn_from_be             ; p
    lea rdi, [ec_mcp]
    lea rsi, [t0]
    mov rdx, [ec_nl]
    call mc_init
    lea rdi, [ec_mcn]
    lea rsi, [ec_nord]
    mov rdx, [ec_nl]
    call mc_init
    ; p - 2 e n - 2
    lea rdi, [ec_pm2]
    lea rsi, [t0]
    call cp_elem
    sub qword [ec_pm2], 2
    lea rdi, [ec_nm2]
    lea rsi, [ec_nord]
    call cp_elem
    sub qword [ec_nm2], 2
    ; 1 in forma di Montgomery
    lea rdi, [t1]
    xor eax, eax
    mov ecx, 8
    rep stosq
    mov qword [t1], 1
    lea rdi, [ec_mcp]
    lea rsi, [ec_mone]
    lea rdx, [t1]
    call mc_tomont
    ; b, G in forma di Montgomery
    lea rdi, [t1]
    lea rsi, [r13 + r14 * 2]
    mov rdx, r14
    mov rcx, [ec_nl]
    call bn_from_be
    lea rdi, [ec_mcp]
    lea rsi, [ec_b]
    lea rdx, [t1]
    call mc_tomont
    lea rdi, [t1]
    lea rsi, [r14 * 2 + r14]
    add rsi, r13
    mov rdx, r14
    mov rcx, [ec_nl]
    call bn_from_be
    lea rdi, [ec_mcp]
    lea rsi, [ec_gx]
    lea rdx, [t1]
    call mc_tomont
    lea rdi, [t1]
    lea rsi, [r13 + r14 * 4]
    mov rdx, r14
    mov rcx, [ec_nl]
    call bn_from_be
    lea rdi, [ec_mcp]
    lea rsi, [ec_gy]
    lea rdx, [t1]
    call mc_tomont
    ; chiave pubblica Q (x, y < p) in Montgomery
    mov rsi, [r12 + 8]
    lea rdi, [t1]
    mov rdx, r14
    mov rcx, [ec_nl]
    call bn_from_be
    lea rdi, [t1]
    lea rsi, [t0]
    mov ecx, [ec_nl]
    call bn_cmp
    test eax, eax
    jns .bad
    lea rdi, [ec_mcp]
    lea rsi, [ec_qx]
    lea rdx, [t1]
    call mc_tomont
    mov rsi, [r12 + 8]
    add rsi, r14
    lea rdi, [t1]
    mov rdx, r14
    mov rcx, [ec_nl]
    call bn_from_be
    lea rdi, [t1]
    lea rsi, [t0]
    mov ecx, [ec_nl]
    call bn_cmp
    test eax, eax
    jns .bad
    lea rdi, [ec_mcp]
    lea rsi, [ec_qy]
    lea rdx, [t1]
    call mc_tomont
    ; il punto e' sulla curva?  y^2 = x^3 - 3x + b
    FM t2, ec_qy, ec_qy
    FM t3, ec_qx, ec_qx
    FM t3, t3, ec_qx
    FS t3, t3, ec_qx
    FS t3, t3, ec_qx
    FS t3, t3, ec_qx
    FA t3, t3, ec_b
    lea rdi, [t2]
    lea rsi, [t3]
    call eq_elem
    test eax, eax
    jz .bad
    ; 0 < r, s < n
    lea rdi, [ec_r]
    call is_zero
    test eax, eax
    jnz .bad
    lea rdi, [ec_s]
    call is_zero
    test eax, eax
    jnz .bad
    lea rdi, [ec_r]
    lea rsi, [ec_nord]
    mov ecx, [ec_nl]
    call bn_cmp
    test eax, eax
    jns .bad
    lea rdi, [ec_s]
    lea rsi, [ec_nord]
    mov ecx, [ec_nl]
    call bn_cmp
    test eax, eax
    jns .bad
    ; e = i primi L byte del digest (con zeri a sinistra se e' piu' corto), ridotto modulo n
    lea rdi, [rsp]
    xor eax, eax
    mov ecx, 12
    rep stosq
    mov ecx, [dg_len]
    cmp rcx, r14
    jbe .sh
    mov rcx, r14
.sh:
    lea rdi, [rsp + 96]
    sub rdi, rcx
    lea rdi, [rsp]
    mov rax, r14
    sub rax, rcx
    add rdi, rax
    lea rsi, [dg]
    rep movsb
    lea rdi, [ec_e]
    lea rsi, [rsp]
    mov rdx, r14
    mov rcx, [ec_nl]
    call bn_from_be
    lea rdi, [ec_e]
    lea rsi, [ec_nord]
    mov ecx, [ec_nl]
    call bn_cmp
    test eax, eax
    js .red
    lea rdi, [ec_e]
    lea rsi, [ec_nord]
    mov rcx, [ec_nl]
    call sub_n
.red:
    ; w = s^(n-2); u1 = e*w; u2 = r*w (mod n)
    lea rdi, [ec_mcn]
    lea rsi, [ec_w]
    lea rdx, [ec_s]
    lea rcx, [ec_nm2]
    mov r8, [ec_nl]
    call mc_exp
    lea rdi, [ec_mcn]
    lea rsi, [ec_tmp]
    lea rdx, [ec_e]
    lea rcx, [ec_mcn + 16 + 512]
    call mc_mul
    lea rdi, [ec_mcn]
    lea rsi, [ec_u1]
    lea rdx, [ec_tmp]
    lea rcx, [ec_w]
    call mc_mul
    lea rdi, [ec_mcn]
    lea rsi, [ec_tmp]
    lea rdx, [ec_r]
    lea rcx, [ec_mcn + 16 + 512]
    call mc_mul
    lea rdi, [ec_mcn]
    lea rsi, [ec_u2]
    lea rdx, [ec_tmp]
    lea rcx, [ec_w]
    call mc_mul
    ; P = u1*G + u2*Q
    lea rdi, [pt_b]
    xor eax, eax
    mov ecx, 24
    rep stosq
    lea rdi, [pt_b]
    lea rsi, [ec_gx]
    call cp_elem
    lea rdi, [pt_b + 64]
    lea rsi, [ec_gy]
    call cp_elem
    lea rdi, [pt_b + 128]
    lea rsi, [ec_mone]
    call cp_elem
    lea rsi, [ec_u1]
    call ec_mul
    lea rdi, [pt_s]
    lea rsi, [pt_a]
    call cp_pt
    lea rdi, [pt_b]
    xor eax, eax
    mov ecx, 24
    rep stosq
    lea rdi, [pt_b]
    lea rsi, [ec_qx]
    call cp_elem
    lea rdi, [pt_b + 64]
    lea rsi, [ec_qy]
    call cp_elem
    lea rdi, [pt_b + 128]
    lea rsi, [ec_mone]
    call cp_elem
    lea rsi, [ec_u2]
    call ec_mul
    lea rdi, [pt_b]
    lea rsi, [pt_s]
    call cp_pt
    call ec_add
    lea rdi, [pt_a + 128]
    call is_zero
    test eax, eax
    jnz .bad
    ; x = X / Z^2
    lea rdi, [ec_mcp]
    lea rsi, [t0]
    lea rdx, [pt_a + 128]
    call mc_frommont            ; Z normale
    lea rdi, [ec_mcp]
    lea rsi, [t1]
    lea rdx, [t0]
    lea rcx, [ec_pm2]
    mov r8, [ec_nl]
    call mc_exp                 ; 1/Z
    lea rdi, [ec_mcp]
    lea rsi, [t0]
    lea rdx, [t1]
    call mc_tomont
    FM t1, t0, t0
    FM t2, pt_a, t1
    lea rdi, [ec_mcp]
    lea rsi, [t3]
    lea rdx, [t2]
    call mc_frommont
    jmp .cmpn
.bad:
    xor eax, eax
    jmp .r
.cmpn:
    lea rdi, [t3]
    lea rsi, [ec_nord]
    mov ecx, [ec_nl]
    call bn_cmp
    test eax, eax
    js .cmp
    lea rdi, [t3]
    lea rsi, [ec_nord]
    mov rcx, [ec_nl]
    call sub_n
.cmp:
    lea rdi, [t3]
    lea rsi, [ec_r]
    call eq_elem
.r:
    add rsp, 256
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; sub_n: rdi -= rsi su rcx limbi
sub_n:
    xor edx, edx
    xor eax, eax
.l:
    mov rax, [rdi + rdx * 8]
    sbb rax, [rsi + rdx * 8]
    mov [rdi + rdx * 8], rax
    lea rdx, [rdx + 1]
    dec rcx
    jnz .l
    ret

; ============================================================================
pk_verify:
    push rbx
    push r12
    mov [rq], rdi
    mov r12, rdi
    mov eax, [r12 + 48]
    cmp eax, 2
    ja .bad
    mov rdi, [r12 + 72]
    mov rsi, [r12 + 80]
    lea rdx, [dg]
    call hash_alg
    mov [dg_len], eax
    mov rax, [r12 + 40]
    cmp rax, 3
    je .ec
    call rsa_pub
    test eax, eax
    jz .r
    mov rax, [r12 + 40]
    cmp rax, 1
    je .p1
    cmp rax, 2
    jne .bad
    call rsa_pss
    jmp .r
.p1:
    call rsa_pkcs1
    jmp .r
.ec:
    mov rax, [r12]
    sub rax, 2
    cmp rax, 1
    ja .bad
    call ecdsa
    jmp .r
.bad:
    xor eax, eax
.r:
    pop r12
    pop rbx
    ret

; ============================================================================
;  ECDH su P-256 (scambio di chiavi effimero del TLS)
;    p256_ecdh(rdi = scalare (32 byte big endian, 0 < k < n), rsi = punto x||y (64 byte) o 0 = G,
;              rdx = uscita x||y (64 byte)) -> eax = 1 / 0 (punto non valido, risultato all'infinito)
;  Il punto del server si controlla (sulla curva, coordinate < p). Non a tempo costante: la chiave
;  e' effimera, usata una volta sola.
; ============================================================================
global p256_ecdh
p256_ecdh:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 64
    mov r12, rdi
    mov r13, rsi
    mov r15, rdx
    mov qword [ec_L], 32
    mov qword [ec_nl], 4
    lea rdi, [t0]
    xor eax, eax
    mov ecx, 8
    rep stosq
    lea rdi, [t0]
    lea rsi, [p256_p]
    mov edx, 32
    mov ecx, 4
    call bn_from_be
    lea rdi, [ec_mcp]
    lea rsi, [t0]
    mov edx, 4
    call mc_init
    lea rdi, [ec_pm2]
    lea rsi, [t0]
    call cp_elem
    sub qword [ec_pm2], 2
    lea rdi, [t1]
    xor eax, eax
    mov ecx, 8
    rep stosq
    mov qword [t1], 1
    lea rdi, [ec_mcp]
    lea rsi, [ec_mone]
    lea rdx, [t1]
    call mc_tomont
    lea rdi, [t1]
    lea rsi, [p256_b]
    mov edx, 32
    mov ecx, 4
    call bn_from_be
    lea rdi, [ec_mcp]
    lea rsi, [ec_b]
    lea rdx, [t1]
    call mc_tomont
    ; punto di partenza: G o quello del server
    test r13, r13
    jnz .peer
    lea r13, [p256_gx]          ; gx e gy sono contigui
.peer:
    lea rdi, [pt_b]
    xor eax, eax
    mov ecx, 24
    rep stosq
    xor ebx, ebx                ; coordinata 0 = x, 1 = y
.co:
    lea rdi, [t1]
    mov rsi, rbx
    shl rsi, 5
    add rsi, r13
    mov edx, 32
    mov ecx, 4
    call bn_from_be
    lea rdi, [t1]
    lea rsi, [t0]
    mov ecx, 4
    call bn_cmp
    test eax, eax
    jns .bad                    ; >= p
    lea rdi, [ec_mcp]
    mov rsi, rbx
    shl rsi, 6
    lea rax, [pt_b]
    add rsi, rax
    lea rdx, [t1]
    call mc_tomont
    inc ebx
    cmp ebx, 2
    jb .co
    lea rdi, [pt_b + 128]
    lea rsi, [ec_mone]
    call cp_elem
    ; sulla curva?  y^2 = x^3 - 3x + b
    FM t2, pt_b + 64, pt_b + 64
    FM t3, pt_b, pt_b
    FM t3, t3, pt_b
    FS t3, t3, pt_b
    FS t3, t3, pt_b
    FS t3, t3, pt_b
    FA t3, t3, ec_b
    lea rdi, [t2]
    lea rsi, [t3]
    call eq_elem
    test eax, eax
    jz .bad
    ; scalare in limbi
    lea rdi, [ec_u1]
    xor eax, eax
    mov ecx, 8
    rep stosq
    lea rdi, [ec_u1]
    mov rsi, r12
    mov edx, 32
    mov ecx, 4
    call bn_from_be
    lea rsi, [ec_u1]
    call ec_mul
    lea rdi, [pt_a + 128]
    call is_zero
    test eax, eax
    jnz .bad
    ; affine: x = X / Z^2, y = Y / Z^3
    lea rdi, [ec_mcp]
    lea rsi, [t0]
    lea rdx, [pt_a + 128]
    call mc_frommont
    lea rdi, [ec_mcp]
    lea rsi, [t1]
    lea rdx, [t0]
    lea rcx, [ec_pm2]
    mov r8, 4
    call mc_exp                 ; 1/Z
    lea rdi, [ec_mcp]
    lea rsi, [t0]
    lea rdx, [t1]
    call mc_tomont
    FM t1, t0, t0               ; Z^-2
    FM t2, pt_a, t1
    FM t1, t1, t0               ; Z^-3
    FM t4, pt_a + 64, t1
    lea rdi, [ec_mcp]
    lea rsi, [t3]
    lea rdx, [t2]
    call mc_frommont
    lea rdi, [ec_mcp]
    lea rsi, [t5]
    lea rdx, [t4]
    call mc_frommont
    mov rdi, r15
    lea rsi, [t3]
    mov edx, 32
    call bn_to_be
    lea rdi, [r15 + 32]
    lea rsi, [t5]
    mov edx, 32
    call bn_to_be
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
