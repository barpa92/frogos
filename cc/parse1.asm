; =============================================================================
;  Rospo - parse1.asm: il parser, parte 1. Nodi, visibilita' dei nomi,
;  specificatori di tipo, dichiaratori, struct/union/enum, attributi.
; =============================================================================
bits 64
%include "rospo.inc"
%include "parse.inc"

section .data
global scope
scope_root: times SC_SIZE db 0
scope:      dq scope_root

section .bss
global locals, globals, current_fn, cur_attr_align, cur_attr_packed, cur_attr_weak
global cur_attr_alias, cur_attr_section, cur_attr_ctor, cur_attr_dtor, cur_attr_asm
global pack_val, brk_label, cont_label, current_switch, gotos, labels, builtin_alloca
locals:         resq 1
globals:        resq 1
current_fn:     resq 1
cur_attr_align: resq 1
cur_attr_packed: resq 1
cur_attr_weak:  resq 1
cur_attr_alias: resq 1
cur_attr_section: resq 1
cur_attr_ctor:  resq 1
cur_attr_dtor:  resq 1
cur_attr_asm:   resq 1
pack_val:       resq 1
pack_stack:     resq 64
pack_sp:        resq 1
brk_label:      resq 1
cont_label:     resq 1
current_switch: resq 1
gotos:          resq 1
labels:         resq 1
builtin_alloca: resq 1
uniq_id:        resq 1
tnmap:          resq 3

section .text
global new_node, new_binary, new_unary, new_num, new_long, new_ulong, new_var_node
global new_vla_ptr, new_cast, new_lvar, new_gvar, new_anon_gvar, new_unique_name
global new_string_literal, get_ident, find_var, find_tag, find_typedef, push_scope
global enter_scope, leave_scope, align_to

align_to:                       ; (n, a) -> (n + a - 1) / a * a
    mov rax, rdi
    test rsi, rsi
    jz .r
    add rax, rsi
    dec rax
    cqo
    idiv rsi
    imul rax, rsi
.r: ret

new_node:                       ; (kind, tok)
    push rdi
    push rsi
    mov edi, N_SIZE
    call alloc
    pop rsi
    pop rdi
    mov [rax+N_KIND], rdi
    mov [rax+N_TOK], rsi
    ret
new_binary:                     ; (kind, lhs, rhs, tok)
    push rsi
    push rdx
    mov rsi, rcx
    call new_node
    pop rdx
    pop rsi
    mov [rax+N_LHS], rsi
    mov [rax+N_RHS], rdx
    ret
new_unary:                      ; (kind, expr, tok)
    push rsi
    mov rsi, rdx
    call new_node
    pop rsi
    mov [rax+N_LHS], rsi
    ret
new_num:                        ; (val, tok)
    push rdi
    mov edi, ND_NUM
    call new_node
    pop rdi
    mov [rax+N_VAL], rdi
    ret
new_long:
    call new_num
    mov rcx, [ty_long]
    mov [rax+N_TY], rcx
    ret
new_ulong:
    call new_num
    mov rcx, [ty_ulong]
    mov [rax+N_TY], rcx
    ret
new_var_node:                   ; (var, tok)
    push rdi
    mov edi, ND_VAR
    call new_node
    pop rdi
    mov [rax+N_VAR], rdi
    ret
new_vla_ptr:
    push rdi
    mov edi, ND_VLA_PTR
    call new_node
    pop rdi
    mov [rax+N_VAR], rdi
    ret
new_cast:                       ; (expr, ty)
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    call add_type
    mov edi, N_SIZE
    call alloc
    mov r13, rax
    mov qword [r13+N_KIND], ND_CAST
    mov rax, [rbx+N_TOK]
    mov [r13+N_TOK], rax
    mov [r13+N_LHS], rbx
    mov rdi, r12
    call copy_type
    mov [r13+N_TY], rax
    mov rax, r13
    pop r13
    pop r12
    pop rbx
    ret

enter_scope:
    mov edi, SC_SIZE
    call alloc
    mov rcx, [scope]
    mov [rax+SC_NEXT], rcx
    mov [scope], rax
    ret
leave_scope:
    mov rax, [scope]
    mov rax, [rax+SC_NEXT]
    mov [scope], rax
    ret

; find_var(tok) -> VarScope o 0
find_var:
    push rbx
    push r12
    sub rsp, 8
    mov r12, rdi
    mov rbx, [scope]
.l: test rbx, rbx
    jz .n
    lea rdi, [rbx+SC_VARS]
    mov rsi, [r12+T_LOC]
    mov rdx, [r12+T_LEN]
    call hm_get2
    test rax, rax
    jnz .r
    mov rbx, [rbx+SC_NEXT]
    jmp .l
.n: xor eax, eax
.r: add rsp, 8
    pop r12
    pop rbx
    ret
find_tag:
    push rbx
    push r12
    sub rsp, 8
    mov r12, rdi
    mov rbx, [scope]
.l: test rbx, rbx
    jz .n
    lea rdi, [rbx+SC_TAGS]
    mov rsi, [r12+T_LOC]
    mov rdx, [r12+T_LEN]
    call hm_get2
    test rax, rax
    jnz .r
    mov rbx, [rbx+SC_NEXT]
    jmp .l
.n: xor eax, eax
.r: add rsp, 8
    pop r12
    pop rbx
    ret

; push_scope(nome) -> VarScope nuovo
push_scope:
    push rdi
    mov edi, VS_SIZE
    call alloc
    pop rsi
    push rax
    mov rdi, [scope]
    add rdi, SC_VARS
    mov rdx, rax
    call hm_put
    pop rax
    ret

new_var:                        ; (nome, tipo)
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov r12, rsi
    mov edi, O_SIZE
    call alloc
    mov [rax+O_NAME], rbx
    mov [rax+O_TY], r12
    mov rcx, [r12+Y_ALIGN]
    mov [rax+O_ALIGN], rcx
    mov r12, rax
    mov rdi, rbx
    call push_scope
    mov [rax+VS_VAR], r12
    mov rax, r12
    add rsp, 8
    pop r12
    pop rbx
    ret
new_lvar:
    call new_var
    mov qword [rax+O_LOCAL], 1
    mov rcx, [locals]
    mov [rax+O_NEXT], rcx
    mov [locals], rax
    ret
new_gvar:
    call new_var
    mov rcx, [globals]
    mov [rax+O_NEXT], rcx
    mov [globals], rax
    mov qword [rax+O_STATIC], 1
    mov qword [rax+O_ISDEF], 1
    ret
new_unique_name:
    LSTR rdi, "L.%d"
    mov rsi, [uniq_id]
    inc qword [uniq_id]
    jmp format
new_anon_gvar:
    push rdi
    call new_unique_name
    mov rdi, rax
    pop rsi
    jmp new_gvar
new_string_literal:             ; (dati, tipo)
    push rdi
    mov rdi, rsi
    call new_anon_gvar
    pop rdi
    mov [rax+O_INIT], rdi
    ret
get_ident:
    cmp qword [rdi+T_KIND], TK_IDENT
    jne .e
    mov rsi, [rdi+T_LEN]
    mov rdi, [rdi+T_LOC]
    jmp strndup_
.e: LSTR rsi, "atteso un identificatore"
    call error_tok
find_typedef:
    cmp qword [rdi+T_KIND], TK_IDENT
    jne .n
    call find_var
    test rax, rax
    jz .r
    mov rax, [rax+VS_TYPEDEF]
.r: ret
.n: xor eax, eax
    ret
push_tag_scope:                 ; (tok, ty)
    mov rcx, rsi
    mov rsi, [rdi+T_LOC]
    mov rdx, [rdi+T_LEN]
    mov rdi, [scope]
    add rdi, SC_TAGS
    jmp hm_put2

