; =============================================================================
;  Girino - jsfast.inc (incluso da jslib.asm): scorciatoie per i metodi piu' chiamati
;
;  String(), charCodeAt, indexOf... sono scritti in prelude.js. __fast(funzione, n) collega alla
;  funzione una scorciatoia nativa: call_function la prova per prima; se il caso non e' quello
;  semplice (this stringa ASCII, argomenti del tipo giusto) torna con CF = 1 e gira il JavaScript.
;  Scorciatoia: rdi = this, rsi = argomenti, rdx = quanti -> CF = 0, rax = valore
; =============================================================================
section .data
global fast_tab
align 8
fast_tab:   dq 0, f_string, f_boolean, f_number, f_charat, f_charcode, f_indexof, f_includes, f_starts
            dq f_ends, f_slice, f_substring, f_lower, f_self
FAST_N      equ ($ - fast_tab) / 8

section .text
nat_fast:                       ; __fast(funzione, n)
    mov rax, [rsi]
    mov rcx, PTR_MASK
    and rax, rcx
    movq xmm0, [rsi + 8]
    cvttsd2si ecx, xmm0
    cmp ecx, FAST_N
    jae .r
    mov [rax + O_ACAP], ecx
.r:
    mov rax, V_UNDEF
    ret

f_slow:
    stc
    ret

f_string:
    test rdx, rdx
    jz f_slow
    mov rdi, [rsi]
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFA
    je .s
    cmp eax, 0xFFFB             ; oggetti
    je f_slow
    call to_string
    jmp f_ret_str
.s:
    mov rax, PTR_MASK
    and rax, rdi
    cmp byte [rax + JS_DATA], 2 ; i simboli: "Symbol(...)"
    je f_slow
    mov rax, rdi
    clc
    ret
f_ret_str:
    mov rcx, STR_TAG
    or rax, rcx
    clc
    ret
f_ret_rdi:
    mov rax, rdi
    clc
    ret

f_boolean:
    mov rdi, V_UNDEF
    test rdx, rdx
    cmovnz rdi, [rsi]
    call to_bool
f_ret_bool:                     ; eax = 0 o 1
    test eax, eax
    mov rax, V_TRUE
    mov rcx, V_FALSE
    cmovz rax, rcx
    clc
    ret

f_number:
    test rdx, rdx
    jz f_slow
    mov rdi, [rsi]
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFF9
    jb f_ret_rdi
    stc
    ret

f_self:                         ; "x".toString()
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFA
    je f_string.s
    stc
    ret

; f_this: rdi = this -> r8 = stringa (solo ASCII), r9 = lunghezza; CF = 1 se no. Conserva rsi, rdx
f_this:
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFA
    jne f_slow
    mov r8, PTR_MASK
    and r8, rdi
    push rsi
    push rdx
    push r8
    mov rdi, r8
    call u16_len
    pop r8
    pop rdx
    pop rsi
    cmp qword [uc_ascii], 0
    je f_slow
    cmp byte [r8 + JS_DATA], 2      ; un simbolo
    je f_slow
    mov r9d, [r8 + JS_LEN]
    clc
    ret

; f_int: ecx = quale argomento -> rax = intero (0 se manca o undefined: CF = 0, ZF = 1 se mancava); CF = 1 se non e' un numero
f_int:
    cmp rcx, rdx
    jae .miss
    mov rax, [rsi + rcx * 8]
    mov r10, V_UNDEF
    cmp rax, r10
    je .miss
    mov r10, rax
    shr r10, 48
    cmp r10d, 0xFFF9
    jae f_slow
    movq xmm0, rax
    cvttsd2si rax, xmm0
    mov r10, 0x8000000000000000     ; NaN, infiniti
    cmp rax, r10
    je f_slow
    test esp, esp               ; ZF = 0, CF = 0
    ret
.miss:
    xor eax, eax                ; ZF = 1, CF = 0
    ret

f_charat:
    call f_this
    jc .r
    xor ecx, ecx
    call f_int
    jc .r
    cmp rax, r9
    jae .empty
    lea rdi, [r8 + JS_DATA + rax]
    mov esi, 1
    call intern_bytes           ; la stringa unica di un carattere
    jmp f_ret_str
.empty:
    mov rax, [str_empty]
    jmp f_ret_str
.r:
    ret

f_ret_int:
    cvtsi2sd xmm0, eax
    movq rax, xmm0
    clc
    ret

f_charcode:
    call f_this
    jc .r
    xor ecx, ecx
    call f_int
    jc .r
    cmp rax, r9
    jae .nan
    movzx eax, byte [r8 + JS_DATA + rax]
    jmp f_ret_int
