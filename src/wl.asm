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

NOBJ        equ 512             ; oggetti per programma
OUTSZ       equ 16384           ; eventi in attesa di essere letti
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
C_PTR       equ 176             ; dword: id di wl_pointer (0 = non lo vuole)
C_PTRV      equ 180
C_KBD       equ 184
C_KBDV      equ 188
C_MAXID     equ 192             ; dword: id piu' alto mai usato
C_SIZEOF    equ 200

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
T_COUNT     equ 18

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
serial:     dd 0
cb_pending: dd 0

section .rodata
align 8
handlers:   dq wl_bad, h_display, h_registry, h_compositor, h_shm, h_pool, h_simple
            dq h_surface, h_simple, h_seat, h_pointer, h_simple, h_simple, h_wmbase
            dq h_xdgsurf, h_toplevel, h_decomgr, h_deco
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
NGLOBALS    equ ($ - globals) / 16
            dq 0
g_comp:     db "wl_compositor", 0
g_shm:      db "wl_shm", 0
g_wm:       db "xdg_wm_base", 0
g_seat:     db "wl_seat", 0
g_out:      db "wl_output", 0
g_deco:     db "zxdg_decoration_manager_v1", 0
s_seat0:    db "seat0", 0
s_make:     db "Frog", 0
s_model:    db "schermo", 0
e_request:  db "richiesta non valida", 0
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

section .text
global wl_connect, wl_disconnect, wl_input, wl_out_pop, wl_poll, wl_take_fd, wl_put_fd
global wl_ptr_enter, wl_ptr_leave, wl_ptr_motion, wl_ptr_button
global wl_kbd_enter, wl_kbd_leave, wl_kbd_key, wl_kbd_mods, wl_close, wl_frame_tick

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
    mov eax, esi
    shl eax, 4
    add rax, [rbx + C_OBJS]
    call obj_cleanup
    EVENT 1, 1, r12d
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
    mov rcx, [rbx + C_OBJS]     ; xdg_surface e xdg_toplevel restano orfani
    mov edx, [rbx + C_MAXID]
.ss:
    add rcx, 16
    dec edx
    js .s2
    cmp [rcx + O_DATA], r14
    jne .ss
    mov eax, [rcx + O_TYPE]
    cmp eax, T_XDGSURF
    je .s3
    cmp eax, T_TOPLEVEL
    jne .ss
.s3:
    mov qword [rcx + O_DATA], 0
    jmp .ss
.s2:
    mov rdi, r14
    call kfree
    jmp .out
.toplevel:
    test r14, r14
    jz .out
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
    cmp [rbx + C_PTR], r13d
    jne .out
    mov dword [rbx + C_PTR], 0
    jmp .out
.keyboard:
    cmp [rbx + C_KBD], r13d
    jne .out
    mov dword [rbx + C_KBD], 0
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
    cmp r12d, NOBJ
    jae .badobj
    mov eax, r12d
    shl eax, 4
    add rax, [rbx + C_OBJS]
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
    mov esi, eax
    mov edx, T_INERT
    xor ecx, ecx
    jmp obj_new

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
    test r13d, r13d
    jnz .ret                    ; regioni, scala, trasformazioni: non servono
    mov esi, r12d
    jmp obj_del
.ret:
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
    cmp dword [rbp + SU_PATTACH], 0
    je .noattach
    mov dword [rbp + SU_PATTACH], 0
    mov r13d, [rbp + SU_PEND]
    cmp dword [rbp + SU_TOP], 0
    jne .top
    test r13d, r13d             ; superficie senza ruolo (es. un cursore):
    jz .done                    ; il buffer torna subito indietro
    EVENT r13d, 0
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
    mov eax, [rbp + SU_CUR]
    mov dword [rbp + SU_CUR], 0
    test eax, eax
    jz .done
    EVENT eax, 0
    jmp .done