; ---------------------------------------------------------------------------
; attributi: __attribute__((...)) e asm("nome"); le informazioni restano in
; cur_attr_* finche' qualcuno le usa
global skip_attrs
FN skip_attrs, 2
    mov rbx, rdi
.top:
    JEQ rbx, "__attribute__", .attr
    JEQ rbx, "_Alignas", .alignas
    JEQ rbx, "asm", .asm
    mov rax, rbx
    RET_
.asm:
    mov rbx, [rbx+T_NEXT]
    JNE_ rbx, "(", .top
    mov rbx, [rbx+T_NEXT]
    cmp qword [rbx+T_KIND], TK_STR
    jne .skipp
    mov rax, [rbx+T_STR]
    mov [cur_attr_asm], rax
.skipp:
    ; fino alla ) corrispondente
    mov r12d, 1
.sp:EQ rbx, "("
    add r12, rax
    EQ rbx, ")"
    sub r12, rax
    mov rbx, [rbx+T_NEXT]
    test r12, r12
    jnz .sp
    jmp .top
.alignas:
    ; _Alignas dopo il dichiaratore (raro): lo tratta come aligned
    SKIPT [rbx+T_NEXT], "("
    mov rbx, rax
    mov rdi, rbx
    call is_typename
    test eax, eax
    jz .al2
    lea rdi, LA(1)
    mov rsi, rbx
    call typename_
    mov rax, [rax+Y_ALIGN]
    jmp .al3
.al2:
    lea rdi, LA(1)
    mov rsi, rbx
    call const_expr
.al3:
    cmp rax, [cur_attr_align]
    jbe .al4
    mov [cur_attr_align], rax
.al4:
    SKIPT LV(1), ")"
    mov rbx, rax
    jmp .top
.attr:
    SKIPT [rbx+T_NEXT], "("
    SKIPT rax, "("
    mov rbx, rax
.al:JEQ rbx, ")", .ae
    JNE_ rbx, ",", .an
    mov rbx, [rbx+T_NEXT]
    jmp .al
.an:
    ; nome dell'attributo, con o senza __ intorno
    mov r12, rbx
    mov rbx, [rbx+T_NEXT]
    mov rdi, r12
    LSTR rsi, "packed"
    call attr_is
    jz .a1
    mov qword [cur_attr_packed], 1
    jmp .args
.a1:mov rdi, r12
    LSTR rsi, "aligned"
    call attr_is
    jz .a2
    JEQ rbx, "(", .a1v
    mov qword [cur_attr_align], 16
    jmp .al
.a1v:
    lea rdi, LA(1)
    mov rsi, [rbx+T_NEXT]
    call const_expr
    cmp rax, [cur_attr_align]
    jbe .a1w
    mov [cur_attr_align], rax
.a1w:
    SKIPT LV(1), ")"
    mov rbx, rax
    jmp .al
.a2:mov rdi, r12
    LSTR rsi, "weak"
    call attr_is
    jz .a3
    mov qword [cur_attr_weak], 1
    jmp .args
.a3:mov rdi, r12
    LSTR rsi, "alias"
    call attr_is
    jz .a4
    mov rax, [rbx+T_NEXT]
    cmp qword [rax+T_KIND], TK_STR
    jne .args
    mov rax, [rax+T_STR]
    mov [cur_attr_alias], rax
    jmp .args
.a4:mov rdi, r12
    LSTR rsi, "section"
    call attr_is
    jz .a5
    mov rax, [rbx+T_NEXT]
    cmp qword [rax+T_KIND], TK_STR
    jne .args
    mov rax, [rax+T_STR]
    mov [cur_attr_section], rax
    jmp .args
.a5:mov rdi, r12
    LSTR rsi, "constructor"
    call attr_is
    jz .a6
    mov qword [cur_attr_ctor], 1
    jmp .args
.a6:mov rdi, r12
    LSTR rsi, "destructor"
    call attr_is
    jz .a7
    mov qword [cur_attr_dtor], 1
    jmp .args
.a7:mov rdi, r12
    LSTR rsi, "vector_size"
    call attr_is
    jz .args
    ERRT r12, "i tipi vettoriali (vector_size) non sono supportati"
.args:
    ; salta gli eventuali argomenti
    JNE_ rbx, "(", .al
    mov r12d, 0
.ag:EQ rbx, "("
    add r12, rax
    EQ rbx, ")"
    sub r12, rax
    mov rbx, [rbx+T_NEXT]
    test r12, r12
    jnz .ag
    jmp .al
.ae:SKIPT [rbx+T_NEXT], ")"
    mov rbx, rax
    jmp .top

; attr_is(tok, nome): ZF=0 se il token e' nome o __nome__
attr_is:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov r12, rsi
    call equal
    test eax, eax
    jnz .r
    mov rdi, [rbx+T_LOC]
    mov rsi, [rbx+T_LEN]
    cmp rsi, 4
    jbe .n
    cmp word [rdi], '__'
    jne .n
    cmp word [rdi+rsi-2], '__'
    jne .n
    add rdi, 2
    sub rsi, 4
    mov rdx, rsi
    mov rsi, rdi
    mov rdi, r12
    call strneq_c
    jmp .r
.n: xor eax, eax
.r: add rsp, 8
    pop r12
    pop rbx
    test eax, eax
    ret
extern strneq_c

reset_attrs:
    xor eax, eax
    mov [cur_attr_align], rax
    mov [cur_attr_packed], rax
    mov [cur_attr_weak], rax
    mov [cur_attr_alias], rax
    mov [cur_attr_section], rax
    mov [cur_attr_ctor], rax
    mov [cur_attr_dtor], rax
    mov [cur_attr_asm], rax
    ret
global reset_attrs

; ---------------------------------------------------------------------------
; is_typename(tok)
section .rodata
tn_list:
    db "void",0,"_Bool",0,"char",0,"short",0,"int",0,"long",0,"struct",0,"union",0
    db "typedef",0,"enum",0,"static",0,"extern",0,"_Alignas",0,"signed",0,"unsigned",0
    db "const",0,"volatile",0,"auto",0,"register",0,"restrict",0,"__restrict",0
    db "__restrict__",0,"_Noreturn",0,"float",0,"double",0,"typeof",0,"inline",0
    db "_Thread_local",0,"__thread",0,"_Atomic",0,"__attribute__",0,"_Complex",0
    db "__int128",0,"__auto_type",0,"__builtin_va_list",0
    db 0
section .text
global is_typename
is_typename:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    cmp qword [tnmap+HM_BUCKETS], 0
    jne .ok
    lea r12, [tn_list]
.l: cmp byte [r12], 0
    je .ok
    lea rdi, [tnmap]
    mov rsi, r12
    mov edx, 1
    call hm_put
    mov rdi, r12
    call strlen_
    lea r12, [r12+rax+1]
    jmp .l
.ok:lea rdi, [tnmap]
    mov rsi, [rbx+T_LOC]
    mov rdx, [rbx+T_LEN]
    call hm_get2
    test rax, rax
    jnz .y
    mov rdi, rbx
    call find_typedef
    test rax, rax
    jz .n
.y: mov eax, 1
.n: add rsp, 8
    pop r12
    pop rbx
    ret

; ---------------------------------------------------------------------------
; declspec(&rest, tok, attr) -> tipo
K_VOID      equ 1 << 0
K_BOOL      equ 1 << 2
K_CHAR      equ 1 << 4
K_SHORT     equ 1 << 6
K_INT       equ 1 << 8
K_LONG      equ 1 << 10
K_FLOAT     equ 1 << 12
K_DOUBLE    equ 1 << 14
K_OTHER     equ 1 << 16
K_SIGNED    equ 1 << 17
K_UNSIGNED  equ 1 << 18

