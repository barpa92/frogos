; =============================================================================
;  Frog OS - memory.asm
;  Gestione della memoria:
;    - mappa fisica ricevuta dal bootloader (copiata subito: il bootloader la
;      lascia in RAM che poi diventa libera)
;    - allocatore di frame fisici da 4 KiB a bitmap (1 bit per frame)
;    - mappa diretta di tutta la RAM a HHDM (0xFFFF800000000000)
;    - vmm_map: mappa una pagina da 4 KiB creando le tabelle mancanti
;    - heap del kernel (kmalloc/kfree) a 0xFFFFC00000000000, first-fit con
;      unione dei blocchi liberi adiacenti
; =============================================================================
bits 64

extern mb_info_ptr, _kernel_end
extern putc, puts, put_dec, put_dec_w, put_hex, nx_mask, pc_shrink, pc_fault
extern _text_start, _rodata_start, _data_start, ticks
global kc_idle

HHDM        equ 0xFFFF800000000000
KERNEL_VMA  equ 0xFFFFFFFF80000000
HEAP_BASE   equ 0xFFFFC00000000000
HEAP_MAX    equ 0x40000000              ; 1 GiB di spazio virtuale per l'heap
PAGE_SIZE   equ 4096
PHYS_MASK   equ 0x000FFFFFFFFFF000
MAX_PHYS    equ 0x8000000000            ; 512 GiB: quanto copre un PDPT della mappa diretta
MAX_MMAP    equ 32

PTE_P       equ 1
PTE_W       equ 2
PTE_U       equ 4
PTE_PS      equ 0x80

HDR         equ 16                      ; header di un blocco dell'heap
MAGIC_FREE  equ 0x4545524647_4F5246     ; "FROGFREE"
MAGIC_USED  equ 0x4445535547_4F5246     ; "FROGUSED"
MAGIC_CACHED equ 0x4843414347_4F5246    ; "FROGCACH": libero, in una lista per misura
KC_MAX      equ 16400                   ; blocchi (header compreso) tenuti nelle liste
KC_LIMIT    equ 32 << 20                ; byte al massimo nelle liste
TRIM_FULL_MAX equ 8 << 20               ; heap_trim_full solo sotto questa misura

; ----------------------------------------------------------------------------
section .bss
global mmap_table, mmap_count
global pmm_total_frames, pmm_usable_frames, pmm_free_frames, pmm_reserved_frames
global heap_in_use, heap_mapped, kc_bytes, initrd_phys, initrd_size, kernel_cr3
global boot_cmdline
boot_cmdline:       resb 256            ; riga di comando del kernel (Multiboot)
initrd_phys:        resq 1              ; primo modulo Multiboot (initramfs)
initrd_size:        resq 1
kernel_cr3:         resq 1              ; PML4 del kernel (fisico)
bitmap_phys:        resq 1
mmap_table:         resq 3 * MAX_MMAP   ; base, lunghezza, tipo
mmap_count:         resq 1
pmm_bitmap:         resq 1              ; indirizzo virtuale della bitmap
pmm_refs:           resq 1              ; contatori: altri proprietari oltre al primo
pmm_bitmap_qwords:  resq 1
pmm_total_frames:   resq 1              ; frame coperti dalla bitmap (fino al max fisico)
pmm_usable_frames:  resq 1              ; frame di RAM utilizzabile
pmm_free_frames:    resq 1
pmm_reserved_frames: resq 1             ; kernel, bitmap, primo MiB
pmm_hint:           resq 1              ; nessun bit libero prima di questa qword
heap_brk:           resq 1              ; fine dell'ultimo blocco
heap_rover:         resq 1              ; next-fit: la ricerca parte dall'ultimo blocco preso
heap_maxfree:       resq 1              ; il libero piu' grande visto nell'ultimo giro completo
heap_freed:         resq 1              ; byte liberati da allora
walk_end:           resq 1              ; heap_scan: dove fermarsi
walk_max:           resq 1              ; heap_scan: il libero piu' grande incontrato
heap_mapped:        resq 1              ; fine della zona già mappata
heap_in_use:        resq 1              ; byte in blocchi allocati (header compresi)
mt_ptrs:            resq 1              ; usato da memtest
kc_lists:           resq KC_MAX / 16 + 1  ; blocchi liberi per misura esatta (misura / 16)
kc_bytes:           resq 1
kc_last:            resq 1              ; tick dell'ultimo svuotamento delle liste
trim_pending:       resq 1              ; kfree_raw da allora: heap_trim_full al prossimo idle
pmm_reclaim:        resb 1              ; pmm_alloc sta gia' chiedendo frame alla cache

section .rodata
msg_no_mmap:    db "Frog: il bootloader non ha fornito la mappa della memoria.", 10, 0
msg_dfree:      db "pmm_free: frame non allocato ", 0
msg_badfree:    db "kfree: puntatore non valido ", 0
msg_corrupt:    db 10, "*** PANICO: heap del kernel corrotto al blocco ", 0
msg_nl:         db 10, 0

; ============================================================================
section .text
global mem_init, pmm_alloc, pmm_alloc_zero, pmm_free, vmm_map, vmm_unmap, vmm_lookup, kmalloc, kfree
global pmm_refs, pmm_share, vmm_pte, cow_fault

; ----------------------------------------------------------------------------
mem_init:
    push rbx
    push r12
    push r13
    push r14
    push r15

    ; --- 1. copia la mappa della memoria -------------------------------------
    mov rbx, [mb_info_ptr]
    test dword [rbx], 1 << 6
    jz .no_mmap
    mov rax, HHDM
    mov r12d, [rbx + 48]        ; mmap_addr (fisico)
    add r12, rax
    mov r13d, [rbx + 44]        ; mmap_length
    add r13, r12
    xor r14d, r14d              ; voci copiate
    xor r15d, r15d              ; fine della RAM utilizzabile più alta
.entry:
    cmp r12, r13
    jae .copied
    cmp r14, MAX_MMAP
    jae .copied
    mov rax, [r12 + 4]          ; base
    mov rcx, [r12 + 12]         ; lunghezza
    mov edx, [r12 + 20]         ; tipo
    imul r8, r14, 24
    mov [mmap_table + r8], rax
    mov [mmap_table + r8 + 8], rcx
    mov [mmap_table + r8 + 16], rdx
    inc r14
    cmp edx, 1
    jne .next_entry
    add rax, rcx
    cmp rax, r15
    jbe .next_entry
    mov r15, rax
.next_entry:
    mov eax, [r12]              ; size non include se stesso
    lea r12, [r12 + rax + 4]
    jmp .entry
