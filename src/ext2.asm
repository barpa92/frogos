; =============================================================================
;  Frog OS - ext2.asm: montaggio di un filesystem ext2 da /dev/vda
;  Per ora in sola lettura: al mount l'albero viene caricato nel filesystem
;  in RAM sotto la cartella di destinazione (blocchi diretti, indiretti e
;  doppi indiretti; cartelle, file, link simbolici anche "veloci").
; =============================================================================
bits 64
%include "vfs.inc"

extern blk_read, blk_present, kmalloc, kfree, inode_new, dir_add, puts
extern get_user_path, resolve_path, upath, upath2

EIO         equ 5
EXT2_MAGIC  equ 0xEF53
INCOMPAT_OK equ 0x2             ; solo "filetype": niente extent, 64 bit, flex_bg...

section .bss
sb:         resb 1024           ; superblocco
ino:        resb 256            ; inode corrente
gdbuf:      resq 1              ; buffer di un blocco (descrittori di gruppo)
blkbuf:     resq 1              ; buffer di un blocco (tabella inode, dati)
ind1:       resq 1              ; blocchi indiretti
ind2:       resq 1
bsize:      resq 1
ipg:        resq 1
isize:      resq 1
gdt_block:  resq 1
ind1_no:    resq 1              ; blocco indiretto gia' in ind1/ind2
ind2_no:    resq 1

section .rodata
s_ext2:     db "ext2", 0
s_ext3:     db "ext3", 0
s_ext4:     db "ext4", 0
s_vda:      db "/dev/vda", 0
msg_feat:   db "ext2: funzioni non supportate (extent/ext4?): usa mke2fs -t ext2", 10, 0

section .text
global sys_mount

; read_block: rax = numero di blocco, rdi = destinazione -> rax = 0 / -EIO
read_block:
    mov rcx, [bsize]
    shr rcx, 9
    imul rax, rcx
    mov rsi, rcx
    mov rdx, rdi
    mov rdi, rax
    jmp blk_read

; read_inode: eax = numero di inode -> copia in "ino"
read_inode:
    push rbx
    push r12
    lea eax, [eax - 1]
    xor edx, edx
    div dword [ipg]             ; eax = gruppo, edx = indice
    mov ebx, edx
    shl eax, 5                  ; 32 byte per descrittore
    xor edx, edx
    div dword [bsize]           ; eax = blocco nella tabella, edx = offset
    mov r12d, edx
    add rax, [gdt_block]
    mov rdi, [gdbuf]
    call read_block
    test rax, rax
    jnz .out
    mov rax, [gdbuf]
    mov eax, [rax + r12 + 8]    ; bg_inode_table
    mov r12, rax
    mov eax, ebx
    imul rax, [isize]
    xor edx, edx
    div qword [bsize]
    add rax, r12
    mov rbx, rdx                ; offset nel blocco
    mov rdi, [blkbuf]
    call read_block
    test rax, rax
    jnz .out
    mov rsi, [blkbuf]
    add rsi, rbx
    mov rdi, ino
    mov rcx, [isize]
    cmp rcx, 256
    jbe .c
    mov ecx, 256
.c:
    rep movsb
    xor eax, eax
.out:
    pop r12
    pop rbx
    ret

; file_block: eax = indice del blocco nel file (inode in "ino") -> eax = blocco
; sul disco (0 = buco), rdx = 0 o -EIO
file_block:
    xor edx, edx
    cmp eax, 12
    jae .ind
    mov eax, [ino + 40 + rax*4]
    ret
.ind:
    sub eax, 12
    mov rcx, [bsize]
    shr rcx, 2                  ; puntatori per blocco
    cmp rax, rcx
    jae .dind
    push rax
    mov eax, [ino + 40 + 12*4]
    mov rdi, [ind1]
    call load_ind1
    pop rcx
    test rax, rax
    jnz .err
    mov rax, [ind1]
    mov eax, [rax + rcx*4]
    xor edx, edx
    ret
.dind:
    sub rax, rcx
    xor edx, edx
    div rcx                     ; rax = primo livello, rdx = secondo
    push rdx
    push rax
    mov eax, [ino + 40 + 13*4]
    call load_ind1
    pop rcx
    test rax, rax
    jnz .err2
    mov rax, [ind1]
    mov eax, [rax + rcx*4]
    call load_ind2
    pop rcx
    test rax, rax
    jnz .err
    mov rax, [ind2]
    mov eax, [rax + rcx*4]
    xor edx, edx
    ret
.err2:
    pop rcx
.err:
    mov rdx, rax
    xor eax, eax
    ret

