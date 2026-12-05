; =============================================================================
;  Frog OS - vfs.asm
;  Filesystem in RAM (come tmpfs/rootfs di Linux):
;    - all'avvio l'initramfs cpio viene "scompattato" in un albero di inode;
;      i file non vengono copiati: puntano all'archivio e vengono copiati
;      nell'heap solo alla prima scrittura
;    - directory come liste di voci, link simbolici, hard link
;    - /dev con null, zero, console, tty, random, urandom; /tmp
;    - namei: risoluzione dei percorsi con ".", "..", link simbolici (max 8)
;    - file aperti e tabella dei file descriptor del processo
;    - comandi della shell: ls, cat, cd, pwd
; =============================================================================
bits 64
%include "vfs.inc"
%include "smap.inc"

extern kmalloc, kfree, putc, puts, put_dec, put_dec_w, ticks, boot_epoch, pc_purge
extern sock_release, shm_free, shm_pread, pty_release, dsp_release, pcm_release
extern inh_create, inh_delete, inh_close, in_release
extern cpio_entry, skip_root, initrd_phys, pipe_release, proc_init, proc_self_target

; ----------------------------------------------------------------------------
section .bss
global root_inode, cwd_inode, fd_table, fd_cloexec, umask_val, fd_hi
global upath, upath2, statbuf, zero_buf, cwd_buf
root_inode:     resq 1
cwd_inode:      resq 1
saved_cwd:      resq 1
next_ino:       resq 1
umask_val:      resq 1
saved_umask:    resq 1
fd_table:       resq FD_MAX
fd_hi:          resq 1              ; fd_table[fd_hi..] e' tutta a zero
; buffer di lavoro di una chiamata di sistema: salvati da chi dorme sul disco
section .scratch nobits alloc noexec write align=16
upath:          resb PATH_MAX       ; percorsi copiati dallo spazio utente
upath2:         resb PATH_MAX
pbuf_a:         resb PATH_MAX       ; espansione dei link simbolici
pbuf_b:         resb PATH_MAX
cwd_buf:        resb PATH_MAX
statbuf:        resb 144
section .bss
zero_buf:       resb 512            ; resta sempre a zero
frogkey_inode:  resq 1
fd_cloexec:     resb FD_MAX

section .rodata
s_dev:      db "dev", 0
s_tmp:      db "tmp", 0
s_null:     db "dev/null", 0
s_zero:     db "dev/zero", 0
s_console:  db "dev/console", 0
s_tty:      db "dev/tty", 0
s_ptmx:     db "dev/ptmx", 0
s_pts:      db "dev/pts", 0
s_shm:      db "dev/shm", 0
s_random:   db "dev/random", 0
s_urandom:  db "dev/urandom", 0
s_dsp:      db "dev/dsp", 0
s_frogkey:  db "dev/frogkey", 0
s_dot:      db ".", 0
s_bin:      db "/bin/", 0
s_arrow:    db " -> ", 0
s_colon:    db ": ", 0
s_ls:       db "ls: ", 0
s_cat:      db "cat: ", 0
s_cd:       db "cd: ", 0
s_root:     db "/", 0
nl:         db 10, 0

align 8
err_names:
    dq ENOENT, e_noent, EACCES, e_acces, ENOTDIR, e_notdir, EISDIR, e_isdir
    dq ELOOP, e_loop, ENAMETOOLONG, e_toolong, ENOMEM, e_nomem, EEXIST, e_exist
    dq 0, e_other
e_noent:    db "file o cartella inesistente", 10, 0
e_acces:    db "permesso negato", 10, 0
e_notdir:   db "non e' una cartella", 10, 0
e_isdir:    db "e' una cartella", 10, 0
e_loop:     db "troppi link simbolici", 10, 0
e_toolong:  db "nome troppo lungo", 10, 0
e_nomem:    db "memoria esaurita", 10, 0
e_exist:    db "esiste gia'", 10, 0
e_other:    db "errore", 10, 0

; ============================================================================
section .text
global vfs_init, namei, now_sec, strlen, is_dot, mknode_path, frogkey_fire
extern wakeup, poll_chan
global inode_new, inode_put, dir_lookup, dir_add, dir_remove, dir_link_mem, dir_ready
global inode_data, inode_data_done, inode_pread, inode_perm, inode_owner, sticky_check
extern cur_task
%include "task.inc"
extern copy_to_user
extern ext2_pread
extern ext2_load_dir, ext2_link, ext2_unlink, ext2_evict, ext2_slurp
global file_new, file_put, fd_get, fd_alloc, at_start
global get_user_path, lookup_parent, resolve_path, file_reserve, set_cwd, build_path
global exec_lookup
global cmd_ls, cmd_cat, cmd_cd, cmd_pwd, print_errmsg

