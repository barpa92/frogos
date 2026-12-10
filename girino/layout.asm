; =============================================================================
;  Girino - layout.asm: impaginazione
;  Dall'albero con gli stili alla "lista di disegno": rettangoli, cornici e
;  pezzi di testo con le loro coordinate nella pagina. Chi disegna (o chi
;  stampa la pagina come testo) scorre solo quella lista.
;  Il carattere e' a larghezza fissa (8x16, ingrandito 2 o 3 volte per i
;  titoli): la larghezza di una parola e' una moltiplicazione.
;  - blocchi uno sotto l'altro, con margini che si fondono
;  - testo che va a capo tra le parole, allineato a sinistra, centro o destra
;  - elenchi, tabelle (colonne larghe quanto serve), campi e pulsanti
; =============================================================================
bits 64
%include "g.inc"

extern iw_add, img_wait
extern svg_render, svg_size, img_get, img_data, url_resolve, cur_url, adv_char, media_video, frame_get
extern an_top, pe_remove, salloc, scratch_reset, get_attr, parse_uint, str_eq_c, style_tree, view_w, media_h, css_gen

TB_N        equ 0               ; colonne
TB_MIN      equ 4               ; somma delle larghezze minime
TB_MAX      equ 8               ; somma delle larghezze comode
TB_ARR      equ 16              ; min[n], max[n], w[n]
TB_SIZEOF   equ 24

section .bss
cb_h:       resd 1              ; altezza del contenitore (px) per le altezze in %, o AUTO
global page_h, page_bg, items_head
ly:         resd 1              ; dove si scrive, in verticale
lpend:      resd 1              ; margine in sospeso (si fonde col prossimo)
lcx:        resd 1              ; il contenitore: bordo sinistro...
lcw:        resd 1              ; ...e larghezza
line_x:     resd 1              ; quanto e' piena la riga
line_h:     resd 1
page_h:     resd 1
page_bg:    resd 1
m_cur:      resd 1              ; misure: riga in corso, riga piu' lunga, parola piu' lunga
m_max:      resd 1
m_min:      resd 1
at_tlen:    resd 1              ; riquadri (campi, pulsanti, immagini): testo...
at_bg:      resd 1              ; ...sfondo...
at_kind:    resd 1              ; ...e tipo: 0 con cornice, 1 solo testo, 2 pulsante
tc_max:      resd 1
sp_lit:      resb 1
at_img:      resq 1
at_iw:       resd 1
at_ih:       resd 1
at_ph:      resd 1              ; il testo e' il segnaposto (grigio)
line_prev:  resq 1              ; l'ultimo elemento prima della riga in corso
items_head: resq 1
items_tail: resq 1
ABS_MAX     equ 1024
abs_node:   resq ABS_MAX        ; elementi absolute/fixed in attesa (fuori dal flusso)
abs_sx:     resd ABS_MAX        ; la loro posizione "statica" (dove sarebbero stati)
abs_sy:     resd ABS_MAX
abs_n:      resd 1
po_n:       resd 1              ; paint_order: livelli (elementi posizionati + la radice)
po_next:    resd 1              ; prossimo rango libero
po_par:     resq 1              ; dword[n]: contesto di impilamento a cui appartiene il livello
po_z:       resq 1              ; dword[n]: z-index (auto = 0)
po_ctx:     resq 1              ; byte[n]: 1 = il livello e' un contesto di impilamento
po_node:    resq 1              ; qword[n]: l'elemento del livello
po_rbg:     resq 1              ; dword[n]: rango dello sfondo/cornice dell'elemento
po_rk:      resq 1              ; dword[n]: rango del contenuto
abs_maxy:   resd 1
blk_bg:     resq 1              ; sfondo e cornice dell'ultimo blocco chiuso
blk_border: resq 1
at_text:    resq 1
line_open:  resb 1
line_space: resb 1              ; c'e' uno spazio da mettere prima della prossima parola
lalign:     resb 1
force_w:    resb 1              ; il prossimo blocco occupa tutto il contenitore (celle)
nowrap:     resb 1
m_space:    resb 1

section .rodata
bullet:     db 0xE2, 0x80, 0xA2
a_alt:      db "alt", 0
a_src:      db "src", 0
a_width:    db "width", 0
a_height:   db "height", 0
a_type:     db "type", 0
a_value:    db "value", 0
a_size:     db "size", 0
a_cols:     db "cols", 0
a_rows:     db "rows", 0
a_checked:  db "checked", 0
a_colspan:  db "colspan", 0
a_border:   db "border", 0
k_submit:   db "submit", 0
k_button:   db "button", 0
k_reset:    db "reset", 0
k_checkbox: db "checkbox", 0
k_radio:    db "radio", 0
k_password: db "password", 0
a_placeholder: db "placeholder", 0
a_selected: db "selected", 0
a_gs: db "data-gs", 0
star_buf:   times 256 db '*'
t_audio:    db "Audio: clic per suonare o fermare"
t_audio_len equ $ - t_audio
t_submit:   db "Invia"
t_reset:    db "Azzera"
t_cb0:      db "[ ]"
t_cb1:      db "[x]"
t_rd0:      db "( )"
t_rd1:      db "(o)"

section .text
global page_layout, utf8_count, utf8_prefix

; --- attrezzi ------------------------------------------------------------------------
; utf8_count: rsi = testo, rdx = byte -> eax = caratteri. Tiene rsi, rdx.
utf8_count:
    xor eax, eax
    xor ecx, ecx
.l:
    cmp rcx, rdx
    jae .ret
    mov r8b, [rsi + rcx]
    and r8b, 0xC0
    cmp r8b, 0x80
    je .n
    inc eax
.n:
    inc rcx
    jmp .l
.ret:
    ret

; utf8_prefix: rsi = testo, rdx = byte, ecx = caratteri al massimo
; -> rdx = byte dei primi caratteri, eax = quanti sono
utf8_prefix:
    xor eax, eax
    xor r8d, r8d
.l:
    cmp r8, rdx
    jae .ret
    mov r9b, [rsi + r8]
    and r9b, 0xC0
    cmp r9b, 0x80
    je .n
    cmp eax, ecx
    jae .ret
    inc eax
.n:
    inc r8
    jmp .l
.ret:
    mov rdx, r8
    ret

; text_px: rsi = testo, rdx = byte, ecx = corpo in px -> eax = larghezza in px (font proporzionale):
; (somma degli avanzamenti del font 8x16 * corpo + 8) / 16, come disegna draw_text. Tiene tutto il resto.
text_px:
    push rsi
    push rdx
    push rcx
    push r8
    push r9
    push r10
    add rdx, rsi
    mov r9d, ecx
    xor r10d, r10d
.l:
    cmp rsi, rdx
    jae .d
    call adv_char
    add r10d, eax
    jmp .l
.d:
    mov eax, r10d
    imul eax, r9d
    add eax, 8
    shr eax, 4
    pop r10
    pop r9
    pop r8
    pop rcx
    pop rdx
    pop rsi
    ret

; text_cut: rsi = testo, rdx = byte, ecx = corpo in px, r8d = larghezza massima -> rdx = byte del prefisso (almeno un carattere), eax = sua larghezza
text_cut:
    push rsi
    push rcx
    push r8
    push r9
    push r10
    push r11
    push rbx
    push rdi
    mov [tc_max], r8d
    mov rbx, rsi
    lea r11, [rsi + rdx]
    mov r9d, ecx
    xor r10d, r10d
    mov rdx, r11
.l:
    cmp rsi, r11
    jae .d
    mov rdi, rsi
    call adv_char
    lea ecx, [r10 + rax]        ; somma a scala 1
    mov eax, ecx
    imul eax, r9d
    add eax, 8
    shr eax, 4
    cmp eax, [tc_max]
    jbe .take
    test r10d, r10d
    jnz .stop
.take:
    mov r10d, ecx
    jmp .l
.stop:
    mov rsi, rdi
.d:
    mov rdx, rsi
    sub rdx, rbx
    mov eax, r10d
    imul eax, r9d
    add eax, 8
    shr eax, 4
    pop rdi
    pop rbx
    pop r11
    pop r10
    pop r9
    pop r8
    pop rcx
    pop rsi
    ret

; trim: rsi, rdx = testo -> lo stesso senza spazi in testa e in coda
trim:
    test rdx, rdx
    jz .ret
    cmp byte [rsi], ' '
    ja .tail
    inc rsi
    dec rdx
    jmp trim
.tail:
    cmp byte [rsi + rdx - 1], ' '
    ja .ret
    dec rdx
    jnz .tail
.ret:
    ret

; attr_num: rdi = nodo, rsi = nome, edx = valore se manca -> eax
attr_num:
    push rbx
    mov ebx, edx
    call get_attr
    test rax, rax
    jz .def
    mov rsi, rax
    add rdx, rax
    call parse_uint
    test ecx, ecx
    jz .def
    pop rbx
    ret
.def:
    mov eax, ebx
    pop rbx
    ret

; resolve: eax = lunghezza (px, AUTO o percentuale), ecx = riferimento
; -> eax = px o AUTO; edx = 1 se era una percentuale. Tocca solo rax, rdx, r11.
resolve:
    xor edx, edx
    cmp eax, AUTO
    je .ret
    test eax, eax
    js .zero
    test eax, PCT
    jz .ret
    push rax
    and eax, 0xFFFF
    imul eax, ecx
    mov r11d, 100
    div r11d
    pop r11
    shl r11d, 2                 ; i px di calc(100% - 20px): bit 16-29, con segno
    sar r11d, 18
    add eax, r11d
    mov edx, 1
    jns .ret
    xor eax, eax
.ret:
    ret
.zero:
    xor eax, eax
    ret

; item_new: edi = tipo -> rax = nuovo elemento in coda alla lista di disegno
item_new:
    push rdi
    mov edi, I_SIZEOF
    call salloc
    pop rdi
    mov [rax + I_TYPE], edi
    mov qword [rax + I_NODE], 0
    mov dword [rax + I_FIX], 0
    mov dword [rax + I_CY0], OVF_MIN
    mov dword [rax + I_CY1], OVF_MAX
    mov dword [rax + I_CX0], OVF_MIN
    mov dword [rax + I_CX1], OVF_MAX
    mov dword [rax + I_BG], NOCOLOR
    mov qword [rax + I_TLEN], 0     ; immagini: passo = larghezza (salloc non azzera)
    mov rcx, [items_tail]
    test rcx, rcx
    jz .first
    mov [rcx + I_NEXT], rax
    jmp .t
.first:
    mov [items_head], rax
.t:
    mov [items_tail], rax
    ret

; ============================================================================
;  Righe
; ============================================================================
; Finche' la riga e' aperta i suoi elementi hanno coordinate relative: I_X dal
; bordo del contenitore, I_Y = distanza dal fondo della riga. line_flush le
; rende definitive (allineamento compreso) e scende di una riga.
line_flush:
    cmp byte [line_open], 0
    je .ret
    mov rax, [line_prev]
    test rax, rax
    jz .head
    mov rax, [rax + I_NEXT]
    jmp .go
.head:
    mov rax, [items_head]
.go:
    mov r9, [line_prev]         ; il pezzo prima (per i gruppi)
    xor r8d, r8d                ; spostamento per l'allineamento
    mov ecx, [lcw]
    sub ecx, [line_x]
    jle .l
    cmp byte [lalign], 1
    jne .a2
    shr ecx, 1
    mov r8d, ecx
    jmp .l
.a2:
    cmp byte [lalign], 2
    jne .l
    mov r8d, ecx
.l:
    test rax, rax
    jz .done
    mov ecx, [rax + I_X]
    add ecx, r8d
    add ecx, [lcx]
    mov [rax + I_X], ecx
    mov ecx, [line_h]           ; i piccoli accanto ai grandi: sulla stessa linea di base
    sub ecx, [rax + I_Y]
    sub ecx, [rax + I_H]
    cmp dword [rax + I_TYPE], IT_GROUP
    jne .va0
    mov edx, [rax + I_FLAGS]    ; vertical-align dell'inline-block: 1 alto, 2 centro, 3 basso
    cmp edx, 1
    jne .va1
    xor ecx, ecx
    jmp .va9
.va1:
    cmp edx, 2
    jne .va2
    sar ecx, 1
    jmp .va9
.va2:
    cmp edx, 3
    je .va9
.va0:
    mov edx, ecx
    sar edx, 2
    sub ecx, edx
.va9:
    test ecx, ecx               ; line-height piu' piccola del corpo: il glifo (che riempie tutto
    jns .va10                   ; il riquadro) non sale sopra la riga
    xor ecx, ecx
.va10:
    add ecx, [ly]
    mov [rax + I_Y], ecx
    cmp dword [rax + I_TYPE], IT_GROUP
    je .group
    mov r9, rax
    mov rax, [rax + I_NEXT]
    jmp .l
.group:                         ; inline-block: i suoi pezzi (impaginati in 0,0) al posto del segnaposto
    push r8
    push r10
    mov r10, rax
    mov edx, [r10 + I_X]
    mov ecx, [r10 + I_Y]
    mov rax, [r10 + I_TEXT]
.gs:
    test rax, rax
    jz .gs2
    add [rax + I_X], edx
    add [rax + I_Y], ecx
    cmp rax, [r10 + I_TLEN]
    je .gs2
    mov rax, [rax + I_NEXT]
    jmp .gs
.gs2:
    push r9
    mov rdi, [r10 + I_NODE]
    call shift_boxes
    pop r9
    mov rax, [r10 + I_TEXT]     ; primo pezzo del gruppo (o, se vuoto, il seguente)
    mov rcx, [r10 + I_NEXT]
    test rax, rax
    jz .gempty
    mov rdx, [r10 + I_TLEN]
    mov [rdx + I_NEXT], rcx
    jmp .glink
.gempty:
    mov rax, rcx
    mov rdx, r9                 ; l'ultimo e' quello prima
.glink:
    test r9, r9
    jz .ghead
    mov [r9 + I_NEXT], rax
    jmp .gt
.ghead:
    mov [items_head], rax
.gt:
    cmp [items_tail], r10
    jne .gn
    mov [items_tail], rdx
    test rdx, rdx
    jnz .gn
    mov [items_tail], r9
.gn:
    mov r9, rdx
    mov rax, rcx
    pop r10
    pop r8
    jmp .l
.done:
    mov eax, [line_h]
    add [ly], eax
    mov byte [line_open], 0
.ret:
    mov byte [line_space], 0
    mov dword [line_x], 0
    ret

; line_fit: eax = larghezza, edx = altezza, ecx = larghezza di uno spazio
; -> eax = posizione nella riga (andando a capo se non ci sta)
line_fit:
    push rbx
    push r12
    push r13
    mov ebx, eax
    mov r12d, edx
    mov r13d, ecx
    cmp byte [line_open], 0
    je .open
    cmp byte [line_space], 0
    jne .sp
    xor r13d, r13d
.sp:
    cmp byte [nowrap], 0
    jne .place
    mov eax, [line_x]
    add eax, r13d
    add eax, ebx
    cmp eax, [lcw]
    jle .place
    call line_flush
.open:
    xor r13d, r13d
    mov eax, [lpend]
    add [ly], eax
    mov dword [lpend], 0
    mov byte [line_open], 1
    mov rax, [items_tail]
    mov [line_prev], rax
    mov dword [line_x], 0
    mov dword [line_h], 0
.place:
    mov eax, [line_x]
    add eax, r13d
    lea ecx, [rax + rbx]
    mov [line_x], ecx
    cmp r12d, [line_h]
    jle .h
    mov [line_h], r12d
.h:
    mov byte [line_space], 0
    pop r13
    pop r12
    pop rbx
    ret

; style_lh: rsi = stile -> eax = altezza di una riga di testo (line-height; normale = il corpo).
; Tocca solo eax, ecx, edx.
style_lh:
    movzx ecx, byte [rsi + S_SCALE]
    mov eax, [rsi + S_LH]
    test eax, eax
    jg .r
    jz .n
    neg eax
    imul eax, ecx
    add eax, 50
    xor edx, edx
    mov ecx, 100
    div ecx
    test eax, eax
    jg .r
.n:
    mov eax, ecx
.r:
    ret

; text_flags: r12 = stile -> eax = I_FLAGS di un testo
text_flags:
    movzx eax, byte [r12 + S_SCALE] ; bit 8..15: scala intera; bit 16..23: corpo se non multiplo di 16
    test eax, 15
    jz .int
    mov ecx, eax
    shl ecx, 16
    add eax, 8
    shr eax, 4
    jnz .i1
    inc eax
.i1:
    shl eax, 8
    or eax, ecx
    jmp .b
.int:
    shl eax, 4
.b:
    or al, [r12 + S_BOLD]
    movzx ecx, byte [r12 + S_ITALIC]
    shl ecx, 1
    or eax, ecx
    movzx ecx, byte [r12 + S_UNDER]
    shl ecx, 2
    or eax, ecx
    ret

