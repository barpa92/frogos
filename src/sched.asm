; =============================================================================
;  Frog OS - sched.asm
;  Processi multipli:
;    - task 0 = la shell del kernel; gli altri sono processi utente
;    - switch_to: cambio di contesto (registri, CR3, FS, FPU/SSE, stato
;      "corrente" del kernel); schedule: round robin
;    - prelazione dal timer solo quando la CPU era nel ring 3: il codice del
;      kernel non viene mai interrotto a meta', si ferma solo dove dorme
;    - sleep_on/wakeup su "canali" (indirizzi), come il vecchio Unix
;    - fork/clone/vfork (copia completa della memoria), exit, wait4, kill,
;      gruppi di processi, segnali con azione predefinita o ignorata
; =============================================================================
bits 64
%include "vfs.inc"
%include "task.inc"

extern kmalloc, kfree, pmm_alloc, pmm_alloc_zero, pmm_free, file_put, inode_put, pmm_share
extern vmm_pte, fs_ref
extern copy_to_user, copy_from_user, putc, puts, ext2_idle, kc_idle
extern proc_cr3, proc_pid, proc_brk_start, proc_brk, proc_brk_mapped, proc_mmap_next
extern cwd_inode, umask_val, fd_table, fd_cloexec, kernel_cr3, fd_hi
extern tss_rsp0, kstack_top, proc_free_space, free_table, ticks, mticks
extern proc_add_task, proc_remove_task, cpu_idle

PHYS_MASK   equ 0x000FFFFFFFFFF000
USER_DS     equ 0x18 | 3
USER_CS     equ 0x20 | 3
ESRCH       equ 3
ECHILD      equ 10
EINTR       equ 4

; ----------------------------------------------------------------------------
section .bss nobits alloc noexec write align=16
fx_clean:       resb 512            ; stato FPU/SSE pulito: per primo, allineato a 16
task0:          resb T_SIZEOF
global cur_task, task_list, cur_kstack_top, tty_fg_pgrp
global kbd_chan, timer_chan, poll_chan
cur_task:       resq 1
task_list:      resq 1
cur_kstack_top: resq 1
next_pid:       resq 1
tty_fg_pgrp:    resq 1              ; gruppo in primo piano sul terminale
kbd_chan:       resq 1              ; canali: conta solo l'indirizzo
timer_chan:     resq 1
poll_chan:      resq 1
pause_chan:     resq 1
global in_idle, yield_disk
in_idle:        resb 1

section .rodata
s_shell:    db "frog", 0

; ============================================================================
section .text
global sleep_disk, sys_exit_thread, sys_futex, sys_set_tid_address, sys_gettid
global sys_sched_yield, sys_sched_getaffinity, timer_deadlines
global sys_alarm, sys_setitimer, sys_getitimer
extern boot_epoch, signal_pending
ETIMEDOUT equ 110
EAGAIN equ 11
ENOSYS equ 38
extern scratch_start, scratch_end
global sched_init, schedule, sleep_on, wakeup, preempt, check_kill
global kill_group
global do_exit, proc_exit, do_kill, tty_intr, kwait, task_new, task_link
global sys_wait4, sys_waitid, sys_clone, sys_fork, sys_vfork, sys_kill, sys_tgkill, sys_tkill
global sys_getppid, sys_getpgid, sys_setpgid, sys_getpgrp, sys_setsid, sys_getsid
global sys_rt_sigaction, fx_clean, child_entry, sig_reset_on_exec
extern signal_pending

sched_init:
    mov rdi, task0
    xor eax, eax
    mov ecx, T_SIZEOF / 8
    rep stosq
    mov rax, task0
    mov dword [rax + T_STATE], TS_READY
    mov rdi, s_shell
    lea rsi, [rax + T_NAME]
    xchg rdi, rsi
    mov ecx, 5
    rep movsb
    mov rax, task0
    mov [rax + T_LEADER], rax
    mov qword [rax + T_NTHREADS], 1
    mov [task_list], rax
    mov [cur_task], rax
    mov rcx, kstack_top
    mov [cur_kstack_top], rcx
    mov [rax + T_KTOP], rcx
    mov qword [next_pid], 1
    fxsave [fx_clean]
    ret

; ----------------------------------------------------------------------------
;  Stato "corrente" <-> struttura del task
; ----------------------------------------------------------------------------
%macro SAVE 2                   ; campo, globale
    mov rax, [%2]
    mov [rdi + %1], rax
%endmacro
%macro LOAD 2
    mov rax, [rdi + %1]
    mov [%2], rax
%endmacro

save_globals:                   ; rdi = task: lo stato condiviso va al capogruppo
    push rdi
    mov rdi, [rdi + T_LEADER]
    call .shared
    pop rdi
    mov rax, [proc_cr3]
    mov [rdi + T_CR3], rax
    ret
.shared:
    SAVE T_CR3, proc_cr3
    SAVE T_BRK_START, proc_brk_start
    SAVE T_BRK, proc_brk
    SAVE T_BRK_MAPPED, proc_brk_mapped
    SAVE T_MMAP_NEXT, proc_mmap_next
    SAVE T_CWD, cwd_inode
    SAVE T_UMASK, umask_val
    push rdi                            ; file descriptor fino a fd_hi
    mov rcx, [fd_hi]
    mov [rdi + T_FDHI], rcx
    mov rsi, fd_table
    add rdi, T_FDS
    rep movsq
    mov rdi, [rsp]
    mov rcx, [fd_hi]
    mov rsi, fd_cloexec
    add rdi, T_CLOEXEC
    rep movsb
    pop rdi
    ret

load_globals:                   ; rdi = task (non viene toccato)
    mov rax, [rdi + T_TGID]
    mov [proc_pid], rax
    push rdi
    mov rdi, [rdi + T_LEADER]
    call .shared
    pop rdi
    ret
.shared:
    LOAD T_CR3, proc_cr3
    LOAD T_BRK_START, proc_brk_start
    LOAD T_BRK, proc_brk
    LOAD T_BRK_MAPPED, proc_brk_mapped
    LOAD T_MMAP_NEXT, proc_mmap_next
    LOAD T_CWD, cwd_inode
    LOAD T_UMASK, umask_val
    push rdi
    push rdx
    mov rdx, [rdi + T_FDHI]
    mov rcx, [fd_hi]                    ; via quelli del processo di prima
    sub rcx, rdx                        ; oltre il fd_hi del nuovo
    jbe .copy
    lea rdi, [fd_table + rdx*8]
    xor eax, eax
    push rcx
    rep stosq
    pop rcx
    lea rdi, [fd_cloexec + rdx]
    rep stosb
    mov rdi, [rsp + 8]
.copy:
    mov [fd_hi], rdx
    lea rsi, [rdi + T_FDS]
    mov rdi, fd_table
    mov rcx, rdx
    rep movsq
    mov rdi, [rsp + 8]
    lea rsi, [rdi + T_CLOEXEC]
    mov rdi, fd_cloexec
    mov rcx, rdx
    rep movsb
    pop rdx
    pop rdi
    ret

; switch_to: rdi = task da eseguire. Ritorna quando questo task viene ripreso.
switch_to:
    mov rax, [cur_task]
    cmp rax, rdi
    je .same
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    pushfq                      ; ogni task riprende col suo IF
    cli
    mov rbx, rdi
    mov rdi, rax
    mov [rdi + T_RSP], rsp
    fxsave [rdi + T_FX]
    mov ecx, 0xC0000100         ; FS_BASE (thread-local storage)
    rdmsr
    shl rdx, 32
    or rax, rdx
    mov [rdi + T_FSBASE], rax
    mov ecx, 0xC0000101         ; GS_BASE: ogni thread il suo
    rdmsr
    shl rdx, 32
    or rax, rdx
    mov [rdi + T_GSBASE], rax
    call save_globals
    mov rdi, rbx
    mov [cur_task], rdi
    call load_globals
    mov rax, [proc_cr3]         ; quello del capogruppo
    test rax, rax
    jnz .cr3
    mov rax, [kernel_cr3]
.cr3:
    mov rdx, cr3
    cmp rax, rdx
    je .same_cr3
    mov cr3, rax
.same_cr3:
    mov rax, [rdi + T_KTOP]
    mov [tss_rsp0], rax
    mov [cur_kstack_top], rax
    fxrstor [rdi + T_FX]
    mov rax, [rdi + T_FSBASE]
    mov rdx, rax
    shr rdx, 32
    mov ecx, 0xC0000100
    wrmsr
    mov rax, [rdi + T_GSBASE]
    mov rdx, rax
    shr rdx, 32
    mov ecx, 0xC0000101
    wrmsr
    mov rsp, [rdi + T_RSP]
    popfq
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
.same:
    ret

