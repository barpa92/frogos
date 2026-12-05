; =============================================================================
;  Rospo - type.asm: i tipi del C e add_type (tipi delle espressioni)
; =============================================================================
bits 64
%include "rospo.inc"

extern new_cast

%macro TYPEDEF 5            ; nome, kind, size, align, unsigned
%1_s: dq %2, %3, %4, %5
      times (Y_SIZE_/8 - 4) dq 0
%endmacro

section .data
TYPEDEF tvoid, TY_VOID, 1, 1, 0
TYPEDEF tbool, TY_BOOL, 1, 1, 1
TYPEDEF tchar, TY_CHAR, 1, 1, 0
TYPEDEF tshort, TY_SHORT, 2, 2, 0
TYPEDEF tint, TY_INT, 4, 4, 0
TYPEDEF tlong, TY_LONG, 8, 8, 0
TYPEDEF tuchar, TY_CHAR, 1, 1, 1
TYPEDEF tushort, TY_SHORT, 2, 2, 1
TYPEDEF tuint, TY_INT, 4, 4, 1
TYPEDEF tulong, TY_LONG, 8, 8, 1
TYPEDEF tfloat, TY_FLOAT, 4, 4, 0
TYPEDEF tdouble, TY_DOUBLE, 8, 8, 0
TYPEDEF tldouble, TY_LDOUBLE, 16, 16, 0

global ty_void, ty_bool, ty_char, ty_short, ty_int, ty_long, ty_uchar, ty_ushort
global ty_uint, ty_ulong, ty_float, ty_double, ty_ldouble
ty_void:    dq tvoid_s
ty_bool:    dq tbool_s
ty_char:    dq tchar_s
ty_short:   dq tshort_s
ty_int:     dq tint_s
ty_long:    dq tlong_s
ty_uchar:   dq tuchar_s
ty_ushort:  dq tushort_s
ty_uint:    dq tuint_s
ty_ulong:   dq tulong_s
ty_float:   dq tfloat_s
ty_double:  dq tdouble_s
ty_ldouble: dq tldouble_s

section .text
global new_type, is_integer, is_flonum, is_numeric, is_compatible, copy_type
global pointer_to, func_type, array_of, vla_of, enum_type, struct_type, add_type
global get_common_type, is_scalar

; new_type(kind, size, align)
new_type:
    push rdi
    push rsi
    push rdx
    mov edi, Y_SIZE_
    call alloc
    pop rdx
    pop rsi
    pop rdi
    mov [rax+Y_KIND], rdi
    mov [rax+Y_SIZE], rsi
    mov [rax+Y_ALIGN], rdx
    ret

is_integer:
    mov rax, [rdi+Y_KIND]
    cmp rax, TY_ENUM
    je .y
    cmp rax, TY_BOOL
    jb .n
    cmp rax, TY_LONG
    ja .n
.y: mov eax, 1
    ret
.n: xor eax, eax
    ret
is_flonum:
    mov rax, [rdi+Y_KIND]
    cmp rax, TY_FLOAT
    jb .n
    cmp rax, TY_LDOUBLE
    ja .n
    mov eax, 1
    ret
.n: xor eax, eax
    ret
is_numeric:
    mov rax, [rdi+Y_KIND]
    cmp rax, TY_ENUM
    je .y
    cmp rax, TY_BOOL
    jb .n
    cmp rax, TY_LDOUBLE
    ja .n
.y: mov eax, 1
    ret
.n: xor eax, eax
    ret
; scalare: numero o puntatore
is_scalar:
    call is_numeric
    test eax, eax
    jnz .r
    cmp qword [rdi+Y_KIND], TY_PTR
    sete al
    movzx eax, al
.r: ret

; is_compatible(t1, t2)
is_compatible:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov r12, rsi
.top:
    cmp rbx, r12
    je .y
    mov rax, [rbx+Y_ORIGIN]
    test rax, rax
    jz .o1
    mov rbx, rax
    jmp .top
.o1:mov rax, [r12+Y_ORIGIN]
    test rax, rax
    jz .o2
    mov r12, rax
    jmp .top
.o2:mov rax, [rbx+Y_KIND]
    cmp rax, [r12+Y_KIND]
    jne .n
    cmp rax, TY_CHAR
    jb .n
    cmp rax, TY_LONG
    jbe .int
    cmp rax, TY_LDOUBLE
    jbe .y
    cmp rax, TY_PTR
    je .ptr
    cmp rax, TY_FUNC
    je .func
    cmp rax, TY_ARRAY
    je .arr
    jmp .n
.int:
    mov rax, [rbx+Y_UNS]
    cmp rax, [r12+Y_UNS]
    je .y
    jmp .n
