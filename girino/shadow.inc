; =============================================================================
;  Girino - shadow.inc (incluso da jsdom.asm): l'albero composto dello shadow DOM
;
;  Un host ha in N_SHADOW il nodo della sua shadow root (un "#document-fragment"
;  fuori dall'albero, creato da attachShadow in dom.js). L'impaginazione e lo stile
;  leggono solo N_FIRST/N_NEXT/N_PARENT: page_layout_sh, prima di page_layout,
;  "compone" l'albero sul posto (i figli dell'host diventano quelli della shadow
;  root, ogni <slot> riceve come figli i nodi della luce a lui assegnati, o tiene i
;  suoi di riserva) e subito dopo rimette ogni puntatore com'era (registro delle
;  scritture, riletto all'indietro). Fuori da page_layout_sh, JavaScript vede
;  sempre l'albero vero. I nodi della luce non assegnati a nessuno slot non si
;  disegnano. Per lo stile valgono quindi i genitori composti (:host, ::slotted e la
;  separazione dei fogli sono compito di css.asm).
; =============================================================================
SH_MAX      equ 65536               ; scritture registrabili per impaginazione
SH_TMAX     equ 8192                ; figli della luce di un host

section .bss
sh_log:     resq 2 * SH_MAX         ; (indirizzo, valore vecchio)
sh_n:       resq 1
sh_tmp:     resq SH_TMAX
sh_tn:      resq 1
sh_on:      resq 1                  ; e' mai stata creata una shadow root?

section .rodata
c_slot_s:   db "slot", 0
c_name_s:   db "name", 0

section .text
global sh_on, page_layout_sh, shadow_compose, shadow_restore
extern page_layout

; page_layout_sh: come page_layout, ma sull'albero composto
page_layout_sh:
    cmp byte [sh_on], 0
    je page_layout
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12d, esi
    xor esi, esi                ; a che albero appartiene ogni nodo (lo stile separa i fogli ombra)
    call sh_mark
    mov rdi, rbx
    call shadow_compose
    mov rdi, rbx
    mov esi, r12d
    call page_layout
    mov rbx, rax
    mov r13, rdx
    call shadow_restore
    mov rax, rbx
    mov rdx, r13
    pop r13
    pop r12
    pop rbx
    ret

; sh_mark: rdi = nodo, rsi = shadow root del suo albero (0 = documento): N_SCOPE di tutto il
; sottoalbero vero; le shadow root degli host incontrati aprono un albero nuovo
sh_mark:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    mov [rbx + N_SCOPE], r12
    mov rdi, [rbx + N_SHADOW]
    test rdi, rdi
    jz .k
    mov rsi, rdi
    call sh_mark
.k:
    mov rbx, [rbx + N_FIRST]
.l:
    test rbx, rbx
    jz .d
    mov rdi, rbx
    mov rsi, r12
    call sh_mark
    mov rbx, [rbx + N_NEXT]
    jmp .l
.d:
    pop r12
    pop rbx
    ret

; sh_set: rdi = indirizzo, rsi = valore nuovo (si ricorda il vecchio)
sh_set:
    mov rcx, [sh_n]
    cmp rcx, SH_MAX
    jae .full
    shl rcx, 4
    lea rax, [sh_log]
    add rax, rcx
    mov [rax], rdi
    mov rdx, [rdi]
    mov [rax + 8], rdx
    inc qword [sh_n]
    mov [rdi], rsi
.full:
    ret

shadow_restore:
    mov rcx, [sh_n]
.l:
    test rcx, rcx
    jz .d
    dec rcx
    mov rax, rcx
    shl rax, 4
    lea rdx, [sh_log]
    add rdx, rax
    mov rax, [rdx]
    mov rdx, [rdx + 8]
    mov [rax], rdx
    jmp .l
.d:
    mov qword [sh_n], 0
    ret

; shadow_compose: rdi = nodo (radice del documento)
shadow_compose:
    push rbx
    push r12
    mov rbx, rdi
    cmp qword [rbx + N_SHADOW], 0
    je .kids
    mov rdi, rbx
    call sh_host
.kids:
    mov r12, [rbx + N_FIRST]
.l:
    test r12, r12
    jz .d
    mov rdi, r12
    call shadow_compose
    mov r12, [r12 + N_NEXT]
    jmp .l
.d:
    pop r12
    pop rbx
    ret

; sh_is_slot: rdi = nodo -> ZF=0 (eax=1) se e' un <slot>
sh_is_slot:
    xor eax, eax
    cmp dword [rdi + N_TYPE], NT_ELEMENT
    jne .r
    cmp qword [rdi + N_TLEN], 4
    jne .r
    mov rcx, [rdi + N_TEXT]
    mov ecx, [rcx]
    or ecx, 0x20202020
    cmp ecx, 'slot'
    jne .r
    mov eax, 1
.r:
    test eax, eax
    ret

; sh_host: rdi = host con shadow root
sh_host:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12, [rbx + N_SHADOW]
    ; 1. i figli della luce, prima di toccare i collegamenti
    xor ecx, ecx
    mov rax, [rbx + N_FIRST]
