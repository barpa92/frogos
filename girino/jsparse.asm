; =============================================================================
;  Girino - jsparse.asm: dal testo all'albero del programma
;  Discesa ricorsiva; le espressioni binarie con la tabella delle precedenze.
;  Ci sono: var/let/const (anche [a, b] e {a, b}), funzioni, frecce, if, for,
;  for-in/of, while, do, switch, try/catch/finally, throw, template, oggetti e
;  array letterali (spread e scorciatoie), ?. e ??. Non ci sono classi,
;  espressioni regolari, generatori, async.
; =============================================================================
bits 64
%include "g.inc"
%include "js.inc"

extern tpl_expr_end
extern palloc, aalloc, ast_keep, str_new, intern_c, intern_bytes, str_escape
extern next_token, lex_set, throw_syntax, script_id
extern lx_pos, lx_end, tok_type, tok_nl, tok_val, tok_len, lx_line, lx_beg, tok_start
global col_mode

%assign kwi 0
%macro KW 1
KW_%1 equ kwi * 8
%assign kwi kwi + 1
%endmacro
KW var
KW let
KW const
KW function
KW if
KW else
KW for
KW while
KW do
KW return
KW break
KW continue
KW throw
KW try
KW catch
KW finally
KW switch
KW case
KW default
KW new
KW typeof
KW delete
KW void
KW in
KW of
KW instanceof
KW true
KW false
KW null
KW undefined
KW this
KW class
KW arguments
KW extends
KW super
KW static
KW get
KW set
KW constructor
KW yield
KW async
KW await
KW with
KW_COUNT equ kwi

section .rodata
kwnames:
    db "var", 0, "let", 0, "const", 0, "function", 0, "if", 0, "else", 0, "for", 0, "while", 0
    db "do", 0, "return", 0, "break", 0, "continue", 0, "throw", 0, "try", 0, "catch", 0
    db "finally", 0, "switch", 0, "case", 0, "default", 0, "new", 0, "typeof", 0, "delete", 0
    db "void", 0, "in", 0, "of", 0, "instanceof", 0, "true", 0, "false", 0, "null", 0
    db "undefined", 0, "this", 0, "class", 0, "arguments", 0, "extends", 0, "super", 0, "static", 0, "get", 0, "set", 0, "constructor", 0, "yield", 0, "async", 0, "await", 0, "with", 0
m_unexpected: db "token inatteso", 0
m_expected:  db "manca un simbolo atteso", 0
m_semi:      db "manca il punto e virgola", 0
m_ident:     db "serve un nome", 0
m_target:    db "bersaglio dell'assegnamento non valido", 0
m_class:     db "le classi non sono supportate", 0
m_args:      db "argomento non valido", 0

section .bss
kw:             resq KW_COUNT
var_list:       resq 1
decl_count:     resq 1
catch_name:     resq 1
func_count:     resq 1
uses_args:      resq 1
saw_super:      resq 1
col_mode:       resb 8          ; GIRINO_COL          ; un 'super' nell'oggetto letterale che si sta leggendo
in_gen:         resq 1
in_strict:      resq 1          ; dentro codice strict ("use strict", classi)
in_async:       resq 1
pending_async:  resq 1
pending_gen:    resq 1
for_await:      resq 1

section .text
global js_parse_init, js_parse_program, kw

js_parse_init:
    push rbx
    lea rbx, [kwnames]
    xor r8d, r8d
.l:
    cmp r8d, KW_COUNT
    jae .d
    mov rdi, rbx
    push r8
    call intern_c
    pop r8
    mov [kw + r8*8], rax
.s:
    cmp byte [rbx], 0
    je .e
    inc rbx
    jmp .s
.e:
    inc rbx
    inc r8d
    jmp .l
.d:
    lea rdi, [s_catchn]
    call intern_c
    mov [catch_name], rax
    pop rbx
    ret
s_catchn: db "%c", 0

; --- attrezzi --------------------------------------------------------------------------
node_new:                       ; edi = tipo -> rax
    push rdi
    mov edi, JN_SIZEOF
    call aalloc                 ; fuori dall'arena letta dal GC
    pop rdi
    mov [rax], edi
    mov rcx, [lx_line]
    cmp byte [col_mode], 0
    jne .col
