; =============================================================================
;  Frog OS - ext2.asm: filesystem ext2/ext3/ext4 su dischi virtio, in lettura
;  e scrittura (le parti di ext4 - extent, 64bit, checksum - sono in ext4.inc)
;
;  Piu' dischi montati insieme (anche uno dentro l'altro, e la radice "/").
;  Lo stato di un filesystem montato (superblocco, geometria, inode caricati)
;  sta in variabili globali tra ctx_begin e ctx_end: ctx_switch le scambia
;  con la copia nella struttura del mount, come switch_to fa con i processi.
;  Ogni ingresso dal VFS prende il lock del disco (il processo puo' dormire
;  durante l'I/O, che finisce con un interrupt) e passa al mount dell'inode.
;
;  Il VFS in RAM fa da cache dei nomi (come la dcache di Linux): una cartella
;  ext2 viene letta dal disco solo la prima volta che serve (dir_ready), e gli
;  inode caricati stanno in una tabella hash per mount, cosi' i link fisici
;  puntano allo stesso inode del VFS.
;
;  Buffer cache unica per tutti i dischi (chiave: disco + blocco, hash e
;  LRU, dimensione in base alla RAM): blocchi di dati e metadati. I dati dei
;  file si scrivono subito ("write-through") e restano in cache per le letture
;  successive; i blocchi letti in sequenza arrivano a gruppi di 256 KiB.
;  I metadati (bitmap, tabelle degli inode, blocchi indiretti, cartelle)
;  restano "sporchi" in cache e, con superblocco e descrittori di gruppo,
;  vanno sul disco con sync/fsync, umount, allo spegnimento, dopo 1 s di CPU
;  ferma (ext2_idle, dallo scheduler) o dopo 3 s di lavoro. Come Linux.
;
;  Sul disco: blocchi diretti, indiretti e doppi indiretti; voci di directory
;  a lunghezza variabile (con "filetype"). Le directory con indice htree
;  vengono trattate come lineari e alla prima modifica perdono l'indice,
;  come fa Linux. Un inode senza piu' link sparisce dal disco solo quando
;  l'ultimo file aperto su di lui viene chiuso.
; =============================================================================
bits 64
%include "vfs.inc"

extern blk_read, blk_write, blk_present, blk_count, blk_dev, disk_lock, disk_unlock
extern disk_owner, kmalloc, kfree, inode_new, puts, dir_link_mem, dir_lookup
extern in_busy, in_unmount
extern now_sec, strlen, get_user_path, resolve_path, build_path, root_inode
extern copy_to_user, copy_from_user, fd_get, upath, upath2, cwd_buf
extern pmm_usable_frames, pmm_free_frames, ticks, pc_purge

EXT2_MAGIC  equ 0xEF53
INCOMPAT_OK equ 0x62C6          ; filetype, recover, extent, 64bit, flex_bg, csum_seed, largedir
INCOMPAT_RO equ 0x0500          ; mmp, ea_inode: solo in lettura
ROCOMPAT_OK equ 0x1047F         ; sparse_super, large_file, btree_dir, huge_file, gdt_csum,
                                ; dir_nlink, extra_isize, metadata_csum, orphan_present
INDEX_FL    equ 0x1000          ; directory con indice htree
MS_RDONLY   equ 1
MS_REMOUNT  equ 0x20
HBUCKETS    equ 64              ; inode caricati, per mount
MAXM        equ 8               ; filesystem montati insieme
HB          equ 1024            ; secchi della buffer cache
RUNMAX      equ 262144          ; byte per richiesta al disco (il bounce del driver)
FLUSH_IDLE  equ 100             ; a CPU ferma: scrive dopo 1 s
FLUSH_BUSY  equ 300             ; durante il lavoro: dopo 3 s
ENOTBLK     equ 15

; buffer cache: un'intestazione per blocco
BH_KEY      equ 0               ; (disco + 1) << 32 | blocco; 0 = libero
BH_DATA     equ 8               ; un blocco del suo disco
BH_DIRTY    equ 16
BH_HNEXT    equ 24
BH_PREV     equ 32              ; lista LRU: in testa il piu' recente
BH_NEXT     equ 40
BH_SECT     equ 48              ; settori per blocco di quel disco
BH_CS       equ 56              ; checksum da calcolare prima di scriverlo (ext4):
                                ; tipo << 32 | seme dell'inode, 0 = nessuno
BH_SIZE     equ 64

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
IN_UIDHI    equ 120
IN_GIDHI    equ 122
IN_GEN      equ 100             ; i_generation
IN_CSUMLO   equ 0x7C            ; ext4: checksum dell'inode (16 bit bassi)
IN_EXTRA    equ 0x80            ; i_extra_isize
IN_CSUMHI   equ 0x82            ; checksum (16 bit alti)
IN_CRTIME   equ 0x90
EXTENTS_FL  equ 0x80000         ; i_block contiene un albero di extent
EH_MAGIC    equ 0xF30A
; superblocco ext4
SB_COMPAT   equ 92
SB_UUID     equ 0x68
SB_RGDT     equ 0xCE
SB_DESCSZ   equ 0xFE
SB_BLOCKSHI equ 0x150
SB_BACKUP   equ 0x24C
SB_CSUMTYPE equ 0x175
SB_CSUMSEED equ 0x270
SB_CSUM     equ 0x3FC
; descrittore di gruppo ext4
GD_FLAGS    equ 0x12
GD_BBCSUM   equ 0x18
GD_IBCSUM   equ 0x1A
GD_IUNUSED  equ 0x1C
GD_CSUM     equ 0x1E
GD_BBCSUM_HI equ 0x38
GD_IBCSUM_HI equ 0x3A
BG_INODE_UNINIT equ 1
BG_BLOCK_UNINIT equ 2

section .bss
; --- stato del filesystem montato corrente: lo scambia ctx_switch ----------
ctx_begin:
sb:         resb 1024           ; superblocco (byte 1024-2047 del disco)
icache:     resq HBUCKETS       ; inode di questo disco presenti nel VFS
mounted:    resq 1              ; radice del mount nel VFS
ro:         resq 1              ; montato in sola lettura
mydev:      resq 1              ; numero del disco (0 = vda)
bsize:      resq 1              ; byte per blocco
bspb:       resq 1              ; settori per blocco
ppb:        resq 1              ; puntatori per blocco
runblk:     resq 1              ; blocchi in una richiesta da RUNMAX
ipg:        resq 1
bpg:        resq 1
ngroups:    resq 1
isize:      resq 1
first_data: resq 1
gdt_block:  resq 1
gdt_nblk:   resq 1
gdt:        resq 1              ; tutti i descrittori di gruppo
sb_dirty:   resq 1
gdt_dirty:  resq 1
orig_state: resq 1
gdsz:       resq 1              ; byte per descrittore di gruppo (32 o 64)
fext:       resq 1              ; ext4: i file nuovi usano gli extent
fcsum:      resq 1              ; metadata_csum (crc32c su tutto)
fgdcs:      resq 1              ; gdt_csum senza metadata_csum (crc16 dei gruppi)
cseed:      resq 1              ; seme dei crc32c
dend:       resq 1              ; byte utili di un blocco di cartella (senza la coda)
rgdt:       resq 1              ; blocchi riservati alla crescita dei descrittori
fsp2:       resq 1              ; sparse_super2: copie del superblocco solo in...
bk0:        resq 1              ; ...questi due gruppi
bk1:        resq 1
bgflags:    resq 1              ; per gruppo: 1 bitmap blocchi, 2 bitmap inode, 4 descrittore
fstype:     resq 1              ; "ext2", "ext3" o "ext4" (per /proc/mounts)
ctx_end:
CTX_SIZE    equ ctx_end - ctx_begin

; --- globali ------------------------------------------------------------------
ino:        resb 1024           ; l'inode su cui si lavora ("cur_ino")
cur_ino:    resq 1
bmap_new:   resq 1
bm_ptr:     resq 1
dbuf:       resq 1              ; puntatori alle aree statiche qui sotto
zbuf:       resq 1
sbuf:       resq 1
mnts:       resq MAXM           ; filesystem montati, in ordine di montaggio
cur_ctx:    resq 1              ; di chi sono le variabili tra ctx_begin e ctx_end
dirty_since: resq 1             ; tick della prima modifica non ancora scritta
bh_hash:    resq HB
lru_head:   resq 1
lru_tail:   resq 1
bh_count:   resq 1
bh_bytes:   resq 1              ; memoria usata dai blocchi
bh_max:     resq 1              ; ... e massima (byte)
global bh_hits, bh_misses, bh_count, bh_max, bh_bytes
bh_hits:    resq 1
bh_misses:  resq 1
sfs:        resq 15
dbuf_area:  resb 4096
zbuf_area:  resb 4096           ; resta sempre a zero
sbuf_area:  resb RUNMAX

section .rodata
s_ext2:     db "ext2", 0
s_ext3:     db "ext3", 0
s_ext4:     db "ext4", 0
s_dotdot:   db "..", 0
s_dev:      db "dev", 0          ; restano in RAM sopra una radice su disco
s_proc:     db "proc", 0
s_tmp:      db "tmp", 0
s_mnt1:     db "/dev/vd", 0
s_mnt_rw:   db " rw,relatime 0 0", 10, 0
s_mnt_ro:   db " ro,relatime 0 0", 10, 0
msg_feat:   db "ext4: funzioni non supportate (inline_data, bigalloc, meta_bg, cifratura...)", 10, 0
msg_recov:  db "ext4: il journal va recuperato (e2fsck): montato in sola lettura", 10, 0
msg_rofeat: db "ext4: funzioni sconosciute, montato in sola lettura", 10, 0
msg_eio:    db "ext2: errore di lettura di una cartella", 10, 0
; tipo del VFS (mode >> 12) -> EXT2_FT_*
ftype:      db 0, 5, 3, 0, 2, 0, 4, 0, 1, 0, 7, 0, 6, 0, 0, 0

section .text
global sys_mount, sys_umount2, sys_statfs, sys_fstatfs, sys_sync
global ext2_load_dir, ext2_link, ext2_unlink, ext2_evict, ext2_read, ext2_write, ext2_kpread
global ext2_truncate, ext2_dirty, ext2_slurp, ext2_check_rm, ext2_check_link
global ext2_check_write, ext2_shutdown, ext2_idle, ext2_emit_mounts
global ext2_mount_root, bcache_inval_dev, ext2_pread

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
    call sb_csum
    mov edi, 2
    mov esi, 2
    mov rdx, sb
    call blk_write
.gd:
    cmp qword [gdt_dirty], 0
    je .out
    mov qword [gdt_dirty], 0
    call gd_csums
    mov rdi, [gdt_block]
    imul rdi, [bspb]
    mov rsi, [gdt_nblk]
    imul rsi, [bspb]
    mov rdx, [gdt]
    call blk_write
.out:
    ret

inval_ind:                      ; (i blocchi indiretti stanno nella buffer cache)
    ret

; ============================================================================
;  Buffer cache (tutti i dischi)
; ============================================================================
; bh_key: eax = blocco del disco corrente -> rax = chiave. Non tocca rdx.
bh_key:
    mov eax, eax
    mov rcx, [mydev]
    inc rcx
    shl rcx, 32
    or rax, rcx
    ret

; bh_bucket: rax = chiave -> rcx = indirizzo del secchio
bh_bucket:
    mov rcx, rax
    shr rcx, 32
    imul ecx, ecx, 0x45D9F3B
    xor ecx, eax
    and ecx, HB - 1
    lea rcx, [bh_hash + rcx*8]
    ret

; bh_find: rax = chiave -> rax = intestazione o 0
bh_find:
    mov rdx, rax
    call bh_bucket
    mov rax, [rcx]
.l:
    test rax, rax
    jz .out
    cmp [rax + BH_KEY], rdx
    je .out
    mov rax, [rax + BH_HNEXT]
    jmp .l
.out:
    ret

; bh_unhash: rbx = intestazione -> fuori dalla tabella, chiave 0
bh_unhash:
    mov rax, [rbx + BH_KEY]
    test rax, rax
    jz .out
    call bh_bucket
.l:
    mov rax, [rcx]
    test rax, rax
    jz .done
    cmp rax, rbx
    je .unl
    lea rcx, [rax + BH_HNEXT]
    jmp .l
.unl:
    mov rax, [rbx + BH_HNEXT]
    mov [rcx], rax
.done:
    mov qword [rbx + BH_KEY], 0
.out:
    ret

; bh_hashin: rbx = intestazione con la chiave
bh_hashin:
    mov rax, [rbx + BH_KEY]
    call bh_bucket
    mov rax, [rcx]
    mov [rbx + BH_HNEXT], rax
    mov [rcx], rbx
    ret

; lru_unlink / lru_front / lru_back: rbx = intestazione
lru_unlink:
    mov rax, [rbx + BH_PREV]
    mov rcx, [rbx + BH_NEXT]
    test rax, rax
    jz .head
    mov [rax + BH_NEXT], rcx
    jmp .n
.head:
    mov [lru_head], rcx
.n:
    test rcx, rcx
    jz .tail
    mov [rcx + BH_PREV], rax
    ret
.tail:
    mov [lru_tail], rax
    ret

lru_front:
    mov qword [rbx + BH_PREV], 0
    mov rax, [lru_head]
    mov [rbx + BH_NEXT], rax
    test rax, rax
    jz .empty
    mov [rax + BH_PREV], rbx
    jmp .set
.empty:
    mov [lru_tail], rbx
.set:
    mov [lru_head], rbx
    ret

lru_back:
    mov qword [rbx + BH_NEXT], 0
    mov rax, [lru_tail]
    mov [rbx + BH_PREV], rax
    test rax, rax
    jz .empty
    mov [rax + BH_NEXT], rbx
    jmp .set
.empty:
    mov [lru_head], rbx
.set:
    mov [lru_tail], rbx
    ret

; bh_writeback: rbx = intestazione sporca -> scritta sul suo disco
bh_writeback:
    push qword [blk_dev]
    mov rax, [rbx + BH_KEY]
    mov rcx, rax
    shr rcx, 32
    dec rcx
    mov [blk_dev], rcx
    mov eax, eax
    imul rax, [rbx + BH_SECT]
    mov rdi, rax
    mov rsi, [rbx + BH_SECT]
    cmp qword [rbx + BH_CS], 0
    je .w
    call bh_csum
.w:
    mov rdx, [rbx + BH_DATA]
    call blk_write
    pop qword [blk_dev]
    test rax, rax
    jnz .out
    mov qword [rbx + BH_DIRTY], 0
.out:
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
    call bh_key
    call bh_find
    test rax, rax
    jz .miss
    inc qword [bh_hits]
    mov rbx, rax
    test r13d, r13d
    jz .hit
    mov qword [rbx + BH_CS], 0  ; contenuto nuovo: niente checksum vecchio
    mov rdi, [rbx + BH_DATA]
    mov rcx, [bsize]
    xor eax, eax
    rep stosb
.hit:
    call lru_unlink
    call lru_front
    mov rax, [rbx + BH_DATA]
    jmp .out
.miss:
    inc qword [bh_misses]
    mov rax, [bh_bytes]
    add rax, [bsize]
    cmp rax, [bh_max]
    ja .evict
    mov edi, BH_SIZE
    call kmalloc
    test rax, rax
    jz .evict
    mov rbx, rax
    mov rdi, [bsize]
    call kmalloc
    test rax, rax
    jz .nodata
    mov [rbx + BH_DATA], rax
    mov qword [rbx + BH_KEY], 0
    inc qword [bh_count]
    mov rax, [bsize]
    add [bh_bytes], rax
    jmp .fill
.nodata:
    mov rdi, rbx
    call kfree
.evict:                         ; il meno usato di recente, scritto se sporco
    mov rbx, [lru_tail]
    test rbx, rbx
    jz .eio
    cmp qword [rbx + BH_DIRTY], 0
    je .clean
    call bh_writeback
    cmp qword [rbx + BH_DIRTY], 0
    jne .eio
.clean:
    call bh_unhash
    call lru_unlink
    mov rax, [rbx + BH_SECT]    ; blocco di un disco con blocchi d'altra misura?
    cmp rax, [bspb]
    je .fill
    shl rax, 9
    sub [bh_bytes], rax
    mov rdi, [rbx + BH_DATA]
    call kfree
    mov rdi, [bsize]
    call kmalloc
    test rax, rax
    jz .lost
    mov [rbx + BH_DATA], rax
    mov rax, [bsize]
    add [bh_bytes], rax
.fill:
    mov eax, r12d
    call bh_key
    mov [rbx + BH_KEY], rax
    mov rax, [bspb]
    mov [rbx + BH_SECT], rax
    mov qword [rbx + BH_DIRTY], 0
    mov qword [rbx + BH_CS], 0
    call bh_hashin
    call lru_front
    test r13d, r13d
    jnz .zero
    mov eax, r12d
    mov rdi, [rbx + BH_DATA]
    call read_blk
    test rax, rax
    jnz .bad
    mov rax, [rbx + BH_DATA]
    jmp .out
.zero:
    mov rdi, [rbx + BH_DATA]
    mov rcx, [bsize]
    xor eax, eax
    rep stosb
    mov rax, [rbx + BH_DATA]
    jmp .out
.lost:                          ; senza memoria: l'intestazione sparisce
    dec qword [bh_count]
    mov rdi, rbx
    call kfree
    jmp .eio
.bad:
    call bh_unhash
    call lru_unlink
    call lru_back
.eio:
    mov rax, -EIO
.out:
    pop r13
    pop r12
    pop rbx
    ret

; bmark: eax = blocco nella cache -> da scrivere (metadati: write-back)
bmark:
    call bh_key
    call bh_find
    test rax, rax
    jz .out
    mov qword [rax + BH_DIRTY], 1
    cmp qword [dirty_since], 0
    jne .out
    mov rcx, [ticks]
    inc rcx
    mov [dirty_since], rcx
.out:
    ret

; bforget: eax = blocco liberato -> fuori dalla cache senza scriverlo
bforget:
    push rbx
    call bh_key
    call bh_find
    test rax, rax
    jz .out
    mov rbx, rax
    mov qword [rbx + BH_DIRTY], 0
    call bh_unhash
    call lru_unlink
    call lru_back
.out:
    pop rbx
    ret

; bwrite_now: eax = blocco nella cache -> scritto subito (dati dei file)
bwrite_now:
    push rbx
    call bh_key
    call bh_find
    test rax, rax
    jz .none
    mov rbx, rax
    mov qword [rbx + BH_DIRTY], 1
    call bh_writeback
    xor eax, eax
    cmp qword [rbx + BH_DIRTY], 0
    je .out
    mov rax, -EIO
    jmp .out
.none:
    xor eax, eax
.out:
    pop rbx
    ret

; bcache_fill: eax = primo blocco, rcx = quanti (contigui) -> i mancanti
; arrivano in cache con una richiesta sola (quelli presenti non si toccano:
; potrebbero essere piu' nuovi del disco)
bcache_fill:
    push rbx
    push r12
    push r13
    mov r12d, eax
    mov r13, rcx
    xor ebx, ebx
.chk:
    cmp rbx, r13
    jae .ok
    lea eax, [r12 + rbx]
    call bh_key
    call bh_find
    test rax, rax
    jz .read
    inc rbx
    jmp .chk
.read:
    mov rdi, r12
    imul rdi, [bspb]
    mov rsi, r13
    imul rsi, [bspb]
    mov rdx, [sbuf]
    call blk_read
    test rax, rax
    jnz .out
    xor ebx, ebx
.ins:
    cmp rbx, r13
    jae .ok
    lea eax, [r12 + rbx]
    call bh_key
    call bh_find
    test rax, rax
    jnz .nx
    lea eax, [r12 + rbx]
    call bgetz
    cmp rax, -4095
    jae .out
    mov rdi, rax
    mov rsi, rbx
    imul rsi, [bsize]
    add rsi, [sbuf]
    mov rcx, [bsize]
    rep movsb
.nx:
    inc rbx
    jmp .ins
.ok:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; bcache_sync_dev: rdi = disco -> i suoi blocchi sporchi vanno sul disco
bcache_sync_dev:
    push rbx
    push r12
    lea r12, [rdi + 1]
    mov rbx, [lru_head]
.l:
    test rbx, rbx
    jz .out
    cmp qword [rbx + BH_DIRTY], 0
    je .n
    mov rax, [rbx + BH_KEY]
    shr rax, 32
    cmp rax, r12
    jne .n
    call bh_writeback
.n:
    mov rbx, [rbx + BH_NEXT]
    jmp .l
.out:
    pop r12
    pop rbx
    ret

; bcache_inval_dev: rdi = disco -> via i blocchi puliti (dopo una scrittura
; grezza su /dev/vdX). bcache_drop_dev: via tutti (dopo umount e sync).
bcache_inval_dev:
    mov esi, 1
    jmp bcache_drop
bcache_drop_dev:
    xor esi, esi
bcache_drop:
    push rbx
    push r12
    push r13
    push r14
    lea r12, [rdi + 1]
    mov r13d, esi
    mov rbx, [lru_head]
.l:
    test rbx, rbx
    jz .out
    mov r14, [rbx + BH_NEXT]
    mov rax, [rbx + BH_KEY]
    shr rax, 32
    cmp rax, r12
    jne .n
    test r13d, r13d
    jz .drop
    cmp qword [rbx + BH_DIRTY], 0
    jne .n
.drop:
    mov qword [rbx + BH_DIRTY], 0
    call bh_unhash
    call lru_unlink
    call lru_back
.n:
    mov rbx, r14
    jmp .l
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  Contesto del mount, lock e scritture differite
; ============================================================================
; ctx_save: le variabili del mount corrente tornano nella sua struttura
ctx_save:
    mov rax, [cur_ctx]
    test rax, rax
    jz .out
    lea rdi, [rax + M_CTX]
    mov rsi, ctx_begin
    mov ecx, CTX_SIZE
    rep movsb
.out:
    ret

; ctx_switch: rdi = mount -> le sue variabili diventano quelle correnti
ctx_switch:
    cmp rdi, [cur_ctx]
    je .dev
    push rdi
    call ctx_save
    pop rsi
    mov [cur_ctx], rsi
    lea rsi, [rsi + M_CTX]
    mov rdi, ctx_begin
    mov ecx, CTX_SIZE
    rep movsb
.dev:
    mov rax, [mydev]
    mov [blk_dev], rax
    ret

; ext2_sync: il mount corrente va sul disco (blocchi sporchi, superblocco, gruppi)
ext2_sync:
    cmp qword [mounted], 0
    je .out
    mov rdi, [mydev]
    call bcache_sync_dev
    call flush_meta
.out:
    ret

; sync_all: tutti i mount (col lock preso)
sync_all:
    push rbx
    xor ebx, ebx
.l:
    cmp rbx, MAXM
    jae .done
    mov rdi, [mnts + rbx*8]
    test rdi, rdi
    jz .n
    call ctx_switch
    call ext2_sync
.n:
    inc rbx
    jmp .l
.done:
    mov qword [dirty_since], 0
    pop rbx
    ret

; maybe_flush: alla fine di un'operazione, scrive se le modifiche sono vecchie
maybe_flush:
    mov rax, [dirty_since]
    test rax, rax
    jz .out
    mov rcx, [ticks]
    sub rcx, rax
    cmp rcx, FLUSH_BUSY
    jae sync_all
.out:
    ret

; ext2_idle: chiamata dallo scheduler quando la CPU non ha niente da fare
; (interrupt disabilitati: il driver aspetta girando, senza dormire)
ext2_idle:
    mov rax, [dirty_since]
    test rax, rax
    jz .out
    cmp qword [disk_owner], 0   ; qualcuno sta usando il disco (e dorme)
    jne .out
    mov rcx, [ticks]
    sub rcx, rax
    cmp rcx, FLUSH_IDLE
    jb .out
    call disk_lock
    call sync_all
    call disk_unlock
.out:
    ret

; sync() / fsync(fd) / fdatasync(fd) / syncfs(fd)
sys_sync:
    call disk_lock
    call sync_all
    call disk_unlock
    xor eax, eax
    ret

; enter: r11 = mount, r10 = funzione interna. Prende il lock, passa al mount,
; chiama la funzione con gli stessi argomenti e rilascia il lock.
enter:
    test r11, r11
    jz .inval
    push rdi
    push rsi
    push rdx
    push rcx
    push r8
    push r9
    push r10
    push r11
    call disk_lock
    mov rdi, [rsp]
    call ctx_switch
    pop r11
    pop r10
    pop r9
    pop r8
    pop rcx
    pop rdx
    pop rsi
    pop rdi
    call r10
    push rax
    call disk_unlock
    pop rax
    ret
.inval:
    mov rax, -EINVAL
    ret

; ingressi dal VFS: il mount viene dall'inode
ext2_load_dir:
    mov r11, [rdi + I_EMNT]
    mov r10, do_load_dir
    jmp enter
ext2_link:
    mov r11, [rdi + I_EMNT]
    mov r10, do_link
    jmp enter
ext2_unlink:
    mov r11, [rdi + I_EMNT]
    mov r10, do_unlink
    jmp enter
ext2_evict:
    mov r11, [rdi + I_EMNT]
    mov r10, do_evict
    jmp enter
ext2_truncate:
    mov r11, [rdi + I_EMNT]
    mov r10, do_truncate
    jmp enter
ext2_slurp:
    mov r11, [rdi + I_EMNT]
    mov r10, do_slurp
    jmp enter
ext2_dirty:
    xor eax, eax
    cmp qword [rdi + I_EINO], 0
    je .ret
    mov r11, [rdi + I_EMNT]
    mov r10, do_dirty
    jmp enter
.ret:
    ret
ext2_pread:
    mov r11, [rdi + I_EMNT]
    mov r10, do_pread
    jmp enter
; ext2_kpread: rdi = inode, rsi = destinazione nel kernel, rdx = offset,
; rcx = byte (tutti dentro il file) -> 0 o -errno
ext2_kpread:
    mov r11, [rdi + I_EMNT]
    mov r10, do_kpread
    jmp enter
ext2_read:
    mov r11, [r8 + F_INODE]
    mov r11, [r11 + I_EMNT]
    mov r10, do_read
    jmp enter
ext2_write:
    mov r11, [r8 + F_INODE]
    mov r11, [r11 + I_EMNT]
    mov r10, do_write
    jmp enter

; ============================================================================
;  Controlli senza lock (usano solo l'intestazione del mount)
; ============================================================================
; ext2_check_write: rdi = inode -> rax = 0 o -EROFS
ext2_check_write:
    xor eax, eax
    cmp qword [rdi + I_EINO], 0
    je .out
    mov rcx, [rdi + I_EMNT]
    test rcx, rcx
    jz .out
    cmp qword [rcx + M_RO], 0
    je .out
    mov rax, -EROFS
.out:
    ret

; ext2_check_rm: rdi = cartella, rsi = inode da togliere -> 0 / -EROFS / -EBUSY
ext2_check_rm:
    test dword [rsi + I_EFLAGS], EF_MNTROOT
    jnz .busy                   ; un punto di montaggio
    cmp qword [rdi + I_EINO], 0
    je .w
    cmp qword [rsi + I_EINO], 0
    je .busy                    ; /dev, /proc... in RAM sopra il disco
.w:
    jmp ext2_check_write
.busy:
    mov rax, -EBUSY
    ret

; ext2_check_link: rdi = cartella, rsi = inode esistente da collegare
; -> 0 / -EXDEV (filesystem diversi) / -EBUSY / -EROFS
ext2_check_link:
    test dword [rsi + I_EFLAGS], EF_MNTROOT
    jnz .busy
    mov rax, [rdi + I_EMNT]
    cmp rax, [rsi + I_EMNT]
    jne .xdev
    jmp ext2_check_write
.xdev:
    mov rax, -EXDEV
    ret
.busy:
    mov rax, -EBUSY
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
;       totale (espressione in rax), base, preparazione della bitmap,
;       dopo l'allocazione, 1 = parte da [bgoal]
; -> eax = elemento allocato (0 se pieno). edi = 1 per una directory (inode).
%macro ALLOC 10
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
    xor r8d, r8d                ; bit da cui partire nel primo gruppo
%if %10
    mov rax, [bgoal]            ; vicino al blocco precedente del file
    mov qword [bgoal], 0
    sub rax, %7
    jbe .nogoal
    xor edx, edx
    div qword [%5]
    cmp rax, [ngroups]
    jae .nogoal
    mov r12, rax
    mov r8, rdx
.nogoal:
%endif
    mov [astart], r8
    xor r13d, r13d
.grp:
    cmp r13, [ngroups]          ; il primo gruppo torna in fondo, dall'inizio
    ja .full
    lea rax, [r12 + r13]
    xor edx, edx
    div qword [ngroups]
    mov r14, rdx                ; gruppo
    mov rax, r14
    call gdp
    mov rbx, rax
    cmp word [rbx + %3], 0
    je .nextg
    call %8                     ; -> rax = bitmap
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
    mov rcx, [astart]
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
    mov rcx, [rsp]
    call %9                     ; rbx = descrittore, r14 = gruppo, rcx = bit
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
    mov qword [astart], 0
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

ALLOC balloc, GD_BBITMAP, GD_FREEB, SB_FREEB, bpg, TOTAL_BLOCKS, [first_data], bprep, bpost, 1
ALLOC ialloc, GD_IBITMAP, GD_FREEI, SB_FREEI, ipg, TOTAL_INODES, 1, iprep, ipost, 0

; FREE nome, campo bitmap, campo liberi, campo liberi nel sb, per gruppo, base,
;      bit di bgflags
; eax = elemento da liberare, edx = 1 se era una directory (inode)
%macro FREE 7
%1:
    push rbx
    push r12
    push r13
    push r14
    mov r13d, edx
    mov eax, eax
    sub rax, %6
    jb .out
    xor edx, edx
    div qword [%5]
    mov r12, rdx                ; bit
    cmp rax, [ngroups]
    jae .out
    mov r14, rax                ; gruppo
    call gdp
    mov rbx, rax
    mov eax, [rbx + %2]
    call bget
    cmp rax, -4095
    jae .out
    btr qword [rax], r12
    jnc .out                    ; era gia' libero: non contarlo due volte
    mov eax, [rbx + %2]
    call bmark
    mov eax, r14d
    mov edx, %7
    call gmark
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
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
%endmacro

FREE bfree_raw, GD_BBITMAP, GD_FREEB, SB_FREEB, bpg, [first_data], 5
FREE ifree, GD_IBITMAP, GD_FREEI, SB_FREEI, ipg, 1, 6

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
    call gdp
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
    push rax
    call ino_csum
    pop rax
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
; Un inode ext4 con gli extent passa a ext_bmap.
bmap:
    test dword [ino + IN_FLAGS], EXTENTS_FL
    jnz ext_bmap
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

; read_range: rdi = destinazione, rsi = posizione, rdx = byte, ecx = 1 se la
; destinazione e' nello spazio utente (inode in "ino") -> rax = byte copiati,
; oppure -errno se non ne ha copiato nessuno. I blocchi contigui fino alla
; fine del file arrivano in cache con una richiesta sola (read-ahead).
read_range:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r14, rsi
    mov r15, rdx
    mov ebp, ecx
    xor ebx, ebx
.loop:
    test r15, r15
    jz .done
    mov rax, r14
    xor edx, edx
    div qword [bsize]
    push rax                    ; blocco logico
    call ino_size               ; blocchi fino alla fine del file
    add rax, [bsize]
    dec rax
    xor edx, edx
    div qword [bsize]
    sub rax, [rsp]
    ja .k
    mov eax, 1
.k:
    cmp rax, [runblk]
    jbe .k2
    mov rax, [runblk]
.k2:
    mov rcx, rax
    pop rax
    xor edx, edx
    call map_run
    test rdx, rdx
    jnz .err_rdx
    test eax, eax
    jz .hole
    mov r13d, eax
    push rcx
    call bcache_fill
    pop rcx
    push rcx                    ; [rsp] = blocchi del gruppo ancora da usare
.blk:
    cmp qword [rsp], 0
    je .run_done
    test r15, r15
    jz .run_done
    mov eax, r13d
    call bget
    cmp rax, -4095
    jae .err_pop
    mov rsi, rax
    call .chunk
    call .copy
    test rax, rax
    jnz .err_pop
    inc r13d
    dec qword [rsp]
    jmp .blk
.run_done:
    add rsp, 8
    jmp .loop
.hole:                          ; buco nel file: zeri
    mov rsi, [zbuf]
    call .chunk
    call .copy
    test rax, rax
    jnz .err
    jmp .loop
.err_pop:
    add rsp, 8
    jmp .err
.err_rdx:
    mov rax, rdx
.err:
    test rbx, rbx
    jnz .done
    jmp .out
.done:
    mov rax, rbx
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
; .chunk: rsi = inizio del blocco -> rsi += offset di r14, rcx = byte da copiare
.chunk:
    mov rax, r14
    xor edx, edx
    div qword [bsize]
    add rsi, rdx
    mov rcx, [bsize]
    sub rcx, rdx
    cmp rcx, r15
    jbe .cr
    mov rcx, r15
.cr:
    ret
; .copy: rsi, rcx -> a r12 + rbx, poi avanza -> rax = 0 / -EFAULT
.copy:
    lea rdi, [r12 + rbx]
    push rcx
    test ebp, ebp
    jz .kern
    mov rdx, rcx
    call copy_to_user
    pop rcx
    test rax, rax
    jnz .cret
    jmp .adv
.kern:
    rep movsb
    pop rcx
.adv:
    add rbx, rcx
    add r14, rcx
    sub r15, rcx
    xor eax, eax
.cret:
    ret

; read_k: rdi = destinazione (kernel), rsi = byte dall'inizio dell'inode in
; "ino" (edx ignorato) -> rax = 0 / -errno
read_k:
    push rsi
    mov rdx, rsi
    xor esi, esi
    xor ecx, ecx
    call read_range
    pop rcx
    cmp rax, rcx
    je .ok
    test rax, rax
    js .out
    mov rax, -EIO
.out:
    ret
.ok:
    xor eax, eax
    ret

; do_pread: rdi = inode, rsi = destinazione utente, rdx = offset, rcx = byte
; (dentro il file) -> rax = 0 / -errno
do_kpread:
    xor eax, eax                ; verso il kernel
    jmp pread_common
do_pread:
    mov eax, 1                  ; verso lo spazio utente
pread_common:
    push rbx
    push r12
    push r13
    push rax
    mov r12, rsi
    mov r13, rdx
    mov rbx, rcx
    mov eax, [rdi + I_EINO]
    call iread
    pop rcx
    test rax, rax
    jnz .out
    mov rdi, r12
    mov rsi, r13
    mov rdx, rbx
    call read_range
    cmp rax, rbx
    je .ok
    test rax, rax
    js .out
    mov rax, -EIO
    jmp .out
.ok:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; do_read: r8 = file, rsi = buffer utente, rdx = byte -> letti o -errno
do_read:
    push rbx
    push r12
    push r13
    mov rbx, r8
    mov r12, rsi
    mov r13, rdx
    mov r9, [rbx + F_INODE]
    mov rax, [rbx + F_POS]
    mov rcx, [r9 + I_SIZE]
    cmp rax, rcx
    jae .zero
    sub rcx, rax
    cmp r13, rcx
    jbe .n
    mov r13, rcx
.n:
    mov eax, [r9 + I_EINO]
    call iread
    test rax, rax
    jnz .out
    mov rdi, r12
    mov rsi, [rbx + F_POS]
    mov rdx, r13
    mov ecx, 1
    call read_range
    test rax, rax
    js .out
    add [rbx + F_POS], rax
    jmp .out
.zero:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; do_write: r8 = file, rsi = buffer utente, rdx = byte -> scritti o -errno.
; I dati vanno subito sul disco (blocchi interi contigui in una richiesta) e
; restano in cache.
do_write:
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
    mov rdi, r13                ; il file cambia: via le sue pagine mappate
    call pc_purge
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
    test rdx, rdx
    jnz .part
    cmp r15, [bsize]
    jb .part
    push rax                    ; blocchi interi: quanti in una richiesta
    mov rax, r15
    xor edx, edx
    div qword [bsize]
    mov rcx, rax
    cmp rcx, [runblk]
    jbe .k
    mov rcx, [runblk]
.k:
    pop rax
    mov edx, 1
    call map_run
    test rdx, rdx
    jnz .err_rdx
    push rax                    ; [rsp+16] = primo blocco
    push rcx                    ; [rsp+8]  = quanti
    mov rdx, rcx
    imul rdx, [bsize]
    push rdx                    ; [rsp]    = byte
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
    xor ecx, ecx                ; anche in cache, per chi rilegge
.upd:
    cmp rcx, [rsp + 8]
    jae .upd_done
    push rcx
    mov eax, [rsp + 24]
    add eax, ecx
    call bgetz
    pop rcx
    cmp rax, -4095
    jae .upd_next
    mov rdi, rax
    mov rsi, rcx
    imul rsi, [bsize]
    add rsi, [sbuf]
    push rcx
    mov rcx, [bsize]
    rep movsb
    pop rcx
.upd_next:
    inc rcx
    jmp .upd
.upd_done:
    pop rdx
    add rsp, 16
    add rbp, rdx
    add r14, rdx
    sub r15, rdx
    jmp .loop
.part:                          ; pezzo di un blocco: lettura, modifica, scrittura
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
    push rax                    ; [rsp+16] = blocco
    push rcx                    ; [rsp+8]  = offset
    push r8                     ; [rsp]    = byte
    cmp qword [bmap_new], 0
    jne .new
    call bget
    jmp .got
.new:
    call bgetz                  ; blocco appena allocato: zeri
.got:
    cmp rax, -4095
    jae .err_pop
    mov rdi, rax
    add rdi, [rsp + 8]
    lea rsi, [r12 + rbp]
    mov rdx, [rsp]
    call copy_from_user
    test rax, rax
    jnz .fault_pop
    mov eax, [rsp + 16]
    call bwrite_now
    test rax, rax
    jnz .err_pop
    pop rdx
    add rsp, 16
    add rbp, rdx
    add r14, rdx
    sub r15, rdx
    jmp .loop
.fault_pop:                     ; il buffer e' a meta': meglio non tenerlo
    mov eax, [rsp + 16]
    call bforget
    mov rax, -EFAULT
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

; ============================================================================
;  Liberare i blocchi di un file (troncamento e cancellazione)
; ============================================================================
; free_from: rdi = primo blocco logico da liberare (inode in "ino")
free_from:
    test dword [ino + IN_FLAGS], EXTENTS_FL
    jnz ext_free_from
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
    call xattr_csum
    mov eax, r12d
    mov rdi, [dbuf]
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
    call dir_unindex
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
    cmp rsi, [dend]             ; (la coda col checksum non si tocca)
    jae .next
    lea r8, [rdi + rsi]
    movzx r9d, word [r8 + 4]    ; rec_len
    cmp r9d, 8
    jb .eio
    lea rax, [rsi + r9]
    cmp rax, [dend]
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
    call bmark_dir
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
    mov rdi, rax
    call dir_put_tail
    mov rax, [dend]
    mov [r8 + 4], ax
    call fill_entry
    pop rax
    call bmark_dir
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
    call dir_unindex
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
    call bmark_dir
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
    mov rax, [cur_ctx]
    mov [rdi + I_EMNT], rax
    movzx eax, word [ino + IN_UID]      ; proprietario: 16 bit bassi + 16 alti
    movzx ecx, word [ino + IN_UIDHI]
    shl ecx, 16
    or eax, ecx
    mov [rdi + I_UID], eax
    movzx eax, word [ino + IN_GID]
    movzx ecx, word [ino + IN_GIDHI]
    shl ecx, 16
    or eax, ecx
    mov [rdi + I_GID], eax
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

; do_load_dir: rdi = cartella del VFS con I_EINO, ancora da leggere
do_load_dir:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov rbx, rdi
    test dword [rbx + I_EFLAGS], EF_LOADED
    jnz .out                    ; un altro l'ha letta mentre aspettavamo il lock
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
    mov rdi, rbx                ; nome gia' presente in RAM (es. /dev sopra la
    lea rsi, [rbp + 8]          ; radice del disco): quello del disco resta coperto
    movzx edx, byte [rbp + 6]
    call dir_lookup
    test rax, rax
    jnz .entry
    mov eax, [rbp]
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

; put_owner: rbx = inode del VFS -> proprietario e gruppo in "ino"
put_owner:
    mov eax, [rbx + I_UID]
    mov [ino + IN_UID], ax
    shr eax, 16
    mov [ino + IN_UIDHI], ax
    mov eax, [rbx + I_GID]
    mov [ino + IN_GID], ax
    shr eax, 16
    mov [ino + IN_GIDHI], ax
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
    call put_owner
    call now_sec
    mov [ino + IN_ATIME], eax
    mov [ino + IN_CTIME], eax
    mov [ino + IN_MTIME], eax
    mov [rbx + I_MTIME], rax
    mov word [ino + IN_LINKS], 1
    call ino_new_ext4           ; generazione, campi estesi
    mov eax, [rbx + I_MODE]
    and eax, S_IFMT
    cmp eax, S_IFDIR
    je .dir
    cmp eax, S_IFLNK
    je .link
    cmp eax, S_IFREG
    jne .write
    call ext_init_root
    jmp .write
.dir:
    mov word [ino + IN_LINKS], 2
    call ext_init_root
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
    call dir_put_tail
    mov [rdi], r13d             ; "."
    mov word [rdi + 4], 12
    mov byte [rdi + 6], 1
    mov byte [rdi + 8], '.'
    mov eax, [r12 + I_EINO]     ; ".."
    mov [rdi + 12], eax
    mov rax, [dend]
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
    call bmark_dir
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
    call ext_init_root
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
do_link:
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
    mov rdi, rbx                ; il nome c'e' gia' (un altro processo l'ha
    mov rsi, r12                ; creato mentre aspettavamo il disco)?
    mov rdx, r13
    call dir_lookup
    test rax, rax
    mov rax, -EEXIST
    jnz .out
    xor ebp, ebp
    cmp qword [r14 + I_EINO], 0
    je .new
    mov rax, [r14 + I_EMNT]     ; un altro disco: niente link
    cmp rax, [rbx + I_EMNT]
    mov rax, -EXDEV
    jne .out
    jmp .exists
.new:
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
do_unlink:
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
do_evict:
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

; map_run: eax = blocco logico, edx = allocare?, rcx = blocchi al massimo
; -> rax = primo blocco fisico (0 = buco, allora rcx = 1), rcx = quanti sono
; contigui sul disco, rdx = 0 o -errno
map_run:
    test dword [ino + IN_FLAGS], EXTENTS_FL
    jz .ind
    test edx, edx               ; extent in lettura: la corsa la dice l'extent
    jnz .ind
    push rcx
    call ext_bmap
    pop r8
    test rdx, rdx
    jnz .r
    test eax, eax
    jz .h
    cmp rcx, r8
    jbe .r
    mov rcx, r8
.r:
    ret
.h:
    mov ecx, 1
    ret
.ind:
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
    cmp qword [fext], 0
    je .ind
    test dword [sb + SB_ROCOMPAT], 2
    jz .ind
    mov eax, 0xFFFFFFFF         ; extent: blocchi logici a 32 bit
    imul rax, [bsize]
    ret
.ind:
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

; finish_write (per ext2_write): r13 = inode del VFS, r14 = posizione finale
finish_write:
    cmp r14, [r13 + I_SIZE]
    jbe .t
    mov [r13 + I_SIZE], r14
    mov [ino + IN_SIZE], r14d
    mov rax, r14
    shr rax, 32
    mov [ino + IN_SIZEHI], eax
.t:
    call touch_ino
    mov eax, [ino + IN_MTIME]
    mov [r13 + I_MTIME], rax
    mov eax, [ino + IN_BLOCKS]
    mov [r13 + I_EBLOCKS], rax
    call iwrite
    jmp maybe_flush

; ext2_truncate: rdi = inode del VFS, rsi = nuova dimensione -> 0 / -errno
do_truncate:
    call pc_purge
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
    call bget
    pop rcx
    pop rdx
    cmp rax, -4095
    jae .set
    mov rdi, rax
    add rdi, rcx
    neg rcx
    add rcx, [bsize]
    xor eax, eax
    rep stosb
    mov eax, edx
    call bwrite_now
.set:
    mov [rbx + I_SIZE], r12
    mov [ino + IN_SIZE], r12d
    mov rax, r12
    shr rax, 32
    mov [ino + IN_SIZEHI], eax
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
do_dirty:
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
    call put_owner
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
do_slurp:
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

; cache_init: buffer statici e dimensione della cache (1/16 della RAM,
; tra 512 KiB e 64 MiB)
cache_init:
    mov qword [dbuf], dbuf_area
    mov qword [zbuf], zbuf_area
    mov qword [sbuf], sbuf_area
    cmp qword [bh_max], 0
    jne .out
    mov rax, [pmm_usable_frames]
    shl rax, 12 - 4
    cmp rax, 512 * 1024
    jae .lo
    mov eax, 512 * 1024
.lo:
    cmp rax, 64 << 20
    jbe .hi
    mov eax, 64 << 20
.hi:
    mov [bh_max], rax
.out:
    ret

; ext2_shutdown_state: superblocco con lo stato di prima del mount, e tutto
; sul disco
ext2_shutdown_state:
    mov rax, [orig_state]
    mov [sb + SB_STATE], ax
    mov qword [sb_dirty], 1
    jmp ext2_sync

; ext2_shutdown: allo spegnimento ogni disco risulta smontato bene
ext2_shutdown:
    push rbx
    call disk_lock
    xor ebx, ebx
.l:
    cmp rbx, MAXM
    jae .done
    mov rdi, [mnts + rbx*8]
    test rdi, rdi
    jz .n
    call ctx_switch
    cmp qword [ro], 0
    jne .n
    call ext2_shutdown_state
.n:
    inc rbx
    jmp .l
.done:
    call disk_unlock
    pop rbx
    ret

; make_line: riga di /proc/mounts del mount corrente
make_line:
    push rbx
    mov rbx, [cur_ctx]
    lea rdi, [rbx + M_LINE]
    mov rsi, s_mnt1
    call .cat
    mov al, 'a'
    add al, [mydev]
    stosb
    mov al, ' '
    stosb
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
    mov al, ' '
    stosb
    mov rsi, [fstype]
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

; ext2_emit_mounts: rdi = uscita di /proc/mounts -> righe aggiunte (rdi avanza)
ext2_emit_mounts:
    push rbx
    xor ebx, ebx
.l:
    cmp rbx, MAXM
    jae .out
    mov rax, [mnts + rbx*8]
    test rax, rax
    jz .n
    lea rsi, [rax + M_LINE]
.c:
    lodsb
    test al, al
    jz .n
    stosb
    jmp .c
.n:
    inc rbx
    jmp .l
.out:
    pop rbx
    ret

; move_entry (per do_mount): rbp = mount, rbx = radice, rsi = nome. La voce
; con quel nome passa dalla cartella coperta alla radice del disco: resta in
; RAM sopra la cartella omonima del disco (come un mount di Linux).
move_entry:
    lea rcx, [rbp + M_SAVED + I_CHILDREN]
.f:
    mov rdx, [rcx]
    test rdx, rdx
    jz .out
    push rsi
    push rcx
    push rdx
    lea rdi, [rdx + D_NAME]
    call streq_k
    pop rdx
    pop rcx
    pop rsi
    je .found
    mov rcx, rdx                ; D_NEXT sta all'offset 0
    jmp .f
.found:
    mov rax, [rdx + D_NEXT]
    mov [rcx], rax
    mov qword [rdx + D_NEXT], 0
    lea rcx, [rbx + I_CHILDREN]
.t:
    cmp qword [rcx], 0
    je .app
    mov rcx, [rcx]
    jmp .t
.app:
    mov [rcx], rdx
.out:
    ret

; do_mount: rdi = cartella del VFS, esi = disco, edx = flag, ecx = 1 per la
; radice (dev, proc e tmp restano in RAM) -> rax = 0 / -errno. Col lock.
do_mount:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12d, esi
    mov r13d, edx
    mov r14d, ecx
    mov rax, -ENODEV
    cmp r12, [blk_count]
    jae .out
    mov eax, [rbx + I_MODE]
    and eax, S_IFMT
    cmp eax, S_IFDIR
    mov rax, -ENOTDIR
    jne .out
    test dword [rbx + I_EFLAGS], EF_MNTROOT
    jnz .busy
    xor ecx, ecx                ; disco gia' montato? posto libero?
    mov r15, -1
.scan:
    cmp rcx, MAXM
    jae .scanned
    mov rax, [mnts + rcx*8]
    test rax, rax
    jz .slot
    cmp [rax + M_DEV], r12
    je .busy
    jmp .ns
.slot:
    cmp r15, -1
    jne .ns
    mov r15, rcx
.ns:
    inc rcx
    jmp .scan
.scanned:
    cmp r15, -1
    je .busy
    call cache_init
    mov edi, M_CTX + CTX_SIZE
    call kmalloc
    test rax, rax
    jz .nomem
    mov rbp, rax
    mov rdi, rax
    xor eax, eax
    mov ecx, M_CTX
    rep stosb
    mov [rbp + M_DEV], r12
    mov rax, [rbx + I_EMNT]
    mov [rbp + M_PARENT], rax
    call ctx_save               ; contesto nuovo, vuoto
    mov [cur_ctx], rbp
    mov rdi, ctx_begin
    xor eax, eax
    mov ecx, CTX_SIZE
    rep stosb
    mov [mydev], r12
    mov [blk_dev], r12

    mov edi, 2                  ; superblocco: byte 1024-2047
    mov esi, 2
    mov rdx, sb
    call blk_read
    test rax, rax
    jnz .fail
    mov rax, -EINVAL
    cmp word [sb + SB_MAGIC], EXT2_MAGIC
    jne .fail
    test dword [sb + SB_INCOMPAT], ~(INCOMPAT_OK | INCOMPAT_RO)
    jnz .nofeat
    test dword [sb + SB_ROCOMPAT], 0x200    ; bigalloc: blocchi a grappoli
    jz .feat_ok
.nofeat:
    mov rsi, msg_feat
    call puts
    mov rax, -EINVAL
    jmp .fail
.feat_ok:
    xor eax, eax
    test r13d, MS_RDONLY
    setnz al
    mov [ro], rax
    test dword [sb + SB_INCOMPAT], 4    ; journal da recuperare
    jz .norec
    cmp qword [ro], 0
    jne .norec
    mov qword [ro], 1
    mov rsi, msg_recov
    call puts
.norec:
    call ro_features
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
    ja .fail
    mov eax, 1024
    shl eax, cl
    mov [bsize], rax
    shr eax, 9
    mov [bspb], rax
    mov rax, [bsize]
    shr rax, 2
    mov [ppb], rax
    mov eax, RUNMAX
    xor edx, edx
    div qword [bsize]
    mov [runblk], rax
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
    jb .fail
    cmp ecx, 1024
    ja .fail
    mov [isize], rcx
    cmp qword [ipg], 0
    je .fail
    cmp qword [bpg], 0
    je .fail
    mov eax, [sb + SB_BLOCKS]   ; gruppi = ceil((blocchi - primo) / per gruppo)
    sub rax, [first_data]
    add rax, [bpg]
    dec rax
    xor edx, edx
    div qword [bpg]
    mov [ngroups], rax
    call ext4_geometry          ; descrittori, checksum, tipo
    test rax, rax
    jnz .fail
    mov rax, [ngroups]
    imul rax, [gdsz]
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
    jz .fail_nomem
    mov rdi, [gdt_block]
    imul rdi, [bspb]
    mov rsi, [gdt_nblk]
    imul rsi, [bspb]
    mov rdx, [gdt]
    call blk_read
    test rax, rax
    jnz .fail
    call ext4_bgflags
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
    ; era (anche un inode di un altro disco) torna com'era con umount
    mov rdi, [rbp + M_PARENT]
    test rdi, rdi
    jz .copy
    call ctx_switch             ; fuori dalla tabella del disco di sotto
    mov rdi, rbx
    call icache_del
    mov rdi, rbp
    call ctx_switch
.copy:
    lea rdi, [rbp + M_SAVED]
    mov rsi, rbx
    mov ecx, I_SIZEOF
    rep movsb
    mov qword [rbx + I_CHILDREN], 0
    test r14d, r14d
    jz .nokeep
    mov rsi, s_dev
    call move_entry
    mov rsi, s_proc
    call move_entry
    mov rsi, s_tmp
    call move_entry
.nokeep:
    movzx eax, word [ino + IN_MODE]
    mov [rbx + I_MODE], eax
    mov qword [rbx + I_EINO], 2
    mov qword [rbx + I_INO], 2
    mov dword [rbx + I_EFLAGS], EF_MNTROOT
    mov qword [rbx + I_HNEXT], 0
    mov rdi, rbx
    call fill_vfs
    mov [mounted], rbx
    mov [rbp + M_ROOT], rbx
    mov rax, [ro]
    mov [rbp + M_RO], rax
    mov [mnts + r15*8], rbp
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
.fail_nomem:
    mov rax, -ENOMEM
.fail:
    push rax
    mov rdi, [gdt]
    test rdi, rdi
    jz .nogdt
    call kfree
.nogdt:
    mov rdi, [bgflags]
    test rdi, rdi
    jz .nobgf
    call kfree
.nobgf:
    mov qword [cur_ctx], 0      ; le variabili correnti non valgono nulla
    mov rdi, rbp
    call kfree
    pop rax
    jmp .out
.busy:
    mov rax, -EBUSY
    jmp .out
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

; do_remount: r14d = flag (mount corrente) -> rax
do_remount:
    xor eax, eax
    test r14d, MS_RDONLY
    setnz al
    cmp rax, [ro]
    je .same
    test rax, rax
    jz .rw
    mov [ro], rax               ; rw -> ro: tutto sul disco, stato pulito
    call ext2_shutdown_state
    jmp .same
.rw:
    call ro_features
    mov rax, -EROFS
    jnz .out
    test dword [sb + SB_INCOMPAT], 4
    jnz .out
    mov qword [ro], 0
    and word [sb + SB_STATE], ~1
    mov qword [sb_dirty], 1
    call flush_meta
.same:
    mov rax, [cur_ctx]
    mov rcx, [ro]
    mov [rax + M_RO], rcx
    call make_line
    xor eax, eax
.out:
    ret

; mount(source, target, fstype, flags, data)
sys_mount:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r15, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    test r14d, MS_REMOUNT
    jnz .remount
    cmp qword [blk_present], 0
    mov rax, -ENODEV
    je .out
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
    mov edi, AT_FDCWD           ; sorgente: un disco virtio (/dev/vdX)
    mov rsi, r15
    mov edx, NF_FOLLOW
    mov rcx, upath
    call resolve_path
    IFERR .out
    mov ecx, [rax + I_MODE]
    and ecx, S_IFMT
    cmp ecx, S_IFBLK
    jne .notblk
    cmp qword [rax + I_DEV], DEV_VDA
    jne .notblk
    mov rax, [rax + I_RDEV]
    shr eax, 4
    and eax, 0xF
    mov r15, rax
    mov edi, AT_FDCWD           ; destinazione: una cartella
    mov rsi, r12
    mov edx, NF_FOLLOW
    mov rcx, upath
    call resolve_path
    IFERR .out
    mov rbx, rax
    call disk_lock
    mov rdi, rbx
    mov esi, r15d
    mov edx, r14d
    xor ecx, ecx
    call do_mount
    push rax
    call disk_unlock
    pop rax
    jmp .out
.remount:                       ; mount -o remount,ro|rw sul punto di montaggio
    mov edi, AT_FDCWD
    mov rsi, r12
    mov edx, NF_FOLLOW
    mov rcx, upath
    call resolve_path
    IFERR .out
    mov rbx, rax
    mov rax, -EINVAL
    test dword [rbx + I_EFLAGS], EF_MNTROOT
    jz .out
    call disk_lock
    mov rdi, [rbx + I_EMNT]
    call ctx_switch
    call do_remount
    push rax
    call disk_unlock
    pop rax
    jmp .out
.notblk:
    mov rax, -ENOTBLK
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ext2_mount_root: edi = disco -> il suo ext2 diventa "/" (per root=/dev/vdX)
ext2_mount_root:
    push rbx
    mov ebx, edi
    call disk_lock
    mov rdi, [root_inode]
    mov esi, ebx
    xor edx, edx
    mov ecx, 1
    call do_mount
    push rax
    call disk_unlock
    pop rax
    pop rbx
    ret

; umount2(target, flags)
sys_umount2:
    push rbx
    mov rsi, rdi
    mov edi, AT_FDCWD
    mov edx, NF_FOLLOW
    mov rcx, upath
    call resolve_path
    IFERR .out
    mov rbx, rax
    call disk_lock
    mov rdi, rbx
    call do_umount
    push rax
    call disk_unlock
    pop rax
.out:
    pop rbx
    ret

; do_umount: rdi = radice di un mount. Rifiuta se qualcosa e' in uso (file
; aperti, cartelle correnti, altri dischi montati dentro), poi scrive tutto,
; butta la cache dei nomi e rimette la cartella coperta.
do_umount:
    push rbx
    push rbp
    push r12
    push r13
    mov rbx, rdi
    mov rax, -EINVAL
    test dword [rbx + I_EFLAGS], EF_MNTROOT
    jz .out
    mov rbp, [rbx + I_EMNT]
    cmp rbx, [root_inode]
    je .busy
    xor ecx, ecx
