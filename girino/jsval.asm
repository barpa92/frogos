; =============================================================================
;  Girino - jsval.asm: valori JavaScript
;  stringhe (con tabella dei nomi), oggetti, array, conversioni, uguaglianza,
;  numeri <-> testo (con la FPU x87, a 80 bit, per i decimali).
;  Convenzione: argomenti in rdi, rsi, rdx, rcx; risultato in rax; rbx, rbp,
;  r12-r15 si conservano. I valori sono quelli di js.inc.
; =============================================================================
bits 64
%include "g.inc"
%include "js.inc"

extern fn_prototype, fn_prototype_get, throw_type_set
extern global_scope, scope_find_local
extern u16_len, str_slice_u, concat_needs_merge, concat_merge, galloc_str, galloc, palloc, call_function, throw_type, throw_type_key, to_str_hook_native

INTERN_BITS equ 16
INTERN_SIZE equ 1 << INTERN_BITS

section .bss
global intern_tab, global_obj, proto_object, proto_function, proto_array, proto_string
global proto_number, proto_boolean, proto_error, hook_get, hook_set, hook_in
global k_next, k_done, k_value, sym_iterator, sym_asynciter, str_symbol
extern is_big, big_eq_values, str_bigint, big_to_str
global k_length, k_prototype, k_constructor, k_tostring, k_message, k_name, k_valueof, to_prim
global str_undefined, str_null, str_true, str_false, str_empty, str_object, str_function
global str_number, str_string, str_boolean, str_nan, str_infinity, str_objobj
accessors_used: resb 8          ; 1 se la pagina ha definito almeno un getter/setter
intern_tab:     resq 1
intern_cap:     resq 1
intern_cnt:     resq 1
global_obj:     resq 1
proto_object:   resq 1
proto_function: resq 1
proto_array:    resq 1
proto_string:   resq 1
proto_number:   resq 1
proto_boolean:  resq 1
proto_error:    resq 1
hook_in:        resq 1          ; 1 = hook_get chiamato da has_property (operatore in)
hook_get:       resq 1          ; elementi DOM: rdi = oggetto, rsi = chiave -> rax = valore o 0
hook_set:       resq 1          ; rdi = oggetto, rsi = chiave, rdx = valore -> eax = 1 se gestita
k_length:       resq 1
k_prototype:    resq 1
k_constructor:  resq 1
k_tostring:     resq 1
k_message:      resq 1
k_name:         resq 1
k_valueof:      resq 1
k_toprim:       resq 1
str_default:    resq 1
k_next:         resq 1
k_done:         resq 1
k_value:        resq 1
sym_iterator:   resq 1
sym_asynciter:  resq 1
str_symbol:     resq 1
str_undefined:  resq 1
str_null:       resq 1
str_true:       resq 1
str_false:      resq 1
str_empty:      resq 1
str_object:     resq 1
str_function:   resq 1
str_number:     resq 1
str_string:     resq 1
str_boolean:    resq 1
str_nan:        resq 1
str_infinity:   resq 1
str_objobj:     resq 1
numbuf:         resb 64
cw_save:        resw 2
tmp8:           resq 2

section .rodata
align 8
ten:        dq 10.0
two63:      dq 9223372036854775808.0
two53:      dq 9007199254740992.0
inf_bits:   dq 0x7FF0000000000000
c_undefined: db "undefined", 0
c_null:     db "null", 0
c_true:     db "true", 0
c_false:    db "false", 0
c_object:   db "object", 0
c_function: db "function", 0
c_next: db "next", 0
c_done: db "done", 0
c_value: db "value", 0
c_symiter: db 2, "Symbol.iterator", 3, "w", 0
c_symaiter: db 2, "Symbol.asyncIterator", 3, "w", 0
c_symbol: db "symbol", 0
c_number:   db "number", 0
c_string:   db "string", 0
c_boolean:  db "boolean", 0
c_nan:      db "NaN", 0
c_infinity: db "Infinity", 0
c_objobj:   db "[object Object]", 0
c_length:   db "length", 0
c_prototype: db "prototype", 0
c_constructor: db "constructor", 0
c_tostring: db "toString", 0
c_message:  db "message", 0
c_name:     db "name", 0
c_valueof:  db "valueOf", 0
c_noprim:   db "Cannot convert object to primitive value", 0
c_toprim:   db 2, "Symbol.toPrimitive", 3, "w", 0
c_default:  db "default", 0
c_func_text: db "function () { [native code] }", 0
c_error:    db "Error", 0
c_colon:    db ": ", 0

section .rodata
c255:       dq 255.0
section .text
global js_val_init, str_new, str_from_c, str_hash, intern_bytes, intern_str, intern_c, str_concat
global obj_new, arr_new, arr_push, obj_find, obj_get, obj_put, get_member, set_member
global get_index, set_index, to_string, to_number, to_bool, js_typeof, strict_eq, loose_eq
global js_cmp, js_add, num_to_str, str_to_num, str_eq_js, make_str_val, arr_get, obj_to_string
extern throw_range, px_call
global native_new, key_from_value, num_is_int, str_cmp_js, obj_delete, arr_bad_len, arr_too_big

; ============================================================================
;  Stringhe
; ============================================================================
; str_new: rdi = byte, rsi = lunghezza -> rax = stringa (copia)
str_new:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    lea rdi, [rsi + 9]
    call galloc_str
    mov [rax + JS_LEN], r12d
    lea rdi, [rax + JS_DATA]
    mov rsi, rbx
    mov rcx, r12
    rep movsb
    pop r12
    pop rbx
    ret

; str_from_c: rdi = stringa C -> rax = stringa
str_from_c:
    mov rsi, rdi
    xor ecx, ecx
.l:
    cmp byte [rsi + rcx], 0
    je .e
    inc rcx
    jmp .l
.e:
    mov rsi, rcx
    jmp str_new

; fnv: rdi = byte, rsi = lunghezza -> eax = hash (mai 0)
fnv:
    mov eax, 2166136261
    xor ecx, ecx
.l:
    cmp rcx, rsi
    jae .e
    movzx edx, byte [rdi + rcx]
    xor eax, edx
    imul eax, eax, 16777619
    inc rcx
    jmp .l
.e:
    test eax, eax
    jnz .r
    inc eax
.r:
    ret

str_hash:                       ; rdi = stringa -> eax
    mov eax, [rdi + JS_HASH]
    test eax, eax
    jnz .r
    push rdi
    mov esi, [rdi + JS_LEN]
    add rdi, JS_DATA
    call fnv
    pop rdi
    mov [rdi + JS_HASH], eax
.r:
    ret

; intern_bytes: rdi = byte, rsi = lunghezza -> rax = la stringa unica con quel contenuto
intern_bytes:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12, rsi
    call fnv
    mov r13d, eax
    mov r14, [intern_tab]
    mov ecx, eax
    mov rdx, [intern_cap]
    dec edx
    and ecx, edx
.probe:
    mov rax, [r14 + rcx*8]
    test rax, rax
    jz .new
    cmp [rax + JS_HASH], r13d
    jne .next
    mov edx, [rax + JS_LEN]
    cmp rdx, r12
    jne .next
    push rcx
    lea rdi, [rax + JS_DATA]
    mov rsi, rbx
    mov rcx, r12
    repe cmpsb
    pop rcx
    jne .next
    mov rax, [r14 + rcx*8]
    jmp .out
.next:
    inc ecx
    mov rdx, [intern_cap]
    dec edx
    and ecx, edx
    jmp .probe
