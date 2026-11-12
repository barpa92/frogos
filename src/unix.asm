; =============================================================================
;  Frog OS - unix.asm: socket AF_UNIX, quanto basta per Wayland
;  socket(AF_UNIX, SOCK_STREAM) + connect a un percorso che finisce con
;  "wayland-0" collega il programma al compositore del kernel (wl.asm).
;  sendmsg porta richieste (e file, con SCM_RIGHTS: i buffer condivisi);
;  recvmsg porta eventi (e il file con la mappa dei tasti).
;  Tra processi i socket Unix non ci sono ancora: ogni altro connect risponde
;  ECONNREFUSED, come quando dall'altra parte non ascolta nessuno.
; =============================================================================
bits 64
%include "vfs.inc"
%include "net.inc"

extern fd_socket, fd_get, fd_alloc, fd_cloexec, file_put, copy_from_user, copy_to_user
extern sock_block, sock_wake, kmalloc, kfree
extern wl_connect, wl_disconnect, wl_input, wl_out_pop, wl_poll, wl_take_fd, wl_put_fd

MSG_DONTWAIT     equ 0x40
MSG_CMSG_CLOEXEC equ 0x40000000
UX_CHUNK    equ 4096
POLLIN      equ 1
POLLOUT     equ 4
POLLHUP     equ 0x10
C_FLAGS     equ 48              ; come in wl.asm
C_NFD       equ 52

section .rodata
s_wayland:  db "wayland-0", 0
WL_NAMELEN  equ 9

section .bss
ux_buf:     resb UX_CHUNK       ; appoggio tra la memoria dell'utente e il compositore

section .text
global is_unix, ux_connect, ux_sendmsg, ux_recvmsg, ux_sendto, ux_recvfrom
global ux_read, ux_write, ux_poll, ux_release

; is_unix: rdi = fd -> eax = 1 se e' un socket Unix. Tiene tutti i registri
; degli argomenti: le chiamate di sistema lo usano prima di ogni altra cosa.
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

; connect(fd, sockaddr_un, len)
ux_connect:
    push rbx
    push r12
    push r13
    sub rsp, 112
    mov r12, rsi
    mov r13d, edx
    call fd_socket
    jc .out
    mov rbx, rdx
    mov rax, -EISCONN
    cmp qword [rbx + S_RXBUF], 0
    jne .out
    mov rax, -EINVAL
    cmp r13d, 3
    jb .out
    cmp r13d, 110
    ja .out
    mov rdi, rsp
    mov rsi, r12
    mov edx, r13d
    call copy_from_user
    test rax, rax
    jnz .out
    mov byte [rsp + r13], 0
    mov rax, -EAFNOSUPPORT
    cmp word [rsp], 1
    jne .out
    lea rdi, [rsp + 2]          ; l'ultimo pezzo del percorso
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
    mov rax, -ECONNREFUSED
    jne .out
    mov rdi, rbx
    call wl_connect
.out:
    add rsp, 112
    pop r13
    pop r12
    pop rbx
    ret

; send_data: rbx = socket, r12 = dati dell'utente, r13 = byte -> rax
send_data:
    push rbp
    push r14
    xor ebp, ebp
.l:
    mov rax, -ENOTCONN
    mov rdi, [rbx + S_RXBUF]
    test rdi, rdi
    jz .err
    mov rax, -EPIPE
    test dword [rdi + C_FLAGS], 1
    jnz .err
    mov r14, r13
    sub r14, rbp
    jz .done
    cmp r14, UX_CHUNK
    jbe .n
    mov r14d, UX_CHUNK
.n:
    mov rdi, ux_buf
    lea rsi, [r12 + rbp]
    mov rdx, r14
    call copy_from_user
    test rax, rax
    jnz .err
    pushfq
    cli
    mov rdi, [rbx + S_RXBUF]
    mov rsi, ux_buf
    mov rdx, r14
    call wl_input               ; le richieste si eseguono qui, subito
    popfq
    add rbp, r14
    jmp .l
.err:
    test rbp, rbp
    jz .out
.done:
    mov rax, rbp
.out:
    pop r14
    pop rbp
    ret

