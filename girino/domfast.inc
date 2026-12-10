; =============================================================================
;  Girino - domfast.inc (incluso da jsdom.asm): le visite dell'albero chieste da dom.js
;  (querySelector, matches, closest, contains, custom elements). In JavaScript creavano un
;  oggetto per ogni nodo visitato; qui solo per quelli trovati.
; =============================================================================
extern sel_prep, sel_test

section .text
; qs_begin: rdi = this, rsi = argomenti (selettore) -> rbx = nodo, CF = 1 se non si puo'
qs_begin:
    push rsi
    call unwrap
    pop rsi
    mov rbx, rax
    test rax, rax
    jz .no
    mov rdi, [rsi]
    call cs_of
    mov rsi, rax
    add rdx, rax
    call sel_prep
    test eax, eax
    jle .no
    clc
    ret
.no:
    stc
    ret

; dw_next: r12 = nodo, rbx = radice -> r12 = il prossimo in ordine (0 = finiti)
dw_next:
    mov rax, [r12 + N_FIRST]
    test rax, rax
    jnz .r
.up:
    mov rax, [r12 + N_NEXT]
    test rax, rax
    jnz .r
    mov r12, [r12 + N_PARENT]
    test r12, r12
    jz .z
    cmp r12, rbx
    jne .up
.z:
    xor eax, eax
.r:
    mov r12, rax
    ret

; el.__qs(selettore) -> il primo discendente che vale, o null
nat_qs:
    push rbx
    push r12
    push r13
    call qs_begin
    jc .no
    mov r12, [rbx + N_FIRST]
.l:
    test r12, r12
    jz .no
    cmp dword [r12 + N_TYPE], NT_ELEMENT
    jne .n
    mov rdi, r12
    call sel_test
    test eax, eax
    jnz .hit
.n:
    call dw_next
    jmp .l
.hit:
    mov rdi, r12
    call wrap_node
    jmp .out
.no:
    mov rax, V_NULL
.out:
    pop r13
    pop r12
    pop rbx
    ret

; el.__qsa(selettore) -> array di tutti
nat_qsa:
    push rbx
    push r12
    push r13
    push rsi                        ; il testo del selettore resta vivo tramite gli argomenti
    push rdi
    mov edi, 4
    call arr_new
    mov r13, rax
    pop rdi
    pop rsi
    call qs_begin
    jc .out
    mov r12, [rbx + N_FIRST]
.l:
    test r12, r12
    jz .out
    cmp dword [r12 + N_TYPE], NT_ELEMENT
    jne .n
    mov rdi, r12
    call sel_test
    test eax, eax
    jz .n
    mov rdi, r12
    call wrap_node
    mov rdi, r13
    mov rsi, rax
    call arr_push
.n:
    call dw_next
    jmp .l
.out:
    mov rax, OBJ_TAG
    or rax, r13
    pop r13
    pop r12
    pop rbx
    ret

; el.__mt(selettore) -> matches
nat_mt:
    push rbx
    call qs_begin
    jc .no
    mov rdi, rbx
    call sel_test
    test eax, eax
    jz .no
    mov rax, V_TRUE
    pop rbx
    ret
.no:
    mov rax, V_FALSE
    pop rbx
    ret

; el.__cl(selettore) -> closest
nat_cl:
    push rbx
    call qs_begin
    jc .no
.l:
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    jne .no
    mov rdi, rbx
    call sel_test
    test eax, eax
    jnz .hit
    mov rbx, [rbx + N_PARENT]
    test rbx, rbx
    jnz .l
.no:
    mov rax, V_NULL
    pop rbx
    ret
.hit:
    mov rdi, rbx
    pop rbx
    jmp wrap_node

; el.contains(altro)
nat_contains:
    push rsi
    call unwrap
    pop rsi
    push rax
    xor eax, eax
    test edx, edx
    jz .g
    mov rdi, [rsi]
    call unwrap
.g:
    pop rcx
    test rcx, rcx
    jz .no
.l:
    test rax, rax
    jz .no
    cmp rax, rcx
    je .yes
    mov rax, [rax + N_PARENT]
    jmp .l
.yes:
    mov rax, V_TRUE
    ret
.no:
    mov rax, V_FALSE
    ret

; __inDoc(nodo) -> e' nel documento, anche passando dagli host delle shadow root
nat_indoc:
    mov rdi, [rsi]
    call unwrap
.l:
    test rax, rax
    jz nat_contains.no
    cmp rax, [dom_root]
    je nat_contains.yes
    mov rcx, [rax + N_PARENT]
    test rcx, rcx
    jnz .g
    mov rcx, [rax + N_HOST]
.g:
    mov rax, rcx
    jmp .l

; __rootOf(nodo) -> il nodo in cima al suo albero (documento, shadow root, frammento)
nat_rootof:
    mov rdi, [rsi]
    call unwrap
    test rax, rax
    jz .no
.l:
    mov rdi, rax
    mov rax, [rdi + N_PARENT]
    test rax, rax
    jnz .l
    jmp wrap_node
