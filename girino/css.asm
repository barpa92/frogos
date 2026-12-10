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
extern out_str, out_cstr, out_char, out_num, out_flush

R_NEXT      equ 0
R_SEL       equ 8
R_SLEN      equ 16
R_DECL      equ 24
R_DLEN      equ 32
R_SPEC      equ 40              ; dword
R_KIND      equ 44              ; dword: 0 normale, 1 :host..., 2 ::slotted(...) (solo nei fogli ombra)
R_SCOPE     equ 48              ; shadow root del foglio (0 = documento)
R_LAST      equ 56              ; inizio dell'ultimo pezzo del selettore (quello dell'elemento)
R_KTYPE     equ 64              ; dword: chiave dell'ultimo pezzo: 0 nessuna, 1 #id, 2 .classe, 3 tag
R_KHASH     equ 68              ; dword: hash della chiave (FNV-1a; il tag in minuscolo)
R_INEXT     equ 72              ; prossima regola dello stesso posto dell'indice (css_ix_build)
R_SEQ       equ 80              ; dword: posizione nella cascata
R_PE        equ 84              ; dword: 0 elemento, 1 ::before, 2 ::after
R_OWNM      equ 88              ; chiavi che l'elemento deve avere, 64 bit (selfast.inc)
R_ANC       equ 96              ; 6 dword: chiavi che devono stare in un avo (0 = fine)
R_DYN       equ 120             ; dword: 1 = da riprovare a ogni stile (:has, :empty, [style], [class])
R_SIZEOF    equ 128
IX_N        equ 8192            ; posti dell'indice delle regole; il posto IX_N e' per quelle senza chiave
SPEC_N      equ 1024            ; specificita' con l'ultima regola nota (spec_tail)

CV_SLOTS    equ 4096            ; variabili CSS (--nome: valore): hash aperto
CV_SIZE     equ 32              ; hash (dword), lunghezza nome (dword), nome, valore, lunghezza valore

section .bss
cv_tab:     resb CV_SLOTS * CV_SIZE
cv_buf:     resb 4096           ; css_subst: valore in costruzione
SN_MAXC     equ 64
sn_idh:     resd 1              ; sn_keys: hash dell'id, del tag e delle classi dell'elemento
sn_hasid:   resd 1
sn_tagh:    resd 1
sn_ncls:    resd 1
sn_ncur:    resd 1              ; liste di candidate aperte (-1: si scorrono tutte le regole)
sn_cur:     resq SN_MAXC + 4    ; testa di ciascuna
ix_head:    resq IX_N + 1
ix_tail:    resq IX_N + 1
spec_tail:  resq SPEC_N         ; ultima regola di ogni specificita': l'inserimento non scorre la lista
ix_ok:      resb 8              ; 1 = l'indice corrisponde alle regole
sn_cls:     resd SN_MAXC
css_pct100: resd 1              ; css_len: l'ultima percentuale x 100
ar_pe:      resd 1              ; add_rules: pseudo-elemento del selettore
sn_pe:      resd 1              ; style_node: 0 l'elemento, 1 il suo ::before, 2 ::after
sn_pemask:  resd 1              ; pseudo-elementi con regole che possono riguardare l'elemento
pe_has:     resd 1              ; content visto (non none)
pe_len:     resd 1
pe_text:    resq 1
pe_el:      resq 1              ; elemento di cui si calcola lo pseudo-elemento (attr())
pe_list:    resq 1              ; nodi inseriti, l'ultimo per primo (N_HANDLERS)
css_cs_buf: resb S_SIZEOF       ; css_computed: lo stile calcolato al volo
css_cs_txt: resb 512            ; css_cs_text: i suoi numeri
css_pcolor: resd 1              ; colore del genitore dell'elemento in corso (color: inherit)
css_pfs:    resd 1              ; corpo del genitore (font-size in em e %)

section .data
extern put_utf8
global pe_remove
global view_w, media_h, css_gen, css_dbg_sel, css_dbg_len, css_dbg_on
rules:      dq 0
css_dbg_sel: dq 0               ; GIRINO_STYLE=selettore (sviluppo): la cascata degli elementi che lo
css_dbg_len: dq 0               ; soddisfano, stampata nell'ultima impaginazione (--run/--runshot)
css_dbg_on: dq 0
css_into:   dq 0                ; style_node scrive qui (non in N_STYLE): getComputedStyle
css_gen:    dd 1                ; generazione dell'impaginazione (S_GEN)
css_scope:  dq 0                ; shadow root dei fogli che si stanno aggiungendo (0 = documento)
sh_cur:     dq 0                ; shadow root della regola che si confronta (per :host)
dyn_ptr:    dq 0
view_w:     dd 800              ; larghezza della finestra (per % e vw)
media_h:     dd 600              ; altezza (per le media query)

section .rodata
s_dbgst:    db "  style=", 0
s_dbgnn:    db "?"
s_dbgr:     db "  regola k=", 0
s_dbgob:    db " { ", 0
s_dbgcb:    db " }", 10, 0
s_dbgv:     db "  => display=", 0
s_dbgf:     db " flags=", 0
s_dbgp:     db " pos=", 0
s_dbgwh:    db " w/h=", 0
s_dbgbg:    db " bg=", 0
s_dbgz:     db " z=", 0
s_rel:      db "rel", 0
s_media:    db "media", 0
s_atmedia:  db "@media", 0
s_atlayer:  db "@layer", 0
s_atsupp:   db "@supports", 0
k_nosupp:   db "not ", 0, "not(", 0, "color-mix", 0, "lab(", 0, "lch(", 0, "oklch", 0, "oklab", 0, "selector(", 0
            db "backdrop", 0, "mask", 0, "anchor", 0, "container", 0, "subgrid", 0, "field-sizing", 0
            db "view-transition", 0, "timeline", 0, "text-wrap", 0, "hanging", 0, "initial-letter", 0
            db "-webkit-", 0, "-moz-", 0, "font-tech", 0, "font-format", 0, "height:1dvh", 0, "dvh", 0, "svh", 0
            db "lvh", 0, "corner-shape", 0, "interpolate", 0, "@", 0, "contain", 0, "overflow:clip", 0, 0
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
    db "flex-direction", 0, "flex-wrap", 0, "flex-flow", 0
    db "line-height", 0, "font", 0, "min-width", 0, "min-height", 0, "max-height", 0
    db "flex", 0, "flex-grow", 0, "flex-shrink", 0, "flex-basis", 0, "justify-content", 0
    db "align-items", 0, "align-self", 0, "align-content", 0, "place-items", 0, "place-content", 0
    db "gap", 0, "grid-gap", 0, "row-gap", 0, "column-gap", 0, "grid-row-gap", 0, "grid-column-gap", 0
    db "order", 0, "box-sizing", 0, "overflow", 0, "overflow-x", 0, "overflow-y", 0
    db "border-radius", 0, "grid-template-columns", 0, "grid-column", 0, "grid-column-start", 0
    db "grid-column-end", 0, "inset-inline", 0, "inset-block", 0, "vertical-align", 0, "z-index", 0
    db "content", 0, "aspect-ratio", 0, "transform", 0, "translate", 0, 0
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
    dq p_lh, p_font, p_minw, p_minh, p_maxh
    dq p_flex, p_grow, p_shrink, p_basis, p_justify
    dq p_aitems, p_aself, p_acontent, p_pitems, p_pcontent
    dq p_gap, p_gap, p_rgap, p_cgap, p_rgap, p_cgap
    dq p_order, p_boxs, p_over, p_overx, p_overy
    dq p_radius, p_gridcols, p_gcol, p_gcs
    dq p_gce, p_inset_i, p_inset_b, p_valign, p_zindex
    dq p_content, p_aspect, p_transform, p_translate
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
k_normal_c: db "normal", 0
k_attr_c:   db "attr", 0
k_pebefore: db "before", 0
k_peafter:  db "after", 0
k_star:     db "*", 0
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
k_igrid:    db "inline-grid", 0
k_contents: db "contents", 0
k_rowrev:   db "row-reverse", 0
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
k_host:     db "host", 0
k_slotted:  db "slotted", 0
a_checked_c: db "checked", 0
a_disabled_c: db "disabled", 0
k_only:     db "only-child", 0
k_has:      db "has", 0
k_class:    db "class", 0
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
k_lenkw:    db "none", 0, "max-content", 0, "min-content", 0, "fit-content", 0, "content", 0
            db "initial", 0, "unset", 0, "revert", 0, "-webkit-fill-available", 0, "stretch", 0, 0
k_jc:       db "flex-start", 0, JC_START, "start", 0, JC_START, "left", 0, JC_START, "normal", 0, JC_START
            db "flex-end", 0, JC_END, "end", 0, JC_END, "right", 0, JC_END, "center", 0, JC_CENTER
            db "space-between", 0, JC_BETWEEN, "space-around", 0, JC_AROUND, "space-evenly", 0, JC_EVENLY
            db "stretch", 0, JC_START + 8, 0
k_al:       db "stretch", 0, AL_STRETCH, "normal", 0, AL_STRETCH, "flex-start", 0, AL_START
            db "start", 0, AL_START, "self-start", 0, AL_START, "flex-end", 0, AL_END, "end", 0, AL_END
            db "self-end", 0, AL_END, "center", 0, AL_CENTER, "baseline", 0, AL_BASE, 0
k_borderbox: db "border-box", 0
k_valign:   db "top", 0, 1, "text-top", 0, 1, "middle", 0, 2, "bottom", 0, 3, "text-bottom", 0, 3, 0
k_ws:       db "normal", 0, 0, "pre", 0, WS_PRE, "nowrap", 0, WS_NOWRAP, "pre-wrap", 0, WS_LINES
            db "pre-line", 0, WS_LINES, "break-spaces", 0, WS_LINES, "initial", 0, 0, 0
k_visible:  db "visible", 0
k_span:     db "span", 0
k_pfun:     db "is", 0, PF_IS, "where", 0, PF_IS, "matches", 0, PF_IS, "-webkit-any", 0, PF_IS
            db "-moz-any", 0, PF_IS, "has", 0, PF_HAS, "nth-child", 0, PF_NTH
            db "nth-last-child", 0, PF_NTHL, "nth-of-type", 0, PF_NTT, "nth-last-of-type", 0, PF_NTTL
            db "lang", 0, PF_FALSE, "dir", 0, PF_TRUE, "host-context", 0, PF_FALSE, 0
k_ptype:    db "first-of-type", 0, PT_FIRST, "last-of-type", 0, PT_LAST, "only-of-type", 0, PT_ONLY
            db "defined", 0, PT_TRUE, "any-link", 0, PT_FALSE, "required", 0, PT_FALSE
            db "placeholder-shown", 0, PT_FALSE, "invalid", 0, PT_FALSE, "valid", 0, PT_TRUE
            db "read-write", 0, PT_FALSE, "read-only", 0, PT_TRUE, "optional", 0, PT_TRUE
            db "scope", 0, PT_FALSE, "-webkit-autofill", 0, PT_FALSE, "autofill", 0, PT_FALSE, 0
fs_kw:      db "xx-small", 0, 9, "x-small", 0, 10, "small", 0, 13, "medium", 0, 16, "large", 0, 18
            db "x-large", 0, 24, "xx-large", 0, 32, "xxx-large", 0, 48, "smaller", 0, 1, "larger", 0, 2, 0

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
    db T_H1, B(S_DISPLAY, D_BLOCK), B(S_SCALE, 32), B(S_BOLD, 1), D(S_MT, 21), D(S_MB, 21), 0xFF
    db T_H2, B(S_DISPLAY, D_BLOCK), B(S_SCALE, 24), B(S_BOLD, 1), D(S_MT, 20), D(S_MB, 20), 0xFF
    db T_H3, B(S_DISPLAY, D_BLOCK), B(S_SCALE, 19), B(S_BOLD, 1), D(S_MT, 19), D(S_MB, 19), 0xFF
    db T_H4, B(S_DISPLAY, D_BLOCK), B(S_BOLD, 1), D(S_MT, 21), D(S_MB, 21), 0xFF
    db T_H5, B(S_DISPLAY, D_BLOCK), B(S_SCALE, 13), B(S_BOLD, 1), D(S_MT, 22), D(S_MB, 22), 0xFF
    db T_H6, B(S_DISPLAY, D_BLOCK), B(S_SCALE, 11), B(S_BOLD, 1), D(S_MT, 25), D(S_MB, 25), 0xFF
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
    db T_SMALL, B(S_SCALE, 13), 0xFF
    db T_BIG, B(S_SCALE, 19), 0xFF
    db T_SUP, B(S_SCALE, 13), 0xFF
    db T_SUB, B(S_SCALE, 13), 0xFF
    db T_CODE, B(S_SCALE, 13), 0xFF
    db T_KBD, B(S_SCALE, 13), 0xFF
    db T_TT, B(S_SCALE, 13), 0xFF
    db T_STRONG, B(S_BOLD, 1), 0xFF
    db T_I, B(S_ITALIC, 1), 0xFF
    db T_EM, B(S_ITALIC, 1), 0xFF
    db T_U, B(S_UNDER, 1), 0xFF
    db T_INS, B(S_UNDER, 1), 0xFF
    db T_A, 0xFF
    db T_MARK, D(S_BG, 0xFFFF00), 0xFF
    db T_IMG, B(S_DISPLAY, D_IBLOCK), 0xFF
    db T_BUTTON, B(S_DISPLAY, D_IBLOCK), B(S_ALIGN, 1), 0xFF
    db T_INPUT, B(S_DISPLAY, D_IBLOCK), D(S_BW, 1), D(S_BCOLOR, 0x707070), 0xFF
    db T_SELECT, B(S_DISPLAY, D_IBLOCK), D(S_BW, 1), D(S_BCOLOR, 0x707070), 0xFF
    db T_TEXTAREA, B(S_DISPLAY, D_IBLOCK), D(S_BW, 1), D(S_BCOLOR, 0x707070), 0xFF
    db T_IFRAME, B(S_DISPLAY, D_IBLOCK), 0xFF
    db T_SVG, B(S_DISPLAY, D_IBLOCK), 0xFF
    db T_CANVAS, B(S_DISPLAY, D_IBLOCK), 0xFF
    db T_VIDEO, B(S_DISPLAY, D_IBLOCK), 0xFF
    db T_AUDIO, B(S_DISPLAY, D_NONE), 0xFF
    db 0

