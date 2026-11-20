; =============================================================================
;  Frog OS - process.asm
;    - initramfs: archivio cpio "newc" (lo stesso formato di Linux) passato
;      dal bootloader come primo modulo
;    - load_image: loader ELF64 statico (ET_EXEC e static-pie ET_DYN) in un
;      nuovo spazio di indirizzamento, con stack iniziale argc/argv/envp/auxv
;    - spawn: la shell del kernel crea un processo
;    - execve: un processo sostituisce la propria immagine
;    - eccezioni dal ring 3: il processo muore con il segnale giusto
; =============================================================================
bits 64
%include "vfs.inc"
%include "smap.inc"
%include "task.inc"

extern putc, puts, put_dec, put_dec_w, put_hex, signal_deliver
extern fs_put
extern flt_sig, flt_code, flt_addr, flt_err, flt_trap, pc_whois
extern inode_data, inode_data_done, inode_put, inode_perm
extern pmm_alloc_zero, pmm_free, vmm_map, vmm_lookup
extern initrd_phys, initrd_size, kernel_cr3, tty_reset
extern cur_task, cur_kstack_top, tty_fg_pgrp, fx_clean, child_entry
extern task_new, task_link, do_exit, sig_reset_on_exec
extern namei, get_user_path, file_new, file_put, copy_from_user
extern cwd_inode, umask_val, fd_table, fd_cloexec, upath
extern kfree, vmm_pte, nx_mask, build_path, cwd_buf

PHYS_MASK   equ 0x000FFFFFFFFFF000
PAGE_SIZE   equ 4096
PTE_W       equ 2
PTE_U       equ 4

USER_DS     equ 0x18 | 3
USER_CS     equ 0x20 | 3

USER_LOAD_MAX equ 0x00007F0000000000    ; sopra: mmap e stack
MMAP_BASE   equ 0x00007F0000000000
DYN_BASE    equ 0x0000555555554000      ; static-pie: stessa base di Linux
STACK_TOP   equ 0x00007FFFFFFFF000
STACK_SIZE  equ 128 * 1024           ; in cima, mappati subito (argv, ambiente)
STACK_MAX   equ 8 * 1024 * 1024       ; tutto lo stack, come RLIMIT_STACK: il resto e' pigro
PTE_LAZY_P  equ 1 << 10
MAX_ARGS    equ 256
STRINGS_MAX equ 65536

ENOEXEC     equ 8
E2BIG       equ 7

PT_LOAD     equ 1
PT_PHDR     equ 6
PT_INTERP   equ 3
INTERP_BASE equ 0x00007EFFF0000000      ; qui va il linker dinamico (ld.so)

; ----------------------------------------------------------------------------
section .bss
global proc_cr3, proc_pid, proc_brk_start, proc_brk, proc_brk_mapped, proc_mmap_next
proc_cr3:        resq 1         ; stato del processo corrente (vedi task.inc)
proc_pid:        resq 1
proc_brk_start:  resq 1
proc_brk:        resq 1
proc_brk_mapped: resq 1
proc_mmap_next:  resq 1
ex_data:         resq 1
ex_size:         resq 1
ex_argv:         resq 1
ex_argc:         resq 1
ex_envp:         resq 1
ex_envc:         resq 1
ex_bias:         resq 1
ex_phoff:        resq 1
ex_phnum:        resq 1
ex_phdr:         resq 1
ex_seg_end:      resq 1
ex_random:       resq 1
ex_platform:     resq 1
ex_cr3:          resq 1         ; nuovo spazio in costruzione
ex_saved_cr3:    resq 1
ex_entry:        resq 1
global ex_interp_data, ex_interp_size, ex_euid, ex_egid, ex_secure
ex_euid:         resq 1         ; credenziali effettive dopo l'exec (bit setuid)
ex_egid:         resq 1
ex_secure:       resq 1
ex_interp_data:  resq 1         ; linker dinamico da caricare (0 = nessuno):
ex_interp_size:  resq 1         ; lo imposta chi chiama load_image
ex_at_base:      resq 1
ex_ientry:       resq 1
ex_sp:           resq 1
ex_brk:          resq 1         ; ex_brk_start: fine dei segmenti
ex_cur:          resq 1         ; cursore in exec_strings
ex_uargv:        resq MAX_ARGS
ex_uenvp:        resq MAX_ARGS
exec_argv:       resq MAX_ARGS + 4  ; copie nel kernel per execve
exec_envp:       resq MAX_ARGS
exec_strings:    resb STRINGS_MAX
rng_state:       resq 1
ex_cmdline:      resb 128       ; argv uniti da NUL, per /proc/<pid>/cmdline
ex_cmdlen:       resq 1
ex_exe:          resb 256       ; percorso del programma, per /proc/<pid>/exe

section .scratch nobits alloc noexec write align=16
sb_script:  resb 1024           ; execve di uno script: il suo percorso,
sb_line:    resb 256            ; la riga "#!interprete argomento"
sb_arg:     resq 1
section .rodata
plat_str:   db "x86_64", 0
env_path:   db "PATH=/bin:/sbin:/usr/bin:/usr/sbin", 0
env_home:   db "HOME=/", 0
env_term:   db "TERM=linux", 0
env_shell:  db "SHELL=/bin/sh", 0
env_ps1:    db "PS1=\w # ", 0
align 8
env_list:   dq env_path, env_home, env_term, env_shell, env_ps1, 0
ENV_COUNT   equ 5
s_console:  db "/dev/console", 0

trailer:    db "TRAILER!!!", 0
sig_fpe:    db "Floating point exception", 0
sig_ill:    db "Illegal instruction", 0
sig_trap:   db "Trace/breakpoint trap", 0
sig_segv:   db "Segmentation fault", 0
f_rip:      db " (RIP=", 0
f_addr:     db ", indirizzo ", 0
f_end:      db ")", 10, 0
f_colon:    db ": ", 0
nl:         db 10, 0

; ============================================================================
;  initramfs (cpio newc)
;  Header da 110 byte in ASCII esadecimale; nome e dati allineati a 4 byte.
; ============================================================================
section .text
global cpio_entry, skip_root, load_image, spawn, sys_execve, proc_fault, proc_free_space, free_table, rand64

; hex8: rsi -> eax = valore di 8 cifre esadecimali ASCII
hex8:
    xor eax, eax
    mov ecx, 8
.d:
    movzx edx, byte [rsi]
    inc rsi
    sub edx, '0'
    cmp edx, 9
    jbe .ok
    or edx, 0x20                ; minuscola
    sub edx, 'a' - '0' - 10