.copied:
    mov [mmap_count], r14

    ; --- 1b. initramfs: il primo modulo. La bitmap andra' dopo di esso -------
    mov rax, _kernel_end
    mov rcx, KERNEL_VMA
    sub rax, rcx
    mov [bitmap_phys], rax
    test dword [rbx], 1 << 3
    jz .no_mods
    cmp dword [rbx + 20], 0     ; mods_count
    je .no_mods
    mov eax, [rbx + 24]         ; mods_addr
    mov rcx, HHDM
    add rax, rcx
    mov ecx, [rax]              ; mod_start
    mov edx, [rax + 4]          ; mod_end
    mov [initrd_phys], rcx
    sub edx, ecx
    mov [initrd_size], rdx
    add rcx, rdx
    add rcx, PAGE_SIZE - 1
    and rcx, -PAGE_SIZE
    cmp rcx, [bitmap_phys]
    jbe .no_mods
    mov [bitmap_phys], rcx
.no_mods:
    test dword [rbx], 1 << 2    ; riga di comando del kernel
    jz .no_cmdline
    mov esi, [rbx + 16]
    mov rax, HHDM
    add rsi, rax
    mov rdi, boot_cmdline
    mov ecx, 255
.cmdc:
    lodsb
    stosb
    test al, al
    jz .no_cmdline
    loop .cmdc
.no_cmdline:
    mov qword [mb_info_ptr], 0  ; da qui in poi quella memoria non è più sua
    mov rax, cr3
    mov [kernel_cr3], rax

    ; --- 2. bitmap: dopo kernel e initramfs, tutta a 1 (= occupato) ----------
    mov rax, MAX_PHYS
    cmp r15, rax
    jbe .cap_ok
    mov r15, rax
.cap_ok:
    shr r15, 12
    mov [pmm_total_frames], r15
    lea rcx, [r15 + 63]
    shr rcx, 6
    mov [pmm_bitmap_qwords], rcx
    mov rdi, HHDM
    add rdi, [bitmap_phys]
    mov [pmm_bitmap], rdi
    mov rax, -1
    rep stosq
    mov [pmm_refs], rdi         ; subito dopo: un contatore a 16 bit per frame,
    mov rcx, [pmm_total_frames] ; per le pagine condivise dal copy-on-write
    xor eax, eax
    rep stosw
    add rdi, 7
    and rdi, -8
    mov r13, rdi                ; fine di bitmap + contatori (virtuale)

    ; --- 3. libera i frame delle zone di RAM (tipo 1) ------------------------
    xor r14d, r14d
.free_loop:
    cmp r14, [mmap_count]
    jae .reserve
    imul r8, r14, 24
    cmp qword [mmap_table + r8 + 16], 1
    jne .free_next
    mov rdi, [mmap_table + r8]
    mov rsi, [mmap_table + r8 + 8]
    add rsi, rdi
    call pmm_range_free
.free_next:
    inc r14
    jmp .free_loop

    ; --- 4. riserva [0, fine bitmap): primo MiB, kernel, initramfs, bitmap ---
.reserve:
    mov rax, [pmm_free_frames]
    mov [pmm_reserved_frames], rax
    xor edi, edi
    mov rsi, HHDM
    sub r13, rsi                ; fine della bitmap in fisico
    mov rsi, r13
    call pmm_range_used
    mov rax, [pmm_reserved_frames]
    sub rax, [pmm_free_frames]
    mov [pmm_reserved_frames], rax

    ; --- 5. mappa diretta oltre il primo GiB, 6. heap ------------------------
    call hhdm_extend
    call heap_init
    call kernel_wx

    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

.no_mmap:
    mov rsi, msg_no_mmap
    call puts
.hang:
    cli
    hlt
    jmp .hang

; ----------------------------------------------------------------------------
; pmm_range_free: rdi = inizio, rsi = fine (byte fisici). Solo frame interi.
pmm_range_free:
    add rdi, PAGE_SIZE - 1
    shr rdi, 12
    shr rsi, 12
    cmp rsi, [pmm_total_frames]
    jbe .ok
    mov rsi, [pmm_total_frames]
.ok:
    mov r8, [pmm_bitmap]
.loop:
    cmp rdi, rsi
    jae .done
    btr [r8], rdi               ; bitstring: rdi può superare i 64 bit
    jnc .skip                   ; era già libero (zone sovrapposte)
    inc qword [pmm_usable_frames]
    inc qword [pmm_free_frames]
.skip:
    inc rdi
    jmp .loop
.done:
    ret

; pmm_range_used: rdi = inizio, rsi = fine. Include i frame parziali.
pmm_range_used:
    shr rdi, 12
    add rsi, PAGE_SIZE - 1
    shr rsi, 12
    cmp rsi, [pmm_total_frames]
    jbe .ok
    mov rsi, [pmm_total_frames]
.ok:
    mov r8, [pmm_bitmap]
.loop:
    cmp rdi, rsi
    jae .done
    bts [r8], rdi
    jc .skip
    dec qword [pmm_free_frames]
.skip:
    inc rdi
    jmp .loop
.done:
    ret

; ----------------------------------------------------------------------------
; pmm_alloc: rax = indirizzo fisico di un frame libero, 0 se la RAM è finita.
; Il frame 0 è sempre riservato, quindi 0 non è mai un risultato valido.
pmm_alloc:
    mov r8, [pmm_bitmap]
    mov rcx, [pmm_hint]
    mov rdx, [pmm_bitmap_qwords]
.scan:
    cmp rcx, rdx
    jae .none
    mov rax, [r8 + rcx*8]
    not rax                     ; bit a 1 = frame libero
    test rax, rax
    jnz .found
    inc rcx
    jmp .scan
.found:
    mov [pmm_hint], rcx
    bsf rax, rax
    shl rcx, 6
    add rax, rcx
    bts [r8], rax
    dec qword [pmm_free_frames]
    shl rax, 12
    ret
.none:                          ; finiti: la cache dei file mappati restituisce
    mov [pmm_hint], rcx         ; i frame che nessuno usa, e si riprova una volta
    cmp byte [pmm_reclaim], 0
    jne .fail
    mov byte [pmm_reclaim], 1
    call pc_shrink
    mov byte [pmm_reclaim], 0
    cmp qword [pmm_free_frames], 0
    je .fail
    mov qword [pmm_hint], 0
    mov byte [pmm_reclaim], 1   ; il secondo giro non richiama pc_shrink
    call pmm_alloc
    mov byte [pmm_reclaim], 0
    ret
.fail:
    xor eax, eax
    ret

; pmm_alloc_zero: come pmm_alloc, ma il frame è azzerato
pmm_alloc_zero:
    call pmm_alloc
    test rax, rax
    jz .out
    push rax
    mov rdi, HHDM
    add rdi, rax
    xor eax, eax
    mov ecx, PAGE_SIZE / 8
    rep stosq
    pop rax
.out:
    ret

; pmm_free: rdi = indirizzo fisico del frame
pmm_free:
    mov rax, rdi
    shr rax, 12
    cmp rax, [pmm_total_frames]
    jae .bad
    mov r8, [pmm_refs]          ; frame condiviso (copy-on-write): si toglie
    cmp word [r8 + rax*2], 0    ; solo un proprietario
    je .last
    dec word [r8 + rax*2]
    ret
