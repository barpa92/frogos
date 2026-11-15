; =============================================================================
;  Girino - jsbig.asm: BigInt
;
;  Un BigInt e' un oggetto di classe C_BIGINT con un intero a 128 bit in complemento
;  a due: O_X = 64 bit bassi, O_Y = 64 bit alti. Le operazioni sono esatte finche' il
;  risultato sta in 128 bit (oltre si tronca: ai siti servono gli interi a 64 bit,
;  con BigInt.asIntN/asUintN). Aritmetica, confronti, spostamenti, conversioni
;  da e verso numeri e stringhe (basi 2..36) sono qui; i ganci sono in binop_apply,
;  strict_eq, js_typeof, to_bool, obj_to_string, ev_unary e nel lessico (123n).
; =============================================================================
bits 64
default rel
%include "js.inc"

extern obj_new, proto_object, str_new, str_from_c, intern_c, to_number, to_string, to_prim
extern throw_type, throw_range, throw_syntax_rt, def_native, global_obj, k_prototype, k_constructor
extern obj_put, js_add, binop_nobig

global big_init, is_big, big_binop, big_any, big_to_str, big_to_double, big_unary, big_from_lit
global big_eq_values, proto_bigint, str_bigint

section .bss
proto_bigint:   resq 1
str_bigint:     resq 1
big_buf:        resb 160

section .rodata
m_mix:      db "Cannot mix BigInt and other types, use explicit conversions", 0
m_ushr:     db "BigInts have no unsigned right shift, use >> instead", 0
m_div0:     db "Division by zero", 0
m_negexp:   db "Exponent must be non-negative", 0
m_notint:   db "The number cannot be converted to a BigInt because it is not an integer", 0
m_conv:     db "Cannot convert value to a BigInt", 0
m_syn:      db "Cannot convert string to a BigInt", 0
m_new:      db "BigInt is not a constructor", 0
c_bigint:   db "bigint", 0
c_BigInt:   db "BigInt", 0
c_asIntN:   db "asIntN", 0
c_asUintN:  db "asUintN", 0
c_toString: db "toString", 0
c_toLocale: db "toLocaleString", 0
c_valueOf:  db "valueOf", 0
align 8
d_2p64:     dq 0x43F0000000000000  ; 2^64
d_2p63:     dq 0x43E0000000000000  ; 2^63
d_2p127:    dq 0x47E0000000000000  ; 2^127

section .text

; is_big: rdi = valore -> rax = oggetto BigInt (senza marcatore) o 0
is_big:
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFB
    jne .no
    mov rax, 0x0000FFFFFFFFFFFF
    and rax, rdi
    cmp dword [rax + O_CLASS], C_BIGINT
    je .r
.no:
    xor eax, eax
.r:
    ret

; big_any: rsi, rdx = valori -> ZF = 0 se uno dei due e' un BigInt (non cambia rdi, rsi, rdx)
big_any:
    push rdi
    mov rdi, rsi
    call is_big
    test rax, rax
    jnz .y
    mov rdi, rdx
    call is_big
    test rax, rax
.y:
    pop rdi
    ret

; big_make: rax = basso, rdx = alto -> rax = valore BigInt
big_make:
    push rax
    push rdx
    mov rdi, [proto_bigint]
    call obj_new
    pop rdx
    pop rcx
    mov dword [rax + O_CLASS], C_BIGINT
    mov [rax + O_X], rcx
    mov [rax + O_Y], rdx
    mov rcx, OBJ_TAG
    or rax, rcx
    ret

; big_neg: rax:rdx (basso, alto) -> negato
%macro NEG128 2
    not %1
    not %2
    add %1, 1
    adc %2, 0
%endmacro

; u64_to_d: rax (senza segno) -> xmm0
u64_to_d:
    test rax, rax
    js .big
    cvtsi2sd xmm0, rax
    ret
.big:
    mov rcx, rax
    shr rcx, 1
    and eax, 1
    or rcx, rax
    cvtsi2sd xmm0, rcx
    addsd xmm0, xmm0
    ret

