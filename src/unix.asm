; =============================================================================
;  Frog OS - unix.asm: socket AF_UNIX
;    - tra processi: SOCK_STREAM (bind, listen, accept, connect) e SOCK_DGRAM,
;      socketpair, nomi sul filesystem e nomi astratti, file che viaggiano
;      con SCM_RIGHTS, SO_PEERCRED
;    - verso il compositore: connect a un percorso che finisce con
;      "wayland-0", se nessun processo ascolta li', collega al compositore
;      del kernel (wl.asm)
;  Uno stream e' un anello di 32 KiB per verso, creato alla connessione; chi
;  scrive copia direttamente nell'anello di chi legge. I nomi sul filesystem
;  si riconoscono dall'inode, non dal testo del percorso.
;  Il socket (net.inc) e' di tipo SOCK_UNIX e S_RXBUF punta al "capo" (U_*).
; =============================================================================
bits 64
%include "vfs.inc"
%include "net.inc"
%include "task.inc"

extern fd_socket, fd_get, fd_alloc, fd_cloexec, file_put, copy_from_user, copy_to_user
extern sock_block, sock_wake, sock_alloc, sock_file, sock_list, kmalloc, kfree
extern cur_task, do_kill, resolve_path, mknod_user, inode_put
extern wl_connect, wl_disconnect, wl_input, wl_out_pop, wl_poll, wl_take_fd, wl_put_fd

MSG_PEEK         equ 2
MSG_DONTWAIT     equ 0x40
MSG_NOSIGNAL     equ 0x4000
MSG_CMSG_CLOEXEC equ 0x40000000
SIGPIPE     equ 13
AT_FDCWD    equ -100
UX_CHUNK    equ 4096
UBUF        equ 32768           ; anello di uno stream
DGRAM_MAX   equ 65536           ; byte in coda a un socket a messaggi
NFDQ        equ 64              ; file in viaggio per capo (Firefox ne manda 13 in un messaggio)
POLLIN      equ 1
POLLOUT     equ 4
POLLERR     equ 8
POLLHUP     equ 0x10

; --- un capo ------------------------------------------------------------------
U_KIND      equ 0               ; dword: UK_*
U_TYPE      equ 4               ; dword: SOCK_STREAM / SOCK_DGRAM
U_SOCK      equ 8
U_PEER      equ 16              ; l'altro capo (0 = non c'e' o ha chiuso)
U_WL        equ 24              ; programma Wayland (UK_WL)
U_BUF       equ 32              ; anello dei byte da leggere
U_HEAD      equ 40
U_LEN       equ 48
U_FLAGS     equ 56              ; dword: UF_*
U_NFD       equ 60              ; dword: file in viaggio
U_RSEQ      equ 64              ; byte letti da sempre
U_WSEQ      equ 72              ; byte arrivati da sempre
U_INODE     equ 80              ; nodo sul filesystem (riferimento tenuto)
U_ANAME     equ 88              ; nome astratto
U_ALEN      equ 96
U_ACCQ      equ 104             ; (in ascolto) connessioni da accettare
U_QNEXT     equ 112
U_NPEND     equ 120             ; dword
U_BACKLOG   equ 124             ; dword
U_PID       equ 128             ; chi l'ha creato (SO_PEERCRED)
U_UID       equ 132
U_GID       equ 136
U_MSGS      equ 144             ; (messaggi) coda
U_MTAIL     equ 152
U_MBYTES    equ 160
U_BNEXT     equ 168             ; lista dei capi con un nome
U_FDS       equ 176             ; NFDQ x (posizione nello stream, file)
U_PLEN      equ U_FDS + NFDQ * 16   ; dword: indirizzo dato a bind
U_PATH      equ U_PLEN + 4      ; 110 byte
U_SIZEOF    equ (U_PATH + 110 + 7) & ~7

UK_NONE     equ 0
UK_WL       equ 1
UK_CONN     equ 2
UK_LISTEN   equ 3
UF_EOF      equ 1               ; l'altro capo ha chiuso (o non scrivera' piu')
UF_WSHUT    equ 2               ; shutdown(SHUT_WR) fatto da questo capo
UF_BOUND    equ 4

; --- messaggio di un socket SOCK_DGRAM ------------------------------------------
M_NEXT      equ 0
M_LEN       equ 8
M_NFD       equ 16
M_FILES     equ 24              ; 4 file
M_DATA      equ 56

section .data
bound_list: dq 0

section .rodata
s_wayland:  db "wayland-0", 0
WL_NAMELEN  equ 9

section .bss
ux_buf:     resb UX_CHUNK       ; appoggio tra la memoria dell'utente e gli anelli
ux_mfds:    resq NFDQ           ; file da consegnare con la recvmsg in corso
ux_mnfd:    resd 1
ux_stop:    resb 1
            resb 3
ux_path:    resb 128 + 4096 + 8

section .text
global is_unix, ux_socket, ux_socketpair, ux_bind, ux_listen, ux_accept, ux_connect
global ux_sendmsg, ux_recvmsg, ux_sendto, ux_recvfrom, ux_read, ux_write, ux_poll
global ux_release, ux_shutdown, ux_getname, ux_getsockopt, ux_setsockopt

; is_unix: rdi = fd -> eax = 1 se e' un socket Unix. Tiene i registri degli
; argomenti: le chiamate di sistema dei socket lo usano prima di ogni altra cosa.
is_unix:
    push rdx
    push rcx
    call fd_socket
    mov eax, 0
    jc .out
    cmp dword [rdx + S_TYPE], SOCK_UNIX
    sete al
.out:
    pop rcx
    pop rdx
    ret

; ============================================================================
;  Capi
; ============================================================================
; ep_new: esi = tipo -> rax = socket con un capo nuovo (0 = niente memoria)
ep_new:
    push rbx
    push r12
    mov r12d, esi
    mov edi, SOCK_UNIX
    call sock_alloc
    test rax, rax
    jz .out
    mov rbx, rax
    mov edi, U_SIZEOF
    call kmalloc
    test rax, rax
    jz .nomem
    mov rdx, rax
    mov rdi, rax
    xor eax, eax
    mov ecx, U_SIZEOF / 8
    rep stosq
    mov [rdx + U_TYPE], r12d
    mov [rdx + U_SOCK], rbx
    mov rcx, [cur_task]
    mov rax, [rcx + T_TGID]
    mov [rdx + U_PID], eax
    mov eax, [rcx + T_EUID]
    mov [rdx + U_UID], eax
    mov eax, [rcx + T_EGID]
    mov [rdx + U_GID], eax
    mov [rbx + S_RXBUF], rdx
    mov rax, rbx
    jmp .out
.nomem:
    or dword [rbx + S_FLAGS], SF_DEAD   ; lo raccoglie il battito della rete
    xor eax, eax
.out:
    pop r12
    pop rbx
    ret

; ep_ring: rdi = capo -> ha il suo anello (CF = niente memoria)
ep_ring:
    cmp qword [rdi + U_BUF], 0
    jne .ok
    push rdi
    mov edi, UBUF
    call kmalloc
    pop rdi
    test rax, rax
    jz .fail
    mov [rdi + U_BUF], rax
.ok:
    clc
    ret
.fail:
    stc
    ret

; ep_free: rdi = capo senza piu' socket -> memoria e file in viaggio liberati
ep_free:
    push rbx
    push r12
    mov rbx, rdi
    mov r12d, [rbx + U_NFD]
