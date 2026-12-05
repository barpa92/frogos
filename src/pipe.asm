; =============================================================================
;  Frog OS - pipe.asm
;    - pipe/pipe2: buffer circolare da 4 KiB tra due "file" (lettura e
;      scrittura) che condividono un inode S_IFIFO
;    - lettura bloccante, fine file quando non restano scrittori, SIGPIPE ed
;      EPIPE quando non restano lettori
;    - poll/ppoll su console, pipe e file
; =============================================================================
bits 64
%include "vfs.inc"
%include "task.inc"

extern kmalloc, kfree, inode_new, file_new, file_put, fd_alloc, fd_get
extern in_poll
extern copy_to_user, copy_from_user, sleep_on, wakeup, do_kill
extern signal_pending
extern pty_poll, ep_poll, efd_poll, dsp_poll, pcm_poll, ctl_poll
extern cur_task, poll_chan, ticks, fd_cloexec, fd_table, tty_readable, mticks

P_HEAD      equ 0               ; prossimo byte da leggere
P_COUNT     equ 8               ; byte presenti
P_READERS   equ 16
P_WRITERS   equ 24
P_BUF       equ 32
PIPE_SIZE   equ 4096
P_GEN       equ P_BUF + PIPE_SIZE   ; attivita': epoll EPOLLET la confronta
P_SIZEOF    equ P_GEN + 8

EAGAIN      equ 11
EINTR       equ 4
EPIPE       equ 32

POLLIN      equ 1
POLLOUT     equ 4
POLLERR     equ 8
POLLHUP     equ 0x10
POLLNVAL    equ 0x20

section .text
global sys_pipe, sys_pipe2, pipe_read, pipe_write, pipe_release, sys_poll, sys_ppoll, file_poll
extern sock_poll

sys_pipe:
    xor esi, esi

; pipe2(fds, flags)
sys_pipe2:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi                ; int fds[2] dell'utente
    mov r13d, esi
    and r13d, O_NONBLOCK | O_CLOEXEC
    mov edi, S_IFIFO | 0o600
    call inode_new
    test rax, rax
    jz .nomem
    mov rbx, rax
    mov edi, P_SIZEOF
    call kmalloc
    test rax, rax
    jz .nomem_inode
    mov qword [rax + P_HEAD], 0
    mov qword [rax + P_COUNT], 0
    mov qword [rax + P_READERS], 1
    mov qword [rax + P_WRITERS], 1
    mov [rbx + I_DATA], rax
    mov qword [rbx + I_CAP], P_SIZEOF   ; cosi' inode_put libera anche il buffer
    mov rdi, rbx
    mov esi, r13d
    and esi, O_NONBLOCK
    call file_new               ; estremo di lettura
    test rax, rax
    jz .nomem_inode
    mov r14, rax
    mov rdi, rbx
    mov esi, r13d
    and esi, O_NONBLOCK
    or esi, O_WRONLY
    call file_new               ; estremo di scrittura
    test rax, rax
    jz .nomem_r
    mov r15, rax
    mov rdi, r14
    xor esi, esi
    call fd_alloc
    IFERR .err_both
    mov rbx, rax                ; fd di lettura
    mov rdi, r15
    xor esi, esi
    call fd_alloc
    IFERR .err_fd0
    test r13d, O_CLOEXEC
    jz .copy
    mov byte [fd_cloexec + rbx], 1
    mov byte [fd_cloexec + rax], 1
.copy:
    sub rsp, 16
    mov [rsp], ebx
    mov [rsp + 4], eax
    mov rdi, r12
    mov rsi, rsp
    mov edx, 8
    call copy_to_user
    add rsp, 16
    jmp .out
.err_fd0:
    mov qword [fd_table + rbx*8], 0
.err_both:
    push rax
    mov rdi, r15
    call file_put
    mov rdi, r14
    call file_put
    pop rax
    jmp .out
.nomem_r:
    mov rdi, r14
    call file_put               ; libera anche inode e buffer
    jmp .nomem
