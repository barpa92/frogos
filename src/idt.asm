; =============================================================================
;  Frog OS - idt.asm
;  IDT a 64 bit, eccezioni CPU (0-31) con dump dei registri, IRQ hardware
;  (32-47) tramite PIC 8259 rimappato, timer PIT a 100 Hz.
; =============================================================================
bits 64

extern putc, puts, put_hex, put_dec, set_color, proc_fault
extern wakeup, preempt, check_kill, timer_chan, poll_chan, signal_deliver, timer_deadlines, net_tick, fine_deadlines
extern gui_tick, alsa_tick
extern cur_task, in_idle, cpu_user, cpu_sys, cpu_idle, cow_fault, lazy_fault

KERNEL_CS   equ 0x08
PIC1_CMD    equ 0x20
PIC1_DATA   equ 0x21
PIC2_CMD    equ 0xA0
PIC2_DATA   equ 0xA1
PIT_HZ      equ 1000            ; 1 ms: le attese brevi (futex, poll, nanosleep) finiscono in tempo;
                                ; il resto (ticks, preemption, grafica, rete) va ogni 10 interrupt
PIT_DIVISOR equ 1193182 / PIT_HZ

; offset nel frame salvato da isr_common
F_R15 equ 0
F_RAX equ 112
F_VEC equ 120
F_ERR equ 128
F_RIP equ 136
F_CS  equ 144
F_FLG equ 152
F_RSP equ 160
F_SS  equ 168

; ----------------------------------------------------------------------------
section .bss
align 16
idt:        resb 16 * 48
global ticks, mticks
ticks:      resq 1              ; centesimi di secondo dall'avvio
mticks:     resq 1              ; millisecondi dall'avvio
subtick:    resb 1              ; interrupt che mancano al prossimo tick da 10 ms
fine_woke:  resb 1              ; l'ultimo interrupt ha svegliato qualcuno

section .data
global uaccess_fixup
uaccess_fixup: dq 0             ; != 0: un #PF del kernel salta qui invece del panico
idt_ptr:
    dw 16 * 48 - 1
    dq idt
irq_table:  times 16 dq 0
irq_table2: times 16 dq 0           ; secondo gestore: linee PCI condivise

; ----------------------------------------------------------------------------
section .rodata
exc_de: db "#DE Divisione per zero", 0
exc_db: db "#DB Debug", 0
exc_nm: db "NMI", 0
exc_bp: db "#BP Breakpoint", 0
exc_of: db "#OF Overflow", 0
exc_br: db "#BR Bound range", 0
exc_ud: db "#UD Istruzione non valida", 0
exc_nd: db "#NM Dispositivo non disponibile", 0
exc_df: db "#DF Double fault", 0
exc_co: db "Coprocessor segment overrun", 0
exc_ts: db "#TS TSS non valido", 0
exc_np: db "#NP Segmento non presente", 0
exc_ss: db "#SS Errore di stack", 0
exc_gp: db "#GP Protezione generale", 0
exc_pf: db "#PF Page fault", 0
exc_rs: db "Riservata", 0
exc_mf: db "#MF Errore x87", 0
exc_ac: db "#AC Allineamento", 0
exc_mc: db "#MC Machine check", 0
exc_xm: db "#XM Errore SIMD", 0
exc_ve: db "#VE Virtualizzazione", 0
exc_cp: db "#CP Control protection", 0

align 8
exc_names:
    dq exc_de, exc_db, exc_nm, exc_bp, exc_of, exc_br, exc_ud, exc_nd
    dq exc_df, exc_co, exc_ts, exc_np, exc_ss, exc_gp, exc_pf, exc_rs
    dq exc_mf, exc_ac, exc_mc, exc_xm, exc_ve, exc_cp, exc_rs, exc_rs
    dq exc_rs, exc_rs, exc_rs, exc_rs, exc_rs, exc_rs, exc_rs, exc_rs