; ============================================================================
;  Testo
; ============================================================================
; flow_text: rdi = nodo di testo, rsi = stile (quello dell'elemento che lo contiene)
flow_text:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24                 ; [rsp] = larghezza della parola, [rsp + 8] = larghezza dello spazio,
    mov rbx, rdi                ; [rsp + 16] = altezza della riga
    mov r12, rsi
    mov r13, [rbx + N_TEXT]
    mov r14, [rbx + N_TLEN]
    add r14, r13
    mov rsi, r12
    call style_lh
    mov [rsp + 16], eax
    movzx r15d, byte [r12 + S_SCALE] ; corpo in px
    mov eax, r15d
    shr eax, 1                  ; larghezza di un carattere a passo fisso
    mov [rsp + 8], eax
    cmp byte [r12 + S_PRE], WS_PRE
    je .pre
    mov byte [sp_lit], ' '
    lea rsi, [sp_lit]
    mov edx, 1
    mov ecx, r15d
    call text_px
    mov [rsp + 8], eax
    mov al, [nowrap]            ; white-space: nowrap
    mov [rsp + 20], al
    cmp byte [r12 + S_PRE], WS_NOWRAP
    jne .ws
    mov byte [nowrap], 1
.ws:
    cmp r13, r14
    jae .wsout
    cmp byte [r13], ' '
    ja .word
    cmp byte [r13], 10          ; pre-wrap e pre-line: gli a capo del testo restano
    jne .wsb
    cmp byte [r12 + S_PRE], WS_LINES
    jne .wsb
    inc r13
    cmp byte [line_open], 0
    je .wse
    call line_flush
    jmp .ws
.wse:
    mov eax, [lpend]
    add [ly], eax
    mov dword [lpend], 0
    mov eax, [rsp + 16]
    add [ly], eax
    jmp .ws
.wsb:
    mov byte [r13], ' '         ; a capo e tabulazioni valgono uno spazio
    mov byte [line_space], 1
    inc r13
    jmp .ws
.word:
    mov rbp, r13
    xor ecx, ecx                ; caratteri
.w1:
    cmp r13, r14
    jae .wend
    mov al, [r13]
    cmp al, ' '
    jbe .wend
    and al, 0xC0
    cmp al, 0x80
    je .w2
    inc ecx
.w2:
    inc r13
    jmp .w1
.wend:
    mov rsi, rbp
    mov rdx, r13
    sub rdx, rbp
    mov ecx, r15d
    call text_px
    cmp eax, [lcw]
    jle .fits
    cmp byte [nowrap], 0
    jne .fits
    mov r8d, [lcw]              ; piu' lunga della riga: si spezza
    mov rsi, rbp
    mov rdx, r13
    sub rdx, rbp
    mov ecx, r15d
    call text_cut
    lea r13, [rbp + rdx]
.fits:
    mov [rsp], eax
    mov edx, [rsp + 16]
    mov ecx, [rsp + 8]
    call line_fit
    mov r8, [items_tail]        ; si puo' allungare il pezzo di prima?
    cmp r8, [line_prev]
    je .new
    cmp dword [r8 + I_TYPE], IT_TEXT
    jne .new
    cmp [r8 + I_NODE], rbx
    jne .new
    mov rcx, [r8 + I_TEXT]
    add rcx, [r8 + I_TLEN]
    inc rcx
    cmp rcx, rbp
    jne .new
    mov ecx, [r8 + I_X]
    add ecx, [r8 + I_W]
    add ecx, [rsp + 8]
    cmp ecx, eax
    jne .new
    mov rcx, r13
    sub rcx, [r8 + I_TEXT]
    mov [r8 + I_TLEN], rcx
    mov ecx, [rsp]
    add ecx, [rsp + 8]
    add [r8 + I_W], ecx
    jmp .ws
.new:
    call .emit
    jmp .ws

.pre:                           ; testo gia' impaginato: righe come sono, senza andare a capo
    mov byte [nowrap], 1
    cmp qword [rbx + N_PREV], 0
    jne .pl
    cmp r13, r14
    jae .pl
    cmp byte [r13], 10          ; il primo a capo dopo <pre> non conta
    jne .pl
    inc r13
.pl:
    cmp r13, r14
    jae .preout
    mov rbp, r13
    xor ecx, ecx
.p1:
    cmp r13, r14
    jae .pe
    mov al, [r13]
    cmp al, 10
    je .pe
    cmp al, ' '
    jae .p2
    mov byte [r13], ' '
.p2:
    and al, 0xC0
    cmp al, 0x80
    je .p3
    inc ecx
.p3:
    inc r13
    jmp .p1
.pe:
    test ecx, ecx
    jz .pnl
    mov eax, ecx
    imul eax, r15d
    shr eax, 1
    mov [rsp], eax
    mov edx, [rsp + 16]
    xor ecx, ecx
    call line_fit
    call .emit
.pnl:
    cmp r13, r14
    jae .preout
    inc r13                     ; l'a capo
    cmp byte [line_open], 0
    je .pempty
    call line_flush
    jmp .pl
.pempty:
    mov eax, [lpend]
    add [ly], eax
    mov dword [lpend], 0
    mov eax, [rsp + 16]
    add [ly], eax
    jmp .pl
.preout:
    mov byte [nowrap], 0
    jmp .out
.wsout:
    mov al, [rsp + 20]
    mov [nowrap], al
.out:
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
; .emit: nuovo pezzo di testo rbp..r13 alla posizione eax, largo [rsp + 8]
.emit:
    push rax
    mov edi, IT_TEXT
    call item_new
    mov r8, rax
    pop rax
    mov [r8 + I_X], eax
    mov eax, [rsp + 8]
    mov [r8 + I_W], eax
    mov [r8 + I_H], r15d
    mov eax, [r12 + S_COLOR]
    mov [r8 + I_COLOR], eax
    mov [r8 + I_TEXT], rbp
    mov rax, r13
    sub rax, rbp
    mov [r8 + I_TLEN], rax
    mov [r8 + I_NODE], rbx
    call text_flags
    cmp byte [r12 + S_PRE], WS_PRE
    jne .prop
    or eax, 0x80                ; a passo fisso
.prop:
    mov [r8 + I_FLAGS], eax
    cmp byte [r12 + S_DISPLAY], D_INLINE    ; lo sfondo di un pezzo in riga (es. <mark>)
    jne .eret
    mov eax, [r12 + S_BG]
    mov [r8 + I_BG], eax
.eret:
    ret

; ============================================================================
;  Riquadri in riga: immagini, campi, pulsanti
; ============================================================================
; atomic_info: rdi = elemento -> eax = larghezza (0 = non e' un riquadro),
; edx = altezza; at_text/at_tlen/at_bg/at_kind dicono come disegnarlo
atomic_info:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov qword [at_text], 0
    mov dword [at_tlen], 0
    mov dword [at_bg], NOCOLOR
    mov dword [at_kind], 0
    mov dword [at_ph], 0
    mov qword [at_img], 0
    mov eax, [rbx + N_TAG]
    cmp eax, T_IMG
    je .img
    cmp eax, T_INPUT
    je .input
    cmp eax, T_BUTTON
    je .button
    cmp eax, T_SELECT
    je .select
    cmp eax, T_TEXTAREA
    je .textarea
    cmp eax, T_IFRAME
    je .iframe
    cmp eax, T_SVG
    je .svg
    cmp eax, T_CANVAS
    je .frame
    cmp eax, T_VIDEO
    je .video
    cmp eax, T_AUDIO
    je .audio
    xor eax, eax
    jmp .out
.video:                         ; <video> con un video caricato: come un'immagine (i pixel cambiano)
    mov rdi, rbx
    call media_video
    test rax, rax
    jnz .imgok
    mov dword [at_kind], 3      ; ancora niente: riquadro trasparente (misure da attributi o CSS)
    mov rdi, rbx
    mov rsi, a_width
    mov edx, 300
    call attr_num
    mov r12d, eax
    mov rdi, rbx
    mov rsi, a_height
    mov edx, 150
    call attr_num
    mov r13d, eax
    call css_size
    mov eax, r12d
    mov edx, r13d
    jmp .clamp
.audio:                         ; <audio controls>: un pulsante (il clic lo gestisce dom.js)
    lea rax, [t_audio]
    mov [at_text], rax
    mov dword [at_tlen], t_audio_len
    mov dword [at_bg], 0xE0E0E0
    mov dword [at_kind], 2
    mov eax, 300
    mov edx, 32
    jmp .clamp
.img:                           ; immagine decodificata se si riesce, altrimenti cornice e testo alternativo
    call img_node
    test rax, rax
    jz .alt
.imgok:
    mov [at_img], rax
    mov [at_iw], edx
    mov [at_ih], ecx
    mov rdi, rbx
    mov rsi, a_width
    xor edx, edx
    call attr_num
    mov r12d, eax               ; larghezza chiesta (0 = non c'e')
    mov rdi, rbx
    mov rsi, a_height
    xor edx, edx
    call attr_num
    mov r13d, eax
    call css_size               ; width/height del CSS valgono piu' degli attributi
    test r12d, r12d
    jnz .iw
    test r13d, r13d
    jnz .ih
    mov r12d, [at_iw]
    mov r13d, [at_ih]
    jmp .ifit
.iw:
    test r13d, r13d
    jnz .ifit
    mov eax, [at_ih]
    imul eax, r12d
    xor edx, edx
    div dword [at_iw]
    mov r13d, eax
    jmp .ifit
.ih:
    mov eax, [at_iw]
    imul eax, r13d
    xor edx, edx
    div dword [at_ih]
    mov r12d, eax
    jmp .ifit
.svg:                           ; SVG in linea: misure da CSS, attributi e viewBox; poi i pixel
    mov rdi, rbx
    mov esi, [lcw]
    call svg_size
    mov [at_iw], eax
    mov [at_ih], edx
    xor r12d, r12d
    xor r13d, r13d
    call css_size
    test r12d, r12d
    jnz .iw
    test r13d, r13d
    jnz .ih
    mov r12d, [at_iw]
    mov r13d, [at_ih]
.ifit:
    test r13d, r13d
    jnz .if1
    mov r13d, 1
.if1:
    mov ecx, [lcw]              ; piu' larga della riga (o di max-width): si rimpicciolisce mantenendo le proporzioni
    mov rax, [rbx + N_STYLE]
    test rax, rax
    jz .if1b
    mov eax, [rax + S_MAXW]
    cmp eax, AUTO
    je .if1b
    push rcx
    call resolve
    pop rcx
    cmp eax, ecx
    jae .if1b
    mov ecx, eax
    cmp ecx, 16
    jb .if2
    jmp .if1c
.if1b:
    cmp ecx, 16
    jb .if2
.if1c:
    cmp r12d, ecx
    jbe .if2
    mov eax, r13d
    imul eax, ecx
    xor edx, edx
    div r12d
    mov r13d, eax
    mov r12d, ecx
    test r13d, r13d
    jnz .if2
    mov r13d, 1
.if2:
    cmp qword [at_img], 0       ; SVG: si disegna alla misura decisa
    jne .if3
    mov rdi, rbx
    mov esi, r12d
    mov edx, r13d
    call svg_render
    test rax, rax
    jz .if3
    mov [at_img], rax
    mov [at_iw], r12d
    mov [at_ih], r13d
.if3:
    mov eax, r12d
    mov edx, r13d
    jmp .clamp
.alt:
    cmp byte [img_wait], 0      ; in arrivo: il posto vuoto, non il testo alternativo
    jne .void
    mov rdi, rbx                ; senza src (caricamento pigro) o con alt="": un riquadro vuoto, grande
    mov rsi, a_src              ; quanto dicono attributi e CSS
    call get_attr
    test rax, rax
    jz .void
    test edx, edx
    jz .void
    mov rdi, rbx
    mov rsi, a_alt
    call get_attr
    test rax, rax
    jz .alt2
    test edx, edx
    jnz .alt2
.void:
    mov dword [at_kind], 3
    mov rdi, rbx
    mov rsi, a_width
    xor edx, edx
    call attr_num
    mov r12d, eax
    mov rdi, rbx
    mov rsi, a_height
    xor edx, edx
    call attr_num
    mov r13d, eax
    call css_size
    mov edx, r13d
    mov eax, r12d
    cmp eax, [lcw]
    jle .vd1
    mov eax, [lcw]
.vd1:
    cmp eax, 1                  ; zero vorrebbe dire "non e' un riquadro"
    jge .out
    mov eax, 1
    jmp .out
.alt2:
    mov rdi, rbx
    mov rsi, a_alt
    call get_attr
    xor r12d, r12d
    test rax, rax
    jz .i1
    mov rsi, rax
    call trim
    mov [at_text], rsi
    mov [at_tlen], edx
    call utf8_count
    lea r12d, [rax * 8 + 10]
.i1:
    cmp r12d, 24
    jae .i2
    mov r12d, 24
.i2:
    mov rdi, rbx
    mov rsi, a_width
    mov edx, r12d
    call attr_num
    mov r12d, eax
    mov rdi, rbx
    mov rsi, a_height
    mov edx, 22
    call attr_num
    mov r13d, eax
    call css_size
    mov edx, r13d
    mov eax, r12d
    jmp .clamp
.frame:
    mov rdi, rbx
    mov rsi, a_width
    mov edx, 300
    call attr_num
    mov r12d, eax
    mov rdi, rbx
    mov rsi, a_height
    mov edx, 150
    call attr_num
    mov edx, eax
    mov eax, r12d
    jmp .clamp
.iframe:                        ; <iframe>: misure da CSS o attributi (300x150), contenuto dal figlio
    mov rdi, rbx
    mov rsi, a_width
    mov edx, 300
    call attr_num
    mov r12d, eax
    mov rdi, rbx
    mov rsi, a_height
    mov edx, 150
    call attr_num
    mov r13d, eax
    call css_size
.ifsz:
    mov ecx, [lcw]              ; non oltre la riga
    cmp ecx, 16
    jb .ifs2
    cmp r12d, ecx
    jbe .ifs2
    mov r12d, ecx
.ifs2:
    mov rdi, rbx
    mov esi, r12d
    mov edx, r13d
    call frame_get
    test rax, rax
    jz .ifno
    mov [at_img], rax
    mov [at_iw], edx
    mov [at_ih], ecx
.ifno:
    mov eax, r12d
    mov edx, r13d
    jmp .clamp
.button:
    mov rcx, [rbx + N_STYLE]    ; con uno stile dell'autore (sfondo, cornice) o con elementi dentro:
    test rcx, rcx               ; non un riquadro fisso ma un inline-block (contenuto impaginato)
    jz .bt0
    cmp dword [rcx + S_BG], NOCOLOR
    jne .notatom
    cmp dword [rcx + S_BW], 0
    jg .notatom
    cmp qword [rcx + S_BGIMG], 0
    jne .notatom
.bt0:
    mov rax, [rbx + N_FIRST]
.bt1:
    test rax, rax
    jz .bt2
    cmp dword [rax + N_TYPE], NT_ELEMENT
    je .notatom
    mov rax, [rax + N_NEXT]
    jmp .bt1
.notatom:
    xor eax, eax
    jmp .out
.bt2:
    mov rax, [rbx + N_FIRST]
    test rax, rax
    jz .btn
    cmp dword [rax + N_TYPE], NT_TEXT
    jne .btn
    mov rsi, [rax + N_TEXT]
    mov rdx, [rax + N_TLEN]
    call trim
    mov [at_text], rsi
    mov [at_tlen], edx
.btn:
    cmp dword [at_tlen], 0      ; senza testo (solo un'icona SVG, che non si disegna): niente
    jne .btn2
    mov dword [at_kind], 3
    mov eax, 16
    mov edx, 22
    jmp .clamp
.btn2:
    mov dword [at_bg], 0xE0E0E0
    mov dword [at_kind], 2
    mov rsi, [at_text]
    mov edx, [at_tlen]
    call utf8_count
    lea eax, [rax * 8 + 16]
    mov edx, 22
    jmp .clamp
.select:
    xor r13d, r13d              ; l'opzione scelta: quella con "selected", altrimenti la prima
    mov r12, [rbx + N_FIRST]
.s1:
    test r12, r12
    jz .s3
    cmp dword [r12 + N_TYPE], NT_ELEMENT
    jne .sn
    test r13, r13
    cmovz r13, r12
    mov rdi, r12
    lea rsi, [a_selected]
    call get_attr
    test rax, rax
    jz .sn
    mov r13, r12
    jmp .s3
.sn:
    mov r12, [r12 + N_NEXT]
    jmp .s1
.s3:
    test r13, r13
    jz .field
    mov rax, [r13 + N_FIRST]
    test rax, rax
    jz .field
    cmp dword [rax + N_TYPE], NT_TEXT
    jne .field
    mov rsi, [rax + N_TEXT]
    mov rdx, [rax + N_TLEN]
    call trim
    mov [at_text], rsi
    mov [at_tlen], edx
    call utf8_count
    lea r12d, [rax + 3]
    jmp .fieldw
.textarea:
    mov rdi, rbx
    lea rsi, [a_value]
    call get_attr
    test rax, rax
    jz .tach
    mov [at_text], rax
    mov [at_tlen], edx
    jmp .ta
.tach:
    mov rax, [rbx + N_FIRST]
    test rax, rax
    jz .ta
    mov rsi, [rax + N_TEXT]
    mov rdx, [rax + N_TLEN]
    mov [at_text], rsi
    mov [at_tlen], edx
.ta:
    call try_placeholder
    mov dword [at_bg], 0xFFFFFF
    mov rdi, rbx
    mov rsi, a_cols
    mov edx, 20
    call attr_num
    lea r12d, [rax * 8 + 8]
    mov rdi, rbx
    mov rsi, a_rows
    mov edx, 2
    call attr_num
    shl eax, 4
    lea edx, [rax + 6]
    mov eax, r12d
    jmp .clamp
.input:
    mov rdi, rbx
    mov rsi, a_value
    call get_attr
    test rax, rax
    jz .in1
    mov [at_text], rax
    mov [at_tlen], edx
.in1:
    mov rdi, rbx
    mov rsi, a_type
    call get_attr
    test rax, rax
    jz .field
    mov r12, rax
    mov r13, rdx
%macro ISTYPE 2
    mov rdi, r12
    mov rdx, r13
    mov rsi, %1
    call str_eq_c
    test eax, eax
    jnz %2
%endmacro
    ISTYPE k_submit, .submit
    ISTYPE k_reset, .reset
    ISTYPE k_button, .btn
    ISTYPE k_checkbox, .check
    ISTYPE k_radio, .radio
    ISTYPE k_password, .pass
    jmp .field
.submit:
    cmp qword [at_text], 0
    jne .btn
    mov qword [at_text], t_submit
    mov dword [at_tlen], 5
    jmp .btn
.reset:
    cmp qword [at_text], 0
    jne .btn
    mov qword [at_text], t_reset
    mov dword [at_tlen], 6
    jmp .btn
.check:
    mov r12, t_cb0
    mov r13, t_cb1
    jmp .mark
.radio:
    mov r12, t_rd0
    mov r13, t_rd1
.mark:
    mov rdi, rbx
    mov rsi, a_checked
    call get_attr
    test rax, rax
    cmovnz r12, r13
    mov [at_text], r12
    mov dword [at_tlen], 3
    mov dword [at_kind], 1
    mov eax, 24
    mov edx, 16
    jmp .out
.pass:
    mov rsi, [at_text]
    test rsi, rsi
    jz .passd
    mov edx, [at_tlen]
    call utf8_count
    cmp eax, 255
    jbe .pm
    mov eax, 255
.pm:
    mov [at_tlen], eax
    lea rcx, [star_buf]
    mov [at_text], rcx
    jmp .field
.passd:
    mov dword [at_tlen], 0
.field:                         ; campo di testo
    call field_scroll
    call try_placeholder
    mov rdi, rbx
    mov rsi, a_size
    mov edx, 20
    call attr_num
    mov r12d, eax
.fieldw:
    mov dword [at_bg], 0xFFFFFF
    lea eax, [r12 * 8 + 8]
    mov edx, 22
.clamp:
    cmp dword [at_kind], 1      ; campi e pulsanti: width, height, imbottitura e sfondo del CSS
    je .clamp2
    cmp dword [rbx + N_TAG], T_IMG
    je .clamp2
    cmp dword [rbx + N_TAG], T_VIDEO
    je .clamp2
    mov rsi, [rbx + N_STYLE]
    test rsi, rsi
    jz .clamp2
    push rax
    push rdx
    mov eax, [rsi + S_WIDTH]
    cmp eax, AUTO
    je .cs1
    mov ecx, [lcw]
    call f_bbox
    cmp eax, AUTO
    je .cs1
    test eax, eax
    jle .cs1
    mov [rsp + 8], eax
.cs1:
    mov eax, [rsi + S_PT]
    add eax, [rsi + S_PB]
    mov ecx, [rsi + S_BW]
    lea eax, [rax + rcx * 2]
    mov ecx, [rsi + S_HEIGHT]
    cmp ecx, AUTO
    je .cs2
    test ecx, PCT
    jnz .cs2
    test ecx, ecx
    jle .cs2
    cmp byte [rsi + S_BOXS], 0
    jne .cs1b
    add ecx, eax
.cs1b:
    mov [rsp], ecx
    jmp .cs3
.cs2:
    test eax, eax
    jz .cs3
    add eax, 16
    cmp eax, [rsp]
    jle .cs3
    mov [rsp], eax
.cs3:
    mov eax, [rsi + S_BG]
    cmp eax, NOCOLOR
    je .cs4
    cmp dword [at_kind], 3
    je .cs4
    mov [at_bg], eax
.cs4:
    pop rdx
    pop rax
.clamp2:
    cmp eax, 8
    jae .c1
    mov eax, 8
.c1:
    mov ecx, [lcw]
    cmp ecx, 16
    jb .out
    cmp eax, ecx
    jbe .out
    mov eax, ecx
.out:
    pop r13
    pop r12
    pop rbx
    ret

; bg_fill: rdi = elemento IT_IMAGE, esi = x, edx = y, ecx = larghezza, r8d = altezza del riquadro,
; r9 = stile: scarica l'immagine di background-image e ne mette nel riquadro il pezzo giusto secondo
; background-size (cover, contain, stirata, naturale) e background-position (anche gli sprite)
bg_fill:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 2048 + 48
    mov rbx, rdi
    mov [rsp + 2048], esi       ; x
    mov [rsp + 2052], edx       ; y
    mov [rsp + 2056], ecx       ; larghezza
    mov [rsp + 2060], r8d       ; altezza
    mov rbp, r9
    cmp ecx, 4
    jl .out
    cmp r8d, 4
    jl .out
    mov rdx, [rbp + S_BGIMG]
    mov ecx, [rbp + S_BGILEN]
    cmp ecx, 5                  ; data: e i formati che girino non decodifica: niente richiesta
    jb .chk
    mov eax, [rdx]
    or eax, 0x20202020
    cmp eax, 'data'
    jne .bgu
    mov rdi, rdx
    mov esi, ecx
    call img_data
    jmp .bgd
.bgu:
.chk:
    mov rdi, rsp
    lea rsi, [cur_url]
    call url_resolve
    mov rdi, rsp
    call img_get
.bgd:
    test rax, rax
    jz .out
    mov r12, rax                ; pixel
    mov r13d, edx               ; larghezza dell'immagine
    mov r14d, ecx               ; altezza
    test r13d, r13d
    jz .out
    test r14d, r14d
    jz .out
    mov [rbx + I_TLEN], r13     ; passo fra le righe
    movzx eax, byte [rbp + S_BGSIZE]
    cmp eax, 1
    je .cover
    cmp eax, 2
    je .contain
    cmp eax, 3
    je .stretch
    ; naturale: un pezzo dell'immagine (al massimo il riquadro), posizione in px o allineata
    xor r15d, r15d              ; asse
.ax:
    mov ecx, [rsp + 2056 + r15 * 4]     ; misura del riquadro su quest'asse
    mov edx, r13d
    test r15d, r15d
    jz .a1
    mov edx, r14d
.a1:                            ; edx = misura dell'immagine; eax = scostamento dell'immagine nel riquadro
    movzx eax, byte [rbp + S_BGAX + r15]
    cmp eax, 1
    je .acen
    cmp eax, 2
    je .aend
    mov eax, [rbp + S_BGPX + r15 * 4]
    jmp .a2
.acen:
    mov eax, ecx
    sub eax, edx
    sar eax, 1
    jmp .a2
.aend:
    mov eax, ecx
    sub eax, edx
.a2:                            ; parte visibile: [max(0, off), min(box, off + img))
    mov r8d, eax
    test r8d, r8d
    jns .a3
    xor r8d, r8d
.a3:
    lea r9d, [rax + rdx]
    cmp r9d, ecx
    jle .a4
    mov r9d, ecx
.a4:
    cmp r9d, r8d
    jle .out                    ; non si vede nulla
    mov [rsp + 2064 + r15 * 4], r8d     ; inizio nel riquadro
    sub r9d, r8d
    mov [rsp + 2072 + r15 * 4], r9d     ; misura visibile
    sub r8d, eax
    mov [rsp + 2080 + r15 * 4], r8d     ; inizio nell'immagine
    inc r15d
    cmp r15d, 2
    jb .ax
    mov eax, [rsp + 2048]
    add eax, [rsp + 2064]
    mov [rbx + I_X], eax
    mov eax, [rsp + 2052]
    add eax, [rsp + 2068]
    mov [rbx + I_Y], eax
    mov eax, [rsp + 2072]
    mov [rbx + I_W], eax
    mov [rbx + I_COLOR], eax
    mov eax, [rsp + 2076]
    mov [rbx + I_H], eax
    mov [rbx + I_FLAGS], eax
    mov eax, [rsp + 2084]       ; pixel di partenza: riga * passo + colonna
    imul eax, r13d
    add eax, [rsp + 2080]
    lea rax, [r12 + rax * 4]
    mov [rbx + I_TEXT], rax
    jmp .out
.stretch:
    mov eax, [rsp + 2048]
    mov [rbx + I_X], eax
    mov eax, [rsp + 2052]
    mov [rbx + I_Y], eax
    mov eax, [rsp + 2056]
    mov [rbx + I_W], eax
    mov eax, [rsp + 2060]
    mov [rbx + I_H], eax
    mov [rbx + I_TEXT], r12
    mov [rbx + I_COLOR], r13d
    mov [rbx + I_FLAGS], r14d
    jmp .out
.cover:                         ; riempie il riquadro e taglia al centro quel che avanza
    mov eax, [rsp + 2056]       ; larghezza * altezza dell'immagine contro altezza * larghezza
    imul eax, r14d
    mov ecx, [rsp + 2060]
    imul ecx, r13d
    cmp eax, ecx
    jle .ctall
    ; riquadro piu' largo: tutta la larghezza, si taglia in altezza: sh = h * iw / w
    mov eax, [rsp + 2060]
    imul eax, r13d
    xor edx, edx
    div dword [rsp + 2056]
    mov ecx, r13d               ; sw
    jmp .cset
.ctall:                         ; riquadro piu' alto: tutta l'altezza, sw = w * ih / h
    mov eax, [rsp + 2056]
    imul eax, r14d
    xor edx, edx
    div dword [rsp + 2060]
    mov ecx, eax
    mov eax, r14d               ; sh
.cset:
    test eax, eax
    jz .out
    test ecx, ecx
    jz .out
    mov [rbx + I_COLOR], ecx
    mov [rbx + I_FLAGS], eax
    mov edx, r14d               ; inizio: al centro
    sub edx, eax
    shr edx, 1
    imul edx, r13d
    mov r8d, r13d
    sub r8d, ecx
    shr r8d, 1
    add edx, r8d
    lea rax, [r12 + rdx * 4]
    mov [rbx + I_TEXT], rax
    mov eax, [rsp + 2048]
    mov [rbx + I_X], eax
    mov eax, [rsp + 2052]
    mov [rbx + I_Y], eax
    mov eax, [rsp + 2056]
    mov [rbx + I_W], eax
    mov eax, [rsp + 2060]
    mov [rbx + I_H], eax
    jmp .out
.contain:                       ; tutta l'immagine, rimpicciolita e centrata
    mov [rbx + I_TEXT], r12
    mov [rbx + I_COLOR], r13d
    mov [rbx + I_FLAGS], r14d
    mov eax, [rsp + 2056]
    imul eax, r14d
    mov ecx, [rsp + 2060]
    imul ecx, r13d
    cmp eax, ecx
    jle .cnar
    ; riquadro piu' largo: altezza piena, larghezza = iw * h / ih
    mov eax, r13d
    imul eax, [rsp + 2060]
    xor edx, edx
    div r14d
    mov [rbx + I_W], eax
    mov ecx, [rsp + 2056]
    sub ecx, eax
    sar ecx, 1
    add ecx, [rsp + 2048]
    mov [rbx + I_X], ecx
    mov eax, [rsp + 2060]
    mov [rbx + I_H], eax
    mov eax, [rsp + 2052]
    mov [rbx + I_Y], eax
    jmp .out
.cnar:
    mov eax, r14d
    imul eax, [rsp + 2056]
    xor edx, edx
    div r13d
    mov [rbx + I_H], eax
    mov ecx, [rsp + 2060]
    sub ecx, eax
    sar ecx, 1
    add ecx, [rsp + 2052]
    mov [rbx + I_Y], ecx
    mov eax, [rsp + 2056]
    mov [rbx + I_W], eax
    mov eax, [rsp + 2048]
    mov [rbx + I_X], eax
.out:
    add rsp, 2048 + 48
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; css_size: rbx = elemento, r12d/r13d = larghezza/altezza (0 = non date) -> sostituite da quelle del
; CSS se sono in px, o in % (la larghezza della riga; l'altezza del contenitore, se nota). Tocca rax, rcx, rdx, r11.
css_size:
    mov rcx, [rbx + N_STYLE]
    test rcx, rcx
    jz .r2
    mov eax, [rcx + S_WIDTH]
    push rcx
    mov ecx, [lcw]
    call resolve
    pop rcx
    cmp eax, AUTO
    je .h
    test eax, eax
    jz .h
    mov r12d, eax
.h:
    mov eax, [rcx + S_HEIGHT]
    cmp eax, AUTO
    je .r
    test eax, PCT
    jz .hp
    cmp dword [cb_h], AUTO
    je .r
    mov ecx, [cb_h]
    call resolve
.hp:
    test eax, eax
    jz .r
    mov r13d, eax
.r:
    mov rcx, [rbx + N_STYLE]
    cmp dword [rcx + S_ASPECT], 0       ; aspect-ratio: l'altezza dalla larghezza
    je .r2
    cmp dword [rcx + S_HEIGHT], AUTO
    jne .r2
    test r12d, r12d
    jz .r2
    mov eax, [rcx + S_ASPECT]
    mul r12
    mov ecx, 10000
    div rcx
    mov r13d, eax
.r2:
    ret

; pad_fix: rdi = stile, ecx = larghezza del contenitore: le imbottiture in percentuale diventano px.
; Tiene tutti i registri
pad_fix:
    cmp byte [rdi + S_PPFIX], 0
    jne .ret
    push rax
    mov rax, [rdi + S_PPT]
    or rax, [rdi + S_PPT + 8]
    jz .out
    push rdx
    push r8
    push r9
    xor r8d, r8d
.l:
    mov eax, [rdi + S_PPT + r8 * 4]
    test eax, eax
    jz .n
    mov r9d, ecx
    imul rax, r9
    add rax, 5000
    xor edx, edx
    mov r9d, 10000
    div r9
    mov [rdi + S_PT + r8 * 4], eax
.n:
    inc r8d
    cmp r8d, 4
    jb .l
    pop r9
    pop r8
    pop rdx
.out:
    pop rax
.ret:
    ret

; img_node: rbx = <img> -> rax = pixel (0 se non c'e'), edx = larghezza, ecx = altezza
img_node:
    test dword [rbx + N_NFLAGS], NF_IMGW
    jnz .w
    mov rdi, rbx                ; prima volta che si vede: poi l'evento load (bg.asm)
    call iw_add
.w:
    push r12
    push r13
    push r14
    push r15
    push rbp
    sub rsp, 2056
    mov rdi, rbx
    lea rsi, [a_src]
    call get_attr
    test rax, rax
    jz .no
    cmp rdx, 5
    jb .url
    mov ecx, [rax]
    or ecx, 0x20202020
    cmp ecx, 'data'
    jne .url
    mov rdi, rax
    mov rsi, rdx
    call img_data
    jmp .out
.url:
    mov rcx, rdx
    mov rdx, rax
    mov rdi, rsp
    lea rsi, [cur_url]
    call url_resolve
    mov rdi, rsp
    call img_get
    jmp .out
.no:
    xor eax, eax
.out:
    add rsp, 2056
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    ret

; img_stat: rdi = <img> -> eax = -2 senza src, -1 in arrivo, 0 errore, 1 pronta (edx, ecx = misure).
; Se non era mai stata chiesta la chiede.
global img_stat
img_stat:
    push rbx
    mov rbx, rdi
    lea rsi, [a_src]
    call get_attr
    test rax, rax
    jz .no
    test rdx, rdx
    jz .no
    call img_node
    test rax, rax
    jnz .ok
    xor eax, eax
    cmp byte [img_wait], 0
    je .r
    dec eax
    jmp .r
.ok:
    mov eax, 1
    jmp .r
.no:
    mov eax, -2
.r:
    pop rbx
    ret

; field_scroll: rbx = elemento. data-gs = quanti caratteri all'inizio del valore sono scorsi fuori dal campo
field_scroll:
    cmp dword [at_tlen], 0
    je .r
    cmp dword [rbx + N_TAG], T_INPUT
    jne .r
    mov rdi, rbx
    lea rsi, [a_gs]
    call get_attr
    test rax, rax
    jz .r
    mov rcx, rdx
    mov rdx, rax
    xor eax, eax
.d:
    test rcx, rcx
    jz .go
    movzx r8d, byte [rdx]
    sub r8d, '0'
    cmp r8d, 9
    ja .go
    imul eax, eax, 10
    add eax, r8d
    inc rdx
    dec rcx
    jmp .d
.go:
    test eax, eax
    jz .r
    mov ecx, eax
    mov rsi, [at_text]
    mov edx, [at_tlen]
    call utf8_prefix            ; rdx = byte dei primi N caratteri
    mov eax, [at_tlen]
    cmp rdx, rax
    jae .empty
    add [at_text], rdx
    sub eax, edx
    mov [at_tlen], eax
    ret
.empty:
    mov dword [at_tlen], 0
.r:
    ret

; try_placeholder: rbx = elemento. Se il testo e' vuoto usa l'attributo placeholder (in grigio)
try_placeholder:
    cmp dword [at_tlen], 0
    jne .r
    mov rdi, rbx
    lea rsi, [a_placeholder]
    call get_attr
    test rax, rax
    jz .r
    mov [at_text], rax
    mov [at_tlen], edx
    mov dword [at_ph], 1
.r:
    ret

; flow_atomic: rdi = elemento, eax = larghezza, edx = altezza (da atomic_info)
flow_atomic:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12d, eax
    mov r13d, edx
    mov rcx, [rbx + N_STYLE]
    test rcx, rcx
    jz .nost
    mov byte [rcx + S_ATOM], 1
.nost:
    mov ecx, 8
    call line_fit
    mov r14d, eax               ; posizione nella riga
    cmp qword [at_img], 0
    je .noimg
    mov edi, IT_IMAGE
    call item_new
    mov [rax + I_X], r14d
    mov [rax + I_W], r12d
    mov [rax + I_H], r13d
    mov rcx, [at_img]
    mov [rax + I_TEXT], rcx
    mov ecx, [at_iw]
    mov [rax + I_COLOR], ecx
    mov ecx, [at_ih]
    mov [rax + I_FLAGS], ecx
    mov [rax + I_NODE], rbx
    jmp .out
.noimg:
    cmp dword [at_kind], 3      ; riquadro vuoto e invisibile (pulsante con sola icona): un rettangolo
    jne .vis                    ; trasparente, che ne dice posizione e misure
    mov edi, IT_RECT
    call item_new
    mov [rax + I_X], r14d
    mov [rax + I_W], r12d
    mov [rax + I_H], r13d
    mov dword [rax + I_COLOR], NOCOLOR
    mov [rax + I_NODE], rbx
    jmp .out
.vis:
    cmp dword [at_kind], 1
    je .text
    cmp dword [at_bg], NOCOLOR
    je .border
    mov edi, IT_RECT
    call item_new
    mov [rax + I_X], r14d
    mov [rax + I_W], r12d
    mov [rax + I_H], r13d
    mov ecx, [at_bg]
    mov [rax + I_COLOR], ecx
    mov [rax + I_NODE], rbx
.border:
    mov r8d, 0x707070           ; campi: la cornice del CSS (border: none la toglie)
    mov r9d, 1
    mov eax, [rbx + N_TAG]
    cmp eax, T_INPUT
    je .bcss
    cmp eax, T_SELECT
    je .bcss
    cmp eax, T_TEXTAREA
    jne .bput
.bcss:
    mov rcx, [rbx + N_STYLE]
    test rcx, rcx
    jz .bput
    mov r9d, [rcx + S_BW]
    test r9d, r9d
    jle .text
    mov r8d, [rcx + S_BCOLOR]
.bput:
    push r8
    push r9
    mov edi, IT_BORDER
    call item_new
    pop r9
    pop r8
    mov [rax + I_X], r14d
    mov [rax + I_W], r12d
    mov [rax + I_H], r13d
    mov [rax + I_COLOR], r8d
    mov [rax + I_FLAGS], r9d
    mov [rax + I_NODE], rbx
.text:
    cmp dword [at_tlen], 0
    je .out
    cmp r13d, 16
    jb .out
    cmp dword [rbx + N_TAG], T_TEXTAREA
    je .multi
    mov rsi, [at_text]
    mov edx, [at_tlen]
    mov ecx, r12d               ; quanti caratteri ci stanno
    cmp dword [at_kind], 1
    je .t1
    sub ecx, 8
.t1:
    shr ecx, 3
    call utf8_prefix
    test eax, eax
    jz .out
    mov r15d, eax
    push rdx
    mov edi, IT_TEXT
    call item_new
    pop rdx
    mov [rax + I_TLEN], rdx
    mov rcx, [at_text]
    mov [rax + I_TEXT], rcx
    mov [rax + I_NODE], rbx
    mov dword [rax + I_FLAGS], (1 << 8) | 0x80
    mov dword [rax + I_H], 16
    lea ecx, [r15 * 8]
    mov [rax + I_W], ecx
    mov edx, r14d
    cmp dword [at_kind], 1
    je .tx
    add edx, 4
    cmp dword [at_kind], 2      ; nei pulsanti il testo sta al centro
    jne .tx
    mov edx, r12d
    sub edx, ecx
    shr edx, 1
    add edx, r14d
.tx:
    mov [rax + I_X], edx
    mov rcx, [rbx + N_STYLE]
    mov edx, [rcx + S_COLOR]
    mov [rax + I_COLOR], edx
    cmp dword [at_kind], 1
    je .out
    cmp dword [rbx + N_TAG], T_IMG
    jne .ty
    mov dword [rax + I_COLOR], 0x707070
.ty:
    mov ecx, r13d
    sub ecx, 16
    shr ecx, 1
    cmp dword [rbx + N_TAG], T_TEXTAREA
    jne .tz
    lea ecx, [r13 - 19]         ; in alto
.tz:
    mov [rax + I_Y], ecx
    cmp dword [at_ph], 0
    je .out
    mov dword [rax + I_COLOR], 0x909090
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.multi:                         ; textarea: una riga di testo per ogni 'a capo'
    push rbp
    mov rbp, [at_text]
    mov eax, [at_tlen]
    push rax                    ; byte rimasti
    xor r15d, r15d              ; riga
.ml:
    cmp qword [rsp], 0
    jle .mdone
    mov eax, r15d
    shl eax, 4
    add eax, 22
    cmp eax, r13d
    ja .mdone
    mov rsi, rbp
    mov rcx, [rsp]
    xor edx, edx
.mf:
    cmp rdx, rcx
    jae .mfd
    cmp byte [rsi + rdx], 10
    je .mfd
    inc rdx
    jmp .mf
.mfd:
    push rdx                    ; lunghezza della riga
    mov ecx, r12d
    sub ecx, 8
    shr ecx, 3
    call utf8_prefix
    test eax, eax
    jz .mskip
    push rdx
    push rax
    mov edi, IT_TEXT
    call item_new
    pop rcx                     ; caratteri
    pop rdx                     ; byte
    mov [rax + I_TLEN], rdx
    mov [rax + I_TEXT], rbp
    mov [rax + I_NODE], rbx
    mov dword [rax + I_FLAGS], (1 << 8) | 0x80
    mov dword [rax + I_H], 16
    lea ecx, [rcx * 8]
    mov [rax + I_W], ecx
    lea edx, [r14 + 4]
    mov [rax + I_X], edx
    mov rcx, [rbx + N_STYLE]
    mov edx, [rcx + S_COLOR]
    mov [rax + I_COLOR], edx
    cmp dword [at_ph], 0
    je .my
    mov dword [rax + I_COLOR], 0x909090
.my:
    mov ecx, r15d
    shl ecx, 4
    neg ecx
    lea ecx, [rcx + r13 - 19]
    mov [rax + I_Y], ecx
.mskip:
    pop rdx
    inc rdx
    add rbp, rdx
    sub [rsp], rdx
    inc r15d
    jmp .ml
.mdone:
    add rsp, 8
    pop rbp
    jmp .out

; ============================================================================
;  inline-block: il contenuto si impagina a blocco (larghezza: width o quella del
;  contenuto, al massimo la riga) in 0,0 e in una catena a parte; nella riga va un
;  segnaposto IT_GROUP che line_flush sostituisce con quei pezzi spostati al loro posto.
; ============================================================================
; flow_iblock: rdi = elemento (rbx nel chiamante), r13 = suo stile
flow_iblock:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, r13
    mov eax, [r12 + S_WIDTH]    ; larghezza esterna (margini compresi)
    mov ecx, [lcw]
    mov rsi, r12
    call f_bbox
    cmp eax, AUTO
    je .fit
    add eax, [r12 + S_ML]
    add eax, [r12 + S_MR]
    jmp .w
.fit:
    mov rdi, rbx
    call measure_block          ; eax = minimo, edx = comodo
    cmp edx, [lcw]
    jle .f1
    mov edx, [lcw]
.f1:
    cmp edx, eax
    jge .f2
    mov edx, eax
.f2:
    mov eax, edx
.w:
    cmp eax, 1
    jge .w1
    mov eax, 1
.w1:
    mov r14d, eax
    ; stato dell'impaginazione da parte
    sub rsp, 96
    mov rax, [items_head]
    mov [rsp], rax
    mov rax, [items_tail]
    mov [rsp + 8], rax
    mov rax, [line_prev]
    mov [rsp + 16], rax
    mov eax, [lcx]
    mov [rsp + 24], eax
    mov eax, [lcw]
    mov [rsp + 28], eax
    mov eax, [ly]
    mov [rsp + 32], eax
    mov eax, [lpend]
    mov [rsp + 36], eax
    mov eax, [line_x]
    mov [rsp + 40], eax
    mov eax, [line_h]
    mov [rsp + 44], eax
    mov al, [line_open]
    mov [rsp + 48], al
    mov al, [line_space]
    mov [rsp + 49], al
    mov al, [lalign]
    mov [rsp + 50], al
    mov al, [nowrap]
    mov [rsp + 51], al
    mov rax, [r12 + S_WIDTH]    ; width e height
    mov [rsp + 56], rax
    mov rax, [r12 + S_MAXW]     ; max-width e flags
    mov [rsp + 64], rax
    mov eax, [r12 + S_POS]
    mov [rsp + 72], eax
    xor eax, eax
    mov [items_head], rax
    mov [items_tail], rax
    mov [line_prev], rax
    mov [lcx], eax
    mov [lcw], r14d
    mov [ly], eax
    mov [lpend], eax
    mov [line_x], eax
    mov [line_h], eax
    mov [line_open], al
    mov [line_space], al
    mov [nowrap], al
    mov byte [force_w], 0
    mov dword [r12 + S_WIDTH], AUTO
    mov dword [r12 + S_MAXW], AUTO
    and dword [r12 + S_FLAGS], ~(SF_MLAUTO | SF_MRAUTO)
    cmp dword [r12 + S_POS], POS_RELATIVE
    jb .lay
    mov dword [r12 + S_POS], POS_STATIC
.lay:
    mov rdi, rbx
    call layout_block
    mov eax, [ly]
    add eax, [lpend]
    mov r15d, eax               ; altezza esterna
    mov rbp, [items_head]       ; la catena del gruppo
    mov r13, [items_tail]
    mov rax, [rsp + 56]
    mov [r12 + S_WIDTH], rax
    mov rax, [rsp + 64]
    mov [r12 + S_MAXW], rax
    mov eax, [rsp + 72]
    mov [r12 + S_POS], eax
    mov rax, [rsp]
    mov [items_head], rax
    mov rax, [rsp + 8]
    mov [items_tail], rax
    mov rax, [rsp + 16]
    mov [line_prev], rax
    mov eax, [rsp + 24]
    mov [lcx], eax
    mov eax, [rsp + 28]
    mov [lcw], eax
    mov eax, [rsp + 32]
    mov [ly], eax
    mov eax, [rsp + 36]
    mov [lpend], eax
    mov eax, [rsp + 40]
    mov [line_x], eax
    mov eax, [rsp + 44]
    mov [line_h], eax
    mov al, [rsp + 48]
    mov [line_open], al
    mov al, [rsp + 49]
    mov [line_space], al
    mov al, [rsp + 50]
    mov [lalign], al
    mov al, [rsp + 51]
    mov [nowrap], al
    add rsp, 96
    test rbp, rbp
    jnz .some
    xor r13d, r13d
.some:
    mov eax, r14d               ; il segnaposto nella riga
    mov edx, r15d
    mov ecx, 4
    call line_fit
    push rax
    mov edi, IT_GROUP
    call item_new
    pop rcx
    mov [rax + I_X], ecx
    mov dword [rax + I_Y], 0
    mov [rax + I_W], r14d
    mov [rax + I_H], r15d
    mov [rax + I_TEXT], rbp
    mov [rax + I_TLEN], r13
    mov [rax + I_NODE], rbx
    movzx ecx, byte [r12 + S_VALIGN]
    mov [rax + I_FLAGS], ecx
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ============================================================================
;  Il flusso: i figli di un elemento, uno dopo l'altro
; ============================================================================
flow_children:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov rbx, [rdi + N_FIRST]
.l:
    test rbx, rbx
    jz .out
    mov eax, [rbx + N_TYPE]
    cmp eax, NT_TEXT
    jne .el
    mov rsi, [r12 + N_STYLE]
    test rsi, rsi
    jz .n
    mov rdi, rbx
    call flow_text
    jmp .n
.el:
    cmp eax, NT_ELEMENT
    jne .n
    mov r13, [rbx + N_STYLE]
    test r13, r13
    jz .n
    cmp byte [r13 + S_DISPLAY], D_NONE
    je .n
    cmp dword [r13 + S_POS], POS_ABSOLUTE
    je .out_of_flow
    cmp dword [r13 + S_POS], POS_FIXED
    jne .inflow                 ; (sticky vale 4: resta nel flusso, come relative)
.out_of_flow:
    mov rdi, rbx                ; absolute/fixed: fuori dal flusso, si mette dopo
    call abs_defer
    jmp .n
.inflow:
    cmp dword [rbx + N_TAG], T_BR
    je .br
    mov rdi, rbx
    call atomic_info
    test eax, eax
    jz .notatomic
    mov rdi, rbx
    call flow_atomic
    jmp .n
.notatomic:
    mov rdi, rbx
    movzx eax, byte [r13 + S_DISPLAY]
    cmp eax, D_INLINE
    je .inline
    cmp eax, D_IBLOCK
    jne .noib
    call flow_iblock            ; inline-block: un riquadro a blocco dentro la riga
    jmp .n
.noib:
    cmp dword [r13 + S_POS], POS_RELATIVE
    jae .rel
.blk:
    cmp eax, D_TABLE
    jne .lb
    call flex_as_block          ; flex con testo diretto: a blocco
    jnc .table
.lb:
    mov rdi, rbx
    call layout_block
    jmp .n
.rel:                           ; relative/sticky a blocco: al suo posto, poi spostato
    push qword [items_tail]
    push rax
    call .blkcall
    pop rax
    pop rsi
    mov rdi, rbx
    call rel_shift
    jmp .n
.blkcall:
    mov rdi, rbx
    cmp eax, D_TABLE
    jne layout_block
    call flex_as_block
    mov rdi, rbx
    jnc layout_table
    jmp layout_block
.table:
    call layout_table
    jmp .n
.inline:
    call flow_children
    jmp .n
.br:
    cmp byte [line_open], 0
    je .brempty
    call line_flush
    jmp .n
.brempty:
    mov eax, [lpend]
    add [ly], eax
    mov dword [lpend], 0
    mov rsi, r13
    call style_lh
    add [ly], eax
.n:
    mov rbx, [rbx + N_NEXT]
    jmp .l
.out:
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  Blocchi
; ============================================================================
; layout_block: rdi = elemento a blocco, messo nel contenitore corrente
%define B_OLDCX   [rsp]
%define B_OLDCW   [rsp + 4]
%define B_OLDAL   [rsp + 8]
%define B_TOP     [rsp + 12]
%define B_START   [rsp + 16]
%define B_FORCED  [rsp + 20]
%define B_OLDCB   [rsp + 24]        ; altezza del contenitore dei genitori
%define B_MYH     [rsp + 28]        ; altezza definita di questo blocco (px) o AUTO
%define B_BGIMG   [rsp + 32]        ; elemento IT_IMAGE dell'immagine di sfondo (o 0)
layout_block:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 40
    mov rbx, rdi
    mov r12, [rbx + N_STYLE]
    call line_flush
    movzx eax, byte [force_w]
    mov byte [force_w], 0
    mov B_FORCED, eax
    mov rdi, r12
    mov ecx, [lcw]
    call pad_fix
    test eax, eax
    jz .normal
    mov r13d, [lcx]
    mov r14d, [lcw]
    jmp .vert
.normal:
    mov ecx, [lcw]
    mov r8d, [r12 + S_ML]
    mov r9d, [r12 + S_MR]
    mov r10d, [r12 + S_BW]      ; cornice e spazio interno, ai due lati
    shl r10d, 1
    add r10d, [r12 + S_PL]
    add r10d, [r12 + S_PR]
    xor edi, edi                ; 1 = larghezza decisa dal contenitore
    mov eax, [r12 + S_WIDTH]
    call resolve
    cmp eax, AUTO
    je .autow
    test edx, edx               ; le percentuali comprendono cornice e spazio interno
    jnz .w1
    cmp byte [r12 + S_BOXS], 0  ; anche box-sizing: border-box
    jne .w1
    add eax, r10d
.w1:
    mov r14d, eax
    jmp .maxw
.autow:
    mov r14d, ecx
    sub r14d, r8d
    sub r14d, r9d
    mov edi, 1
.maxw:
    mov eax, [r12 + S_MAXW]
    call resolve
    cmp eax, AUTO
    je .pos
    test edx, edx
    jnz .m1
    cmp byte [r12 + S_BOXS], 0
    jne .m1
    add eax, r10d
.m1:
    cmp r14d, eax
    jle .pos
    mov r14d, eax
    xor edi, edi
.pos:
    mov eax, [r12 + S_MINW]     ; min-width
    cmp eax, AUTO
    je .pos2
    call resolve
    cmp byte [r12 + S_BOXS], 0
    jne .mn1
    add eax, r10d
.mn1:
    cmp r14d, eax
    jge .pos2
    mov r14d, eax
.pos2:
    cmp r14d, 8
    jge .p1
    mov r14d, 8
.p1:
    test edi, edi
    jnz .p3
    mov eax, ecx                ; margini automatici: al centro, o a destra
    sub eax, r14d
    sub eax, r8d
    sub eax, r9d
    jle .p3
    test dword [r12 + S_FLAGS], SF_MLAUTO
    jz .p3
    test dword [r12 + S_FLAGS], SF_MRAUTO
    jz .p2
    shr eax, 1
.p2:
    add r8d, eax
.p3:
    mov r13d, [lcx]
    add r13d, r8d
.vert:
    xor eax, eax                ; il margine sopra si fonde con quello in sospeso
    cmp dword B_FORCED, 0
    jne .v1
    mov eax, [r12 + S_MT]
    test eax, eax
    jns .v1
    xor eax, eax
.v1:
    cmp eax, [lpend]
    jle .v2
    mov [lpend], eax
.v2:
    mov eax, [r12 + S_BW]
    or eax, [r12 + S_PT]
    or eax, B_FORCED
    cmp byte [r12 + S_DISPLAY], D_LISTITEM
    jne .v3
    or al, [r12 + S_LIST]
.v3:
    test eax, eax
    jz .v4
    mov eax, [lpend]
    add [ly], eax
    mov dword [lpend], 0
.v4:
    mov eax, [ly]
    add eax, [lpend]
    mov B_TOP, eax
    xor r15d, r15d              ; sfondo
    xor ebp, ebp                ; cornice
    mov eax, [r12 + S_BG]
    cmp eax, NOCOLOR
    je .nobg
    mov ecx, [rbx + N_TAG]
    cmp ecx, T_BODY
    je .pagebg
    cmp ecx, T_HTML
    jne .bg
.pagebg:
    and eax, 0xFFFFFF           ; lo sfondo della pagina e' sempre pieno
    mov [page_bg], eax
    jmp .nobg
.bg:
    mov edi, IT_RECT
    call item_new
    mov r15, rax
    mov [rax + I_X], r13d
    mov [rax + I_W], r14d
    mov ecx, B_TOP
    mov [rax + I_Y], ecx
    mov ecx, [r12 + S_BG]
    mov [rax + I_COLOR], ecx
    mov [rax + I_NODE], rbx
.nobg:
    mov qword B_BGIMG, 0        ; background-image: un'immagine sopra il colore, misure alla fine
    cmp qword [r12 + S_BGIMG], 0
    je .nobgi
    mov ecx, [rbx + N_TAG]
    cmp ecx, T_BODY
    je .nobgi
    cmp ecx, T_HTML
    je .nobgi
    mov edi, IT_IMAGE
    call item_new
    mov dword [rax + I_W], 0    ; vuota finche' bg_fill non la riempie
    mov dword [rax + I_H], 0
    mov [rax + I_NODE], rbx
    mov B_BGIMG, rax
.nobgi:
    cmp dword [r12 + S_BW], 0
    jle .noborder
    mov edi, IT_BORDER
    call item_new
    mov rbp, rax
    mov [rax + I_X], r13d
    mov [rax + I_W], r14d
    mov ecx, B_TOP
    mov [rax + I_Y], ecx
    mov ecx, [r12 + S_BCOLOR]
    mov [rax + I_COLOR], ecx
    mov ecx, [r12 + S_BW]
    mov [rax + I_FLAGS], ecx
    mov [rax + I_NODE], rbx
.noborder:
    cmp byte [r12 + S_DISPLAY], D_LISTITEM
    jne .inside
    cmp byte [r12 + S_LIST], 0
    je .inside
    call li_marker
.inside:
    mov eax, [lcx]
    mov B_OLDCX, eax
    mov eax, [lcw]
    mov B_OLDCW, eax
    movzx eax, byte [lalign]
    mov B_OLDAL, eax
    mov eax, [r12 + S_BW]
    mov ecx, eax
    add ecx, [r12 + S_PL]
    add ecx, r13d
    mov [lcx], ecx
    mov ecx, r14d
    sub ecx, eax
    sub ecx, eax
    sub ecx, [r12 + S_PL]
    sub ecx, [r12 + S_PR]
    cmp ecx, 8
    jge .cw
    mov ecx, 8
.cw:
    mov [lcw], ecx
    add eax, [r12 + S_PT]
    add [ly], eax
    mov al, [r12 + S_ALIGN]
    mov [lalign], al
    mov eax, [ly]
    mov B_START, eax
    ; altezza definita: px, o percentuale dell'altezza del contenitore se questa e' nota
    mov eax, [cb_h]
    mov B_OLDCB, eax
    mov eax, [r12 + S_HEIGHT]
    cmp eax, AUTO
    je .hd
    test eax, PCT
    jz .hd
    mov ecx, [cb_h]
    cmp ecx, AUTO
    je .hauto
    call resolve
    jmp .hd
.hauto:
    mov eax, AUTO
.hd:
    cmp eax, AUTO               ; border-box: l'altezza comprende imbottitura e cornice
    je .hd2
    cmp byte [r12 + S_BOXS], 0
    je .hd2
    sub eax, [r12 + S_PT]
    sub eax, [r12 + S_PB]
    sub eax, [r12 + S_BW]
    sub eax, [r12 + S_BW]
    jns .hd2
    xor eax, eax
.hd2:
    cmp eax, AUTO               ; aspect-ratio: altezza dalla larghezza
    jne .hda
    cmp dword [r12 + S_ASPECT], 0
    je .hda
    mov eax, [lcw]
    cmp byte [r12 + S_BOXS], 0
    je .hdc
    mov eax, r14d
.hdc:
    mov ecx, [r12 + S_ASPECT]
    mul rcx
    mov ecx, 10000
    div rcx
    cmp byte [r12 + S_BOXS], 0
    je .hda
    sub eax, [r12 + S_PT]
    sub eax, [r12 + S_PB]
    sub eax, [r12 + S_BW]
    sub eax, [r12 + S_BW]
    jns .hda
    xor eax, eax
.hda:
    cmp eax, AUTO               ; (altezza automatica: max-height non la rende definita)
    je .hd3
    mov ecx, [r12 + S_MAXH]     ; max-height in px: l'altezza definita non la supera
    cmp ecx, AUTO
    je .hd3
    test ecx, PCT
    jnz .hd3
    cmp eax, ecx
    jle .hd3
    mov eax, ecx
.hd3:
    mov B_MYH, eax
    mov [cb_h], eax             ; i figli si riferiscono a questa
    mov rdi, rbx
    test dword [r12 + S_FLAGS], SF_FLEX
    jz .flow
    call flex_children
    jmp .flowed
.flow:
    call flow_children
.flowed:
    call line_flush
    mov eax, B_OLDCB
    mov [cb_h], eax
    mov eax, B_MYH              ; altezza chiesta: almeno quella (o min-height)
    cmp eax, AUTO
    jne .hmy
    mov eax, [r12 + S_MINH]
    test eax, PCT
    jnz .h2
    cmp byte [r12 + S_BOXS], 0
    je .hmy
    sub eax, [r12 + S_PT]
    sub eax, [r12 + S_PB]
.hmy:
    cmp eax, AUTO
    je .h2
    test eax, eax
    jle .h2
    mov ecx, B_TOP              ; da dove comincia il contenuto: se il margine sopra era
    add ecx, [r12 + S_BW]       ; ancora in sospeso, B_START non lo comprende
    add ecx, [r12 + S_PT]
    cmp ecx, B_START
    jge .hb
    mov ecx, B_START
.hb:
    add eax, ecx
    mov ecx, [ly]
    add ecx, [lpend]
    cmp ecx, eax
    jl .hset
    test byte [r12 + S_OVER], 8 ; overflow: hidden: l'altezza chiesta e' quella, il resto si ritaglia
    jz .h2
    cmp dword B_MYH, AUTO
    je .h2
    cmp dword [rbx + N_TAG], T_BODY
    je .h2
    cmp dword [rbx + N_TAG], T_HTML
    je .h2
.hset:
    mov [ly], eax
    mov dword [lpend], 0
.h2:
    mov eax, [r12 + S_BW]
    or eax, [r12 + S_PB]
    or eax, B_FORCED
    jz .h3
    mov eax, [lpend]
    add eax, [r12 + S_PB]
    add eax, [r12 + S_BW]
    add [ly], eax
    mov dword [lpend], 0
.h3:
    mov eax, [ly]
    sub eax, B_TOP
    jns .h4
    xor eax, eax
.h4:
    mov ecx, [r12 + S_MAXH]     ; max-height in px: il riquadro non la supera (il contenuto deborda)
    cmp ecx, AUTO
    je .h4b
    test ecx, PCT
    jnz .h4b
    test ecx, ecx
    js .h4b
    cmp byte [r12 + S_BOXS], 0
    jne .h4a
    add ecx, [r12 + S_PT]
    add ecx, [r12 + S_PB]
    add ecx, [r12 + S_BW]
    add ecx, [r12 + S_BW]
.h4a:
    cmp eax, ecx
    jle .h4b
    mov eax, ecx
    mov ecx, B_TOP
    add ecx, eax
    mov [ly], ecx
.h4b:
    test r15, r15
    jz .h5
    mov [r15 + I_H], eax
.h5:
    test rbp, rbp
    jz .h6
    mov [rbp + I_H], eax
.h6:
    mov rdi, B_BGIMG
    test rdi, rdi
    jz .h7
    mov edx, B_TOP              ; (prima del push: B_TOP e' relativo a rsp)
    push rax
    mov esi, r13d
    mov ecx, r14d
    mov r8d, eax
    mov r9, r12
    call bg_fill
    pop rax
.h7:
    mov [rbx + N_H], eax
    mov [rbx + N_X], r13d
    mov [rbx + N_W], r14d
    mov byte [r12 + S_BOXED], 1
    mov eax, B_TOP
    mov [rbx + N_Y], eax
    cmp dword B_FORCED, 0
    jne .restore
    mov eax, [r12 + S_MB]
    cmp eax, [lpend]
    jle .restore
    mov [lpend], eax
.restore:
    mov eax, B_OLDCX
    mov [lcx], eax
    mov eax, B_OLDCW
    mov [lcw], eax
    mov eax, B_OLDAL
    mov [lalign], al
    mov [blk_bg], r15
    mov [blk_border], rbp
    add rsp, 40
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; li_marker: rbx = voce di elenco, r12 = stile, r13d = bordo sinistro: pallino o numero
li_marker:
    push r14
    push r15
    cmp byte [r12 + S_LIST], 2
    je .num
    mov r14, bullet
    mov r15d, 3
    mov r8d, 1                  ; caratteri
    jmp .emit
.num:
    mov ecx, 1                  ; a che numero siamo
    mov rax, rbx
.cnt:
    mov rax, [rax + N_PREV]
    test rax, rax
    jz .fmt
    cmp dword [rax + N_TYPE], NT_ELEMENT
    jne .cnt
    cmp dword [rax + N_TAG], T_LI
    jne .cnt
    inc ecx
    jmp .cnt
.fmt:
    push rcx
    mov edi, 16
    call salloc
    pop rcx
    mov r14, rax
    lea rdi, [rax + 15]
    mov byte [rdi], '.'
    mov eax, ecx
    mov ecx, 10
    mov r15d, 1
.d:
    xor edx, edx
    div ecx
    add dl, '0'
    dec rdi
    mov [rdi], dl
    inc r15d
    test eax, eax
    jnz .d
    mov r14, rdi
    mov r8d, r15d
.emit:
    push r8
    mov edi, IT_TEXT
    call item_new
    pop r8
    mov [rax + I_TEXT], r14
    mov [rax + I_TLEN], r15
    shl r8d, 3
    mov [rax + I_W], r8d
    mov dword [rax + I_H], 16
    mov ecx, r13d
    sub ecx, 8
    sub ecx, r8d
    mov [rax + I_X], ecx
    mov ecx, [ly]
    mov [rax + I_Y], ecx
    mov ecx, [r12 + S_COLOR]
    mov [rax + I_COLOR], ecx
    mov dword [rax + I_FLAGS], (1 << 8) | 0x80
    mov [rax + I_NODE], rbx
    pop r15
    pop r14
    ret

; ============================================================================
;  Misure: quanto e' largo un contenuto, al minimo (la parola piu' lunga) e
;  stando comodo (tutto su una riga). Servono alle colonne delle tabelle.
; ============================================================================
m_break:
    mov eax, [m_cur]
    cmp eax, [m_max]
    jle .n
    mov [m_max], eax
.n:
    mov dword [m_cur], 0
    mov byte [m_space], 0
    ret

; m_add_wide: come m_add ma senza toccare il minimo (eax = larghezza comoda)
m_add_wide:
    cmp byte [m_space], 0
    je .b
    cmp dword [m_cur], 0
    je .b
    add [m_cur], ecx
.b:
    add [m_cur], eax
    mov byte [m_space], 0
    ret

; m_add: eax = larghezza di un pezzo che non si spezza, ecx = spazio prima
m_add:
    cmp eax, [m_min]
    jle .a
    mov [m_min], eax
.a:
    cmp byte [m_space], 0
    je .b
    cmp dword [m_cur], 0
    je .b
    add [m_cur], ecx
.b:
    add [m_cur], eax
    mov byte [m_space], 0
    ret

measure_text:                   ; rdi = nodo di testo, rsi = stile
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, [rdi + N_TEXT]
    mov r13, [rdi + N_TLEN]
    add r13, r12
    movzx ebx, byte [rsi + S_SCALE] ; corpo in px
    mov r15d, ebx
    movzx eax, byte [rsi + S_PRE]
    cmp eax, WS_PRE
    je .pre
    push rbp
    mov ebp, eax
    mov byte [sp_lit], ' '
    lea rsi, [sp_lit]
    mov edx, 1
    mov ecx, ebx
    call text_px
    mov r15d, eax
.ws:
    cmp r12, r13
    jae .wsout
    cmp byte [r12], ' '
    ja .word
    cmp byte [r12], 10
    jne .wsb
    cmp ebp, WS_LINES
    jne .wsb
    call m_break
.wsb:
    mov byte [m_space], 1
    inc r12
    jmp .ws
.word:
    mov r14, r12
.w1:
    cmp r12, r13
    jae .wend
    mov cl, [r12]
    cmp cl, ' '
    jbe .wend
    inc r12
    jmp .w1
.wend:
    mov rsi, r14
    mov rdx, r12
    sub rdx, r14
    mov ecx, ebx
    call text_px
    mov ecx, r15d
    cmp ebp, WS_NOWRAP
    je .nw
    call m_add
    jmp .ws
.nw:                            ; nowrap: il minimo e' tutta la riga
    call m_add_wide
    mov eax, [m_cur]
    cmp eax, [m_min]
    jle .ws
    mov [m_min], eax
    jmp .ws
.wsout:
    pop rbp
    jmp .out
.pre:
    xor eax, eax
.p1:
    cmp r12, r13
    jae .pend
    mov cl, [r12]
    inc r12
    cmp cl, 10
    je .pnl
    and cl, 0xC0
    cmp cl, 0x80
    je .p1
    mov ecx, ebx
    shr ecx, 1
    add eax, ecx
    jmp .p1
.pnl:
    xor ecx, ecx
    call m_add
    call m_break
    jmp .pre
.pend:
    xor ecx, ecx
    call m_add
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; atomic_pct: rdi = immagine o campo, eax = larghezza di atomic_info -> CF = 1 se width o max-width e' in
; percentuale: nelle misure del contenuto il minimo e' 0 (CSS Sizing 5.2.2) e la percentuale non conta
; (eax = larghezza naturale), altrimenti un <input width:100%> allargava i flex che lo contengono
atomic_pct:
    mov rsi, [rdi + N_STYLE]
    mov ecx, [rsi + S_WIDTH]
    cmp ecx, AUTO
    je .mx
    test ecx, ecx
    jle .mx
    test ecx, PCT
    jz .no
    push rsi
    push rcx
    mov dword [rsi + S_WIDTH], AUTO
    call atomic_info
    pop rcx
    pop rsi
    mov [rsi + S_WIDTH], ecx
    stc
    ret
.mx:
    mov ecx, [rsi + S_MAXW]
    cmp ecx, AUTO
    je .no
    test ecx, ecx
    jle .no
    test ecx, PCT
    jz .no
    stc
    ret
.no:
    clc
    ret

measure_children:               ; rdi = elemento
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov rbx, [rdi + N_FIRST]
.l:
    test rbx, rbx
    jz .out
    mov eax, [rbx + N_TYPE]
    cmp eax, NT_TEXT
    jne .el
    mov rsi, [r12 + N_STYLE]
    test rsi, rsi
    jz .n
    mov rdi, rbx
    call measure_text
    jmp .n
.el:
    cmp eax, NT_ELEMENT
    jne .n
    mov r13, [rbx + N_STYLE]
    test r13, r13
    jz .n
    cmp byte [r13 + S_DISPLAY], D_NONE
    je .n
    cmp dword [r13 + S_POS], POS_ABSOLUTE   ; fuori dal flusso: non allarga nessuno
    je .n
    cmp dword [r13 + S_POS], POS_FIXED
    je .n
    cmp dword [rbx + N_TAG], T_BR
    jne .nobr
    call m_break
    jmp .n
.nobr:
    mov rdi, rbx
    call atomic_info
    test eax, eax
    jz .notatomic
    mov rdi, rbx
    call atomic_pct
    mov ecx, 8
    jc .apct
    call m_add
    jmp .n
.apct:                          ; si stringe quanto si vuole: conta solo per la larghezza comoda
    call m_add_wide
    jmp .n
.notatomic:
    mov rdi, rbx
    movzx eax, byte [r13 + S_DISPLAY]
    cmp eax, D_INLINE
    je .inline
    cmp eax, D_IBLOCK
    jne .noib
    call measure_block          ; inline-block: un pezzo che non si spezza (il minimo resta il suo)
    push rax
    mov eax, edx
    mov ecx, 4
    call m_add_wide
    pop rax
    cmp eax, [m_min]
    jle .n
    mov [m_min], eax
    jmp .n
.noib:
    cmp eax, D_TABLE
    jne .mb
    call flex_as_block
    jnc .table
.mb:
    mov rdi, rbx
    call measure_block
    jmp .blk
.table:
    mov rdi, rbx
    call table_cols
    mov edx, [rax + TB_MAX]
    mov eax, [rax + TB_MIN]
    mov ecx, [r13 + S_BW]
    lea eax, [rax + rcx * 2]
    lea edx, [rdx + rcx * 2]
.blk:
    push rax
    push rdx
    call m_break
    pop rdx
    pop rax
    cmp eax, [m_min]
    jle .b1
    mov [m_min], eax
.b1:
    cmp edx, [m_max]
    jle .n
    mov [m_max], edx
    jmp .n
.inline:
    call measure_children
.n:
    mov rbx, [rbx + N_NEXT]
    jmp .l
.out:
    pop r13
    pop r12
    pop rbx
    ret

; measure_block: rdi = elemento -> eax = larghezza minima, edx = comoda
; (cornice, spazio interno e margini compresi)
measure_block:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, [rbx + N_STYLE]
    mov eax, [m_cur]
    push rax
    mov eax, [m_max]
    push rax
    mov eax, [m_min]
    push rax
    movzx eax, byte [m_space]
    push rax
    xor eax, eax
    mov [m_cur], eax
    mov [m_max], eax
    mov [m_min], eax
    mov [m_space], al
    test dword [r12 + S_FLAGS], SF_FLEX
    jz .mc
    test dword [r12 + S_FLAGS], SF_FCOL
    jnz .mc
    call measure_flexrow
    jmp .mcd
.mc:
    call measure_children
.mcd:
    call m_break
    mov ecx, [r12 + S_BW]
    shl ecx, 1
    add ecx, [r12 + S_PL]
    add ecx, [r12 + S_PR]
    mov eax, [r12 + S_ML]
    test eax, eax
    js .m1
    add ecx, eax
.m1:
    mov eax, [r12 + S_MR]
    test eax, eax
    js .m2
    add ecx, eax
.m2:
    mov eax, [m_min]
    mov edx, [m_max]
    mov r8d, [r12 + S_WIDTH]    ; larghezza chiesta in px: quella (ma non meno del minimo)
    cmp r8d, AUTO
    je .sum
    test r8d, r8d
    jle .sum
    test r8d, PCT
    jnz .sum
    cmp byte [r12 + S_BOXS], 0  ; border-box: la cornice e' gia' dentro
    je .bb
    sub r8d, [r12 + S_BW]
    sub r8d, [r12 + S_BW]
    sub r8d, [r12 + S_PL]
    sub r8d, [r12 + S_PR]
    jns .bb
    xor r8d, r8d
.bb:
    cmp r8d, eax
    cmovl r8d, eax
    mov eax, r8d
    mov edx, r8d
.sum:
    mov r8d, [r12 + S_MAXW]     ; max-width in px: il contributo non la supera
    cmp r8d, AUTO
    je .sum2
    test r8d, r8d
    jle .sum2
    test r8d, PCT
    jnz .sum2
    cmp byte [r12 + S_BOXS], 0
    je .mx
    sub r8d, [r12 + S_BW]
    sub r8d, [r12 + S_BW]
    sub r8d, [r12 + S_PL]
    sub r8d, [r12 + S_PR]
    jns .mx
    xor r8d, r8d
.mx:
    cmp edx, r8d
    cmovg edx, r8d
    cmp eax, r8d
    cmovg eax, r8d
.sum2:
    add eax, ecx
    add edx, ecx
    pop rcx
    mov [m_space], cl
    pop rcx
    mov [m_min], ecx
    pop rcx
    mov [m_max], ecx
    pop rcx
    mov [m_cur], ecx
    pop r12
    pop rbx
    ret

; ============================================================================
;  Tabelle
; ============================================================================
; next_row: rdi = riga corrente (0 = dall'inizio), rsi = tabella -> rax = riga o 0
; (le righe possono stare dentro thead, tbody, tfoot). Celle senza riga (div
; display:table con figli table-cell): il contenitore fa da riga anonima.
next_row:
    mov rax, [rsi + N_STYLE]    ; flex: la riga anonima e' il contenitore stesso
    test dword [rax + S_FLAGS], SF_FLEX
    jz .tab
    xor eax, eax
    test rdi, rdi
    jnz .ret
    mov rax, rsi
    ret
.tab:
    test rdi, rdi
    jnz .cont
    mov rax, [rsi + N_FIRST]
    mov rdx, rsi
    jmp .l
.cont:
    cmp rdi, rsi                ; la tabella era la riga anonima: finito
    je .none
    mov rax, [rdi + N_NEXT]
    mov rdx, [rdi + N_PARENT]
.l:
    test rax, rax
    jnz .have
    cmp rdx, rsi
    je .ret
    mov rax, [rdx + N_NEXT]
    mov rdx, [rdx + N_PARENT]
    jmp .l
.have:
    cmp dword [rax + N_TYPE], NT_ELEMENT
    jne .next
    mov rcx, [rax + N_STYLE]
    test rcx, rcx
    jz .next
    cmp byte [rcx + S_DISPLAY], D_ROW
    je .ret
    cmp byte [rcx + S_DISPLAY], D_CELL
    je .anon
    mov ecx, [rax + N_TAG]
    cmp ecx, T_TBODY
    je .down
    cmp ecx, T_THEAD
    je .down
    cmp ecx, T_TFOOT
    je .down
.next:
    mov rax, [rax + N_NEXT]
    jmp .l
.down:
    mov rdx, rax
    mov rax, [rax + N_FIRST]
    jmp .l
.anon:
    mov rax, rdx
    ret
.none:
    xor eax, eax
.ret:
    ret

; next_cell: rdi = cella corrente (0 = dall'inizio), rsi = riga -> rax = cella o 0
next_cell:
    test rdi, rdi
    jnz .cont
    mov rax, [rsi + N_FIRST]
    jmp .l
.cont:
    mov rax, [rdi + N_NEXT]
.l:
    test rax, rax
    jz .ret
    cmp dword [rax + N_TYPE], NT_ELEMENT
    jne .next
    mov rcx, [rax + N_STYLE]
    test rcx, rcx
    jz .next
    cmp byte [rcx + S_DISPLAY], D_CELL
    je .ret
    mov rdx, [rsi + N_STYLE]    ; in un flex ogni figlio visibile nel flusso e' una cella
    test dword [rdx + S_FLAGS], SF_FLEX
    jz .next
    cmp byte [rcx + S_DISPLAY], D_NONE
    je .next
    cmp dword [rcx + S_POS], POS_ABSOLUTE
    jb .ret
.next:
    mov rax, [rax + N_NEXT]
    jmp .l
.ret:
    ret

; flex_as_block: rbx = elemento D_TABLE -> CF = 1 se va impaginato a blocco (un flex con testo
; non vuoto tra i figli diretti: le righe di tabella anonime perderebbero quel testo)
flex_as_block:
    mov rax, [rbx + N_STYLE]
    test dword [rax + S_FLAGS], SF_FLEX
    jz .no
    mov rax, [rbx + N_FIRST]
.l:
    test rax, rax
    jz .no
    cmp dword [rax + N_TYPE], NT_TEXT
    jne .n
    mov rsi, [rax + N_TEXT]
    mov rcx, [rax + N_TLEN]
.c:
    test rcx, rcx
    jz .n
    cmp byte [rsi], ' '
    ja .yes
    inc rsi
    dec rcx
    jmp .c
.n:
    mov rax, [rax + N_NEXT]
    jmp .l
.yes:
    stc
    ret
.no:
    clc
    ret

colspan:                        ; rdi = cella -> eax = colonne occupate
    mov rsi, a_colspan
    mov edx, 1
    call attr_num
    test eax, eax
    jnz .a
    inc eax
.a:
    cmp eax, 64
    jbe .ret
    mov eax, 64
.ret:
    ret

; table_cols: rdi = tabella -> rax = misure delle colonne (TB_*)
table_cols:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov rbx, rdi
    mov rsi, a_border           ; border="1": cornice anche alle celle
    call get_attr
    xor ebp, ebp
    test rax, rax
    jz .count
    cmp byte [rax], '0'
    je .count
    mov ebp, 1
    mov rax, [rbx + N_STYLE]
    cmp dword [rax + S_BW], 0
    jne .count
    mov dword [rax + S_BW], 1
    mov dword [rax + S_BCOLOR], 0x808080
.count:
    xor r12d, r12d              ; colonne
    xor r14d, r14d              ; riga
.r1:
    mov rdi, r14
    mov rsi, rbx
    call next_row
    test rax, rax
    jz .alloc
    mov r14, rax
    xor r13d, r13d
    xor r15d, r15d              ; cella
.c1:
    mov rdi, r15
    mov rsi, r14
    call next_cell
    test rax, rax
    jz .c1end
    mov r15, rax
    mov rdi, rax
    call colspan
    add r13d, eax
    jmp .c1
.c1end:
    cmp r13d, r12d
    cmovg r12d, r13d
    jmp .r1
.alloc:
    test r12d, r12d
    jnz .a1
    inc r12d
.a1:
    cmp r12d, 512
    jbe .a2
    mov r12d, 512
.a2:
    lea edi, [r12 * 4]
    lea edi, [rdi * 2 + rdi + TB_SIZEOF]
    call salloc
    mov [rsp], rax
    mov [rax + TB_N], r12d
    xor r14d, r14d
.r2:
    mov rdi, r14
    mov rsi, rbx
    call next_row
    test rax, rax
    jz .sum
    mov r14, rax
    xor r13d, r13d              ; colonna
    xor r15d, r15d
.c2:
    mov rdi, r15
    mov rsi, r14
    call next_cell
    test rax, rax
    jz .r2
    mov r15, rax
    test ebp, ebp
    jz .nob
    mov rax, [r15 + N_STYLE]
    cmp dword [rax + S_BW], 0
    jne .nob
    mov dword [rax + S_BW], 1
    mov dword [rax + S_BCOLOR], 0x808080
.nob:
    mov rdi, r15
    call colspan
    push rax
    cmp eax, 1
    jne .span
    cmp r13d, r12d
    jae .span
    mov rdi, r15
    call measure_block
    mov rcx, [rsp + 8]
    lea rcx, [rcx + TB_ARR + r13 * 4]
    cmp eax, [rcx]
    jle .m1
    mov [rcx], eax
.m1:
    lea rcx, [rcx + r12 * 4]
    cmp edx, [rcx]
    jle .span
    mov [rcx], edx
.span:
    pop rax
    add r13d, eax
    jmp .c2
.sum:
    mov rax, [rsp]
    xor ecx, ecx
    xor edx, edx
    xor r8d, r8d
.s:
    cmp ecx, r12d
    jae .done
    lea r9, [rax + TB_ARR + rcx * 4]
    mov r10d, [r9 + r12 * 4]    ; una colonna senza celle proprie: almeno un po' di spazio
    test r10d, r10d
    jnz .s1
    mov dword [r9], 8
    mov dword [r9 + r12 * 4], 16
.s1:
    add edx, [r9]
    add r8d, [r9 + r12 * 4]
    inc ecx
    jmp .s
.done:
    mov [rax + TB_MIN], edx
    mov [rax + TB_MAX], r8d
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; layout_table: rdi = tabella
%define T_OLDCX   [rsp]
%define T_OLDCW   [rsp + 4]
%define T_ROWY    [rsp + 8]
%define T_MAXH    [rsp + 12]
%define T_X       [rsp + 16]
%define T_COL     [rsp + 20]
%define T_W       [rsp + 24]    ; larghezza delle colonne, tutte insieme
%define T_BW      [rsp + 28]
%define T_TOP     [rsp + 32]
%define T_K       [rsp + 36]    ; celle fatte nella riga
%define T_BG      [rsp + 40]    ; sfondo della tabella
%define T_BORDER  [rsp + 48]
%define T_SAVED   [rsp + 56]    ; sfondi e cornici delle celle della riga
%define T_ROWBG   [rsp + 64]
%define T_OLDAL   [rsp + 72]
layout_table:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 88
    mov rbx, rdi
    mov r12, [rbx + N_STYLE]
    call line_flush
    mov rdi, rbx
    call table_cols
    mov r13, rax
    mov eax, [lcx]
    mov T_OLDCX, eax
    mov eax, [lcw]
    mov T_OLDCW, eax
    movzx eax, byte [lalign]
    mov T_OLDAL, eax
    mov eax, [r12 + S_BW]
    mov T_BW, eax
    mov edi, [r13 + TB_N]
    shl edi, 4
    call salloc
    mov T_SAVED, rax
    ; --- larghezza ---
    mov ecx, [lcw]
    mov eax, [r12 + S_WIDTH]
    call resolve
    mov r8d, T_BW
    shl r8d, 1
    cmp eax, AUTO
    jne .explicit
    mov eax, ecx
    sub eax, r8d
    cmp eax, [r13 + TB_MAX]
    jle .have
    mov eax, [r13 + TB_MAX]
    jmp .have
.explicit:
    sub eax, r8d
.have:
    cmp eax, [r13 + TB_MIN]
    jge .w1
    mov eax, [r13 + TB_MIN]
.w1:
    mov T_W, eax
    mov r14d, eax               ; obiettivo
    mov r15d, [r13 + TB_N]
    lea rsi, [r13 + TB_ARR]     ; min[]
    lea rdi, [rsi + r15 * 4]    ; max[]
    lea r8, [rdi + r15 * 4]     ; w[]
    xor ecx, ecx
    xor r9d, r9d                ; somma data
    cmp r14d, [r13 + TB_MAX]
    jge .wide
    mov r10d, r14d              ; stretta: dal minimo, il resto in proporzione
    sub r10d, [r13 + TB_MIN]
    mov r11d, [r13 + TB_MAX]
    sub r11d, [r13 + TB_MIN]
.n1:
    cmp ecx, r15d
    jae .rest
    mov eax, [rdi + rcx * 4]
    sub eax, [rsi + rcx * 4]
    imul eax, r10d
    xor edx, edx
    div r11d
    add eax, [rsi + rcx * 4]
    mov [r8 + rcx * 4], eax
    add r9d, eax
    inc ecx
    jmp .n1
.wide:
    mov r10d, r14d              ; larga: il comodo, il di piu' in proporzione
    sub r10d, [r13 + TB_MAX]
    mov r11d, [r13 + TB_MAX]
.w2:
    cmp ecx, r15d
    jae .rest
    mov eax, [rdi + rcx * 4]
    imul eax, r10d
    xor edx, edx
    div r11d
    add eax, [rdi + rcx * 4]
    mov [r8 + rcx * 4], eax
    add r9d, eax
    inc ecx
    jmp .w2
.rest:
    mov eax, r14d               ; gli avanzi dei conti: all'ultima colonna
    sub eax, r9d
    add [r8 + r15 * 4 - 4], eax
    test dword [r12 + S_FLAGS], SF_FLEX ; flex senza larghezza: il riquadro occupa la riga,
    jz .pos                     ; le colonne restano comode a sinistra
    cmp dword [r12 + S_WIDTH], AUTO
    jne .pos
    mov eax, [lcw]
    sub eax, T_BW
    sub eax, T_BW
    cmp eax, r14d
    jle .pos
    mov r14d, eax
.pos:
    ; --- posizione ---
    mov eax, T_BW
    lea r14d, [r14 + rax * 2]   ; larghezza con la cornice
    mov r15d, [lcx]
    test dword [r12 + S_FLAGS], SF_CENTER
    jz .left
    mov eax, [lcw]
    sub eax, r14d
    jle .placed
    shr eax, 1
    add r15d, eax
    jmp .placed
.left:
    mov eax, [r12 + S_ML]
    test eax, eax
    js .placed
    add r15d, eax
.placed:
    mov eax, [r12 + S_MT]
    cmp eax, [lpend]
    jle .t1
    mov [lpend], eax
.t1:
    mov eax, [lpend]
    add [ly], eax
    mov dword [lpend], 0
    mov eax, [ly]
    mov T_TOP, eax
    mov qword T_BG, 0
    mov qword T_BORDER, 0
    mov eax, [r12 + S_BG]
    cmp eax, NOCOLOR
    je .nobg
    mov edi, IT_RECT
    call item_new
    mov T_BG, rax
    mov [rax + I_X], r15d
    mov [rax + I_W], r14d
    mov ecx, T_TOP
    mov [rax + I_Y], ecx
    mov ecx, [r12 + S_BG]
    mov [rax + I_COLOR], ecx
    mov [rax + I_NODE], rbx
.nobg:
    cmp dword T_BW, 0
    je .rows
    mov edi, IT_BORDER
    call item_new
    mov T_BORDER, rax
    mov [rax + I_X], r15d
    mov [rax + I_W], r14d
    mov ecx, T_TOP
    mov [rax + I_Y], ecx
    mov ecx, [r12 + S_BCOLOR]
    mov [rax + I_COLOR], ecx
    mov ecx, T_BW
    mov [rax + I_FLAGS], ecx
    mov [rax + I_NODE], rbx
    add [ly], ecx
.rows:
    add r15d, T_BW              ; bordo sinistro delle colonne
    xor r14d, r14d              ; riga
.row:
    mov rdi, r14
    mov rsi, rbx
    call next_row
    test rax, rax
    jz .end
    mov r14, rax
    mov eax, [ly]
    mov T_ROWY, eax
    mov dword T_MAXH, 0
    mov T_X, r15d
    mov dword T_COL, 0
    mov dword T_K, 0
    mov qword T_ROWBG, 0
    cmp r14, rbx                ; riga anonima: lo sfondo e' gia' della tabella
    je .cells
    mov rax, [r14 + N_STYLE]
    mov eax, [rax + S_BG]
    cmp eax, NOCOLOR
    je .cells
    mov edi, IT_RECT
    call item_new
    mov T_ROWBG, rax
    mov [rax + I_X], r15d
    mov ecx, T_W
    mov [rax + I_W], ecx
    mov ecx, T_ROWY
    mov [rax + I_Y], ecx
    mov rcx, [r14 + N_STYLE]
    mov ecx, [rcx + S_BG]
    mov [rax + I_COLOR], ecx
    mov [rax + I_NODE], r14
.cells:
    xor ebp, ebp                ; cella
.cell:
    mov rdi, rbp
    mov rsi, r14
    call next_cell
    test rax, rax
    jz .rowend
    mov rbp, rax
    mov rdi, rax
    call colspan
    mov ecx, T_COL              ; larghezza: le sue colonne
    xor edx, edx
    mov r8d, [r13 + TB_N]
    lea r9, [r13 + TB_ARR]
    lea r9, [r9 + r8 * 8]       ; w[]
.cw:
    test eax, eax
    jz .cwend
    cmp ecx, r8d
    jae .cwend
    add edx, [r9 + rcx * 4]
    inc ecx
    dec eax
    jmp .cw
.cwend:
    mov T_COL, ecx
    test edx, edx
    jnz .cw2
    mov edx, 8
.cw2:
    mov eax, T_X
    mov [lcx], eax
    mov [lcw], edx
    add eax, edx
    mov T_X, eax
    mov eax, T_ROWY
    mov [ly], eax
    mov dword [lpend], 0
    mov byte [force_w], 1
    mov rdi, rbp
    call layout_block
    mov eax, [ly]
    add eax, [lpend]
    mov dword [lpend], 0
    sub eax, T_ROWY
    cmp eax, T_MAXH
    jle .c1
    mov T_MAXH, eax
.c1:
    mov ecx, T_K
    mov edx, [r13 + TB_N]
    cmp ecx, edx
    jae .cell
    mov rdx, T_SAVED
    shl ecx, 4
    mov rax, [blk_bg]
    mov [rdx + rcx], rax
    mov rax, [blk_border]
    mov [rdx + rcx + 8], rax
    inc dword T_K
    jmp .cell
.rowend:
    mov eax, T_MAXH             ; tutte le celle alte quanto la riga
    mov ecx, T_K
    mov rdx, T_SAVED
.fix:
    test ecx, ecx
    jz .fixed
    dec ecx
    mov r8d, ecx
    shl r8d, 4
    mov r9, [rdx + r8]
    test r9, r9
    jz .f1
    mov [r9 + I_H], eax
.f1:
    mov r9, [rdx + r8 + 8]
    test r9, r9
    jz .fix
    mov [r9 + I_H], eax
    jmp .fix
.fixed:
    mov r9, T_ROWBG
    test r9, r9
    jz .f2
    mov [r9 + I_H], eax
.f2:
    add eax, T_ROWY
    mov [ly], eax
    jmp .row
.end:
    mov eax, T_BW
    add [ly], eax
    mov eax, [ly]
    sub eax, T_TOP
    mov [rbx + N_H], eax
    mov rcx, T_BG
    test rcx, rcx
    jz .e1
    mov [rcx + I_H], eax
.e1:
    mov rcx, T_BORDER
    test rcx, rcx
    jz .e2
    mov [rcx + I_H], eax
.e2:
    mov eax, T_TOP
    mov [rbx + N_Y], eax
    mov eax, [r12 + S_MB]
    test eax, eax
    jns .e3
    xor eax, eax
.e3:
    mov [lpend], eax
    mov eax, T_OLDCX
    mov [lcx], eax
    mov eax, T_OLDCW
    mov [lcw], eax
    mov eax, T_OLDAL
    mov [lalign], al
    add rsp, 88
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

%include "flex.inc"

; ============================================================================
;  La pagina intera
; ============================================================================
; ============================================================================
;  position: relative, absolute, fixed (sticky come relative)
; ============================================================================
; abs_defer: rdi = elemento absolute/fixed: in attesa, con la posizione che avrebbe avuto
abs_defer:
    mov eax, [abs_n]
    cmp eax, ABS_MAX
    jae .r
    mov [abs_node + rax * 8], rdi
    mov ecx, [lcx]
    cmp byte [line_open], 0
    je .x
    add ecx, [line_x]
.x:
    mov [abs_sx + rax * 4], ecx
    mov ecx, [ly]
    add ecx, [lpend]
    mov [abs_sy + rax * 4], ecx
    inc dword [abs_n]
.r:
    ret

; off_val: eax = valore di S_TOP/... , ecx = base per le percentuali -> eax (AUTO resta AUTO)
off_val:
    cmp eax, AUTO
    je .r
    mov edx, eax                ; percentuale: solo se positiva col bit PCT (i negativi lo hanno acceso)
    and edx, 0xC0000000
    cmp edx, PCT
    jne .r
    push rax
    and eax, 0xFFFF
    imul eax, ecx
    cdq
    mov r11d, 100
    idiv r11d
    pop rdx
    shl edx, 2                  ; e i px di calc()
    sar edx, 18
    add eax, edx
.r:
    ret

; shift_items: rsi = ultimo elemento prima (0 = dall'inizio), edx = dx, ecx = dy: sposta tutto il resto
shift_items:
    mov rax, rsi
    test rax, rax
    jz .head
    mov rax, [rax + I_NEXT]
    jmp .l
.head:
    mov rax, [items_head]
.l:
    test rax, rax
    jz .r
    add [rax + I_X], edx
    add [rax + I_Y], ecx
    mov rax, [rax + I_NEXT]
    jmp .l
.r:
    ret

; shift_boxes: rdi = elemento, edx = dx, ecx = dy: sposta i riquadri dell'elemento e dei discendenti
shift_boxes:
    mov rax, rdi
.v:
    cmp dword [rax + N_TYPE], NT_ELEMENT
    jne .kids
    add [rax + N_X], edx
    add [rax + N_Y], ecx
.kids:
    mov r8, [rax + N_FIRST]
    test r8, r8
    jz .next
    mov rax, r8
    jmp .v
.next:
    cmp rax, rdi
    je .r
    mov r8, [rax + N_NEXT]
    test r8, r8
    jnz .sib
    mov rax, [rax + N_PARENT]
    test rax, rax
    jz .r
    jmp .next
.sib:
    mov rax, r8
    jmp .v
.r:
    ret

; tr_off: rbx = elemento impaginato, rsi = ultimo elemento di disegno prima di lui -> edx, ecx = spostamento
; di transform (le percentuali sono del suo riquadro). Tocca anche rax, rsi, r8, r11.
tr_off:
    mov r8, [rbx + N_STYLE]
    xor edx, edx
    xor ecx, ecx
    cmp qword [r8 + S_TXP], 0
    je .r
    mov r11d, [rbx + N_W]
    mov eax, [rbx + N_H]
    cmp byte [r8 + S_ATOM], 0   ; immagini e campi: il loro primo elemento di disegno
    je .b
    test rsi, rsi
    jz .h
    mov rsi, [rsi + I_NEXT]
    jmp .i
.h:
    mov rsi, [items_head]
.i:
    test rsi, rsi
    jz .b
    mov r11d, [rsi + I_W]
    mov eax, [rsi + I_H]
.b:
    movsx ecx, word [r8 + S_TYC]
    imul eax, ecx
    cdq
    mov ecx, 100
    idiv ecx
    movsx ecx, word [r8 + S_TYP]
    add ecx, eax
    push rcx
    movsx eax, word [r8 + S_TXC]
    imul eax, r11d
    cdq
    mov ecx, 100
    idiv ecx
    movsx edx, word [r8 + S_TXP]
    add edx, eax
    pop rcx
.r:
    ret

; rel_shift: rdi = elemento relative appena impaginato, rsi = ultimo elemento di disegno prima di lui
rel_shift:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    mov r8, [rbx + N_STYLE]
    xor r9d, r9d                ; dx
    mov eax, [r8 + S_LEFT]
    mov ecx, [lcw]
    call off_val
    cmp eax, AUTO
    jne .dx
    mov eax, [r8 + S_RIGHT]
    call off_val
    cmp eax, AUTO
    je .ddy
    neg eax
.dx:
    mov r9d, eax
.ddy:
    xor r10d, r10d              ; dy (le percentuali in verticale non si risolvono: 0)
    mov eax, [r8 + S_TOP]
    xor ecx, ecx
    call off_val
    cmp eax, AUTO
    jne .dy
    mov eax, [r8 + S_BOTTOM]
    call off_val
    cmp eax, AUTO
    je .go
    neg eax
.dy:
    mov r10d, eax
.go:
    mov rsi, r12
    call tr_off
    add r9d, edx
    add r10d, ecx
    mov eax, r9d
    or eax, r10d
    jz .r
    mov rsi, r12
    mov edx, r9d
    mov ecx, r10d
    call shift_items
    mov rdi, rbx
    mov edx, r9d
    mov ecx, r10d
    call shift_boxes
.r:
    pop r12
    pop rbx
    ret

; layout_abs: dispone gli elementi in attesa (anche quelli che si aggiungono intanto: annidati)
%define A_CBX   [rsp]
%define A_CBY   [rsp + 4]
%define A_CBW   [rsp + 8]
%define A_CBH   [rsp + 12]
%define A_L     [rsp + 16]
%define A_R     [rsp + 20]
%define A_T     [rsp + 24]
%define A_B     [rsp + 28]
%define A_X0    [rsp + 32]
%define A_Y0    [rsp + 36]
%define A_W     [rsp + 40]
%define A_TAIL  [rsp + 48]
%define A_SAVE  rsp + 64        ; stato dell'impaginazione salvato (48 byte)
layout_abs:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 120
    xor r15d, r15d              ; indice
.next:
    cmp r15d, [abs_n]
    jae .done
    mov rbx, [abs_node + r15 * 8]
    mov r12, [rbx + N_STYLE]
    test dword [r12 + S_FLAGS], SF_CLIP0    ; nascosto ai soli occhi: non si disegna
    jnz .skip
    mov eax, [r12 + S_WIDTH]    ; 1x1 px (o 0): idem (sr-only, visually-hidden)
    cmp eax, 1
    jbe .skip
    mov eax, [r12 + S_HEIGHT]
    cmp eax, 1
    jbe .skip
    ; contenitore: l'antenato posizionato piu' vicino gia' impaginato, o la finestra
    xor eax, eax
    mov A_CBX, eax
    mov A_CBY, eax
    mov eax, [view_w]
    mov A_CBW, eax
    mov eax, [media_h]
    test eax, eax
    jnz .vh
    mov eax, 600
.vh:
    mov A_CBH, eax
    cmp dword [r12 + S_POS], POS_FIXED
    je .cbok
    mov rax, [rbx + N_PARENT]
.anc:
    test rax, rax
    jz .cbok
    cmp dword [rax + N_TYPE], NT_ELEMENT
    jne .up
    mov rcx, [rax + N_STYLE]
    test rcx, rcx
    jz .up
    cmp dword [rcx + S_POS], POS_STATIC
    je .up
    cmp dword [rax + N_W], 0
    jle .up
    mov ecx, [rax + N_X]
    mov A_CBX, ecx
    mov ecx, [rax + N_Y]
    mov A_CBY, ecx
    mov ecx, [rax + N_W]
    mov A_CBW, ecx
    mov ecx, [rax + N_H]
    mov A_CBH, ecx
    jmp .cbok
.up:
    mov rax, [rax + N_PARENT]
    jmp .anc
.cbok:
    mov eax, [r12 + S_LEFT]
    mov ecx, A_CBW
    call off_val
    mov A_L, eax
    mov eax, [r12 + S_RIGHT]
    mov ecx, A_CBW
    call off_val
    mov A_R, eax
    mov eax, [r12 + S_TOP]
    mov ecx, A_CBH
    call off_val
    mov A_T, eax
    mov eax, [r12 + S_BOTTOM]
    mov ecx, A_CBH
    call off_val
    mov A_B, eax
    mov rdi, r12
    mov ecx, A_CBW
    call pad_fix
    mov byte [r12 + S_PPFIX], 1
    ; larghezza disponibile
    mov r13d, A_CBW
    mov eax, [r12 + S_WIDTH]    ; percentuale: del contenitore intero
    cmp eax, AUTO
    je .wn
    test eax, eax
    js .wn
    test eax, PCT
    jnz .w3
.wn:
    mov eax, A_L
    cmp eax, AUTO
    je .w1
    sub r13d, eax
.w1:
    mov eax, A_R
    cmp eax, AUTO
    je .w2
    sub r13d, eax
.w2:
    cmp r13d, 8
    jge .w3
    mov r13d, 8
.w3:
    ; senza larghezza e con un lato libero: quanto chiede il contenuto (shrink-to-fit)
    cmp dword [r12 + S_WIDTH], AUTO
    jne .wset
    mov eax, A_L
    cmp eax, AUTO
    je .shrink
    mov eax, A_R
    cmp eax, AUTO
    jne .wset
.shrink:
    mov rdi, rbx
    call measure_block          ; eax = minimo, edx = massimo (margini compresi)
    cmp edx, r13d
    jge .wset
    cmp edx, 8
    jl .wset
    mov r13d, edx
.wset:
    mov A_W, r13d
    ; top e bottom dati, altezza no: e' quella che resta nel contenitore (inset: 0 e simili)
    cmp dword [r12 + S_HEIGHT], AUTO
    jne .hset
    mov eax, A_T
    cmp eax, AUTO
    je .hset
    mov ecx, A_B
    cmp ecx, AUTO
    je .hset
    mov edx, A_CBH
    sub edx, eax
    sub edx, ecx
    sub edx, [r12 + S_PT]       ; l'altezza dello stile e' quella del contenuto
    sub edx, [r12 + S_PB]
    sub edx, [r12 + S_BW]
    sub edx, [r12 + S_BW]
    jns .hpos
    xor edx, edx
.hpos:
    mov [r12 + S_HEIGHT], edx
.hset:
    ; x: da sinistra, da destra, o dove sarebbe stato
    mov eax, A_L
    cmp eax, AUTO
    je .x1
    add eax, A_CBX
    jmp .x3
.x1:
    mov eax, A_R
    cmp eax, AUTO
    je .x2
    mov ecx, A_CBX
    add ecx, A_CBW
    sub ecx, eax
    sub ecx, r13d
    mov eax, ecx
    jmp .x3
.x2:
    mov eax, [abs_sx + r15 * 4]
.x3:
    mov A_X0, eax
    mov eax, A_T
    cmp eax, AUTO
    je .y1
    add eax, A_CBY
    jmp .y2
.y1:
    mov eax, [abs_sy + r15 * 4]
    cmp dword A_B, AUTO
    je .y2
    mov eax, A_CBY              ; dal basso: prima si impagina, poi si sposta
.y2:
    mov A_Y0, eax
    ; stato dell'impaginazione: si salva, si dispone, si ripristina
    lea rdi, [A_SAVE]
    call lay_save
    mov rax, [items_tail]
    mov A_TAIL, rax
    mov eax, A_Y0
    mov [ly], eax
    xor eax, eax
    mov [lpend], eax
    mov [line_x], eax
    mov [line_h], eax
    mov [line_open], al
    mov [line_space], al
    mov [lalign], al
    mov [force_w], al
    mov [nowrap], al
    mov rax, [items_tail]
    mov [line_prev], rax
    mov eax, A_X0
    mov [lcx], eax
    mov eax, A_W
    mov [lcw], eax
    mov eax, A_CBH              ; height: 100% e' quella del contenitore
    mov [cb_h], eax
    mov rdi, rbx
    call atomic_info
    test eax, eax
    jz .block
    mov rdi, rbx                ; un'immagine o un campo: su una riga sua
    call flow_atomic
    call line_flush
    jmp .placed
.block:
    mov rdi, rbx
    call layout_block
.placed:
    cmp dword A_L, AUTO         ; right senza left: il bordo destro sta li', qualunque sia la larghezza
    jne .nor
    cmp dword A_R, AUTO
    je .nor
    mov eax, [rbx + N_X]
    add eax, [rbx + N_W]
    cmp byte [r12 + S_ATOM], 0  ; immagini e campi: il riquadro e' il loro primo elemento di disegno
    je .rb
    mov rcx, A_TAIL
    mov rdx, [items_head]
    test rcx, rcx
    jz .ri
    mov rdx, [rcx + I_NEXT]
.ri:
    test rdx, rdx
    jz .nor
    mov eax, [rdx + I_X]
    add eax, [rdx + I_W]
.rb:
    mov edx, A_CBX
    add edx, A_CBW
    sub edx, A_R
    sub edx, [r12 + S_MR]
    sub edx, eax
    jz .nor
    mov rsi, A_TAIL
    xor ecx, ecx
    push rdx
    call shift_items
    pop rdx
    mov rdi, rbx
    xor ecx, ecx
    call shift_boxes
.nor:
    cmp dword A_B, AUTO         ; bottom: si sposta perche' il fondo stia li'
    je .nob
    cmp dword A_T, AUTO
    jne .nob
    mov ecx, A_CBY
    add ecx, A_CBH
    sub ecx, A_B
    mov eax, [ly]
    add eax, [lpend]
    sub ecx, eax                ; dy = fondo voluto - fondo ottenuto
    mov rsi, A_TAIL
    xor edx, edx
    push rcx
    call shift_items
    pop rcx
    mov rdi, rbx
    xor edx, edx
    call shift_boxes
.nob:
    mov rsi, A_TAIL             ; transform: translate(...)
    call tr_off
    cmp dword [r12 + S_POS], POS_FIXED  ; un dialogo centrato piu' alto della finestra (dentro non si scorre)
    je .tall                    ; sporge sopra e sotto: comincia dalla cima, o l'inizio non si leggerebbe
    cmp word [r12 + S_TYC], -50
    jne .trok
.tall:
    mov r8d, [rbx + N_H]
    cmp r8d, [media_h]
    jle .trok
    mov eax, [rbx + N_Y]
    add eax, ecx
    jns .trok
    add eax, r8d
    cmp eax, [media_h]
    jle .trok
    mov ecx, [rbx + N_Y]
    neg ecx
.trok:
    mov eax, edx
    or eax, ecx
    jz .ymax
    mov rsi, A_TAIL
    push rdx
    push rcx
    call shift_items
    pop rcx
    pop rdx
    mov rdi, rbx
    call shift_boxes
.ymax:
    cmp dword [r12 + S_POS], POS_FIXED
    je .rest
    test dword [r12 + S_FLAGS], SF_VHIDDEN  ; menu nascosti: non allungano la pagina
    jnz .rest
    cmp byte [r12 + S_INVIS], 0
    jne .rest
    mov eax, [rbx + N_Y]
    add eax, [rbx + N_H]
    cmp eax, [abs_maxy]
    jle .rest
    mov [abs_maxy], eax
.rest:
    lea rdi, [A_SAVE]
    call lay_restore
.skip:
    inc r15d
    jmp .next
.done:
    add rsp, 120
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; lay_save / lay_restore: rdi = 48 byte
lay_save:
    mov eax, [ly]
    mov [rdi], eax
    mov eax, [lpend]
    mov [rdi + 4], eax
    mov eax, [lcx]
    mov [rdi + 8], eax
    mov eax, [lcw]
    mov [rdi + 12], eax
    mov eax, [line_x]
    mov [rdi + 16], eax
    mov eax, [line_h]
    mov [rdi + 20], eax
    mov rax, [line_prev]
    mov [rdi + 24], rax
    mov al, [line_open]
    mov [rdi + 32], al
    mov al, [line_space]
    mov [rdi + 33], al
    mov al, [lalign]
    mov [rdi + 34], al
    mov al, [force_w]
    mov [rdi + 35], al
    mov al, [nowrap]
    mov [rdi + 36], al
    ret
lay_restore:
    mov eax, [rdi]
    mov [ly], eax
    mov eax, [rdi + 4]
    mov [lpend], eax
    mov eax, [rdi + 8]
    mov [lcx], eax
    mov eax, [rdi + 12]
    mov [lcw], eax
    mov eax, [rdi + 16]
    mov [line_x], eax
    mov eax, [rdi + 20]
    mov [line_h], eax
    mov rax, [rdi + 24]
    mov [line_prev], rax
    mov al, [rdi + 32]
    mov [line_open], al
    mov al, [rdi + 33]
    mov [line_space], al
    mov al, [rdi + 34]
    mov [lalign], al
    mov al, [rdi + 35]
    mov [force_w], al
    mov al, [rdi + 36]
    mov [nowrap], al
    ret

; ============================================================================
;  Ordine di pittura (contesti di impilamento, z-index)
; ============================================================================
; Ogni elemento posizionato (relative, absolute, fixed, sticky) e' un livello; con z-index
; diverso da auto (e sempre se fixed/sticky) e' anche un contesto di impilamento. Dentro un
; contesto si dipinge: sfondo e cornice dell'elemento, i livelli figli con z < 0, il contenuto
; nel flusso, poi i livelli con z >= 0 per z crescente e a parita' nell'ordine del documento.
; Un livello senza z-index dipinge solo il suo contenuto: i suoi discendenti posizionati
; appartengono al contesto di sopra (e vengono dopo di lui, nell'ordine del documento).
; La lista di disegno, fatta nell'ordine dell'impaginazione, si riordina alla fine
; (stabile: dentro lo stesso livello l'ordine resta quello di prima).

; po_walk: rdi = radice, esi = 0 conta i livelli, 1 li riempie (S_LAYER/S_LCTX negli stili)
po_walk:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13d, esi
    mov dword [po_n], 1         ; il livello 0 e' la radice
    mov rbx, [r12 + N_FIRST]
    test rbx, rbx
    jz .done
.v:
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    jne .next
    mov r8, [rbx + N_STYLE]
    test r8, r8
    jz .next
    xor r9d, r9d                ; livello e contesto del genitore
    xor r10d, r10d
    xor r11d, r11d              ; dentro un fixed?
    cmp dword [r8 + S_POS], POS_FIXED
    sete r11b
    mov eax, [media_h]          ; un fixed piu' alto della finestra scorre con la pagina: i browser lo
    test eax, eax               ; lascerebbero fermo, ma la sua parte bassa si raggiunge scorrendo al suo
    jle .fx                     ; interno, che Girino non sa fare (dialogo dei cookie di YouTube)
    cmp [rbx + N_H], eax
    jle .fx
    xor r11d, r11d
.fx:
    mov rax, [rbx + N_PARENT]
    test rax, rax
    jz .p0
    cmp rax, r12
    je .p0
    cmp dword [rax + N_TYPE], NT_ELEMENT
    jne .p0
    mov rax, [rax + N_STYLE]
    test rax, rax
    jz .p0
    mov r9d, [rax + S_LAYER]
    mov r10d, [rax + S_LCTX]
    or r11d, [rax + S_LFIX]
.p0:
    mov [r8 + S_LFIX], r11d
    cmp dword [r8 + S_POS], POS_STATIC
    jne .pos
    mov [r8 + S_LAYER], r9d
    mov [r8 + S_LCTX], r10d
    jmp .kids
.pos:
    mov eax, [po_n]
    inc dword [po_n]
    test r13d, r13d
    jz .cnt
    mov rcx, [po_par]
    mov [rcx + rax * 4], r10d
    mov edx, [r8 + S_ZINDEX]
    mov r11d, 1                 ; contesto?
    cmp edx, AUTO
    jne .zs
    xor edx, edx
    cmp dword [r8 + S_POS], POS_FIXED   ; fixed e sticky: sempre
    jae .zs
    xor r11d, r11d
.zs:
    mov rcx, [po_z]
    mov [rcx + rax * 4], edx
    mov rcx, [po_ctx]
    mov [rcx + rax], r11b
    mov rcx, [po_node]
    mov [rcx + rax * 8], rbx
    mov [r8 + S_LAYER], eax
    test r11d, r11d
    jz .nc
    mov r10d, eax
.nc:
    mov [r8 + S_LCTX], r10d
    jmp .kids
.cnt:
    xor eax, eax
    mov [r8 + S_LAYER], eax
    mov [r8 + S_LCTX], eax
.kids:
    cmp byte [r8 + S_DISPLAY], D_NONE   ; i figli di un elemento nascosto non hanno stile
    je .next
    mov rax, [rbx + N_FIRST]
    test rax, rax
    jz .next
    mov rbx, rax
    jmp .v
.next:
    mov rax, [rbx + N_NEXT]
    test rax, rax
    jnz .sib
    mov rbx, [rbx + N_PARENT]
    test rbx, rbx
    jz .done
    cmp rbx, r12
    je .done
    jmp .next
.sib:
    mov rbx, rax
    jmp .v
.done:
    pop r13
    pop r12
    pop rbx
    ret

; po_rank: edi = contesto: assegna i ranghi al contesto e (ricorsivamente) ai suoi livelli
po_rank:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov ebx, edi
    xor r12d, r12d              ; quanti figli
    mov r8, [po_par]
    lea ecx, [rbx + 1]          ; i figli vengono dopo nell'ordine del documento
.c1:
    cmp ecx, [po_n]
    jae .c1e
    cmp [r8 + rcx * 4], ebx
    jne .c1n
    inc r12d
.c1n:
    inc ecx
    jmp .c1
.c1e:
    lea edi, [r12 * 4 + 4]
    call salloc
    mov r13, rax
    mov r8, [po_par]
    xor r14d, r14d
    lea ecx, [rbx + 1]
.c2:
    cmp ecx, [po_n]
    jae .c2e
    cmp [r8 + rcx * 4], ebx
    jne .c2n
    mov [r13 + r14 * 4], ecx
    inc r14d
.c2n:
    inc ecx
    jmp .c2
.c2e:
    mov r9, [po_z]              ; ordinamento per inserzione (stabile) secondo z
    mov esi, 1
.is:
    cmp esi, r12d
    jae .ise
    mov eax, [r13 + rsi * 4]
    mov r10d, [r9 + rax * 4]
    mov edx, esi
.isl:
    test edx, edx
    jz .isp
    mov ecx, [r13 + rdx * 4 - 4]
    cmp [r9 + rcx * 4], r10d
    jle .isp
    mov [r13 + rdx * 4], ecx
    dec edx
    jmp .isl
.isp:
    mov [r13 + rdx * 4], eax
    inc esi
    jmp .is
.ise:
    mov eax, [po_next]          ; sfondo del contesto
    inc dword [po_next]
    mov rcx, [po_rbg]
    mov [rcx + rbx * 4], eax
    xor r14d, r14d
    xor r15d, r15d              ; 1 = contenuto gia' messo
.em:
    cmp r14d, r12d
    jae .eme
    mov edi, [r13 + r14 * 4]
    test r15d, r15d
    jnz .emc
    mov rcx, [po_z]
    cmp dword [rcx + rdi * 4], 0
    jl .emc
    call .self
    mov edi, [r13 + r14 * 4]
.emc:
    mov rcx, [po_ctx]
    cmp byte [rcx + rdi], 0
    je .flat
    call po_rank
    jmp .emn
.flat:
    mov eax, [po_next]
    inc dword [po_next]
    mov rcx, [po_rbg]
    mov [rcx + rdi * 4], eax
    mov rcx, [po_rk]
    mov [rcx + rdi * 4], eax
.emn:
    inc r14d
    jmp .em
.eme:
    test r15d, r15d
    jnz .ret
    call .self
.ret:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.self:
    mov eax, [po_next]
    inc dword [po_next]
    mov rcx, [po_rk]
    mov [rcx + rbx * 4], eax
    mov r15d, 1
    ret

; paint_order: rdi = radice: riordina la lista di disegno
paint_order:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    xor esi, esi
    call po_walk                ; quanti livelli?
    mov r12d, [po_n]
    cmp r12d, 1
    jbe .ret                    ; nessun elemento posizionato: l'ordine e' gia' quello
    lea edi, [r12 * 4]
    call salloc
    mov [po_par], rax
    lea edi, [r12 * 4]
    call salloc
    mov [po_z], rax
    lea edi, [r12 + 8]
    call salloc
    mov [po_ctx], rax
    lea edi, [r12 * 8]
    call salloc
    mov [po_node], rax
    lea edi, [r12 * 4]
    call salloc
    mov [po_rbg], rax
    lea edi, [r12 * 4]
    call salloc
    mov [po_rk], rax
    mov rax, [po_par]           ; la radice
    mov dword [rax], -1
    mov rax, [po_z]
    mov dword [rax], 0
    mov rax, [po_ctx]
    mov byte [rax], 1
    mov rax, [po_node]
    mov qword [rax], 0
    mov rdi, rbx
    mov esi, 1
    call po_walk
    mov dword [po_next], 0
    xor edi, edi
    call po_rank
    mov r13d, [po_next]         ; ranghi: una lista (testa, coda) per rango
    lea edi, [r13 * 8]
    call salloc
    mov r14, rax
    lea edi, [r13 * 8]
    call salloc
    mov r15, rax
    mov rdi, r14
    mov ecx, r13d
    xor eax, eax
    rep stosq
    mov rbx, [items_head]
.it:
    test rbx, rbx
    jz .cat
    mov r8, [rbx + I_NODE]
    xor eax, eax                ; livello
    test r8, r8
    jz .lv
    mov r9, r8
    cmp dword [r9 + N_TYPE], NT_ELEMENT
    je .el
    mov r9, [r9 + N_PARENT]
    test r9, r9
    jz .lv
    cmp dword [r9 + N_TYPE], NT_ELEMENT
    jne .lv
.el:
    mov r9, [r9 + N_STYLE]
    test r9, r9
    jz .lv
    cmp dword [r9 + S_LFIX], 0
    je .nofix
    mov dword [rbx + I_FIX], 1
    mov ecx, [rbx + I_Y]
    mov [rbx + I_FY], ecx
.nofix:
    mov eax, [r9 + S_LAYER]
    cmp eax, r12d
    jb .lv
    xor eax, eax
.lv:
    mov rcx, [po_node]
    cmp [rcx + rax * 8], r8
    jne .cont
    mov rcx, [po_rbg]           ; sfondo, cornice, immagine dell'elemento stesso
    mov eax, [rcx + rax * 4]
    jmp .rk
.cont:
    mov rcx, [po_rk]
    mov eax, [rcx + rax * 4]
.rk:
    mov rdx, [rbx + I_NEXT]
    mov qword [rbx + I_NEXT], 0
    mov rcx, [r14 + rax * 8]
    test rcx, rcx
    jnz .app
    mov [r14 + rax * 8], rbx
    jmp .tl
.app:
    mov rcx, [r15 + rax * 8]
    mov [rcx + I_NEXT], rbx
.tl:
    mov [r15 + rax * 8], rbx
    mov rbx, rdx
    jmp .it
.cat:
    xor r8d, r8d                ; testa
    xor r9d, r9d                ; coda
    xor ecx, ecx
.cl:
    cmp ecx, r13d
    jae .cle
    mov rax, [r14 + rcx * 8]
    test rax, rax
    jz .cn
    test r9, r9
    jz .c0
    mov [r9 + I_NEXT], rax
    jmp .c1
.c0:
    mov r8, rax
.c1:
    mov r9, [r15 + rcx * 8]
.cn:
    inc ecx
    jmp .cl
.cle:
    mov [items_head], r8
    mov [items_tail], r9
.ret:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; clip_src: rdi = nodo, r12 = radice -> rax = stile dell'antenato il cui S_CC vale per lui (0 = nessuno):
; il genitore; per un absolute l'antenato posizionato (un overflow in mezzo non lo ritaglia); fixed nessuno
clip_src:
    mov rax, [rdi + N_PARENT]
    cmp dword [rdi + N_TYPE], NT_ELEMENT
    jne .up
    mov rcx, [rdi + N_STYLE]
    test rcx, rcx
    jz .up
    cmp dword [rcx + S_POS], POS_FIXED
    je .no
    cmp dword [rcx + S_POS], POS_ABSOLUTE
    jne .up
.abs:
    call .st
    jz .no
    cmp dword [rcx + S_POS], POS_STATIC
    jne .got
    mov rax, [rax + N_PARENT]
    jmp .abs
.up:
    call .st
    jz .no
.got:
    mov rax, rcx
    ret
.no:
    xor eax, eax
    ret
.st:                            ; rax = antenato -> rcx = suo stile, ZF se si e' arrivati in cima
    xor ecx, ecx
    test rax, rax
    jz .z
    cmp rax, r12
    je .z
    cmp dword [rax + N_TYPE], NT_ELEMENT
    jne .shadow
    mov rcx, [rax + N_STYLE]
.z:
    test rcx, rcx
    ret
.shadow:
    xor ecx, ecx
    test ecx, ecx
    ret

; clip_items: rdi = radice: gli elementi con overflow non visibile ritagliano i discendenti;
; S_CC0..S_CC3 = il ritaglio per i figli, poi ogni elemento della lista prende quello che vale per
; il suo nodo. html e body no (il loro overflow vale per la finestra).
clip_items:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rdi
    mov rbx, [r12 + N_FIRST]
    test rbx, rbx
    jz .items
.v:
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    jne .next
    mov r8, [rbx + N_STYLE]
    test r8, r8
    jz .next
    mov r9d, OVF_MIN
    mov r10d, OVF_MAX
    mov r13d, r9d
    mov r14d, r10d
    mov rdi, rbx
    call clip_src
    test rax, rax
    jz .p0
    mov r9d, [rax + S_CC0]
    mov r10d, [rax + S_CC1]
    mov r13d, [rax + S_CC2]
    mov r14d, [rax + S_CC3]
.p0:
    cmp byte [r8 + S_OVER], 0
    je .set
    cmp byte [r8 + S_DISPLAY], D_INLINE
    je .set
    mov eax, [rbx + N_TAG]
    cmp eax, T_HTML
    je .set
    cmp eax, T_BODY
    je .set
    cmp dword [rbx + N_H], 0
    jle .set
    mov eax, [rbx + N_Y]
    add eax, [r8 + S_BW]
    cmp eax, r9d
    cmovg r9d, eax
    mov eax, [rbx + N_Y]
    add eax, [rbx + N_H]
    sub eax, [r8 + S_BW]
    cmp eax, r10d
    cmovl r10d, eax
    test byte [r8 + S_OVER], 4
    jz .set
    cmp dword [rbx + N_W], 0
    jle .set
    mov eax, [rbx + N_X]
    add eax, [r8 + S_BW]
    cmp eax, r13d
    cmovg r13d, eax
    mov eax, [rbx + N_X]
    add eax, [rbx + N_W]
    sub eax, [r8 + S_BW]
    cmp eax, r14d
    cmovl r14d, eax
.set:
    mov [r8 + S_CC0], r9d
    mov [r8 + S_CC1], r10d
    mov [r8 + S_CC2], r13d
    mov [r8 + S_CC3], r14d
    cmp byte [r8 + S_DISPLAY], D_NONE
    je .next
    mov rax, [rbx + N_FIRST]
    test rax, rax
    jz .next
    mov rbx, rax
    jmp .v
.next:
    mov rax, [rbx + N_NEXT]
    test rax, rax
    jnz .sib
    mov rbx, [rbx + N_PARENT]
    test rbx, rbx
    jz .items
    cmp rbx, r12
    je .items
    jmp .next
.sib:
    mov rbx, rax
    jmp .v
.items:
    mov rbx, [items_head]
.it:
    test rbx, rbx
    jz .r
    mov rdi, [rbx + I_NODE]
    test rdi, rdi
    jz .in
    call clip_src
    test rax, rax
    jz .in
    mov ecx, [rax + S_CC0]
    mov [rbx + I_CY0], ecx
    mov ecx, [rax + S_CC1]
    mov [rbx + I_CY1], ecx
    mov ecx, [rax + S_CC2]
    mov [rbx + I_CX0], ecx
    mov ecx, [rax + S_CC3]
    mov [rbx + I_CX1], ecx
.in:
    mov rbx, [rbx + I_NEXT]
    jmp .it
.r:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; fix_items: rdi = lista di disegno, esi = scorrimento: gli elementi dentro un fixed restano fermi
; nella finestra (I_Y in coordinate della pagina, per il disegno e per i clic)
global fix_items
fix_items:
.l:
    test rdi, rdi
    jz .r
    cmp dword [rdi + I_FIX], 0
    je .n
    mov eax, [rdi + I_FY]
    add eax, esi
    mov ecx, eax
    sub ecx, [rdi + I_Y]        ; quanto si sposta: anche il ritaglio
    mov [rdi + I_Y], eax
    cmp dword [rdi + I_CY0], OVF_MIN
    je .c1
    add [rdi + I_CY0], ecx
.c1:
    cmp dword [rdi + I_CY1], OVF_MAX
    je .n
    add [rdi + I_CY1], ecx
.n:
    mov rdi, [rdi + I_NEXT]
    jmp .l
.r:
    ret

; item_boxes: la lista di disegno da' il riquadro agli elementi che non passano da layout_block (immagini,
; campi, elementi in riga); gli elementi di ::before/::after passano al loro elemento (clic)
item_boxes:
    push rbx
    push r12
    push r13
    xor r12d, r12d              ; elemento di disegno prima di questo
    mov rbx, [items_head]
.l:
    test rbx, rbx
    jz .d
    mov rdi, [rbx + I_NODE]
    test rdi, rdi
    jz .n
    cmp dword [rdi + N_TYPE], NT_TEXT
    jne .e
    mov rdi, [rdi + N_PARENT]
    test rdi, rdi
    jz .n
.e:
    cmp dword [rdi + N_TYPE], NT_ELEMENT
    jne .n
    mov rsi, [rdi + N_STYLE]
    test rsi, rsi
    jz .ps
    cmp byte [rsi + S_BOXED], 0
    jne .ps
    mov ecx, [rbx + I_X]
    mov edx, [rbx + I_Y]
    mov r8d, [rbx + I_W]
    mov r9d, [rbx + I_H]
    call box_union
.ps:
    test rsi, rsi               ; invisibile: il riquadro resta, l'elemento di disegno no
    jz .ps2
    test dword [rsi + S_FLAGS], SF_VHIDDEN
    jnz .drop
    cmp byte [rsi + S_INVIS], 0
    je .ps2
.drop:
    mov rax, [rbx + I_NEXT]
    test r12, r12
    jz .dh
    mov [r12 + I_NEXT], rax
    jmp .dt
.dh:
    mov [items_head], rax
.dt:
    test rax, rax
    jnz .dn
    mov [items_tail], r12
.dn:
    mov rbx, rax
    jmp .l
.ps2:
    test dword [rdi + N_NFLAGS], NF_PSEUDO
    jz .n
    mov rdi, [rdi + N_PARENT]
    mov [rbx + I_NODE], rdi
.n:
    mov r12, rbx
    mov rbx, [rbx + I_NEXT]
    jmp .l
.d:
    pop r13
    pop r12
    pop rbx
    ret

; box_union: rdi = nodo, ecx, edx, r8d, r9d = x, y, larghezza, altezza da aggiungere al suo riquadro
box_union:
    mov eax, [rdi + N_W]
    or eax, [rdi + N_H]
    jnz .u
    mov [rdi + N_X], ecx
    mov [rdi + N_Y], edx
    mov [rdi + N_W], r8d
    mov [rdi + N_H], r9d
    ret
.u:
    add r8d, ecx                ; bordi destro e basso
    add r9d, edx
    mov r10d, [rdi + N_X]
    mov r11d, [rdi + N_Y]
    mov eax, [rdi + N_W]
    add eax, r10d
    cmp r8d, eax
    cmovl r8d, eax
    mov eax, [rdi + N_H]
    add eax, r11d
    cmp r9d, eax
    cmovl r9d, eax
    cmp ecx, r10d
    cmovg ecx, r10d
    cmp edx, r11d
    cmovg edx, r11d
    mov [rdi + N_X], ecx
    mov [rdi + N_Y], edx
    sub r8d, ecx
    sub r9d, edx
    mov [rdi + N_W], r8d
    mov [rdi + N_H], r9d
    ret

; tree_boxes: rdi = nodo, esi, edx = angolo del genitore: un elemento senza un suo riquadro (in riga, tabelle)
; prende quello che contiene i figli nel flusso; se e' vuoto sta nell'angolo del genitore, con misure zero
tree_boxes:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r13d, esi
    mov r14d, edx
    xor r12d, r12d              ; stile, se l'elemento va completato
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    jne .k
    mov r12, [rbx + N_STYLE]
    test r12, r12
    jz .out
    cmp byte [r12 + S_DISPLAY], D_NONE
    je .out
    cmp byte [r12 + S_BOXED], 0
    je .k
    mov r13d, [rbx + N_X]
    mov r14d, [rbx + N_Y]
    xor r12d, r12d
.k:
    push qword [rbx + N_FIRST]
.l:
    mov rdi, [rsp]
    test rdi, rdi
    jz .kd
    cmp dword [rdi + N_TYPE], NT_ELEMENT
    jne .n
    mov esi, r13d
    mov edx, r14d
    call tree_boxes
    test r12, r12
    jz .n
    mov rsi, [rsp]
    mov rax, [rsi + N_STYLE]
    test rax, rax
    jz .n
    cmp dword [rax + S_POS], POS_ABSOLUTE
    je .n
    cmp dword [rax + S_POS], POS_FIXED
    je .n
    mov ecx, [rsi + N_X]
    mov edx, [rsi + N_Y]
    mov r8d, [rsi + N_W]
    mov r9d, [rsi + N_H]
    mov eax, r8d
    or eax, r9d
    jz .n
    mov rdi, rbx
    call box_union
.n:
    mov rax, [rsp]
    mov rax, [rax + N_NEXT]
    mov [rsp], rax
    jmp .l
.kd:
    add rsp, 8
    test r12, r12
    jz .out
    mov eax, [rbx + N_W]
    or eax, [rbx + N_H]
    jnz .out
    mov [rbx + N_X], r13d
    mov [rbx + N_Y], r14d
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; page_layout: rdi = documento, esi = larghezza -> rax = lista di disegno
; (page_h = altezza della pagina, page_bg = colore di fondo)
page_layout:
    push rbx
    push r12
    mov rbx, rdi
    mov r12d, esi
    call scratch_reset
    mov dword [an_top], 0       ; gli avi dell'ultima volta (selfast.inc)
    inc dword [css_gen]         ; gli stili vecchi non valgono piu' (getComputedStyle)
    mov [view_w], r12d
    mov rdi, rbx
    xor esi, esi
    call style_tree
    xor eax, eax
    mov [ly], eax
    mov [lpend], eax
    mov [lcx], eax
    mov [line_x], eax
    mov [line_h], eax
    mov [line_prev], rax
    mov [items_head], rax
    mov [items_tail], rax
    mov [line_open], al
    mov [line_space], al
    mov [lalign], al
    mov [force_w], al
    mov [nowrap], al
    mov [lcw], r12d
    mov [abs_n], eax
    mov [abs_maxy], eax
    mov ecx, [media_h]          ; il blocco iniziale e' alto quanto la finestra
    test ecx, ecx
    jg .cbh
    mov ecx, AUTO
.cbh:
    mov [cb_h], ecx
    mov dword [page_bg], 0xFFFFFF
    mov rdi, rbx
    call flow_children
    call line_flush
    mov eax, [ly]
    add eax, [lpend]
    mov [page_h], eax
    call layout_abs             ; poi gli elementi absolute/fixed, sopra il resto
    mov eax, [abs_maxy]
    cmp eax, [page_h]
    jle .ph
    mov [page_h], eax
.ph:
    mov rdi, rbx
    call clip_items             ; ritaglio di overflow (prima: paint_order salva I_FY)
    mov rdi, rbx
    call paint_order            ; ordine di pittura: livelli e z-index
    call item_boxes             ; riquadri di immagini, campi e testo in riga
    mov rdi, rbx
    xor esi, esi
    xor edx, edx
    call tree_boxes
    call pe_remove
    mov rax, [items_head]
    pop r12
    pop rbx
    ret