.nomem_inode:
    mov rdi, rbx
    call kfree
.nomem:
    mov rax, -ENOMEM
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; pipe_release: rdi = file (ultimo riferimento) -> aggiorna lettori/scrittori
pipe_release:
    mov rax, [rdi + F_INODE]
    mov rax, [rax + I_DATA]
    mov ecx, [rdi + F_FLAGS]
    and ecx, O_ACCMODE
    jnz .writer
    dec qword [rax + P_READERS]
    jmp .wake
.writer:
    dec qword [rax + P_WRITERS]
.wake:
    inc qword [rax + P_GEN]
    mov rdi, rax
    call wakeup
    mov rdi, poll_chan
    jmp wakeup

; interrupted: rax = -EINTR se il task ha un segnale fatale in sospeso (ZF=0)
%macro IF_KILLED 1
    call signal_pending
    test rax, rax
    jnz %1
%endmacro

; pipe_read: rdi = file, rsi = buffer utente, rdx = byte
pipe_read:
    test rdx, rdx
    jz .zero
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, [rbx + F_INODE]
    mov r14, [r14 + I_DATA]
.wait:
    cli
    cmp qword [r14 + P_COUNT], 0
    jne .data
    xor eax, eax
    cmp qword [r14 + P_WRITERS], 0
    je .done                    ; nessuno scrittore: fine file
    mov rax, -EAGAIN
    test dword [rbx + F_FLAGS], O_NONBLOCK
    jnz .done
    IF_KILLED .eintr
    mov rdi, r14
    call sleep_on
    jmp .wait
.data:
    sti
    mov rax, [r14 + P_COUNT]
    cmp r13, rax
    jbe .n
    mov r13, rax                ; r13 = byte da leggere
.n:
    mov rdx, PIPE_SIZE
    sub rdx, [r14 + P_HEAD]
    cmp rdx, r13
    jbe .first
    mov rdx, r13                ; primo pezzo: fino alla fine del buffer
.first:
    push rdx
    mov rdi, r12
    lea rsi, [r14 + P_BUF]
    add rsi, [r14 + P_HEAD]
    call copy_to_user
    pop rdx
    test rax, rax
    jnz .done
    mov rcx, r13
    sub rcx, rdx
    jz .advance
    push rdx
    lea rdi, [r12 + rdx]        ; secondo pezzo: dall'inizio del buffer
    lea rsi, [r14 + P_BUF]
    mov rdx, rcx
    call copy_to_user
    pop rdx
    test rax, rax
    jnz .done
.advance:
    mov rax, [r14 + P_HEAD]
    add rax, r13
    and rax, PIPE_SIZE - 1
    mov [r14 + P_HEAD], rax
    sub [r14 + P_COUNT], r13
    inc qword [r14 + P_GEN]
    mov rdi, r14
    call wakeup                 ; c'e' spazio per gli scrittori
    mov rdi, poll_chan
    call wakeup
    mov rax, r13
    jmp .done
.eintr:
    mov rax, -EINTR
.done:
    sti
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.zero:
    xor eax, eax
    ret

; pipe_write: rdi = file, rsi = buffer utente, rdx = byte
pipe_write:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, [rbx + F_INODE]
    mov r14, [r14 + I_DATA]
    xor r15d, r15d              ; byte scritti
.loop:
    cmp r15, r13
    jae .ok
    cli
    cmp qword [r14 + P_READERS], 0
    je .broken
    cmp qword [r14 + P_COUNT], PIPE_SIZE
    jb .space
    mov rax, -EAGAIN
    test dword [rbx + F_FLAGS], O_NONBLOCK
    jnz .partial
    IF_KILLED .eintr
    mov rdi, r14
    call sleep_on
    jmp .loop
.space:
    sti
    mov rax, PIPE_SIZE
    sub rax, [r14 + P_COUNT]    ; spazio libero
    mov rcx, r13
    sub rcx, r15
    cmp rcx, rax
    jbe .n
    mov rcx, rax                ; rcx = byte da scrivere ora
