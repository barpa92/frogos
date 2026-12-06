; =============================================================================
;  gr_pp.inc - gracida: il preprocessore (come quello di NASM, per quanto
;  serve): %define %xdefine %undef %assign, %macro con parametri, %rep,
;  %if/%elif/%else/%endif, %ifdef/%ifndef, %ifidn, %include, %push/%pop,
;  %rotate, %strlen, %substr, %defstr, etichette %%x e %$x, %+ e %{a:b}.
;  pp_getline restituisce una riga alla volta, gia' espansa.
; =============================================================================

; cornice della pila di ingresso
FR_TYPE     equ 0               ; 1 file, 2 macro, 3 rep
FR_P        equ 8
FR_E        equ 16
FR_BUF      equ 24
FR_NAME     equ 32
FR_LINE     equ 40
FR_CNT      equ 48
FR_ARGS     equ 56              ; coppie (puntatore, lunghezza)
FR_NARGS    equ 64
FR_ROT      equ 72
FR_UNIQ     equ 80
FR_IFD      equ 88
FR_SIZE     equ 96
MAXFR       equ 256

FT_FILE     equ 1
FT_MACRO    equ 2
FT_REP      equ 3

; macro di una riga
SM_NPAR     equ 24              ; -1 = senza parentesi
SM_BODY     equ 32
SM_BLEN     equ 40
SM_SIZE     equ 48
; macro di piu' righe
MM_MIN      equ 24
MM_MAX      equ 32              ; -1 = illimitato
MM_GREEDY   equ 40
MM_BODY     equ 48
MM_BLEN     equ 56
MM_NEXT     equ 64
MM_DEFS     equ 72              ; valori predefiniti: testo (separati da virgole)
MM_DLEN     equ 80
MM_SIZE     equ 88

C_ACTIVE    equ 0
C_SEEK      equ 1
C_DONE      equ 2
C_SKIPALL   equ 3

section .bss
alignb 8
frames:     resb FR_SIZE * MAXFR
nfr:        resq 1
smtab:      resq 3
mmtab:      resq 3
pp_unique:  resq 1
condst:     resb 1024
ncond:      resq 1
ctxst:      resq 2 * 128        ; contesti: nome (puntatore, lunghezza)... e numero
ctxnum:     resq 128
nctx:       resq 1
; definizione in corso (%macro o %rep)
def_kind:   resq 1              ; 0 nessuna, 1 macro, 2 rep
def_depth:  resq 1
def_body:   resq 3              ; BUF del corpo
def_mm:     resq 1              ; voce della macro
def_cnt:    resq 1              ; %rep: quante volte
; righe di lavoro
pl_raw:     resq 3
pl_sub:     resq 3
pl_out:     resq 3
pl_tmp:     resq 3
pl_lab:     resq 3
pending:    resq 1              ; una riga "etichetta:" gia' pronta prima di una macro
inc_paths:  resq 32             ; -I
ninc:       resq 1
inc_name:   resb 1024
disabled:   resq 64             ; macro in espansione (niente ricorsione)
ndis:       resq 1
pp_line:    resq 1              ; riga del file corrente (per gli errori)
pp_file:    resq 1
pp_err:     resq 1              ; errori del preprocessore
pastes:     resq 1
argv_tmp:   resq 2 * 256        ; argomenti di una chiamata di macro

section .text

pp_init:
    lea rdi, [smtab]
    mov esi, 1024
    call ht_init
    lea rdi, [mmtab]
    mov esi, 256
    jmp ht_init

; find_include(rdi = nome C) -> rax = dati, rdx = lunghezza; inc_name = percorso
; cerca il nome cosi' com'e', poi con ogni prefisso -I
find_include:
    push rbx
    push r12
    push r13
    mov r12, rdi
    call strlen
    mov r13, rax
    lea rdi, [inc_name]
    mov rsi, r12
    lea rdx, [r13 + 1]
    call memcpy
    lea rdi, [inc_name]
    call read_file
    test rax, rax
    jns .out
    xor ebx, ebx
.l: cmp rbx, [ninc]
    jae .fail
    mov rdi, [inc_paths + rbx * 8]
    call strlen
    mov rdx, rax
    lea rax, [rdx + r13]
    cmp rax, 1000
    ja .n
    lea rdi, [inc_name]
    mov rsi, [inc_paths + rbx * 8]
    call memcpy
    mov rsi, r12
    lea rdx, [r13 + 1]
    call memcpy
    lea rdi, [inc_name]
    call read_file
    test rax, rax
    jns .out
.n: inc rbx
    jmp .l
.fail:
    mov rax, -2
.out:
    pop r13
    pop r12
    pop rbx
    ret

; push_frame -> rax = nuova cornice (azzerata)
push_frame:
    mov rax, [nfr]
    cmp rax, MAXFR
    jae .deep
    inc qword [nfr]
    imul rax, rax, FR_SIZE
    lea rax, [frames + rax]
    push rax
    mov rdi, rax
    mov ecx, FR_SIZE / 8
    push rax
    xor eax, eax
    rep stosq
    pop rax
    mov rcx, [ncond]
    mov [rax + FR_IFD], rcx
    pop rax
    ret
.deep:
    lea rdi, [e_deep]
    jmp die

; pp_open(rdi = nome C) -> CF = errore
pp_open:
    push rbx
    push r12
    mov r12, rdi
    call find_include
    test rax, rax
    js .fail
    push rax
    push rdx
    lea rdi, [inc_name]
    call strlen
    lea rdi, [rax + 1]
    push rdi
    call alloc
    mov rbx, rax
    mov rdi, rax
    lea rsi, [inc_name]
    pop rdx
    call memcpy
    call push_frame
    pop rdx
    pop rcx
    mov qword [rax + FR_TYPE], FT_FILE
    mov [rax + FR_P], rcx
    mov [rax + FR_BUF], rcx
    add rcx, rdx
    mov [rax + FR_E], rcx
    mov [rax + FR_NAME], rbx
    clc
    pop r12
    pop rbx
    ret
.fail:
    stc
    pop r12
    pop rbx
    ret

; top_frame -> rax (0 se vuota)
top_frame:
    mov rax, [nfr]
    test rax, rax
    jz .r
    dec rax
    imul rax, rax, FR_SIZE
    lea rax, [frames + rax]
.r: ret

; mac_frame -> rax = la cornice di macro piu' interna (0 se nessuna)
mac_frame:
    mov rcx, [nfr]
.l: test rcx, rcx
    jz .none
    dec rcx
    imul rax, rcx, FR_SIZE
    lea rax, [frames + rax]
    cmp qword [rax + FR_TYPE], FT_MACRO
    je .r
    cmp qword [rax + FR_TYPE], FT_FILE
    je .none
    jmp .l
.none:
    xor eax, eax
.r: ret

; file_frame -> rax = la cornice di file piu' interna
file_frame:
    mov rcx, [nfr]
.l: test rcx, rcx
    jz .none
    dec rcx
    imul rax, rcx, FR_SIZE
    lea rax, [frames + rax]
    cmp qword [rax + FR_TYPE], FT_FILE
    je .r
    jmp .l
.none:
    xor eax, eax
.r: ret

; raw_line -> rax = 1 e pl_raw = riga (senza commento), 0 = fine di tutto
raw_line:
    push rbx
.again:
    call top_frame
    test rax, rax
    jz .eof
    mov rbx, rax
    mov rsi, [rbx + FR_P]
    mov rdx, [rbx + FR_E]
    cmp rsi, rdx
    jb .have
    ; cornice finita
    cmp qword [rbx + FR_TYPE], FT_REP
    jne .pop
    dec qword [rbx + FR_CNT]
    jle .pop
    mov rax, [rbx + FR_BUF]
    mov [rbx + FR_P], rax
    jmp .again
.pop:
    dec qword [nfr]
    jmp .again
.have:
    mov rdi, rsi
.nl: cmp rdi, rdx
    jae .end
    cmp byte [rdi], 10
    je .end
    inc rdi
    jmp .nl
.end:
    lea rax, [rdi + 1]
    mov [rbx + FR_P], rax
    cmp qword [rbx + FR_TYPE], FT_FILE
    jne .nf
    inc qword [rbx + FR_LINE]
.nf:
    ; copia togliendo il commento
    mov qword [pl_raw + BUF_LEN], 0
    push rsi
    push rdi
    mov rdx, rdi
    sub rdx, rsi
    mov rsi, rdx
    add rsi, 1
    lea rdi, [pl_raw]
    call buf_need
    pop rdx                     ; fine
    pop rsi                     ; inizio
    mov rdi, rax
    xor ecx, ecx                ; virgolette aperte
.cp: cmp rsi, rdx
    jae .cpe
    movzx eax, byte [rsi]
    inc rsi
    test ecx, ecx
    jnz .inq
    cmp al, ';'
    je .cpe
    cmp al, "'"
    je .q
    cmp al, '"'
    je .q
    cmp al, '`'
    jne .put
