; =============================================================================
;  Girino - calc.inc (incluso da css.asm): calc(), min(), max(), clamp()
;
;  Un valore e' una coppia: xmm0 = px (o numero puro), xmm1 = percentuale, eax = 1 se ha un'unita'.
;  Il risultato misto (100% - 240px) sta in un PCT: percentuale nei bit 0-15, px con segno nei bit 16-29;
;  lo sciolgono resolve e off_val (layout.asm). min e max fra px e percentuali si decidono con la
;  larghezza della finestra.
; =============================================================================
section .bss
calc_err:   resd 1
calc_deep:  resd 1
section .rodata
align 8
cf_10:      dq 10.0
cf_100:     dq 100.0
cf_mil:     dq 1000000.0
cf_nmil:    dq -1000000.0
cf_005:     dq 0.005
cf_16:      dq 16.0
cf_half:    dq 0.5
cf_pt:      dq 1.3333333333333333
cf_in:      dq 96.0
cf_cm:      dq 37.795275590551181
section .text

; css_calc: rsi..r11 = valore che comincia con una lettera, '-' o '(' ; r9d = corpo del testo
; -> eax come css_len, CF se non e' una funzione conosciuta. Tocca rsi, rdi, rcx, rdx, r8, r10, xmm.
css_calc:
    mov dword [calc_err], 0
    mov dword [calc_deep], 0
    call cc_factor
    call cc_ws
    cmp rsi, r11
    jne .bad
    cmp dword [calc_err], 0
    jne .bad
    movsd xmm2, xmm1
    call .abs2
    comisd xmm2, [cf_005]
    jb .px
    xorpd xmm2, xmm2
    comisd xmm1, xmm2           ; percentuale negativa: non si rappresenta, restano i px
    jb .px
    minsd xmm1, [cf_mil]
    movsd xmm2, xmm1
    mulsd xmm2, [cf_100]
    cvtsd2si eax, xmm2
    mov [css_pct100], eax
    xor edx, edx
    mov ecx, 100
    div ecx
    cmp eax, 65000
    ja .bad
    mov edx, eax
    call .lim
    cvtsd2si eax, xmm0
    mov ecx, 8191
    cmp eax, ecx
    cmovg eax, ecx
    mov ecx, -8192
    cmp eax, ecx
    cmovl eax, ecx
    and eax, 0x3FFF
    shl eax, 16
    or eax, edx
    or eax, PCT
    clc
    ret
.px:
    call .lim
    cvtsd2si eax, xmm0
    clc
    ret
.bad:
    stc
    ret
.lim:
    minsd xmm0, [cf_mil]
    maxsd xmm0, [cf_nmil]
    ret
.abs2:
    xorpd xmm3, xmm3
    subsd xmm3, xmm2
    maxsd xmm2, xmm3
    ret

cc_ws:
    cmp rsi, r11
    jae .r
    cmp byte [rsi], ' '
    ja .r
    inc rsi
    jmp cc_ws
.r: ret

cc_fail:
    mov dword [calc_err], 1
    mov rsi, r11
    xorpd xmm0, xmm0
    xorpd xmm1, xmm1
    xor eax, eax
    ret

; cc_expr: termini con + e -
cc_expr:
    call cc_term
.l:
    call cc_ws
    cmp rsi, r11
    jae .r
    mov cl, [rsi]
    cmp cl, '+'
    je .op
    cmp cl, '-'
    jne .r
.op:
    inc rsi
    sub rsp, 24
    movsd [rsp], xmm0
    movsd [rsp + 8], xmm1
    mov [rsp + 16], eax
    mov [rsp + 20], cl
    call cc_term
    or eax, [rsp + 16]
    cmp byte [rsp + 20], '-'
    je .sub
    addsd xmm0, [rsp]
    addsd xmm1, [rsp + 8]
    jmp .n
.sub:
    movsd xmm2, [rsp]
    subsd xmm2, xmm0
    movsd xmm0, xmm2
    movsd xmm2, [rsp + 8]
    subsd xmm2, xmm1
    movsd xmm1, xmm2
.n:
    add rsp, 24
    jmp .l
.r:
    ret

; cc_term: fattori con * e /
cc_term:
    call cc_factor
.l:
    call cc_ws
    cmp rsi, r11
    jae .r
    mov cl, [rsi]
    cmp cl, '*'
    je .op
    cmp cl, '/'
    jne .r