; big_to_double: rdi = oggetto BigInt (senza marcatore) -> xmm0
big_to_double:
    push rbx
    mov rax, [rdi + O_X]
    mov rdx, [rdi + O_Y]
    xor ebx, ebx
    test rdx, rdx
    jns .p
    NEG128 rax, rdx
    mov ebx, 1
.p:
    push rax
    mov rax, rdx
    call u64_to_d
    mulsd xmm0, [d_2p64]
    movsd xmm1, xmm0
    pop rax
    call u64_to_d
    addsd xmm0, xmm1
    test ebx, ebx
    jz .r
    xorpd xmm1, xmm1
    subsd xmm1, xmm0
    movsd xmm0, xmm1
.r:
    pop rbx
    ret

; d_to_big: xmm0 = numero intero -> rax:rdx, CF se non e' intero o e' troppo grande
d_to_big:
    ucomisd xmm0, xmm0
    jp .bad
    xor ecx, ecx                ; segno
    xorpd xmm2, xmm2
    ucomisd xmm0, xmm2
    jae .pos
    subsd xmm2, xmm0
    movsd xmm0, xmm2
    mov ecx, 1
.pos:
    ucomisd xmm0, [d_2p127]
    jae .bad
    ucomisd xmm0, [d_2p63]
    jae .wide
    cvttsd2si rax, xmm0         ; sotto 2^63: deve essere intero
    cvtsi2sd xmm1, rax
    ucomisd xmm1, xmm0
    jne .bad
    xor edx, edx
    jmp .sg
.wide:                          ; oltre 2^52 un double e' sempre intero
    movsd xmm1, xmm0
    divsd xmm1, [d_2p64]
    cvttsd2si rdx, xmm1         ; alto (troncato)
    cvtsi2sd xmm1, rdx
    mulsd xmm1, [d_2p64]
    subsd xmm0, xmm1            ; resto: 0..2^64
    ucomisd xmm0, [d_2p63]
    jae .w2
    cvttsd2si rax, xmm0
    jmp .sg
.w2:
    subsd xmm0, [d_2p63]
    cvttsd2si rax, xmm0
    bts rax, 63
.sg:
    test ecx, ecx
    jz .ok
    NEG128 rax, rdx
.ok:
    clc
    ret
.bad:
    stc
    ret

; parse_big: rsi = byte, rcx = quanti -> rax:rdx, CF se non valido. Spazi ai lati, segno
; (solo in base 10), 0x / 0o / 0b; vuoto = 0
parse_big:
    push rbx
    push r12
    push r13
    push r14
    push r15
.t1:
    test rcx, rcx
    jz .z
    movzx eax, byte [rsi + rcx - 1]
    cmp al, ' '
    je .t1d
    cmp al, 9
    jb .t2
    cmp al, 13
    ja .t2
.t1d:
    dec rcx
    jmp .t1
.t2:
    test rcx, rcx
    jz .z
    movzx eax, byte [rsi]
    cmp al, ' '
    je .t2d
    cmp al, 9
    jb .t3
    cmp al, 13
    ja .t3
.t2d:
    inc rsi
    dec rcx
    jmp .t2
.t3:
    xor r14d, r14d              ; segno
    mov r15d, 10                ; base
    cmp byte [rsi], '-'
    jne .t4
    mov r14d, 1
    jmp .t5
.t4:
    cmp byte [rsi], '+'
    jne .t6
.t5:
    inc rsi
    dec rcx
    jz .bad
    jmp .digits
.t6:
    cmp rcx, 2
    jb .digits
    cmp byte [rsi], '0'
    jne .digits
    movzx eax, byte [rsi + 1]
    or al, 0x20
    mov edx, 16
    cmp al, 'x'
    je .px
    mov edx, 8
    cmp al, 'o'
    je .px
    mov edx, 2
    cmp al, 'b'
    jne .digits
.px:
    mov r15d, edx
    add rsi, 2
    sub rcx, 2
    jz .bad
