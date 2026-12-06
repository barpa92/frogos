; =============================================================================
;  gr_expr.inc - gracida: espressioni con la precedenza di NASM.
;  Il risultato (EV) e' costante + al piu' un "segmento" (una sezione o un
;  simbolo esterno) + fino a due registri con moltiplicatore (per [base+indice*k]).
;  Si parte dal token corrente ([tok]) e si lascia il primo token non usato.
; =============================================================================

EV_VAL      equ 0
EV_SEG      equ 8               ; sezione o simbolo
EV_SEGK     equ 16              ; 0 nessuno, 1 sezione, 2 simbolo
EV_UNK      equ 17              ; 1 = contiene simboli non ancora definiti
EV_NR       equ 18              ; registri (0..2)
EV_R1       equ 20              ; registro (word: classe << 8 | numero e flag)
EV_R2       equ 22
EV_M1       equ 24              ; moltiplicatori (dword)
EV_M2       equ 28
EV_H1       equ 32              ; 1 = registro moltiplicato esplicitamente (non base)
EV_H2       equ 33
EV_HS       equ 34              ; 1 = ha un termine semplice (numero o simbolo), come in NASM
EV_SIZE     equ 40

; registri: classe nel byte alto
RC_R8       equ 1
RC_R16      equ 2
RC_R32      equ 3
RC_R64      equ 4
RC_SREG     equ 5
RC_CR       equ 6
RC_DR       equ 7
RC_XMM      equ 8
RC_YMM      equ 9
RC_ST       equ 10
RC_MMX      equ 11
RG_HIGH     equ 0x10            ; ah ch dh bh
RG_REX      equ 0x20            ; spl bpl sil dil: vogliono REX

section .bss
alignb 8
ex_err:     resq 1              ; messaggio d'errore della valutazione (0 = nessuno)
ex_noreg:   resq 1
here_off:   resq 1              ; $ (posizione all'inizio della riga)
hint_reg:   resq 1              ; NASM: il primo registro scritto diventa la base...
hint_type:  resq 1              ; 0 nessuno, 1 base, 2 non base, 3 "sommato" (si perde)

section .text

; ev_clear(rdi)
ev_clear:
    xor eax, eax
    mov [rdi], rax
    mov [rdi + 8], rax
    mov [rdi + 16], rax
    mov [rdi + 24], rax
    mov [rdi + 32], rax
    ret

; ev_simple(rdi) -> ZF=1 se e' una costante pura (niente segmento ne' registri)
ev_simple:
    cmp byte [rdi + EV_SEGK], 0
    jne .r
    cmp byte [rdi + EV_NR], 0
.r: ret

; expr(rdi = EV): valuta un'espressione completa
expr:
    push rbx
    mov rbx, rdi
    call ex_lor
    pop rbx
    ret

%macro BINLEVEL 2 ; nome, livello sotto
%1:
    push rbx
    push r12
    sub rsp, EV_SIZE + 8
    mov rbx, rdi
    call %2
.l:
    mov r12, [tok]
%endmacro

%macro BINNEXT 1 ; livello sotto: valuta il secondo operando e combina
    call lex_next
    mov rdi, rsp
    call %1
    mov rdi, rbx
    mov rsi, rsp
    mov edx, r12d
    call ev_binop
    jmp .l
%endmacro

%macro BINEND 0
.done:
    add rsp, EV_SIZE + 8
    pop r12
    pop rbx
    ret
%endmacro

BINLEVEL ex_lor, ex_lxor
    cmp r12d, T_LOR
    jne .done
    BINNEXT ex_lxor
BINEND

BINLEVEL ex_lxor, ex_land
    cmp r12d, T_LXOR
    jne .done
    BINNEXT ex_land
BINEND

BINLEVEL ex_land, ex_cmp
    cmp r12d, T_LAND
    jne .done
    BINNEXT ex_cmp
BINEND

