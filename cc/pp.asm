; =============================================================================
;  Rospo - pp.asm: il preprocessore (#include, #define, #if, macro con
;  "hideset" secondo l'algoritmo di Prosser, # e ##, __VA_ARGS__, __VA_OPT__)
; =============================================================================
bits 64
%include "rospo.inc"

extern tokenize, tokenize_file, new_file, convert_pp_tokens, tokenize_string_literal
extern const_expr, array_of, cur_file, input_files

MC_NAME     equ 0
MC_OBJ      equ 8
MC_PARAMS   equ 16
MC_VANAME   equ 24
MC_BODY     equ 32
MC_HANDLER  equ 40
MC_SIZE     equ 48
MP_NEXT     equ 0
MP_NAME     equ 8
MP_SIZE     equ 16
MA_NEXT     equ 0
MA_NAME     equ 8
MA_VA       equ 16
MA_TOK      equ 24
MA_SIZE     equ 32
CI_NEXT     equ 0
CI_CTX      equ 8
CI_TOK      equ 16
CI_INCL     equ 24
CI_SIZE     equ 32
IN_THEN     equ 0
IN_ELIF     equ 1
IN_ELSE     equ 2

section .bss
global macros, include_paths, base_file, pp_keep_pragma
macros:         resq 3
pragma_once:    resq 3
inc_guards:     resq 3
inc_cache:      resq 3
include_paths:  resq 3
cond_incl:      resq 1
inc_found_idx:  resq 1
counter_val:    resq 1
base_file:      resq 1
date_str:       resq 1
time_str:       resq 1
pp_keep_pragma: resq 1

section .text
global preprocess, preprocess2, pp_define_text, init_macros, search_include_paths
global copy_token, find_macro, join_tokens

; ---------------------------------------------------------------------------
is_hash:
    cmp byte [rdi+T_BOL], 0
    je .n
    cmp qword [rdi+T_LEN], 1
    jne .n
    cmp qword [rdi+T_KIND], TK_PUNCT
    jne .n
    mov rax, [rdi+T_LOC]
    cmp byte [rax], '#'
    jne .n
    mov eax, 1
    ret
.n: xor eax, eax
    ret

; skip_line(tok): salta i token in piu' fino alla fine della riga
skip_line:
    cmp byte [rdi+T_BOL], 0
    jne .r
    cmp qword [rdi+T_KIND], TK_EOF
    je .r
    push rdi
    LSTR rsi, "token in piu' ignorati"
    call warn_tok
    pop rdi
.l: cmp byte [rdi+T_BOL], 0
    jne .r
    cmp qword [rdi+T_KIND], TK_EOF
    je .r
    mov rdi, [rdi+T_NEXT]
    jmp .l
.r: mov rax, rdi
    ret

copy_token:
    push rdi
    mov edi, T_SIZE
    call alloc
    pop rsi
    mov rdi, rax
    mov ecx, T_SIZE / 8
    rep movsq
    mov qword [rax+T_NEXT], 0
    ret

new_eof:
    call copy_token
    mov qword [rax+T_KIND], TK_EOF
    mov qword [rax+T_LEN], 0
    ret

new_hideset:
    push rdi
    mov edi, H_SIZE
    call alloc
    pop rdi
    mov [rax+H_NAME], rdi
    ret

; hideset_union(hs1, hs2): copia di hs1 seguita da hs2
hideset_union:
    push rbx
    push r12
    push r13
    sub rsp, 16
    mov rbx, rdi
    mov r12, rsi
    lea r13, [rsp]              ; testa finta: H_NEXT = 0
    mov qword [rsp], 0
.l: test rbx, rbx
    jz .d
    mov rdi, [rbx+H_NAME]
    call new_hideset
    mov [r13+H_NEXT], rax
    mov r13, rax
    mov rbx, [rbx+H_NEXT]
    jmp .l
.d: mov [r13+H_NEXT], r12
    mov rax, [rsp]
    add rsp, 16
    pop r13
    pop r12
    pop rbx
    ret

; hideset_contains(hs, s, len)
hideset_contains:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
.l: test rbx, rbx
    jz .n
    mov rdi, [rbx+H_NAME]
    mov rsi, r12
    mov rdx, r13
    call strneq_c
    test eax, eax
    jnz .y
    mov rbx, [rbx+H_NEXT]
    jmp .l
.y: mov eax, 1
    jmp .r
.n: xor eax, eax
.r: pop r13
    pop r12
    pop rbx
    ret

; strneq_c(cstr, p, len): eax = 1 se cstr == p[0..len)
global strneq_c
strneq_c:
    xor ecx, ecx
.l: cmp rcx, rdx
    jae .e
    movzx eax, byte [rdi+rcx]
    cmp al, [rsi+rcx]
    jne .n
    inc rcx
    jmp .l
.e: cmp byte [rdi+rcx], 0
    jne .n
    mov eax, 1
    ret
.n: xor eax, eax
    ret

hideset_intersection:
    push rbx
    push r12
    push r13
    sub rsp, 16
    mov rbx, rdi
    mov r12, rsi
    lea r13, [rsp]
    mov qword [rsp], 0
.l: test rbx, rbx
    jz .d
    mov rdi, [rbx+H_NAME]
    call strlen_
    mov rdi, r12
    mov rsi, [rbx+H_NAME]
    mov rdx, rax
    call hideset_contains
    test eax, eax
    jz .nx
    mov rdi, [rbx+H_NAME]
    call new_hideset
    mov [r13+H_NEXT], rax
    mov r13, rax
.nx:mov rbx, [rbx+H_NEXT]
    jmp .l
.d: mov rax, [rsp]
    add rsp, 16
    pop r13
    pop r12
    pop rbx
    ret

; add_hideset(tok, hs): copie dei token con hs aggiunto
add_hideset:
    push rbx
    push r12
    push r13
    sub rsp, 16
    mov rbx, rdi
    mov r12, rsi
    lea r13, [rsp-T_NEXT]
    mov qword [rsp], 0
.l: test rbx, rbx
    jz .d
    mov rdi, rbx
    call copy_token
    mov [r13+T_NEXT], rax
    mov r13, rax
    mov rdi, [rax+T_HIDESET]
    mov rsi, r12
    call hideset_union
    mov [r13+T_HIDESET], rax
    mov rbx, [rbx+T_NEXT]
    jmp .l
.d: mov rax, [rsp]
    add rsp, 16
    pop r13
    pop r12
    pop rbx
    ret

; append(tok1, tok2): copie di tok1 (senza EOF) seguite da tok2
append:
    cmp qword [rdi+T_KIND], TK_EOF
    jne .go
    mov rax, rsi
    ret
.go:push rbx
    push r12
    push r13
    sub rsp, 16
    mov rbx, rdi
    mov r12, rsi
    lea r13, [rsp-T_NEXT]
.l: cmp qword [rbx+T_KIND], TK_EOF
    je .d
    mov rdi, rbx
    call copy_token
    mov [r13+T_NEXT], rax
    mov r13, rax
    mov rbx, [rbx+T_NEXT]
    jmp .l
.d: mov [r13+T_NEXT], r12
    mov rax, [rsp]
    add rsp, 16
    pop r13
    pop r12
    pop rbx
    ret

; is_if_dir(tok): il token dopo '#' e' if/ifdef/ifndef
is_if_dir:
    push rbx
    mov rbx, rdi
    EQ rbx, "if"
    test eax, eax
    jnz .r
    EQ rbx, "ifdef"
    test eax, eax
    jnz .r
    EQ rbx, "ifndef"
.r: pop rbx
    ret

skip_cond_incl2:
    push rbx
    mov rbx, rdi
.l: cmp qword [rbx+T_KIND], TK_EOF
    je .r
    mov rdi, rbx
    call is_hash
    test eax, eax
    jz .nx
    mov rdi, [rbx+T_NEXT]
    call is_if_dir
    test eax, eax
    jz .ne
    mov rdi, [rbx+T_NEXT]
    mov rdi, [rdi+T_NEXT]
    call skip_cond_incl2
    mov rbx, rax
    jmp .l
.ne:mov rdi, [rbx+T_NEXT]
    LSTR rsi, "endif"
    call equal
    test eax, eax
    jz .nx
    mov rax, [rbx+T_NEXT]
    mov rax, [rax+T_NEXT]
    pop rbx
    ret
.nx:mov rbx, [rbx+T_NEXT]
    jmp .l
.r: mov rax, rbx
    pop rbx
    ret

; salta fino al prossimo #elif/#else/#endif dello stesso livello
skip_cond_incl:
    push rbx
    mov rbx, rdi
.l: cmp qword [rbx+T_KIND], TK_EOF
    je .r
    mov rdi, rbx
    call is_hash
    test eax, eax
    jz .nx
    mov rdi, [rbx+T_NEXT]
    call is_if_dir
    test eax, eax
    jz .ne
    mov rdi, [rbx+T_NEXT]
    mov rdi, [rdi+T_NEXT]
    call skip_cond_incl2
    mov rbx, rax
    jmp .l
.ne:mov rdi, [rbx+T_NEXT]
    LSTR rsi, "elif"
    call equal
    test eax, eax
    jnz .r
    mov rdi, [rbx+T_NEXT]
    LSTR rsi, "else"
    call equal
    test eax, eax
    jnz .r
    mov rdi, [rbx+T_NEXT]
    LSTR rsi, "endif"
    call equal
    test eax, eax
    jnz .r
.nx:mov rbx, [rbx+T_NEXT]
    jmp .l
.r: mov rax, rbx
    pop rbx
    ret

; quote_string(s): "s" con \ e " protetti
quote_string:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    call strlen_
    lea rdi, [rax*2+3]
    call alloc
    mov r12, rax
    mov rdi, rax
    mov byte [rdi], '"'
    inc rdi
    mov rsi, rbx
.l: movzx eax, byte [rsi]
    test eax, eax
    jz .d
    cmp eax, '\'
    je .e
    cmp eax, '"'
    jne .c
.e: mov byte [rdi], '\'
    inc rdi
.c: mov [rdi], al
    inc rdi
    inc rsi
    jmp .l
.d: mov byte [rdi], '"'
    mov byte [rdi+1], 0
    mov rax, r12
    add rsp, 8
    pop r12
    pop rbx
    ret

; tok_from_text(testo, modello): tokenizza un testo nuovo
tok_from_text:
    push rbx
    mov rdx, rdi
    mov rbx, [rsi+T_FILE]
    mov rdi, [rbx+FL_NAME]
    mov rsi, [rbx+FL_NO]
    call new_file
    mov rcx, [rbx+FL_DISP]
    mov [rax+FL_DISP], rcx
    mov rdi, rax
    push qword [cur_file]
    call tokenize
    pop qword [cur_file]
    pop rbx
    ret

new_str_token:
    push rsi
    call quote_string
    mov rdi, rax
    pop rsi
    jmp tok_from_text

new_num_token:                  ; (val, modello)
    push rsi
    mov rsi, rdi
    LSTR rdi, `%d\n`
    call format
    mov rdi, rax
    pop rsi
    jmp tok_from_text

; copy_line(&rest, tok): copie fino a fine riga, piu' un EOF
copy_line:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 8
    mov r14, rdi
    mov rbx, rsi
    lea r13, [rsp-T_NEXT]
    mov qword [rsp], 0
.l: cmp byte [rbx+T_BOL], 0
    jne .d
    cmp qword [rbx+T_KIND], TK_EOF
    je .d
    mov rdi, rbx
    call copy_token
    mov [r13+T_NEXT], rax
    mov r13, rax
    mov rbx, [rbx+T_NEXT]
    jmp .l
.d: mov rdi, rbx
    call new_eof
    mov [r13+T_NEXT], rax
    mov [r14], rbx
    mov rax, [rsp]
    test rax, rax
    jnz .r
    mov rax, [r13+T_NEXT]
.r: add rsp, 8
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ---------------------------------------------------------------------------
; #if
; read_const_expr(&rest, tok)
FN read_const_expr, 4
    mov rsi, rsi
    call copy_line
    mov rbx, rax                ; tok
    lea r13, LA(1)
    sub r13, T_NEXT             ; cur
.l: cmp qword [rbx+T_KIND], TK_EOF
    je .d
    JEQ rbx, "defined", .def
    JEQ rbx, "__has_include", .hinc
    JEQ rbx, "__has_include_next", .hinc
    cmp qword [rbx+T_KIND], TK_IDENT
    jne .plain
    mov rdi, [rbx+T_LOC]
    LSTR rsi, "__has_"
    call startswith
    test eax, eax
    jz .plain
    mov rax, [rbx+T_NEXT]
    mov rdi, rax
    LSTR rsi, "("
    call equal
    test eax, eax
    jz .plain
    ; __has_attribute(x), __has_builtin(x)...: 0
    mov r14, rbx
    mov rbx, [rbx+T_NEXT]
    xor r15d, r15d
.hl:EQ rbx, "("
    test eax, eax
    jz .hl1
    inc r15
.hl1:
    EQ rbx, ")"
    test eax, eax
    jz .hl2
    dec r15
.hl2:
    cmp qword [rbx+T_KIND], TK_EOF
    je .hl3
    mov rbx, [rbx+T_NEXT]
    test r15, r15
    jnz .hl
.hl3:
    xor edi, edi
    mov rsi, r14
    call new_num_token
    mov [r13+T_NEXT], rax
    mov r13, rax
    jmp .l
.plain:
    mov [r13+T_NEXT], rbx
    mov r13, rbx
    mov rbx, [rbx+T_NEXT]
    jmp .l
.def:
    mov r14, rbx                ; start
    lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    LSTR rdx, "("
    call consume
    mov r15d, eax
    mov rbx, LV(2)
    cmp qword [rbx+T_KIND], TK_IDENT
    jne .bad
    mov rdi, rbx
    call find_macro
    mov r12, rax
    mov rbx, [rbx+T_NEXT]
    test r15d, r15d
    jz .d1
    SKIPT rbx, ")"
    mov rbx, rax
.d1:xor edi, edi
    test r12, r12
    setnz dil
    mov rsi, r14
    call new_num_token
    mov [r13+T_NEXT], rax
    mov r13, rax
    jmp .l
.bad:
    ERRT r14, "il nome di una macro dev'essere un identificatore"
.hinc:
    mov r14, rbx
    xor r15d, r15d
    JNE_ rbx, "__has_include_next", .hi0
    mov r15d, 1
.hi0:
    SKIPT [rbx+T_NEXT], "("
    mov rbx, rax
    ; se e' una macro, la espande
    cmp qword [rbx+T_KIND], TK_IDENT
    jne .hi1
    lea rdi, LA(3)
    mov rsi, rbx
    call copy_line
    mov rdi, rax
    call preprocess2
    mov rbx, rax
.hi1:
    lea rdi, LA(2)
    mov rsi, rbx
    lea rdx, LA(4)
    call read_inc_name
    mov r12, rax                ; nome
    mov rbx, LV(2)
    SKIPT rbx, ")"
    mov rbx, rax
    mov rdi, r12
    mov rsi, LV(4)
    mov rdx, r15
    mov rcx, r14
    call find_include
    xor edi, edi
    test rax, rax
    setnz dil
    mov rsi, r14
    call new_num_token
    mov [r13+T_NEXT], rax
    mov r13, rax
    jmp .l
.d: mov [r13+T_NEXT], rbx
    mov rax, LV(1)
    RET_

; eval_const_expr(&rest, tok) -> rax valore
FN eval_const_expr, 2
    mov rbx, rsi
    mov rsi, [rsi+T_NEXT]
    call read_const_expr
    mov rdi, rax
    call preprocess2
    mov r12, rax
    cmp qword [r12+T_KIND], TK_EOF
    jne .ok
    ERRT rbx, "manca l'espressione"
.ok:
    ; gli identificatori rimasti valgono 0
    mov r13, r12
.l: cmp qword [r13+T_KIND], TK_EOF
    je .ld
    cmp qword [r13+T_KIND], TK_IDENT
    jne .nx
    mov r14, [r13+T_NEXT]
    xor edi, edi
    mov rsi, r13
    call new_num_token
    mov rsi, rax
    mov rdi, r13
    mov ecx, T_SIZE / 8
    rep movsq
    mov [r13+T_NEXT], r14
.nx:mov r13, [r13+T_NEXT]
    jmp .l
.ld:mov rdi, r12
    call convert_pp_tokens
    lea rdi, LA(1)
    mov rsi, r12
    call const_expr
    mov r13, rax
    mov rax, LV(1)
    cmp qword [rax+T_KIND], TK_EOF
    je .r
    ERRT rax, "token in piu' nell'espressione"
.r: mov rax, r13
    RET_

push_cond_incl:                 ; (tok, incluso)
    push rdi
    push rsi
    mov edi, CI_SIZE
    call alloc
    pop rsi
    pop rdi
    mov rcx, [cond_incl]
    mov [rax+CI_NEXT], rcx
    mov qword [rax+CI_CTX], IN_THEN
    mov [rax+CI_TOK], rdi
    mov [rax+CI_INCL], rsi
    mov [cond_incl], rax
    ret

find_macro:
    cmp qword [rdi+T_KIND], TK_IDENT
    jne .n
    mov rsi, [rdi+T_LOC]
    mov rdx, [rdi+T_LEN]
    lea rdi, [macros]
    jmp hm_get2
.n: xor eax, eax
    ret

add_macro:                      ; (nome, objlike, corpo)
    push rdi
    push rsi
    push rdx
    mov edi, MC_SIZE
    call alloc
    pop rdx
    pop rsi
    pop rdi
    mov [rax+MC_NAME], rdi
    mov [rax+MC_OBJ], rsi
    mov [rax+MC_BODY], rdx
    push rax
    mov rsi, rdi
    mov rdx, rax
    lea rdi, [macros]
    call hm_put
    pop rax
    ret

; read_macro_params(&rest, tok, &va_name) -> lista parametri
FN read_macro_params, 2
    mov r14, rdi
    mov rbx, rsi
    mov r15, rdx
    mov LV(1), 0
    lea r12, LA(1)              ; cur (MP_NEXT = 0)
.l: JEQ rbx, ")", .d
    lea rax, LA(1)
    cmp r12, rax
    je .nc
    SKIPT rbx, ","
    mov rbx, rax
.nc:JNE_ rbx, "...", .nv
    LSTR rax, "__VA_ARGS__"
    mov [r15], rax
    SKIPT [rbx+T_NEXT], ")"
    mov [r14], rax
    jmp .r
.nv:cmp qword [rbx+T_KIND], TK_IDENT
    je .id
    ERRT rbx, "atteso un identificatore"
.id:JNE_ [rbx+T_NEXT], "...", .np
    mov rdi, [rbx+T_LOC]
    mov rsi, [rbx+T_LEN]
    call strndup_
    mov [r15], rax
    mov rax, [rbx+T_NEXT]
    SKIPT [rax+T_NEXT], ")"
    mov [r14], rax
    jmp .r
.np:mov edi, MP_SIZE
    call alloc
    mov [r12+MP_NEXT], rax
    mov r12, rax
    mov rdi, [rbx+T_LOC]
    mov rsi, [rbx+T_LEN]
    call strndup_
    mov [r12+MP_NAME], rax
    mov rbx, [rbx+T_NEXT]
    jmp .l
.d: mov rax, [rbx+T_NEXT]
    mov [r14], rax
.r: mov rax, LV(1)
    RET_

; read_macro_definition(&rest, tok)
FN read_macro_definition, 4
    mov r14, rdi
    mov rbx, rsi
    cmp qword [rbx+T_KIND], TK_IDENT
    je .ok
    ERRT rbx, "il nome di una macro dev'essere un identificatore"
.ok:mov rdi, [rbx+T_LOC]
    mov rsi, [rbx+T_LEN]
    call strndup_
    mov r12, rax
    mov rbx, [rbx+T_NEXT]
    cmp byte [rbx+T_SPACE], 0
    jne .obj
    cmp byte [rbx+T_BOL], 0
    jne .obj
    JNE_ rbx, "(", .obj
    mov LV(1), 0
    lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    lea rdx, LA(1)
    call read_macro_params
    mov r13, rax
    mov rdi, r14
    mov rsi, LV(2)
    call copy_line
    mov rdi, r12
    xor esi, esi
    mov rdx, rax
    call add_macro
    mov [rax+MC_PARAMS], r13
    mov rcx, LV(1)
    mov [rax+MC_VANAME], rcx
    RET_
.obj:
    mov rdi, r14
    mov rsi, rbx
    call copy_line
    mov rdi, r12
    mov esi, 1
    mov rdx, rax
    call add_macro
    RET_

; read_macro_arg_one(&rest, tok, tutto) -> MacroArg
FN read_macro_arg_one, 2
    mov r14, rdi
    mov rbx, rsi
    mov r15, rdx
    xor r13d, r13d              ; livello
    mov LV(1), 0
    lea r12, LA(1)
    sub r12, T_NEXT
.l: test r13, r13
    jnz .n1
    JEQ rbx, ")", .d
    test r15, r15
    jnz .n1
    JEQ rbx, ",", .d
.n1:cmp qword [rbx+T_KIND], TK_EOF
    jne .n2
    ERRT rbx, "fine dell'ingresso prematura negli argomenti della macro"
.n2:JNE_ rbx, "(", .n3
    inc r13
    jmp .n4
.n3:JNE_ rbx, ")", .n4
    dec r13
.n4:mov rdi, rbx
    call copy_token
    mov [r12+T_NEXT], rax
    mov r12, rax
    mov rbx, [rbx+T_NEXT]
    jmp .l
.d: mov rdi, rbx
    call new_eof
    mov [r12+T_NEXT], rax
    mov edi, MA_SIZE
    call alloc
    mov rcx, LV(1)
    test rcx, rcx
    jnz .h
    mov rcx, [r12+T_NEXT]
.h: mov [rax+MA_TOK], rcx
    mov [r14], rbx
    RET_

; read_macro_args(&rest, tok, params, va_name)
FN read_macro_args, 3
    mov LV(1), rdi
    mov LV(2), rsi              ; start
    mov r14, rdx                ; pp
    mov r15, rcx                ; va
    mov rbx, [rsi+T_NEXT]
    mov rbx, [rbx+T_NEXT]
    mov LV(3), 0
    lea r12, LA(3)              ; cur (MA_NEXT = 0)
    mov r13, r14
.l: test r13, r13
    jz .ld
    lea rax, LA(3)
    cmp r12, rax
    je .f
    SKIPT rbx, ","
    mov rbx, rax
.f: push rbx
    mov rdi, rsp
    mov rsi, rbx
    xor edx, edx
    call read_macro_arg_one
    pop rbx
    mov [r12+MA_NEXT], rax
    mov r12, rax
    mov rax, [r13+MP_NAME]
    mov [r12+MA_NAME], rax
    mov r13, [r13+MP_NEXT]
    jmp .l
.ld:test r15, r15
    jz .nova
    JNE_ rbx, ")", .va2
    mov edi, MA_SIZE
    call alloc
    push rax
    mov rdi, rbx
    call new_eof
    mov rcx, rax
    pop rax
    mov [rax+MA_TOK], rcx
    jmp .va3
.va2:
    cmp r13, r14
    je .va4
    SKIPT rbx, ","
    mov rbx, rax
.va4:
    push rbx
    mov rdi, rsp
    mov rsi, rbx
    mov edx, 1
    call read_macro_arg_one
    pop rbx
.va3:
    mov [rax+MA_NAME], r15
    mov qword [rax+MA_VA], 1
    mov [r12+MA_NEXT], rax
    mov r12, rax
    jmp .end
.nova:
    test r13, r13
    jz .end
    ERRT LV(2), "troppi argomenti"
.end:
    JEQ rbx, ")", .ok
    ERRT LV(2), "troppi argomenti per la macro"
.ok:mov rax, LV(1)
    mov [rax], rbx
    mov rax, LV(3)
    RET_

; find_arg(args, tok)
find_arg:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov r12, rsi
    cmp qword [r12+T_KIND], TK_IDENT
    jne .n
.l: test rbx, rbx
    jz .n
    mov rdi, [rbx+MA_NAME]
    mov rsi, [r12+T_LOC]
    mov rdx, [r12+T_LEN]
    call strneq_c
    test eax, eax
    jnz .y
    mov rbx, [rbx+MA_NEXT]
    jmp .l
.y: mov rax, rbx
    jmp .r
.n: xor eax, eax
.r: add rsp, 8
    pop r12
    pop rbx
    ret

; join_tokens(tok, end) -> stringa
join_tokens:
    push rbx
    push r12
    push r13
    sub rsp, 32
    mov rbx, rdi
    mov r12, rsi
    mov qword [rsp], 0
    mov qword [rsp+8], 0
    mov qword [rsp+16], 0
    mov r13, rbx
.l: cmp r13, r12
    je .d
    cmp qword [r13+T_KIND], TK_EOF
    je .d
    cmp r13, rbx
    je .ns
    cmp byte [r13+T_SPACE], 0
    je .ns
    mov rdi, rsp
    mov esi, ' '
    call sb_putc
.ns:mov rdi, rsp
    mov rsi, [r13+T_LOC]
    mov rdx, [r13+T_LEN]
    call sb_putn
    mov r13, [r13+T_NEXT]
    jmp .l
.d: mov rdi, rsp
    call sb_cstr
    add rsp, 32
    pop r13
    pop r12
    pop rbx
    ret

; paste(lhs, rhs) -> nuovo token
paste:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    LSTR rdi, "%S%S"
    mov rsi, [rbx+T_LOC]
    mov rdx, [rbx+T_LEN]
    mov rcx, [r12+T_LOC]
    mov r8, [r12+T_LEN]
    call format
    mov r13, rax
    mov rdi, rax
    mov rsi, rbx
    call tok_from_text
    mov rcx, [rax+T_NEXT]
    cmp qword [rcx+T_KIND], TK_EOF
    jne .bad
    mov cl, [rbx+T_SPACE]
    mov [rax+T_SPACE], cl
    mov cl, [rbx+T_BOL]
    mov [rax+T_BOL], cl
    mov rcx, [rbx+T_HIDESET]
    mov [rax+T_HIDESET], rcx
    pop r13
    pop r12
    pop rbx
    ret
.bad:
    mov rdi, rbx
    LSTR rsi, "'##' forma '%s', che non e' un token valido"
    mov rdx, r13
    call error_tok

has_varargs:
.l: test rdi, rdi
    jz .n
    cmp qword [rdi+MA_VA], 0
    jne .y
    mov rdi, [rdi+MA_NEXT]
    jmp .l
.y: mov rax, [rdi+MA_TOK]
    cmp qword [rax+T_KIND], TK_EOF
    setne al
    movzx eax, al
    ret
.n: xor eax, eax
    ret

; subst(tok, args): sostituisce i parametri nel corpo
FN subst, 4
    mov rbx, rdi                ; tok
    mov r14, rsi                ; args
    mov LV(1), 0
    lea r12, LA(1)
    sub r12, T_NEXT             ; cur
.loop:
    cmp qword [rbx+T_KIND], TK_EOF
    je .done
    ; "#" parametro
    JNE_ rbx, "#", .n1
    mov rdi, r14
    mov rsi, [rbx+T_NEXT]
    call find_arg
    test rax, rax
    jnz .str
    ERRT [rbx+T_NEXT], "'#' non e' seguito da un parametro"
.str:
    mov rdi, [rax+MA_TOK]
    xor esi, esi
    call join_tokens
    mov rdi, rax
    mov rsi, rbx
    call new_str_token
    mov cl, [rbx+T_SPACE]
    mov [rax+T_SPACE], cl
    mov byte [rax+T_BOL], 0
    mov [r12+T_NEXT], rax
    mov r12, rax
    mov rbx, [rbx+T_NEXT]
    mov rbx, [rbx+T_NEXT]
    jmp .loop
.n1:
    ; , ## __VA_ARGS__
    JNE_ rbx, ",", .n2
    JNE_ [rbx+T_NEXT], "##", .n2
    mov rax, [rbx+T_NEXT]
    mov rdi, r14
    mov rsi, [rax+T_NEXT]
    call find_arg
    test rax, rax
    jz .n2
    cmp qword [rax+MA_VA], 0
    je .n2
    mov rax, [rax+MA_TOK]
    cmp qword [rax+T_KIND], TK_EOF
    jne .cva
    mov rbx, [rbx+T_NEXT]
    mov rbx, [rbx+T_NEXT]
    mov rbx, [rbx+T_NEXT]
    jmp .loop
.cva:
    mov rdi, rbx
    call copy_token
    mov [r12+T_NEXT], rax
    mov r12, rax
    mov rbx, [rbx+T_NEXT]
    mov rbx, [rbx+T_NEXT]
    jmp .loop
.n2:
    JNE_ rbx, "##", .n3
    lea rax, LA(1)
    sub rax, T_NEXT
    cmp r12, rax
    jne .p1
    ERRT rbx, "'##' non puo' stare all'inizio della macro"
.p1:mov rax, [rbx+T_NEXT]
    cmp qword [rax+T_KIND], TK_EOF
    jne .p2
    ERRT rbx, "'##' non puo' stare alla fine della macro"
.p2:mov rdi, r14
    mov rsi, [rbx+T_NEXT]
    call find_arg
    test rax, rax
    jz .p5
    mov r13, [rax+MA_TOK]
    cmp qword [r13+T_KIND], TK_EOF
    je .p4
    mov rdi, r12
    mov rsi, r13
    call paste
    call overwrite_cur
    mov r13, [r13+T_NEXT]
.p3:cmp qword [r13+T_KIND], TK_EOF
    je .p4
    mov rdi, r13
    call copy_token
    mov [r12+T_NEXT], rax
    mov r12, rax
    mov r13, [r13+T_NEXT]
    jmp .p3
.p4:mov rbx, [rbx+T_NEXT]
    mov rbx, [rbx+T_NEXT]
    jmp .loop
.p5:mov rdi, r12
    mov rsi, [rbx+T_NEXT]
    call paste
    call overwrite_cur
    jmp .p4
.n3:
    mov rdi, r14
    mov rsi, rbx
    call find_arg
    mov r15, rax                ; arg
    test rax, rax
    jz .n4
    JNE_ [rbx+T_NEXT], "##", .n4
    mov rax, [rbx+T_NEXT]
    mov r13, [rax+T_NEXT]       ; rhs
    mov rax, [r15+MA_TOK]
    cmp qword [rax+T_KIND], TK_EOF
    jne .a3
    mov rdi, r14
    mov rsi, r13
    call find_arg
    test rax, rax
    jz .a2
    mov rax, [rax+MA_TOK]
.a1:cmp qword [rax+T_KIND], TK_EOF
    je .a1d
    push rax
    mov rdi, rax
    call copy_token
    mov [r12+T_NEXT], rax
    mov r12, rax
    pop rax
    mov rax, [rax+T_NEXT]
    jmp .a1
.a1d:
    mov rbx, [r13+T_NEXT]
    jmp .loop
.a2:mov rdi, r13
    call copy_token
    mov [r12+T_NEXT], rax
    mov r12, rax
    mov rbx, [r13+T_NEXT]
    jmp .loop
.a3:mov r13, [r15+MA_TOK]
    mov r15b, 1
.a4:cmp qword [r13+T_KIND], TK_EOF
    je .a5
    mov rdi, r13
    call copy_token
    test r15b, r15b
    jz .a4b
    mov cl, [rbx+T_SPACE]
    mov [rax+T_SPACE], cl
    xor r15d, r15d
.a4b:
    mov [r12+T_NEXT], rax
    mov r12, rax
    mov r13, [r13+T_NEXT]
    jmp .a4
.a5:mov rbx, [rbx+T_NEXT]
    jmp .loop
.n4:
    ; __VA_OPT__(x)
    JNE_ rbx, "__VA_OPT__", .n5
    JNE_ [rbx+T_NEXT], "(", .n5
    lea rdi, LA(2)
    mov rax, [rbx+T_NEXT]
    mov rsi, [rax+T_NEXT]
    mov edx, 1
    call read_macro_arg_one
    mov r13, [rax+MA_TOK]
    mov rdi, r14
    call has_varargs
    test eax, eax
    jz .vo2
    ; il contenuto di __VA_OPT__ e' a sua volta sostituito
    mov rdi, r13
    mov rsi, r14
    call subst
.vo1:cmp qword [rax+T_KIND], TK_EOF
    je .vo2
    mov [r12+T_NEXT], rax
    mov r12, rax
    mov rax, [rax+T_NEXT]
    jmp .vo1
.vo2:
    SKIPT LV(2), ")"
    mov rbx, rax
    jmp .loop
.n5:
    test r15, r15
    jz .n6
    ; argomento: espanso completamente prima di sostituirlo
    mov rdi, [r15+MA_TOK]
    call preprocess2
    mov r13, rax
    mov r15b, 1
.e1:cmp qword [r13+T_KIND], TK_EOF
    je .e2
    mov rdi, r13
    call copy_token
    test r15b, r15b
    jz .e1b
    mov cl, [rbx+T_SPACE]
    mov [rax+T_SPACE], cl
    mov cl, [rbx+T_BOL]
    mov [rax+T_BOL], cl
    xor r15d, r15d
.e1b:
    mov [r12+T_NEXT], rax
    mov r12, rax
    mov r13, [r13+T_NEXT]
    jmp .e1
.e2:mov rbx, [rbx+T_NEXT]
    jmp .loop
.n6:mov rdi, rbx
    call copy_token
    mov [r12+T_NEXT], rax
    mov r12, rax
    mov rbx, [rbx+T_NEXT]
    jmp .loop
.done:
    mov [r12+T_NEXT], rbx
    mov rax, LV(1)
    RET_

; overwrite_cur: *r12 = *rax (r12->next resta da rifare)
overwrite_cur:
    mov rsi, rax
    mov rdi, r12
    mov ecx, T_SIZE / 8
    rep movsq
    mov qword [r12+T_NEXT], 0
    ret

; expand_macro(&rest, tok) -> eax 1 se espansa
FN expand_macro, 4
    mov r14, rdi
    mov rbx, rsi
    cmp qword [rbx+T_KIND], TK_IDENT
    jne .no
    mov rdi, [rbx+T_HIDESET]
    mov rsi, [rbx+T_LOC]
    mov rdx, [rbx+T_LEN]
    call hideset_contains
    test eax, eax
    jnz .no
    mov rdi, rbx
    call find_macro
    test rax, rax
    jz .no
    mov r12, rax                ; macro
    mov rax, [r12+MC_HANDLER]
    test rax, rax
    jz .nh
    mov rdi, rbx
    call rax
    mov rcx, [rbx+T_NEXT]
    mov [rax+T_NEXT], rcx
    mov cl, [rbx+T_SPACE]
    mov [rax+T_SPACE], cl
    mov cl, [rbx+T_BOL]
    mov [rax+T_BOL], cl
    mov rcx, [rbx+T_FILE]
    mov [rax+T_FILE], rcx
    mov rcx, [rbx+T_LINE]
    mov [rax+T_LINE], rcx
    mov [r14], rax
    jmp .yes
.nh:cmp qword [r12+MC_OBJ], 0
    je .func
    mov rdi, [r12+MC_NAME]
    call new_hideset
    mov rdi, [rbx+T_HIDESET]
    mov rsi, rax
    call hideset_union
    mov rdi, [r12+MC_BODY]
    mov rsi, rax
    call add_hideset
    mov r13, rax
    mov rax, r13
.o1:cmp qword [rax+T_KIND], TK_EOF
    je .o2
    mov [rax+T_ORIGIN], rbx
    mov rax, [rax+T_NEXT]
    jmp .o1
.o2:mov rdi, r13
    mov rsi, [rbx+T_NEXT]
    call append
.fix:
    mov [r14], rax
    mov cl, [rbx+T_BOL]
    mov [rax+T_BOL], cl
    mov cl, [rbx+T_SPACE]
    mov [rax+T_SPACE], cl
    ; se l'espansione e' vuota il token dopo eredita bol: va bene
.yes:
    mov eax, 1
    RET_
.func:
    JNE_ [rbx+T_NEXT], "(", .no
    lea rdi, LA(1)
    mov rsi, rbx
    mov rdx, [r12+MC_PARAMS]
    mov rcx, [r12+MC_VANAME]
    call read_macro_args
    mov r13, rax                ; args
    mov r15, LV(1)              ; rparen
    mov rdi, [rbx+T_HIDESET]
    mov rsi, [r15+T_HIDESET]
    call hideset_intersection
    mov LV(2), rax
    mov rdi, [r12+MC_NAME]
    call new_hideset
    mov rdi, LV(2)
    mov rsi, rax
    call hideset_union
    mov LV(2), rax
    mov rdi, [r12+MC_BODY]
    mov rsi, r13
    call subst
    mov rdi, rax
    mov rsi, LV(2)
    call add_hideset
    mov r13, rax
    mov rax, r13
.f1:cmp qword [rax+T_KIND], TK_EOF
    je .f2
    mov [rax+T_ORIGIN], rbx
    mov rax, [rax+T_NEXT]
    jmp .f1
.f2:mov rdi, r13
    mov rsi, [r15+T_NEXT]
    call append
    jmp .fix
.no:xor eax, eax
    RET_

; ---------------------------------------------------------------------------
; #include
; search_include_paths(nome) -> percorso o 0; [inc_found_idx] = indice
FN search_include_paths, 0
    mov rbx, rdi
    cmp byte [rbx], '/'
    jne .rel
    mov qword [inc_found_idx], -1
    mov rax, rbx
    RET_
.rel:
    xor r12d, r12d
    jmp search_from
; search_include_next(nome, da)
FN search_include_next, 0
    mov rbx, rdi
    mov r12, rsi
search_from:
.l: cmp r12, [include_paths+SA_LEN]
    jae .n
    mov rax, [include_paths+SA_DATA]
    LSTR rdi, "%s/%s"
    mov rsi, [rax+r12*8]
    mov rdx, rbx
    call format
    mov r13, rax
    mov rdi, rax
    call file_exists
    test eax, eax
    jz .nx
    mov [inc_found_idx], r12
    mov rax, r13
    RET_
.nx:inc r12
    jmp .l
.n: xor eax, eax
    RET_

; dir_of(path) -> cartella ("." se non c'e' '/')
dir_of:
    push rbx
    mov rbx, rdi
    mov esi, '/'
    call strrchr_
    test rax, rax
    jz .dot
    mov rsi, rax
    sub rsi, rbx
    jnz .n
    inc rsi
.n: mov rdi, rbx
    call strndup_
    pop rbx
    ret
.dot:
    LSTR rax, "."
    pop rbx
    ret

; find_include(nome, virgolette, next, tok) -> percorso o 0
FN find_include, 1
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov qword [inc_found_idx], -1
    test r13, r13
    jnz .next
    cmp byte [rbx], '/'
    je .abs
    test r12, r12
    jz .sys
    mov rdi, [r14+T_FILE]
    mov rdi, [rdi+FL_NAME]
    call dir_of
    LSTR rdi, "%s/%s"
    mov rsi, rax
    mov rdx, rbx
    call format
    mov r15, rax
    mov rdi, rax
    call file_exists
    test eax, eax
    jz .sys
    mov rax, r15
    RET_
.sys:
    mov rdi, rbx
    call search_include_paths
    RET_
.abs:
    mov rdi, rbx
    call file_exists
    test eax, eax
    jz .no
    mov rax, rbx
    RET_
.no:xor eax, eax
    RET_
.next:
    mov rax, [r14+T_FILE]
    mov rsi, [rax+FL_INCIDX]
    inc rsi
    mov rdi, rbx
    call search_include_next
    RET_

; read_inc_name(&rest, tok, &virgolette) -> nome (non si ferma a fine riga)
FN read_inc_name, 0
    mov r14, rdi
    mov rbx, rsi
    mov r15, rdx
    cmp qword [rbx+T_KIND], TK_STR
    jne .n1
    mov qword [r15], 1
    mov rax, [rbx+T_NEXT]
    mov [r14], rax
    mov rdi, [rbx+T_LOC]
    inc rdi
    mov rsi, [rbx+T_LEN]
    sub rsi, 2
    call strndup_
    RET_
.n1:JNE_ rbx, "<", .bad
    mov r12, rbx
.l: JEQ rbx, ">", .d
    cmp qword [rbx+T_KIND], TK_EOF
    je .bad2
    mov rbx, [rbx+T_NEXT]
    jmp .l
.d: mov qword [r15], 0
    mov rax, [rbx+T_NEXT]
    mov [r14], rax
    mov rdi, [r12+T_NEXT]
    mov rsi, rbx
    call join_tokens
    RET_
.bad2:
    ERRT r12, "atteso '>'"
.bad:
    ERRT rbx, "atteso un nome di file"

; read_include_filename(&rest, tok, &virgolette)
FN read_include_filename, 2
    mov r14, rdi
    mov rbx, rsi
    mov r15, rdx
    cmp qword [rbx+T_KIND], TK_STR
    je .simple
    JEQ rbx, "<", .simple
    cmp qword [rbx+T_KIND], TK_IDENT
    jne .bad
    mov rdi, r14
    mov rsi, rbx
    call copy_line
    mov rdi, rax
    call preprocess2
    lea rdi, LA(1)
    mov rsi, rax
    mov rdx, r15
    call read_inc_name
    RET_
.simple:
    ; il nome non deve uscire dalla riga
    lea rdi, LA(1)
    mov rsi, rbx
    mov rdx, r15
    call read_inc_name
    mov r12, rax
    mov rdi, LV(1)
    call skip_line
    mov [r14], rax
    mov rax, r12
    RET_
.bad:
    ERRT rbx, "atteso un nome di file"

; detect_include_guard(tok) -> nome della macro o 0
FN detect_include_guard, 0
    mov rbx, rdi
    mov rdi, rbx
    call is_hash
    test eax, eax
    jz .no
    JNE_ [rbx+T_NEXT], "ifndef", .no
    mov rbx, [rbx+T_NEXT]
    mov rbx, [rbx+T_NEXT]
    cmp qword [rbx+T_KIND], TK_IDENT
    jne .no
    mov rdi, [rbx+T_LOC]
    mov rsi, [rbx+T_LEN]
    call strndup_
    mov r12, rax
    mov rbx, [rbx+T_NEXT]
    mov rdi, rbx
    call is_hash
    test eax, eax
    jz .no
    JNE_ [rbx+T_NEXT], "define", .no
    mov rax, [rbx+T_NEXT]
    mov rdi, [rax+T_NEXT]
    mov rsi, r12
    call equal
    test eax, eax
    jz .no
.l: cmp qword [rbx+T_KIND], TK_EOF
    je .no
    mov rdi, rbx
    call is_hash
    test eax, eax
    jnz .h
    mov rbx, [rbx+T_NEXT]
    jmp .l
.h: mov rdi, [rbx+T_NEXT]
    LSTR rsi, "endif"
    call equal
    test eax, eax
    jz .h2
    mov rax, [rbx+T_NEXT]
    mov rax, [rax+T_NEXT]
    cmp qword [rax+T_KIND], TK_EOF
    jne .h2
    mov rax, r12
    RET_
.h2:mov rdi, [rbx+T_NEXT]
    call is_if_dir
    test eax, eax
    jz .h3
    mov rdi, [rbx+T_NEXT]
    mov rdi, [rdi+T_NEXT]
    call skip_cond_incl2
    mov rbx, rax
    jmp .l
.h3:mov rbx, [rbx+T_NEXT]
    jmp .l
.no:xor eax, eax
    RET_

; include_file(tok, percorso, tok del nome, indice cartella) -> token
FN include_file, 0
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r15, rcx
    lea rdi, [pragma_once]
    mov rsi, r12
    call hm_get
    test rax, rax
    jnz .skip
    lea rdi, [inc_guards]
    mov rsi, r12
    call hm_get
    test rax, rax
    jz .rd
    lea rdi, [macros]
    mov rsi, rax
    call hm_get
    test rax, rax
    jnz .skip
.rd:mov rdi, r12
    call tokenize_file
    test rax, rax
    jz .err
    mov r14, rax
    mov rax, [r14+T_FILE]
    mov [rax+FL_INCIDX], r15
    mov rdi, r14
    call detect_include_guard
    test rax, rax
    jz .ng
    lea rdi, [inc_guards]
    mov rsi, r12
    mov rdx, rax
    call hm_put
.ng:mov rdi, r14
    mov rsi, rbx
    call append
    RET_
.skip:
    mov rax, rbx
    RET_
.err:
    mov rdi, r13
    LSTR rsi, "%s: file non trovato"
    mov rdx, r12
    call error_tok

; read_line_marker(&rest, tok)
FN read_line_marker, 0
    mov r14, rdi
    mov rbx, rsi
    mov rdi, r14
    mov rsi, rbx
    call copy_line
    mov rdi, rax
    call preprocess2
    mov r12, rax
    mov rdi, rax
    call convert_pp_tokens
    cmp qword [r12+T_KIND], TK_NUM
    jne .bad
    mov rax, [r12+T_VAL]
    sub rax, [rbx+T_LINE]
    dec rax                     ; vale per la riga dopo
    mov rcx, [rbx+T_FILE]
    mov [rcx+FL_LDELTA], rax
    mov r12, [r12+T_NEXT]
    cmp qword [r12+T_KIND], TK_STR
    jne .r
    mov rax, [r12+T_STR]
    mov rcx, [rbx+T_FILE]
    mov [rcx+FL_DISP], rax
.r: RET_
.bad:
    ERRT rbx, "indicatore di riga non valido"

; ---------------------------------------------------------------------------
; preprocess2(tok): espande macro ed esegue le direttive
FN preprocess2, 6
    mov rbx, rdi
    mov LV(1), 0
    lea r12, LA(1)
    sub r12, T_NEXT
.loop:
    cmp qword [rbx+T_KIND], TK_EOF
    je .done
    mov LV(2), rbx
    lea rdi, LA(2)
    mov rsi, rbx
    call expand_macro
    test eax, eax
    jz .nm
    mov rbx, LV(2)
    jmp .loop
.nm:mov rdi, rbx
    call is_hash
    test eax, eax
    jnz .dir
    ; _Pragma("...")
    cmp qword [rbx+T_KIND], TK_IDENT
    jne .pass
    JNE_ rbx, "_Pragma", .pass
    JNE_ [rbx+T_NEXT], "(", .pass
    mov rax, [rbx+T_NEXT]
    mov rax, [rax+T_NEXT]
    SKIPT [rax+T_NEXT], ")"
    mov rbx, rax
    jmp .loop
.pass:
    mov rax, [rbx+T_FILE]
    mov rcx, [rax+FL_LDELTA]
    mov [rbx+T_LDELTA], rcx
    mov rcx, [rax+FL_DISP]
    mov [rbx+T_FNAME], rcx
    mov [r12+T_NEXT], rbx
    mov r12, rbx
    mov rbx, [rbx+T_NEXT]
    jmp .loop
.dir:
    mov r13, rbx                ; start
    mov rbx, [rbx+T_NEXT]
    ; riga vuota "#"
    cmp byte [rbx+T_BOL], 0
    jne .loop
    cmp qword [rbx+T_KIND], TK_EOF
    je .loop
    JEQ rbx, "include", .inc
    JEQ rbx, "include_next", .incn
    JEQ rbx, "define", .define
    JEQ rbx, "undef", .undef
    JEQ rbx, "if", .if
    JEQ rbx, "ifdef", .ifdef
    JEQ rbx, "ifndef", .ifndef
    JEQ rbx, "elif", .elif
    JEQ rbx, "else", .else
    JEQ rbx, "endif", .endif
    JEQ rbx, "line", .line
    cmp qword [rbx+T_KIND], TK_PP_NUM
    je .linenum
    JEQ rbx, "pragma", .pragma
    JEQ rbx, "error", .error
    JEQ rbx, "warning", .warning
    JEQ rbx, "ident", .ignore
    JEQ rbx, "sccs", .ignore
    JEQ rbx, "assert", .ignore
    JEQ rbx, "unassert", .ignore
    ERRT rbx, "direttiva del preprocessore non valida"
.ignore:
.skipln:
    mov rbx, [rbx+T_NEXT]
    cmp byte [rbx+T_BOL], 0
    jne .loop
    cmp qword [rbx+T_KIND], TK_EOF
    je .loop
    jmp .skipln
.inc:
    xor r15d, r15d
    jmp .inc2
.incn:
    mov r15d, 1
.inc2:
    lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    lea rdx, LA(3)
    call read_include_filename
    mov r14, rax
    mov rdi, rax
    mov rsi, LV(3)
    mov rdx, r15
    mov rcx, r13
    call find_include
    test rax, rax
    jnz .inc3
    mov rdi, [r13+T_NEXT]
    mov rdi, [rdi+T_NEXT]
    LSTR rsi, "%s: file non trovato"
    mov rdx, r14
    call error_tok
.inc3:
    mov rdi, LV(2)
    mov rsi, rax
    mov rdx, [r13+T_NEXT]
    mov rcx, [inc_found_idx]
    call include_file
    mov rbx, rax
    jmp .loop
.define:
    lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    call read_macro_definition
    mov rbx, LV(2)
    jmp .loop
.undef:
    mov rbx, [rbx+T_NEXT]
    cmp qword [rbx+T_KIND], TK_IDENT
    je .u1
    ERRT rbx, "il nome di una macro dev'essere un identificatore"
.u1:lea rdi, [macros]
    mov rsi, [rbx+T_LOC]
    mov rdx, [rbx+T_LEN]
    call hm_del2
    mov rdi, [rbx+T_NEXT]
    call skip_line
    mov rbx, rax
    jmp .loop
.if:
    lea rdi, LA(2)
    mov rsi, rbx
    call eval_const_expr
    mov r14, rax
    mov rdi, r13
    xor esi, esi
    test r14, r14
    setnz sil
    call push_cond_incl
    mov rbx, LV(2)
    test r14, r14
    jnz .loop
    mov rdi, rbx
    call skip_cond_incl
    mov rbx, rax
    jmp .loop
.ifdef:
    mov rdi, [rbx+T_NEXT]
    call find_macro
    xor r14d, r14d
    test rax, rax
    setnz r14b
    jmp .ifd2
.ifndef:
    mov rdi, [rbx+T_NEXT]
    call find_macro
    xor r14d, r14d
    test rax, rax
    setz r14b
.ifd2:
    mov rdi, rbx
    mov rsi, r14
    call push_cond_incl
    mov rax, [rbx+T_NEXT]
    mov rdi, [rax+T_NEXT]
    call skip_line
    mov rbx, rax
    test r14, r14
    jnz .loop
    mov rdi, rbx
    call skip_cond_incl
    mov rbx, rax
    jmp .loop
.elif:
    mov rax, [cond_incl]
    test rax, rax
    jz .stray
    cmp qword [rax+CI_CTX], IN_ELSE
    je .stray
    mov qword [rax+CI_CTX], IN_ELIF
    cmp qword [rax+CI_INCL], 0
    jne .elskip
    lea rdi, LA(2)
    mov rsi, rbx
    call eval_const_expr
    mov rbx, LV(2)
    test rax, rax
    jz .elskip2
    mov rax, [cond_incl]
    mov qword [rax+CI_INCL], 1
    jmp .loop
.elskip:
    ; la riga di #elif non va valutata
    mov rbx, [rbx+T_NEXT]
    cmp byte [rbx+T_BOL], 0
    jne .elskip2
    cmp qword [rbx+T_KIND], TK_EOF
    je .elskip2
    jmp .elskip
.elskip2:
    mov rdi, rbx
    call skip_cond_incl
    mov rbx, rax
    jmp .loop
.else:
    mov rax, [cond_incl]
    test rax, rax
    jz .stray
    cmp qword [rax+CI_CTX], IN_ELSE
    je .stray
    mov qword [rax+CI_CTX], IN_ELSE
    mov rdi, [rbx+T_NEXT]
    call skip_line
    mov rbx, rax
    mov rax, [cond_incl]
    cmp qword [rax+CI_INCL], 0
    je .loop
    mov rdi, rbx
    call skip_cond_incl
    mov rbx, rax
    jmp .loop
.endif:
    mov rax, [cond_incl]
    test rax, rax
    jz .stray
    mov rax, [rax+CI_NEXT]
    mov [cond_incl], rax
    mov rdi, [rbx+T_NEXT]
    call skip_line
    mov rbx, rax
    jmp .loop
.stray:
    ERRT r13, "#elif/#else/#endif senza #if"
.line:
    lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    call read_line_marker
    mov rbx, LV(2)
    jmp .loop
.linenum:
    lea rdi, LA(2)
    mov rsi, rbx
    call read_line_marker
    mov rbx, LV(2)
    jmp .loop
.pragma:
    JNE_ [rbx+T_NEXT], "once", .pr2
    mov rax, [rbx+T_FILE]
    lea rdi, [pragma_once]
    mov rsi, [rax+FL_NAME]
    mov edx, 1
    call hm_put
    mov rax, [rbx+T_NEXT]
    mov rdi, [rax+T_NEXT]
    call skip_line
    mov rbx, rax
    jmp .loop
.pr2:
    ; #pragma pack(...): passa al parser come token "#pragma" ... fine riga
    JNE_ [rbx+T_NEXT], "pack", .skipln
    mov [r12+T_NEXT], r13
    mov r12, r13
    mov byte [r13+T_BOL], 1
.pr3:
    mov rax, [rbx+T_FILE]
    mov rcx, [rax+FL_DISP]
    mov [rbx+T_FNAME], rcx
    mov [r12+T_NEXT], rbx
    mov r12, rbx
    mov rbx, [rbx+T_NEXT]
    cmp byte [rbx+T_BOL], 0
    jne .loop
    cmp qword [rbx+T_KIND], TK_EOF
    je .loop
    jmp .pr3
.error:
    lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    call copy_line
    mov rdi, rax
    xor esi, esi
    call join_tokens
    mov rdi, rbx
    LSTR rsi, "#error %s"
    mov rdx, rax
    call error_tok
.warning:
    lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    call copy_line
    mov rdi, rax
    xor esi, esi
    call join_tokens
    mov rdi, rbx
    LSTR rsi, "#warning %s"
    mov rdx, rax
    call warn_tok
    mov rbx, LV(2)
    jmp .loop
.done:
    mov [r12+T_NEXT], rbx
    mov rax, LV(1)
    test rax, rax
    jnz .r
    mov rax, rbx
.r: RET_

; ---------------------------------------------------------------------------
; macro predefinite dinamiche
origin_of:
.l: mov rax, [rdi+T_ORIGIN]
    test rax, rax
    jz .r
    mov rdi, rax
    jmp .l
.r: mov rax, rdi
    ret
file_macro:
    call origin_of
    mov rsi, rax
    mov rax, [rax+T_FILE]
    mov rdi, [rax+FL_DISP]
    jmp new_str_token
line_macro:
    call origin_of
    mov rsi, rax
    mov rdi, [rax+T_LINE]
    mov rax, [rax+T_FILE]
    add rdi, [rax+FL_LDELTA]
    jmp new_num_token
counter_macro:
    mov rsi, rdi
    mov rdi, [counter_val]
    inc qword [counter_val]
    jmp new_num_token
base_file_macro:
    mov rsi, rdi
    mov rdi, [base_file]
    jmp new_str_token
date_macro:
    mov rsi, rdi
    mov rdi, [date_str]
    jmp tok_from_text
time_macro:
    mov rsi, rdi
    mov rdi, [time_str]
    jmp tok_from_text
timestamp_macro:
    mov rsi, rdi
    LSTR rdi, "??? ??? ?? ??:??:?? ????"
    jmp new_str_token

add_builtin:                    ; (nome, funzione)
    push rsi
    mov esi, 1
    xor edx, edx
    call add_macro
    pop rsi
    mov [rax+MC_HANDLER], rsi
    ret

; pp_define_text(testo): esegue #define/#undef scritti in un testo
global pp_define_text
pp_define_text:
    push rbx
    mov rdx, rdi
    LSTR rdi, "<built-in>"
    mov esi, 1
    call new_file
    mov rdi, rax
    call tokenize
    mov rdi, rax
    call preprocess2
    pop rbx
    ret

section .rodata
mon_names: db "JanFebMarAprMayJunJulAugSepOctNovDec"
predef:
    db "#define _LP64 1",10,"#define __LP64__ 1",10,"#define __ELF__ 1",10
    db "#define __SIZEOF_DOUBLE__ 8",10,"#define __SIZEOF_FLOAT__ 4",10
    db "#define __SIZEOF_INT__ 4",10,"#define __SIZEOF_LONG_DOUBLE__ 16",10
    db "#define __SIZEOF_LONG_LONG__ 8",10,"#define __SIZEOF_LONG__ 8",10
    db "#define __SIZEOF_POINTER__ 8",10,"#define __SIZEOF_PTRDIFF_T__ 8",10
    db "#define __SIZEOF_SHORT__ 2",10,"#define __SIZEOF_SIZE_T__ 8",10
    db "#define __SIZEOF_WCHAR_T__ 4",10,"#define __SIZEOF_WINT_T__ 4",10
    db "#define __SIZE_TYPE__ unsigned long",10,"#define __PTRDIFF_TYPE__ long",10
    db "#define __WCHAR_TYPE__ int",10,"#define __WINT_TYPE__ unsigned int",10
    db "#define __INTMAX_TYPE__ long",10,"#define __UINTMAX_TYPE__ unsigned long",10
    db "#define __INTPTR_TYPE__ long",10,"#define __UINTPTR_TYPE__ unsigned long",10
    db "#define __CHAR16_TYPE__ unsigned short",10,"#define __CHAR32_TYPE__ unsigned int",10
    db "#define __INT8_TYPE__ signed char",10,"#define __INT16_TYPE__ short",10
    db "#define __INT32_TYPE__ int",10,"#define __INT64_TYPE__ long",10
    db "#define __UINT8_TYPE__ unsigned char",10,"#define __UINT16_TYPE__ unsigned short",10
    db "#define __UINT32_TYPE__ unsigned int",10,"#define __UINT64_TYPE__ unsigned long",10
    db "#define __CHAR_BIT__ 8",10,"#define __SCHAR_MAX__ 0x7f",10
    db "#define __SHRT_MAX__ 0x7fff",10,"#define __INT_MAX__ 0x7fffffff",10
    db "#define __LONG_MAX__ 0x7fffffffffffffffL",10
    db "#define __LONG_LONG_MAX__ 0x7fffffffffffffffLL",10
    db "#define __WCHAR_MAX__ 0x7fffffff",10,"#define __WCHAR_MIN__ (-__WCHAR_MAX__ - 1)",10
    db "#define __INTMAX_MAX__ 0x7fffffffffffffffL",10
    db "#define __UINTMAX_MAX__ 0xffffffffffffffffUL",10
    db "#define __SIZE_MAX__ 0xffffffffffffffffUL",10
    db "#define __PTRDIFF_MAX__ 0x7fffffffffffffffL",10
    db "#define __INTPTR_MAX__ 0x7fffffffffffffffL",10
    db "#define __UINTPTR_MAX__ 0xffffffffffffffffUL",10
    db "#define __ORDER_LITTLE_ENDIAN__ 1234",10,"#define __ORDER_BIG_ENDIAN__ 4321",10
    db "#define __ORDER_PDP_ENDIAN__ 3412",10
    db "#define __BYTE_ORDER__ __ORDER_LITTLE_ENDIAN__",10
    db "#define __FLOAT_WORD_ORDER__ __ORDER_LITTLE_ENDIAN__",10
    db "#define __STDC__ 1",10,"#define __STDC_HOSTED__ 1",10
    db "#define __STDC_VERSION__ 201710L",10
    db "#define __STDC_UTF_16__ 1",10,"#define __STDC_UTF_32__ 1",10
    db "#define __STDC_NO_COMPLEX__ 1",10,"#define __STDC_IEC_559__ 1",10
    db "#define __FLT_EVAL_METHOD__ 0",10,"#define __BIGGEST_ALIGNMENT__ 16",10
    db "#define __USER_LABEL_PREFIX__",10,"#define __REGISTER_PREFIX__",10
    db "#define __alignof__ _Alignof",10,"#define __alignof _Alignof",10
    db "#define __const__ const",10,"#define __const const",10
    db "#define __inline__ inline",10,"#define __inline inline",10
    db "#define __signed__ signed",10,"#define __signed signed",10
    db "#define __typeof__ typeof",10,"#define __typeof typeof",10
    db "#define __volatile__ volatile",10,"#define __volatile volatile",10
    db "#define __asm__ asm",10,"#define __asm asm",10
    db "#define __extension__",10,"#define __attribute __attribute__",10
    db "#define __amd64 1",10,"#define __amd64__ 1",10
    db "#define __x86_64 1",10,"#define __x86_64__ 1",10
    db "#define __linux 1",10,"#define __linux__ 1",10,"#define __gnu_linux__ 1",10
    db "#define linux 1",10,"#define __unix 1",10,"#define __unix__ 1",10,"#define unix 1",10
    db "#define __rospo__ 1",10
    db "#define __has_include __has_include",10
    db "#define __has_include_next __has_include_next",10
    db "#define __has_attribute(x) 0",10
    db "#define __has_builtin(x) 0",10
    db "#define __has_feature(x) 0",10
    db "#define __has_extension(x) 0",10
    db "#define __has_c_attribute(x) 0",10
    db "#define __has_cpp_attribute(x) 0",10
    db "#define __SSE__ 1",10,"#define __SSE2__ 1",10,"#define __SSE_MATH__ 1",10
    db "#define __SSE2_MATH__ 1",10,"#define __MMX__ 1",10
    db "#define __GCC_IEC_559 2",10
    db "#define __FLT_MANT_DIG__ 24",10,"#define __DBL_MANT_DIG__ 53",10
    db "#define __LDBL_MANT_DIG__ 64",10
    db "#define __FLT_RADIX__ 2",10
    db 0

section .text
; init_macros()
FN init_macros, 6
    LSTR rdi, "__FILE__"
    lea rsi, [file_macro]
    call add_builtin
    LSTR rdi, "__LINE__"
    lea rsi, [line_macro]
    call add_builtin
    LSTR rdi, "__COUNTER__"
    lea rsi, [counter_macro]
    call add_builtin
    LSTR rdi, "__TIMESTAMP__"
    lea rsi, [timestamp_macro]
    call add_builtin
    LSTR rdi, "__BASE_FILE__"
    lea rsi, [base_file_macro]
    call add_builtin
    LSTR rdi, "__DATE__"
    lea rsi, [date_macro]
    call add_builtin
    LSTR rdi, "__TIME__"
    lea rsi, [time_macro]
    call add_builtin
    lea rdi, [predef]
    call pp_define_text
    ; data e ora (UTC)
    xor edi, edi
    SYS 201
    mov rbx, rax
    xor edx, edx
    mov ecx, 86400
    div rcx
    mov r12, rax                ; giorni dal 1970
    mov r13, rdx                ; secondi del giorno
    mov rax, r13
    xor edx, edx
    mov ecx, 3600
    div rcx
    mov LV(1), rax              ; ore
    mov rax, rdx
    xor edx, edx
    mov ecx, 60
    div rcx
    mov LV(2), rax              ; minuti
    mov LV(3), rdx              ; secondi
    ; giorno civile (algoritmo di Howard Hinnant)
    mov rax, r12
    add rax, 719468
    xor edx, edx
    mov ecx, 146097
    div rcx
    mov r14, rax                ; era
    mov r15, rdx                ; doe
    mov rax, r15
    xor edx, edx
    mov ecx, 1460
    div rcx
    mov r8, r15
    sub r8, rax
    mov rax, r15
    xor edx, edx
    mov ecx, 36524
    div rcx
    add r8, rax
    mov rax, r15
    xor edx, edx
    mov ecx, 146096
    div rcx
    sub r8, rax
    mov rax, r8
    xor edx, edx
    mov ecx, 365
    div rcx
    mov r9, rax                 ; yoe
    imul rax, r14, 400
    add rax, r9
    mov r10, rax                ; y
    ; doy = doe - (365*yoe + yoe/4 - yoe/100)
    imul rax, r9, 365
    mov rcx, r9
    shr rcx, 2
    add rax, rcx
    mov rcx, rax
    mov rax, r9
    xor edx, edx
    push rcx
    mov ecx, 100
    div rcx
    pop rcx
    sub rcx, rax
    mov r11, r15
    sub r11, rcx                ; doy
    ; mp = (5*doy + 2)/153
    imul rax, r11, 5
    add rax, 2
    xor edx, edx
    mov ecx, 153
    div rcx
    mov r9, rax                 ; mp
    ; d = doy - (153*mp+2)/5 + 1
    imul rax, r9, 153
    add rax, 2
    xor edx, edx
    mov ecx, 5
    div rcx
    mov rbx, r11
    sub rbx, rax
    inc rbx                     ; giorno
    ; m = mp < 10 ? mp+3 : mp-9
    lea rcx, [r9+3]
    cmp r9, 10
    jb .m1
    lea rcx, [r9-9]
.m1:cmp rcx, 2
    ja .m2
    inc r10
.m2:mov r13, rcx                ; mese 1..12
    ; __DATE__: "Mmm dd yyyy"
    sub rsp, 32
    mov qword [rsp], 0
    mov qword [rsp+8], 0
    mov qword [rsp+16], 0
    mov rdi, rsp
    mov esi, '"'
    call sb_putc
    lea rsi, [mon_names]
    lea rax, [r13-1]
    lea rax, [rax+rax*2]
    add rsi, rax
    mov rdi, rsp
    mov edx, 3
    call sb_putn
    mov rdi, rsp
    mov esi, ' '
    call sb_putc
    cmp rbx, 10
    jae .d2
    mov rdi, rsp
    mov esi, ' '
    call sb_putc
.d2:mov rdi, rsp
    mov rsi, rbx
    call sb_int
    mov rdi, rsp
    mov esi, ' '
    call sb_putc
    mov rdi, rsp
    mov rsi, r10
    call sb_int
    mov rdi, rsp
    LSTR rsi, `"\n`
    call sb_puts
    mov rdi, rsp
    call sb_cstr
    mov [date_str], rax
    ; __TIME__
    mov qword [rsp], 0
    mov qword [rsp+8], 0
    mov qword [rsp+16], 0
    mov rdi, rsp
    mov esi, '"'
    call sb_putc
    mov rdi, rsp
    mov rsi, LV(1)
    call put2
    mov rdi, rsp
    mov esi, ':'
    call sb_putc
    mov rdi, rsp
    mov rsi, LV(2)
    call put2
    mov rdi, rsp
    mov esi, ':'
    call sb_putc
    mov rdi, rsp
    mov rsi, LV(3)
    call put2
    mov rdi, rsp
    LSTR rsi, `"\n`
    call sb_puts
    mov rdi, rsp
    call sb_cstr
    mov [time_str], rax
    add rsp, 32
    RET_

; put2(sb, v): due cifre
put2:
    push rdi
    mov rax, rsi
    xor edx, edx
    mov ecx, 10
    div rcx
    push rdx
    lea rsi, [rax+'0']
    call sb_putc
    pop rsi
    pop rdi
    add rsi, '0'
    jmp sb_putc

; ---------------------------------------------------------------------------
; stringhe adiacenti: "a" "b" -> "ab" (anche L"", u"", U"")
str_kind:                       ; (tok) -> 0 normale, 1 u8, 2 u, 3 U, 4 L
    mov rax, [rdi+T_LOC]
    movzx ecx, byte [rax]
    cmp ecx, '"'
    je .n
    cmp ecx, 'u'
    jne .c2
    cmp byte [rax+1], '8'
    je .u8
    mov eax, 2
    ret
.c2:cmp ecx, 'U'
    jne .c3
    mov eax, 3
    ret
.c3:mov eax, 4
    ret
.u8:mov eax, 1
    ret
.n: xor eax, eax
    ret

FN join_adjacent_string_literals, 2
    mov rbx, rdi
    ; primo passo: le stringhe strette vicine a quelle larghe diventano larghe
    mov r12, rbx
.p1:cmp qword [r12+T_KIND], TK_EOF
    je .p1d
    cmp qword [r12+T_KIND], TK_STR
    jne .p1n
    mov rax, [r12+T_NEXT]
    cmp qword [rax+T_KIND], TK_STR
    jne .p1n
    mov rdi, r12
    call str_kind
    cmp eax, 1
    jne .k0
    xor eax, eax
.k0:mov r14, rax                ; kind
    mov rax, [r12+T_TY]
    mov r15, [rax+Y_BASE]       ; basety
    mov r13, [r12+T_NEXT]
.p1l:
    cmp qword [r13+T_KIND], TK_STR
    jne .p1c
    mov rdi, r13
    call str_kind
    cmp eax, 1
    jne .k1
    xor eax, eax
.k1:test r14, r14
    jnz .p1k
    mov r14, rax
    mov rcx, [r13+T_TY]
    mov r15, [rcx+Y_BASE]
    jmp .p1x
.p1k:
    test eax, eax
    jz .p1x
    cmp rax, r14
    je .p1x
    ERRT r13, "concatenazione di stringhe di tipi diversi"
.p1x:
    mov r13, [r13+T_NEXT]
    jmp .p1l
.p1c:
    cmp qword [r15+Y_SIZE], 1
    jbe .p1s
    mov r13, r12
.p1w:
    cmp qword [r13+T_KIND], TK_STR
    jne .p1s
    mov rax, [r13+T_TY]
    mov rax, [rax+Y_BASE]
    cmp qword [rax+Y_SIZE], 1
    jne .p1w2
    mov rdi, r13
    mov rsi, r15
    call tokenize_string_literal
    mov rsi, rax
    mov rdi, r13
    mov ecx, T_SIZE / 8
    rep movsq
.p1w2:
    mov r13, [r13+T_NEXT]
    jmp .p1w
.p1s:
    cmp qword [r12+T_KIND], TK_STR
    jne .p1
    mov r12, [r12+T_NEXT]
    jmp .p1s
.p1n:
    mov r12, [r12+T_NEXT]
    jmp .p1
.p1d:
    ; secondo passo: concatena
    mov r12, rbx
.p2:cmp qword [r12+T_KIND], TK_EOF
    je .p2d
    cmp qword [r12+T_KIND], TK_STR
    jne .p2n
    mov rax, [r12+T_NEXT]
    cmp qword [rax+T_KIND], TK_STR
    jne .p2n
    mov r13, rax
.p2a:
    cmp qword [r13+T_KIND], TK_STR
    jne .p2b
    mov r13, [r13+T_NEXT]
    jmp .p2a
.p2b:
    ; lunghezza totale
    mov rax, [r12+T_TY]
    mov r14, [rax+Y_ALEN]
    mov rcx, [r12+T_NEXT]
.p2c:
    cmp rcx, r13
    je .p2e
    mov rax, [rcx+T_TY]
    add r14, [rax+Y_ALEN]
    dec r14
    mov rcx, [rcx+T_NEXT]
    jmp .p2c
.p2e:
    mov rax, [r12+T_TY]
    mov r15, [rax+Y_BASE]
    mov rdi, [r15+Y_SIZE]
    imul rdi, r14
    call alloc
    mov LV(1), rax
    xor edx, edx                ; posizione
    mov rcx, r12
.p2f:
    cmp rcx, r13
    je .p2g
    mov rdi, LV(1)
    add rdi, rdx
    mov rsi, [rcx+T_STR]
    mov rax, [rcx+T_TY]
    push rcx
    mov rcx, [rax+Y_SIZE]
    add rdx, rcx
    sub rdx, [r15+Y_SIZE]
    rep movsb
    pop rcx
    mov rcx, [rcx+T_NEXT]
    jmp .p2f
.p2g:
    mov rdi, r12
    call copy_token
    mov LV(2), rax
    mov rsi, rax
    mov rdi, r12
    mov ecx, T_SIZE / 8
    rep movsq
    mov rdi, r15
    mov rsi, r14
    call array_of
    mov [r12+T_TY], rax
    mov rax, LV(1)
    mov [r12+T_STR], rax
    mov [r12+T_NEXT], r13
    mov r12, r13
    jmp .p2
.p2n:
    mov r12, [r12+T_NEXT]
    jmp .p2
.p2d:
    RET_

; preprocess(tok)
FN preprocess, 0
    call preprocess2
    mov rbx, rax
    mov rax, [cond_incl]
    test rax, rax
    jz .ok
    ERRT [rax+CI_TOK], "direttiva condizionale non chiusa"
.ok:mov rdi, rbx
    call convert_pp_tokens
    mov rdi, rbx
    call join_adjacent_string_literals
    mov rax, rbx
.l: test rax, rax
    jz .d
    mov rcx, [rax+T_LDELTA]
    add [rax+T_LINE], rcx
    mov rax, [rax+T_NEXT]
    jmp .l
.d: mov rax, rbx
    RET_