section .data
ds_table:
    dq K_VOID, ty_void
    dq K_BOOL, ty_bool
    dq K_CHAR, ty_char
    dq K_SIGNED+K_CHAR, ty_char
    dq K_UNSIGNED+K_CHAR, ty_uchar
    dq K_SHORT, ty_short
    dq K_SHORT+K_INT, ty_short
    dq K_SIGNED+K_SHORT, ty_short
    dq K_SIGNED+K_SHORT+K_INT, ty_short
    dq K_UNSIGNED+K_SHORT, ty_ushort
    dq K_UNSIGNED+K_SHORT+K_INT, ty_ushort
    dq K_INT, ty_int
    dq K_SIGNED, ty_int
    dq K_SIGNED+K_INT, ty_int
    dq K_UNSIGNED, ty_uint
    dq K_UNSIGNED+K_INT, ty_uint
    dq K_LONG, ty_long
    dq K_LONG+K_INT, ty_long
    dq K_LONG+K_LONG, ty_long
    dq K_LONG+K_LONG+K_INT, ty_long
    dq K_SIGNED+K_LONG, ty_long
    dq K_SIGNED+K_LONG+K_INT, ty_long
    dq K_SIGNED+K_LONG+K_LONG, ty_long
    dq K_SIGNED+K_LONG+K_LONG+K_INT, ty_long
    dq K_UNSIGNED+K_LONG, ty_ulong
    dq K_UNSIGNED+K_LONG+K_INT, ty_ulong
    dq K_UNSIGNED+K_LONG+K_LONG, ty_ulong
    dq K_UNSIGNED+K_LONG+K_LONG+K_INT, ty_ulong
    dq K_FLOAT, ty_float
    dq K_DOUBLE, ty_double
    dq K_LONG+K_DOUBLE, ty_ldouble
    dq 0, 0
section .bss
va_list_ty: resq 1
section .text

global declspec, va_list_type
; il tipo __builtin_va_list: struct { unsigned gp, fp; void *ov, *reg; } [1]
va_list_type:
    mov rax, [va_list_ty]
    test rax, rax
    jnz .r
    mov edi, TY_STRUCT
    mov esi, 24
    mov edx, 8
    call new_type
    mov rdi, rax
    mov esi, 1
    call array_of
    mov [va_list_ty], rax
.r: ret

FN declspec, 4
    mov LV(1), rdi              ; rest
    mov rbx, rsi                ; tok
    mov r15, rdx                ; attr
    test r15, r15
    jz .nra
    call reset_attrs
.nra:
    mov r12, [ty_int]           ; ty
    xor r13d, r13d              ; counter
    xor r14d, r14d              ; atomic
.loop:
    mov rdi, rbx
    call is_typename
    test eax, eax
    jz .done
    JEQ rbx, "typedef", .sc
    JEQ rbx, "static", .sc
    JEQ rbx, "extern", .sc
    JEQ rbx, "inline", .sc
    JEQ rbx, "_Thread_local", .sc
    JEQ rbx, "__thread", .sc
    JEQ rbx, "const", .ign
    JEQ rbx, "volatile", .ign
    JEQ rbx, "auto", .ign
    JEQ rbx, "register", .ign
    JEQ rbx, "restrict", .ign
    JEQ rbx, "__restrict", .ign
    JEQ rbx, "__restrict__", .ign
    JEQ rbx, "_Noreturn", .ign
    JEQ rbx, "__attribute__", .attr
    JEQ rbx, "_Atomic", .atomic
    JEQ rbx, "_Alignas", .alignas
    JEQ rbx, "_Complex", .complex
    JEQ rbx, "__int128", .i128
    JEQ rbx, "__auto_type", .autot
    JEQ rbx, "__builtin_va_list", .valist
    mov rdi, rbx
    call find_typedef
    mov LV(2), rax
    JEQ rbx, "struct", .user
    JEQ rbx, "union", .user
    JEQ rbx, "enum", .user
    JEQ rbx, "typeof", .user
    cmp LV(2), 0
    jne .user
    JNE_ rbx, "void", .b1
    add r13, K_VOID
    jmp .bt
.b1:JNE_ rbx, "_Bool", .b2
    add r13, K_BOOL
    jmp .bt
.b2:JNE_ rbx, "char", .b3
    add r13, K_CHAR
    jmp .bt
.b3:JNE_ rbx, "short", .b4
    add r13, K_SHORT
    jmp .bt
.b4:JNE_ rbx, "int", .b5
    add r13, K_INT
    jmp .bt
.b5:JNE_ rbx, "long", .b6
    add r13, K_LONG
    jmp .bt
.b6:JNE_ rbx, "float", .b7
    add r13, K_FLOAT
    jmp .bt
.b7:JNE_ rbx, "double", .b8
    add r13, K_DOUBLE
    jmp .bt
.b8:JNE_ rbx, "signed", .b9
    or r13, K_SIGNED
    jmp .bt
.b9:JNE_ rbx, "unsigned", .b10
    or r13, K_UNSIGNED
    jmp .bt
.b10:
    ERRT rbx, "tipo non valido"
.bt:
    lea rax, [ds_table]
.bl:mov rcx, [rax]
    test rcx, rcx
    jz .bad
    cmp rcx, r13
    je .bf
    add rax, 16
    jmp .bl
.bf:mov rax, [rax+8]
    mov r12, [rax]
    mov rbx, [rbx+T_NEXT]
    jmp .loop
.bad:
    ERRT rbx, "combinazione di tipi non valida"
.sc:
    test r15, r15
    jnz .sc1
    ERRT rbx, "classe di memoria non permessa qui"
.sc1:
    JNE_ rbx, "typedef", .sc2
    mov qword [r15+VA_TYPEDEF], 1
    jmp .scn
.sc2:
    JNE_ rbx, "static", .sc3
    mov qword [r15+VA_STATIC], 1
    jmp .scn
.sc3:
    JNE_ rbx, "extern", .sc4
    mov qword [r15+VA_EXTERN], 1
    jmp .scn
.sc4:
    JNE_ rbx, "inline", .sc5
    mov qword [r15+VA_INLINE], 1
    jmp .scn
.sc5:
    mov qword [r15+VA_TLS], 1
.scn:
    mov rbx, [rbx+T_NEXT]
    jmp .loop
.ign:
    mov rbx, [rbx+T_NEXT]
    jmp .loop
.attr:
    mov rdi, rbx
    call skip_attrs
    mov rbx, rax
    test r15, r15
    jz .loop
    mov rax, [cur_attr_align]
    test rax, rax
    jz .loop
    cmp rax, [r15+VA_ALIGN]
    jbe .loop
    mov [r15+VA_ALIGN], rax
    jmp .loop
.atomic:
    mov rbx, [rbx+T_NEXT]
    JNE_ rbx, "(", .at2
    lea rdi, LA(3)
    mov rsi, [rbx+T_NEXT]
    call typename_
    mov r12, rax
    add r13, K_OTHER
    SKIPT LV(3), ")"
    mov rbx, rax
.at2:
    mov r14d, 1
    jmp .loop
.alignas:
    SKIPT [rbx+T_NEXT], "("
    mov rbx, rax
    mov rdi, rbx
    call is_typename
    test eax, eax
    jz .al2
    lea rdi, LA(3)
    mov rsi, rbx
    call typename_
    mov rax, [rax+Y_ALIGN]
    jmp .al3
.al2:
    lea rdi, LA(3)
    mov rsi, rbx
    call const_expr
.al3:
    test r15, r15
    jz .al4
    cmp rax, [r15+VA_ALIGN]
    jbe .al4
    mov [r15+VA_ALIGN], rax
.al4:
    SKIPT LV(3), ")"
    mov rbx, rax
    jmp .loop
.complex:
    ERRT rbx, "_Complex non e' supportato"
.i128:
    ERRT rbx, "__int128 non e' supportato"
