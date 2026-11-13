; =============================================================================
;  Girino - jslex.asm: lessico JavaScript
;  Legge il programma un pezzo (token) alla volta. Gli identificatori e le
;  stringhe diventano stringhe "uniche": per confrontarli basta il puntatore.
; =============================================================================
bits 64
%include "g.inc"
%include "js.inc"

extern palloc, intern_bytes, str_new, str_to_num, throw_syntax

section .bss
global lx_pos, lx_end, tok_type, tok_nl, tok_val, tok_len, lx_line, tok_start
lx_pos:     resq 1
tok_type:   resd 1
tok_nl:     resd 1
tok_val:    resq 1
tok_len:    resq 1
lx_line:    resq 1
lx_end:     resq 1
tok_start:  resq 1
tmpbuf:     resq 1

section .rodata
m_unterm:   db "stringa non terminata", 0
m_badchar:  db "carattere inatteso", 0
m_badnum:   db "numero non valido", 0

section .text
global next_token, lex_set, str_escape

; lex_set: rdi = inizio, rsi = byte -> prepara la lettura del primo token
lex_set:
    mov [lx_pos], rdi
    add rsi, rdi
    mov [lx_end], rsi
    mov qword [lx_line], 1
    jmp next_token

; ident_char: al -> ZF=0 se puo' stare in un identificatore
ident_char:
    cmp al, '_'
    je .y
    cmp al, '$'
    je .y
    cmp al, 0x80
    jae .y
    cmp al, '0'
    jb .n
    cmp al, '9'
    jbe .y
    or al, 0x20
    cmp al, 'a'
    jb .n
    cmp al, 'z'
    ja .n
.y:
    xor eax, eax
    inc eax                     ; ZF = 0
    ret
.n:
    xor eax, eax                ; ZF = 1
    ret

; str_escape: rsi = inizio del testo, rdx = fine, rdi = destinazione, r8b = carattere di chiusura
; -> rax = byte scritti, rsi dopo la chiusura (se r8b != 0); ZF... CF = 1 se non chiusa
str_escape:
    push rbx
    mov rbx, rdi                ; inizio dell'uscita
.l:
    cmp rsi, rdx
    jae .end
    mov al, [rsi]
    inc rsi
    test r8b, r8b
    jz .nc
    cmp al, r8b
    je .closed
.nc:
    cmp al, '\'
    je .esc
    mov [rdi], al
    inc rdi
    jmp .l
.esc:
    cmp rsi, rdx
    jae .end
    mov al, [rsi]
    inc rsi
    cmp al, 'n'
    jne .e1
    mov al, 10
    jmp .put
.e1:
    cmp al, 't'
    jne .e2
    mov al, 9
    jmp .put
.e2:
    cmp al, 'r'
    jne .e3
    mov al, 13
    jmp .put
.e3:
    cmp al, 'b'
    jne .e4
    mov al, 8
    jmp .put
.e4:
    cmp al, 'f'
    jne .e5
    mov al, 12
    jmp .put
.e5:
    cmp al, 'v'
    jne .e6
    mov al, 11
    jmp .put
.e6:
    cmp al, '0'
    jne .e7
    xor eax, eax
    jmp .put
.e7:
    cmp al, 10                  ; a capo escapato: continuazione
    je .l
    cmp al, 'x'
    jne .e8
    xor ecx, ecx
    mov r9d, 2
    jmp .hex
.e8:
    cmp al, 'u'
    jne .put
    cmp rsi, rdx
    jae .end
    cmp byte [rsi], '{'
    jne .u4
    inc rsi
    xor ecx, ecx
.ub:
    cmp rsi, rdx
    jae .end
    movzx eax, byte [rsi]
    inc rsi
    cmp al, '}'
    je .enc
    call .hexval
    js .l
    shl ecx, 4
    or ecx, eax
    jmp .ub
.u4:
    xor ecx, ecx
    mov r9d, 4
.hex:
.hl:
    cmp rsi, rdx
    jae .end
    movzx eax, byte [rsi]
    call .hexval
    js .enc
    inc rsi
    shl ecx, 4
    or ecx, eax
    dec r9d
    jnz .hl
.enc:                           ; ecx = punto di codice -> UTF-8
    mov eax, ecx
    cmp eax, 0x80
    jb .put
    cmp eax, 0x800
    jb .two
    cmp eax, 0x10000
    jb .three
    mov ecx, eax
    shr ecx, 18
    or cl, 0xF0
    mov [rdi], cl
    mov ecx, eax
    shr ecx, 12
    and cl, 63
    or cl, 0x80
    mov [rdi + 1], cl
    mov ecx, eax
    shr ecx, 6
    and cl, 63
    or cl, 0x80
    mov [rdi + 2], cl
    and al, 63
    or al, 0x80
    mov [rdi + 3], al
    add rdi, 4
    jmp .l