.digits:
    xor r12d, r12d              ; basso
    xor r13d, r13d              ; alto
    mov rbx, rsi
    lea r8, [rsi + rcx]
.dl:
    cmp rbx, r8
    jae .done
    movzx eax, byte [rbx]
    inc rbx
    sub eax, '0'
    cmp eax, 9
    jbe .dv
    add eax, '0'
    or eax, 0x20
    sub eax, 'a' - 10
    cmp eax, 10
    jb .bad
.dv:
    cmp eax, r15d
    jae .bad
    mov r9d, eax
    ; (r13:r12) * base + cifra
    mov rax, r12
    mul r15
    mov r12, rax
    mov r10, rdx
    imul r13, r15
    add r13, r10
    add r12, r9
    adc r13, 0
    jmp .dl
.done:
    mov rax, r12
    mov rdx, r13
    test r14d, r14d
    jz .ok
    NEG128 rax, rdx
.ok:
    clc
    jmp .ret
.z:
    xor eax, eax
    xor edx, edx
    clc
    jmp .ret
.bad:
    stc
.ret:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; to_big: rdi = valore -> rax:rdx (BigInt(valore)), lancia gli errori
to_big:
    push rbx
    mov rbx, rdi
    call is_big
    test rax, rax
    jz .nb
    mov rdx, [rax + O_Y]
    mov rax, [rax + O_X]
    pop rbx
    ret
.nb:
    mov rax, rbx
    shr rax, 48
    cmp eax, 0xFFF9
    jb .num
    je .special
    cmp eax, 0xFFFA
    je .str
    mov rdi, rbx                ; oggetto: il suo primitivo
    mov esi, 1
    call to_prim
    mov rdi, rax
    call is_big
    test rax, rax
    jnz .again
    mov rbx, rdi
    mov rax, rbx
    shr rax, 48
    cmp eax, 0xFFFB
    je .conv
    jmp .nb
.again:
    mov rdx, [rax + O_Y]
    mov rax, [rax + O_X]
    pop rbx
    ret
.num:
    movq xmm0, rbx
    call d_to_big
    jc .notint
    pop rbx
    ret
.special:
    cmp ebx, 2                  ; false / true
    jb .conv
    cmp ebx, 3
    ja .conv
    lea eax, [rbx - 2]
    xor edx, edx
    pop rbx
    ret
.str:
    mov rsi, 0x0000FFFFFFFFFFFF
    and rsi, rbx
    mov ecx, [rsi + JS_LEN]
    add rsi, JS_DATA
    call parse_big
    jc .syn
    pop rbx
    ret
.notint:
    lea rdi, [m_notint]
    call throw_range
.syn:
    lea rdi, [m_syn]
    call throw_syntax_rt
.conv:
    lea rdi, [m_conv]
    call throw_type

; big_to_str: rdi = oggetto BigInt (senza marcatore), esi = base -> rax = stringa (senza marcatore)
big_to_str:
    push rbx
    push r12
    push r13
    push r14
    mov r12, [rdi + O_X]
    mov r13, [rdi + O_Y]
    mov ebx, esi
    xor r14d, r14d
    test r13, r13
    jns .p
    NEG128 r12, r13
    mov r14d, 1
.p:
    lea rdi, [big_buf + 159]
.l:
    xor edx, edx
    mov rax, r13
    div rbx
    mov r13, rax
    mov rax, r12
    div rbx
    mov r12, rax
    cmp edx, 10
    jb .d
    add edx, 'a' - 10 - '0'
.d:
    add edx, '0'
    dec rdi
    mov [rdi], dl
    mov rax, r12
    or rax, r13
    jnz .l
    test r14d, r14d
    jz .s
    dec rdi
    mov byte [rdi], '-'
.s:
    lea rsi, [big_buf + 159]
    sub rsi, rdi
    call str_new
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; big_eq_values: rdi, rsi = oggetti BigInt (senza marcatore) -> eax = 1 se uguali
big_eq_values:
    mov rax, [rdi + O_X]
    cmp rax, [rsi + O_X]
    jne .n
    mov rax, [rdi + O_Y]
    cmp rax, [rsi + O_Y]
    jne .n
    mov eax, 1
    ret