.autot:
    ; __auto_type: il tipo lo decide l'inizializzatore (vedi declaration)
    test r13, r13
    jnz .done
    xor r12d, r12d
    add r13, K_OTHER
    mov rbx, [rbx+T_NEXT]
    jmp .loop
.valist:
    test r13, r13
    jnz .done
    call va_list_type
    mov r12, rax
    add r13, K_OTHER
    mov rbx, [rbx+T_NEXT]
    jmp .loop
.user:
    test r13, r13
    jnz .done
    JNE_ rbx, "struct", .u2
    lea rdi, LA(3)
    mov rsi, [rbx+T_NEXT]
    call struct_decl
    jmp .ud
.u2:JNE_ rbx, "union", .u3
    lea rdi, LA(3)
    mov rsi, [rbx+T_NEXT]
    call union_decl
    jmp .ud
.u3:JNE_ rbx, "enum", .u4
    lea rdi, LA(3)
    mov rsi, [rbx+T_NEXT]
    call enum_specifier
    jmp .ud
.u4:JNE_ rbx, "typeof", .u5
    lea rdi, LA(3)
    mov rsi, [rbx+T_NEXT]
    call typeof_specifier
    jmp .ud
.u5:mov rax, LV(2)
    mov rcx, [rbx+T_NEXT]
    mov LV(3), rcx
.ud:mov r12, rax
    mov rbx, LV(3)
    add r13, K_OTHER
    jmp .loop
.done:
    test r14, r14
    jz .na
    mov rdi, r12
    call copy_type
    mov qword [rax+Y_ATOMIC], 1
    mov r12, rax
.na:mov rax, LV(1)
    mov [rax], rbx
    mov rax, r12
    RET_

; ---------------------------------------------------------------------------
; func_params(&rest, tok, ret_ty) -> tipo funzione
FN func_params, 4
    mov LV(1), rdi
    mov rbx, rsi
    mov r15, rdx
    JNE_ rbx, "void", .nv
    JNE_ [rbx+T_NEXT], ")", .nv
    mov rax, [rbx+T_NEXT]
    mov rax, [rax+T_NEXT]
    mov rcx, LV(1)
    mov [rcx], rax
    mov rdi, r15
    call func_type
    RET_
.nv:
    mov LV(2), 0                ; testa della lista (Y_NEXT)
    lea r12, LA(2)
    sub r12, Y_NEXT             ; cur
    xor r14d, r14d              ; variadica
.l: JEQ rbx, ")", .ld
    lea rax, LA(2)
    sub rax, Y_NEXT
    cmp r12, rax
    je .f
    SKIPT rbx, ","
    mov rbx, rax
.f: JNE_ rbx, "...", .np
    mov r14d, 1
    SKIPT [rbx+T_NEXT], ")"
    mov rbx, [rbx+T_NEXT]
    jmp .ld
.np:lea rdi, LA(3)
    mov rsi, rbx
    xor edx, edx
    call declspec
    lea rdi, LA(3)
    mov rsi, LV(3)
    mov rdx, rax
    call declarator
    mov rbx, LV(3)
    mov r13, rax
    mov rdi, rbx
    call skip_attrs
    mov rbx, rax
    mov rax, [r13+Y_KIND]
    cmp rax, TY_ARRAY
    je .arr
    cmp rax, TY_VLA
    je .arr
    cmp rax, TY_FUNC
    jne .cp
    mov rdi, r13
    call pointer_to
    jmp .fix
.arr:
    mov rdi, [r13+Y_BASE]
    call pointer_to
.fix:
    mov rcx, [r13+Y_NAME]
    mov [rax+Y_NAME], rcx
    mov rcx, [r13+Y_NAMEPOS]
    mov [rax+Y_NAMEPOS], rcx
    mov r13, rax
.cp:mov rdi, r13
    call copy_type
    mov [r12+Y_NEXT], rax
    mov r12, rax
    jmp .l
.ld:lea rax, LA(2)
    sub rax, Y_NEXT
    cmp r12, rax
    jne .ld2
    mov r14d, 1                 ; f(): parametri non specificati
.ld2:
    mov rdi, r15
    call func_type
    mov rcx, LV(2)
    mov [rax+Y_PARAMS], rcx
    mov [rax+Y_VARIADIC], r14
    mov rcx, [rbx+T_NEXT]
    mov rdx, LV(1)
    mov [rdx], rcx
    RET_

; array_dimensions(&rest, tok, ty)
FN array_dimensions, 3
    mov LV(1), rdi
    mov rbx, rsi
    mov r15, rdx
.s: JEQ rbx, "static", .sk
    JEQ rbx, "restrict", .sk
    JEQ rbx, "const", .sk
    JEQ rbx, "volatile", .sk
    JEQ rbx, "__restrict", .sk
    jmp .s1
.sk:mov rbx, [rbx+T_NEXT]
    jmp .s
.s1:JNE_ rbx, "]", .e
    mov rdi, LV(1)
    mov rsi, [rbx+T_NEXT]
    mov rdx, r15
    call type_suffix
    mov rdi, rax
    mov rsi, -1
    call array_of
    RET_
.e: JNE_ rbx, "*", .e2
    JNE_ [rbx+T_NEXT], "]", .e2
    ; [*]: VLA di dimensione non specificata (solo nei prototipi)
    mov rax, [rbx+T_NEXT]
    mov rdi, LV(1)
    mov rsi, [rax+T_NEXT]
    mov rdx, r15
    call type_suffix
    mov rdi, rax
    mov rsi, -1
    call array_of
    RET_
.e2:
    lea rdi, LA(2)
    mov rsi, rbx
    call conditional
    mov r12, rax
    SKIPT LV(2), "]"
    mov rdi, LV(1)
    mov rsi, rax
    mov rdx, r15
    call type_suffix
    mov r13, rax
    cmp qword [r13+Y_KIND], TY_VLA
    je .vla
    mov rdi, r12
    call is_const_expr
    test eax, eax
    jz .vla
    mov rdi, r12
    call eval
    mov rdi, r13
    mov rsi, rax
    call array_of
    RET_
.vla:
    mov rdi, r13
    mov rsi, r12
    call vla_of
    RET_

; type_suffix(&rest, tok, ty)
global type_suffix
FN type_suffix, 1
    mov r12, rdi
    mov rbx, rsi
    mov r13, rdx
    JNE_ rbx, "(", .n1
    mov rdi, r12
    mov rsi, [rbx+T_NEXT]
    mov rdx, r13
    call func_params
    RET_
.n1:JNE_ rbx, "[", .n2
    mov rdi, r12
    mov rsi, [rbx+T_NEXT]
    mov rdx, r13
    call array_dimensions
    RET_
.n2:mov [r12], rbx
    mov rax, r13
    RET_

; pointers(&rest, tok, ty)
FN pointers, 0
    mov r12, rdi
    mov rbx, rsi
    mov r13, rdx
.l: JNE_ rbx, "*", .d
    mov rdi, r13
    call pointer_to
    mov r13, rax
    mov rbx, [rbx+T_NEXT]
.q: JEQ rbx, "const", .qs
    JEQ rbx, "volatile", .qs
    JEQ rbx, "restrict", .qs
    JEQ rbx, "__restrict", .qs
    JEQ rbx, "__restrict__", .qs
    JEQ rbx, "_Nonnull", .qs
    JEQ rbx, "_Nullable", .qs
    JEQ rbx, "_Atomic", .qs
    JEQ rbx, "__attribute__", .qa
    jmp .l
.qs:mov rbx, [rbx+T_NEXT]
    jmp .q
.qa:mov rdi, rbx
    call skip_attrs
    mov rbx, rax
    jmp .q
.d: mov [r12], rbx
    mov rax, r13
    RET_

