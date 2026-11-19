; =============================================================================
;  Frog OS - signal.asm
;  Consegna dei segnali ai gestori dei programmi, con lo stesso formato di
;  Linux x86-64: sullo stack utente il kernel costruisce un "rt_sigframe"
;    [restorer] [ucontext: registri, maschera, puntatore allo stato SSE] [siginfo]
;  e fa saltare il processo al gestore (rdi = segnale, rsi = &info, rdx = &uc).
;  Al ritorno il restorer di glibc chiama rt_sigreturn, che rimette tutto com'era.
; =============================================================================
bits 64
%include "task.inc"

extern cur_task, cur_kstack_top, copy_to_user, copy_from_user, do_exit, sleep_on
extern ticks, timer_chan, puts, put_dec

USER_TOP    equ 0x0000800000000000
USER_DS     equ 0x18 | 3
USER_CS     equ 0x20 | 3
EINTR       equ 4
EINVAL      equ 22

SA_NODEFER   equ 0x40000000
SA_RESETHAND equ 0x80000000
UNBLOCKABLE  equ (1 << (SIGKILL - 1)) | (1 << (19 - 1))   ; SIGKILL, SIGSTOP

; frame salvato da isr_common
F_RAX equ 112
F_RIP equ 136
F_RFLAGS equ 152
F_RSP equ 160

UC_SIZE     equ 304
MC          equ 40              ; uc_mcontext dentro ucontext
UC_MASK     equ 296
FRAME_SIZE  equ 8 + UC_SIZE + 128

section .bss nobits alloc noexec write align=16
fpbuf:      resb 512
sigbuf:     resb FRAME_SIZE
pause_ch:   resq 1
flt_sig:        resq 1          ; fault da consegnare a un gestore (proc_fault):
flt_code:       resq 1          ; segnale, si_code, indirizzo, errore e vettore
flt_addr:       resq 1
flt_err:        resq 1
flt_trap:       resq 1

section .rodata
m_sigdie:   db "frog: pid ", 0
m_sigdie2:  db " terminato dal segnale ", 0
m_signl:    db 10, 0
; per ogni registro di struct sigcontext (r8..r15, rdi, rsi, rbp, rbx, rdx,
; rax, rcx, rsp, rip, eflags) la sua posizione nel frame di isr_common
mc_map: db 56, 48, 40, 32, 24, 16, 8, 0, 72, 80, 64, 104, 88, 112, 96, 160, 136, 152

section .text
global signal_pending, signal_deliver, sys_rt_sigreturn, sys_rt_sigprocmask
global flt_sig, flt_code, flt_addr, flt_err, flt_trap
global sys_rt_sigsuspend, sys_pause, sys_rt_sigtimedwait

; signal_pending: rax != 0 se il task corrente ha un segnale fatale o
; consegnabile in sospeso (le attese bloccanti allora restituiscono -EINTR)
signal_pending:
    mov rcx, [cur_task]
    mov rax, [rcx + T_KILL]
    test rax, rax
    jnz .out
    mov rax, [rcx + T_SIGMASK]
    not rax
    and rax, [rcx + T_SIGPEND]
.out:
    ret

; signal_deliver: rdi = frame di isr_common che sta per tornare nel ring 3
signal_deliver:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, [cur_task]
    mov rdi, [r12 + T_KILL]
    test rdi, rdi
    jnz do_exit
.pick:
    mov rax, [r12 + T_SIGMASK]
    not rax
    and rax, [r12 + T_SIGPEND]
    jz .none
    bsf rcx, rax
    btr [r12 + T_SIGPEND], rcx
    lea r13d, [ecx + 1]         ; numero del segnale
    mov r14d, r13d
    shl r14, 5
    mov rax, [r12 + T_LEADER]           ; i gestori sono del processo
    lea r14, [rax + T_SIGACT + r14]     ; struct k_sigaction
    mov rax, [r14]
    cmp rax, SIG_IGN
    je .pick
    cmp rax, SIG_DFL            ; gestore tolto nel frattempo: azione predefinita
    jne .handler
    cmp r13d, SIGCHLD
    je .pick
    cmp r13d, 28                ; SIGWINCH
    je .pick
    cmp r13d, 18                ; SIGCONT, stop: ignorati
    jb .die
    cmp r13d, 23
    jbe .pick