.n:
    xor eax, eax
    ret

; udiv128: (r8:r9) / (r10:r11) senza segno -> quoziente r8:r9, resto r12:r13 (cambia rcx, rax)
udiv128:
    xor r12d, r12d
    xor r13d, r13d
    mov ecx, 128
.l:
    shl r8, 1                   ; il dividendo diventa il quoziente bit per bit
    rcl r9, 1
    rcl r12, 1
    rcl r13, 1
    cmp r13, r11
    jb .no
    ja .sub
    cmp r12, r10
    jb .no
.sub:
    sub r12, r10
    sbb r13, r11
    or r8, 1
.no:
    dec ecx
    jnz .l
    ret

; mul128: (r8:r9) * (r10:r11) -> r8:r9 (cambia rax, rdx)
mul128:
    mov rax, r8
    mul r10
    imul r9, r10
    imul r11, r8
    add rdx, r9
    add rdx, r11
    mov r8, rax
    mov r9, rdx
    ret

; big_binop: edi = operatore, rsi = a, rdx = b (almeno uno BigInt) -> rax
big_binop:
    cmp edi, OP_INSTANCEOF
    je binop_nobig
    cmp edi, OP_IN
    je binop_nobig
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov ebp, edi
    mov r14, rsi
    mov r15, rdx
    cmp ebp, P_EQ3
    je .seq
    cmp ebp, P_NE3
    je .seq
    cmp ebp, P_EQ2
    je .leq
    cmp ebp, P_NE2
    je .leq
    cmp ebp, '<'
    je .rel
    cmp ebp, '>'
    je .rel
    cmp ebp, P_LE
    je .rel
    cmp ebp, P_GE
    je .rel
    cmp ebp, '+'
    jne .arith
    ; + con una stringa: concatenazione
    mov rax, r14
    shr rax, 48
    cmp eax, 0xFFFA
    je .concat
    mov rax, r15
    shr rax, 48
    cmp eax, 0xFFFA
    je .concat
.arith:
    mov rdi, r14
    call is_big
    test rax, rax
    jz .mix
    mov r8, [rax + O_X]
    mov r9, [rax + O_Y]
    mov rdi, r15
    call is_big
    test rax, rax
    jz .mix
    mov r10, [rax + O_X]
    mov r11, [rax + O_Y]
    cmp ebp, '+'
    je .add
    cmp ebp, '-'
    je .sub
    cmp ebp, '*'
    je .mul
    cmp ebp, '/'
    je .div
    cmp ebp, '%'
    je .mod
    cmp ebp, P_POW
    je .pow
    cmp ebp, '&'
    je .and
    cmp ebp, '|'
    je .or
    cmp ebp, '^'
    je .xor
    cmp ebp, P_SHL
    je .shl
    cmp ebp, P_SHR
    je .shr
    lea rdi, [m_ushr]
    call throw_type
.add:
    add r8, r10
    adc r9, r11
    jmp .res
.sub:
    sub r8, r10
    sbb r9, r11
    jmp .res
.mul:
    call mul128
    jmp .res
.and:
    and r8, r10
    and r9, r11
    jmp .res
.or:
    or r8, r10
    or r9, r11
    jmp .res
.xor:
    xor r8, r10
    xor r9, r11
    jmp .res
.div:
.mod:
    mov rax, r10
    or rax, r11
    jnz .d1
    lea rdi, [m_div0]
    call throw_range
.d1:
    xor ebx, ebx                ; bit 0: segno di a, bit 1: segno di b
    test r9, r9
    jns .d2
    NEG128 r8, r9
    or ebx, 1
.d2:
    test r11, r11
    jns .d3
    NEG128 r10, r11
    or ebx, 2
.d3:
    call udiv128
    cmp ebp, '%'
    je .d5
    test ebx, ebx               ; quoziente: segno se i segni sono diversi
    jz .res
    cmp ebx, 3
    je .res
    NEG128 r8, r9
    jmp .res