.ptr:
    mov rbx, [rbx+Y_BASE]
    mov r12, [r12+Y_BASE]
    jmp .top
.arr:
    mov rdi, [rbx+Y_BASE]
    mov rsi, [r12+Y_BASE]
    call is_compatible
    test eax, eax
    jz .n
    mov rax, [rbx+Y_ALEN]
    cmp rax, [r12+Y_ALEN]
    je .y
    test rax, rax
    js .y
    cmp qword [r12+Y_ALEN], 0
    jl .y
    jmp .n
.func:
    mov rdi, [rbx+Y_RET]
    mov rsi, [r12+Y_RET]
    call is_compatible
    test eax, eax
    jz .n
    mov rax, [rbx+Y_VARIADIC]
    cmp rax, [r12+Y_VARIADIC]
    jne .n
    mov rbx, [rbx+Y_PARAMS]
    mov r12, [r12+Y_PARAMS]
.fl:test rbx, rbx
    jz .fe
    test r12, r12
    jz .n
    mov rdi, rbx
    mov rsi, r12
    call is_compatible
    test eax, eax
    jz .n
    mov rbx, [rbx+Y_NEXT]
    mov r12, [r12+Y_NEXT]
    jmp .fl
.fe:test r12, r12
    jnz .n
.y: mov eax, 1
    jmp .r
.n: xor eax, eax
.r: add rsp, 8
    pop r12
    pop rbx
    ret

copy_type:
    push rdi
    mov edi, Y_SIZE_
    call alloc
    pop rsi
    mov rdi, rax
    mov ecx, Y_SIZE_
    rep movsb
    sub rsi, Y_SIZE_
    mov [rax+Y_ORIGIN], rsi
    ret

pointer_to:
    push rdi
    mov edi, TY_PTR
    mov esi, 8
    mov edx, 8
    call new_type
    pop rdi
    mov [rax+Y_BASE], rdi
    mov qword [rax+Y_UNS], 1
    ret

func_type:
    push rdi
    mov edi, TY_FUNC
    mov esi, 1
    mov edx, 1
    call new_type
    pop rdi
    mov [rax+Y_RET], rdi
    ret

; array_of(base, len)
array_of:
    push rdi
    push rsi
    mov rdx, [rdi+Y_ALIGN]
    mov rax, [rdi+Y_SIZE]
    imul rax, rsi
    mov rsi, rax
    mov edi, TY_ARRAY
    call new_type
    pop rsi
    pop rdi
    mov [rax+Y_BASE], rdi
    mov [rax+Y_ALEN], rsi
    ret

; vla_of(base, expr)
vla_of:
    push rdi
    push rsi
    mov edi, TY_VLA
    mov esi, 8
    mov edx, 8
    call new_type
    pop rsi
    pop rdi
    mov [rax+Y_BASE], rdi
    mov [rax+Y_VLALEN], rsi
    ret

enum_type:
    mov edi, TY_ENUM
    mov esi, 4
    mov edx, 4
    jmp new_type
struct_type:
    mov edi, TY_STRUCT
    xor esi, esi
    mov edx, 1
    jmp new_type

; get_common_type(t1, t2)
get_common_type:
    mov rax, [rdi+Y_BASE]
    test rax, rax
    jz .nb
    mov rdi, rax
    jmp pointer_to
.nb:cmp qword [rdi+Y_KIND], TY_FUNC
    je pointer_to
    cmp qword [rsi+Y_KIND], TY_FUNC
    jne .nf
    mov rdi, rsi
    jmp pointer_to
.nf:mov rax, [ty_ldouble]
    cmp qword [rdi+Y_KIND], TY_LDOUBLE
    je .r
    cmp qword [rsi+Y_KIND], TY_LDOUBLE
    je .r
    mov rax, [ty_double]
    cmp qword [rdi+Y_KIND], TY_DOUBLE
    je .r
    cmp qword [rsi+Y_KIND], TY_DOUBLE
    je .r
    mov rax, [ty_float]
    cmp qword [rdi+Y_KIND], TY_FLOAT
    je .r
    cmp qword [rsi+Y_KIND], TY_FLOAT
    je .r
    cmp qword [rdi+Y_SIZE], 4
    jae .s1
    mov rdi, [ty_int]
.s1:cmp qword [rsi+Y_SIZE], 4
    jae .s2
    mov rsi, [ty_int]
.s2:mov rax, [rdi+Y_SIZE]
    cmp rax, [rsi+Y_SIZE]
    je .eq
    mov rax, rsi
    jb .r
    mov rax, rdi
    ret
.eq:mov rax, rsi
    cmp qword [rsi+Y_UNS], 0
    jne .r
    mov rax, rdi
.r: ret