BINLEVEL ex_cmp, ex_or
    cmp r12d, '<'
    je .go
    cmp r12d, '>'
    je .go
    cmp r12d, T_EQ
    jb .done
    cmp r12d, T_GE
    jbe .go
    cmp r12d, T_CMP3
    jne .done
.go:
    BINNEXT ex_or
BINEND

BINLEVEL ex_or, ex_xor
    cmp r12d, '|'
    jne .done
    BINNEXT ex_xor
BINEND

BINLEVEL ex_xor, ex_and
    cmp r12d, '^'
    jne .done
    BINNEXT ex_and
BINEND

BINLEVEL ex_and, ex_shift
    cmp r12d, '&'
    jne .done
    BINNEXT ex_shift
BINEND

BINLEVEL ex_shift, ex_add
    cmp r12d, T_SHL
    je .go
    cmp r12d, T_SHR
    je .go
    cmp r12d, T_SAR
    jne .done
.go:
    BINNEXT ex_add
BINEND

BINLEVEL ex_add, ex_mul
    cmp r12d, '+'
    je .go
    cmp r12d, '-'
    jne .done
.go:
    BINNEXT ex_mul
BINEND

BINLEVEL ex_mul, ex_unary
    cmp r12d, '*'
    je .go
    cmp r12d, '/'
    je .go
    cmp r12d, '%'
    je .go
    cmp r12d, T_SDIV
    je .go
    cmp r12d, T_SMOD
    jne .done
.go:
    BINNEXT ex_unary
BINEND

; ex_unary(rdi = EV)
ex_unary:
    push rbx
    mov rbx, rdi
    mov rax, [tok]
    cmp eax, '-'
    je .neg
    cmp eax, '+'
    je .plus
    cmp eax, '~'
    je .not
    cmp eax, '!'
    je .lnot
    call ex_prim
    pop rbx
    ret
.plus:
    call lex_next
    mov rdi, rbx
    call ex_unary
    pop rbx
    ret
.neg:
    call lex_next
    mov rdi, rbx
    call ex_unary
    mov rdi, rbx
    call ev_simple
    jne .negx
    neg qword [rbx + EV_VAL]
    pop rbx
    ret
.negx:                          ; -registro o -simbolo: moltiplica per -1
    cmp byte [rbx + EV_SEGK], 0
    jne .bad
    neg qword [rbx + EV_VAL]
    neg dword [rbx + EV_M1]
    neg dword [rbx + EV_M2]
    pop rbx
    ret
.not:
    call lex_next
    mov rdi, rbx
    call ex_unary
    mov rdi, rbx
    call ev_simple
    jne .bad
    not qword [rbx + EV_VAL]
    pop rbx
    ret
.lnot:
    call lex_next
    mov rdi, rbx
    call ex_unary
    mov rdi, rbx
    call ev_simple
    jne .bad
    xor eax, eax
    cmp qword [rbx + EV_VAL], 0
    sete al
    mov [rbx + EV_VAL], rax
    pop rbx
    ret
.bad:
    lea rax, [e_notsimple]
    mov [ex_err], rax
    pop rbx
    ret

; ex_prim(rdi = EV): numero, simbolo, registro, $, $$, (espressione), stringa
ex_prim:
    push rbx
    push r12
    mov rbx, rdi
    call ev_clear
    mov rax, [tok]
    cmp eax, T_NUM
    je .num
    cmp eax, T_STR
    je .num
    cmp eax, T_ID
    je .id
    cmp eax, '('
    je .paren
    cmp eax, T_HERE
    je .here
    cmp eax, T_BASE
    je .base
    lea rax, [e_expr]
    mov [ex_err], rax
    jmp .out
.num:
    mov byte [rbx + EV_HS], 1
    mov rax, [tk_v]
    mov [rbx + EV_VAL], rax
    call lex_next
    jmp .out
.paren:
    call lex_next
    mov rdi, rbx
    call expr
    cmp qword [tok], ')'
    jne .noparen
    call lex_next
    jmp .out
.noparen:
    lea rax, [e_paren]
    mov [ex_err], rax
    jmp .out
