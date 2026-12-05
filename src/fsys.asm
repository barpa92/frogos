; =============================================================================
;  Frog OS - fsys.asm
;  Chiamate di sistema sui file, con semantica Linux. Ogni gestore e' una
;  funzione SysV (rdi, rsi, rdx, rcx, r8, r9) che restituisce un valore o
;  -errno; i registri rbx, rbp, r12-r15 sono preservati.
; =============================================================================
bits 64
%include "vfs.inc"

extern efd_read, efd_write
extern inh_file, inh_attr, inh_move_begin, inh_move_end, inh_move_abort, in_read, in_ioctl
extern inh_moved_from, inh_open, inh_access
extern dsp_write, dsp_ioctl, snd_open, pcm_ioctl, ctl_ioctl, mixer_ioctl
extern pty_open, pty_opened, pty_mread, pty_sread, pty_mwrite, pty_swrite, pty_ioctl
extern copy_to_user, copy_from_user, tty_read, tty_write, tty_ioctl, sys_getrandom
extern pipe_read, pipe_write, proc_generate, blkdev_read, blkdev_write
extern namei, now_sec, strlen, is_dot, inode_new, inode_put, dir_lookup, dir_add
extern dir_remove, file_new, file_put, fd_get, fd_alloc, at_start, get_user_path
extern lookup_parent, resolve_path, file_reserve, set_cwd, build_path, proc_self_target
extern sock_read, sock_write, sock_ioctl, shm_resize, shm_read, shm_write
extern kmalloc, kfree, dir_ready, inode_perm, inode_owner, sticky_check, cur_task
%include "task.inc"
extern ext2_read, ext2_write, ext2_truncate, ext2_dirty, ext2_check_rm, ext2_check_link
extern ext2_check_write
extern cwd_inode, root_inode, fd_table, fd_cloexec, umask_val, fd_hi
extern upath, upath2, statbuf, zero_buf, cwd_buf

section .bss
section .scratch nobits alloc noexec write align=16
name_save:  resb 256
statxbuf:   resb 256
dent:       resb 288                ; un record linux_dirent64 in costruzione
section .bss

section .text
global vfs_read, vfs_write, vfs_ioctl, vfs_mmap_file
global sys_open, sys_openat, sys_creat, sys_close, sys_lseek, sys_pread64, sys_pwrite64
global sys_statx
global sys_readv, sys_getdents64, sys_stat, sys_fstat, sys_lstat, sys_newfstatat
global sys_access, sys_faccessat, sys_readlink, sys_readlinkat
global sys_mkdir, sys_mkdirat, sys_rmdir, sys_unlink, sys_unlinkat
global sys_rename, sys_renameat, sys_renameat2, sys_link, sys_linkat
global sys_symlink, sys_symlinkat, sys_chdir, sys_fchdir, sys_getcwd
global sys_dup, sys_dup2, sys_dup3, sys_fcntl, sys_truncate, sys_ftruncate
global sys_chmod, sys_fchmod, sys_fchmodat, sys_umask, sys_utimensat

ret_ebadf:
    mov rax, -EBADF
    ret
ret_einval:
    mov rax, -EINVAL
    ret

; inode_type: rdi = inode -> eax = tipo (S_IFMT)
%macro TYPE 2                   ; registro di destinazione (32 bit), inode
    mov %1, [%2 + I_MODE]
    and %1, S_IFMT
%endmacro

; ============================================================================
;  open / close
; ============================================================================
sys_open:                       ; open(path, flags, mode)
    mov rcx, rdx
    mov edx, esi
    mov rsi, rdi
    mov edi, AT_FDCWD
    jmp sys_openat
sys_creat:                      ; creat(path, mode)
    mov rcx, rsi
    mov edx, O_CREAT | O_WRONLY | O_TRUNC
    mov rsi, rdi
    mov edi, AT_FDCWD

; openat(dirfd, path, flags, mode)
sys_openat:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12d, edx               ; flag
    mov r13d, ecx               ; permessi per O_CREAT
    test r12d, O_CREAT
    jz .plain
    mov rdx, upath
    call lookup_parent
    IFERR .out
    mov rbx, rax                ; directory
    mov r14, rdx                ; nome
    mov r15, rcx                ; lunghezza
    mov rsi, rdx
    mov rdx, rcx
    call is_dot
    mov rax, -EISDIR
    jc .out
    mov rdi, rbx
    mov rsi, r14
    mov rdx, r15
    call dir_lookup
    test rax, rax
    jz .create
    test r12d, O_EXCL
    jnz .exist
    TYPE ecx, rax
    cmp ecx, S_IFLNK            ; esiste ed e' un link: va seguito
    jne .have
    test r12d, O_NOFOLLOW
    jnz .eloop
    mov rdi, upath
    mov rsi, rbx
    mov edx, NF_FOLLOW
    call namei
    IFERR .out
    jmp .have
.create:
    mov rdi, rbx                ; creare: serve scrivere nella cartella
    mov esi, 3
    call inode_perm
    IFERR .out
    bts r12, 62                 ; chi crea il file lo apre come vuole
    mov edi, r13d
    and edi, 0o7777
    mov rax, [umask_val]
    not eax
    and edi, eax
    or edi, S_IFREG
    call inode_new
    test rax, rax
    jz .nomem
    mov r13, rax
    mov rdi, rbx
    mov rsi, r14
    mov rdx, r15
    mov rcx, rax
    call dir_add
    test rax, rax
    jz .created
    push rax                    ; -ENOMEM, ma su ext2 anche -ENOSPC, -EROFS...
    mov rdi, r13
    call kfree
    pop rax
    jmp .out
.created:
    mov rax, r13
    jmp .have
.plain:
    mov edx, NF_FOLLOW
    test r12d, O_NOFOLLOW
    jz .resolve
    xor edx, edx
.resolve:
    mov rcx, upath
    call resolve_path
    IFERR .out
.have:
    mov rdi, rax
    call pty_open               ; /dev/ptmx e /dev/tty aprono un altro inode
    IFERR .out
    mov rdi, rax
    call snd_open               ; il PCM di ALSA: uno alla volta
    IFERR .out
    mov rbx, rax                ; inode
    TYPE ecx, rbx
    cmp ecx, S_IFLNK
    je .eloop                   ; O_NOFOLLOW su un link
    bt r12, 62
    jc .allowed
    test r12d, 0x200000         ; O_PATH: solo il nome
    jnz .allowed
    mov edx, r12d               ; permessi: lettura e/o scrittura
    and edx, O_ACCMODE
    mov esi, 4
    test edx, edx
    jz .mask
    mov esi, 2
    cmp edx, O_WRONLY
    je .mask
    mov esi, 6
.mask:
    test r12d, O_TRUNC
    jz .perm
    or esi, 2
.perm:
    mov rdi, rbx
    call inode_perm
    IFERR .out
    TYPE ecx, rbx
.allowed:
    mov edx, r12d
    and edx, O_ACCMODE
    cmp ecx, S_IFDIR
    jne .notdir
    test edx, edx
    jnz .eisdir
    jmp .checked
.notdir:
    test r12d, O_DIRECTORY
    jnz .enotdir
    cmp ecx, S_IFREG
    jne .checked
    test edx, edx
    jz .checked
    mov rdi, rbx                ; aperto in scrittura: disco in sola lettura?
    call ext2_check_write
    IFERR .out
    test r12d, O_TRUNC
    jz .checked
    cmp qword [rbx + I_EINO], 0
    je .trunc_mem
    mov rdi, rbx
    xor esi, esi
    call ext2_truncate
    IFERR .out
    jmp .checked
.trunc_mem:
    cmp qword [rbx + I_DEV], DEV_SHM
    jne .trunc_ram
    mov eax, [rbx + I_MODE]
    and eax, S_IFMT
    cmp eax, S_IFREG
    jne .trunc_ram
    mov rdi, rbx
    xor esi, esi
    call shm_resize
    jmp .checked
.trunc_ram:
    mov qword [rbx + I_SIZE], 0
