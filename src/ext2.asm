; =============================================================================
;  Frog OS - ext2.asm: filesystem ext2 vero su /dev/vda, in lettura e scrittura
;
;  Il VFS in RAM fa da cache dei nomi (come la dcache di Linux): una cartella
;  ext2 viene letta dal disco solo la prima volta che serve (dir_ready), e gli
;  inode caricati stanno in una piccola tabella hash, cosi' i link fisici
;  puntano allo stesso inode del VFS.
;
;  I dati dei file non restano in RAM: read/write vanno ai blocchi del disco
;  (piu' blocchi contigui in una sola richiesta). I metadati - bitmap,
;  tabelle degli inode, blocchi indiretti, blocchi delle cartelle - passano
;  da una cache write-back di 32 blocchi; superblocco e descrittori di gruppo
;  stanno in memoria. Tutto viene scritto da ext2_sync: con sync/fsync,
;  umount, allo spegnimento, dopo 1 s di CPU ferma (ext2_idle, dallo
;  scheduler) o dopo 3 s di lavoro continuo. Come il driver ext2 di Linux.
;
;  Sul disco: blocchi diretti, indiretti e doppi indiretti; voci di directory
;  a lunghezza variabile (con "filetype"). Le directory con indice htree
;  vengono trattate come lineari e alla prima modifica perdono l'indice,
;  come fa Linux. Un inode senza piu' link sparisce dal disco solo quando
;  l'ultimo file aperto su di lui viene chiuso.
; =============================================================================
bits 64
%include "vfs.inc"

extern blk_read, blk_write, blk_present, kmalloc, kfree, inode_new, puts
extern dir_link_mem, now_sec, strlen, get_user_path, resolve_path, build_path
extern copy_to_user, copy_from_user, fd_get, upath, upath2, cwd_buf
extern pmm_usable_frames, pmm_free_frames, ticks

EXT2_MAGIC  equ 0xEF53
INCOMPAT_OK equ 0x2             ; solo "filetype": niente extent, 64 bit, flex_bg...
ROCOMPAT_OK equ 0x3             ; sparse_super, large_file: si puo' scrivere
INDEX_FL    equ 0x1000          ; directory con indice htree
MS_RDONLY   equ 1
MS_REMOUNT  equ 0x20
HBUCKETS    equ 64
NB          equ 32              ; blocchi nella cache dei metadati
FLUSH_IDLE  equ 100             ; a CPU ferma: scrive dopo 1 s
FLUSH_BUSY  equ 300             ; durante il lavoro: dopo 3 s

; superblocco
SB_INODES   equ 0
SB_BLOCKS   equ 4
SB_RBLOCKS  equ 8
SB_FREEB    equ 12
SB_FREEI    equ 16
SB_FIRST    equ 20
SB_LOGBS    equ 24
SB_BPG      equ 32
SB_IPG      equ 40
SB_MTIME    equ 44
SB_WTIME    equ 48
SB_MNTCNT   equ 52
SB_MAGIC    equ 56
SB_STATE    equ 58
SB_REV      equ 76
SB_ISIZE    equ 88
SB_INCOMPAT equ 96
SB_ROCOMPAT equ 100
SB_VOLNAME  equ 120
; descrittore di gruppo (32 byte)
GD_BBITMAP  equ 0
GD_IBITMAP  equ 4
GD_ITABLE   equ 8
GD_FREEB    equ 12
GD_FREEI    equ 14
GD_DIRS     equ 16
; inode sul disco
IN_MODE     equ 0
IN_UID      equ 2
IN_SIZE     equ 4
IN_ATIME    equ 8
IN_CTIME    equ 12
IN_MTIME    equ 16
IN_DTIME    equ 20
IN_GID      equ 24
IN_LINKS    equ 26
IN_BLOCKS   equ 28
IN_FLAGS    equ 32
IN_BLOCK    equ 40
IN_ACL      equ 104
IN_SIZEHI   equ 108

section .bss
sb:         resb 1024           ; superblocco (byte 1024-2047 del disco)
ino:        resb 1024           ; l'inode su cui si lavora ("cur_ino")
icache:     resq HBUCKETS       ; inode ext2 presenti nel VFS
mounted:    resq 1              ; inode del VFS su cui e' montato (0 = niente)
ro:         resq 1              ; montato in sola lettura
bsize:      resq 1              ; byte per blocco
bspb:       resq 1              ; settori per blocco
ppb:        resq 1              ; puntatori per blocco
ipg:        resq 1
bpg:        resq 1
ngroups:    resq 1
isize:      resq 1
first_data: resq 1
gdt_block:  resq 1
gdt_nblk:   resq 1
gdt:        resq 1              ; tutti i descrittori di gruppo
dbuf:       resq 1              ; buffer di un blocco: dati e directory
bmbuf:      resq 1              ; bitmap
itbuf:      resq 1              ; tabella degli inode
zbuf:       resq 1              ; un blocco di zeri
ind1:       resq 1              ; blocco indiretto (livello 1) e il suo numero:
ind1_no:    resq 1              ; le due variabili devono restare vicine
ind2:       resq 1
ind2_no:    resq 1
cur_ino:    resq 1
bmap_new:   resq 1
sbuf:       resq 1              ; 4 KiB: piu' blocchi contigui in una richiesta
bc_no:      resq NB             ; cache dei metadati: numero del blocco (0 = vuoto)
bc_buf:     resq NB
bc_dirty:   resq NB
bc_lru:     resq NB
bc_clock:   resq 1
dirty_since: resq 1             ; tick della prima modifica non ancora scritta
sb_dirty:   resq 1
bm_ptr:     resq 1
gdt_dirty:  resq 1
orig_state: resq 1
saved:      resq 6              ; cartella coperta dal mount: figli, mode, mtime, ino, size, nlink
global ext2_mnt_line
ext2_mnt_line: resb 320         ; riga per /proc/mounts

section .rodata
s_ext2:     db "ext2", 0
s_ext3:     db "ext3", 0
s_ext4:     db "ext4", 0
s_vda:      db "/dev/vda", 0
s_dotdot:   db "..", 0
s_mnt1:     db "/dev/vda ", 0
s_mnt_rw:   db " ext2 rw,relatime 0 0", 10, 0
s_mnt_ro:   db " ext2 ro,relatime 0 0", 10, 0
msg_feat:   db "ext2: funzioni non supportate (extent/ext4?): usa mke2fs -t ext2", 10, 0
msg_rofeat: db "ext2: funzioni sconosciute, montato in sola lettura", 10, 0
msg_eio:    db "ext2: errore di lettura di una cartella", 10, 0
; tipo del VFS (mode >> 12) -> EXT2_FT_*
ftype:      db 0, 5, 3, 0, 2, 0, 4, 0, 1, 0, 7, 0, 6, 0, 0, 0

section .text
global sys_mount, sys_umount2, sys_statfs, sys_fstatfs
global ext2_load_dir, ext2_link, ext2_unlink, ext2_evict, ext2_read, ext2_write
global ext2_truncate, ext2_dirty, ext2_slurp, ext2_check_rm, ext2_check_link
global ext2_check_write, ext2_shutdown, ext2_idle, sys_sync

; ============================================================================
;  Blocchi
; ============================================================================
; read_blk / write_blk: eax = blocco, rdi = buffer -> rax = 0 / -EIO
read_blk:
    mov rdx, rdi
    mov ecx, eax
    imul rcx, [bspb]
    mov rdi, rcx
    mov rsi, [bspb]
    jmp blk_read
write_blk:
    test eax, eax               ; il blocco 0 non si scrive mai (superblocco
    jz .bad                     ; con blocchi da 4 KiB): sarebbe un bug
    mov rdx, rdi
    mov ecx, eax
    imul rcx, [bspb]
    mov rdi, rcx
    mov rsi, [bspb]
    jmp blk_write
.bad:
    mov rax, -EIO
    ret

; flush_meta: riscrive superblocco e descrittori se sono cambiati
flush_meta:
    cmp qword [sb_dirty], 0
    je .gd
    mov qword [sb_dirty], 0
    call now_sec
    mov [sb + SB_WTIME], eax
    mov edi, 2
    mov esi, 2
    mov rdx, sb
    call blk_write
.gd:
    cmp qword [gdt_dirty], 0
    je .out
    mov qword [gdt_dirty], 0
    mov rdi, [gdt_block]
    imul rdi, [bspb]
    mov rsi, [gdt_nblk]
    imul rsi, [bspb]
    mov rdx, [gdt]
    call blk_write
.out:
    ret

inval_ind:
    mov qword [ind1_no], 0
    mov qword [ind2_no], 0
    ret

; load_cached: eax = blocco, rdi = coppia (buffer, numero) -> rax = 0 / -EIO
load_cached:
    mov eax, eax
    cmp rax, [rdi + 8]
    je .ok
    push rdi
    push rax
    mov rdi, [rdi]
    call read_blk
    pop rcx
    pop rdi
    test rax, rax
    jnz .err
    mov [rdi + 8], rcx
    ret
.err:
    mov qword [rdi + 8], 0
    ret
.ok:
    xor eax, eax
    ret

; ============================================================================
;  Cache dei metadati (write-back)
;  Bitmap, tabelle degli inode, blocchi indiretti e blocchi delle cartelle
;  passano da qui e vengono scritti sul disco da ext2_sync: con sync, fsync,
;  umount, allo spegnimento, oppure da soli dopo qualche secondo. I dati dei
;  file invece vanno subito sul disco e non entrano mai nella cache.
; ============================================================================
; bc_find: eax = blocco -> rcx = posto nella cache o -1
bc_find:
    mov eax, eax
    xor ecx, ecx
.l:
    cmp rcx, NB
    jae .no
    cmp [bc_no + rcx*8], rax
    je .yes
    inc rcx
    jmp .l
.no:
    mov rcx, -1
.yes:
    ret

; bget: eax = blocco -> rax = buffer nella cache o -EIO
; bgetz: lo stesso, ma senza leggere: il contenuto riparte da zero
bget:
    xor edx, edx
    jmp bget_common
bgetz:
    mov edx, 1
bget_common:
    push rbx
    push r12
    push r13
    mov r12d, eax
    mov r13d, edx
    test eax, eax
    jz .eio
    call bc_find
    test rcx, rcx
    js .miss
    mov rbx, rcx
    test r13d, r13d
    jz .hit
    mov rdi, [bc_buf + rbx*8]
    mov rcx, [bsize]
    xor eax, eax
    rep stosb
.hit:
    inc qword [bc_clock]
    mov rax, [bc_clock]
    mov [bc_lru + rbx*8], rax
    mov rax, [bc_buf + rbx*8]
    jmp .out
.miss:                          ; posto libero, altrimenti il meno usato
    xor ebx, ebx
    mov rdx, -1
    xor ecx, ecx
.v:
    cmp rcx, NB
    jae .victim
    cmp qword [bc_no + rcx*8], 0
    je .empty
    mov rax, [bc_lru + rcx*8]
    cmp rax, rdx
    jae .vn
    mov rdx, rax
    mov rbx, rcx
.vn:
    inc rcx
    jmp .v
.empty:
    mov rbx, rcx
.victim:
    cmp qword [bc_dirty + rbx*8], 0
    je .load
    mov eax, [bc_no + rbx*8]
    mov rdi, [bc_buf + rbx*8]
    call write_blk
    test rax, rax
    jnz .eio
    mov qword [bc_dirty + rbx*8], 0
.load:
    mov qword [bc_no + rbx*8], 0
    mov rdi, [bc_buf + rbx*8]
    test r13d, r13d
    jnz .zero
    mov eax, r12d
    call read_blk
    test rax, rax
    jnz .eio
    jmp .set
.zero:
    mov rcx, [bsize]
    xor eax, eax
    rep stosb
.set:
    mov [bc_no + rbx*8], r12
    jmp .hit
.eio:
    mov rax, -EIO
.out:
    pop r13
    pop r12
    pop rbx
    ret

; bmark: eax = blocco nella cache -> da scrivere
bmark:
    call bc_find
    test rcx, rcx
    js .out
    mov qword [bc_dirty + rcx*8], 1
    cmp qword [dirty_since], 0
    jne .out
    mov rax, [ticks]
    inc rax
    mov [dirty_since], rax
.out:
    ret

; bforget: eax = blocco liberato -> fuori dalla cache senza scriverlo
bforget:
    call bc_find
    test rcx, rcx
    js .out
    mov qword [bc_no + rcx*8], 0
    mov qword [bc_dirty + rcx*8], 0
.out:
    ret

; ext2_sync: tutto cio' che e' in memoria va sul disco
ext2_sync:
    cmp qword [mounted], 0
    je .out
    push rbx
    xor ebx, ebx
.l:
    cmp rbx, NB
    jae .meta
    cmp qword [bc_dirty + rbx*8], 0
    je .n
    mov eax, [bc_no + rbx*8]
    mov rdi, [bc_buf + rbx*8]
    call write_blk
    mov qword [bc_dirty + rbx*8], 0
.n:
    inc rbx
    jmp .l
.meta:
    call flush_meta
    mov qword [dirty_since], 0
    pop rbx
.out:
    ret

; maybe_flush: alla fine di un'operazione, scrive se le modifiche sono vecchie
maybe_flush:
    mov rax, [dirty_since]
    test rax, rax
    jz .out
    mov rcx, [ticks]
    sub rcx, rax
    cmp rcx, FLUSH_BUSY
    jae ext2_sync
.out:
    ret

; ext2_idle: chiamata dallo scheduler quando la CPU non ha niente da fare
ext2_idle:
    mov rax, [dirty_since]
    test rax, rax
    jz .out
    mov rcx, [ticks]
    sub rcx, rax
    cmp rcx, FLUSH_IDLE
    jae ext2_sync
.out:
    ret

; sync() / fsync(fd) / fdatasync(fd) / syncfs(fd)
sys_sync:
    call ext2_sync
    xor eax, eax
    ret

; ============================================================================
;  Allocazione: bitmap di blocchi e di inode
; ============================================================================
; goal_group: -> rax = gruppo di cur_ino (dove conviene allocare)
goal_group:
    mov eax, [cur_ino]
    test eax, eax
    jz .out
    dec eax
    xor edx, edx
    div dword [ipg]
.out:
    ret

; ALLOC nome, campo bitmap, campo liberi, campo liberi nel sb, per gruppo,
;       totale (espressione in rax), base
; -> eax = elemento allocato (0 se pieno). edi = 1 per una directory (inode).
%macro ALLOC 7
%1:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov ebp, edi
    call goal_group
    mov r12, rax
    xor r13d, r13d
.grp:
    cmp r13, [ngroups]
    jae .full
    lea rax, [r12 + r13]
    xor edx, edx
    div qword [ngroups]
    mov r14, rdx                ; gruppo
    mov rbx, r14
    shl rbx, 5
    add rbx, [gdt]
    cmp word [rbx + %3], 0
    je .nextg
    mov eax, [rbx + %2]
    call bget
    cmp rax, -4095
    jae .full
    mov [bm_ptr], rax
    %6                          ; rax = elementi totali dopo la base
    mov rcx, r14
    imul rcx, [%5]
    sub rax, rcx
    cmp rax, [%5]
    jbe .n
    mov rax, [%5]
.n:
    mov r15, rax                ; elementi in questo gruppo
    xor ecx, ecx
    mov rdi, [bm_ptr]
.bit:
    cmp rcx, r15
    jae .nextg
    test cl, 63                 ; 64 elementi occupati alla volta
    jnz .one
    lea rax, [rcx + 64]
    cmp rax, r15
    ja .one
    mov rax, rcx
    shr rax, 3
    cmp qword [rdi + rax], -1
    jne .one
    add rcx, 64
    jmp .bit
.one:
    bt qword [rdi], rcx
    jnc .found
    inc rcx
    jmp .bit
.found:
    bts qword [rdi], rcx
    push rcx
    mov eax, [rbx + %2]
    call bmark
    pop rcx
    dec word [rbx + %3]
    dec dword [sb + %4]
%if %3 = GD_FREEI
    test ebp, ebp
    jz .nodir
    inc word [rbx + GD_DIRS]
.nodir:
%endif
    mov qword [sb_dirty], 1
    mov qword [gdt_dirty], 1
    mov rax, r14
    imul rax, [%5]
    add rax, rcx
    add rax, %7
    jmp .out
.nextg:
    inc r13
    jmp .grp
.full:
    xor eax, eax
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
%endmacro

%macro TOTAL_BLOCKS 0
    mov eax, [sb + SB_BLOCKS]
    sub rax, [first_data]
%endmacro
%macro TOTAL_INODES 0
    mov eax, [sb + SB_INODES]
%endmacro

ALLOC balloc, GD_BBITMAP, GD_FREEB, SB_FREEB, bpg, TOTAL_BLOCKS, [first_data]
ALLOC ialloc, GD_IBITMAP, GD_FREEI, SB_FREEI, ipg, TOTAL_INODES, 1

; FREE nome, campo bitmap, campo liberi, campo liberi nel sb, per gruppo, base
; eax = elemento da liberare, edx = 1 se era una directory (inode)
%macro FREE 6
%1:
    push rbx
    push r12
    push r13
    mov r13d, edx
    mov eax, eax
    sub rax, %6
    jb .out
    xor edx, edx
    div qword [%5]
    mov r12, rdx                ; bit
    mov rbx, rax
    cmp rbx, [ngroups]
    jae .out
    shl rbx, 5
    add rbx, [gdt]
    mov eax, [rbx + %2]
    call bget
    cmp rax, -4095
    jae .out
    btr qword [rax], r12
    jnc .out                    ; era gia' libero: non contarlo due volte
    mov eax, [rbx + %2]
    call bmark
    inc word [rbx + %3]
    inc dword [sb + %4]
%if %3 = GD_FREEI
    test r13d, r13d
    jz .nodir
    dec word [rbx + GD_DIRS]
.nodir:
%endif
    mov qword [sb_dirty], 1
    mov qword [gdt_dirty], 1
.out:
    pop r13
    pop r12
    pop rbx
    ret
%endmacro

FREE bfree_raw, GD_BBITMAP, GD_FREEB, SB_FREEB, bpg, [first_data]
FREE ifree, GD_IBITMAP, GD_FREEI, SB_FREEI, ipg, 1

; bfree: eax = blocco dell'inode corrente (i_blocks cala)
bfree:
    mov ecx, [bspb]
    sub [ino + IN_BLOCKS], ecx
    push rax
    call bforget                ; un blocco libero non deve restare in cache
    pop rax
    jmp bfree_raw

; ============================================================================
;  Inode sul disco
; ============================================================================
; iloc: eax = inode -> rax = blocco della tabella, rdx = offset nel blocco
iloc:
    dec eax
    xor edx, edx
    div dword [ipg]
    mov ecx, edx
    shl rax, 5
    add rax, [gdt]
    mov eax, [rax + GD_ITABLE]
    mov r8, rax
    mov eax, ecx
    imul rax, [isize]
    xor edx, edx
    div qword [bsize]
    add rax, r8
    ret

; iread: eax = inode -> "ino" (e cur_ino) ; rax = 0 / -EIO
iread:
    push rbx
    mov eax, eax
    mov [cur_ino], rax
    call iloc
    mov rbx, rdx
    call bget
    cmp rax, -4095
    jae .out
    mov rsi, rax
    add rsi, rbx
    mov rdi, ino
    mov rcx, [isize]
    rep movsb
    xor eax, eax
.out:
    pop rbx
    ret

; iwrite: riscrive "ino" su cur_ino -> rax = 0 / -EIO
iwrite:
    push rbx
    push r12
    mov eax, [cur_ino]
    call iloc
    mov r12, rax
    mov rbx, rdx
    call bget
    cmp rax, -4095
    jae .out
    lea rdi, [rax + rbx]
    mov rsi, ino
    mov rcx, [isize]
    rep movsb
    mov eax, r12d
    call bmark
    xor eax, eax
.out:
    pop r12
    pop rbx
    ret

; touch_ino: ctime e mtime di "ino" = adesso
touch_ino:
    call now_sec
    mov [ino + IN_CTIME], eax
    mov [ino + IN_MTIME], eax
    ret

; ilinks_add: eax = inode, edx = +1/-1 -> eax = nuovo numero di link
ilinks_add:
    push rbx
    mov ebx, edx
    call iread
    test rax, rax
    jnz .out
    add [ino + IN_LINKS], bx
    call now_sec
    mov [ino + IN_CTIME], eax
    call iwrite
.out:
    movzx eax, word [ino + IN_LINKS]
    pop rbx
    ret

; ============================================================================
;  bmap: dal blocco logico del file al blocco sul disco
; ============================================================================
; bmap: eax = blocco logico dell'inode in "ino", edx = 1 per allocare
; -> rax = blocco (0 = buco), rdx = 0 o -errno. [bmap_new] = 1 se il blocco
; di dati e' appena stato allocato (il chiamante lo azzera o lo riempie).
bmap:
    push rbx
    push r12
    push r13
    push r14
    mov r12d, edx
    mov qword [bmap_new], 0
    mov eax, eax
    cmp rax, 12
    jae .ind
    lea rbx, [ino + IN_BLOCK + rax*4]
    xor r13d, r13d              ; il puntatore sta nell'inode
    jmp .data
.ind:
    sub rax, 12
    mov rcx, [ppb]
    cmp rax, rcx
    jae .dind
    mov r14, rax
    lea rbx, [ino + IN_BLOCK + 12*4]
    xor r13d, r13d
    call ensure_meta
    test rdx, rdx
    jnz .out
    test eax, eax
    jz .out
    mov r13d, eax
    call bget
    cmp rax, -4095
    jae .eio
    lea rbx, [rax + r14*4]
    jmp .data
.dind:
    sub rax, rcx
    imul rcx, rcx
    cmp rax, rcx
    jae .fbig
    xor edx, edx
    div qword [ppb]
    mov r14, rdx                ; indice nel secondo livello
    push rax                    ; indice nel primo livello
    lea rbx, [ino + IN_BLOCK + 13*4]
    xor r13d, r13d
    call ensure_meta
    pop rcx
    test rdx, rdx
    jnz .out
    test eax, eax
    jz .out
    push rcx
    mov r13d, eax
    call bget
    pop rcx
    cmp rax, -4095
    jae .eio
    lea rbx, [rax + rcx*4]
    call ensure_meta
    test rdx, rdx
    jnz .out
    test eax, eax
    jz .out
    mov r13d, eax
    call bget
    cmp rax, -4095
    jae .eio
    lea rbx, [rax + r14*4]
.data:
    mov eax, [rbx]
    test eax, eax
    jnz .ok
    test r12d, r12d
    jz .ok
    call balloc
    test eax, eax
    jz .nospc
    mov [rbx], eax
    mov qword [bmap_new], 1
    mov ecx, [bspb]
    add [ino + IN_BLOCKS], ecx
    push rax
    call write_owner
    pop rcx
    test rax, rax
    jnz .eio
    mov eax, ecx
.ok:
    xor edx, edx
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.nospc:
    mov rdx, -ENOSPC
    xor eax, eax
    jmp .out
.fbig:
    mov rdx, -EFBIG
    xor eax, eax
    jmp .out
.eio:
    mov rdx, -EIO
    xor eax, eax
    jmp .out

; ensure_meta (per bmap): rbx = puntatore, r13 = blocco in cui sta (0 = inode),
; r12d = allocare?
; -> eax = blocco indiretto (0 = buco), rdx = 0 o -errno
ensure_meta:
    mov eax, [rbx]
    test eax, eax
    jnz .have
    test r12d, r12d
    jz .have
    call balloc
    test eax, eax
    jz .nospc
    mov [rbx], eax
    mov ecx, [bspb]
    add [ino + IN_BLOCKS], ecx
    push rax
    call bgetz                  ; un blocco indiretto nuovo vale zero
    mov eax, [rsp]
    call bmark
    call write_owner
    pop rax
.have:
    xor edx, edx
    ret
.nospc:
    mov rdx, -ENOSPC
    xor eax, eax
    ret

; write_owner: r13 = 0 (inode: lo scrive il chiamante) o blocco da segnare
write_owner:
    xor eax, eax
    test r13, r13
    jz .out
    mov eax, r13d
    call bmark
    xor eax, eax
.out:
    ret

; read_k: rdi = destinazione (kernel), rsi = byte dall'inizio dell'inode in
; "ino", edx = 1 per una cartella (i suoi blocchi passano dalla cache)
; -> rax = 0 / -errno
read_k:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rdi
    mov r13, rsi
    mov r14d, edx
    xor ebx, ebx
.blk:
    test r13, r13
    jz .ok
    mov eax, ebx
    xor edx, edx
    call bmap
    test rdx, rdx
    jnz .err
    mov rcx, [bsize]
    cmp rcx, r13
    jbe .n
    mov rcx, r13
.n:
    test eax, eax
    jnz .read
    mov rdi, r12                ; buco: zeri
    push rcx
    xor eax, eax
    rep stosb
    pop rcx
    jmp .next
.read:
    test r14d, r14d
    jz .direct
    push rcx
    call bget
    pop rcx
    cmp rax, -4095
    jae .out
    mov rsi, rax
    mov rdi, r12
    push rcx
    rep movsb
    pop rcx
    jmp .next
.direct:
    cmp rcx, [bsize]
    jne .partial
    mov rdi, r12                ; blocco intero: direttamente a destinazione
    push rcx
    call read_blk
    pop rcx
    test rax, rax
    jnz .out
    jmp .next
.partial:
    push rcx
    mov rdi, [dbuf]
    call read_blk
    pop rcx
    test rax, rax
    jnz .out
    mov rsi, [dbuf]
    mov rdi, r12
    push rcx
    rep movsb
    pop rcx
.next:
    add r12, rcx
    sub r13, rcx
    inc ebx
    jmp .blk
.ok:
    xor eax, eax
    jmp .out
.err:
    mov rax, rdx
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  Liberare i blocchi di un file (troncamento e cancellazione)
; ============================================================================
; free_from: rdi = primo blocco logico da liberare (inode in "ino")
free_from:
    push rbx
    push r12
    mov r12, rdi
    mov rbx, rdi
.direct:
    cmp rbx, 12
    jae .single
    mov eax, [ino + IN_BLOCK + rbx*4]
    test eax, eax
    jz .dn
    mov dword [ino + IN_BLOCK + rbx*4], 0
    xor edx, edx
    call bfree
.dn:
    inc rbx
    jmp .direct
.single:
    mov rax, r12
    sub rax, 12
    jae .s1
    xor eax, eax
.s1:
    mov rsi, rax
    lea rdi, [ino + IN_BLOCK + 12*4]
    mov edx, 1
    call free_ind
    mov rax, r12
    sub rax, 12
    jb .z
    sub rax, [ppb]
    jae .d1
.z:
    xor eax, eax
.d1:
    mov rsi, rax
    lea rdi, [ino + IN_BLOCK + 13*4]
    mov edx, 2
    call free_ind
    call inval_ind
    pop r12
    pop rbx
    ret

; free_ind: rdi = puntatore al blocco indiretto, rsi = primo blocco di dati
; da liberare sotto di lui, edx = livello (1 o 2). Se rsi = 0 libera anche
; il blocco indiretto e azzera il puntatore.
free_ind:
    mov eax, [rdi]
    test eax, eax
    jz .ret
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    mov rdi, [bsize]
    call kmalloc
    test rax, rax
    jz .out
    mov r14, rax                ; copia privata: la ricorsione usa la cache
    mov eax, [rbx]
    call bget
    cmp rax, -4095
    jae .free
    mov rsi, rax
    mov rdi, r14
    mov rcx, [bsize]
    rep movsb
    mov rbp, 1                  ; blocchi di dati per puntatore
    cmp r13d, 1
    je .span
    mov rbp, [ppb]
.span:
    mov rax, r12
    xor edx, edx
    div rbp
    mov r15, rax                ; primo puntatore
    push rdx                    ; offset dentro il primo
.ptr:
    cmp r15, [ppb]
    jae .done
    mov eax, [r14 + r15*4]
    test eax, eax
    jz .np
    cmp r13d, 1
    jne .sub
    mov dword [r14 + r15*4], 0
    xor edx, edx
    call bfree
    jmp .np
.sub:
    lea rdi, [r14 + r15*4]
    mov rsi, [rsp]
    mov edx, 1
    call free_ind
.np:
    mov qword [rsp], 0          ; dal secondo puntatore in poi: tutto
    inc r15
    jmp .ptr
.done:
    pop rdx
    test r12, r12
    jnz .keep
    mov eax, [rbx]
    mov dword [rbx], 0
    xor edx, edx
    call bfree
    jmp .free
.keep:
    mov eax, [rbx]
    call bget
    cmp rax, -4095
    jae .free
    mov rdi, rax
    mov rsi, r14
    mov rcx, [bsize]
    rep movsb
    mov eax, [rbx]
    call bmark
.free:
    mov rdi, r14
    call kfree
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
.ret:
    ret

; is_fast_link: "ino" e' un link simbolico con la destinazione nell'inode?
; -> ZF = 1 se si'
is_fast_link:
    movzx eax, word [ino + IN_MODE]
    and eax, S_IFMT
    cmp eax, S_IFLNK
    jne .out                    ; ZF = 0
    xor eax, eax
    cmp dword [ino + IN_ACL], 0
    je .cmp
    mov eax, [bspb]
.cmp:
    cmp [ino + IN_BLOCKS], eax
.out:
    ret

; delete_disk: eax = inode senza piu' link: libera blocchi e inode
delete_disk:
    push rbx
    push r12
    mov ebx, eax
    call iread
    test rax, rax
    jnz .out
    call is_fast_link
    je .blocks_done
    xor edi, edi
    call free_from
.blocks_done:
    mov eax, [ino + IN_ACL]     ; attributi estesi: blocco condiviso con contatore
    test eax, eax
    jz .noacl
    mov r12d, eax
    mov rdi, [dbuf]
    call read_blk
    test rax, rax
    jnz .acl_done
    mov rdi, [dbuf]
    cmp dword [rdi + 4], 1
    jbe .acl_free
    dec dword [rdi + 4]
    mov eax, r12d
    call write_blk
    jmp .acl_done
.acl_free:
    mov eax, r12d
    xor edx, edx
    call bfree
.acl_done:
    mov dword [ino + IN_ACL], 0
.noacl:
    mov word [ino + IN_LINKS], 0
    mov dword [ino + IN_SIZE], 0
    call now_sec
    mov [ino + IN_DTIME], eax
    mov [ino + IN_CTIME], eax
    call iwrite
    movzx edx, word [ino + IN_MODE]
    and edx, S_IFMT
    cmp edx, S_IFDIR
    sete dl
    movzx edx, dl
    mov eax, ebx
    call ifree
    call maybe_flush
.out:
    pop r12
    pop rbx
    ret

; ============================================================================
;  Voci di directory
; ============================================================================
; fill_entry: r8 = voce, r12 = nome, r13 = lunghezza, r14 = inode, r15 = tipo
fill_entry:
    mov [r8], r14d
    mov [r8 + 6], r13b
    xor eax, eax
    test dword [sb + SB_INCOMPAT], 2
    jz .t
    mov eax, r15d
.t:
    mov [r8 + 7], al
    lea rdi, [r8 + 8]
    mov rsi, r12
    mov rcx, r13
    rep movsb
    ret

; dirent_add: edi = cartella, rsi = nome, edx = lunghezza, ecx = inode,
; r8d = tipo EXT2_FT_* -> rax = 0 / -errno ("ino" resta la cartella)
dirent_add:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rsi
    mov r13d, edx
    mov r14d, ecx
    mov r15d, r8d
    mov eax, edi
    call iread
    test rax, rax
    jnz .out
    lea ebp, [r13 + 8 + 3]
    and ebp, ~3                 ; spazio necessario
    xor ebx, ebx
.blk:
    mov eax, [ino + IN_SIZE]
    xor edx, edx
    div qword [bsize]
    cmp rbx, rax
    jae .grow
    mov eax, ebx
    xor edx, edx
    call bmap
    test rdx, rdx
    jnz .err
    test eax, eax
    jz .next
    mov ecx, eax
    push rcx
    call bget
    pop rcx
    cmp rax, -4095
    jae .out
    mov rdi, rax
    xor esi, esi
.e:
    cmp rsi, [bsize]
    jae .next
    lea r8, [rdi + rsi]
    movzx r9d, word [r8 + 4]    ; rec_len
    cmp r9d, 8
    jb .eio
    lea rax, [rsi + r9]
    cmp rax, [bsize]
    ja .eio
    xor r10d, r10d
    cmp dword [r8], 0
    je .used
    movzx r10d, byte [r8 + 6]
    add r10d, 8 + 3
    and r10d, ~3
.used:
    mov r11d, r9d
    sub r11d, r10d
    cmp r11d, ebp
    jae .fit
    add rsi, r9
    jmp .e
.fit:
    test r10d, r10d
    jz .reuse
    mov [r8 + 4], r10w          ; la voce esistente si accorcia...
    add r8, r10
    mov [r8 + 4], r11w          ; ...e quella nuova prende il resto
.reuse:
    push rcx
    call fill_entry
    pop rax
    call bmark
    jmp .touch
.next:
    inc rbx
    jmp .blk
.grow:                          ; nessuno spazio: un blocco nuovo in coda
    mov eax, ebx
    mov edx, 1
    call bmap
    test rdx, rdx
    jnz .err
    push rax
    call bgetz
    cmp rax, -4095
    jae .grow_err
    mov r8, rax
    mov rax, [bsize]
    mov [r8 + 4], ax
    call fill_entry
    pop rax
    call bmark
    mov rax, [bsize]
    add [ino + IN_SIZE], eax
.touch:
    call touch_ino
    and dword [ino + IN_FLAGS], ~INDEX_FL
    call iwrite
    jmp .out
.grow_err:
    add rsp, 8
.wino:
    push rax
    call iwrite
    pop rax
    jmp .out
.err:
    mov rax, rdx
    jmp .out
.eio:
    mov rax, -EIO
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; dirent_find: edi = cartella, rsi = nome, edx = lunghezza, ecx = 0 per
; togliere la voce / 1 per farla puntare a r8d -> rax = inode di prima o -errno
dirent_find:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rsi
    mov r13d, edx
    mov r14d, ecx
    mov r15d, r8d
    mov eax, edi
    call iread
    test rax, rax
    jnz .out
    xor ebx, ebx
.blk:
    mov eax, [ino + IN_SIZE]
    xor edx, edx
    div qword [bsize]
    cmp rbx, rax
    jae .noent
    mov eax, ebx
    xor edx, edx
    call bmap
    test rdx, rdx
    jnz .err
    test eax, eax
    jz .next
    mov ebp, eax
    call bget
    cmp rax, -4095
    jae .out
    mov rdi, rax
    xor esi, esi
    mov r10, -1                 ; voce precedente nel blocco
.e:
    cmp rsi, [bsize]
    jae .next
    lea r8, [rdi + rsi]
    movzx r9d, word [r8 + 4]
    cmp r9d, 8
    jb .eio
    cmp dword [r8], 0
    je .skip
    movzx eax, byte [r8 + 6]
    cmp eax, r13d
    jne .skip
    push rsi
    push rdi
    lea rsi, [r8 + 8]
    mov rdi, r12
    mov ecx, r13d
    repe cmpsb
    pop rdi
    pop rsi
    je .found
.skip:
    mov r10, rsi
    add rsi, r9
    jmp .e
.found:
    mov eax, [r8]
    push rax
    test r14d, r14d
    jnz .set
    test r10, r10
    js .first
    add [rdi + r10 + 4], r9w    ; la precedente si allunga sopra questa
    jmp .write
.first:
    mov dword [r8], 0           ; prima del blocco: resta vuota
    jmp .write
.set:
    mov [r8], r15d
.write:
    mov eax, ebp
    call bmark
    test r14d, r14d
    jnz .done
    call touch_ino
    and dword [ino + IN_FLAGS], ~INDEX_FL
    call iwrite
.done:
    pop rax
    jmp .out
.next:
    inc rbx
    jmp .blk
.noent:
    mov rax, -ENOENT
    jmp .out
.err:
    mov rax, rdx
    jmp .out
.eio:
    mov rax, -EIO
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ============================================================================
;  Tabella degli inode caricati nel VFS
; ============================================================================
; icache_get: eax = inode ext2 -> rax = inode del VFS o 0
icache_get:
    mov edx, eax
    and eax, HBUCKETS - 1
    mov rax, [icache + rax*8]
.l:
    test rax, rax
    jz .out
    cmp [rax + I_EINO], rdx
    je .out
    mov rax, [rax + I_HNEXT]
    jmp .l
.out:
    ret

; icache_put: rdi = inode del VFS (con I_EINO)
icache_put:
    mov eax, [rdi + I_EINO]
    and eax, HBUCKETS - 1
    mov rcx, [icache + rax*8]
    mov [rdi + I_HNEXT], rcx
    mov [icache + rax*8], rdi
    ret

; icache_del: rdi = inode del VFS
icache_del:
    mov eax, [rdi + I_EINO]
    and eax, HBUCKETS - 1
    lea rcx, [icache + rax*8]
.l:
    mov rax, [rcx]
    test rax, rax
    jz .out
    cmp rax, rdi
    je .unlink
    lea rcx, [rax + I_HNEXT]
    jmp .l
.unlink:
    mov rax, [rdi + I_HNEXT]
    mov [rcx], rax
.out:
    ret

; ============================================================================
;  Dal disco al VFS
; ============================================================================
; fill_vfs: rdi = inode del VFS, "ino" letto -> campi copiati
fill_vfs:
    movzx eax, word [ino + IN_LINKS]
    mov [rdi + I_ELINKS], eax
    mov eax, [ino + IN_BLOCKS]
    mov [rdi + I_EBLOCKS], rax
    mov eax, [ino + IN_MTIME]
    mov [rdi + I_MTIME], rax
    mov eax, [ino + IN_SIZE]
    movzx ecx, word [ino + IN_MODE]
    and ecx, S_IFMT
    cmp ecx, S_IFREG
    jne .size
    mov ecx, [ino + IN_SIZEHI]
    shl rcx, 32
    or rax, rcx
.size:
    mov [rdi + I_SIZE], rax
    ret

; make_vfs: eax = inode ext2, rdi = cartella del VFS che lo contiene
; -> rax = nuovo inode del VFS (0 se errore)
make_vfs:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13d, eax
    call iread
    test rax, rax
    jnz .fail
    movzx edi, word [ino + IN_MODE]
    call inode_new
    test rax, rax
    jz .fail
    mov rbx, rax
    mov [rbx + I_INO], r13
    mov [rbx + I_EINO], r13
    mov rdi, rbx
    call fill_vfs
    mov eax, [rbx + I_MODE]
    and eax, S_IFMT
    cmp eax, S_IFDIR
    je .dir
    cmp eax, S_IFLNK
    je .link
    cmp eax, S_IFCHR
    je .dev
    cmp eax, S_IFBLK
    jne .done
.dev:
    mov eax, [ino + IN_BLOCK]   ; vecchia codifica: major << 8 | minor
    test eax, eax
    jnz .rdev
    mov eax, [ino + IN_BLOCK + 4] ; nuova: minor basso, major, minor alto
    mov ecx, eax
    and ecx, 0xFF
    mov edx, eax
    shr edx, 12
    and edx, 0xFFF00
    or ecx, edx
    shr eax, 8
    and eax, 0xFFF
    shl eax, 8
    or eax, ecx
.rdev:
    mov [rbx + I_RDEV], rax
    jmp .done
.dir:
    mov [rbx + I_PARENT], r12
    jmp .done
.link:
    mov rax, [rbx + I_SIZE]
    cmp rax, [bsize]
    jae .badlink
    lea rdi, [rax + 1]
    call kmalloc
    test rax, rax
    jz .badlink
    mov [rbx + I_DATA], rax
    mov rcx, [rbx + I_SIZE]
    mov byte [rax + rcx], 0
    inc rcx
    mov [rbx + I_CAP], rcx
    call is_fast_link
    jne .slow
    mov rdi, rax
    mov rdi, [rbx + I_DATA]
    lea rsi, [ino + IN_BLOCK]
    mov rcx, [rbx + I_SIZE]
    rep movsb
    jmp .done
.slow:
    mov rdi, [rbx + I_DATA]
    mov rsi, [rbx + I_SIZE]
    xor edx, edx
    call read_k
    jmp .done
.badlink:
    mov qword [rbx + I_SIZE], 0
.done:
    mov rdi, rbx
    call icache_put
    mov rax, rbx
    jmp .out
.fail:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; ext2_load_dir: rdi = cartella del VFS con I_EINO, ancora da leggere
ext2_load_dir:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov rbx, rdi
    or dword [rbx + I_EFLAGS], EF_LOADED
    cmp qword [mounted], 0
    je .out
    mov eax, [rbx + I_EINO]
    call iread
    test rax, rax
    jnz .eio
    mov r13d, [ino + IN_SIZE]
    lea rdi, [r13 + 8]
    call kmalloc
    test rax, rax
    jz .out
    mov r12, rax
    mov rdi, rax
    mov rsi, r13
    mov edx, 1                  ; i blocchi delle cartelle stanno nella cache
    call read_k
    test rax, rax
    jnz .free_eio
    xor r14d, r14d
.entry:
    lea rax, [r14 + 8]
    cmp rax, r13
    ja .free
    lea rbp, [r12 + r14]
    movzx eax, word [rbp + 4]
    cmp eax, 8
    jb .free_eio
    add r14, rax
    mov eax, [rbp]
    test eax, eax
    jz .entry
    movzx edx, byte [rbp + 6]
    cmp edx, 1
    jne .two
    cmp byte [rbp + 8], '.'
    je .entry
.two:
    cmp edx, 2
    jne .child
    cmp word [rbp + 8], '..'
    je .entry
.child:
    call icache_get             ; link fisico gia' caricato?
    test rax, rax
    jnz .have
    mov eax, [rbp]
    mov rdi, rbx
    call make_vfs
    test rax, rax
    jz .free
.have:
    mov rdi, rbx
    lea rsi, [rbp + 8]
    movzx edx, byte [rbp + 6]
    mov rcx, rax
    call dir_link_mem
    jmp .entry
.free_eio:
    mov rsi, msg_eio
    call puts
.free:
    mov rdi, r12
    call kfree
    jmp .out
.eio:
    mov rsi, msg_eio
    call puts
.out:
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; sync_vfs: rdi = inode del VFS -> rilegge dimensione, blocchi, link e mtime
sync_vfs:
    push rbx
    mov rbx, rdi
    mov eax, [rbx + I_EINO]
    call iread
    test rax, rax
    jnz .out
    mov rdi, rbx
    call fill_vfs
.out:
    pop rbx
    ret

; ============================================================================
;  Agganci chiamati dal VFS
; ============================================================================
; ext2_check_write: rdi = inode -> rax = 0 o -EROFS
ext2_check_write:
    xor eax, eax
    cmp qword [rdi + I_EINO], 0
    je .out
    cmp qword [ro], 0
    je .out
    mov rax, -EROFS
.out:
    ret

; ext2_check_rm: rdi = cartella, rsi = inode da togliere -> 0 / -EROFS / -EBUSY
ext2_check_rm:
    mov rax, -EBUSY
    cmp rsi, [mounted]
    je .out
    call ext2_check_write
.out:
    ret

; ext2_check_link: rdi = cartella, rsi = inode esistente da collegare
; -> 0 / -EXDEV (filesystem diversi) / -EROFS
ext2_check_link:
    mov rax, [rdi + I_EINO]
    test rax, rax
    setnz al
    mov rcx, [rsi + I_EINO]
    test rcx, rcx
    setnz cl
    cmp al, cl
    jne .xdev
    cmp rsi, [mounted]
    je .busy
    jmp ext2_check_write
.xdev:
    mov rax, -EXDEV
    ret
.busy:
    mov rax, -EBUSY
    ret

; ext2_create: rdi = inode nuovo del VFS, rsi = cartella -> rax = 0 / -errno
ext2_create:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12, rsi
    mov eax, [r12 + I_EINO]     ; obiettivo: il gruppo della cartella
    mov [cur_ino], rax
    mov eax, [rbx + I_MODE]
    and eax, S_IFMT
    cmp eax, S_IFDIR
    sete dil
    movzx edi, dil
    mov r14d, edi               ; e' una directory?
    call ialloc
    test eax, eax
    jz .nospc
    mov r13d, eax
    mov [cur_ino], rax
    mov rdi, ino
    mov rcx, [isize]
    xor eax, eax
    rep stosb
    mov eax, [rbx + I_MODE]
    mov [ino + IN_MODE], ax
    call now_sec
    mov [ino + IN_ATIME], eax
    mov [ino + IN_CTIME], eax
    mov [ino + IN_MTIME], eax
    mov [rbx + I_MTIME], rax
    mov word [ino + IN_LINKS], 1
    mov eax, [rbx + I_MODE]
    and eax, S_IFMT
    cmp eax, S_IFDIR
    je .dir
    cmp eax, S_IFLNK
    je .link
    jmp .write
.dir:
    mov word [ino + IN_LINKS], 2
    xor eax, eax
    mov edx, 1
    call bmap
    test rdx, rdx
    jnz .undo
    push rax
    call bgetz
    cmp rax, -4095
    jae .dir_eio
    mov rdi, rax
    mov [rdi], r13d             ; "."
    mov word [rdi + 4], 12
    mov byte [rdi + 6], 1
    mov byte [rdi + 8], '.'
    mov eax, [r12 + I_EINO]     ; ".."
    mov [rdi + 12], eax
    mov rax, [bsize]
    sub eax, 12
    mov [rdi + 16], ax
    mov byte [rdi + 18], 2
    mov word [rdi + 20], '..'
    test dword [sb + SB_INCOMPAT], 2
    jz .nft
    mov byte [rdi + 7], 2
    mov byte [rdi + 19], 2
.nft:
    pop rax
    call bmark
    mov rax, [bsize]
    mov [ino + IN_SIZE], eax
    or dword [rbx + I_EFLAGS], EF_LOADED   ; vuota: niente da leggere
    jmp .write
.link:
    mov rcx, [rbx + I_SIZE]
    mov [ino + IN_SIZE], ecx
    cmp rcx, 60
    jae .slow
    lea rdi, [ino + IN_BLOCK]   ; link "veloce": la destinazione nell'inode
    mov rsi, [rbx + I_DATA]
    rep movsb
    jmp .write
.slow:
    cmp rcx, [bsize]
    jae .toolong
    xor eax, eax
    mov edx, 1
    call bmap
    test rdx, rdx
    jnz .undo
    push rax
    mov rdi, [dbuf]
    mov rsi, [zbuf]
    mov rcx, [bsize]
    rep movsb
    mov rdi, [dbuf]
    mov rsi, [rbx + I_DATA]
    mov rcx, [rbx + I_SIZE]
    rep movsb
    pop rax
    mov rdi, [dbuf]
    call write_blk
.write:
    call iwrite
    test rax, rax
    jnz .out
    mov [rbx + I_EINO], r13
    mov [rbx + I_INO], r13
    mov rdi, rbx
    call fill_vfs
    mov rdi, rbx
    call icache_put
    xor eax, eax
    jmp .out
.dir_eio:
    add rsp, 8
    mov rdx, -EIO
    jmp .undo
.toolong:
    mov rdx, -ENAMETOOLONG
.undo:
    push rdx
    xor edi, edi
    call free_from
    mov eax, r13d
    mov edx, r14d
    call ifree
    call maybe_flush
    pop rax
    jmp .out
.nospc:
    mov rax, -ENOSPC
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ext2_link: rdi = cartella ext2, rsi = nome, rdx = lunghezza, rcx = inode
; (nuovo, oppure gia' sul disco per link e rename) -> rax = 0 / -errno.
; Scrive la voce sul disco; la voce in RAM la aggiunge dir_add.
ext2_link:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov rax, -EROFS
    cmp qword [ro], 0
    jne .out
    xor ebp, ebp
    cmp qword [r14 + I_EINO], 0
    jne .exists
    mov rax, -EXDEV
    cmp dword [r14 + I_NLINK], 0
    jne .out
    mov rdi, r14
    mov rsi, rbx
    call ext2_create
    test rax, rax
    jnz .out
    mov ebp, 1
.exists:
    mov eax, [r14 + I_MODE]
    shr eax, 12
    and eax, 15
    movzx r8d, byte [ftype + rax]
    mov edi, [rbx + I_EINO]
    mov rsi, r12
    mov edx, r13d
    mov ecx, [r14 + I_EINO]
    call dirent_add
    test rax, rax
    jnz .undo
    mov eax, [r14 + I_MODE]
    and eax, S_IFMT
    cmp eax, S_IFDIR
    jne .notdir
    mov eax, [rbx + I_EINO]     ; il ".." del figlio conta come link
    mov edx, 1
    call ilinks_add
    test ebp, ebp
    jnz .sync
    mov edi, [r14 + I_EINO]     ; directory spostata: ".." -> nuovo genitore
    mov rsi, s_dotdot
    mov edx, 2
    mov ecx, 1
    mov r8d, [rbx + I_EINO]
    call dirent_find
    jmp .sync
.notdir:
    test ebp, ebp
    jnz .sync
    mov eax, [r14 + I_EINO]     ; link fisico in piu'
    mov edx, 1
    call ilinks_add
    mov [r14 + I_ELINKS], eax
.sync:
    mov rdi, rbx
    call sync_vfs
    call maybe_flush
    xor eax, eax
    jmp .out
.undo:
    test ebp, ebp
    jz .out
    push rax
    mov rdi, r14
    call icache_del
    mov eax, [r14 + I_EINO]
    mov qword [r14 + I_EINO], 0
    call delete_disk
    pop rax
.out:
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ext2_unlink: rdi = cartella ext2, rsi = voce del VFS che sta per sparire
ext2_unlink:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, [r12 + D_INODE]
    lea rdi, [r12 + D_NAME]
    call strlen
    mov edx, eax
    lea rsi, [r12 + D_NAME]
    mov edi, [rbx + I_EINO]
    xor ecx, ecx
    call dirent_find
    test rax, rax
    js .out
    mov eax, [r13 + I_MODE]
    and eax, S_IFMT
    cmp eax, S_IFDIR
    jne .file
    mov eax, [rbx + I_EINO]
    mov edx, -1
    call ilinks_add
    cmp dword [r13 + I_NLINK], 1
    ja .sync                    ; rename: il nome nuovo c'e' gia'
    mov dword [r13 + I_ELINKS], 0
    jmp .sync
.file:
    mov eax, [r13 + I_EINO]
    mov edx, -1
    call ilinks_add
    mov [r13 + I_ELINKS], eax
.sync:
    mov rdi, rbx
    call sync_vfs
    call maybe_flush
.out:
    pop r13
    pop r12
    pop rbx
    ret

; ext2_evict: rdi = inode del VFS che sta per essere liberato. Se sul disco
; non ha piu' link, sparisce anche li' (come un file "orfano" di Linux).
ext2_evict:
    push rbx
    mov rbx, rdi
    call icache_del
    cmp qword [mounted], 0
    je .out
    cmp dword [rbx + I_ELINKS], 0
    jne .out
    mov eax, [rbx + I_EINO]
    call delete_disk
.out:
    mov qword [rbx + I_EINO], 0
    pop rbx
    ret

; ext2_read: r8 = file, rsi = buffer utente, rdx = byte -> letti o -errno
ext2_read:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rbx, r8
    mov r12, rsi
    mov r13, [rbx + F_INODE]
    mov r14, [rbx + F_POS]
    xor ebp, ebp
    mov rax, [r13 + I_SIZE]
    cmp r14, rax
    jae .done
    sub rax, r14
    cmp rdx, rax
    jbe .n
    mov rdx, rax
.n:
    mov r15, rdx
    mov eax, [r13 + I_EINO]
    call iread
    test rax, rax
    jnz .err
.loop:
    test r15, r15
    jz .done
    mov rax, r14
    xor edx, edx
    div qword [bsize]
    test rdx, rdx               ; blocchi interi: piu' insieme, se contigui
    jnz .part
    cmp r15, [bsize]
    jb .part
    call run_len
    xor edx, edx
    call map_run
    test rdx, rdx
    jnz .err_rdx
    mov rsi, [zbuf]             ; buco: un blocco di zeri
    test eax, eax
    jz .run_copy
    push rcx
    mov rdi, rax
    imul rdi, [bspb]
    mov rsi, rcx
    imul rsi, [bspb]
    mov rdx, [sbuf]
    call blk_read
    pop rcx
    test rax, rax
    jnz .err
    mov rsi, [sbuf]
.run_copy:
    mov rdx, rcx
    imul rdx, [bsize]
    lea rdi, [r12 + rbp]
    push rdx
    call copy_to_user
    pop rdx
    test rax, rax
    jnz .err
    add rbp, rdx
    add r14, rdx
    sub r15, rdx
    jmp .loop
.part:
    push rdx                    ; offset nel blocco
    xor edx, edx
    call bmap
    pop rcx
    test rdx, rdx
    jnz .err_rdx
    mov r8, [bsize]
    sub r8, rcx
    cmp r8, r15
    jbe .c
    mov r8, r15
.c:
    push rcx
    push r8
    mov rsi, [zbuf]             ; buco: zeri
    test eax, eax
    jz .copy
    mov rdi, [dbuf]
    call read_blk
    test rax, rax
    jnz .err_pop
    mov rsi, [dbuf]
.copy:
    pop rdx
    pop rcx
    add rsi, rcx
    lea rdi, [r12 + rbp]
    push rdx
    call copy_to_user
    pop rdx
    test rax, rax
    jnz .err
    add rbp, rdx
    add r14, rdx
    sub r15, rdx
    jmp .loop
.err_pop:
    add rsp, 16
    jmp .err
.err_rdx:
    mov rax, rdx
.err:
    test rbp, rbp
    jnz .done
    jmp .out
.done:
    mov [rbx + F_POS], r14
    mov rax, rbp
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; run_len: r15 = byte che mancano -> rcx = blocchi interi da fare insieme
; (al massimo 4 KiB, la richiesta piu' grande del driver). Non tocca rax.
run_len:
    push rax
    mov rax, r15
    xor edx, edx
    div qword [bsize]
    mov rcx, rax
    mov eax, 4096
    xor edx, edx
    div qword [bsize]
    cmp rcx, rax
    jbe .o
    mov rcx, rax
.o:
    pop rax
    ret

; map_run: eax = blocco logico, edx = allocare?, rcx = blocchi al massimo
; -> rax = primo blocco fisico (0 = buco, allora rcx = 1), rcx = quanti sono
; contigui sul disco, rdx = 0 o -errno
map_run:
    push rbx
    push r12
    push r13
    push r14
    mov r12d, eax
    mov r13d, edx
    mov r14, rcx
    call bmap
    test rdx, rdx
    jnz .out
    mov rbx, rax
    mov ecx, 1
    test eax, eax
    jz .done
.more:
    cmp rcx, r14
    jae .done
    push rcx
    lea eax, [r12 + rcx]
    mov edx, r13d
    call bmap
    pop rcx
    test rdx, rdx
    jnz .stop                   ; l'errore tornera' fuori al giro dopo
    lea r8, [rbx + rcx]
    cmp rax, r8
    jne .stop
    inc rcx
    jmp .more
.stop:
    xor edx, edx
.done:
    mov rax, rbx
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; max_size: -> rax = dimensione massima di un file (byte)
max_size:
    mov rax, [ppb]
    imul rax, rax
    add rax, [ppb]
    add rax, 12
    imul rax, [bsize]
    mov rcx, 0x7FFFFFFF         ; senza large_file oltre i 2 GiB servirebbe i_size_high
    cmp rax, rcx
    jbe .out
    mov rax, rcx
.out:
    ret

; ext2_write: r8 = file, rsi = buffer utente, rdx = byte -> scritti o -errno
ext2_write:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rax, -EROFS
    cmp qword [ro], 0
    jne .out
    mov rbx, r8
    mov r12, rsi
    mov r15, rdx
    mov r13, [rbx + F_INODE]
    mov r14, [rbx + F_POS]
    test dword [rbx + F_FLAGS], O_APPEND
    jz .pos
    mov r14, [r13 + I_SIZE]
.pos:
    xor ebp, ebp
    test r15, r15
    jz .ret
    call max_size
    mov rcx, r14
    add rcx, r15
    jc .fbig
    cmp rcx, rax
    ja .fbig
    mov eax, [r13 + I_EINO]
    call iread
    test rax, rax
    jnz .out
.loop:
    test r15, r15
    jz .done
    mov rax, r14
    xor edx, edx
    div qword [bsize]
    test rdx, rdx               ; blocchi interi: una richiesta sola se contigui
    jnz .part
    cmp r15, [bsize]
    jb .part
    call run_len
    mov edx, 1
    call map_run
    test rdx, rdx
    jnz .err_rdx
    push rax                    ; primo blocco
    push rcx                    ; quanti
    mov rdx, rcx
    imul rdx, [bsize]
    push rdx
    mov rdi, [sbuf]
    lea rsi, [r12 + rbp]
    call copy_from_user
    test rax, rax
    jnz .err_pop
    mov rdi, [rsp + 16]
    imul rdi, [bspb]
    mov rsi, [rsp + 8]
    imul rsi, [bspb]
    mov rdx, [sbuf]
    call blk_write
    test rax, rax
    jnz .err_pop
    pop rdx
    add rsp, 16
    add rbp, rdx
    add r14, rdx
    sub r15, rdx
    jmp .loop
.part:
    push rdx
    mov edx, 1
    call bmap
    pop rcx
    test rdx, rdx
    jnz .err_rdx
    mov r8, [bsize]
    sub r8, rcx
    cmp r8, r15
    jbe .c
    mov r8, r15
.c:
    push rax                    ; blocco
    push rcx                    ; offset
    push r8                     ; byte
    cmp r8, [bsize]
    je .fill                    ; blocco intero: niente da leggere
    cmp qword [bmap_new], 0
    jne .zero
    mov rdi, [dbuf]
    call read_blk
    test rax, rax
    jnz .err_pop
    jmp .fill
.zero:
    mov rdi, [dbuf]
    mov rsi, [zbuf]
    mov rcx, [bsize]
    rep movsb
.fill:
    mov rdi, [dbuf]
    add rdi, [rsp + 8]
    lea rsi, [r12 + rbp]
    mov rdx, [rsp]
    call copy_from_user
    test rax, rax
    jnz .err_pop
    mov eax, [rsp + 16]
    mov rdi, [dbuf]
    call write_blk
    test rax, rax
    jnz .err_pop
    pop rdx
    add rsp, 16
    add rbp, rdx
    add r14, rdx
    sub r15, rdx
    jmp .loop
.err_pop:
    add rsp, 24
    jmp .err
.err_rdx:
    mov rax, rdx
.err:
    test rbp, rbp
    jnz .done
    push rax
    call finish_write
    pop rax
    jmp .out
.done:
    call finish_write
.ret:
    mov [rbx + F_POS], r14
    mov rax, rbp
    jmp .out
.fbig:
    mov rax, -EFBIG
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; finish_write (per ext2_write): r13 = inode del VFS, r14 = posizione finale
finish_write:
    cmp r14, [r13 + I_SIZE]
    jbe .t
    mov [r13 + I_SIZE], r14
    mov [ino + IN_SIZE], r14d
    mov dword [ino + IN_SIZEHI], 0
.t:
    call touch_ino
    mov eax, [ino + IN_MTIME]
    mov [r13 + I_MTIME], rax
    mov eax, [ino + IN_BLOCKS]
    mov [r13 + I_EBLOCKS], rax
    call iwrite
    jmp maybe_flush

; ext2_truncate: rdi = inode del VFS, rsi = nuova dimensione -> 0 / -errno
ext2_truncate:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    mov rax, -EROFS
    cmp qword [ro], 0
    jne .out
    call max_size
    cmp r12, rax
    mov rax, -EFBIG
    ja .out
    mov eax, [rbx + I_EINO]
    call iread
    test rax, rax
    jnz .out
    cmp r12, [rbx + I_SIZE]
    jae .set
    mov rax, r12                ; si accorcia: via i blocchi oltre la fine
    add rax, [bsize]
    dec rax
    xor edx, edx
    div qword [bsize]
    mov rdi, rax
    call free_from
    mov rax, r12                ; e la coda dell'ultimo blocco torna a zero,
    xor edx, edx                ; cosi' un allungamento futuro legge zeri
    div qword [bsize]
    test rdx, rdx
    jz .set
    push rdx
    xor edx, edx
    call bmap
    pop rcx
    test eax, eax
    jz .set
    push rax
    push rcx
    mov rdi, [dbuf]
    call read_blk
    pop rcx
    pop rdx
    test rax, rax
    jnz .set
    mov rdi, [dbuf]
    add rdi, rcx
    neg rcx
    add rcx, [bsize]
    xor eax, eax
    rep stosb
    mov eax, edx
    mov rdi, [dbuf]
    call write_blk
.set:
    mov [rbx + I_SIZE], r12
    mov [ino + IN_SIZE], r12d
    mov dword [ino + IN_SIZEHI], 0
    call touch_ino
    mov eax, [ino + IN_MTIME]
    mov [rbx + I_MTIME], rax
    mov eax, [ino + IN_BLOCKS]
    mov [rbx + I_EBLOCKS], rax
    call iwrite
    call maybe_flush
    xor eax, eax
.out:
    pop r12
    pop rbx
    ret

; ext2_dirty: rdi = inode del VFS -> permessi e mtime riscritti sul disco
ext2_dirty:
    xor eax, eax
    cmp qword [rdi + I_EINO], 0
    je .ret
    push rbx
    mov rbx, rdi
    mov rax, -EROFS
    cmp qword [ro], 0
    jne .out
    mov eax, [rbx + I_EINO]
    call iread
    test rax, rax
    jnz .out
    mov ax, [ino + IN_MODE]
    and ax, S_IFMT
    mov cx, [rbx + I_MODE]
    and cx, 0o7777
    or ax, cx
    mov [ino + IN_MODE], ax
    mov eax, [rbx + I_MTIME]
    mov [ino + IN_MTIME], eax
    call now_sec
    mov [ino + IN_CTIME], eax
    call iwrite
    call maybe_flush
.out:
    pop rbx
.ret:
    ret

; ext2_slurp: rdi = inode del VFS (file) -> rax = copia del contenuto
; nell'heap (da liberare con kfree) o -errno. Serve a execve e mmap.
ext2_slurp:
    push rbx
    push r12
    mov rbx, rdi
    mov rdi, [rbx + I_SIZE]
    add rdi, 16
    call kmalloc
    test rax, rax
    jz .nomem
    mov r12, rax
    mov eax, [rbx + I_EINO]
    call iread
    test rax, rax
    jnz .fail
    mov rdi, r12
    mov rsi, [rbx + I_SIZE]
    xor edx, edx
    call read_k
    test rax, rax
    jnz .fail
    mov rax, r12
    jmp .out
.fail:
    push rax
    mov rdi, r12
    call kfree
    pop rax
    jmp .out
.nomem:
    mov rax, -ENOMEM
.out:
    pop r12
    pop rbx
    ret

; ext2_shutdown: allo spegnimento il filesystem risulta smontato bene
ext2_shutdown:
    cmp qword [mounted], 0
    je .out
    cmp qword [ro], 0
    jne .out
    jmp ext2_shutdown_state
.out:
    ret

; ============================================================================
;  mount / umount / statfs
; ============================================================================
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

; alloc_buf: rdi = variabile -> un blocco nell'heap; CF = 1 se manca memoria
alloc_buf:
    push rdi
    mov rdi, [bsize]
    call kmalloc
    pop rdi
    mov [rdi], rax
    test rax, rax
    jnz .ok
    stc
    ret
.ok:
    clc
    ret

; bc_init: buffer della cache dei metadati -> CF = 1 se manca memoria
bc_init:
    push rbx
    xor ebx, ebx
.l:
    cmp rbx, NB
    jae .ok
    mov qword [bc_no + rbx*8], 0
    mov qword [bc_dirty + rbx*8], 0
    mov qword [bc_lru + rbx*8], 0
    mov rdi, [bsize]
    call kmalloc
    mov [bc_buf + rbx*8], rax
    test rax, rax
    jz .fail
    inc rbx
    jmp .l
.ok:
    mov qword [dirty_since], 0
    pop rbx
    clc
    ret
.fail:
    pop rbx
    stc
    ret

; free_bufs: libera i buffer del montaggio
free_bufs:
    push rbx
    xor ebx, ebx
.bc:
    cmp rbx, NB
    jae .bcd
    mov qword [bc_no + rbx*8], 0
    mov qword [bc_dirty + rbx*8], 0
    mov rdi, [bc_buf + rbx*8]
    mov qword [bc_buf + rbx*8], 0
    call .one
    inc rbx
    jmp .bc
.bcd:
    pop rbx
    mov rdi, [sbuf]
    mov qword [sbuf], 0
    call .one
    mov rdi, [gdt]
    call .one
    mov rdi, [dbuf]
    call .one
    mov rdi, [bmbuf]
    call .one
    mov rdi, [itbuf]
    call .one
    mov rdi, [zbuf]
    call .one
    mov rdi, [ind1]
    call .one
    mov rdi, [ind2]
    call .one
    xor eax, eax
    mov [gdt], rax
    mov [dbuf], rax
    mov [bmbuf], rax
    mov [itbuf], rax
    mov [zbuf], rax
    mov [ind1], rax
    mov [ind2], rax
    ret
.one:
    test rdi, rdi
    jz .r
    jmp kfree
.r:
    ret

; mount(source, target, fstype, flags, data)
sys_mount:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx                ; flag
    test r14d, MS_REMOUNT
    jnz .remount
    cmp qword [blk_present], 0
    mov rax, -ENODEV
    je .out
    mov rax, -EBUSY             ; un solo disco, montato una volta
    cmp qword [mounted], 0
    jne .out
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
    mov edi, AT_FDCWD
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
    mov rax, -EBUSY
    cmp qword [rbx + I_EINO], 0
    jne .out
    mov edi, 2                  ; superblocco: byte 1024-2047
    mov esi, 2
    mov rdx, sb
    call blk_read
    test rax, rax
    jnz .out
    mov rax, -EINVAL
    cmp word [sb + SB_MAGIC], EXT2_MAGIC
    jne .out
    test dword [sb + SB_INCOMPAT], ~INCOMPAT_OK
    jz .feat_ok
    mov rsi, msg_feat
    call puts
    mov rax, -EINVAL
    jmp .out
.feat_ok:
    xor eax, eax
    test r14d, MS_RDONLY
    setnz al
    mov [ro], rax
    test dword [sb + SB_ROCOMPAT], ~ROCOMPAT_OK
    jz .ro_ok
    cmp qword [ro], 0
    jne .ro_ok
    mov qword [ro], 1
    mov rsi, msg_rofeat
    call puts
.ro_ok:
    mov ecx, [sb + SB_LOGBS]
    mov rax, -EINVAL
    cmp ecx, 2                  ; blocchi da 1, 2 o 4 KiB
    ja .out
    mov eax, 1024
    shl eax, cl
    mov [bsize], rax
    shr eax, 9
    mov [bspb], rax
    mov rax, [bsize]
    shr rax, 2
    mov [ppb], rax
    mov eax, [sb + SB_IPG]
    mov [ipg], rax
    mov eax, [sb + SB_BPG]
    mov [bpg], rax
    mov eax, [sb + SB_FIRST]
    mov [first_data], rax
    mov ecx, 128
    cmp dword [sb + SB_REV], 1  ; revisione >= 1: dimensione dell'inode scritta
    jb .isz
    movzx ecx, word [sb + SB_ISIZE]
.isz:
    mov rax, -EINVAL
    cmp ecx, 128
    jb .out
    cmp ecx, 1024
    ja .out
    mov [isize], rcx
    cmp qword [ipg], 0
    je .out
    cmp qword [bpg], 0
    je .out
    mov eax, [sb + SB_BLOCKS]   ; gruppi = ceil((blocchi - primo) / per gruppo)
    sub rax, [first_data]
    add rax, [bpg]
    dec rax
    xor edx, edx
    div qword [bpg]
    mov [ngroups], rax
    shl rax, 5
    add rax, [bsize]
    dec rax
    xor edx, edx
    div qword [bsize]
    mov [gdt_nblk], rax
    mov rax, [first_data]
    inc rax
    mov [gdt_block], rax
    mov rdi, [gdt_nblk]
    imul rdi, [bsize]
    call kmalloc
    mov [gdt], rax
    test rax, rax
    jz .nomem
    mov rdi, dbuf
    call alloc_buf
    jc .nomem
    mov rdi, bmbuf
    call alloc_buf
    jc .nomem
    mov rdi, itbuf
    call alloc_buf
    jc .nomem
    mov rdi, zbuf
    call alloc_buf
    jc .nomem
    mov rdi, ind1
    call alloc_buf
    jc .nomem
    mov rdi, ind2
    call alloc_buf
    jc .nomem
    mov edi, 4096
    call kmalloc
    mov [sbuf], rax
    test rax, rax
    jz .nomem
    call bc_init
    jc .nomem
    mov rdi, [zbuf]
    mov rcx, [bsize]
    xor eax, eax
    rep stosb
    xor eax, eax
    mov [ind1_no], rax
    mov [ind2_no], rax
    mov [sb_dirty], rax
    mov [gdt_dirty], rax
    mov rdi, [gdt_block]
    imul rdi, [bspb]
    mov rsi, [gdt_nblk]
    imul rsi, [bspb]
    mov rdx, [gdt]
    call blk_read
    test rax, rax
    jnz .fail
    mov eax, 2                  ; la radice del filesystem e' l'inode 2
    call iread
    test rax, rax
    jnz .fail
    movzx eax, word [ino + IN_MODE]
    and eax, S_IFMT
    cmp eax, S_IFDIR
    mov rax, -EINVAL
    jne .fail
    ; la cartella di destinazione diventa la radice del disco; quello che
    ; conteneva torna visibile con umount
    mov rax, [rbx + I_CHILDREN]
    mov [saved], rax
    mov eax, [rbx + I_MODE]
    mov [saved + 8], rax
    mov rax, [rbx + I_MTIME]
    mov [saved + 16], rax
    mov rax, [rbx + I_INO]
    mov [saved + 24], rax
    mov rax, [rbx + I_SIZE]
    mov [saved + 32], rax
    mov qword [rbx + I_CHILDREN], 0
    movzx eax, word [ino + IN_MODE]
    mov [rbx + I_MODE], eax
    mov qword [rbx + I_EINO], 2
    mov qword [rbx + I_INO], 2
    mov dword [rbx + I_EFLAGS], 0
    mov rdi, rbx
    call fill_vfs
    mov [mounted], rbx
    movzx eax, word [sb + SB_STATE]
    mov [orig_state], rax
    cmp qword [ro], 0
    jne .line
    and word [sb + SB_STATE], ~1    ; "in uso": non smontato in modo pulito
    inc word [sb + SB_MNTCNT]
    call now_sec
    mov [sb + SB_MTIME], eax
    mov qword [sb_dirty], 1
    call flush_meta
.line:
    call make_line
    xor eax, eax
    jmp .out
.remount:                       ; mount -o remount,ro|rw sul punto di montaggio
    mov edi, AT_FDCWD
    mov rsi, r12
    mov edx, NF_FOLLOW
    mov rcx, upath
    call resolve_path
    IFERR .out
    cmp rax, [mounted]
    mov rax, -EINVAL
    jne .out
    xor eax, eax
    test r14d, MS_RDONLY
    setnz al
    cmp rax, [ro]
    je .re_same
    test rax, rax
    jz .re_rw
    mov [ro], rax               ; rw -> ro: il disco e' gia' coerente
    call ext2_shutdown_state
    jmp .re_same
.re_rw:
    test dword [sb + SB_ROCOMPAT], ~ROCOMPAT_OK
    mov rax, -EROFS
    jnz .out
    mov qword [ro], 0
    and word [sb + SB_STATE], ~1
    mov qword [sb_dirty], 1
    call flush_meta
.re_same:
    call make_line
    xor eax, eax
    jmp .out
.nomem:
    mov rax, -ENOMEM
.fail:
    push rax
    call free_bufs
    pop rax
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ext2_shutdown_state: superblocco con lo stato di prima del mount
ext2_shutdown_state:
    mov rax, [orig_state]
    mov [sb + SB_STATE], ax
    mov qword [sb_dirty], 1
    jmp ext2_sync

; make_line: ext2_mnt_line = "/dev/vda <percorso> ext2 rw,relatime 0 0\n"
make_line:
    push rbx
    mov rdi, ext2_mnt_line
    mov rsi, s_mnt1
    call .cat
    push rdi
    mov rdi, [mounted]
    call build_path
    pop rdi
    test rax, rax
    js .done
    cmp rax, 256
    ja .done
    mov rsi, cwd_buf
    call .cat
    mov rsi, s_mnt_rw
    cmp qword [ro], 0
    je .rw
    mov rsi, s_mnt_ro
.rw:
    call .cat
.done:
    mov byte [rdi], 0
    pop rbx
    ret
.cat:
    lodsb
    test al, al
    jz .r
    stosb
    jmp .cat
.r:
    ret

; umount2(target, flags): rifiuta se qualcosa nel disco e' in uso (file
; aperti, cartelle correnti), poi butta via la cache dei nomi e ricompare la
; cartella coperta
sys_umount2:
    push rbx
    push r12
    push r13
    mov rsi, rdi
    mov edi, AT_FDCWD
    mov edx, NF_FOLLOW
    mov rcx, upath
    call resolve_path
    IFERR .out
    mov rbx, rax
    mov rax, -EINVAL
    cmp qword [mounted], 0
    je .out
    cmp rbx, [mounted]
    jne .out
    cmp qword [rbx + I_REFS], 0
    jne .busy
    xor r12d, r12d
.chk:
    cmp r12, HBUCKETS
    jae .free
    mov rax, [icache + r12*8]
.chk_l:
    test rax, rax
    jz .chk_n
    cmp qword [rax + I_REFS], 0
    jne .busy
    mov rax, [rax + I_HNEXT]
    jmp .chk_l
.chk_n:
    inc r12
    jmp .chk
.free:
    mov rdi, [rbx + I_CHILDREN]
    call free_dents
    xor r12d, r12d
.fb:
    cmp r12, HBUCKETS
    jae .restore
    mov r13, [icache + r12*8]
    mov qword [icache + r12*8], 0
.fl:
    test r13, r13
    jz .fn
    mov eax, [r13 + I_MODE]
    and eax, S_IFMT
    cmp eax, S_IFDIR
    jne .nod
    mov rdi, [r13 + I_CHILDREN]
    call free_dents
.nod:
    cmp qword [r13 + I_CAP], 0
    je .nodata
    mov rdi, [r13 + I_DATA]
    call kfree
.nodata:
    mov rdi, r13
    mov r13, [r13 + I_HNEXT]
    call kfree
    jmp .fl
.fn:
    inc r12
    jmp .fb
.restore:
    mov rax, [saved]
    mov [rbx + I_CHILDREN], rax
    mov rax, [saved + 8]
    mov [rbx + I_MODE], eax
    mov rax, [saved + 16]
    mov [rbx + I_MTIME], rax
    mov rax, [saved + 24]
    mov [rbx + I_INO], rax
    mov rax, [saved + 32]
    mov [rbx + I_SIZE], rax
    xor eax, eax
    mov [rbx + I_EINO], rax
    mov [rbx + I_EFLAGS], eax
    mov [rbx + I_ELINKS], eax
    mov [rbx + I_EBLOCKS], rax
    cmp qword [ro], 0
    jne .bufs
    call ext2_shutdown_state    ; cache scritta, stato "smontato bene"
.bufs:
    xor eax, eax
    mov [mounted], rax
    mov [ro], rax
    mov byte [ext2_mnt_line], 0
    call free_bufs
    xor eax, eax
    jmp .out
.busy:
    mov rax, -EBUSY
.out:
    pop r13
    pop r12
    pop rbx
    ret

; free_dents: rdi = prima voce di una lista -> tutte liberate
free_dents:
    push rbx
    mov rbx, rdi
.l:
    test rbx, rbx
    jz .out
    mov rdi, rbx
    mov rbx, [rbx + D_NEXT]
    call kfree
    jmp .l
.out:
    pop rbx
    ret

; statfs(path, buf) / fstatfs(fd, buf): struct statfs di x86-64 (120 byte)
sys_statfs:
    push rbx
    mov rbx, rsi
    mov rsi, rdi
    mov edi, AT_FDCWD
    mov edx, NF_FOLLOW
    mov rcx, upath
    call resolve_path
    IFERR .out
    mov rdi, rax
    mov rsi, rbx
    call statfs_out
.out:
    pop rbx
    ret

sys_fstatfs:
    call fd_get
    test rax, rax
    jz .badf
    mov rdi, [rax + F_INODE]
    jmp statfs_out
.badf:
    mov rax, -EBADF
    ret

section .bss
sfs:        resq 15
section .text

; statfs_out: rdi = inode, rsi = buffer utente
statfs_out:
    push rsi
    push rdi
    mov rdi, sfs
    mov ecx, 15
    xor eax, eax
    rep stosq
    pop rdi
    mov qword [sfs + 64], 255           ; f_namelen
    cmp qword [rdi + I_EINO], 0
    je .ram
    cmp qword [mounted], 0
    je .ram
    mov qword [sfs], EXT2_MAGIC         ; f_type
    mov rax, [bsize]
    mov [sfs + 8], rax                  ; f_bsize
    mov [sfs + 72], rax                 ; f_frsize
    mov eax, [sb + SB_BLOCKS]
    mov [sfs + 16], rax                 ; f_blocks
    mov eax, [sb + SB_FREEB]
    mov [sfs + 24], rax                 ; f_bfree
    mov ecx, [sb + SB_RBLOCKS]
    sub rax, rcx
    jae .avail
    xor eax, eax
.avail:
    mov [sfs + 32], rax                 ; f_bavail (meno i riservati a root)
    mov eax, [sb + SB_INODES]
    mov [sfs + 40], rax                 ; f_files
    mov eax, [sb + SB_FREEI]
    mov [sfs + 48], rax                 ; f_ffree
    mov qword [sfs + 56], 0xFE00        ; f_fsid
    mov rax, [ro]
    mov [sfs + 80], rax                 ; f_flags: ST_RDONLY
    jmp .copy
.ram:
    mov qword [sfs], 0x01021994         ; TMPFS_MAGIC: tutto vive in RAM
    mov qword [sfs + 8], 4096
    mov qword [sfs + 72], 4096
    mov rax, [pmm_usable_frames]
    mov [sfs + 16], rax
    mov rax, [pmm_free_frames]
    mov [sfs + 24], rax
    mov [sfs + 32], rax
.copy:
    pop rdi
    mov rsi, sfs
    mov edx, 120
    jmp copy_to_user