.three:
    mov ecx, eax
    shr ecx, 12
    or cl, 0xE0
    mov [rdi], cl
    mov ecx, eax
    shr ecx, 6
    and cl, 63
    or cl, 0x80
    mov [rdi + 1], cl
    and al, 63
    or al, 0x80
    mov [rdi + 2], al
    add rdi, 3
    jmp .l
.two:
    mov ecx, eax
    shr ecx, 6
    or cl, 0xC0
    mov [rdi], cl
    and al, 63
    or al, 0x80
    mov [rdi + 1], al
    add rdi, 2
    jmp .l
.put:
    mov [rdi], al
    inc rdi
    jmp .l
.hexval:                        ; al -> eax; SF = 1 se non e' una cifra esadecimale
    movzx eax, al
    mov r10d, eax
    sub eax, '0'
    cmp eax, 9
    jbe .hv
    mov eax, r10d
    or eax, 0x20
    sub eax, 'a' - 10
    cmp eax, 10
    jb .hbad
    cmp eax, 15
    ja .hbad
.hv:
    test eax, eax
    ret
.hbad:
    mov eax, -1
    test eax, eax
    ret
.end:
    test r8b, r8b
    jz .ok
    mov rax, rdi
    sub rax, rbx
    pop rbx
    stc
    ret
.closed:
.ok:
    mov rax, rdi
    sub rax, rbx
    pop rbx
    clc
    ret

next_token:
    push rbx
    push r12
    mov dword [tok_nl], 0
.skip:
    mov rsi, [lx_pos]
    mov rdx, [lx_end]
.ws:
    cmp rsi, rdx
    jae .eof
    movzx eax, byte [rsi]
    cmp al, 10
    jne .w1
    mov dword [tok_nl], 1
    inc qword [lx_line]
    inc rsi
    jmp .ws
.w1:
    cmp al, ' '
    ja .w2
    inc rsi
    jmp .ws
.w2:
    cmp al, '/'
    jne .tok
    lea rcx, [rsi + 1]
    cmp rcx, rdx
    jae .tok
    cmp byte [rcx], '/'
    jne .blk
.lc:                            ; commento di riga
    cmp rsi, rdx
    jae .ws
    cmp byte [rsi], 10
    je .ws
    inc rsi
    jmp .lc
.blk:
    cmp byte [rcx], '*'
    jne .tok
    add rsi, 2
.bc:
    lea rcx, [rsi + 1]
    cmp rcx, rdx
    jae .eofc
    cmp byte [rsi], 10
    jne .b1
    mov dword [tok_nl], 1
    inc qword [lx_line]
.b1:
    cmp word [rsi], '*/'
    je .bend
    inc rsi
    jmp .bc
.bend:
    add rsi, 2
    jmp .ws
.eofc:
    mov rsi, rdx
.eof:
    mov [lx_pos], rsi
    mov dword [tok_type], TK_EOF
    jmp .out
.tok:
    mov [tok_start], rsi
    movzx eax, byte [rsi]
    ; numero
    cmp al, '0'
    jb .nonnum
    cmp al, '9'
    jbe .number
.nonnum:
    cmp al, '.'
    jne .notdot
    lea rcx, [rsi + 1]
    cmp rcx, rdx
    jae .notdot
    movzx ecx, byte [rcx]
    sub ecx, '0'
    cmp ecx, 9
    jbe .number
.notdot:
    cmp al, '#'
    jne .nohash
    mov rbx, rsi                ; nome privato #x: un identificatore come gli altri,
    mov byte [rsi], 1           ; ma con un primo byte che nessuno scrive: resta invisibile a keys/for-in
    inc rsi
    mov rdx, [lx_end]
    jmp .il
.nohash:
    cmp al, '"'
    je .string
    cmp al, "'"
    je .string
    cmp al, '`'
    je .template
    call ident_char
    jnz .ident
    jmp .punct
; ---------------------------------------------------------------- identificatore
.ident:
    mov rbx, rsi
.il:
    cmp rsi, rdx
    jae .ie
    mov al, [rsi]
    call ident_char
    jz .ie
    inc rsi
    mov rdx, [lx_end]
    jmp .il
.ie:
    mov [lx_pos], rsi
    mov rdi, rbx
    mov rcx, rsi
    sub rcx, rbx
    mov rsi, rcx
    call intern_bytes
    mov [tok_val], rax
    mov dword [tok_type], TK_IDENT
    jmp .out
