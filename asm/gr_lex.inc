; =============================================================================
;  gr_lex.inc - gracida: lettura dei simboli (token) di una riga.
;  Il cursore e' [lx_p, lx_e); lex_next mette in [tok] il tipo del token
;  successivo, in tk_p/tk_n dove sta nel testo, in tk_v il valore (numeri,
;  costanti carattere), in tk_s/tk_sn il contenuto delle stringhe.
; =============================================================================

T_EOL   equ 0
T_ID    equ 1
T_NUM   equ 2
T_STR   equ 3
T_FLT   equ 4
T_HERE  equ 5               ; $
T_BASE  equ 6               ; $$
T_SHL   equ 0x80            ; <<  (anche <<<)
T_SHR   equ 0x81            ; >>
T_SAR   equ 0x82            ; >>>
T_SDIV  equ 0x83            ; //
T_SMOD  equ 0x84            ; %%
T_EQ    equ 0x85            ; == (anche =)
T_NE    equ 0x86            ; != <>
T_LE    equ 0x87
T_GE    equ 0x88
T_LAND  equ 0x89
T_LOR   equ 0x8A
T_LXOR  equ 0x8B
T_CMP3  equ 0x8C            ; <=>
T_BAD   equ 0xFF

; classi dei caratteri
CC_IDS  equ 1               ; puo' iniziare un identificatore
CC_IDC  equ 2               ; puo' stare dentro un identificatore
CC_DIG  equ 4
CC_SP   equ 8
CC_HEX  equ 16