.checked:
    mov rdi, rbx
    mov esi, r12d
    call file_new
    test rax, rax
    jz .nomem
    mov r13, rax
    mov rdi, rax
    call inh_open               ; inotify: IN_OPEN
    mov esi, r12d
    call pty_opened             ; lo slave di un terminale conta chi lo apre
    mov rax, r13
    cmp qword [rbx + I_DEV], DEV_PROC
    jne .alloc
    TYPE ecx, rbx
    cmp ecx, S_IFREG
    jne .alloc
    mov rdi, rax
    call proc_generate          ; /proc: il contenuto si fotografa adesso
.alloc:
    mov rdi, r13
    xor esi, esi
    call fd_alloc
    IFERR .full
    test r12d, O_CLOEXEC
    jz .out
    mov byte [fd_cloexec + rax], 1
    jmp .out
.full:
    push rax
    mov rdi, r13
    call file_put
    pop rax
    jmp .out
.exist:
    mov rax, -EEXIST
    jmp .out
.eloop:
    mov rax, -ELOOP
    jmp .out
.eisdir:
    mov rax, -EISDIR
    jmp .out
.enotdir:
    mov rax, -ENOTDIR
    jmp .out
.nomem:
    mov rax, -ENOMEM
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

sys_close:
    call fd_get
    test rax, rax
    jz ret_ebadf
    mov qword [fd_table + rdi*8], 0
    mov byte [fd_cloexec + rdi], 0
    mov rdi, rax
    call file_put
    xor eax, eax
    ret

; ============================================================================
;  read / write
; ============================================================================
; vfs_read(fd, buf, count)
vfs_read:
    call fd_get
    test rax, rax
    jz ret_ebadf
    mov r8, rax
    mov ecx, [r8 + F_FLAGS]
    and ecx, O_ACCMODE
    cmp ecx, O_WRONLY
    je ret_ebadf
    mov r9, [r8 + F_INODE]
    TYPE eax, r9
    cmp eax, S_IFDIR
    je .eisdir
    cmp eax, S_IFCHR
    je .dev
    cmp eax, S_IFIFO
    je .pipe
    cmp eax, 0xC000             ; S_IFSOCK
    je .sock
    cmp eax, S_IFBLK
    je .blk
    cmp eax, S_IFREG
    jne ret_einval
    push r9
    call .reg
    pop rdi
    test rax, rax
    jle .acc
    call inh_access             ; inotify: IN_ACCESS
.acc:
    ret
.reg:
    cmp qword [r9 + I_EINO], 0
    jne ext2_read               ; file sul disco: si legge dai blocchi
    cmp qword [r9 + I_DEV], DEV_SHM
    je shm_read
    mov rax, [r8 + F_POS]
    mov rcx, [r9 + I_SIZE]
    mov r10, [r9 + I_DATA]
    cmp qword [r9 + I_DEV], DEV_PROC
    jne .regular
    mov rcx, [r8 + F_LEN]       ; file di /proc: la fotografia fatta all'open
    mov r10, [r8 + F_DATA]
.regular:
    cmp rax, rcx
    jae .zero                   ; fine del file
    sub rcx, rax
    cmp rdx, rcx
    jbe .n
    mov rdx, rcx
.n:
    push r8
    push rdx
    mov rdi, rsi
    mov rsi, r10
    add rsi, rax
    call copy_to_user
    pop rdx
    pop r8
    test rax, rax
    jnz .ret
    add [r8 + F_POS], rdx
    mov rax, rdx
.ret:
    ret
.zero:
    xor eax, eax
    ret
.eisdir:
    mov rax, -EISDIR
    ret
.pipe:
    mov rdi, r8
    jmp pipe_read
.sock:
    mov rdi, r8
    jmp sock_read
.blk:
    mov rdi, r8
    jmp blkdev_read
.dev:
    mov rax, [r9 + I_DEV]
    cmp eax, DEV_CONSOLE
    je .tty
    cmp eax, DEV_ZERO
    je .devzero
    cmp eax, DEV_RANDOM
    je .rand
    mov rdi, r8
    cmp eax, DEV_PTM
    je pty_mread
    cmp eax, DEV_PTS
    je pty_sread
    cmp eax, DEV_EVENTFD
    je efd_read
    cmp eax, DEV_INOTIFY
    je in_read
    xor eax, eax                ; /dev/null: sempre fine file
    ret
.tty:
    xor edi, edi
    jmp tty_read
.rand:
    mov rdi, rsi
    mov rsi, rdx
    xor edx, edx
    jmp sys_getrandom
.devzero:
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13, rdx
    xor ebx, ebx
.zchunk:
    cmp rbx, r13
    jae .zdone
    mov rdx, r13
    sub rdx, rbx
    cmp rdx, 512
    jbe .zn
    mov edx, 512
.zn:
    lea rdi, [r12 + rbx]
    mov rsi, zero_buf
    push rdx
    call copy_to_user
    pop rdx
    test rax, rax
    jnz .zout
    add rbx, rdx
    jmp .zchunk
.zdone:
    mov rax, r13
.zout:
    pop r13
    pop r12
    pop rbx
    ret

; vfs_write(fd, buf, count)
vfs_write:
    call fd_get
    test rax, rax
    jz ret_ebadf
    mov r8, rax
    mov ecx, [r8 + F_FLAGS]
    and ecx, O_ACCMODE
    jz ret_ebadf                ; aperto in sola lettura
    mov r9, [r8 + F_INODE]
    TYPE eax, r9
    cmp eax, S_IFCHR
    je .dev
    cmp eax, S_IFIFO
    je .pipe
    cmp eax, 0xC000             ; S_IFSOCK
    je .sock
    cmp eax, S_IFBLK
    je .blk
    cmp eax, S_IFREG
    jne ret_einval
    cmp qword [r9 + I_EINO], 0
    jne .ext2w
    cmp qword [r9 + I_DEV], DEV_SHM
    je shm_write
    test rdx, rdx
    jz .zero
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, r8                 ; file
    mov r12, r9                 ; inode
    mov r13, rsi                ; buffer utente
    mov r14, rdx                ; byte
    mov r15, [rbx + F_POS]
    test dword [rbx + F_FLAGS], O_APPEND
    jz .pos
    mov r15, [r12 + I_SIZE]
.pos:
    mov rsi, r15
    add rsi, r14
    jc .efbig
    cmp rsi, FILE_MAX
    ja .efbig
    mov rdi, r12
    call file_reserve
    test rax, rax
    jnz .out
    mov rcx, r15                ; scrittura oltre la fine: il buco vale zero
    sub rcx, [r12 + I_SIZE]
    jbe .copy
    mov rdi, [r12 + I_DATA]
    add rdi, [r12 + I_SIZE]
    xor eax, eax
    rep stosb
.copy:
    mov rdi, [r12 + I_DATA]
    add rdi, r15
    mov rsi, r13
    mov rdx, r14
    call copy_from_user
    test rax, rax
    jnz .out
    add r15, r14
    mov [rbx + F_POS], r15
    cmp r15, [r12 + I_SIZE]
    jbe .time
    mov [r12 + I_SIZE], r15
.time:
    call now_sec
    mov [r12 + I_MTIME], rax
    mov rdi, r12
    call inh_file               ; inotify: IN_MODIFY
    mov rax, r14
    jmp .out
.efbig:
    mov rax, -EFBIG
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.ext2w:
    push r9
    call ext2_write
    pop rdi
    test rax, rax
    jle .ext2r
    call inh_file               ; inotify: IN_MODIFY
.ext2r:
    ret
.pipe:
    mov rdi, r8
    jmp pipe_write
.sock:
    mov rdi, r8
    jmp sock_write
.blk:
    mov rdi, r8
    jmp blkdev_write
.dev:
    mov rax, [r9 + I_DEV]
    cmp eax, DEV_CONSOLE
    jne .pty
    mov edi, 1
    jmp tty_write
.pty:
    mov rdi, r8
    cmp eax, DEV_PTM
    je pty_mwrite
    cmp eax, DEV_PTS
    je pty_swrite
    cmp eax, DEV_EVENTFD
    je efd_write
    cmp eax, DEV_DSP
    je dsp_write
