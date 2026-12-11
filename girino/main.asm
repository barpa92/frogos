; =============================================================================
;  Girino - main.asm: punto d'ingresso
;    girino --tree file.html           stampa l'albero del documento
; =============================================================================
bits 64
%include "g.inc"

extern h264_test
extern rt_init, read_file, html_parse, out_str, out_cstr, out_char, out_num, out_flush, fatal
extern js_page_init, js_lib_init, js_run_script, js_dom_init, dom_run_scripts, dom_fire_load, dom_root, timers_run, dom_dirty
extern view_w, pf_page, nav_pending, nav_post_arm, pending_nav, req_method
extern col_mode
extern frame_main, tab_main, gui_main, str_eq_c, cstr_len, parse_uint, css_collect, page_layout_sh, page_layout, page_h, page_bg

section .rodata
nl_char:    db 10
m_usage:    db "uso: girino --tree FILE | --dump FILE [larghezza] | --js FILE", 0
o_dump:     db "--dump", 0
o_js:       db "--js", 0
o_get:      db "--get", 0
o_img:      db "--img", 0
o_vp8:      db "--vp8", 0
o_h264:     db "--h264", 0
o_yuv:      db "yuv", 0
o_tempo:    db "tempo", 0
o_opus:     db "--opus", 0
o_pcm:      db "--pcm", 0
o_aac:      db "--aac", 0
o_mp4:      db "--mp4", 0
o_shot:     db "--shot", 0
o_runshot:  db "--runshot", 0
s_fontenv:  db "GIRINO_FONT="
s_traceenv: db "GIRINO_TRACE="
s_colenv:   db "GIRINO_COL="
s_styleenv: db "GIRINO_STYLE="
s_kmenv:    db "GIRINO_KEYMAP="
s_dbgbig:   db "riquadro grande:", 0
s_caenv:    db "GIRINO_CA="
s_insenv:   db "GIRINO_INSECURE=1", 0
s_procfont: db "/proc/font", 0
o_run:      db "--run", 0
o_frame:    db "--frame", 0
o_tab:      db "--tab", 0
s_page:     db "pagina altezza=", 0
s_nav:      db "navigazione ", 0
s_bg:       db " sfondo=", 0
s_rect:     db "RETT", 0
s_border:   db "CORN", 0
s_titem:    db "TESTO", 0
s_image:    db "IMG", 0
s_q:        db ' "', 0
m_open:     db "girino: non riesco ad aprire il file", 0
o_tree:     db "--tree", 0
s_libellula: db "libellula", 0
s_text:     db "#text ", 0
; le applicazioni: girino lanciato con un altro nome (link in /bin) e' un'altra applicazione.
; Tabella nome -> funzione (edi = argc, rsi = argv); per aggiungerne una basta una riga.
app_tab:    dq a_loto, loto_main
            dq a_raganella, raganella_main
            dq s_libellula, libellula_app
            dq 0
a_loto:     db "loto", 0
a_raganella: db "raganella", 0

section .text
extern media_pcm, mp4_dump, aac_dump
extern loto_main, raganella_main
extern shot_fd
extern vp8_ivf, vp8_webm, opus_webm, img_decode, ui_shot, font_load, x509_set_ca, tls_insecure
extern keymap_path
extern posta_main
extern js_trace, env_ptr, css_dbg_sel, css_dbg_len, css_dbg_on, dbg_node
extern net_msg, fetch, cur_url, copy_cstr, has_scheme, final_url, page_referrer
global _start
extern os_stack_top
; libellula: il client di posta (posta.asm) vuole anche il TLS dall'ambiente e envp in rdx;
; r12 = argc e r13 = argv valgono ancora (si arriva qui con un salto da _start)
libellula_app:
    mov rdi, [env_ptr]
    call env_tls
    mov rdi, r12
    mov rsi, r13
    lea rdx, [r13 + r12 * 8 + 8]
    jmp posta_main
_start:
    mov [os_stack_top], rsp
    mov r12, [rsp]              ; argc
    lea r13, [rsp + 8]          ; argv
    call rt_init
    ; senza finestra si impagina con il font del kernel (o quello di $GIRINO_FONT), se c'e'
    lea rbx, [r13 + r12 * 8 + 8]    ; ambiente