.die:
    cmp r13d, SIGKILL           ; i segnali "di crash" lasciano una riga sulla
    je .quiet                   ; console (kill e Ctrl-C no)
    cmp r13d, 2
    je .quiet
    cmp r13d, 15
    je .quiet
    cmp r13d, 1
    je .quiet
    mov rsi, m_sigdie
    call puts
    mov rdi, [r12 + T_PID]
    call put_dec
    mov rsi, m_sigdie2
    call puts
    mov edi, r13d
    call put_dec
    mov rsi, m_signl
    call puts
.quiet:
    mov edi, r13d
    jmp do_exit

.handler:
    ; --- dove va il frame: sotto la red zone, stato SSE allineato a 64 ---
    mov rax, [rbx + F_RSP]
    sub rax, 128
    sub rax, 512
    and rax, -64
    mov r15, rax                ; stato SSE
    sub rax, FRAME_SIZE
    and rax, -16
    sub rax, 8                  ; come dopo una "call": (rsp + 8) % 16 == 0
    push rax                    ; [rsp] = inizio del frame

    fxsave [fpbuf]              ; il kernel non usa SSE: e' lo stato dell'utente
    mov rdi, r15
    mov rsi, fpbuf
    mov edx, 512
    call copy_to_user
    test rax, rax
    jnz .segv

    mov rdi, sigbuf             ; costruisce il frame nel kernel
    xor eax, eax
    mov ecx, FRAME_SIZE
    rep stosb
    mov rax, [r14 + 16]         ; sa_restorer
    mov [sigbuf], rax
    lea rdi, [sigbuf + 8 + MC]
    xor ecx, ecx
.mc:
    movzx eax, byte [mc_map + rcx]
    mov rax, [rbx + rax]
    mov [rdi + rcx*8], rax
    inc ecx
    cmp ecx, 18
    jne .mc
    mov word [rdi + 144], USER_CS
    mov word [rdi + 150], USER_DS
    mov rax, [r12 + T_SIGMASK]
    cmp qword [r12 + T_SIGRESTORE], 0   ; dentro sigsuspend: si salva la
    je .mask                            ; maschera di prima
    mov rax, [r12 + T_SIGSAVED]
    mov qword [r12 + T_SIGRESTORE], 0
.mask:
    mov [rdi + 168], rax        ; oldmask
    mov [sigbuf + 8 + UC_MASK], rax
    mov [rdi + 184], r15        ; fpstate
    mov [sigbuf + 8 + UC_SIZE], r13d    ; siginfo.si_signo
    cmp [flt_sig], r13                  ; un fault della CPU: si_code, si_addr,
    jne .noflt                          ; err, trapno e cr2 come su Linux
    mov qword [flt_sig], 0
    mov eax, [flt_code]
    mov [sigbuf + 8 + UC_SIZE + 8], eax
    mov rax, [flt_addr]
    mov [sigbuf + 8 + UC_SIZE + 16], rax
    mov [sigbuf + 8 + MC + 176], rax    ; cr2
    mov rax, [flt_err]
    mov [sigbuf + 8 + MC + 152], rax
    mov rax, [flt_trap]
    mov [sigbuf + 8 + MC + 160], rax
.noflt:

    mov rdi, [rsp]
    mov rsi, sigbuf
    mov edx, FRAME_SIZE
    call copy_to_user
    test rax, rax
    jnz .segv
    pop rax                     ; frame utente

    ; --- il processo riparte dal gestore ---
    mov rcx, [r14]
    mov [rbx + F_RIP], rcx
    mov [rbx + F_RSP], rax
    mov [rbx + 72], r13         ; rdi = segnale
    lea rcx, [rax + 8 + UC_SIZE]
    mov [rbx + 80], rcx         ; rsi = &siginfo
    lea rcx, [rax + 8]
    mov [rbx + 88], rcx         ; rdx = &ucontext
    mov qword [rbx + F_RAX], 0
    and qword [rbx + F_RFLAGS], ~0x500  ; niente TF e DF nel gestore
    mov rax, [r14 + 24]         ; durante il gestore: blocca sa_mask e il segnale
    test dword [r14 + 8], SA_NODEFER
    jnz .nodefer
    lea ecx, [r13d - 1]
    bts rax, rcx
