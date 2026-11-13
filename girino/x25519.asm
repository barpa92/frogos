; =============================================================================
;  Girino - x25519.asm: scambio di chiavi X25519 (RFC 7748) per il TLS 1.3.
;  Campo mod 2^255-19 in 4 limbi da 64 bit, solo istruzioni base (niente BMI2,
;  cosi' gira anche nel QEMU di prova). Il ladder e' a tempo costante (cswap).
;  x25519(rdi = 32 byte in uscita, rsi = scalare, rdx = punto u)
; =============================================================================
bits 64
default rel

section .text
global x25519, x25519_base

; r = a + b   (risultato < 2^256, non necessariamente ridotto)
fe_add:
    mov rax, [rsi]
    mov rcx, [rsi + 8]
    mov r8,  [rsi + 16]
    mov r9,  [rsi + 24]
    add rax, [rdx]
    adc rcx, [rdx + 8]
    adc r8,  [rdx + 16]
    adc r9,  [rdx + 24]
    sbb r10, r10
    and r10d, 38
    add rax, r10
    adc rcx, 0
    adc r8, 0
    adc r9, 0
    sbb r10, r10
    and r10d, 38
    add rax, r10
    mov [rdi], rax
    mov [rdi + 8], rcx
    mov [rdi + 16], r8
    mov [rdi + 24], r9
    ret

; r = a - b
fe_sub:
    mov rax, [rsi]
    mov rcx, [rsi + 8]
    mov r8,  [rsi + 16]
    mov r9,  [rsi + 24]
    sub rax, [rdx]
    sbb rcx, [rdx + 8]
    sbb r8,  [rdx + 16]
    sbb r9,  [rdx + 24]
    sbb r10, r10
    and r10d, 38
    sub rax, r10
    sbb rcx, 0
    sbb r8, 0
    sbb r9, 0
    sbb r10, r10
    and r10d, 38
    sub rax, r10
    mov [rdi], rax
    mov [rdi + 8], rcx
    mov [rdi + 16], r8
    mov [rdi + 24], r9
    ret


; r = a * b mod p
fe_mul:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rcx, rdx                ; b
    xor r8d, r8d
    xor r9d, r9d
    xor r10d, r10d
    xor r11d, r11d
    xor r12d, r12d
    xor r13d, r13d
    xor r14d, r14d
    xor r15d, r15d
%macro MROW 6                   ; offset di a, t0, t1, t2, t3, t4 (registri)
    mov rbp, [rsi + %1]
    mov rax, rbp
    mul qword [rcx]
    add %2, rax
    adc rdx, 0
    mov rbx, rdx
    mov rax, rbp
    mul qword [rcx + 8]
    add rax, rbx
    adc rdx, 0
    add %3, rax
    adc rdx, 0
    mov rbx, rdx
    mov rax, rbp
    mul qword [rcx + 16]
    add rax, rbx
    adc rdx, 0
    add %4, rax
    adc rdx, 0
    mov rbx, rdx
    mov rax, rbp
    mul qword [rcx + 24]
    add rax, rbx
    adc rdx, 0
    add %5, rax
    adc rdx, 0
    mov %6, rdx
%endmacro
    MROW 0,  r8,  r9,  r10, r11, r12
    MROW 8,  r9,  r10, r11, r12, r13
    MROW 16, r10, r11, r12, r13, r14
    MROW 24, r11, r12, r13, r14, r15
    ; riduzione: basso + 38 * alto
    mov rax, 38
    mul r12
    add r8, rax
    adc rdx, 0
    mov rbx, rdx
    mov rax, 38
    mul r13
    add rax, rbx
    adc rdx, 0
    add r9, rax
    adc rdx, 0
    mov rbx, rdx
    mov rax, 38
    mul r14
    add rax, rbx
    adc rdx, 0
    add r10, rax
    adc rdx, 0
    mov rbx, rdx
    mov rax, 38
    mul r15
    add rax, rbx
    adc rdx, 0
    add r11, rax
    adc rdx, 0                  ; rdx = riporto oltre i 256 bit (piccolo)
    imul rax, rdx, 38
    add r8, rax
    adc r9, 0
    adc r10, 0
    adc r11, 0
    sbb rax, rax
    and eax, 38
    add r8, rax
    mov [rdi], r8
    mov [rdi + 8], r9
    mov [rdi + 16], r10
    mov [rdi + 24], r11
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

fe_sqr:                         ; r = a^2
    mov rdx, rsi
    jmp fe_mul

; r = a * 121665
fe_mul_a24:
    push rbx
    mov rcx, rdx
    mov ebx, 121665
    mov rax, [rsi]
    mul rbx
    mov r8, rax
    mov r9, rdx
    mov rax, [rsi + 8]
    mul rbx
    add r9, rax
    adc rdx, 0
    mov r10, rdx
    mov rax, [rsi + 16]
    mul rbx
    add r10, rax
    adc rdx, 0
    mov r11, rdx
    mov rax, [rsi + 24]
    mul rbx
    add r11, rax
    adc rdx, 0                  ; rdx = parte oltre i 256 bit
    imul rax, rdx, 38
    add r8, rax
    adc r9, 0
    adc r10, 0
    adc r11, 0
    sbb rax, rax
    and eax, 38
    add r8, rax
    mov [rdi], r8
    mov [rdi + 8], r9
    mov [rdi + 16], r10
    mov [rdi + 24], r11
    pop rbx
    ret

; scambia a e b se rdx = -1 (a tempo costante)
cswap:
    mov ecx, 4
.l: mov rax, [rdi]
    mov r8, [rsi]
    mov r9, rax
    xor r9, r8
    and r9, rdx
    xor rax, r9
    xor r8, r9
    mov [rdi], rax
    mov [rsi], r8
    add rdi, 8
    add rsi, 8
    loop .l
    ret

; riduzione completa a [0, p): rdi = fe (sul posto)
fe_norm:
    mov r8,  [rdi]
    mov r9,  [rdi + 8]
    mov r10, [rdi + 16]
    mov r11, [rdi + 24]
    mov rax, r11
    shr rax, 63
    btr r11, 63
    imul rax, rax, 19
    add r8, rax
    adc r9, 0
    adc r10, 0
    adc r11, 0
    mov rax, r8                 ; t = v + 19; se il bit 255 e' acceso, v >= p
    mov rcx, r9
    mov rdx, r10
    mov rsi, r11
    add rax, 19
    adc rcx, 0
    adc rdx, 0
    adc rsi, 0
    bt rsi, 63
    jnc .st
    btr rsi, 63
    mov r8, rax
    mov r9, rcx
    mov r10, rdx
    mov r11, rsi
.st:
    mov [rdi], r8
    mov [rdi + 8], r9
    mov [rdi + 16], r10
    mov [rdi + 24], r11
    ret

; r = z^(p-2)  (rdi = r, rsi = z), esponente a bit da sinistra: p-2 = 2^255 - 21
fe_inv:
    push rbx
    push r12
    push r13
    sub rsp, 64
    mov r12, rdi
    mov r13, rsi
    ; acc = z
    mov rax, [rsi]
    mov [rsp], rax
    mov rax, [rsi + 8]
    mov [rsp + 8], rax
    mov rax, [rsi + 16]
    mov [rsp + 16], rax
    mov rax, [rsi + 24]
    mov [rsp + 24], rax
    mov ebx, 253                ; bit 253 ... 0 dell'esponente (il bit 254 e' gia' preso)
.l:
    lea rdi, [rsp]
    lea rsi, [rsp]
    call fe_sqr
    ; bit di p-2: tutti 1 tranne i bit 2 e 4 (p-2 = 0x7fff..ffeb = ...11101011)
    cmp ebx, 4
    je .nm
    cmp ebx, 2
    je .nm
    lea rdi, [rsp]
    lea rsi, [rsp]
    mov rdx, r13
    call fe_mul
.nm:
    dec ebx
    jns .l
    mov rax, [rsp]
    mov [r12], rax
    mov rax, [rsp + 8]
    mov [r12 + 8], rax
    mov rax, [rsp + 16]
    mov [r12 + 16], rax
    mov rax, [rsp + 24]
    mov [r12 + 24], rax
    add rsp, 64
    pop r13
    pop r12
    pop rbx
    ret

; offset delle variabili nel frame
%define X1  0
%define X2  32
%define Z2  64
%define X3  96
%define Z3  128
%define TA  160
%define TAA 192
%define TB  224
%define TBB 256
%define TE  288
%define TC  320
%define TD  352
%define TDA 384
%define TCB 416
%define KK  448                 ; scalare con i bit fissati
%define FRAME 512

%macro OP 4                     ; OP funzione, r, a, b
    lea rdi, [rsp + %2]
    lea rsi, [rsp + %3]
    %if %4 >= 0
    lea rdx, [rsp + %4]
    %endif
    call %1
%endmacro

x25519:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, FRAME + 16
    mov r12, rdi                ; uscita
    ; scalare con i bit fissati
    mov rax, [rsi]
    mov [rsp + KK], rax
    mov rax, [rsi + 8]
    mov [rsp + KK + 8], rax
    mov rax, [rsi + 16]
    mov [rsp + KK + 16], rax
    mov rax, [rsi + 24]
    mov [rsp + KK + 24], rax
    and byte [rsp + KK], 248
    and byte [rsp + KK + 31], 127
    or  byte [rsp + KK + 31], 64
    ; x1 = u (senza il bit 255)
    mov rax, [rdx]
    mov [rsp + X1], rax
    mov rax, [rdx + 8]
    mov [rsp + X1 + 8], rax
    mov rax, [rdx + 16]
    mov [rsp + X1 + 16], rax
    mov rax, [rdx + 24]
    btr rax, 63
    mov [rsp + X1 + 24], rax
    ; x2 = 1, z2 = 0, x3 = u, z3 = 1
    xor eax, eax
    mov [rsp + X2 + 8], rax
    mov [rsp + X2 + 16], rax
    mov [rsp + X2 + 24], rax
    mov [rsp + Z2], rax
    mov [rsp + Z2 + 8], rax
    mov [rsp + Z2 + 16], rax
    mov [rsp + Z2 + 24], rax
    mov [rsp + Z3 + 8], rax
    mov [rsp + Z3 + 16], rax
    mov [rsp + Z3 + 24], rax
    inc eax
    mov [rsp + X2], rax
    mov [rsp + Z3], rax
    mov rax, [rsp + X1]
    mov [rsp + X3], rax
    mov rax, [rsp + X1 + 8]
    mov [rsp + X3 + 8], rax
    mov rax, [rsp + X1 + 16]
    mov [rsp + X3 + 16], rax
    mov rax, [rsp + X1 + 24]
    mov [rsp + X3 + 24], rax
    xor r13d, r13d              ; swap
    mov r14d, 254
.bit:
    mov ecx, r14d
    mov eax, ecx
    shr eax, 6
    mov rax, [rsp + KK + rax*8]
    shr rax, cl
    and eax, 1                  ; k_t
    mov r15d, eax
    xor r13d, eax               ; swap ^= k_t
    neg r13
    mov rdx, r13
    mov ebp, 1
    lea rdi, [rsp + X2]
    lea rsi, [rsp + X3]
    call cswap
    mov rdx, r13
    lea rdi, [rsp + Z2]
    lea rsi, [rsp + Z3]
    call cswap
    mov r13d, r15d              ; swap = k_t
    OP fe_add, TA,  X2, Z2
    OP fe_sqr, TAA, TA, -1
    OP fe_sub, TB,  X2, Z2
    OP fe_sqr, TBB, TB, -1
    OP fe_sub, TE,  TAA, TBB
    OP fe_add, TC,  X3, Z3
    OP fe_sub, TD,  X3, Z3
    OP fe_mul, TDA, TD, TA
    OP fe_mul, TCB, TC, TB
    OP fe_add, X3,  TDA, TCB
    OP fe_sqr, X3,  X3, -1
    OP fe_sub, Z3,  TDA, TCB
    OP fe_sqr, Z3,  Z3, -1
    OP fe_mul, Z3,  Z3, X1
    OP fe_mul, X2,  TAA, TBB
    lea rdi, [rsp + TA]         ; a24 * E
    lea rsi, [rsp + TE]
    call fe_mul_a24
    OP fe_add, TA,  TA, TAA
    OP fe_mul, Z2,  TE, TA
    dec r14d
    jns .bit
    mov rdx, r13
    neg rdx
    lea rdi, [rsp + X2]
    lea rsi, [rsp + X3]
    call cswap
    mov rdx, r13
    neg rdx
    lea rdi, [rsp + Z2]
    lea rsi, [rsp + Z3]
    call cswap
    lea rdi, [rsp + TA]         ; 1 / z2
    lea rsi, [rsp + Z2]
    call fe_inv
    OP fe_mul, TB, X2, TA
    lea rdi, [rsp + TB]
    call fe_norm
    mov rax, [rsp + TB]
    mov [r12], rax
    mov rax, [rsp + TB + 8]
    mov [r12 + 8], rax
    mov rax, [rsp + TB + 16]
    mov [r12 + 16], rax
    mov rax, [rsp + TB + 24]
    mov [r12 + 24], rax
    add rsp, FRAME + 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

section .rodata
base_point: db 9, 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
section .text
x25519_base:                    ; rdi = uscita, rsi = scalare: chiave pubblica
    lea rdx, [base_point]
    jmp x25519
