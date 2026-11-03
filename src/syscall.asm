; =============================================================================
;  Frog OS - syscall.asm
;  Interfaccia delle chiamate di sistema compatibile con Linux x86-64:
;    numero in rax, argomenti in rdi rsi rdx r10 r8 r9, risultato in rax
;    (-errno in caso di errore), rcx e r11 distrutti, il resto conservato.
;
;  I gestori sono normali funzioni SysV: l'ingresso sposta r10 in rcx, cosi'
;  il quarto argomento arriva dove se lo aspetta una funzione.
;
;  Ogni accesso alla memoria utente passa da copy_from_user/copy_to_user:
;  se il puntatore non e' valido, la syscall restituisce -EFAULT invece di
;  mandare in panico il kernel (vedi uaccess_fixup in idt.asm).
; =============================================================================
bits 64

extern putc, puts, put_dec, put_hex, getc
extern pmm_alloc_zero, pmm_free, vmm_map, vmm_unmap
extern kstack_top, uaccess_fixup, ticks
extern proc_exit, proc_pid, proc_brk_start, proc_brk, proc_brk_mapped
extern proc_mmap_next, rand64

USER_TOP    equ 0x0000800000000000
MMAP_LIMIT  equ 0x00007FFF00000000      ; sotto la zona dello stack
BRK_MAX     equ 0x40000000              ; 1 GiB di heap per processo
PAGE_SIZE   equ 4096
PTE_W       equ 2
PTE_U       equ 4
NR_MAX      equ 335

EPERM       equ 1
ENOENT      equ 2
EBADF       equ 9
ENOMEM      equ 12
EFAULT      equ 14
ENODEV      equ 19
EINVAL      equ 22
ENOTTY      equ 25
ERANGE      equ 34
ENOSYS      equ 38

; ----------------------------------------------------------------------------
section .bss
syscall_table:  resq NR_MAX
user_rsp_tmp:   resq 1
cur_sysno:      resq 1
kbuf:           resb 512            ; appoggio per i dati copiati da/verso l'utente
tty_buf:        resb 256
tty_len:        resq 1
tty_pos:        resq 1
global strace_on
strace_on:      resb 1              ; i byte singoli in fondo: niente disallineamenti
tty_eof:        resb 1

section .rodata
align 8
; (numero, gestore) - riempie la tabella all'avvio. Tutto il resto: -ENOSYS.
sys_list:
    dq 0,   sys_read
    dq 1,   sys_write
    dq 3,   sys_close
    dq 5,   sys_fstat
    dq 9,   sys_mmap
    dq 10,  sys_zero                ; mprotect: per ora tutto e' RWX
    dq 11,  sys_munmap
    dq 12,  sys_brk
    dq 13,  sys_rt_sigaction
    dq 14,  sys_rt_sigprocmask
    dq 16,  sys_ioctl
    dq 20,  sys_writev
    dq 21,  sys_enoent              ; access
    dq 2,   sys_enoent              ; open: ancora nessun filesystem
    dq 24,  sys_zero                ; sched_yield
    dq 35,  sys_nanosleep
    dq 39,  sys_getpid
    dq 60,  sys_exit
    dq 63,  sys_uname
    dq 79,  sys_getcwd
    dq 89,  sys_enoent              ; readlink
    dq 96,  sys_gettimeofday
    dq 102, sys_zero                ; getuid
    dq 104, sys_zero                ; getgid
    dq 107, sys_zero                ; geteuid
    dq 108, sys_zero                ; getegid
    dq 110, sys_zero                ; getppid
    dq 158, sys_arch_prctl
    dq 186, sys_getpid              ; gettid
    dq 201, sys_time
    dq 218, sys_getpid              ; set_tid_address
    dq 228, sys_clock_gettime
    dq 231, sys_exit                ; exit_group
    dq 257, sys_enoent              ; openat
    dq 262, sys_newfstatat
    dq 267, sys_enoent              ; readlinkat
    dq 269, sys_enoent              ; faccessat
    dq 273, sys_zero                ; set_robust_list
    dq 302, sys_prlimit64
    dq 318, sys_getrandom
    dq -1

