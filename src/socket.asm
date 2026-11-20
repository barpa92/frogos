; =============================================================================
;  Frog OS - socket.asm: i socket di Linux (AF_INET)
;    - socket, bind, listen, accept/accept4, connect, shutdown
;    - sendto/sendmsg/recvfrom/recvmsg, read/write, poll, select/pselect6
;    - getsockname/getpeername, setsockopt/getsockopt
;    - SOCK_STREAM = TCP (tcp.asm), SOCK_DGRAM = UDP, SOCK_RAW = ICMP (ping)
;    - ioctl delle interfacce (ifconfig, route): lo ed eth0
;  Un socket e' un file il cui inode (S_IFSOCK) punta alla struttura in
;  net.inc. Le chiamate lavorano a interrupt abilitati e li disabilitano
;  (cli) solo mentre toccano lo stato condiviso con lo stack di rete; i dati
;  dell'utente passano sempre da un buffer del kernel, perche' una copia da o
;  verso l'utente puo' dormire (pagina su disco).
; =============================================================================
bits 64
%include "vfs.inc"
%include "task.inc"
%include "net.inc"

extern kmalloc, kfree, inode_new, file_new, file_put, fd_alloc, fd_get, fd_cloexec
extern copy_to_user, copy_from_user, sleep_on, wakeup, do_kill, signal_pending
extern cur_task, poll_chan, ticks, file_poll, rand64, mticks
extern ip_output, ip_src_for, csum, csum_fold
extern tcp_connect, tcp_close, tcp_shutdown_wr, tcp_output, tcp_window_update
extern net_up, my_ip, my_mask, my_gw, my_mac, nic_present

SOCK_NONBLOCK equ 0x800
SOCK_CLOEXEC  equ 0x80000
MSG_PEEK      equ 2
MSG_TRUNC     equ 0x20
MSG_DONTWAIT  equ 0x40
MSG_WAITALL   equ 0x100
MSG_NOSIGNAL  equ 0x4000
POLLIN      equ 1
POLLOUT     equ 4
POLLERR     equ 8
POLLHUP     equ 0x10
DGQ_MAX     equ 262144          ; byte in coda per un socket UDP o RAW
BOUNCE      equ 4096
ESOCKTNOSUPPORT equ 94
ENODEV_     equ 19

section .bss
global sock_list
sock_list:  resq 1
eph_next:   resq 1

section .text
global sys_socket, sys_bind, sys_listen, sys_accept, sys_accept4, sys_connect
global sys_sendto, sys_recvfrom, sys_sendmsg, sys_recvmsg, sys_shutdown
global sys_sendmmsg, sys_recvmmsg
global sys_getsockname, sys_getpeername, sys_setsockopt, sys_getsockopt
global sys_select, sys_pselect6
extern is_unix, ux_connect, ux_sendto, ux_sendmsg, ux_recvmsg, ux_recvfrom
extern ux_socket, ux_bind, ux_listen, ux_accept, ux_shutdown, ux_getname, ux_getsockopt, ux_setsockopt
extern ux_read, ux_write, ux_poll, ux_release
global fd_socket, sock_block, sock_file
global sock_alloc, sock_free, sock_wake, sock_release, sock_read, sock_write
global sock_poll, sock_ioctl, udp_input, raw_deliver

; ============================================================================
;  Strutture
; ============================================================================
; sock_alloc: edi = tipo -> rax = socket azzerato e in lista (0 = niente memoria)
sock_alloc:
    push rbx
    push rdi
    mov edi, S_SIZEOF
    call kmalloc
    pop rcx
    test rax, rax
    jz .out
    mov rbx, rax
    mov rdi, rax
    push rcx
    xor eax, eax
    mov ecx, S_SIZEOF / 8
    rep stosq
    pop rcx
    mov [rbx + S_TYPE], ecx
    pushfq
    cli
    mov rax, [sock_list]
    mov [rbx + S_NEXT], rax
    mov [sock_list], rbx
    popfq
    mov rax, rbx
.out:
    pop rbx
    ret

; sock_free: rdi = socket -> fuori dalla lista, memoria liberata
sock_free:
    push rbx
    push r12
    mov rbx, rdi
    pushfq
    cli
    mov rcx, sock_list          ; S_NEXT sta all'offset 0
.find:
    mov rax, [rcx]
    test rax, rax
    jz .unlinked
    cmp rax, rbx
    je .unlink
    mov rcx, rax
    jmp .find
.unlink:
    mov rax, [rbx + S_NEXT]
    mov [rcx], rax
.unlinked:
    popfq
    cmp dword [rbx + S_TYPE], SOCK_STREAM
    jne .dgrams
    mov rdi, [rbx + S_RXBUF]
    call kfree
    mov rdi, [rbx + S_TXBUF]
    call kfree
    jmp .self
.dgrams:
    mov r12, [rbx + S_RXBUF]
.dl:
    test r12, r12
    jz .self
    mov rdi, r12
    mov r12, [r12 + DG_NEXT]
    call kfree
    jmp .dl
.self:
    mov rdi, rbx
    call kfree
    pop r12
    pop rbx
    ret

; sock_wake: rdi = socket -> sveglia chi dorme su di lui e chi fa poll
sock_wake:
    inc qword [rdi + S_GEN]     ; nuova attivita' (EPOLLET la segnala di nuovo)
    call wakeup
    mov rdi, poll_chan
    jmp wakeup

; sock_release: rdi = file all'ultimo riferimento (da file_put)
sock_release:
    mov rax, [rdi + F_INODE]
    mov rax, [rax + I_DATA]
    test rax, rax
    jz .ret
    push rbx
    mov rbx, rax
    pushfq
    cli
    cmp dword [rbx + S_TYPE], SOCK_STREAM
    jne .ux
    call tcp_close
    jmp .done
.ux:
    cmp dword [rbx + S_TYPE], SOCK_UNIX
    jne .dg
    call ux_release             ; il compositore dimentica il programma
.dg:
    or dword [rbx + S_FLAGS], SF_DEAD
.done:
    mov rdi, rbx
    call sock_wake
    popfq
    pop rbx
.ret:
    ret

; fd_socket: rdi = fd -> rax = file, rdx = socket; con CF = 1, rax = -errno
fd_socket:
    call fd_get
    test rax, rax
    jz .badf
    mov rdx, [rax + F_INODE]
    mov ecx, [rdx + I_MODE]
    and ecx, S_IFMT
    cmp ecx, S_IFSOCK
    jne .notsock
    mov rdx, [rdx + I_DATA]
    clc
    ret
.badf:
    mov rax, -EBADF
    stc
    ret
.notsock:
    mov rax, -ENOTSOCK
    stc
    ret

; sock_file: rbx = socket, esi = SOCK_NONBLOCK | SOCK_CLOEXEC -> rax = fd nuovo
; (o -errno: allora il socket e' gia' stato chiuso)
sock_file:
    push r12
    push r13
    push r14
    mov r12d, esi
    mov edi, S_IFSOCK | 0o777
    call inode_new
    test rax, rax
    jz .nomem
    mov r13, rax
    mov [r13 + I_DATA], rbx
    mov qword [r13 + I_CAP], 0
    mov esi, O_RDWR
    test r12d, SOCK_NONBLOCK
    jz .fl
    or esi, O_NONBLOCK
.fl:
    mov rdi, r13
    call file_new
    test rax, rax
    jz .nomem_i
    mov r14, rax
    mov rdi, r14
    xor esi, esi
    call fd_alloc
    IFERR .err_f
    test r12d, SOCK_CLOEXEC
    jz .out
    mov byte [fd_cloexec + rax], 1
    jmp .out
.err_f:
    push rax
    mov rdi, r14
    call file_put               ; chiude anche il socket
    pop rax
    jmp .out
.nomem_i:
    mov rdi, r13
    call kfree
.nomem:
    pushfq
    cli
    cmp dword [rbx + S_TYPE], SOCK_STREAM
    jne .dead
    call tcp_close
.dead:
    or dword [rbx + S_FLAGS], SF_DEAD
    popfq
    mov rax, -ENOMEM
.out:
    pop r14
    pop r13
    pop r12
    ret

