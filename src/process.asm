; =============================================================================
;  Frog OS - process.asm
;    - initramfs: archivio cpio "newc" (lo stesso formato di Linux) passato
;      dal bootloader come primo modulo
;    - loader ELF64 statico (ET_EXEC e static-pie ET_DYN)
;    - stack iniziale secondo l'ABI System V: argc, argv, envp, auxv
;    - spazio di indirizzamento per processo: PML4 propria, meta' alta
;      (kernel) condivisa con tutti
;    - ingresso nel ring 3 con iretq, uscita (exit o eccezione) e pulizia
;
;  Per ora un processo alla volta: la shell lo avvia e aspetta che finisca.
;  Il contesto della shell viene salvato come in setjmp/longjmp.
; =============================================================================
bits 64

extern putc, puts, put_dec, put_dec_w, put_hex
extern pmm_alloc_zero, pmm_free, vmm_map, vmm_lookup
extern initrd_phys, initrd_size, kernel_cr3, tty_reset

HHDM        equ 0xFFFF800000000000
PHYS_MASK   equ 0x000FFFFFFFFFF000
PAGE_SIZE   equ 4096
PTE_W       equ 2
PTE_U       equ 4

USER_DS     equ 0x18 | 3
USER_CS     equ 0x20 | 3

USER_LOAD_MAX equ 0x00007F0000000000    ; sopra: mmap e stack
DYN_BASE    equ 0x0000555555554000      ; static-pie: stessa base di Linux
STACK_TOP   equ 0x00007FFFFFFFF000
STACK_SIZE  equ 128 * 1024
MAX_ARGS    equ 32

ENOENT      equ 2
ENOEXEC     equ 8
ENOMEM      equ 12

PT_LOAD     equ 1
PT_PHDR     equ 6

; ----------------------------------------------------------------------------
section .bss
global proc_cr3, proc_pid, proc_brk_start, proc_brk, proc_brk_mapped, proc_mmap_next
global proc_name
proc_cr3:        resq 1         ; 0 = nessun processo in esecuzione
proc_pid:        resq 1
proc_brk_start:  resq 1
proc_brk:        resq 1
proc_brk_mapped: resq 1
proc_mmap_next:  resq 1
proc_saved_rsp:  resq 1
proc_exit_code:  resq 1
proc_name:       resq 1         ; argv[0] nel kernel, per i messaggi
ex_data:         resq 1
ex_size:         resq 1
ex_argv:         resq 1
ex_argc:         resq 1
ex_bias:         resq 1
ex_phoff:        resq 1
ex_phnum:        resq 1
ex_phdr:         resq 1
ex_seg_end:      resq 1
ex_random:       resq 1
ex_platform:     resq 1
ex_uargv:        resq MAX_ARGS
ex_uenvp:        resq 8
rng_state:       resq 1

section .rodata
plat_str:   db "x86_64", 0
env_path:   db "PATH=/bin", 0
env_home:   db "HOME=/", 0
env_term:   db "TERM=linux", 0
env_shell:  db "SHELL=/bin/frogsh", 0
align 8
env_list:   dq env_path, env_home, env_term, env_shell, 0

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
ls_none:    db "Nessun initramfs: avvia QEMU con -initrd build/initramfs.cpio", 10, 0
ls_total:   db " file nell'initramfs", 10, 0

; ============================================================================
;  initramfs (cpio newc)
;  Header da 110 byte in ASCII esadecimale; nome e dati allineati a 4 byte.
; ============================================================================
section .text
global cpio_find, cmd_ls, proc_exec, proc_exit, proc_fault, proc_free_space, rand64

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

; cpio_find: rdi = percorso -> rax = dati (0 se non c'e'), rdx = dimensione,
; rcx = mode. Trova solo file regolari.
cpio_find:
    push rbx
    push r12
    mov rsi, rdi
    call skip_root
    mov r12, rsi
    mov rbx, [initrd_phys]
    test rbx, rbx
    jz .none
    mov rax, HHDM
    add rbx, rax
.next:
    mov rsi, rbx
    call cpio_entry
    jc .none
    mov rbx, r9
    mov rsi, rax
    push rdx
    push rcx
    push r8
    call skip_root
    mov rdi, r12
    call streq
    pop r8
    pop rcx
    pop rdx
    jne .next
    mov eax, r8d
    and eax, 0xF000
    cmp eax, 0x8000             ; S_IFREG
    jne .next
    mov rax, rdx
    mov rdx, rcx
    mov ecx, r8d
    pop r12
    pop rbx
    ret
.none:
    xor eax, eax
    pop r12
    pop rbx
    ret

; cmd_ls: elenca i file dell'initramfs, stile "ls -l"
cmd_ls:
    push rbx
    push r12
    push r13
    mov rbx, [initrd_phys]
    test rbx, rbx
    jz .none
    mov rax, HHDM
    add rbx, rax
    xor r13d, r13d
.next:
    mov rsi, rbx
    call cpio_entry
    jc .done
    mov rbx, r9
    mov rsi, rax
    call skip_root
    cmp byte [rsi], 0           ; la voce "." stessa
    je .next
    mov r12, rsi
    push rcx
    mov edi, r8d
    call print_mode
    pop rdi
    mov esi, 9
    call put_dec_w
    mov edi, ' '
    call putc
    mov edi, ' '
    call putc
    mov rsi, r12
    call puts
    mov edi, 10
    call putc
    inc r13
    jmp .next
.done:
    mov rdi, r13
    call put_dec
    mov rsi, ls_total
    call puts
    jmp .out