.d5:
    mov r8, r12                 ; resto: il segno di a
    mov r9, r13
    test ebx, 1
    jz .res
    NEG128 r8, r9
    jmp .res
.pow:
    test r11, r11
    jns .p1
    lea rdi, [m_negexp]
    call throw_range
.p1:
    mov r12, r8                 ; base
    mov r13, r9
    mov r14, r10                ; esponente
    mov r15, r11
    mov ebx, 1                  ; risultato
    xor ebp, ebp
.pl:
    mov rax, r14
    or rax, r15
    jz .pd
    test r14, 1
    jz .ps
    mov r8, rbx
    mov r9, rbp
    mov r10, r12
    mov r11, r13
    call mul128
    mov rbx, r8
    mov rbp, r9
.ps:
    shrd r14, r15, 1
    shr r15, 1
    mov rax, r14
    or rax, r15
    jz .pd
    mov r8, r12
    mov r9, r13
    mov r10, r12
    mov r11, r13
    call mul128
    mov r12, r8
    mov r13, r9
    jmp .pl
.pd:
    mov r8, rbx
    mov r9, rbp
    jmp .res
.shl:
    test r11, r11               ; spostamento negativo: verso destra
    js .shl_neg
    test r11, r11
    jnz .zero
.shl_n:
    cmp r10, 128
    jae .zero
    mov rcx, r10
    cmp ecx, 64
    jb .sl1
    sub ecx, 64
    mov r9, r8
    shl r9, cl
    xor r8d, r8d
    jmp .res
.sl1:
    shld r9, r8, cl
    shl r8, cl
    jmp .res
.shl_neg:
    NEG128 r10, r11
    jmp .shr_n
.shr:
    test r11, r11
    js .shr_neg
    test r11, r11
    jnz .fill
.shr_n:
    test r11, r11
    jnz .fill
    cmp r10, 128
    jae .fill
    mov rcx, r10
    cmp ecx, 64
    jb .sr1
    sub ecx, 64
    mov r8, r9
    sar r8, cl
    sar r9, 63
    jmp .res
.sr1:
    shrd r8, r9, cl
    sar r9, cl
    jmp .res
.shr_neg:
    NEG128 r10, r11
    jmp .shl_n
.fill:
    sar r9, 63
    mov r8, r9
    jmp .res
.zero:
    xor r8d, r8d
    xor r9d, r9d
.res:
    mov rax, r8
    mov rdx, r9
    call big_make
    jmp .ret
.mix:
    lea rdi, [m_mix]
    call throw_type
.concat:
    mov rdi, r14
    mov rsi, r15
    call js_add
    jmp .ret
.seq:                           ; === / !==: uguali solo due BigInt con lo stesso valore
    mov rdi, r14
    call is_big
    mov rbx, rax
    mov rdi, r15
    call is_big
    xor ecx, ecx
    test rax, rax
    jz .seq2
    test rbx, rbx
    jz .seq2
    mov rdi, rbx
    mov rsi, rax
    call big_eq_values
    mov ecx, eax
.seq2:
    cmp ebp, P_NE3
    jne .bool
    xor ecx, 1
    jmp .bool
.leq:                           ; == : due BigInt per valore, altrimenti come numeri
    mov rdi, r14
    call is_big
    mov rbx, rax
    mov rdi, r15
    call is_big
    test rax, rax
    jz .lq1
    test rbx, rbx
    jz .lq1
    mov rdi, rbx
    mov rsi, rax
    call big_eq_values
    mov ecx, eax
    jmp .lq3
.lq1:
    mov rdi, r14                ; null e undefined non sono uguali a nessun BigInt
    mov rsi, r15
    call .tonum
    xor ecx, ecx
    ucomisd xmm0, xmm1
    jp .lq3
    sete cl
.lq3:
    cmp ebp, P_NE2
    jne .bool
    xor ecx, 1
    jmp .bool
