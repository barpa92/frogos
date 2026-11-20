; =============================================================================
;  Frog OS - epoll.asm: epoll ed eventfd
;    - epoll: una lista di descrittori da sorvegliare, tenuta nel kernel
;      (epoll_create1, epoll_ctl, epoll_wait/pwait). Sotto usa file_poll,
;      come poll e select. EPOLLET: si segnala solo cio' che e' cambiato.
;    - eventfd: un contatore a 64 bit su cui si puo' dormire (le librerie lo
;      usano per svegliare il proprio ciclo di eventi)
; =============================================================================
bits 64
%include "vfs.inc"
%include "task.inc"

extern kmalloc, inode_new, file_new, file_put, fd_alloc, fd_get, fd_cloexec, file_poll, file_gen
extern cur_task
extern copy_to_user, copy_from_user, sleep_on, wakeup, poll_chan, ticks, signal_pending, mticks

EP_MAX      equ 128
E_FD        equ 0               ; dword (-1 = libero)
E_EVENTS    equ 4               ; dword
E_DATA      equ 8
E_FILE      equ 16
E_LAST      equ 24              ; dword: cio' che e' gia' stato segnalato (EPOLLET)
E_GEN       equ 28              ; dword: l'attivita' del file a quel momento (file_gen)
E_SIZE      equ 32
EPOLLONESHOT equ 1 << 30
EPOLLET     equ 1 << 31
POLLIN      equ 1
POLLOUT     equ 4
POLLERR     equ 8
POLLHUP     equ 0x10
EINTR       equ 4
EAGAIN      equ 11

section .text
global sys_epoll_create, sys_epoll_create1, sys_epoll_ctl, sys_epoll_wait, sys_epoll_pwait
global sys_eventfd, sys_eventfd2, ep_poll, efd_poll, efd_read, efd_write

; anon_fd: rbx = inode gia' pronto, esi = flag di open (O_CLOEXEC, O_NONBLOCK) -> rax = fd
anon_fd:
    push r12
    push r13
    mov r12d, esi
    mov rdi, rbx
    and esi, O_NONBLOCK
    or esi, O_RDWR
    call file_new
    test rax, rax
    jz .nomem
    mov r13, rax
    mov rdi, rax
    xor esi, esi
    call fd_alloc
    test rax, rax
    js .fail
    test r12d, O_CLOEXEC
    jz .out
    mov byte [fd_cloexec + rax], 1
    jmp .out
.fail:
    push rax
    mov rdi, r13
    call file_put
    pop rax
    jmp .out
.nomem:
    mov rax, -ENOMEM
.out:
    pop r13
    pop r12
    ret

sys_epoll_create:
    xor edi, edi
sys_epoll_create1:
    push rbx
    push r12
    mov r12d, edi
    mov edi, S_IFCHR | 0o600
    call inode_new
    test rax, rax
    jz .nomem
    mov rbx, rax
    mov qword [rbx + I_DEV], DEV_EPOLL
    mov edi, EP_MAX * E_SIZE
    call kmalloc
    test rax, rax
    jz .nomem
    mov [rbx + I_DATA], rax
    mov qword [rbx + I_CAP], EP_MAX * E_SIZE    ; liberata insieme all'inode
    mov rdi, rax
    mov ecx, EP_MAX
.clr:
    mov dword [rdi + E_FD], -1
    add rdi, E_SIZE
    dec ecx
    jnz .clr
    mov esi, r12d
    call anon_fd
    jmp .out
.nomem:
    mov rax, -ENOMEM
.out:
    pop r12
    pop rbx
    ret

; ep_table: rdi = fd di epoll -> rax = tabella (o -errno)
ep_table:
    call fd_get
    test rax, rax
    jz .badf
    mov rax, [rax + F_INODE]
    mov ecx, [rax + I_MODE]
    and ecx, S_IFMT
    cmp ecx, S_IFCHR
    jne .inval
    cmp qword [rax + I_DEV], DEV_EPOLL
    jne .inval
    mov rax, [rax + I_DATA]
    ret
.badf:
    mov rax, -EBADF
    ret
.inval:
    mov rax, -EINVAL
    ret

; epoll_ctl(epfd, op, fd, event)
sys_epoll_ctl:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 16
    mov r12d, esi
    mov r13d, edx
    mov r14, rcx
    call ep_table
    cmp rax, -4095
    jae .out
    mov rbx, rax
    movsxd rdi, r13d
    call fd_get
    test rax, rax
    jz .badf
    mov r15, rax
    cmp r12d, 2                 ; EPOLL_CTL_DEL non ha bisogno dell'evento
    je .find
    mov rdi, rsp
    mov rsi, r14
    mov edx, 12
    call copy_from_user
    test rax, rax
    jnz .out
