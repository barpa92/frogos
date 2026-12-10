; =============================================================================
;  Girino - jseval.asm: l'interprete
;  Si visita l'albero (ev_* per le espressioni, ex_* per le istruzioni).
;  Le eccezioni sono "salti lunghi": try apre un record sulla pila, throw
;  ripristina la pila e salta li' (nessun controllo dopo ogni chiamata).
;  Memoria: tutto nell'arena della pagina, che si svuota cambiando pagina
;  (niente garbage collector: ottimo per pagine, non per programmi eterni).
; =============================================================================
bits 64
%include "g.inc"
%include "js.inc"

extern fast_tab
extern px_call, gc_blk_cap, galloc_str, concat_needs_merge
extern gc_free_last, galloc, palloc, str_new, str_from_c, str_concat, intern_c, intern_str, intern_bytes
extern def_accessor
extern obj_new, arr_new, arr_push, obj_find, obj_get, obj_put, get_member, set_member
extern get_index, set_index, to_string, to_number, to_bool, js_typeof, strict_eq, loose_eq
extern js_cmp, js_add, num_to_str, key_from_value, obj_delete, native_new, arr_get, num_is_int
extern global_obj, proto_object, proto_function, proto_array, proto_string, proto_error
extern perm_alloc, big_any, big_binop, big_unary, big_from_lit, is_big
global binop_nobig, throw_syntax_rt
extern k_length, k_prototype, k_constructor, k_name, k_message, str_undefined, str_empty, k_next, k_done, k_value, sym_iterator, sym_asynciter
extern lx_beg, lx_end, tok_start
extern js_parse_program, js_parse_init, kw, lx_line, js_val_init, str_eq_js
extern console_write, hook_get, hook_in, page_ptr

section .bss
global handler_top, exc_val, ret_val, call_depth, global_scope, cur_scope_hint
handler_top:    resq 1
exc_val:        resq 1
ret_val:        resq 1
call_depth:     resq 1
sb_val:         resq 1          ; s += x: la stringa che cresce sul posto (nessun altro la conosce)
sb_slot:        resq 1          ; ...e la coppia (nome, valore) dell'ambiente che la contiene
with_pair:      resq 2          ; coppia provvisoria (nome, valore) per i nomi trovati in un with
with_obj:       resq 1
k_ne:           resq 1
k_hasinst:      resq 1
k_retkw:        resq 1
eval_scope:     resq 1          ; dove gira il codice dell'eval diretto in corso (valore di completamento)
k_evalname:     resq 1
direct_eval_scope: resq 1    ; eval diretto: l'ambiente di chi chiama (lo consuma nat_eval)          ; la chiave nascosta "\x01ne" (elenco delle non enumerabili)
global_scope:   resq 1
cur_scope_hint: resq 1
keys_all:       resb 1          ; collect_keys: 1 = anche le non enumerabili
alignb 8
disp_tab:       resq 64
msgbuf:         resb 512

section .rodata
align 8
two32:      dq 4294967296.0
c_typeerror: db "TypeError", 0
c_referror: db "ReferenceError", 0
c_syntaxerror: db "SyntaxError", 0
c_rangeerror: db "RangeError", 0
c_error:    db "Error", 0
m_readprops: db "Cannot read properties of ", 0
m_setprops: db "Cannot set properties of ", 0
m_setting:  db " (setting '", 0
m_reading:  db " (reading '", 0
m_instproto: db "Function has non-object prototype in instanceof check", 0
m_close:    db "')", 0
m_undefined: db "undefined", 0
m_null:     db "null", 0
m_notdef:   db " is not defined", 0
m_notfunc:  db " is not a function", 0
m_const:    db "Assignment to constant variable.", 0
m_stack:    db "Maximum call stack size exceeded", 0
m_notiter:  db "value is not iterable", 0
m_nonobj:   db "Cannot convert undefined or null to object", 0
m_instof:   db "Right-hand side of 'instanceof' is not callable", 0
m_inop:     db "Cannot use 'in' operator on a non-object", 0
m_uncaught: db "Uncaught ", 0
m_trthrow: db "throw: ", 0
m_atline:   db " (riga ", 0
m_paren:    db ")", 0
m_near:     db ", vicino a: ", 0
m_near2:    db ")", 0
c_this:     db "this", 0

section .text
global js_stack_top, stack_saved, cur_gen, gen_reg, scope_free, js_throw, throw_type, throw_type_key, throw_syntax, throw_ref, throw_range, throw_error_msg
global make_error, scope_new, scope_define, get_var, set_var, call_function, run_protected
global eval, exec, exec_list, report_exception, report_prefixed, trace_calls
global to_str_hook_native, make_closure, lookup_this, iterate_to_array, has_property, to_int32
global scope_find_local, fn_prototype_get, throw_type_set, keys_all
global live_scope, has_property
global collect_keys, parse_index, fmod_d, copy_props, js_run_script, js_call_safe, js_page_init, instance_of, throw_not_function_str, pow_d, fn_prototype, binop_apply, new_flag, scope_find, get_var_soft

; ============================================================================
;  Eccezioni
; ============================================================================
; js_throw: rdi = valore. Non ritorna: salta all'ultimo try aperto.
js_throw:
    mov [exc_val], rdi
    cmp byte [js_trace], 1
    jne .nt
    mov byte [js_trace], 2          ; niente tracce dentro la traccia
    push rdi
    mov rsi, [handler_top]
    lea rdx, [m_trthrow]
    call report_prefixed
    call trace_calls
    pop rdi
    mov byte [js_trace], 1
.nt:
    mov rsp, [handler_top]
    test rsp, rsp
    jz .nohandler
    mov rax, [rsp]
    mov [handler_top], rax
    jmp [rsp + 8]
.nohandler:
    mov edi, 70
    SYS 231

; run_protected: rdi = funzione, rsi = argomento 1, rdx = argomento 2
; -> eax = esito (X_*), edx = 1 se e' stata lanciata un'eccezione (valore in exc_val)
run_protected:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 32                 ; record: precedente, ripresa, profondita'
    mov rax, [handler_top]
    mov [rsp], rax
    lea rax, [rel .caught]
    mov [rsp + 8], rax
    mov rax, [call_depth]
    mov [rsp + 16], rax
    mov [handler_top], rsp
    mov rax, rdi
    mov rdi, rsi
    mov rsi, rdx
    call rax
    mov rcx, [rsp]
    mov [handler_top], rcx
    xor edx, edx
    jmp .out
.caught:
    mov rax, [rsp + 16]
    mov [call_depth], rax
    xor eax, eax
    mov edx, 1
.out:
    add rsp, 32
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; make_error: rdi = nome (stringa C), rsi = messaggio (stringa C) -> rax = valore oggetto errore
make_error:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    call intern_c
    mov rdi, [global_obj]
    mov rsi, rax
    call obj_find
    mov rdi, [proto_error]
    test rax, rax
    jz .mk
    mov rax, [rax + 8]
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .mk
    mov rcx, PTR_MASK
    and rax, rcx
    mov rdi, rax
    call fn_prototype
    mov rdi, rax
.mk:
    call obj_new
    mov dword [rax + O_CLASS], C_ERROR
    push rax
    mov rdi, rbx
    call intern_c
    mov rdx, STR_TAG
    or rdx, rax
    mov rdi, [rsp]
    mov rsi, [k_name]
    call obj_put
    mov rdi, r12
    call str_from_c
    mov rdx, STR_TAG
    or rdx, rax
    mov rdi, [rsp]
    mov rsi, [k_message]
    call obj_put
    pop rax
    mov rcx, OBJ_TAG
    or rax, rcx
    pop r12
    pop rbx
    ret

; throw_error_msg: rdi = nome, rsi = messaggio (C): crea e lancia
throw_error_msg:
    call make_error
    mov rdi, rax
    jmp js_throw

throw_type:                     ; rdi = messaggio (C)
    mov rsi, rdi
    lea rdi, [c_typeerror]
    jmp throw_error_msg

throw_range:
    mov rsi, rdi
    lea rdi, [c_rangeerror]
    jmp throw_error_msg

throw_syntax_rt:                ; SyntaxError durante l'esecuzione (senza riga)
    mov rsi, rdi
    lea rdi, [c_syntaxerror]
    jmp throw_error_msg
m_noinit:   db "Missing initializer in destructuring declaration", 0

; throw_syntax: rdi = messaggio (C): aggiunge la riga
throw_syntax:
    push rbx
    mov rbx, rdi
    lea rdi, [msgbuf]
    mov rsi, rbx
    call copy_c
    lea rsi, [m_atline]
    call copy_c
    mov rax, [lx_line]
    call put_dec
    lea rsi, [m_near]           ; il testo intorno: con il codice minificato
    call copy_c                 ; la riga sola non basta
    mov rsi, [tok_start]
    sub rsi, 40
    cmp rsi, [lx_beg]
    jae .s1
    mov rsi, [lx_beg]
.s1:
    mov rcx, [tok_start]
    add rcx, 40
    cmp rcx, [lx_end]
    jbe .s2
    mov rcx, [lx_end]
.s2:
    cmp rsi, rcx
    jae .s4
    mov al, [rsi]
    inc rsi
    cmp al, ' '
    jae .s3
    mov al, ' '
.s3:
    mov [rdi], al
    inc rdi
    jmp .s2
.s4:
    lea rsi, [m_near2]
    call copy_c
    mov rsi, [script_url_c]     ; in quale script (se si sa)
    test rsi, rsi
    jz .s6
    mov byte [rdi], ' '
    inc rdi
    mov ecx, 160
.s5:
    mov al, [rsi]
    test al, al
    jz .s5e
    mov [rdi], al
    inc rsi
    inc rdi
    dec ecx
    jnz .s5
.s5e:
    mov byte [rdi], 0
.s6:
    lea rdi, [c_syntaxerror]
    lea rsi, [msgbuf]
    pop rbx
    jmp throw_error_msg

; copy_c: rdi = destinazione, rsi = stringa C -> rdi alla fine (sul terminatore)
copy_c:
    mov al, [rsi]
    mov [rdi], al
    test al, al
    jz .r
    inc rsi
    inc rdi
    jmp copy_c
.r:
    ret

; put_dec: rdi = destinazione, rax = numero -> rdi dopo le cifre, terminatore scritto
put_dec:
    push rbx
    lea rbx, [msgbuf + 400]
    mov rcx, 10
    mov r8, rbx
.l:
    xor edx, edx
    div rcx
    add dl, '0'
    dec rbx
    mov [rbx], dl
    test rax, rax
    jnz .l
.c:
    mov al, [rbx]
    mov [rdi], al
    inc rbx
    inc rdi
    cmp rbx, r8
    jb .c
    mov byte [rdi], 0
    pop rbx
    ret

; throw_type_key: rdi = chiave (stringa), il valore letto era undefined/null (rdx non serve)
; throw_type_set: come throw_type_key, per una scrittura ("Cannot set properties of ...")
throw_type_set:
    push rbx
    mov rbx, rdi
    lea rdi, [msgbuf]
    lea rsi, [m_setprops]
    call copy_c
    lea rsi, [m_undefined]
    mov rax, V_NULL
    cmp rdx, rax
    jne .cp
    lea rsi, [m_null]
.cp:
    call copy_c
    lea rsi, [m_setting]
    jmp throw_type_key.key
throw_type_key:
    push rbx
    mov rbx, rdi
    lea rdi, [msgbuf]
    lea rsi, [m_readprops]
    call copy_c
    lea rsi, [m_undefined]
    mov rax, V_NULL
    cmp rdx, rax
    jne .cp
    lea rsi, [m_null]
.cp:
    call copy_c
    lea rsi, [m_reading]
.key:
    call copy_c
    mov rcx, [rbx + JS_LEN]
    mov ecx, [rbx + JS_LEN]
    lea rsi, [rbx + JS_DATA]
    rep movsb
    mov byte [rdi], 0
    lea rsi, [m_close]
    call copy_c
    lea rdi, [msgbuf]
    pop rbx
    jmp throw_type

; throw_ref: rdi = nome (stringa) -> ReferenceError "x is not defined"
throw_ref:
    mov rbx, rdi
    lea rdi, [msgbuf]
    mov ecx, [rbx + JS_LEN]
    lea rsi, [rbx + JS_DATA]
    rep movsb
    lea rsi, [m_notdef]
    call copy_c
    lea rdi, [c_referror]
    lea rsi, [msgbuf]
    jmp throw_error_msg

; throw_not_function_str: rdi = nome (stringa C) -> TypeError "x is not a function"
throw_not_function_str:
    mov rbx, rdi
    lea rdi, [msgbuf]
    mov rsi, rbx
    call copy_c
    lea rsi, [m_notfunc]
    call copy_c
    lea rdi, [msgbuf]
    jmp throw_type

; trace_calls: scrive "  da s<script>:<riga> < ..." con i punti di chiamata (fino a 12 livelli)
trace_calls:
    push rbx
    push r12
    push r13
    lea rdi, [msgbuf]
    mov dword [rdi], '  da'
    add rdi, 4
    mov r12, [call_depth]
    mov r13d, 12
.l:
    test r12, r12
    jz .w
    dec r13d
    js .w
    mov eax, r12d
    and eax, 255
    mov ebx, [cs_tab + rax * 4]
    mov word [rdi], ' s'
    add rdi, 2
    mov eax, ebx
    shr eax, 20
    call put_dec
    mov byte [rdi], ':'
    inc rdi
    mov eax, ebx
    and eax, 0xFFFFF
    call put_dec
    dec r12
    jmp .l
.w:
    mov byte [rdi], 0
    lea rdi, [msgbuf]
    call str_from_c
    mov rdi, rax
    mov esi, 2
    lea rdx, [m_empty_c]
    call console_write_prefixed
    pop r13
    pop r12
    pop rbx
    ret
m_empty_c: db 0

; script_register: rdi = URL (stringa C) -> script_id = numero nuovo (la stringa si copia)
script_register:
    push rbx
    mov rbx, rdi
    mov eax, [script_n]
    cmp eax, 4094
    jae .full
    inc eax
    mov [script_n], eax
    mov [script_id], eax
    xor ecx, ecx
.len:
    cmp byte [rbx + rcx], 0
    je .l2
    inc ecx
    jmp .len
.l2:
    lea rdi, [rcx + 1]
    push rcx
    push rcx
    call perm_alloc
    pop rcx
    pop rcx
    mov edx, [script_id]
    mov [script_tab + rdx * 8], rax
    mov rdi, rax
    mov rsi, rbx
    inc ecx
    rep movsb
    cmp byte [js_trace], 1      ; GIRINO_TRACE: "SCRIPT n url"
    jne .nt
    lea rdi, [msgbuf]
    mov dword [rdi], 'SCRI'
    mov dword [rdi + 4], 'PT  '
    add rdi, 7
    mov eax, [script_id]
    call put_dec
    mov byte [rdi], ' '
    inc rdi
    mov rsi, rbx
    mov ecx, 300
.cp:
    mov al, [rsi]
    test al, al
    jz .cpe
    mov [rdi], al
    inc rsi
    inc rdi
    dec ecx
    jnz .cp
.cpe:
    mov byte [rdi], 0
    lea rdi, [msgbuf]
    call str_from_c
    mov rdi, rax
    mov esi, 0
    lea rdx, [m_empty_c]
    call console_write_prefixed
.nt:
    pop rbx
    ret
.full:
    mov dword [script_id], 0
    pop rbx
    ret

; report_exception: rdi = valore -> lo scrive nella console come errore
report_exception:
    lea rdx, [m_uncaught]
; report_prefixed: rdi = valore, rdx = prefisso (C): lo scrive come errore con la posizione
report_prefixed:
    push rbx
    push rdx
    mov rbx, rdi
    call to_string
    mov rbx, rax
    ; " [script:riga]" dell'ultima istruzione eseguita (o dell'ultima della pagina)
    mov eax, [cur_line]
    mov ecx, eax
    shr ecx, 20
    jnz .hs
    mov eax, [cur_uline]
    mov [cur_line], eax
    mov ecx, eax
    shr ecx, 20
    jz .nos
.hs:
    mov rsi, [script_tab + rcx * 8]
    test rsi, rsi
    jz .nos
    lea rdi, [msgbuf]
    mov dword [rdi], ' ['
    add rdi, 2
    mov ecx, 370
.cu:
    mov al, [rsi]
    test al, al
    jz .cu2
    mov [rdi], al
    inc rsi
    inc rdi
    dec ecx
    jnz .cu
.cu2:
    mov byte [rdi], ':'
    inc rdi
    mov eax, [cur_line]
    and eax, 0xFFFFF
    call put_dec
    mov word [rdi], ']'
    lea rdi, [msgbuf]
    call str_from_c
    mov rsi, rax
    mov rdi, rbx
    call str_concat
    mov rbx, rax
.nos:
    mov rdi, rbx
    mov esi, 2                  ; livello "errore"
    pop rdx
    call console_write_prefixed
    pop rbx
    ret

console_write_prefixed:         ; rdi = stringa, esi = livello, rdx = prefisso (C)
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12d, esi
    mov r13, rdx
    mov rdi, r13
    call str_from_c
    mov rdi, rax
    mov rsi, rbx
    call str_concat
    mov rdi, rax
    mov esi, r12d
    call console_write
    pop r13
    pop r12
    pop rbx
    ret

to_str_hook_native:             ; oggetti DOM e simili: nessun testo speciale
    xor eax, eax
    ret

; ============================================================================
;  Ambienti
; ============================================================================
scope_new:                      ; rdi = genitore -> rax  (le prime 6 variabili stanno dentro)
    push rdi
    mov edi, SC_SIZEOF + 96
    call galloc
    pop rdi
    mov [rax + SC_PARENT], rdi
    lea rcx, [rax + SC_SIZEOF]
    mov [rax + SC_VARS], rcx
    mov dword [rax + SC_CAP], 6
    ret

; scope_free: rdi = ambiente appena creato. Se dopo di lui non e' stato allocato nulla
; (niente chiusure, oggetti o stringhe che lo ricordino) la sua memoria torna disponibile.
scope_free:
    jmp gc_free_last

; scope_define: rdi = ambiente, rsi = nome (| 1 se const), rdx = valore
scope_define:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r8, rsi
    and r8, -4
    mov ecx, [rbx + SC_COUNT]
    cmp ecx, SC_HMIN
    jb .lin
    push rsi
    mov rsi, r8
    call sc_hfind
    pop rsi
    test rax, rax
    jnz .set
    jmp .add
.lin:
    mov rax, [rbx + SC_VARS]
.f:
    test ecx, ecx
    jz .add
    mov rdx, [rax]
    and rdx, -4
    cmp rdx, r8
    je .set
    add rax, 16
    dec ecx
    jmp .f
.set:
    mov [rax], r12
    mov [rax + 8], r13
    jmp .out
.add:
    mov eax, [rbx + SC_COUNT]
    cmp eax, [rbx + SC_CAP]
    jb .put
    lea r8d, [rax + rax]
    cmp r8d, 4
    jae .g
    mov r8d, 4
.g:
    push r8
    lea rdi, [r8*8]
    shl rdi, 1
    call galloc
    pop r8
    mov rdi, rax
    mov rsi, [rbx + SC_VARS]
    mov ecx, [rbx + SC_COUNT]
    shl ecx, 4
    rep movsb
    mov [rbx + SC_VARS], rax
    mov [rbx + SC_CAP], r8d
    mov eax, [rbx + SC_COUNT]
.put:
    shl rax, 4
    add rax, [rbx + SC_VARS]
    mov [rax], r12
    mov [rax + 8], r13
    inc dword [rbx + SC_COUNT]
    mov r8, [rbx + SC_HASH]     ; l'indice: si aggiunge, o si butta se troppo pieno
    test r8, r8
    jz .nohash
    mov eax, [rbx + SC_COUNT]
    shl eax, 2
    cmp eax, [r8]
    jbe .hins
    mov qword [rbx + SC_HASH], 0
    jmp .nohash
.hins:
    mov r9d, [r8]
    dec r9d
    mov rax, r12
    and rax, -4
    shr rax, 4
    imul eax, eax, 0x9E3779B1
    mov edx, eax
    shr edx, 15
    xor eax, edx
    and eax, r9d
.hq:
    cmp dword [r8 + 8 + rax*4], 0
    je .hs
    inc eax
    and eax, r9d
    jmp .hq
.hs:
    mov edx, [rbx + SC_COUNT]
    mov [r8 + 8 + rax*4], edx
.nohash:
.out:
    pop r13
    pop r12
    pop rbx
    ret

; scope_find: rdi = ambiente, rsi = nome -> rax = coppia (0 se non c'e'), cercando verso l'alto
SC_HMIN equ 12                  ; da quante variabili un ambiente usa l'indice a hash

; sc_hfind: rdi = ambiente (con almeno SC_HMIN variabili), rsi = nome -> rax = coppia o 0
; (non tocca rdi, rsi, r8-r11; usa rcx, rdx)
sc_hfind:
    push r8
    push r9
    push r10
    push r11
    call .go
    pop r11
    pop r10
    pop r9
    pop r8
    ret
.go:
    mov r8, [rdi + SC_HASH]
    test r8, r8
    jz .build
.have:
    mov r9d, [r8]
    dec r9d
    mov rax, rsi
    shr rax, 4
    imul eax, eax, 0x9E3779B1
    mov edx, eax
    shr edx, 15
    xor eax, edx
    and eax, r9d
    mov r10, [rdi + SC_VARS]
