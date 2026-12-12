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
%include "smap.inc"
%include "vfs.inc"
%include "task.inc"

extern putc, puts, put_dec, put_hex, getc
extern sys_inotify_init, sys_inotify_init1, sys_inotify_add_watch, sys_inotify_rm_watch
extern fs_gc, fs_put, pc_anon
extern pmm_alloc_zero, pmm_free, vmm_map, vmm_unmap
extern cur_kstack_top, uaccess_fixup, ticks, cur_task, timer_chan, tty_fg_pgrp, mticks
extern do_exit, getc, kbd_avail, sleep_on, wakeup, signal_pending, signal_deliver, isr_return
extern sys_alarm, sys_setitimer, sys_getitimer, sys_memfd_create, shm_frame, shm_convert, pmm_share, pc_mmap, alsa_frame
extern sys_epoll_create, sys_epoll_create1, sys_epoll_ctl, sys_epoll_wait, sys_epoll_pwait, sys_eventfd, sys_eventfd2
extern ux_socketpair, sys_mknod, sys_mknodat, kbd_set_layout, sys_fallocate
extern sys_exit_thread, sys_futex, sys_set_tid_address, sys_gettid, sys_sched_yield
extern sys_sched_getaffinity
PTE_LAZY    equ 1 << 10         ; pagina di mmap non ancora toccata (vedi lazy_fault)
PTE_SHARED  equ 1 << 11         ; pagina di memoria condivisa: mai copy-on-write
MAP_SHARED  equ 1
extern sys_socket, sys_connect, sys_accept, sys_accept4, sys_sendto, sys_recvfrom
extern sys_sendmmsg, sys_recvmmsg
extern sys_sendmsg, sys_recvmsg, sys_shutdown, sys_bind, sys_listen, sys_getsockname
extern sys_getpeername, sys_setsockopt, sys_getsockopt, sys_select, sys_pselect6
extern sys_sync, sys_mount, sys_umount2, sys_statfs, sys_fstatfs, ext2_shutdown
extern inode_data, inode_data_done, inode_pread
extern sys_rt_sigprocmask, sys_rt_sigreturn, sys_rt_sigsuspend, sys_pause, sys_rt_sigtimedwait
extern pmm_usable_frames, pmm_free_frames, task_list, nx_mask, vmm_pte, pmm_refs
extern epoch_now, boot_epoch
extern proc_exit, proc_pid, proc_brk_start, proc_brk, proc_brk_mapped
extern proc_mmap_next, rand64
extern vfs_read, vfs_write, vfs_ioctl, vfs_mmap_file
extern sys_open, sys_openat, sys_creat, sys_close, sys_lseek, sys_pread64, sys_pwrite64
extern sys_statx
extern sys_chown, sys_lchown, sys_fchown, sys_fchownat
extern sys_getuid, sys_geteuid, sys_getgid, sys_getegid, sys_setuid, sys_setgid
extern sys_setreuid, sys_setregid, sys_setresuid, sys_setresgid
extern sys_getresuid, sys_getresgid, sys_setfsuid, sys_setfsgid
extern sys_readv, sys_getdents64, sys_stat, sys_fstat, sys_lstat, sys_newfstatat
extern sys_access, sys_faccessat, sys_readlink, sys_readlinkat
extern sys_mkdir, sys_mkdirat, sys_rmdir, sys_unlink, sys_unlinkat
extern sys_rename, sys_renameat, sys_renameat2, sys_link, sys_linkat
extern sys_symlink, sys_symlinkat, sys_chdir, sys_fchdir, sys_getcwd
extern sys_dup, sys_dup2, sys_dup3, sys_fcntl, sys_truncate, sys_ftruncate
extern sys_chmod, sys_fchmod, sys_fchmodat, sys_umask, sys_utimensat
extern sys_wait4, sys_waitid, sys_clone, sys_fork, sys_vfork, sys_kill, sys_tgkill, sys_tkill
extern sys_getppid, sys_getpgid, sys_setpgid, sys_getpgrp, sys_setsid, sys_getsid
extern sys_rt_sigaction, sys_execve, sys_pipe, sys_pipe2, sys_poll, sys_ppoll

USER_TOP    equ 0x0000800000000000
MMAP_LIMIT  equ 0x00007FFF00000000      ; sotto la zona dello stack
BRK_MAX     equ 0x40000000              ; 1 GiB di heap per processo
PAGE_SIZE   equ 4096
PTE_W       equ 2
PTE_U       equ 4
NR_MAX      equ 440
USER_DS_SEL equ 0x18 | 3
USER_CS_SEL equ 0x20 | 3

%macro IFERR_SYS 1
    cmp rax, -4095
    jae %1
%endmacro
EINTR       equ 4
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
tty_buf:        resb 4096
section .scratch nobits alloc noexec write align=16
cur_sysno:      resq 1
kbuf:           resb 512            ; appoggio per i dati copiati da/verso l'utente
mmap_flags:     resq 1
mmap_prot:      resq 1
mm_pte:         resq 1              ; PTE dell'ultima pagina toccata: la
mm_val:         resq 1              ; successiva, nella stessa tabella, e' 8
mu_pte:         resq 1              ; byte piu' in la' (il kernel non viene
rf_pte:         resq 1              ; interrotto e questi cicli non dormono)
ap_pte:         resq 1
section .bss
tty_len:        resq 1
tty_pos:        resq 1
global strace_on, tty_lflag, sys_counts, sys_errs, se_ring, se_head
tty_lflag:      resd 1
sys_counts:     resq NR_MAX         ; /proc/syscalls: chiamate per numero
se_ring:        resq 256 * 8        ; /proc/syserr: le ultime 256 fallite (pid, nr, errore, 5 argomenti)
se_head:        resq 1
sys_errs:       resq NR_MAX         ; ...e quante fallite
strace_on:      resb 1              ; i byte singoli in fondo: niente disallineamenti
tty_eof:        resb 1