.no:
    mov rax, V_NULL
    ret

; __ceList(radice, nome, anche la radice) -> elementi dell'albero, shadow root comprese, in ordine. Con un nome:
; quelli con quel tag; senza: quelli che possono essere custom elements (trattino nel tag) o host. Sempre
; quelli con l'attributo is
nat_celist:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r15, rsi
    mov edi, 4
    call arr_new
    mov r12, rax
    mov rdi, [r15]
    call unwrap
    mov rbx, rax
    test rax, rax
    jz .out
    xor r13d, r13d                  ; nome cercato
    xor r14d, r14d
    mov rax, [r15 + 8]
    shr rax, 48
    cmp eax, 0xFFFA
    jne .nn
    mov rdi, [r15 + 8]
    call cs_of
    mov r13, rax
    mov r14, rdx
.nn:
    mov rax, V_TRUE
    cmp [r15 + 16], rax
    jne .kids
    mov rdi, rbx
    call ce_test
.kids:
    mov rdi, [rbx + N_SHADOW]
    test rdi, rdi
    jz .k2
    call ce_walk
.k2:
    mov rdi, rbx
    call ce_walk
.out:
    mov rax, OBJ_TAG
    or rax, r12
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

ce_walk:                            ; rdi = nodo: i suoi discendenti
    push rbx
    mov rbx, [rdi + N_FIRST]
.l:
    test rbx, rbx
    jz .d
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    jne .n
    mov rdi, rbx
    call ce_test
    mov rdi, [rbx + N_SHADOW]
    test rdi, rdi
    jz .k
    call ce_walk
.k:
    cmp qword [rbx + N_FIRST], 0
    je .n
    mov rdi, rbx
    call ce_walk
.n:
    mov rbx, [rbx + N_NEXT]
    jmp .l
.d:
    pop rbx
    ret

ce_test:                            ; rdi = nodo: nell'array r12 se va bene
    cmp dword [rdi + N_TYPE], NT_ELEMENT
    jne .r
    mov rsi, [rdi + N_TEXT]
    mov rcx, [rdi + N_TLEN]
    test r13, r13
    jz .dash
    cmp rcx, r14
    jne .is
    push rdi
    mov rdi, r13
    repe cmpsb
    pop rdi
    je .add
    jmp .is
.dash:
    cmp qword [rdi + N_SHADOW], 0
    jne .add
.dl:
    dec rcx
    js .is
    cmp byte [rsi + rcx], '-'
    jne .dl
    jmp .add
.is:
    cmp qword [rdi + N_ATTRS], 0
    je .r
    push rdi
    lea rsi, [c_is_s]
    call get_attr
    pop rdi
    test rax, rax
    jz .r
.add:
    call wrap_node
    mov rdi, r12
    mov rsi, rax
    jmp arr_push
.r:
    ret

; localName: la stringa unica del tag (niente memoria nuova a ogni lettura)
g_lname:
    cmp dword [rdi + N_TYPE], NT_ELEMENT
    jne .no
    mov rsi, [rdi + N_TLEN]
    mov rdi, [rdi + N_TEXT]
    call intern_bytes
    mov rcx, STR_TAG
    or rax, rcx
    mov edx, 1
    ret
.no:
    mov rax, V_NULL
    mov edx, 1
    ret

; tabella delle chiavi di getter_tab e setter_tab: indice trovato senza scorrerle
KH_N        equ 512
section .bss
kh_get:     resq 2 * KH_N           ; (chiave, indice)
kh_set:     resq 2 * KH_N
section .rodata
c_is_s:     db "is", 0
section .text
%macro KHASH 0                      ; rsi = chiave -> eax = posto * 16
    mov eax, esi
    shr eax, 4
    mov ecx, esi
    shr ecx, 13
    xor eax, ecx
    and eax, KH_N - 1
    shl eax, 4
%endmacro
; kh_build: rdi = tabella, rdx = elenco di chiavi (0 in fondo)
kh_build:
    push rdi
    mov ecx, 2 * KH_N
    xor eax, eax
    rep stosq
    pop rdi
    xor r8d, r8d
.l:
    mov rsi, [rdx + r8 * 8]
    test rsi, rsi
    jz .d
    KHASH
.p:
    cmp qword [rdi + rax], 0
    je .put
    add eax, 16
    and eax, KH_N * 16 - 1
    jmp .p
.put:
    mov [rdi + rax], rsi
    mov [rdi + rax + 8], r8
    inc r8d
    jmp .l
.d:
    ret
; kh_find: rdi = tabella, rsi = chiave -> ecx = indice (-1 = non c'e')
kh_find:
    KHASH
.p:
    cmp [rdi + rax], rsi
    je .f
    cmp qword [rdi + rax], 0
    je .no
    add eax, 16
    and eax, KH_N * 16 - 1
    jmp .p
.f:
    mov ecx, [rdi + rax + 8]
    ret
.no:
    mov ecx, -1
    ret
