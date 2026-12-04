; =============================================================================
;  Frog OS - wl.asm: il protocollo Wayland, parlato direttamente dal kernel
;  Un programma si collega al socket "wayland-0" (vedi unix.asm) e usa il
;  protocollo di sempre, con la libwayland-client di sempre; dall'altra parte
;  non c'e' un processo ma questo file. Una richiesta e' una chiamata di
;  sistema (sendmsg) eseguita subito: nessun cambio di contesto.
;  Interfacce: wl_display, wl_registry, wl_compositor, wl_shm, wl_shm_pool,
;  wl_buffer, wl_surface, wl_region, wl_callback, wl_seat, wl_pointer,
;  wl_keyboard, wl_output, xdg_wm_base, xdg_surface, xdg_toplevel,
;  zxdg_decoration_manager_v1.
;  I buffer non si copiano: la finestra legge i pixel dalle pagine del file
;  di memoria condivisa; il buffer torna al programma (release) quando ne
;  arriva un altro.
;  Tutto gira a interrupt disabilitati.
; =============================================================================
bits 64
%include "vfs.inc"
%include "net.inc"
%include "gui.inc"

extern kmalloc, kfree, ticks, sock_wake, inode_put, inode_new, file_new, file_put
extern shm_convert, gfx_enable, kfocus, kmods, klock, kbd_layout
extern win_create, win_destroy, win_damage, win_damage_rect, gui_start_move, ptr_reenter
extern gui_cursor_mode, gui_set_cursor, gui_start_resize, win_maximize, win_restore, pfocus
extern win_place_children, puts, put_dec, win_list_p, win_minimize