.q: mov ecx, eax
    jmp .put
.inq:
    cmp ecx, '`'
    jne .inq2
    cmp al, '\'
    jne .inq2
    mov [rdi], al
    inc rdi
    cmp rsi, rdx
    jae .cpe
    movzx eax, byte [rsi]
    inc rsi
    jmp .put
.inq2:
    cmp eax, ecx
    jne .put
    xor ecx, ecx
.put:
    cmp al, 13
    je .cp
    mov [rdi], al
    inc rdi
    jmp .cp
.cpe:
    ; toglie gli spazi in fondo
    mov rax, [pl_raw + BUF_PTR]
.tr: cmp rdi, rax
    jbe .tre
    movzx ecx, byte [rdi - 1]
    test byte [cclass + rcx], CC_SP
    jz .tre
    dec rdi
    jmp .tr
.tre:
    sub rdi, rax
    mov [pl_raw + BUF_LEN], rdi
    mov eax, 1
    pop rbx
    ret
.eof:
    xor eax, eax
    pop rbx
    ret

; put_num(rdi = buf, rsi = numero senza segno in decimale)
put_unum:
    jmp buf_dec

; subst_params: pl_raw -> pl_sub (parametri di macro, %%x, %$x)
subst_params:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov qword [pl_sub + BUF_LEN], 0
    call mac_frame
    mov r15, rax                ; cornice di macro o 0
    mov r12, [pl_raw + BUF_PTR]
    mov r13, r12
    add r13, [pl_raw + BUF_LEN]
    ; niente %? copia veloce
    mov rdi, r12
    mov rcx, [pl_raw + BUF_LEN]
    mov al, '%'
    repne scasb
    jne .fast
.l: cmp r12, r13
    jae .done
    movzx eax, byte [r12]
    cmp al, "'"
    je .str
    cmp al, '"'
    je .str
    cmp al, '`'
    je .str
    cmp al, '%'
    je .pct
.copy1:
    lea rdi, [pl_sub]
    mov esi, eax
    call buf_byte
    inc r12
    jmp .l
.str:                           ; copia la stringa intera
    mov ebx, eax
    lea r14, [r12 + 1]
.s1: cmp r14, r13
    jae .s2
    movzx ecx, byte [r14]
    inc r14
    cmp ebx, '`'
    jne .s3
    cmp cl, '\'
    jne .s3
    inc r14
    jmp .s1
.s3: cmp ecx, ebx
    jne .s1
.s2: cmp r14, r13
    jbe .s4
    mov r14, r13
.s4: lea rdi, [pl_sub]
    mov rsi, r12
    mov rdx, r14
    sub rdx, r12
    call buf_put
    mov r12, r14
    jmp .l
.pct:
    lea rax, [r12 + 1]
    cmp rax, r13
    jae .lit
    movzx ecx, byte [r12 + 1]
    cmp cl, '%'
    je .local
    cmp cl, '$'
    je .ctx
    test r15, r15
    jz .lit
    cmp cl, '{'
    je .brace
    lea edx, [rcx - '0']
    cmp edx, 9
    jbe .num
.lit:
    mov eax, '%'
    jmp .copy1
.local:                         ; %%nome -> ..@N.nome
    test r15, r15
    jz .lit2
    lea rdi, [pl_sub]
    lea rsi, [s_dotdotat]
    mov edx, 3
    call buf_put
    lea rdi, [pl_sub]
    mov rsi, [r15 + FR_UNIQ]
    call buf_dec
    lea rdi, [pl_sub]
    mov esi, '.'
    call buf_byte
    add r12, 2
    jmp .l
.lit2:                          ; %% fuori da una macro: operatore (modulo con segno)
    lea rdi, [pl_sub]
    mov rsi, r12
    mov edx, 2
    call buf_put
    add r12, 2
    jmp .l
.ctx:                           ; %$nome -> ..@N.nome (contesto in cima)
    mov rax, [nctx]
    test rax, rax
    jz .lit
    lea rdi, [pl_sub]
    lea rsi, [s_dotdotat]
    mov edx, 3
    call buf_put
    mov rax, [nctx]
    lea rdi, [pl_sub]
    mov rsi, [ctxnum + rax * 8 - 8]
    call buf_dec
    lea rdi, [pl_sub]
    mov esi, '.'
    call buf_byte
    add r12, 2
    jmp .l
