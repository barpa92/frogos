; =============================================================================
;  Rospo - parse2.asm: il parser, parte 2. Inizializzatori (anche designati),
;  dati delle variabili globali, valutazione delle espressioni costanti.
; =============================================================================
bits 64
%include "rospo.inc"
%include "parse.inc"

extern is_end, consume_end, struct_decl

section .text

; new_initializer(ty, flessibile)
FN new_initializer, 2
    mov rbx, rdi
    mov r12, rsi
    mov edi, IN_SIZE
    call alloc
    mov r13, rax
    mov [r13+IN_TY], rbx
    mov rax, [rbx+Y_KIND]
    cmp rax, TY_ARRAY
    je .arr
    cmp rax, TY_STRUCT
    je .st
    cmp rax, TY_UNION
    je .st
    jmp .r
.arr:
    test r12, r12
    jz .a1
    cmp qword [rbx+Y_SIZE], 0
    jge .a1
    mov qword [r13+IN_FLEX], 1
    jmp .r
.a1:mov rdi, [rbx+Y_ALEN]
    test rdi, rdi
    jg .a2
    xor edi, edi
.a2:mov r14, rdi
    lea rdi, [rdi*8+8]
    call alloc
    mov [r13+IN_CHILD], rax
    xor r15d, r15d
.a3:cmp r15, r14
    jge .r
    mov rdi, [rbx+Y_BASE]
    xor esi, esi
    call new_initializer
    mov rcx, [r13+IN_CHILD]
    mov [rcx+r15*8], rax
    inc r15
    jmp .a3
.st:xor r14d, r14d
    mov rax, [rbx+Y_MEMBERS]
.s1:test rax, rax
    jz .s2
    inc r14
    mov rax, [rax+M_NEXT]
    jmp .s1
.s2:lea rdi, [r14*8+8]
    call alloc
    mov [r13+IN_CHILD], rax
    mov r15, [rbx+Y_MEMBERS]
.s3:test r15, r15
    jz .r
    test r12, r12
    jz .s4
    cmp qword [rbx+Y_FLEX], 0
    je .s4
    cmp qword [r15+M_NEXT], 0
    jne .s4
    mov edi, IN_SIZE
    call alloc
    mov rcx, [r15+M_TY]
    mov [rax+IN_TY], rcx
    mov qword [rax+IN_FLEX], 1
    jmp .s5
.s4:mov rdi, [r15+M_TY]
    xor esi, esi
    call new_initializer
.s5:mov rcx, [r13+IN_CHILD]
    mov rdx, [r15+M_IDX]
    mov [rcx+rdx*8], rax
    mov r15, [r15+M_NEXT]
    jmp .s3
.r: mov rax, r13
    RET_

; skip_excess_element(tok)
FN skip_excess_element, 1
    mov rbx, rdi
    JNE_ rbx, "{", .a
    mov rdi, [rbx+T_NEXT]
    call skip_excess_element
    SKIPT rax, "}"
    RET_
.a: lea rdi, LA(1)
    mov rsi, rbx
    call assign
    mov rax, LV(1)
    RET_

; string_initializer(&rest, tok, init)
FN string_initializer, 1
    mov LV(1), rdi
    mov rbx, rsi
    mov r12, rdx
    cmp qword [r12+IN_FLEX], 0
    je .nf
    mov rax, [r12+IN_TY]
    mov rdi, [rax+Y_BASE]
    mov rax, [rbx+T_TY]
    mov rsi, [rax+Y_ALEN]
    call array_of
    mov rdi, rax
    xor esi, esi
    call new_initializer
    mov rsi, rax
    mov rdi, r12
    mov ecx, IN_SIZE / 8
    rep movsq
.nf:mov rax, [r12+IN_TY]
    mov r13, [rax+Y_ALEN]
    mov rcx, [rbx+T_TY]
    mov rcx, [rcx+Y_ALEN]
    cmp r13, rcx
    jle .l0
    mov r13, rcx
.l0:mov rax, [r12+IN_TY]
    mov rax, [rax+Y_BASE]
    mov r15, [rax+Y_SIZE]       ; 1, 2 o 4
    xor r14d, r14d
.l: cmp r14, r13
    jge .d
    mov rax, [rbx+T_STR]
    cmp r15, 1
    jne .w2
    movsx rdi, byte [rax+r14]
    jmp .set
.w2:cmp r15, 2
    jne .w4
    movzx edi, word [rax+r14*2]
    jmp .set
.w4:mov edi, [rax+r14*4]
.set:
    mov rsi, rbx
    call new_num
    mov rcx, [r12+IN_CHILD]
    mov rcx, [rcx+r14*8]
    mov [rcx+IN_EXPR], rax
    inc r14
    jmp .l
.d: mov rax, [rbx+T_NEXT]
    mov rcx, LV(1)
    mov [rcx], rax
    RET_

; array_designator(&rest, tok, ty, &begin, &end)
FN array_designator, 2
    mov r12, rdi
    mov r13, rdx
    mov r14, rcx
    mov r15, r8
    lea rdi, LA(1)
    mov rsi, [rsi+T_NEXT]
    call const_expr
    mov [r14], rax
    cmp qword [r13+Y_ALEN], 0
    jl .ok1
    cmp rax, [r13+Y_ALEN]
    jl .ok1
    ERRT LV(1), "indice del designatore fuori dall'array"
.ok1:
    mov rbx, LV(1)
    mov rax, [r14]
    mov [r15], rax
    JNE_ rbx, "...", .d
    lea rdi, LA(1)
    mov rsi, [rbx+T_NEXT]
    call const_expr
    mov [r15], rax
    mov rbx, LV(1)
.d: SKIPT rbx, "]"
    mov [r12], rax
    RET_

; struct_designator(&rest, tok, ty) -> membro
FN struct_designator, 1
    mov r12, rdi
    mov rbx, rsi
    mov r13, rdx
    SKIPT rbx, "."
    mov r14, rax
    cmp qword [r14+T_KIND], TK_IDENT
    je .ok
    ERRT r14, "atteso il nome di un campo"
.ok:mov r15, [r13+Y_MEMBERS]
.l: test r15, r15
    jz .no
    cmp qword [r15+M_NAME], 0
    jne .reg
    mov rax, [r15+M_TY]
    mov rcx, [rax+Y_KIND]
    cmp rcx, TY_STRUCT
    je .an
    cmp rcx, TY_UNION
    jne .nx
.an:mov rdi, rax
    mov rsi, r14
    call get_struct_member
    test rax, rax
    jz .nx
    mov [r12], rbx              ; si resta sul '.'
    mov rax, r15
    RET_
.reg:
    mov rax, [r15+M_NAME]
    mov rcx, [rax+T_LEN]
    cmp rcx, [r14+T_LEN]
    jne .nx
    mov rdi, [rax+T_LOC]
    mov rsi, [r14+T_LOC]
    mov rdx, rcx
    call memcmp_
    test eax, eax
    jnz .nx
    mov rax, [r14+T_NEXT]
    mov [r12], rax
    mov rax, r15
    RET_
.nx:mov r15, [r15+M_NEXT]
    jmp .l
