; =============================================================================
;  Girino - html.asm: dal testo HTML all'albero del documento
;  Un solo passaggio sul sorgente, senza copie: i nomi e i testi dei nodi
;  puntano dentro il sorgente (reso minuscolo sul posto dove serve); si copia
;  solo quando un testo contiene entita' (&amp; ...) da tradurre.
;  Tollerante come i browser: tag mai chiusi, chiusure implicite (<p>, <li>,
;  celle di tabella), tag sconosciuti.
; =============================================================================
bits 64
%include "g.inc"

extern sel_touch, css_attr_mut, palloc, mem_eq, str_eq_c, lower_buf, parse_uint

section .rodata
global tag_names
tag_names:
    db "html", 0, "head", 0, "title", 0, "body", 0, "style", 0, "script", 0, "div", 0, "p", 0
    db "span", 0, "a", 0, "h1", 0, "h2", 0, "h3", 0, "h4", 0, "h5", 0, "h6", 0
    db "ul", 0, "ol", 0, "li", 0, "br", 0, "hr", 0, "img", 0, "b", 0, "strong", 0, "i", 0, "em", 0
    db "u", 0, "pre", 0, "code", 0, "table", 0, "tr", 0, "td", 0, "th", 0
    db "button", 0, "input", 0, "form", 0, "center", 0, "blockquote", 0, "meta", 0, "link", 0
    db "header", 0, "footer", 0, "nav", 0, "section", 0, "article", 0, "main", 0, "small", 0
    db "big", 0, "font", 0, "sup", 0, "sub", 0, "label", 0, "textarea", 0, "select", 0
    db "option", 0, "noscript", 0, "tbody", 0, "thead", 0, "tfoot", 0, "dl", 0, "dt", 0, "dd", 0
    db "aside", 0, "figure", 0, "caption", 0, "iframe", 0, "svg", 0, "canvas", 0, "video", 0
    db "audio", 0, "address", 0, "tt", 0, "s", 0, "del", 0, "ins", 0, "mark", 0, "kbd", 0
    db "source", 0, "track", 0, "embed", 0, "param", 0, "wbr", 0, "area", 0, "col", 0, "base", 0
    db 0
; tag senza contenuto (non si chiudono)
void_tags:  db T_BR, T_HR, T_IMG, T_INPUT, T_META, T_LINK, T_SOURCE, T_TRACK, T_EMBED, T_PARAM, T_WBR, T_AREA, T_COL, T_BASE, 0
; tag "a blocco": aprirne uno chiude un <p> rimasto aperto
block_tags: db T_DIV, T_P, T_H1, T_H2, T_H3, T_H4, T_H5, T_H6, T_UL, T_OL, T_PRE, T_TABLE
            db T_BLOCKQUOTE, T_HR, T_FORM, T_HEADER, T_FOOTER, T_NAV, T_SECTION, T_ARTICLE
            db T_MAIN, T_DL, T_ASIDE, T_FIGURE, T_ADDRESS, T_CENTER, 0
; entita' con nome: nome, 0, codice Unicode (dword)
entities:
%macro ENT 2
    db %1, 0
    dd %2
%endmacro
    ENT "amp", '&'
    ENT "lt", '<'
    ENT "gt", '>'
    ENT "quot", '"'
    ENT "apos", 39
    ENT "nbsp", 0xA0
    ENT "copy", 0xA9
    ENT "reg", 0xAE
    ENT "laquo", 0xAB
    ENT "raquo", 0xBB
    ENT "euro", 0x20AC
    ENT "egrave", 0xE8
    ENT "eacute", 0xE9
    ENT "agrave", 0xE0
    ENT "ograve", 0xF2
    ENT "ugrave", 0xF9
    ENT "igrave", 0xEC
    ENT "Egrave", 0xC8
    ENT "hellip", 0x2026
    ENT "mdash", 0x2014
    ENT "ndash", 0x2013
    ENT "rarr", 0x2192
    ENT "larr", 0x2190
    ENT "bull", 0x2022
    ENT "middot", 0xB7
    ENT "times", 0xD7
    ENT "deg", 0xB0
    ENT "rsquo", 0x2019
    ENT "lsquo", 0x2018
    ENT "rdquo", 0x201D
    ENT "ldquo", 0x201C
    db 0