.find:
    xor ecx, ecx                ; c'e' gia'?
    mov rdx, -1                 ; primo posto libero
.l:
    mov rax, rcx
    shl rax, 5
    add rax, rbx
    cmp dword [rax + E_FD], -1
    jne .used
    cmp rdx, -1
    jne .n
    mov rdx, rax
    jmp .n
.used:
    cmp [rax + E_FD], r13d
    jne .n
    cmp [rax + E_FILE], r15
    je .found
    mov dword [rax + E_FD], -1  ; quel numero ora e' un altro file: voce morta
.n:
    inc ecx
    cmp ecx, EP_MAX
    jb .l
    cmp r12d, 1                 ; EPOLL_CTL_ADD
    jne .noent
    cmp rdx, -1
    je .nospc
    mov rax, rdx
    mov [rax + E_FD], r13d
    mov [rax + E_FILE], r15
    jmp .set
.found:
    cmp r12d, 1
    je .exist
    cmp r12d, 2
    jne .set
    mov dword [rax + E_FD], -1
    jmp .ok
.set:
    mov ecx, [rsp]
    mov [rax + E_EVENTS], ecx
    mov rcx, [rsp + 4]
    mov [rax + E_DATA], rcx
    mov dword [rax + E_LAST], 0
    mov rdi, poll_chan          ; chi sta aspettando rifaccia il giro
    call wakeup
.ok:
    xor eax, eax
    jmp .out
.badf:
    mov rax, -EBADF
    jmp .out
.noent:
    mov rax, -ENOENT
    jmp .out
.exist:
    mov rax, -EEXIST
    jmp .out
.nospc:
    mov rax, -ENOSPC
.out:
    add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ep_scan: rbx = tabella, r12 = dove scrivere gli eventi (0 = solo contare),
; r13d = quanti al massimo -> rax = eventi pronti (o -EFAULT)
ep_scan:
    push rbp
    push r14
    push r15
    sub rsp, 16
    xor ebp, ebp
    xor r14d, r14d
.l:
    cmp ebp, r13d
    jae .done
    mov r15, r14
    shl r15, 5
    add r15, rbx
    movsxd rdi, dword [r15 + E_FD]
    test rdi, rdi
    js .n
    call fd_get
    cmp rax, [r15 + E_FILE]
    je .alive
    mov dword [r15 + E_FD], -1  ; chiuso (o riusato): si dimentica da solo
    jmp .n
.alive:
    mov rdi, rax
    call file_poll
    mov ecx, [r15 + E_EVENTS]
    and ecx, 0xFFFF
    or ecx, POLLERR | POLLHUP
    and eax, ecx
    test dword [r15 + E_EVENTS], EPOLLET
    jz .level
    push rax                    ; EPOLLET come Linux: tutto cio' che e' pronto se
    mov rdi, [r15 + E_FILE]     ; c'e' stata attivita' nuova (un'altra scrittura
    call file_gen               ; su un eventfd gia' leggibile, altri dati...),
    mov edx, eax                ; altrimenti solo i bit appena diventati pronti
    pop rax
    mov ecx, eax
    cmp edx, [r15 + E_GEN]
    jne .fresh
    mov r8d, [r15 + E_LAST]
    not r8d
    and eax, r8d
.fresh:
    test r12, r12
    jz .level
    mov [r15 + E_LAST], ecx
    mov [r15 + E_GEN], edx
.level:
    test eax, eax
    jz .n
    test r12, r12
    jz .count
    mov [rsp], eax
    mov rax, [r15 + E_DATA]
    mov [rsp + 4], rax
    lea rdi, [rbp*2 + rbp]
    lea rdi, [r12 + rdi*4]      ; 12 byte per evento
    mov rsi, rsp
    mov edx, 12
    call copy_to_user
    test rax, rax
    jnz .fault
    test dword [r15 + E_EVENTS], EPOLLONESHOT
    jz .count
    and dword [r15 + E_EVENTS], EPOLLONESHOT | EPOLLET  ; una volta sola
.count:
    inc ebp
.n:
    inc r14d
    cmp r14d, EP_MAX
    jb .l
.done:
    mov eax, ebp
    jmp .out
.fault:
    mov rax, -EFAULT
.out:
    add rsp, 16
    pop r15
    pop r14
    pop rbp
    ret

