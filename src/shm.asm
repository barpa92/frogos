; =============================================================================
;  Frog OS - shm.asm: file di memoria condivisa
;    - memfd_create: un file anonimo fatto di pagine intere (non del solito
;      buffer contiguo dei file in RAM)
;    - mmap con MAP_SHARED su questi file mappa le stesse pagine fisiche: chi
;      le mappa (anche dopo fork) e il kernel vedono gli stessi byte. E' il
;      modo in cui un programma Wayland passa i pixel al compositore.
;    - un file normale in RAM (es. in /tmp o /dev/shm) diventa di questo tipo
;      la prima volta che viene mappato con MAP_SHARED
;  Inode: I_DEV = DEV_SHM, I_DATA = tabella degli indirizzi fisici delle
;  pagine, I_CAP = byte della tabella. Ogni pagina ha un proprietario (il
;  file) piu' uno per mappatura (contatori del pmm).
; =============================================================================
bits 64
%include "vfs.inc"

extern kmalloc, kfree, inode_new, file_new, file_put, fd_alloc, fd_cloexec
extern pmm_alloc_zero, pmm_free, copy_to_user, copy_from_user, now_sec

SHM_MAX     equ 256 << 20
MFD_CLOEXEC equ 1

section .bss
shm_pages:  resq 1                  ; pagine di memoria condivisa vive (Shmem)
section .text
global shm_pages
global sys_memfd_create, shm_resize, shm_frame, shm_read, shm_write, shm_free
global shm_kcopy, shm_convert, shm_pread

; shm_frame: rdi = inode, rsi = numero della pagina -> rax = indirizzo fisico (0 = fuori)
shm_frame:
    mov rax, [rdi + I_SIZE]
    add rax, 4095
    shr rax, 12
    cmp rsi, rax
    jae .none
    mov rax, [rdi + I_DATA]
    mov rax, [rax + rsi*8]
    ret
.none:
    xor eax, eax
    ret

; shm_resize: rdi = inode, rsi = nuova dimensione -> rax = 0 / -errno
shm_resize:
    pushfq                      ; il compositore legge queste pagine anche dagli
    cli                         ; interrupt: la tabella non deve cambiargli sotto
    call resize
    popfq
    ret
resize:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12, rsi
    mov rax, -EFBIG
    cmp r12, SHM_MAX
    ja .out
    lea r13, [r12 + 4095]
    shr r13, 12                 ; pagine nuove
    mov r14, [rbx + I_SIZE]
    add r14, 4095
    shr r14, 12                 ; pagine di adesso
    mov rax, [rbx + I_CAP]
    shr rax, 3
    cmp r13, rax
    jbe .have_table
    lea rdi, [r13 + 16]         ; tabella piu' grande (con un po' di margine)
    shl rdi, 3
    push rdi
    call kmalloc
    pop rcx
    test rax, rax
    jz .nomem
    push rcx
    mov rdi, rax
    mov rsi, [rbx + I_DATA]
    mov rcx, r14
    test rsi, rsi
    jz .nocopy
    rep movsq
.nocopy:
    pop rcx
    push rax
    mov rdi, [rbx + I_DATA]
    cmp qword [rbx + I_CAP], 0
    je .nofree
    call kfree
.nofree:
    pop rax
    mov [rbx + I_DATA], rax
    mov [rbx + I_CAP], rcx
.have_table:
    cmp r13, r14
    jbe .shrink
.grow:
    cmp r14, r13
    jae .set
    call pmm_alloc_zero
    test rax, rax
    jz .nomem_partial
    inc qword [shm_pages]
    mov rcx, [rbx + I_DATA]
    mov [rcx + r14*8], rax
    inc r14
    jmp .grow
.shrink:
    cmp r14, r13
    jbe .set
    dec r14
    mov rcx, [rbx + I_DATA]
    mov rdi, [rcx + r14*8]
    mov qword [rcx + r14*8], 0
    dec qword [shm_pages]
    call pmm_free
    jmp .shrink