.op:
    inc rsi
    sub rsp, 24
    movsd [rsp], xmm0
    movsd [rsp + 8], xmm1
    mov [rsp + 16], eax
    mov [rsp + 20], cl
    call cc_factor
    cmp byte [rsp + 20], '/'
    je .div
    test eax, eax
    jz .right                   ; il numero puro e' a destra
    cmp dword [rsp + 16], 0     ; px * px: non vale
    jne .bad
    movsd xmm2, [rsp]
    mulsd xmm0, xmm2
    mulsd xmm1, xmm2
    jmp .n
.right:
    movsd xmm2, xmm0
    movsd xmm0, [rsp]
    movsd xmm1, [rsp + 8]
    mulsd xmm0, xmm2
    mulsd xmm1, xmm2
    mov eax, [rsp + 16]
    jmp .n
.div:
    test eax, eax
    jnz .bad
    xorpd xmm3, xmm3
    ucomisd xmm0, xmm3
    je .bad
    movsd xmm2, xmm0
    movsd xmm0, [rsp]
    movsd xmm1, [rsp + 8]
    divsd xmm0, xmm2
    divsd xmm1, xmm2
    mov eax, [rsp + 16]
.n:
    add rsp, 24
    jmp .l
.bad:
    add rsp, 24
    jmp cc_fail
.r:
    ret

