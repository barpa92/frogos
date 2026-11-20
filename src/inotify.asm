; =============================================================================
;  Frog OS - inotify.asm: avvisi sui cambiamenti dei file (come Linux)
;
;  inotify_init1 da' un descrittore; inotify_add_watch sorveglia un file o una
;  cartella; read restituisce struct inotify_event (wd, mask, cookie, len,
;  nome con zeri fino a un multiplo di 16). poll/epoll: leggibile se ci sono
;  eventi; FIONREAD: quanti byte.
;
;  Gli eventi nascono nel VFS (agganci "inh_*", che non toccano i registri):
;    dir_add      -> IN_CREATE, o IN_MOVED_TO durante una rename
;    dir_remove   -> IN_DELETE, o IN_MOVED_FROM; IN_DELETE_SELF + IN_IGNORED
;                    se il file non ha piu' nomi
;    write        -> IN_MODIFY        chmod/chown/utimensat -> IN_ATTRIB
;    ultima close -> IN_CLOSE_WRITE / IN_CLOSE_NOWRITE
;    open         -> IN_OPEN          read, getdents -> IN_ACCESS
;    umount       -> IN_UNMOUNT + IN_IGNORED a chi sorveglia quel disco (le
;                    sorveglianze non lo tengono occupato: in_busy)
;    rename       -> IN_MOVE_SELF sul file spostato
;  Gli eventi di un file arrivano anche a chi sorveglia una cartella che lo
;  contiene, col suo nome. Senza nessuna sorveglianza ogni aggancio costa un
;  confronto. Una sorveglianza tiene vivo l'inode (I_REFS), come Linux.
; =============================================================================
bits 64
%include "vfs.inc"

extern kmalloc, kfree, inode_new, inode_put, file_new, fd_alloc, fd_get, fd_cloexec
extern resolve_path, upath, copy_to_user, sleep_on, wakeup, poll_chan, signal_pending, file_put

global sys_inotify_init, sys_inotify_init1, sys_inotify_add_watch, sys_inotify_rm_watch
global in_read, in_poll, in_ioctl, in_release
global inh_create, inh_delete, inh_file, inh_close, inh_attr, inh_move_begin, inh_move_end
global inh_move_abort, inh_moved_from, inh_open, inh_access, in_busy, in_unmount

IN_ACCESS        equ 0x1
IN_MODIFY        equ 0x2
IN_ATTRIB        equ 0x4
IN_CLOSE_WRITE   equ 0x8
IN_CLOSE_NOWRITE equ 0x10
IN_OPEN          equ 0x20
IN_MOVED_FROM    equ 0x40
IN_MOVED_TO      equ 0x80
IN_CREATE        equ 0x100
IN_DELETE        equ 0x200
IN_DELETE_SELF   equ 0x400
IN_MOVE_SELF     equ 0x800
IN_ALL_EVENTS    equ 0xFFF
IN_UNMOUNT       equ 0x2000
IN_Q_OVERFLOW    equ 0x4000
IN_IGNORED       equ 0x8000
IN_ONLYDIR       equ 0x01000000
IN_DONT_FOLLOW   equ 0x02000000
IN_EXCL_UNLINK   equ 0x04000000
IN_MASK_CREATE   equ 0x10000000
IN_MASK_ADD      equ 0x20000000
IN_ISDIR         equ 0x40000000
IN_ONESHOT       equ 0x80000000

IW_MAX      equ 1024            ; sorveglianze in tutto il sistema
IQ_MAX      equ 16384           ; byte di eventi in coda per descrittore
; un descrittore (I_DATA del suo inode)
IS_INODE    equ 0
IS_LEN      equ 8               ; byte in coda
IS_LAST     equ 16              ; dove comincia l'ultimo evento (per non ripeterlo)
IS_NEXTWD   equ 24
IS_OVF      equ 32              ; coda piena: gia' segnalato
IS_BUF      equ 40
IS_SIZE     equ IS_BUF + IQ_MAX
EINVAL      equ 22
EBADF       equ 9
ENOMEM      equ 12
ENOTDIR     equ 20
EEXIST      equ 17
ENOSPC      equ 28
EAGAIN      equ 11
EINTR       equ 4
EFAULT      equ 14
POLLIN      equ 1
NF_FOLLOW_I equ 1