; now_sec: rax = secondi (dall'avvio, finche' non c'e' l'RTC)
now_sec:                        ; ora Unix: tempi di modifica dei file
    mov rax, [ticks]
    xor edx, edx
    mov ecx, 100
    div rcx
    add rax, [boot_epoch]
    ret

; strlen: rdi -> rax. Non tocca altri registri.
strlen:
    mov rax, rdi
.l:
    cmp byte [rax], 0
    je .d
    inc rax
    jmp .l
.d:
    sub rax, rdi
    ret

; is_dot: rsi = nome, rdx = lunghezza -> CF = 1 se "." o ".."
is_dot:
    cmp rdx, 1
    jne .two
    cmp byte [rsi], '.'
    je .yes
    jmp .no
.two:
    cmp rdx, 2
    jne .no
    cmp word [rsi], '..'
    je .yes
.no:
    clc
    ret
.yes:
    stc
    ret

; ============================================================================
;  Inode e directory
; ============================================================================
; inode_new: edi = mode -> rax = inode azzerato (0 se manca memoria)
inode_new:
    push rbx
    mov ebx, edi
    mov edi, I_SIZEOF
    call kmalloc
    test rax, rax
    jz .out
    mov rdx, rax
    mov rdi, rax
    xor eax, eax
    mov ecx, I_SIZEOF / 8
    rep stosq
    mov [rdx + I_MODE], ebx
    mov rcx, [cur_task]         ; appartiene a chi lo crea
    test rcx, rcx
    jz .root
    mov rcx, [rcx + T_LEADER]
    mov eax, [rcx + T_EUID]
    mov [rdx + I_UID], eax
    mov eax, [rcx + T_EGID]
    mov [rdx + I_GID], eax
.root:
    inc qword [next_ino]
    mov rax, [next_ino]
    mov [rdx + I_INO], rax
    push rdx
    call now_sec
    pop rdx
    mov [rdx + I_MTIME], rax
    mov rax, rdx
.out:
    pop rbx
    ret

; inode_perm: rdi = inode, esi = accesso chiesto (4 lettura, 2 scrittura,
; 1 esecuzione/attraversamento) -> rax = 0 o -EACCES, con le regole Unix:
; root passa sempre; altrimenti contano i bit del proprietario, del gruppo o
; degli altri. Non tocca altri registri.
inode_perm:
    push rcx
    push rdx
    mov rcx, [cur_task]
    test rcx, rcx               ; all'avvio, prima dei processi: tutto permesso
    jz .ok
    mov rcx, [rcx + T_LEADER]
    mov edx, [rcx + T_EUID]
    test edx, edx
    jz .ok
    mov eax, [rdi + I_MODE]
    cmp edx, [rdi + I_UID]
    jne .group
    shr eax, 6
    jmp .check
.group:
    mov edx, [rcx + T_EGID]
    cmp edx, [rdi + I_GID]
    jne .check
    shr eax, 3
.check:
    and eax, esi
    and eax, 7
    cmp eax, esi
    jne .deny
.ok:
    xor eax, eax
    pop rdx
    pop rcx
    ret
.deny:
    mov rax, -EACCES
    pop rdx
    pop rcx
    ret

; inode_owner: rdi = inode -> rax = 0 se chi chiama e' root o il proprietario,
; altrimenti -EPERM (chmod, utimes...)
inode_owner:
    push rcx
    mov rcx, [cur_task]
    mov rcx, [rcx + T_LEADER]
    mov eax, [rcx + T_EUID]
    test eax, eax
    jz .ok
    cmp eax, [rdi + I_UID]
    je .ok
    mov rax, -EPERM
    pop rcx
    ret
.ok:
    xor eax, eax
    pop rcx
    ret

; sticky_check: rdi = cartella, rsi = inode da togliere o rinominare -> 0 o
; -EPERM: in una cartella con lo sticky bit (/tmp) si tocca solo il proprio
sticky_check:
    xor eax, eax
    test dword [rdi + I_MODE], 0o1000
    jz .out
    push rcx
    mov rcx, [cur_task]
    mov rcx, [rcx + T_LEADER]
    mov ecx, [rcx + T_EUID]
    test ecx, ecx
    jz .ok
    cmp ecx, [rsi + I_UID]
    je .ok
    cmp ecx, [rdi + I_UID]
    je .ok
    mov rax, -EPERM
.ok:
    pop rcx
.out:
    ret

; inode_put: rdi = inode. Lo libera se nessun nome e nessun file aperto lo usa.
inode_put:
    cmp dword [rdi + I_NLINK], 0
    jne .keep
    cmp qword [rdi + I_REFS], 0
    jne .keep
    cmp rdi, [root_inode]
    je .keep
    call pc_purge               ; le sue pagine mappate (l'indirizzo si riusa)
    cmp qword [rdi + I_EINO], 0
    je .mem
    push rdi
    call ext2_evict             ; ext2: senza link sul disco sparisce anche li'
    pop rdi
.mem:
    cmp qword [rdi + I_DEV], DEV_SHM
    jne .plain
    mov eax, [rdi + I_MODE]
    and eax, S_IFMT
    cmp eax, S_IFREG
    jne .plain
    push rdi
    call shm_free               ; file a pagine: prima le pagine
    pop rdi
.plain:
    push rdi
    cmp qword [rdi + I_CAP], 0
    je .nodata
    mov rdi, [rdi + I_DATA]
    call kfree
.nodata:
    pop rdi
    jmp kfree
.keep:
    ret

; dir_lookup: rdi = directory, rsi = nome, rdx = lunghezza
; -> rax = inode (0 se non c'e'), rcx = voce
dir_lookup:
    call dir_ready
    mov r9, [rdi + I_CHILDREN]
.entry:
    test r9, r9
    jz .none
    lea r10, [r9 + D_NAME]
    xor r11d, r11d
.cmp:
    cmp r11, rdx
    je .end
    mov al, [r10 + r11]
    cmp al, [rsi + r11]
    jne .next
    inc r11
    jmp .cmp
.end:
    cmp byte [r10 + rdx], 0
    jne .next
    mov rax, [r9 + D_INODE]
    mov rcx, r9
    ret
.next:
    mov r9, [r9 + D_NEXT]
    jmp .entry
.none:
    xor eax, eax
    ret

; dir_ready: rdi = inode. Una cartella ext2 non ancora letta viene caricata
; dal disco. Non tocca nessun registro.
dir_ready:
    cmp qword [rdi + I_EINO], 0
    jne .ext2
    ret
.ext2:
    test dword [rdi + I_EFLAGS], EF_LOADED
    jnz .r
    push rax
    mov eax, [rdi + I_MODE]
    and eax, S_IFMT
    cmp eax, S_IFDIR
    jne .not
    push rcx
    push rdx
    push rsi
    push rdi
    push r8
    push r9
    push r10
    push r11
    call ext2_load_dir
    pop r11
    pop r10
    pop r9
    pop r8
    pop rdi
    pop rsi
    pop rdx
    pop rcx
.not:
    pop rax
.r:
    ret

; dir_add: rdi = directory, rsi = nome, rdx = lunghezza, rcx = inode
; -> rax = 0 o -errno. Su una cartella ext2 la voce va prima sul disco
; (l'inode, se nuovo, viene creato li'); poi in RAM.
dir_add:
    push rdi
    push rsi
    push rdx
    push rcx
    call .add
    pop rcx
    pop rdx
    pop rsi
    pop rdi
    test rax, rax
    jnz .r
    jmp inh_create              ; inotify: IN_CREATE / IN_MOVED_TO (rax resta 0)
.r: ret
.add:
    cmp qword [rdi + I_EINO], 0
    jne .ext2
    cmp qword [rcx + I_EINO], 0
    je dir_link_mem
    mov rax, -EXDEV             ; un file ext2 non puo' finire nella RAM
    ret
.ext2:
    push rdi
    push rsi
    push rdx
    push rcx
    call ext2_link
    pop rcx
    pop rdx
    pop rsi
    pop rdi
    test rax, rax
    jz dir_link_mem
    ret

; dir_link_mem: come dir_add, ma solo nel VFS in RAM
dir_link_mem:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    lea rdi, [r13 + D_NAME + 1]
    call kmalloc
    test rax, rax
    jz .nomem
    mov qword [rax + D_NEXT], 0
    mov [rax + D_INODE], r14
    lea rdi, [rax + D_NAME]
    mov rsi, r12
    mov rcx, r13
    rep movsb
    mov byte [rdi], 0
    lea rcx, [rbx + I_CHILDREN]
.tail:
    mov rdx, [rcx]
    test rdx, rdx
    jz .link
    mov rcx, rdx
    jmp .tail
.link:
    mov [rcx], rax
    inc dword [r14 + I_NLINK]
    call now_sec
    mov [rbx + I_MTIME], rax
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

; dir_remove: rdi = directory, rsi = voce -> rax = inode (nlink gia' calato)
dir_remove:
    call inh_delete             ; inotify: IN_DELETE / IN_MOVED_FROM (/ DELETE_SELF)
    cmp qword [rdi + I_EINO], 0
    je dir_unlink_mem
    push rdi
    push rsi
    call ext2_unlink            ; la voce sparisce prima dal disco
    pop rsi
    pop rdi
dir_unlink_mem:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    lea rcx, [rbx + I_CHILDREN]
.find:
    mov rdx, [rcx]
    cmp rdx, r12
    je .found
    mov rcx, rdx
    jmp .find
.found:
    mov rdx, [r12 + D_NEXT]
    mov [rcx], rdx
    mov rax, [r12 + D_INODE]
    dec dword [rax + I_NLINK]
    push rax
    mov rdi, r12
    call kfree
    call now_sec
    mov [rbx + I_MTIME], rax
    pop rax
    pop r12
    pop rbx
    ret

; inode_data: rdi = inode di un file -> rax = contenuto intero in memoria
; (o -errno). Per ext2 e' una copia letta dal disco: va restituita con
; inode_data_done. Serve a execve, mmap e cat della shell del kernel.
inode_data:
    cmp qword [rdi + I_EINO], 0
    jne ext2_slurp
    cmp qword [rdi + I_DEV], DEV_SHM
    jne .ram
    mov rax, -EACCES            ; file a pagine: niente contenuto contiguo
    ret
.ram:
    mov rax, [rdi + I_DATA]
    test rax, rax
    jnz .out
    mov rax, zero_buf           ; file vuoto
.out:
    ret

; inode_pread: rdi = inode di un file, rsi = destinazione utente, rdx = offset,
; rcx = byte (dentro il file) -> rax = 0 / -errno. Per mmap.
inode_pread:
    cmp qword [rdi + I_EINO], 0
    jne ext2_pread
    cmp qword [rdi + I_DEV], DEV_SHM
    je shm_pread
    mov rax, [rdi + I_DATA]
    lea rax, [rax + rdx]
    mov rdi, rsi
    mov rsi, rax
    mov rdx, rcx
    jmp copy_to_user

; inode_data_done: rdi = inode, rsi = puntatore restituito da inode_data
inode_data_done:
    cmp qword [rdi + I_EINO], 0
    je .out
    mov rdi, rsi
    jmp kfree
.out:
    ret

; ============================================================================
;  File aperti e file descriptor
; ============================================================================
; file_new: rdi = inode, esi = flag -> rax = file (0 se manca memoria)
file_new:
    push rbx
    push r12
    mov rbx, rdi
    mov r12d, esi
    mov edi, F_SIZEOF
    call kmalloc
    test rax, rax
    jz .out
    mov [rax + F_INODE], rbx
    mov qword [rax + F_POS], 0
    mov qword [rax + F_DATA], 0
    mov qword [rax + F_LEN], 0
    mov [rax + F_FLAGS], r12
    mov qword [rax + F_REFS], 1
    inc qword [rbx + I_REFS]
.out:
    pop r12
    pop rbx
    ret

; file_put: rdi = file. All'ultimo riferimento chiude davvero.
file_put:
    dec qword [rdi + F_REFS]
    jnz .out
    call inh_close              ; inotify: IN_CLOSE_WRITE / IN_CLOSE_NOWRITE
    mov rax, [rdi + F_INODE]
    mov ecx, [rax + I_MODE]
    and ecx, S_IFMT
    cmp ecx, 0xC000             ; S_IFSOCK
    jne .notsock
    push rdi
    call sock_release           ; il socket si chiude (il TCP finisce da solo)
    pop rdi
    jmp .close
.notsock:
    cmp ecx, S_IFIFO
    jne .notpipe
    push rdi
    call pipe_release           ; un estremo di una pipe si chiude
    pop rdi
    jmp .close
.notpipe:
    cmp ecx, S_IFCHR
    jne .close
    cmp qword [rax + I_DEV], DEV_DSP
    jne .notdsp
    push rdi
    call dsp_release            ; /dev/dsp: cio' che resta nel buffer si suona
    pop rdi
    jmp .close
.notdsp:
    cmp qword [rax + I_DEV], DEV_SNDPCM
    jne .notpcm
    push rdi
    call pcm_release            ; ALSA: la scheda si ferma e torna a OSS
    pop rdi
    jmp .close
.notpcm:
    cmp qword [rax + I_DEV], DEV_INOTIFY
    jne .notin
    push rdi
    call in_release             ; inotify: via le sorveglianze e la coda
    pop rdi
    jmp .close
.notin:
    mov rcx, [rax + I_DEV]
    sub rcx, DEV_PTM
    cmp rcx, 1                  ; DEV_PTM o DEV_PTS: un capo di un terminale
    ja .close
    push rdi
    call pty_release
    pop rdi
.close:
    push rdi
    mov rdi, [rdi + F_DATA]     ; contenuto generato da /proc
    test rdi, rdi
    jz .nodata
    call kfree
.nodata:
    pop rdi
    push qword [rdi + F_INODE]
    call kfree
    pop rdi
    dec qword [rdi + I_REFS]
    jmp inode_put
.out:
    ret

; fd_get: rdi = fd -> rax = file o 0. Non tocca rdi.
fd_get:
    xor eax, eax
    cmp rdi, FD_MAX
    jae .out
    mov rax, [fd_table + rdi*8]
.out:
    ret

; fd_alloc: rdi = file, rsi = fd minimo -> rax = fd o -EMFILE
fd_alloc:
    mov rax, rsi
.scan:
    cmp rax, FD_MAX
    jae .full
    cmp qword [fd_table + rax*8], 0
    je .take
    inc rax
    jmp .scan
.take:
    mov [fd_table + rax*8], rdi
    mov byte [fd_cloexec + rax], 0
    cmp rax, [fd_hi]
    jb .ret
    lea rsi, [rax + 1]
    mov [fd_hi], rsi
.ret:
    ret
.full:
    mov rax, -EMFILE
    ret

; at_start: edi = dirfd -> rax = inode da cui partono i percorsi relativi
at_start:
    cmp edi, AT_FDCWD
    je .cwd
    mov edi, edi
    call fd_get
    test rax, rax
    jz .badf
    mov rax, [rax + F_INODE]
    ret
.cwd:
    mov rax, [cwd_inode]
    ret
.badf:
    mov rax, -EBADF
    ret

; set_cwd: rdi = inode di una directory
set_cwd:
    inc qword [rdi + I_REFS]
    xchg rdi, [cwd_inode]
    dec qword [rdi + I_REFS]
    jmp inode_put

; ============================================================================
;  Percorsi
; ============================================================================
extern uaccess_fixup
USER_TOP equ 0x0000800000000000

; get_user_path: rdi = buffer del kernel (PATH_MAX), rsi = stringa utente
; -> rax = lunghezza, -EFAULT o -ENAMETOOLONG
get_user_path:
    xor ecx, ecx
    mov r8, USER_TOP
    mov qword [uaccess_fixup], .fault
    STAC
.c:
    cmp rcx, PATH_MAX
    jae .long
    lea rax, [rsi + rcx]
    cmp rax, r8
    jae .bad
    mov al, [rsi + rcx]
    mov [rdi + rcx], al
    test al, al
    jz .done
    inc rcx
    jmp .c
.done:
    CLAC
    mov qword [uaccess_fixup], 0
    mov rax, rcx
    ret
.long:
    CLAC
    mov qword [uaccess_fixup], 0
    mov rax, -ENAMETOOLONG
    ret
.bad:
    mov qword [uaccess_fixup], 0
.fault:
    CLAC
    mov rax, -EFAULT
    ret

; resolve_path: edi = dirfd, rsi = percorso utente, edx = flag namei,
; rcx = buffer -> rax = inode o -errno (percorso vuoto: -ENOENT)
resolve_path:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rsi
    mov r13d, edx
    mov r14, rcx
    call at_start
    IFERR .out
    mov rbx, rax
    mov rdi, r14
    mov rsi, r12
    call get_user_path
    IFERR .out
    test rax, rax
    mov rax, -ENOENT
    jz .out
    mov rdi, r14
    mov rsi, rbx
    mov edx, r13d
    call namei
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; lookup_parent: edi = dirfd, rsi = percorso utente, rdx = buffer
; -> rax = directory, rdx = ultimo nome, rcx = lunghezza (o rax = -errno)
lookup_parent:
    mov rcx, rdx
    mov edx, NF_PARENT | NF_FOLLOW
    jmp resolve_path

; namei: rdi = percorso (kernel), rsi = directory di partenza, edx = flag
; -> rax = inode (con NF_PARENT: directory, rdx = nome, rcx = lunghezza)
namei:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r13, rdi
    mov r12, rsi
    mov r14d, edx
    xor r15d, r15d              ; link seguiti
    mov rbp, pbuf_a             ; buffer libero per la prossima espansione
.restart:
    cmp byte [r13], '/'
    jne .comp
    mov r12, [root_inode]
.comp:
    cmp byte [r13], '/'
    jne .start
    inc r13
    jmp .comp
.start:
    cmp byte [r13], 0
    je .end_path
    mov rbx, r13                ; inizio del componente
.scan:
    mov al, [r13]
    test al, al
    jz .scanned
    cmp al, '/'
    je .scanned
    inc r13
    jmp .scan
.scanned:
    mov rcx, r13
    sub rcx, rbx                ; lunghezza
    mov rdi, r13
.trail:
    cmp byte [rdi], '/'
    jne .trail_done
    inc rdi
    jmp .trail
.trail_done:
    xor r8d, r8d
    cmp byte [rdi], 0
    sete r8b                    ; r8 = ultimo componente?
    mov eax, [r12 + I_MODE]
    and eax, S_IFMT
    cmp eax, S_IFDIR
    jne .enotdir
    mov rdi, r12                ; per attraversare una cartella serve "x"
    mov esi, 1
    call inode_perm
    test rax, rax
    jnz .out
    cmp rcx, 255
    ja .toolong
    test r14d, NF_PARENT
    jz .walk
    test r8d, r8d
    jz .walk
    mov rax, r12
    mov rdx, rbx
    jmp .out
.walk:
    cmp rcx, 1
    jne .dotdot
    cmp byte [rbx], '.'
    je .comp
.dotdot:
    cmp rcx, 2
    jne .lookup
    cmp word [rbx], '..'
    jne .lookup
    mov r12, [r12 + I_PARENT]
    jmp .comp
.lookup:
    push r8
    mov rdi, r12
    mov rsi, rbx
    mov rdx, rcx
    call dir_lookup
    pop r8
    test rax, rax
    jz .enoent
    mov edx, [rax + I_MODE]
    and edx, S_IFMT
    cmp edx, S_IFLNK
    jne .advance
    test r8d, r8d
    jz .follow                  ; link in mezzo al percorso: sempre seguito
    test r14d, NF_FOLLOW
    jz .advance
.follow:
    inc r15d
    cmp r15d, 8
    ja .eloop
    mov r9, rax
    cmp qword [r9 + I_DEV], DEV_PROC    ; /proc/self: destinazione = pid attuale
    jne .static_link
    mov rdi, r9
    call proc_self_target
.static_link:
    mov rdi, r13
    call strlen
    mov r10, rax                ; lunghezza del resto del percorso
    mov r11, [r9 + I_SIZE]      ; lunghezza della destinazione
    test r11, r11
    jz .enoent
    lea rax, [r11 + r10 + 1]
    cmp rax, PATH_MAX - 1
    ja .toolong
    mov rdi, rbp                ; nuovo percorso = destinazione + "/" + resto
    mov rsi, [r9 + I_DATA]
    mov rcx, r11
    rep movsb
    mov byte [rdi], '/'
    inc rdi
    mov rsi, r13
    lea rcx, [r10 + 1]
    rep movsb
    mov r13, rbp
    mov rax, pbuf_a             ; alterna i due buffer: il resto sta sempre
    cmp rbp, rax                ; nell'altro
    jne .use_a
    mov rbp, pbuf_b
    jmp .restart
.use_a:
    mov rbp, rax
    jmp .restart                ; destinazione relativa: si riparte da r12
.advance:
    mov r12, rax
    jmp .comp
.end_path:
    mov rax, r12
    test r14d, NF_PARENT
    jz .out
    mov rax, -EEXIST            ; "/" o percorso che finisce con "." / ".."
    jmp .out
.enotdir:
    mov rax, -ENOTDIR
    jmp .out
.toolong:
    mov rax, -ENAMETOOLONG
    jmp .out
.enoent:
    mov rax, -ENOENT
    jmp .out
.eloop:
    mov rax, -ELOOP
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; build_path: rdi = inode di una directory -> rax = lunghezza del percorso
; assoluto scritto in cwd_buf (con NUL), o -ENOENT se e' stata rimossa
build_path:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    lea r12, [cwd_buf + PATH_MAX - 1]
    mov byte [r12], 0
    cmp rbx, [root_inode]
    jne .up
    dec r12
    mov byte [r12], '/'
    jmp .copy
.up:
    cmp rbx, [root_inode]
    je .copy
    mov r13, [rbx + I_PARENT]
    mov rcx, [r13 + I_CHILDREN] ; il nome di rbx dentro il genitore
.find:
    test rcx, rcx
    jz .gone
    cmp [rcx + D_INODE], rbx
    je .found
    mov rcx, [rcx + D_NEXT]
    jmp .find
.found:
    lea rdi, [rcx + D_NAME]
    call strlen
    lea rdx, [rax + 1]
    mov r8, r12
    sub r8, cwd_buf
    cmp rdx, r8
    jae .range
    sub r12, rax
    lea rsi, [rcx + D_NAME]
    mov rdi, r12
    mov rcx, rax
    rep movsb
    dec r12
    mov byte [r12], '/'
    mov rbx, r13
    jmp .up
.copy:                          ; sposta la stringa all'inizio di cwd_buf
    mov rsi, r12
    mov rdi, cwd_buf
.cp:
    lodsb
    stosb
    test al, al
    jnz .cp
    mov rax, rdi
    sub rax, cwd_buf + 1
    jmp .out
.gone:
    mov rax, -ENOENT
    jmp .out
.range:
    mov rax, -ERANGE
.out:
    pop r13
    pop r12
    pop rbx
    ret

; file_reserve: rdi = inode di un file, rsi = byte necessari -> rax = 0 o -ENOMEM
; Alla prima scrittura un file dell'initramfs viene copiato nell'heap.
file_reserve:
    mov rax, [rdi + I_CAP]
    test rax, rax
    jz .grow
    cmp rax, rsi
    jae .ok
.grow:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi                ; nuova capacita' = max(richiesta, size, 2*cap, 256)
    mov rax, [rbx + I_SIZE]
    cmp r12, rax
    jae .a
    mov r12, rax
.a:
    mov rax, [rbx + I_CAP]
    shl rax, 1
    cmp r12, rax
    jae .b
    mov r12, rax
.b:
    cmp r12, 256
    jae .c
    mov r12d, 256
.c:
    mov rdi, r12
    call kmalloc
    test rax, rax
    jz .nomem
    mov r13, rax
    mov rdi, rax
    mov rsi, [rbx + I_DATA]
    mov rcx, [rbx + I_SIZE]
    rep movsb
    mov rcx, r12
    sub rcx, [rbx + I_SIZE]
    xor eax, eax
    rep stosb
    cmp qword [rbx + I_CAP], 0
    je .set
    mov rdi, [rbx + I_DATA]
    call kfree
.set:
    mov [rbx + I_DATA], r13
    mov [rbx + I_CAP], r12
    xor eax, eax
    jmp .out
.nomem:
    mov rax, -ENOMEM
.out:
    pop r13
    pop r12
    pop rbx
    ret
.ok:
    xor eax, eax
    ret

; ============================================================================
;  Costruzione dell'albero all'avvio
; ============================================================================
; mknode_path: rdi = percorso relativo alla radice, esi = mode,
;   rdx = dati (file/link) o tipo di dispositivo, rcx = dimensione o rdev.
; Crea le directory intermedie mancanti, come "mkdir -p".
mknode_path:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r13d, esi
    mov r14, rdx
    mov r15, rcx
    mov r12, [root_inode]
.comp:
    cmp byte [rbx], '/'
    jne .start
    inc rbx
    jmp .comp
.start:
    cmp byte [rbx], 0
    je .out
    mov rbp, rbx
.scan:
    mov al, [rbx]
    test al, al
    jz .scanned
    cmp al, '/'
    je .scanned
    inc rbx
    jmp .scan
.scanned:
    mov rdx, rbx
    sub rdx, rbp                ; lunghezza
    mov rdi, rbx
.trail:
    cmp byte [rdi], '/'
    jne .trail_done
    inc rdi
    jmp .trail
.trail_done:
    cmp byte [rdi], 0
    je .last
    ; directory intermedia
    push rdx
    mov rdi, r12
    mov rsi, rbp
    call dir_lookup
    pop rdx
    test rax, rax
    jnz .descend
    mov edi, S_IFDIR | 0o755
    call new_child
    test rax, rax
    jz .out
.descend:
    mov ecx, [rax + I_MODE]
    and ecx, S_IFMT
    cmp ecx, S_IFDIR
    jne .out
    mov r12, rax
    jmp .comp
.last:
    push rdx
    mov rdi, r12
    mov rsi, rbp
    call dir_lookup
    pop rdx
    test rax, rax
    jz .create
    mov ecx, [rax + I_MODE]     ; gia' creata come intermedia: aggiorna i permessi
    and ecx, S_IFMT
    cmp ecx, S_IFDIR
    jne .out
    mov [rax + I_MODE], r13d
    jmp .out
.create:
    mov edi, r13d
    call new_child
    test rax, rax
    jz .out
    mov ecx, r13d
    and ecx, S_IFMT
    cmp ecx, S_IFREG
    je .reg
    cmp ecx, S_IFLNK
    je .lnk
    cmp ecx, S_IFBLK
    je .dev
    cmp ecx, S_IFCHR
    jne .out
.dev:
    mov [rax + I_DEV], r14
    mov [rax + I_RDEV], r15
    jmp .out
.reg:
    mov [rax + I_DATA], r14     ; punta all'initramfs: nessuna copia
    mov [rax + I_SIZE], r15
    jmp .out
.lnk:
    push rax
    lea rdi, [r15 + 1]
    call kmalloc
    mov rdx, rax
    pop rax
    test rdx, rdx
    jz .out
    mov [rax + I_DATA], rdx
    mov [rax + I_SIZE], r15
    lea rcx, [r15 + 1]
    mov [rax + I_CAP], rcx
    mov rdi, rdx
    mov rsi, r14
    mov rcx, r15
    rep movsb
    mov byte [rdi], 0
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; new_child (per mknode_path): edi = mode, r12 = directory, rbp = nome,
; rdx = lunghezza -> rax = nuovo inode gia' collegato (0 se errore)
new_child:
    push rdx
    call inode_new
    pop rdx
    test rax, rax
    jz .out
    mov [rax + I_PARENT], r12
    push rax
    mov rdi, r12
    mov rsi, rbp
    mov rcx, rax
    call dir_add
    pop rcx
    test rax, rax
    jnz .fail
    mov rax, rcx
.out:
    ret
.fail:
    mov rdi, rcx
    call kfree
    xor eax, eax
    ret

vfs_init:
    push rbx
    push r12
    push r13
    push r14
    mov edi, S_IFDIR | 0o755
    call inode_new
    mov [root_inode], rax
    mov [rax + I_PARENT], rax   ; ".." della radice e' la radice stessa
    mov dword [rax + I_NLINK], 1
    mov [cwd_inode], rax
    inc qword [rax + I_REFS]
    mov qword [umask_val], 0o22

    mov rbx, [initrd_phys]
    test rbx, rbx
    jz .devs
    mov rax, HHDM
    add rbx, rax
.entry:
    mov rsi, rbx
    call cpio_entry
    jc .devs
    mov rbx, r9
    mov r12, rdx                ; dati
    mov r13, rcx                ; dimensione
    mov r14d, r8d               ; mode
    mov rsi, rax
    call skip_root
    cmp byte [rsi], 0
    je .entry
    mov rdi, rsi
    mov esi, r14d
    mov rdx, r12
    mov rcx, r13
    call mknode_path
    jmp .entry

.devs:
%macro MKNODE 4
    mov rdi, %1
    mov esi, %2
    mov edx, %3
    mov ecx, %4
    call mknode_path
%endmacro
    MKNODE s_dev, S_IFDIR | 0o755, 0, 0
    MKNODE s_tmp, S_IFDIR | 0o1777, 0, 0
    MKNODE s_null, S_IFCHR | 0o666, DEV_NULL, 0x103
    MKNODE s_zero, S_IFCHR | 0o666, DEV_ZERO, 0x105
    MKNODE s_random, S_IFCHR | 0o666, DEV_RANDOM, 0x108
    MKNODE s_urandom, S_IFCHR | 0o666, DEV_RANDOM, 0x109
    MKNODE s_dsp, S_IFCHR | 0o666, DEV_DSP, 0x0E03
    MKNODE s_console, S_IFCHR | 0o600, DEV_CONSOLE, 0x501
    MKNODE s_tty, S_IFCHR | 0o666, DEV_CONSOLE, 0x500
    MKNODE s_ptmx, S_IFCHR | 0o666, DEV_PTMX, 0x502
    ; /dev/frogkey: i tasti globali del compositore (Super da solo), letti come un eventfd
    MKNODE s_frogkey, S_IFCHR | 0o644, DEV_EVENTFD, 0
    mov [frogkey_inode], rax
    MKNODE s_pts, S_IFDIR | 0o755, 0, 0
    MKNODE s_shm, S_IFDIR | 0o1777, 0, 0
    call proc_init
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  Processi: file descriptor standard, cwd e umask
; ============================================================================
; exec_lookup: rdi = nome del programma (kernel) -> rax = inode o -errno.
; Un nome senza "/" si cerca in /bin, come farebbe PATH=/bin.
exec_lookup:
    push rbx
    mov rbx, rdi
.slash:
    mov al, [rdi]
    test al, al
    jz .in_bin
    inc rdi
    cmp al, '/'
    jne .slash
    mov rdi, rbx
    jmp .resolve
.in_bin:
    mov rdi, rbx
    call strlen
    cmp rax, PATH_MAX - 8
    jae .toolong
    mov rdi, upath2
    mov rsi, s_bin
    mov ecx, 5
    rep movsb
    mov rsi, rbx
    lea rcx, [rax + 1]
    rep movsb
    mov rdi, upath2
.resolve:
    mov rsi, [cwd_inode]
    mov edx, NF_FOLLOW
    call namei
    IFERR .out
    mov ecx, [rax + I_MODE]
    mov edx, ecx
    and edx, S_IFMT
    cmp edx, S_IFREG
    jne .acces
    test ecx, 0o111
    jz .acces
    jmp .out
.toolong:
    mov rax, -ENAMETOOLONG
    jmp .out
.acces:
    mov rax, -EACCES
.out:
    pop rbx
    ret

; ============================================================================
;  Comandi della shell
; ============================================================================
; first_word: rsi = argomenti -> rax = prima parola terminata da NUL, o 0
first_word:
    cmp byte [rsi], ' '
    jne .s
    inc rsi
    jmp first_word
.s:
    xor eax, eax
    cmp byte [rsi], 0
    je .out
    mov rax, rsi
.w:
    mov dl, [rsi]
    test dl, dl
    jz .out
    cmp dl, ' '
    je .cut
    inc rsi
    jmp .w
.cut:
    mov byte [rsi], 0
.out:
    ret

; print_errmsg: rdi = prefisso ("ls: "), rsi = nome, rdx = -errno
print_errmsg:
    push rbx
    push r12
    mov rbx, rsi
    mov r12, rdx
    mov rsi, rdi
    call puts
    mov rsi, rbx
    call puts
    mov rsi, s_colon
    call puts
    neg r12
    mov rcx, err_names
.find:
    mov rax, [rcx]
    test rax, rax
    jz .found
    cmp rax, r12
    je .found
    add rcx, 16
    jmp .find
.found:
    mov rsi, [rcx + 8]
    call puts
    pop r12
    pop rbx
    ret

; print_mode: edi = mode -> "drwxr-xr-x" (d, l, c, -)
print_mode:
    push rbx
    push r12
    mov ebx, edi
    mov eax, ebx
    and eax, S_IFMT
    mov edi, '-'
    cmp eax, S_IFDIR
    jne .t1
    mov edi, 'd'
.t1:
    cmp eax, S_IFLNK
    jne .t2
    mov edi, 'l'
.t2:
    cmp eax, S_IFCHR
    jne .t3
    mov edi, 'c'
.t3:
    cmp eax, S_IFBLK
    jne .t4
    mov edi, 'b'
.t4:
    call putc
    mov r12d, 8
.bit:
    mov eax, 8
    sub eax, r12d
    xor edx, edx
    mov ecx, 3
    div ecx
    mov edi, '-'
    bt ebx, r12d
    jnc .put
    mov edi, 'r'
    cmp edx, 1
    jb .put
    mov edi, 'w'
    je .put
    mov edi, 'x'
.put:
    call putc
    dec r12d
    jns .bit
    pop r12
    pop rbx
    ret

; print_entry: rdi = nome, rsi = inode -> riga stile "ls -l"
print_entry:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    mov edi, [r12 + I_MODE]
    call print_mode
    mov rdi, [r12 + I_SIZE]
    mov eax, [r12 + I_MODE]
    and eax, S_IFMT
    cmp eax, S_IFDIR
    jne .size
    xor edi, edi
.size:
    mov esi, 9
    call put_dec_w
    mov edi, ' '
    call putc
    mov edi, ' '
    call putc
    mov rsi, rbx
    call puts
    mov eax, [r12 + I_MODE]
    and eax, S_IFMT
    cmp eax, S_IFLNK
    jne .nl
    mov rsi, s_arrow
    call puts
    mov rsi, [r12 + I_DATA]
    call puts
.nl:
    mov edi, 10
    call putc
    pop r12
    pop rbx
    ret

cmd_ls:
    push rbx
    push r12
    call first_word
    test rax, rax
    jnz .have
    mov rax, s_dot
.have:
    mov rbx, rax
    mov rdi, rax
    mov rsi, [cwd_inode]
    mov edx, NF_FOLLOW
    call namei
    IFERR .err
    mov ecx, [rax + I_MODE]
    and ecx, S_IFMT
    cmp ecx, S_IFDIR
    je .dir
    mov rdi, rbx
    mov rsi, rax
    call print_entry
    jmp .out
.dir:
    mov rdi, rax
    call dir_ready
    mov r12, [rax + I_CHILDREN]
.child:
    test r12, r12
    jz .out
    lea rdi, [r12 + D_NAME]
    mov rsi, [r12 + D_INODE]
    call print_entry
    mov r12, [r12 + D_NEXT]
    jmp .child
.err:
    mov rdi, s_ls
    mov rsi, rbx
    mov rdx, rax
    call print_errmsg
.out:
    pop r12
    pop rbx
    ret

cmd_cat:
    push rbx
    push r12
    push r13
    call first_word
    test rax, rax
    jz .out
    mov rbx, rax
    mov rdi, rax
    mov rsi, [cwd_inode]
    mov edx, NF_FOLLOW
    call namei
    IFERR .err
    mov ecx, [rax + I_MODE]
    and ecx, S_IFMT
    cmp ecx, S_IFREG
    je .file
    mov rax, -EISDIR
    cmp ecx, S_IFDIR
    je .err
    mov rax, -EACCES
    jmp .err
.file:
    mov r13, rax
    mov rdi, rax
    call inode_data
    IFERR .err
    push r13                    ; inode
    push rax                    ; contenuto
    mov r12, rax
    mov r13, [r13 + I_SIZE]
.byte:
    test r13, r13
    jz .done
    movzx edi, byte [r12]
    call putc
    inc r12
    dec r13
    jmp .byte
.done:
    pop rsi
    pop rdi
    call inode_data_done
    jmp .out
.err:
    mov rdi, s_cat
    mov rsi, rbx
    mov rdx, rax
    call print_errmsg
.out:
    pop r13
    pop r12
    pop rbx
    ret

cmd_cd:
    push rbx
    call first_word
    test rax, rax
    jnz .have
    mov rax, s_root
.have:
    mov rbx, rax
    mov rdi, rax
    mov rsi, [cwd_inode]
    mov edx, NF_FOLLOW
    call namei
    IFERR .err
    mov ecx, [rax + I_MODE]
    and ecx, S_IFMT
    cmp ecx, S_IFDIR
    jne .notdir
    mov rdi, rax
    call set_cwd
    jmp .out
.notdir:
    mov rax, -ENOTDIR
.err:
    mov rdi, s_cd
    mov rsi, rbx
    mov rdx, rax
    call print_errmsg
.out:
    pop rbx
    ret

cmd_pwd:
    mov rdi, [cwd_inode]
    call build_path
    IFERR .out
    mov rsi, cwd_buf
    call puts
    mov edi, 10
    jmp putc
.out:
    ret

; frogkey_fire: un tasto globale (dall'IRQ della tastiera): +1 sul contatore di
; /dev/frogkey e sveglia chi lo legge o lo sorveglia (come una write su un eventfd)
section .text
frogkey_fire:
    mov rax, [frogkey_inode]
    test rax, rax
    jz .r
    inc qword [rax + I_DATA]
    inc qword [rax + I_GEN]
    mov rdi, rax
    call wakeup
    mov rdi, poll_chan
    call wakeup
.r: ret