.nan:
    mov rax, NAN_BITS
    clc
    ret
.r:
    ret

; f_arg0: il primo argomento, una stringa -> r10 = stringa, r11 = byte; CF = 1 se no
f_arg0:
    test rdx, rdx
    jz f_slow
    mov r10, [rsi]
    mov rax, r10
    shr rax, 48
    cmp eax, 0xFFFA
    jne f_slow
    mov rax, PTR_MASK
    and r10, rax
    mov r11d, [r10 + JS_LEN]
    clc
    ret

f_find:                         ; -> eax = posizione o -1 (CF = 1: caso lento)
    call f_this
    jc .r
    call f_arg0
    jc .r
    mov ecx, 1                  ; da dove
    push r10
    call f_int
    pop r10
    jc .r
    xor ecx, ecx
    test rax, rax
    cmovns rcx, rax             ; negativo: da 0
    mov rdx, r9
    sub rdx, r11                ; ultima posizione possibile
    test r11, r11
    jz f_slow
    mov r9b, [r10 + JS_DATA]
.l:
    cmp rcx, rdx
    jg .no
    cmp [r8 + JS_DATA + rcx], r9b
    je .c
.n:
    inc rcx
    jmp .l
.c:
    mov eax, 1
.cl:
    cmp rax, r11
    jae .yes
    lea rdi, [rcx + rax]
    mov dil, [r8 + JS_DATA + rdi]
    cmp dil, [r10 + JS_DATA + rax]
    jne .n
    inc rax
    jmp .cl
.yes:
    mov eax, ecx
    clc
.r:
    ret
.no:
    mov eax, -1
    clc
    ret
f_indexof:
    call f_find
    jnc f_ret_int
    ret
f_includes:
    call f_find
    jc .r
    not eax
    shr eax, 31
    jmp f_ret_bool
.r:
    ret

f_starts:
    cmp rdx, 1
    jne f_slow
    call f_this
    jc f_slow
    call f_arg0
    jc f_slow
    xor ecx, ecx
f_cmp:                          ; [r8 dati + rcx] contro tutto r10
    sub r9, r11
    js .no
    lea rsi, [r8 + JS_DATA + rcx]
    lea rdi, [r10 + JS_DATA]
    mov rcx, r11
    cmp eax, eax                ; ZF = 1 se e' vuota
    repe cmpsb
    jne .no
    mov eax, 1
    jmp f_ret_bool
.no:
    xor eax, eax
    jmp f_ret_bool
f_ends:
    cmp rdx, 1
    jne f_slow
    call f_this
    jc f_slow
    call f_arg0
    jc f_slow
    mov rcx, r9
    sub rcx, r11
    jmp f_cmp

f_slice:
    call f_this
    jc .r
    xor ecx, ecx
    call f_int
    jc .r
    call .clamp
    mov r11, rax
    mov ecx, 1
    call f_int
    jc .r
    cmovz rax, r9               ; senza fine: fino in fondo
    call .clamp
f_sub:                          ; r11..rax
    mov rsi, rax
    sub rsi, r11
    jle f_charat.empty
    cmp rsi, r9
    je .all
    lea rdi, [r8 + JS_DATA + r11]
    cmp esi, 1
    je .one
    push r8
    call str_new
    pop r8
    jmp f_ret_str
.one:
    call intern_bytes
    jmp f_ret_str
.all:
    mov rax, r8
    jmp f_ret_str
f_slice.r:
    ret
f_slice.clamp:
    test rax, rax
    jns .p
    add rax, r9
    jns .p
    xor eax, eax
.p:
    cmp rax, r9
    cmovg rax, r9
    ret

f_substring:
    call f_this
    jc .r
    xor ecx, ecx
    call f_int
    jc .r
    call .clamp
    mov r11, rax
    mov ecx, 1
    call f_int
    jc .r
    cmovz rax, r9
    call .clamp
    cmp r11, rax
    jle f_sub
    xchg r11, rax
    jmp f_sub
.r:
    ret
.clamp:
    test rax, rax
    jns .p
    xor eax, eax
.p:
    cmp rax, r9
    cmovg rax, r9
    ret

f_lower:
    call f_this
    jc .r
    xor ecx, ecx
.l:                             ; gia' minuscola: e' lei
    cmp rcx, r9
    jae .same
    mov al, [r8 + JS_DATA + rcx]
    sub al, 'A'
    cmp al, 26
    jb f_slow
    inc rcx
    jmp .l
.same:
    mov rax, r8
    jmp f_ret_str
.r:
    ret
