; =============================================================================
;  Girino - svg.asm: SVG in linea (<svg> nella pagina) disegnato in pixel ARGB
;
;  svg_render(nodo <svg>, larghezza, altezza) -> pixel con alfa (trasparente dove non c'e' nulla),
;  che l'impaginazione mostra come un'immagine. Si disegnano le forme piene: <path> (tutti i comandi,
;  anche archi e curve, appiattite in segmenti), <rect> (anche rx), <circle>, <ellipse>, <polygon>,
;  <polyline>, dentro <g>/<svg> annidati con transform (translate, scale, rotate, matrix).
;  Colore: proprieta' CSS fill (ereditata, currentColor) o attributo fill; regola nonzero
;  (fill-rule="evenodd" se chiesto). Antialiasing: 4 sottorighe per pixel, copertura orizzontale esatta.
;  Contorni (stroke, stroke-width, giunzioni e estremi tondi), <line>, opacity / fill-opacity /
;  stroke-opacity; fill e stroke si ereditano dagli attributi dei genitori come dal CSS.
;  Non gestiti: gradienti (si usa il colore ereditato), <use>, <text>, clip e maschere.
; =============================================================================
bits 64
default rel
%include "g.inc"

extern salloc, get_attr, css_color, img_alloc, node_new, html_parse

ED_MAX      equ 16384           ; spigoli per forma
XS_MAX      equ 2048            ; incroci per sottoriga
W_MAX       equ 4096

section .bss
ctm:        resq 6              ; trasformazione attuale: a b c d e f (X = a x + c y + e, Y = b x + d y + f)
edges:      resq ED_MAX * 4     ; x0 y0 x1 y1 (pixel)
ed_n:       resd 1
xs:         resq XS_MAX         ; incroci di una sottoriga
xd:         resd XS_MAX         ; e il loro verso (+1 / -1)
cov:        resq W_MAX          ; copertura della riga (0..1)
px_:        resq 1              ; punto corrente (unita' dell'SVG)
py_:        resq 1
sx_:        resq 1              ; inizio del sottopercorso
sy_:        resq 1
qx_:        resq 1              ; ultimo punto di controllo (S, T)
qy_:        resq 1
nums:       resq 8              ; numeri letti per un comando
tmpd:       resq 16
sv_buf:     resq 1              ; pixel di uscita
sv_w:       resd 1
sv_h:       resd 1
sv_evenodd: resd 1
sub_open:   resd 1              ; 1 = c'e' un sottopercorso da chiudere
mask_deep:  resd 1
no_style:   resb S_SIZEOF          ; stile vuoto (nessun *SET)
use_depth:  resd 1
root_vw:    resq 1
root_vh:    resq 1
sv_keep:    resd 1              ; 1 = pixel da tenere (img_alloc), non nell'arena di lavoro
SK_MAX      equ 8192
sk:         resq SK_MAX * 4     ; segmenti per il contorno (anche orizzontali), pixel
sk_n:       resd 1
sk_skip:    resd 1              ; 1 = la chiusura implicita non si contorna
; stato della pittura (ereditato lungo l'albero dell'SVG)
st_fill:    resd 1              ; colore CSS o NOCOLOR
st_stroke:  resd 1
st_fcur:    resb 1              ; currentColor
st_scur:    resb 1
st_eo:      resb 1              ; evenodd
            resb 1
st_sw:      resq 1              ; stroke-width (unita' dell'SVG)
st_fop:     resq 1              ; opacita' (fill-opacity x opacity)
st_sop:     resq 1
st_color:   resd 1              ; il colore per currentColor (dentro un <use>: quello del <use>)
            resd 1
ST_SIZE     equ 48

section .rodata
align 16
d_zero:     dq 0.0
d_one:      dq 1.0
d_half:     dq 0.5
d_quart:    dq 0.25
d_ten:      dq 10.0
d_tenth:    dq 0.1
d_255:      dq 255.0
d_pi:       dq 3.141592653589793
d_2pi:      dq 6.283185307179586
d_deg:      dq 0.017453292519943295
d_six:      dq 6.0
d_kappa:    dq 0.5522847498
d_100:      dq 100.0
d_16:       dq 16.0
disc_t:     dq 1.0, 0.8660254037844387, 0.5000000000000001, 6.123233995736766e-17, -0.4999999999999998, -0.8660254037844387, -1.0, -0.8660254037844388, -0.5000000000000004, -1.8369701987210297e-16, 0.5000000000000001, 0.8660254037844384
            dq -0.0, -0.49999999999999994, -0.8660254037844386, -1.0, -0.8660254037844387, -0.49999999999999994, -1.2246467991473532e-16, 0.4999999999999997, 0.8660254037844384, 1.0, 0.8660254037844386, 0.5000000000000004
align 16
d_abs:      dq 0x7FFFFFFFFFFFFFFF, 0
a_viewbox:  db "viewbox", 0
a_d:        db "d", 0
a_fill:     db "fill", 0
a_frule:    db "fill-rule", 0
a_transform: db "transform", 0
a_x:        db "x", 0
a_y:        db "y", 0
a_w:        db "width", 0
a_h:        db "height", 0
a_rx:       db "rx", 0
a_ry:       db "ry", 0
a_cx:       db "cx", 0
a_cy:       db "cy", 0
a_r:        db "r", 0
a_points:   db "points", 0
a_stroke:   db "stroke", 0
a_sw:       db "stroke-width", 0
a_op:       db "opacity", 0
a_fop:      db "fill-opacity", 0
a_sop:      db "stroke-opacity", 0
a_x1:       db "x1", 0
a_href:     db "href", 0
a_stopc:    db "stop-color", 0
a_style:    db "style", 0
a_display:  db "display", 0
a_mask:     db "mask", 0
k_fill:     db "fill", 0
k_stroke:   db "stroke", 0
a_xhref:    db "xlink:href", 0
a_y1:       db "y1", 0
a_x2:       db "x2", 0
a_y2:       db "y2", 0
d_tiny:     dq 1.0e-9
d_256:      dq 256.0
k_none:     db "none"
k_curr:     db "currentcolor"
k_evenodd:  db "evenodd"

section .text
; tag: confronta il nome dell'elemento rbx con la stringa C %1 -> ZF=1 se uguale
%macro TAGIS 1
    lea rdi, [%%s]
    call tag_is
    jmp %%e
%%s: db %1, 0
%%e:
    test eax, eax
%endmacro

global svg_render, svg_size, svg_decode

; ---------------------------------------------------------------------------
; svg_render: rdi = nodo <svg>, esi = larghezza, edx = altezza -> rax = pixel ARGB (0 = niente)
svg_render:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov [sv_w], esi
    mov [sv_h], edx
    xor eax, eax
    test esi, esi
    jle .out
    test edx, edx
    jle .out
    cmp esi, W_MAX
    jg .none
    cmp edx, W_MAX
    jg .none
    mov edi, esi
    imul edi, edx
    cmp edi, 4 * 1024 * 1024    ; l'arena di lavoro non e' infinita
    ja .none
    shl rdi, 2
    cmp dword [sv_keep], 0
    jne .keep
    call salloc                 ; la memoria temporanea arriva a zero: tutto trasparente
    jmp .got
.keep:
    call img_alloc
    test rax, rax
    jz .none
.got:
    mov [sv_buf], rax
    ; viewBox: unita' -> pixel (preserveAspectRatio xMidYMid meet)
    cvtsi2sd xmm0, dword [sv_w]
    cvtsi2sd xmm1, dword [sv_h]
    movsd [tmpd + 64], xmm0     ; larghezza in px
    movsd [tmpd + 72], xmm1
    xorpd xmm2, xmm2
    movsd [nums], xmm2          ; vx
    movsd [nums + 8], xmm2      ; vy
    movsd [nums + 16], xmm0     ; vw
    movsd [nums + 24], xmm1     ; vh
    mov rdi, rbx
    lea rsi, [a_viewbox]
    call get_attr
    test rax, rax
    jz .vbdone
    mov rsi, rax
    lea r13, [rax + rdx]
    xor r12d, r12d
.vb:
    mov rdx, r13
    call svg_num
    jc .vbdone
    movsd [tmpd + r12 * 8], xmm0
    inc r12d
    cmp r12d, 4
    jb .vb
    movsd xmm0, [tmpd + 16]
    ucomisd xmm0, [d_zero]
    jbe .vbdone
    movsd xmm0, [tmpd + 24]
    ucomisd xmm0, [d_zero]
    jbe .vbdone
    movsd xmm0, [tmpd]
    movsd [nums], xmm0
    movsd xmm0, [tmpd + 8]
    movsd [nums + 8], xmm0
    movsd xmm0, [tmpd + 16]
    movsd [nums + 16], xmm0
    movsd xmm0, [tmpd + 24]
    movsd [nums + 24], xmm0
.vbdone:
    movsd xmm0, [nums + 16]
    movsd [root_vw], xmm0
    movsd xmm0, [nums + 24]
    movsd [root_vh], xmm0
    movsd xmm0, [tmpd + 64]
    divsd xmm0, [nums + 16]     ; sx
    movsd xmm1, [tmpd + 72]
    divsd xmm1, [nums + 24]     ; sy
    minsd xmm0, xmm1            ; s
    movsd [ctm], xmm0
    movsd [ctm + 24], xmm0
    xorpd xmm2, xmm2
    movsd [ctm + 8], xmm2
    movsd [ctm + 16], xmm2
    movsd xmm1, [nums + 16]     ; e = (W - vw s) / 2 - vx s
    mulsd xmm1, xmm0
    movsd xmm2, [tmpd + 64]
    subsd xmm2, xmm1
    mulsd xmm2, [d_half]
    movsd xmm1, [nums]
    mulsd xmm1, xmm0
    subsd xmm2, xmm1
    movsd [ctm + 32], xmm2
    movsd xmm1, [nums + 24]     ; f
    mulsd xmm1, xmm0
    movsd xmm2, [tmpd + 72]
    subsd xmm2, xmm1
    mulsd xmm2, [d_half]
    movsd xmm1, [nums + 8]
    mulsd xmm1, xmm0
    subsd xmm2, xmm1
    movsd [ctm + 40], xmm2
    mov rax, [rbx + N_STYLE]     ; stato iniziale: il CSS dell'<svg> (ereditato dall'HTML)
    test rax, rax
    jnz .css
    mov dword [st_fill], 0      ; SVG come immagine: senza CSS, fill nero
    mov dword [st_stroke], NOCOLOR
    mov word [st_fcur], 0
    mov byte [st_eo], 0
    movsd xmm0, [d_one]
    movsd [st_sw], xmm0
    movsd [st_fop], xmm0
    movsd [st_sop], xmm0
    mov dword [st_color], 0
    jmp .sw0
.css:
    mov ecx, [rax + S_COLOR]
    mov [st_color], ecx
    mov ecx, [rax + S_FILL]
    mov [st_fill], ecx
    mov ecx, [rax + S_STROKE]
    mov [st_stroke], ecx
    mov cl, [rax + S_FILLCUR]
    mov [st_fcur], cl
    mov cl, [rax + S_STROKECUR]
    mov [st_scur], cl
    mov byte [st_eo], 0
    movsd xmm0, [d_one]
    movsd [st_sw], xmm0
    movsd [st_fop], xmm0
    movsd [st_sop], xmm0
    mov rsi, [rax + S_SWP]
    test rsi, rsi
    jz .sw0
    mov edx, [rax + S_SWL]
    add rdx, rsi
    call svg_num
    jc .sw0
    movsd [st_sw], xmm0
.sw0:
    mov rdi, rbx
    call paint_update
    mov rdi, rbx
    call svg_kids
    mov rax, [sv_buf]
    jmp .out
.none:
    xor eax, eax
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; svg_size: rdi = <svg>, esi = larghezza disponibile -> eax = larghezza, edx = altezza (px, >= 1)
; da width/height (px, em, % della larghezza) e dal rapporto del viewBox; senza nulla 300 x 150
svg_size:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 48
    mov rbx, rdi
    mov r14d, esi
    cmp r14d, 16
    jge .lw
    mov r14d, 300
.lw:
    xorpd xmm0, xmm0
    movsd [rsp], xmm0           ; vw
    movsd [rsp + 8], xmm0       ; vh
    mov rdi, rbx
    lea rsi, [a_viewbox]
    call get_attr
    test rax, rax
    jz .nv
    mov rsi, rax
    lea r12, [rax + rdx]
    mov rdx, r12
    call svg_num
    jc .nv
    mov rdx, r12
    call svg_num
    jc .nv
    mov rdx, r12
    call svg_num
    jc .nv
    movsd [rsp + 16], xmm0
    mov rdx, r12
    call svg_num
    jc .nv
    xorpd xmm1, xmm1
    ucomisd xmm0, xmm1
    jbe .nv
    movsd xmm2, [rsp + 16]
    ucomisd xmm2, xmm1
    jbe .nv
    movsd [rsp], xmm2
    movsd [rsp + 8], xmm0