s_id:       db "id", 0
s_class:    db "class", 0

MAXDEPTH    equ 512             ; profondita' massima dell'albero

section .rodata
s_html:     db "html"
s_head:     db "head"
s_body:     db "body"

section .bss
keep_cm:    resb 8              ; 1 = i commenti diventano nodi (frammenti)
cm_start:   resq 1
h_selfc:    resb 1              ; il tag aperto finiva con "/>"

section .text
global html_parse, node_new, node_append, node_remove, get_attr, set_attr, tag_lookup, entity_decode
global text_node_new

; tag_lookup: rdi = nome (minuscolo), rdx = lunghezza -> eax = T_* (0 = sconosciuto)
tag_lookup:
    push rbx
    push r12
    mov rbx, tag_names
    mov r12d, 1
.l:
    cmp byte [rbx], 0
    je .none
    mov rsi, rbx
    push rdi
    push rdx
    call str_eq_c
    pop rdx
    pop rdi
    test eax, eax
    jnz .found
.skip:
    inc rbx
    cmp byte [rbx - 1], 0
    jne .skip
    inc r12d
    jmp .l
.found:
    mov eax, r12d
    jmp .out
.none:
    xor eax, eax
.out:
    pop r12
    pop rbx
    ret

; node_new: edi = tipo, esi = tag -> rax = nodo
node_new:
    push rdi
    push rsi
    mov edi, N_SIZEOF
    call palloc
    pop rsi
    pop rdi
    mov [rax + N_TYPE], edi
    mov [rax + N_TAG], esi
    ret

; text_node_new: rsi = testo, rdx = lunghezza -> rax
text_node_new:
    push rsi
    push rdx
    mov edi, NT_TEXT
    xor esi, esi
    call node_new
    pop rdx
    pop rsi
    mov [rax + N_TEXT], rsi
    mov [rax + N_TLEN], rdx
    ret

; node_append: rdi = genitore, rsi = figlio (in fondo)
node_append:
    cmp dword [rsi + N_TYPE], NT_ELEMENT    ; un testo non sposta regole (:empty si riprova sempre)
    jne .nt
    call sel_touch              ; primo e ultimo figlio, fratelli...
    xchg rdi, rsi
    call sel_touch              ; avi nuovi
    xchg rdi, rsi
.nt:
    mov [rsi + N_PARENT], rdi
    mov qword [rsi + N_NEXT], 0
    mov rax, [rdi + N_LAST]
    mov [rsi + N_PREV], rax
    test rax, rax
    jz .first
    mov [rax + N_NEXT], rsi
    jmp .last
.first:
    mov [rdi + N_FIRST], rsi
.last:
    mov [rdi + N_LAST], rsi
    ret

; node_remove: rdi = nodo -> staccato dal genitore
node_remove:
    mov rax, [rdi + N_PARENT]
    test rax, rax
    jz .ret
    cmp dword [rdi + N_TYPE], NT_ELEMENT
    jne .nt
    xchg rdi, rax
    call sel_touch
    xchg rdi, rax
.nt:
    mov rcx, [rdi + N_PREV]
    mov rdx, [rdi + N_NEXT]
    test rcx, rcx
    jz .first
    mov [rcx + N_NEXT], rdx
    jmp .n
.first:
    mov [rax + N_FIRST], rdx
.n:
    test rdx, rdx
    jz .last
    mov [rdx + N_PREV], rcx
    jmp .done
.last:
    mov [rax + N_LAST], rcx
.done:
    mov qword [rdi + N_PARENT], 0
    mov qword [rdi + N_PREV], 0
    mov qword [rdi + N_NEXT], 0
.ret:
    ret

; get_attr: rdi = nodo, rsi = nome (stringa C) -> rax = valore (0 = non c'e'), rdx = lunghezza
get_attr:
    push rbx
    push r12
    mov r12, rsi
    mov rbx, [rdi + N_ATTRS]