.here:
    mov byte [rbx + EV_HS], 1
    mov rax, [here_off]
    mov [rbx + EV_VAL], rax
.hsec:
    mov rax, [cur_sect]
    test rax, rax
    jz .habs
    mov [rbx + EV_SEG], rax
    mov byte [rbx + EV_SEGK], 1
.habs:
    call lex_next
    jmp .out
.base:
    mov byte [rbx + EV_HS], 1
    mov qword [rbx + EV_VAL], 0
    mov rax, [cur_sect]
    test rax, rax
    jnz .hsec
    mov rax, [abs_base]
    mov [rbx + EV_VAL], rax
    call lex_next
    jmp .out
.id:
    mov rdi, [tk_p]
    mov rsi, [tk_n]
    cmp byte [rdi], '$'         ; $nome: sempre un simbolo
    je .sym1
    call kw_lookup
    test rax, rax
    jz .sym
    cmp byte [rax + KW_KIND], K_REG
    je .reg
    cmp byte [rax + KW_KIND], K_SPECIAL
    jne .sym
    cmp byte [rax + KW_P1], SP_SEG
    jne .sym
    lea rax, [e_segwrt]            ; seg/wrt: non gestiti
    mov [ex_err], rax
    jmp .out
.reg:
    movzx eax, word [rax + KW_P2]
    mov [rbx + EV_R1], ax
    cmp qword [hint_type], 0
    jne .reg2
    mov qword [hint_type], 1
    mov [hint_reg], rax
.reg2:
    mov dword [rbx + EV_M1], 1
    mov byte [rbx + EV_NR], 1
    call lex_next
    jmp .out
.sym:
    mov rdi, [tk_p]
    mov rsi, [tk_n]
    jmp .sym2
.sym1:
    inc rdi
    dec rsi
.sym2:
    mov byte [rbx + EV_HS], 1
    call sym_fullname
    call sym_get
    mov r12, rax
    or byte [r12 + SY_FLAGS], SF_USED
    call lex_next
    movzx eax, byte [r12 + SY_KIND]
    cmp eax, SK_DEF
    je .def
    cmp eax, SK_UNDEF
    je .undef
    ; extern o common: il segmento e' il simbolo stesso
    mov [rbx + EV_SEG], r12
    mov byte [rbx + EV_SEGK], 2
    jmp .out
.def:
    mov rax, [r12 + SY_VAL]
    mov [rbx + EV_VAL], rax
    mov rax, [r12 + SY_SECT]
    test rax, rax
    jz .out
    mov [rbx + EV_SEG], rax
    mov byte [rbx + EV_SEGK], 1
    ; definito in una passata precedente ma non ancora in questa: in avanti
    jmp .out
.undef:
    mov byte [rbx + EV_UNK], 1
    cmp qword [pass], 1
    je .out
    mov rsi, r12
    lea rdi, [e_undef]
    call asm_error_sym
.out:
    pop r12
    pop rbx
    ret

; ev_binop(rdi = a (risultato), rsi = b, edx = operatore)
ev_binop:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    mov al, [r12 + EV_UNK]
    or [rbx + EV_UNK], al
    cmp r13d, '+'
    je .add
    cmp r13d, '-'
    je .sub
    cmp r13d, '*'
    je .mul
    ; tutti gli altri: costanti pure
    mov rdi, rbx
    call ev_simple
    jne .bad
    mov rdi, r12
    call ev_simple
    jne .bad
    mov rax, [rbx + EV_VAL]
    mov rcx, [r12 + EV_VAL]
    cmp r13d, '/'
    je .div
    cmp r13d, '%'
    je .mod
    cmp r13d, T_SDIV
    je .sdiv
    cmp r13d, T_SMOD
    je .smod
    cmp r13d, T_SHL
    je .shl
    cmp r13d, T_SHR
    je .shr
    cmp r13d, T_SAR
    je .sar
    cmp r13d, '&'
    je .and
    cmp r13d, '|'
    je .or
    cmp r13d, '^'
    je .xor
    xor edx, edx
    cmp r13d, T_EQ
    je .eq
    cmp r13d, T_NE
    je .ne
    cmp r13d, '<'
    je .lt
    cmp r13d, '>'
    je .gt
    cmp r13d, T_LE
    je .le
    cmp r13d, T_GE
    je .ge
    cmp r13d, T_CMP3
    je .c3
    ; logici
    test rax, rax
    setnz al
    test rcx, rcx
    setnz cl
    cmp r13d, T_LAND
    je .land
    cmp r13d, T_LOR
    je .lor
    xor al, cl
    jmp .bool