; nomi per strace
sys_names:
    dq 0, n_read, 1, n_write, 2, n_open, 3, n_close, 5, n_fstat, 9, n_mmap
    dq 10, n_mprotect, 11, n_munmap, 12, n_brk, 13, n_rt_sigaction
    dq 14, n_rt_sigprocmask, 16, n_ioctl, 20, n_writev, 21, n_access
    dq 24, n_sched_yield, 35, n_nanosleep, 39, n_getpid, 60, n_exit
    dq 63, n_uname, 79, n_getcwd, 89, n_readlink, 96, n_gettimeofday
    dq 102, n_getuid, 104, n_getgid, 107, n_geteuid, 108, n_getegid
    dq 110, n_getppid, 158, n_arch_prctl, 186, n_gettid, 201, n_time
    dq 218, n_set_tid_address, 228, n_clock_gettime, 231, n_exit_group
    dq 257, n_openat, 262, n_newfstatat, 267, n_readlinkat, 269, n_faccessat
    dq 273, n_set_robust_list, 302, n_prlimit64, 318, n_getrandom
    dq 334, n_rseq
    dq -1
n_read: db "read", 0
n_write: db "write", 0
n_open: db "open", 0
n_close: db "close", 0
n_fstat: db "fstat", 0
n_mmap: db "mmap", 0
n_mprotect: db "mprotect", 0
n_munmap: db "munmap", 0
n_brk: db "brk", 0
n_rt_sigaction: db "rt_sigaction", 0
n_rt_sigprocmask: db "rt_sigprocmask", 0
n_ioctl: db "ioctl", 0
n_writev: db "writev", 0
n_access: db "access", 0
n_sched_yield: db "sched_yield", 0
n_nanosleep: db "nanosleep", 0
n_getpid: db "getpid", 0
n_exit: db "exit", 0
n_uname: db "uname", 0
n_getcwd: db "getcwd", 0
n_readlink: db "readlink", 0
n_gettimeofday: db "gettimeofday", 0
n_getuid: db "getuid", 0
n_getgid: db "getgid", 0
n_geteuid: db "geteuid", 0
n_getegid: db "getegid", 0
n_getppid: db "getppid", 0
n_arch_prctl: db "arch_prctl", 0
n_gettid: db "gettid", 0
n_time: db "time", 0
n_set_tid_address: db "set_tid_address", 0
n_clock_gettime: db "clock_gettime", 0
n_exit_group: db "exit_group", 0
n_openat: db "openat", 0
n_newfstatat: db "newfstatat", 0
n_readlinkat: db "readlinkat", 0
n_faccessat: db "faccessat", 0
n_set_robust_list: db "set_robust_list", 0
n_prlimit64: db "prlimit64", 0
n_getrandom: db "getrandom", 0
n_rseq: db "rseq", 0

st_prefix:  db "[strace] ", 0
st_sys:     db "syscall_", 0
st_open:    db "(", 0
st_comma:   db ", ", 0
st_eq:      db ") = ", 0
st_noret:   db ") = ?", 10, 0
ctrl_c:     db "^C", 10, 0

; struct utsname: 6 campi da 65 byte. La release ha la forma di una versione
; Linux perche' glibc e altri programmi la leggono come tale.
uts_sys:    db "Frog", 0
uts_node:   db "frog", 0
uts_rel:    db "6.1.0-frog-0.4", 0
uts_ver:    db "#4 Frog OS 0.4", 0
uts_mach:   db "x86_64", 0
uts_dom:    db "(none)", 0
align 8
uts_fields: dq uts_sys, uts_node, uts_rel, uts_ver, uts_mach, uts_dom

; ============================================================================
section .text
global syscall_entry, syscall_init, tty_reset
global copy_from_user, copy_to_user

syscall_init:
    mov rdi, syscall_table
    mov rax, sys_enosys
    mov ecx, NR_MAX
    rep stosq
    mov rsi, sys_list
.fill:
    mov rax, [rsi]
    cmp rax, -1
    je .done
    mov rdx, [rsi + 8]
    mov [syscall_table + rax*8], rdx
    add rsi, 16
    jmp .fill
.done:
    ret