; nomi dei registri e offset nel frame, per il dump
r_rax: db "RAX", 0
r_rbx: db "RBX", 0
r_rcx: db "RCX", 0
r_rdx: db "RDX", 0
r_rsi: db "RSI", 0
r_rdi: db "RDI", 0
r_rbp: db "RBP", 0
r_rsp: db "RSP", 0
r_r8:  db "R8 ", 0
r_r9:  db "R9 ", 0
r_r10: db "R10", 0
r_r11: db "R11", 0
r_r12: db "R12", 0
r_r13: db "R13", 0
r_r14: db "R14", 0
r_r15: db "R15", 0
r_rip: db "RIP", 0
r_flg: db "FLG", 0
r_err: db "ERR", 0
align 8
reg_list:
    dq r_rax, 112, r_rbx, 104, r_rcx, 96,  r_rdx, 88
    dq r_rsi, 80,  r_rdi, 72,  r_rbp, 64,  r_rsp, F_RSP
    dq r_r8,  56,  r_r9,  48,  r_r10, 40,  r_r11, 32
    dq r_r12, 24,  r_r13, 16,  r_r14, 8,   r_r15, 0
    dq r_rip, F_RIP, r_flg, F_FLG, r_err, F_ERR
    dq 0, 0

panic_hdr:  db 10, "*** PANICO DEL KERNEL: ", 0
panic_vec:  db " (vettore ", 0
panic_end:  db ")", 10, 0
cr2_msg:    db "CR2=", 0
eq_msg:     db "=", 0
sep_msg:    db "  ", 0
halt_msg:   db 10, "Sistema fermato. La rana e' caduta dallo stagno.", 10, 0
bp_msg:     db "[int3] breakpoint a RIP=", 0
nl:         db 10, 0

; ----------------------------------------------------------------------------
;  Stub per ogni vettore: uniformano lo stack (codice errore fittizio dove la
;  CPU non lo spinge) e saltano al gestore comune.
; ----------------------------------------------------------------------------
section .text

%macro ISR_NOERR 1
isr%1:
    push qword 0
    push qword %1
    jmp isr_common
%endmacro

%macro ISR_ERR 1
isr%1:
    push qword %1
    jmp isr_common
%endmacro

%assign v 0
%rep 48
  %if v == 8 || v == 10 || v == 11 || v == 12 || v == 13 || v == 14 || v == 17 || v == 21 || v == 29 || v == 30
    ISR_ERR v
  %else
    ISR_NOERR v
  %endif
  %assign v v+1
%endrep

isr_stubs:
%assign v 0
%rep 48
    dq isr %+ v
  %assign v v+1
%endrep

isr_common:
    push rax
    push rbx
    push rcx
    push rdx
    push rsi
    push rdi
    push rbp
    push r8
    push r9
    push r10
    push r11
    push r12
    push r13
    push r14
    push r15
    cld
    mov rdi, rsp
    call isr_dispatch
isr_return:                     ; uscita comune (anche per syscall con segnali)
    pop r15
    pop r14
    pop r13
    pop r12
    pop r11
    pop r10
    pop r9
    pop r8
    pop rbp
    pop rdi
    pop rsi
    pop rdx
    pop rcx
    pop rbx
    pop rax
    add rsp, 16                 ; vettore + codice errore
    iretq

; ----------------------------------------------------------------------------
; isr_dispatch: rdi = frame
isr_dispatch:
    push rbx
    mov rbx, rdi
    mov rax, [rbx + F_VEC]
    cmp rax, 32
    jb .exception

    ; --- IRQ hardware ---
    mov rcx, [irq_table + rax*8 - 32*8]
    test rcx, rcx
    jz .eoi
    mov rdi, rbx
    call rcx
    mov rax, [rbx + F_VEC]
    mov rcx, [irq_table2 + rax*8 - 32*8]
    test rcx, rcx
    jz .eoi
    mov rdi, rbx
    call rcx
.eoi:
    mov rax, [rbx + F_VEC]
    cmp rax, 40
    jb .eoi_master
    mov al, 0x20
    out PIC2_CMD, al
.eoi_master:
    mov al, 0x20
    out PIC1_CMD, al
    test byte [rbx + F_CS], 3   ; si torna nel ring 3?
    jz .irq_out
    cmp qword [rbx + F_VEC], 32
    jne .irq_kill
    cmp byte [subtick], 10      ; timer: ogni 10 ms tocca a un altro processo,
    je .pre                     ; o subito se una scadenza ha svegliato qualcuno
    cmp byte [fine_woke], 0
    je .irq_kill