.sink:
    mov rax, rdx                ; null, zero, random: accettano tutto
    ret
.zero:
    xor eax, eax
    ret

; readv(fd, iov, iovcnt)
sys_readv:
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
    push rdx
    mov rdi, r12
    call vfs_read
    pop rdx
    test rax, rax
    js .err
    add rbx, rax
    cmp rax, rdx                ; lettura corta: basta cosi'
    jb .done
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

; pread64(fd, buf, count, offset) / pwrite64: non spostano l'offset del file
sys_pread64:
    mov r8, vfs_read
    jmp pio
sys_pwrite64:
    mov r8, vfs_write
pio:
    test rcx, rcx
    js ret_einval
    call fd_get
    test rax, rax
    jz ret_ebadf
    mov r9, [rax + F_INODE]
    TYPE r10d, r9
    cmp r10d, S_IFREG
    je .ok
    mov rax, -ESPIPE
    cmp r10d, S_IFDIR
    jne .ret
    mov rax, -EISDIR
.ret:
    ret
.ok:
    push rbx
    push r12
    mov rbx, rax
    mov r12, [rbx + F_POS]
    mov [rbx + F_POS], rcx
    call r8
    mov [rbx + F_POS], r12
    pop r12
    pop rbx
    ret

; lseek(fd, offset, whence)
sys_lseek:
    call fd_get
    test rax, rax
    jz ret_ebadf
    mov r8, rax
    mov r9, [r8 + F_INODE]
    TYPE eax, r9
    cmp eax, S_IFIFO
    je .espipe
    cmp eax, 0xC000             ; S_IFSOCK
    je .espipe
    cmp eax, S_IFCHR
    jne .seek
    cmp qword [r9 + I_DEV], DEV_CONSOLE
    je .espipe
    xor eax, eax
    ret
.seek:
    mov rax, rsi
    cmp edx, 0                  ; SEEK_SET
    je .set
    mov rax, [r8 + F_POS]
    add rax, rsi
    cmp edx, 1                  ; SEEK_CUR
    je .set
    mov rax, [r9 + I_SIZE]
    add rax, rsi
    cmp edx, 2                  ; SEEK_END
    jne ret_einval
.set:
    test rax, rax
    js ret_einval
    mov [r8 + F_POS], rax
    ret
.espipe:
    mov rax, -ESPIPE
    ret

; ============================================================================
;  getdents64(fd, buf, count): "." e "..", poi le voci della directory.
;  L'offset del file e' l'indice della prossima voce.
; ============================================================================
sys_getdents64:
    call fd_get
    test rax, rax
    jz ret_ebadf
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rbx, rax                ; file
    mov r12, rsi                ; buffer utente
    mov r13, rdx                ; spazio disponibile
    xor r14d, r14d              ; byte scritti
    mov rbp, [rbx + F_INODE]
    TYPE eax, rbp
    cmp eax, S_IFDIR
    mov rax, -ENOTDIR
    jne .out
    mov r15, [rbx + F_POS]
    mov rdi, rbp
    call dir_ready
.next:
    cmp r15, 1
    ja .child
    mov rsi, dot2 + 1           ; indice 0: ".", indice 1: ".."
    mov r9, rbp
    je .dotdot
    jmp .have
.dotdot:
    mov rsi, dot2
    mov r9, [rbp + I_PARENT]
    jmp .have
.child:
    mov rcx, r15
    sub rcx, 2
    mov rdx, [rbp + I_CHILDREN]
.walk:
    test rdx, rdx
    jz .done
    test rcx, rcx
    jz .found
    mov rdx, [rdx + D_NEXT]
    dec rcx
    jmp .walk
.found:
    lea rsi, [rdx + D_NAME]
    mov r9, [rdx + D_INODE]
.have:
    mov rdi, rsi
    call strlen
    lea r10, [rax + 19 + 1 + 7]
    and r10, -8                 ; lunghezza del record, allineata a 8
    lea rcx, [r14 + r10]
    cmp rcx, r13
    jbe .fits
    test r14, r14
    jnz .done
    mov rax, -EINVAL            ; buffer troppo piccolo anche per una voce
    jmp .out
.fits:
    push rsi
    push rax
    mov rdi, dent
    xor eax, eax
    mov ecx, 288 / 8
    rep stosq
    mov rax, [r9 + I_INO]
    mov [dent], rax             ; d_ino
    lea rax, [r15 + 1]
    mov [dent + 8], rax         ; d_off
    mov [dent + 16], r10w       ; d_reclen
    TYPE eax, r9
    shr eax, 12                 ; DT_* = tipo >> 12 (DIR 4, REG 8, LNK 10, CHR 2)
    mov [dent + 18], al
    pop rcx
    pop rsi
    lea rdi, [dent + 19]
    rep movsb
    lea rdi, [r12 + r14]
    mov rsi, dent
    mov rdx, r10
    push r10
    call copy_to_user
    pop r10
    test rax, rax
    jnz .out
    add r14, r10
    inc r15
    jmp .next
.done:
    mov [rbx + F_POS], r15
    mov rax, r14
.out:
    test rax, rax               ; inotify: IN_ACCESS sulla cartella
    jle .o2
    mov rdi, rbp
    call inh_access
.o2:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

section .rodata
dot2:   db "..", 0
section .text

; ============================================================================
;  stat
; ============================================================================
; fill_stat: rdi = inode -> statbuf (struct stat di x86-64, 144 byte)
fill_stat:
    push rdi
    mov rdi, statbuf
    xor eax, eax
    mov ecx, 144 / 8
    rep stosq
    pop rdi
    mov qword [statbuf + 0], 1              ; st_dev
    mov rax, [rdi + I_INO]
    mov [statbuf + 8], rax                  ; st_ino
    mov eax, [rdi + I_NLINK]
    TYPE ecx, rdi
    cmp ecx, S_IFDIR
    jne .nl
    mov eax, 2
.nl:
    mov [statbuf + 16], rax                 ; st_nlink
    mov eax, [rdi + I_MODE]
    mov [statbuf + 24], eax                 ; st_mode
    mov rax, [rdi + I_RDEV]
    mov [statbuf + 40], rax                 ; st_rdev
    xor eax, eax
    cmp ecx, S_IFCHR
    je .size
    mov eax, 4096
    cmp ecx, S_IFDIR
    je .size
    mov rax, [rdi + I_SIZE]
.size:
    mov [statbuf + 48], rax                 ; st_size
    mov qword [statbuf + 56], 4096          ; st_blksize
    add rax, 511
    shr rax, 9
    mov [statbuf + 64], rax                 ; st_blocks
    mov rax, [rdi + I_MTIME]
    mov [statbuf + 72], rax                 ; atime
    mov [statbuf + 88], rax                 ; mtime
    mov [statbuf + 104], rax                ; ctime
    mov eax, [rdi + I_UID]
    mov [statbuf + 28], eax                 ; st_uid
    mov eax, [rdi + I_GID]
    mov [statbuf + 32], eax                 ; st_gid
    cmp qword [rdi + I_EINO], 0
    je .done
    mov rax, [rdi + I_EMNT]                 ; ext2: st_dev = /dev/vdX (254:16*X)
    mov rax, [rax + M_DEV]
    shl eax, 4
    add eax, 0xFE00
    mov [statbuf + 0], rax
    mov eax, [rdi + I_ELINKS]
    mov [statbuf + 16], rax                 ; link veri, anche per le cartelle
    mov rax, [rdi + I_SIZE]
    mov [statbuf + 48], rax
    mov rax, [rdi + I_EBLOCKS]
    mov [statbuf + 64], rax                 ; blocchi davvero occupati
.done:
    ret

; stat_out: rdi = inode, rsi = buffer utente
stat_out:
    push rsi
    call fill_stat
    pop rdi
    mov rsi, statbuf
    mov edx, 144
    jmp copy_to_user

sys_fstat:                      ; fstat(fd, buf)
    call fd_get
    test rax, rax
    jz ret_ebadf
    mov rdi, [rax + F_INODE]
    jmp stat_out

sys_stat:                       ; stat(path, buf)
    xor ecx, ecx
    jmp stat_path