; ----------------------------------------------------------------------------
; Ingresso: la CPU ha messo il RIP utente in rcx, RFLAGS in r11, e azzerato
; IF grazie a FMASK. RSP e' ancora quello utente: si passa subito allo stack
; del kernel.
syscall_entry:
    mov [user_rsp_tmp], rsp
    mov rsp, kstack_top
    push qword [user_rsp_tmp]
    push rcx                    ; RIP di ritorno
    push r11                    ; RFLAGS
    push rdi
    push rsi
    push rdx
    push r10
    push r8
    push r9
    sti
    mov [cur_sysno], rax
    cmp byte [strace_on], 0
    je .call
    cmp rax, 60                 ; exit non ritorna: strace la stampa prima
    je .pre
    cmp rax, 231
    jne .call
.pre:
    push rax
    lea rdi, [rsp + 8]
    call strace_noret
    pop rax
    mov rdi, [rsp + 40]         ; argomenti ripristinati
    mov rsi, [rsp + 32]
    mov rdx, [rsp + 24]
    mov r10, [rsp + 16]
    mov r8, [rsp + 8]
    mov r9, [rsp]
.call:
    mov rcx, r10
    cmp rax, NR_MAX
    jae .nosys
    call [syscall_table + rax*8]
    jmp .done
.nosys:
    mov rax, -ENOSYS
.done:
    cmp byte [strace_on], 0
    je .ret
    push rax
    lea rdi, [rsp + 8]
    mov rsi, rax
    call strace_print
    pop rax
.ret:
    cli
    pop r9
    pop r8
    pop r10
    pop rdx
    pop rsi
    pop rdi
    pop r11
    pop rcx
    ; sysret con RIP non canonico causerebbe #GP nel ring 0 (bug noto delle
    ; CPU Intel): un RIP fuori dalla meta' bassa uccide il processo.
    push rax
    mov rax, USER_TOP - 1
    cmp rcx, rax
    pop rax
    ja .bad_rip
    pop rsp                     ; stack utente
    o64 sysret
.bad_rip:
    mov edi, 128 + 11
    jmp proc_exit

; ----------------------------------------------------------------------------
;  Accesso alla memoria utente
; ----------------------------------------------------------------------------
; user_range: rdi = indirizzo, rsi = lunghezza -> CF = 1 se fuori dalla meta' bassa
user_range:
    mov rax, rdi
    add rax, rsi
    jc .bad
    mov r11, USER_TOP
    cmp rax, r11
    ja .bad
    clc
    ret
.bad:
    stc
    ret

; copy_from_user: rdi = destinazione kernel, rsi = sorgente utente, rdx = byte
; rax = 0 oppure -EFAULT
copy_from_user:
    push rdi
    push rsi
    mov rdi, rsi
    mov rsi, rdx
    call user_range
    pop rsi
    pop rdi
    jc .fault
    mov rcx, rdx
    mov qword [uaccess_fixup], .fault
    rep movsb
    mov qword [uaccess_fixup], 0
    xor eax, eax
    ret
.fault:
    mov rax, -EFAULT
    ret

; copy_to_user: rdi = destinazione utente, rsi = sorgente kernel, rdx = byte
copy_to_user:
    push rsi
    mov rsi, rdx
    call user_range
    pop rsi
    jc .fault
    mov rcx, rdx
    mov qword [uaccess_fixup], .fault
    rep movsb
    mov qword [uaccess_fixup], 0
    xor eax, eax
    ret
.fault:
    mov rax, -EFAULT
    ret

; clear_kbuf: azzera i primi ecx byte di kbuf
clear_kbuf:
    push rdi
    mov rdi, kbuf
    xor eax, eax
    rep stosb
    pop rdi
    ret

; ============================================================================
;  Gestori
; ============================================================================
sys_enosys:
    mov rax, -ENOSYS
    ret
sys_enoent:
    mov rax, -ENOENT
    ret
sys_zero:
    xor eax, eax
    ret
sys_getpid:
    mov rax, [proc_pid]
    ret
sys_exit:
    jmp proc_exit               ; edi = codice

sys_close:
    cmp rdi, 2
    ja ebadf
    xor eax, eax
    ret
ebadf:
    mov rax, -EBADF
    ret