.map:
    mov esi, r13d
    mov edx, T_BUFFER
    call obj_get
    mov r14, [rax + O_DATA]
    mov r15, [rbp + SU_WIN]
    test r15, r15
    jnz .have
    mov rdi, rbx                ; primo buffer: nasce la finestra
    mov rsi, rbp
    mov edx, [r14 + B_W]
    mov ecx, [r14 + B_H]
    call win_create
    test rax, rax
    jz .done
    mov r15, rax
    mov [rbp + SU_WIN], rax
    lea rsi, [rbp + SU_TITLE]
    lea rdi, [r15 + W_TITLE]
    mov ecx, 8
    rep movsq
    and dword [rbp + SU_FLAGS], ~SUF_DAMAGE     ; tutta da disegnare
    jmp .setbuf
.have:
    mov eax, [r14 + B_W]
    mov ecx, [r14 + B_H]
    cmp eax, [r15 + W_W]
    jne .resize
    cmp ecx, [r15 + W_H]
    je .setbuf
.resize:
    mov rdi, r15
    call win_damage
    mov eax, [r14 + B_W]
    mov [r15 + W_W], eax
    mov eax, [r14 + B_H]
    mov [r15 + W_H], eax
    and dword [rbp + SU_FLAGS], ~SUF_DAMAGE
.setbuf:
    mov rdi, [r15 + W_INODE]    ; la finestra legge dal file del buffer nuovo
    mov rax, [r14 + B_INODE]
    cmp rdi, rax
    je .sameino
    inc qword [rax + I_REFS]
    mov [r15 + W_INODE], rax
    call inode_unref
.sameino:
    mov rax, [r14 + B_OFF]
    mov [r15 + W_OFF], rax
    mov eax, [r14 + B_STRIDE]
    mov [r15 + W_STRIDE], eax
    mov eax, [rbp + SU_CUR]     ; il buffer di prima torna al programma
    mov [rbp + SU_CUR], r13d
    test eax, eax
    jz .dmg
    cmp eax, r13d
    je .dmg
    EVENT eax, 0
.dmg:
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
    call win_damage_rect
.done:
    and dword [rbp + SU_FLAGS], ~SUF_DAMAGE
    cmp dword [rbp + SU_TOP], 0
    je .cret
    test dword [rbp + SU_FLAGS], SUF_CONFIG
    jnz .cret
    or dword [rbp + SU_FLAGS], SUF_CONFIG
    EVENT_BEGIN dword [rbp + SU_TOP], 0, 0, 0   ; "scegli tu la dimensione"
    mov eax, 4
    call ev_u32                 ; stati: un elemento,
    call ev_u32                 ; "attiva" (4)
    call ev_end
    cmp dword [rbp + SU_XDG], 0
    je .cret
    call next_serial
    EVENT dword [rbp + SU_XDG], 0, eax
.cret:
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
    mov [rbx + C_PTR], r13d
    mov [rbx + C_PTRV], ebp
    mov rdi, rbx
    jmp ptr_reenter             ; se il puntatore e' gia' su una sua finestra
.keyboard:
    call arg_u32
    mov r13d, eax
    mov esi, eax
    mov edx, T_KEYBOARD
    xor ecx, ecx
    call obj_new
    mov [rbx + C_KBD], r13d
    mov [rbx + C_KBDV], ebp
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
    jmp wl_kbd_enter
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
    mov rbx, [client_list]
.c:
    test rbx, rbx
    jz .done
    mov r13d, [rbx + C_KBD]
    test r13d, r13d
    jz .n
    call send_keymap
    mov rdi, [rbx + C_SOCK]
    call sock_wake
.n:
    mov rbx, [rbx + C_NEXT]
    jmp .c
.done:
    popfq
    pop r13
    pop rbx
    ret