.l:
    test rbx, rbx
    jz .none
    mov rdi, [rbx + A_NAME]
    mov rdx, [rbx + A_NLEN]
    mov rsi, r12
    call str_eq_c
    test eax, eax
    jnz .found
    mov rbx, [rbx + A_NEXT]
    jmp .l
.found:
    mov rax, [rbx + A_VAL]
    mov rdx, [rbx + A_VLEN]
    test rax, rax
    jnz .out
    mov rax, s_id + 2           ; attributo senza valore: stringa vuota, non "assente"
    jmp .out
.none:
    xor eax, eax
    xor edx, edx
.out:
    pop r12
    pop rbx
    ret

; set_attr: rdi = nodo, rsi = nome, rdx = lunghezza, rcx = valore, r8 = lunghezza
; (i testi devono restare validi: non vengono copiati)
set_attr:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov r15, r8
    mov rax, [rbx + N_ATTRS]
.l:
    test rax, rax
    jz .new
    cmp [rax + A_NLEN], r13
    jne .n
    push rax
    mov rdi, [rax + A_NAME]
    mov rsi, r12
    mov rdx, r13
    call mem_eq
    mov ecx, eax
    pop rax
    test ecx, ecx
    jnz .set
.n:
    mov rax, [rax + A_NEXT]
    jmp .l
.new:
    mov edi, A_SIZEOF
    call palloc
    mov [rax + A_NAME], r12
    mov [rax + A_NLEN], r13
    mov rcx, [rbx + N_ATTRS]
    mov [rax + A_NEXT], rcx
    mov [rbx + N_ATTRS], rax
    mov qword [rax + A_VLEN], -1    ; non c'era (diverso da un valore vuoto)
.set:
    push rax
    mov rdi, rbx                ; puo' cambiare le regole CSS?
    mov rsi, r12
    mov rdx, r13
    mov rcx, [rax + A_VAL]
    mov r8, [rax + A_VLEN]
    mov r9, r14
    mov r10, r15
    call css_attr_mut
    pop rax
    mov [rax + A_VAL], r14
    mov [rax + A_VLEN], r15
    mov rdi, r12                ; id e class si tengono a portata di mano
    mov rdx, r13
    mov rsi, s_id
    call str_eq_c
    test eax, eax
    jz .cls
    mov [rbx + N_ID], r14
    mov [rbx + N_IDLEN], r15
    jmp .out
.cls:
    mov rdi, r12
    mov rdx, r13
    mov rsi, s_class
    call str_eq_c
    test eax, eax
    jz .out
    mov [rbx + N_CLASS], r14
    mov [rbx + N_CLASSLEN], r15
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; put_utf8: eax = carattere Unicode, rdi = destinazione -> rdi avanzato
global put_utf8
put_utf8:
    cmp eax, 0x80
    jae .two
    stosb
    ret
.two:
    cmp eax, 0x800
    jae .three
    mov ecx, eax
    shr eax, 6
    or al, 0xC0
    stosb
    mov eax, ecx
    and al, 0x3F
    or al, 0x80
    stosb
    ret
.three:
    mov ecx, eax
    shr eax, 12
    or al, 0xE0
    stosb
    mov eax, ecx
    shr eax, 6
    and al, 0x3F
    or al, 0x80
    stosb
    mov eax, ecx
    and al, 0x3F
    or al, 0x80
    stosb
    ret