.ok:
    shl eax, 4
    or eax, edx
    loop .d
    ret

; cpio_entry: rsi = header. Ritorna
;   rax = nome, rdx = dati, rcx = dimensione, r8 = mode, r9 = header successivo
;   CF = 1 se header non valido o fine archivio
cpio_entry:
    push rbx
    mov rbx, rsi
    cmp dword [rbx], '0707'
    jne .bad
    cmp word [rbx + 4], '01'
    jne .bad
    lea rsi, [rbx + 14]
    call hex8
    mov r8d, eax                ; mode
    lea rsi, [rbx + 54]
    call hex8
    mov r10d, eax               ; filesize
    lea rsi, [rbx + 94]
    call hex8                   ; namesize
    lea rdx, [rbx + 110 + rax + 3]
    and rdx, -4                 ; dati
    lea r9, [rdx + r10 + 3]
    and r9, -4                  ; prossimo header
    mov rax, HHDM
    add rax, [initrd_phys]
    add rax, [initrd_size]
    cmp r9, rax
    ja .bad
    lea rax, [rbx + 110]
    mov rcx, r10
    ; fine archivio?
    push rsi
    push rdi
    mov rsi, rax
    mov rdi, trailer
    call streq
    pop rdi
    pop rsi
    je .bad
    clc
    pop rbx
    ret
.bad:
    stc
    pop rbx
    ret

; streq: rsi, rdi = stringhe -> ZF = 1 se uguali. Conserva rax..rdx.
streq:
    push rax
    push rsi
    push rdi
.c:
    mov al, [rsi]
    cmp al, [rdi]
    jne .out
    inc rsi
    inc rdi
    test al, al
    jnz .c
.out:
    pop rdi
    pop rsi
    pop rax
    ret

; skip_root: rsi -> salta "/" e "./" iniziali
skip_root:
    cmp byte [rsi], '/'
    jne .dot
    inc rsi
    jmp skip_root
.dot:
    cmp word [rsi], './'
    jne .out
    add rsi, 2
    jmp skip_root
.out:
    ret

; ============================================================================
;  Esecuzione
; ============================================================================
; rand64: rax = numero pseudo-casuale (xorshift64 rimescolato col TSC)
rand64:
    push rdx
    rdtsc
    shl rdx, 32
    or rax, rdx
    xor rax, [rng_state]
    mov rdx, rax
    shl rdx, 13
    xor rax, rdx
    mov rdx, rax
    shr rdx, 7
    xor rax, rdx
    mov rdx, rax
    shl rdx, 17
    xor rax, rdx
    mov [rng_state], rax
    pop rdx
    ret

; ----------------------------------------------------------------------------
; load_image: rdi = immagine ELF, rsi = dimensione, rdx = argv (kernel),
;   rcx = argc, r8 = envp (kernel), r9 = envc
; Costruisce un nuovo spazio di indirizzamento senza toccare quello corrente.
; -> rax = PML4 nuova (fisico) oppure -errno; ex_entry, ex_sp, ex_brk.
load_image:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov [ex_data], rdi
    mov [ex_size], rsi
    mov [ex_argv], rdx
    mov [ex_argc], rcx
    mov [ex_envp], r8
    mov [ex_envc], r9
    mov rax, cr3
    mov [ex_saved_cr3], rax
    push rsi
    push rdi
    mov rdi, ex_cmdline         ; argv -> "a\0b\0c\0" (al massimo 128 byte)
    xor ecx, ecx
.cmd_arg:
    cmp rcx, [ex_argc]
    jae .cmd_done
    mov rax, [ex_argv]
    mov rsi, [rax + rcx*8]
.cmd_ch:
    cmp rdi, ex_cmdline + 127
    jae .cmd_done
    lodsb
    stosb
    test al, al
    jnz .cmd_ch
    inc ecx
    jmp .cmd_arg
.cmd_done:
    mov rax, rdi
    sub rax, ex_cmdline
    mov [ex_cmdlen], rax
    pop rdi
    pop rsi

    ; --- controlli sull'header ELF -------------------------------------------
    mov rax, -ENOEXEC
    cmp rsi, 64
    jb .early_err
    cmp dword [rdi], 0x464C457F         ; "\x7fELF"
    jne .early_err
    cmp word [rdi + 4], 0x0102          ; 64 bit, little endian
    jne .early_err
    cmp word [rdi + 18], 0x3E           ; x86-64
    jne .early_err
    cmp word [rdi + 54], 56             ; e_phentsize
    jne .early_err
    xor ebp, ebp                        ; bias di caricamento
    movzx ecx, word [rdi + 16]
    cmp ecx, 2                          ; ET_EXEC
    je .type_ok
    cmp ecx, 3                          ; ET_DYN (static-pie)
    jne .early_err
    mov rbp, DYN_BASE
.type_ok:
    mov [ex_bias], rbp
    movzx ecx, word [rdi + 56]
    mov [ex_phnum], rcx
    mov rdx, [rdi + 32]
    mov [ex_phoff], rdx
    imul rcx, rcx, 56
    add rcx, rdx
    jc .early_err
    cmp rcx, [ex_size]
    ja .early_err

    ; --- nuovo spazio di indirizzamento --------------------------------------
    call pmm_alloc_zero
    test rax, rax
    jz .early_nomem
    mov [ex_cr3], rax
    mov rdi, HHDM
    add rdi, rax
    add rdi, 256 * 8
    mov rsi, HHDM
    add rsi, [kernel_cr3]
    add rsi, 256 * 8
    mov ecx, 256                        ; meta' alta: identica al kernel
    rep movsq
    mov cr3, rax
    STAC                                ; si scrive nella memoria del processo

    xor eax, eax
    mov [ex_phdr], rax
    mov [ex_brk], rax

    ; --- segmenti PT_LOAD ----------------------------------------------------
    call load_phdrs
    test rax, rax
    jnz .fail