; schedule: passa al prossimo task pronto (round robin). Se nessuno e'
; pronto, la CPU dorme finche' un interrupt non sveglia qualcuno.
schedule:
    pushfq
    cli
.retry:
    mov rax, [cur_task]
    mov rdi, rax
.next:
    mov rdi, [rdi + T_NEXT]
    test rdi, rdi
    jnz .check
    mov rdi, [task_list]
.check:
    cmp dword [rdi + T_STATE], TS_READY
    je .found
    cmp rdi, rax
    jne .next
    mov byte [in_idle], 1       ; nessuno pronto: aspetta un interrupt
    push rax
    push rdi
    call ext2_idle              ; CPU libera: il disco si mette in pari
    call kc_idle                ; e l'heap restituisce cio' che tiene da parte
    pop rdi
    pop rax
    sti
    hlt
    cli
    mov byte [in_idle], 0
    jmp .retry
.found:
    call switch_to
    popfq
    ret

; sleep_on: rdi = canale. Da chiamare a interrupt disabilitati dopo aver
; controllato la condizione, cosi' nessun wakeup va perso.
sleep_on:
    mov rax, [cur_task]
    mov [rax + T_WCHAN], rdi
    mov dword [rax + T_STATE], TS_BLOCKED
    jmp schedule

; sleep_disk: come sleep_on (rdi = canale, interrupt disabilitati), per chi
; aspetta il disco a meta' di una chiamata di sistema: i buffer di lavoro
; condivisi (percorsi, stat, ...: la sezione .scratch) vengono salvati e poi
; rimessi, cosi' le chiamate degli altri processi non li rovinano.
sleep_disk:
    push rbx
    push rdi
    mov rbx, [cur_task]
    mov rdi, [rbx + T_SCRATCH]
    test rdi, rdi
    jnz .have
    mov rdi, scratch_end
    sub rdi, scratch_start
    call kmalloc
    mov [rbx + T_SCRATCH], rax
    mov rdi, rax
    test rax, rax
    jz .sleep                   ; senza memoria: si dorme comunque
.have:
    mov rsi, scratch_start
    mov rcx, scratch_end
    sub rcx, rsi
    rep movsb
.sleep:
    pop rdi
    call sleep_on
    mov rsi, [rbx + T_SCRATCH]
    test rsi, rsi
    jz .out
    mov rdi, scratch_start
    mov rcx, scratch_end
    sub rcx, rdi
    rep movsb
.out:
    pop rbx
    ret

; yield_disk: cede la CPU a chi e' pronto restando pronto, con i buffer di
; lavoro salvati come in sleep_disk: per i lavori lunghi dentro il kernel
yield_disk:
    push rbx
    mov rbx, [cur_task]
    mov rdi, [rbx + T_SCRATCH]
    test rdi, rdi
    jnz .have
    mov rdi, scratch_end
    sub rdi, scratch_start
    call kmalloc
    mov [rbx + T_SCRATCH], rax
    mov rdi, rax
    test rax, rax
    jz .out                     ; senza memoria: niente cessione
.have:
    mov rsi, scratch_start
    mov rcx, scratch_end
    sub rcx, rsi
    rep movsb
    call schedule
    mov rsi, [rbx + T_SCRATCH]
    mov rdi, scratch_start
    mov rcx, scratch_end
    sub rcx, rdi
    rep movsb
.out:
    pop rbx
    ret

; wakeup: rdi = canale. Rende pronti tutti i task che dormono su di esso.
wakeup:
    mov rax, [task_list]
.t:
    test rax, rax
    jz .out
    cmp dword [rax + T_STATE], TS_BLOCKED
    jne .n
    cmp [rax + T_WCHAN], rdi
    jne .n
    mov dword [rax + T_STATE], TS_READY
    mov qword [rax + T_WCHAN], 0
.n:
    mov rax, [rax + T_NEXT]
    jmp .t
.out:
    ret

; preempt: chiamata dall'IRQ del timer quando la CPU era nel ring 3
preempt:
    call check_kill
    jmp schedule

; check_kill: se il task corrente ha un segnale fatale in sospeso, muore.
check_kill:
    mov rax, [cur_task]
    mov rdi, [rax + T_KILL]
    test rdi, rdi
    jnz do_exit                 ; stato di wait4: numero del segnale
    ret

; ============================================================================
;  Uscita e attesa
; ============================================================================
; proc_exit: edi = codice di uscita (exit/exit_group)
proc_exit:
    movzx edi, dil
    shl edi, 8

; do_exit: edi = stato nel formato di wait4. Muore tutto il processo: gli
; altri thread ricevono un segnale fatale e usciranno da soli. Non ritorna.
do_exit:
    cli
    mov rbx, [cur_task]
    mov r13, [rbx + T_LEADER]
    cmp qword [r13 + T_GEXIT], 0
    jne thread_exit
    mov qword [r13 + T_GEXIT], 1
    mov edi, edi
    mov [r13 + T_GSTATUS], rdi
    mov rax, [task_list]
.others:
    test rax, rax
    jz thread_exit
    cmp rax, rbx
    je .next
    cmp [rax + T_LEADER], r13
    jne .next
    cmp dword [rax + T_STATE], TS_DEAD
    je .next
    cmp qword [rax + T_KILL], 0
    jne .wake
    mov qword [rax + T_KILL], SIGKILL
.wake:
    cmp dword [rax + T_STATE], TS_BLOCKED
    jne .next
    mov dword [rax + T_STATE], TS_READY
    mov qword [rax + T_WCHAN], 0
.next:
    mov rax, [rax + T_NEXT]
    jmp .others

; sys_exit_thread: exit(code) - finisce solo il thread che la chiama; se e'
; l'ultimo, il suo codice diventa quello del processo
sys_exit_thread:
    cli
    movzx edi, dil
    shl edi, 8
    mov rbx, [cur_task]
    mov r13, [rbx + T_LEADER]
    cmp qword [r13 + T_GEXIT], 0
    jne thread_exit
    mov [r13 + T_GSTATUS], rdi

; thread_exit: rbx = task corrente, r13 = capogruppo. Non ritorna.
thread_exit:
    mov rdi, [rbx + T_CTID]     ; pthread_join aspetta su questo indirizzo
    test rdi, rdi
    jz .noctid
    mov qword [rbx + T_CTID], 0
    cmp qword [r13 + T_NTHREADS], 1
    je .noctid                  ; ultimo thread: nessuno puo' aspettare
    push rdi
    push 0
    mov rsi, rsp
    mov edx, 4
    call copy_to_user
    pop rax
    pop rdi
    mov esi, 1
    call futex_wake
.noctid:
    dec qword [r13 + T_NTHREADS]
    jnz .dead                   ; restano altri thread: il processo continua
    ; --- ultimo thread: il processo finisce ---
    mov rax, [r13 + T_GSTATUS]
    mov [r13 + T_STATUS], eax
    xor r12d, r12d              ; chiude tutti i file
.fd:
    mov rdi, [fd_table + r12*8]
    test rdi, rdi
    jz .nfd
    mov qword [fd_table + r12*8], 0
    call file_put
    cli
.nfd:
    inc r12d
    cmp r12d, FD_MAX
    jne .fd
    mov rdi, [cwd_inode]        ; rilascia la cartella corrente
    mov qword [cwd_inode], 0
    test rdi, rdi
    jz .nocwd
    dec qword [rdi + I_REFS]
    call inode_put
    cli
.nocwd:
    xor eax, eax
    xor edx, edx
    mov ecx, 0xC0000100
    wrmsr
    mov ecx, 0xC0000101
    wrmsr
    call proc_free_space        ; torna alla PML4 del kernel e libera tutto
    mov rax, [task_list]        ; i figli orfani passano al task 0
.orphans:
    test rax, rax
    jz .orph_done
    cmp [rax + T_PARENT], r13
    jne .on
    mov rcx, task0
    mov [rax + T_PARENT], rcx
    cmp dword [rax + T_STATE], TS_ZOMBIE
    jne .on
    push rax
    mov rdi, task0
    call wakeup
    pop rax
.on:
    mov rax, [rax + T_NEXT]
    jmp .orphans