section .rodata
align 8
; (numero, gestore) - riempie la tabella all'avvio. Tutto il resto: -ENOSYS.
sys_list:
    dq 113, sys_setreuid
    dq 114, sys_setregid
    dq 117, sys_setresuid
    dq 118, sys_getresuid
    dq 119, sys_setresgid
    dq 120, sys_getresgid
    dq 122, sys_setfsuid
    dq 123, sys_setfsgid
    dq 332, sys_statx
    dq 188, sys_enotsup         ; setxattr, lsetxattr, fsetxattr
    dq 189, sys_enotsup
    dq 190, sys_enotsup
    dq 191, sys_enodata         ; getxattr, lgetxattr, fgetxattr: nessun attributo
    dq 192, sys_enodata
    dq 193, sys_enodata
    dq 194, sys_zero            ; listxattr...: lista vuota
    dq 195, sys_zero
    dq 196, sys_zero
    dq 41, sys_socket
    dq 42, sys_connect
    dq 43, sys_accept
    dq 44, sys_sendto
    dq 45, sys_recvfrom
    dq 46, sys_sendmsg
    dq 47, sys_recvmsg
    dq 307, sys_sendmmsg
    dq 299, sys_recvmmsg
    dq 48, sys_shutdown
    dq 49, sys_bind
    dq 50, sys_listen
    dq 51, sys_getsockname
    dq 52, sys_getpeername
    dq 53, ux_socketpair
    dq 54, sys_setsockopt
    dq 133, sys_mknod
    dq 285, sys_fallocate
    dq 259, sys_mknodat
    dq 55, sys_getsockopt
    dq 288, sys_accept4
    dq 23, sys_select
    dq 270, sys_pselect6
    dq 73, sys_zero             ; flock: un solo utente, niente contese
    dq 165, sys_mount
    dq 166, sys_umount2
    dq 137, sys_statfs
    dq 138, sys_fstatfs
    dq 128, sys_rt_sigtimedwait
    dq 7, sys_poll
    dq 22, sys_pipe
    dq 34, sys_pause
    dq 37, sys_alarm
    dq 25, sys_mremap
    dq 213, sys_epoll_create
    dq 291, sys_epoll_create1
    dq 233, sys_epoll_ctl
    dq 232, sys_epoll_wait
    dq 281, sys_epoll_pwait
    dq 284, sys_eventfd
    dq 290, sys_eventfd2
    dq 253, sys_inotify_init
    dq 294, sys_inotify_init1
    dq 254, sys_inotify_add_watch
    dq 255, sys_inotify_rm_watch
    dq 27, sys_mincore
    dq 157, sys_prctl
    dq 229, sys_clock_getres
    dq 319, sys_memfd_create
    dq 36, sys_getitimer
    dq 38, sys_setitimer
    dq 56, sys_clone
    dq 57, sys_fork
    dq 58, sys_vfork
    dq 59, sys_execve
    dq 61, sys_wait4
    dq 247, sys_waitid
    dq 62, sys_kill
    dq 98, sys_getrusage
    dq 99, sys_sysinfo
    dq 100, sys_times
    dq 105, sys_setuid
    dq 106, sys_setgid
    dq 109, sys_setpgid
    dq 111, sys_getpgrp
    dq 112, sys_setsid
    dq 115, sys_zero
    dq 116, sys_zero
    dq 121, sys_getpgid
    dq 124, sys_getsid
    dq 130, sys_rt_sigsuspend
    dq 131, sys_zero
    dq 140, sys_zero
    dq 141, sys_zero
    dq 162, sys_sync
    dq 306, sys_sync
    dq 169, sys_reboot
    dq 170, sys_zero
    dq 200, sys_tkill
    dq 221, sys_zero
    dq 234, sys_tgkill
    dq 271, sys_ppoll
    dq 293, sys_pipe2
    dq 0, vfs_read
    dq 1, vfs_write
    dq 2, sys_open
    dq 3, sys_close
    dq 4, sys_stat
    dq 5, sys_fstat
    dq 6, sys_lstat
    dq 8, sys_lseek
    dq 9, sys_mmap
    dq 10, sys_mprotect
    dq 11, sys_munmap
    dq 12, sys_brk
    dq 13, sys_rt_sigaction
    dq 14, sys_rt_sigprocmask
    dq 15, sys_rt_sigreturn
    dq 16, vfs_ioctl
    dq 17, sys_pread64
    dq 18, sys_pwrite64
    dq 19, sys_readv
    dq 20, sys_writev
    dq 21, sys_access
    dq 24, sys_sched_yield
    dq 32, sys_dup
    dq 33, sys_dup2
    dq 35, sys_nanosleep
    dq 230, sys_clock_nanosleep
    dq 39, sys_getpid
    dq 60, sys_exit_thread
    dq 202, sys_futex
    dq 204, sys_sched_getaffinity
    dq 28, sys_madvise
    dq 63, sys_uname
    dq 72, sys_fcntl
    dq 74, sys_sync
    dq 75, sys_sync
    dq 76, sys_truncate
    dq 77, sys_ftruncate
    dq 79, sys_getcwd
    dq 80, sys_chdir
    dq 81, sys_fchdir
    dq 82, sys_rename
    dq 83, sys_mkdir
    dq 84, sys_rmdir
    dq 85, sys_creat
    dq 86, sys_link
    dq 87, sys_unlink
    dq 88, sys_symlink
    dq 89, sys_readlink
    dq 90, sys_chmod
    dq 91, sys_fchmod
    dq 92, sys_chown
    dq 93, sys_fchown
    dq 94, sys_lchown
    dq 95, sys_umask
    dq 96, sys_gettimeofday
    dq 102, sys_getuid
    dq 104, sys_getgid
    dq 107, sys_geteuid
    dq 108, sys_getegid
    dq 110, sys_getppid
    dq 158, sys_arch_prctl
    dq 186, sys_gettid
    dq 201, sys_time
    dq 217, sys_getdents64
    dq 218, sys_set_tid_address
    dq 228, sys_clock_gettime
    dq 231, sys_exit
    dq 257, sys_openat
    dq 258, sys_mkdirat
    dq 260, sys_fchownat
    dq 262, sys_newfstatat
    dq 263, sys_unlinkat
    dq 264, sys_renameat
    dq 265, sys_linkat
    dq 266, sys_symlinkat
    dq 267, sys_readlinkat
    dq 268, sys_fchmodat
    dq 269, sys_faccessat
    dq 273, sys_zero
    dq 280, sys_utimensat
    dq 292, sys_dup3
    dq 302, sys_prlimit64
    dq 316, sys_renameat2
    dq 318, sys_getrandom
    dq 439, sys_faccessat
    dq -1

; nomi per strace
sys_names:
    dq 165, n_mount
    dq 166, n_umount2
    dq 137, n_statfs
    dq 138, n_fstatfs
    dq 128, n_rt_sigtimedwait
    dq 7, n_poll
    dq 15, n_rt_sigreturn
    dq 22, n_pipe
    dq 34, n_pause
    dq 37, n_alarm
    dq 56, n_clone
    dq 57, n_fork
    dq 58, n_vfork
    dq 59, n_execve
    dq 61, n_wait4
    dq 247, n_waitid
    dq 62, n_kill
    dq 98, n_getrusage
    dq 99, n_sysinfo
    dq 100, n_times
    dq 105, n_setuid
    dq 106, n_setgid
    dq 109, n_setpgid
    dq 111, n_getpgrp
    dq 112, n_setsid
    dq 115, n_getgroups
    dq 116, n_setgroups
    dq 121, n_getpgid
    dq 124, n_getsid
    dq 130, n_rt_sigsuspend
    dq 131, n_sigaltstack
    dq 140, n_getpriority
    dq 141, n_setpriority
    dq 162, n_sync
    dq 169, n_reboot
    dq 170, n_sethostname
    dq 200, n_tkill
    dq 221, n_fadvise64
    dq 234, n_tgkill
    dq 271, n_ppoll
    dq 293, n_pipe2
    dq 0, n_read
    dq 1, n_write
    dq 253, n_inotify_init
    dq 294, n_inotify_init1
    dq 254, n_inotify_add_watch
    dq 255, n_inotify_rm_watch
    dq 2, n_open
    dq 3, n_close
    dq 4, n_stat
    dq 5, n_fstat
    dq 6, n_lstat
    dq 8, n_lseek
    dq 9, n_mmap
    dq 10, n_mprotect
    dq 11, n_munmap
    dq 12, n_brk
    dq 13, n_rt_sigaction
    dq 14, n_rt_sigprocmask
    dq 16, n_ioctl
    dq 17, n_pread64
    dq 18, n_pwrite64
    dq 19, n_readv
    dq 20, n_writev
    dq 21, n_access
    dq 24, n_sched_yield
    dq 32, n_dup
    dq 33, n_dup2
    dq 35, n_nanosleep
    dq 230, n_clock_nanosleep
    dq 39, n_getpid
    dq 60, n_exit
    dq 63, n_uname
    dq 72, n_fcntl
    dq 74, n_fsync
    dq 75, n_fdatasync
    dq 76, n_truncate
    dq 77, n_ftruncate
    dq 79, n_getcwd
    dq 80, n_chdir
    dq 81, n_fchdir
    dq 82, n_rename
    dq 83, n_mkdir
    dq 84, n_rmdir
    dq 85, n_creat
    dq 86, n_link
    dq 87, n_unlink
    dq 88, n_symlink
    dq 89, n_readlink
    dq 90, n_chmod
    dq 91, n_fchmod
    dq 92, n_chown
    dq 93, n_fchown
    dq 94, n_lchown
    dq 95, n_umask
    dq 96, n_gettimeofday
    dq 102, n_getuid
    dq 104, n_getgid
    dq 107, n_geteuid
    dq 108, n_getegid
    dq 110, n_getppid
    dq 158, n_arch_prctl
    dq 186, n_gettid
    dq 201, n_time
    dq 217, n_getdents64
    dq 218, n_set_tid_address
    dq 228, n_clock_gettime
    dq 231, n_exit_group
    dq 257, n_openat
    dq 258, n_mkdirat
    dq 260, n_fchownat
    dq 262, n_newfstatat
    dq 263, n_unlinkat
    dq 264, n_renameat
    dq 265, n_linkat
    dq 266, n_symlinkat
    dq 267, n_readlinkat
    dq 268, n_fchmodat
    dq 269, n_faccessat
    dq 273, n_set_robust_list
    dq 280, n_utimensat
    dq 292, n_dup3
    dq 302, n_prlimit64
    dq 316, n_renameat2
    dq 318, n_getrandom
    dq 332, n_statx
    dq 334, n_rseq
    dq 439, n_faccessat2
    dq -1