section .text
global media_ok
global css_scope
global css_reset, css_add_sheet, style_tree, style_node, apply_decls, css_color

css_reset:
    mov qword [rules], 0
    mov byte [ix_ok], 0
    call sel_names0
    lea rdi, [spec_tail]
    mov ecx, SPEC_N
    xor eax, eax
    rep stosq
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

%include "calc.inc"

; css_len: rsi = inizio, rcx = fine del pezzo -> eax = px, AUTO o PCT | n;
; CF = 1 se non e' una lunghezza. r9d = corpo del testo in px (per em). Tiene rsi, rcx, rdx.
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
    cmp byte [r11 - 1], ')'     ; calc(), min(), max(), clamp()
    jne .plain
    call css_calc
    jmp .out
.plain:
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
    mov [css_pct100], eax
    mov ecx, 100
    div ecx
    or eax, PCT
    jmp .signed
.em:
    imul eax, r9d               ; r9d = corpo in px
    jmp .px
.em16:
    shl eax, 4
    jmp .px
.ch:
    imul eax, r9d
    shr eax, 1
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
    imul eax, [media_h]
    mov ecx, 100
    div ecx
    xor edx, edx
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

; supports_ok: rsi = condizione di @supports, rdx = lunghezza -> eax = 1 se Girino la considera vera:
; si', salvo negazioni e funzioni che Girino non ha (cosi' vale la regola di riserva, fuori dal blocco)
supports_ok:
    push rbx
    push r12
    lea r12, [rsi + rdx]
    mov rbx, rsi
.l:
    cmp rbx, r12
    jae .yes
    lea r10, [k_nosupp]
.k:
    cmp byte [r10], 0
    je .n
    mov rdi, rbx
    mov rsi, r10
    xor ecx, ecx
.len:
    cmp byte [rsi + rcx], 0
    je .cmp
    inc ecx
    jmp .len
.cmp:
    lea rax, [rbx + rcx]
    cmp rax, r12
    ja .kn
    push r10
    call mq_is
    pop r10
    je .no
.kn:
    inc r10
    cmp byte [r10 - 1], 0
    jne .kn
    jmp .k
.n:
    inc rbx
    jmp .l
.yes:
    mov eax, 1
    jmp .out
.no:
    xor eax, eax
.out:
    pop r12
    pop rbx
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
.at:                            ; @media: il blocco vale se la query e' vera; @layer: sempre;
    xor r15d, r15d              ; @supports: se la condizione sembra possibile per Girino
    lea rax, [r12 + 6]
    cmp rax, r13
    ja .atskip
    mov rdi, r12
    mov ecx, 6
    lea rsi, [s_atmedia]
    call mq_is
    je .atm
    mov r15d, 1
    mov rdi, r12
    mov ecx, 6
    lea rsi, [s_atlayer]
    call mq_is
    je .atm
    lea rax, [r12 + 9]
    cmp rax, r13
    ja .atskip
    mov r15d, 2
    mov rdi, r12
    mov ecx, 9
    lea rsi, [s_atsupp]
    call mq_is
    jne .atskip
    add r12, 3
.atm:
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
    cmp r15d, 1
    je .amok
    cmp r15d, 2
    je .amsup
    call media_ok
    mov r15d, eax
    jmp .amq
.amsup:
    call supports_ok
    mov r15d, eax
    jmp .amq
.amok:
    mov r15d, 1
.amq:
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

; paren_end: rsi = '(', rdx = limite -> rax = la ')' gemella (o il limite)
paren_end:
    xor ecx, ecx
.l:
    cmp rsi, rdx
    jae .e
    mov al, [rsi]
    cmp al, '('
    jne .1
    inc ecx
.1:
    cmp al, ')'
    jne .2
    dec ecx
    jz .e
.2:
    inc rsi
    jmp .l
.e:
    mov rax, rsi
    ret