.pre:
    call preempt
    jmp .irq_kill
.irq_kill:
    call check_kill             ; es. Ctrl-C mentre il processo calcola
    mov rdi, rbx
    call signal_deliver         ; gestori di segnale in attesa
.irq_out:
    pop rbx
    ret

.exception:
    cmp rax, 14
    jne .not_cow
    test qword [rbx + F_ERR], 1 ; pagina assente: una pagina pigra di mmap?
    jnz .present
    mov rdi, cr2
    mov rcx, 0x0000800000000000
    cmp rdi, rcx
    jae .not_lazy
    mov rsi, rbx
    call lazy_fault
    test rax, rax
    jz .not_lazy
    pop rbx
    ret                         ; ora la pagina c'e': si ripete l'istruzione
.not_lazy:
    mov rax, [rbx + F_VEC]
    jmp .not_cow
.present:
    cmp rax, 14                 ; scrittura su una pagina copy-on-write?
    jne .not_cow                ; (dal programma o dal kernel che scrive
    mov rcx, [rbx + F_ERR]      ;  nella sua memoria, es. un frame di segnale)
    and ecx, 3
    cmp ecx, 3                  ; presente + scrittura
    jne .not_cow
    mov rdi, cr2
    mov rcx, 0x0000800000000000
    cmp rdi, rcx
    jae .not_cow
    call cow_fault
    test rax, rax
    jz .cow_failed
    pop rbx
    ret                         ; si ripete l'istruzione
.cow_failed:
    mov rax, [rbx + F_VEC]
.not_cow:
    test byte [rbx + F_CS], 3   ; dal ring 3? muore solo il processo
    jz .kernel_exc
.fatal:
    mov rdi, rbx
    call proc_fault             ; ritorna solo se c'e' un gestore del segnale
    pop rbx
    ret
.kernel_exc:
    cmp rax, 14                 ; #PF mentre il kernel legge memoria utente?
    jne .not_uaccess
    mov rcx, [uaccess_fixup]
    test rcx, rcx
    jz .not_uaccess
    mov [rbx + F_RIP], rcx      ; riprendi dal codice di recupero (-EFAULT)
    mov qword [uaccess_fixup], 0
    pop rbx
    ret
.not_uaccess:
    cmp rax, 3                  ; breakpoint: recuperabile, continua
    jne panic
    mov rsi, bp_msg
    call puts
    mov rdi, [rbx + F_RIP]
    call put_hex
    mov rsi, nl
    call puts
    pop rbx
    ret

; ----------------------------------------------------------------------------
; panic: rbx = frame. Non ritorna.
panic:
    mov dil, 0x4F               ; bianco su rosso
    call set_color
    mov rsi, panic_hdr
    call puts
    mov rax, [rbx + F_VEC]
    mov rsi, [exc_names + rax*8]
    call puts
    mov rsi, panic_vec
    call puts
    mov rdi, [rbx + F_VEC]
    call put_dec
    mov rsi, panic_end
    call puts

    mov dil, 0x0F
    call set_color
    mov r12, reg_list
    xor r13d, r13d              ; registri sulla riga corrente
.reg:
    mov rsi, [r12]
    test rsi, rsi
    jz .regs_done
    call puts
    mov rsi, eq_msg
    call puts
    mov rax, [r12 + 8]
    mov rdi, [rbx + rax]
    call put_hex
    add r12, 16
    inc r13d
    cmp r13d, 3
    jne .same_line
    xor r13d, r13d
    mov edi, 10
    call putc
    jmp .reg
.same_line:
    mov rsi, sep_msg
    call puts
    jmp .reg
.regs_done:
    cmp qword [rbx + F_VEC], 14
    jne .halt
    mov rsi, cr2_msg
    call puts
    mov rdi, cr2
    call put_hex
.halt:
    mov dil, 0x0C
    call set_color
    mov rsi, halt_msg
    call puts
.hang:
    cli
    hlt
    jmp .hang

; ============================================================================
global idt_init, irq_install, isr_return