.rel:
    mov rdi, r14
    call is_big
    mov rbx, rax
    mov rdi, r15
    call is_big
    test rax, rax
    jz .rnum
    test rbx, rbx
    jz .rnum
    ; due BigInt: confronto con segno a 128 bit -> ecx = -1, 0, 1
    mov r8, [rbx + O_Y]
    mov r10, [rax + O_Y]
    xor ecx, ecx
    cmp r8, r10
    jl .lt
    jg .gt
    mov r8, [rbx + O_X]
    mov r10, [rax + O_X]
    cmp r8, r10
    jb .lt
    ja .gt
    jmp .cmpd
.lt:
    mov ecx, -1
    jmp .cmpd
.gt:
    mov ecx, 1
.cmpd:
    xor eax, eax
    cmp ebp, '<'
    jne .c1
    cmp ecx, 0
    setl al
.c1:
    cmp ebp, '>'
    jne .c2
    cmp ecx, 0
    setg al
.c2:
    cmp ebp, P_LE
    jne .c3
    cmp ecx, 0
    setle al
.c3:
    cmp ebp, P_GE
    jne .c4
    cmp ecx, 0
    setge al
.c4:
    mov ecx, eax
    jmp .bool
.rnum:
    mov rdi, r14
    mov rsi, r15
    call .tonum
    xor ecx, ecx
    cmp ebp, '<'
    jne .r1
    ucomisd xmm1, xmm0
    seta cl
.r1:
    cmp ebp, '>'
    jne .r2
    ucomisd xmm0, xmm1
    seta cl
.r2:
    cmp ebp, P_LE
    jne .r3
    ucomisd xmm1, xmm0
    setae cl
.r3:
    cmp ebp, P_GE
    jne .bool
    ucomisd xmm0, xmm1
    setae cl
.bool:
    mov rax, V_FALSE
    mov rdx, V_TRUE
    test ecx, ecx
    cmovnz rax, rdx
.ret:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.tonum:                         ; rdi = a, rsi = b -> xmm0, xmm1 (BigInt in double)
    push rsi
    push rdi
    call .one
    movsd [rsp], xmm0
    mov rdi, [rsp + 8]
    call .one
    movsd xmm1, xmm0
    movsd xmm0, [rsp]
    add rsp, 16
    ret
.one:
    push rdi
    call is_big
    pop rdi
    test rax, rax
    jz .o2
    mov rdi, rax
    jmp big_to_double
.o2:
    call to_number
    movq xmm0, rax
    ret

; big_unary: edi = operatore ('-' o '~'), rsi = valore BigInt -> rax
big_unary:
    mov rax, 0x0000FFFFFFFFFFFF
    and rsi, rax
    mov rax, [rsi + O_X]
    mov rdx, [rsi + O_Y]
    cmp edi, '~'
    je .not
    NEG128 rax, rdx
    jmp big_make
.not:
    not rax
    not rdx
    jmp big_make

; big_from_lit: rdi = stringa del letterale (senza la n) -> rax = valore BigInt
big_from_lit:
    mov rsi, rdi
    mov ecx, [rsi + JS_LEN]
    add rsi, JS_DATA
    call parse_big
    jc .bad
    jmp big_make
.bad:
    lea rdi, [m_syn]
    jmp throw_syntax_rt

; ---------------------------------------------------------------- nativi
; BigInt(valore)
nat_bigint:
    test r8d, r8d               ; con new: errore
    jz .ok
    lea rdi, [m_new]
    call throw_type
.ok:
    mov rdi, V_UNDEF
    test rdx, rdx
    jz .a
    mov rdi, [rsi]
.a:
    call to_big
    jmp big_make

; argomenti: bit, BigInt -> ecx = bit, r8:r9 = valore
asn_args:
    push rbx
    push r12
    mov rbx, rsi
    mov r12, rdx
    mov rdi, V_UNDEF
    test r12, r12
    jz .a
    mov rdi, [rbx]
.a:
    call to_number
    movq xmm0, rax
    cvttsd2si rax, xmm0
    push rax
    mov rdi, V_UNDEF
    cmp r12, 2
    jb .b
    mov rdi, [rbx + 8]
