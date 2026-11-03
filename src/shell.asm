; =============================================================================
;  Frog OS - shell.asm
;  Shell minima integrata nel kernel (verrà spostata in userspace come /bin/sh
;  quando avremo processi e syscall Linux).
; =============================================================================
bits 64

extern putc, puts, put_dec, put_hex, cls, set_color, getc
extern mb_info_ptr, ticks

LINE_MAX equ 256

section .bss
line:       resb LINE_MAX
cpubuf:     resb 64

section .rodata
banner:
    db 10
    db "   _  _     Frog OS 0.2 - x86_64", 10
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
    db "  mem           memoria rilevata", 10
    db "  cpu           informazioni sulla CPU", 10
    db "  uptime        tempo dall'avvio", 10
    db "  sleep N       attende N secondi", 10
    db "  int3          prova un'eccezione recuperabile", 10
    db "  crash         provoca un page fault (panico)", 10
    db "  reboot        riavvia", 10
    db "  halt          spegne la macchina", 10, 0

uname_s:    db "Frog", 10, 0
uname_a:    db "Frog frog 0.2.0 #2 SMP x86_64 Frog", 10, 0
mem_kb1:    db "Memoria bassa: ", 0
mem_kb2:    db " KiB, memoria alta: ", 0
mem_kb3:    db " KiB (totale ~", 0
mem_mb:     db " MiB)", 10, 0
mem_na:     db "Il bootloader non ha fornito informazioni sulla memoria.", 10, 0
cpu_vendor: db "Produttore: ", 0
cpu_brand:  db "Modello:    ", 0
halt_msg:   db "Sistema arrestato. Ciao!", 10, 0
reboot_msg: db "Riavvio...", 10, 0

s_help:     db "help", 0
s_echo:     db "echo", 0
s_clear:    db "clear", 0
s_uname:    db "uname", 0
s_mem:      db "mem", 0
s_cpu:      db "cpu", 0
s_reboot:   db "reboot", 0
s_halt:     db "halt", 0
s_uptime:   db "uptime", 0
s_sleep:    db "sleep", 0
s_int3:     db "int3", 0
s_crash:    db "crash", 0
up_msg:     db "acceso da ", 0
up_sec:     db " secondi (", 0
up_ticks:   db " tick del timer a 100 Hz)", 10, 0
sleep_usage: db "uso: sleep N  (secondi, 1-3600)", 10, 0
int3_after: db "...e la shell e' ancora viva.", 10, 0
crash_msg:  db "Leggo l'indirizzo 0x40000000 (oltre il primo GiB mappato)...", 10, 0

align 8
cmd_table:
    dq s_help,   cmd_help
    dq s_echo,   cmd_echo
    dq s_clear,  cmd_clear
    dq s_uname,  cmd_uname
    dq s_mem,    cmd_mem
    dq s_cpu,    cmd_cpu
    dq s_reboot, cmd_reboot
    dq s_halt,   cmd_halt
    dq s_uptime, cmd_uptime
    dq s_sleep,  cmd_sleep
    dq s_int3,   cmd_int3
    dq s_crash,  cmd_crash
    dq 0, 0

section .text
global shell_main

; ----------------------------------------------------------------------------
shell_main:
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

cmd_mem:
    push rbx
    mov ebx, [mb_info_ptr]
    test ebx, ebx
    jz .na
    test dword [rbx], 1         ; flag 0: mem_lower/mem_upper validi
    jz .na
    mov rsi, mem_kb1
    call puts
    mov edi, [rbx + 4]
    call put_dec
    mov rsi, mem_kb2
    call puts
    mov edi, [rbx + 8]
    call put_dec
    mov rsi, mem_kb3
    call puts
    mov edi, [rbx + 8]
    add rdi, 1024
    shr rdi, 10
    call put_dec
    mov rsi, mem_mb
    call puts
    pop rbx
    ret
.na:
    mov rsi, mem_na
    call puts
    pop rbx
    ret

cmd_cpu:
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