.none:
    mov rsi, ls_none
    call puts
.out:
    pop r13
    pop r12
    pop rbx
    ret

; print_mode: edi = mode -> "drwxr-xr-x"
print_mode:
    push rbx
    push r12
    mov ebx, edi
    mov eax, ebx
    and eax, 0xF000
    mov edi, '-'
    cmp eax, 0x4000
    jne .t1
    mov edi, 'd'
.t1:
    cmp eax, 0xA000
    jne .t2
    mov edi, 'l'
.t2:
    call putc
    mov r12d, 8                 ; bit 8..0: rwxrwxrwx
.bit:
    mov eax, 8
    sub eax, r12d
    xor edx, edx
    mov ecx, 3
    div ecx                     ; edx = 0 r, 1 w, 2 x
    mov edi, '-'
    bt ebx, r12d
    jnc .put
    mov edi, 'r'
    cmp edx, 1
    jb .put
    mov edi, 'w'
    je .put
    mov edi, 'x'
.put:
    call putc
    dec r12d
    jns .bit
    pop r12
    pop rbx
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
; proc_exec: rdi = immagine ELF, rsi = dimensione, rdx = argv (kernel),
;            rcx = argc
; Ritorna rax = stato di uscita (0-255) oppure -errno se non e' partito.
proc_exec:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov [ex_data], rdi
    mov [ex_size], rsi
    mov [ex_argv], rdx
    cmp rcx, MAX_ARGS - 1
    jbe .argc_ok
    mov ecx, MAX_ARGS - 1
.argc_ok:
    mov [ex_argc], rcx
    mov rax, [rdx]
    mov [proc_name], rax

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
    mov [proc_cr3], rax
    mov rdi, HHDM
    add rdi, rax
    add rdi, 256 * 8
    mov rsi, HHDM
    add rsi, [kernel_cr3]
    add rsi, 256 * 8
    mov ecx, 256                        ; meta' alta: identica al kernel
    rep movsq
    mov cr3, rax

    xor eax, eax
    mov [ex_phdr], rax
    mov [proc_brk_start], rax
    mov rax, 0x00007F0000000000
    mov [proc_mmap_next], rax

    ; --- segmenti PT_LOAD ----------------------------------------------------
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
    jnz .fail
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
    mov rax, [proc_brk_start]
    test rax, rax
    mov rax, -ENOEXEC
    jz .fail                            ; nessun segmento caricabile
    mov rax, [proc_brk_start]
    mov [proc_brk], rax
    mov [proc_brk_mapped], rax

    ; --- stack ---------------------------------------------------------------
    mov r12, STACK_TOP - STACK_SIZE
.stk:
    call pmm_alloc_zero
    test rax, rax
    jz .nomem
    mov rsi, rax
    mov rdi, r12
    mov edx, PTE_W | PTE_U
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
    mov rsi, [env_list + rbx*8]
    test rsi, rsi
    jz .env_done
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
    AUX 7,  0                           ; AT_BASE: nessun interprete
    AUX 8,  0                           ; AT_FLAGS
    AUX 9,  r8                          ; AT_ENTRY
    AUX 11, 0                           ; AT_UID
    AUX 12, 0                           ; AT_EUID
    AUX 13, 0                           ; AT_GID
    AUX 14, 0                           ; AT_EGID
    AUX 15, [ex_platform]               ; AT_PLATFORM
    AUX 16, r9                          ; AT_HWCAP
    AUX 17, 100                         ; AT_CLKTCK
    AUX 23, 0                           ; AT_SECURE
    AUX 25, [ex_random]                 ; AT_RANDOM
    AUX 31, [ex_uargv]                  ; AT_EXECFN
    AUX 0,  0                           ; AT_NULL
    pop r8

    ; --- via! ----------------------------------------------------------------
    inc qword [proc_pid]
    call tty_reset
    mov [proc_saved_rsp], rsp           ; "setjmp": proc_exit tornera' qui
    cli
    push USER_DS                        ; SS
    push r15                            ; RSP
    push 0x202                          ; RFLAGS: IF
    push USER_CS                        ; CS
    push r8                             ; RIP
    xor eax, eax                        ; registri puliti, rdx = 0 (atexit)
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

.nomem_free:
    call pmm_free
.nomem:
    mov rax, -ENOMEM
.fail:
    mov [proc_exit_code], rax
    call proc_free_space
    mov rax, [proc_exit_code]
    jmp proc_return
.early_nomem:
    mov rax, -ENOMEM
.early_err:
    jmp proc_return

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
    cmp rcx, [proc_brk_start]
    jbe .pages
    mov [proc_brk_start], rcx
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
    mov edx, PTE_W | PTE_U              ; TODO: rispettare R/X con NX (W^X)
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
; proc_exit: edi = stato di uscita. Non ritorna al chiamante: riprende la
; shell dal punto salvato in proc_exec ("longjmp").
proc_exit:
    cli
    movzx edi, dil
    mov [proc_exit_code], rdi
    mov rsp, [proc_saved_rsp]
    mov ecx, 0xC0000100                 ; FS_BASE del processo: azzerato
    xor eax, eax
    xor edx, edx
    wrmsr
    call proc_free_space
    sti
    mov rax, [proc_exit_code]
proc_return:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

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
    jz .next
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
; Stampa un messaggio stile shell Unix e termina il processo con 128+segnale.
F_VEC equ 120
F_RIP equ 136

proc_fault:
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
    mov rsi, [proc_name]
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
    lea edi, [r13d + 128]
    jmp proc_exit