; usual_arith_conv(node, off1, off2): converte i due figli al tipo comune
usual_arith_conv:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 8
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rdi, [rbx+r12]
    mov rdi, [rdi+N_TY]
    mov rsi, [rbx+r13]
    mov rsi, [rsi+N_TY]
    call get_common_type
    mov r14, rax
    mov rdi, [rbx+r12]
    mov rsi, r14
    call new_cast
    mov [rbx+r12], rax
    mov rdi, [rbx+r13]
    mov rsi, r14
    call new_cast
    mov [rbx+r13], rax
    add rsp, 8
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; add_type(node)
FN add_type, 0
    mov rbx, rdi
    test rbx, rbx
    jz .r
    cmp qword [rbx+N_TY], 0
    jne .r
    mov rdi, [rbx+N_LHS]
    call add_type
    mov rdi, [rbx+N_RHS]
    call add_type
    mov rdi, [rbx+N_COND]
    call add_type
    mov rdi, [rbx+N_THEN]
    call add_type
    mov rdi, [rbx+N_ELS]
    call add_type
    mov rdi, [rbx+N_INIT]
    call add_type
    mov rdi, [rbx+N_INC]
    call add_type
    mov r12, [rbx+N_BODY]
.b: test r12, r12
    jz .bd
    mov rdi, r12
    call add_type
    mov r12, [r12+N_NEXT]
    jmp .b
.bd:mov r12, [rbx+N_ARGS]
.a: test r12, r12
    jz .ad
    mov rdi, r12
    call add_type
    mov r12, [r12+N_NEXT]
    jmp .a
.ad:mov rax, [rbx+N_KIND]
    cmp rax, ND_NUM
    je .num
    cmp rax, ND_ADD
    je .arith
    cmp rax, ND_SUB
    je .arith
    cmp rax, ND_MUL
    je .arith
    cmp rax, ND_DIV
    je .arith
    cmp rax, ND_MOD
    je .arith
    cmp rax, ND_BITAND
    je .arith
    cmp rax, ND_BITOR
    je .arith
    cmp rax, ND_BITXOR
    je .arith
    cmp rax, ND_NEG
    je .neg
    cmp rax, ND_ASSIGN
    je .assign
    cmp rax, ND_EQ
    jb .n1
    cmp rax, ND_LE
    jbe .cmp
.n1:cmp rax, ND_FUNCALL
    je .call
    cmp rax, ND_NOT
    je .int
    cmp rax, ND_LOGOR
    je .int
    cmp rax, ND_LOGAND
    je .int
    cmp rax, ND_BITNOT
    je .lhs
    cmp rax, ND_SHL
    je .shift
    cmp rax, ND_SHR
    je .shift
    cmp rax, ND_VAR
    je .var
    cmp rax, ND_VLA_PTR
    je .var
    cmp rax, ND_COND
    je .cond
    cmp rax, ND_COMMA
    je .comma
    cmp rax, ND_MEMBER
    je .member
    cmp rax, ND_ADDR
    je .addr
    cmp rax, ND_DEREF
    je .deref
    cmp rax, ND_STMT_EXPR
    je .stmtexpr
    cmp rax, ND_LABEL_VAL
    je .voidp
    cmp rax, ND_CAS
    je .cas
    cmp rax, ND_EXCH
    je .exch
    cmp rax, ND_FETCHOP
    je .exch
    jmp .r
.num:
    mov rax, [ty_int]
    jmp .set
.arith:
    mov rdi, rbx
    mov esi, N_LHS
    mov edx, N_RHS
    call usual_arith_conv
.lhs:
    mov rax, [rbx+N_LHS]
    mov rax, [rax+N_TY]
    jmp .set
.shift:
    ; promozione intera del sinistro
    mov rax, [rbx+N_LHS]
    mov rax, [rax+N_TY]
    cmp qword [rax+Y_SIZE], 4
    jae .lhs
    mov rdi, [rbx+N_LHS]
    mov rsi, [ty_int]
    call new_cast
    mov [rbx+N_LHS], rax
    jmp .lhs
.neg:
    mov rdi, [ty_int]
    mov rsi, [rbx+N_LHS]
    mov rsi, [rsi+N_TY]
    call get_common_type
    mov r12, rax
    mov rdi, [rbx+N_LHS]
    mov rsi, rax
    call new_cast
    mov [rbx+N_LHS], rax
    mov rax, r12
    jmp .set
.assign:
    mov rax, [rbx+N_LHS]
    mov rax, [rax+N_TY]
    cmp qword [rax+Y_KIND], TY_ARRAY
    je .notlv
    cmp qword [rax+Y_KIND], TY_STRUCT
    je .lhs
    cmp qword [rax+Y_KIND], TY_UNION
    je .lhs
    mov rdi, [rbx+N_RHS]
    mov rsi, rax
    call new_cast
    mov [rbx+N_RHS], rax
    jmp .lhs