.last:
    mov r8, [pmm_bitmap]
    btr [r8], rax
    jnc .bad
    inc qword [pmm_free_frames]
    shr rax, 6
    cmp rax, [pmm_hint]
    jae .done
    mov [pmm_hint], rax
.done:
    ret
.bad:
    push rdi
    mov rsi, msg_dfree
    call puts
    pop rdi
    call put_hex
    mov rsi, msg_nl
    jmp puts

; pmm_share: rdi = indirizzo fisico -> un proprietario in piu' (CF=1 se pieno)
pmm_share:
    mov rax, rdi
    shr rax, 12
    mov r8, [pmm_refs]
    cmp word [r8 + rax*2], 0xFFFF
    je .full
    inc word [r8 + rax*2]
    clc
    ret
.full:
    stc
    ret

; vmm_pte: rdi = virtuale -> rax = puntatore (virtuale) alla PTE da 4 KiB
; nelle tabelle correnti, 0 se le tabelle non ci sono: allora ecx = 21, 30 o
; 39, e tutta la zona allineata di 1 << ecx byte attorno a rdi e' senza tabelle
vmm_pte:
    mov rdx, cr3
    and rdx, ~0xFFF
    mov ecx, 39
    mov r9, PHYS_MASK
.level:
    mov rax, rdi
    shr rax, cl
    and eax, 511
    mov r8, HHDM
    add r8, rdx
    lea r8, [r8 + rax*8]
    cmp ecx, 12
    je .leaf
    mov rax, [r8]
    test al, PTE_P
    jz .none
    test al, PTE_PS
    jnz .none
    mov rdx, rax
    and rdx, r9
    sub ecx, 9
    jmp .level
.leaf:
    mov rax, r8
    ret
.none:
    xor eax, eax
    ret

; lazy_fault: rdi = indirizzo di un accesso a una pagina assente, rsi = cornice
; del fault -> rax = 1 se era una pagina "pigra" di mmap (ora c'e', azzerata, o
; dal file per le PTE di file: pc_fault; l'istruzione si ripete).
; Una pagina pigra e' una PTE senza P con PTE_LAZY e i permessi futuri (W, U,
; NX); senza U (PROT_NONE) l'accesso resta un errore.
global lazy_fault
PTE_LAZY equ 1 << 10
lazy_fault:
    push rbx
    push r12
    push r13
    mov r13, rsi
    mov r12, rdi
    and r12, -PAGE_SIZE
    mov rdi, r12
    call vmm_pte
    test rax, rax
    jz .no
    mov rbx, rax
    mov rax, [rbx]
    test al, PTE_P
    jnz .no
    test eax, PTE_LAZY
    jz .no
    test al, PTE_U
    jz .no
    bt rax, 52                  ; pagina di un file: dalla cache dei file
    jc .file
    call pmm_alloc_zero
    test rax, rax
    jz .no                      ; memoria finita
    mov rcx, [rbx]
    mov rdx, PHYS_MASK | PTE_LAZY
    not rdx
    and rcx, rdx
    or rax, rcx
    or rax, PTE_P
    mov [rbx], rax
    invlpg [r12]
    mov eax, 1
    jmp .out
.file:
    mov rdi, rbx
    mov rsi, r12
    mov rdx, rax
    mov rcx, r13
    call pc_fault
    jmp .out
