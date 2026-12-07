; =============================================================================
;  Girino - jslex.asm: lessico JavaScript
;  Legge il programma un pezzo (token) alla volta. Gli identificatori e le
;  stringhe diventano stringhe "uniche": per confrontarli basta il puntatore.
; =============================================================================
bits 64
%include "g.inc"
%include "js.inc"

extern page_ptr
extern palloc, intern_bytes, str_new, str_to_num, throw_syntax, ast_keep

section .bss
global lx_beg
global lx_pos, lx_end, tok_type, tok_nl, tok_val, tok_len, lx_line, tok_start
lx_beg:     resq 1              ; inizio del testo (per i messaggi d'errore)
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
global next_token, lex_set, str_escape, tpl_expr_end

; lex_set: rdi = inizio, rsi = byte -> prepara la lettura del primo token
lex_set:
    mov [lx_beg], rdi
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

; tpl_end: rsi = dopo la ` di apertura, rdx = fine -> rax = dopo la ` di chiusura (0 = non chiuso).
; Le ${ } possono contenere stringhe, commenti e altri modelli (styled-components, lit...).
tpl_end:
    cmp rsi, rdx
    jae .no
    mov al, [rsi]
    inc rsi
    cmp al, '\'
    jne .a
    inc rsi
    jmp tpl_end
.a:
    cmp al, '`'
    je .yes
    cmp al, '$'
    jne tpl_end
    cmp rsi, rdx
    jae tpl_end
    cmp byte [rsi], '{'
    jne tpl_end
    inc rsi
    call tpl_expr_end
    test rax, rax
    jz .no
    lea rsi, [rax + 1]
    jmp tpl_end
.yes:
    mov rax, rsi
    ret
.no:
    xor eax, eax
    ret

; tpl_expr_end: rsi = dopo "${", rdx = fine -> rax = la } gemella (0 = non chiusa); rsi resta
tpl_expr_end:
    push rsi
    push rbx
    xor ebx, ebx                ; graffe aperte dentro l'espressione
    mov r10d, '('               ; ultimo carattere significativo (regex o divisione?)
    jmp .l
.sig:
    mov r10d, eax
.l:
    cmp rsi, rdx
    jae .no
    movzx eax, byte [rsi]
    inc rsi
    cmp al, ' '
    jbe .l
    cmp al, '{'
    jne .c1
    inc ebx
    jmp .sig
.c1:
    cmp al, '}'
    jne .c2
    test ebx, ebx
    jz .found
    dec ebx
    jmp .sig
.c2:
    cmp al, '`'
    jne .c3
    push r10
    call tpl_end                ; modello annidato
    pop r10
    test rax, rax
    jz .no
    mov rsi, rax
    mov r10d, ')'
    jmp .l
.c3:
    cmp al, '"'
    je .str
    cmp al, "'"
    je .str
    cmp al, '/'
    jne .sig
    cmp rsi, rdx
    jae .l
    cmp byte [rsi], '/'
    je .line
    cmp byte [rsi], '*'
    je .blk0
    push rdi                    ; dopo un operatore o una parentesi aperta: regex
    lea rdi, [rx_before]
    mov ecx, rx_before_len
    push rax
    mov eax, r10d
    repne scasb
    pop rax
    pop rdi
    jne .sig                    ; divisione
.rx:
    xor ecx, ecx                ; dentro [ ]
.rx1:
    cmp rsi, rdx
    jae .no
    mov al, [rsi]
    inc rsi
    cmp al, '\'
    jne .rx2
    inc rsi
    jmp .rx1
.rx2:
    cmp al, '['
    jne .rx3
    mov ecx, 1
    jmp .rx1
.rx3:
    cmp al, ']'
    jne .rx4
    xor ecx, ecx
    jmp .rx1
.rx4:
    cmp al, '/'
    jne .rx1
    test ecx, ecx
    jnz .rx1
    mov r10d, ')'
    jmp .l
.blk0:
    inc rsi
.blk:                           ; /* ... */
    lea rcx, [rsi + 1]
    cmp rcx, rdx
    jae .no
    cmp word [rsi], '*/'
    je .blke
    inc rsi
    jmp .blk
.blke:
    add rsi, 2
    jmp .l
.line:                          ; // ... fine riga
    cmp rsi, rdx
    jae .no
    cmp byte [rsi], 10
    je .l
    inc rsi
    jmp .line
.str:
    mov cl, al
.s1:
    cmp rsi, rdx
    jae .no
    mov al, [rsi]
    inc rsi
    cmp al, '\'
    jne .s2
    inc rsi
    jmp .s1