.ph_done:
    mov rax, [ex_brk]
    test rax, rax
    mov rax, -ENOEXEC
    jz .fail                            ; nessun segmento caricabile
    call protect_segments               ; W^X secondo i flag dei segmenti

    ; --- linker dinamico (PT_INTERP): caricato a INTERP_BASE; si parte da lui,
    ; che trova il programma con AT_PHDR/AT_ENTRY e carica le librerie ---------
    mov qword [ex_at_base], 0
    mov qword [ex_ientry], 0
    mov rdi, [ex_interp_data]
    test rdi, rdi
    jz .no_interp
    mov rax, -ENOEXEC
    cmp qword [ex_interp_size], 64
    jb .fail
    cmp dword [rdi], 0x464C457F
    jne .fail
    cmp word [rdi + 16], 3              ; ET_DYN
    jne .fail
    cmp word [rdi + 54], 56
    jne .fail
    movzx ecx, word [rdi + 56]
    mov rdx, [rdi + 32]
    imul rax, rcx, 56
    add rax, rdx
    cmp rax, [ex_interp_size]
    mov rax, -ENOEXEC
    ja .fail
    push qword [ex_data]
    push qword [ex_size]
    push qword [ex_phoff]
    push qword [ex_phnum]
    push qword [ex_brk]
    push qword [ex_phdr]
    push rbp
    mov [ex_data], rdi
    mov rax, [ex_interp_size]
    mov [ex_size], rax
    mov [ex_phoff], rdx
    mov [ex_phnum], rcx
    mov rbp, INTERP_BASE
    mov [ex_bias], rbp
    mov [ex_at_base], rbp
    mov rax, [rdi + 24]
    add rax, rbp
    mov [ex_ientry], rax
    call load_phdrs
    test rax, rax
    jnz .interp_done
    call protect_segments
    xor eax, eax
.interp_done:
    pop rbp
    mov [ex_bias], rbp
    pop qword [ex_phdr]
    pop qword [ex_brk]
    pop qword [ex_phnum]
    pop qword [ex_phoff]
    pop qword [ex_size]
    pop qword [ex_data]
    test rax, rax
    jnz .fail
.no_interp:

    ; --- stack ---------------------------------------------------------------
    ; 8 MiB come Linux (musl misura lo stack del thread principale e i motori
    ; JavaScript ci regolano la ricorsione): la parte bassa e' memoria pigra
    mov r12, STACK_TOP - STACK_MAX
.lazy:
    mov rdi, r12
    xor esi, esi
    mov rdx, [nx_mask]
    or rdx, PTE_LAZY_P | PTE_W | PTE_U
    call vmm_map
    test rax, rax
    jnz .nomem
    add r12, PAGE_SIZE
    mov rax, STACK_TOP - STACK_SIZE
    cmp r12, rax
    jb .lazy
.stk:
    call pmm_alloc_zero
    test rax, rax
    jz .nomem
    mov rsi, rax
    mov rdi, r12
    mov rdx, [nx_mask]                  ; stack: dati, mai codice
    or rdx, PTE_W | PTE_U
    push rsi
    call vmm_map
    pop rdi
    test rax, rax
    jnz .nomem_free
    add r12, PAGE_SIZE
    mov rax, STACK_TOP
    cmp r12, rax
    jb .stk

    ; Da qui si scrive direttamente agli indirizzi utente: CR3 e' gia' quella
    ; del processo e le pagine sono appena state create.
    mov r15, STACK_TOP
    sub r15, 16                         ; AT_RANDOM: 16 byte casuali
    mov [ex_random], r15
    call rand64
    mov [r15], rax
    call rand64
    mov [r15 + 8], rax
    sub r15, 8                          ; AT_PLATFORM
    mov [ex_platform], r15
    mov rsi, plat_str
    mov rdi, r15
    mov ecx, 7
    rep movsb

    xor ebx, ebx                        ; stringhe dell'ambiente
.env:
    cmp rbx, [ex_envc]
    jae .env_done
    mov rax, [ex_envp]
    mov rsi, [rax + rbx*8]
    call push_string
    mov [ex_uenvp + rbx*8], r15
    inc ebx
    jmp .env
.env_done:
    mov r14, rbx                        ; envc
    xor ebx, ebx                        ; stringhe degli argomenti
.arg:
    cmp rbx, [ex_argc]
    jae .arg_done
    mov rax, [ex_argv]
    mov rsi, [rax + rbx*8]
    call push_string
    mov [ex_uargv + rbx*8], r15
    inc ebx
    jmp .arg
.arg_done:
    and r15, -16
    ; qword da scrivere: argc + argv + NULL + envp + NULL + auxv (18 coppie)
    mov rax, [ex_argc]
    lea rax, [rax + r14 + 3 + 36]
    test al, 1
    jz .even
    sub r15, 8                          ; rsp finale allineato a 16
.even:
    shl rax, 3
    sub r15, rax
    mov rdi, r15
    mov rax, [ex_argc]
    stosq                               ; argc
    xor ebx, ebx
.wa:
    cmp rbx, [ex_argc]
    jae .wa_done
    mov rax, [ex_uargv + rbx*8]
    stosq
    inc ebx
    jmp .wa
.wa_done:
    xor eax, eax
    stosq
    xor ebx, ebx
.we:
    cmp rbx, r14
    jae .we_done
    mov rax, [ex_uenvp + rbx*8]
    stosq
    inc ebx
    jmp .we
.we_done:
    xor eax, eax
    stosq

%macro AUX 2
    mov eax, %1
    stosq
    mov rax, %2
    stosq
%endmacro
    mov rcx, [ex_data]
    mov r8, [rcx + 24]
    add r8, rbp                         ; entry point reale
    push r8
    mov eax, 1
    push rbx
    cpuid
    pop rbx
    mov r9d, edx                        ; HWCAP = CPUID.1:EDX, come Linux
    AUX 3,  [ex_phdr]                   ; AT_PHDR
    AUX 4,  56                          ; AT_PHENT
    AUX 5,  [ex_phnum]                  ; AT_PHNUM
    AUX 6,  PAGE_SIZE                   ; AT_PAGESZ
    AUX 7,  [ex_at_base]                ; AT_BASE: dove sta ld.so (0 = statico)
    AUX 8,  0                           ; AT_FLAGS
    AUX 9,  r8                          ; AT_ENTRY
    mov rcx, [cur_task]
    mov rcx, [rcx + T_LEADER]
    mov r10d, [rcx + T_UID]
    mov r11d, [rcx + T_GID]
    mov edx, [ex_euid]
    mov ecx, [ex_egid]
    AUX 11, r10                         ; AT_UID
    AUX 12, rdx                         ; AT_EUID
    AUX 13, r11                         ; AT_GID
    AUX 14, rcx                         ; AT_EGID
    AUX 15, [ex_platform]               ; AT_PLATFORM
    AUX 16, r9                          ; AT_HWCAP
    AUX 17, 100                         ; AT_CLKTCK
    AUX 23, [ex_secure]                 ; AT_SECURE: programma setuid
    AUX 25, [ex_random]                 ; AT_RANDOM
    AUX 31, [ex_platform]               ; AT_EXECFN (nome non disponibile qui)
    AUX 0,  0                           ; AT_NULL
    pop r8
    mov rax, [ex_ientry]                ; con un interprete si parte da lui
    test rax, rax
    jz .entry
    mov r8, rax
