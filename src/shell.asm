; =============================================================================
;  Frog OS - shell.asm
;  Shell minima integrata nel kernel (verrà spostata in userspace come /bin/sh
;  quando avremo processi e syscall Linux).
; =============================================================================
bits 64

extern putc, puts, put_dec, put_hex, cls, set_color, getc
extern ext2_mount_root, find_interp, open_exec, close_exec, ex_interp_data, ex_interp_size
extern inode_data, inode_data_done, blk_count, blk_irqs, blk_sleeps
extern bh_count, bh_max, bh_hits, bh_misses, bh_bytes
extern ticks, cmd_mem, cmd_free, cmd_memtest, cmd_ls, cmd_cat, cmd_cd, cmd_pwd, exec_lookup, spawn, kwait
extern strace_on, tty_fg_pgrp, tty_reset, boot_cmdline, nx_mask, cpu_smep, cpu_smap

LINE_MAX equ 256

section .bss
line:       resb LINE_MAX
argv:       resq 32
pathbuf:    resb LINE_MAX + 8
cpubuf:     resb 64

section .rodata
banner:
    db 10
    db "   _  _     Frog OS 0.15 - x86_64", 10
    db "  (o)(o)    kernel Unix-like in assembly", 10
    db " (  __  )   compatibile (presto) con l'ABI Linux", 10
    db "  `----'    scrivi 'help' per i comandi", 10, 10, 0
prompt:     db "frog# ", 0
msg_unk:    db "frog: comando non trovato: ", 0
nl:         db 10, 0

help_text:
    db "Comandi disponibili:", 10
    db "  help          questo elenco", 10
    db "  echo TESTO    stampa TESTO", 10
    db "  clear         pulisce lo schermo", 10
    db "  uname [-a]    informazioni sul sistema", 10
    db "  mem           mappa della memoria fisica", 10
    db "  free          memoria usata e libera", 10
    db "  memtest       verifica allocatore e heap", 10
    db "  cpu           informazioni sulla CPU", 10
    db "  disco         dischi virtio, interrupt e buffer cache", 10
    db "  uptime        tempo dall'avvio", 10
    db "  sleep N       attende N secondi", 10
    db "  int3          prova un'eccezione recuperabile", 10
    db "  crash         provoca un page fault (panico)", 10
    db "  ls [PERCORSO] elenca file e cartelle", 10
    db "  cat FILE      mostra il contenuto di un file", 10
    db "  cd [CARTELLA] cambia cartella; pwd la mostra", 10
    db "  run PROG ARG  esegue un programma Linux (basta anche PROG ARG)", 10
    db "  strace PROG   esegue PROG mostrando le chiamate di sistema", 10
    db "  reboot        riavvia", 10
    db "  halt          spegne la macchina", 10, 0

uname_s:    db "Frog", 10, 0
uname_a:    db "Frog frog 6.1.0-frog-0.15 #15 Frog OS 0.15 x86_64 Frog", 10, 0
cpu_vendor: db "Produttore: ", 0
cpu_brand:  db "Modello:    ", 0
prot_msg:   db "Protezioni: W^X (anche nel kernel)", 0
prot_nx:    db " NX", 0
prot_smep:  db " SMEP", 0
prot_smap:  db " SMAP", 0
halt_msg:   db "Sistema arrestato. Ciao!", 10, 0
reboot_msg: db "Riavvio...", 10, 0

