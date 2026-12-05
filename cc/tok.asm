; =============================================================================
;  Rospo - tok.asm: dal testo ai token (pp-token, poi numeri e parole chiave)
; =============================================================================
bits 64
%include "rospo.inc"

extern cur_file, array_of

; classi dei caratteri
C_ID1   equ 1       ; inizio identificatore
C_ID2   equ 2       ; resto identificatore
C_DIG   equ 4
C_SPC   equ 8
C_PUN   equ 16
C_HEX   equ 32

section .data
ctab:
%assign i 0
%rep 256
  %assign v 0
  %if (i >= 'a' && i <= 'z') || (i >= 'A' && i <= 'Z') || i == '_' || i == '$' || i >= 128
    %assign v v | C_ID1 | C_ID2
  %endif
  %if i >= '0' && i <= '9'
    %assign v v | C_ID2 | C_DIG | C_HEX
  %endif
  %if (i >= 'a' && i <= 'f') || (i >= 'A' && i <= 'F')
    %assign v v | C_HEX
  %endif
  %if i == ' ' || i == 9 || i == 11 || i == 12 || i == 13
    %assign v v | C_SPC
  %endif
  %if (i >= 33 && i <= 47) || (i >= 58 && i <= 64) || (i >= 91 && i <= 96) || (i >= 123 && i <= 126)
    %if i != '$'
      %assign v v | C_PUN
    %endif
  %endif
  db v
  %assign i i+1
%endrep

punct3: db "<<=>>=..."
punct2: db "==!=<=>=->+=-=*=/=++--%=&=|=^=&&||<<>>##"
punct2_n equ ($ - punct2) / 2

kwlist:
    db "return",0,"if",0,"else",0,"for",0,"while",0,"int",0,"sizeof",0,"char",0
    db "struct",0,"union",0,"short",0,"long",0,"void",0,"typedef",0,"_Bool",0
    db "enum",0,"static",0,"goto",0,"break",0,"continue",0,"switch",0,"case",0
    db "default",0,"extern",0,"_Alignof",0,"_Alignas",0,"do",0,"signed",0
    db "unsigned",0,"const",0,"volatile",0,"auto",0,"register",0,"restrict",0
    db "__restrict",0,"__restrict__",0,"_Noreturn",0,"float",0,"double",0
    db "typeof",0,"asm",0,"_Thread_local",0,"__thread",0,"_Atomic",0
    db "__attribute__",0,"_Static_assert",0,"inline",0,"_Generic",0,"__label__",0
    db "_Complex",0,"__int128",0,"__auto_type",0
    db 0

section .bss
at_bol:     resq 1
has_space:  resq 1
kwmap:      resq 3
global file_no_ctr, input_files
file_no_ctr: resq 1
input_files: resq 3          ; StrArr di File*

section .text
global tokenize, tokenize_file, new_file, convert_pp_tokens, tokenize_string_literal
global read_escaped_char, parse_float, is_keyword_tok, ctab, new_token

; new_file(nome, numero, testo)
new_file:
    push rdi
    push rsi
    push rdx
    mov edi, FL_SIZE
    call alloc
    pop rdx
    pop rsi
    pop rdi
    mov [rax+FL_NAME], rdi
    mov [rax+FL_DISP], rdi
    mov [rax+FL_NO], rsi
    mov [rax+FL_TEXT], rdx
    mov qword [rax+FL_INCIDX], -1
    ret

; new_token(kind, inizio, fine)
new_token:
    push rdi
    push rsi
    push rdx
    mov edi, T_SIZE
    call alloc
    pop rdx
    pop rsi
    pop rdi
    mov [rax+T_KIND], rdi
    mov [rax+T_LOC], rsi
    sub rdx, rsi
    mov [rax+T_LEN], rdx
    mov rcx, [cur_file]
    mov [rax+T_FILE], rcx
    mov rcx, [rcx+FL_DISP]
    mov [rax+T_FNAME], rcx
    mov rcx, [at_bol]
    mov [rax+T_BOL], cl
    mov rcx, [has_space]
    mov [rax+T_SPACE], cl
    mov qword [at_bol], 0
    mov qword [has_space], 0
    ret

; read_escaped_char(p) (p dopo la barra) -> eax carattere, rdx posizione dopo
read_escaped_char:
    movzx eax, byte [rdi]
    cmp eax, '0'
    jb .nooct
    cmp eax, '7'
    ja .nooct
    sub eax, '0'
    inc rdi
    mov ecx, 2