.ln:
    and ecx, 0xFFFFF
    mov edi, [script_id]        ; script nei 12 bit alti (per i messaggi d'errore)
    shl edi, 20
    or ecx, edi
    mov [rax + JN_LINE], ecx
    ret
.col:                           ; colonna del token (1 = primo carattere della riga): per il codice minificato
    mov rdx, [tok_start]
    mov rcx, rdx
.cl:
    cmp rcx, [lx_beg]
    jbe .cd
    cmp byte [rcx - 1], 10
    je .cd
    dec rcx
    jmp .cl
.cd:
    sub rdx, rcx
    lea rcx, [rdx + 1]
    jmp .ln

; macro: salta a LBL se il token non e' la punteggiatura C
%macro IFNP 2
    cmp dword [tok_type], TK_PUNCT
    jne %2
    cmp qword [tok_val], %1
    jne %2
%endmacro
%macro IFNKW 2
    cmp dword [tok_type], TK_IDENT
    jne %2
    mov rax, [tok_val]
    cmp rax, [kw + %1]
    jne %2
%endmacro

expect:                         ; edi = codice
    cmp dword [tok_type], TK_PUNCT
    jne .bad
    movsxd rax, edi
    cmp [tok_val], rax
    jne .bad
    jmp next_token
.bad:
    lea rdi, [m_expected]
    jmp throw_syntax

consume_semi:
    IFNP ';', .no
    jmp next_token
.no:
    IFNP '}', .a
    ret
.a:
    cmp dword [tok_type], TK_EOF
    je .ok
    cmp dword [tok_nl], 0
    jne .ok
    lea rdi, [m_semi]
    jmp throw_syntax
.ok:
    ret

; ============================================================================
;  Programma e istruzioni
; ============================================================================
; js_parse_program: rdi = testo, rsi = byte -> rax = nodo S_BLOCK con le istruzioni (a)
; e le variabili dichiarate con var (d)
; use_strict: il token corrente e' la stringa "use strict"? (una direttiva) -> se si', in_strict = 1
use_strict:
    cmp dword [tok_type], TK_STR
    jne .r
    mov rax, [tok_val]
    cmp dword [rax + JS_LEN], 10
    jne .r
    mov rcx, 'use stri'
    cmp [rax + JS_DATA], rcx
    jne .r
    cmp word [rax + JS_DATA + 8], 'ct'
    jne .r
    mov qword [in_strict], 1
.r:
    ret

js_parse_program:
    push rbx
    push r12
    mov qword [var_list], 0
    mov qword [decl_count], 0
    mov qword [func_count], 0
    mov qword [in_strict], 0
    call lex_set
    call use_strict
    mov edi, S_BLOCK
    call node_new
    mov rbx, rax
    mov esi, TK_EOF
    call parse_list
    cmp dword [tok_type], TK_EOF    ; una '}' in piu' ferma la lista: e' un errore (prima: fine silenziosa)
    je .eof
    lea rdi, [m_unexpected]
    jmp throw_syntax
.eof:
    mov [rbx + JN_A], rax
    mov rax, [var_list]
    mov [rbx + JN_D], rax
    mov rax, rbx
    pop r12
    pop rbx
    ret

; parse_list: esi = TK_EOF o 0 (fino a '}') -> rax = primo nodo
parse_list:
    push rbx
    push r12
    push r13
    xor r12d, r12d
    xor r13d, r13d
    mov ebx, esi
.l:
    cmp dword [tok_type], TK_EOF
    je .end
    test ebx, ebx
    jnz .st
    IFNP '}', .st
    jmp .end
.st:
    call parse_statement
    test r12, r12
    jnz .app
    mov r12, rax
    mov r13, rax
    jmp .l
.app:
    mov [r13 + JN_NEXT], rax
    mov r13, rax
    jmp .l
.end:
    mov rax, r12
    pop r13
    pop r12
    pop rbx
    ret

parse_block:                    ; '{' istruzioni '}' -> S_BLOCK
    push rbx
    push r12
    mov r12, [decl_count]
    mov edi, '{'
    call expect
    mov edi, S_BLOCK
    call node_new
    mov rbx, rax
    xor esi, esi
    call parse_list
    mov [rbx + JN_A], rax
    mov edi, '}'
    call expect
    cmp [decl_count], r12
    je .r
    or dword [rbx + JN_FLAGS], JF_SCOPE
.r:
    mov rax, rbx
    pop r12
    pop rbx
    ret

parse_statement:
    IFNP '{', .n1
    jmp parse_block
.n1:
    IFNP ';', .n2
    call next_token
    mov edi, S_EMPTY
    jmp node_new
.n2:
    cmp dword [tok_type], TK_IDENT
    jne parse_expr_stmt
    mov rax, [tok_val]
    cmp rax, [kw + KW_var]
    je .var
    cmp rax, [kw + KW_let]
    je .let
    cmp rax, [kw + KW_const]
    je .const
    cmp rax, [kw + KW_function]
    je .func
    cmp rax, [kw + KW_if]
    je parse_if
    cmp rax, [kw + KW_for]
    je parse_for
    cmp rax, [kw + KW_while]
    je parse_while
    cmp rax, [kw + KW_with]
    je parse_with
    cmp rax, [kw + KW_do]
    je parse_do
    cmp rax, [kw + KW_return]
    je parse_return
    cmp rax, [kw + KW_break]
    je .break
    cmp rax, [kw + KW_continue]
    je .continue
    cmp rax, [kw + KW_throw]
    je parse_throw
    cmp rax, [kw + KW_try]
    je parse_try
    cmp rax, [kw + KW_switch]
    je parse_switch
    cmp rax, [kw + KW_class]
    je parse_class_stmt
    cmp rax, [kw + KW_async]
    je .asyncstmt
    jmp parse_expr_stmt
.asyncstmt:
    sub rsp, 48
    mov rdi, rsp
    call save_lex
    call next_token
    cmp dword [tok_nl], 0
    jne .asr
    IFNKW KW_function, .asr
    mov qword [pending_async], 1
    add rsp, 48
    jmp .func
.asr:
    mov rdi, rsp
    call restore_lex
    add rsp, 48
    jmp parse_expr_stmt
.var:
    xor edi, edi
    jmp parse_var_stmt
.let:
    mov edi, 1
    jmp parse_var_stmt
.const:
    mov edi, 2
    jmp parse_var_stmt
.func:
    push rbx
    mov edi, S_FUNC
    call node_new
    mov rbx, rax
    mov edi, 1
    call parse_function
    mov [rbx + JN_A], rax
    inc qword [decl_count]
    mov rax, rbx
    pop rbx
    ret
.break:
    mov edi, S_BREAK
    jmp .jump
.continue:
    mov edi, S_CONTINUE
.jump:
    push rdi
    push qword 0
    call next_token
    cmp dword [tok_type], TK_IDENT      ; break/continue con etichetta
    jne .j1
    cmp dword [tok_nl], 0
    jne .j1
    mov rax, [tok_val]
    mov [rsp], rax
    call next_token
.j1:
    call consume_semi
    mov rdi, [rsp + 8]
    call node_new
    pop rcx
    mov [rax + JN_A], rcx
    add rsp, 8
    ret


parse_expr_stmt:
    push rbx
    mov edi, S_EXPR
    call node_new
    mov rbx, rax
    call parse_expression
    mov [rbx + JN_A], rax
    cmp dword [rax], E_IDENT
    jne .nolabel
    IFNP ':', .nolabel
    call next_token             ; etichetta:  istruzione
    mov rcx, [rbx + JN_A]
    mov rcx, [rcx + JN_A]
    mov dword [rbx], S_LABEL
    mov [rbx + JN_A], rcx
    push rcx
    call parse_statement
    pop rcx
    mov [rbx + JN_B], rax
    mov edx, [rax]
    cmp edx, S_FOR
    je .lp
    cmp edx, S_FORIN
    je .lp
    cmp edx, S_WHILE
    je .lp
    cmp edx, S_DOWHILE
    jne .lend
.lp:
    mov [rax + JN_NAME], rcx
.lend:
    mov rax, rbx
    pop rbx
    ret
.nolabel:
    call consume_semi
    mov rax, rbx
    pop rbx
    ret

; parse_var_stmt: edi = 0 var, 1 let, 2 const
parse_var_stmt:
    push rbx
    push r12
    mov r12d, edi
    call next_token
    mov edi, S_VAR
    call node_new
    mov rbx, rax
    mov [rbx + JN_OP], r12d
    mov edi, r12d
    call parse_var_list
    mov [rbx + JN_A], rax
    call consume_semi
    test r12d, r12d
    jz .r
    inc qword [decl_count]
.r:
    mov rax, rbx
    pop r12
    pop rbx
    ret

; parse_var_list: edi = tipo -> rax = lista di S_DECL
parse_var_list:
    push rbx
    push r12
    push r13
    push r14
    mov r14d, edi
    xor r12d, r12d
    xor r13d, r13d
.l:
    mov edi, S_DECL
    call node_new
    mov rbx, rax
    IFNP '[', .a
    jmp .pat
.a:
    IFNP '{', .id
.pat:
    call parse_primary          ; il "bersaglio" e' un letterale: [a, b] o {a, b}
    mov [rbx + JN_A], rax
    test r14d, r14d
    jnz .init
    mov rdi, rax                ; var [a, b]: anche a e b sono variabili della funzione
    call add_pat_vars
    jmp .init
.id:
    cmp dword [tok_type], TK_IDENT
    jne .noident
    mov edi, E_IDENT
    call node_new
    mov rcx, [tok_val]
    mov [rax + JN_A], rcx
    mov [rbx + JN_A], rax
    test r14d, r14d
    jnz .nv
    mov rdi, rax
    call add_var
.nv:
    call next_token
.init:
    IFNP '=', .noinit
    call next_token
    call parse_assign
    mov [rbx + JN_B], rax
    cmp dword [rax], E_FUNC
    jne .noinit
    cmp qword [rax + JN_NAME], 0
    jne .noinit
    mov rcx, [rbx + JN_A]
    cmp dword [rcx], E_IDENT
    jne .noinit
    mov rcx, [rcx + JN_A]
    mov [rax + JN_NAME], rcx
.noinit:
    test r12, r12
    jnz .app
    mov r12, rbx
    mov r13, rbx
    jmp .more
.app:
    mov [r13 + JN_NEXT], rbx
    mov r13, rbx
.more:
    IFNP ',', .done
    call next_token
    jmp .l
.done:
    mov rax, r12
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.noident:
    lea rdi, [m_ident]
    jmp throw_syntax

; add_pat_vars: rdi = modello di destrutturazione: aggiunge alle var ogni nome che contiene
add_pat_vars:
    push rbx
    mov rbx, rdi
    mov eax, [rbx]
    cmp eax, E_IDENT
    je .id
    cmp eax, E_ASSIGN
    je .sub
    cmp eax, E_SPREAD
    je .sub
    cmp eax, E_ARRAY
    je .arr
    cmp eax, E_OBJECT
    je .obj
    jmp .out
.id:
    mov rdi, rbx
    call add_var
    jmp .out
.sub:
    mov rdi, [rbx + JN_A]
    test rdi, rdi
    jz .out
    call add_pat_vars
    jmp .out
.arr:
    mov rbx, [rbx + JN_A]
.al:
    test rbx, rbx
    jz .out
    mov rdi, rbx
    call add_pat_vars
    mov rbx, [rbx + JN_NEXT]
    jmp .al
.obj:
    mov rbx, [rbx + JN_A]
.ol:
    test rbx, rbx
    jz .out
    mov rdi, [rbx + JN_B]
    test rdi, rdi
    jz .on
    call add_pat_vars
.on:
    mov rbx, [rbx + JN_NEXT]
    jmp .ol
.out:
    pop rbx
    ret

; add_var: rdi = nodo E_IDENT -> lo aggiunge alle variabili var della funzione
add_var:
    push rbx
    mov rbx, rdi
    mov edi, E_IDENT
    call node_new
    mov rcx, [rbx + JN_A]
    mov [rax + JN_A], rcx
    mov rcx, [var_list]
    mov [rax + JN_NEXT], rcx
    mov [var_list], rax
    pop rbx
    ret

parse_if:
    push rbx
    call next_token
    mov edi, S_IF
    call node_new
    mov rbx, rax
    mov edi, '('
    call expect
    call parse_expression
    mov [rbx + JN_A], rax
    mov edi, ')'
    call expect
    call parse_statement
    mov [rbx + JN_B], rax
    IFNKW KW_else, .r
    call next_token
    call parse_statement
    mov [rbx + JN_C], rax
.r:
    mov rax, rbx
    pop rbx
    ret

parse_while:
    push rbx
    call next_token
    mov edi, S_WHILE
    call node_new
    mov rbx, rax
    mov edi, '('
    call expect
    call parse_expression
    mov [rbx + JN_A], rax
    mov edi, ')'
    call expect
    call parse_statement
    mov [rbx + JN_B], rax
    mov rax, rbx
    pop rbx
    ret

parse_with:                     ; with (espressione) istruzione
    push rbx
    call next_token
    mov edi, S_WITH
    call node_new
    mov rbx, rax
    mov edi, '('
    call expect
    call parse_expression
    mov [rbx + JN_A], rax
    mov edi, ')'
    call expect
    call parse_statement
    mov [rbx + JN_B], rax
    mov rax, rbx
    pop rbx
    ret

parse_do:
    push rbx
    call next_token
    mov edi, S_DOWHILE
    call node_new
    mov rbx, rax
    call parse_statement
    mov [rbx + JN_B], rax
    IFNKW KW_while, .bad
    call next_token
    mov edi, '('
    call expect
    call parse_expression
    mov [rbx + JN_A], rax
    mov edi, ')'
    call expect
    IFNP ';', .r
    call next_token
.r:
    mov rax, rbx
    pop rbx
    ret
.bad:
    lea rdi, [m_expected]
    jmp throw_syntax

parse_return:
    push rbx
    call next_token
    mov edi, S_RETURN
    call node_new
    mov rbx, rax
    cmp dword [tok_nl], 0
    jne .none
    IFNP ';', .a
    jmp .none
.a:
    IFNP '}', .b
    jmp .none
.b:
    cmp dword [tok_type], TK_EOF
    je .none
    call parse_expression
    mov [rbx + JN_A], rax
.none:
    call consume_semi
    mov rax, rbx
    pop rbx
    ret

parse_throw:
    push rbx
    call next_token
    mov edi, S_THROW
    call node_new
    mov rbx, rax
    call parse_expression
    mov [rbx + JN_A], rax
    call consume_semi
    mov rax, rbx
    pop rbx
    ret

parse_try:
    push rbx
    call next_token
    mov edi, S_TRY
    call node_new
    mov rbx, rax
    call parse_block
    mov [rbx + JN_A], rax
    IFNKW KW_catch, .fin
    call next_token
    push 0                      ; modello di destrutturazione del parametro (o 0)
    IFNP '(', .nocatchvar
    call next_token
    cmp dword [tok_type], TK_IDENT
    je .cid
    IFNP '[', .cp2
    jmp .cpat
.cp2:
    IFNP '{', .bad
.cpat:                          ; catch ({a, b}) -> catch (%c) { let {a, b} = %c; ... }
    call parse_primary
    mov [rsp], rax
    mov edi, E_IDENT
    call node_new
    mov rcx, [catch_name]
    mov [rax + JN_A], rcx
    mov [rbx + JN_B], rax
    jmp .cclose
.cid:
    mov edi, E_IDENT
    call node_new
    mov rcx, [tok_val]
    mov [rax + JN_A], rcx
    mov [rbx + JN_B], rax
    call next_token
.cclose:
    mov edi, ')'
    call expect
.nocatchvar:
    call parse_block
    mov [rbx + JN_C], rax
    pop rdx
    test rdx, rdx
    jz .fin
    push rax
    push rdx
    mov edi, S_DECL
    call node_new
    pop rdx
    mov [rax + JN_A], rdx
    push rax
    mov edi, E_IDENT
    call node_new
    mov rcx, [catch_name]
    mov [rax + JN_A], rcx
    pop rdx
    mov [rdx + JN_B], rax
    push rdx
    mov edi, S_VAR
    call node_new
    pop rdx
    mov dword [rax + JN_OP], 1
    mov [rax + JN_A], rdx
    pop rcx                     ; il blocco
    mov rdx, [rcx + JN_A]
    mov [rax + JN_NEXT], rdx
    mov [rcx + JN_A], rax
    or dword [rcx + JN_FLAGS], JF_SCOPE
.fin:
    IFNKW KW_finally, .r
    call next_token
    call parse_block
    mov [rbx + JN_D], rax
.r:
    mov rax, rbx
    pop rbx
    ret
.bad:
    lea rdi, [m_ident]
    jmp throw_syntax

parse_switch:
    push rbx
    push r12
    push r13
    call next_token
    mov edi, S_SWITCH
    call node_new
    mov rbx, rax
    mov edi, '('
    call expect
    call parse_expression
    mov [rbx + JN_A], rax
    mov edi, ')'
    call expect
    mov edi, '{'
    call expect
    xor r12d, r12d
    xor r13d, r13d
.case:
    IFNP '}', .c1
    jmp .end
.c1:
    mov edi, S_CASE
    call node_new
    push rax
    IFNKW KW_case, .def
    call next_token
    call parse_expression
    mov rcx, rax
    pop rax
    push rax
    mov [rax + JN_A], rcx
    jmp .colon
.def:
    IFNKW KW_default, .bad
    call next_token
.colon:
    mov edi, ':'
    call expect
    ; istruzioni fino al prossimo case/default/'}'
    xor r8d, r8d
    push r8
    xor r9d, r9d
    push r9
.st:
    IFNP '}', .s1
    jmp .stend
.s1:
    cmp dword [tok_type], TK_IDENT
    jne .s2
    mov rax, [tok_val]
    cmp rax, [kw + KW_case]
    je .stend
    cmp rax, [kw + KW_default]
    je .stend
.s2:
    cmp dword [tok_type], TK_EOF
    je .stend
    call parse_statement
    mov r9, [rsp]
    test r9, r9
    jnz .sapp
    mov [rsp + 8], rax
    mov [rsp], rax
    jmp .st
.sapp:
    mov [r9 + JN_NEXT], rax
    mov [rsp], rax
    jmp .st
.stend:
    pop r9
    pop r8                      ; r8 = primo statement
    pop rax                     ; il nodo S_CASE
    mov [rax + JN_B], r8
    test r12, r12
    jnz .capp
    mov r12, rax
    mov r13, rax
    jmp .case
.capp:
    mov [r13 + JN_NEXT], rax
    mov r13, rax
    jmp .case
.end:
    call next_token
    mov [rbx + JN_B], r12
    mov rax, rbx
    pop r13
    pop r12
    pop rbx
    ret
.bad:
    lea rdi, [m_expected]
    jmp throw_syntax

parse_for:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 64                 ; [rsp] stato del lessico (48 byte), [rsp + 48] nome
    mov r13, [func_count]
    call next_token
    mov qword [rsp + 40], 0     ; 1 = for await (solo nelle funzioni async)
    cmp dword [tok_type], TK_IDENT
    jne .noaw
    mov rax, [tok_val]
    cmp rax, [kw + KW_await]
    jne .noaw
    cmp qword [in_async], 0
    je .noaw
    mov qword [rsp + 40], 1
    call next_token
.noaw:
    mov rax, [rsp + 40]
    mov [for_await], rax
    mov edi, '('
    call expect
    mov rdi, rsp
    call save_lex
    mov r12d, -1                ; tipo di dichiarazione: -1 nessuna
    cmp dword [tok_type], TK_IDENT
    jne .head
    mov rax, [tok_val]
    cmp rax, [kw + KW_var]
    jne .l1
    xor r12d, r12d
    jmp .kind
.l1:
    cmp rax, [kw + KW_let]
    jne .l2
    mov r12d, 1
    jmp .kind
.l2:
    cmp rax, [kw + KW_const]
    jne .head
    mov r12d, 2
.kind:
    call next_token
.head:                          ; for-in/of ha la forma  nome of|in ...
    mov qword [rsp + 56], 0
    IFNP '[', .hb                ; anche senza dichiarazione: for ([a, b] of m)
    jmp .hpat
.hb:
    IFNP '{', .hid
.hpat:                          ; for (const [a, b] of ...): un modello al posto del nome
    call parse_primary
    mov [rsp + 48], rax
    mov qword [rsp + 56], 1
    jmp .hafter
.hid:
    cmp dword [tok_type], TK_IDENT
    jne .plain
    mov rax, [tok_val]
    mov [rsp + 48], rax
    call next_token
.hafter:
    IFNKW KW_of, .tryin
    mov r14d, 1
    add r14, [for_await]          ; for await (... of ...): 2
    jmp .forin
.tryin:
    IFNKW KW_in, .plain
    xor r14d, r14d
.forin:
    mov edi, S_FORIN
    call node_new
    mov rbx, rax
    mov [rbx + JN_OP], r14d
    cmp qword [rsp + 56], 0
    jne .haspat
    mov edi, E_IDENT
    call node_new
    mov rcx, [rsp + 48]
    mov [rax + JN_A], rcx
    jmp .gotr8
.haspat:
    mov rax, [rsp + 48]
.gotr8:
    mov r8, rax                 ; bersaglio
    cmp r12d, -1
    je .settarget
    mov edi, S_VAR
    call node_new
    mov [rax + JN_OP], r12d
    mov r9, rax
    mov edi, S_DECL
    call node_new
    mov [rax + JN_A], r8
    mov [r9 + JN_A], rax
    test r12d, r12d
    jnz .vt
    mov rdi, r8                 ; for (var x of ...) / for (var [a, b] of ...)
    push r9
    call add_pat_vars
    pop r9
.vt:
    mov r8, r9
.settarget:
    mov [rbx + JN_A], r8
    call next_token             ; oltre of / in
    test r14d, r14d             ; for-in: Expression (anche "a, b");
    jnz .ofrhs                  ; for-of: AssignmentExpression
    call parse_expression
    jmp .rhs
.ofrhs:
    call parse_assign
.rhs:
    mov [rbx + JN_B], rax
    mov edi, ')'
    call expect
    call parse_statement
    mov [rbx + JN_C], rax
    cmp r12d, 1
    jl .fcl
    or dword [rbx + JN_FLAGS], JF_LET
.fcl:
    cmp [func_count], r13
    je .fr
    or dword [rbx + JN_FLAGS], JF_CLOSURE
.fr:
    mov rax, rbx
    jmp .ret
.plain:
    mov rdi, rsp
    call restore_lex
    mov edi, S_FOR
    call node_new
    mov rbx, rax
    cmp r12d, -1
    jne .decl
    IFNP ';', .expr
    jmp .semi1
.expr:
    call parse_expression
    mov r8, rax
    mov edi, S_EXPR
    call node_new
    mov [rax + JN_A], r8
    mov [rbx + JN_A], rax
    jmp .semi1
.decl:
    call next_token             ; oltre var/let/const
    mov edi, S_VAR
    call node_new
    mov [rax + JN_OP], r12d
    push rax
    mov edi, r12d
    call parse_var_list
    pop rcx
    mov [rcx + JN_A], rax
    mov [rbx + JN_A], rcx
    test r12d, r12d
    jz .semi1
    or dword [rbx + JN_FLAGS], JF_LET
.semi1:
    mov edi, ';'
    call expect
    IFNP ';', .test
    jmp .semi2
.test:
    call parse_expression
    mov [rbx + JN_B], rax
.semi2:
    mov edi, ';'
    call expect
    IFNP ')', .upd
    jmp .rp
.upd:
    call parse_expression
    mov [rbx + JN_C], rax
.rp:
    mov edi, ')'
    call expect
    call parse_statement
    mov [rbx + JN_D], rax
    cmp [func_count], r13
    je .nc
    or dword [rbx + JN_FLAGS], JF_CLOSURE
.nc:
    mov rax, rbx
.ret:
    add rsp, 64
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; save_lex/restore_lex: rdi = 48 byte di stato
save_lex:
    mov rax, [lx_pos]
    mov [rdi], rax
    mov eax, [tok_type]
    mov [rdi + 8], eax
    mov eax, [tok_nl]
    mov [rdi + 12], eax
    mov rax, [tok_val]
    mov [rdi + 16], rax
    mov rax, [tok_len]
    mov [rdi + 24], rax
    mov rax, [lx_line]
    mov [rdi + 32], rax
    mov rax, [lx_end]
    mov [rdi + 40], rax
    ret
restore_lex:
    mov rax, [rdi]
    mov [lx_pos], rax
    mov eax, [rdi + 8]
    mov [tok_type], eax
    mov eax, [rdi + 12]
    mov [tok_nl], eax
    mov rax, [rdi + 16]
    mov [tok_val], rax
    mov rax, [rdi + 24]
    mov [tok_len], rax
    mov rax, [rdi + 32]
    mov [lx_line], rax
    mov rax, [rdi + 40]
    mov [lx_end], rax
    ret

; ============================================================================
;  Funzioni
; ============================================================================
; parse_function: edi = 1 se e' una dichiarazione -> rax = nodo E_FUNC (il token e' "function")
parse_function:
    push rbx
    call next_token
    IFNP '*', .nostar
    call next_token
    mov qword [pending_gen], 1