; ----------------------------------------------------------------------------
; write(fd, buf, count): solo stdout e stderr, sulla console
sys_write:
    cmp rdi, 1
    jb ebadf
    cmp rdi, 2
    ja ebadf
    push rbx
    push r12
    push r13
    mov r12, rsi                ; puntatore utente
    mov r13, rdx                ; byte rimasti
    xor ebx, ebx                ; byte scritti
.chunk:
    test r13, r13
    jz .done
    mov rdx, r13
    cmp rdx, 512
    jbe .n
    mov edx, 512
.n:
    push rdx
    mov rdi, kbuf
    mov rsi, r12
    call copy_from_user
    pop rcx
    test rax, rax
    jnz .fault
    add r12, rcx
    sub r13, rcx
    mov rsi, kbuf
.out:
    movzx edi, byte [rsi]
    push rsi
    push rcx
    call putc
    pop rcx
    pop rsi
    inc rsi
    inc rbx
    dec rcx
    jnz .out
    jmp .chunk
.fault:
    test rbx, rbx
    jnz .done
    mov rbx, rax                ; niente scritto: -EFAULT
.done:
    mov rax, rbx
    pop r13
    pop r12
    pop rbx
    ret

; writev(fd, iov, iovcnt)
sys_writev:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    xor ebx, ebx
.vec:
    test r14, r14
    jz .done
    sub rsp, 16
    mov rdi, rsp
    mov rsi, r13
    mov edx, 16
    call copy_from_user
    pop rsi                     ; iov_base
    pop rdx                     ; iov_len
    test rax, rax
    jnz .err
    mov rdi, r12
    call sys_write
    test rax, rax
    js .err
    add rbx, rax
    add r13, 16
    dec r14
    jmp .vec
.err:
    test rbx, rbx
    jnz .done
    mov rbx, rax
.done:
    mov rax, rbx
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ----------------------------------------------------------------------------
; read(fd, buf, count): stdin = terminale in modo canonico, come Linux:
; eco dei caratteri, backspace, la riga arriva al programma con l'invio.
; Ctrl-D su riga vuota = fine file, Ctrl-C = termina il processo.
tty_reset:
    mov qword [tty_len], 0
    mov qword [tty_pos], 0
    mov byte [tty_eof], 0
    ret

sys_read:
    test rdi, rdi
    jnz ebadf
    test rdx, rdx
    jz .zero
    push r12
    push r13
    mov r12, rsi
    mov r13, rdx
    mov rdi, rsi                ; buffer fuori dalla meta' utente: subito
    mov rsi, rdx                ; -EFAULT, senza aspettare la tastiera
    call user_range
    mov rax, -EFAULT
    jc .out
    mov rax, [tty_pos]
    cmp rax, [tty_len]
    jb .have
    call tty_fill
    cmp byte [tty_eof], 0
    je .have
    mov byte [tty_eof], 0
    xor eax, eax
    jmp .out
.have:
    mov rdx, [tty_len]
    sub rdx, [tty_pos]
    cmp rdx, r13
    jbe .n
    mov rdx, r13
.n:
    push rdx
    mov rdi, r12
    mov rsi, tty_buf
    add rsi, [tty_pos]
    call copy_to_user
    pop rdx
    test rax, rax
    jnz .out
    add [tty_pos], rdx
    mov rax, rdx
.out:
    pop r13
    pop r12
    ret
.zero:
    xor eax, eax
    ret

tty_fill:
    push rbx
    xor ebx, ebx
    mov qword [tty_pos], 0
.key:
    call getc
    cmp al, 10
    je .enter
    cmp al, 8
    je .bs
    cmp al, 4                   ; Ctrl-D
    je .eof
    cmp al, 3                   ; Ctrl-C
    je .intr
    cmp al, 32
    jb .key
    cmp al, 126
    ja .key
    cmp ebx, 254
    jae .key
    mov [tty_buf + rbx], al
    inc ebx
    movzx edi, al
    call putc
    jmp .key
.bs:
    test ebx, ebx
    jz .key
    dec ebx
    mov edi, 8
    call putc
    mov edi, ' '
    call putc
    mov edi, 8
    call putc
    jmp .key
.enter:
    mov byte [tty_buf + rbx], 10
    inc ebx
    mov edi, 10
    call putc
    jmp .done