sys_lstat:
    mov ecx, AT_SYMLINK_NOFOLLOW
stat_path:
    mov rdx, rsi
    mov rsi, rdi
    mov edi, AT_FDCWD

; newfstatat(dirfd, path, buf, flags)
sys_newfstatat:
    push r15
    xor r15d, r15d
fstatat_common:
    push rbx
    push r12
    push r13
    push r14
    mov ebx, edi
    mov r12, rsi
    mov r13, rdx
    mov r14d, ecx
    mov rdi, upath
    mov rsi, r12
    call get_user_path
    IFERR .out
    test rax, rax
    jnz .path
    mov rax, -ENOENT
    test r14d, AT_EMPTY_PATH    ; percorso vuoto: stat del dirfd stesso
    jz .out
    mov edi, ebx
    call at_start
    IFERR .out
    jmp .stat
.path:
    mov edi, ebx
    mov rsi, r12
    mov edx, NF_FOLLOW
    test r14d, AT_SYMLINK_NOFOLLOW
    jz .r
    xor edx, edx
.r:
    mov rcx, upath
    call resolve_path
    IFERR .out
.stat:
    mov rdi, rax
    mov rsi, r13
    test r15d, r15d
    jnz .statx
    call stat_out
    jmp .out
.statx:
    call statx_out
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    pop r15
    ret

; statx(dirfd, path, flags, mask, buf): come newfstatat, nel formato nuovo (glibc)
sys_statx:
    mov ecx, edx
    mov rdx, r8
    push r15
    mov r15d, 1
    jmp fstatat_common

; statx_out: rdi = inode, rsi = buffer utente (struct statx, 256 byte)
statx_out:
    push rbx
    mov rbx, rsi
    call fill_stat
    mov rdi, statxbuf
    xor eax, eax
    mov ecx, 256 / 8
    rep stosq
    mov dword [statxbuf + 0], 0x7FF         ; stx_mask: STATX_BASIC_STATS
    mov rax, [statbuf + 56]
    mov [statxbuf + 4], eax                 ; blksize
    mov rax, [statbuf + 16]
    mov [statxbuf + 16], eax                ; nlink
    mov eax, [statbuf + 28]
    mov [statxbuf + 20], eax                ; uid
    mov eax, [statbuf + 32]
    mov [statxbuf + 24], eax                ; gid
    mov eax, [statbuf + 24]
    mov [statxbuf + 28], ax                 ; mode
    mov rax, [statbuf + 8]
    mov [statxbuf + 32], rax                ; ino
    mov rax, [statbuf + 48]
    mov [statxbuf + 40], rax                ; size
    mov rax, [statbuf + 64]
    mov [statxbuf + 48], rax                ; blocks
    mov rax, [statbuf + 72]
    mov [statxbuf + 64], rax                ; atime
    mov rax, [statbuf + 104]
    mov [statxbuf + 96], rax                ; ctime
    mov rax, [statbuf + 88]
    mov [statxbuf + 112], rax               ; mtime
    mov rax, [statbuf + 40]                 ; rdev -> major, minor
    mov ecx, eax
    shr ecx, 8
    and ecx, 0xFFF
    mov [statxbuf + 128], ecx
    movzx ecx, al
    mov [statxbuf + 132], ecx
    mov rax, [statbuf + 0]                  ; dev
    mov ecx, eax
    shr ecx, 8
    and ecx, 0xFFF
    mov [statxbuf + 136], ecx
    movzx ecx, al
    mov [statxbuf + 140], ecx
    mov rdi, rbx
    mov rsi, statxbuf
    mov edx, 256
    call copy_to_user
    pop rbx
    ret

; access(path, mode) / faccessat(dirfd, path, mode, flags)
sys_access:
    mov rdx, rsi
    mov rsi, rdi
    mov edi, AT_FDCWD
sys_faccessat:
    push rbx
    mov ebx, edx
    mov edx, NF_FOLLOW
    mov rcx, upath
    call resolve_path
    IFERR .out
    push rax
    mov rdi, rax
    mov esi, ebx
    and esi, 7
    call inode_perm             ; R_OK, W_OK, X_OK con le regole dei permessi
    mov rcx, rax
    pop rax
    test rcx, rcx
    jz .root_x
    mov rax, rcx
    jmp .out
.root_x:
    test ebx, 1                 ; X_OK: serve almeno un bit di esecuzione
    jz .ok
    TYPE ecx, rax
    cmp ecx, S_IFDIR
    je .ok
    test dword [rax + I_MODE], 0o111
    jnz .ok
    mov rax, -EACCES
    jmp .out
.ok:
    xor eax, eax
.out:
    pop rbx
    ret

; readlink(path, buf, size) / readlinkat(dirfd, path, buf, size)
sys_readlink:
    mov rcx, rdx
    mov rdx, rsi
    mov rsi, rdi
    mov edi, AT_FDCWD
sys_readlinkat:
    push rbx
    push r12
    mov rbx, rdx
    mov r12, rcx
    xor edx, edx
    mov rcx, upath
    call resolve_path
    IFERR .out
    TYPE ecx, rax
    cmp ecx, S_IFLNK
    jne .inval
    test r12d, r12d
    jle .inval
    cmp qword [rax + I_DEV], DEV_PROC   ; /proc/self, /proc/<pid>/exe: si generano ora
    jne .gen
    push rax
    mov rdi, rax
    call proc_self_target
    pop rax
    cmp qword [rax + I_SIZE], 0         ; processo sparito
    je .noent
.gen:
    movsxd rdx, r12d
    cmp rdx, [rax + I_SIZE]
    jbe .n
    mov rdx, [rax + I_SIZE]
.n:
    push rdx
    mov rdi, rbx
    mov rsi, [rax + I_DATA]
    call copy_to_user
    pop rdx
    test rax, rax
    jnz .out
    mov rax, rdx
    jmp .out
.noent:
    mov rax, -ENOENT
    jmp .out
.inval:
    mov rax, -EINVAL
.out:
    pop r12
    pop rbx
    ret

; ============================================================================
;  Creazione e rimozione di nomi
; ============================================================================
; parent_new: edi = dirfd, rsi = percorso -> rax = directory, rdx = nome,
; rcx = lunghezza; errore se il nome e' "."/".." o esiste gia' (-EEXIST)
parent_new:
    push rbx
    push r12
    push r13
    mov rdx, upath
    call lookup_parent
    IFERR .out
    mov rbx, rax
    mov r12, rdx
    mov r13, rcx
    mov rsi, rdx
    mov rdx, rcx
    call is_dot
    jc .exist
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call dir_lookup
    test rax, rax
    jnz .exist
    mov rdi, rbx                ; creare un nome: scrivere nella cartella
    mov esi, 3
    call inode_perm
    IFERR .out
    mov rax, rbx
    mov rdx, r12
    mov rcx, r13
    jmp .out
.exist:
    mov rax, -EEXIST
.out:
    pop r13
    pop r12
    pop rbx
    ret

