; =============================================================================
;  gr_asm.inc - gracida: una riga gia' passata dal preprocessore.
;  [etichetta[:]] [times n] [prefissi] istruzione|dato|direttiva operandi
; =============================================================================

section .bss
alignb 8
lab_p:      resq 1
lab_n:      resq 1
stmt_p:     resq 1              ; dove inizia l'istruzione (per times)
times_n:    resq 1
dsize:      resq 1              ; db/dw/dd...: dimensione dell'elemento
ev_d:       resb EV_SIZE
incb_cache: resq 3              ; incbin: [nome, len, dati, lunghezza]... BUF
fltbuf:     resb 16
dirbuf:     resb 256

section .text

; asm_line(rdi = testo, rsi = lunghezza)
asm_line:
    push rbx
    push r12
    push r13
    lea rsi, [rdi + rsi]
    call lex_set
    call lex_next
    call cur_off
    mov [here_off], rax
    cmp qword [tok], T_EOL
    je .out
    cmp qword [tok], '['
    je .bracket
    cmp qword [tok], T_ID
    jne .stmt
    ; etichetta?
    mov rdi, [tk_p]
    mov rsi, [tk_n]
    cmp byte [rdi], '$'
    je .label
    call lex_skipsp
    cmp al, ':'
    je .label
    mov rdi, [tk_p]
    mov rsi, [tk_n]
    call kw_lookup
    test rax, rax
    jz .label
    cmp byte [rax + KW_KIND], K_REG
    je .label
    cmp byte [rax + KW_KIND], K_SPECIAL
    je .label
    cmp byte [rax + KW_KIND], K_SIZE
    je .label
    jmp .stmt
.label:
    mov rdi, [tk_p]
    mov rsi, [tk_n]
    cmp byte [rdi], '$'
    jne .l1
    inc rdi
    dec rsi
.l1:
    mov [lab_p], rdi
    mov [lab_n], rsi
    call lex_next
    cmp qword [tok], ':'
    jne .l2
    call lex_next
.l2:
    ; label equ ...
    cmp qword [tok], T_ID
    jne .deflab
    mov rdi, [tk_p]
    mov rsi, [tk_n]
    call kw_lookup
    test rax, rax
    jz .deflab
    cmp byte [rax + KW_KIND], K_DATA
    jne .deflab
    cmp byte [rax + KW_P1], D_EQU
    jne .deflab
    call lex_next
    call do_equ
    jmp .out
.deflab:
    mov rdi, [lab_p]
    mov rsi, [lab_n]
    call set_label
.stmt:
    call asm_stmt
    jmp .out
.bracket:                       ; [section .x], [bits 32]...: direttive primitive
    call lex_next
    cmp qword [tok], T_ID
    jne .bad
    mov rdi, [tk_p]
    mov rsi, [tk_n]
    call kw_lookup
    test rax, rax
    jz .bad
    cmp byte [rax + KW_KIND], K_DIR
    jne .bad
    mov rbx, rax
    ; toglie la ] finale
    mov rdi, [lx_e]
.br: cmp rdi, [lx_p]
    jbe .bad
    dec rdi
    cmp byte [rdi], ']'
    jne .br
    mov [lx_e], rdi
    call lex_next
    call do_directive
    jmp .out
.bad:
    lea rdi, [e_syntax]
    call asm_error
.out:
    pop r13
    pop r12
    pop rbx
    ret