section .bss
iw_inst:    resq IW_MAX         ; descrittore (0 = libera)
iw_inode:   resq IW_MAX
iw_mask:    resd IW_MAX
iw_wd:      resd IW_MAX
in_nwatch:  resq 1              ; sorveglianze attive
in_ndir:    resq 1              ; ...su cartelle
in_move:    resd 1              ; rename in corso: il suo cookie (0 = nessuna)
in_cookie:  resd 1
mv_dir:     resq 1              ; rename: l'origine, per MOVED_FROM (mandato insieme
mv_name:    resq 1              ; a MOVED_TO: GLib li accoppia solo se arrivano
mv_len:     resq 1              ; insieme, e in mezzo il disco puo' far dormire)
mv_isdir:   resd 1
in_ev:      resb 16             ; evento in preparazione

section .text

; ---------------------------------------------------------------- syscall
sys_inotify_init:
    xor edi, edi
sys_inotify_init1:              ; inotify_init1(flags): IN_NONBLOCK, IN_CLOEXEC
    test edi, ~(O_NONBLOCK | O_CLOEXEC)
    jnz .inval
    push rbx
    push r12
    push r13
    mov r12d, edi
    mov edi, S_IFCHR | 0o600
    call inode_new
    test rax, rax
    jz .nomem
    mov rbx, rax
    mov qword [rbx + I_DEV], DEV_INOTIFY
    mov edi, IS_SIZE
    call kmalloc
    test rax, rax
    jz .nomem_put
    mov [rax + IS_INODE], rbx
    mov qword [rax + IS_LEN], 0
    mov qword [rax + IS_LAST], 0
    mov qword [rax + IS_NEXTWD], 1
    mov qword [rax + IS_OVF], 0
    mov [rbx + I_DATA], rax
    mov rdi, rbx
    mov esi, r12d
    and esi, O_NONBLOCK
    or esi, O_RDONLY
    call file_new
    test rax, rax
    jz .nomem_inst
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
.fail:                          ; niente descrittori: si chiude
    push rax
    mov rdi, r13
    call file_put
    pop rax
    jmp .out
.nomem_inst:
    mov rdi, [rbx + I_DATA]
    call kfree
    mov qword [rbx + I_DATA], 0
.nomem_put:
    mov rdi, rbx
    call inode_put
.nomem:
    mov rax, -ENOMEM
.out:
    pop r13
    pop r12
    pop rbx
    ret
.inval:
    mov rax, -EINVAL
    ret

; in_inst: edi = fd -> rax = descrittore inotify (o -errno)
in_inst:
    call fd_get
    test rax, rax
    jz .badf
    mov rax, [rax + F_INODE]
    cmp qword [rax + I_DEV], DEV_INOTIFY
    jne .inval
    mov ecx, [rax + I_MODE]
    and ecx, S_IFMT
    cmp ecx, S_IFCHR
    jne .inval
    mov rax, [rax + I_DATA]
    ret
.badf:
    mov rax, -EBADF
    ret
.inval:
    mov rax, -EINVAL
    ret

; inotify_add_watch(fd, path, mask) -> wd
sys_inotify_add_watch:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rsi
    mov r13d, edx
    call in_inst
    IFERR .out
    mov rbx, rax                ; descrittore
    mov rax, -EINVAL
    test r13d, IN_ALL_EVENTS
    jz .out
    mov eax, r13d               ; MASK_ADD e MASK_CREATE insieme: no
    and eax, IN_MASK_ADD | IN_MASK_CREATE
    cmp eax, IN_MASK_ADD | IN_MASK_CREATE
    mov rax, -EINVAL
    je .out
    mov edi, AT_FDCWD
    mov rsi, r12
    mov edx, NF_FOLLOW_I
    test r13d, IN_DONT_FOLLOW
    jz .f
    xor edx, edx
.f: mov rcx, upath
    call resolve_path
    IFERR .out
    mov r14, rax                ; inode
    test r13d, IN_ONLYDIR
    jz .find
    mov ecx, [r14 + I_MODE]
    and ecx, S_IFMT
    cmp ecx, S_IFDIR
    mov rax, -ENOTDIR
    jne .out
.find:                          ; gia' sorvegliato da questo descrittore?
    xor ecx, ecx
