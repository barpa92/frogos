; =============================================================================
;  Girino - jslib.asm: le funzioni native (le poche che servono davvero in
;  assembly); il resto della libreria standard e' in prelude.js, scritto in
;  JavaScript e interpretato da Girino stesso all'apertura di ogni pagina.
;  Una nativa riceve: rdi = this, rsi = argomenti, rdx = quanti, rcx = la
;  funzione, r8d = 1 se chiamata con new.
; =============================================================================
bits 64
%include "g.inc"
%include "js.inc"

extern galloc, palloc, str_new, str_from_c, str_concat, intern_c, obj_new, arr_new, arr_push
extern big_init, nat_eval
extern def_accessor, nat_gen_next, nat_gen_throw, nat_gen_return, nat_ret_this, gen_proto, sym_iterator
extern obj_find, obj_put, obj_get, native_new, key_from_value, to_string, to_number, to_bool
extern global_obj, proto_object, proto_function, proto_array, proto_string, proto_number
extern proto_boolean, proto_error, k_length, k_prototype, k_constructor, k_name, k_message
extern str_empty, str_undefined, num_to_str, call_function, collect_keys, parse_index
extern keys_all, global_scope, scope_find
extern ta_elsize, ta_rawload, ta_rawstore
extern pow_d, fmod_d, fn_prototype, js_run_script, throw_type, make_error, js_throw
extern nat_newnt
extern has_property, live_scope, get_index, script_url_c, script_id, script_register
extern num_is_int, str_to_num, js_typeof, get_member, arr_bad_len, arr_too_big

%macro ARG 2                    ; ARG registro, indice -> il valore, o undefined
    mov %1, V_UNDEF
    cmp rdx, %2
    jbe %%s
    mov %1, [rsi + %2*8]
%%s:
%endmacro

%macro DEF 3                    ; DEF oggetto, "nome", funzione
section .rodata
%%n: db %2, 0
section .text
    mov rdi, %1
    lea rsi, [%%n]
    lea rdx, [%3]
    call def_native
%endmacro

section .rodata
align 8
half_d:     dq 0.5
two52:      dq 4503599627370496.0
e_d:        dq 2.718281828459045
pi_d:       dq 3.141592653589793
rnd_mul:    dq 6364136223846793005
rnd_add:    dq 1442695040888963407
inv2_53:    dq 1.1102230246251565e-16
c_Object:   db "Object", 0
c_Function: db "Function", 0
c_Array:    db "Array", 0
c_String:   db "String", 0
c_Number:   db "Number", 0
c_Boolean:  db "Boolean", 0
c_Error:    db "Error", 0
c_empty_msg: db 0
c_TypeError: db "TypeError", 0
c_RangeError: db "RangeError", 0
c_ReferenceError: db "ReferenceError", 0
c_SyntaxError: db "SyntaxError", 0
c_EvalError: db "EvalError", 0
c_cause:    db "cause", 0
c_Math:     db "Math", 0
c_PI:       db "PI", 0
c_E:        db "E", 0
c_window:   db "window", 0
c_globalThis: db "globalThis", 0
c_NaN:      db "NaN", 0
c_Infinity: db "Infinity", 0
c_undefined: db "undefined", 0
prelude:    incbin "prelude.js"
prelude_end:

section .bss
rnd_state:  resq 1
nl_byte:    resb 8

section .text
global js_lib_init, console_write, def_native, global_def

; def_native: rdi = oggetto (puntatore), rsi = nome (C), rdx = codice -> rax = funzione (puntatore)
def_native:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r13, rdx
    mov rdi, rsi
    call intern_c
    mov r12, rax
    mov rdi, r13
    mov rsi, r12
    call native_new
    mov r13, rax
    mov rdx, OBJ_TAG
    or rdx, rax
    mov rdi, rbx
    mov rsi, r12
    call obj_put
    mov rdi, r13                ; il nome della funzione (Function.prototype.name)
    mov rsi, [k_name]
    mov rdx, STR_TAG
    or rdx, r12
    call obj_put
    mov rax, r13
    pop r13
    pop r12
    pop rbx
    ret

; def_ctor: rdi = dove metterlo (puntatore), rsi = nome (C), rdx = codice, rcx = prototipo (puntatore)
def_ctor:
    push rbx
    push r12
    mov r12, rcx
    call def_native
    mov rbx, rax
    mov rdx, OBJ_TAG
    or rdx, r12
    mov rdi, rbx
    mov rsi, [k_prototype]
    call obj_put
    mov rdx, OBJ_TAG
    or rdx, rbx
    mov rdi, r12
    mov rsi, [k_constructor]
    call obj_put
    mov rax, rbx
    pop r12
    pop rbx
    ret

; global_def: rdi = nome (C), rsi = valore
global_def:
    push rbx
    mov rbx, rsi
    call intern_c
    mov rsi, rax
    mov rdi, [global_obj]
    mov rdx, rbx
    call obj_put
    pop rbx
    ret

; ---------------------------------------------------------------------------------
; console_write: rdi = stringa, esi = livello (2 = errore) -> scrive riga su stdout/stderr
console_write:
    push rbx
    push r12
    mov rbx, rdi
    mov r12d, 1
    cmp esi, 2
    jne .w
    mov r12d, 2
.w:
    mov edi, r12d
    lea rsi, [rbx + JS_DATA]
    mov edx, [rbx + JS_LEN]
    test edx, edx
    jz .nl
    SYS 1
.nl:
    mov byte [nl_byte], 10
    mov edi, r12d
    lea rsi, [nl_byte]
    mov edx, 1
    SYS 1
    pop r12
    pop rbx
    ret

nat_print:                      ; __print(testo, livello)
    push rbx
    ARG rax, 1
    movq xmm0, rax
    cvttsd2si ebx, xmm0
    ARG rdi, 0
    call to_string
    mov rdi, rax
    mov esi, ebx
    call console_write
    mov rax, V_UNDEF
    pop rbx
    ret

; ---- numeri e matematica ----------------------------------------------------------
; num_arg: rdi = valore -> xmm0
%macro NUM0 0
    ARG rdi, 0
    call to_number
%endmacro

nat_floor:
    NUM0
    call floor_d
    movq rax, xmm0
    ret
nat_ceil:
    NUM0
    call ceil_d
    movq rax, xmm0
    ret
nat_trunc:
    NUM0
    movsd xmm1, [rel two52]
    movq rax, xmm0
    btr rax, 63
    movq xmm2, rax
    ucomisd xmm2, xmm1
    jae .r
    ucomisd xmm0, xmm0
    jp .r
    cvttsd2si rax, xmm0
    cvtsi2sd xmm0, rax
.r:
    movq rax, xmm0
    ret
nat_sqrt:
    NUM0
    sqrtsd xmm0, xmm0
    movq rax, xmm0
    ret

floor_d:                        ; xmm0 -> xmm0
    movq rax, xmm0
    btr rax, 63
    movq xmm2, rax
    ucomisd xmm2, [rel two52]
    jae .r
    ucomisd xmm0, xmm0
    jp .r
    cvttsd2si rax, xmm0
    cvtsi2sd xmm1, rax
    ucomisd xmm1, xmm0
    jbe .ok
    mov rax, 1
    cvtsi2sd xmm2, rax
    subsd xmm1, xmm2
.ok:
    movsd xmm0, xmm1
.r:
    ret
ceil_d:
    movq rax, xmm0
    btr rax, 63
    movq xmm2, rax
    ucomisd xmm2, [rel two52]
    jae .r
    ucomisd xmm0, xmm0
    jp .r
    cvttsd2si rax, xmm0
    cvtsi2sd xmm1, rax
    ucomisd xmm1, xmm0
    jae .ok
    mov rax, 1
    cvtsi2sd xmm2, rax
    addsd xmm1, xmm2
.ok:
    movsd xmm0, xmm1
.r:
    ret

nat_sin:
    NUM0
    sub rsp, 8
    movsd [rsp], xmm0
    fld qword [rsp]
    fsin
    fstp qword [rsp]
    mov rax, [rsp]
    add rsp, 8
    ret
nat_cos:
    NUM0
    sub rsp, 8
    movsd [rsp], xmm0
    fld qword [rsp]
    fcos
    fstp qword [rsp]
    mov rax, [rsp]
    add rsp, 8
    ret
nat_atan2:
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13, rdx
    ARG rdi, 1
    call to_number
    movq rbx, xmm0
    mov rsi, r12
    mov rdx, r13
    ARG rdi, 0
    call to_number
    sub rsp, 16
    movsd [rsp], xmm0           ; y
    mov [rsp + 8], rbx          ; x
    fld qword [rsp]
    fld qword [rsp + 8]
    fpatan
    fstp qword [rsp]
    mov rax, [rsp]
    add rsp, 16
    pop r13
    pop r12
    pop rbx
    ret
nat_log:
    NUM0
    sub rsp, 8
    movsd [rsp], xmm0
    fldln2
    fld qword [rsp]
    fyl2x
    fstp qword [rsp]
    mov rax, [rsp]
    add rsp, 8
    ret
nat_log2:
    NUM0
    sub rsp, 8
    movsd [rsp], xmm0
    fld1
    fld qword [rsp]
    fyl2x
    fstp qword [rsp]
    mov rax, [rsp]
    add rsp, 8
    ret