; declarator(&rest, tok, ty)
global declarator
FN declarator, 4
    mov LV(1), rdi
    mov rsi, rsi
    mov rdi, rsi
    mov LV(4), rdx
    call skip_attrs
    lea rdi, LA(2)
    mov rsi, rax
    mov rdx, LV(4)
    call pointers
    mov r15, rax                ; ty
    mov rbx, LV(2)
    mov rdi, rbx
    call skip_attrs
    mov rbx, rax
    JNE_ rbx, "(", .plain
    ; "(" puo' essere un dichiaratore annidato o i parametri (tipo astratto)
    mov rax, [rbx+T_NEXT]
    mov rdi, rax
    call is_typename
    test eax, eax
    jnz .plain
    JEQ [rbx+T_NEXT], ")", .plain
    mov r12, rbx                ; start
    mov edi, Y_SIZE_
    call alloc
    lea rdi, LA(2)
    mov rsi, [r12+T_NEXT]
    mov rdx, rax
    call declarator
    SKIPT LV(2), ")"
    lea rdi, LA(3)
    mov rsi, rax
    mov rdx, r15
    call type_suffix
    mov r15, rax
    lea rdi, LA(2)
    mov rsi, [r12+T_NEXT]
    mov rdx, r15
    call declarator
    mov r15, rax
    mov rdi, LV(3)
    call skip_attrs
    mov rcx, LV(1)
    mov [rcx], rax
    mov rax, r15
    RET_
.plain:
    xor r13d, r13d              ; nome
    mov r14, rbx                ; name_pos
    cmp qword [rbx+T_KIND], TK_IDENT
    jne .nn
    mov r13, rbx
    mov rbx, [rbx+T_NEXT]
    mov rdi, rbx
    call skip_attrs
    mov rbx, rax
.nn:mov rdi, LV(1)
    mov rsi, rbx
    mov rdx, r15
    call type_suffix
    mov r15, rax
    mov rax, LV(1)
    mov rdi, [rax]
    call skip_attrs
    mov rcx, LV(1)
    mov [rcx], rax
.own:
    mov [r15+Y_NAME], r13
    mov [r15+Y_NAMEPOS], r14
    mov rax, r15
    RET_

; copia di un tipo che resta "lo stesso" (origin = quello vero)
copy_type_keep:
    push rdi
    call copy_type
    pop rdi
    mov rcx, [rdi+Y_ORIGIN]
    test rcx, rcx
    jz .r
    mov [rax+Y_ORIGIN], rcx
.r: ret

; abstract_declarator(&rest, tok, ty)
global abstract_declarator
FN abstract_declarator, 4
    mov LV(1), rdi
    mov LV(4), rdx
    mov rdi, rsi
    call skip_attrs
    lea rdi, LA(2)
    mov rsi, rax
    mov rdx, LV(4)
    call pointers
    mov r15, rax
    mov rbx, LV(2)
    JNE_ rbx, "(", .plain
    mov rdi, [rbx+T_NEXT]
    call is_typename
    test eax, eax
    jnz .plain
    JEQ [rbx+T_NEXT], ")", .plain
    mov r12, rbx
    mov edi, Y_SIZE_
    call alloc
    lea rdi, LA(2)
    mov rsi, [r12+T_NEXT]
    mov rdx, rax
    call abstract_declarator
    SKIPT LV(2), ")"
    lea rdi, LA(3)
    mov rsi, rax
    mov rdx, r15
    call type_suffix
    mov rdx, rax
    lea rdi, LA(2)
    mov rsi, [r12+T_NEXT]
    call abstract_declarator
    mov rcx, LV(1)
    mov rdx, LV(3)
    mov [rcx], rdx
    RET_
.plain:
    mov rdi, LV(1)
    mov rsi, rbx
    mov rdx, r15
    call type_suffix
    RET_

; typename_(&rest, tok)
global typename_
FN typename_, 2
    mov LV(1), rdi
    lea rdi, LA(2)
    xor edx, edx
    call declspec
    mov rdi, LV(1)
    mov rsi, LV(2)
    mov rdx, rax
    call abstract_declarator
    RET_

; is_end(tok) / consume_end(&rest, tok)
global is_end, consume_end
is_end:
    push rbx
    mov rbx, rdi
    EQ rbx, "}"
    test eax, eax
    jnz .r
    EQ rbx, ","
    test eax, eax
    jz .r
    EQ [rbx+T_NEXT], "}"
.r: pop rbx
    ret
consume_end:
    push rbx
    push r12
    sub rsp, 8
    mov r12, rdi
    mov rbx, rsi
    JNE_ rbx, "}", .c
    mov rax, [rbx+T_NEXT]
    mov [r12], rax
    mov eax, 1
    jmp .r
.c: JNE_ rbx, ",", .n
    JNE_ [rbx+T_NEXT], "}", .n
    mov rax, [rbx+T_NEXT]
    mov rax, [rax+T_NEXT]
    mov [r12], rax
    mov eax, 1
    jmp .r
.n: xor eax, eax
.r: add rsp, 8
    pop r12
    pop rbx
    ret

; ---------------------------------------------------------------------------
; enum_specifier(&rest, tok)
FN enum_specifier, 6
    mov LV(1), rdi
    mov rdi, rsi
    call skip_attrs
    mov rbx, rax
    call enum_type
    mov r15, rax
    xor r12d, r12d              ; tag
    cmp qword [rbx+T_KIND], TK_IDENT
    jne .nt
    mov r12, rbx
    mov rbx, [rbx+T_NEXT]
.nt:
    ; enum E : tipo (C23): accettato
    test r12, r12
    jz .body
    JEQ rbx, "{", .body
    mov rdi, r12
    call find_tag
    test rax, rax
    jnz .found
    ; enum non ancora definito: tipo incompleto (gcc lo permette)
    mov r13, r15
    mov rdi, r12
    mov rsi, r15
    call push_tag_scope
    mov rax, r13
    jmp .ret
.found:
    cmp qword [rax+Y_KIND], TY_ENUM
    je .ret
    ERRT r12, "non e' un enum"
.ret:
    mov rcx, LV(1)
    mov [rcx], rbx
    RET_
.body:
    SKIPT rbx, "{"
    mov rbx, rax
    ; se il tag esiste gia' in questo ambito (dichiarazione in avanti) lo riusa
    test r12, r12
    jz .b0
    mov rdi, [scope]
    add rdi, SC_TAGS
    mov rsi, [r12+T_LOC]
    mov rdx, [r12+T_LEN]
    call hm_get2
    test rax, rax
    jz .b0
    cmp qword [rax+Y_KIND], TY_ENUM
    jne .b0
    mov r15, rax
.b0:
    xor r13d, r13d              ; val
    mov LV(2), 0                ; i
    mov LV(4), 0                ; min
    mov LV(5), 0                ; max
.l: lea rdi, LA(3)
    mov rsi, rbx
    call consume_end
    test eax, eax
    jnz .ld
    cmp LV(2), 0
    je .f
    SKIPT rbx, ","
    mov rbx, rax
.f: inc LV(2)
    mov rdi, rbx
    call get_ident
    mov r14, rax
    mov rdi, [rbx+T_NEXT]
    call skip_attrs
    mov rbx, rax
    JNE_ rbx, "=", .nv
    lea rdi, LA(3)
    mov rsi, [rbx+T_NEXT]
    call const_expr
    mov r13, rax
    mov rbx, LV(3)
.nv:mov rdi, r14
    call push_scope
    mov [rax+VS_ENUMTY], r15
    mov [rax+VS_ENUMVAL], r13
    cmp r13, LV(4)
    jge .mn
    mov LV(4), r13
.mn:cmp r13, LV(5)
    jle .mx
    mov LV(5), r13
.mx:inc r13
    jmp .l