.orph_done:
    mov dword [rbx + T_STATE], TS_DEAD
    mov dword [r13 + T_STATE], TS_ZOMBIE
    mov rdi, [r13 + T_PARENT]
    mov esi, SIGCHLD            ; il padre viene avvisato, come su Linux
    call do_kill
    mov rdi, [r13 + T_PARENT]
    call wakeup                 ; il padre aspetta sul proprio indirizzo
    mov rdi, poll_chan
    call wakeup
    jmp .gone
.dead:
    mov dword [rbx + T_STATE], TS_DEAD
.gone:
    call schedule               ; un task finito non viene piu' scelto
.forever:
    hlt
    jmp .forever

; reap_dead: libera i thread finiti (non i capigruppo: quelli li raccoglie
; wait4 quando diventano zombie). Chi e' sulla CPU non viene toccato.
reap_dead:
    push rbx
    push r12
    pushfq
    cli
    lea r12, [task_list]
.t:
    mov rbx, [r12]
    test rbx, rbx
    jz .out
    cmp dword [rbx + T_STATE], TS_DEAD
    jne .keep
    cmp [rbx + T_LEADER], rbx
    je .keep
    cmp rbx, [cur_task]
    je .keep
    mov rax, [rbx + T_NEXT]
    mov [r12], rax
    mov rdi, [rbx + T_KSTACK]
    call kfree
    mov rdi, [rbx + T_SCRATCH]
    test rdi, rdi
    jz .nos
    call kfree
.nos:
    mov rdi, rbx
    call kfree
    jmp .t
.keep:
    mov r12, rbx                ; T_NEXT e' all'offset 0
    jmp .t
.out:
    popfq
    pop r12
    pop rbx
    ret

; ============================================================================
;  futex: le attese dei thread (mutex, condizioni, pthread_join)
; ============================================================================
; futex_key: rdi = indirizzo utente, esi = operazione -> rax = chiave.
; Un futex senza FUTEX_PRIVATE_FLAG in una pagina di memoria condivisa
; (memfd, shm) e' lo stesso per tutti i processi che la mappano: la chiave e'
; l'indirizzo fisico, visto nella mappa diretta (meta' alta, quindi diverso da
; ogni indirizzo utente). Altrimenti la chiave e' l'indirizzo virtuale.
FUTEX_SHPTE equ 1 << 11         ; PTE_SHARED
futex_key:
    mov rax, rdi
    test esi, 128               ; FUTEX_PRIVATE_FLAG
    jnz .out
    push rdi
    call vmm_pte
    pop rdi
    test rax, rax
    jz .virt
    mov rcx, [rax]
    test cl, 1
    jnz .there
    bt rcx, 52                  ; pagina condivisa che questo processo non ha
    jnc .virt                   ; ancora toccato: prima la si fa arrivare
    push rdi
    push rsi
    push rdx
    push rax                    ; la PTE
    sub rsp, 8
    mov rsi, rdi
    mov rdi, rsp
    mov edx, 4
    call copy_from_user
    add rsp, 8
    pop rax
    pop rdx
    pop rsi
    pop rdi
    mov rcx, [rax]
    test cl, 1
    jz .virt
.there:
    test ecx, FUTEX_SHPTE
    jz .virt
    mov rax, 0x000FFFFFFFFFF000
    and rax, rcx
    mov rcx, rdi
    and ecx, 0xFFF
    add rax, rcx
    mov rcx, HHDM
    add rax, rcx
    ret
.virt:
    mov rax, rdi
.out:
    ret

; futex_wake: rdi = chiave (futex_key), esi = quanti al massimo -> eax = svegliati
; Una chiave privata vale solo per i thread dello stesso processo, una
; condivisa (negativa: indirizzo fisico) per tutti.
futex_wake:
    xor eax, eax
    mov rcx, [cur_task]
    mov r8, [rcx + T_LEADER]
    mov rcx, [task_list]
.t:
    test rcx, rcx
    jz .out
    cmp eax, esi
    jae .out
    cmp dword [rcx + T_STATE], TS_BLOCKED
    jne .n
    cmp [rcx + T_WCHAN], rdi
    jne .n
    test rdi, rdi
    js .take
    cmp [rcx + T_LEADER], r8
    jne .n
.take:
    mov dword [rcx + T_STATE], TS_READY
    mov qword [rcx + T_WCHAN], 0
    mov qword [rcx + T_DEADLINE], -2
    inc eax
.n:
    mov rcx, [rcx + T_NEXT]
    jmp .t
.out:
    ret

; fine_deadlines: a ogni millisecondo, sveglia chi ha un'attesa a tempo
; scaduta (T_DEADLINE in millisecondi: futex, nanosleep, poll, select, epoll)
; -> eax = 1 se ha svegliato qualcuno
global fine_deadlines
fine_deadlines:
    mov rdx, [mticks]
    mov rcx, [task_list]
    xor eax, eax
.t:
    test rcx, rcx
    jz .out
    cmp dword [rcx + T_STATE], TS_BLOCKED
    jne .n
    mov r8, [rcx + T_DEADLINE]
    test r8, r8
    jle .n
    cmp rdx, r8
    jb .n
    mov dword [rcx + T_STATE], TS_READY
    mov qword [rcx + T_WCHAN], 0
    mov qword [rcx + T_DEADLINE], -1
    mov eax, 1
.n:
    mov rcx, [rcx + T_NEXT]
    jmp .t
.out:
    ret

; timer_deadlines: a ogni tick (10 ms), alarm e setitimer
timer_deadlines:
    mov rdx, [ticks]
    mov rax, [task_list]
.t:
    test rax, rax
    jz .out
    mov rcx, [rax + T_ALARM]    ; alarm / setitimer: SIGALRM alla scadenza
    test rcx, rcx
    jz .next
    cmp rdx, rcx
    jb .next
    mov rcx, [rax + T_ITIVAL]
    test rcx, rcx
    jz .once
    add rcx, rdx
.once:
    mov [rax + T_ALARM], rcx
    push rax
    push rdx
    mov rdi, rax
    mov esi, SIGALRM
    call do_kill
    pop rdx
    pop rax
.next:
    mov rax, [rax + T_NEXT]
    jmp .t
.out:
    ret

; alarm_left: -> rax = tick che mancano alla sveglia del processo (0 = spenta)
alarm_left:
    mov rcx, [cur_task]
    mov rcx, [rcx + T_LEADER]
    mov rax, [rcx + T_ALARM]
    test rax, rax
    jz .r
    sub rax, [ticks]
    jg .r
    mov eax, 1
.r:
    ret

; alarm(secondi) -> secondi che mancavano alla sveglia precedente
sys_alarm:
    pushfq
    cli
    call alarm_left
    add rax, 99
    xor edx, edx
    mov r8d, 100
    div r8
    mov edx, edi
    imul rdx, rdx, 100
    test rdx, rdx
    jz .set
    add rdx, [ticks]
.set:
    mov [rcx + T_ALARM], rdx
    mov qword [rcx + T_ITIVAL], 0
    popfq
    ret

; tv_ticks: [rsi] = struct timeval -> rax = tick (arrotondati in su)
tv_ticks:
    mov rax, [rsi + 8]
    add rax, 9999
    xor edx, edx
    mov r8d, 10000
    div r8
    imul rdx, [rsi], 100
    add rax, rdx
    ret

; ticks_tv2: rax = tick, rdi = struct timeval
ticks_tv2:
    xor edx, edx
    mov r8d, 100
    div r8
    mov [rdi], rax
    imul rdx, rdx, 10000
    mov [rdi + 8], rdx
    ret

; itimer_get: [rsp + 8..] = struct itimerval con il timer corrente (per
; getitimer e setitimer; usa rdi come destinazione)
itimer_get:
    push rdi
    mov rcx, [cur_task]
    mov rcx, [rcx + T_LEADER]
    mov rax, [rcx + T_ITIVAL]
    call ticks_tv2
    call alarm_left
    mov rdi, [rsp]
    add rdi, 16
    call ticks_tv2
    pop rdi
    ret

; getitimer(which, value)
sys_getitimer:
    test edi, edi
    jnz .zero                   ; solo ITIMER_REAL esiste davvero
    push rbx
    mov rbx, rsi
    sub rsp, 32
    mov rdi, rsp
    call itimer_get
    mov rdi, rbx
    mov rsi, rsp
    mov edx, 32
    call copy_to_user
    add rsp, 32
    pop rbx
    ret
.zero:
    xor eax, eax
    ret