.nostar:
    mov edi, E_FUNC
    call node_new
    mov rbx, rax
    inc qword [func_count]
    cmp dword [tok_type], TK_IDENT
    jne .params
    mov rcx, [tok_val]
    mov [rbx + JN_C], rcx
    call next_token
.params:
    call parse_params
    call parse_func_body
    mov rax, rbx
    pop rbx
    ret

; parse_params: rbx = nodo funzione, il token e' '(' -> parametri in a
parse_params:
    push r12
    push r13
    ; async/function* in sospeso appartengono alla funzione, non alle frecce dei valori predefiniti
    push qword [pending_async]
    push qword [pending_gen]
    mov qword [pending_async], 0
    mov qword [pending_gen], 0
    mov edi, '('
    call expect
    xor r12d, r12d
    xor r13d, r13d
.l:
    IFNP ')', .p
    jmp .end
.p:
    IFNP P_ELLIPSIS, .id
    call next_token
    mov r13d, 1                 ; parametro "resto"
.id:
    cmp dword [tok_type], TK_IDENT
    jne .maybepat
    mov edi, E_IDENT
    call node_new
    mov rcx, [tok_val]
    mov [rax + JN_A], rcx
    mov [rax + JN_OP], r13d
    push rax
    call next_token
.afterid:
    IFNP '=', .nodef
    call next_token
    call parse_assign
    mov rcx, [rsp]
    mov [rcx + JN_B], rax
.nodef:
    pop rax
    test r12, r12
    jnz .app
    mov [rbx + JN_A], rax
    mov r12, rax
    jmp .more
.app:
    mov [r12 + JN_NEXT], rax
    mov r12, rax
.more:
    IFNP ',', .end
    call next_token
    jmp .l
.end:
    mov edi, ')'
    call expect
    pop qword [pending_gen]
    pop qword [pending_async]
    pop r13
    pop r12
    ret
.bad:
    lea rdi, [m_ident]
    jmp throw_syntax
.maybepat:                      ; parametro destrutturato: ([a, b]) o ({x, y}) -> %pNN, e nel corpo let <modello> = %pNN
    IFNP '[', .mp2
    jmp .pat
.mp2:
    IFNP '{', .bad
.pat:
    call parse_primary
    push rax                    ; modello
    xor edx, edx                ; indice del parametro
    test r12, r12
    jz .ix
    mov rcx, [rbx + JN_A]
.ic:
    test rcx, rcx
    jz .ix
    inc edx
    mov rcx, [rcx + JN_NEXT]
    jmp .ic
.ix:
    sub rsp, 16
    mov word [rsp], '%p'
    mov eax, edx
    xor edx, edx
    mov ecx, 10
    div ecx
    add al, '0'
    add dl, '0'
    mov [rsp + 2], al
    mov [rsp + 3], dl
    mov rdi, rsp
    mov esi, 4
    call intern_bytes
    add rsp, 16
    push rax                    ; nome
    mov edi, S_DECL
    call node_new
    mov rcx, [rsp + 8]
    mov [rax + JN_A], rcx
    push rax                    ; dichiarazione
    mov edi, E_IDENT
    call node_new
    mov rcx, [rsp + 8]
    mov [rax + JN_A], rcx
    pop rdi
    mov [rdi + JN_B], rax
    lea rcx, [rbx + JN_D]       ; in coda alla lista delle dichiarazioni (nel nodo funzione, fino al corpo)
.w: mov rdx, [rcx]
    test rdx, rdx
    jz .we
    lea rcx, [rdx + JN_NEXT]
    jmp .w
.we:
    mov [rcx], rdi
    mov edi, E_IDENT
    call node_new
    pop rcx
    mov [rax + JN_A], rcx
    mov [rax + JN_OP], r13d
    add rsp, 8
    push rax
    jmp .afterid

; prepend_pats: rbx = nodo funzione, rdi = lista di S_DECL dei parametri destrutturati (o 0):
; mette "let <modelli> = %pNN;" in testa al corpo
prepend_pats:
    test rdi, rdi
    jz .r
    push rdi
    mov edi, S_VAR
    call node_new
    pop rdi
    mov dword [rax + JN_OP], 1
    mov [rax + JN_A], rdi
    mov rcx, [rbx + JN_B]
    mov [rax + JN_NEXT], rcx
    mov [rbx + JN_B], rax
.r: ret

; parse_func_body: rbx = nodo funzione, il token e' '{' -> istruzioni in b, var in d
parse_func_body:
    push qword [rbx + JN_D]     ; parametri destrutturati (da parse_params)
    mov qword [rbx + JN_D], 0
    push r12
    push r13
    push qword [in_strict]
    push qword [in_gen]
    push qword [in_async]
    mov rax, [pending_async]
    mov [in_async], rax
    mov qword [pending_async], 0
    test rax, rax
    jz .nasy
    or dword [rbx + JN_FLAGS], JF_GEN | JF_ASYNC
.nasy:
    mov rax, [pending_gen]
    mov [in_gen], rax
    mov qword [pending_gen], 0
    test rax, rax
    jz .ng
    or dword [rbx + JN_FLAGS], JF_GEN
    cmp qword [in_async], 0
    je .ng
    or dword [rbx + JN_FLAGS], JF_AGEN
.ng:
    mov r12, [var_list]
    mov r13, [uses_args]
    mov qword [var_list], 0
    mov qword [uses_args], 0
    mov edi, '{'
    call expect
    call use_strict             ; "use strict" in testa al corpo
    cmp qword [in_strict], 0
    je .sl
    or dword [rbx + JN_FLAGS], JF_STRICT
.sl:
    xor esi, esi
    call parse_list
    mov [rbx + JN_B], rax
    mov edi, '}'
    call expect
    mov rax, [var_list]
    mov [rbx + JN_D], rax
    cmp qword [uses_args], 0
    je .na
    or dword [rbx + JN_FLAGS], JF_ARGS
.na:
    mov [var_list], r12
    mov [uses_args], r13
    pop qword [in_async]
    pop qword [in_gen]
    pop qword [in_strict]
    pop r13
    pop r12
    pop rdi
    jmp prepend_pats

; parse_arrow: il token e' il nome del parametro o '(' -> rax = E_FUNC
parse_arrow:
    push rbx
    push r12
    push r13
    mov edi, E_FUNC
    call node_new
    mov rbx, rax
    inc qword [func_count]
    or dword [rbx + JN_FLAGS], JF_ARROW
    cmp qword [pending_async], 0
    je .noasync
    or dword [rbx + JN_FLAGS], JF_GEN | JF_ASYNC
    mov qword [pending_async], 0
.noasync:
    cmp dword [tok_type], TK_IDENT
    jne .paren
    mov edi, E_IDENT
    call node_new
    mov rcx, [tok_val]
    mov [rax + JN_A], rcx
    mov [rbx + JN_A], rax
    call next_token
    jmp .arrow
.paren:
    call parse_params
.arrow:
    mov edi, P_ARROW
    call expect
    IFNP '{', .expr
    test dword [rbx + JN_FLAGS], JF_ASYNC
    jz .nb
    mov qword [pending_async], 1
.nb:
    call parse_func_body
    jmp .done
.expr:                          ; corpo a espressione: return <espressione>
    mov r12, [var_list]
    mov r13, [uses_args]
    mov qword [var_list], 0
    push qword [in_async]
    xor eax, eax
    test dword [rbx + JN_FLAGS], JF_ASYNC
    setnz al
    mov [in_async], rax
    call parse_assign
    pop qword [in_async]
    mov r8, rax
    mov edi, S_RETURN
    call node_new
    mov [rax + JN_A], r8
    mov [rbx + JN_B], rax
    mov [var_list], r12
    mov [uses_args], r13
    mov rdi, [rbx + JN_D]
    mov qword [rbx + JN_D], 0
    call prepend_pats
.done:
    mov rax, rbx
    pop r13
    pop r12
    pop rbx
    ret

; is_arrow_ahead: il token e' un identificatore o '(' -> eax = 1 se segue una freccia
is_arrow_ahead:
    push rbx
    sub rsp, 48
    mov rdi, rsp
    call save_lex
    xor ebx, ebx
    cmp dword [tok_type], TK_IDENT
    jne .paren
    call next_token
    jmp .check
.paren:
    call next_token             ; oltre '('
    mov ecx, 1
.scan:
    cmp dword [tok_type], TK_EOF
    je .no
    cmp dword [tok_type], TK_PUNCT
    jne .adv
    cmp qword [tok_val], '('
    jne .c2
    inc ecx
    jmp .adv
.c2:
    cmp qword [tok_val], ')'
    jne .adv
    dec ecx
    jz .close
.adv:
    push rcx
    call next_token
    pop rcx
    jmp .scan
.close:
    call next_token
.check:
    cmp dword [tok_type], TK_PUNCT
    jne .no
    cmp qword [tok_val], P_ARROW
    jne .no
    mov ebx, 1
.no:
    mov rdi, rsp
    call restore_lex
    add rsp, 48
    mov eax, ebx
    pop rbx
    ret

; ============================================================================
;  Espressioni
; ============================================================================
parse_expression:
    push rbx
    call parse_assign
    mov rbx, rax
.l:
    IFNP ',', .done
    call next_token
    call parse_assign
    mov r8, rax
    push r8
    mov edi, E_SEQ
    call node_new
    pop r8
    mov [rax + JN_A], rbx
    mov [rax + JN_B], r8
    mov rbx, rax
    jmp .l
.done:
    mov rax, rbx
    pop rbx
    ret

parse_assign:
    push rbx
    push r12
    cmp dword [tok_type], TK_IDENT
    jne .p
    mov rax, [tok_val]
    cmp rax, [kw + KW_yield]
    jne .ny
    cmp qword [in_gen], 0
    jne .yield
.ny:
    cmp rax, [kw + KW_function]     ; le parole chiave non sono parametri
    je .norm
    cmp rax, [kw + KW_new]
    je .norm
    cmp rax, [kw + KW_typeof]
    je .norm
    call is_arrow_ahead
    test eax, eax
    jz .norm
    call parse_arrow
    jmp .out
.p:
    IFNP '(', .norm
    call is_arrow_ahead
    test eax, eax
    jz .norm
    call parse_arrow
    jmp .out
.yield:                         ; yield [espressione]  /  yield* iterabile
    call next_token
    mov edi, E_YIELD
    call node_new
    mov rbx, rax
    cmp qword [in_async], 0         ; in un async function*: yield marcato (4)
    je .yna
    mov dword [rbx + JN_FLAGS], 4
.yna:
    IFNP '*', .y1
    call next_token
    or dword [rbx + JN_FLAGS], 1
    jmp .yarg
.y1:
    cmp dword [tok_nl], 0
    jne .ydone
    cmp dword [tok_type], TK_EOF
    je .ydone
    cmp dword [tok_type], TK_PUNCT
    jne .yarg
    mov rax, [tok_val]
    cmp eax, ')'
    je .ydone
    cmp eax, ']'
    je .ydone
    cmp eax, '}'
    je .ydone
    cmp eax, ','
    je .ydone
    cmp eax, ';'
    je .ydone
    cmp eax, ':'
    je .ydone
.yarg:
    call parse_assign
    mov [rbx + JN_A], rax
.ydone:
    mov rax, rbx
    jmp .out
.norm:
    call parse_conditional
    mov rbx, rax
    cmp dword [tok_type], TK_PUNCT
    jne .ret
    mov rax, [tok_val]
    mov r12d, eax
    cmp eax, '='
    je .assign
    cmp eax, P_ADDEQ
    je .assign
    cmp eax, P_SUBEQ
    je .assign
    cmp eax, P_MULEQ
    je .assign
    cmp eax, P_DIVEQ
    je .assign
    cmp eax, P_MODEQ
    je .assign
    cmp eax, P_ANDEQ
    je .assign
    cmp eax, P_OREQ
    je .assign
    cmp eax, P_XOREQ
    je .assign
    cmp eax, P_ANDANDEQ
    je .assign
    cmp eax, P_OROREQ
    je .assign
    cmp eax, P_NULLEQ
    je .assign
    cmp eax, P_SHLEQ            ; <<= >>= >>>=
    jb .ret
    cmp eax, P_USHREQ
    jbe .assign
    cmp eax, P_POWEQ
    je .assign
    jmp .ret
.assign:
    mov eax, [rbx]
    cmp eax, E_IDENT
    je .okt
    cmp eax, E_MEMBER
    je .okt
    cmp eax, E_INDEX
    je .okt
    cmp eax, E_ARRAY
    je .okt
    cmp eax, E_OBJECT
    je .okt
    lea rdi, [m_target]
    jmp throw_syntax
.okt:
    call next_token
    call parse_assign
    mov r8, rax
    push r8
    mov edi, E_ASSIGN
    call node_new
    pop r8
    mov [rax + JN_OP], r12d
    mov [rax + JN_A], rbx
    mov [rax + JN_B], r8
    mov rbx, rax
.ret:
    mov rax, rbx
.out:
    pop r12
    pop rbx
    ret

parse_conditional:
    push rbx
    push r12
    mov edi, 1
    call parse_binary
    mov rbx, rax
    IFNP '?', .done
    call next_token
    call parse_assign
    mov r12, rax
    mov edi, ':'
    call expect
    call parse_assign
    mov r8, rax
    push r8
    mov edi, E_COND
    call node_new
    pop r8
    mov [rax + JN_A], rbx
    mov [rax + JN_B], r12
    mov [rax + JN_C], r8
    mov rbx, rax
.done:
    mov rax, rbx
    pop r12
    pop rbx
    ret

; binop: il token attuale -> eax = precedenza (0 = non e' un operatore binario), edx = codice
binop:
    cmp dword [tok_type], TK_PUNCT
    jne .kw
    mov rdx, [tok_val]
    mov eax, 1
    cmp edx, P_NULLISH
    je .r
    mov eax, 2
    cmp edx, P_OROR
    je .r
    mov eax, 3
    cmp edx, P_ANDAND
    je .r
    mov eax, 4
    cmp edx, '|'
    je .r
    mov eax, 5
    cmp edx, '^'
    je .r
    mov eax, 6
    cmp edx, '&'
    je .r
    mov eax, 7
    cmp edx, P_EQ2
    je .r
    cmp edx, P_NE2
    je .r
    cmp edx, P_EQ3
    je .r
    cmp edx, P_NE3
    je .r
    mov eax, 8
    cmp edx, '<'
    je .r
    cmp edx, '>'
    je .r
    cmp edx, P_LE
    je .r
    cmp edx, P_GE
    je .r
    mov eax, 9
    cmp edx, P_SHL
    je .r
    cmp edx, P_SHR
    je .r
    cmp edx, P_USHR
    je .r
    mov eax, 10
    cmp edx, '+'
    je .r
    cmp edx, '-'
    je .r
    mov eax, 11
    cmp edx, '*'
    je .r
    cmp edx, '/'
    je .r
    cmp edx, '%'
    je .r
    mov eax, 12
    cmp edx, P_POW
    je .r
    xor eax, eax
.r:
    ret
.kw:
    cmp dword [tok_type], TK_IDENT
    jne .none
    mov rcx, [tok_val]
    cmp rcx, [kw + KW_in]
    jne .k2
    mov eax, 8
    mov edx, OP_IN
    ret
.k2:
    cmp rcx, [kw + KW_instanceof]
    jne .none
    mov eax, 8
    mov edx, OP_INSTANCEOF
    ret
.none:
    xor eax, eax
    ret

parse_binary:                   ; edi = precedenza minima
    push rbx
    push r12
    push r13
    push r14
    mov r12d, edi
    call parse_unary
    mov rbx, rax
.l:
    call binop
    test eax, eax
    jz .done
    cmp eax, r12d
    jb .done
    mov r13d, eax
    mov r14d, edx
    call next_token
    lea edi, [r13 + 1]
    cmp r14d, P_POW
    jne .rhs
    mov edi, r13d               ; ** si associa a destra
.rhs:
    call parse_binary
    push rax
    mov edi, E_BINARY
    cmp r14d, P_ANDAND
    je .lg
    cmp r14d, P_OROR
    je .lg
    cmp r14d, P_NULLISH
    jne .mk
.lg:
    mov edi, E_LOGICAL
.mk:
    call node_new
    pop r8
    mov [rax + JN_OP], r14d
    mov [rax + JN_A], rbx
    mov [rax + JN_B], r8
    cmp r14d, OP_IN             ; #x in o: il nome privato e' la chiave (una stringa)
    jne .nopriv
    cmp dword [rbx], E_IDENT
    jne .nopriv
    mov rcx, [rbx + JN_A]
    cmp byte [rcx + JS_DATA], 1
    jne .nopriv
    mov dword [rbx], E_STR
.nopriv:
    mov rbx, rax
    jmp .l
.done:
    mov rax, rbx
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

parse_unary:
    push rbx
    push r12
    cmp dword [tok_type], TK_PUNCT
    jne .kw
    jmp .punct
.await:                         ; await x  =  yield x (lo pilota la Promise di __asyncRun)
    call next_token
    call parse_unary
    mov rbx, rax
    mov edi, E_YIELD
    call node_new
    mov [rax + JN_A], rbx
    mov dword [rax + JN_FLAGS], 2
    pop r12
    pop rbx
    ret
.punct:
    mov rax, [tok_val]
    cmp eax, '!'
    je .un
    cmp eax, '-'
    je .un
    cmp eax, '+'
    je .un
    cmp eax, '~'
    je .un
    cmp eax, P_INC
    je .upd
    cmp eax, P_DEC
    je .upd
    jmp .post
.un:
    mov r12d, eax
    call next_token
    call parse_unary
    mov r8, rax
    push r8
    mov edi, E_UNARY
    call node_new
    pop r8
    mov [rax + JN_OP], r12d
    mov [rax + JN_A], r8
    jmp .out
.upd:
    mov r12d, eax
    call next_token
    call parse_unary
    mov r8, rax
    push r8
    mov edi, E_UPDATE
    call node_new
    pop r8
    mov [rax + JN_OP], r12d
    mov [rax + JN_A], r8
    jmp .out
.kw:
    cmp dword [tok_type], TK_IDENT
    jne .post
    mov rax, [tok_val]
    cmp rax, [kw + KW_await]
    jne .nawait
    cmp qword [in_async], 0
    jne .await
.nawait:
    cmp rax, [kw + KW_typeof]
    jne .k1
    mov r12d, E_TYPEOF
    jmp .kwun
.k1:
    cmp rax, [kw + KW_delete]
    jne .k2
    mov r12d, E_DELETE
    jmp .kwun
.k2:
    cmp rax, [kw + KW_void]
    jne .post
    mov r12d, E_UNARY
.kwun:
    call next_token
    call parse_unary
    mov r8, rax
    push r8
    mov edi, r12d
    call node_new
    pop r8
    mov [rax + JN_A], r8
    cmp r12d, E_UNARY
    jne .out
    mov dword [rax + JN_OP], 'v'
    jmp .out
.post:
    call parse_call
    mov rbx, rax
    cmp dword [tok_nl], 0
    jne .nopost
    cmp dword [tok_type], TK_PUNCT
    jne .nopost
    mov rax, [tok_val]
    cmp eax, P_INC
    je .pp
    cmp eax, P_DEC
    jne .nopost
.pp:
    mov r12d, eax
    call next_token
    mov edi, E_UPDATE
    call node_new
    mov [rax + JN_OP], r12d
    mov dword [rax + JN_FLAGS], 1       ; suffisso
    mov [rax + JN_A], rbx
    jmp .out
.nopost:
    mov rax, rbx
.out:
    pop r12
    pop rbx
    ret

; parse_args: il token e' '(' -> rax = lista (primo nodo, 0 se vuota)
parse_args:
    push rbx
    push r12
    mov edi, '('
    call expect
    xor ebx, ebx
    xor r12d, r12d
.l:
    IFNP ')', .a
    jmp .end
.a:
    IFNP P_ELLIPSIS, .e
    call next_token
    call parse_assign
    mov r8, rax
    push r8
    mov edi, E_SPREAD
    call node_new
    pop r8
    mov [rax + JN_A], r8
    jmp .have
.e:
    call parse_assign
.have:
    test rbx, rbx
    jnz .app
    mov rbx, rax
    mov r12, rax
    jmp .more
.app:
    mov [r12 + JN_NEXT], rax
    mov r12, rax
.more:
    IFNP ',', .end
    call next_token
    jmp .l
.end:
    mov edi, ')'
    call expect
    mov rax, rbx
    pop r12
    pop rbx
    ret

parse_call:
    push rbx
    push r12
    push qword 0                ; 4 dopo il primo ?. (gli anelli seguenti sono nella catena)
    push qword 0
    IFNKW KW_new, .prim
    call parse_new
    jmp .have
.prim:
    call parse_primary
.have:
    mov rbx, rax
.l:
    cmp dword [tok_type], TK_TEMPLATE
    je .tag
    cmp dword [tok_type], TK_PUNCT
    jne .done
    mov rax, [tok_val]
    cmp eax, '.'
    je .dot
    cmp eax, P_QDOT
    je .qdot
    cmp eax, '['
    je .idx
    cmp eax, '('
    je .call
    jmp .done
.dot:
    xor r12d, r12d
    jmp .name
.qdot:
    mov r12d, 1
    call next_token
    IFNP '(', .q1
    jmp .callq
.q1:
    IFNP '[', .q2
    jmp .idxq
.q2:
    jmp .name2
.name:
    call next_token
.name2:
    cmp dword [tok_type], TK_IDENT
    jne .bad
    mov edi, E_MEMBER
    call node_new
    mov [rax + JN_A], rbx
    mov rcx, [tok_val]
    mov [rax + JN_B], rcx
    call .chain
    mov rbx, rax
    call next_token
    jmp .l
.idx:
    xor r12d, r12d
    jmp .idx1
.idxq:
    mov r12d, 1
.idx1:
    call next_token
    call parse_expression
    mov r8, rax
    push r8
    mov edi, ']'
    call expect
    mov edi, E_INDEX
    call node_new
    pop r8
    mov [rax + JN_A], rbx
    mov [rax + JN_B], r8
    call .chain
    mov rbx, rax
    jmp .l
.call:
    xor r12d, r12d
    jmp .call1
.callq:
    mov r12d, 1
.call1:
    call parse_args
    mov r8, rax
    push r8
    mov edi, E_CALL
    call node_new
    pop r8
    mov [rax + JN_A], rbx
    mov [rax + JN_B], r8
    call .chain
    mov rbx, rax
    jmp .l
.tag:
    call parse_template
    push rax
    mov edi, E_TAGGED
    call node_new
    mov [rax + JN_A], rbx
    pop rcx
    mov [rax + JN_B], rcx
    mov rbx, rax
    jmp .l
.done:
    mov rax, rbx
    cmp qword [rsp], 0
    je .d1
    or dword [rax + JN_FLAGS], 8  ; fine della catena: l'interruzione diventa undefined
.d1:
    add rsp, 16
    pop r12
    pop rbx
    ret
.chain:                         ; rax = nodo: flag 1 se ?., 4 se dentro una catena (chiamata: [rsp] sposta di 8)
    mov ecx, r12d
    or ecx, [rsp + 8]
    mov [rax + JN_FLAGS], ecx
    test r12d, r12d
    jz .ch1
    mov qword [rsp + 8], 4
.ch1:
    ret
.bad:
    lea rdi, [m_ident]
    jmp throw_syntax

parse_new:                      ; new X(args)
    push rbx
    push r12
    call next_token
    IFNP '.', .nt0                ; new.target
    call next_token
    call next_token
    mov edi, E_NEWTARGET
    call node_new
    pop r12
    pop rbx
    ret
.nt0:
    IFNKW KW_new, .p
    call parse_new
    jmp .have
.p:
    call parse_primary
.have:
    mov rbx, rax
.l:                             ; solo membri: new a.b.C(...)
    cmp dword [tok_type], TK_PUNCT
    jne .args
    mov rax, [tok_val]
    cmp eax, '.'
    jne .br
    call next_token
    cmp dword [tok_type], TK_IDENT
    jne .bad
    mov edi, E_MEMBER
    call node_new
    mov [rax + JN_A], rbx
    mov rcx, [tok_val]
    mov [rax + JN_B], rcx
    mov rbx, rax
    call next_token
    jmp .l
.br:
    cmp eax, '['
    jne .args
    call next_token
    call parse_expression
    mov r8, rax
    push r8
    mov edi, ']'
    call expect
    mov edi, E_INDEX
    call node_new
    pop r8
    mov [rax + JN_A], rbx
    mov [rax + JN_B], r8
    mov rbx, rax
    jmp .l
.args:
    xor r12d, r12d
    IFNP '(', .mk
    call parse_args
    mov r12, rax
.mk:
    mov edi, E_NEW
    call node_new
    mov [rax + JN_A], rbx
    mov [rax + JN_B], r12
    pop r12
    pop rbx
    ret
.bad:
    lea rdi, [m_ident]
    jmp throw_syntax

parse_primary:
    push rbx
    push r12
    mov eax, [tok_type]
    cmp eax, TK_NUM
    je .num
    cmp eax, TK_BIGINT
    je .bigint
    cmp eax, TK_STR
    je .str
    cmp eax, TK_TEMPLATE
    je .tmpl
    cmp eax, TK_REGEX
    je .regex
    cmp eax, TK_IDENT
    je .ident
    cmp eax, TK_PUNCT
    jne .bad
    mov rax, [tok_val]
    cmp eax, '('
    je .paren
    cmp eax, '['
    je .array
    cmp eax, '{'
    je .object
.bad:
    lea rdi, [m_unexpected]
    jmp throw_syntax
.bigint:
    mov edi, E_BIGINT
    call node_new
    mov rcx, [tok_val]
    mov [rax + JN_A], rcx
    jmp .adv
.num:
    mov edi, E_NUM
    call node_new
    mov rcx, [tok_val]
    mov [rax + JN_A], rcx
    jmp .adv
.str:
    mov edi, E_STR
    call node_new
    mov rcx, [tok_val]
    mov [rax + JN_A], rcx
    jmp .adv
.regex:
    mov edi, E_REGEX
    call node_new
    mov rcx, [tok_val]
    mov [rax + JN_A], rcx
    jmp .adv
.adv:
    mov rbx, rax
    call next_token
    mov rax, rbx
    jmp .out
.paren:
    call next_token
    call parse_expression
    mov rbx, rax
    mov edi, ')'
    call expect
    mov rax, rbx
    jmp .out
.tmpl:
    call parse_template
    jmp .out
.ident:
    mov rax, [tok_val]
    mov edi, E_TRUE
    cmp rax, [kw + KW_true]
    je .lit
    mov edi, E_FALSE
    cmp rax, [kw + KW_false]
    je .lit
    mov edi, E_NULL
    cmp rax, [kw + KW_null]
    je .lit
    mov edi, E_UNDEF
    cmp rax, [kw + KW_undefined]
    je .lit
    mov edi, E_THIS
    cmp rax, [kw + KW_this]
    je .lit
    cmp rax, [kw + KW_function]
    jne .id
    xor edi, edi
    call parse_function
    jmp .out
.id:
    cmp rax, [kw + KW_async]
    je .async
    mov edi, E_SUPER
    cmp rax, [kw + KW_super]
    jne .nosup
    mov qword [saw_super], 1
    jmp .lit
.nosup:
    cmp rax, [kw + KW_class]
    je .cls
    cmp rax, [kw + KW_arguments]
    jne .id2
    mov qword [uses_args], 1
.id2:
    mov edi, E_IDENT
    call node_new
    mov rcx, [tok_val]
    mov [rax + JN_A], rcx
    jmp .adv
.cls:
    call parse_class
    jmp .out
.async:                         ; async function / async (x) => / async x =>  (altrimenti e' un nome)
    sub rsp, 48
    mov rdi, rsp
    call save_lex
    call next_token
    cmp dword [tok_nl], 0
    jne .arest
    cmp dword [tok_type], TK_IDENT
    jne .ay1
    mov rax, [tok_val]
    cmp rax, [kw + KW_function]
    jne .ay2
    mov qword [pending_async], 1
    add rsp, 48
    xor edi, edi
    call parse_function
    jmp .out
.ay2:
    call is_arrow_ahead
    test eax, eax
    jz .arest
    jmp .aarrow
.ay1:
    IFNP '(', .arest
    call is_arrow_ahead
    test eax, eax
    jz .arest
.aarrow:
    mov qword [pending_async], 1
    add rsp, 48
    call parse_arrow
    jmp .out
.arest:
    mov rdi, rsp
    call restore_lex
    add rsp, 48
    mov edi, E_IDENT
    call node_new
    mov rcx, [tok_val]
    mov [rax + JN_A], rcx
    jmp .adv
.lit:
    call node_new
    jmp .adv
; ---- [a, b, ...c] ----
.array:
    call next_token
    mov edi, E_ARRAY
    call node_new
    mov rbx, rax
    xor r12d, r12d
.al:
    IFNP ']', .a1
    jmp .aend
.a1:
    IFNP ',', .a2
    mov edi, E_UNDEF            ; buco: [1,,3] (JN_OP 1: non e' la parola undefined)
    call node_new
    mov dword [rax + JN_OP], 1
    push rax
    call next_token
    pop rax
    jmp .aapp
.a2:
    IFNP P_ELLIPSIS, .a3
    call next_token
    call parse_assign
    mov r8, rax
    push r8
    mov edi, E_SPREAD
    call node_new
    pop r8
    mov [rax + JN_A], r8
    jmp .a4
.a3:
    call parse_assign
.a4:
    push rax
    IFNP ',', .a5
    call next_token
.a5:
    pop rax
.aapp:
    test r12, r12
    jnz .a6
    mov [rbx + JN_A], rax
    mov r12, rax
    jmp .al
.a6:
    mov [r12 + JN_NEXT], rax
    mov r12, rax
    jmp .al
.aend:
    mov edi, ']'
    call expect
    mov rax, rbx
    jmp .out
; ---- { chiave: valore, ... } ----
.object:
    call parse_object
    jmp .out
.out:
    pop r12
    pop rbx
    ret


; ============================================================================
;  Classi
; ============================================================================
; parse_class_stmt: class Nome ... { }  ->  let Nome = <classe>
parse_class_stmt:
    push rbx
    push r12
    call parse_class
    mov r12, rax
    mov edi, S_DECL
    call node_new
    mov rbx, rax
    mov edi, E_IDENT
    call node_new
    mov rcx, [r12 + JN_NAME]
    mov [rax + JN_A], rcx
    mov [rbx + JN_A], rax
    mov [rbx + JN_B], r12
    mov edi, S_VAR
    call node_new
    mov dword [rax + JN_OP], 1
    mov [rax + JN_A], rbx
    inc qword [decl_count]
    pop r12
    pop rbx
    ret

; parse_class: il token e' "class" -> rax = nodo E_CLASS
;   NAME = nome, a = extends, b = membri (E_PROP: a chiave, b funzione o valore,
;   OP = 0 metodo / 1 get / 2 set / 3 campo, FLAGS bit0 = chiave calcolata, bit1 = static),
;   c = costruttore (E_FUNC)
parse_class:
    push qword [in_strict]      ; il corpo di una classe e' sempre strict
    mov qword [in_strict], 1
    call .cls
    pop qword [in_strict]
    ret
.cls:
    push rbx
    push r12
    push r13
    push r14
    call next_token
    mov edi, E_CLASS
    call node_new
    mov rbx, rax
    xor r12d, r12d
    cmp dword [tok_type], TK_IDENT
    jne .ext
    mov rax, [tok_val]
    cmp rax, [kw + KW_extends]
    je .ext
    mov [rbx + JN_NAME], rax
    call next_token
.ext:
    IFNKW KW_extends, .body
    call next_token
    call parse_call
    mov [rbx + JN_A], rax
.body:
    mov edi, '{'
    call expect
.ml:
    IFNP '}', .m0
    jmp .end
.m0:
    IFNP ';', .m1
    call next_token
    jmp .ml
.m1:
    mov edi, E_PROP
    call node_new
    mov r13, rax
    xor r14d, r14d              ; bit1 = static
    IFNKW KW_static, .acc
    call next_token
    IFNP '(', .st1
    jmp .sname
.st1:
    IFNP '=', .st2
    jmp .sname
.st2:
    IFNP '{', .st3
    mov dword [r13 + JN_OP], 3      ; static { ... }: come un campo statico,
    mov dword [r13 + JN_FLAGS], 10  ; ma si esegue un blocco (bit 8)
    call parse_statement
    mov [r13 + JN_B], rax
    jmp .link
.st3:
    or r14d, 2
    jmp .acc
.sname:                         ; un membro che si chiama proprio "static"
    mov rcx, [kw + KW_static]
    mov [r13 + JN_A], rcx
    jmp .after
.acc:
    IFNP '*', .nostar
    call next_token
    mov qword [pending_gen], 1
    jmp .key
.nostar:
    IFNKW KW_async, .noasync2
    push qword [tok_val]
    call next_token
    IFNP '(', .as1
    jmp .asyname
.as1:
    IFNP '=', .as2
    jmp .asyname
.as2:
    IFNP ';', .as3
    jmp .asyname
.as3:
    IFNP '}', .as4
    jmp .asyname
.as4:
    add rsp, 8
    mov qword [pending_async], 1
    IFNP '*', .key
    call next_token
    mov qword [pending_gen], 1
    jmp .key
.asyname:
    pop rcx
    mov [r13 + JN_A], rcx
    jmp .after
.noasync2:
    IFNKW KW_get, .noget
    mov dword [r13 + JN_OP], 1
    jmp .acc2
.noget:
    IFNKW KW_set, .key
    mov dword [r13 + JN_OP], 2
.acc2:
    push qword [tok_val]
    call next_token
    IFNP '(', .a1
    jmp .asname
.a1:
    IFNP '=', .a2
    jmp .asname
.a2:
    IFNP ';', .a3
    jmp .asname
.a3:
    IFNP '}', .a4
    jmp .asname
.a4:
    add rsp, 8                  ; e' davvero un accessorio: la chiave segue
    jmp .key
.asname:                        ; get/set era il nome del membro
    pop rcx
    mov dword [r13 + JN_OP], 0
    mov [r13 + JN_A], rcx
    jmp .after
.key:
    mov eax, [tok_type]
    cmp eax, TK_IDENT
    je .kid
    cmp eax, TK_STR
    je .kid
    cmp eax, TK_NUM
    je .knum
    IFNP '[', .bad
    call next_token
    call parse_assign
    mov [r13 + JN_A], rax
    or r14d, 1
    mov edi, ']'
    call expect
    jmp .after
.knum:
    mov rdi, [tok_val]
    call num_key
    mov [r13 + JN_A], rax
    call next_token
    jmp .after
.kid:
    mov rcx, [tok_val]
    mov [r13 + JN_A], rcx
    call next_token
.after:
    mov [r13 + JN_FLAGS], r14d
    IFNP '(', .field
    mov edi, E_FUNC
    call node_new
    push rbx
    mov rbx, rax
    inc qword [func_count]
    call parse_params
    call parse_func_body
    mov rax, rbx
    pop rbx
    test dword [r13 + JN_FLAGS], 1
    jnz .nonm
    mov rcx, [r13 + JN_A]
    mov [rax + JN_NAME], rcx
.nonm:
    mov [r13 + JN_B], rax
    ; il costruttore: non e' un membro, e' la classe stessa
    test dword [r13 + JN_FLAGS], 3
    jnz .link
    cmp dword [r13 + JN_OP], 0
    jne .link
    mov rcx, [r13 + JN_A]
    cmp rcx, [kw + KW_constructor]
    jne .link
    mov [rbx + JN_C], rax
    jmp .ml
.field:
    mov dword [r13 + JN_OP], 3
    IFNP '=', .nofi
    call next_token
    call parse_assign
    mov [r13 + JN_B], rax
.nofi:
    call consume_semi
.link:
    test r12, r12
    jnz .app
    mov [rbx + JN_B], r13
    mov r12, r13
    jmp .ml
.app:
    mov [r12 + JN_NEXT], r13
    mov r12, r13
    jmp .ml
.end:
    mov edi, '}'
    call expect
    mov rax, rbx
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.bad:
    lea rdi, [m_unexpected]
    jmp throw_syntax

parse_object:                   ; il token e' '{'
    push qword [saw_super]
    mov qword [saw_super], 0
    call parse_object0
    cmp qword [saw_super], 0    ; super nei metodi: l'oggetto e' la loro [[HomeObject]]
    je .ns
    or dword [rax + JN_FLAGS], 0x100
.ns:
    pop rcx
    or [saw_super], rcx
    ret
parse_object0:
    push rbx
    push r12
    push r13
    call next_token
    mov edi, E_OBJECT
    call node_new
    mov rbx, rax
    xor r12d, r12d
.l:
    IFNP '}', .k
    jmp .end
.k:
    mov edi, E_PROP
    call node_new
    mov r13, rax
    IFNP P_ELLIPSIS, .key
    call next_token             ; ...altro : si copiano le proprieta'
    call parse_assign
    mov [r13 + JN_B], rax
    mov dword [r13 + JN_OP], 2
    jmp .link
.key:
    IFNP '*', .key0
    call next_token
    mov qword [pending_gen], 1
.key0:
    mov eax, [tok_type]
    cmp eax, TK_IDENT
    je .kid
    cmp eax, TK_STR
    je .kstr
    cmp eax, TK_NUM
    je .knum
    IFNP '[', .bad
    call next_token             ; [espressione]: chiave calcolata
    call parse_assign
    mov [r13 + JN_A], rax
    mov dword [r13 + JN_FLAGS], 1
    mov edi, ']'
    call expect
    jmp .after
.knum:
    mov rdi, [tok_val]
    call num_key
    mov [r13 + JN_A], rax
    call next_token
    jmp .after
.kstr:
    mov rcx, [tok_val]
    mov [r13 + JN_A], rcx
    call next_token
    jmp .after
.kid:
    mov rcx, [tok_val]
    cmp rcx, [kw + KW_async]
    je .asy
    cmp rcx, [kw + KW_get]
    je .acc
    cmp rcx, [kw + KW_set]
    jne .kid0
.acc:
    mov [r13 + JN_A], rcx
    call next_token             ; get/set seguiti da un nome: e' un accessorio
    IFNP ':', .ac1
    jmp .after
.ac1:
    IFNP ',', .ac2
    jmp .short
.ac2:
    IFNP '}', .ac3
    jmp .short
.ac3:
    IFNP '(', .ac4
    jmp .after
.ac4:
    mov rax, [r13 + JN_A]       ; il nome vero e' il token attuale
    mov edx, 3
    cmp rax, [kw + KW_set]
    jne .ac5
    mov edx, 4
.ac5:
    mov [r13 + JN_OP], edx
    jmp .key
.asy:
    mov [r13 + JN_A], rcx
    call next_token
    IFNP ':', .asy1
    jmp .after
.asy1:
    IFNP ',', .asy2
    jmp .short
.asy2:
    IFNP '}', .asy3
    jmp .short
.asy3:
    IFNP '(', .asy4
    jmp .after
.asy4:
    mov qword [pending_async], 1
    IFNP '*', .key
    call next_token
    mov qword [pending_gen], 1
    jmp .key
.kid0:
    mov [r13 + JN_A], rcx
    call next_token
    IFNP ',', .kid2                 ; scorciatoia: { a, b }
    jmp .short
.kid2:
    IFNP '=', .kid3                 ; { a = 1 }: valore predefinito (solo nei modelli di destrutturazione)
    call next_token
    call parse_assign
    push rax
    mov edi, E_IDENT
    call node_new
    mov rcx, [r13 + JN_A]
    mov [rax + JN_A], rcx
    push rax
    mov edi, E_ASSIGN
    call node_new
    pop rcx
    pop rdx
    mov dword [rax + JN_OP], '='
    mov [rax + JN_A], rcx
    mov [rax + JN_B], rdx
    mov [r13 + JN_B], rax
    jmp .link
.kid3:
    IFNP '}', .after
.short:
    mov edi, E_IDENT
    call node_new
    mov rcx, [r13 + JN_A]
    mov [rax + JN_A], rcx
    mov [r13 + JN_B], rax
    jmp .link
.after:
    IFNP ':', .method
    call next_token
    call parse_assign
    mov [r13 + JN_B], rax
    cmp dword [rax], E_FUNC         ; { k: function () {} }: la funzione si chiama k
    jne .link
    cmp qword [rax + JN_NAME], 0
    jne .link
    test dword [r13 + JN_FLAGS], 1
    jnz .link
    mov rcx, [r13 + JN_A]
    mov [rax + JN_NAME], rcx
    jmp .link
.method:                        ; metodo: nome(parametri) { ... }
    IFNP '(', .bad
    mov edi, E_FUNC
    call node_new
    push rbx
    mov rbx, rax
    inc qword [func_count]
    call parse_params
    call parse_func_body
    mov rax, rbx
    pop rbx
    mov rcx, [r13 + JN_A]
    test dword [r13 + JN_FLAGS], 1
    jnz .nonm
    mov [rax + JN_NAME], rcx
.nonm:
    mov [r13 + JN_B], rax
.link:
    test r12, r12
    jnz .app
    mov [rbx + JN_A], r13
    mov r12, r13
    jmp .more
.app:
    mov [r12 + JN_NEXT], r13
    mov r12, r13
.more:
    IFNP ',', .end
    call next_token
    jmp .l
.end:
    mov edi, '}'
    call expect
    mov rax, rbx
    pop r13
    pop r12
    pop rbx
    ret
.bad:
    lea rdi, [m_unexpected]
    jmp throw_syntax

; num_key: rdi = bit del numero -> rax = chiave (stringa unica con le sue cifre)
num_key:
    extern num_to_str
    call num_to_str
    mov rdi, rax
    extern intern_str
    jmp intern_str

; parse_template: il token e' TK_TEMPLATE -> rax = nodo E_TEMPLATE
parse_template:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 56
    mov r12, [tok_val]
    mov rax, [tok_len]
    lea r13, [r12 + rax]
    call next_token             ; oltre il modello: il lessico torna al token seguente
    mov edi, E_TEMPLATE
    call node_new
    mov rbx, rax
    xor r14d, r14d              ; coda della lista
    mov rax, r13
    sub rax, r12
    lea rdi, [rax + 16]
    call palloc
    mov r15, rax                ; buffer del testo
.seg:
    mov [rsp + 40], r12         ; inizio del segmento (grezzo)
.t:                             ; fine del segmento: "${" non preceduto da '\', o la fine
    cmp r12, r13
    jae .textend
    mov al, [r12]
    cmp al, '\'
    jne .nd
    add r12, 2
    cmp r12, r13
    jbe .t
    mov r12, r13
    jmp .textend
.nd:
    cmp al, '$'
    jne .nx
    lea rcx, [r12 + 1]
    cmp rcx, r13
    jae .nx
    cmp byte [rcx], '{'
    je .textend
.nx:
    inc r12
    jmp .t
.textend:
    mov rsi, [rsp + 40]
    cmp rsi, r12
    je .noText
    mov rdx, r12
    mov rdi, r15
    xor r8d, r8d
    call str_escape             ; testo "cotto" (stesse sequenze delle stringhe)
    mov rsi, rax
    mov rdi, r15
    call str_new
    call ast_keep
    push rax
    mov rdi, [rsp + 48]
    mov rsi, r12
    sub rsi, rdi
    call str_new                ; testo grezzo (per String.raw)
    call ast_keep
    push rax
    mov edi, E_STR
    call node_new
    pop rdx
    pop rcx
    mov [rax + JN_A], rcx
    mov [rax + JN_B], rdx
    mov dword [rax + JN_FLAGS], 1   ; segmento di testo
    call .append
.noText:
    cmp r12, r13
    jae .done
    add r12, 2                  ; oltre "${"
    mov rsi, r12                ; la } gemella (stringhe e modelli annidati compresi)
    mov rdx, r13
    call tpl_expr_end
    test rax, rax
    jz .unterm
    mov rcx, rax
.found:
    mov [rsp + 48], rcx         ; la '}' di chiusura
    mov rdi, rsp
    call save_lex
    mov rdi, r12
    mov rsi, [rsp + 48]
    sub rsi, r12
    call lex_set
    call parse_expression
    push rax
    cmp dword [tok_type], TK_EOF
    je .eok
    lea rdi, [m_unexpected]
    jmp throw_syntax
.eok:
    mov rdi, rsp
    add rdi, 8
    call restore_lex
    pop rax
    call .append
    mov r12, [rsp + 48]
    inc r12
    jmp .seg
.unterm:
    lea rdi, [m_expected]
    jmp throw_syntax
.done:
    mov rax, rbx
    add rsp, 56
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.append:                        ; rax = nodo da aggiungere alla lista di rbx
    test r14, r14
    jnz .ap2
    mov [rbx + JN_A], rax
    mov r14, rax
    ret
.ap2:
    mov [r14 + JN_NEXT], rax
    mov r14, rax
    ret