.nv:
    lea rsi, [a_w]
    mov edx, 1
    call .len
    mov r12d, eax
    lea rsi, [a_h]
    xor edx, edx
    call .len
    mov r13d, eax
    xorpd xmm3, xmm3
    test r12d, r12d
    jz .now
    test r13d, r13d
    jnz .done
    ; solo la larghezza
    mov r13d, r12d
    movsd xmm0, [rsp]
    ucomisd xmm0, xmm3
    jbe .done
    cvtsi2sd xmm1, r12d
    mulsd xmm1, [rsp + 8]
    divsd xmm1, xmm0
    cvtsd2si r13d, xmm1
    jmp .done
.now:
    test r13d, r13d
    jz .none
    mov r12d, r13d
    movsd xmm0, [rsp + 8]
    ucomisd xmm0, xmm3
    jbe .done
    cvtsi2sd xmm1, r13d
    mulsd xmm1, [rsp]
    divsd xmm1, xmm0
    cvtsd2si r12d, xmm1
    jmp .done
.none:
    mov r12d, 300
    mov r13d, 150
    movsd xmm0, [rsp]
    ucomisd xmm0, xmm3
    jbe .done
    mov r12d, r14d              ; col viewBox: tutta la riga, altezza in proporzione
    cvtsi2sd xmm1, r12d
    mulsd xmm1, [rsp + 8]
    divsd xmm1, xmm0
    cvtsd2si r13d, xmm1
.done:
    cmp r12d, 1
    jge .d1
    mov r12d, 1
.d1:
    cmp r13d, 1
    jge .d2
    mov r13d, 1
.d2:
    mov eax, r12d
    mov edx, r13d
    add rsp, 48
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
; .len: rsi = attributo, edx = 1 se ammette % -> eax = px (0 = non c'e' o non si capisce)
.len:
    push rdx
    mov rdi, rbx
    call get_attr
    pop rcx
    test rax, rax
    jz .l0
    mov rsi, rax
    lea r8, [rax + rdx]
    push rcx
    push r8
    mov rdx, r8
    call svg_num
    pop r8
    pop rcx
    jc .l0
    cmp rsi, r8
    jae .lpx
    movzx eax, byte [rsi]
    or eax, 0x20
    cmp eax, 'p'
    je .lpx
    cmp eax, 'e'
    je .lem
    cmp byte [rsi], '%'
    jne .l0
    test ecx, ecx
    jz .l0
    cvtsi2sd xmm1, r14d
    mulsd xmm0, xmm1
    divsd xmm0, [d_100]
    jmp .lpx
.lem:
    mulsd xmm0, [d_16]
.lpx:
    addsd xmm0, [d_half]
    cvttsd2si eax, xmm0
    test eax, eax
    jns .lr
.l0:
    xor eax, eax
.lr:
    ret

; svg_decode: rdi = testo di un file SVG (modificabile), rsi = byte -> rax = pixel (img_alloc), edx, ecx
svg_decode:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    mov edi, NT_DOCUMENT
    xor esi, esi
    call node_new
    mov rbx, rax
    mov rdi, rax
    mov rsi, r12
    mov rdx, r13
    call html_parse
    mov rdi, rbx                ; il primo <svg>
    call find_svg
    test rax, rax
    jz .no
    mov rbx, rax
    mov rdi, rax
    mov esi, 300
    call svg_size
    mov r12d, eax
    mov r13d, edx
.fit:                           ; non oltre 2048 per lato
    cmp r12d, 2048
    ja .half
    cmp r13d, 2048
    jbe .ok
.half:
    shr r12d, 1
    shr r13d, 1
    jmp .fit
.ok:
    test r12d, r12d
    jz .no
    test r13d, r13d
    jz .no
    mov dword [sv_keep], 1
    mov rdi, rbx
    mov esi, r12d
    mov edx, r13d
    call svg_render
    mov dword [sv_keep], 0
    test rax, rax
    jz .no
    mov edx, r12d
    mov ecx, r13d
    jmp .r
.no:
    xor eax, eax
.r:
    pop r13
    pop r12
    pop rbx
    ret

; find_svg: rdi = nodo -> rax = primo <svg> dentro (o lui stesso), 0 se non c'e'
find_svg:
    cmp dword [rdi + N_TYPE], NT_ELEMENT
    jne .kids
    cmp dword [rdi + N_TAG], T_SVG
    jne .kids
    mov rax, rdi
    ret
.kids:
    push rbx
    mov rbx, [rdi + N_FIRST]
.l:
    test rbx, rbx
    jz .none
    mov rdi, rbx
    call find_svg
    test rax, rax
    jnz .r
    mov rbx, [rbx + N_NEXT]
    jmp .l
.none:
    xor eax, eax
.r:
    pop rbx
    ret