.oct:
    movzx edx, byte [rdi]
    cmp edx, '0'
    jb .octd
    cmp edx, '7'
    ja .octd
    shl eax, 3
    lea eax, [eax+edx-'0']
    inc rdi
    dec ecx
    jnz .oct
.octd:
    mov rdx, rdi
    ret
.nooct:
    cmp eax, 'x'
    jne .simple
    inc rdi
    lea rcx, [ctab]
    movzx edx, byte [rdi]
    test byte [rcx+rdx], C_HEX
    jz .badhex
    xor eax, eax
.hex:
    movzx edx, byte [rdi]
    test byte [rcx+rdx], C_HEX
    jz .hexd
    shl eax, 4
    call hexval
    add eax, edx
    inc rdi
    jmp .hex
.hexd:
    mov rdx, rdi
    ret
.badhex:
    LSTR rsi, "sequenza di escape esadecimale non valida"
    call error_at
.simple:
    lea rdx, [rdi+1]
    cmp eax, 'a'
    jne .s1
    mov eax, 7
    ret
.s1:cmp eax, 'b'
    jne .s2
    mov eax, 8
    ret
.s2:cmp eax, 't'
    jne .s3
    mov eax, 9
    ret
.s3:cmp eax, 'n'
    jne .s4
    mov eax, 10
    ret
.s4:cmp eax, 'v'
    jne .s5
    mov eax, 11
    ret
.s5:cmp eax, 'f'
    jne .s6
    mov eax, 12
    ret
.s6:cmp eax, 'r'
    jne .s7
    mov eax, 13
    ret
.s7:cmp eax, 'e'
    jne .s8
    mov eax, 27
.s8:ret

; hexval: edx carattere esadecimale -> edx valore
hexval:
    cmp edx, '9'
    ja .l
    sub edx, '0'
    ret
.l: or edx, 0x20
    sub edx, 'a' - 10
    ret

; string_literal_end(p) -> rax virgolette di chiusura
string_literal_end:
    mov rax, rdi
.l: movzx ecx, byte [rax]
    cmp ecx, '"'
    je .r
    cmp ecx, 10
    je .err
    test ecx, ecx
    jz .err
    cmp ecx, '\'
    jne .n
    inc rax
.n: inc rax
    jmp .l
.r: ret
.err:
    LSTR rsi, "stringa non chiusa"
    call error_at

; read_string_literal(start, quote) -> token
read_string_literal:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    lea rdi, [rsi+1]
    call string_literal_end
    mov r13, rax                ; fine
    mov rdi, rax
    sub rdi, r12
    call alloc
    mov r14, rax                ; buffer
    xor r15d, r15d              ; lunghezza
    lea rdi, [r12+1]
.l: cmp rdi, r13
    jae .d
    movzx eax, byte [rdi]
    cmp eax, '\'
    jne .c
    inc rdi
    call read_escaped_char
    mov rdi, rdx
    mov [r14+r15], al
    inc r15
    jmp .l
.c: mov [r14+r15], al
    inc r15
    inc rdi
    jmp .l
.d: mov edi, TK_STR
    mov rsi, rbx
    lea rdx, [r13+1]
    call new_token
    mov r12, rax
    mov [r12+T_STR], r14
    mov rdi, [ty_char]
    lea rsi, [r15+1]
    call array_of
    mov [r12+T_TY], rax
    mov rax, r12
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; read_utf16_string_literal(start, quote)
read_utf16_string_literal:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    lea rdi, [rsi+1]
    call string_literal_end
    mov r13, rax
    mov rdi, rax
    sub rdi, rbx
    shl rdi, 2
    add rdi, 4
    call alloc
    mov r14, rax
    xor r15d, r15d
    lea rdi, [r12+1]
.l: cmp rdi, r13
    jae .d
    cmp byte [rdi], '\'
    jne .c
    inc rdi
    call read_escaped_char
    mov rdi, rdx
    mov [r14+r15*2], ax
    inc r15
    jmp .l
.c: call u_decode
    mov rdi, rdx
    cmp eax, 0x10000
    jae .sur
    mov [r14+r15*2], ax
    inc r15
    jmp .l
.sur:
    sub eax, 0x10000
    mov ecx, eax
    shr ecx, 10
    and ecx, 0x3ff
    add ecx, 0xd800
    mov [r14+r15*2], cx
    inc r15
    and eax, 0x3ff
    add eax, 0xdc00
    mov [r14+r15*2], ax
    inc r15
    jmp .l