nat_log10:
    NUM0
    sub rsp, 8
    movsd [rsp], xmm0
    fldlg2
    fld qword [rsp]
    fyl2x
    fstp qword [rsp]
    mov rax, [rsp]
    add rsp, 8
    ret
nat_exp:
    NUM0
    movsd xmm1, xmm0
    movsd xmm0, [rel e_d]
    call pow_d
    movq rax, xmm0
    ret
nat_pow:
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13, rdx
    ARG rdi, 1
    call to_number
    movq rbx, xmm0
    mov rsi, r12
    mov rdx, r13
    ARG rdi, 0
    call to_number
    movq xmm1, rbx
    call pow_d
    movq rax, xmm0
    pop r13
    pop r12
    pop rbx
    ret
nat_rand32:                     ; __rand32() -> intero casuale a 32 bit dal kernel (getrandom)
    sub rsp, 8
    mov dword [rsp], 0
    mov rdi, rsp
    mov esi, 4
    xor edx, edx
    SYS 318
    mov eax, [rsp]
    add rsp, 8
    cvtsi2sd xmm0, rax
    movq rax, xmm0
    ret
nat_random:
    mov rax, [rnd_state]
    test rax, rax
    jnz .have
    rdtsc
    shl rdx, 32
    or rax, rdx
    or rax, 1
.have:
    imul rax, [rel rnd_mul]
    add rax, [rel rnd_add]
    mov [rnd_state], rax
    shr rax, 11
    cvtsi2sd xmm0, rax
    mulsd xmm0, [rel inv2_53]
    movq rax, xmm0
    ret
nat_now:
    sub rsp, 16
    mov edi, 0                  ; CLOCK_REALTIME
    mov rsi, rsp
    SYS 228
    mov rax, [rsp]
    imul rax, 1000
    mov rcx, [rsp + 8]
    mov rdx, rcx
    mov rcx, 1000000
    mov rax, [rsp + 8]
    xor edx, edx
    div rcx
    mov rcx, rax
    mov rax, [rsp]
    imul rax, 1000
    add rax, rcx
    add rsp, 16
    cvtsi2sd xmm0, rax
    movq rax, xmm0
    ret

; ---- conversioni ----------------------------------------------------------------
nat_String:
    cmp rdx, 0
    jne .a
    mov rax, STR_TAG
    or rax, [str_empty]
    ret
.a:
    mov rdi, [rsi]
    call to_string
    mov rcx, STR_TAG
    or rax, rcx
    ret
nat_Number:
    cmp rdx, 0
    jne .a
    xor eax, eax
    ret
.a:
    mov rdi, [rsi]
    jmp to_number
nat_Boolean:
    cmp rdx, 0
    je .f
    mov rdi, [rsi]
    call to_bool
    test eax, eax
    mov rax, V_FALSE
    mov rcx, V_TRUE
    cmovnz rax, rcx
    ret
.f:
    mov rax, V_FALSE
    ret
nat_Object:
    cmp rdx, 0
    je .new
    mov rax, [rsi]
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    je .r
.new:
    mov rdi, [proto_object]
    call obj_new
    mov rcx, OBJ_TAG
    or rax, rcx
.r:
    ret
nat_Function:
    mov rdi, .m
    call throw_type
.m: db "Function() non e' supportato", 0
nat_Array:
    push rbx
    push r12
    push r13
    mov rbx, rsi
    mov r12, rdx
    xor edi, edi
    call arr_new
    mov r13, rax
    cmp r12, 1
    jne .list
    mov rax, [rbx]
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFF9
    jb .len
.list:
    xor ecx, ecx
.l:
    cmp rcx, r12
    jae .d
    push rcx
    mov rdi, r13
    mov rsi, [rbx + rcx*8]
    call arr_push
    pop rcx
    inc rcx
    jmp .l
.len:
    movq xmm0, rax
    cvttsd2si r12, xmm0
    cvtsi2sd xmm1, r12
    ucomisd xmm0, xmm1
    jne arr_bad_len
    jp arr_bad_len
    test r12, r12
    js arr_bad_len
    mov rcx, 0xFFFFFFFF
    cmp r12, rcx
    ja arr_bad_len
    cmp r12, ARR_LIMIT
    ja arr_too_big
    xor ecx, ecx
.f:
    cmp rcx, r12
    jae .d
    push rcx
    mov rdi, r13
    mov rsi, V_HOLE             ; Array(n): n buchi
    call arr_push
    pop rcx
    inc rcx
    jmp .f
.d:
    mov rax, OBJ_TAG
    or rax, r13
    pop r13
    pop r12
    pop rbx
    ret

; errori: la funzione porta nel suo O_Y il prototipo
nat_Error:
    push rbx
    push r12
    mov rbx, rsi
    mov r12, rdx
    push rdi
    mov rdi, rcx
    call fn_prototype
    pop rdi                     ; this gia' figlio di F.prototype (new, o super() di una sottoclasse): si usa lui
    mov r8, rdi
    shr r8, 48
    cmp r8d, 0xFFFB
    jne .mk
    mov r8, PTR_MASK
    and r8, rdi
    mov r9, [r8 + O_PROTO]
.pc:
    test r9, r9
    jz .mk
    cmp r9, rax
    je .usethis
    mov r9, [r9 + O_PROTO]
    jmp .pc
.usethis:
    cmp dword [r8 + O_CLASS], C_OBJECT
    jne .mk
    mov rax, r8
    jmp .have
.mk:
    mov rdi, rax
    call obj_new
.have:
    mov dword [rax + O_CLASS], C_ERROR
    push rax
    test r12, r12
    jz .done
    mov rdi, [rbx]
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFF9
    je .opts
    call to_string
    mov rdx, STR_TAG
    or rdx, rax
    mov rdi, [rsp]
    mov rsi, [k_message]
    call obj_put
.opts:                          ; new Error(m, { cause })
    cmp r12, 2
    jb .done
    mov rdi, [rbx + 8]
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFB
    jne .done
    lea rdi, [c_cause]
    call intern_c
    push rax
    push rax
    mov rdi, [rbx + 8]
    mov rcx, PTR_MASK
    and rdi, rcx
    mov rsi, rax
    call has_property
    pop rsi
    pop rsi
    test eax, eax
    jz .done
    push rsi
    push rsi
    mov rdi, [rbx + 8]
    call get_member
    pop rsi
    pop rsi
    mov rdx, rax
    mov rdi, [rsp]
    call obj_put
.done:
    pop rax
    mov rcx, OBJ_TAG
    or rax, rcx
    pop r12
    pop rbx
    ret

; ---- funzioni ----------------------------------------------------------------------
nat_call:                       ; f.call(questo, ...)
    mov rax, rdi                ; la funzione
    mov rdi, rax
    xor r9d, r9d
    mov rax, V_UNDEF
    test rdx, rdx
    jz .go
    mov rax, [rsi]
    add rsi, 8
    dec rdx
.go:
    mov rcx, rdx
    mov rdx, rsi
    mov rsi, rax
    jmp call_function

nat_apply:                      ; f.apply(questo, array)
    push rbx
    mov rbx, rdi
    mov rax, V_UNDEF
    xor r8d, r8d
    xor r9d, r9d
    cmp rdx, 0
    je .go
    mov rax, [rsi]
    cmp rdx, 1
    je .go
    mov rcx, [rsi + 8]
    mov rdi, rcx
    shr rdi, 48
    cmp edi, 0xFFFB
    jne .go
    mov rdi, PTR_MASK
    and rcx, rdi
    cmp dword [rcx + O_CLASS], C_ARRAY
    jne .go
    mov r8, [rcx + O_X]
    mov r9d, [rcx + O_LENGTH]
    mov r10, V_HOLE             ; buchi: gli argomenti li vedono undefined (copia)
    mov r11, r9
.hl:
    test r11, r11
    jz .go
    dec r11
    cmp [r8 + r11*8], r10
    jne .hl
    push rax
    push r9
    push r8
    mov rdi, r9
    shl rdi, 3
    call galloc
    pop r8
    pop r9
    xor ecx, ecx
.hc:
    cmp rcx, r9
    jae .hd
    mov rdx, [r8 + rcx*8]
    mov r10, V_HOLE
    cmp rdx, r10
    jne .hs
    mov rdx, V_UNDEF
.hs:
    mov [rax + rcx*8], rdx
    inc rcx
    jmp .hc
.hd:
    mov r8, rax
    pop rax
.go:
    mov rdi, rbx
    mov rsi, rax
    mov rdx, r8
    mov rcx, r9
    pop rbx
    jmp call_function

nat_fname:                      ; __fname(f)
    mov rax, [rsi]
    mov rcx, PTR_MASK
    and rax, rcx
    mov ecx, [rax + O_CLASS]
    cmp ecx, C_NATIVE
    jne .js
    mov rax, [rax + O_Y]
    jmp .s
.js:
    mov rax, [rax + O_X]
    mov rcx, [rax + JN_NAME]
    mov rax, [rax + JN_C]
    test rax, rax
    jnz .s
    mov rax, rcx
    test rax, rax
    jnz .s
    mov rax, [str_empty]
