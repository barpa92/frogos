; =============================================================================
;  Girino - frame.inc (incluso da ui.asm): <iframe> come processo figlio
;
;  Il padre, impaginando un <iframe src="http...">, avvia "girino --frame URL REFERENTE L A" con:
;    fd 3 = socket (messaggi di 16 byte: tipo, a, b, c)
;    fd 4 = memoria condivisa: intestazione di FR_HDR byte (larghezza, altezza, contatore, fotogramma
;           pubblicato) e due fotogrammi
;  Il figlio e' un girino completo (documento, JavaScript, rete e video suoi) che disegna nella
;  memoria condivisa invece che su Wayland; il padre ne copia i pixel nel riquadro dell'iframe come
;  un'immagine che cambia, e gli inoltra mouse e tastiera. Il Referer del figlio e' la pagina del padre.
;  Le righe 0..TOOL_H del figlio sono la sua barra (non si vede); la pagina parte da TOOL_H.
; =============================================================================

FR_MAX      equ 4
FR_NODE     equ 0
FR_SHM      equ 8
FR_PID      equ 16
FR_SOCK     equ 20
FR_W        equ 24              ; dimensioni chieste dal padre (pagina, senza barra)
FR_H        equ 28
FR_USED     equ 32
FR_DEAD     equ 36
FR_SEENW    equ 40              ; ultime dimensioni viste nell'intestazione
FR_SEENH    equ 44
FR_SIZE     equ 48
FR_BUF      equ 1920 * 1232 * 4         ; un fotogramma (al massimo 1920x1200 + barra)
FR_HDR      equ 196608                  ; intestazione (vedi H_*)
FR_BYTES    equ FR_HDR + 2 * FR_BUF     ; intestazione + due fotogrammi: il figlio disegna in quello
                                        ; nascosto e poi lo pubblica (intestazione +12), niente strappi
; intestazione: 0 larghezza, 4 altezza, 8 contatore, 12 fotogramma pubblicato, poi (solo schede):
H_FLAGS     equ 16              ; HF_*: stato della scheda, scritto dal figlio
H_HISTN     equ 20              ; voci della cronologia indietro / avanti (la scheda le ritrova se rinasce)
H_FWDN      equ 24
H_ZOOM      equ 28              ; ingrandimento in %
H_TITLE     equ 64              ; titolo (256)
H_URL       equ 320             ; indirizzo attuale o in caricamento (2048)
H_REQ       equ 2368            ; indirizzo per una scheda nuova (2048)
H_TEXT      equ 8192            ; testo copiato dal figlio
H_PASTE     equ 36864           ; testo incollato dal padre
TEXT_MAX    equ 28000
H_HIST      equ 65536           ; cronologia indietro: HIST_MAX x URL_MAX
H_FWD       equ 131072          ; e avanti
HF_LOADING  equ 1
HF_SECURE   equ 2
HF_BACK     equ 4
HF_FWD      equ 8
HF_STAR     equ 16
FR_MAXW     equ 1920
FR_MAXH     equ 1200
FM_MOVE     equ 1               ; padre -> figlio: x, y
FM_BUTTON   equ 2               ; 1 premuto / 0 rilasciato
FM_KEY      equ 3               ; codice, 1 premuto / 0 rilasciato, modificatori
FM_SIZE     equ 4               ; larghezza, altezza
FM_WHEEL    equ 5               ; scatti della rotella (positivo = in basso)
FM_PASTE    equ 6               ; testo in H_PASTE, lunghezza
FM_LEAVE    equ 8               ; il puntatore e' uscito dalla pagina
FM_DUMP     equ 9               ; prove: stampa la lista di disegno
FM_FRAME    equ 1               ; figlio -> padre: fotogramma pronto (larghezza, altezza)
FM_STATE    equ 2               ; titolo, indirizzo o HF_* cambiati
FM_NEWTAB   equ 3               ; apri H_REQ in una scheda nuova (1 = in primo piano)
FM_COPY     equ 4               ; testo da copiare negli appunti: H_TEXT, lunghezza
FM_CLOSE    equ 5               ; la scheda chiede di chiudersi

