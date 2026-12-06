; =============================================================================
;  gr_oper.inc - gracida: lettura degli operandi di un'istruzione.
;  Un operando e' un registro, un indirizzo [..], un immediato o seg:offset.
; =============================================================================

OP_TYPE     equ 0               ; OT_*
OP_SIZE     equ 1               ; dimensione esplicita in byte (0 = nessuna)
OP_FL       equ 2               ; OF_* (word)
OP_REG      equ 4               ; registro (word: classe << 8 | numero | flag)
OP_SEGOV    equ 6               ; prefisso di segmento dentro [..]
OP_EV       equ 8               ; valore (immediato o spiazzamento + registri)
OP_SEGV     equ 48              ; far: il segmento
OP_HREG     equ 56              ; suggerimento di NASM per la base (word)
OP_HTYPE    equ 58
OP_SIZEOF   equ 64

OT_NONE     equ 0
OT_REG      equ 1
OT_MEM      equ 2
OT_IMM      equ 3
OT_FAR      equ 4

OF_STRICT   equ 1
OF_SHORT    equ 2
OF_NEAR     equ 4
OF_FAR      equ 8
OF_REL      equ 16
OF_ABS      equ 32
OF_NOSPLIT  equ 64

MAXOPS      equ 4

section .bss
alignb 8
ops:        resb OP_SIZEOF * MAXOPS
nops:       resq 1

section .text

