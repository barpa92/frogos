; =============================================================================
;  Frog OS - pcache.asm: le pagine dei file ext2 mappati, condivise
;
;  Un file mappato con mmap(MAP_PRIVATE) non si copia piu' per intero in ogni
;  processo: ogni sua pagina si legge una volta sola in un frame della cache,
;  e tutte le mappature puntano a quel frame in sola lettura (copy-on-write se
;  la zona e' scrivibile: apply_prot vede il frame condiviso). La cache tiene
;  un riferimento a ogni frame (pmm_refs); quando la memoria scarseggia lascia
;  andare i frame che nessun processo mappa piu' (pc_shrink).
;  Le pagine di un file si scartano quando il file cambia (scrittura,
;  troncamento) o il suo inode sparisce (pc_purge).
;
;  Tabella: indirizzamento aperto a scansione lineare, voci (inode, pagina,
;  frame). Inode 0 = libera, 1 = cancellata.
;
;  Le pagine arrivano solo quando servono (come Linux): mmap crea PTE "pigre"
;  di file (assenti, PTE_LAZY + PTE_FILE, con lo slot del file e il numero
;  della pagina); il primo accesso (pc_fault, dal page fault) prende la pagina
;  dalla cache o la legge (a blocchi di 256 KiB) e mappa anche le vicine gia'
;  in cache (16, allineate). Uno slot tiene vivo l'inode (I_REFS) finche' ci
;  sono PTE pigre che lo nominano; quelli rimasti a zero si rilasciano in
;  fs_gc (da mmap e munmap, mai dentro un page fault).
; =============================================================================
bits 64
%include "vfs.inc"

PAGE_SIZE   equ 4096
PTE_U       equ 4
PTE_W       equ 2
PTE_LAZY    equ 1 << 10
PC_BATCH    equ 1024                ; pagine lette in una volta (4 MiB)
PC_E        equ 24                  ; voce: inode, pagina, frame
PC_TOMB     equ 1
PC_MIN      equ 1 << 14             ; voci della tabella: almeno...
PC_MAX      equ 1 << 21             ; ...e al massimo
PTE_P       equ 1
PTE_COW     equ 1 << 9
PTE_SHARED  equ 1 << 11
PTE_FILE_B  equ 52                  ; PTE assente: pagina di un file (vedi sopra)
FS_MAX      equ 4096                ; slot dei file mappati (12 bit nella PTE)
PG_MAX      equ 1 << 24             ; pagine di un file nella PTE (64 GiB)
F_CS        equ 144                 ; cornice del page fault (idt.asm)

extern kmalloc, kfree, pmm_alloc, pmm_free, pmm_share, pmm_refs
extern pmm_total_frames, pmm_free_frames, vmm_map, ext2_kpread, yield_disk
extern vmm_pte, nx_mask, cur_task, disk_owner, disk_lock, disk_unlock, inode_put
global pc_mmap, pc_purge, pc_shrink, pc_live, pc_hits, pc_misses
extern inode_new, pmm_alloc_zero, shm_pages
global pc_anon
global pc_fault, fs_ref, fs_put, fs_gc, pc_faults

section .bss
pc_table:   resq 1
pc_mask:    resq 1                  ; voci - 1 (potenza di 2)
pc_live:    resq 1                  ; pagine in cache
pc_slots:   resq 1                  ; voci usate: vive + cancellate
pc_stage:   resq 1                  ; PC_BATCH pagine lette dal disco
pc_hits:    resq 1
pc_misses:  resq 1
pc_faults:  resq 1                  ; pagine di file arrivate al primo accesso
fs_inode:   resq FS_MAX             ; slot: inode (0 = libero)
fs_count:   resq FS_MAX             ; slot: PTE pigre che lo nominano
fs_dead:    resq 1                  ; qualche slot e' sceso a zero

section .text

; pc_init: tabella (meta' dei frame, in potenza di 2) e buffer di lettura
; -> rax = 0 o -ENOMEM
pc_init:
    push rbx
    mov edi, PC_BATCH * PAGE_SIZE
    call kmalloc
    test rax, rax
    jz .nomem
    mov [pc_stage], rax
    mov rax, [pmm_total_frames]
    shr rax, 1
    mov ebx, PC_MIN
.p2:
    cmp rbx, rax
    jae .size
    cmp rbx, PC_MAX
    jae .size
    shl rbx, 1
    jmp .p2
.size:
    lea rdi, [rbx + rbx*2]
    shl rdi, 3
    call kmalloc
    test rax, rax
    jz .nostage
    mov rdi, rax
    lea rcx, [rbx + rbx*2]
    push rax
    xor eax, eax
    rep stosq
    pop rax
    mov [pc_table], rax
    dec rbx
    mov [pc_mask], rbx
    xor eax, eax
    pop rbx
    ret
.nostage:
    mov rdi, [pc_stage]
    call kfree
    mov qword [pc_stage], 0
.nomem:
    mov rax, -ENOMEM
    pop rbx
    ret

; pc_find: rdi = inode, rsi = pagina -> rax = voce (0 se manca),
; rdx = primo posto libero incontrato (per l'inserimento). Usa rcx, r8-r10.
pc_find:
    mov rax, rsi
    mov rdx, 0x9E3779B97F4A7C15
    imul rax, rdx
    xor rax, rdi
    mov rdx, rax
    shr rdx, 29
    xor rax, rdx
    and rax, [pc_mask]
    xor r9d, r9d
    mov r10, [pc_table]
.l:
    lea r8, [rax + rax*2]
    lea r8, [r10 + r8*8]
    mov rcx, [r8]
    test rcx, rcx
    jz .empty
    cmp rcx, PC_TOMB
    je .tomb
    cmp rcx, rdi
    jne .n
    cmp [r8 + 8], rsi
    jne .n
    mov rax, r8
    mov rdx, r9
    ret
.tomb:
    test r9, r9
    jnz .n
    mov r9, r8
.n:
    inc rax
    and rax, [pc_mask]
    jmp .l
.empty:
    test r9, r9
    jnz .e
    mov r9, r8
.e:
    xor eax, eax
    mov rdx, r9
    ret

; pc_insert: rdi = inode, rsi = pagina, rdx = frame
; -> rax = 0 inserita, 1 c'era gia', -ENOMEM tabella piena
pc_insert:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rax, [pc_slots]             ; oltre 3/4 si ricostruisce (via le cancellate)
    shl rax, 2
    mov rcx, [pc_mask]
    inc rcx
    lea rcx, [rcx + rcx*2]
    cmp rax, rcx
    jb .room
    call pc_shrink
    call pc_rebuild
    mov rax, [pc_slots]
    shl rax, 2
    mov rcx, [pc_mask]
    inc rcx
    lea rcx, [rcx + rcx*2]
    cmp rax, rcx
    jae .full
.room:
    mov rdi, rbx
    mov rsi, r12
    call pc_find
    test rax, rax
    jnz .dup
    cmp qword [rdx], 0
    jne .reuse                      ; posto cancellato: le voci usate non crescono
    inc qword [pc_slots]
.reuse:
    mov [rdx], rbx
    mov [rdx + 8], r12
    mov [rdx + 16], r13
    inc qword [pc_live]
    or dword [rbx + I_EFLAGS], EF_PCACHE
    xor eax, eax
    jmp .out
.dup:
    mov eax, 1
    jmp .out
.full:
    mov rax, -ENOMEM
.out:
    pop r13
    pop r12
    pop rbx
    ret

; pc_rebuild: tabella nuova con le sole voci vive (senza memoria: niente)
pc_rebuild:
    push rbx
    push r12
    push r13
    mov rbx, [pc_mask]
    inc rbx
    lea rdi, [rbx + rbx*2]
    shl rdi, 3
    call kmalloc
    test rax, rax
    jz .out
    mov rdi, rax
    lea rcx, [rbx + rbx*2]
    push rax
    xor eax, eax
    rep stosq
    pop rax
    mov r12, [pc_table]             ; la vecchia
    mov [pc_table], rax
    mov qword [pc_slots], 0
    mov r13, r12
.l:
    test rbx, rbx
    jz .free
    mov rdi, [r13]
    cmp rdi, PC_TOMB
    jbe .n
    mov rsi, [r13 + 8]
    call pc_find
    mov rax, [r13]
    mov [rdx], rax
    mov rax, [r13 + 8]
    mov [rdx + 8], rax
    mov rax, [r13 + 16]
    mov [rdx + 16], rax
    inc qword [pc_slots]
.n:
    add r13, PC_E
    dec rbx
    jmp .l
.free:
    mov rdi, r12
    call kfree
.out:
    pop r13
    pop r12
    pop rbx
    ret

; pc_shrink: lascia andare le pagine che nessun processo mappa (solo la cache
; tiene il frame). Non dorme: si puo' chiamare anche da pmm_alloc. Conserva
; tutti i registri.
pc_shrink:
    push rax
    push rbx
    push rcx
    push rdx
    push rsi
    push rdi
    push r8
    push r9
    push r10
    push r11
    push r12
    mov rbx, [pc_table]
    test rbx, rbx
    jz .out
    mov r12, [pc_mask]
    inc r12
.l:
    test r12, r12
    jz .out
    cmp qword [rbx], PC_TOMB
    jbe .n
    mov rax, [rbx + 16]
    shr rax, 12
    mov rcx, [pmm_refs]
    cmp word [rcx + rax*2], 0
    jne .n
    mov qword [rbx], PC_TOMB
    dec qword [pc_live]
    mov rdi, [rbx + 16]
    call pmm_free
.n:
    add rbx, PC_E
    dec r12
    jmp .l
.out:
    pop r12
    pop r11
    pop r10
    pop r9
    pop r8
    pop rdi
    pop rsi
    pop rdx
    pop rcx
    pop rbx
    pop rax
    ret

; pc_purge: rdi = inode -> via tutte le sue pagine dalla cache (il file e'
; cambiato o sparisce). Chi le mappa tiene il suo frame. Conserva i registri.
pc_purge:
    test dword [rdi + I_EFLAGS], EF_PCACHE
    jz .ret
    push rax
    push rbx
    push rcx
    push rdx
    push rsi
    push rdi
    push r8
    push r9
    push r10
    push r11
    push r12
    push r13
    and dword [rdi + I_EFLAGS], ~EF_PCACHE
    mov r13, rdi
    mov rbx, [pc_table]
    test rbx, rbx
    jz .out
    mov r12, [pc_mask]
    inc r12
.l:
    test r12, r12
    jz .out
    cmp [rbx], r13
    jne .n
    mov qword [rbx], PC_TOMB
    dec qword [pc_live]
    mov rdi, [rbx + 16]
    call pmm_free
.n:
    add rbx, PC_E
    dec r12
    jmp .l
.out:
    pop r13
    pop r12
    pop r11
    pop r10
    pop r9
    pop r8
    pop rdi
    pop rsi
    pop rdx
    pop rcx
    pop rbx
    pop rax
.ret:
    ret

; pc_fill: rdi = inode, rsi = offset (pagina intera, dentro il file),
; rdx = byte che servono -> le pagine mancanti da li' in avanti (al massimo
; PC_BATCH, fino alla prima gia' presente) entrano in cache.
; -> rax = 0 o -errno. Puo' dormire (disco) e cede la CPU alla fine.
pc_fill:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    lea rax, [rdx + PAGE_SIZE - 1]
    shr rax, 12
    cmp rax, PC_BATCH
    jbe .a
    mov eax, PC_BATCH
.a:
    mov r13, rax
    mov rax, [rbx + I_SIZE]         ; pagine del file da qui alla fine
    sub rax, r12
    add rax, PAGE_SIZE - 1
    shr rax, 12
    cmp r13, rax
    jbe .b
    mov r13, rax
.b:
    mov r14d, 1                     ; ci si ferma alla prima gia' in cache
.c:
    cmp r14, r13
    jae .d
    mov rdi, rbx
    mov rsi, r12
    shr rsi, 12
    add rsi, r14
    call pc_find
    test rax, rax
    jnz .d
    inc r14
    jmp .c
.d:
    mov r13, r14
    mov rax, [pmm_total_frames]     ; poca memoria libera: prima si fa posto
    shr rax, 4
    cmp [pmm_free_frames], rax
    jae .room
    call pc_shrink
.room:
    mov rcx, r13                    ; byte da leggere: fino alla fine del file
    shl rcx, 12
    mov rax, [rbx + I_SIZE]
    sub rax, r12
    cmp rcx, rax
    jbe .e
    mov rcx, rax
.e:
    mov r15, rcx
    mov rdi, [pc_stage]             ; la coda dell'ultima pagina: zeri
    add rdi, rcx
    mov rdx, r13
    shl rdx, 12
    sub rdx, rcx
    mov rcx, rdx
    xor eax, eax
    rep stosb
    mov rdi, rbx
    mov rsi, [pc_stage]
    mov rdx, r12
    mov rcx, r15
    call ext2_kpread
    test rax, rax
    jnz .out
    ; da qui alla fine non si dorme: il buffer di lettura resta nostro
    xor r14d, r14d
.f:
    cmp r14, r13
    jae .done
    call pmm_alloc
    test rax, rax
    jz .nomem
    mov r15, rax
    mov rdi, HHDM
    add rdi, rax
    mov rsi, r14
    shl rsi, 12
    add rsi, [pc_stage]
    mov ecx, PAGE_SIZE / 8
    rep movsq
    mov rdi, rbx
    mov rsi, r12
    shr rsi, 12
    add rsi, r14
    mov rdx, r15
    call pc_insert
    test rax, rax
    jz .ins
    mov rdi, r15                    ; c'era gia' (o non c'e' posto)
    push rax
    call pmm_free
    pop rax
    test rax, rax
    js .out
    jmp .next
.ins:
    inc qword [pc_misses]
.next:
    inc r14
    jmp .f
.done:
    call yield_disk                 ; gli altri non aspettano tutto il file
    xor eax, eax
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

; pc_mmap: rdi = inode ext2, rsi = indirizzo (pagina), rdx = offset nel file
; (pagina intera), rcx = byte (pagine intere) -> PTE pigre di file (le pagine
; arrivano al primo accesso, pc_fault); i permessi veri li mette apply_prot.
; Oltre la fine del file: memoria anonima pigra. Senza slot liberi, o oltre
; PG_MAX pagine, come prima: subito dalla cache. -> rax = 0 o -errno (chi
; chiama toglie quanto mappato).
pc_mmap:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    cmp qword [pc_table], 0
    jne .go
    call pc_init
    test rax, rax
    jnz .out
.go:
    mov rdi, rbx
    call fs_get
    mov ebp, eax                    ; slot (-1: nessuno)
    xor r15d, r15d
.page:
    cmp r15, r14
    jae .ok
    lea rax, [r13 + r15]
    cmp rax, [rbx + I_SIZE]
    jae .beyond
    cmp ebp, -1
    je .eager
    shr rax, 12
    cmp rax, PG_MAX
    jb .lazy
    lea rax, [r13 + r15]
    jmp .eager
.lazy:
    shl rax, 28                     ; la PTE pigra: pagina, slot, U (i permessi
    mov edx, ebp                    ; veri li mette apply_prot)
    shl rdx, 12
    or rdx, rax
    bts rdx, PTE_FILE_B
    or rdx, PTE_LAZY | PTE_U
    lea rdi, [r12 + r15]
    xor esi, esi
    call vmm_map
    test rax, rax
    jnz .nomem
    inc qword [fs_count + rbp*8]
    add r15, PAGE_SIZE
    jmp .page
.eager:
    mov rdi, rbx
    mov rsi, rax
    shr rsi, 12
    call pc_find
    test rax, rax
    jnz .hit
    mov rdi, rbx
    lea rsi, [r13 + r15]
    mov rdx, r14
    sub rdx, r15
    call pc_lfill
    test rax, rax
    jnz .out
    jmp .page
.hit:
    inc qword [pc_hits]
    mov rdi, [rax + 16]
    push rdi
    call pmm_share
    pop rsi
    jc .nomem
    lea rdi, [r12 + r15]
    mov edx, PTE_U
    push rsi
    call vmm_map
    pop rdi
    test rax, rax
    jnz .unshare
    add r15, PAGE_SIZE
    jmp .page
.beyond:
    lea rdi, [r12 + r15]
    xor esi, esi
    mov edx, PTE_LAZY | PTE_W | PTE_U
    call vmm_map
    test rax, rax
    jnz .nomem
    add r15, PAGE_SIZE
    jmp .page
.unshare:
    call pmm_free
.nomem:
    mov rax, -ENOMEM
    jmp .out
.ok:
    xor eax, eax
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; pc_anon: rdi = indirizzo, rsi = byte (pagine intere) -> memoria anonima
; MAP_SHARED: PTE pigre di un inode DEV_SHM senza nome, con la tabella dei
; frame vuota. Il primo accesso, di chiunque l'abbia ereditata con fork, crea
; il frame (pc_fault); senza piu' PTE pigre l'inode sparisce, e i frame restano
; a chi li mappa. -> rax = 0 o -ENOMEM (chi chiama toglie quanto mappato)
pc_anon:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov r12, rdi
    mov r13, rsi
    shr r13, 12                     ; pagine
    cmp r13, PG_MAX
    ja .nomem
    mov edi, S_IFREG | 0o600
    call inode_new
    test rax, rax
    jz .nomem
    mov rbx, rax
    mov qword [rbx + I_DEV], DEV_SHM
    lea rdi, [r13*8]
    call kmalloc
    test rax, rax
    jz .drop
    mov [rbx + I_DATA], rax
    mov rdi, rax
    mov rcx, r13
    xor eax, eax
    rep stosq
    lea rax, [r13*8]
    mov [rbx + I_CAP], rax
    mov rax, r13
    shl rax, 12
    mov [rbx + I_SIZE], rax
    mov rdi, rbx
    call fs_get
    cmp eax, -1
    je .drop
    mov ebp, eax
    xor r14d, r14d
.l:
    cmp r14, r13
    jae .ok
    mov rdx, r14
    shl rdx, 28
    mov eax, ebp
    shl rax, 12
    or rdx, rax
    bts rdx, PTE_FILE_B
    or rdx, PTE_LAZY | PTE_U        ; i permessi veri li mette apply_prot
    mov rdi, r14
    shl rdi, 12
    add rdi, r12
    xor esi, esi
    call vmm_map
    test rax, rax
    jnz .nomem                      ; l'inode lo rende fs_gc
    inc qword [fs_count + rbp*8]
    inc r14
    jmp .l
.ok:
    xor eax, eax
    jmp .out
.drop:
    mov rdi, rbx
    call inode_put
.nomem:
    mov rax, -ENOMEM
.out:
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; pc_lfill: come pc_fill, col lock del disco: il buffer di lettura (pc_stage)
; e' uno solo, e chi legge puo' dormire; si rilegge solo se la pagina manca
; ancora (un altro thread puo' averla portata nel frattempo).
; rdi = inode, rsi = offset (pagina intera), rdx = byte -> rax = 0 o -errno
pc_lfill:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    call disk_lock
    mov rdi, rbx
    mov rsi, r12
    shr rsi, 12
    call pc_find
    xor ecx, ecx
    test rax, rax
    jnz .done
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call pc_fill
    mov rcx, rax
.done:
    push rcx
    call disk_unlock
    pop rax
    pop r13
    pop r12
    pop rbx
    ret

; ---------------------------------------------------------------- slot dei file
; fs_get: rdi = inode -> eax = suo slot (preso alla prima volta, con un
; riferimento all'inode), -1 se sono finiti
fs_get:
    xor ecx, ecx
.l: cmp ecx, FS_MAX
    jae .new
    cmp [fs_inode + rcx*8], rdi
    je .found
    inc ecx
    jmp .l
.new:
    xor ecx, ecx
.n: cmp ecx, FS_MAX
    jae .full
    cmp qword [fs_inode + rcx*8], 0
    je .take
    inc ecx
    jmp .n
.take:
    mov [fs_inode + rcx*8], rdi
    mov qword [fs_count + rcx*8], 0
    inc qword [rdi + I_REFS]
    mov byte [fs_dead], 1           ; se poi nessuna PTE lo usa, fs_gc lo rende
.found:
    mov eax, ecx
    ret
.full:
    mov eax, -1
    ret

; fs_ref: edi = slot -> una PTE pigra in piu' lo nomina (fork)
fs_ref:
    cmp edi, FS_MAX
    jae .r
    inc qword [fs_count + rdi*8]
.r: ret

; fs_put: edi = slot -> una PTE pigra in meno (si puo' chiamare ovunque)
fs_put:
    cmp edi, FS_MAX
    jae .r
    dec qword [fs_count + rdi*8]
    jnz .r
    mov byte [fs_dead], 1
.r: ret

; fs_gc: gli slot senza piu' PTE lasciano il loro inode (da mmap e munmap:
; inode_put puo' scrivere sul disco)
fs_gc:
    cmp byte [fs_dead], 0
    je .ret
    push rbx
    mov byte [fs_dead], 0
    xor ebx, ebx
.l: cmp ebx, FS_MAX
    jae .out
    mov rdi, [fs_inode + rbx*8]
    test rdi, rdi
    jz .n
    cmp qword [fs_count + rbx*8], 0
    jne .n
    mov qword [fs_inode + rbx*8], 0
    dec qword [rdi + I_REFS]
    call inode_put
.n: inc ebx
    jmp .l
.out:
    pop rbx
.ret:
    ret

; pc_fault: una PTE pigra di file al primo accesso. rdi = PTE, rsi = indirizzo
; (pagina), rdx = valore della PTE, rcx = cornice del fault -> rax = 1 se la
; pagina c'e' (l'istruzione si ripete), 0 se no (errore). Si puo' leggere dal
; disco come in una syscall; dal kernel (copy_from_user...) solo se non tiene
; gia' il disco (ext2 che copia nella memoria del programma).
pc_fault:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rbp, rcx
    mov r14, r13                    ; slot
    shr r14, 12
    and r14d, 0xFFFF
    mov r15, r13                    ; pagina del file
    shr r15, 28
    and r15d, 0xFFFFFF
    cmp r14d, FS_MAX
    jae .no
    mov rdi, [fs_inode + r14*8]
    test rdi, rdi
    jz .no
    cmp qword [rdi + I_DEV], DEV_SHM
    je .shm
    mov rsi, r15
    call pc_find
    test rax, rax
    jnz .hit
    test byte [rbp + F_CS], 3       ; da leggere: dal programma sempre; dal
    jnz .io                         ; kernel (syscall che legge memoria utente,
    mov rax, [cur_task]             ; e dorme come in ogni lettura) se non sta
    cmp [disk_owner], rax           ; gia' usando il disco
    je .no
.io:
    sti
    mov rdi, [fs_inode + r14*8]
    mov rsi, r15
    shl rsi, 12
    mov edx, PC_BATCH * PAGE_SIZE
    call pc_lfill
    cli
    test rax, rax
    jnz .no
    mov rdi, r12                    ; si e' dormito: la PTE e' ancora quella?
    call vmm_pte
    test rax, rax
    jz .again
    mov rbx, rax
    cmp [rbx], r13
    jne .again                      ; cambiata (un altro thread, munmap...): si riprova
    mov rdi, [fs_inode + r14*8]
    mov rsi, r15
    call pc_find
    test rax, rax
    jz .no
.hit:
    inc qword [pc_hits]
    call .install                   ; rax = voce della cache, rbx = PTE, r13 = valore
    test eax, eax
    jz .no
    invlpg [r12]
    inc qword [pc_faults]
    ; le vicine (16 pagine allineate) gia' in cache: niente altri fault
    mov rax, r12
    shr rax, 12
    and eax, 15
    shl rax, 3
    sub rbx, rax                    ; prima PTE del gruppo
    xor ebp, ebp
.near:
    cmp ebp, 16
    jae .again
    mov r13, [rbx + rbp*8]
    test r13b, PTE_P
    jnz .nn
    bt r13, PTE_FILE_B
    jnc .nn
    test r13d, PTE_LAZY
    jz .nn
    test r13b, PTE_U
    jz .nn
    mov rax, r13
    shr rax, 12
    and eax, 0xFFFF
    cmp eax, r14d
    jne .nn
    mov rsi, r13
    shr rsi, 28
    and esi, 0xFFFFFF
    mov rdi, [fs_inode + r14*8]
    call pc_find
    test rax, rax
    jz .nn
    push rbx
    lea rbx, [rbx + rbp*8]
    call .install
    pop rbx
.nn:
    inc ebp
    jmp .near
.shm:                               ; memoria anonima condivisa (pc_anon)
    mov rbp, [rdi + I_DATA]
    lea rbp, [rbp + r15*8]
    cmp qword [rbp], 0
    jne .shave
    call pmm_alloc_zero
    test rax, rax
    jz .no
    mov [rbp], rax
    inc qword [shm_pages]
.shave:
    mov rdi, [rbp]
    call pmm_share                  ; un proprietario in piu': questa PTE
    jc .no
    mov rdx, [rbp]
    or rdx, PTE_P | PTE_U | PTE_SHARED
    mov rcx, [nx_mask]
    or rcx, PTE_W
    and rcx, r13
    or rdx, rcx
    mov [rbx], rdx
    invlpg [r12]
    mov edi, r14d
    call fs_put
.again:
    mov eax, 1
    jmp .out
.no:
    xor eax, eax
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
; .install: rax = voce della cache, rbx = PTE, r13 = suo valore, r14 = slot ->
; la PTE presente sul frame condiviso (scrivibile = copy-on-write); eax = 0 se
; troppi proprietari
.install:
    mov rdi, [rax + 16]
    push rdi
    call pmm_share
    pop rdx
    jc .ifail
    or rdx, PTE_P | PTE_U
    mov rcx, [nx_mask]
    and rcx, r13
    or rdx, rcx
    test r13b, PTE_W
    jz .iro
    or rdx, PTE_COW
.iro:
    mov [rbx], rdx
    mov edi, r14d
    call fs_put
    mov eax, 1
    ret
.ifail:
    xor eax, eax
    ret

; pc_whois: rdi = indirizzo fisico di un frame -> rax = inode del file di cui
; e' una pagina (0 se non e' nella cache), rdx = numero della pagina nel file.
; Per la diagnostica dei crash (riga "segfault" del kernel).
global pc_whois
pc_whois:
    and rdi, -PAGE_SIZE
    mov rcx, [pc_table]
    test rcx, rcx
    jz .none
    mov r8, [pc_mask]
    inc r8
.l:
    test r8, r8
    jz .none
    cmp qword [rcx], PC_TOMB
    jbe .n
    cmp [rcx + 16], rdi
    jne .n
    mov rax, [rcx]
    mov rdx, [rcx + 8]
    ret
.n:
    add rcx, PC_E
    dec r8
    jmp .l
.none:
    xor eax, eax
    ret