.land:
    and al, cl
    jmp .bool
.lor:
    or al, cl
.bool:
    movzx eax, al
    jmp .put
.eq: cmp rax, rcx
    sete dl
    jmp .cmpr
.ne: cmp rax, rcx
    setne dl
    jmp .cmpr
.lt: cmp rax, rcx
    setl dl
    jmp .cmpr
.gt: cmp rax, rcx
    setg dl
    jmp .cmpr
.le: cmp rax, rcx
    setle dl
    jmp .cmpr
.ge: cmp rax, rcx
    setge dl
    jmp .cmpr
.c3: cmp rax, rcx
    setg dl
    mov r8, -1
    cmovl rdx, r8
    mov rax, rdx
    jmp .put
.cmpr:
    movzx eax, dl
    jmp .put
.div:
    test rcx, rcx
    jz .div0
    xor edx, edx
    div rcx
    jmp .put
.mod:
    test rcx, rcx
    jz .div0
    xor edx, edx
    div rcx
    mov rax, rdx
    jmp .put
.sdiv:
    test rcx, rcx
    jz .div0
    cqo
    idiv rcx
    jmp .put
.smod:
    test rcx, rcx
    jz .div0
    cqo
    idiv rcx
    mov rax, rdx
    jmp .put
.div0:
    xor eax, eax
    cmp byte [rbx + EV_UNK], 0
    jne .put
    lea rax, [e_div0]
    mov [ex_err], rax
    xor eax, eax
    jmp .put
.shl:
    cmp rcx, 63
    ja .zero
    shl rax, cl
    jmp .put
.shr:
    cmp rcx, 63
    ja .zero
    shr rax, cl
    jmp .put
.sar:
    cmp rcx, 63
    jbe .sar1
    mov ecx, 63
.sar1:
    sar rax, cl
    jmp .put
.zero:
    xor eax, eax
    jmp .put
.and: and rax, rcx
    jmp .put
.or: or rax, rcx
    jmp .put
.xor: xor rax, rcx
.put:
    mov [rbx + EV_VAL], rax
    jmp .out

.add:
    mov rax, [r12 + EV_VAL]
    add [rbx + EV_VAL], rax
    call .summed
    movzx eax, byte [r12 + EV_SEGK]
    test eax, eax
    jz .addr
    cmp byte [rbx + EV_SEGK], 0
    jne .bad
    mov [rbx + EV_SEGK], al
    mov rax, [r12 + EV_SEG]
    mov [rbx + EV_SEG], rax
.addr:
    mov rdi, rbx
    mov rsi, r12
    call ev_addregs
    jmp .out

.sub:
    mov rax, [r12 + EV_VAL]
    sub [rbx + EV_VAL], rax
    call .summed
    cmp byte [r12 + EV_NR], 0
    jne .bad
    movzx eax, byte [r12 + EV_SEGK]
    test eax, eax
    jz .out
    cmp [rbx + EV_SEGK], al     ; a - b con b nella stessa sezione: costante
    jne .bad
    mov rax, [r12 + EV_SEG]
    cmp [rbx + EV_SEG], rax
    jne .bad
    mov byte [rbx + EV_SEGK], 0
    mov qword [rbx + EV_SEG], 0
    jmp .out