section .bss
frames:     resb FR_MAX * FR_SIZE
fr_urls:    resb FR_MAX * URL_MAX
fr_msg:     resd 4
fr_in:      resb 256
fr_num:     resb 32 * 2
frame_mode: resb 1              ; 1 = questo processo e' un iframe (o una scheda)
tab_mode:   resb 1              ; 1 = questo processo e' una scheda
gui_on:     resb 1              ; 1 = finestra attiva (solo allora si avviano i figli)
fr_nfds:    resd 1
fr_back:    resd 1              ; figlio: fotogramma in cui si disegna (0/1)
fr_focus:   resq 1              ; iframe che riceve la tastiera (0 = la pagina)
fr_shm:     resq 1              ; figlio: la memoria condivisa

section .rodata
s_selfexe:  db "/proc/self/exe", 0
s_argv0:    db "girino", 0
s_oframe:   db "--frame", 0
a_src:      db "src", 0

section .text
global frame_get, frame_main, tab_main, frame_mode, gui_on

; frame_get: rdi = nodo <iframe>, esi = larghezza, edx = altezza del riquadro
; -> rax = pixel da mostrare (0 = niente, ancora), edx = loro larghezza, ecx = altezza
frame_get:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, URL_MAX
    mov rbx, rdi
    mov r13d, esi
    mov r14d, edx
    cmp byte [gui_on], 0
    je .none
    cmp r13d, FR_MAXW           ; dentro i limiti della memoria condivisa
    jbe .w1
    mov r13d, FR_MAXW
.w1:
    cmp r14d, FR_MAXH
    jbe .h1
    mov r14d, FR_MAXH
.h1:
    cmp r13d, 16
    jb .none
    cmp r14d, 16
    jb .none
    mov rdi, rbx
    lea rsi, [a_src]
    call get_attr
    test rax, rax
    jz .none
    mov rcx, rdx
    mov rdx, rax
    mov rdi, rsp
    lea rsi, [cur_url]
    call url_resolve
    mov eax, [rsp]
    or eax, 0x20202020
    cmp eax, 'http'
    jne .none
    ; c'e' gia'?
    lea r12, [frames]
    xor r15d, r15d
.find:
    cmp r15d, FR_MAX
    jae .new
    cmp dword [r12 + FR_USED], 0
    je .fn
    cmp [r12 + FR_NODE], rbx
    jne .fn
    imul edi, r15d, URL_MAX     ; stesso indirizzo? se no, si ricomincia
    lea rdi, [fr_urls + rdi]
    mov rsi, rsp
    call fr_streq
    test eax, eax
    jnz .have
    mov rdi, r12
    call fr_kill
    jmp .spawn
.fn:
    add r12, FR_SIZE
    inc r15d
    jmp .find
.new:
    lea r12, [frames]
    xor r15d, r15d
.free:
    cmp r15d, FR_MAX
    jae .none                   ; troppi iframe: gli altri restano vuoti
    cmp dword [r12 + FR_USED], 0
    je .spawn
    add r12, FR_SIZE
    inc r15d
    jmp .free
.spawn:
    imul edi, r15d, URL_MAX
    lea rdi, [fr_urls + rdi]
    mov rsi, rsp
    call copy_cstr
    mov [r12 + FR_NODE], rbx
    mov [r12 + FR_W], r13d
    mov [r12 + FR_H], r14d
    imul esi, r15d, URL_MAX
    lea rsi, [fr_urls + rsi]
    mov rdi, r12
    call fr_spawn
    jmp .show
.have:
    cmp [r12 + FR_W], r13d      ; il riquadro ha cambiato misura: lo si dice al figlio
    jne .resize
    cmp [r12 + FR_H], r14d
    je .show
.resize:
    mov [r12 + FR_W], r13d
    mov [r12 + FR_H], r14d
    mov rdi, r12
    mov esi, FM_SIZE
    mov edx, r13d
    mov ecx, r14d
    xor r8d, r8d
    call fr_send
.show:
    cmp dword [r12 + FR_USED], 0
    je .none
    mov rsi, [r12 + FR_SHM]
    mov edx, [rsi]              ; larghezza e altezza dell'ultimo fotogramma del figlio
    mov ecx, [rsi + 4]
    mov [r12 + FR_SEENW], edx
    mov [r12 + FR_SEENH], ecx
    test edx, edx
    jz .none
    sub ecx, TOOL_H
    jle .none
    call fr_front
    mov r8d, edx
    imul r8d, r8d, TOOL_H * 4
    add rax, r8
    jmp .out