; setitimer(which, new, old)
sys_setitimer:
    test edi, edi
    jnz sys_getitimer.zero
    push rbx
    push r12
    mov rbx, rsi
    mov r12, rdx
    sub rsp, 64
    mov rdi, rsp
    call itimer_get             ; il valore di prima
    xor eax, eax
    mov [rsp + 32], rax
    mov [rsp + 40], rax
    mov [rsp + 48], rax
    mov [rsp + 56], rax
    test rbx, rbx
    jz .old
    lea rdi, [rsp + 32]
    mov rsi, rbx
    mov edx, 32
    call copy_from_user
    test rax, rax
    jnz .out
    lea rsi, [rsp + 32]
    call tv_ticks
    mov r9, rax                 ; intervallo
    lea rsi, [rsp + 48]
    call tv_ticks               ; prima scadenza
    mov rcx, [cur_task]
    mov rcx, [rcx + T_LEADER]
    pushfq
    cli
    mov [rcx + T_ITIVAL], r9
    test rax, rax
    jz .arm
    add rax, [ticks]
.arm:
    mov [rcx + T_ALARM], rax
    popfq
.old:
    xor eax, eax
    test r12, r12
    jz .out
    mov rdi, r12
    mov rsi, rsp
    mov edx, 32
    call copy_to_user
.out:
    add rsp, 64
    pop r12
    pop rbx
    ret

; futex(uaddr, op, val, timeout / val2, uaddr2, val3)
sys_futex:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12d, edx
    mov r13, rcx
    mov r14, r8
    mov r15d, esi
    mov eax, esi
    and eax, 0x7F               ; senza FUTEX_PRIVATE e FUTEX_CLOCK_REALTIME
    cmp eax, 0
    je .wait
    cmp eax, 9                  ; WAIT_BITSET: scadenza assoluta
    je .wait
    cmp eax, 1
    je .wake
    cmp eax, 10
    je .wake
    cmp eax, 3
    je .requeue
    cmp eax, 4
    je .cmp_requeue
    cmp eax, 5
    je .wake_op
    mov rax, -ENOSYS
    jmp .out
.wake:
    mov rdi, rbx
    mov esi, r15d
    call futex_key
    cli
    mov rdi, rax
    mov esi, r12d
    call futex_wake
    sti
    jmp .out
.wake_op:                       ; *uaddr2 = vecchio OP arg; sveglia val su uaddr,
    push r9                     ; e val2 su uaddr2 se vecchio CMP arg (Qt 6: QSemaphore)
    mov rdi, r14
    mov esi, r15d
    call futex_key
    push rax                    ; chiave di uaddr2
    mov rdi, rbx
    mov esi, r15d
    call futex_key
    push rax                    ; chiave di uaddr
    sub rsp, 16                 ; [rsp] appoggio, [rsp+8] vecchio valore,
    cli                         ; [rsp+16] chiave 1, [rsp+24] chiave 2, [rsp+32] val3
    mov rdi, rsp
    mov rsi, r14
    mov edx, 4
    call copy_from_user
    test rax, rax
    jnz .wo_end
    mov r8d, [rsp]
    mov [rsp + 8], r8d
    mov r9d, [rsp + 32]
    mov r11d, r9d
    shr r11d, 28                ; operazione (bit 3: l'argomento e' uno spostamento)
    mov r10d, r9d
    shl r10d, 8
    sar r10d, 20                ; argomento (12 bit con segno)
    test r11d, 8
    jz .wo_op
    and r11d, 7
    mov ecx, r10d
    mov r10d, 1
    shl r10d, cl
.wo_op:
    mov edx, r8d
    cmp r11d, 0                 ; SET
    jne .wo_1
    mov edx, r10d
    jmp .wo_st
.wo_1:
    cmp r11d, 1                 ; ADD
    jne .wo_2
    add edx, r10d
    jmp .wo_st
.wo_2:
    cmp r11d, 2                 ; OR
    jne .wo_3
    or edx, r10d
    jmp .wo_st
.wo_3:
    cmp r11d, 3                 ; ANDN
    jne .wo_4
    not r10d
    and edx, r10d
    jmp .wo_st
.wo_4:
    mov rax, -ENOSYS
    cmp r11d, 4                 ; XOR
    jne .wo_end
    xor edx, r10d
.wo_st:
    mov [rsp], edx
    mov rdi, r14
    mov rsi, rsp
    mov edx, 4
    call copy_to_user
    test rax, rax
    jnz .wo_end
    mov rdi, [rsp + 16]         ; sveglia su uaddr
    mov esi, r12d
    call futex_wake
    mov [rsp], rax
    mov r9d, [rsp + 32]         ; il confronto sul vecchio valore
    mov ecx, r9d
    shr ecx, 24
    and ecx, 15
    mov r10d, r9d
    shl r10d, 20
    sar r10d, 20
    mov r8d, [rsp + 8]
    test ecx, ecx
    jz .wo_eq
    cmp ecx, 1
    je .wo_ne
    cmp ecx, 2
    je .wo_lt
    cmp ecx, 3
    je .wo_le
    cmp ecx, 4
    je .wo_gt
    cmp ecx, 5
    je .wo_ge
    jmp .wo_done
.wo_eq:
    cmp r8d, r10d
    je .wo_2nd
    jmp .wo_done
.wo_ne:
    cmp r8d, r10d
    jne .wo_2nd
    jmp .wo_done
.wo_lt:
    cmp r8d, r10d
    jl .wo_2nd
    jmp .wo_done
.wo_le:
    cmp r8d, r10d
    jle .wo_2nd
    jmp .wo_done
.wo_gt:
    cmp r8d, r10d
    jg .wo_2nd
    jmp .wo_done
.wo_ge:
    cmp r8d, r10d
    jge .wo_2nd
    jmp .wo_done
.wo_2nd:
    mov rdi, [rsp + 24]         ; e su uaddr2 (val2 sta nel posto del timeout)
    mov esi, r13d
    call futex_wake
    add [rsp], rax
.wo_done:
    mov rax, [rsp]
.wo_end:
    sti
    add rsp, 40
    jmp .out
.cmp_requeue:
    sub rsp, 8
    mov rdi, rsp
    mov rsi, rbx
    mov edx, 4
    push r9
    call copy_from_user
    pop r9
    pop rcx
    test rax, rax
    jnz .out
    cmp ecx, r9d
    mov rax, -EAGAIN
    jne .out