.fenv:
    mov rdi, [rbx]
    test rdi, rdi
    jz .fproc
    lea rsi, [s_fontenv]
    mov ecx, 12
    repe cmpsb
    je .fgot
    add rbx, 8
    jmp .fenv
.fgot:
    call font_load
    jmp .fdone
.fproc:
    lea rdi, [s_procfont]
    call font_load
.fdone:
    lea rbx, [r13 + r12 * 8 + 8]    ; GIRINO_TRACE=1: ogni throw sulla console (prove)
.tenv:
    mov rdi, [rbx]
    test rdi, rdi
    jz .tdone
    lea rsi, [s_traceenv]
    mov ecx, 13
    repe cmpsb
    jne .tnext
    mov byte [js_trace], 1
.tnext:
    mov rdi, [rbx]                  ; GIRINO_COL=1: negli errori la colonna al posto della riga
    lea rsi, [s_colenv]
    mov ecx, 11
    repe cmpsb
    jne .tnext2
    mov byte [col_mode], 1
.tnext2:
    mov rdi, [rbx]                  ; GIRINO_STYLE=selettore: cascata e riquadri grandi (sviluppo)
    lea rsi, [s_styleenv]
    mov ecx, 13
    repe cmpsb
    jne .tnext3
    mov [css_dbg_sel], rdi
    call cstr_len
    mov [css_dbg_len], rax
.tnext3:
    mov rdi, [rbx]                  ; GIRINO_KEYMAP=file: tabelle della tastiera fuori da FrogOS (prove)
    lea rsi, [s_kmenv]
    mov ecx, 14
    repe cmpsb
    jne .tnext4
    mov [keymap_path], rdi
.tnext4:
    add rbx, 8
    jmp .tenv
.tdone:
    lea rdi, [r13 + r12 * 8 + 8]
    mov [env_ptr], rdi
    mov rdi, [r13]              ; il nome con cui e' stato lanciato: un'applicazione?
    call app_find
    test rax, rax
    jz .browser
    mov edi, r12d
    mov rsi, r13
    jmp rax
.browser:
    mov rdi, [env_ptr]
    call env_tls
    xor edi, edi                ; senza argomenti: la finestra, pagina iniziale
    cmp r12, 1
    je .gui
    mov rdi, [r13 + 8]
    cmp word [rdi], '--'
    jne .gui                    ; un indirizzo: la finestra su quella pagina
    cmp r12, 3
    jb .usage
    mov rdi, [r13 + 8]
    call cstr_len
    mov rdx, rax
    mov rdi, [r13 + 8]
    mov rsi, o_frame
    call str_eq_c
    test eax, eax
    jz .nofr
    cmp r12, 6                  ; --frame URL REFERENTE L A (avviato da un <iframe>)
    jb .usage
    lea rdi, [r13 + 16]
    lea rsi, [r13 + r12*8 + 8]
    jmp frame_main
.nofr:
    mov rdi, [r13 + 8]
    call cstr_len
    mov rdx, rax
    mov rdi, [r13 + 8]
    mov rsi, o_tab
    call str_eq_c
    test eax, eax
    jz .notab
    cmp r12, 6                  ; --tab URL L A MODO (una scheda della finestra)
    jb .usage
    lea rdi, [r13 + 16]
    lea rsi, [r13 + r12*8 + 8]
    jmp tab_main