.none:
    xor eax, eax
.out:
    add rsp, URL_MAX
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; fr_front: rsi = memoria condivisa -> rax = fotogramma pubblicato (inizio, barra compresa)
fr_front:
    mov eax, [rsi + 12]
    and eax, 1
    imul rax, rax, FR_BUF
    lea rax, [rsi + rax + FR_HDR]
    ret

; fr_streq: rdi, rsi stringhe C -> eax = 1 se uguali
fr_streq:
    mov al, [rdi]
    cmp al, [rsi]
    jne .no
    test al, al
    jz .yes
    inc rdi
    inc rsi
    jmp fr_streq
.yes:
    mov eax, 1
    ret
.no:
    xor eax, eax
    ret

; fr_spawn: rdi = posto, rsi = indirizzo -> avvia il figlio (FR_USED = 1 se riesce)
fr_spawn:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov dword [rbx + FR_USED], 0
    mov dword [rbx + FR_DEAD], 0
    mov qword [rbx + FR_SEENW], 0
    lea rdi, [s_argv0]          ; memoria condivisa
    mov esi, 1                  ; MFD_CLOEXEC
    SYS 319
    test eax, eax
    js .fail
    mov r13d, eax
    mov edi, eax
    mov esi, FR_BYTES
    SYS 77
    test eax, eax
    jnz .failm
    xor edi, edi
    mov esi, FR_BYTES
    mov edx, 3
    mov r10d, 1                 ; MAP_SHARED
    mov r8d, r13d
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    ja .failm
    mov [rbx + FR_SHM], rax
    sub rsp, 16                 ; socket
    mov edi, 1                  ; AF_UNIX
    mov esi, 0x80001            ; SOCK_STREAM | SOCK_CLOEXEC
    xor edx, edx
    mov r10, rsp
    SYS 53
    mov r14d, [rsp]             ; il nostro capo
    mov r15d, [rsp + 4]         ; quello del figlio
    add rsp, 16
    test eax, eax
    jnz .failu
    mov [rbx + FR_SOCK], r14d
    ; i numeri per la riga di comando
    lea rdi, [fr_num]
    mov eax, [rbx + FR_W]
    call fr_utoa
    lea rdi, [fr_num + 32]
    mov eax, [rbx + FR_H]
    call fr_utoa
    SYS 57                      ; fork
    test eax, eax
    js .failf
    jz .child
    mov [rbx + FR_PID], eax
    mov edi, r15d
    SYS 3
    mov edi, r13d
    SYS 3
    mov dword [rbx + FR_USED], 1
    jmp .out
.child:
    mov edi, r15d
    mov esi, 3
    SYS 33                      ; dup2: i duplicati non hanno CLOEXEC
    mov edi, r13d
    mov esi, 4
    SYS 33
    sub rsp, 64
    lea rax, [s_argv0]
    mov [rsp], rax
    lea rax, [s_oframe]
    mov [rsp + 8], rax
    mov [rsp + 16], r12
    lea rax, [cur_url]
    mov [rsp + 24], rax
    lea rax, [fr_num]
    mov [rsp + 32], rax
    lea rax, [fr_num + 32]
    mov [rsp + 40], rax
    mov qword [rsp + 48], 0
    lea rdi, [s_selfexe]
    mov rsi, rsp
    mov rdx, [envp]
    SYS 59
    mov edi, 127
    SYS 60
.failf:
    mov edi, r14d
    SYS 3
    mov edi, r15d
    SYS 3
    jmp .failu
.failu:
    mov rdi, [rbx + FR_SHM]
    mov esi, FR_BYTES
    SYS 11
.failm:
    mov edi, r13d
    SYS 3
.fail:
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; fr_utoa: eax = numero, rdi = destinazione (stringa C)
fr_utoa:
    mov ecx, 10
    xor r8d, r8d
.d:
    xor edx, edx
    div ecx
    add edx, '0'
    push rdx
    inc r8d
    test eax, eax
    jnz .d
.p:
    pop rax
    mov [rdi], al
    inc rdi
    dec r8d
    jnz .p
    mov byte [rdi], 0
    ret