s_help:     db "help", 0
s_echo:     db "echo", 0
s_clear:    db "clear", 0
s_uname:    db "uname", 0
s_mem:      db "mem", 0
s_free:     db "free", 0
s_memtest:  db "memtest", 0
s_cpu:      db "cpu", 0
s_disco:    db "disco", 0
s_rootopt:  db "root=/dev/vd", 0
root_ok:    db "Frog: radice su /dev/vd", 0
root_ok2:   db " (ext2, lettura e scrittura)", 10, 0
root_fail:  db "Frog: non riesco a montare la radice (errore ", 0
root_fail2: db "): resto sull'initramfs", 10, 0
d_disks:    db "Dischi virtio: ", 0
d_irq:      db "  interrupt: ", 0
d_sleep:    db "  attese con il processo addormentato: ", 0
d_cache:    db "Buffer cache: ", 0
d_of:       db " blocchi, KiB usati/massimi: ", 0
d_slash:    db "/", 0
d_hits:     db "  trovati: ", 0
d_miss:     db "  letti dal disco: ", 0
s_reboot:   db "reboot", 0
s_halt:     db "halt", 0
s_uptime:   db "uptime", 0
s_sleep:    db "sleep", 0
s_int3:     db "int3", 0
s_crash:    db "crash", 0
s_ls:       db "ls", 0
s_cat:      db "cat", 0
s_cd:       db "cd", 0
s_pwd:      db "pwd", 0
run_acces:  db ": permesso negato", 10, 0
s_run:      db "run", 0
s_strace:   db "strace", 0
bin_prefix: db "bin/", 0
run_usage:  db "uso: run PROGRAMMA [ARGOMENTI...]", 10, 0
run_nf:     db ": file non trovato", 10, 0
run_noexec: db ": formato eseguibile non valido", 10, 0
run_nomem:  db ": memoria esaurita", 10, 0
run_err:    db ": errore ", 0
run_code1:  db "[", 0
run_code2:  db ": codice di uscita ", 0
run_code3:  db "]", 10, 0
colon_sp:   db "frog: ", 0
s_frogsh:   db "frogsh", 0
p_init1:    db "/sbin/init", 0
p_init2:    db "/bin/sh", 0
align 8
init_paths: dq p_init1, p_init2, 0
init_ended: db 10, "frog: init e' terminato, modalita' di emergenza (shell del kernel)", 10, 0
init_missing: db "frog: nessun /sbin/init: shell del kernel", 10, 0
up_msg:     db "acceso da ", 0
up_sec:     db " secondi (", 0
up_ticks:   db " tick del timer a 100 Hz)", 10, 0
sleep_usage: db "uso: sleep N  (secondi, 1-3600)", 10, 0
int3_after: db "...e la shell e' ancora viva.", 10, 0
crash_msg:  db "Leggo l'indirizzo 0x40000000 (meta' bassa: dei processi, vuota)...", 10, 0

align 8
cmd_table:
    dq s_help,   cmd_help
    dq s_echo,   cmd_echo
    dq s_clear,  cmd_clear
    dq s_uname,  cmd_uname
    dq s_mem,    cmd_mem
    dq s_free,   cmd_free
    dq s_memtest, cmd_memtest
    dq s_cpu,    cmd_cpu
    dq s_disco,  cmd_disco
    dq s_reboot, cmd_reboot
    dq s_halt,   cmd_halt
    dq s_uptime, cmd_uptime
    dq s_sleep,  cmd_sleep
    dq s_int3,   cmd_int3
    dq s_crash,  cmd_crash
    dq s_ls,     cmd_ls
    dq s_cat,    cmd_cat
    dq s_cd,     cmd_cd
    dq s_pwd,    cmd_pwd
    dq s_run,    cmd_run
    dq s_strace, cmd_strace
    dq 0, 0

section .text
global shell_main

; ----------------------------------------------------------------------------
; start_init: se la riga di comando del kernel non contiene "frogsh", avvia
; /sbin/init (o /bin/sh) come processo 1 e aspetta. Se finisce, o non c'e',
; si cade nella shell del kernel: la modalita' di emergenza.
start_init:
    call mount_root             ; root=/dev/vdX: la radice e' il disco
    mov rsi, boot_cmdline
.scan:
    cmp byte [rsi], 0
    je .try
    mov rdi, s_frogsh
    push rsi