.set:
    mov [rbx + I_SIZE], r12
    call now_sec
    mov [rbx + I_MTIME], rax
    xor eax, eax
    jmp .out
.nomem_partial:
    shl r14, 12                 ; restano le pagine ottenute fin qui
    mov [rbx + I_SIZE], r14
.nomem:
    mov rax, -ENOMEM
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; shm_free: rdi = inode che sta sparendo -> pagine restituite (la tabella la
; libera inode_put, come ogni I_DATA con I_CAP)
shm_free:
    pushfq
    cli
    call free_pages
    popfq
    ret
free_pages:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r13, [rbx + I_SIZE]
    add r13, 4095
    shr r13, 12
    xor r12d, r12d
.l:
    cmp r12, r13
    jae .out
    mov rax, [rbx + I_DATA]
    mov rdi, [rax + r12*8]
    test rdi, rdi
    jz .n
    dec qword [shm_pages]
    call pmm_free
.n:
    inc r12
    jmp .l
.out:
    mov qword [rbx + I_SIZE], 0
    pop r13
    pop r12
    pop rbx
    ret

; shm_convert: rdi = inode di un file normale in RAM -> diventa a pagine,
; con lo stesso contenuto. rax = 0 / -errno
shm_convert:
    pushfq
    cli
    call convert
    popfq
    ret
convert:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12, [rbx + I_DATA]     ; vecchio contenuto
    mov r13, [rbx + I_SIZE]
    mov r14, [rbx + I_CAP]
    mov qword [rbx + I_DATA], 0
    mov qword [rbx + I_CAP], 0
    mov qword [rbx + I_SIZE], 0
    mov qword [rbx + I_DEV], DEV_SHM
    mov rdi, rbx
    mov rsi, r13
    call shm_resize
    test rax, rax
    jnz .undo
    xor ecx, ecx                ; copia pagina per pagina
.copy:
    cmp rcx, r13
    jae .done
    mov rax, rcx
    shr rax, 12
    mov rdx, [rbx + I_DATA]
    mov rdi, [rdx + rax*8]
    mov rax, HHDM
    add rdi, rax
    lea rsi, [r12 + rcx]
    mov rdx, r13
    sub rdx, rcx
    cmp rdx, 4096
    jbe .n
    mov edx, 4096
.n:
    add rcx, rdx
    xchg rcx, rdx
    rep movsb
    mov rcx, rdx
    jmp .copy
.done:
    test r14, r14               ; il vecchio buffer era nell'heap?
    jz .ok
    mov rdi, r12
    call kfree
.ok:
    xor eax, eax
    jmp .out
.undo:
    push rax
    mov rdi, rbx
    call shm_free
    mov rdi, [rbx + I_DATA]
    cmp qword [rbx + I_CAP], 0
    je .u2
    call kfree
.u2:
    mov [rbx + I_DATA], r12
    mov [rbx + I_SIZE], r13
    mov [rbx + I_CAP], r14
    mov qword [rbx + I_DEV], 0
    pop rax
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; span: rbx = inode, r14 = posizione -> rsi = indirizzo (mappa diretta) del
; byte, rcx = byte fino alla fine della pagina
span:
    mov rax, r14
    shr rax, 12
    mov rsi, [rbx + I_DATA]
    mov rsi, [rsi + rax*8]
    mov rax, HHDM
    add rsi, rax
    mov rax, r14
    and eax, 4095
    add rsi, rax
    mov ecx, 4096
    sub ecx, eax
    ret

; shm_kcopy: rdi = inode, rsi = posizione, rdx = destinazione (kernel),
; rcx = byte. Oltre la fine del file: zeri.
shm_kcopy:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r14, rsi
    mov r12, rdx
    mov r13, rcx
.l:
    test r13, r13
    jz .out
    cmp r14, [rbx + I_SIZE]
    jae .zero
    call span
    cmp rcx, r13
    jbe .n
    mov rcx, r13
.n:
    mov rax, [rbx + I_SIZE]
    sub rax, r14
    cmp rcx, rax
    jbe .n2
    mov rcx, rax