.child:
    cmp rcx, MAXM
    jae .child_ok
    mov rax, [mnts + rcx*8]
    test rax, rax
    jz .cn
    cmp [rax + M_PARENT], rbp
    je .busy
.cn:
    inc rcx
    jmp .child
.child_ok:
    mov rdi, rbp
    call ctx_switch
    mov rdi, rbx                ; riferimenti veri (non le sorveglianze inotify)
    call in_busy
    test rax, rax
    jne .busy
    xor r12d, r12d
.chk:
    cmp r12, HBUCKETS
    jae .write
    mov rax, [icache + r12*8]
.chk_l:
    test rax, rax
    jz .chk_n
    push rax
    mov rdi, rax
    call in_busy
    test rax, rax
    pop rax
    jne .busy
    mov rax, [rax + I_HNEXT]
    jmp .chk_l
.chk_n:
    inc r12
    jmp .chk
.write:
    mov rdi, rbp                ; inotify: IN_UNMOUNT, e le sorveglianze finiscono
    call in_unmount
    cmp qword [ro], 0
    jne .synced
    mov rax, [orig_state]
    mov [sb + SB_STATE], ax
    mov qword [sb_dirty], 1
.synced:
    call ext2_sync
    mov rdi, [mydev]
    call bcache_drop_dev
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
    mov r12, [rbx + I_REFS]
    lea rsi, [rbp + M_SAVED]
    mov rdi, rbx
    mov ecx, I_SIZEOF
    rep movsb
    mov [rbx + I_REFS], r12
    mov rdi, [gdt]
    call kfree
    mov rdi, [bgflags]
    test rdi, rdi
    jz .nobgf
    call kfree