section .rodata
cclass:
%assign c 0
%rep 256
  %assign v 0
  %if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || c == '.' || c == '?' || c == '@'
    %assign v v | CC_IDS | CC_IDC
  %endif
  %if c >= '0' && c <= '9'
    %assign v v | CC_IDC | CC_DIG | CC_HEX
  %endif
  %if c == '$' || c == '#' || c == '~'
    %assign v v | CC_IDC
  %endif
  %if (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
    %assign v v | CC_HEX
  %endif
  %if c == ' ' || c == 9 || c == 13 || c == 12 || c == 11
    %assign v v | CC_SP
  %endif
  db v
  %assign c c + 1
%endrep

section .bss
alignb 8
lx_p:       resq 1
lx_e:       resq 1
tok:        resq 1
tk_p:       resq 1
tk_n:       resq 1
tk_v:       resq 1
tk_s:       resq 1
tk_sn:      resq 1
tk_q:       resq 1              ; carattere di virgolette della stringa
strtmp:     resb 4096           ; stringhe `...` con le sequenze di escape risolte

section .text

; lex_set(rdi = inizio, rsi = fine)
lex_set:
    mov [lx_p], rdi
    mov [lx_e], rsi
    ret

; lex_skipsp: salta spazi; al = carattere successivo (0 a fine riga)
lex_skipsp:
    mov rsi, [lx_p]
    mov rdx, [lx_e]
.l: cmp rsi, rdx
    jae .end
    movzx eax, byte [rsi]
    test byte [cclass + rax], CC_SP
    jz .out
    inc rsi
    jmp .l
.end:
    xor eax, eax
.out:
    mov [lx_p], rsi
    ret

; lex_next -> eax = [tok]
lex_next:
    push rbx
    call lex_skipsp
    mov rsi, [lx_p]
    mov [tk_p], rsi
    mov qword [tk_n], 0
    test eax, eax
    jz .eol
    cmp al, ';'
    je .eol
    test byte [cclass + rax], CC_DIG
    jnz .num
    cmp al, '$'
    je .dollar
    test byte [cclass + rax], CC_IDS
    jnz .id
    cmp al, "'"
    je .str
    cmp al, '"'
    je .str
    cmp al, '`'
    je .bstr
    ; operatori
    lea rdi, [rsi + 1]
    mov rdx, [lx_e]
    xor ecx, ecx                ; carattere dopo (0 se non c'e')
    cmp rdi, rdx
    jae .h1
    movzx ecx, byte [rdi]
.h1:
    xor r8d, r8d
    cmp rdi, rdx
    jae .h2
    lea r9, [rdi + 1]
    cmp r9, rdx
    jae .h2
    movzx r8d, byte [rdi + 1]
.h2:
    mov ebx, eax                ; tipo = il carattere
    mov r9d, 1                  ; lunghezza
    cmp al, '<'
    jne .n_lt
    cmp cl, '<'
    jne .lt2
    mov ebx, T_SHL
    mov r9d, 2
    cmp r8b, '<'
    jne .op
    mov r9d, 3
    jmp .op
.lt2:
    cmp cl, '='
    jne .lt3
    mov ebx, T_LE
    mov r9d, 2
    cmp r8b, '>'
    jne .op
    mov ebx, T_CMP3
    mov r9d, 3
    jmp .op
.lt3:
    cmp cl, '>'
    jne .op
    mov ebx, T_NE
    mov r9d, 2
    jmp .op
.n_lt:
    cmp al, '>'
    jne .n_gt
    cmp cl, '>'
    jne .gt2
    mov ebx, T_SHR
    mov r9d, 2
    cmp r8b, '>'
    jne .op
    mov ebx, T_SAR
    mov r9d, 3
    jmp .op
.gt2:
    cmp cl, '='
    jne .op
    mov ebx, T_GE
    mov r9d, 2
    jmp .op
.n_gt:
    cmp al, '='
    jne .n_eq
    mov ebx, T_EQ
    cmp cl, '='
    jne .op
    mov r9d, 2
    jmp .op
.n_eq:
    cmp al, '!'
    jne .n_ne
    cmp cl, '='
    jne .op
    mov ebx, T_NE
    mov r9d, 2
    jmp .op
.n_ne:
    cmp al, '/'
    jne .n_div
    cmp cl, '/'
    jne .op
    mov ebx, T_SDIV
    mov r9d, 2
    jmp .op
.n_div:
    cmp al, '%'
    jne .n_mod
    cmp cl, '%'
    jne .op
    mov ebx, T_SMOD
    mov r9d, 2
    jmp .op
.n_mod:
    cmp al, '&'
    jne .n_and
    cmp cl, '&'
    jne .op
    mov ebx, T_LAND
    mov r9d, 2
    jmp .op
.n_and:
    cmp al, '|'
    jne .n_or
    cmp cl, '|'
    jne .op
    mov ebx, T_LOR
    mov r9d, 2
    jmp .op
.n_or:
    cmp al, '^'
    jne .op
    cmp cl, '^'
    jne .op
    mov ebx, T_LXOR
    mov r9d, 2
.op:
    mov [tk_n], r9
    add rsi, r9
    mov [lx_p], rsi
    mov eax, ebx
    jmp .ret

.eol:
    mov rax, [lx_e]
    mov [lx_p], rax
    xor eax, eax
    jmp .ret

.dollar:                        ; $, $$, $nome, $0ff (esadecimale)
    lea rdi, [rsi + 1]
    mov rdx, [lx_e]
    cmp rdi, rdx
    jae .here
    movzx ecx, byte [rdi]
    cmp cl, '$'
    je .base
    test byte [cclass + rcx], CC_DIG
    jnz .dhex
    test byte [cclass + rcx], CC_IDC
    jnz .id                     ; $nome: un simbolo (il $ resta nel testo)
.here:
    mov qword [tk_n], 1
    mov [lx_p], rdi
    mov eax, T_HERE
    jmp .ret
.base:
    mov qword [tk_n], 2
    inc rdi
    mov [lx_p], rdi
    mov eax, T_BASE
    jmp .ret
.dhex:                          ; $0ff: come 0x0ff
    mov rdi, rsi
    inc rdi
    call scan_word
    mov [lx_p], rax
    sub rax, [tk_p]
    mov [tk_n], rax
    mov rdi, [tk_p]
    inc rdi
    mov rsi, [lx_p]
    mov edx, 16
    call parse_digits
    jc .bad
    mov [tk_v], rax
    mov eax, T_NUM
    jmp .ret

.id:
    mov rdi, rsi
    inc rdi
    call scan_word
    mov [lx_p], rax
    sub rax, [tk_p]
    mov [tk_n], rax
    mov eax, T_ID
    jmp .ret

.num:
    call lex_number
    jmp .ret

.str:                           ; '...' o "...": niente escape
    mov ebx, eax
    mov [tk_q], rax
    lea rdi, [rsi + 1]
    mov [tk_s], rdi
    mov rdx, [lx_e]
.sl:
    cmp rdi, rdx
    jae .bad                    ; stringa non chiusa
    cmp [rdi], bl
    je .se
    inc rdi
    jmp .sl
.se:
    mov rax, rdi
    sub rax, [tk_s]
    mov [tk_sn], rax
    inc rdi
    mov [lx_p], rdi
    sub rdi, rsi
    mov [tk_n], rdi
    call str_value
    mov eax, T_STR
    jmp .ret

.bstr:                          ; `...` con escape come in C
    mov qword [tk_q], '`'
    lea rdi, [rsi + 1]
    lea r8, [strtmp]
    mov [tk_s], r8
    mov rdx, [lx_e]
.bl:
    cmp rdi, rdx
    jae .bad
    movzx eax, byte [rdi]
    inc rdi
    cmp al, '`'
    je .be
    cmp al, '\'
    jne .bput
    cmp rdi, rdx
    jae .bad
    movzx eax, byte [rdi]
    inc rdi
    cmp al, 'n'
    jne .b1
    mov al, 10
    jmp .bput
.b1: cmp al, 't'
    jne .b2
    mov al, 9
    jmp .bput
.b2: cmp al, 'r'
    jne .b3
    mov al, 13
    jmp .bput
.b3: cmp al, '0'
    jb .b4
    cmp al, '7'
    ja .b4
    sub al, '0'                 ; ottale: fino a tre cifre
    mov ecx, 2
.bo: cmp rdi, rdx
    jae .bput
    movzx r9d, byte [rdi]
    sub r9d, '0'
    cmp r9d, 7
    ja .bput
    shl eax, 3
    add eax, r9d
    inc rdi
    dec ecx
    jnz .bo
    jmp .bput
.b4: cmp al, 'x'
    jne .b5
    xor eax, eax
    mov ecx, 2
.bx: cmp rdi, rdx
    jae .bput
    movzx r9d, byte [rdi]
    test byte [cclass + r9], CC_HEX
    jz .bput
    or r9d, 0x20
    sub r9d, '0'
    cmp r9d, 9
    jbe .bx2
    sub r9d, 'a' - '0' - 10
.bx2:
    shl eax, 4
    add eax, r9d
    inc rdi
    dec ecx
    jnz .bx
    jmp .bput
.b5: cmp al, 'a'
    jne .b6
    mov al, 7
    jmp .bput
.b6: cmp al, 'b'
    jne .b7
    mov al, 8
    jmp .bput
.b7: cmp al, 'e'
    jne .b8
    mov al, 27
    jmp .bput
.b8: cmp al, 'f'
    jne .b9
    mov al, 12
    jmp .bput
.b9: cmp al, 'v'
    jne .bput
    mov al, 11
.bput:
    mov [r8], al
    inc r8
    jmp .bl
.be:
    sub r8, [tk_s]
    mov [tk_sn], r8
    mov [lx_p], rdi
    sub rdi, rsi
    mov [tk_n], rdi
    call str_value
    mov eax, T_STR
    jmp .ret

.bad:
    mov rax, [lx_e]
    mov [lx_p], rax
    mov eax, T_BAD
.ret:
    mov [tok], rax
    pop rbx
    ret

; str_value: tk_v = i primi 8 byte della stringa, little endian
str_value:
    xor eax, eax
    mov rcx, [tk_sn]
    cmp rcx, 8
    jbe .ok
    mov ecx, 8
.ok:
    mov rsi, [tk_s]
.l: test rcx, rcx
    jz .e
    dec rcx
    shl rax, 8
    mov al, [rsi + rcx]
    jmp .l
.e: mov [tk_v], rax
    ret

; scan_word(rdi = posizione) -> rax = fine dei caratteri di identificatore
scan_word:
    mov rdx, [lx_e]
    mov rax, rdi
.l: cmp rax, rdx
    jae .e
    movzx ecx, byte [rax]
    test byte [cclass + rcx], CC_IDC
    jz .e
    inc rax
    jmp .l
.e: ret

; lex_number: numero intero o in virgola mobile da [lx_p]
lex_number:
    push rbx
    push r12
    mov rsi, [lx_p]
    mov rdx, [lx_e]
    mov rdi, rsi
    xor ebx, ebx                ; 1 = ha un punto o un esponente
.l: cmp rdi, rdx
    jae .end
    movzx eax, byte [rdi]
    cmp al, '.'
    je .dot
    test byte [cclass + rax], CC_IDC
    jz .end
    or al, 0x20
    cmp al, 'e'
    jne .nx
    ; esponente con segno: 1e-5 (non per 0x..., ne' per numeri che finiscono con h)
    lea rcx, [rdi + 1]
    cmp rcx, rdx
    jae .nx
    movzx ecx, byte [rcx]
    cmp cl, '+'
    je .sign
    cmp cl, '-'
    jne .nx
.sign:
    movzx ecx, byte [rsi + 1]
    or cl, 0x20
    cmp cl, 'x'
    je .nx                      ; 0x1e+5 = 0x1e + 5
    mov ebx, 1
    add rdi, 2
    jmp .l
.dot:
    mov ebx, 1
.nx:
    inc rdi
    jmp .l
.end:
    mov [lx_p], rdi
    mov rax, rdi
    sub rax, rsi
    mov [tk_n], rax
    test ebx, ebx
    jnz .flt
    ; intero: prefissi 0x 0h 0b 0y 0o 0q 0d 0t, suffissi h b y o q d t
    mov r12, rdi                ; fine
    lea rax, [rsi + 2]
    cmp rax, r12
    ja .suff
    cmp byte [rsi], '0'
    jne .suff
    movzx eax, byte [rsi + 1]
    or al, 0x20
    mov edx, 16
    cmp al, 'x'
    je .pre
    cmp al, 'h'
    je .pre
    mov edx, 2
    cmp al, 'b'
    je .preb
    cmp al, 'y'
    je .pre
    mov edx, 8
    cmp al, 'o'
    je .pre
    cmp al, 'q'
    je .pre
    mov edx, 10
    cmp al, 'd'
    je .pre
    cmp al, 't'
    je .pre
    jmp .suff
.preb:                          ; 0b1010, ma 0bh e' esadecimale
    movzx eax, byte [r12 - 1]
    or al, 0x20
    cmp al, 'h'
    je .suff
.pre:
    lea rdi, [rsi + 2]
    mov rsi, r12
    call parse_digits
    jc .bad
    jmp .ok
.suff:
    movzx eax, byte [r12 - 1]
    or al, 0x20
    mov rdi, rsi
    lea rsi, [r12 - 1]
    mov edx, 16
    cmp al, 'h'
    je .sx
    mov edx, 2
    cmp al, 'b'
    je .sx
    cmp al, 'y'
    je .sx
    mov edx, 8
    cmp al, 'q'
    je .sx
    cmp al, 'o'
    je .sx
    mov edx, 10
    cmp al, 'd'
    je .sx
    cmp al, 't'
    je .sx
    mov rsi, r12
.sx:
    call parse_digits
    jc .bad
.ok:
    mov [tk_v], rax
    mov eax, T_NUM
    jmp .out
.flt:
    mov eax, T_FLT
    jmp .out
.bad:
    mov eax, T_BAD
.out:
    pop r12
    pop rbx
    ret

; parse_digits(rdi = inizio, rsi = fine, edx = base) -> rax, CF = errore
parse_digits:
    xor eax, eax
    mov r8d, edx
    cmp rdi, rsi
    jae .bad
.l: cmp rdi, rsi
    jae .ok
    movzx ecx, byte [rdi]
    inc rdi
    cmp cl, '_'
    je .l
    or ecx, 0x20
    sub ecx, '0'
    cmp ecx, 9
    jbe .d
    sub ecx, 'a' - '0' - 10
    cmp ecx, 10
    jb .bad
.d: cmp ecx, r8d
    jae .bad
    imul rax, r8
    add rax, rcx
    jmp .l
.ok:
    clc
    ret
.bad:
    stc
    ret