.s2:
    cmp al, cl
    jne .s1
    mov r10d, ')'
    jmp .l
.found:
    lea rax, [rsi - 1]
    pop rbx
    pop rsi
    ret
.no:
    xor eax, eax
    pop rbx
    pop rsi
    ret

section .rodata
rx_before:  db "(,=:[!&|?{};+-*%<>~^"
rx_before_len equ $ - rx_before
section .text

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


; regex_allowed: il token precedente (ancora in tok_type/tok_val) ammette una regex? -> eax
regex_allowed:
    mov eax, [tok_type]
    cmp eax, TK_PUNCT
    je .p
    cmp eax, TK_IDENT
    je .id
    cmp eax, TK_EOF
    sete al
    movzx eax, al
    ret
.p:
    mov rax, [tok_val]
    cmp eax, ')'
    je .no
    cmp eax, ']'                ; dopo } si': fine di un blocco o di una funzione
    je .no                      ; ({}/2 non ha senso; se non e' una regex valida
    cmp eax, P_INC              ; si torna comunque alla divisione)
    je .no
    cmp eax, P_DEC
    je .no
    mov eax, 1
    ret
.id:                             ; dopo return, typeof... e' una regex; dopo un nome e' una divisione
    push rsi
    push rdx
    mov rdi, [tok_val]
    lea r8, [rdi + JS_DATA]
    mov r9d, [rdi + JS_LEN]
    lea r10, [rel rx_words]
.w:
    movzx ecx, byte [r10]
    test ecx, ecx
    jz .nw
    cmp ecx, r9d
    jne .skip
    lea r11, [r10 + 1]
    xor edx, edx
.cmp:
    mov al, [r11 + rdx]
    cmp al, [r8 + rdx]
    jne .skip
    inc edx
    cmp edx, ecx
    jb .cmp
    mov eax, 1
    jmp .wd
.skip:
    movzx ecx, byte [r10]
    lea r10, [r10 + rcx + 1]
    jmp .w
.nw:
    xor eax, eax
.wd:
    pop rdx
    pop rsi
    ret
.no:
    xor eax, eax
    ret

section .rodata
rx_words:
    db 6, "return"
    db 6, "typeof"
    db 10, "instanceof"
    db 2, "in"
    db 2, "of"
    db 3, "new"
    db 6, "delete"
    db 4, "void"
    db 5, "throw"
    db 4, "case"
    db 2, "do"
    db 4, "else"
    db 5, "yield"
    db 5, "await"
    db 0
section .text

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
    cmp al, 1                   ; nome privato gia' marcato (#x -> byte 1): non e' spazio
    je .tok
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
    cmp al, '/'
    jne .noslash
    call regex_allowed           ; "/" dopo un operatore o all'inizio: e' un'espressione regolare
    test eax, eax
    jz .noslash
    mov rdx, [lx_end]
    mov rbx, rsi
    lea rsi, [rsi + 1]
    xor ecx, ecx                 ; ecx = 1 dentro [ ... ]
.rl:
    cmp rsi, rdx
    jae .rbad
    movzx eax, byte [rsi]
    cmp al, 10
    je .rbad
    cmp al, '\'
    jne .r1
    add rsi, 2
    jmp .rl
.r1:
    test ecx, ecx
    jnz .rin
    cmp al, '['
    jne .r2
    mov ecx, 1
    jmp .rn
.r2:
    cmp al, '/'
    je .rend
    jmp .rn
.rin:
    cmp al, ']'
    jne .rn
    xor ecx, ecx
.rn:
    inc rsi
    jmp .rl
.rend:
    inc rsi
.rf:                             ; i flag: g i m s u y d
    cmp rsi, rdx
    jae .rdone
    mov al, [rsi]
    call ident_char
    jz .rdone
    inc rsi
    mov rdx, [lx_end]
    jmp .rf
.rdone:
    mov [lx_pos], rsi
    mov rdi, rbx
    mov rsi, rsi
    mov rcx, rsi
    sub rcx, rbx
    mov rsi, rcx
    call intern_bytes
    mov [tok_val], rax
    mov dword [tok_type], TK_REGEX
    jmp .out
.rbad:                           ; non e' una regex: resta la divisione
    mov rsi, rbx
    mov rdx, [lx_end]
.noslash:
    movzx eax, byte [rsi]
    cmp al, 1                   ; #x gia' visto (rilettura dopo un tentativo di freccia)
    je .hash
    cmp al, '#'
    jne .nohash