; rule_kind: rsi..rcx = selettore -> eax = 0, 1 (l'ultimo pezzo comincia con :host), 2 (contiene ::slotted()
rule_kind:
    mov rdx, rcx
    xor r8d, r8d
.b:
    cmp rdx, rsi
    jbe .last
    mov al, [rdx - 1]
    cmp al, ')'
    je .o
    cmp al, ']'
    je .o
    cmp al, '('
    je .c
    cmp al, '['
    je .c
    test r8d, r8d
    jnz .n
    cmp al, ' '
    jbe .last
    cmp al, '>'
    je .last
    cmp al, '+'
    je .last
    cmp al, '~'
    je .last
    jmp .n
.o:
    inc r8d
    jmp .n
.c:
    dec r8d
.n:
    dec rdx
    jmp .b
.last:                          ; rdx..rcx = ultimo pezzo
    mov rax, rcx
    sub rax, rdx
    cmp rax, 5
    jb .s
    cmp dword [rdx], ':hos'
    jne .s
    cmp byte [rdx + 4], 't'
    jne .s
    mov eax, 1
    ret
.s:
    lea rax, [rdx + 10]
    cmp rax, rcx
    ja .z
    cmp word [rdx], '::'
    jne .s1
    cmp dword [rdx + 2], 'slot'
    jne .s1
    mov eax, 2
    ret
.s1:
    inc rdx
    jmp .s
.z:
    xor eax, eax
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
    mov dword [ar_pe], 0        ; ...::before, ...:after: la regola vale per lo pseudo-elemento del resto
    lea rdi, [k_pebefore]
    lea rsi, [rcx - 6]
    mov edx, 1
    call .petry
    jnc .ped
    lea rdi, [k_peafter]
    lea rsi, [rcx - 5]
    mov edx, 2
    call .petry
    jnc .ped
    jmp .penone
.petry:                         ; CF = 0: riconosciuto, rcx = fine del resto
    cmp rsi, rbx
    jbe .peno
    cmp byte [rsi - 1], ':'
    jne .peno
    call kw_eq
    test eax, eax
    jz .peno
    mov [ar_pe], edx
    lea rcx, [rsi - 1]
    cmp rcx, rbx
    jbe .peyes
    cmp byte [rcx - 1], ':'
    jne .peyes
    dec rcx
.peyes:
    clc
    ret
.peno:
    stc
    ret
.ped:
    cmp rcx, rbx
    ja .pe2
    lea rbx, [k_star]           ; solo "::before": di ogni elemento
    lea rcx, [rbx + 1]
    jmp .penone
.pe2:
    mov al, [rcx - 1]
    cmp al, ' '
    jbe .skip
    cmp al, '>'
    je .skip
    cmp al, '+'
    je .skip
    cmp al, '~'
    je .skip
.penone:
    ; specificita', e scarto di cio' che non si sa trattare
    xor r8d, r8d
    mov rsi, rbx
    mov r9d, 1                  ; all'inizio di un pezzo
.sp:
    cmp rsi, rcx
    jae .insert
    mov al, [rsi]
    cmp al, 0x5C                ; \x: un carattere del nome
    jne .sp1
    add rsi, 2
    xor r9d, r9d
    jmp .sp
.sp1:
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
    jne .s2c
    cmp dword [rsi + 2], 'slot' ; tranne ::slotted(sel) dei fogli ombra
    jne .skip
    cmp dword [rsi + 6], 'ted('
    jne .skip
    inc rsi
.s2c:
    add r8d, 10                 ; pseudo-classi: quelle sconosciute non valgono mai (match_compound)
    inc rsi
.s2i:
    cmp rsi, rcx
    jae .insert
    mov al, [rsi]
    cmp al, '('
    je .s2p
    cmp al, '-'
    je .s2n
    cmp al, '0'
    jb .s2e
    cmp al, '9'
    jbe .s2n
    or al, 0x20
    cmp al, 'a'
    jb .s2e
    cmp al, 'z'
    ja .s2e
.s2n:
    inc rsi
    jmp .s2i
.s2p:                           ; argomento: fino alla parentesi gemella
    inc rsi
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
.s2e:
    xor r9d, r9d
    jmp .sp
.s3:
    cmp al, '['                 ; attributo: fino a ']'
    jne .s4
    add r8d, 10
.s3l:
    inc rsi
    cmp rsi, rcx
    jae .skip
    cmp byte [rsi], ']'
    jne .s3l
    inc rsi
    xor r9d, r9d
    jmp .sp
.s4:
    cmp al, '+'
    je .sep
    cmp al, '~'
    je .sep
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
    mov edx, [ar_pe]
    mov [rax + R_PE], edx
    mov [rax + R_SPEC], r8d
    mov rdx, [css_scope]
    mov [rax + R_SCOPE], rdx
    mov dword [rax + R_KIND], 0
    test rdx, rdx
    jz .nokind
    push rax
    mov rsi, [rax + R_SEL]
    mov rcx, [rax + R_SLEN]
    add rcx, rsi
    call rule_kind
    mov edx, eax
    pop rax
    mov [rax + R_KIND], edx
    mov r8d, [rax + R_SPEC]
.nokind:
    push rax
    push r8
    mov rdi, rax
    call rule_key
    mov rdi, [rsp + 8]
    call rule_feat
    pop r8
    pop rax
    mov byte [ix_ok], 0
    mov rdx, rules              ; dopo tutte quelle non piu' importanti (R_NEXT = 0)
    cmp r8d, SPEC_N
    jae .pos
    mov ecx, r8d
.tl:                            ; si parte dall'ultima con la stessa specificita', o la prima sotto
    mov rsi, [spec_tail + rcx * 8]
    test rsi, rsi
    jnz .tf
    dec ecx
    jns .tl
    jmp .ts
.tf:
    mov rdx, rsi
.ts:
    mov [spec_tail + r8 * 8], rax
    mov rcx, [rdx]
    jmp .put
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
    cmp al, 0x5C                ; \x: un carattere qualunque (Tailwind: .w-\[140px\], .md\:flex)
    jne .ne
    inc rcx
    cmp rcx, rdx
    jae .ret
    jmp .n
.ne:
    cmp al, 0x80                ; UTF-8 vale come lettera
    jae .n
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

; sel_last: rsi = inizio, rdx = fine del selettore -> rax = inizio dell'ultimo pezzo (come match_sel)
sel_last:
    mov rax, rdx
    xor ecx, ecx
.back:
    cmp rax, rsi
    jbe .ret
    lea r8, [rsi + 1]
    cmp rax, r8
    jbe .bk1
    cmp byte [rax - 2], 0x5C
    jne .bk1
    sub rax, 2
    jmp .back
.bk1:
    mov r8b, [rax - 1]
    cmp r8b, ')'
    je .bo
    cmp r8b, ']'
    je .bo
    cmp r8b, '('
    je .bc
    cmp r8b, '['
    je .bc
    test ecx, ecx
    jnz .bn
    cmp r8b, ' '
    jbe .ret
    cmp r8b, '>'
    je .ret
    cmp r8b, '+'
    je .ret
    cmp r8b, '~'
    je .ret
    jmp .bn
.bo:
    inc ecx
    jmp .bn
.bc:
    dec ecx
.bn:
    dec rax
    jmp .back
.ret:
    ret

; fnv: rsi = inizio, rcx = fine, r9d = 1 per il minuscolo -> eax = hash FNV-1a (tocca rax, rdx, rsi)
fnv:
    mov eax, 2166136261
.l:
    cmp rsi, rcx
    jae .r
    movzx edx, byte [rsi]
    test r9d, r9d
    jz .x
    cmp dl, 'A'
    jb .x
    cmp dl, 'Z'
    ja .x
    or dl, 0x20
.x:
    xor eax, edx
    imul eax, eax, 16777619
    inc rsi
    jmp .l
.r:
    ret

; rule_key: rdi = regola -> R_LAST, R_KTYPE, R_KHASH. La chiave e' un #id, una .classe o il tag
; dell'ultimo pezzo, che l'elemento deve avere per forza: style_node scarta cosi' quasi tutte le regole
; senza leggere il selettore. Niente chiave con \ (nomi protetti) o fuori dal documento (:host, ::slotted).
rule_key:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov rsi, [rbx + R_SEL]
    mov rdx, rsi
    add rdx, [rbx + R_SLEN]
    mov r13, rdx                ; fine
    call sel_last
    mov [rbx + R_LAST], rax
    mov dword [rbx + R_KTYPE], 0
    cmp dword [rbx + R_KIND], 0
    jne .out
    mov r12, rax
    mov rsi, rax                ; niente \ nel pezzo
.bs:
    cmp rsi, r13
    jae .scan
    cmp byte [rsi], 0x5C
    je .out
    inc rsi
    jmp .bs
.scan:
    mov rsi, r12                ; il tag all'inizio
    mov rdx, r13
    call ident_end
    cmp rcx, r12
    je .rest
    mov rsi, r12
    mov r9d, 1
    push rcx
    call fnv
    pop rcx
    mov dword [rbx + R_KTYPE], 3
    mov [rbx + R_KHASH], eax
    mov r12, rcx
.rest:
    cmp r12, r13
    jae .out
    mov al, [r12]
    inc r12
    cmp al, '#'
    je .id
    cmp al, '.'
    je .cls
    cmp al, '('                 ; argomenti di pseudo-classi e attributi: si saltano
    je .par
    cmp al, '['
    je .att
    jmp .rest
.id:
    mov rsi, r12
    mov rdx, r13
    call ident_end
    mov rsi, r12
    xor r9d, r9d
    call fnv
    mov dword [rbx + R_KTYPE], 1
    mov [rbx + R_KHASH], eax
    jmp .out
.cls:
    mov rsi, r12
    mov rdx, r13
    call ident_end
    cmp dword [rbx + R_KTYPE], 2
    je .cnext
    mov rsi, r12
    xor r9d, r9d
    push rcx
    call fnv
    pop rcx
    mov dword [rbx + R_KTYPE], 2
    mov [rbx + R_KHASH], eax
.cnext:
    mov r12, rcx
    jmp .rest
.par:
    mov ecx, 1
.pl:
    cmp r12, r13
    jae .out
    mov al, [r12]
    inc r12
    cmp al, '('
    jne .p1
    inc ecx
.p1:
    cmp al, ')'
    jne .pl
    dec ecx
    jnz .pl
    jmp .rest
.att:
    cmp r12, r13
    jae .out
    mov al, [r12]
    inc r12
    cmp al, ']'
    jne .att
    jmp .rest
.out:
    pop r13
    pop r12
    pop rbx
    ret

; ix_slot: eax = hash della chiave, edx = tipo -> eax = posto dell'indice
ix_slot:
    mov ecx, eax
    shr ecx, 15
    xor eax, ecx
    imul edx, edx, 0x9E5
    add eax, edx
    and eax, IX_N - 1
    ret

; css_ix_build: divide le regole per chiave; ogni lista resta nell'ordine della cascata (R_SEQ crescente)
css_ix_build:
    lea rdi, [ix_head]
    mov ecx, (IX_N + 1) * 2     ; ix_head e ix_tail, vicini
    xor eax, eax
    rep stosq
    mov rsi, [rules]
    xor r8d, r8d
.l:
    test rsi, rsi
    jz .d
    inc r8d
    mov [rsi + R_SEQ], r8d
    mov qword [rsi + R_INEXT], 0
    mov edx, [rsi + R_KTYPE]
    mov eax, IX_N
    test edx, edx
    jz .s
    mov eax, [rsi + R_KHASH]
    call ix_slot
.s:
    mov rcx, [ix_tail + rax * 8]
    test rcx, rcx
    jz .first
    mov [rcx + R_INEXT], rsi
    jmp .t
.first:
    mov [ix_head + rax * 8], rsi
.t:
    mov [ix_tail + rax * 8], rsi
    mov rsi, [rsi + R_NEXT]
    jmp .l
.d:
    mov byte [ix_ok], 1
    mov eax, [sel_gen]          ; le regole ricordate dagli elementi non valgono piu'
    inc eax
    mov [sel_gen], eax
    mov [rules_gen], eax
    ret

; ix_open: dopo sn_keys, apre le liste che possono riguardare l'elemento
ix_open:
    cmp byte [ix_ok], 0
    jne .ok
    call css_ix_build
.ok:
    cmp dword [sn_ncls], 0
    jl .all
    mov dword [sn_ncur], 0
    mov eax, IX_N
    call .add
    mov eax, [sn_tagh]
    mov edx, 3
    call ix_slot
    call .add
    cmp dword [sn_hasid], 0
    je .cls
    mov eax, [sn_idh]
    mov edx, 1
    call ix_slot
    call .add
.cls:
    xor r8d, r8d
.c:
    cmp r8d, [sn_ncls]
    jae .ret
    mov eax, [sn_cls + r8 * 4]
    mov edx, 2
    call ix_slot
    call .add
    inc r8d
    jmp .c
.all:
    mov dword [sn_ncur], -1
.ret:
    ret
.add:                           ; una lista una volta sola (classi ripetute, posti in comune)
    mov rax, [ix_head + rax * 8]
    test rax, rax
    jz .ret
    mov ecx, [sn_ncur]
    mov edx, ecx
.a:
    dec edx
    js .new
    cmp [sn_cur + rdx * 8], rax
    jne .a
    ret
.new:
    mov [sn_cur + rcx * 8], rax
    inc dword [sn_ncur]
    ret

; ix_next: -> r12 = prossima regola candidata nell'ordine della cascata (0 = finite)
ix_next:
    mov ecx, [sn_ncur]
    test ecx, ecx
    js .all
    xor r12d, r12d
    mov eax, -1
    dec ecx
    js .ret
.l:
    mov rdx, [sn_cur + rcx * 8]
    test rdx, rdx
    jz .n
    cmp [rdx + R_SEQ], eax
    jae .n
    mov eax, [rdx + R_SEQ]
    mov r12, rdx
    mov r8d, ecx
.n:
    dec ecx
    jns .l
    test r12, r12
    jz .ret
    mov rax, [r12 + R_INEXT]
    mov [sn_cur + r8 * 8], rax
.ret:
    ret
.all:
    mov r12, [r12 + R_NEXT]
    ret

; sn_keys: rdi = elemento -> sn_idh, sn_tagh, sn_cls/sn_ncls: gli hash con cui style_node scarta le regole
sn_keys:
    push rbx
    mov rbx, rdi
    mov dword [sn_idh], 0
    mov dword [sn_hasid], 0
    mov rsi, [rbx + N_TEXT]
    mov rcx, rsi
    add rcx, [rbx + N_TLEN]
    mov r9d, 1
    call fnv
    mov [sn_tagh], eax
    mov rdx, [rbx + N_IDLEN]
    test rdx, rdx
    jz .cls
    mov rsi, [rbx + N_ID]
    lea rcx, [rsi + rdx]
    xor r9d, r9d
    call fnv
    mov [sn_idh], eax
    mov dword [sn_hasid], 1
.cls:
    mov dword [sn_ncls], 0
    mov rsi, [rbx + N_CLASS]
    mov r10, [rbx + N_CLASSLEN]
    add r10, rsi
    xor r9d, r9d
.w:
    cmp rsi, r10
    jae .out
    cmp byte [rsi], ' '
    ja .word
    inc rsi
    jmp .w
.word:
    mov rcx, rsi
.we:
    cmp rcx, r10
    jae .wd
    cmp byte [rcx], ' '
    jbe .wd
    inc rcx
    jmp .we
.wd:
    push rcx
    call fnv
    pop rsi
    mov ecx, [sn_ncls]
    cmp ecx, SN_MAXC
    jae .full
    mov [sn_cls + rcx * 4], eax
    inc dword [sn_ncls]
    jmp .w
.full:
    mov dword [sn_ncls], -1     ; troppe classi: niente scarto per classe
.out:
    pop rbx
    ret

%include "selfast.inc"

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
    cmp al, '['
    je .attr
    jmp .no
.phost:                         ; :host / :host(sel): l'host della shadow root della regola
    pop r12
    mov rax, [sh_cur]
    test rax, rax
    jz .no
    cmp [rbx + N_SHADOW], rax
    jne .no
    cmp r12, r13
    jae .yes
    cmp byte [r12], '('
    jne .rest
.parg:                          ; r12 = '(': sel tra le parentesi, sull'elemento stesso
    mov rsi, r12
    mov rdx, r13
    call paren_end
    push rax
    lea rsi, [r12 + 1]
    mov rdx, rax
    mov rdi, rbx
    call match_compound
    pop rcx
    test eax, eax
    jz .no
    lea r12, [rcx + 1]
    jmp .rest
.pslot:
    inc r12
    mov rsi, r12
    mov rdx, r13
    call ident_end
    mov rdi, k_slotted
    call kw_eq
    test eax, eax
    jz .no
    mov r12, rcx
    cmp r12, r13
    jae .no
    cmp byte [r12], '('
    jne .no
    jmp .parg
.attr:                          ; [nome], [nome=v], ~= |= ^= $= *=, virgolette e " i"
    call sel_attr
    test eax, eax
    jz .no
    mov r12, rcx
    jmp .rest
.id:
    call ident_end
    mov rsi, r12                ; confronto con \x = x
    mov rdi, [rbx + N_ID]
    mov r9, [rbx + N_IDLEN]
    add r9, rdi
    mov r12, rcx
.idc:
    cmp rsi, rcx
    jae .ide
    mov al, [rsi]
    cmp al, 0x5C
    jne .idc1
    inc rsi
    mov al, [rsi]
.idc1:
    cmp rdi, r9
    jae .no
    cmp al, [rdi]
    jne .no
    inc rsi
    inc rdi
    jmp .idc
.ide:
    cmp rdi, r9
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
.cend:                          ; confronto con il nome cercato r12..rcx (con \x = x)
    push rcx
    mov rsi, r12
    mov rdi, r11
.cc:
    cmp rsi, [rsp]
    jae .cce
    mov al, [rsi]
    cmp al, 0x5C
    jne .cc1
    inc rsi
    mov al, [rsi]
.cc1:
    cmp rdi, r9
    jae .ccn
    cmp al, [rdi]
    jne .ccn
    inc rsi
    inc rdi
    jmp .cc
.cce:
    cmp rdi, r9
    jne .ccn
    pop rcx
    mov r12, rcx
    jmp .rest
.ccn:
    pop rcx
    jmp .cw
.pseudo:
    cmp byte [r12], ':'         ; ::slotted(sel): sel sull'elemento (che sia assegnato a uno slot lo
    je .pslot                   ; controlla style_node)
    call ident_end
    push rcx
    mov rdi, k_host
    call kw_eq
    test eax, eax
    jnz .phost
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
    cmp rcx, r13                ; con parentesi: :is() :where() :has() :nth-...()
    jae .pd3
    cmp byte [rcx], '('
    jne .pd3
    lea r10, [k_pfun]
    call kw_table
    jc .pd3
    pop rcx
    mov rsi, rcx
    mov rdx, r13
    mov rdi, rbx
    call sel_pfun
    test eax, eax
    jz .no
    mov r12, rcx
    jmp .rest
.pd3:
    lea r10, [k_ptype]          ; :first-of-type... e le sempre vere/false senza parentesi
    call kw_table
    jc .pd4
    pop r12
    mov ecx, eax
    mov rdi, rbx
    call sel_ptype
    test eax, eax
    jz .no
    jmp .rest
.pd4:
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
    call match_sel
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

; sel_attr: rbx = elemento, rsi = dopo '[', rdx = fine -> eax = 1 se vale, rcx = dopo ']'
sel_attr:
    push r12
    push r13
    push r14
    push r15
    mov r13, rdx
    call ident_end              ; nome
    mov r12, rsi
    mov r14, rcx
    mov r15, rcx                ; cursore
    push r12                    ; nome C temporaneo (get_attr vuole una stringa C)
    mov rdi, r14
    sub rdi, r12
    inc rdi
    call salloc
    pop r12
    mov rdi, rax
    mov rcx, r14
    sub rcx, r12
    mov rsi, r12
    push rax
.lc:
    test rcx, rcx
    jz .lcd
    mov al, [rsi]
    cmp al, 'A'
    jb .lc1
    cmp al, 'Z'
    ja .lc1
    or al, 0x20
.lc1:
    mov [rdi], al
    inc rsi
    inc rdi
    dec rcx
    jmp .lc
.lcd:
    mov byte [rdi], 0
    pop rsi
    mov rdi, rbx
    call get_attr               ; rax = valore (o 0), rdx = lunghezza
    mov r8, rax
    mov r9, rdx
    xor r10d, r10d              ; operatore: 0 solo presenza
.op:
    cmp r15, r13
    jae .bad
    movzx eax, byte [r15]
    cmp al, ']'
    je .end
    cmp al, '='
    je .eq
    cmp al, ' '
    jbe .opn
    mov r10d, eax               ; ~ | ^ $ *
.opn:
    inc r15
    jmp .op
.eq:
    test r10d, r10d
    jnz .eq1
    mov r10d, '='
.eq1:
    inc r15
.sp:
    cmp r15, r13
    jae .bad
    cmp byte [r15], ' '
    ja .val
    inc r15
    jmp .sp
.val:                           ; r11..r12 = valore cercato
    movzx eax, byte [r15]
    xor edx, edx                ; virgoletta
    cmp al, '"'
    je .q
    cmp al, "'"
    jne .uq
.q:
    mov edx, eax
    inc r15
.uq:
    mov r11, r15
.vl:
    cmp r15, r13
    jae .bad
    movzx eax, byte [r15]
    test edx, edx
    jz .vu
    cmp eax, edx
    je .vend
    inc r15
    jmp .vl
.vu:
    cmp al, ']'
    je .vend
    cmp al, ' '
    jbe .vend
    inc r15
    jmp .vl
.vend:
    mov r12, r15
    test edx, edx
    jz .fin
    inc r15
.fin:                           ; fino a ']' (salta " i")
    cmp r15, r13
    jae .bad
    cmp byte [r15], ']'
    je .cmp
    inc r15
    jmp .fin
.cmp:
    test r8, r8
    jz .zero
    mov rcx, r12
    sub rcx, r11                ; lunghezza cercata
    cmp r10d, '='
    je .ceq
    cmp r10d, '^'
    je .cpre
    cmp r10d, '$'
    je .csuf
    cmp r10d, '*'
    je .csub
    cmp r10d, '|'
    je .cdash
    ; ~= : una parola tra quelle separate da spazi
    mov rsi, r8
    lea rdi, [r8 + r9]
.cw:
    cmp rsi, rdi
    jae .zero
    cmp byte [rsi], ' '
    ja .cw1
    inc rsi
    jmp .cw
.cw1:
    mov rax, rsi
.cw2:
    cmp rax, rdi
    jae .cw3
    cmp byte [rax], ' '
    jbe .cw3
    inc rax
    jmp .cw2
.cw3:
    mov rdx, rax
    sub rdx, rsi
    cmp rdx, rcx
    jne .cw4
    push rsi
    push rdi
    push rcx
    mov rdi, r11
    repe cmpsb
    pop rcx
    pop rdi
    pop rsi
    je .one
.cw4:
    mov rsi, rax
    jmp .cw