h_pointer:
    cmp r13d, 1                 ; release (set_cursor: il cursore e' del compositore)
    jne .ret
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
    jmp obj_new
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
    test r13d, r13d
    jnz .ret                    ; geometria e ack_configure: niente da fare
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
    ret
.popup:                         ; i menu a comparsa non ci sono: subito chiuso
    call arg_u32
    mov r13d, eax
    mov esi, eax
    mov edx, T_INERT
    xor ecx, ecx
    call obj_new
    EVENT r13d, 1
.ret:
    ret

h_toplevel:
    mov rbp, [rdi + O_DATA]
    cmp r13d, 2
    je .title
    cmp r13d, 5
    je .move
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
.ret:
    ret

h_decomgr:
    cmp r13d, 1
    je .get
    test r13d, r13d
    jnz .ret
    mov esi, r12d
    jmp obj_del
.get:
    call arg_u32
    mov r13d, eax
    mov esi, eax
    mov edx, T_DECO
    xor ecx, ecx
    call obj_new
    EVENT r13d, 0, 2            ; la cornice la disegna il compositore
.ret:
    ret

h_deco:
    test r13d, r13d
    jz .destroy
    EVENT r12d, 0, 2
    ret
.destroy:
    mov esi, r12d
    jmp obj_del

; ============================================================================
;  Dal compositore ai programmi: puntatore, tastiera, chiusura, quadri
; ============================================================================
%macro INPUT_BEGIN 2            ; campo dell'oggetto, etichetta d'uscita
    push rbx
    push r12
    push r13
    mov rbx, [rdi + W_CLIENT]
    test rbx, rbx
    jz %2
    mov r12d, [rbx + %1]
    test r12d, r12d
    jz %2
    mov rax, [rdi + W_SURF]
    mov r13d, [rax + SU_ID]
%endmacro
%macro INPUT_END 0
    mov rdi, [rbx + C_SOCK]
    call sock_wake
%endmacro

ptr_frame:
    cmp dword [rbx + C_PTRV], 5
    jb .ret
    EVENT r12d, 5
.ret:
    ret

; wl_ptr_enter: rdi = finestra, esi/edx = posizione nel contenuto
wl_ptr_enter:
    INPUT_BEGIN C_PTR, .out
    shl esi, 8
    shl edx, 8
    call next_serial
    EVENT r12d, 0, eax, r13d, esi, edx
    call ptr_frame
    INPUT_END
.out:
    pop r13
    pop r12
    pop rbx
    ret

wl_ptr_leave:
    INPUT_BEGIN C_PTR, .out
    call next_serial
    EVENT r12d, 1, eax, r13d
    call ptr_frame
    INPUT_END
.out:
    pop r13
    pop r12
    pop rbx
    ret

wl_ptr_motion:
    INPUT_BEGIN C_PTR, .out
    cmp qword [rbx + C_OLEN], OUTSZ / 2     ; programma indietro: i movimenti
    ja .out                                 ; si possono saltare
    shl esi, 8
    shl edx, 8
    call now_ms
    EVENT r12d, 2, eax, esi, edx
    call ptr_frame
    INPUT_END
.out:
    pop r13
    pop r12
    pop rbx
    ret

; wl_ptr_button: rdi = finestra, esi = tasto (BTN_*), edx = 1 premuto
wl_ptr_button:
    INPUT_BEGIN C_PTR, .out
    call now_ms
    mov ecx, eax
    call next_serial
    EVENT r12d, 3, eax, ecx, esi, edx
    call ptr_frame
    INPUT_END
.out:
    pop r13
    pop r12
    pop rbx
    ret

wl_kbd_enter:
    INPUT_BEGIN C_KBD, .out
    call next_serial
    EVENT_BEGIN r12d, 1, eax, r13d
    xor eax, eax
    call ev_u32                 ; nessun tasto gia' premuto
    call ev_end
    call next_serial
    EVENT r12d, 4, eax, dword [kmods], 0, dword [klock], 0
    INPUT_END
.out:
    pop r13
    pop r12
    pop rbx
    ret

wl_kbd_leave:
    INPUT_BEGIN C_KBD, .out
    call next_serial
    EVENT r12d, 2, eax, r13d
    INPUT_END
.out:
    pop r13
    pop r12
    pop rbx
    ret

; wl_kbd_key: rdi = finestra, esi = codice evdev, edx = 1 premuto
wl_kbd_key:
    INPUT_BEGIN C_KBD, .out
    call now_ms
    mov ecx, eax
    call next_serial
    EVENT r12d, 3, eax, ecx, esi, edx
    INPUT_END
.out:
    pop r13
    pop r12
    pop rbx
    ret

wl_kbd_mods:
    INPUT_BEGIN C_KBD, .out
    call next_serial
    EVENT r12d, 4, eax, dword [kmods], 0, dword [klock], 0
    INPUT_END
.out:
    pop r13
    pop r12
    pop rbx
    ret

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
    INPUT_END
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
    INPUT_END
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
    INPUT_END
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