; asm_stmt: dal token corrente (dopo l'eventuale etichetta)
asm_stmt:
    push rbx
    push r12
    mov byte [pf_lock], 0
    mov byte [pf_rep], 0
    mov byte [pf_seg], 0
    mov byte [pf_osz], 0
    mov byte [pf_asz], 0
.again:
    cmp qword [tok], T_EOL
    je .pfx_only
    cmp qword [tok], T_ID
    jne .bad
    mov rdi, [tk_p]
    mov rsi, [tk_n]
    call kw_lookup
    test rax, rax
    jz .bad
    mov rbx, rax
    movzx eax, byte [rbx + KW_KIND]
    cmp eax, K_INSN
    je .insn
    cmp eax, K_PREFIX
    je .prefix
    cmp eax, K_DATA
    je .data
    cmp eax, K_DIR
    je .dir
    cmp eax, K_REG
    je .segpfx
    jmp .bad
.segpfx:                        ; fs mov ... : prefisso di segmento
    cmp byte [rbx + KW_P3], RC_SREG
    jne .bad
    movzx eax, byte [rbx + KW_P2]
    mov al, [segpfx + rax]
    mov [pf_seg], al
    call lex_next
    jmp .again
.prefix:
    movzx eax, byte [rbx + KW_P1]
    cmp eax, PF_LOCK
    jne .p1
    mov byte [pf_lock], 1
    jmp .pn
.p1: cmp eax, PF_REP
    jne .p2
    mov byte [pf_rep], 0xf3
    jmp .pn
.p2: cmp eax, PF_REPNE
    jne .p3
    mov byte [pf_rep], 0xf2
    jmp .pn
.p3: cmp eax, PF_O16
    jne .p4
    mov byte [pf_osz], 16
    jmp .pn
.p4: cmp eax, PF_O32
    jne .p5
    mov byte [pf_osz], 32
    jmp .pn
.p5: cmp eax, PF_O64
    jne .p6
    mov byte [pf_osz], 64
    jmp .pn
.p6: cmp eax, PF_A32
    jne .p7
    cmp qword [bits_], 32
    je .pn
    mov byte [pf_asz], 1
    jmp .pn
.p7: cmp eax, PF_A16
    jne .pn
    cmp qword [bits_], 16
    je .pn
    mov byte [pf_asz], 1
.pn:
    call lex_next
    jmp .again
.pfx_only:                      ; solo prefissi (rep da solo): i byte e basta
    mov al, [pf_rep]
    or al, [pf_lock]
    or al, [pf_seg]
    jz .out
    call e_reset
    jmp .emit
.insn:
    mov [insn_kw], rbx
    call lex_next
    call parse_operands
    jc .out
    call encode
    jmp .out
.emit:
    call e_emit
    jmp .out
.data:
    movzx eax, byte [rbx + KW_P1]
    cmp eax, D_DB
    je .db
    cmp eax, D_RES
    je .res
    cmp eax, D_TIMES
    je .times
    cmp eax, D_INCBIN
    je .incbin
    lea rdi, [e_equ]            ; equ senza etichetta
    call asm_error
    jmp .out
.db:
    movzx eax, byte [rbx + KW_P2]
    mov [dsize], rax
    call lex_next
    call do_db
    jmp .out
.res:
    movzx eax, byte [rbx + KW_P2]
    mov [dsize], rax
    call lex_next
    lea rdi, [ev_d]
    call expr
    call chk_simple
    jc .out
    mov rdi, [ev_d + EV_VAL]
    imul rdi, [dsize]
    test rdi, rdi
    js .out
    call e_out_zeros
    jmp .out
.times:
    call lex_next
    lea rdi, [ev_d]
    call expr
    call chk_simple
    jc .out
    mov rax, [ev_d + EV_VAL]
    test rax, rax
    jns .t1
    xor eax, eax
.t1:
    mov [times_n], rax
    mov rax, [tk_p]
    mov [stmt_p], rax
    mov r12, [lx_e]
.tl:
    cmp qword [times_n], 0
    je .out
    dec qword [times_n]
    mov rdi, [stmt_p]
    mov rsi, r12
    call lex_set
    call lex_next
    call cur_off
    mov [here_off], rax
    push qword [times_n]
    push qword [stmt_p]
    call asm_stmt
    pop qword [stmt_p]
    pop qword [times_n]
    jmp .tl
.incbin:
    call lex_next
    call do_incbin
    jmp .out
.dir:
    call lex_next
    call do_directive
    jmp .out
.bad:
    lea rdi, [e_insn]
    call asm_error
.out:
    pop r12
    pop rbx
    ret

; chk_simple: ev_d dev'essere una costante (CF = errore, segnalato)
chk_simple:
    cmp qword [ex_err], 0
    jne .err
    lea rdi, [ev_d]
    call ev_simple
    jne .ns
    clc
    ret
.ns:
    lea rdi, [e_notconst]
    call asm_error
    stc
    ret
.err:
    mov rdi, [ex_err]
    call asm_error
    stc
    ret

; do_equ: [lab_p] equ espressione
do_equ:
    mov qword [ex_err], 0
    lea rdi, [ev_d]
    call expr
    cmp qword [ex_err], 0
    jne .err
    cmp byte [ev_d + EV_NR], 0
    jne .bad
    cmp byte [ev_d + EV_SEGK], 2
    je .bad
    cmp byte [ev_d + EV_UNK], 0
    je .ok
    cmp qword [pass], 1
    je .r                       ; ancora ignoto: si definisce alla prossima passata
.ok:
    mov rdi, [lab_p]
    mov rsi, [lab_n]
    call sym_fullname
    call sym_get
    mov rdi, rax
    mov rsi, [ev_d + EV_SEG]
    mov rdx, [ev_d + EV_VAL]
    jmp sym_define
.err:
    mov rdi, [ex_err]
    jmp asm_error
.bad:
    lea rdi, [e_notconst]
    jmp asm_error
.r: ret

; do_db: elementi di db/dw/dd/dq/dt separati da virgole
do_db:
    push rbx
    push r12
.item:
    mov qword [ex_err], 0
    call cur_off
    mov [here_off], rax
    mov rax, [tok]
    cmp eax, T_EOL
    je .out
    cmp eax, T_STR
    je .str
    cmp eax, T_FLT
    je .flt
    cmp eax, '?'
    je .undef
    cmp eax, '-'
    je .sign
    cmp eax, '+'
    je .sign
.expr:
    lea rdi, [ev_d]
    call expr
    cmp qword [ex_err], 0
    jne .err
    cmp byte [ev_d + EV_NR], 0
    jne .bad
    mov rbx, [dsize]
    cmp ebx, 8
    ja .bad
    cmp byte [ev_d + EV_SEGK], 0
    je .put
    ; rilocazione
    call cur_off
    mov rdi, rax
    mov esi, R_64
    cmp ebx, 8
    je .r1
    mov esi, R_32
    cmp ebx, 4
    je .r1
    mov esi, R_16
    cmp ebx, 2
    je .r1
    mov esi, R_8
.r1:
    lea rdx, [ev_d]
    mov rcx, [ev_d + EV_VAL]
    call e_reloc
    mov qword [ev_d + EV_VAL], 0
.put:
    lea rdi, [ev_d + EV_VAL]
    mov rsi, rbx
    call e_out_bytes
    jmp .next
.sign:                          ; -1.5: segno davanti a un numero in virgola mobile
    mov r12, [lx_p]
    push qword [tok]
    push qword [tk_p]
    push qword [tk_n]
    call lex_next
    cmp qword [tok], T_FLT
    je .sflt
    pop qword [tk_n]
    pop qword [tk_p]
    pop qword [tok]
    mov [lx_p], r12
    jmp .expr
.sflt:
    add rsp, 16
    pop rax
    mov ebx, 0
    cmp eax, '-'
    sete bl
    jmp .flt2
.flt:
    xor ebx, ebx
.flt2:
    mov rdi, [tk_p]
    mov rsi, [tk_n]
    mov edx, [dsize]
    mov ecx, ebx
    lea r8, [fltbuf]
    call float_conv
    jc .fbad
    lea rdi, [fltbuf]
    mov rsi, [dsize]
    call e_out_bytes
    call lex_next
    jmp .next
.fbad:
    lea rdi, [e_float]
    call asm_error
    call lex_next
    jmp .next
.str:                           ; una stringa da sola: i suoi byte, completati a multipli dell'elemento
    mov r12, [lx_p]
    call lex_skipsp
    test al, al
    jz .str2
    cmp al, ','
    jne .strexpr
.str2:
    mov rdi, [tk_s]
    mov rsi, [tk_sn]
    mov rbx, rsi
    call e_out_bytes
    mov rax, rbx
    xor edx, edx
    div qword [dsize]
    test rdx, rdx
    jz .str3
    mov rdi, [dsize]
    sub rdi, rdx
    call e_out_zeros
.str3:
    test rbx, rbx               ; '' in dw: un elemento vuoto vale zero byte
    call lex_next
    jmp .next
.strexpr:
    mov [lx_p], r12
    jmp .expr
.undef:
    mov rdi, [dsize]
    call e_out_zeros
    call lex_next
.next:
    cmp qword [tok], ','
    jne .end
    call lex_next
    jmp .item
.end:
    cmp qword [tok], T_EOL
    je .out
.bad:
    lea rdi, [e_dataitem]
    call asm_error
    jmp .out
.err:
    mov rdi, [ex_err]
    call asm_error
.out:
    pop r12
    pop rbx
    ret

; do_incbin: "file"[, salto[, lunghezza]]
do_incbin:
    push rbx
    push r12
    push r13
    cmp qword [tok], T_STR
    jne .bad
    ; nome C in dirbuf
    mov rsi, [tk_s]
    mov rdx, [tk_sn]
    cmp rdx, 250
    ja .bad
    lea rdi, [dirbuf]
    push rdx
    call memcpy
    pop rdx
    mov byte [dirbuf + rdx], 0
    lea rdi, [dirbuf]
    call incbin_load
    test rax, rax
    js .nofile
    mov r12, rax                ; dati
    mov r13, rdx                ; lunghezza
    call lex_next
    cmp qword [tok], ','
    jne .go
    call lex_next
    lea rdi, [ev_d]
    call expr
    call chk_simple
    jc .out
    mov rax, [ev_d + EV_VAL]
    cmp rax, r13
    jbe .s1
    mov rax, r13
.s1: add r12, rax
    sub r13, rax
    cmp qword [tok], ','
    jne .go
    call lex_next
    lea rdi, [ev_d]
    call expr
    call chk_simple
    jc .out
    mov rax, [ev_d + EV_VAL]
    cmp rax, r13
    jae .go
    mov r13, rax
.go:
    mov rdi, r12
    mov rsi, r13
    call e_out_bytes
    jmp .out
.nofile:
    lea rdi, [e_incbin]
    call asm_error
    jmp .out
.bad:
    lea rdi, [e_syntax]
    call asm_error
.out:
    pop r13
    pop r12
    pop rbx
    ret

; incbin_load(rdi = nome C) -> rax = dati, rdx = lunghezza (letti una volta sola)
incbin_load:
    push rbx
    push r12
    mov r12, rdi
    mov rbx, [incb_cache + BUF_PTR]
.l: mov rax, [incb_cache + BUF_PTR]
    add rax, [incb_cache + BUF_LEN]
    cmp rbx, rax
    jae .load
    mov rdi, [rbx]
    mov rsi, r12
    call cstr_eq
    je .hit
    add rbx, 24
    jmp .l
.hit:
    mov rax, [rbx + 8]
    mov rdx, [rbx + 16]
    jmp .out
.load:
    mov rdi, r12
    call find_include
    test rax, rax
    js .out
    push rax
    push rdx
    mov rdi, r12
    call strlen
    lea rdi, [rax + 1]
    push rdi
    call alloc
    pop rdx
    mov rdi, rax
    mov rsi, r12
    push rax
    call memcpy
    lea rdi, [incb_cache]
    mov esi, 24
    call buf_need
    pop qword [rax]
    pop qword [rax + 16]
    pop qword [rax + 8]
    add qword [incb_cache + BUF_LEN], 24
    mov rdx, [rax + 16]
    mov rax, [rax + 8]
.out:
    pop r12
    pop rbx
    ret

; ---------------------------------------------------------------------------
;  direttive (rbx = parola chiave, token corrente = primo argomento)
do_directive:
    push rbx
    push r12
    push r13
    movzx eax, byte [rbx + KW_P1]
    cmp eax, DR_SECTION
    je .section
    cmp eax, DR_BITS
    je .bits
    cmp eax, DR_USE
    je .use
    cmp eax, DR_GLOBAL
    je .global
    cmp eax, DR_EXTERN
    je .extern
    cmp eax, DR_DEFAULT
    je .default
    cmp eax, DR_ALIGN
    je .align
    cmp eax, DR_ALIGNB
    je .align
    cmp eax, DR_SECTALIGN
    je .sectalign
    cmp eax, DR_COMMON
    je .common
    cmp eax, DR_ABSOLUTE
    je .absolute
    cmp eax, DR_ORG
    je .org
    jmp .out                    ; cpu, static, warning...: niente

.bits:
    lea rdi, [ev_d]
    call expr
    call chk_simple
    jc .out
    mov rax, [ev_d + EV_VAL]
    jmp .setbits
.use:
    movzx eax, byte [rbx + KW_P2]
.setbits:
    cmp eax, 16
    je .bok
    cmp eax, 32
    je .bok
    cmp eax, 64
    jne .bad
.bok:
    mov [bits_], rax
    jmp .out

.default:
    cmp qword [tok], T_ID
    jne .bad
    mov rdi, [tk_p]
    mov rsi, [tk_n]
    call kw_lookup
    test rax, rax
    jz .bad
    cmp byte [rax + KW_P1], SP_REL
    jne .def2
    mov qword [def_rel], 1
    jmp .out
.def2:
    cmp byte [rax + KW_P1], SP_ABS
    jne .out                    ; default bnd/nobnd...: niente
    mov qword [def_rel], 0
    jmp .out

.section:
    ; il nome: caratteri fino a uno spazio (dal token gia' letto)
    mov rax, [tk_p]
    mov [lx_p], rax
    call .word
    jc .bad
    mov rdi, r12
    mov rsi, r13
    call sect_find
    test rax, rax
    jnz .sold
    mov rdi, r12
    mov rsi, r13
    call sect_new
    mov rbx, rax
    ; attributi
.sattr:
    call .word
    jc .snew
    ; align=N
    cmp r13, 6
    jbe .sa1
    mov rdi, r12
    lea rsi, [s_align]
    mov edx, 6
    call streq_ci
    jne .sa1
    lea rdi, [r12 + 6]
    lea rsi, [r12 + r13]
    mov edx, 10
    call parse_num_any
    jc .bad
    mov [rbx + SE_ALIGN], rax
    jmp .sattr
.sa1:
    lea r8, [sect_attrs]
.sa2:
    movzx ecx, byte [r8]
    test ecx, ecx
    jz .sattr                   ; sconosciuto: ignorato
    cmp rcx, r13
    jne .sa3
    push r8
    lea rdi, [r8 + 1]
    mov rsi, r12
    mov rdx, r13
    call streq_ci
    pop r8
    jne .sa3
    movzx ecx, byte [r8]
    movzx eax, byte [r8 + rcx + 1]
    movzx edx, word [r8 + rcx + 2]
    cmp eax, 1
    je .sa_type
    cmp eax, 2
    je .sa_set
    not edx                     ; 3: toglie il flag
    and [rbx + SE_FLAGS], edx
    jmp .sattr
.sa_set:
    or [rbx + SE_FLAGS], edx
    jmp .sattr
.sa_type:
    mov [rbx + SE_TYPE], edx
    jmp .sattr
.sa3:
    movzx ecx, byte [r8]
    lea r8, [r8 + rcx + 4]
    jmp .sa2
.snew:
    mov rax, rbx
    jmp .sset
.sold:
    ; la .text implicita (mai usata) dichiarata ora: va in fondo all'elenco
    cmp qword [rax + SE_IMPL], 0
    je .sset
    mov qword [rax + SE_IMPL], 0
    cmp qword [rax + SE_OFF], 0
    jne .sset
    cmp dword [rax + SE_NLAB], 0
    jne .sset
    call sect_tolast
.sset:
    mov [cur_sect], rax
    jmp .out

.global:
.extern:
.gl:
    cmp qword [tok], T_ID
    jne .bad
    mov rdi, [tk_p]
    mov rsi, [tk_n]
    cmp byte [rdi], '$'
    jne .g1
    inc rdi
    dec rsi
.g1:
    call sym_fullname
    call sym_get
    mov r12, rax
    call lex_next
    ; :function, :data... (ignorati)
    cmp qword [tok], ':'
    jne .g2
    call lex_next
    call lex_next
.g2:
    cmp byte [rbx + KW_P1], DR_GLOBAL
    je .gglob
    ; extern: se non e' definito qui
    cmp byte [r12 + SY_KIND], SK_DEF
    je .gnext
    cmp byte [r12 + SY_KIND], SK_COMMON
    je .gnext
    mov byte [r12 + SY_KIND], SK_EXTERN
    or byte [r12 + SY_FLAGS], SF_EXTDECL
    test byte [r12 + SY_FLAGS], SF_USED
    jz .gnext
    mov rdi, r12
    call emit_sym
    jmp .gnext
.gglob:
    or byte [r12 + SY_FLAGS], SF_GLOBAL
.gnext:
    cmp qword [tok], ','
    jne .out
    call lex_next
    jmp .gl

.common:                        ; common nome dimensione[:allineamento]
    cmp qword [tok], T_ID
    jne .bad
    mov rdi, [tk_p]
    mov rsi, [tk_n]
    call sym_get
    mov r12, rax
    call lex_next
    lea rdi, [ev_d]
    call expr
    call chk_simple
    jc .out
    mov rax, [ev_d + EV_VAL]
    mov [r12 + SY_CSIZE], rax
    mov qword [r12 + SY_CALIGN], 0
    cmp qword [tok], ':'
    jne .c1
    call lex_next
    lea rdi, [ev_d]
    call expr
    call chk_simple
    jc .out
    mov rax, [ev_d + EV_VAL]
    mov [r12 + SY_CALIGN], rax
.c1:
    cmp byte [r12 + SY_KIND], SK_DEF
    je .out
    mov byte [r12 + SY_KIND], SK_COMMON
    or byte [r12 + SY_FLAGS], SF_GLOBAL
    mov rdi, r12
    call emit_sym
    jmp .out

.align:                         ; align n[, istruzione]: nop (o l'istruzione) fino al multiplo
    lea rdi, [ev_d]
    call expr
    call chk_simple
    jc .out
    mov r12, [ev_d + EV_VAL]
    test r12, r12
    jz .out
    lea rax, [r12 - 1]
    test rax, r12
    jnz .bad
    mov rax, [cur_sect]
    test rax, rax
    jz .al1
    cmp [rax + SE_ALIGN], r12
    jae .al1
    mov [rax + SE_ALIGN], r12
.al1:
    call cur_off
    mov rcx, r12
    xor edx, edx
    div rcx
    test rdx, rdx
    jz .out
    sub r12, rdx                ; quanti byte
    cmp byte [rbx + KW_P1], DR_ALIGNB
    je .alb
    cmp qword [tok], ','
    je .alfill
    mov rax, [cur_sect]
    test rax, rax
    jz .alb
    cmp dword [rax + SE_TYPE], 8
    je .alb
    lea rdi, [rax + SE_DATA]
    mov rsi, r12
    call buf_need
    mov rdi, rax
    mov al, 0x90
    mov rcx, r12
    rep stosb
    mov rax, [cur_sect]
    add [rax + SE_DATA + BUF_LEN], r12
    add [rax + SE_OFF], r12
    jmp .out
.alb:
    cmp qword [tok], ','        ; alignb n, valore: si ignora il valore
    mov rdi, r12
    call e_out_zeros
    jmp .out
.alfill:                        ; align n, db 0: l'istruzione ripetuta
    call lex_next
    mov rax, [tk_p]
    mov [stmt_p], rax
    mov r13, [lx_e]
    call cur_off
    add r12, rax                ; fino a qui
.alf:
    call cur_off
    cmp rax, r12
    jae .out
    mov [here_off], rax
    mov rdi, [stmt_p]
    mov rsi, r13
    call lex_set
    call lex_next
    push r12
    push r13
    call asm_stmt
    pop r13
    pop r12
    call cur_off
    cmp rax, [here_off]
    je .out                     ; non avanza: basta
    jmp .alf

.sectalign:
    lea rdi, [ev_d]
    call expr
    call chk_simple
    jc .out
    mov r12, [ev_d + EV_VAL]
    mov rax, [cur_sect]
    test rax, rax
    jz .out
    cmp [rax + SE_ALIGN], r12
    jae .out
    mov [rax + SE_ALIGN], r12
    jmp .out

.absolute:
    lea rdi, [ev_d]
    call expr
    cmp qword [ex_err], 0
    jne .bad
    mov rax, [ev_d + EV_VAL]
    mov [abs_off], rax
    mov [abs_base], rax
    mov qword [cur_sect], 0
    jmp .out

.org:
    lea rdi, [ev_d]
    call expr
    call chk_simple
    jc .out
    mov rax, [ev_d + EV_VAL]
    mov [org_addr], rax
    jmp .out

.bad:
    lea rdi, [e_directive]
    call asm_error
.out:
    pop r13
    pop r12
    pop rbx
    ret

; .word: la prossima parola (fino a spazio o virgola) -> r12, r13; CF = niente
.word:
    call lex_skipsp
    mov r12, [lx_p]
    mov rdx, [lx_e]
    mov rax, r12
.w1: cmp rax, rdx
    jae .w2
    movzx ecx, byte [rax]
    test byte [cclass + rcx], CC_SP
    jnz .w2
    cmp cl, ','
    je .w2
    cmp cl, ';'
    je .w2
    inc rax
    jmp .w1
.w2:
    mov [lx_p], rax
    mov r13, rax
    sub r13, r12
    jz .w3
    clc
    ret
.w3:
    stc
    ret

; parse_num_any(rdi, rsi = fine) -> rax, CF: decimale o 0x...
parse_num_any:
    mov rax, rsi
    sub rax, rdi
    cmp rax, 2
    jbe .dec
    cmp byte [rdi], '0'
    jne .dec
    movzx eax, byte [rdi + 1]
    or al, 0x20
    cmp al, 'x'
    jne .dec
    add rdi, 2
    mov edx, 16
    jmp parse_digits
.dec:
    mov edx, 10
    jmp parse_digits

section .rodata
s_align:    db "align="
; attributi delle sezioni: lunghezza, nome, tipo (1 = SE_TYPE, 2 = aggiunge, 3 = toglie), valore
%macro SATTR 3
  db %%e - %%s
%%s: db %1
%%e: db %2
  dw %3
%endmacro
sect_attrs:
    SATTR "progbits", 1, 1
    SATTR "nobits", 1, 8
    SATTR "alloc", 2, SHF_ALLOC
    SATTR "noalloc", 3, SHF_ALLOC
    SATTR "exec", 2, SHF_EXEC
    SATTR "noexec", 3, SHF_EXEC
    SATTR "write", 2, SHF_WRITE
    SATTR "nowrite", 3, SHF_WRITE
    SATTR "tls", 2, SHF_TLS
    SATTR "notls", 3, SHF_TLS
    db 0
e_syntax:   db "errore di sintassi", 0
e_insn:     db "istruzione o direttiva attesa", 0
e_equ:      db "equ senza etichetta", 0
e_notconst: db "serve una costante", 0
e_dataitem: db "elemento di dati non valido", 0
e_float:    db "numero in virgola mobile non valido", 0
e_incbin:   db "incbin: file non trovato", 0
e_directive: db "direttiva non valida", 0
section .bss
org_addr:   resq 1
section .text