.entry:
    mov [ex_entry], r8
    mov [ex_sp], r15
    mov rax, [ex_saved_cr3]
    mov cr3, rax
    mov rax, [ex_cr3]
    jmp .ret
.nomem_free:
    call pmm_free
.nomem:
    mov rax, -ENOMEM
.fail:
    push rax
    mov rax, [ex_saved_cr3]
    mov cr3, rax
    mov rdi, [ex_cr3]
    mov esi, 4
    call free_table
    pop rax
    jmp .ret
.early_nomem:
    mov rax, -ENOMEM
.early_err:
.ret:
    CLAC
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; load_phdrs: carica i PT_LOAD dell'ELF in ex_data (ex_phoff, ex_phnum) con il
; bias rbp; annota ex_phdr -> rax = 0 o -errno
load_phdrs:
    push rbx
    push r13
    xor r13d, r13d
.ph:
    cmp r13, [ex_phnum]
    jae .ph_done
    mov rbx, [ex_data]
    add rbx, [ex_phoff]
    imul rax, r13, 56
    add rbx, rax
    mov eax, [rbx]
    cmp eax, PT_PHDR
    jne .not_phdr
    mov rax, [rbx + 16]
    add rax, rbp
    mov [ex_phdr], rax
    jmp .ph_next
.not_phdr:
    cmp eax, PT_LOAD
    jne .ph_next
    call load_segment
    test rax, rax
    jnz .out
    cmp qword [rbx + 8], 0              ; segmento che contiene l'header ELF:
    jne .ph_next                        ; i program header stanno li'
    cmp qword [ex_phdr], 0
    jne .ph_next
    mov rax, [rbx + 16]
    add rax, rbp
    add rax, [ex_phoff]
    mov [ex_phdr], rax
.ph_next:
    inc r13
    jmp .ph
.ph_done:
    xor eax, eax
.out:
    pop r13
    pop rbx
    ret

; protect_segments: applica i permessi dei PT_LOAD alle pagine appena caricate.
; Primo giro: tutto in sola lettura e non eseguibile. Secondo giro: W e X dove
; un segmento li chiede (una pagina condivisa da due segmenti li prende entrambi).
PF_X equ 1
PF_W equ 2
protect_segments:
    push rbx
    push r12
    push r13
    push r14
    push r15
    xor r15d, r15d              ; giro
.pass:
    xor r13d, r13d
.ph:
    cmp r13, [ex_phnum]
    jae .next_pass
    mov rbx, [ex_data]
    add rbx, [ex_phoff]
    imul rax, r13, 56
    add rbx, rax
    cmp dword [rbx], PT_LOAD
    jne .next_ph
    mov r12, [rbx + 16]
    add r12, [ex_bias]
    lea r14, [r12 + PAGE_SIZE - 1]
    add r14, [rbx + 40]
    and r14, -PAGE_SIZE         ; fine
    and r12, -PAGE_SIZE         ; inizio
.page:
    cmp r12, r14
    jae .next_ph
    mov rdi, r12
    call vmm_pte
    test rax, rax
    jz .next_page
    mov rcx, [rax]
    test r15d, r15d
    jnz .grant
    and rcx, ~PTE_W
    or rcx, [nx_mask]
    jmp .store
.grant:
    test dword [rbx + 4], PF_W
    jz .x
    or rcx, PTE_W
.x:
    test dword [rbx + 4], PF_X
    jz .store
    mov rdx, [nx_mask]
    not rdx
    and rcx, rdx
.store:
    mov [rax], rcx
.next_page:
    add r12, PAGE_SIZE
    jmp .page
.next_ph:
    inc r13
    jmp .ph
.next_pass:
    inc r15d
    cmp r15d, 2
    jb .pass
    mov rax, cr3                ; permessi cambiati: svuota il TLB
    mov cr3, rax
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; push_string: rsi = stringa (kernel) -> copiata sotto r15, r15 = indirizzo
push_string:
    mov rdi, rsi
    xor eax, eax
    mov rcx, -1
    repne scasb
    not rcx                             ; lunghezza + 1
    sub r15, rcx
    mov rdi, r15
    rep movsb
    ret

; load_segment: rbx = program header, rbp = bias. rax = 0 o -errno
load_segment:
    push r12
    push r14
    push r15
    mov r14, [rbx + 16]
    add r14, rbp                        ; inizio virtuale
    mov r15, [rbx + 40]                 ; memsz
    mov rax, [rbx + 32]                 ; filesz
    cmp rax, r15
    ja .bad
    mov rcx, [rbx + 8]
    add rcx, rax
    jc .bad
    cmp rcx, [ex_size]
    ja .bad
    mov rcx, r14
    add rcx, r15
    jc .bad
    mov rdx, USER_LOAD_MAX
    cmp rcx, rdx
    ja .bad
    add rcx, PAGE_SIZE - 1
    and rcx, -PAGE_SIZE
    mov [ex_seg_end], rcx
    cmp rcx, [ex_brk]
    jbe .pages
    mov [ex_brk], rcx
.pages:
    mov r12, r14
    and r12, -PAGE_SIZE
.page:
    cmp r12, [ex_seg_end]
    jae .copy
    mov rdi, r12
    call vmm_lookup                     ; pagina condivisa col segmento prima?
    test rax, rax
    jnz .next_page
    call pmm_alloc_zero
    test rax, rax
    jz .nomem
    mov rsi, rax
    mov rdi, r12
    mov edx, PTE_W | PTE_U              ; scrivibile solo durante il caricamento
    push rsi
    call vmm_map
    pop rdi
    test rax, rax
    jz .next_page
    call pmm_free
    jmp .nomem
.next_page:
    add r12, PAGE_SIZE
    jmp .page
.copy:
    mov rdi, r14
    mov rsi, [ex_data]
    add rsi, [rbx + 8]
    mov rcx, [rbx + 32]
    rep movsb
    mov rcx, r15
    sub rcx, [rbx + 32]                 ; .bss: azzerata esplicitamente
    xor eax, eax
    rep stosb
    jmp .out
.nomem:
    mov rax, -ENOMEM
    jmp .out
.bad:
    mov rax, -ENOEXEC
.out:
    pop r15
    pop r14
    pop r12
    ret