.ld:mov rbx, LV(3)
    ; valori fuori da int: tipo piu' grande
    mov rax, LV(5)
    mov rcx, 0x7fffffff
    cmp rax, rcx
    jle .t1
    cmp LV(4), 0
    jl .t8
    mov rcx, 0xffffffff
    cmp rax, rcx
    jg .t8
    mov qword [r15+Y_UNS], 1
    jmp .t1
.t8:mov qword [r15+Y_SIZE], 8
    mov qword [r15+Y_ALIGN], 8
.t1:mov rax, LV(4)
    mov rcx, -0x80000000
    cmp rax, rcx
    jge .t2
    mov qword [r15+Y_SIZE], 8
    mov qword [r15+Y_ALIGN], 8
.t2:mov rdi, rbx
    call skip_attrs
    mov rbx, rax
    test r12, r12
    jz .nr
    mov rdi, r12
    mov rsi, r15
    call push_tag_scope
.nr:mov rax, r15
    jmp .ret

; typeof_specifier(&rest, tok)
FN typeof_specifier, 2
    mov LV(1), rdi
    SKIPT rsi, "("
    mov rbx, rax
    mov rdi, rbx
    call is_typename
    test eax, eax
    jz .e
    lea rdi, LA(2)
    mov rsi, rbx
    call typename_
    mov r12, rax
    jmp .d
.e: lea rdi, LA(2)
    mov rsi, rbx
    call expr
    mov r12, rax
    mov rdi, rax
    call add_type
    mov r12, [r12+N_TY]
.d: SKIPT LV(2), ")"
    mov rcx, LV(1)
    mov [rcx], rax
    mov rax, r12
    RET_

; ---------------------------------------------------------------------------
; struct e union
; struct_members(&rest, tok, ty)
FN struct_members, 6
    mov LV(1), rdi
    mov rbx, rsi
    mov r15, rdx
    mov LV(2), 0                ; testa (M_NEXT = 0)
    lea r12, LA(2)              ; cur
    xor r13d, r13d              ; idx
.l: JEQ rbx, "}", .ld
    ; #pragma pack dentro la struct
    mov rdi, rbx
    call pragma_pack
    cmp rax, rbx
    je .np
    mov rbx, rax
    jmp .l
.np:JNE_ rbx, "_Static_assert", .nsa
    mov rdi, rbx
    call static_assert_
    mov rbx, rax
    jmp .l
.nsa:
    JNE_ rbx, ";", .nsemi
    mov rbx, [rbx+T_NEXT]
    jmp .l
.nsemi:
    lea rdi, LV(3)
    xor eax, eax
    mov LV(3), rax
    mov LV(4), rax
    mov LV(5), rax
    mov LV(6), rax
    call reset_attrs
    ; attr: uso LA(6)..LA(1) non serve: un VarAttr apposito
    sub rsp, VA_SIZE
    mov rdi, rsp
    xor eax, eax
    mov ecx, VA_SIZE / 8
    rep stosq
    lea rdi, LA(3)
    mov rsi, rbx
    mov rdx, rsp
    call declspec
    mov r14, rax                ; basety
    mov rax, [rsp+VA_ALIGN]
    mov LV(5), rax              ; allineamento chiesto
    add rsp, VA_SIZE
    mov rbx, LV(3)
    mov LV(4), 1                ; first
    ; membro anonimo: struct/union senza nome
    mov rax, [r14+Y_KIND]
    cmp rax, TY_STRUCT
    je .an
    cmp rax, TY_UNION
    jne .reg
.an:JNE_ rbx, ";", .reg
    mov rbx, [rbx+T_NEXT]
    mov edi, M_SIZE
    call alloc
    mov [rax+M_TY], r14
    mov [rax+M_IDX], r13
    inc r13
    mov rcx, LV(5)
    test rcx, rcx
    jnz .an2
    mov rcx, [r14+Y_ALIGN]
.an2:
    call pack_align
    mov [rax+M_ALIGN], rcx
    mov [r12+M_NEXT], rax
    mov r12, rax
    jmp .l
.reg:
    lea rdi, LA(3)
    mov rsi, rbx
    LSTR rdx, ";"
    call consume
    test eax, eax
    jnz .regd
    cmp LV(4), 0
    jne .rf
    SKIPT rbx, ","
    mov rbx, rax
.rf:mov LV(4), 0
    call reset_attrs
    mov edi, M_SIZE
    call alloc
    mov LV(6), rax
    ; campo di bit senza nome: ": n"
    JNE_ rbx, ":", .rd
    mov rax, LV(6)
    mov [rax+M_TY], r14
    mov [rax+M_TOK], rbx
    jmp .rbf
.rd:lea rdi, LA(3)
    mov rsi, rbx
    mov rdx, r14
    call declarator
    mov rcx, LV(6)
    mov [rcx+M_TY], rax
    mov rdx, [rax+Y_NAME]
    mov [rcx+M_NAME], rdx
    mov [rcx+M_TOK], rbx
    mov rbx, LV(3)
.rbf:
    mov rax, LV(6)
    mov [rax+M_IDX], r13
    inc r13
    mov rcx, LV(5)
    cmp rcx, [cur_attr_align]
    jae .ra
    mov rcx, [cur_attr_align]
.ra:test rcx, rcx
    jnz .ra2
    mov rcx, [rax+M_TY]
    mov rcx, [rcx+Y_ALIGN]
    cmp qword [cur_attr_packed], 0
    je .ra2
    mov ecx, 1
.ra2:
    call pack_align
    mov [rax+M_ALIGN], rcx
    JNE_ rbx, ":", .rnb
    mov rax, LV(6)
    mov qword [rax+M_ISBF], 1
    lea rdi, LA(3)
    mov rsi, [rbx+T_NEXT]
    call const_expr
    mov rcx, LV(6)
    mov [rcx+M_BITW], rax
    mov rdi, LV(3)
    call skip_attrs
    mov rbx, rax
.rnb:
    mov rax, LV(6)
    mov [r12+M_NEXT], rax
    mov r12, rax
    jmp .reg
.regd:
    mov rbx, LV(3)
    jmp .l
.ld:
    ; membro flessibile finale
    lea rax, LA(2)
    cmp r12, rax
    je .nf
    mov rax, [r12+M_TY]
    cmp qword [rax+Y_KIND], TY_ARRAY
    jne .nf
    cmp qword [rax+Y_ALEN], 0
    jge .nf
    mov rdi, [rax+Y_BASE]
    xor esi, esi
    call array_of
    mov [r12+M_TY], rax
    mov qword [r15+Y_FLEX], 1
.nf:mov rax, [rbx+T_NEXT]
    mov rcx, LV(1)
    mov [rcx], rax
    mov rax, LV(2)
    mov [r15+Y_MEMBERS], rax
    RET_

; pack_align: rcx = min(rcx, pack_val) se #pragma pack e' attivo
pack_align:
    mov rdx, [pack_val]
    test rdx, rdx
    jz .r
    cmp rcx, rdx
    jbe .r
    mov rcx, rdx
.r: ret

; struct_union_decl(&rest, tok)
FN struct_union_decl, 4
    mov LV(1), rdi
    mov rbx, rsi
    call struct_type
    mov r15, rax
    call reset_attrs
    mov rdi, rbx
    call skip_attrs
    mov rbx, rax
    mov rax, [cur_attr_packed]
    mov [r15+Y_PACKED], rax
    mov rax, [cur_attr_align]
    mov LV(4), rax
    xor r12d, r12d
    cmp qword [rbx+T_KIND], TK_IDENT
    jne .nt
    mov r12, rbx
    mov rbx, [rbx+T_NEXT]
.nt:test r12, r12
    jz .body
    JEQ rbx, "{", .body
    mov rcx, LV(1)
    mov [rcx], rbx
    mov rdi, r12
    call find_tag
    test rax, rax
    jnz .ret
    mov qword [r15+Y_SIZE], -1
    mov rdi, r12
    mov rsi, r15
    call push_tag_scope
    mov rax, r15
