; =============================================================================
;  Frog OS - boot.asm
;  Entry point Multiboot (32 bit) -> paging -> long mode -> metà alta.
;
;  Spazio di indirizzamento finale (come Linux x86-64):
;    0x0000000000000000 - 0x00007FFFFFFFFFFF   metà bassa: processi utente
;    0xFFFF800000000000 - ...                  mappa diretta di tutta la RAM
;    0xFFFFC00000000000 - ...                  heap del kernel
;    0xFFFFFFFF80000000 - ...                  immagine del kernel
; =============================================================================

MB_MAGIC    equ 0x1BADB002
MB_FLAGS    equ 0x00010003      ; bit0 allinea, bit1 memoria, bit16 a.out kludge
MB_CHECKSUM equ -(MB_MAGIC + MB_FLAGS)

KERNEL_VMA  equ 0xFFFFFFFF80000000
HHDM        equ 0xFFFF800000000000

extern _load_end_phys, _bss_end_phys

; ----------------------------------------------------------------------------
section .multiboot progbits alloc noexec nowrite align=4
mb_header:
    dd MB_MAGIC
    dd MB_FLAGS
    dd MB_CHECKSUM
    dd mb_header                ; header_addr
    dd mb_header                ; load_addr: il file inizia con questo header
    dd _load_end_phys           ; fine dei dati da caricare
    dd _bss_end_phys            ; fine della .bss (azzerata dal bootloader)
    dd _start                   ; entry point

; ----------------------------------------------------------------------------
section .boot.bss nobits alloc noexec write align=4096
pml4:           resb 4096
pdpt_low:       resb 4096       ; identità temporanea, solo per il salto
pdpt_hhdm:      resb 4096       ; mappa diretta (estesa poi da memory.asm)
pdpt_kernel:    resb 4096       ; -2 GiB
pd_first_gib:   resb 4096       ; primo GiB fisico in pagine da 2 MiB
boot_stack:     resb 4096
boot_stack_top:

section .boot.data progbits alloc noexec write align=8
gdt_boot:
    dq 0
    dq (1<<43) | (1<<44) | (1<<47) | (1<<53)
    dq (1<<41) | (1<<44) | (1<<47)
gdt_boot_ptr:
    dw $ - gdt_boot - 1
    dq gdt_boot
err_no_lm:  db "Frog: questa CPU non supporta i 64 bit (long mode).", 0

; ============================================================================
section .boot.text progbits alloc exec nowrite align=16
bits 32
global _start
_start:
    cli
    mov esp, boot_stack_top
    mov edi, ebx                ; info Multiboot (fisico): resta in edi
    mov esi, eax                ; magic: resta in esi

    mov eax, 0x80000000
    cpuid
    cmp eax, 0x80000001
    jb .no_long_mode
    mov eax, 0x80000001
    cpuid
    test edx, 1 << 29
    jz .no_long_mode

    ; --- pd_first_gib: 512 pagine da 2 MiB = fisico 0..1 GiB -----------------
    xor ecx, ecx
.map_pd:
    mov eax, ecx
    shl eax, 21
    or eax, 0x83                ; presente | scrivibile | pagina grande
    mov [pd_first_gib + ecx*8], eax
    inc ecx
    cmp ecx, 512
    jne .map_pd

    ; --- lo stesso GiB visto da tre finestre ---------------------------------
    mov eax, pd_first_gib + 3
    mov [pdpt_low], eax                 ; 0x0000000000000000
    mov [pdpt_hhdm], eax                ; 0xFFFF800000000000
    mov [pdpt_kernel + 510*8], eax      ; 0xFFFFFFFF80000000
    mov dword [pml4], pdpt_low + 3
    mov dword [pml4 + 256*8], pdpt_hhdm + 3
    mov dword [pml4 + 511*8], pdpt_kernel + 3

    mov eax, pml4
    mov cr3, eax
    mov eax, cr4
    or eax, 1 << 5              ; PAE
    mov cr4, eax
    mov ecx, 0xC0000080         ; EFER
    rdmsr
    or eax, 1 << 8              ; LME
    wrmsr
    mov eax, cr0
    or eax, (1 << 31) | (1 << 16)   ; PG + WP (il kernel rispetta le pagine read-only)
    mov cr0, eax

    lgdt [gdt_boot_ptr]
    jmp 0x08:long_mode_low

.no_long_mode:
    mov esi, err_no_lm
    mov edi, 0xB8000
.err_loop:
    lodsb
    test al, al
    jz .hang32
    mov ah, 0x4F
    stosw
    jmp .err_loop
.hang32:
    hlt
    jmp .hang32

bits 64
long_mode_low:
    mov rax, higher_half        ; indirizzo assoluto a 64 bit
    jmp rax

; ============================================================================
section .bss
align 16
stack_bottom:   resb 16384
stack_top:

section .data
global mb_info_ptr, mb_magic
mb_info_ptr:    dq 0            ; indirizzo virtuale (mappa diretta)
mb_magic:       dq 0

; ----------------------------------------------------------------------------
section .text
extern gui_init
extern audio_init
extern virtnet_init, virtio_init, rtc_init, cpu_init, console_init, mem_init, idt_init, kbd_init, syscall_init, vfs_init, sched_init, shell_main

higher_half:
    mov rsp, stack_top
    push rdi
    push rsi
    call cpu_init               ; GDT definitiva (nella meta' alta), TSS, SSE, syscall
    pop rsi
    pop rdi

    mov rax, HHDM
    mov edi, edi
    add rdi, rax
    mov [mb_info_ptr], rdi
    mov [mb_magic], rsi

    ; --- via la mappa identità: la metà bassa è vuota da qui in poi ----------
    mov rax, cr3
    mov rdx, HHDM
    mov qword [rax + rdx], 0    ; pml4[0]
    mov cr3, rax                ; svuota il TLB

    call console_init
    call idt_init               ; prima le eccezioni: un errore dopo e' leggibile
    call mem_init
    call rtc_init               ; ora reale dall'orologio CMOS
    call syscall_init
    call vfs_init               ; l'initramfs diventa un filesystem in RAM
    call sched_init             ; la shell del kernel diventa il task 0
    call virtio_init            ; disco virtio-blk -> /dev/vda
    call virtnet_init           ; scheda di rete virtio-net -> eth0
    call audio_init             ; scheda audio AC97 -> /dev/dsp
    call kbd_init
    call gui_init               ; font e mouse per lo schermo grafico (gui.asm)
    sti
    call shell_main

.hang:
    cli
    hlt
    jmp .hang