.fd:
    dec r12d
    js .msgs
    mov eax, r12d
    shl eax, 4
    mov rdi, [rbx + U_FDS + rax + 8]
    call file_put
    jmp .fd
.msgs:
    mov r12, [rbx + U_MSGS]
.m:
    test r12, r12
    jz .rest
    mov rdi, r12
    mov r12, [r12 + M_NEXT]
    call msg_free
    jmp .m
.rest:
    mov rdi, [rbx + U_BUF]
    test rdi, rdi
    jz .a
    call kfree
.a:
    mov rdi, [rbx + U_ANAME]
    test rdi, rdi
    jz .b
    call kfree
.b:
    mov rdi, [rbx + U_INODE]
    test rdi, rdi
    jz .c
    dec qword [rdi + I_REFS]
    call inode_put
.c:
    mov rdi, rbx
    call kfree
    pop r12
    pop rbx
    ret

msg_free:                       ; rdi = messaggio (con i suoi file)
    push rbx
    push r12
    mov rbx, rdi
    mov r12d, [rbx + M_NFD]
.f:
    dec r12d
    js .done
    mov rdi, [rbx + M_FILES + r12*8]
    call file_put
    jmp .f
.done:
    mov rdi, rbx
    call kfree
    pop r12
    pop rbx
    ret

; ux_release: rbx = socket che si chiude (interrupt disabilitati)
ux_release:
    push r12
    push r13
    mov r12, [rbx + S_RXBUF]
    test r12, r12
    jz .out
    mov qword [rbx + S_RXBUF], 0
    cmp dword [r12 + U_KIND], UK_WL
    jne .nowl
    mov rdi, [r12 + U_WL]
    call wl_disconnect
.nowl:
    mov rax, bound_list         ; via dalla lista dei nomi
.ub:
    mov rcx, [rax]
    test rcx, rcx
    jz .peers
    cmp rcx, r12
    je .ucut
    lea rax, [rcx + U_BNEXT]
    jmp .ub
.ucut:
    mov rcx, [r12 + U_BNEXT]
    mov [rax], rcx
.peers:                         ; chi era collegato a questo capo lo perde
    mov r13, [sock_list]
.p:
    test r13, r13
    jz .pend
    cmp dword [r13 + S_TYPE], SOCK_UNIX
    jne .pn
    mov rax, [r13 + S_RXBUF]
    test rax, rax
    jz .pn
    cmp [rax + U_PEER], r12
    jne .pn
    mov qword [rax + U_PEER], 0
    or dword [rax + U_FLAGS], UF_EOF
    mov rdi, r13
    call sock_wake
.pn:
    mov r13, [r13 + S_NEXT]
    jmp .p
.pend:                          ; connessioni mai accettate
    mov r13, [r12 + U_ACCQ]
.q:
    test r13, r13
    jz .free
    mov rdi, r13
    mov r13, [r13 + U_QNEXT]
    mov rax, [rdi + U_PEER]
    test rax, rax
    jz .q1
    mov qword [rax + U_PEER], 0
    or dword [rax + U_FLAGS], UF_EOF
    push rdi
    mov rdi, [rax + U_SOCK]
    call sock_wake
    pop rdi
.q1:
    mov rax, [rdi + U_SOCK]
    mov qword [rax + S_RXBUF], 0
    or dword [rax + S_FLAGS], SF_DEAD
    call ep_free
    jmp .q
.free:
    mov rdi, r12
    call ep_free
.out:
    pop r13
    pop r12
    ret

; ============================================================================
;  socket, socketpair
; ============================================================================
; socket(AF_UNIX, tipo, 0): esi = tipo con i flag
ux_socket:
    mov eax, esi
    and eax, 0xF
    cmp eax, SOCK_STREAM
    je .ok
    cmp eax, SOCK_DGRAM
    je .ok
    mov rax, -ESOCKTNOSUPPORT
    ret
.ok:
    push rbx
    push r12
    mov r12d, esi
    mov esi, eax
    call ep_new
    test rax, rax
    jz .nomem
    mov rbx, rax
    mov esi, r12d
    call sock_file
    jmp .out
.nomem:
    mov rax, -ENOMEM
.out:
    pop r12
    pop rbx
    ret

; socketpair(dominio, tipo, protocollo, int sv[2])
ux_socketpair:
    cmp edi, 1
    jne .eaf
    mov eax, esi
    and eax, 0xF
    cmp eax, SOCK_STREAM
    je .ok
    cmp eax, SOCK_DGRAM
    je .ok
    cmp eax, 5                  ; SOCK_SEQPACKET: come i messaggi
    jne .etype
    mov eax, SOCK_DGRAM
.ok:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 16
    mov r12d, esi
    mov r13d, eax
    mov r14, rcx
    mov esi, eax
    call ep_new
    test rax, rax
    jz .nomem
    mov rbx, rax
    mov esi, r13d
    call ep_new
    test rax, rax
    jz .nomem1
    mov r15, rax
    mov rdi, [rbx + S_RXBUF]
    mov rsi, [r15 + S_RXBUF]
    mov [rdi + U_PEER], rsi
    mov [rsi + U_PEER], rdi
    cmp r13d, SOCK_STREAM
    jne .files
    mov dword [rdi + U_KIND], UK_CONN
    mov dword [rsi + U_KIND], UK_CONN
    call ep_ring
    jc .nomem2
    mov rdi, [r15 + S_RXBUF]
    call ep_ring
    jc .nomem2
.files:
    mov esi, r12d
    call sock_file              ; rbx
    test rax, rax
    js .fail1
    mov [rsp], eax
    xchg rbx, r15
    mov esi, r12d
    call sock_file
    test rax, rax
    js .out                     ; il primo resta aperto: lo chiudera' il processo
    mov [rsp + 4], eax
    mov rdi, r14
    mov rsi, rsp
    mov edx, 8
    call copy_to_user
    jmp .out
.nomem2:
    pushfq
    cli
    xchg rbx, r15
    call ux_release
    or dword [rbx + S_FLAGS], SF_DEAD
    xchg rbx, r15
    popfq
.nomem1:
    pushfq
    cli
    call ux_release
    or dword [rbx + S_FLAGS], SF_DEAD
    popfq
.nomem:
    mov rax, -ENOMEM
    jmp .out
.fail1:
    push rax
    pushfq
    cli
    mov rbx, r15
    call ux_release
    or dword [rbx + S_FLAGS], SF_DEAD
    popfq
    pop rax
.out:
    add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.eaf:
    mov rax, -EAFNOSUPPORT
    ret
.etype:
    mov rax, -ESOCKTNOSUPPORT
    ret

; ============================================================================
;  Nomi: bind, e la ricerca di chi ascolta
; ============================================================================
; get_addr: r12 = sockaddr dell'utente, r13d = lunghezza -> copia in ux_path
; (terminata da 0); rax = 0 / -errno. Famiglia controllata.
get_addr:
    mov rax, -EINVAL
    cmp r13d, 3
    jb .ret
    cmp r13d, 110
    ja .ret
    mov rdi, ux_path
    mov rsi, r12
    mov edx, r13d
    call copy_from_user
    test rax, rax
    jnz .ret
    mov byte [ux_path + r13], 0
    mov rax, -EAFNOSUPPORT
    cmp word [ux_path], 1
    jne .ret
    xor eax, eax