.n:
    push rcx
    mov rax, [r14 + P_HEAD]     ; coda = (testa + presenti) mod 4096
    add rax, [r14 + P_COUNT]
    and rax, PIPE_SIZE - 1
    mov rdx, PIPE_SIZE
    sub rdx, rax
    cmp rdx, rcx
    jbe .first
    mov rdx, rcx
.first:
    push rdx
    lea rdi, [r14 + P_BUF + rax]
    lea rsi, [r12 + r15]
    call copy_from_user
    pop rdx
    pop rcx
    test rax, rax
    jnz .partial
    mov r8, rcx
    sub r8, rdx
    jz .advance
    push rcx
    lea rdi, [r14 + P_BUF]
    lea rsi, [r12 + r15]
    add rsi, rdx
    mov rdx, r8
    call copy_from_user
    pop rcx
    test rax, rax
    jnz .partial
.advance:
    add [r14 + P_COUNT], rcx
    add r15, rcx
    inc qword [r14 + P_GEN]
    mov rdi, r14
    call wakeup                 ; dati per i lettori
    mov rdi, poll_chan
    call wakeup
    jmp .loop
.broken:                        ; nessun lettore: SIGPIPE, come Linux
    sti
    mov rdi, [cur_task]
    mov esi, SIGPIPE
    call do_kill
    mov rax, -EPIPE
    jmp .partial
.eintr:
    mov rax, -EINTR
.partial:
    sti
    test r15, r15
    jz .out                     ; niente scritto: restituisce l'errore
.ok:
    mov rax, r15
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  poll
; ============================================================================
; file_poll: rdi = file -> eax = eventi pronti
file_poll:
    mov rax, [rdi + F_INODE]
    mov ecx, [rax + I_MODE]
    and ecx, S_IFMT
    cmp ecx, S_IFIFO
    je .pipe
    cmp ecx, 0xC000             ; S_IFSOCK
    je sock_poll
    cmp ecx, S_IFCHR
    jne .always
    mov rcx, [rax + I_DEV]
    sub rcx, DEV_PTM
    cmp rcx, 1
    jbe pty_poll
    cmp qword [rax + I_DEV], DEV_EPOLL
    je ep_poll
    cmp qword [rax + I_DEV], DEV_EVENTFD
    je efd_poll
    cmp qword [rax + I_DEV], DEV_DSP
    je dsp_poll
    cmp qword [rax + I_DEV], DEV_SNDPCM
    je pcm_poll
    cmp qword [rax + I_DEV], DEV_SNDCTL
    je ctl_poll
    cmp qword [rax + I_DEV], DEV_INOTIFY
    je in_poll
    cmp qword [rax + I_DEV], DEV_CONSOLE
    jne .always
    call tty_readable
    test eax, eax
    mov eax, POLLOUT
    jz .ret
    or eax, POLLIN
.ret:
    ret
.always:
    mov eax, POLLIN | POLLOUT
    ret
.pipe:
    mov rax, [rax + I_DATA]
    mov ecx, [rdi + F_FLAGS]
    and ecx, O_ACCMODE
    jnz .wend
    xor edx, edx
    cmp qword [rax + P_COUNT], 0
    je .r1
    or edx, POLLIN
.r1:
    cmp qword [rax + P_WRITERS], 0
    jne .r2
    or edx, POLLHUP
.r2:
    mov eax, edx
    ret
.wend:
    mov edx, POLLERR
    cmp qword [rax + P_READERS], 0
    je .r3
    xor edx, edx
    cmp qword [rax + P_COUNT], PIPE_SIZE
    jae .r3
    mov edx, POLLOUT
.r3:
    mov eax, edx
    ret