.s:
    mov rcx, STR_TAG
    or rax, rcx
    ret

; ---- array ----------------------------------------------------------------------------
; array_like: rdi = this -> ZF = 0 se e' un vero array (sennò si passa al JS generico)
is_real_array:
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFB
    jne .no
    mov rax, PTR_MASK
    and rax, rdi
    cmp dword [rax + O_CLASS], C_ARRAY
    jne .no
    test esp, esp               ; ZF = 0
    ret
.no:
    cmp eax, eax                ; ZF = 1
    ret
; generic_call: rdi = this, rsi = argomenti, rdx = quanti, rcx = nome C della funzione del prelude
; (oggetti simili ad array: jQuery fa push.apply(this, elementi) su un oggetto suo)
generic_call:
    push rdi
    push rsi
    push rdx
    mov rdi, rcx
    call intern_c
    mov rsi, rax
    mov rdi, [global_scope]
    call scope_find
    pop rdx
    pop rsi
    pop rdi
    test rax, rax
    jz .u
    mov rcx, rdx
    mov rdx, rsi
    mov rsi, rdi
    mov rdi, [rax + 8]
    jmp call_function
.u:
    mov rax, V_UNDEF
    ret
c_pushg: db "__pushGeneric", 0
c_popg:  db "__popGeneric", 0

nat_push:
    call is_real_array
    jnz .arr
    lea rcx, [c_pushg]
    jmp generic_call
.arr:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov rcx, PTR_MASK
    and rbx, rcx
    test dword [rbx + O_FLAGS], OF_NOEXT
    jnz .frz
    mov r12, rsi
    mov r13, rdx
    xor ecx, ecx
.l:
    cmp rcx, r13
    jae .d
    push rcx
    mov rdi, rbx
    mov rsi, [r12 + rcx*8]
    call arr_push
    pop rcx
    inc rcx
    jmp .l
.d:
    mov eax, [rbx + O_LENGTH]
    cvtsi2sd xmm0, rax
    movq rax, xmm0
    pop r13
    pop r12
    pop rbx
    ret
.frz:
    lea rdi, [c_noext]
    call throw_type
c_noext: db "Cannot add property, object is not extensible", 0
nat_pop:
    call is_real_array
    jnz .arr
    lea rcx, [c_popg]
    jmp generic_call
.arr:
    mov rax, PTR_MASK
    and rdi, rax
    mov eax, [rdi + O_LENGTH]
    test eax, eax
    jz .e
    dec eax
    mov [rdi + O_LENGTH], eax
    mov rcx, [rdi + O_X]
    mov rax, [rcx + rax*8]
    mov rcx, V_HOLE
    cmp rax, rcx
    je .e
    ret
.e:
    mov rax, V_UNDEF
    ret
nat_isArray:
    mov rax, [rsi]
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .no
    mov rcx, PTR_MASK
    and rax, rcx
    cmp dword [rax + O_CLASS], C_ARRAY
    jne .no
    mov rax, V_TRUE
    ret
.no:
    mov rax, V_FALSE
    ret
nat_classof:                    ; __classOf(v): classe dell'oggetto, -1 se non lo e'
    mov rax, [rsi]
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .no
    mov rcx, PTR_MASK
    and rax, rcx
    mov eax, [rax + O_CLASS]
    cvtsi2sd xmm0, rax
    movq rax, xmm0
    ret
.no:
    mov rax, -1
    cvtsi2sd xmm0, rax
    movq rax, xmm0
    ret

; ---- oggetti ----------------------------------------------------------------------------
nat_symkeys:                    ; __symkeys(o): solo le chiavi Symbol (getOwnPropertySymbols)
    mov byte [keys_all], 2
    call nat_keys
    mov byte [keys_all], 0
    ret
nat_allkeys:                    ; __allkeys(o): anche le non enumerabili (getOwnPropertyNames)
    mov byte [keys_all], 1
    call nat_keys
    mov byte [keys_all], 0
    ret
nat_keys:
    push rbx
    mov rbx, [rsi]
    xor edi, edi
    call arr_new
    push rax
    mov rdi, rbx
    mov rsi, rax
    call collect_keys
    pop rax
    mov rcx, OBJ_TAG
    or rax, rcx
    pop rbx
    ret
nat_getacc:                     ; __getacc(o, k): propria, senza chiamare il getter ->
    push rbx                    ; [get, set] accessorio, [valore] dato, undefined se manca
    push r12
    push r13
    mov rbx, rsi
    cmp rdx, 2
    jb .none
    mov rax, [rbx]
    shr rax, 48
    cmp eax, 0xFFFB             ; solo oggetti
    jne .none
    mov rdi, [rbx + 8]
    call key_from_value
    mov rsi, rax
    mov rdi, PTR_MASK
    and rdi, [rbx]
    call obj_find
    test rax, rax
    jz .none
    mov r12, [rax + 8]          ; il valore grezzo
    xor edi, edi
    call arr_new
    mov r13, rax
    mov rax, r12
    shr rax, 48
    cmp eax, 0xFFFB
    jne .data
    mov rax, PTR_MASK
    and rax, r12
    cmp dword [rax + O_CLASS], C_ACCESSOR
    jne .data
    push rax
    mov rdi, r13
    mov rsi, [rax + O_X]
    call arr_push
    pop rax
    mov rdi, r13
    mov rsi, [rax + O_Y]
    call arr_push
    jmp .ret
.data:
    mov rdi, r13
    mov rsi, r12
    call arr_push
.ret:
    mov rax, OBJ_TAG
    or rax, r13
    pop r13
    pop r12
    pop rbx
    ret