.hash:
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
    cmp al, '\'                ; \u0061bc: un identificatore con escape
    je .ident
    call ident_char
    jnz .ident
    jmp .punct
; ---------------------------------------------------------------- identificatore
.ident:
    mov rbx, rsi
    xor r12d, r12d              ; 1 = contiene escape \uXXXX / \u{...}
.il:
    cmp rsi, rdx
    jae .ie
    mov al, [rsi]
    cmp al, '\'
    je .iesc
    call ident_char
    jz .ie
    inc rsi
    mov rdx, [lx_end]
    jmp .il
.iesc:
    lea rcx, [rsi + 1]
    cmp rcx, rdx
    jae .ie
    cmp byte [rcx], 'u'
    jne .ie
    mov r12d, 1
    add rsi, 2
    cmp rsi, rdx
    jae .ie
    cmp byte [rsi], '{'
    jne .i4
.ib:
    inc rsi
    cmp rsi, rdx
    jae .ie
    cmp byte [rsi], '}'
    jne .ib
    inc rsi
    jmp .il
.i4:
    add rsi, 4
    cmp rsi, rdx
    jbe .il
    mov rsi, rdx
    jmp .il
.ie:
    mov [lx_pos], rsi
    test r12d, r12d
    jnz .idec
    mov rdi, rbx
    mov rcx, rsi
    sub rcx, rbx
    mov rsi, rcx
    call intern_bytes
    mov [tok_val], rax
    mov dword [tok_type], TK_IDENT
    jmp .out
.idec:                          ; si decodifica come una stringa (sempre piu' corto)
    mov rdi, rsi
    sub rdi, rbx
    add rdi, 8
    call palloc
    push rax
    mov rdi, rax
    mov rsi, rbx
    mov rdx, [lx_pos]
    xor r8d, r8d
    call str_escape
    mov rsi, rax
    pop rdi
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
    cmp rsi, rdx                ; 123n: BigInt
    jae .ne0
    cmp byte [rsi], 'n'
    jne .ne0
    mov rdi, rbx
    mov rcx, rsi
    sub rcx, rbx
    inc rsi
    mov [lx_pos], rsi
    mov rsi, rcx
    call str_new
    call ast_keep               ; il nodo dell'albero non e' letto dal GC
    mov [tok_val], rax
    mov dword [tok_type], TK_BIGINT
    jmp .out
.ne0:
    lea rax, [rsi - 1]          ; esadecimale: la n finale l'ha presa il ciclo delle cifre
    cmp rax, rbx
    jbe .ne1
    cmp byte [rbx], '0'
    jne .ne1
    mov al, [rbx + 1]
    or al, 0x20
    cmp al, 'x'
    jne .ne1
    cmp byte [rsi - 1], 'n'
    jne .ne1
    mov rdi, rbx
    mov rcx, rsi
    sub rcx, rbx
    dec rcx
    mov [lx_pos], rsi
    mov rsi, rcx
    call str_new
    call ast_keep               ; il nodo dell'albero non e' letto dal GC
    mov [tok_val], rax
    mov dword [tok_type], TK_BIGINT
    jmp .out
.ne1:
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
    mov rcx, [rsp]              ; il buffer era grande quanto il resto dello
    lea rcx, [rcx + rax + 16]   ; script: si tiene solo cio' che e' scritto
    and rcx, -16                ; (il resto e' ancora a zero, come vuole palloc)
    mov [page_ptr], rcx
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
    push rsi
    call tpl_end                ; anche ${ } con stringhe e modelli annidati
    pop rsi
    test rax, rax
    jz .unterm
.tlines:                        ; le righe del modello
    cmp rsi, rax
    jae .tlok
    cmp byte [rsi], 10
    jne .tln
    inc qword [lx_line]
.tln:
    inc rsi
    jmp .tlines
.tlok:
    mov rsi, rax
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
    cmp al, '>'                 ; >>>=
    jne .q3
    cmp cl, '>'
    jne .q3
    cmp r8b, '>'
    jne .q3
    lea r9, [rsi + 3]
    cmp r9, rdx
    jae .q3
    cmp byte [rsi + 3], '='
    jne .q3
    mov r10d, 4
    mov r11d, P_USHREQ
    jmp .pdone
.q3:
    P3 '.', '.', '.', P_ELLIPSIS
    P3 '<', '<', '=', P_SHLEQ
    P3 '>', '>', '=', P_SHREQ
    P3 '*', '*', '=', P_POWEQ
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