.cdash:
    cmp r9, rcx
    je .ceq
    jb .zero
    cmp byte [r8 + rcx], '-'
    jne .zero
    jmp .cpre
.ceq:
    cmp r9, rcx
    jne .zero
.cpre:
    cmp r9, rcx
    jb .zero
    mov rsi, r8
    mov rdi, r11
    test rcx, rcx
    jz .one
    repe cmpsb
    je .one
    jmp .zero
.csuf:
    cmp r9, rcx
    jb .zero
    lea rsi, [r8 + r9]
    sub rsi, rcx
    mov rdi, r11
    test rcx, rcx
    jz .zero
    repe cmpsb
    je .one
    jmp .zero
.csub:
    test rcx, rcx
    jz .zero
    cmp r9, rcx
    jb .zero
    mov rax, r9
    sub rax, rcx                ; ultime partenze
    xor edx, edx
.cs1:
    cmp rdx, rax
    ja .zero
    push rcx
    lea rsi, [r8 + rdx]
    mov rdi, r11
    repe cmpsb
    pop rcx
    je .one
    inc rdx
    jmp .cs1
.end:
    test r8, r8                 ; solo presenza
    jz .zero
.one:
    mov eax, 1
    jmp .out
.bad:
.zero:
    xor eax, eax
.out:
    cmp r15, r13
    jae .o1
    inc r15                     ; dopo ']'
.o1:
    mov rcx, r15
    pop r15
    pop r14
    pop r13
    pop r12
    ret

; sel_pfun: eax = quale (PF_*), rdi = elemento, rsi = '(' , rdx = fine -> eax = 1 se vale, rcx = dopo ')'
PF_IS   equ 1
PF_HAS  equ 2
PF_NTH  equ 3                   ; nth-child
PF_NTHL equ 4                   ; nth-last-child
PF_NTT  equ 5                   ; nth-of-type
PF_NTTL equ 6                   ; nth-last-of-type
PF_FALSE equ 7                  ; :lang(), :dir()...: mai
PF_TRUE equ 8
sel_pfun:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r14d, eax
    lea r12, [rsi + 1]          ; dentro le parentesi
    mov r15, r12                ; fino alla ')' che chiude
    mov ecx, 1
.f:
    cmp r15, rdx
    jae .fd
    mov al, [r15]
    cmp al, '('
    jne .f1
    inc ecx
.f1:
    cmp al, ')'
    jne .f2
    dec ecx
    jz .fd
.f2:
    inc r15
    jmp .f
.fd:                            ; r12..r15 = argomento
    xor eax, eax
    cmp r14d, PF_IS
    je .list
    cmp r14d, PF_HAS
    je .list
    cmp r14d, PF_FALSE
    je .ret
    mov eax, 1
    cmp r14d, PF_TRUE
    je .ret
    ; nth: an+b
    mov rsi, r12
    mov rdx, r15
    call nth_parse              ; r8d = a, r9d = b
    xor ecx, ecx                ; posizione (da 1)
    mov rax, rbx
.np:
    cmp dword [rax + N_TYPE], NT_ELEMENT
    jne .np1
    cmp r14d, PF_NTT
    jb .np0
    mov edx, [rax + N_TAG]      ; dello stesso tipo
    cmp edx, [rbx + N_TAG]
    jne .np1
    test edx, edx
    jnz .np0
    mov rdx, [rax + N_TLEN]
    cmp rdx, [rbx + N_TLEN]
    jne .np1
.np0:
    inc ecx
.np1:
    cmp r14d, PF_NTHL
    je .last
    cmp r14d, PF_NTTL
    je .last
    mov rax, [rax + N_PREV]
    jmp .np2
.last:
    mov rax, [rax + N_NEXT]
.np2:
    test rax, rax
    jnz .np
    ; vale se ecx = a*n + b per un n >= 0
    mov eax, ecx
    sub eax, r9d                ; pos - b
    test r8d, r8d
    jnz .na
    test eax, eax
    sete al
    movzx eax, al
    jmp .ret
.na:
    cdq
    idiv r8d
    test edx, edx
    jnz .zero
    test eax, eax
    js .zero
    mov eax, 1
    jmp .ret
.zero:
    xor eax, eax
    jmp .ret
.list:                          ; uno dei selettori della lista vale (per :has, un discendente)
    mov r13, r12                ; inizio della parte
    mov r9, r12
    xor r10d, r10d              ; profondita'
.ll:
    cmp r9, r15
    jae .part
    mov al, [r9]
    cmp al, '('
    jne .l1
    inc r10d
.l1:
    cmp al, ')'
    jne .l2
    dec r10d
.l2:
    cmp al, ','
    jne .l3
    test r10d, r10d
    jz .part
.l3:
    inc r9
    jmp .ll
.part:
    push r9
    push r10
    mov rsi, r13
.t1:
    cmp rsi, r9
    jae .t2
    cmp byte [rsi], ' '
    ja .t2
    inc rsi
    jmp .t1
.t2:
    mov rdx, r9
.t3:
    cmp rdx, rsi
    jbe .t4
    cmp byte [rdx - 1], ' '
    ja .t4
    dec rdx
    jmp .t3
.t4:
    xor eax, eax
    cmp rdx, rsi
    je .t5
    cmp r14d, PF_HAS
    je .has
    mov rdi, rbx
    call match_sel
    jmp .t5
.has:
    mov rdi, rbx
    call sel_has
.t5:
    pop r10
    pop r9
    test eax, eax
    jnz .ret
    cmp r9, r15
    jae .ret
    inc r9
    mov r13, r9
    jmp .ll
.ret:
    lea rcx, [r15 + 1]
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; sel_has: rdi = elemento, rsi..rdx = selettore relativo ("> x" figli, altrimenti discendenti) -> eax
sel_has:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rsi
    mov r13, rdx
    xor r14d, r14d              ; 1 = solo figli
    cmp byte [r12], '>'
    jne .go
    mov r14d, 1
    inc r12
.sk:
    cmp r12, r13
    jae .no
    cmp byte [r12], ' '
    ja .go
    inc r12
    jmp .sk
.go:
    mov rbx, rdi                ; visita: il primo figlio, poi i fratelli, scendendo se serve
    mov rax, [rdi + N_FIRST]
    push rdi                    ; la radice
.v:
    test rax, rax
    jz .up
    cmp dword [rax + N_TYPE], NT_ELEMENT
    jne .nx
    push rax
    mov rdi, rax
    mov rsi, r12
    mov rdx, r13
    call match_sel
    pop rcx
    test eax, eax
    jnz .yes
    mov rax, rcx
    test r14d, r14d
    jnz .nx
    mov rcx, [rax + N_FIRST]
    test rcx, rcx
    jz .nx
    mov rax, rcx
    jmp .v
.nx:
    mov rcx, [rax + N_NEXT]
    test rcx, rcx
    jnz .nx1
.up:                            ; risale finche' c'e' un fratello (senza passare la radice)
    test rax, rax
    jz .no
    mov rax, [rax + N_PARENT]
    cmp rax, [rsp]
    je .no
    test rax, rax
    jz .no
    mov rcx, [rax + N_NEXT]
    test rcx, rcx
    jz .up
.nx1:
    mov rax, rcx
    jmp .v
.yes:
    mov eax, 1
    jmp .out
.no:
    xor eax, eax
.out:
    add rsp, 8
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; nth_parse: rsi..rdx = "odd" | "even" | "an+b" | "b" (spazi ammessi) -> r8d = a, r9d = b
nth_parse:
    push rbx
    xor r8d, r8d
    xor r9d, r9d
.sk:
    cmp rsi, rdx
    jae .r
    cmp byte [rsi], ' '
    ja .go
    inc rsi
    jmp .sk
.go:
    mov al, [rsi]
    or al, 0x20
    cmp al, 'o'
    jne .ev
    mov r8d, 2
    mov r9d, 1
    jmp .r
.ev:
    cmp al, 'e'
    jne .num
    mov r8d, 2
    jmp .r
.num:                           ; primo numero (con segno), poi 'n'?
    call .int                   ; eax = valore, ecx = cifre, ebx = segno visto
    cmp rsi, rdx
    jae .onlyb
    movzx r11d, byte [rsi]
    or r11d, 0x20
    cmp r11d, 'n'
    jne .onlyb2
    test ecx, ecx               ; "n" o "-n": a = 1 o -1
    jnz .ha
    mov eax, 1
    test ebx, ebx
    jz .ha
    neg eax
.ha:
    mov r8d, eax
    inc rsi
    call .int2                  ; "+ b" / "- b"
    mov r9d, eax
    jmp .r
.onlyb2:
.onlyb:
    mov r9d, eax
.r:
    pop rbx
    ret
.int:                           ; rsi -> eax con segno; ecx = cifre; ebx = 1 se '-'
    xor eax, eax
    xor ecx, ecx
    xor ebx, ebx
    cmp rsi, rdx
    jae .ir
    cmp byte [rsi], '-'
    jne .ip
    mov ebx, 1
    inc rsi
    jmp .id
.ip:
    cmp byte [rsi], '+'
    jne .id
    inc rsi
.id:
    cmp rsi, rdx
    jae .ie
    movzx r10d, byte [rsi]
    sub r10d, '0'
    cmp r10d, 9
    ja .ie
    imul eax, eax, 10
    add eax, r10d
    inc ecx
    inc rsi
    jmp .id
.ie:
    test ebx, ebx
    jz .ir
    neg eax
.ir:
    ret
.int2:                          ; spazi, segno, spazi, cifre
    xor eax, eax
    xor ebx, ebx
.i2s:
    cmp rsi, rdx
    jae .ir
    mov cl, [rsi]
    cmp cl, ' '
    ja .i2a
    inc rsi
    jmp .i2s
.i2a:
    cmp cl, '-'
    jne .i2p
    mov ebx, 1
    jmp .i2n
.i2p:
    cmp cl, '+'
    jne .ir
.i2n:
    inc rsi
.i2t:
    cmp rsi, rdx
    jae .ir
    cmp byte [rsi], ' '
    ja .i2d
    inc rsi
    jmp .i2t
.i2d:
    push rbx
    call .int
    pop rbx
    test ebx, ebx
    jz .ir
    neg eax
    ret

; sel_ptype: ecx = quale (PT_*), rdi = elemento -> eax = 1 se vale
PT_FIRST equ 1
PT_LAST  equ 2
PT_ONLY  equ 3
PT_TRUE  equ 4
PT_FALSE equ 5
sel_ptype:
    mov eax, 1
    cmp ecx, PT_TRUE
    je .r
    xor eax, eax
    cmp ecx, PT_FALSE
    je .r
    push rbx
    mov rbx, rdi
    cmp ecx, PT_LAST
    je .after
    mov rax, rbx                ; nessuno dello stesso tipo prima
.p:
    mov rax, [rax + N_PREV]
    test rax, rax
    jz .pok
    call .same
    jz .p
    jmp .no
.pok:
    cmp ecx, PT_FIRST
    je .yes
.after:
    mov rax, rbx
.a:
    mov rax, [rax + N_NEXT]
    test rax, rax
    jz .yes
    call .same
    jz .a
.no:
    xor eax, eax
    pop rbx
    ret
.yes:
    mov eax, 1
    pop rbx
.r:
    ret
.same:                          ; rax e' un elemento dello stesso tipo di rbx? ZF = 0 se si'
    cmp dword [rax + N_TYPE], NT_ELEMENT
    jne .sn
    mov edx, [rax + N_TAG]
    cmp edx, [rbx + N_TAG]
    jne .sn
    test edx, edx
    jnz .sy
    mov rdx, [rax + N_TLEN]
    cmp rdx, [rbx + N_TLEN]
    jne .sn
.sy:
    or edx, 1                   ; ZF = 0
    ret
.sn:
    xor edx, edx                ; ZF = 1
    ret