.nodefer:
    or [r12 + T_SIGMASK], rax
    mov rax, UNBLOCKABLE
    not rax
    and [r12 + T_SIGMASK], rax
    test dword [r14 + 8], SA_RESETHAND
    jz .none
    mov qword [r14], SIG_DFL
.none:
    cmp qword [r12 + T_SIGRESTORE], 0   ; sigsuspend senza gestori: la
    je .out                             ; maschera torna quella di prima
    mov rax, [r12 + T_SIGSAVED]
    mov [r12 + T_SIGMASK], rax
    mov qword [r12 + T_SIGRESTORE], 0
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.segv:                          ; stack utente inutilizzabile: SIGSEGV
    mov edi, SIGSEGV
    jmp do_exit

; rt_sigreturn(): rimette registri, maschera e stato SSE salvati nel frame
extern isr_return
sys_rt_sigreturn:
    mov r12, [cur_task]
    mov rsi, [cur_kstack_top]
    mov rsi, [rsi - 8]          ; rsp utente = &ucontext (il restorer ha fatto "ret")
    mov rdi, sigbuf
    mov edx, UC_SIZE
    call copy_from_user
    test rax, rax
    jnz .segv
    mov rsi, [sigbuf + MC + 184]        ; fpstate
    test rsi, rsi
    jz .nofp
    mov rdi, fpbuf
    mov edx, 512
    call copy_from_user
    test rax, rax
    jnz .segv
    and dword [fpbuf + 24], 0xFFBF      ; MXCSR: niente bit riservati (#GP)
    fxrstor [fpbuf]
.nofp:
    mov rax, [sigbuf + UC_MASK]
    mov rcx, UNBLOCKABLE
    not rcx
    and rax, rcx
    mov [r12 + T_SIGMASK], rax
    mov rax, [sigbuf + MC + 16 * 8]     ; rip
    mov rcx, USER_TOP
    cmp rax, rcx
    jae .segv
    ; nuovo frame per isr_return, in cima allo stack del kernel
    lea rsi, [sigbuf + MC]
    mov rsp, [cur_kstack_top]
    push USER_DS
    push qword [rsi + 15 * 8]           ; rsp
    mov rax, [rsi + 17 * 8]             ; eflags: solo i bit che l'utente puo'
    and eax, 0x50DD5                    ; cambiare, IF sempre acceso
    or eax, 0x202
    push rax
    push USER_CS
    push qword [rsi + 16 * 8]           ; rip
    push 0
    push 0
    push qword [rsi + 13 * 8]           ; rax
    push qword [rsi + 11 * 8]           ; rbx
    push qword [rsi + 14 * 8]           ; rcx
    push qword [rsi + 12 * 8]           ; rdx
    push qword [rsi + 9 * 8]            ; rsi
    push qword [rsi + 8 * 8]            ; rdi
    push qword [rsi + 10 * 8]           ; rbp
    push qword [rsi + 0 * 8]            ; r8
    push qword [rsi + 1 * 8]
    push qword [rsi + 2 * 8]
    push qword [rsi + 3 * 8]
    push qword [rsi + 4 * 8]
    push qword [rsi + 5 * 8]
    push qword [rsi + 6 * 8]
    push qword [rsi + 7 * 8]            ; r15
    mov rdi, rsp
    call signal_deliver         ; altri segnali in coda?
    cli
    jmp isr_return
.segv:
    mov edi, SIGSEGV
    jmp do_exit

; rt_sigprocmask(how, set, oldset, size)
sys_rt_sigprocmask:
    push rbx
    push r12
    push r13
    mov ebx, edi
    mov r12, rdx
    mov rax, [cur_task]
    mov r13, [rax + T_SIGMASK]  ; maschera vecchia
    test rsi, rsi
    jz .old
    sub rsp, 16
    mov rdi, rsp
    mov edx, 8
    call copy_from_user
    pop rcx
    add rsp, 8
    test rax, rax
    jnz .out
    mov rdx, [cur_task]
    mov rax, r13
    cmp ebx, 0                  ; SIG_BLOCK
    jne .unblock
    or rax, rcx
    jmp .set
.unblock:
    cmp ebx, 1                  ; SIG_UNBLOCK
    jne .setmask
    not rcx
    and rax, rcx
    jmp .set
.setmask:
    cmp ebx, 2                  ; SIG_SETMASK
    jne .inval
    mov rax, rcx
.set:
    mov rcx, UNBLOCKABLE
    not rcx
    and rax, rcx
    mov [rdx + T_SIGMASK], rax
.old:
    xor eax, eax
    test r12, r12
    jz .out
    push r13
    mov rdi, r12
    mov rsi, rsp
    mov edx, 8
    call copy_to_user
    pop r13
.out:
    pop r13
    pop r12
    pop rbx
    ret
.inval:
    mov rax, -EINVAL
    jmp .out

; rt_sigsuspend(mask, size): maschera temporanea e attesa di un segnale
sys_rt_sigsuspend:
    sub rsp, 8
    mov rsi, rdi
    mov rdi, rsp
    mov edx, 8
    call copy_from_user
    pop rcx
    test rax, rax
    jnz .out
    mov rdx, [cur_task]
    mov rax, [rdx + T_SIGMASK]
    mov [rdx + T_SIGSAVED], rax
    mov qword [rdx + T_SIGRESTORE], 1
    mov rax, UNBLOCKABLE
    not rax
    and rcx, rax
    mov [rdx + T_SIGMASK], rcx
    jmp sys_pause
.out:
    ret

; pause(): dorme finche' non arriva un segnale
sys_pause:
    cli
    call signal_pending
    test rax, rax
    jnz .intr
    mov rdi, pause_ch
    call sleep_on
    jmp sys_pause
.intr:
    sti
    mov rax, -EINTR
    ret

; rt_sigtimedwait(set, info, timeout, size): preleva un segnale dell'insieme
; tra quelli in attesa (di solito bloccati). Usato da BusyBox init.
EAGAIN equ 11
sys_rt_sigtimedwait:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rsi                ; info
    mov r14, rdx                ; timeout
    sub rsp, 16
    mov rsi, rdi
    mov rdi, rsp
    mov edx, 8
    call copy_from_user
    test rax, rax
    jnz .out
    mov rbx, [rsp]              ; insieme dei segnali attesi
    mov r13, -1                 ; scadenza in tick (-1 = mai)
    test r14, r14
    jz .wait
    mov rdi, rsp
    mov rsi, r14
    mov edx, 16
    call copy_from_user
    test rax, rax
    jnz .out
    mov rax, [rsp]
    imul rax, rax, 100
    mov rcx, rax
    mov rax, [rsp + 8]
    add rax, 9999999
    xor edx, edx
    mov r8d, 10000000
    div r8
    add rax, rcx
    add rax, [ticks]
    mov r13, rax
.wait:
    cli
    mov rdx, [cur_task]
    mov rax, [rdx + T_SIGPEND]
    and rax, rbx
    jnz .got
    cmp qword [rdx + T_KILL], 0
    jne .eintr
    mov rax, [rdx + T_SIGMASK]
    not rax
    and rax, [rdx + T_SIGPEND]
    jnz .eintr                  ; un altro segnale va consegnato al suo gestore
    mov rax, [ticks]
    cmp rax, r13
    jae .again
    mov rdi, timer_chan         ; ricontrolla a ogni tick
    call sleep_on
    jmp .wait
.got:
    bsf rcx, rax
    btr [rdx + T_SIGPEND], rcx
    sti
    lea ebx, [ecx + 1]
    test r12, r12
    jz .ret
    sub rsp, 128                ; siginfo: solo si_signo
    mov rdi, rsp
    xor eax, eax
    mov ecx, 16
    rep stosq
    mov [rsp], ebx
    mov rdi, r12
    mov rsi, rsp
    mov edx, 128
    call copy_to_user
    add rsp, 128
    test rax, rax
    jnz .out
.ret:
    mov eax, ebx
    jmp .out
.again:
    sti
    mov rax, -EAGAIN
    jmp .out
.eintr:
    sti
    mov rax, -EINTR
.out:
    add rsp, 16
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