.cmp:
    mov al, [rdi]
    test al, al
    jz .match
    cmp al, [rsi]
    jne .no
    inc rdi
    inc rsi
    jmp .cmp
.no:
    pop rsi
    inc rsi
    jmp .scan
.match:
    pop rsi
    ret                         ; "frogsh": direttamente la shell del kernel
.try:
    mov rsi, init_paths
.next:
    mov rdi, [rsi]
    test rdi, rdi
    jz .none
    push rsi
    mov [argv], rdi
    mov qword [argv + 8], 0
    call exec_lookup
    pop rsi
    cmp rax, -4095
    jb .found
    add rsi, 8
    jmp .next
.found:
    mov rdi, rax
    mov rdx, argv
    mov ecx, 1
    call spawn_inode
    test rax, rax
    js .none
    mov rdi, rax
    call kwait
    mov qword [tty_fg_pgrp], 0
    call tty_reset
    mov rsi, init_ended
    jmp puts
.none:
    mov rsi, init_missing
    jmp puts

; spawn_inode: rdi = inode del programma, rdx = argv, rcx = argc -> come spawn
; (il contenuto puo' venire dall'initramfs o essere letto da un disco ext2)
spawn_inode:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12, rdx
    mov r13, rcx
    call inode_data
    cmp rax, -4095
    jae .out
    mov r14, rax
    push r15
    push rbp
    xor r15d, r15d              ; ld.so, se il programma e' dinamico
    xor ebp, ebp
    mov rdi, r14
    mov rsi, [rbx + 16]
    call find_interp
    test rax, rax
    jz .static
    mov rdi, rax
    call open_exec
    cmp rax, -4095
    jae .done
    mov r15, rax
    mov rbp, rdx
.static:
    mov [ex_interp_data], rbp
    xor eax, eax
    test r15, r15
    jz .nosize
    mov rax, [r15 + 16]
.nosize:
    mov [ex_interp_size], rax
    mov rdi, r14
    mov rsi, [rbx + 16]         ; I_SIZE
    mov rdx, r12
    mov rcx, r13
    call spawn
    push rax
    mov rdi, r15
    mov rsi, rbp
    call close_exec
    pop rax
.done:
    pop rbp
    pop r15
    push rax
    mov rdi, rbx
    mov rsi, r14
    call inode_data_done
    pop rax
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; mount_root: se la riga di comando contiene root=/dev/vdX, l'ext2 di quel
; disco diventa "/" (dev, proc e tmp restano in RAM sopra di lui)
mount_root:
    push rbx
    mov rsi, boot_cmdline       ; "nosys": stampa le syscall non implementate
.ns:
    cmp byte [rsi], 0
    je .ns_done
    cmp dword [rsi], 'errs'
    jne .ns_no
    mov byte [strace_on], 3
.ns_no:
    cmp dword [rsi], 'nosy'
    jne .ns_next
    mov byte [strace_on], 2
.ns_next:
    inc rsi
    jmp .ns
.ns_done:
    mov rsi, boot_cmdline
.scan:
    cmp byte [rsi], 0
    je .out
    mov rdi, s_rootopt
    mov rbx, rsi
.cmp:
    mov al, [rdi]
    test al, al
    jz .match
    cmp al, [rsi]
    jne .no
    inc rdi
    inc rsi
    jmp .cmp
.no:
    lea rsi, [rbx + 1]
    jmp .scan
.match:
    movzx ebx, byte [rsi]
    sub ebx, 'a'
    cmp ebx, 3
    ja .out
    mov edi, ebx
    call ext2_mount_root
    test rax, rax
    jnz .fail
    mov rsi, root_ok
    call puts
    lea edi, [rbx + 'a']
    call putc
    mov rsi, root_ok2
    call puts
    jmp .out
.fail:
    neg rax
    push rax
    mov rsi, root_fail
    call puts
    pop rdi
    call put_dec
    mov rsi, root_fail2
    call puts