.d: mov edi, TK_STR
    mov rsi, rbx
    lea rdx, [r13+1]
    call new_token
    mov r12, rax
    mov [r12+T_STR], r14
    mov rdi, [ty_ushort]
    lea rsi, [r15+1]
    call array_of
    mov [r12+T_TY], rax
    mov rax, r12
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; read_utf32_string_literal(start, quote, tipo)
read_utf32_string_literal:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rdx
    mov rbx, rdi
    mov r12, rsi
    lea rdi, [rsi+1]
    call string_literal_end
    mov r13, rax
    mov rdi, rax
    sub rdi, r12
    shl rdi, 2
    add rdi, 4
    call alloc
    mov r14, rax
    xor r15d, r15d
    lea rdi, [r12+1]
.l: cmp rdi, r13
    jae .d
    cmp byte [rdi], '\'
    jne .c
    inc rdi
    call read_escaped_char
    mov rdi, rdx
    mov [r14+r15*4], eax
    inc r15
    jmp .l
.c: call u_decode
    mov rdi, rdx
    mov [r14+r15*4], eax
    inc r15
    jmp .l
.d: mov edi, TK_STR
    mov rsi, rbx
    lea rdx, [r13+1]
    call new_token
    mov r12, rax
    mov [r12+T_STR], r14
    pop rdi
    lea rsi, [r15+1]
    call array_of
    mov [r12+T_TY], rax
    mov rax, r12
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; read_char_literal(start, quote, tipo, stretto) -> token
; caratteri multipli ('ab') come gcc: (('a' << 8) | 'b')
read_char_literal:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    lea r12, [rsi+1]
    mov r13, rdx
    mov r15, rcx
    cmp byte [r12], 0
    je .unc
    cmp byte [r12], 10
    je .unc
    xor r14d, r14d              ; valore
    xor ecx, ecx                ; quanti
.l: cmp byte [r12], "'"
    je .d
    cmp byte [r12], 10
    je .unc
    cmp byte [r12], 0
    je .unc
    push rcx
    mov rdi, r12
    cmp byte [rdi], '\'
    jne .u
    inc rdi
    call read_escaped_char
    jmp .g
.u: call u_decode
.g: mov r12, rdx
    pop rcx
    test r15, r15
    jz .wide
    test rcx, rcx
    jz .first
    shl r14, 8
    movzx eax, al
    or r14, rax
    inc rcx
    jmp .l
.first:
    mov r14, rax
    inc rcx
    jmp .l
.wide:
    mov r14, rax
    inc rcx
    jmp .l
.d: push rcx
    mov edi, TK_NUM
    mov rsi, rbx
    lea rdx, [r12+1]
    call new_token
    pop rcx
    test r15, r15
    jz .w2
    cmp rcx, 1
    jne .m
    movsx r14, r14b             ; un char: con segno
    jmp .w2
.m: movsxd r14, r14d
.w2:mov [rax+T_VAL], r14
    mov [rax+T_TY], r13
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.unc:
    mov rdi, rbx
    LSTR rsi, "carattere non chiuso"
    call error_at