.new:
    push rcx
    mov rdi, rbx
    mov rsi, r12
    call str_new
    pop rcx
    mov [rax + JS_HASH], r13d
    mov [r14 + rcx*8], rax
    inc qword [intern_cnt]
    mov rdx, [intern_cnt]
    add rdx, rdx
    cmp rdx, [intern_cap]
    jbe .out
    push rax                    ; piena a meta': tabella doppia
    call intern_grow
    pop rax
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; intern_grow: raddoppia la tabella delle stringhe uniche (la vecchia resta nell'arena della pagina)
intern_grow:
    push rbx
    push r12
    push r13
    mov r12, [intern_tab]
    mov r13, [intern_cap]
    mov rdi, r13
    shl rdi, 4
    call palloc
    mov rbx, rax
    lea rax, [r13 * 2]
    mov [intern_cap], rax
    lea r8, [rax - 1]
    xor ecx, ecx
.l:
    cmp rcx, r13
    jae .d
    mov rsi, [r12 + rcx*8]
    test rsi, rsi
    jz .n
    mov eax, [rsi + JS_HASH]
    and rax, r8
.q:
    cmp qword [rbx + rax*8], 0
    je .s
    inc rax
    and rax, r8
    jmp .q
.s:
    mov [rbx + rax*8], rsi
.n:
    inc rcx
    jmp .l
.d:
    mov [intern_tab], rbx
    pop r13
    pop r12
    pop rbx
    ret

intern_str:                     ; rdi = stringa -> rax = quella unica
    mov esi, [rdi + JS_LEN]
    add rdi, JS_DATA
    jmp intern_bytes

intern_c:                       ; rdi = stringa C -> rax
    xor ecx, ecx
.l:
    cmp byte [rdi + rcx], 0
    je .e
    inc rcx
    jmp .l
.e:
    mov rsi, rcx
    jmp intern_bytes

str_concat:                     ; rdi = a, rsi = b -> rax
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    call concat_needs_merge
    jz .nomerge
    mov rdi, rbx
    mov rsi, r12
    call concat_merge
    pop r13
    pop r12
    pop rbx
    ret
.nomerge:
    mov eax, [rbx + JS_LEN]
    mov ecx, [r12 + JS_LEN]
    lea r13, [rax + rcx]
    lea rdi, [r13 + 9]
    call galloc_str
    mov [rax + JS_LEN], r13d
    lea rdi, [rax + JS_DATA]
    lea rsi, [rbx + JS_DATA]
    mov ecx, [rbx + JS_LEN]
    mov edx, ecx
    shr ecx, 3
    rep movsq
    mov ecx, edx
    and ecx, 7
    rep movsb
    lea rsi, [r12 + JS_DATA]
    mov ecx, [r12 + JS_LEN]
    mov edx, ecx
    shr ecx, 3
    rep movsq
    mov ecx, edx
    and ecx, 7
    rep movsb
    pop r13
    pop r12
    pop rbx
    ret

; str_eq_js: rdi, rsi = stringhe -> eax = 1 se uguali
str_eq_js:
    cmp rdi, rsi
    je .y
    mov eax, [rdi + JS_LEN]
    cmp eax, [rsi + JS_LEN]
    jne .n
    mov ecx, eax
    test ecx, ecx
    jz .y
    add rdi, JS_DATA
    add rsi, JS_DATA
    repe cmpsb
    jne .n
.y:
    mov eax, 1
    ret
.n:
    xor eax, eax
    ret

; str_cmp_js: -> eax = -1, 0, 1 (ordine dei byte)
str_cmp_js:
    mov ecx, [rdi + JS_LEN]
    mov edx, [rsi + JS_LEN]
    cmp ecx, edx
    cmova ecx, edx
    push rdi
    push rsi
    add rdi, JS_DATA
    add rsi, JS_DATA
    xor eax, eax                ; ZF=1, CF=0 anche se non si confronta nulla
    repe cmpsb                  ; confronta [rsi] con [rdi]: il verso e' invertito
    pop rsi
    pop rdi
    ja .lt
    jb .gt
    mov eax, [rdi + JS_LEN]
    cmp eax, [rsi + JS_LEN]
    jb .lt
    ja .gt
    xor eax, eax
    ret
.lt:
    mov eax, -1
    ret
.gt:
    mov eax, 1
    ret

make_str_val:                   ; rdi = stringa -> rax = valore
    mov rax, rdi
    mov rcx, STR_TAG
    or rax, rcx
    ret

; ============================================================================
;  Oggetti
; ============================================================================
obj_new:                        ; rdi = prototipo -> rax = oggetto
    push rdi
    mov edi, O_SIZEOF
    call galloc
    pop rdi
    mov [rax + O_PROTO], rdi
    ret

arr_new:                        ; edi = capacita' -> rax = array vuoto
    push rbx
    mov ebx, edi
    mov rdi, [proto_array]
    call obj_new
    mov dword [rax + O_CLASS], C_ARRAY
    test ebx, ebx
    jz .r
    push rax
    lea rdi, [rbx*8]
    call galloc
    mov rcx, rax
    pop rax
    mov [rax + O_X], rcx
    mov [rax + O_ACAP], ebx
.r:
    pop rbx
    ret

arr_push:                       ; rdi = array, rsi = valore
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    mov eax, [rbx + O_LENGTH]
    cmp eax, [rbx + O_ACAP]
    jb .put
    lea r8d, [rax + rax]
    cmp r8d, 8
    jae .g
    mov r8d, 8
.g:
    push r8
    lea rdi, [r8*8]
    call galloc
    pop r8
    mov rdi, rax
    mov rsi, [rbx + O_X]
    mov ecx, [rbx + O_LENGTH]
    shl ecx, 3
    rep movsb
    mov [rbx + O_X], rax
    mov [rbx + O_ACAP], r8d
    mov eax, [rbx + O_LENGTH]
.put:
    mov rcx, [rbx + O_X]
    mov [rcx + rax*8], r12
    inc eax
    mov [rbx + O_LENGTH], eax
    pop r12
    pop rbx
    ret

; errori di lunghezza degli array
arr_bad_len:
    lea rdi, [m_badlen]
    jmp throw_range
arr_too_big:
    lea rdi, [m_toobig]
    jmp throw_range
m_badlen: db "Invalid array length", 0
m_toobig: db "array troppo grande per Girino (massimo 16 milioni di elementi)", 0

arr_get:                        ; rdi = array, esi = indice -> rax (undefined fuori)
    cmp esi, [rdi + O_LENGTH]
    jae .u
    mov rax, [rdi + O_X]
    mov rax, [rax + rsi*8]
    mov rcx, V_HOLE
    cmp rax, rcx
    je .u
    ret
.u:
    mov rax, V_UNDEF
    ret


; ---- indice a hash per gli oggetti con molte proprieta' (solo C_OBJECT: usa O_SCOPE) ----------
; tabella: dword capacita' (potenza di 2), poi voci dword = indice della proprieta' + 1 (0 = vuota)
HASH_MIN equ 12
%macro HASHKEY 1                ; %1 = chiave (registro a 64 bit) -> eax = hash 32 bit
    mov rax, %1
    shr rax, 4
    imul eax, eax, 0x9E3779B1
    mov edx, eax
    shr edx, 15
    xor eax, edx
%endmacro

; obj_hfind: rdi = oggetto, rsi = chiave -> rax = coppia o 0
obj_hfind:
    mov r8, [rdi + O_SCOPE]
    test r8, r8
    jnz .have
    push rdi
    push rsi
    call obj_hbuild
    pop rsi
    pop rdi
    mov r8, [rdi + O_SCOPE]
.have:
    mov r9d, [r8]
    dec r9d
    HASHKEY rsi
    and eax, r9d
.p:
    mov edx, [r8 + 8 + rax*4]
    test edx, edx
    jz .no
    dec edx
    shl rdx, 4
    add rdx, [rdi + O_PROPS]
    cmp [rdx], rsi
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

; obj_hbuild: rdi = oggetto -> costruisce la tabella da zero
obj_hbuild:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov ecx, [rbx + O_COUNT]
    add ecx, ecx
    mov r12d, 32
.c:
    cmp r12d, ecx
    jae .cd
    add r12d, r12d
    jmp .c
.cd:
    lea rdi, [r12*4 + 8]
    call galloc
    mov [rax], r12d
    mov [rbx + O_SCOPE], rax
    mov r8, rax
    lea r9d, [r12d - 1]
    xor r13d, r13d
.i:
    cmp r13d, [rbx + O_COUNT]
    jae .done
    mov rcx, r13
    shl rcx, 4
    add rcx, [rbx + O_PROPS]
    mov rsi, [rcx]
    HASHKEY rsi
    and eax, r9d
.q:
    cmp dword [r8 + 8 + rax*4], 0
    je .s
    inc eax
    and eax, r9d
    jmp .q
.s:
    lea edx, [r13d + 1]
    mov [r8 + 8 + rax*4], edx
    inc r13d
    jmp .i
.done:
    pop r13
    pop r12
    pop rbx
    ret

obj_find:                       ; rdi = oggetto, rsi = chiave -> rax = coppia (0 se manca)
    cmp dword [rdi + O_COUNT], HASH_MIN
    jb .lin
    cmp dword [rdi + O_CLASS], C_OBJECT
    je obj_hfind
.lin:
    mov ecx, [rdi + O_COUNT]
    mov rax, [rdi + O_PROPS]
.l:
    test ecx, ecx
    jz .no
    cmp [rax], rsi
    je .r
    add rax, 16
    dec ecx
    jmp .l
.no:
    xor eax, eax
.r:
    ret

obj_get:                        ; rdi = oggetto, rsi = chiave -> rax = valore (cerca nei prototipi)
.l:
    test rdi, rdi
    jz .u
    cmp dword [rdi + O_CLASS], C_PROXY
    je .px
    mov ecx, [rdi + O_COUNT]
    mov rax, [rdi + O_PROPS]
    cmp ecx, HASH_MIN
    jb .s
    cmp dword [rdi + O_CLASS], C_OBJECT
    jne .s
    push rdi
    call obj_hfind
    pop rdi
    test rax, rax
    jz .up
    jmp .f
.s:
    test ecx, ecx
    jz .up
    cmp [rax], rsi
    je .f
    add rax, 16
    dec ecx
    jmp .s
.up:
    mov rdi, [rdi + O_PROTO]
    jmp .l
.f:
    mov rax, [rax + 8]
    ret
.u:
    mov rax, V_UNDEF
    ret
.px:                            ; un Proxy nella catena dei prototipi: la sua trappola get
    push rsi
    push rdx
    push r8
    push r9
    push r10
    push r11
    call px_get
    pop r11
    pop r10
    pop r9
    pop r8
    pop rdx
    pop rsi
    ret

; px_get: rdi = Proxy (puntatore), rsi = chiave -> rax = __pxGet(p, k)
global px_get, px_set
px_get:
    mov rax, OBJ_TAG
    or rax, rdi
    mov rcx, STR_TAG
    or rcx, rsi
    push rcx
    push rax
    mov edi, PX_GET
    mov rsi, rsp
    mov edx, 2
    call px_call
    add rsp, 16
    ret
; px_set: rdi = Proxy (puntatore), rsi = chiave, rdx = valore -> __pxSet(p, k, v)
px_set:
    mov rax, OBJ_TAG
    or rax, rdi
    mov rcx, STR_TAG
    or rcx, rsi
    push rdx
    push rdx
    push rcx
    push rax
    mov edi, PX_SET
    mov rsi, rsp
    mov edx, 3
    call px_call
    add rsp, 32
    ret

obj_put:                        ; rdi = oggetto, rsi = chiave, rdx = valore
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    call obj_find
    test rax, rax
    jz .add
    mov [rax + 8], r13
    jmp .out
.add:
    mov eax, [rbx + O_COUNT]
    cmp eax, [rbx + O_CAP]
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
    mov rsi, [rbx + O_PROPS]
    mov ecx, [rbx + O_COUNT]
    shl ecx, 4
    rep movsb
    mov [rbx + O_PROPS], rax
    mov [rbx + O_CAP], r8d
    mov eax, [rbx + O_COUNT]
.put:
    shl rax, 4
    add rax, [rbx + O_PROPS]
    mov [rax], r12
    mov [rax + 8], r13
    inc dword [rbx + O_COUNT]
    cmp dword [rbx + O_CLASS], C_OBJECT
    jne .out
    mov r8, [rbx + O_SCOPE]
    test r8, r8
    jz .out
    mov ecx, [r8]
    mov eax, [rbx + O_COUNT]
    add eax, eax
    cmp eax, ecx
    jbe .ins
    mov qword [rbx + O_SCOPE], 0   ; troppo pieno: si ricostruisce piu' grande alla prossima ricerca
    jmp .out
.ins:
    dec ecx
    HASHKEY r12
    and eax, ecx
.hq:
    cmp dword [r8 + 8 + rax*4], 0
    je .hs
    inc eax
    and eax, ecx
    jmp .hq
.hs:
    mov edx, [rbx + O_COUNT]
    mov [r8 + 8 + rax*4], edx   ; indice + 1 = nuovo conteggio
.out:
    pop r13
    pop r12
    pop rbx
    ret

obj_delete:                     ; rdi = oggetto, rsi = chiave: toglie la proprieta' propria
    push rbx
    mov rbx, rdi
    call obj_find
    test rax, rax
    jz .r
    mov rdx, [rbx + O_PROPS]
    mov ecx, [rbx + O_COUNT]
    shl rcx, 4
    add rdx, rcx
    lea rsi, [rax + 16]
    mov rdi, rax
.m:
    cmp rsi, rdx
    jae .d
    mov r8, [rsi]
    mov r9, [rsi + 8]
    mov [rdi], r8
    mov [rdi + 8], r9
    add rsi, 16
    add rdi, 16
    jmp .m
.d:
    dec dword [rbx + O_COUNT]
    cmp dword [rbx + O_CLASS], C_OBJECT
    jne .r
    mov qword [rbx + O_SCOPE], 0   ; le posizioni sono cambiate: l'indice si rifa'
.r:
    pop rbx
    ret

native_new:                     ; rdi = codice, rsi = nome (stringa unica) -> rax = oggetto funzione
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    mov rdi, [proto_function]
    call obj_new
    mov dword [rax + O_CLASS], C_NATIVE
    mov [rax + O_X], rbx
    mov [rax + O_Y], r12
    pop r12
    pop rbx
    ret

; ============================================================================
;  Accesso alle proprieta' di un valore qualsiasi
; ============================================================================
; get_member: rdi = valore, rsi = chiave (stringa unica) -> rax
get_member:
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFB
    je .obj
    cmp eax, 0xFFFA
    je .str
    cmp eax, 0xFFF9
    je .special
    mov rdi, [proto_number]
    jmp obj_get
.special:
    cmp edi, 1
    jbe .nullish
    mov rdi, [proto_boolean]
    jmp obj_get
.nullish:
    mov rdx, rdi
    mov rdi, rsi
    jmp throw_type_read
.str:
    cmp rsi, [k_length]
    jne .sp
    mov rax, rdi
    mov rcx, PTR_MASK
    and rax, rcx
    mov rdi, rax
    push rsi
    push rdx
    push rcx
    push r8
    push r9
    push r10
    call u16_len
    pop r10
    pop r9
    pop r8
    pop rcx
    pop rdx
    pop rsi
    cvtsi2sd xmm0, eax
    movq rax, xmm0
    ret
.sp:
    push rdi                    ; il valore primitivo: this per un eventuale getter
    mov rdi, [proto_string]
    call obj_get
    pop rdi
    cmp byte [accessors_used], 0
    je .ret
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .ret
    mov rcx, PTR_MASK
    and rcx, rax
    cmp dword [rcx + O_CLASS], C_ACCESSOR
    jne .ret
    mov rax, [rcx + O_X]        ; getter su String.prototype: this = la stringa
    mov rcx, V_UNDEF
    cmp rax, rcx
    je .ret
    mov rsi, rdi
    mov rdi, rax
    sub rsp, 8
    mov rdx, rsp
    xor ecx, ecx
    call call_function
    add rsp, 8
    ret
.obj:
    mov rcx, PTR_MASK
    and rdi, rcx
    mov eax, [rdi + O_CLASS]
    cmp eax, C_PROXY
    je px_get
    cmp eax, C_ARRAY
    je .len
    cmp eax, C_TYPED
    jne .nl
.len:
    cmp rsi, [k_length]
    jne .nl
    mov eax, [rdi + O_LENGTH]
    cvtsi2sd xmm0, rax
    movq rax, xmm0
    ret
.nl:
    cmp eax, C_FUNCTION
    jne .nl2
    cmp rsi, [k_prototype]
    jne .nl2
    jmp fn_prototype_get        ; il prototipo di una funzione nasce al primo uso
.nl2:
    cmp eax, C_FUNCTION         ; length di una funzione: propria, o i parametri prima del primo predefinito/resto
    jne .nl3
    cmp rsi, [k_length]
    jne .nl3
    push rdi
    push rsi
    call obj_find
    pop rsi
    pop rdi
    test rax, rax
    jnz .plain2                 ; ridefinita: anche con un getter
.flen:
    mov rcx, [rdi + O_X]
    mov rcx, [rcx + JN_A]
    xor eax, eax
.fll:
    test rcx, rcx
    jz .fld
    cmp dword [rcx + JN_TYPE], E_IDENT
    jne .fld
    cmp dword [rcx + JN_OP], 0
    jne .fld
    cmp qword [rcx + JN_B], 0
    jne .fld
    inc eax
    mov rcx, [rcx + JN_NEXT]
    jmp .fll
.fld:
    cvtsi2sd xmm0, eax
    movq rax, xmm0
    ret
.nl3:
    cmp rsi, [k_name]           ; nome di una funzione: proprio, o quello della dichiarazione
    jne .nf
    cmp eax, C_FUNCTION
    je .fname
    cmp eax, C_NATIVE
    jne .nf
.fname:
    push rdi
    push rdi
    call obj_get
    pop rdi
    pop rdi
    mov rcx, V_UNDEF
    cmp rax, rcx
    jne .fr
    mov rax, STR_TAG
    or rax, [str_empty]
    cmp dword [rdi + O_CLASS], C_FUNCTION
    jne .fr
    mov rcx, [rdi + O_X]
    mov rdx, [rcx + JN_NAME]    ; senza nome proprio: quello dedotto (metodo, var f = function)
    mov rcx, [rcx + JN_C]
    test rcx, rcx
    cmovz rcx, rdx
    test rcx, rcx
    jz .fr
    mov rax, STR_TAG
    or rax, rcx
.fr:
    ret
.nf:
    cmp eax, C_ELEMENT
    jb .plain
    cmp eax, C_ABUF             ; ArrayBuffer e tipizzati non sono elementi del DOM
    jae .plain
    mov rax, [hook_get]
    test rax, rax
    jz .plain
    push rdi
    push rsi
    call rax
    pop rsi
    pop rdi
    test rax, rax
    jnz .ret
    cmp edx, 1                  ; il numero 0 ha tutti i bit a zero: conta edx
    je .ret
.plain:
    cmp rdi, [global_obj]       ; window.x: le variabili globali (var,
    jne .plain2                 ; function, librerie) sono sue proprieta'
    push rdi
    push rsi
    mov rdi, [global_scope]
    test rdi, rdi
    jz .gno
    call scope_find_local
    test rax, rax
    jz .gno
    mov rax, [rax + 8]
    add rsp, 16
    ret
.gno:
    pop rsi
    pop rdi
.plain2:
    cmp byte [accessors_used], 0
    je obj_get
    push rdi
    call obj_get
    pop rdi
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .ret
    mov rcx, PTR_MASK
    and rcx, rax
    cmp dword [rcx + O_CLASS], C_ACCESSOR
    jne .ret
    mov rax, [rcx + O_X]        ; getter
    mov rcx, V_UNDEF
    cmp rax, rcx
    je .ret
    mov rsi, OBJ_TAG
    or rsi, rdi                 ; this = l'oggetto da cui si legge
    mov rdi, rax
    sub rsp, 8
    mov rdx, rsp
    xor ecx, ecx
    call call_function
    add rsp, 8
.ret:
    ret

; throw_type_read: rdi = chiave -> lancia TypeError
throw_type_read:
    jmp throw_type_key

; set_member: rdi = valore, rsi = chiave, rdx = nuovo valore
set_member:
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFB
    jne .nobj
    mov rcx, PTR_MASK
    and rdi, rcx
    mov eax, [rdi + O_CLASS]
    cmp eax, C_PROXY
    je px_set
    cmp eax, C_ARRAY
    jne .nl
    cmp rsi, [k_length]
    jne .nl
    movq xmm0, rdx             ; array.length = n
    cvttsd2si rax, xmm0
    cvtsi2sd xmm1, rax
    ucomisd xmm0, xmm1
    jne arr_bad_len             ; non intero (o NaN)
    jp arr_bad_len
    test rax, rax
    js arr_bad_len
    mov rcx, 0xFFFFFFFF
    cmp rax, rcx
    ja arr_bad_len
    cmp rax, ARR_LIMIT
    ja arr_too_big
    cmp eax, [rdi + O_LENGTH]
    jbe .cut
    mov rdx, V_HOLE            ; allunga: buchi
    push rax
    push rdi
.fill:
    mov rax, [rsp + 8]
    cmp eax, [rdi + O_LENGTH]
    jbe .filled
    mov rsi, rdx
    push rdx
    call arr_push
    pop rdx
    mov rdi, [rsp]
    jmp .fill
.filled:
    add rsp, 16
    ret
.cut:
    mov [rdi + O_LENGTH], eax
    ret
.nl:
    cmp eax, C_ELEMENT
    jb .plain
    cmp eax, C_ABUF
    jae .plain
    mov rax, [hook_set]
    test rax, rax
    jz .plain
    push rdi
    push rsi
    push rdx
    call rax
    pop rdx
    pop rsi
    pop rdi
    test eax, eax
    jnz .ret
.plain:
    test dword [rdi + O_FLAGS], OF_FROZEN | OF_NOEXT
    jnz .frz
.plain0:
    cmp rdi, [global_obj]       ; window.x = v con una variabile globale x:
    jne .plain2                 ; si aggiorna la variabile
    push rdi
    push rsi
    push rdx
    mov rdi, [global_scope]
    test rdi, rdi
    jz .gno
    call scope_find_local
    test rax, rax
    jz .gno
    test byte [rax], 1          ; costante: resta com'e'
    jnz .gro
    mov rdx, [rsp]
    mov [rax + 8], rdx
.gro:
    add rsp, 24
    ret
.gno:
    pop rdx
    pop rsi
    pop rdi
.plain2:
    cmp byte [accessors_used], 0
    je obj_put
    push rdi
    push rsi
    push rdx
    call obj_get
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .nacc
    mov rcx, PTR_MASK
    and rcx, rax
    cmp dword [rcx + O_CLASS], C_ACCESSOR
    jne .nacc
    mov rax, [rcx + O_Y]        ; setter
    mov rcx, V_UNDEF
    cmp rax, rcx
    je .nosetter
    pop rdx
    pop rsi
    pop rdi
    push rdx                    ; il valore, come unico argomento
    mov rsi, OBJ_TAG
    or rsi, rdi
    mov rdi, rax
    mov rdx, rsp
    mov ecx, 1
    call call_function
    add rsp, 8
    ret
.nosetter:
    add rsp, 24                 ; solo getter: la scrittura non fa nulla
    ret
.nacc:
    pop rdx
    pop rsi
    pop rdi
    jmp obj_put
.nobj:                          ; numeri, stringhe...: niente; undefined e null: TypeError
    mov rax, V_UNDEF
    cmp rdi, rax
    je .nothrow
    mov rax, V_NULL
    cmp rdi, rax
    jne .ret
.nothrow:
    mov rdx, rdi
    mov rdi, rsi
    jmp throw_type_set
.ret:
    ret

; oggetto congelato o non estensibile (rdi = oggetto, rsi = chiave, rdx = valore): la scrittura si ignora,
; salvo un setter (anche ereditato) o, se solo non estensibile, una proprieta' propria gia' esistente
set_member.frz:
    push rdi
    push rsi
    push rdx
    call obj_find
    mov rdi, [rsp + 16]
    test rax, rax
    jz .new
    test dword [rdi + O_FLAGS], OF_FROZEN
    jz .go                      ; c'e' gia' e non e' congelato: si scrive
    mov rcx, [rax + 8]          ; congelato: solo un accessorio (il setter) lavora
    jmp .acc
.new:
    mov rsi, [rsp + 8]
    call obj_get
    mov rcx, rax
.acc:
    mov rax, rcx
    shr rax, 48
    cmp eax, 0xFFFB
    jne .drop
    mov rax, PTR_MASK
    and rcx, rax
    cmp dword [rcx + O_CLASS], C_ACCESSOR
    jne .drop
.go:
    pop rdx
    pop rsi
    pop rdi
    jmp set_member.plain0
.drop:
    add rsp, 24
    ret

; def_accessor: rdi = oggetto (puntatore), rsi = chiave, rdx = funzione (valore), ecx = 1 getter / 2 setter
global def_accessor
def_accessor:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14d, ecx
    mov byte [accessors_used], 1
    call obj_find
    test rax, rax
    jz .new
    mov rcx, [rax + 8]
    mov rdx, rcx
    shr rdx, 48
    cmp edx, 0xFFFB
    jne .new
    mov rdx, PTR_MASK
    and rdx, rcx
    cmp dword [rdx + O_CLASS], C_ACCESSOR
    jne .new
    mov rax, rdx                ; l'accessorio c'e' gia': si completa
    jmp .set
.new:
    mov rdi, 0
    call obj_new
    mov dword [rax + O_CLASS], C_ACCESSOR
    mov rcx, V_UNDEF
    mov [rax + O_X], rcx
    mov [rax + O_Y], rcx
    push rax
    mov rdx, OBJ_TAG
    or rdx, rax
    mov rdi, rbx
    mov rsi, r12
    call obj_put
    pop rax
.set:
    cmp r14d, 1
    jne .s2
    mov [rax + O_X], r13
    jmp .o
.s2:
    mov [rax + O_Y], r13
.o:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; key_from_value: rdi = valore -> rax = chiave (stringa unica)
key_from_value:
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFA
    jne .conv
    mov rcx, PTR_MASK
    and rdi, rcx
    jmp intern_str
.conv:
    call to_string
    mov rdi, rax
    jmp intern_str

; num_is_int: rdi = bits di un double -> eax = 1 se e' un intero 0 <= n < 2^31, rax = valore in rdx
num_is_int:
    movq xmm0, rdi
    cvttsd2si rax, xmm0
    test rax, rax
    js .n
    cmp rax, 0x7FFFFFFF
    ja .n
    cvtsi2sd xmm1, rax
    ucomisd xmm0, xmm1
    jne .n
    jp .n
    mov rdx, rax
    mov eax, 1
    ret
.n:
    xor eax, eax
    ret

; get_index: rdi = valore (oggetto o stringa), rsi = chiave (qualunque valore)
get_index:
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFB
    je .o
    cmp eax, 0xFFFA
    jne .gen
.s:
    mov rax, rsi
    shr rax, 48
    cmp eax, 0xFFF9
    jae .gen
    push rdi
    push rsi
    mov rdi, rsi
    call num_is_int
    pop rsi
    pop rdi
    test eax, eax
    jz .gen
    mov rcx, PTR_MASK
    mov r8, rdi
    and r8, rcx
    push rdx
    push r8
    mov rdi, r8
    call u16_len
    pop r8
    pop rdx
    cmp edx, eax
    jae .undef
    mov rdi, r8
    mov esi, edx
    inc edx
    call str_slice_u
    mov rcx, STR_TAG
    or rax, rcx
    ret
.o:
    mov rcx, PTR_MASK
    mov r8, rdi
    and r8, rcx
    cmp dword [r8 + O_CLASS], C_TYPED
    je .typed
    cmp dword [r8 + O_CLASS], C_ARRAY
    jne .gen
    mov rax, rsi
    shr rax, 48
    cmp eax, 0xFFF9
    jae .gen
    push rdi
    push rsi
    mov rdi, rsi
    call num_is_int
    pop rsi
    pop rdi
    test eax, eax
    jz .gen
    mov rcx, PTR_MASK
    mov r8, rdi
    and r8, rcx
    cmp edx, [r8 + O_LENGTH]
    jae .undef
    mov rax, [r8 + O_X]
    mov rax, [rax + rdx*8]
    mov rcx, V_HOLE
    cmp rax, rcx
    je .undef
    ret
.undef:
    mov rax, V_UNDEF
    ret
.typed:                         ; Uint8Array[i]...: dagli elementi grezzi
    mov rax, rsi
    shr rax, 48
    cmp eax, 0xFFF9
    jae .tstr
    push rdi
    push rsi
    push r8
    mov rdi, rsi
    call num_is_int
    pop r8
    pop rsi
    pop rdi
    test eax, eax
    jz .gen
.tidx:
    cmp edx, [r8 + O_LENGTH]
    jae .undef
    jmp ta_load
.tstr:                          ; ta["3"]
    push rdi
    push rsi
    push r8
    mov rdi, rsi
    call canon_index
    pop r8
    pop rsi
    pop rdi
    test edx, edx
    jz .gen
    movq xmm0, rax              ; canon_index da' il numero JS
    cvttsd2si edx, xmm0
    jmp .tidx
.gen:
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFA
    je .cand
    cmp eax, 0xFFFB
    jne .gen2
    mov rcx, PTR_MASK
    mov r8, rdi
    and r8, rcx
    cmp dword [r8 + O_CLASS], C_ARRAY
    jne .gen2
.cand:                          ; array["0"]: la chiave-stringa canonica vale l'indice numerico
    push rdi
    push rsi
    mov rdi, rsi
    call canon_index
    pop rsi
    pop rdi
    test edx, edx
    jz .gen2
    mov rsi, rax
    jmp get_index
.gen2:
    push rdi
    mov rdi, rsi
    call key_from_value
    pop rdi
    mov rsi, rax
    jmp get_member

; canon_index: rdi = chiave -> edx = 1 e rax = numero, se e' una stringa che scrive un indice canonico
canon_index:
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFA
    jne .no
    mov rcx, PTR_MASK
    and rdi, rcx
    mov eax, [rdi + JS_LEN]
    test eax, eax
    jz .no
    cmp eax, 10
    ja .no
    movzx eax, byte [rdi + JS_DATA]
    sub eax, '0'
    cmp eax, 9
    ja .no
    push rbx
    mov rbx, rdi
    call str_to_num
    push rax
    mov rdi, rax
    call num_to_str
    mov rdi, rax
    mov rsi, rbx
    call str_eq_js
    pop rcx
    pop rbx
    test eax, eax
    jz .no
    mov rax, rcx
    mov edx, 1
    ret
.no:
    xor edx, edx
    ret

; set_index: rdi = valore, rsi = chiave, rdx = nuovo valore
set_index:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFB
    jne .gen
    mov rax, rsi
    shr rax, 48
    cmp eax, 0xFFF9
    jae .gen
    mov rcx, PTR_MASK
    and rbx, rcx
    cmp dword [rbx + O_CLASS], C_TYPED
    je .typed
    cmp dword [rbx + O_CLASS], C_ARRAY
    jne .gen
    mov rdi, r12
    call num_is_int
    test eax, eax
    jz .gen
    test dword [rbx + O_FLAGS], OF_FROZEN | OF_NOEXT
    jz .nofz
    test dword [rbx + O_FLAGS], OF_FROZEN
    jnz .out                    ; congelato: nulla
    cmp edx, [rbx + O_LENGTH]
    jae .out                    ; non estensibile: niente indici nuovi
.nofz:
    cmp edx, ARR_LIMIT          ; Girino tiene gli array densi: oltre il limite si rifiuta
    jae arr_too_big
.fill:
    cmp edx, [rbx + O_LENGTH]
    jb .set
    push rdx
    mov rdi, rbx
    mov rsi, V_HOLE             ; a[n] = v oltre la fine: buchi in mezzo
    call arr_push
    pop rdx
    jmp .fill
.set:
    mov rax, [rbx + O_X]
    mov [rax + rdx*8], r13
    jmp .out
.typed:                         ; ta[i] = v: convertito nel tipo degli elementi; fuori misura: nulla
    mov rdi, r12
    call num_is_int
    test eax, eax
    jz .gen
    cmp edx, [rbx + O_LENGTH]
    jae .tdone
    push rdx
    mov rdi, r13
    call to_number
    pop rdx
    mov r8, rbx
    call ta_store
.tdone:
    pop r13
    pop r12
    pop rbx
    ret
.gen:
    mov rax, rbx
    shr rax, 48
    cmp eax, 0xFFFB
    je .oa
    mov rcx, PTR_MASK
    and rax, rcx
    jmp .nc
.oa:
    mov rcx, PTR_MASK
    mov rax, rbx
    and rax, rcx
    cmp dword [rax + O_CLASS], C_ARRAY
    jne .nc
    mov rdi, r12
    call canon_index
    test edx, edx
    jz .nc
    mov rdi, rbx
    mov rcx, OBJ_TAG
    or rdi, rcx
    mov rsi, rax
    mov rdx, r13
    pop r13
    pop r12
    pop rbx
    jmp set_index
.nc:
    mov rdi, r12
    call key_from_value
    mov rsi, rax
    mov rdi, rbx
    mov rax, rbx
    test rax, rax               ; il numero 0, non un puntatore
    jz .tagged
    shr rax, 48
    jnz .tagged                 ; gia' un valore con marcatore
    mov rcx, OBJ_TAG
    or rdi, rcx
.tagged:
    mov rdx, r13
    call set_member
.out:
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  Conversioni
; ============================================================================
; to_string: rdi = valore -> rax = stringa
to_string:
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFA
    je .str
    cmp eax, 0xFFFB
    je .obj
    cmp eax, 0xFFF9
    je .special
    jmp num_to_str
.str:
    mov rax, rdi
    mov rcx, PTR_MASK
    and rax, rcx
    ret
.obj:
    push rdi
    mov rcx, PTR_MASK
    and rdi, rcx
    mov rsi, [k_toprim]         ; [Symbol.toPrimitive]("string") se c'e'
    call obj_get
    pop rdi
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .objs
    mov esi, 2
    call to_prim
    mov rdi, rax
    shr rax, 48
    cmp eax, 0xFFFB
    jne to_string
    lea rdi, [c_noprim]
    call throw_type
.objs:
    mov rcx, PTR_MASK
    and rdi, rcx
    jmp obj_to_string
.special:
    cmp edi, 0
    mov rax, [str_undefined]
    je .r
    cmp edi, 1
    mov rax, [str_null]
    je .r
    cmp edi, 2
    mov rax, [str_false]
    je .r
    mov rax, [str_true]
.r:
    ret

; to_prim: rdi = oggetto (con marcatore), esi = suggerimento (0 default, 1 number, 2 string) -> rax = primitivo
; (ToPrimitive: __toPrim(hint) se c'e' - lo usa Date -, poi valueOf/toString scritti in JavaScript)
to_prim:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12d, esi
    mov r13, PTR_MASK
    and r13, rdi                ; senza marcatore
    mov rdi, r13
    mov rsi, [k_toprim]
    call obj_get
    call .isjsfn
    jz .novo0
    lea rcx, [str_default]
    cmp r12d, 1
    jne .h1
    lea rcx, [str_number]
.h1:
    cmp r12d, 2
    jne .h2
    lea rcx, [str_string]
.h2:
    mov rcx, [rcx]
    mov rdx, STR_TAG
    or rcx, rdx
    push rcx
    push rcx
    mov rdi, rax
    mov rsi, rbx
    lea rdx, [rsp]
    mov ecx, 1
    call call_function
    add rsp, 16
    jmp .out
.novo0:
    cmp r12d, 2
    je .str
    mov rdi, r13
    mov rsi, [k_valueof]
    call obj_get
    call .isjsfn
    jz .str
    mov rdi, rax
    mov rsi, rbx
    xor edx, edx
    xor ecx, ecx
    call call_function
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .out                    ; un primitivo: fatto
.str:
    mov rdi, r13
    call obj_to_string
    mov rcx, STR_TAG
    or rax, rcx
.out:
    pop r13
    pop r12
    pop rbx
    ret
.isjsfn:                        ; rax = valore -> ZF = 0 se e' una funzione scritta in JavaScript
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .nf
    mov rcx, PTR_MASK
    and rcx, rax
    cmp dword [rcx + O_CLASS], C_FUNCTION
    jne .nf
    or ecx, 1                   ; ZF = 0
    ret
.nf:
    xor ecx, ecx                ; ZF = 1
    ret

; obj_to_string: rdi = oggetto (senza marcatore) -> rax = stringa
obj_to_string:
    push rbx
    push r12
    mov rbx, rdi
    mov rsi, [k_tostring]
    call obj_get
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .builtin
    mov rcx, PTR_MASK
    and rcx, rax
    cmp dword [rcx + O_CLASS], C_FUNCTION     ; toString scritta in JavaScript
    jne .builtin
    mov rdi, rax
    mov rsi, OBJ_TAG
    or rsi, rbx
    xor edx, edx
    xor ecx, ecx
    call call_function
    mov rdi, rax
    call to_string
    jmp .out
.builtin:
    mov eax, [rbx + O_CLASS]
    cmp eax, C_BIGINT
    jne .nbig
    mov rdi, rbx
    mov esi, 10
    call big_to_str
    jmp .out
.nbig:
    cmp eax, C_ARRAY
    je .array
    cmp eax, C_ERROR
    je .error
    cmp eax, C_FUNCTION
    je .func
    cmp eax, C_NATIVE
    je .func
    cmp eax, C_ELEMENT
    jb .plain
    cmp eax, C_ABUF
    jae .plain
    mov rdi, rbx
    call to_str_hook_native
    test rax, rax
    jnz .out
.plain:
    mov rax, [str_objobj]
    jmp .out
.func:
    lea rdi, [c_func_text]
    call str_from_c
    jmp .out
.error:                         ; "Nome: messaggio"
    mov rdi, rbx
    mov rsi, [k_name]
    call obj_get
    mov rdi, rax
    call to_string
    mov r12, rax
    mov rdi, rbx
    mov rsi, [k_message]
    call obj_get
    mov rdi, rax
    call to_string
    cmp dword [rax + JS_LEN], 0
    je .errname
    mov rbx, rax
    mov rdi, r12
    lea rsi, [c_colon]
    push rdi
    mov rdi, rsi
    call str_from_c
    mov rsi, rax
    pop rdi
    call str_concat
    mov rdi, rax
    mov rsi, rbx
    call str_concat
    jmp .out
.errname:
    mov rax, r12
    jmp .out
.array:                         ; elementi separati da virgola (null e undefined: vuoti)
    mov rdi, [str_empty]
    mov r12d, 0
.al:
    cmp r12d, [rbx + O_LENGTH]
    jae .adone
    test r12d, r12d
    jz .nocomma
    push rdi
    lea rdi, [rel .comma]
    call str_from_c
    pop rdi
    mov rsi, rax
    call str_concat
    mov rdi, rax
.nocomma:
    mov rax, [rbx + O_X]
    mov rsi, [rax + r12*8]
    mov r11, rsi
    shr r11, 1
    mov r10, 0x7FFC800000000000
    cmp r11, r10
    je .skip
    push rdi
    mov rdi, rsi
    call to_string
    pop rdi
    mov rsi, rax
    call str_concat
    mov rdi, rax
.skip:
    inc r12d
    jmp .al
.adone:
    mov rax, rdi
.out:
    pop r12
    pop rbx
    ret
.comma: db ",", 0

; to_number: rdi = valore -> xmm0 e rax (i bit)
to_number:
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFF9
    jb .num
    je .special
    cmp eax, 0xFFFA
    je .str
    mov rcx, PTR_MASK
    mov rsi, rdi
    and rsi, rcx
    cmp dword [rsi + O_CLASS], C_DATE
    jne .objstr
    mov rax, [rsi + O_Y]
    movq xmm0, rax
    ret
.objstr:
    mov esi, 1
    call to_prim
    mov rdi, rax
    jmp to_number
.str:
    mov rcx, PTR_MASK
    and rdi, rcx
    jmp str_to_num
.special:
    xorpd xmm0, xmm0
    mov rax, NAN_BITS
    cmp edi, 0
    je .nan
    cmp edi, 1
    je .zero
    cmp edi, 2
    je .zero
    mov rax, 0x3FF0000000000000
    movq xmm0, rax
    ret
.zero:
    xor eax, eax
    movq xmm0, rax
    ret
.nan:
    movq xmm0, rax
    ret
.num:
    movq xmm0, rdi
    mov rax, rdi
    ret

to_bool:                        ; rdi = valore -> eax
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFB
    je .o
    cmp eax, 0xFFFA
    je .s
    cmp eax, 0xFFF9
    je .special
    movq xmm0, rdi
    xorpd xmm1, xmm1
    ucomisd xmm0, xmm1
    jp .f
    je .f
.t:
    mov eax, 1
    ret
.s:
    mov rax, rdi
    mov rcx, PTR_MASK
    and rax, rcx
    cmp dword [rax + JS_LEN], 0
    setne al
    movzx eax, al
    ret
.special:
    cmp edi, 3
    sete al
    movzx eax, al
    ret
.o:                             ; oggetti: veri, tranne il BigInt 0 e document.all
    mov rax, 0x0000FFFFFFFFFFFF
    and rax, rdi
    test dword [rax + O_FLAGS], OF_DDA
    jnz .f
    cmp dword [rax + O_CLASS], C_BIGINT
    jne .t
    mov rcx, [rax + O_X]
    or rcx, [rax + O_Y]
    jz .f
    jmp .t
.f:
    xor eax, eax
    ret

js_typeof:                      ; rdi = valore -> rax = stringa
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFF9
    jb .num
    je .special
    cmp eax, 0xFFFA
    je .str
    mov rcx, PTR_MASK
    and rdi, rcx
    test dword [rdi + O_FLAGS], OF_DDA
    jnz .dda
    mov eax, [rdi + O_CLASS]
    cmp eax, C_PROXY            ; Proxy: "function" se il bersaglio si puo' chiamare
    jne .npx
    mov rdi, [rdi + O_X]
    jmp js_typeof
.npx:
    cmp eax, C_FUNCTION
    je .fn
    cmp eax, C_NATIVE
    je .fn
    cmp eax, C_BIGINT
    je .big
    mov rax, [str_object]
    ret
.big:
    mov rax, [str_bigint]
    ret
.fn:
    mov rax, [str_function]
    ret
.num:
    mov rax, [str_number]
    ret
.str:
    mov rax, [str_string]
    mov rcx, PTR_MASK
    and rdi, rcx
    cmp dword [rdi + JS_LEN], 0
    je .sr
    cmp byte [rdi + JS_DATA], 2     ; i simboli sono stringhe che cominciano col byte 2
    jne .sr
    mov rax, [str_symbol]
.sr:
    ret
.dda:
    mov rax, [str_undefined]
    ret
.special:
    cmp edi, 1
    mov rax, [str_object]
    je .r
    mov rax, [str_undefined]
    cmp edi, 0
    je .r
    mov rax, [str_boolean]
.r:
    ret

; ============================================================================
;  Uguaglianza e confronti
; ============================================================================
strict_eq:                      ; rdi, rsi = valori -> eax
    mov rax, rdi
    shr rax, 48
    mov rcx, rsi
    shr rcx, 48
    cmp eax, 0xFFF9
    jae .tagged
    cmp ecx, 0xFFF9
    jae .no
    movq xmm0, rdi
    movq xmm1, rsi
    ucomisd xmm0, xmm1
    jp .no
    sete al
    movzx eax, al
    ret
.tagged:
    cmp eax, 0xFFFA
    jne .bits
    cmp ecx, 0xFFFA
    jne .no
    mov rax, PTR_MASK
    and rdi, rax
    and rsi, rax
    jmp str_eq_js
.bits:
    cmp rdi, rsi
    sete al
    movzx eax, al
    jne .bigq
.ret:
    ret
.bigq:                          ; due BigInt: uguali se hanno lo stesso valore
    cmp ecx, 0xFFFB
    jne .no
    push rsi
    call is_big
    pop rdi
    test rax, rax
    jz .no
    push rax
    call is_big
    pop rdi
    test rax, rax
    jz .no
    mov rsi, rax
    jmp big_eq_values
.no:
    xor eax, eax
    ret

; cls: rdi = valore -> eax = classe (0 numero, 1 costante, 2 stringa, 3 oggetto)
cls:
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFF9
    jb .n
    sub eax, 0xFFF8
    ret
.n:
    xor eax, eax
    ret

loose_eq:                       ; == : rdi, rsi -> eax
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    call cls
    mov r8d, eax
    mov rdi, r12
    call cls
    mov r9d, eax
    ; null e undefined: uguali tra loro e a nient'altro (e a document.all)
    xor ecx, ecx
    cmp r8d, 3
    jne .n0
    mov rax, PTR_MASK
    and rax, rbx
    test dword [rax + O_FLAGS], OF_DDA
    jz .n1
    mov ecx, 1
    jmp .n1
.n0:
    cmp r8d, 1
    jne .n1
    cmp ebx, 1
    ja .n1
    mov ecx, 1
.n1:
    xor edx, edx
    cmp r9d, 3
    jne .n1b
    mov rax, PTR_MASK
    and rax, r12
    test dword [rax + O_FLAGS], OF_DDA
    jz .n2
    mov edx, 1
    jmp .n2
.n1b:
    cmp r9d, 1
    jne .n2
    cmp r12d, 1
    ja .n2
    mov edx, 1
.n2:
    mov eax, ecx
    or eax, edx
    jz .nonull
    and ecx, edx
    mov eax, ecx
    jmp .out
.nonull:
    cmp r8d, r9d
    jne .diff
    mov rdi, rbx
    mov rsi, r12
    call strict_eq
    jmp .out
.diff:
    cmp r8d, 3
    jne .d1
    mov rdi, rbx
    xor esi, esi
    call to_prim
    mov rdi, rax
    mov rsi, r12
    call loose_eq
    jmp .out
.d1:
    cmp r9d, 3
    jne .d2
    mov rdi, r12
    xor esi, esi
    call to_prim
    mov rsi, rax
    mov rdi, rbx
    call loose_eq
    jmp .out
.d2:
    mov rdi, rbx
    call to_number
    movq xmm2, xmm0
    sub rsp, 16
    movsd [rsp], xmm2
    mov rdi, r12
    call to_number
    movsd xmm2, [rsp]
    add rsp, 16
    ucomisd xmm2, xmm0
    jp .no
    sete al
    movzx eax, al
    jmp .out
.no:
    xor eax, eax
.out:
    pop r12
    pop rbx
    ret

; js_cmp: rdi, rsi -> eax = -1 minore, 0 uguali, 1 maggiore, 2 non ordinabili (NaN)
js_cmp:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFA
    jne .nums
    mov rcx, rsi
    shr rcx, 48
    cmp ecx, 0xFFFA
    jne .nums
    mov rax, PTR_MASK
    and rdi, rax
    and rsi, rax
    call str_cmp_js
    jmp .out
.nums:
    mov rax, rbx                ; oggetti: prima ToPrimitive (number), poi si riconfronta
    shr rax, 48
    cmp eax, 0xFFFB
    je .prim
    mov rax, r12
    shr rax, 48
    cmp eax, 0xFFFB
    je .prim
    mov rdi, rbx
    call to_number
    movq xmm2, xmm0
    mov rdi, r12
    call to_number
    ucomisd xmm2, xmm0
    jp .nan
    jb .lt
    ja .gt
    xor eax, eax
    jmp .out
.lt:
    mov eax, -1
    jmp .out
.gt:
    mov eax, 1
    jmp .out
.nan:
    mov eax, 2
.out:
    pop r12
    pop rbx
    ret
.prim:
    mov rdi, rbx
    call .p1
    mov rbx, rax
    mov rdi, r12
    call .p1
    mov rsi, rax
    mov rdi, rbx
    pop r12
    pop rbx
    jmp js_cmp
.p1:
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFB
    mov rax, rdi
    jne .p1r
    mov esi, 1
    jmp to_prim
.p1r:
    ret

; js_add: rdi, rsi -> rax
js_add:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    mov rax, rdi
    shr rax, 48
    mov rcx, rsi
    shr rcx, 48
    cmp eax, 0xFFFB
    je .prim
    cmp ecx, 0xFFFB
    je .prim
    cmp eax, 0xFFFA
    je .cat
    cmp ecx, 0xFFFA
    je .cat
    call to_number
    movq xmm2, xmm0
    mov rdi, r12
    call to_number
    addsd xmm0, xmm2
    movq rax, xmm0
    jmp .out
.prim:                          ; un oggetto: ToPrimitive (default) su entrambi, poi di nuovo
    mov rdi, rbx
    call .p0
    mov rbx, rax
    mov rdi, r12
    call .p0
    mov rsi, rax
    mov rdi, rbx
    pop r12
    pop rbx
    jmp js_add
.p0:
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFB
    mov rax, rdi
    jne .p0r
    xor esi, esi
    jmp to_prim
.p0r:
    ret
.cat:
    mov rdi, rbx
    call to_string
    mov rbx, rax
    mov rdi, r12
    call to_string
    mov rdi, rbx
    mov rsi, rax
    call str_concat
    mov rcx, STR_TAG
    or rax, rcx
.out:
    pop r12
    pop rbx
    ret

; ============================================================================
;  Numeri <-> testo (x87)
; ============================================================================
; x87_pow10: ecx = n >= 0 -> st0 = 10^n
x87_pow10:
    fld1
    test ecx, ecx
    jz .r
    fld qword [ten]
.l:
    fmul st1, st0
    dec ecx
    jnz .l
    fstp st0
.r:
    ret

; scaled_int: xmm0 = x (> 0), edx = k -> rax = round(x / 10^k) (k puo' essere negativo)
scaled_int:
    sub rsp, 16
    movsd [rsp], xmm0
    mov ecx, edx
    test ecx, ecx
    jns .pos
    neg ecx
    call x87_pow10
    fld qword [rsp]
    fmul st0, st1               ; x * 10^-k
    jmp .round
.pos:
    call x87_pow10
    fld qword [rsp]
    fdiv st0, st1               ; x / 10^k
.round:
    fxch st1
    fstp st0
    frndint
    fistp qword [rsp + 8]
    mov rax, [rsp + 8]
    add rsp, 16
    ret

; parse_back: rax = intero M, edx = k -> xmm0 = M * 10^k
parse_back:
    sub rsp, 16
    mov [rsp], rax
    mov ecx, edx
    test ecx, ecx
    jns .pos
    neg ecx
    call x87_pow10
    fild qword [rsp]
    fdiv st0, st1               ; M / 10^-k
    jmp .done
.pos:
    call x87_pow10
    fild qword [rsp]
    fmul st0, st1
.done:
    fxch st1
    fstp st0
    fstp qword [rsp + 8]
    movsd xmm0, [rsp + 8]
    add rsp, 16
    ret

; num_to_str: rdi = bit di un double -> rax = stringa
num_to_str:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 64
    mov rbx, rdi
    mov rax, rdi
    shl rax, 1
    mov rcx, 0xFFE0000000000000
    cmp rax, rcx
    ja .nan
    je .inf
    test rax, rax
    jz .zero
    lea r15, [rsp]              ; buffer di uscita
    xor r14d, r14d              ; lunghezza
    test rbx, rbx
    jns .pos
    mov byte [r15], '-'
    inc r14d
.pos:
    mov rax, rbx
    btr rax, 63
    movq xmm0, rax
    movsd [rsp + 48], xmm0      ; x
    ; intero piccolo: cifre esatte
    ucomisd xmm0, [two53]
    jae .general
    cvttsd2si rax, xmm0
    cvtsi2sd xmm1, rax
    ucomisd xmm0, xmm1
    jne .general
    jp .general
    mov rdi, rax
    lea rsi, [r15 + r14]
    call put_uint
    add r14d, eax
    jmp .make
.general:
    ; e = floor(log10 x)
    fldlg2
    fld qword [rsp + 48]
    fyl2x
    fnstcw [cw_save]
    movzx eax, word [cw_save]
    or ax, 0x0400
    and ax, 0xF7FF
    mov [cw_save + 2], ax
    fldcw [cw_save + 2]
    frndint
    fldcw [cw_save]
    fistp dword [rsp + 40]
    movsxd r12, dword [rsp + 40]   ; e
    mov r13d, 1                 ; cifre significative
.try:
    movsd xmm0, [rsp + 48]
    mov rdx, r12
    sub edx, r13d
    inc edx                     ; k = e - p + 1
    mov ebp, edx
    call scaled_int
    mov r8, rax                 ; M
    ; M deve avere esattamente p cifre
    mov rcx, r13
    mov r9d, 1
.pw:
    dec ecx
    jz .pwd
    imul r9, r9, 10
    jmp .pw
.pwd:                           ; r9 = 10^(p-1)
    cmp r8, r9
    jb .elow
    lea r10, [r9 + r9*4]
    add r10, r10                ; 10^p
    cmp r8, r10
    jae .ehigh
    mov rax, r8
    mov edx, ebp
    call parse_back
    movq rax, xmm0
    cmp rax, [rsp + 48]
    je .found
    inc r13d
    cmp r13d, 17
    jbe .try
    ; 17 cifre bastano sempre: prende l'ultimo
    jmp .found
.elow:
    dec r12
    jmp .try
.ehigh:
    inc r12
    jmp .try
.found:
    ; cifre di r8 in numbuf (p cifre), esponente decimale n = e + 1
    lea rdi, [numbuf]
    mov rax, r8
    mov ecx, r13d
    lea rsi, [numbuf + rcx]
.dg:
    xor edx, edx
    mov r9d, 10
    div r9
    add dl, '0'
    dec rsi
    mov [rsi], dl
    cmp rsi, rdi
    ja .dg
    ; senza zeri finali
    mov ecx, r13d
.tz:
    cmp ecx, 1
    jbe .tzd
    cmp byte [numbuf + rcx - 1], '0'
    jne .tzd
    dec ecx
    jmp .tz
.tzd:
    mov r13d, ecx               ; p
    lea r12, [r12 + 1]          ; n
    cmp r12, 21
    jg .exp
    cmp r12, 0
    jg .point
    cmp r12, -6
    jle .exp
    ; 0.000ddd
    lea rdi, [r15 + r14]
    mov byte [rdi], '0'
    mov byte [rdi + 1], '.'
    add rdi, 2
    add r14d, 2
    mov rcx, r12
    neg rcx
.z0:
    test rcx, rcx
    jz .z1
    mov byte [rdi], '0'
    inc rdi
    inc r14d
    dec rcx
    jmp .z0
.z1:
    lea rsi, [numbuf]
    mov ecx, r13d
    add r14d, ecx
    rep movsb
    jmp .make
.point:                         ; ddd.ddd o ddd000
    lea rdi, [r15 + r14]
    lea rsi, [numbuf]
    cmp r12d, r13d
    jge .intpart
    mov ecx, r12d
    add r14d, ecx
    rep movsb
    mov byte [rdi], '.'
    inc rdi
    inc r14d
    mov ecx, r13d
    sub ecx, r12d
    add r14d, ecx
    rep movsb
    jmp .make
.intpart:
    mov ecx, r13d
    add r14d, ecx
    rep movsb
    mov ecx, r12d
    sub ecx, r13d
    add r14d, ecx
.iz:
    test ecx, ecx
    jz .make
    mov byte [rdi], '0'
    inc rdi
    dec ecx
    jmp .iz
.exp:                           ; d.ddde+N
    lea rdi, [r15 + r14]
    mov al, [numbuf]
    mov [rdi], al
    inc rdi
    inc r14d
    cmp r13d, 1
    jbe .e1
    mov byte [rdi], '.'
    inc rdi
    inc r14d
    lea rsi, [numbuf + 1]
    mov ecx, r13d
    dec ecx
    add r14d, ecx
    rep movsb
.e1:
    mov byte [rdi], 'e'
    inc rdi
    inc r14d
    mov rax, r12
    dec rax                     ; esponente = n - 1
    mov byte [rdi], '+'
    test rax, rax
    jns .e2
    mov byte [rdi], '-'
    neg rax
.e2:
    inc rdi
    inc r14d
    mov rsi, rdi
    mov rdi, rax
    call put_uint
    add r14d, eax
.make:
    mov rdi, r15
    mov esi, r14d
    call str_new
    jmp .out
.nan:
    mov rax, [str_nan]
    jmp .out
.inf:
    mov rax, [str_infinity]
    test rbx, rbx
    jns .out
    lea rdi, [rel .minf]
    call str_from_c
    jmp .out
.zero:
    lea rdi, [rel .z]
    call str_from_c
.out:
    add rsp, 64
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.minf: db "-Infinity", 0
.z: db "0", 0

; put_uint: rdi = intero senza segno, rsi = destinazione -> eax = cifre scritte
put_uint:
    push rbx
    lea r8, [numbuf + 32]
    mov rbx, r8
    mov rax, rdi
    mov ecx, 10
.l:
    xor edx, edx
    div rcx
    add dl, '0'
    dec r8
    mov [r8], dl
    test rax, rax
    jnz .l
    mov rcx, rbx
    sub rcx, r8
    mov eax, ecx
    mov rdi, rsi
    mov rsi, r8
    rep movsb
    pop rbx
    ret

; str_to_num: rdi = stringa -> xmm0 e rax = numero (NaN se non e' un numero)
str_to_num:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 16
    mov ecx, [rdi + JS_LEN]
    lea rsi, [rdi + JS_DATA]
    lea rdx, [rsi + rcx]
.ws:                             ; spazi in testa
    cmp rsi, rdx
    jae .empty
    cmp byte [rsi], ' '
    ja .trimend
    inc rsi
    jmp .ws
.trimend:
.wt:
    cmp byte [rdx - 1], ' '
    ja .start
    dec rdx
    jmp .wt
.empty:
    xor eax, eax
    movq xmm0, rax
    jmp .out
.start:
    xor r12d, r12d              ; segno
    cmp byte [rsi], '-'
    jne .plus
    mov r12d, 1
    inc rsi
    jmp .afters
.plus:
    cmp byte [rsi], '+'
    jne .afters
    inc rsi
.afters:
    cmp rsi, rdx
    jae .bad
    ; Infinity
    lea rax, [rsi + 8]
    cmp rax, rdx
    jne .hex
    cmp dword [rsi], 'Infi'
    jne .hex
    cmp dword [rsi + 4], 'nity'
    jne .hex
    mov rax, 0x7FF0000000000000
    jmp .sign
.hex:
    lea rax, [rsi + 2]
    cmp rax, rdx
    jae .dec
    cmp byte [rsi], '0'
    jne .dec
    mov al, [rsi + 1]
    or al, 0x20
    cmp al, 'x'
    jne .dec
    add rsi, 2
    xor r13d, r13d
    cmp rsi, rdx
    jae .bad
.hl:
    cmp rsi, rdx
    jae .hdone
    movzx eax, byte [rsi]
    sub eax, '0'
    cmp eax, 9
    jbe .hd
    movzx eax, byte [rsi]
    or eax, 0x20
    sub eax, 'a' - 10
    cmp eax, 10
    jb .bad
    cmp eax, 15
    ja .bad
.hd:
    shl r13, 4
    add r13, rax
    inc rsi
    jmp .hl
.hdone:
    cvtsi2sd xmm0, r13
    movq rax, xmm0
    jmp .sign
.dec:
    xor r13d, r13d              ; mantissa
    xor r14d, r14d              ; esponente decimale
    xor ebx, ebx                ; cifre viste
    xor r8d, r8d                ; cifre usate
.int:
    cmp rsi, rdx
    jae .fin
    movzx eax, byte [rsi]
    sub eax, '0'
    cmp eax, 9
    ja .dot
    inc ebx
    cmp r8d, 18
    jae .drop
    imul r13, r13, 10
    add r13, rax
    test r13, r13
    jz .nu
    inc r8d
.nu:
    inc rsi
    jmp .int
.drop:
    inc r14d
    inc rsi
    jmp .int
.dot:
    cmp byte [rsi], '.'
    jne .e
    inc rsi
.frac:
    cmp rsi, rdx
    jae .fin
    movzx eax, byte [rsi]
    sub eax, '0'
    cmp eax, 9
    ja .e
    inc ebx
    cmp r8d, 18
    jae .fskip
    imul r13, r13, 10
    add r13, rax
    test r13, r13
    jz .fz
    inc r8d
.fz:
    dec r14d
.fskip:
    inc rsi
    jmp .frac
.e:
    test ebx, ebx
    jz .bad
    mov al, [rsi]
    or al, 0x20
    cmp al, 'e'
    jne .fin
    inc rsi
    xor r9d, r9d                ; segno dell'esponente
    cmp rsi, rdx
    jae .bad
    cmp byte [rsi], '-'
    jne .ep
    mov r9d, 1
    inc rsi
    jmp .ed
.ep:
    cmp byte [rsi], '+'
    jne .ed
    inc rsi
.ed:
    xor eax, eax
    xor ecx, ecx
.el:
    cmp rsi, rdx
    jae .eend
    movzx r10d, byte [rsi]
    sub r10d, '0'
    cmp r10d, 9
    ja .bad
    imul eax, eax, 10
    add eax, r10d
    cmp eax, 100000
    jbe .en
    mov eax, 100000
.en:
    inc ecx
    inc rsi
    jmp .el
.eend:
    test ecx, ecx
    jz .bad
    test r9d, r9d
    jz .eadd
    neg eax
.eadd:
    add r14d, eax
.fin:
    cmp rsi, rdx
    jne .bad
    test ebx, ebx
    jz .bad
    mov rax, r13
    mov edx, r14d
    test rax, rax
    jz .zero
    cmp edx, 330
    jg .infv
    cmp edx, -340
    jl .zero
    call parse_back
    movq rax, xmm0
    jmp .sign
.zero:
    xor eax, eax
    jmp .sign
.infv:
    mov rax, 0x7FF0000000000000
.sign:
    test r12d, r12d
    jz .done
    btc rax, 63
.done:
    movq xmm0, rax
    jmp .out
.bad:
    mov rax, NAN_BITS
    movq xmm0, rax
.out:
    movq rax, xmm0
    add rsp, 16
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  Avvio
; ============================================================================
js_val_init:
    push rbx
    mov edi, INTERN_SIZE * 8
    call palloc
    mov [intern_tab], rax
    mov qword [intern_cap], INTERN_SIZE
    mov qword [intern_cnt], 0
%macro MKSTR 2
    lea rdi, [%2]
    call intern_c
    mov [%1], rax
%endmacro
    MKSTR str_undefined, c_undefined
    MKSTR str_null, c_null
    MKSTR str_true, c_true
    MKSTR str_false, c_false
    MKSTR str_object, c_object
    MKSTR str_function, c_function
    MKSTR str_number, c_number
    MKSTR str_string, c_string
    MKSTR str_boolean, c_boolean
    MKSTR str_nan, c_nan
    MKSTR str_infinity, c_infinity
    MKSTR str_objobj, c_objobj
    MKSTR k_length, c_length
    MKSTR k_prototype, c_prototype
    MKSTR k_constructor, c_constructor
    MKSTR k_tostring, c_tostring
    MKSTR k_message, c_message
    MKSTR k_name, c_name
    MKSTR k_valueof, c_valueof
    MKSTR k_toprim, c_toprim
    MKSTR str_default, c_default
    MKSTR k_next, c_next
    MKSTR k_done, c_done
    MKSTR k_value, c_value
    MKSTR sym_iterator, c_symiter
    MKSTR sym_asynciter, c_symaiter
    MKSTR str_symbol, c_symbol
    xor esi, esi
    lea rdi, [numbuf]
    call intern_bytes           ; la stringa vuota
    mov [str_empty], rax
    xor edi, edi
    call obj_new
    mov [proto_object], rax
    mov rdi, [proto_object]
    call obj_new
    mov [proto_function], rax
    mov rdi, [proto_object]
    call obj_new
    mov [proto_array], rax
    mov rdi, [proto_object]
    call obj_new
    mov [proto_string], rax
    mov rdi, [proto_object]
    call obj_new
    mov [proto_number], rax
    mov rdi, [proto_object]
    call obj_new
    mov [proto_boolean], rax
    mov rdi, [proto_object]
    call obj_new
    mov [proto_error], rax
    mov rdi, [proto_object]
    call obj_new
    mov [global_obj], rax
    pop rbx
    ret

; ============================================================================
;  Array tipizzati: elementi grezzi
; ============================================================================
; ta_elsize: ecx = tipo -> ecx = byte per elemento
global ta_elsize, ta_load, ta_store, ta_rawload, ta_rawstore
ta_elsize:
    cmp ecx, 3
    jb .one
    cmp ecx, 5
    jb .two
    cmp ecx, 8
    jb .four
    mov ecx, 8
    ret
.one:
    mov ecx, 1
    ret
.two:
    mov ecx, 2
    ret
.four:
    mov ecx, 4
    ret

; ta_load: r8 = oggetto tipizzato, edx = indice (gia' controllato) -> rax = numero JS
ta_load:
    movzx ecx, byte [r8 + O_FLAGS]
    mov rdi, [r8 + O_X]
    push rcx
    call ta_elsize
    mov eax, edx
    imul rax, rcx
    add rdi, rax
    pop rcx
    jmp ta_rawload

; ta_rawload: rdi = indirizzo, ecx = tipo -> rax = numero JS
; tipi: 0 Int8, 1 Uint8, 2 Uint8Clamped, 3 Int16, 4 Uint16, 5 Int32, 6 Uint32, 7 Float32, 8 Float64
ta_rawload:
    cmp ecx, 7
    je .f32
    cmp ecx, 8
    je .f64
    cmp ecx, 0
    je .i8
    cmp ecx, 3
    jb .u8
    je .i16
    cmp ecx, 4
    je .u16
    cmp ecx, 5
    je .i32
    mov eax, [rdi]
    jmp .int
.i8:
    movsx rax, byte [rdi]
    jmp .int
.u8:
    movzx eax, byte [rdi]
    jmp .int
.i16:
    movsx rax, word [rdi]
    jmp .int
.u16:
    movzx eax, word [rdi]
    jmp .int
.i32:
    movsxd rax, dword [rdi]
.int:
    cvtsi2sd xmm0, rax
    movq rax, xmm0
    ret
.f32:
    cvtss2sd xmm0, [rdi]
    movq rax, xmm0
    ucomisd xmm0, xmm0          ; NaN: quello canonico (gli altri sono tag del NaN-boxing)
    jnp .r
    mov rax, 0x7FF8000000000000
.r:
    ret
.f64:
    mov rax, [rdi]
    mov rcx, rax                ; idem
    shl rcx, 1
    mov rdx, 0xFFE0000000000000
    cmp rcx, rdx
    jbe .r64
    mov rax, 0x7FF8000000000000
.r64:
    ret

; ta_store: r8 = oggetto tipizzato, edx = indice, rax = numero (double grezzo)
ta_store:
    movzx ecx, byte [r8 + O_FLAGS]
    mov rdi, [r8 + O_X]
    push rcx
    call ta_elsize
    mov r9d, edx
    imul r9, rcx
    add rdi, r9
    pop rcx
    ; (cade in ta_rawstore)
; ta_rawstore: rdi = indirizzo, ecx = tipo, rax = numero (double)
ta_rawstore:
    movq xmm0, rax
    cmp ecx, 7
    je .f32
    cmp ecx, 8
    je .f64
    cmp ecx, 2
    je .clamp
    ucomisd xmm0, xmm0          ; NaN e infiniti: 0 (ToInt32)
    jp .zero
    mov rdx, 0x7FF0000000000000
    mov r9, rax
    shl r9, 1
    shr r9, 1
    cmp r9, rdx
    jae .zero
    mov rdx, 0x43E0000000000000 ; oltre 2^63: si prende il resto modulo 2^32 a mano
    cmp r9, rdx
    jae .big
    cvttsd2si rax, xmm0
    jmp .put
.big:                           ; |x| >= 2^63: x = m * 2^e con e >= 11; modulo 2^32 dai bit
    mov r9, rax                 ; (niente roundsd: la CPU di QEMU puo' non avere SSE4.1)
    shr r9, 52
    and r9d, 0x7FF
    sub r9d, 1075               ; e = esponente - 1023 - 52
    cmp r9d, 32
    jae .zero
    mov rdx, rax
    mov r10, 0x000FFFFFFFFFFFFF
    and rdx, r10
    mov r10, 0x0010000000000000
    or rdx, r10                 ; mantissa con l'1 implicito
    push rcx
    mov ecx, r9d
    shl rdx, cl
    pop rcx
    test rax, rax
    jns .bp
    neg rdx
.bp:
    mov rax, rdx
    jmp .put
.zero:
    xor eax, eax
.put:
    cmp ecx, 3
    jb .b
    cmp ecx, 5
    jb .w
    mov [rdi], eax
    ret
.b:
    mov [rdi], al
    ret
.w:
    mov [rdi], ax
    ret
.clamp:                         ; Uint8Clamped: 0..255, arrotondato al pari
    ucomisd xmm0, xmm0
    jp .c0
    xorpd xmm1, xmm1
    ucomisd xmm0, xmm1
    jbe .c0
    movsd xmm1, [rel c255]
    ucomisd xmm0, xmm1
    jae .c255
    cvtsd2si eax, xmm0
    mov [rdi], al
    ret
.c0:
    mov byte [rdi], 0
    ret
.c255:
    mov byte [rdi], 255
    ret
.f32:
    cvtsd2ss xmm0, xmm0
    movss [rdi], xmm0
    ret
.f64:
    mov [rdi], rax
    ret