.mul:                           ; uno dei due deve essere una costante pura
    mov rdi, r12
    call ev_simple
    je .mulb
    mov rdi, rbx                ; a costante, b no: scambia
    call ev_simple
    jne .bad
    sub rsp, EV_SIZE
    mov rsi, r12
    mov rdi, rsp
    mov edx, EV_SIZE
    call memcpy
    mov rax, [rbx + EV_VAL]
    mov rdi, rbx
    mov rsi, rsp
    mov edx, EV_SIZE
    push rax
    call memcpy
    pop rax
    add rsp, EV_SIZE
    mov rcx, rax
    jmp .mulc
.mulb:
    mov rcx, [r12 + EV_VAL]
.mulc:                          ; rbx * rcx (costante)
    cmp byte [rbx + EV_SEGK], 0
    je .mul2
    cmp rcx, 1
    jne .bad
.mul2:
    mov rax, [rbx + EV_VAL]
    imul rax, rcx
    mov [rbx + EV_VAL], rax
    cmp byte [rbx + EV_NR], 0
    je .out
    cmp qword [hint_type], 1    ; il registro suggerito moltiplicato: non e' base
    jne .mul3
    mov rax, [hint_reg]
    cmp [rbx + EV_R1], ax
    je .mul4
    cmp byte [rbx + EV_NR], 2
    jne .mul3
    cmp [rbx + EV_R2], ax
    jne .mul3
.mul4:
    mov qword [hint_type], 2
.mul3:
    mov eax, [rbx + EV_M1]
    imul eax, ecx
    mov [rbx + EV_M1], eax
    mov eax, [rbx + EV_M2]
    imul eax, ecx
    mov [rbx + EV_M2], eax
    mov byte [rbx + EV_H1], 1
    mov byte [rbx + EV_H2], 1
    jmp .out

.bad:
    lea rax, [e_notsimple]
    mov [ex_err], rax
.out:
    pop r13
    pop r12
    pop rbx
    ret
.summed:                        ; due termini semplici sommati (non zero): NASM perde il suggerimento
    mov al, [r12 + EV_HS]
    test al, al
    jz .sm2
    cmp byte [rbx + EV_HS], 0
    je .sm1
    cmp qword [rbx + EV_VAL], 0
    je .sm0
    mov qword [hint_type], 3
    ret
.sm0: mov byte [rbx + EV_HS], 0
    ret
.sm1: mov [rbx + EV_HS], al
.sm2: ret

; ev_addregs(rdi = a, rsi = b): somma i registri di b in a
ev_addregs:
    movzx ecx, byte [rsi + EV_NR]
    test ecx, ecx
    jz .r
    xor r8d, r8d                ; indice in b
.l: movzx eax, word [rsi + EV_R1 + r8 * 2]
    mov r9d, [rsi + EV_M1 + r8 * 4]
    movzx r10d, byte [rsi + EV_H1 + r8]
    ; c'e' gia' in a?
    movzx edx, byte [rdi + EV_NR]
    xor r11d, r11d
.f: cmp r11d, edx
    jae .new
    cmp [rdi + EV_R1 + r11 * 2], ax
    je .same
    inc r11d
    jmp .f
.same:
    add [rdi + EV_M1 + r11 * 4], r9d
    jz .same0
    mov qword [hint_type], 3
.same0:
    or [rdi + EV_H1 + r11], r10b
    jmp .n
.new:
    cmp edx, 2
    jae .bad
    mov [rdi + EV_R1 + rdx * 2], ax
    mov [rdi + EV_M1 + rdx * 4], r9d
    mov [rdi + EV_H1 + rdx], r10b
    inc byte [rdi + EV_NR]
.n: inc r8d
    cmp r8d, ecx
    jb .l
.r: ret
.bad:
    lea rax, [e_toomanyregs]
    mov [ex_err], rax
    ret

section .rodata
e_notsimple:    db "espressione non semplice (rilocazione impossibile)", 0
e_expr:         db "espressione attesa", 0
e_paren:        db "manca )", 0
e_segwrt:        db "seg e wrt non sono gestiti", 0
e_undef:        db "simbolo non definito", 0
e_div0:         db "divisione per zero", 0
e_toomanyregs:  db "troppi registri nell'indirizzo", 0