; fr_kill: rdi = posto -> ferma il figlio e libera tutto
fr_kill:
    push rbx
    mov rbx, rdi
    cmp dword [rbx + FR_USED], 0
    je .r
    cmp [fr_focus], rbx
    jne .k
    mov qword [fr_focus], 0
.k:
    mov edi, [rbx + FR_PID]
    mov esi, 9
    SYS 62
    mov edi, [rbx + FR_PID]
    xor esi, esi
    xor edx, edx
    xor r10d, r10d
    SYS 61                      ; wait4: niente processi zombi
    cmp dword [rbx + FR_DEAD], 0
    jne .nc
    mov edi, [rbx + FR_SOCK]
    SYS 3
.nc:
    mov rdi, [rbx + FR_SHM]
    mov esi, FR_BYTES
    SYS 11
    mov dword [rbx + FR_USED], 0
.r:
    pop rbx
    ret

; frames_reset: pagina nuova -> via tutti gli iframe
frames_reset:
    push rbx
    lea rbx, [frames]
.l:
    mov rdi, rbx
    call fr_kill
    add rbx, FR_SIZE
    lea rax, [frames + FR_MAX * FR_SIZE]
    cmp rbx, rax
    jb .l
    mov qword [fr_focus], 0
    pop rbx
    ret