; epoll_wait(epfd, events, maxevents, timeout_ms)   (pwait: la maschera dei segnali si ignora)
sys_epoll_pwait:
sys_epoll_wait:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rsi
    mov r13d, edx
    movsxd r14, ecx
    test r13d, r13d
    jle .inval
    call ep_table
    cmp rax, -4095
    jae .out
    mov rbx, rax
    xor r15d, r15d              ; scadenza in ms
    test r14, r14
    jle .scan
    mov r15, r14
    add r15, [mticks]
.scan:
    call ep_scan
    test rax, rax
    jnz .out
    test r14, r14
    jz .out
    js .sleep
    mov rax, [mticks]
    cmp rax, r15
    mov eax, 0
    jae .out
.sleep:
    call signal_pending
    test rax, rax
    jnz .eintr
    mov rax, [cur_task]         ; con scadenza: fine_deadlines sveglia in orario
    xor ecx, ecx
    test r14, r14
    jle .nodl
    mov rcx, r15
.nodl:
    mov [rax + T_DEADLINE], rcx
    mov rdi, poll_chan
    call sleep_on
    mov rax, [cur_task]
    mov qword [rax + T_DEADLINE], 0
    jmp .scan
.eintr:
    mov rax, -EINTR
    jmp .out
.inval:
    mov rax, -EINVAL
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ep_poll: rdi = file di un epoll (sorvegliato a sua volta) -> eax
ep_poll:
    push rbx
    push r12
    push r13
    mov rax, [rdi + F_INODE]
    mov rbx, [rax + I_DATA]
    xor r12d, r12d
    mov r13d, 1
    call ep_scan
    test rax, rax
    setg al
    movzx eax, al               ; POLLIN = 1
    pop r13
    pop r12
    pop rbx
    ret

; --- eventfd -------------------------------------------------------------------
; il contatore sta in I_DATA (con I_CAP = 0 non e' un puntatore); I_RDEV = 1
; per la variante "semaforo"
sys_eventfd:
    xor esi, esi
sys_eventfd2:
    push rbx
    push r12
    push r13
    mov r12d, edi
    mov r13d, esi
    mov edi, S_IFCHR | 0o600
    call inode_new
    test rax, rax
    jz .nomem
    mov rbx, rax
    mov qword [rbx + I_DEV], DEV_EVENTFD
    mov [rbx + I_DATA], r12
    mov eax, r13d
    and eax, 1                  ; EFD_SEMAPHORE
    mov [rbx + I_RDEV], rax
    mov esi, r13d
    call anon_fd
    jmp .out
.nomem:
    mov rax, -ENOMEM
.out:
    pop r13
    pop r12
    pop rbx
    ret

; efd_read: r8 = file, rsi = buffer, rdx = byte (almeno 8)
efd_read:
    cmp rdx, 8
    jb .inval
    push rbx
    push r12
    push r13
    sub rsp, 8
    mov r13, r8
    mov rbx, [r8 + F_INODE]
    mov r12, rsi
.l:
    mov rax, [rbx + I_DATA]
    test rax, rax
    jnz .have
    mov rax, -EAGAIN
    test dword [r13 + F_FLAGS], O_NONBLOCK
    jnz .out
    call signal_pending
    test rax, rax
    mov rax, -EINTR
    jnz .out
    mov rdi, rbx
    call sleep_on
    jmp .l
.have:
    cmp qword [rbx + I_RDEV], 0
    je .all
    mov eax, 1                  ; semaforo: uno per volta
.all:
    sub [rbx + I_DATA], rax
    mov [rsp], rax
    mov rdi, r12
    mov rsi, rsp
    mov edx, 8
    call copy_to_user
    test rax, rax
    jnz .out
    mov eax, 8
.out:
    add rsp, 8
    pop r13
    pop r12
    pop rbx
    ret
.inval:
    mov rax, -EINVAL
    ret

; efd_write: r8 = file, rsi = buffer, rdx = byte
efd_write:
    cmp rdx, 8
    jb efd_read.inval
    push rbx
    sub rsp, 16
    mov rbx, [r8 + F_INODE]
    mov rdi, rsp
    mov edx, 8
    call copy_from_user
    test rax, rax
    jnz .out
    mov rax, [rsp]
    add [rbx + I_DATA], rax
    inc qword [rbx + I_GEN]     ; ogni scrittura e' un evento nuovo (come Linux)
    mov rdi, rbx                ; chi dormiva sul contatore, e chi lo sorveglia
    call wakeup
    mov rdi, poll_chan
    call wakeup
    mov eax, 8
.out:
    add rsp, 16
    pop rbx
    ret

; efd_poll: rdi = file -> eax
efd_poll:
    mov rax, [rdi + F_INODE]
    cmp qword [rax + I_DATA], 0
    mov eax, POLLOUT
    je .ret
    or eax, POLLIN
.ret:
    ret