.no:ERRT r14, "la struct non ha questo campo"

; designation(&rest, tok, init)
FN designation, 4
    mov LV(1), rdi
    mov rbx, rsi
    mov r12, rdx
    JNE_ rbx, "[", .n1
    mov rax, [r12+IN_TY]
    cmp qword [rax+Y_KIND], TY_ARRAY
    je .a1
    ERRT rbx, "indice di array in un inizializzatore che non e' un array"
.a1:lea rdi, LA(2)
    mov rsi, rbx
    mov rdx, [r12+IN_TY]
    lea rcx, LA(3)
    lea r8, LA(4)
    call array_designator
    mov r13, LV(3)
.a2:cmp r13, LV(4)
    jg .a3
    lea rdi, LA(5)
    mov rsi, LV(2)
    mov rdx, [r12+IN_CHILD]
    mov rdx, [rdx+r13*8]
    call designation
    inc r13
    jmp .a2
.a3:mov rdi, LV(1)
    mov rsi, LV(5)
    mov rdx, r12
    mov rcx, LV(3)
    inc rcx
    call array_initializer2
    RET_
.n1:JNE_ rbx, ".", .n3
    mov rax, [r12+IN_TY]
    cmp qword [rax+Y_KIND], TY_STRUCT
    jne .n2
    lea rdi, LA(2)
    mov rsi, rbx
    mov rdx, [r12+IN_TY]
    call struct_designator
    mov r13, rax
    lea rdi, LA(2)
    mov rsi, LV(2)
    mov rdx, [r12+IN_CHILD]
    mov rcx, [r13+M_IDX]
    mov rdx, [rdx+rcx*8]
    call designation
    mov qword [r12+IN_EXPR], 0
    mov rdi, LV(1)
    mov rsi, LV(2)
    mov rdx, r12
    mov rcx, [r13+M_NEXT]
    call struct_initializer2
    RET_
.n2:cmp qword [rax+Y_KIND], TY_UNION
    jne .bad
    lea rdi, LA(2)
    mov rsi, rbx
    mov rdx, [r12+IN_TY]
    call struct_designator
    mov [r12+IN_MEM], rax
    mov qword [r12+IN_EXPR], 0
    mov rdi, LV(1)
    mov rsi, LV(2)
    mov rdx, [r12+IN_CHILD]
    mov rcx, [rax+M_IDX]
    mov rdx, [rdx+rcx*8]
    call designation
    RET_
.bad:
    ERRT rbx, "nome di campo fuori da una struct o union"
.n3:JNE_ rbx, "=", .n4
    mov rbx, [rbx+T_NEXT]
.n4:mov rdi, LV(1)
    mov rsi, rbx
    mov rdx, r12
    call initializer2
    RET_

; count_array_init_elements(tok, ty)
FN count_array_init_elements, 3
    mov rbx, rdi
    mov r12, rsi
    mov rdi, [r12+Y_BASE]
    mov esi, 1
    call new_initializer
    mov r13, rax                ; dummy
    xor r14d, r14d              ; i
    xor r15d, r15d              ; max
    mov LV(2), 1                ; first
.l: lea rdi, LA(1)
    mov rsi, rbx
    call consume_end
    test eax, eax
    jnz .d
    cmp LV(2), 0
    jne .f
    SKIPT rbx, ","
    mov rbx, rax
.f: mov LV(2), 0
    JNE_ rbx, "[", .e
    lea rdi, LA(1)
    mov rsi, [rbx+T_NEXT]
    call const_expr
    mov r14, rax
    mov rbx, LV(1)
    JNE_ rbx, "...", .e1
    lea rdi, LA(1)
    mov rsi, [rbx+T_NEXT]
    call const_expr
    mov r14, rax
    mov rbx, LV(1)
.e1:SKIPT rbx, "]"
    lea rdi, LA(1)
    mov rsi, rax
    mov rdx, r13
    call designation
    mov rbx, LV(1)
    jmp .n
.e: lea rdi, LA(1)
    mov rsi, rbx
    mov rdx, r13
    call initializer2
    mov rbx, LV(1)
.n: inc r14
    cmp r14, r15
    jle .l
    mov r15, r14
    jmp .l
.d: mov rax, r15
    RET_

; init_flex(init, tok): un array di lunghezza ignota prende quella contata
init_flex:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov rdi, rsi
    mov rsi, [rbx+IN_TY]
    call count_array_init_elements
    mov rsi, rax
    mov rax, [rbx+IN_TY]
    mov rdi, [rax+Y_BASE]
    call array_of
    mov rdi, rax
    xor esi, esi
    call new_initializer
    mov rsi, rax
    mov rdi, rbx
    mov ecx, IN_SIZE / 8
    rep movsq
    add rsp, 8
    pop r12
    pop rbx
    ret

; array_initializer1(&rest, tok, init)
FN array_initializer1, 6
    mov LV(1), rdi
    mov r12, rdx
    SKIPT rsi, "{"
    mov rbx, rax
    cmp qword [r12+IN_FLEX], 0
    je .nf
    mov rdi, r12
    mov rsi, rbx
    call init_flex
.nf:mov LV(2), 1                ; first
    xor r13d, r13d              ; i
.l: mov rdi, LV(1)
    mov rsi, rbx
    call consume_end
    test eax, eax
    jnz .d
    cmp LV(2), 0
    jne .f
    SKIPT rbx, ","
    mov rbx, rax
.f: mov LV(2), 0
    JNE_ rbx, "[", .nd
    lea rdi, LA(3)
    mov rsi, rbx
    mov rdx, [r12+IN_TY]
    lea rcx, LA(4)
    lea r8, LA(5)
    call array_designator
    mov r14, LV(4)
.dl:cmp r14, LV(5)
    jg .dd
    lea rdi, LA(6)
    mov rsi, LV(3)
    mov rdx, [r12+IN_CHILD]
    mov rdx, [rdx+r14*8]
    call designation
    inc r14
    jmp .dl
.dd:mov rbx, LV(6)
    mov r13, LV(5)
    inc r13
    jmp .l
.nd:mov rax, [r12+IN_TY]
    cmp r13, [rax+Y_ALEN]
    jge .ex
    lea rdi, LA(3)
    mov rsi, rbx
    mov rdx, [r12+IN_CHILD]
    mov rdx, [rdx+r13*8]
    call initializer2
    mov rbx, LV(3)
    inc r13
    jmp .l
.ex:mov rdi, rbx
    call skip_excess_element
    mov rbx, rax
    inc r13
    jmp .l
.d: RET_

; array_initializer2(&rest, tok, init, i)
FN array_initializer2, 3
    mov LV(1), rdi
    mov rbx, rsi
    mov r12, rdx
    mov r13, rcx
    cmp qword [r12+IN_FLEX], 0
    je .l
    mov rdi, r12
    mov rsi, rbx
    call init_flex
.l: mov rax, [r12+IN_TY]
    cmp r13, [rax+Y_ALEN]
    jge .d
    mov rdi, rbx
    call is_end
    test eax, eax
    jnz .d
    mov r14, rbx                ; start
    test r13, r13
    jz .f
    SKIPT rbx, ","
    mov rbx, rax