.p:
    mov edx, [r8 + 8 + rax*4]
    test edx, edx
    jz .no
    dec edx
    shl rdx, 4
    add rdx, r10
    mov rcx, [rdx]
    and rcx, -4
    cmp rcx, rsi
    je .f
    inc eax
    and eax, r9d
    jmp .p
.f:
    mov rax, rdx
    ret
.no:
    xor eax, eax
    ret
.build:                         ; tabella da zero: capacita' >= 4 * variabili (potenza di 2)
    push rdi
    push rsi
    push rbx
    mov rbx, rdi
    mov ecx, [rbx + SC_COUNT]
    shl ecx, 2
    mov r11d, 32
.c: cmp r11d, ecx
    jae .cd
    add r11d, r11d
    jmp .c
.cd:
    push r11
    lea rdi, [r11*4 + 8]
    call galloc
    pop r11
    mov [rax], r11d
    mov [rbx + SC_HASH], rax
    mov r8, rax
    lea r9d, [r11d - 1]
    xor r10d, r10d
.i:
    cmp r10d, [rbx + SC_COUNT]
    jae .bd
    mov rcx, r10
    shl rcx, 4
    add rcx, [rbx + SC_VARS]
    mov rax, [rcx]
    and rax, -4
    shr rax, 4
    imul eax, eax, 0x9E3779B1
    mov edx, eax
    shr edx, 15
    xor eax, edx
    and eax, r9d
.q: cmp dword [r8 + 8 + rax*4], 0
    je .s
    inc eax
    and eax, r9d
    jmp .q
.s: lea edx, [r10d + 1]
    mov [r8 + 8 + rax*4], edx
    inc r10d
    jmp .i
.bd:
    pop rbx
    pop rsi
    pop rdi
    mov r8, [rdi + SC_HASH]
    jmp .have

; scope_find / scope_find_local: chi trova una variabile puo' tenersene il valore: se e' la stringa
; dell'accumulo (sb_val), questa smette di crescere sul posto
%macro SBCLR 0
    test rax, rax
    jz %%n
    push rcx
    mov rcx, [rax + 8]
    cmp rcx, [sb_val]
    pop rcx
    jne %%n
    mov qword [sb_val], 0
%%n:
%endmacro
scope_find:
    call scope_find0
    SBCLR
    ret
scope_find0:
.l:
    test rdi, rdi
    jz .no
    cmp qword [rdi + SC_KIND], SK_WITH
    je .with
    mov ecx, [rdi + SC_COUNT]
    cmp ecx, SC_HMIN
    jb .lin
    call sc_hfind
    test rax, rax
    jnz .r
    jmp .up
.lin:
    mov rax, [rdi + SC_VARS]
.s:
    test ecx, ecx
    jz .up
    mov rdx, [rax]
    and rdx, -4
    cmp rdx, rsi
    je .r
    add rax, 16
    dec ecx
    jmp .s
.up:
    mov rdi, [rdi + SC_PARENT]
    jmp .l
.no:
    xor eax, eax
.r:
    ret
.with:                          ; ambiente with: se l'oggetto ha il nome, una coppia provvisoria
    push rdi                    ; (with_pair) col valore letto; set_var la riconosce e scrive nell'oggetto
    push rsi
    push rdx
    push r8
    push r9
    push r10
    push r11
    call with_lookup
    pop r11
    pop r10
    pop r9
    pop r8
    pop rdx
    pop rsi
    pop rdi
    test rax, rax
    jnz .r
    jmp .up

; with_lookup: rdi = ambiente with, rsi = nome -> rax = with_pair (riempita) o 0
with_lookup:
    push rbx
    push r12
    mov r12, rsi
    mov rbx, [rdi + SC_NT]
    mov rdi, PTR_MASK
    and rdi, rbx
    call has_property
    test eax, eax
    jz .no
    mov rdi, rbx
    mov rsi, r12
    call get_member
    mov [with_pair + 8], rax
    mov [with_pair], r12
    mov [with_obj], rbx
    lea rax, [with_pair]
    pop r12
    pop rbx
    ret
.no:
    xor eax, eax
    pop r12
    pop rbx
    ret

; live_val: rax = coppia di un ambiente -> rax = valore. Un import di un modulo (bit 1 della chiave) vale
; ref.O_X[ref.O_Y]: il binding e' vivo (l'esportatore puo' cambiarlo dopo). Conserva tutti i registri.
live_val:
    test byte [rax], 2
    jnz .live
    mov rax, [rax + 8]
    cmp rax, [sb_val]
    jne .r
    mov qword [sb_val], 0
.r:
    ret
.live:
    push rdi
    push rsi
    push rdx
    push rcx
    push r8
    push r9
    push r10
    push r11
    mov rax, [rax + 8]
    mov rcx, PTR_MASK
    and rax, rcx
    mov rdi, [rax + O_X]
    mov rsi, [rax + O_Y]
    call get_member
    pop r11
    pop r10
    pop r9
    pop r8
    pop rcx
    pop rdx
    pop rsi
    pop rdi
    ret