.no:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; cow_fault: rdi = indirizzo della scrittura fallita -> rax = 1 se era una
; pagina copy-on-write (ora scrivibile: l'istruzione si ripete), 0 altrimenti
PTE_COW equ 1 << 9              ; bit libero della PTE: "scrivibile, ma condivisa"
cow_fault:
    push rbx
    push r12
    mov r12, rdi
    and r12, -PAGE_SIZE
    mov rdi, r12
    call vmm_pte
    test rax, rax
    jz .no
    mov rbx, rax
    mov rax, [rbx]
    test al, PTE_P
    jz .no
    test eax, PTE_COW
    jz .no
    mov rdi, rax
    mov rcx, PHYS_MASK
    and rdi, rcx                ; frame condiviso
    mov rcx, rdi
    shr rcx, 12
    mov r8, [pmm_refs]
    cmp word [r8 + rcx*2], 0
    jne .copy
    and qword [rbx], ~PTE_COW   ; unico rimasto: basta renderla scrivibile
    or qword [rbx], PTE_W
    jmp .done
.copy:
    push rdi
    call pmm_alloc
    pop rsi
    test rax, rax
    jz .no                      ; memoria finita: il processo ricevera' SIGSEGV
    mov rdx, HHDM
    lea rdi, [rax + rdx]
    add rsi, rdx
    mov ecx, PAGE_SIZE / 8
    rep movsq
    sub rsi, PAGE_SIZE
    sub rsi, rdx
    push rax
    mov rdi, rsi
    call pmm_free               ; un proprietario in meno per il frame vecchio
    pop rax
    mov rcx, [rbx]
    mov rdx, PHYS_MASK
    not rdx
    and rcx, rdx                ; flag (NX compreso)
    and rcx, ~PTE_COW
    or rcx, PTE_W
    or rax, rcx
    mov [rbx], rax
.done:
    invlpg [r12]
    mov eax, 1
    pop r12
    pop rbx
    ret
.no:
    xor eax, eax
    pop r12
    pop rbx
    ret

; ----------------------------------------------------------------------------
; vmm_map: rdi = virtuale, rsi = fisico, rdx = flag (PTE_W, PTE_U...)
; Mappa una pagina da 4 KiB nelle tabelle correnti. rax = 0 ok, -1 errore.
vmm_map:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov rbx, cr3
    and rbx, ~0xFFF
    mov ecx, 39                 ; PML4 -> PDPT -> PD -> PT
.level:
    mov rax, r12
    shr rax, cl
    and eax, 511
    mov r8, HHDM
    add r8, rbx
    lea r8, [r8 + rax*8]        ; voce nella tabella di questo livello
    mov rax, [r8]
    test al, PTE_P
    jnz .present
    push rcx
    push r8
    call pmm_alloc_zero
    pop r8
    pop rcx
    test rax, rax
    jz .fail
    or rax, PTE_P | PTE_W
    mov [r8], rax
.present:
    test al, PTE_PS             ; pagina grande: qui non si può scendere
    jnz .fail
    mov rdx, r14
    and edx, PTE_U              ; una pagina utente richiede U anche sopra
    or [r8], rdx
    mov rbx, rax
    mov rax, PHYS_MASK
    and rbx, rax
    sub ecx, 9
    cmp ecx, 12
    jne .level

    mov rax, r12
    shr rax, 12
    and eax, 511
    mov r8, HHDM
    add r8, rbx
    mov rdx, r13
    or rdx, r14
    test r14d, PTE_LAZY         ; pagina "pigra": resta assente fino al primo uso
    jnz .store
    or rdx, PTE_P
.store:
    lea r8, [r8 + rax*8]
    mov rax, [r8]
    mov [r8], rdx
    test al, PTE_P              ; la TLB tiene solo voci presenti: se prima
    jz .ok                      ; non c'era, niente invlpg (costa, con KVM)
    invlpg [r12]
.ok:
    xor eax, eax
    jmp .out
.fail:
    mov rax, -1
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ----------------------------------------------------------------------------
; hhdm_extend: la mappa diretta copre già il primo GiB (dal boot); qui si
; aggiunge un PD con pagine da 2 MiB per ogni GiB successivo fino alla RAM
; più alta. Le tabelle arrivano dal pmm, che parte dal basso: stanno quindi
; nel primo GiB, già raggiungibile.
hhdm_extend:
    push rbx
    push r12
    mov rax, cr3
    and rax, ~0xFFF
    mov rdx, HHDM
    mov rbx, [rax + rdx + 256*8]
    mov rax, PHYS_MASK
    and rbx, rax
    add rbx, rdx                ; rbx = PDPT della mappa diretta (virtuale)
    mov r12d, 1
.gib:
    mov rax, [pmm_total_frames]
    add rax, (1 << 18) - 1      ; frame in un GiB = 2^18
    shr rax, 18
    cmp r12, rax
    jae .done
    call pmm_alloc_zero
    test rax, rax
    jz .done
    mov rdi, HHDM
    add rdi, rax
    mov rdx, r12
    shl rdx, 30
    or rdx, PTE_P | PTE_W | PTE_PS
    or rdx, [nx_mask]           ; la mappa diretta contiene dati, mai codice
    mov ecx, 512
.fill:
    mov [rdi], rdx
    add rdi, 8
    add rdx, 1 << 21
    loop .fill
    or rax, PTE_P | PTE_W
    mov [rbx + r12*8], rax
    inc r12
    jmp .gib
.done:
    mov rax, cr3
    mov cr3, rax
    pop r12
    pop rbx
    ret

; ----------------------------------------------------------------------------
; mmio_map: rdi = indirizzo fisico di un dispositivo, rsi = byte -> rax =
; indirizzo nella mappa diretta (0 = impossibile). Per la memoria che non e'
; RAM (es. il framebuffer della scheda video): pagine da 2 MiB, mai eseguibili.
global mmio_map
mmio_map:
    push rbx
    push r12
    push r13
    push r14
    mov r14, rdi
    mov r12, rdi
    and r12, -(1 << 21)
    lea r13, [rdi + rsi + (1 << 21) - 1]
    and r13, -(1 << 21)
    mov rax, cr3
    and rax, ~0xFFF
    mov rdx, HHDM
    mov rbx, [rax + rdx + 256*8]
    mov rax, PHYS_MASK
    and rbx, rax
    add rbx, rdx                ; PDPT della mappa diretta
.l:
    cmp r12, r13
    jae .done
    mov rcx, r12
    shr rcx, 30
    cmp rcx, 512
    jae .fail
    mov rax, [rbx + rcx*8]
    test al, PTE_P
    jnz .have
    push rcx
    call pmm_alloc_zero
    pop rcx
    test rax, rax
    jz .fail
    or rax, PTE_P | PTE_W
    mov [rbx + rcx*8], rax
.have:
    mov rdx, PHYS_MASK
    and rax, rdx
    mov rdx, HHDM
    add rax, rdx                ; PD di questo GiB
    mov rcx, r12
    shr rcx, 21
    and ecx, 511
    test byte [rax + rcx*8], PTE_P
    jnz .next
    mov rdx, r12
    or rdx, PTE_P | PTE_W | PTE_PS
    or rdx, [nx_mask]
    mov [rax + rcx*8], rdx
.next:
    add r12, 1 << 21
    jmp .l
.done:
    mov rax, cr3
    mov cr3, rax
    mov rax, HHDM
    add rax, r14
    jmp .out
.fail:
    xor eax, eax
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ----------------------------------------------------------------------------
; kernel_wx: W^X anche per il kernel. All'avvio il primo GiB era mappato con
; una sola PD (pagine da 2 MiB RWX) sia nella mappa diretta sia a -2 GiB.
; Ora la finestra del kernel ha tabelle sue con pagine da 4 KiB:
;   .text R-X, .rodata R--, .data/.bss e il resto RW- (non eseguibile)
; e la mappa diretta del primo GiB diventa non eseguibile.
kernel_wx:
    push rbx
    push r12
    push r13
    call pmm_alloc_zero         ; PT: primi 2 MiB fisici, pagina per pagina
    test rax, rax
    jz .out
    mov r12, rax
    mov rbx, HHDM
    xor ecx, ecx
.pt:
    mov rax, rcx
    shl rax, 12                 ; fisico
    mov rdx, KERNEL_VMA
    add rdx, rax                ; virtuale nella finestra del kernel
    mov r8, PTE_P | PTE_W
    or r8, [nx_mask]
    mov r9, _text_start
    cmp rdx, r9
    jb .set
    mov r9, _rodata_start
    cmp rdx, r9
    jae .ro
    mov r8, PTE_P               ; codice: leggibile ed eseguibile
    jmp .set
.ro:
    mov r9, _data_start
    cmp rdx, r9
    jae .set
    mov r8, PTE_P               ; costanti: solo lettura
    or r8, [nx_mask]
.set:
    or rax, r8
    lea rdx, [r12 + rbx]
    mov [rdx + rcx*8], rax
    inc ecx
    cmp ecx, 512
    jne .pt
    call pmm_alloc_zero         ; PD della finestra del kernel
    test rax, rax
    jz .out
    mov r13, rax
    lea rdx, [r13 + rbx]
    mov rax, r12
    or rax, PTE_P | PTE_W
    mov [rdx], rax
    mov ecx, 1
.pd:
    mov rax, rcx                ; il resto del GiB: dati RW-, pagine da 2 MiB
    shl rax, 21
    or rax, PTE_P | PTE_W | PTE_PS
    or rax, [nx_mask]
    mov [rdx + rcx*8], rax
    inc ecx
    cmp ecx, 512
    jne .pd
    mov rax, [kernel_cr3]       ; PML4[511] -> PDPT[510] = nuova PD
    add rax, rbx
    mov rax, [rax + 511*8]
    mov rcx, PHYS_MASK
    and rax, rcx
    add rax, rbx
    mov rdx, r13
    or rdx, PTE_P | PTE_W
    mov [rax + 510*8], rdx
    mov rax, [kernel_cr3]       ; PML4[256] -> PDPT -> PD del primo GiB: NX
    add rax, rbx
    mov rax, [rax + 256*8]
    mov rcx, PHYS_MASK
    and rax, rcx
    add rax, rbx
    mov rax, [rax]
    and rax, rcx
    add rax, rbx
    mov rdx, [nx_mask]
    mov ecx, 512
.nx:
    or [rax], rdx
    add rax, 8
    loop .nx
    mov rax, cr3
    mov cr3, rax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; ----------------------------------------------------------------------------
heap_init:
    ; PDPT dell'heap creato subito: ogni processo copia le voci 256-511 della
    ; PML4 del kernel all'avvio, quindi devono esistere tutte gia' adesso.
    call pmm_alloc_zero
    or rax, PTE_P | PTE_W
    mov rdx, [kernel_cr3]
    mov rcx, HHDM
    mov [rdx + rcx + ((HEAP_BASE >> 39) & 511) * 8], rax
    mov rax, HEAP_BASE
    mov [heap_brk], rax
    mov [heap_rover], rax
    mov [heap_mapped], rax
    mov qword [heap_in_use], 0
    ret

; kmalloc: rdi = byte richiesti -> rax = puntatore (allineato a 16) o 0
; (kmalloc e kfree si possono chiamare anche da un interrupt - lo fa la rete -
; percio' lavorano a interrupt disabilitati)
; kmalloc: rdi = byte -> rax = puntatore o 0. Prima le liste per misura
; esatta (O(1)), poi la scansione dell'heap.
kmalloc:
    pushfq
    cli
    test rdi, rdi
    jz .raw
    lea rax, [rdi + HDR + 15]
    and rax, -16
    cmp rax, KC_MAX
    ja .raw
    shr rax, 4
    mov rsi, [kc_lists + rax*8]
    test rsi, rsi
    jz .raw
    mov rdx, [rsi + HDR]        ; il prossimo della lista sta nel contenuto
    mov [kc_lists + rax*8], rdx
    mov rax, MAGIC_USED
    mov [rsi + 8], rax
    mov rax, [rsi]
    add [heap_in_use], rax
    sub [kc_bytes], rax
    lea rax, [rsi + HDR]
    popfq
    ret
.raw:
    call kmalloc_raw
    popfq
    ret

; kmalloc_raw: next-fit. Si cerca dal rover (l'ultimo blocco preso) alla fine;
; dall'inizio al rover solo se da quando un giro completo e' fallito si e'
; liberato abbastanza, altrimenti l'heap cresce. Con la cache dei blocchi piena
; (decine di migliaia di blocchi) partire sempre da HEAP_BASE costava quasi
; tutto il tempo di un avvio di Firefox. Un giro completo si fa comunque prima
; di arrendersi al limite dell'heap.
kmalloc_raw:
    test rdi, rdi
    jz .fail
    cmp rdi, HEAP_MAX
    ja .fail
    add rdi, HDR + 15
    and rdi, -16                ; rdi = dimensione del blocco
    mov qword [walk_max], 0
    mov rsi, [heap_rover]
    cmp rsi, [heap_brk]
    jbe .r
    mov rsi, [heap_brk]
.r:
    mov rax, [heap_brk]
    mov [walk_end], rax
    push rsi
    xor r10d, r10d              ; blocco libero finale, se c'è
    call heap_scan
    pop r9
    test rax, rax
    jnz .got
    mov rax, HEAP_BASE
    cmp r9, rax
    je .full                    ; partito dall'inizio: giro completo
    mov rax, [heap_maxfree]
    add rax, [heap_freed]
    cmp rdi, rax
    ja .grow                    ; prima del rover non c'e' posto, quasi certo
    push r10
    mov [walk_end], r9
    mov rsi, HEAP_BASE
    xor r10d, r10d
    call heap_scan
    pop rcx
    test r10, r10               ; unito a quello in coda: vale il nuovo
    jnz .tail
    mov r10, rcx
.tail:
    test rax, rax
    jnz .got
.full:
    mov rax, [walk_max]
    mov [heap_maxfree], rax
    mov qword [heap_freed], 0
    jmp .grow
.got:
    mov rsi, rax
    mov rax, [rsi]
.take:
    call heap_fill              ; le pagine restituite da heap_release tornano
    jc .fail
    mov rcx, rax
    sub rcx, rdi
    cmp rcx, 32
    jb .mark
    mov [rsi], rdi              ; dividi: il resto torna libero
    lea r8, [rsi + rdi]
    mov [r8], rcx
    mov r9, MAGIC_FREE
    mov [r8 + 8], r9
.mark:
    mov r9, MAGIC_USED
    mov [rsi + 8], r9
    mov [heap_rover], rsi
    mov rax, [rsi]
    add [heap_in_use], rax
    lea rax, [rsi + HDR]
    ret

.grow:
    mov rsi, [heap_brk]         ; in fondo...
    test r10, r10               ; ...o nel blocco libero in coda, se c'è
    jz .append
    mov rsi, r10
.append:
    lea r8, [rsi + rdi]
    mov rax, HEAP_BASE + HEAP_MAX
    cmp r8, rax
    ja .last
.map:
    cmp [heap_mapped], r8
    jae .mapped
    push rsi
    push rdi
    push r8
    call pmm_alloc
    test rax, rax
    jz .nomem
    mov rsi, rax
    mov rdi, [heap_mapped]
    mov edx, PTE_W
    call vmm_map
    test rax, rax
    jnz .nomem
    add qword [heap_mapped], PAGE_SIZE
    pop r8
    pop rdi
    pop rsi
    jmp .map
.mapped:
    call heap_fill              ; il libero in coda puo' avere buchi
    jc .fail
    mov [heap_brk], r8
    mov [rsi], rdi
    jmp .mark
.nomem:
    pop r8
    pop rdi
    pop rsi
.fail:
    xor eax, eax
    ret
.last:                          ; heap al limite: un giro completo, senza stime
    mov rax, [heap_brk]
    mov [walk_end], rax
    mov rsi, HEAP_BASE
    xor r10d, r10d
    call heap_scan
    test rax, rax
    jz .fail
    mov rsi, rax
    mov rax, [rsi]
    jmp .take

; heap_scan: rsi = primo blocco, [walk_end] = limite, rdi = dimensione ->
; rax = blocco libero che basta (0 = nessuno); r10 = libero in coda, se
; raggiunto; [walk_max] = il libero piu' grande visto. Unisce i liberi vicini.
heap_scan:
.walk:
    cmp rsi, [walk_end]
    jae .none
    mov rax, [rsi + 8]
    mov r9, MAGIC_USED
    cmp rax, r9
    je .next
    mov r9, MAGIC_CACHED        ; in una lista per misura: occupato per l'heap
    cmp rax, r9
    je .next
    mov r9, MAGIC_FREE
    cmp rax, r9
    jne .corrupt
.coalesce:                      ; unisci i liberi che seguono
    mov r8, rsi
    add r8, [rsi]
    cmp r8, [heap_brk]
    jae .fit
    cmp [r8 + 8], r9
    jne .fit
    cmp r8, [heap_rover]        ; il rover non resta dentro un blocco unito
    jne .nr
    mov [heap_rover], rsi
.nr:
    mov rax, [r8]
    add [rsi], rax
    mov qword [r8 + 8], 0
    jmp .coalesce
.fit:
    mov rax, [rsi]
    cmp rax, [walk_max]
    jbe .m
    mov [walk_max], rax
.m:
    cmp rax, rdi
    jae .found
    lea r8, [rsi + rax]
    cmp r8, [heap_brk]
    jne .next
    mov r10, rsi                ; libero ma piccolo, ed è l'ultimo
.next:
    add rsi, [rsi]
    jmp .walk
.found:
    mov rax, rsi
    ret
.none:
    xor eax, eax
    ret

.corrupt:
    mov rdi, rsi
    mov rsi, msg_corrupt
    push rdi
    call puts
    pop rdi
    call put_hex
.hang:
    cli
    hlt
    jmp .hang

; kfree: rdi = puntatore restituito da kmalloc (0 è ammesso e ignorato)
kfree:
    pushfq
    cli
    test rdi, rdi
    jz .raw
    lea rsi, [rdi - HDR]        ; un blocco valido e piccolo va nella lista
    mov rax, HEAP_BASE          ; della sua misura (i controlli veri e i
    cmp rsi, rax                ; messaggi d'errore restano in kfree_raw)
    jb .raw
    cmp rsi, [heap_brk]
    jae .raw
    mov rax, MAGIC_USED
    cmp [rsi + 8], rax
    jne .raw
    mov rax, [rsi]
    cmp rax, KC_MAX
    ja .raw
    mov rdx, [kc_bytes]
    add rdx, rax
    cmp rdx, KC_LIMIT
    ja .raw
    mov [kc_bytes], rdx
    sub [heap_in_use], rax
    mov rdx, MAGIC_CACHED
    mov [rsi + 8], rdx
    shr rax, 4
    mov rdx, [kc_lists + rax*8]
    mov [rsi + HDR], rdx
    mov [kc_lists + rax*8], rsi
    popfq
    ret
.raw:
    call kfree_raw
    popfq
    ret

kfree_raw:
    test rdi, rdi
    jz .done
    lea rsi, [rdi - HDR]
    mov rax, HEAP_BASE
    cmp rsi, rax
    jb .bad
    cmp rsi, [heap_brk]
    jae .bad
    mov rax, MAGIC_USED
    cmp [rsi + 8], rax
    jne .bad
    mov rax, [rsi]
    sub [heap_in_use], rax
    add [heap_freed], rax
    mov qword [trim_pending], 1
    mov rdx, MAGIC_FREE
    mov [rsi + 8], rdx
    push rax
    push rsi
    call heap_release
    pop rsi
    pop rax
    add rax, rsi
    cmp rax, [heap_brk]         ; era l'ultimo blocco? restituisci le pagine
    je heap_trim
.done:
    ret
.bad:
    push rdi
    mov rsi, msg_badfree
    call puts
    pop rdi
    call put_hex
    mov rsi, msg_nl
    jmp puts

; heap_release: rsi = blocco appena liberato, rax = dimensione -> le pagine
; tutte interne tornano al pmm (restano mappate quella dell'intestazione e
; quella dove comincia il blocco dopo). Senza, un blocco grande liberato in
; mezzo all'heap (la coda da 256 KiB di un programma Wayland) teneva la sua
; RAM per sempre: heap_trim restituisce solo la coda.
heap_release:
    cmp rax, 3 * PAGE_SIZE
    jb .ret
    push rbx
    push r12
    push rcx
    push rdx
    push rdi
    push r8
    push r9
    push r10
    lea rbx, [rsi + HDR + PAGE_SIZE - 1]
    and rbx, -PAGE_SIZE
    lea r12, [rsi + rax]
    and r12, -PAGE_SIZE
.l:
    cmp rbx, r12
    jae .out
    mov rdi, rbx
    call vmm_unmap
    test rax, rax
    jz .n
    mov rdi, rax
    call pmm_free
.n:
    add rbx, PAGE_SIZE
    jmp .l
.out:
    pop r10
    pop r9
    pop r8
    pop rdi
    pop rdx
    pop rcx
    pop r12
    pop rbx
.ret:
    ret

; heap_fill: rsi = blocco, rdi = dimensione che si sta per usare -> le pagine
; di [rsi, rsi + rdi + HDR) mancanti si mappano di nuovo (l'HDR in piu': il
; resto di una divisione comincia li'). CF = 1 senza memoria. Non tocca i
; registri.
heap_fill:
    push rax
    push rcx
    push rdx
    push rsi
    push rdi
    push r8
    push r9
    push r10
    push rbx
    push r12
    mov rbx, rsi
    and rbx, -PAGE_SIZE
    lea r12, [rsi + rdi + HDR]
.l:
    cmp rbx, r12
    jae .ok
    mov rdi, rbx
    call vmm_pte
    test rax, rax
    jz .map
    test byte [rax], PTE_P
    jnz .n
.map:
    call pmm_alloc
    test rax, rax
    jz .fail
    mov rsi, rax
    mov rdi, rbx
    mov edx, PTE_W
    call vmm_map
    test rax, rax
    jnz .fail
.n:
    add rbx, PAGE_SIZE
    jmp .l
.ok:
    clc
    jmp .out
.fail:
    stc
.out:
    pop r12
    pop rbx
    pop r10
    pop r9
    pop r8
    pop rdi
    pop rsi
    pop rdx
    pop rcx
    pop rax
    ret

; kc_idle: dal ciclo idle, al massimo ogni 200 ms:
; i blocchi delle liste per misura tornano all'heap (e le pagine grandi al
; pmm). Sotto carico le liste evitano la ricerca; a CPU ferma sarebbero solo
; RAM trattenuta (fino a KC_LIMIT). Non tocca i registri.
kc_idle:
    cmp qword [kc_bytes], 0
    jne .go
    cmp qword [trim_pending], 0
    je .ret
.go:
    pushfq
    cli
    push rax
    mov rax, [ticks]
    sub rax, [kc_last]
    cmp rax, 20
    jb .early
    mov rax, [ticks]
    mov [kc_last], rax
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
    mov r12d, 256               ; blocchi per volta: interrupt spenti poco
    xor ebx, ebx
.c:
    cmp rbx, KC_MAX / 16 + 1
    jae .done
    mov rsi, [kc_lists + rbx*8]
    test rsi, rsi
    jz .nc
    dec r12d
    js .part
    mov rax, [rsi + HDR]
    mov [kc_lists + rbx*8], rax
    mov rax, MAGIC_USED         ; di nuovo "in uso", poi kfree_raw normale
    mov [rsi + 8], rax
    mov rax, [rsi]
    add [heap_in_use], rax
    sub [kc_bytes], rax
    lea rdi, [rsi + HDR]
    call kfree_raw
    jmp .c
.nc:
    inc rbx
    jmp .c
.done:
    mov qword [trim_pending], 0
    mov rax, [heap_brk]         ; anche i liberi prima della coda, ma solo se
    mov rcx, HEAP_BASE          ; l'heap e' piccolo: scorrerlo tutto a
    sub rax, rcx                ; interrupt spenti (Firefox: 90 MB) fa perdere i
    cmp rax, TRIM_FULL_MAX      ; byte del mouse e del resto
    ja .part
    call heap_trim_full
.part:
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
.early:
    pop rax
    popfq
.ret:
    ret

; heap_trim_full: abbassa heap_brk alla fine dell'ultimo blocco in uso (scorre
; tutto l'heap: solo dal ciclo idle) e restituisce le pagine sopra
heap_trim_full:
    push rbx
    mov rsi, HEAP_BASE
    mov rbx, rsi                ; nuova fine
    mov r9, MAGIC_USED
.walk:
    cmp rsi, [heap_brk]
    jae .found
    mov rax, [rsi]
    cmp [rsi + 8], r9
    je .used
    mov r10, MAGIC_CACHED
    cmp [rsi + 8], r10
    jne .skip
.used:
    lea rbx, [rsi + rax]
.skip:
    add rsi, rax
    jmp .walk
.found:
    jmp heap_trim.found

; ----------------------------------------------------------------------------
; heap_trim: rsi = blocco libero che finisce a heap_brk -> heap_brk scende al
; suo inizio e le pagine sopra tornano al pmm. Niente scansione dell'heap: i
; liberi subito prima restano un libero in coda, che kmalloc riusa per primo.
heap_trim:
    push rbx
    mov rbx, rsi
.found:
    mov [heap_brk], rbx
    add rbx, PAGE_SIZE - 1
    and rbx, -PAGE_SIZE
.release:
    cmp [heap_mapped], rbx
    jbe .done
    sub qword [heap_mapped], PAGE_SIZE
    mov rdi, [heap_mapped]
    call vmm_unmap
    test rax, rax
    jz .release
    mov rdi, rax
    call pmm_free
    jmp .release
.done:
    pop rbx
    ret

; ----------------------------------------------------------------------------
; vmm_unmap: rdi = virtuale. Toglie la pagina da 4 KiB, rax = fisico (0 se
; non era mappata). Le tabelle intermedie restano: verranno riusate.
vmm_unmap:
    mov rdx, cr3
    and rdx, ~0xFFF
    mov ecx, 39
    mov r9, PHYS_MASK
.level:
    mov rax, rdi
    shr rax, cl
    and eax, 511
    mov r8, HHDM
    add r8, rdx
    lea r8, [r8 + rax*8]
    mov rax, [r8]
    cmp ecx, 12
    je .leaf
    test al, PTE_P
    jz .none
    test al, PTE_PS
    jnz .none                   ; pagina grande: non e' compito di vmm_unmap
    mov rdx, rax
    and rdx, r9
    sub ecx, 9
    jmp .level
.leaf:
    mov qword [r8], 0           ; anche una pagina pigra mai usata sparisce
    test al, PTE_P
    jz .none
    invlpg [rdi]
    and rax, r9
    ret
.none:
    xor eax, eax
    ret

; ----------------------------------------------------------------------------
; vmm_lookup: rdi = virtuale -> rax = fisico della pagina da 4 KiB (0 se assente)
vmm_lookup:
    mov rdx, cr3
    and rdx, ~0xFFF
    mov ecx, 39
    mov r9, PHYS_MASK
.level:
    mov rax, rdi
    shr rax, cl
    and eax, 511
    mov r8, HHDM
    add r8, rdx
    mov rax, [r8 + rax*8]
    test al, PTE_P
    jz .none
    cmp ecx, 12
    je .leaf
    test al, PTE_PS
    jnz .none
    mov rdx, rax
    and rdx, r9
    sub ecx, 9
    jmp .level
.leaf:
    and rax, r9
    ret
.none:
    xor eax, eax
    ret

; ============================================================================
;  Comandi della shell: mem, free, memtest
; ============================================================================
section .rodata
t_title:    db "Mappa della memoria fisica (dal bootloader):", 10, 0
t_dash:     db " - ", 0
t_ram:      db "RAM", 10, 0
t_res:      db "riservata", 10, 0
t_acpi:     db "ACPI (recuperabile)", 10, 0
t_nvs:      db "ACPI NVS", 10, 0
t_badram:   db "difettosa", 10, 0
t_kib:      db " KiB  ", 0
t_mib:      db " MiB  ", 0
t_sum1:     db "RAM utilizzabile: ", 0
t_sum2:     db " MiB (", 0
t_sum3:     db " frame da 4 KiB, ", 0
t_sum4:     db " al kernel)", 10, 0
align 8
type_names: dq t_res, t_ram, t_res, t_acpi, t_nvs, t_badram

f_head:     db "             totale     usata    libera", 10, 0
f_mem:      db "Mem (KiB):", 0
f_heap1:    db "Heap kernel: ", 0
f_heap2:    db " byte in uso, ", 0
f_heap3:    db " KiB mappati", 10, 0

m_pmm1:     db "[pmm] alloco tutta la RAM libera...", 10, 0
m_pmm2:     db "[pmm] ", 0
m_pmm3:     db " frame (", 0
m_pmm4:     db " MiB) tutti distinti e scrivibili, poi liberati", 10, 0
m_heap1:    db "[heap] 256 blocchi da 1-4000 byte: scritti, verificati, liberati e riusati", 10, 0
m_heap2:    db "[heap] blocco da 8 MiB: liberato e riottenuto allo stesso indirizzo", 10, 0
m_ok:       db "memtest: OK", 10, 0
m_err:      db "memtest: ERRORE ", 0
e_count:    db "(conteggio frame)", 10, 0
e_chain:    db "(frame sovrascritto o duplicato)", 10, 0
e_heap:     db "(contenuto di un blocco dell'heap)", 10, 0
e_nomem:    db "(kmalloc ha restituito 0)", 10, 0
e_leak:     db "(l'heap non torna allo stato iniziale)", 10, 0
e_reuse:    db "(blocco grande non riutilizzato)", 10, 0

section .text
global cmd_mem, cmd_free, cmd_memtest

; ----------------------------------------------------------------------------
cmd_mem:
    push rbx
    push r12
    mov rsi, t_title
    call puts
    xor ebx, ebx
.row:
    cmp rbx, [mmap_count]
    jae .summary
    imul r12, rbx, 24
    add r12, mmap_table
    mov edi, ' '
    call putc
    mov edi, ' '
    call putc
    mov rdi, [r12]
    call put_hex
    mov rsi, t_dash
    call puts
    mov rdi, [r12]
    add rdi, [r12 + 8]
    dec rdi
    call put_hex
    mov rdi, [r12 + 8]
    cmp rdi, 1 << 20
    jb .kib
    shr rdi, 20
    mov esi, 7
    call put_dec_w
    mov rsi, t_mib
    call puts
    jmp .type
.kib:
    shr rdi, 10
    mov esi, 7
    call put_dec_w
    mov rsi, t_kib
    call puts
.type:
    mov rax, [r12 + 16]
    cmp rax, 5
    jbe .tn
    xor eax, eax
.tn:
    mov rsi, [type_names + rax*8]
    call puts
    inc rbx
    jmp .row
.summary:
    mov rsi, t_sum1
    call puts
    mov rdi, [pmm_usable_frames]
    shr rdi, 8
    call put_dec
    mov rsi, t_sum2
    call puts
    mov rdi, [pmm_usable_frames]
    call put_dec
    mov rsi, t_sum3
    call puts
    mov rdi, [pmm_reserved_frames]
    call put_dec
    mov rsi, t_sum4
    call puts
    pop r12
    pop rbx
    ret

; ----------------------------------------------------------------------------
cmd_free:
    mov rsi, f_head
    call puts
    mov rsi, f_mem
    call puts
    mov rdi, [pmm_usable_frames]
    shl rdi, 2
    mov esi, 10
    call put_dec_w
    mov rdi, [pmm_usable_frames]
    sub rdi, [pmm_free_frames]
    shl rdi, 2
    mov esi, 10
    call put_dec_w
    mov rdi, [pmm_free_frames]
    shl rdi, 2
    mov esi, 10
    call put_dec_w
    mov edi, 10
    call putc
    mov rsi, f_heap1
    call puts
    mov rdi, [heap_in_use]
    call put_dec
    mov rsi, f_heap2
    call puts
    mov rdi, [heap_mapped]
    mov rax, HEAP_BASE
    sub rdi, rax
    shr rdi, 10
    call put_dec
    mov rsi, f_heap3
    jmp puts

; ----------------------------------------------------------------------------
; cmd_memtest: verifica pmm e heap. Stampa OK o il primo errore.
MT_N equ 256

cmd_memtest:
    push rbx
    push r12
    push r13
    push r14
    push r15

    ; === pmm: alloca ogni frame libero, li concatena scrivendo in ognuno ===
    mov rsi, m_pmm1
    call puts
    mov r15, [pmm_free_frames]  ; liberi all'inizio
    xor ebx, ebx                ; testa della catena (fisico)
    xor r12d, r12d              ; frame allocati
.p_alloc:
    call pmm_alloc
    test rax, rax
    jz .p_check
    mov rdx, HHDM
    add rdx, rax
    mov [rdx], rbx              ; [0] = frame precedente
    mov [rdx + 8], rax          ; [8] = se stesso
    mov rbx, rax
    inc r12
    jmp .p_alloc
.p_check:
    mov rsi, e_count
    cmp r12, r15
    jne .fail
    cmp qword [pmm_free_frames], 0
    jne .fail
    ; ripercorri la catena: ogni frame deve contenere ancora se stesso
    xor r13d, r13d
.p_walk:
    test rbx, rbx
    jz .p_walked
    mov rdx, HHDM
    add rdx, rbx
    mov rsi, e_chain
    cmp [rdx + 8], rbx
    jne .fail
    mov r14, [rdx]
    mov rdi, rbx
    call pmm_free
    mov rbx, r14
    inc r13
    cmp r13, r12
    ja .fail                    ; catena più lunga del previsto: c'è un ciclo
    jmp .p_walk
.p_walked:
    mov rsi, e_chain
    cmp r13, r12
    jne .fail
    mov rsi, e_count
    cmp [pmm_free_frames], r15
    jne .fail
    mov rsi, m_pmm2
    call puts
    mov rdi, r12
    call put_dec
    mov rsi, m_pmm3
    call puts
    mov rdi, r12
    shr rdi, 8
    call put_dec
    mov rsi, m_pmm4
    call puts

    ; === heap: 256 blocchi di dimensioni varie ===
    mov rsi, m_heap1
    call puts
    mov r15, [heap_in_use]
    mov edi, MT_N * 8
    call kmalloc
    mov rsi, e_nomem
    test rax, rax
    jz .fail
    mov [mt_ptrs], rax
    xor ebx, ebx
.h_alloc:                       ; blocco i: (i*997 mod 4000)+1 byte, pieno di i
    mov edi, ebx
    call mt_alloc_fill
    mov rsi, e_nomem
    test rax, rax
    jz .fail
    inc ebx
    cmp ebx, MT_N
    jne .h_alloc
    call mt_verify_all
    jc .fail
    xor ebx, ebx                ; libera i dispari
.h_free_odd:
    mov rax, [mt_ptrs]
    mov rdi, [rax + rbx*8 + 8]
    call kfree
    add ebx, 2
    cmp ebx, MT_N
    jne .h_free_odd
    mov ebx, 1                  ; e li rialloca (riuso dei buchi)
.h_realloc:
    mov edi, ebx
    call mt_alloc_fill
    mov rsi, e_nomem
    test rax, rax
    jz .fail
    add ebx, 2
    cmp ebx, MT_N + 1
    jne .h_realloc
    call mt_verify_all
    jc .fail
    xor ebx, ebx
.h_free_all:
    mov rax, [mt_ptrs]
    mov rdi, [rax + rbx*8]
    call kfree
    inc ebx
    cmp ebx, MT_N
    jne .h_free_all
    mov rdi, [mt_ptrs]
    call kfree
    mov rsi, e_leak
    cmp [heap_in_use], r15
    jne .fail

    ; === blocco grande: dopo kfree deve tornare lo stesso indirizzo ===
    mov rsi, m_heap2
    call puts
    mov edi, 8 << 20
    call kmalloc
    mov rsi, e_nomem
    test rax, rax
    jz .fail
    mov r12, rax
    mov byte [rax], 0xAA
    mov byte [rax + (8 << 20) - 1], 0x55
    mov rdi, rax
    call kfree
    mov edi, 8 << 20
    call kmalloc
    mov r13, rax
    mov rdi, rax
    call kfree
    mov rsi, e_reuse
    cmp r13, r12
    jne .fail
    mov rsi, e_leak
    cmp [heap_in_use], r15
    jne .fail

    mov rsi, m_ok
    call puts
    jmp .out
.fail:
    push rsi
    mov rsi, m_err
    call puts
    pop rsi
    call puts
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; mt_alloc_fill: edi = i. Alloca il blocco i, lo riempie col byte i.
mt_alloc_fill:
    push rbx
    mov ebx, edi
    call mt_size
    mov rdi, rax
    push rax
    call kmalloc
    pop rcx
    test rax, rax
    jz .out
    mov rdx, [mt_ptrs]
    mov [rdx + rbx*8], rax
    mov rdi, rax
    mov eax, ebx
    rep stosb
    mov rax, [rdx + rbx*8]
.out:
    pop rbx
    ret

; mt_size: edi = i -> rax = (i*997 mod 4000) + 1
mt_size:
    imul eax, edi, 997
    xor edx, edx
    mov ecx, 4000
    div ecx
    lea eax, [edx + 1]
    ret

; mt_verify_all: CF=1 e rsi = messaggio se un blocco non contiene il suo byte
mt_verify_all:
    push rbx
    xor ebx, ebx
.blk:
    mov edi, ebx
    call mt_size
    mov rcx, rax
    mov rdx, [mt_ptrs]
    mov rdi, [rdx + rbx*8]
    mov eax, ebx
    repe scasb
    jne .bad
    inc ebx
    cmp ebx, MT_N
    jne .blk
    clc
    pop rbx
    ret
.bad:
    mov rsi, e_heap
    stc
    pop rbx
    ret
