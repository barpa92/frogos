; =============================================================================
;  Rospo - parse3.asm: il parser, parte 3. Istruzioni ed espressioni.
; =============================================================================
bits 64
%include "rospo.inc"
%include "parse.inc"

extern initializer2, va_list_type, reset_attrs, function_def, is_function_tok
extern global_variable, type_suffix, struct_decl

section .text

; ---------------------------------------------------------------------------
; declaration(&rest, tok, basety, attr) -> ND_BLOCK
FN declaration, 6
    mov LV(1), rdi
    mov rbx, rsi
    mov r14, rdx                ; basety
    mov r15, rcx                ; attr
    mov LV(2), 0                ; testa (N_NEXT)
    lea r12, LA(2)
    sub r12, N_NEXT             ; cur
    xor r13d, r13d              ; i
.loop:
    JEQ rbx, ";", .done
    test r13, r13
    jz .f
    SKIPT rbx, ","
    mov rbx, rax
.f: inc r13
    test r14, r14
    jz .auto
    call reset_attrs
    lea rdi, LA(3)
    mov rsi, rbx
    mov rdx, r14
    call declarator
    mov LV(4), rax              ; ty
    mov rbx, LV(3)
    cmp qword [rax+Y_KIND], TY_VOID
    jne .nv
    ERRT rbx, "variabile dichiarata void"
.nv:cmp qword [rax+Y_NAME], 0
    jne .nn
    ERRT [rax+Y_NAMEPOS], "manca il nome della variabile"
.nn:
    ; static locale
    test r15, r15
    jz .ns
    cmp qword [r15+VA_STATIC], 0
    je .ns
    mov rdi, LV(4)
    call new_anon_gvar
    mov LV(5), rax
    mov rcx, [r15+VA_TLS]
    mov [rax+O_TLS], rcx
    mov rcx, [r15+VA_ALIGN]
    call max_align
    mov rax, LV(4)
    mov rdi, [rax+Y_NAME]
    call get_ident
    mov rdi, rax
    call push_scope
    mov rcx, LV(5)
    mov [rax+VS_VAR], rcx
    JNE_ rbx, "=", .loop
    lea rdi, LA(3)
    mov rsi, [rbx+T_NEXT]
    mov rdx, LV(5)
    call gvar_initializer
    mov rbx, LV(3)
    jmp .loop
.ns:
    ; calcolo delle dimensioni dei VLA (anche puntatori a VLA)
    mov rdi, LV(4)
    mov rsi, rbx
    call compute_vla_size
    mov edi, ND_EXPR_STMT
    mov rsi, rax
    mov rdx, rbx
    call new_unary
    mov [r12+N_NEXT], rax
    mov r12, rax
    mov rax, LV(4)
    cmp qword [rax+Y_KIND], TY_VLA
    jne .nvla
    JNE_ rbx, "=", .vl1
    ERRT rbx, "un array di lunghezza variabile non si puo' inizializzare"
.vl1:
    mov rax, LV(4)
    mov rdi, [rax+Y_NAME]
    call get_ident
    mov rdi, rax
    mov rsi, LV(4)
    call new_lvar
    mov LV(5), rax
    mov rax, LV(4)
    mov rdi, [rax+Y_VLASIZE]
    mov rsi, [rax+Y_NAME]
    call new_var_node
    mov rdi, rax
    call new_alloca
    mov LV(6), rax
    mov rax, LV(4)
    mov rdi, LV(5)
    mov rsi, [rax+Y_NAME]
    call new_vla_ptr
    mov edi, ND_ASSIGN
    mov rsi, rax
    mov rdx, LV(6)
    mov rax, LV(4)
    mov rcx, [rax+Y_NAME]
    call new_binary
    mov edi, ND_EXPR_STMT
    mov rsi, rax
    mov rax, LV(4)
    mov rdx, [rax+Y_NAME]
    call new_unary
    mov [r12+N_NEXT], rax
    mov r12, rax
    jmp .loop
.nvla:
    mov rax, LV(4)
    mov rdi, [rax+Y_NAME]
    call get_ident
    mov rdi, rax
    mov rsi, LV(4)
    call new_lvar
    mov LV(5), rax
    test r15, r15
    jz .na
    mov rcx, [r15+VA_ALIGN]
    call max_align
.na:mov rcx, [cur_attr_align]
    call max_align
    JNE_ rbx, "=", .ni
    lea rdi, LA(3)
    mov rsi, [rbx+T_NEXT]
    mov rdx, LV(5)
    call lvar_initializer
    mov edi, ND_EXPR_STMT
    mov rsi, rax
    mov rdx, rbx
    call new_unary
    mov [r12+N_NEXT], rax
    mov r12, rax
    mov rbx, LV(3)
.ni:mov rax, LV(5)
    mov rax, [rax+O_TY]
    cmp qword [rax+Y_SIZE], 0
    jge .loop
    mov rax, LV(4)
    ERRT [rax+Y_NAME], "la variabile ha un tipo incompleto"
.auto:
    ; __auto_type x = espressione
    cmp qword [rbx+T_KIND], TK_IDENT
    je .au1
    ERRT rbx, "atteso un identificatore"
.au1:
    mov LV(4), rbx
    SKIPT [rbx+T_NEXT], "="
    lea rdi, LA(3)
    mov rsi, rax
    call assign
    mov LV(6), rax
    mov rdi, rax
    call add_type
    mov rax, LV(6)
    mov rdi, [rax+N_TY]
    mov rcx, [rdi+Y_KIND]
    cmp rcx, TY_ARRAY
    jne .au2
    mov rdi, [rdi+Y_BASE]
    call pointer_to
    mov rdi, rax
    jmp .au3
.au2:
    cmp rcx, TY_FUNC
    jne .au3
    call pointer_to
    mov rdi, rax
.au3:
    mov LV(5), rdi
    mov rdi, LV(4)
    call get_ident
    mov rdi, rax
    mov rsi, LV(5)
    call new_lvar
    mov rdi, rax
    mov rsi, LV(4)
    call new_var_node
    mov edi, ND_ASSIGN
    mov rsi, rax
    mov rdx, LV(6)
    mov rcx, LV(4)
    call new_binary
    mov edi, ND_EXPR_STMT
    mov rsi, rax
    mov rdx, LV(4)
    call new_unary
    mov [r12+N_NEXT], rax
    mov r12, rax
    mov rbx, LV(3)
    jmp .loop
.done:
    mov edi, ND_BLOCK
    mov rsi, rbx
    call new_node
    mov rcx, LV(2)
    mov [rax+N_BODY], rcx
    mov rcx, [rbx+T_NEXT]
    mov rdx, LV(1)
    mov [rdx], rcx
    RET_

; max_align: LV(5) = Obj; rcx allineamento chiesto (0 = nessuno)
max_align:
    test rcx, rcx
    jz .r
    mov rax, LV(5)
    cmp rcx, [rax+O_ALIGN]
    jbe .r
    mov [rax+O_ALIGN], rcx
.r: ret

; ---------------------------------------------------------------------------
; asm_stmt(&rest, tok)
FN asm_stmt, 2
    mov LV(1), rdi
    mov rbx, rsi
    mov edi, ND_ASM
    mov rsi, rbx
    call new_node
    mov r12, rax
    mov rbx, [rbx+T_NEXT]
.q: JEQ rbx, "volatile", .qs
    JEQ rbx, "inline", .qs
    JEQ rbx, "goto", .qs
    jmp .q2
.qs:mov rbx, [rbx+T_NEXT]
    jmp .q
.q2:SKIPT rbx, "("
    mov rbx, rax
    cmp qword [rbx+T_KIND], TK_STR
    je .ok
    ERRT rbx, "attesa una stringa"
.ok:mov rax, [rbx+T_STR]
    mov [r12+N_LABEL], rax
    mov rbx, [rbx+T_NEXT]
    JEQ rbx, ":", .ext
    SKIPT rbx, ")"
    SKIPT rax, ";"
    mov rcx, LV(1)
    mov [rcx], rax
    mov rax, r12
    RET_
.ext:
    ; asm esteso: operandi (vedi asm_operands)
    mov rdi, r12
    mov rsi, rbx
    call asm_operands
    SKIPT rax, ")"
    SKIPT rax, ";"
    mov rcx, LV(1)
    mov [rcx], rax
    mov rax, r12
    RET_

; asm_operands(nodo, tok su ':') -> tok su ')'
; uscite in N_ARGS (lista di nodi ND_ADDR con N_LABEL = vincolo),
; ingressi in N_BODY (nodi espressione con N_LABEL = vincolo), clobber ignorati
FN asm_operands, 6
    mov r15, rdi
    mov rbx, rsi
    mov LV(5), 0                ; quale sezione: 0 uscite, 1 ingressi, 2 clobber
.sec:
    JNE_ rbx, ":", .end
    mov rbx, [rbx+T_NEXT]
    mov LV(6), 0                ; primo
.op:JEQ rbx, ")", .end
    JEQ rbx, ":", .nextsec
    cmp LV(6), 0
    je .op1
    SKIPT rbx, ","
    mov rbx, rax
.op1:
    mov LV(6), 1
    cmp LV(5), 2
    jae .clob
    ; [nome] facoltativo
    JNE_ rbx, "[", .nb
    mov rbx, [rbx+T_NEXT]
    mov rbx, [rbx+T_NEXT]
    mov rbx, [rbx+T_NEXT]
.nb:cmp qword [rbx+T_KIND], TK_STR
    je .ns
    ERRT rbx, "atteso un vincolo"
.ns:mov r14, [rbx+T_STR]        ; vincolo
    SKIPT [rbx+T_NEXT], "("
    lea rdi, LA(1)
    mov rsi, rax
    call expr
    mov r13, rax
    SKIPT LV(1), ")"
    mov rbx, rax
    cmp LV(5), 0
    jne .in
    mov edi, ND_ADDR
    mov rsi, r13
    mov rdx, [r13+N_TOK]
    call new_unary
    mov [rax+N_LABEL], r14
    mov [rax+N_ULABEL], r13
    ; in coda alle uscite
    lea rcx, [r15+N_ARGS-N_NEXT]
.oq:cmp qword [rcx+N_NEXT], 0
    je .oq2
    mov rcx, [rcx+N_NEXT]
    jmp .oq
.oq2:
    mov [rcx+N_NEXT], rax
    jmp .op
.in:mov [r13+N_LABEL], r14
    ; N_LABEL di un'espressione qualsiasi: uso un nodo cast vuoto per non sporcare
    mov edi, ND_COMMA
    mov edx, ND_NULL_EXPR
    mov rdi, rdx
    mov rsi, [r13+N_TOK]
    call new_node
    mov rdi, ND_COMMA
    mov rsi, rax
    mov rdx, r13
    mov rcx, [r13+N_TOK]
    call new_binary
    mov [rax+N_LABEL], r14
    lea rcx, [r15+N_BODY-N_NEXT]
.iq:cmp qword [rcx+N_NEXT], 0
    je .iq2
    mov rcx, [rcx+N_NEXT]
    jmp .iq
.iq2:
    mov [rcx+N_NEXT], rax
    jmp .op
.clob:
    cmp qword [rbx+T_KIND], TK_STR
    jne .cl2
    ; "memory" e i registri: ignorati
    mov rbx, [rbx+T_NEXT]
    jmp .op
.cl2:
    ; asm goto: etichette
    mov rbx, [rbx+T_NEXT]
    jmp .op
.nextsec:
    inc LV(5)
    jmp .sec
.end:
    mov rax, rbx
    RET_