n_read: db "read", 0
n_write: db "write", 0
n_inotify_init: db "inotify_init", 0
n_inotify_init1: db "inotify_init1", 0
n_inotify_add_watch: db "inotify_add_watch", 0
n_inotify_rm_watch: db "inotify_rm_watch", 0
n_open: db "open", 0
n_close: db "close", 0
n_stat: db "stat", 0
n_fstat: db "fstat", 0
n_lstat: db "lstat", 0
n_lseek: db "lseek", 0
n_mmap: db "mmap", 0
n_mprotect: db "mprotect", 0
n_munmap: db "munmap", 0
n_brk: db "brk", 0
n_rt_sigaction: db "rt_sigaction", 0
n_rt_sigprocmask: db "rt_sigprocmask", 0
n_ioctl: db "ioctl", 0
n_pread64: db "pread64", 0
n_pwrite64: db "pwrite64", 0
n_readv: db "readv", 0
n_writev: db "writev", 0
n_access: db "access", 0
n_sched_yield: db "sched_yield", 0
n_dup: db "dup", 0
n_dup2: db "dup2", 0
n_nanosleep: db "nanosleep", 0
n_clock_nanosleep: db "clock_nanosleep", 0
n_getpid: db "getpid", 0
n_exit: db "exit", 0
n_uname: db "uname", 0
n_fcntl: db "fcntl", 0
n_fsync: db "fsync", 0
n_fdatasync: db "fdatasync", 0
n_truncate: db "truncate", 0
n_ftruncate: db "ftruncate", 0
n_getcwd: db "getcwd", 0
n_chdir: db "chdir", 0
n_fchdir: db "fchdir", 0
n_rename: db "rename", 0
n_mkdir: db "mkdir", 0
n_rmdir: db "rmdir", 0
n_creat: db "creat", 0
n_link: db "link", 0
n_unlink: db "unlink", 0
n_symlink: db "symlink", 0
n_readlink: db "readlink", 0
n_chmod: db "chmod", 0
n_fchmod: db "fchmod", 0
n_chown: db "chown", 0
n_fchown: db "fchown", 0
n_lchown: db "lchown", 0
n_umask: db "umask", 0
n_gettimeofday: db "gettimeofday", 0
n_getuid: db "getuid", 0
n_getgid: db "getgid", 0
n_geteuid: db "geteuid", 0
n_getegid: db "getegid", 0
n_getppid: db "getppid", 0
n_arch_prctl: db "arch_prctl", 0
n_gettid: db "gettid", 0
n_time: db "time", 0
n_getdents64: db "getdents64", 0
n_set_tid_address: db "set_tid_address", 0
n_clock_gettime: db "clock_gettime", 0
n_exit_group: db "exit_group", 0
n_openat: db "openat", 0
n_mkdirat: db "mkdirat", 0
n_fchownat: db "fchownat", 0
n_newfstatat: db "newfstatat", 0
n_unlinkat: db "unlinkat", 0
n_renameat: db "renameat", 0
n_linkat: db "linkat", 0
n_symlinkat: db "symlinkat", 0
n_readlinkat: db "readlinkat", 0
n_fchmodat: db "fchmodat", 0
n_faccessat: db "faccessat", 0
n_set_robust_list: db "set_robust_list", 0
n_utimensat: db "utimensat", 0
n_dup3: db "dup3", 0
n_prlimit64: db "prlimit64", 0
n_renameat2: db "renameat2", 0
n_getrandom: db "getrandom", 0
n_statx: db "statx", 0
n_rseq: db "rseq", 0
n_faccessat2: db "faccessat2", 0


n_poll: db "poll", 0
n_rt_sigreturn: db "rt_sigreturn", 0
n_pipe: db "pipe", 0
n_pause: db "pause", 0
n_alarm: db "alarm", 0
n_clone: db "clone", 0
n_fork: db "fork", 0
n_vfork: db "vfork", 0
n_execve: db "execve", 0
n_wait4: db "wait4", 0
n_waitid: db "waitid", 0
n_kill: db "kill", 0
n_getrusage: db "getrusage", 0
n_sysinfo: db "sysinfo", 0
n_times: db "times", 0
n_setuid: db "setuid", 0
n_setgid: db "setgid", 0
n_setpgid: db "setpgid", 0
n_getpgrp: db "getpgrp", 0
n_setsid: db "setsid", 0
n_getgroups: db "getgroups", 0
n_setgroups: db "setgroups", 0
n_getpgid: db "getpgid", 0
n_getsid: db "getsid", 0
n_rt_sigsuspend: db "rt_sigsuspend", 0
n_sigaltstack: db "sigaltstack", 0
n_getpriority: db "getpriority", 0
n_setpriority: db "setpriority", 0
n_sync: db "sync", 0
n_reboot: db "reboot", 0
n_sethostname: db "sethostname", 0
n_tkill: db "tkill", 0
n_fadvise64: db "fadvise64", 0
n_tgkill: db "tgkill", 0
n_ppoll: db "ppoll", 0
n_pipe2: db "pipe2", 0
n_rt_sigtimedwait: db "rt_sigtimedwait", 0
n_mount: db "mount", 0
n_umount2: db "umount2", 0
n_statfs: db "statfs", 0
n_fstatfs: db "fstatfs", 0
st_prefix:  db "[strace ", 0
st_pid_end: db "] ", 0
st_sys:     db "syscall_", 0
st_open:    db "(", 0
st_comma:   db ", ", 0
st_eq:      db ") = ", 0
st_noret:   db ") = ?", 10, 0

; struct utsname: 6 campi da 65 byte. La release ha la forma di una versione
; Linux perche' glibc e altri programmi la leggono come tale.
uts_sys:    db "Frog", 0
uts_node:   db "frog", 0
uts_rel:    db "6.1.0-frog-0.17", 0
uts_ver:    db "#17 Frog OS 0.17", 0
uts_mach:   db "x86_64", 0
uts_dom:    db "(none)", 0
align 8
uts_fields: dq uts_sys, uts_node, uts_rel, uts_ver, uts_mach, uts_dom

; ============================================================================
section .text
global syscall_entry, syscall_init, tty_reset, tty_read, tty_write, tty_ioctl, sys_getrandom, tty_readable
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
    mov rsp, [cur_kstack_top]   ; stack del kernel di questo processo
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
    mov rcx, [cur_task]
    mov [rcx + 13128], rax      ; T_SYSNO
    cmp byte [strace_on], 1
    jne .call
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
    inc qword [sys_counts + rax*8]
    call [syscall_table + rax*8]
    cmp rax, -4095
    jb .done
    mov rcx, [cur_task]         ; il numero del task: cur_sysno l'ha cambiato
    mov rcx, [rcx + 13128]      ; chi ha girato mentre questo dormiva (T_SYSNO)
    inc qword [sys_errs + rcx*8]
    cmp rax, -11                ; EAGAIN e ETIMEDOUT sono la normalita':
    je .done                    ; non si registrano
    cmp rax, -110
    je .done
    cmp rax, -2                 ; ENOENT: le ricerche dei file, troppe
    je .done
    mov rdx, [se_head]          ; registro delle ultime chiamate fallite
    inc qword [se_head]
    and edx, 255
    shl edx, 6
    add rdx, se_ring
    mov [rdx + 8], rcx
    mov [rdx + 16], rax
    mov rcx, [cur_task]
    mov rcx, [rcx + 8]          ; T_PID
    mov [rdx], rcx
    mov rcx, [rsp + 40]         ; argomenti salvati in ingresso
    mov [rdx + 24], rcx
    mov rcx, [rsp + 32]
    mov [rdx + 32], rcx
    mov rcx, [rsp + 24]
    mov [rdx + 40], rcx
    mov rcx, [rsp + 16]
    mov [rdx + 48], rcx
    mov rcx, [rsp + 8]
    mov [rdx + 56], rcx
    jmp .done
.nosys:
    mov rax, -ENOSYS