.c:
    test rax, rax
    jz .cd
    cmp rcx, SH_TMAX
    jae .cd
    lea rdx, [sh_tmp]
    mov [rdx + rcx * 8], rax
    inc rcx
    mov rax, [rax + N_NEXT]
    jmp .c
.cd:
    mov [sh_tn], rcx
    ; 2. i figli dell'host diventano quelli della shadow root
    lea rdi, [rbx + N_FIRST]
    mov rsi, [r12 + N_FIRST]
    call sh_set
    lea rdi, [rbx + N_LAST]
    mov rsi, [r12 + N_LAST]
    call sh_set
    mov r13, [r12 + N_FIRST]
.p:
    test r13, r13
    jz .pd
    lea rdi, [r13 + N_PARENT]
    mov rsi, rbx
    call sh_set
    mov r13, [r13 + N_NEXT]
    jmp .p
.pd:
    ; 3. gli slot dell'albero ombra (in ordine; non si scende dentro uno slot)
    mov r13, [r12 + N_FIRST]
    test r13, r13
    jz .out
.w:
    mov rdi, r13
    call sh_is_slot
    jz .wdown
    mov rdi, r13
    call sh_slot
    jmp .wnext
.wdown:
    mov rax, [r13 + N_FIRST]
    test rax, rax
    jz .wnext
    mov r13, rax
    jmp .w
.wnext:                             ; successivo in ordine, senza uscire dalla shadow root
    mov rax, [r13 + N_NEXT]
    test rax, rax
    jnz .wgo
    mov r13, [r13 + N_PARENT]
    test r13, r13
    jz .out
    cmp r13, rbx                    ; risaliti all'host (i figli della root puntano a lui)
    je .out
    cmp r13, r12
    je .out
    jmp .wnext
.wgo:
    mov r13, rax
    jmp .w
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; sh_slot: rdi = <slot>; assegna i nodi della luce (sh_tmp) con lo stesso nome
sh_slot:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov rbx, rdi
    lea rsi, [c_name_s]
    call get_attr
    xor r12d, r12d                  ; nome (0 = slot predefinito)
    xor r13d, r13d
    test rax, rax
    jz .nm
    mov r12, rax
    mov r13, rdx
.nm:
    xor r14d, r14d                  ; primo assegnato
    xor r15d, r15d                  ; ultimo
    xor ebp, ebp                    ; indice
.l:
    cmp rbp, [sh_tn]
    jae .ld
    lea rax, [sh_tmp]
    mov rdi, [rax + rbp * 8]
    test rdi, rdi
    jz .n
    cmp dword [rdi + N_TYPE], NT_ELEMENT
    je .el
    cmp dword [rdi + N_TYPE], NT_TEXT
    jne .n
    test r13, r13                   ; testo: solo nello slot predefinito
    jnz .n
    jmp .take
.el:
    push rdi
    lea rsi, [c_slot_s]
    call get_attr
    pop rdi
    test rax, rax
    jnz .hasname
    test r13, r13
    jnz .n
    jmp .take
.hasname:
    cmp rdx, r13
    jne .n
    test rdx, rdx
    jz .take
    push rdi
    mov rdi, rax
    mov rsi, r12
    mov rcx, rdx
    repe cmpsb
    pop rdi
    jne .n
.take:
    lea rax, [sh_tmp]
    mov qword [rax + rbp * 8], 0
    push rdi
    lea rdi, [rdi + N_PARENT]
    mov rsi, rbx
    call sh_set
    mov rdi, [rsp]
    lea rdi, [rdi + N_PREV]
    mov rsi, r15
    call sh_set
    mov rdi, [rsp]
    lea rdi, [rdi + N_NEXT]
    xor esi, esi
    call sh_set
    pop rdi
    test r15, r15
    jz .first
    push rdi
    mov rsi, rdi
    lea rdi, [r15 + N_NEXT]
    call sh_set
    pop rdi
    jmp .linked
.first:
    mov r14, rdi
.linked:
    mov r15, rdi
.n:
    inc rbp
    jmp .l
.ld:
    test r14, r14                   ; nessuno: restano i figli di riserva
    jz .out
    lea rdi, [rbx + N_FIRST]
    mov rsi, r14
    call sh_set
    lea rdi, [rbx + N_LAST]
    mov rsi, r15
    call sh_set
.out:
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; __setShadow(host, root): collega la shadow root all'host (null la toglie)
nat_setshadow:
    push rbx
    mov rdi, [rsi]
    push rsi
    call unwrap
    pop rsi
    test rax, rax
    jz .r
    mov rbx, rax
    mov rdi, [rsi + 8]
    call unwrap
    mov [rbx + N_SHADOW], rax
    mov rdi, rbx
    call sel_touch
    test rax, rax
    jz .r
    mov [rax + N_HOST], rbx
    mov byte [sh_on], 1
    mov byte [dom_dirty], 1
.r:
    mov rax, V_UNDEF
    pop rbx
    ret