.ret:
    RET_
.body:
    SKIPT rbx, "{"
    lea rdi, LA(2)
    mov rsi, rax
    mov rdx, r15
    call struct_members
    mov rdi, LV(2)
    call skip_attrs
    mov rcx, LV(1)
    mov [rcx], rax
    mov rax, [cur_attr_packed]
    or [r15+Y_PACKED], rax
    mov rax, [cur_attr_align]
    cmp rax, LV(4)
    jae .al
    mov rax, LV(4)
.al:mov LV(4), rax
    mov [r15+Y_VLASIZE], rax    ; allineamento chiesto (usato in struct_decl)
    call reset_attrs
    test r12, r12
    jz .nr
    mov rdi, [scope]
    add rdi, SC_TAGS
    mov rsi, [r12+T_LOC]
    mov rdx, [r12+T_LEN]
    call hm_get2
    test rax, rax
    jz .push
    ; ridefinizione nello stesso ambito: sovrascrive il tipo incompleto
    mov rdi, rax
    mov rsi, r15
    mov ecx, Y_SIZE_ / 8
    rep movsq
    RET_
.push:
    mov rdi, r12
    mov rsi, r15
    call push_tag_scope
.nr:mov rax, r15
    RET_

; struct_decl(&rest, tok)
global struct_decl, union_decl
FN struct_decl, 0
    call struct_union_decl
    mov rbx, rax
    mov qword [rbx+Y_KIND], TY_STRUCT
    cmp qword [rbx+Y_SIZE], 0
    jl .r
    cmp qword [rbx+Y_MEMBERS], 0
    jne .lay
    cmp qword [rbx+Y_SIZE], 0
    jne .r
.lay:
    xor r12d, r12d              ; bits
    mov r13, [rbx+Y_MEMBERS]
.l: test r13, r13
    jz .ld
    cmp qword [r13+M_ISBF], 0
    je .nbf
    mov rax, [r13+M_TY]
    mov r14, [rax+Y_SIZE]       ; sz
    shl r14, 3                  ; sz*8
    cmp qword [r13+M_BITW], 0
    jne .bf
    ; campo di larghezza 0: solo allineamento
    mov rdi, r12
    mov rsi, r14
    call align_to
    mov r12, rax
    jmp .next
.bf:cmp qword [rbx+Y_PACKED], 0
    jne .bf2
    ; se il campo scavalca un'unita' del suo tipo, va all'unita' dopo
    mov rax, r12
    xor edx, edx
    div r14
    mov rcx, rax
    mov rax, r12
    add rax, [r13+M_BITW]
    dec rax
    xor edx, edx
    div r14
    cmp rax, rcx
    je .bf2
    mov rdi, r12
    mov rsi, r14
    call align_to
    mov r12, rax
.bf2:
    ; offset = align_down(bits/8, sz)
    mov rax, [r13+M_TY]
    mov rcx, [rax+Y_SIZE]
    mov rax, r12
    shr rax, 3
    xor edx, edx
    div rcx
    imul rax, rcx
    mov [r13+M_OFFSET], rax
    shl rax, 3
    mov rcx, r12
    sub rcx, rax
    mov [r13+M_BITOFF], rcx
    add r12, [r13+M_BITW]
    ; un campo di bit allinea la struct al suo tipo (come gcc)
    cmp qword [r13+M_NAME], 0
    je .next2
    jmp .next
.nbf:
    cmp qword [rbx+Y_PACKED], 0
    jne .np
    mov rdi, r12
    mov rsi, [r13+M_ALIGN]
    shl rsi, 3
    call align_to
    mov r12, rax
.np:mov rax, r12
    add rax, 7
    shr rax, 3
    mov [r13+M_OFFSET], rax
    shl rax, 3
    mov r12, rax
    mov rax, [r13+M_TY]
    mov rax, [rax+Y_SIZE]
    shl rax, 3
    add r12, rax
.next:
    cmp qword [rbx+Y_PACKED], 0
    jne .next2
    mov rax, [r13+M_ALIGN]
    cmp qword [r13+M_ISBF], 0
    je .na
    mov rax, [r13+M_TY]
    mov rax, [rax+Y_ALIGN]
    call pack_align_rax
.na:cmp [rbx+Y_ALIGN], rax
    jae .next2
    mov [rbx+Y_ALIGN], rax
.next2:
    mov r13, [r13+M_NEXT]
    jmp .l
.ld:
    mov rax, [rbx+Y_VLASIZE]    ; aligned(n) sulla struct
    mov qword [rbx+Y_VLASIZE], 0
    cmp rax, [rbx+Y_ALIGN]
    jbe .ld2
    mov [rbx+Y_ALIGN], rax
.ld2:
    mov rdi, r12
    mov rsi, [rbx+Y_ALIGN]
    shl rsi, 3
    call align_to
    shr rax, 3
    mov [rbx+Y_SIZE], rax
.r: mov rax, rbx
    RET_

pack_align_rax:
    mov rdx, [pack_val]
    test rdx, rdx
    jz .r
    cmp rax, rdx
    jbe .r
    mov rax, rdx
.r: ret

FN union_decl, 0
    call struct_union_decl
    mov rbx, rax
    mov qword [rbx+Y_KIND], TY_UNION
    cmp qword [rbx+Y_SIZE], 0
    jl .r
    mov r13, [rbx+Y_MEMBERS]
.l: test r13, r13
    jz .ld
    mov rax, [r13+M_ALIGN]
    cmp qword [rbx+Y_PACKED], 0
    je .a
    mov eax, 1
.a: cmp [rbx+Y_ALIGN], rax
    jae .a2
    mov [rbx+Y_ALIGN], rax
.a2:mov rax, [r13+M_TY]
    mov rax, [rax+Y_SIZE]
    cmp qword [r13+M_ISBF], 0
    je .a3
    mov rax, [r13+M_BITW]
    add rax, 7
    shr rax, 3
.a3:cmp [rbx+Y_SIZE], rax
    jge .a4
    mov [rbx+Y_SIZE], rax
.a4:mov r13, [r13+M_NEXT]
    jmp .l
.ld:mov rax, [rbx+Y_VLASIZE]
    mov qword [rbx+Y_VLASIZE], 0
    cmp rax, [rbx+Y_ALIGN]
    jbe .ld2
    mov [rbx+Y_ALIGN], rax
.ld2:
    mov rdi, [rbx+Y_SIZE]
    mov rsi, [rbx+Y_ALIGN]
    call align_to
    mov [rbx+Y_SIZE], rax
.r: mov rax, rbx
    RET_

; get_struct_member(ty, tok) -> membro (anche dentro gli anonimi)
global get_struct_member
FN get_struct_member, 0
    mov rbx, [rdi+Y_MEMBERS]
    mov r12, rsi
.l: test rbx, rbx
    jz .n
    cmp qword [rbx+M_NAME], 0
    jne .reg
    mov rax, [rbx+M_TY]
    cmp qword [rax+Y_KIND], TY_STRUCT
    je .an
    cmp qword [rax+Y_KIND], TY_UNION
    jne .nx
.an:mov rdi, rax
    mov rsi, r12
    call get_struct_member
    test rax, rax
    jnz .y
    jmp .nx
.reg:
    mov rax, [rbx+M_NAME]
    mov rcx, [rax+T_LEN]
    cmp rcx, [r12+T_LEN]
    jne .nx
    mov rdi, [rax+T_LOC]
    mov rsi, [r12+T_LOC]
    mov rdx, rcx
    call memcmp_
    test eax, eax
    jz .y
.nx:mov rbx, [rbx+M_NEXT]
    jmp .l
.y: mov rax, rbx
    RET_