; add_new: rdi = inode nuovo, rax/rdx/rcx = risultato di parent_new
; -> rax = 0, oppure -ENOMEM (e l'inode viene liberato)
add_new:
    push rbx
    mov rbx, rdi
    mov rdi, rax
    mov rsi, rdx
    mov rdx, rcx
    mov rcx, rbx
    call dir_add
    test rax, rax
    jz .out
    push rax
    cmp qword [rbx + I_CAP], 0
    je .free
    mov rdi, [rbx + I_DATA]
    call kfree
.free:
    mov rdi, rbx
    call kfree
    pop rax
.out:
    pop rbx
    ret

; mknod_user: edi = dirfd, rsi = percorso utente, edx = tipo e permessi
; -> rax = inode nuovo (file, socket) o -errno
global mknod_user, sys_mknod, sys_mknodat
mknod_user:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r14d, edx
    call parent_new
    IFERR .out
    mov rbx, rax
    mov r12, rdx
    mov r13, rcx
    mov rax, [umask_val]
    not eax
    or eax, S_IFMT
    mov edi, r14d
    and edi, eax
    call inode_new
    test rax, rax
    jz .nomem
    mov r15, rax
    mov rdi, rax
    mov rax, rbx
    mov rdx, r12
    mov rcx, r13
    call add_new
    test rax, rax
    jnz .out
    mov rax, r15
    jmp .out
.nomem:
    mov rax, -ENOMEM
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; fallocate(fd, mode, offset, len): modo 0 = "il file arrivi almeno fin qui".
; Lo spazio vero arriva quando si scrive; le altre modalita' non ci sono.
global sys_fallocate
sys_fallocate:
    test esi, esi
    jnz .nosup
    push rbx
    push r12
    lea r12, [rdx + rcx]
    call fd_get
    test rax, rax
    jz .badf
    mov rbx, [rax + F_INODE]
    mov eax, [rbx + I_MODE]
    and eax, S_IFMT
    cmp eax, S_IFREG
    jne .nodev
    xor eax, eax
    cmp r12, [rbx + I_SIZE]
    jbe .out
    mov rdi, rbx
    mov rsi, r12
    call do_truncate
    jmp .out
.nodev:
    mov rax, -ENODEV
    jmp .out
.badf:
    mov rax, -EBADF
.out:
    pop r12
    pop rbx
    ret
.nosup:
    mov rax, -95                ; EOPNOTSUPP
    ret

sys_mknod:                      ; mknod(path, mode, dev)
    mov rdx, rsi
    mov rsi, rdi
    mov edi, AT_FDCWD
sys_mknodat:                    ; mknodat(dirfd, path, mode, dev): file e socket
    mov eax, edx
    and eax, S_IFMT
    jnz .typed
    or edx, S_IFREG
    mov eax, S_IFREG
.typed:
    cmp eax, S_IFREG
    je .go
    cmp eax, S_IFSOCK
    je .go
    mov rax, -EPERM
    ret
.go:
    call mknod_user
    cmp rax, -4095
    jae .ret
    xor eax, eax
.ret:
    ret

sys_mkdir:                      ; mkdir(path, mode)
    mov rdx, rsi
    mov rsi, rdi
    mov edi, AT_FDCWD
sys_mkdirat:                    ; mkdirat(dirfd, path, mode)
    push rbx
    push r12
    push r13
    push r14
    mov r14d, edx
    call parent_new
    IFERR .out
    mov rbx, rax
    mov r12, rdx
    mov r13, rcx
    mov edi, r14d
    and edi, 0o7777
    mov rax, [umask_val]
    not eax
    and edi, eax
    or edi, S_IFDIR
    call inode_new
    test rax, rax
    jz .nomem
    mov [rax + I_PARENT], rbx
    mov rdi, rax
    mov rax, rbx
    mov rdx, r12
    mov rcx, r13
    call add_new
    jmp .out
.nomem:
    mov rax, -ENOMEM
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

sys_symlink:                    ; symlink(target, path)
    mov rdx, rsi
    mov esi, AT_FDCWD
sys_symlinkat:                  ; symlinkat(target, dirfd, path)
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov ebx, esi
    mov r12, rdx
    mov rsi, rdi
    mov rdi, upath2
    call get_user_path
    IFERR .out
    test rax, rax
    jz .noent
    mov r15, rax                ; lunghezza della destinazione
    mov edi, ebx
    mov rsi, r12
    call parent_new
    IFERR .out
    mov rbx, rax
    mov r12, rdx
    mov r13, rcx
    lea rdi, [r15 + 1]
    call kmalloc
    test rax, rax
    jz .nomem
    mov r14, rax
    mov rdi, rax
    mov rsi, upath2
    lea rcx, [r15 + 1]
    rep movsb
    mov edi, S_IFLNK | 0o777
    call inode_new
    test rax, rax
    jz .nomem_data
    mov [rax + I_DATA], r14
    mov [rax + I_SIZE], r15
    lea rcx, [r15 + 1]
    mov [rax + I_CAP], rcx
    mov rdi, rax
    mov rax, rbx
    mov rdx, r12
    mov rcx, r13
    call add_new
    jmp .out
.nomem_data:
    mov rdi, r14
    call kfree
.nomem:
    mov rax, -ENOMEM
    jmp .out
.noent:
    mov rax, -ENOENT
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

sys_link:                       ; link(old, new)
    mov rcx, rsi
    mov rsi, rdi
    mov edi, AT_FDCWD
    mov edx, AT_FDCWD
    xor r8d, r8d
sys_linkat:                     ; linkat(olddirfd, old, newdirfd, new, flags)
    push rbx
    push r12
    push r13
    mov r12d, edx
    mov r13, rcx
    xor edx, edx
    test r8d, AT_SYMLINK_FOLLOW
    jz .r
    mov edx, NF_FOLLOW
.r:
    mov rcx, upath2
    call resolve_path
    IFERR .out
    mov rbx, rax
    TYPE ecx, rbx
    cmp ecx, S_IFDIR
    mov rax, -EPERM             ; niente hard link alle directory
    je .out
    mov edi, r12d
    mov rsi, r13
    call parent_new
    IFERR .out
    mov rdi, rax
    mov rsi, rdx
    mov rdx, rcx
    mov rcx, rbx
    call dir_add
.out:
    pop r13
    pop r12
    pop rbx
    ret

sys_unlink:                     ; unlink(path)
    mov rsi, rdi
    mov edi, AT_FDCWD
    xor edx, edx
    jmp sys_unlinkat
sys_rmdir:                      ; rmdir(path)
    mov rsi, rdi
    mov edi, AT_FDCWD
    mov edx, AT_REMOVEDIR

; unlinkat(dirfd, path, flags)
sys_unlinkat:
    push rbx
    push r12
    push r13
    mov r13d, edx
    mov rdx, upath
    call lookup_parent
    IFERR .out
    mov rbx, rax
    mov r12, rdx
    push rcx
    mov rsi, rdx
    mov rdx, rcx
    call is_dot
    pop rdx
    jc .dot
    mov rdi, rbx
    mov rsi, r12
    call dir_lookup
    test rax, rax
    jz .noent
    mov r12, rcx                ; voce
    push rax
    mov rdi, rbx                ; togliere un nome: scrivere nella cartella
    mov esi, 3
    call inode_perm
    test rax, rax
    jnz .perm_err
    mov rdi, rbx
    mov rsi, [rsp]
    call sticky_check
    test rax, rax
    jz .perm_ok
.perm_err:
    add rsp, 8
    jmp .out
.perm_ok:
    mov rax, [rsp]
    mov rdi, rbx
    mov rsi, rax
    call ext2_check_rm          ; sola lettura, punto di montaggio
    mov rcx, rax
    pop rax
    test rcx, rcx
    jnz .err_rcx
    TYPE edx, rax
    test r13d, AT_REMOVEDIR
    jz .file
    cmp edx, S_IFDIR
    jne .notdir
    mov rdi, rax
    call dir_ready
    cmp qword [rax + I_CHILDREN], 0
    jne .notempty
    jmp .remove
.file:
    cmp edx, S_IFDIR
    je .isdir
.remove:
    mov rdi, rbx
    mov rsi, r12
    call dir_remove
    mov rdi, rax
    call inode_put
    xor eax, eax
    jmp .out
.dot:
    mov rax, -EINVAL
    test r13d, AT_REMOVEDIR
    jnz .out
.isdir:
    mov rax, -EISDIR
    jmp .out
.notdir:
    mov rax, -ENOTDIR
    jmp .out
.notempty:
    mov rax, -ENOTEMPTY
    jmp .out
.err_rcx:
    mov rax, rcx
    jmp .out
.noent:
    mov rax, -ENOENT
.out:
    pop r13
    pop r12
    pop rbx
    ret

; ----------------------------------------------------------------------------
sys_rename:                     ; rename(old, new)
    mov rcx, rsi
    mov rsi, rdi
    mov edi, AT_FDCWD
    mov edx, AT_FDCWD
    xor r8d, r8d
    jmp sys_renameat2
sys_renameat:                   ; renameat(olddirfd, old, newdirfd, new)
    xor r8d, r8d

; renameat2(olddirfd, old, newdirfd, new, flags) - flags: RENAME_NOREPLACE
sys_renameat2:
    test r8d, ~1
    jnz ret_einval
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    push r8                     ; [rsp] = flag
    mov r14d, edx               ; newdirfd
    mov r15, rcx                ; newpath
    mov rdx, upath
    call lookup_parent
    IFERR .out
    mov rbx, rax                ; directory di origine
    mov r13, rcx                ; lunghezza del nome di origine
    mov rsi, rdx
    mov rdx, rcx
    call is_dot
    jc .inval
    mov rdi, name_save          ; il prossimo namei sovrascrivera' i buffer
    mov rcx, r13
    rep movsb
    mov rdi, rbx
    mov rsi, name_save
    mov rdx, r13
    call dir_lookup
    test rax, rax
    jz .noent
    mov rbp, rax                ; inode da spostare
    mov edi, r14d
    mov rsi, r15
    mov rdx, upath2
    call lookup_parent
    IFERR .out
    mov r12, rax                ; directory di destinazione
    mov r14, rdx                ; nome
    mov r15, rcx                ; lunghezza
    mov rsi, rdx
    mov rdx, rcx
    call is_dot
    jc .inval
    mov rdi, rbx                ; permessi: scrivere in tutte e due le cartelle
    mov esi, 3
    call inode_perm
    IFERR .out
    mov rdi, r12
    mov esi, 3
    call inode_perm
    IFERR .out
    mov rdi, rbx
    mov rsi, rbp
    call sticky_check
    IFERR .out
    mov rdi, rbx                ; ext2: stesso disco, scrivibile, non il mount
    mov rsi, rbp
    call ext2_check_rm
    IFERR .out
    mov rdi, r12
    mov rsi, rbp
    call ext2_check_link
    IFERR .out
    TYPE eax, rbp               ; una directory non puo' finire dentro se stessa
    cmp eax, S_IFDIR
    jne .target
    mov rax, r12
.anc:
    cmp rax, rbp
    je .inval
    cmp rax, [root_inode]
    je .target
    mov rax, [rax + I_PARENT]
    jmp .anc
.target:
    mov rdi, r12
    mov rsi, r14
    mov rdx, r15
    call dir_lookup
    test rax, rax
    jz .move
    cmp rax, rbp
    je .ok                      ; stesso file: niente da fare
    test qword [rsp], 1
    jnz .exist
    push rax
    push rcx
    mov rdi, r12
    mov rsi, rax
    call ext2_check_rm
    mov rdx, rax
    pop rcx
    pop rax
    test rdx, rdx
    jnz .err_rdx
    TYPE edx, rax
    TYPE r8d, rbp
    cmp r8d, S_IFDIR
    jne .over_file
    cmp edx, S_IFDIR
    jne .notdir
    mov rdi, rax
    call dir_ready
    cmp qword [rax + I_CHILDREN], 0
    jne .notempty
    jmp .replace
.over_file:
    cmp edx, S_IFDIR
    je .isdir
.replace:
    mov rdi, r12
    mov rsi, rcx
    call dir_remove
    mov rdi, rax
    call inode_put
.move:
    call inh_move_begin         ; inotify: MOVED_FROM, poi MOVED_TO
    mov rdi, rbx
    mov rsi, name_save
    mov rdx, r13
    mov rcx, rbp
    call inh_moved_from
    mov rdi, r12                ; prima il nome nuovo (puo' fallire), poi via il vecchio
    mov rsi, r14
    mov rdx, r15
    mov rcx, rbp
    call dir_add
    test rax, rax
    jz .moved
    call inh_move_abort
    jmp .out
.moved:
    mov rdi, rbx
    mov rsi, name_save
    mov rdx, r13
    call dir_lookup
    mov rdi, rbx
    mov rsi, rcx
    call dir_remove
    mov rdi, rbp
    call inh_move_end           ; inotify: IN_MOVE_SELF
    TYPE eax, rbp
    cmp eax, S_IFDIR
    jne .ok
    mov [rbp + I_PARENT], r12
.ok:
    xor eax, eax
    jmp .out
.inval:
    mov rax, -EINVAL
    jmp .out
.noent:
    mov rax, -ENOENT
    jmp .out
.exist:
    mov rax, -EEXIST
    jmp .out
.notdir:
    mov rax, -ENOTDIR
    jmp .out
.isdir:
    mov rax, -EISDIR
    jmp .out
.notempty:
    mov rax, -ENOTEMPTY
    jmp .out
.err_rdx:
    mov rax, rdx
.out:
    pop r8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ============================================================================
;  Directory corrente
; ============================================================================
sys_chdir:                      ; chdir(path)
    mov rsi, rdi
    mov edi, AT_FDCWD
    mov edx, NF_FOLLOW
    mov rcx, upath
    call resolve_path
    IFERR .out
    jmp chdir_inode
.out:
    ret
sys_fchdir:                     ; fchdir(fd)
    call fd_get
    test rax, rax
    jz ret_ebadf
    mov rax, [rax + F_INODE]
chdir_inode:
    TYPE ecx, rax
    cmp ecx, S_IFDIR
    jne .notdir
    mov rdi, rax
    mov esi, 1
    call inode_perm
    test rax, rax
    jnz .denied
    call set_cwd
    xor eax, eax
    ret
.notdir:
    mov rax, -ENOTDIR
.denied:
    ret

sys_getcwd:                     ; getcwd(buf, size) -> lunghezza con NUL
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    mov rdi, [cwd_inode]
    call build_path
    IFERR .out
    lea rdx, [rax + 1]
    cmp rdx, r12
    ja .range
    push rdx
    mov rdi, rbx
    mov rsi, cwd_buf
    call copy_to_user
    pop rdx
    test rax, rax
    jnz .out
    mov rax, rdx
    jmp .out
.range:
    mov rax, -ERANGE
.out:
    pop r12
    pop rbx
    ret

; ============================================================================
;  File descriptor
; ============================================================================
sys_dup:                        ; dup(fd)
    call fd_get
    test rax, rax
    jz ret_ebadf
    push rax
    mov rdi, rax
    xor esi, esi
    call fd_alloc
    pop rdx
    IFERR .out
    inc qword [rdx + F_REFS]
.out:
    ret

sys_dup2:                       ; dup2(old, new)
    call fd_get
    test rax, rax
    jz ret_ebadf
    xor edx, edx                ; dup2 non ha flag: niente O_CLOEXEC
    cmp rdi, rsi
    jne dup_to
    mov rax, rsi
    ret
sys_dup3:                       ; dup3(old, new, flags)
    cmp rdi, rsi
    je ret_einval
    call fd_get
    test rax, rax
    jz ret_ebadf
; dup_to: rax = file, rsi = fd di destinazione, edx = flag (O_CLOEXEC)
dup_to:
    cmp rsi, FD_MAX
    jae ret_ebadf
    push rbx
    push r12
    push r13
    mov rbx, rax
    mov r12, rsi
    mov r13d, edx
    inc qword [rbx + F_REFS]
    lea rax, [r12 + 1]
    cmp rax, [fd_hi]
    jbe .hi
    mov [fd_hi], rax
.hi:
    mov rdi, [fd_table + r12*8]
    mov [fd_table + r12*8], rbx
    test rdi, rdi
    jz .set
    call file_put
.set:
    xor eax, eax
    test r13d, O_CLOEXEC
    setnz al
    mov [fd_cloexec + r12], al
    mov rax, r12
    pop r13
    pop r12
    pop rbx
    ret

; fcntl(fd, cmd, arg)
sys_fcntl:
    call fd_get
    test rax, rax
    jz ret_ebadf
    cmp esi, 0                  ; F_DUPFD
    je .dupfd
    cmp esi, 1030               ; F_DUPFD_CLOEXEC
    je .dupfd
    cmp esi, 1                  ; F_GETFD
    je .getfd
    cmp esi, 2                  ; F_SETFD
    je .setfd
    cmp esi, 3                  ; F_GETFL
    je .getfl
    cmp esi, 4                  ; F_SETFL
    je .setfl
    cmp esi, 5                  ; F_GETLK: nessun altro tiene un lock
    je .getlk
    cmp esi, 6                  ; F_SETLK
    je .lk_ok
    cmp esi, 7                  ; F_SETLKW
    je .lk_ok
    jmp ret_einval
.getlk:
    sub rsp, 8
    mov word [rsp], 2           ; l_type = F_UNLCK
    mov rdi, rdx
    mov rsi, rsp
    mov edx, 2
    call copy_to_user
    add rsp, 8
    ret
.lk_ok:
    xor eax, eax
    ret
.dupfd:
    cmp rdx, FD_MAX
    jae ret_einval
    push rbx
    push r12
    mov rbx, rax
    mov r12d, esi
    mov rdi, rax
    mov rsi, rdx
    call fd_alloc
    IFERR .dup_out
    inc qword [rbx + F_REFS]
    cmp r12d, 1030
    jne .dup_out
    mov byte [fd_cloexec + rax], 1
.dup_out:
    pop r12
    pop rbx
    ret
.getfd:
    movzx eax, byte [fd_cloexec + rdi]
    ret
.setfd:
    and edx, 1
    mov [fd_cloexec + rdi], dl
    xor eax, eax
    ret
.getfl:
    mov rax, [rax + F_FLAGS]
    and eax, ~O_CLOEXEC
    ret
.setfl:
    mov rcx, [rax + F_FLAGS]
    and ecx, ~(O_APPEND | O_NONBLOCK)
    and edx, O_APPEND | O_NONBLOCK
    or ecx, edx
    mov [rax + F_FLAGS], rcx
    xor eax, eax
    ret

; ============================================================================
;  Dimensione, permessi, umask
; ============================================================================
; do_truncate: rdi = inode, rsi = nuova dimensione
do_truncate:
    TYPE eax, rdi
    cmp eax, S_IFDIR
    je .isdir
    cmp eax, S_IFREG
    jne ret_einval
    test rsi, rsi
    js ret_einval
    cmp qword [rdi + I_EINO], 0
    jne ext2_truncate
    cmp qword [rdi + I_DEV], DEV_SHM
    je shm_resize               ; file a pagine (memfd)
    cmp rsi, FILE_MAX
    ja .fbig
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    cmp r12, [rbx + I_SIZE]
    jbe .set
    call file_reserve           ; si allunga: la parte nuova vale zero
    test rax, rax
    jnz .out
    mov rdi, [rbx + I_DATA]
    add rdi, [rbx + I_SIZE]
    mov rcx, r12
    sub rcx, [rbx + I_SIZE]
    xor eax, eax
    rep stosb
.set:
    mov [rbx + I_SIZE], r12
    call now_sec
    mov [rbx + I_MTIME], rax
    xor eax, eax
.out:
    pop r12
    pop rbx
    ret
.isdir:
    mov rax, -EISDIR
    ret
.fbig:
    mov rax, -EFBIG
    ret

sys_truncate:                   ; truncate(path, length)
    push rbx
    mov rbx, rsi
    mov rsi, rdi
    mov edi, AT_FDCWD
    mov edx, NF_FOLLOW
    mov rcx, upath
    call resolve_path
    IFERR .out
    mov rdi, rax
    mov esi, 2
    call inode_perm
    IFERR .out
    mov rsi, rbx
    call do_truncate
.out:
    pop rbx
    ret

sys_ftruncate:                  ; ftruncate(fd, length)
    call fd_get
    test rax, rax
    jz ret_ebadf
    test dword [rax + F_FLAGS], O_ACCMODE
    jz ret_einval               ; aperto in sola lettura
    mov rdi, [rax + F_INODE]
    jmp do_truncate

sys_chmod:                      ; chmod(path, mode)
    mov rdx, rsi
    mov rsi, rdi
    mov edi, AT_FDCWD
sys_fchmodat:                   ; fchmodat(dirfd, path, mode)
    push rbx
    mov ebx, edx
    mov edx, NF_FOLLOW
    mov rcx, upath
    call resolve_path
    IFERR .out
    mov edx, ebx
    call set_mode
.out:
    pop rbx
    ret
sys_fchmod:                     ; fchmod(fd, mode)
    call fd_get
    test rax, rax
    jz ret_ebadf
    mov rax, [rax + F_INODE]
    mov edx, esi
; set_mode: rax = inode, edx = permessi
set_mode:
    push rax
    push rdx
    mov rdi, rax
    call inode_owner            ; solo root o il proprietario
    test rax, rax
    jz .mine
    add rsp, 16
    ret
.mine:
    call ext2_check_write
    mov rcx, rax
    pop rdx
    pop rax
    test rcx, rcx
    jnz .err
    mov ecx, [rax + I_MODE]
    and ecx, ~0o7777
    and edx, 0o7777
    or ecx, edx
    mov [rax + I_MODE], ecx
    mov rdi, rax
    call inh_attr               ; inotify: IN_ATTRIB
    jmp ext2_dirty              ; ext2: anche sul disco (altrimenti 0)
.err:
    mov rax, rcx
    ret

sys_umask:                      ; umask(mask) -> vecchia maschera
    mov rax, [umask_val]
    and edi, 0o777
    mov [umask_val], rdi
    ret

; ioctl(fd, req, arg): solo i terminali rispondono
vfs_ioctl:
    call fd_get
    test rax, rax
    jz ret_ebadf
    mov r8, rax
    mov rax, [rax + F_INODE]
    TYPE ecx, rax
    cmp ecx, 0xC000             ; S_IFSOCK: FIONREAD, interfacce di rete
    jne .nosock
    mov rdi, r8
    jmp sock_ioctl
.nosock:
    cmp ecx, S_IFCHR
    jne .notty
    mov rcx, [rax + I_DEV]
    sub rcx, DEV_PTM
    cmp rcx, 1
    ja .cons
    mov rdi, r8
    jmp pty_ioctl
.cons:
    cmp qword [rax + I_DEV], DEV_DSP
    jne .cons1
    mov rdi, r8
    jmp dsp_ioctl
.cons1:
    cmp qword [rax + I_DEV], DEV_SNDPCM
    jne .cons3
    mov rdi, r8
    jmp pcm_ioctl
.cons3:
    cmp qword [rax + I_DEV], DEV_SNDCTL
    jne .cons4
    mov rdi, r8
    jmp ctl_ioctl
.cons4:
    cmp qword [rax + I_DEV], DEV_MIXER
    jne .cons5
    mov rdi, r8
    jmp mixer_ioctl
.cons5:
    cmp qword [rax + I_DEV], DEV_INOTIFY
    jne .cons2
    mov rdi, r8
    jmp in_ioctl
.cons2:
    cmp qword [rax + I_DEV], DEV_CONSOLE
    jne .notty
    xor edi, edi
    jmp tty_ioctl
.notty:
    mov rax, -ENOTTY
    ret

; vfs_mmap_file: rdi = fd -> rax = inode del file da copiare nella mappatura,
; 0 per /dev/zero (memoria anonima), oppure -errno
vfs_mmap_file:
    call fd_get
    test rax, rax
    jz ret_ebadf
    mov rcx, [rax + F_FLAGS]
    and ecx, O_ACCMODE
    cmp ecx, O_WRONLY
    je .acces
    mov rax, [rax + F_INODE]
    TYPE ecx, rax
    cmp ecx, S_IFREG
    je .ok
    cmp ecx, S_IFCHR
    jne .nodev
    cmp qword [rax + I_DEV], DEV_SNDPCM
    je .ok                      ; ALSA: buffer, stato e controllo
    cmp qword [rax + I_DEV], DEV_ZERO
    jne .nodev
    xor eax, eax
.ok:
    ret
.acces:
    mov rax, -EACCES
    ret
.nodev:
    mov rax, -ENODEV
    ret

; utimensat(dirfd, path, times, flags): cambia l'ora di modifica. Con path
; NULL agisce sul dirfd (futimens). Il file deve esistere: touch ci conta.
UTIME_NOW  equ (1 << 30) - 1
UTIME_OMIT equ (1 << 30) - 2
extern resolve_path
sys_utimensat:
    push rbx
    push r12
    mov r12, rdx                ; times (o NULL = adesso)
    mov ebx, ecx
    test rsi, rsi
    jnz .path
    call at_start
    IFERR .out
    jmp .have
.path:
    mov edx, NF_FOLLOW
    test ebx, AT_SYMLINK_NOFOLLOW
    jz .r
    xor edx, edx
.r:
    mov rcx, upath
    call resolve_path
    IFERR .out
.have:
    mov rbx, rax
    mov rdi, rax                ; il proprietario, o chi puo' scriverci
    call inode_owner
    test rax, rax
    jz .mine
    mov rdi, rbx
    mov esi, 2
    call inode_perm
    IFERR .out
.mine:
    test r12, r12
    jz .now
    sub rsp, 32
    mov rdi, rsp
    mov rsi, r12
    mov edx, 32
    call copy_from_user
    mov rcx, [rsp + 16]         ; times[1] = modifica
    mov rdx, [rsp + 24]
    add rsp, 32
    test rax, rax
    jnz .out
    cmp rdx, UTIME_OMIT
    je .ok
    cmp rdx, UTIME_NOW
    je .now
    mov [rbx + I_MTIME], rcx
    jmp .ok
.now:
    call now_sec
    mov [rbx + I_MTIME], rax
.ok:
    mov rdi, rbx
    call inh_attr               ; inotify: IN_ATTRIB
    call ext2_dirty
.out:
    pop r12
    pop rbx
    ret

; ============================================================================
;  Proprietari e credenziali
; ============================================================================
global sys_chown, sys_lchown, sys_fchown, sys_fchownat
global sys_getuid, sys_geteuid, sys_getgid, sys_getegid, sys_setuid, sys_setgid
global sys_setreuid, sys_setregid, sys_setresuid, sys_setresgid
global sys_getresuid, sys_getresgid, sys_setfsuid, sys_setfsgid

sys_chown:                      ; chown(path, uid, gid)
    xor r8d, r8d
    jmp chown_path
sys_lchown:
    mov r8d, AT_SYMLINK_NOFOLLOW
chown_path:
    mov ecx, edx
    mov edx, esi
    mov rsi, rdi
    mov edi, AT_FDCWD
    jmp chownat
sys_fchownat:                   ; fchownat(dirfd, path, uid, gid, flags)
chownat:
    push rbx
    push r12
    push r13
    mov r12d, edx
    mov r13d, ecx
    mov ebx, r8d
    push rdi
    push rsi
    mov rdi, upath
    call get_user_path
    pop rsi
    pop rdi
    IFERR .out
    test rax, rax
    jnz .path
    test ebx, AT_EMPTY_PATH
    mov rax, -ENOENT
    jz .out
    call at_start
    IFERR .out
    jmp .have
.path:
    mov edx, NF_FOLLOW
    test ebx, AT_SYMLINK_NOFOLLOW
    jz .r
    xor edx, edx
.r:
    mov rcx, upath
    call resolve_path
    IFERR .out
.have:
    mov edx, r12d
    mov ecx, r13d
    call set_owner
.out:
    pop r13
    pop r12
    pop rbx
    ret

sys_fchown:                     ; fchown(fd, uid, gid)
    call fd_get
    test rax, rax
    jz ret_ebadf
    mov rax, [rax + F_INODE]
    mov ecx, edx
    mov edx, esi

; set_owner: rax = inode, edx = uid, ecx = gid (-1 = non cambiare). Solo root
; (il proprietario puo' solo "confermare" quello che c'e' gia').
set_owner:
    push rbx
    mov rbx, rax
    mov r8, [cur_task]
    mov r8, [r8 + T_LEADER]
    cmp dword [r8 + T_EUID], 0
    je .root
    mov rax, -EPERM
    mov r9d, [r8 + T_EUID]
    cmp r9d, [rbx + I_UID]
    jne .out
    cmp edx, -1
    je .g
    cmp edx, [rbx + I_UID]
    jne .out
.g:
    cmp ecx, -1
    je .root
    cmp ecx, [r8 + T_EGID]
    jne .out
.root:
    push rdx
    push rcx
    mov rdi, rbx
    call ext2_check_write
    pop rcx
    pop rdx
    IFERR .out
    cmp edx, -1
    je .gid
    mov [rbx + I_UID], edx
.gid:
    cmp ecx, -1
    je .write
    mov [rbx + I_GID], ecx
.write:
    mov rdi, rbx
    call inh_attr               ; inotify: IN_ATTRIB
    call ext2_dirty
.out:
    pop rbx
    ret

%macro CRED 0                   ; rcx = credenziali del processo
    mov rcx, [cur_task]
    mov rcx, [rcx + T_LEADER]
%endmacro

sys_getuid:
    CRED
    mov eax, [rcx + T_UID]
    ret
sys_geteuid:
    CRED
    mov eax, [rcx + T_EUID]
    ret
sys_getgid:
    CRED
    mov eax, [rcx + T_GID]
    ret
sys_getegid:
    CRED
    mov eax, [rcx + T_EGID]
    ret

; cred_ok: edi = id voluto, r8 = base dei tre id (reale, effettivo, salvato)
; -> ZF = 1 se un processo non root puo' prenderlo (e' uno dei suoi tre)
cred_ok:
    cmp edi, [r8]
    je .y
    cmp edi, [r8 + 4]
    je .y
    cmp edi, [r8 + 8]
.y:
    ret

sys_setuid:                     ; root: tutti e tre; altrimenti solo l'effettivo
    CRED
    lea r8, [rcx + T_UID]
    jmp set_id
sys_setgid:
    CRED
    lea r8, [rcx + T_GID]
set_id:
    cmp dword [rcx + T_EUID], 0
    jne .user
    mov [r8], edi
    mov [r8 + 4], edi
    mov [r8 + 8], edi
    xor eax, eax
    ret
.user:
    call cred_ok
    jne eperm
    mov [r8 + 4], edi
    xor eax, eax
    ret
eperm:
    mov rax, -EPERM
    ret

sys_setreuid:                   ; setreuid(r, e)
    mov edx, -1
    jmp sys_setresuid
sys_setregid:
    mov edx, -1
    jmp sys_setresgid
sys_setresuid:                  ; setresuid(r, e, s): -1 = lascia com'e'
    CRED
    lea r8, [rcx + T_UID]
    jmp set_res
sys_setresgid:
    CRED
    lea r8, [rcx + T_GID]
set_res:
    mov r9d, [rcx + T_EUID]     ; root puo' tutto
    push rdi
    cmp edi, -1
    je .e
    test r9d, r9d
    jz .e
    call cred_ok
    jne .deny
.e:
    cmp esi, -1
    je .s
    test r9d, r9d
    jz .s
    mov edi, esi
    call cred_ok
    jne .deny
.s:
    cmp edx, -1
    je .apply
    test r9d, r9d
    jz .apply
    mov edi, edx
    call cred_ok
    jne .deny
.apply:
    pop rdi
    cmp edi, -1
    je .ae
    mov [r8], edi
.ae:
    cmp esi, -1
    je .as
    mov [r8 + 4], esi
.as:
    cmp edx, -1
    je .done
    mov [r8 + 8], edx
.done:
    xor eax, eax
    ret
.deny:
    pop rdi
    jmp eperm

sys_getresuid:                  ; getresuid(&r, &e, &s)
    CRED
    lea r8, [rcx + T_UID]
    jmp get_res
sys_getresgid:
    CRED
    lea r8, [rcx + T_GID]
get_res:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, r8
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov rdi, r12
    mov rsi, rbx
    mov edx, 4
    call copy_to_user
    test rax, rax
    jnz .out
    mov rdi, r13
    lea rsi, [rbx + 4]
    mov edx, 4
    call copy_to_user
    test rax, rax
    jnz .out
    mov rdi, r14
    lea rsi, [rbx + 8]
    mov edx, 4
    call copy_to_user
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

sys_setfsuid:                   ; restituisce il valore di prima; fsuid = euid
    CRED
    mov eax, [rcx + T_EUID]
    ret
sys_setfsgid:
    CRED
    mov eax, [rcx + T_EGID]
    ret