.out:
    pop rbx
    ret

shell_main:
    call start_init
    mov dil, 0x0A
    call set_color
    mov rsi, banner
    call puts
.loop:
    mov dil, 0x0E               ; prompt giallo
    call set_color
    mov rsi, prompt
    call puts
    mov dil, 0x07               ; input/output grigio
    call set_color
    call readline

    mov rsi, line
    call skip_spaces
    cmp byte [rsi], 0
    je .loop
    mov r12, rsi                ; inizio del comando

    mov rbx, cmd_table
.next:
    mov rdi, [rbx]
    test rdi, rdi
    jz .unknown
    mov rsi, r12
    call match_word
    test rax, rax
    jnz .found
    add rbx, 16
    jmp .next
.found:
    mov rsi, rax                ; argomenti
    call [rbx + 8]
    jmp .loop

.unknown:
    mov rsi, r12                ; e' un programma dell'initramfs?
    call run_line
    cmp rax, -2
    jne .loop
    mov rsi, msg_unk
    call puts
    mov r13, r12
.uw:
    movzx edi, byte [r13]
    test edi, edi
    jz .uw_end
    cmp edi, ' '
    je .uw_end
    call putc
    inc r13
    jmp .uw
.uw_end:
    mov edi, 10
    call putc
    jmp .loop

; ----------------------------------------------------------------------------
; readline: legge una riga in 'line' con eco e backspace
readline:
    push rbx
    xor ebx, ebx
.key:
    call getc
    cmp al, 10
    je .done
    cmp al, 8
    je .bs
    cmp al, 32
    jb .key
    cmp al, 126
    ja .key
    cmp ebx, LINE_MAX - 1
    jae .key
    mov [line + rbx], al
    inc ebx
    movzx edi, al
    call putc
    jmp .key
.bs:
    test ebx, ebx
    jz .key
    dec ebx
    mov edi, 8
    call putc
    mov edi, ' '
    call putc
    mov edi, 8
    call putc
    jmp .key
.done:
    mov byte [line + rbx], 0
    mov edi, 10
    call putc
    pop rbx
    ret

; ----------------------------------------------------------------------------
; skip_spaces: rsi -> primo carattere non spazio
skip_spaces:
    cmp byte [rsi], ' '
    jne .end
    inc rsi
    jmp skip_spaces
.end:
    ret

; ----------------------------------------------------------------------------
; match_word: rsi = input, rdi = nome comando
; ritorna rax = puntatore agli argomenti, oppure 0
match_word:
    mov rdx, rsi
.cmp:
    mov al, [rdi]
    test al, al
    jz .end_name
    cmp al, [rdx]
    jne .no
    inc rdi
    inc rdx
    jmp .cmp
.end_name:
    mov al, [rdx]
    cmp al, ' '
    je .yes
    test al, al
    je .yes
.no:
    xor eax, eax
    ret
.yes:
    mov rsi, rdx
    call skip_spaces
    mov rax, rsi
    ret

; ============================================================================
;  Comandi (rsi = argomenti)
; ============================================================================
cmd_help:
    mov rsi, help_text
    jmp puts

cmd_echo:
    call puts
    mov rsi, nl
    jmp puts

cmd_clear:
    jmp cls

cmd_uname:
    cmp word [rsi], '-a'
    je .all
    mov rsi, uname_s
    jmp puts
.all:
    mov rsi, uname_a
    jmp puts

cmd_disco:
    mov rsi, d_disks
    call puts
    mov rdi, [blk_count]
    call put_dec
    mov rsi, d_irq
    call puts
    mov rdi, [blk_irqs]
    call put_dec
    mov rsi, d_sleep
    call puts
    mov rdi, [blk_sleeps]
    call put_dec
    mov rsi, nl
    call puts
    mov rsi, d_cache
    call puts
    mov rdi, [bh_count]
    call put_dec
    mov rsi, d_of
    call puts
    mov rdi, [bh_bytes]
    shr rdi, 10
    call put_dec
    mov rsi, d_slash
    call puts
    mov rdi, [bh_max]
    shr rdi, 10
    call put_dec
    mov rsi, d_hits
    call puts
    mov rdi, [bh_hits]
    call put_dec
    mov rsi, d_miss
    call puts
    mov rdi, [bh_misses]
    call put_dec
    mov rsi, nl
    jmp puts