.l: cmp ecx, IW_MAX
    jae .new
    cmp [iw_inst + rcx*8], rbx
    jne .n
    cmp [iw_inode + rcx*8], r14
    je .have
.n: inc ecx
    jmp .l
.have:
    mov rax, -EEXIST
    test r13d, IN_MASK_CREATE
    jnz .out
    mov eax, r13d
    and eax, ~(IN_MASK_ADD | IN_MASK_CREATE | IN_DONT_FOLLOW | IN_ONLYDIR)
    test r13d, IN_MASK_ADD
    jz .set
    or eax, [iw_mask + rcx*4]
.set:
    mov [iw_mask + rcx*4], eax
    mov eax, [iw_wd + rcx*4]
    jmp .out
.new:
    xor ecx, ecx
.s: cmp ecx, IW_MAX
    jae .full
    cmp qword [iw_inst + rcx*8], 0
    je .take
    inc ecx
    jmp .s
.take:
    mov [iw_inst + rcx*8], rbx
    mov [iw_inode + rcx*8], r14
    mov eax, r13d
    and eax, ~(IN_MASK_ADD | IN_MASK_CREATE | IN_DONT_FOLLOW | IN_ONLYDIR)
    mov [iw_mask + rcx*4], eax
    mov rax, [rbx + IS_NEXTWD]
    inc qword [rbx + IS_NEXTWD]
    mov [iw_wd + rcx*4], eax
    inc qword [r14 + I_REFS]    ; l'inode resta vivo finche' lo si sorveglia
    inc qword [in_nwatch]
    mov edx, [r14 + I_MODE]
    and edx, S_IFMT
    cmp edx, S_IFDIR
    jne .out
    inc qword [in_ndir]
    jmp .out
.full:
    mov rax, -ENOSPC
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; inotify_rm_watch(fd, wd)
sys_inotify_rm_watch:
    push rbx
    mov ebx, esi
    call in_inst
    IFERR .out
    xor ecx, ecx
.l: cmp ecx, IW_MAX
    jae .inval
    cmp [iw_inst + rcx*8], rax
    jne .n
    cmp [iw_wd + rcx*4], ebx
    je .found
.n: inc ecx
    jmp .l
.found:
    mov edi, ecx
    mov esi, 1                  ; IN_IGNORED e via l'inode
    call iw_remove
    xor eax, eax
    jmp .out
.inval:
    mov rax, -EINVAL
.out:
    pop rbx
    ret

; iw_remove: edi = sorveglianza, esi = 1 per rendere l'inode (inode_put; 0
; quando lo rende chi sta cancellando il file) -> IN_IGNORED in coda
iw_remove:
    push rbx
    push r12
    mov ebx, edi
    mov r12d, esi
    mov rdi, [iw_inst + rbx*8]
    mov esi, [iw_wd + rbx*4]
    mov edx, IN_IGNORED
    xor ecx, ecx
    xor r8d, r8d
    xor r9d, r9d
    call in_queue
    mov qword [iw_inst + rbx*8], 0
    dec qword [in_nwatch]
    mov rdi, [iw_inode + rbx*8]
    mov edx, [rdi + I_MODE]
    and edx, S_IFMT
    cmp edx, S_IFDIR
    jne .nd
    dec qword [in_ndir]
.nd:
    dec qword [rdi + I_REFS]
    test r12d, r12d
    jz .r
    call inode_put
.r: pop r12
    pop rbx
    ret

; ---------------------------------------------------------------- il descrittore
; in_read: r8 = file, rsi = buffer, rdx = byte -> eventi interi
in_read:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, [r8 + F_INODE]
    mov r14, [rbx + I_DATA]
    mov r12, rsi
    mov r13, rdx
.wait:
    cmp qword [r14 + IS_LEN], 0
    jne .have
    mov rax, -EAGAIN
    test dword [r8 + F_FLAGS], O_NONBLOCK
    jnz .out
    push r8
    call signal_pending
    pop r8
    test rax, rax
    mov rax, -EINTR
    jnz .out
    push r8
    mov rdi, rbx
    call sleep_on
    pop r8
    jmp .wait
.have:                          ; quanti eventi interi ci stanno
    xor ecx, ecx
.cnt:
    cmp rcx, [r14 + IS_LEN]
    jae .copy
    mov eax, [r14 + IS_BUF + rcx + 12]
    lea rax, [rcx + rax + 16]
    cmp rax, r13
    ja .copy
    mov rcx, rax
    jmp .cnt