; idt_init: costruisce l'IDT, rimappa il PIC, avvia il timer.
; Gli interrupt restano disabilitati: li abilita il chiamante con sti.
idt_init:
    xor ecx, ecx
.entry:
    mov rax, [isr_stubs + rcx*8]
    mov rdx, rcx
    shl rdx, 4
    lea rdi, [idt + rdx]
    mov [rdi], ax                       ; offset 0..15
    mov word [rdi + 2], KERNEL_CS
    mov byte [rdi + 4], 0               ; IST
    mov byte [rdi + 5], 0x8E            ; presente, DPL 0, interrupt gate
    shr rax, 16
    mov [rdi + 6], ax                   ; offset 16..31
    shr rax, 16
    mov [rdi + 8], eax                  ; offset 32..63
    mov dword [rdi + 12], 0
    inc ecx
    cmp ecx, 48
    jne .entry
    mov byte [idt + 8*16 + 4], 1        ; #DF su IST1: stack sicuramente valido
    lidt [idt_ptr]

    ; --- PIC: IRQ 0-7 -> vettori 32-39, IRQ 8-15 -> 40-47 ---
    mov al, 0x11                        ; ICW1: init + ICW4
    out PIC1_CMD, al
    out PIC2_CMD, al
    mov al, 32                          ; ICW2: offset
    out PIC1_DATA, al
    mov al, 40
    out PIC2_DATA, al
    mov al, 4                           ; ICW3: slave su IRQ2
    out PIC1_DATA, al
    mov al, 2
    out PIC2_DATA, al
    mov al, 1                           ; ICW4: modo 8086
    out PIC1_DATA, al
    out PIC2_DATA, al
    mov al, 0xFF                        ; tutto mascherato finché non serve
    out PIC1_DATA, al
    out PIC2_DATA, al

    ; --- PIT canale 0, modo 3, 1000 Hz ---
    mov al, 0x36
    out 0x43, al
    mov ax, PIT_DIVISOR
    out 0x40, al
    mov al, ah
    out 0x40, al
    mov rdi, 0
    mov rsi, timer_irq
    jmp irq_install

; irq_install: rdi = numero IRQ (0-15), rsi = gestore (riceve rdi = frame)
irq_install:
    mov rax, [irq_table + rdi*8]
    test rax, rax
    jz .first
    cmp rax, rsi
    je .first
    mov [irq_table2 + rdi*8], rsi       ; linea gia' usata: gestori in catena
    ret
.first:
    mov [irq_table + rdi*8], rsi
    mov ecx, edi
    cmp ecx, 8
    jb .master
    sub ecx, 8
    in al, PIC2_DATA
    btr eax, ecx
    out PIC2_DATA, al
    mov ecx, 2                          ; la cascata deve essere aperta
.master:
    in al, PIC1_DATA
    btr eax, ecx
    out PIC1_DATA, al
    ret

timer_irq:                      ; rdi = frame interrotto
    inc qword [mticks]
    push rdi
    call fine_deadlines         ; attese a tempo scadute (al millisecondo)
    pop rdi
    mov [fine_woke], al
    dec byte [subtick]
    jle .tick
    ret
.tick:
    mov byte [subtick], 10
    inc qword [ticks]
    mov rax, [cur_task]         ; contabilita' del tempo di CPU (per top)
    test byte [rdi + F_CS], 3
    jz .kernel
    inc qword [rax + 3360]      ; T_UTIME
    inc qword [cpu_user]
    jmp .counted
.kernel:
    cmp byte [in_idle], 0
    jne .idle
    cmp qword [rax + 8], 0      ; il task 0 (shell del kernel) aspetta: inattivo
    je .idle
    inc qword [rax + 3368]      ; T_STIME
    inc qword [cpu_sys]
    jmp .counted
.idle:
    inc qword [cpu_idle]
.counted:
    call alsa_tick              ; ALSA: posizione e descrittori della scheda
    mov rdi, timer_chan         ; nanosleep e poll ricontrollano le scadenze
    call wakeup
    mov rdi, poll_chan
    call wakeup
    call timer_deadlines        ; futex con scadenza
    call net_tick               ; ritrasmissioni e scadenze del TCP
    jmp gui_tick                ; schermo grafico: ricompone cio' che e' cambiato