.f: JEQ rbx, "[", .back
    JEQ rbx, ".", .back
    lea rdi, LA(2)
    mov rsi, rbx
    mov rdx, [r12+IN_CHILD]
    mov rdx, [rdx+r13*8]
    call initializer2
    mov rbx, LV(2)
    inc r13
    jmp .l
.back:
    mov rax, LV(1)
    mov [rax], r14
    RET_
.d: mov rax, LV(1)
    mov [rax], rbx
    RET_

; struct_initializer1(&rest, tok, init)
FN struct_initializer1, 3
    mov LV(1), rdi
    mov r12, rdx
    SKIPT rsi, "{"
    mov rbx, rax
    mov rax, [r12+IN_TY]
    mov r13, [rax+Y_MEMBERS]
    mov LV(2), 1
.l: mov rdi, LV(1)
    mov rsi, rbx
    call consume_end
    test eax, eax
    jnz .d
    cmp LV(2), 0
    jne .f
    SKIPT rbx, ","
    mov rbx, rax
.f: mov LV(2), 0
    JNE_ rbx, ".", .nd
    lea rdi, LA(3)
    mov rsi, rbx
    mov rdx, [r12+IN_TY]
    call struct_designator
    mov r13, rax
    lea rdi, LA(3)
    mov rsi, LV(3)
    mov rdx, [r12+IN_CHILD]
    mov rcx, [r13+M_IDX]
    mov rdx, [rdx+rcx*8]
    call designation
    mov rbx, LV(3)
    mov r13, [r13+M_NEXT]
    jmp .l
.nd:test r13, r13
    jz .ex
    ; i campi di bit senza nome non prendono inizializzatori
    cmp qword [r13+M_NAME], 0
    jne .ok
    cmp qword [r13+M_ISBF], 0
    je .ok
    mov r13, [r13+M_NEXT]
    jmp .nd
.ok:lea rdi, LA(3)
    mov rsi, rbx
    mov rdx, [r12+IN_CHILD]
    mov rcx, [r13+M_IDX]
    mov rdx, [rdx+rcx*8]
    call initializer2
    mov rbx, LV(3)
    mov r13, [r13+M_NEXT]
    jmp .l
.ex:mov rdi, rbx
    call skip_excess_element
    mov rbx, rax
    jmp .l
.d: RET_

; struct_initializer2(&rest, tok, init, mem)
FN struct_initializer2, 3
    mov LV(1), rdi
    mov rbx, rsi
    mov r12, rdx
    mov r13, rcx
    mov LV(2), 1
.l: test r13, r13
    jz .d
    mov rdi, rbx
    call is_end
    test eax, eax
    jnz .d
    cmp qword [r13+M_NAME], 0
    jne .ok
    cmp qword [r13+M_ISBF], 0
    je .ok
    mov r13, [r13+M_NEXT]
    jmp .l
.ok:mov r14, rbx
    cmp LV(2), 0
    jne .f
    SKIPT rbx, ","
    mov rbx, rax
.f: mov LV(2), 0
    JEQ rbx, "[", .back
    JEQ rbx, ".", .back
    lea rdi, LA(3)
    mov rsi, rbx
    mov rdx, [r12+IN_CHILD]
    mov rcx, [r13+M_IDX]
    mov rdx, [rdx+rcx*8]
    call initializer2
    mov rbx, LV(3)
    mov r13, [r13+M_NEXT]
    jmp .l
.back:
    mov rax, LV(1)
    mov [rax], r14
    RET_
.d: mov rax, LV(1)
    mov [rax], rbx
    RET_

; union_initializer(&rest, tok, init)
FN union_initializer, 3
    mov LV(1), rdi
    mov rbx, rsi
    mov r12, rdx
    JNE_ rbx, "{", .nb
    JNE_ [rbx+T_NEXT], ".", .nb
    lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    mov rdx, [r12+IN_TY]
    call struct_designator
    mov [r12+IN_MEM], rax
    lea rdi, LA(2)
    mov rsi, LV(2)
    mov rdx, [r12+IN_CHILD]
    mov rcx, [rax+M_IDX]
    mov rdx, [rdx+rcx*8]
    call designation
    mov rbx, LV(2)
    lea rdi, LA(2)
    mov rsi, rbx
    LSTR rdx, ","
    call consume
    SKIPT LV(2), "}"
    mov rcx, LV(1)
    mov [rcx], rax
    RET_
.nb:mov rax, [r12+IN_TY]
    mov rax, [rax+Y_MEMBERS]
    mov [r12+IN_MEM], rax
    test rax, rax
    jz .empty
    JNE_ rbx, "{", .expr
    lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    mov rdx, [r12+IN_CHILD]
    mov rdx, [rdx]
    call initializer2
    lea rdi, LA(2)
    mov rsi, LV(2)
    LSTR rdx, ","
    call consume
    SKIPT LV(2), "}"
    mov rcx, LV(1)
    mov [rcx], rax
    RET_
.expr:
    ; una union inizializzata da un'altra union
    lea rdi, LA(2)
    mov rsi, rbx
    call assign
    mov r13, rax
    mov rdi, rax
    call add_type
    mov rax, [r13+N_TY]
    cmp qword [rax+Y_KIND], TY_UNION
    jne .first
    mov [r12+IN_EXPR], r13
    mov rax, LV(2)
    mov rcx, LV(1)
    mov [rcx], rax
    RET_
.first:
    mov rdi, LV(1)
    mov rsi, rbx
    mov rdx, [r12+IN_CHILD]
    mov rdx, [rdx]
    call initializer2
    RET_
.empty:
    ; union vuota: {}
    JNE_ rbx, "{", .first
    SKIPT [rbx+T_NEXT], "}"
    mov rcx, LV(1)
    mov [rcx], rax
    RET_

; initializer2(&rest, tok, init)
global initializer2
FN initializer2, 3
    mov LV(1), rdi
    mov rbx, rsi
    mov r12, rdx
    mov rax, [r12+IN_TY]
    mov r13, [rax+Y_KIND]
    cmp r13, TY_ARRAY
    jne .na
    cmp qword [rbx+T_KIND], TK_STR
    je .str
    ; "abc" fra graffe: { "abc" }
    JNE_ rbx, "{", .arr
    mov rax, [rbx+T_NEXT]
    cmp qword [rax+T_KIND], TK_STR
    jne .arr
    mov rcx, [r12+IN_TY]
    mov rcx, [rcx+Y_BASE]
    mov rdx, [rax+T_TY]
    mov rdx, [rdx+Y_BASE]
    mov rcx, [rcx+Y_SIZE]
    cmp rcx, [rdx+Y_SIZE]
    jne .arr
    mov rcx, [rax+T_NEXT]
    mov rdi, rcx
    push rax
    call is_end
    pop rcx
    test eax, eax
    jz .arr
    lea rdi, LA(2)
    mov rsi, rcx
    mov rdx, r12
    call string_initializer
    lea rdi, LA(2)
    mov rsi, LV(2)
    LSTR rdx, ","
    call consume
    SKIPT LV(2), "}"
    mov rcx, LV(1)
    mov [rcx], rax
    RET_