cmd_cpu:
    call cpu_prot
    push rbx
    xor eax, eax
    cpuid
    mov [cpubuf], ebx
    mov [cpubuf + 4], edx
    mov [cpubuf + 8], ecx
    mov byte [cpubuf + 12], 0
    mov rsi, cpu_vendor
    call puts
    mov rsi, cpubuf
    call puts
    mov rsi, nl
    call puts

    mov eax, 0x80000000
    cpuid
    cmp eax, 0x80000004
    jb .end
    mov rdi, cpubuf
    mov r8d, 0x80000002
.brand:
    mov eax, r8d
    cpuid
    mov [rdi], eax
    mov [rdi + 4], ebx
    mov [rdi + 8], ecx
    mov [rdi + 12], edx
    add rdi, 16
    inc r8d
    cmp r8d, 0x80000005
    jne .brand
    mov byte [rdi], 0
    mov rsi, cpu_brand
    call puts
    mov rsi, cpubuf
    call skip_spaces
    call puts
    mov rsi, nl
    call puts
.end:
    pop rbx
    ret

cmd_reboot:
    mov rsi, reboot_msg
    call puts
.wait:
    in al, 0x64
    test al, 2
    jnz .wait
    mov al, 0xFE                ; pulse reset line del controller 8042
    out 0x64, al
    cli
    hlt

cmd_halt:
    mov rsi, halt_msg
    call puts
    mov dx, 0x604               ; spegnimento ACPI di QEMU (q35/piix moderni)
    mov ax, 0x2000
    out dx, ax
    mov dx, 0xB004              ; Bochs / QEMU vecchi
    out dx, ax
.hang:
    cli
    hlt
    jmp .hang

; ----------------------------------------------------------------------------
cmd_uptime:
    push rbx
    mov rbx, [ticks]
    mov rsi, up_msg
    call puts
    mov rax, rbx
    xor edx, edx
    mov ecx, 100
    div rcx
    push rdx
    mov rdi, rax
    call put_dec
    mov edi, '.'
    call putc
    pop rdi
    cmp rdi, 10
    jae .two
    push rdi
    mov edi, '0'
    call putc
    pop rdi
.two:
    call put_dec
    mov rsi, up_sec
    call puts
    mov rdi, rbx
    call put_dec
    mov rsi, up_ticks
    call puts
    pop rbx
    ret

; parse_dec: rsi = testo -> rax = numero, CF=1 se non c'e' nessuna cifra
parse_dec:
    xor eax, eax
    xor ecx, ecx
.d:
    movzx edx, byte [rsi]
    sub edx, '0'
    cmp edx, 9
    ja .end
    imul rax, rax, 10
    add rax, rdx
    inc rsi
    inc ecx
    jmp .d
.end:
    cmp ecx, 1                  ; CF=1 se ecx == 0
    ret

cmd_sleep:
    call parse_dec
    jc .usage
    test rax, rax
    jz .usage
    cmp rax, 3600
    ja .usage
    imul rax, rax, 100
    add rax, [ticks]
.wait:
    hlt                         ; il timer ci sveglia ogni 10 ms
    cmp [ticks], rax
    jb .wait
    ret
.usage:
    mov rsi, sleep_usage
    jmp puts

cmd_int3:
    int3
    mov rsi, int3_after
    jmp puts

cmd_crash:
    mov rsi, crash_msg
    call puts
    mov rax, 0x40000000
    mov rax, [rax]
    ret