.requeue:                       ; sveglia val, sposta fino a val2 su uaddr2
    mov rdi, r14
    mov esi, r15d
    call futex_key
    mov r14, rax                ; chiave di uaddr2
    mov rdi, rbx
    mov esi, r15d
    call futex_key
    mov rbx, rax                ; chiave di uaddr (rbx non serve piu' come indirizzo)
    cli
    mov rdi, rbx
    mov esi, r12d
    call futex_wake
    mov rcx, [cur_task]
    mov r8, [rcx + T_LEADER]
    mov rcx, [task_list]
    xor edx, edx
.rq:
    test rcx, rcx
    jz .rq_done
    cmp rdx, r13
    jae .rq_done
    cmp dword [rcx + T_STATE], TS_BLOCKED
    jne .rq_n
    cmp [rcx + T_WCHAN], rbx
    jne .rq_n
    test rbx, rbx
    js .rq_take
    cmp [rcx + T_LEADER], r8
    jne .rq_n
.rq_take:
    mov [rcx + T_WCHAN], r14
    inc rdx
.rq_n:
    mov rcx, [rcx + T_NEXT]
    jmp .rq
.rq_done:
    sti
    add rax, rdx
    jmp .out
.wait:
    xor r14d, r14d              ; scadenza in tick (0 = nessuna)
    test r13, r13
    jz .nolimit
    sub rsp, 16
    mov rdi, rsp
    mov rsi, r13
    mov edx, 16
    call copy_from_user
    pop rcx                     ; secondi
    pop r8                      ; nanosecondi
    test rax, rax
    jnz .out
    mov rax, r8                 ; in millisecondi, per eccesso
    add rax, 999999
    xor edx, edx
    mov r9d, 1000000
    div r9
    imul rcx, rcx, 1000
    add rax, rcx
    mov r14, rax
    mov eax, r15d
    and eax, 0x7F
    cmp eax, 9
    je .absolute
    add r14, [mticks]           ; FUTEX_WAIT: durata
    jmp .limit
.absolute:
    test r15d, 256              ; FUTEX_CLOCK_REALTIME: dall'ora Unix ai ms dall'avvio
    jz .limit
    mov rax, [boot_epoch]
    imul rax, rax, 1000
    sub r14, rax
.limit:
    mov rax, -ETIMEDOUT
    cmp r14, 0
    jle .out
    cmp r14, [mticks]
    jbe .out
.nolimit:
    call signal_pending
    test rax, rax
    mov rax, -EINTR
    jnz .out
    mov rdi, rbx
    mov esi, r15d
    call futex_key
    mov r13, rax                ; chiave su cui si dorme
    cli                         ; da qui nessun wake puo' andare perso
    sub rsp, 8
    mov rdi, rsp
    mov rsi, rbx
    mov edx, 4
    call copy_from_user
    pop rcx
    test rax, rax
    jnz .unlock
    cmp ecx, r12d
    mov rax, -EAGAIN
    jne .unlock                 ; il valore e' gia' cambiato: non si dorme
    mov rax, [cur_task]
    mov [rax + T_DEADLINE], r14
    mov rdi, r13
    call sleep_on
    mov rcx, [cur_task]
    mov rdx, [rcx + T_DEADLINE]
    mov qword [rcx + T_DEADLINE], 0
    xor eax, eax
    cmp rdx, -2                 ; svegliato da FUTEX_WAKE
    je .unlock
    mov rax, -ETIMEDOUT
    cmp rdx, -1
    je .unlock
    call signal_pending
    test rax, rax
    mov rax, -EINTR
    jnz .unlock
    xor eax, eax                ; risveglio spurio: chi chiama ricontrolla
.unlock:
    sti
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; set_tid_address(tidptr) / gettid() / sched_yield() / sched_getaffinity()
sys_set_tid_address:
    mov rax, [cur_task]
    mov [rax + T_CTID], rdi
    mov rax, [rax + T_PID]
    ret
sys_gettid:
    mov rax, [cur_task]
    mov rax, [rax + T_PID]
    ret
sys_sched_yield:
    call schedule
    xor eax, eax
    ret
sys_sched_getaffinity:          ; una CPU sola
    cmp rsi, 8
    jb .inval
    push 1
    mov rdi, rdx
    mov rsi, rsp
    mov edx, 8
    call copy_to_user
    add rsp, 8
    test rax, rax
    jnz .out
    mov eax, 8
.out:
    ret
.inval:
    mov rax, -EINVAL
    ret

; reap: rdi = task zombie -> eax = pid, edx = stato. Lo toglie dalla lista.
reap:
    push rbx
    mov rbx, rdi
    lea rcx, [task_list]
.find:
    mov rax, [rcx]
    cmp rax, rbx
    je .unlink
    mov rcx, rax                ; T_NEXT e' all'offset 0
    jmp .find
.unlink:
    mov rax, [rbx + T_NEXT]
    mov [rcx], rax
    push qword [rbx + T_PID]
    push qword [rbx + T_STATUS]
    mov rdi, rbx
    call proc_remove_task       ; sparisce da /proc
    mov rdi, [rbx + T_KSTACK]
    call kfree
    mov rdi, [rbx + T_SCRATCH]
    test rdi, rdi
    jz .noscratch
    call kfree
.noscratch:
    mov rdi, rbx
    call kfree
    pop rdx
    pop rax
    pop rbx
    ret

; find_child: rdi = pid cercato (-1 = qualunque) -> rax = zombie da raccogliere,
; oppure 0 con edx = 1 se esistono figli, 0 se no
find_child:
    mov rcx, [cur_task]         ; i figli sono del processo: li aspetta
    mov rcx, [rcx + T_LEADER]   ; qualunque suo thread
    mov rax, [task_list]
    xor edx, edx
.t:
    test rax, rax
    jz .out
    cmp [rax + T_PARENT], rcx
    jne .n
    cmp [rax + T_LEADER], rax   ; i thread dei figli non sono figli
    jne .n
    cmp rdi, -1
    je .match
    cmp rdi, 0                  ; 0 o < -1: gruppi di processi, qui = qualunque
    jle .match
    cmp [rax + T_PID], rdi
    jne .n
.match:
    mov edx, 1
    cmp dword [rax + T_STATE], TS_ZOMBIE
    je .zombie
.n:
    mov rax, [rax + T_NEXT]
    jmp .t
.out:
    xor eax, eax
.zombie:
    ret

; wait4(pid, status, options, rusage)
sys_wait4:
    push rbx
    push r12
    push r13
    push r14
    movsxd rbx, edi
    mov r12, rsi
    mov r13d, edx
    mov r14, rcx                ; struct rusage (o NULL)
.again:
    cli
    mov rdi, rbx
    call find_child
    test rax, rax
    jnz .got
    test edx, edx
    jz .echild
    test r13d, 1                ; WNOHANG
    jnz .none
    call signal_pending
    test rax, rax
    jnz .eintr
    mov rdi, [cur_task]         ; chi esce sveglia il capogruppo del padre
    mov rdi, [rdi + T_LEADER]
    call sleep_on
    jmp .again
.got:
    sub rsp, 144                ; struct rusage: tempi del figlio, resto a zero
    push rax
    lea rdi, [rsp + 8]
    xor eax, eax
    mov ecx, 144 / 8
    rep stosq
    mov rax, [rsp]
    mov rcx, [rax + T_UTIME]
    lea rdi, [rsp + 8]
    call ticks_tv
    mov rax, [rsp]
    mov rcx, [rax + T_STIME]
    lea rdi, [rsp + 24]
    call ticks_tv
    pop rdi
    call reap
    sti
    mov rbx, rax
    push rdx
    test r14, r14
    jz .no_ru
    mov rdi, r14
    lea rsi, [rsp + 8]
    mov edx, 144
    call copy_to_user
.no_ru:
    pop rdx
    add rsp, 144
    test r12, r12
    jz .ret_pid
    sub rsp, 16
    mov [rsp], edx              ; status (int), poi copiato all'utente
    mov rsi, rsp
    mov rdi, r12
    mov edx, 4
    call copy_to_user
    add rsp, 16
    test rax, rax
    jnz .out
.ret_pid:
    mov rax, rbx
    jmp .out
.none:
    sti
    xor eax, eax
    jmp .out
.echild:
    sti
    mov rax, -ECHILD
    jmp .out
.eintr:
    sti
    mov rax, -EINTR
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; waitid(idtype, id, siginfo, options, rusage): come wait4, ma il risultato in
; un siginfo; con WNOWAIT il figlio resta da raccogliere (Firefox controlla cosi'
; i suoi processi). P_ALL, P_PID, P_PGID (= qualunque); WEXITED, WNOHANG, WNOWAIT.
sys_waitid:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rdx                ; siginfo
    mov r13d, ecx               ; opzioni
    mov rbx, -1
    cmp edi, 0                  ; P_ALL
    je .id
    xor ebx, ebx
    cmp edi, 2                  ; P_PGID: qui vale qualunque
    je .id
    mov rax, -EINVAL
    cmp edi, 1                  ; P_PID
    jne .out
    movsxd rbx, esi
.id:
    mov rax, -EINVAL
    test r13d, 4                ; WEXITED: gli altri eventi qui non ci sono
    jz .out
.again:
    cli
    mov rdi, rbx
    call find_child
    test rax, rax
    jnz .got
    test edx, edx
    jz .echild
    test r13d, 1                ; WNOHANG: niente, siginfo a zero
    jnz .none
    call signal_pending
    test rax, rax
    jnz .eintr
    mov rdi, [cur_task]
    mov rdi, [rdi + T_LEADER]
    call sleep_on
    jmp .again
.got:
    mov r14, rax
    sub rsp, 128
    mov rdi, rsp
    xor eax, eax
    mov ecx, 16
    rep stosq
    mov dword [rsp], SIGCHLD    ; si_signo
    mov rax, [r14 + T_PID]
    mov [rsp + 16], eax         ; si_pid
    mov eax, [r14 + T_STATUS]   ; stato nel formato di wait4
    mov ecx, eax
    and ecx, 0x7F
    jnz .killed
    shr eax, 8
    and eax, 0xFF
    mov dword [rsp + 8], 1      ; CLD_EXITED
    jmp .st
.killed:
    mov dword [rsp + 8], 2      ; CLD_KILLED
    test eax, 0x80
    jz .k1
    mov dword [rsp + 8], 3      ; CLD_DUMPED
.k1:
    mov eax, ecx
.st:
    mov [rsp + 24], eax         ; si_status
    test r13d, 0x01000000       ; WNOWAIT: resta zombie
    jnz .keep
    mov rdi, r14
    call reap
.keep:
    sti
    xor eax, eax
    test r12, r12
    jz .gfree
    mov rdi, r12
    mov rsi, rsp
    mov edx, 128
    call copy_to_user
.gfree:
    add rsp, 128
    jmp .out
.none:
    sti
    xor eax, eax
    test r12, r12
    jz .out
    sub rsp, 128
    mov rdi, rsp
    mov ecx, 16
    rep stosq
    mov rdi, r12
    mov rsi, rsp
    mov edx, 128
    call copy_to_user
    add rsp, 128
    jmp .out
.echild:
    sti
    mov rax, -ECHILD
    jmp .out
.eintr:
    sti
    mov rax, -EINTR
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ticks_tv: rcx = tick (100 Hz), rdi = struct timeval -> secondi, microsecondi
ticks_tv:
    mov rax, rcx
    xor edx, edx
    mov ecx, 100
    div rcx
    mov [rdi], rax
    imul rdx, 10000
    mov [rdi + 8], rdx
    ret

; kwait: rdi = pid -> eax = stato. Per la shell del kernel (task 0): intanto
; raccoglie anche gli orfani che le sono stati affidati.
kwait:
    push rbx
    push r12
    mov rbx, rdi
.again:
    cli
    mov rdi, -1
    call find_child
    test rax, rax
    jz .sleep
    mov r12, [rax + T_PID]
    mov rdi, rax
    call reap
    cmp r12, rbx
    jne .again
    sti
    mov eax, edx
    pop r12
    pop rbx
    ret
.sleep:
    mov rdi, [cur_task]
    call sleep_on
    jmp .again

; ============================================================================
;  Segnali (per ora: azione predefinita o ignorato)
; ============================================================================
; do_kill: rdi = task, esi = segnale
do_kill:
    test esi, esi
    jz .out
    cmp esi, SIGKILL
    je .fatal
    cmp dword [rdi + T_STATE], TS_DEAD
    je .out
    mov eax, esi
    shl eax, 5
    mov rcx, [rdi + T_LEADER]
    mov rax, [rcx + T_SIGACT + rax]
    cmp rax, SIG_IGN
    je .out
    lea ecx, [esi - 1]          ; bloccato? resta in attesa (sigtimedwait, o
    mov rdx, [rdi + T_SIGMASK]  ; consegna quando verra' sbloccato), anche se
    bt rdx, rcx                 ; l'azione predefinita e' terminare
    jnc .unblocked
    bts [rdi + T_SIGPEND], rcx
    ret
.unblocked:
    cmp rax, SIG_DFL
    jne .handler
    cmp esi, 31
    ja .fatal                   ; segnali real-time: terminano
    mov eax, 1                  ; azione predefinita "ignora":
    mov ecx, esi                ; SIGCHLD 17, SIGCONT 18, SIGSTOP/TSTP/TTIN/TTOU
    shl eax, cl                 ; 19-22 (lo stop arrivera' col job control),
    test eax, (1 << 17) | (1 << 18) | (1 << 19) | (1 << 20) | (1 << 21) | (1 << 22) | (1 << 23) | (1 << 28)
    jnz .out                    ; SIGURG 23, SIGWINCH 28
    jmp .fatal
.handler:                       ; c'e' un gestore: il segnale va in coda
    lea ecx, [esi - 1]
    bts [rdi + T_SIGPEND], rcx
    mov rax, [rdi + T_SIGMASK]
    bt rax, rcx
    jc .out                     ; bloccato: aspettera'
    jmp .wake
.fatal:
    cmp qword [rdi + T_KILL], 0
    jne .wake
    mov eax, esi
    mov [rdi + T_KILL], rax
.wake:
    cmp dword [rdi + T_STATE], TS_BLOCKED
    jne .out
    mov dword [rdi + T_STATE], TS_READY  ; interrompe l'attesa: -EINTR
    mov qword [rdi + T_WCHAN], 0
.out:
    ret

; kill_group: rdi = pgid, esi = segnale -> eax = quanti task colpiti
kill_group:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13d, esi
    xor ebx, ebx
    mov rdi, [task_list]
.t:
    test rdi, rdi
    jz .out
    cmp qword [rdi + T_PID], 0
    je .n
    cmp dword [rdi + T_STATE], TS_ZOMBIE
    je .n
    cmp [rdi + T_PGID], r12
    jne .n
    mov esi, r13d
    push rdi
    call do_kill
    pop rdi
    inc ebx
.n:
    mov rdi, [rdi + T_NEXT]
    jmp .t
.out:
    mov eax, ebx
    pop r13
    pop r12
    pop rbx
    ret

; find_task: rdi = pid -> rax = task vivo o 0
find_task:
    mov rax, [task_list]
.t:
    test rax, rax
    jz .out
    cmp [rax + T_PID], rdi
    jne .n
    cmp dword [rax + T_STATE], TS_ZOMBIE
    jne .out
.n:
    mov rax, [rax + T_NEXT]
    jmp .t
.out:
    ret

; kill(pid, sig)
sys_kill:
    cmp esi, 64
    ja .inval
    movsxd rdi, edi
    test rdi, rdi
    jg .one
    jz .own
    cmp rdi, -1
    je .all
    neg rdi
    jmp .group
.own:
    mov rax, [cur_task]
    mov rdi, [rax + T_PGID]
.group:
    call kill_group
    test eax, eax
    jz .srch
    xor eax, eax
    ret
.all:                           ; -1: tutti tranne task 0, init e se stesso
    mov rdi, [task_list]
.at:                            ; come Linux: escluso init (pid 1) e il chiamante
    test rdi, rdi
    jz .done
    cmp qword [rdi + T_PID], 1
    jbe .an
    cmp rdi, [cur_task]
    je .an
    push rdi
    push rsi
    call do_kill
    pop rsi
    pop rdi
.an:
    mov rdi, [rdi + T_NEXT]
    jmp .at
.one:
    push rsi
    call find_task
    pop rsi
    test rax, rax
    jz .srch
    mov rcx, [cur_task]         ; root, oppure lo stesso utente
    mov rcx, [rcx + T_LEADER]
    mov edx, [rcx + T_EUID]
    test edx, edx
    jz .allowed
    mov r8, [rax + T_LEADER]
    cmp edx, [r8 + T_UID]
    je .allowed
    mov edx, [rcx + T_UID]
    cmp edx, [r8 + T_UID]
    je .allowed
    mov rax, -EPERM
    ret
.allowed:
    mov rdi, rax
    call do_kill
.done:
    xor eax, eax
    ret
.srch:
    mov rax, -ESRCH
    ret
.inval:
    mov rax, -EINVAL
    ret

sys_tgkill:                     ; tgkill(tgid, tid, sig): un thread = un processo
    mov edi, esi
    mov esi, edx
sys_tkill:                      ; tkill(tid, sig)
    test edi, edi
    jle sys_kill.inval
    jmp sys_kill

; tty_intr: Ctrl-C sul terminale (chiamata dall'IRQ della tastiera)
tty_intr:
    mov rdi, [tty_fg_pgrp]
    test rdi, rdi
    jz .out
    mov esi, SIGINT
    jmp kill_group
.out:
    ret

; rt_sigaction(sig, act, oldact, sigsetsize)
sys_rt_sigaction:
    cmp edi, 1
    jb .inval
    cmp edi, 64
    ja .inval
    push rbx
    push r12
    push r13
    mov ebx, edi
    mov r12, rsi
    mov r13, rdx
    mov rax, [cur_task]
    mov rax, [rax + T_LEADER]           ; i gestori sono del processo
    shl rbx, 5
    lea rbx, [rax + T_SIGACT + rbx]     ; la struttura di questo segnale
    test r13, r13
    jz .new
    mov rdi, r13
    mov rsi, rbx
    mov edx, 32
    call copy_to_user
    test rax, rax
    jnz .out
.new:
    test r12, r12
    jz .ok
    mov eax, ebx                ; SIGKILL e SIGSTOP non si toccano
    mov rax, [cur_task]
    mov rax, [rax + T_LEADER]
    lea rcx, [rax + T_SIGACT + SIGKILL * 32]
    cmp rbx, rcx
    je .inval_pop
    lea rcx, [rax + T_SIGACT + 19 * 32]
    cmp rbx, rcx
    je .inval_pop
    mov rdi, rbx
    mov rsi, r12
    mov edx, 32
    call copy_from_user
    jmp .out
.ok:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret
.inval_pop:
    mov rax, -EINVAL
    jmp .out
.inval:
    mov rax, -EINVAL
    ret

; sig_reset_on_exec: i gestori tornano a SIG_DFL, gli ignorati restano tali
sig_reset_on_exec:
    mov rax, [cur_task]
    mov rax, [rax + T_LEADER]
    lea rcx, [rax + T_SIGACT]
    mov edx, 64
.s:
    cmp qword [rcx], SIG_IGN
    je .n
    mov qword [rcx], SIG_DFL
.n:
    add rcx, 32
    dec edx
    jnz .s
    ret

; ============================================================================
;  Gruppi di processi e sessioni
; ============================================================================
sys_getppid:
    mov rax, [cur_task]
    mov rax, [rax + T_PARENT]
    test rax, rax
    jz .out
    mov rax, [rax + T_PID]
.out:
    ret

sys_getpgrp:
    xor edi, edi
sys_getpgid:                    ; getpgid(pid)
    mov rax, [cur_task]
    test edi, edi
    jz .have
    movsxd rdi, edi
    call find_task
    test rax, rax
    jz .srch
.have:
    mov rax, [rax + T_PGID]
    ret
.srch:
    mov rax, -ESRCH
    ret

sys_getsid:
    mov rax, [cur_task]
    test edi, edi
    jz .have
    movsxd rdi, edi
    call find_task
    test rax, rax
    jz sys_getpgid.srch
.have:
    mov rax, [rax + T_SID]
    ret

; setpgid(pid, pgid): 0 = se stesso / il proprio pid
sys_setpgid:
    test esi, esi
    js .inval
    mov rax, [cur_task]
    test edi, edi
    jz .have
    push rsi
    movsxd rdi, edi
    call find_task
    pop rsi
    test rax, rax
    jz sys_getpgid.srch
.have:
    test esi, esi
    jnz .set
    mov rsi, [rax + T_PID]
.set:
    mov [rax + T_PGID], rsi
    xor eax, eax
    ret
.inval:
    mov rax, -EINVAL
    ret

sys_setsid:
    mov rax, [cur_task]
    mov rcx, [rax + T_PID]
    cmp [rax + T_PGID], rcx     ; gia' capogruppo: EPERM
    je .perm
    mov [rax + T_PGID], rcx
    mov [rax + T_SID], rcx
    mov qword [rax + T_CTTY], 0 ; sessione nuova: nessun terminale di controllo
    mov rax, rcx
    ret
.perm:
    mov rax, -EPERM
    ret

; ============================================================================
;  Creazione dei processi
; ============================================================================
; task_new: -> rax = task azzerato con stack del kernel e pid (0 se manca memoria)
task_new:
    push rbx
    call reap_dead              ; prima si liberano i thread finiti
    mov edi, T_SIZEOF
    call kmalloc
    test rax, rax
    jz .out
    mov rbx, rax
    mov rdi, rax
    xor eax, eax
    mov ecx, T_SIZEOF / 8
    rep stosq
    mov edi, KSTACK_SIZE
    call kmalloc
    test rax, rax
    jz .nostack
    mov [rbx + T_KSTACK], rax
    add rax, KSTACK_SIZE
    mov [rbx + T_KTOP], rax
    mov rax, [next_pid]
    inc qword [next_pid]
    mov [rbx + T_PID], rax
    mov [rbx + T_TGID], rax
    mov [rbx + T_LEADER], rbx
    mov qword [rbx + T_NTHREADS], 1
    mov qword [rbx + T_ALARM], 0        ; le sveglie non si ereditano
    mov qword [rbx + T_ITIVAL], 0
    mov rax, [ticks]
    mov [rbx + T_START], rax
    mov rax, rbx
    jmp .out
.nostack:
    mov rdi, rbx
    call kfree
    xor eax, eax
.out:
    pop rbx
    ret

; task_link: rdi = task -> in coda alla lista, pronto
task_link:
    push rdi
    call proc_add_task          ; compare in /proc
    pop rdi
task_link_thread:               ; un thread non ha una voce sua in /proc
    mov dword [rdi + T_STATE], TS_READY
    lea rcx, [task_list]
.t:
    mov rax, [rcx]
    test rax, rax
    jz .put
    mov rcx, rax
    jmp .t
.put:
    mov [rcx], rdi
    ret

; child_entry: primo codice eseguito da un task nuovo (dopo il "ret" di
; switch_to). Sullo stack: rdi, rsi, rdx, r10, r8, r9 e un frame iretq.
child_entry:
    pop rdi
    pop rsi
    pop rdx
    pop r10
    pop r8
    pop r9
    xor eax, eax                ; fork() restituisce 0 al figlio
    xor ecx, ecx
    xor r11d, r11d
    iretq

; copy_table: rdi = tabella (fisico), esi = livello (4 = PML4 ... 1 = PT)
; -> rax = copia completa (pagine utente comprese), 0 se manca memoria
copy_table:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12d, esi
    call pmm_alloc_zero
    test rax, rax
    jz .out
    mov r13, rax
    xor r14d, r14d
.entry:
    mov ecx, 512
    cmp r12d, 4
    jne .lim
    mov ecx, 256                ; della PML4 solo la meta' utente
.lim:
    cmp r14d, ecx
    jae .done
    mov rax, HHDM
    add rax, rbx
    mov rdx, [rax + r14*8]
    test dl, 1
    jnz .present
    cmp r12d, 1                 ; pagina pigra mai usata: resta tale nel figlio
    jne .next
    test edx, 1 << 10
    jz .next
    mov rcx, HHDM
    add rcx, r13
    mov [rcx + r14*8], rdx
    bt rdx, 52                  ; pagina di file: una PTE in piu' per il suo slot
    jnc .next
    mov rdi, rdx
    shr rdi, 12
    and edi, 0xFFFF
    call fs_ref
    jmp .next
.present:
    push rdx
    cmp r12d, 1
    jne .down
    ; pagina utente: condivisa, non copiata (copy-on-write). Se era
    ; scrivibile lo diventa solo "logicamente" (bit COW), in entrambi i
    ; processi: la prima scrittura fara' la copia (cow_fault).
    mov rdi, PHYS_MASK
    and rdi, rdx
    push rdi
    call pmm_share
    pop rax
    pop rdx
    jc .fail                    ; troppi proprietari: caso estremo
    test edx, 1 << 11           ; memoria condivisa: resta condivisa e scrivibile
    jnz .store
    test dl, 2                  ; PTE_W
    jz .store
    and rdx, ~2
    or rdx, 1 << 9              ; PTE_COW
    mov rcx, HHDM               ; anche nel padre
    add rcx, rbx
    mov [rcx + r14*8], rdx
    jmp .store
.down:
    mov rdi, PHYS_MASK
    and rdi, rdx
    lea esi, [r12d - 1]
    call copy_table
    pop rdx
    test rax, rax
    jz .fail
.store:
    mov rcx, PHYS_MASK          ; stessi flag, nuovo indirizzo fisico
    not rcx
    and rdx, rcx
    or rax, rdx
    mov rcx, HHDM
    add rcx, r13
    mov [rcx + r14*8], rax
.next:
    inc r14d
    jmp .entry
.done:
    cmp r12d, 4
    jne .ok
    mov rsi, HHDM               ; meta' alta: identica a quella del kernel
    add rsi, [kernel_cr3]
    add rsi, 256 * 8
    mov rdi, HHDM
    add rdi, r13
    add rdi, 256 * 8
    mov ecx, 256
    rep movsq
.ok:
    mov rax, r13
    jmp .out
.fail:
    mov rdi, r13
    mov esi, r12d
    call free_table
    xor eax, eax
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; clone(flags, child_stack, ptid, ctid, tls) - solo processi, non thread
CLONE_VM            equ 0x100
CLONE_THREAD        equ 0x10000
CLONE_SETTLS        equ 0x80000
CLONE_PARENT_SETTID equ 0x100000
CLONE_CHILD_CLEARTID equ 0x200000
CLONE_CHILD_SETTID  equ 0x1000000

sys_fork:
sys_vfork:                      ; vfork = fork (la memoria viene copiata)
    mov edi, SIGCHLD
    xor esi, esi
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
sys_clone:
    ; rbx, rbp, r12-r15 contengono ancora i valori dell'utente (nessuno li
    ; ha toccati dall'istruzione syscall): li salviamo per il figlio
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 48
    mov [rsp], rdi              ; flags
    mov [rsp + 8], rsi          ; child_stack
    mov [rsp + 16], rdx         ; ptid
    mov [rsp + 24], rcx         ; ctid
    mov [rsp + 32], r8          ; tls
%define U_R15 (48 + 0)
%define U_R14 (48 + 8)
%define U_R13 (48 + 16)
%define U_R12 (48 + 24)
%define U_RBP (48 + 32)
%define U_RBX (48 + 40)
    call task_new
    test rax, rax
    jz .nomem
    mov rbx, rax
    mov r12, [rbx + T_PID]
    mov rax, [rsp]
    and eax, CLONE_VM | CLONE_THREAD
    cmp eax, CLONE_VM | CLONE_THREAD
    jne .process
    ; --- thread: stessa memoria, stessi file, stessi gestori del capogruppo.
    ; (CLONE_VM senza CLONE_THREAD, cioe' vfork/posix_spawn, resta una copia) ---
    mov rcx, [cur_task]
    mov rcx, [rcx + T_LEADER]
    mov [rbx + T_LEADER], rcx
    mov rax, [rcx + T_TGID]
    mov [rbx + T_TGID], rax
    inc qword [rcx + T_NTHREADS]
    mov rax, [proc_cr3]
    mov [rbx + T_CR3], rax
    jmp .inherit
.process:
    mov rdi, rbx
    call save_globals           ; brk, mmap, cwd, umask, file descriptor...
    mov rcx, [cur_task]         ; stesso utente del padre
    mov rcx, [rcx + T_LEADER]
    mov rax, [rcx + T_UID]
    mov [rbx + T_UID], rax
    mov rax, [rcx + T_UID + 8]
    mov [rbx + T_UID + 8], rax
    mov rax, [rcx + T_UID + 16]
    mov [rbx + T_UID + 16], rax
    mov rdi, [proc_cr3]
    mov esi, 4
    call copy_table
    test rax, rax
    jz .nomem_task
    mov [rbx + T_CR3], rax
    mov rax, cr3                ; il padre ha perso i permessi di scrittura:
    mov cr3, rax                ; svuota il TLB
    xor ecx, ecx                ; i file aperti ora sono condivisi
.fd:
    mov rax, [rbx + T_FDS + rcx*8]
    test rax, rax
    jz .nfd
    inc qword [rax + F_REFS]
.nfd:
    inc ecx
    cmp ecx, FD_MAX
    jne .fd
    mov rax, [rbx + T_CWD]
    inc qword [rax + I_REFS]
    mov rcx, [cur_task]         ; il padre e' il processo, non il thread che
    mov rcx, [rcx + T_LEADER]   ; chiama (Firefox crea i figli da thread che poi
    mov rax, rcx                ; finiscono: il padre restava un task liberato)
    cmp [rbx + T_LEADER], rbx
    je .parent
    mov rax, [rcx + T_PARENT]   ; un thread: il padre del suo processo
.parent:
    mov [rbx + T_PARENT], rax
    mov rcx, [cur_task]
    mov rax, [rcx + T_PGID]
    mov [rbx + T_PGID], rax
    mov rax, [rcx + T_SID]
    mov [rbx + T_SID], rax
    mov rax, [rcx + T_CTTY]
    mov [rbx + T_CTTY], rax
    lea rsi, [rcx + T_NAME]
    lea rdi, [rbx + T_NAME]
    mov ecx, 32 / 8
    rep movsq
    mov rcx, [cur_task]
    mov rax, [rcx + T_CMDLEN]
    mov [rbx + T_CMDLEN], rax
    lea rsi, [rcx + T_CMDLINE]
    lea rdi, [rbx + T_CMDLINE]
    mov ecx, 128 / 8
    rep movsq
    mov rcx, [cur_task]
    mov rcx, [rcx + T_LEADER]
    lea rsi, [rcx + T_EXE]
    lea rdi, [rbx + T_EXE]
    mov ecx, 256 / 8
    rep movsq
    mov rcx, [cur_task]         ; le riserve di mmap (le usa solo il capogruppo)
    mov rcx, [rcx + T_LEADER]
    lea rsi, [rcx + T_RSV]
    lea rdi, [rbx + T_RSV]
    mov ecx, (RSV_N * 16 + 8) / 8
    rep movsq
    mov rcx, [cur_task]
    lea rsi, [rcx + T_SIGACT]
    lea rdi, [rbx + T_SIGACT]
    mov ecx, 64 * 32 / 8
    rep movsq
.inherit:
    mov rcx, [cur_task]
    mov rax, [rcx + T_SIGMASK]  ; maschera ereditata, nessun segnale in coda
    mov [rbx + T_SIGMASK], rax
    fxsave [rbx + T_FX]         ; stato SSE dell'utente (il kernel non lo usa)
    mov rax, [rsp + 32]
    test qword [rsp], CLONE_SETTLS
    jnz .tls
    mov ecx, 0xC0000100
    rdmsr
    shl rdx, 32
    or rax, rdx
.tls:
    mov [rbx + T_FSBASE], rax
    mov ecx, 0xC0000101         ; GS_BASE: come il padre
    rdmsr
    shl rdx, 32
    or rax, rdx
    mov [rbx + T_GSBASE], rax

    ; --- stack del kernel del figlio: switch_to -> child_entry -> iretq ---
    mov rsi, [cur_kstack_top]   ; frame salvato da syscall_entry nel padre
    mov rdi, [rbx + T_KTOP]
    sub rdi, 8 * 20
    mov [rbx + T_RSP], rdi
    mov qword [rdi], 0x2        ; rflags per popfq (IF spento nel kernel)
    mov rax, [rsp + U_R15]
    mov [rdi + 8], rax
    mov rax, [rsp + U_R14]
    mov [rdi + 16], rax
    mov rax, [rsp + U_R13]
    mov [rdi + 24], rax
    mov rax, [rsp + U_R12]
    mov [rdi + 32], rax
    mov rax, [rsp + U_RBP]
    mov [rdi + 40], rax
    mov rax, [rsp + U_RBX]
    mov [rdi + 48], rax
    mov rax, child_entry
    mov [rdi + 56], rax
    mov rax, [rsi - 32]         ; rdi utente
    mov [rdi + 64], rax
    mov rax, [rsi - 40]         ; rsi
    mov [rdi + 72], rax
    mov rax, [rsi - 48]         ; rdx
    mov [rdi + 80], rax
    mov rax, [rsi - 56]         ; r10
    mov [rdi + 88], rax
    mov rax, [rsi - 64]         ; r8
    mov [rdi + 96], rax
    mov rax, [rsi - 72]         ; r9
    mov [rdi + 104], rax
    mov rax, [rsi - 16]         ; rip (rcx al momento della syscall)
    mov [rdi + 112], rax
    mov qword [rdi + 120], USER_CS
    mov rax, [rsi - 24]         ; rflags (r11)
    mov [rdi + 128], rax
    mov rax, [rsi - 8]          ; rsp utente, o lo stack chiesto da clone
    mov rcx, [rsp + 8]
    test rcx, rcx
    jz .stk
    mov rax, rcx
.stk:
    mov [rdi + 136], rax
    mov qword [rdi + 144], USER_DS

    ; --- CLONE_PARENT_SETTID / CLONE_CHILD_SETTID ---
    mov [rsp + 40], r12         ; pid come int in memoria
    test qword [rsp], CLONE_PARENT_SETTID
    jz .child_tid
    mov rdi, [rsp + 16]
    lea rsi, [rsp + 40]
    mov edx, 4
    call copy_to_user
.child_tid:
    test qword [rsp], CLONE_CHILD_SETTID
    jz .link
    mov r13, cr3
    mov rax, [rbx + T_CR3]      ; scrive nella memoria del figlio
    mov cr3, rax
    mov rdi, [rsp + 24]
    lea rsi, [rsp + 40]
    mov edx, 4
    call copy_to_user
    mov cr3, r13
.link:
    test qword [rsp], CLONE_CHILD_CLEARTID
    jz .noclear
    mov rax, [rsp + 24]
    mov [rbx + T_CTID], rax
.noclear:
    mov rdi, rbx
    cmp [rbx + T_LEADER], rbx
    je .proc_link
    call task_link_thread
    jmp .linked
.proc_link:
    call task_link
.linked:
    mov rax, r12                ; al padre: il pid (o il tid) del figlio
    jmp .out
.nomem_task:
    mov rdi, [rbx + T_KSTACK]
    call kfree
    mov rdi, rbx
    call kfree
.nomem:
    mov rax, -ENOMEM
.out:
    add rsp, 48
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
