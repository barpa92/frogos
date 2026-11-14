; =============================================================================
;  Frog OS - cpu.asm
;  Configurazione della CPU per eseguire codice utente:
;    - GDT definitiva: segmenti kernel e utente (ring 3) + TSS
;    - TSS: stack del kernel usato quando un interrupt arriva dal ring 3,
;      e uno stack separato (IST1) per il double fault
;    - SSE abilitata (glibc la usa ovunque: senza, ogni programma fa #UD)
;    - istruzione syscall: MSR EFER.SCE, STAR, LSTAR, FMASK
; =============================================================================
bits 64

extern syscall_entry

KERNEL_CS   equ 0x08
KERNEL_DS   equ 0x10
USER_DS     equ 0x18 | 3
USER_CS     equ 0x20 | 3
TSS_SEL     equ 0x28

MSR_EFER    equ 0xC0000080
MSR_STAR    equ 0xC0000081
MSR_LSTAR   equ 0xC0000082
MSR_FMASK   equ 0xC0000084

section .data
align 16
; L'ordine kernel CS, kernel DS, user DS, user CS e' imposto da syscall/sysret:
; syscall carica CS = STAR[47:32], SS = +8; sysret carica SS = STAR[63:48]+8,
; CS = STAR[63:48]+16 (con RPL 3).
gdt64:
    dq 0
    dq (1<<43) | (1<<44) | (1<<47) | (1<<53)                ; 0x08 codice kernel
    dq (1<<41) | (1<<44) | (1<<47)                          ; 0x10 dati kernel
    dq (1<<41) | (1<<44) | (3<<45) | (1<<47)                ; 0x18 dati utente
    dq (1<<43) | (1<<44) | (3<<45) | (1<<47) | (1<<53)      ; 0x20 codice utente
    dq 0, 0                                                 ; 0x28 TSS (16 byte)
gdt64_end:
gdt64_ptr:
    dw gdt64_end - gdt64 - 1
    dq gdt64

align 16
tss:
    dd 0
global tss_rsp0
tss_rsp0:   dq 0
    dq 0, 0                     ; rsp1, rsp2
    dq 0
tss_ist1:   dq 0
    times 6 dq 0                ; ist2..ist7
    dq 0
    dw 0
    dw 104                      ; nessuna bitmap delle porte I/O
TSS_SIZE equ $ - tss

mxcsr_default: dd 0x1F80        ; tutte le eccezioni SSE mascherate
global nx_mask, cpu_smep, cpu_smap
nx_mask:    dq 0                ; 1 << 63 se la CPU ha NX (pagine non eseguibili)
cpu_smep:   db 0
cpu_smap:   db 0

section .bss
align 16
global kstack_top
kstack:         resb 16384      ; stack del kernel per syscall e interrupt dal ring 3
kstack_top:
df_stack:       resb 4096
df_stack_top:

section .text
global cpu_init

cpu_init:
    ; --- descrittore della TSS (64 bit, occupa due voci) ---------------------
    mov rax, tss
    mov rdx, TSS_SIZE - 1               ; limite
    mov rcx, rax
    and rcx, 0xFFFFFF
    shl rcx, 16
    or rdx, rcx                         ; base 0..23
    mov rcx, 0x89                       ; presente, TSS a 64 bit disponibile
    shl rcx, 40
    or rdx, rcx
    mov rcx, rax
    shr rcx, 24
    and rcx, 0xFF
    shl rcx, 56
    or rdx, rcx                         ; base 24..31
    mov [gdt64 + TSS_SEL], rdx
    shr rax, 32
    mov [gdt64 + TSS_SEL + 8], rax      ; base 32..63

    mov rax, kstack_top
    mov [tss_rsp0], rax
    mov rax, df_stack_top
    mov [tss_ist1], rax

    lgdt [gdt64_ptr]
    mov ax, KERNEL_DS
    mov ds, ax
    mov es, ax
    mov ss, ax
    xor eax, eax
    mov fs, ax
    mov gs, ax
    lea rax, [rel .cs_reloaded]         ; ricarica CS con un ritorno "lontano"
    push KERNEL_CS
    push rax
    o64 retf
.cs_reloaded:
    mov ax, TSS_SEL
    ltr ax

    ; --- FPU e SSE -----------------------------------------------------------
    mov rax, cr0
    and rax, ~(1 << 2)                  ; EM = 0: niente emulazione
    or rax, 1 << 1                      ; MP = 1
    mov cr0, rax
    mov rax, cr4
    or rax, (1 << 9) | (1 << 10)        ; OSFXSR, OSXMMEXCPT
    mov cr4, rax
    fninit
    ldmxcsr [mxcsr_default]

    ; --- syscall/sysret ------------------------------------------------------
    mov eax, 0x80000001                 ; NX: pagine non eseguibili
    push rbx
    cpuid
    pop rbx
    mov ecx, MSR_EFER
    test edx, 1 << 20
    jz .no_nx
    rdmsr
    or eax, 1 << 11                     ; EFER.NXE
    wrmsr
    mov rax, 1 << 63
    mov [nx_mask], rax
.no_nx:
    xor ecx, ecx                        ; SMEP: il kernel non esegue mai
    mov eax, 7                          ; codice delle pagine utente
    push rbx
    cpuid
    mov r8d, ebx
    pop rbx
    test r8d, 1 << 7
    jz .no_smep
    mov rax, cr4
    or rax, 1 << 20
    mov cr4, rax
    mov byte [cpu_smep], 1
.no_smep:
    test r8d, 1 << 20                   ; SMAP: il kernel tocca la memoria
    jz .no_smap                         ; utente solo tra stac e clac
    mov rax, cr4
    or rax, 1 << 21
    mov cr4, rax
    mov byte [cpu_smap], 1
.no_smap:
    mov ecx, MSR_EFER
    rdmsr
    or eax, 1                           ; SCE
    wrmsr
    mov ecx, MSR_STAR
    xor eax, eax
    ; sysret: base 0x10 gia' con RPL 3 (0x13: SS = 0x1B, CS = 0x23), come fa Linux. Le CPU AMD
    ; caricano SS = STAR[63:48] + 8 senza forzare l'RPL: con 0x10 il codice utente girava con
    ; SS = 0x18 e il primo iretq verso di lui dava #GP (con KVM; TCG imita Intel e non se ne accorge).
    mov edx, ((KERNEL_DS | 3) << 16) | KERNEL_CS   ; syscall: 0x08
    wrmsr
    mov ecx, MSR_LSTAR
    mov rax, syscall_entry
    mov rdx, rax
    shr rdx, 32
    wrmsr
    mov ecx, MSR_FMASK
    mov eax, 0x47700                    ; TF, IF, DF, NT, AC azzerati all'ingresso
    xor edx, edx
    wrmsr
    ret