; cc_factor: numero con unita', parentesi, funzione, o segno davanti
cc_factor:
    call cc_ws
    cmp rsi, r11
    jae cc_fail
    inc dword [calc_deep]
    cmp dword [calc_deep], 2000     ; annidamenti assurdi
    ja cc_fail
    mov cl, [rsi]
    cmp cl, '('
    je .par
    cmp cl, '+'
    je .plus
    cmp cl, '-'
    jne .nosign
    lea rdi, [rsi + 8]              ; -webkit-calc(
    cmp rdi, r11
    jae .neg
    cmp dword [rsi], '-web'
    jne .neg
    mov rsi, rdi
    jmp .func
.neg:
    inc rsi
    call cc_factor
    xorpd xmm2, xmm2
    subsd xmm2, xmm0
    movsd xmm0, xmm2
    xorpd xmm2, xmm2
    subsd xmm2, xmm1
    movsd xmm1, xmm2
    ret
.plus:
    inc rsi
.nosign:
    movzx ecx, byte [rsi]
    cmp ecx, '.'
    je cc_num
    sub ecx, '0'
    cmp ecx, 9
    jbe cc_num
.func:
    lea rdi, [rsi + 4]
    cmp rdi, r11
    jae cc_fail
    mov ecx, [rsi]
    or ecx, 0x20202020
    cmp ecx, 'calc'
    je .calc
    cmp ecx, 'clam'
    je .clamp
    cmp ecx, 'min('
    je .min
    cmp ecx, 'max('
    jne cc_fail
    mov edi, 1
    jmp .mm
.min:
    xor edi, edi
.mm:
    add rsi, 4
    push rdi
    call cc_expr
.ml:
    call cc_ws
    cmp rsi, r11
    jae .mbad
    mov cl, [rsi]
    inc rsi
    cmp cl, ')'
    je .md
    cmp cl, ','
    jne .mbad
    sub rsp, 24
    movsd [rsp], xmm0
    movsd [rsp + 8], xmm1
    mov [rsp + 16], eax
    call cc_expr
    movsd xmm4, [rsp]
    movsd xmm5, [rsp + 8]
    or eax, [rsp + 16]
    add rsp, 24
    mov edi, [rsp]
    call cc_pick
    jmp .ml
.md:
    pop rdi
    ret
.mbad:
    pop rdi
    jmp cc_fail
.clamp:                             ; clamp(min, val, max) = max(min, min(val, max))
    cmp byte [rsi + 4], 'p'
    jne cc_fail
    cmp byte [rsi + 5], '('
    jne cc_fail
    add rsi, 6
    sub rsp, 40
    call cc_expr
    movsd [rsp], xmm0
    movsd [rsp + 8], xmm1
    call .comma
    call cc_expr
    movsd [rsp + 16], xmm0
    movsd [rsp + 24], xmm1
    call .comma
    call cc_expr
    movsd xmm4, [rsp + 16]
    movsd xmm5, [rsp + 24]
    xor edi, edi
    call cc_pick
    movsd xmm4, [rsp]
    movsd xmm5, [rsp + 8]
    mov edi, 1
    call cc_pick
    add rsp, 40
    jmp .close
.comma:
    call cc_ws
    cmp rsi, r11
    jae cc_fail
    cmp byte [rsi], ','
    jne cc_fail
    inc rsi
    ret
.calc:
    cmp byte [rsi + 4], '('
    jne cc_fail
    add rsi, 4
.par:
    inc rsi
    call cc_expr
.close:
    call cc_ws
    cmp rsi, r11
    jae cc_fail
    cmp byte [rsi], ')'
    jne cc_fail
    inc rsi
    ret

; cc_pick: (xmm0, xmm1) e (xmm4, xmm5), edi = 0 il minore, 1 il maggiore -> xmm0, xmm1. Tiene eax.
cc_pick:
    cvtsi2sd xmm6, dword [view_w]
    divsd xmm6, [cf_100]
    movsd xmm2, xmm1
    mulsd xmm2, xmm6
    addsd xmm2, xmm0
    movsd xmm3, xmm5
    mulsd xmm3, xmm6
    addsd xmm3, xmm4
    comisd xmm3, xmm2               ; CF = il secondo e' minore
    jb .less
    test edi, edi
    jz .r
    jmp .take
.less:
    test edi, edi
    jnz .r
.take:
    movsd xmm0, xmm4
    movsd xmm1, xmm5
.r:
    ret

; cc_num: numero e unita'
cc_num:
    xorpd xmm0, xmm0
    xorpd xmm1, xmm1
.i:
    cmp rsi, r11
    jae .unit
    movzx ecx, byte [rsi]
    sub ecx, '0'
    cmp ecx, 9
    ja .dot
    mulsd xmm0, [cf_10]
    cvtsi2sd xmm2, ecx
    addsd xmm0, xmm2
    inc rsi
    jmp .i
.dot:
    cmp byte [rsi], '.'
    jne .unit
    inc rsi
    movsd xmm3, [cf_10]
.f:
    cmp rsi, r11
    jae .unit
    movzx ecx, byte [rsi]
    sub ecx, '0'
    cmp ecx, 9
    ja .unit
    cvtsi2sd xmm2, ecx
    divsd xmm2, xmm3
    addsd xmm0, xmm2
    mulsd xmm3, [cf_10]
    inc rsi
    jmp .f
.unit:
    mov eax, 1
    cmp rsi, r11
    jae .none
    cmp byte [rsi], '%'
    je .pct
    xor edi, edi                    ; l'unita' (fino a 4 lettere) in edi
    xor ecx, ecx
.u:
    cmp rsi, r11
    jae .ud
    movzx edx, byte [rsi]
    or edx, 0x20
    lea r8d, [rdx - 'a']
    cmp r8d, 25
    ja .ud
    shl edx, cl
    or edi, edx
    add ecx, 8
    inc rsi
    cmp ecx, 32
    jb .u
.ud:
    test edi, edi
    jz .none
    cmp edi, 'px'
    je .r
    cmp edi, 'rem'
    je .rem
    cmp edi, 'em'
    je .em
    cmp edi, 'vw'
    je .vw
    cmp edi, 'vh'
    je .vh
    cmp edi, 'dvh'
    je .vh
    cmp edi, 'svh'
    je .vh
    cmp edi, 'lvh'
    je .vh
    cmp edi, 'dvw'
    je .vw
    cmp edi, 'vmin'
    je .vmin
    cmp edi, 'vmax'
    je .vmax
    cmp edi, 'ch'
    je .ch
    cmp edi, 'ex'
    je .ch
    cmp edi, 'pt'
    je .pt
    cmp edi, 'in'
    je .in
    cmp edi, 'cm'
    je .cm
    cmp edi, 'mm'
    jne cc_fail
    divsd xmm0, [cf_10]
.cm:
    mulsd xmm0, [cf_cm]
    ret
.in:
    mulsd xmm0, [cf_in]
    ret
.pt:
    mulsd xmm0, [cf_pt]
    ret
.none:
    xor eax, eax
.r:
    ret
.pct:
    inc rsi
    movsd xmm1, xmm0
    xorpd xmm0, xmm0
    ret
.rem:
    mulsd xmm0, [cf_16]
    ret
.ch:
    mulsd xmm0, [cf_half]
.em:
    cvtsi2sd xmm2, r9d
    mulsd xmm0, xmm2
    ret
.vmin:
    mov ecx, [view_w]
    mov edx, [media_h]
    cmp ecx, edx
    cmovg ecx, edx
    jmp .v
.vmax:
    mov ecx, [view_w]
    mov edx, [media_h]
    cmp ecx, edx
    cmovl ecx, edx
    jmp .v
.vh:
    mov ecx, [media_h]
    jmp .v
.vw:
    mov ecx, [view_w]
.v:
    cvtsi2sd xmm2, ecx
    mulsd xmm0, xmm2
    divsd xmm0, [cf_100]
    ret