.b:
    call to_big
    mov r8, rax
    mov r9, rdx
    pop rcx
    pop r12
    pop rbx
    ret

; maschera i bit oltre ecx (0..127) in r8:r9
mask_bits:
    cmp ecx, 64
    jae .hi
    xor r9d, r9d
    test ecx, ecx
    jz .z
    mov rax, -1
    neg ecx
    add ecx, 64
    shr rax, cl
    and r8, rax
    ret
.z:
    xor r8d, r8d
    ret
.hi:
    sub ecx, 64
    jz .h0
    mov rax, -1
    neg ecx
    add ecx, 64
    shr rax, cl
    and r9, rax
    ret
.h0:
    xor r9d, r9d
    ret

nat_asuintn:
    call asn_args
    cmp rcx, 128
    jae .r
    test rcx, rcx
    js .r
    call mask_bits
.r:
    mov rax, r8
    mov rdx, r9
    jmp big_make

nat_asintn:
    call asn_args
    cmp rcx, 128
    jae .r
    test rcx, rcx
    js .r
    jz .zero
    push rcx
    call mask_bits
    pop rcx
    ; estende il segno dal bit ecx-1
    cmp ecx, 64
    ja .hi
    mov edx, 64
    sub edx, ecx
    xchg ecx, edx
    shl r8, cl
    sar r8, cl
    mov r9, r8
    sar r9, 63
    jmp .r
.hi:
    mov edx, 128
    sub edx, ecx
    mov ecx, edx
    shl r9, cl
    sar r9, cl
    jmp .r
.zero:
    xor r8d, r8d
    xor r9d, r9d
.r:
    mov rax, r8
    mov rdx, r9
    jmp big_make

; BigInt.prototype.toString(base)
nat_big_tostring:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov r12d, 10
    test rdx, rdx
    jz .b
    mov rdi, [rsi]
    mov rax, V_UNDEF
    cmp rdi, rax
    je .b
    call to_number
    movq xmm0, rax
    cvttsd2si r12, xmm0
    cmp r12d, 2
    jl .bad
    cmp r12d, 36
    jg .bad
.b:
    mov rdi, rbx
    call is_big
    test rax, rax
    jz .conv
    mov rdi, rax
    mov esi, r12d
    call big_to_str
    mov rcx, STR_TAG
    or rax, rcx
    add rsp, 8
    pop r12
    pop rbx
    ret
.bad:
    lea rdi, [m_radix]
    call throw_range
.conv:
    lea rdi, [m_conv]
    call throw_type
m_radix: db "toString() radix must be between 2 and 36", 0

nat_big_valueof:
    mov rax, rdi
    ret

; big_init: il costruttore BigInt e il suo prototipo
big_init:
    push rbx
    lea rdi, [c_bigint]
    call intern_c
    mov [str_bigint], rax
    mov rdi, [proto_object]
    call obj_new
    mov [proto_bigint], rax
    mov rdi, [global_obj]
    lea rsi, [c_BigInt]
    lea rdx, [nat_bigint]
    call def_native
    mov rbx, rax
    mov rdi, rbx
    mov rsi, [k_prototype]
    mov rdx, OBJ_TAG
    or rdx, [proto_bigint]
    call obj_put
    mov rdi, [proto_bigint]
    mov rsi, [k_constructor]
    mov rdx, OBJ_TAG
    or rdx, rbx
    call obj_put
    mov rdi, rbx
    lea rsi, [c_asIntN]
    lea rdx, [nat_asintn]
    call def_native
    mov rdi, rbx
    lea rsi, [c_asUintN]
    lea rdx, [nat_asuintn]
    call def_native
    mov rdi, [proto_bigint]
    lea rsi, [c_toString]
    lea rdx, [nat_big_tostring]
    call def_native
    mov rdi, [proto_bigint]
    lea rsi, [c_toLocale]
    lea rdx, [nat_big_tostring]
    call def_native
    mov rdi, [proto_bigint]
    lea rsi, [c_valueOf]
    lea rdx, [nat_big_valueof]
    call def_native
    pop rbx
    ret