.ret:
    ret

; find_abstract: nome in ux_path+2, lungo r13d-2 -> rax = capo o 0
find_abstract:
    mov rax, [bound_list]
    lea edx, [r13 - 2]
.l:
    test rax, rax
    jz .ret
    cmp qword [rax + U_ANAME], 0
    je .n
    cmp [rax + U_ALEN], rdx
    jne .n
    mov rsi, [rax + U_ANAME]
    mov rdi, ux_path + 2
    mov ecx, edx
    repe cmpsb
    je .ret
.n:
    mov rax, [rax + U_BNEXT]
    jmp .l
.ret:
    ret

; find_peer: r12/r13d = indirizzo dell'utente -> rax = capo con quel nome,
; 0 = e' il compositore (wayland-0 senza nessuno in ascolto), o -errno
find_peer:
    call get_addr
    test rax, rax
    jnz .ret
    cmp byte [ux_path + 2], 0
    jne .path
    call find_abstract
    test rax, rax
    jnz .ret
    mov rax, -ECONNREFUSED
    ret
.path:
    mov edi, AT_FDCWD
    lea rsi, [r12 + 2]
    mov edx, NF_FOLLOW
    mov rcx, ux_path + 128
    call resolve_path
    mov r8, -ECONNREFUSED
    cmp rax, -4095
    jb .have
    mov r8, rax                 ; il nome non c'e' (ENOENT...)
    jmp .none
.have:
    mov rdx, rax
    mov rax, [bound_list]
.l:
    test rax, rax
    jz .none
    cmp [rax + U_INODE], rdx
    je .ret
    mov rax, [rax + U_BNEXT]
    jmp .l
.none:                          ; nessun processo ascolta: forse e' il compositore
    mov rdi, ux_path + 2
    mov rsi, rdi
.scan:
    mov al, [rdi]
    test al, al
    jz .cmp
    inc rdi
    cmp al, '/'
    jne .scan
    mov rsi, rdi
    jmp .scan
.cmp:
    mov rdi, s_wayland
    mov ecx, WL_NAMELEN + 1
    repe cmpsb
    mov rax, r8
    jne .ret
    xor eax, eax
.ret:
    ret

; bind(fd, sockaddr_un, len)
ux_bind:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rsi
    mov r13d, edx
    call fd_socket
    jc .out
    mov rbx, [rdx + S_RXBUF]
    mov rax, -EINVAL
    test rbx, rbx
    jz .out
    test dword [rbx + U_FLAGS], UF_BOUND
    jnz .out
    call get_addr
    test rax, rax
    jnz .out
    cmp byte [ux_path + 2], 0
    jne .path
    call find_abstract          ; nome astratto: vive solo nel kernel
    test rax, rax
    mov rax, -EADDRINUSE
    jnz .out
    lea edi, [r13 - 2]
    mov r14d, edi
    add edi, 8
    call kmalloc
    test rax, rax
    jz .nomem
    mov [rbx + U_ANAME], rax
    mov [rbx + U_ALEN], r14
    mov rdi, rax
    mov rsi, ux_path + 2
    mov ecx, r14d
    rep movsb
    jmp .bound
.path:
    mov edi, AT_FDCWD           ; nome sul filesystem: un nodo di tipo socket
    lea rsi, [r12 + 2]
    mov edx, S_IFSOCK | 0o777
    call mknod_user
    cmp rax, -EEXIST
    jne .p1
    mov rax, -EADDRINUSE
.p1:
    cmp rax, -4095
    jae .out
    inc qword [rax + I_REFS]
    mov [rbx + U_INODE], rax
.bound:
    mov [rbx + U_PLEN], r13d
    lea rdi, [rbx + U_PATH]
    mov rsi, r12
    mov edx, r13d
    call copy_from_user
    or dword [rbx + U_FLAGS], UF_BOUND
    pushfq
    cli
    mov rax, [bound_list]
    mov [rbx + U_BNEXT], rax
    mov [bound_list], rbx
    popfq
    xor eax, eax
    jmp .out
.nomem:
    mov rax, -ENOMEM
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; listen(fd, backlog)
ux_listen:
    push rsi
    call fd_socket
    pop rsi
    jc .ret
    mov rdx, [rdx + S_RXBUF]
    mov rax, -EINVAL
    test rdx, rdx
    jz .ret
    cmp dword [rdx + U_TYPE], SOCK_STREAM
    jne .ret
    test dword [rdx + U_FLAGS], UF_BOUND
    jz .ret
    cmp dword [rdx + U_KIND], UK_LISTEN
    je .set
    cmp dword [rdx + U_KIND], UK_NONE
    jne .ret
.set:
    mov dword [rdx + U_KIND], UK_LISTEN
    cmp esi, 4
    jge .b
    mov esi, 4
.b:
    mov [rdx + U_BACKLOG], esi
    xor eax, eax
.ret:
    ret

; connect(fd, sockaddr_un, len)
ux_connect:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rsi
    mov r13d, edx
    call fd_socket
    jc .out
    mov r15, rdx
    mov rbx, [rdx + S_RXBUF]
    mov rax, -EINVAL
    test rbx, rbx
    jz .out
    mov rax, -EISCONN
    cmp dword [rbx + U_KIND], UK_NONE
    jne .out
    call find_peer
    cmp rax, -4095
    jae .out
    test rax, rax
    jnz .process
    mov rax, -ECONNREFUSED      ; il compositore: solo stream
    cmp dword [rbx + U_TYPE], SOCK_STREAM
    jne .out
    mov rdi, r15
    call wl_connect             ; -> rax = programma o -errno
    cmp rax, -4095
    jae .out
    mov [rbx + U_WL], rax
    mov dword [rbx + U_KIND], UK_WL
    xor eax, eax
    jmp .out
.process:
    mov r14, rax                ; il capo con quel nome
    mov eax, [rbx + U_TYPE]
    cmp eax, [r14 + U_TYPE]
    mov rax, -EPROTOTYPE
    jne .out
    cmp dword [rbx + U_TYPE], SOCK_DGRAM
    jne .stream
    mov [rbx + U_PEER], r14     ; a messaggi: solo il destinatario di default
    xor eax, eax
    jmp .out
.stream:
    mov rax, -ECONNREFUSED
    cmp dword [r14 + U_KIND], UK_LISTEN
    jne .out
    mov eax, [r14 + U_NPEND]
    cmp eax, [r14 + U_BACKLOG]
    jae .out
    mov esi, SOCK_STREAM        ; il capo che accept consegnera' al server
    call ep_new
    test rax, rax
    jz .nomem
    mov r13, [rax + S_RXBUF]
    mov rdi, r13
    call ep_ring
    jc .nomem1
    mov rdi, rbx
    call ep_ring
    jc .nomem1
    pushfq
    cli
    mov eax, [r14 + U_PID]      ; le credenziali che vedra' il cliente
    mov [r13 + U_PID], eax
    mov eax, [r14 + U_UID]
    mov [r13 + U_UID], eax
    mov eax, [r14 + U_GID]
    mov [r13 + U_GID], eax
    mov [r13 + U_PEER], rbx
    mov [rbx + U_PEER], r13
    mov dword [r13 + U_KIND], UK_CONN
    mov dword [rbx + U_KIND], UK_CONN
    mov qword [r13 + U_QNEXT], 0
    lea rax, [r14 + U_ACCQ]     ; in fondo alla coda