.copy:
    mov rax, -EINVAL            ; nemmeno il primo: buffer troppo piccolo
    test rcx, rcx
    jz .out
    push rcx
    mov rdi, r12
    lea rsi, [r14 + IS_BUF]
    mov rdx, rcx
    call copy_to_user
    pop rcx
    test rax, rax
    jnz .out
    mov rdx, [r14 + IS_LEN]     ; via quelli letti
    sub rdx, rcx
    mov [r14 + IS_LEN], rdx
    lea rdi, [r14 + IS_BUF]
    lea rsi, [r14 + IS_BUF + rcx]
    push rcx
    mov rcx, rdx
    rep movsb
    pop rax
    mov qword [r14 + IS_LAST], -1 ; niente fusione con eventi gia' letti
    mov qword [r14 + IS_OVF], 0
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; in_poll: rdi = file -> eax
in_poll:
    mov rax, [rdi + F_INODE]
    mov rax, [rax + I_DATA]
    cmp qword [rax + IS_LEN], 0
    mov eax, 0
    je .r
    mov eax, POLLIN
.r: ret

; in_ioctl: rdi = file, esi = richiesta, rdx = argomento (FIONREAD)
in_ioctl:
    cmp esi, 0x541B
    jne .inval
    mov rax, [rdi + F_INODE]
    mov rax, [rax + I_DATA]
    mov eax, [rax + IS_LEN]
    sub rsp, 8
    mov [rsp], eax
    mov rdi, rdx
    mov rsi, rsp
    mov edx, 4
    call copy_to_user
    add rsp, 8
    ret
.inval:
    mov rax, -EINVAL
    ret

; in_release: rdi = file (ultima chiusura) -> via le sorveglianze e la coda
in_release:
    push rbx
    push r12
    mov rax, [rdi + F_INODE]
    mov r12, rax
    mov rbx, [rax + I_DATA]
    test rbx, rbx
    jz .r
    xor ecx, ecx
.l: cmp ecx, IW_MAX
    jae .free
    cmp [iw_inst + rcx*8], rbx
    jne .n
    push rcx
    mov edi, ecx
    mov esi, 1
    call iw_remove
    pop rcx
.n: inc ecx
    jmp .l
.free:
    mov rdi, rbx
    call kfree
    mov qword [r12 + I_DATA], 0
.r: pop r12
    pop rbx
    ret

; in_queue: rdi = descrittore, esi = wd, edx = mask, ecx = cookie, r8 = nome,
; r9d = lunghezza del nome (0 = nessuno) -> in coda (e sveglia chi aspetta)
in_queue:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov [in_ev], esi
    mov [in_ev + 4], edx
    mov [in_ev + 8], ecx
    mov r12, r8
    mov r13d, r9d
    xor r14d, r14d              ; byte del nome con gli zeri
    test r13d, r13d
    jz .sz
    lea r14d, [r13 + 16]        ; nome + zero, a multipli di 16
    and r14d, ~15
.sz:
    mov [in_ev + 12], r14d
    lea r15, [r14 + 16]         ; byte dell'evento
    mov rax, [rbx + IS_LEN]     ; uguale all'ultimo? (Linux li fonde)
    mov rcx, [rbx + IS_LAST]
    cmp rcx, rax
    jae .add
    lea rdi, [rbx + IS_BUF + rcx]
    mov rdx, [in_ev]
    cmp [rdi], rdx
    jne .add
    mov rdx, [in_ev + 8]
    cmp [rdi + 8], rdx
    jne .add
    test r13d, r13d
    jz .wake                    ; senza nome: identico
    lea rdi, [rdi + 16]
    mov rsi, r12
    mov ecx, r13d
    repe cmpsb
    jne .add
    cmp byte [rdi], 0
    je .wake
.add:
    lea rcx, [rax + r15]
    cmp rcx, IQ_MAX - 16        ; posto per un IN_Q_OVERFLOW
    jbe .room
    cmp qword [rbx + IS_OVF], 0
    jne .r
    mov qword [rbx + IS_OVF], 1
    mov dword [in_ev], -1
    mov dword [in_ev + 4], IN_Q_OVERFLOW
    mov dword [in_ev + 8], 0
    mov dword [in_ev + 12], 0
    xor r14d, r14d
    xor r13d, r13d
    mov r15d, 16
