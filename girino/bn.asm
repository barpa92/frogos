; =============================================================================
;  Girino - bn.asm: aritmetica modulare a grandi numeri (Montgomery, limbi da 64 bit, little endian)
;  Base di RSA ed ECDSA. Contesto del modulo (MC): n | n0inv | N[64] | R^2 mod N [64]
;    mc_init(rdi = mc, rsi = N, edx = n)            n limbi (1..64), N dispari
;    mc_mul(rdi = mc, rsi = out, rdx = a, rcx = b)  out = a*b*R^-1 mod N (out puo' coincidere con a o b)
;    mc_add / mc_sub(rdi = mc, rsi = out, rdx = a, rcx = b)   modulo N (a, b < N)
;    mc_exp(rdi = mc, rsi = out, rdx = base, rcx = esponente, r8 = limbi dell'esponente)  base^exp mod N
;    mc_tomont(rdi = mc, rsi = out, rdx = x)  /  mc_frommont(rdi = mc, rsi = out, rdx = x)
;    bn_from_be(rdi = limbi, rsi = byte big endian, rdx = lunghezza, ecx = n)  /  bn_to_be(rdi = uscita, rsi = limbi, rdx = byte)
;    bn_cmp(rdi = a, rsi = b, ecx = n) -> eax = -1, 0, 1
; =============================================================================
bits 64
default rel

MC_N        equ 0
MC_INV      equ 8
MC_MOD      equ 16
MC_R2       equ 16 + 512
MC_SIZE     equ 16 + 1024

section .text
global mc_init, mc_mul, mc_add, mc_sub, mc_exp, mc_tomont, mc_frommont, bn_from_be, bn_to_be, bn_cmp

bn_cmp:
    mov ecx, ecx
.l:
    test rcx, rcx
    jz .eq
    dec rcx
    mov rax, [rdi + rcx * 8]
    cmp rax, [rsi + rcx * 8]
    ja .gt
    jb .lt
    jmp .l
.eq:
    xor eax, eax
    ret
.gt:
    mov eax, 1
    ret
.lt:
    mov eax, -1
    ret

bn_from_be:
    mov r9d, ecx
    mov r10, rdi
    xor eax, eax
    mov rcx, r9
    rep stosq
    xor r8d, r8d
.l:
    cmp r8, rdx
    jae .d
    mov rax, r8
    shr rax, 3
    cmp rax, r9
    jae .d
    mov r11, rdx
    sub r11, r8
    movzx r11d, byte [rsi + r11 - 1]
    mov ecx, r8d
    and ecx, 7
    shl ecx, 3
    shl r11, cl
    or [r10 + rax * 8], r11
    inc r8
    jmp .l
.d:
    ret

bn_to_be:
    xor r8d, r8d
.l:
    cmp r8, rdx
    jae .d
    mov rax, r8
    shr rax, 3
    mov r9, [rsi + rax * 8]
    mov ecx, r8d
    and ecx, 7
    shl ecx, 3
    shr r9, cl
    mov r10, rdx
    sub r10, r8
    mov [rdi + r10 - 1], r9b
    inc r8
    jmp .l
.d:
    ret

; bn_sub_n: rdi = a (in/out), rsi = b, rcx = n -> a -= b; CF = prestito. Altera rax, rcx, rdx.
bn_sub_n:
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

mc_init:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov edx, edx
    mov [rdi + MC_N], rdx
    mov r13, rdx
    lea rdi, [r12 + MC_MOD]
    mov rcx, r13
    rep movsq
    mov rax, [r12 + MC_MOD]
    mov rbx, rax
    mov ecx, 5
.nw:
    mov rdx, rbx
    imul rdx, rax
    mov rsi, 2
    sub rsi, rdx
    imul rax, rsi
    dec ecx
    jnz .nw
    neg rax
    mov [r12 + MC_INV], rax
    lea rdi, [r12 + MC_R2]
    xor eax, eax
    mov rcx, r13
    rep stosq
    mov qword [r12 + MC_R2], 1
    mov rbx, r13
    shl rbx, 7
.d:
    lea rdi, [r12 + MC_R2]
    xor ecx, ecx
    mov r15, r13
    xor eax, eax
.s:
    mov rax, [rdi + rcx * 8]
    adc rax, rax
    mov [rdi + rcx * 8], rax
    lea rcx, [rcx + 1]
    dec r15
    jnz .s
    sbb r14d, r14d
    test r14d, r14d
    jnz .sub
    lea rdi, [r12 + MC_R2]
    lea rsi, [r12 + MC_MOD]
    mov ecx, r13d
    call bn_cmp
    test eax, eax
    js .nosub
.sub:
    lea rdi, [r12 + MC_R2]
    lea rsi, [r12 + MC_MOD]
    mov rcx, r13
    call bn_sub_n
.nosub:
    dec rbx
    jnz .d
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

mc_mul:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    push rsi
    mov r8, [rdi + MC_N]
    mov r9, [rdi + MC_INV]
    lea r10, [rdi + MC_MOD]
    mov r11, rdx
    mov r12, rcx
    sub rsp, 544
    mov r13, rsp
    xor eax, eax
    lea rcx, [r8 + 2]
    mov rdi, r13
    rep stosq
    xor r14d, r14d
.i:
    mov rbp, [r12 + r14 * 8]
    xor ebx, ebx
    xor r15d, r15d
.j1:
    mov rax, [r11 + r15 * 8]
    mul rbp
    add rax, [r13 + r15 * 8]
    adc rdx, 0
    add rax, rbx
    adc rdx, 0
    mov [r13 + r15 * 8], rax
    mov rbx, rdx
    inc r15
    cmp r15, r8
    jb .j1
    mov rax, [r13 + r8 * 8]
    add rax, rbx
    mov [r13 + r8 * 8], rax
    mov eax, 0
    adc rax, 0
    mov [r13 + r8 * 8 + 8], rax
    mov rbp, [r13]
    imul rbp, r9
    mov rax, [r10]
    mul rbp
    add rax, [r13]
    adc rdx, 0
    mov rbx, rdx
    mov r15d, 1
.j2:
    cmp r15, r8
    jae .j2d
    mov rax, [r10 + r15 * 8]
    mul rbp
    add rax, [r13 + r15 * 8]
    adc rdx, 0
    add rax, rbx
    adc rdx, 0
    mov [r13 + r15 * 8 - 8], rax
    mov rbx, rdx
    inc r15
    jmp .j2
.j2d:
    mov rax, [r13 + r8 * 8]
    add rax, rbx
    mov [r13 + r8 * 8 - 8], rax
    mov rax, [r13 + r8 * 8 + 8]
    adc rax, 0
    mov [r13 + r8 * 8], rax
    inc r14
    cmp r14, r8
    jb .i
    mov rax, [r13 + r8 * 8]
    test rax, rax
    jnz .sub
    mov rcx, r8
.c1:
    test rcx, rcx
    jz .sub
    dec rcx
    mov rax, [r13 + rcx * 8]
    cmp rax, [r10 + rcx * 8]
    ja .sub
    jb .nosub
    jmp .c1
.sub:
    mov rdi, r13
    mov rsi, r10
    mov rcx, r8
    call bn_sub_n
.nosub:
    mov rdi, [rsp + 544]
    mov rsi, r13
    mov rcx, r8
    rep movsq
    add rsp, 544
    pop rsi
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; mc_add
mc_add:
    push rbx
    push r12
    push r13
    sub rsp, 512
    mov r12, rdi
    mov r13, rsi
    mov r10, rdx
    mov r11, rcx
    mov rbx, [rdi + MC_N]
    mov r8, rbx
    xor ecx, ecx
    xor eax, eax
.l:
    mov rax, [r10 + rcx * 8]
    adc rax, [r11 + rcx * 8]
    mov [rsp + rcx * 8], rax
    lea rcx, [rcx + 1]
    dec r8
    jnz .l
    sbb r9d, r9d
    test r9d, r9d
    jnz .sub
    mov rdi, rsp
    lea rsi, [r12 + MC_MOD]
    mov ecx, ebx
    call bn_cmp
    test eax, eax
    js .nosub
.sub:
    mov rdi, rsp
    lea rsi, [r12 + MC_MOD]
    mov rcx, rbx
    call bn_sub_n
.nosub:
    mov rdi, r13
    mov rsi, rsp
    mov rcx, rbx
    rep movsq
    add rsp, 512
    pop r13
    pop r12
    pop rbx
    ret

; mc_sub
mc_sub:
    push rbx
    push r12
    push r13
    sub rsp, 512
    mov r12, rdi
    mov r13, rsi
    mov r10, rdx
    mov r11, rcx
    mov rbx, [rdi + MC_N]
    mov r8, rbx
    xor ecx, ecx
    xor eax, eax
.l:
    mov rax, [r10 + rcx * 8]
    sbb rax, [r11 + rcx * 8]
    mov [rsp + rcx * 8], rax
    lea rcx, [rcx + 1]
    dec r8
    jnz .l
    jnc .done
    xor ecx, ecx
    xor eax, eax
    mov r8, rbx
.a:
    mov rax, [rsp + rcx * 8]
    adc rax, [r12 + MC_MOD + rcx * 8]
    mov [rsp + rcx * 8], rax
    lea rcx, [rcx + 1]
    dec r8
    jnz .a
.done:
    mov rdi, r13
    mov rsi, rsp
    mov rcx, rbx
    rep movsq
    add rsp, 512
    pop r13
    pop r12
    pop rbx
    ret

mc_tomont:
    lea rcx, [rdi + MC_R2]
    jmp mc_mul

mc_frommont:
    push rbx
    push r12
    push r13
    sub rsp, 512
    mov r12, rdi
    mov r13, rsi
    mov rbx, rdx
    mov rdi, rsp
    xor eax, eax
    mov ecx, 64
    rep stosq
    mov qword [rsp], 1
    mov rdi, r12
    mov rsi, r13
    mov rdx, rbx
    mov rcx, rsp
    call mc_mul
    add rsp, 512
    pop r13
    pop r12
    pop rbx
    ret

; mc_exp: rdi = mc, rsi = out, rdx = base, rcx = esponente, r8 = limbi dell'esponente
mc_exp:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 1536               ; res | bm | uno
    mov r12, rdi
    mov r13, rsi
    mov r14, rcx
    mov r15, r8
    mov rbx, rdx
    lea rdi, [rsp + 1024]
    xor eax, eax
    mov ecx, 64
    rep stosq
    mov qword [rsp + 1024], 1
    mov rdi, r12                ; bm = base * R
    lea rsi, [rsp + 512]
    mov rdx, rbx
    lea rcx, [r12 + MC_R2]
    call mc_mul
    mov rdi, r12                ; res = 1 * R
    mov rsi, rsp
    lea rdx, [rsp + 1024]
    lea rcx, [r12 + MC_R2]
    call mc_mul
    mov rbp, r15
    shl rbp, 6                  ; numero di bit
.b:
    test rbp, rbp
    jz .end
    dec rbp
    mov rdi, r12
    mov rsi, rsp
    mov rdx, rsp
    mov rcx, rsp
    call mc_mul
    mov rax, rbp
    shr rax, 6
    mov rcx, rbp
    and ecx, 63
    mov rax, [r14 + rax * 8]
    shr rax, cl
    test al, 1
    jz .b
    mov rdi, r12
    mov rsi, rsp
    mov rdx, rsp
    lea rcx, [rsp + 512]
    call mc_mul
    jmp .b
.end:
    mov rdi, r12
    mov rsi, r13
    mov rdx, rsp
    lea rcx, [rsp + 1024]
    call mc_mul
    add rsp, 1536
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