.str:
    mov rdi, LV(1)
    mov rsi, rbx
    mov rdx, r12
    call string_initializer
    RET_
.arr:
    JNE_ rbx, "{", .arr2
    mov rdi, LV(1)
    mov rsi, rbx
    mov rdx, r12
    call array_initializer1
    RET_
.arr2:
    mov rdi, LV(1)
    mov rsi, rbx
    mov rdx, r12
    xor ecx, ecx
    call array_initializer2
    RET_
.na:cmp r13, TY_STRUCT
    jne .ns
    JNE_ rbx, "{", .se
    mov rdi, LV(1)
    mov rsi, rbx
    mov rdx, r12
    call struct_initializer1
    RET_
.se:mov rdi, LV(1)
    mov rsi, rbx
    call assign
    mov r14, rax
    mov rdi, rax
    call add_type
    mov rax, [r14+N_TY]
    cmp qword [rax+Y_KIND], TY_STRUCT
    jne .se2
    mov [r12+IN_EXPR], r14
    RET_
.se2:
    mov rdi, LV(1)
    mov rsi, rbx
    mov rdx, r12
    mov rax, [r12+IN_TY]
    mov rcx, [rax+Y_MEMBERS]
    call struct_initializer2
    RET_
.ns:cmp r13, TY_UNION
    jne .scal
    mov rdi, LV(1)
    mov rsi, rbx
    mov rdx, r12
    call union_initializer
    RET_
.scal:
    JNE_ rbx, "{", .plain
    ; {} vuoto per uno scalare (C23/gcc): zero
    JNE_ [rbx+T_NEXT], "}", .sb
    mov rax, [rbx+T_NEXT]
    mov rax, [rax+T_NEXT]
    mov rcx, LV(1)
    mov [rcx], rax
    RET_
.sb:lea rdi, LA(2)
    mov rsi, [rbx+T_NEXT]
    mov rdx, r12
    call initializer2
    lea rdi, LA(2)
    mov rsi, LV(2)
    LSTR rdx, ","
    call consume
    SKIPT LV(2), "}"
    mov rcx, LV(1)
    mov [rcx], rax
    RET_
.plain:
    mov rdi, LV(1)
    mov rsi, rbx
    call assign
    mov [r12+IN_EXPR], rax
    RET_

; copy_struct_type(ty)
FN copy_struct_type, 2
    call copy_type
    mov rbx, rax
    mov LV(1), 0
    lea r12, LA(1)
    mov r13, [rbx+Y_MEMBERS]
.l: test r13, r13
    jz .d
    mov edi, M_SIZE
    call alloc
    mov rdi, rax
    mov rsi, r13
    mov ecx, M_SIZE / 8
    rep movsq
    mov qword [rax+M_NEXT], 0
    mov [r12+M_NEXT], rax
    mov r12, rax
    mov r13, [r13+M_NEXT]
    jmp .l
.d: mov rax, LV(1)
    mov [rbx+Y_MEMBERS], rax
    mov rax, rbx
    RET_

; initializer(&rest, tok, ty, &new_ty) -> init
FN initializer, 1
    mov r12, rdi
    mov rbx, rsi
    mov r13, rdx
    mov r14, rcx
    mov rdi, r13
    mov esi, 1
    call new_initializer
    mov r15, rax
    mov rdi, r12
    mov rsi, rbx
    mov rdx, r15
    call initializer2
    mov rax, [r13+Y_KIND]
    cmp rax, TY_STRUCT
    je .s
    cmp rax, TY_UNION
    jne .n
.s: cmp qword [r13+Y_FLEX], 0
    je .n
    cmp qword [r15+IN_EXPR], 0
    jne .n
    mov rdi, r13
    call copy_struct_type
    mov r13, rax
    mov rbx, [r13+Y_MEMBERS]
.l: cmp qword [rbx+M_NEXT], 0
    je .ld
    mov rbx, [rbx+M_NEXT]
    jmp .l
.ld:mov rax, [r15+IN_CHILD]
    mov rcx, [rbx+M_IDX]
    mov rax, [rax+rcx*8]
    mov rax, [rax+IN_TY]
    mov [rbx+M_TY], rax
    mov rax, [rax+Y_SIZE]
    test rax, rax
    jle .ld2
    add rax, [rbx+M_OFFSET]
    cmp rax, [r13+Y_SIZE]
    jle .ld2
    mov [r13+Y_SIZE], rax
.ld2:
    mov [r14], r13
    mov rax, r15
    RET_
.n: mov rax, [r15+IN_TY]
    mov [r14], rax
    mov rax, r15
    RET_

; init_desg_expr(desg, tok)
FN init_desg_expr, 0
    mov rbx, rdi
    mov r12, rsi
    mov rax, [rbx+ID_VAR]
    test rax, rax
    jz .n1
    mov rdi, rax
    mov rsi, r12
    call new_var_node
    RET_
.n1:mov rax, [rbx+ID_MEMBER]
    test rax, rax
    jz .n2
    mov rdi, [rbx+ID_NEXT]
    mov rsi, r12
    call init_desg_expr
    mov edi, ND_MEMBER
    mov rsi, rax
    mov rdx, r12
    call new_unary
    mov rcx, [rbx+ID_MEMBER]
    mov [rax+N_MEMBER], rcx
    RET_
.n2:mov rdi, [rbx+ID_NEXT]
    mov rsi, r12
    call init_desg_expr
    mov r13, rax
    mov rdi, [rbx+ID_IDX]
    mov rsi, r12
    call new_num
    mov rdi, r13
    mov rsi, rax
    mov rdx, r12
    call new_add
    mov edi, ND_DEREF
    mov rsi, rax
    mov rdx, r12
    call new_unary
    RET_

; create_lvar_init(init, ty, desg, tok)
FN create_lvar_init, 6
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    ; struct/union intera da un'espressione
    mov rax, [r12+Y_KIND]
    cmp rax, TY_STRUCT
    je .agg
    cmp rax, TY_UNION
    jne .na
.agg:
    cmp qword [rbx+IN_EXPR], 0
    jne .scal
    cmp rax, TY_UNION
    je .union
    jmp .struct
.na:cmp rax, TY_ARRAY
    jne .scal
    mov edi, ND_NULL_EXPR
    mov rsi, r14
    call new_node
    mov r15, rax
    mov LV(1), 0
.al:mov rax, LV(1)
    cmp rax, [r12+Y_ALEN]
    jge .ad
    ; desg2 = {desg, i} sullo stack
    sub rsp, ID_SIZE
    mov [rsp+ID_NEXT], r13
    mov [rsp+ID_IDX], rax
    mov qword [rsp+ID_MEMBER], 0
    mov qword [rsp+ID_VAR], 0
    mov rdi, [rbx+IN_CHILD]
    mov rdi, [rdi+rax*8]
    mov rsi, [r12+Y_BASE]
    mov rdx, rsp
    mov rcx, r14
    call create_lvar_init
    add rsp, ID_SIZE
    mov edi, ND_COMMA
    mov rsi, r15
    mov rdx, rax
    mov rcx, r14
    call new_binary
    mov r15, rax
    inc LV(1)
    jmp .al
