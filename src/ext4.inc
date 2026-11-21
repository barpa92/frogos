; =============================================================================
;  Frog OS - ext4.inc (incluso da ext2.asm): le estensioni di ext4
;
;  - extent: i_block contiene un albero (radice con 4 voci nell'inode, nodi
;    da un blocco) invece dei puntatori diretti e indiretti. Si legge a ogni
;    profondita'; scrivendo un extent si allunga se il blocco nuovo e'
;    contiguo, se no si aggiunge una voce: una foglia piena si divide, una
;    radice piena scende di un livello. Gli extent "non inizializzati"
;    (fallocate) si leggono come zeri e, alla prima scrittura, si azzerano sul
;    disco e diventano normali.
;  - 64bit: descrittori di gruppo da 64 byte (fino a 2^32 blocchi);
;  - flex_bg: bitmap e tabelle degli inode altrove: basta seguire i descrittori;
;  - gruppi non inizializzati (BLOCK_UNINIT / INODE_UNINIT, itable_unused):
;    la bitmap si ricostruisce la prima volta che serve;
;  - metadata_csum: crc32c di superblocco, descrittori, bitmap, inode, nodi
;    degli extent, blocchi delle cartelle e degli attributi estesi; gdt_csum
;    (crc16 dei descrittori) sui filesystem piu' vecchi. I checksum di bitmap
;    e descrittori si calcolano quando i descrittori vanno sul disco; quelli
;    dei blocchi nella cache quando il blocco viene scritto (BH_CS).
;  Il journal non si usa: un filesystem smontato bene ha il journal vuoto e
;  resta coerente. Le cartelle con l'indice htree perdono l'indice alla prima
;  modifica (come in ext2), e con i checksum i blocchi dell'indice diventano
;  blocchi normali con la loro coda.
; =============================================================================

