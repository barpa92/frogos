; =============================================================================
;  Girino - css.asm: fogli di stile e stile calcolato di ogni elemento
;  Le regole restano testo: di ognuna si tengono solo i puntatori a selettore
;  e dichiarazioni dentro il sorgente, in una lista ordinata per importanza
;  (specificita', poi ordine). Per ogni elemento: valori ereditati, poi i
;  valori tipici del tag, poi le regole che lo riguardano, poi style="...".
;  Selettori: tag, .classe, #id, combinazioni, discendente e figlio (>),
;  :link, :first-child, :last-child, :root. Il resto viene ignorato.
; =============================================================================
bits 64
%include "g.inc"

extern palloc, salloc, str_eq_c, get_attr, parse_uint, fetch, url_resolve, cur_url

R_NEXT      equ 0
R_SEL       equ 8
R_SLEN      equ 16
R_DECL      equ 24
R_DLEN      equ 32
R_SPEC      equ 40              ; dword
R_SIZEOF    equ 48

CV_SLOTS    equ 4096            ; variabili CSS (--nome: valore): hash aperto
CV_SIZE     equ 32              ; hash (dword), lunghezza nome (dword), nome, valore, lunghezza valore

section .bss
cv_tab:     resb CV_SLOTS * CV_SIZE
cv_buf:     resb 4096           ; css_subst: valore in costruzione
css_pcolor: resd 1              ; colore del genitore dell'elemento in corso (color: inherit)

section .data
global view_w, media_h
rules:      dq 0
dyn_ptr:    dq 0
view_w:     dd 800              ; larghezza della finestra (per % e vw)
media_h:     dd 600              ; altezza (per le media query)

section .rodata
s_rel:      db "rel", 0
s_media:    db "media", 0
s_atmedia:  db "@media", 0
mq_not:     db "not", 0
mq_only:    db "only", 0
mq_and:     db "and", 0
mq_or:      db "or", 0
mq_screen:  db "screen", 0
mq_all:     db "all", 0
mq_webkit:  db "-webkit-", 0
mq_min:     db "min-", 0
mq_max:     db "max-", 0
mq_orient:  db "orientation", 0
mq_landsc:  db "landscape", 0
mq_portr:   db "portrait", 0
mq_width:   db "width", 0
mq_dwidth:  db "device-width", 0
mq_height:  db "height", 0
mq_dheight: db "device-height", 0
mq_color:   db "color", 0
mq_res:     db "resolution", 0
mq_dpr:     db "device-pixel-ratio", 0
mq_px:      db "px", 0
mq_x:       db "x", 0
mq_dppx:    db "dppx", 0
mq_em:      db "em", 0
mq_rem:     db "rem", 0
mq_dpi:     db "dpi", 0
mq_pt:      db "pt", 0
mq_kws:                         ; caratteristica, valore che vale per Girino
    db "prefers-color-scheme", 0, "light", 0
    db "prefers-reduced-motion", 0, "no-preference", 0
    db "prefers-contrast", 0, "no-preference", 0
    db "prefers-reduced-transparency", 0, "no-preference", 0
    db "prefers-reduced-data", 0, "no-preference", 0
    db "hover", 0, "hover", 0
    db "any-hover", 0, "hover", 0
    db "pointer", 0, "fine", 0
    db "any-pointer", 0, "fine", 0
    db "display-mode", 0, "browser", 0
    db "scripting", 0, "enabled", 0
    db "update", 0, "fast", 0
    db "forced-colors", 0, "none", 0
    db "inverted-colors", 0, "none", 0
    db "color-gamut", 0, "srgb", 0
    db "dynamic-range", 0, "standard", 0
    db "video-dynamic-range", 0, "standard", 0
    db "overflow-block", 0, "scroll", 0
    db "overflow-inline", 0, "scroll", 0
    db 0
mq_bools:                       ; (nome) senza valore: vere
    db "color", 0, "hover", 0, "any-hover", 0, "pointer", 0, "any-pointer", 0
    db "width", 0, "height", 0, "device-width", 0, "device-height", 0
    db "orientation", 0, "prefers-color-scheme", 0, "display-mode", 0
    db "scripting", 0, "update", 0, "resolution", 0, "color-gamut", 0
    db "dynamic-range", 0, 0
s_href:     db "href", 0
s_sheet:    db "stylesheet"
; proprieta' conosciute: nome, 0, poi nella tabella parallela il gestore
props:
    db "color", 0, "background-color", 0, "background", 0, "font-size", 0, "font-weight", 0
    db "background-image", 0, "background-size", 0, "background-position", 0
    db "animation", 0, "animation-name", 0
    db "font-style", 0, "text-align", 0, "text-decoration", 0, "text-decoration-line", 0
    db "margin", 0, "margin-top", 0, "margin-right", 0, "margin-bottom", 0, "margin-left", 0
    db "padding", 0, "padding-top", 0, "padding-right", 0, "padding-bottom", 0, "padding-left", 0
    db "border", 0, "border-width", 0, "border-color", 0, "border-style", 0
    db "width", 0, "height", 0, "max-width", 0, "display", 0, "white-space", 0
    db "list-style", 0, "list-style-type", 0, "visibility", 0
    db "position", 0, "top", 0, "right", 0, "bottom", 0, "left", 0, "inset", 0, "clip", 0, "clip-path", 0, "opacity", 0
    db "fill", 0, "stroke", 0, "stroke-width", 0
    db "flex-direction", 0, "flex-wrap", 0, "flex-flow", 0, 0
align 8
handlers:
    dq p_color, p_bgcolor, p_bg, p_fontsize, p_weight
    dq p_bgimage, p_bgsize, p_bgpos
    dq p_anim, p_anim
    dq p_fstyle, p_align, p_decor, p_decor
    dq p_margin, p_mt, p_mr, p_mb, p_ml
    dq p_padding, p_pt, p_pr, p_pb, p_pl
    dq p_border, p_bwidth, p_bcolor, p_bstyle
    dq p_width, p_height, p_maxw, p_display, p_ws
    dq p_list, p_list, p_visib
    dq p_position, p_top, p_right, p_bottom, p_left, p_inset, p_clip, p_clippath, p_opacity
    dq p_fill, p_stroke, p_swidth
    dq p_fdir, p_fwrap, p_fflow
colors:
%macro COL 2
    db %1, 0
    dd %2
%endmacro
    COL "black", 0x000000
    COL "white", 0xFFFFFF
    COL "red", 0xFF0000
    COL "green", 0x008000
    COL "blue", 0x0000FF
    COL "yellow", 0xFFFF00
    COL "orange", 0xFFA500
    COL "purple", 0x800080
    COL "gray", 0x808080
    COL "grey", 0x808080
    COL "silver", 0xC0C0C0
    COL "maroon", 0x800000
    COL "navy", 0x000080
    COL "teal", 0x008080
    COL "olive", 0x808000
    COL "lime", 0x00FF00
    COL "aqua", 0x00FFFF
    COL "cyan", 0x00FFFF
    COL "fuchsia", 0xFF00FF
    COL "magenta", 0xFF00FF
    COL "pink", 0xFFC0CB
    COL "brown", 0xA52A2A
    COL "gold", 0xFFD700
    COL "lightgray", 0xD3D3D3
    COL "lightgrey", 0xD3D3D3
    COL "darkgray", 0xA9A9A9
    COL "darkgrey", 0xA9A9A9
    COL "lightblue", 0xADD8E6
    COL "darkblue", 0x00008B
    COL "darkred", 0x8B0000
    COL "darkgreen", 0x006400
    COL "whitesmoke", 0xF5F5F5
    COL "lightgreen", 0x90EE90
    COL "lightyellow", 0xFFFFE0
    COL "transparent", NOCOLOR
    db 0
k_auto:     db "auto", 0
k_inheritc: db "inherit", 0
k_curcol:   db "currentcolor", 0
k_cover:    db "cover", 0
k_contain:  db "contain", 0
k_top:      db "top", 0
k_bottom:   db "bottom", 0
k_none:     db "none", 0
k_bold:     db "bold", 0
k_bolder:   db "bolder", 0
k_normal:   db "normal", 0
k_italic:   db "italic", 0
k_oblique:  db "oblique", 0
k_center:   db "center", 0
k_right:    db "right", 0
k_left:     db "left", 0
k_under:    db "underline", 0
k_block:    db "block", 0
k_inline:   db "inline", 0
k_iblock:   db "inline-block", 0
k_listitem: db "list-item", 0
k_flex:     db "flex", 0
k_grid:     db "grid", 0
k_iflex:    db "inline-flex", 0
k_column:   db "column", 0
k_colrev:   db "column-reverse", 0
k_wrap:     db "wrap", 0
k_wraprev:  db "wrap-reverse", 0
k_table:    db "table", 0
k_trow:     db "table-row", 0
k_tcell:    db "table-cell", 0
k_pre:      db "pre", 0
k_prewrap:  db "pre-wrap", 0
k_decimal:  db "decimal", 0
k_small:    db "small", 0
k_large:    db "large", 0
k_xlarge:   db "x-large", 0
k_xxlarge:  db "xx-large", 0
k_link:     db "link", 0
k_root:     db "root", 0
k_first:    db "first-child", 0
k_last:     db "last-child", 0
k_not:      db "not", 0
a_checked_c: db "checked", 0
a_disabled_c: db "disabled", 0
k_only:     db "only-child", 0
k_empty:    db "empty", 0
k_checked:  db "checked", 0
k_disabled: db "disabled", 0
k_enabled:  db "enabled", 0
; pseudo-classi dinamiche: al caricamento, senza interazione, non valgono mai
k_dyn:      db "hover", 0, "focus", 0, "active", 0, "visited", 0, "focus-visible", 0, "focus-within", 0, "target", 0, 0
a_style:    db "style", 0
a_href:     db "href", 0
a_bgcolor:  db "bgcolor", 0
a_align:    db "align", 0
a_width:    db "width", 0
a_color:    db "color", 0
a_border:   db "border", 0
a_type:     db "type", 0
k_hidden:   db "hidden", 0
k_collapse: db "collapse", 0
k_controls: db "controls", 0
k_relative: db "relative", 0
k_absolute: db "absolute", 0
k_fixed:    db "fixed", 0
k_sticky:   db "sticky", 0
k_rect:     db "rect(", 0
k_inset50:  db "inset(50%", 0
k_inset100: db "inset(100%", 0
k_circle0:  db "circle(0", 0

; stile tipico dei tag: tag, poi coppie (campo, valore) terminate da 0xFF.
; Campi: offset dentro lo stile; i valori a 32 bit hanno il bit 7 del campo.
%define B(f, v)  f, v
%define D(f, v)  f | 0x80, (v) & 0xFF, ((v) >> 8) & 0xFF, ((v) >> 16) & 0xFF, ((v) >> 24) & 0xFF
ua:
    db T_HEAD, B(S_DISPLAY, D_NONE), 0xFF
    db T_TITLE, B(S_DISPLAY, D_NONE), 0xFF
    db T_STYLE, B(S_DISPLAY, D_NONE), 0xFF
    db T_SCRIPT, B(S_DISPLAY, D_NONE), 0xFF
    db T_META, B(S_DISPLAY, D_NONE), 0xFF
    db T_LINK, B(S_DISPLAY, D_NONE), 0xFF
    db T_NOSCRIPT, B(S_DISPLAY, D_NONE), 0xFF
    db T_OPTION, B(S_DISPLAY, D_NONE), 0xFF
    db T_AUDIO, B(S_DISPLAY, D_NONE), 0xFF
    db T_SOURCE, B(S_DISPLAY, D_NONE), 0xFF
    db T_TRACK, B(S_DISPLAY, D_NONE), 0xFF
    db T_PARAM, B(S_DISPLAY, D_NONE), 0xFF
    db T_BASE, B(S_DISPLAY, D_NONE), 0xFF  ; <audio> si vede solo con controls (style_tree)
    db T_HTML, B(S_DISPLAY, D_BLOCK), 0xFF
    db T_BODY, B(S_DISPLAY, D_BLOCK), D(S_MT, 8), D(S_MR, 8), D(S_MB, 8), D(S_ML, 8), 0xFF
    db T_DIV, B(S_DISPLAY, D_BLOCK), 0xFF
    db T_P, B(S_DISPLAY, D_BLOCK), D(S_MT, 16), D(S_MB, 16), 0xFF
    db T_H1, B(S_DISPLAY, D_BLOCK), B(S_SCALE, 2), B(S_BOLD, 1), D(S_MT, 20), D(S_MB, 20), 0xFF
    db T_H2, B(S_DISPLAY, D_BLOCK), B(S_SCALE, 2), D(S_MT, 18), D(S_MB, 18), 0xFF
    db T_H3, B(S_DISPLAY, D_BLOCK), B(S_BOLD, 1), D(S_MT, 18), D(S_MB, 18), 0xFF
    db T_H4, B(S_DISPLAY, D_BLOCK), B(S_BOLD, 1), D(S_MT, 16), D(S_MB, 16), 0xFF
    db T_H5, B(S_DISPLAY, D_BLOCK), B(S_BOLD, 1), D(S_MT, 16), D(S_MB, 16), 0xFF
    db T_H6, B(S_DISPLAY, D_BLOCK), B(S_BOLD, 1), D(S_MT, 16), D(S_MB, 16), 0xFF
    db T_UL, B(S_DISPLAY, D_BLOCK), B(S_LIST, 1), D(S_MT, 16), D(S_MB, 16), D(S_PL, 32), 0xFF
    db T_OL, B(S_DISPLAY, D_BLOCK), B(S_LIST, 2), D(S_MT, 16), D(S_MB, 16), D(S_PL, 32), 0xFF
    db T_LI, B(S_DISPLAY, D_LISTITEM), 0xFF
    db T_DL, B(S_DISPLAY, D_BLOCK), D(S_MT, 16), D(S_MB, 16), 0xFF
    db T_DT, B(S_DISPLAY, D_BLOCK), 0xFF
    db T_DD, B(S_DISPLAY, D_BLOCK), D(S_ML, 32), 0xFF
    db T_HR, B(S_DISPLAY, D_BLOCK), D(S_MT, 8), D(S_MB, 8), D(S_BW, 1), D(S_BCOLOR, 0x808080), D(S_FLAGS, SF_MLAUTO | SF_MRAUTO), 0xFF
    db T_PRE, B(S_DISPLAY, D_BLOCK), B(S_PRE, 1), D(S_MT, 16), D(S_MB, 16), 0xFF
    db T_BLOCKQUOTE, B(S_DISPLAY, D_BLOCK), D(S_MT, 16), D(S_MB, 16), D(S_ML, 32), D(S_MR, 32), 0xFF
    db T_FORM, B(S_DISPLAY, D_BLOCK), 0xFF
    db T_HEADER, B(S_DISPLAY, D_BLOCK), 0xFF
    db T_FOOTER, B(S_DISPLAY, D_BLOCK), 0xFF
    db T_NAV, B(S_DISPLAY, D_BLOCK), 0xFF
    db T_SECTION, B(S_DISPLAY, D_BLOCK), 0xFF
    db T_ARTICLE, B(S_DISPLAY, D_BLOCK), 0xFF
    db T_MAIN, B(S_DISPLAY, D_BLOCK), 0xFF
    db T_ASIDE, B(S_DISPLAY, D_BLOCK), 0xFF
    db T_FIGURE, B(S_DISPLAY, D_BLOCK), D(S_MT, 16), D(S_MB, 16), D(S_ML, 32), D(S_MR, 32), 0xFF
    db T_ADDRESS, B(S_DISPLAY, D_BLOCK), B(S_ITALIC, 1), 0xFF
    db T_CENTER, B(S_DISPLAY, D_BLOCK), B(S_ALIGN, 1), 0xFF
    db T_CAPTION, B(S_DISPLAY, D_BLOCK), B(S_ALIGN, 1), 0xFF
    db T_TABLE, B(S_DISPLAY, D_TABLE), 0xFF
    db T_TBODY, B(S_DISPLAY, D_BLOCK), 0xFF
    db T_THEAD, B(S_DISPLAY, D_BLOCK), 0xFF
    db T_TFOOT, B(S_DISPLAY, D_BLOCK), 0xFF
    db T_TR, B(S_DISPLAY, D_ROW), 0xFF
    db T_TD, B(S_DISPLAY, D_CELL), D(S_PT, 2), D(S_PR, 4), D(S_PB, 2), D(S_PL, 4), 0xFF
    db T_TH, B(S_DISPLAY, D_CELL), B(S_BOLD, 1), B(S_ALIGN, 1), D(S_PT, 2), D(S_PR, 4), D(S_PB, 2), D(S_PL, 4), 0xFF
    db T_B, B(S_BOLD, 1), 0xFF
    db T_STRONG, B(S_BOLD, 1), 0xFF
    db T_I, B(S_ITALIC, 1), 0xFF
    db T_EM, B(S_ITALIC, 1), 0xFF
    db T_U, B(S_UNDER, 1), 0xFF
    db T_INS, B(S_UNDER, 1), 0xFF
    db T_A, 0xFF
    db T_MARK, D(S_BG, 0xFFFF00), 0xFF
    db T_IMG, B(S_DISPLAY, D_IBLOCK), 0xFF
    db T_BUTTON, B(S_DISPLAY, D_IBLOCK), 0xFF
    db T_INPUT, B(S_DISPLAY, D_IBLOCK), 0xFF
    db T_SELECT, B(S_DISPLAY, D_IBLOCK), 0xFF
    db T_TEXTAREA, B(S_DISPLAY, D_IBLOCK), 0xFF
    db T_IFRAME, B(S_DISPLAY, D_IBLOCK), 0xFF
    db T_SVG, B(S_DISPLAY, D_IBLOCK), 0xFF
    db T_CANVAS, B(S_DISPLAY, D_IBLOCK), 0xFF
    db T_VIDEO, B(S_DISPLAY, D_IBLOCK), 0xFF
    db T_AUDIO, B(S_DISPLAY, D_NONE), 0xFF
    db 0

section .text
global media_ok
global css_reset, css_add_sheet, style_tree, style_node, apply_decls, css_color

css_reset:
    mov qword [rules], 0
    lea rdi, [cv_tab]           ; via le variabili CSS della pagina di prima
    mov ecx, CV_SLOTS * CV_SIZE / 8
    xor eax, eax
    rep stosq
    ret

; cv_slot: rsi = nome, ecx = lunghezza -> rax = posto in cv_tab (quello del nome, o uno vuoto)
cv_slot:
    push rbx
    mov eax, 2166136261
    xor edx, edx
.h:
    cmp edx, ecx
    jae .hd
    movzx ebx, byte [rsi + rdx]
    xor eax, ebx
    imul eax, eax, 16777619
    inc edx
    jmp .h
.hd:
    or eax, 1                   ; mai 0 (0 = posto vuoto)
    mov r10d, eax
    mov r11d, eax
.p:
    and r11d, CV_SLOTS - 1
    mov rbx, r11
    shl rbx, 5
    lea rbx, [cv_tab + rbx]
    cmp dword [rbx], 0
    je .empty
    cmp [rbx], r10d
    jne .nx
    cmp [rbx + 4], ecx
    jne .nx
    push rcx                    ; stesso hash e lunghezza: confronta il nome
    push rsi
    mov rdi, [rbx + 8]
    repe cmpsb
    pop rsi
    pop rcx
    je .found
.nx:
    inc r11d
    jmp .p
.empty:
    mov [rbx], r10d
    mov [rbx + 4], ecx
    mov [rbx + 8], rsi
    mov qword [rbx + 16], 0
    mov dword [rbx + 24], -1    ; -1 = non ancora definita
.found:
    mov rax, rbx
    pop rbx
    ret

; css_subst: rsi = valore, rdx = fine -> rsi, rdx = valore con var(--x[, riserva]) sostituite
; (in memoria temporanea); CF = 1 se una variabile manca e non c'e' riserva (dichiarazione da ignorare)
css_subst:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r14d, 4                 ; giri: un valore puo' contenere altre var()
.round:
    mov r12, rsi
    mov r13, rdx
    lea rbx, [cv_buf]           ; uscita
    mov r15, rbx                ; cursore di uscita
    xor ecx, ecx                ; 1 = sostituita almeno una
    push rcx
.l:
    cmp r12, r13
    jae .done
    lea rax, [r15 + 8]
    lea rdx, [rbx + 4000]
    cmp rax, rdx
    jae .done
    lea rax, [r12 + 4]
    cmp rax, r13
    ja .copy
    cmp dword [r12], 'var('
    je .var
.copy:
    mov al, [r12]
    mov [r15], al
    inc r12
    inc r15
    jmp .l
.var:
    mov qword [rsp], 1
    add r12, 4
.sp1:
    cmp r12, r13
    jae .done
    cmp byte [r12], ' '
    ja .nm
    inc r12
    jmp .sp1
.nm:
    mov rsi, r12                ; nome fino a ',' o ')' o spazio
.nme:
    cmp r12, r13
    jae .nmd
    mov al, [r12]
    cmp al, ','
    je .nmd
    cmp al, ')'
    je .nmd
    cmp al, ' '
    jbe .nmd
    inc r12
    jmp .nme
.nmd:
    mov rcx, r12
    sub rcx, rsi
    push r12
    call cv_slot
    pop r12
    mov r8, rax
    xor r9d, r9d                ; riserva: inizio (o 0)
    xor r10d, r10d              ; e fine
.fb:                            ; fino alla ')' che chiude (anche con parentesi dentro la riserva)
    cmp r12, r13
    jae .close
    mov al, [r12]
    cmp al, ')'
    je .close
    cmp al, ','
    jne .fbn
    test r9, r9
    jnz .fbn
    lea r9, [r12 + 1]
.fbn:
    inc r12
    cmp al, '('
    jne .fb
    mov edx, 1                  ; parentesi dentro la riserva
.par:
    cmp r12, r13
    jae .close
    mov al, [r12]
    inc r12
    cmp al, '('
    jne .p1
    inc edx
.p1:
    cmp al, ')'
    jne .par
    dec edx
    jnz .par
    jmp .fb
.close:
    mov r10, r12
    cmp r12, r13
    jae .cl2
    inc r12                     ; via la ')'
.cl2:
    cmp dword [r8 + 24], -1
    je .usefb
    mov rsi, [r8 + 16]          ; il valore della variabile
    mov ecx, [r8 + 24]
    jmp .put
.usefb:
    test r9, r9
    jz .missing
    mov rsi, r9
    mov rcx, r10
    sub rcx, r9
.put:
    lea rax, [r15 + rcx]
    lea rdx, [rbx + 4000]
    cmp rax, rdx
    jae .done
    mov rdi, r15
    rep movsb
    mov r15, rdi
    jmp .l
.missing:
    pop rcx
    stc
    jmp .ret
.done:
    pop rcx
    push rcx                    ; il risultato si copia nella memoria temporanea, solo i byte usati
    mov rdi, r15
    sub rdi, rbx
    push rdi
    inc rdi
    call salloc
    pop rcx
    mov rdi, rax
    mov rsi, rbx
    push rax
    rep movsb
    pop rsi
    mov rdx, rdi
    pop rcx
    test ecx, ecx
    jz .ok                      ; nessuna var(): finito
    dec r14d
    jz .ok
    mov rax, rsi                ; c'e' ancora "var(" ?
.chk:
    lea rcx, [rax + 4]
    cmp rcx, rdx
    ja .ok
    cmp dword [rax], 'var('
    je .round
    inc rax
    jmp .chk
.ok:
    clc
.ret:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; --- piccoli attrezzi sul testo ------------------------------------------------------
; skip_ws: rsi = cursore, rdx = fine -> rsi sul primo carattere non bianco
skip_ws:
    cmp rsi, rdx
    jae .ret
    cmp byte [rsi], ' '
    ja .ret
    inc rsi
    jmp skip_ws
.ret:
    ret

; kw_eq: rsi = inizio, rcx = fine del pezzo, rdi = parola chiave (C, minuscola)
; -> eax = 1 se uguali senza badare alle maiuscole. Tiene rsi, rcx, rdx.
kw_eq:
    push rsi
.l:
    mov al, [rdi]
    cmp rsi, rcx
    jae .end
    test al, al
    jz .no
    mov ah, [rsi]
    cmp ah, 'A'
    jb .c
    cmp ah, 'Z'
    ja .c
    or ah, 0x20
.c:
    cmp al, ah
    jne .no
    inc rsi
    inc rdi
    jmp .l
.end:
    test al, al
    sete al
    movzx eax, al
    pop rsi
    ret
.no:
    xor eax, eax
    pop rsi
    ret

; token: rsi = cursore, rdx = fine -> rsi = inizio del prossimo pezzo, rcx = sua
; fine (le parentesi tengono insieme "rgb(1, 2, 3)"); rsi = rcx se non ce ne sono piu'
token:
    call skip_ws
    mov rcx, rsi
    xor r8d, r8d                ; profondita' delle parentesi
.l:
    cmp rcx, rdx
    jae .ret
    mov al, [rcx]
    cmp al, '('
    jne .a
    inc r8d
.a:
    cmp al, ')'
    jne .b
    dec r8d
.b:
    test r8d, r8d
    jg .n
    cmp al, ' '
    jbe .ret
    cmp al, ','
    je .ret
    cmp al, '!'
    je .ret
.n:
    inc rcx
    jmp .l
.ret:
    ret

; css_len: rsi = inizio, rcx = fine del pezzo -> eax = px, AUTO o PCT | n;
; CF = 1 se non e' una lunghezza. r9d = scala del font (per em). Tiene rsi, rcx, rdx.
css_len:
    push rbx
    push rsi
    push rdx
    push rcx
    mov rdi, k_auto
    call kw_eq
    mov r11, rcx
    test eax, eax
    jnz .auto
    xor ebx, ebx                ; segno
    cmp rsi, r11
    jae .bad
    cmp byte [rsi], '-'
    jne .p
    inc ebx
    inc rsi
.p:
    cmp byte [rsi], '+'
    jne .digits
    inc rsi
.digits:
    xor eax, eax                ; valore x 100
    xor r8d, r8d                ; cifre viste
.int:
    cmp rsi, r11
    jae .unit
    movzx edx, byte [rsi]
    sub edx, '0'
    cmp edx, 9
    ja .dot
    imul eax, eax, 10
    add eax, edx
    inc rsi
    inc r8d
    jmp .int
.dot:
    imul eax, eax, 100
    cmp byte [rsi], '.'
    jne .unit2
    inc rsi
    mov r10d, 10
.frac:
    cmp rsi, r11
    jae .unit2
    movzx edx, byte [rsi]
    sub edx, '0'
    cmp edx, 9
    ja .unit2
    inc r8d
    inc rsi
    test r10d, r10d
    jz .frac
    imul edx, r10d
    add eax, edx
    xor edx, edx
    cmp r10d, 10
    jne .f2
    mov r10d, 1
    jmp .frac
.f2:
    xor r10d, r10d
    jmp .frac
.unit:
    imul eax, eax, 100
.unit2:
    test r8d, r8d
    jz .bad
    mov r8, r11
    sub r8, rsi                 ; lunghezza dell'unita'
    xor edx, edx
    cmp r8, 0
    je .px
    mov r10b, [rsi]
    or r10b, 0x20
    cmp r10b, '%'|0x20
    je .pct
    cmp r8, 2
    jb .bad
    mov r10w, [rsi]
    or r10w, 0x2020
    cmp r10w, 'px'
    je .px
    cmp r10w, 'em'
    je .em
    cmp r10w, 're'              ; rem
    je .em16
    cmp r10w, 'pt'
    je .pt
    cmp r10w, 'vw'
    je .vw
    cmp r10w, 'vh'
    je .vh
    cmp r10w, 'ch'
    je .ch
    jmp .bad
.pct:
    mov ecx, 100
    div ecx
    or eax, PCT
    jmp .signed
.em:
    shl eax, 4
    imul eax, r9d
    jmp .px
.em16:
    shl eax, 4
    jmp .px
.ch:
    shl eax, 3
    jmp .px
.pt:
    shl eax, 2
    mov ecx, 3
    div ecx
    xor edx, edx
    jmp .px
.vw:
    imul eax, [view_w]
    mov ecx, 100
    div ecx
    xor edx, edx
    jmp .px
.vh:
    imul eax, eax, 6            ; altezza di riferimento: 600
.px:
    mov ecx, 100
    xor edx, edx
    div ecx
.signed:
    test ebx, ebx
    jz .ok
    test eax, PCT
    jnz .ok
    neg eax
.ok:
    clc
    jmp .out
.auto:
    mov eax, AUTO
    clc
    jmp .out
.bad:
    stc
.out:
    pop rcx
    pop rdx
    pop rsi
    pop rbx
    ret

; css_color: rsi = inizio, rcx = fine del pezzo -> eax = colore; CF se non lo e'.
; Tiene rsi, rcx, rdx.
css_color:
    push rbx
    push rsi
    push rdx
    push rcx
    cmp rsi, rcx
    jae .bad
    cmp byte [rsi], '#'
    je .hex
    mov eax, [rsi]
    or eax, 0x20202020
    cmp eax, 'rgb('
    je .rgb
    cmp eax, 'rgba'
    je .rgba
    mov rbx, colors
.name:
    cmp byte [rbx], 0
    je .bad
    mov rdi, rbx
    call kw_eq
    mov r8, rbx
.skip:
    inc r8
    cmp byte [r8 - 1], 0
    jne .skip
    test eax, eax
    jnz .found
    lea rbx, [r8 + 4]
    jmp .name
.found:
    mov eax, [r8]
    jmp .ok
.rgba:
    inc rsi
.rgb:
    add rsi, 4
    xor ebx, ebx
    mov r8d, 3
.comp:
    cmp rsi, rcx
    jae .bad
    movzx eax, byte [rsi]
    sub eax, '0'
    cmp eax, 9
    jbe .cnum
    inc rsi
    jmp .comp
.cnum:
    mov rdx, rcx
    push r8
    push rcx
    call parse_uint
    pop rcx
    pop r8
    cmp eax, 255
    jbe .c8
    mov eax, 255
.c8:
    shl ebx, 8
    or ebx, eax
.cskip:                         ; via il resto del numero (decimali, %)
    cmp rsi, rcx
    jae .cnext
    mov al, [rsi]
    cmp al, ','
    je .cnext
    cmp al, ' '
    je .cnext
    cmp al, ')'
    je .cnext
    inc rsi
    jmp .cskip
.cnext:
    dec r8d
    jnz .comp
    mov eax, ebx
    call css_alpha              ; quarto numero (rgba(r,g,b,a) o rgb(r g b / a)): trasparenza
    jmp .ok
.hex:
    inc rsi
    mov r8, rcx
    sub r8, rsi                 ; cifre
    xor ebx, ebx
    xor r11d, r11d
.hx:
    cmp r11, r8
    jae .hxend
    cmp r11, 6
    jae .hxend
    movzx eax, byte [rsi + r11]
    sub eax, '0'
    cmp eax, 9
    jbe .hd
    or eax, 0x20
    sub eax, 'a' - '0' - 10
    cmp eax, 10
    jb .bad
    cmp eax, 15
    ja .bad
.hd:
    shl ebx, 4
    or ebx, eax
    inc r11
    jmp .hx
.hxend:
    mov eax, ebx
    cmp r8, 8                   ; #rrggbbaa
    jne .h6
    movzx edx, byte [rsi + 6]
    call hexval
    mov r11d, edx
    shl r11d, 4
    movzx edx, byte [rsi + 7]
    call hexval
    or edx, r11d
    call css_alpha_set
    jmp .ok
.h6:
    cmp r8, 6
    jae .ok
    cmp r8, 3                   ; #rgb -> #rrggbb
    jb .bad
    cmp r8, 4
    ja .bad
    jne .h3
    shr ebx, 4                  ; #rgba: via l'alfa
.h3:
    mov eax, ebx
    and eax, 0xF00
    shl eax, 8
    mov edx, ebx
    and edx, 0x0F0
    shl edx, 4
    or eax, edx
    mov edx, ebx
    and edx, 0x00F
    or eax, edx
    mov edx, eax
    shl edx, 4
    or eax, edx
.ok:
    clc
    jmp .out
.bad:
    stc
.out:
    pop rcx
    pop rdx
    pop rsi
    pop rbx
    ret

; hexval: edx = carattere esadecimale -> edx = valore (0 se non lo e')
hexval:
    sub edx, '0'
    cmp edx, 9
    jbe .r
    or edx, 0x20
    sub edx, 'a' - '0' - 10
    cmp edx, 15
    jbe .r
    xor edx, edx
.r:
    ret

; css_alpha: eax = colore, rsi = dopo il terzo numero, rcx = fine -> se c'e' un quarto numero
; (0.6, .6, 1, 60%) la trasparenza va nel byte alto: 0 opaco, 255 invisibile (= NOCOLOR)
css_alpha:
.s:
    cmp rsi, rcx
    jae .ret
    mov dl, [rsi]
    cmp dl, ')'
    je .ret
    cmp dl, '.'
    je .num
    cmp dl, '0'
    jb .n
    cmp dl, '9'
    jbe .num
.n:
    inc rsi
    jmp .s
.num:                           ; valore x 1000
    xor edx, edx
    xor r8d, r8d                ; cifre dopo il punto
    xor r9d, r9d                ; punto visto
.d:
    cmp rsi, rcx
    jae .e
    movzx r10d, byte [rsi]
    cmp r10b, '.'
    jne .d1
    mov r9d, 1
    inc rsi
    jmp .d
.d1:
    sub r10d, '0'
    cmp r10d, 9
    ja .e
    inc rsi
    test r9d, r9d
    jz .int
    cmp r8d, 3
    jae .d
    inc r8d
    imul edx, edx, 10
    add edx, r10d
    jmp .d
.int:
    imul edx, edx, 10
    add edx, r10d
    jmp .d
.e:                             ; porta a millesimi
    cmp r8d, 3
    jae .e2
    imul edx, edx, 10
    inc r8d
    jmp .e
.e2:
    test r9d, r9d               ; senza punto: intero (1) gia' x1000 dal ciclo? no: x1000 ora
    jnz .e3
    cmp rsi, rcx
    jae .e3
    cmp byte [rsi], '%'         ; 60% -> 600 millesimi... qui edx = 60000: /100
    jne .e3
    push rax
    mov eax, edx
    xor edx, edx
    mov r10d, 100
    div r10d
    mov edx, eax
    pop rax
.e3:
    cmp edx, 1000
    jbe .e4
    mov edx, 1000
.e4:
    imul edx, edx, 255          ; alfa 0..255
    push rax
    mov eax, edx
    xor edx, edx
    mov r10d, 1000
    div r10d
    mov edx, eax
    pop rax
    jmp css_alpha_set
.ret:
    ret
css_alpha_set:                  ; edx = alfa 0..255
    and eax, 0xFFFFFF
    test edx, edx
    jz .inv
    cmp edx, 255
    jae .none
    mov r8d, 255
    sub r8d, edx
    shl r8d, 24
    or eax, r8d
.none:
    ret
.inv:
    mov eax, NOCOLOR
    ret

; ============================================================================
;  Fogli di stile
; ============================================================================
; ============================================================================
;  Media query (@media, <link media>, <style media>, matchMedia)
; ============================================================================
; media_ok: rsi = testo, rdx = lunghezza -> eax = 1 se vale per questo schermo:
; tipo screen/all, larghezza view_w e altezza media_h in px, tema chiaro,
; puntatore fine, 1 pixel per px. Liste con la virgola, and/or/not, parentesi,
; (min-width: 30em), (width >= 600px), (400px < width <= 50em).
media_ok:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rsi
    lea r13, [rsi + rdx]
    xor ebp, ebp                ; 1: c'e' almeno un termine o una virgola
.query:
    mov r14d, -1                ; valore della query (-1: nessun termine)
    xor r15d, r15d              ; bit 0: not, bit 1: l'ultimo legame e' "or"
.tok:
    call mq_ws
    cmp r12, r13
    jae .qend
    movzx eax, byte [r12]
    cmp al, ','
    je .comma
    cmp al, '('
    je .paren
    call mq_word
    test ecx, ecx
    jz .skipch
    mov rdi, rax
    lea rsi, [mq_not]
    call mq_is
    jne .w1
    or r15d, 1
    jmp .tok
.w1:
    lea rsi, [mq_only]
    call mq_is
    je .tok
    lea rsi, [mq_and]
    call mq_is
    jne .w2
    and r15d, ~2
    jmp .tok
.w2:
    lea rsi, [mq_or]
    call mq_is
    jne .w3
    or r15d, 2
    jmp .tok
.w3:
    mov eax, 1
    lea rsi, [mq_screen]
    call mq_is
    je .term
    lea rsi, [mq_all]
    call mq_is
    je .term
    xor eax, eax                ; print, speech, tipi sconosciuti
    jmp .term
.skipch:
    inc r12
    jmp .tok
.paren:                         ; (condizione) fino alla parentesi gemella
    inc r12
    mov rbx, r12
    mov ecx, 1
.pp:
    mov rsi, r12
    cmp r12, r13
    jae .pfeat
    mov al, [r12]
    inc r12
    cmp al, '('
    jne .pp1
    inc ecx
.pp1:
    cmp al, ')'
    jne .pp
    dec ecx
    jnz .pp
    lea rsi, [r12 - 1]
.pfeat:
    mov rdi, rbx
    call mq_feature
.term:
    mov ebp, 1
    cmp r14d, -1
    je .tset
    test r15d, 2
    jz .tand
    or r14d, eax
    jmp .tok
.tand:
    and r14d, eax
    jmp .tok
.tset:
    mov r14d, eax
    jmp .tok
.comma:
    inc r12
    mov ebp, 1
    call .qres
    jz .query
    jmp .yes
.qend:
    test ebp, ebp               ; testo vuoto: vale sempre
    jz .yes
    call .qres
    jnz .yes
    xor eax, eax
    jmp .out
.yes:
    mov eax, 1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.qres:                          ; ZF = 0 se la query appena finita vale
    mov eax, r14d
    cmp eax, -1
    jne .qr1
    xor eax, eax
.qr1:
    test r15d, 1
    jz .qr2
    xor eax, 1
.qr2:
    test eax, eax
    ret

; mq_feature: rdi..rsi = contenuto di una parentesi -> eax = 0/1
mq_feature:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13, rsi
    call mq_ws
    cmp r12, r13
    jae .false
    mov rbp, r12                ; inizio, per ripartire
    cmp byte [r12], '('
    je .nested
    call mq_isnum
    jnc .range                  ; comincia con un numero: (400px < width)
    call mq_word
    test ecx, ecx
    jz .false
    mov rbx, rax                ; nome
    mov r14d, ecx
    mov rdi, rax
    lea rsi, [mq_not]
    call mq_is
    je .nested
    call mq_ws
    cmp r12, r13
    jae .bool
    cmp byte [r12], ':'
    je .colon
.range:                         ; A op B [op C]
    mov r12, rbp
    call mq_operand
    test edx, edx
    jz .false
    mov r14, rax
    call mq_op
    test eax, eax
    jz .false
    mov r15d, eax
    call mq_operand
    test edx, edx
    jz .false
    mov rbx, rax
    mov rdi, r14
    mov rsi, rax
    mov edx, r15d
    call mq_cmp
    test eax, eax
    jz .false
    call mq_op
    test eax, eax
    jz .true
    mov r15d, eax
    call mq_operand
    test edx, edx
    jz .false
    mov rdi, rbx
    mov rsi, rax
    mov edx, r15d
    call mq_cmp
    jmp .out
.nested:                        ; ((...) and (...)), not (...)
    mov rsi, rbp
    mov rdx, r13
    sub rdx, rbp
    call media_ok
    jmp .out
.bool:                          ; (hover): vale se la caratteristica c'e'
    lea rsi, [mq_bools]
.bl:
    cmp byte [rsi], 0
    je .false
    mov rdi, rbx
    mov ecx, r14d
    call mq_is
    je .true
.bl1:
    lodsb
    test al, al
    jnz .bl1
    jmp .bl
.colon:                         ; (nome: valore)
    inc r12
    mov rdi, rbx
    mov ecx, r14d
    lea rsi, [mq_webkit]        ; -webkit-min-device-pixel-ratio
    call mq_pre
    jne .c0
    add rbx, 8
    sub r14d, 8
.c0:
    mov r15d, 5                 ; '='
    mov rdi, rbx
    mov ecx, r14d
    lea rsi, [mq_min]
    call mq_pre
    jne .c1
    mov r15d, 4                 ; min-: >=
    jmp .c2
.c1:
    lea rsi, [mq_max]
    call mq_pre
    jne .c3
    mov r15d, 2                 ; max-: <=
.c2:
    add rbx, 4
    sub r14d, 4
.c3:
    mov rdi, rbx
    mov ecx, r14d
    call mq_dim
    test edx, edx
    jz .kw
    mov rbx, rax                ; caratteristica numerica
    call mq_operand
    test edx, edx
    jz .false
    mov rdi, rbx
    mov rsi, rax
    mov edx, r15d
    call mq_cmp
    jmp .out
.kw:                            ; caratteristica a parole chiave
    cmp r15d, 5
    jne .false
    call mq_ws
    call mq_word
    test ecx, ecx
    jz .false
    mov rbp, rax                ; valore
    mov r15d, ecx
    mov rdi, rbx
    mov ecx, r14d
    lea rsi, [mq_orient]
    call mq_is
    jne .k0
    lea rsi, [mq_landsc]
    mov eax, [view_w]
    cmp eax, [media_h]
    jae .kcmp
    lea rsi, [mq_portr]
    jmp .kcmp
.k0:
    lea rsi, [mq_kws]           ; coppie nome, valore che vale
.kl:
    cmp byte [rsi], 0
    je .false
    mov rdi, rbx
    mov ecx, r14d
    call mq_is
    je .kfound
.kl1:
    lodsb
    test al, al
    jnz .kl1
.kl2:
    lodsb
    test al, al
    jnz .kl2
    jmp .kl
.kfound:
    inc rsi                     ; dopo il terminatore del nome
.kcmp:
    mov rdi, rbp
    mov ecx, r15d
    call mq_is
    je .true
.false:
    xor eax, eax
    jmp .out
.true:
    mov eax, 1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; mq_ws: salta gli spazi da r12 (fine r13)
mq_ws:
    cmp r12, r13
    jae .r
    cmp byte [r12], ' '
    ja .r
    inc r12
    jmp mq_ws
.r:
    ret

; mq_word: parola [a-z0-9_-] da r12 -> rax = inizio, ecx = lunghezza (r12 avanza)
mq_word:
    mov rax, r12
.l:
    cmp r12, r13
    jae .e
    movzx ecx, byte [r12]
    cmp cl, '-'
    je .ok
    cmp cl, '_'
    je .ok
    cmp cl, '0'
    jb .e
    cmp cl, '9'
    jbe .ok
    or cl, 0x20
    cmp cl, 'a'
    jb .e
    cmp cl, 'z'
    ja .e
.ok:
    inc r12
    jmp .l
.e:
    mov rcx, r12
    sub rcx, rax
    ret

; mq_is: rdi = parola, ecx = lunghezza, rsi = stringa C minuscola -> ZF = 1 se uguali
; (maiuscole ignorate). rsi avanza fin dove coincide; rax, rdi e rcx restano.
mq_is:
    push rax
    push rdi
    push rcx
.l:
    test ecx, ecx
    jz .end
    mov al, [rdi]
    cmp al, 'A'
    jb .c
    cmp al, 'Z'
    ja .c
    or al, 0x20
.c:
    cmp al, [rsi]
    jne .ne
    inc rdi
    inc rsi
    dec ecx
    jmp .l
.end:
    cmp byte [rsi], 0
.ne:
    pop rcx
    pop rdi
    pop rax
    ret

; mq_pre: come mq_is, ma basta che la parola cominci con la stringa
mq_pre:
    push rcx
    push rsi
    xor eax, eax
.n:
    cmp byte [rsi + rax], 0
    je .n1
    inc eax
    jmp .n
.n1:
    cmp eax, ecx
    ja .no
    mov ecx, eax
    call mq_is
    jmp .r
.no:
    test esp, esp               ; ZF = 0
.r:
    pop rsi
    pop rcx
    ret

; mq_dim: rdi = nome, ecx = lunghezza -> rax = valore in millesimi, edx = 1 se numerico
mq_dim:
    lea rsi, [mq_width]
    call mq_is
    je .w
    lea rsi, [mq_dwidth]
    call mq_is
    je .w
    lea rsi, [mq_height]
    call mq_is
    je .h
    lea rsi, [mq_dheight]
    call mq_is
    je .h
    mov eax, 8000               ; 8 bit per colore
    lea rsi, [mq_color]
    call mq_is
    je .ok
    mov eax, 1000               ; 1 dppx
    lea rsi, [mq_res]
    call mq_is
    je .ok
    lea rsi, [mq_dpr]
    call mq_is
    je .ok
    xor edx, edx
    ret
.w:
    mov eax, [view_w]
    jmp .px
.h:
    mov eax, [media_h]
.px:
    imul rax, rax, 1000
.ok:
    mov edx, 1
    ret

; mq_isnum: CF = 0 se a r12 comincia un numero
mq_isnum:
    cmp r12, r13
    jae .no
    movzx eax, byte [r12]
    cmp al, '.'
    je .yes
    cmp al, '-'
    jne .d
    lea rax, [r12 + 1]
    cmp rax, r13
    jae .no
    movzx eax, byte [r12 + 1]
.d:
    cmp al, '0'
    jb .no
    cmp al, '9'
    ja .no
.yes:
    clc
    ret
.no:
    stc
    ret

; mq_operand: numero con unita' o nome (width, height, resolution) da r12
; -> rax = valore in millesimi di px (o di dppx), edx = 1 se valido
mq_operand:
    push rbx
    call mq_ws
    call mq_isnum
    jc .name
    xor ebx, ebx                ; segno
    cmp byte [r12], '-'
    jne .p0
    inc ebx
    inc r12
.p0:
    xor eax, eax                ; parte intera
.p1:
    cmp r12, r13
    jae .p2
    movzx ecx, byte [r12]
    sub ecx, '0'
    cmp ecx, 9
    ja .p2
    imul rax, rax, 10
    add rax, rcx
    inc r12
    jmp .p1
.p2:
    imul rax, rax, 1000
    cmp r12, r13
    jae .unit
    cmp byte [r12], '.'
    jne .unit
    inc r12
    mov r8d, 100                ; tre decimali, gli altri si ignorano
.p3:
    cmp r12, r13
    jae .unit
    movzx ecx, byte [r12]
    sub ecx, '0'
    cmp ecx, 9
    ja .unit
    imul rcx, r8
    add rax, rcx
    push rax
    mov eax, r8d
    xor edx, edx
    mov ecx, 10
    div ecx
    mov r8d, eax
    pop rax
    inc r12
    jmp .p3
.unit:
    test ebx, ebx
    jz .u0
    neg rax
.u0:
    mov rbx, rax
    call mq_word
    mov rdi, rax
    mov rax, rbx
    test ecx, ecx               ; senza unita' (0, rapporti di pixel)
    jz .ok
    lea rsi, [mq_px]
    call mq_is
    je .ok
    lea rsi, [mq_x]
    call mq_is
    je .ok
    lea rsi, [mq_dppx]
    call mq_is
    je .ok
    lea rsi, [mq_em]
    call mq_is
    je .em
    lea rsi, [mq_rem]
    call mq_is
    je .em
    lea rsi, [mq_dpi]
    call mq_is
    je .dpi
    lea rsi, [mq_pt]
    call mq_is
    jne .bad
    imul rax, rbx, 4            ; 1pt = 4/3 px
    cqo
    mov ecx, 3
    idiv rcx
    jmp .ok
.dpi:
    mov rax, rbx
    cqo
    mov ecx, 96
    idiv rcx
    jmp .ok
.em:
    shl rax, 4                  ; 1em = 16px
    jmp .ok
.name:
    call mq_word
    test ecx, ecx
    jz .bad
    mov rdi, rax
    call mq_dim
    pop rbx
    ret
.bad:
    xor edx, edx
    pop rbx
    ret
.ok:
    mov edx, 1
    pop rbx
    ret

; mq_op: operatore di confronto da r12 -> eax = 1 <, 2 <=, 3 >, 4 >=, 5 =, 0 nessuno
mq_op:
    call mq_ws
    xor eax, eax
    cmp r12, r13
    jae .r
    mov cl, [r12]
    cmp cl, '='
    je .eq
    mov eax, 1
    cmp cl, '<'
    je .two
    mov eax, 3
    cmp cl, '>'
    je .two
    xor eax, eax
    ret
.eq:
    inc r12
    mov eax, 5
    ret
.two:
    inc r12
    cmp r12, r13
    jae .r
    cmp byte [r12], '='
    jne .r
    inc r12
    inc eax
.r:
    ret

; mq_cmp: rdi op(edx) rsi, con segno -> eax = 0/1
mq_cmp:
    xor eax, eax
    cmp rdi, rsi
    cmp edx, 1
    je .lt
    cmp edx, 2
    je .le
    cmp edx, 3
    je .gt
    cmp edx, 4
    je .ge
    cmp rdi, rsi
    sete al
    ret
.lt:
    cmp rdi, rsi
    setl al
    ret
.le:
    cmp rdi, rsi
    setle al
    ret
.gt:
    cmp rdi, rsi
    setg al
    ret
.ge:
    cmp rdi, rsi
    setge al
    ret

; css_add_sheet: rsi = testo (modificabile), rdx = lunghezza
css_add_sheet:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rsi
    lea r13, [rsi + rdx]
    mov rax, r12                ; i commenti diventano spazi
.cm:
    lea rcx, [rax + 1]
    cmp rcx, r13
    jae .parse
    cmp word [rax], '/*'
    jne .cmn
.cmb:
    lea rcx, [rax + 1]
    cmp rcx, r13
    jae .cme
    cmp word [rax], '*/'
    je .cmc
    mov byte [rax], ' '
    inc rax
    jmp .cmb
.cmc:
    mov word [rax], '  '
    jmp .cm
.cme:
    mov byte [rax], ' '
    jmp .parse
.cmn:
    inc rax
    jmp .cm
.parse:
    mov rsi, r12
    mov rdx, r13
    call skip_ws
    mov r12, rsi
    cmp r12, r13
    jae .done
    cmp byte [r12], '@'
    je .at
    mov rbx, r12                ; selettori fino a '{'
.sel:
    cmp r12, r13
    jae .done
    cmp byte [r12], '{'
    je .body
    cmp byte [r12], '}'
    je .stray
    inc r12
    jmp .sel
.stray:
    inc r12
    jmp .parse
.body:
    mov r14, r12                ; fine dei selettori
    inc r12
    mov r15, r12                ; dichiarazioni fino a '}'
.decl:
    cmp r12, r13
    jae .rule
    cmp byte [r12], '}'
    je .rule
    inc r12
    jmp .decl
.rule:
    mov rdi, rbx
    mov rsi, r14
    mov rdx, r15
    mov rcx, r12
    call add_rules
    cmp r12, r13
    jae .done
    inc r12
    jmp .parse
.at:                            ; @media: il blocco vale se la query e' vera
    lea rax, [r12 + 6]
    cmp rax, r13
    ja .atskip
    mov rdi, r12
    mov ecx, 6
    lea rsi, [s_atmedia]
    call mq_is
    jne .atskip
    lea rbx, [r12 + 6]          ; la query, fino a '{'
.am1:
    cmp r12, r13
    jae .done
    mov al, [r12]
    inc r12
    cmp al, ';'
    je .parse
    cmp al, '{'
    jne .am1
    mov rsi, rbx
    lea rdx, [r12 - 1]
    sub rdx, rbx
    call media_ok
    mov r15d, eax
    mov r14, r12                ; il contenuto, fino alla graffa gemella
    mov ecx, 1
.am2:
    mov rdx, r12
    cmp r12, r13
    jae .am3
    mov al, [r12]
    inc r12
    cmp al, '{'
    jne .am4
    inc ecx
.am4:
    cmp al, '}'
    jne .am2
    dec ecx
    jnz .am2
    lea rdx, [r12 - 1]
.am3:
    test r15d, r15d
    jz .parse
    mov rsi, r14
    sub rdx, r14
    call css_add_sheet          ; le regole dentro, come un foglio
    jmp .parse
.atskip:                        ; @import, @font-face, @supports...: si saltano
    cmp r12, r13
    jae .done
    mov al, [r12]
    inc r12
    cmp al, ';'
    je .parse
    cmp al, '{'
    jne .at
    mov ecx, 1
.blk:
    cmp r12, r13
    jae .done
    mov al, [r12]
    inc r12
    cmp al, '{'
    jne .b1
    inc ecx
.b1:
    cmp al, '}'
    jne .blk
    dec ecx
    jnz .blk
    jmp .parse
.done:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; add_rules: rdi..rsi = selettori separati da virgole, rdx..rcx = dichiarazioni
add_rules:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15, rcx
.next:
    cmp r12, r13
    jae .out
    mov rbx, r12                ; un selettore: fino alla virgola (non quelle dentro :not(a, b))
    xor ecx, ecx
.c:
    cmp r12, r13
    jae .one
    mov al, [r12]
    cmp al, '('
    jne .c1
    inc ecx
.c1:
    cmp al, ')'
    jne .c2
    dec ecx
.c2:
    cmp al, ','
    jne .c3
    test ecx, ecx
    jle .one
.c3:
    inc r12
    jmp .c
.one:
    mov rsi, rbx
    mov rdx, r12
    call skip_ws
    mov rbx, rsi
    mov rcx, r12
.trim:
    cmp rcx, rbx
    jbe .skip
    cmp byte [rcx - 1], ' '
    ja .have
    dec rcx
    jmp .trim
.have:
    mov rsi, rbx                ; spazi dentro le parentesi (:not(.a, .b)): via, sul posto,
    mov rdi, rbx                ; perche' match_sel legge gli spazi come discendenza
    xor edx, edx
.cp:
    cmp rsi, rcx
    jae .cpd
    mov al, [rsi]
    inc rsi
    cmp al, '('
    jne .cp1
    inc edx
.cp1:
    cmp al, ')'
    jne .cp2
    dec edx
.cp2:
    test edx, edx
    jle .cp3
    cmp al, ' '
    jbe .cp
.cp3:
    mov [rdi], al
    inc rdi
    jmp .cp
.cpd:
    mov rcx, rdi
    ; specificita', e scarto di cio' che non si sa trattare
    xor r8d, r8d
    mov rsi, rbx
    mov r9d, 1                  ; all'inizio di un pezzo
.sp:
    cmp rsi, rcx
    jae .insert
    mov al, [rsi]
    cmp al, '#'
    jne .s1
    add r8d, 100
    jmp .sn0
.s1:
    cmp al, '.'
    jne .s2
    add r8d, 10
    jmp .sn0
.s2:
    cmp al, ':'
    jne .s3
    cmp byte [rsi + 1], ':'     ; pseudo-elementi (::before...): non ci sono
    je .skip
    lea rdi, [rsi + 5]          ; :not( ... ): si salta fino alla parentesi gemella
    cmp rdi, rcx
    ja .nn
    mov eax, [rsi + 1]
    or eax, 0x00202020
    cmp eax, 'not('
    jne .nn
    add rsi, 5
    mov edi, 1
.np:
    cmp rsi, rcx
    jae .skip
    mov al, [rsi]
    inc rsi
    cmp al, '('
    jne .np1
    inc edi
.np1:
    cmp al, ')'
    jne .np
    dec edi
    jnz .np
    add r8d, 10
    xor r9d, r9d
    jmp .sp
.nn:
    push rcx
    push r8
    push r9
    push rsi
    inc rsi
    mov rdi, k_link
    call .pseudo
    mov rdi, k_root
    call .pseudo
    mov rdi, k_first
    call .pseudo
    mov rdi, k_last
    call .pseudo
    mov rdi, k_only
    call .pseudo
    mov rdi, k_empty
    call .pseudo
    mov rdi, k_checked
    call .pseudo
    mov rdi, k_disabled
    call .pseudo
    mov rdi, k_enabled
    call .pseudo
    lea rdi, [k_dyn]            ; (il puntatore in memoria: .pseudo, se accetta, si
    mov [dyn_ptr], rdi          ; aspetta la pila com'era)
.dl:
    mov rdi, [dyn_ptr]
    cmp byte [rdi], 0
    je .dle
    call .pseudo
    mov rdi, [dyn_ptr]
.ds:
    inc rdi
    cmp byte [rdi - 1], 0
    jne .ds
    mov [dyn_ptr], rdi
    jmp .dl
.dle:
    pop rsi
    pop r9
    pop r8
    pop rcx
    jmp .skip                   ; :hover, :not(...) ecc.: regola ignorata
.s3:
    cmp al, '['
    je .skip
    cmp al, '+'
    je .skip
    cmp al, '~'
    je .skip
    cmp al, ' '
    jbe .sep
    cmp al, '>'
    je .sep
    cmp al, '*'
    je .sn0
    test r9d, r9d
    jz .sn
    inc r8d                     ; un nome di tag
.sn0:
    xor r9d, r9d
.sn:
    inc rsi
    jmp .sp
.sep:
    mov r9d, 1
    inc rsi
    jmp .sp
.insert:
    push r8
    push rcx
    mov edi, R_SIZEOF
    call palloc
    pop rcx
    pop r8
    mov [rax + R_SEL], rbx
    sub rcx, rbx
    mov [rax + R_SLEN], rcx
    mov [rax + R_DECL], r14
    mov rcx, r15
    sub rcx, r14
    mov [rax + R_DLEN], rcx
    mov [rax + R_SPEC], r8d
    mov rdx, rules              ; dopo tutte quelle non piu' importanti (R_NEXT = 0)
.pos:
    mov rcx, [rdx]
    test rcx, rcx
    jz .put
    cmp [rcx + R_SPEC], r8d
    ja .put
    mov rdx, rcx
    jmp .pos
.put:
    mov [rax + R_NEXT], rcx
    mov [rdx], rax
.skip:
    inc r12                     ; oltre la virgola
    jmp .next
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
; .pseudo: [rsp+8] = posizione dopo ':' ; rdi = nome accettato: se e' quello,
; si torna a contare (salta il nome) invece di scartare la regola
.pseudo:
    mov rsi, [rsp + 8]
    inc rsi
    mov rcx, [rsp + 32]
    push rsi
.pl:
    cmp rsi, rcx
    jae .pe
    mov al, [rsi]
    cmp al, '-'
    je .pc
    or al, 0x20
    cmp al, 'a'
    jb .pe
    cmp al, 'z'
    ja .pe
.pc:
    inc rsi
    jmp .pl
.pe:
    mov rcx, rsi
    pop rsi
    call kw_eq
    test eax, eax
    jz .pret
    add rsp, 8                  ; via l'indirizzo di ritorno: si riprende il conto
    pop rsi
    pop r9
    pop r8
    mov rsi, rcx
    pop rcx
    add r8d, 10
    xor r9d, r9d
    jmp .sp
.pret:
    ret

; ============================================================================
;  Corrispondenza tra selettori ed elementi
; ============================================================================
; ident_end: rsi = inizio, rdx = fine -> rcx = fine del nome (lettere, cifre, - _)
ident_end:
    mov rcx, rsi
.l:
    cmp rcx, rdx
    jae .ret
    mov al, [rcx]
    cmp al, '-'
    je .n
    cmp al, '_'
    je .n
    cmp al, '0'
    jb .ret
    cmp al, '9'
    jbe .n
    or al, 0x20
    cmp al, 'a'
    jb .ret
    cmp al, 'z'
    ja .ret
.n:
    inc rcx
    jmp .l
.ret:
    ret

; match_compound: rdi = elemento, rsi..rdx = un pezzo di selettore (es. "div.a#b")
; -> eax = 1 se l'elemento lo soddisfa
match_compound:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    jne .no
    cmp byte [r12], '*'
    jne .tag
    inc r12
    jmp .rest
.tag:
    mov rsi, r12
    mov rdx, r13
    call ident_end
    cmp rcx, r12
    je .rest
    mov rax, rcx                ; nome del tag, senza badare alle maiuscole
    sub rax, r12
    cmp rax, [rbx + N_TLEN]
    jne .no
    mov rsi, r12
    mov r8, [rbx + N_TEXT]
.tc:
    cmp rsi, rcx
    jae .tok
    mov al, [rsi]
    cmp al, 'A'
    jb .t1
    cmp al, 'Z'
    ja .t1
    or al, 0x20
.t1:
    cmp al, [r8]
    jne .no
    inc rsi
    inc r8
    jmp .tc
.tok:
    mov r12, rcx
.rest:
    cmp r12, r13
    jae .yes
    mov al, [r12]
    inc r12
    mov rsi, r12
    mov rdx, r13
    cmp al, '#'
    je .id
    cmp al, '.'
    je .class
    cmp al, ':'
    je .pseudo
    jmp .no
.id:
    call ident_end
    mov rax, rcx
    sub rax, r12
    cmp rax, [rbx + N_IDLEN]
    jne .no
    mov rsi, r12
    mov rdi, [rbx + N_ID]
    mov r12, rcx
    mov rcx, rax
    repe cmpsb
    jne .no
    jmp .rest
.class:
    call ident_end
    mov r8, rcx
    sub r8, r12                 ; lunghezza cercata
    mov r9, [rbx + N_CLASS]     ; tra le parole dell'attributo class
    mov r10, [rbx + N_CLASSLEN]
    add r10, r9
.cw:
    cmp r9, r10
    jae .no
    cmp byte [r9], ' '
    ja .cword
    inc r9
    jmp .cw
.cword:
    mov r11, r9
.ce:
    cmp r9, r10
    jae .cend
    cmp byte [r9], ' '
    jbe .cend
    inc r9
    jmp .ce
.cend:
    mov rax, r9
    sub rax, r11
    cmp rax, r8
    jne .cw
    push rcx
    mov rsi, r12
    mov rdi, r11
    mov rcx, r8
    repe cmpsb
    pop rcx
    jne .cw
    mov r12, rcx
    jmp .rest
.pseudo:
    call ident_end
    push rcx
    mov rdi, k_not
    call kw_eq
    test eax, eax
    jz .pn0
    cmp rcx, r13
    jae .pn0
    cmp byte [rcx], '('
    je .pnot
.pn0:
    lea rdi, [k_dyn]            ; :hover, :focus...: mai, al caricamento
.pd:
    cmp byte [rdi], 0
    je .pd2
    push rdi
    call kw_eq
    pop rdi
    test eax, eax
    jnz .pnever
.pds:
    inc rdi
    cmp byte [rdi - 1], 0
    jne .pds
    jmp .pd
.pd2:
    mov rdi, k_only
    call kw_eq
    test eax, eax
    jnz .ponly
    mov rdi, k_empty
    call kw_eq
    test eax, eax
    jnz .pempty
    mov rdi, k_checked
    call kw_eq
    test eax, eax
    jnz .pchecked
    mov rdi, k_disabled
    call kw_eq
    test eax, eax
    jnz .pdisabled
    mov rdi, k_enabled
    call kw_eq
    test eax, eax
    jnz .penabled
    mov rdi, k_link
    call kw_eq
    test eax, eax
    jnz .plink
    mov rdi, k_root
    call kw_eq
    test eax, eax
    jnz .proot
    mov rdi, k_first
    call kw_eq
    test eax, eax
    jnz .pfirst
    mov rdi, k_last
    call kw_eq
    test eax, eax
    jnz .plast
    pop rcx
    jmp .no
.pnever:
    pop rcx
    jmp .no
.pnot:                          ; :not(a, b...): nessuno dei selettori deve valere
    pop rcx
    lea r8, [rcx + 1]           ; inizio del primo selettore
    mov r9, r8
    mov r10d, 1                 ; profondita' delle parentesi
.nl:
    cmp r9, r13
    jae .no
    mov al, [r9]
    cmp al, '('
    jne .n1
    inc r10d
    jmp .nnext
.n1:
    cmp al, ')'
    jne .n2
    dec r10d
    jz .npart
    jmp .nnext
.n2:
    cmp al, ','
    jne .nnext
    cmp r10d, 1
    jne .nnext
.npart:                         ; r8..r9 = un selettore della lista
    push r8
    push r9
    push r10
.tr1:
    cmp r8, r9
    jae .tr2
    cmp byte [r8], ' '
    ja .tr2
    inc r8
    jmp .tr1
.tr2:
    mov rdx, r9
.tr3:
    cmp rdx, r8
    jbe .tr4
    cmp byte [rdx - 1], ' '
    ja .tr4
    dec rdx
    jmp .tr3
.tr4:
    xor eax, eax
    cmp rdx, r8
    je .tr5
    mov rdi, rbx
    mov rsi, r8
    call match_compound
.tr5:
    pop r10
    pop r9
    pop r8
    test eax, eax
    jnz .no                     ; uno vale: :not non vale
    cmp byte [r9], ')'
    je .ndone
    inc r9
    mov r8, r9
    jmp .nl
.nnext:
    inc r9
    jmp .nl
.ndone:
    lea r12, [r9 + 1]
    jmp .rest
.ponly:
    pop r12
    mov rax, rbx
.po1:
    mov rax, [rax + N_PREV]
    test rax, rax
    jz .po2
    cmp dword [rax + N_TYPE], NT_ELEMENT
    je .no
    jmp .po1
.po2:
    mov rax, rbx
.po3:
    mov rax, [rax + N_NEXT]
    test rax, rax
    jz .rest
    cmp dword [rax + N_TYPE], NT_ELEMENT
    je .no
    jmp .po3
.pempty:                        ; nessun elemento figlio e nessun testo
    pop r12
    mov rax, [rbx + N_FIRST]
.pe1:
    test rax, rax
    jz .rest
    cmp dword [rax + N_TYPE], NT_ELEMENT
    je .no
    cmp dword [rax + N_TYPE], NT_TEXT
    jne .pe2
    cmp qword [rax + N_TLEN], 0
    jne .no
.pe2:
    mov rax, [rax + N_NEXT]
    jmp .pe1
.pchecked:
    pop r12
    mov rsi, a_checked_c
    jmp .pattr
.pdisabled:
    pop r12
    mov rsi, a_disabled_c
.pattr:
    mov rdi, rbx
    call get_attr
    test rax, rax
    jz .no
    jmp .rest
.penabled:
    pop r12
    mov eax, [rbx + N_TAG]
    cmp eax, T_INPUT
    je .pen
    cmp eax, T_BUTTON
    je .pen
    cmp eax, T_SELECT
    je .pen
    cmp eax, T_TEXTAREA
    jne .no
.pen:
    mov rdi, rbx
    mov rsi, a_disabled_c
    call get_attr
    test rax, rax
    jnz .no
    jmp .rest
.plink:
    pop r12
    cmp dword [rbx + N_TAG], T_A
    jne .no
    mov rdi, rbx
    mov rsi, a_href
    call get_attr
    test rax, rax
    jz .no
    jmp .rest
.proot:
    pop r12
    cmp dword [rbx + N_TAG], T_HTML
    jne .no
    jmp .rest
.pfirst:
    pop r12
    mov rax, rbx
.pf:
    mov rax, [rax + N_PREV]
    test rax, rax
    jz .rest
    cmp dword [rax + N_TYPE], NT_ELEMENT
    je .no
    jmp .pf
.plast:
    pop r12
    mov rax, rbx
.pl:
    mov rax, [rax + N_NEXT]
    test rax, rax
    jz .rest
    cmp dword [rax + N_TYPE], NT_ELEMENT
    je .no
    jmp .pl
.yes:
    mov eax, 1
    jmp .out
.no:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; match_sel: rdi = elemento, rsi..rdx = selettore intero -> eax = 1 se vale.
; Si legge dalla fine: l'ultimo pezzo riguarda l'elemento, quelli prima i suoi avi.
global match_sel
match_sel:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, r13                ; inizio dell'ultimo pezzo
.back:
    cmp r14, r12
    jbe .last
    mov al, [r14 - 1]
    cmp al, ' '
    jbe .last
    cmp al, '>'
    je .last
    dec r14
    jmp .back
.last:
    mov rdi, rbx
    mov rsi, r14
    mov rdx, r13
    call match_compound
    test eax, eax
    jz .out
    xor r15d, r15d              ; 1 = "figlio diretto" (>)
.sepb:
    cmp r14, r12
    jbe .yes
    mov al, [r14 - 1]
    cmp al, '>'
    jne .s1
    mov r15d, 1
    dec r14
    jmp .sepb
.s1:
    cmp al, ' '
    ja .anc
    dec r14
    jmp .sepb
.anc:
    mov rbx, [rbx + N_PARENT]
    test rbx, rbx
    jz .no
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r14
    call match_sel
    test eax, eax
    jnz .out
    test r15d, r15d
    jz .anc
.no:
    xor eax, eax
    jmp .out
.yes:
    mov eax, 1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  Dichiarazioni: "proprieta': valore; ..."
; ============================================================================
; apply_decls: rdi = stile, rsi = testo, rdx = lunghezza
apply_decls:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    lea r13, [rsi + rdx]
.next:
    mov rsi, r12
    mov rdx, r13
    call skip_ws
    mov r12, rsi
    cmp r12, r13
    jae .out
    mov r14, r12                ; nome fino a ':'
.n:
    cmp r12, r13
    jae .out
    mov al, [r12]
    cmp al, ':'
    je .colon
    cmp al, ';'
    je .semi
    inc r12
    jmp .n
.semi:
    inc r12
    jmp .next
.colon:
    mov r15, r12                ; fine del nome
.nt:
    cmp r15, r14
    jbe .v
    cmp byte [r15 - 1], ' '
    ja .v
    dec r15
    jmp .nt
.v:
    inc r12
    mov r8, r12                 ; valore fino a ';' (non dentro parentesi o virgolette: url(data:...;base64,...))
    xor ecx, ecx                ; parentesi aperte
    xor edx, edx                ; virgoletta aperta
.ve:
    cmp r12, r13
    jae .vend
    movzx eax, byte [r12]
    test edx, edx
    jz .vq
    cmp eax, edx
    jne .vn
    xor edx, edx
    jmp .vn
.vq:
    cmp al, '"'
    je .vqo
    cmp al, "'"
    je .vqo
    cmp al, '('
    je .vpo
    cmp al, ')'
    je .vpc
    test ecx, ecx
    jnz .vn
    cmp al, ';'
    je .vend
    jmp .vn
.vqo:
    mov edx, eax
    jmp .vn
.vpo:
    inc ecx
    jmp .vn
.vpc:
    test ecx, ecx
    jz .vn
    dec ecx
.vn:
    inc r12
    jmp .ve
.vend:
    push r12
    mov r9, r12                 ; fine del valore
    mov rax, r15                ; --nome: una variabile CSS (l'ultima applicata vince)
    sub rax, r14
    cmp rax, 2
    jbe .novar
    cmp word [r14], '--'
    jne .novar
    mov rsi, r14
    mov ecx, eax
    push r8
    push r9
    call cv_slot
    pop r9
    pop r8
.vtrim:                         ; spazi intorno al valore
    cmp r8, r9
    jae .vset
    cmp byte [r8], ' '
    ja .vt2
    inc r8
    jmp .vtrim
.vt2:
    cmp byte [r9 - 1], ' '
    ja .vset
    dec r9
    jmp .vt2
.vset:
    mov [rax + 16], r8
    sub r9, r8
    mov [rax + 24], r9d
    jmp .unknown
.novar:
    mov rsi, r8                 ; var(...) nel valore: si sostituisce prima
.vs:
    lea rax, [rsi + 4]
    cmp rax, r9
    ja .nosub
    cmp dword [rsi], 'var('
    je .subst
    inc rsi
    jmp .vs
.subst:
    mov rsi, r8
    mov rdx, r9
    call css_subst
    jc .unknown                 ; variabile mancante senza riserva: dichiarazione ignorata
    mov r8, rsi
    mov r9, rdx
.nosub:
    mov r10, props
    xor r11d, r11d
.find:
    cmp byte [r10], 0
    je .unknown
    mov rsi, r14
    mov rcx, r15
    mov rdi, r10
    call kw_eq
    test eax, eax
    jnz .call
.pskip:
    inc r10
    cmp byte [r10 - 1], 0
    jne .pskip
    inc r11d
    jmp .find
.call:
    mov rdi, rbx
    mov rsi, r8
    mov rdx, r9
    movzx r9d, byte [rbx + S_SCALE]
    call [handlers + r11*8]
.unknown:
    pop r12
    jmp .next
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; --- gestori: rdi = stile, rsi..rdx = valore, r9d = scala del font ------------------
p_color:
    push rdi
    call token
    mov rdi, k_inheritc         ; inherit / currentColor: il colore del genitore (link compresi)
    call kw_eq
    test eax, eax
    jnz .inh
    mov rdi, k_curcol
    call kw_eq
    test eax, eax
    jnz .inh
    call css_color
    pop rdi
    jc .ret
    cmp eax, NOCOLOR
    je .ret
    and eax, 0xFFFFFF           ; testo: sempre pieno
    mov [rdi + S_COLOR], eax
    ret
.inh:
    pop rdi
    mov eax, [css_pcolor]
    mov [rdi + S_COLOR], eax
.ret:
    ret

p_bgcolor:                      ; anche "background": il primo pezzo che e' un colore
    push rdi
.l:
    call token
    cmp rsi, rcx
    je .none
    call css_color
    jnc .set
    mov rsi, rcx
    cmp rsi, rdx
    jae .none
    cmp byte [rsi], ','
    jne .l
    inc rsi
    jmp .l
.set:
    pop rdi
    mov [rdi + S_BG], eax
    ret
.none:
    pop rdi
    ret

; background: colore (come background-color), url(...) e cover/contain; senza url niente immagine
p_bg:
    push rdi
    push rsi
    push rdx
    call p_bgcolor
    pop rdx
    pop rsi
    pop rdi
    push rdi
    push rsi
    push rdx
    call p_bgimage
    pop rdx
    pop rsi
    pop rdi
    push rdi
    push rsi
    push rdx
    call p_bgpos
    pop rdx
    pop rsi
    pop rdi
    jmp p_bgsize                ; "... / cover" e simili: la parola si cerca fra i pezzi

; background-image: url("...") -> S_BGIMG/S_BGILEN; altrimenti (none, gradienti...) nessuna immagine
p_bgimage:
    mov qword [rdi + S_BGIMG], 0
    mov dword [rdi + S_BGILEN], 0
.l:                             ; cerca "url(" (senza badare alle maiuscole)
    lea rax, [rsi + 4]
    cmp rax, rdx
    ja .r
    mov eax, [rsi]
    or eax, 0x00202020
    cmp eax, 'url('
    je .x
    inc rsi
    jmp .l
.x:
    add rsi, 4
.val:
    cmp rsi, rdx                ; spazi e virgolette
    jae .r
    mov al, [rsi]
    cmp al, ' '
    je .sk
    cmp al, '"'
    je .sk
    cmp al, 0x27
    je .sk
    jmp .st
.sk:
    inc rsi
    jmp .val
.st:
    mov rcx, rsi
.e:
    cmp rcx, rdx
    jae .r
    mov al, [rcx]
    cmp al, ')'
    je .end
    cmp al, '"'
    je .end
    cmp al, 0x27
    je .end
    inc rcx
    jmp .e
.end:
    sub rcx, rsi
    jz .r
    mov [rdi + S_BGIMG], rsi
    mov [rdi + S_BGILEN], ecx
.r:
    ret

; background-size: cover, contain, 100% (stirata); altro = auto
p_bgsize:
    push rbx
    mov rbx, rdi
    mov byte [rbx + S_BGSIZE], 0
.l:
    call token
    cmp rsi, rcx
    je .r
    mov rdi, k_cover
    call kw_eq
    test eax, eax
    jnz .cover
    mov rdi, k_contain
    call kw_eq
    test eax, eax
    jnz .contain
    lea rax, [rsi + 4]          ; "100%"
    cmp rax, rcx
    jne .n
    cmp dword [rsi], '100%'
    jne .n
    mov byte [rbx + S_BGSIZE], 3
.n:
    mov rsi, rcx
    cmp rsi, rdx
    jae .r
    inc rsi
    jmp .l
.cover:
    mov byte [rbx + S_BGSIZE], 1
    jmp .r
.contain:
    mov byte [rbx + S_BGSIZE], 2
.r:
    pop rbx
    ret

; background-position: fino a due pezzi (x poi y): px, %, left/center/right, top/center/bottom
p_bgpos:
    push rbx
    push r12
    mov rbx, rdi
    mov byte [rbx + S_BGAX], 0
    mov byte [rbx + S_BGAY], 0
    mov dword [rbx + S_BGPX], 0
    mov dword [rbx + S_BGPY], 0
    xor r12d, r12d              ; asse: 0 = x, 1 = y
.l:
    cmp r12d, 2
    jae .r
    call token
    cmp rsi, rcx
    je .slash
    mov rdi, k_center
    call kw_eq
    test eax, eax
    jz .k1
    mov byte [rbx + S_BGAX + r12], 1
    jmp .next
.k1:
    mov rdi, k_left
    call kw_eq
    test eax, eax
    jnz .start
    mov rdi, k_right
    call kw_eq
    test eax, eax
    jnz .end
    mov rdi, k_top
    call kw_eq
    test eax, eax
    jz .k2
    test r12d, r12d             ; "top" da solo: x al centro
    jnz .start
    mov byte [rbx + S_BGAX], 1
    mov byte [rbx + S_BGAY], 0
    mov r12d, 2
    jmp .next
.k2:
    mov rdi, k_bottom
    call kw_eq
    test eax, eax
    jz .len
    test r12d, r12d
    jnz .end
    mov byte [rbx + S_BGAX], 1
    mov byte [rbx + S_BGAY], 2
    mov r12d, 2
    jmp .next
.start:
    mov byte [rbx + S_BGAX + r12], 0
    mov dword [rbx + S_BGPX + r12 * 4], 0
    jmp .next
.end:
    mov byte [rbx + S_BGAX + r12], 2
    jmp .next
.len:
    push rdx
    call css_len
    pop rdx
    jc .skip                    ; non e' una posizione (url, colore, no-repeat...): si salta
    cmp eax, AUTO
    je .next
    test eax, eax               ; negativa (sprite): px, anche se ha il bit di PCT
    js .px
    test eax, PCT
    jz .px
    and eax, 0xFFFF             ; 50% = centro, 100% = fine, altro = inizio
    cmp eax, 50
    jne .p1
    mov byte [rbx + S_BGAX + r12], 1
    jmp .next
.p1:
    cmp eax, 100
    jne .next
    mov byte [rbx + S_BGAX + r12], 2
    jmp .next
.px:
    mov [rbx + S_BGPX + r12 * 4], eax
.next:
    inc r12d
    mov rsi, rcx
    cmp rsi, rdx
    jae .one
    inc rsi
    jmp .l
.skip:
    mov rsi, rcx
    cmp rsi, rdx
    jae .one
    inc rsi
    jmp .l
.slash:                         ; "/": dopo vengono le misure (background-size)
    cmp rsi, rdx
    jae .one
    cmp byte [rsi], '/'
    jne .one
.one:
    cmp r12d, 1                 ; un solo valore: l'altro asse e' al centro
    jne .r
    mov byte [rbx + S_BGAY], 1
.r:
    pop r12
    pop rbx
    ret

p_fontsize:
    push rbx
    mov rbx, rdi
    call token
    mov rdi, k_small
    call kw_eq
    test eax, eax
    jnz .one
    mov rdi, k_large
    call kw_eq
    test eax, eax
    jnz .one
    mov rdi, k_xlarge
    call kw_eq
    test eax, eax
    jnz .two
    mov rdi, k_xxlarge
    call kw_eq
    test eax, eax
    jnz .two
    call css_len
    jc .out
    test eax, PCT
    jz .px
    and eax, 0xFFFF             ; percentuale del corpo attuale
    imul eax, r9d
    shl eax, 4
    xor edx, edx
    mov ecx, 100
    div ecx
.px:
    cmp eax, 40
    jae .three
    cmp eax, 22
    jae .two
.one:
    mov byte [rbx + S_SCALE], 1
    jmp .out
.two:
    mov byte [rbx + S_SCALE], 2
    jmp .out
.three:
    mov byte [rbx + S_SCALE], 3
.out:
    pop rbx
    ret

p_weight:
    push rdi
    call token
    mov rdi, k_bold
    call kw_eq
    mov r8d, eax
    mov rdi, k_bolder
    call kw_eq
    or r8d, eax
    cmp rsi, rcx
    jae .set
    mov al, [rsi]               ; 600..900
    cmp al, '6'
    jb .set
    cmp al, '9'
    ja .set
    mov r8d, 1
.set:
    pop rdi
    mov [rdi + S_BOLD], r8b
    ret

p_fstyle:
    push rdi
    call token
    mov rdi, k_italic
    call kw_eq
    mov r8d, eax
    mov rdi, k_oblique
    call kw_eq
    or r8d, eax
    pop rdi
    mov [rdi + S_ITALIC], r8b
    ret

p_align:
    push rdi
    call token
    xor r8d, r8d
    mov rdi, k_center
    call kw_eq
    test eax, eax
    jz .r
    mov r8d, 1
.r:
    mov rdi, k_right
    call kw_eq
    test eax, eax
    jz .set
    mov r8d, 2
.set:
    pop rdi
    mov [rdi + S_ALIGN], r8b
    ret

p_decor:
    push rdi
    call token
    mov rdi, k_under
    call kw_eq
    pop rdi
    mov [rdi + S_UNDER], al
    ret

; box4: rsi..rdx = da 1 a 4 lunghezze, rdi = primo dei quattro campi (alto,
; destra, basso, sinistra), r10 = stile (per i margini automatici) o 0
box4:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, r10
    xor ebx, ebx                ; quante
    sub rsp, 16
.l:
    cmp ebx, 4
    jae .assign
    call token
    cmp rsi, rcx
    je .assign
    call css_len
    jc .assign
    mov [rsp + rbx*4], eax
    inc ebx
    mov rsi, rcx
    jmp .l
.assign:
    test ebx, ebx
    jz .out
    mov eax, [rsp]              ; alto
    mov ecx, eax                ; destra
    mov edx, eax                ; basso
    mov r8d, eax                ; sinistra
    cmp ebx, 2
    jb .set
    mov ecx, [rsp + 4]
    mov r8d, ecx
    cmp ebx, 3
    jb .set
    mov edx, [rsp + 8]
    cmp ebx, 4
    jb .set
    mov r8d, [rsp + 12]
.set:
    test r13, r13
    jz .plain
    and dword [r13 + S_FLAGS], ~(SF_MLAUTO | SF_MRAUTO)
    cmp r8d, AUTO
    jne .a1
    or dword [r13 + S_FLAGS], SF_MLAUTO
.a1:
    cmp ecx, AUTO
    jne .plain
    or dword [r13 + S_FLAGS], SF_MRAUTO
.plain:
    call .fix
    mov [r12], eax
    mov eax, ecx
    call .fix
    mov [r12 + 4], eax
    mov eax, edx
    call .fix
    mov [r12 + 8], eax
    mov eax, r8d
    call .fix
    mov [r12 + 12], eax
.out:
    add rsp, 16
    pop r13
    pop r12
    pop rbx
    ret
.fix:                           ; auto e percentuali: zero (i margini automatici stanno nei flag)
    cmp eax, AUTO
    je .zero
    test eax, PCT
    jz .fret
    cmp eax, 0
    jl .fret
.zero:
    xor eax, eax
.fret:
    ret

p_margin:
    mov r10, rdi
    lea rdi, [rdi + S_MT]
    jmp box4
p_padding:
    xor r10d, r10d
    lea rdi, [rdi + S_PT]
    jmp box4

%macro SIDE 3                   ; nome, campo, flag del margine automatico (0 = nessuno)
%1:
    push rdi
    call token
    call css_len
    pop rdi
    jc .ret
  %if %3
    and dword [rdi + S_FLAGS], ~%3
    cmp eax, AUTO
    jne .n
    or dword [rdi + S_FLAGS], %3
.n:
  %endif
    cmp eax, AUTO
    je .zero
    test eax, PCT
    jz .set
    cmp eax, 0
    jl .set
.zero:
    xor eax, eax
.set:
    mov [rdi + %2], eax
.ret:
    ret
%endmacro
SIDE p_mt, S_MT, 0
SIDE p_mr, S_MR, SF_MRAUTO
SIDE p_mb, S_MB, 0
SIDE p_ml, S_ML, SF_MLAUTO
SIDE p_pt, S_PT, 0
SIDE p_pr, S_PR, 0
SIDE p_pb, S_PB, 0
SIDE p_pl, S_PL, 0

p_border:                       ; "1px solid #ccc", in qualunque ordine
    push rbx
    push r12
    mov rbx, rdi
    xor r12d, r12d              ; 1 = visto uno spessore
    mov dword [rbx + S_BW], 0
.l:
    call token
    cmp rsi, rcx
    je .done
    mov rdi, k_none
    call kw_eq
    test eax, eax
    jnz .none
    mov rdi, k_hidden
    call kw_eq
    test eax, eax
    jnz .none
    call css_len
    jc .color
    cmp eax, AUTO
    je .n
    mov [rbx + S_BW], eax
    mov r12d, 1
    jmp .n
.color:
    call css_color
    jc .style
    mov [rbx + S_BCOLOR], eax
    jmp .n
.style:
    test r12d, r12d             ; solid, dashed...: senza spessore vale 2
    jnz .n
    mov dword [rbx + S_BW], 2
.n:
    mov rsi, rcx
    jmp .l
.none:
    mov dword [rbx + S_BW], 0
.done:
    pop r12
    pop rbx
    ret

; fill / stroke dell'SVG: colore, none, currentColor (url(#...) e altro: si lascia l'ereditato)
p_fill:
    push rdi
    call paint
    pop rdi
    jc .ret
    mov [rdi + S_FILL], eax
    mov [rdi + S_FILLCUR], dl
    mov byte [rdi + S_FILLSET], 1
.ret:
    ret
p_stroke:
    push rdi
    call paint
    pop rdi
    jc .ret
    mov [rdi + S_STROKE], eax
    mov [rdi + S_STROKECUR], dl
    mov byte [rdi + S_STROKESET], 1
.ret:
    ret
; paint: rsi..rdx = valore -> eax = colore, dl = 1 se currentColor (CF = da ignorare)
paint:
    call token
    mov rdi, k_curcol
    call kw_eq
    test eax, eax
    jnz .cur
    mov rdi, k_none
    call kw_eq
    test eax, eax
    jnz .none
    call css_color
    jc .r
    xor edx, edx
    ret
.cur:
    xor eax, eax
    mov edx, 1
    clc
    ret
.none:
    mov eax, NOCOLOR
    xor edx, edx
    clc
.r:
    ret
p_swidth:                       ; il testo: lo legge svg.asm (unita' dell'SVG)
    push rdi
    call token
    pop rdi
.t:
    cmp rsi, rdx
    jae .ret
    cmp byte [rdx - 1], ' '
    ja .s
    dec rdx
    jmp .t
.s:
    mov [rdi + S_SWP], rsi
    sub rdx, rsi
    mov [rdi + S_SWL], edx
    mov byte [rdi + S_SWSET], 1
.ret:
    ret

p_bwidth:
    push rdi
    call token
    call css_len
    pop rdi
    jc .ret
    mov [rdi + S_BW], eax
.ret:
    ret
p_bcolor:
    push rdi
    call token
    call css_color
    pop rdi
    jc .ret
    mov [rdi + S_BCOLOR], eax
.ret:
    ret
p_bstyle:
    push rdi
    call token
    mov rdi, k_none
    call kw_eq
    pop rdi
    test eax, eax
    jz .solid
    mov dword [rdi + S_BW], 0
    ret
.solid:
    cmp dword [rdi + S_BW], 0
    jne .ret
    mov dword [rdi + S_BW], 2
.ret:
    ret

%macro DIM 2
%1:
    push rdi
    call token
    call css_len
    pop rdi
    jc .ret
    mov [rdi + %2], eax
.ret:
    ret
%endmacro
DIM p_width, S_WIDTH
DIM p_height, S_HEIGHT
DIM p_maxw, S_MAXW
DIM p_top, S_TOP
DIM p_right, S_RIGHT
DIM p_bottom, S_BOTTOM
DIM p_left, S_LEFT

p_position:
    push rbx
    mov rbx, rdi
    call token
    xor r8d, r8d
%macro POSKW 2
    mov rdi, %1
    call kw_eq
    test eax, eax
    jz %%n
    mov r8d, %2
%%n:
%endmacro
    POSKW k_relative, POS_RELATIVE
    POSKW k_absolute, POS_ABSOLUTE
    POSKW k_fixed, POS_FIXED
    POSKW k_sticky, POS_STICKY
    mov [rbx + S_POS], r8d
    pop rbx
    ret

p_inset:                        ; inset: un valore per i quattro lati (il caso comune: inset: 0)
    push rdi
    call token
    call css_len
    pop rdi
    jc .r
    mov [rdi + S_TOP], eax
    mov [rdi + S_RIGHT], eax
    mov [rdi + S_BOTTOM], eax
    mov [rdi + S_LEFT], eax
.r:
    ret

; clip: rect(...) e clip-path: inset(50%) / circle(0): il trucco per nascondere il testo
; ai soli occhi (resta per i lettori di schermo). Vale con position absolute/fixed.
p_clip:
    and dword [rdi + S_FLAGS], ~SF_CLIP0
    push rdi
    mov rdi, k_rect
    call cl_starts
    pop rdi
    jz .r
    or dword [rdi + S_FLAGS], SF_CLIP0
.r:
    ret
p_anim:                         ; animation / animation-name: basta sapere se c'e' (e non e' none)
    and dword [rdi + S_FLAGS], ~SF_ANIM
    push rdi
    call token
    pop rdi
    cmp rsi, rcx
    je .r
    push rdi
    mov rdi, k_none
    call kw_eq
    pop rdi
    test eax, eax
    jnz .r
    or dword [rdi + S_FLAGS], SF_ANIM
.r:
    ret

p_opacity:                      ; solo zero conta (0, 0.0, 0%)
    and dword [rdi + S_FLAGS], ~SF_OPAC0
.l:
    cmp rsi, rdx
    jae .zero
    movzx eax, byte [rsi]
    inc rsi
    cmp al, ' '
    jbe .l
    cmp al, '0'
    je .l
    cmp al, '.'
    je .l
    cmp al, '%'
    je .l
    cmp al, '!'
    je .zero
    ret
.zero:
    or dword [rdi + S_FLAGS], SF_OPAC0
    ret
p_clippath:
    and dword [rdi + S_FLAGS], ~SF_CLIP0
    push rdi
    mov rdi, k_inset50
    call cl_starts
    jnz .yes
    mov rdi, k_inset100
    call cl_starts
    jnz .yes
    mov rdi, k_circle0
    call cl_starts
.yes:
    pop rdi
    jz .r
    or dword [rdi + S_FLAGS], SF_CLIP0
.r:
    ret
; cl_starts: rsi..rdx = valore, rdi = parola (minuscola) -> ZF = 0 se il valore comincia cosi'
cl_starts:
    push rsi
.sp:
    cmp rsi, rdx
    jae .no
    cmp byte [rsi], ' '
    ja .c
    inc rsi
    jmp .sp
.c:
    mov al, [rdi]
    test al, al
    jz .yes
    cmp rsi, rdx
    jae .no
    mov cl, [rsi]
    cmp cl, 'A'
    jb .cc
    cmp cl, 'Z'
    ja .cc
    or cl, 0x20
.cc:
    cmp al, cl
    jne .no
    inc rsi
    inc rdi
    jmp .c
.yes:
    pop rsi
    test esp, esp               ; ZF = 0
    ret
.no:
    pop rsi
    cmp eax, eax                ; ZF = 1
    ret

p_display:
    push rbx
    mov rbx, rdi
    call token
    mov r8d, D_BLOCK
%macro DISP 2
    mov rdi, %1
    call kw_eq
    test eax, eax
    jz %%n
    mov r8d, %2
    jmp .set
%%n:
%endmacro
    and dword [rbx + S_FLAGS], ~SF_FLEX
    mov rdi, k_flex
    call kw_eq
    test eax, eax
    jnz .flex
    mov rdi, k_iflex
    call kw_eq
    test eax, eax
    jnz .flex
    DISP k_none, D_NONE
    DISP k_inline, D_INLINE
    DISP k_iblock, D_INLINE
    DISP k_listitem, D_LISTITEM
    DISP k_table, D_TABLE
    DISP k_trow, D_ROW
    DISP k_tcell, D_CELL
.set:                           ; block, grid e il resto: a blocco
    mov [rbx + S_DISPLAY], r8b
    pop rbx
    ret
.flex:
    or dword [rbx + S_FLAGS], SF_FLEX
    mov rdi, rbx
    pop rbx
    jmp flex_disp

; flex_disp: rdi = stile: flex in riga senza a capo = tabella (riga anonima), altrimenti blocco
flex_disp:
    test dword [rdi + S_FLAGS], SF_FLEX
    jz .r
    mov byte [rdi + S_DISPLAY], D_TABLE
    test dword [rdi + S_FLAGS], SF_FCOL | SF_FWRAP
    jz .r
    mov byte [rdi + S_DISPLAY], D_BLOCK
.r:
    ret

p_fdir:
    and dword [rdi + S_FLAGS], ~SF_FCOL
    push rdi
    call token
    mov rdi, k_column
    call kw_eq
    mov r8d, eax
    mov rdi, k_colrev
    call kw_eq
    or r8d, eax
    pop rdi
    test r8d, r8d
    jz flex_disp
    or dword [rdi + S_FLAGS], SF_FCOL
    jmp flex_disp
p_fwrap:
    and dword [rdi + S_FLAGS], ~SF_FWRAP
    push rdi
    call token
    mov rdi, k_wrap
    call kw_eq
    mov r8d, eax
    mov rdi, k_wraprev
    call kw_eq
    or r8d, eax
    pop rdi
    test r8d, r8d
    jz flex_disp
    or dword [rdi + S_FLAGS], SF_FWRAP
    jmp flex_disp
p_fflow:                        ; flex-flow: direzione e/o a capo, in qualunque ordine
    and dword [rdi + S_FLAGS], ~(SF_FCOL | SF_FWRAP)
.l:
    push rdi
    call token
    cmp rsi, rcx
    jae .d
    mov rdi, k_column
    call kw_eq
    mov r8d, eax
    mov rdi, k_colrev
    call kw_eq
    or r8d, eax
    mov rdi, k_wrap
    call kw_eq
    mov r9d, eax
    mov rdi, k_wraprev
    call kw_eq
    or r9d, eax
    pop rdi
    test r8d, r8d
    jz .w
    or dword [rdi + S_FLAGS], SF_FCOL
.w:
    test r9d, r9d
    jz .n
    or dword [rdi + S_FLAGS], SF_FWRAP
.n:
    mov rsi, rcx
    jmp .l
.d:
    pop rdi
    jmp flex_disp

; visibility: hidden nasconde come display: none (lo spazio non resta
; riservato: menu a tendina). opacity: 0 no: spesso un'animazione la riporta a 1.
p_visib:
    push rdi
    call token
    mov rdi, k_hidden
    call kw_eq
    mov r8d, eax
    mov rdi, k_collapse
    call kw_eq
    or r8d, eax
    pop rdi
    and dword [rdi + S_FLAGS], ~SF_VHIDDEN
    test r8d, r8d
    jz .r
    or dword [rdi + S_FLAGS], SF_VHIDDEN
.r:
    ret

p_ws:
    push rdi
    call token
    mov rdi, k_pre
    call kw_eq
    mov r8d, eax
    mov rdi, k_prewrap
    call kw_eq
    or r8d, eax
    pop rdi
    mov [rdi + S_PRE], r8b
    ret

p_list:
    push rdi
    call token
    mov r8d, 1
    mov rdi, k_none
    call kw_eq
    test eax, eax
    jz .d
    xor r8d, r8d
.d:
    mov rdi, k_decimal
    call kw_eq
    test eax, eax
    jz .set
    mov r8d, 2
.set:
    pop rdi
    mov [rdi + S_LIST], r8b
    ret

; ============================================================================
;  Stile calcolato
; ============================================================================
; style_node: rdi = elemento, rsi = stile del genitore (0 = radice) -> rax = stile
style_node:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov edi, S_SIZEOF
    call salloc
    mov r13, rax
    mov [rbx + N_STYLE], rax
    mov byte [r13 + S_DISPLAY], D_INLINE
    mov byte [r13 + S_SCALE], 1
    mov dword [r13 + S_BG], NOCOLOR
    mov qword [r13 + S_BGIMG], 0    ; lo sfondo non si eredita (e salloc non azzera)
    mov qword [r13 + S_BGILEN], 0
    mov qword [r13 + S_BGPX], 0
    mov dword [r13 + S_WIDTH], AUTO
    mov dword [r13 + S_HEIGHT], AUTO
    mov dword [r13 + S_MAXW], AUTO
    mov dword [r13 + S_FILL], 0     ; SVG: fill nero, niente stroke (ereditati piu' sotto)
    mov dword [r13 + S_STROKE], NOCOLOR
    mov qword [r13 + S_SWP], 0
    mov dword [r13 + S_SWL], 0
    mov dword [r13 + S_FILLSET], 0  ; FILLSET, FILLCUR, STROKESET, STROKECUR
    mov byte [r13 + S_SWSET], 0
    mov dword [r13 + S_TOP], AUTO   ; position: static, offset automatici
    mov dword [r13 + S_RIGHT], AUTO
    mov dword [r13 + S_BOTTOM], AUTO
    mov dword [r13 + S_LEFT], AUTO
    test r12, r12
    jz .ua
    mov eax, [r12]              ; ereditati: i primi 8 byte (meno display) e il colore
    mov [r13], eax
    mov eax, [r12 + 4]
    mov [r13 + 4], eax
    mov byte [r13 + S_DISPLAY], D_INLINE
    mov eax, [r12 + S_COLOR]
    mov [r13 + S_COLOR], eax
    mov [r13 + S_BCOLOR], eax
    mov eax, [r12 + S_FILL]         ; SVG: fill, stroke, stroke-width
    mov [r13 + S_FILL], eax
    mov eax, [r12 + S_STROKE]
    mov [r13 + S_STROKE], eax
    mov rax, [r12 + S_SWP]
    mov [r13 + S_SWP], rax
    mov eax, [r12 + S_SWL]
    mov [r13 + S_SWL], eax
    mov al, [r12 + S_FILLCUR]
    mov [r13 + S_FILLCUR], al
    mov al, [r12 + S_STROKECUR]
    mov [r13 + S_STROKECUR], al
.ua:
    mov eax, [r13 + S_COLOR]    ; per color: inherit (prima che il tag, es. <a>, lo cambi)
    mov [css_pcolor], eax
    mov eax, [rbx + N_TAG]      ; valori tipici del tag
    mov rsi, ua
.find:
    cmp byte [rsi], 0
    je .rules
    cmp al, [rsi]
    je .apply
.skip:
    inc rsi
.sk:
    mov cl, [rsi]
    cmp cl, 0xFF
    je .sknext
    test cl, 0x80
    jz .sk2
    add rsi, 5
    jmp .sk
.sk2:
    add rsi, 2
    jmp .sk
.sknext:
    inc rsi
    jmp .find
.apply:
    inc rsi
.ap:
    movzx ecx, byte [rsi]
    cmp cl, 0xFF
    je .tagspecial
    test cl, 0x80
    jz .ap8
    and ecx, 0x7F
    mov eax, [rsi + 1]
    mov [r13 + rcx], eax
    add rsi, 5
    jmp .ap
.ap8:
    mov al, [rsi + 1]
    mov [r13 + rcx], al
    add rsi, 2
    jmp .ap
.tagspecial:
    cmp dword [rbx + N_TAG], T_A        ; un link: blu e sottolineato, se porta da qualche parte
    jne .rules
    mov rdi, rbx
    mov rsi, a_href
    call get_attr
    test rax, rax
    jz .rules
    mov dword [r13 + S_COLOR], 0x0000EE
    mov byte [r13 + S_UNDER], 1
.rules:
    mov r12, [rules]            ; le regole dei fogli di stile, dalla meno importante
.r:
    test r12, r12
    jz .attrs
    mov rdi, rbx
    mov rsi, [r12 + R_SEL]
    mov rdx, rsi
    add rdx, [r12 + R_SLEN]
    call match_sel
    test eax, eax
    jz .rn
    mov rdi, r13
    mov rsi, [r12 + R_DECL]
    mov rdx, [r12 + R_DLEN]
    call apply_decls
.rn:
    mov r12, [r12 + R_NEXT]
    jmp .r
.attrs:                         ; attributi di una volta: bgcolor, align, width, color, border
    mov rdi, rbx
    mov rsi, a_bgcolor
    call get_attr
    test rax, rax
    jz .a1
    mov rsi, rax
    lea rcx, [rax + rdx]
    call css_color
    jc .a1
    mov [r13 + S_BG], eax
.a1:
    mov rdi, rbx
    mov rsi, a_align
    call get_attr
    test rax, rax
    jz .a2
    mov rdi, r13
    mov rsi, rax
    add rdx, rax
    call p_align
.a2:
    cmp dword [rbx + N_TAG], T_FONT
    jne .a3
    mov rdi, rbx
    mov rsi, a_color
    call get_attr
    test rax, rax
    jz .a3
    mov rsi, rax
    lea rcx, [rax + rdx]
    call css_color
    jc .a3
    mov [r13 + S_COLOR], eax
.a3:
    mov eax, [rbx + N_TAG]
    cmp eax, T_TABLE
    je .aw
    cmp eax, T_TD
    je .aw
    cmp eax, T_TH
    je .aw
    cmp eax, T_HR
    jne .a4
.aw:
    mov rdi, rbx
    mov rsi, a_width
    call get_attr
    test rax, rax
    jz .a4
    mov rsi, rax
    lea rcx, [rax + rdx]
    mov r9d, 1
    call css_len
    jc .a4
    mov [r13 + S_WIDTH], eax
.a4:
    mov rdi, rbx                ; style="..."
    mov rsi, a_style
    call get_attr
    test rax, rax
    jz .hidden
    mov rdi, r13
    mov rsi, rax
    call apply_decls
.hidden:
    cmp dword [rbx + N_TAG], T_INPUT
    jne .done
    mov rdi, rbx
    mov rsi, a_type
    call get_attr
    test rax, rax
    jz .done
    mov rsi, rax
    lea rcx, [rax + rdx]
    mov rdi, k_hidden
    call kw_eq
    test eax, eax
    jz .done
    mov byte [r13 + S_DISPLAY], D_NONE
.done:
    cmp byte [r13 + S_DISPLAY], D_TABLE ; una tabella centrata si sposta lei, non il suo testo
    jne .ret
    cmp byte [r13 + S_ALIGN], 1
    jne .tl
    or dword [r13 + S_FLAGS], SF_CENTER
.tl:
    mov eax, [r13 + S_FLAGS]
    and eax, SF_MLAUTO | SF_MRAUTO
    cmp eax, SF_MLAUTO | SF_MRAUTO
    jne .t2
    or dword [r13 + S_FLAGS], SF_CENTER
.t2:
    mov byte [r13 + S_ALIGN], 0
.ret:
    mov rax, r13
    pop r13
    pop r12
    pop rbx
    ret

; css_link: rdi = nodo <link>; se e' rel="stylesheet" scarica il foglio e lo aggiunge
css_link:
    push rbx
    push r12
    sub rsp, 2056
    mov rbx, rdi
    lea rsi, [s_rel]
    call get_attr
    test rax, rax
    jz .out
    cmp rdx, 10
    jb .out
    mov r8, rax
    lea r9, [rdx - 9]           ; posizioni di partenza possibili
.scan:
    mov rdi, r8
    lea rsi, [s_sheet]
    mov ecx, 10
    repe cmpsb
    je .yes
    inc r8
    dec r9
    jnz .scan
    jmp .out
.yes:
    mov rdi, rbx
    lea rsi, [s_media]
    call get_attr
    test rax, rax
    jz .allmedia
    mov rsi, rax
    call media_ok               ; media="print": non per lo schermo
    test eax, eax
    jz .out
.allmedia:
    mov rdi, rbx
    lea rsi, [s_href]
    call get_attr
    test rax, rax
    jz .out
    mov rcx, rdx
    mov rdx, rax
    mov rdi, rsp
    lea rsi, [cur_url]
    call url_resolve
    mov rdi, rsp
    call fetch
    test rax, rax
    jz .out
    mov rsi, rax
    call css_add_sheet          ; rdx = byte letti da fetch
.out:
    add rsp, 2056
    pop r12
    pop rbx
    ret

; css_collect: rdi = nodo -> legge tutti i <style> del sottoalbero
global css_collect
css_collect:
    push rbx
    mov rbx, rdi
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    jne .kids
    cmp dword [rbx + N_TAG], T_LINK
    jne .notlink
    mov rdi, rbx
    call css_link
    jmp .out
.notlink:
    cmp dword [rbx + N_TAG], T_STYLE
    jne .kids
    mov rdi, rbx
    lea rsi, [s_media]
    call get_attr
    test rax, rax
    jz .allmedia
    mov rsi, rax
    call media_ok
    test eax, eax
    jz .out
.allmedia:
    mov rax, [rbx + N_FIRST]
    test rax, rax
    jz .out
    mov rsi, [rax + N_TEXT]
    mov rdx, [rax + N_TLEN]
    call css_add_sheet
    jmp .out
.kids:
    mov rbx, [rbx + N_FIRST]
.l:
    test rbx, rbx
    jz .out
    mov rdi, rbx
    call css_collect
    mov rbx, [rbx + N_NEXT]
    jmp .l
.out:
    pop rbx
    ret

; style_tree: rdi = nodo, rsi = stile del genitore -> stile di tutto il sottoalbero
style_tree:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    jne .kids
    call style_node
    mov r12, rax
    cmp dword [rbx + N_TAG], T_AUDIO    ; <audio controls>: un pulsante nella riga
    jne .noaud
    cmp byte [r12 + S_DISPLAY], D_NONE
    jne .noaud
    mov rdi, rbx
    mov rsi, k_controls
    call get_attr
    test rax, rax
    jz .noaud
    mov byte [r12 + S_DISPLAY], D_INLINE
.noaud:
    test dword [r12 + S_FLAGS], SF_VHIDDEN
    jnz .hide
    mov eax, [r12 + S_FLAGS]    ; opacity: 0 anche nel flusso (pannelli che compaiono al passaggio del
    and eax, SF_OPAC0 | SF_ANIM ; mouse), ma non se un'animazione lo deve far apparire
    cmp eax, SF_OPAC0
    jne .vis
    cmp byte [r12 + S_DISPLAY], D_INLINE    ; in riga resta (spesso e' l'inizio di un'animazione)
    je .vis
.hide:
    mov byte [r12 + S_DISPLAY], D_NONE
.vis:
    cmp byte [r12 + S_DISPLAY], D_NONE
    je .out                     ; invisibile: i figli non servono
.kids:
    mov rbx, [rbx + N_FIRST]
.l:
    test rbx, rbx
    jz .out
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    jne .n
    mov rdi, rbx
    mov rsi, r12
    call style_tree
.n:
    mov rbx, [rbx + N_NEXT]
    jmp .l
.out:
    pop r12
    pop rbx
    ret