.ad:mov rax, r15
    RET_
.struct:
    mov edi, ND_NULL_EXPR
    mov rsi, r14
    call new_node
    mov r15, rax
    mov rax, [r12+Y_MEMBERS]
    mov LV(1), rax
.sl:mov rax, LV(1)
    test rax, rax
    jz .ad
    sub rsp, ID_SIZE
    mov [rsp+ID_NEXT], r13
    mov qword [rsp+ID_IDX], 0
    mov [rsp+ID_MEMBER], rax
    mov qword [rsp+ID_VAR], 0
    mov rdi, [rbx+IN_CHILD]
    mov rcx, [rax+M_IDX]
    mov rdi, [rdi+rcx*8]
    mov rsi, [rax+M_TY]
    mov rdx, rsp
    mov rcx, r14
    call create_lvar_init
    add rsp, ID_SIZE
    mov edi, ND_COMMA
    mov rsi, r15
    mov rdx, rax
    mov rcx, r14
    call new_binary
    mov r15, rax
    mov rax, LV(1)
    mov rax, [rax+M_NEXT]
    mov LV(1), rax
    jmp .sl
.union:
    mov rax, [rbx+IN_MEM]
    test rax, rax
    jnz .u1
    mov rax, [r12+Y_MEMBERS]
    test rax, rax
    jnz .u1
    mov edi, ND_NULL_EXPR
    mov rsi, r14
    call new_node
    RET_
.u1:sub rsp, ID_SIZE
    mov [rsp+ID_NEXT], r13
    mov qword [rsp+ID_IDX], 0
    mov [rsp+ID_MEMBER], rax
    mov qword [rsp+ID_VAR], 0
    mov rdi, [rbx+IN_CHILD]
    mov rcx, [rax+M_IDX]
    mov rdi, [rdi+rcx*8]
    mov rsi, [rax+M_TY]
    mov rdx, rsp
    mov rcx, r14
    call create_lvar_init
    add rsp, ID_SIZE
    RET_
.scal:
    cmp qword [rbx+IN_EXPR], 0
    jne .s1
    mov edi, ND_NULL_EXPR
    mov rsi, r14
    call new_node
    RET_
.s1:mov rdi, r13
    mov rsi, r14
    call init_desg_expr
    mov edi, ND_ASSIGN
    mov rsi, rax
    mov rdx, [rbx+IN_EXPR]
    mov rcx, r14
    call new_binary
    RET_

; lvar_initializer(&rest, tok, var)
global lvar_initializer
FN lvar_initializer, 1
    mov r12, rdi
    mov rbx, rsi
    mov r13, rdx
    mov rdi, r12
    mov rsi, rbx
    mov rdx, [r13+O_TY]
    lea rcx, [r13+O_TY]
    call initializer
    mov r14, rax
    mov edi, ND_MEMZERO
    mov rsi, rbx
    call new_node
    mov [rax+N_VAR], r13
    mov r15, rax
    sub rsp, ID_SIZE
    mov qword [rsp+ID_NEXT], 0
    mov qword [rsp+ID_IDX], 0
    mov qword [rsp+ID_MEMBER], 0
    mov [rsp+ID_VAR], r13
    mov rdi, r14
    mov rsi, [r13+O_TY]
    mov rdx, rsp
    mov rcx, rbx
    call create_lvar_init
    add rsp, ID_SIZE
    mov edi, ND_COMMA
    mov rsi, r15
    mov rdx, rax
    mov rcx, rbx
    call new_binary
    RET_

; ---------------------------------------------------------------------------
; dati delle globali
; write_gvar_data(cur_rel, init, ty, buf, offset) -> ultimo rel
FN write_gvar_data, 4
    mov r15, rdi                ; cur
    mov rbx, rsi                ; init
    mov r12, rdx                ; ty
    mov r13, rcx                ; buf
    mov r14, r8                 ; offset
    test rbx, rbx
    jz .ret
    mov rax, [r12+Y_KIND]
    cmp rax, TY_ARRAY
    je .arr
    cmp rax, TY_STRUCT
    je .st
    cmp rax, TY_UNION
    je .un
    jmp .scal
.arr:
    cmp qword [rbx+IN_CHILD], 0
    je .ret
    mov LV(1), 0
.al:mov rax, LV(1)
    cmp rax, [r12+Y_ALEN]
    jge .ret
    mov rcx, [r12+Y_BASE]
    mov r8, [rcx+Y_SIZE]
    imul r8, rax
    add r8, r14
    mov rsi, [rbx+IN_CHILD]
    mov rsi, [rsi+rax*8]
    mov rdi, r15
    mov rdx, rcx
    mov rcx, r13
    call write_gvar_data
    mov r15, rax
    inc LV(1)
    jmp .al
.st:cmp qword [rbx+IN_EXPR], 0
    jne .aggexpr
    cmp qword [rbx+IN_CHILD], 0
    je .ret
    mov rax, [r12+Y_MEMBERS]
    mov LV(1), rax
.sl:mov rax, LV(1)
    test rax, rax
    jz .ret
    mov rsi, [rbx+IN_CHILD]
    mov rcx, [rax+M_IDX]
    mov rsi, [rsi+rcx*8]
    cmp qword [rax+M_ISBF], 0
    jne .bf
    mov r8, [rax+M_OFFSET]
    add r8, r14
    mov rdi, r15
    mov rdx, [rax+M_TY]
    mov rcx, r13
    call write_gvar_data
    mov r15, rax
    jmp .sn
.bf:mov rdi, [rsi+IN_EXPR]
    test rdi, rdi
    jz .sn
    call eval
    mov rcx, LV(1)
    mov LV(2), rcx
    ; maschera
    mov r8, [rcx+M_BITW]
    mov rdx, 1
    mov r9, rcx
    mov ecx, r8d
    shl rdx, cl
    dec rdx
    cmp r8, 64
    jb .bm
    mov rdx, -1
.bm:and rax, rdx
    mov ecx, [r9+M_BITOFF]
    shl rax, cl
    mov rdi, [r9+M_OFFSET]
    add rdi, r14
    add rdi, r13
    mov rcx, [r9+M_TY]
    mov rcx, [rcx+Y_SIZE]
    ; or byte per byte
.bo:test rcx, rcx
    jz .sn
    or [rdi], al
    shr rax, 8
    inc rdi
    dec rcx
    jmp .bo
.sn:mov rax, LV(1)
    mov rax, [rax+M_NEXT]
    mov LV(1), rax
    jmp .sl
.un:cmp qword [rbx+IN_EXPR], 0
    jne .aggexpr
    mov rax, [rbx+IN_MEM]
    test rax, rax
    jz .ret
    mov rsi, [rbx+IN_CHILD]
    mov rcx, [rax+M_IDX]
    mov rsi, [rsi+rcx*8]
    mov rdi, r15
    mov rdx, [rax+M_TY]
    mov rcx, r13
    mov r8, r14
    call write_gvar_data
    mov r15, rax
    jmp .ret