.done:
    cmp byte [strace_on], 0
    je .ret
    cmp byte [strace_on], 1
    je .trace
    cmp byte [strace_on], 3     ; "errsys" all'avvio: tutte quelle fallite
    jne .only_nosys
    cmp rax, -4095
    jae .trace
    jmp .ret
.only_nosys:                    ; "nosys": solo le chiamate mancanti
    cmp rax, -ENOSYS
    jne .ret
.trace:
    push rax
    lea rdi, [rsp + 8]
    mov rsi, rax
    call strace_print
    pop rax
.ret:
    mov rcx, [cur_task]         ; un segnale fatale arrivato nel frattempo?
    mov rdi, [rcx + 88]         ; T_KILL
    test rdi, rdi
    jnz do_exit
    mov rdx, [rcx + 3336]       ; T_SIGMASK
    not rdx
    and rdx, [rcx + 3328]       ; T_SIGPEND: c'e' un gestore da chiamare?
    jnz .signal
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
    mov edi, 11                 ; SIGSEGV
    jmp do_exit
.signal:                        ; si torna con iretq e un frame completo, che
    cli                         ; signal_deliver modifica per entrare nel gestore
    pop r9
    pop r8
    pop r10
    pop rdx
    pop rsi
    pop rdi
    pop r11
    pop rcx
    pop qword [user_rsp_tmp]
    push USER_DS_SEL
    push qword [user_rsp_tmp]
    push r11
    push USER_CS_SEL
    push rcx
    push 0
    push 0
    push rax
    push rbx
    push rcx
    push rdx
    push rsi
    push rdi
    push rbp
    push r8
    push r9
    push r10
    push r11
    push r12
    push r13
    push r14
    push r15
    mov rdi, rsp
    call signal_deliver
    cli
    jmp isr_return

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
    STAC
    rep movsb
    CLAC
    mov qword [uaccess_fixup], 0
    xor eax, eax
    ret
.fault:
    CLAC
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
    STAC
    rep movsb
    CLAC
    mov qword [uaccess_fixup], 0
    xor eax, eax
    ret
.fault:
    CLAC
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
sys_enotsup:
    mov rax, -95                ; EOPNOTSUPP
    ret
sys_enodata:
    mov rax, -61                ; ENODATA
    ret
sys_eafnosupport:
    mov rax, -97                ; EAFNOSUPPORT
    ret
sys_enotsock:
    mov rax, -88                ; ENOTSOCK
    ret
sys_zero:
    xor eax, eax
    ret
sys_getpid:
    mov rax, [proc_pid]
    ret
sys_exit:
    jmp proc_exit               ; edi = codice

ebadf:
    mov rax, -EBADF
    ret