.eof:
    test ebx, ebx
    jnz .done                   ; riga non vuota: consegnala cosi' com'e'
    mov byte [tty_eof], 1
.done:
    mov [tty_len], rbx
    pop rbx
    ret
.intr:
    mov rsi, ctrl_c
    call puts
    mov edi, 128 + 2            ; SIGINT
    jmp proc_exit

; ----------------------------------------------------------------------------
; brk(addr): heap del processo subito dopo l'ultimo segmento caricato.
; Le pagine nuove sono azzerate; quando il brk scende vengono restituite
; (glibc conta sul fatto che la memoria nuova dal brk sia a zero).
sys_brk:
    mov rax, [proc_brk]
    test rdi, rdi
    jz .ret
    cmp rdi, [proc_brk_start]
    jb .ret
    mov rcx, [proc_brk_start]
    add rcx, BRK_MAX
    cmp rdi, rcx
    ja .ret
    push r12
    push r13
    mov r13, rdi
    lea r12, [rdi + PAGE_SIZE - 1]
    and r12, -PAGE_SIZE         ; nuova fine mappata
.grow:
    cmp [proc_brk_mapped], r12
    jae .shrink
    call pmm_alloc_zero
    test rax, rax
    jz .fail
    mov rsi, rax
    mov rdi, [proc_brk_mapped]
    mov edx, PTE_W | PTE_U
    push rsi
    call vmm_map
    pop rdi
    test rax, rax
    jnz .fail_free
    add qword [proc_brk_mapped], PAGE_SIZE
    jmp .grow
.shrink:
    cmp [proc_brk_mapped], r12
    jbe .set
    sub qword [proc_brk_mapped], PAGE_SIZE
    mov rdi, [proc_brk_mapped]
    call vmm_unmap
    test rax, rax
    jz .shrink
    mov rdi, rax
    call pmm_free
    jmp .shrink
.set:
    mov [proc_brk], r13
    mov rax, r13
    pop r13
    pop r12
.ret:
    ret
.fail_free:
    call pmm_free
.fail:
    mov rax, [proc_brk]         ; Linux: in caso di errore torna il brk attuale
    pop r13
    pop r12
    ret

; ----------------------------------------------------------------------------
; mmap(addr, len, prot, flags, fd, off): per ora solo memoria anonima
MAP_FIXED     equ 0x10
MAP_ANONYMOUS equ 0x20

sys_mmap:
    test ecx, MAP_ANONYMOUS
    jz .nodev
    test rsi, rsi
    jz .inval
    push rbx
    push r12
    push r13
    lea r13, [rsi + PAGE_SIZE - 1]
    and r13, -PAGE_SIZE         ; lunghezza in pagine intere
    jz .nomem_pop
    mov rax, MMAP_LIMIT
    cmp r13, rax                ; evita l'overflow di indirizzo + lunghezza
    ja .nomem_pop
    test ecx, MAP_FIXED
    jz .pick
    test rdi, PAGE_SIZE - 1
    jnz .inval_pop
    mov rbx, rdi
    mov rsi, r13
    call user_range
    jc .inval_pop
    mov rdi, rbx                ; MAP_FIXED sostituisce cio' che c'era
    mov rsi, r13
    call sys_munmap
    jmp .map
.pick:
    mov rbx, [proc_mmap_next]
    lea rax, [rbx + r13]
    mov rdx, MMAP_LIMIT
    cmp rax, rdx
    ja .nomem_pop
    mov [proc_mmap_next], rax
.map:
    xor r12d, r12d              ; byte mappati
.page:
    cmp r12, r13
    jae .ok
    call pmm_alloc_zero
    test rax, rax
    jz .undo
    mov rsi, rax
    lea rdi, [rbx + r12]
    mov edx, PTE_W | PTE_U
    push rsi
    call vmm_map
    pop rdi
    test rax, rax
    jnz .undo_free
    add r12, PAGE_SIZE
    jmp .page
.ok:
    mov rax, rbx
    jmp .out
.undo_free:
    call pmm_free
.undo:
    mov rdi, rbx
    mov rsi, r12
    call sys_munmap
.nomem_pop:
    mov rax, -ENOMEM
    jmp .out
.inval_pop:
    mov rax, -EINVAL