.tail:
    mov rcx, [rax]
    test rcx, rcx
    jz .put
    lea rax, [rcx + U_QNEXT]
    jmp .tail
.put:
    mov [rax], r13
    inc dword [r14 + U_NPEND]
    mov rdi, [r14 + U_SOCK]
    call sock_wake
    popfq
    xor eax, eax
    jmp .out
.nomem1:
    pushfq
    cli
    mov rax, [r13 + U_SOCK]
    mov qword [rax + S_RXBUF], 0
    or dword [rax + S_FLAGS], SF_DEAD
    mov rdi, r13
    call ep_free
    popfq
.nomem:
    mov rax, -ENOMEM
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; accept4(fd, addr, addrlen, flag)
ux_accept:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rsi
    mov r13, rdx
    mov r14d, ecx
    call fd_socket
    jc .out
    mov r15, rax
    mov rbx, rdx
    inc qword [r15 + F_REFS]
.l:
    cli
    mov rdx, [rbx + S_RXBUF]
    mov rax, -EINVAL
    test rdx, rdx
    jz .fail
    cmp dword [rdx + U_KIND], UK_LISTEN
    jne .fail
    mov rax, [rdx + U_ACCQ]
    test rax, rax
    jnz .got
    mov rax, -EAGAIN
    test dword [r15 + F_FLAGS], O_NONBLOCK
    jnz .fail
    xor ecx, ecx
    call sock_block
    test rax, rax
    jz .l
.fail:
    sti
    jmp .done
.got:
    mov rcx, [rax + U_QNEXT]
    mov [rdx + U_ACCQ], rcx
    dec dword [rdx + U_NPEND]
    sti
    push rbx
    mov rbx, [rax + U_SOCK]
    mov esi, r14d
    call sock_file
    pop rbx
    test rax, rax
    js .done
    test r12, r12               ; l'indirizzo di chi si collega: senza nome
    jz .done
    test r13, r13
    jz .done
    push rax
    sub rsp, 16
    mov word [rsp], 1
    mov dword [rsp + 8], 2
    mov rdi, r12
    mov rsi, rsp
    mov edx, 2
    call copy_to_user
    mov rdi, r13
    lea rsi, [rsp + 8]
    mov edx, 4
    call copy_to_user
    add rsp, 16
    pop rax
.done:
    push rax
    mov rdi, r15
    call file_put
    pop rax
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  Dati
; ============================================================================
; send_data: rbx = socket, r15 = file, r12 = dati dell'utente, r13 = byte,
; r14d = flag -> rax. (I messaggi con destinatario esplicito: send_dgram.)
send_data:
    push rbp
    xor ebp, ebp
    mov rdi, [rbx + S_RXBUF]
    mov rax, -ENOTCONN
    test rdi, rdi
    jz .out
    cmp dword [rdi + U_TYPE], SOCK_DGRAM
    jne .l
    mov rsi, [rdi + U_PEER]
    test rsi, rsi
    jz .out
    pop rbp
    jmp send_dgram
.l:
    mov rdi, [rbx + S_RXBUF]
    mov rax, -ENOTCONN
    cmp dword [rdi + U_KIND], UK_WL
    je .wl
    cmp dword [rdi + U_KIND], UK_CONN
    jne .err
    mov rdx, r13
    sub rdx, rbp
    jz .done
    cmp rdx, UX_CHUNK
    jbe .n
    mov edx, UX_CHUNK
.n:
    cli
    mov rsi, [rdi + U_PEER]
    test rsi, rsi
    jz .pipe
    test dword [rdi + U_FLAGS], UF_WSHUT
    jnz .pipe
    mov rax, UBUF
    sub rax, [rsi + U_LEN]
    jnz .room
    test rbp, rbp               ; pieno: aspetta che l'altro legga
    jz .wait
    test r14d, MSG_DONTWAIT
    jnz .sdone
    test dword [r15 + F_FLAGS], O_NONBLOCK
    jnz .sdone
.wait:
    mov rax, -EAGAIN
    test r14d, MSG_DONTWAIT
    jnz .serr
    test dword [r15 + F_FLAGS], O_NONBLOCK
    jnz .serr
    xor ecx, ecx
    call sock_block
    sti
    test rax, rax
    jz .l
    jmp .err
.room:
    sti
    cmp rdx, rax
    jbe .copy
    mov rdx, rax
.copy:
    push rdx
    mov rdi, ux_buf
    lea rsi, [r12 + rbp]
    call copy_from_user
    pop rdx
    test rax, rax
    jnz .err
    cli
    mov rdi, [rbx + S_RXBUF]
    mov rsi, [rdi + U_PEER]
    test rsi, rsi
    jz .pipe
    add rbp, rdx
    mov rdi, [rsi + U_HEAD]     ; in coda all'anello di chi legge
    add rdi, [rsi + U_LEN]
    and edi, UBUF - 1
    add [rsi + U_LEN], rdx
    add [rsi + U_WSEQ], rdx
    mov ecx, UBUF
    sub ecx, edi
    cmp rcx, rdx
    jbe .w
    mov rcx, rdx
.w:
    sub rdx, rcx
    add rdi, [rsi + U_BUF]
    push rsi
    mov rsi, ux_buf
    rep movsb
    mov rcx, rdx
    mov rdx, [rsp]
    mov rdi, [rdx + U_BUF]
    rep movsb
    pop rsi
    mov rdi, [rsi + U_SOCK]
    call sock_wake
    sti
    jmp .l
.wl:
    mov rax, -EPIPE
    mov rsi, [rdi + U_WL]
    test dword [rsi + 48], 1    ; C_FLAGS & CF_DEAD (wl.asm)
    jnz .err
    mov rdx, r13
    sub rdx, rbp
    jz .done
    cmp rdx, UX_CHUNK
    jbe .wn
    mov edx, UX_CHUNK
.wn:
    push rdx
    mov rdi, ux_buf
    lea rsi, [r12 + rbp]
    call copy_from_user
    pop rdx
    test rax, rax
    jnz .err
    add rbp, rdx
    pushfq
    cli
    mov rdi, [rbx + S_RXBUF]
    mov rdi, [rdi + U_WL]
    mov rsi, ux_buf
    call wl_input               ; le richieste si eseguono qui, subito
    popfq
    jmp .l
.pipe:
    sti
    test rbp, rbp
    jnz .done
    test r14d, MSG_NOSIGNAL
    jnz .epipe
    mov rdi, [cur_task]
    mov esi, SIGPIPE
    call do_kill
.epipe:
    mov rax, -EPIPE
    jmp .out
.serr:
    sti
.err:
    test rbp, rbp
    jz .out
    jmp .done
.sdone:
    sti
.done:
    mov rax, rbp
.out:
    pop rbp
    ret