; ---------------------------------------------------------------- numero
.number:
    mov rbx, rsi
    cmp byte [rsi], '0'
    jne .dec
    lea rcx, [rsi + 1]
    cmp rcx, rdx
    jae .dec
    mov al, [rcx]
    or al, 0x20
    cmp al, 'x'
    jne .dec
    add rsi, 2
.hx:
    cmp rsi, rdx
    jae .ne
    mov al, [rsi]
    call .isalnum
    jz .ne
    inc rsi
    jmp .hx
.dec:
.d1:
    cmp rsi, rdx
    jae .ne
    movzx eax, byte [rsi]
    sub eax, '0'
    cmp eax, 9
    ja .d2
    inc rsi
    jmp .d1
.d2:
    cmp byte [rsi], '.'
    jne .d3
    inc rsi
.d2b:
    cmp rsi, rdx
    jae .ne
    movzx eax, byte [rsi]
    sub eax, '0'
    cmp eax, 9
    ja .d3
    inc rsi
    jmp .d2b
.d3:
    mov al, [rsi]
    or al, 0x20
    cmp al, 'e'
    jne .ne
    lea rcx, [rsi + 1]
    cmp rcx, rdx
    jae .ne
    mov al, [rcx]
    cmp al, '+'
    je .d4
    cmp al, '-'
    je .d4
    sub al, '0'
    cmp al, 9
    ja .ne
    jmp .d5
.d4:
    inc rcx
.d5:
    mov rsi, rcx
.d6:
    cmp rsi, rdx
    jae .ne
    movzx eax, byte [rsi]
    sub eax, '0'
    cmp eax, 9
    ja .ne
    inc rsi
    jmp .d6
.ne:
    mov [lx_pos], rsi
    mov rdi, rbx
    mov rcx, rsi
    sub rcx, rbx
    mov rsi, rcx
    call str_new
    mov rdi, rax
    call str_to_num
    mov [tok_val], rax
    mov dword [tok_type], TK_NUM
    jmp .out
.isalnum:                       ; al: ZF = 1 se non e' lettera o cifra
    cmp al, '0'
    jb .no
    cmp al, '9'
    jbe .yes
    or al, 0x20
    cmp al, 'a'
    jb .no
    cmp al, 'z'
    ja .no
.yes:
    xor eax, eax
    inc eax
    ret
.no:
    xor eax, eax
    ret
; ---------------------------------------------------------------- stringa
.string:
    mov r12b, [rsi]
    inc rsi
    mov rdx, [lx_end]
    mov rbx, rsi
    mov rax, rdx
    sub rax, rsi
    lea rdi, [rax + 8]
    push rsi
    push rdx
    call palloc
    pop rdx
    pop rsi
    mov rdi, rax
    mov r8b, r12b
    push rax
    call str_escape
    jc .unterm
    mov [lx_pos], rsi
    mov rsi, rax
    pop rdi
    call intern_bytes
    mov [tok_val], rax
    mov dword [tok_type], TK_STR
    jmp .out
.unterm:
    lea rdi, [m_unterm]
    jmp throw_syntax
; ---------------------------------------------------------------- modello `...`
.template:
    inc rsi
    mov [tok_val], rsi          ; inizio del contenuto grezzo
    xor ecx, ecx                ; profondita' delle ${ }
.tl:
    cmp rsi, rdx
    jae .unterm
    mov al, [rsi]
    inc rsi
    cmp al, '\'
    jne .t1
    inc rsi
    jmp .tl
.t1:
    cmp al, 10
    jne .t2
    inc qword [lx_line]
.t2:
    test ecx, ecx
    jnz .tin
    cmp al, '`'
    je .tend
    cmp al, '$'
    jne .tl
    cmp rsi, rdx
    jae .tl
    cmp byte [rsi], '{'
    jne .tl
    inc rsi
    mov ecx, 1
    jmp .tl
.tin:
    cmp al, '{'
    jne .t3
    inc ecx
    jmp .tl
.t3:
    cmp al, '}'
    jne .t4
    dec ecx
    jmp .tl
.t4:
    cmp al, '"'
    je .tq
    cmp al, "'"
    je .tq
    jmp .tl
.tq:                            ; una stringa dentro ${ }
    mov r8b, al
.tq1:
    cmp rsi, rdx
    jae .unterm
    mov al, [rsi]
    inc rsi
    cmp al, '\'
    jne .tq2
    inc rsi
    jmp .tq1
.tq2:
    cmp al, r8b
    jne .tq1
    jmp .tl
.tend:
    mov [lx_pos], rsi
    lea rax, [rsi - 1]
    sub rax, [tok_val]
    mov [tok_len], rax
    mov dword [tok_type], TK_TEMPLATE
    jmp .out