.out:
    pop r13
    pop r12
    pop rbx
    ret
.nodev:
    mov rax, -ENODEV
    ret
.inval:
    mov rax, -EINVAL
    ret

; munmap(addr, len)
sys_munmap:
    test rdi, PAGE_SIZE - 1
    jnz .inval
    push rbx
    push r12
    mov rbx, rdi
    lea r12, [rsi + PAGE_SIZE - 1]
    and r12, -PAGE_SIZE
    mov rsi, r12
    call user_range
    jc .inval_pop
    add r12, rbx                ; fine
.page:
    cmp rbx, r12
    jae .ok
    mov rdi, rbx
    call vmm_unmap
    test rax, rax
    jz .next
    mov rdi, rax
    call pmm_free
.next:
    add rbx, PAGE_SIZE
    jmp .page
.ok:
    xor eax, eax
    pop r12
    pop rbx
    ret
.inval_pop:
    pop r12
    pop rbx
.inval:
    mov rax, -EINVAL
    ret

; ----------------------------------------------------------------------------
; arch_prctl(code, addr): glibc lo usa per il registro FS (thread-local storage)
sys_arch_prctl:
    mov rax, USER_TOP
    cmp rdi, 0x1001             ; ARCH_SET_GS
    je .set_gs
    cmp rdi, 0x1002             ; ARCH_SET_FS
    je .set_fs
    cmp rdi, 0x1003             ; ARCH_GET_FS
    je .get_fs
    cmp rdi, 0x1004             ; ARCH_GET_GS
    je .get_gs
    mov rax, -EINVAL
    ret
.set_fs:
    mov ecx, 0xC0000100
    jmp .set
.set_gs:
    mov ecx, 0xC0000101
.set:
    cmp rsi, rax
    jae .perm
    mov eax, esi
    mov rdx, rsi
    shr rdx, 32
    wrmsr
    xor eax, eax
    ret
.perm:
    mov rax, -EPERM
    ret
.get_fs:
    mov ecx, 0xC0000100
    jmp .get
.get_gs:
    mov ecx, 0xC0000101
.get:
    push rsi
    rdmsr
    shl rdx, 32
    or rax, rdx
    mov [kbuf], rax
    pop rdi
    mov rsi, kbuf
    mov edx, 8
    jmp copy_to_user

; ----------------------------------------------------------------------------
sys_uname:
    push rbx
    push rdi
    mov ecx, 6 * 65
    call clear_kbuf
    xor ebx, ebx
.field:
    mov rsi, [uts_fields + rbx*8]
    imul rdi, rbx, 65
    add rdi, kbuf
.cp:
    lodsb
    stosb
    test al, al
    jnz .cp
    inc ebx
    cmp ebx, 6
    jne .field
    pop rdi
    mov rsi, kbuf
    mov edx, 6 * 65
    pop rbx
    jmp copy_to_user

; ----------------------------------------------------------------------------
; fstat(fd, buf): 0, 1 e 2 sono un terminale (dispositivo a caratteri)
sys_fstat:
    cmp rdi, 2
    ja ebadf
    push rsi
    mov ecx, 144
    call clear_kbuf
    mov qword [kbuf + 8], 1             ; st_ino
    mov qword [kbuf + 16], 1            ; st_nlink
    mov dword [kbuf + 24], 0o20620      ; st_mode: S_IFCHR | rw--w----
    mov qword [kbuf + 40], 0x8800       ; st_rdev: 136:0, come /dev/pts/0
    mov qword [kbuf + 56], 1024         ; st_blksize
    pop rdi
    mov rsi, kbuf
    mov edx, 144
    jmp copy_to_user

; newfstatat(dirfd, path, buf, flags): solo la forma fstat (AT_EMPTY_PATH)
sys_newfstatat:
    test ecx, 0x1000
    jz .noent
    mov rsi, rdx
    jmp sys_fstat
.noent:
    mov rax, -ENOENT
    ret

; ioctl(fd, req, arg)
sys_ioctl:
    cmp rdi, 2
    ja ebadf
    cmp esi, 0x5401             ; TCGETS
    je .tcgets
    cmp esi, 0x5413             ; TIOCGWINSZ
    je .winsz
    cmp esi, 0x5402             ; TCSETS, TCSETSW, TCSETSF: accettati
    jb .notty
    cmp esi, 0x5404
    ja .notty
    xor eax, eax
    ret