; parse_operands: dal token corrente fino a fine riga -> ops, nops
; CF = errore (gia' segnalato)
parse_operands:
    push rbx
    push r12
    mov qword [nops], 0
    lea rdi, [ops]
    mov ecx, OP_SIZEOF * MAXOPS / 8
    xor eax, eax
    rep stosq
    cmp qword [tok], T_EOL
    je .ok
    lea rbx, [ops]
.l: cmp qword [nops], MAXOPS
    jae .toomany
    mov rdi, rbx
    call parse_operand
    jc .err
    inc qword [nops]
    add rbx, OP_SIZEOF
    mov rax, [tok]
    cmp eax, T_EOL
    je .ok
    cmp eax, ','
    jne .junk
    call lex_next
    jmp .l
.ok:
    clc
    pop r12
    pop rbx
    ret
.toomany:
.junk:
    lea rdi, [e_operand]
    call asm_error
.err:
    stc
    pop r12
    pop rbx
    ret

; parse_operand(rdi = OP)
parse_operand:
    push rbx
    push r12
    mov rbx, rdi
    mov qword [ex_err], 0
    mov qword [hint_type], 0
.pre:                           ; parole davanti: dimensione, strict, short, near, far
    cmp qword [tok], T_ID
    jne .body
    mov rdi, [tk_p]
    mov rsi, [tk_n]
    call kw_lookup
    test rax, rax
    jz .body
    movzx ecx, byte [rax + KW_KIND]
    cmp ecx, K_SIZE
    je .size
    cmp ecx, K_SPECIAL
    jne .body
    movzx ecx, byte [rax + KW_P1]
    mov edx, OF_STRICT
    cmp ecx, SP_STRICT
    je .flag
    mov edx, OF_SHORT
    cmp ecx, SP_SHORT
    je .flag
    mov edx, OF_NEAR
    cmp ecx, SP_NEAR
    je .flag
    mov edx, OF_FAR
    cmp ecx, SP_FAR
    je .flag
    mov edx, OF_REL
    cmp ecx, SP_REL
    je .flag
    mov edx, OF_ABS
    cmp ecx, SP_ABS
    je .flag
    jmp .body
.flag:
    or [rbx + OP_FL], dx
    call lex_next
    jmp .pre
.size:
    mov cl, [rax + KW_P1]
    mov [rbx + OP_SIZE], cl
    call lex_next
    jmp .pre
.body:
    cmp qword [tok], '['
    je .mem
    lea rdi, [rbx + OP_EV]
    call expr
    cmp qword [ex_err], 0
    jne .experr
    cmp qword [tok], ':'
    je .far
    ; un registro da solo?
    cmp byte [rbx + OP_EV + EV_NR], 1
    jne .imm
    cmp dword [rbx + OP_EV + EV_M1], 1
    jne .imm
    cmp byte [rbx + OP_EV + EV_SEGK], 0
    jne .imm
    cmp qword [rbx + OP_EV + EV_VAL], 0
    jne .imm
    cmp byte [rbx + OP_EV + EV_H1], 0
    jne .imm
    mov byte [rbx + OP_TYPE], OT_REG
    mov ax, [rbx + OP_EV + EV_R1]
    mov [rbx + OP_REG], ax
    jmp .ok
.imm:
    cmp byte [rbx + OP_EV + EV_NR], 0
    jne .badreg
    mov byte [rbx + OP_TYPE], OT_IMM
    jmp .ok
.far:                           ; seg:offset
    mov rax, [rbx + OP_EV + EV_VAL]
    mov [rbx + OP_SEGV], rax
    call lex_next
    lea rdi, [rbx + OP_EV]
    call expr
    cmp qword [ex_err], 0
    jne .experr
    mov byte [rbx + OP_TYPE], OT_FAR
    jmp .ok

.mem:
    mov byte [rbx + OP_TYPE], OT_MEM
    call lex_next
.mpre:                          ; dentro [..]: rel, abs, nosplit, dimensione, seg:
    cmp qword [tok], T_ID
    jne .mexpr
    mov rdi, [tk_p]
    mov rsi, [tk_n]
    call kw_lookup
    test rax, rax
    jz .mexpr
    movzx ecx, byte [rax + KW_KIND]
    cmp ecx, K_SIZE
    je .msize
    cmp ecx, K_REG
    je .mseg
    cmp ecx, K_SPECIAL
    jne .mexpr
    movzx ecx, byte [rax + KW_P1]
    mov edx, OF_REL
    cmp ecx, SP_REL
    je .mflag
    mov edx, OF_ABS
    cmp ecx, SP_ABS
    je .mflag
    mov edx, OF_NOSPLIT
    cmp ecx, SP_NOSPLIT
    je .mflag
    jmp .mexpr
.mflag:
    or [rbx + OP_FL], dx
    call lex_next
    jmp .mpre
.msize:
    mov cl, [rax + KW_P1]
    mov [rbx + OP_SIZE], cl
    call lex_next
    jmp .mpre
.mseg:                          ; fs: e simili, solo se seguiti da ':'
    cmp byte [rax + KW_P3], RC_SREG
    jne .mexpr
    movzx r12d, byte [rax + KW_P2]
    call lex_skipsp
    cmp al, ':'
    jne .mexpr
    inc qword [lx_p]
    movzx eax, byte [segpfx + r12]
    mov [rbx + OP_SEGOV], al
    call lex_next
    jmp .mpre
.mexpr:
    lea rdi, [rbx + OP_EV]
    call expr
    cmp qword [ex_err], 0
    jne .experr
    mov rax, [hint_reg]
    mov [rbx + OP_HREG], ax
    mov rax, [hint_type]
    mov [rbx + OP_HTYPE], al
    cmp qword [tok], ']'
    jne .nobr
    call lex_next
.ok:
    clc
    pop r12
    pop rbx
    ret
.nobr:
    lea rdi, [e_bracket]
    jmp .e
.badreg:
    lea rdi, [e_regexpr]
    jmp .e
.experr:
    mov rdi, [ex_err]
.e: call asm_error
    stc
    pop r12
    pop rbx
    ret

section .rodata
segpfx:     db 0x26, 0x2e, 0x36, 0x3e, 0x64, 0x65
e_operand:  db "operando non valido", 0
e_bracket:  db "manca ]", 0
e_regexpr:  db "registro in un'espressione", 0