; fr_send: rdi = posto, esi = tipo, edx, ecx, r8d = dati (senza attendere: se il figlio e' indietro, si perde)
fr_send:
    cmp dword [rdi + FR_USED], 0
    je .r
    cmp dword [rdi + FR_DEAD], 0
    jne .r
    mov [fr_msg], esi
    mov [fr_msg + 4], edx
    mov [fr_msg + 8], ecx
    mov [fr_msg + 12], r8d
    mov edi, [rdi + FR_SOCK]
    lea rsi, [fr_msg]
    mov edx, 16
    mov r10d, 0x4040            ; MSG_DONTWAIT | MSG_NOSIGNAL
    xor r8d, r8d
    xor r9d, r9d
    SYS 44
.r:
    ret

; frames_pollfds: rdi = posto per le struct pollfd -> eax = quante (una per figlio vivo)
frames_pollfds:
    xor eax, eax
    lea rsi, [frames]
    xor ecx, ecx
.l:
    cmp dword [rsi + FR_USED], 0
    je .n
    cmp dword [rsi + FR_DEAD], 0
    jne .n
    mov edx, [rsi + FR_SOCK]
    mov [rdi + rax * 8], edx
    mov dword [rdi + rax * 8 + 4], 1
    inc eax
.n:
    add rsi, FR_SIZE
    inc ecx
    cmp ecx, FR_MAX
    jb .l
    ret

; frames_dispatch: rdi = le struct pollfd riempite da frames_pollfds (dopo poll)
frames_dispatch:
    push rbx
    push r12
    push r13
    mov r12, rdi
    lea rbx, [frames]
    xor r13d, r13d              ; indice nelle pollfd
.l:
    cmp dword [rbx + FR_USED], 0
    je .n
    cmp dword [rbx + FR_DEAD], 0
    jne .n
    movzx eax, word [r12 + r13 * 8 + 6]
    inc r13d
    test eax, eax
    jz .n
    mov edi, [rbx + FR_SOCK]
    lea rsi, [fr_in]
    mov edx, 256
    SYS 0
    test rax, rax
    jg .got
    mov dword [rbx + FR_DEAD], 1    ; il figlio e' uscito
    mov edi, [rbx + FR_SOCK]
    SYS 3
    mov edi, [rbx + FR_PID]
    xor esi, esi
    mov edx, 1                  ; WNOHANG
    xor r10d, r10d
    SYS 61
    jmp .n
.got:                           ; fotogrammi pronti: basta guardare l'intestazione
    mov rsi, [rbx + FR_SHM]
    call fr_front               ; il riquadro mostra l'ultimo pubblicato
    mov rdi, [rbx + FR_NODE]
    mov rcx, [items]
.it:
    test rcx, rcx
    jz .itd
    cmp [rcx + I_NODE], rdi
    jne .itn
    cmp dword [rcx + I_TYPE], IT_IMAGE
    jne .itn
    mov r8d, [rcx + I_COLOR]
    imul r8d, r8d, TOOL_H * 4
    add r8, rax
    mov [rcx + I_TEXT], r8
.itn:
    mov rcx, [rcx + I_NEXT]
    jmp .it
.itd:
    mov rsi, [rbx + FR_SHM]
    mov eax, [rsi]
    mov ecx, [rsi + 4]
    mov byte [dirty], 1
    cmp eax, [rbx + FR_SEENW]
    jne .relay
    cmp ecx, [rbx + FR_SEENH]
    je .n
.relay:
    mov byte [dom_dirty], 1     ; misure nuove: si reimpagina (e frame_get le rilegge)
.n:
    add rbx, FR_SIZE
    lea rax, [frames + FR_MAX * FR_SIZE]
    cmp rbx, rax
    jb .l
    pop r13
    pop r12
    pop rbx
    ret

; frame_hit: edi = x, esi = y nella finestra -> rax = posto dell'iframe sotto (0 = nessuno),
; edx = x, ecx = y nella finestra del figlio
frame_hit:
    push rbx
    push r12
    push r13
    push r14
    mov r12d, edi
    mov r13d, esi
    xor r14d, r14d              ; trovato (l'ultimo disegnato sta sopra)
    cmp r13d, TOOL_H
    jl .done
    mov rbx, [items]
.l:
    test rbx, rbx
    jz .done
    cmp dword [rbx + I_TYPE], IT_IMAGE
    jne .n
    mov rax, [rbx + I_NODE]
    test rax, rax
    jz .n
    cmp dword [rax + N_TAG], T_IFRAME
    jne .n
    mov eax, r12d
    sub eax, [rbx + I_X]
    js .n
    cmp eax, [rbx + I_W]
    jge .n
    mov eax, [rbx + I_Y]
    sub eax, [scroll]
    add eax, TOOL_H
    mov ecx, r13d
    sub ecx, eax
    js .n
    cmp ecx, [rbx + I_H]
    jge .n
    mov r14, rbx
.n:
    mov rbx, [rbx + I_NEXT]
    jmp .l
.done:
    xor eax, eax
    test r14, r14
    jz .out
    lea rsi, [frames]           ; il figlio di quel nodo
    xor ecx, ecx
.f:
    cmp dword [rsi + FR_USED], 0
    je .fn
    mov rax, [r14 + I_NODE]
    cmp [rsi + FR_NODE], rax
    je .fok
.fn:
    add rsi, FR_SIZE
    inc ecx
    cmp ecx, FR_MAX
    jb .f
    xor eax, eax
    jmp .out
.fok:
    mov eax, r12d               ; x nel figlio, riportata alla sua scala
    sub eax, [r14 + I_X]
    imul eax, [r14 + I_COLOR]
    xor edx, edx
    div dword [r14 + I_W]
    mov r8d, eax
    mov eax, [r14 + I_Y]
    sub eax, [scroll]
    add eax, TOOL_H
    mov ecx, r13d
    sub ecx, eax
    mov eax, ecx
    imul eax, [r14 + I_FLAGS]
    xor edx, edx
    div dword [r14 + I_H]
    lea ecx, [rax + TOOL_H]
    mov edx, r8d
    mov rax, rsi
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; frame_ptr: il mouse si e' mosso (ptr_x, ptr_y) -> eax = 1 se era sopra un iframe (gia' inoltrato)
frame_ptr:
    mov edi, [ptr_x]
    mov esi, [ptr_y]
    call frame_hit
    test rax, rax
    jz .no
    mov rdi, rax
    mov esi, FM_MOVE
    xor r8d, r8d
    call fr_send
    mov eax, 1
    ret
.no:
    xor eax, eax
    ret

; frame_click: pulsante premuto -> eax = 1 se e' andato a un iframe (che prende anche la tastiera)
frame_click:
    push rbx
    mov qword [fr_focus], 0
    mov edi, [ptr_x]
    mov esi, [ptr_y]
    call frame_hit
    test rax, rax
    jz .no
    mov rbx, rax
    mov [fr_focus], rax
    mov rdi, rax
    mov esi, FM_MOVE
    xor r8d, r8d
    call fr_send
    mov rdi, rbx
    mov esi, FM_BUTTON
    mov edx, 1
    xor ecx, ecx
    xor r8d, r8d
    call fr_send
    mov eax, 1
    pop rbx
    ret
.no:
    xor eax, eax
    pop rbx
    ret

; frame_release: pulsante rilasciato
frame_release:
    mov rdi, [fr_focus]
    test rdi, rdi
    jz .r
    mov esi, FM_BUTTON
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call fr_send
.r:
    ret

; frame_key: edi = codice, esi = 1 premuto / 0 rilasciato -> eax = 1 se va all'iframe col fuoco
frame_key:
    mov rax, [fr_focus]
    test rax, rax
    jz .no
    cmp byte [focus_addr], 0
    jne .no
    mov edx, edi
    mov ecx, esi
    mov r8d, [mods]
    mov rdi, rax
    mov esi, FM_KEY
    call fr_send
    mov eax, 1
    ret
.no:
    xor eax, eax
    ret

; ---------------------------------------------------------------------------
;  Lato figlio: girino --frame URL REFERENTE LARGHEZZA ALTEZZA
; ---------------------------------------------------------------------------
; frame_main: rdi = argv (dal primo argomento dopo --frame), rsi = ambiente
frame_main:
    mov [envp], rsi
    mov rbx, rdi
    mov byte [frame_mode], 1
    mov byte [running], 1
    mov byte [configured], 1
    mov dword [rep_rate], 25
    mov dword [rep_delay], 600
    mov rsi, [rbx + 16]
    call fr_atoi
    mov r12d, eax
    mov rsi, [rbx + 24]
    call fr_atoi
    mov r13d, eax
    call fr_setsize_raw
    xor edi, edi                ; la memoria condivisa (fd 4)
    mov esi, FR_BYTES
    mov edx, 3
    mov r10d, 1
    mov r8d, 4
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    jbe .m
    mov edi, 2
    SYS 60
.m:
    mov [fr_shm], rax
    add rax, FR_HDR + FR_BUF        ; si comincia a disegnare nel secondo (il primo e' "pubblicato")
    mov [pix], rax
    mov dword [fr_back], 1
    call load_keymap
    mov edi, 3                  ; rete in sottofondo (bg.asm)
    call bg_init
    mov rdi, [rbx + 8]          ; il Referer: la pagina che contiene l'iframe
    call set_referrer
    mov rdi, [rbx]
    mov esi, 2                  ; tiene il referente appena impostato
    call navigate
fr_loop:
    call redraw
    call wl_flush
    sub rsp, 16
    mov dword [rsp], 3
    mov dword [rsp + 4], 1
    call timers_delay
    call anim_delay
    mov edx, eax
    mov rdi, rsp
    mov esi, 1
    SYS 7
    movzx eax, word [rsp + 6]
    add rsp, 16
    test eax, eax
    jz .chk
    mov edi, 3
    lea rsi, [fr_in]
    mov edx, 16                 ; un messaggio alla volta (sono di 16 byte)
    SYS 0
    test rax, rax
    jle .exit                   ; il padre non c'e' piu'
    cmp rax, 16
    jne .chk
    call fr_child_msg
.chk:
    call scroll_step            ; scorrimento morbido
    call anim_tick              ; GIF animate
    call timers_run
    call after_js
    cmp byte [running], 0
    jne fr_loop
.exit:
    xor edi, edi
    SYS 231

; tab_main: rdi = argv (dopo --tab: URL LARGHEZZA ALTEZZA MODO), rsi = ambiente.
; Una scheda: come un iframe, ma la sua barra si vede (il padre mostra tutto il fotogramma sotto le
; linguette) e lo stato (titolo, indirizzo, caricamento) va nell'intestazione. MODO: 0 normale,
; 1 caricamento interrotto, 2 la scheda di prima si e' chiusa da sola. La cronologia sta nella memoria
; condivisa: una scheda che rinasce (1, 2) ritrova le pagine di prima.
tab_main:
    mov [envp], rsi
    mov rbx, rdi
    mov byte [frame_mode], 1
    mov byte [tab_mode], 1
    mov byte [gui_on], 1
    mov byte [running], 1
    mov byte [configured], 1
    mov dword [rep_rate], 25
    mov dword [rep_delay], 600
    mov rsi, [rbx + 8]
    call fr_atoi
    mov r12d, eax
    mov rsi, [rbx + 16]
    call fr_atoi
    mov r13d, eax
    call fr_setsize_raw
    xor edi, edi
    mov esi, FR_BYTES
    mov edx, 3
    mov r10d, 1
    mov r8d, 4
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    jbe .m
    mov edi, 2
    SYS 60
.m:
    mov [fr_shm], rax
    lea rcx, [rax + H_HIST]
    mov [hist_p], rcx
    lea rcx, [rax + H_FWD]
    mov [fwd_p], rcx
    mov ecx, [rax + H_HISTN]
    mov [hist_n], ecx
    mov ecx, [rax + H_FWDN]
    mov [fwd_n], ecx
    mov ecx, [rax + H_ZOOM]
    cmp ecx, 30                 ; 0 = scheda nuova: 100%
    jb .z
    mov [zoom], ecx
.z:
    add rax, FR_HDR + FR_BUF
    mov [pix], rax
    mov dword [fr_back], 1
    call load_keymap
    call prof_init
    mov edi, 6
    call bg_init
    mov rdi, [rbx]
    mov rsi, [rbx + 24]
    movzx esi, byte [rsi]
    sub esi, '0'
    jz .normal
    call tab_special
    jmp fr_loop
.normal:
    xor esi, esi
    call navigate
    cmp dword [cur_url], 'abou'   ; scheda nuova: si scrive subito l'indirizzo
    jne fr_loop
    cmp dword [cur_url + 6], 'home'
    jne fr_loop
    call focus_address
    jmp fr_loop

; tab_publish: scheda: titolo, indirizzo e stato nell'intestazione, poi avviso al padre
tab_publish:
    cmp byte [tab_mode], 0
    je .r
    push rbx
    mov rbx, [fr_shm]
    lea rdi, [rbx + H_TITLE]    ; il titolo senza " - Girino"
    lea rsi, [title_buf]
    mov ecx, 255
.t:
    mov al, [rsi]
    test al, al
    jz .te
    cmp byte [rsi + 9], 0       ; restano solo i 9 byte del suffisso
    jne .tc
    cmp dword [rsi], ' - G'
    je .te
.tc:
    mov [rdi], al
    inc rsi
    inc rdi
    dec ecx
    jnz .t
.te:
    mov byte [rdi], 0
    lea rdi, [rbx + H_URL]
    lea rsi, [cur_url]
    call copy_cstr
    call tab_flags
    pop rbx
    jmp tab_notify
.r:
    ret

; tab_flags: HF_* nell'intestazione (secondo cur_url, cronologia, segnalibri)
tab_flags:
    mov rdi, [fr_shm]
    mov eax, [rdi + H_FLAGS]
    and eax, HF_LOADING
    cmp dword [cur_url], 'http'
    jne .ns
    cmp byte [cur_url + 4], 's'
    jne .ns
    or eax, HF_SECURE
.ns:
    cmp dword [hist_n], 0
    je .nb
    or eax, HF_BACK
.nb:
    cmp dword [fwd_n], 0
    je .nf
    or eax, HF_FWD
.nf:
    cmp byte [starred], 0
    je .nst
    or eax, HF_STAR
.nst:
    mov [rdi + H_FLAGS], eax
    mov ecx, [hist_n]
    mov [rdi + H_HISTN], ecx
    mov ecx, [fwd_n]
    mov [rdi + H_FWDN], ecx
    mov ecx, [zoom]
    mov [rdi + H_ZOOM], ecx
    ret

; tab_notify: esi = tipo, edx = dato -> messaggio al padre (solo per le schede)
tab_notify:
    mov esi, FM_STATE
    xor edx, edx
tab_msg:
    cmp byte [tab_mode], 0
    je .r
    mov [fr_msg], esi
    mov [fr_msg + 4], edx
    mov qword [fr_msg + 8], 0
    mov edi, 3
    lea rsi, [fr_msg]
    mov edx, 16
    mov r10d, 0x4000            ; MSG_NOSIGNAL
    xor r8d, r8d
    xor r9d, r9d
    SYS 44
.r:
    ret

; tab_loading: edi = 1 inizia / 0 finisce il caricamento di cur_url (la scheda e' bloccata finche' dura)
tab_loading:
    cmp byte [tab_mode], 0
    je .r
    mov rax, [fr_shm]
    and dword [rax + H_FLAGS], ~HF_LOADING
    test edi, edi
    jz .r
    or dword [rax + H_FLAGS], HF_LOADING
    lea rdi, [rax + H_URL]
    lea rsi, [cur_url]
    call copy_cstr
    call addr_from_cur          ; la barra mostra gia' il nuovo indirizzo e il pulsante di stop
    mov byte [loading], 1
    mov byte [dirty], 1
    call redraw
    mov byte [loading], 0
    jmp tab_notify
.r:
    ret

; fr_child_msg: fr_in = messaggio dal padre
fr_child_msg:
    mov eax, [fr_in]
    cmp eax, FM_MOVE
    je .move
    cmp eax, FM_BUTTON
    je .button
    cmp eax, FM_KEY
    je .key
    cmp eax, FM_SIZE
    je .size
    cmp eax, FM_DUMP
    je .dump
    cmp eax, FM_WHEEL
    je .wheel
    cmp eax, FM_PASTE
    je .paste
    cmp eax, FM_LEAVE
    je .leave
    ret
.dump:                          ; prove: la lista di disegno sull'uscita (come --run)
    push rbx
    mov rbx, [items]
    call dump_items
    call out_flush
    pop rbx
    ret
.move:
    mov eax, [fr_in + 4]
    mov [ptr_x], eax
    mov eax, [fr_in + 8]
    mov [ptr_y], eax
    jmp pointer_moved
.button:
    mov eax, [fr_in + 8]        ; 0 sinistro, 1 centrale, 2 destro
    mov [btn], eax
    cmp dword [fr_in + 4], 0
    jne pointer_down
    jmp pointer_up
.wheel:
    mov edi, [fr_in + 4]
    jmp wheel
.paste:
    mov edi, [fr_in + 4]
    jmp paste_text
.leave:
    mov dword [ptr_y], -1
    jmp pointer_moved
.key:
    mov eax, [fr_in + 12]
    mov [mods], eax
    mov edi, [fr_in + 4]
    cmp dword [fr_in + 8], 0
    jne key_press
    jmp key_up
.size:
    mov r12d, [fr_in + 4]
    mov r13d, [fr_in + 8]
    call fr_setsize_raw
    call relayout
    mov byte [dirty], 1
    ret

; fr_setsize_raw: r12d = larghezza, r13d = altezza della pagina -> win_w, win_h (con la barra)
fr_setsize_raw:
    cmp r12d, 64
    jge .a
    mov r12d, 64
.a:
    cmp r12d, FR_MAXW
    jle .b
    mov r12d, FR_MAXW
.b:
    cmp r13d, 16
    jge .c
    mov r13d, 16
.c:
    cmp r13d, FR_MAXH
    jle .d
    mov r13d, FR_MAXH
.d:
    mov [win_w], r12d
    lea eax, [r13 + TOOL_H]
    mov [win_h], eax
    imul eax, r12d
    shl eax, 2
    mov [pix_size], eax
    ret

; fr_atoi: rsi = stringa C -> eax
fr_atoi:
    xor eax, eax
.l:
    movzx ecx, byte [rsi]
    sub ecx, '0'
    cmp ecx, 9
    ja .r
    imul eax, eax, 10
    add eax, ecx
    inc rsi
    jmp .l
.r:
    ret

; fr_present: figlio, dopo draw_all: pixel opachi, intestazione, avviso al padre
fr_present:
    mov rdi, [pix]
    mov ecx, [pix_size]
    shr ecx, 2
.o:
    or dword [rdi], 0xFF000000
    add rdi, 4
    dec ecx
    jnz .o
    mov rdi, [fr_shm]
    mov eax, [win_w]
    mov [rdi], eax
    mov eax, [win_h]
    mov [rdi + 4], eax
    mov eax, [fr_back]          ; pubblica quello appena disegnato e passa all'altro
    mov [rdi + 12], eax
    inc dword [rdi + 8]
    xor eax, 1
    mov [fr_back], eax
    imul rax, rax, FR_BUF
    lea rax, [rdi + rax + FR_HDR]
    mov [pix], rax
    mov dword [fr_msg], FM_FRAME
    mov eax, [win_w]
    mov [fr_msg + 4], eax
    mov eax, [win_h]
    mov [fr_msg + 8], eax
    mov dword [fr_msg + 12], 0
    mov edi, 3
    lea rsi, [fr_msg]
    mov edx, 16
    mov r10d, 0x4000            ; MSG_NOSIGNAL
    xor r8d, r8d
    xor r9d, r9d
    SYS 44
    ret