.num:                           ; %N (anche piu' cifre), %0
    inc r12
    xor ebx, ebx
.n1: cmp r12, r13
    jae .n2
    movzx eax, byte [r12]
    sub eax, '0'
    cmp eax, 9
    ja .n2
    imul ebx, ebx, 10
    add ebx, eax
    inc r12
    jmp .n1
.n2:
    test ebx, ebx
    jz .n0
    mov edi, ebx
    call put_arg
    jmp .l
.n0:
    lea rdi, [pl_sub]
    mov rsi, [r15 + FR_NARGS]
    call buf_dec
    jmp .l
.brace:                         ; %{a} o %{a:b}
    add r12, 2
    call .bnum
    mov ebx, eax
    mov r14d, eax
    cmp r12, r13
    jae .bend
    cmp byte [r12], ':'
    jne .bend
    inc r12
    call .bnum
    mov r14d, eax
.bend:
    cmp r12, r13
    jae .bput
    cmp byte [r12], '}'
    jne .bput
    inc r12
.bput:
    ; indici negativi: dal fondo
    mov rax, [r15 + FR_NARGS]
    test ebx, ebx
    jns .b1
    lea ebx, [rax + rbx + 1]
.b1: test r14d, r14d
    jns .b2
    lea r14d, [rax + r14 + 1]
.b2:
    cmp ebx, r14d
    jg .l
    mov edi, ebx
    call put_arg
    inc ebx
    cmp ebx, r14d
    jg .l
    lea rdi, [pl_sub]
    mov esi, ','
    call buf_byte
    jmp .b2
.bnum:                          ; numero con segno -> eax
    xor eax, eax
    xor ecx, ecx
    cmp r12, r13
    jae .bn3
    cmp byte [r12], '-'
    jne .bn1
    inc ecx
    inc r12
.bn1: cmp r12, r13
    jae .bn3
    movzx edx, byte [r12]
    sub edx, '0'
    cmp edx, 9
    ja .bn3
    imul eax, eax, 10
    add eax, edx
    inc r12
    jmp .bn1
.bn3: test ecx, ecx
    jz .bn4
    neg eax
.bn4: ret
.fast:
    lea rdi, [pl_sub]
    mov rsi, [pl_raw + BUF_PTR]
    mov rdx, [pl_raw + BUF_LEN]
    call buf_put
.done:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; put_arg(edi = indice da 1, r15 = cornice): copia l'argomento in pl_sub
put_arg:
    mov rax, [r15 + FR_NARGS]
    test rax, rax
    jz .r
    cmp rdi, rax
    ja .r
    dec edi
    add rdi, [r15 + FR_ROT]
    xor edx, edx
    mov rcx, rax
    mov rax, rdi
    div rcx
    mov rax, [r15 + FR_ARGS]
    shl rdx, 4
    mov rsi, [rax + rdx]
    mov rdx, [rax + rdx + 8]
    lea rdi, [pl_sub]
    jmp buf_put
.r: ret

; ---------------------------------------------------------------------------
;  espansione delle macro di una riga

; sm_find(rdi = nome, rsi = lunghezza) -> rax = voce o 0
sm_find:
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    call hash
    mov rcx, rax
    lea rdi, [smtab]
    mov rsi, r12
    mov rdx, r13
    call ht_find
    pop r13
    pop r12
    ret

; expand(rdi = testo, rsi = lunghezza, rdx = BUF di uscita)
expand:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov r12, rdi
    lea r13, [rdi + rsi]
    mov rbp, rdx
.l: cmp r12, r13
    jae .done
    movzx eax, byte [r12]
    cmp al, "'"
    je .str
    cmp al, '"'
    je .str
    cmp al, '`'
    je .str
    test byte [cclass + rax], CC_DIG
    jnz .word
    test byte [cclass + rax], CC_IDS
    jnz .id
    cmp al, '$'
    je .id
.c1:
    mov rdi, rbp
    mov esi, eax
    call buf_byte
    inc r12
    jmp .l
.str:
    mov ebx, eax
    lea r14, [r12 + 1]
.s1: cmp r14, r13
    jae .s2
    movzx ecx, byte [r14]
    inc r14
    cmp ebx, '`'
    jne .s3
    cmp cl, '\'
    jne .s3
    inc r14
    jmp .s1
.s3: cmp ecx, ebx
    jne .s1
.s2: cmp r14, r13
    jbe .s4
    mov r14, r13
.s4: jmp .putw
.word:                          ; numero: copiato intero
    lea r14, [r12 + 1]
.w1: cmp r14, r13
    jae .putw
    movzx ecx, byte [r14]
    test byte [cclass + rcx], CC_IDC
    jz .putw
    inc r14
    jmp .w1
.putw:
    mov rdi, rbp
    mov rsi, r12
    mov rdx, r14
    sub rdx, r12
    call buf_put
    mov r12, r14
    jmp .l
.id:
    lea r14, [r12 + 1]
.i1: cmp r14, r13
    jae .i2
    movzx ecx, byte [r14]
    test byte [cclass + rcx], CC_IDC
    jz .i2
    inc r14
    jmp .i1
.i2:
    mov rdi, r12
    mov rsi, r14
    sub rsi, r12
    call sm_find
    test rax, rax
    jz .putw
    mov rbx, rax
    ; gia' in espansione?
    xor ecx, ecx
.d1: cmp rcx, [ndis]
    jae .d2
    cmp [disabled + rcx * 8], rbx
    je .putw
    inc rcx
    jmp .d1
.d2:
    cmp qword [ndis], 60
    jae .putw
    cmp qword [rbx + SM_NPAR], 0
    jl .noparams
    ; con parametri: serve '('
    mov rsi, r14
.p1: cmp rsi, r13
    jae .putw
    movzx ecx, byte [rsi]
    test byte [cclass + rcx], CC_SP
    jz .p2
    inc rsi
    jmp .p1
.p2: cmp cl, '('
    jne .putw
    lea rdi, [rsi + 1]
    mov rsi, r13
    call split_args             ; -> argv_tmp, rax = quanti, rdx = fine dopo ')'
    mov r14, rdx
    mov r15, rax
    ; sostituisce nel corpo: \1 n -> argomento n
    sub rsp, 32
    mov rdi, rsp
    xor eax, eax
    mov [rdi], rax
    mov [rdi + 8], rax
    mov [rdi + 16], rax
    ; copia gli argomenti (argv_tmp sara' riusato)
    mov rdi, r15
    shl rdi, 4
    add rdi, 16
    call alloc
    mov [rsp + 24], rax
    mov rdi, rax
    lea rsi, [argv_tmp]
    mov rdx, r15
    shl rdx, 4
    call memcpy
    mov rsi, [rbx + SM_BODY]
    mov rcx, [rbx + SM_BLEN]
    lea rdx, [rsi + rcx]
.b1: cmp rsi, rdx
    jae .b3
    movzx eax, byte [rsi]
    inc rsi
    cmp al, 1
    jne .b2
    movzx eax, byte [rsi]
    inc rsi
    dec eax
    cmp rax, r15
    jae .b1
    push rsi
    push rdx
    mov rcx, [rsp + 16 + 24]
    shl rax, 4
    mov rsi, [rcx + rax]
    mov rdx, [rcx + rax + 8]
    lea rdi, [rsp + 16]
    call buf_put
    pop rdx
    pop rsi
    jmp .b1
.b2:
    push rsi
    push rdx
    lea rdi, [rsp + 16]
    mov esi, eax
    call buf_byte
    pop rdx
    pop rsi
    jmp .b1
.b3:
    mov rdi, [rsp + BUF_PTR]
    mov rsi, [rsp + BUF_LEN]
    add rsp, 32
    jmp .rec
.noparams:
    mov rdi, [rbx + SM_BODY]
    mov rsi, [rbx + SM_BLEN]
.rec:
    mov rax, [ndis]
    mov [disabled + rax * 8], rbx
    inc qword [ndis]
    mov rdx, rbp
    call expand
    dec qword [ndis]
    mov r12, r14
    jmp .l
.done:
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; split_args(rdi = dopo '(', rsi = fine) -> argv_tmp, rax = quanti, rdx = dopo ')'
; virgole al livello zero delle parentesi; spazi tolti ai lati
split_args:
    push rbx
    push r12
    push r13
    xor ebx, ebx                ; quanti
    xor r8d, r8d                ; profondita'
    mov r12, rdi                ; inizio dell'argomento
    mov r13, rsi
.l: cmp rdi, r13
    jae .end
    movzx eax, byte [rdi]
    cmp al, "'"
    je .q
    cmp al, '"'
    je .q
    cmp al, '('
    je .open
    cmp al, ')'
    je .close
    cmp al, ','
    jne .n
    test r8d, r8d
    jnz .n
    call .put
    inc rdi
    mov r12, rdi
    jmp .l
.open:
    inc r8d
    jmp .n
.close:
    test r8d, r8d
    jz .end
    dec r8d
.n: inc rdi
    jmp .l
.q: inc rdi
.q1: cmp rdi, r13
    jae .end
    cmp [rdi], al
    je .n
    inc rdi
    jmp .q1
.end:
    ; ultimo argomento (anche vuoto se c'erano virgole o testo)
    push rdi
    mov rax, rdi
    sub rax, r12
    test rbx, rbx
    jnz .last
    ; nessuna virgola: argomento solo se non vuoto
    mov rsi, r12
.e1: cmp rsi, rdi
    jae .e2
    movzx ecx, byte [rsi]
    test byte [cclass + rcx], CC_SP
    jz .last
    inc rsi
    jmp .e1
.last:
    call .put
.e2:
    pop rdi
    cmp rdi, r13
    jae .e3
    inc rdi                     ; salta ')'
.e3:
    mov rdx, rdi
    mov rax, rbx
    pop r13
    pop r12
    pop rbx
    ret
.put:                           ; [r12, rdi) senza spazi ai lati
    mov rsi, r12
    mov rdx, rdi
.t1: cmp rsi, rdx
    jae .t3
    movzx ecx, byte [rsi]
    test byte [cclass + rcx], CC_SP
    jz .t2
    inc rsi
    jmp .t1
.t2: movzx ecx, byte [rdx - 1]
    test byte [cclass + rcx], CC_SP
    jz .t3
    dec rdx
    jmp .t2
.t3: cmp rbx, 255
    jae .t4
    mov rcx, rbx
    shl rcx, 4
    mov [argv_tmp + rcx], rsi
    sub rdx, rsi
    mov [argv_tmp + rcx + 8], rdx
    inc rbx
.t4: ret

; paste(rdi = BUF): toglie " %+ " incollando i due lati; rax = quante volte
paste:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, [rbx + BUF_PTR]
    mov r13, r12
    add r13, [rbx + BUF_LEN]
    mov rsi, r12                ; lettura
    mov rdi, r12                ; scrittura
    xor r8d, r8d                ; quante
    xor ecx, ecx                ; virgolette
.l: cmp rsi, r13
    jae .e
    movzx eax, byte [rsi]
    test ecx, ecx
    jnz .inq
    cmp al, "'"
    je .q
    cmp al, '"'
    je .q
    cmp al, '%'
    jne .put
    lea rdx, [rsi + 1]
    cmp rdx, r13
    jae .put
    cmp byte [rdx], '+'
    jne .put
    ; toglie gli spazi gia' scritti
.b: cmp rdi, r12
    jbe .b2
    movzx edx, byte [rdi - 1]
    test byte [cclass + rdx], CC_SP
    jz .b2
    dec rdi
    jmp .b
.b2: add rsi, 2
.f: cmp rsi, r13
    jae .e
    movzx edx, byte [rsi]
    test byte [cclass + rdx], CC_SP
    jz .f2
    inc rsi
    jmp .f
.f2: inc r8d
    jmp .l
.q: mov ecx, eax
    jmp .put
.inq:
    cmp eax, ecx
    jne .put
    xor ecx, ecx
.put:
    mov [rdi], al
    inc rdi
    inc rsi
    jmp .l
.e:
    sub rdi, r12
    mov [rbx + BUF_LEN], rdi
    mov eax, r8d
    pop r13
    pop r12
    pop rbx
    ret

; expand_line(rdi = testo, rsi = lunghezza) -> pl_out
expand_line:
    push rbx
    mov qword [pl_out + BUF_LEN], 0
    mov qword [ndis], 0
    lea rdx, [pl_out]
    call expand
    mov ebx, 4
.p: lea rdi, [pl_out]
    call paste
    test eax, eax
    jz .r
    ; dopo un incollamento si riespande
    mov qword [pl_tmp + BUF_LEN], 0
    lea rdi, [pl_tmp]
    mov rsi, [pl_out + BUF_PTR]
    mov rdx, [pl_out + BUF_LEN]
    call buf_put
    mov qword [pl_out + BUF_LEN], 0
    mov qword [ndis], 0
    mov rdi, [pl_tmp + BUF_PTR]
    mov rsi, [pl_tmp + BUF_LEN]
    lea rdx, [pl_out]
    call expand
    dec ebx
    jnz .p
.r: pop rbx
    ret

; ---------------------------------------------------------------------------
;  pp_getline -> rax = testo, rdx = lunghezza; rax = 0 a fine file
pp_getline:
    push rbx
    push r12
    push r13
    push r14
    push r15
    cmp qword [pending], 0
    je .next
    mov qword [pending], 0
    mov rax, [pl_lab + BUF_PTR]
    mov rdx, [pl_lab + BUF_LEN]
    jmp .ret
.next:
    call raw_line
    test eax, eax
    jz .eof
    call file_frame
    test rax, rax
    jz .nf
    mov rcx, [rax + FR_LINE]
    mov [pp_line], rcx
    mov rcx, [rax + FR_NAME]
    mov [pp_file], rcx
.nf:
    ; dentro una definizione: si raccolgono le righe
    cmp qword [def_kind], 0
    jne .collect
    call subst_params
    ; direttiva?
    mov r12, [pl_sub + BUF_PTR]
    mov r13, r12
    add r13, [pl_sub + BUF_LEN]
.sk: cmp r12, r13
    jae .empty
    movzx eax, byte [r12]
    test byte [cclass + rax], CC_SP
    jz .sk2
    inc r12
    jmp .sk
.sk2:
    cmp al, '%'
    jne .notdir
    lea rax, [r12 + 1]
    cmp rax, r13
    jae .notdir
    movzx eax, byte [r12 + 1]
    test byte [cclass + rax], CC_IDS
    jz .notdir
    cmp al, '$'
    je .notdir
    call directive
    jmp .next
.notdir:
    call skipping
    jnz .next
    ; espansione delle macro di una riga
    mov rdi, r12
    mov rsi, r13
    sub rsi, r12
    call expand_line
    ; chiamata di una macro di piu' righe?
    call try_mmacro
    jc .next
    call count_std
    mov rax, [pl_out + BUF_PTR]
    mov rdx, [pl_out + BUF_LEN]
    jmp .ret
.empty:
    call skipping
    jnz .next
    lea rax, [s_dotdotat]       ; riga vuota: un puntatore qualsiasi, lunghezza 0
    xor edx, edx
    jmp .ret
.collect:
    call collect_line
    jmp .next
.eof:
    cmp qword [def_kind], 0
    je .eof2
    lea rdi, [e_unterminated]
    call pp_error
    mov qword [def_kind], 0
.eof2:
    xor eax, eax
    xor edx, edx
.ret:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; skipping -> ZF = 0 se si stanno saltando righe
skipping:
    mov rax, [ncond]
    test rax, rax
    jz .r
    cmp byte [condst + rax - 1], C_ACTIVE
.r: ret

; dirname(r12 = dopo '%') -> rbx = voce in dirtab o 0, r12 = dopo il nome
; (r12 punta al '%')
dir_lookup:
    lea rsi, [r12 + 1]
    mov rdi, rsi
.l: cmp rdi, r13
    jae .e
    movzx eax, byte [rdi]
    test byte [cclass + rax], CC_IDC
    jz .e
    inc rdi
    jmp .l
.e: mov r14, rdi                ; fine del nome
    sub rdi, rsi
    mov rcx, rdi
    lea r8, [dirtab]
.t: movzx edx, byte [r8]
    test edx, edx
    jz .none
    cmp rdx, rcx
    jne .tn
    push rcx
    push rsi
    push r8
    lea rdi, [r8 + 1]
    mov rdx, rcx
    call streq_ci
    pop r8
    pop rsi
    pop rcx
    je .found
.tn: movzx edx, byte [r8]
    lea r8, [r8 + rdx + 2]
    jmp .t
.found:
    movzx edx, byte [r8]
    movzx eax, byte [r8 + rdx + 1]
    mov r12, r14
    ret
.none:
    xor eax, eax
    ret

; collect_line: pl_raw va nel corpo della definizione in corso (o la chiude)
collect_line:
    push rbx
    push r12
    push r13
    push r14
    mov r12, [pl_raw + BUF_PTR]
    mov r13, r12
    add r13, [pl_raw + BUF_LEN]
.sk: cmp r12, r13
    jae .add
    movzx eax, byte [r12]
    test byte [cclass + rax], CC_SP
    jz .s2
    inc r12
    jmp .sk
.s2: cmp al, '%'
    jne .add
    call dir_lookup
    test eax, eax
    jz .add
    cmp qword [def_kind], 1
    jne .rep
    cmp eax, PD_MACRO
    je .open
    cmp eax, PD_ENDMACRO
    je .close
    jmp .add
.rep:
    cmp eax, PD_REP
    je .open
    cmp eax, PD_ENDREP
    je .close
    jmp .add
.open:
    inc qword [def_depth]
    jmp .add
.close:
    cmp qword [def_depth], 0
    je .finish
    dec qword [def_depth]
.add:
    lea rdi, [def_body]
    mov rsi, [pl_raw + BUF_PTR]
    mov rdx, [pl_raw + BUF_LEN]
    call buf_put
    lea rdi, [def_body]
    mov esi, 10
    call buf_byte
    jmp .out
.finish:
    ; copia il corpo in memoria stabile
    mov rdi, [def_body + BUF_LEN]
    inc rdi
    call alloc
    mov rbx, rax
    mov rdi, rax
    mov rsi, [def_body + BUF_PTR]
    mov rdx, [def_body + BUF_LEN]
    call memcpy
    cmp qword [def_kind], 1
    jne .frep
    mov rax, [def_mm]
    mov [rax + MM_BODY], rbx
    mov rcx, [def_body + BUF_LEN]
    mov [rax + MM_BLEN], rcx
    mov qword [def_kind], 0
    jmp .out
.frep:
    mov qword [def_kind], 0
    cmp qword [def_cnt], 0
    jle .out
    cmp qword [def_body + BUF_LEN], 0
    je .out
    call push_frame
    mov qword [rax + FR_TYPE], FT_REP
    mov [rax + FR_P], rbx
    mov [rax + FR_BUF], rbx
    add rbx, [def_body + BUF_LEN]
    mov [rax + FR_E], rbx
    mov rcx, [def_cnt]
    mov [rax + FR_CNT], rcx
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; pp_error(rdi = messaggio): "file:riga: errore: ..."
pp_error:
    push rdi
    mov rdi, [pp_file]
    test rdi, rdi
    jz .nf
    call err_cstr
    mov edi, ':'
    call err_char
    mov rdi, [pp_line]
    call err_dec
    mov edi, ':'
    call err_char
    mov edi, ' '
    call err_char
.nf:
    lea rdi, [m_error]
    call err_cstr
    pop rdi
    call err_cstr
    mov edi, 10
    call err_char
    call err_flush
    inc qword [pp_err]
    ret

; ---------------------------------------------------------------------------
;  direttive: r12 = '%', r13 = fine riga
directive:
    push rbx
    push r14
    push r15
    call dir_lookup
    test eax, eax
    jz .unknown
    mov ebx, eax
    ; i condizionali si guardano anche quando si salta
    cmp ebx, PD_IF
    jb .notcond
    cmp ebx, PD_ENDIF
    jbe .cond
.notcond:
    call skipping
    jnz .out
    ; argomenti dopo gli spazi
    call .skipsp
    lea rax, [pd_handlers]
    jmp [rax + rbx * 8 - 8]
.cond:
    call .skipsp
    call do_cond
    jmp .out
.unknown:
    call skipping
    jnz .out
    lea rdi, [e_ppdir]
    call pp_error
.out:
    pop r15
    pop r14
    pop rbx
    ret
.skipsp:
    cmp r12, r13
    jae .s2
    movzx eax, byte [r12]
    test byte [cclass + rax], CC_SP
    jz .s2
    inc r12
    jmp .skipsp
.s2: ret

; i gestori saltano a .out della directive (stessa pila): finiscono con "jmp directive.out"

; --- %define / %xdefine / %undef
pd_define:
pd_xdefine:
    call pp_name                ; r14 = nome, r15 = lunghezza, r12 dopo
    jc pd_bad
    ; parametri?
    mov qword [sm_npar], -1
    lea rax, [r14 + r15]        ; '(' attaccata al nome: parametri
    cmp rax, r13
    jae .body
    cmp byte [rax], '('
    jne .body
    lea r12, [rax + 1]
    mov qword [sm_npar], 0
.pl: call directive.skipsp
    cmp r12, r13
    jae pd_bad
    cmp byte [r12], ')'
    je .pe
    mov rsi, r12
.pn: cmp r12, r13
    jae pd_bad
    movzx eax, byte [r12]
    test byte [cclass + rax], CC_IDC
    jz .pn2
    inc r12
    jmp .pn
.pn2:
    mov rax, [sm_npar]
    cmp rax, 16
    jae pd_bad
    shl rax, 4
    mov [sm_pnames + rax], rsi
    mov rcx, r12
    sub rcx, rsi
    mov [sm_pnames + rax + 8], rcx
    inc qword [sm_npar]
    call directive.skipsp
    cmp r12, r13
    jae pd_bad
    cmp byte [r12], ','
    jne .pl
    inc r12
    jmp .pl
.pe: inc r12
.body:
    call directive.skipsp
    ; %xdefine: corpo espanso subito
    cmp ebx, PD_XDEFINE
    jne .noexp
    mov rdi, r12
    mov rsi, r13
    sub rsi, r12
    call expand_line
    mov r12, [pl_out + BUF_PTR]
    mov r13, r12
    add r13, [pl_out + BUF_LEN]
.noexp:
    call sm_store
    jmp directive.out

pd_undef:
    call pp_name
    jc pd_bad
    mov rdi, r14
    mov rsi, r15
    call sm_find
    test rax, rax
    jz directive.out
    mov qword [rax + HE_LEN], 0x7fffffff ; non si trova piu'
    mov qword [rax + HE_HASH], 0
    jmp directive.out

; --- %assign nome espressione
pd_assign:
    call pp_name
    jc pd_bad
    call pp_eval                ; rax = valore, CF = errore
    jc directive.out
    call sm_store_num
    jmp directive.out

; --- %strlen nome 'stringa'
pd_strlen:
    call pp_name
    jc pd_bad
    mov rdi, r12
    mov rsi, r13
    sub rsi, r12
    call expand_line
    mov rdi, [pl_out + BUF_PTR]
    mov rsi, rdi
    add rsi, [pl_out + BUF_LEN]
    call lex_set
    call lex_next
    cmp qword [tok], T_STR
    jne pd_bad
    mov rax, [tk_sn]
    call sm_store_num
    jmp directive.out

; --- %defstr nome testo
pd_defstr:
    call pp_name
    jc pd_bad
    mov rdi, r12
    mov rsi, r13
    sub rsi, r12
    call expand_line
    mov qword [pl_tmp + BUF_LEN], 0
    lea rdi, [pl_tmp]
    mov esi, "'"
    call buf_byte
    lea rdi, [pl_tmp]
    mov rsi, [pl_out + BUF_PTR]
    mov rdx, [pl_out + BUF_LEN]
    call buf_put
    lea rdi, [pl_tmp]
    mov esi, "'"
    call buf_byte
    mov r12, [pl_tmp + BUF_PTR]
    mov r13, r12
    add r13, [pl_tmp + BUF_LEN]
    mov qword [sm_npar], -1
    call sm_store
    jmp directive.out

; --- %substr nome 'stringa', inizio[, lunghezza]
pd_substr:
    call pp_name
    jc pd_bad
    mov rdi, r12
    mov rsi, r13
    sub rsi, r12
    call expand_line
    mov rdi, [pl_out + BUF_PTR]
    mov rsi, rdi
    add rsi, [pl_out + BUF_LEN]
    call lex_set
    call lex_next
    cmp qword [tok], T_STR
    jne pd_bad
    push qword [tk_s]
    push qword [tk_sn]
    call lex_next
    cmp qword [tok], ','
    jne .bad2
    call lex_next
    lea rdi, [ev_tmp2]
    mov qword [ex_err], 0
    call expr
    mov rbx, [ev_tmp2 + EV_VAL]   ; inizio (da 1)
    mov rcx, 1
    cmp qword [tok], ','
    jne .one
    call lex_next
    lea rdi, [ev_tmp2]
    call expr
    mov rcx, [ev_tmp2 + EV_VAL]
.one:
    pop rdx                     ; lunghezza della stringa
    pop rsi
    dec rbx
    js .empty
    cmp rbx, rdx
    jae .empty
    sub rdx, rbx
    add rsi, rbx
    test rcx, rcx
    jns .c1
    lea rcx, [rdx + rcx + 1]
.c1: cmp rcx, rdx
    jbe .c2
    mov rcx, rdx
.c2: mov rdx, rcx
    jmp .mk
.empty:
    xor edx, edx
.mk:
    push rsi
    push rdx
    mov qword [pl_tmp + BUF_LEN], 0
    lea rdi, [pl_tmp]
    mov esi, "'"
    call buf_byte
    pop rdx
    pop rsi
    lea rdi, [pl_tmp]
    call buf_put
    lea rdi, [pl_tmp]
    mov esi, "'"
    call buf_byte
    mov r12, [pl_tmp + BUF_PTR]
    mov r13, r12
    add r13, [pl_tmp + BUF_LEN]
    mov qword [sm_npar], -1
    call sm_store
    jmp directive.out
.bad2:
    add rsp, 16
    jmp pd_bad

; --- %macro nome n[-m|-*][+] [.nolist] [predefiniti]
pd_macro:
    call pp_name
    jc pd_bad
    mov edi, MM_SIZE
    call alloc
    mov r8, rax
    mov [r8 + HE_NAME], r14
    mov [r8 + HE_LEN], r15
    ; il nome deve restare: copia
    push r8
    lea rdi, [r15 + 1]
    call alloc
    mov rdi, rax
    mov rsi, r14
    mov rdx, r15
    push rax
    call memcpy
    pop r14
    pop r8
    mov [r8 + HE_NAME], r14
    ; numero minimo
    call directive.skipsp
    call pp_dec
    mov [r8 + MM_MIN], rax
    mov [r8 + MM_MAX], rax
    cmp r12, r13
    jae .def
    cmp byte [r12], '-'
    jne .plus
    inc r12
    cmp r12, r13
    jae .def
    cmp byte [r12], '*'
    jne .mx
    inc r12
    mov qword [r8 + MM_MAX], -1
    jmp .plus
.mx: call pp_dec
    mov [r8 + MM_MAX], rax
.plus:
    cmp r12, r13
    jae .def
    cmp byte [r12], '+'
    jne .nol
    inc r12
    mov qword [r8 + MM_GREEDY], 1
.nol:
    call directive.skipsp
    ; .nolist
    mov rax, r13
    sub rax, r12
    cmp rax, 7
    jb .dfl
    mov rdi, r12
    lea rsi, [s_nolist]
    mov edx, 7
    push r8
    call streq_ci
    pop r8
    jne .dfl
    add r12, 7
    call directive.skipsp
.dfl:                           ; valori predefiniti
    mov rax, r13
    sub rax, r12
    jz .def
    mov [r8 + MM_DLEN], rax
    push r8
    lea rdi, [rax + 1]
    call alloc
    pop r8
    mov [r8 + MM_DEFS], rax
    mov rdi, rax
    mov rsi, r12
    mov rdx, [r8 + MM_DLEN]
    push r8
    call memcpy
    pop r8
.def:
    ; la tabella: se il nome c'e' gia', si mette in testa alla catena
    push r8
    mov rdi, r14
    mov rsi, r15
    call hash
    pop r8
    mov [r8 + HE_HASH], rax
    push r8
    lea rdi, [mmtab]
    mov rsi, r14
    mov rdx, r15
    mov rcx, rax
    call ht_find
    pop r8
    test rax, rax
    jz .new
    ; sostituisce la voce nella tabella con la nuova, che punta alla vecchia
    mov [r8 + MM_NEXT], rax
    mov rdi, [mmtab + HT_SLOTS]
    mov rcx, [mmtab + HT_MASK]
    xor edx, edx
.rs: cmp [rdi + rdx * 8], rax
    je .rf
    inc rdx
    cmp rdx, rcx
    jbe .rs
    jmp .new
.rf: mov [rdi + rdx * 8], r8
    jmp .go
.new:
    push r8
    lea rdi, [mmtab]
    mov rsi, r8
    call ht_add
    pop r8
.go:
    mov [def_mm], r8
    mov qword [def_kind], 1
    mov qword [def_depth], 0
    mov qword [def_body + BUF_LEN], 0
    jmp directive.out

pd_endmacro:
    lea rdi, [e_endmacro]
    call pp_error
    jmp directive.out

; --- %rep n
pd_rep:
    call pp_eval
    jnc .ok
    xor eax, eax
.ok:
    mov [def_cnt], rax
    mov qword [def_kind], 2
    mov qword [def_depth], 0
    mov qword [def_body + BUF_LEN], 0
    jmp directive.out

pd_endrep:
    lea rdi, [e_endrep]
    call pp_error
    jmp directive.out

pd_exitrep:                     ; esce dal %rep piu' interno
    mov rcx, [nfr]
.l: test rcx, rcx
    jz directive.out
    dec rcx
    imul rax, rcx, FR_SIZE
    cmp qword [frames + rax + FR_TYPE], FT_REP
    jne .l
    mov [nfr], rcx
    jmp directive.out

; --- %rotate n
pd_rotate:
    call pp_eval
    jc directive.out
    mov rbx, rax
    call mac_frame
    test rax, rax
    jz directive.out
    mov rcx, [rax + FR_NARGS]
    test rcx, rcx
    jz directive.out
    mov r8, rax
    mov rax, [r8 + FR_ROT]
    add rax, rbx
    cqo
    idiv rcx
    test rdx, rdx
    jns .p
    add rdx, rcx
.p: mov [r8 + FR_ROT], rdx
    jmp directive.out

; --- %include "file"
pd_include:
    mov rdi, r12
    mov rsi, r13
    sub rsi, r12
    call expand_line
    mov rdi, [pl_out + BUF_PTR]
    mov rsi, rdi
    add rsi, [pl_out + BUF_LEN]
    call lex_set
    call lex_next
    cmp qword [tok], T_STR
    jne .angle
    mov rsi, [tk_s]
    mov rdx, [tk_sn]
.name:
    cmp rdx, 1000
    ja pd_bad
    lea rdi, [dirbuf]
    push rdx
    call memcpy
    pop rdx
    mov byte [dirbuf + rdx], 0
    lea rdi, [dirbuf]
    call pp_open
    jnc directive.out
    lea rdi, [e_include]
    call pp_error
    jmp directive.out
.angle:                         ; <file>
    cmp qword [tok], '<'
    jne pd_bad
    mov rsi, [lx_p]
    mov rdi, rsi
.a1: cmp rdi, [lx_e]
    jae pd_bad
    cmp byte [rdi], '>'
    je .a2
    inc rdi
    jmp .a1
.a2: mov rdx, rdi
    sub rdx, rsi
    jmp .name

; --- %push nome / %pop / %repl nome
pd_push:
    mov rax, [nctx]
    cmp rax, 127
    jae pd_bad
    mov rcx, [pp_unique]
    mov [ctxnum + rax * 8], rcx
    inc qword [pp_unique]
    inc qword [nctx]
    jmp directive.out
pd_pop:
    cmp qword [nctx], 0
    je pd_bad
    dec qword [nctx]
    jmp directive.out
pd_repl:
    jmp directive.out

pd_error:
    mov rdi, r12
    mov rsi, r13
    sub rsi, r12
    call expand_line
    lea rdi, [pl_out]
    xor esi, esi
    call buf_byte
    mov rdi, [pl_out + BUF_PTR]
    call pp_error
    jmp directive.out

pd_ignore:
    jmp directive.out

pd_bad:
    lea rdi, [e_ppsyntax]
    call pp_error
    jmp directive.out

; pp_name: nome dopo la direttiva -> r14, r15; CF = manca
pp_name:
    mov r14, r12
.l: cmp r12, r13
    jae .e
    movzx eax, byte [r12]
    test byte [cclass + rax], CC_IDC
    jnz .n
    cmp al, '%'                 ; %$nome gia' sostituito; altri % no
    jne .e
.n: inc r12
    jmp .l
.e: mov r15, r12
    sub r15, r14
    jz .bad
    call directive.skipsp
    clc
    ret
.bad:
    stc
    ret

; pp_dec -> rax: numero decimale in r12
pp_dec:
    xor eax, eax
.l: cmp r12, r13
    jae .e
    movzx ecx, byte [r12]
    sub ecx, '0'
    cmp ecx, 9
    ja .e
    imul rax, rax, 10
    add rax, rcx
    inc r12
    jmp .l
.e: ret

; pp_eval: espande e valuta il resto della riga -> rax, CF = errore
pp_eval:
    mov rdi, r12
    mov rsi, r13
    sub rsi, r12
    call expand_line
    mov rdi, [pl_out + BUF_PTR]
    mov rsi, rdi
    add rsi, [pl_out + BUF_LEN]
    call lex_set
    call lex_next
    mov qword [ex_err], 0
    lea rdi, [ev_tmp2]
    call expr
    cmp qword [ex_err], 0
    jne .err
    cmp qword [tok], T_EOL
    jne .junk
    mov rax, [ev_tmp2 + EV_VAL]
    clc
    ret
.junk:
    lea rax, [e_ppsyntax]
    mov [ex_err], rax
.err:
    mov rdi, [ex_err]
    call pp_error
    stc
    ret

; sm_store: macro di una riga r14/r15 = nome, [r12, r13) = corpo, sm_npar, sm_pnames
sm_store:
    push rbx
    ; corpo con i parametri codificati
    mov qword [pl_tmp + BUF_LEN], 0
    mov rsi, r12
.l: cmp rsi, r13
    jae .e
    movzx eax, byte [rsi]
    cmp qword [sm_npar], 0
    jle .c
    test byte [cclass + rax], CC_IDS
    jz .c
    ; identificatore: e' un parametro?
    mov rdi, rsi
.i: inc rdi
    cmp rdi, r13
    jae .i2
    movzx ecx, byte [rdi]
    test byte [cclass + rcx], CC_IDC
    jnz .i
.i2:
    mov rdx, rdi
    sub rdx, rsi
    xor ebx, ebx
.pf: cmp rbx, [sm_npar]
    jae .notp
    mov rcx, rbx
    shl rcx, 4
    cmp rdx, [sm_pnames + rcx + 8]
    jne .pn
    push rsi
    push rdi
    push rdx
    mov rdi, [sm_pnames + rcx]
    call memeq
    pop rdx
    pop rdi
    pop rsi
    je .isp
.pn: inc rbx
    jmp .pf
.isp:
    push rdi
    lea rdi, [pl_tmp]
    mov esi, 1
    call buf_byte
    lea rdi, [pl_tmp]
    lea esi, [rbx + 1]
    call buf_byte
    pop rsi
    jmp .l
.notp:
    push rdi
    lea rdi, [pl_tmp]
    call buf_put
    pop rsi
    jmp .l
.c: push rsi
    lea rdi, [pl_tmp]
    mov esi, eax
    call buf_byte
    pop rsi
    inc rsi
    jmp .l
.e:
    ; cerca o crea la voce
    mov rdi, r14
    mov rsi, r15
    call sm_find
    test rax, rax
    jnz .have
    mov edi, SM_SIZE
    call alloc
    mov rbx, rax
    lea rdi, [r15 + 1]
    call alloc
    mov [rbx + HE_NAME], rax
    mov [rbx + HE_LEN], r15
    mov rdi, rax
    mov rsi, r14
    mov rdx, r15
    call memcpy
    mov rdi, r14
    mov rsi, r15
    call hash
    mov [rbx + HE_HASH], rax
    lea rdi, [smtab]
    mov rsi, rbx
    call ht_add
    mov rax, rbx
.have:
    mov rbx, rax
    mov rax, [sm_npar]
    mov [rbx + SM_NPAR], rax
    mov rdi, [pl_tmp + BUF_LEN]
    mov [rbx + SM_BLEN], rdi
    inc rdi
    call alloc
    mov [rbx + SM_BODY], rax
    mov rdi, rax
    mov rsi, [pl_tmp + BUF_PTR]
    mov rdx, [pl_tmp + BUF_LEN]
    call memcpy
    pop rbx
    ret

; sm_store_num(rax): r14/r15 = nome, corpo = il numero in decimale
sm_store_num:
    mov qword [pl_lab2 + BUF_LEN], 0
    lea rdi, [pl_lab2]
    mov rsi, rax
    call buf_dec
    mov r12, [pl_lab2 + BUF_PTR]
    mov r13, r12
    add r13, [pl_lab2 + BUF_LEN]
    mov qword [sm_npar], -1
    jmp sm_store

; do_cond: ebx = PD_IF..PD_ENDIF
do_cond:
    cmp ebx, PD_ENDIF
    je .endif
    cmp ebx, PD_ELSE
    je .else
    cmp ebx, PD_ELIF
    jae .elif
    ; %if...: nuovo livello
    mov rax, [ncond]
    cmp rax, 1000
    jae .deep
    inc qword [ncond]
    test rax, rax
    jz .eval
    cmp byte [condst + rax - 1], C_ACTIVE
    je .eval
    mov byte [condst + rax], C_SKIPALL
    ret
.eval:
    push rax
    call cond_value             ; ebx = tipo -> eax 0/1
    pop rcx
    mov byte [condst + rcx], C_SEEK
    test eax, eax
    jz .r
    mov byte [condst + rcx], C_ACTIVE
.r: ret
.elif:
    mov rax, [ncond]
    test rax, rax
    jz .stray
    movzx ecx, byte [condst + rax - 1]
    cmp ecx, C_ACTIVE
    je .todone
    cmp ecx, C_SEEK
    jne .r
    sub ebx, PD_ELIF - PD_IF    ; %elif -> %if, %elifdef -> %ifdef
    push rax
    call cond_value
    pop rcx
    test eax, eax
    jz .r
    mov byte [condst + rcx - 1], C_ACTIVE
    ret
.todone:
    mov byte [condst + rax - 1], C_DONE
    ret
.else:
    mov rax, [ncond]
    test rax, rax
    jz .stray
    movzx ecx, byte [condst + rax - 1]
    cmp ecx, C_ACTIVE
    je .todone
    cmp ecx, C_SEEK
    jne .r
    mov byte [condst + rax - 1], C_ACTIVE
    ret
.endif:
    cmp qword [ncond], 0
    je .stray
    dec qword [ncond]
    ret
.stray:
    lea rdi, [e_stray]
    jmp pp_error
.deep:
    lea rdi, [e_deep]
    jmp die

; cond_value(ebx = PD_IF / PD_IFDEF / PD_IFNDEF / PD_IFIDN / PD_IFIDNI / PD_IFNIDN / PD_IFMACRO) -> eax
cond_value:
    cmp ebx, PD_IF
    je .if
    cmp ebx, PD_IFDEF
    je .ifdef
    cmp ebx, PD_IFNDEF
    je .ifndef
    cmp ebx, PD_IFMACRO
    je .ifmacro
    ; %ifidn a, b: confronto del testo espanso (senza spazi ai lati)
    mov rdi, r12
    mov rsi, r13
    sub rsi, r12
    call expand_line
    mov rdi, [pl_out + BUF_PTR]
    mov rsi, rdi
    add rsi, [pl_out + BUF_LEN]
    push rbx
    call split_args
    pop rbx
    cmp rax, 2
    jne .no
    mov rdx, [argv_tmp + 8]
    cmp rdx, [argv_tmp + 24]
    jne .ne
    mov rdi, [argv_tmp]
    mov rsi, [argv_tmp + 16]
    cmp ebx, PD_IFIDNI
    je .ci
    call memeq
    jmp .eq
.ci: call streq_ci
.eq: sete al
    movzx eax, al
    jmp .neg
.ne: xor eax, eax
.neg:
    cmp ebx, PD_IFNIDN
    jne .ret
    xor eax, 1
.ret:
    ret
.no: xor eax, eax
    ret
.if:
    call pp_eval
    jc .no
    test rax, rax
    setnz al
    movzx eax, al
    ret
.ifdef:
    call pp_name
    jc .no
    mov rdi, r14
    mov rsi, r15
    call sm_find
    test rax, rax
    setnz al
    movzx eax, al
    ret
.ifndef:
    call .ifdef
    xor eax, 1
    ret
.ifmacro:
    call pp_name
    jc .no
    mov rdi, r14
    mov rsi, r15
    call hash
    mov rcx, rax
    lea rdi, [mmtab]
    mov rsi, r14
    mov rdx, r15
    call ht_find
    test rax, rax
    setnz al
    movzx eax, al
    ret

; ---------------------------------------------------------------------------
; try_mmacro: pl_out e' una chiamata di macro? (anche dopo "etichetta:")
; CF = si' (cornice aperta; l'eventuale etichetta va in pending)
try_mmacro:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, [pl_out + BUF_PTR]
    mov r13, r12
    add r13, [pl_out + BUF_LEN]
    xor r15d, r15d              ; fine dell'etichetta (0 = nessuna)
    call .word
    jc .no
    call .lookup
    test rax, rax
    jnz .found
    ; etichetta: macro
    cmp r12, r13
    jae .no
    cmp byte [r12], ':'
    jne .no
    inc r12
    mov r15, r12
    call .word
    jc .no
    call .lookup
    test rax, rax
    jz .no
.found:
    mov rbx, rax
    ; argomenti: da r12 alla fine
    mov rdi, r12
    mov rsi, r13
    call split_margs            ; argv_tmp, rax = quanti
    mov r14, rax
    ; sceglie la definizione giusta per il numero di argomenti
    mov rax, rbx
.ch: test rax, rax
    jz .no
    cmp r14, [rax + MM_MIN]
    jl .chn
    cmp qword [rax + MM_MAX], -1
    je .ok
    cmp r14, [rax + MM_MAX]
    jle .ok
    cmp qword [rax + MM_GREEDY], 0
    jne .greedy
.chn:
    mov rax, [rax + MM_NEXT]
    jmp .ch
.greedy:                        ; gli argomenti in piu' vanno nell'ultimo
    mov rcx, [rax + MM_MAX]
    test rcx, rcx
    jz .chn
    dec rcx
    shl rcx, 4
    mov rdx, r14
    dec rdx
    shl rdx, 4
    mov rsi, [argv_tmp + rdx]
    add rsi, [argv_tmp + rdx + 8]
    sub rsi, [argv_tmp + rcx]
    mov [argv_tmp + rcx + 8], rsi
    mov r14, [rax + MM_MAX]
.ok:
    mov rbx, rax
    ; etichetta davanti: riga a parte
    test r15, r15
    jz .nolab
    mov qword [pl_lab + BUF_LEN], 0
    lea rdi, [pl_lab]
    mov rsi, [pl_out + BUF_PTR]
    mov rdx, r15
    sub rdx, rsi
    call buf_put
    mov qword [pending], 1
.nolab:
    ; predefiniti: completa fino al massimo
    mov rax, [rbx + MM_MAX]
    cmp rax, r14
    jle .nodef
    cmp qword [rbx + MM_DLEN], 0
    je .nodef
    push r14
    mov rdi, [rbx + MM_DEFS]
    mov rsi, rdi
    add rsi, [rbx + MM_DLEN]
    ; split_args scrive da argv_tmp[0]: si spostano gli argomenti veri
    sub rsp, 4096
    mov rdi, rsp
    lea rsi, [argv_tmp]
    mov rdx, r14
    shl rdx, 4
    call memcpy
    mov rdi, [rbx + MM_DEFS]
    mov rsi, rdi
    add rsi, [rbx + MM_DLEN]
    call split_margs
    mov r8, rax                 ; quanti predefiniti
    ; argv finale: veri + predefiniti[n - min ...]
    mov rcx, [rsp + 4096]       ; r14
    mov rdx, rcx
    sub rdx, [rbx + MM_MIN]     ; indice nei predefiniti
    ; sposta i predefiniti in coda
    lea rdi, [argv_tmp]
.dl: mov rax, rcx
    cmp rax, [rbx + MM_MAX]
    jge .dle
    cmp rdx, r8
    jge .dle
    mov r9, rdx
    shl r9, 4
    mov r10, [argv_tmp + r9]
    mov r11, [argv_tmp + r9 + 8]
    mov r9, rcx
    shl r9, 4
    mov [rsp + r9], r10
    mov [rsp + r9 + 8], r11
    inc rcx
    inc rdx
    jmp .dl
.dle:
    mov [rsp + 4096], rcx
    lea rdi, [argv_tmp]
    mov rsi, rsp
    mov rdx, rcx
    shl rdx, 4
    call memcpy
    add rsp, 4096
    pop r14
.nodef:
    ; cornice della macro: copia degli argomenti (puntano in pl_out: si copiano i testi)
    mov rdi, r14
    shl rdi, 4
    add rdi, 16
    call alloc
    mov r15, rax
    xor ecx, ecx
.cp: cmp rcx, r14
    jae .cpe
    push rcx
    mov rdx, rcx
    shl rdx, 4
    mov rdi, [argv_tmp + rdx + 8]
    push rdx
    inc rdi
    call alloc
    pop rdx
    mov [r15 + rdx], rax
    mov rcx, [argv_tmp + rdx + 8]
    mov [r15 + rdx + 8], rcx
    mov rdi, rax
    mov rsi, [argv_tmp + rdx]
    mov rdx, rcx
    call memcpy
    pop rcx
    inc rcx
    jmp .cp
.cpe:
    cmp qword [rbx + MM_BLEN], 0
    je .empty
    call push_frame
    mov qword [rax + FR_TYPE], FT_MACRO
    mov rcx, [rbx + MM_BODY]
    mov [rax + FR_P], rcx
    mov [rax + FR_BUF], rcx
    add rcx, [rbx + MM_BLEN]
    mov [rax + FR_E], rcx
    mov [rax + FR_ARGS], r15
    mov [rax + FR_NARGS], r14
    mov rcx, [pp_unique]
    mov [rax + FR_UNIQ], rcx
.empty:
    inc qword [pp_unique]
    stc
    jmp .out
.no:
    clc
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.word:                          ; salta spazi, r14 = inizio, r12 = fine della parola
    cmp r12, r13
    jae .wn
    movzx eax, byte [r12]
    test byte [cclass + rax], CC_SP
    jz .w1
    inc r12
    jmp .word
.w1:
    mov r14, r12
.w2: cmp r12, r13
    jae .w3
    movzx eax, byte [r12]
    test byte [cclass + rax], CC_IDC
    jz .w3
    inc r12
    jmp .w2
.w3: cmp r12, r14
    je .wn
    clc
    ret
.wn: stc
    ret
.lookup:                        ; [r14, r12) nella tabella delle macro
    mov rdi, r14
    mov rsi, r12
    sub rsi, r14
    call hash
    mov rcx, rax
    lea rdi, [mmtab]
    mov rsi, r14
    mov rdx, r12
    sub rdx, r14
    jmp ht_find

; split_margs(rdi, rsi = fine) -> argv_tmp, rax: argomenti di una macro di piu' righe
; (virgole al livello zero delle graffe, le graffe esterne si tolgono)
split_margs:
    push rbx
    push r12
    push r13
    xor ebx, ebx
    mov r13, rsi
    ; salta gli spazi iniziali: niente = zero argomenti
.s0: cmp rdi, r13
    jae .out
    movzx eax, byte [rdi]
    test byte [cclass + rax], CC_SP
    jz .start
    inc rdi
    jmp .s0
.start:
    mov r12, rdi
    xor r8d, r8d                ; graffe
.l: cmp rdi, r13
    jae .last
    movzx eax, byte [rdi]
    cmp al, "'"
    je .q
    cmp al, '"'
    je .q
    cmp al, '`'
    je .q
    cmp al, '{'
    je .open
    cmp al, '}'
    je .close
    cmp al, ','
    jne .n
    test r8d, r8d
    jnz .n
    call split_args.put
    call .unbrace
    inc rdi
    mov r12, rdi
    jmp .l
.open: inc r8d
    jmp .n
.close: dec r8d
.n: inc rdi
    jmp .l
.q: inc rdi
.q1: cmp rdi, r13
    jae .last
    cmp [rdi], al
    je .n
    inc rdi
    jmp .q1
.last:
    call split_args.put
    call .unbrace
.out:
    mov rax, rbx
    pop r13
    pop r12
    pop rbx
    ret
.unbrace:                       ; {...} -> ...
    mov rcx, rbx
    dec rcx
    shl rcx, 4
    mov rsi, [argv_tmp + rcx]
    mov rdx, [argv_tmp + rcx + 8]
    cmp rdx, 2
    jb .ur
    cmp byte [rsi], '{'
    jne .ur
    cmp byte [rsi + rdx - 1], '}'
    jne .ur
    inc rsi
    sub rdx, 2
    mov [argv_tmp + rcx], rsi
    mov [argv_tmp + rcx + 8], rdx
.ur: ret

; count_std: le direttive che in NASM sono macro standard consumano un numero
; per le etichette %%x (align e alignb due)
count_std:
    mov rdi, [pl_out + BUF_PTR]
    mov rsi, rdi
    add rsi, [pl_out + BUF_LEN]
    call lex_set
    call lex_next
    cmp qword [tok], T_ID
    jne .r
    mov rdi, [tk_p]
    mov rsi, [tk_n]
    call kw_lookup
    test rax, rax
    jnz .kw
    ; etichetta: guarda la parola dopo
    call lex_next
    cmp qword [tok], ':'
    jne .r1
    call lex_next
.r1: cmp qword [tok], T_ID
    jne .r
    mov rdi, [tk_p]
    mov rsi, [tk_n]
    call kw_lookup
    test rax, rax
    jz .r
.kw:
    cmp byte [rax + KW_KIND], K_DIR
    jne .r
    movzx ecx, byte [rax + KW_P1]
    cmp ecx, DR_ORG
    je .r
    cmp ecx, DR_SECTALIGN
    je .one
    cmp ecx, DR_IGNORE
    je .r
    inc qword [pp_unique]
    cmp ecx, DR_ALIGN
    je .one
    cmp ecx, DR_ALIGNB
    jne .r
.one:
    inc qword [pp_unique]
.r: ret

; pp_define_cmd(rdi = "nome=valore" C): -D
pp_define_cmd:
    push r12
    push r13
    push r14
    push r15
    push rbx
    mov r14, rdi
    mov r12, rdi
.l: mov al, [r12]
    test al, al
    jz .noval
    cmp al, '='
    je .val
    inc r12
    jmp .l
.noval:
    mov r15, r12
    sub r15, r14
    mov r13, r12
    jmp .st
.val:
    mov r15, r12
    sub r15, r14
    inc r12
    mov rdi, r12
    call strlen
    lea r13, [r12 + rax]
.st:
    mov qword [sm_npar], -1
    call sm_store
    pop rbx
    pop r15
    pop r14
    pop r13
    pop r12
    ret

; tabella delle direttive: lunghezza, nome, numero
PD_DEFINE   equ 1
PD_XDEFINE  equ 2
PD_UNDEF    equ 3
PD_ASSIGN   equ 4
PD_MACRO    equ 5
PD_ENDMACRO equ 6
PD_REP      equ 7
PD_ENDREP   equ 8
PD_EXITREP  equ 9
PD_ROTATE   equ 10
PD_INCLUDE  equ 11
PD_PUSH     equ 12
PD_POP      equ 13
PD_REPL     equ 14
PD_ERROR    equ 15
PD_IGNORE   equ 16
PD_STRLEN   equ 17
PD_SUBSTR   equ 18
PD_DEFSTR   equ 19
PD_IF       equ 20              ; da qui i condizionali (stesso ordine per %elif...)
PD_IFDEF    equ 21
PD_IFNDEF   equ 22
PD_IFIDN    equ 23
PD_IFIDNI   equ 24
PD_IFNIDN   equ 25
PD_IFMACRO  equ 26
PD_ELIF     equ 27
PD_ELIFDEF  equ 28
PD_ELIFNDEF equ 29
PD_ELIFIDN  equ 30
PD_ELIFIDNI equ 31
PD_ELIFNIDN equ 32
PD_ELIFMACRO equ 33
PD_ELSE     equ 34
PD_ENDIF    equ 35

section .rodata
alignb 8
pd_handlers:
    dq pd_define, pd_xdefine, pd_undef, pd_assign, pd_macro, pd_endmacro, pd_rep, pd_endrep
    dq pd_exitrep, pd_rotate, pd_include, pd_push, pd_pop, pd_repl, pd_error, pd_ignore
    dq pd_strlen, pd_substr, pd_defstr
%macro PDIR 2
  db %%e - %%s
%%s: db %1
%%e: db %2
%endmacro
dirtab:
    PDIR "define", PD_DEFINE
    PDIR "idefine", PD_DEFINE
    PDIR "xdefine", PD_XDEFINE
    PDIR "ixdefine", PD_XDEFINE
    PDIR "undef", PD_UNDEF
    PDIR "assign", PD_ASSIGN
    PDIR "iassign", PD_ASSIGN
    PDIR "macro", PD_MACRO
    PDIR "imacro", PD_MACRO
    PDIR "endmacro", PD_ENDMACRO
    PDIR "endm", PD_ENDMACRO
    PDIR "rep", PD_REP
    PDIR "endrep", PD_ENDREP
    PDIR "exitrep", PD_EXITREP
    PDIR "rotate", PD_ROTATE
    PDIR "include", PD_INCLUDE
    PDIR "push", PD_PUSH
    PDIR "pop", PD_POP
    PDIR "repl", PD_REPL
    PDIR "error", PD_ERROR
    PDIR "fatal", PD_ERROR
    PDIR "warning", PD_IGNORE
    PDIR "line", PD_IGNORE
    PDIR "use", PD_IGNORE
    PDIR "pragma", PD_IGNORE
    PDIR "strlen", PD_STRLEN
    PDIR "substr", PD_SUBSTR
    PDIR "defstr", PD_DEFSTR
    PDIR "if", PD_IF
    PDIR "ifdef", PD_IFDEF
    PDIR "ifndef", PD_IFNDEF
    PDIR "ifidn", PD_IFIDN
    PDIR "ifidni", PD_IFIDNI
    PDIR "ifnidn", PD_IFNIDN
    PDIR "ifmacro", PD_IFMACRO
    PDIR "elif", PD_ELIF
    PDIR "elifdef", PD_ELIFDEF
    PDIR "elifndef", PD_ELIFNDEF
    PDIR "elifidn", PD_ELIFIDN
    PDIR "elifidni", PD_ELIFIDNI
    PDIR "elifnidn", PD_ELIFNIDN
    PDIR "elifmacro", PD_ELIFMACRO
    PDIR "else", PD_ELSE
    PDIR "endif", PD_ENDIF
    db 0
s_dotdotat: db "..@"
s_nolist:   db ".nolist"
m_error:    db "errore: ", 0
e_deep:     db "troppi livelli annidati (include, macro o %if)", 0
e_unterminated: db "%macro o %rep senza fine", 0
e_ppdir:    db "direttiva del preprocessore sconosciuta", 0
e_ppsyntax: db "errore di sintassi nella direttiva", 0
e_endmacro: db "%endmacro senza %macro", 0
e_endrep:   db "%endrep senza %rep", 0
e_include:  db "%include: file non trovato", 0
e_stray:    db "%else, %elif o %endif senza %if", 0

section .bss
alignb 8
sm_npar:    resq 1
sm_pnames:  resq 32
pl_lab2:    resq 3
section .text