section .bss
crc_tab:    resd 256            ; CRC32C (Castagnoli), riflesso
ep_blk:     resq 8              ; cammino nell'albero: blocco di ogni livello (0 = inode)
ep_pos:     resq 8              ; ... voce scelta (-1 = prima della prima)
ep_depth:   resq 1              ; profondita' dell'albero (0 = la radice e' una foglia)
bgoal:      resq 1              ; balloc: blocco da provare per primo (0 = nessuno)
astart:     resq 1              ; ALLOC: bit da cui partire nel primo gruppo

section .text

; ============================================================================
;  CRC
; ============================================================================
; crc_init: tabella del CRC32C (polinomio 0x82F63B78)
crc_init:
    cmp dword [crc_tab + 4], 0
    jne .out
    xor ecx, ecx
.l:
    mov eax, ecx
    mov edx, 8
.b:
    shr eax, 1
    jnc .n
    xor eax, 0x82F63B78
.n:
    dec edx
    jnz .b
    mov [crc_tab + rcx*4], eax
    inc ecx
    cmp ecx, 256
    jb .l
.out:
    ret

; crc32c: edi = crc di partenza, rsi = dati, rdx = byte -> eax. Senza
; inversioni, come ext4_chksum. Tocca solo rax, rcx, rdx, rsi.
crc32c:
    mov eax, edi
    test rdx, rdx
    jz .out
.l:
    movzx ecx, byte [rsi]
    xor cl, al
    shr eax, 8
    xor eax, [crc_tab + rcx*4]
    inc rsi
    dec rdx
    jnz .l
.out:
    ret

; crc16: edi = crc, rsi = dati, rdx = byte -> eax (CRC-16 riflesso 0xA001,
; quello di gdt_csum)
crc16:
    mov eax, edi
.l:
    test rdx, rdx
    jz .out
    movzx ecx, byte [rsi]
    xor eax, ecx
    mov ecx, 8
.b:
    shr eax, 1
    jnc .n
    xor eax, 0xA001
.n:
    dec ecx
    jnz .b
    inc rsi
    dec rdx
    jmp .l
.out:
    ret

; ============================================================================
;  Mount: funzioni e geometria
; ============================================================================
; ro_features: -> ZF = 0 se c'e' qualcosa che si sa solo leggere
ro_features:
    test dword [sb + SB_ROCOMPAT], ~ROCOMPAT_OK
    jnz .out
    test dword [sb + SB_INCOMPAT], INCOMPAT_RO
.out:
    ret

; ext4_geometry: dopo il superblocco (ngroups noto) -> rax = 0 / -EINVAL
ext4_geometry:
    call crc_init
    mov qword [gdsz], 32
    test dword [sb + SB_INCOMPAT], 0x80         ; 64bit
    jz .g
    cmp dword [sb + SB_BLOCKSHI], 0             ; oltre 2^32 blocchi: no
    jne .bad
    movzx eax, word [sb + SB_DESCSZ]
    cmp eax, 64
    jb .bad
    cmp eax, 1024
    ja .bad
    lea ecx, [rax - 1]
    test eax, ecx
    jnz .bad
    mov [gdsz], rax
.g:
    xor eax, eax
    test dword [sb + SB_INCOMPAT], 0x40         ; extent
    setnz al
    mov [fext], rax
    xor eax, eax
    test dword [sb + SB_ROCOMPAT], 0x400        ; metadata_csum
    setnz al
    mov [fcsum], rax
    xor eax, eax
    test dword [sb + SB_ROCOMPAT], 0x10         ; gdt_csum (vale solo senza il primo)
    setnz al
    cmp qword [fcsum], 0
    je .g2
    xor eax, eax
.g2:
    mov [fgdcs], rax
    mov rax, [bsize]
    mov [dend], rax
    cmp qword [fcsum], 0
    je .nocs
    cmp byte [sb + SB_CSUMTYPE], 1              ; 1 = crc32c, l'unico che esiste
    jne .bad
    sub qword [dend], 12
    mov eax, [sb + SB_CSUMSEED]
    test dword [sb + SB_INCOMPAT], 0x2000       ; csum_seed: seme scritto nel sb
    jnz .seed
    mov edi, -1
    lea rsi, [sb + SB_UUID]
    mov edx, 16
    call crc32c
.seed:
    mov eax, eax
    mov [cseed], rax
.nocs:
    xor eax, eax
    test dword [sb + SB_COMPAT], 0x10           ; resize_inode
    jz .r
    movzx eax, word [sb + SB_RGDT]
.r:
    mov [rgdt], rax
    xor eax, eax
    test dword [sb + SB_COMPAT], 0x200          ; sparse_super2
    setnz al
    mov [fsp2], rax
    mov eax, [sb + SB_BACKUP]
    mov [bk0], rax
    mov eax, [sb + SB_BACKUP + 4]
    mov [bk1], rax
    mov qword [fstype], s_ext4
    test dword [sb + SB_INCOMPAT], 0x40 | 0x80 | 0x200
    jnz .ok
    test dword [sb + SB_ROCOMPAT], ~3
    jnz .ok
    mov qword [fstype], s_ext3
    test dword [sb + SB_COMPAT], 4              ; has_journal
    jnz .ok
    mov qword [fstype], s_ext2
.ok:
    xor eax, eax
    ret
.bad:
    mov rax, -EINVAL
    ret

; ext4_bgflags: i segni "da ricalcolare" dei gruppi (solo con i checksum)
; -> rax = 0 / -ENOMEM
ext4_bgflags:
    mov qword [bgflags], 0
    mov rax, [fcsum]
    or rax, [fgdcs]
    jz .out
    mov rdi, [ngroups]
    call kmalloc
    test rax, rax
    jz .nomem
    mov [bgflags], rax
    mov rdi, rax
    mov rcx, [ngroups]
    xor eax, eax
    rep stosb
.out:
    ret
.nomem:
    mov rax, -ENOMEM
    ret

; ============================================================================
;  Gruppi
; ============================================================================
; gdp: rax = gruppo -> rax = il suo descrittore (non tocca altro)
gdp:
    imul rax, [gdsz]
    add rax, [gdt]
    ret

; gmark: eax = gruppo, dl = 1 bitmap dei blocchi, 2 degli inode, 4 descrittore
gmark:
    mov rcx, [bgflags]
    test rcx, rcx
    jz .out
    mov eax, eax
    or [rcx + rax], dl
.out:
    ret

; has_super: eax = gruppo -> eax = 1 se contiene una copia del superblocco
has_super:
    mov eax, eax
    test eax, eax
    jz .yes
    cmp qword [fsp2], 0
    je .ss
    cmp rax, [bk0]
    je .yes
    cmp rax, [bk1]
    je .yes
    jmp .no
.ss:
    test dword [sb + SB_ROCOMPAT], 1            ; senza sparse_super: tutti
    jz .yes
    cmp eax, 1
    je .yes
    test eax, 1
    jz .no
    mov ecx, 3                                  ; potenze di 3, 5 e 7
.p:
    mov edx, ecx
.pl:
    cmp rdx, rax
    je .yes
    ja .np
    imul rdx, rcx
    jmp .pl
.np:
    add ecx, 2
    cmp ecx, 7
    jbe .p
.no:
    xor eax, eax
    ret
.yes:
    mov eax, 1
    ret

; bprep (per balloc): rbx = descrittore, r14 = gruppo -> rax = bitmap dei
; blocchi. Un gruppo BLOCK_UNINIT non ha mai avuto la sua bitmap sul disco:
; contiene solo i metadati, che si segnano qui.
bprep:
    mov eax, [rbx + GD_BBITMAP]
    test word [rbx + GD_FLAGS], BG_BLOCK_UNINIT
    jz bget
    cmp qword [bgflags], 0      ; senza checksum dei gruppi il flag non vale
    je bget
    push r12
    push r13
    call bgetz
    cmp rax, -4095
    jae .out
    mov r12, rax
    mov eax, r14d               ; superblocco, descrittori e riserva all'inizio
    call has_super
    xor ecx, ecx
    test eax, eax
    jz .own
    mov rcx, [gdt_nblk]
    add rcx, [rgdt]
    inc rcx
.own:
    xor edx, edx
    call .run
    mov r13, r14                ; primo blocco del gruppo
    imul r13, [bpg]
    add r13, [first_data]
    mov eax, [rbx + GD_BBITMAP] ; bitmap e tabella, se stanno nel gruppo
    call .one
    mov eax, [rbx + GD_IBITMAP]
    call .one
    mov rax, [ipg]
    imul rax, [isize]
    add rax, [bsize]
    dec rax
    xor edx, edx
    div qword [bsize]
    mov rcx, rax                ; blocchi della tabella degli inode
    mov eax, [rbx + GD_ITABLE]
    sub rax, r13
    jb .pad
    cmp rax, [bpg]
    jae .pad
    mov rdx, rax
    add rax, rcx
    cmp rax, [bpg]
    jbe .t
    mov rcx, [bpg]
    sub rcx, rdx
.t:
    call .run
.pad:                           ; oltre la fine del gruppo: occupato
    mov eax, [sb + SB_BLOCKS]
    sub rax, [first_data]
    mov rcx, r14
    imul rcx, [bpg]
    sub rax, rcx
    cmp rax, [bpg]
    jbe .pd
    mov rax, [bpg]
.pd:
    mov rdx, rax
    mov rcx, [bsize]
    shl rcx, 3
    sub rcx, rdx
    call .run
    and word [rbx + GD_FLAGS], ~BG_BLOCK_UNINIT
    mov eax, r14d
    mov edx, 5
    call gmark
    mov qword [gdt_dirty], 1
    mov eax, [rbx + GD_BBITMAP]
    call bmark
    mov rax, r12
.out:
    pop r13
    pop r12
    ret
; .run: bit da rdx, rcx di seguito
.run:
    test rcx, rcx
    jz .rr
    bts qword [r12], rdx
    inc rdx
    dec rcx
    jmp .run
.rr:
    ret
; .one: eax = blocco: segnato se e' nel gruppo
.one:
    sub rax, r13
    jb .or
    cmp rax, [bpg]
    jae .or
    bts qword [r12], rax
.or:
    ret

; iprep (per ialloc): rbx = descrittore, r14 = gruppo -> rax = bitmap degli
; inode (INODE_UNINIT: tutti liberi)
iprep:
    mov eax, [rbx + GD_IBITMAP]
    test word [rbx + GD_FLAGS], BG_INODE_UNINIT
    jz bget
    cmp qword [bgflags], 0
    je bget
    push r12
    call bgetz
    cmp rax, -4095
    jae .out
    mov r12, rax
    mov rcx, [ipg]              ; oltre gli inode del gruppo: occupato
    mov rax, [bsize]
    shl rax, 3
.p:
    cmp rcx, rax
    jae .d
    bts qword [r12], rcx
    inc rcx
    jmp .p
.d:
    and word [rbx + GD_FLAGS], ~BG_INODE_UNINIT
    mov eax, r14d
    mov edx, 6
    call gmark
    mov qword [gdt_dirty], 1
    mov eax, [rbx + GD_IBITMAP]
    call bmark
    mov rax, r12
.out:
    pop r12
    ret

; bpost / ipost (dopo l'allocazione): rbx = descrittore, r14 = gruppo,
; rcx = bit preso
bpost:
    mov eax, r14d
    mov edx, 5
    jmp gmark
ipost:
    cmp qword [bgflags], 0
    je .out
    mov rax, [ipg]              ; la tabella e' usata almeno fin qui
    movzx edx, word [rbx + GD_IUNUSED]
    sub rax, rdx
    cmp rcx, rax
    jb .m
    mov rax, [ipg]
    sub rax, rcx
    dec rax
    mov [rbx + GD_IUNUSED], ax
.m:
    mov eax, r14d
    mov edx, 6
    jmp gmark
.out:
    ret

; ============================================================================
;  Checksum
; ============================================================================
; sb_csum: checksum del superblocco (prima di scriverlo)
sb_csum:
    cmp qword [fcsum], 0
    je .out
    mov edi, -1
    mov rsi, sb
    mov edx, SB_CSUM
    call crc32c
    mov [sb + SB_CSUM], eax
.out:
    ret

; gd_csums: prima di scrivere i descrittori, i checksum dei gruppi cambiati
; (bitmap e descrittore)
gd_csums:
    cmp qword [bgflags], 0
    je .ret
    push rbx
    push r12
    push r13
    xor r12d, r12d
.l:
    cmp r12, [ngroups]
    jae .done
    mov rax, [bgflags]
    movzx r13d, byte [rax + r12]
    test r13d, r13d
    jz .n
    mov byte [rax + r12], 0
    mov rax, r12
    call gdp
    mov rbx, rax
    cmp qword [fcsum], 0
    je .crc16
    test r13d, 1
    jz .ib
    mov eax, [rbx + GD_BBITMAP]
    call bget
    cmp rax, -4095
    jae .ib
    mov edi, [cseed]
    mov rsi, rax
    mov rdx, [bpg]
    shr rdx, 3
    call crc32c
    mov [rbx + GD_BBCSUM], ax
    cmp qword [gdsz], 64
    jb .ib
    shr eax, 16
    mov [rbx + GD_BBCSUM_HI], ax
.ib:
    test r13d, 2
    jz .gd
    mov eax, [rbx + GD_IBITMAP]
    call bget
    cmp rax, -4095
    jae .gd
    mov edi, [cseed]
    mov rsi, rax
    mov rdx, [ipg]
    shr rdx, 3
    call crc32c
    mov [rbx + GD_IBCSUM], ax
    cmp qword [gdsz], 64
    jb .gd
    shr eax, 16
    mov [rbx + GD_IBCSUM_HI], ax
.gd:                            ; crc32c(seme, gruppo, descrittore col campo a 0)
    mov word [rbx + GD_CSUM], 0
    push r12
    mov edi, [cseed]
    mov rsi, rsp
    mov edx, 4
    call crc32c
    add rsp, 8
    mov edi, eax
    mov rsi, rbx
    mov rdx, [gdsz]
    call crc32c
    mov [rbx + GD_CSUM], ax
    jmp .n
.crc16:                         ; crc16(uuid, gruppo, descrittore senza il campo)
    mov edi, 0xFFFF
    lea rsi, [sb + SB_UUID]
    mov edx, 16
    call crc16
    push r12
    mov edi, eax
    mov rsi, rsp
    mov edx, 4
    call crc16
    add rsp, 8
    mov edi, eax
    mov rsi, rbx
    mov edx, GD_CSUM
    call crc16
    cmp qword [gdsz], 32
    jbe .c16
    mov edi, eax
    lea rsi, [rbx + 32]
    mov rdx, [gdsz]
    sub rdx, 32
    call crc16
.c16:
    mov [rbx + GD_CSUM], ax
.n:
    inc r12
    jmp .l
.done:
    pop r13
    pop r12
    pop rbx
.ret:
    ret

; ino_seed: -> eax = seme dei checksum dell'inode corrente (numero, generazione)
ino_seed:
    sub rsp, 8
    mov eax, [cur_ino]
    mov [rsp], eax
    mov eax, [ino + IN_GEN]
    mov [rsp + 4], eax
    mov edi, [cseed]
    mov rsi, rsp
    mov edx, 8
    call crc32c
    add rsp, 8
    ret

; ino_csum: checksum di "ino" (prima di scriverlo). Non tocca rbx, r12-r15.
ino_csum:
    cmp qword [fcsum], 0
    je .out
    mov word [ino + IN_CSUMLO], 0
    xor r8d, r8d
    cmp qword [isize], 128 + 4
    jb .c
    cmp word [ino + IN_EXTRA], 4    ; c'e' posto per i 16 bit alti?
    jb .c
    mov word [ino + IN_CSUMHI], 0
    mov r8d, 1
.c:
    call ino_seed
    mov edi, eax
    mov rsi, ino
    mov rdx, [isize]
    call crc32c
    mov [ino + IN_CSUMLO], ax
    test r8d, r8d
    jz .out
    shr eax, 16
    mov [ino + IN_CSUMHI], ax
.out:
    ret

; bmark_ext / bmark_dir: eax = blocco nella cache (nodo di extent / blocco
; di cartella dell'inode corrente) -> da scrivere, col checksum calcolato
; al momento della scrittura
bmark_ext:
    mov edx, 1
    jmp bmark_cs
bmark_dir:
    mov edx, 2
bmark_cs:
    cmp qword [fcsum], 0
    je bmark
    push rax
    push rdx
    call ino_seed
    mov r8d, eax
    pop rdx
    shl rdx, 32
    or r8, rdx
    mov eax, [rsp]
    call bh_key
    call bh_find
    test rax, rax
    jz .n
    mov [rax + BH_CS], r8
.n:
    pop rax
    jmp bmark

; bh_csum (per bh_writeback): rbx = intestazione con BH_CS. Non tocca rdi, rsi.
bh_csum:
    push rdi
    push rsi
    push r12
    push r13
    mov r12, [rbx + BH_DATA]
    mov r13, [rbx + BH_SECT]
    shl r13, 9                  ; byte del blocco
    mov rax, [rbx + BH_CS]
    mov rcx, rax
    shr rcx, 32
    cmp ecx, 1
    jne .dir
    cmp word [r12], EH_MAGIC    ; nodo: coda dopo eh_max voci
    jne .out
    movzx edx, word [r12 + 4]
    imul edx, edx, 12
    add edx, 12
    lea rcx, [rdx + 4]
    cmp rcx, r13
    ja .out
    push rdx
    mov edi, eax
    mov rsi, r12
    call crc32c
    pop rdx
    mov [r12 + rdx], eax
    jmp .out
.dir:
    cmp ecx, 2
    jne .out
    lea rsi, [r12 + r13 - 12]   ; la coda c'e'?
    cmp dword [rsi], 0
    jne .out
    cmp dword [rsi + 4], 0xDE00000C
    jne .out
    mov edi, eax
    mov rsi, r12
    lea rdx, [r13 - 12]
    call crc32c
    mov [r12 + r13 - 4], eax
.out:
    pop r13
    pop r12
    pop rsi
    pop rdi
    ret

; dir_put_tail: rdi = blocco di cartella nuovo -> la coda col checksum
; (solo con metadata_csum). Tocca solo rcx.
dir_put_tail:
    cmp qword [fcsum], 0
    je .out
    mov rcx, [bsize]
    mov dword [rdi + rcx - 12], 0
    mov dword [rdi + rcx - 8], 0xDE00000C
    mov dword [rdi + rcx - 4], 0
.out:
    ret

; xattr_csum: eax = blocco degli attributi estesi, in [dbuf] -> checksum
xattr_csum:
    cmp qword [fcsum], 0
    je .out
    mov rsi, [dbuf]
    mov dword [rsi + 0x10], 0
    mov eax, eax
    push rax
    mov edi, [cseed]
    mov rsi, rsp
    mov edx, 8
    call crc32c
    add rsp, 8
    mov edi, eax
    mov rsi, [dbuf]
    mov rdx, [bsize]
    call crc32c
    mov rsi, [dbuf]
    mov [rsi + 0x10], eax
.out:
    ret

; dir_unindex: "ino" e' una cartella che sta per cambiare. Con l'indice
; htree e i checksum, i blocchi dell'indice (la radice: "." e ".." fino in
; fondo; i nodi: una voce vuota grande come il blocco) diventano blocchi
; normali con la coda; poi l'indice sparisce.
dir_unindex:
    test dword [ino + IN_FLAGS], INDEX_FL
    jz .ret
    cmp qword [fcsum], 0
    je .ret                     ; senza checksum basta togliere il flag
    push rbx
    push r12
    xor ebx, ebx
.blk:
    mov eax, [ino + IN_SIZE]
    xor edx, edx
    div qword [bsize]
    cmp rbx, rax
    jae .done
    mov eax, ebx
    xor edx, edx
    call bmap
    test rdx, rdx
    jnz .done
    test eax, eax
    jz .next
    mov r12d, eax
    call bget
    cmp rax, -4095
    jae .done
    mov rdi, rax
    mov rcx, [bsize]
    test rbx, rbx
    jnz .node
    cmp word [rdi + 4], 12      ; radice: "." e poi ".."
    jne .next
    lea rax, [rcx - 12]
    cmp [rdi + 16], ax
    jne .next
    sub ax, 12
    mov [rdi + 16], ax
    jmp .tail
.node:
    cmp dword [rdi], 0
    jne .next
    cmp [rdi + 4], cx
    jne .next
    lea rax, [rcx - 12]
    mov [rdi + 4], ax
.tail:
    call dir_put_tail
    mov eax, r12d
    call bmark_dir
.next:
    inc rbx
    jmp .blk
.done:
    and dword [ino + IN_FLAGS], ~INDEX_FL
    call iwrite
    pop r12
    pop rbx
.ret:
    ret

; ============================================================================
;  Inode
; ============================================================================
; ino_size: -> rax = dimensione di "ino" (64 bit per i file normali)
ino_size:
    mov eax, [ino + IN_SIZE]
    movzx ecx, word [ino + IN_MODE]
    and ecx, S_IFMT
    cmp ecx, S_IFREG
    jne .out
    mov ecx, [ino + IN_SIZEHI]
    shl rcx, 32
    or rax, rcx
.out:
    ret

; ino_new_ext4: inode nuovo in "ino" (cur_ino gia' giusto): generazione e,
; su ext4 con inode grandi, i campi estesi
ino_new_ext4:
    mov rax, [ticks]
    imul eax, eax, 0x9E3779B1
    xor eax, [cur_ino]
    mov [ino + IN_GEN], eax
    cmp qword [fext], 0
    je .out
    cmp qword [isize], 160
    jb .out
    mov word [ino + IN_EXTRA], 32
    mov eax, [ino + IN_CTIME]
    mov [ino + IN_CRTIME], eax
.out:
    ret

; ext_init_root: su ext4 il file nuovo in "ino" usa gli extent (albero vuoto)
ext_init_root:
    cmp qword [fext], 0
    je .out
    or dword [ino + IN_FLAGS], EXTENTS_FL
    mov word [ino + IN_BLOCK], EH_MAGIC
    mov word [ino + IN_BLOCK + 2], 0    ; voci
    mov word [ino + IN_BLOCK + 4], 4    ; massimo nell'inode
    mov word [ino + IN_BLOCK + 6], 0    ; profondita'
    mov dword [ino + IN_BLOCK + 8], 0
.out:
    ret

; ============================================================================
;  Albero degli extent
; ============================================================================
; Nodo: intestazione da 12 byte (magic, voci, massimo, profondita'), poi voci
; da 12 byte. Indice: blocco logico, figlio (32 + 16 bit). Foglia: blocco
; logico, lunghezza (oltre 32768: non inizializzato), inizio (16 + 32 bit).

; ext_node: rax = livello del cammino -> rax = suo nodo (o -EIO)
ext_node:
    test rax, rax
    jnz .b
    mov rax, ino + IN_BLOCK
    ret
.b:
    mov eax, [ep_blk + rax*8]
    jmp bget

; ext_dirty: rax = livello -> nodo da scrivere (la radice la scrive iwrite)
ext_dirty:
    test rax, rax
    jz .out
    mov eax, [ep_blk + rax*8]
    jmp bmark_ext
.out:
    ret

; ext_walk: eax = blocco logico -> cammino dalla radice alla foglia in
; ep_blk/ep_pos/ep_depth; rax = 0 / -EIO
ext_walk:
    push rbx
    push r12
    push r13
    mov r12d, eax
    mov qword [ep_blk], 0
    xor r13d, r13d
    lea rbx, [ino + IN_BLOCK]
    movzx eax, word [rbx + 6]
    cmp eax, 5
    ja .eio
    mov [ep_depth], rax
.lev:
    cmp word [rbx], EH_MAGIC
    jne .eio
    movzx ecx, word [rbx + 2]
    movzx eax, word [rbx + 4]
    cmp ecx, eax
    ja .eio
    movzx eax, word [rbx + 6]
    mov rdx, [ep_depth]
    sub rdx, r13
    cmp rax, rdx
    jne .eio
    mov rdx, -1                 ; l'ultima voce con chiave <= blocco
    xor eax, eax
.s:
    cmp eax, ecx
    jae .sd
    lea r8, [rax + rax*2]
    cmp [rbx + 12 + r8*4], r12d
    ja .sd
    mov edx, eax
    inc eax
    jmp .s
.sd:
    mov [ep_pos + r13*8], rdx
    cmp r13, [ep_depth]
    je .ok
    test ecx, ecx               ; indice vuoto
    jz .eio
    test rdx, rdx
    jns .d
    xor edx, edx                ; prima di tutte: la prima
    mov [ep_pos + r13*8], rdx
.d:
    lea r8, [rdx + rdx*2]
    lea r8, [rbx + 12 + r8*4]
    cmp word [r8 + 8], 0        ; figlio oltre i 32 bit
    jne .eio
    mov eax, [r8 + 4]
    test eax, eax
    jz .eio
    inc r13
    mov [ep_blk + r13*8], rax
    call bget
    cmp rax, -4095
    jae .out
    mov rbx, rax
    jmp .lev
.ok:
    xor eax, eax
    jmp .out
.eio:
    mov rax, -EIO
.out:
    pop r13
    pop r12
    pop rbx
    ret

; ext_bmap: come bmap (eax = blocco logico, edx = allocare?) per un inode
; con gli extent. In piu' -> rcx = blocchi contigui sul disco da qui.
ext_bmap:
    push rbx
    push r12
    push r13
    push r14
    mov r12d, eax
    mov r13d, edx
.again:
    mov qword [bmap_new], 0
    mov eax, r12d
    call ext_walk
    test rax, rax
    jnz .err
    mov rax, [ep_depth]
    call ext_node
    cmp rax, -4095
    jae .err
    mov rbx, rax                ; foglia
    mov rdx, [ep_depth]
    mov r14, [ep_pos + rdx*8]
    test r14, r14
    js .hole
    lea rax, [r14 + r14*2]
    lea r8, [rbx + 12 + rax*4]
    mov eax, r12d
    sub eax, [r8]               ; distanza dall'inizio dell'extent
    movzx ecx, word [r8 + 4]
    mov r9d, ecx
    cmp ecx, 32768
    jbe .len
    sub ecx, 32768
.len:
    cmp eax, ecx
    jae .hole
    sub ecx, eax                ; da qui alla fine dell'extent
    cmp word [r8 + 6], 0        ; oltre i 32 bit
    jne .eio
    cmp r9d, 32768
    ja .uninit
    add eax, [r8 + 8]
    xor edx, edx
    jmp .out
.uninit:                        ; preallocato: zeri finche' non si scrive
    test r13d, r13d
    jz .hole
    mov rdi, r8
    call ext_zero_uninit
    test rax, rax
    jnz .err
    mov rax, [ep_depth]
    call ext_dirty
    jmp .again
.hole:
    mov ecx, 1
    xor eax, eax
    xor edx, edx
    test r13d, r13d
    jz .out
    test r14, r14               ; obiettivo: subito dopo l'extent precedente
    js .nog
    lea rax, [r14 + r14*2]
    lea r8, [rbx + 12 + rax*4]
    mov eax, r12d
    sub eax, [r8]
    add eax, [r8 + 8]
    mov [bgoal], rax
.nog:
    xor edi, edi
    call balloc
    test eax, eax
    jz .nospc
    mov r14d, eax
    mov ecx, [bspb]
    add [ino + IN_BLOCKS], ecx
    mov esi, r12d
    mov edi, r14d
    call ext_insert
    test rax, rax
    jnz .undo
    mov qword [bmap_new], 1
    mov eax, r14d
    mov ecx, 1
    xor edx, edx
    jmp .out
.undo:
    push rax
    mov eax, r14d
    xor edx, edx
    call bfree
    pop rdx
    xor eax, eax
    mov ecx, 1
    jmp .out
.nospc:
    mov rdx, -ENOSPC
    xor eax, eax
    mov ecx, 1
    jmp .out
.eio:
    mov rax, -EIO
.err:
    mov rdx, rax
    xor eax, eax
    mov ecx, 1
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ext_zero_uninit: rdi = extent non inizializzato (nel suo nodo) -> i suoi
; blocchi a zero sul disco, poi l'extent diventa normale. rax = 0 / -EIO
ext_zero_uninit:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    movzx r12d, word [rbx + 4]
    sub r12d, 32768             ; blocchi
    mov r13d, [rbx + 8]         ; primo
    mov rdi, [sbuf]
    mov ecx, RUNMAX
    xor eax, eax
    rep stosb
.l:
    test r12d, r12d
    jz .done
    mov rcx, r12
    cmp rcx, [runblk]
    jbe .n
    mov rcx, [runblk]
.n:
    push rcx
    mov rdi, r13
    imul rdi, [bspb]
    mov rsi, rcx
    imul rsi, [bspb]
    mov rdx, [sbuf]
    call blk_write
    pop rcx
    test rax, rax
    jnz .out
.f:                             ; in cache non deve restare niente di vecchio
    push rcx
    mov eax, r13d
    call bforget
    pop rcx
    inc r13d
    dec r12d
    dec rcx
    jnz .f
    jmp .l
.done:
    sub word [rbx + 4], 32768
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; ent_open: rbx = nodo, rax = posizione -> le voci da li' in poi si spostano
; di una (il numero di voci non cambia)
ent_open:
    movzx ecx, word [rbx + 2]
.l:
    cmp rcx, rax
    jbe .out
    dec rcx
    lea rdx, [rcx + rcx*2]
    lea rdx, [rbx + 12 + rdx*4]
    mov r9, [rdx]
    mov r10d, [rdx + 8]
    mov [rdx + 12], r9
    mov [rdx + 20], r10d
    jmp .l
.out:
    ret

; ext_insert: esi = blocco logico (non mappato), edi = blocco fisico nuovo
; -> rax = 0 / -errno
ext_insert:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12d, esi
    mov r13d, edi
.retry:
    mov eax, r12d
    call ext_walk
    test rax, rax
    jnz .out
    mov rax, [ep_depth]
    call ext_node
    cmp rax, -4095
    jae .out
    mov rbx, rax                ; foglia
    mov rdx, [ep_depth]
    mov r14, [ep_pos + rdx*8]   ; extent prima del blocco (-1: nessuno)
    movzx r15d, word [rbx + 2]
    test r14, r14
    js .next
    lea rax, [r14 + r14*2]      ; in coda all'extent precedente?
    lea r8, [rbx + 12 + rax*4]
    movzx ecx, word [r8 + 4]
    cmp ecx, 32768
    jae .next
    cmp word [r8 + 6], 0
    jne .next
    mov eax, [r8]
    add eax, ecx
    cmp eax, r12d
    jne .next
    mov eax, [r8 + 8]
    add eax, ecx
    cmp eax, r13d
    jne .next
    inc word [r8 + 4]
    jmp .dirty
.next:                          ; in testa al seguente?
    lea rax, [r14 + 1]
    cmp rax, r15
    jae .ins
    test rax, rax               ; (il primo di una foglia sotto la radice no:
    jnz .nx                     ; cambierebbe la chiave nel padre)
    cmp qword [ep_depth], 0
    jne .ins
.nx:
    lea rax, [rax + rax*2]
    lea r8, [rbx + 12 + rax*4]
    movzx ecx, word [r8 + 4]
    cmp ecx, 32768
    jae .ins
    cmp word [r8 + 6], 0
    jne .ins
    lea eax, [r12 + 1]
    cmp [r8], eax
    jne .ins
    lea eax, [r13 + 1]
    cmp [r8 + 8], eax
    jne .ins
    inc word [r8 + 4]
    dec dword [r8]
    dec dword [r8 + 8]
    jmp .dirty
.ins:                           ; un extent nuovo da un blocco
    movzx eax, word [rbx + 4]
    cmp r15, rax
    jae .full
    lea rax, [r14 + 1]
    call ent_open
    lea rax, [r14 + 1]
    lea rax, [rax + rax*2]
    lea rdi, [rbx + 12 + rax*4]
    mov [rdi], r12d
    mov dword [rdi + 4], 1      ; lunghezza 1, inizio alto 0
    mov [rdi + 8], r13d
    inc word [rbx + 2]
    mov rax, [ep_depth]
    call ext_dirty
    test r14, r14
    jns .ok
    call ext_fixkeys            ; e' diventato il primo della foglia
    jmp .ok
.dirty:
    mov rax, [ep_depth]
    call ext_dirty
.ok:
    xor eax, eax
    jmp .out
.full:                          ; foglia piena: il livello piu' basso con posto
    mov r15, [ep_depth]
.up:
    test r15, r15
    jz .grow
    dec r15
    mov rax, r15
    call ext_node
    cmp rax, -4095
    jae .out
    mov cx, [rax + 2]
    cmp cx, [rax + 4]
    jae .up
    lea rax, [r15 + 1]          ; ...ospita la meta' del figlio
    mov esi, r12d
    call ext_split
    test rax, rax
    jnz .out
    jmp .retry
.grow:                          ; tutti pieni fino alla radice
    call ext_grow
    test rax, rax
    jnz .out
    jmp .retry
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ext_fixkeys (per ext_insert): r12d = nuovo primo blocco della foglia -> le
; chiavi dei padri non devono superarlo
ext_fixkeys:
    push rbx
    push r14
    mov r14, [ep_depth]
.l:
    test r14, r14
    jz .out
    dec r14
    mov rax, r14
    call ext_node
    cmp rax, -4095
    jae .out
    mov rbx, rax
    mov rax, [ep_pos + r14*8]
    lea rax, [rax + rax*2]
    lea rax, [rbx + 12 + rax*4]
    cmp [rax], r12d
    jbe .out
    mov [rax], r12d
    mov rax, r14
    call ext_dirty
    jmp .l
.out:
    pop r14
    pop rbx
    ret

; ext_split: rax = livello di un nodo pieno (sotto un padre con posto),
; esi = blocco logico da inserire -> meta' delle voci (nessuna se si aggiunge
; in coda alla foglia) in un nodo nuovo accanto. rax = 0 / -errno
ext_split:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov r12, rax
    mov r13d, esi
    mov eax, [ep_blk + r12*8]
    inc eax
    mov [bgoal], rax
    xor edi, edi
    call balloc
    test eax, eax
    jz .nospc
    mov r14d, eax
    mov ecx, [bspb]
    add [ino + IN_BLOCKS], ecx
    mov eax, r14d
    call bgetz
    cmp rax, -4095
    jae .bad
    mov rbp, rax                ; nodo nuovo
    mov eax, [ep_blk + r12*8]
    call bget
    cmp rax, -4095
    jae .bad
    mov rbx, rax                ; nodo pieno
    movzx ecx, word [rbx + 2]
    mov eax, ecx
    shr eax, 1
    cmp r12, [ep_depth]
    jne .half
    mov rdx, [ep_pos + r12*8]
    inc rdx
    cmp rdx, rcx
    jne .half
    xor eax, eax
.half:
    sub ecx, eax                ; ecx = voci che restano, eax = che passano
    mov [rbx + 2], cx
    mov word [rbp], EH_MAGIC
    mov [rbp + 2], ax
    push rax
    push rcx
    mov rax, [bsize]
    sub rax, 12
    xor edx, edx
    mov ecx, 12
    div rcx
    mov [rbp + 4], ax
    pop rcx
    pop rax
    mov dx, [rbx + 6]
    mov [rbp + 6], dx
    mov dword [rbp + 8], 0
    lea rsi, [rcx + rcx*2]
    lea rsi, [rbx + 12 + rsi*4]
    lea rdi, [rbp + 12]
    lea rcx, [rax + rax*2]
    shl rcx, 2
    rep movsb
    mov r8d, r13d               ; chiave del nodo nuovo
    test eax, eax
    jz .key
    mov r8d, [rbp + 12]
.key:
    push r8
    mov eax, [ep_blk + r12*8]
    call bmark_ext
    mov eax, r14d
    call bmark_ext
    lea rax, [r12 - 1]          ; nel padre, subito dopo il nodo diviso
    call ext_node
    pop r8
    cmp rax, -4095
    jae .out
    mov rbx, rax
    mov rax, [ep_pos + r12*8 - 8]
    inc rax
    push rax
    push r8
    call ent_open
    pop r8
    pop rax
    lea rax, [rax + rax*2]
    lea rdi, [rbx + 12 + rax*4]
    mov [rdi], r8d
    mov [rdi + 4], r14d
    mov dword [rdi + 8], 0
    inc word [rbx + 2]
    lea rax, [r12 - 1]
    call ext_dirty
    xor eax, eax
    jmp .out
.bad:
    mov eax, r14d
    xor edx, edx
    call bfree
    mov rax, -EIO
    jmp .out
.nospc:
    mov rax, -ENOSPC
.out:
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ext_grow: la radice (piena) passa in un blocco nuovo e diventa un indice
; con una voce sola: l'albero cresce di un livello. rax = 0 / -errno
ext_grow:
    push rbx
    push r12
    xor edi, edi
    call balloc
    test eax, eax
    jz .nospc
    mov r12d, eax
    mov ecx, [bspb]
    add [ino + IN_BLOCKS], ecx
    mov eax, r12d
    call bgetz
    cmp rax, -4095
    jae .bad
    mov rbx, rax
    mov rdi, rax
    lea rsi, [ino + IN_BLOCK]
    mov ecx, 60
    rep movsb
    mov rax, [bsize]
    sub rax, 12
    xor edx, edx
    mov ecx, 12
    div rcx
    mov [rbx + 4], ax
    mov eax, r12d
    call bmark_ext
    mov eax, [ino + IN_BLOCK + 12]  ; chiave: la prima del figlio
    cmp word [ino + IN_BLOCK + 2], 0
    jne .k
    xor eax, eax
.k:
    mov word [ino + IN_BLOCK + 2], 1
    inc word [ino + IN_BLOCK + 6]
    mov [ino + IN_BLOCK + 12], eax
    mov [ino + IN_BLOCK + 16], r12d
    mov dword [ino + IN_BLOCK + 20], 0
    lea rdi, [ino + IN_BLOCK + 24]
    mov ecx, 36
    xor eax, eax
    rep stosb
    xor eax, eax
    jmp .out
.bad:
    mov eax, r12d
    xor edx, edx
    call bfree
    mov rax, -EIO
    jmp .out
.nospc:
    mov rax, -ENOSPC
.out:
    pop r12
    pop rbx
    ret

; ext_free_from (free_from per gli extent): rdi = primo blocco logico da
; liberare (inode in "ino")
ext_free_from:
    push rbx
    lea rbx, [ino + IN_BLOCK]
    mov esi, edi
    mov rdi, rbx
    call ext_trunc_node
    cmp word [rbx + 2], 0
    jne .out
    mov word [rbx + 6], 0       ; albero vuoto: la radice torna foglia
.out:
    pop rbx
    ret

; ext_trunc_node: rdi = nodo (la radice o una copia privata), esi = primo
; blocco logico da liberare -> via gli extent da li' in poi (dall'ultimo
; indietro) e i figli rimasti vuoti
ext_trunc_node:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12d, esi
    cmp word [rbx], EH_MAGIC
    jne .out
    cmp word [rbx + 6], 0
    jne .index
.leaf:
    movzx r13d, word [rbx + 2]
    test r13d, r13d
    jz .out
    lea eax, [r13 - 1]
    lea rax, [rax + rax*2]
    lea r14, [rbx + 12 + rax*4]
    movzx ebp, word [r14 + 4]
    xor r15d, r15d              ; 32768 se non inizializzato
    cmp ebp, 32768
    jbe .l1
    sub ebp, 32768
    mov r15d, 32768
.l1:
    mov eax, [r14]
    cmp eax, r12d
    jae .whole
    add eax, ebp
    cmp eax, r12d
    jbe .out                    ; finisce prima: fatto
    mov ecx, r12d               ; tagliato a meta'
    sub ecx, [r14]              ; blocchi che restano
    mov eax, [r14 + 8]
    add eax, ecx
    sub ebp, ecx
    lea edx, [rcx + r15]
    mov [r14 + 4], dx
    mov edi, eax
    mov esi, ebp
    call ext_free_run
    jmp .out
.whole:
    mov edi, [r14 + 8]
    mov esi, ebp
    call ext_free_run
    dec word [rbx + 2]
    jmp .leaf
.index:
    movzx r13d, word [rbx + 2]
    test r13d, r13d
    jz .out
    lea eax, [r13 - 1]
    lea rax, [rax + rax*2]
    lea r14, [rbx + 12 + rax*4]
    mov rdi, [bsize]
    call kmalloc
    test rax, rax
    jz .out
    mov r15, rax                ; copia privata: la ricorsione usa la cache
    mov eax, [r14 + 4]
    call bget
    cmp rax, -4095
    jae .free
    mov rsi, rax
    mov rdi, r15
    mov rcx, [bsize]
    rep movsb
    mov rdi, r15
    mov esi, r12d
    call ext_trunc_node
    cmp word [r15 + 2], 0
    jne .keep
    mov eax, [r14 + 4]          ; figlio vuoto: via anche lui
    xor edx, edx
    call bfree
    mov rdi, r15
    call kfree
    mov eax, [r14]
    dec word [rbx + 2]
    cmp eax, r12d
    jae .index                  ; anche i precedenti possono stare oltre
    jmp .out
.keep:
    mov eax, [r14 + 4]
    call bget
    cmp rax, -4095
    jae .free
    mov rdi, rax
    mov rsi, r15
    mov rcx, [bsize]
    rep movsb
    mov eax, [r14 + 4]
    call bmark_ext
.free:
    mov rdi, r15
    call kfree
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ext_free_run: edi = primo blocco, esi = quanti -> liberati
ext_free_run:
    push rbx
    push r12
    mov ebx, edi
    mov r12d, esi
.l:
    test r12d, r12d
    jz .out
    mov eax, ebx
    xor edx, edx
    call bfree
    inc ebx
    dec r12d
    jmp .l
.out:
    pop r12
    pop rbx
    ret