.room:
    mov [rbx + IS_LAST], rax
    lea rdi, [rbx + IS_BUF + rax]
    lea rsi, [in_ev]
    mov ecx, 16
    rep movsb
    test r14d, r14d
    jz .done
    push rdi
    mov ecx, r14d               ; zeri, poi il nome sopra
    xor eax, eax
    rep stosb
    pop rdi
    mov rsi, r12
    mov ecx, r13d
    rep movsb
.done:
    add [rbx + IS_LEN], r15
.wake:
    mov rdi, [rbx + IS_INODE]
    inc qword [rdi + I_GEN]     ; epoll EPOLLET: c'e' del nuovo
    call wakeup
    mov rdi, poll_chan
    call wakeup
.r: pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; in_event: rdi = inode, esi = mask, rdx = nome, ecx = lunghezza, r8d = cookie
; -> a ogni sorveglianza di questo inode che lo vuole
in_event:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    mov r14, rdx
    mov r15d, ecx
    mov ebp, r8d
    xor ebx, ebx
.l: cmp ebx, IW_MAX
    jae .out
    cmp qword [iw_inst + rbx*8], 0
    je .n
    cmp [iw_inode + rbx*8], r12
    jne .n
    mov eax, [iw_mask + rbx*4]
    and eax, r13d
    test eax, IN_ALL_EVENTS
    jz .n
    mov rdi, [iw_inst + rbx*8]
    mov esi, [iw_wd + rbx*4]
    mov edx, r13d
    mov ecx, ebp
    mov r8, r14
    mov r9d, r15d
    call in_queue
    test dword [iw_mask + rbx*4], IN_ONESHOT
    jz .n
    mov edi, ebx                ; una volta sola: finita
    xor esi, esi
    call iw_remove_later
.n: inc ebx
    jmp .l
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; iw_remove_later: come iw_remove ma senza inode_put (siamo dentro un'operazione
; del VFS): l'inode resta, con un riferimento in meno
iw_remove_later:
    jmp iw_remove

; in_child: rdi = inode, esi = mask -> l'evento all'inode e, col suo nome, a
; chi sorveglia le cartelle che lo contengono
in_child:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rdi
    mov r13d, esi
    mov eax, [r12 + I_MODE]     ; una cartella: IN_ISDIR
    and eax, S_IFMT
    cmp eax, S_IFDIR
    jne .f
    or r13d, IN_ISDIR
.f:
    cmp qword [in_ndir], 0      ; prima le cartelle sorvegliate che lo contengono
    je .self                    ; (come Linux), col suo nome
    xor ebx, ebx
.l: cmp ebx, IW_MAX
    jae .self
    cmp qword [iw_inst + rbx*8], 0
    je .n
    mov eax, [iw_mask + rbx*4]
    and eax, r13d
    test eax, IN_ALL_EVENTS
    jz .n
    mov r14, [iw_inode + rbx*8]
    mov eax, [r14 + I_MODE]
    and eax, S_IFMT
    cmp eax, S_IFDIR
    jne .n
    mov rcx, [r14 + I_CHILDREN]
.c: test rcx, rcx
    jz .n
    cmp [rcx + D_INODE], r12
    je .hit
    mov rcx, [rcx + D_NEXT]
    jmp .c
.hit:
    lea r8, [rcx + D_NAME]
    xor r9d, r9d
.len:
    cmp byte [r8 + r9], 0
    je .q
    inc r9d
    jmp .len
.q: mov rdi, [iw_inst + rbx*8]
    mov esi, [iw_wd + rbx*4]
    mov edx, r13d
    xor ecx, ecx
    call in_queue
.n: inc ebx
    jmp .l
.self:                          ; poi l'inode stesso
    mov rdi, r12
    mov esi, r13d
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call in_event
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ---------------------------------------------------------------- agganci del VFS
; (non toccano nessun registro; con nessuna sorveglianza escono subito)
%macro SAVE 0
    push rax
    push rcx
    push rdx
    push rsi
    push rdi
    push r8
    push r9
    push r10
    push r11
%endmacro
%macro RESTORE 0
    pop r11
    pop r10
    pop r9
    pop r8
    pop rdi
    pop rsi
    pop rdx
    pop rcx
    pop rax