; ---------------------------------------------------------------- punteggiatura
.punct:
    movzx eax, byte [rsi]
    movzx ecx, byte [rsi + 1]
    movzx r8d, byte [rsi + 2]
    lea r9, [rsi + 1]
    cmp r9, rdx
    jb .p1
    xor ecx, ecx
.p1:
    lea r9, [rsi + 2]
    cmp r9, rdx
    jb .p2
    xor r8d, r8d
.p2:
    mov r10d, 1                 ; lunghezza
    mov r11d, eax               ; codice
%macro P2 3                     ; primo, secondo, codice
    cmp al, %1
    jne %%n
    cmp cl, %2
    jne %%n
    mov r10d, 2
    mov r11d, %3
    jmp .pdone
%%n:
%endmacro
%macro P3 4
    cmp al, %1
    jne %%n
    cmp cl, %2
    jne %%n
    cmp r8b, %3
    jne %%n
    mov r10d, 3
    mov r11d, %4
    jmp .pdone
%%n:
%endmacro
    cmp al, '='
    jne .q1
    cmp cl, '='
    jne .q1
    cmp r8b, '='
    jne .eq2
    mov r10d, 3
    mov r11d, P_EQ3
    jmp .pdone
.eq2:
    mov r10d, 2
    mov r11d, P_EQ2
    jmp .pdone
.q1:
    cmp al, '!'
    jne .q2
    cmp cl, '='
    jne .pdone
    cmp r8b, '='
    jne .ne2
    mov r10d, 3
    mov r11d, P_NE3
    jmp .pdone
.ne2:
    mov r10d, 2
    mov r11d, P_NE2
    jmp .pdone
.q2:
    P3 '.', '.', '.', P_ELLIPSIS
    P3 '>', '>', '>', P_USHR
    P3 '&', '&', '=', P_ANDANDEQ
    P3 '|', '|', '=', P_OROREQ
    P3 '?', '?', '=', P_NULLEQ
    P2 '<', '=', P_LE
    P2 '>', '=', P_GE
    P2 '&', '&', P_ANDAND
    P2 '|', '|', P_OROR
    P2 '?', '?', P_NULLISH
    P2 '=', '>', P_ARROW
    P2 '+', '+', P_INC
    P2 '-', '-', P_DEC
    P2 '+', '=', P_ADDEQ
    P2 '-', '=', P_SUBEQ
    P2 '*', '=', P_MULEQ
    P2 '/', '=', P_DIVEQ
    P2 '%', '=', P_MODEQ
    P2 '<', '<', P_SHL
    P2 '>', '>', P_SHR
    P2 '*', '*', P_POW
    P2 '&', '=', P_ANDEQ
    P2 '|', '=', P_OREQ
    P2 '^', '=', P_XOREQ
.opt:
    cmp al, '?'
    jne .pdone
    cmp cl, '.'
    jne .pdone
    movzx r9d, r8b
    sub r9d, '0'
    cmp r9d, 9
    jbe .pdone                  ; "a ? .5 : x"
    mov r10d, 2
    mov r11d, P_QDOT
.pdone:
    ; caratteri validi come punteggiatura singola
    cmp r10d, 1
    jne .pok
    mov ecx, r11d
    cmp cl, '{'
    je .pok
    cmp cl, '}'
    je .pok
    cmp cl, '('
    je .pok
    cmp cl, ')'
    je .pok
    cmp cl, '['
    je .pok
    cmp cl, ']'
    je .pok
    cmp cl, ';'
    je .pok
    cmp cl, ','
    je .pok
    cmp cl, '.'
    je .pok
    cmp cl, '<'
    je .pok
    cmp cl, '>'
    je .pok
    cmp cl, '+'
    je .pok
    cmp cl, '-'
    je .pok
    cmp cl, '*'
    je .pok
    cmp cl, '/'
    je .pok
    cmp cl, '%'
    je .pok
    cmp cl, '&'
    je .pok
    cmp cl, '|'
    je .pok
    cmp cl, '^'
    je .pok
    cmp cl, '!'
    je .pok
    cmp cl, '~'
    je .pok
    cmp cl, '?'
    je .pok
    cmp cl, ':'
    je .pok
    cmp cl, '='
    je .pok
    lea rdi, [m_badchar]
    jmp throw_syntax
.pok:
    mov rax, [tok_start]
    movsxd rcx, r10d
    add rax, rcx
    mov [lx_pos], rax
    movsxd rax, r11d
    mov [tok_val], rax
    mov dword [tok_type], TK_PUNCT
.out:
    pop r12
    pop rbx
    ret