; send_dgram: rbx = socket, rsi = capo destinatario, r12 = dati, r13 = byte
; -> rax. I file da allegare stanno in ux_mfds/ux_mnfd (al massimo 4).
send_dgram:
    push rbp
    push r14
    mov r14, rsi
    mov rax, -EMSGSIZE
    cmp r13, 32768
    ja .drop
    lea rdi, [r13 + M_DATA]
    call kmalloc
    test rax, rax
    jz .nomem
    mov rbp, rax
    mov qword [rbp + M_NEXT], 0
    mov [rbp + M_LEN], r13
    mov dword [rbp + M_NFD], 0
    lea rdi, [rbp + M_DATA]
    mov rsi, r12
    mov rdx, r13
    call copy_from_user
    test rax, rax
    jnz .bad
    cli
    mov rax, [r14 + U_MBYTES]
    add rax, r13
    cmp rax, DGRAM_MAX
    ja .full
    mov [r14 + U_MBYTES], rax
    mov ecx, [ux_mnfd]          ; i file viaggiano col messaggio
    cmp ecx, 4
    jbe .nf
    mov ecx, 4
.nf:
    mov [rbp + M_NFD], ecx
    sub [ux_mnfd], ecx
.cf:
    dec ecx
    js .link
    mov rax, [ux_mfds + rcx*8]
    mov [rbp + M_FILES + rcx*8], rax
    jmp .cf
.link:
    mov rax, [r14 + U_MTAIL]
    test rax, rax
    jz .first
    mov [rax + M_NEXT], rbp
    jmp .tail
.first:
    mov [r14 + U_MSGS], rbp
.tail:
    mov [r14 + U_MTAIL], rbp
    mov rdi, [r14 + U_SOCK]
    call sock_wake
    sti
    mov rax, r13
    jmp .drop
.full:
    sti
    mov rax, -EAGAIN
.bad:
    push rax
    mov rdi, rbp
    call kfree
    pop rax
    jmp .drop
.nomem:
    mov rax, -ENOMEM
.drop:
    push rax
    call drop_mfds              ; file non partiti
    pop rax
    pop r14
    pop rbp
    ret

drop_mfds:
    push rbx
    mov ebx, [ux_mnfd]
    mov dword [ux_mnfd], 0
.l:
    dec ebx
    js .out
    mov rdi, [ux_mfds + rbx*8]
    call file_put
    jmp .l
.out:
    pop rbx
    ret