.n: xor eax, eax
    RET_

; struct_ref(node, tok): node.nome
global struct_ref
FN struct_ref, 0
    mov rbx, rdi
    mov r12, rsi
    call add_type
    mov r13, [rbx+N_TY]
    mov rax, [r13+Y_KIND]
    cmp rax, TY_STRUCT
    je .ok
    cmp rax, TY_UNION
    je .ok
    ERRT [rbx+N_TOK], "non e' una struct ne' una union"
.ok:cmp qword [r13+Y_SIZE], 0
    jge .l
    mov rdi, r12
    LSTR rsi, "struct incompleta"
    call error_tok
.l: mov rdi, r13
    mov rsi, r12
    call get_struct_member
    test rax, rax
    jnz .f
    mov rdi, r12
    LSTR rsi, "nessun membro con questo nome"
    call error_tok
.f: mov r14, rax
    mov edi, ND_MEMBER
    mov rsi, rbx
    mov rdx, r12
    call new_unary
    mov [rax+N_MEMBER], r14
    mov rbx, rax
    cmp qword [r14+M_NAME], 0
    jne .d
    mov r13, [r14+M_TY]
    jmp .l
.d: mov rax, rbx
    RET_

; ---------------------------------------------------------------------------
; VLA
; compute_vla_size(ty, tok) -> nodo
global compute_vla_size
FN compute_vla_size, 0
    mov rbx, rdi
    mov r12, rsi
    mov edi, ND_NULL_EXPR
    mov rsi, r12
    call new_node
    mov r13, rax
    mov rax, [rbx+Y_BASE]
    test rax, rax
    jz .nb
    mov rdi, rax
    mov rsi, r12
    call compute_vla_size
    mov edi, ND_COMMA
    mov rsi, r13
    mov rdx, rax
    mov rcx, r12
    call new_binary
    mov r13, rax
.nb:cmp qword [rbx+Y_KIND], TY_VLA
    jne .ret
    mov rax, [rbx+Y_BASE]
    cmp qword [rax+Y_KIND], TY_VLA
    jne .bs
    mov rdi, [rax+Y_VLASIZE]
    mov rsi, r12
    call new_var_node
    jmp .bs2
.bs:mov rdi, [rax+Y_SIZE]
    mov rsi, r12
    call new_num
.bs2:
    mov r14, rax
    LSTR rdi, ""
    mov rsi, [ty_ulong]
    call new_lvar
    mov [rbx+Y_VLASIZE], rax
    mov edi, ND_MUL
    mov rsi, [rbx+Y_VLALEN]
    mov rdx, r14
    mov rcx, r12
    call new_binary
    mov r14, rax
    mov rdi, [rbx+Y_VLASIZE]
    mov rsi, r12
    call new_var_node
    mov edi, ND_ASSIGN
    mov rsi, rax
    mov rdx, r14
    mov rcx, r12
    call new_binary
    mov edi, ND_COMMA
    mov rsi, r13
    mov rdx, rax
    mov rcx, r12
    call new_binary
    mov r13, rax
.ret:
    mov rax, r13
    RET_

; new_alloca(nodo dimensione)
global new_alloca
FN new_alloca, 0
    mov rbx, rdi
    mov edi, ND_ALLOCA
    mov rsi, rbx
    mov rdx, [rbx+N_TOK]
    call new_unary
    mov r12, rax
    mov rdi, [ty_void]
    call pointer_to
    mov [r12+N_TY], rax
    mov rdi, rbx
    call add_type
    mov rax, r12
    RET_

; ---------------------------------------------------------------------------
; #pragma pack (i token arrivano dal preprocessore)
; pragma_pack(tok) -> tok dopo la direttiva (o tok stesso se non e' pragma pack)
global pragma_pack
FN pragma_pack, 2
    mov rbx, rdi
    mov rax, rbx
    cmp byte [rbx+T_BOL], 0
    je .no
    JNE_ rbx, "#", .no
    JNE_ [rbx+T_NEXT], "pragma", .no
    mov rbx, [rbx+T_NEXT]
    mov rbx, [rbx+T_NEXT]       ; "pack"
    mov rbx, [rbx+T_NEXT]
    JNE_ rbx, "(", .end
    mov rbx, [rbx+T_NEXT]
    JEQ rbx, ")", .reset
    JNE_ rbx, "push", .npush
    ; push [, n]
    mov rax, [pack_sp]
    cmp rax, 63
    jae .p1
    lea rcx, [pack_stack]
    mov rdx, [pack_val]
    mov [rcx+rax*8], rdx
    inc qword [pack_sp]
.p1:mov rbx, [rbx+T_NEXT]
    JNE_ rbx, ",", .end
    mov rbx, [rbx+T_NEXT]
    cmp qword [rbx+T_KIND], TK_NUM
    jne .end
    mov rax, [rbx+T_VAL]
    mov [pack_val], rax
    jmp .end
.npush:
    JNE_ rbx, "pop", .nn
    mov rax, [pack_sp]
    test rax, rax
    jz .reset
    dec rax
    mov [pack_sp], rax
    lea rcx, [pack_stack]
    mov rax, [rcx+rax*8]
    mov [pack_val], rax
    jmp .end
.nn:cmp qword [rbx+T_KIND], TK_NUM
    jne .end
    mov rax, [rbx+T_VAL]
    mov [pack_val], rax
    jmp .end
.reset:
    mov qword [pack_val], 0
.end:
    ; fino a fine riga
    mov rbx, [rbx+T_NEXT]
    cmp qword [rbx+T_KIND], TK_EOF
    je .d
    cmp byte [rbx+T_BOL], 0
    je .end
.d: mov rax, rbx
.no:RET_

; _Static_assert(expr, "msg") ; -> tok dopo il ';'
global static_assert_
FN static_assert_, 2
    mov rbx, rdi
    SKIPT [rbx+T_NEXT], "("
    lea rdi, LA(1)
    mov rsi, rax
    call const_expr
    mov r12, rax
    mov r13, LV(1)
    xor r14d, r14d
    JNE_ r13, ",", .nm
    mov r13, [r13+T_NEXT]
    mov r14, r13
    mov r13, [r13+T_NEXT]
.nm:SKIPT r13, ")"
    SKIPT rax, ";"
    test r12, r12
    jnz .ok
    LSTR rdx, ""
    test r14, r14
    jz .e
    mov rdx, [r14+T_STR]
.e: mov rdi, rbx
    LSTR rsi, "asserzione statica fallita: %s"
    call error_tok
.ok:RET_

; parse_typedef(tok, basety) -> tok
global parse_typedef
FN parse_typedef, 2
    mov rbx, rdi
    mov r12, rsi
    mov r13d, 1
.l: lea rdi, LA(1)
    mov rsi, rbx
    LSTR rdx, ";"
    call consume
    test eax, eax
    jnz .d
    test r13, r13
    jnz .f
    SKIPT rbx, ","
    mov rbx, rax
.f: xor r13d, r13d
    lea rdi, LA(1)
    mov rsi, rbx
    mov rdx, r12
    call declarator
    mov r14, rax
    mov rbx, LV(1)
    cmp qword [r14+Y_NAME], 0
    jne .n
    ERRT [r14+Y_NAMEPOS], "manca il nome del typedef"
.n: ; typedef con aligned(n): tipo con allineamento diverso
    mov rax, [cur_attr_align]
    test rax, rax
    jz .n2
    mov rdi, r14
    call copy_type
    mov rcx, [cur_attr_align]
    mov [rax+Y_ALIGN], rcx
    mov r14, rax
.n2:mov rdi, [r14+Y_NAME]
    call get_ident
    mov rdi, rax
    call push_scope
    mov [rax+VS_TYPEDEF], r14
    jmp .l
.d: mov rax, LV(1)
    RET_