; svg_use: rdi = <use href="#id">: l'elemento con quell'id nel documento, spostato di x, y;
; un <symbol> col viewBox si adatta a width/height del <use> (o al viewBox dell'<svg>)
svg_use:
    push rbx
    push r12
    push r13
    sub rsp, 48
    mov rbx, rdi
    cmp dword [use_depth], 8
    jae .r
    lea rsi, [a_href]
    call get_attr
    test rax, rax
    jnz .h
    mov rdi, rbx
    lea rsi, [a_xhref]
    call get_attr
    test rax, rax
    jz .r
.h:
    cmp rdx, 2
    jb .r
    cmp byte [rax], '#'
    jne .r
    lea r12, [rax + 1]
    lea r13, [rdx - 1]
    mov rdi, rbx                ; la radice del documento
.up:
    mov rax, [rdi + N_PARENT]
    test rax, rax
    jz .top
    mov rdi, rax
    jmp .up
.top:
    mov rsi, r12
    mov rdx, r13
    call svg_find_id
    test rax, rax
    jz .r
    mov r12, rax
    ; spostamento x, y
    mov rdi, rbx
    lea rsi, [a_x]
    call attr_dbl
    movsd [rsp], xmm0
    mov rdi, rbx
    lea rsi, [a_y]
    call attr_dbl
    movsd xmm1, [d_one]
    movsd [tmpd], xmm1
    xorpd xmm2, xmm2
    movsd [tmpd + 8], xmm2
    movsd [tmpd + 16], xmm2
    movsd [tmpd + 24], xmm1
    movsd xmm1, [rsp]
    movsd [tmpd + 32], xmm1
    movsd [tmpd + 40], xmm0
    call mul_ctm
    inc dword [use_depth]
    mov r13, rbx
    mov rbx, r12
    TAGIS "symbol"
    mov rbx, r13                ; (mov non tocca i flag)
    jz .sym
    mov rdi, r12
    call svg_el
    jmp .done
.sym:
    ; misura dello spazio: width/height del <use>, altrimenti il viewBox della radice, altrimenti i pixel
    mov rdi, rbx
    lea rsi, [a_w]
    call attr_dbl
    movsd [rsp + 16], xmm0
    mov rdi, rbx
    lea rsi, [a_h]
    call attr_dbl
    movsd [rsp + 24], xmm0
    xorpd xmm1, xmm1
    ucomisd xmm0, xmm1
    jbe .vp
    movsd xmm0, [rsp + 16]
    ucomisd xmm0, xmm1
    ja .vpok
.vp:
    movsd xmm0, [root_vw]       ; il viewBox della radice
    movsd [rsp + 16], xmm0
    movsd xmm0, [root_vh]
    movsd [rsp + 24], xmm0
.vpok:
    mov rdi, r12                ; viewBox del simbolo
    lea rsi, [a_viewbox]
    call get_attr
    test rax, rax
    jz .draw
    mov rsi, rax
    lea r13, [rax + rdx]
    mov rdx, r13
    call svg_num
    jc .draw
    movsd [rsp + 32], xmm0
    mov rdx, r13
    call svg_num
    jc .draw
    movsd [rsp + 40], xmm0
    mov rdx, r13
    call svg_num
    jc .draw
    movsd [rsp], xmm0
    mov rdx, r13
    call svg_num
    jc .draw
    movsd [rsp + 8], xmm0
    xorpd xmm1, xmm1
    ucomisd xmm0, xmm1
    jbe .draw
    movsd xmm2, [rsp]
    ucomisd xmm2, xmm1
    jbe .draw
    movsd xmm2, [rsp + 16]      ; s = min(W / vw, H / vh)
    divsd xmm2, [rsp]
    movsd xmm3, [rsp + 24]
    divsd xmm3, [rsp + 8]
    minsd xmm2, xmm3
    movsd [tmpd], xmm2
    movsd [tmpd + 24], xmm2
    xorpd xmm1, xmm1
    movsd [tmpd + 8], xmm1
    movsd [tmpd + 16], xmm1
    movsd xmm0, [rsp + 32]      ; -vx s, -vy s
    mulsd xmm0, xmm2
    subsd xmm1, xmm0
    movsd [tmpd + 32], xmm1
    xorpd xmm1, xmm1
    movsd xmm0, [rsp + 40]
    mulsd xmm0, xmm2
    subsd xmm1, xmm0
    movsd [tmpd + 40], xmm1
    call mul_ctm
.draw:
    mov rdi, r12
    call paint_update
    mov rdi, r12
    call svg_kids
.done:
    dec dword [use_depth]
.r:
    add rsp, 48
    pop r13
    pop r12
    pop rbx
    ret

; svg_find_id: rdi = nodo, rsi = id, rdx = lunghezza -> rax = elemento (0 = nessuno)
svg_find_id:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    jne .k
    cmp [rbx + N_IDLEN], r13
    jne .k
    mov rdi, [rbx + N_ID]
    test rdi, rdi
    jz .k
    xor ecx, ecx
.c:
    cmp rcx, r13
    jae .found
    mov al, [rdi + rcx]
    cmp al, [r12 + rcx]
    jne .k
    inc rcx
    jmp .c
.found:
    mov rax, rbx
    jmp .out
.k:
    mov rbx, [rbx + N_FIRST]
.l:
    test rbx, rbx
    jz .none
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call svg_find_id
    test rax, rax
    jnz .out
    mov rbx, [rbx + N_NEXT]
    jmp .l
.none:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; svg_kids: rdi = elemento: disegna i figli (con la sua trasformazione)
svg_kids:
    push rbx
    mov rbx, [rdi + N_FIRST]
.l:
    test rbx, rbx
    jz .out
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    jne .n
    mov rdi, rbx
    call svg_el
.n:
    mov rbx, [rbx + N_NEXT]
    jmp .l
.out:
    pop rbx
    ret


; tag_is: rbx = elemento, rdi = nome (C) -> eax = 0 se e' quello (per jz), 1 se no
tag_is:
    mov rsi, [rbx + N_TEXT]
    mov rcx, [rbx + N_TLEN]
.l:
    test rcx, rcx
    jz .end
    mov al, [rsi]
    or al, 0x20
    cmp al, [rdi]
    jne .no
    inc rsi
    inc rdi
    dec rcx
    jmp .l
.end:
    cmp byte [rdi], 0
    jne .no
    xor eax, eax
    ret
.no:
    mov eax, 1
    ret

; mask_empty: rbx = elemento -> CF = 1 se ha mask="url(#id)" e la maschera non contiene niente di visibile
; (le animazioni Lottie ferme). Le maschere vere non si applicano: l'elemento si disegna intero.
mask_empty:
    mov rdi, rbx
    lea rsi, [a_mask]
    call get_attr
    test rax, rax
    jz .no
    cmp rdx, 7                  ; url(#x)
    jb .no
    cmp dword [rax], 'url('
    jne .no
    cmp byte [rax + 4], '#'
    jne .no
    lea rsi, [rax + 5]
    sub rdx, 6
    call id_from
    test rax, rax
    jz .no
    mov dword [mask_deep], 0
    mov rdi, rax
    call mask_vis
    test eax, eax
    jnz .no
    stc
    ret
.no:
    clc
    ret

; id_from: rbx = elemento, rsi, rdx = id -> rax = nodo del documento con quell'id (0 = nessuno)
id_from:
    mov rdi, rbx
.up:
    mov rax, [rdi + N_PARENT]
    test rax, rax
    jz svg_find_id
    mov rdi, rax
    jmp .up

; mask_vis: rdi = elemento -> eax = 1 se lui o un discendente si disegna (segue <use>)
mask_vis:
    push rbx
    mov rbx, rdi
    inc dword [mask_deep]
    cmp dword [mask_deep], 500  ; giri di <use>: si considera visibile
    ja .yes
    mov rdi, rbx                ; solo style=: <mask> e <defs> sono nascosti di loro
    lea rsi, [a_style]
    call get_attr
    test rax, rax
    jz .use
    cmp rdx, 12
    jb .use
    mov rcx, 'display:'
    cmp [rax], rcx
    jne .use
    lea rdx, [rax + 8]
    cmp byte [rdx], ' '
    jne .v
    inc rdx
.v:
    cmp dword [rdx], 'none'
    je .no
.use:
    TAGIS "use"
    jnz .kids
    mov rdi, rbx
    lea rsi, [a_href]
    call get_attr
    test rax, rax
    jnz .h
    mov rdi, rbx
    lea rsi, [a_xhref]
    call get_attr
    test rax, rax
    jz .no
.h:
    cmp rdx, 2
    jb .no
    lea rsi, [rax + 1]
    dec rdx
    call id_from
    test rax, rax
    jz .no
    mov rdi, rax
    call mask_vis
    jmp .r
.kids:
    mov rbx, [rbx + N_FIRST]
    test rbx, rbx
    jz .yes                     ; una forma
.l:
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    jne .n
    mov rdi, rbx
    call mask_vis
    test eax, eax
    jnz .r
.n:
    mov rbx, [rbx + N_NEXT]
    test rbx, rbx
    jnz .l
.no:
    xor eax, eax
    jmp .r
.yes:
    mov eax, 1
.r:
    pop rbx
    ret

; svg_el: rdi = elemento dell'SVG
svg_el:
    push rbx
    sub rsp, 48 + ST_SIZE
    mov rbx, rdi
    mov rax, [rbx + N_STYLE]
    test rax, rax               ; senza stile (SVG come immagine): si disegna
    jz .vis
    cmp byte [rax + S_DISPLAY], D_NONE
    je .r
.vis:
    movdqu xmm0, [ctm]          ; si salva la trasformazione del genitore
    movdqu [rsp], xmm0
    movdqu xmm0, [ctm + 16]
    movdqu [rsp + 16], xmm0
    movdqu xmm0, [ctm + 32]
    movdqu [rsp + 32], xmm0
    lea rsi, [st_fill]          ; e lo stato della pittura
    lea rdi, [rsp + 48]
    mov ecx, ST_SIZE
    rep movsb
    mov rdi, rbx
    call paint_update
    jc .restore                 ; style="display:none"
    call mask_empty
    jc .restore                 ; maschera senza niente di visibile: nasconde tutto
    call svg_transform
    TAGIS "g"
    jz .group
    TAGIS "svg"
    jz .group
    TAGIS "a"
    jz .group
    TAGIS "switch"
    jz .group
    TAGIS "use"
    jz .use
    mov dword [ed_n], 0
    mov dword [sk_n], 0
    mov dword [sub_open], 0
    mov dword [sk_skip], 0
    TAGIS "path"
    jz .path
    TAGIS "line"
    jz .line
    TAGIS "rect"
    jz .rect
    TAGIS "circle"
    jz .circle
    TAGIS "ellipse"
    jz .circle
    TAGIS "polygon"
    jz .poly
    TAGIS "polyline"
    jz .poly
    jmp .restore                ; defs, clipPath, mask, gradienti, use, text...: niente
.group:
    mov rdi, rbx
    call svg_kids
    jmp .restore
.use:
    mov rdi, rbx
    call svg_use
    jmp .restore
.path:
    mov rdi, rbx
    call shape_path
    mov dword [sk_skip], 1      ; la chiusura implicita non e' un lato
    jmp .fill
.line:
    mov rdi, rbx
    call shape_line
    jmp .stroke
.rect:
    mov rdi, rbx
    call shape_rect
    jmp .fill
.circle:
    mov rdi, rbx
    call shape_circle
    jmp .fill
.poly:
    mov rdi, rbx
    call shape_poly
    TAGIS "polyline"
    jnz .fill
    mov dword [sk_skip], 1
.fill:
    call close_sub
    mov dword [sk_skip], 0
    cmp dword [ed_n], 0
    je .stroke
    mov rdi, rbx
    call fill_color
    cmp eax, NOCOLOR
    je .stroke
    mov edi, eax
    call fill_edges
.stroke:
    mov rdi, rbx
    call stroke_draw
.restore:
    lea rsi, [rsp + 48]
    lea rdi, [st_fill]
    mov ecx, ST_SIZE
    rep movsb
    movdqu xmm0, [rsp]
    movdqu [ctm], xmm0
    movdqu xmm0, [rsp + 16]
    movdqu [ctm + 16], xmm0
    movdqu xmm0, [rsp + 32]
    movdqu [ctm + 32], xmm0
.r:
    add rsp, 48 + ST_SIZE
    pop rbx
    ret

; fill_color: rdi = elemento -> eax = colore del riempimento (trasparenza nel byte alto) o NOCOLOR;
; imposta sv_evenodd
fill_color:
    movzx eax, byte [st_eo]
    mov [sv_evenodd], eax
    mov eax, [st_fill]
    movzx ecx, byte [st_fcur]
    movsd xmm0, [st_fop]
    jmp paint_color
; paint_color: eax = colore, ecx = currentColor, xmm0 = opacita', rdi = elemento -> eax (o NOCOLOR)
paint_color:
    test ecx, ecx
    jz .c
    mov eax, [st_color]
    and eax, 0xFFFFFF
.c:
    cmp eax, NOCOLOR
    je .r
    mov ecx, eax                ; alfa = (255 - trasparenza) x opacita'
    shr ecx, 24
    neg ecx
    add ecx, 255
    cvtsi2sd xmm1, ecx
    mulsd xmm1, xmm0
    addsd xmm1, [d_half]
    cvttsd2si ecx, xmm1
    test ecx, ecx
    jle .no
    cmp ecx, 255
    jbe .a
    mov ecx, 255
.a:
    neg ecx
    add ecx, 255
    shl ecx, 24
    and eax, 0xFFFFFF
    or eax, ecx
.r:
    ret
.no:
    mov eax, NOCOLOR
    ret

; paint_update: rdi = elemento: lo stato della pittura secondo il suo CSS e i suoi attributi
; (il CSS scritto per l'elemento vale piu' dell'attributo; senza nessuno dei due resta l'ereditato)
paint_update:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, [rbx + N_STYLE]
    test r12, r12
    jnz .fs0
    lea r12, [no_style]         ; senza stile: solo gli attributi
    jmp .fs
.fs0:
    cmp dword [use_depth], 0    ; dentro un <use> il colore resta quello del <use>
    jne .fs
    mov eax, [r12 + S_COLOR]
    mov [st_color], eax
.fs:
    cmp byte [r12 + S_FILLSET], 0
    je .fa
    mov eax, [r12 + S_FILL]
    mov [st_fill], eax
    mov al, [r12 + S_FILLCUR]
    mov [st_fcur], al
    jmp .st
.fa:
    lea rsi, [a_fill]
    call attr_paint
    jc .st
    mov [st_fill], eax
    mov [st_fcur], dl
.st:
    cmp byte [r12 + S_STROKESET], 0
    je .sa
    mov eax, [r12 + S_STROKE]
    mov [st_stroke], eax
    mov al, [r12 + S_STROKECUR]
    mov [st_scur], al
    jmp .sw
.sa:
    mov rdi, rbx
    lea rsi, [a_stroke]
    call attr_paint
    jc .sw
    mov [st_stroke], eax
    mov [st_scur], dl
.sw:
    cmp byte [r12 + S_SWSET], 0
    je .swa
    mov rsi, [r12 + S_SWP]
    mov edx, [r12 + S_SWL]
    add rdx, rsi
    call svg_num
    jc .fr
    movsd [st_sw], xmm0
    jmp .fr
.swa:
    mov rdi, rbx
    lea rsi, [a_sw]
    call get_attr
    test rax, rax
    jz .fr
    mov rsi, rax
    add rdx, rax
    call svg_num
    jc .fr
    movsd [st_sw], xmm0
.fr:
    mov rdi, rbx
    lea rsi, [a_frule]
    call get_attr
    test rax, rax
    jz .op
    mov byte [st_eo], 0
    cmp rdx, 7
    jne .op
    mov rsi, rax
    lea rdi, [k_evenodd]
    mov ecx, 7
    call eq_ci
    jnz .op
    mov byte [st_eo], 1
.op:
    lea rsi, [a_op]             ; opacity: vale per entrambi
    call .mul
    jc .fo
    movsd xmm1, [st_fop]
    mulsd xmm1, xmm0
    movsd [st_fop], xmm1
    movsd xmm1, [st_sop]
    mulsd xmm1, xmm0
    movsd [st_sop], xmm1
.fo:
    lea rsi, [a_fop]
    call .mul
    jc .so
    mulsd xmm0, [st_fop]
    movsd [st_fop], xmm0
.so:
    lea rsi, [a_sop]
    call .mul
    jc .sty
    mulsd xmm0, [st_sop]
    movsd [st_sop], xmm0
.sty:
    mov rdi, rbx
    call style_decls
    jmp .r
.out:
    clc
.r:
    pop r12
    pop rbx
    ret
.mul:                           ; rsi = attributo -> xmm0 (0..1, anche "50%"), CF se non c'e'
    mov rdi, rbx
    call get_attr
    test rax, rax
    jz .mno
    mov rsi, rax
    lea r8, [rax + rdx]
    push r8
    mov rdx, r8
    call svg_num
    pop r8
    jc .mno
    cmp rsi, r8
    jae .m1
    cmp byte [rsi], '%'
    jne .m1
    divsd xmm0, [d_100]
.m1:
    xorpd xmm1, xmm1
    maxsd xmm0, xmm1
    minsd xmm0, [d_one]
    clc
    ret
.mno:
    stc
    ret

; style_decls: rdi = rbx = elemento: le proprieta' dell'SVG scritte in style="..." (come le salva
; Inkscape: fill:url(#...), opacity, display:none). Il CSS della pagina le ha gia' viste, ma senza
; url() e per un SVG usato come immagine non c'e' CSS. -> CF = 1 se display:none
style_decls:
    push r12
    push r13
    push r14
    push r15
    lea rsi, [a_style]
    call get_attr
    test rax, rax
    jz .no
    mov r12, rax                ; cursore
    lea r13, [rax + rdx]        ; fine
.decl:
    cmp r12, r13
    jae .no
    cmp byte [r12], ' '
    ja .nm
    inc r12
    jmp .decl
.nm:
    mov r14, r12                ; nome
.n1:
    cmp r12, r13
    jae .no
    cmp byte [r12], ':'
    je .n2
    cmp byte [r12], ';'
    je .skip
    inc r12
    jmp .n1
.n2:
    mov r15, r12
    sub r15, r14                ; lunghezza del nome
    inc r12
.v0:
    cmp r12, r13
    jae .no
    cmp byte [r12], ' '
    ja .v1
    inc r12
    jmp .v0
.v1:
    mov rsi, r12                ; valore fino a ';'
.v2:
    cmp r12, r13
    jae .v3
    cmp byte [r12], ';'
    je .v3
    inc r12
    jmp .v2
.v3:
    mov rdx, r12
.vt:                            ; spazi in coda
    cmp rdx, rsi
    jbe .v4
    cmp byte [rdx - 1], ' '
    ja .v4
    dec rdx
    jmp .vt
.v4:
    sub rdx, rsi
    push rsi
    push rdx
    lea rdi, [k_fill]
    call .name
    jne .p1
    pop rdx
    pop rsi
    call paint_val
    jc .next
    mov [st_fill], eax
    mov [st_fcur], dl
    jmp .next
.p1:
    lea rdi, [k_stroke]
    call .name
    jne .p2
    pop rdx
    pop rsi
    call paint_val
    jc .next
    mov [st_stroke], eax
    mov [st_scur], dl
    jmp .next
.p2:
    lea rdi, [a_sw]
    call .name
    jne .p3
    pop rdx
    pop rsi
    add rdx, rsi
    call svg_num
    jc .next
    movsd [st_sw], xmm0
    jmp .next
.p3:
    lea rdi, [a_display]
    call .name
    jne .p4
    pop rdx
    pop rsi
    cmp rdx, 4
    jne .next
    lea rdi, [k_none]
    mov ecx, 4
    call eq_ci
    jne .next
    pop r15
    pop r14
    pop r13
    pop r12
    stc
    ret
.p4:
    lea rdi, [a_op]             ; opacity, fill-opacity, stroke-opacity
    call .name
    mov r8d, 3
    je .op
    lea rdi, [a_fop]
    call .name
    mov r8d, 1
    je .op
    lea rdi, [a_sop]
    call .name
    mov r8d, 2
    je .op
    pop rdx
    pop rsi
    jmp .next
.op:
    pop rdx
    pop rsi
    add rdx, rsi
    push r8
    call svg_num
    pop r8
    jc .next
    xorpd xmm1, xmm1
    maxsd xmm0, xmm1
    minsd xmm0, [d_one]
    test r8d, 1
    jz .o2
    movsd xmm1, [st_fop]
    mulsd xmm1, xmm0
    movsd [st_fop], xmm1
.o2:
    test r8d, 2
    jz .next
    movsd xmm1, [st_sop]
    mulsd xmm1, xmm0
    movsd [st_sop], xmm1
.next:
.skip:
    cmp r12, r13
    jae .no
    cmp byte [r12], ';'
    je .sk1
    inc r12
    jmp .skip
.sk1:
    inc r12
    jmp .decl
.no:
    pop r15
    pop r14
    pop r13
    pop r12
    clc
    ret
; .name: rdi = nome (C, minuscolo) -> ZF = 1 se e' il nome della dichiarazione (r14, r15)
.name:
    xor ecx, ecx
.nl:
    cmp rcx, r15
    jae .ne
    movzx eax, byte [r14 + rcx]
    or eax, 0x20
    cmp al, [rdi + rcx]
    jne .r
    inc rcx
    jmp .nl
.ne:
    cmp byte [rdi + rcx], 0
.r:
    ret

; attr_paint: rbx = elemento, rsi = nome -> eax = colore, dl = currentColor (CF = non c'e' / non si sa)
attr_paint:
    mov rdi, rbx
    call get_attr
    test rax, rax
    jnz .v
    stc
    ret
.v:
    mov rsi, rax
; paint_val: rsi = valore, rdx = byte, rbx = elemento -> come attr_paint
paint_val:
.t:                             ; spazi in testa
    test rdx, rdx
    jz .no
    cmp byte [rsi], ' '
    ja .t1
    inc rsi
    dec rdx
    jmp .t
.t1:
    cmp rdx, 4
    jne .a1
    push rsi
    lea rdi, [k_none]
    mov ecx, 4
    call eq_ci
    pop rsi
    jnz .a1
    mov eax, NOCOLOR
    xor edx, edx
    clc
    ret
.a1:
    cmp rdx, 12
    jne .a2
    push rsi
    lea rdi, [k_curr]
    mov ecx, 12
    call eq_ci
    pop rsi
    jnz .a2
    xor eax, eax
    mov edx, 1
    clc
    ret
.a2:
    cmp rdx, 6                  ; url(#gradiente): il colore della fermata di mezzo
    jb .a3
    cmp dword [rsi], 'url('
    jne .a3
    cmp byte [rsi + 4], '#'
    jne .a3
    jmp grad_color
.a3:
    lea rcx, [rsi + rdx]
    call css_color
    jc .no
    xor edx, edx
    ret
.no:
    stc
    ret

; grad_color: rsi = "url(#id)...", rdx = byte, rbx = elemento -> eax = colore della fermata di mezzo
; del gradiente (i gradienti non si disegnano: meglio un colore giusto che il nero), CF se non c'e'
grad_color:
    push r12
    push r13
    lea r12, [rsi + 5]
    xor r13d, r13d
.id:
    lea rax, [r13 + 5]
    cmp rax, rdx
    jae .no
    cmp byte [r12 + r13], ')'
    je .idd
    inc r13
    jmp .id
.idd:
    cmp byte [r12 + r13 - 1], 0x27    ; url('#id') / url("#id"): niente virgolette
    je .q
    cmp byte [r12 + r13 - 1], '"'
    jne .q1
.q:
    dec r13
.q1:
    mov rdi, rbx
.up:
    mov rax, [rdi + N_PARENT]
    test rax, rax
    jz .top
    mov rdi, rax
    jmp .up
.top:
    mov rsi, r12
    mov rdx, r13
    call svg_find_id
    test rax, rax
    jz .no
.chain:
    xor ecx, ecx                ; fermate
    mov rdx, [rax + N_FIRST]
    mov r8, rdx
.cnt:
    test rdx, rdx
    jz .cd
    cmp dword [rdx + N_TYPE], NT_ELEMENT
    jne .cn
    inc ecx
.cn:
    mov rdx, [rdx + N_NEXT]
    jmp .cnt
.cd:
    test ecx, ecx
    jnz .stops
    inc r13d                    ; senza fermate: quelle del gradiente collegato (al massimo 4 salti)
    cmp r13d, 0x40000004
    jae .no
    cmp r13d, 0x40000000
    jae .ch1
    mov r13d, 0x40000000
.ch1:
    push rax
    mov rdi, rax
    lea rsi, [a_xhref]
    call get_attr
    pop rdi
    test rax, rax
    jnz .ch2
    push rdi
    lea rsi, [a_href]
    call get_attr
    pop rdi
    test rax, rax
    jz .no
.ch2:
    cmp rdx, 2
    jb .no
    cmp byte [rax], '#'
    jne .no
    lea rsi, [rax + 1]
    dec rdx
    mov rdi, rbx
.up2:
    mov rax, [rdi + N_PARENT]
    test rax, rax
    jz .top2
    mov rdi, rax
    jmp .up2
.top2:
    call svg_find_id
    test rax, rax
    jz .no
    jmp .chain
.stops:
    shr ecx, 1                  ; quella di mezzo
.pick:
    cmp dword [r8 + N_TYPE], NT_ELEMENT
    jne .pn
    test ecx, ecx
    jz .got
    dec ecx
.pn:
    mov r8, [r8 + N_NEXT]
    jmp .pick
.got:
    mov rdi, r8
    lea rsi, [a_stopc]
    call get_attr
    test rax, rax
    jz .sty
    mov rsi, rax
    lea rcx, [rax + rdx]
    call css_color
    jc .no
    jmp .ok
.sty:                           ; style="stop-color: ..."
    mov rdi, r8
    lea rsi, [a_style]
    call get_attr
    test rax, rax
    jz .no
    lea r9, [rax + rdx]
    mov rsi, rax
.f:
    lea rax, [rsi + 11]
    cmp rax, r9
    ja .no
    mov rax, 'stop-col'
    cmp [rsi], rax
    je .f1
    inc rsi
    jmp .f
.f1:
    add rsi, 10
.f2:
    cmp rsi, r9
    jae .no
    movzx eax, byte [rsi]
    inc rsi
    cmp al, ':'
    jne .f2
.f3:
    cmp rsi, r9
    jae .no
    cmp byte [rsi], ' '
    ja .f4
    inc rsi
    jmp .f3
.f4:
    mov rcx, rsi
.f5:
    cmp rcx, r9
    jae .f6
    cmp byte [rcx], ';'
    je .f6
    inc rcx
    jmp .f5
.f6:
    call css_color
    jc .no
.ok:
    xor edx, edx
    pop r13
    pop r12
    clc
    ret
.no:
    pop r13
    pop r12
    stc
    ret

; ---------------------------------------------------------------------------
;  Contorno: ogni segmento diventa un quadrilatero largo stroke-width, con un disco (giunzioni ed
;  estremi tondi) dove i segmenti si toccano; tutti con lo stesso verso, poi regola nonzero
; stroke_draw: rdi = elemento
stroke_draw:
    push rbx
    push r12
    push r13
    sub rsp, 64
    mov r13, rdi
    cmp dword [sk_n], 0
    je .r
    mov eax, [st_stroke]
    movzx ecx, byte [st_scur]
    movsd xmm0, [st_sop]
    mov rdi, r13
    call paint_color
    cmp eax, NOCOLOR
    je .r
    mov [rsp + 56], eax
    ; meta' spessore in pixel: sw x sqrt(|det ctm|) / 2
    movsd xmm0, [ctm]
    mulsd xmm0, [ctm + 24]
    movsd xmm1, [ctm + 8]
    mulsd xmm1, [ctm + 16]
    subsd xmm0, xmm1
    andpd xmm0, [d_abs]
    sqrtsd xmm0, xmm0
    mulsd xmm0, [st_sw]
    mulsd xmm0, [d_half]
    ucomisd xmm0, [d_tiny]
    jbe .r
    movsd [rsp], xmm0           ; hw
    mov dword [ed_n], 0
    lea rbx, [sk]
    xor r12d, r12d
.seg:
    cmp r12d, [sk_n]
    jae .fill
    movsd xmm0, [rbx]           ; x0 y0 x1 y1
    movsd xmm1, [rbx + 8]
    movsd xmm2, [rbx + 16]
    movsd xmm3, [rbx + 24]
    ; disco all'inizio se non continua il segmento prima
    test r12d, r12d
    jz .d0
    ucomisd xmm0, [rbx - 16]
    jne .d0
    jp .d0
    ucomisd xmm1, [rbx - 8]
    jne .d0
    jp .d0
    jmp .q
.d0:
    call disc
    movsd xmm0, [rbx]
    movsd xmm1, [rbx + 8]
    movsd xmm2, [rbx + 16]
    movsd xmm3, [rbx + 24]
.q:
    movsd xmm4, xmm2            ; dx, dy
    subsd xmm4, xmm0
    movsd xmm5, xmm3
    subsd xmm5, xmm1
    movsd xmm6, xmm4
    mulsd xmm6, xmm4
    movsd xmm7, xmm5
    mulsd xmm7, xmm5
    addsd xmm6, xmm7
    sqrtsd xmm6, xmm6
    ucomisd xmm6, [d_tiny]
    jbe .end
    movsd xmm7, [rsp]
    divsd xmm7, xmm6            ; hw / len
    mulsd xmm4, xmm7            ; n = (-dy, dx) hw / len
    mulsd xmm5, xmm7
    movsd [rsp + 8], xmm5       ; -nx = dy'
    movsd [rsp + 16], xmm4      ; ny = dx'
    ; p0 + n, p1 + n, p1 - n, p0 - n
    movsd xmm8, xmm0
    subsd xmm8, xmm5            ; p0 + n
    movsd xmm9, xmm1
    addsd xmm9, xmm4
    movsd xmm10, xmm2
    subsd xmm10, xmm5           ; p1 + n
    movsd xmm11, xmm3
    addsd xmm11, xmm4
    movsd xmm12, xmm2
    addsd xmm12, xmm5           ; p1 - n
    movsd xmm13, xmm3
    subsd xmm13, xmm4
    movsd xmm14, xmm0
    addsd xmm14, xmm5           ; p0 - n
    movsd xmm15, xmm1
    subsd xmm15, xmm4
    movsd xmm0, xmm8
    movsd xmm1, xmm9
    movsd xmm2, xmm10
    movsd xmm3, xmm11
    call add_edge
    movsd xmm0, xmm10
    movsd xmm1, xmm11
    movsd xmm2, xmm12
    movsd xmm3, xmm13
    call add_edge
    movsd xmm0, xmm12
    movsd xmm1, xmm13
    movsd xmm2, xmm14
    movsd xmm3, xmm15
    call add_edge
    movsd xmm0, xmm14
    movsd xmm1, xmm15
    movsd xmm2, xmm8
    movsd xmm3, xmm9
    call add_edge
.end:
    movsd xmm0, [rbx + 16]      ; disco alla fine
    movsd xmm1, [rbx + 24]
    call disc
    add rbx, 32
    inc r12d
    jmp .seg
.fill:
    cmp dword [ed_n], 0
    je .r
    mov dword [sv_evenodd], 0
    mov edi, [rsp + 56]
    call fill_edges
.r:
    add rsp, 64
    pop r13
    pop r12
    pop rbx
    ret

; disc: xmm0, xmm1 = centro (pixel), [rsp + 8] del chiamante = hw: poligono di 12 lati in senso orario
disc:
    sub rsp, 56
    movsd [rsp], xmm0
    movsd [rsp + 8], xmm1
    movsd xmm2, [rsp + 56 + 8]  ; hw (rsp del chiamante + 0)
    movsd [rsp + 16], xmm2
    ucomisd xmm2, [d_half]      ; sotto mezzo pixel il quadrilatero basta
    jb .r
    xor ecx, ecx
.l:
    cmp ecx, 12
    jae .r
    push rcx
    lea rax, [disc_t]
    movsd xmm0, [rax + rcx * 8]         ; cos
    movsd xmm1, [rax + rcx * 8 + 96]    ; -sin
    mulsd xmm0, [rsp + 8 + 16]
    mulsd xmm1, [rsp + 8 + 16]
    addsd xmm0, [rsp + 8]
    addsd xmm1, [rsp + 8 + 8]
    inc ecx
    cmp ecx, 12
    jb .n
    xor ecx, ecx
.n:
    movsd xmm2, [rax + rcx * 8]
    movsd xmm3, [rax + rcx * 8 + 96]
    mulsd xmm2, [rsp + 8 + 16]
    mulsd xmm3, [rsp + 8 + 16]
    addsd xmm2, [rsp + 8]
    addsd xmm3, [rsp + 8 + 8]
    call add_edge
    pop rcx
    inc ecx
    jmp .l
.r:
    add rsp, 56
    ret

; add_edge: xmm0..3 = x0 y0 x1 y1 in pixel (gli orizzontali non contano)
add_edge:
    ucomisd xmm1, xmm3
    je .r
    mov eax, [ed_n]
    cmp eax, ED_MAX
    jae .r
    shl eax, 5
    lea rcx, [edges]
    movsd [rcx + rax], xmm0
    movsd [rcx + rax + 8], xmm1
    movsd [rcx + rax + 16], xmm2
    movsd [rcx + rax + 24], xmm3
    inc dword [ed_n]
.r:
    ret

; shape_line: rdi = <line>
shape_line:
    push rbx
    mov rbx, rdi
    lea rsi, [a_x1]
    call attr_dbl
    movsd [tmpd], xmm0
    mov rdi, rbx
    lea rsi, [a_y1]
    call attr_dbl
    movsd xmm1, xmm0
    movsd xmm0, [tmpd]
    call move_to
    mov rdi, rbx
    lea rsi, [a_x2]
    call attr_dbl
    movsd [tmpd], xmm0
    mov rdi, rbx
    lea rsi, [a_y2]
    call attr_dbl
    movsd xmm1, xmm0
    movsd xmm0, [tmpd]
    call line_to
    pop rbx
    ret

; eq_ci: rsi = testo, rdi = parola minuscola, ecx = lunghezza -> ZF = 1 se uguali
eq_ci:
.l:
    test ecx, ecx
    jz .y
    mov al, [rsi]
    or al, 0x20
    cmp al, [rdi]
    jne .n
    inc rsi
    inc rdi
    dec ecx
    jmp .l
.y:
    xor eax, eax                ; ZF = 1
    ret
.n:
    or eax, 1                   ; ZF = 0
    ret

; ---------------------------------------------------------------------------
;  Numeri
; svg_num: rsi = cursore, rdx = fine -> xmm0 = numero, rsi dopo; CF = 1 se non ce n'e'
svg_num:
.ws:
    cmp rsi, rdx
    jae .no
    mov al, [rsi]
    cmp al, ' '
    jbe .sk
    cmp al, ','
    jne .go
.sk:
    inc rsi
    jmp .ws
.go:
    xor r8d, r8d                ; segno
    cmp al, '-'
    jne .p
    mov r8d, 1
    inc rsi
    jmp .d0
.p:
    cmp al, '+'
    jne .d0
    inc rsi
.d0:
    xorpd xmm0, xmm0
    xor r9d, r9d                ; cifre viste
.int:
    cmp rsi, rdx
    jae .end
    movzx eax, byte [rsi]
    sub eax, '0'
    cmp eax, 9
    ja .dot
    mulsd xmm0, [d_ten]
    cvtsi2sd xmm1, eax
    addsd xmm0, xmm1
    inc rsi
    inc r9d
    jmp .int
.dot:
    cmp byte [rsi], '.'
    jne .exp
    inc rsi
    movsd xmm2, [d_tenth]
.fr:
    cmp rsi, rdx
    jae .end
    movzx eax, byte [rsi]
    sub eax, '0'
    cmp eax, 9
    ja .exp
    cvtsi2sd xmm1, eax
    mulsd xmm1, xmm2
    addsd xmm0, xmm1
    mulsd xmm2, [d_tenth]
    inc rsi
    inc r9d
    jmp .fr
.exp:
    test r9d, r9d
    jz .no
    cmp rsi, rdx
    jae .end
    mov al, [rsi]
    or al, 0x20
    cmp al, 'e'
    jne .end
    lea rcx, [rsi + 1]          ; e seguita da cifre (o segno e cifre): esponente
    xor r10d, r10d
    cmp rcx, rdx
    jae .end
    cmp byte [rcx], '-'
    jne .ep
    mov r10d, 1
    inc rcx
    jmp .ed
.ep:
    cmp byte [rcx], '+'
    jne .ed
    inc rcx
.ed:
    xor r11d, r11d
    xor eax, eax                ; cifre dell'esponente
.el:
    cmp rcx, rdx
    jae .ee
    movzx r9d, byte [rcx]
    sub r9d, '0'
    cmp r9d, 9
    ja .ee
    imul r11d, r11d, 10
    add r11d, r9d
    inc rcx
    inc eax
    jmp .el
.ee:
    test eax, eax
    jz .end
    mov rsi, rcx
    cmp r11d, 300
    jbe .em
    mov r11d, 300
.em:
    test r11d, r11d
    jz .end
    test r10d, r10d
    jnz .eneg
    mulsd xmm0, [d_ten]
    dec r11d
    jmp .em
.eneg:
    mulsd xmm0, [d_tenth]
    dec r11d
    jmp .em
.end:
    test r8d, r8d
    jz .ok
    xorpd xmm1, xmm1
    subsd xmm1, xmm0
    movapd xmm0, xmm1
.ok:
    clc
    ret
.no:
    stc
    ret

; svg_flag: rsi, rdx -> eax = 0/1 (un solo carattere: gli archi scrivono "00" per "0 0")
svg_flag:
.ws:
    cmp rsi, rdx
    jae .no
    mov al, [rsi]
    cmp al, ' '
    jbe .sk
    cmp al, ','
    jne .go
.sk:
    inc rsi
    jmp .ws
.go:
    inc rsi
    sub al, '0'
    movzx eax, al
    and eax, 1
    clc
    ret
.no:
    xor eax, eax
    stc
    ret

; attr_num: rdi = elemento, rsi = nome -> xmm0 (0 se manca)
attr_dbl:
    call get_attr
    xorpd xmm0, xmm0
    test rax, rax
    jz .r
    mov rsi, rax
    add rdx, rax
    call svg_num
    jnc .r
    xorpd xmm0, xmm0
.r:
    ret

; ---------------------------------------------------------------------------
;  Trasformazioni
; svg_transform: rbx = elemento: ctm = ctm x transform="..."
svg_transform:
    push r12
    push r13
    mov rdi, rbx
    lea rsi, [a_transform]
    call get_attr
    test rax, rax
    jz .r
    mov rsi, rax
    lea r13, [rax + rdx]
.next:
    cmp rsi, r13                ; il nome della funzione
    jae .r
    mov al, [rsi]
    or al, 0x20
    cmp al, 'a'
    jb .skip
    cmp al, 'z'
    ja .skip
    mov r12, rsi
.nm:
    cmp rsi, r13
    jae .r
    cmp byte [rsi], '('
    je .args
    inc rsi
    jmp .nm
.skip:
    inc rsi
    jmp .next
.args:
    inc rsi
    xor ecx, ecx                ; quanti numeri
.an:
    push rcx
    mov rdx, r13
    call svg_num
    pop rcx
    jc .anend
    cmp ecx, 6
    jae .an
    movsd [nums + rcx * 8], xmm0
    inc ecx
    jmp .an
.anend:
.cl:                            ; fino alla ')'
    cmp rsi, r13
    jae .apply
    cmp byte [rsi], ')'
    je .cl2
    inc rsi
    jmp .cl
.cl2:
    inc rsi
.apply:
    mov eax, [r12]
    or eax, 0x20202020
    cmp eax, 'tran'
    je .translate
    cmp eax, 'scal'
    je .scale
    cmp eax, 'matr'
    je .matrix
    cmp eax, 'rota'
    je .rotate
    jmp .next
.translate:                     ; [1 0 0 1 tx ty]
    cmp ecx, 2
    jae .t2
    xorpd xmm0, xmm0
    movsd [nums + 8], xmm0
.t2:
    movsd xmm0, [nums]
    movsd [tmpd + 32], xmm0
    movsd xmm0, [nums + 8]
    movsd [tmpd + 40], xmm0
    movsd xmm0, [d_one]
    movsd [tmpd], xmm0
    movsd [tmpd + 24], xmm0
    xorpd xmm0, xmm0
    movsd [tmpd + 8], xmm0
    movsd [tmpd + 16], xmm0
    call mul_ctm
    jmp .next
.scale:
    cmp ecx, 2
    jae .s2
    movsd xmm0, [nums]
    movsd [nums + 8], xmm0
.s2:
    movsd xmm0, [nums]
    movsd [tmpd], xmm0
    movsd xmm0, [nums + 8]
    movsd [tmpd + 24], xmm0
    xorpd xmm0, xmm0
    movsd [tmpd + 8], xmm0
    movsd [tmpd + 16], xmm0
    movsd [tmpd + 32], xmm0
    movsd [tmpd + 40], xmm0
    call mul_ctm
    jmp .next
.matrix:
    cmp ecx, 6
    jb .next
    mov ecx, 6
    xor eax, eax
.mc:
    movsd xmm0, [nums + rax * 8]
    movsd [tmpd + rax * 8], xmm0
    inc eax
    cmp eax, 6
    jb .mc
    call mul_ctm
    jmp .next
.rotate:                        ; rotate(a [cx cy]) = translate(cx,cy) rotate(a) translate(-cx,-cy)
    test ecx, ecx
    jz .next
    push rcx
    cmp ecx, 3
    jb .r1
    movsd xmm0, [nums + 8]      ; translate(cx, cy)
    movsd [tmpd + 32], xmm0
    movsd xmm0, [nums + 16]
    movsd [tmpd + 40], xmm0
    movsd xmm0, [d_one]
    movsd [tmpd], xmm0
    movsd [tmpd + 24], xmm0
    xorpd xmm0, xmm0
    movsd [tmpd + 8], xmm0
    movsd [tmpd + 16], xmm0
    call mul_ctm
.r1:
    movsd xmm0, [nums]
    mulsd xmm0, [d_deg]
    movsd [tmpd + 96], xmm0
    fld qword [tmpd + 96]
    fsincos                     ; st0 = cos, st1 = sin
    fstp qword [tmpd]           ; a = cos
    fst qword [tmpd + 8]        ; b = sin
    fchs
    fstp qword [tmpd + 16]      ; c = -sin
    movsd xmm0, [tmpd]
    movsd [tmpd + 24], xmm0     ; d = cos
    xorpd xmm0, xmm0
    movsd [tmpd + 32], xmm0
    movsd [tmpd + 40], xmm0
    call mul_ctm
    pop rcx
    cmp ecx, 3
    jb .next
    xorpd xmm0, xmm0            ; translate(-cx, -cy)
    subsd xmm0, [nums + 8]
    movsd [tmpd + 32], xmm0
    xorpd xmm0, xmm0
    subsd xmm0, [nums + 16]
    movsd [tmpd + 40], xmm0
    movsd xmm0, [d_one]
    movsd [tmpd], xmm0
    movsd [tmpd + 24], xmm0
    xorpd xmm0, xmm0
    movsd [tmpd + 8], xmm0
    movsd [tmpd + 16], xmm0
    call mul_ctm
    jmp .next
.r:
    pop r13
    pop r12
    ret

; mul_ctm: ctm = ctm x tmpd[0..5]
mul_ctm:
    movsd xmm0, [ctm]           ; a
    movsd xmm1, [ctm + 8]       ; b
    movsd xmm2, [ctm + 16]      ; c
    movsd xmm3, [ctm + 24]      ; d
    ; a' = a ta + c tb
    movsd xmm4, xmm0
    mulsd xmm4, [tmpd]
    movsd xmm5, xmm2
    mulsd xmm5, [tmpd + 8]
    addsd xmm4, xmm5
    ; b' = b ta + d tb
    movsd xmm6, xmm1
    mulsd xmm6, [tmpd]
    movsd xmm5, xmm3
    mulsd xmm5, [tmpd + 8]
    addsd xmm6, xmm5
    ; c' = a tc + c td
    movsd xmm7, xmm0
    mulsd xmm7, [tmpd + 16]
    movsd xmm5, xmm2
    mulsd xmm5, [tmpd + 24]
    addsd xmm7, xmm5
    ; d' = b tc + d td
    movsd xmm8, xmm1
    mulsd xmm8, [tmpd + 16]
    movsd xmm5, xmm3
    mulsd xmm5, [tmpd + 24]
    addsd xmm8, xmm5
    ; e' = a te + c tf + e
    movsd xmm9, xmm0
    mulsd xmm9, [tmpd + 32]
    movsd xmm5, xmm2
    mulsd xmm5, [tmpd + 40]
    addsd xmm9, xmm5
    addsd xmm9, [ctm + 32]
    ; f' = b te + d tf + f
    movsd xmm10, xmm1
    mulsd xmm10, [tmpd + 32]
    movsd xmm5, xmm3
    mulsd xmm5, [tmpd + 40]
    addsd xmm10, xmm5
    addsd xmm10, [ctm + 40]
    movsd [ctm], xmm4
    movsd [ctm + 8], xmm6
    movsd [ctm + 16], xmm7
    movsd [ctm + 24], xmm8
    movsd [ctm + 32], xmm9
    movsd [ctm + 40], xmm10
    ret

; ---------------------------------------------------------------------------
;  Costruzione degli spigoli
; xform: xmm0, xmm1 = punto dell'SVG -> xmm0, xmm1 in pixel
xform:
    movsd xmm2, xmm0
    mulsd xmm2, [ctm]
    movsd xmm3, xmm1
    mulsd xmm3, [ctm + 16]
    addsd xmm2, xmm3
    addsd xmm2, [ctm + 32]
    mulsd xmm0, [ctm + 8]
    mulsd xmm1, [ctm + 24]
    addsd xmm1, xmm0
    addsd xmm1, [ctm + 40]
    movsd xmm0, xmm2
    ret

; line_to: xmm0, xmm1 = nuovo punto (SVG): spigolo dal punto corrente, che diventa questo
line_to:
    movsd [tmpd + 112], xmm0
    movsd [tmpd + 120], xmm1
    mov eax, [ed_n]
    cmp eax, ED_MAX
    jae .move
    movsd xmm0, [px_]
    movsd xmm1, [py_]
    call xform
    mov eax, [ed_n]
    shl eax, 5
    lea rcx, [edges]
    movsd [rcx + rax], xmm0
    movsd [rcx + rax + 8], xmm1
    movsd xmm0, [tmpd + 112]
    movsd xmm1, [tmpd + 120]
    call xform
    mov eax, [ed_n]
    shl eax, 5
    lea rcx, [edges]
    movsd [rcx + rax + 16], xmm0
    movsd [rcx + rax + 24], xmm1
    call sk_add                     ; anche per il contorno
    ucomisd xmm1, [rcx + rax + 8]   ; orizzontale: non conta
    je .move
    inc dword [ed_n]
.move:
    movsd xmm0, [tmpd + 112]
    movsd xmm1, [tmpd + 120]
    movsd [px_], xmm0
    movsd [py_], xmm1
    mov dword [sub_open], 1
    ret

; sk_add: [rcx + rax] = spigolo appena scritto: copia nei segmenti del contorno (tiene rax, rcx, xmm1)
sk_add:
    cmp dword [sk_skip], 0
    jne .r
    mov edx, [sk_n]
    cmp edx, SK_MAX
    jae .r
    shl edx, 5
    lea r8, [sk]
    movdqu xmm2, [rcx + rax]
    movdqu [r8 + rdx], xmm2
    movdqu xmm2, [rcx + rax + 16]
    movdqu [r8 + rdx + 16], xmm2
    inc dword [sk_n]
.r:
    ret

; move_to: xmm0, xmm1: chiude il sottopercorso aperto e ne comincia un altro
move_to:
    movsd [tmpd + 96], xmm0
    movsd [tmpd + 104], xmm1
    push qword [sk_skip]        ; la chiusura implicita di un sottopercorso non si contorna
    mov dword [sk_skip], 1
    call close_sub
    pop rax
    mov [sk_skip], eax
    movsd xmm0, [tmpd + 96]
    movsd xmm1, [tmpd + 104]
    movsd [px_], xmm0
    movsd [py_], xmm1
    movsd [sx_], xmm0
    movsd [sy_], xmm1
    movsd [qx_], xmm0
    movsd [qy_], xmm1
    ret

; close_sub: un riempimento chiude sempre il sottopercorso (linea fino all'inizio)
close_sub:
    cmp dword [sub_open], 0
    je .r
    movsd xmm0, [sx_]
    movsd xmm1, [sy_]
    call line_to
    mov dword [sub_open], 0
.r:
    ret

; ---------------------------------------------------------------------------
;  Forme
; shape_path: rdi = <path>
shape_path:
    push rbx
    push r12
    push r13
    push r14
    push r15
    lea rsi, [a_d]
    call get_attr
    test rax, rax
    jz .out
    mov rsi, rax
    lea r13, [rax + rdx]
    xorpd xmm0, xmm0
    movsd [px_], xmm0
    movsd [py_], xmm0
    movsd [sx_], xmm0
    movsd [sy_], xmm0
    movsd [qx_], xmm0
    movsd [qy_], xmm0
    xor r12d, r12d              ; comando attuale (lettera)
.cmd:
    cmp rsi, r13
    jae .out
    movzx eax, byte [rsi]
    cmp al, ' '
    jbe .sk
    cmp al, ','
    je .sk
    mov ecx, eax
    or ecx, 0x20
    cmp ecx, 'a'
    jb .num
    cmp ecx, 'z'
    ja .num
    cmp ecx, 'e'                ; (la e degli esponenti la consuma svg_num)
    je .sk
    mov r12d, eax
    inc rsi
    mov ecx, r12d
    or ecx, 0x20
    cmp ecx, 'z'
    jne .cmd
    call close_sub              ; Z: si torna all'inizio del sottopercorso
    movsd xmm0, [sx_]
    movsd xmm1, [sy_]
    movsd [px_], xmm0
    movsd [py_], xmm1
    movsd [qx_], xmm0
    movsd [qy_], xmm1
    jmp .cmd
.sk:
    inc rsi
    jmp .cmd
.num:                           ; argomenti del comando r12
    test r12d, r12d
    jz .out
    mov r14d, r12d
    or r14d, 0x20               ; minuscolo
    xor r15d, r15d              ; 1 = relativo
    cmp r12d, r14d
    jne .abs
    mov r15d, 1
.abs:
    cmp r14d, 'a'
    je .arc
    mov ecx, 2                  ; quanti numeri
    cmp r14d, 'h'
    je .one
    cmp r14d, 'v'
    je .one
    cmp r14d, 'c'
    jne .n4
    mov ecx, 6
.n4:
    cmp r14d, 's'
    je .four
    cmp r14d, 'q'
    je .four
    jmp .read
.one:
    mov ecx, 1
    jmp .read
.four:
    mov ecx, 4
.read:
    xor ebx, ebx
.rd:
    cmp ebx, ecx
    jae .have
    push rcx
    mov rdx, r13
    call svg_num
    pop rcx
    jc .bad
    movsd [nums + rbx * 8], xmm0
    inc ebx
    jmp .rd
.bad:
    inc rsi                     ; carattere strano: si salta
    jmp .cmd
.have:
    test r15d, r15d             ; relativo: si aggiunge il punto corrente
    jz .doit
    cmp r14d, 'h'
    jne .rv
    movsd xmm0, [nums]
    addsd xmm0, [px_]
    movsd [nums], xmm0
    jmp .doit
.rv:
    cmp r14d, 'v'
    jne .rxy
    movsd xmm0, [nums]
    addsd xmm0, [py_]
    movsd [nums], xmm0
    jmp .doit
.rxy:
    xor ebx, ebx
.rl:
    cmp ebx, ecx
    jae .doit
    movsd xmm0, [nums + rbx * 8]
    addsd xmm0, [px_]
    movsd [nums + rbx * 8], xmm0
    movsd xmm0, [nums + rbx * 8 + 8]
    addsd xmm0, [py_]
    movsd [nums + rbx * 8 + 8], xmm0
    add ebx, 2
    jmp .rl
.doit:
    cmp r14d, 'm'
    je .m
    cmp r14d, 'l'
    je .l
    cmp r14d, 'h'
    je .h
    cmp r14d, 'v'
    je .v
    cmp r14d, 'c'
    je .c
    cmp r14d, 's'
    je .s
    cmp r14d, 'q'
    je .q
    cmp r14d, 't'
    je .t
    jmp .cmd
.m:
    movsd xmm0, [nums]
    movsd xmm1, [nums + 8]
    call move_to
    mov eax, r12d               ; dopo M i numeri sono L
    sub eax, 'M' - 'L'
    mov r12d, eax
    jmp .cmd
.l:
    movsd xmm0, [nums]
    movsd xmm1, [nums + 8]
    call line_set
    jmp .cmd
.h:
    movsd xmm0, [nums]
    movsd xmm1, [py_]
    call line_set
    jmp .cmd
.v:
    movsd xmm0, [px_]
    movsd xmm1, [nums]
    call line_set
    jmp .cmd
.s:                             ; S: primo controllo = riflesso dell'ultimo
    movsd xmm0, [nums + 16]
    movsd [nums + 32], xmm0
    movsd xmm0, [nums + 24]
    movsd [nums + 40], xmm0
    movsd xmm0, [nums]
    movsd [nums + 16], xmm0
    movsd xmm0, [nums + 8]
    movsd [nums + 24], xmm0
    movsd xmm0, [px_]
    addsd xmm0, xmm0
    subsd xmm0, [qx_]
    movsd [nums], xmm0
    movsd xmm0, [py_]
    addsd xmm0, xmm0
    subsd xmm0, [qy_]
    movsd [nums + 8], xmm0
.c:
    call cubic
    jmp .cmd
.t:                             ; T: controllo = riflesso dell'ultimo
    movsd xmm0, [nums]
    movsd [nums + 16], xmm0
    movsd xmm0, [nums + 8]
    movsd [nums + 24], xmm0
    movsd xmm0, [px_]
    addsd xmm0, xmm0
    subsd xmm0, [qx_]
    movsd [nums], xmm0
    movsd xmm0, [py_]
    addsd xmm0, xmm0
    subsd xmm0, [qy_]
    movsd [nums + 8], xmm0
.q:
    call quad
    jmp .cmd
.arc:                           ; rx ry rotazione flag flag x y
    xor ebx, ebx
.ar:
    cmp ebx, 3
    jae .af
    mov rdx, r13
    call svg_num
    jc .bad
    movsd [nums + rbx * 8], xmm0
    inc ebx
    jmp .ar
.af:
    mov rdx, r13
    call svg_flag
    jc .bad
    mov [tmpd + 88], eax        ; large-arc
    mov rdx, r13
    call svg_flag
    jc .bad
    mov [tmpd + 92], eax        ; sweep
    mov rdx, r13
    call svg_num
    jc .bad
    movsd [nums + 24], xmm0
    mov rdx, r13
    call svg_num
    jc .bad
    movsd [nums + 32], xmm0
    test r15d, r15d
    jz .aa
    movsd xmm0, [nums + 24]
    addsd xmm0, [px_]
    movsd [nums + 24], xmm0
    movsd xmm0, [nums + 32]
    addsd xmm0, [py_]
    movsd [nums + 32], xmm0
.aa:
    push rsi
    call arc
    pop rsi
    jmp .cmd
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; line_set: linea fino a xmm0, xmm1; l'ultimo controllo diventa il punto
line_set:
    call line_to
    movsd xmm0, [px_]
    movsd [qx_], xmm0
    movsd xmm0, [py_]
    movsd [qy_], xmm0
    ret

; cubic: nums = c1x c1y c2x c2y x y (assoluti), dal punto corrente: 16 segmenti
cubic:
    push rbx
    movsd xmm0, [px_]
    movsd [tmpd], xmm0          ; p0
    movsd xmm0, [py_]
    movsd [tmpd + 8], xmm0
    mov ebx, 1
.l:
    cvtsi2sd xmm4, ebx
    mov eax, 16
    cvtsi2sd xmm5, eax
    divsd xmm4, xmm5            ; t
    movsd xmm5, [d_one]
    subsd xmm5, xmm4            ; u = 1 - t
    ; b0 = u^3, b1 = 3u^2 t, b2 = 3u t^2, b3 = t^3
    movsd xmm6, xmm5
    mulsd xmm6, xmm5
    mulsd xmm6, xmm5            ; b0
    movsd xmm7, xmm5
    mulsd xmm7, xmm5
    mulsd xmm7, xmm4
    mov eax, 3
    cvtsi2sd xmm8, eax
    mulsd xmm7, xmm8            ; b1
    movsd xmm9, xmm4
    mulsd xmm9, xmm4
    mulsd xmm9, xmm5
    mulsd xmm9, xmm8            ; b2
    movsd xmm10, xmm4
    mulsd xmm10, xmm4
    mulsd xmm10, xmm4           ; b3
    movsd xmm0, [tmpd]
    mulsd xmm0, xmm6
    movsd xmm1, [nums]
    mulsd xmm1, xmm7
    addsd xmm0, xmm1
    movsd xmm1, [nums + 16]
    mulsd xmm1, xmm9
    addsd xmm0, xmm1
    movsd xmm1, [nums + 32]
    mulsd xmm1, xmm10
    addsd xmm0, xmm1
    movsd xmm1, [tmpd + 8]
    mulsd xmm1, xmm6
    movsd xmm2, [nums + 8]
    mulsd xmm2, xmm7
    addsd xmm1, xmm2
    movsd xmm2, [nums + 24]
    mulsd xmm2, xmm9
    addsd xmm1, xmm2
    movsd xmm2, [nums + 40]
    mulsd xmm2, xmm10
    addsd xmm1, xmm2
    call line_to
    inc ebx
    cmp ebx, 16
    jbe .l
    movsd xmm0, [nums + 16]     ; ultimo controllo (per S)
    movsd [qx_], xmm0
    movsd xmm0, [nums + 24]
    movsd [qy_], xmm0
    pop rbx
    ret

; quad: nums = cx cy x y (assoluti): 12 segmenti
quad:
    push rbx
    movsd xmm0, [px_]
    movsd [tmpd], xmm0
    movsd xmm0, [py_]
    movsd [tmpd + 8], xmm0
    mov ebx, 1
.l:
    cvtsi2sd xmm4, ebx
    mov eax, 12
    cvtsi2sd xmm5, eax
    divsd xmm4, xmm5            ; t
    movsd xmm5, [d_one]
    subsd xmm5, xmm4            ; u
    movsd xmm6, xmm5
    mulsd xmm6, xmm5            ; u^2
    movsd xmm7, xmm5
    mulsd xmm7, xmm4
    addsd xmm7, xmm7            ; 2ut
    movsd xmm8, xmm4
    mulsd xmm8, xmm4            ; t^2
    movsd xmm0, [tmpd]
    mulsd xmm0, xmm6
    movsd xmm1, [nums]
    mulsd xmm1, xmm7
    addsd xmm0, xmm1
    movsd xmm1, [nums + 16]
    mulsd xmm1, xmm8
    addsd xmm0, xmm1
    movsd xmm1, [tmpd + 8]
    mulsd xmm1, xmm6
    movsd xmm2, [nums + 8]
    mulsd xmm2, xmm7
    addsd xmm1, xmm2
    movsd xmm2, [nums + 24]
    mulsd xmm2, xmm8
    addsd xmm1, xmm2
    call line_to
    inc ebx
    cmp ebx, 12
    jbe .l
    movsd xmm0, [nums]
    movsd [qx_], xmm0
    movsd xmm0, [nums + 8]
    movsd [qy_], xmm0
    pop rbx
    ret

; sincos: xmm0 = angolo -> xmm0 = cos, xmm1 = sin
sincos:
    movsd [tmpd + 80], xmm0
    fld qword [tmpd + 80]
    fsincos
    fstp qword [tmpd + 80]
    fstp qword [tmpd + 72]
    movsd xmm0, [tmpd + 80]
    movsd xmm1, [tmpd + 72]
    ret

; atan2: xmm0 = y, xmm1 = x -> xmm0
atan2:
    movsd [tmpd + 80], xmm0
    movsd [tmpd + 72], xmm1
    fld qword [tmpd + 80]
    fld qword [tmpd + 72]
    fpatan
    fstp qword [tmpd + 80]
    movsd xmm0, [tmpd + 80]
    ret

; arc: nums = rx ry rotazione, [tmpd+88] large, [tmpd+92] sweep, nums+24/+32 = x2 y2 (assoluti)
; (dalla specifica SVG: parametri di centro, F.6.5)
%define A_X1   [rsp]
%define A_Y1   [rsp + 8]
%define A_RX   [rsp + 16]
%define A_RY   [rsp + 24]
%define A_COS  [rsp + 32]
%define A_SIN  [rsp + 40]
%define A_X1P  [rsp + 48]
%define A_Y1P  [rsp + 56]
%define A_CXP  [rsp + 64]
%define A_CYP  [rsp + 72]
%define A_CX   [rsp + 80]
%define A_CY   [rsp + 88]
%define A_T1   [rsp + 96]
%define A_DT   [rsp + 104]
%define A_LA   [rsp + 112]
%define A_SW   [rsp + 116]
arc:
    push rbx
    sub rsp, 128
    mov eax, [tmpd + 88]
    mov A_LA, eax
    mov eax, [tmpd + 92]
    mov A_SW, eax
    movsd xmm0, [px_]
    movsd A_X1, xmm0
    movsd xmm0, [py_]
    movsd A_Y1, xmm0
    movsd xmm0, [nums]
    andpd xmm0, [d_abs]
    movsd A_RX, xmm0
    movsd xmm1, [nums + 8]
    andpd xmm1, [d_abs]
    movsd A_RY, xmm1
    ucomisd xmm0, [d_zero]
    je .line
    ucomisd xmm1, [d_zero]
    je .line
    movsd xmm0, [nums + 16]
    mulsd xmm0, [d_deg]
    call sincos
    movsd A_COS, xmm0
    movsd A_SIN, xmm1
    ; dx2 = (x1 - x2) / 2, dy2 = (y1 - y2) / 2
    movsd xmm2, A_X1
    subsd xmm2, [nums + 24]
    mulsd xmm2, [d_half]
    movsd xmm3, A_Y1
    subsd xmm3, [nums + 32]
    mulsd xmm3, [d_half]
    ; x1p = cos dx2 + sin dy2 ; y1p = -sin dx2 + cos dy2
    movsd xmm4, xmm2
    mulsd xmm4, A_COS
    movsd xmm5, xmm3
    mulsd xmm5, A_SIN
    addsd xmm4, xmm5
    movsd A_X1P, xmm4
    movsd xmm4, xmm3
    mulsd xmm4, A_COS
    movsd xmm5, xmm2
    mulsd xmm5, A_SIN
    subsd xmm4, xmm5
    movsd A_Y1P, xmm4
    ; lambda = x1p^2/rx^2 + y1p^2/ry^2: se > 1 si allargano i raggi
    movsd xmm0, A_X1P
    mulsd xmm0, xmm0
    movsd xmm1, A_RX
    mulsd xmm1, xmm1
    divsd xmm0, xmm1
    movsd xmm2, A_Y1P
    mulsd xmm2, xmm2
    movsd xmm1, A_RY
    mulsd xmm1, xmm1
    divsd xmm2, xmm1
    addsd xmm0, xmm2
    ucomisd xmm0, [d_one]
    jbe .lok
    sqrtsd xmm0, xmm0
    movsd xmm1, A_RX
    mulsd xmm1, xmm0
    movsd A_RX, xmm1
    movsd xmm1, A_RY
    mulsd xmm1, xmm0
    movsd A_RY, xmm1
.lok:
    ; coef = sqrt(max(0, (rx2 ry2 - rx2 y1p2 - ry2 x1p2) / (rx2 y1p2 + ry2 x1p2)))
    movsd xmm0, A_RX
    mulsd xmm0, xmm0            ; rx2
    movsd xmm1, A_RY
    mulsd xmm1, xmm1            ; ry2
    movsd xmm2, A_Y1P
    mulsd xmm2, xmm2
    mulsd xmm2, xmm0            ; rx2 y1p2
    movsd xmm3, A_X1P
    mulsd xmm3, xmm3
    mulsd xmm3, xmm1            ; ry2 x1p2
    movsd xmm4, xmm0
    mulsd xmm4, xmm1
    subsd xmm4, xmm2
    subsd xmm4, xmm3            ; num
    addsd xmm2, xmm3            ; den
    xorpd xmm5, xmm5
    ucomisd xmm2, xmm5
    je .c0
    divsd xmm4, xmm2
    maxsd xmm4, xmm5
    sqrtsd xmm5, xmm4
.c0:
    mov eax, A_LA
    cmp eax, A_SW
    jne .cs
    xorpd xmm4, xmm4
    subsd xmm4, xmm5
    movsd xmm5, xmm4
.cs:
    ; cxp = coef rx y1p / ry ; cyp = -coef ry x1p / rx
    movsd xmm0, xmm5
    mulsd xmm0, A_RX
    mulsd xmm0, A_Y1P
    divsd xmm0, A_RY
    movsd A_CXP, xmm0
    xorpd xmm0, xmm0
    subsd xmm0, xmm5
    mulsd xmm0, A_RY
    mulsd xmm0, A_X1P
    divsd xmm0, A_RX
    movsd A_CYP, xmm0
    ; cx = cos cxp - sin cyp + (x1 + x2) / 2 ; cy = sin cxp + cos cyp + (y1 + y2) / 2
    movsd xmm0, A_CXP
    mulsd xmm0, A_COS
    movsd xmm1, A_CYP
    mulsd xmm1, A_SIN
    subsd xmm0, xmm1
    movsd xmm1, A_X1
    addsd xmm1, [nums + 24]
    mulsd xmm1, [d_half]
    addsd xmm0, xmm1
    movsd A_CX, xmm0
    movsd xmm0, A_CXP
    mulsd xmm0, A_SIN
    movsd xmm1, A_CYP
    mulsd xmm1, A_COS
    addsd xmm0, xmm1
    movsd xmm1, A_Y1
    addsd xmm1, [nums + 32]
    mulsd xmm1, [d_half]
    addsd xmm0, xmm1
    movsd A_CY, xmm0
    ; t1 = atan2((y1p - cyp)/ry, (x1p - cxp)/rx)
    movsd xmm0, A_Y1P
    subsd xmm0, A_CYP
    divsd xmm0, A_RY
    movsd xmm1, A_X1P
    subsd xmm1, A_CXP
    divsd xmm1, A_RX
    call atan2
    movsd A_T1, xmm0
    ; t2 = atan2((-y1p - cyp)/ry, (-x1p - cxp)/rx)
    xorpd xmm0, xmm0
    subsd xmm0, A_Y1P
    subsd xmm0, A_CYP
    divsd xmm0, A_RY
    xorpd xmm1, xmm1
    subsd xmm1, A_X1P
    subsd xmm1, A_CXP
    divsd xmm1, A_RX
    call atan2
    subsd xmm0, A_T1            ; dt
    xorpd xmm1, xmm1
    cmp dword A_SW, 0
    jne .sw1
    ucomisd xmm0, xmm1
    jbe .dtok
    subsd xmm0, [d_2pi]
    jmp .dtok
.sw1:
    ucomisd xmm0, xmm1
    jae .dtok
    addsd xmm0, [d_2pi]
.dtok:
    movsd A_DT, xmm0
    ; segmenti: 4 + |dt| * 6
    andpd xmm0, [d_abs]
    mulsd xmm0, [d_six]
    cvttsd2si ebx, xmm0
    add ebx, 4
    cmp ebx, 64
    jbe .nseg
    mov ebx, 64
.nseg:
    mov [rsp + 120], ebx
    mov ebx, 1
.seg:
    cmp ebx, [rsp + 120]
    ja .last
    cvtsi2sd xmm0, ebx
    cvtsi2sd xmm1, dword [rsp + 120]
    divsd xmm0, xmm1
    mulsd xmm0, A_DT
    addsd xmm0, A_T1
    call sincos                 ; xmm0 = cos t, xmm1 = sin t
    mulsd xmm0, A_RX            ; rx cos t
    mulsd xmm1, A_RY            ; ry sin t
    ; x = cx + rx cos t cos - ry sin t sin ; y = cy + rx cos t sin + ry sin t cos
    movsd xmm2, xmm0
    mulsd xmm2, A_COS
    movsd xmm3, xmm1
    mulsd xmm3, A_SIN
    subsd xmm2, xmm3
    addsd xmm2, A_CX
    mulsd xmm0, A_SIN
    mulsd xmm1, A_COS
    addsd xmm1, xmm0
    addsd xmm1, A_CY
    movsd xmm0, xmm2
    call line_to
    inc ebx
    jmp .seg
.last:
.line:
    movsd xmm0, [nums + 24]     ; si arriva esattamente al punto finale
    movsd xmm1, [nums + 32]
    call line_to
    movsd xmm0, [px_]
    movsd [qx_], xmm0
    movsd xmm0, [py_]
    movsd [qy_], xmm0
    add rsp, 128
    pop rbx
    ret

; shape_rect: rdi = <rect> (anche angoli arrotondati rx/ry, con 4 archi di Bezier)
shape_rect:
    push rbx
    mov rbx, rdi
    lea rsi, [a_x]
    call attr_dbl
    movsd [tmpd + 0], xmm0
    mov rdi, rbx
    lea rsi, [a_y]
    call attr_dbl
    movsd [tmpd + 8], xmm0
    mov rdi, rbx
    lea rsi, [a_w]
    call attr_dbl
    movsd [tmpd + 16], xmm0
    mov rdi, rbx
    lea rsi, [a_h]
    call attr_dbl
    movsd [tmpd + 24], xmm0
    xorpd xmm1, xmm1
    ucomisd xmm0, xmm1
    jbe .r
    movsd xmm0, [tmpd + 16]
    ucomisd xmm0, xmm1
    jbe .r
    mov rdi, rbx
    lea rsi, [a_rx]
    call attr_dbl
    movsd [tmpd + 32], xmm0
    mov rdi, rbx
    lea rsi, [a_ry]
    call attr_dbl
    movsd [tmpd + 40], xmm0
    xorpd xmm1, xmm1            ; uno solo dei due: vale per entrambi
    movsd xmm0, [tmpd + 32]
    ucomisd xmm0, xmm1
    ja .r1
    movsd xmm0, [tmpd + 40]
    movsd [tmpd + 32], xmm0
.r1:
    movsd xmm0, [tmpd + 40]
    ucomisd xmm0, xmm1
    ja .r2
    movsd xmm0, [tmpd + 32]
    movsd [tmpd + 40], xmm0
.r2:
    movsd xmm0, [tmpd + 16]     ; al massimo meta' dei lati
    mulsd xmm0, [d_half]
    minsd xmm0, [tmpd + 32]
    movsd [tmpd + 32], xmm0
    movsd xmm0, [tmpd + 24]
    mulsd xmm0, [d_half]
    minsd xmm0, [tmpd + 40]
    movsd [tmpd + 40], xmm0
    ; come path: M x+rx,y H x+w-rx A ... V ... (gli archi con arc())
    movsd xmm0, [tmpd]
    addsd xmm0, [tmpd + 32]
    movsd xmm1, [tmpd + 8]
    call move_to
    movsd xmm0, [tmpd]          ; lato alto
    addsd xmm0, [tmpd + 16]
    subsd xmm0, [tmpd + 32]
    movsd xmm1, [tmpd + 8]
    call line_to
    movsd xmm0, [tmpd]          ; angolo: fino a (x+w, y+ry)
    addsd xmm0, [tmpd + 16]
    movsd xmm1, [tmpd + 8]
    addsd xmm1, [tmpd + 40]
    call rect_corner
    movsd xmm0, [tmpd]
    addsd xmm0, [tmpd + 16]
    movsd xmm1, [tmpd + 8]
    addsd xmm1, [tmpd + 24]
    subsd xmm1, [tmpd + 40]
    call line_to
    movsd xmm0, [tmpd]
    addsd xmm0, [tmpd + 16]
    subsd xmm0, [tmpd + 32]
    movsd xmm1, [tmpd + 8]
    addsd xmm1, [tmpd + 24]
    call rect_corner
    movsd xmm0, [tmpd]
    addsd xmm0, [tmpd + 32]
    movsd xmm1, [tmpd + 8]
    addsd xmm1, [tmpd + 24]
    call line_to
    movsd xmm0, [tmpd]
    movsd xmm1, [tmpd + 8]
    addsd xmm1, [tmpd + 24]
    subsd xmm1, [tmpd + 40]
    call rect_corner
    movsd xmm0, [tmpd]
    movsd xmm1, [tmpd + 8]
    addsd xmm1, [tmpd + 40]
    call line_to
    movsd xmm0, [tmpd]
    addsd xmm0, [tmpd + 32]
    movsd xmm1, [tmpd + 8]
    call rect_corner
.r:
    pop rbx
    ret

; rect_corner: arco d'angolo (raggi tmpd+32/40) fino a xmm0, xmm1
rect_corner:
    movsd [tmpd + 48], xmm0
    movsd [tmpd + 56], xmm1
    xorpd xmm2, xmm2
    movsd xmm3, [tmpd + 32]
    ucomisd xmm3, xmm2
    jbe .line
    movsd [nums + 24], xmm0     ; arc() vuole nums e tmpd+88/92 (e usa tmpd+72..80)
    movsd [nums + 32], xmm1
    movsd [nums], xmm3
    movsd xmm3, [tmpd + 40]
    movsd [nums + 8], xmm3
    movsd [nums + 16], xmm2
    mov dword [tmpd + 88], 0
    mov dword [tmpd + 92], 1
    jmp arc
.line:
    jmp line_to

; shape_circle: rdi = <circle> o <ellipse>
shape_circle:
    push rbx
    mov rbx, rdi
    lea rsi, [a_cx]
    call attr_dbl
    movsd [tmpd], xmm0
    mov rdi, rbx
    lea rsi, [a_cy]
    call attr_dbl
    movsd [tmpd + 8], xmm0
    mov rdi, rbx
    lea rsi, [a_r]
    call attr_dbl
    movsd [tmpd + 16], xmm0
    movsd [tmpd + 24], xmm0
    xorpd xmm1, xmm1
    ucomisd xmm0, xmm1
    ja .have
    mov rdi, rbx                ; ellisse: rx, ry
    lea rsi, [a_rx]
    call attr_dbl
    movsd [tmpd + 16], xmm0
    mov rdi, rbx
    lea rsi, [a_ry]
    call attr_dbl
    movsd [tmpd + 24], xmm0
    xorpd xmm1, xmm1
    ucomisd xmm0, xmm1
    jbe .r
    movsd xmm0, [tmpd + 16]
    ucomisd xmm0, xmm1
    jbe .r
.have:
    ; due semiarchi: da (cx+rx, cy) a (cx-rx, cy) e ritorno
    movsd xmm0, [tmpd]
    addsd xmm0, [tmpd + 16]
    movsd xmm1, [tmpd + 8]
    call move_to
    xor ebx, ebx
.half:
    movsd xmm0, [tmpd + 16]
    movsd [nums], xmm0
    movsd xmm0, [tmpd + 24]
    movsd [nums + 8], xmm0
    xorpd xmm0, xmm0
    movsd [nums + 16], xmm0
    movsd xmm0, [tmpd]
    test ebx, ebx
    jnz .h2
    subsd xmm0, [tmpd + 16]
    jmp .h3
.h2:
    addsd xmm0, [tmpd + 16]
.h3:
    movsd [nums + 24], xmm0
    movsd xmm0, [tmpd + 8]
    movsd [nums + 32], xmm0
    mov dword [tmpd + 88], 0
    mov dword [tmpd + 92], 1
    call arc
    inc ebx
    cmp ebx, 2
    jb .half
.r:
    pop rbx
    ret

; shape_poly: rdi = <polygon>/<polyline> (riempito chiuso, come vuole SVG per fill)
shape_poly:
    push rbx
    push r13
    lea rsi, [a_points]
    call get_attr
    test rax, rax
    jz .r
    mov rsi, rax
    lea r13, [rax + rdx]
    xor ebx, ebx
.l:
    mov rdx, r13
    call svg_num
    jc .r
    movsd [tmpd + 48], xmm0
    mov rdx, r13
    call svg_num
    jc .r
    movsd xmm1, xmm0
    movsd xmm0, [tmpd + 48]
    test ebx, ebx
    jnz .ln
    call move_to
    inc ebx
    jmp .l
.ln:
    call line_to
    jmp .l
.r:
    pop r13
    pop rbx
    ret

; ---------------------------------------------------------------------------
;  Riempimento
; fill_edges: edi = colore (byte alto = trasparenza, come nei colori CSS): riempie gli spigoli in sv_buf
fill_edges:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 64
    mov [rsp], edi
    mov eax, edi                ; alfa del colore (0..255)
    shr eax, 24
    mov ecx, 255
    sub ecx, eax
    mov [rsp + 4], ecx
    ; righe toccate dagli spigoli
    lea rsi, [edges]
    mov ecx, [ed_n]
    movsd xmm6, [d_zero]
    cvtsi2sd xmm7, dword [sv_h]
    movsd xmm4, xmm7            ; ymin
    movsd xmm5, xmm6            ; ymax
.yr:
    test ecx, ecx
    jz .yrd
    movsd xmm0, [rsi + 8]
    minsd xmm4, xmm0
    maxsd xmm5, xmm0
    movsd xmm0, [rsi + 24]
    minsd xmm4, xmm0
    maxsd xmm5, xmm0
    add rsi, 32
    dec ecx
    jmp .yr
.yrd:
    maxsd xmm4, xmm6
    minsd xmm5, xmm7
    cvttsd2si r12d, xmm4        ; prima riga
    cvttsd2si eax, xmm5
    inc eax
    cmp eax, [sv_h]
    jle .y2
    mov eax, [sv_h]
.y2:
    mov [rsp + 8], eax          ; dopo l'ultima
.row:
    cmp r12d, [rsp + 8]
    jge .done
    xor r13d, r13d              ; sottoriga
.sub:
    cmp r13d, 4
    jae .emit
    ; y = riga + (sottoriga + 0.5) / 4
    cvtsi2sd xmm0, r13d
    addsd xmm0, [d_half]
    mulsd xmm0, [d_quart]
    cvtsi2sd xmm1, r12d
    addsd xmm0, xmm1
    movsd [rsp + 16], xmm0
    ; incroci
    xor r14d, r14d
    lea rsi, [edges]
    mov ecx, [ed_n]
.ec:
    test ecx, ecx
    jz .sort
    movsd xmm1, [rsi + 8]       ; y0
    movsd xmm2, [rsi + 24]      ; y1
    mov eax, 1
    ucomisd xmm1, xmm2
    jb .up
    movsd xmm3, xmm1            ; scambio: y0 < y1, verso -1
    movsd xmm1, xmm2
    movsd xmm2, xmm3
    mov eax, -1
.up:
    ucomisd xmm0, xmm1          ; y0 <= y < y1
    jb .en
    ucomisd xmm0, xmm2
    jae .en
    cmp r14d, XS_MAX
    jae .en
    ; x = x0 + (y - Y0) (x1 - x0) / (Y1 - Y0) con i punti originali
    movsd xmm1, [rsi + 8]
    movsd xmm2, [rsi + 24]
    movsd xmm3, xmm0
    subsd xmm3, xmm1
    subsd xmm2, xmm1
    divsd xmm3, xmm2
    movsd xmm1, [rsi + 16]
    subsd xmm1, [rsi]
    mulsd xmm3, xmm1
    addsd xmm3, [rsi]
    lea rdx, [xs]
    movsd [rdx + r14 * 8], xmm3
    lea rdx, [xd]
    mov [rdx + r14 * 4], eax
    inc r14d
.en:
    add rsi, 32
    dec ecx
    jmp .ec
.sort:                          ; per inserzione (pochi incroci)
    mov ecx, 1
.so:
    cmp ecx, r14d
    jae .span
    lea rdx, [xs]
    movsd xmm1, [rdx + rcx * 8]
    lea rdx, [xd]
    mov eax, [rdx + rcx * 4]
    mov edx, ecx
.si:
    test edx, edx
    jz .sp
    lea r8, [xs]
    movsd xmm2, [r8 + rdx * 8 - 8]
    ucomisd xmm2, xmm1
    jbe .sp
    movsd [r8 + rdx * 8], xmm2
    lea r8, [xd]
    mov r9d, [r8 + rdx * 4 - 4]
    mov [r8 + rdx * 4], r9d
    dec edx
    jmp .si
.sp:
    lea r8, [xs]
    movsd [r8 + rdx * 8], xmm1
    lea r8, [xd]
    mov [r8 + rdx * 4], eax
    inc ecx
    jmp .so
.span:                          ; regola nonzero (o pari-dispari): copertura dei tratti pieni
    xor ecx, ecx                ; indice
    xor ebx, ebx                ; avvolgimento
.sl:
    lea eax, [ecx + 1]
    cmp eax, r14d
    jae .subn
    lea rdx, [xd]
    add ebx, [rdx + rcx * 4]
    mov eax, ebx
    cmp dword [sv_evenodd], 0
    je .nz
    and eax, 1
.nz:
    test eax, eax
    jz .sn
    lea rdx, [xs]
    movsd xmm1, [rdx + rcx * 8]
    movsd xmm2, [rdx + rcx * 8 + 8]
    push rcx
    call add_span
    pop rcx
.sn:
    inc ecx
    jmp .sl
.subn:
    inc r13d
    jmp .sub
.emit:                          ; la riga: colore con alfa = copertura, sopra quel che c'e'
    xor ecx, ecx
    mov r15, [sv_buf]
    mov eax, r12d
    imul eax, [sv_w]
    lea r15, [r15 + rax * 4]
.ep:
    cmp ecx, [sv_w]
    jae .rown
    lea rdx, [cov]
    movsd xmm0, [rdx + rcx * 8]
    xorpd xmm1, xmm1
    movsd [rdx + rcx * 8], xmm1
    ucomisd xmm0, xmm1
    jbe .epn
    minsd xmm0, [d_one]
    cvtsi2sd xmm1, dword [rsp + 4]
    mulsd xmm0, xmm1
    cvtsd2si eax, xmm0          ; alfa della sorgente 0..255
    test eax, eax
    jz .epn
    push rcx
    mov edi, [rsp + 8]          ; colore (rsp + 0 prima del push)
    mov esi, eax
    lea rdx, [r15 + rcx * 4]
    call blend
    pop rcx
.epn:
    inc ecx
    jmp .ep
.rown:
    inc r12d
    jmp .row
.done:
    add rsp, 64
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; add_span: xmm1 = da, xmm2 = a (pixel, anche frazionari): cov += quota coperta * 1/4
add_span:
    xorpd xmm3, xmm3
    maxsd xmm1, xmm3
    cvtsi2sd xmm4, dword [sv_w]
    minsd xmm2, xmm4
    ucomisd xmm2, xmm1
    jbe .r
    cvttsd2si eax, xmm1         ; primo pixel
    cvttsd2si edx, xmm2         ; ultimo
    lea r8, [cov]
    cmp eax, edx
    jne .multi
    cmp eax, [sv_w]
    jae .r
    subsd xmm2, xmm1
    mulsd xmm2, [d_quart]
    addsd xmm2, [r8 + rax * 8]
    movsd [r8 + rax * 8], xmm2
    ret
.multi:
    cvtsi2sd xmm5, eax          ; primo: da x a x0 + 1
    addsd xmm5, [d_one]
    subsd xmm5, xmm1
    mulsd xmm5, [d_quart]
    addsd xmm5, [r8 + rax * 8]
    movsd [r8 + rax * 8], xmm5
    movsd xmm6, [d_quart]
    inc eax
.mid:
    cmp eax, edx
    jae .last
    movsd xmm5, [r8 + rax * 8]
    addsd xmm5, xmm6
    movsd [r8 + rax * 8], xmm5
    inc eax
    jmp .mid
.last:
    cmp edx, [sv_w]
    jae .r
    cvtsi2sd xmm5, edx
    subsd xmm2, xmm5
    mulsd xmm2, [d_quart]
    addsd xmm2, [r8 + rdx * 8]
    movsd [r8 + rdx * 8], xmm2
.r:
    ret

; blend: edi = colore (RGB), esi = alfa 0..255, rdx = pixel ARGB: sorgente sopra (alfa non premoltiplicata)
blend:
    mov eax, [rdx]
    mov r8d, eax
    shr r8d, 24                 ; alfa sotto
    test r8d, r8d
    jnz .mix
    and edi, 0xFFFFFF           ; sotto non c'e' nulla: il colore con la sua alfa
    shl esi, 24
    or edi, esi
    mov [rdx], edi
    ret
.mix:
    ; ao = as + ad (255 - as) / 255 ; c = (cs as + cd ad (255 - as) / 255) / ao
    mov r9d, 255
    sub r9d, esi
    imul r9d, r8d
    imul r9d, 257               ; / 255 circa: (x * 257 + 257) >> 16
    add r9d, 257
    shr r9d, 16                 ; ad (255 - as) / 255
    lea r10d, [rsi + r9]        ; ao
    test r10d, r10d
    jz .r
    push rbx
    push r12
    xor r12d, r12d
    mov ecx, 16
.ch:
    mov ebx, edi
    shr ebx, cl
    and ebx, 0xFF
    imul ebx, esi
    mov r11d, eax
    shr r11d, cl
    and r11d, 0xFF
    imul r11d, r9d
    add ebx, r11d
    push rax
    push rdx
    mov eax, ebx
    xor edx, edx
    div r10d
    pop rdx
    shl eax, cl
    or r12d, eax
    pop rax
    sub ecx, 8
    jns .ch
    cmp r10d, 255
    jbe .a
    mov r10d, 255
.a:
    shl r10d, 24
    or r12d, r10d
    mov [rdx], r12d
    pop r12
    pop rbx
.r:
    ret