; get_sin: rsi = sockaddr dell'utente, edx = lunghezza -> eax = IP, ecx = porta
; (CF = 1 e rax = -errno se non e' un sockaddr_in valido)
get_sin:
    cmp edx, 16
    jb .inval
    sub rsp, 16
    mov rdi, rsp
    mov edx, 16
    call copy_from_user
    test rax, rax
    jnz .fault
    cmp word [rsp], 2           ; AF_INET
    jne .af
    movzx ecx, word [rsp + 2]
    xchg cl, ch
    mov eax, [rsp + 4]
    add rsp, 16
    clc
    ret
.af:
    add rsp, 16
    mov rax, -EAFNOSUPPORT
    stc
    ret
.fault:
    add rsp, 16
    stc
    ret
.inval:
    mov rax, -EINVAL
    stc
    ret

; put_sin: rdi = sockaddr dell'utente (0 = non lo vuole), rsi = puntatore
; alla lunghezza, eax = IP, ecx = porta -> rax = 0 / -EFAULT
put_sin:
    test rdi, rdi
    jz .ok
    test rsi, rsi
    jz .ok
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    sub rsp, 32
    mov word [rsp], 2
    xchg cl, ch
    mov [rsp + 2], cx
    mov [rsp + 4], eax
    mov qword [rsp + 8], 0
    lea rdi, [rsp + 16]         ; quanto spazio c'e'
    mov rsi, r13
    mov edx, 4
    call copy_from_user
    test rax, rax
    jnz .done
    mov edx, [rsp + 16]
    cmp edx, 16
    jbe .n
    mov edx, 16
.n:
    mov rdi, r12
    mov rsi, rsp
    call copy_to_user
    test rax, rax
    jnz .done
    mov dword [rsp + 16], 16
    mov rdi, r13
    lea rsi, [rsp + 16]
    mov edx, 4
    call copy_to_user
.done:
    add rsp, 32
    pop r13
    pop r12
    pop rbx
    ret
.ok:
    xor eax, eax
    ret

; eph_port: rbx = socket -> eax = porta libera tra 49152 e 65535 (0 = finite)
eph_port:
    push r12
    cmp qword [eph_next], 0     ; la prima volta: partenza a caso, come Linux
    jne .start
    call rand64
    or rax, 1
    mov [eph_next], rax
.start:
    mov r12d, 16384
.try:
    mov rax, [eph_next]
    inc qword [eph_next]
    and eax, 0x3FFF
    add eax, 49152
    mov rcx, [sock_list]
.l:
    test rcx, rcx
    jz .out
    mov edx, [rcx + S_TYPE]
    cmp edx, [rbx + S_TYPE]
    jne .n
    cmp [rcx + S_LPORT], eax
    je .used
.n:
    mov rcx, [rcx + S_NEXT]
    jmp .l
.used:
    dec r12d
    jnz .try
    xor eax, eax
.out:
    pop r12
    ret

; port_busy: rbx = socket, ecx = porta -> ZF = 0 se un altro socket la occupa
port_busy:
    mov rax, [sock_list]
.l:
    test rax, rax
    jz .free
    cmp rax, rbx
    je .n
    mov edx, [rax + S_TYPE]
    cmp edx, [rbx + S_TYPE]
    jne .n
    test dword [rax + S_FLAGS], SF_DEAD | SF_ORPHAN
    jnz .n
    cmp [rax + S_LPORT], ecx
    jne .n
    cmp qword [rax + S_PARENT], 0
    jne .n                      ; connessioni accettate: stessa porta, lecito
    cmp dword [rbx + S_TYPE], SOCK_STREAM
    jne .busy
    test dword [rbx + S_FLAGS], SF_REUSE
    jz .busy
    cmp dword [rax + S_STATE], ST_LISTEN
    jne .n                      ; con SO_REUSEADDR disturba solo chi ascolta
.busy:
    or eax, 1
    ret
.n:
    mov rax, [rax + S_NEXT]
    jmp .l
.free:
    xor eax, eax
    ret

; sock_block: rbx = socket, rcx = tick di scadenza (0 = nessuna). A interrupt
; disabilitati, dopo aver visto che non c'e' niente da fare.
; -> rax = 0 (riprovare), -EINTR o -EAGAIN (tempo scaduto); interrupt disabilitati
sock_block:
    push rcx
    call signal_pending
    pop rcx
    test rax, rax
    jnz .eintr
    test rcx, rcx
    jz .plain
    cmp [ticks], rcx
    jae .timeout
    mov rdi, poll_chan          ; svegliato a ogni tick e da ogni socket
    call sleep_on
    cli
    xor eax, eax
    ret
.plain:
    mov rdi, rbx
    call sleep_on
    cli
    xor eax, eax
    ret
.eintr:
    mov rax, -EINTR
    ret
.timeout:
    mov rax, -EAGAIN
    ret

; ============================================================================
;  socket, bind, listen, accept, connect, shutdown
; ============================================================================
; socket(domain, type, protocol)
sys_socket:
    cmp edi, 1                  ; AF_UNIX: solo verso il compositore (unix.asm)
    je .unix
    cmp edi, 2                  ; AF_INET (niente IPv6, netlink)
    jne .eaf
    push rbx
    push r12
    mov r12d, esi
    mov eax, esi
    and eax, 0xF
    cmp eax, SOCK_STREAM
    jne .t2
    test edx, edx
    jz .ok
    cmp edx, 6
    je .ok
    jmp .eproto
.t2:
    cmp eax, SOCK_DGRAM
    jne .t3
    test edx, edx
    jz .udp
    cmp edx, 17
    jne .eproto
.udp:
    mov edx, 17
    jmp .ok
.t3:
    cmp eax, SOCK_RAW
    jne .etype
    cmp edx, 1                  ; solo ICMP
    jne .eproto
.ok:
    push rdx
    mov edi, eax
    call sock_alloc
    pop rdx
    test rax, rax
    jz .nomem
    mov rbx, rax
    mov [rbx + S_PROTO], edx
    mov esi, r12d
    call sock_file
    jmp .out
.nomem:
    mov rax, -ENOMEM
    jmp .out
.eproto:
    mov rax, -EPROTONOSUPPORT
    jmp .out
.etype:
    mov rax, -ESOCKTNOSUPPORT
.out:
    pop r12
    pop rbx
    ret
.eaf:
    mov rax, -EAFNOSUPPORT
    ret
.unix:
    jmp ux_socket

; addr_ok: eax = IP -> ZF = 1 se e' un indirizzo di questa macchina (o 0)
addr_ok:
    test eax, eax
    jz .r
    cmp al, 127
    je .r
    cmp eax, -1
    je .r
    cmp eax, [my_ip]
.r:
    ret

; bind(fd, addr, len)
sys_bind:
    call is_unix                ; socket Unix: vedi unix.asm
    test eax, eax
    jnz ux_bind
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13d, edx
    call fd_socket
    jc .out
    mov rbx, rdx
    mov rax, -EINVAL
    test dword [rbx + S_FLAGS], SF_BOUND
    jnz .out
    mov rsi, r12
    mov edx, r13d
    call get_sin
    jc .out
    mov r12d, eax
    mov r13d, ecx
    call addr_ok
    mov rax, -EADDRNOTAVAIL
    jne .out
    cli
    cmp dword [rbx + S_TYPE], SOCK_RAW
    je .set
    test r13d, r13d
    jnz .check
    call eph_port
    mov r13d, eax
    test eax, eax
    jnz .set
    mov rax, -EADDRINUSE
    jmp .out_sti
.check:
    mov ecx, r13d
    call port_busy
    mov rax, -EADDRINUSE
    jnz .out_sti
.set:
    mov [rbx + S_LADDR], r12d
    mov [rbx + S_LPORT], r13d
    or dword [rbx + S_FLAGS], SF_BOUND
    xor eax, eax
.out_sti:
    sti
.out:
    pop r13
    pop r12
    pop rbx
    ret

; autobind: rbx = socket senza porta -> porta effimera; rax = 0 / -EADDRINUSE
; (a interrupt disabilitati)
autobind:
    xor eax, eax
    test dword [rbx + S_FLAGS], SF_BOUND
    jnz .r
    call eph_port
    test eax, eax
    jz .full
    mov [rbx + S_LPORT], eax
    or dword [rbx + S_FLAGS], SF_BOUND
    xor eax, eax
.r:
    ret
.full:
    mov rax, -EADDRINUSE
    ret

; listen(fd, backlog)
sys_listen:
    call is_unix                ; socket Unix: vedi unix.asm
    test eax, eax
    jnz ux_listen
    push rbx
    push r12
    mov r12d, esi
    call fd_socket
    jc .out
    mov rbx, rdx
    mov rax, -EOPNOTSUPP
    cmp dword [rbx + S_TYPE], SOCK_STREAM
    jne .out
    cli
    mov eax, [rbx + S_STATE]
    cmp eax, ST_LISTEN
    je .set
    cmp eax, ST_CLOSED
    mov rax, -EINVAL
    jne .out_sti
    call autobind
    test rax, rax
    jnz .out_sti
    mov dword [rbx + S_STATE], ST_LISTEN
.set:
    cmp r12d, 1
    jge .lo
    mov r12d, 1
.lo:
    cmp r12d, 128
    jle .hi
    mov r12d, 128
.hi:
    mov [rbx + S_BACKLOG], r12d
    xor eax, eax
.out_sti:
    sti
.out:
    pop r12
    pop rbx
    ret

; accept(fd, addr, addrlen) / accept4(fd, addr, addrlen, flags)
sys_accept:
    xor ecx, ecx
sys_accept4:
    call is_unix                ; socket Unix: vedi unix.asm
    test eax, eax
    jnz ux_accept
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rsi
    mov r13, rdx
    mov r14d, ecx
    call fd_socket
    jc .out
    mov r15, rax                ; file
    mov rbx, rdx
    inc qword [r15 + F_REFS]
.wait:
    cli
    mov rax, -EINVAL
    cmp dword [rbx + S_STATE], ST_LISTEN
    jne .done
    mov rbp, [rbx + S_ACCQ]
    test rbp, rbp
    jnz .got
    mov rax, -EAGAIN
    test dword [r15 + F_FLAGS], O_NONBLOCK
    jnz .done
    xor ecx, ecx
    call sock_block
    test rax, rax
    jz .wait
    jmp .done
.got:
    mov rax, [rbp + S_ANEXT]
    mov [rbx + S_ACCQ], rax
    dec dword [rbx + S_PENDING]
    mov qword [rbp + S_PARENT], 0
    sti
    push rbx
    mov rbx, rbp
    mov esi, r14d
    call sock_file
    pop rbx
    IFERR .done
    push rax
    mov rdi, r12
    mov rsi, r13
    mov eax, [rbp + S_RADDR]
    mov ecx, [rbp + S_RPORT]
    call put_sin
    pop rax
.done:
    sti
    push rax
    mov rdi, r15
    call file_put
    pop rax
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; connect(fd, addr, len)
sys_connect:
    call is_unix                ; socket Unix (Wayland): vedi unix.asm
    test eax, eax
    jnz ux_connect
    push rbx
    push r12
    push r13
    push r15
    mov r12, rsi
    mov r13d, edx
    call fd_socket
    jc .out
    mov r15, rax
    mov rbx, rdx
    inc qword [r15 + F_REFS]
    mov rsi, r12
    mov edx, r13d
    call get_sin
    jc .done
    mov r12d, eax               ; indirizzo
    mov r13d, ecx               ; porta
    cmp dword [rbx + S_TYPE], SOCK_STREAM
    je .tcp
    cli                         ; UDP e RAW: solo la destinazione fissa
    mov [rbx + S_RADDR], r12d
    mov [rbx + S_RPORT], r13d
    or dword [rbx + S_FLAGS], SF_CONN
    xor eax, eax
    cmp dword [rbx + S_TYPE], SOCK_RAW
    je .done
    call autobind
    jmp .done
.tcp:
    cli
    mov eax, [rbx + S_STATE]
    cmp eax, ST_CLOSED
    je .start
    cmp eax, ST_SYN_SENT
    mov rax, -EALREADY
    je .done
    mov rax, -EISCONN
    jmp .done
.start:
    mov rax, -ECONNREFUSED
    test r13d, r13d
    jz .done
    mov ecx, r12d
    cmp cl, 127
    je .route_ok
    mov rax, -ENETUNREACH
    cmp qword [net_up], 0
    je .done
.route_ok:
    call autobind
    test rax, rax
    jnz .done
    mov ecx, r12d
    call ip_src_for
    mov [rbx + S_LADDR], eax
    mov [rbx + S_RADDR], r12d
    mov [rbx + S_RPORT], r13d
    and dword [rbx + S_FLAGS], SF_BOUND | SF_REUSE
    call tcp_connect
    test rax, rax
    jnz .done
    mov rax, -EINPROGRESS
    test dword [r15 + F_FLAGS], O_NONBLOCK
    jnz .done
.wait:
    cmp dword [rbx + S_STATE], ST_SYN_SENT
    jne .result
    xor ecx, ecx
    call sock_block
    test rax, rax
    jz .wait
    jmp .done                   ; interrotto: la connessione prosegue da sola
.result:
    xor eax, eax
    cmp dword [rbx + S_STATE], ST_CLOSED
    jne .done
    mov eax, [rbx + S_ERR]
    mov dword [rbx + S_ERR], 0
    neg rax
    jnz .done
    mov rax, -ECONNREFUSED
.done:
    sti
    push rax
    mov rdi, r15
    call file_put
    pop rax
.out:
    pop r15
    pop r13
    pop r12
    pop rbx
    ret

; shutdown(fd, how)
sys_shutdown:
    call is_unix                ; socket Unix: vedi unix.asm
    test eax, eax
    jnz ux_shutdown
    push rbx
    push r12
    mov r12d, esi
    call fd_socket
    jc .out
    mov rbx, rdx
    xor eax, eax
    cmp dword [rbx + S_TYPE], SOCK_STREAM
    jne .out
    cli
    mov rax, -ENOTCONN
    cmp dword [rbx + S_STATE], ST_EST
    jb .out_sti
    xor eax, eax
    test r12d, r12d             ; SHUT_RD: niente da fare
    jz .out_sti
    call tcp_shutdown_wr
    xor eax, eax
.out_sti:
    sti
.out:
    pop r12
    pop rbx
    ret

; getsockname(fd, addr, addrlen) / getpeername
sys_getsockname:
    call is_unix
    test eax, eax
    jz .inet
    xor ecx, ecx
    jmp ux_getname
.inet:
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13, rdx
    call fd_socket
    jc .out
    mov rbx, rdx
    mov eax, [rbx + S_LADDR]
    mov ecx, [rbx + S_LPORT]
    mov rdi, r12
    mov rsi, r13
    call put_sin
.out:
    pop r13
    pop r12
    pop rbx
    ret

sys_getpeername:
    call is_unix
    test eax, eax
    jz .inet
    mov ecx, 1
    jmp ux_getname
.inet:
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13, rdx
    call fd_socket
    jc .out
    mov rbx, rdx
    mov rax, -ENOTCONN
    cmp dword [rbx + S_TYPE], SOCK_STREAM
    jne .dg
    cmp dword [rbx + S_STATE], ST_EST
    jb .out
    jmp .put
.dg:
    test dword [rbx + S_FLAGS], SF_CONN
    jz .out
.put:
    mov eax, [rbx + S_RADDR]
    mov ecx, [rbx + S_RPORT]
    mov rdi, r12
    mov rsi, r13
    call put_sin
.out:
    pop r13
    pop r12
    pop rbx
    ret

; setsockopt(fd, level, optname, optval, optlen)
sys_setsockopt:
    call is_unix                ; socket Unix: vedi unix.asm
    test eax, eax
    jnz ux_setsockopt
    push rbx
    push r12
    push r13
    push r14
    mov r12d, esi
    mov r13d, edx
    mov r14, rcx
    push r8
    call fd_socket
    pop r8
    jc .out
    mov rbx, rdx
    sub rsp, 16
    mov qword [rsp], 0
    mov qword [rsp + 8], 0
    cmp r8d, 16
    jbe .len
    mov r8d, 16
.len:
    mov rdi, rsp
    mov rsi, r14
    mov edx, r8d
    test edx, edx
    jz .have
    call copy_from_user
    test rax, rax
    jnz .done
.have:
    xor eax, eax
    cmp r12d, 1                 ; SOL_SOCKET; le altre opzioni: accettate
    jne .done
    mov ecx, SF_REUSE
    cmp r13d, 2                 ; SO_REUSEADDR
    je .flag
    cmp r13d, 15                ; SO_REUSEPORT
    je .flag
    mov ecx, SF_BROADCAST
    cmp r13d, 6
    je .flag
    cmp r13d, 20                ; SO_RCVTIMEO
    je .rcvto
    cmp r13d, 21                ; SO_SNDTIMEO
    jne .done
    call .ticks
    mov [rbx + S_SNDTIMEO], rax
    xor eax, eax
    jmp .done
.rcvto:
    call .ticks
    mov [rbx + S_RCVTIMEO], rax
    xor eax, eax
    jmp .done
.flag:
    not ecx
    and [rbx + S_FLAGS], ecx
    not ecx
    cmp dword [rsp], 0
    je .done
    or [rbx + S_FLAGS], ecx
.done:
    add rsp, 16
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
; struct timeval in [rsp + 8] (dopo l'indirizzo di ritorno) -> rax = tick
.ticks:
    mov rax, [rsp + 8]
    imul rax, rax, 100
    mov rcx, rax
    mov rax, [rsp + 16]
    xor edx, edx
    mov r8d, 10000
    div r8
    add rax, rcx
    ret

; getsockopt(fd, level, optname, optval, optlenptr)
sys_getsockopt:
    call is_unix                ; socket Unix: vedi unix.asm
    test eax, eax
    jnz ux_getsockopt
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12d, esi
    mov r13d, edx
    mov r14, rcx
    mov r15, r8
    call fd_socket
    jc .out
    mov rbx, rdx
    xor eax, eax
    cmp r12d, 1
    jne .put
    cmp r13d, 4                 ; SO_ERROR: lo restituisce e lo azzera
    jne .o2
    mov eax, [rbx + S_ERR]
    mov dword [rbx + S_ERR], 0
    jmp .put
.o2:
    cmp r13d, 3                 ; SO_TYPE
    jne .o3
    mov eax, [rbx + S_TYPE]
    jmp .put
.o3:
    cmp r13d, 7                 ; SO_SNDBUF
    je .buf
    cmp r13d, 8                 ; SO_RCVBUF
    jne .o4
.buf:
    mov eax, TCP_BUF
    jmp .put
.o4:
    cmp r13d, 30                ; SO_ACCEPTCONN
    jne .o5
    cmp dword [rbx + S_STATE], ST_LISTEN
    sete al
    movzx eax, al
    jmp .put
.o5:
    xor eax, eax
.put:
    sub rsp, 16
    mov [rsp], eax
    mov dword [rsp + 8], 4
    mov rdi, r14
    mov rsi, rsp
    mov edx, 4
    call copy_to_user
    test rax, rax
    jnz .done
    test r15, r15
    jz .done
    mov rdi, r15
    lea rsi, [rsp + 8]
    mov edx, 4
    call copy_to_user
.done:
    add rsp, 16
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  Spedire
; ============================================================================
; stream_send: rbx = socket, r15 = file, r12 = dati dell'utente, r13 = byte,
; r14d = flag MSG_* -> rax = byte accodati o -errno
stream_send:
    push rbp
    sub rsp, 32
    mov edi, BOUNCE
    call kmalloc
    test rax, rax
    jz .nomem
    mov [rsp], rax              ; buffer di passaggio
    xor ebp, ebp                ; byte fatti
.chunk:
    cmp rbp, r13
    jae .finish
    mov rdx, r13
    sub rdx, rbp
    cmp rdx, BOUNCE
    jbe .c1
    mov edx, BOUNCE
.c1:
    mov [rsp + 8], rdx          ; byte del pezzo
    mov qword [rsp + 16], 0     ; di cui gia' nell'anello
    mov rdi, [rsp]
    lea rsi, [r12 + rbp]
    call copy_from_user
    test rax, rax
    jnz .error
.put:
    cli
    mov eax, [rbx + S_ERR]
    test eax, eax
    jnz .soerr
    mov eax, [rbx + S_STATE]
    cmp eax, ST_EST
    je .open
    cmp eax, ST_CLOSE_WAIT
    jne .pipe
.open:
    test dword [rbx + S_FLAGS], SF_FINPEND
    jnz .pipe
    mov rax, TCP_BUF
    sub rax, [rbx + S_TXLEN]
    jnz .space
    mov rax, -EAGAIN
    test dword [r15 + F_FLAGS], O_NONBLOCK
    jnz .error
    test r14d, MSG_DONTWAIT
    jnz .error
    xor ecx, ecx
    call sock_block
    test rax, rax
    jz .put
    jmp .error
.space:
    mov rcx, [rsp + 8]
    sub rcx, [rsp + 16]
    cmp rcx, rax
    jbe .n
    mov rcx, rax
.n:
    mov rax, [rbx + S_TXHEAD]   ; coda dell'anello
    add rax, [rbx + S_TXLEN]
    and eax, TCP_BUF - 1
    mov rdi, [rbx + S_TXBUF]
    add rdi, rax
    mov rsi, [rsp]
    add rsi, [rsp + 16]
    mov edx, TCP_BUF
    sub edx, eax
    add [rbx + S_TXLEN], rcx
    add [rsp + 16], rcx
    add rbp, rcx
    cmp rdx, rcx
    jae .one
    sub rcx, rdx
    xchg rcx, rdx
    rep movsb
    mov rdi, [rbx + S_TXBUF]
    mov rcx, rdx
.one:
    rep movsb
    call tcp_output
    sti
    mov rax, [rsp + 16]
    cmp rax, [rsp + 8]
    jb .put
    jmp .chunk
.soerr:
    mov dword [rbx + S_ERR], 0
    neg rax
    cmp rax, -ECONNRESET
    je .error
    cmp rax, -ETIMEDOUT
    je .error
.pipe:
    sti
    test r14d, MSG_NOSIGNAL
    jnz .epipe
    mov rdi, [cur_task]
    mov esi, SIGPIPE
    call do_kill
.epipe:
    mov rax, -EPIPE
.error:
    sti
    test rbp, rbp
    jz .free
.finish:
    mov rax, rbp
.free:
    push rax
    mov rdi, [rsp + 8]
    call kfree
    pop rax
    add rsp, 32
    pop rbp
    ret
.nomem:
    mov rax, -ENOMEM
    add rsp, 32
    pop rbp
    ret

; dgram_send: rbx = socket, rdi = buffer del kernel con 8 byte liberi davanti
; ai dati, rsi = byte di dati, ecx = IP di destinazione, edx = porta
; -> rax = byte spediti o -errno
dgram_send:
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13, rsi
    mov r14d, ecx
    mov r15d, edx
    cli
    cmp dword [rbx + S_TYPE], SOCK_RAW
    je .raw
    mov rax, -EMSGSIZE
    cmp r13, 1472
    ja .out
    call autobind
    test rax, rax
    jnz .out
    mov eax, [rbx + S_LPORT]
    xchg al, ah
    mov [r12], ax
    mov eax, r15d
    xchg al, ah
    mov [r12 + 2], ax
    lea eax, [r13 + 8]
    xchg al, ah
    mov [r12 + 4], ax
    mov word [r12 + 6], 0
    mov r8d, [rbx + S_LADDR]    ; mittente: quello fissato, o il piu' adatto
    test r8d, r8d
    jnz .src
    mov ecx, r14d
    call ip_src_for
    mov r8d, eax
.src:
    push r8
    mov edx, r8d                ; pseudo-intestazione
    mov ecx, r14d
    add rdx, rcx
    add rdx, 0x1100
    movzx eax, word [r12 + 4]
    add rdx, rax
    mov rdi, r12
    lea rsi, [r13 + 8]
    call csum
    call csum_fold
    test eax, eax
    jnz .ck
    mov eax, 0xFFFF
.ck:
    mov [r12 + 6], ax
    pop r8
    mov rdi, r12
    lea rsi, [r13 + 8]
    mov edx, 17
    mov ecx, r14d
    call ip_output
    jmp .sent
.raw:
    lea rdi, [r12 + 8]
    mov rsi, r13
    mov edx, [rbx + S_PROTO]
    mov ecx, r14d
    mov r8d, [rbx + S_LADDR]
    call ip_output
.sent:
    test rax, rax
    jnz .out
    mov rax, r13
.out:
    sti
    pop r15
    pop r14
    pop r13
    pop r12
    ret

; send_common: rbx = socket, r15 = file, r12 = dati dell'utente, r13 = byte,
; r14d = flag, ecx = IP, edx = porta (0/0 = quelli di connect) -> rax
send_common:
    cmp dword [rbx + S_TYPE], SOCK_STREAM
    je stream_send
    push rbp
    push rcx
    push rdx
    test ecx, ecx
    jnz .dst
    mov rax, -EDESTADDRREQ
    test dword [rbx + S_FLAGS], SF_CONN
    jz .fail
    mov eax, [rbx + S_RADDR]
    mov [rsp + 8], rax
    mov eax, [rbx + S_RPORT]
    mov [rsp], rax
.dst:
    mov rax, -EMSGSIZE
    cmp r13, 1480
    ja .fail
    lea rdi, [r13 + 16]
    call kmalloc
    test rax, rax
    jz .nomem
    mov rbp, rax
    lea rdi, [rbp + 8]
    mov rsi, r12
    mov rdx, r13
    test rdx, rdx
    jz .go
    call copy_from_user
    test rax, rax
    jnz .free
.go:
    mov rdi, rbp
    mov rsi, r13
    mov ecx, [rsp + 8]
    mov edx, [rsp]
    call dgram_send
.free:
    push rax
    mov rdi, rbp
    call kfree
    pop rax
    jmp .fail
.nomem:
    mov rax, -ENOMEM
.fail:
    add rsp, 16
    pop rbp
    ret

; sendto(fd, buf, len, flags, addr, addrlen)
sys_sendto:
    call is_unix                ; socket Unix (Wayland): vedi unix.asm
    test eax, eax
    jnz ux_sendto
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
    xor ecx, ecx
    xor edx, edx
    test rbp, rbp
    jz .send
    cmp dword [rbx + S_TYPE], SOCK_STREAM
    je .send                    ; TCP: l'indirizzo si ignora
    mov rsi, rbp
    mov edx, r9d
    call get_sin
    jc .done
    mov edx, ecx
    mov ecx, eax
.send:
    call send_common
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

; sock_write: rdi = file, rsi = buffer utente, rdx = byte (da write)
sock_write:
    mov rax, [rdi + F_INODE]
    mov rax, [rax + I_DATA]
    cmp dword [rax + S_TYPE], SOCK_UNIX
    je ux_write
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
    xor ecx, ecx
    xor edx, edx
    call send_common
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

; sendmmsg(fd, vec, vlen, flags) e recvmmsg(fd, vec, vlen, flags, timeout):
; un sendmsg/recvmsg per ogni struct mmsghdr (msghdr di 56 byte + msg_len,
; 64 byte in tutto). Il resolver di glibc manda cosi' le domande A e AAAA.
; recvmmsg: dopo il primo messaggio non aspetta piu' (timeout ignorato).
sys_sendmmsg:
    lea rax, [sys_sendmsg]
    xor r8d, r8d
    jmp mmsg_loop
sys_recvmmsg:
    lea rax, [sys_recvmsg]
    mov r8d, MSG_DONTWAIT
mmsg_loop:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    mov rbx, rax                ; gestore
    mov [rsp + 8], r8           ; flag da aggiungere dopo il primo
    mov r12, rdi                ; fd
    mov r13, rsi                ; vettore
    mov r14d, edx               ; quanti
    cmp r14d, 1024              ; UIO_MAXIOV, come Linux
    jbe .n_ok
    mov r14d, 1024
.n_ok:
    mov r15d, ecx               ; flags (r10 all'ingresso)
    xor ebp, ebp                ; messaggi fatti
.next:
    cmp ebp, r14d
    jae .done
    mov rdi, r12
    mov esi, ebp
    shl rsi, 6
    add rsi, r13
    mov edx, r15d
    call rbx
    test rax, rax
    js .err
    mov [rsp], eax
    mov edi, ebp
    shl rdi, 6
    lea rdi, [r13 + rdi + 56]   ; msg_len
    mov rsi, rsp
    mov edx, 4
    call copy_to_user
    test rax, rax
    jnz .err
    inc ebp
    or r15d, [rsp + 8]
    jmp .next
.err:
    test ebp, ebp               ; errore dopo almeno un messaggio: si conta
    jz .out
.done:
    mov eax, ebp
.out:
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; sendmsg(fd, msghdr, flags)
sys_sendmsg:
    call is_unix                ; socket Unix (Wayland): vedi unix.asm
    test eax, eax
    jnz ux_sendmsg
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 104
    mov r12, rsi
    mov r14d, edx
    call fd_socket
    jc .out
    mov r15, rax
    mov rbx, rdx
    inc qword [r15 + F_REFS]
    mov rdi, rsp                ; struct msghdr (56 byte)
    mov rsi, r12
    mov edx, 56
    call copy_from_user
    test rax, rax
    jnz .done
    mov qword [rsp + 64], 0     ; IP
    mov qword [rsp + 72], 0     ; porta
    cmp qword [rsp], 0
    je .iov
    cmp dword [rbx + S_TYPE], SOCK_STREAM
    je .iov
    mov rsi, [rsp]
    mov edx, [rsp + 8]
    call get_sin
    jc .done
    mov [rsp + 64], rax
    mov [rsp + 72], rcx
.iov:
    cmp dword [rbx + S_TYPE], SOCK_STREAM
    jne .gather
    xor ebp, ebp                ; TCP: un pezzo dopo l'altro
    mov qword [rsp + 80], 0     ; indice
.siov:
    mov rax, [rsp + 80]
    cmp rax, [rsp + 24]
    jae .sdone
    shl rax, 4
    add rax, [rsp + 16]
    lea rdi, [rsp + 88]
    mov rsi, rax
    mov edx, 16
    call copy_from_user
    test rax, rax
    jnz .serr
    inc qword [rsp + 80]
    mov r12, [rsp + 88]
    mov r13, [rsp + 96]
    test r13, r13
    jz .siov
    call stream_send
    test rax, rax
    js .serr
    add rbp, rax
    cmp rax, r13
    je .siov
.sdone:
    mov rax, rbp
    jmp .done
.serr:
    test rbp, rbp
    jnz .sdone
    jmp .done
.gather:                        ; UDP e RAW: tutti i pezzi in un datagramma
    mov edi, 1500 + 16
    call kmalloc
    test rax, rax
    jz .nomem
    mov rbp, rax
    xor r13d, r13d              ; byte raccolti
    mov qword [rsp + 80], 0
.giov:
    mov rax, [rsp + 80]
    cmp rax, [rsp + 24]
    jae .gsend
    shl rax, 4
    add rax, [rsp + 16]
    lea rdi, [rsp + 88]
    mov rsi, rax
    mov edx, 16
    call copy_from_user
    test rax, rax
    jnz .gfree
    inc qword [rsp + 80]
    mov rdx, [rsp + 96]
    test rdx, rdx
    jz .giov
    lea rax, [r13 + rdx]
    cmp rax, 1480
    mov rax, -EMSGSIZE
    ja .gfree
    lea rdi, [rbp + 8 + r13]
    mov rsi, [rsp + 88]
    add r13, rdx
    call copy_from_user
    test rax, rax
    jnz .gfree
    jmp .giov
.gsend:
    mov ecx, [rsp + 64]
    mov edx, [rsp + 72]
    test ecx, ecx
    jnz .gdst
    mov rax, -EDESTADDRREQ
    test dword [rbx + S_FLAGS], SF_CONN
    jz .gfree
    mov ecx, [rbx + S_RADDR]
    mov edx, [rbx + S_RPORT]
.gdst:
    mov rdi, rbp
    mov rsi, r13
    call dgram_send
.gfree:
    push rax
    mov rdi, rbp
    call kfree
    pop rax
    jmp .done
.nomem:
    mov rax, -ENOMEM
.done:
    push rax
    mov rdi, r15
    call file_put
    pop rax
.out:
    add rsp, 104
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ============================================================================
;  Ricevere
; ============================================================================
; deadline: rbx = socket -> rcx = tick di scadenza di SO_RCVTIMEO (0 = nessuna)
deadline:
    mov rcx, [rbx + S_RCVTIMEO]
    test rcx, rcx
    jz .r
    add rcx, [ticks]
.r:
    ret

; stream_recv: rbx = socket, r15 = file, r12 = buffer utente, r13 = byte,
; r14d = flag -> rax = byte letti (0 = l'altro capo ha chiuso) o -errno
stream_recv:
    push rbp
    sub rsp, 32
    xor ebp, ebp
    test r13, r13
    jz .ret
    mov edi, BOUNCE
    call kmalloc
    test rax, rax
    jz .nomem
    mov [rsp], rax
    call deadline
    mov [rsp + 8], rcx
.wait:
    cli
    mov rcx, [rbx + S_RXLEN]
    test rcx, rcx
    jnz .data
    test rbp, rbp               ; qualcosa c'e' gia': basta cosi'
    jz .empty
    test r14d, MSG_WAITALL
    jz .finish
.empty:
    xor eax, eax
    test dword [rbx + S_FLAGS], SF_FINRCVD
    jnz .eof
    mov eax, [rbx + S_ERR]
    test eax, eax
    jnz .soerr
    mov eax, [rbx + S_STATE]
    cmp eax, ST_CLOSED
    je .closed
    cmp eax, ST_LISTEN
    je .closed
    mov rax, -EAGAIN
    test dword [r15 + F_FLAGS], O_NONBLOCK
    jnz .error
    test r14d, MSG_DONTWAIT
    jnz .error
    mov rcx, [rsp + 8]
    call sock_block
    test rax, rax
    jz .wait
    jmp .error
.data:
    mov rdx, r13
    sub rdx, rbp
    cmp rcx, rdx
    jbe .d1
    mov rcx, rdx
.d1:
    cmp rcx, BOUNCE
    jbe .d2
    mov ecx, BOUNCE
.d2:
    mov [rsp + 16], rcx         ; byte di questo giro
    mov rax, [rbx + S_RXHEAD]
    mov rsi, [rbx + S_RXBUF]
    add rsi, rax
    mov rdi, [rsp]
    mov edx, TCP_BUF
    sub edx, eax
    cmp rdx, rcx
    jae .one
    sub rcx, rdx
    xchg rcx, rdx
    rep movsb
    mov rsi, [rbx + S_RXBUF]
    mov rcx, rdx
.one:
    rep movsb
    test r14d, MSG_PEEK
    jnz .peek
    mov rcx, [rsp + 16]
    sub [rbx + S_RXLEN], rcx
    add rcx, [rbx + S_RXHEAD]
    and ecx, TCP_BUF - 1
    mov [rbx + S_RXHEAD], rcx
    call tcp_window_update
.peek:
    sti
    lea rdi, [r12 + rbp]
    mov rsi, [rsp]
    mov rdx, [rsp + 16]
    call copy_to_user
    test rax, rax
    jnz .error
    add rbp, [rsp + 16]
    test r14d, MSG_PEEK
    jnz .finish
    cmp rbp, r13
    jb .wait
    jmp .finish
.soerr:
    mov dword [rbx + S_ERR], 0
    neg rax
    jmp .error
.closed:
    xor eax, eax                ; chiuso senza errori: fine dei dati
    cmp dword [rbx + S_RADDR], 0
    jne .eof
    mov rax, -ENOTCONN
    jmp .error
.eof:
.error:
    sti
    test rbp, rbp
    jz .free
.finish:
    sti
    mov rax, rbp
.free:
    push rax
    mov rdi, [rsp + 8]
    call kfree
    pop rax
    add rsp, 32
    pop rbp
    ret
.ret:
    xor eax, eax
    add rsp, 32
    pop rbp
    ret
.nomem:
    mov rax, -ENOMEM
    add rsp, 32
    pop rbp
    ret

; dgram_get: rbx = socket, r15 = file, r14d = flag -> rax = datagramma (da
; liberare con kfree) o -errno
dgram_get:
    push r12
    call deadline
    mov r12, rcx
.wait:
    cli
    mov rax, [rbx + S_RXBUF]
    test rax, rax
    jnz .have
    mov rax, -EAGAIN
    test dword [r15 + F_FLAGS], O_NONBLOCK
    jnz .out
    test r14d, MSG_DONTWAIT
    jnz .out
    mov rcx, r12
    call sock_block
    test rax, rax
    jz .wait
    jmp .out
.have:
    test r14d, MSG_PEEK
    jnz .copy
    mov rcx, [rax + DG_NEXT]
    mov [rbx + S_RXBUF], rcx
    test rcx, rcx
    jnz .cnt
    mov qword [rbx + S_RXHEAD], 0
.cnt:
    mov rcx, [rax + DG_LEN]
    sub [rbx + S_RXLEN], rcx
    jmp .out
.copy:                          ; MSG_PEEK: una copia, l'originale resta in coda
    push r13
    mov r13, rax
    mov rdi, [r13 + DG_LEN]
    add rdi, DG_DATA
    call kmalloc
    test rax, rax
    jz .nomem
    mov rdi, rax
    mov rsi, r13
    mov rcx, [r13 + DG_LEN]
    add rcx, DG_DATA
    rep movsb
    pop r13
    jmp .out
.nomem:
    pop r13
    mov rax, -ENOMEM
.out:
    sti
    pop r12
    ret

; recvfrom(fd, buf, len, flags, addr, addrlenptr)
sys_recvfrom:
    call is_unix                ; socket Unix (Wayland): vedi unix.asm
    test eax, eax
    jnz ux_recvfrom
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    mov r12, rsi
    mov r13, rdx
    mov r14d, ecx
    mov [rsp], r8
    mov [rsp + 8], r9
    call fd_socket
    jc .out
    mov r15, rax
    mov rbx, rdx
    inc qword [r15 + F_REFS]
    cmp dword [rbx + S_TYPE], SOCK_STREAM
    jne .dgram
    call stream_recv
    jmp .done
.dgram:
    call dgram_get
    IFERR .done
    mov rbp, rax
    mov rdx, [rbp + DG_LEN]
    cmp rdx, r13
    jbe .n
    mov rdx, r13                ; il resto del datagramma si perde
.n:
    mov r13, rdx
    mov rdi, r12
    lea rsi, [rbp + DG_DATA]
    test rdx, rdx
    jz .addr
    call copy_to_user
    test rax, rax
    jnz .free
.addr:
    mov rdi, [rsp]
    mov rsi, [rsp + 8]
    mov eax, [rbp + DG_ADDR]
    mov ecx, [rbp + DG_PORT]
    call put_sin
    test rax, rax
    jnz .free
    mov rax, r13
.free:
    push rax
    mov rdi, rbp
    call kfree
    pop rax
.done:
    push rax
    mov rdi, r15
    call file_put
    pop rax
.out:
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; sock_read: rdi = file, rsi = buffer utente, rdx = byte (da read)
sock_read:
    mov rax, [rdi + F_INODE]
    mov rax, [rax + I_DATA]
    cmp dword [rax + S_TYPE], SOCK_UNIX
    je ux_read
    mov rax, rdi                ; come recvfrom, ma il file c'e' gia'
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    mov r15, rax
    mov r12, rsi
    mov r13, rdx
    xor r14d, r14d
    mov qword [rsp], 0
    mov qword [rsp + 8], 0
    mov rbx, [r15 + F_INODE]
    mov rbx, [rbx + I_DATA]
    inc qword [r15 + F_REFS]
    cmp dword [rbx + S_TYPE], SOCK_STREAM
    jne sys_recvfrom.dgram
    call stream_recv
    jmp sys_recvfrom.done

; recvmsg(fd, msghdr, flags)
sys_recvmsg:
    call is_unix                ; socket Unix (Wayland): vedi unix.asm
    test eax, eax
    jnz ux_recvmsg
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 120
    mov [rsp + 104], rsi        ; msghdr dell'utente
    mov r14d, edx
    call fd_socket
    jc .out
    mov r15, rax
    mov rbx, rdx
    inc qword [r15 + F_REFS]
    mov rdi, rsp
    mov rsi, [rsp + 104]
    mov edx, 56
    call copy_from_user
    test rax, rax
    jnz .done
    mov dword [rsp + 48], 0     ; msg_flags
    mov qword [rsp + 40], 0     ; msg_controllen: nessun dato di controllo
    cmp dword [rbx + S_TYPE], SOCK_STREAM
    jne .dgram
    mov dword [rsp + 8], 0      ; nessun indirizzo
    xor ebp, ebp                ; byte letti
    mov qword [rsp + 80], 0
.siov:
    mov rax, [rsp + 80]
    cmp rax, [rsp + 24]
    jae .sdone
    shl rax, 4
    add rax, [rsp + 16]
    lea rdi, [rsp + 88]
    mov rsi, rax
    mov edx, 16
    call copy_from_user
    test rax, rax
    jnz .serr
    inc qword [rsp + 80]
    mov r12, [rsp + 88]
    mov r13, [rsp + 96]
    test r13, r13
    jz .siov
    test rbp, rbp               ; dopo il primo pezzo non si aspetta piu'
    jz .sread
    or r14d, MSG_DONTWAIT
.sread:
    call stream_recv
    test rax, rax
    js .serr
    add rbp, rax
    cmp rax, r13
    je .siov
.sdone:
    mov rax, rbp
    jmp .hdr
.serr:
    test rbp, rbp
    jnz .sdone
    jmp .done
.dgram:
    call dgram_get
    IFERR .done
    mov rbp, rax
    xor r13d, r13d              ; byte consegnati
    mov qword [rsp + 80], 0
.diov:
    cmp r13, [rbp + DG_LEN]
    jae .dname
    mov rax, [rsp + 80]
    cmp rax, [rsp + 24]
    jae .trunc
    shl rax, 4
    add rax, [rsp + 16]
    lea rdi, [rsp + 88]
    mov rsi, rax
    mov edx, 16
    call copy_from_user
    test rax, rax
    jnz .dfree
    inc qword [rsp + 80]
    mov rdx, [rbp + DG_LEN]
    sub rdx, r13
    cmp rdx, [rsp + 96]
    jbe .dn
    mov rdx, [rsp + 96]
.dn:
    test rdx, rdx
    jz .diov
    mov rdi, [rsp + 88]
    lea rsi, [rbp + DG_DATA + r13]
    add r13, rdx
    call copy_to_user
    test rax, rax
    jnz .dfree
    jmp .diov
.trunc:
    or dword [rsp + 48], MSG_TRUNC
.dname:
    cmp qword [rsp], 0          ; chi l'ha mandato
    je .dnoname
    sub rsp, 16
    mov word [rsp], 2
    mov eax, [rbp + DG_PORT]
    xchg al, ah
    mov [rsp + 2], ax
    mov eax, [rbp + DG_ADDR]
    mov [rsp + 4], eax
    mov qword [rsp + 8], 0
    mov edx, [rsp + 16 + 8]
    cmp edx, 16
    jbe .dnl
    mov edx, 16
.dnl:
    mov [rsp + 16 + 8], edx
    mov rdi, [rsp + 16]
    mov rsi, rsp
    call copy_to_user
    add rsp, 16
    test rax, rax
    jnz .dfree
    jmp .dok
.dnoname:
    mov dword [rsp + 8], 0
.dok:
    mov rax, r13
.dfree:
    push rax
    mov rdi, rbp
    call kfree
    pop rax
    test rax, rax
    js .done
.hdr:
    push rax                    ; namelen, controllen e flag tornano all'utente
    mov rdi, [rsp + 8 + 104]
    lea rsi, [rsp + 8]
    mov edx, 56
    call copy_to_user
    mov rcx, rax
    pop rax
    test rcx, rcx
    jz .done
    mov rax, rcx
.done:
    push rax
    mov rdi, r15
    call file_put
    pop rax
.out:
    add rsp, 120
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ============================================================================
;  Datagrammi in arrivo (chiamati dallo stack, a interrupt disabilitati)
; ============================================================================
; dg_enqueue: rbx = socket, rsi = dati, rdx = byte, ecx = IP di chi l'ha
; mandato, r8d = porta
dg_enqueue:
    mov rax, [rbx + S_RXLEN]
    add rax, rdx
    cmp rax, DGQ_MAX
    ja .ret                     ; coda piena: il datagramma si perde
    push r12
    push r13
    push r14
    push r15
    mov r12, rsi
    mov r13, rdx
    mov r14d, ecx
    mov r15d, r8d
    lea rdi, [rdx + DG_DATA]
    call kmalloc
    test rax, rax
    jz .out
    mov qword [rax + DG_NEXT], 0
    mov [rax + DG_LEN], r13
    mov [rax + DG_ADDR], r14d
    mov [rax + DG_PORT], r15d
    lea rdi, [rax + DG_DATA]
    mov rsi, r12
    mov rcx, r13
    rep movsb
    mov rcx, [rbx + S_RXHEAD]   ; in coda
    test rcx, rcx
    jz .first
    mov [rcx + DG_NEXT], rax
    jmp .tail
.first:
    mov [rbx + S_RXBUF], rax
.tail:
    mov [rbx + S_RXHEAD], rax
    add [rbx + S_RXLEN], r13
    mov rdi, rbx
    call sock_wake
.out:
    pop r15
    pop r14
    pop r13
    pop r12
.ret:
    ret

; udp_input: rdi = intestazione IP, rsi = datagramma UDP, rdx = byte
udp_input:
    cmp rdx, 8
    jb .ret
    movzx eax, word [rsi + 4]
    xchg al, ah
    cmp eax, 8
    jb .ret
    cmp rax, rdx
    ja .ret
    push rbx
    push r12
    push r13
    push r14
    mov r12, rdi
    mov r13, rsi
    mov r14d, eax               ; lunghezza UDP
    cmp word [r13 + 6], 0       ; checksum facoltativo
    je .find
    mov edx, [r12 + 12]
    mov ecx, [r12 + 16]
    add rdx, rcx
    add rdx, 0x1100
    movzx eax, word [r13 + 4]
    add rdx, rax
    mov rdi, r13
    mov rsi, r14
    call csum
    call csum_fold
    test eax, eax
    jnz .out
.find:
    movzx ecx, word [r13 + 2]
    xchg cl, ch                 ; porta di destinazione
    movzx edx, word [r13]
    xchg dl, dh                 ; porta di chi scrive
    mov r8d, [r12 + 12]
    mov r9d, [r12 + 16]
    mov rbx, [sock_list]
.l:
    test rbx, rbx
    jz .out
    cmp dword [rbx + S_TYPE], SOCK_DGRAM
    jne .n
    test dword [rbx + S_FLAGS], SF_DEAD
    jnz .n
    cmp [rbx + S_LPORT], ecx
    jne .n
    mov eax, [rbx + S_LADDR]
    test eax, eax
    jz .a_ok
    cmp eax, r9d
    je .a_ok
    cmp r9d, -1
    jne .n
.a_ok:
    test dword [rbx + S_FLAGS], SF_CONN
    jz .deliver
    cmp [rbx + S_RADDR], r8d
    jne .n
    cmp [rbx + S_RPORT], edx
    jne .n
.deliver:
    lea rsi, [r13 + 8]
    lea rax, [r14 - 8]
    mov ecx, r8d
    mov r8d, edx
    mov rdx, rax
    call dg_enqueue
    jmp .out
.n:
    mov rbx, [rbx + S_NEXT]
    jmp .l
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
.ret:
    ret

; raw_deliver: rdi = pacchetto IP intero (ICMP), rsi = byte -> una copia a
; ogni socket RAW
raw_deliver:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    mov rbx, [sock_list]
.l:
    test rbx, rbx
    jz .out
    cmp dword [rbx + S_TYPE], SOCK_RAW
    jne .n
    test dword [rbx + S_FLAGS], SF_DEAD
    jnz .n
    test dword [rbx + S_FLAGS], SF_CONN
    jz .deliver
    mov eax, [r12 + 12]
    cmp eax, [rbx + S_RADDR]
    jne .n
.deliver:
    mov rsi, r12
    mov rdx, r13
    mov ecx, [r12 + 12]
    xor r8d, r8d
    call dg_enqueue
.n:
    mov rbx, [rbx + S_NEXT]
    jmp .l
.out:
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  poll, ioctl
; ============================================================================
; sock_poll: rdi = file -> eax = eventi pronti
sock_poll:
    mov rax, [rdi + F_INODE]
    mov rdx, [rax + I_DATA]
    cmp dword [rdx + S_TYPE], SOCK_UNIX
    je ux_poll
    xor eax, eax
    cmp dword [rdx + S_TYPE], SOCK_STREAM
    je .tcp
    mov eax, POLLOUT
    cmp qword [rdx + S_RXBUF], 0
    je .ret
    or eax, POLLIN
.ret:
    ret
.tcp:
    mov ecx, [rdx + S_STATE]
    cmp ecx, ST_LISTEN
    jne .conn
    cmp qword [rdx + S_ACCQ], 0
    je .ret
    mov eax, POLLIN
    ret
.conn:
    cmp qword [rdx + S_RXLEN], 0
    je .nodata
    or eax, POLLIN
.nodata:
    test dword [rdx + S_FLAGS], SF_FINRCVD
    jz .nofin
    or eax, POLLIN              ; fine dei dati: read restituisce 0
.nofin:
    cmp dword [rdx + S_ERR], 0
    je .noerr
    or eax, POLLERR | POLLIN | POLLOUT
.noerr:
    cmp ecx, ST_CLOSED
    jne .open
    cmp dword [rdx + S_RADDR], 0
    je .fresh
    or eax, POLLHUP | POLLIN    ; connessione finita
    ret
.fresh:
    or eax, POLLOUT | POLLHUP   ; mai connesso
    ret
.open:
    cmp ecx, ST_EST
    je .wr
    cmp ecx, ST_CLOSE_WAIT
    jne .ret
.wr:
    mov rcx, TCP_BUF
    sub rcx, [rdx + S_TXLEN]
    cmp rcx, 2048
    jb .ret
    or eax, POLLOUT
    ret

; --- ioctl delle interfacce -----------------------------------------------------
section .rodata
if_lo:      db "lo", 0
if_eth0:    db "eth0", 0
section .text

; ifname: [r12] = struct ifreq -> eax = 1 (lo), 2 (eth0) o 0
ifname:
    xor eax, eax
    cmp word [r12], 'lo'
    jne .eth
    cmp byte [r12 + 2], 0
    jne .r
    mov eax, 1
    ret
.eth:
    cmp dword [r12], 'eth0'
    jne .r
    cmp byte [r12 + 4], 0
    jne .r
    cmp qword [nic_present], 0
    je .r
    mov eax, 2
.r:
    ret

; sock_ioctl: rdi = file, esi = richiesta, rdx = argomento dell'utente
sock_ioctl:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 136
    mov rbx, rdi
    mov r13d, esi
    mov r14, rdx
    mov r12, rsp                ; copia di lavoro dell'argomento
    cmp r13d, 0x541B            ; FIONREAD
    je .fionread
    cmp r13d, 0x5421            ; FIONBIO
    je .fionbio
    cmp r13d, 0x8912            ; SIOCGIFCONF
    je .ifconf
    cmp r13d, 0x890B            ; SIOCADDRT
    je .route
    cmp r13d, 0x890C            ; SIOCDELRT
    je .route
    mov eax, r13d
    and eax, 0xFF00
    cmp eax, 0x8900
    jne .notty
    mov rdi, r12
    mov rsi, r14
    mov edx, 40
    call copy_from_user
    test rax, rax
    jnz .out
    mov byte [r12 + 15], 0
    cmp r13d, 0x8910            ; SIOCGIFNAME: dall'indice al nome
    je .gifname
    call ifname
    test eax, eax
    jz .nodev
    mov ecx, eax                ; 1 = lo, 2 = eth0
    cmp r13d, 0x8913
    je .gflags
    cmp r13d, 0x8914
    je .sflags
    cmp r13d, 0x8915
    je .gaddr
    cmp r13d, 0x8916
    je .saddr
    cmp r13d, 0x8917            ; SIOCGIFDSTADDR
    je .gaddr
    cmp r13d, 0x8919
    je .gbrd
    cmp r13d, 0x891A            ; SIOCSIFBRDADDR: si calcola da sola
    je .ok
    cmp r13d, 0x891B
    je .gmask
    cmp r13d, 0x891C
    je .smask
    cmp r13d, 0x891D            ; SIOCGIFMETRIC
    je .gzero
    cmp r13d, 0x8921
    je .gmtu
    cmp r13d, 0x8922            ; SIOCSIFMTU
    je .ok
    cmp r13d, 0x8927
    je .ghw
    cmp r13d, 0x8933
    je .gindex
    cmp r13d, 0x8942            ; SIOCGIFTXQLEN
    je .gtxq
    cmp r13d, 0x8970            ; SIOCGIFMAP
    je .gmap
    mov rax, -EINVAL
    jmp .out
.gflags:
    mov eax, 0x49               ; UP | LOOPBACK | RUNNING
    cmp ecx, 1
    je .w16
    mov eax, 0x1002             ; BROADCAST | MULTICAST
    cmp qword [net_up], 0
    je .w16
    or eax, 0x41                ; UP | RUNNING
.w16:
    mov [r12 + 16], ax
    jmp .put
.sflags:
    cmp ecx, 1
    je .ok
    movzx eax, word [r12 + 16]
    and eax, 1
    cmp dword [my_ip], 0
    jne .sf
    xor eax, eax
.sf:
    mov [net_up], rax
    jmp .ok
.gaddr:
    mov eax, 0x0100007F
    cmp ecx, 1
    je .wsin
    mov eax, [my_ip]
    test eax, eax
    jnz .wsin
    mov rax, -EADDRNOTAVAIL
    jmp .out
.wsin:
    mov qword [r12 + 16], 0
    mov qword [r12 + 24], 0
    mov word [r12 + 16], 2
    mov [r12 + 20], eax
    jmp .put
.saddr:
    cmp ecx, 1
    je .ok
    mov eax, [r12 + 20]
    mov [my_ip], eax
    xor ecx, ecx
    test eax, eax
    setnz cl
    mov [net_up], rcx
    cmp dword [my_mask], 0
    jne .ok
    mov dword [my_mask], 0x00FFFFFF
    jmp .ok
.gbrd:
    mov eax, 0x0100007F
    cmp ecx, 1
    je .wsin
    mov eax, [my_mask]
    not eax
    or eax, [my_ip]
    jmp .wsin
.gmask:
    mov eax, 0x000000FF
    cmp ecx, 1
    je .wsin
    mov eax, [my_mask]
    jmp .wsin
.smask:
    cmp ecx, 1
    je .ok
    mov eax, [r12 + 20]
    mov [my_mask], eax
    jmp .ok
.gzero:
    mov dword [r12 + 16], 0
    jmp .put
.gmtu:
    mov dword [r12 + 16], 65536
    cmp ecx, 1
    je .put
    mov dword [r12 + 16], 1500
    jmp .put
.gtxq:
    mov dword [r12 + 16], 1000
    jmp .put
.gmap:
    mov qword [r12 + 16], 0
    mov qword [r12 + 24], 0
    mov qword [r12 + 32], 0
    jmp .put
.ghw:
    mov qword [r12 + 16], 0
    mov qword [r12 + 24], 0
    mov word [r12 + 16], 772    ; ARPHRD_LOOPBACK
    cmp ecx, 1
    je .put
    mov word [r12 + 16], 1      ; ARPHRD_ETHER
    mov eax, [my_mac]
    mov [r12 + 18], eax
    mov ax, [my_mac + 4]
    mov [r12 + 22], ax
    jmp .put
.gindex:
    mov [r12 + 16], ecx
    jmp .put
.gifname:
    mov eax, [r12 + 16]
    mov qword [r12], 0
    mov qword [r12 + 8], 0
    cmp eax, 1
    jne .gn2
    mov word [r12], 'lo'
    jmp .put
.gn2:
    cmp eax, 2
    jne .nodev
    cmp qword [nic_present], 0
    je .nodev
    mov dword [r12], 'eth0'
.put:
    mov rdi, r14
    mov rsi, r12
    mov edx, 40
    call copy_to_user
    jmp .out
.ok:
    xor eax, eax
    jmp .out
.nodev:
    mov rax, -ENODEV_
    jmp .out
.route:                         ; struct rtentry: gateway all'offset 24
    mov rdi, r12
    mov rsi, r14
    mov edx, 120
    call copy_from_user
    test rax, rax
    jnz .out
    xor eax, eax
    cmp r13d, 0x890C
    je .setgw
    test word [r12 + 56], 2     ; RTF_GATEWAY: la rotta predefinita
    jz .ok
    mov eax, [r12 + 28]
.setgw:
    mov [my_gw], eax
    jmp .ok
.ifconf:                        ; elenco delle interfacce con indirizzo
    mov rdi, r12
    mov rsi, r14
    mov edx, 16
    call copy_from_user
    test rax, rax
    jnz .out
    lea rdi, [r12 + 16]         ; due voci da 40 byte
    xor eax, eax
    mov ecx, 10
    rep stosq
    mov word [r12 + 16], 'lo'
    mov word [r12 + 32], 2
    mov dword [r12 + 36], 0x0100007F
    mov r13d, 40
    cmp qword [net_up], 0
    je .ic_len
    mov dword [r12 + 56], 'eth0'
    mov word [r12 + 72], 2
    mov eax, [my_ip]
    mov [r12 + 76], eax
    mov r13d, 80
.ic_len:
    mov rdi, [r12 + 8]          ; buffer dell'utente (NULL: solo la misura)
    test rdi, rdi
    jz .ic_put
    cmp r13d, [r12]
    jbe .ic_copy
    mov r13d, [r12]
.ic_copy:
    lea rsi, [r12 + 16]
    mov edx, r13d
    call copy_to_user
    test rax, rax
    jnz .out
.ic_put:
    mov [r12], r13d
    mov rdi, r14
    mov rsi, r12
    mov edx, 4
    call copy_to_user
    jmp .out
.fionread:
    mov rax, [rbx + F_INODE]
    mov rax, [rax + I_DATA]
    mov rcx, [rax + S_RXLEN]
    cmp dword [rax + S_TYPE], SOCK_STREAM
    je .fr
    xor ecx, ecx
    mov rax, [rax + S_RXBUF]
    test rax, rax
    jz .fr
    mov rcx, [rax + DG_LEN]
.fr:
    mov [r12], ecx
    mov rdi, r14
    mov rsi, r12
    mov edx, 4
    call copy_to_user
    jmp .out
.fionbio:
    mov rdi, r12
    mov rsi, r14
    mov edx, 4
    call copy_from_user
    test rax, rax
    jnz .out
    and dword [rbx + F_FLAGS], ~O_NONBLOCK
    cmp dword [r12], 0
    je .ok
    or dword [rbx + F_FLAGS], O_NONBLOCK
    jmp .ok
.notty:
    mov rax, -ENOTTY
.out:
    add rsp, 136
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  select / pselect6 (sopra file_poll, come poll)
; ============================================================================
; pselect6(nfds, r, w, e, timespec, sigmask)
sys_pselect6:
    test r8, r8
    jz sel_forever
    push rdi
    push rsi
    push rdx
    push rcx
    sub rsp, 16
    mov rdi, rsp
    mov rsi, r8
    mov edx, 16
    call copy_from_user
    mov r8, [rsp]
    mov r9, [rsp + 8]
    add rsp, 16
    pop rcx
    pop rdx
    pop rsi
    pop rdi
    test rax, rax
    jnz sel_ret
    imul r8, r8, 1000           ; secondi -> ms
    mov rax, r9
    push rdx
    add rax, 999999
    xor edx, edx
    mov r9d, 1000000
    div r9                      ; nanosecondi -> ms (per eccesso)
    pop rdx
    add r8, rax
    jmp sel_go

; select(nfds, r, w, e, timeval)
sys_select:
    test r8, r8
    jz sel_forever
    push rdi
    push rsi
    push rdx
    push rcx
    sub rsp, 16
    mov rdi, rsp
    mov rsi, r8
    mov edx, 16
    call copy_from_user
    mov r8, [rsp]
    mov r9, [rsp + 8]
    add rsp, 16
    pop rcx
    pop rdx
    pop rsi
    pop rdi
    test rax, rax
    jnz sel_ret
    imul r8, r8, 1000
    mov rax, r9
    push rdx
    xor edx, edx
    mov r9d, 1000
    div r9                      ; microsecondi -> ms
    test rdx, rdx
    jz .exact
    inc rax
.exact:
    pop rdx
    add r8, rax
    jmp sel_go
sel_forever:
    mov r8, -1
; sel_go: edi = nfds, rsi/rdx/rcx = insiemi (o 0), r8 = attesa in tick (-1 = infinita)
; Insiemi di FD_MAX (1024) bit: richiesti in [rsp+24+k*128], risultati in [rsp+SEL_OUT+k*128]
SEL_OUT equ 24 + 3 * 128
SEL_FRAME equ SEL_OUT + 3 * 128 + 8
sel_go:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, SEL_FRAME
    mov [rsp], rsi              ; puntatori dell'utente
    mov [rsp + 8], rdx
    mov [rsp + 16], rcx
    mov r12d, edi
    mov r14, r8
    cmp r12d, FD_MAX
    ja .inval
    lea rdi, [rsp + 24]         ; insiemi chiesti a zero
    xor eax, eax
    mov ecx, 3 * 128 / 8
    rep stosq
    lea r13d, [r12 + 63]
    shr r13d, 6
    shl r13d, 3                 ; byte da leggere e scrivere (a unsigned long)
    xor ebx, ebx
.rd:
    mov rsi, [rsp + rbx*8]
    test rsi, rsi
    jz .rdn
    test r13d, r13d
    jz .rdn
    mov rdi, rbx
    shl rdi, 7
    lea rdi, [rsp + 24 + rdi]
    mov edx, r13d
    call copy_from_user
    test rax, rax
    jnz .out
.rdn:
    inc ebx
    cmp ebx, 3
    jne .rd
    mov r15, -1                 ; scadenza
    cmp r14, -1
    je .scan
    mov r15, r14
    add r15, [mticks]
.scan:
    lea rdi, [rsp + SEL_OUT]    ; risultati
    xor eax, eax
    mov ecx, 3 * 128 / 8
    rep stosq
    xor ebp, ebp                ; quanti pronti
    xor ebx, ebx
.fd:
    cmp ebx, r12d
    jae .scanned
    bt [rsp + 24], rbx
    jc .ask
    bt [rsp + 24 + 128], rbx
    jc .ask
    bt [rsp + 24 + 256], rbx
    jnc .next
.ask:
    mov rdi, rbx
    call fd_get
    test rax, rax
    jz .badf
    mov rdi, rax
    call file_poll
    bt [rsp + 24], rbx
    jnc .w
    test eax, POLLIN | POLLHUP | POLLERR
    jz .w
    bts [rsp + SEL_OUT], rbx
    inc ebp
.w:
    bt [rsp + 24 + 128], rbx
    jnc .next
    test eax, POLLOUT | POLLERR
    jz .next
    bts [rsp + SEL_OUT + 128], rbx
    inc ebp
.next:
    inc ebx
    jmp .fd
.scanned:
    test ebp, ebp
    jnz .result
    test r14, r14
    jz .result                  ; attesa zero: solo una verifica
    cmp r15, -1
    je .sleep
    cmp [mticks], r15
    jae .result
.sleep:
    cli
    call signal_pending
    test rax, rax
    jnz .eintr
    mov rax, [cur_task]         ; con scadenza: fine_deadlines sveglia in orario
    xor ecx, ecx
    cmp r15, -1
    je .nodl
    mov rcx, r15
.nodl:
    mov [rax + T_DEADLINE], rcx
    mov rdi, poll_chan
    call sleep_on
    mov rax, [cur_task]
    mov qword [rax + T_DEADLINE], 0
    sti
    jmp .scan
.result:
    xor ebx, ebx
.wr:
    mov rdi, [rsp + rbx*8]
    test rdi, rdi
    jz .wrn
    test r13d, r13d
    jz .wrn
    mov rsi, rbx
    shl rsi, 7
    lea rsi, [rsp + SEL_OUT + rsi]
    mov edx, r13d
    call copy_to_user
    test rax, rax
    jnz .out
.wrn:
    inc ebx
    cmp ebx, 3
    jne .wr
    mov eax, ebp
    jmp .out
.eintr:
    sti
    mov rax, -EINTR
    jmp .out
.badf:
    mov rax, -EBADF
    jmp .out
.inval:
    mov rax, -EINVAL
.out:
    add rsp, SEL_FRAME
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
sel_ret:
    ret