.notlv:
    mov rdi, [rbx+N_LHS]
    mov rdi, [rdi+N_TOK]
    LSTR rsi, "non e' un lvalue"
    call error_tok
.cmp:
    mov rdi, rbx
    mov esi, N_LHS
    mov edx, N_RHS
    call usual_arith_conv
.int:
    mov rax, [ty_int]
    jmp .set
.call:
    mov rax, [rbx+N_FUNCTY]
    mov rax, [rax+Y_RET]
    jmp .set
.var:
    mov rax, [rbx+N_VAR]
    mov rax, [rax+O_TY]
    jmp .set
.cond:
    mov rax, [rbx+N_THEN]
    mov rax, [rax+N_TY]
    mov rcx, [rbx+N_ELS]
    mov rcx, [rcx+N_TY]
    cmp qword [rax+Y_KIND], TY_VOID
    je .void
    cmp qword [rcx+Y_KIND], TY_VOID
    je .void
    ; struct/union: niente conversioni
    cmp qword [rax+Y_KIND], TY_STRUCT
    je .cstr
    cmp qword [rax+Y_KIND], TY_UNION
    je .cstr
    ; puntatore e 0 (o void*): il tipo del puntatore
    cmp qword [rax+Y_KIND], TY_PTR
    jne .c2
    cmp qword [rcx+Y_KIND], TY_PTR
    je .cpp
    jmp .cthen
.c2:cmp qword [rcx+Y_KIND], TY_PTR
    jne .c3
    cmp qword [rax+Y_KIND], TY_ARRAY
    je .c3
    cmp qword [rax+Y_KIND], TY_FUNC
    je .c3
    mov rax, rcx
    jmp .cels
.cpp:
    ; due puntatori: se uno e' void* vince l'altro? gcc da' void*
    mov rdx, [rax+Y_BASE]
    cmp qword [rdx+Y_KIND], TY_VOID
    je .cthen
    mov rdx, [rcx+Y_BASE]
    cmp qword [rdx+Y_KIND], TY_VOID
    je .cels
    jmp .cthen
.c3:mov rdi, rbx
    mov esi, N_THEN
    mov edx, N_ELS
    call usual_arith_conv
.cthen:
    mov rax, [rbx+N_THEN]
    mov rax, [rax+N_TY]
    cmp qword [rax+Y_KIND], TY_ARRAY
    jne .set
    mov rdi, [rax+Y_BASE]
    call pointer_to
    jmp .set
.cels:
    mov rax, [rbx+N_ELS]
    mov rax, [rax+N_TY]
    jmp .set
.cstr:
    jmp .cthen
.void:
    mov rax, [ty_void]
    jmp .set
.comma:
    mov rax, [rbx+N_RHS]
    mov rax, [rax+N_TY]
    jmp .set
.member:
    mov rax, [rbx+N_MEMBER]
    mov rax, [rax+M_TY]
    jmp .set
.addr:
    mov rax, [rbx+N_LHS]
    mov rdi, [rax+N_TY]
    cmp qword [rdi+Y_KIND], TY_ARRAY
    jne .addr2
    mov rdi, [rdi+Y_BASE]
.addr2:
    call pointer_to
    jmp .set
.deref:
    mov rax, [rbx+N_LHS]
    mov rax, [rax+N_TY]
    mov rax, [rax+Y_BASE]
    test rax, rax
    jz .baddr
    cmp qword [rax+Y_KIND], TY_VOID
    je .voidd
    jmp .set
.baddr:
    mov rdi, [rbx+N_TOK]
    LSTR rsi, "dereferenziazione di un non-puntatore"
    call error_tok
.voidd:
    mov rdi, [rbx+N_TOK]
    LSTR rsi, "dereferenziazione di un puntatore a void"
    call error_tok
.stmtexpr:
    mov rax, [rbx+N_BODY]
    test rax, rax
    jz .void
.se:mov rcx, [rax+N_NEXT]
    test rcx, rcx
    jz .se2
    mov rax, rcx
    jmp .se
.se2:
    cmp qword [rax+N_KIND], ND_EXPR_STMT
    jne .void
    mov rax, [rax+N_LHS]
    mov rax, [rax+N_TY]
    jmp .set
.voidp:
    mov rdi, [ty_void]
    call pointer_to
    jmp .set
.cas:
    mov rax, [ty_bool]
    jmp .set
.exch:
    mov rax, [rbx+N_LHS]
    mov rax, [rax+N_TY]
    mov rax, [rax+Y_BASE]
    test rax, rax
    jz .baddr
.set:
    mov [rbx+N_TY], rax
.r: RET_