.aggexpr:
    ; struct da un letterale composto globale: copia i suoi dati
    mov rax, [rbx+IN_EXPR]
.ag1:cmp qword [rax+N_KIND], ND_COMMA
    jne .ag2
    mov rax, [rax+N_RHS]
    jmp .ag1
.ag2:cmp qword [rax+N_KIND], ND_VAR
    jne .notc
    mov rax, [rax+N_VAR]
    cmp qword [rax+O_LOCAL], 0
    jne .notc
    mov rsi, [rax+O_INIT]
    test rsi, rsi
    jz .ret
    lea rdi, [r13+r14]
    mov rcx, [r12+Y_SIZE]
    rep movsb
    jmp .ret
.notc:
    mov rax, [rbx+IN_EXPR]
    ERRT [rax+N_TOK], "inizializzatore non costante"
.scal:
    mov rdi, [rbx+IN_EXPR]
    test rdi, rdi
    jz .ret
    mov rax, [r12+Y_KIND]
    cmp rax, TY_FLOAT
    je .fl
    cmp rax, TY_DOUBLE
    je .db
    cmp rax, TY_LDOUBLE
    je .ld
    mov LV(2), 0
    lea rsi, LA(2)
    call eval2
    cmp LV(2), 0
    jne .rel
    lea rdi, [r13+r14]
    mov rcx, [r12+Y_SIZE]
.wb:test rcx, rcx
    jz .ret
    mov [rdi], al
    shr rax, 8
    inc rdi
    dec rcx
    jmp .wb
.rel:
    mov LV(3), rax
    mov edi, R_SIZE
    call alloc
    mov [rax+R_OFFSET], r14
    mov rcx, LV(2)
    mov [rax+R_LABEL], rcx
    mov rcx, LV(3)
    mov [rax+R_ADDEND], rcx
    mov [r15+R_NEXT], rax
    mov r15, rax
    jmp .ret
.fl:call eval_double
    fstp dword [r13+r14]
    jmp .ret
.db:call eval_double
    fstp qword [r13+r14]
    jmp .ret
.ld:call eval_double
    fstp tword [r13+r14]
.ret:
    mov rax, r15
    RET_

; gvar_initializer(&rest, tok, var)
global gvar_initializer
FN gvar_initializer, 2
    mov r12, rdi
    mov rbx, rsi
    mov r13, rdx
    mov rdi, r12
    mov rsi, rbx
    mov rdx, [r13+O_TY]
    lea rcx, [r13+O_TY]
    call initializer
    mov r14, rax
    mov rax, [r13+O_TY]
    mov rdi, [rax+Y_SIZE]
    test rdi, rdi
    jg .a
    mov edi, 1
.a: call alloc
    mov [r13+O_INIT], rax
    mov LV(1), 0                ; testa (R_NEXT = 0)
    lea rdi, LA(1)
    mov rsi, r14
    mov rdx, [r13+O_TY]
    mov rcx, rax
    xor r8d, r8d
    call write_gvar_data
    mov rax, LV(1)
    mov [r13+O_REL], rax
    RET_

; ---------------------------------------------------------------------------
; espressioni costanti
global eval, eval2, eval_double, is_const_expr, const_expr
eval:
    xor esi, esi
; eval2(node, &label) -> rax
FN eval2, 3
    mov rbx, rdi
    mov r12, rsi
    call add_type
    mov rdi, [rbx+N_TY]
    call is_flonum
    test eax, eax
    jz .int
    mov rdi, rbx
    call eval_double
    sub rsp, 16
    fisttp qword [rsp]
    pop rax
    pop rcx
    RET_
.int:
    mov rax, [rbx+N_KIND]
    cmp rax, ND_ADD
    je .add
    cmp rax, ND_SUB
    je .sub
    cmp rax, ND_MUL
    je .mul
    cmp rax, ND_DIV
    je .div
    cmp rax, ND_MOD
    je .mod
    cmp rax, ND_NEG
    je .neg
    cmp rax, ND_BITAND
    je .and
    cmp rax, ND_BITOR
    je .or
    cmp rax, ND_BITXOR
    je .xor
    cmp rax, ND_SHL
    je .shl
    cmp rax, ND_SHR
    je .shr
    cmp rax, ND_EQ
    je .eq
    cmp rax, ND_NE
    je .ne
    cmp rax, ND_LT
    je .lt
    cmp rax, ND_LE
    je .le
    cmp rax, ND_COND
    je .cond
    cmp rax, ND_COMMA
    je .comma
    cmp rax, ND_NOT
    je .not
    cmp rax, ND_BITNOT
    je .bitnot
    cmp rax, ND_LOGAND
    je .land
    cmp rax, ND_LOGOR
    je .lor
    cmp rax, ND_CAST
    je .cast
    cmp rax, ND_ADDR
    je .addr
    cmp rax, ND_LABEL_VAL
    je .lval
    cmp rax, ND_MEMBER
    je .member
    cmp rax, ND_VAR
    je .var
    cmp rax, ND_NUM
    je .num
    cmp rax, ND_BUILTIN
    je .builtin
.notc:
    ERRT [rbx+N_TOK], "non e' una costante calcolabile durante la compilazione"
; operazioni a due operandi: LV(1) = sinistro, rax = destro
%macro BIN 0
    mov rdi, [rbx+N_LHS]
    call eval
    mov LV(1), rax
    mov rdi, [rbx+N_RHS]
    call eval
    mov rcx, rax
    mov rax, LV(1)
%endmacro
.add:
    mov rdi, [rbx+N_LHS]
    mov rsi, r12
    call eval2
    mov LV(1), rax
    mov rdi, [rbx+N_RHS]
    call eval
    add rax, LV(1)
    RET_
.sub:
    mov rdi, [rbx+N_LHS]
    mov rsi, r12
    call eval2
    mov LV(1), rax
    mov rdi, [rbx+N_RHS]
    call eval
    mov rcx, rax
    mov rax, LV(1)
    sub rax, rcx
    RET_
.mul:
    BIN
    imul rax, rcx
    RET_
.div:
    BIN
    test rcx, rcx
    jz .div0
    mov rdx, [rbx+N_TY]
    cmp qword [rdx+Y_UNS], 0
    jne .divu
    cmp rcx, -1
    je .divm1
    cqo
    idiv rcx
    RET_
.divm1:
    neg rax
    RET_
.divu:
    xor edx, edx
    div rcx
    RET_
.div0:
    ERRT [rbx+N_TOK], "divisione per zero in una costante"
.mod:
    BIN
    test rcx, rcx
    jz .div0
    mov rdx, [rbx+N_TY]
    cmp qword [rdx+Y_UNS], 0
    jne .modu
    cmp rcx, -1
    je .mod0
    cqo
    idiv rcx
    mov rax, rdx
    RET_
.mod0:
    xor eax, eax
    RET_
.modu:
    xor edx, edx
    div rcx
    mov rax, rdx
    RET_
.neg:
    mov rdi, [rbx+N_LHS]
    call eval
    neg rax
    jmp .trunc