.notty:
    mov rax, -ENOTTY
    ret
.tcgets:
    push rdx
    mov ecx, 36
    call clear_kbuf
    mov dword [kbuf + 0], 0x500         ; c_iflag: ICRNL | IXON
    mov dword [kbuf + 4], 0x5           ; c_oflag: OPOST | ONLCR
    mov dword [kbuf + 8], 0xBF          ; c_cflag: B38400 | CS8 | CREAD
    mov dword [kbuf + 12], 0x8A3B       ; c_lflag: ISIG ICANON ECHO ECHOE ECHOK ECHOCTL ECHOKE IEXTEN
    mov byte [kbuf + 17 + 0], 3         ; VINTR  = ^C
    mov byte [kbuf + 17 + 2], 127       ; VERASE
    mov byte [kbuf + 17 + 4], 4         ; VEOF   = ^D
    mov byte [kbuf + 17 + 6], 1         ; VMIN
    pop rdi
    mov rsi, kbuf
    mov edx, 36
    jmp copy_to_user
.winsz:
    mov dword [kbuf], (80 << 16) | 25   ; ws_row = 25, ws_col = 80
    mov dword [kbuf + 4], 0
    mov rdi, rdx
    mov rsi, kbuf
    mov edx, 8
    jmp copy_to_user

; ----------------------------------------------------------------------------
; rt_sigaction / rt_sigprocmask: nessun segnale ancora; si accettano e si
; restituisce uno stato "vuoto" se il programma chiede quello vecchio.
sys_rt_sigaction:
    mov rdi, rdx                ; oldact
    mov edx, 32
    jmp put_zeros
sys_rt_sigprocmask:
    mov rdi, rdx                ; oldset
    mov edx, 8
put_zeros:
    test rdi, rdi
    jz .ok
    push rdi
    push rdx
    mov ecx, edx
    call clear_kbuf
    pop rdx
    pop rdi
    mov rsi, kbuf
    jmp copy_to_user
.ok:
    xor eax, eax
    ret

; prlimit64(pid, resource, new, old)
sys_prlimit64:
    test rcx, rcx
    jz .ok
    mov rax, -1                         ; RLIM_INFINITY
    mov [kbuf], rax
    mov [kbuf + 8], rax
    cmp esi, 3                          ; RLIMIT_STACK: 8 MiB
    jne .nofile
    mov qword [kbuf], 8 << 20
.nofile:
    cmp esi, 7                          ; RLIMIT_NOFILE
    jne .copy
    mov qword [kbuf], 1024
    mov qword [kbuf + 8], 4096
.copy:
    mov rdi, rcx
    mov rsi, kbuf
    mov edx, 16
    jmp copy_to_user
.ok:
    xor eax, eax
    ret

; getcwd(buf, size)
sys_getcwd:
    cmp rsi, 2
    jb .range
    mov word [kbuf], '/'
    mov rsi, kbuf
    mov edx, 2
    call copy_to_user
    test rax, rax
    jnz .out
    mov eax, 2
.out:
    ret
.range:
    mov rax, -ERANGE
    ret

; getrandom(buf, len, flags)
sys_getrandom:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    xor ebx, ebx
.chunk:
    cmp rbx, r13
    jae .done
    call rand64
    mov [kbuf], rax
    mov rdx, r13
    sub rdx, rbx
    cmp rdx, 8
    jbe .n
    mov edx, 8
.n:
    lea rdi, [r12 + rbx]
    mov rsi, kbuf
    push rdx
    call copy_to_user
    pop rdx
    test rax, rax
    jnz .out
    add rbx, rdx
    jmp .chunk
.done:
    mov rax, r13
.out:
    pop r13
    pop r12
    pop rbx
    ret