%endmacro

; inh_create: rdi = cartella, rsi = nome, rdx = lunghezza, rcx = inode nuovo
inh_create:
    cmp qword [in_nwatch], 0
    je .ret
    SAVE
    mov r9, rdx
    mov r10, rsi                ; il nome
    mov eax, [rcx + I_MODE]
    and eax, S_IFMT
    mov esi, IN_CREATE
    xor r8d, r8d
    mov edx, [in_move]
    test edx, edx
    jz .c
    push rax                    ; rename: prima MOVED_FROM dall'origine
    mov rdi, [mv_dir]
    mov esi, IN_MOVED_FROM
    or esi, [mv_isdir]
    mov rdx, [mv_name]
    mov ecx, [mv_len]
    mov r8d, [in_move]
    call in_event
    pop rax
    mov rdi, [rsp + 32]         ; la cartella di arrivo (rdi salvato), nome e
    mov r10, [rsp + 40]         ; lunghezza (rsi, rdx salvati): in_event li sporca
    mov r9, [rsp + 48]
    mov esi, IN_MOVED_TO
    mov r8d, [in_move]
.c: cmp eax, S_IFDIR
    jne .e
    or esi, IN_ISDIR
.e: mov rdx, r10
    mov ecx, r9d
    call in_event
    RESTORE
.ret:
    ret

; inh_delete: rdi = cartella, rsi = voce che sparisce. Come Linux: IN_ATTRIB al
; file (un link in meno); se era l'ultimo nome (e non e' una rename)
; IN_DELETE_SELF e IN_IGNORED; poi IN_DELETE (o IN_MOVED_FROM) alla cartella.
inh_delete:
    cmp qword [in_nwatch], 0
    je .ret
    SAVE
    push rbx
    push r12
    push r13
    mov r12, rdi                ; cartella
    mov r13, rsi                ; voce
    mov rbx, [rsi + D_INODE]
    cmp dword [in_move], 0
    jne .quiet                  ; rename: MOVED_FROM e' gia' partito
    mov rdi, rbx                ; un nome in meno
    mov esi, IN_ATTRIB
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call in_event
    cmp dword [rbx + I_NLINK], 1
    ja .dir
    mov rdi, rbx                ; l'ultimo: il file stesso sparisce
    mov esi, IN_DELETE_SELF
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call in_event
    xor ecx, ecx                ; e le sue sorveglianze finiscono
.w: cmp ecx, IW_MAX
    jae .dir
    cmp qword [iw_inst + rcx*8], 0
    je .wn
    cmp [iw_inode + rcx*8], rbx
    jne .wn
    push rcx
    mov edi, ecx
    xor esi, esi                ; l'inode lo rende chi cancella
    call iw_remove
    pop rcx
.wn: inc ecx
    jmp .w
.dir:
    lea rdx, [r13 + D_NAME]
    xor ecx, ecx
.len:
    cmp byte [rdx + rcx], 0
    je .l2
    inc ecx
    jmp .len
.l2:
    mov esi, IN_DELETE
    xor r8d, r8d
    mov eax, [in_move]
    test eax, eax
    jz .k
    mov esi, IN_MOVED_FROM
    mov r8d, eax
.k: mov eax, [rbx + I_MODE]
    and eax, S_IFMT
    cmp eax, S_IFDIR
    jne .e
    or esi, IN_ISDIR
.e: mov rdi, r12
    call in_event
.quiet:
    pop r13
    pop r12
    pop rbx
    RESTORE
.ret:
    ret

; inh_file: rdi = inode scritto (IN_MODIFY)
inh_file:
    cmp qword [in_nwatch], 0
    je .ret
    SAVE
    mov esi, IN_MODIFY
    call in_child
    RESTORE
.ret:
    ret

; inh_attr: rdi = inode con attributi nuovi (IN_ATTRIB)
inh_attr:
    cmp qword [in_nwatch], 0
    je .ret
    SAVE
    mov esi, IN_ATTRIB
    call in_child
    RESTORE
.ret:
    ret

; inh_close: rdi = file chiuso per l'ultima volta
inh_close:
    cmp qword [in_nwatch], 0
    je .ret
    SAVE
    mov rax, [rdi + F_INODE]
    mov ecx, [rax + I_MODE]
    and ecx, S_IFMT
    cmp ecx, S_IFREG
    je .reg
    cmp ecx, S_IFDIR
    jne .out