; ----------------------------------------------------------------------------
; build_kstack: rdi = task, rsi = rip utente, rdx = rsp utente.
; Prepara lo stack del kernel per partire da zero nel ring 3.
build_kstack:
    mov rax, [rdi + T_KTOP]
    sub rax, 8 * 20
    mov [rdi + T_RSP], rax
    push rdi
    mov rdi, rax
    xor eax, eax
    mov ecx, 20
    rep stosq
    pop rdi
    mov rax, [rdi + T_RSP]
    mov qword [rax], 0x2                ; rflags per popfq
    mov rcx, child_entry
    mov [rax + 56], rcx
    mov [rax + 112], rsi                ; rip
    mov qword [rax + 120], USER_CS
    mov qword [rax + 128], 0x202        ; IF acceso nel ring 3
    mov [rax + 136], rdx                ; rsp
    mov qword [rax + 144], USER_DS
    ret

; exe_path: rdi = percorso (kernel) del programma -> ex_exe = percorso
; assoluto: la cartella risolta (link compresi) piu' l'ultimo nome. "" se non
; si ricava (niente /proc/<pid>/exe). L'ultimo nome non si segue se e' un link.
exe_path:
    push rbx
    push r12
    mov byte [ex_exe], 0
    mov rsi, [cwd_inode]
    mov edx, NF_PARENT
    call namei
    IFERR .out
    mov rbx, rdx                ; ultimo nome
    mov r12, rcx
    test r12, r12
    jz .out
    mov rdi, rax
    call build_path             ; la cartella, in cwd_buf
    IFERR .out
    lea rdx, [rax + r12 + 2]
    cmp rdx, 256
    ja .out
    mov rcx, rax
    mov rsi, cwd_buf
    mov rdi, ex_exe
    rep movsb
    cmp rax, 1                  ; la radice "/": niente seconda barra
    je .name
    mov byte [rdi], '/'
    inc rdi
.name:
    mov rsi, rbx
    mov rcx, r12
    rep movsb
    mov byte [rdi], 0
.out:
    pop r12
    pop rbx
    ret

; spawn: rdi = immagine, rsi = dimensione, rdx = argv, rcx = argc
; La shell del kernel crea un processo (gruppo nuovo, in primo piano).
; -> rax = pid oppure -errno
spawn:
    push rbx
    push r12
    push r13
    xor eax, eax                ; lanciato dal kernel: root
    mov [ex_euid], rax
    mov [ex_egid], rax
    mov [ex_secure], rax
    mov r13, rdx
    mov r8, env_list
    mov r9d, ENV_COUNT
    call load_image
    IFERR .out
    mov r12, rax
    call task_new
    test rax, rax
    jz .nomem
    mov rbx, rax
    mov [rbx + T_CR3], r12
    mov rax, [ex_brk]
    mov [rbx + T_BRK_START], rax
    mov [rbx + T_BRK], rax
    mov [rbx + T_BRK_MAPPED], rax
    mov rax, MMAP_BASE
    mov [rbx + T_MMAP_NEXT], rax
    mov rax, [cur_task]
    mov rax, [rax + T_LEADER]   ; il padre e' il processo
    mov [rbx + T_PARENT], rax
    mov rax, [rbx + T_PID]
    mov [rbx + T_PGID], rax
    mov [rbx + T_SID], rax
    mov rax, [cwd_inode]
    mov [rbx + T_CWD], rax
    inc qword [rax + I_REFS]
    mov rax, [umask_val]
    mov [rbx + T_UMASK], rax
    mov rsi, [r13]                      ; nome: argv[0] senza cartella
    lea rdi, [rbx + T_NAME]
    call set_name
    lea rdi, [rbx + T_CMDLINE]
    mov rsi, ex_cmdline
    mov ecx, 128 / 8
    rep movsq
    mov rax, [ex_cmdlen]
    mov [rbx + T_CMDLEN], rax
    lea rdi, [rbx + T_FX]
    mov rsi, fx_clean
    mov ecx, 512 / 8
    rep movsq
    mov rdi, s_console                  ; 0, 1, 2 = /dev/console
    mov rsi, [cwd_inode]
    mov edx, NF_FOLLOW
    call namei
    IFERR .fds_done
    mov rdi, rax
    mov esi, O_RDWR
    call file_new
    test rax, rax
    jz .fds_done
    mov qword [rax + F_REFS], 3
    mov [rbx + T_FDS], rax
    mov [rbx + T_FDS + 8], rax
    mov [rbx + T_FDS + 16], rax
    mov qword [rbx + T_FDHI], 3
.fds_done:
    mov rdi, rbx
    mov rsi, [ex_entry]
    mov rdx, [ex_sp]
    call build_kstack
    mov rdi, rbx
    call task_link
    mov rax, [rbx + T_PID]
    mov [tty_fg_pgrp], rax
    call tty_reset
    mov rax, [rbx + T_PID]
    jmp .out
.nomem:
    mov rdi, r12
    mov esi, 4
    call free_table
    mov rax, -ENOMEM
.out:
    pop r13
    pop r12
    pop rbx
    ret

; set_name: rsi = percorso, rdi = destinazione (32 byte) -> nome senza cartella
set_name:
    mov rdx, rsi
.find:
    mov al, [rsi]
    test al, al
    jz .copy
    inc rsi
    cmp al, '/'
    jne .find
    mov rdx, rsi
    jmp .find
.copy:
    mov rsi, rdx
    mov ecx, 31
.c:
    lodsb
    stosb
    test al, al
    jz .out
    dec ecx
    jnz .c
    mov byte [rdi], 0
.out:
    ret

; copy_vec: rsi = vettore utente di stringhe (NULL-terminato), rdi = array del
; kernel -> rax = numero di stringhe, o -errno. Le stringhe vanno in exec_strings.
copy_vec:
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13, rdi
    xor ebx, ebx
    test r12, r12
    jz .done                            ; argv NULL: zero argomenti
.next:
    cmp ebx, MAX_ARGS - 1
    jae .big
    sub rsp, 8
    mov rdi, rsp
    lea rsi, [r12 + rbx*8]
    mov edx, 8
    call copy_from_user
    pop rsi                             ; puntatore utente alla stringa
    test rax, rax
    jnz .out
    test rsi, rsi
    jz .done
    mov rdi, [ex_cur]
    mov rax, exec_strings + STRINGS_MAX
    sub rax, rdi
    cmp rax, 4096
    jb .big                             ; spazio per le stringhe finito
    mov [r13 + rbx*8], rdi
    call get_user_path                  ; copia fino a 4096 byte
    IFERR .out
    add rax, 1
    add [ex_cur], rax
    inc ebx
    jmp .next
.done:
    mov qword [r13 + rbx*8], 0
    mov rax, rbx
    jmp .out
.big:
    mov rax, -E2BIG
.out:
    pop r13
    pop r12
    pop rbx
    ret

