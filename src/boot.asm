; =============================================================================
;  Frog OS - boot.asm
;  Entry point Multiboot (32 bit) -> setup paging -> long mode (64 bit)
; =============================================================================

MB_MAGIC    equ 0x1BADB002
MB_FLAGS    equ 0x00000003          ; bit0: moduli allineati, bit1: info memoria
MB_CHECKSUM equ -(MB_MAGIC + MB_FLAGS)

CODE_SEG    equ 0x08
DATA_SEG    equ 0x10

; ----------------------------------------------------------------------------
section .multiboot
align 4
    dd MB_MAGIC
    dd MB_FLAGS
    dd MB_CHECKSUM

; ----------------------------------------------------------------------------
section .bss nobits alloc noexec write align=4096
pml4:           resb 4096
pdpt:           resb 4096
pd:             resb 4096
stack_bottom:   resb 16384
stack_top:

; ----------------------------------------------------------------------------
section .data
global mb_info_ptr, mb_magic
mb_info_ptr:    dq 0
mb_magic:       dq 0

; ----------------------------------------------------------------------------
section .rodata
align 8
gdt64:
    dq 0                                            ; descrittore nullo
    dq (1<<43) | (1<<44) | (1<<47) | (1<<53)        ; codice 64 bit, ring 0
    dq (1<<41) | (1<<44) | (1<<47)                  ; dati, ring 0
gdt64_ptr:
    dw $ - gdt64 - 1
    dq gdt64

err_no_lm:  db "Frog: questa CPU non supporta i 64 bit (long mode).", 0

; ============================================================================
section .text
bits 32
global _start
_start:
    cli
    mov esp, stack_top
    mov [mb_info_ptr], ebx
    mov [mb_magic], eax

    ; --- la CPU supporta il long mode? -------------------------------------
    mov eax, 0x80000000
    cpuid
    cmp eax, 0x80000001
    jb .no_long_mode
    mov eax, 0x80000001
    cpuid
    test edx, 1 << 29
    jz .no_long_mode

    ; --- tabelle di paging: identity map del primo GiB con pagine da 2 MiB ---
    mov eax, pdpt
    or eax, 0x03                ; presente + scrivibile
    mov [pml4], eax
    mov eax, pd
    or eax, 0x03
    mov [pdpt], eax

    xor ecx, ecx
.map_pd:
    mov eax, ecx
    shl eax, 21                 ; ecx * 2 MiB
    or eax, 0x83                ; presente + scrivibile + pagina grande
    mov [pd + ecx*8], eax
    inc ecx
    cmp ecx, 512
    jne .map_pd

    ; --- attiva PAE, long mode (EFER.LME) e paging ---------------------------
    mov eax, pml4
    mov cr3, eax

    mov eax, cr4
    or eax, 1 << 5              ; PAE
    mov cr4, eax

    mov ecx, 0xC0000080         ; MSR EFER
    rdmsr
    or eax, 1 << 8              ; LME
    wrmsr

    mov eax, cr0
    or eax, 1 << 31             ; PG
    mov cr0, eax

    lgdt [gdt64_ptr]
    jmp CODE_SEG:long_mode_entry

.no_long_mode:
    mov esi, err_no_lm
    mov edi, 0xB8000
.err_loop:
    lodsb
    test al, al
    jz .hang32
    mov ah, 0x4F                ; bianco su rosso
    stosw
    jmp .err_loop
.hang32:
    hlt
    jmp .hang32

; ============================================================================
bits 64
extern console_init, idt_init, kbd_init, shell_main

long_mode_entry:
    mov ax, DATA_SEG
    mov ds, ax
    mov es, ax
    mov ss, ax
    xor ax, ax
    mov fs, ax
    mov gs, ax
    mov rsp, stack_top

    call console_init
    call idt_init
    call kbd_init
    sti
    call shell_main

.hang:
    cli
    hlt
    jmp .hang
