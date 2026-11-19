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
; =============================================================================
bits 64
%include "vfs.inc"

PAGE_SIZE   equ 4096
PTE_U       equ 4
PTE_W       equ 2
PTE_LAZY    equ 1 << 10
PC_BATCH    equ 64                  ; pagine lette in una volta (256 KiB)
PC_E        equ 24                  ; voce: inode, pagina, frame
PC_TOMB     equ 1
PC_MIN      equ 1 << 14             ; voci della tabella: almeno...
PC_MAX      equ 1 << 21             ; ...e al massimo

extern kmalloc, kfree, pmm_alloc, pmm_free, pmm_share, pmm_refs
extern pmm_total_frames, pmm_free_frames, vmm_map, ext2_kpread, yield_disk
global pc_mmap, pc_purge, pc_shrink, pc_live, pc_hits, pc_misses

section .bss
pc_table:   resq 1
pc_mask:    resq 1                  ; voci - 1 (potenza di 2)
pc_live:    resq 1                  ; pagine in cache
pc_slots:   resq 1                  ; voci usate: vive + cancellate
pc_stage:   resq 1                  ; PC_BATCH pagine lette dal disco
pc_hits:    resq 1
pc_misses:  resq 1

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
; (pagina intera), rcx = byte (pagine intere) -> le pagine dalla cache,
; mappate in sola lettura (i permessi veri li mette apply_prot). Oltre la
; fine del file: memoria anonima pigra. -> rax = 0 o -errno (chi chiama
; toglie quanto mappato).
pc_mmap:
    push rbx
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
    xor r15d, r15d
.page:
    cmp r15, r14
    jae .ok
    lea rax, [r13 + r15]
    cmp rax, [rbx + I_SIZE]
    jae .beyond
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
    call pc_fill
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
    pop rbx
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
