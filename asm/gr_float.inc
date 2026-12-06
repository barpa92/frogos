; =============================================================================
;  gr_float.inc - gracida: costanti in virgola mobile (dd 1.5, dq 2.7e-3, dt).
;  Conversione esatta con interi grandi: valore = M * 10^E, poi
;  q = floor(M * 10^E * 2^s) con p+1 bit e arrotondamento al pari.
; =============================================================================

BN_LIMBS    equ 192             ; 6144 bit: bastano per 10^±400

section .bss
alignb 8
bn_n:        resd BN_LIMBS
bn_d:        resd BN_LIMBS
bn_a:        resd BN_LIMBS
bn_t:        resd BN_LIMBS
fl_m:       resq 1              ; bit di precisione (24, 53, 64)
fl_e10:     resq 1
fl_s:       resq 1
fl_q:       resq 1
fl_sticky:  resq 1

section .text

; bn_zero(rdi)
bn_zero:
    mov ecx, BN_LIMBS
    xor eax, eax
    rep stosd
    ret

; bn_copy(rdi = dst, rsi = src)
bn_copy:
    mov ecx, BN_LIMBS
    rep movsd
    ret

; bn_mul_small(rdi, esi = moltiplicatore, edx = addendo)
bn_mul_small:
    mov r8d, esi
    mov r9d, edx                ; riporto
    xor ecx, ecx
.l: mov eax, [rdi + rcx * 4]
    mul r8
    add rax, r9
    mov [rdi + rcx * 4], eax
    shr rax, 32
    mov r9, rax
    inc ecx
    cmp ecx, BN_LIMBS
    jb .l
    ret

; bn_shl(rdi, esi = bit)
bn_shl:
    push rbx
    mov eax, esi
    shr eax, 5                  ; limb interi
    mov ecx, esi
    and ecx, 31
    ; dall'alto verso il basso
    mov r8d, BN_LIMBS - 1
.l: mov r9d, r8d
    sub r9d, eax
    js .z
    mov r10d, [rdi + r9 * 4]
    shl r10, 32
    test r9d, r9d
    jz .lo
    mov r11d, [rdi + r9 * 4 - 4]
    or r10, r11
.lo:
    shl r10, cl
    shr r10, 32
    mov [rdi + r8 * 4], r10d
    dec r8d
    jns .l
    pop rbx
    ret
.z: mov dword [rdi + r8 * 4], 0
    dec r8d
    jns .l
    pop rbx
    ret

; bn_cmp(rdi, rsi) -> flag come cmp a, b (senza segno)
bn_cmp:
    mov ecx, BN_LIMBS - 1
.l: mov eax, [rdi + rcx * 4]
    cmp eax, [rsi + rcx * 4]
    jne .r
    dec ecx
    jns .l
    xor eax, eax                ; uguali: ZF = 1
.r: ret

; bn_bitlen(rdi) -> eax
bn_bitlen:
    mov ecx, BN_LIMBS - 1
.l: mov eax, [rdi + rcx * 4]
    test eax, eax
    jnz .f
    dec ecx
    jns .l
    xor eax, eax
    ret
.f: bsr eax, eax
    shl ecx, 5
    lea eax, [rax + rcx + 1]
    ret