; recv_data: rbx = socket, r15 = file, r12 = buffer dell'utente, r13 = byte,
; r14d = flag -> rax (0 = l'altro capo ha chiuso). Un messaggio SOCK_DGRAM
; lascia i suoi file in ux_mfds.
recv_data:
    push rbp
    xor ebp, ebp
.l:
    cli
    mov rdi, [rbx + S_RXBUF]
    mov rax, -ENOTCONN
    test rdi, rdi
    jz .fail
    cmp dword [rdi + U_TYPE], SOCK_DGRAM
    je .dgram
    cmp dword [rdi + U_KIND], UK_WL
    je .wl
    cmp dword [rdi + U_KIND], UK_CONN
    jne .fail
    mov rdx, [rdi + U_LEN]
    test rdx, rdx
    jnz .data
    test rbp, rbp
    jnz .eof
    test dword [rdi + U_FLAGS], UF_EOF
    jnz .eof
    cmp qword [rdi + U_PEER], 0
    je .eof
.block:
    mov rax, -EAGAIN
    test r14d, MSG_DONTWAIT
    jnz .fail
    test dword [r15 + F_FLAGS], O_NONBLOCK
    jnz .fail
    xor ecx, ecx
    call sock_block
    test rax, rax
    jz .l
.fail:
    sti
    jmp .out
.eof:
    sti
    mov rax, rbp
    jmp .out
.data:
    mov rax, r13
    sub rax, rbp
    jz .eof
    cmp rdx, rax
    jbe .d1
    mov rdx, rax
.d1:
    cmp rdx, UX_CHUNK
    jbe .d2
    mov edx, UX_CHUNK
.d2:
    mov byte [ux_stop], 0       ; mai oltre l'inizio di un messaggio che porta
    xor ecx, ecx                ; dei file: quelli arrivano con i loro byte
.fq:
    cmp ecx, [rdi + U_NFD]
    jae .d4
    mov eax, ecx
    shl eax, 4
    mov rax, [rdi + U_FDS + rax]
    inc ecx
    sub rax, [rdi + U_RSEQ]
    jbe .fq
    cmp rdx, rax
    jb .d4
    mov rdx, rax
    mov byte [ux_stop], 1
.d4:
    push rdx
    mov rsi, [rdi + U_HEAD]     ; dall'anello all'appoggio
    mov ecx, UBUF
    sub rcx, rsi
    cmp rcx, rdx
    jbe .d3
    mov rcx, rdx
.d3:
    sub rdx, rcx
    add rsi, [rdi + U_BUF]
    mov r8, rdi
    mov rdi, ux_buf
    rep movsb
    mov rcx, rdx
    mov rsi, [r8 + U_BUF]
    rep movsb
    pop rdx
    test r14d, MSG_PEEK
    jnz .peek
    sub [r8 + U_LEN], rdx
    add [r8 + U_RSEQ], rdx
    mov rax, [r8 + U_HEAD]
    add rax, rdx
    and eax, UBUF - 1
    mov [r8 + U_HEAD], rax
    mov rdi, [r8 + U_PEER]      ; chi scrive puo' riprendere
    test rdi, rdi
    jz .peek
    push rdx
    mov rdi, [rdi + U_SOCK]
    call sock_wake
    pop rdx
.peek:
    sti
    push rdx
    lea rdi, [r12 + rbp]
    mov rsi, ux_buf
    call copy_to_user
    pop rdx
    test rax, rax
    jnz .out
    add rbp, rdx
    test r14d, MSG_PEEK
    jnz .ret
    cmp byte [ux_stop], 0
    jne .ret
    cmp rbp, r13
    jb .l                       ; c'e' ancora posto: altri byte, se pronti
.ret:
    mov rax, rbp
    jmp .out
.wl:
    mov rdi, [rdi + U_WL]
    call wl_poll
    test eax, 1
    jnz .wdata
    test eax, 2
    jnz .eof
    test rbp, rbp
    jnz .eof
    jmp .block
.wdata:
    mov rdx, r13
    sub rdx, rbp
    jz .eof
    cmp rdx, UX_CHUNK
    jbe .wn
    mov edx, UX_CHUNK
.wn:
    mov rdi, [rbx + S_RXBUF]
    mov rdi, [rdi + U_WL]
    mov rsi, ux_buf
    call wl_out_pop
    sti
    push rax
    lea rdi, [r12 + rbp]
    mov rsi, ux_buf
    mov rdx, rax
    call copy_to_user
    pop rcx
    test rax, rax
    jnz .out
    add rbp, rcx
    cmp rbp, r13
    jb .l
    jmp .ret
.dgram:
    mov rsi, [rdi + U_MSGS]
    test rsi, rsi
    jnz .msg
    test dword [rdi + U_FLAGS], UF_EOF
    jnz .eof
    jmp .block
.msg:
    mov rax, [rsi + M_NEXT]     ; un messaggio intero per volta
    mov [rdi + U_MSGS], rax
    test rax, rax
    jnz .m1
    mov qword [rdi + U_MTAIL], 0
.m1:
    mov rax, [rsi + M_LEN]
    sub [rdi + U_MBYTES], rax
    sti
    mov rbp, rsi
    mov ecx, [rbp + M_NFD]
    mov dword [rbp + M_NFD], 0
    mov [ux_mnfd], ecx
.mf:
    dec ecx
    js .mcopy
    mov rax, [rbp + M_FILES + rcx*8]
    mov [ux_mfds + rcx*8], rax
    jmp .mf
.mcopy:
    mov rdx, [rbp + M_LEN]
    cmp rdx, r13
    jbe .m2
    mov rdx, r13                ; il resto del messaggio si perde, come su Linux
.m2:
    push rdx
    mov rdi, r12
    lea rsi, [rbp + M_DATA]
    call copy_to_user
    mov rdi, rbp
    mov rbp, rax
    call kfree
    pop rax
    test rbp, rbp
    jz .out
    mov rax, rbp
.out:
    pop rbp
    ret

; take_fds: rbx = socket, edx = quanti ne accetta chi legge -> in ux_mfds i
; file arrivati insieme ai byte letti finora
take_fds:
    push r12
    push r13
    mov r13d, edx
    cli
    mov r12, [rbx + S_RXBUF]
    test r12, r12
    jz .out
    cmp dword [r12 + U_KIND], UK_WL
    je .wl
    cmp dword [r12 + U_TYPE], SOCK_STREAM
    jne .out
.l:
    mov ecx, [ux_mnfd]
    cmp ecx, r13d
    jae .out
    cmp dword [r12 + U_NFD], 0
    je .out
    mov rax, [r12 + U_FDS]
    cmp rax, [r12 + U_RSEQ]
    jae .out                    ; appartiene a byte non ancora letti
    mov rax, [r12 + U_FDS + 8]
    mov [ux_mfds + rcx*8], rax
    inc dword [ux_mnfd]
    dec dword [r12 + U_NFD]
    lea rdi, [r12 + U_FDS]
    lea rsi, [r12 + U_FDS + 16]
    mov ecx, (NFDQ - 1) * 2
    rep movsq
    jmp .l
.wl:
    mov ecx, [ux_mnfd]
    cmp ecx, r13d
    jae .out
    cmp ecx, 4
    jae .out
    mov rdi, [r12 + U_WL]
    call wl_take_fd
    test rax, rax
    jz .out
    mov ecx, [ux_mnfd]
    mov [ux_mfds + rcx*8], rax
    inc dword [ux_mnfd]
    jmp .wl
.out:
    sti
    pop r13
    pop r12
    ret

; attach_fd: rbx = socket, rsi = file (riferimento gia' preso) in partenza
; con i prossimi byte. Per i messaggi: in ux_mfds fino alla spedizione.
attach_fd:
    cli
    mov rdi, [rbx + S_RXBUF]
    test rdi, rdi
    jz .drop
    cmp dword [rdi + U_KIND], UK_WL
    je .wl
    cmp dword [rdi + U_TYPE], SOCK_DGRAM
    je .dgram
    mov rdi, [rdi + U_PEER]
    test rdi, rdi
    jz .drop
    mov eax, [rdi + U_NFD]
    cmp eax, NFDQ
    jae .drop
    shl eax, 4
    mov rcx, [rdi + U_WSEQ]
    mov [rdi + U_FDS + rax], rcx
    mov [rdi + U_FDS + rax + 8], rsi
    inc dword [rdi + U_NFD]
    sti
    ret
.wl:
    mov rdi, [rdi + U_WL]
    call wl_put_fd
    sti
    ret
.dgram:
    mov eax, [ux_mnfd]
    cmp eax, 4
    jae .drop
    mov [ux_mfds + rax*8], rsi
    inc dword [ux_mnfd]
    sti
    ret
.drop:
    sti
    mov rdi, rsi
    jmp file_put

; sendmsg(fd, msghdr, flags)
ux_sendmsg:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 344                ; msghdr (56), iovec (16), dati di controllo (272)
    mov r12, rsi
    mov r14d, edx
    call fd_socket
    jc .out
    mov r15, rax
    mov rbx, rdx
    inc qword [r15 + F_REFS]
    mov dword [ux_mnfd], 0
    mov rdi, rsp
    mov rsi, r12
    mov edx, 56
    call copy_from_user
    test rax, rax
    jnz .done
    mov rax, -ENOTCONN
    cmp qword [rbx + S_RXBUF], 0
    je .done
    mov rdi, [rbx + S_RXBUF]    ; stream non bloccante e l'altro capo pieno:
    cmp dword [rdi + U_KIND], UK_CONN   ; EAGAIN prima di agganciare i file. Se
    jne .ctl                    ; no restavano in coda senza i loro byte, e al
    mov rsi, [rdi + U_PEER]     ; nuovo tentativo (Firefox: IPC) arrivavano
    test rsi, rsi               ; doppi, sfasati rispetto ai messaggi
    jz .ctl
    cmp qword [rsi + U_LEN], UBUF
    jb .ctl
    mov rax, -EAGAIN
    test r14d, MSG_DONTWAIT
    jnz .done
    test dword [r15 + F_FLAGS], O_NONBLOCK
    jnz .done
.ctl:
    mov rdx, [rsp + 40]         ; msg_controllen: file in viaggio (SCM_RIGHTS)?
    cmp rdx, 16
    jb .data
    cmp rdx, 272
    jbe .cl
    mov edx, 272
.cl:
    mov [rsp + 40], rdx
    lea rdi, [rsp + 72]
    mov rsi, [rsp + 32]
    call copy_from_user
    test rax, rax
    jnz .done
    xor ebp, ebp                ; posizione tra i dati di controllo
.cmsg:
    lea rax, [rbp + 16]
    cmp rax, [rsp + 40]
    ja .data
    mov r13, [rsp + 72 + rbp]   ; cmsg_len
    cmp r13, 16
    jb .data
    lea rax, [rbp + r13]
    cmp rax, [rsp + 40]
    ja .data
    cmp dword [rsp + 72 + rbp + 8], 1   ; SOL_SOCKET
    jne .cnext
    cmp dword [rsp + 72 + rbp + 12], 1  ; SCM_RIGHTS
    jne .cnext
    mov r12d, 16
.fd:
    lea rax, [r12 + 4]
    cmp rax, r13
    ja .cnext
    lea rax, [rsp + 72 + rbp]
    movsxd rdi, dword [rax + r12]
    call fd_get
    test rax, rax
    jz .fdn
    inc qword [rax + F_REFS]
    mov rsi, rax
    call attach_fd
.fdn:
    add r12, 4
    jmp .fd
.cnext:
    lea rbp, [rbp + r13 + 7]
    and rbp, -8
    jmp .cmsg
.data:
    xor ebp, ebp                ; byte spediti
    mov qword [rsp + 48], 0     ; indice del pezzo
    mov rdi, [rbx + S_RXBUF]
    cmp dword [rdi + U_TYPE], SOCK_DGRAM
    je .dgram
.iov:
    mov rsi, [rsp + 48]
    cmp rsi, [rsp + 24]
    jae .sent
    shl rsi, 4
    add rsi, [rsp + 16]
    lea rdi, [rsp + 56]
    mov edx, 16
    call copy_from_user
    test rax, rax
    jnz .serr
    inc qword [rsp + 48]
    mov r12, [rsp + 56]
    mov r13, [rsp + 64]
    test r13, r13
    jz .iov
    call send_data
    test rax, rax
    js .serr
    add rbp, rax
    cmp rax, r13
    je .iov
    jmp .sent                   ; scrittura parziale: basta cosi'
.serr:
    test rbp, rbp
    jz .done
.sent:
    mov rax, rbp
    jmp .done
.dgram:                         ; un messaggio: il primo pezzo (i programmi ne usano uno)
    mov rax, -EINVAL
    cmp qword [rsp + 24], 0
    je .done
    mov rsi, [rsp + 16]
    lea rdi, [rsp + 56]
    mov edx, 16
    call copy_from_user
    test rax, rax
    jnz .done
    mov rdi, [rbx + S_RXBUF]
    mov rsi, [rdi + U_PEER]
    cmp qword [rsp], 0          ; msg_name: destinatario esplicito
    je .dpeer
    mov r12, [rsp]
    mov r13d, [rsp + 8]
    call find_peer
    cmp rax, -4095
    jae .done
    mov rsi, rax
.dpeer:
    mov rax, -ENOTCONN
    test rsi, rsi
    jz .done
    mov rax, -EPROTOTYPE
    cmp dword [rsi + U_TYPE], SOCK_DGRAM
    jne .done
    mov r12, [rsp + 56]
    mov r13, [rsp + 64]
    call send_dgram
.done:
    push rax
    call drop_mfds
    mov rdi, r15
    call file_put
    pop rax
.out:
    add rsp, 344
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; recvmsg(fd, msghdr, flags)
RECV_FRAME equ 96 + 16 + NFDQ * 4 + 8   ; + 8: la pila resta allineata a 16 come prima
ux_recvmsg:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, RECV_FRAME         ; msghdr (56), iovec (16), variabili (24), cmsg (16 + NFDQ * 4)
    mov [rsp + 72], rsi
    mov r14d, edx
    call fd_socket
    jc .out
    mov r15, rax
    mov rbx, rdx
    inc qword [r15 + F_REFS]
    mov dword [ux_mnfd], 0
    mov rdi, rsp
    mov rsi, [rsp + 72]
    mov edx, 56
    call copy_from_user
    test rax, rax
    jnz .done
    xor ebp, ebp
    mov qword [rsp + 80], 0     ; indice del pezzo
.iov:
    mov rsi, [rsp + 80]
    cmp rsi, [rsp + 24]
    jae .got
    shl rsi, 4
    add rsi, [rsp + 16]
    lea rdi, [rsp + 56]
    mov edx, 16
    call copy_from_user
    test rax, rax
    jnz .rerr
    inc qword [rsp + 80]
    mov r12, [rsp + 56]
    mov r13, [rsp + 64]
    test r13, r13
    jz .iov
    test rbp, rbp               ; dopo il primo pezzo non si aspetta piu'
    jz .first
    or r14d, MSG_DONTWAIT
.first:
    call recv_data
    test rax, rax
    js .rerr
    jz .got
    add rbp, rax
    mov rdi, [rbx + S_RXBUF]    ; un messaggio sta tutto nel primo pezzo
    test rdi, rdi
    jz .got
    cmp dword [rdi + U_TYPE], SOCK_DGRAM
    je .got
    cmp rax, r13
    je .iov
    jmp .got
.rerr:
    test rbp, rbp
    jz .done
.got:
    ; i file arrivati con questi byte diventano descrittori di chi legge
    mov rdx, [rsp + 40]
    xor eax, eax
    cmp qword [rsp + 32], 0
    je .cap
    sub rdx, 16
    jb .cap
    shr rdx, 2
    mov eax, edx
    cmp eax, NFDQ
    jbe .cap
    mov eax, NFDQ
.cap:
    mov r12d, eax               ; quanti ne stanno nel buffer di controllo
    mov edx, eax
    call take_fds
    xor r13d, r13d
.fdl:
    cmp r13d, [ux_mnfd]
    jae .fdone
    mov rdi, [ux_mfds + r13*8]
    cmp r13d, r12d
    jae .fdrop
    xor esi, esi
    call fd_alloc
    test rax, rax
    js .fdfail
    test r14d, MSG_CMSG_CLOEXEC
    jz .nce
    mov byte [fd_cloexec + rax], 1
.nce:
    mov [rsp + 96 + 16 + r13*4], eax
    inc r13d
    jmp .fdl
.fdfail:
    mov rdi, [ux_mfds + r13*8]
.fdrop:
    call file_put
    mov eax, r13d               ; i successivi scalano di un posto
.shift:
    inc eax
    cmp eax, [ux_mnfd]
    jae .shifted
    mov rcx, [ux_mfds + rax*8]
    mov [ux_mfds + rax*8 - 8], rcx
    jmp .shift
.shifted:
    dec dword [ux_mnfd]
    jmp .fdl
.fdone:
    mov dword [ux_mnfd], 0
    test r13d, r13d
    jz .nofd
    lea rax, [r13*4 + 16]
    mov [rsp + 96], rax         ; cmsg_len
    mov dword [rsp + 96 + 8], 1 ; SOL_SOCKET
    mov dword [rsp + 96 + 12], 1 ; SCM_RIGHTS
    lea rdx, [rax + 7]
    and rdx, -8
    cmp rdx, [rsp + 40]
    jbe .clen
    mov rdx, [rsp + 40]
.clen:
    mov [rsp + 40], rdx
    mov rdi, [rsp + 32]
    lea rsi, [rsp + 96]
    call copy_to_user
    jmp .hdr
.nofd:
    mov qword [rsp + 40], 0
.hdr:
    mov dword [rsp + 8], 0      ; nessun indirizzo
    mov dword [rsp + 48], 0     ; msg_flags
    mov rdi, [rsp + 72]
    mov rsi, rsp
    mov edx, 56
    call copy_to_user
    test rax, rax
    jnz .done
    mov rax, rbp
.done:
    push rax
    call drop_mfds
    mov rdi, r15
    call file_put
    pop rax
.out:
    add rsp, RECV_FRAME
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; sendto(fd, buf, len, flags, addr, addrlen)
ux_sendto:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov r12, rsi
    mov r13, rdx
    mov r14d, ecx
    mov rbp, r8
    push r9
    call fd_socket
    pop r9
    jc .out
    mov r15, rax
    mov rbx, rdx
    inc qword [r15 + F_REFS]
    mov dword [ux_mnfd], 0
    test rbp, rbp
    jz .plain
    mov rdi, [rbx + S_RXBUF]
    test rdi, rdi
    jz .plain
    cmp dword [rdi + U_TYPE], SOCK_DGRAM
    jne .plain
    push r12
    push r13
    mov r12, rbp
    mov r13d, r9d
    call find_peer
    pop r13
    pop r12
    cmp rax, -4095
    jae .done
    test rax, rax
    jz .refused
    mov rsi, rax
    cmp dword [rsi + U_TYPE], SOCK_DGRAM
    jne .refused
    call send_dgram
    jmp .done
.refused:
    mov rax, -ECONNREFUSED
    jmp .done
.plain:
    call send_data
.done:
    push rax
    mov rdi, r15
    call file_put
    pop rax
.out:
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

ux_write:                       ; rdi = file, rsi = buffer, rdx = byte
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r15, rdi
    mov r12, rsi
    mov r13, rdx
    xor r14d, r14d
    mov rbx, [r15 + F_INODE]
    mov rbx, [rbx + I_DATA]
    inc qword [r15 + F_REFS]
    mov dword [ux_mnfd], 0
    call send_data
    push rax
    mov rdi, r15
    call file_put
    pop rax
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; recvfrom(fd, buf, len, flags, ...) e read
ux_recvfrom:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rsi
    mov r13, rdx
    mov r14d, ecx
    call fd_socket
    jc .out
    mov r15, rax
    mov rbx, rdx
    inc qword [r15 + F_REFS]
    mov dword [ux_mnfd], 0
    call recv_data
    push rax
    call drop_mfds
    mov rdi, r15
    call file_put
    pop rax
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

ux_read:                        ; rdi = file, rsi = buffer, rdx = byte
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r15, rdi
    mov r12, rsi
    mov r13, rdx
    xor r14d, r14d
    mov rbx, [r15 + F_INODE]
    mov rbx, [rbx + I_DATA]
    inc qword [r15 + F_REFS]
    mov dword [ux_mnfd], 0
    call recv_data
    push rax
    call drop_mfds
    mov rdi, r15
    call file_put
    pop rax
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ux_poll: rdx = socket -> eax = eventi di poll
ux_poll:
    mov rsi, [rdx + S_RXBUF]
    mov eax, POLLOUT | POLLHUP
    test rsi, rsi
    jz .ret
    cmp dword [rsi + U_KIND], UK_WL
    je .wl
    cmp dword [rsi + U_KIND], UK_LISTEN
    je .listen
    cmp dword [rsi + U_TYPE], SOCK_DGRAM
    je .dgram
    cmp dword [rsi + U_KIND], UK_CONN
    jne .ret
    xor eax, eax
    cmp qword [rsi + U_LEN], 0
    je .s1
    or eax, POLLIN
.s1:
    mov rdi, [rsi + U_PEER]
    test rdi, rdi
    jz .hup
    test dword [rsi + U_FLAGS], UF_EOF
    jz .s2
    or eax, POLLIN              ; fine dei dati: una read tornera' 0
.s2:
    cmp qword [rdi + U_LEN], UBUF
    jae .ret
    or eax, POLLOUT
    ret
.hup:
    or eax, POLLIN | POLLHUP
    ret
.listen:
    xor eax, eax
    cmp qword [rsi + U_ACCQ], 0
    je .ret
    mov eax, POLLIN
    ret
.dgram:
    mov eax, POLLOUT
    cmp qword [rsi + U_MSGS], 0
    je .d1
    or eax, POLLIN
.d1:
    test dword [rsi + U_FLAGS], UF_EOF
    jz .ret
    or eax, POLLIN | POLLHUP
    ret
.wl:
    mov rdi, [rsi + U_WL]
    call wl_poll
    mov ecx, eax
    mov eax, POLLOUT
    test ecx, 1
    jz .n
    or eax, POLLIN
.n:
    test ecx, 2
    jz .ret
    or eax, POLLIN | POLLHUP
.ret:
    ret

; shutdown(fd, come)
ux_shutdown:
    push rsi
    call fd_socket
    pop rsi
    jc .ret
    mov rdx, [rdx + S_RXBUF]
    mov rax, -ENOTCONN
    test rdx, rdx
    jz .ret
    xor eax, eax
    test esi, esi               ; SHUT_RD: niente da fare
    jz .ret
    pushfq
    cli
    or dword [rdx + U_FLAGS], UF_WSHUT
    mov rdi, [rdx + U_PEER]
    test rdi, rdi
    jz .done
    or dword [rdi + U_FLAGS], UF_EOF
    mov rdi, [rdi + U_SOCK]
    call sock_wake
.done:
    popfq
    xor eax, eax
.ret:
    ret

; getsockname / getpeername: rdi = fd, rsi = addr, rdx = addrlen, ecx = 1 per il peer
ux_getname:
    push rbx
    push r12
    push r13
    sub rsp, 128
    mov r12, rsi
    mov r13, rdx
    mov ebx, ecx
    call fd_socket
    jc .out
    mov rdx, [rdx + S_RXBUF]
    mov rax, -ENOTCONN
    test rdx, rdx
    jz .out
    test ebx, ebx
    jz .have
    cmp dword [rdx + U_KIND], UK_WL
    je .anon
    mov rdx, [rdx + U_PEER]
    test rdx, rdx
    jz .out
.have:
    mov ebx, [rdx + U_PLEN]
    test ebx, ebx
    jz .anon
    lea rsi, [rdx + U_PATH]
    mov rdi, rsp
    mov ecx, ebx
    rep movsb
    jmp .copy
.anon:
    mov word [rsp], 1
    mov ebx, 2
.copy:
    lea rdi, [rsp + 120]
    mov rsi, r13
    mov edx, 4
    call copy_from_user
    test rax, rax
    jnz .out
    mov edx, [rsp + 120]
    cmp edx, ebx
    jbe .n
    mov edx, ebx
.n:
    mov rdi, r12
    mov rsi, rsp
    call copy_to_user
    test rax, rax
    jnz .out
    mov [rsp + 120], ebx
    mov rdi, r13
    lea rsi, [rsp + 120]
    mov edx, 4
    call copy_to_user
.out:
    add rsp, 128
    pop r13
    pop r12
    pop rbx
    ret

; getsockopt(fd, level, optname, optval, optlen)
ux_getsockopt:
    push rbx
    push r12
    push r13
    sub rsp, 16
    mov ebx, edx
    mov r12, rcx
    mov r13, r8
    push rsi
    call fd_socket
    pop rsi
    jc .out
    mov rdx, [rdx + S_RXBUF]
    mov rax, -ENOPROTOOPT
    cmp esi, 1                  ; SOL_SOCKET
    jne .out
    mov rax, -EINVAL
    test rdx, rdx
    jz .out
    mov qword [rsp], 0
    mov dword [rsp + 8], 0
    mov ecx, 4
    cmp ebx, 17                 ; SO_PEERCRED: pid, uid, gid dell'altro capo
    je .cred
    cmp ebx, 3                  ; SO_TYPE
    je .type
    cmp ebx, 7                  ; SO_SNDBUF
    je .buf
    cmp ebx, 8                  ; SO_RCVBUF
    je .buf
    cmp ebx, 30                 ; SO_ACCEPTCONN
    jne .put                    ; tutto il resto: 0 (anche SO_ERROR)
    cmp dword [rdx + U_KIND], UK_LISTEN
    sete byte [rsp]
    jmp .put
.type:
    mov eax, [rdx + U_TYPE]
    mov [rsp], eax
    jmp .put
.buf:
    mov dword [rsp], UBUF
    jmp .put
.cred:
    mov ecx, 12
    cmp dword [rdx + U_KIND], UK_WL
    je .put                     ; il compositore e' il kernel: pid 0, root
    mov rax, [rdx + U_PEER]
    test rax, rax
    jnz .c1
    mov rax, rdx
.c1:
    mov edx, [rax + U_PID]
    mov [rsp], edx
    mov edx, [rax + U_UID]
    mov [rsp + 4], edx
    mov edx, [rax + U_GID]
    mov [rsp + 8], edx
.put:
    mov ebx, ecx
    mov rdi, r12
    mov rsi, rsp
    mov edx, ecx
    call copy_to_user
    test rax, rax
    jnz .out
    mov [rsp], ebx
    mov rdi, r13
    mov rsi, rsp
    mov edx, 4
    call copy_to_user
.out:
    add rsp, 16
    pop r13
    pop r12
    pop rbx
    ret

ux_setsockopt:                  ; SO_PASSCRED, dimensioni dei buffer...: accettate
    xor eax, eax
    ret