NOBJ        equ 4096            ; oggetti per programma (Firefox ne usa piu' di 512)
OUTSZ       equ 262144          ; eventi in attesa di essere letti (potenza di 2): un
                                ; programma fermo qualche secondo non va perso
INSZ        equ 8192            ; richieste arrivate a pezzi

; --- programma collegato ------------------------------------------------------
C_NEXT      equ 0
C_SOCK      equ 8
C_OBJS      equ 16
C_OUT       equ 24
C_OHEAD     equ 32
C_OLEN      equ 40
C_FLAGS     equ 48              ; dword
C_NFD       equ 52              ; dword: file da consegnare con recvmsg
C_FDS       equ 56              ; 4 qword
C_INBUF     equ 88
C_INLEN     equ 96
C_NIFD      equ 104             ; dword: file ricevuti con sendmsg, non ancora usati
C_IFDS      equ 112             ; 8 qword
C_PTRS      equ 176             ; NINPUT dword: id dei wl_pointer (0 = posto libero)
C_KBDS      equ 192             ; NINPUT dword: id delle wl_keyboard (GTK e Firefox ne
NINPUT      equ 4               ; chiedono una ciascuno: gli eventi vanno a tutte)
C_MAXID     equ 208             ; dword: id piu' alto mai usato
C_DDEV      equ 212             ; dword: id di wl_data_device (copia-incolla)
C_SOBJ      equ 216             ; NSOBJ oggetti creati dal compositore (id da 0xFF000000)
NSOBJ       equ 8
C_SIZEOF    equ C_SOBJ + NSOBJ * 16
SERVER_ID   equ 0xFF000000

CF_DEAD     equ 1               ; errore o chiusura: non riceve piu' niente
CF_CLEAN    equ 2               ; oggetti gia' liberati

; --- oggetto (16 byte) --------------------------------------------------------
O_TYPE      equ 0
O_VER       equ 4
O_DATA      equ 8

T_DISPLAY   equ 1
T_REGISTRY  equ 2
T_COMPOSITOR equ 3
T_SHM       equ 4
T_POOL      equ 5
T_BUFFER    equ 6
T_SURFACE   equ 7
T_INERT     equ 8               ; esiste, si distrugge con la richiesta 0, altro no
T_SEAT      equ 9
T_POINTER   equ 10
T_KEYBOARD  equ 11
T_OUTPUT    equ 12
T_WMBASE    equ 13
T_XDGSURF   equ 14
T_TOPLEVEL  equ 15
T_DECOMGR   equ 16
T_DECO      equ 17
T_SUBCOMP   equ 18
T_SUBSURF   equ 19
T_DDM       equ 20              ; wl_data_device_manager
T_DDEV      equ 21
T_DSOURCE   equ 22
T_OFFER     equ 23
T_POSITIONER equ 24
T_POPUP     equ 25
T_KDEMGR    equ 26              ; org_kde_kwin_server_decoration_manager (per GTK 3)
T_KDEDECO   equ 27
T_REGION    equ 28              ; wl_region: rettangolo che contiene tutto (x0, y0, x1, y1)
T_COUNT     equ 29

; --- xdg_positioner -----------------------------------------------------------
PZ_W        equ 0
PZ_H        equ 4
PZ_AX       equ 8
PZ_AY       equ 12
PZ_AW       equ 16
PZ_AH       equ 20
PZ_ANCHOR   equ 24
PZ_GRAV     equ 28
PZ_OX       equ 32
PZ_OY       equ 36
PZ_SIZEOF   equ 40

; --- wl_buffer ----------------------------------------------------------------
B_INODE     equ 0
B_OFF       equ 8
B_W         equ 16
B_H         equ 20
B_STRIDE    equ 24
B_SIZEOF    equ 32

; EVENT oggetto, codice, argomenti...: un evento intero per il programma rbx.
; Non tocca nessun registro.
%macro EVENT_BEGIN 2-*
    push rsi
    push rdx
    mov esi, %1
    mov edx, %2
    call ev_begin
    pop rdx
    pop rsi
  %rotate 2
  %rep %0 - 2
    push rax
    mov eax, %1
    call ev_u32
    pop rax
  %rotate 1
  %endrep
%endmacro
%macro EVENT 2-*
    EVENT_BEGIN %{1:-1}
    call ev_end
%endmacro

section .data
client_list: dq 0
cursor_surf: dq 0               ; la superficie che fa da cursore
sel_client: dq 0                ; chi possiede cio' che e' stato copiato
sel_source: dd 0
sel_gen:    dd 0
sel_n:      dd 0
serial:     dd 0
cb_pending: dd 0
input_only: dd 0                ; se non 0: gli eventi di input vanno solo a quest'id

section .rodata
; U+00C0..U+00FF senza accenti (per i titoli delle finestre)
title_lat1: db "AAAAAAACEEEEIIII", "DNOOOOOxOUUUUYTs", "aaaaaaaceeeeiiii", "dnooooo/ouuuuyty"
align 8
handlers:   dq wl_bad, h_display, h_registry, h_compositor, h_shm, h_pool, h_simple
            dq h_surface, h_simple, h_seat, h_pointer, h_simple, h_simple, h_wmbase
            dq h_xdgsurf, h_toplevel, h_decomgr, h_deco
            dq h_subcomp, h_subsurf, h_ddm, h_ddev, h_dsource, h_offer, h_positioner
            dq h_popup, h_kdemgr, h_kdedeco, h_region
; cio' che il registro annuncia: nome, tipo, versione massima
globals:    dq g_comp
            dd T_COMPOSITOR, 4
            dq g_shm
            dd T_SHM, 1
            dq g_wm
            dd T_WMBASE, 2
            dq g_seat
            dd T_SEAT, 5
            dq g_out
            dd T_OUTPUT, 2
            dq g_deco
            dd T_DECOMGR, 1
            dq g_sub
            dd T_SUBCOMP, 1
            dq g_ddm
            dd T_DDM, 3
            dq g_kde
            dd T_KDEMGR, 1
NGLOBALS    equ ($ - globals) / 16
            dq 0
g_comp:     db "wl_compositor", 0
g_shm:      db "wl_shm", 0
g_wm:       db "xdg_wm_base", 0
g_seat:     db "wl_seat", 0
g_out:      db "wl_output", 0
g_deco:     db "zxdg_decoration_manager_v1", 0
g_sub:      db "wl_subcompositor", 0
g_ddm:      db "wl_data_device_manager", 0
g_kde:      db "org_kde_kwin_server_decoration_manager", 0
; ancora e gravita' di xdg_positioner: 0 centro, 1 sinistra/alto, 2 destra/basso
pz_horiz:   db 0, 0, 0, 1, 2, 1, 1, 2, 2
pz_vert:    db 0, 1, 2, 0, 0, 1, 2, 1, 2
s_seat0:    db "seat0", 0
s_make:     db "Frog", 0
s_model:    db "schermo", 0
e_request:  db "richiesta non valida", 0
m_err:      db "wayland: errore sull'oggetto ", 0
m_sep:      db ": ", 0
m_nl:       db 10, 0
m_full:     db "wayland: il programma non legge gli eventi da troppo: chiuso", 10, 0
e_object:   db "oggetto inesistente", 0
e_memory:   db "memoria esaurita", 0
e_fd:       db "il file non e' memoria condivisa (serve memfd o un file in RAM)", 0
e_buffer:   db "buffer fuori dal pool o di formato non previsto", 0
keymap_us:  incbin "src/keymap_us.xkb"
            db 0
KEYMAP_US_LEN equ $ - keymap_us
keymap_it:  incbin "src/keymap_it.xkb"
            db 0
KEYMAP_IT_LEN equ $ - keymap_it

section .bss
wl_rsp:     resq 1
evp:        resq 1
evbuf:      resb 4096 + 64
sel_mimes:  resb 8 * 64         ; i formati offerti da chi ha copiato

section .text
global wl_connect, wl_disconnect, wl_input, wl_out_pop, wl_poll, wl_take_fd, wl_put_fd
global wl_ptr_enter, wl_ptr_leave, wl_ptr_motion, wl_ptr_button, wl_ptr_axis
global wl_kbd_enter, wl_kbd_leave, wl_kbd_key, wl_kbd_mods, wl_close, wl_frame_tick
global wl_configure, wl_popup_done, wl_toggle_max, wl_tile_toggle, wl_retile, tile_on
global wl_tile_new

; ============================================================================
;  Eventi verso il programma (rbx)
; ============================================================================
ev_begin:                       ; esi = oggetto, edx = codice
    mov [evbuf], esi
    mov [evbuf + 4], edx
    mov qword [evp], evbuf + 8
    ret

ev_u32:                         ; eax
    push rdi
    mov rdi, [evp]
    stosd
    mov [evp], rdi
    pop rdi
    ret

ev_str:                         ; rsi = stringa terminata da 0
    push rax
    push rcx
    push rdi
    push rsi
    mov rdi, [evp]
    lea rcx, [rdi + 4]
.l:
    lodsb
    mov [rcx], al
    inc rcx
    test al, al
    jnz .l
    mov rax, rcx
    sub rax, rdi
    sub rax, 4
    mov [rdi], eax              ; lunghezza, zero finale compreso
.pad:
    test cl, 3
    jz .done
    mov byte [rcx], 0
    inc rcx
    jmp .pad
.done:
    mov [evp], rcx
    pop rsi
    pop rdi
    pop rcx
    pop rax
    ret

ev_end:
    push rax
    push rcx
    push rdx
    push rsi
    push rdi
    test dword [rbx + C_FLAGS], CF_DEAD
    jnz .out
    mov rdx, [evp]
    sub rdx, evbuf
    mov [evbuf + 6], dx         ; la dimensione sta nei 16 bit alti
    mov rax, OUTSZ
    sub rax, [rbx + C_OLEN]
    cmp rdx, rax
    ja .full
    mov rdi, [rbx + C_OHEAD]
    add rdi, [rbx + C_OLEN]
    and edi, OUTSZ - 1
    add [rbx + C_OLEN], rdx
    mov rsi, evbuf
    mov ecx, OUTSZ
    sub ecx, edi                ; fino alla fine dell'anello
    cmp rcx, rdx
    jbe .wrap
    mov rcx, rdx
.wrap:
    sub rdx, rcx
    add rdi, [rbx + C_OUT]
    rep movsb
    mov rcx, rdx
    mov rdi, [rbx + C_OUT]
    rep movsb
    jmp .out
.full:                          ; non legge da troppo: lo si considera morto
    or dword [rbx + C_FLAGS], CF_DEAD
    mov rsi, m_full
    call puts
.out:
    pop rdi
    pop rsi
    pop rdx
    pop rcx
    pop rax
    ret

next_serial:
    mov eax, [serial]
    inc eax
    mov [serial], eax
    ret

now_ms:
    mov rax, [ticks]
    imul eax, eax, 10
    ret

; wl_error: esi = oggetto, edx = codice, rcx = testo -> wl_display.error, e
; il programma e' fuori
wl_error:
    push rsi                    ; anche sulla console: si capisce perche'
    push rdx                    ; una finestra sparisce
    push rcx
    mov rsi, m_err
    call puts
    mov edi, [rsp + 16]
    call put_dec
    mov rsi, m_sep
    call puts
    mov rsi, [rsp]
    call puts
    mov rsi, m_nl
    call puts
    pop rcx
    pop rdx
    pop rsi
    EVENT_BEGIN 1, 0, esi, edx
    mov rsi, rcx
    call ev_str
    call ev_end
    or dword [rbx + C_FLAGS], CF_DEAD
    ret

; ============================================================================
;  Oggetti
; ============================================================================
; obj_new: esi = id, edx = tipo, rcx = dato -> rax = voce (id non valido: errore)
obj_new:
    test esi, esi
    jz wl_bad
    cmp esi, NOBJ
    jae wl_bad
    mov eax, esi
    shl eax, 4
    add rax, [rbx + C_OBJS]
    cmp dword [rax + O_TYPE], 0
    jne wl_bad
    mov [rax + O_TYPE], edx
    mov dword [rax + O_VER], 1
    mov [rax + O_DATA], rcx
    cmp esi, [rbx + C_MAXID]
    jbe .ret
    mov [rbx + C_MAXID], esi
.ret:
    ret

; obj_get: esi = id, edx = tipo atteso -> rax = voce
obj_get:
    cmp esi, NOBJ
    jae wl_bad
    mov eax, esi
    shl eax, 4
    add rax, [rbx + C_OBJS]
    cmp [rax + O_TYPE], edx
    jne wl_bad
    ret

; obj_del: esi = id -> liberato, e il programma lo sa (delete_id)
obj_del:
    push r12
    mov r12d, esi
    cmp esi, SERVER_ID          ; gli id del compositore non si annunciano liberi
    jae .server
    mov eax, esi
    shl eax, 4
    add rax, [rbx + C_OBJS]
    call obj_cleanup
    EVENT 1, 1, r12d
    pop r12
    ret
.server:
    sub esi, SERVER_ID
    shl esi, 4
    lea rax, [rbx + C_SOBJ + rsi]
    mov dword [rax + O_TYPE], 0
    pop r12
    ret

; obj_cleanup: rax = voce, esi = id -> cio' che l'oggetto possedeva torna libero
obj_cleanup:
    push r12
    push r13
    push r14
    mov r12, rax
    mov r13d, esi
    mov eax, [r12 + O_TYPE]
    mov r14, [r12 + O_DATA]
    mov dword [r12 + O_TYPE], 0
    mov qword [r12 + O_DATA], 0
    cmp eax, T_POOL
    je .pool
    cmp eax, T_BUFFER
    je .buffer
    cmp eax, T_SURFACE
    je .surface
    cmp eax, T_TOPLEVEL
    je .toplevel
    cmp eax, T_XDGSURF
    je .xdg
    cmp eax, T_POINTER
    je .pointer
    cmp eax, T_KEYBOARD
    je .keyboard
    cmp eax, T_POPUP
    je .child
    cmp eax, T_SUBSURF
    je .child
    cmp eax, T_POSITIONER
    je .free
    cmp eax, T_REGION
    je .free
    cmp eax, T_DSOURCE
    je .source
    cmp eax, T_DDEV
    je .ddev
    jmp .out
.free:
    test r14, r14
    jz .out
    mov rdi, r14
    call kfree
    jmp .out
.source:
    cmp [sel_client], rbx       ; era la selezione: non c'e' piu' niente da incollare
    jne .free
    cmp [sel_source], r13d
    jne .free
    mov qword [sel_client], 0
    inc dword [sel_gen]
    jmp .free
.ddev:
    cmp [rbx + C_DDEV], r13d
    jne .out
    mov dword [rbx + C_DDEV], 0
    jmp .out
.child:                         ; popup o sottosuperficie: la superficie resta, senza ruolo
    test r14, r14
    jz .out
    mov dword [r14 + SU_ROLE], SR_NONE
    mov dword [r14 + SU_POPUP], 0
    and dword [r14 + SU_FLAGS], ~(SUF_CONFIG | SUF_GRAB)
    mov rdi, [r14 + SU_WIN]
    test rdi, rdi
    jz .out
    mov qword [r14 + SU_WIN], 0
    call win_destroy
    jmp .out
.pool:
    mov rdi, r14
    call inode_unref
    jmp .out
.buffer:
    test r14, r14
    jz .out
    mov rdi, [r14 + B_INODE]
    call inode_unref
    mov rdi, r14
    call kfree
    mov rcx, [rbx + C_OBJS]     ; nessuna superficie deve piu' nominarlo
    mov edx, [rbx + C_MAXID]
.bs:
    add rcx, 16
    dec edx
    js .out
    cmp dword [rcx + O_TYPE], T_SURFACE
    jne .bs
    mov rax, [rcx + O_DATA]
    cmp [rax + SU_CUR], r13d
    jne .b1
    mov dword [rax + SU_CUR], 0
.b1:
    cmp [rax + SU_PEND], r13d
    jne .bs
    mov dword [rax + SU_PEND], 0
    mov dword [rax + SU_PATTACH], 0
    jmp .bs
.surface:
    test r14, r14
    jz .out
    mov rdi, [r14 + SU_WIN]
    test rdi, rdi
    jz .s1
    call win_destroy
.s1:
    cmp [cursor_surf], r14
    jne .s0
    mov qword [cursor_surf], 0
.s0:
    mov rcx, [rbx + C_OBJS]     ; chi la nominava (xdg_surface, popup, figlie...) resta orfano
    mov edx, [rbx + C_MAXID]
.ss:
    add rcx, 16
    dec edx
    js .s2
    cmp dword [rcx + O_TYPE], T_SURFACE
    jne .s4
    mov rax, [rcx + O_DATA]
    cmp [rax + SU_TPARENT], r14
    jne .s5
    mov qword [rax + SU_TPARENT], 0
.s5:
    cmp [rax + SU_PARENT], r14
    jne .ss
    mov qword [rax + SU_PARENT], 0
    jmp .ss
.s4:
    cmp [rcx + O_DATA], r14
    jne .ss
    mov qword [rcx + O_DATA], 0
    jmp .ss
.s2:
    mov rdi, r14
    call kfree
    jmp .out
.toplevel:
    test r14, r14
    jz .out
    mov dword [r14 + SU_ROLE], SR_NONE
    mov dword [r14 + SU_TOP], 0
    and dword [r14 + SU_FLAGS], ~SUF_CONFIG
    mov rdi, [r14 + SU_WIN]
    test rdi, rdi
    jz .out
    mov qword [r14 + SU_WIN], 0
    call win_destroy
    jmp .out
.xdg:
    test r14, r14
    jz .out
    mov dword [r14 + SU_XDG], 0
    jmp .out
.pointer:
    lea rax, [rbx + C_PTRS]
    jmp .unlist
.keyboard:
    lea rax, [rbx + C_KBDS]
.unlist:
    xor ecx, ecx
.ul:
    cmp [rax + rcx*4], r13d
    jne .un
    mov dword [rax + rcx*4], 0
.un:
    inc ecx
    cmp ecx, NINPUT
    jb .ul
.out:
    pop r14
    pop r13
    pop r12
    ret

inode_unref:
    test rdi, rdi
    jz .ret
    dec qword [rdi + I_REFS]
    jmp inode_put
.ret:
    ret

; client_cleanup: rbx = programma -> via finestre, buffer, file in sospeso
client_cleanup:
    test dword [rbx + C_FLAGS], CF_CLEAN
    jnz .ret
    or dword [rbx + C_FLAGS], CF_DEAD | CF_CLEAN
    cmp [sel_client], rbx
    jne .nosel
    mov qword [sel_client], 0
    inc dword [sel_gen]
.nosel:
    push r12
    mov r12d, 1
.l:
    cmp r12d, [rbx + C_MAXID]
    ja .fds
    mov eax, r12d
    shl eax, 4
    add rax, [rbx + C_OBJS]
    cmp dword [rax + O_TYPE], 0
    je .n
    mov esi, r12d
    call obj_cleanup
.n:
    inc r12d
    jmp .l
.fds:
    mov r12d, [rbx + C_NIFD]
    mov dword [rbx + C_NIFD], 0
.f:
    dec r12d
    js .done
    mov rdi, [rbx + C_IFDS + r12*8]
    call file_put
    jmp .f
.done:
    pop r12
.ret:
    ret

; ============================================================================
;  Collegamento e scollegamento
; ============================================================================
; wl_connect: rdi = socket -> rax = programma, o -errno
wl_connect:
    push rbx
    push r12
    mov r12, rdi
    call gfx_enable
    test eax, eax
    jz .refused
    mov edi, C_SIZEOF
    call kmalloc
    test rax, rax
    jz .nomem
    mov rbx, rax
    mov rdi, rax
    xor eax, eax
    mov ecx, C_SIZEOF / 8
    rep stosq
    mov edi, NOBJ * 16
    call kmalloc
    mov [rbx + C_OBJS], rax
    mov edi, OUTSZ
    call kmalloc
    mov [rbx + C_OUT], rax
    mov edi, INSZ
    call kmalloc
    mov [rbx + C_INBUF], rax
    test rax, rax
    jz .free
    cmp qword [rbx + C_OUT], 0
    je .free
    mov rdi, [rbx + C_OBJS]
    test rdi, rdi
    jz .free
    xor eax, eax
    mov ecx, NOBJ * 2
    rep stosq
    mov rax, [rbx + C_OBJS]
    mov dword [rax + 16 + O_TYPE], T_DISPLAY    ; l'oggetto 1 c'e' sempre
    mov dword [rbx + C_MAXID], 1
    mov [rbx + C_SOCK], r12
    pushfq
    cli
    mov rax, [client_list]
    mov [rbx + C_NEXT], rax
    mov [client_list], rbx
    popfq
    mov rax, rbx
    jmp .out
.free:
    call client_free
.nomem:
    mov rax, -ENOMEM
    jmp .out
.refused:
    mov rax, -ECONNREFUSED
.out:
    pop r12
    pop rbx
    ret

client_free:                    ; rbx
    mov rdi, [rbx + C_OBJS]
    test rdi, rdi
    jz .a
    call kfree
.a:
    mov rdi, [rbx + C_OUT]
    test rdi, rdi
    jz .b
    call kfree
.b:
    mov rdi, [rbx + C_INBUF]
    test rdi, rdi
    jz .c
    call kfree
.c:
    mov rdi, rbx
    jmp kfree

; wl_disconnect: rdi = programma (il suo socket si e' chiuso)
wl_disconnect:
    push rbx
    push r12
    mov rbx, rdi
    pushfq
    cli
    call client_cleanup
    mov r12d, [rbx + C_NFD]     ; file mai ritirati
.f:
    dec r12d
    js .unlink
    mov rdi, [rbx + C_FDS + r12*8]
    call file_put
    jmp .f
.unlink:
    mov rax, client_list        ; C_NEXT sta all'offset 0
.l:
    mov rcx, [rax]
    test rcx, rcx
    jz .gone
    cmp rcx, rbx
    je .cut
    mov rax, rcx
    jmp .l
.cut:
    mov rcx, [rbx + C_NEXT]
    mov [rax], rcx
.gone:
    call client_free
    popfq
    pop r12
    pop rbx
    ret

; wl_put_fd: rdi = programma, rsi = file arrivato con sendmsg (riferimento
; gia' preso) -> in coda per la richiesta che lo usera'
wl_put_fd:
    mov eax, [rdi + C_NIFD]
    cmp eax, 8
    jae .drop
    mov [rdi + C_IFDS + rax*8], rsi
    inc dword [rdi + C_NIFD]
    ret
.drop:
    mov rdi, rsi
    jmp file_put

; wl_take_fd: rdi = programma -> rax = prossimo file da consegnare (0 = nessuno)
wl_take_fd:
    xor eax, eax
    cmp dword [rdi + C_NFD], 0
    je .ret
    mov rax, [rdi + C_FDS]
    mov rcx, [rdi + C_FDS + 8]
    mov [rdi + C_FDS], rcx
    mov rcx, [rdi + C_FDS + 16]
    mov [rdi + C_FDS + 8], rcx
    mov rcx, [rdi + C_FDS + 24]
    mov [rdi + C_FDS + 16], rcx
    dec dword [rdi + C_NFD]
.ret:
    ret

; wl_poll: rdi = programma -> eax = 1 dati da leggere, 2 = finito (bit)
wl_poll:
    xor eax, eax
    cmp qword [rdi + C_OLEN], 0
    je .n
    or eax, 1
.n:
    test dword [rdi + C_FLAGS], CF_DEAD
    jz .ret
    or eax, 2
.ret:
    ret

; wl_out_pop: rdi = programma, rsi = destinazione (kernel), rdx = massimo
; -> rax = byte tolti dalla coda degli eventi
wl_out_pop:
    push rbx
    mov rbx, rdi
    mov rdi, rsi
    mov rax, [rbx + C_OLEN]
    cmp rdx, rax
    jbe .n
    mov rdx, rax
.n:
    mov rax, rdx
    mov rsi, [rbx + C_OHEAD]
    mov ecx, OUTSZ
    sub rcx, rsi
    cmp rcx, rdx
    jbe .w
    mov rcx, rdx
.w:
    sub rdx, rcx
    add rsi, [rbx + C_OUT]
    rep movsb
    mov rcx, rdx
    mov rsi, [rbx + C_OUT]
    rep movsb
    sub [rbx + C_OLEN], rax
    mov rcx, [rbx + C_OHEAD]
    add rcx, rax
    and ecx, OUTSZ - 1
    mov [rbx + C_OHEAD], rcx
    pop rbx
    ret

; ============================================================================
;  Richieste dal programma
; ============================================================================
; wl_input: rdi = programma, rsi = byte arrivati (kernel), rdx = quanti
wl_input:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    test dword [rbx + C_FLAGS], CF_DEAD
    jnz .end0
    mov rax, [rbx + C_INLEN]
    lea rcx, [rax + rdx]
    cmp rcx, INSZ
    ja .over
    mov rdi, [rbx + C_INBUF]
    add rdi, rax
    mov rcx, rdx
    rep movsb
    add [rbx + C_INLEN], rdx
    xor ebp, ebp
.msg:
    test dword [rbx + C_FLAGS], CF_DEAD
    jnz .end
    mov rax, [rbx + C_INLEN]
    sub rax, rbp
    cmp rax, 8
    jb .end
    mov r14, [rbx + C_INBUF]
    add r14, rbp
    movzx ecx, word [r14 + 6]
    mov r12d, [r14]
    movzx r13d, word [r14 + 4]
    cmp ecx, 8
    jb .badsize
    test cl, 3
    jnz .badsize
    cmp rcx, rax
    ja .end                     ; il resto arrivera'
    lea r15, [r14 + rcx]
    add r14, 8
    add rbp, rcx
    push rbp
    mov [wl_rsp], rsp
    cmp r12d, SERVER_ID
    jb .mine
    mov eax, r12d
    sub eax, SERVER_ID
    cmp eax, NSOBJ
    jae .badobj
    shl eax, 4
    lea rax, [rbx + C_SOBJ + rax]
    jmp .have
.mine:
    cmp r12d, NOBJ
    jae .badobj
    mov eax, r12d
    shl eax, 4
    add rax, [rbx + C_OBJS]
.have:
    mov ecx, [rax + O_TYPE]
    test ecx, ecx
    jz .badobj
    mov rdi, rax
    call [handlers + rcx*8]
.next:
    pop rbp
    jmp .msg
.badobj:
    mov esi, r12d
    xor edx, edx
    mov rcx, e_object
    call wl_error
    jmp .next
.badsize:
    mov esi, r12d
    mov edx, 1
    mov rcx, e_request
    call wl_error
    jmp .end
.over:
    mov esi, 1
    mov edx, 2
    mov rcx, e_memory
    call wl_error
    jmp .end0
.end:
    mov rcx, [rbx + C_INLEN]    ; cio' che resta torna in testa
    sub rcx, rbp
    mov [rbx + C_INLEN], rcx
    mov rdi, [rbx + C_INBUF]
    lea rsi, [rdi + rbp]
    rep movsb
.end0:
    test dword [rbx + C_FLAGS], CF_DEAD
    jz .wake
    call client_cleanup
.wake:
    mov rdi, [rbx + C_SOCK]
    call sock_wake
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; wl_bad: richiesta sbagliata, da qualunque profondita' di chiamata
wl_bad:
    mov rsp, [wl_rsp]
    mov esi, r12d
    mov edx, 1
    mov rcx, e_request
    call wl_error
    jmp wl_input.next

arg_u32:                        ; -> eax
    lea rax, [r14 + 4]
    cmp rax, r15
    ja wl_bad
    mov eax, [r14]
    add r14, 4
    ret

arg_str:                        ; -> rsi = stringa (0 = assente), ecx = lunghezza
    call arg_u32
    mov ecx, eax
    xor esi, esi
    test ecx, ecx
    jz .ret
    cmp ecx, 4096
    ja wl_bad
    lea eax, [rcx + 3]
    and eax, ~3
    add rax, r14
    cmp rax, r15
    ja wl_bad
    mov rsi, r14
    mov r14, rax
    cmp byte [rsi + rcx - 1], 0
    jne wl_bad
.ret:
    ret

; --- gestori: rdi = voce dell'oggetto, r12d = id, r13d = richiesta ------------
h_simple:
    test r13d, r13d
    jnz .ret
    mov esi, r12d
    jmp obj_del
.ret:
    ret

h_display:
    cmp r13d, 1
    je .registry
    ja wl_bad
    call arg_u32                ; sync: la risposta arriva dopo tutto il resto
    mov ebp, eax
    call next_serial
    EVENT ebp, 0, eax
    EVENT 1, 1, ebp
    ret
.registry:
    call arg_u32
    mov ebp, eax
    mov esi, eax
    mov edx, T_REGISTRY
    xor ecx, ecx
    call obj_new
    xor r13d, r13d
.g:
    mov eax, r13d
    shl eax, 4
    mov rsi, [globals + rax]
    test rsi, rsi
    jz .ret
    lea ecx, [r13 + 1]
    EVENT_BEGIN ebp, 0, ecx
    call ev_str
    mov eax, r13d
    shl eax, 4
    mov eax, [globals + rax + 12]
    call ev_u32
    call ev_end
    inc r13d
    jmp .g
.ret:
    ret

h_registry:
    test r13d, r13d
    jnz wl_bad
    call arg_u32                ; bind(nome, interfaccia, versione, id)
    mov ebp, eax
    call arg_str
    call arg_u32
    mov r13d, eax
    call arg_u32
    mov r12d, eax
    dec ebp
    cmp ebp, NGLOBALS
    jae wl_bad
    shl ebp, 4
    lea rbp, [globals + rbp]
    test r13d, r13d
    jz wl_bad
    cmp r13d, [rbp + 12]
    ja wl_bad
    mov esi, r12d
    mov edx, [rbp + 8]
    xor ecx, ecx
    call obj_new
    mov [rax + O_VER], r13d
    mov eax, [rbp + 8]
    cmp eax, T_SHM
    je .shm
    cmp eax, T_SEAT
    je .seat
    cmp eax, T_OUTPUT
    je .output
    cmp eax, T_KDEMGR
    jne .bret
    EVENT r12d, 0, 2            ; "di solito la cornice la disegno io"
.bret:
    ret
.shm:
    EVENT r12d, 0, 0            ; ARGB8888
    EVENT r12d, 0, 1            ; XRGB8888
    ret
.seat:
    EVENT r12d, 0, 3            ; puntatore e tastiera
    cmp r13d, 2
    jb .ret
    EVENT_BEGIN r12d, 1
    mov rsi, s_seat0
    call ev_str
    call ev_end
.ret:
    ret
.output:
    EVENT_BEGIN r12d, 0, 0, 0, 270, 203, 0
    mov rsi, s_make
    call ev_str
    mov rsi, s_model
    call ev_str
    xor eax, eax
    call ev_u32
    call ev_end
    EVENT r12d, 1, 3, SCR_W, SCR_H, 50000
    cmp r13d, 2
    jb .ret
    EVENT r12d, 3, 1
    EVENT r12d, 2
    ret

h_compositor:
    cmp r13d, 1
    je .region
    ja wl_bad
    call arg_u32                ; create_surface
    mov ebp, eax
    mov esi, eax
    mov edx, T_SURFACE
    xor ecx, ecx
    call obj_new
    mov r13, rax
    mov dword [r13 + O_TYPE], T_INERT   ; finche' la struttura non c'e'
    mov edi, SU_SIZEOF
    call kmalloc
    test rax, rax
    jz .nomem
    mov rdi, rax
    mov rdx, rax
    xor eax, eax
    mov ecx, SU_SIZEOF / 8
    rep stosq
    mov [rdx + SU_ID], ebp
    mov [r13 + O_DATA], rdx
    mov dword [r13 + O_TYPE], T_SURFACE
    ret
.nomem:
    mov esi, r12d
    mov edx, 2
    mov rcx, e_memory
    jmp wl_error
.region:
    call arg_u32
    mov ebp, eax
    mov esi, eax
    mov edx, T_INERT
    xor ecx, ecx
    call obj_new
    mov r13, rax
    mov edi, 16
    call kmalloc
    test rax, rax
    jz .nomem
    xor edx, edx
    mov [rax], rdx              ; vuota
    mov [rax + 8], rdx
    mov [r13 + O_DATA], rax
    mov dword [r13 + O_TYPE], T_REGION
    ret

; wl_region: si tiene il rettangolo che contiene le aggiunte. Togliere conta
; solo se copre tutto (allora resta vuota): per decidere dove va un clic basta.
h_region:
    mov rbp, [rdi + O_DATA]
    test r13d, r13d
    jnz .op
    mov esi, r12d
    jmp obj_del
.op:
    cmp r13d, 2
    ja wl_bad
    call arg_u32
    mov r8d, eax                ; x
    call arg_u32
    mov r9d, eax                ; y
    call arg_u32
    mov r10d, eax
    add r10d, r8d               ; x1
    call arg_u32
    mov r11d, eax
    add r11d, r9d               ; y1
    cmp r10d, r8d
    jle .ret
    cmp r11d, r9d
    jle .ret
    cmp r13d, 2
    je .sub
    mov eax, [rbp + 8]          ; vuota: prende il rettangolo
    cmp eax, [rbp]
    jle .set
    mov eax, [rbp + 12]
    cmp eax, [rbp + 4]
    jle .set
    cmp r8d, [rbp]
    jge .a1
    mov [rbp], r8d
.a1:
    cmp r9d, [rbp + 4]
    jge .a2
    mov [rbp + 4], r9d
.a2:
    cmp r10d, [rbp + 8]
    jle .a3
    mov [rbp + 8], r10d
.a3:
    cmp r11d, [rbp + 12]
    jle .ret
    mov [rbp + 12], r11d
.ret:
    ret
.set:
    mov [rbp], r8d
    mov [rbp + 4], r9d
    mov [rbp + 8], r10d
    mov [rbp + 12], r11d
    ret
.sub:
    cmp r8d, [rbp]
    jg .ret
    cmp r9d, [rbp + 4]
    jg .ret
    cmp r10d, [rbp + 8]
    jl .ret
    cmp r11d, [rbp + 12]
    jl .ret
    xor eax, eax
    mov [rbp], rax
    mov [rbp + 8], rax
    ret

h_shm:
    test r13d, r13d
    jnz wl_bad
    call arg_u32                ; create_pool(id, fd, dimensione)
    mov esi, eax
    mov edx, T_INERT
    xor ecx, ecx
    call obj_new
    mov rbp, rax
    cmp dword [rbx + C_NIFD], 0 ; il file e' arrivato insieme al messaggio
    je .nofd
    mov r13, [rbx + C_IFDS]
    lea rdi, [rbx + C_IFDS]
    lea rsi, [rbx + C_IFDS + 8]
    mov ecx, 7
    rep movsq
    dec dword [rbx + C_NIFD]
    mov r14, [r13 + F_INODE]
    mov eax, [r14 + I_MODE]
    and eax, S_IFMT
    cmp eax, S_IFREG
    jne .bad
    cmp qword [r14 + I_EINO], 0
    jne .bad
    cmp qword [r14 + I_DEV], DEV_SHM
    je .ok
    cmp qword [r14 + I_DEV], 0
    jne .bad
    mov rdi, r14                ; file normale in RAM: diventa a pagine
    call shm_convert
    test rax, rax
    jnz .bad
.ok:
    inc qword [r14 + I_REFS]
    mov rdi, r13
    call file_put
    mov [rbp + O_DATA], r14
    mov dword [rbp + O_TYPE], T_POOL
    ret
.bad:
    mov rdi, r13
    call file_put
.nofd:
    mov esi, r12d
    mov edx, 1
    mov rcx, e_fd
    jmp wl_error

h_pool:
    cmp r13d, 1
    je .destroy
    ja .ret                     ; resize: il file lo allunga gia' il programma
    mov r13, [rdi + O_DATA]     ; create_buffer(id, offset, w, h, stride, formato)
    call arg_u32
    mov ebp, eax
    sub rsp, 24
    call arg_u32
    mov [rsp], eax              ; offset
    call arg_u32
    mov [rsp + 4], eax          ; larghezza
    call arg_u32
    mov [rsp + 8], eax          ; altezza
    call arg_u32
    mov [rsp + 12], eax         ; stride
    call arg_u32
    cmp eax, 1
    ja .bad
    mov eax, [rsp + 4]
    dec eax
    cmp eax, 8192
    jae .bad
    mov eax, [rsp + 8]
    dec eax
    cmp eax, 8192
    jae .bad
    mov eax, [rsp + 4]
    shl eax, 2
    mov ecx, [rsp + 12]
    cmp ecx, eax
    jb .bad
    cmp ecx, 65536
    ja .bad
    mov eax, [rsp + 8]
    imul rax, rcx
    mov ecx, [rsp]
    test ecx, ecx
    js .bad
    add rax, rcx
    cmp rax, [r13 + I_SIZE]
    ja .bad
    mov esi, ebp
    mov edx, T_INERT
    xor ecx, ecx
    call obj_new
    mov r14, rax
    mov edi, B_SIZEOF
    call kmalloc
    test rax, rax
    jz .bad
    mov [rax + B_INODE], r13
    inc qword [r13 + I_REFS]
    mov ecx, [rsp]
    mov [rax + B_OFF], rcx
    mov ecx, [rsp + 4]
    mov [rax + B_W], ecx
    mov ecx, [rsp + 8]
    mov [rax + B_H], ecx
    mov ecx, [rsp + 12]
    mov [rax + B_STRIDE], ecx
    mov [r14 + O_DATA], rax
    mov dword [r14 + O_TYPE], T_BUFFER
    add rsp, 24
    ret
.bad:
    add rsp, 24
    mov esi, r12d
    mov edx, 1
    mov rcx, e_buffer
    jmp wl_error
.destroy:
    mov esi, r12d
    jmp obj_del
.ret:
    ret

h_surface:
    mov rbp, [rdi + O_DATA]
    cmp r13d, 6
    je .commit
    cmp r13d, 1
    je .attach
    cmp r13d, 2
    je .damage
    cmp r13d, 9
    je .damage
    cmp r13d, 3
    je .frame
    cmp r13d, 5
    je .inreg
    test r13d, r13d
    jnz .ret                    ; regione opaca, scala, trasformazioni: non servono
    mov esi, r12d
    jmp obj_del
.ret:
    ret
.inreg:                         ; set_input_region(regione o 0 = tutta)
    call arg_u32
    or dword [rbp + SU_FLAGS], SUF_PIN
    and dword [rbp + SU_FLAGS], ~SUF_PINR
    test eax, eax
    jz .ret
    mov esi, eax
    mov edx, T_REGION
    call obj_get
    mov rax, [rax + O_DATA]
    or dword [rbp + SU_FLAGS], SUF_PINR
    mov rdx, [rax]
    mov [rbp + SU_PIX0], rdx
    mov rdx, [rax + 8]
    mov [rbp + SU_PIX1], rdx
    ret
.attach:
    call arg_u32
    mov [rbp + SU_PEND], eax
    mov dword [rbp + SU_PATTACH], 1
    ret
.frame:
    call arg_u32
    mov ecx, [rbp + SU_NCB]
    cmp ecx, 4
    jae .fnow
    mov [rbp + SU_CB + rcx*4], eax
    inc dword [rbp + SU_NCB]
    ret
.fnow:
    mov ecx, eax
    call now_ms
    EVENT ecx, 0, eax
    EVENT 1, 1, ecx
    ret
.damage:
    call arg_u32
    movsxd r8, eax
    call arg_u32
    movsxd r9, eax
    call arg_u32
    movsxd r10, eax
    call arg_u32
    movsxd r11, eax
    add r10, r8                 ; x1
    add r11, r9                 ; y1
    mov eax, 16384
    xor ecx, ecx
    test r8, r8
    cmovs r8, rcx
    test r9, r9
    cmovs r9, rcx
    cmp r10, rax
    cmovg r10, rax
    cmp r11, rax
    cmovg r11, rax
    test dword [rbp + SU_FLAGS], SUF_DAMAGE
    jnz .union
    or dword [rbp + SU_FLAGS], SUF_DAMAGE
    mov [rbp + SU_DX0], r8d
    mov [rbp + SU_DY0], r9d
    mov [rbp + SU_DX1], r10d
    mov [rbp + SU_DY1], r11d
    ret
.union:
    cmp r8d, [rbp + SU_DX0]
    jge .u1
    mov [rbp + SU_DX0], r8d
.u1:
    cmp r9d, [rbp + SU_DY0]
    jge .u2
    mov [rbp + SU_DY0], r9d
.u2:
    cmp r10d, [rbp + SU_DX1]
    jle .u3
    mov [rbp + SU_DX1], r10d
.u3:
    cmp r11d, [rbp + SU_DY1]
    jle .u4
    mov [rbp + SU_DY1], r11d
.u4:
    ret

.commit:
    xor ecx, ecx                ; i frame callback valgono dal prossimo quadro
.cb:
    cmp ecx, [rbp + SU_NCB]
    jae .cbdone
    mov eax, [rbp + SU_CB + rcx*4]
    mov edx, [rbp + SU_NCC]
    cmp edx, 4
    jae .cbn
    mov [rbp + SU_CC + rdx*4], eax
    inc dword [rbp + SU_NCC]
    inc dword [cb_pending]
.cbn:
    inc ecx
    jmp .cb
.cbdone:
    mov dword [rbp + SU_NCB], 0
    mov eax, [rbp + SU_FLAGS]   ; regione di input in attesa: ora vale
    test eax, SUF_PIN
    jz .inok
    and eax, ~(SUF_PIN | SUF_INREG)
    test eax, SUF_PINR
    jz .inset
    or eax, SUF_INREG
    mov rdx, [rbp + SU_PIX0]
    mov [rbp + SU_IX0], rdx
    mov rdx, [rbp + SU_PIX1]
    mov [rbp + SU_IX1], rdx
.inset:
    mov [rbp + SU_FLAGS], eax
.inok:
    cmp dword [rbp + SU_PATTACH], 0
    je .noattach
    mov dword [rbp + SU_PATTACH], 0
    mov r13d, [rbp + SU_PEND]
    mov eax, [rbp + SU_ROLE]
    cmp eax, SR_TOPLEVEL
    je .top
    cmp eax, SR_POPUP
    je .top
    cmp eax, SR_SUB
    je .top
    test r13d, r13d
    jz .norole
    mov esi, r13d               ; deve esistere davvero
    mov edx, T_BUFFER
    call obj_get
.norole:
    call .swap                  ; senza ruolo, o cursore: il buffer resta a disposizione
    cmp dword [rbp + SU_ROLE], SR_CURSOR
    jne .done
    call cursor_load
    jmp .done
.top:
    test r13d, r13d
    jnz .map
    mov rdi, [rbp + SU_WIN]     ; attach di niente: la finestra sparisce
    test rdi, rdi
    jz .unmapped
    mov qword [rbp + SU_WIN], 0
    call win_destroy
.unmapped:
    call .swap
    and dword [rbp + SU_FLAGS], ~SUF_CONFIG
    jmp .done
.map:
    mov esi, r13d
    mov edx, T_BUFFER
    call obj_get
    mov r14, [rax + O_DATA]
    call crop                   ; -> eax, edx = angolo; ecx, r8d = dimensioni mostrate
    mov r15, [rbp + SU_WIN]
    test r15, r15
    jnz .have
    xor r9d, r9d                ; primo buffer: nasce la finestra
    mov edx, ecx
    mov ecx, r8d
    xor r8d, r8d
    test dword [rbp + SU_FLAGS], SUF_CSD
    jz .mk0
    mov r8d, WF_NOFRAME
.mk0:
    cmp dword [rbp + SU_ROLE], SR_TOPLEVEL
    je .mk
    mov rax, [rbp + SU_PARENT]  ; popup o sottosuperficie: serve la madre visibile
    test rax, rax
    jz .hold
    mov r9, [rax + SU_WIN]
    test r9, r9
    jz .hold
    mov r8d, WF_NOFRAME | WF_CHILD
    test dword [rbp + SU_FLAGS], SUF_GRAB
    jz .mk
    or r8d, WF_GRAB
.mk:
    mov rdi, rbx
    mov rsi, rbp
    call win_create
    test rax, rax
    jz .hold
    mov r15, rax
    mov [rbp + SU_WIN], rax
    lea rsi, [rbp + SU_TITLE]
    lea rdi, [r15 + W_TITLE]
    mov ecx, 8
    rep movsq
    and dword [rbp + SU_FLAGS], ~SUF_DAMAGE     ; tutta da disegnare
    test dword [rbp + SU_FLAGS], SUF_MAX
    jz .tnew
    mov rdi, r15
    call win_maximize
.tnew:
    mov rdi, r15                ; nel tiling: anche lei al suo posto
    call wl_tile_new
    jmp .setbuf
.hold:
    call .swap
    jmp .done
.have:
    cmp ecx, [r15 + W_W]
    jne .resize
    cmp r8d, [r15 + W_H]
    je .setbuf
.resize:
    push rcx
    push r8
    mov rdi, r15
    call win_damage
    pop r8
    pop rcx
    mov [r15 + W_W], ecx
    mov [r15 + W_H], r8d
    and dword [rbp + SU_FLAGS], ~SUF_DAMAGE
.setbuf:
    call crop
    cmp eax, [r15 + W_GX]       ; la geometria si sposta (ombre si', ombre no):
    jne .regx                   ; le sottosuperfici vanno rimesse a posto
    cmp edx, [r15 + W_GY]
    je .samegx
.regx:
    mov [r15 + W_GX], eax
    mov [r15 + W_GY], edx
    push rax
    push rdx
    mov rdi, r15
    call win_place_children
    pop rdx
    pop rax
.samegx:
    mov [r15 + W_GX], eax
    mov [r15 + W_GY], edx
    mov ecx, [r14 + B_STRIDE]
    mov [r15 + W_STRIDE], ecx
    imul rdx, rcx               ; la finestra mostra il buffer dalla sua "geometria"
    lea rdx, [rdx + rax*4]
    add rdx, [r14 + B_OFF]
    mov [r15 + W_OFF], rdx
    mov rdi, [r15 + W_INODE]    ; e legge dal file del buffer nuovo
    mov rax, [r14 + B_INODE]
    cmp rdi, rax
    je .sameino
    inc qword [rax + I_REFS]
    mov [r15 + W_INODE], rax
    call inode_unref
.sameino:
    call .swap                  ; il buffer di prima torna al programma
    test dword [rbp + SU_FLAGS], SUF_DAMAGE
    jnz .apply
    mov rdi, r15
    call win_damage
    jmp .done
.noattach:
    mov r15, [rbp + SU_WIN]
    test r15, r15
    jz .done
    test dword [rbp + SU_FLAGS], SUF_DAMAGE
    jz .done
.apply:
    mov rdi, r15
    mov esi, [rbp + SU_DX0]
    mov edx, [rbp + SU_DY0]
    mov ecx, [rbp + SU_DX1]
    sub ecx, esi
    mov r8d, [rbp + SU_DY1]
    sub r8d, edx
    sub esi, [r15 + W_GX]
    sub edx, [r15 + W_GY]
    call win_damage_rect
.done:
    and dword [rbp + SU_FLAGS], ~SUF_DAMAGE
    test dword [rbp + SU_FLAGS], SUF_CONFIG
    jnz .cret
    cmp dword [rbp + SU_ROLE], SR_TOPLEVEL
    je .ctop
    cmp dword [rbp + SU_ROLE], SR_POPUP
    jne .cret
    or dword [rbp + SU_FLAGS], SUF_CONFIG
    cmp dword [rbp + SU_POPUP], 0
    je .cret
    EVENT dword [rbp + SU_POPUP], 0, dword [rbp + SU_PX], dword [rbp + SU_PY], dword [rbp + SU_PW], dword [rbp + SU_PH]
    jmp .cxdg
.ctop:
    or dword [rbp + SU_FLAGS], SUF_CONFIG
    xor esi, esi                ; "scegli tu la dimensione"...
    xor edx, edx
    test dword [rbp + SU_FLAGS], SUF_MAX
    jz .ct1
    mov esi, SCR_W - 2 * BORDER ; ...a meno che non nasca massimizzata
    mov edx, SCR_H - TITLE_H - 2 * BORDER
    test dword [rbp + SU_FLAGS], SUF_CSD
    jz .ct1
    mov esi, SCR_W
    mov edx, SCR_H
.ct1:
    xor ecx, ecx
    jmp top_configure
.cxdg:
    cmp dword [rbp + SU_XDG], 0
    je .cret
    call next_serial
    EVENT dword [rbp + SU_XDG], 0, eax
.cret:
    ret
.swap:                          ; r13d diventa il buffer tenuto; il precedente e' libero
    mov eax, [rbp + SU_CUR]
    mov [rbp + SU_CUR], r13d
    test eax, eax
    jz .sret
    cmp eax, r13d
    je .sret
    EVENT eax, 0
.sret:
    ret

; crop: rbp = superficie, r14 = buffer -> eax, edx = angolo della parte da
; mostrare; ecx, r8d = le sue dimensioni (la "geometria" di xdg_surface,
; ritagliata sul buffer; senza geometria: tutto)
crop:
    mov eax, [rbp + SU_GX]
    mov edx, [rbp + SU_GY]
    mov ecx, [rbp + SU_GW]
    mov r8d, [rbp + SU_GH]
    test ecx, ecx
    jle .all
    test r8d, r8d
    jle .all
    test eax, eax
    js .all
    test edx, edx
    js .all
    cmp eax, [r14 + B_W]
    jge .all
    cmp edx, [r14 + B_H]
    jge .all
    mov r9d, [r14 + B_W]
    sub r9d, eax
    cmp ecx, r9d
    jle .w
    mov ecx, r9d
.w:
    mov r9d, [r14 + B_H]
    sub r9d, edx
    cmp r8d, r9d
    jle .ret
    mov r8d, r9d
.ret:
    ret
.all:
    xor eax, eax
    xor edx, edx
    mov ecx, [r14 + B_W]
    mov r8d, [r14 + B_H]
    ret

; top_configure: rbp = superficie con ruolo di finestra, esi/edx = dimensione
; proposta (0 = libera), ecx = 1 durante un ridimensionamento
top_configure:
    cmp dword [rbp + SU_TOP], 0
    je .ret
    push r12
    mov r12d, ecx
    EVENT_BEGIN dword [rbp + SU_TOP], 0, esi, edx
    mov eax, 4                  ; gli stati: sempre "attiva",
    test r12d, r12d
    jz .a
    add eax, 4
.a:
    test dword [rbp + SU_FLAGS], SUF_MAX
    jz .b
    add eax, 4
.b:
    call ev_u32
    test dword [rbp + SU_FLAGS], SUF_MAX
    jz .c
    mov eax, 1                  ; "massimizzata",
    call ev_u32
.c:
    test r12d, r12d
    jz .d
    mov eax, 3                  ; "in ridimensionamento"
    call ev_u32
.d:
    mov eax, 4
    call ev_u32
    call ev_end
    pop r12
    cmp dword [rbp + SU_XDG], 0
    je .ret
    call next_serial
    EVENT dword [rbp + SU_XDG], 0, eax
.ret:
    ret

; cursor_load: rbp = superficie -> se e' il cursore in uso, la sua immagine
; passa al compositore
cursor_load:
    cmp [cursor_surf], rbp
    jne .ret
    mov esi, [rbp + SU_CUR]
    test esi, esi
    jz .hide
    cmp esi, NOBJ
    jae .ret
    shl esi, 4
    add rsi, [rbx + C_OBJS]
    cmp dword [rsi + O_TYPE], T_BUFFER
    jne .ret
    mov rax, [rsi + O_DATA]
    mov rdi, [rax + B_INODE]
    mov rsi, [rax + B_OFF]
    mov edx, [rax + B_STRIDE]
    mov ecx, [rax + B_W]
    mov r8d, [rax + B_H]
    mov r9d, [rbp + SU_HY]
    shl r9d, 16
    mov r9w, [rbp + SU_HX]
    jmp gui_set_cursor
.hide:
    mov edi, 2
    jmp gui_cursor_mode
.ret:
    ret

h_seat:
    mov ebp, [rdi + O_VER]
    cmp r13d, 1
    je .keyboard
    cmp r13d, 2
    je .touch
    cmp r13d, 3
    je .release
    call arg_u32                ; get_pointer
    mov r13d, eax
    mov esi, eax
    mov edx, T_POINTER
    xor ecx, ecx
    call obj_new
    mov [rax + O_VER], ebp
    lea rax, [rbx + C_PTRS]
    call input_add
    mov [input_only], r13d      ; se il puntatore e' gia' su una sua finestra,
    mov rdi, rbx                ; lo si dice solo a quello nuovo
    call ptr_reenter
    mov dword [input_only], 0
    ret
.keyboard:
    call arg_u32
    mov r13d, eax
    mov esi, eax
    mov edx, T_KEYBOARD
    xor ecx, ecx
    call obj_new
    mov [rax + O_VER], ebp
    lea rax, [rbx + C_KBDS]
    call input_add
    call send_keymap
    jc wl_bad
    cmp ebp, 4
    jb .kfocus
    EVENT r13d, 5, 25, 600      ; ripetizione: 25 al secondo dopo 0,6 s
.kfocus:
    mov rdi, [kfocus]
    test rdi, rdi
    jz .ret
    cmp [rdi + W_CLIENT], rbx
    jne .ret
    mov [input_only], r13d
    call wl_kbd_enter
    mov dword [input_only], 0
    ret
.touch:
    call arg_u32
    mov esi, eax
    mov edx, T_INERT
    xor ecx, ecx
    jmp obj_new
.release:
    mov esi, r12d
    jmp obj_del
.ret:
    ret

; input_add: rax = C_PTRS o C_KBDS del programma rbx, r13d = id -> in un posto
; libero (tutti presi: l'ultimo cede il posto)
input_add:
    xor ecx, ecx
.l:
    cmp dword [rax + rcx*4], 0
    je .put
    inc ecx
    cmp ecx, NINPUT
    jb .l
    dec ecx
.put:
    mov [rax + rcx*4], r13d
    ret

; send_keymap: al programma rbx, tastiera r13d, la mappa del layout attuale
; (viaggia come file). CF = non si puo'.
send_keymap:
    push r12
    push r14
    cmp dword [rbx + C_NFD], 4
    jae .fail
    mov r12, keymap_us
    mov r14d, KEYMAP_US_LEN
    cmp dword [kbd_layout], 0
    je .have
    mov r12, keymap_it
    mov r14d, KEYMAP_IT_LEN
.have:
    mov edi, S_IFREG | 0o444
    call inode_new
    test rax, rax
    jz .fail
    mov [rax + I_DATA], r12
    mov [rax + I_SIZE], r14
    mov qword [rax + I_CAP], 0
    mov rdi, rax
    xor esi, esi                ; O_RDONLY
    call file_new
    test rax, rax
    jz .fail
    mov ecx, [rbx + C_NFD]
    mov [rbx + C_FDS + rcx*8], rax
    inc dword [rbx + C_NFD]
    EVENT r13d, 0, 1, r14d
    clc
    jmp .out
.fail:
    stc
.out:
    pop r14
    pop r12
    ret

; wl_keymap_changed: il layout e' cambiato: tutti ricevono la mappa nuova
global wl_keymap_changed
wl_keymap_changed:
    push rbx
    push r13
    pushfq
    cli
    push r14
    mov rbx, [client_list]
.c:
    test rbx, rbx
    jz .done
    xor r14d, r14d
.k:
    mov r13d, [rbx + C_KBDS + r14*4]
    test r13d, r13d
    jz .kn
    call send_keymap
.kn:
    inc r14d
    cmp r14d, NINPUT
    jb .k
    mov rdi, [rbx + C_SOCK]
    call sock_wake
.n:
    mov rbx, [rbx + C_NEXT]
    jmp .c
.done:
    pop r14
    popfq
    pop r13
    pop rbx
    ret

h_pointer:
    cmp r13d, 1
    je .release
    ja .ret
    call arg_u32                ; set_cursor(serial, superficie, x, y del punto caldo)
    call arg_u32
    mov r13d, eax
    call arg_u32
    mov ebp, eax
    call arg_u32
    mov r14d, eax
    mov rax, [pfocus]           ; vale solo per chi ha il puntatore sopra
    test rax, rax
    jz .ret
    cmp [rax + W_CLIENT], rbx
    jne .ret
    test r13d, r13d
    jnz .surf
    mov qword [cursor_surf], 0
    mov edi, 2
    jmp gui_cursor_mode
.surf:
    mov esi, r13d
    mov edx, T_SURFACE
    call obj_get
    mov rax, [rax + O_DATA]
    cmp dword [rax + SU_ROLE], SR_NONE
    je .ok
    cmp dword [rax + SU_ROLE], SR_CURSOR
    jne .ret
.ok:
    mov dword [rax + SU_ROLE], SR_CURSOR
    and ebp, 63
    and r14d, 63
    mov [rax + SU_HX], ebp
    mov [rax + SU_HY], r14d
    mov [cursor_surf], rax
    mov rbp, rax
    jmp cursor_load
.release:
    mov esi, r12d
    jmp obj_del
.ret:
    ret

h_wmbase:
    cmp r13d, 1
    je .positioner
    cmp r13d, 2
    je .xdg
    test r13d, r13d
    jnz .ret                    ; pong
    mov esi, r12d
    jmp obj_del
.positioner:
    call arg_u32
    mov esi, eax
    mov edx, T_INERT
    xor ecx, ecx
    call obj_new
    mov rbp, rax
    mov edi, PZ_SIZEOF
    call kmalloc
    test rax, rax
    jz wl_bad
    mov rdi, rax
    mov rdx, rax
    xor eax, eax
    mov ecx, PZ_SIZEOF / 8
    rep stosq
    mov [rbp + O_DATA], rdx
    mov dword [rbp + O_TYPE], T_POSITIONER
    ret
.xdg:
    call arg_u32                ; get_xdg_surface(id, superficie)
    mov ebp, eax
    call arg_u32
    mov esi, eax
    mov edx, T_SURFACE
    call obj_get
    mov r13, [rax + O_DATA]
    mov esi, ebp
    mov edx, T_XDGSURF
    mov rcx, r13
    call obj_new
    mov [r13 + SU_XDG], ebp
.ret:
    ret

h_xdgsurf:
    mov rbp, [rdi + O_DATA]
    cmp r13d, 1
    je .toplevel
    cmp r13d, 2
    je .popup
    cmp r13d, 3
    je .geometry
    test r13d, r13d
    jnz .ret                    ; ack_configure: niente da fare
    mov esi, r12d
    jmp obj_del
.toplevel:
    call arg_u32
    mov r13d, eax
    mov esi, eax
    mov edx, T_TOPLEVEL
    mov rcx, rbp
    call obj_new
    test rbp, rbp
    jz .ret
    mov [rbp + SU_TOP], r13d
    mov dword [rbp + SU_ROLE], SR_TOPLEVEL
    ret
.geometry:                      ; la parte "vera" della finestra (senza ombre)
    call arg_u32
    mov r8d, eax
    call arg_u32
    mov r9d, eax
    call arg_u32
    mov r10d, eax
    call arg_u32
    test rbp, rbp
    jz .ret
    mov [rbp + SU_GX], r8d
    mov [rbp + SU_GY], r9d
    mov [rbp + SU_GW], r10d
    mov [rbp + SU_GH], eax
    ret
.popup:                         ; get_popup(id, madre, posizionatore)
    call arg_u32
    mov r13d, eax
    call arg_u32
    push rax                    ; xdg_surface della madre
    call arg_u32
    pop r14
    mov esi, eax
    mov edx, T_POSITIONER
    call obj_get
    mov r15, [rax + O_DATA]
    mov esi, r13d
    mov edx, T_POPUP
    mov rcx, rbp
    call obj_new
    test rbp, rbp
    jz .ret
    test r15, r15
    jz .ret
    mov [rbp + SU_POPUP], r13d
    mov dword [rbp + SU_ROLE], SR_POPUP
    mov qword [rbp + SU_PARENT], 0
    test r14d, r14d
    jz .pos
    mov esi, r14d
    mov edx, T_XDGSURF
    call obj_get
    mov rax, [rax + O_DATA]
    mov [rbp + SU_PARENT], rax
.pos:
    mov eax, [r15 + PZ_W]
    mov [rbp + SU_PW], eax
    mov eax, [r15 + PZ_H]
    mov [rbp + SU_PH], eax
    mov ecx, [r15 + PZ_ANCHOR]  ; il punto d'ancoraggio sul rettangolo...
    mov eax, [r15 + PZ_AX]
    movzx edx, byte [pz_horiz + rcx]
    call .along
    mov r8d, [r15 + PZ_AW]
    imul r8d, edx
    sar r8d, 1
    add eax, r8d
    mov ecx, [r15 + PZ_GRAV]    ; ...e da che parte si apre il popup
    movzx edx, byte [pz_horiz + rcx]
    call .against
    mov r8d, [r15 + PZ_W]
    imul r8d, edx
    sar r8d, 1
    sub eax, r8d
    add eax, [r15 + PZ_OX]
    mov [rbp + SU_PX], eax
    mov ecx, [r15 + PZ_ANCHOR]
    mov eax, [r15 + PZ_AY]
    movzx edx, byte [pz_vert + rcx]
    call .along
    mov r8d, [r15 + PZ_AH]
    imul r8d, edx
    sar r8d, 1
    add eax, r8d
    mov ecx, [r15 + PZ_GRAV]
    movzx edx, byte [pz_vert + rcx]
    call .against
    mov r8d, [r15 + PZ_H]
    imul r8d, edx
    sar r8d, 1
    sub eax, r8d
    add eax, [r15 + PZ_OY]
    mov [rbp + SU_PY], eax
    mov rax, [rbp + SU_PARENT]  ; mai fuori dallo schermo
    test rax, rax
    jz .ret
    mov rax, [rax + SU_WIN]
    test rax, rax
    jz .ret
    mov ecx, [rax + W_X]
    mov edx, [rbp + SU_PX]
    add edx, ecx
    mov r8d, SCR_W
    sub r8d, [rbp + SU_PW]
    cmp edx, r8d
    jle .cx1
    mov edx, r8d
.cx1:
    test edx, edx
    jns .cx2
    xor edx, edx
.cx2:
    sub edx, ecx
    mov [rbp + SU_PX], edx
    mov ecx, [rax + W_Y]
    mov edx, [rbp + SU_PY]
    add edx, ecx
    mov r8d, SCR_H
    sub r8d, [rbp + SU_PH]
    cmp edx, r8d
    jle .cy1
    mov edx, r8d
.cy1:
    test edx, edx
    jns .cy2
    xor edx, edx
.cy2:
    sub edx, ecx
    mov [rbp + SU_PY], edx
.ret:
    ret
.along:                         ; edx: 0 centro, 1 inizio, 2 fine -> 1, 0, 2 (mezzi)
    cmp edx, 1
    je .a0
    cmp edx, 2
    je .ret
    mov edx, 1
    ret
.a0:
    xor edx, edx
    ret
.against:                       ; da che parte cresce: 0 centro -> 1, 1 (verso l'inizio) -> 2, 2 -> 0
    cmp edx, 2
    je .a0
    cmp edx, 1
    je .g2
    mov edx, 1
    ret
.g2:
    mov edx, 2
    ret

h_toplevel:
    mov rbp, [rdi + O_DATA]
    cmp r13d, 1
    je .parent
    cmp r13d, 7
    je .maxsize
    cmp r13d, 8
    je .minsize
    cmp r13d, 13
    je .minimize
    cmp r13d, 2
    je .title
    cmp r13d, 5
    je .move
    cmp r13d, 6
    je .resize
    cmp r13d, 9
    je .max
    cmp r13d, 11
    je .max
    cmp r13d, 10
    je .unmax
    cmp r13d, 12
    je .unmax
    test r13d, r13d
    jnz .ret
    mov esi, r12d
    jmp obj_del
.title:
    call arg_str
    test rbp, rbp
    jz .ret
    lea rdi, [rbp + SU_TITLE]
    push rdi
    xor eax, eax
    mov ecx, 8
    rep stosq
    pop rdi
    test rsi, rsi
    jz .tset
    mov ecx, 63
.tc:
    lodsb
    test al, al
    jz .tset
    cmp al, 128                 ; UTF-8: un carattere, un segno (il font e' ASCII)
    jae .tu
    cmp al, 32                  ; solo caratteri che il font sa disegnare
    jb .tq
    cmp al, 127
    jb .tk
.tq:
    mov al, '?'
.tk:
    stosb
    dec ecx
    jnz .tc
    jmp .tset
.tu:
    movzx edx, al               ; il primo byte: quanti ne seguono
    cmp edx, 0xC0
    jb .tq
    push r8
    mov r8d, 1
    and edx, 0x1F
    cmp al, 0xE0
    jb .tn
    mov r8d, 2
    and edx, 0x0F
    cmp al, 0xF0
    jb .tn
    mov r8d, 3
    and edx, 0x07
.tn:
    mov al, [rsi]               ; i seguenti: 10xxxxxx
    and al, 0xC0
    cmp al, 0x80
    jne .tm
    movzx eax, byte [rsi]
    inc rsi
    shl edx, 6
    and eax, 0x3F
    or edx, eax
    dec r8d
    jnz .tn
.tm:
    pop r8
    cmp edx, 0xC0               ; il carattere ASCII piu' vicino               ; lettere accentate: senza accento
    jb .t2
    cmp edx, 0xFF
    ja .t2
    lea rax, [title_lat1]
    mov al, [rax + rdx - 0xC0]
    jmp .tk
.t2:
    lea eax, [rdx - 0x2010]     ; trattini
    cmp eax, 5
    ja .t3
    mov al, '-'
    jmp .tk
.t3:
    mov al, '-'
    cmp edx, 0x2212
    je .tk
    mov al, "'"
    cmp edx, 0x2018
    je .tk
    cmp edx, 0x2019
    je .tk
    mov al, '"'
    cmp edx, 0x201C
    je .tk
    cmp edx, 0x201D
    je .tk
    mov al, '.'
    cmp edx, 0x2026
    je .tk
    cmp edx, 0xA0
    je .tsp
    mov al, '?'
    jmp .tk
.tsp:
    mov al, ' '
    jmp .tk
.tset:
    mov r13, [rbp + SU_WIN]
    test r13, r13
    jz .ret
    lea rsi, [rbp + SU_TITLE]
    lea rdi, [r13 + W_TITLE]
    mov ecx, 8
    rep movsq
    mov rdi, r13
    jmp win_damage
.move:
    test rbp, rbp
    jz .ret
    mov rdi, [rbp + SU_WIN]
    test rdi, rdi
    jz .ret
    jmp gui_start_move
.resize:                        ; resize(seat, serial, lati)
    call arg_u32
    call arg_u32
    call arg_u32
    test rbp, rbp
    jz .ret
    mov rdi, [rbp + SU_WIN]
    test rdi, rdi
    jz .ret
    mov esi, eax
    jmp gui_start_resize
.max:
    test rbp, rbp
    jz .ret
    test dword [rbp + SU_FLAGS], SUF_MAX
    jnz .ret
    mov rdi, [rbp + SU_WIN]
    test rdi, rdi
    jnz wl_toggle_max
    or dword [rbp + SU_FLAGS], SUF_MAX  ; non ancora visibile: nascera' cosi'
    ret
.unmax:
    test rbp, rbp
    jz .ret
    test dword [rbp + SU_FLAGS], SUF_MAX
    jz .ret
    mov rdi, [rbp + SU_WIN]
    test rdi, rdi
    jnz wl_toggle_max
    and dword [rbp + SU_FLAGS], ~SUF_MAX
.ret:
    ret
.parent:                        ; set_parent(toplevel o niente): un dialogo
    call arg_u32
    xor ecx, ecx
    test eax, eax
    jz .pset
    mov esi, eax
    mov edx, T_TOPLEVEL
    call obj_get
    mov rcx, [rax + O_DATA]
    cmp rcx, rbp                ; madre di se stessa: come nessuna
    jne .pset
    xor ecx, ecx
.pset:
    test rbp, rbp
    jz .ret
    mov [rbp + SU_TPARENT], rcx
    jmp .recheck
.maxsize:                       ; set_max_size(w, h)
    call arg_u32
    mov ecx, eax
    call arg_u32
    test rbp, rbp
    jz .ret
    mov [rbp + SU_MAXW], ecx
    mov [rbp + SU_MAXH], eax
    jmp .recheck
.minsize:                       ; set_min_size(w, h)
    call arg_u32
    mov ecx, eax
    call arg_u32
    test rbp, rbp
    jz .ret
    mov [rbp + SU_MINW], ecx
    mov [rbp + SU_MINH], eax
.recheck:                       ; nel tiling? un dialogo o una misura fissa ne esce
    mov rdi, [rbp + SU_WIN]
    test rdi, rdi
    jz .ret
    jmp wl_tile_check
.minimize:                      ; set_minimized: nel dock
    test rbp, rbp
    jz .ret
    mov rdi, [rbp + SU_WIN]
    test rdi, rdi
    jz .ret
    jmp win_minimize

h_decomgr:
    cmp r13d, 1
    je .get
    test r13d, r13d
    jnz .ret
    mov esi, r12d
    jmp obj_del
.get:                           ; get_toplevel_decoration(id, toplevel)
    call arg_u32
    mov r13d, eax
    call arg_u32
    mov esi, eax
    mov edx, T_TOPLEVEL
    call obj_get
    mov rcx, [rax + O_DATA]
    mov esi, r13d
    mov edx, T_DECO
    call obj_new
    EVENT r13d, 0, 2            ; la cornice la disegna il compositore
.ret:
    ret

h_deco:                         ; zxdg_toplevel_decoration_v1
    mov rbp, [rdi + O_DATA]
    test r13d, r13d
    jz deco_destroy
    mov eax, 2
    cmp r13d, 1                 ; set_mode(1 = la disegna il programma)
    jne deco_mode
    call arg_u32
    jmp deco_mode

h_kdedeco:                      ; org_kde_kwin_server_decoration
    mov rbp, [rdi + O_DATA]
    test r13d, r13d
    jz deco_destroy
    call arg_u32                ; request_mode
deco_mode:                      ; eax = 1 cornice del programma, altro = del compositore
    cmp eax, 1
    je .csd
    mov eax, 2
.csd:
    EVENT r12d, 0, eax
    test rbp, rbp
    jz .ret
    and dword [rbp + SU_FLAGS], ~SUF_CSD
    cmp eax, 1
    jne .apply
    or dword [rbp + SU_FLAGS], SUF_CSD
.apply:
    mov rdi, [rbp + SU_WIN]     ; finestra gia' visibile: cambia subito
    test rdi, rdi
    jz .ret
    push rdi
    call win_damage
    pop rdi
    and dword [rdi + W_FLAGS], ~WF_NOFRAME
    test dword [rbp + SU_FLAGS], SUF_CSD
    jz .dmg
    or dword [rdi + W_FLAGS], WF_NOFRAME
.dmg:
    jmp win_damage
.ret:
    ret
deco_destroy:
    mov esi, r12d
    jmp obj_del

h_kdemgr:
    test r13d, r13d
    jnz .ret
    call arg_u32                ; create(id, superficie)
    mov r13d, eax
    call arg_u32
    mov esi, eax
    mov edx, T_SURFACE
    call obj_get
    mov rcx, [rax + O_DATA]
    mov esi, r13d
    mov edx, T_KDEDECO
    call obj_new
    EVENT r13d, 0, 2
.ret:
    ret

; --- sottosuperfici ---------------------------------------------------------------
h_subcomp:
    cmp r13d, 1
    je .get
    test r13d, r13d
    jnz .ret
    mov esi, r12d
    jmp obj_del
.get:                           ; get_subsurface(id, superficie, madre)
    call arg_u32
    mov r13d, eax
    call arg_u32
    mov esi, eax
    mov edx, T_SURFACE
    call obj_get
    mov rbp, [rax + O_DATA]
    call arg_u32
    mov esi, eax
    mov edx, T_SURFACE
    call obj_get
    mov r14, [rax + O_DATA]
    cmp dword [rbp + SU_ROLE], SR_NONE
    jne wl_bad
    cmp rbp, r14
    je wl_bad
    mov esi, r13d
    mov edx, T_SUBSURF
    mov rcx, rbp
    call obj_new
    mov dword [rbp + SU_ROLE], SR_SUB
    mov [rbp + SU_PARENT], r14
    mov dword [rbp + SU_PX], 0
    mov dword [rbp + SU_PY], 0
.ret:
    ret

h_subsurf:
    mov rbp, [rdi + O_DATA]
    cmp r13d, 1
    je .pos
    test r13d, r13d
    jnz .ret                    ; ordine e sincronia: non servono
    mov esi, r12d
    jmp obj_del
.pos:
    call arg_u32
    mov r13d, eax
    call arg_u32
    test rbp, rbp
    jz .ret
    mov [rbp + SU_PX], r13d
    mov [rbp + SU_PY], eax
    mov rdi, [rbp + SU_WIN]
    test rdi, rdi
    jz .ret
    mov [rdi + W_RX], r13d
    mov [rdi + W_RY], eax
    mov rdi, [rdi + W_PARENT]
    test rdi, rdi
    jz .ret
    jmp win_place_children
.ret:
    ret

; --- popup ---------------------------------------------------------------------
h_positioner:
    mov rbp, [rdi + O_DATA]
    test r13d, r13d
    jnz .set
    mov esi, r12d
    jmp obj_del
.set:
    test rbp, rbp
    jz .ret
    cmp r13d, 1
    je .size
    cmp r13d, 2
    je .rect
    cmp r13d, 3
    je .anchor
    cmp r13d, 4
    je .gravity
    cmp r13d, 6
    je .offset
.ret:
    ret
.size:
    call arg_u32
    mov [rbp + PZ_W], eax
    call arg_u32
    mov [rbp + PZ_H], eax
    ret
.rect:
    call arg_u32
    mov [rbp + PZ_AX], eax
    call arg_u32
    mov [rbp + PZ_AY], eax
    call arg_u32
    mov [rbp + PZ_AW], eax
    call arg_u32
    mov [rbp + PZ_AH], eax
    ret
.anchor:
    call arg_u32
    cmp eax, 8
    ja .ret
    mov [rbp + PZ_ANCHOR], eax
    ret
.gravity:
    call arg_u32
    cmp eax, 8
    ja .ret
    mov [rbp + PZ_GRAV], eax
    ret
.offset:
    call arg_u32
    mov [rbp + PZ_OX], eax
    call arg_u32
    mov [rbp + PZ_OY], eax
    ret

h_popup:
    mov rbp, [rdi + O_DATA]
    cmp r13d, 1
    je .grab
    test r13d, r13d
    jnz .ret
    mov esi, r12d
    jmp obj_del
.grab:                          ; un menu: si chiude con un clic altrove
    test rbp, rbp
    jz .ret
    or dword [rbp + SU_FLAGS], SUF_GRAB
    mov rax, [rbp + SU_WIN]
    test rax, rax
    jz .ret
    or dword [rax + W_FLAGS], WF_GRAB
.ret:
    ret

; --- copia-incolla ------------------------------------------------------------------
h_ddm:
    cmp r13d, 1
    je .device
    ja wl_bad
    call arg_u32                ; create_data_source
    mov r13d, eax
    mov esi, eax
    mov edx, T_INERT
    xor ecx, ecx
    call obj_new
    mov rbp, rax
    mov edi, 8 + 8 * 64
    call kmalloc
    test rax, rax
    jz wl_bad
    mov dword [rax], 0
    mov [rbp + O_DATA], rax
    mov dword [rbp + O_TYPE], T_DSOURCE
    ret
.device:                        ; get_data_device(id, seat)
    call arg_u32
    mov r13d, eax
    mov esi, eax
    mov edx, T_DDEV
    xor ecx, ecx
    call obj_new
    mov [rbx + C_DDEV], r13d
    mov rax, [kfocus]
    test rax, rax
    jz .ret
    cmp [rax + W_CLIENT], rbx
    je send_selection
.ret:
    ret

h_dsource:
    mov rbp, [rdi + O_DATA]
    test r13d, r13d
    jz .offer
    cmp r13d, 1
    jne .ret
    mov esi, r12d
    jmp obj_del
.offer:                         ; un formato in cui i dati si possono avere
    call arg_str
    test rsi, rsi
    jz .ret
    cmp ecx, 64
    ja .ret
    mov eax, [rbp]
    cmp eax, 8
    jae .ret
    inc dword [rbp]
    shl eax, 6
    lea rdi, [rbp + 8 + rax]
    rep movsb
.ret:
    ret

h_ddev:
    cmp r13d, 1
    je .select
    cmp r13d, 2
    jne .ret                    ; start_drag: il trascinamento tra finestre non c'e'
    mov esi, r12d
    jmp obj_del
.select:                        ; set_selection(sorgente, serial): "ho copiato"
    call arg_u32
    mov r13d, eax
    mov rax, [sel_client]
    test rax, rax
    jz .new
    cmp rax, rbx
    jne .cancel
    cmp [sel_source], r13d
    je .new
.cancel:                        ; chi aveva copiato prima non serve piu'
    push rbx
    mov rbx, rax
    EVENT dword [sel_source], 2
    mov rdi, [rbx + C_SOCK]
    call sock_wake
    pop rbx
.new:
    mov qword [sel_client], 0
    inc dword [sel_gen]
    test r13d, r13d
    jz .offer
    mov esi, r13d
    mov edx, T_DSOURCE
    call obj_get
    mov rsi, [rax + O_DATA]
    lodsd
    mov [sel_n], eax
    add rsi, 4
    mov rdi, sel_mimes
    mov ecx, 8 * 64 / 8
    rep movsq
    mov [sel_client], rbx
    mov [sel_source], r13d
.offer:                         ; chi ha la tastiera lo viene a sapere subito
    mov rax, [kfocus]
    test rax, rax
    jz .ret
    mov rax, [rax + W_CLIENT]
    test rax, rax
    jz .ret
    push rbx
    mov rbx, rax
    call send_selection
    mov rdi, [rbx + C_SOCK]
    call sock_wake
    pop rbx
.ret:
    ret

; send_selection: al programma rbx: "ecco cosa si puo' incollare"
send_selection:
    push r12
    push r13
    push r14
    mov r12d, [rbx + C_DDEV]
    test r12d, r12d
    jz .out
    cmp qword [sel_client], 0
    jne .have
    EVENT r12d, 5, 0
    jmp .out
.have:
    xor r13d, r13d              ; un wl_data_offer nuovo, con un id del compositore
.slot:
    mov eax, r13d
    shl eax, 4
    cmp dword [rbx + C_SOBJ + rax + O_TYPE], 0
    je .got
    inc r13d
    cmp r13d, NSOBJ
    jb .slot
    xor r13d, r13d              ; tutti presi (offerte mai distrutte): si ricicla
    xor eax, eax
.got:
    mov dword [rbx + C_SOBJ + rax + O_TYPE], T_OFFER
    mov ecx, [sel_gen]
    mov [rbx + C_SOBJ + rax + O_DATA], rcx
    or r13d, SERVER_ID
    EVENT r12d, 0, r13d
    xor r14d, r14d
.mime:
    cmp r14d, [sel_n]
    jae .sel
    EVENT_BEGIN r13d, 0
    mov esi, r14d
    shl esi, 6
    add rsi, sel_mimes
    call ev_str
    call ev_end
    inc r14d
    jmp .mime
.sel:
    EVENT r12d, 5, r13d
.out:
    pop r14
    pop r13
    pop r12
    ret

h_offer:
    cmp r13d, 2
    je .destroy
    cmp r13d, 1
    jne .ret
    mov rbp, [rdi + O_DATA]     ; receive(formato, fd): "scrivimi i dati qui dentro"
    call arg_str
    cmp dword [rbx + C_NIFD], 0
    je .ret
    mov r13, [rbx + C_IFDS]
    push rsi
    lea rdi, [rbx + C_IFDS]
    lea rsi, [rbx + C_IFDS + 8]
    mov ecx, 7
    rep movsq
    pop rsi
    dec dword [rbx + C_NIFD]
    mov rax, [sel_client]
    test rax, rax
    jz .drop
    cmp ebp, [sel_gen]
    jne .drop
    test rsi, rsi
    jz .drop
    test dword [rax + C_FLAGS], CF_DEAD
    jnz .drop
    cmp dword [rax + C_NFD], 4
    jae .drop
    push rbx                    ; la richiesta passa a chi ha copiato, col file
    mov rbx, rax
    mov ecx, [rbx + C_NFD]
    mov [rbx + C_FDS + rcx*8], r13
    inc dword [rbx + C_NFD]
    EVENT_BEGIN dword [sel_source], 1
    call ev_str
    call ev_end
    mov rdi, [rbx + C_SOCK]
    call sock_wake
    pop rbx
    ret
.drop:
    mov rdi, r13
    jmp file_put
.destroy:
    mov esi, r12d
    jmp obj_del
.ret:
    ret

; ============================================================================
;  Dal compositore ai programmi: puntatore, tastiera, chiusura, quadri
; ============================================================================
; INPUT_BEGIN campo, uscita: rbx = programma della finestra rdi, r13d = id della
; superficie; poi, fino a INPUT_END, il corpo si ripete per ogni wl_pointer (o
; wl_keyboard) del programma con r12d = id e r14d = versione. Salva rbx, rbp,
; r12-r15: rbp e' libero per il corpo (es. il numero di serie, uguale per tutti).
%macro INPUT_BEGIN 2
  %push input
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rbx, [rdi + W_CLIENT]
    test rbx, rbx
    jz %2
    mov rax, [rdi + W_SURF]
    mov r13d, [rax + SU_ID]
    xor r15d, r15d
%$l:
    cmp r15d, NINPUT
    jae %$end
    mov r12d, [rbx + %1 + r15*4]
    inc r15d
    test r12d, r12d
    jz %$l
    cmp dword [input_only], 0
    je %$ok
    cmp [input_only], r12d
    jne %$l
%$ok:
    push rax
    mov eax, r12d
    shl eax, 4
    add rax, [rbx + C_OBJS]
    mov r14d, [rax + O_VER]
    pop rax
%endmacro
%macro INPUT_END 0
    jmp %$l
%$end:
    mov rdi, [rbx + C_SOCK]
    call sock_wake
  %pop
%endmacro
%macro WAKE 0                  ; sveglia chi aspetta eventi dal programma rbx
    mov rdi, [rbx + C_SOCK]
    call sock_wake
%endmacro
%macro INPUT_RET 0
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
%endmacro

ptr_frame:
    cmp r14d, 5
    jb .ret
    EVENT r12d, 5
.ret:
    ret

; wl_ptr_enter: rdi = finestra, esi/edx = posizione nel contenuto
wl_ptr_enter:
    shl esi, 8
    shl edx, 8
    call next_serial
    mov ebp, eax
    INPUT_BEGIN C_PTRS, .out
    EVENT r12d, 0, ebp, r13d, esi, edx
    call ptr_frame
    INPUT_END
.out:
    INPUT_RET

wl_ptr_leave:
    call next_serial
    mov ebp, eax
    INPUT_BEGIN C_PTRS, .out
    EVENT r12d, 1, ebp, r13d
    call ptr_frame
    INPUT_END
.out:
    INPUT_RET

wl_ptr_motion:
    shl esi, 8
    shl edx, 8
    call now_ms
    mov ebp, eax
    INPUT_BEGIN C_PTRS, .out
    cmp qword [rbx + C_OLEN], OUTSZ / 2     ; programma indietro: i movimenti
    ja .out                                 ; si possono saltare
    EVENT r12d, 2, ebp, esi, edx
    call ptr_frame
    INPUT_END
.out:
    INPUT_RET

; wl_ptr_button: rdi = finestra, esi = tasto (BTN_*), edx = 1 premuto
wl_ptr_button:
    call now_ms
    mov ecx, eax
    call next_serial
    mov ebp, eax
    INPUT_BEGIN C_PTRS, .out
    EVENT r12d, 3, ebp, ecx, esi, edx
    call ptr_frame
    INPUT_END
.out:
    INPUT_RET

; wl_ptr_axis: rdi = finestra, esi = scatti della rotella (positivo = in basso).
; Uno scatto vale 10 (come Weston); dalla versione 5 anche sorgente e scatti.
wl_ptr_axis:
    call now_ms
    mov ecx, eax
    imul edx, esi, 10 << 8
    INPUT_BEGIN C_PTRS, .out
    cmp r14d, 5
    jb .plain
    EVENT r12d, 6, 0            ; axis_source: rotella
    EVENT r12d, 8, 0, esi       ; axis_discrete: verticale
.plain:
    EVENT r12d, 4, ecx, 0, edx  ; axis: verticale
    call ptr_frame
    INPUT_END
.out:
    INPUT_RET

wl_kbd_enter:
    call next_serial
    mov ebp, eax
    INPUT_BEGIN C_KBDS, .out
    EVENT_BEGIN r12d, 1, ebp, r13d
    xor eax, eax
    call ev_u32                 ; nessun tasto gia' premuto
    call ev_end
    EVENT r12d, 4, ebp, dword [kmods], 0, dword [klock], 0
    INPUT_END
    call send_selection         ; e cio' che si puo' incollare
    WAKE
.out:
    INPUT_RET

wl_kbd_leave:
    call next_serial
    mov ebp, eax
    INPUT_BEGIN C_KBDS, .out
    EVENT r12d, 2, ebp, r13d
    INPUT_END
.out:
    INPUT_RET

; wl_kbd_key: rdi = finestra, esi = codice evdev, edx = 1 premuto
wl_kbd_key:
    call now_ms
    mov ecx, eax
    call next_serial
    mov ebp, eax
    INPUT_BEGIN C_KBDS, .out
    EVENT r12d, 3, ebp, ecx, esi, edx
    INPUT_END
.out:
    INPUT_RET

wl_kbd_mods:
    call next_serial
    mov ebp, eax
    INPUT_BEGIN C_KBDS, .out
    EVENT r12d, 4, ebp, dword [kmods], 0, dword [klock], 0
    INPUT_END
.out:
    INPUT_RET

; wl_close: rdi = finestra -> il programma decide se chiudersi
wl_close:
    push rbx
    mov rbx, [rdi + W_CLIENT]
    test rbx, rbx
    jz .out
    mov rax, [rdi + W_SURF]
    mov eax, [rax + SU_TOP]
    test eax, eax
    jz .out
    EVENT eax, 1
    mov rdi, [rbx + C_SOCK]
    call sock_wake
.out:
    pop rbx
    ret

; wl_configure: rdi = finestra, esi/edx = dimensione proposta, ecx = 1 mentre
; la si ridimensiona -> il programma ridisegna a quella misura
wl_configure:
    push rbx
    push rbp
    mov rbx, [rdi + W_CLIENT]
    test rbx, rbx
    jz .out
    mov rbp, [rdi + W_SURF]
    test rbp, rbp
    jz .out
    call top_configure
    WAKE
.out:
    pop rbp
    pop rbx
    ret

; wl_toggle_max: rdi = finestra -> massimizzata, o di nuovo com'era
wl_toggle_max:
    test dword [rdi + W_FLAGS], WF_TILED        ; nel tiling il posto lo decide lui
    jnz .r
    push rbx
    push rbp
    mov rbx, [rdi + W_CLIENT]
    test rbx, rbx
    jz .out
    mov rbp, [rdi + W_SURF]
    test rbp, rbp
    jz .out
    cmp dword [rbp + SU_TOP], 0
    je .out
    test dword [rbp + SU_FLAGS], SUF_MAX
    jnz .restore
    or dword [rbp + SU_FLAGS], SUF_MAX
    call win_maximize
    jmp .conf
.restore:
    and dword [rbp + SU_FLAGS], ~SUF_MAX
    call win_restore
.conf:
    xor ecx, ecx
    call top_configure
    WAKE
.out:
    pop rbp
    pop rbx
.r: ret

; ---------------------------------------------------------------- tiling (Super+Alt)
; Le finestre dei programmi (non figlie, con un xdg_toplevel; la console no)
; si dispongono come il layout "dwindle" di Hyprland: la prima (la "master")
; prende tutto lo schermo, ogni altra divide a meta' lo spazio che resta, lungo
; il lato piu' lungo. Ricevono la misura e lo stato "massimizzata" (niente ombre
; ne' angoli tondi). Ripremendo, ognuna torna com'era (W_T*). Nessuna animazione.
; L'ordine e' W_TSEQ: all'accensione la finestra con la tastiera e' la master,
; le altre seguono nell'ordine della pila; chi nasce o torna dal dock va in
; fondo; Super+Invio promuove a master la finestra attiva. Restano fuori (e
; flottanti) dialoghi (set_parent), finestre a misura fissa (min = max) e le
; finestre ridotte a icona.
TILE_GAP equ 4

section .bss
tile_on:    resb 1
tile_hi:    resd 1              ; l'ultimo W_TSEQ dato in fondo
tile_lo:    resd 1              ; l'ultimo dato in cima (Super+Invio)
section .text

; tileable: rdi = finestra -> zf = 0 se si dispone
tileable:
    cmp qword [rdi + W_CLIENT], 0
    je .no
    test dword [rdi + W_FLAGS], WF_CHILD | WF_CONSOLE | WF_MIN
    jnz .no
    mov rax, [rdi + W_SURF]
    test rax, rax
    jz .no
    cmp dword [rax + SU_TOP], 0
    je .no
    cmp dword [rax + SU_ROLE], SR_TOPLEVEL
    jne .no
    cmp qword [rax + SU_TPARENT], 0     ; un dialogo resta flottante
    jne .no
    push rcx
    mov ecx, [rax + SU_MAXW]    ; misura fissa (min = max): flottante
    test ecx, ecx
    jz .free
    cmp ecx, [rax + SU_MINW]
    jne .free
    mov ecx, [rax + SU_MAXH]
    test ecx, ecx
    jz .free
    cmp ecx, [rax + SU_MINH]
    jne .free
    pop rcx
.no:
    xor eax, eax
    ret
.free:
    pop rcx
    or eax, 1                   ; zf = 0
    ret

; tile_save: rdi = finestra -> W_T* = com'e' adesso, e la si segna (in fondo)
tile_save:
    test dword [rdi + W_FLAGS], WF_TILED
    jnz .r
    mov eax, [rdi + W_X]
    mov [rdi + W_TX], eax
    mov eax, [rdi + W_Y]
    mov [rdi + W_TY], eax
    mov eax, [rdi + W_W]
    mov [rdi + W_TW], eax
    mov eax, [rdi + W_H]
    mov [rdi + W_TH], eax
    xor eax, eax
    test dword [rdi + W_FLAGS], WF_MAX
    setnz al
    mov [rdi + W_TMAX], eax
    or dword [rdi + W_FLAGS], WF_TILED
    inc dword [tile_hi]
    mov eax, [tile_hi]
    mov [rdi + W_TSEQ], eax
.r: ret

; wl_tile_toggle: Super+Alt
wl_tile_toggle:
    xor byte [tile_on], 1
    cmp byte [tile_on], 0
    je wl_untile
    push rbx
    mov rdi, [kfocus]           ; la finestra attiva diventa la master
    test rdi, rdi
    jz .rest
    push rdi
    call tileable
    pop rdi
    jz .rest
    call tile_save
.rest:
    mov rbx, [win_list_p]       ; le altre nell'ordine della pila
    mov rbx, [rbx]
.s: test rbx, rbx
    jz .go
    mov rdi, rbx
    call tileable
    jz .n
    mov rdi, rbx
    call tile_save
.n: mov rbx, [rbx + W_NEXT]
    jmp .s
.go:
    pop rbx
    jmp wl_retile

; wl_tile_new: rdi = finestra appena nata, o tornata dal dock -> nel tiling
; anche lei, in fondo
wl_tile_new:
    cmp byte [tile_on], 0
    je .r
    push rdi
    call tileable
    pop rdi
    jz .r
    test dword [rdi + W_FLAGS], WF_TILED
    jz .save
    inc dword [tile_hi]         ; era gia' disposta (prima del dock): in fondo
    mov eax, [tile_hi]
    mov [rdi + W_TSEQ], eax
    jmp wl_retile
.save:
    call tile_save
    jmp wl_retile
.r: ret

; wl_tile_check: rdi = finestra che ha cambiato madre o misure: entra o esce
wl_tile_check:
    cmp byte [tile_on], 0
    je .r
    push rdi
    call tileable
    pop rdi
    jz .out
    test dword [rdi + W_FLAGS], WF_TILED
    jz wl_tile_new
.r: ret
.out:
    test dword [rdi + W_FLAGS], WF_TILED
    jz .r
    test dword [rdi + W_FLAGS], WF_MIN  ; nel dock: ci pensera' al ritorno
    jnz .r
    push r12
    mov r12, rdi
    call untile_one             ; torna com'era, flottante
    pop r12
    jmp wl_retile

; wl_tile_promote: rdi = finestra (Super+Invio) -> diventa la master
global wl_tile_promote
wl_tile_promote:
    cmp byte [tile_on], 0
    je .r
    test rdi, rdi
    jz .r
    test dword [rdi + W_FLAGS], WF_TILED
    jz .r
    test dword [rdi + W_FLAGS], WF_MIN
    jnz .r
    dec dword [tile_lo]
    mov eax, [tile_lo]
    mov [rdi + W_TSEQ], eax
    jmp wl_retile
.r: ret

; tile_next: esi = W_TSEQ dell'ultima disposta -> rax = la seguente (0 = finite)
tile_next:
    xor eax, eax
    mov rdx, [win_list_p]
    mov rdx, [rdx]
.l: test rdx, rdx
    jz .r
    mov ecx, [rdx + W_FLAGS]
    and ecx, WF_TILED | WF_MIN
    cmp ecx, WF_TILED
    jne .n
    mov ecx, [rdx + W_TSEQ]
    cmp ecx, esi
    jle .n
    test rax, rax
    jz .take
    cmp ecx, [rax + W_TSEQ]
    jge .n
.take:
    mov rax, rdx
.n: mov rdx, [rdx + W_NEXT]
    jmp .l
.r: ret

; wl_retile: le finestre segnate (e non ridotte) si dispongono (dwindle), in
; ordine di W_TSEQ
wl_retile:
    cmp byte [tile_on], 0
    je .ret
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    xor ecx, ecx                ; quante
    mov rax, [win_list_p]
    mov rax, [rax]
.c: test rax, rax
    jz .counted
    mov edx, [rax + W_FLAGS]
    and edx, WF_TILED | WF_MIN
    cmp edx, WF_TILED
    jne .cn
    inc ecx
.cn:
    mov rax, [rax + W_NEXT]
    jmp .c
.counted:
    mov [rsp], ecx              ; finestre ancora da disporre
    mov dword [rsp + 4], 0x80000000     ; W_TSEQ dell'ultima disposta
    mov r12d, TILE_GAP          ; lo spazio libero: x, y, larghezza, altezza
    mov r13d, TILE_GAP
    mov r14d, SCR_W - 2 * TILE_GAP
    mov r15d, SCR_H - 2 * TILE_GAP
.w: mov esi, [rsp + 4]
    call tile_next
    test rax, rax
    jz .done
    mov rbx, rax
    mov eax, [rbx + W_TSEQ]
    mov [rsp + 4], eax
    mov edi, r12d               ; l'ultima: tutto lo spazio
    mov esi, r13d
    mov edx, r14d
    mov ecx, r15d
    dec dword [rsp]
    jz .place
    cmp r14d, r15d              ; altrimenti la prima meta', lungo il lato lungo
    jl .vert
    mov edx, r14d
    sub edx, TILE_GAP
    shr edx, 1
    lea eax, [rdx + TILE_GAP]
    add r12d, eax
    sub r14d, eax
    jmp .place
.vert:
    mov ecx, r15d
    sub ecx, TILE_GAP
    shr ecx, 1
    lea eax, [rcx + TILE_GAP]
    add r13d, eax
    sub r15d, eax
.place:
    mov rbp, rbx
    call tile_place
    jmp .w
.done:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
.ret:
    ret

; tile_place: rbp = finestra, edi, esi, edx, ecx = spazio (cornice compresa)
tile_place:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov r12d, edi
    mov r13d, esi
    mov r14d, edx
    mov r15d, ecx
    test dword [rbp + W_FLAGS], WF_NOFRAME
    jnz .geo
    add r12d, BORDER            ; la cornice e il titolo li disegna Frog
    add r13d, TITLE_H + BORDER
    sub r14d, 2 * BORDER
    sub r15d, TITLE_H + 2 * BORDER
.geo:
    mov rdi, rbp
    call win_damage
    and dword [rbp + W_FLAGS], ~WF_MAX
    mov [rbp + W_X], r12d
    mov [rbp + W_Y], r13d
    mov rdi, rbp
    call win_damage
    mov rdi, rbp
    call win_place_children
    mov rbx, [rbp + W_CLIENT]
    mov rax, [rbp + W_SURF]
    mov rbp, rax
    or dword [rbp + SU_FLAGS], SUF_MAX ; per il programma: massimizzata
    mov esi, r14d
    mov edx, r15d
    xor ecx, ecx
    call top_configure
    WAKE
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; wl_untile: Super+Alt di nuovo: ognuna com'era
wl_untile:
    push r12
    mov r12, [win_list_p]
    mov r12, [r12]
.l: test r12, r12
    jz .out
    test dword [r12 + W_FLAGS], WF_TILED
    jz .n
    call untile_one
.n: mov r12, [r12 + W_NEXT]
    jmp .l
.out:
    pop r12
    ret

; untile_one: r12 = finestra disposta -> torna com'era (W_T*)
untile_one:
    push rbx
    push rbp
    and dword [r12 + W_FLAGS], ~WF_TILED
    mov rdi, r12
    call win_damage
    mov eax, [r12 + W_TX]
    mov [r12 + W_X], eax
    mov eax, [r12 + W_TY]
    mov [r12 + W_Y], eax
    mov rbp, [r12 + W_SURF]
    and dword [rbp + SU_FLAGS], ~SUF_MAX
    cmp dword [r12 + W_TMAX], 0
    je .fl
    or dword [r12 + W_FLAGS], WF_MAX
    or dword [rbp + SU_FLAGS], SUF_MAX
.fl:
    mov rdi, r12
    call win_damage
    mov rdi, r12
    call win_place_children
    mov rbx, [r12 + W_CLIENT]
    mov esi, [r12 + W_TW]
    mov edx, [r12 + W_TH]
    xor ecx, ecx
    call top_configure
    WAKE
    pop rbp
    pop rbx
    ret

; wl_popup_done: rdi = finestra di un popup -> "chiuditi"
wl_popup_done:
    push rbx
    mov rbx, [rdi + W_CLIENT]
    test rbx, rbx
    jz .out
    mov rax, [rdi + W_SURF]
    test rax, rax
    jz .out
    mov eax, [rax + SU_POPUP]
    test eax, eax
    jz .out
    EVENT eax, 1
    mov rdi, [rbx + C_SOCK]
    call sock_wake
.out:
    pop rbx
    ret

; wl_frame_tick: i programmi che hanno chiesto "avvisami al prossimo quadro"
; vengono avvisati; quelli morti vengono ripuliti.
wl_frame_tick:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, [client_list]
.c:
    test rbx, rbx
    jz .done
    test dword [rbx + C_FLAGS], CF_DEAD
    jz .alive
    test dword [rbx + C_FLAGS], CF_CLEAN
    jnz .next
    call client_cleanup
    WAKE
    jmp .next
.alive:
    cmp dword [cb_pending], 0
    je .next
    mov r12d, 1
.o:
    cmp r12d, [rbx + C_MAXID]
    ja .woke
    mov eax, r12d
    shl eax, 4
    add rax, [rbx + C_OBJS]
    cmp dword [rax + O_TYPE], T_SURFACE
    jne .on
    mov r13, [rax + O_DATA]
    xor r14d, r14d
.cb:
    cmp r14d, [r13 + SU_NCC]
    jae .cbd
    mov ecx, [r13 + SU_CC + r14*4]
    call now_ms
    EVENT ecx, 0, eax
    EVENT 1, 1, ecx
    inc r14d
    jmp .cb
.cbd:
    mov dword [r13 + SU_NCC], 0
.on:
    inc r12d
    jmp .o
.woke:
    WAKE
.next:
    mov rbx, [rbx + C_NEXT]
    jmp .c
.done:
    mov dword [cb_pending], 0
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