; ---------------------------------------------------------------------------
; stmt(&rest, tok)
FN stmt, 6
    mov LV(1), rdi
    mov rbx, rsi
    cmp qword [rbx+T_KIND], TK_KEYWORD
    jne .nokw
    JEQ rbx, "return", .return
    JEQ rbx, "if", .if
    JEQ rbx, "switch", .switch
    JEQ rbx, "case", .case
    JEQ rbx, "default", .default
    JEQ rbx, "for", .for
    JEQ rbx, "while", .while
    JEQ rbx, "do", .do
    JEQ rbx, "asm", .asm
    JEQ rbx, "goto", .goto
    JEQ rbx, "break", .break
    JEQ rbx, "continue", .continue
    JEQ rbx, "__attribute__", .attr
.nokw:
    cmp qword [rbx+T_KIND], TK_IDENT
    jne .nl
    JEQ [rbx+T_NEXT], ":", .label
.nl:JEQ rbx, "{", .block
    mov rdi, LV(1)
    mov rsi, rbx
    call expr_stmt
    RET_
.attr:
    ; __attribute__((fallthrough));
    mov rdi, rbx
    call skip_attrs
    mov rdi, LV(1)
    mov rsi, rax
    call stmt
    RET_
.return:
    mov edi, ND_RETURN
    mov rsi, rbx
    call new_node
    mov r12, rax
    mov rdi, LV(1)
    mov rsi, [rbx+T_NEXT]
    LSTR rdx, ";"
    call consume
    test eax, eax
    jnz .retn
    lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    call expr
    mov r13, rax
    SKIPT LV(2), ";"
    mov rcx, LV(1)
    mov [rcx], rax
    mov rdi, r13
    call add_type
    mov rax, [current_fn]
    mov rax, [rax+O_TY]
    mov rsi, [rax+Y_RET]
    mov rcx, [rsi+Y_KIND]
    cmp rcx, TY_STRUCT
    je .r1
    cmp rcx, TY_UNION
    je .r1
    cmp rcx, TY_VOID
    je .r1
    mov rdi, r13
    call new_cast
    mov r13, rax
.r1:mov [r12+N_LHS], r13
.retn:
    mov rax, r12
    RET_
.if:
    mov edi, ND_IF
    mov rsi, rbx
    call new_node
    mov r12, rax
    SKIPT [rbx+T_NEXT], "("
    lea rdi, LA(2)
    mov rsi, rax
    call expr
    mov [r12+N_COND], rax
    SKIPT LV(2), ")"
    lea rdi, LA(2)
    mov rsi, rax
    call stmt
    mov [r12+N_THEN], rax
    mov rbx, LV(2)
    JNE_ rbx, "else", .ifd
    lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    call stmt
    mov [r12+N_ELS], rax
    mov rbx, LV(2)
.ifd:
    mov rax, LV(1)
    mov [rax], rbx
    mov rax, r12
    RET_
.switch:
    mov edi, ND_SWITCH
    mov rsi, rbx
    call new_node
    mov r12, rax
    SKIPT [rbx+T_NEXT], "("
    lea rdi, LA(2)
    mov rsi, rax
    call expr
    mov [r12+N_COND], rax
    SKIPT LV(2), ")"
    mov rbx, rax
    mov rax, [current_switch]
    mov LV(3), rax
    mov [current_switch], r12
    mov rax, [brk_label]
    mov LV(4), rax
    call new_unique_name
    mov [brk_label], rax
    mov [r12+N_BRK], rax
    mov rdi, LV(1)
    mov rsi, rbx
    call stmt
    mov [r12+N_THEN], rax
    mov rax, LV(3)
    mov [current_switch], rax
    mov rax, LV(4)
    mov [brk_label], rax
    mov rax, r12
    RET_
.case:
    cmp qword [current_switch], 0
    jne .c1
    ERRT rbx, "case fuori da uno switch"
.c1:mov edi, ND_CASE
    mov rsi, rbx
    call new_node
    mov r12, rax
    lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    call const_expr
    mov [r12+N_BEGIN], rax
    mov [r12+N_END], rax
    mov rbx, LV(2)
    JNE_ rbx, "...", .c2
    lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    call const_expr
    mov [r12+N_END], rax
    mov rbx, LV(2)
.c2:SKIPT rbx, ":"
    mov rbx, rax
    call new_unique_name
    mov [r12+N_LABEL], rax
    mov rdi, LV(1)
    mov rsi, rbx
    call case_body
    mov [r12+N_LHS], rax
    mov rax, [current_switch]
    mov rcx, [rax+N_CASENEXT]
    mov [r12+N_CASENEXT], rcx
    mov [rax+N_CASENEXT], r12
    mov rax, r12
    RET_
.default:
    cmp qword [current_switch], 0
    jne .d1
    ERRT rbx, "default fuori da uno switch"
.d1:mov edi, ND_CASE
    mov rsi, rbx
    call new_node
    mov r12, rax
    SKIPT [rbx+T_NEXT], ":"
    mov rbx, rax
    call new_unique_name
    mov [r12+N_LABEL], rax
    mov rdi, LV(1)
    mov rsi, rbx
    call case_body
    mov [r12+N_LHS], rax
    mov rax, [current_switch]
    mov [rax+N_DEFCASE], r12
    mov rax, r12
    RET_
.for:
    mov edi, ND_FOR
    mov rsi, rbx
    call new_node
    mov r12, rax
    SKIPT [rbx+T_NEXT], "("
    mov rbx, rax
    call enter_scope
    call save_labels
    mov rdi, rbx
    call is_typename
    test eax, eax
    jz .fe
    sub rsp, VA_SIZE
    mov rdi, rsp
    xor eax, eax
    mov ecx, VA_SIZE / 8
    rep stosq
    lea rdi, LA(2)
    mov rsi, rbx
    mov rdx, rsp
    call declspec
    lea rdi, LA(2)
    mov rsi, LV(2)
    mov rdx, rax
    mov rcx, rsp
    call declaration
    add rsp, VA_SIZE
    mov [r12+N_INIT], rax
    jmp .fc
.fe:lea rdi, LA(2)
    mov rsi, rbx
    call expr_stmt
    mov [r12+N_INIT], rax
.fc:mov rbx, LV(2)
    JEQ rbx, ";", .fc2
    lea rdi, LA(2)
    mov rsi, rbx
    call expr
    mov [r12+N_COND], rax
    mov rbx, LV(2)
.fc2:
    SKIPT rbx, ";"
    mov rbx, rax
    JEQ rbx, ")", .fi2
    lea rdi, LA(2)
    mov rsi, rbx
    call expr
    mov [r12+N_INC], rax
    mov rbx, LV(2)
.fi2:
    SKIPT rbx, ")"
    mov rdi, LV(1)
    mov rsi, rax
    call stmt
    mov [r12+N_THEN], rax
    call leave_scope
    call restore_labels
    mov rax, r12
    RET_
.while:
    mov edi, ND_FOR
    mov rsi, rbx
    call new_node
    mov r12, rax
    SKIPT [rbx+T_NEXT], "("
    lea rdi, LA(2)
    mov rsi, rax
    call expr
    mov [r12+N_COND], rax
    SKIPT LV(2), ")"
    mov rbx, rax
    call save_labels
    mov rdi, LV(1)
    mov rsi, rbx
    call stmt
    mov [r12+N_THEN], rax
    call restore_labels
    mov rax, r12
    RET_
.do:
    mov edi, ND_DO
    mov rsi, rbx
    call new_node
    mov r12, rax
    call save_labels
    lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    call stmt
    mov [r12+N_THEN], rax
    call restore_labels
    SKIPT LV(2), "while"
    SKIPT rax, "("
    lea rdi, LA(2)
    mov rsi, rax
    call expr
    mov [r12+N_COND], rax
    SKIPT LV(2), ")"
    SKIPT rax, ";"
    mov rcx, LV(1)
    mov [rcx], rax
    mov rax, r12
    RET_
.asm:
    mov rdi, LV(1)
    mov rsi, rbx
    call asm_stmt
    RET_
.goto:
    JNE_ [rbx+T_NEXT], "*", .g1
    mov edi, ND_GOTO_EXPR
    mov rsi, rbx
    call new_node
    mov r12, rax
    lea rdi, LA(2)
    mov rax, [rbx+T_NEXT]
    mov rsi, [rax+T_NEXT]
    call expr
    mov [r12+N_LHS], rax
    SKIPT LV(2), ";"
    mov rcx, LV(1)
    mov [rcx], rax
    mov rax, r12
    RET_
.g1:mov edi, ND_GOTO
    mov rsi, rbx
    call new_node
    mov r12, rax
    mov rdi, [rbx+T_NEXT]
    call get_ident
    mov [r12+N_LABEL], rax
    mov rax, [gotos]
    mov [r12+N_GOTONEXT], rax
    mov [gotos], r12
    mov rax, [rbx+T_NEXT]
    SKIPT [rax+T_NEXT], ";"
    mov rcx, LV(1)
    mov [rcx], rax
    mov rax, r12
    RET_
.break:
    mov rax, [brk_label]
    test rax, rax
    jnz .b1
    ERRT rbx, "break fuori da un ciclo o da uno switch"
.b1:mov edi, ND_GOTO
    mov rsi, rbx
    call new_node
    mov rcx, [brk_label]
    mov [rax+N_ULABEL], rcx
    mov r12, rax
    SKIPT [rbx+T_NEXT], ";"
    mov rcx, LV(1)
    mov [rcx], rax
    mov rax, r12
    RET_
.continue:
    mov rax, [cont_label]
    test rax, rax
    jnz .k1
    ERRT rbx, "continue fuori da un ciclo"
.k1:mov edi, ND_GOTO
    mov rsi, rbx
    call new_node
    mov rcx, [cont_label]
    mov [rax+N_ULABEL], rcx
    mov r12, rax
    SKIPT [rbx+T_NEXT], ";"
    mov rcx, LV(1)
    mov [rcx], rax
    mov rax, r12
    RET_
.label:
    mov edi, ND_LABEL
    mov rsi, rbx
    call new_node
    mov r12, rax
    mov rdi, [rbx+T_LOC]
    mov rsi, [rbx+T_LEN]
    call strndup_
    mov [r12+N_LABEL], rax
    call new_unique_name
    mov [r12+N_ULABEL], rax
    mov rax, [rbx+T_NEXT]
    mov rdi, [rax+T_NEXT]
    call skip_attrs
    mov rdi, LV(1)
    mov rsi, rax
    call case_body
    mov [r12+N_LHS], rax
    mov rax, [labels]
    mov [r12+N_GOTONEXT], rax
    mov [labels], r12
    mov rax, r12
    RET_
.block:
    mov rdi, LV(1)
    mov rsi, [rbx+T_NEXT]
    call compound_stmt
    RET_