; load_ind1/load_ind2: eax = blocco -> nel rispettivo buffer (con cache)
load_ind1:
    test eax, eax
    jz .zero
    cmp rax, [ind1_no]
    je .ok
    mov [ind1_no], rax
    mov rdi, [ind1]
    jmp read_block
.zero:
    mov qword [ind1_no], 0
    mov rdi, [ind1]
    jmp zero_block
.ok:
    xor eax, eax
    ret
load_ind2:
    test eax, eax
    jz .zero
    cmp rax, [ind2_no]
    je .ok
    mov [ind2_no], rax
    mov rdi, [ind2]
    jmp read_block
.zero:
    mov qword [ind2_no], 0
    mov rdi, [ind2]
    jmp zero_block
.ok:
    xor eax, eax
    ret
zero_block:
    mov rcx, [bsize]
    xor eax, eax
    rep stosb
    ret

; read_data: rdi = destinazione, rsi = byte (inode in "ino") -> rax = 0/-EIO
read_data:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    xor ebx, ebx                ; indice di blocco
.blk:
    test r13, r13
    jz .ok
    mov eax, ebx
    call file_block
    test rdx, rdx
    jnz .err
    mov rdi, [blkbuf]
    test eax, eax
    jnz .read
    call zero_block             ; buco nel file
    jmp .copy
.read:
    call read_block
    test rax, rax
    jnz .out
.copy:
    mov rcx, [bsize]
    cmp rcx, r13
    jbe .n
    mov rcx, r13
.n:
    mov rsi, [blkbuf]
    mov rdi, r12
    add r12, rcx
    sub r13, rcx
    rep movsb
    inc ebx
    jmp .blk
.ok:
    xor eax, eax
    jmp .out
.err:
    mov rax, rdx
.out:
    pop r13
    pop r12
    pop rbx
    ret

; import_dir: eax = inode ext2 di una cartella, rdi = cartella del VFS
import_dir:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r14, rdi
    call read_inode
    test rax, rax
    jnz .out
    mov r13d, [ino + 4]         ; dimensione della cartella
    mov rdi, r13
    call kmalloc
    test rax, rax
    jz .nomem
    mov rbx, rax
    mov rdi, rax
    mov rsi, r13
    call read_data
    test rax, rax
    jnz .free
    xor r12d, r12d              ; posizione nelle voci
.entry:
    lea rax, [r12 + 8]
    cmp rax, r13
    ja .done
    lea rbp, [rbx + r12]        ; voce: inode, rec_len, name_len, tipo, nome
    movzx eax, word [rbp + 4]
    test eax, eax
    jz .done
    add r12, rax
    mov eax, [rbp]
    test eax, eax
    jz .entry
    movzx edx, byte [rbp + 6]
    cmp edx, 1                  ; "." e ".."
    jne .name
    cmp byte [rbp + 8], '.'
    je .entry
.name:
    cmp edx, 2
    jne .child
    cmp word [rbp + 8], '..'
    je .entry
.child:
    call read_inode             ; eax = inode figlio
    test rax, rax
    jnz .free
    movzx edi, word [ino]       ; i_mode: stessa codifica di Linux
    mov r15d, edi
    call inode_new
    test rax, rax
    jz .free_nomem
    mov ecx, [ino + 16]         ; i_mtime
    mov [rax + I_MTIME], rcx
    push rax
    mov rdi, r14
    lea rsi, [rbp + 8]
    movzx edx, byte [rbp + 6]
    mov rcx, rax
    call dir_add
    pop rcx
    test rax, rax
    jnz .free
    mov eax, r15d
    and eax, S_IFMT
    cmp eax, S_IFDIR
    je .subdir
    cmp eax, S_IFLNK
    je .link
    cmp eax, S_IFREG
    jne .entry
    mov eax, [ino + 4]          ; file: contenuto nell'heap
    test eax, eax
    jz .entry
    push rcx
    push rax
    mov rdi, rax
    call kmalloc
    pop rdx
    pop rcx
    test rax, rax
    jz .free_nomem
    mov [rcx + I_DATA], rax
    mov [rcx + I_SIZE], rdx
    mov [rcx + I_CAP], rdx
    mov rdi, rax
    mov rsi, rdx
    call read_data
    test rax, rax
    jnz .free
    jmp .entry
.link:
    mov eax, [ino + 4]
    push rcx
    push rax
    lea rdi, [rax + 1]
    call kmalloc
    pop rdx
    pop rcx
    test rax, rax
    jz .free_nomem
    mov [rcx + I_DATA], rax
    mov [rcx + I_SIZE], rdx
    lea rsi, [rdx + 1]
    mov [rcx + I_CAP], rsi
    mov byte [rax + rdx], 0
    cmp edx, 60                 ; link "veloce": la destinazione sta nell'inode
    jae .slow
    mov rdi, rax
    mov rsi, ino + 40
    mov rcx, rdx
    rep movsb
    jmp .entry