; entity_decode: rsi = testo, rdx = lunghezza -> rax, rdx = testo con le entita'
; tradotte (lo stesso, se non ce n'erano)
entity_decode:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rsi
    mov r13, rdx
    xor ecx, ecx
.scan:
    cmp rcx, r13
    jae .same
    cmp byte [r12 + rcx], '&'
    je .work
    inc rcx
    jmp .scan
.same:
    mov rax, r12
    mov rdx, r13
    jmp .out
.work:
    lea rdi, [r13 + 8]
    call palloc
    mov r14, rax                ; inizio della copia
    mov rdi, rax
    mov rsi, r12
    lea r15, [r12 + r13]        ; fine del sorgente
.l:
    cmp rsi, r15
    jae .done
    mov al, [rsi]
    cmp al, '&'
    je .ent
.plain:
    movsb
    jmp .l
.ent:
    lea rbx, [rsi + 1]
    cmp rbx, r15
    jae .plain
    cmp byte [rbx], '#'
    je .num
    mov r8, entities            ; cerca il nome
.name:
    cmp byte [r8], 0
    je .plain
    xor ecx, ecx
.cmp:
    mov al, [r8 + rcx]
    test al, al
    jz .cmpend
    lea r9, [rbx + rcx]
    cmp r9, r15
    jae .next
    cmp al, [r9]
    jne .next
    inc rcx
    jmp .cmp
.cmpend:
    lea r9, [rbx + rcx]
    mov eax, [r8 + rcx + 1]
    mov rsi, r9
    cmp rsi, r15
    jae .emit
    cmp byte [rsi], ';'
    jne .emit
    inc rsi
.emit:
    push rsi
    call put_utf8
    pop rsi
    jmp .l
.next:
    inc r8
    cmp byte [r8 - 1], 0
    jne .next
    add r8, 4
    jmp .name
.num:
    inc rbx
    xor eax, eax
    cmp rbx, r15
    jae .plain
    mov cl, [rbx]
    or cl, 0x20
    cmp cl, 'x'
    je .hex
.dec:
    cmp rbx, r15
    jae .numend
    movzx ecx, byte [rbx]
    sub ecx, '0'
    cmp ecx, 9
    ja .numend
    imul eax, eax, 10
    add eax, ecx
    inc rbx
    jmp .dec
.hex:
    inc rbx
.hx:
    cmp rbx, r15
    jae .numend
    movzx ecx, byte [rbx]
    sub ecx, '0'
    cmp ecx, 9
    jbe .hd
    or ecx, 0x20
    sub ecx, 'a' - '0' - 10
    cmp ecx, 10
    jb .numend
    cmp ecx, 15
    ja .numend
.hd:
    shl eax, 4
    add eax, ecx
    inc rbx
    jmp .hx
.numend:
    mov rsi, rbx
    cmp rsi, r15
    jae .emit
    cmp byte [rsi], ';'
    jne .emit
    inc rsi
    jmp .emit
.done:
    mov rax, r14
    mov rdx, rdi
    sub rdx, r14
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; in_list: al = tag, rsi = lista terminata da 0 -> ZF = 1 se c'e'
in_list:
.l:
    cmp byte [rsi], 0
    je .no
    cmp al, [rsi]
    je .ret
    inc rsi
    jmp .l
.no:
    test rsi, rsi               ; ZF = 0
.ret:
    ret

; ============================================================================
; html_fix: rdi = documento. Come il parser dei browser: c'e' sempre <html> con <head> e <body>
; (prima, senza <body> nel sorgente, document.body era null e il body non aveva il suo margine).
; ============================================================================
html_fix:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov esi, T_HTML
    call hf_child
    mov r12, rax                ; <html>
    test r12, r12
    jnz .haveh
    mov esi, T_HTML
    lea rdi, [s_html]
    mov edx, 4
    call hf_elem
    mov r12, rax
    mov rdi, rbx                ; tutti i figli del documento dentro <html>
    mov rsi, r12
    call hf_moveall
    mov rdi, rbx
    mov rsi, r12
    call node_append
.haveh:
    mov rdi, r12
    mov esi, T_BODY
    call hf_child
    test rax, rax
    jnz .out                    ; il body c'e' gia'
    mov rdi, r12
    mov esi, T_HEAD
    call hf_child
    mov r13, rax                ; <head>
    test r13, r13
    jnz .havehead
    mov esi, T_HEAD
    lea rdi, [s_head]
    mov edx, 4
    call hf_elem
    mov r13, rax
    mov [r13 + N_PARENT], r12   ; in testa a <html>
    mov rax, [r12 + N_FIRST]
    mov [r13 + N_NEXT], rax
    mov [r12 + N_FIRST], r13
    test rax, rax
    jz .nolast
    mov [rax + N_PREV], r13
    jmp .havehead
.nolast:
    mov [r12 + N_LAST], r13
.havehead:
    mov esi, T_BODY
    lea rdi, [s_body]
    mov edx, 4
    call hf_elem
    mov r14, rax                ; <body>
    xor ebp, ebp                ; 1 = e' cominciato il contenuto
    mov r15, [r12 + N_FIRST]
.l:
    test r15, r15
    jz .fine
    mov rbx, r15
    mov r15, [r15 + N_NEXT]
    cmp rbx, r13
    je .l
    test ebp, ebp
    jnz .tobody
    cmp dword [rbx + N_TYPE], NT_TEXT
    je .txt
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    jne .l
    mov eax, [rbx + N_TAG]
    cmp eax, T_TITLE
    je .tohead
    cmp eax, T_META
    je .tohead
    cmp eax, T_LINK
    je .tohead
    cmp eax, T_STYLE
    je .tohead
    cmp eax, T_SCRIPT
    je .tohead
    cmp eax, T_NOSCRIPT
    je .tohead
    jmp .tobody
.txt:                           ; spazi prima del contenuto: restano dove sono
    mov rsi, [rbx + N_TEXT]
    mov rcx, [rbx + N_TLEN]
.ws:
    test rcx, rcx
    jz .l
    cmp byte [rsi], ' '
    ja .tobody
    inc rsi
    dec rcx
    jmp .ws
.tohead:
    mov rdi, rbx
    call node_remove
    mov rdi, r13
    mov rsi, rbx
    call node_append
    jmp .l
.tobody:
    mov ebp, 1
    mov rdi, rbx
    call node_remove
    mov rdi, r14
    mov rsi, rbx
    call node_append
    jmp .l
.fine:
    mov rdi, r12
    mov rsi, r14
    call node_append
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; hf_child: rdi = nodo, esi = tag -> rax = primo figlio elemento con quel tag (0 se manca)
hf_child:
    mov rax, [rdi + N_FIRST]
.l:
    test rax, rax
    jz .r
    cmp dword [rax + N_TYPE], NT_ELEMENT
    jne .n
    cmp [rax + N_TAG], esi
    je .r
.n:
    mov rax, [rax + N_NEXT]
    jmp .l
.r:
    ret

; hf_elem: esi = tag, rdi = nome, edx = lunghezza -> rax = elemento nuovo
hf_elem:
    push rdi
    push rdx
    mov edi, NT_ELEMENT
    call node_new
    pop rdx
    pop rdi
    mov [rax + N_TEXT], rdi
    mov [rax + N_TLEN], rdx
    ret

; hf_moveall: rdi = da, rsi = a: sposta tutti i figli
hf_moveall:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
.l:
    mov rbx, [r12 + N_FIRST]
    test rbx, rbx
    jz .r
    mov rdi, rbx
    call node_remove
    mov rdi, r13
    mov rsi, rbx
    call node_append
    jmp .l
.r:
    pop r13
    pop r12
    pop rbx
    ret

; html_parse: rsi = sorgente (modificabile), rdx = lunghezza, rdi = nodo in cui
; mettere i figli (0 = un documento nuovo) -> rax = quel nodo
; r12 = cursore, r13 = fine, r14 = elemento aperto, r15 = radice
html_parse:
    test rdi, rdi               ; un documento nuovo: poi html/head/body impliciti
    jnz html_parse_raw
    call html_parse_raw
    push rax
    mov rdi, rax
    call html_fix
    pop rax
    ret
html_parse_raw:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rsi
    lea r13, [rsi + rdx]
    mov r15, rdi
    mov byte [keep_cm], 1       ; frammenti (innerHTML): i commenti restano nodi (Svelte, Vue li usano come ancore)
    test r15, r15
    jnz .have
    mov byte [keep_cm], 1       ; anche nel documento (React: <!--$?--> dei confini Suspense)
    mov edi, NT_DOCUMENT
    xor esi, esi
    call node_new
    mov r15, rax
.have:
    mov r14, r15
.text:
    mov rbx, r12                ; --- testo fino al prossimo '<'
.t:
    cmp r12, r13
    jae .flush
    cmp byte [r12], '<'
    je .lt
    inc r12
    jmp .t
.lt:
    lea rax, [r12 + 1]
    cmp rax, r13
    jae .literal
    mov al, [rax]
    cmp al, '/'
    je .flush
    cmp al, '!'
    je .flush
    cmp al, '?'
    je .flush
    or al, 0x20
    cmp al, 'a'
    jb .literal
    cmp al, 'z'
    jbe .flush
.literal:                       ; un '<' che non apre niente: e' testo
    inc r12
    jmp .t
.flush:
    mov rdx, r12
    sub rdx, rbx
    jz .tag
    mov rsi, rbx
    call entity_decode
    mov rsi, rax
    call text_node_new
    mov rdi, r14
    mov rsi, rax
    call node_append
.tag:
    cmp r12, r13
    jae .done
    inc r12                     ; salta '<'
    mov al, [r12]
    cmp al, '!'
    je .bang
    cmp al, '?'
    je .skipgt
    cmp al, '/'
    je .endtag
    ; --- tag di apertura
    mov rbx, r12
.nm:
    cmp r12, r13
    jae .nmend
    mov al, [r12]
    cmp al, ' '
    jbe .nmend
    cmp al, '>'
    je .nmend
    cmp al, '/'
    je .nmend
    inc r12
    jmp .nm
.nmend:
    mov rdx, r12
    sub rdx, rbx
    mov rdi, rbx
    push rdx
    call lower_buf
    pop rdx
    mov rdi, rbx
    push rdx
    call tag_lookup
    pop rdx
    mov ebp, eax                ; tag
    call .implicit
    mov edi, NT_ELEMENT
    mov esi, ebp
    push rdx
    call node_new
    pop rdx
    mov [rax + N_TEXT], rbx
    mov [rax + N_TLEN], rdx
    mov rbx, rax
    mov rdi, r14
    mov rsi, rax
    call node_append
    mov byte [h_selfc], 0
    ; attributi
.attr:
    cmp r12, r13
    jae .opened
    mov al, [r12]
    cmp al, '>'
    je .gt
    cmp al, '/'
    je .slash
    cmp al, ' '
    ja .aname
    inc r12
    jmp .attr
.slash:
    inc r12
    cmp r12, r13
    jae .attr
    cmp byte [r12], '>'
    jne .attr
    mov byte [h_selfc], 1       ; "/>"
    jmp .attr
.aname:
    mov r8, r12
.an:
    cmp r12, r13
    jae .anend
    mov al, [r12]
    cmp al, ' '
    jbe .anend
    cmp al, '='
    je .anend
    cmp al, '>'
    je .anend
    cmp al, '/'
    je .anend
    inc r12
    jmp .an
.anend:
    mov r9, r12
    sub r9, r8                  ; lunghezza del nome
    xor r10d, r10d              ; valore
    xor r11d, r11d
.ws1:
    cmp r12, r13
    jae .aset
    cmp byte [r12], ' '
    ja .eq
    inc r12
    jmp .ws1
.eq:
    cmp byte [r12], '='
    jne .aset
    inc r12
.ws2:
    cmp r12, r13
    jae .aset
    cmp byte [r12], ' '
    ja .val
    inc r12
    jmp .ws2
.val:
    mov al, [r12]
    cmp al, '"'
    je .quoted
    cmp al, 39
    je .quoted
    mov r10, r12
.uv:
    cmp r12, r13
    jae .uvend
    mov al, [r12]
    cmp al, ' '
    jbe .uvend
    cmp al, '>'
    je .uvend
    inc r12
    jmp .uv
.uvend:
    mov r11, r12
    sub r11, r10
    jmp .aset
.quoted:
    mov cl, al
    inc r12
    mov r10, r12
.qv:
    cmp r12, r13
    jae .qvend
    cmp [r12], cl
    je .qvend
    inc r12
    jmp .qv
.qvend:
    mov r11, r12
    sub r11, r10
    cmp r12, r13
    jae .aset
    inc r12
.aset:
    test r9, r9
    jz .attr
    push r8
    push r9
    mov rsi, r10
    mov rdx, r11
    call entity_decode
    mov r10, rax
    mov r11, rdx
    pop r9
    pop r8
    push r8
    push r9
    push r10
    push r11
    mov rdi, r8
    mov rdx, r9
    call lower_buf
    pop r11
    pop r10
    pop r9
    pop r8
    mov rdi, rbx
    mov rsi, r8
    mov rdx, r9
    mov rcx, r10
    mov r8, r11
    call set_attr
    jmp .attr
.gt:
    inc r12
.opened:
    mov eax, ebp
    mov rsi, void_tags
    call in_list
    je .text                    ; senza contenuto: resta aperto il genitore
    cmp byte [h_selfc], 0       ; "/>" chiude solo nei contenuti stranieri (SVG, MathML) e nei
    je .nsc                     ; tag che l'HTML non conosce
    test ebp, ebp
    jz .text
    mov rax, rbx
.sc:
    cmp dword [rax + N_TAG], T_SVG
    je .text
    mov rax, [rax + N_PARENT]
    test rax, rax
    jnz .sc
.nsc:
    cmp ebp, T_SCRIPT
    je .raw
    cmp ebp, T_STYLE
    je .raw
    cmp ebp, T_TEXTAREA
    je .raw
    cmp ebp, T_TITLE
    je .raw
    mov rax, rbx                ; oltre MAXDEPTH livelli l'elemento non si apre: il suo
    mov ecx, MAXDEPTH           ; contenuto va al genitore (come Chrome). Senza limite
.dep:                           ; 100000 <div> annidati esaurivano lo stack (ricorsioni
    mov rax, [rax + N_PARENT]   ; di stile e impaginazione)
    test rax, rax
    jz .open
    dec ecx
    jnz .dep
    jmp .text
.open:
    mov r14, rbx
    jmp .text
.raw:                           ; contenuto preso alla lettera fino a "</nome"
    mov r8, r12
    mov r9, [rbx + N_TLEN]
.rw:
    lea rax, [r12 + r9 + 2]
    cmp rax, r13
    ja .rwend
    cmp word [r12], '</'
    jne .rwn
    xor ecx, ecx
.rwc:
    cmp rcx, r9
    jae .rwfound
    mov al, [r12 + rcx + 2]
    or al, 0x20
    mov rdx, [rbx + N_TEXT]
    cmp al, [rdx + rcx]
    jne .rwn
    inc rcx
    jmp .rwc
.rwn:
    inc r12
    jmp .rw
.rwend:
    mov r12, r13
.rwfound:
    mov rdx, r12
    sub rdx, r8
    jz .rawdone
    mov rsi, r8
    cmp ebp, T_TITLE            ; titolo e caselle di testo: con le entita' risolte
    je .rawent
    cmp ebp, T_TEXTAREA
    jne .rawtxt
.rawent:
    call entity_decode
    mov rsi, rax
.rawtxt:
    call text_node_new
    mov rdi, rbx
    mov rsi, rax
    call node_append
.rawdone:
    cmp r12, r13
    jae .done
.rawgt:
    cmp r12, r13
    jae .done
    inc r12
    cmp byte [r12 - 1], '>'
    jne .rawgt
    jmp .text
.bang:
    lea rax, [r12 + 3]
    cmp rax, r13
    ja .skipgt
    cmp word [r12 + 1], '--'
    jne .skipgt
    add r12, 3                  ; commento: fino a "-->"
    mov [cm_start], r12
.cm:
    lea rax, [r12 + 3]
    cmp rax, r13
    ja .cmend
    cmp word [r12], '--'
    jne .cmn
    cmp byte [r12 + 2], '>'
    je .cmfound
.cmn:
    inc r12
    jmp .cm
.cmfound:
    cmp byte [keep_cm], 0
    je .cmskip
    mov rsi, [cm_start]
    mov rdx, r12
    sub rdx, rsi
    call text_node_new
    mov dword [rax + N_TYPE], NT_COMMENT
    mov rdi, r14
    mov rsi, rax
    call node_append
.cmskip:
    add r12, 3
    jmp .text
.cmend:
    mov r12, r13
    jmp .done
.skipgt:
    cmp r12, r13
    jae .done
    inc r12
    cmp byte [r12 - 1], '>'
    jne .skipgt
    jmp .text
.endtag:
    inc r12
    mov rbx, r12
.en:
    cmp r12, r13
    jae .enend
    mov al, [r12]
    cmp al, '>'
    je .enend
    cmp al, ' '
    jbe .enend
    inc r12
    jmp .en
.enend:
    mov rdx, r12
    sub rdx, rbx
    mov rdi, rbx
    push rdx
    call lower_buf
    pop rdx
    mov rdi, rbx
    push rdx
    call tag_lookup
    pop rdx
    mov ebp, eax
    mov rax, r14                ; risale fino all'elemento con quel nome
.up:
    cmp rax, r15
    je .skipgt                  ; mai aperto: si ignora
    test ebp, ebp
    jz .upname
    cmp [rax + N_TAG], ebp
    je .close
    jmp .upn
.upname:
    cmp [rax + N_TLEN], rdx
    jne .upn
    push rax
    push rdx
    mov rdi, [rax + N_TEXT]
    mov rsi, rbx
    call mem_eq
    mov ecx, eax
    pop rdx
    pop rax
    test ecx, ecx
    jnz .close
.upn:
    mov rax, [rax + N_PARENT]
    jmp .up
.close:
    mov r14, [rax + N_PARENT]
    jmp .skipgt
.done:
    mov rax, r15
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; chiusure implicite prima di aprire il tag ebp (tiene rbx, rdx)
.implicit:
    push rdx
    mov eax, ebp
    mov rsi, block_tags
    call in_list
    jne .i_li
    mov ecx, T_P                ; un blocco chiude il paragrafo aperto
    call .close_upto
.i_li:
    cmp ebp, T_LI
    jne .i_td
    mov ecx, T_LI
    call .close_upto
.i_td:
    cmp ebp, T_TD
    je .cell
    cmp ebp, T_TH
    jne .i_tr
.cell:
    mov ecx, T_TD
    call .close_upto
    mov ecx, T_TH
    call .close_upto
.i_tr:
    cmp ebp, T_TR
    jne .i_opt
    mov ecx, T_TR
    call .close_upto
.i_opt:
    cmp ebp, T_OPTION
    jne .i_dd
    mov ecx, T_OPTION
    call .close_upto
.i_dd:
    cmp ebp, T_DT
    je .dd
    cmp ebp, T_DD
    jne .i_done
.dd:
    mov ecx, T_DT
    call .close_upto
    mov ecx, T_DD
    call .close_upto
.i_done:
    pop rdx
    ret
; se tra gli elementi aperti (senza uscire da un contenitore) c'e' il tag ecx, lo chiude
.close_upto:
    mov rax, r14
.cu:
    cmp rax, r15
    je .curet
    mov edx, [rax + N_TAG]
    cmp edx, ecx
    je .cuclose
    cmp edx, T_TABLE            ; i contenitori fermano la ricerca
    je .curet
    cmp edx, T_BODY
    je .curet
    cmp ecx, T_LI
    jne .cu1
    cmp edx, T_UL
    je .curet
    cmp edx, T_OL
    je .curet
    jmp .cun
.cu1:
    cmp ecx, T_P
    jne .cu2
    cmp edx, T_DIV
    je .curet
    cmp edx, T_TD
    je .curet
    cmp edx, T_LI
    je .curet
    cmp edx, T_BLOCKQUOTE
    je .curet
    jmp .cun
.cu2:
    cmp ecx, T_TR
    je .cun
    cmp edx, T_TR               ; celle: non oltre la riga
    je .curet
.cun:
    mov rax, [rax + N_PARENT]
    jmp .cu
.cuclose:
    mov r14, [rax + N_PARENT]
.curet:
    ret