; ----------------------------------------------------------------------------
;  Tempo: dal timer a 100 Hz (orologio "realtime" = tempo dall'avvio, finche'
;  non leggeremo l'RTC)
; ----------------------------------------------------------------------------
; split_ticks -> rax = secondi, rdx = centesimi
split_ticks:
    mov rax, [ticks]
    xor edx, edx
    mov ecx, 100
    div rcx
    ret

sys_clock_gettime:
    push rsi
    call split_ticks
    mov [kbuf], rax
    imul rdx, rdx, 10000000
    mov [kbuf + 8], rdx
    pop rdi
    mov rsi, kbuf
    mov edx, 16
    jmp copy_to_user

sys_gettimeofday:
    test rdi, rdi
    jz .ok
    push rdi
    call split_ticks
    mov [kbuf], rax
    imul rdx, rdx, 10000
    mov [kbuf + 8], rdx
    pop rdi
    mov rsi, kbuf
    mov edx, 16
    jmp copy_to_user
.ok:
    xor eax, eax
    ret

sys_time:
    push rdi
    call split_ticks
    pop rdi
    test rdi, rdi
    jz .out
    push rax
    mov [kbuf], rax
    mov rsi, kbuf
    mov edx, 8
    call copy_to_user
    mov rdx, rax
    pop rax
    test rdx, rdx
    jz .out
    mov rax, rdx
.out:
    ret

; nanosleep(req, rem)
sys_nanosleep:
    mov rsi, rdi
    mov rdi, kbuf
    mov edx, 16
    call copy_from_user
    test rax, rax
    jnz .out
    mov rax, [kbuf]             ; secondi
    imul rax, rax, 100
    mov rcx, rax
    mov rax, [kbuf + 8]         ; nanosecondi -> tick (per eccesso)
    add rax, 9999999
    xor edx, edx
    mov r8d, 10000000
    div r8
    add rax, rcx
    add rax, [ticks]
.wait:
    cmp [ticks], rax
    jae .done
    hlt
    jmp .wait
.done:
    xor eax, eax
.out:
    ret

; ============================================================================
;  strace
; ============================================================================
; strace_head: stampa "[strace] nome(a1, a2, a3" - rdi = frame salvato
strace_head:
    push rbx
    push r12
    mov r12, rdi
    mov rsi, st_prefix
    call puts
    mov rax, [cur_sysno]
    mov rbx, sys_names
.find:
    mov rcx, [rbx]
    cmp rcx, -1
    je .unknown
    cmp rcx, rax
    je .found
    add rbx, 16
    jmp .find
.found:
    mov rsi, [rbx + 8]
    call puts
    jmp .args
.unknown:
    mov rsi, st_sys
    call puts
    mov rdi, [cur_sysno]
    call put_dec
.args:
    mov rsi, st_open
    call puts
    mov rdi, [r12 + 40]
    call put_num
    mov rsi, st_comma
    call puts
    mov rdi, [r12 + 32]
    call put_num
    mov rsi, st_comma
    call puts
    mov rdi, [r12 + 24]
    call put_num
    pop r12
    pop rbx
    ret

strace_noret:
    call strace_head
    mov rsi, st_noret
    jmp puts

; strace_print: rdi = frame, rsi = risultato
strace_print:
    push rbx
    mov rbx, rsi
    call strace_head
    mov rsi, st_eq
    call puts
    mov rdi, rbx
    call put_num
    mov edi, 10
    call putc
    pop rbx
    ret

; put_num: piccoli in decimale, negativi come -errno, grandi in esadecimale
put_num:
    cmp rdi, -4095
    jae .neg
    cmp rdi, 0xFFFF
    jbe put_dec
    jmp put_hex_short
.neg:
    push rdi
    mov edi, '-'
    call putc
    pop rdi
    neg rdi
    jmp put_dec

; put_hex_short: esadecimale senza zeri iniziali
put_hex_short:
    push rbx
    mov rbx, rdi
    mov edi, '0'
    call putc
    mov edi, 'x'
    call putc
    mov ecx, 60
.skip:
    mov rax, rbx
    shr rax, cl
    test al, 0xF
    jnz .digits
    sub ecx, 4
    jnz .skip
.digits:
    mov rax, rbx
    shr rax, cl
    and eax, 0xF
    add eax, '0'
    cmp eax, '9'
    jbe .p
    add eax, 7
.p:
    mov edi, eax
    push rcx
    call putc
    pop rcx
    sub ecx, 4
    jns .digits
    pop rbx
    ret