.and:
    BIN
    and rax, rcx
    RET_
.or:
    BIN
    or rax, rcx
    RET_
.xor:
    BIN
    xor rax, rcx
    RET_
.shl:
    BIN
    shl rax, cl
    jmp .trunc
.shr:
    BIN
    mov rdx, [rbx+N_TY]
    cmp qword [rdx+Y_UNS], 0
    je .sar
    cmp qword [rdx+Y_SIZE], 8
    je .shr8
    mov eax, eax
.shr8:
    shr rax, cl
    RET_
.sar:
    sar rax, cl
    RET_
.eq:BIN
    cmp rax, rcx
    sete al
    movzx eax, al
    RET_
.ne:BIN
    cmp rax, rcx
    setne al
    movzx eax, al
    RET_
.lt:BIN
    mov rdx, [rbx+N_LHS]
    mov rdx, [rdx+N_TY]
    cmp qword [rdx+Y_UNS], 0
    jne .ltu
    cmp rax, rcx
    setl al
    movzx eax, al
    RET_
.ltu:
    cmp rax, rcx
    setb al
    movzx eax, al
    RET_
.le:BIN
    mov rdx, [rbx+N_LHS]
    mov rdx, [rdx+N_TY]
    cmp qword [rdx+Y_UNS], 0
    jne .leu
    cmp rax, rcx
    setle al
    movzx eax, al
    RET_
.leu:
    cmp rax, rcx
    setbe al
    movzx eax, al
    RET_
.cond:
    mov rdi, [rbx+N_COND]
    call eval_cond
    test rax, rax
    jz .celse
    mov rdi, [rbx+N_THEN]
    mov rsi, r12
    call eval2
    RET_
.celse:
    mov rdi, [rbx+N_ELS]
    mov rsi, r12
    call eval2
    RET_
.comma:
    mov rdi, [rbx+N_RHS]
    mov rsi, r12
    call eval2
    RET_
.not:
    mov rdi, [rbx+N_LHS]
    call eval_cond
    test rax, rax
    sete al
    movzx eax, al
    RET_
.bitnot:
    mov rdi, [rbx+N_LHS]
    call eval
    not rax
    jmp .trunc
.land:
    mov rdi, [rbx+N_LHS]
    call eval_cond
    test rax, rax
    jz .r0
    mov rdi, [rbx+N_RHS]
    call eval_cond
    test rax, rax
    setnz al
    movzx eax, al
    RET_
.lor:
    mov rdi, [rbx+N_LHS]
    call eval_cond
    test rax, rax
    jnz .r1
    mov rdi, [rbx+N_RHS]
    call eval_cond
    test rax, rax
    setnz al
    movzx eax, al
    RET_
.r0:xor eax, eax
    RET_
.r1:mov eax, 1
    RET_