; match_sel: rdi = elemento, rsi..rdx = selettore intero -> eax = 1 se vale.
; Si legge dalla fine: l'ultimo pezzo riguarda l'elemento, quelli prima i suoi avi.
global match_sel
; match_sel_at: come match_sel, con rcx = inizio dell'ultimo pezzo gia' noto (R_LAST)
match_sel_at:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    jmp match_sel.last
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
    xor ecx, ecx                ; parentesi tonde/quadre aperte (scorrendo all'indietro)
.back:
    cmp r14, r12
    jbe .last
    lea rax, [r12 + 1]
    cmp r14, rax
    jbe .bk1
    cmp byte [r14 - 2], 0x5C    ; carattere protetto da \: fa parte del nome
    jne .bk1
    sub r14, 2
    jmp .back
.bk1:
    mov al, [r14 - 1]
    cmp al, ')'
    je .bo
    cmp al, ']'
    je .bo
    cmp al, '('
    je .bc
    cmp al, '['
    je .bc
    test ecx, ecx
    jnz .bn
    cmp al, ' '
    jbe .last
    cmp al, '>'
    je .last
    cmp al, '+'
    je .last
    cmp al, '~'
    je .last
    jmp .bn
.bo:
    inc ecx
    jmp .bn
.bc:
    dec ecx
.bn:
    dec r14
    jmp .back
.last:
    mov rdi, rbx
    mov rsi, r14
    mov rdx, r13
    call match_compound
    test eax, eax
    jz .out
    xor r15d, r15d              ; 1 = "figlio diretto" (>), 2 = fratello subito prima (+), 3 = un fratello prima (~)
.sepb:
    cmp r14, r12
    jbe .yes
    mov al, [r14 - 1]
    cmp al, '>'
    jne .s0
    mov r15d, 1
    dec r14
    jmp .sepb
.s0:
    cmp al, '+'
    jne .s01
    mov r15d, 2
    dec r14
    jmp .sepb
.s01:
    cmp al, '~'
    jne .s1
    mov r15d, 3
    dec r14
    jmp .sepb
.s1:
    cmp al, ' '
    ja .anc
    dec r14
    jmp .sepb
.anc:
    cmp r15d, 2
    jae .sib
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
.sib:                           ; fratelli: l'elemento prima (+) o uno qualunque prima (~)
    mov rbx, [rbx + N_PREV]
    test rbx, rbx
    jz .no
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    jne .sib
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r14
    call match_sel
    test eax, eax
    jnz .out
    cmp r15d, 2
    je .no
    jmp .sib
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
    mov rsi, r8                 ; valore vuoto ("opacity:;"): dichiarazione non valida, ignorata
.emp:
    cmp rsi, r9
    jae .unknown
    cmp byte [rsi], ' '
    ja .nemp
    inc rsi
    jmp .emp
.nemp:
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

p_fontsize:                     ; corpo in px (parole chiave, px, em/rem/%, calc...), tra 6 e 200
    push rbx
    mov rbx, rdi
    mov r9d, [css_pfs]          ; em e % si riferiscono al genitore
    call token
    lea r10, [fs_kw]
.kw:
    cmp byte [r10], 0
    je .len
    mov rdi, r10
    call kw_eq
    test eax, eax
    jnz .found
.ks:
    inc r10
    cmp byte [r10 - 1], 0
    jne .ks
    inc r10
    jmp .kw
.found:
.kz:
    inc r10
    cmp byte [r10 - 1], 0
    jne .kz
    movzx eax, byte [r10]
    cmp eax, 1                  ; smaller
    jne .k2
    imul eax, r9d, 5
    xor edx, edx
    mov ecx, 6
    div ecx
    jmp .px
.k2:
    cmp eax, 2                  ; larger
    jne .px
    imul eax, r9d, 6
    xor edx, edx
    mov ecx, 5
    div ecx
    jmp .px
.len:
    call css_len
    jc .out
    cmp eax, AUTO
    je .out
    test eax, eax
    js .out
    test eax, PCT
    jz .px
    and eax, 0xFFFF             ; percentuale del corpo attuale
    imul eax, r9d
    add eax, 50
    xor edx, edx
    mov ecx, 100
    div ecx
.px:
    cmp eax, 6
    jge .p1
    mov eax, 6
.p1:
    cmp eax, 200
    jle .p2
    mov eax, 200
.p2:
    mov [rbx + S_SCALE], al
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
    test r13, r13               ; imbottiture: la percentuale con i centesimi (56.25%)
    jnz .bp
    cmp eax, AUTO
    je .bp
    test eax, eax
    js .bp
    test eax, PCT
    jz .bp
    mov eax, [css_pct100]
    and eax, 0xFFFFFF
    or eax, PCT
.bp:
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
    and dword [r13 + S_FLAGS], ~(SF_MLAUTO | SF_MRAUTO | SF_MTAUTO | SF_MBAUTO)
    cmp eax, AUTO
    jne .a3
    or dword [r13 + S_FLAGS], SF_MTAUTO
.a3:
    cmp edx, AUTO
    jne .a4
    or dword [r13 + S_FLAGS], SF_MBAUTO
.a4:
    cmp r8d, AUTO
    jne .a1
    or dword [r13 + S_FLAGS], SF_MLAUTO
.a1:
    cmp ecx, AUTO
    jne .plain
    or dword [r13 + S_FLAGS], SF_MRAUTO
.plain:
    test r13, r13
    jnz .plm
    push rax                    ; S_PPT..S_PPL
    push rcx
    call .pp
    mov [r12 + S_PPT - S_PT], eax
    mov eax, [rsp]
    call .pp
    mov [r12 + S_PPT - S_PT + 4], eax
    mov eax, edx
    call .pp
    mov [r12 + S_PPT - S_PT + 8], eax
    mov eax, r8d
    call .pp
    mov [r12 + S_PPT - S_PT + 12], eax
    pop rcx
    pop rax
.plm:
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
.pp:
    cmp eax, AUTO
    je .ppz
    test eax, eax
    js .ppz
    test eax, PCT
    jz .ppz
    and eax, 0xFFFFFF
    ret
.ppz:
    xor eax, eax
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
  %else
    mov dword [rdi + %2 - S_PT + S_PPT], 0
    cmp eax, AUTO
    je .zero
    test eax, PCT
    jz .set
    cmp eax, 0
    jl .set
    mov eax, [css_pct100]
    mov [rdi + %2 - S_PT + S_PPT], eax
    jmp .zero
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
SIDE p_mt, S_MT, SF_MTAUTO
SIDE p_mr, S_MR, SF_MRAUTO
SIDE p_mb, S_MB, SF_MBAUTO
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
    jnc %%ok
    call len_kw                 ; none, max-content...: come auto
%%ok:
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
DIM p_minw, S_MINW
DIM p_maxh, S_MAXH
DIM p_basis, S_BASIS

; len_kw: rsi..rcx = parola -> eax = AUTO (CF = 0) se e' none / max-content / min-content / fit-content /
; content / initial / unset, altrimenti CF = 1
len_kw:
    push r10
    lea r10, [k_lenkw]
.l:
    cmp byte [r10], 0
    je .no
    mov rdi, r10
    call kw_eq
    test eax, eax
    jnz .yes
.s:
    inc r10
    cmp byte [r10 - 1], 0
    jne .s
    jmp .l
.yes:
    mov eax, AUTO
    pop r10
    clc
    ret
.no:
    pop r10
    stc
    ret

; css_num100: rsi..rcx = numero (anche con segno e decimali) -> eax = valore x 100; CF se non lo e'
css_num100:
    push rsi
    push rbx
    xor ebx, ebx
    xor eax, eax
    xor r8d, r8d                ; cifre
    cmp rsi, rcx
    jae .bad
    cmp byte [rsi], '-'
    jne .p
    inc ebx
    inc rsi
.p:
    cmp rsi, rcx
    jae .e
    movzx edx, byte [rsi]
    sub edx, '0'
    cmp edx, 9
    ja .dot
    imul eax, eax, 10
    add eax, edx
    inc r8d
    inc rsi
    jmp .p
.dot:
    imul eax, eax, 100
    cmp byte [rsi], '.'
    jne .e2
    inc rsi
    cmp rsi, rcx
    jae .e2
    movzx edx, byte [rsi]
    sub edx, '0'
    cmp edx, 9
    ja .e2
    inc r8d
    imul edx, edx, 10
    add eax, edx
    inc rsi
    cmp rsi, rcx
    jae .e2
    movzx edx, byte [rsi]
    sub edx, '0'
    cmp edx, 9
    ja .e2
    add eax, edx
    jmp .e2
.e:
    imul eax, eax, 100
.e2:
    test r8d, r8d
    jz .bad
    test ebx, ebx
    jz .ok
    neg eax
.ok:
    pop rbx
    pop rsi
    clc
    ret
.bad:
    pop rbx
    pop rsi
    stc
    ret

; is_num: rsi..rcx -> CF = 0 se il pezzo e' un numero senza unita'
is_num:
    push rsi
    cmp rsi, rcx
    jae .no
    cmp byte [rsi], '-'
    jne .l
    inc rsi
.l:
    cmp rsi, rcx
    jae .yes
    mov al, [rsi]
    cmp al, '.'
    je .n
    sub al, '0'
    cmp al, 9
    ja .no
.n:
    inc rsi
    jmp .l
.yes:
    pop rsi
    clc
    ret
.no:
    pop rsi
    stc
    ret

; line-height: normal, numero (fattore), px/em, %
p_lh:
    push rdi
    call token
    mov rdi, k_normal
    call kw_eq
    test eax, eax
    jnz .normal
    call is_num
    jc .len
    call css_num100
    jc .ret
    neg eax
    jmp .set
.len:
    call css_len
    jc .ret
    cmp eax, AUTO
    je .ret
    test eax, PCT
    jz .set
    and eax, 0xFFFF
    neg eax
    jmp .set
.normal:
    xor eax, eax
.set:
    mov rdi, [rsp]
    mov [rdi + S_LH], eax
.ret:
    pop rdi
    ret

; font: [stile] [peso] corpo[/altezza] famiglia (o una parola di sistema: si ignora)
p_font:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rdx
    mov byte [rbx + S_BOLD], 0
    mov byte [rbx + S_ITALIC], 0
    mov dword [rbx + S_LH], 0
.l:
    mov rdx, r12
    call token
    cmp rsi, rcx
    jae .out
    mov rdi, k_bold
    call kw_eq
    test eax, eax
    jnz .bold
    mov rdi, k_italic
    call kw_eq
    test eax, eax
    jnz .ital
    movzx eax, byte [rsi]
    cmp al, '.'
    je .size
    sub al, '0'
    cmp al, 9
    ja .next
    call is_num                 ; 100..900: peso
    jc .size
    cmp byte [rsi], '6'
    jb .next
.bold:
    mov byte [rbx + S_BOLD], 1
    jmp .next
.ital:
    mov byte [rbx + S_ITALIC], 1
.next:
    mov rsi, rcx
    jmp .l
.size:                          ; corpo, fino a '/' se c'e'
    mov r8, rsi
.sl:
    cmp r8, rcx
    jae .sd
    cmp byte [r8], '/'
    je .sd
    inc r8
    jmp .sl
.sd:
    push rcx
    push r8
    mov rdi, rbx
    mov rdx, r8
    movzx r9d, byte [rbx + S_SCALE]
    call p_fontsize
    pop r8
    pop rcx
    cmp r8, rcx
    jae .out
    lea rsi, [r8 + 1]
    mov rdx, r12
    mov rdi, rbx
    call p_lh
.out:
    pop r12
    pop rbx
    ret

p_minh:
    push rdi
    call token
    call css_len
    pop rdi
    jc .ret
    cmp eax, AUTO
    jne .s
    xor eax, eax
.s:
    mov [rdi + S_MINH], eax
.ret:
    ret

%macro NUM100 2                 ; nome, campo: un numero x 100
%1:
    push rdi
    call token
    call css_num100
    pop rdi
    jc .ret
    test eax, eax
    jns .s
    xor eax, eax
.s:
    mov [rdi + %2], eax
.ret:
    ret
%endmacro
NUM100 p_grow, S_GROW
NUM100 p_shrink, S_SHRINK

p_order:
    push rdi
    call token
    call css_num100
    pop rdi
    jc .ret
    cdq
    mov ecx, 100
    idiv ecx
    mov [rdi + S_ORDER], eax
.ret:
    ret

; z-index: intero, oppure auto (anche unset/initial/inherit: si torna ad auto)
; aspect-ratio: "16 / 9", "16/9", "1.5", "auto 2/3"
p_aspect:
    mov dword [rdi + S_ASPECT], 0
    xor r8d, r8d                ; primo numero x 100
.l:
    cmp rsi, rdx
    jae .one
    movzx eax, byte [rsi]
    cmp al, '.'
    je .num
    sub eax, '0'
    cmp eax, 9
    jbe .num
    inc rsi
    jmp .l
.num:
    xor eax, eax
    xor r10d, r10d              ; decimali letti (-1 = prima del punto)
    dec r10d
.n:
    cmp rsi, rdx
    jae .ne
    movzx ecx, byte [rsi]
    cmp cl, '.'
    jne .nd
    xor r10d, r10d
    inc rsi
    jmp .n
.nd:
    sub ecx, '0'
    cmp ecx, 9
    ja .ne
    inc rsi
    cmp r10d, 2
    je .n
    cmp eax, 1000000
    jae .n
    imul eax, eax, 10
    add eax, ecx
    test r10d, r10d
    js .n
    inc r10d
    jmp .n
.ne:
    test r10d, r10d
    jns .ns
    xor r10d, r10d
.ns:
    cmp r10d, 2
    jae .nv
    imul eax, eax, 10
    inc r10d
    jmp .ns
.nv:
    test r8d, r8d
    jnz .two
    test eax, eax
    jz .r
    mov r8d, eax
    jmp .l
.one:
    test r8d, r8d
    jz .r
    mov eax, 100
.two:
    imul rax, rax, 10000
    xor edx, edx
    div r8
    cmp rax, 1000000
    ja .r
    mov [rdi + S_ASPECT], eax
.r:
    ret

; content (solo per ::before e ::after): stringhe e attr(); contatori, url() e caratteri delle font di
; icone (area privata) non si disegnano, ma il riquadro c'e'
p_content:
    cmp dword [sn_pe], 0
    je .ret
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13, rdx
    mov dword [pe_has], 0
    mov dword [pe_len], 0
    call token
    lea rdi, [k_none]
    call kw_eq
    test eax, eax
    jnz .out
    lea rdi, [k_normal_c]
    call kw_eq
    test eax, eax
    jnz .out
    mov dword [pe_has], 1
    lea rdi, [r13 + 16]
    sub rdi, r12
    call salloc
    mov [pe_text], rax
    mov rbx, rax                ; dove si scrive
.l:
    cmp r12, r13
    jae .end
    movzx eax, byte [r12]
    cmp al, '"'
    je .str
    cmp al, "'"
    je .str
    cmp al, '/'                 ; testo alternativo: non si disegna
    je .end
    mov rsi, r12
    mov rdx, r13
    call ident_end
    cmp rcx, r12
    je .one
    mov rsi, r12
    mov r12, rcx
    cmp rcx, r13
    jae .end
    cmp byte [rcx], '('
    jne .l
    lea rdi, [k_attr_c]
    call kw_eq
    push rax
    mov rsi, r12
    mov rdx, r13
    call paren_end
    pop rcx
    lea rsi, [r12 + 1]
    lea r12, [rax + 1]
    test ecx, ecx
    jz .l
    mov rdx, rax                ; attr(nome)
    call skip_ws
    call ident_end
    sub rcx, rsi
    jz .l
    cmp rcx, 60
    ja .l
    sub rsp, 64
    mov rdi, rsp
    rep movsb
    mov byte [rdi], 0
    mov rdi, [pe_el]
    mov rsi, rsp
    call get_attr
    add rsp, 64
    test rax, rax
    jz .l
    push rax                    ; il testo puo' essere piu' lungo del valore CSS: posto nuovo
    push rdx
    mov rdi, rbx
    sub rdi, [pe_text]
    add rdi, rdx
    add rdi, r13
    sub rdi, r12
    add rdi, 32
    call salloc
    mov rdi, rax
    mov rsi, [pe_text]
    mov rcx, rbx
    sub rcx, rsi
    mov [pe_text], rax
    rep movsb
    pop rcx
    pop rsi
    rep movsb
    mov rbx, rdi
    jmp .l
.one:
    inc r12
    jmp .l
.str:
    mov r8d, eax                ; virgoletta
    inc r12
.s:
    cmp r12, r13
    jae .end
    movzx eax, byte [r12]
    inc r12
    cmp eax, r8d
    je .l
    cmp al, 0x5C
    je .esc
    mov [rbx], al
    inc rbx
    jmp .s
.esc:
    xor eax, eax
    xor ecx, ecx
.h:
    cmp r12, r13
    jae .he
    movzx edx, byte [r12]
    cmp dl, '0'
    jb .he
    cmp dl, '9'
    jbe .hd
    or dl, 0x20
    cmp dl, 'a'
    jb .he
    cmp dl, 'f'
    ja .he
    sub dl, 'a' - 10 - '0'
.hd:
    sub edx, '0'
    shl eax, 4
    add eax, edx
    inc r12
    inc ecx
    cmp ecx, 6
    jb .h
.he:
    test ecx, ecx
    jnz .hx
    cmp r12, r13
    jae .end
    mov al, [r12]               ; \" e simili
    inc r12
    cmp al, 10
    je .s
    mov [rbx], al
    inc rbx
    jmp .s
.hx:
    cmp r12, r13
    jae .hp
    cmp byte [r12], ' '
    jne .hp
    inc r12
.hp:
    cmp eax, 0x20               ; \a (a capo), invisibili, area privata: niente
    jb .s
    cmp eax, 0xFEFF
    je .s
    cmp eax, 0xF0000
    jae .s
    lea edx, [rax - 0x200B]
    cmp edx, 4
    jbe .s
    lea edx, [rax - 0xE000]
    cmp edx, 0x18FF
    jbe .s
    push r8
    mov rdi, rbx
    call put_utf8
    mov rbx, rdi
    pop r8
    jmp .s
.end:
    sub rbx, [pe_text]
    mov [pe_len], ebx
.out:
    pop r13
    pop r12
    pop rbx
.ret:
    ret

p_zindex:
    push rdi
    call token                  ; rsi..rcx = il valore
    pop rdi
    xor eax, eax
    xor r8d, r8d                ; 1 = negativo
    xor r9d, r9d                ; cifre
    cmp rsi, rcx
    jae .auto
    cmp byte [rsi], '-'
    jne .d
    inc r8d
    inc rsi
.d:
    cmp rsi, rcx
    jae .e
    movzx edx, byte [rsi]
    sub edx, '0'
    cmp edx, 9
    ja .auto                    ; non un intero: auto
    inc r9d
    cmp eax, 100000000          ; oltre 10^9 si satura (2147483647 e simili)
    jae .sat
    imul eax, eax, 10
    add eax, edx
.sat:
    inc rsi
    jmp .d
.e:
    test r9d, r9d
    jz .auto
    test r8d, r8d
    jz .st
    neg eax
.st:
    mov [rdi + S_ZINDEX], eax
    ret
.auto:
    mov dword [rdi + S_ZINDEX], AUTO
    ret

; flex: none | auto | crescita [restringimento] [base] | base
p_flex:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rdx
    call token
    mov rdi, k_none
    call kw_eq
    test eax, eax
    jnz .none
    mov rdi, k_auto
    call kw_eq
    test eax, eax
    jnz .auto
    mov dword [rbx + S_GROW], 100
    mov dword [rbx + S_SHRINK], 100
    mov dword [rbx + S_BASIS], 0
    xor r13d, r13d              ; numeri visti (r8 lo usa token)
.l:
    mov rdx, r12
    call token
    cmp rsi, rcx
    jae .out
    call is_num
    jc .basis
    call css_num100
    jc .next
    test eax, eax
    jns .n1
    xor eax, eax
.n1:
    inc r13d
    cmp r13d, 1
    jne .sh
    mov [rbx + S_GROW], eax
    jmp .next
.sh:
    cmp r13d, 2
    jne .bz
    mov [rbx + S_SHRINK], eax
    jmp .next
.bz:
    mov dword [rbx + S_BASIS], 0  ; terzo numero: la base (0)
    jmp .next
.basis:
    call css_len
    jnc .b1
    call len_kw
    jc .next
.b1:
    mov [rbx + S_BASIS], eax
.next:
    mov rsi, rcx
    jmp .l
.none:
    mov dword [rbx + S_GROW], 0
    mov dword [rbx + S_SHRINK], 0
    mov dword [rbx + S_BASIS], AUTO
    jmp .out
.auto:
    mov dword [rbx + S_GROW], 100
    mov dword [rbx + S_SHRINK], 100
    mov dword [rbx + S_BASIS], AUTO
.out:
    pop r13
    pop r12
    pop rbx
    ret

; kw_table: rsi..rcx = parola, r10 = tabella (parola, 0, valore)... 0 -> eax = valore; CF se non c'e'
kw_table:
.l:
    cmp byte [r10], 0
    je .no
    mov rdi, r10
    call kw_eq
    test eax, eax
    jnz .yes
.s:
    inc r10
    cmp byte [r10 - 1], 0
    jne .s
    inc r10
    jmp .l
.yes:
    inc r10
    cmp byte [r10 - 1], 0
    jne .yes
    movzx eax, byte [r10]
    clc
    ret
.no:
    stc
    ret

; kw_any: come kw_table, ma prova ogni parola del valore (rsi..rdx) finche' una e' nella tabella
kw_any:
    push r12
    push r13
    mov r12, r10
    mov r13, rdx
.l:
    mov rdx, r13
    call token
    cmp rsi, rcx
    jae .no
    mov r10, r12
    call kw_table
    jnc .yes
    mov rsi, rcx
    jmp .l
.yes:
    mov rdx, r13
    pop r13
    pop r12
    clc
    ret
.no:
    mov rdx, r13
    pop r13
    pop r12
    stc
    ret

p_justify:
    push rdi
    lea r10, [k_jc]
    call kw_any
    pop rdi
    jc .r
    mov [rdi + S_JUSTIFY], al
.r:
    ret
p_aitems:
    push rdi
    lea r10, [k_al]
    call kw_any
    pop rdi
    jc .r
    mov [rdi + S_AITEMS], al
.r:
    ret
p_aself:
    push rdi
    lea r10, [k_al]
    call kw_any
    pop rdi
    jc .auto
    inc eax
    mov [rdi + S_ASELF], al
    ret
.auto:
    mov byte [rdi + S_ASELF], 0
    ret
p_acontent:
    push rdi
    lea r10, [k_jc]
    call kw_any
    pop rdi
    jc .r
    mov [rdi + S_ACONTENT], al
.r:
    ret
p_pitems:                       ; place-items: allineamento (justify-items non serve)
    jmp p_aitems
p_pcontent:                     ; place-content: align-content [justify-content]
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rdx
    call token
    lea r10, [k_jc]
    call kw_table
    jc .out
    mov [rbx + S_ACONTENT], al
    mov [rbx + S_JUSTIFY], al
    mov rsi, rcx
    mov rdx, r12
    call token
    lea r10, [k_jc]
    call kw_table
    jc .out
    mov [rbx + S_JUSTIFY], al
.out:
    pop r12
    pop rbx
    ret

; gap: riga [colonna]
p_gap:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rdx
    call token
    call css_len
    jc .out
    call .fix
    mov [rbx + S_GAPR], eax
    mov [rbx + S_GAPC], eax
    mov rsi, rcx
    mov rdx, r12
    call token
    call css_len
    jc .out
    call .fix
    mov [rbx + S_GAPC], eax
.out:
    pop r12
    pop rbx
    ret
.fix:
    cmp eax, AUTO
    je .z
    test eax, eax
    jns .r
.z:
    xor eax, eax
.r:
    ret
p_rgap:
    push rdi
    call token
    call css_len
    pop rdi
    jc .r
    call p_gap.fix
    mov [rdi + S_GAPR], eax
.r:
    ret
p_cgap:
    push rdi
    call token
    call css_len
    pop rdi
    jc .r
    call p_gap.fix
    mov [rdi + S_GAPC], eax
.r:
    ret

p_valign:
    push rdi
    lea r10, [k_valign]
    call kw_any
    pop rdi
    jnc .s
    xor eax, eax
.s:
    mov [rdi + S_VALIGN], al
    ret

p_boxs:
    push rdi
    call token
    lea rdi, [k_borderbox]
    call kw_eq
    pop rdi
    mov [rdi + S_BOXS], al
    ret

; overflow: visible = 0, il resto (hidden, auto, scroll, clip) taglia: bit 0 in x, bit 1 in y
over_val:                       ; -> eax = 1 se non visibile
    push rdi
    call token
    mov rdi, k_visible
    call kw_eq
    xor eax, 1
    cmp rsi, rcx
    jne .r
    xor eax, eax
.r:
    pop rdi
    ret
p_over:
    call over_hid               ; -> r8d = 12 se hidden o clip
    push r8
    call over_val
    pop r8
    imul eax, eax, 3
    or eax, r8d
    mov [rdi + S_OVER], al
    ret
p_overx:
    call over_hid
    push r8
    call over_val
    pop r8
    and r8d, 4
    or eax, r8d
    and byte [rdi + S_OVER], 2 | 8
    or [rdi + S_OVER], al
    ret
p_overy:
    call over_hid
    push r8
    call over_val
    pop r8
    shl eax, 1
    and r8d, 8
    or eax, r8d
    and byte [rdi + S_OVER], 1 | 4
    or [rdi + S_OVER], al
    ret
; over_hid: valore di overflow (rsi, rdx) -> r8d = 12 se comincia per hidden o clip, altrimenti 0. Tiene rsi, rdi, rdx
over_hid:
    push rdi
    push rsi
    call token
    xor r8d, r8d
    mov rax, rcx
    sub rax, rsi
    cmp rax, 4
    jb .r
    mov eax, [rsi]
    or eax, 0x20202020
    cmp eax, 'hidd'
    je .y
    cmp eax, 'clip'
    jne .r
.y:
    mov r8d, 12
.r:
    pop rsi
    pop rdi
    ret

p_radius:
    push rdi
    call token
    call css_len
    pop rdi
    jc .r
    cmp eax, AUTO
    je .r
    test eax, PCT
    jz .s
    and eax, 0xFFFF             ; 50% e oltre: tondo (si limita alla meta' del lato)
    cmp eax, 50
    jb .p
    mov eax, 9999
    jmp .s
.p:
    xor eax, eax
.s:
    test eax, eax
    jns .s2
    xor eax, eax
.s2:
    mov [rdi + S_RADIUS], eax
.r:
    ret

p_gridcols:                     ; il testo resta: lo legge l'impaginazione
    call skip_ws
    mov [rdi + S_GRID], rsi
    sub rdx, rsi
    mov [rdi + S_GRIDL], edx
    ret

; grid_line: rsi..rcx = "n", "-n" o "span n" (span: rsi..rdx) -> eax (span: -n; auto: 0)
grid_line:
    push r12
    mov r12, rdx
    mov rdi, k_span
    call kw_eq
    test eax, eax
    jz .num
    mov rsi, rcx
    mov rdx, r12
    call token
    call css_num100
    jc .zero
    cdq
    mov ecx, 100
    idiv ecx
    neg eax
    jmp .r
.num:
    call css_num100
    jc .zero
    cdq
    mov ecx, 100
    idiv ecx
    test eax, eax               ; -1 = l'ultima linea: 1000 (si risolve dopo)
    jns .r
    add eax, 1001
    jmp .r
.zero:
    xor eax, eax
.r:
    mov rdx, r12
    pop r12
    ret
p_gcs:
    push rdi
    call token
    call grid_line
    pop rdi
    mov [rdi + S_GCS], eax
    ret
p_gce:
    push rdi
    call token
    call grid_line
    pop rdi
    mov [rdi + S_GCE], eax
    ret
p_gcol:                         ; grid-column: inizio [/ fine]
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rdx
    call token
    push rcx                    ; fine del primo pezzo (grid_line usa rcx)
    call grid_line
    pop rsi
    mov [rbx + S_GCS], eax
    mov dword [rbx + S_GCE], 0
.f:
    cmp rsi, r12
    jae .out
    cmp byte [rsi], '/'
    je .sl
    inc rsi
    jmp .f
.sl:
    inc rsi
    mov rdx, r12
    call token
    call grid_line
    mov [rbx + S_GCE], eax
.out:
    pop r12
    pop rbx
    ret

; transform: solo gli spostamenti (translate, translateX/Y, translate3d, matrix), anche in mezzo ad altre
; funzioni; scala e rotazione si ignorano. Il riquadro si sposta dopo l'impaginazione (layout.asm, tr_shift).
p_transform:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12, rdx
    mov qword [rbx + S_TXP], 0
.f:                             ; nome della funzione
    mov rdx, r12
    call skip_ws
    mov r13, rsi
.n:
    cmp rsi, r12
    jae .out
    cmp byte [rsi], '('
    je .open
    inc rsi
    jmp .n
.open:
    mov r14, rsi
    sub r14, r13                ; lunghezza del nome
    inc rsi
    xor r10d, r10d              ; argomento numero
    mov eax, [r13]
    or eax, 0x20202020
    cmp eax, 'tran'
    je .tr
    cmp eax, 'matr'
    jne .skip
    cmp r14, 6                  ; matrix(a, b, c, d, x, y)
    jne .skip
.ma:
    call .arg
    cmp r10d, 4
    jne .ma1
    add [rbx + S_TXP], ax
.ma1:
    cmp r10d, 5
    jne .ma2
    add [rbx + S_TYP], ax
.ma2:
    inc r10d
    test r11d, r11d
    jz .ma
    jmp .f
.tr:
    cmp r14, 10                 ; translateX, translateY, translateZ
    jne .t2
    mov al, [r13 + 9]
    or al, 0x20
    cmp al, 'x'
    je .t2
    cmp al, 'y'
    jne .skip
    inc r10d
.t2:
    call .arg
    cmp r10d, 1
    ja .t3
    je .ty
    add [rbx + S_TXP], ax
    add [rbx + S_TXC], dx
    jmp .t3
.ty:
    add [rbx + S_TYP], ax
    add [rbx + S_TYC], dx
.t3:
    inc r10d
    test r11d, r11d
    jz .t2
    jmp .f
.skip:                          ; fino alla parentesi che chiude
    xor ecx, ecx
.s:
    cmp rsi, r12
    jae .out
    mov al, [rsi]
    inc rsi
    cmp al, '('
    jne .s1
    inc ecx
.s1:
    cmp al, ')'
    jne .s
    dec ecx
    jns .s
    jmp .f
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
; .arg: un argomento da rsi -> ax = px, dx = %, r11d = 1 se era l'ultimo; rsi dopo la virgola o la parentesi
.arg:
    mov rdx, r12
    call skip_ws
    mov rcx, rsi
    xor r8d, r8d
.a:
    cmp rcx, r12
    jae .ae
    mov al, [rcx]
    cmp al, '('
    jne .a1
    inc r8d
.a1:
    cmp al, ')'
    jne .a2
    dec r8d
    js .ae
.a2:
    cmp al, ','
    jne .a3
    test r8d, r8d
    jz .ae
.a3:
    inc rcx
    jmp .a
.ae:
    push rcx
.trim:
    cmp rcx, rsi
    jbe .te
    cmp byte [rcx - 1], ' '
    ja .te
    dec rcx
    jmp .trim
.te:
    call tr_len
    pop rcx
    mov r11d, 1
    lea rsi, [rcx + 1]
    cmp rcx, r12
    jae .last
    cmp byte [rcx], ','
    jne .ar
    xor r11d, r11d
.ar:
    ret
.last:
    mov rsi, r12
    ret

; translate: x [y]
p_translate:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rdx
    mov qword [rbx + S_TXP], 0
    call token
    call tr_len
    mov [rbx + S_TXP], ax
    mov [rbx + S_TXC], dx
    mov rsi, rcx
    mov rdx, r12
    call token
    call tr_len
    mov [rbx + S_TYP], ax
    mov [rbx + S_TYC], dx
    pop r12
    pop rbx
    ret

; tr_len: rsi..rcx = lunghezza o percentuale, anche negativa -> eax = px, edx = %. Tiene rcx, r9, r10.
tr_len:
    push rsi
    push rcx
    push r9
    push r10
    xor eax, eax
    xor edx, edx
    cmp rsi, rcx
    jae .r
    xor r10d, r10d
    cmp byte [rcx - 1], '%'
    jne .len
    cmp byte [rsi], '-'         ; css_len non conosce le percentuali negative
    jne .len
    inc rsi
    inc r10d
.len:
    push r10
    call css_len
    pop r10
    mov edx, 0
    jc .zero
    cmp eax, AUTO
    je .zero
    mov ecx, eax
    and ecx, 0xC0000000
    cmp ecx, PCT
    jne .px
    movzx edx, ax
    test r10d, r10d
    jz .p1
    neg edx
.p1:
    xor eax, eax
    jmp .r
.px:
    mov ecx, 30000              ; stanno in una word
    cmp eax, ecx
    cmovg eax, ecx
    neg ecx
    cmp eax, ecx
    cmovl eax, ecx
    jmp .r
.zero:
    xor eax, eax
.r:
    pop r10
    pop r9
    pop rcx
    pop rsi
    ret

p_inset_i:                      ; inset-inline: sinistra [destra]
    push rbx
    mov rbx, rdi
    lea rdi, [rbx + S_LEFT]
    lea r8, [rbx + S_RIGHT]
    jmp inset2
p_inset_b:
    push rbx
    mov rbx, rdi
    lea rdi, [rbx + S_TOP]
    lea r8, [rbx + S_BOTTOM]
inset2:
    push r12
    push r13
    mov r12, rdx
    mov r13, rdi
    push r8
    call token
    call css_len
    pop r8
    jc .out
    mov [r13], eax
    mov [r8], eax
    mov rsi, rcx
    mov rdx, r12
    push r8
    call token
    call css_len
    pop r8
    jc .out
    mov [r8], eax
.out:
    pop r13
    pop r12
    pop rbx
    ret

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

p_opacity:                      ; zero: SF_OPAC0 (livello invisibile); tra 0 e 1: S_OTRANS
    and dword [rdi + S_FLAGS], ~SF_OPAC0
    mov byte [rdi + S_OTRANS], 0
    push rdi
    push rsi
    push rdx
    mov rcx, rdx
    xor eax, eax
    call css_alpha              ; il numero come alfa: eax = trasparenza nel byte alto
    pop rdx
    pop rsi
    pop rdi
    shr eax, 24
    cmp eax, 255
    jae .z0
    mov [rdi + S_OTRANS], al
.z0:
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
    mov rdi, k_contents         ; display: contents: i figli al posto suo (in riga va quasi bene)
    call kw_eq
    test eax, eax
    jz .nc
    mov r8d, D_INLINE
    jmp .set
.nc:
    and dword [rbx + S_FLAGS], ~(SF_FLEX | SF_GRIDC | SF_INLINE)
    mov rdi, k_flex
    call kw_eq
    test eax, eax
    jnz .flex
    mov rdi, k_iflex
    call kw_eq
    test eax, eax
    jnz .iflex
    mov rdi, k_grid
    call kw_eq
    test eax, eax
    jnz .grid
    mov rdi, k_igrid
    call kw_eq
    test eax, eax
    jnz .igrid
    DISP k_none, D_NONE
    DISP k_inline, D_INLINE
    DISP k_iblock, D_IBLOCK
    DISP k_listitem, D_LISTITEM
    DISP k_table, D_TABLE
    DISP k_trow, D_ROW
    DISP k_tcell, D_CELL
.set:                           ; block, grid e il resto: a blocco
    mov [rbx + S_DISPLAY], r8b
    pop rbx
    ret
.iflex:
    or dword [rbx + S_FLAGS], SF_INLINE | SF_FLEX
    mov r8d, D_IBLOCK
    jmp .set
.flex:
    or dword [rbx + S_FLAGS], SF_FLEX
    mov r8d, D_BLOCK
    jmp .set
.igrid:
    or dword [rbx + S_FLAGS], SF_INLINE | SF_GRIDC
    mov r8d, D_IBLOCK
    jmp .set
.grid:
    or dword [rbx + S_FLAGS], SF_GRIDC
    mov r8d, D_BLOCK
    jmp .set

; flex_disp: (un tempo flex in riga diventava una tabella) ora flex e' un blocco con SF_FLEX
flex_disp:
    ret

p_fdir:
    and dword [rdi + S_FLAGS], ~(SF_FCOL | SF_FREV)
    push rdi
    call token
    mov rdi, k_rowrev
    call kw_eq
    mov r9d, eax
    mov rdi, k_column
    call kw_eq
    mov r8d, eax
    mov rdi, k_colrev
    call kw_eq
    or r8d, eax
    or r9d, eax
    pop rdi
    test r9d, r9d
    jz .nr
    or dword [rdi + S_FLAGS], SF_FREV
.nr:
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
    pop r9
    lea r10, [k_ws]
    call kw_table
    jc .r
    cmp eax, WS_LINES           ; <pre> con pre-wrap resta com'e' (rientri e passo fisso)
    jne .set
    cmp byte [r9 + S_PRE], WS_PRE
    je .r
.set:
    mov [r9 + S_PRE], al
.r:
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
    push r14
    push r15                    ; (allineamento)
    mov rbx, rdi
    mov r12, rsi
    xor r14d, r14d              ; 1 = da stampare (GIRINO_STYLE)
    mov dword [sn_pemask], 0
    cmp qword [css_dbg_on], 0
    je .nodbg
    mov rdi, rbx
    mov rsi, [css_dbg_sel]
    mov rdx, rsi
    add rdx, [css_dbg_len]
    mov qword [sh_cur], 0
    call match_sel
    mov r14d, eax
    test eax, eax
    jz .nodbg
    mov rdi, rbx
    call dbg_node
    mov rax, [rbx + N_ATTRS]    ; gli attributi
.dba:
    test rax, rax
    jz .dbe
    push rax
    mov al, ' '
    call out_char
    mov rax, [rsp]
    mov rsi, [rax + A_NAME]
    mov rdx, [rax + A_NLEN]
    call out_str
    mov al, '='
    call out_char
    mov rax, [rsp]
    mov rsi, [rax + A_VAL]
    mov rdx, [rax + A_VLEN]
    cmp rdx, 80
    jbe .dbv
    mov edx, 80
.dbv:
    call out_str
    pop rax
    mov rax, [rax + A_NEXT]
    jmp .dba
.dbe:
    mov al, 10
    call out_char
.nodbg:
    mov rax, [css_into]         ; getComputedStyle: in un posto a parte, N_STYLE non cambia
    test rax, rax
    jnz .into
    mov edi, S_SIZEOF
    call salloc
    mov [rbx + N_STYLE], rax
.into:
    mov r13, rax
    mov rdi, rax                ; tutto a zero (i campi nuovi valgono 0 se non detto)
    xor eax, eax
    mov ecx, S_SIZEOF / 8
    rep stosq
    mov byte [r13 + S_DISPLAY], D_INLINE
    mov byte [r13 + S_SCALE], 16
    mov dword [r13 + S_BG], NOCOLOR
    mov dword [r13 + S_LH], 0
    mov dword [r13 + S_MINW], AUTO
    mov dword [r13 + S_MINH], 0
    mov dword [r13 + S_MAXH], AUTO
    mov dword [r13 + S_SHRINK], 100
    mov dword [r13 + S_ZINDEX], AUTO
    mov dword [r13 + S_BASIS], AUTO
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
    mov [r13 + S_NODE], rbx
    mov eax, [css_gen]
    mov [r13 + S_GEN], eax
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
    mov eax, [r12 + S_LH]
    mov [r13 + S_LH], eax
    mov eax, [r12 + S_FLAGS]    ; visibility si eredita
    and eax, SF_VHIDDEN
    mov [r13 + S_FLAGS], eax
    mov al, [r12 + S_INVIS]
    mov [r13 + S_INVIS], al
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
    movzx eax, byte [r13 + S_SCALE]
    mov [css_pfs], eax
    mov eax, [r13 + S_COLOR]    ; per color: inherit (prima che il tag, es. <a>, lo cambi)
    mov [css_pcolor], eax
    cmp dword [sn_pe], 0
    jne .rules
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
    call sn_rules               ; le regole dei fogli di stile, dalla meno importante (selfast.inc)
.r:
    dec dword [sn_left]
    js .attrs
    mov r12, [r15]
    add r15, 8
    mov eax, [r12 + R_PE]
    cmp eax, [sn_pe]
    je .rmp
    or [sn_pemask], eax         ; (1 e 2 sono anche i bit)
    jmp .r
.rmp:
    cmp dword [r12 + R_DYN], 0
    je .rm
    call rule_match
    test eax, eax
    jz .r
.rm:
    test r14d, r14d
    jz .rap
    mov rdi, r12
    call dbg_rule
.rap:
    mov rdi, r13
    mov rsi, [r12 + R_DECL]
    mov rdx, [r12 + R_DLEN]
    call apply_decls
    jmp .r
.attrs:                         ; attributi di una volta: bgcolor, align, width, color, border
    mov qword [sh_cur], 0
    cmp dword [sn_pe], 0
    jne .done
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
    mov r9d, 16
    call css_len
    jc .a4
    mov [r13 + S_WIDTH], eax
.a4:
    mov rdi, rbx                ; style="..."
    mov rsi, a_style
    call get_attr
    test rax, rax
    jz .hidden
    test r14d, r14d
    jz .ast
    push rax
    push rdx
    mov rsi, s_dbgst
    call out_cstr
    mov rsi, rax
    call out_str
    mov al, 10
    call out_char
    pop rdx
    pop rax
.ast:
    mov rdi, r13
    mov rsi, rax
    call apply_decls
.hidden:
    mov rdi, rbx                ; attributo hidden: come [hidden]{display:none}
    mov rsi, k_hidden
    call get_attr
    test rax, rax
    jz .hid2
    mov byte [r13 + S_DISPLAY], D_NONE
.hid2:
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
    cmp qword [css_into], 0     ; (getComputedStyle: lo sfondo resta quello scritto)
    jne .opd
    movzx ecx, byte [r13 + S_OTRANS]    ; opacity tra 0 e 1: lo sfondo diventa trasparente
    test ecx, ecx
    jz .op
    mov eax, [r13 + S_BG]
    cmp eax, NOCOLOR
    je .op
    mov edx, eax                ; t = 255 - (255 - t_sfondo) * (255 - t_opacity) / 255
    shr edx, 24
    neg edx
    add edx, 255
    neg ecx
    add ecx, 255
    imul edx, ecx
    push rax
    mov eax, edx
    xor edx, edx
    mov ecx, 255
    div ecx
    mov edx, eax
    pop rax
    jmp .opset
.op:
    jmp .opd
.opset:
    call css_alpha_set
    mov [r13 + S_BG], eax
.opd:
    test r14d, r14d
    jz .ret2
    mov rdi, r13
    call dbg_style
.ret2:
    mov rax, r13
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; css_cs_text: rdi = elemento -> rax = testo, rdx = lunghezza: i numeri dello stile calcolato ora
; (per getComputedStyle; dom.js li traduce). Il genitore presta l'ereditarieta' se la sua N_STYLE e'
; dell'ultima impaginazione. Ordine: display, flags, position, top, right, bottom, left, width, height,
; background, color, z-index, trasparenza (opacity), corpo, overflow, box-sizing, margini (4),
; imbottiture (4), grassetto, bordo
global css_cs_text
css_cs_text:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    xor esi, esi
    mov rax, [rbx + N_PARENT]
    test rax, rax
    jz .go
    cmp dword [rax + N_TYPE], NT_ELEMENT
    jne .go
    mov rcx, [rax + N_STYLE]
    test rcx, rcx
    jz .go
    cmp [rcx + S_NODE], rax
    jne .go
    mov edx, [css_gen]
    cmp [rcx + S_GEN], edx
    jne .go
    mov rsi, rcx
.go:
    lea rax, [css_cs_buf]
    mov [css_into], rax
    push qword [css_dbg_on]
    mov qword [css_dbg_on], 0
    mov rdi, rbx
    call style_node
    pop qword [css_dbg_on]
    mov qword [css_into], 0
    mov r12, rax
    lea r13, [css_cs_txt]
    movzx eax, byte [r12 + S_DISPLAY]
    call .num
    mov eax, [r12 + S_FLAGS]
    call .num
    mov eax, [r12 + S_POS]
    call .num
    mov eax, [r12 + S_TOP]
    call .num
    mov eax, [r12 + S_RIGHT]
    call .num
    mov eax, [r12 + S_BOTTOM]
    call .num
    mov eax, [r12 + S_LEFT]
    call .num
    mov eax, [r12 + S_WIDTH]
    call .num
    mov eax, [r12 + S_HEIGHT]
    call .num
    mov eax, [r12 + S_BG]
    call .num
    mov eax, [r12 + S_COLOR]
    call .num
    mov eax, [r12 + S_ZINDEX]
    call .num
    movzx eax, byte [r12 + S_OTRANS]
    call .num
    movzx eax, byte [r12 + S_SCALE]
    call .num
    movzx eax, byte [r12 + S_OVER]
    call .num
    movzx eax, byte [r12 + S_BOXS]
    call .num
    mov ebx, S_MT
.m:
    mov eax, [r12 + rbx]
    call .num
    add ebx, 4
    cmp ebx, S_PL
    jbe .m
    movzx eax, byte [r12 + S_BOLD]
    call .num
    mov eax, [r12 + S_BW]
    call .num
    lea rax, [css_cs_txt]
    mov rdx, r13
    sub rdx, rax
    dec rdx                     ; senza l'ultima virgola
    pop r13
    pop r12
    pop rbx
    ret
.num:                           ; eax (con segno, 32 bit) e una virgola in fondo a r13
    movsxd rax, eax
    test rax, rax
    jns .p
    mov byte [r13], '-'
    inc r13
    neg rax
.p:
    lea rsi, [rsp - 40]         ; cifre al contrario sotto la pila (zona rossa)
    mov rdi, rsi
    mov ecx, 10
.d:
    xor edx, edx
    div rcx
    add dl, '0'
    mov [rdi], dl
    inc rdi
    test rax, rax
    jnz .d
.c:
    dec rdi
    mov al, [rdi]
    mov [r13], al
    inc r13
    cmp rdi, rsi
    ja .c
    mov byte [r13], ','
    inc r13
    ret

; --- GIRINO_STYLE (sviluppo) ---------------------------------------------------
; dbg_node: rdi = nodo -> stampa tag#id.classi (e lo scope ombra)
global dbg_node
dbg_node:
    push rbx
    mov rbx, rdi
    mov rsi, [rbx + N_TEXT]
    mov rdx, [rbx + N_TLEN]
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    je .t
    mov rsi, s_dbgnn
    mov edx, 1
.t:
    call out_str
    mov rdx, [rbx + N_IDLEN]
    test rdx, rdx
    jz .c
    mov al, '#'
    call out_char
    mov rsi, [rbx + N_ID]
    call out_str
.c:
    mov rdx, [rbx + N_CLASSLEN]
    test rdx, rdx
    jz .s
    mov al, '.'
    call out_char
    mov rsi, [rbx + N_CLASS]
.cl:
    mov al, [rsi]
    cmp al, ' '
    jne .cc
    mov al, '.'
.cc:
    call out_char
    inc rsi
    dec rdx
    jnz .cl
.s:
    cmp qword [rbx + N_SCOPE], 0
    je .o
    mov al, '@'                 ; dentro una radice ombra
    call out_char
.o:
    pop rbx
    ret

; dbg_rule: rdi = regola che si applica
dbg_rule:
    push rbx
    mov rbx, rdi
    mov rsi, s_dbgr
    call out_cstr
    mov eax, [rbx + R_KIND]
    call out_num
    cmp qword [rbx + R_SCOPE], 0
    je .d
    mov al, '@'
    call out_char
.d:
    mov al, ' '
    call out_char
    mov rsi, [rbx + R_SEL]
    mov rdx, [rbx + R_SLEN]
    call out_str
    mov rsi, s_dbgob
    call out_cstr
    mov rsi, [rbx + R_DECL]
    mov rdx, [rbx + R_DLEN]
    cmp rdx, 600
    jbe .p
    mov edx, 600
.p:
    call out_str
    mov rsi, s_dbgcb
    call out_cstr
    pop rbx
    ret

; dbg_style: rdi = stile calcolato -> i valori principali
dbg_style:
    push rbx
    mov rbx, rdi
    mov rsi, s_dbgv
    call out_cstr
    movzx eax, byte [rbx + S_DISPLAY]
    call out_num
    mov rsi, s_dbgf
    call out_cstr
    mov eax, [rbx + S_FLAGS]
    call out_num
    mov rsi, s_dbgp
    call out_cstr
    mov eax, [rbx + S_POS]
    call out_num
    xor ecx, ecx
.l:
    mov al, ' '
    call out_char
    movsxd rax, dword [rbx + rcx]
    cmp ecx, S_TOP
    jb .n
    push rcx
    call out_num
    pop rcx
.n:
    add ecx, 4
    cmp ecx, S_LEFT
    jbe .l
    mov rsi, s_dbgwh
    call out_cstr
    movsxd rax, dword [rbx + S_WIDTH]
    call out_num
    mov al, ' '
    call out_char
    movsxd rax, dword [rbx + S_HEIGHT]
    call out_num
    mov rsi, s_dbgbg
    call out_cstr
    mov eax, [rbx + S_BG]
    call out_num
    mov rsi, s_dbgz
    call out_cstr
    movsxd rax, dword [rbx + S_ZINDEX]
    call out_num
    mov al, 10
    call out_char
    call out_flush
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
    push r13
    push r14
    mov rbx, rdi
    mov r12, rsi
    xor r14d, r14d              ; pseudo-elementi possibili
    xor eax, eax                ; il riquadro lo rifa' l'impaginazione
    mov [rbx + N_X], rax
    mov [rbx + N_W], rax
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    jne .kids
    call style_node
    mov r12, rax
    mov r14d, [sn_pemask]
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
    cmp qword [r12 + S_TXP], 0  ; transform: contenitore degli absolute e spostato dopo, come relative
    je .notr
    cmp dword [r12 + S_POS], POS_STATIC
    jne .notr
    mov dword [r12 + S_POS], POS_RELATIVE
    mov eax, AUTO
    mov [r12 + S_TOP], eax
    mov [r12 + S_RIGHT], eax
    mov [r12 + S_BOTTOM], eax
    mov [r12 + S_LEFT], eax
.notr:
    mov eax, [r12 + S_FLAGS]    ; opacity: 0 e visibility: hidden: spazio si', disegno no (item_boxes)
    test eax, SF_OPAC0
    jz .vis
    cmp dword [r12 + S_POS], POS_ABSOLUTE
    je .hide
    cmp dword [r12 + S_POS], POS_FIXED
    je .hide
    test eax, SF_ANIM           ; un'animazione lo deve far apparire: si vede
    jnz .vis
    cmp byte [r12 + S_DISPLAY], D_INLINE    ; in riga resta (spesso e' l'inizio di un'animazione)
    je .vis
.hide:
    mov byte [r12 + S_INVIS], 1
.vis:
    cmp byte [r12 + S_DISPLAY], D_NONE
    je .out                     ; invisibile: i figli non servono
.kids:
    mov r13, rbx
    mov rbx, [rbx + N_FIRST]
.l:
    test rbx, rbx
    jz .pe
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    jne .n
    mov rdi, rbx
    mov rsi, r12
    call style_tree
.n:
    mov rbx, [rbx + N_NEXT]
    jmp .l
.pe:                            ; dopo i figli: :first-child e simili non devono vedere i nodi aggiunti
    test r14d, 1
    jz .pe2
    mov rdi, r13
    mov esi, 1
    mov rdx, r12
    call style_pe
.pe2:
    test r14d, 2
    jz .out
    mov rdi, r13
    mov esi, 2
    mov rdx, r12
    call style_pe
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; style_pe: rdi = elemento, esi = 1 ::before / 2 ::after, rdx = suo stile. Se le regole danno content, un
; nodo temporaneo (arena di lavoro) entra come primo o ultimo figlio; pe_remove lo toglie a fine impaginazione
style_pe:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12d, esi
    mov r13, rdx
    cmp dword [rbx + N_TAG], T_IMG      ; immagini, campi, a capo: niente pseudo-elementi
    je .out
    cmp dword [rbx + N_TAG], T_INPUT
    je .out
    cmp dword [rbx + N_TAG], T_TEXTAREA
    je .out
    cmp dword [rbx + N_TAG], T_SELECT
    je .out
    cmp dword [rbx + N_TAG], T_BR
    je .out
    cmp dword [rbx + N_TAG], T_SVG
    je .out
    mov [sn_pe], r12d
    mov [pe_el], rbx
    mov dword [pe_has], 0
    mov dword [pe_len], 0
    mov edi, S_SIZEOF
    call salloc
    mov [css_into], rax
    push qword [css_dbg_on]
    mov qword [css_dbg_on], 0
    mov rdi, rbx
    mov rsi, r13
    call style_node
    pop qword [css_dbg_on]
    mov qword [css_into], 0
    mov dword [sn_pe], 0
    mov r14, rax
    cmp dword [pe_has], 0
    je .out
    cmp byte [r14 + S_DISPLAY], D_NONE
    je .out
    test dword [r14 + S_FLAGS], SF_VHIDDEN | SF_OPAC0
    jnz .out
    cmp byte [r14 + S_DISPLAY], D_TABLE ; clearfix: un blocco
    jne .nt
    test dword [r14 + S_FLAGS], SF_FLEX
    jnz .nt
    mov byte [r14 + S_DISPLAY], D_BLOCK
.nt:
    mov eax, [r14 + S_WIDTH]            ; triangoli fatti coi bordi: non si sanno disegnare
    or eax, [r14 + S_HEIGHT]
    jnz .ntr
    cmp dword [r14 + S_BW], 0
    jg .out
.ntr:
    mov edi, N_SIZEOF
    call salloc
    mov r15, rax
    mov dword [r15 + N_TYPE], NT_ELEMENT
    mov dword [r15 + N_NFLAGS], NF_PSEUDO
    lea rax, [k_pebefore]
    mov [r15 + N_TEXT], rax
    mov qword [r15 + N_TLEN], 6
    mov [r15 + N_PARENT], rbx
    mov rax, [rbx + N_SCOPE]
    mov [r15 + N_SCOPE], rax
    mov [r15 + N_STYLE], r14
    mov [r14 + S_NODE], r15
    cmp dword [pe_len], 0
    je .link
    mov edi, N_SIZEOF
    call salloc
    mov dword [rax + N_TYPE], NT_TEXT
    mov dword [rax + N_NFLAGS], NF_PSEUDO
    mov [rax + N_PARENT], r15
    mov rcx, [pe_text]
    mov [rax + N_TEXT], rcx
    mov ecx, [pe_len]
    mov [rax + N_TLEN], rcx
    mov [r15 + N_FIRST], rax
    mov [r15 + N_LAST], rax
.link:
    mov rax, [pe_list]
    mov [r15 + N_HANDLERS], rax
    mov [pe_list], r15
    cmp r12d, 2
    je .last
    mov rax, [rbx + N_FIRST]
    mov [r15 + N_NEXT], rax
    mov [rbx + N_FIRST], r15
    test rax, rax
    jz .f1
    mov [rax + N_PREV], r15
    jmp .out
.f1:
    mov [rbx + N_LAST], r15
    jmp .out
.last:
    mov rax, [rbx + N_LAST]
    mov [r15 + N_PREV], rax
    mov [rbx + N_LAST], r15
    test rax, rax
    jz .l1
    mov [rax + N_NEXT], r15
    jmp .out
.l1:
    mov [rbx + N_FIRST], r15
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; pe_remove: toglie dall'albero i nodi di style_pe, in ordine inverso
pe_remove:
    mov rdi, [pe_list]
.l:
    test rdi, rdi
    jz .d
    mov rax, [rdi + N_PREV]
    mov rcx, [rdi + N_NEXT]
    mov rdx, [rdi + N_PARENT]
    test rax, rax
    jz .p
    mov [rax + N_NEXT], rcx
    jmp .n
.p:
    mov [rdx + N_FIRST], rcx
.n:
    test rcx, rcx
    jz .q
    mov [rcx + N_PREV], rax
    jmp .m
.q:
    mov [rdx + N_LAST], rax
.m:
    mov rdi, [rdi + N_HANDLERS]
    jmp .l
.d:
    mov qword [pe_list], 0
    ret