.notab:
    mov rdi, [r13 + 8]
    call cstr_len
    mov rdx, rax
    mov rdi, [r13 + 8]
    mov rsi, o_js
    call str_eq_c
    test eax, eax
    jnz .js
    mov rdi, [r13 + 8]
    call cstr_len
    mov rdx, rax
    mov rdi, [r13 + 8]
    mov rsi, o_get
    call str_eq_c
    test eax, eax
    jnz .get
    mov rdi, [r13 + 8]
    call cstr_len
    mov rdx, rax
    mov rdi, [r13 + 8]
    mov rsi, o_img
    call str_eq_c
    test eax, eax
    jnz .img
    mov rdi, [r13 + 8]
    call cstr_len
    mov rdx, rax
    mov rdi, [r13 + 8]
    mov rsi, o_vp8
    call str_eq_c
    test eax, eax
    jnz .vp8
    mov rdi, [r13 + 8]
    call cstr_len
    mov rdx, rax
    mov rdi, [r13 + 8]
    mov rsi, o_h264
    call str_eq_c
    test eax, eax
    jnz .h264
    mov rdi, [r13 + 8]
    call cstr_len
    mov rdx, rax
    mov rdi, [r13 + 8]
    mov rsi, o_opus
    call str_eq_c
    test eax, eax
    jnz .opus
    mov rdi, [r13 + 8]
    call cstr_len
    mov rdx, rax
    mov rdi, [r13 + 8]
    mov rsi, o_pcm
    call str_eq_c
    test eax, eax
    jnz .pcm
    mov rdi, [r13 + 8]
    call cstr_len
    mov rdx, rax
    mov rdi, [r13 + 8]
    mov rsi, o_aac
    call str_eq_c
    test eax, eax
    jnz .aac
    mov rdi, [r13 + 8]
    call cstr_len
    mov rdx, rax
    mov rdi, [r13 + 8]
    mov rsi, o_mp4
    call str_eq_c
    test eax, eax
    jnz .mp4
    mov rdi, [r13 + 8]
    call cstr_len
    mov rdx, rax
    mov rdi, [r13 + 8]
    mov rsi, o_tree
    call str_eq_c
    mov r14d, eax               ; 1 = --tree
    test eax, eax
    jnz .mode
    mov rdi, [r13 + 8]
    call cstr_len
    mov rdx, rax
    mov rdi, [r13 + 8]
    mov rsi, o_dump
    call str_eq_c
    test eax, eax
    jnz .mode
    mov rdi, [r13 + 8]
    call cstr_len
    mov rdx, rax
    mov rdi, [r13 + 8]
    mov rsi, o_run
    call str_eq_c
    test eax, eax
    jnz .isrun
    mov rdi, [r13 + 8]
    call cstr_len
    mov rdx, rax
    mov rdi, [r13 + 8]
    mov rsi, o_shot
    call str_eq_c
    test eax, eax
    jz .rshot
    mov r14d, 3
    jmp .mode
.rshot:                         ; --runshot: come --run (script e timer), poi la schermata come --shot
    mov rdi, [r13 + 8]
    call cstr_len
    mov rdx, rax
    mov rdi, [r13 + 8]
    mov rsi, o_runshot
    call str_eq_c
    test eax, eax
    jz .usage
    mov r14d, 4
    mov edi, 1                  ; la schermata va sull'uscita, i messaggi degli script su stderr
    SYS 32                      ; dup
    mov [shot_fd], eax
    mov edi, 2
    mov esi, 1
    SYS 33                      ; dup2(2, 1)
    jmp .mode
.isrun:
    mov r14d, 2
.mode:
    jmp .mode2
.img:                           ; --img FILE: decodifica e scrive larghezza, altezza (dword) e i pixel ARGB
    mov rdi, [r13 + 16]
    call read_file
    test rax, rax
    jz .noopen
    mov rdi, rax
    mov rsi, rdx
    call img_decode
    test rax, rax
    jz .imgfail
    sub rsp, 32
    mov [rsp], edx
    mov [rsp + 4], ecx
    mov [rsp + 8], rax
    imul edx, ecx
    shl rdx, 2
    mov [rsp + 16], edx         ; byte dei pixel (sotto 4 GiB)
    mov edi, 1
    mov rsi, rsp
    mov edx, 8
    SYS 1
    mov rsi, [rsp + 8]
    mov edx, [rsp + 16]
    mov edi, 1
    SYS 1
    xor edi, edi
    SYS 60
.imgfail:
    mov edi, 3
    SYS 60