.nobgf:
    xor ecx, ecx
.slot:
    cmp rcx, MAXM
    jae .slot_done
    cmp [mnts + rcx*8], rbp
    jne .sn
    mov qword [mnts + rcx*8], 0
.sn:
    inc rcx
    jmp .slot
.slot_done:
    mov qword [cur_ctx], 0
    mov rdi, [rbp + M_PARENT]   ; di nuovo nella tabella del disco di sotto
    test rdi, rdi
    jz .np
    call ctx_switch
    mov rdi, rbx
    call icache_put
.np:
    mov rdi, rbp
    call kfree
    xor eax, eax
    jmp .out
.busy:
    mov rax, -EBUSY
.out:
    pop r13
    pop r12
    pop rbp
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

; statfs_out: rdi = inode, rsi = buffer utente
statfs_out:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    mov rdi, sfs
    mov ecx, 15
    xor eax, eax
    rep stosq
    mov qword [sfs + 64], 255           ; f_namelen
    cmp qword [rbx + I_EINO], 0
    je .ram
    cmp qword [rbx + I_EMNT], 0
    je .ram
    call disk_lock
    mov rdi, [rbx + I_EMNT]
    call ctx_switch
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
    mov rax, [mydev]
    shl eax, 4
    add eax, 0xFE00
    mov [sfs + 56], rax                 ; f_fsid
    mov rax, [ro]
    mov [sfs + 80], rax                 ; f_flags: ST_RDONLY
    call disk_unlock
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
    mov rdi, r12
    mov rsi, sfs
    mov edx, 120
    call copy_to_user
    pop r12
    pop rbx
    ret

%include "ext4.inc"