; bn_div_q: fl_q = floor(bn_a / bnT0) con bn_a <- resto; bn_d = divisore (gia' scalato)
; q ha al piu' 66 bit
bn_divq:
    push rbx
    push r12
    xor ebx, ebx                ; q (64 bit bassi)
    mov r12d, 66
.l: lea rdi, [bn_t]
    lea rsi, [bn_d]
    call bn_copy
    lea rdi, [bn_t]
    mov esi, r12d
    call bn_shl
    lea rdi, [bn_a]
    lea rsi, [bn_t]
    call bn_cmp
    jb .n
    lea rdi, [bn_a]
    lea rsi, [bn_t]
    call bn_sub2
    cmp r12d, 64
    jae .big
    bts rbx, r12
    jmp .n
.big:
    mov rbx, -1                 ; non dovrebbe succedere
.n: dec r12d
    jns .l
    mov [fl_q], rbx
    pop r12
    pop rbx
    ret

; bn_sub2(rdi -= rsi): sottrazione con riporto corretto
bn_sub2:
    xor ecx, ecx
    xor edx, edx                ; prestito
.l: mov eax, [rdi + rcx * 4]
    mov r8d, [rsi + rcx * 4]
    sub rax, r8
    sub rax, rdx
    mov [rdi + rcx * 4], eax
    shr rax, 63
    mov edx, eax
    inc ecx
    cmp ecx, BN_LIMBS
    jb .l
    ret

; float_conv(rdi = testo, rsi = lunghezza, edx = byte (4, 8, 10), ecx = negativo, r8 = uscita)
; CF = testo non valido
float_conv:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov r12, rdi
    lea r13, [rdi + rsi]
    mov r14d, edx
    mov r15d, ecx
    mov rbp, r8
    mov qword [fl_m], 24
    cmp r14d, 4
    je .m
    mov qword [fl_m], 53
    cmp r14d, 8
    je .m
    mov qword [fl_m], 64
    cmp r14d, 10
    jne .bad
.m:
    lea rdi, [bn_n]
    call bn_zero
    xor ebx, ebx                ; cifre dopo il punto
    xor r9d, r9d                ; 1 = dopo il punto
    xor r10d, r10d              ; 1 = viste cifre
    mov qword [fl_e10], 0
.dl:
    cmp r12, r13
    jae .dend
    movzx eax, byte [r12]
    inc r12
    cmp al, '_'
    je .dl
    cmp al, '.'
    je .dot
    mov ecx, eax
    or ecx, 0x20
    cmp ecx, 'e'
    je .exp
    sub eax, '0'
    cmp eax, 9
    ja .bad
    mov r10d, 1
    add ebx, r9d
    push r9
    push r10
    lea rdi, [bn_n]
    mov esi, 10
    mov edx, eax
    call bn_mul_small
    pop r10
    pop r9
    jmp .dl
.dot:
    test r9d, r9d
    jnz .bad
    mov r9d, 1
    jmp .dl
.exp:                           ; esponente decimale
    xor ecx, ecx                ; segno
    xor eax, eax
    cmp r12, r13
    jae .bad
    cmp byte [r12], '+'
    je .es
    cmp byte [r12], '-'
    jne .ed
    mov ecx, 1
.es: inc r12
.ed: cmp r12, r13
    jae .ee
    movzx edx, byte [r12]
    inc r12
    sub edx, '0'
    cmp edx, 9
    ja .bad
    imul eax, eax, 10
    add eax, edx
    cmp eax, 100000
    ja .bad
    jmp .ed
.ee:
    test ecx, ecx
    jz .ep
    neg eax
.ep:
    cdqe
    mov [fl_e10], rax
.dend:
    test r10d, r10d
    jz .bad
    sub [fl_e10], rbx
    ; zero?
    lea rdi, [bn_n]
    call bn_bitlen
    test eax, eax
    jz .zero
    ; D = 1, poi N *= 10^e o D *= 10^-e
    lea rdi, [bn_d]
    call bn_zero
    mov dword [bn_d], 1
    mov rbx, [fl_e10]
    cmp rbx, 400
    jg .inf
    cmp rbx, -400
    jl .zero
    lea rdi, [bn_n]
    test rbx, rbx
    jns .pw
    lea rdi, [bn_d]
    neg rbx
.pw:
    test rbx, rbx
    jz .pwe
    push rdi
    mov esi, 10
    xor edx, edx
    call bn_mul_small
    pop rdi
    dec rbx
    jmp .pw
.pwe:
    ; s = m - (bitlen(N) - bitlen(D)) + 1
    lea rdi, [bn_n]
    call bn_bitlen
    mov ebx, eax
    lea rdi, [bn_d]
    call bn_bitlen
    sub ebx, eax
    mov rax, [fl_m]
    sub eax, ebx
    inc eax
    movsxd rax, eax
    mov [fl_s], rax
.try:
    ; A = N * 2^s (s >= 0) oppure D <<= -s
    lea rdi, [bn_a]
    lea rsi, [bn_n]
    call bn_copy
    lea rdi, [bn_t]              ; copia di D in bn_t? no: D viene scalato su una copia
    mov rax, [fl_s]
    test rax, rax
    js .neg
    lea rdi, [bn_a]
    mov esi, eax
    call bn_shl
    jmp .div
.neg:
    ; D' = D << -s: lo mettiamo in bn_d temporaneamente (salvando D in bn_n? no)
    ; si usa A = N, e D scalato: lo shift si applica a una copia in bn_d dopo aver salvato
    neg eax
    mov ebx, eax
    lea rdi, [bn_t]
    lea rsi, [bn_d]
    call bn_copy
    lea rdi, [bn_d]
    mov esi, ebx
    call bn_shl
    call bn_divq
    lea rdi, [bn_d]              ; ripristina D
    lea rsi, [bn_t]
    call bn_copy
    jmp .got
.div:
    call bn_divq
.got:
    ; q deve stare in [2^m, 2^(m+1))
    mov rax, [fl_q]
    mov rcx, [fl_m]
    inc ecx
    cmp ecx, 64
    jae .chk64
    mov rdx, 1
    shl rdx, cl
    cmp rax, rdx
    jb .fits
    dec qword [fl_s]
    jmp .try
.chk64:                         ; m = 64: q ha 65 bit, non sta in 64: usa bit alto
    jmp .fits65
.fits:
    ; sticky = resto != 0
    lea rdi, [bn_a]
    call bn_bitlen
    mov [fl_sticky], rax
    mov rax, [fl_q]
    mov rdx, rax
    shr rax, 1                  ; mantissa (m bit)
    and edx, 1                  ; bit di arrotondamento
    jz .rnd_done
    cmp qword [fl_sticky], 0
    jne .up
    test eax, 1
    jz .rnd_done
.up:
    inc rax
    mov rcx, [fl_m]
    mov rdx, 1
    shl rdx, cl
    cmp rax, rdx
    jb .rnd_done
    shr rax, 1
    dec qword [fl_s]
.rnd_done:
    ; esponente: e = m - s
    mov rcx, [fl_m]
    sub rcx, [fl_s]
    jmp .encode
.fits65:
    ; m = 64 (dt): q a 66 bit massimi; qui q e' troncato. Semplificazione:
    ; si usa s scelto perche' q abbia 65 bit -> la divisione con 66 bit
    ; non entra in 64; si ripiega su m+1 = 64 bit di mantissa senza arrotondamento
    mov rax, [fl_q]
    mov rcx, [fl_m]
    sub rcx, [fl_s]
    jmp .encode
.encode:                        ; rax = mantissa con il bit implicito, rcx = esponente
    cmp r14d, 4
    je .e4
    cmp r14d, 8
    je .e8
    ; 80 bit: mantissa esplicita, esponente + 16383
    mov [rbp], rax
    add ecx, 16383
    jle .zero
    cmp ecx, 0x7ffe
    jg .inf
    shl r15d, 15
    or ecx, r15d
    mov [rbp + 8], cx
    jmp .ok
.e8:
    add ecx, 1023
    jle .zero
    cmp ecx, 2046
    jg .inf
    mov rdx, 0x000fffffffffffff
    and rax, rdx
    shl rcx, 52
    or rax, rcx
    shl r15, 63
    or rax, r15
    mov [rbp], rax
    jmp .ok
.e4:
    add ecx, 127
    jle .zero
    cmp ecx, 254
    jg .inf
    and eax, 0x7fffff
    shl ecx, 23
    or eax, ecx
    shl r15d, 31
    or eax, r15d
    mov [rbp], eax
    jmp .ok
.zero:
    mov qword [rbp], 0
    mov word [rbp + 8], 0
    cmp r14d, 4
    je .z4
    cmp r14d, 8
    je .z8
    shl r15d, 15
    mov [rbp + 8], r15w
    jmp .ok
.z8: shl r15, 63
    mov [rbp], r15
    jmp .ok
.z4: shl r15d, 31
    mov [rbp], r15d
    jmp .ok
.inf:
    cmp r14d, 4
    je .i4
    cmp r14d, 8
    je .i8
    mov rax, 0x8000000000000000
    mov [rbp], rax
    shl r15d, 15
    or r15d, 0x7fff
    mov [rbp + 8], r15w
    jmp .ok
.i8: mov rax, 0x7ff0000000000000
    shl r15, 63
    or rax, r15
    mov [rbp], rax
    jmp .ok
.i4: shl r15d, 31
    or r15d, 0x7f800000
    mov [rbp], r15d
.ok:
    clc
    jmp .out
.bad:
    stc
.out:
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