.n2:
    mov rdi, r12
    add r12, rcx
    add r14, rcx
    sub r13, rcx
    rep movsb
    jmp .l
.zero:
    mov rdi, r12
    mov rcx, r13
    xor eax, eax
    rep stosb
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; shm_pread: rdi = inode, rsi = destinazione utente, rdx = offset, rcx = byte
; (dentro il file) -> rax = 0 / -errno. Per mmap privato.
shm_pread:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12, rsi
    mov r14, rdx
    mov r13, rcx
.l:
    xor eax, eax
    test r13, r13
    jz .out
    call span
    cmp rcx, r13
    jbe .n
    mov rcx, r13
.n:
    mov rdi, r12
    mov rdx, rcx
    add r12, rcx
    add r14, rcx
    sub r13, rcx
    call copy_to_user
    test rax, rax
    jz .l
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; shm_read: r8 = file, rsi = buffer utente, rdx = byte
shm_read:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r15, r8
    mov rbx, [r15 + F_INODE]
    mov r12, rsi
    mov r14, [r15 + F_POS]
    xor ebp, ebp
    mov rax, [rbx + I_SIZE]
    sub rax, r14
    jbe .done
    cmp rdx, rax
    jbe .n
    mov rdx, rax
.n:
    mov r13, rdx
.l:
    test r13, r13
    jz .done
    call span
    cmp rcx, r13
    jbe .c
    mov rcx, r13
.c:
    lea rdi, [r12 + rbp]
    mov rdx, rcx
    push rcx
    call copy_to_user
    pop rcx
    test rax, rax
    jnz .err
    add rbp, rcx
    add r14, rcx
    sub r13, rcx
    jmp .l
.err:
    test rbp, rbp
    jz .out
.done:
    mov [r15 + F_POS], r14
    mov rax, rbp
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; shm_write: r8 = file, rsi = buffer utente, rdx = byte
shm_write:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r15, r8
    mov rbx, [r15 + F_INODE]
    mov r12, rsi
    mov r13, rdx
    mov r14, [r15 + F_POS]
    test dword [r15 + F_FLAGS], O_APPEND
    jz .pos
    mov r14, [rbx + I_SIZE]
.pos:
    xor ebp, ebp
    lea rsi, [r14 + r13]
    cmp rsi, [rbx + I_SIZE]
    jbe .l
    mov rdi, rbx
    call shm_resize
    test rax, rax
    jnz .out
.l:
    test r13, r13
    jz .done
    call span
    cmp rcx, r13
    jbe .c
    mov rcx, r13
.c:
    mov rdi, rsi
    lea rsi, [r12 + rbp]
    mov rdx, rcx
    push rcx
    call copy_from_user
    pop rcx
    test rax, rax
    jnz .err
    add rbp, rcx
    add r14, rcx
    sub r13, rcx
    jmp .l
.err:
    test rbp, rbp
    jz .out
.done:
    mov [r15 + F_POS], r14
    mov rax, rbp
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; memfd_create(name, flags) -> fd di un file anonimo a pagine, vuoto
sys_memfd_create:
    push rbx
    push r12
    mov r12d, esi
    mov edi, S_IFREG | 0o600
    call inode_new
    test rax, rax
    jz .nomem
    mov rbx, rax
    mov qword [rbx + I_DEV], DEV_SHM
    mov rdi, rbx
    mov esi, O_RDWR
    call file_new
    test rax, rax
    jz .nomem_i
    mov rbx, rax
    mov rdi, rax
    xor esi, esi
    call fd_alloc
    IFERR .err
    test r12d, MFD_CLOEXEC
    jz .out
    mov byte [fd_cloexec + rax], 1
    jmp .out
.err:
    push rax
    mov rdi, rbx
    call file_put
    pop rax
    jmp .out
.nomem_i:
    mov rdi, rbx
    call kfree
.nomem:
    mov rax, -ENOMEM
.out:
    pop r12
    pop rbx
    ret
