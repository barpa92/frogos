; =============================================================================
;  Girino - jsdom.asm: JavaScript <-> pagina
;  Gli elementi del documento hanno un oggetto JavaScript (creato al primo uso e
;  ricordato in N_JS). Le proprieta' dei nodi (textContent, id, style...) non
;  sono memorizzate nell'oggetto: hook_get / hook_set le leggono e scrivono
;  direttamente sul nodo. I metodi e le parti pesanti (selettori, eventi,
;  classList, innerHTML in lettura) sono in dom.js.
; =============================================================================
bits 64
TIMER_MAX equ 1024           ; timer attivi insieme (Instagram ne tiene piu' di 64)
%include "g.inc"
%include "js.inc"

extern galloc, galloc_str, palloc, str_new, str_from_c, str_concat, intern_c, obj_new, arr_new, arr_push, obj_put
extern obj_find, to_string, to_number, to_bool, key_from_value, call_function, js_call_safe
extern script_url_c, script_register, script_id, js_trace
global env_ptr
section .bss
env_ptr: resq 1
proto_map: resq 1               ; __nodeProtos: mappa e 5 prototipi, poi la fermata (in quest'ordine)
proto_slots: resq 5
stop_proto: resq 1
mut_on: resq 1
section .text
extern js_run_script, global_obj, proto_object, str_empty, hook_get, hook_set, hook_in, throw_type
extern node_new, node_append, node_remove, get_attr, set_attr, tag_lookup, text_node_new, html_parse
extern lower_buf, str_eq_c, mem_eq, cstr_len, def_native, global_def, console_write
extern js_parse_program, eval, global_scope, scope_find
extern media_ok, nat_cookie, css_cs_text
extern nat_media_open, nat_media_info, nat_media_play, nat_media_stop, nat_media_done, nat_video_frame, nat_sb_new, nat_sb_append, nat_sb_info, nat_ms_attach, nat_media_pump
extern req_method, req_headers, req_body, req_blen, resp_status, resp_hdr, resp_hlen, final_url
extern doc_ref, report_prefixed, trace_calls, css_collect, css_scope
extern data_decode, intern_bytes
extern sel_touch, css_attr_mut, layout_sync, url_same_doc, scroll, scroll_js, view_w, media_h, css_gen
extern fetch, url_resolve, copy_cstr, cur_url, win_w, win_h, page_h, num_to_str, js_typeof

%macro DEFN 3
section .rodata
%%n: db %2, 0
section .text
    mov rdi, %1
    lea rsi, [%%n]
    lea rdx, [%3]
    call def_native
%endmacro

section .rodata
c_proto_element: db "__proto_element", 0
c_mutset: db "__mutSet", 0
c_document: db "document", 0
c_dispatch: db "__userClick", 0
c_keyevent: db "__keyEvent", 0
c_valueattr: db "value", 0
c_selattr: db "selected", 0
c_fireload: db "__fireLoad", 0
c_innerHTML_fn: db "__innerHTML", 0
c_outerHTML_fn: db "__outerHTML", 0
c_classList_fn: db "__classList", 0
c_innerWidth: db "innerWidth", 0
c_innerHeight: db "innerHeight", 0
c_location: db "location", 0
c_histgo:   db "__histGo", 0
c_click: db "click", 0
c_src: db "src", 0
c_modsrc: db "__modsrc", 0
c_curscript: db "__curScript", 0
c_modurl: db "__modurl", 0
modcall: db "__runModule(__modsrc, __modurl);"
modcall_len equ $ - modcall
mapcall: db "__addImportMap(__modsrc, __modurl);"
mapcall_len equ $ - mapcall
c_type: db "type", 0
c_style: db "style", 0
c_styleproto: db "__styleProto", 0
c_id: db "id", 0
c_class: db "class", 0
c_empty: db 0
c_loading: db "complete", 0
c_donot: db "none", 0
c_dom_dirty: db 0
dom_prelude: incbin "dom.js"
dom_prelude_end:

section .bss
focus_node: resq 1
focus_col:  resd 1
focus_line: resd 1
global k_href, k_csstext, dom_root, dom_dirty, pending_nav, proto_element, doc_wrapper
dom_root:       resq 1
dom_dirty:      resb 8
pending_nav:    resb 2048
nav_flag:       resb 8
proto_element:  resq 1
k_href:         resq 1
k_csstext:      resq 1
doc_wrapper:    resq 1
loc_obj:        resq 1
hist_url:       resb 2048
getter_keys:    resq 80
setter_keys:    resq 40
style_obj_cache: resq 1
url_buf:        resb 2048
ts_buf:         resq 2
alignb 8
timers:         resb TIMER_MAX * 48
fx_bg:          resb 1          ; nat_fetchx chiamata da __fetchBg
timer_seq:      resq 1
nav_back:       resb 8
np_on:          resb 8          ; navigazione in attesa con POST (modulo inviato)
np_body:        resq 1          ; corpo (mmap, np_cap byte), np_len byte
np_len:         resq 1
np_cap:         resq 1
np_hdr:         resb 1024       ; "Content-Type: ...\r\n"

section .text
extern bg_tick, bg_delay, bg_add, bg_data, bg_len, iw_add, img_stat
global find_global, wrap_node, now_ms2
global dom_hist_go, dom_key, focus_node, focus_col, focus_line, js_dom_init, dom_run_scripts, dom_click, timers_run, timers_delay, nav_pending, nav_is_back, nav_post_arm

; find_global: rdi = nome (C) -> rax = valore, edx = 1 se esiste (ambiente globale, poi window)
find_global:
    call intern_c
    mov rsi, rax
    push rsi
    mov rdi, [global_scope]
    call scope_find
    pop rsi
    test rax, rax
    jnz .got
    mov rdi, [global_obj]
    call obj_find
    test rax, rax
    jz .no
.got:
    mov rax, [rax + 8]
    mov edx, 1
    ret
.no:
    xor eax, eax
    xor edx, edx
    ret

; ---------------------------------------------------------------------------------
; Oggetti
; wrap_node: rdi = nodo -> rax = valore (oggetto)
wrap_node:
    mov rax, [rdi + N_JS]
    test rax, rax
    jnz .have
    push rdi
    call pick_proto
    mov rdi, rax
    call obj_new
    mov dword [rax + O_CLASS], C_ELEMENT
    pop rdi
    mov [rax + O_X], rdi
    mov [rdi + N_JS], rax
.have:
    mov rcx, OBJ_TAG
    or rax, rcx
    ret

; pick_proto: rdi = nodo -> rax = prototipo del suo oggetto JavaScript (HTMLDivElement.prototype,
; Text.prototype...: tabelle date da dom.js con __nodeProtos; senza, __proto_element)
pick_proto:
    push rbx
    mov rbx, rdi
    mov eax, [rbx + N_TYPE]
    mov rcx, [proto_slots + 8]
    cmp eax, NT_TEXT
    je .slot
    mov rcx, [proto_slots + 16]
    cmp eax, NT_COMMENT
    je .slot
    mov rcx, [proto_slots + 24]
    cmp eax, NT_DOCUMENT
    je .slot
    mov rcx, [proto_slots + 32]
    mov rdx, [rbx + N_TEXT]
    cmp qword [rbx + N_TLEN], 0
    je .el
    cmp byte [rdx], '#'
    je .slot
.el:
    mov rdi, [proto_map]
    test rdi, rdi
    jz .def
    mov rdi, [rbx + N_TEXT]
    mov rsi, [rbx + N_TLEN]
    call intern_bytes
    mov rsi, rax
    mov rdi, [proto_map]
    call obj_find
    test rax, rax
    jz .def
    mov rcx, [rax + 8]
    mov rax, rcx
    shr rax, 48
    cmp eax, 0xFFFB
    jne .def
    mov rax, PTR_MASK
    and rcx, rax
    jmp .slot
.def:
    mov rcx, [proto_slots]
.slot:
    mov rax, rcx
    test rax, rax
    jnz .r
    mov rax, [proto_element]
.r:
    pop rbx
    ret

; __nodeProtos(mappa, elemento, testo, commento, documento, frammento, fermata): i prototipi dei nodi
; (mappa: nome del tag minuscolo -> prototipo); fermata = HTMLElement.prototype (vedi hook_skip)
nat_nodeprotos:
    xor ecx, ecx
.l:
    cmp ecx, 7
    jae .d
    xor eax, eax
    cmp rcx, rdx
    jae .put
    mov rax, [rsi + rcx * 8]
    mov r8, rax
    shr r8, 48
    cmp r8d, 0xFFFB
    jne .zero
    mov r8, PTR_MASK
    and rax, r8
    jmp .put
.zero:
    xor eax, eax
.put:
    lea r8, [proto_map]
    mov [r8 + rcx * 8], rax
    inc ecx
    jmp .l
.d:
    mov rax, V_UNDEF
    ret

; hook_skip: rdi = oggetto, rsi = chiave -> eax = 1 se un prototipo tra l'oggetto e HTMLElement.prototype
; (la classe di un custom element) definisce la chiave: allora vale quella, non la proprieta' del nodo
hook_skip:
    mov rdi, [rdi + O_PROTO]
.l:
    test rdi, rdi
    jz .no
    cmp rdi, [proto_element]
    je .no
    cmp rdi, [stop_proto]
    je .no
    push rdi
    push rsi
    call obj_find
    pop rsi
    pop rdi
    test rax, rax
    jnz .yes
    mov rdi, [rdi + O_PROTO]
    jmp .l
.yes:
    mov eax, 1
    ret
.no:
    xor eax, eax
    ret

; __mutOn(b): dopo ogni proprieta' del nodo scritta (innerHTML, id...) si chiama __mutSet(el, chiave)
nat_muton:
    mov rdi, [rsi]
    call to_bool
    mov [mut_on], al
    mov rax, V_UNDEF
    ret

%include "shadow.inc"
%include "domfast.inc"

; unwrap: rdi = valore -> rax = nodo, 0 se non e' un elemento
unwrap:
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFB
    jne .no
    mov rax, PTR_MASK
    and rax, rdi
    cmp dword [rax + O_CLASS], C_ELEMENT
    jne .no
    cmp qword [rax + O_Y], 0
    jne .no
    mov rax, [rax + O_X]
    ret
.no:
    xor eax, eax
    ret

; v_str: rdi = byte, rsi = lunghezza -> rax = stringa (valore), edx = 1
v_str:
    call str_new
    mov rcx, STR_TAG
    or rax, rcx
    mov edx, 1
    ret
v_node:                         ; rdi = nodo o 0 -> rax = valore, edx = 1
    test rdi, rdi
    jz .null
    call wrap_node
    mov edx, 1
    ret
.null:
    mov rax, V_NULL
    mov edx, 1
    ret
v_num:                          ; rax = intero -> numero, edx = 1
    cvtsi2sd xmm0, rax
    movq rax, xmm0
    mov edx, 1
    ret

; cs_of: rdi = valore -> rax = byte della stringa, rdx = lunghezza
global cs_of, unwrap
cs_of:
    call to_string
    mov rdx, rax
    mov edx, [rax + JS_LEN]
    add rax, JS_DATA
    ret

; copy_lower: rdi = valore stringa -> rax = copia minuscola (byte), rdx = lunghezza
copy_lower:
    push rbx
    call to_string
    mov rdi, rax
    add rdi, JS_DATA
    mov esi, [rax + JS_LEN]
    mov rbx, rsi
    call str_new
    lea rdi, [rax + JS_DATA]
    push rax
    mov rdx, rbx                ; lower_buf vuole la lunghezza in rdx
    call lower_buf
    pop rax
    add rax, JS_DATA
    mov rdx, rbx
    pop rbx
    ret

; ---------------------------------------------------------------------------------
;  Testo e ricerca
; text_walk: rdi = nodo, rsi = destinazione (0 = solo contare) -> rax = byte
text_walk:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    xor r13d, r13d
    cmp dword [rbx + N_TYPE], NT_TEXT
    jne .kids
    mov rcx, [rbx + N_TLEN]
    mov r13, rcx
    test r12, r12
    jz .done
    mov rsi, [rbx + N_TEXT]
    mov rdi, r12
    rep movsb
    jmp .done
.kids:
    mov rbx, [rbx + N_FIRST]
.l:
    test rbx, rbx
    jz .done
    mov rdi, rbx
    mov rsi, r12
    test rsi, rsi
    jz .c
    add rsi, r13
.c:
    call text_walk
    add r13, rax
    mov rbx, [rbx + N_NEXT]
    jmp .l
.done:
    mov rax, r13
    pop r13
    pop r12
    pop rbx
    ret

; find_tag: rdi = nodo, esi = tag -> rax = primo elemento con quel tag
find_tag:
    push rbx
    push r12
    mov rbx, rdi
    mov r12d, esi
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    jne .k
    cmp [rbx + N_TAG], r12d
    je .found
.k:
    mov rbx, [rbx + N_FIRST]
.l:
    test rbx, rbx
    jz .none
    mov rdi, rbx
    mov esi, r12d
    call find_tag
    test rax, rax
    jnz .out
    mov rbx, [rbx + N_NEXT]
    jmp .l
.found:
    mov rax, rbx
    jmp .out
.none:
    xor eax, eax
.out:
    pop r12
    pop rbx
    ret

; find_id: rdi = nodo, rsi = id (byte), rdx = lunghezza -> rax = elemento
find_id:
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
    mov rsi, r12
    mov rdx, r13
    call mem_eq
    test eax, eax
    jnz .found
.k:
    mov rbx, [rbx + N_FIRST]
.l:
    test rbx, rbx
    jz .none
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call find_id
    test rax, rax
    jnz .out
    mov rbx, [rbx + N_NEXT]
    jmp .l
.found:
    mov rax, rbx
    jmp .out
.none:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; set_text: rdi = nodo, rsi = valore -> sostituisce i figli con un testo
set_text:
    push rbx
    push r12
    mov rbx, rdi
    mov rdi, rsi
    call cs_of
    mov r12, rax
    cmp dword [rbx + N_TYPE], NT_TEXT   ; nodo di testo o commento: cambia il suo contenuto
    je .own
    cmp dword [rbx + N_TYPE], NT_COMMENT
    je .own
    push rdx
    mov rdi, rbx                ; i vecchi figli si staccano davvero (prima restava loro il genitore)
    call clear_kids
    pop rdx
    test rdx, rdx
    jz .r
    mov rsi, r12
    call text_node_new
    mov rdi, rbx
    mov rsi, rax
    call node_append
.r:
    mov byte [dom_dirty], 1
    pop r12
    pop rbx
    ret
.own:
    mov [rbx + N_TEXT], r12
    mov [rbx + N_TLEN], rdx
    jmp .r

; clear_kids: rdi = nodo: toglie tutti i figli (parent/prev/next azzerati)
clear_kids:
    push rbx
    mov rbx, rdi
.l:
    mov rdi, [rbx + N_FIRST]
    test rdi, rdi
    jz .r
    call node_remove
    jmp .l
.r:
    pop rbx
    ret

; set_html: rdi = nodo, rsi = valore
set_html:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov rdi, rsi
    call cs_of
    mov r12, rax
    mov r13, rdx
    lea rdi, [rdx + 16]
    call palloc
    mov rdi, rax
    push rax
    mov rsi, r12
    mov rcx, r13
    rep movsb
    pop rsi                     ; copia modificabile
    mov rdi, rbx                ; i vecchi figli si staccano davvero
    call clear_kids
    mov rdi, rbx
    mov rdx, r13
    call html_parse
    mov byte [dom_dirty], 1
    pop r13
    pop r12
    pop rbx
    ret

; ---------------------------------------------------------------------------------
;  Attributi
; attr_get_str: rdi = nodo, rsi = nome (C) -> rax = valore stringa ("" se manca), edx = 1
attr_get_str:
    call get_attr
    test rax, rax
    jnz .have
    mov rax, STR_TAG
    or rax, [str_empty]
    mov edx, 1
    ret
.have:
    mov rdi, rax
    mov rsi, rdx
    jmp v_str

; attr_set_val: rdi = nodo, rsi = nome (byte), rdx = lunghezza del nome, rcx = valore (JS)
attr_set_val:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rdi, rcx
    call cs_of
    mov rcx, rax
    mov r8, rdx
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call set_attr
    mov byte [dom_dirty], 1
    cmp dword [rbx + N_TAG], T_IMG  ; src nuovo: un altro evento load
    jne .r
    cmp r13, 3
    jne .r
    cmp word [r12], 'sr'
    jne .r
    cmp byte [r12 + 2], 'c'
    jne .r
    mov rdi, rbx
    call iw_add
.r:
    pop r13
    pop r12
    pop rbx
    ret

; attr_remove: rdi = nodo, rsi = nome (byte), rdx = lunghezza
attr_remove:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    lea r8, [rbx + N_ATTRS]     ; r8 = dove sta il puntatore da riscrivere
.l:
    mov rax, [r8]
    test rax, rax
    jz .out
    cmp [rax + A_NLEN], r13
    jne .n
    push rax
    push r8
    mov rdi, [rax + A_NAME]
    mov rsi, r12
    mov rdx, r13
    call mem_eq
    mov ecx, eax
    pop r8
    pop rax
    test ecx, ecx
    jnz .del
.n:
    lea r8, [rax + A_NEXT]
    jmp .l
.del:
    push rax
    push r8
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    mov rcx, [rax + A_VAL]
    mov r8, [rax + A_VLEN]
    xor r9d, r9d
    mov r10, -1
    call css_attr_mut
    pop r8
    pop rax
    mov rcx, [rax + A_NEXT]
    mov [r8], rcx
    cmp r13, 2
    jne .nid
    cmp word [r12], 'id'
    jne .nid
    mov qword [rbx + N_ID], 0
    mov qword [rbx + N_IDLEN], 0
.nid:
    cmp r13, 5
    jne .done
    cmp dword [r12], 'clas'
    jne .done
    cmp byte [r12 + 4], 's'
    jne .done
    mov qword [rbx + N_CLASS], 0
    mov qword [rbx + N_CLASSLEN], 0
.done:
    mov byte [dom_dirty], 1
.out:
    pop r13
    pop r12
    pop rbx
    ret

; style_put: rdi = nodo, rsi = proprieta' (byte), rdx = lunghezza, rcx = valore (byte), r8 = lunghezza
; riscrive l'attributo style: tolta la vecchia dichiarazione, in fondo "proprieta': valore;"
style_put:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov r15, r8
    lea rdi, [c_style]
    mov rsi, rdi
    mov rdi, rbx
    call get_attr
    mov rbp, rax                ; vecchio testo
    push rdx                    ; sua lunghezza
    lea rdi, [rdx + 8]
    add rdi, r13
    add rdi, r15
    call palloc
    mov r9, rax                 ; destinazione
    mov r10, rax
    pop rdx
    ; copia le dichiarazioni vecchie tranne quella con lo stesso nome
    test rbp, rbp
    jz .add
    lea r11, [rbp + rdx]        ; fine
.d:
    cmp rbp, r11
    jae .add
    mov rsi, rbp                ; inizio dichiarazione
.e:
    cmp rbp, r11
    jae .eend
    cmp byte [rbp], ';'
    je .eend
    inc rbp
    jmp .e
.eend:
    mov rcx, rbp                ; fine (sul ';' o su r11)
    cmp rbp, r11
    jae .nosemi
    inc rbp
.nosemi:
    ; nome: fino ai due punti, senza spazi iniziali
    mov rdi, rsi
.sk:
    cmp rdi, rcx
    jae .skip
    cmp byte [rdi], ' '
    ja .nm
    inc rdi
    jmp .sk
.nm:
    mov rax, rdi
.nl:
    cmp rax, rcx
    jae .keep
    cmp byte [rax], ':'
    je .nend
    inc rax
    jmp .nl
.nend:
    ; rdi..rax = nome
    sub rax, rdi
    cmp rax, r13
    jne .keep
    push rsi
    push rcx
    push rdi
    mov rsi, r12
    mov rdx, r13
    call mem_eq
    mov r8d, eax
    pop rdi
    pop rcx
    pop rsi
    test r8d, r8d
    jnz .skip
.keep:
    push rcx
    sub rcx, rsi
    mov rdi, r9
    rep movsb
    mov byte [rdi], ';'
    inc rdi
    mov r9, rdi
    pop rcx
.skip:
    jmp .d
.add:
    mov rdi, r9
    mov rsi, r12
    mov rcx, r13
    rep movsb
    mov byte [rdi], ':'
    inc rdi
    mov rsi, r14
    mov rcx, r15
    rep movsb
    mov byte [rdi], ';'
    inc rdi
    mov rcx, rdi
    sub rcx, r10
    mov r8, rcx
    mov rcx, r10
    mov rdi, rbx
    lea rsi, [c_style]
    mov edx, 5
    call set_attr
    mov byte [dom_dirty], 1
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; style_find: rdi = nodo, rsi = proprieta' (byte), rdx = lunghezza -> rax = valore (byte), rdx = lunghezza
style_find:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rsi
    mov r13, rdx
    lea rsi, [c_style]
    call get_attr
    xor ebx, ebx
    test rax, rax
    jz .none
    mov rbx, rax                ; cursore
    lea r14, [rax + rdx]        ; fine
.d:
    cmp rbx, r14
    jae .none
    mov rsi, rbx
.e:
    cmp rbx, r14
    jae .eend
    cmp byte [rbx], ';'
    je .eend
    inc rbx
    jmp .e
.eend:
    mov rcx, rbx
    cmp rbx, r14
    jae .ns
    inc rbx
.ns:
    mov rdi, rsi
.sk:
    cmp rdi, rcx
    jae .d
    cmp byte [rdi], ' '
    ja .nm
    inc rdi
    jmp .sk
.nm:
    mov rax, rdi
.nl:
    cmp rax, rcx
    jae .d
    cmp byte [rax], ':'
    je .nend
    inc rax
    jmp .nl
.nend:
    mov r8, rax
    sub r8, rdi
    cmp r8, r13
    jne .d
    push rsi
    push rcx
    push rax
    mov rsi, r12
    mov rdx, r13
    call mem_eq
    mov r9d, eax
    pop rax
    pop rcx
    pop rsi
    test r9d, r9d
    jz .d
    lea rax, [rax + 1]          ; valore: dopo i due punti, senza spazi
.vs:
    cmp rax, rcx
    jae .vend
    cmp byte [rax], ' '
    ja .vend
    inc rax
    jmp .vs
.vend:
    mov rdx, rcx
    sub rdx, rax
    jmp .out
.none:
    xor eax, eax
    xor edx, edx
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; kebab: rdi = valore JS (nome camelCase) -> rax = copia in minuscolo con '-' , rdx = lunghezza
kebab:
    push rbx
    push r12
    call to_string
    mov r12, rax
    mov edi, [r12 + JS_LEN]
    lea rdi, [rdi*2 + 8]
    call palloc
    mov rbx, rax
    mov rdi, rax
    lea rsi, [r12 + JS_DATA]
    mov ecx, [r12 + JS_LEN]
.l:
    test ecx, ecx
    jz .d
    mov al, [rsi]
    cmp al, 'A'
    jb .c
    cmp al, 'Z'
    ja .c
    mov byte [rdi], '-'
    inc rdi
    add al, 32
.c:
    mov [rdi], al
    inc rdi
    inc rsi
    dec ecx
    jmp .l
.d:
    mov rax, rbx
    mov rdx, rdi
    sub rdx, rbx
    pop r12
    pop rbx
    ret

; ============================================================================
;  Proprieta' che si leggono dal nodo (tabella in fondo al file)
;  Lettura: rdi = nodo, rsi = oggetto; torna rax = valore, edx = 1
;  Scrittura: rdi = nodo, rsi = oggetto, rdx = valore; torna eax = 1
; ============================================================================
%macro AGET 2                   ; AGET etichetta, "attributo"
section .rodata
%%a: db %2, 0
section .text
%1:
    lea rsi, [%%a]
    jmp attr_get_str
%endmacro
%macro ASET 2                   ; ASET etichetta, "attributo"
section .rodata
%%a: db %2, 0
section .text
%1:
    lea rsi, [%%a]
    mov ecx, %%e - %%a - 1
    jmp attr_set_str
section .rodata
%%e:
section .text
%endmacro
%macro ABOOLGET 2
section .rodata
%%a: db %2, 0
section .text
%1:
    lea rsi, [%%a]
    call get_attr
    test rax, rax
    mov rax, V_FALSE
    mov rcx, V_TRUE
    cmovnz rax, rcx
    mov edx, 1
    ret
%endmacro
%macro ABOOLSET 2
section .rodata
%%a: db %2, 0
section .text
%1:
    mov rbx, rdi
    mov rdi, rdx
    call to_bool
    mov rdi, rbx
    lea rsi, [%%a]
    mov edx, %%e - %%a - 1
    test eax, eax
    jz %%rm
    lea rcx, [c_empty]
    xor r8d, r8d
    call set_attr
    mov byte [dom_dirty], 1
    mov eax, 1
    ret
%%rm:
    call attr_remove
    mov eax, 1
    ret
section .rodata
%%e:
section .text
%endmacro

; attr_set_str: rdi = nodo, rsi = nome (byte), ecx = lunghezza del nome, rdx = valore
attr_set_str:
    push rcx
    mov rcx, rdx
    pop rdx
    mov edx, edx
    call attr_set_val
    mov eax, 1
    ret

AGET g_id, "id"
AGET g_class, "class"
AGET g_href, "href"
AGET g_src, "src"
g_value:
    mov eax, [rdi + N_TAG]
    cmp eax, T_TEXTAREA
    je .ta
    cmp eax, T_SELECT
    je .sel
    lea rsi, [c_valueattr]
    jmp attr_get_str
.ta:
    push rdi
    lea rsi, [c_valueattr]
    call get_attr
    pop rdi
    test rax, rax
    jz g_text
    lea rsi, [c_valueattr]
    jmp attr_get_str
.sel:
    push rbx
    xor ebx, ebx
    mov rax, [rdi + N_FIRST]
    push rdi
.s1:
    test rax, rax
    jz .s3
    cmp dword [rax + N_TYPE], NT_ELEMENT
    jne .sn
    test rbx, rbx
    cmovz rbx, rax
    push rax
    mov rdi, rax
    lea rsi, [c_selattr]
    call get_attr
    mov rcx, rax
    pop rax
    test rcx, rcx
    jz .sn
    mov rbx, rax
    jmp .s3
.sn:
    mov rax, [rax + N_NEXT]
    jmp .s1
.s3:
    pop rdi
    test rbx, rbx
    jz .none
    mov rdi, rbx
    push rdi
    lea rsi, [c_valueattr]
    call get_attr
    pop rdi
    pop rbx
    test rax, rax
    jz g_text
    lea rsi, [c_valueattr]
    jmp attr_get_str
.none:
    pop rbx
    mov rax, STR_TAG
    or rax, [str_empty]
    mov edx, 1
    ret
AGET g_type, "type"
AGET g_name, "name"
AGET g_alt, "alt"
AGET g_placeholder, "placeholder"
ABOOLGET g_checked, "checked"
ABOOLGET g_disabled, "disabled"
ASET s_id, "id"
ASET s_class, "class"
ASET s_href, "href"
ASET s_src, "src"
ASET s_value, "value"
ASET s_type, "type"
ASET s_name, "name"
ASET s_alt, "alt"
ASET s_placeholder, "placeholder"
ABOOLSET s_checked, "checked"
ABOOLSET s_disabled, "disabled"

g_title:                        ; title: nel documento il testo di <title>
    cmp dword [rdi + N_TYPE], NT_DOCUMENT
    je .doc
    lea rsi, [c_title]
    jmp attr_get_str
.doc:
    mov esi, T_TITLE
    call find_tag
    test rax, rax
    jz .empty
    mov rdi, rax
    jmp g_text
.empty:
    mov rax, STR_TAG
    or rax, [str_empty]
    mov edx, 1
    ret
s_title:
    cmp dword [rdi + N_TYPE], NT_DOCUMENT
    je .doc
    mov rcx, rdx
    mov rdx, 5
    lea rsi, [c_title]
    call attr_set_val
    mov eax, 1
    ret
.doc:
    push rdx
    mov esi, T_TITLE
    call find_tag
    pop rsi
    test rax, rax
    jz .r
    mov rdi, rax
    call set_text
.r:
    mov eax, 1
    ret
section .rodata
c_title: db "title", 0
section .text

g_nodetype:
    mov eax, [rdi + N_TYPE]
    cmp eax, NT_ELEMENT         ; un frammento (DocumentFragment) e' un elemento "#document-fragment": 11
    jne v_num_u
    cmp qword [rdi + N_TLEN], 18
    jne v_num_u
    mov rcx, [rdi + N_TEXT]
    cmp byte [rcx], '#'
    jne v_num_u
    mov eax, 11
    jmp v_num_u
v_num_u:
    mov eax, eax
    mov rax, rax
    cvtsi2sd xmm0, rax
    movq rax, xmm0
    mov edx, 1
    ret

g_nodename:
    mov eax, [rdi + N_TYPE]
    cmp eax, NT_ELEMENT
    je .el
    lea rdi, [c_text_name]
    cmp eax, NT_TEXT
    je .s
    lea rdi, [c_comment_name]
    cmp eax, NT_COMMENT
    je .s
    lea rdi, [c_doc_name]
.s:
    call str_from_c
    mov rcx, STR_TAG
    or rax, rcx
    mov edx, 1
    ret
.el:
    mov rsi, [rdi + N_TLEN]
    mov rdi, [rdi + N_TEXT]
    push rsi
    call str_new
    pop rcx
    cmp byte [rax + JS_DATA], '#'   ; #document-fragment resta minuscolo
    jne .up
    xor ecx, ecx
.up:
    lea rdx, [rax + JS_DATA]
    push rax
.u:
    test rcx, rcx
    jz .d
    mov al, [rdx]
    cmp al, 'a'
    jb .n
    cmp al, 'z'
    ja .n
    sub al, 32
    mov [rdx], al
.n:
    inc rdx
    dec rcx
    jmp .u
.d:
    pop rax
    mov rcx, STR_TAG
    or rax, rcx
    mov edx, 1
    ret
section .rodata
c_text_name: db "#text", 0
c_comment_name: db "#comment", 0
c_doc_name: db "#document", 0
section .text

g_text:                         ; textContent e simili
    cmp dword [rdi + N_TYPE], NT_COMMENT    ; commento: il suo testo (text_walk salta i commenti)
    jne .walk
    mov rsi, [rdi + N_TLEN]
    mov rdi, [rdi + N_TEXT]
    call str_new
    mov rcx, STR_TAG
    or rax, rcx
    mov edx, 1
    ret
.walk:
    push rbx
    push r12
    mov rbx, rdi
    xor esi, esi
    call text_walk
    mov r12, rax
    lea rdi, [rax + 16]
    call galloc
    mov [rax + JS_LEN], r12d
    push rax
    lea rsi, [rax + JS_DATA]
    mov rdi, rbx
    call text_walk
    pop rax
    mov rcx, STR_TAG
    or rax, rcx
    mov edx, 1
    pop r12
    pop rbx
    ret

; data e nodeValue valgono solo per testo e commenti: su un elemento data e' una proprieta'
; qualunque (YouTube ci tiene i suoi dati) e nodeValue e' null
g_cdata:
    cmp dword [rdi + N_TYPE], NT_TEXT
    je g_text
    cmp dword [rdi + N_TYPE], NT_COMMENT
    je g_text
    xor edx, edx                ; non gestita: la si cerca fra le proprieta'
    xor eax, eax
    ret
g_nodevalue:
    cmp dword [rdi + N_TYPE], NT_TEXT
    je g_text
    cmp dword [rdi + N_TYPE], NT_COMMENT
    je g_text
    mov rax, V_NULL
    mov edx, 1
    ret
s_cdata:
    cmp dword [rdi + N_TYPE], NT_TEXT
    je s_text
    cmp dword [rdi + N_TYPE], NT_COMMENT
    je s_text
    xor eax, eax                ; non gestita: diventa una proprieta' dell'oggetto
    ret
s_nodevalue:
    cmp dword [rdi + N_TYPE], NT_TEXT
    je s_text
    cmp dword [rdi + N_TYPE], NT_COMMENT
    je s_text
    mov eax, 1                  ; su un elemento non fa nulla
    ret
s_text:
    mov rsi, rdx
    call set_text
    mov eax, 1
    ret
s_html:
    mov rsi, rdx
    call set_html
    mov eax, 1
    ret
s_style:
    mov rcx, rdx
    mov rdi, rdi
    lea rsi, [c_style]
    mov edx, 5
    call attr_set_val
    mov eax, 1
    ret

g_parent:
    mov rdi, [rdi + N_PARENT]
    jmp v_node
g_first:
    mov rdi, [rdi + N_FIRST]
    jmp v_node
g_last:
    mov rdi, [rdi + N_LAST]
    jmp v_node
g_next:
    mov rdi, [rdi + N_NEXT]
    jmp v_node
g_prev:
    mov rdi, [rdi + N_PREV]
    jmp v_node
; il primo/ultimo/prossimo/precedente che e' un elemento
%macro ELSKIP 3                 ; etichetta, campo di partenza, campo di avanzamento
%1:
    mov rdi, [rdi + %2]
%%l:
    test rdi, rdi
    jz v_node
    cmp dword [rdi + N_TYPE], NT_ELEMENT
    je v_node
    mov rdi, [rdi + %3]
    jmp %%l
%endmacro
ELSKIP g_elfirst, N_FIRST, N_NEXT
ELSKIP g_ellast, N_LAST, N_PREV
ELSKIP g_elnext, N_NEXT, N_NEXT
ELSKIP g_elprev, N_PREV, N_PREV

%macro KIDS 2                   ; etichetta, 1 = solo elementi
%1:
    push rbx
    push r12
    mov rbx, [rdi + N_FIRST]
    xor edi, edi
    call arr_new
    mov r12, rax
%%l:
    test rbx, rbx
    jz %%d
%if %2
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    jne %%n
%endif
    mov rdi, rbx
    call wrap_node
    mov rdi, r12
    mov rsi, rax
    call arr_push
%%n:
    mov rbx, [rbx + N_NEXT]
    jmp %%l
%%d:
    mov rax, OBJ_TAG
    or rax, r12
    mov edx, 1
    pop r12
    pop rbx
    ret
%endmacro
KIDS g_children, 1
KIDS g_childnodes, 0

g_style:                        ; el.style: un oggetto che scrive nell'attributo style
    mov rax, [rdi + N_HANDLERS]
    test rax, rax
    jnz .have
    push rdi
    push rdi
    lea rdi, [c_styleproto]     ; prototipo con getPropertyValue & co. (dom.js)
    call find_global
    mov rdi, [proto_object]
    test edx, edx
    jz .np
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .np
    mov rdi, PTR_MASK
    and rdi, rax
.np:
    pop rcx
    call obj_new
    mov dword [rax + O_CLASS], C_ELEMENT
    mov qword [rax + O_Y], 1
    pop rdi
    mov [rax + O_X], rdi
    mov [rdi + N_HANDLERS], rax
.have:
    mov rcx, OBJ_TAG
    or rax, rcx
    mov edx, 1
    ret

; funzioni di dom.js chiamate con l'elemento come argomento
%macro JSCALL 2                 ; etichetta, nome (C)
section .rodata
%%n: db %2, 0
section .text
%1:
    lea rsi, [%%n]
    jmp js_with_self
%endmacro
js_with_self:                   ; rdi = nodo, rsi = nome globale
    push rbx
    push r12
    mov rbx, rdi
    mov rdi, rsi
    call find_global
    test edx, edx
    jz .none
    mov r12, rax
    mov rdi, rbx
    call wrap_node
    sub rsp, 16
    mov [rsp], rax
    mov rdi, r12
    mov rsi, V_UNDEF
    mov rdx, rsp
    mov ecx, 1
    call call_function
    add rsp, 16
    mov edx, 1
    pop r12
    pop rbx
    ret
.none:
    mov rax, V_UNDEF
    mov edx, 1
    pop r12
    pop rbx
    ret
JSCALL g_innerhtml, "__innerHTML"
JSCALL g_outerhtml, "__outerHTML"
JSCALL g_classlist, "__classList"
JSCALL g_dataset, "__dataset"

; has_box: rdi = nodo -> eax = -1 se ha un riquadro nell'ultima impaginazione, 0 altrimenti
has_box:
    xor eax, eax
    mov rcx, [rdi + N_STYLE]
    test rcx, rcx
    jz .r
    cmp [rcx + S_NODE], rdi
    jne .r
    mov edx, [css_gen]
    cmp [rcx + S_GEN], edx
    jne .r
    cmp byte [rcx + S_DISPLAY], D_NONE
    je .r
    dec eax
.r:
    ret
g_offw:
    call layout_sync
    call has_box
    and eax, [rdi + N_W]
    jmp v_num_u
g_offh:
    call layout_sync
    call has_box
    and eax, [rdi + N_H]
    jmp v_num_u
g_offx:
    call layout_sync
    call has_box
    and eax, [rdi + N_X]
    cdqe                        ; con segno: caroselli e voci spinte fuori a sinistra
    jmp v_num_s
g_offy:
    call layout_sync
    call has_box
    and eax, [rdi + N_Y]
    cdqe                        ; con segno: caroselli e voci spinte fuori a sinistra
v_num_s:
    cvtsi2sd xmm0, rax
    movq rax, xmm0
    mov edx, 1
    ret
; clientWidth/Height: per <html> la finestra, non la pagina
g_cliw:
    cmp dword [rdi + N_TAG], T_HTML
    jne g_offw
    mov eax, [view_w]
    jmp v_num_u
g_clih:
    cmp dword [rdi + N_TAG], T_HTML
    jne g_offh
    mov eax, [media_h]
    jmp v_num_u

%macro DOCONLY 2                ; etichetta, tag (T_*) 0 = radice
%1:
    cmp dword [rdi + N_TYPE], NT_DOCUMENT
    jne g_unhandled
    mov esi, %2
    call find_tag
    mov rdi, rax
    jmp v_node
%endmacro
DOCONLY g_body, T_BODY
DOCONLY g_head, T_HEAD
DOCONLY g_docel, T_HTML
g_unhandled:
    xor edx, edx
    xor eax, eax
    ret
g_location:
    mov rax, OBJ_TAG
    or rax, [loc_obj]
    mov edx, 1
    ret
g_doc:                          ; ownerDocument
    mov rax, [doc_wrapper]
    mov edx, 1
    ret

; ---------------------------------------------------------------------------------
;  hook_get / hook_set
; dom_hook_get: rdi = oggetto (puntatore), rsi = chiave -> rax = valore, edx = 1 se gestita
; in_tag_ok: rax = getter, rdi = nodo -> eax = 0 se quel getter non c'e' su quel tag (per "x" in el:
; il sanificatore di Polymer guarda "text" in el, "href" in el... su elementi qualunque)
in_tag_ok:
    lea rsi, [in_tags]
.t:
    mov rdx, [rsi]
    test rdx, rdx
    jz .yes
    add rsi, 8
    cmp rdx, rax
    je .chk
.sk:
    cmp byte [rsi], 0
    lea rsi, [rsi + 1]
    jne .sk
    jmp .t
.chk:
    cmp dword [rdi + N_TYPE], NT_ELEMENT
    jne .nope
    mov edx, [rdi + N_TAG]
.c:
    movzx ecx, byte [rsi]
    test ecx, ecx
    jz .nope
    inc rsi
    cmp ecx, edx
    jne .c
.yes:
    mov eax, 1
    ret
.nope:
    xor eax, eax
    ret

dom_hook_get:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    cmp dword [rdi + O_CLASS], C_ELEMENT    ; Error, Date, generatori... non sono nodi
    jne .no
    mov rax, [rdi + O_Y]
    cmp rax, 1
    je .style
    cmp rax, 2
    je .loc
    mov rdi, [rbx + O_X]
    test rdi, rdi
    jz .no
    lea rdi, [kh_get]
    mov rsi, r12
    call kh_find
    test ecx, ecx
    js .no
    push rcx
    mov rdi, rbx
    mov rsi, r12
    call hook_skip
    pop rcx
    test eax, eax
    jnz .no
    cmp byte [hook_in], 0       ; operatore in: href, value... solo sui tag che li hanno
    je .gok
    mov rdx, rcx
    shl rdx, 4
    lea rax, [getter_tab]
    mov rax, [rax + rdx + 8]
    mov rdi, [rbx + O_X]
    push rcx
    call in_tag_ok
    pop rcx
    test eax, eax
    jz .no
.gok:
    mov rdi, [rbx + O_X]
    shl ecx, 4
    lea rax, [getter_tab]
    mov rax, [rax + rcx + 8]
    mov rsi, rbx
    call rax
    jmp .out
.no:
    xor edx, edx
    xor eax, eax
.out:
    pop r12
    pop rbx
    ret
.style:
    mov rdi, [rbx + O_PROTO]    ; metodi del prototipo (getPropertyValue...): non sono proprieta' CSS
    test rdi, rdi
    jz .st1
    mov rsi, r12
    call obj_find
    test rax, rax
    jnz .no
.st1:
    mov rdi, r12
    mov rax, STR_TAG
    or rdi, rax
    call kebab
    mov rsi, rax
    mov rdi, [rbx + O_X]
    call style_find
    test rax, rax
    jnz .sv
    mov rax, STR_TAG
    or rax, [str_empty]
    mov edx, 1
    jmp .out
.sv:
    mov rdi, rax
    mov rsi, rdx
    call v_str
    jmp .out
.loc:
    cmp r12, [k_href]
    jne .no
    lea rdi, [cur_url]
    call str_from_c
    mov rcx, STR_TAG
    or rax, rcx
    mov edx, 1
    jmp .out

; dom_hook_set: rdi = oggetto (puntatore), rsi = chiave, rdx = valore -> eax = 1 se gestita
dom_hook_set:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    cmp dword [rdi + O_CLASS], C_ELEMENT    ; Error, Date, generatori... non sono nodi
    jne .no
    mov rax, [rdi + O_Y]
    cmp rax, 1
    je .style
    cmp rax, 2
    je .loc
    mov rdi, [rbx + O_X]
    test rdi, rdi
    jz .no
    lea rdi, [kh_set]
    mov rsi, r12
    call kh_find
    test ecx, ecx
    js .no
    push rcx
    mov rdi, rbx
    mov rsi, r12
    call hook_skip
    pop rcx
    test eax, eax
    jnz .no
    mov rdi, [rbx + O_X]
    shl ecx, 4
    lea rax, [setter_tab]
    mov rax, [rax + rcx + 8]
    mov rsi, rbx
    mov rdx, r13
    push rbx                    ; (alcuni setter non conservano rbx e r12)
    push r12
    call rax
    pop r12
    pop rbx
    cmp byte [mut_on], 0
    je .out
    push rax
    push rax
    mov rdi, rbx                ; MutationObserver e custom elements: __mutSet(el, chiave)
    mov rsi, r12
    call mut_notify
    pop rax
    pop rax
    jmp .out
.no:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret
.style:
    mov rdi, [rbx + O_X]
    cmp r12, [k_csstext]
    jne .prop
    mov rcx, r13
    lea rsi, [c_style]
    mov edx, 5
    call attr_set_val
    mov eax, 1
    jmp .out
.prop:
    mov rdi, r12
    mov rax, STR_TAG
    or rdi, rax
    call kebab
    mov r12, rax
    push rdx
    mov rdi, r13
    call cs_of
    mov rcx, rax
    mov r8, rdx
    pop rdx
    mov rsi, r12
    mov rdi, [rbx + O_X]
    call style_put
    mov eax, 1
    jmp .out
.loc:
    cmp r12, [k_href]
    jne .no
    mov rdi, r13
    call cs_of
    mov rcx, rdx
    mov rdx, rax
    lea rdi, [pending_nav]
    lea rsi, [cur_url]
    call url_resolve
    mov byte [nav_flag], 1
    mov eax, 1
    jmp .out

; mut_notify: rdi = oggetto dell'elemento, rsi = chiave (stringa interna)
mut_notify:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    lea rdi, [c_mutset]
    call find_global
    test edx, edx
    jz .r
    mov rcx, STR_TAG
    or r12, rcx
    mov rcx, OBJ_TAG
    or rbx, rcx
    push r12
    push rbx
    mov rdi, rax                ; siamo dentro uno script: chiamata diretta (niente js_call_safe, che
    mov rsi, V_UNDEF            ; svuoterebbe le micro-attivita' a meta' dello script)
    mov rdx, rsp
    mov ecx, 2
    call call_function
    add rsp, 16
.r:
    pop r12
    pop rbx
    ret

; ---------------------------------------------------------------------------------
;  Metodi
%macro NATIVE_ARGS 0
%endmacro

nat_getattr:                    ; el.getAttribute(nome)
    push rbx
    mov rdi, rdi
    call unwrap
    test rax, rax
    jz .null
    mov rbx, rax
    mov rdi, [rsi]
    call copy_lower
    mov rsi, rax
    mov rdi, rbx
    mov rbx, rdx
    push rsi
    call get_attr_len
    pop rsi
    test rax, rax
    jz .null
    mov rdi, rax
    mov rsi, rdx
    call v_str
    pop rbx
    ret
.null:
    mov rax, V_NULL
    pop rbx
    ret
; get_attr_len: rdi = nodo, rsi = nome (byte), rbx = lunghezza -> rax, rdx come get_attr (nome non terminato)
get_attr_len:
    push r12
    push r13
    mov r12, rsi
    mov r13, rdi
    mov rax, [rdi + N_ATTRS]
.l:
    test rax, rax
    jz .none
    cmp [rax + A_NLEN], rbx
    jne .n
    push rax
    mov rdi, [rax + A_NAME]
    mov rsi, r12
    mov rdx, rbx
    call mem_eq
    mov ecx, eax
    pop rax
    test ecx, ecx
    jnz .found
.n:
    mov rax, [rax + A_NEXT]
    jmp .l
.found:
    mov rdx, [rax + A_VLEN]
    mov rax, [rax + A_VAL]
    test rax, rax
    jnz .r
    lea rax, [c_empty]
    jmp .r
.none:
    xor eax, eax
    xor edx, edx
.r:
    pop r13
    pop r12
    ret

nat_hasattr:
    push rbx
    call unwrap
    test rax, rax
    jz .f
    mov rbx, rax
    mov rdi, [rsi]
    call copy_lower
    mov rsi, rax
    mov rdi, rbx
    mov rbx, rdx
    call get_attr_len
    test rax, rax
    mov rax, V_FALSE
    mov rcx, V_TRUE
    cmovnz rax, rcx
    pop rbx
    ret
.f:
    mov rax, V_FALSE
    pop rbx
    ret

nat_setattr:                    ; el.setAttribute(nome, valore)
    push rbx
    push r12
    push r13
    mov r13, rsi
    call unwrap
    test rax, rax
    jz .r
    mov rbx, rax
    mov rdi, [r13]
    call copy_lower
    mov r12, rax
    mov rdi, rbx
    mov rsi, r12
    mov rcx, [r13 + 8]
    ; rdx = lunghezza del nome (da copy_lower)
    call attr_set_val
.r:
    mov rax, V_UNDEF
    pop r13
    pop r12
    pop rbx
    ret

nat_rmattr:
    push rbx
    push r12
    mov r12, rsi
    call unwrap
    test rax, rax
    jz .r
    mov rbx, rax
    mov rdi, [r12]
    call copy_lower
    mov rsi, rax
    mov rdi, rbx
    call attr_remove
.r:
    mov rax, V_UNDEF
    pop r12
    pop rbx
    ret

; attrs(el) -> [nome, valore, nome, valore, ...] nell'ordine del sorgente
nat_attrs:
    push rbx
    push r12
    push r13
    call unwrap
    mov rbx, rax
    xor edi, edi
    call arr_new
    mov r12, rax
    test rbx, rbx
    jz .d
    ; la lista e' al contrario (le nuove in testa): si scrive all'indietro con un array temporaneo
    xor edi, edi
    call arr_new
    mov r13, rax
    mov rbx, [rbx + N_ATTRS]
.l:
    test rbx, rbx
    jz .rev
    mov rdi, [rbx + A_NAME]
    mov rsi, [rbx + A_NLEN]
    call str_new
    mov rsi, STR_TAG
    or rsi, rax
    mov rdi, r13
    call arr_push
    mov rdi, [rbx + A_VAL]
    mov rsi, [rbx + A_VLEN]
    test rdi, rdi
    jnz .v
    lea rdi, [c_empty]
    xor esi, esi
.v:
    call str_new
    mov rsi, STR_TAG
    or rsi, rax
    mov rdi, r13
    call arr_push
    mov rbx, [rbx + A_NEXT]
    jmp .l
.rev:
    mov ecx, [r13 + O_LENGTH]
.rl:
    test ecx, ecx
    jz .d
    sub ecx, 2
    mov rax, [r13 + O_X]
    push rcx
    mov rsi, [rax + rcx*8]
    mov rdi, r12
    call arr_push
    pop rcx
    push rcx
    mov rax, [r13 + O_X]
    mov rsi, [rax + rcx*8 + 8]
    mov rdi, r12
    call arr_push
    pop rcx
    jmp .rl
.d:
    mov rax, OBJ_TAG
    or rax, r12
    pop r13
    pop r12
    pop rbx
    ret

; ---- albero ----
; arg_node: rsi = argomenti, indice rax -> nodo (0 se manca)
nat_append:                     ; this.appendChild(figlio)
    push rbx
    push r12
    mov r12, rsi
    call unwrap
    mov rbx, rax
    mov rdi, [r12]
    call unwrap
    test rbx, rbx
    jz .r
    test rax, rax
    jz .r
    mov r8, rax
    mov rax, rbx                ; un antenato dentro un discendente: l'albero
.anc:                           ; diventerebbe un anello (il DOM lancia
    cmp rax, r8                 ; HierarchyRequestError): non si fa nulla
    je .r
    mov rax, [rax + N_PARENT]
    test rax, rax
    jnz .anc
    cmp qword [r8 + N_PARENT], 0
    je .att
    push r8
    mov rdi, r8
    call node_remove
    pop r8
.att:
    mov rdi, rbx
    mov rsi, r8
    call node_append
    mov byte [dom_dirty], 1
.r:
    mov rax, [r12]
    pop r12
    pop rbx
    ret

nat_insertbefore:               ; this.insertBefore(nuovo, riferimento)
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13, rdx
    call unwrap
    mov rbx, rax
    mov rdi, [r12]
    call unwrap
    mov r8, rax
    xor r9d, r9d
    cmp r13, 2
    jb .ref
    mov rdi, [r12 + 8]
    push r8
    call unwrap
    pop r8
    mov r9, rax
.ref:
    test rbx, rbx
    jz .r
    test r8, r8
    jz .r
    mov rax, rbx                ; antenato dentro un discendente: niente
.anc:
    cmp rax, r8
    je .r
    mov rax, [rax + N_PARENT]
    test rax, rax
    jnz .anc
    test r9, r9
    jz .ok
    cmp [r9 + N_PARENT], rbx    ; il riferimento deve essere un figlio
    jne .r                      ; (NotFoundError nel DOM)
    cmp r9, r8                  ; insertBefore(x, x): x resta dov'e',
    jne .ok                     ; si inserisce prima del suo successivo
    mov r9, [r8 + N_NEXT]
.ok:
    cmp qword [r8 + N_PARENT], 0
    je .att
    push r8
    push r9
    mov rdi, r8
    call node_remove
    pop r9
    pop r8
.att:
    test r9, r9
    jz .app
    ; collega r8 prima di r9
    cmp dword [r8 + N_TYPE], NT_ELEMENT
    jne .nt
    mov rdi, rbx
    call sel_touch
    mov rdi, r8
    call sel_touch
.nt:
    mov rax, [r9 + N_PREV]
    mov [r8 + N_PREV], rax
    mov [r8 + N_NEXT], r9
    mov [r8 + N_PARENT], rbx
    mov [r9 + N_PREV], r8
    test rax, rax
    jz .first
    mov [rax + N_NEXT], r8
    jmp .done
.first:
    mov [rbx + N_FIRST], r8
    jmp .done
.app:
    mov rdi, rbx
    mov rsi, r8
    call node_append
.done:
    mov byte [dom_dirty], 1
.r:
    mov rax, [r12]
    pop r13
    pop r12
    pop rbx
    ret

nat_removechild:
    push r12
    mov r12, rsi
    mov rdi, [rsi]
    call unwrap
    test rax, rax
    jz .r
    mov rdi, rax
    call node_remove
    mov byte [dom_dirty], 1
.r:
    mov rax, [r12]
    pop r12
    ret

nat_remove:                     ; this.remove()
    call unwrap
    test rax, rax
    jz .r
    mov rdi, rax
    call node_remove
    mov byte [dom_dirty], 1
.r:
    mov rax, V_UNDEF
    ret

; clone_node: rdi = nodo, esi = profondo -> rax = copia
clone_node:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12d, esi
    mov edi, N_SIZEOF
    call palloc
    mov r13, rax
    mov rsi, rbx
    mov rdi, r13
    mov ecx, N_SIZEOF / 8
    rep movsq
    xor eax, eax
    mov [r13 + N_PARENT], rax
    mov [r13 + N_FIRST], rax
    mov [r13 + N_LAST], rax
    mov [r13 + N_NEXT], rax
    mov [r13 + N_PREV], rax
    mov [r13 + N_JS], rax
    mov [r13 + N_STYLE], rax
    mov [r13 + N_MLIST], rax
    mov [r13 + N_MGEN], rax     ; e N_SGEN
    mov [r13 + N_HANDLERS], rax
    mov [r13 + N_SHADOW], rax
    mov [r13 + N_HOST], rax
    mov [r13 + N_ATTRS], rax
    lea r14, [r13 + N_ATTRS]
    mov rax, [rbx + N_ATTRS]
.a:
    test rax, rax
    jz .kids
    push rax
    mov edi, A_SIZEOF
    call palloc
    pop rsi
    push rsi
    mov rdi, rax
    mov rdx, rax
    mov ecx, A_SIZEOF / 8
    rep movsq
    pop rsi
    mov qword [rdx + A_NEXT], 0
    mov [r14], rdx
    lea r14, [rdx + A_NEXT]
    mov rax, [rsi + A_NEXT]
    jmp .a
.kids:
    test r12d, r12d
    jz .out
    mov rbx, [rbx + N_FIRST]
.k:
    test rbx, rbx
    jz .out
    mov rdi, rbx
    mov esi, 1
    call clone_node
    mov rdi, r13
    mov rsi, rax
    call node_append
    mov rbx, [rbx + N_NEXT]
    jmp .k
.out:
    mov rax, r13
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

nat_clone:
    call unwrap
    test rax, rax
    jz .n
    push rax
    xor edi, edi
    cmp rdx, 0
    je .d
    mov rdi, [rsi]
    call to_bool
    mov edi, eax
.d:
    mov esi, edi
    pop rdi
    call clone_node
    mov rdi, rax
    call wrap_node
    ret
.n:
    mov rax, V_NULL
    ret

nat_getbyid:
    mov rdi, [rsi]
    call cs_of
    mov rsi, rax
    mov rdi, [dom_root]
    test rdi, rdi
    jz .n
    call find_id
    test rax, rax
    jz .n
    mov rdi, rax
    jmp wrap_node
.n:
    mov rax, V_NULL
    ret

nat_createel:
    push rbx
    push r12
    mov rdi, [rsi]
    call copy_lower
    mov rbx, rax
    mov r12, rdx
    mov rdi, rax
    call tag_lookup
    mov esi, eax
    mov edi, NT_ELEMENT
    call node_new
    mov [rax + N_TEXT], rbx
    mov [rax + N_TLEN], r12
    mov rdi, rax
    call wrap_node
    pop r12
    pop rbx
    ret

nat_createtext:
    mov rdi, [rsi]
    call cs_of
    mov rsi, rax
    call text_node_new
    mov rdi, rax
    jmp wrap_node

; createComment(testo): come un nodo di testo, ma di tipo 8 (l'impaginazione e textContent lo saltano)
nat_createcomment:
    mov rdi, [rsi]
    call cs_of
    mov rsi, rax
    call text_node_new
    mov dword [rax + N_TYPE], NT_COMMENT
    mov rdi, rax
    jmp wrap_node

; ---- navigazione ----
; __mkfn(codice): una funzione da un attributo onclick="..." (argomento: event)
nat_mkfn:
    push rbx
    push r12
    mov rdi, [rsi]
    call cs_of
    mov rbx, rax
    mov r12, rdx
    lea rdi, [rdx + 64]
    call palloc
    push rax
    mov rdi, rax
    lea rsi, [c_fn_pre]
    call copy_cstr
    mov rsi, rbx
    mov rcx, r12
    rep movsb
    lea rsi, [c_fn_post]
    call copy_cstr
    pop rsi
    mov rdx, rdi
    sub rdx, rsi
    mov rdi, rsi
    mov rsi, rdx
    call js_parse_program
    mov rax, [rax + JN_A]
    mov rdi, [rax + JN_A]
    mov rsi, [global_scope]
    call eval
    pop r12
    pop rbx
    ret
section .rodata
c_fn_pre: db "(function(event){", 0
c_fn_post: db 10, "})", 0
section .text

nat_fetchtext:                  ; __fetch(url) -> testo della risposta, oppure null (net_msg dice perche')
    push rbx
    sub rsp, 2064
    mov rdi, [rsi]
    call cs_of
    mov rcx, rdx
    mov rdx, rax
    mov rdi, rsp
    lea rsi, [cur_url]
    call url_resolve
    mov rdi, rsp
    call fetch
    test rax, rax
    jz .fail
    mov rdi, rax
    mov rsi, rdx
    call str_new
    mov rcx, STR_TAG
    or rax, rcx
    jmp .out
.fail:
    mov rax, V_NULL
.out:
    add rsp, 2064
    pop rbx
    ret

; __fetchBin(url, prototipo) -> ArrayBuffer con i byte della risposta, oppure null
nat_fetchbin:
    push rbx
    push r12
    push r13
    sub rsp, 2048
    mov r13, rsi
    mov rdi, [rsi]
    call cs_of
    mov rcx, rdx
    mov rdx, rax
    mov rdi, rsp
    lea rsi, [cur_url]
    call url_resolve
    mov rdi, rsp
    call fetch
    test rax, rax
    jz .fail
    mov rbx, rax                ; byte
    mov r12, rdx                ; quanti
    lea rdi, [r12 + 8]
    call galloc_str
    push rax
    mov rdi, rax
    mov rsi, rbx
    mov rcx, r12
    rep movsb
    mov rdi, [r13 + 8]
    call fb_proto
    mov rdi, rax
    call obj_new
    pop rcx
    mov dword [rax + O_CLASS], C_ABUF
    mov [rax + O_X], rcx
    mov [rax + O_LENGTH], r12d
    mov rcx, OBJ_TAG
    or rax, rcx
    jmp .out
.fail:
    mov rax, V_NULL
.out:
    add rsp, 2048
    pop r13
    pop r12
    pop rbx
    ret
; c_dup: rax = byte, rdx = quanti -> rax = copia con lo zero finale (arena della pagina)
c_dup:
    push rbx
    push r12
    mov rbx, rax
    mov r12, rdx
    lea rdi, [rdx + 1]
    call palloc
    mov rdi, rax
    mov rsi, rbx
    mov rcx, r12
    rep movsb
    mov byte [rdi], 0
    pop r12
    pop rbx
    ret

; __fetchX(url, metodo, intestazioni, corpo, binario, prototipo) -> corpo della risposta (stringa,
;   o ArrayBuffer se binario), oppure null. Le intestazioni sono righe "Nome: valore\r\n"; il corpo
;   e' una stringa (in UTF-8) o un ArrayBuffer. Stato e intestazioni della risposta: __fetchMeta()
nat_fetchx:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 2056
    mov r13, rsi                ; argomenti
    mov r14, rdx                ; quanti
    mov rdi, [r13]
    call cs_of
    mov rcx, rdx
    mov rdx, rax
    mov rdi, rsp
    lea rsi, [cur_url]
    call url_resolve
    xor eax, eax
    mov [req_method], rax
    mov [req_headers], rax
    mov [req_body], rax
    mov [req_blen], rax
    cmp r14, 2
    jb .go
    mov rdi, [r13 + 8]          ; metodo (GET = nessuno)
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFA
    jne .h
    call cs_of
    cmp edx, 3
    jne .m1
    cmp word [rax], 'GE'
    jne .m1
    cmp byte [rax + 2], 'T'
    je .h
.m1:
    call c_dup
    mov [req_method], rax
.h:
    cmp r14, 3
    jb .go
    mov rdi, [r13 + 16]         ; intestazioni
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFA
    jne .b
    call cs_of
    test edx, edx
    jz .b
    call c_dup
    mov [req_headers], rax
.b:
    cmp r14, 4
    jb .go
    mov rdi, [r13 + 24]         ; corpo
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFA
    jne .b2
    call cs_of
    call c_dup
    mov [req_body], rax
    mov [req_blen], rdx
    jmp .go
.b2:
    cmp eax, 0xFFFB
    jne .go
    mov rax, PTR_MASK
    and rax, rdi
    cmp dword [rax + O_CLASS], C_ABUF
    jne .go
    mov edx, [rax + O_LENGTH]
    mov rax, [rax + O_X]
    call c_dup
    mov [req_body], rax
    mov [req_blen], rdx
.go:
    cmp byte [fx_bg], 0         ; __fetchBg: ai serventi
    je .now
    mov byte [fx_bg], 0
    mov edi, BK_FETCH
    mov rsi, rsp
    xor edx, edx
    call bg_add
    cvtsi2sd xmm0, eax
    xor ecx, ecx
    mov [req_method], rcx
    mov [req_headers], rcx
    mov [req_body], rcx
    mov [req_blen], rcx
    movq rax, xmm0
    jmp .out
.now:
    mov rdi, rsp
    call fetch
    xor ecx, ecx
    mov [req_method], rcx
    mov [req_headers], rcx
    mov [req_body], rcx
    test rax, rax
    jz .fail
    mov rbx, rax
    mov r12, rdx
    cmp r14, 5
    jb .txt
    mov rdi, [r13 + 32]
    call to_bool
    test eax, eax
    jz .txt
    lea rdi, [r12 + 8]          ; ArrayBuffer
    call galloc_str
    push rax
    push rax
    mov rdi, rax
    mov rsi, rbx
    mov rcx, r12
    rep movsb
    mov rdi, V_UNDEF
    cmp r14, 6
    jb .p
    mov rdi, [r13 + 40]
.p:
    call fb_proto
    mov rdi, rax
    call obj_new
    pop rcx
    pop rcx
    mov dword [rax + O_CLASS], C_ABUF
    mov [rax + O_X], rcx
    mov [rax + O_LENGTH], r12d
    mov rcx, OBJ_TAG
    or rax, rcx
    jmp .out
.txt:
    mov rdi, rbx
    mov rsi, r12
    call str_new
    mov rcx, STR_TAG
    or rax, rcx
    jmp .out
.fail:
    mov rax, V_NULL
.out:
    add rsp, 2056
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; __fetchBg(url, metodo, intestazioni, corpo) -> numero della richiesta, che finira' con __bgDone(numero, esito);
; -1 se non ci sono serventi (--run) o l'indirizzo non e' http: allora si usa __fetchX
nat_fetchbg:
    mov byte [fx_bg], 1
    cmp rdx, 4
    jbe nat_fetchx
    mov edx, 4
    jmp nat_fetchx

; __preload(url) -> come __fetchBg, ma i byte restano pronti per il fetch dello script
nat_preload:
    sub rsp, 2056
    mov rdi, [rsi]
    call cs_of
    mov rcx, rdx
    mov rdx, rax
    mov rdi, rsp
    lea rsi, [cur_url]
    call url_resolve
    mov edi, BK_PRE
    mov rsi, rsp
    xor edx, edx
    call bg_add
    cvtsi2sd xmm0, eax
    movq rax, xmm0
    add rsp, 2056
    ret

; __bgTake(prototipo) -> ArrayBuffer con il corpo della risposta che __bgDone sta consegnando
nat_bgtake:
    push rbx
    push r12
    push r13
    mov r13, rsi
    mov r12, [bg_len]
    lea rdi, [r12 + 8]
    call galloc_str
    push rax
    push rax
    mov rdi, rax
    mov rsi, [bg_data]
    mov rcx, r12
    rep movsb
    mov rdi, [r13]
    call fb_proto
    mov rdi, rax
    call obj_new
    pop rcx
    pop rcx
    mov dword [rax + O_CLASS], C_ABUF
    mov [rax + O_X], rcx
    mov [rax + O_LENGTH], r12d
    mov rcx, OBJ_TAG
    or rax, rcx
    pop r13
    pop r12
    pop rbx
    ret

; __imgStat(img) -> -2 senza src, -1 in arrivo, 0 errore, altrimenti larghezza * 65536 + altezza
nat_imgstat:
    push rbx
    mov rdi, [rsi]
    call unwrap
    test rax, rax
    jz .no
    mov rdi, rax
    call img_stat
    cmp eax, 1
    jne .r
    shl rdx, 16
    lea rax, [rdx + rcx]
    cvtsi2sd xmm0, rax
    jmp .x
.no:
    mov eax, -2
.r:
    cvtsi2sd xmm0, eax
.x:
    movq rax, xmm0
    pop rbx
    ret

; __utf8dec(ArrayBuffer, inizio, byte) -> stringa, oppure null se i byte non sono UTF-8 valido
nat_utf8dec:
    push rbx
    push r12
    push r13
    mov r13, rsi
    mov rdi, [r13]
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFB
    jne .bad
    mov rbx, PTR_MASK
    and rbx, rdi
    cmp dword [rbx + O_CLASS], C_ABUF
    jne .bad
    mov rdi, [r13 + 8]
    call to_number
    cvttsd2si r12, xmm0         ; inizio
    mov rdi, [r13 + 16]
    call to_number
    cvttsd2si rcx, xmm0         ; byte
    mov eax, [rbx + O_LENGTH]
    test r12, r12
    js .bad
    test rcx, rcx
    js .bad
    lea rdx, [r12 + rcx]
    cmp rdx, rax
    ja .bad
    mov rsi, [rbx + O_X]
    add rsi, r12
    mov r12, rcx
    ; controllo: sequenze UTF-8 ben formate (niente surrogati, niente forme lunghe)
    xor ecx, ecx
.v:
    cmp rcx, r12
    jae .ok
    movzx eax, byte [rsi + rcx]
    inc rcx
    cmp eax, 0x80
    jb .v
    cmp eax, 0xC2
    jb .bad
    mov edx, 1
    cmp eax, 0xE0
    jb .cont
    mov edx, 2
    cmp eax, 0xF0
    jb .e3
    cmp eax, 0xF4
    ja .bad
    mov edx, 3
    jmp .cont
.e3:
    ; E0: secondo byte >= A0; ED: secondo byte < A0 (surrogati)
    cmp rcx, r12
    jae .bad
    movzx r8d, byte [rsi + rcx]
    cmp eax, 0xE0
    jne .e3b
    cmp r8d, 0xA0
    jb .bad
.e3b:
    cmp eax, 0xED
    jne .cont
    cmp r8d, 0xA0
    jae .bad
.cont:
    cmp rcx, r12
    jae .bad
    movzx eax, byte [rsi + rcx]
    and eax, 0xC0
    cmp eax, 0x80
    jne .bad
    inc rcx
    dec edx
    jnz .cont
    jmp .v
.ok:
    mov rdi, rsi
    mov rsi, r12
    call str_new
    mov rcx, STR_TAG
    or rax, rcx
    jmp .out
.bad:
    mov rax, V_NULL
.out:
    pop r13
    pop r12
    pop rbx
    ret

; __utf8enc(stringa, prototipo) -> ArrayBuffer con i byte UTF-8
nat_utf8enc:
    push rbx
    push r12
    push r13
    mov r13, rsi
    mov rdi, [r13]
    call cs_of
    mov rbx, rax
    mov r12, rdx
    lea rdi, [r12 + 8]
    call galloc_str
    push rax
    push rax
    mov rdi, rax
    mov rsi, rbx
    mov rcx, r12
    rep movsb
    mov rdi, [r13 + 8]
    call fb_proto
    mov rdi, rax
    call obj_new
    pop rcx
    pop rcx
    mov dword [rax + O_CLASS], C_ABUF
    mov [rax + O_X], rcx
    mov [rax + O_LENGTH], r12d
    mov rcx, OBJ_TAG
    or rax, rcx
    pop r13
    pop r12
    pop rbx
    ret

; __runScriptEl(el) -> true se eseguito (o gia' partito), false se lo scaricamento non riesce
nat_runscriptel:
    push rbx
    mov rdi, [rsi]
    call unwrap
    test rax, rax
    jz .f
    mov rdi, rax
    call run_script_node
    test eax, eax
    jz .f
    mov rax, V_TRUE
    pop rbx
    ret
.f:
    mov rax, V_FALSE
    pop rbx
    ret
; __scriptStarted(el) -> true se lo script era gia' partito
nat_scriptstarted:
    mov rdi, [rsi]
    call unwrap
    test rax, rax
    jz .t
    test dword [rax + N_NFLAGS], 1
    jnz .t
    mov rax, V_FALSE
    ret
.t:
    mov rax, V_TRUE
    ret

; __addSheet(el): <style>/<link> inserito da JavaScript: le sue regole si aggiungono (in fondo, quindi
; piu' importanti) e la pagina si reimpagina
nat_addsheet:                   ; __addSheet(el, shadowRoot o null): le regole valgono solo in quell'albero
    push rbx
    mov rbx, rsi
    xor eax, eax
    cmp rdx, 2
    jb .noscope
    mov rdi, [rsi + 8]
    call unwrap
.noscope:
    mov [css_scope], rax
    mov rdi, [rbx]
    call unwrap
    test rax, rax
    jz .r
    mov rdi, rax
    call css_collect
    mov byte [dom_dirty], 1
.r:
    mov qword [css_scope], 0
    pop rbx
    mov rax, V_UNDEF
    ret

; __nodeGet(nodo, chiave): la proprieta' calcolata dal motore (firstChild, parentNode...) senza passare per
; gli accessori JavaScript dei prototipi (ShadyDOM mette firstChild logico sul prototipo delle sue radici e
; legge quello "nativo" dal descrittore di Node.prototype). undefined se non e' una di quelle.
nat_nodeget:
    push rbx
    push r12
    mov rbx, rsi
    mov rax, [rbx]
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .no
    mov rcx, PTR_MASK
    and rax, rcx
    cmp dword [rax + O_CLASS], C_ELEMENT
    jne .no
    cmp qword [rax + O_Y], 0
    jne .no
    cmp qword [rax + O_X], 0
    je .no
    mov r12, rax
    mov rdi, [rbx + 8]
    call key_from_value
    xor ecx, ecx
.s:
    mov rdx, [getter_keys + rcx*8]
    test rdx, rdx
    jz .no
    cmp rdx, rax
    je .f
    inc ecx
    jmp .s
.f:
    mov rdi, [r12 + O_X]
    shl ecx, 4
    lea rax, [getter_tab]
    mov rax, [rax + rcx + 8]
    mov rsi, r12
    call rax
    jmp .r
.no:
    mov rax, V_UNDEF
.r:
    pop r12
    pop rbx
    ret

; __referrer() -> document.referrer (il Referer mandato per la pagina, o "")
nat_referrer:
    lea rdi, [doc_ref]
    call str_from_c
    mov rcx, STR_TAG
    or rax, rcx
    ret

; __env(nome) -> valore della variabile d'ambiente (stringa) o null
nat_env:
    push rbx
    push r12
    push r13
    mov rdi, [rsi]
    call cs_of
    mov r12, rax                ; nome
    mov r13, rdx
    mov rbx, [env_ptr]
    test rbx, rbx
    jz .no
.l:
    mov rdi, [rbx]
    test rdi, rdi
    jz .no
    mov rsi, r12
    mov rcx, r13
    repe cmpsb
    jne .n
    cmp byte [rdi], '='
    jne .n
    inc rdi
    call str_from_c
    mov rcx, STR_TAG
    or rax, rcx
    jmp .r
.n:
    add rbx, 8
    jmp .l
.no:
    mov rax, V_NULL
.r:
    pop r13
    pop r12
    pop rbx
    ret

; __traceOn() -> true se GIRINO_TRACE e' attivo
; __traceHere(msg): con GIRINO_TRACE scrive msg, la posizione e la catena delle chiamate
nat_tracehere:
    cmp byte [js_trace], 0
    je .r
    mov rdi, [rsi]
    lea rdx, [m_traccia]
    call report_prefixed
    call trace_calls
.r:
    mov rax, V_UNDEF
    ret
m_traccia: db "traccia: ", 0

; __cstyle(el) -> i numeri dello stile calcolato ora (css_cs_text), o null se non e' un elemento
nat_cstyle:
    mov rdi, [rsi]
    call unwrap
    test rax, rax
    jz .no
    cmp dword [rax + N_TYPE], NT_ELEMENT
    jne .no
    mov rdi, rax
    call css_cs_text
    mov rdi, rax
    mov rsi, rdx
    call str_new
    mov rcx, STR_TAG
    or rax, rcx
    ret
.no:
    mov rax, V_NULL
    ret

; __rect(el) -> [x, y, larghezza, altezza] rispetto alla finestra, null se l'elemento non ha un riquadro
; nell'ultima impaginazione (display:none, staccato, appena inserito)
nat_rect:
    cmp rdx, 2                  ; __rect(el, 1): com'e' ora, senza reimpaginare (osservatori)
    jae nat_rect0
    call layout_sync
nat_rect0:
    mov rdi, [rsi]
    call unwrap
    test rax, rax
    jz .no
    cmp dword [rax + N_TYPE], NT_ELEMENT
    jne .no
    mov rcx, [rax + N_STYLE]
    test rcx, rcx
    jz .no
    cmp [rcx + S_NODE], rax
    jne .no
    mov edx, [css_gen]
    cmp [rcx + S_GEN], edx
    jne .no
    cmp byte [rcx + S_DISPLAY], D_NONE
    je .no
    push rbx
    push r12
    push r13
    mov rbx, rax
    xor r13d, r13d
    cmp dword [rcx + S_LFIX], 0     ; dentro un fixed: fermo nella finestra
    jne .fx
    mov r13d, [scroll]
.fx:
    mov edi, 4
    call arr_new
    mov r12, rax
    mov eax, [rbx + N_X]
    call .put
    mov eax, [rbx + N_Y]
    sub eax, r13d
    call .put
    mov eax, [rbx + N_W]
    call .put
    mov eax, [rbx + N_H]
    call .put
    mov rax, OBJ_TAG
    or rax, r12
    pop r13
    pop r12
    pop rbx
    ret
.put:
    cvtsi2sd xmm0, eax
    movq rsi, xmm0
    mov rdi, r12
    jmp arr_push
.no:
    mov rax, V_NULL
    ret

; __vw(i): 0 scorrimento, 1 altezza della finestra, 2 larghezza, 3 altezza della pagina, 4 numero dell'impaginazione
nat_vw:
    movq xmm0, [rsi]
    cvttsd2si ecx, xmm0
    mov eax, [scroll]
    cmp ecx, 1
    jb .r
    mov eax, [media_h]
    je .r
    mov eax, [view_w]
    cmp ecx, 3
    jb .r
    mov eax, [page_h]
    je .r
    mov eax, [css_gen]
.r:
    cvtsi2sd xmm0, eax
    movq rax, xmm0
    ret

; __scrollSet(y): scorre la pagina (window.scrollTo, scrollTop)
nat_scrollset:
    movq xmm0, [rsi]
    cvttsd2si eax, xmm0
    mov [scroll], eax
    call scroll_js
    mov rax, V_UNDEF
    ret

nat_traceon:
    mov rax, V_FALSE
    cmp byte [js_trace], 0
    je .r
    mov rax, V_TRUE
.r:
    ret

; __fetchMeta() -> [stato, intestazioni (testo), URL finale] dell'ultima richiesta
nat_fetchmeta:
    push rbx
    push r12
    sub rsp, 8
    mov edi, 3
    call arr_new
    mov rbx, rax
    mov eax, [resp_status]
    test eax, eax
    jnz .s
    mov eax, 200                ; risposte precaricate o file: 200
.s:
    cvtsi2sd xmm0, eax
    movq rsi, xmm0
    mov rdi, rbx
    call arr_push
    mov rdi, [resp_hdr]
    mov rsi, [resp_hlen]
    test rdi, rdi
    jnz .h
    lea rdi, [c_nohdr]
    xor esi, esi
.h:
    call str_new
    mov rsi, STR_TAG
    or rsi, rax
    mov rdi, rbx
    call arr_push
    mov rdi, [final_url]
    test rdi, rdi
    jnz .u
    lea rdi, [c_nohdr]
.u:
    call str_from_c
    mov rsi, STR_TAG
    or rsi, rax
    mov rdi, rbx
    call arr_push
    mov rax, OBJ_TAG
    or rax, rbx
    add rsp, 8
    pop r12
    pop rbx
    ret
c_nohdr: db 0

fb_proto:                       ; rdi = valore -> rax = oggetto (o Object.prototype)
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFB
    jne .d
    mov rax, PTR_MASK
    and rax, rdi
    ret
.d:
    mov rax, [proto_object]
    ret

nat_navigate:                   ; __navigate(url [, 'POST', intestazioni, corpo])
    push rbx
    push r12
    mov rbx, rsi
    mov r12, rdx
    mov byte [np_on], 0
    mov rdi, [rbx]
    call cs_of
    mov rcx, rdx
    mov rdx, rax
    lea rdi, [pending_nav]
    lea rsi, [cur_url]
    call url_resolve
    mov byte [nav_flag], 1
    cmp r12, 4
    jb .r
    mov rdi, [rbx + 16]         ; intestazioni (stringa)
    call cs_of
    cmp rdx, 1000
    jae .r
    lea rdi, [np_hdr]
    mov rsi, rax
    mov rcx, rdx
    rep movsb
    mov byte [rdi], 0
    mov rdi, [rbx + 24]         ; corpo: stringa o ArrayBuffer
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFA
    jne .ab
    call cs_of
    jmp .copy
.ab:
    cmp eax, 0xFFFB
    jne .r
    mov rax, PTR_MASK
    and rax, rdi
    cmp dword [rax + O_CLASS], C_ABUF
    jne .r
    mov edx, [rax + O_LENGTH]
    mov rax, [rax + O_X]
.copy:                          ; rax = byte, rdx = quanti: in una mappa propria (l'arena si azzera con la pagina)
    push rax
    push rdx
    lea rsi, [rdx + 4096]
    cmp rsi, [np_cap]
    jbe .have
    mov rdi, [np_body]
    test rdi, rdi
    jz .map
    push rsi
    mov rsi, [np_cap]
    SYS 11
    pop rsi
.map:
    and rsi, -4096
    mov [np_cap], rsi
    xor edi, edi
    mov edx, 3                  ; PROT_READ | PROT_WRITE
    mov r10d, 0x22              ; MAP_PRIVATE | MAP_ANONYMOUS
    mov r8, -1
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    jb .mok
    xor eax, eax
    mov [np_cap], rax
.mok:
    mov [np_body], rax
.have:
    pop rcx
    pop rsi
    mov rdi, [np_body]
    test rdi, rdi
    jz .r
    mov [np_len], rcx
    rep movsb
    mov byte [np_on], 1
.r:
    pop r12
    pop rbx
    mov rax, V_UNDEF
    ret
; nav_post_arm: prima di caricare pending_nav: se la navigazione e' un invio POST, prepara metodo, intestazioni
; e corpo della richiesta (req_*, azzerati dal chiamante dopo fetch)
section .rodata
s_post: db "POST", 0
section .text
nav_post_arm:
    cmp byte [np_on], 0
    je .r
    mov byte [np_on], 0
    lea rax, [s_post]
    mov [req_method], rax
    lea rax, [np_hdr]
    mov [req_headers], rax
    mov rax, [np_body]
    mov [req_body], rax
    mov rax, [np_len]
    mov [req_blen], rax
.r: ret
nat_reload:
    mov byte [np_on], 0
    lea rdi, [pending_nav]
    lea rsi, [cur_url]
    call copy_cstr
    mov byte [nav_flag], 1
    mov rax, V_UNDEF
    ret
nat_media:                      ; __media(query) -> la media query vale? (css.asm)
    test rdx, rdx
    jz .no
    mov rdi, [rsi]
    call to_string
    lea rsi, [rax + JS_DATA]
    mov edx, [rax + JS_LEN]
    call media_ok
    test eax, eax
    jz .no
    mov rax, V_TRUE
    ret
.no:
    mov rax, V_FALSE
    ret
nat_back:
    mov byte [np_on], 0
    mov byte [nav_back], 1
    mov rax, V_UNDEF
    ret
; nav_pending: -> eax = 0 niente, 1 apri pending_nav, 2 indietro (e azzera)
nav_pending:
    cmp byte [nav_back], 0
    je .a
    mov byte [nav_back], 0
    mov eax, 2
    ret
.a:
    cmp byte [nav_flag], 0
    je .n
    mov byte [nav_flag], 0
    mov eax, 1
    ret
.n:
    xor eax, eax
    ret

; ---- tempo e timer ----
now_ms2:
    mov edi, 1
    lea rsi, [ts_buf]
    SYS 228
    mov rax, [ts_buf + 8]
    xor edx, edx
    mov ecx, 1000000
    div rcx
    mov rcx, rax
    mov rax, [ts_buf]
    imul rax, 1000
    add rax, rcx
    ret

; add_timer: rdi = funzione, rsi = ritardo ms, rdx = ripeti (0/1), rcx = array argomenti (valore) -> rax = id
add_timer:
    push rbx
    lea rbx, [timers]
    mov r8d, TIMER_MAX
.f:
    cmp qword [rbx], 0
    je .got
    add rbx, 48
    dec r8d
    jnz .f
    xor eax, eax
    pop rbx
    ret
.got:
    inc qword [timer_seq]
    mov rax, [timer_seq]
    mov [rbx], rax
    mov [rbx + 8], rdi
    mov [rbx + 32], rcx
    test rdx, rdx
    jz .one
    mov [rbx + 24], rsi
    jmp .due
.one:
    mov qword [rbx + 24], 0
.due:
    push rsi
    push rax
    call now_ms2
    pop rcx
    pop rsi
    add rax, rsi
    mov [rbx + 16], rax
    mov rax, rcx
    pop rbx
    ret

%macro TIMER_NATIVE 2           ; etichetta, 0 = una volta, 1 = ripetuto
%1:
    push rbx
    push r12
    mov rbx, rsi
    mov r12, rdx
    xor eax, eax
    cmp r12, 2
    jb .nodelay
    movq xmm0, [rbx + 8]
    cvttsd2si rax, xmm0
    test rax, rax
    jns .nodelay
    xor eax, eax
.nodelay:
    cmp rax, 4
    jge .ok
    mov eax, %2
    imul eax, 4                 ; gli intervalli non scendono sotto i 4 ms
.ok:
    push rax
    xor edi, edi
    call arr_new
    mov r8, rax
    mov rcx, 2
.args:
    cmp rcx, r12
    jae .adone
    push rcx
    push r8
    mov rdi, r8
    mov rsi, [rbx + rcx*8 + 8 - 8]
    call arr_push
    pop r8
    pop rcx
    inc rcx
    jmp .args
.adone:
    mov rcx, OBJ_TAG
    or rcx, r8
    pop rsi
    mov rdi, [rbx]
    mov edx, %2
    call add_timer
    cvtsi2sd xmm0, rax
    movq rax, xmm0
    pop r12
    pop rbx
    ret
%endmacro
TIMER_NATIVE nat_settimeout, 0
TIMER_NATIVE nat_setinterval, 1

nat_cleartimer:
    cmp rdx, 0
    je .r
    movq xmm0, [rsi]
    cvttsd2si rax, xmm0
    lea rcx, [timers]
    mov r8d, TIMER_MAX
.l:
    cmp [rcx], rax
    jne .n
    mov qword [rcx], 0
.n:
    add rcx, 48
    dec r8d
    jnz .l
.r:
    mov rax, V_UNDEF
    ret

; timers_run: esegue i timer scaduti; eax = 1 se ne ha eseguiti
timers_run:
    push rbx
    push r12
    push r13
    call bg_tick                ; risposte e immagini arrivate (bg.asm)
    mov r13d, eax
    call now_ms2
    mov r12, rax
    lea rbx, [timers]
    mov r8d, TIMER_MAX
.l:
    push r8
    cmp qword [rbx], 0
    je .n
    cmp [rbx + 16], r12
    jg .n
    mov rdi, [rbx + 8]
    mov rcx, [rbx + 32]
    mov rax, [rbx + 24]
    test rax, rax
    jz .once
    add rax, r12
    mov [rbx + 16], rax
    jmp .fire
.once:
    mov qword [rbx], 0
.fire:
    mov r13d, 1
    xor edx, edx
    xor r8d, r8d
    test rcx, rcx
    jz .call
    mov rax, PTR_MASK
    and rcx, rax
    mov rdx, [rcx + O_X]
    mov r8d, [rcx + O_LENGTH]
.call:
    mov rsi, V_UNDEF
    mov rcx, r8
    call js_call_safe
.n:
    pop r8
    add rbx, 48
    dec r8d
    jnz .l
    mov eax, r13d
    pop r13
    pop r12
    pop rbx
    ret

; timers_delay: -> eax = ms fino al prossimo timer, -1 se non ce ne sono
timers_delay:
    push rbx
    call now_ms2
    mov rdx, rax
    mov eax, -1
    mov rsi, 0x7FFFFFFF
    lea rbx, [timers]
    mov r8d, TIMER_MAX
.l:
    cmp qword [rbx], 0
    je .n
    mov rcx, [rbx + 16]
    sub rcx, rdx
    jns .p
    xor ecx, ecx
.p:
    cmp rcx, rsi
    jge .n
    mov rsi, rcx
    mov eax, ecx
.n:
    add rbx, 48
    dec r8d
    jnz .l
    pop rbx
    jmp bg_delay

; ---- eventi ----
; dom_click: rdi = nodo, esi = x, edx = y -> eax = 1 se un ascoltatore ha impedito l'azione predefinita
dom_click:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12d, esi
    mov r13d, edx
    lea rdi, [c_dispatch]
    call find_global
    test edx, edx
    jz .no
    push rax
    mov rdi, rbx
    call wrap_node
    sub rsp, 48
    mov [rsp], rax
    lea rdi, [c_click]
    call str_from_c
    mov rcx, STR_TAG
    or rax, rcx
    mov [rsp + 8], rax
    movsxd rax, r12d
    cvtsi2sd xmm0, rax
    movq [rsp + 16], xmm0
    movsxd rax, r13d
    cvtsi2sd xmm0, rax
    movq [rsp + 24], xmm0
    mov rdi, [rsp + 48]
    mov rsi, V_UNDEF
    mov rdx, rsp
    mov ecx, 4
    call js_call_safe
    add rsp, 56
    mov rcx, V_FALSE
    xor edx, edx
    cmp rax, rcx
    sete dl
    mov eax, edx
    jmp .out
.no:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; dom_hist_go: edi = -1 indietro / 1 avanti, rsi = indirizzo (stringa C) -> eax = 1 se la voce e' dello
; stesso documento (pushState): __histGo la applica e manda popstate
dom_hist_go:
    push rbx
    push r12
    mov ebx, edi
    mov r12, rsi
    lea rdi, [c_histgo]
    call find_global
    test edx, edx
    jz .no
    push rax
    mov rdi, r12
    call str_from_c
    mov rcx, STR_TAG
    or rax, rcx
    sub rsp, 32
    mov [rsp + 8], rax
    cvtsi2sd xmm0, ebx
    movq [rsp], xmm0
    mov rdi, [rsp + 32]
    mov rsi, V_UNDEF
    mov rdx, rsp
    mov ecx, 2
    call js_call_safe
    add rsp, 40
    mov rcx, V_TRUE
    xor edx, edx
    cmp rax, rcx
    sete dl
    mov eax, edx
    jmp .out
.no:
    xor eax, eax
.out:
    pop r12
    pop rbx
    ret

; __urlSet(indirizzo, modo): pushState (1), replaceState (0), indietro (2) / avanti (3) nello stesso documento
nat_urlset:
    push rbx
    push r12
    mov rbx, rsi
    xor r12d, r12d
    cmp rdx, 2
    jb .m
    movq xmm0, [rbx + 8]
    cvttsd2si r12d, xmm0
.m:
    mov rdi, [rbx]
    call cs_of
    mov rcx, rdx
    mov rdx, rax
    lea rdi, [hist_url]
    lea rsi, [cur_url]
    call url_resolve
    lea rdi, [hist_url]
    mov esi, r12d
    call url_same_doc
    mov rax, V_UNDEF
    pop r12
    pop rbx
    ret

; __dda(oggetto): lo rende come document.all (typeof "undefined", falso, == null)
nat_dda:
    mov rax, [rsi]
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .r
    mov rcx, PTR_MASK
    and rcx, rax
    or dword [rcx + O_FLAGS], OF_DDA
.r:
    ret

; dom_key: edi = codice, esi = carattere (0 se nessuno), edx = modificatori, ecx = 0 pressione / 1 rilascio
; -> eax = 1 se la pagina ha gestito il tasto (campo di testo, preventDefault)
dom_key:
    push rbx
    push r12
    push r13
    push r14
    mov ebx, edi
    mov r12d, esi
    mov r13d, edx
    mov r14d, ecx
    lea rdi, [c_keyevent]
    call find_global
    test edx, edx
    jz .no
    push rax
    sub rsp, 48
    mov eax, ebx
    cvtsi2sd xmm0, rax
    movq [rsp], xmm0
    mov eax, r12d
    cvtsi2sd xmm0, rax
    movq [rsp + 8], xmm0
    mov eax, r13d
    cvtsi2sd xmm0, rax
    movq [rsp + 16], xmm0
    mov eax, r14d
    cvtsi2sd xmm0, rax
    movq [rsp + 24], xmm0
    mov rdi, [rsp + 48]
    mov rsi, V_UNDEF
    mov rdx, rsp
    mov ecx, 4
    call js_call_safe
    add rsp, 56
    mov rcx, V_TRUE
    xor edx, edx
    cmp rax, rcx
    sete dl
    mov eax, edx
    jmp .out
.no:
    xor eax, eax
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; __setfocus(nodo, colonna, riga): il campo che ha il fuoco e dove sta il cursore (riga -1 = campo a una riga)
nat_setfocus:
    push rbx
    mov rbx, rsi
    mov rdi, [rbx]
    call unwrap
    mov [focus_node], rax
    movq xmm0, [rbx + 8]
    cvttsd2si eax, xmm0
    mov [focus_col], eax
    movq xmm0, [rbx + 16]
    cvttsd2si eax, xmm0
    mov [focus_line], eax
    mov byte [dom_dirty], 1
    mov rax, V_UNDEF
    pop rbx
    ret

; ---- esecuzione degli script della pagina ----
; dom_run_scripts: rdi = radice (tutti i <script> in ordine di documento) e poi gli eventi di caricamento
; dom_run_scripts: rdi = documento. Come nei browser, gli script esterni async/defer partono dopo
; quelli normali (prima passata: si saltano; seconda: i rimasti, nell'ordine del documento)
dom_run_scripts:
    push rdi
    mov byte [drs_skip], 1
    call drs_walk
    pop rdi
    mov byte [drs_skip], 0
    jmp drs_walk

drs_walk:
    push rbx
    push r12
    mov rbx, rdi
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    jne .kids
    cmp dword [rbx + N_TAG], T_SCRIPT
    jne .kids
    cmp byte [drs_skip], 0
    je .run
    mov rdi, rbx
    lea rsi, [c_src_a]
    call get_attr
    test rax, rax
    jz .run
    mov rdi, rbx
    lea rsi, [c_async_a]
    call get_attr
    test rax, rax
    jnz .out
    mov rdi, rbx
    lea rsi, [c_defer_a]
    call get_attr
    test rax, rax
    jnz .out
.run:
    mov rdi, rbx
    call run_script_node
    jmp .out
.kids:
    mov r12, [rbx + N_FIRST]
.l:
    test r12, r12
    jz .out
    mov rdi, r12
    call drs_walk
    mov r12, [r12 + N_NEXT]
    jmp .l
.out:
    pop r12
    pop rbx
    ret

; has_js: rdi = testo, rdx = lunghezza -> eax = 1 se contiene "javascript"
has_js:
    cmp rdx, 10
    jb .no
    sub rdx, 9
.l:
    cmp dword [rdi], 'java'
    jne .n
    cmp dword [rdi + 4], 'scri'
    jne .n
    cmp word [rdi + 8], 'pt'
    je .yes
.n:
    inc rdi
    dec rdx
    jnz .l
.no:
    xor eax, eax
    ret
.yes:
    mov eax, 1
    ret

run_script_node:
    push rbx
    push r12
    xor r12d, r12d
    mov rbx, rdi
    mov eax, 1
    test dword [rbx + N_NFLAGS], 1  ; ogni script parte una volta sola
    jnz .done
    or dword [rbx + N_NFLAGS], 1
    call .cur                   ; document.currentScript durante lo script
    call .body
    push rax
    push rax
    mov rsi, V_NULL             ; e poi di nuovo null
    lea rdi, [c_curscript]
    call global_def
    pop rax
    pop rax
.done:
    pop r12
    pop rbx
    ret
.cur:
    mov rdi, rbx
    call wrap_node
    mov rsi, rax
    lea rdi, [c_curscript]
    jmp global_def
.body:
    push rbx
    push r12
    xor r12d, r12d
    mov rdi, rbx
    lea rsi, [c_type]
    call get_attr
    test rax, rax
    jz .typeok
    cmp rdx, 0
    je .typeok
    cmp rdx, 6
    jne .notmod
    cmp dword [rax], 'modu'
    jne .notmod
    cmp word [rax + 4], 'le'
    jne .notmod
    mov r12d, 1
    jmp .typeok
.notmod:
    cmp rdx, 9                  ; importmap: specificatori nudi dei moduli
    jne .notmap
    mov rcx, 'importma'
    cmp [rax], rcx
    jne .notmap
    cmp byte [rax + 8], 'p'
    jne .notmap
    mov r12d, 2
    jmp .typeok
.notmap:
    mov rdi, rax
    call has_js
    test eax, eax
    jz .out
.typeok:
    mov rdi, rbx
    lea rsi, [c_src]
    call get_attr
    test rax, rax
    jz .inline
    cmp rdx, 5                  ; src="data:...": il codice e' nell'attributo (Instagram)
    jb .notdata
    mov ecx, [rax]
    or ecx, 0x20202020
    cmp ecx, 'data'
    jne .notdata
    cmp byte [rax + 4], ':'
    jne .notdata
    mov rdi, rax
    mov rsi, rdx
    call data_decode
    test rax, rax
    jz .fail
    mov rdi, rax
    mov rsi, rdx
    lea rdx, [cur_url]
    mov ecx, r12d
    call run_text
    jmp .out
.notdata:
    mov rcx, rdx
    mov rdx, rax
    lea rdi, [url_buf]
    lea rsi, [cur_url]
    call url_resolve
    lea rdi, [url_buf]
    call fetch
    test rax, rax
    jz .fail
    mov rdi, rax
    mov rsi, rdx
    lea rdx, [url_buf]
    mov ecx, r12d
    call run_text
    jmp .out
.fail:
    pop r12
    pop rbx
    xor eax, eax                ; scaricamento non riuscito
    ret
.inline:
    mov rax, [rbx + N_FIRST]
    test rax, rax
    jz .out
    cmp dword [rax + N_TYPE], NT_TEXT
    jne .out
    mov rdi, [rax + N_TEXT]
    mov rsi, [rax + N_TLEN]
    lea rdx, [cur_url]
    mov ecx, r12d
    call run_text
.out:
    pop r12
    pop rbx
    mov eax, 1
    ret

; run_text: rdi = testo, rsi = lunghezza, rdx = URL (C), ecx = 1 modulo, 2 import map
run_text:
    test ecx, ecx
    jnz .mod
    mov [script_url_c], rdx
    push rdi
    push rsi
    mov rdi, rdx
    call script_register
    pop rsi
    pop rdi
    sub rsp, 8
    call js_run_script
    add rsp, 8
    mov qword [script_url_c], 0
    mov dword [script_id], 0
    ret
.mod:
    push rbx
    push rcx
    mov rbx, rdx
    call str_new
    mov rcx, STR_TAG
    or rax, rcx
    mov rsi, rax
    lea rdi, [c_modsrc]
    call global_def
    mov rdi, rbx
    call str_from_c
    mov rcx, STR_TAG
    or rax, rcx
    mov rsi, rax
    lea rdi, [c_modurl]
    call global_def
    pop rcx
    lea rdi, [modcall]
    mov esi, modcall_len
    cmp ecx, 2
    jne .run
    lea rdi, [mapcall]
    mov esi, mapcall_len
.run:
    pop rbx
    jmp js_run_script


; ---- avvio del mondo dei documenti ----
js_dom_init:
    mov qword [focus_node], 0
    xor eax, eax                ; i prototipi della pagina di prima puntano a un heap gia' svuotato
    lea rdi, [proto_map]
    mov ecx, 7
    rep stosq
    mov [mut_on], rax
    push rbx
    push r12
    lea rax, [dom_hook_get]
    mov [hook_get], rax
    lea rax, [dom_hook_set]
    mov [hook_set], rax
    mov byte [dom_dirty], 0
    mov byte [nav_flag], 0
    mov byte [nav_back], 0
    mov qword [timer_seq], 0
    lea rdi, [timers]
    xor eax, eax
    mov ecx, TIMER_MAX * 48 / 8
    rep stosq
    ; chiavi
    lea rbx, [getter_tab]
    xor r12d, r12d
.gk:
    mov rdi, [rbx]
    test rdi, rdi
    jz .gdone
    call intern_c
    mov [getter_keys + r12*8], rax
    add rbx, 16
    inc r12d
    jmp .gk
.gdone:
    mov qword [getter_keys + r12*8], 0
    lea rdi, [kh_get]
    lea rdx, [getter_keys]
    call kh_build
    lea rbx, [setter_tab]
    xor r12d, r12d
.sk:
    mov rdi, [rbx]
    test rdi, rdi
    jz .sdone
    call intern_c
    mov [setter_keys + r12*8], rax
    add rbx, 16
    inc r12d
    jmp .sk
.sdone:
    mov qword [setter_keys + r12*8], 0
    lea rdi, [kh_set]
    lea rdx, [setter_keys]
    call kh_build
    lea rdi, [c_href_s]
    call intern_c
    mov [k_href], rax
    lea rdi, [c_csstext_s]
    call intern_c
    mov [k_csstext], rax
    ; prototipo degli elementi
    mov rdi, [proto_object]
    call obj_new
    mov [proto_element], rax
    mov rbx, rax
    lea rdi, [c_proto_element]
    mov rsi, OBJ_TAG
    or rsi, rbx
    call global_def
    DEFN rbx, "getAttribute", nat_getattr
    DEFN rbx, "hasAttribute", nat_hasattr
    DEFN rbx, "setAttribute", nat_setattr
    DEFN rbx, "removeAttribute", nat_rmattr
    DEFN rbx, "__attrs", nat_attrs
    DEFN rbx, "appendChild", nat_append
    DEFN rbx, "contains", nat_contains
    DEFN rbx, "__qs", nat_qs
    DEFN rbx, "__qsa", nat_qsa
    DEFN rbx, "__mt", nat_mt
    DEFN rbx, "__cl", nat_cl
    DEFN rbx, "insertBefore", nat_insertbefore
    DEFN rbx, "removeChild", nat_removechild
    DEFN rbx, "remove", nat_remove
    DEFN rbx, "cloneNode", nat_clone
    DEFN rbx, "getElementById", nat_getbyid
    DEFN rbx, "createElement", nat_createel
    DEFN rbx, "createTextNode", nat_createtext
    DEFN rbx, "createComment", nat_createcomment
    DEFN [global_obj], "setTimeout", nat_settimeout
    DEFN [global_obj], "setInterval", nat_setinterval
    DEFN [global_obj], "clearTimeout", nat_cleartimer
    DEFN [global_obj], "clearInterval", nat_cleartimer
    DEFN [global_obj], "__mkfn", nat_mkfn
    DEFN [global_obj], "__navigate", nat_navigate
    DEFN [global_obj], "__setfocus", nat_setfocus
    DEFN [global_obj], "__fetch", nat_fetchtext
    DEFN [global_obj], "__reload", nat_reload
    DEFN [global_obj], "__back", nat_back
    DEFN [global_obj], "__urlSet", nat_urlset
    DEFN [global_obj], "__dda", nat_dda
    DEFN [global_obj], "__media", nat_media
    DEFN [global_obj], "__mediaOpen", nat_media_open
    DEFN [global_obj], "__mediaInfo", nat_media_info
    DEFN [global_obj], "__mediaPlay", nat_media_play
    DEFN [global_obj], "__mediaStop", nat_media_stop
    DEFN [global_obj], "__mediaDone", nat_media_done
    DEFN [global_obj], "__videoFrame", nat_video_frame
    DEFN [global_obj], "__sbNew", nat_sb_new
    DEFN [global_obj], "__sbAppend", nat_sb_append
    DEFN [global_obj], "__sbInfo", nat_sb_info
    DEFN [global_obj], "__msAttach", nat_ms_attach
    DEFN [global_obj], "__mediaPump", nat_media_pump
    DEFN [global_obj], "__fetchBin", nat_fetchbin
    DEFN [global_obj], "__fetchX", nat_fetchx
    DEFN [global_obj], "__fetchMeta", nat_fetchmeta
    DEFN [global_obj], "__fetchBg", nat_fetchbg
    DEFN [global_obj], "__preload", nat_preload
    DEFN [global_obj], "__bgTake", nat_bgtake
    DEFN [global_obj], "__imgStat", nat_imgstat
    DEFN [global_obj], "__cookie", nat_cookie
    DEFN [global_obj], "__utf8dec", nat_utf8dec
    DEFN [global_obj], "__traceOn", nat_traceon
    DEFN [global_obj], "__cstyle", nat_cstyle
    DEFN [global_obj], "__rect", nat_rect
    DEFN [global_obj], "__vw", nat_vw
    DEFN [global_obj], "__scrollSet", nat_scrollset
    DEFN [global_obj], "__traceHere", nat_tracehere
    DEFN [global_obj], "__env", nat_env
    DEFN [global_obj], "__referrer", nat_referrer
    DEFN [global_obj], "__addSheet", nat_addsheet
    DEFN [global_obj], "__runScriptEl", nat_runscriptel
    DEFN [global_obj], "__scriptStarted", nat_scriptstarted
    DEFN [global_obj], "__utf8enc", nat_utf8enc
    DEFN [global_obj], "__nodeProtos", nat_nodeprotos
    DEFN [global_obj], "__inDoc", nat_indoc
    DEFN [global_obj], "__rootOf", nat_rootof
    DEFN [global_obj], "__ceList", nat_celist
    DEFN [global_obj], "__setShadow", nat_setshadow
    DEFN [global_obj], "__nodeGet", nat_nodeget
    DEFN [global_obj], "__mutOn", nat_muton
    ; document
    mov rdi, [dom_root]
    test rdi, rdi
    jz .nodoc
    call wrap_node
    mov [doc_wrapper], rax
    lea rdi, [c_document]
    mov rsi, rax
    call global_def
.nodoc:
    ; location
    mov rdi, [proto_object]
    call obj_new
    mov dword [rax + O_CLASS], C_ELEMENT
    mov qword [rax + O_Y], 2
    mov [loc_obj], rax
    lea rdi, [c_location]
    mov rsi, OBJ_TAG
    or rsi, rax
    call global_def
    lea rdi, [c_innerWidth]
    mov eax, [view_w]
    cvtsi2sd xmm0, rax
    movq rsi, xmm0
    call global_def
    lea rdi, [c_innerHeight]
    mov eax, [media_h]
    cvtsi2sd xmm0, rax
    movq rsi, xmm0
    call global_def
    lea rdi, [dom_prelude]
    mov esi, dom_prelude_end - dom_prelude
    call js_run_script
    pop r12
    pop rbx
    ret

; dom_fire_load: dopo gli script
dom_fire_load:
    lea rdi, [c_fireload]
    call find_global
    test edx, edx
    jz .r
    mov rdi, rax
    mov rsi, V_UNDEF
    xor edx, edx
    xor ecx, ecx
    call js_call_safe
.r:
    ret
global dom_fire_load

section .rodata
c_src_a:   db "src", 0
c_async_a: db "async", 0
c_defer_a: db "defer", 0
section .bss
drs_skip:  resb 1
section .rodata
c_href_s: db "href", 0
c_csstext_s: db "cssText", 0

; ---- tabelle (nome, funzione) ----
%macro G 2
section .rodata
%%n: db %1, 0
section .data
    dq %%n, %2
%endmacro
section .data
align 8
in_tags:                        ; getter, tag che lo hanno (0 = fine); quelli non elencati valgono per tutti
    dq g_value
    db T_INPUT, T_TEXTAREA, T_SELECT, T_OPTION, T_BUTTON, T_LI, T_PARAM, 0
    dq g_src
    db T_IMG, T_SCRIPT, T_IFRAME, T_VIDEO, T_AUDIO, T_SOURCE, T_TRACK, T_EMBED, T_INPUT, 0
    dq g_href
    db T_A, T_AREA, T_LINK, T_BASE, 0
    dq g_type
    db T_INPUT, T_BUTTON, T_SCRIPT, T_LINK, T_STYLE, T_SOURCE, T_OL, T_EMBED, T_SELECT, T_TEXTAREA, 0
    dq g_name
    db T_INPUT, T_SELECT, T_TEXTAREA, T_BUTTON, T_FORM, T_IFRAME, T_META, T_PARAM, 0
    dq g_alt
    db T_IMG, T_INPUT, T_AREA, 0
    dq g_placeholder
    db T_INPUT, T_TEXTAREA, 0
    dq g_checked
    db T_INPUT, 0
    dq g_disabled
    db T_INPUT, T_BUTTON, T_SELECT, T_TEXTAREA, T_OPTION, T_LINK, 0
    dq 0
align 8
getter_tab:
    G "nodeType", g_nodetype
    G "nodeName", g_nodename
    G "tagName", g_nodename
    G "localName", g_lname
    G "id", g_id
    G "className", g_class
    G "textContent", g_text
    G "innerText", g_text
    G "nodeValue", g_nodevalue
    G "data", g_cdata
    G "innerHTML", g_innerhtml
    G "outerHTML", g_outerhtml
    G "parentNode", g_parent
    G "parentElement", g_parent
    G "firstChild", g_first
    G "lastChild", g_last
    G "nextSibling", g_next
    G "previousSibling", g_prev
    G "firstElementChild", g_elfirst
    G "lastElementChild", g_ellast
    G "nextElementSibling", g_elnext
    G "previousElementSibling", g_elprev
    G "children", g_children
    G "childNodes", g_childnodes
    G "style", g_style
    G "classList", g_classlist
    G "dataset", g_dataset
    G "href", g_href
    G "src", g_src
    G "value", g_value
    G "type", g_type
    G "name", g_name
    G "title", g_title
    G "alt", g_alt
    G "placeholder", g_placeholder
    G "checked", g_checked
    G "disabled", g_disabled
    G "offsetWidth", g_offw
    G "offsetHeight", g_offh
    G "offsetLeft", g_offx
    G "offsetTop", g_offy
    G "clientWidth", g_cliw
    G "clientHeight", g_clih
    G "body", g_body
    G "head", g_head
    G "documentElement", g_docel
    G "location", g_location
    G "ownerDocument", g_doc
    dq 0, 0
setter_tab:
    G "id", s_id
    G "className", s_class
    G "textContent", s_text
    G "innerText", s_text
    G "nodeValue", s_nodevalue
    G "data", s_cdata
    G "innerHTML", s_html
    G "style", s_style
    G "href", s_href
    G "src", s_src
    G "value", s_value
    G "type", s_type
    G "name", s_name
    G "title", s_title
    G "alt", s_alt
    G "placeholder", s_placeholder
    G "checked", s_checked
    G "disabled", s_disabled
    dq 0, 0
section .text