; execve(path, argv, envp)
sys_execve:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    sub rsp, 40                         ; inode e contenuto di programma e ld.so
    mov rbp, rsp
    xor eax, eax
    mov [rbp + 16], rax
    mov [rbp + 24], rax
    mov [rbp + 32], rax                 ; 1 = script con "#!"
    mov r12, rsi
    mov r13, rdx
    mov rsi, rdi
    mov rdi, upath
    call get_user_path
    IFERR .out
    test rax, rax
    mov rax, -ENOENT
    jz .out
    mov rsi, upath
    mov rdi, sb_script
.cp:
    lodsb
    stosb
    test al, al
    jnz .cp
    ; prima si leggono i file (da un disco ext2 si puo' dormire), poi argv ed
    ; envp nei buffer globali: da li' a load_image nessuno deve poterli toccare
    mov rdi, upath
    call open_exec
    IFERR .out
    mov [rbp], rax
    mov [rbp + 8], rdx
    cmp qword [rax + I_SIZE], 2
    jb .elf
    cmp word [rdx], '#!'
    jne .elf
    ; --- script: "#!interprete [argomento]" -> si esegue l'interprete --------
    mov rcx, [rax + I_SIZE]
    cmp rcx, 255
    jbe .ln
    mov ecx, 255
.ln:
    lea rsi, [rdx + 2]
    sub rcx, 2
    mov rdi, sb_line
.skip:
    jrcxz .eol
    mov al, [rsi]
    cmp al, ' '
    je .sk1
    cmp al, 9
    jne .word
.sk1:
    inc rsi
    dec rcx
    jmp .skip
.word:
    jrcxz .eol
    lodsb
    dec rcx
    cmp al, 10
    je .eol
    stosb
    jmp .word
.eol:
    mov byte [rdi], 0
.trim:                                  ; via gli spazi in coda
    cmp rdi, sb_line
    je .trimmed
    cmp byte [rdi - 1], ' '
    ja .trimmed
    dec rdi
    mov byte [rdi], 0
    jmp .trim
.trimmed:
    mov qword [sb_arg], 0
    mov rsi, sb_line                    ; separa interprete e argomento
.sp:
    mov al, [rsi]
    test al, al
    jz .split_done
    cmp al, ' '
    je .cut
    cmp al, 9
    je .cut
    inc rsi
    jmp .sp
.cut:
    mov byte [rsi], 0
    inc rsi
.sp2:
    cmp byte [rsi], ' '
    je .sp3
    cmp byte [rsi], 9
    jne .arg
.sp3:
    inc rsi
    jmp .sp2
.arg:
    cmp byte [rsi], 0
    je .split_done
    mov [sb_arg], rsi
.split_done:
    mov rdi, [rbp]
    mov rsi, [rbp + 8]
    call close_exec
    mov qword [rbp], 0
    mov rax, -ENOEXEC
    cmp byte [sb_line], 0
    je .out
    mov qword [rbp + 32], 1
    mov rdi, sb_line
    call open_exec
    IFERR .out
    mov [rbp], rax
    mov [rbp + 8], rdx
.elf:
    mov rdi, [rbp + 8]                  ; programma dinamico: serve il suo ld.so
    mov rax, [rbp]
    mov rsi, [rax + I_SIZE]
    call find_interp
    test rax, rax
    jz .args
    mov rdi, rax
    call open_exec
    IFERR .close
    mov [rbp + 16], rax
    mov [rbp + 24], rdx
.args:
    mov rdi, sb_script                  ; per /proc/<pid>/exe (di uno script:
    cmp qword [rbp + 32], 0             ; il suo interprete, come Linux)
    je .exe
    mov rdi, sb_line
.exe:
    call exe_path
    mov rax, exec_strings
    mov [ex_cur], rax
    mov rdi, exec_argv
    cmp qword [rbp + 32], 0
    je .user_argv
    mov rsi, sb_line                    ; argv = interprete [arg] script argv[1..]
    call .push_arg
    mov rsi, [sb_arg]
    test rsi, rsi
    jz .noarg
    call .push_arg
.noarg:
    mov rsi, sb_script
    call .push_arg
    test r12, r12
    jz .user_argv
    push rdi
    sub rsp, 8
    mov rdi, rsp
    mov rsi, r12
    mov edx, 8
    call copy_from_user
    pop rcx
    pop rdi
    test rax, rax
    jnz .close
    add r12, 8                          ; l'argv[0] dello script e' gia' sostituito
    test rcx, rcx
    jnz .user_argv
    xor r12d, r12d
.user_argv:
    push rdi
    mov rsi, r12
    call copy_vec
    pop rdi
    IFERR .close
    sub rdi, exec_argv
    shr rdi, 3
    lea r14, [rax + rdi]                ; argc
    mov rsi, r13
    mov rdi, exec_envp
    call copy_vec
    IFERR .close
    mov r15, rax                        ; envc
    mov rcx, [cur_task]                 ; setuid/setgid: l'utente effettivo
    mov rcx, [rcx + T_LEADER]           ; diventa il proprietario del file
    mov eax, [rcx + T_EUID]
    mov edx, [rcx + T_EGID]
    xor r8d, r8d
    mov r9, [rbp]
    cmp qword [rbp + 32], 0             ; (non per gli script)
    jne .ids
    test dword [r9 + I_MODE], 0o4000
    jz .nosuid
    mov eax, [r9 + I_UID]
    mov r8d, 1
.nosuid:
    test dword [r9 + I_MODE], 0o2000
    jz .ids
    mov edx, [r9 + I_GID]
    mov r8d, 1
.ids:
    mov [ex_euid], rax
    mov [ex_egid], rdx
    mov [ex_secure], r8
    mov rax, [rbp + 24]
    mov [ex_interp_data], rax
    mov rax, [rbp + 16]
    test rax, rax
    jz .nointerp
    mov rax, [rax + I_SIZE]
.nointerp:
    mov [ex_interp_size], rax
    mov rdi, [rbp + 8]
    mov rax, [rbp]
    mov rsi, [rax + I_SIZE]
    mov rdx, exec_argv
    mov rcx, r14
    mov r8, exec_envp
    mov r9, r15
    call load_image
.close:
    push rax
    mov rdi, [rbp + 16]
    mov rsi, [rbp + 24]
    call close_exec
    mov rdi, [rbp]
    mov rsi, [rbp + 8]
    call close_exec
    pop rax
    IFERR .out
    mov rsp, rbp                        ; non si torna: lo stack e' da buttare

    ; --- punto di non ritorno: la vecchia immagine sparisce ---
    cli
    mov rdi, [proc_cr3]
    mov [proc_cr3], rax
    mov cr3, rax
    mov rcx, [cur_task]
    mov [rcx + T_CR3], rax
    mov rcx, [rcx + T_LEADER]
    mov [rcx + T_CR3], rax
    test rdi, rdi
    jz .freed
    mov esi, 4
    call free_table
.freed:
    mov rax, [ex_brk]
    mov [proc_brk_start], rax
    mov [proc_brk], rax
    mov [proc_brk_mapped], rax
    mov rax, MMAP_BASE
    mov [proc_mmap_next], rax
    mov rax, [cur_task]                 ; le riserve di mmap erano dell'immagine vecchia
    mov rax, [rax + T_LEADER]
    mov qword [rax + T_NRSV], 0
    xor ebx, ebx                        ; chiude i file con FD_CLOEXEC
.cloexec:
    cmp byte [fd_cloexec + rbx], 0
    je .ncx
    mov byte [fd_cloexec + rbx], 0
    mov rdi, [fd_table + rbx*8]
    mov qword [fd_table + rbx*8], 0
    test rdi, rdi
    jz .ncx
    call file_put
.ncx:
    inc ebx
    cmp ebx, FD_MAX
    jne .cloexec
    call sig_reset_on_exec
    mov rdi, [cur_task]
    mov rdi, [rdi + T_LEADER]
    mov eax, [ex_euid]
    mov [rdi + T_EUID], eax
    mov [rdi + T_SUID], eax
    mov eax, [ex_egid]
    mov [rdi + T_EGID], eax
    mov [rdi + T_SGID], eax
    mov rdi, [cur_task]
    mov rdi, [rdi + T_LEADER]
    add rdi, T_EXE
    mov rsi, ex_exe
    mov ecx, 256 / 8
    rep movsq
    mov rdi, [cur_task]
    mov rax, [ex_cmdlen]
    mov [rdi + T_CMDLEN], rax
    add rdi, T_CMDLINE
    mov rsi, ex_cmdline
    mov ecx, 128 / 8
    rep movsq
    mov rsi, upath
    mov rdi, [cur_task]
    add rdi, T_NAME
    call set_name
    xor eax, eax                        ; FS_BASE, GS_BASE e FPU puliti
    xor edx, edx
    mov ecx, 0xC0000100
    wrmsr
    mov ecx, 0xC0000101
    wrmsr
    fxrstor [fx_clean]
    mov rsp, [cur_kstack_top]           ; lo stack della syscall non serve piu'
    push USER_DS
    push qword [ex_sp]
    push 0x202
    push USER_CS
    push qword [ex_entry]
    xor eax, eax
    xor ebx, ebx
    xor ecx, ecx
    xor edx, edx
    xor esi, esi
    xor edi, edi
    xor ebp, ebp
    xor r8d, r8d
    xor r9d, r9d
    xor r10d, r10d
    xor r11d, r11d
    xor r12d, r12d
    xor r13d, r13d
    xor r14d, r14d
    xor r15d, r15d
    iretq
.out:
    add rsp, 40
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
; .push_arg: rsi = stringa -> copiata in exec_strings, puntatore in [rdi], rdi += 8
.push_arg:
    mov rcx, [ex_cur]
    mov [rdi], rcx
    add rdi, 8
.pa:
    lodsb
    mov [rcx], al
    inc rcx
    test al, al
    jnz .pa
    mov [ex_cur], rcx
    ret

; open_exec: rdi = percorso (kernel) -> rax = inode di un file eseguibile, con
; un riferimento in piu', rdx = il suo contenuto; oppure rax = -errno
global open_exec, close_exec, find_interp
open_exec:
    push rbx
    mov rsi, [cwd_inode]
    mov edx, NF_FOLLOW
    call namei
    IFERR .out
    mov rbx, rax
    mov ecx, [rbx + I_MODE]
    mov edx, ecx
    and edx, S_IFMT
    cmp edx, S_IFREG
    mov rax, -EACCES
    jne .out
    test ecx, 0o111
    jz .out
    mov rdi, rbx                        ; e chi lo lancia deve poterlo eseguire
    mov esi, 1
    call inode_perm
    IFERR .out
    inc qword [rbx + I_REFS]            ; l'inode resta vivo mentre si legge
    mov rdi, rbx
    call inode_data
    cmp rax, -4095
    jb .ok
    push rax
    dec qword [rbx + I_REFS]
    mov rdi, rbx
    call inode_put
    pop rax
    jmp .out
.ok:
    mov rdx, rax
    mov rax, rbx
.out:
    pop rbx
    ret

; close_exec: rdi = inode (o 0), rsi = contenuto restituito da open_exec
close_exec:
    test rdi, rdi
    jz .out
    push rbx
    mov rbx, rdi
    call inode_data_done
    dec qword [rbx + I_REFS]
    mov rdi, rbx
    call inode_put
    pop rbx
.out:
    ret

; find_interp: rdi = ELF, rsi = dimensione -> rax = percorso del linker
; dinamico chiesto da PT_INTERP (dentro l'ELF, con il NUL) o 0
find_interp:
    xor eax, eax
    cmp rsi, 64
    jb .out
    cmp dword [rdi], 0x464C457F
    jne .out
    cmp word [rdi + 54], 56
    jne .out
    movzx ecx, word [rdi + 56]
    mov rdx, [rdi + 32]
    imul r8, rcx, 56
    add r8, rdx
    jc .out
    cmp r8, rsi
    ja .out
    add rdx, rdi
.ph:
    test ecx, ecx
    jz .out
    cmp dword [rdx], PT_INTERP
    je .found
    add rdx, 56
    dec ecx
    jmp .ph
.found:
    mov r8, [rdx + 8]                   ; offset
    mov r9, [rdx + 32]                  ; lunghezza, NUL compreso
    test r9, r9
    jz .out
    cmp r9, 1024
    ja .out
    lea rcx, [r8 + r9]
    cmp rcx, rsi
    ja .out
    cmp byte [rdi + rcx - 1], 0
    jne .out
    lea rax, [rdi + r8]
.out:
    ret

; ----------------------------------------------------------------------------
; proc_free_space: torna alla PML4 del kernel e libera tutta la meta' bassa
proc_free_space:
    mov rax, [kernel_cr3]
    mov cr3, rax
    mov rdi, [proc_cr3]
    test rdi, rdi
    jz .out
    mov esi, 4
    call free_table
    mov qword [proc_cr3], 0
.out:
    ret

; free_table: rdi = tabella (fisico), esi = livello (4 = PML4 ... 1 = PT)
; Libera le pagine utente e le tabelle. Della PML4 solo le voci 0-255.
free_table:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12d, esi
    xor r13d, r13d
.entry:
    mov ecx, 512
    cmp r12d, 4
    jne .lim
    mov ecx, 256
.lim:
    cmp r13d, ecx
    jae .self
    mov rax, HHDM
    add rax, rbx
    mov rax, [rax + r13*8]
    test al, 1
    jz .np
    mov rdx, PHYS_MASK
    and rax, rdx
    mov rdi, rax
    cmp r12d, 1
    jne .down
    call pmm_free
    jmp .next
.down:
    lea esi, [r12d - 1]
    call free_table
    jmp .next
.np:
    cmp r12d, 1                 ; pagina di file mai toccata: lo slot ha una PTE in meno
    jne .next
    bt rax, 52
    jnc .next
    test eax, 1 << 10
    jz .next
    mov rdi, rax
    shr rdi, 12
    and edi, 0xFFFF
    call fs_put
.next:
    inc r13d
    jmp .entry
.self:
    mov rdi, rbx
    call pmm_free
    pop r13
    pop r12
    pop rbx
    ret

; ----------------------------------------------------------------------------
; proc_fault: rdi = frame dell'eccezione arrivata dal ring 3.
; Messaggio stile shell Unix, poi il processo muore con il segnale.
F_VEC equ 120
F_RIP equ 136
F_ERR equ 128

section .rodata
segv_msg:   db "frog: segfault pid ", 0
segv_at:    db " at ", 0
segv_ip:    db " ip ", 0
segv_err:   db " error ", 0
segv_pte:   db " pte ", 0
segv_nl:    db 10, 0
segv_ino:   db " file inode ", 0
segv_off:   db " offset ", 0
section .text
section .text
; segv_log: rbx = cornice di un'eccezione dal ring 3 -> se e' un page fault,
; una riga come il dmesg di Linux: pid, indirizzo, RIP, errore, PTE e, se il
; codice viene da un file mappato, il suo inode e l'offset
segv_log:
    cmp qword [rbx + F_VEC], 14 ; come il dmesg di Linux: dove e perche'
    jne .out
    mov rsi, segv_msg
    call puts
    mov rax, [cur_task]
    mov rax, [rax + T_PID]
    mov rdi, rax
    call put_hex
    mov rsi, segv_at
    call puts
    mov rdi, cr2
    call put_hex
    mov rsi, segv_ip
    call puts
    mov rdi, [rbx + F_RIP]
    call put_hex
    mov rsi, segv_err
    call puts
    mov rdi, [rbx + F_ERR]
    call put_hex
    mov rsi, segv_pte
    call puts
    mov rdi, cr2
    call vmm_pte
    xor edi, edi
    test rax, rax
    jz .np
    mov rdi, [rax]
.np:
    call put_hex
    mov rdi, [rbx + F_RIP]      ; il codice del RIP sta in un file mappato?
    call vmm_pte
    test rax, rax
    jz .nf
    mov rdi, [rax]
    mov rax, 0x000FFFFFFFFFF000
    and rdi, rax
    call pc_whois
    test rax, rax
    jz .nf
    push rdx
    push rax
    mov rsi, segv_ino
    call puts
    pop rax
    mov edi, [rax + I_EINO]
    call put_dec
    mov rsi, segv_off
    call puts
    pop rdi
    shl rdi, 12
    mov rax, [rbx + F_RIP]
    and eax, 0xFFF
    add rdi, rax
    call put_hex
.nf:
    mov rsi, segv_nl
    call puts
.out:
    ret

proc_fault:
    sti
    mov rbx, rdi
    mov rax, [rbx + F_VEC]
    mov r12, sig_segv
    mov r13d, 11                        ; SIGSEGV
    cmp eax, 0
    jne .f1
    mov r12, sig_fpe
    mov r13d, 8                         ; SIGFPE
.f1:
    cmp eax, 6
    jne .f2
    mov r12, sig_ill
    mov r13d, 4                         ; SIGILL
.f2:
    cmp eax, 3
    jne .f3
    mov r12, sig_trap
    mov r13d, 5                         ; SIGTRAP
.f3:
    ; un gestore installato e il segnale non bloccato: lo si consegna (i
    ; motori JavaScript li usano per WebAssembly e per il JIT). Altrimenti
    ; il processo finisce.
    mov rax, [cur_task]
    lea ecx, [r13d - 1]
    bt [rax + T_SIGMASK], rcx
    jc .kill
    mov rdx, [rax + T_LEADER]
    mov rcx, r13
    shl rcx, 5
    cmp qword [rdx + T_SIGACT + rcx], 1 ; SIG_DFL (0) o SIG_IGN (1): muore
    jbe .kill
    push rax                            ; la riga di diagnosi, anche se
    call segv_log                       ; il fault va a un gestore
    pop rax
    mov [flt_sig], r13
    mov rcx, [rbx + F_VEC]
    mov [flt_trap], rcx
    mov rcx, [rbx + F_ERR]
    mov [flt_err], rcx
    mov rdx, [rbx + F_RIP]
    mov qword [flt_code], 1             ; SEGV_MAPERR / ILL_ILLOPC / FPE_INTDIV...
    cmp qword [rbx + F_VEC], 14
    jne .addr
    mov rdx, cr2
    test cl, 1                          ; pagina presente: permessi
    jz .addr
    mov qword [flt_code], 2             ; SEGV_ACCERR
.addr:
    mov [flt_addr], rdx
    lea ecx, [r13d - 1]
    bts [rax + T_SIGPEND], rcx
    mov rdi, rbx
    call signal_deliver
    ret                                 ; si torna al programma, nel gestore
.kill:
    call segv_log
.nolog:
    mov rax, [cur_task]         ; il messaggio lo scrive il kernel solo per i
    mov rax, [rax + T_LEADER]   ; programmi lanciati dalla sua shell; sotto
    mov rax, [rax + T_PARENT]   ; una shell vera lo fa lei, come su Linux
    test rax, rax
    jz .end_msg
    cmp qword [rax + T_PID], 0
    jne .end_msg
    mov rsi, [cur_task]
    add rsi, T_NAME
    call puts
    mov rsi, f_colon
    call puts
    mov rsi, r12
    call puts
    mov rsi, f_rip
    call puts
    mov rdi, [rbx + F_RIP]
    call put_hex
    cmp qword [rbx + F_VEC], 14
    jne .end
    mov rsi, f_addr
    call puts
    mov rdi, cr2
    call put_hex
.end:
    mov rsi, f_end
    call puts
.end_msg:
    mov edi, r13d
    jmp do_exit