.slow:
    mov rdi, rax
    mov rsi, rdx
    call read_data
    test rax, rax
    jnz .free
    jmp .entry
.subdir:
    mov [rcx + I_PARENT], r14
    mov eax, [rbp]
    mov rdi, rcx
    call import_dir             ; ricorsione (letture nuove dell'inode)
    test rax, rax
    jnz .free
    jmp .entry
.done:
    xor eax, eax
.free:
    push rax
    mov rdi, rbx
    call kfree
    pop rax
    jmp .out
.free_nomem:
    mov rax, -ENOMEM
    jmp .free
.nomem:
    mov rax, -ENOMEM
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; streq_k: rsi, rdi -> ZF = 1 se uguali
streq_k:
    mov al, [rsi]
    cmp al, [rdi]
    jne .out
    inc rsi
    inc rdi
    test al, al
    jnz streq_k
.out:
    ret

; mount(source, target, fstype, flags, data)
sys_mount:
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13, rdx
    cmp qword [blk_present], 0
    mov rax, -ENODEV
    je .out
    mov rsi, rdi                ; sorgente: /dev/vda
    mov rdi, upath
    call get_user_path
    IFERR .out
    mov rsi, upath
    mov rdi, s_vda
    call streq_k
    mov rax, -ENOENT
    jne .out
    mov rsi, r13                ; tipo: ext2 (ext3/ext4 solo se compatibili)
    mov rdi, upath2
    call get_user_path
    IFERR .out
    mov rax, -ENODEV
    mov rsi, upath2
    mov rdi, s_ext2
    call streq_k
    je .type_ok
    mov rsi, upath2
    mov rdi, s_ext3
    call streq_k
    je .type_ok
    mov rsi, upath2
    mov rdi, s_ext4
    call streq_k
    mov rax, -ENODEV
    jne .out
.type_ok:
    mov edi, AT_FDCWD           ; destinazione: una cartella
    mov rsi, r12
    mov edx, NF_FOLLOW
    mov rcx, upath
    call resolve_path
    IFERR .out
    mov rbx, rax
    mov ecx, [rbx + I_MODE]
    and ecx, S_IFMT
    cmp ecx, S_IFDIR
    mov rax, -ENOTDIR
    jne .out
    xor edi, edi                ; superblocco: byte 1024-2047
    mov edi, 2
    mov esi, 2
    mov rdx, sb
    call blk_read
    test rax, rax
    jnz .out
    mov rax, -EINVAL
    cmp word [sb + 56], EXT2_MAGIC
    jne .out
    test dword [sb + 96], ~INCOMPAT_OK
    jz .feat_ok
    mov rsi, msg_feat
    call puts
    mov rax, -EINVAL
    jmp .out
.feat_ok:
    mov ecx, [sb + 24]
    mov eax, 1024
    shl eax, cl
    mov [bsize], rax
    mov eax, [sb + 40]
    mov [ipg], rax
    mov eax, 128
    cmp dword [sb + 76], 1      ; revisione >= 1: dimensione dell'inode scritta
    jb .isz
    movzx eax, word [sb + 88]
.isz:
    mov [isize], rax
    mov eax, [sb + 20]          ; descrittori dopo il superblocco
    inc eax
    mov [gdt_block], rax
    xor eax, eax
    mov [ind1_no], rax
    mov [ind2_no], rax
    mov rdi, [bsize]            ; quattro buffer da un blocco
    call kmalloc
    mov [gdbuf], rax
    mov rdi, [bsize]
    call kmalloc
    mov [blkbuf], rax
    mov rdi, [bsize]
    call kmalloc
    mov [ind1], rax
    mov rdi, [bsize]
    call kmalloc
    mov [ind2], rax
    mov rax, -ENOMEM
    cmp qword [gdbuf], 0
    je .out
    cmp qword [blkbuf], 0
    je .out
    cmp qword [ind1], 0
    je .out
    cmp qword [ind2], 0
    je .out
    mov eax, 2                  ; inode 2 = radice
    mov rdi, rbx
    call import_dir
    push rax
    mov rdi, [gdbuf]
    call kfree
    mov rdi, [blkbuf]
    call kfree
    mov rdi, [ind1]
    call kfree
    mov rdi, [ind2]
    call kfree
    pop rax
.out:
    pop r13
    pop r12
    pop rbx
    ret