; file_gen: rdi = file -> rax = contatore di attivita' del suo oggetto (cresce
; a ogni dato, scrittura o chiusura): per EPOLLET, che come Linux segnala ogni
; nuova attivita' anche se il file era gia' pronto
global file_gen
file_gen:
    mov rax, [rdi + F_INODE]
    mov ecx, [rax + I_MODE]
    and ecx, S_IFMT
    cmp ecx, S_IFIFO
    je .pipe
    cmp ecx, 0xC000             ; S_IFSOCK
    je .sock
    mov rax, [rax + I_GEN]
    ret
.pipe:
    mov rax, [rax + I_DATA]
    mov rax, [rax + P_GEN]
    ret
.sock:
    mov rax, [rax + I_DATA]
    mov rax, [rax + 216]        ; S_GEN
    ret

; ppoll(fds, nfds, timespec, sigmask, size)
sys_ppoll:
    test rdx, rdx
    mov rax, -1
    jz .go                      ; nessun timeout: attesa infinita
    push rdi
    push rsi
    sub rsp, 16
    mov rdi, rsp
    mov rsi, rdx
    mov edx, 16
    call copy_from_user
    test rax, rax
    jnz .fault
    mov rax, [rsp]              ; secondi
    imul rax, rax, 1000
    mov rcx, rax
    mov rax, [rsp + 8]          ; nanosecondi
    xor edx, edx
    mov r8d, 1000000
    div r8
    add rax, rcx
    add rsp, 16
    pop rsi
    pop rdi
.go:
    mov edx, eax
    jmp sys_poll
.fault:
    add rsp, 16
    pop rsi
    pop rdi
    ret

; poll(fds, nfds, timeout_ms)
sys_poll:
    cmp rsi, 256
    ja .inval
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 16
    mov r12, rdi
    mov r13, rsi
    movsxd r14, edx             ; timeout in ms (-1 = infinito)
    xor r15d, r15d              ; scadenza in ms
    test r14, r14
    jle .scan
    mov r15, r14
    add r15, [mticks]
.scan:
    xor ebx, ebx                ; indice
    xor ebp, ebp                ; fd pronti
.entry:
    cmp rbx, r13
    jae .scanned
    mov rdi, rsp
    lea rsi, [r12 + rbx*8]
    mov edx, 8
    call copy_from_user
    test rax, rax
    jnz .out
    xor eax, eax
    movsxd rdi, dword [rsp]     ; fd
    test rdi, rdi
    js .store                   ; fd negativo: ignorato
    call fd_get
    test rax, rax
    jz .nval
    mov rdi, rax
    call file_poll
    movzx ecx, word [rsp + 4]   ; eventi richiesti (POLLNVAL fra questi non vuol
    or ecx, POLLERR | POLLHUP   ; dire niente: ALSA lo chiede sempre, e un file
    and ecx, ~POLLNVAL          ; non pronto non e' un file non valido)
    and eax, ecx
    jz .store
    jmp .ready
.nval:                          ; descrittore che non c'e'
    mov eax, POLLNVAL
.ready:
    inc ebp
.store:
    mov [rsp + 8], ax
    lea rdi, [r12 + rbx*8 + 6]  ; revents
    lea rsi, [rsp + 8]
    mov edx, 2
    call copy_to_user
    test rax, rax
    jnz .out
    inc rbx
    jmp .entry
.scanned:
    mov eax, ebp
    test ebp, ebp
    jnz .out
    test r14, r14
    jz .out                     ; timeout 0: solo una verifica
    js .sleep
    mov rax, [mticks]
    cmp rax, r15
    mov eax, 0
    jae .out
.sleep:
    cli
    IF_KILLED .eintr
    mov rax, [cur_task]         ; con scadenza: fine_deadlines sveglia in orario
    mov [rax + T_DEADLINE], r15
    mov rdi, poll_chan          ; svegliato da tastiera, pipe e timer
    call sleep_on
    mov rax, [cur_task]
    mov qword [rax + T_DEADLINE], 0
    sti
    jmp .scan
.eintr:
    sti
    mov rax, -EINTR
.out:
    add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.inval:
    mov rax, -EINVAL
    ret