; ----------------------------------------------------------------------------
; tty_write(fd, buf, count): il driver della console (chiamato dal VFS)
tty_write:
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
    call vfs_write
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
; Terminale (/dev/console), come una tty Linux:
;   - modo canonico (ICANON): eco, backspace, la riga arriva con l'invio,
;     Ctrl-D su riga vuota = fine file
;   - modo raw (senza ICANON, come lo usa l'editor di riga di BusyBox): read
;     restituisce i tasti appena arrivano, almeno uno (VMIN = 1)
;   - ECHO decide se i tasti vengono ristampati; Ctrl-C (con ISIG) e' gestito
;     direttamente nell'interrupt della tastiera
ICANON equ 2
ECHO   equ 8
TTY_LFLAG_DEFAULT equ 0x8A3B    ; ISIG ICANON ECHO ECHOE ECHOK ECHOCTL ECHOKE IEXTEN

tty_reset:
    mov qword [tty_len], 0
    mov qword [tty_pos], 0
    mov byte [tty_eof], 0
    mov dword [tty_lflag], TTY_LFLAG_DEFAULT
    ret

; tty_readable: eax = 1 se una read sulla console non si bloccherebbe
tty_readable:
    mov rax, [tty_pos]
    cmp rax, [tty_len]
    jb .yes
    jmp kbd_avail
.yes:
    mov eax, 1
    ret

tty_read:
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
    jb .have                    ; resto di una riga gia' letta
    test dword [tty_lflag], ICANON
    jz .raw
    call tty_fill
    IFERR_SYS .out
    cmp byte [tty_eof], 0
    je .have
    mov byte [tty_eof], 0
    xor eax, eax
    jmp .out
.raw:
    mov qword [tty_pos], 0
    mov qword [tty_len], 0
    call getc                   ; almeno un carattere
    cmp rax, -1
    je .eintr
.raw_more:
    mov rcx, [tty_len]
    mov [tty_buf + rcx], al
    inc qword [tty_len]
    test dword [tty_lflag], ECHO
    jz .raw_next
    movzx edi, al
    call putc
.raw_next:
    mov rax, [tty_len]
    cmp rax, r13
    jae .have
    cmp rax, 4095
    jae .have
    call kbd_avail              ; prende anche gli altri gia' arrivati
    test eax, eax
    jz .have
    call getc
    jmp .raw_more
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
    jmp .out
.eintr:
    mov rax, -EINTR
.out:
    pop r13
    pop r12
    ret
.zero:
    xor eax, eax
    ret

; tty_fill: legge una riga in modo canonico. rax = 0 oppure -EINTR
tty_fill:
    push rbx
    xor ebx, ebx
    mov qword [tty_pos], 0
.key:
    call getc
    cmp rax, -1
    je .intr
    cmp al, 10
    je .enter
    cmp al, 8
    je .bs
    cmp al, 4                   ; Ctrl-D
    je .eof
    cmp al, 32
    jb .key
    cmp al, 127
    je .key
    cmp ebx, 4094
    jae .key
    mov [tty_buf + rbx], al
    inc ebx
    test dword [tty_lflag], ECHO
    jz .key
    movzx edi, al
    call putc
    jmp .key
.bs:
    test ebx, ebx
    jz .key
    dec ebx
    mov al, [tty_buf + rbx]     ; un carattere UTF-8 intero, non un byte
    and al, 0xC0
    cmp al, 0x80
    je .bs
    test dword [tty_lflag], ECHO
    jz .key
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
    test dword [tty_lflag], ECHO
    jz .done
    mov edi, 10
    call putc
    jmp .done
.eof:
    test ebx, ebx
    jnz .done                   ; riga non vuota: consegnala cosi' com'e'
    mov byte [tty_eof], 1
.done:
    mov [tty_len], rbx
    xor eax, eax
    pop rbx
    ret
.intr:
    mov [tty_len], rbx
    mov rax, -EINTR
    pop rbx
    ret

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
    mov rdx, [nx_mask]          ; heap: dati, mai codice
    or rdx, PTE_W | PTE_U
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
    test rsi, rsi
    jz .inval
    push rdi
    push rsi
    push rdx
    push rcx
    push r8
    push r9
    call fs_gc                  ; i file che nessuna PTE nomina piu'
    pop r9
    pop r8
    pop rcx
    pop rdx
    pop rsi
    pop rdi
    push rbx
    push r12
    push r13
    push r14
    push r15
    xor r14d, r14d              ; inode da copiare (0 = memoria anonima)
    mov r15, r9                 ; offset nel file
    mov [mmap_prot], rdx
    test ecx, MAP_ANONYMOUS
    jnz .anon
    test r15, PAGE_SIZE - 1
    jnz .inval_pop
    push rdi
    push rsi
    push rcx
    mov rdi, r8
    call vfs_mmap_file
    pop rcx
    pop rsi
    pop rdi
    cmp rax, -4095
    jae .out
    mov r14, rax
.anon:
    mov [mmap_flags], rcx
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
    mov rdi, r13
    call mmap_pick
    test rax, rax
    jz .nomem_pop
    mov rbx, rax
.map:
    xor r12d, r12d              ; byte mappati
    mov qword [mm_pte], 0
    mov rax, PTE_LAZY           ; la PTE pigra finale: permessi futuri come
    mov rdx, [mmap_prot]        ; li metterebbe apply_prot
    test edx, edx
    jz .mv
    or rax, PTE_U
    test edx, 4
    jnz .mx
    or rax, [nx_mask]
.mx:
    test edx, 2
    jz .mv
    or rax, PTE_W
.mv:
    mov [mm_val], rax
    test r14, r14
    jnz .file
    test qword [mmap_flags], MAP_SHARED
    jz .private
    cmp qword [mmap_prot], 0    ; condivisa coi figli: pagine di un file senza
    jne .shanon                 ; nome, create al primo accesso di chiunque
    cmp r13, 1 << 30            ; (le riserve enormi PROT_NONE restano riserve)
    ja .private
.shanon:
    mov rdi, rbx
    mov rsi, r13
    call pc_anon
    test rax, rax
    jz .done
    mov r12, r13
    jmp .undo
.private:
    cmp qword [mmap_prot], 0    ; riserva anonima PROT_NONE (i motori JavaScript
    jne .page                   ; ne fanno anche di 16 GiB): nessuna PTE, le
    mov rdi, rbx                ; crea mprotect quando servono. Si annota fra
    lea rsi, [rbx + r13]        ; le riserve, perche' mmap non la riusi
    call rsv_add
    jc .page                    ; elenco pieno: PTE pigre come una volta
    mov rax, rbx
    jmp .out
.file:
    cmp qword [r14 + I_DEV], DEV_SNDPCM
    je .alsa
    test qword [mmap_flags], MAP_SHARED
    jnz .shared_file
    cmp qword [r14 + I_EINO], 0 ; file ext2 privato: pagine condivise della
    je .page                    ; cache (pcache.asm), niente copia
    mov rdi, r14
    mov rsi, rbx
    mov rdx, r15
    mov rcx, r13
    call pc_mmap
    test rax, rax
    jz .done
    push rax
    mov rdi, rbx
    mov rsi, r13
    call sys_munmap
    pop rax
    jmp .out
.shared_file:
    cmp qword [r14 + I_EINO], 0 ; MAP_SHARED di un file in RAM: le pagine
    jne .page                   ; del file stesso, non una copia
    cmp qword [r14 + I_DEV], DEV_SHM
    je .shared
    cmp qword [r14 + I_DEV], 0
    jne .page
    mov rdi, r14
    call shm_convert
    test rax, rax
    jnz .page
.shared:
    cmp r12, r13
    jae .done
    mov rdi, r14
    lea rsi, [r15 + r12]
    shr rsi, 12
    call shm_frame
    test rax, rax
    jz .shared_hole
    push rax
    mov rdi, rax
    call pmm_share              ; un proprietario in piu': questa mappatura
    pop rsi
    jc .undo
    lea rdi, [rbx + r12]
    mov edx, PTE_W | PTE_U | PTE_SHARED
    push rsi
    call vmm_map
    pop rdi
    test rax, rax
    jnz .undo_free
.shared_hole:                   ; oltre la fine del file: resta non mappato
    add r12, PAGE_SIZE
    jmp .shared
.alsa:                          ; ALSA: le pagine del kernel (buffer, stato, controllo)
    cmp r12, r13
    jae .done
    lea rdi, [r15 + r12]
    call alsa_frame
    test rax, rax
    jz .undo
    push rax
    mov rdi, rax
    call pmm_share
    pop rsi
    jc .undo
    lea rdi, [rbx + r12]
    mov edx, PTE_W | PTE_U | PTE_SHARED
    push rsi
    call vmm_map
    pop rdi
    test rax, rax
    jnz .undo_free
    add r12, PAGE_SIZE
    jmp .alsa
.page:
    cmp r12, r13
    jae .ok
    test r14, r14
    jnz .eager
    lea rdi, [rbx + r12]        ; memoria anonima: "pigra", il frame arriva
    test edi, 0x1FF000          ; al primo accesso (lazy_fault). Nella stessa
    jz .lzwalk                  ; tabella della precedente: la voce dopo
    mov rax, [mm_pte]
    test rax, rax
    jz .lzwalk
    add rax, 8
    jmp .lzset
.lzwalk:
    xor esi, esi
    mov edx, PTE_LAZY | PTE_U   ; U serve alle tabelle intermedie
    call vmm_map
    test rax, rax
    jnz .undo
    lea rdi, [rbx + r12]
    call vmm_pte
    test rax, rax
    jz .undo
.lzset:
    mov [mm_pte], rax
    mov rdx, [mm_val]
    mov [rax], rdx              ; la zona era libera: niente invlpg
    add r12, PAGE_SIZE
    jmp .page
.eager:
    call pmm_alloc_zero
    test rax, rax
    jz .undo
    mov rsi, rax
    lea rdi, [rbx + r12]
    mov edx, PTE_W | PTE_U      ; i permessi veri li mette apply_prot
    push rsi
    call vmm_map
    pop rdi
    test rax, rax
    jnz .undo_free
    add r12, PAGE_SIZE
    jmp .page
.ok:
    test r14, r14               ; mappatura di un file: copia del contenuto
    jz .anon_done               ; (MAP_PRIVATE: le scritture restano private)
    mov rcx, [r14 + 16]         ; I_SIZE
    sub rcx, r15
    jbe .done
    cmp rcx, r13
    jbe .n
    mov rcx, r13
.n:
    mov rdi, r14                ; solo il pezzo che serve: dalla RAM o, per
    mov rsi, rbx                ; ext2, dalla buffer cache / dal disco
    mov rdx, r15
    call inode_pread
    cmp rax, -4095
    jae .undo
.done:
    mov rdi, rbx                ; ora i permessi chiesti (PROT_*)
    mov rsi, r13
    mov rdx, [mmap_prot]
    call apply_prot
.anon_done:                     ; anonima: i permessi sono gia' nelle PTE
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
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.inval:
    mov rax, -EINVAL
    ret

; mprotect(addr, len, prot)
sys_mprotect:
    test rdi, PAGE_SIZE - 1
    jnz .inval
    push rdi
    push rdx
    lea rsi, [rsi + PAGE_SIZE - 1]
    and rsi, -PAGE_SIZE
    push rsi
    call user_range
    pop rsi
    pop rdx
    pop rdi
    jc .nomem
    call apply_prot
    xor eax, eax
    ret
.inval:
    mov rax, -EINVAL
    ret
.nomem:
    mov rax, -ENOMEM
    ret

; apply_prot: rdi = inizio (pagina), rsi = lunghezza, rdx = PROT_* sulle
; pagine presenti. PROT_NONE toglie il bit U (nessun accesso dal ring 3).
; Una pagina condivisa dal copy-on-write non diventa mai W: diventa COW.
apply_prot:
    push rbx
    push r12
    push r13
    mov r12, rdi
    lea r13, [rdi + rsi]
    mov ebx, edx
    mov qword [ap_pte], 0
.page:
    cmp r12, r13
    jae .out
    test r12d, 0x1FF000         ; stessa tabella della precedente: la voce dopo
    jz .walk
    mov rax, [ap_pte]
    test rax, rax
    jz .walk
    add rax, 8
    jmp .got
.walk:
    mov rdi, r12
    call vmm_pte
    test rax, rax
    jz .notab
.got:
    mov [ap_pte], rax
    mov rcx, [rax]
    test cl, 1
    jnz .have
    test rcx, rcx               ; nessuna PTE: riserva PROT_NONE di mmap
    jz .reserved
    test ecx, PTE_LAZY          ; pagina pigra: cambiano i permessi futuri
    jz .next
    mov rdx, 0x001FFFFFFFFFF000 ; (una pagina di file tiene file e pagina)
    and rcx, rdx
    or rcx, PTE_LAZY            ; (rcx: ecx azzererebbe la meta' alta)
.lazy_perm:
    test ebx, ebx
    jz .store_np
    or rcx, PTE_U
    test ebx, 4
    jnz .lw
    or rcx, [nx_mask]
.lw:
    test ebx, 2
    jz .store_np
    or rcx, PTE_W
.store_np:                      ; non era presente: niente invlpg
    mov [rax], rcx
    jmp .next
.have:
    and rcx, ~(PTE_W | PTE_U | (1 << 9))
    mov rdx, [nx_mask]
    not rdx
    and rcx, rdx
    test ebx, ebx
    jz .store                   ; PROT_NONE
    or rcx, PTE_U
    test ebx, 4                 ; PROT_EXEC
    jnz .w
    or rcx, [nx_mask]
.w:
    test ebx, 2                 ; PROT_WRITE
    jz .store
    test ecx, PTE_SHARED        ; memoria condivisa: scrivibile per tutti
    jnz .wshared
    mov rdx, rcx                ; frame condiviso? allora COW, non W
    mov r8, 0x000FFFFFFFFFF000
    and rdx, r8
    shr rdx, 12
    mov r8, [pmm_refs]
    cmp word [r8 + rdx*2], 0
    jne .cow
.wshared:
    or rcx, PTE_W
    jmp .store
.cow:
    or rcx, 1 << 9
.store:
    mov [rax], rcx
    invlpg [r12]
.next:
    add r12, PAGE_SIZE
    jmp .page
.reserved:                      ; resa accessibile: diventa memoria pigra
    test ebx, ebx
    jz .next
    mov ecx, PTE_LAZY
    jmp .lazy_perm
.notab:                         ; nessuna tabella: PROT_NONE salta la zona,
    mov qword [ap_pte], 0       ; altrimenti si crea la PTE (pigra)
    test ebx, ebx
    jnz .mktab
    mov eax, 1
    shl rax, cl
    dec rax
    or r12, rax
    inc r12
    jmp .page
.mktab:
    mov rdi, r12
    xor esi, esi
    mov edx, PTE_LAZY | PTE_U   ; U serve alle tabelle intermedie; la foglia
    call vmm_map                ; la riscrive .lazy_perm
    test rax, rax
    jnz .next                   ; senza memoria per le tabelle: resta com'e'
    mov rdi, r12
    call vmm_pte
    test rax, rax
    jz .next
    mov [ap_pte], rax
    mov ecx, PTE_LAZY
    jmp .lazy_perm
.out:
    pop r13
    pop r12
    pop rbx
    ret

; mremap(old, old_size, new_size, flags, new_addr): ingrandisce o rimpicciolisce
; una zona. Se non puo' crescere dov'e' (e MREMAP_MAYMOVE lo permette) le
; pagine si spostano in una zona nuova: cambiano solo le voci delle tabelle,
; nessun byte viene copiato.
sys_mremap:
    test rdi, PAGE_SIZE - 1
    jnz .inval
    test ecx, ~1                ; solo MREMAP_MAYMOVE
    jnz .inval
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    lea r12, [rsi + PAGE_SIZE - 1]
    and r12, -PAGE_SIZE         ; vecchia lunghezza
    lea r13, [rdx + PAGE_SIZE - 1]
    and r13, -PAGE_SIZE         ; nuova
    jz .inval_pop
    mov r14d, ecx
    mov rax, MMAP_LIMIT
    cmp r13, rax
    ja .nomem
    xor r15d, r15d              ; la zona vecchia dev'essere tutta mappata,
.chk:                           ; altrimenti EFAULT (musl ci misura lo stack)
    cmp r15, r12
    jae .checked
    lea rdi, [rbx + r15]
    call vmm_pte
    test rax, rax
    jz .fault
    cmp qword [rax], 0
    je .fault
    add r15, PAGE_SIZE
    jmp .chk
.checked:
    cmp r13, r12
    ja .grow
    lea rdi, [rbx + r13]        ; piu' piccola: la coda torna libera
    mov rsi, r12
    sub rsi, r13
    jz .same
    call sys_munmap
.same:
    mov rax, rbx
    jmp .out
.grow:                          ; cresce dov'e' se dopo e' tutto libero
    lea rdi, [rbx + r12]
    lea rsi, [rbx + r13]
    call range_free
    jc .move
    lea rax, [rbx + r13]
    cmp rax, [proc_mmap_next]
    jbe .in_place
    mov [proc_mmap_next], rax
.in_place:
    mov r15, rbx
    jmp .tail
.move:
    test r14d, 1
    jz .nomem
    mov rdi, r13
    call mmap_pick
    test rax, rax
    jz .nomem
    mov r15, rax
    xor r14d, r14d
.pg:
    cmp r14, r12
    jae .tail
    lea rdi, [rbx + r14]
    call vmm_pte
    test rax, rax
    jz .pn
    mov rdx, [rax]
    test rdx, rdx
    jz .pn
    mov qword [rax], 0
    push rdx
    lea rdi, [rbx + r14]
    invlpg [rdi]
    lea rdi, [r15 + r14]        ; crea le tabelle per l'indirizzo nuovo...
    xor esi, esi
    mov edx, PTE_LAZY | PTE_W | PTE_U
    call vmm_map
    test rax, rax
    jnz .lost
    lea rdi, [r15 + r14]
    call vmm_pte
    pop rdx
    mov [rax], rdx              ; ...e ci mette la voce di prima, tale e quale
.pn:
    add r14, PAGE_SIZE
    jmp .pg
.lost:
    pop rdi                     ; niente memoria per le tabelle: la pagina e' persa
    test edi, 1
    jz .lost_np
    mov rax, 0x000FFFFFFFFFF000
    and rdi, rax
    call pmm_free
    jmp .nomem
.lost_np:
    bt rdi, 52
    jnc .nomem
    shr rdi, 12
    and edi, 0xFFFF
    call fs_put
    jmp .nomem
.tail:                          ; la parte nuova: memoria anonima "pigra"
    cmp r12, r13
    jae .moved
    lea rdi, [r15 + r12]
    xor esi, esi
    mov edx, PTE_LAZY | PTE_W | PTE_U
    call vmm_map
    test rax, rax
    jnz .nomem
    add r12, PAGE_SIZE
    jmp .tail
.moved:
    mov rax, r15
    jmp .out
.nomem:
    mov rax, -ENOMEM
    jmp .out
.fault:
    mov rax, -EFAULT
    jmp .out
.inval_pop:
    mov rax, -EINVAL
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.inval:
    mov rax, -EINVAL
    ret

; prctl(option, ...): il nome del thread e poco altro; il resto "va bene cosi'"
sys_prctl:
    cmp edi, 15                 ; PR_SET_NAME
    je .setname
    cmp edi, 16                 ; PR_GET_NAME
    je .getname
    cmp edi, 23                 ; PR_CAPBSET_READ: root le ha tutte
    je .one
    xor eax, eax
    ret
.one:
    mov eax, 1
    ret
.setname:
    mov rdi, kbuf
    mov edx, 16
    call copy_from_user
    test rax, rax
    jnz .ret
    mov byte [kbuf + 15], 0
    mov rdi, [cur_task]
    add rdi, 160                ; T_NAME
    mov rsi, kbuf
    mov ecx, 16
    rep movsb
    xor eax, eax
.ret:
    ret
.getname:
    mov rdi, rsi
    mov rsi, [cur_task]
    add rsi, 160                ; T_NAME
    mov edx, 16
    jmp copy_to_user

; mincore(addr, len, vec): "queste pagine sono in memoria?" Si': non c'e' swap.
; Chi lo usa per sapere se un indirizzo e' valido ottiene ENOMEM se non lo e'.
sys_mincore:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    lea r12, [rsi + PAGE_SIZE - 1]
    shr r12, 12
    mov r13, rdx
.l:
    test r12, r12
    jz .ok
    mov rdi, rbx
    call vmm_pte
    test rax, rax
    jz .nomem
    cmp qword [rax], 0
    je .nomem
    mov byte [kbuf], 1
    mov rdi, r13
    mov rsi, kbuf
    mov edx, 1
    call copy_to_user
    test rax, rax
    jnz .out
    add rbx, PAGE_SIZE
    inc r13
    dec r12
    jmp .l
.nomem:
    mov rax, -ENOMEM
    jmp .out
.ok:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; clock_getres(clock, res): l'orologio avanza a passi di 10 ms
sys_clock_getres:
    test rsi, rsi
    jz .ok
    mov qword [kbuf], 0
    mov qword [kbuf + 8], 10000000
    mov rdi, rsi
    mov rsi, kbuf
    mov edx, 16
    jmp copy_to_user
.ok:
    xor eax, eax
    ret

; munmap(addr, len)
; ----------------------------------------------------------------------------
;  Scelta degli indirizzi di mmap: next-fit su [MMAP_BASE, MMAP_LIMIT). Una
;  zona e' libera se non ha PTE e non tocca una riserva PROT_NONE (che PTE non
;  ne ha). Cosi' lo spazio liberato da munmap si riusa: Firefox ne consuma
;  anche 1 TB in pochi minuti, e col solo puntatore che cresce finiva.
MMAP_BASE_S equ 0x00007F0000000000

; range_free: rdi = inizio, rsi = fine -> CF=0 libera; CF=1 occupata e
; rax = un indirizzo dopo l'ostacolo da cui riprovare
range_free:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    mov rax, MMAP_LIMIT
    cmp r12, rax
    ja .end
    mov rcx, [cur_task]
    mov rcx, [rcx + T_LEADER]
    mov rdx, [rcx + T_NRSV]
    lea r8, [rcx + T_RSV]
.r:
    test rdx, rdx
    jz .ptes
    cmp rbx, [r8 + 8]
    jae .rn
    cmp [r8], r12
    jae .rn
    mov rax, [r8 + 8]           ; dentro una riserva: si riprova dopo
    jmp .busy
.rn:
    add r8, 16
    dec rdx
    jmp .r
.ptes:
    mov rdi, rbx
    mov qword [rf_pte], 0
.p:
    cmp rdi, r12
    jae .free
    test edi, 0x1FF000          ; stessa tabella della precedente: la voce dopo
    jz .pw
    mov rax, [rf_pte]
    test rax, rax
    jz .pw
    add rax, 8
    jmp .pg
.pw:
    push rdi
    call vmm_pte
    pop rdi
    test rax, rax
    jz .skip
.pg:
    mov [rf_pte], rax
    cmp qword [rax], 0
    jne .used
    add rdi, PAGE_SIZE
    jmp .p
.skip:                          ; nessuna tabella per 1 << cl byte
    mov qword [rf_pte], 0
    mov eax, 1
    shl rax, cl
    dec rax
    or rdi, rax
    inc rdi
    jmp .p
.used:
    lea rax, [rdi + PAGE_SIZE]
    jmp .busy
.end:
    mov rax, MMAP_LIMIT
.busy:
    stc
    jmp .out
.free:
    clc
.out:
    pop r12
    pop rbx
    ret

; mmap_pick: rdi = byte (pagine intere) -> rax = indirizzo libero o 0.
; Da proc_mmap_next in su; finito lo spazio, un giro dal fondo.
mmap_pick:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov rbx, [proc_mmap_next]
    xor r13d, r13d
.try:
    lea rsi, [rbx + r12]
    mov rax, MMAP_LIMIT
    cmp rsi, rax
    ja .wrap
    mov rdi, rbx
    call range_free
    jnc .found
    mov rbx, rax
    jmp .try
.wrap:
    test r13, r13
    jnz .fail
    inc r13
    mov rbx, MMAP_BASE_S
    jmp .try
.found:
    lea rax, [rbx + r12]
    mov [proc_mmap_next], rax
    mov rax, rbx
    jmp .out
.fail:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; rsv_add: rdi = inizio, rsi = fine -> annotata fra le riserve; CF=1 se l'elenco e' pieno
rsv_add:
    mov rcx, [cur_task]
    mov rcx, [rcx + T_LEADER]
    mov rax, [rcx + T_NRSV]
    cmp rax, RSV_N
    jae .full
    shl rax, 4
    mov [rcx + T_RSV + rax], rdi
    mov [rcx + T_RSV + rax + 8], rsi
    inc qword [rcx + T_NRSV]
    clc
    ret
.full:
    stc
    ret

; rsv_cut: rdi = inizio, rsi = fine -> le riserve perdono questa parte
; (accorciate, tolte o spezzate in due)
rsv_cut:
    push rbx
    mov rcx, [cur_task]
    mov rcx, [rcx + T_LEADER]
    xor edx, edx                ; indice
.l:
    cmp rdx, [rcx + T_NRSV]
    jae .out
    mov rax, rdx
    shl rax, 4
    lea r8, [rcx + T_RSV + rax]
    cmp rdi, [r8 + 8]           ; nessuna sovrapposizione
    jae .next
    cmp [r8], rsi
    jae .next
    mov r9, [r8]
    mov r10, [r8 + 8]
    cmp r9, rdi
    jb .left
    cmp r10, rsi
    ja .right_only
    ; tutta dentro: al suo posto l'ultima
    dec qword [rcx + T_NRSV]
    mov rax, [rcx + T_NRSV]
    shl rax, 4
    mov rbx, [rcx + T_RSV + rax]
    mov [r8], rbx
    mov rbx, [rcx + T_RSV + rax + 8]
    mov [r8 + 8], rbx
    jmp .l                      ; stesso indice: c'e' una voce nuova
.right_only:                    ; resta la parte dopo
    mov [r8], rsi
    jmp .next
.left:
    mov [r8 + 8], rdi           ; resta la parte prima...
    cmp r10, rsi
    jbe .next
    mov rax, [rcx + T_NRSV]     ; ...e anche quella dopo: una voce in piu'
    cmp rax, RSV_N
    jae .next                   ; elenco pieno: la coda si perde
    shl rax, 4
    mov [rcx + T_RSV + rax], rsi
    mov [rcx + T_RSV + rax + 8], r10
    inc qword [rcx + T_NRSV]
.next:
    inc rdx
    jmp .l
.out:
    pop rbx
    ret

sys_munmap:
    test rdi, PAGE_SIZE - 1
    jnz .inval
    push rdi
    push rsi
    call fs_gc                  ; i file che nessuna PTE nomina piu'
    pop rsi
    pop rdi
    push rbx
    push r12
    mov rbx, rdi
    lea r12, [rsi + PAGE_SIZE - 1]
    and r12, -PAGE_SIZE
    mov rsi, r12
    call user_range
    jc .inval_pop
    add r12, rbx                ; fine
    mov rdi, rbx
    mov rsi, r12
    call rsv_cut
    mov qword [mu_pte], 0
.page:
    cmp rbx, r12
    jae .ok
    test ebx, 0x1FF000          ; stessa tabella della precedente: la voce dopo
    jz .walk
    mov rax, [mu_pte]
    test rax, rax
    jz .walk
    add rax, 8
    jmp .got
.walk:
    mov rdi, rbx
    call vmm_pte
    test rax, rax
    jz .skip
.got:
    mov [mu_pte], rax
    mov rdi, [rax]
    test rdi, rdi
    jz .next
    mov qword [rax], 0          ; anche una pagina pigra mai usata sparisce
    test edi, 1
    jz .np
    invlpg [rbx]
    mov rax, 0x000FFFFFFFFFF000
    and rdi, rax
    call pmm_free
    jmp .next
.np:
    bt rdi, 52                  ; pagina di file mai toccata: lo slot ha una PTE in meno
    jnc .next
    shr rdi, 12
    and edi, 0xFFFF
    call fs_put
.next:
    add rbx, PAGE_SIZE
    jmp .page
.skip:                          ; nessuna tabella per 1 << cl byte: si salta
    mov qword [mu_pte], 0
    mov eax, 1
    shl rax, cl
    dec rax
    or rbx, rax
    inc rbx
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

; madvise(addr, len, advice): con MADV_DONTNEED le pagine tornano "pigre"
; (la memoria si libera subito; al prossimo accesso sono di nuovo zeri)
sys_madvise:
    cmp edx, 4                  ; MADV_DONTNEED
    jne .ok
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
    add r12, rbx
.page:
    cmp rbx, r12
    jae .done
    mov rdi, rbx
    call vmm_pte
    test rax, rax
    jz .next
    mov rcx, [rax]
    test cl, 1
    jz .next
    test cl, PTE_U
    jz .next
    test ecx, PTE_SHARED        ; condivisa: il contenuto resta (come Linux)
    jnz .next
    mov rdx, rcx                ; permessi che restano: W (anche se COW), U, NX
    and edx, PTE_W | PTE_U
    test ecx, 1 << 9
    jz .nocow
    or edx, PTE_W
.nocow:
    mov r8, rcx
    and r8, [nx_mask]
    or rdx, r8
    or rdx, PTE_LAZY
    mov [rax], rdx
    invlpg [rbx]
    mov rdi, 0x000FFFFFFFFFF000
    and rdi, rcx
    call pmm_free
.next:
    add rbx, PAGE_SIZE
    jmp .page
.done:
    pop r12
    pop rbx
.ok:
    xor eax, eax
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

; tty_ioctl(fd, req, arg): ioctl del terminale (chiamato dal VFS)
tty_ioctl:
    cmp rdi, 2
    ja ebadf
    cmp esi, 0x5401             ; TCGETS
    je .tcgets
    cmp esi, 0x5413             ; TIOCGWINSZ
    je .winsz
    cmp esi, 0x540F             ; TIOCGPGRP: gruppo in primo piano
    je .getpgrp
    cmp esi, 0x5410             ; TIOCSPGRP
    je .setpgrp
    cmp esi, 0x5429             ; TIOCGSID
    je .getpgrp
    cmp esi, 0x540E             ; TIOCSCTTY: il terminale diventa del gruppo
    je .sctty
    cmp esi, 0x5422             ; TIOCNOTTY: accettato
    je .ok
    cmp esi, 0x4B60             ; (di Frog) layout della tastiera: 0 = us, 1 = it
    jne .nokbd
    mov edi, edx
    jmp kbd_set_layout
.nokbd:
    cmp esi, 0x5422
    je .ok
    cmp esi, 0x5402             ; TCSETS, TCSETSW, TCSETSF: si tiene c_lflag
    jb .notty
    cmp esi, 0x5404
    ja .notty
    mov rdi, kbuf
    mov rsi, rdx
    mov edx, 36
    call copy_from_user
    test rax, rax
    jnz .ret
    mov eax, [kbuf + 12]
    mov [tty_lflag], eax
    test eax, ICANON
    jnz .ok
    mov qword [tty_pos], 0      ; passando al modo raw si scarta la riga a meta'
    mov qword [tty_len], 0
.ok:
    xor eax, eax
.ret:
    ret
.sctty:
    mov rax, [cur_task]
    mov rax, [rax + 72]         ; T_PGID
    mov [tty_fg_pgrp], rax
    xor eax, eax
    ret
.getpgrp:
    mov rax, [tty_fg_pgrp]
    mov [kbuf], eax
    mov rdi, rdx
    mov rsi, kbuf
    mov edx, 4
    jmp copy_to_user
.setpgrp:
    mov rdi, kbuf
    mov rsi, rdx
    mov edx, 4
    call copy_from_user
    test rax, rax
    jnz .ret
    movsxd rax, dword [kbuf]
    mov [tty_fg_pgrp], rax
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
    mov eax, [tty_lflag]
    mov [kbuf + 12], eax                ; c_lflag attuale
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
    mov qword [kbuf], FD_MAX
    mov qword [kbuf + 8], FD_MAX
.copy:
    mov rdi, rcx
    mov rsi, kbuf
    mov edx, 16
    jmp copy_to_user
.ok:
    xor eax, eax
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
; sysinfo(info): uptime, memoria, processi (usata da free e uptime di BusyBox)
sys_sysinfo:
    push rdi
    mov ecx, 112
    call clear_kbuf
    call split_ticks
    mov [kbuf], rax                     ; uptime
    mov rax, [pmm_usable_frames]
    shl rax, 12
    mov [kbuf + 32], rax                ; totalram
    mov rax, [pmm_free_frames]
    shl rax, 12
    mov [kbuf + 40], rax                ; freeram
    xor ecx, ecx
    mov rax, [task_list]
.count:
    test rax, rax
    jz .counted
    inc ecx
    mov rax, [rax]
    jmp .count
.counted:
    mov [kbuf + 80], cx                 ; procs
    mov dword [kbuf + 104], 1           ; mem_unit
    pop rdi
    mov rsi, kbuf
    mov edx, 112
    jmp copy_to_user

; times(buf): tempi di CPU non ancora contati; restituisce i tick
sys_times:
    test rdi, rdi
    jz .ret
    mov edx, 32
    call put_zeros
    test rax, rax
    jnz .out
.ret:
    mov rax, [ticks]
.out:
    ret

; getrusage(who, usage): tutto a zero
sys_getrusage:
    mov rdi, rsi
    mov edx, 144
    jmp put_zeros

; reboot(magic1, magic2, cmd): spegnimento e riavvio
sys_reboot:
    cmp edi, 0xfee1dead
    jne .inval
    cmp edx, 0x4321FEDC                 ; POWER_OFF
    je .off
    cmp edx, 0xCDEF0123                 ; HALT
    je .off
    cmp edx, 0x01234567                 ; RESTART
    jne .inval
    call ext2_shutdown                  ; disco: stato "smontato bene"
    cli
.kbc:
    in al, 0x64
    test al, 2
    jnz .kbc
    mov al, 0xFE
    out 0x64, al
    hlt
.off:
    call ext2_shutdown
    cli
    mov dx, 0x604                       ; ACPI di QEMU
    mov ax, 0x2000
    out dx, ax
    mov dx, 0xB004
    out dx, ax
.hang:
    hlt
    jmp .hang
.inval:
    mov rax, -EINVAL
    ret

; ----------------------------------------------------------------------------
;  Tempo: dal timer a 100 Hz (orologio "realtime" = tempo dall'avvio, finche'
;  non leggeremo l'RTC)
; ----------------------------------------------------------------------------
; split_ticks -> rax = secondi, rdx = centesimi
split_ticks:                    ; -> rax = secondi dall'avvio, rdx = millisecondi
    mov rax, [mticks]
    xor edx, edx
    mov ecx, 1000
    div rcx
    ret

; orologi "realtime" (0, 5 COARSE, 8 ALARM, 11 TAI): ora Unix dall'RTC;
; tutti gli altri (MONOTONIC, BOOTTIME...): tempo dall'avvio
is_realtime:                    ; edi = orologio -> ZF = 1 se realtime
    cmp edi, 0
    je .r
    cmp edi, 5
    je .r
    cmp edi, 8
    je .r
    cmp edi, 11
.r:
    ret

sys_clock_gettime:
    push rsi
    call is_realtime
    jne .mono
    call epoch_now
    jmp .have
.mono:
    call split_ticks
.have:
    mov [kbuf], rax
    imul rdx, rdx, 1000000      ; ms -> ns
    mov [kbuf + 8], rdx
    pop rdi
    mov rsi, kbuf
    mov edx, 16
    jmp copy_to_user

sys_gettimeofday:
    test rdi, rdi
    jz .ok
    push rdi
    call epoch_now
    mov [kbuf], rax
    imul rdx, rdx, 1000         ; ms -> us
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
    call epoch_now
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

; clock_nanosleep(clock, flags, req, rem): glibc implementa nanosleep() con
; questa. Tutti gli orologi contano dall'avvio; TIMER_ABSTIME = tempo assoluto.
sys_clock_nanosleep:
    xor r9d, r9d                ; assoluto: non si somma il tempo attuale...
    call is_realtime
    jne .mono
    mov r9, [boot_epoch]        ; ...ma l'ora Unix va riportata ai ms dall'avvio
    imul r9, r9, -1000
.mono:
    mov rdi, rdx
    test esi, 1
    jz sys_nanosleep
    jmp sleep_req

; nanosleep(req, rem)
sys_nanosleep:
    mov r9, [mticks]
sleep_req:                      ; rdi = timespec utente, r9 = ms di partenza
    mov rsi, rdi
    mov rdi, kbuf
    mov edx, 16
    push r9
    call copy_from_user
    pop r9
    test rax, rax
    jnz .out
    mov rax, [kbuf]             ; secondi
    imul rax, rax, 1000
    mov rcx, rax
    mov rax, [kbuf + 8]         ; nanosecondi -> ms (per eccesso)
    add rax, 999999
    xor edx, edx
    mov r8d, 1000000
    div r8
    add rax, rcx
    add rax, r9
    push rbx
    mov rbx, rax
.wait:
    cli
    cmp [mticks], rbx
    jae .done
    call signal_pending
    test rax, rax
    jnz .intr
    mov rax, [cur_task]         ; fine_deadlines sveglia al millisecondo giusto
    mov [rax + T_DEADLINE], rbx
    mov rdi, timer_chan
    call sleep_on
    jmp .wait
.intr:
    mov rax, [cur_task]
    mov qword [rax + T_DEADLINE], 0
    sti
    pop rbx
    mov rax, -EINTR
    ret
.done:
    mov rax, [cur_task]
    mov qword [rax + T_DEADLINE], 0
    sti
    pop rbx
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
    mov rdi, [proc_pid]
    call put_dec
    mov rsi, st_pid_end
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