; save_labels / restore_labels: nuove etichette di break e continue
; (il nodo e' in r12; i vecchi valori nello stack del chiamante: LV(5), LV(6))
save_labels:
    mov rax, [brk_label]
    mov LV(5), rax
    mov rax, [cont_label]
    mov LV(6), rax
    call new_unique_name
    mov [brk_label], rax
    mov [r12+N_BRK], rax
    call new_unique_name
    mov [cont_label], rax
    mov [r12+N_CONT], rax
    ret
restore_labels:
    mov rax, LV(5)
    mov [brk_label], rax
    mov rax, LV(6)
    mov [cont_label], rax
    ret

; case_body(&rest, tok): istruzione dopo un'etichetta (anche "}" o una dichiarazione)
FN case_body, 2
    mov LV(1), rdi
    mov rbx, rsi
    JNE_ rbx, "}", .n1
    ; etichetta alla fine del blocco (C23): istruzione vuota
    mov edi, ND_BLOCK
    mov rsi, rbx
    call new_node
    mov rcx, LV(1)
    mov [rcx], rbx
    RET_
.n1:mov rdi, rbx
    call is_typename
    test eax, eax
    jz .st
    JEQ [rbx+T_NEXT], ":", .st
    ; dichiarazione dopo un'etichetta (C23): la tratta come blocco nello stesso ambito
    sub rsp, VA_SIZE
    mov rdi, rsp
    xor eax, eax
    mov ecx, VA_SIZE / 8
    rep stosq
    lea rdi, LA(2)
    mov rsi, rbx
    mov rdx, rsp
    call declspec
    mov rdi, LV(1)
    mov rsi, LV(2)
    mov rdx, rax
    mov rcx, rsp
    call declaration
    add rsp, VA_SIZE
    RET_
.st:mov rdi, LV(1)
    mov rsi, rbx
    call stmt
    RET_

; compound_stmt(&rest, tok)
FN compound_stmt, 6
    mov LV(1), rdi
    mov rbx, rsi
    mov edi, ND_BLOCK
    mov rsi, rbx
    call new_node
    mov r15, rax
    mov LV(2), 0
    lea r12, LA(2)
    sub r12, N_NEXT
    call enter_scope
.l: JEQ rbx, "}", .d
    cmp qword [rbx+T_KIND], TK_EOF
    jne .l0
    ERRT rbx, "manca '}'"
.l0:mov rdi, rbx
    call pragma_pack
    cmp rax, rbx
    je .l1
    mov rbx, rax
    jmp .l
.l1:JNE_ rbx, "_Static_assert", .l2
    mov rdi, rbx
    call static_assert_
    mov rbx, rax
    jmp .l
.l2:JNE_ rbx, "__label__", .l3
.lb:mov rbx, [rbx+T_NEXT]
    JNE_ rbx, ";", .lb
    mov rbx, [rbx+T_NEXT]
    jmp .l
.l3:mov rdi, rbx
    call is_typename
    test eax, eax
    jz .stmt
    JEQ [rbx+T_NEXT], ":", .stmt
    sub rsp, VA_SIZE
    mov rdi, rsp
    xor eax, eax
    mov ecx, VA_SIZE / 8
    rep stosq
    mov r14, rsp
    lea rdi, LA(3)
    mov rsi, rbx
    mov rdx, r14
    call declspec
    mov r13, rax
    mov rbx, LV(3)
    cmp qword [r14+VA_TYPEDEF], 0
    je .nt
    mov rdi, rbx
    mov rsi, r13
    call parse_typedef
    mov rbx, rax
    add rsp, VA_SIZE
    jmp .l
.nt:mov rdi, rbx
    call is_function_tok
    test eax, eax
    jz .nf
    mov rdi, rbx
    mov rsi, r13
    mov rdx, r14
    call function_def
    mov rbx, rax
    add rsp, VA_SIZE
    jmp .l
.nf:cmp qword [r14+VA_EXTERN], 0
    je .nx
    mov rdi, rbx
    mov rsi, r13
    mov rdx, r14
    call global_variable
    mov rbx, rax
    add rsp, VA_SIZE
    jmp .l
.nx:lea rdi, LA(3)
    mov rsi, rbx
    mov rdx, r13
    mov rcx, r14
    call declaration
    add rsp, VA_SIZE
    mov rbx, LV(3)
    jmp .add
.stmt:
    lea rdi, LA(3)
    mov rsi, rbx
    call stmt
    mov rbx, LV(3)
.add:
    mov [r12+N_NEXT], rax
    mov r12, rax
    mov rdi, rax
    call add_type
    jmp .l
.d: call leave_scope
    mov rax, LV(2)
    mov [r15+N_BODY], rax
    mov rax, [rbx+T_NEXT]
    mov rcx, LV(1)
    mov [rcx], rax
    mov rax, r15
    RET_

; expr_stmt(&rest, tok)
FN expr_stmt, 2
    mov LV(1), rdi
    mov rbx, rsi
    JNE_ rbx, ";", .e
    mov rax, [rbx+T_NEXT]
    mov rcx, LV(1)
    mov [rcx], rax
    mov edi, ND_BLOCK
    mov rsi, rbx
    call new_node
    RET_
.e: mov edi, ND_EXPR_STMT
    mov rsi, rbx
    call new_node
    mov r12, rax
    lea rdi, LA(2)
    mov rsi, rbx
    call expr
    mov [r12+N_LHS], rax
    SKIPT LV(2), ";"
    mov rcx, LV(1)
    mov [rcx], rax
    mov rax, r12
    RET_

; expr(&rest, tok)
FN expr, 2
    mov LV(1), rdi
    lea rdi, LA(2)
    call assign
    mov r12, rax
    mov rbx, LV(2)
    JNE_ rbx, ",", .d
    mov rdi, LV(1)
    mov rsi, [rbx+T_NEXT]
    call expr
    mov edi, ND_COMMA
    mov rsi, r12
    mov rdx, rax
    mov rcx, rbx
    call new_binary
    RET_
.d: mov rax, LV(1)
    mov [rax], rbx
    mov rax, r12
    RET_

; ---------------------------------------------------------------------------
; to_assign(binary): A op= B
FN to_assign, 2
    mov rbx, rdi
    mov rdi, [rbx+N_LHS]
    call add_type
    mov rdi, [rbx+N_RHS]
    call add_type
    mov r12, [rbx+N_TOK]
    mov rax, [rbx+N_LHS]
    cmp qword [rax+N_KIND], ND_MEMBER
    jne .nm
    ; A.x op= C -> tmp = &A, (*tmp).x = (*tmp).x op C
    mov rax, [rax+N_LHS]
    mov rdi, [rax+N_TY]
    call pointer_to
    LSTR rdi, ""
    mov rsi, rax
    call new_lvar
    mov r13, rax
    mov rdi, r13
    mov rsi, r12
    call new_var_node
    mov r14, rax
    mov rax, [rbx+N_LHS]
    mov edi, ND_ADDR
    mov rsi, [rax+N_LHS]
    mov rdx, r12
    call new_unary
    mov edi, ND_ASSIGN
    mov rsi, r14
    mov rdx, rax
    mov rcx, r12
    call new_binary
    mov LV(1), rax              ; expr1
    call .mem_of_tmp
    mov LV(2), rax              ; expr2
    call .mem_of_tmp
    mov edi, [rbx+N_KIND]
    mov rsi, rax
    mov rdx, [rbx+N_RHS]
    mov rcx, r12
    call new_binary
    mov edi, ND_ASSIGN
    mov rsi, LV(2)
    mov rdx, rax
    mov rcx, r12
    call new_binary
    mov edi, ND_COMMA
    mov rsi, LV(1)
    mov rdx, rax
    mov rcx, r12
    call new_binary
    RET_
.mem_of_tmp:
    mov rdi, r13
    mov rsi, r12
    call new_var_node
    mov edi, ND_DEREF
    mov rsi, rax
    mov rdx, r12
    call new_unary
    mov edi, ND_MEMBER
    mov rsi, rax
    mov rdx, r12
    call new_unary
    mov rcx, [rbx+N_LHS]
    mov rcx, [rcx+N_MEMBER]
    mov [rax+N_MEMBER], rcx
    ret
.nm:
    mov rax, [rbx+N_LHS]
    mov rax, [rax+N_TY]
    cmp qword [rax+Y_ATOMIC], 0
    jne .atomic
.plain:
    ; tmp = &A, *tmp = *tmp op B
    mov rax, [rbx+N_LHS]
    mov rdi, [rax+N_TY]
    call pointer_to
    LSTR rdi, ""
    mov rsi, rax
    call new_lvar
    mov r13, rax
    mov rdi, r13
    mov rsi, r12
    call new_var_node
    mov r14, rax
    mov edi, ND_ADDR
    mov rsi, [rbx+N_LHS]
    mov rdx, r12
    call new_unary
    mov edi, ND_ASSIGN
    mov rsi, r14
    mov rdx, rax
    mov rcx, r12
    call new_binary
    mov LV(1), rax
    call .deref_tmp
    mov LV(2), rax
    call .deref_tmp
    mov edi, [rbx+N_KIND]
    mov rsi, rax
    mov rdx, [rbx+N_RHS]
    mov rcx, r12
    call new_binary
    mov edi, ND_ASSIGN
    mov rsi, LV(2)
    mov rdx, rax
    mov rcx, r12
    call new_binary
    mov edi, ND_COMMA
    mov rsi, LV(1)
    mov rdx, rax
    mov rcx, r12
    call new_binary
    RET_
.deref_tmp:
    mov rdi, r13
    mov rsi, r12
    call new_var_node
    mov edi, ND_DEREF
    mov rsi, rax
    mov rdx, r12
    call new_unary
    ret
.atomic:
    ; ({ T *addr = &A; T2 val = B; T old = *addr; T new;
    ;    do new = old op val; while (!cas(addr, &old, new)); new; })
    mov rax, [rbx+N_LHS]
    mov rdi, [rax+N_TY]
    call pointer_to
    LSTR rdi, ""
    mov rsi, rax
    call new_lvar
    mov r13, rax                ; addr
    mov rax, [rbx+N_RHS]
    LSTR rdi, ""
    mov rsi, [rax+N_TY]
    call new_lvar
    mov r14, rax                ; val
    mov rax, [rbx+N_LHS]
    LSTR rdi, ""
    mov rsi, [rax+N_TY]
    call new_lvar
    mov r15, rax                ; old
    mov rax, [rbx+N_LHS]
    LSTR rdi, ""
    mov rsi, [rax+N_TY]
    call new_lvar
    mov LV(3), rax              ; new
    ; addr = &A
    mov edi, ND_ADDR
    mov rsi, [rbx+N_LHS]
    mov rdx, r12
    call new_unary
    mov rdi, r13
    mov rsi, rax
    call .assign_stmt
    mov LV(4), rax              ; testa
    mov LV(5), rax              ; cur
    ; val = B
    mov rdi, r14
    mov rsi, [rbx+N_RHS]
    call .assign_stmt
    mov rcx, LV(5)
    mov [rcx+N_NEXT], rax
    mov LV(5), rax
    ; old = *addr
    mov rdi, r13
    mov rsi, r12
    call new_var_node
    mov edi, ND_DEREF
    mov rsi, rax
    mov rdx, r12
    call new_unary
    mov rdi, r15
    mov rsi, rax
    call .assign_stmt
    mov rcx, LV(5)
    mov [rcx+N_NEXT], rax
    mov LV(5), rax
    ; ciclo
    mov edi, ND_DO
    mov rsi, r12
    call new_node
    mov LV(6), rax
    call new_unique_name
    mov rcx, LV(6)
    mov [rcx+N_BRK], rax
    call new_unique_name
    mov rcx, LV(6)
    mov [rcx+N_CONT], rax
    ; new = old op val
    mov rdi, r15
    mov rsi, r12
    call new_var_node
    push rax
    mov rdi, r14
    mov rsi, r12
    call new_var_node
    pop rsi
    mov edi, [rbx+N_KIND]
    mov rdx, rax
    mov rcx, r12
    call new_binary
    mov rdi, LV(3)
    mov rsi, rax
    call .assign_stmt
    push rax
    mov edi, ND_BLOCK
    mov rsi, r12
    call new_node
    pop rcx
    mov [rax+N_BODY], rcx
    mov rcx, LV(6)
    mov [rcx+N_THEN], rax
    ; cas
    mov edi, ND_CAS
    mov rsi, r12
    call new_node
    mov qword [rax+N_VAL], 2
    push rax
    mov rdi, r13
    mov rsi, r12
    call new_var_node
    mov rcx, [rsp]
    mov [rcx+N_COND], rax
    mov rdi, r15
    mov rsi, r12
    call new_var_node
    mov edi, ND_ADDR
    mov rsi, rax
    mov rdx, r12
    call new_unary
    mov rcx, [rsp]
    mov [rcx+N_THEN], rax
    mov rdi, LV(3)
    mov rsi, r12
    call new_var_node
    mov rcx, [rsp]
    mov [rcx+N_ELS], rax
    pop rsi
    mov edi, ND_NOT
    mov rdx, r12
    call new_unary
    mov rcx, LV(6)
    mov [rcx+N_COND], rax
    mov rcx, LV(5)
    mov rax, LV(6)
    mov [rcx+N_NEXT], rax
    mov LV(5), rax
    ; new;
    mov rdi, LV(3)
    mov rsi, r12
    call new_var_node
    mov edi, ND_EXPR_STMT
    mov rsi, rax
    mov rdx, r12
    call new_unary
    mov rcx, LV(5)
    mov [rcx+N_NEXT], rax
    mov edi, ND_STMT_EXPR
    mov rsi, r12
    call new_node
    mov rcx, LV(4)
    mov [rax+N_BODY], rcx
    RET_
; .assign_stmt(var, expr) -> ND_EXPR_STMT(var = expr)
.assign_stmt:
    push rsi
    mov rsi, r12
    call new_var_node
    pop rdx
    mov edi, ND_ASSIGN
    mov rsi, rax
    mov rcx, r12
    call new_binary
    mov edi, ND_EXPR_STMT
    mov rsi, rax
    mov rdx, r12
    call new_unary
    ret

; assign(&rest, tok)
section .rodata
asg_ops:
    db "+=",0,ND_ADD
    db "-=",0,ND_SUB
    db "*=",0,ND_MUL
    db "/=",0,ND_DIV
    db "%=",0,ND_MOD
    db "&=",0,ND_BITAND
    db "|=",0,ND_BITOR
    db "^=",0,ND_BITXOR
    db "<<=",ND_SHL
    db ">>=",ND_SHR
    db 0
section .text
FN assign, 3
    mov LV(1), rdi
    lea rdi, LA(2)
    call conditional
    mov r12, rax
    mov rbx, LV(2)
    cmp qword [rbx+T_KIND], TK_PUNCT
    jne .d
    JNE_ rbx, "=", .ops
    mov rdi, LV(1)
    mov rsi, [rbx+T_NEXT]
    call assign
    mov edi, ND_ASSIGN
    mov rsi, r12
    mov rdx, rax
    mov rcx, rbx
    call new_binary
    RET_
.ops:
    ; operatori composti: 3 byte di testo (con zero) + 1 di tipo
    cmp qword [rbx+T_LEN], 2
    jb .d
    lea r13, [asg_ops]
.ol:cmp byte [r13], 0
    je .d
    mov rdi, rbx
    lea rsi, [rel tmp_op]
    mov eax, [r13]
    and eax, 0xffffff
    mov [rsi], eax
    mov byte [rsi+3], 0
    call equal
    test eax, eax
    jnz .of
    add r13, 4
    jmp .ol
.of:movzx r14d, byte [r13+3]
    mov rdi, LV(1)
    mov rsi, [rbx+T_NEXT]
    call assign
    mov r15, rax
    cmp r14, ND_ADD
    jne .o2
    mov rdi, r12
    mov rsi, r15
    mov rdx, rbx
    call new_add
    jmp .o4
.o2:cmp r14, ND_SUB
    jne .o3
    mov rdi, r12
    mov rsi, r15
    mov rdx, rbx
    call new_sub
    jmp .o4
.o3:mov rdi, r14
    mov rsi, r12
    mov rdx, r15
    mov rcx, rbx
    call new_binary
.o4:mov rdi, rax
    call to_assign
    RET_
.d: mov rax, LV(1)
    mov [rax], rbx
    mov rax, r12
    RET_
section .bss
tmp_op: resb 8
section .text

; conditional(&rest, tok)
FN conditional, 3
    mov LV(1), rdi
    lea rdi, LA(2)
    call logor
    mov r12, rax
    mov rbx, LV(2)
    JEQ rbx, "?", .q
    mov rax, LV(1)
    mov [rax], rbx
    mov rax, r12
    RET_
.q: JNE_ [rbx+T_NEXT], ":", .full
    ; a ?: b  ->  tmp = a, tmp ? tmp : b
    mov rdi, r12
    call add_type
    LSTR rdi, ""
    mov rsi, [r12+N_TY]
    call new_lvar
    mov r13, rax
    mov rdi, r13
    mov rsi, rbx
    call new_var_node
    mov edi, ND_ASSIGN
    mov rsi, rax
    mov rdx, r12
    mov rcx, rbx
    call new_binary
    mov r14, rax
    mov edi, ND_COND
    mov rsi, rbx
    call new_node
    mov r15, rax
    mov rdi, r13
    mov rsi, rbx
    call new_var_node
    mov [r15+N_COND], rax
    mov rdi, r13
    mov rsi, rbx
    call new_var_node
    mov [r15+N_THEN], rax
    mov rax, [rbx+T_NEXT]
    mov rdi, LV(1)
    mov rsi, [rax+T_NEXT]
    call conditional
    mov [r15+N_ELS], rax
    mov edi, ND_COMMA
    mov rsi, r14
    mov rdx, r15
    mov rcx, rbx
    call new_binary
    RET_
.full:
    mov edi, ND_COND
    mov rsi, rbx
    call new_node
    mov r13, rax
    mov [r13+N_COND], r12
    lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    call expr
    mov [r13+N_THEN], rax
    SKIPT LV(2), ":"
    mov rdi, LV(1)
    mov rsi, rax
    call conditional
    mov [r13+N_ELS], rax
    mov rax, r13
    RET_

; livelli binari associativi a sinistra
; LEVEL nome, inferiore, "op1", kind1 [, "op2", kind2 [, "op3", kind3]]
%macro LEVEL 4-8
FN %1, 3
    mov LV(1), rdi
    lea rdi, LA(2)
    call %2
    mov r12, rax
.l: mov rbx, LV(2)
    cmp qword [rbx+T_KIND], TK_PUNCT
    jne .d
    mov r13d, %4
    JEQ rbx, %3, .op
%if %0 >= 6
    mov r13d, %6
    JEQ rbx, %5, .op
%endif
%if %0 >= 8
    mov r13d, %8
    JEQ rbx, %7, .op
%endif
.d: mov rax, LV(1)
    mov [rax], rbx
    mov rax, r12
    RET_
.op:lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    call %2
    mov rdi, r13
    mov rsi, r12
    mov rdx, rax
    mov rcx, rbx
    call new_binary
    mov r12, rax
    jmp .l
%endmacro

LEVEL logor, logand, "||", ND_LOGOR
LEVEL logand, bitor_, "&&", ND_LOGAND
LEVEL bitor_, bitxor_, "|", ND_BITOR
LEVEL bitxor_, bitand_, "^", ND_BITXOR
LEVEL bitand_, equality, "&", ND_BITAND
LEVEL equality, relational, "==", ND_EQ, "!=", ND_NE
LEVEL shift, add_, "<<", ND_SHL, ">>", ND_SHR
LEVEL mul, cast_, "*", ND_MUL, "/", ND_DIV, "%", ND_MOD

; relational: > e >= scambiano gli operandi
FN relational, 3
    mov LV(1), rdi
    lea rdi, LA(2)
    call shift
    mov r12, rax
.l: mov rbx, LV(2)
    cmp qword [rbx+T_KIND], TK_PUNCT
    jne .d
    mov r13d, ND_LT
    xor r14d, r14d
    JEQ rbx, "<", .op
    mov r13d, ND_LE
    JEQ rbx, "<=", .op
    mov r14d, 1
    mov r13d, ND_LT
    JEQ rbx, ">", .op
    mov r13d, ND_LE
    JEQ rbx, ">=", .op
.d: mov rax, LV(1)
    mov [rax], rbx
    mov rax, r12
    RET_
.op:lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    call shift
    mov rdi, r13
    mov rsi, r12
    mov rdx, rax
    test r14, r14
    jz .o
    xchg rsi, rdx
.o: mov rcx, rbx
    call new_binary
    mov r12, rax
    jmp .l

; add_(&rest, tok)
FN add_, 3
    mov LV(1), rdi
    lea rdi, LA(2)
    call mul
    mov r12, rax
.l: mov rbx, LV(2)
    cmp qword [rbx+T_KIND], TK_PUNCT
    jne .d
    JEQ rbx, "+", .p
    JEQ rbx, "-", .m
.d: mov rax, LV(1)
    mov [rax], rbx
    mov rax, r12
    RET_
.p: lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    call mul
    mov rdi, r12
    mov rsi, rax
    mov rdx, rbx
    call new_add
    mov r12, rax
    jmp .l
.m: lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    call mul
    mov rdi, r12
    mov rsi, rax
    mov rdx, rbx
    call new_sub
    mov r12, rax
    jmp .l

; new_add(lhs, rhs, tok): aritmetica dei puntatori
FN new_add, 0
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rdi, rbx
    call add_type
    mov rdi, r12
    call add_type
    mov rdi, [rbx+N_TY]
    call is_numeric
    test eax, eax
    jz .ptr
    mov rdi, [r12+N_TY]
    call is_numeric
    test eax, eax
    jz .ptr
    mov edi, ND_ADD
    mov rsi, rbx
    mov rdx, r12
    mov rcx, r13
    call new_binary
    RET_
.ptr:
    mov rax, [rbx+N_TY]
    mov rcx, [r12+N_TY]
    cmp qword [rax+Y_BASE], 0
    je .sw
    cmp qword [rcx+Y_BASE], 0
    je .ok
    ERRT r13, "operandi non validi"
.sw:cmp qword [rcx+Y_BASE], 0
    jne .sw2
    ERRT r13, "operandi non validi"
.sw2:
    xchg rbx, r12
.ok:mov rax, [rbx+N_TY]
    mov rax, [rax+Y_BASE]
    cmp qword [rax+Y_KIND], TY_VLA
    jne .nv
    mov rdi, [rax+Y_VLASIZE]
    mov rsi, r13
    call new_var_node
    jmp .mul
.nv:mov rdi, [rax+Y_SIZE]
    cmp rdi, 0
    jg .nv2
    mov edi, 1                  ; void* e funzioni: un byte (come gcc)
.nv2:
    mov rsi, r13
    call new_long
.mul:
    mov edi, ND_MUL
    mov rsi, r12
    mov rdx, rax
    mov rcx, r13
    call new_binary
    mov edi, ND_ADD
    mov rsi, rbx
    mov rdx, rax
    mov rcx, r13
    call new_binary
    RET_

; new_sub(lhs, rhs, tok)
FN new_sub, 0
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rdi, rbx
    call add_type
    mov rdi, r12
    call add_type
    mov rdi, [rbx+N_TY]
    call is_numeric
    test eax, eax
    jz .ptr
    mov rdi, [r12+N_TY]
    call is_numeric
    test eax, eax
    jz .ptr
    mov edi, ND_SUB
    mov rsi, rbx
    mov rdx, r12
    mov rcx, r13
    call new_binary
    RET_
.ptr:
    mov rax, [rbx+N_TY]
    mov r14, [rax+Y_BASE]
    test r14, r14
    jz .bad
    mov rdi, [r12+N_TY]
    call is_integer
    test eax, eax
    jz .pp
    ; ptr - num
    cmp qword [r14+Y_KIND], TY_VLA
    jne .nv
    mov rdi, [r14+Y_VLASIZE]
    mov rsi, r13
    call new_var_node
    jmp .m
.nv:mov rdi, [r14+Y_SIZE]
    cmp rdi, 0
    jg .nv2
    mov edi, 1
.nv2:
    mov rsi, r13
    call new_long
.m: mov edi, ND_MUL
    mov rsi, r12
    mov rdx, rax
    mov rcx, r13
    call new_binary
    mov rdi, rax
    push rax
    call add_type
    pop rdx
    mov edi, ND_SUB
    mov rsi, rbx
    mov rcx, r13
    call new_binary
    mov rcx, [rbx+N_TY]
    mov [rax+N_TY], rcx
    RET_
.pp:mov rax, [r12+N_TY]
    cmp qword [rax+Y_BASE], 0
    je .bad
    ; ptr - ptr: quanti elementi
    mov edi, ND_SUB
    mov rsi, rbx
    mov rdx, r12
    mov rcx, r13
    call new_binary
    mov rcx, [ty_long]
    mov [rax+N_TY], rcx
    mov r15, rax
    cmp qword [r14+Y_KIND], TY_VLA
    jne .pp1
    mov rdi, [r14+Y_VLASIZE]
    mov rsi, r13
    call new_var_node
    jmp .pp2
.pp1:
    mov rdi, [r14+Y_SIZE]
    cmp rdi, 0
    jg .pp3
    mov edi, 1
.pp3:
    mov rsi, r13
    call new_long
.pp2:
    mov edi, ND_DIV
    mov rsi, r15
    mov rdx, rax
    mov rcx, r13
    call new_binary
    RET_
.bad:
    ERRT r13, "operandi non validi"

; cast_(&rest, tok)
FN cast_, 3
    mov LV(1), rdi
    mov rbx, rsi
    JNE_ rbx, "(", .u
    mov rdi, [rbx+T_NEXT]
    call is_typename
    test eax, eax
    jz .u
    lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    call typename_
    mov r12, rax
    SKIPT LV(2), ")"
    mov r13, rax
    JNE_ r13, "{", .c
    mov rdi, LV(1)
    mov rsi, rbx
    call unary
    RET_
.c: mov rdi, LV(1)
    mov rsi, r13
    call cast_
    mov rdi, rax
    mov rsi, r12
    call new_cast
    mov [rax+N_TOK], rbx
    RET_
.u: mov rdi, LV(1)
    mov rsi, rbx
    call unary
    RET_

; unary(&rest, tok)
FN unary, 3
    mov LV(1), rdi
    mov rbx, rsi
    cmp qword [rbx+T_KIND], TK_PUNCT
    jne .post
    JEQ rbx, "+", .plus
    JEQ rbx, "-", .neg
    JEQ rbx, "&", .addr
    JEQ rbx, "*", .deref
    JEQ rbx, "!", .not
    JEQ rbx, "~", .bitnot
    JEQ rbx, "++", .inc
    JEQ rbx, "--", .dec
    JEQ rbx, "&&", .lval
.post:
    mov rdi, LV(1)
    mov rsi, rbx
    call postfix
    RET_
.plus:
    mov rdi, LV(1)
    mov rsi, [rbx+T_NEXT]
    call cast_
    ; +x promuove gli interi piccoli
    mov r12, rax
    mov rdi, rax
    call add_type
    mov rax, [r12+N_TY]
    mov rdi, rax
    call is_integer
    test eax, eax
    jz .pl
    mov rax, [r12+N_TY]
    cmp qword [rax+Y_SIZE], 4
    jae .pl
    mov rdi, r12
    mov rsi, [ty_int]
    call new_cast
    RET_
.pl:mov rax, r12
    RET_
.neg:
    mov rdi, LV(1)
    mov rsi, [rbx+T_NEXT]
    call cast_
    mov edi, ND_NEG
    jmp .un
.not:
    mov rdi, LV(1)
    mov rsi, [rbx+T_NEXT]
    call cast_
    mov edi, ND_NOT
    jmp .un
.bitnot:
    mov rdi, LV(1)
    mov rsi, [rbx+T_NEXT]
    call cast_
    ; ~ promuove gli interi piccoli
    mov r12, rax
    mov rdi, rax
    call add_type
    mov rax, [r12+N_TY]
    cmp qword [rax+Y_SIZE], 4
    jae .bn
    mov rdi, r12
    mov rsi, [ty_int]
    call new_cast
    mov r12, rax
.bn:mov rax, r12
    mov edi, ND_BITNOT
.un:mov rsi, rax
    mov rdx, rbx
    call new_unary
    RET_
.addr:
    mov rdi, LV(1)
    mov rsi, [rbx+T_NEXT]
    call cast_
    mov r12, rax
    mov rdi, rax
    call add_type
    cmp qword [r12+N_KIND], ND_MEMBER
    jne .a1
    mov rax, [r12+N_MEMBER]
    cmp qword [rax+M_ISBF], 0
    je .a1
    ERRT rbx, "non si puo' prendere l'indirizzo di un campo di bit"
.a1:mov edi, ND_ADDR
    mov rsi, r12
    mov rdx, rbx
    call new_unary
    RET_
.deref:
    mov rdi, LV(1)
    mov rsi, [rbx+T_NEXT]
    call cast_
    mov r12, rax
    mov rdi, rax
    call add_type
    mov rax, [r12+N_TY]
    cmp qword [rax+Y_KIND], TY_FUNC
    jne .d1
    mov rax, r12
    RET_
.d1:mov edi, ND_DEREF
    mov rsi, r12
    mov rdx, rbx
    call new_unary
    RET_
.inc:
    mov rdi, LV(1)
    mov rsi, [rbx+T_NEXT]
    call unary
    mov r12, rax
    mov edi, 1
    jmp .incdec
.dec:
    mov rdi, LV(1)
    mov rsi, [rbx+T_NEXT]
    call unary
    mov r12, rax
    mov edi, 1
    mov rsi, rbx
    call new_num
    mov rdi, r12
    mov rsi, rax
    mov rdx, rbx
    call new_sub
    mov rdi, rax
    call to_assign
    RET_
.incdec:
    mov rsi, rbx
    call new_num
    mov rdi, r12
    mov rsi, rax
    mov rdx, rbx
    call new_add
    mov rdi, rax
    call to_assign
    RET_
.lval:
    mov edi, ND_LABEL_VAL
    mov rsi, rbx
    call new_node
    mov r12, rax
    mov rdi, [rbx+T_NEXT]
    call get_ident
    mov [r12+N_LABEL], rax
    mov rax, [gotos]
    mov [r12+N_GOTONEXT], rax
    mov [gotos], r12
    mov rax, [rbx+T_NEXT]
    mov rax, [rax+T_NEXT]
    mov rcx, LV(1)
    mov [rcx], rax
    mov rax, r12
    RET_

; new_inc_dec(node, tok, addend): A++ -> (typeof A)((A += 1) - 1)
FN new_inc_dec, 0
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    call add_type
    mov rdi, r13
    mov rsi, r12
    call new_num
    mov rdi, rbx
    mov rsi, rax
    mov rdx, r12
    call new_add
    mov rdi, rax
    call to_assign
    mov r14, rax
    mov rdi, r13
    neg rdi
    mov rsi, r12
    call new_num
    mov rdi, r14
    mov rsi, rax
    mov rdx, r12
    call new_add
    mov rdi, rax
    mov rsi, [rbx+N_TY]
    call new_cast
    RET_

; postfix(&rest, tok)
FN postfix, 4
    mov LV(1), rdi
    mov rbx, rsi
    JNE_ rbx, "(", .prim
    mov rdi, [rbx+T_NEXT]
    call is_typename
    test eax, eax
    jz .prim
    ; letterale composto
    lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    call typename_
    mov r12, rax
    SKIPT LV(2), ")"
    mov r13, rax
    mov rax, [scope]
    cmp qword [rax+SC_NEXT], 0
    jne .loc
    mov rdi, r12
    call new_anon_gvar
    mov r14, rax
    lea rdi, LA(2)
    mov rsi, r13
    mov rdx, r14
    call gvar_initializer
    mov rdi, r14
    mov rsi, rbx
    call new_var_node
    mov r12, rax
    jmp .tail
.loc:
    LSTR rdi, ""
    mov rsi, r12
    call new_lvar
    mov r14, rax
    lea rdi, LA(2)
    mov rsi, r13
    mov rdx, r14
    call lvar_initializer
    mov r15, rax
    mov rdi, r14
    mov rsi, r13
    call new_var_node
    mov edi, ND_COMMA
    mov rsi, r15
    mov rdx, rax
    mov rcx, rbx
    call new_binary
    mov r12, rax
    jmp .tail
.prim:
    lea rdi, LA(2)
    mov rsi, rbx
    call primary
    mov r12, rax
.tail:
    mov rbx, LV(2)
    cmp qword [rbx+T_KIND], TK_PUNCT
    jne .d
    JEQ rbx, "(", .call
    JEQ rbx, "[", .idx
    JEQ rbx, ".", .dot
    JEQ rbx, "->", .arrow
    JEQ rbx, "++", .pinc
    JEQ rbx, "--", .pdec
.d: mov rax, LV(1)
    mov [rax], rbx
    mov rax, r12
    RET_
.call:
    lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    mov rdx, r12
    call funcall
    mov r12, rax
    jmp .tail
.idx:
    lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    call expr
    mov r13, rax
    SKIPT LV(2), "]"
    mov LV(2), rax
    mov rdi, r12
    mov rsi, r13
    mov rdx, rbx
    call new_add
    mov edi, ND_DEREF
    mov rsi, rax
    mov rdx, rbx
    call new_unary
    mov r12, rax
    jmp .tail
.dot:
    mov rdi, r12
    mov rsi, [rbx+T_NEXT]
    call struct_ref
    mov r12, rax
    mov rax, [rbx+T_NEXT]
    mov rax, [rax+T_NEXT]
    mov LV(2), rax
    jmp .tail
.arrow:
    mov edi, ND_DEREF
    mov rsi, r12
    mov rdx, rbx
    call new_unary
    mov rdi, rax
    mov rsi, [rbx+T_NEXT]
    call struct_ref
    mov r12, rax
    mov rax, [rbx+T_NEXT]
    mov rax, [rax+T_NEXT]
    mov LV(2), rax
    jmp .tail
.pinc:
    mov rdi, r12
    mov rsi, rbx
    mov edx, 1
    call new_inc_dec
    mov r12, rax
    mov rax, [rbx+T_NEXT]
    mov LV(2), rax
    jmp .tail
.pdec:
    mov rdi, r12
    mov rsi, rbx
    mov rdx, -1
    call new_inc_dec
    mov r12, rax
    mov rax, [rbx+T_NEXT]
    mov LV(2), rax
    jmp .tail

; funcall(&rest, tok, fn)
FN funcall, 4
    mov LV(1), rdi
    mov rbx, rsi
    mov r12, rdx
    mov rdi, r12
    call add_type
    mov rax, [r12+N_TY]
    cmp qword [rax+Y_KIND], TY_FUNC
    je .f
    cmp qword [rax+Y_KIND], TY_PTR
    jne .nf
    mov rax, [rax+Y_BASE]
    cmp qword [rax+Y_KIND], TY_FUNC
    je .f
.nf:ERRT [r12+N_TOK], "non e' una funzione"
.f: mov r13, rax                ; tipo funzione
    mov r14, [r13+Y_PARAMS]     ; param
    mov LV(3), 0                ; testa argomenti
    lea r15, LA(3)
    sub r15, N_NEXT
.l: JEQ rbx, ")", .ld
    lea rax, LA(3)
    sub rax, N_NEXT
    cmp r15, rax
    je .a
    SKIPT rbx, ","
    mov rbx, rax
.a: lea rdi, LA(2)
    mov rsi, rbx
    call assign
    mov LV(4), rax
    mov rdi, rax
    call add_type
    mov rbx, LV(2)
    test r14, r14
    jnz .p
    cmp qword [r13+Y_VARIADIC], 0
    jne .v
    ERRT rbx, "troppi argomenti"
.p: mov rax, [r14+Y_KIND]
    cmp rax, TY_STRUCT
    je .p2
    cmp rax, TY_UNION
    je .p2
    mov rdi, LV(4)
    mov rsi, r14
    call new_cast
    mov LV(4), rax
.p2:mov r14, [r14+Y_NEXT]
    jmp .add
.v: mov rax, LV(4)
    mov rax, [rax+N_TY]
    cmp qword [rax+Y_KIND], TY_FLOAT
    jne .v2
    mov rdi, LV(4)
    mov rsi, [ty_double]
    call new_cast
    mov LV(4), rax
    jmp .add
.v2:; promozioni degli interi piccoli e degli array/funzioni
    mov rcx, [rax+Y_KIND]
    cmp rcx, TY_ARRAY
    je .v3
    cmp rcx, TY_FUNC
    je .v4
    mov rdi, rax
    call is_integer
    test eax, eax
    jz .add
    mov rax, LV(4)
    mov rax, [rax+N_TY]
    cmp qword [rax+Y_SIZE], 4
    jae .add
    mov rdi, LV(4)
    mov rsi, [ty_int]
    call new_cast
    mov LV(4), rax
    jmp .add
.v3:mov rdi, [rax+Y_BASE]
    call pointer_to
    jmp .v5
.v4:mov rdi, rax
    call pointer_to
.v5:mov rdi, LV(4)
    mov rsi, rax
    call new_cast
    mov LV(4), rax
.add:
    mov rax, LV(4)
    mov [r15+N_NEXT], rax
    mov r15, rax
    jmp .l
.ld:test r14, r14
    jz .ok
    ERRT rbx, "argomenti insufficienti"
.ok:SKIPT rbx, ")"
    mov rcx, LV(1)
    mov [rcx], rax
    mov edi, ND_FUNCALL
    mov rsi, r12
    mov rdx, rbx
    call new_unary
    mov r12, rax
    mov [r12+N_FUNCTY], r13
    mov rax, [r13+Y_RET]
    mov [r12+N_TY], rax
    mov rcx, LV(3)
    mov [r12+N_ARGS], rcx
    mov rcx, [rax+Y_KIND]
    cmp rcx, TY_STRUCT
    je .rb
    cmp rcx, TY_UNION
    jne .r
.rb:LSTR rdi, ""
    mov rsi, rax
    call new_lvar
    mov [r12+N_RETBUF], rax
.r: mov rax, r12
    RET_

; generic_selection(&rest, tok)
FN generic_selection, 4
    mov LV(1), rdi
    mov rbx, rsi
    mov r15, rsi
    SKIPT rbx, "("
    lea rdi, LA(2)
    mov rsi, rax
    call assign
    mov r12, rax
    mov rdi, rax
    call add_type
    mov rdi, [r12+N_TY]
    cmp qword [rdi+Y_KIND], TY_FUNC
    jne .g1
    call pointer_to
    mov rdi, rax
    jmp .g2
.g1:cmp qword [rdi+Y_KIND], TY_ARRAY
    jne .g2
    mov rdi, [rdi+Y_BASE]
    call pointer_to
    mov rdi, rax
.g2:mov r13, rdi                ; t1
    xor r14d, r14d              ; ret
    mov LV(4), 0                ; default
    mov rbx, LV(2)
.l: mov rdi, LV(1)
    mov rsi, rbx
    LSTR rdx, ")"
    call consume
    test eax, eax
    jnz .d
    SKIPT rbx, ","
    mov rbx, rax
    JNE_ rbx, "default", .t
    SKIPT [rbx+T_NEXT], ":"
    lea rdi, LA(2)
    mov rsi, rax
    call assign
    mov LV(4), rax
    mov rbx, LV(2)
    jmp .l
.t: lea rdi, LA(2)
    mov rsi, rbx
    call typename_
    mov LV(3), rax
    SKIPT LV(2), ":"
    lea rdi, LA(2)
    mov rsi, rax
    call assign
    mov rbx, LV(2)
    mov r12, rax
    test r14, r14
    jnz .l
    mov rdi, r13
    mov rsi, LV(3)
    call is_compatible
    test eax, eax
    jz .l
    mov r14, r12
    jmp .l
.d: test r14, r14
    jnz .r
    mov r14, LV(4)
    test r14, r14
    jnz .r
    ERRT r15, "nessuna scelta di _Generic e' compatibile col tipo"
.r: mov rax, r14
    RET_

; ---------------------------------------------------------------------------
; primary(&rest, tok)
FN primary, 6
    mov LV(1), rdi
    mov rbx, rsi
    mov rax, [rbx+T_KIND]
    cmp rax, TK_NUM
    je .num
    cmp rax, TK_STR
    je .str
    cmp rax, TK_IDENT
    je .ident
    JEQ rbx, "(", .paren
    JEQ rbx, "sizeof", .sizeof
    JEQ rbx, "_Alignof", .alignof
    JEQ rbx, "_Generic", .generic
    ERRT rbx, "attesa un'espressione"
.paren:
    JNE_ [rbx+T_NEXT], "{", .p2
    ; espressione-istruzione di GNU
    mov edi, ND_STMT_EXPR
    mov rsi, rbx
    call new_node
    mov r12, rax
    lea rdi, LA(2)
    mov rax, [rbx+T_NEXT]
    mov rsi, [rax+T_NEXT]
    call compound_stmt
    mov rax, [rax+N_BODY]
    mov [r12+N_BODY], rax
    SKIPT LV(2), ")"
    mov rcx, LV(1)
    mov [rcx], rax
    mov rax, r12
    RET_
.p2:lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    call expr
    mov r12, rax
    SKIPT LV(2), ")"
    mov rcx, LV(1)
    mov [rcx], rax
    mov rax, r12
    RET_
.sizeof:
    mov r13, [rbx+T_NEXT]
    JNE_ r13, "(", .so2
    mov rdi, [r13+T_NEXT]
    call is_typename
    test eax, eax
    jz .so2
    lea rdi, LA(2)
    mov rsi, [r13+T_NEXT]
    call typename_
    mov r12, rax
    SKIPT LV(2), ")"
    mov LV(2), rax
    ; (tipo){...}: e' un letterale composto, sizeof della sua espressione
    JNE_ rax, "{", .so1
    lea rdi, LA(2)
    mov rsi, r13
    call unary
    mov r14, rax
    mov rdi, rax
    call add_type
    mov r12, [r14+N_TY]
.so1:
    mov rax, LV(2)
    mov rcx, LV(1)
    mov [rcx], rax
    cmp qword [r12+Y_KIND], TY_VLA
    jne .so1b
    mov rax, [r12+Y_VLASIZE]
    test rax, rax
    jz .so1v
    mov rdi, rax
    mov rsi, rbx
    call new_var_node
    RET_
.so1v:
    mov rdi, r12
    mov rsi, rbx
    call compute_vla_size
    mov r13, rax
    mov rdi, [r12+Y_VLASIZE]
    mov rsi, rbx
    call new_var_node
    mov edi, ND_COMMA
    mov rsi, r13
    mov rdx, rax
    mov rcx, rbx
    call new_binary
    RET_
.so1b:
    mov rdi, [r12+Y_SIZE]
    cmp qword [r12+Y_KIND], TY_VOID
    jne .so1c
    mov edi, 1
.so1c:
    test rdi, rdi
    jns .so1d
    ERRT rbx, "sizeof di un tipo incompleto"
.so1d:
    mov rsi, rbx
    call new_ulong
    RET_
.so2:
    mov rdi, LV(1)
    mov rsi, r13
    call unary
    mov r12, rax
    mov rdi, rax
    call add_type
    mov rax, [r12+N_TY]
    cmp qword [rax+Y_KIND], TY_VLA
    jne .so3
    mov rdi, [rax+Y_VLASIZE]
    mov rsi, rbx
    call new_var_node
    RET_
.so3:
    mov r12, rax
    jmp .so1b
.alignof:
    mov r13, [rbx+T_NEXT]
    JNE_ r13, "(", .ao2
    mov rdi, [r13+T_NEXT]
    call is_typename
    test eax, eax
    jz .ao2
    lea rdi, LA(2)
    mov rsi, [r13+T_NEXT]
    call typename_
    mov r12, rax
    SKIPT LV(2), ")"
    mov rcx, LV(1)
    mov [rcx], rax
    jmp .ao3
.ao2:
    mov rdi, LV(1)
    mov rsi, r13
    call unary
    mov r12, rax
    mov rdi, rax
    call add_type
    mov r12, [r12+N_TY]
.ao3:
    ; _Alignof di un array: quello degli elementi
.ao4:
    cmp qword [r12+Y_KIND], TY_ARRAY
    jne .ao5
    mov r12, [r12+Y_BASE]
    jmp .ao4
.ao5:
    mov rdi, [r12+Y_ALIGN]
    mov rsi, rbx
    call new_ulong
    RET_
.generic:
    mov rdi, LV(1)
    mov rsi, [rbx+T_NEXT]
    call generic_selection
    RET_
.str:
    mov rdi, [rbx+T_STR]
    mov rsi, [rbx+T_TY]
    call new_string_literal
    mov rdi, rax
    mov rsi, rbx
    call new_var_node
    mov rcx, [rbx+T_NEXT]
    mov rdx, LV(1)
    mov [rdx], rcx
    RET_
.num:
    mov edi, ND_NUM
    mov rsi, rbx
    call new_node
    mov rcx, [rbx+T_VAL]
    mov [rax+N_VAL], rcx
    mov rcx, [rbx+T_FVAL]
    mov [rax+N_FVAL], rcx
    mov rcx, [rbx+T_FVAL+8]
    mov [rax+N_FVAL+8], rcx
    mov rcx, [rbx+T_TY]
    mov [rax+N_TY], rcx
    mov rcx, [rbx+T_NEXT]
    mov rdx, LV(1)
    mov [rdx], rcx
    RET_
.ident:
    ; builtin? (solo i nomi che cominciano con __)
    mov rax, [rbx+T_LOC]
    cmp word [rax], '__'
    jne .var
    mov rdi, LV(1)
    mov rsi, rbx
    call builtin_call
    test rax, rax
    jz .var
    RET_
.var:
    mov rdi, rbx
    call find_var
    mov r12, rax
    mov rcx, [rbx+T_NEXT]
    mov rdx, LV(1)
    mov [rdx], rcx
    test r12, r12
    jz .undef
    mov rax, [r12+VS_VAR]
    test rax, rax
    jz .enum
    cmp qword [rax+O_ISFUNC], 0
    je .v2
    mov rcx, [current_fn]
    test rcx, rcx
    jz .root
    lea rdi, [rcx+O_REFS]
    mov rsi, [rax+O_NAME]
    call sa_push
    jmp .v2
.root:
    mov qword [rax+O_ROOT], 1
.v2:mov rdi, [r12+VS_VAR]
    mov rsi, rbx
    call new_var_node
    RET_
.enum:
    mov rax, [r12+VS_ENUMTY]
    test rax, rax
    jz .undef
    mov rdi, [r12+VS_ENUMVAL]
    mov rsi, rbx
    call new_num
    ; valori fuori da int: long
    mov rcx, [rax+N_VAL]
    movsxd rdx, ecx
    cmp rdx, rcx
    je .e1
    mov rcx, [ty_long]
    mov [rax+N_TY], rcx
.e1:RET_
.undef:
    ; __builtin_xxx sconosciuto: si usa xxx
    mov rax, [rbx+T_LOC]
    mov rdi, rax
    LSTR rsi, "__builtin_"
    call startswith
    test eax, eax
    jz .implicit
    cmp qword [rbx+T_LEN], 10
    jbe .implicit
    mov rdi, rbx
    call copy_token
    add qword [rax+T_LOC], 10
    sub qword [rax+T_LEN], 10
    mov rdi, LV(1)
    mov rsi, rax
    call primary
    RET_
.implicit:
    JEQ [rbx+T_NEXT], "(", .impl
    ERRT rbx, "variabile non dichiarata"
.impl:
    ; dichiarazione implicita (C89): int nome()
    mov rdi, rbx
    LSTR rsi, "dichiarazione implicita di funzione"
    call warn_tok
    mov rdi, [ty_int]
    call func_type
    mov qword [rax+Y_VARIADIC], 1
    mov r13, rax
    mov r14, [scope]
    mov rax, r14
.ir:cmp qword [rax+SC_NEXT], 0
    je .ir2
    mov rax, [rax+SC_NEXT]
    jmp .ir
.ir2:
    mov [scope], rax
    mov rdi, rbx
    call get_ident
    mov rdi, rax
    mov rsi, r13
    call new_gvar
    mov [scope], r14
    mov qword [rax+O_ISFUNC], 1
    mov qword [rax+O_ISDEF], 0
    mov qword [rax+O_STATIC], 0
    mov rdi, rax
    mov rsi, rbx
    call new_var_node
    RET_
extern copy_token

; ---------------------------------------------------------------------------
; builtin_call(&rest, tok) -> nodo o 0 se non e' un builtin noto
section .rodata
bi_unary:
    db "__builtin_clz",0,BI_CLZ,4
    db "__builtin_clzl",0,BI_CLZ,8
    db "__builtin_clzll",0,BI_CLZ,8
    db "__builtin_ctz",0,BI_CTZ,4
    db "__builtin_ctzl",0,BI_CTZ,8
    db "__builtin_ctzll",0,BI_CTZ,8
    db "__builtin_popcount",0,BI_POPCOUNT,4
    db "__builtin_popcountl",0,BI_POPCOUNT,8
    db "__builtin_popcountll",0,BI_POPCOUNT,8
    db "__builtin_parity",0,BI_PARITY,4
    db "__builtin_parityl",0,BI_PARITY,8
    db "__builtin_parityll",0,BI_PARITY,8
    db "__builtin_ffs",0,BI_FFS,4
    db "__builtin_ffsl",0,BI_FFS,8
    db "__builtin_ffsll",0,BI_FFS,8
    db "__builtin_clrsb",0,BI_CLRSB,4
    db "__builtin_clrsbl",0,BI_CLRSB,8
    db "__builtin_clrsbll",0,BI_CLRSB,8
    db "__builtin_bswap16",0,BI_BSWAP16,2
    db "__builtin_bswap32",0,BI_BSWAP32,4
    db "__builtin_bswap64",0,BI_BSWAP64,8
    db 0
fetch_ops:
    db "__sync_fetch_and_add",0,ND_ADD,0
    db "__sync_fetch_and_sub",0,ND_SUB,0
    db "__sync_fetch_and_or",0,ND_BITOR,0
    db "__sync_fetch_and_and",0,ND_BITAND,0
    db "__sync_fetch_and_xor",0,ND_BITXOR,0
    db "__sync_add_and_fetch",0,ND_ADD,1
    db "__sync_sub_and_fetch",0,ND_SUB,1
    db "__sync_or_and_fetch",0,ND_BITOR,1
    db "__sync_and_and_fetch",0,ND_BITAND,1
    db "__sync_xor_and_fetch",0,ND_BITXOR,1
    db "__atomic_fetch_add",0,ND_ADD,2
    db "__atomic_fetch_sub",0,ND_SUB,2
    db "__atomic_fetch_or",0,ND_BITOR,2
    db "__atomic_fetch_and",0,ND_BITAND,2
    db "__atomic_fetch_xor",0,ND_BITXOR,2
    db "__atomic_add_fetch",0,ND_ADD,3
    db "__atomic_sub_fetch",0,ND_SUB,3
    db "__atomic_or_fetch",0,ND_BITOR,3
    db "__atomic_and_fetch",0,ND_BITAND,3
    db "__atomic_xor_fetch",0,ND_BITXOR,3
    db 0
section .text

; args(tok su '(') -> lista di nodi in LV(5), rest in LV(2); tutti assign
bi_args:
    ; rdi = tok '(' ; usa il frame del chiamante (LV(2), LV(5), LV(6))
    mov LV(5), 0
    lea rax, LA(5)
    sub rax, N_NEXT
    mov LV(6), rax
    push rbx
    mov rbx, rdi
    SKIPT rbx, "("
    mov rbx, rax
    JEQ rbx, ")", .d
.l: lea rdi, LA(2)
    mov rsi, rbx
    call assign
    mov rcx, LV(6)
    mov [rcx+N_NEXT], rax
    mov LV(6), rax
    mov rdi, rax
    call add_type
    mov rbx, LV(2)
    JNE_ rbx, ",", .d
    mov rbx, [rbx+T_NEXT]
    jmp .l
.d: SKIPT rbx, ")"
    mov LV(2), rax
    pop rbx
    ret

FN builtin_call, 6
    mov LV(1), rdi
    mov rbx, rsi
    mov rdi, [rbx+T_LOC]
    LSTR rsi, "__builtin_"
    call startswith
    test eax, eax
    jnz .b
    mov rdi, [rbx+T_LOC]
    LSTR rsi, "__sync_"
    call startswith
    test eax, eax
    jnz .sync
    mov rdi, [rbx+T_LOC]
    LSTR rsi, "__atomic_"
    call startswith
    test eax, eax
    jnz .sync
    JEQ rbx, "__func__", .no
    JEQ rbx, "__FUNCTION__", .no
.no:xor eax, eax
    RET_
.b: JEQ rbx, "__builtin_va_start", .va_start
    JEQ rbx, "__builtin_va_end", .va_end
    JEQ rbx, "__builtin_va_arg", .va_arg
    JEQ rbx, "__builtin_va_copy", .va_copy
    JEQ rbx, "__builtin_offsetof", .offsetof
    JEQ rbx, "__builtin_expect", .expect
    JEQ rbx, "__builtin_expect_with_probability", .expect
    JEQ rbx, "__builtin_assume_aligned", .expect
    JEQ rbx, "__builtin_unreachable", .unreach
    JEQ rbx, "__builtin_trap", .trap
    JEQ rbx, "__builtin_constant_p", .constp
    JEQ rbx, "__builtin_types_compatible_p", .tcompat
    JEQ rbx, "__builtin_choose_expr", .choose
    JEQ rbx, "__builtin_alloca", .alloca
    JEQ rbx, "__builtin_frame_address", .frame
    JEQ rbx, "__builtin_return_address", .retaddr
    JEQ rbx, "__builtin_prefetch", .prefetch
    JEQ rbx, "__builtin_object_size", .objsize
    JEQ rbx, "__builtin_huge_val", .inf
    JEQ rbx, "__builtin_huge_valf", .inff
    JEQ rbx, "__builtin_huge_vall", .infl
    JEQ rbx, "__builtin_inf", .inf
    JEQ rbx, "__builtin_inff", .inff
    JEQ rbx, "__builtin_infl", .infl
    JEQ rbx, "__builtin_nan", .nan
    JEQ rbx, "__builtin_nanf", .nanf
    JEQ rbx, "__builtin_nanl", .nanl
    JEQ rbx, "__builtin_compare_and_swap", .cas
    JEQ rbx, "__builtin_atomic_exchange", .exch
    JEQ rbx, "__builtin_reg_class", .regclass
    ; unari con tabella
    lea r12, [bi_unary]
.ul:cmp byte [r12], 0
    je .no
    mov rdi, rbx
    mov rsi, r12
    call equal
    mov r13d, eax
    mov rdi, r12
    call strlen_
    lea r12, [r12+rax+1]
    test r13d, r13d
    jnz .uf
    add r12, 2
    jmp .ul
.uf:movzx r14d, byte [r12]      ; quale
    movzx r15d, byte [r12+1]    ; dimensione
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov edi, ND_BUILTIN
    mov rsi, rbx
    call new_node
    mov r12, rax
    mov [r12+N_VAL], r14
    mov rdi, LV(5)
    test rdi, rdi
    jnz .uf2
    ERRT rbx, "manca l'argomento"
.uf2:
    ; argomento convertito al tipo intero della dimensione giusta
    mov rsi, [ty_uint]
    cmp r15, 8
    jne .uf3
    mov rsi, [ty_ulong]
.uf3:
    cmp r15, 2
    jne .uf4
    mov rsi, [ty_ushort]
.uf4:
    mov r13, rsi
    call new_cast
    mov [r12+N_LHS], rax
    ; tipo del risultato: int, o quello dell'argomento per bswap
    mov rax, [ty_int]
    cmp r14, BI_BSWAP16
    jb .uf5
    cmp r14, BI_BSWAP64
    ja .uf5
    mov rax, r13
.uf5:
    mov [r12+N_TY], rax
    jmp .ret12
.va_start:
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov edi, ND_VA_START
    mov rsi, LV(5)
    mov rdx, rbx
    call new_unary
    mov r12, rax
    mov rax, [ty_void]
    mov [r12+N_TY], rax
    jmp .ret12
.va_end:
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov edi, ND_NULL_EXPR
    mov rsi, rbx
    call new_node
    mov r12, rax
    mov rax, [ty_void]
    mov [r12+N_TY], rax
    jmp .ret12
.va_copy:
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov rax, LV(5)
    mov edi, ND_VA_COPY
    mov rsi, rax
    mov rdx, [rax+N_NEXT]
    mov rcx, rbx
    call new_binary
    mov r12, rax
    mov qword [r12+N_NEXT], 0
    mov rax, [ty_void]
    mov [r12+N_TY], rax
    mov rcx, [r12+N_LHS]
    mov qword [rcx+N_NEXT], 0
    jmp .ret12
.va_arg:
    SKIPT [rbx+T_NEXT], "("
    lea rdi, LA(2)
    mov rsi, rax
    call assign
    mov r12, rax
    SKIPT LV(2), ","
    lea rdi, LA(2)
    mov rsi, rax
    call typename_
    mov r13, rax
    SKIPT LV(2), ")"
    mov LV(2), rax
    mov edi, ND_VA_ARG
    mov rsi, r12
    mov rdx, rbx
    call new_unary
    mov r12, rax
    mov [r12+N_VAR], r13        ; il tipo chiesto
    mov rdi, r13
    call pointer_to
    mov [r12+N_TY], rax
    mov edi, ND_DEREF
    mov rsi, r12
    mov rdx, rbx
    call new_unary
    mov r12, rax
    jmp .ret12
.offsetof:
    SKIPT [rbx+T_NEXT], "("
    lea rdi, LA(2)
    mov rsi, rax
    call typename_
    mov r13, rax                ; tipo corrente
    SKIPT LV(2), ","
    mov r14, rax
    xor r15d, r15d              ; offset
.of:cmp qword [r14+T_KIND], TK_IDENT
    jne .ofbad
.ofm:
    mov rdi, r13
    mov rsi, r14
    call get_struct_member
    test rax, rax
    jz .ofbad
    add r15, [rax+M_OFFSET]
    mov r13, [rax+M_TY]
    cmp qword [rax+M_NAME], 0
    je .ofm                     ; membro anonimo: si scende
    mov r14, [r14+T_NEXT]
.ofn:
    JEQ r14, ".", .ofdot
    JEQ r14, "[", .ofidx
    SKIPT r14, ")"
    mov LV(2), rax
    mov rdi, r15
    mov rsi, rbx
    call new_ulong
    mov r12, rax
    jmp .ret12
.ofdot:
    mov r14, [r14+T_NEXT]
    jmp .of
.ofidx:
    lea rdi, LA(2)
    mov rsi, [r14+T_NEXT]
    call const_expr
    mov rcx, [r13+Y_BASE]
    mov r13, rcx
    imul rax, [rcx+Y_SIZE]
    add r15, rax
    SKIPT LV(2), "]"
    mov r14, rax
    jmp .ofn
.ofbad:
    ERRT r14, "campo non valido in offsetof"
.expect:
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov r12, LV(5)
    mov qword [r12+N_NEXT], 0
    jmp .ret12
.unreach:
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov edi, ND_NULL_EXPR
    mov rsi, rbx
    call new_node
    mov r12, rax
    mov rax, [ty_void]
    mov [r12+N_TY], rax
    jmp .ret12
.trap:
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov edi, ND_BUILTIN
    mov rsi, rbx
    call new_node
    mov r12, rax
    mov qword [r12+N_VAL], BI_TRAP
    mov rax, [ty_void]
    mov [r12+N_TY], rax
    jmp .ret12
.constp:
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov rdi, LV(5)
    call is_const_expr
    mov rdi, rax
    mov rsi, rbx
    call new_num
    mov r12, rax
    jmp .ret12
.tcompat:
    SKIPT [rbx+T_NEXT], "("
    lea rdi, LA(2)
    mov rsi, rax
    call typename_
    mov r12, rax
    SKIPT LV(2), ","
    lea rdi, LA(2)
    mov rsi, rax
    call typename_
    mov rdi, r12
    mov rsi, rax
    call is_compatible
    mov rdi, rax
    mov rsi, rbx
    call new_num
    mov r12, rax
    SKIPT LV(2), ")"
    mov LV(2), rax
    jmp .ret12
.regclass:
    SKIPT [rbx+T_NEXT], "("
    lea rdi, LA(2)
    mov rsi, rax
    call typename_
    mov r12, rax
    SKIPT LV(2), ")"
    mov LV(2), rax
    mov rdi, r12
    call is_integer
    xor edi, edi
    test eax, eax
    jnz .rc
    cmp qword [r12+Y_KIND], TY_PTR
    je .rc
    mov edi, 1
    push rdi
    mov rdi, r12
    call is_flonum
    pop rdi
    test eax, eax
    jnz .rc
    mov edi, 2
.rc:mov rsi, rbx
    call new_num
    mov r12, rax
    jmp .ret12
.choose:
    SKIPT [rbx+T_NEXT], "("
    lea rdi, LA(2)
    mov rsi, rax
    call const_expr
    mov r13, rax
    SKIPT LV(2), ","
    lea rdi, LA(2)
    mov rsi, rax
    call assign
    mov r14, rax
    SKIPT LV(2), ","
    lea rdi, LA(2)
    mov rsi, rax
    call assign
    mov r12, rax
    test r13, r13
    jz .ch
    mov r12, r14
.ch:SKIPT LV(2), ")"
    mov LV(2), rax
    jmp .ret12
.alloca:
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov rdi, LV(5)
    mov rsi, [ty_ulong]
    call new_cast
    mov rdi, rax
    call new_alloca
    mov r12, rax
    jmp .ret12
.frame:
    mov r14d, BI_FRAME
    jmp .fr
.retaddr:
    mov r14d, BI_RETADDR
.fr:mov rdi, [rbx+T_NEXT]
    call bi_args
    mov edi, ND_BUILTIN
    mov rsi, rbx
    call new_node
    mov r12, rax
    mov [r12+N_VAL], r14
    mov rdi, [ty_void]
    call pointer_to
    mov [r12+N_TY], rax
    jmp .ret12
.prefetch:
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov edi, ND_NULL_EXPR
    mov rsi, rbx
    call new_node
    mov r12, rax
    mov rax, [ty_void]
    mov [r12+N_TY], rax
    jmp .ret12
.objsize:
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov rax, LV(5)
    mov rdi, [rax+N_NEXT]
    call eval
    mov rdi, -1
    cmp rax, 2
    jb .os
    xor edi, edi
.os:mov rsi, rbx
    call new_ulong
    mov r12, rax
    jmp .ret12
.inf:
    mov r13, [ty_double]
    jmp .infg
.inff:
    mov r13, [ty_float]
    jmp .infg
.infl:
    mov r13, [ty_ldouble]
.infg:
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov edi, ND_NUM
    mov rsi, rbx
    call new_node
    mov r12, rax
    mov [r12+N_TY], r13
    fld1
    fldz
    fdivp st1, st0
    fstp tword [r12+N_FVAL]
    jmp .ret12
.nan:
    mov r13, [ty_double]
    jmp .nang
.nanf:
    mov r13, [ty_float]
    jmp .nang
.nanl:
    mov r13, [ty_ldouble]
.nang:
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov edi, ND_NUM
    mov rsi, rbx
    call new_node
    mov r12, rax
    mov [r12+N_TY], r13
    ; NaN silenzioso positivo
    mov dword [r12+N_FVAL], 0
    mov dword [r12+N_FVAL+4], 0xc0000000
    mov word [r12+N_FVAL+8], 0x7fff
    jmp .ret12
.cas:
    ; __builtin_compare_and_swap(addr, &old, new) -> bool, scrive old
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov edi, ND_CAS
    mov rsi, rbx
    call new_node
    mov r12, rax
    mov qword [r12+N_VAL], 2
    mov rax, LV(5)
    mov [r12+N_COND], rax
    mov rax, [rax+N_NEXT]
    mov [r12+N_THEN], rax
    mov rax, [rax+N_NEXT]
    mov [r12+N_ELS], rax
    jmp .cas_fix
.exch:
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov rax, LV(5)
    mov edi, ND_EXCH
    mov rsi, rax
    mov rdx, [rax+N_NEXT]
    mov rcx, rbx
    call new_binary
    mov r12, rax
    mov rcx, [r12+N_LHS]
    mov qword [rcx+N_NEXT], 0
    jmp .ret12
.sync:
    JEQ rbx, "__sync_synchronize", .fence
    JEQ rbx, "__atomic_thread_fence", .fence
    JEQ rbx, "__atomic_signal_fence", .fence0
    JEQ rbx, "__sync_bool_compare_and_swap", .scas
    JEQ rbx, "__sync_val_compare_and_swap", .vcas
    JEQ rbx, "__atomic_compare_exchange_n", .acas
    JEQ rbx, "__atomic_compare_exchange", .acas2
    JEQ rbx, "__sync_lock_test_and_set", .exch
    JEQ rbx, "__atomic_exchange_n", .exch
    JEQ rbx, "__sync_lock_release", .release
    JEQ rbx, "__atomic_load_n", .load
    JEQ rbx, "__atomic_store_n", .store
    JEQ rbx, "__atomic_load", .load2
    JEQ rbx, "__atomic_store", .store2
    JEQ rbx, "__atomic_always_lock_free", .lockfree
    JEQ rbx, "__atomic_is_lock_free", .lockfree
    lea r12, [fetch_ops]
.fl:cmp byte [r12], 0
    je .no
    mov rdi, rbx
    mov rsi, r12
    call equal
    mov r13d, eax
    mov rdi, r12
    call strlen_
    lea r12, [r12+rax+1]
    test r13d, r13d
    jnz .ff
    add r12, 2
    jmp .fl
.ff:movzx r14d, byte [r12]
    movzx r15d, byte [r12+1]
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov rax, LV(5)
    mov edi, ND_FETCHOP
    mov rsi, rax
    mov rdx, [rax+N_NEXT]
    mov rcx, rbx
    call new_binary
    mov r12, rax
    mov rcx, [r12+N_LHS]
    mov qword [rcx+N_NEXT], 0
    mov rcx, [r12+N_RHS]
    mov qword [rcx+N_NEXT], 0
    mov [r12+N_VAL], r14
    and r15d, 1
    mov [r12+N_BEGIN], r15      ; 1 = restituisce il valore nuovo
    jmp .ret12
.fence:
.fence0:
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov edi, ND_BUILTIN
    mov rsi, rbx
    call new_node
    mov r12, rax
    mov qword [r12+N_VAL], BI_FENCE
    mov rax, [ty_void]
    mov [r12+N_TY], rax
    jmp .ret12
.scas:
    mov r14d, 0
    jmp .cas3
.vcas:
    mov r14d, 1
.cas3:
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov edi, ND_CAS
    mov rsi, rbx
    call new_node
    mov r12, rax
    mov [r12+N_VAL], r14
    mov rax, LV(5)
    mov [r12+N_COND], rax
    mov rax, [rax+N_NEXT]
    mov [r12+N_THEN], rax
    mov rax, [rax+N_NEXT]
    mov [r12+N_ELS], rax
.cas_fix:
    mov rax, [r12+N_COND]
    mov qword [rax+N_NEXT], 0
    mov rax, [r12+N_THEN]
    mov qword [rax+N_NEXT], 0
    mov rax, [r12+N_ELS]
    mov qword [rax+N_NEXT], 0
    cmp qword [r12+N_VAL], 1
    jne .ret12
    ; restituisce il valore vecchio: il tipo dell'oggetto
    mov rax, [r12+N_COND]
    mov rax, [rax+N_TY]
    mov rax, [rax+Y_BASE]
    mov [r12+N_TY], rax
    jmp .ret12
.acas:
    ; __atomic_compare_exchange_n(p, &expected, desired, weak, s, f)
    mov r14d, 2
    jmp .cas3
.acas2:
    ; __atomic_compare_exchange(p, &expected, &desired, ...)
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov edi, ND_CAS
    mov rsi, rbx
    call new_node
    mov r12, rax
    mov qword [r12+N_VAL], 2
    mov rax, LV(5)
    mov [r12+N_COND], rax
    mov rax, [rax+N_NEXT]
    mov [r12+N_THEN], rax
    mov rdi, [rax+N_NEXT]
    mov qword [rdi+N_NEXT], 0
    mov edx, ND_DEREF
    xchg rdi, rdx
    mov rsi, rdx
    mov rdx, rbx
    call new_unary
    mov [r12+N_ELS], rax
    jmp .cas_fix
.release:
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov edi, ND_DEREF
    mov rsi, LV(5)
    mov rdx, rbx
    call new_unary
    mov r13, rax
    xor edi, edi
    mov rsi, rbx
    call new_num
    mov edi, ND_ASSIGN
    mov rsi, r13
    mov rdx, rax
    mov rcx, rbx
    call new_binary
    mov r12, rax
    jmp .ret12
.load:
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov rsi, LV(5)
    mov qword [rsi+N_NEXT], 0
    mov edi, ND_DEREF
    mov rdx, rbx
    call new_unary
    mov r12, rax
    jmp .ret12
.load2:
    ; __atomic_load(p, &ret, order): *ret = *p
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov r13, LV(5)
    mov r14, [r13+N_NEXT]
    mov qword [r13+N_NEXT], 0
    mov qword [r14+N_NEXT], 0
    mov edi, ND_DEREF
    mov rsi, r13
    mov rdx, rbx
    call new_unary
    mov r15, rax
    mov edi, ND_DEREF
    mov rsi, r14
    mov rdx, rbx
    call new_unary
    mov edi, ND_ASSIGN
    mov rsi, rax
    mov rdx, r15
    mov rcx, rbx
    call new_binary
    mov r12, rax
    jmp .ret12
.store:
    ; __atomic_store_n(p, v, order): scambio atomico, risultato scartato
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov rax, LV(5)
    mov edi, ND_EXCH
    mov rsi, rax
    mov rdx, [rax+N_NEXT]
    mov rcx, rbx
    call new_binary
    mov r12, rax
    mov rcx, [r12+N_LHS]
    mov qword [rcx+N_NEXT], 0
    mov rcx, [r12+N_RHS]
    mov qword [rcx+N_NEXT], 0
    mov rdi, r12
    mov rsi, [ty_void]
    call new_cast
    mov r12, rax
    jmp .ret12
.store2:
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov r13, LV(5)
    mov r14, [r13+N_NEXT]
    mov qword [r13+N_NEXT], 0
    mov qword [r14+N_NEXT], 0
    mov edi, ND_DEREF
    mov rsi, r14
    mov rdx, rbx
    call new_unary
    mov edi, ND_EXCH
    mov rsi, r13
    mov rdx, rax
    mov rcx, rbx
    call new_binary
    mov rdi, rax
    mov rsi, [ty_void]
    call new_cast
    mov r12, rax
    jmp .ret12
.lockfree:
    mov rdi, [rbx+T_NEXT]
    call bi_args
    mov edi, 1
    mov rsi, rbx
    call new_num
    mov r12, rax
.ret12:
    mov rax, LV(2)
    mov rcx, LV(1)
    mov [rcx], rax
    mov rax, r12
    RET_