.cast:
    mov rdi, [rbx+N_LHS]
    mov rsi, r12
    call eval2
    mov rdx, [rbx+N_TY]
    cmp qword [rdx+Y_KIND], TY_BOOL
    jne .trunc
    ; a _Bool: 0 o 1 (un puntatore a una globale e' vero)
    test r12, r12
    jz .cb
    cmp qword [r12], 0
    je .cb
    mov qword [r12], 0
    mov eax, 1
    RET_
.cb:test rax, rax
    setnz al
    movzx eax, al
    RET_
.trunc:
    ; tronca al tipo del nodo
    mov rdx, [rbx+N_TY]
    mov rdi, rdx
    push rax
    call is_integer
    mov rdx, rdi
    mov ecx, eax
    pop rax
    test ecx, ecx
    jz .tr
    mov rcx, [rdx+Y_SIZE]
    cmp qword [rdx+Y_UNS], 0
    jne .tru
    cmp rcx, 1
    jne .t2
    movsx rax, al
    RET_
.t2:cmp rcx, 2
    jne .t4
    movsx rax, ax
    RET_
.t4:cmp rcx, 4
    jne .tr
    movsxd rax, eax
    RET_
.tru:
    cmp rcx, 1
    jne .u2
    movzx eax, al
    RET_
.u2:cmp rcx, 2
    jne .u4
    movzx eax, ax
    RET_
.u4:cmp rcx, 4
    jne .tr
    mov eax, eax
.tr:RET_
.addr:
    mov rdi, [rbx+N_LHS]
    mov rsi, r12
    call eval_rval
    RET_
.lval:
    test r12, r12
    jz .notc
    lea rax, [rbx+N_ULABEL]
    mov [r12], rax
    xor eax, eax
    RET_
.member:
    test r12, r12
    jz .notc
    mov rax, [rbx+N_TY]
    cmp qword [rax+Y_KIND], TY_ARRAY
    jne .notc
    mov rdi, [rbx+N_LHS]
    mov rsi, r12
    call eval_rval
    mov rcx, [rbx+N_MEMBER]
    add rax, [rcx+M_OFFSET]
    RET_
.var:
    test r12, r12
    jz .notc
    mov rax, [rbx+N_VAR]
    cmp qword [rax+O_LOCAL], 0
    jne .notc
    mov rcx, [rax+O_TY]
    mov rcx, [rcx+Y_KIND]
    cmp rcx, TY_ARRAY
    je .v1
    cmp rcx, TY_FUNC
    jne .notc
.v1:lea rax, [rax+O_NAME]
    mov [r12], rax
    xor eax, eax
    RET_
.num:
    mov rax, [rbx+N_VAL]
    RET_
.builtin:
    ; __builtin_constant_p e simili gia' risolti; gli altri non sono costanti
    cmp qword [rbx+N_VAL], BI_EXPECT
    jne .notc
    mov rdi, [rbx+N_LHS]
    mov rsi, r12
    call eval2
    RET_

; eval_cond(node): valore di verita' (anche per i numeri con la virgola)
eval_cond:
    push rbx
    mov rbx, rdi
    call add_type
    mov rdi, [rbx+N_TY]
    call is_flonum
    test eax, eax
    jz .i
    mov rdi, rbx
    call eval_double
    fldz
    fucomip st0, st1
    fstp st0
    setne al
    setp cl
    or al, cl
    movzx eax, al
    pop rbx
    ret
.i: mov rdi, rbx
    call eval
    pop rbx
    ret

; eval_rval(node, &label)
FN eval_rval, 0
    mov rbx, rdi
    mov r12, rsi
    mov rax, [rbx+N_KIND]
    cmp rax, ND_VAR
    je .var
    cmp rax, ND_DEREF
    je .deref
    cmp rax, ND_MEMBER
    je .mem
    cmp rax, ND_COMMA
    je .comma
    ERRT [rbx+N_TOK], "inizializzatore non valido"
.var:
    mov rax, [rbx+N_VAR]
    cmp qword [rax+O_LOCAL], 0
    jne .nc
    test r12, r12
    jz .nc
    lea rax, [rax+O_NAME]
    mov [r12], rax
    xor eax, eax
    RET_
.nc:ERRT [rbx+N_TOK], "non e' una costante calcolabile durante la compilazione"
.deref:
    mov rdi, [rbx+N_LHS]
    mov rsi, r12
    call eval2
    RET_
.mem:
    mov rdi, [rbx+N_LHS]
    mov rsi, r12
    call eval_rval
    mov rcx, [rbx+N_MEMBER]
    add rax, [rcx+M_OFFSET]
    RET_
.comma:
    mov rdi, [rbx+N_RHS]
    mov rsi, r12
    call eval_rval
    RET_

; is_const_expr(node)
FN is_const_expr, 0
    mov rbx, rdi
    call add_type
    mov rax, [rbx+N_KIND]
    cmp rax, ND_ADD
    je .bin
    cmp rax, ND_SUB
    je .bin
    cmp rax, ND_MUL
    je .bin
    cmp rax, ND_DIV
    je .div
    cmp rax, ND_MOD
    je .div
    cmp rax, ND_BITAND
    je .bin
    cmp rax, ND_BITOR
    je .bin
    cmp rax, ND_BITXOR
    je .bin
    cmp rax, ND_SHL
    je .bin
    cmp rax, ND_SHR
    je .bin
    cmp rax, ND_EQ
    je .bin
    cmp rax, ND_NE
    je .bin
    cmp rax, ND_LT
    je .bin
    cmp rax, ND_LE
    je .bin
    cmp rax, ND_LOGAND
    je .land
    cmp rax, ND_LOGOR
    je .lor
    cmp rax, ND_COND
    je .cond
    cmp rax, ND_COMMA
    je .comma
    cmp rax, ND_NEG
    je .un
    cmp rax, ND_NOT
    je .un
    cmp rax, ND_BITNOT
    je .un
    cmp rax, ND_CAST
    je .cast
    cmp rax, ND_NUM
    je .y
.n: xor eax, eax
    RET_
.y: mov eax, 1
    RET_
.cast:
    ; solo verso tipi numerici
    mov rdi, [rbx+N_TY]
    call is_numeric
    test eax, eax
    jz .n
    jmp .un
.div:
    mov rdi, [rbx+N_RHS]
    call is_const_expr
    test eax, eax
    jz .n
    mov rdi, [rbx+N_RHS]
    mov rax, [rdi+N_TY]
    push rdi
    mov rdi, rax
    call is_integer
    pop rdi
    test eax, eax
    jz .bin
    call eval
    test rax, rax
    jz .n
.bin:
    mov rdi, [rbx+N_LHS]
    call is_const_expr
    test eax, eax
    jz .n
    mov rdi, [rbx+N_RHS]
    call is_const_expr
    RET_
.land:
    mov rdi, [rbx+N_LHS]
    call is_const_expr
    test eax, eax
    jz .n
    mov rdi, [rbx+N_LHS]
    call eval_cond
    test rax, rax
    jz .y
    mov rdi, [rbx+N_RHS]
    call is_const_expr
    RET_
.lor:
    mov rdi, [rbx+N_LHS]
    call is_const_expr
    test eax, eax
    jz .n
    mov rdi, [rbx+N_LHS]
    call eval_cond
    test rax, rax
    jnz .y
    mov rdi, [rbx+N_RHS]
    call is_const_expr
    RET_
.cond:
    mov rdi, [rbx+N_COND]
    call is_const_expr
    test eax, eax
    jz .n
    mov rdi, [rbx+N_COND]
    call eval_cond
    mov rdi, [rbx+N_THEN]
    test rax, rax
    jnz .c1
    mov rdi, [rbx+N_ELS]
.c1:call is_const_expr
    RET_
.comma:
    mov rdi, [rbx+N_RHS]
    call is_const_expr
    RET_
.un:mov rdi, [rbx+N_LHS]
    call is_const_expr
    RET_

; const_expr(&rest, tok)
FN const_expr, 0
    call conditional
    mov rdi, rax
    call eval
    RET_

; eval_double(node) -> st0
section .bss
ed_tmp: resq 2
section .text
FN eval_double, 2
    mov rbx, rdi
    call add_type
    mov rdi, [rbx+N_TY]
    call is_integer
    test eax, eax
    jnz .int
    cmp qword [rbx+N_TY], 0
    je .bad
    mov rax, [rbx+N_TY]
    cmp qword [rax+Y_KIND], TY_PTR
    je .int
    mov rax, [rbx+N_KIND]
    cmp rax, ND_ADD
    je .add
    cmp rax, ND_SUB
    je .sub
    cmp rax, ND_MUL
    je .mul
    cmp rax, ND_DIV
    je .div
    cmp rax, ND_NEG
    je .neg
    cmp rax, ND_COND
    je .cond
    cmp rax, ND_COMMA
    je .comma
    cmp rax, ND_CAST
    je .cast
    cmp rax, ND_NUM
    je .num
    cmp rax, ND_BUILTIN
    je .bi
.bad:
    ERRT [rbx+N_TOK], "non e' una costante calcolabile durante la compilazione"
.int:
    mov rdi, rbx
    call eval
    mov LV(1), rax
    fild LV(1)
    mov rcx, [rbx+N_TY]
    cmp qword [rcx+Y_UNS], 0
    je .ret
    test rax, rax
    jns .ret
    ; senza segno oltre 2^63: aggiunge 2^64
    mov dword LA(2), 0x5f800000
    fadd dword LA(2)
    jmp .ret
%macro BINF 0
    mov rdi, [rbx+N_LHS]
    call eval_double
    fstp tword LA(2)
    mov rdi, [rbx+N_RHS]
    call eval_double
    fld tword LA(2)
%endmacro
.add:
    BINF
    faddp st1, st0
    jmp .round
.sub:
    BINF
    fsubrp st1, st0
    jmp .round
.mul:
    BINF
    fmulp st1, st0
    jmp .round
.div:
    BINF
    fdivrp st1, st0
    jmp .round
.neg:
    mov rdi, [rbx+N_LHS]
    call eval_double
    fchs
    jmp .ret
.cond:
    mov rdi, [rbx+N_COND]
    call eval_cond
    mov rdi, [rbx+N_THEN]
    test rax, rax
    jnz .c1
    mov rdi, [rbx+N_ELS]
.c1:call eval_double
    jmp .ret
.comma:
    mov rdi, [rbx+N_RHS]
    call eval_double
    jmp .ret
.cast:
    mov rdi, [rbx+N_LHS]
    call eval_double
    jmp .round
.num:
    fld tword [rbx+N_FVAL]
    jmp .ret
.bi:
    cmp qword [rbx+N_VAL], BI_INF
    jne .bi2
    fld1
    fldz
    fdivp st1, st0
    jmp .ret
.bi2:
    cmp qword [rbx+N_VAL], BI_NAN
    jne .bad
    fldz
    fldz
    fdivp st1, st0
    jmp .ret
.round:
    ; arrotonda al tipo del nodo (float o double)
    mov rax, [rbx+N_TY]
    mov rax, [rax+Y_KIND]
    cmp rax, TY_FLOAT
    jne .r2
    fstp dword LA(2)
    fld dword LA(2)
    jmp .ret
.r2:cmp rax, TY_DOUBLE
    jne .ret
    fstp qword LA(2)
    fld qword LA(2)
.ret:
    RET_