; live_scope (nativa __liveScope(f, [locale, esportazioni, nome, ...])): mette sopra l'ambiente della funzione f
; un ambiente con i binding vivi degli import (costanti: assegnarli e' un TypeError, come in ES)
live_scope:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, [rsi]
    mov r12, [rsi + 8]
    mov rax, PTR_MASK
    and rbx, rax
    and r12, rax
    mov rdi, [rbx + O_SCOPE]
    call scope_new
    mov r13, rax
    xor r14d, r14d
.l:
    lea eax, [r14d + 2]
    cmp eax, [r12 + O_LENGTH]
    jae .d
    mov rdi, 0
    call obj_new
    mov rcx, [r12 + O_X]
    mov rdx, [rcx + r14*8 + 8]
    mov [rax + O_X], rdx
    mov rdi, [rcx + r14*8 + 16]
    push rax
    call key_from_value
    mov rdx, rax
    pop rax
    mov [rax + O_Y], rdx
    mov rdx, OBJ_TAG
    or rdx, rax
    mov rcx, [r12 + O_X]
    mov rdi, [rcx + r14*8]
    push rdx
    call key_from_value
    pop rdx
    mov rsi, rax
    or rsi, 3
    mov rdi, r13
    call scope_define
    add r14d, 3
    jmp .l
.d:
    mov [rbx + O_SCOPE], r13
    mov rax, V_UNDEF
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

get_var:                        ; rdi = ambiente, rsi = nome -> rax
    push rsi
    call scope_find
    pop rsi
    test rax, rax
    jz .global
    jmp live_val
.global:
    mov rdi, [global_obj]
    push rsi
    call obj_find
    pop rsi
    test rax, rax
    jz .undef
    mov rax, [rax + 8]
    jmp glob_acc
.undef:
    mov rdi, rsi
    jmp throw_ref

; glob_acc: rax = valore di una proprieta' di window -> se e' un accessore (scrollY), quello che rende il getter
glob_acc:
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .r
    mov rcx, PTR_MASK
    and rcx, rax
    cmp dword [rcx + O_CLASS], C_ACCESSOR
    jne .r
    mov rdi, [rcx + O_X]
    mov rax, V_UNDEF
    cmp rdi, rax
    je .r
    mov rsi, OBJ_TAG
    or rsi, [global_obj]
    sub rsp, 8
    mov rdx, rsp
    xor ecx, ecx
    call call_function
    add rsp, 8
.r:
    ret

; get_var_soft: come get_var ma ritorna 0 invece di lanciare (per typeof)
get_var_soft:                   ; -> rax = valore, edx = 1 se esiste
    push rsi
    call scope_find
    pop rsi
    test rax, rax
    jz .global
    call live_val
    mov edx, 1
    ret
.global:
    mov rdi, [global_obj]
    call obj_find
    xor edx, edx
    test rax, rax
    jz .r
    mov rax, [rax + 8]
    call glob_acc
    mov edx, 1
.r:
    ret

set_var:                        ; rdi = ambiente, rsi = nome, rdx = valore
    push rbx
    push rsi
    push rdx
    call scope_find
    pop rdx
    pop rsi
    test rax, rax
    jz .global
    lea rcx, [with_pair]
    cmp rax, rcx
    je .with
    test byte [rax], 1
    jnz .const
    mov [rax + 8], rdx
    pop rbx
    ret
.with:                          ; nome trovato in un oggetto di with: si scrive li'
    mov rdi, [with_obj]
    call set_member
    pop rbx
    ret
.const:
    lea rdi, [m_const]
    jmp throw_type
.global:
    push rsi
    push rdx
    mov rdi, [global_obj]
    call obj_find
    pop rdx
    pop rsi
    test rax, rax
    jz .gput
    mov rax, [rax + 8]
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .gput
    mov rcx, PTR_MASK
    and rcx, rax
    cmp dword [rcx + O_CLASS], C_ACCESSOR
    jne .gput
    mov rdi, OBJ_TAG            ; window.x con un setter
    or rdi, [global_obj]
    call set_member
    pop rbx
    ret
.gput:
    mov rdi, [global_obj]
    call obj_put
    pop rbx
    ret

; lookup_this: rdi = ambiente -> rax = il "this" della funzione che lo contiene
lookup_this:
.l:
    test rdi, rdi
    jz .g
    cmp qword [rdi + SC_KIND], 1
    je .f
    mov rdi, [rdi + SC_PARENT]
    jmp .l
.f:
    mov rax, [rdi + SC_THIS]
    ret
.g:
    mov rax, OBJ_TAG
    or rax, [global_obj]
    ret

; fn_scope: rdi = ambiente -> rax = quello di funzione (dove vanno le var)
fn_scope:
.l:
    cmp qword [rdi + SC_KIND], 1
    je .r
    mov rax, [rdi + SC_PARENT]
    test rax, rax
    jz .r
    mov rdi, rax
    jmp .l
.r:
    mov rax, rdi
    ret

; ============================================================================
;  Funzioni
; ============================================================================
; make_closure: rdi = nodo E_FUNC, rsi = ambiente -> rax = valore funzione
make_closure:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    mov rdi, [proto_function]
    call obj_new
    mov dword [rax + O_CLASS], C_FUNCTION
    mov [rax + O_X], rbx
    mov [rax + O_SCOPE], r12
    test dword [rbx + JN_FLAGS], JF_ARROW
    jz .r
    push rax
    mov rdi, r12
    call lookup_this
    mov rcx, rax
    pop rax
    mov [rax + O_Y], rcx
.r:
    mov rcx, OBJ_TAG
    or rax, rcx
    pop r12
    pop rbx
    ret

; call_function: rdi = funzione (valore), rsi = this, rdx = argomenti, rcx = quanti
call_function:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov [cf_callee], rdi        ; (per il messaggio d'errore)
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFB
    jne .notfn
    mov r12, PTR_MASK
    and r12, rdi
    mov rbp, rsi                ; this
    mov r13, rdx                ; argomenti
    mov r14, rcx                ; quanti
    mov eax, [r12 + O_CLASS]
    cmp eax, C_NATIVE
    je .native
    cmp eax, C_PROXY
    je .proxy
    cmp eax, C_FUNCTION
    jne .notfn
    ; ---- funzione scritta in JavaScript ----
    mov ecx, [r12 + O_ACAP]     ; con una scorciatoia nativa (jsfast.inc)?
    test ecx, ecx
    jz .nofast
    cmp dword [new_flag], 0
    jne .nofast
    mov rdi, rbp
    mov rsi, r13
    mov rdx, r14
    call [fast_tab + rcx * 8]
    jnc .out
.nofast:
    mov eax, [new_flag]
    mov [nt_called], eax
    mov dword [new_flag], 0
    mov rbx, [r12 + O_X]
    test dword [rbx + JN_FLAGS], JF_GEN
    jz .normal
    cmp dword [gen_starting], 0
    jne .gstart
    mov rdi, r12                ; function*: si crea il generatore, il corpo parte al primo next()
    mov rsi, rbp
    test dword [rbx + JN_FLAGS], JF_ARROW
    jz .gt
    mov rsi, [r12 + O_Y]
.gt:
    mov rdx, r13
    mov rcx, r14
    call gen_create
    test dword [rbx + JN_FLAGS], JF_ASYNC
    jz .out
    push rax                    ; async: il generatore lo pilota __asyncRun, che restituisce una Promise
    mov rdi, [global_scope]
    mov rsi, [asyncrun_kw]
    test dword [rbx + JN_FLAGS], JF_AGEN
    jz .agn
    mov rsi, [agenrun_kw]       ; async function*: __asyncGenRun, che restituisce l'iteratore asincrono
.agn:
    call scope_find
    mov rdi, [rax + 8]
    mov rsi, V_UNDEF
    mov rdx, rsp
    mov ecx, 1
    call call_function
    add rsp, 8
    jmp .out
.gstart:
    mov dword [gen_starting], 0
.normal:
    inc qword [call_depth]
    cmp qword [call_depth], MAXDEPTH
    jb .depthok
    cmp byte [js_trace], 1      ; GIRINO_TRACE: le ultime chiamate prima di perderle
    jne .notr
    call trace_calls
.notr:
    mov qword [call_depth], 0
    lea rdi, [m_stack]
    call throw_range
.depthok:
    mov rax, [call_depth]       ; punto di chiamata, per la traccia degli errori
    and eax, 255
    mov ecx, [cur_line]
    mov [cs_tab + rax * 4], ecx
    mov rbx, [r12 + O_X]        ; nodo
    mov rdi, [r12 + O_SCOPE]
    call scope_new
    mov r15, rax
    mov qword [r15 + SC_KIND], 1
    ; new.target: la funzione chiamata con new, o quella passata da super()
    mov rax, V_UNDEF
    cmp dword [nt_called], 0
    je .nt1
    mov rax, [pending_nt]
    test rax, rax
    jnz .nt1
    mov rax, OBJ_TAG
    or rax, r12
.nt1:
    mov qword [pending_nt], 0
    mov dword [nt_called], 0
    mov [r15 + SC_NT], rax
    test dword [rbx + JN_FLAGS], JF_ARROW
    jz .sloppy
    mov rax, [r12 + O_SCOPE]        ; freccia: new.target di chi la contiene
    mov rdi, rax
    call nt_lookup
    mov [r15 + SC_NT], rax
    mov rbp, [r12 + O_Y]
    jmp .this
.sloppy:                        ; non strict: f() ha this = l'oggetto globale
    test dword [rbx + JN_FLAGS], JF_STRICT
    jnz .this
    mov rax, V_UNDEF
    cmp rbp, rax
    je .glob
    mov rax, V_NULL
    cmp rbp, rax
    jne .this
.glob:
    mov rbp, OBJ_TAG
    or rbp, [global_obj]
.this:
    mov [r15 + SC_THIS], rbp
    ; il nome della funzione, visibile dentro di lei
    mov rsi, [rbx + JN_C]
    test rsi, rsi
    jz .params
    mov rdi, r15
    mov rdx, OBJ_TAG
    or rdx, r12
    call scope_define
.params:
    mov rbp, [rbx + JN_A]       ; parametri
    xor r8d, r8d
.pl:
    test rbp, rbp
    jz .args
    cmp dword [rbp + JN_OP], 1
    je .rest
    mov rdx, V_UNDEF
    cmp r8, r14
    jae .noarg
    mov rdx, [r13 + r8*8]
.noarg:
    mov rax, rdx
    mov rcx, V_UNDEF
    cmp rax, rcx
    jne .bind
    mov rax, [rbp + JN_B]       ; valore predefinito
    test rax, rax
    jz .bind
    push r8
    mov rdi, rax
    mov rsi, r15
    call eval
    pop r8
    mov rdx, rax
.bind:
    push r8
    mov rdi, r15
    mov rsi, [rbp + JN_A]
    call scope_define
    pop r8
    inc r8
    mov rbp, [rbp + JN_NEXT]
    jmp .pl
.rest:                          ; ...resto: tutti gli argomenti che avanzano
    push r8
    xor edi, edi
    call arr_new
    mov r9, rax
    pop r8
.rl:
    cmp r8, r14
    jae .rdone
    push r8
    push r9
    mov rdi, r9
    mov rsi, [r13 + r8*8]
    call arr_push
    pop r9
    pop r8
    inc r8
    jmp .rl
.rdone:
    mov rdx, OBJ_TAG
    or rdx, r9
    mov rdi, r15
    mov rsi, [rbp + JN_A]
    call scope_define
    mov rbp, [rbp + JN_NEXT]
    jmp .pl
.args:
    test dword [rbx + JN_FLAGS], JF_ARGS
    jz .vars
    mov edi, r14d
    call arr_new
    mov r9, rax
    xor r8d, r8d
.al:
    cmp r8, r14
    jae .adone
    push r8
    push r9
    mov rdi, r9
    mov rsi, [r13 + r8*8]
    call arr_push
    pop r9
    pop r8
    inc r8
    jmp .al
.adone:
    mov rdx, OBJ_TAG
    or rdx, r9
    mov rdi, r15
    mov rsi, [arguments_kw]
    call scope_define
.vars:                          ; le variabili var della funzione, undefined fino a un assegnamento
    mov rbp, [rbx + JN_D]
.vl:
    test rbp, rbp
    jz .hoist
    mov rsi, [rbp + JN_A]
    mov rdi, r15
    push rsi
    call scope_find_local
    pop rsi
    test rax, rax
    jnz .vn
    mov rdi, r15
    mov rdx, V_UNDEF
    call scope_define
.vn:
    mov rbp, [rbp + JN_NEXT]
    jmp .vl
.hoist:
    mov rdi, [rbx + JN_B]
    mov rsi, r15
    call hoist_functions
    mov rdi, [rbx + JN_B]
    mov rsi, r15
    call exec_list
    mov rcx, V_UNDEF
    cmp eax, X_RETURN
    mov rax, rcx
    jne .noret
    mov rax, [ret_val]
.noret:
    test dword [rbx + JN_FLAGS], JF_ARROW
    jnz .done
    mov rcx, V_UNDEF            ; chiamata con new (o da super()) senza restituire un oggetto:
    cmp [r15 + SC_NT], rcx      ; il risultato e' this, che super() puo' aver sostituito
    je .done
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    je .done
    mov rax, [r15 + SC_THIS]
.done:
    dec qword [call_depth]
    push rax
    mov rdi, r15
    call scope_free
    pop rax
    jmp .out
.native:
    mov rax, [r12 + O_X]
    mov rdi, rbp
    mov rsi, r13
    mov rdx, r14
    mov rcx, r12
    mov r8d, [new_flag]
    mov dword [new_flag], 0
    call rax
    jmp .out
.proxy:                         ; Proxy: __pxApply(p, this, [argomenti])
    mov dword [new_flag], 0
    mov edi, r14d
    call arr_new
    mov r15, rax
    xor ebx, ebx
.pxa:
    cmp rbx, r14
    jae .pxc
    mov rdi, r15
    mov rsi, [r13 + rbx*8]
    call arr_push
    inc rbx
    jmp .pxa
.pxc:
    mov rax, OBJ_TAG
    or r15, rax
    or rax, r12
    push r15
    push rbp
    push rax
    mov edi, PX_APPLY
    mov rsi, rsp
    mov edx, 3
    call px_call
    add rsp, 24
    jmp .out
.notfn:                         ; "undefined is not a function" (il tipo del valore: non c'e' un nome)
    mov rdi, [cf_callee]
    call js_typeof
    mov rdi, rax
    mov rcx, PTR_MASK
    and rdi, rcx
    add rdi, JS_DATA
    call throw_not_function_str
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; scope_find_local: come scope_find ma solo in questo ambiente
scope_find_local:
    call scope_find_local0
    SBCLR
    ret
scope_find_local0:
    mov ecx, [rdi + SC_COUNT]
    cmp ecx, SC_HMIN
    jae sc_hfind
    mov rax, [rdi + SC_VARS]
.s:
    test ecx, ecx
    jz .no
    mov rdx, [rax]
    and rdx, -4
    cmp rdx, rsi
    je .r
    add rax, 16
    dec ecx
    jmp .s
.no:
    xor eax, eax
.r:
    ret

; hoist_functions: rdi = lista di istruzioni, rsi = ambiente: definisce le funzioni dichiarate
hoist_functions:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
.l:
    test rbx, rbx
    jz .out
    cmp dword [rbx + JN_TYPE], S_FUNC
    jne .n
    mov rdi, [rbx + JN_A]
    mov rsi, r12
    call make_closure
    mov rdx, rax
    mov rcx, [rbx + JN_A]
    mov rsi, [rcx + JN_C]
    mov rdi, r12
    call scope_define
.n:
    mov rbx, [rbx + JN_NEXT]
    jmp .l
.out:
    pop r12
    pop rbx
    ret

; exec_list: rdi = prima istruzione, rsi = ambiente -> eax = esito
exec_list:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
.l:
    test rbx, rbx
    jz .done
    mov rdi, rbx
    mov rsi, r12
    call exec
    test eax, eax
    jnz .r
    mov rbx, [rbx + JN_NEXT]
    jmp .l
.done:
    xor eax, eax
.r:
    pop r12
    pop rbx
    ret

; js_call_safe: rdi = funzione, rsi = this, rdx = argomenti, rcx = quanti
; -> chiama fuori dal flusso normale: gli errori vengono scritti nella console
_js_call_safe:
    mov [safe_fn], rdi
    mov [safe_this], rsi
    mov [safe_args], rdx
    mov [safe_argc], rcx
    lea rdi, [safe_thunk]
    xor esi, esi
    xor edx, edx
    call run_protected
    test edx, edx
    jz .ok
    mov rdi, [exc_val]
    call report_exception
    mov rax, V_UNDEF
    ret
.ok:
    mov rax, [safe_result]
    ret
safe_thunk:
    mov rdi, [safe_fn]
    mov rsi, [safe_this]
    mov rdx, [safe_args]
    mov rcx, [safe_argc]
    call call_function
    mov [safe_result], rax
    xor eax, eax
    ret

; js_run_script: rdi = testo, rsi = byte
_js_run_script:
    mov [script_src], rdi
    mov [script_len], rsi
    lea rdi, [script_thunk]
    xor esi, esi
    xor edx, edx
    call run_protected
    test edx, edx
    jz .r
    mov rdi, [exc_val]
    call report_exception
.r:
    ret
script_thunk:
    mov rdi, [script_src]
    mov rsi, [script_len]
    call js_parse_program
    push rbx
    mov rbx, rax
    mov rbp, [rbx + JN_D]       ; variabili var del programma
.vl:
    test rbp, rbp
    jz .h
    mov rdi, [global_scope]
    mov rsi, [rbp + JN_A]
    push rsi
    call scope_find_local
    pop rsi
    test rax, rax
    jnz .vn
    mov rdi, [global_scope]
    mov rdx, V_UNDEF
    call scope_define
.vn:
    mov rbp, [rbp + JN_NEXT]
    jmp .vl
.h:
    mov rdi, [rbx + JN_A]
    mov rsi, [global_scope]
    call hoist_functions
    mov rdi, [rbx + JN_A]
    mov rsi, [global_scope]
    call exec_list
    pop rbx
    ret

; nat_eval: eval(x) nell'ambito globale (eval indiretto): x non stringa torna com'e';
; altrimenti analizza ed esegue il codice e restituisce il valore dell'ultima espressione.
; Gli errori (anche di sintassi) arrivano a chi chiama.
global nat_eval
nat_eval:
    mov rax, V_UNDEF
    test rdx, rdx
    jz .r
    mov rax, [rsi]
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFA
    jne .r
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push qword [last_value]
    push qword [eval_scope]
    mov r13, [global_scope]     ; r13 = dove vanno le var, r14 = dove gira il codice
    mov r14, r13
    mov rcx, [direct_eval_scope]
    mov qword [direct_eval_scope], 0
    test rcx, rcx
    jz .ind
    mov r14, rcx                ; diretto: le var nell'ambiente della funzione che chiama
    mov r13, rcx
.fs:
    cmp qword [r13 + SC_KIND], 1
    je .ind
    mov rdx, [r13 + SC_PARENT]
    test rdx, rdx
    jz .ind
    mov r13, rdx
    jmp .fs
.ind:
    mov rcx, PTR_MASK
    and rax, rcx
    lea rdi, [rax + JS_DATA]
    mov esi, [rax + JS_LEN]
    mov rax, V_UNDEF
    mov [last_value], rax
    call js_parse_program
    mov rbx, rax
    cmp r14, [global_scope]     ; diretto: let/const in un ambiente nuovo sopra quello di chi chiama
    je .nsc
    mov rdi, r14
    call scope_new
    mov r14, rax
.nsc:
    mov [eval_scope], r14
    mov rbp, [rbx + JN_D]       ; var del codice
.vl:
    test rbp, rbp
    jz .h
    mov rdi, r13
    mov rsi, [rbp + JN_A]
    push rsi
    push rsi
    call scope_find_local
    pop rsi
    pop rsi
    test rax, rax
    jnz .vn
    mov rdi, r13
    mov rdx, V_UNDEF
    call scope_define
.vn:
    mov rbp, [rbp + JN_NEXT]
    jmp .vl
.h:
    mov rdi, [rbx + JN_A]
    mov rsi, r13                ; le funzioni dichiarate vanno con le var
    call hoist_functions
    mov rdi, [rbx + JN_A]
    mov rsi, r14
    call exec_list
    mov rax, [last_value]
    pop qword [eval_scope]
    pop qword [last_value]
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
.r:
    mov qword [direct_eval_scope], 0
    ret

; js_page_init: prepara il mondo JavaScript di una pagina (dopo page_reset)
js_page_init:
    mov qword [sb_val], 0
    mov qword [sb_slot], 0
.gs:
    mov r8, [gen_reg]          ; pile di generatori rimaste dalla pagina precedente
    test r8, r8
    jz .gsd
    mov rax, [r8 + G_REG]
    mov [gen_reg], rax
    mov rdi, [r8 + G_STACK]
    test rdi, rdi
    jz .gs
    mov esi, GEN_STACK
    SYS 11
    jmp .gs
.gsd:
    mov qword [cur_gen], 0
    call js_val_init
    call js_parse_init
    xor edi, edi
    call scope_new
    mov [global_scope], rax
    mov qword [rax + SC_KIND], 1
    mov rcx, OBJ_TAG
    or rcx, [global_obj]
    mov [rax + SC_THIS], rcx
    mov rax, [kw + 32*8]
    mov [arguments_kw], rax
    mov qword [handler_top], 0
    mov qword [call_depth], 0
    cmp qword [js_stack_top], 0
    jne .hasstack
    xor edi, edi
    mov esi, STACK_SIZE
    mov edx, 3
    mov r10d, 0x4022
    mov r8, -1
    xor r9d, r9d
    SYS 9
    add rax, STACK_SIZE - 64
    mov [js_stack_top], rax
.hasstack:
    lea rdi, [s_parent]
    call intern_c
    mov [parent_kw], rax
    lea rdi, [s_home]
    call intern_c
    mov [home_kw], rax
    lea rdi, [s_protok]
    call intern_c
    mov [protok_kw], rax
    lea rdi, [s_classk]
    call intern_c
    mov [class_kw], rax
    lea rdi, [s_csk]
    call intern_c
    mov [cs_kw], rax
    lea rdi, [s_selfk]
    call intern_c
    mov [self_kw], rax
    lea rdi, [s_drain]
    call intern_c
    mov [drain_kw], rax
    lea rdi, [s_asyncrun]
    call intern_c
    mov [asyncrun_kw], rax
    lea rdi, [s_evalname]
    call intern_c
    mov [k_evalname], rax
    lea rdi, [s_agenrun]
    call intern_c
    mov [agenrun_kw], rax
    lea rdi, [s_agy]
    call intern_c
    mov [k_agy], rax
    lea rdi, [s_regexf]
    call intern_c
    mov [regex_kw], rax
    lea rdi, [s_taggedf]
    call intern_c
    mov [tagged_kw], rax
    lea rdi, [src_dbase]        ; costruttori predefiniti delle classi, scritti in JavaScript
    mov esi, src_dbase_len
    call js_parse_program
    mov rax, [rax + JN_A]
    mov rax, [rax + JN_A]
    mov [def_ctor_base], rax
    lea rdi, [src_dderiv]
    mov esi, src_dderiv_len
    call js_parse_program
    mov rax, [rax + JN_A]
    mov rax, [rax + JN_A]
    mov [def_ctor_derived], rax
    ret

section .rodata
s_parent:   db "%parent", 0
s_home:     db "%home", 0
s_protok:   db "__proto__", 0
s_classk:   db "%class", 0
s_csk:      db "%cs", 0
s_selfk:    db "%self", 0
s_drain:    db "__drain", 0
s_regexf:   db "__regex", 0
s_taggedf:  db "__tagged", 0
s_asyncrun: db "__asyncRun", 0
s_agenrun:  db "__asyncGenRun", 0
s_evalname: db "eval", 0
s_agy:      db 1, "agy", 0
m_genrun:   db "il generatore e' gia' in esecuzione", 0
m_genout:   db "yield fuori da un generatore", 0
m_notgen:   db "non e' un generatore", 0
src_dbase:  db "(function(){})"
src_dbase_len equ $ - src_dbase
src_dderiv: db "(function(...a){super(...a)})"
src_dderiv_len equ $ - src_dderiv
section .text

STACK_SIZE equ 40*1024*1024
MAXDEPTH equ 9000
section .bss
js_stack_top: resq 1
stack_saved: resq 1
global new_flag, script_url_c, script_id, script_register, js_trace
new_flag:   resd 2
script_url_c: resq 1            ; URL dello script che si sta leggendo (C), per gli errori
script_id:  resd 1              ; numero dello script che si sta leggendo (0 = senza nome)
cur_line:   resd 1              ; riga (e script) dell'ultima istruzione eseguita
cur_uline:  resd 1              ; la stessa, ma solo negli script della pagina
cs_tab:     resd 256            ; riga del punto di chiamata per ogni profondita'
last_value: resq 1              ; valore dell'ultima istruzione-espressione nell'ambito globale
js_trace:   resb 8              ; 1 = GIRINO_TRACE: ogni throw sulla console
script_n:   resd 1
script_tab: resq 4096           ; URL degli script numerati
nt_called:  resd 2
pending_nt: resq 1
safe_fn:    resq 1
safe_this:  resq 1
safe_args:  resq 1
safe_argc:  resq 1
safe_result: resq 1
script_src: resq 1
script_len: resq 1
arguments_kw: resq 1
jump_label: resq 1
draining:   resq 1
drain_kw:   resq 1
asyncrun_kw: resq 1
agenrun_kw: resq 1
k_agy:      resq 1
regex_kw:   resq 1
tagged_kw:  resq 1
cur_gen:    resq 1
gen_reg:    resq 1
gen_proto:  resq 1
gen_starting: resd 2
gen_result: resq 1
parent_kw:  resq 1
home_kw:    resq 1
cf_callee:  resq 1
protok_kw:  resq 1
class_kw:   resq 1
cs_kw:      resq 1
self_kw:    resq 1
def_ctor_base:    resq 1
def_ctor_derived: resq 1
wd_start:   resq 1              ; ms (monotono) all'ingresso dello script corrente
wd_count:   resd 2              ; giri di ciclo prima del prossimo controllo

section .text
; ---- cane da guardia: uno script che non finisce (while (true) {}) bloccava Girino per sempre ----
WD_EVERY    equ 65536           ; giri di ciclo tra due letture dell'orologio
WD_LIMIT    equ 20000           ; ms per uno script, un timer o un evento (TCG compreso)
%macro WATCHDOG 0
    dec dword [wd_count]
    jnz %%ok
    call wd_check
%%ok:
%endmacro
now_ms:                         ; -> rax = millisecondi dell'orologio monotono
    sub rsp, 24
    mov edi, 1                  ; CLOCK_MONOTONIC
    mov rsi, rsp
    SYS 228
    mov rax, [rsp]
    imul rax, rax, 1000
    mov rcx, [rsp + 8]
    push rax
    mov rax, rcx
    xor edx, edx
    mov ecx, 1000000
    div rcx
    pop rcx
    add rax, rcx
    add rsp, 24
    ret
wd_check:
    push rax
    push rcx
    push rdx
    push rsi
    push rdi
    push r8
    push r9
    push r10
    push r11
    mov dword [wd_count], WD_EVERY
    call now_ms
    sub rax, [wd_start]
    cmp rax, WD_LIMIT
    ja .stop
    pop r11
    pop r10
    pop r9
    pop r8
    pop rdi
    pop rsi
    pop rdx
    pop rcx
    pop rax
    ret
.stop:
    mov dword [wd_count], 1     ; se viene preso da un catch, si riferma subito
    lea rdi, [c_error]
    lea rsi, [m_wd]
    jmp throw_error_msg
m_wd:       db "Script interrotto: gira da piu' di 20 secondi", 0

; ---- esecuzione sulla pila grande -----------------------------------------------
on_stack:                       ; rdi = funzione senza argomenti
    cmp qword [stack_saved], 0
    jne .direct
    push rdi
    call now_ms                 ; il cane da guardia conta da qui
    mov [wd_start], rax
    mov dword [wd_count], WD_EVERY
    pop rdi
    mov [stack_saved], rsp
    mov rsp, [js_stack_top]
    call rdi
    mov rsp, [stack_saved]
    mov qword [stack_saved], 0
    ret
.direct:
    jmp rdi

js_run_script:
    mov [script_src], rdi
    mov [script_len], rsi
    lea rdi, [_js_run_script_b]
    call on_stack
    jmp drain_microtasks
_js_run_script_b:
    mov rdi, [script_src]
    mov rsi, [script_len]
    jmp _js_run_script

js_call_safe:
    mov [safe_fn], rdi
    mov [safe_this], rsi
    mov [safe_args], rdx
    mov [safe_argc], rcx
    lea rdi, [_js_call_safe_b]
    call on_stack
    push qword [safe_result]
    call drain_microtasks
    pop rax
    ret

; drain_microtasks: dopo ogni script, timer o evento si eseguono le micro-attivita' (Promise)
drain_microtasks:
    cmp byte [draining], 0
    jne .r
    mov rdi, [global_scope]
    test rdi, rdi
    jz .r
    mov rsi, [drain_kw]
    call scope_find
    test rax, rax
    jz .r
    mov rax, [rax + 8]
    mov byte [draining], 1
    mov [safe_fn], rax
    mov rax, V_UNDEF
    mov [safe_this], rax
    mov qword [safe_args], 0
    mov qword [safe_argc], 0
    lea rdi, [_js_call_safe_b]
    call on_stack
    mov byte [draining], 0
.r:
    ret
_js_call_safe_b:
    mov rdi, [safe_fn]
    mov rsi, [safe_this]
    mov rdx, [safe_args]
    mov rcx, [safe_argc]
    jmp _js_call_safe

; ============================================================================
;  Aiuti numerici
; ============================================================================
; to_int32: rdi = bit di un numero -> eax (intero a 32 bit)
to_int32:
    movq xmm0, rdi
    cvttsd2si rax, xmm0
    mov rcx, 0x8000000000000000     ; "indefinito": |x| >= 2^63, NaN o infinito
    cmp rax, rcx
    je .big
    ret
.big:                           ; x e' un intero enorme: x mod 2^32 dai bit della mantissa
    mov rax, rdi
    shr rax, 52
    and eax, 0x7FF
    cmp eax, 0x7FF
    je .zero                    ; NaN, infinito
    sub eax, 1075               ; esponente della mantissa intera
    cmp eax, 32
    jae .zero
    mov ecx, eax
    mov rax, rdi
    mov rdx, 0x000FFFFFFFFFFFFF
    and rax, rdx
    bts rax, 52
    shl rax, cl
    test rdi, rdi
    jns .r
    neg rax
.r: ret
.zero:
    xor eax, eax
    ret
i32_to_num:                     ; eax con segno -> rax = bit del numero
    movsxd rax, eax
    cvtsi2sd xmm0, rax
    movq rax, xmm0
    ret
u32_to_num:
    mov eax, eax
    cvtsi2sd xmm0, rax
    movq rax, xmm0
    ret

; pow_d: xmm0 = x, xmm1 = y -> xmm0
pow_d:
    xorpd xmm2, xmm2
    ucomisd xmm1, xmm2
    jp .nan
    jne .nz
    movsd xmm0, [rel one_d]         ; x ** 0 = 1
    ret
.nz:
    ucomisd xmm0, xmm0
    jp .nan
    movq rax, xmm1              ; esponente infinito
    btr rax, 63
    mov rcx, 0x7FF0000000000000
    cmp rax, rcx
    je .yinf
    cvttsd2si rax, xmm1
    cvtsi2sd xmm3, rax
    ucomisd xmm1, xmm3
    jne .frac
    jp .nan
    mov rcx, rax
    mov rdx, 0x80000000
    cmp rcx, rdx
    jge .frac
    neg rdx
    cmp rcx, rdx
    jle .frac
    ; esponente intero: moltiplicazioni ripetute
    mov rdx, rax
    test rdx, rdx
    jns .pos
    neg rdx
.pos:
    movsd xmm2, [rel one_d]
.sq:
    test rdx, 1
    jz .ev
    mulsd xmm2, xmm0
.ev:
    mulsd xmm0, xmm0
    shr rdx, 1
    jnz .sq
    test rax, rax
    jns .done
    movsd xmm0, [rel one_d]
    divsd xmm0, xmm2
    ret
.done:
    movsd xmm0, xmm2
    ret
.frac:
    ucomisd xmm0, xmm2
    ja .log
    jne .nan
    ; x == 0
    ucomisd xmm1, xmm2
    ja .zero
    movq xmm0, [rel inf_d]
    ret
.zero:
    xorpd xmm0, xmm0
    ret
.yinf:                          ; |x| = 1 -> NaN; |x| > 1 -> +inf se y > 0, altrimenti 0; |x| < 1 al contrario
    movq rax, xmm0
    btr rax, 63
    mov rcx, 0x3FF0000000000000
    cmp rax, rcx
    je .nan
    seta cl                     ; cl = 1 se |x| > 1
    movq rax, xmm1
    shr rax, 63
    xor al, 1                   ; al = 1 se y > 0
    xor al, cl                  ; 0 -> infinito, 1 -> zero
    test al, 1
    jnz .yz
    mov rax, 0x7FF0000000000000
    movq xmm0, rax
    ret
.yz:
    xorpd xmm0, xmm0
    ret
.nan:
    movq xmm0, [rel nan_d]
    ret
.log:
    sub rsp, 16
    movsd [rsp], xmm1
    movsd [rsp + 8], xmm0
    fld qword [rsp]
    fld qword [rsp + 8]
    fyl2x
    fld st0
    frndint
    fsub st1, st0
    fxch
    f2xm1
    fld1
    faddp st1, st0
    fscale
    fstp st1
    fstp qword [rsp]
    movsd xmm0, [rsp]
    add rsp, 16
    ret

; fmod_d: xmm0 = a, xmm1 = b -> xmm0
fmod_d:
    sub rsp, 16
    movsd [rsp], xmm1
    movsd [rsp + 8], xmm0
    fld qword [rsp]
    fld qword [rsp + 8]
.l:
    fprem
    fnstsw ax
    test ah, 4
    jnz .l
    fstp qword [rsp + 8]
    fstp st0
    movsd xmm0, [rsp + 8]
    add rsp, 16
    ret

section .rodata
align 8
one_d:  dq 1.0
inf_d:  dq 0x7FF0000000000000
nan_d:  dq 0x7FF8000000000000
section .text

; nullish: rax = valore -> ZF = 1 se undefined o null (modifica rcx)
%macro IS_NULLISH 0
    mov rcx, V_UNDEF
    sub rax, rcx
    cmp rax, 1
%endmacro

; binop_apply: edi = operatore, rsi = a, rdx = b -> rax
binop_nobig:                    ; da big_binop: instanceof / in con un BigInt
    jmp binop_apply.gen2

binop_apply:
    mov rax, rsi                ; strada veloce: due numeri
    shr rax, 48
    cmp eax, 0xFFF9
    jae .gen
    mov rcx, rdx
    shr rcx, 48
    cmp ecx, 0xFFF9
    jae .gen
    movq xmm0, rsi
    movq xmm1, rdx
    cmp edi, '+'
    je .fadd
    cmp edi, '-'
    je .fsub
    cmp edi, '*'
    je .fmul
    cmp edi, '<'
    je .flt
    cmp edi, '>'
    je .fgt
    cmp edi, P_LE
    je .fle
    cmp edi, P_GE
    je .fge
    cmp edi, P_EQ3
    je .feq
    cmp edi, P_EQ2
    je .feq
    cmp edi, '/'
    je .fdiv
.gen:
    call big_any                ; un BigInt fra gli operandi
    jnz big_binop
.gen2:
    cmp edi, '+'
    je .add
    cmp edi, P_EQ3
    je .eq3
    cmp edi, P_NE3
    je .ne3
    cmp edi, P_EQ2
    je .eq2
    cmp edi, P_NE2
    je .ne2
    cmp edi, '<'
    je .lt
    cmp edi, '>'
    je .gt
    cmp edi, P_LE
    je .le
    cmp edi, P_GE
    je .ge
    cmp edi, OP_INSTANCEOF
    je .inst
    cmp edi, OP_IN
    je .in
    jmp numop
.fadd:
    addsd xmm0, xmm1
    movq rax, xmm0
    ret
.fsub:
    subsd xmm0, xmm1
    movq rax, xmm0
    ret
.fmul:
    mulsd xmm0, xmm1
    movq rax, xmm0
    ret
.fdiv:
    divsd xmm0, xmm1
    movq rax, xmm0
    ret
.flt:
    ucomisd xmm1, xmm0
    seta al
    jmp .fb
.fgt:
    ucomisd xmm0, xmm1
    seta al
    jmp .fb
.fle:
    ucomisd xmm1, xmm0
    setae al
    jmp .fb
.fge:
    ucomisd xmm0, xmm1
    setae al
    jmp .fb
.feq:
    ucomisd xmm0, xmm1
    sete al
    setnp cl
    and al, cl
.fb:
    movzx eax, al
    test eax, eax
    mov rax, V_FALSE
    mov rcx, V_TRUE
    cmovnz rax, rcx
    ret
.add:
    mov rdi, rsi
    mov rsi, rdx
    jmp js_add
.bool:
    test eax, eax
    mov rax, V_FALSE
    mov rcx, V_TRUE
    cmovnz rax, rcx
    ret
.eq3:
    mov rdi, rsi
    mov rsi, rdx
    call strict_eq
    jmp .bool
.ne3:
    mov rdi, rsi
    mov rsi, rdx
    call strict_eq
    xor eax, 1
    jmp .bool
.eq2:
    mov rdi, rsi
    mov rsi, rdx
    call loose_eq
    jmp .bool
.ne2:
    mov rdi, rsi
    mov rsi, rdx
    call loose_eq
    xor eax, 1
    jmp .bool
.lt:
    mov rdi, rsi
    mov rsi, rdx
    call js_cmp
    cmp eax, -1
    sete al
    movzx eax, al
    jmp .bool
.gt:
    mov rdi, rsi
    mov rsi, rdx
    call js_cmp
    cmp eax, 1
    sete al
    movzx eax, al
    jmp .bool
.le:
    mov rdi, rsi
    mov rsi, rdx
    call js_cmp
    cmp eax, 0
    setle al
    movzx eax, al
    jmp .bool
.ge:
    mov rdi, rsi
    mov rsi, rdx
    call js_cmp
    cmp eax, 0
    sete cl
    cmp eax, 1
    sete al
    or al, cl
    movzx eax, al
    jmp .bool
.inst:
    mov rdi, rsi
    mov rsi, rdx
    call instance_of
    jmp .bool
.in:
    mov rax, rdx
    shr rax, 48
    cmp eax, 0xFFFB
    je .inok
    lea rdi, [m_inop]
    call throw_type
.inok:
    push rdx
    mov rdi, rsi
    call key_from_value
    pop rdi
    mov rcx, PTR_MASK
    and rdi, rcx
    mov rsi, rax
    push rdi
    push rsi
    call has_property
    pop rsi
    pop rdi
    test eax, eax
    jnz .bool
    cmp rdi, [global_obj]       ; "x" in window: anche le variabili globali
    jne .bool
    mov rdi, [global_scope]
    call scope_find
    test rax, rax
    setnz al
    movzx eax, al
    jmp .bool

numop:                          ; edi = operatore, rsi = a, rdx = b
    push rbx
    push r12
    push r13
    mov r13d, edi
    mov r12, rdx
    mov rdi, rsi
    call to_number
    mov rbx, rax
    mov rdi, r12
    call to_number
    movq xmm1, rax
    movq xmm0, rbx
    cmp r13d, '-'
    je .sub
    cmp r13d, '*'
    je .mul
    cmp r13d, '/'
    je .div
    cmp r13d, '%'
    je .mod
    cmp r13d, P_POW
    je .pow
    ; bit a bit
    mov rdi, rbx
    call to_int32
    mov r12d, eax
    movq rdi, xmm1
    call to_int32
    mov ecx, eax
    mov eax, r12d
    cmp r13d, '&'
    je .and
    cmp r13d, '|'
    je .or
    cmp r13d, '^'
    je .xor
    cmp r13d, P_SHL
    je .shl
    cmp r13d, P_SHR
    je .shr
    shr eax, cl                 ; >>>
    call u32_to_num
    jmp .out
.and:
    and eax, ecx
    jmp .sg
.or:
    or eax, ecx
    jmp .sg
.xor:
    xor eax, ecx
    jmp .sg
.shl:
    shl eax, cl
    jmp .sg
.shr:
    sar eax, cl
.sg:
    call i32_to_num
    jmp .out
.sub:
    subsd xmm0, xmm1
    jmp .fin
.mul:
    mulsd xmm0, xmm1
    jmp .fin
.div:
    divsd xmm0, xmm1
    jmp .fin
.mod:
    call fmod_d
    jmp .fin
.pow:
    call pow_d
.fin:
    movq rax, xmm0
.out:
    pop r13
    pop r12
    pop rbx
    ret

; compound_base: edi = operatore di assegnamento -> eax = operatore semplice
compound_base:
    mov eax, '+'
    cmp edi, P_ADDEQ
    je .r
    mov eax, '-'
    cmp edi, P_SUBEQ
    je .r
    mov eax, '*'
    cmp edi, P_MULEQ
    je .r
    mov eax, '/'
    cmp edi, P_DIVEQ
    je .r
    mov eax, '%'
    cmp edi, P_MODEQ
    je .r
    mov eax, '&'
    cmp edi, P_ANDEQ
    je .r
    mov eax, '|'
    cmp edi, P_OREQ
    je .r
    mov eax, P_SHL
    cmp edi, P_SHLEQ
    je .r
    mov eax, P_SHR
    cmp edi, P_SHREQ
    je .r
    mov eax, P_USHR
    cmp edi, P_USHREQ
    je .r
    mov eax, P_POW
    cmp edi, P_POWEQ
    je .r
    mov eax, '^'
.r:
    ret

; lassign_skip: edi = operatore, rsi = valore attuale -> 0 aritmetico, 1 salta, 2 assegna il lato destro
lassign_skip:
    cmp edi, P_ANDANDEQ
    je .and
    cmp edi, P_OROREQ
    je .or
    cmp edi, P_NULLEQ
    je .nul
    xor eax, eax
    ret
.and:
    mov rdi, rsi
    call to_bool
    test eax, eax
    jz .skip
    mov eax, 2
    ret
.or:
    mov rdi, rsi
    call to_bool
    test eax, eax
    jnz .skip
    mov eax, 2
    ret
.nul:
    mov rax, rsi
    IS_NULLISH
    ja .skip
    mov eax, 2
    ret
.skip:
    mov eax, 1
    ret

; ============================================================================
;  Oggetti e prototipi
; ============================================================================
; fn_prototype: rdi = funzione (puntatore) -> rax = prototipo (puntatore), lo crea se manca
; fn_prototype: rdi = funzione -> rax = il suo prototype (puntatore). Se e' stato
; messo un valore che non e' un oggetto (F.prototype = undefined), Object.prototype,
; come fa new; fn_prototype_get da' invece il valore com'e'.
fn_prototype:
    call fn_prototype_get
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .obj
    mov rcx, PTR_MASK
    and rax, rcx
    ret
.obj:
    mov rax, [proto_object]
    ret

; fn_prototype_get: rdi = funzione -> rax = valore di F.prototype (creato al primo uso)
fn_prototype_get:
    push rbx
    mov rbx, rdi
    mov rsi, [k_prototype]
    call obj_find
    test rax, rax
    jz .mk
    mov rax, [rax + 8]
    pop rbx
    ret
.mk:
    mov rdi, [proto_object]
    call obj_new
    push rax
    mov rdx, OBJ_TAG
    or rdx, rbx
    mov rdi, rax
    mov rsi, [k_constructor]
    call obj_put
    mov rdx, OBJ_TAG
    or rdx, [rsp]
    mov rdi, rbx
    mov rsi, [k_prototype]
    call obj_put
    pop rax
    mov rcx, OBJ_TAG
    or rax, rcx
    pop rbx
    ret

; instance_of: rdi = valore, rsi = funzione (valore) -> eax
instance_of:
    push rbx
    push r12
    mov rbx, rdi
    mov rax, rsi
    shr rax, 48
    cmp eax, 0xFFFB
    jne .bad
    mov r12, PTR_MASK
    and r12, rsi
    mov eax, [r12 + O_CLASS]
    cmp eax, C_FUNCTION
    je .ok
    cmp eax, C_PROXY            ; Proxy di una funzione: il suo bersaglio
    je .pxf
    cmp eax, C_NATIVE
    jne .bad
.ok:
    cmp eax, C_FUNCTION         ; static [Symbol.hasInstance](x) di una classe
    jne .nohi
    mov rsi, [k_hasinst]
    test rsi, rsi
    jnz .hk
    lea rdi, [c_hasinst]
    call intern_c
    mov [k_hasinst], rax
    mov rsi, rax
.hk:
    mov rdi, r12
    call obj_get
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .nohi
    mov rcx, PTR_MASK
    and rcx, rax
    cmp dword [rcx + O_CLASS], C_FUNCTION
    jne .nohi
    push rbx
    push rbx
    mov rdi, rax
    mov rsi, OBJ_TAG
    or rsi, r12
    mov rdx, rsp
    mov ecx, 1
    call call_function
    add rsp, 16
    mov rdi, rax
    call to_bool
    jmp .r
.nohi:
    mov rax, rbx
    shr rax, 48
    cmp eax, 0xFFFB
    jne .no
    mov rdi, r12
    call fn_prototype_get
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .badproto
    mov rcx, PTR_MASK
    and rax, rcx
    and rbx, rcx
    mov rbx, [rbx + O_PROTO]
.l:
    test rbx, rbx
    jz .no
    cmp rbx, rax
    je .yes
    mov rbx, [rbx + O_PROTO]
    jmp .l
.yes:
    mov eax, 1
    jmp .r
.no:
    xor eax, eax
.r:
    pop r12
    pop rbx
    ret
.pxf:
    mov rsi, [r12 + O_X]
    mov rdi, rbx
    pop r12
    pop rbx
    jmp instance_of
.bad:
    lea rdi, [m_instof]
    call throw_type
.badproto:
    lea rdi, [m_instproto]
    call throw_type

; parse_index: rdi = stringa -> rax = indice, o -1
parse_index:
    mov ecx, [rdi + JS_LEN]
    test ecx, ecx
    jz .no
    cmp ecx, 9
    ja .no
    lea rsi, [rdi + JS_DATA]
    xor eax, eax
.l:
    movzx edx, byte [rsi]
    sub edx, '0'
    cmp edx, 9
    ja .no
    imul eax, eax, 10
    add eax, edx
    inc rsi
    dec ecx
    jnz .l
    ret
.no:
    mov rax, -1
    ret

; has_property: rdi = oggetto (puntatore), rsi = chiave -> eax
has_property:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    mov eax, [rbx + O_CLASS]    ; elementi del DOM: anche le proprieta' calcolate (nodeType...)
    cmp eax, C_ELEMENT
    jb .l
    cmp eax, C_ABUF
    jae .l
    mov rax, [hook_get]
    test rax, rax
    jz .l
    mov rdi, rbx
    mov rsi, r12
    mov byte [hook_in], 1       ; ("href" in div: no, come nei browser)
    call rax
    mov byte [hook_in], 0
    test rax, rax
    jnz .yes
.l:
    test rbx, rbx
    jz .no
    cmp dword [rbx + O_CLASS], C_PROXY
    je .px
    mov rdi, rbx
    mov rsi, r12
    call obj_find
    test rax, rax
    jnz .yes
    cmp dword [rbx + O_CLASS], C_ARRAY
    jne .up
    cmp r12, [k_length]
    je .yes
    mov rdi, r12
    call parse_index
    cmp rax, -1
    je .up
    cmp eax, [rbx + O_LENGTH]
    jae .up
    mov rcx, [rbx + O_X]
    mov rdx, V_HOLE
    cmp [rcx + rax*8], rdx
    jne .yes
    jmp .no                     ; buco: nemmeno nei prototipi
.up:
    mov rbx, [rbx + O_PROTO]
    jmp .l
.yes:
    mov eax, 1
    jmp .r
.no:
    xor eax, eax
.r:
    pop r12
    pop rbx
    ret
.px:                            ; Proxy: __pxHas(p, k)
    mov rax, OBJ_TAG
    or rax, rbx
    mov rcx, STR_TAG
    or rcx, r12
    push rcx
    push rax
    mov edi, PX_HAS
    mov rsi, rsp
    mov edx, 2
    call px_call
    add rsp, 16
    mov rdi, rax
    call to_bool
    jmp .r

; copy_props: rdi = oggetto di destinazione (puntatore), rsi = valore sorgente
copy_props:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov rax, rsi
    shr rax, 48
    cmp eax, 0xFFFB
    jne .r
    mov r12, PTR_MASK
    and r12, rsi
    cmp dword [r12 + O_CLASS], C_ARRAY
    jne .props
    xor r13d, r13d
.al:
    cmp r13d, [r12 + O_LENGTH]
    jae .props
    cvtsi2sd xmm0, r13
    movq rax, xmm0
    push rax
    mov rdi, rax
    call num_to_str
    mov rsi, rax
    pop rax
    mov rcx, [r12 + O_X]
    mov rdx, [rcx + r13*8]
    mov rcx, V_HOLE
    cmp rdx, rcx
    je .alh
    mov rdi, rbx
    call obj_put
.alh:
    inc r13
    jmp .al
.props:
    xor r13d, r13d
.pl:
    cmp r13d, [r12 + O_COUNT]
    jae .r
    mov rax, r13
    shl rax, 4
    add rax, [r12 + O_PROPS]
    mov rsi, [rax]
    mov rdx, [rax + 8]
    cmp byte [rsi + JS_DATA], 1     ; campi privati e chiavi nascoste: no
    je .skip
    test dword [r12 + O_FLAGS], OF_NONENUM
    jz .put
    push rbx
    push rdx
    push rsi
    mov rbx, r12
    call ne_has
    pop rsi
    pop rdx
    pop rbx
    test eax, eax
    jnz .skip
.put:
    mov rdi, rbx
    call obj_put
.skip:
    inc r13
    jmp .pl
.r:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; iterate_to_array: rdi = valore, rsi = array di destinazione (puntatore): ne aggiunge gli elementi
iterate_to_array:
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFB
    je .obj
    cmp eax, 0xFFFA
    je .str
    jmp .bad
.obj:
    mov rbx, PTR_MASK
    and rbx, rdi
    cmp dword [rbx + O_CLASS], C_ARRAY
    jne .gen
    xor r13d, r13d
.ol:
    cmp r13d, [rbx + O_LENGTH]
    jae .r
    mov rcx, [rbx + O_X]
    mov rsi, [rcx + r13*8]
    mov rax, V_HOLE
    cmp rsi, rax
    jne .ol2
    mov rsi, V_UNDEF            ; [...a] e f(...a): i buchi diventano undefined
.ol2:
    mov rdi, r12
    call arr_push
    inc r13
    jmp .ol
.str:
    mov rbx, PTR_MASK
    and rbx, rdi
    xor r13d, r13d
.sl:
    cmp r13d, [rbx + JS_LEN]
    jae .r
    movzx eax, byte [rbx + JS_DATA + r13]
    mov ecx, 1
    cmp eax, 0xC0
    jb .go
    mov ecx, 2
    cmp eax, 0xE0
    jb .go
    mov ecx, 3
    cmp eax, 0xF0
    jb .go
    mov ecx, 4
.go:
    mov eax, [rbx + JS_LEN]
    sub eax, r13d
    cmp ecx, eax
    jbe .len
    mov ecx, eax
.len:
    lea rdi, [rbx + JS_DATA]
    add rdi, r13
    mov esi, ecx
    push rcx
    call str_new
    pop rcx
    add r13d, ecx
    mov rsi, STR_TAG
    or rsi, rax
    mov rdi, r12
    call arr_push
    jmp .sl
.r:
    pop r13
    pop r12
    pop rbx
    ret
.gen:                           ; un oggetto qualunque con [Symbol.iterator]
    call get_iterator
    mov rbx, rax
.gl:
    mov rdi, rbx
    call iter_step
    test edx, edx
    jz .r
    mov rsi, rax
    mov rdi, r12
    call arr_push
    jmp .gl
.bad:
    lea rdi, [m_notiter]
    call throw_type

; get_iterator: rdi = oggetto -> rax = iteratore (chiama obj[Symbol.iterator]())
get_iterator:
    push rbx
    mov rbx, rdi
    mov rsi, [sym_iterator]
    call get_member
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .bad
    mov rdi, rax
    mov rsi, rbx
    sub rsp, 8
    mov rdx, rsp
    xor ecx, ecx
    call call_function
    add rsp, 8
    pop rbx
    ret
.bad:
    lea rdi, [m_notiter]
    call throw_type

; iter_step: rdi = iteratore -> edx = 1 e rax = valore, oppure edx = 0 se ha finito
iter_step:
    push rbx
    push r12
    mov rbx, rdi
    mov rsi, [k_next]
    call get_member
    mov rdi, rax
    mov rsi, rbx
    sub rsp, 8
    mov rdx, rsp
    xor ecx, ecx
    call call_function
    add rsp, 8
    mov r12, rax
    mov rdi, rax
    mov rsi, [k_done]
    call get_member
    mov rdi, rax
    call to_bool
    test eax, eax
    jnz .end
    mov rdi, r12
    mov rsi, [k_value]
    call get_member
    mov edx, 1
    pop r12
    pop rbx
    ret
.end:
    mov rax, V_UNDEF
    xor edx, edx
    pop r12
    pop rbx
    ret

; collect_keys: rdi = valore, rsi = array di destinazione: i nomi delle proprieta' (per for-in)
; nonenum: rbx = oggetto, rsi = chiave, rdi = valore -> eax = 1 se non e' enumerabile.
; Girino non ha attributi per proprieta': queste sono le regole che il JS rispetta sempre
; (Object.assign(Figlio, Padre) non deve copiare prototype).
nonenum:
    xor eax, eax
    cmp byte [keys_all], 0
    jne .r
    cmp rsi, [k_prototype]
    jne .c
    cmp dword [rbx + O_CLASS], C_FUNCTION
    je .yes
    cmp dword [rbx + O_CLASS], C_NATIVE
    je .yes
.c:
    mov rcx, rdi
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .r
    mov rcx, PTR_MASK
    and rcx, rdi
    cmp dword [rcx + O_CLASS], C_ACCESSOR
    jne .f
    mov rdx, [rcx + O_X]            ; get/set di classe: si guarda la funzione
    mov r8, rdx
    shr r8, 48
    cmp r8d, 0xFFFB
    jne .y2
    mov rcx, PTR_MASK
    and rcx, rdx
    jmp .f
.y2:
    mov rdx, [rcx + O_Y]
    mov r8, rdx
    shr r8, 48
    cmp r8d, 0xFFFB
    jne .r
    mov rcx, PTR_MASK
    and rcx, rdx
.f:
    cmp dword [rcx + O_CLASS], C_FUNCTION
    je .fn
    cmp dword [rcx + O_CLASS], C_NATIVE
    jne .r
.fn:
    cmp rsi, [k_constructor]
    je .yes
    test dword [rcx + O_FLAGS], OF_METHOD
    jz .r
    test dword [rbx + O_FLAGS], OF_CLASSHOME    ; solo nella classe: copiato altrove si elenca
    jz .r
.yes:
    mov eax, 1
.r:
    ret

; ne_has: rbx = oggetto, rsi = chiave -> eax = 1 se la chiave e' nell'elenco nascosto delle non enumerabili
ne_has:
    push rsi
    mov rsi, [k_ne]
    test rsi, rsi
    jnz .k
    lea rdi, [c_ne]
    call intern_c
    mov [k_ne], rax
    mov rsi, rax
.k:
    mov rdi, rbx
    call obj_find
    pop rsi
    test rax, rax
    jz .no
    mov rdi, [rax + 8]
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFB
    jne .no
    mov rax, PTR_MASK
    and rdi, rax
    call obj_find
    test rax, rax
    jz .no
    mov eax, 1
    ret
.no:
    xor eax, eax
    ret
c_ne: db 1, "ne", 0
c_hasinst: db 2, "Symbol.hasInstance", 3, "w", 0

; forin_protos: rdi = oggetto, rsi = array delle chiavi (puntatore): for-in elenca anche le chiavi
; enumerabili dei prototipi (non quelli della libreria, segnati OF_ALLNE), senza doppioni
forin_protos:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rsi
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFB
    jne .r
    mov rbx, PTR_MASK
    and rbx, rdi
.p:
    mov rbx, [rbx + O_PROTO]
    test rbx, rbx
    jz .r
    cmp dword [rbx + O_CLASS], C_OBJECT
    jne .p
    test dword [rbx + O_FLAGS], OF_ALLNE
    jnz .p
    cmp dword [rbx + O_COUNT], 0
    je .p
    xor edi, edi
    call arr_new
    mov r13, rax
    mov rdi, OBJ_TAG
    or rdi, rbx
    mov rsi, r13
    call collect_keys
    xor r14d, r14d
.k:
    cmp r14d, [r13 + O_LENGTH]
    jae .p
    mov rax, [r13 + O_X]
    mov r15, [rax + r14*8]
    inc r14d
    mov rax, [r12 + O_X]            ; c'e' gia'?
    mov ecx, [r12 + O_LENGTH]
.d:
    test ecx, ecx
    jz .add
    dec ecx
    cmp [rax + rcx*8], r15
    je .k
    jmp .d
.add:
    mov rdi, r12
    mov rsi, r15
    call arr_push
    jmp .k
.r:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

collect_keys:
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFB
    je .obj
    cmp eax, 0xFFFA
    jne .r
    mov rbx, PTR_MASK
    and rbx, rdi
    mov ecx, [rbx + JS_LEN]
    mov r13d, ecx
    xor ebx, ebx
    jmp .idx
.obj:
    mov rbx, PTR_MASK
    and rbx, rdi
    xor r13d, r13d
    cmp dword [rbx + O_CLASS], C_PROXY
    je .px
    cmp dword [rbx + O_CLASS], C_ARRAY
    je .alen
    cmp dword [rbx + O_CLASS], C_TYPED      ; tipizzati: anche loro i loro indici
    jne .props
.alen:
    mov r13d, [rbx + O_LENGTH]
.idx:
    xor eax, eax
    push rax
.il:
    cmp [rsp], r13
    jae .idone
    mov rax, [rsp]
    test rbx, rbx
    jz .nohole
    cmp dword [rbx + O_CLASS], C_ARRAY
    jne .nohole
    mov rcx, [rbx + O_X]
    mov rdx, V_HOLE
    cmp [rcx + rax*8], rdx
    jne .nohole
    inc qword [rsp]
    jmp .il
.nohole:
    cvtsi2sd xmm0, rax
    movq rdi, xmm0
    call num_to_str
    mov rsi, STR_TAG
    or rsi, rax
    mov rdi, r12
    call arr_push
    inc qword [rsp]
    jmp .il
.idone:
    pop rax
    test rbx, rbx
    jz .r
.props:
    xor r13d, r13d
.pl:
    cmp r13d, [rbx + O_COUNT]
    jae .r
    mov rax, r13
    shl rax, 4
    add rax, [rbx + O_PROPS]
    mov rsi, [rax]
    cmp byte [keys_all], 2          ; getOwnPropertySymbols: solo i simboli
    jne .psym
    cmp byte [rsi + JS_DATA], 2
    jne .pskip
    jmp .pn
.psym:
    cmp byte [rsi + JS_DATA], 2     ; campo privato (1) o simbolo (2): non si elenca
    jbe .pskip
    cmp rsi, [k_name]               ; il nome di una funzione non si elenca
    jne .pn
    cmp dword [rbx + O_CLASS], C_FUNCTION
    je .pskip
    cmp dword [rbx + O_CLASS], C_NATIVE
    je .pskip
.pn:
    cmp byte [keys_all], 0          ; chiavi segnate non enumerabili (defineProperty)
    jne .pn2
    cmp dword [rbx + O_CLASS], C_TYPED
    je .pn2
    test dword [rbx + O_FLAGS], OF_ALLNE
    jnz .pskip
    test dword [rbx + O_FLAGS], OF_NONENUM
    jz .pn2
    cmp dword [rbx + O_CLASS], C_TYPED
    je .pn2
    push rax
    push rsi
    call ne_has
    pop rsi
    test eax, eax
    pop rax
    jnz .pskip
.pn2:
    mov rdi, [rax + 8]
    call nonenum                    ; prototype, constructor, metodi di classe: nemmeno
    test eax, eax
    jnz .pskip
    mov rcx, STR_TAG
    or rsi, rcx
    mov rdi, r12
    call arr_push
.pskip:
    inc r13
    jmp .pl
.r:
    pop r13
    pop r12
    pop rbx
    ret
.px:                            ; Proxy: __pxKeys(p, modo) -> array di chiavi, aggiunte a r12
    movzx eax, byte [keys_all]
    cvtsi2sd xmm0, eax
    movq rax, xmm0
    push rax
    push rdi
    mov edi, PX_KEYS
    mov rsi, rsp
    mov edx, 2
    call px_call
    add rsp, 16
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .r
    mov rbx, PTR_MASK
    and rbx, rax
    cmp dword [rbx + O_CLASS], C_ARRAY
    jne .r
    xor r13d, r13d
.pxl:
    cmp r13d, [rbx + O_LENGTH]
    jae .r
    mov rax, [rbx + O_X]
    mov rsi, [rax + r13*8]
    mov rdi, r12
    call arr_push
    inc r13
    jmp .pxl

; copy_scope: rdi = ambiente -> rax = copia (stesse variabili, stesso genitore)
copy_scope:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov rdi, [rbx + SC_PARENT]
    call scope_new
    mov r12, rax
    mov rax, [rbx + SC_KIND]
    mov [r12 + SC_KIND], rax
    mov rax, [rbx + SC_THIS]
    mov [r12 + SC_THIS], rax
    xor r13d, r13d
.l:
    cmp r13d, [rbx + SC_COUNT]
    jae .r
    mov rax, r13
    shl rax, 4
    add rax, [rbx + SC_VARS]
    mov rsi, [rax]
    mov rdx, [rax + 8]
    cmp rdx, [sb_val]
    jne .nsb
    mov qword [sb_val], 0
.nsb:
    mov rdi, r12
    call scope_define
    inc r13
    jmp .l
.r:
    mov rax, r12
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  Espressioni
; ============================================================================
eval:                           ; rdi = nodo, rsi = ambiente -> rax
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    mov eax, [rbx]
    cmp eax, E_BIGINT
    ja ev_bad
    lea rcx, [rel ev_tab]
    jmp [rcx + rax*8]
ev_ret:
    pop r12
    pop rbx
    ret
ev_bad:
    lea rdi, [m_args]
    call throw_type
m_args: db "espressione non valida", 0

ev_num:
    mov rax, [rbx + JN_A]
    jmp ev_ret
ev_str:
    mov rax, [rbx + JN_A]
    mov rcx, STR_TAG
    or rax, rcx
    jmp ev_ret
ev_ident:                       ; con memoria (nel nodo) di dove si e' trovato: salti in JN_C (+1), posto in JN_D
    mov rcx, [rbx + JN_C]
    test rcx, rcx
    jz .slow
    mov rdi, r12
    dec rcx
.walk:
    test rcx, rcx
    jz .at
    mov rdi, [rdi + SC_PARENT]
    test rdi, rdi
    jz .slow
    dec rcx
    jmp .walk
.at:
    mov edx, [rbx + JN_D]
    cmp edx, [rdi + SC_COUNT]
    jae .slow
    shl rdx, 4
    add rdx, [rdi + SC_VARS]
    mov rax, [rdx]
    and rax, -4
    cmp rax, [rbx + JN_A]
    jne .slow
    mov rax, rdx
    call live_val
    jmp ev_ret
.slow:                          ; ricerca completa, contando i salti
    mov qword [rbx + JN_C], 0
    mov rdi, r12
    mov rsi, [rbx + JN_A]
    push r13
    xor r13d, r13d
.lv:
    test rdi, rdi
    jz .glob
    cmp qword [rdi + SC_KIND], SK_WITH
    je .with
    push rdi
    call scope_find_local
    pop rdi
    test rax, rax
    jnz .found
.next:
    mov rdi, [rdi + SC_PARENT]
    inc r13
    jmp .lv
.with:                          ; ambiente with: niente memoria del posto (dipende dall'oggetto)
    bts r13, 62
    push rdi
    mov rsi, [rbx + JN_A]
    call with_lookup
    pop rdi
    mov rsi, [rbx + JN_A]
    test rax, rax
    jz .next
    mov rax, [rax + 8]
    pop r13
    jmp ev_ret
.found:
    bt r13, 62
    jc .nocache
    mov rcx, rax
    sub rcx, [rdi + SC_VARS]
    shr rcx, 4
    mov [rbx + JN_D], rcx
    inc r13
    mov [rbx + JN_C], r13
.nocache:
    call live_val
    pop r13
    jmp ev_ret
.glob:
    pop r13
    mov rdi, r12
    mov rsi, [rbx + JN_A]
    call get_var
    jmp ev_ret
ev_true:
    mov rax, V_TRUE
    jmp ev_ret
ev_false:
    mov rax, V_FALSE
    jmp ev_ret
ev_null:
    mov rax, V_NULL
    jmp ev_ret
ev_undef:
    mov rax, V_UNDEF
    jmp ev_ret
ev_this:
    mov rdi, r12
    call lookup_this
    jmp ev_ret

ev_array:
    push r13
    push r14
    xor edi, edi
    call arr_new
    mov r14, rax
    mov r13, [rbx + JN_A]
.l:
    test r13, r13
    jz .d
    cmp dword [r13], E_SPREAD
    je .sp
    mov rax, V_HOLE
    cmp dword [r13], E_UNDEF    ; [1,,3]: il buco
    jne .nh
    cmp dword [r13 + JN_OP], 1
    je .hole
.nh:
    mov rdi, r13
    mov rsi, r12
    call eval
.hole:
    mov rdi, r14
    mov rsi, rax
    call arr_push
    jmp .n
.sp:
    mov rdi, [r13 + JN_A]
    mov rsi, r12
    call eval
    mov rdi, rax
    mov rsi, r14
    call iterate_to_array
.n:
    mov r13, [r13 + JN_NEXT]
    jmp .l
.d:
    mov rax, OBJ_TAG
    or rax, r14
    pop r14
    pop r13
    jmp ev_ret

ev_object:
    push r13
    push r14
    push r15
    mov rdi, [proto_object]
    call obj_new
    mov r14, rax
    test dword [rbx + JN_FLAGS], 0x100
    jz .nohome
    mov rdi, r12                ; metodi con super: un ambiente con %home = questo oggetto
    call scope_new
    mov r12, rax
    mov rdi, rax
    mov rsi, [home_kw]
    mov rdx, OBJ_TAG
    or rdx, r14
    call scope_define
.nohome:
    mov r13, [rbx + JN_A]
.l:
    test r13, r13
    jz .d
    cmp dword [r13 + JN_OP], 2
    je .sp
    mov rsi, [r13 + JN_A]
    test dword [r13 + JN_FLAGS], 1
    jz .k
    mov rdi, rsi
    mov rsi, r12
    call eval
    mov rdi, rax
    call key_from_value
    mov rsi, rax
.k:
    mov r15, rsi
    mov rdi, [r13 + JN_B]
    mov rsi, r12
    call eval
    mov rdx, rax
    mov rdi, r14
    mov rsi, r15
    mov ecx, [r13 + JN_OP]
    cmp ecx, 3                  ; get = 3, set = 4 (1 e 2 sono per le altre cose)
    jb .plainput
    sub ecx, 2
    call def_accessor
    jmp .n
.plainput:
    test ecx, ecx               ; { __proto__: v } (non calcolata): il prototipo dell'oggetto
    jnz .pput
    cmp rsi, [protok_kw]
    jne .pput
    test dword [r13 + JN_FLAGS], 1
    jnz .pput
    mov rax, V_NULL
    cmp rdx, rax
    je .pnull
    mov rax, rdx
    shr rax, 48
    cmp eax, 0xFFFB
    jne .n
    mov rax, PTR_MASK
    and rdx, rax
    mov [r14 + O_PROTO], rdx
    jmp .n
.pnull:
    mov qword [r14 + O_PROTO], 0
    jmp .n
.pput:
    call obj_put
    jmp .n
.sp:
    mov rdi, [r13 + JN_B]
    mov rsi, r12
    call eval
    mov rsi, rax
    mov rdi, r14
    call copy_props
.n:
    mov r13, [r13 + JN_NEXT]
    jmp .l
.d:
    mov rax, OBJ_TAG
    or rax, r14
    pop r15
    pop r14
    pop r13
    jmp ev_ret

ev_func:
    mov rdi, rbx
    mov rsi, r12
    call make_closure
    jmp ev_ret

ev_unary:
    mov rdi, [rbx + JN_A]
    mov rsi, r12
    call eval
    mov ecx, [rbx + JN_OP]
    cmp ecx, '!'
    je .not
    cmp ecx, 'v'
    je .void
    cmp ecx, '+'
    je .nb
    push rcx
    push rax
    mov rdi, rax
    call is_big
    pop rsi
    pop rdi
    test rax, rax
    jz .nb0
    call big_unary              ; -x, ~x di un BigInt
    jmp ev_ret
.nb0:
    mov ecx, edi
    mov rax, rsi
.nb:
    push rcx
    mov rdi, rax
    call to_number
    pop rcx
    cmp ecx, '-'
    jne .plus
    btc rax, 63
    jmp ev_ret
.plus:
    cmp ecx, '+'
    je ev_ret
    mov rdi, rax
    call to_int32
    not eax
    call i32_to_num
    jmp ev_ret
.not:
    mov rdi, rax
    call to_bool
    test eax, eax
    mov rax, V_TRUE
    mov rcx, V_FALSE
    cmovnz rax, rcx
    jmp ev_ret
.void:
    mov rax, V_UNDEF
    jmp ev_ret

ev_binary:
    push r13
    mov rdi, [rbx + JN_A]
    mov rsi, r12
    call eval
    mov r13, rax
    mov rdi, [rbx + JN_B]
    mov rsi, r12
    call eval
    mov rdx, rax
    mov rsi, r13
    mov edi, [rbx + JN_OP]
    call binop_apply
    pop r13
    jmp ev_ret

ev_logical:
    push r13
    mov rdi, [rbx + JN_A]
    mov rsi, r12
    call eval
    mov r13, rax
    mov ecx, [rbx + JN_OP]
    cmp ecx, P_ANDAND
    je .and
    cmp ecx, P_OROR
    je .or
    mov rax, r13                ; ??
    IS_NULLISH
    ja .keep
    jmp .rhs
.and:
    mov rdi, r13
    call to_bool
    test eax, eax
    jz .keep
    jmp .rhs
.or:
    mov rdi, r13
    call to_bool
    test eax, eax
    jnz .keep
.rhs:
    mov rdi, [rbx + JN_B]
    mov rsi, r12
    call eval
    pop r13
    jmp ev_ret
.keep:
    mov rax, r13
    pop r13
    jmp ev_ret

ev_cond:
    mov rdi, [rbx + JN_A]
    mov rsi, r12
    call eval
    mov rdi, rax
    call to_bool
    test eax, eax
    mov rdi, [rbx + JN_C]
    jz .e
    mov rdi, [rbx + JN_B]
.e:
    mov rsi, r12
    call eval
    jmp ev_ret

ev_seq:
    mov rdi, [rbx + JN_A]
    mov rsi, r12
    call eval
    mov rdi, [rbx + JN_B]
    mov rsi, r12
    call eval
    jmp ev_ret

ev_spread:
    mov rdi, [rbx + JN_A]
    mov rsi, r12
    call eval
    jmp ev_ret

ev_member:
    mov rdi, [rbx + JN_A]
    mov rsi, r12
    call eval
    mov ecx, [rbx + JN_LINE]    ; posizione per i messaggi d'errore
    mov [cur_line], ecx
    mov rcx, V_SHORT
    test dword [rbx + JN_FLAGS], 4
    jz .c1
    cmp rax, rcx
    je .end
.c1:
    test dword [rbx + JN_FLAGS], 1
    jz .go
    mov rdx, rax
    IS_NULLISH
    mov rax, rdx
    ja .go
    mov rax, V_SHORT
    jmp .end
.go:
    mov rdi, rax
    mov rsi, [rbx + JN_B]
    call get_member
.end:
    jmp chain_end

; chain_end: rax = risultato del nodo rbx: alla fine di una catena ?. l'interruzione e' undefined
chain_end:
    test dword [rbx + JN_FLAGS], 8
    jz ev_ret
    mov rcx, V_SHORT
    cmp rax, rcx
    jne ev_ret
    mov rax, V_UNDEF
    jmp ev_ret

ev_index:
    mov rdi, [rbx + JN_A]
    mov rsi, r12
    call eval
    mov ecx, [rbx + JN_LINE]    ; posizione per i messaggi d'errore
    mov [cur_line], ecx
    mov rcx, V_SHORT
    test dword [rbx + JN_FLAGS], 4
    jz .c1
    cmp rax, rcx
    je chain_end
.c1:
    push rax
    test dword [rbx + JN_FLAGS], 1
    jz .go
    IS_NULLISH
    ja .go
    pop rax
    mov rax, V_SHORT
    jmp chain_end
.go:
    mov rdi, [rbx + JN_B]
    mov rsi, r12
    call eval
    mov rsi, rax
    pop rdi
    call get_index
    jmp chain_end

ev_template:
    push r13
    push r14
    mov r13, [str_empty]
    mov r14, [rbx + JN_A]
.l:
    test r14, r14
    jz .d
    mov rdi, r14
    mov rsi, r12
    call eval
    mov rdi, rax
    call to_string
    mov rdi, r13
    mov rsi, rax
    call str_concat
    mov r13, rax
    mov r14, [r14 + JN_NEXT]
    jmp .l
.d:
    mov rax, STR_TAG
    or rax, r13
    pop r14
    pop r13
    jmp ev_ret

ev_typeof:
    mov rdi, [rbx + JN_A]
    cmp dword [rdi], E_IDENT
    jne .gen
    mov rsi, [rdi + JN_A]
    mov rdi, r12
    call get_var_soft
    test edx, edx
    jnz .have
    mov rax, STR_TAG
    or rax, [str_undefined]
    jmp ev_ret
.gen:
    mov rsi, r12
    call eval
.have:
    mov rdi, rax
    call js_typeof
    mov rcx, STR_TAG
    or rax, rcx
    jmp ev_ret

ev_delete:
    mov rax, [rbx + JN_A]
    mov ecx, [rax]
    cmp ecx, E_MEMBER
    je .m
    cmp ecx, E_INDEX
    je .i
    mov rax, V_TRUE
    jmp ev_ret
.m:
    mov rdi, [rax + JN_A]
    mov rsi, r12
    call eval
    mov rdx, [rbx + JN_A]
    mov rsi, [rdx + JN_B]
    jmp .do
.i:
    mov rdi, [rax + JN_A]
    mov rsi, r12
    call eval
    push rax
    mov rdx, [rbx + JN_A]
    mov rdi, [rdx + JN_B]
    mov rsi, r12
    call eval
    mov rdi, rax
    call key_from_value
    mov rsi, rax
    pop rax
.do:
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .t
    mov rdi, PTR_MASK
    and rdi, rax
    cmp dword [rdi + O_CLASS], C_PROXY
    je .px
    test dword [rdi + O_FLAGS], OF_SEALED
    jnz .sealed
    call obj_delete
.t:
    mov rax, V_TRUE
    jmp ev_ret

.sealed:
    mov rax, V_FALSE
    jmp ev_ret
.px:                            ; Proxy: __pxDel(p, k)
    mov rcx, STR_TAG
    or rcx, rsi
    push rcx
    push rax
    mov edi, PX_DEL
    mov rsi, rsp
    mov edx, 2
    call px_call
    add rsp, 16
    mov rdi, rax
    call to_bool
    mov ecx, eax
    mov rax, V_FALSE
    test ecx, ecx
    jz ev_ret
    mov rax, V_TRUE
    jmp ev_ret

; ---- bersagli di assegnamento: r13 = nodo, r12 = ambiente; r15 = oggetto, rbp = indice ----
tgt_prep:
    xor r15d, r15d
    xor ebp, ebp
    mov eax, [r13]
    cmp eax, E_MEMBER
    je .m
    cmp eax, E_INDEX
    je .i
    ret
.m:
    mov rdi, [r13 + JN_A]
    mov rsi, r12
    call eval
    mov r15, rax
    ret
.i:
    mov rdi, [r13 + JN_A]
    mov rsi, r12
    call eval
    mov r15, rax
    mov rdi, [r13 + JN_B]
    mov rsi, r12
    call eval
    mov rbp, rax
    ret
tgt_fetch:
    mov eax, [r13]
    cmp eax, E_IDENT
    je .id
    cmp eax, E_MEMBER
    je .m
    mov rdi, r15
    mov rsi, rbp
    jmp get_index
.id:
    mov rdi, r12
    mov rsi, [r13 + JN_A]
    jmp get_var
.m:
    mov rdi, r15
    mov rsi, [r13 + JN_B]
    jmp get_member
tgt_store:                      ; rdx = valore
    mov eax, [r13]
    cmp eax, E_IDENT
    je .id
    cmp eax, E_MEMBER
    je .m
    mov rdi, r15
    mov rsi, rbp
    jmp set_index
.id:
    mov rdi, r12
    mov rsi, [r13 + JN_A]
    jmp set_var
.m:
    mov rdi, r15
    mov rsi, [r13 + JN_B]
    jmp set_member

ev_assign:
    push r13
    push r14
    push r15
    push rbp
    mov r13, [rbx + JN_A]
    mov r14d, [rbx + JN_OP]
    mov eax, [r13]
    cmp eax, E_IDENT
    je .simple
    cmp eax, E_MEMBER
    je .simple
    cmp eax, E_INDEX
    je .simple
    mov rdi, [rbx + JN_B]
    mov rsi, r12
    call eval
    push rax
    mov rdi, r13
    mov rsi, rax
    mov rdx, r12
    xor ecx, ecx
    call assign_pattern
    pop rax
    jmp .out
.simple:
    call tgt_prep
    cmp r14d, '='
    je .plain
    call tgt_fetch
    push rax
    mov edi, r14d
    mov rsi, rax
    call lassign_skip
    cmp eax, 1
    je .skip
    cmp eax, 2
    je .lval
    mov rdi, [rbx + JN_B]
    mov rsi, r12
    call eval
    mov rdx, rax
    pop rsi
    mov edi, r14d
    call compound_base
    mov edi, eax
    call binop_apply
    jmp .store
.lval:
    add rsp, 8
.plain:
    mov rdi, [rbx + JN_B]
    mov rsi, r12
    call eval
.store:
    push rax
    mov rdx, rax
    call tgt_store
    pop rax
    jmp .out
.skip:
    pop rax
.out:
    pop rbp
    pop r15
    pop r14
    pop r13
    jmp ev_ret

ev_update:
    push r13
    push r14
    push r15
    push rbp
    mov r13, [rbx + JN_A]
    mov eax, [r13]
    cmp eax, E_IDENT
    je .ok
    cmp eax, E_MEMBER
    je .ok
    cmp eax, E_INDEX
    je .ok
    lea rdi, [m_args]
    call throw_type
.ok:
    cmp eax, E_IDENT
    jne .slow
    mov rdi, r12
    mov rsi, [r13 + JN_A]
    call scope_find
    test rax, rax
    jz .slow
    lea rcx, [with_pair]
    cmp rax, rcx
    je .slow
    test byte [rax], 1
    jnz .slow
    mov rcx, [rax + 8]
    mov rdx, rcx
    shr rdx, 48
    cmp edx, 0xFFF9
    jae .slow
    movq xmm0, rcx
    movq xmm1, [rel one_d]
    cmp dword [rbx + JN_OP], P_INC
    jne .fdec
    addsd xmm0, xmm1
    jmp .fst
.fdec:
    subsd xmm0, xmm1
.fst:
    movq rdx, xmm0
    mov [rax + 8], rdx
    mov rax, rdx
    test dword [rbx + JN_FLAGS], 1
    jz .out
    mov rax, rcx
    jmp .out
.slow:
    call tgt_prep
    call tgt_fetch
    mov rdi, rax
    call to_number
    mov r14, rax                ; vecchio valore
    movq xmm0, rax
    movq xmm1, [rel one_d]
    cmp dword [rbx + JN_OP], P_INC
    jne .dec
    addsd xmm0, xmm1
    jmp .st
.dec:
    subsd xmm0, xmm1
.st:
    movq rdx, xmm0
    push rdx
    call tgt_store
    pop rax
    test dword [rbx + JN_FLAGS], 1
    jz .out
    mov rax, r14
.out:
    pop rbp
    pop r15
    pop r14
    pop r13
    jmp ev_ret

; argomenti: r13 = lista di nodi, r12 = ambiente -> rax = array (puntatore)
eval_args:
    push rbx
    push r14
    xor edi, edi
    call arr_new
    mov rbx, rax
.l:
    test r13, r13
    jz .d
    cmp dword [r13], E_SPREAD
    je .sp
    mov rdi, r13
    mov rsi, r12
    call eval
    mov rdi, rbx
    mov rsi, rax
    call arr_push
    jmp .n
.sp:
    mov rdi, [r13 + JN_A]
    mov rsi, r12
    call eval
    mov rdi, rax
    mov rsi, rbx
    call iterate_to_array
.n:
    mov r13, [r13 + JN_NEXT]
    jmp .l
.d:
    mov rax, rbx
    pop r14
    pop rbx
    ret

; BUILD_ARGS: valuta gli argomenti del nodo rbx (lista in JN_B) sulla pila macchina, senza toccare
; la memoria della pagina. Dopo: [rsp] = quanti, [rsp + 8] = byte del blocco, rbp = gli argomenti.
; Chi lo usa chiude con  add rsp, [rsp + 8]
%macro BUILD_ARGS 0
    mov r13, [rbx + JN_B]
    xor ecx, ecx
    xor eax, eax
    mov rsi, r13
%%cnt:
    test rsi, rsi
    jz %%cd
    cmp dword [rsi], E_SPREAD
    jne %%c1
    mov eax, 1
%%c1:
    inc ecx
    mov rsi, [rsi + JN_NEXT]
    jmp %%cnt
%%cd:
    test eax, eax
    jnz %%spread
    lea rax, [rcx*8 + 32 + 15]
    and rax, -16
    sub rsp, rax
    mov [rsp], rcx
    mov [rsp + 8], rax
    mov qword [rsp + 16], 0
    lea rbp, [rsp + 24]
%%fill:
    test r13, r13
    jz %%done
    mov rdi, r13
    mov rsi, r12
    call eval
    mov rcx, [rsp + 16]
    mov [rbp + rcx*8], rax
    inc rcx
    mov [rsp + 16], rcx
    mov r13, [r13 + JN_NEXT]
    jmp %%fill
%%spread:
    call eval_args
    mov rbp, rax
    sub rsp, 32
    mov eax, [rbp + O_LENGTH]
    mov [rsp], rax
    mov qword [rsp + 8], 32
    mov rbp, [rbp + O_X]
%%done:
%endmacro

ev_call:
    push r13
    push r14
    push r15
    push rbp
    mov eax, [rbx + JN_LINE]
    mov [cur_line], eax
    mov r13, [rbx + JN_A]
    mov eax, [r13]
    cmp eax, E_MEMBER
    je .mem
    cmp eax, E_INDEX
    je .idx
    cmp eax, E_SUPER
    je .supercall
    mov rdi, r13
    mov rsi, r12
    call eval
    mov r14, rax
    mov r15, V_UNDEF
    jmp .have
.supercall:                     ; super(...): il costruttore del genitore, sullo stesso this
    mov rdi, r12
    mov rsi, [parent_kw]
    call get_var
    mov r14, rax
    mov rdi, r12
    call lookup_this
    mov r15, rax
    mov rax, r14                ; un genitore di tipo base inizializza i suoi campi prima del corpo
    shr rax, 48
    cmp eax, 0xFFFB
    jne .have
    mov rdi, PTR_MASK
    and rdi, r14
    mov rsi, r15
    call init_if_base
    jmp .have
.mem:
    mov rax, [r13 + JN_A]
    cmp dword [rax], E_SUPER
    jne .mem2
    mov rdi, r12                ; super.metodo(...): si cerca nel prototipo del genitore, this resta questo
    call super_proto
    mov rdi, rax
    mov rsi, [r13 + JN_B]
    call get_member
    mov r14, rax
    mov rdi, r12
    call lookup_this
    mov r15, rax
    jmp .have
.mem2:
    mov rdi, [r13 + JN_A]
    mov rsi, r12
    call eval
    mov r15, rax
    mov rcx, V_SHORT
    test dword [r13 + JN_FLAGS], 4
    jz .m3
    cmp rax, rcx
    je .short
.m3:
    test dword [r13 + JN_FLAGS], 1
    jz .mget
    IS_NULLISH
    ja .mget
    jmp .short
.mget:
    mov rdi, r15
    mov rsi, [r13 + JN_B]
    call get_member
    mov r14, rax
    jmp .have
.idx:
    mov rdi, [r13 + JN_A]
    mov rsi, r12
    call eval
    mov r15, rax
    mov rcx, V_SHORT
    test dword [r13 + JN_FLAGS], 4
    jz .i3
    cmp rax, rcx
    je .short
.i3:
    test dword [r13 + JN_FLAGS], 1
    jz .iget
    IS_NULLISH
    ja .iget
    jmp .short
.iget:
    mov rdi, [r13 + JN_B]
    mov rsi, r12
    call eval
    mov rsi, rax
    mov rdi, r15
    call get_index
    mov r14, rax
.have:
    mov rcx, V_SHORT
    cmp r14, rcx                ; il chiamato viene da una catena interrotta
    je .short
    test dword [rbx + JN_FLAGS], 1
    jz .args
    mov rax, r14
    IS_NULLISH
    ja .args
.short:
    mov rax, V_SHORT
    jmp .out
.args:
    BUILD_ARGS
    mov rax, r14
    shr rax, 48
    cmp eax, 0xFFFB
    jne .nf
    mov rax, PTR_MASK
    and rax, r14
    mov ecx, [rax + O_CLASS]
    cmp ecx, C_FUNCTION
    je .go
    cmp ecx, C_PROXY
    je .go
    cmp ecx, C_NATIVE
    jne .nf
.go:
    mov rax, [rbx + JN_A]           ; super(): il genitore riceve il new.target di questa classe
    cmp dword [rax], E_SUPER
    jne .go2
    cmp ecx, C_FUNCTION
    jne .go2
    mov rdi, r12
    call nt_lookup
    mov [pending_nt], rax
    mov dword [new_flag], 1
.go2:
    mov rax, [rbx + JN_A]       ; eval(...) diretto: il codice vede l'ambiente di chi chiama
    cmp dword [rax], E_IDENT
    jne .go3
    mov rax, [rax + JN_A]
    cmp rax, [k_evalname]
    jne .go3
    mov rax, r14
    shr rax, 48
    cmp eax, 0xFFFB
    jne .go3
    mov rax, PTR_MASK
    and rax, r14
    cmp dword [rax + O_CLASS], C_NATIVE
    jne .go3
    lea rcx, [nat_eval]
    cmp [rax + O_X], rcx
    jne .go3
    mov [direct_eval_scope], r12
.go3:
    mov rdi, r14
    mov rsi, r15
    mov rdx, rbp
    mov rcx, [rsp]
    call call_function
    add rsp, [rsp + 8]
    mov rcx, [rbx + JN_A]
    cmp dword [rcx], E_SUPER
    jne .out
    mov rcx, rax                ; super(): se il genitore ha restituito un altro oggetto
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .sdone
    mov rdi, PTR_MASK
    and rdi, r15
    mov rcx, PTR_MASK
    and rcx, rax
    cmp rdi, rcx
    je .sdone
    mov rdx, PTR_MASK           ; genitore scritto in JavaScript (es. HTMLElement dei custom
    and rdx, r14                ; elements): this diventa l'oggetto restituito, come in JS
    cmp dword [rdx + O_CLASS], C_FUNCTION
    je .sjs
    mov rdi, PTR_MASK           ; genitore nativo (Array, Error, Map...): l'oggetto nativo prende
    and rdi, r15                ; il prototipo della sottoclasse e diventa this
    mov rdi, [rdi + O_PROTO]
    mov rcx, PTR_MASK
    and rcx, rax
    mov [rcx + O_PROTO], rdi
.sjs:
    mov r15, rax
    mov rdi, r12
.sfs:
    test rdi, rdi
    jz .sdone
    cmp qword [rdi + SC_KIND], 1
    je .sfs2
    mov rdi, [rdi + SC_PARENT]
    jmp .sfs
.sfs2:
    mov [rdi + SC_THIS], r15
    jmp .sdone
.sdone:
    mov rdi, r12                ; finito super(): nascono i campi di questa classe
    mov rsi, [self_kw]
    call get_var
    mov rdi, PTR_MASK
    and rdi, rax
    test dword [rdi + O_FLAGS], 2
    jz .nf2
    mov rsi, r15
    call init_fields
.nf2:
    mov rax, r15
.out:
    pop rbp
    pop r15
    pop r14
    pop r13
    jmp chain_end
.nf:
    mov r13, [rbx + JN_A]
    mov eax, [r13]
    lea rdi, [c_expr]
    cmp eax, E_IDENT
    jne .nm
    mov rdi, [r13 + JN_A]
    add rdi, JS_DATA
    jmp .thr
.nm:
    cmp eax, E_MEMBER
    jne .thr
    mov rdi, [r13 + JN_B]
    add rdi, JS_DATA
.thr:
    call throw_not_function_str
c_expr: db "expression", 0

ev_new:
    push r13
    push r14
    push r15
    push rbp
    mov rdi, [rbx + JN_A]
    mov rsi, r12
    call eval
    mov r14, rax
    BUILD_ARGS
    mov rax, r14
    shr rax, 48
    cmp eax, 0xFFFB
    jne .nf
    mov r13, PTR_MASK
    and r13, r14
    mov eax, [r13 + O_CLASS]
    cmp eax, C_FUNCTION
    je .ok
    cmp eax, C_PROXY
    je .px
    cmp eax, C_NATIVE
    jne .nf
.ok:
    mov rdi, r13
    call fn_prototype
    mov rdi, rax
    call obj_new
    mov r15, OBJ_TAG
    or r15, rax
    mov rdi, r13
    mov rsi, r15
    call init_if_base
.nofi:
    mov dword [new_flag], 1
    mov rdi, r14
    mov rsi, r15
    mov rdx, rbp
    mov rcx, [rsp]
    call call_function
    add rsp, [rsp + 8]
    mov dword [new_flag], 0
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    je .out
    mov rax, r15
.out:
    pop rbp
    pop r15
    pop r14
    pop r13
    jmp ev_ret
.px:                            ; new su un Proxy: __pxConstruct(p, [argomenti])
    mov ecx, [rsp]
    mov edi, ecx
    call arr_new
    mov r15, rax
    xor r13d, r13d
.pxa:
    cmp r13, [rsp]
    jae .pxc
    mov rdi, r15
    mov rsi, [rbp + r13*8]
    call arr_push
    inc r13
    jmp .pxa
.pxc:
    add rsp, [rsp + 8]
    mov rax, OBJ_TAG
    or r15, rax
    push r15
    push r14
    mov edi, PX_NEW
    mov rsi, rsp
    mov edx, 2
    call px_call
    add rsp, 16
    jmp .out
.nf:
    lea rdi, [c_ctor]
    call throw_not_function_str
c_ctor: db "constructor", 0


; ============================================================================
;  Classi
; ============================================================================
; super_proto: rdi = ambiente -> rax = prototipo della classe genitore (valore), o undefined;
; nei metodi di un oggetto letterale il prototipo dell'oggetto (%home)
super_proto:
    push rbx
    mov rbx, rdi
.hl:
    test rbx, rbx
    jz .hn
    mov rdi, rbx
    mov rsi, [parent_kw]
    call scope_find_local
    test rax, rax
    jnz .hc
    mov rdi, rbx
    mov rsi, [home_kw]
    call scope_find_local
    test rax, rax
    jnz .hh
    mov rbx, [rbx + SC_PARENT]
    jmp .hl
.hh:
    pop rbx
    mov rax, [rax + 8]
    mov rcx, PTR_MASK
    and rax, rcx
    mov rax, [rax + O_PROTO]
    test rax, rax
    jz .hnull
    mov rcx, OBJ_TAG
    or rax, rcx
    ret
.hnull:
    mov rax, V_NULL
    ret
.hc:
    mov rax, [rax + 8]
    pop rbx
    jmp .hv
.hn:
    pop rbx
    mov rax, V_UNDEF
    ret
.hv:
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .u
    mov rdi, PTR_MASK
    and rdi, rax
    jmp fn_prototype_get
.u:
    mov rax, V_UNDEF
    ret

; nt_lookup: rdi = ambiente -> rax = new.target dell'ambiente di funzione (undefined se nessuno)
nt_lookup:
.l:
    test rdi, rdi
    jz .u
    cmp qword [rdi + SC_KIND], 1
    je .f
    mov rdi, [rdi + SC_PARENT]
    jmp .l
.f:
    mov rax, [rdi + SC_NT]
    test rax, rax
    jz .u
    ret
.u:
    mov rax, V_UNDEF
    ret

ev_bigint:
    mov rdi, [rbx + JN_A]
    call big_from_lit
    jmp ev_ret

ev_newtarget:
    mov rdi, r12
    call nt_lookup
    jmp ev_ret

ev_super:
    mov rdi, r12
    call super_proto
    jmp ev_ret

ev_class:
    push r13
    push r14
    push r15
    push rbp
    mov rdi, r12
    call scope_new
    mov r15, rax                ; l'ambiente della classe: ci vivono %parent e il nome
    mov rbp, V_UNDEF
    mov rdi, [rbx + JN_A]
    test rdi, rdi
    jz .np
    mov rsi, r12
    call eval
    mov rbp, rax
.np:
    mov rdi, r15
    mov rsi, [parent_kw]
    mov rdx, rbp
    call scope_define
    mov rdi, [rbx + JN_C]
    test rdi, rdi
    jnz .mk
    mov rax, rbp
    shr rax, 48
    mov rdi, [def_ctor_base]
    cmp eax, 0xFFFB
    jne .mk
    mov rdi, [def_ctor_derived]
.mk:
    mov rsi, r15
    call make_closure
    mov r13, PTR_MASK
    and r13, rax                ; costruttore
    mov rdi, r13
    call fn_prototype
    mov r14, rax                ; prototype
    mov rax, rbp
    shr rax, 48
    cmp eax, 0xFFFB
    jne .noinh
    mov rdi, PTR_MASK
    and rdi, rbp
    mov eax, [rdi + O_CLASS]
    cmp eax, C_FUNCTION
    je .pf
    cmp eax, C_NATIVE
    jne .noinh
.pf:
    or dword [r13 + O_FLAGS], 4 ; classe derivata: i suoi campi nascono dopo super()
    mov [r13 + O_PROTO], rdi    ; i metodi statici si ereditano
    call fn_prototype
    mov [r14 + O_PROTO], rax    ; e quelli d'istanza
.noinh:
    or dword [r13 + O_FLAGS], OF_CLASSHOME
    or dword [r14 + O_FLAGS], OF_CLASSHOME
    mov rdi, r15
    mov rsi, [self_kw]
    mov rdx, OBJ_TAG
    or rdx, r13
    call scope_define
    mov rdx, STR_TAG              ; name della classe
    or rdx, [str_empty]
    mov rsi, [rbx + JN_NAME]
    test rsi, rsi
    jz .cn
    mov rdx, STR_TAG
    or rdx, rsi
.cn:
    mov rdi, r13
    mov rsi, [k_name]
    call obj_put
    mov rsi, [rbx + JN_NAME]
    test rsi, rsi
    jz .nn
    mov rdi, r15
    mov rdx, OBJ_TAG
    or rdx, r13
    call scope_define
.nn:
    mov rbp, [rbx + JN_B]
.ml:
    test rbp, rbp
    jz .done
    cmp dword [rbp + JN_OP], 3
    je .field
    mov rsi, [rbp + JN_A]
    test dword [rbp + JN_FLAGS], 1
    jz .k1
    mov rdi, rsi
    mov rsi, r15
    call eval
    mov rdi, rax
    call key_from_value
    mov rsi, rax
.k1:
    push rsi
    mov rdi, [rbp + JN_B]
    mov rsi, r15
    call make_closure
    pop rsi
    mov rcx, PTR_MASK           ; metodo di classe: non enumerabile (collect_keys)
    and rcx, rax
    or dword [rcx + O_FLAGS], OF_METHOD
    mov rdx, rax
    mov rdi, r14
    test dword [rbp + JN_FLAGS], 2
    jz .t1
    mov rdi, r13
.t1:
    mov ecx, [rbp + JN_OP]
    test ecx, ecx
    jnz .acc
    call obj_put
    jmp .next
.acc:
    call def_accessor
    jmp .next
.field:
    test dword [rbp + JN_FLAGS], 2
    jnz .sfield
    or dword [r13 + O_FLAGS], 2     ; la classe ha campi d'istanza: li inizializza init_fields
    mov rdi, r13
    mov rsi, [class_kw]
    mov rdx, rbx
    call obj_put
    mov rdi, r13
    mov rsi, [cs_kw]
    mov rdx, r15
    call obj_put
    jmp .next
.sfield:                        ; static x = ...
    mov rsi, [rbp + JN_A]
    push rsi
    mov rdi, r15
    call scope_new
    mov qword [rax + SC_KIND], 1
    mov rcx, OBJ_TAG
    or rcx, r13
    mov [rax + SC_THIS], rcx
    mov rsi, rax
    mov rdi, [rbp + JN_B]
    test dword [rbp + JN_FLAGS], 8  ; static { ... }: si esegue, nessuna proprieta'
    jnz .sblock
    mov rax, V_UNDEF
    test rdi, rdi
    jz .sv
    call eval
.sv:
    mov rdx, rax
    pop rsi
    mov rdi, r13
    call obj_put
    jmp .next
.sblock:
    call exec
    pop rsi
.next:
    mov rbp, [rbp + JN_NEXT]
    jmp .ml
.done:
    mov rax, OBJ_TAG
    or rax, r13
    pop rbp
    pop r15
    pop r14
    pop r13
    jmp ev_ret

; init_if_base: rdi = costruttore (puntatore), rsi = this: una classe base inizializza i campi subito
; __newNT(F, argomenti, nt): new F(...argomenti) con new.target = nt (Reflect.construct)
global nat_newnt
nat_newnt:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, [rsi]              ; F
    mov r12, [rsi + 8]          ; array degli argomenti
    mov r13, [rsi + 16]         ; nt
    mov rax, PTR_MASK
    mov rdi, rbx
    and rdi, rax
    mov rax, r13
    shr rax, 48
    cmp eax, 0xFFFB
    je .ntok
    mov r13, rbx
.ntok:
    mov rdi, r13
    mov rax, PTR_MASK
    and rdi, rax
    call fn_prototype           ; il prototipo viene da nt
    mov rdi, rax
    call obj_new
    mov r15, OBJ_TAG
    or r15, rax
    mov rdi, rbx
    mov rax, PTR_MASK
    and rdi, rax
    mov rsi, r15
    call init_if_base
    xor r14d, r14d              ; argomenti: puntatore e numero
    xor ecx, ecx
    mov rax, r12
    shr rax, 48
    cmp eax, 0xFFFB
    jne .call
    mov rax, PTR_MASK
    and r12, rax
    cmp dword [r12 + O_CLASS], C_ARRAY
    jne .call
    mov r14, [r12 + O_X]
    mov ecx, [r12 + O_LENGTH]
.call:
    mov rax, PTR_MASK
    and rax, rbx
    cmp dword [rax + O_CLASS], C_FUNCTION
    jne .nont
    mov [pending_nt], r13       ; new.target per la funzione JS chiamata
.nont:
    mov dword [new_flag], 1
    mov rdi, rbx
    mov rsi, r15
    mov rdx, r14
    call call_function
    mov dword [new_flag], 0
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    je .out
    mov rax, r15
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

init_if_base:
    cmp dword [rdi + O_CLASS], C_FUNCTION
    jne .r
    mov eax, [rdi + O_FLAGS]
    and eax, 6
    cmp eax, 2
    jne .r
    jmp init_fields
.r:
    ret

; init_fields: rdi = costruttore (puntatore), rsi = this (valore)
; esegue gli inizializzatori dei campi d'istanza: prima quelli dei genitori
init_fields:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
.own:
    test dword [rbx + O_FLAGS], 2
    jz .out
    mov rdi, rbx
    mov rsi, [class_kw]
    call obj_find
    mov r13, [rax + 8]
    mov rdi, rbx
    mov rsi, [cs_kw]
    call obj_find
    mov r14, [rax + 8]
    mov r15, [r13 + JN_B]
.l:
    test r15, r15
    jz .out
    cmp dword [r15 + JN_OP], 3
    jne .n
    test dword [r15 + JN_FLAGS], 2
    jnz .n
    mov rdi, r14
    call scope_new
    mov qword [rax + SC_KIND], 1
    mov [rax + SC_THIS], r12
    mov rsi, rax
    mov rdi, [r15 + JN_B]
    mov rax, V_UNDEF
    test rdi, rdi
    jz .p
    call eval
.p:
    mov rdx, rax
    mov rsi, [r15 + JN_A]
    mov rdi, PTR_MASK
    and rdi, r12
    call obj_put
.n:
    mov r15, [r15 + JN_NEXT]
    jmp .l
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret


; ============================================================================
;  Generatori: ogni generatore ha una pila sua (coroutine)
; ============================================================================
G_SAVED_RSP   equ 0             ; rsp del generatore quando e' sospeso
G_CALLER_RSP  equ 8             ; rsp di chi lo ha ripreso
G_STATE       equ 16            ; 0 nuovo, 1 sospeso, 2 in esecuzione, 3 finito
G_XFER        equ 24            ; valore che passa da una parte all'altra
G_MODE        equ 32            ; ripresa: 0 next, 1 throw, 2 return
G_OUTKIND     equ 40            ; uscita: 0 yield, 1 return, 2 eccezione
G_STACK       equ 48
G_FN          equ 56
G_THIS        equ 64
G_ARGS        equ 72
G_ARGC        equ 80
G_GEN_HT      equ 88            ; catena delle eccezioni del generatore
G_CALLER_HT   equ 96
G_DEPTH       equ 104
G_CALLER_DEPTH equ 112
G_PREV        equ 120
G_REG         equ 128
G_RETV        equ 136           ; return(v): il valore, mentre girano i finally
G_SIZEOF      equ 144
GEN_STACK     equ 256*1024

; coro_switch: rdi = dove salvare l'rsp attuale, rsi = nuovo rsp
coro_switch:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov [rdi], rsp
    mov rsp, rsi
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; gen_create: rdi = funzione (puntatore), rsi = this, rdx = argomenti, rcx = quanti -> rax = oggetto generatore
gen_create:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov edi, G_SIZEOF
    call palloc
    mov r15, rax
    mov rcx, OBJ_TAG
    or rcx, rbx
    mov [r15 + G_FN], rcx
    mov [r15 + G_THIS], r12
    mov [r15 + G_ARGC], r14
    mov qword [r15 + G_DEPTH], MAXDEPTH - 250
    lea rdi, [r14*8 + 8]
    call palloc
    mov [r15 + G_ARGS], rax
    xor ecx, ecx
.cp:
    cmp rcx, r14
    jae .cd
    mov rdx, [r13 + rcx*8]
    mov [rax + rcx*8], rdx
    inc rcx
    jmp .cp
.cd:
    mov rdi, [gen_proto]
    call obj_new
    mov dword [rax + O_CLASS], C_GENERATOR
    mov [rax + O_X], r15
    mov rcx, OBJ_TAG
    or rax, rcx
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; iter_result: rdi = valore, esi = done -> rax = { value, done }
iter_result:
    push rbx
    push r12
    mov rbx, rdi
    mov r12d, esi
    mov rdi, [proto_object]
    call obj_new
    push rax
    mov rdi, rax
    mov rsi, [k_value]
    mov rdx, rbx
    call obj_put
    mov rdx, V_FALSE
    test r12d, r12d
    jz .d
    mov rdx, V_TRUE
.d:
    mov rdi, [rsp]
    mov rsi, [k_done]
    call obj_put
    pop rax
    mov rcx, OBJ_TAG
    or rax, rcx
    pop r12
    pop rbx
    ret

; gen_resume: rdi = blocco, rsi = valore, edx = modo (0 next, 1 throw, 2 return) -> rax = { value, done }
gen_resume:
    push rbx
    push r12
    mov rbx, rdi
    mov [rbx + G_XFER], rsi
    mov [rbx + G_MODE], rdx
    mov eax, [rbx + G_STATE]
    cmp eax, 2
    je .running
    cmp eax, 3
    je .done
    test eax, eax
    jnz .go
    cmp edx, 1                  ; un generatore mai partito: throw/return lo chiudono subito
    je .closethrow
    cmp edx, 2
    je .closeret
    xor edi, edi                ; la sua pila
    mov esi, GEN_STACK
    mov edx, 3
    mov r10d, 0x4022
    mov r8, -1
    xor r9d, r9d
    SYS 9
    mov [rbx + G_STACK], rax
    mov rcx, [gen_reg]
    mov [rbx + G_REG], rcx
    mov [gen_reg], rbx
    lea rcx, [rax + GEN_STACK - 32]
    lea rdx, [rel gen_tramp]
    mov [rcx], rdx              ; "indirizzo di ritorno" della prima ripresa
    xor edx, edx
    lea rdi, [rcx - 48]
    mov r8d, 6
.z:
    mov [rdi + r8*8 - 8], rdx   ; registri salvati: zero
    dec r8d
    jnz .z
    mov [rbx + G_SAVED_RSP], rdi
.go:
    mov dword [rbx + G_STATE], 2
    mov rax, [cur_gen]
    mov [rbx + G_PREV], rax
    mov [cur_gen], rbx
    mov rax, [handler_top]
    mov [rbx + G_CALLER_HT], rax
    mov rax, [rbx + G_GEN_HT]
    mov [handler_top], rax
    mov rax, [call_depth]
    mov [rbx + G_CALLER_DEPTH], rax
    mov rax, [rbx + G_DEPTH]
    mov [call_depth], rax
    lea rdi, [rbx + G_CALLER_RSP]
    mov rsi, [rbx + G_SAVED_RSP]
    call coro_switch
    mov rax, [rbx + G_PREV]     ; di nuovo qui: il generatore ha prodotto o e' finito
    mov [cur_gen], rax
    cmp dword [rbx + G_STATE], 3
    jne .out
    mov rdi, [rbx + G_STACK]
    test rdi, rdi
    jz .out
    mov esi, GEN_STACK
    SYS 11                      ; la pila non serve piu'
    mov qword [rbx + G_STACK], 0
    lea rcx, [gen_reg]          ; fuori dall'elenco delle pile
.unl:
    mov rax, [rcx]
    test rax, rax
    jz .out
    cmp rax, rbx
    je .unf
    lea rcx, [rax + G_REG]
    jmp .unl
.unf:
    mov rax, [rbx + G_REG]
    mov [rcx], rax
.out:
    mov rdi, [rbx + G_XFER]
    cmp qword [rbx + G_OUTKIND], 2
    je .throw
    xor esi, esi
    cmp qword [rbx + G_OUTKIND], 1
    jne .res
    mov esi, 1
.res:
    call iter_result
    pop r12
    pop rbx
    ret
.throw:
    call js_throw
.running:
    lea rdi, [m_genrun]
    call throw_type
.done:
    cmp edx, 1
    je .closethrow
    mov rdi, V_UNDEF
    cmp edx, 2
    jne .dr
    mov rdi, [rbx + G_XFER]
.dr:
    mov esi, 1
    call iter_result
    pop r12
    pop rbx
    ret
.closethrow:
    mov dword [rbx + G_STATE], 3
    mov rdi, [rbx + G_XFER]
    call js_throw
.closeret:
    mov dword [rbx + G_STATE], 3
    mov rdi, [rbx + G_XFER]
    mov esi, 1
    call iter_result
    pop r12
    pop rbx
    ret

; gen_yield: rdi = valore -> rax = valore che arriva da next(v)
gen_yield:
    mov rbx, [cur_gen]
    test rbx, rbx
    jnz .ok
    lea rdi, [m_genout]
    call throw_type
.ok:
    mov [rbx + G_XFER], rdi
    mov qword [rbx + G_OUTKIND], 0
    mov dword [rbx + G_STATE], 1
    mov rax, [handler_top]
    mov [rbx + G_GEN_HT], rax
    mov rax, [rbx + G_CALLER_HT]
    mov [handler_top], rax
    mov rax, [call_depth]
    mov [rbx + G_DEPTH], rax
    mov rax, [rbx + G_CALLER_DEPTH]
    mov [call_depth], rax
    lea rdi, [rbx + G_SAVED_RSP]
    mov rsi, [rbx + G_CALLER_RSP]
    call coro_switch
    mov rbx, [cur_gen]          ; ripreso: chi ha chiamato ha gia' ripristinato le catene
    mov rax, [rbx + G_XFER]
    mov rcx, [rbx + G_MODE]
    test rcx, rcx
    jz .r
    cmp rcx, 1
    jne .ret
    mov rdi, rax
    call js_throw
.ret:                           ; return(v): si esce lanciando V_GENRET, cosi' girano i finally
    mov [rbx + G_RETV], rax
    mov rdi, V_GENRET
    call js_throw
.r:
    ret

gen_tramp:
    mov rbx, [cur_gen]
    mov dword [gen_starting], 1
    lea rdi, [rel gen_body]
    mov rsi, rbx
    xor edx, edx
    call run_protected
    mov rbx, [cur_gen]
    test edx, edx
    jnz .thrown
    mov qword [rbx + G_OUTKIND], 1
    mov rax, [gen_result]
    mov [rbx + G_XFER], rax
    jmp gen_leave
.thrown:
    mov rax, [exc_val]
    mov rcx, V_GENRET
    cmp rax, rcx
    je .retv
    mov qword [rbx + G_OUTKIND], 2
    mov [rbx + G_XFER], rax
    jmp gen_leave
.retv:
    mov qword [rbx + G_OUTKIND], 1
    mov rax, [rbx + G_RETV]
    mov [rbx + G_XFER], rax
gen_leave:                      ; rbx = blocco: si torna a chi ci aveva ripreso, per sempre
    mov dword [rbx + G_STATE], 3
    mov rax, [rbx + G_CALLER_HT]
    mov [handler_top], rax
    mov rax, [rbx + G_CALLER_DEPTH]
    mov [call_depth], rax
    lea rdi, [rbx + G_SAVED_RSP]
    mov rsi, [rbx + G_CALLER_RSP]
    call coro_switch
    ud2

gen_body:                       ; rdi = blocco
    mov rbx, rdi
    mov rdi, [rbx + G_FN]
    mov rsi, [rbx + G_THIS]
    mov rdx, [rbx + G_ARGS]
    mov rcx, [rbx + G_ARGC]
    call call_function
    mov [gen_result], rax
    ret

; native del prototipo dei generatori: this = rdi, argomenti = rsi, quanti = rdx
%macro GENNAT 2
%1:
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFB
    jne .bad
    mov rcx, PTR_MASK
    and rdi, rcx
    cmp dword [rdi + O_CLASS], C_GENERATOR
    jne .bad
    mov rax, V_UNDEF
    test rdx, rdx
    jz .a
    mov rax, [rsi]
.a:
    mov rdi, [rdi + O_X]
    mov rsi, rax
    mov edx, %2
    jmp gen_resume
.bad:
    lea rdi, [m_notgen]
    call throw_type
%endmacro
GENNAT nat_gen_next, 0
GENNAT nat_gen_throw, 1
GENNAT nat_gen_return, 2
nat_ret_this:
    mov rax, rdi
    ret
global nat_gen_next, nat_gen_throw, nat_gen_return, nat_ret_this, gen_proto

ev_regex:                       ; /testo/flags -> __regex("/testo/flags")
    mov rdi, [global_scope]
    mov rsi, [regex_kw]
    call scope_find
    test rax, rax
    jz ev_bad
    mov rdi, [rax + 8]
    mov rax, STR_TAG
    or rax, [rbx + JN_A]
    push rax
    mov rsi, V_UNDEF
    mov rdx, rsp
    mov ecx, 1
    call call_function
    add rsp, 8
    jmp ev_ret

ev_tagged:                      ; tag`a${x}b` -> __tagged(tag, ["a","b"], [x], raw)
    push r13
    push r14
    push r15
    push rbp
    mov rdi, [rbx + JN_A]
    mov rsi, r12
    call eval
    mov r13, rax                ; funzione
    sub rsp, 24                 ; [rsp] testo cotto corrente, [rsp+8] grezzo, [rsp+16] array dei grezzi
    mov [rsp + 16], r13         ; (radice per il GC finche' non si sovrascrive)
    xor edi, edi
    call arr_new
    mov r14, rax                ; stringhe
    xor edi, edi
    call arr_new
    mov r15, rax                ; valori
    xor edi, edi
    call arr_new
    mov [rsp + 16], rax         ; grezzi
    mov rbp, [rbx + JN_B]
    mov rbp, [rbp + JN_A]
    call .reset
.l:
    test rbp, rbp
    jz .e
    test dword [rbp + JN_FLAGS], 1
    jz .x
    mov rax, STR_TAG
    or rax, [rbp + JN_A]
    mov [rsp], rax
    mov rax, STR_TAG
    or rax, [rbp + JN_B]
    mov [rsp + 8], rax
    jmp .n
.x:
    call .flush
    mov rdi, rbp
    mov rsi, r12
    call eval
    mov rdi, r15
    mov rsi, rax
    call arr_push
.n:
    mov rbp, [rbp + JN_NEXT]
    jmp .l
.reset:
    mov rax, STR_TAG
    or rax, [str_empty]
    mov [rsp + 8], rax
    mov [rsp + 16], rax
    ret
.flush:                         ; accoda il testo corrente (cotto e grezzo) e lo azzera
    mov rdi, r14
    mov rsi, [rsp + 8]
    call arr_push
    mov rdi, [rsp + 24]
    mov rsi, [rsp + 16]
    call arr_push
    jmp .reset
.e:
    call .flush
    mov rdx, [rsp + 16]
    add rsp, 24
    push rdx                    ; grezzi
    mov rdi, [global_scope]
    mov rsi, [tagged_kw]
    call scope_find
    test rax, rax
    jz ev_bad
    mov rcx, OBJ_TAG
    or r15, rcx
    or r14, rcx
    pop rdx
    or rdx, rcx
    push rdx
    push r15
    push r14
    push r13
    mov rdi, [rax + 8]
    mov rsi, V_UNDEF
    mov rdx, rsp
    mov ecx, 4
    call call_function
    add rsp, 32
    pop rbp
    pop r15
    pop r14
    pop r13
    jmp ev_ret

ev_yield:
    push r13
    mov rax, V_UNDEF
    mov rdi, [rbx + JN_A]
    test rdi, rdi
    jz .na
    mov rsi, r12
    call eval
.na:
    test dword [rbx + JN_FLAGS], 1
    jnz .deleg
    test dword [rbx + JN_FLAGS], 4
    jz .plainy
    push rax                    ; yield di async function*: { "\x01agy": v }, per distinguerlo da await
    push rax
    mov rdi, [proto_object]
    call obj_new
    mov [rsp + 8], rax
    mov rdi, rax
    mov rsi, [k_agy]
    mov rdx, [rsp]
    call obj_put
    pop rax
    pop rax
    mov rcx, OBJ_TAG
    or rax, rcx
.plainy:
    mov rdi, rax
    call gen_yield
    pop r13
    jmp ev_ret
.deleg:                         ; yield*: next(v) passa all'iterabile interno, il valore e' il suo ritorno
    mov rdi, rax
    call get_iterator
    mov r13, rax
    mov rax, V_UNDEF
    push rax                    ; [rsp] = valore da mandare all'interno
    push rax
.dl:
    mov rdi, r13
    mov rsi, [k_next]
    call get_member
    mov rdi, rax
    mov rsi, r13
    lea rdx, [rsp]
    mov ecx, 1
    call call_function
    mov [rsp + 8], rax          ; risultato del passo
    mov rdi, rax
    mov rsi, [k_done]
    call get_member
    mov rdi, rax
    call to_bool
    push rax
    mov rdi, [rsp + 16]
    mov rsi, [k_value]
    call get_member
    pop rcx
    test ecx, ecx
    jnz .dd
    mov rdi, rax
    call gen_yield
    mov [rsp], rax
    jmp .dl
.dd:
    add rsp, 16
    pop r13
    jmp ev_ret

; ============================================================================
;  Destrutturazione e assegnamento a un modello
; ============================================================================
; assign_pattern: rdi = bersaglio (nodo), rsi = valore, rdx = ambiente, ecx = 0 assegna, 1 let, 2 const
assign_pattern:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov rbx, rdi
    mov r13, rsi
    mov r12, rdx
    mov r14d, ecx
    mov eax, [rbx]
    cmp eax, E_IDENT
    je .id
    cmp eax, E_MEMBER
    je .mem
    cmp eax, E_INDEX
    je .idx
    cmp eax, E_ARRAY
    je .arr
    cmp eax, E_OBJECT
    je .obj
    cmp eax, E_ASSIGN
    je .dflt
    lea rdi, [m_args]
    call throw_type
.id:
    mov rdi, r12
    mov rsi, [rbx + JN_A]
    mov rdx, r13
    test r14d, r14d
    jz .setv
    cmp r14d, 2
    jne .def
    or rsi, 1
.def:
    call scope_define
    jmp .out
.setv:
    call set_var
    jmp .out
.mem:
    mov rdi, [rbx + JN_A]
    mov rsi, r12
    call eval
    mov rdi, rax
    mov rsi, [rbx + JN_B]
    mov rdx, r13
    call set_member
    jmp .out
.idx:
    mov rdi, [rbx + JN_A]
    mov rsi, r12
    call eval
    mov r15, rax
    mov rdi, [rbx + JN_B]
    mov rsi, r12
    call eval
    mov rsi, rax
    mov rdi, r15
    mov rdx, r13
    call set_index
    jmp .out
.dflt:
    mov rax, V_UNDEF
    cmp r13, rax
    jne .dgo
    mov rdi, [rbx + JN_B]
    mov rsi, r12
    call eval
    mov r13, rax
.dgo:
    mov rdi, [rbx + JN_A]
    mov rsi, r13
    mov rdx, r12
    mov ecx, r14d
    call assign_pattern
    jmp .out
.arr:
    xor edi, edi
    call arr_new
    mov r15, rax
    mov rdi, r13
    mov rsi, r15
    call iterate_to_array
    mov rbp, [rbx + JN_A]
    xor ebx, ebx                ; indice (rbx: il nodo non serve piu')
.al:
    test rbp, rbp
    jz .out
    mov eax, [rbp]
    cmp eax, E_UNDEF
    je .an
    cmp eax, E_SPREAD
    je .rest
    mov rdi, r15
    mov esi, ebx
    call arr_get
    mov rdi, rbp
    mov rsi, rax
    mov rdx, r12
    mov ecx, r14d
    call assign_pattern
.an:
    inc ebx
    mov rbp, [rbp + JN_NEXT]
    jmp .al
.rest:
    xor edi, edi
    call arr_new
    mov r13, rax
.rl:
    cmp ebx, [r15 + O_LENGTH]
    jae .rdone
    mov rdi, r15
    mov esi, ebx
    call arr_get
    mov rdi, r13
    mov rsi, rax
    call arr_push
    inc ebx
    jmp .rl
.rdone:
    mov rdi, [rbp + JN_A]
    mov rsi, OBJ_TAG
    or rsi, r13
    mov rdx, r12
    mov ecx, r14d
    call assign_pattern
    jmp .out
.obj:
    mov rax, r13
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFF9
    jne .oknn
    IS_NULLISH
    ja .oknn
    lea rdi, [m_nonobj]
    call throw_type
.oknn:
    mov rbp, [rbx + JN_A]
    mov r15, rsp                ; le chiavi gia' prese si impilano qui (servono a ...resto)
.ol:
    test rbp, rbp
    jz .oout
    cmp dword [rbp + JN_OP], 2
    je .orest
    mov rsi, [rbp + JN_A]
    test dword [rbp + JN_FLAGS], 1
    jz .ok
    mov rdi, rsi
    mov rsi, r12
    call eval
    mov rdi, rax
    call key_from_value
    mov rsi, rax
.ok:
    push rsi
    mov rdi, r13
    call get_member
    mov rdi, [rbp + JN_B]
    mov rsi, rax
    mov rdx, r12
    mov ecx, r14d
    call assign_pattern
    jmp .on
.orest:
    mov rdi, [proto_object]
    call obj_new
    mov rbx, rax
    mov rdi, rax
    mov rsi, r13
    call copy_props
    mov rcx, rsp
.odel:                          ; via le chiavi nominate prima del resto
    cmp rcx, r15
    jae .odd
    push rcx
    mov rdi, rbx
    mov rsi, [rcx]
    call obj_delete
    pop rcx
    add rcx, 8
    jmp .odel
.odd:
    mov rdi, [rbp + JN_B]
    mov rsi, OBJ_TAG
    or rsi, rbx
    mov rdx, r12
    mov ecx, r14d
    call assign_pattern
.on:
    mov rbp, [rbp + JN_NEXT]
    jmp .ol
.oout:
    mov rsp, r15
.out:
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  Istruzioni
; ============================================================================
exec:                           ; rdi = nodo, rsi = ambiente -> eax = esito
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    mov eax, [rbx + JN_LINE]
    mov [cur_line], eax
    test eax, 0xFFF00000
    jz .lib
    mov [cur_uline], eax        ; ultima riga di uno script della pagina
.lib:
    mov eax, [rbx]
    sub eax, S_EXPR
    cmp eax, S_WITH - S_EXPR
    ja ev_bad
    lea rcx, [rel ex_tab]
    jmp [rcx + rax*8]
ex_ret:
    pop r12
    pop rbx
    ret
ex_zero:
    xor eax, eax
    jmp ex_ret
ex_expr:
    mov rdi, [rbx + JN_A]
    cmp dword [rdi], E_ASSIGN       ; istruzione "nome += x": accumulo di stringhe sul posto
    jne .gen
    cmp dword [rdi + JN_OP], P_ADDEQ
    jne .gen
    mov rax, [rdi + JN_A]
    cmp dword [rax], E_IDENT
    jne .gen
    call sb_append
    test eax, eax
    jz .gen0
    mov rax, rdx
    jmp .cv
.gen0:
    mov rdi, [rbx + JN_A]
.gen:
    mov rsi, r12
    call eval
.cv:
    cmp r12, [global_scope]     ; valore di completamento (per eval)
    je .c
    cmp r12, [eval_scope]
    jne .nc
.c:
    mov [last_value], rax
.nc:
    xor eax, eax
    jmp ex_ret

ex_var:
    push r13
    push r14
    push r15
    mov r13, [rbx + JN_A]
    mov r14d, [rbx + JN_OP]
.l:
    test r13, r13
    jz .d
    mov r15, [r13 + JN_A]       ; bersaglio
    cmp dword [r15], E_IDENT
    jne .pat
    mov rax, [r13 + JN_B]
    test rax, rax
    jz .noinit
    mov rdi, rax
    mov rsi, r12
    call eval
    mov rdx, rax
    jmp .bind
.noinit:
    test r14d, r14d
    jz .n
    mov rdx, V_UNDEF
.bind:
    mov rsi, [r15 + JN_A]
    mov rdi, r12
    test r14d, r14d
    jz .setv
    cmp r14d, 2
    jne .def
    or rsi, 1
.def:
    call scope_define
    jmp .n
.setv:
    call set_var
    jmp .n
.pat:
    mov rdi, [r13 + JN_B]
    test rdi, rdi
    jnz .patinit
    lea rdi, [m_noinit]
    call throw_syntax_rt
.patinit:
    mov rsi, r12
    call eval
    mov rdi, r15
    mov rsi, rax
    mov rdx, r12
    mov ecx, r14d
    call assign_pattern
.n:
    mov r13, [r13 + JN_NEXT]
    jmp .l
.d:
    xor eax, eax
    pop r15
    pop r14
    pop r13
    jmp ex_ret

ex_if:
    mov rdi, [rbx + JN_A]
    mov rsi, r12
    call eval
    mov rdi, rax
    call to_bool
    test eax, eax
    jz .else
    mov rdi, [rbx + JN_B]
    jmp .run
.else:
    mov rdi, [rbx + JN_C]
    test rdi, rdi
    jz ex_zero
.run:
    mov rsi, r12
    call exec
    jmp ex_ret

; dopo il corpo di un ciclo: eax = esito. Esce a %1 se il ciclo finisce (break), a %2 se
; l'esito va propagato (return, o break/continue con l'etichetta di un ciclo piu' esterno).
%macro LOOPCTL 2
    cmp eax, X_BREAK
    jb %%n
    cmp eax, X_RETURN
    je %2
    mov rcx, [jump_label]
    test rcx, rcx
    jz %%own
    cmp rcx, [rbx + JN_NAME]
    jne %2
    mov qword [jump_label], 0
%%own:
    cmp eax, X_BREAK
    je %1
%%n:
%endmacro

ex_while:
.l:
    WATCHDOG
    mov rdi, [rbx + JN_A]
    mov rsi, r12
    call eval
    mov rdi, rax
    call to_bool
    test eax, eax
    jz ex_zero
    mov rdi, [rbx + JN_B]
    mov rsi, r12
    call exec
    LOOPCTL ex_zero, ex_ret
    jmp .l

ex_with:                        ; with (o) istruzione: un ambiente che cerca i nomi in o
    mov rdi, [rbx + JN_A]
    mov rsi, r12
    call eval
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    je .obj
    mov rcx, V_UNDEF            ; undefined/null: TypeError; altri primitivi: niente nomi
    cmp rax, rcx
    je .bad
    mov rcx, V_NULL
    cmp rax, rcx
    je .bad
    mov rdi, [rbx + JN_B]
    mov rsi, r12
    call exec
    jmp ex_ret
.obj:
    push rax
    mov rdi, r12
    call scope_new
    pop rcx
    mov qword [rax + SC_KIND], SK_WITH
    mov [rax + SC_NT], rcx
    mov rdi, [rbx + JN_B]
    mov rsi, rax
    call exec
    jmp ex_ret
.bad:
    lea rdi, [m_nonobj]
    call throw_type

ex_dowhile:
.l:
    WATCHDOG
    mov rdi, [rbx + JN_B]
    mov rsi, r12
    call exec
    LOOPCTL ex_zero, ex_ret
    mov rdi, [rbx + JN_A]
    mov rsi, r12
    call eval
    mov rdi, rax
    call to_bool
    test eax, eax
    jnz .l
    jmp ex_zero

ex_for:
    push r13
    mov r13, r12
    test dword [rbx + JN_FLAGS], JF_LET
    jz .init
    mov rdi, r12
    call scope_new
    mov r13, rax
.init:
    mov rdi, [rbx + JN_A]
    test rdi, rdi
    jz .l
    mov rsi, r13
    call exec
.l:
    WATCHDOG
    mov rdi, [rbx + JN_B]
    test rdi, rdi
    jz .body
    mov rsi, r13
    call eval
    mov rdi, rax
    call to_bool
    test eax, eax
    jz .zero
.body:
    mov rdi, [rbx + JN_D]
    mov rsi, r13
    call exec
    LOOPCTL .zero, .out
    mov eax, [rbx + JN_FLAGS]
    and eax, JF_LET | JF_CLOSURE
    cmp eax, JF_LET | JF_CLOSURE
    jne .upd
    mov rdi, r13
    call copy_scope
    mov r13, rax
.upd:
    mov rdi, [rbx + JN_C]
    test rdi, rdi
    jz .l
    mov rsi, r13
    call eval
    jmp .l
.zero:
    xor eax, eax
.out:
    pop r13
    jmp ex_ret

ex_forin:
    push r13
    push r14
    push r15
    push rbp
    mov rdi, [rbx + JN_B]
    mov rsi, r12
    call eval
    mov r15, rax
    cmp dword [rbx + JN_OP], 2
    je .await0
    cmp dword [rbx + JN_OP], 1
    jne .arr0
    mov rax, r15
    shr rax, 48
    cmp eax, 0xFFFB
    jne .arr0
    mov rcx, PTR_MASK
    and rcx, r15
    cmp dword [rcx + O_CLASS], C_ARRAY
    je .arr0
    mov rdi, r15                ; for-of su un oggetto iterabile: un valore alla volta
    call get_iterator
    mov r13, rax
    mov rbp, -1
    jmp .l
.arr0:
    xor edi, edi
    call arr_new
    mov r13, rax
    mov rdi, r15
    mov rsi, r13
    cmp dword [rbx + JN_OP], 1
    jne .keys
    call iterate_to_array
    jmp .go
.keys:
    push rdi
    push rsi
    call collect_keys
    pop rsi
    pop rdi
    call forin_protos
.go:
    xor ebp, ebp
.l:
    WATCHDOG
    cmp rbp, -1
    je .iter
    jl .aiter
    cmp ebp, [r13 + O_LENGTH]
    jae .zero
    mov rdi, r13
    mov esi, ebp
    call arr_get
    mov r15, rax
    inc ebp
    jmp .have
.iter:
    WATCHDOG
    mov rdi, r13
    call iter_step
    test edx, edx
    jz .zero
    mov r15, rax
    jmp .have
.await0:                        ; for await: obj[Symbol.asyncIterator]() o, se manca, l'iteratore normale
    mov rdi, r15
    mov rsi, [sym_asynciter]
    call get_member
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .async1
    mov rdi, rax
    mov rsi, r15
    sub rsp, 8
    mov rdx, rsp
    xor ecx, ecx
    call call_function
    add rsp, 8
    mov r13, rax
    mov rbp, -2                 ; iteratore asincrono: si attende il risultato di next()
    jmp .l
.async1:
    mov rdi, r15
    call get_iterator
    mov r13, rax
    mov rbp, -3                 ; iteratore normale: si attende ogni valore
    jmp .l
.aiter:
    cmp rbp, -2
    jne .aisync
    mov rdi, r13
    mov rsi, [k_next]
    call get_member
    mov rdi, rax
    mov rsi, r13
    sub rsp, 8
    mov rdx, rsp
    xor ecx, ecx
    call call_function
    add rsp, 8
    mov rdi, rax
    push rbx                    ; gen_yield cambia rbx (il nodo)
    push rbx
    call gen_yield              ; await
    pop rbx
    pop rbx
    mov r15, rax
    mov rdi, rax
    mov rsi, [k_done]
    call get_member
    mov rdi, rax
    call to_bool
    test eax, eax
    jnz .zero
    mov rdi, r15
    mov rsi, [k_value]
    call get_member
    mov r15, rax
    jmp .have
.aisync:
    mov rdi, r13
    call iter_step
    test edx, edx
    jz .zero
    mov rdi, rax
    push rbx
    push rbx
    call gen_yield              ; await
    pop rbx
    pop rbx
    mov r15, rax
.have:
    mov r14, r12                ; ambiente dell'iterazione
    mov rdi, [rbx + JN_A]
    xor ecx, ecx                ; modo
    cmp dword [rdi], S_VAR
    jne .bind
    mov ecx, [rdi + JN_OP]
    mov rax, [rdi + JN_A]       ; la S_DECL
    mov rdi, [rax + JN_A]       ; il bersaglio
    test ecx, ecx
    jz .bind
    push rcx
    push rdi
    mov rdi, r12
    call scope_new
    mov r14, rax
    pop rdi
    pop rcx
.bind:
    mov rsi, r15
    mov rdx, r14
    call assign_pattern
    mov rdi, [rbx + JN_C]
    mov rsi, r14
    call exec
    cmp r14, r12
    je .nofree
    push rax
    mov rdi, r14
    call scope_free
    pop rax
.nofree:
    LOOPCTL .close0, .close
    jmp .l
.close0:
    xor eax, eax
.close:                         ; uscita anticipata (break, return): iteratore.return() se c'e'
    test rbp, rbp
    jns .out
    push rax
    push qword [ret_val]        ; il return() dell'iteratore non deve cambiare il valore restituito
    mov rdi, r13
    call iter_close
    pop qword [ret_val]
    pop rax
    jmp .out
.zero:
    xor eax, eax
.out:
    pop rbp
    pop r15
    pop r14
    pop r13
    jmp ex_ret

; sb_append: rdi = nodo "nome += x" (r12 = ambiente) -> eax = 1 se fatto (rdx = nuovo valore), 0 se la
; variabile non e' una stringa semplice (allora non si e' valutato nulla). La stringa risultato ha spazio in
; piu' (il doppio): finche' nessuno legge la variabile (scope_find, live_val), i += seguenti scrivono in coda.
sb_append:
    push rbx
    push r13
    push r14
    push r15
    push rbp
    mov rbx, rdi
    mov rax, [rbx + JN_A]
    mov r13, [rax + JN_A]           ; il nome
    mov rdi, r12
    mov rsi, r13
    call scope_find0
    test rax, rax
    jz .bail
    lea rcx, [with_pair]
    cmp rax, rcx
    je .bail
    test byte [rax], 3              ; costante o binding vivo: la via normale
    jnz .bail
    mov r14, [rax + 8]
    mov rcx, r14
    shr rcx, 48
    cmp ecx, 0xFFFA
    jne .bail
    mov rdi, [rbx + JN_B]           ; da qui si deve finire: x
    mov rsi, r12
    call eval
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFA
    je .xs
    mov rdi, STR_TAG                ; non stringa: "" + x (ToPrimitive come per +)
    or rdi, [str_empty]
    mov rsi, rax
    call js_add
.xs:
    mov r15, PTR_MASK
    and r15, rax
    mov rdi, r12                    ; di nuovo la coppia (x puo' aver aggiunto variabili)
    mov rsi, r13
    call scope_find0
    test rax, rax
    jz .setv
    mov rbp, rax
    mov rdi, PTR_MASK
    and rdi, r14
    mov rsi, r15
    call concat_needs_merge
    jnz .merge
    cmp r14, [sb_val]
    jne .copy
    cmp rbp, [sb_slot]
    jne .copy
    cmp [rbp + 8], r14
    jne .copy
    mov rdi, PTR_MASK
    and rdi, r14
    call gc_blk_cap
    mov ecx, [rdi + JS_LEN]
    mov edx, [r15 + JS_LEN]
    lea r8, [rcx + rdx + JS_DATA + 1]
    cmp rax, r8
    jb .copy
    lea rax, [rdi + JS_DATA]        ; c'e' posto: in coda
    add rax, rcx
    add [rdi + JS_LEN], edx
    mov dword [rdi + JS_HASH], 0
    mov rdi, rax
    lea rsi, [r15 + JS_DATA]
    mov ecx, edx
    rep movsb
    mov byte [rdi], 0
    mov rdx, r14
    jmp .ok
.copy:
    mov rax, PTR_MASK
    and rax, r14
    mov ecx, [rax + JS_LEN]
    add ecx, [r15 + JS_LEN]
    mov r8, rcx
    lea rdi, [rcx*2 + 64 + JS_DATA + 1]     ; il doppio dello spazio
    push r8
    push r8
    call galloc_str
    pop r8
    pop r8
    mov [rax + JS_LEN], r8d
    mov dword [rax + JS_HASH], 0
    push rax
    lea rdi, [rax + JS_DATA]
    mov rsi, PTR_MASK
    and rsi, r14
    mov ecx, [rsi + JS_LEN]
    add rsi, JS_DATA
    rep movsb
    lea rsi, [r15 + JS_DATA]
    mov ecx, [r15 + JS_LEN]
    rep movsb
    mov byte [rdi], 0
    pop rdx
    mov rax, STR_TAG
    or rdx, rax
    mov [rbp + 8], rdx
    mov [sb_val], rdx
    mov [sb_slot], rbp
    jmp .ok
.merge:                             ; surrogati da unire: la via normale, senza accumulo
    mov rdi, PTR_MASK
    and rdi, r14
    mov rsi, r15
    call str_concat
    mov rdx, STR_TAG
    or rdx, rax
    mov [rbp + 8], rdx
    jmp .ok
.setv:                              ; la variabile e' sparita (non dovrebbe): set_var
    mov rdi, PTR_MASK
    and rdi, r14
    mov rsi, r15
    call str_concat
    mov rdx, STR_TAG
    or rdx, rax
    push rdx
    push rdx
    mov rdi, r12
    mov rsi, r13
    call set_var
    pop rdx
    pop rdx
.ok:
    mov eax, 1
    jmp .out
.bail:
    xor eax, eax
.out:
    pop rbp
    pop r15
    pop r14
    pop r13
    pop rbx
    ret

; iter_close: rdi = iteratore: chiama il suo return() se c'e'
iter_close:
    push rbx
    mov rbx, rdi
    mov rsi, [k_retkw]
    test rsi, rsi
    jnz .k
    lea rdi, [c_retkw]
    call intern_c
    mov [k_retkw], rax
    mov rsi, rax
.k:
    mov rdi, rbx
    call get_member
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .r
    mov rdi, rax
    mov rsi, rbx
    sub rsp, 8
    mov rdx, rsp
    xor ecx, ecx
    call call_function
    add rsp, 8
.r:
    pop rbx
    ret
c_retkw: db "return", 0

ex_return:
    mov rax, V_UNDEF
    mov rdi, [rbx + JN_A]
    test rdi, rdi
    jz .s
    mov rsi, r12
    call eval
.s:
    mov [ret_val], rax
    mov eax, X_RETURN
    jmp ex_ret
ex_break:
    mov rax, [rbx + JN_A]
    mov [jump_label], rax
    mov eax, X_BREAK
    jmp ex_ret
ex_continue:
    mov rax, [rbx + JN_A]
    mov [jump_label], rax
    mov eax, X_CONTINUE
    jmp ex_ret

ex_label:
    mov rdi, [rbx + JN_B]
    mov rsi, r12
    call exec
    cmp eax, X_BREAK
    jne ex_ret
    mov rcx, [jump_label]
    cmp rcx, [rbx + JN_A]
    jne ex_ret
    mov qword [jump_label], 0
    xor eax, eax
    jmp ex_ret

ex_block:
    push r13
    mov r13, r12
    test dword [rbx + JN_FLAGS], JF_SCOPE
    jz .run
    mov rdi, r12
    call scope_new
    mov r13, rax
    mov rdi, [rbx + JN_A]
    mov rsi, r13
    call hoist_functions
.run:
    mov rdi, [rbx + JN_A]
    mov rsi, r13
    call exec_list
    cmp r13, r12
    je .nofree
    push rax
    mov rdi, r13
    call scope_free
    pop rax
.nofree:
    pop r13
    jmp ex_ret

ex_throw:
    mov rdi, [rbx + JN_A]
    mov rsi, r12
    call eval
    mov rdi, rax
    jmp js_throw

ex_try:
    push r13
    push r14
    push r15
    push rbp
    lea rdi, [exec]
    mov rsi, [rbx + JN_A]
    mov rdx, r12
    call run_protected
    mov r13d, eax
    mov r14d, edx
    test r14d, r14d
    jz .afterc
    mov r15, [exc_val]
    mov rax, V_GENRET               ; return() di un generatore: niente catch, solo finally
    cmp r15, rax
    je .afterc
    cmp qword [rbx + JN_C], 0
    je .afterc
    mov rdi, r12
    call scope_new
    mov rbp, rax
    mov rsi, [rbx + JN_B]
    test rsi, rsi
    jz .nocv
    mov rsi, [rsi + JN_A]
    mov rdi, rbp
    mov rdx, r15
    call scope_define
.nocv:
    xor r14d, r14d
    cmp qword [rbx + JN_D], 0
    je .plain
    lea rdi, [exec]
    mov rsi, [rbx + JN_C]
    mov rdx, rbp
    call run_protected
    mov r13d, eax
    mov r14d, edx
    test r14d, r14d
    jz .afterc
    mov r15, [exc_val]
    jmp .afterc
.plain:
    mov rdi, [rbx + JN_C]
    mov rsi, rbp
    call exec
    mov r13d, eax
.afterc:
    mov rax, [rbx + JN_D]
    test rax, rax
    jz .nofin
    push qword [ret_val]
    mov rdi, rax
    mov rsi, r12
    call exec
    pop rcx
    test eax, eax
    jnz .out
    mov [ret_val], rcx
.nofin:
    test r14d, r14d
    jz .ok
    mov rdi, r15
    call js_throw
.ok:
    mov eax, r13d
.out:
    pop rbp
    pop r15
    pop r14
    pop r13
    jmp ex_ret

ex_switch:
    push r13
    push r14
    push r15
    mov rdi, [rbx + JN_A]
    mov rsi, r12
    call eval
    mov r13, rax
    mov rdi, r12
    call scope_new
    mov r15, rax
    mov r14, [rbx + JN_B]
.find:
    test r14, r14
    jz .nomatch
    mov rdi, [r14 + JN_A]
    test rdi, rdi
    jz .nx
    mov rsi, r15
    call eval
    mov rdi, r13
    mov rsi, rax
    call strict_eq
    test eax, eax
    jnz .run
.nx:
    mov r14, [r14 + JN_NEXT]
    jmp .find
.nomatch:
    mov r14, [rbx + JN_B]
.dl:
    test r14, r14
    jz .zero
    cmp qword [r14 + JN_A], 0
    je .run
    mov r14, [r14 + JN_NEXT]
    jmp .dl
.run:
    test r14, r14
    jz .zero
    mov rdi, [r14 + JN_B]
    mov rsi, r15
    call exec_list
    test eax, eax
    jnz .stop
    mov r14, [r14 + JN_NEXT]
    jmp .run
.stop:
    cmp eax, X_BREAK
    jne .out
    cmp qword [jump_label], 0
    jne .out
.zero:
    xor eax, eax
.out:
    pop r15
    pop r14
    pop r13
    jmp ex_ret

js_eval_init:
    ret

section .rodata
align 8
ev_tab:
    dq ev_bad, ev_num, ev_str, ev_ident, ev_true, ev_false, ev_null, ev_undef, ev_this
    dq ev_array, ev_object, ev_func, ev_unary, ev_binary, ev_logical, ev_assign, ev_update
    dq ev_cond, ev_call, ev_new, ev_member, ev_index, ev_seq, ev_template, ev_bad
    dq ev_typeof, ev_delete, ev_spread, ev_class, ev_super, ev_yield, ev_regex, ev_tagged
    dq ev_newtarget, ev_bigint
ex_tab:
    dq ex_expr, ex_var, ex_if, ex_for, ex_forin, ex_while, ex_dowhile, ex_return
    dq ex_break, ex_continue, ex_block, ex_zero, ex_try, ex_throw, ex_switch, ex_zero
    dq ev_bad, ev_bad, ex_label, ex_with