.none:
    mov rax, V_UNDEF
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  ArrayBuffer, array tipizzati, DataView (il resto e' in prelude.js)
; ============================================================================
; anum: rdi = valore JS -> rax intero (troncato; NaN e non numeri: 0)
anum:
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFF9
    jae .z
    movq xmm0, rdi
    ucomisd xmm0, xmm0
    jp .z
    cvttsd2si rax, xmm0
    ret
.z:
    xor eax, eax
    ret
; aobj: rdi = valore JS -> rax = puntatore all'oggetto, o 0
aobj:
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFB
    jne .z
    mov rax, PTR_MASK
    and rax, rdi
    ret
.z:
    xor eax, eax
    ret
anumret:                        ; rax intero -> rax numero JS
    cvtsi2sd xmm0, rax
    movq rax, xmm0
    ret

; __abNew(n, prototipo) -> ArrayBuffer di n byte a zero
nat_abnew:
    push rbx
    push r12
    push r13
    mov r13, rsi
    mov rdi, [r13]
    call anum
    mov r12, rax
    test r12, r12
    jns .n
    xor r12d, r12d
.n:
    lea rdi, [r12 + 8]
    call galloc_str
    mov rbx, rax
    mov rdi, rax                ; i blocchi grandi non arrivano a zero
    lea rcx, [r12 + 8]
    xor eax, eax
    rep stosb
    mov rdi, [r13 + 8]
    call aobj
    mov rdi, rax
    test rdi, rdi
    jnz .p
    mov rdi, [proto_object]
.p:
    call obj_new
    mov dword [rax + O_CLASS], C_ABUF
    mov [rax + O_X], rbx
    mov [rax + O_LENGTH], r12d
    mov rcx, OBJ_TAG
    or rax, rcx
    pop r13
    pop r12
    pop rbx
    ret

; __abLen(x) -> byte di un ArrayBuffer, -1 se non lo e'
nat_ablen:
    mov rdi, [rsi]
    call aobj
    test rax, rax
    jz .no
    cmp dword [rax + O_CLASS], C_ABUF
    jne .no
    mov eax, [rax + O_LENGTH]
    jmp anumret
.no:
    mov rax, -1
    jmp anumret

; __taNew(tipo, buffer, scarto, lunghezza, prototipo) -> vista (i controlli li fa il JS)
nat_tanew:
    push rbx
    push r12
    mov r12, rsi
    mov rdi, [r12 + 32]
    call aobj
    mov rdi, rax
    test rdi, rdi
    jnz .p
    mov rdi, [proto_object]
.p:
    call obj_new
    mov rbx, rax
    mov dword [rbx + O_CLASS], C_TYPED
    mov rdi, [r12]
    call anum
    mov [rbx + O_FLAGS], eax
    mov rax, [r12 + 8]
    mov [rbx + O_Y], rax
    mov rdi, rax
    call aobj
    mov rcx, [rax + O_X]
    push rcx
    mov rdi, [r12 + 16]
    call anum
    pop rcx
    add rcx, rax
    mov [rbx + O_X], rcx
    mov rdi, [r12 + 24]
    call anum
    mov [rbx + O_LENGTH], eax
    mov rax, OBJ_TAG
    or rax, rbx
    pop r12
    pop rbx
    ret

; __taInfo(x, k): 0 buffer, 1 scarto in byte, 2 tipo; undefined se x non e' tipizzato
nat_tainfo:
    push rbx
    push r12
    mov r12, rsi
    mov rdi, [r12]
    call aobj
    test rax, rax
    jz .u
    cmp dword [rax + O_CLASS], C_TYPED
    jne .u
    mov rbx, rax
    mov rdi, [r12 + 8]
    call anum
    test eax, eax
    jz .buf
    cmp eax, 1
    je .off
    movzx eax, byte [rbx + O_FLAGS]
    call anumret
    jmp .out
.buf:
    mov rax, [rbx + O_Y]
    jmp .out
.off:
    mov rdi, [rbx + O_Y]
    call aobj
    mov rcx, [rax + O_X]
    mov rax, [rbx + O_X]
    sub rax, rcx
    call anumret
    jmp .out
.u:
    mov rax, V_UNDEF
.out:
    pop r12
    pop rbx
    ret

; __abCopy(dest, scarto, sorgente, scarto, n): byte tra due ArrayBuffer (anche sovrapposti)
nat_abcopy:
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov rdi, [r12]
    call aobj
    test rax, rax
    jz .r
    mov rbx, [rax + O_X]
    mov rdi, [r12 + 8]
    call anum
    add rbx, rax                ; destinazione
    mov rdi, [r12 + 16]
    call aobj
    test rax, rax
    jz .r
    mov r13, [rax + O_X]
    mov rdi, [r12 + 24]
    call anum
    add r13, rax                ; sorgente
    mov rdi, [r12 + 32]
    call anum
    mov rcx, rax
    test rcx, rcx
    jle .r
    mov rdi, rbx
    mov rsi, r13
    cmp rdi, rsi
    jbe .fw
    lea rax, [rsi + rcx]
    cmp rdi, rax
    jae .fw
    lea rsi, [rsi + rcx - 1]    ; sovrapposti con la destinazione dopo: all'indietro
    lea rdi, [rdi + rcx - 1]
    std
    rep movsb
    cld
    jmp .r
.fw:
    rep movsb
.r:
    mov rax, V_UNDEF
    pop r13
    pop r12
    pop rbx
    ret

; __dv(buffer, scarto, tipo, littleEndian[, valore]): legge (4 argomenti) o scrive (5)
nat_dv:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 16
    mov r12, rsi
    mov r14, rdx
    mov rdi, [r12]
    call aobj
    mov rbx, [rax + O_X]
    mov rdi, [r12 + 8]
    call anum
    add rbx, rax                ; dove
    mov rdi, [r12 + 16]
    call anum
    mov r13d, eax               ; tipo
    mov rdi, [r12 + 24]
    call to_bool                ; little endian?
    push rax
    mov ecx, r13d
    call ta_elsize
    pop rax
    cmp r14, 5
    jae .set
    mov qword [rsp], 0          ; lettura: i byte in ordine, poi l'interpretazione
    mov rsi, rbx
    lea rdi, [rsp]
    call .copy
    lea rdi, [rsp]
    mov ecx, r13d
    call ta_rawload
    jmp .out
.set:
    push rax
    push rcx
    mov rdi, [r12 + 32]
    call to_number
    lea rdi, [rsp + 16]
    mov ecx, r13d
    call ta_rawstore
    pop rcx
    pop rax
    lea rsi, [rsp]
    mov rdi, rbx
    call .copy
    mov rax, V_UNDEF
.out:
    add rsp, 16
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.copy:                          ; rsi -> rdi, ecx byte; eax = little endian (sennò al contrario)
    test eax, eax
    jz .rev
    rep movsb
    ret
.rev:
    lea rsi, [rsi + rcx - 1]
.rv:
    mov dl, [rsi]
    mov [rdi], dl
    dec rsi
    inc rdi
    dec ecx
    jnz .rv
    ret

nat_defacc:                     ; __defacc(o, k, fn, tipo): tipo 1 = getter, 2 = setter
    push rbx
    mov rbx, rsi
    mov rdi, [rbx + 8]
    call key_from_value
    mov rsi, rax
    mov rdi, PTR_MASK
    and rdi, [rbx]
    mov rdx, [rbx + 16]
    mov rax, [rbx + 24]
    movq xmm0, rax
    cvttsd2si ecx, xmm0
    test ecx, ecx               ; tipo 0: valore semplice, al posto di un eventuale accessore
    jz .plain                   ; (defineProperty con value non chiama il setter)
    call def_accessor
    mov rax, V_UNDEF
    pop rbx
    ret
.plain:
    call obj_put
    mov rax, V_UNDEF
    pop rbx
    ret

; ============================================================================
;  JSON.parse nativo: __jsonParse(testo) -> valore, oppure undefined se non e' JSON valido
; ============================================================================
section .bss
jp_cur: resq 1
jp_end: resq 1
jp_err: resq 1
section .text
extern js_run_script, uc_ascii, intern_bytes, galloc_str, u16_len, u16_to_byte, u16_from_byte, str_slice_u, decode_at
jp_peek:                        ; -> eax = byte corrente o -1
    mov rax, [jp_cur]
    cmp rax, [jp_end]
    jae .e
    movzx eax, byte [rax]
    ret
.e:
    mov eax, -1
    ret

jp_ws:
    mov rax, [jp_cur]
    mov rcx, [jp_end]
.l:
    cmp rax, rcx
    jae .d
    movzx edx, byte [rax]
    cmp edx, 32
    je .n
    cmp edx, 10
    je .n
    cmp edx, 13
    je .n
    cmp edx, 9
    jne .d
.n:
    inc rax
    jmp .l
.d:
    mov [jp_cur], rax
    ret

; jp_hex4: rsi -> 4 cifre esadecimali; eax = valore o -1; rsi avanza
jp_hex4:
    xor eax, eax
    mov ecx, 4
.l:
    movzx edx, byte [rsi]
    inc rsi
    sub edx, '0'
    cmp edx, 9
    jbe .ok
    sub edx, 'A' - '0'
    cmp edx, 5
    jbe .u
    sub edx, 'a' - 'A'
    cmp edx, 5
    ja .bad
.u:
    add edx, 10
.ok:
    shl eax, 4
    or eax, edx
    dec ecx
    jnz .l
    ret
.bad:
    mov eax, -1
    ret

; jp_str: [jp_cur] sulla virgoletta d'apertura; edi = 1 se la stringa va resa unica -> rax (0 se errore)
jp_str:
    push rbx
    push r12
    push r13
    push r14
    mov r14d, edi
    mov rbx, [jp_cur]
    inc rbx
    mov r12, rbx
    xor r13d, r13d
.s:
    cmp r12, [jp_end]
    jae .bad
    movzx eax, byte [r12]
    cmp eax, '"'
    je .end
    cmp eax, '\'
    jne .nx
    mov r13d, 1
    inc r12
.nx:
    inc r12
    jmp .s
.end:
    lea rax, [r12 + 1]
    mov [jp_cur], rax
    test r13d, r13d
    jnz .esc
    mov rdi, rbx
    mov rsi, r12
    sub rsi, rbx
    test r14d, r14d
    jz .new
    call intern_bytes
    jmp .out
.new:
    call str_new
    jmp .out
.esc:
    mov rdi, r12
    sub rdi, rbx
    add rdi, 8
    call galloc
    push rax
    mov rdi, rax
    mov rsi, rbx
.d:
    cmp rsi, r12
    jae .dd
    movzx eax, byte [rsi]
    inc rsi
    cmp eax, '\'
    je .bs
.put:
    mov [rdi], al
    inc rdi
    jmp .d
.bs:
    movzx eax, byte [rsi]
    inc rsi
    cmp eax, 'n'
    jne .e1
    mov eax, 10
    jmp .put
.e1:
    cmp eax, 't'
    jne .e2
    mov eax, 9
    jmp .put
.e2:
    cmp eax, 'r'
    jne .e3
    mov eax, 13
    jmp .put
.e3:
    cmp eax, 'b'
    jne .e4
    mov eax, 8
    jmp .put
.e4:
    cmp eax, 'f'
    jne .e5
    mov eax, 12
    jmp .put
.e5:
    cmp eax, 'u'
    jne .put                    ; \" \\ \/ : il carattere stesso
    call jp_hex4
    cmp eax, -1
    je .bad2
    cmp eax, 0xD800
    jb .enc
    cmp eax, 0xDBFF
    ja .enc
    cmp byte [rsi], '\'
    jne .enc
    cmp byte [rsi + 1], 'u'
    jne .enc
    mov r8d, eax
    add rsi, 2
    call jp_hex4
    cmp eax, 0xDC00
    jb .bad2
    sub eax, 0xDC00
    sub r8d, 0xD800
    shl r8d, 10
    lea eax, [rax + r8 + 0x10000]
.enc:
    cmp eax, 0x80
    jb .put
    cmp eax, 0x800
    jae .e3b
    mov edx, eax
    shr eax, 6
    or al, 0xC0
    mov [rdi], al
    and edx, 0x3F
    or dl, 0x80
    mov [rdi + 1], dl
    add rdi, 2
    jmp .d
.e3b:
    cmp eax, 0x10000
    jae .e4b
    mov edx, eax
    shr eax, 12
    or al, 0xE0
    mov [rdi], al
    mov eax, edx
    shr eax, 6
    and al, 0x3F
    or al, 0x80
    mov [rdi + 1], al
    and edx, 0x3F
    or dl, 0x80
    mov [rdi + 2], dl
    add rdi, 3
    jmp .d
.e4b:
    mov edx, eax
    shr eax, 18
    or al, 0xF0
    mov [rdi], al
    mov eax, edx
    shr eax, 12
    and al, 0x3F
    or al, 0x80
    mov [rdi + 1], al
    mov eax, edx
    shr eax, 6
    and al, 0x3F
    or al, 0x80
    mov [rdi + 2], al
    and edx, 0x3F
    or dl, 0x80
    mov [rdi + 3], dl
    add rdi, 4
    jmp .d
.dd:
    pop rsi                     ; buffer
    sub rdi, rsi
    xchg rdi, rsi               ; rdi = buffer, rsi = lunghezza
    test r14d, r14d
    jz .new
    call intern_bytes
    jmp .out
.bad2:
    add rsp, 8
.bad:
    xor eax, eax
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; jp_lit: rdi = testo C, esi = lunghezza -> avanza se combacia, ZF=1 se si
jp_lit:
    mov rax, [jp_cur]
    lea rcx, [rax + rsi]
    cmp rcx, [jp_end]
    ja .no
    xor ecx, ecx
.l:
    cmp ecx, esi
    jae .y
    movzx edx, byte [rax + rcx]
    cmp dl, [rdi + rcx]
    jne .no
    inc ecx
    jmp .l
.y:
    add rax, rsi
    mov [jp_cur], rax
    xor eax, eax
    ret
.no:
    or eax, 1
    ret

jp_value:
    push rbx
    push r12
    call jp_ws
    call jp_peek
    cmp eax, '{'
    je .obj
    cmp eax, '['
    je .arr
    cmp eax, '"'
    je .str
    cmp eax, 't'
    je .t
    cmp eax, 'f'
    je .f
    cmp eax, 'n'
    je .n
    cmp eax, -1
    je .fail
    ; numero
    mov rbx, [jp_cur]
    mov r12, rbx
.nl:
    cmp r12, [jp_end]
    jae .nd
    movzx eax, byte [r12]
    cmp eax, '+'
    je .nn
    cmp eax, '-'
    je .nn
    cmp eax, '.'
    je .nn
    cmp eax, 'e'
    je .nn
    cmp eax, 'E'
    je .nn
    sub eax, '0'
    cmp eax, 9
    ja .nd
.nn:
    inc r12
    jmp .nl
.nd:
    cmp r12, rbx
    je .fail
    mov [jp_cur], r12
    mov rdi, rbx
    mov rsi, r12
    sub rsi, rbx
    call str_new
    mov rdi, rax
    call str_to_num
    movq xmm0, rax
    ucomisd xmm0, xmm0
    jp .fail
    jmp .out
.t:
    lea rdi, [jp_true]
    mov esi, 4
    call jp_lit
    jnz .fail
    mov rax, V_TRUE
    jmp .out
.f:
    lea rdi, [jp_false]
    mov esi, 5
    call jp_lit
    jnz .fail
    mov rax, V_FALSE
    jmp .out
.n:
    lea rdi, [jp_null]
    mov esi, 4
    call jp_lit
    jnz .fail
    mov rax, V_NULL
    jmp .out
.str:
    xor edi, edi
    call jp_str
    test rax, rax
    jz .fail
    mov rcx, STR_TAG
    or rax, rcx
    jmp .out
.arr:
    inc qword [jp_cur]
    xor edi, edi
    call arr_new
    mov rbx, rax
    call jp_ws
    call jp_peek
    cmp eax, ']'
    je .aend
.al:
    call jp_value
    cmp qword [jp_err], 0
    jne .failr
    mov rdi, rbx
    mov rsi, rax
    call arr_push
    call jp_ws
    call jp_peek
    inc qword [jp_cur]
    cmp eax, ','
    je .al
    cmp eax, ']'
    jne .fail
    jmp .adone
.aend:
    inc qword [jp_cur]
.adone:
    mov rax, OBJ_TAG
    or rax, rbx
    jmp .out
.obj:
    inc qword [jp_cur]
    mov rdi, [proto_object]
    call obj_new
    mov rbx, rax
    call jp_ws
    call jp_peek
    cmp eax, '}'
    je .oend
.ol:
    call jp_ws
    call jp_peek
    cmp eax, '"'
    jne .fail
    mov edi, 1
    call jp_str
    test rax, rax
    jz .fail
    mov r12, rax
    call jp_ws
    call jp_peek
    cmp eax, ':'
    jne .fail
    inc qword [jp_cur]
    call jp_value
    cmp qword [jp_err], 0
    jne .failr
    mov rdi, rbx
    mov rsi, r12
    mov rdx, rax
    call obj_put
    call jp_ws
    call jp_peek
    inc qword [jp_cur]
    cmp eax, ','
    je .ol
    cmp eax, '}'
    jne .fail
    jmp .odone
.oend:
    inc qword [jp_cur]
.odone:
    mov rax, OBJ_TAG
    or rax, rbx
    jmp .out
.fail:
    mov qword [jp_err], 1
.failr:
    mov rax, V_UNDEF
.out:
    pop r12
    pop rbx
    ret


nat_jsonquote:                  ; __jsonQuote(s) -> "s" con le fughe JSON
    push rbx
    push r12
    mov rdi, [rsi]
    call to_string
    mov rbx, rax
    mov ecx, [rbx + JS_LEN]
    lea rsi, [rbx + JS_DATA]
    mov r12d, 2
.c:
    test ecx, ecx
    jz .cd
    movzx eax, byte [rsi]
    inc rsi
    dec ecx
    inc r12d
    cmp eax, '"'
    je .c2
    cmp eax, '\'
    je .c2
    cmp eax, 32
    jae .c
    cmp eax, 8
    jb .c6
    cmp eax, 13
    ja .c6
    cmp eax, 11
    je .c6
.c2:
    inc r12d
    jmp .c
.c6:
    add r12d, 5
    jmp .c
.cd:
    lea rdi, [r12 + 9]
    call galloc_str
    mov [rax + JS_LEN], r12d
    push rax
    lea rdi, [rax + JS_DATA]
    mov byte [rdi], '"'
    inc rdi
    mov ecx, [rbx + JS_LEN]
    lea rsi, [rbx + JS_DATA]
.f:
    test ecx, ecx
    jz .fd
    movzx eax, byte [rsi]
    inc rsi
    dec ecx
    cmp eax, '"'
    je .bs
    cmp eax, '\'
    je .bs
    cmp eax, 32
    jae .pl
    cmp eax, 8
    jb .u
    cmp eax, 13
    ja .u
    cmp eax, 11
    je .u
    mov byte [rdi], '\'
    inc rdi
    lea rdx, [jq_esc]
    movzx eax, byte [rdx + rax - 8]
    mov [rdi], al
    inc rdi
    jmp .f
.bs:
    mov byte [rdi], '\'
    mov [rdi + 1], al
    add rdi, 2
    jmp .f
.u:
    mov dword [rdi], '\u00'
    mov edx, eax
    shr edx, 4
    add edx, '0'
    mov [rdi + 4], dl
    and eax, 15
    cmp eax, 10
    jb .d9
    add eax, 'a' - '0' - 10
.d9:
    add eax, '0'
    mov [rdi + 5], al
    add rdi, 6
    jmp .f
.pl:
    mov [rdi], al
    inc rdi
    jmp .f
.fd:
    mov byte [rdi], '"'
    pop rax
    mov rcx, STR_TAG
    or rax, rcx
    pop r12
    pop rbx
    ret
section .rodata
jq_esc: db "btn", 0, "fr"
section .text
nat_jsonparse:
    push rbx
    mov rdi, [rsi]
    call to_string
    mov rbx, rax
    lea rcx, [rbx + JS_DATA]
    mov [jp_cur], rcx
    mov edx, [rbx + JS_LEN]
    add rcx, rdx
    mov [jp_end], rcx
    mov qword [jp_err], 0
    call jp_value
    cmp qword [jp_err], 0
    jne .bad
    push rax
    call jp_ws
    call jp_peek
    pop rcx
    cmp eax, -1
    jne .bad
    mov rax, rcx
    pop rbx
    ret
.bad:
    mov rax, V_UNDEF
    pop rbx
    ret
section .rodata
jp_true: db "true"
jp_false: db "false"
jp_null: db "null"
section .text
nat_id:                         ; __id(o): un numero che identifica l'oggetto (il suo indirizzo)
    mov rax, [rsi]
    mov rcx, PTR_MASK
    and rax, rcx
    cvtsi2sd xmm0, rax
    movq rax, xmm0
    ret
nat_join:                       ; __join(array, separatore) -> stringa, in un solo passaggio
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov rbx, [rsi]
    mov rax, PTR_MASK
    and rbx, rax                ; array
    mov rbp, [rsi + 8]
    and rbp, rax                ; separatore
    mov r12d, [rbx + O_LENGTH]
    lea rdi, [r12*8 + 8]
    call galloc
    mov r13, rax                ; vettore delle stringhe
    xor r14d, r14d              ; lunghezza totale
    xor r15d, r15d
.p1:
    cmp r15d, r12d
    jae .alloc
    mov rax, [rbx + O_X]
    mov rdi, [rax + r15*8]
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFA
    jne .nstr
    mov rcx, PTR_MASK
    and rdi, rcx
    mov rax, rdi
    jmp .have
.nstr:
    mov rax, [str_empty]
    mov rcx, V_UNDEF
    cmp rdi, rcx
    je .have
    mov rcx, V_HOLE
    cmp rdi, rcx
    je .have
    mov rcx, V_NULL
    cmp rdi, rcx
    je .have
    call to_string
.have:
    mov [r13 + r15*8], rax
    mov ecx, [rax + JS_LEN]
    add r14, rcx
    inc r15d
    jmp .p1
.alloc:
    test r12d, r12d
    jz .nosep
    lea ecx, [r12d - 1]
    mov eax, [rbp + JS_LEN]
    imul rax, rcx
    add r14, rax
.nosep:
    lea rdi, [r14 + 9]
    call galloc
    mov [rax + JS_LEN], r14d
    lea rdi, [rax + JS_DATA]
    mov r14, rax
    xor r15d, r15d
.p2:
    cmp r15d, r12d
    jae .done
    test r15d, r15d
    jz .nos
    lea rsi, [rbp + JS_DATA]
    mov ecx, [rbp + JS_LEN]
    rep movsb
.nos:
    mov rax, [r13 + r15*8]
    lea rsi, [rax + JS_DATA]
    mov ecx, [rax + JS_LEN]
    rep movsb
    inc r15d
    jmp .p2
.done:
    mov rax, STR_TAG
    or rax, r14
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

nat_holes:                      ; __holes(a): true se l'array ha buchi ([1,,3], Array(n))
    mov rax, [rsi]
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .no
    mov rcx, PTR_MASK
    and rax, rcx
    cmp dword [rax + O_CLASS], C_ARRAY
    jne .no
    mov ecx, [rax + O_LENGTH]
    mov rdx, [rax + O_X]
    mov r8, V_HOLE
.l:
    test ecx, ecx
    jz .no
    dec ecx
    cmp [rdx + rcx*8], r8
    jne .l
    mov rax, V_TRUE
    ret
.no:
    mov rax, V_FALSE
    ret

nat_hasown:                     ; __hasOwn(o, k)
    push rbx
    push r12
    mov rbx, [rsi]
    mov rdi, [rsi + 8]
    call key_from_value
    mov r12, rax
    mov rax, rbx
    shr rax, 48
    cmp eax, 0xFFFB
    jne .no
    mov rcx, PTR_MASK
    and rbx, rcx
    mov rdi, rbx
    mov rsi, r12
    call obj_find
    test rax, rax
    jnz .yes
    cmp dword [rbx + O_CLASS], C_ARRAY
    jne .no
    mov rdi, r12
    call parse_index
    cmp rax, -1
    je .no
    cmp eax, [rbx + O_LENGTH]
    jae .no
    mov rcx, [rbx + O_X]
    mov rdx, V_HOLE
    cmp [rcx + rax*8], rdx
    jne .yes
.no:
    mov rax, V_FALSE
    jmp .r
.yes:
    mov rax, V_TRUE
.r:
    pop r12
    pop rbx
    ret
nat_getproto:
    mov rax, [rsi]
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .n
    mov rcx, PTR_MASK
    and rax, rcx
    mov rax, [rax + O_PROTO]
    test rax, rax
    jz .n
    mov rcx, OBJ_TAG
    or rax, rcx
    ret
.n:
    mov rax, V_NULL
    ret
nat_setproto:
    mov rax, [rsi]
    mov rdx, [rsi + 8]
    mov rcx, PTR_MASK
    and rax, rcx
    mov rcx, rdx
    shr rcx, 48
    xor r8d, r8d
    cmp ecx, 0xFFFB
    jne .s
    mov r8, PTR_MASK
    and r8, rdx
.s:
    mov [rax + O_PROTO], r8
    mov rax, V_UNDEF
    ret
nat_create:
    mov rdx, [rsi]
    mov rcx, rdx
    shr rcx, 48
    xor edi, edi
    cmp ecx, 0xFFFB
    jne .m
    mov rdi, PTR_MASK
    and rdi, rdx
.m:
    call obj_new
    mov rcx, OBJ_TAG
    or rax, rcx
    ret

; ---- stringhe (a byte) -----------------------------------------------------------------
%macro STRARG 2                 ; STRARG registro, indice -> puntatore alla stringa
  %ifidn %1, rdi
    mov rdi, [rsi + %2*8]
    call strarg
  %else
    push rdi
    mov rdi, [rsi + %2*8]
    call strarg
    mov %1, rdi
    pop rdi
  %endif
%endmacro
strarg:                         ; rdi = valore -> rdi = stringa. Conserva gli altri registri
    push rax
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFA
    jne .conv                   ; String.prototype.slice.call(12345)
    and rdi, r10
    pop rax
    ret
.conv:
    push rcx
    push rdx
    push rsi
    push r8
    push r9
    push r10
    push r11
    call to_string
    mov rdi, rax
    pop r11
    pop r10
    pop r9
    pop r8
    pop rsi
    pop rdx
    pop rcx
    pop rax
    ret

; __runScript(testo): esegue codice come uno script (usato dal caricatore dei moduli e da Function)
; __runScript(testo, url): con l'URL gli errori e le tracce dicono [url:riga] (moduli)
nat_runscript:
    push rbx
    push r12
    push r13
    mov rbx, rsi
    mov r12, [script_url_c]
    mov r13d, [script_id]
    cmp rdx, 2
    jb .nourl
    mov rdi, [rbx + 8]
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFA
    jne .nourl
    mov rax, PTR_MASK
    and rdi, rax
    add rdi, JS_DATA
    mov [script_url_c], rdi
    call script_register
.nourl:
    mov rdi, [rbx]
    call to_string
    push rax
    push rax
    lea rdi, [rax + JS_DATA]
    mov esi, [rax + JS_LEN]
    call js_run_script
    pop rax
    pop rax
    mov [script_url_c], r12
    mov [script_id], r13d
    mov rax, V_UNDEF
    pop r13
    pop r12
    pop rbx
    ret

%include "jsfast.inc"

nat_isascii:                    ; __isAscii(s)
    mov r10, PTR_MASK
    STRARG rdi, 0
    call u16_len
    mov rax, V_TRUE
    cmp qword [uc_ascii], 0
    jne .r
    mov rax, V_FALSE
.r:
    ret

; __charCodeAt(s, i): unita' UTF-16 in posizione i;  __codePointAt(s, i): come charCodeAt ma una coppia intera da un solo punto
; __codes(s): l'array delle unita' UTF-16 di s (le regex lo usano invece di charCodeAt a ogni passo)
nat_codes:
    push rbx
    push r12
    push r13
    push r14
    mov r10, PTR_MASK
    STRARG rbx, 0
    xor edi, edi
    call arr_new
    mov r12, rax
    xor r13d, r13d                  ; scarto in byte
.l:
    cmp r13d, [rbx + JS_LEN]
    jae .d
    movzx eax, byte [rbx + JS_DATA + r13]
    cmp eax, 0x80
    jae .mb
    inc r13d
    jmp .put
.mb:
    mov rdi, rbx
    mov esi, r13d
    call decode_at
    add r13d, edx
    cmp eax, 0x10000
    jb .put
    sub eax, 0x10000
    mov r14d, eax
    shr eax, 10
    add eax, 0xD800
    cvtsi2sd xmm0, eax
    movq rsi, xmm0
    mov rdi, r12
    call arr_push
    mov eax, r14d
    and eax, 0x3FF
    add eax, 0xDC00
.put:
    cvtsi2sd xmm0, eax
    movq rsi, xmm0
    mov rdi, r12
    call arr_push
    jmp .l
.d:
    mov rax, OBJ_TAG
    or rax, r12
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

nat_charcodeat:
    xor r11d, r11d
    jmp ccp
nat_codepointat:
    mov r11d, 1
ccp:
    mov r10, PTR_MASK
    STRARG r8, 0
    movq xmm0, [rsi + 8]
    cvttsd2si rsi, xmm0
    mov rdi, r8
    push r8
    push r11
    call u16_to_byte
    pop r11
    pop rdi
    push rdx
    mov rsi, rax
    push r11
    call decode_at
    pop r11
    pop rcx                     ; a meta' di una coppia?
    test ecx, ecx
    jnz .low
    cmp edx, 4
    jne .r
    test r11d, r11d
    jnz .r                      ; codePointAt: il punto intero
    sub eax, 0x10000
    shr eax, 10
    add eax, 0xD800
    jmp .r
.low:
    sub eax, 0x10000
    and eax, 0x3FF
    add eax, 0xDC00
.r:
    cvtsi2sd xmm0, eax
    movq rax, xmm0
    ret

nat_fromcharcode:
    sub rsp, 16
    movq xmm0, [rsi]
    cvttsd2si eax, xmm0
    lea rdi, [rsp]
    cmp eax, 0x80
    jb .one
    cmp eax, 0x800
    jb .two
    cmp eax, 0x10000
    jb .three
    mov ecx, eax
    shr ecx, 18
    or cl, 0xF0
    mov [rdi], cl
    mov ecx, eax
    shr ecx, 12
    and cl, 0x3F
    or cl, 0x80
    mov [rdi + 1], cl
    mov ecx, eax
    shr ecx, 6
    and cl, 0x3F
    or cl, 0x80
    mov [rdi + 2], cl
    and al, 0x3F
    or al, 0x80
    mov [rdi + 3], al
    mov esi, 4
    jmp .mk
.three:
    mov ecx, eax
    shr ecx, 12
    or cl, 0xE0
    mov [rdi], cl
    mov ecx, eax
    shr ecx, 6
    and cl, 0x3F
    or cl, 0x80
    mov [rdi + 1], cl
    and al, 0x3F
    or al, 0x80
    mov [rdi + 2], al
    mov esi, 3
    jmp .mk
.two:
    mov ecx, eax
    shr ecx, 6
    or cl, 0xC0
    mov [rdi], cl
    and al, 0x3F
    or al, 0x80
    mov [rdi + 1], al
    mov esi, 2
    jmp .mk
.one:
    mov [rdi], al
    mov esi, 1
.mk:
    call str_new
    add rsp, 16
    mov rcx, STR_TAG
    or rax, rcx
    ret

nat_slice:                      ; __slice(s, da, a) in unita' UTF-16
    mov r10, PTR_MASK
    STRARG r8, 0
    movq xmm0, [rsi + 8]
    cvttsd2si rax, xmm0
    movq xmm0, [rsi + 16]
    cvttsd2si rdx, xmm0
    mov rdi, r8
    mov esi, eax
    call str_slice_u
    mov rcx, STR_TAG
    or rax, rcx
    ret

nat_indexof:                    ; __indexOf(s, cerca, da): da e risultato in unita' UTF-16
    push rbx
    push r12
    push r13
    mov r10, PTR_MASK
    STRARG rbx, 0
    STRARG r12, 1
    movq xmm0, [rsi + 16]
    cvttsd2si rsi, xmm0
    mov rdi, rbx
    call u16_to_byte
    mov rcx, rax                ; posizione di partenza in byte
    mov r8, rbx
    mov r9, r12
    mov r10d, [r8 + JS_LEN]
    mov r11d, [r9 + JS_LEN]
    sub r10, r11
    js .no
.l:
    cmp rcx, r10
    jg .no
    xor edx, edx
.c:
    cmp edx, r11d
    jae .yes
    lea rax, [rcx + rdx]
    mov al, [r8 + JS_DATA + rax]
    cmp al, [r9 + JS_DATA + rdx]
    jne .n
    inc edx
    jmp .c
.n:
    inc rcx
    jmp .l
.yes:
    mov rdi, rbx
    mov rsi, rcx
    call u16_from_byte
    cvtsi2sd xmm0, eax
    movq rax, xmm0
    pop r13
    pop r12
    pop rbx
    ret
.no:
    mov rax, -1
    cvtsi2sd xmm0, rax
    movq rax, xmm0
    pop r13
    pop r12
    pop rbx
    ret

%macro CASEMAP 3                ; CASEMAP nome, da, a
%1:
    push rbx
    mov rdi, [rsi]
    mov rax, PTR_MASK
    and rdi, rax
    mov rbx, rdi
    lea rdi, [rbx + JS_DATA]
    mov esi, [rbx + JS_LEN]
    call str_new
    mov rbx, rax
    mov ecx, [rbx + JS_LEN]
    lea rdx, [rbx + JS_DATA]
%%l:
    test ecx, ecx
    jz %%d
    mov al, [rdx]
    cmp al, %2
    jb %%n
    cmp al, %3
    ja %%n
    xor al, 0x20
    mov [rdx], al
%%n:
    inc rdx
    dec ecx
    jmp %%l
%%d:
    mov rax, STR_TAG
    or rax, rbx
    pop rbx
    ret
%endmacro
    CASEMAP nat_upper, 'a', 'z'
    CASEMAP nat_lower, 'A', 'Z'

; numero -> testo con base (solo 10 qui; le altre nel prelude)
nat_tostr:                      ; Object.prototype.toString: il testo di this
    mov rdi, rdi
    call to_string
    mov rcx, STR_TAG
    or rax, rcx
    ret
; __objFlags(o, bit): aggiunge i bit (OF_FROZEN...) e restituisce quelli dell'oggetto (0 per i non oggetti)
nat_objflags:
    mov rdi, [rsi]
    push rsi
    push rdx
    call aobj
    pop rdx
    pop rsi
    test rax, rax
    jz .z
    cmp dword [rax + O_CLASS], C_TYPED      ; i tipizzati usano O_FLAGS per il tipo
    je .z
    cmp rdx, 2
    jb .get
    push rax
    mov rdi, [rsi + 8]
    call anum
    mov ecx, eax
    pop rax
    and ecx, OF_USER
    or [rax + O_FLAGS], ecx
.get:
    mov eax, [rax + O_FLAGS]
    and eax, OF_USER
    jmp anumret
.z:
    xor eax, eax
    jmp anumret

nat_objtag:                     ; Object.prototype.toString: "[object Tipo]" (calcolato da __objTag)
    lea rcx, [c_objtag]
    jmp generic_call
c_objtag: db "__objTag", 0
nat_numstr:
    mov rdi, [rsi]
    call to_string
    mov rcx, STR_TAG
    or rax, rcx
    ret

; ---- avvio: crea il mondo ------------------------------------------------------------
js_lib_init:
    push rbx
    push r12
    call big_init
    ; i prototipi della libreria: i loro metodi non sono enumerabili (for-in, Object.keys)
    mov rax, [proto_object]
    or dword [rax + O_FLAGS], OF_ALLNE
    mov rax, [proto_function]
    or dword [rax + O_FLAGS], OF_ALLNE
    mov rax, [proto_array]
    or dword [rax + O_FLAGS], OF_ALLNE
    mov rax, [proto_string]
    or dword [rax + O_FLAGS], OF_ALLNE
    mov rax, [proto_number]
    or dword [rax + O_FLAGS], OF_ALLNE
    mov rax, [proto_boolean]
    or dword [rax + O_FLAGS], OF_ALLNE
    mov rax, [proto_error]
    or dword [rax + O_FLAGS], OF_ALLNE
    ; prototipo dei generatori
    mov rdi, [proto_object]
    call obj_new
    mov [gen_proto], rax
    DEF [gen_proto], "next", nat_gen_next
    DEF [gen_proto], "throw", nat_gen_throw
    DEF [gen_proto], "return", nat_gen_return
    lea rdi, [nat_ret_this]
    mov rsi, [sym_iterator]
    call native_new
    mov rdx, OBJ_TAG
    or rdx, rax
    mov rdi, [gen_proto]
    mov rsi, [sym_iterator]
    call obj_put
    ; il mondo
    lea rdi, [c_window]
    mov rax, OBJ_TAG
    or rax, [global_obj]
    mov rsi, rax
    call global_def
    lea rdi, [c_globalThis]
    mov rax, OBJ_TAG
    or rax, [global_obj]
    mov rsi, rax
    call global_def
    lea rdi, [c_NaN]
    mov rsi, 0x7FF8000000000000
    call global_def
    lea rdi, [c_Infinity]
    mov rsi, 0x7FF0000000000000
    call global_def
    lea rdi, [c_undefined]
    mov rsi, V_UNDEF
    call global_def
    ; costruttori
    mov rdi, [global_obj]
    lea rsi, [c_Object]
    lea rdx, [nat_Object]
    mov rcx, [proto_object]
    call def_ctor
    mov rdi, [global_obj]
    lea rsi, [c_Function]
    lea rdx, [nat_Function]
    mov rcx, [proto_function]
    call def_ctor
    mov rdi, [global_obj]
    lea rsi, [c_Array]
    lea rdx, [nat_Array]
    mov rcx, [proto_array]
    call def_ctor
    mov rdi, [global_obj]
    lea rsi, [c_String]
    lea rdx, [nat_String]
    mov rcx, [proto_string]
    call def_ctor
    mov rdi, [global_obj]
    lea rsi, [c_Number]
    lea rdx, [nat_Number]
    mov rcx, [proto_number]
    call def_ctor
    mov rdi, [global_obj]
    lea rsi, [c_Boolean]
    lea rdx, [nat_Boolean]
    mov rcx, [proto_boolean]
    call def_ctor
    ; Error e i suoi discendenti
    mov rdi, [global_obj]
    lea rsi, [c_Error]
    lea rdx, [nat_Error]
    mov rcx, [proto_error]
    call def_ctor
    ; i discendenti di Error: ognuno ha il suo prototipo, figlio di quello di Error
    lea rdi, [c_TypeError]
    call mk_error_type
    lea rdi, [c_RangeError]
    call mk_error_type
    lea rdi, [c_ReferenceError]
    call mk_error_type
    lea rdi, [c_SyntaxError]
    call mk_error_type
    lea rdi, [c_EvalError]
    call mk_error_type
    ; nome sul prototipo di Error
    lea rdi, [c_Error]
    call str_from_c
    mov rdx, STR_TAG
    or rdx, rax
    mov rdi, [proto_error]
    mov rsi, [k_name]
    call obj_put
    lea rdi, [c_empty_msg]      ; e message vuoto (Error() senza messaggio: "Error", non "Error: undefined")
    call str_from_c
    mov rdx, STR_TAG
    or rdx, rax
    mov rdi, [proto_error]
    mov rsi, [k_message]
    call obj_put
    ; Math
    mov rdi, [proto_object]
    call obj_new
    mov rbx, rax
    lea rdi, [c_Math]
    mov rsi, OBJ_TAG
    or rsi, rbx
    call global_def
    DEF rbx, "floor", nat_floor
    DEF rbx, "ceil", nat_ceil
    DEF rbx, "trunc", nat_trunc
    DEF rbx, "sqrt", nat_sqrt
    DEF rbx, "sin", nat_sin
    DEF rbx, "cos", nat_cos
    DEF rbx, "atan2", nat_atan2
    DEF rbx, "log", nat_log
    DEF rbx, "log2", nat_log2
    DEF rbx, "log10", nat_log10
    DEF rbx, "exp", nat_exp
    DEF rbx, "pow", nat_pow
    DEF rbx, "random", nat_random
    lea rdi, [c_PI]
    call intern_c
    mov rsi, rax
    mov rdi, rbx
    mov rdx, [rel pi_d]
    call obj_put
    lea rdi, [c_E]
    call intern_c
    mov rsi, rax
    mov rdi, rbx
    mov rdx, [rel e_d]
    call obj_put
    ; funzioni di servizio per il prelude
    DEF [global_obj], "__print", nat_print
    DEF [global_obj], "__charCodeAt", nat_charcodeat
    DEF [global_obj], "__codePointAt", nat_codepointat
    DEF [global_obj], "__isAscii", nat_isascii
    DEF [global_obj], "__runScript", nat_runscript
    DEF [global_obj], "eval", nat_eval
    DEF [global_obj], "__fromCharCode", nat_fromcharcode
    DEF [global_obj], "__slice", nat_slice
    DEF [global_obj], "__fast", nat_fast
    DEF [global_obj], "__indexOf", nat_indexof
    DEF [global_obj], "__upper", nat_upper
    DEF [global_obj], "__lower", nat_lower
    DEF [global_obj], "__keys", nat_keys
    DEF [global_obj], "__allkeys", nat_allkeys
    DEF [global_obj], "__symkeys", nat_symkeys
    DEF [global_obj], "__hasOwn", nat_hasown
    DEF [global_obj], "__holes", nat_holes
    DEF [global_obj], "__newNT", nat_newnt
    DEF [global_obj], "__join", nat_join
    DEF [global_obj], "__id", nat_id
    DEF [global_obj], "__jsonParse", nat_jsonparse
    DEF [global_obj], "__jsonQuote", nat_jsonquote
    DEF [global_obj], "__defacc", nat_defacc
    DEF [global_obj], "__getacc", nat_getacc
    DEF [global_obj], "__rand32", nat_rand32
    DEF [global_obj], "__abNew", nat_abnew
    DEF [global_obj], "__abLen", nat_ablen
    DEF [global_obj], "__taNew", nat_tanew
    DEF [global_obj], "__taInfo", nat_tainfo
    DEF [global_obj], "__abCopy", nat_abcopy
    DEF [global_obj], "__dv", nat_dv
    DEF [global_obj], "__getProto", nat_getproto
    DEF [global_obj], "__setProto", nat_setproto
    DEF [global_obj], "__create", nat_create
    DEF [global_obj], "__isArray", nat_isArray
    DEF [global_obj], "__classOf", nat_classof
    DEF [global_obj], "__fname", nat_fname
    DEF [global_obj], "__now", nat_now
    DEF [global_obj], "__str", nat_numstr
    DEF [global_obj], "__pxNew", nat_pxnew
    DEF [global_obj], "__pxTarget", nat_pxtarget
    DEF [global_obj], "__pxHandler", nat_pxhandler
    DEF [global_obj], "__pxRevoke", nat_pxrevoke
    DEF [global_obj], "__getr", nat_getr
    DEF [global_obj], "__liveScope", live_scope
    DEF [global_obj], "__objFlags", nat_objflags
    DEF [global_obj], "__codes", nat_codes
    DEF [proto_function], "call", nat_call
    DEF [proto_function], "apply", nat_apply
    DEF [proto_object], "toString", nat_objtag
    DEF [proto_error], "toString", nat_tostr
    DEF [proto_function], "toString", nat_tostr
    DEF [proto_array], "push", nat_push
    DEF [proto_array], "pop", nat_pop
    ; il prelude
    lea rdi, [prelude]
    mov esi, prelude_end - prelude
    call js_run_script
    pop r12
    pop rbx
    ret

; ---- Proxy ------------------------------------------------------------------------------
; Un Proxy e' un oggetto C_PROXY: O_X = bersaglio, O_Y = gestore. Le operazioni del motore
; (get_member, set_member, has_property, delete, chiavi, chiamata, new) chiamano le funzioni
; del prelude __pxGet, __pxSet... che applicano le trappole del gestore (o ripiegano sul bersaglio).
section .rodata
px_n0: db "__pxGet", 0
px_n1: db "__pxSet", 0
px_n2: db "__pxHas", 0
px_n3: db "__pxDel", 0
px_n4: db "__pxKeys", 0
px_n5: db "__pxApply", 0
px_n6: db "__pxConstruct", 0
align 8
px_names: dq px_n0, px_n1, px_n2, px_n3, px_n4, px_n5, px_n6
section .bss
px_fns: resq 8
section .text
global px_call
; px_call: edi = quale (PX_*), rsi = argomenti, edx = quanti -> rax (conserva rbx, rbp, r12-r15)
px_call:
    push rbx
    push r12
    push r13
    mov ebx, edi
    mov r12, rsi
    mov r13, rdx
    mov rax, [px_fns + rbx*8]
    test rax, rax
    jnz .have
    lea rcx, [px_names]
    mov rdi, [rcx + rbx*8]
    call intern_c
    mov rsi, rax
    mov rdi, [global_scope]
    call scope_find
    mov rax, [rax + 8]
    mov [px_fns + rbx*8], rax
.have:
    mov rdi, rax
    mov rsi, V_UNDEF
    mov rdx, r12
    mov rcx, r13
    call call_function
    pop r13
    pop r12
    pop rbx
    ret

nat_pxnew:                      ; __pxNew(bersaglio, gestore)
    push rbx
    push r12
    mov rbx, [rsi]
    mov r12, [rsi + 8]
    mov rdi, rbx
    call aobj
    mov rdi, [rax + O_PROTO]    ; per instanceof: il prototipo del bersaglio
    call obj_new
    mov dword [rax + O_CLASS], C_PROXY
    mov [rax + O_X], rbx
    mov [rax + O_Y], r12
    mov rcx, OBJ_TAG
    or rax, rcx
    pop r12
    pop rbx
    ret
nat_pxtarget:                   ; __pxTarget(p) -> bersaglio (undefined se p non e' un Proxy)
    mov rdi, [rsi]
    call aobj
    test rax, rax
    jz .u
    cmp dword [rax + O_CLASS], C_PROXY
    jne .u
    mov rax, [rax + O_X]
    ret
.u:
    mov rax, V_UNDEF
    ret
nat_pxhandler:                  ; __pxHandler(p) -> gestore (null se revocato)
    mov rdi, [rsi]
    call aobj
    test rax, rax
    jz .u
    cmp dword [rax + O_CLASS], C_PROXY
    jne .u
    mov rax, [rax + O_Y]
    ret
.u:
    mov rax, V_UNDEF
    ret
nat_pxrevoke:
    mov rdi, [rsi]
    call aobj
    test rax, rax
    jz .u
    cmp dword [rax + O_CLASS], C_PROXY
    jne .u
    mov rcx, V_NULL
    mov [rax + O_Y], rcx
.u:
    mov rax, V_UNDEF
    ret
; __getr(o, k, ricevente): o[k], ma un getter trovato riceve "ricevente" come this
nat_getr:
    push rbx
    push r12
    push r13
    mov rbx, [rsi]
    mov rdi, [rsi + 8]
    mov r13, [rsi + 16]
    push rdi
    push rdi
    call key_from_value
    mov r12, rax
    mov rdi, rbx
    call aobj
    test rax, rax
    jz .plain
    cmp dword [rax + O_CLASS], C_PROXY
    je .plain
    mov rdi, rax
    mov rsi, r12
    call obj_get
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .plain
    mov rcx, PTR_MASK
    and rcx, rax
    cmp dword [rcx + O_CLASS], C_ACCESSOR
    jne .plain
    mov rdi, [rcx + O_X]
    mov rax, V_UNDEF
    cmp rdi, rax
    je .r
    mov rsi, r13
    xor edx, edx
    xor ecx, ecx
    call call_function
    jmp .r
.plain:
    mov rdi, rbx
    mov rsi, [rsp]
    call get_index
.r:
    add rsp, 16
    pop r13
    pop r12
    pop rbx
    ret

; mk_error_type: rdi = nome (C): costruttore + prototipo figlio di Error
mk_error_type:
    push rbx
    push r12
    mov rbx, rdi
    mov rdi, [proto_error]
    call obj_new
    mov r12, rax
    mov rdi, rbx
    call str_from_c
    mov rdx, STR_TAG
    or rdx, rax
    mov rdi, r12
    mov rsi, [k_name]
    call obj_put
    mov rdi, [global_obj]
    mov rsi, rbx
    lea rdx, [nat_Error]
    mov rcx, r12
    call def_ctor
    pop r12
    pop rbx
    ret