.reg:
    mov esi, IN_CLOSE_NOWRITE
    test dword [rdi + F_FLAGS], O_ACCMODE
    jz .c
    mov esi, IN_CLOSE_WRITE
.c: mov rdi, rax
    call in_child
.out:
    RESTORE
.ret:
    ret

; inh_move_begin: rename comincia (i nomi che arrivano e spariscono sono MOVED_*)
inh_move_begin:
    push rax
    mov eax, [in_cookie]
    inc eax
    jnz .c
    inc eax
.c: mov [in_cookie], eax
    mov [in_move], eax
    pop rax
    ret

; inh_moved_from: rdi = cartella di origine, rsi = nome, rdx = lunghezza, rcx =
; inode -> IN_MOVED_FROM (prima di IN_MOVED_TO, come Linux)
inh_moved_from:
    push rax
    mov [mv_dir], rdi
    mov [mv_name], rsi
    mov [mv_len], rdx
    mov eax, [rcx + I_MODE]
    and eax, S_IFMT
    cmp eax, S_IFDIR
    mov eax, 0
    jne .s
    mov eax, IN_ISDIR
.s: mov [mv_isdir], eax
    pop rax
    ret

; inh_move_abort: rename fallita
inh_move_abort:
    mov dword [in_move], 0
    ret

; inh_move_end: rdi = inode spostato -> IN_MOVE_SELF
inh_move_end:
    mov dword [in_move], 0
    cmp qword [in_nwatch], 0
    je .ret
    SAVE
    mov esi, IN_MOVE_SELF
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call in_event
    RESTORE
.ret:
    ret

; inh_open: rdi = file appena aperto (openat) -> IN_OPEN
inh_open:
    cmp qword [in_nwatch], 0
    je .ret
    SAVE
    mov rax, [rdi + F_INODE]
    mov ecx, [rax + I_MODE]
    and ecx, S_IFMT
    cmp ecx, S_IFREG
    je .go
    cmp ecx, S_IFDIR
    jne .out
.go:
    mov rdi, rax
    mov esi, IN_OPEN
    call in_child
.out:
    RESTORE
.ret:
    ret

; inh_access: rdi = inode letto (read, getdents) -> IN_ACCESS
inh_access:
    cmp qword [in_nwatch], 0
    je .ret
    SAVE
    mov esi, IN_ACCESS
    call in_child
    RESTORE
.ret:
    ret

; in_busy: rdi = inode -> rax = riferimenti che non sono sorveglianze (umount:
; una sorveglianza non tiene occupato il disco, come Linux). Tocca solo rax.
in_busy:
    mov rax, [rdi + I_REFS]
    cmp qword [in_nwatch], 0
    je .ret
    push rcx
    xor ecx, ecx
.l: cmp ecx, IW_MAX
    jae .out
    cmp qword [iw_inst + rcx*8], 0
    je .n
    cmp [iw_inode + rcx*8], rdi
    jne .n
    dec rax
.n: inc ecx
    jmp .l
.out:
    pop rcx
.ret:
    ret

; in_unmount: rdi = mount che si smonta -> a ogni sorveglianza di un suo inode
; IN_UNMOUNT e IN_IGNORED; la sorveglianza finisce (l'inode lo butta umount)
in_unmount:
    cmp qword [in_nwatch], 0
    je .ret
    SAVE
    push rbx
    push r12
    mov r12, rdi
    xor ebx, ebx
.l: cmp ebx, IW_MAX
    jae .out
    cmp qword [iw_inst + rbx*8], 0
    je .n
    mov rax, [iw_inode + rbx*8]
    cmp qword [rax + I_EINO], 0
    je .n
    cmp [rax + I_EMNT], r12
    jne .n
    mov rdi, [iw_inst + rbx*8]
    mov esi, [iw_wd + rbx*4]
    mov edx, IN_UNMOUNT
    xor ecx, ecx
    xor r8d, r8d
    xor r9d, r9d
    call in_queue
    mov edi, ebx
    xor esi, esi
    call iw_remove
.n: inc ebx
    jmp .l
.out:
    pop r12
    pop rbx
    RESTORE
.ret:
    ret