; recv_data: rbx = socket, r15 = file, r12 = buffer dell'utente, r13 = byte,
; r14d = flag -> rax (0 = l'altro capo ha chiuso)
recv_data:
    push rbp
    xor ebp, ebp
.l:
    cli
    mov rdi, [rbx + S_RXBUF]
    mov rax, -ENOTCONN
    test rdi, rdi
    jz .fail
    call wl_poll
    test eax, 1
    jnz .data
    test eax, 2
    jnz .eof
    test rbp, rbp
    jnz .eof                    ; qualcosa e' gia' stato consegnato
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
    mov rdx, r13
    sub rdx, rbp
    jz .eof
    cmp rdx, UX_CHUNK
    jbe .n
    mov edx, UX_CHUNK
.n:
    mov rdi, [rbx + S_RXBUF]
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
    jb .l                       ; c'e' ancora posto: altri eventi, se pronti
    mov rax, rbp
.out:
    pop rbp
    ret

; sendmsg(fd, msghdr, flags)
ux_sendmsg:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 168                ; msghdr (56), iovec (16), dati di controllo (96)
    mov r12, rsi
    call fd_socket
    jc .out
    mov r15, rax
    mov rbx, rdx
    inc qword [r15 + F_REFS]
    mov rdi, rsp
    mov rsi, r12
    mov edx, 56
    call copy_from_user
    test rax, rax
    jnz .done
    mov rax, -ENOTCONN
    cmp qword [rbx + S_RXBUF], 0
    je .done
    mov rdx, [rsp + 40]         ; msg_controllen: file in viaggio (SCM_RIGHTS)?
    cmp rdx, 16
    jb .data
    cmp rdx, 96
    jbe .cl
    mov edx, 96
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
    mov r14d, 16
.fd:
    lea rax, [r14 + 4]
    cmp rax, r13
    ja .cnext
    lea rax, [rsp + 72 + rbp]
    movsxd rdi, dword [rax + r14]
    call fd_get
    test rax, rax
    jz .fdn
    inc qword [rax + F_REFS]
    mov rsi, rax
    pushfq
    cli
    mov rdi, [rbx + S_RXBUF]
    call wl_put_fd
    popfq
.fdn:
    add r14, 4
    jmp .fd
.cnext:
    lea rbp, [rbp + r13 + 7]
    and rbp, -8
    jmp .cmsg
.data:
    xor ebp, ebp                ; byte spediti
    xor r14d, r14d              ; indice del pezzo
.iov:
    cmp r14, [rsp + 24]
    jae .sent
    mov rsi, r14
    shl rsi, 4
    add rsi, [rsp + 16]
    lea rdi, [rsp + 56]
    mov edx, 16
    call copy_from_user
    test rax, rax
    jnz .serr
    inc r14
    mov r12, [rsp + 56]
    mov r13, [rsp + 64]
    test r13, r13
    jz .iov
    call send_data
    test rax, rax
    js .serr
    add rbp, rax
    jmp .iov
.serr:
    test rbp, rbp
    jz .done
.sent:
    mov rax, rbp
.done:
    push rax
    mov rdi, r15
    call file_put
    pop rax
.out:
    add rsp, 168
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; recvmsg(fd, msghdr, flags)
ux_recvmsg:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 136                ; msghdr (56), iovec (16), msghdr dell'utente, cmsg (48)
    mov [rsp + 72], rsi
    mov r14d, edx
    call fd_socket
    jc .out
    mov r15, rax
    mov rbx, rdx
    inc qword [r15 + F_REFS]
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
    cmp rax, r13
    je .iov
    jmp .got
.rerr:
    test rbp, rbp
    jz .done
.got:
    ; file in arrivo (la mappa dei tasti): diventano descrittori di chi legge
    mov qword [rsp + 88], 16    ; lunghezza del cmsg costruito
    cmp qword [rsp + 32], 0
    je .nofd
.fdl:
    mov rax, [rsp + 88]
    lea rcx, [rax + 4 + 7]
    and rcx, -8
    cmp rcx, [rsp + 40]         ; c'e' posto nel buffer di controllo?
    ja .fdone
    cmp rax, 16 + 4 * 4
    jae .fdone
    pushfq
    cli
    mov rdi, [rbx + S_RXBUF]
    xor eax, eax
    test rdi, rdi
    jz .nt
    call wl_take_fd
.nt:
    popfq
    test rax, rax
    jz .fdone
    mov r12, rax
    mov rdi, rax
    xor esi, esi
    call fd_alloc
    test rax, rax
    js .fdfail
    test r14d, MSG_CMSG_CLOEXEC
    jz .nce
    mov byte [fd_cloexec + rax], 1
.nce:
    mov rcx, [rsp + 88]
    mov [rsp + 96 + rcx], eax
    add qword [rsp + 88], 4
    jmp .fdl
.fdfail:
    mov rdi, r12
    call file_put
.fdone:
    mov rax, [rsp + 88]
    cmp rax, 16
    je .nofd
    mov [rsp + 96], rax         ; cmsg_len
    mov dword [rsp + 96 + 8], 1 ; SOL_SOCKET
    mov dword [rsp + 96 + 12], 1 ; SCM_RIGHTS
    lea rdx, [rax + 7]
    and rdx, -8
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
    mov rdi, r15
    call file_put
    pop rax
.out:
    add rsp, 136
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; sendto(fd, buf, len, ...) e write
ux_sendto:
    push rbx
    push r12
    push r13
    push r15
    mov r12, rsi
    mov r13, rdx
    call fd_socket
    jc .out
    mov r15, rax
    mov rbx, rdx
    inc qword [r15 + F_REFS]
    call send_data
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

ux_write:                       ; rdi = file, rsi = buffer, rdx = byte
    push rbx
    push r12
    push r13
    push r15
    mov r15, rdi
    mov r12, rsi
    mov r13, rdx
    mov rbx, [r15 + F_INODE]
    mov rbx, [rbx + I_DATA]
    inc qword [r15 + F_REFS]
    call send_data
    push rax
    mov rdi, r15
    call file_put
    pop rax
    pop r15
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
    call recv_data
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
    call recv_data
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

; ux_poll: rdx = socket -> eax = eventi di poll
ux_poll:
    mov rdi, [rdx + S_RXBUF]
    mov eax, POLLOUT | POLLHUP
    test rdi, rdi
    jz .ret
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

; ux_release: rbx = socket che si chiude (interrupt disabilitati)
ux_release:
    mov rdi, [rbx + S_RXBUF]
    test rdi, rdi
    jz .ret
    mov qword [rbx + S_RXBUF], 0
    jmp wl_disconnect
.ret:
    ret