; ============================================================================
;  Esecuzione di programmi
; ============================================================================
; run_line: rsi = riga "PROG ARG..." (viene spezzata in place).
; Cerca PROG nell'initramfs (anche come bin/PROG) e lo esegue.
; rax = -2 (ENOENT) se il programma non esiste, altrimenti 0.
run_line:
    push rbx
    push r12
    xor ebx, ebx                ; argc
.arg:
    call skip_spaces
    cmp byte [rsi], 0
    je .parsed
    cmp ebx, 31
    jae .parsed
    mov [argv + rbx*8], rsi
    inc ebx
.word:
    mov al, [rsi]
    test al, al
    jz .parsed
    cmp al, ' '
    je .cut
    inc rsi
    jmp .word
.cut:
    mov byte [rsi], 0
    inc rsi
    jmp .arg
.parsed:
    mov qword [argv + rbx*8], 0
    mov rax, -2
    test ebx, ebx
    jz .out
    mov rdi, [argv]
    call exec_lookup            ; nome senza '/': cercato in /bin
    cmp rax, -2
    je .out                     ; -ENOENT: lo dice il chiamante
    cmp rax, -4095
    jb .found
    mov r12, rax
    jmp .error
.found:
    mov rdi, rax
    mov rdx, argv
    mov rcx, rbx
    call spawn_inode            ; nuovo processo in primo piano
    mov r12, rax
    test rax, rax
    js .error
    mov rdi, rax
    call kwait                  ; la shell del kernel aspetta che finisca
    mov qword [tty_fg_pgrp], 0
    push rax
    call tty_reset
    pop rax
    mov ecx, eax                ; stato di wait: segnale o codice di uscita
    and ecx, 0x7F
    jz .exited
    lea r12d, [ecx + 128]       ; ucciso dal segnale N: come bash, 128 + N
    jmp .code
.exited:
    shr eax, 8
    and eax, 0xFF
    mov r12d, eax
.code:
    test r12d, r12d
    jz .ok
    mov rsi, run_code1          ; uscito con un codice diverso da 0
    call puts
    mov rsi, [argv]
    call puts
    mov rsi, run_code2
    call puts
    mov rdi, r12
    call put_dec
    mov rsi, run_code3
    call puts
    jmp .ok
.error:
    mov rsi, colon_sp
    call puts
    mov rsi, [argv]
    call puts
    mov rsi, run_noexec
    cmp r12, -8
    je .msg
    mov rsi, run_nomem
    cmp r12, -12
    je .msg
    mov rsi, run_acces
    cmp r12, -13
    je .msg
    mov rsi, run_err
    call puts
    mov rdi, r12
    neg rdi
    call put_dec
    mov rsi, nl
.msg:
    call puts
.ok:
    xor eax, eax
.out:
    pop r12
    pop rbx
    ret

cmd_run:
    cmp byte [rsi], 0
    je .usage
    push rsi
    call run_line
    pop rsi
    cmp rax, -2
    jne .done
    push rsi
    mov rsi, colon_sp
    call puts
    pop rsi
    call puts                   ; argv[0], gia' terminato da run_line
    mov rsi, run_nf
    call puts
.done:
    ret
.usage:
    mov rsi, run_usage
    jmp puts

cmd_strace:
    cmp byte [rsi], 0
    je cmd_run.usage
    mov byte [strace_on], 1
    call cmd_run
    mov byte [strace_on], 0
    ret

; cpu_prot: elenca le protezioni della memoria attive
cpu_prot:
    mov rsi, prot_msg
    call puts
    cmp qword [nx_mask], 0
    je .p1
    mov rsi, prot_nx
    call puts
.p1:
    cmp byte [cpu_smep], 0
    je .p2
    mov rsi, prot_smep
    call puts
.p2:
    cmp byte [cpu_smap], 0
    je .p3
    mov rsi, prot_smap
    call puts
.p3:
    mov rsi, nl
    jmp puts