; read_ident(p) -> rax lunghezza (0 se non e' un identificatore)
read_ident:
    lea rcx, [ctab]
    movzx eax, byte [rdi]
    test byte [rcx+rax], C_ID1
    jz .no
    mov rax, rdi
.l: inc rax
    movzx edx, byte [rax]
    test byte [rcx+rdx], C_ID2
    jnz .l
    sub rax, rdi
    ret
.no:xor eax, eax
    ret

; read_punct(p) -> rax lunghezza
read_punct:
    lea rsi, [punct3]
    mov ecx, 3
.t3:mov ax, [rsi]
    cmp ax, [rdi]
    jne .n3
    mov al, [rsi+2]
    cmp al, [rdi+2]
    jne .n3
    mov eax, 3
    ret
.n3:add rsi, 3
    dec ecx
    jnz .t3
    lea rsi, [punct2]
    mov ecx, punct2_n
    mov ax, [rdi]
.t2:cmp ax, [rsi]
    je .y2
    add rsi, 2
    dec ecx
    jnz .t2
    movzx eax, byte [rdi]
    lea rcx, [ctab]
    test byte [rcx+rax], C_PUN
    jz .no
    mov eax, 1
    ret
.y2:mov eax, 2
    ret
.no:xor eax, eax
    ret

; tokenize(file) -> primo token
FN tokenize, 2
    mov [cur_file], rdi
    mov r12, [rdi+FL_TEXT]      ; p
    lea r13, LA(2)              ; cur: testa finta (solo T_NEXT conta)
    sub r13, T_NEXT
    mov qword [at_bol], 1
    mov qword [has_space], 0
    mov LV(2), 0
.loop:
    movzx eax, byte [r12]
    test eax, eax
    jz .eof
    cmp eax, '/'
    jne .nc
    cmp byte [r12+1], '/'
    jne .nc1
    add r12, 2
.lc:cmp byte [r12], 10
    je .lcd
    cmp byte [r12], 0
    je .lcd
    inc r12
    jmp .lc
.lcd:
    mov qword [has_space], 1
    jmp .loop
.nc1:
    cmp byte [r12+1], '*'
    jne .nc
    lea rbx, [r12+2]
.bc:cmp byte [rbx], 0
    je .bcerr
    cmp word [rbx], '*/'
    je .bcd
    inc rbx
    jmp .bc
.bcd:
    lea r12, [rbx+2]
    mov qword [has_space], 1
    jmp .loop
.bcerr:
    mov rdi, r12
    LSTR rsi, "commento non chiuso"
    call error_at
.nc:
    cmp eax, 10
    jne .nnl
    inc r12
    mov qword [at_bol], 1
    mov qword [has_space], 0
    jmp .loop
.nnl:
    lea rcx, [ctab]
    test byte [rcx+rax], C_SPC
    jz .nsp
    inc r12
    mov qword [has_space], 1
    jmp .loop
.nsp:
    ; numero
    test byte [rcx+rax], C_DIG
    jnz .num
    cmp eax, '.'
    jne .nnum
    movzx edx, byte [r12+1]
    test byte [rcx+rdx], C_DIG
    jz .nnum
.num:
    mov rbx, r12
    inc r12
.nl:movzx eax, byte [r12]
    or eax, 0x20
    cmp eax, 'e'
    je .ne
    cmp eax, 'p'
    jne .nn
.ne:movzx edx, byte [r12+1]
    cmp edx, '+'
    je .ne2
    cmp edx, '-'
    jne .nn
.ne2:
    add r12, 2
    jmp .nl
.nn:movzx eax, byte [r12]
    cmp eax, '.'
    je .nn1
    test byte [rcx+rax], C_ID2
    jz .nd
.nn1:
    inc r12
    jmp .nl
.nd:mov edi, TK_PP_NUM
    mov rsi, rbx
    mov rdx, r12
    call new_token
    jmp .add
.nnum:
    ; stringhe e caratteri
    cmp eax, '"'
    jne .s1
    mov rdi, r12
    mov rsi, r12
    call read_string_literal
    jmp .addlen
.s1:cmp eax, 'u'
    jne .s3
    cmp word [r12+1], '8"'
    jne .s2
    mov rdi, r12
    lea rsi, [r12+2]
    call read_string_literal
    jmp .addlen
.s2:cmp byte [r12+1], '"'
    jne .s2c
    mov rdi, r12
    lea rsi, [r12+1]
    call read_utf16_string_literal
    jmp .addlen
.s2c:
    cmp byte [r12+1], "'"
    jne .s2d
    mov rdi, r12
    lea rsi, [r12+1]
    mov rdx, [ty_ushort]
    xor ecx, ecx
    call read_char_literal
    and qword [rax+T_VAL], 0xffff
    jmp .addlen
.s2d:
    cmp word [r12+1], "8'"
    jne .ident
    mov rdi, r12
    lea rsi, [r12+2]
    mov rdx, [ty_uchar]
    mov ecx, 1
    call read_char_literal
    and qword [rax+T_VAL], 0xff
    jmp .addlen
.s3:cmp eax, 'L'
    jne .s4
    cmp byte [r12+1], '"'
    jne .s3c
    mov rdi, r12
    lea rsi, [r12+1]
    mov rdx, [ty_int]
    call read_utf32_string_literal
    jmp .addlen
.s3c:
    cmp byte [r12+1], "'"
    jne .ident
    mov rdi, r12
    lea rsi, [r12+1]
    mov rdx, [ty_int]
    xor ecx, ecx
    call read_char_literal
    jmp .addlen
.s4:cmp eax, 'U'
    jne .s5
    cmp byte [r12+1], '"'
    jne .s4c
    mov rdi, r12
    lea rsi, [r12+1]
    mov rdx, [ty_uint]
    call read_utf32_string_literal
    jmp .addlen
.s4c:
    cmp byte [r12+1], "'"
    jne .ident
    mov rdi, r12
    lea rsi, [r12+1]
    mov rdx, [ty_uint]
    xor ecx, ecx
    call read_char_literal
    jmp .addlen
.s5:cmp eax, "'"
    jne .ident
    mov rdi, r12
    mov rsi, r12
    mov rdx, [ty_int]
    mov ecx, 1
    call read_char_literal
    jmp .addlen
.ident:
    mov rdi, r12
    call read_ident
    test rax, rax
    jz .punct
    mov edi, TK_IDENT
    mov rsi, r12
    lea rdx, [r12+rax]
    call new_token
    jmp .addlen
.punct:
    mov rdi, r12
    call read_punct
    test rax, rax
    jz .bad
    mov edi, TK_PUNCT
    mov rsi, r12
    lea rdx, [r12+rax]
    call new_token
.addlen:
    add r12, [rax+T_LEN]
.add:
    mov [r13+T_NEXT], rax
    mov r13, rax
    jmp .loop
.bad:
    mov rdi, r12
    LSTR rsi, "carattere non valido"
    call error_at
.eof:
    mov edi, TK_EOF
    mov rsi, r12
    mov rdx, r12
    call new_token
    mov [r13+T_NEXT], rax
    ; numeri di riga
    mov rax, [cur_file]
    mov rsi, [rax+FL_TEXT]
    mov rdi, LV(2)
    mov edx, 1
.ln:cmp rsi, [rdi+T_LOC]
    jne .ln1
    mov [rdi+T_LINE], rdx
    mov rdi, [rdi+T_NEXT]
    test rdi, rdi
    jz .lnd
    jmp .ln
.ln1:
    movzx eax, byte [rsi]
    test eax, eax
    jz .lnz
    cmp eax, 10
    jne .ln2
    inc rdx
.ln2:
    inc rsi
    jmp .ln
.lnz:
    ; i token rimasti (EOF) stanno alla fine
    mov [rdi+T_LINE], rdx
    mov rdi, [rdi+T_NEXT]
    test rdi, rdi
    jnz .lnz
.lnd:
    mov rax, LV(2)
    RET_

; tokenize_file(path) -> token o 0
FN tokenize_file, 1
    mov rbx, rdi
    call read_file
    test rax, rax
    jz .r
    mov r12, rax
    cmp word [r12], 0xbbef
    jne .nb
    cmp byte [r12+2], 0xbf
    jne .nb
    add r12, 3
.nb:
    ; \r\n e \r -> \n
    mov rsi, r12
    mov rdi, r12
.cr:movzx eax, byte [rsi]
    test eax, eax
    jz .crd
    inc rsi
    cmp eax, 13
    jne .cr1
    mov eax, 10
    cmp byte [rsi], 10
    jne .cr1
    inc rsi
.cr1:
    mov [rdi], al
    inc rdi
    jmp .cr
.crd:
    mov byte [rdi], 0
    ; barra + a capo: via, ma le righe restano le stesse
    mov rsi, r12
    mov rdi, r12
    xor ecx, ecx
.bs:movzx eax, byte [rsi]
    test eax, eax
    jz .bsd
    cmp eax, '\'
    jne .bs1
    cmp byte [rsi+1], 10
    jne .bs1
    add rsi, 2
    inc rcx
    jmp .bs
.bs1:
    mov [rdi], al
    inc rdi
    inc rsi
    cmp eax, 10
    jne .bs
.bs2:
    test rcx, rcx
    jz .bs
    mov byte [rdi], 10
    inc rdi
    dec rcx
    jmp .bs2
.bsd:
    test rcx, rcx
    jz .bsz
    mov byte [rdi], 10
    inc rdi
    dec rcx
    jmp .bsd
.bsz:
    mov byte [rdi], 0
    mov rdi, r12
    call convert_universal_chars
    inc qword [file_no_ctr]
    mov rdi, rbx
    mov rsi, [file_no_ctr]
    mov rdx, r12
    call new_file
    mov r13, rax
    lea rdi, [input_files]
    mov rsi, rax
    call sa_push
    mov rdi, r13
    call tokenize
.r: RET_

; \uXXXX e \UXXXXXXXX fuori dalle stringhe -> UTF-8 (sul posto)
convert_universal_chars:
    push rbx
    mov rsi, rdi                ; lettura
    ; rdi scrittura
.l: movzx eax, byte [rsi]
    test eax, eax
    jz .d
    cmp eax, '\'
    jne .c
    movzx eax, byte [rsi+1]
    mov ecx, 4
    cmp eax, 'u'
    je .u
    mov ecx, 8
    cmp eax, 'U'
    je .u
    ; altra barra: copia due caratteri
    mov al, [rsi]
    mov [rdi], al
    mov al, [rsi+1]
    mov [rdi+1], al
    add rsi, 2
    add rdi, 2
    test al, al
    jnz .l
    dec rdi
    jmp .d
.u: ; legge ecx cifre esadecimali
    xor ebx, ebx
    lea r8, [rsi+2]
    lea r9, [ctab]
.ux:movzx edx, byte [r8]
    test byte [r9+rdx], C_HEX
    jz .ubad
    shl ebx, 4
    call hexval
    or ebx, edx
    inc r8
    dec ecx
    jnz .ux
    test ebx, ebx
    jz .ubad
    mov rsi, r8
    push rsi
    mov esi, ebx
    push rdi
    call u_encode
    pop rdi
    pop rsi
    add rdi, rax
    jmp .l
.ubad:
    mov al, [rsi]
.c: mov [rdi], al
    inc rdi
    inc rsi
    jmp .l
.d: mov byte [rdi], 0
    pop rbx
    ret

; tokenize_string_literal(tok, tipo base) -> nuovo token (stessa posizione)
tokenize_string_literal:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov r12, rsi
    mov rax, [rbx+T_FILE]
    mov [cur_file], rax
    ; la virgoletta dopo l'eventuale prefisso
    mov rsi, [rbx+T_LOC]
.q: cmp byte [rsi], '"'
    je .qd
    inc rsi
    jmp .q
.qd:mov rdi, [rbx+T_LOC]
    cmp qword [r12+Y_SIZE], 2
    jne .u32
    call read_utf16_string_literal
    jmp .d
.u32:
    mov rdx, r12
    call read_utf32_string_literal
.d: mov rcx, [rbx+T_NEXT]
    mov [rax+T_NEXT], rcx
    ; conserva le informazioni di posizione
    mov rcx, [rbx+T_LINE]
    mov [rax+T_LINE], rcx
    mov rcx, [rbx+T_FNAME]
    mov [rax+T_FNAME], rcx
    mov rcx, [rbx+T_ORIGIN]
    mov [rax+T_ORIGIN], rcx
    mov cl, [rbx+T_SPACE]
    mov [rax+T_SPACE], cl
    mov cl, [rbx+T_BOL]
    mov [rax+T_BOL], cl
    add rsp, 8
    pop r12
    pop rbx
    ret

; ---------------------------------------------------------------------------
; numeri
; parse_uint(p, base) -> rax valore, rdx fine
parse_uint:
    xor eax, eax
    lea r8, [ctab]
.l: movzx edx, byte [rdi]
    test byte [r8+rdx], C_HEX
    jz .d
    call hexval
    cmp edx, esi
    jae .d
    imul rax, rsi
    add rax, rdx
    inc rdi
    jmp .l
.d: mov rdx, rdi
    ret

; convert_pp_int(tok) -> eax 1 se era un intero
FN convert_pp_int, 2
    mov rbx, rdi
    mov r12, [rbx+T_LOC]
    mov r13d, 10
    lea rcx, [ctab]
    cmp byte [r12], '0'
    jne .dec
    movzx eax, byte [r12+1]
    or eax, 0x20
    cmp eax, 'x'
    jne .nx
    movzx eax, byte [r12+2]
    test byte [rcx+rax], C_HEX
    jz .nx
    add r12, 2
    mov r13d, 16
    jmp .dec
.nx:cmp eax, 'b'
    jne .no
    movzx eax, byte [r12+2]
    cmp eax, '0'
    je .bin
    cmp eax, '1'
    jne .no
.bin:
    add r12, 2
    mov r13d, 2
    jmp .dec
.no:mov r13d, 8
.dec:
    mov rdi, r12
    mov rsi, r13
    call parse_uint
    mov r14, rax                ; valore
    mov r12, rdx
    ; suffissi
    xor r15d, r15d              ; bit0 = l, bit1 = u, bit2 = ll
.suf:
    movzx eax, byte [r12]
    or eax, 0x20
    cmp eax, 'u'
    jne .s1
    test r15d, 2
    jnz .sd
    or r15d, 2
    inc r12
    jmp .suf
.s1:cmp eax, 'l'
    jne .sd
    test r15d, 1
    jnz .sd
    or r15d, 1
    movzx eax, byte [r12]
    inc r12
    cmp al, [r12]
    jne .suf
    or r15d, 4
    inc r12
    jmp .suf
.sd:mov rax, [rbx+T_LOC]
    add rax, [rbx+T_LEN]
    cmp rax, r12
    jne .fail
    ; tipo
    mov rax, r15
    and eax, 3
    cmp eax, 3
    je .ul
    cmp r13d, 10
    jne .nondec
    cmp eax, 1
    je .l
    cmp eax, 2
    je .u
    mov rax, r14
    shr rax, 31
    jnz .l
    jmp .i
.u: mov rax, r14
    shr rax, 32
    jnz .ul
    jmp .ui
.nondec:
    cmp eax, 1
    jne .nd1
    test r14, r14
    js .ul
    jmp .l
.nd1:
    cmp eax, 2
    je .u
    test r14, r14
    js .ul
    mov rax, r14
    shr rax, 32
    jnz .l
    mov rax, r14
    shr rax, 31
    jnz .ui
.i: mov rax, [ty_int]
    jmp .set
.ui:mov rax, [ty_uint]
    jmp .set
.l: mov rax, [ty_long]
    jmp .set
.ul:mov rax, [ty_ulong]
.set:
    mov [rbx+T_TY], rax
    mov qword [rbx+T_KIND], TK_NUM
    mov [rbx+T_VAL], r14
    mov eax, 1
    RET_
.fail:
    xor eax, eax
    RET_

section .bss
pf_m:   resq 1
pf_e:   resq 1
pf_t:   resq 2
section .text

; parse_float(p, out) -> rax fine; scrive un long double in out
FN parse_float, 2
    mov rbx, rdi
    mov r15, rsi
    cmp byte [rbx], '0'
    jne .dec
    movzx eax, byte [rbx+1]
    or eax, 0x20
    cmp eax, 'x'
    je .hex
.dec:
    xor r12d, r12d              ; mantissa
    xor r13d, r13d              ; cifre prese
    xor r14d, r14d              ; esponente decimale
    mov LV(1), 0                ; dopo il punto
.dl:movzx eax, byte [rbx]
    cmp eax, '.'
    jne .dd
    mov LV(1), 1
    inc rbx
    jmp .dl
.dd:cmp eax, '0'
    jb .de
    cmp eax, '9'
    ja .de
    inc rbx
    sub eax, '0'
    test r12, r12
    jnz .acc
    test eax, eax
    jnz .acc
    ; zero iniziale
    cmp LV(1), 0
    je .dl
    dec r14
    jmp .dl
.acc:
    cmp r13, 18
    jae .over
    imul r12, r12, 10
    add r12, rax
    inc r13
    cmp LV(1), 0
    je .dl
    dec r14
    jmp .dl
.over:
    cmp LV(1), 0
    jne .dl
    inc r14
    jmp .dl
.de:or eax, 0x20
    cmp eax, 'e'
    jne .calc
    inc rbx
    xor ecx, ecx                ; segno
    cmp byte [rbx], '+'
    jne .e1
    inc rbx
    jmp .e2
.e1:cmp byte [rbx], '-'
    jne .e2
    inc rbx
    mov ecx, 1
.e2:xor eax, eax
.e3:movzx edx, byte [rbx]
    cmp edx, '0'
    jb .e4
    cmp edx, '9'
    ja .e4
    imul eax, eax, 10
    lea eax, [eax+edx-'0']
    cmp eax, 100000
    jb .e5
    mov eax, 100000
.e5:inc rbx
    jmp .e3
.e4:test ecx, ecx
    jz .e6
    neg rax
.e6:add r14, rax
.calc:
    mov [pf_m], r12
    fild qword [pf_m]
    test r12, r12
    jz .store
.big:
    ; esponenti enormi a pezzi, per non uscire dal campo del long double
    cmp r14, 4000
    jle .small
    mov edi, 4000
    call pow10
    fmulp st1, st0
    sub r14, 4000
    jmp .big
.small:
    cmp r14, -4000
    jge .mid
    mov edi, 4000
    call pow10
    fdivp st1, st0
    add r14, 4000
    jmp .small
.mid:
    test r14, r14
    jz .store
    js .neg
    mov rdi, r14
    call pow10
    fmulp st1, st0
    jmp .store
.neg:
    mov rdi, r14
    neg rdi
    call pow10
    fdivp st1, st0
.store:
    fstp tword [r15]
    mov rax, rbx
    RET_
.hex:
    add rbx, 2
    xor r12d, r12d
    xor r13d, r13d              ; cifre prese
    xor r14d, r14d              ; esponente binario
    mov LV(1), 0
.hl:movzx edx, byte [rbx]
    cmp edx, '.'
    jne .hd
    mov LV(1), 1
    inc rbx
    jmp .hl
.hd:lea rcx, [ctab]
    test byte [rcx+rdx], C_HEX
    jz .he
    inc rbx
    call hexval
    cmp r13, 15
    jae .hover
    test r12, r12
    jnz .hacc
    test edx, edx
    jnz .hacc
    cmp LV(1), 0
    je .hl
    sub r14, 4
    jmp .hl
.hacc:
    shl r12, 4
    or r12, rdx
    inc r13
    cmp LV(1), 0
    je .hl
    sub r14, 4
    jmp .hl
.hover:
    cmp LV(1), 0
    jne .hl
    add r14, 4
    jmp .hl
.he:or edx, 0x20
    cmp edx, 'p'
    jne .hcalc
    inc rbx
    xor ecx, ecx
    cmp byte [rbx], '+'
    jne .p1
    inc rbx
    jmp .p2
.p1:cmp byte [rbx], '-'
    jne .p2
    inc rbx
    mov ecx, 1
.p2:xor eax, eax
.p3:movzx edx, byte [rbx]
    cmp edx, '0'
    jb .p4
    cmp edx, '9'
    ja .p4
    imul eax, eax, 10
    lea eax, [eax+edx-'0']
    cmp eax, 100000
    jb .p5
    mov eax, 100000
.p5:inc rbx
    jmp .p3
.p4:test ecx, ecx
    jz .p6
    neg rax
.p6:add r14, rax
.hcalc:
    mov [pf_e], r14
    fild qword [pf_e]
    mov [pf_m], r12
    fild qword [pf_m]
    fscale
    fstp st1
    jmp .store

; pow10(n): st0 = 10^n (n >= 0)
pow10:
    fld1
    mov dword [pf_t], 10
    fild dword [pf_t]
.l: test rdi, rdi
    jz .d
    test rdi, 1
    jz .s
    fmul st1, st0
.s: fmul st0, st0
    shr rdi, 1
    jmp .l
.d: fstp st0
    ret

; convert_pp_number(tok)
FN convert_pp_number, 0
    mov rbx, rdi
    call convert_pp_int
    test eax, eax
    jnz .r
    mov rdi, [rbx+T_LOC]
    lea rsi, [rbx+T_FVAL]
    call parse_float
    mov r12, rax
    movzx eax, byte [r12]
    or eax, 0x20
    mov rcx, [ty_double]
    cmp eax, 'f'
    jne .n1
    mov rcx, [ty_float]
    inc r12
    jmp .n2
.n1:cmp eax, 'l'
    jne .n2
    mov rcx, [ty_ldouble]
    inc r12
.n2:mov [rbx+T_TY], rcx
    mov rax, [rbx+T_LOC]
    add rax, [rbx+T_LEN]
    cmp rax, r12
    jne .bad
    mov qword [rbx+T_KIND], TK_NUM
.r: RET_
.bad:
    ERRT rbx, "costante numerica non valida"

; is_keyword_tok(tok) -> eax
is_keyword_tok:
    push rbx
    mov rbx, rdi
    cmp qword [kwmap+HM_BUCKETS], 0
    jne .ok
    push r12
    lea r12, [kwlist]
.kl:cmp byte [r12], 0
    je .kd
    lea rdi, [kwmap]
    mov rsi, r12
    mov edx, 1
    call hm_put
    mov rdi, r12
    call strlen_
    lea r12, [r12+rax+1]
    jmp .kl
.kd:pop r12
.ok:lea rdi, [kwmap]
    mov rsi, [rbx+T_LOC]
    mov rdx, [rbx+T_LEN]
    call hm_get2
    pop rbx
    ret

; convert_pp_tokens(tok)
FN convert_pp_tokens, 0
    mov rbx, rdi
.l: cmp qword [rbx+T_KIND], TK_EOF
    je .d
    cmp qword [rbx+T_KIND], TK_IDENT
    jne .n
    mov rdi, rbx
    call is_keyword_tok
    test rax, rax
    jz .nx
    mov qword [rbx+T_KIND], TK_KEYWORD
    jmp .nx
.n: cmp qword [rbx+T_KIND], TK_PP_NUM
    jne .nx
    mov rdi, rbx
    call convert_pp_number
.nx:mov rbx, [rbx+T_NEXT]
    jmp .l
.d: RET_