.vp8:                           ; --vp8 FILE.ivf: decodifica il video e scrive i fotogrammi in I420
    mov rdi, [r13 + 16]
    call read_file
    test rax, rax
    jz .noopen
    mov rdi, rax
    mov rsi, rdx
    cmp dword [rax], 0xA3DF451A ; EBML: un file WebM
    je .webm
    call vp8_ivf
    mov edi, eax
    SYS 60
.webm:
    call vp8_webm
    mov edi, eax
    SYS 60
.h264:                          ; --h264 FILE [yuv|tempo]: decodifica un flusso H.264 Annex B
    xor r12d, r12d                  ; modo: 0 MD5 per fotogramma
    cmp qword [r13 + 24], 0
    je .h264r
    mov rdi, [r13 + 24]
    call cstr_len
    mov rdx, rax
    mov rdi, [r13 + 24]
    mov rsi, o_yuv
    call str_eq_c
    mov r12d, 1
    test eax, eax
    jnz .h264r
    mov rdi, [r13 + 24]
    call cstr_len
    mov rdx, rax
    mov rdi, [r13 + 24]
    mov rsi, o_tempo
    call str_eq_c
    mov r12d, 2
    test eax, eax
    jnz .h264r
    xor r12d, r12d
.h264r:
    mov rdi, [r13 + 16]
    call read_file
    test rax, rax
    jz .noopen
    mov rdi, rax
    mov rsi, rdx
    mov edx, r12d
    call h264_test
    mov edi, eax
    SYS 60
.opus:                          ; --opus FILE.webm: decodifica l'audio Opus in PCM s16le stereo 48 kHz
    mov rdi, [r13 + 16]
    call read_file
    test rax, rax
    jz .noopen
    mov rdi, rax
    mov rsi, rdx
    call opus_webm
    mov edi, eax
    SYS 60
.pcm:                           ; --pcm FILE [ms]: l'audio MP3/Ogg in PCM s16le come lo suonerebbe <audio>
    xor ebx, ebx                ; da dove (ms)
    cmp r12d, 4
    jb .pcm1
    mov rsi, [r13 + 24]
.pcmd:
    movzx eax, byte [rsi]
    sub eax, '0'
    cmp eax, 9
    ja .pcm1
    imul ebx, ebx, 10
    add ebx, eax
    inc rsi
    jmp .pcmd
.pcm1:
    mov rdi, [r13 + 16]
    call read_file
    test rax, rax
    jz .noopen
    mov rdi, rax
    mov rsi, rdx
    mov edx, ebx
    call media_pcm
    mov edi, eax
    SYS 60
.aac:                           ; --aac FILE: l'AAC (ADTS o MP4) in PCM s16le, tutti i canali
    mov rdi, [r13 + 16]
    call read_file
    test rax, rax
    jz .noopen
    mov rdi, rax
    mov rsi, rdx
    call aac_dump
    mov edi, eax
    SYS 60
.mp4:                           ; --mp4 FILE: tracce, metadati e campioni di un MP4
    mov rdi, [r13 + 16]
    call mp4_dump
    mov edi, eax
    SYS 60
.get:                           ; --get URL: scarica la pagina e ne scrive il contenuto
    mov rdi, [r13 + 16]
    call fetch
    test rax, rax
    jz .getfail
    mov rsi, rax
    mov edi, 1
    SYS 1
    xor edi, edi
    SYS 60
.getfail:
    mov rdi, [net_msg]
    test rdi, rdi
    jz .gf2
    mov rsi, rdi
    call cstr_len
    mov rdx, rax
    mov edi, 2
    SYS 1
    mov edi, 2                  ; a capo, come ogni messaggio d'errore
    lea rsi, [nl_char]
    mov edx, 1
    SYS 1
.gf2:
    mov edi, 1
    SYS 60
.mode2:
    mov rdi, [r13 + 16]         ; un indirizzo (https://...) si scarica,
    call cstr_len               ; cosi' script e fogli relativi lo seguono
    mov rcx, rax
    mov rsi, [r13 + 16]
    call has_scheme
    test eax, eax
    jz .file
    mov rdi, [r13 + 16]
    call fetch
    test rax, rax
    jz .getfail
    push rax
    lea rdi, [cur_url]
    mov rsi, [final_url]        ; dopo i reindirizzamenti
    test rsi, rsi
    jnz .cpurl
    mov rsi, [r13 + 16]
.cpurl:
    call copy_cstr
    call page_referrer
    pop rax
    jmp .parse2
.file:
    mov rdi, [r13 + 16]
    call read_file
    test rax, rax
    jz .noopen
    push rax
    lea rdi, [cur_url]
    mov rsi, [r13 + 16]
    call copy_cstr
    pop rax
.parse2:
    mov rsi, rax
    xor edi, edi
    call html_parse
    mov rbx, rax
    cmp r14d, 1
    jne .dump
    mov rdi, rbx
    xor esi, esi
    call dump_tree
    jmp .end
.dump:
    mov r15d, 800
    cmp r12, 4
    jb .lay
    mov rsi, [r13 + 24]
    mov rdi, rsi
    call cstr_len
    lea rdx, [rsi + rax]
    call parse_uint
    test rax, rax
    jz .lay
    mov r15d, eax
.lay:
    mov [view_w], r15d          ; per le media query
    mov rdi, rbx                ; fogli, script e immagini in parallelo
    call pf_page
    mov rdi, rbx
    call css_collect
    cmp r14d, 2
    je .runjs
    cmp r14d, 4
    jne .nojs
.runjs:
    mov [dom_root], rbx
    call js_page_init
    call js_lib_init
    call js_dom_init
    mov byte [dom_dirty], 1     ; non ancora impaginata: le misure lo chiedono
    mov rdi, rbx
    call dom_run_scripts
    call dom_fire_load
    mov byte [dom_dirty], 0     ; come la finestra: la pagina si impagina prima dei timer
    mov rdi, [dom_root]
    mov esi, r15d
    call page_layout_sh
    mov ecx, 50                 ; qualche giro di timer, per vedere cosa fanno
    cmp r12, 5                  ; --run URL LARGHEZZA MS: per MS millisecondi
    jb .tm
    mov rsi, [r13 + 32]
    mov rdi, rsi
    call cstr_len
    lea rdx, [rsi + rax]
    call parse_uint
    shr eax, 1
    mov ecx, eax
    test ecx, ecx
    jnz .tm
    mov ecx, 1
.tm:
    push rcx
    call timers_run
    cmp byte [dom_dirty], 0     ; come la finestra: dopo gli script si reimpagina, cosi' le misure
    je .tm2                     ; (offsetWidth, getBoundingClientRect) che leggono i timer sono vere
    mov byte [dom_dirty], 0
    mov rdi, [dom_root]
    mov esi, r15d
    call page_layout_sh
.tm2:
    sub rsp, 16
    mov qword [rsp], 0
    mov qword [rsp + 8], 2000000
    mov rdi, rsp
    xor esi, esi
    SYS 35                      ; nanosleep 2 ms
    add rsp, 16
    pop rcx
    dec ecx
    jnz .tm
    cmp r14d, 4
    je .nojs
    call nav_pending            ; uno script ha chiesto di andare altrove (form.submit(), location...):
    cmp eax, 1                  ; si stampa dove e, se e' un invio POST, la risposta
    jne .nojs
    mov rsi, s_nav
    call out_cstr
    mov rsi, pending_nav
    call out_cstr
    mov al, 10
    call out_char
    call nav_post_arm
    cmp qword [req_method], 0
    je .end
    mov rdi, pending_nav
    call fetch
    test rax, rax
    jz .end
    mov rsi, rax
    call out_str
    jmp .end
.nojs:
    mov rax, [css_dbg_len]
    mov [css_dbg_on], rax
    mov rdi, rbx
    mov esi, r15d
    call page_layout_sh
    mov rbx, rax
    mov qword [css_dbg_on], 0
    cmp qword [css_dbg_len], 0
    je .nodbg
    mov rdi, rbx
    call dbg_big
.nodbg:
    cmp r14d, 3
    jb .noshot
    mov rdi, rbx
    mov esi, r15d
    mov edx, [page_h]
    call ui_shot
    xor edi, edi
    SYS 60
.noshot:
    mov rsi, s_page
    call out_cstr
    mov eax, [page_h]
    call out_num
    mov rsi, s_bg
    call out_cstr
    mov eax, [page_bg]
    call out_hex
    mov al, 10
    call out_char
    call dump_items
.end:
    call out_flush
    xor edi, edi
    SYS 60
.js:
    mov rdi, [r13 + 16]
    call read_file
    test rax, rax
    jz .noopen
    push rax
    push rdx
    call js_page_init
    call js_lib_init
    pop rsi
    pop rdi
    call js_run_script
    xor edi, edi
    SYS 60
.usage:
    mov rsi, m_usage
    call fatal
.noopen:
    mov rsi, m_open
    call fatal

.gui:
    lea rsi, [r13 + r12*8 + 8]
    jmp gui_main

; app_find: rdi = argv[0] -> rax = funzione dell'applicazione con quel nome base (0 = il browser)
app_find:
    mov rsi, rdi
.b:
    mov al, [rdi]
    test al, al
    jz .t
    inc rdi
    cmp al, '/'
    jne .b
    mov rsi, rdi
    jmp .b
.t:
    lea r8, [app_tab]
.n:
    mov rdx, [r8]
    test rdx, rdx
    jz .no
    xor ecx, ecx
.c:
    mov al, [rsi + rcx]
    cmp al, [rdx + rcx]
    jne .x
    test al, al
    jz .y
    inc ecx
    jmp .c
.x:
    add r8, 16
    jmp .n
.y:
    mov rax, [r8 + 8]
    ret
.no:
    xor eax, eax
    ret

; out_hex: eax -> #rrggbb
out_hex:
    push rbx
    mov ebx, eax
    mov al, '#'
    call out_char
    mov ecx, 24
.h:
    sub ecx, 4
    mov eax, ebx
    shr eax, cl
    and eax, 15
    cmp al, 10
    jb .d
    add al, 'a' - '0' - 10
.d:
    add al, '0'
    push rcx
    call out_char
    pop rcx
    test ecx, ecx
    jnz .h
    pop rbx
    ret

; out_field: eax = intero con segno preceduto da uno spazio
out_field:
    push rax
    mov al, ' '
    call out_char
    pop rax
    jmp out_num

; dump_items: rbx = lista di disegno
global dump_items
dump_items:
    push rbx
    push r12
.l:
    test rbx, rbx
    jz .out
    mov eax, [rbx + I_TYPE]
    mov rsi, s_rect
    cmp eax, IT_RECT
    je .p
    mov rsi, s_border
    cmp eax, IT_BORDER
    je .p
    mov rsi, s_image
    cmp eax, IT_IMAGE
    je .p
    mov rsi, s_titem
.p:
    call out_cstr
    movsxd rax, dword [rbx + I_X]
    call out_field
    movsxd rax, dword [rbx + I_Y]
    call out_field
    movsxd rax, dword [rbx + I_W]
    call out_field
    movsxd rax, dword [rbx + I_H]
    call out_field
    mov al, ' '
    call out_char
    mov eax, [rbx + I_COLOR]
    call out_hex
    cmp dword [rbx + I_TYPE], IT_TEXT
    jne .nl
    mov eax, [rbx + I_FLAGS]
    call out_field
    mov rsi, s_q
    call out_cstr
    mov rsi, [rbx + I_TEXT]
    mov rdx, [rbx + I_TLEN]
    call out_str
    mov al, '"'
    call out_char
.nl:
    mov al, 10
    call out_char
    mov rbx, [rbx + I_NEXT]
    jmp .l
.out:
    pop r12
    pop rbx
    ret

; dbg_big: rdi = lista di disegno -> i rettangoli grandi (almeno 400x200) con la catena dei nodi
dbg_big:
    push rbx
    push r12
    mov rbx, rdi
.l:
    test rbx, rbx
    jz .out
    cmp dword [rbx + I_TYPE], IT_RECT
    jne .n
    cmp dword [rbx + I_W], 400
    jl .n
    cmp dword [rbx + I_H], 200
    jl .n
    mov rsi, s_dbgbig
    call out_cstr
    movsxd rax, dword [rbx + I_X]
    call out_field
    movsxd rax, dword [rbx + I_Y]
    call out_field
    movsxd rax, dword [rbx + I_W]
    call out_field
    movsxd rax, dword [rbx + I_H]
    call out_field
    mov al, ' '
    call out_char
    mov eax, [rbx + I_COLOR]
    call out_hex
    mov r12, [rbx + I_NODE]
.up:
    test r12, r12
    jz .nl
    cmp dword [r12 + N_TYPE], NT_ELEMENT
    jne .nl
    mov al, ' '
    call out_char
    mov al, '<'
    call out_char
    mov rdi, r12
    call dbg_node
    mov r12, [r12 + N_PARENT]
    jmp .up
.nl:
    mov al, 10
    call out_char
.n:
    mov rbx, [rbx + I_NEXT]
    jmp .l
.out:
    call out_flush
    pop r12
    pop rbx
    ret

; dump_tree: rdi = nodo, esi = profondita'
dump_tree:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12d, esi
    mov r13d, esi
.ind:
    test r13d, r13d
    jz .node
    mov al, ' '
    call out_char
    call out_char
    dec r13d
    jmp .ind
.node:
    cmp dword [rbx + N_TYPE], NT_TEXT
    jne .elem
    mov rsi, s_text
    call out_cstr
    mov al, '"'
    call out_char
    mov rsi, [rbx + N_TEXT]
    mov rdx, [rbx + N_TLEN]
.tx:
    test rdx, rdx
    jz .txend
    mov al, [rsi]
    cmp al, 10
    jne .txc
    mov al, '\'
    call out_char
    mov al, 'n'
.txc:
    call out_char
    inc rsi
    dec rdx
    jmp .tx
.txend:
    mov al, '"'
    call out_char
    jmp .nl
.elem:
    mov al, '<'
    call out_char
    mov rsi, [rbx + N_TEXT]
    mov rdx, [rbx + N_TLEN]
    call out_str
    mov r13, [rbx + N_ATTRS]
.at:
    test r13, r13
    jz .atend
    mov al, ' '
    call out_char
    mov rsi, [r13 + A_NAME]
    mov rdx, [r13 + A_NLEN]
    call out_str
    mov al, '='
    call out_char
    mov al, '"'
    call out_char
    mov rsi, [r13 + A_VAL]
    mov rdx, [r13 + A_VLEN]
    call out_str
    mov al, '"'
    call out_char
    mov r13, [r13 + A_NEXT]
    jmp .at
.atend:
    mov al, '>'
    call out_char
.nl:
    mov al, 10
    call out_char
    mov r13, [rbx + N_FIRST]
.kids:
    test r13, r13
    jz .out
    mov rdi, r13
    lea esi, [r12 + 1]
    call dump_tree
    mov r13, [r13 + N_NEXT]
    jmp .kids
.out:
    pop r13
    pop r12
    pop rbx
    ret

; env_tls: rdi = ambiente. GIRINO_CA=file (radici fidate), GIRINO_INSECURE=1 (niente verifica dei certificati)
; prog_name: rdi = argv[0] -> rdi = nome base, rdx = sua lunghezza (per str_eq_c)
prog_name:
    mov rsi, rdi
.l: mov al, [rsi]
    test al, al
    jz .e
    inc rsi
    cmp al, '/'
    jne .l
    mov rdi, rsi
    jmp .l
.e: mov rdx, rsi
    sub rdx, rdi
    ret

env_tls:
    push rbx
    mov rbx, rdi
.l:
    mov rdi, [rbx]
    test rdi, rdi
    jz .e
    add rbx, 8
    lea rsi, [s_caenv]
    mov ecx, 10
    repe cmpsb
    jne .n1
    call x509_set_ca
    jmp .l
.n1:
    mov rdi, [rbx - 8]
    lea rsi, [s_insenv]
    mov ecx, 18
    repe cmpsb
    jne .l
    mov dword [tls_insecure], 1
    jmp .l
.e:
    pop rbx
    ret
