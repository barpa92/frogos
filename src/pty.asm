; =============================================================================
;  Frog OS - pty.asm: pseudo-terminali (come devpts di Linux)
;    - open("/dev/ptmx") crea un terminale nuovo e ne restituisce il capo
;      "master" (l'emulatore di terminale); il capo "slave" e' /dev/pts/N
;      (la shell e i suoi programmi)
;    - disciplina di linea per terminale: modo canonico con cancellazione,
;      eco, ICRNL/ONLCR, Ctrl-C / Ctrl-\ / Ctrl-Z al gruppo in primo piano,
;      Ctrl-D, modo raw con VMIN
;    - termios, dimensioni della finestra (SIGWINCH), gruppo in primo piano,
;      terminale di controllo (/dev/tty), SIGHUP alla chiusura
;  Tutto avviene dentro chiamate di sistema (mai dagli interrupt), e il kernel
;  non si interrompe da solo: non servono sezioni critiche.
;  Un terminale = un solo blocco di memoria: struttura + i suoi tre buffer.
; =============================================================================
bits 64
%include "vfs.inc"
%include "task.inc"

extern kmalloc, kfree, inode_new, inode_put, file_new, file_put, fd_alloc, fd_cloexec
extern copy_to_user, copy_from_user, sleep_on, wakeup, poll_chan, signal_pending
extern cur_task, kill_group, dir_add, dir_remove, namei, root_inode

NPTY        equ 32
INSZ        equ 4096            ; tasti in attesa di essere letti
LINESZ      equ 1024            ; la riga che si sta scrivendo (modo canonico)
OUTSZ       equ 8192            ; uscita dei programmi in attesa dell'emulatore

P_INDEX     equ 0               ; dword
P_FLAGS     equ 4               ; dword: PF_*
P_SOPEN     equ 8               ; dword: file aperti sul capo slave
P_PGRP      equ 16              ; gruppo in primo piano
P_SID       equ 24
P_TERMIOS   equ 32              ; 36 byte: iflag, oflag, cflag, lflag, line, cc[19]
P_WINSZ     equ 72              ; righe, colonne, pixel
P_IHEAD     equ 80
P_ILEN      equ 88
P_IAVAIL    equ 96              ; (canonico) byte di righe complete
P_EOFS      equ 104             ; dword: Ctrl-D su riga vuota, non ancora letti
P_LLEN      equ 112
P_OHEAD     equ 120
P_OLEN      equ 128
P_SINODE    equ 136
P_IN        equ 144
P_LINE      equ P_IN + INSZ
P_OUT       equ P_LINE + LINESZ
P_SIZEOF    equ P_OUT + OUTSZ

PF_MCLOSED  equ 1               ; l'emulatore ha chiuso
PF_SOPENED  equ 2               ; lo slave e' stato aperto almeno una volta

T_IFLAG     equ P_TERMIOS
T_OFLAG     equ P_TERMIOS + 4
T_LFLAG     equ P_TERMIOS + 12
T_CC        equ P_TERMIOS + 17
ISIG        equ 1
ICANON      equ 2
ECHO        equ 8
ECHOE       equ 0x10
ECHONL      equ 0x40
NOFLSH      equ 0x80
ECHOCTL     equ 0x200
INLCR       equ 0x40
IGNCR       equ 0x80
ICRNL       equ 0x100
OPOST       equ 1
ONLCR       equ 4
SIGHUP      equ 1
SIGINT      equ 2
SIGQUIT     equ 3
SIGCONT     equ 18
SIGTSTP     equ 20
SIGWINCH    equ 28
EIO         equ 5
EINTR       equ 4
EAGAIN      equ 11
POLLIN      equ 1
POLLOUT     equ 4
POLLHUP     equ 0x10

section .data
pts_dir:    dq 0

section .rodata
s_ptsdir:   db "dev/pts", 0
def_termios:
    dd 0x500, 0x5, 0xBF, 0x8A3B
    db 0
    db 3, 28, 127, 21, 4, 0, 1, 0, 17, 19, 26, 0, 18, 15, 23, 22, 0, 0, 0

section .bss
pty_table:  resq NPTY

section .text
global pty_open, pty_opened, pty_release, pty_mread, pty_mwrite, pty_sread, pty_swrite
global pty_poll, pty_ioctl, pty_ctty_inode

; pty_of: rdi = inode di un capo -> rbx = terminale (0 = sparito)
pty_of:
    mov rbx, [rdi + I_RDEV]
    and ebx, NPTY - 1
    mov rbx, [pty_table + rbx*8]
    ret

wake_all:                       ; rbx
    mov rdi, rbx
    call wakeup
    lea rdi, [rbx + 8]
    call wakeup
    lea rdi, [rbx + 16]
    call wakeup
    mov rdi, poll_chan
    jmp wakeup

; wait_on: rdi = canale -> rax = 0 dopo il risveglio, -EINTR se c'e' un segnale
wait_on:
    push rdi
    call signal_pending
    pop rdi
    test rax, rax
    jnz .intr
    call sleep_on
    xor eax, eax
    ret
.intr:
    mov rax, -EINTR
    ret

; ============================================================================
;  Apertura e chiusura
; ============================================================================
; pty_open: rdi = inode appena trovato da open -> rax = inode da aprire:
; lo stesso, oppure il master di un terminale nuovo (/dev/ptmx), oppure lo
; slave del terminale di controllo (/dev/tty); -errno se non si puo'.
pty_open:
    mov rax, rdi
    mov ecx, [rdi + I_MODE]
    and ecx, S_IFMT
    cmp ecx, S_IFCHR
    jne .ret
    cmp qword [rdi + I_DEV], DEV_PTMX
    je .new
    cmp qword [rdi + I_DEV], DEV_CONSOLE
    jne .ret
    cmp qword [rdi + I_RDEV], 0x500     ; /dev/tty
    jne .ret
    push rdi
    call pty_ctty_inode
    pop rdi
    test rax, rax
    jnz .ret
    mov rax, rdi
.ret:
    ret
.new:
    push rbx
    push r12
    push r13
    xor r12d, r12d
.slot:
    cmp qword [pty_table + r12*8], 0
    je .free
    inc r12d
    cmp r12d, NPTY
    jb .slot
    mov rax, -ENOSPC
    jmp .out
.free:
    mov edi, P_SIZEOF
    call kmalloc
    test rax, rax
    jz .nomem
    mov rbx, rax
    mov rdi, rax
    xor eax, eax
    mov ecx, P_IN / 8
    rep stosq
    mov [rbx + P_INDEX], r12d
    lea rdi, [rbx + P_TERMIOS]
    mov rsi, def_termios
    mov ecx, 36
    rep movsb
    mov dword [rbx + P_WINSZ], (80 << 16) | 24
    mov edi, S_IFCHR | 0o620    ; lo slave: /dev/pts/N
    call inode_new
    test rax, rax
    jz .nomem1
    mov r13, rax
    mov qword [r13 + I_DEV], DEV_PTS
    mov eax, 0x8800
    or eax, r12d
    mov [r13 + I_RDEV], rax     ; major 136, come Linux
    mov rax, [cur_task]
    mov eax, [rax + T_EUID]
    mov [r13 + I_UID], eax
    mov [rbx + P_SINODE], r13
    call pts_directory
    test rax, rax
    jz .nomem2
    sub rsp, 16
    mov rdi, rsp                ; il nome: l'indice in decimale
    mov eax, r12d
    xor edx, edx
    mov ecx, 10
    div ecx
    test eax, eax
    jz .one
    add al, '0'
    stosb
.one:
    lea eax, [rdx + '0']
    stosb
    mov rdx, rdi
    sub rdx, rsp
    mov rdi, [pts_dir]
    mov rsi, rsp
    mov rcx, r13
    call dir_add
    add rsp, 16
    test rax, rax
    jnz .nomem2
    mov edi, S_IFCHR | 0o666    ; il master: un inode senza nome
    call inode_new
    test rax, rax
    jz .nomem3
    mov qword [rax + I_DEV], DEV_PTM
    mov ecx, 0x8000
    or ecx, r12d
    mov [rax + I_RDEV], rcx
    mov [pty_table + r12*8], rbx
    jmp .out
.nomem3:
    call unlink_slave
    jmp .nomem1
.nomem2:
    mov rdi, r13
    call kfree
.nomem1:
    mov rdi, rbx
    call kfree
.nomem:
    mov rax, -ENOMEM
.out:
    pop r13
    pop r12
    pop rbx
    ret

pts_directory:                  ; -> rax = inode di /dev/pts (cercato una volta)
    mov rax, [pts_dir]
    test rax, rax
    jnz .ret
    mov rdi, s_ptsdir
    mov rsi, [root_inode]
    xor edx, edx
    call namei
    cmp rax, -4095
    jb .ok
    xor eax, eax
.ok:
    mov [pts_dir], rax
.ret:
    ret

unlink_slave:                   ; rbx: /dev/pts/N sparisce (l'inode vive finche' e' aperto)
    mov rdi, [pts_dir]
    mov rsi, [rdi + I_CHILDREN]
    mov rdx, [rbx + P_SINODE]
.find:
    test rsi, rsi
    jz .ret
    cmp [rsi + D_INODE], rdx
    je .found
    mov rsi, [rsi + D_NEXT]
    jmp .find
.found:
    call dir_remove
    mov rdi, rax
    call inode_put
.ret:
    ret

; pty_opened: rdi = file appena creato su un capo, esi = flag di open
pty_opened:
    mov rax, [rdi + F_INODE]
    mov ecx, [rax + I_MODE]
    and ecx, S_IFMT
    cmp ecx, S_IFCHR
    jne .ret
    cmp qword [rax + I_DEV], DEV_PTS
    jne .ret
    push rbx
    mov rdi, rax
    call pty_of
    test rbx, rbx
    jz .out
    inc dword [rbx + P_SOPEN]
    or dword [rbx + P_FLAGS], PF_SOPENED
    test esi, 0o400             ; O_NOCTTY
    jnz .out
    mov rax, [cur_task]         ; chi guida una sessione senza terminale lo adotta
    mov rcx, [rax + T_PID]
    cmp [rax + T_SID], rcx
    jne .out
    cmp qword [rax + T_CTTY], 0
    jne .out
    call set_ctty
.out:
    pop rbx
.ret:
    ret

set_ctty:                       ; rbx = terminale, per il processo corrente
    mov rax, [cur_task]
    mov ecx, [rbx + P_INDEX]
    inc ecx
    mov [rax + T_CTTY], rcx
    mov rcx, [rax + T_SID]
    mov [rbx + P_SID], rcx
    mov rcx, [rax + T_PGID]
    mov [rbx + P_PGRP], rcx
    ret

; pty_ctty_inode: -> rax = slave del terminale di controllo del processo (0 = non ne ha)
pty_ctty_inode:
    mov rax, [cur_task]
    mov rax, [rax + T_CTTY]
    test rax, rax
    jz .ret
    dec eax
    and eax, NPTY - 1
    mov rax, [pty_table + rax*8]
    test rax, rax
    jz .ret
    mov rax, [rax + P_SINODE]
.ret:
    ret

; pty_release: rdi = file di un capo che si chiude per l'ultima volta
pty_release:
    push rbx
    push r12
    mov r12, [rdi + F_INODE]
    mov rdi, r12
    call pty_of
    test rbx, rbx
    jz .out
    cmp qword [r12 + I_DEV], DEV_PTM
    je .master
    cmp [rbx + P_SINODE], r12   ; un vecchio slave di un terminale gia' riusato?
    jne .out
    dec dword [rbx + P_SOPEN]
    call wake_all
    jmp .maybe
.master:
    or dword [rbx + P_FLAGS], PF_MCLOSED
    call unlink_slave
    mov rdi, [rbx + P_PGRP]     ; "il terminale e' stato chiuso"
    test rdi, rdi
    jz .w
    mov esi, SIGHUP
    call kill_group
    mov rdi, [rbx + P_PGRP]
    mov esi, SIGCONT
    call kill_group
.w:
    call wake_all
.maybe:
    test dword [rbx + P_FLAGS], PF_MCLOSED
    jz .out
    cmp dword [rbx + P_SOPEN], 0
    jne .out
    mov eax, [rbx + P_INDEX]
    mov qword [pty_table + rax*8], 0
    mov rdi, rbx
    call kfree
.out:
    pop r12
    pop rbx
    ret

; ============================================================================
;  Uscita: dai programmi all'emulatore
; ============================================================================
out_put:                        ; al -> in coda (perso se non c'e' posto)
    mov rcx, [rbx + P_OLEN]
    cmp rcx, OUTSZ
    jae .ret
    add rcx, [rbx + P_OHEAD]
    and ecx, OUTSZ - 1
    mov [rbx + P_OUT + rcx], al
    inc qword [rbx + P_OLEN]
.ret:
    ret

out_char:                       ; al, con la traduzione di "a capo"
    cmp al, 10
    jne out_put
    mov ecx, [rbx + T_OFLAG]
    and ecx, OPOST | ONLCR
    cmp ecx, OPOST | ONLCR
    jne out_put
    mov al, 13
    call out_put
    mov al, 10
    jmp out_put

; pty_swrite: rdi = file, rsi = buffer utente, rdx = byte
pty_swrite:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 512
    mov r15, rdi
    mov r12, rsi
    mov r13, rdx
    xor ebp, ebp
    mov rdi, [rdi + F_INODE]
    call pty_of
    mov rax, -EIO
    test rbx, rbx
    jz .out
.chunk:
    mov r14, r13
    sub r14, rbp
    jz .done
    cmp r14, 512
    jbe .n
    mov r14d, 512
.n:
    test dword [rbx + P_FLAGS], PF_MCLOSED
    jnz .eio
    mov rax, OUTSZ              ; posto per il pezzo anche se raddoppiasse
    sub rax, [rbx + P_OLEN]
    shr rax, 1
    jnz .room
    lea rdi, [rbx + 8]          ; pieno: l'emulatore deve leggere
    call wakeup
    mov rdi, poll_chan
    call wakeup
    mov rax, -EAGAIN
    test dword [r15 + F_FLAGS], O_NONBLOCK
    jnz .err
    lea rdi, [rbx + 16]
    call wait_on
    test rax, rax
    jz .chunk
    jmp .err
.room:
    cmp r14, rax
    jbe .copy
    mov r14, rax
.copy:
    mov rdi, rsp
    lea rsi, [r12 + rbp]
    mov rdx, r14
    call copy_from_user
    test rax, rax
    jnz .err
    xor edx, edx
.byte:
    mov al, [rsp + rdx]
    call out_char
    inc rdx
    cmp rdx, r14
    jb .byte
    add rbp, r14
    jmp .chunk
.eio:
    mov rax, -EIO
.err:
    test rbp, rbp
    jz .wake
.done:
    mov rax, rbp
.wake:
    push rax
    lea rdi, [rbx + 8]
    call wakeup
    mov rdi, poll_chan
    call wakeup
    pop rax
.out:
    add rsp, 512
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; pty_mread: rdi = file, rsi = buffer utente, rdx = byte
pty_mread:
    push rbx
    push r12
    push r13
    push r15
    mov r15, rdi
    mov r12, rsi
    mov r13, rdx
    mov rdi, [rdi + F_INODE]
    call pty_of
    mov rax, -EIO
    test rbx, rbx
    jz .out
.l:
    mov rdx, [rbx + P_OLEN]
    test rdx, rdx
    jnz .data
    mov rax, -EIO               ; tutti i programmi hanno chiuso il terminale
    test dword [rbx + P_FLAGS], PF_SOPENED
    jz .wait
    cmp dword [rbx + P_SOPEN], 0
    je .out
.wait:
    mov rax, -EAGAIN
    test dword [r15 + F_FLAGS], O_NONBLOCK
    jnz .out
    lea rdi, [rbx + 8]
    call wait_on
    test rax, rax
    jz .l
    jmp .out
.data:
    cmp rdx, r13
    jbe .n
    mov rdx, r13
.n:
    mov rsi, [rbx + P_OHEAD]
    mov ecx, OUTSZ
    sub rcx, rsi
    cmp rdx, rcx
    jbe .one
    mov rdx, rcx                ; fino alla fine dell'anello: il resto al prossimo giro
.one:
    mov r13, rdx
    mov rdi, r12
    lea rsi, [rbx + P_OUT + rsi]
    call copy_to_user
    test rax, rax
    jnz .out
    sub [rbx + P_OLEN], r13
    mov rax, [rbx + P_OHEAD]
    add rax, r13
    and eax, OUTSZ - 1
    mov [rbx + P_OHEAD], rax
    lea rdi, [rbx + 16]         ; chi aspettava posto puo' scrivere
    call wakeup
    mov rdi, poll_chan
    call wakeup
    mov rax, r13
.out:
    pop r15
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  Ingresso: dall'emulatore (i tasti) ai programmi, con la disciplina di linea
; ============================================================================
in_put:                         ; al -> anello d'ingresso (CF = pieno)
    mov rcx, [rbx + P_ILEN]
    cmp rcx, INSZ
    jae .full
    add rcx, [rbx + P_IHEAD]
    and ecx, INSZ - 1
    mov [rbx + P_IN + rcx], al
    inc qword [rbx + P_ILEN]
    clc
    ret
.full:
    stc
    ret

echo_char:                      ; al, se l'eco e' acceso
    test dword [rbx + T_LFLAG], ECHO
    jz .ret
    cmp al, 32
    jae out_char
    cmp al, 10
    je out_char
    cmp al, 9
    je out_char
    test dword [rbx + T_LFLAG], ECHOCTL
    jz out_char
    push rax                    ; i caratteri di controllo come ^X
    mov al, '^'
    call out_put
    pop rax
    add al, 64
    jmp out_put
.ret:
    ret

erase_one:                      ; toglie l'ultimo carattere della riga (UTF-8 compreso)
    mov rcx, [rbx + P_LLEN]
    test rcx, rcx
    jz .ret
.cont:
    dec rcx
    mov al, [rbx + P_LINE + rcx]
    and al, 0xC0
    cmp al, 0x80                ; byte di continuazione: fa parte dello stesso carattere
    jne .done
    test rcx, rcx
    jnz .cont
.done:
    mov dl, [rbx + P_LINE + rcx]
    mov [rbx + P_LLEN], rcx
    mov eax, [rbx + T_LFLAG]
    and eax, ECHO | ECHOE
    cmp eax, ECHO | ECHOE
    jne .ret
    cmp dl, 32                  ; un carattere di controllo occupa due colonne (^X)
    jae .single
    cmp dl, 9
    je .single
    call .back
.single:
.back:
    mov al, 8
    call out_put
    mov al, ' '
    call out_put
    mov al, 8
    jmp out_put
.ret:
    ret

commit_line:                    ; la riga passa ai lettori
    xor edx, edx
.l:
    cmp rdx, [rbx + P_LLEN]
    jae .done
    mov al, [rbx + P_LINE + rdx]
    push rdx
    call in_put
    pop rdx
    jc .done
    inc qword [rbx + P_IAVAIL]
    inc rdx
    jmp .l
.done:
    mov qword [rbx + P_LLEN], 0
    ret

; input_char: al = byte scritto dall'emulatore -> CF se non c'e' posto (riprovare)
input_char:
    mov edx, [rbx + T_IFLAG]
    cmp al, 13
    jne .nl
    test edx, IGNCR
    jnz .ok
    test edx, ICRNL
    jz .sig
    mov al, 10
    jmp .sig
.nl:
    cmp al, 10
    jne .sig
    test edx, INLCR
    jz .sig
    mov al, 13
.sig:
    mov edx, [rbx + T_LFLAG]
    test edx, ISIG
    jz .canon
    test al, al
    jz .canon
    mov esi, SIGINT
    cmp al, [rbx + T_CC + 0]
    je .signal
    mov esi, SIGQUIT
    cmp al, [rbx + T_CC + 1]
    je .signal
    mov esi, SIGTSTP
    cmp al, [rbx + T_CC + 10]
    je .signal
.canon:
    test edx, ICANON
    jz .raw
    test al, al
    jz .plain
    cmp al, [rbx + T_CC + 2]    ; VERASE
    je .erase
    cmp al, 8
    je .erase
    cmp al, [rbx + T_CC + 3]    ; VKILL
    je .kill
    cmp al, [rbx + T_CC + 4]    ; VEOF
    je .eof
    cmp al, 10
    je .eol
    cmp al, [rbx + T_CC + 11]   ; VEOL
    je .eol
.plain:
    mov rcx, [rbx + P_LLEN]
    cmp rcx, LINESZ - 1
    jae .ok
    mov [rbx + P_LINE + rcx], al
    inc qword [rbx + P_LLEN]
    call echo_char
.ok:
    clc
    ret
.erase:
    call erase_one
    jmp .ok
.kill:
    cmp qword [rbx + P_LLEN], 0
    je .ok
    call erase_one
    jmp .kill
.eof:
    cmp qword [rbx + P_LLEN], 0
    jne .flush
    inc dword [rbx + P_EOFS]
    jmp .ok
.flush:
    call commit_line
    jmp .ok
.eol:
    mov rcx, [rbx + P_LLEN]
    mov [rbx + P_LINE + rcx], al
    inc qword [rbx + P_LLEN]
    test dword [rbx + T_LFLAG], ECHO | ECHONL
    jz .ne
    call out_char
.ne:
    call commit_line
    jmp .ok
.raw:
    push rax
    call in_put
    pop rax
    jc .full
    call echo_char
    jmp .ok
.full:
    stc
    ret
.signal:
    push rsi
    test edx, NOFLSH
    jnz .nf
    mov qword [rbx + P_LLEN], 0
    mov qword [rbx + P_ILEN], 0
    mov qword [rbx + P_IAVAIL], 0
.nf:
    call echo_char
    mov al, 10
    call echo_char
    pop rsi
    mov rdi, [rbx + P_PGRP]
    test rdi, rdi
    jz .ok
    call kill_group
    jmp .ok

; pty_mwrite: rdi = file, rsi = buffer utente, rdx = byte
pty_mwrite:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 256
    mov r15, rdi
    mov r12, rsi
    mov r13, rdx
    xor ebp, ebp
    mov rdi, [rdi + F_INODE]
    call pty_of
    mov rax, -EIO
    test rbx, rbx
    jz .out
.chunk:
    mov r14, r13
    sub r14, rbp
    jz .done
    cmp r14, 256
    jbe .n
    mov r14d, 256
.n:
    mov rdi, rsp
    lea rsi, [r12 + rbp]
    mov rdx, r14
    call copy_from_user
    test rax, rax
    jnz .err
    xor edx, edx
.byte:
    mov al, [rsp + rdx]
    push rdx
    call input_char
    pop rdx
    jc .full
    inc rdx
    cmp rdx, r14
    jb .byte
    add rbp, r14
    jmp .chunk
.full:                          ; i programmi non leggono: si aspetta posto
    add rbp, rdx
    call wake_all
    mov rax, -EAGAIN
    test dword [r15 + F_FLAGS], O_NONBLOCK
    jnz .err
    lea rdi, [rbx + 24]
    call wait_on
    test rax, rax
    jz .chunk
.err:
    test rbp, rbp
    jz .wake
.done:
    mov rax, rbp
.wake:
    push rax
    call wake_all
    pop rax
.out:
    add rsp, 256
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; readable: rbx -> rax = byte che una read otterrebbe subito
readable:
    mov rax, [rbx + P_ILEN]
    test dword [rbx + T_LFLAG], ICANON
    jz .ret
    mov rax, [rbx + P_IAVAIL]
.ret:
    ret

; pty_sread: rdi = file, rsi = buffer utente, rdx = byte
pty_sread:
    push rbx
    push rbp
    push r12
    push r13
    push r15
    sub rsp, 512
    mov r15, rdi
    mov r12, rsi
    mov r13, rdx
    mov rdi, [rdi + F_INODE]
    call pty_of
    mov rax, -EIO
    test rbx, rbx
    jz .out
    xor eax, eax
    test r13, r13
    jz .out
.l:
    call readable
    test rax, rax
    jnz .data
    test dword [rbx + T_LFLAG], ICANON
    jz .raw
    cmp dword [rbx + P_EOFS], 0
    je .wait
    dec dword [rbx + P_EOFS]    ; Ctrl-D: fine dei dati, una volta
    xor eax, eax
    jmp .out
.raw:
    xor eax, eax
    cmp byte [rbx + T_CC + 6], 0        ; VMIN = 0: non si aspetta
    je .out
.wait:
    xor eax, eax
    test dword [rbx + P_FLAGS], PF_MCLOSED
    jnz .out
    mov rax, -EAGAIN
    test dword [r15 + F_FLAGS], O_NONBLOCK
    jnz .out
    mov rdi, rbx
    call wait_on
    test rax, rax
    jz .l
    jmp .out
.data:
    cmp rax, r13
    jbe .n
    mov rax, r13
.n:
    cmp rax, 512
    jbe .n2
    mov eax, 512
.n2:
    xor ebp, ebp                ; byte presi
    mov edx, [rbx + T_LFLAG]
.take:
    mov rcx, [rbx + P_IHEAD]
    mov cl, [rbx + P_IN + rcx]
    mov [rsp + rbp], cl
    inc rbp
    mov rsi, [rbx + P_IHEAD]
    inc rsi
    and esi, INSZ - 1
    mov [rbx + P_IHEAD], rsi
    dec qword [rbx + P_ILEN]
    test edx, ICANON
    jz .next
    dec qword [rbx + P_IAVAIL]
    cmp cl, 10                  ; una riga per volta
    je .copy
.next:
    cmp rbp, rax
    jb .take
.copy:
    mov rdi, r12
    mov rsi, rsp
    mov rdx, rbp
    call copy_to_user
    test rax, rax
    jnz .out
    lea rdi, [rbx + 24]         ; c'e' di nuovo posto per i tasti
    call wakeup
    mov rax, rbp
.out:
    add rsp, 512
    pop r15
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; pty_poll: rdi = file -> eax = eventi
pty_poll:
    push rbx
    mov rdx, [rdi + F_INODE]
    mov rdi, rdx
    call pty_of
    mov eax, POLLIN | POLLHUP
    test rbx, rbx
    jz .out
    cmp qword [rdx + I_DEV], DEV_PTM
    je .master
    call readable
    mov rcx, rax
    xor eax, eax
    test rcx, rcx
    jnz .in
    cmp dword [rbx + P_EOFS], 0
    je .s1
.in:
    or eax, POLLIN
.s1:
    cmp qword [rbx + P_OLEN], OUTSZ - 2
    jae .s2
    or eax, POLLOUT
.s2:
    test dword [rbx + P_FLAGS], PF_MCLOSED
    jz .out
    or eax, POLLIN | POLLHUP
    jmp .out
.master:
    mov eax, POLLOUT
    cmp qword [rbx + P_OLEN], 0
    je .m1
    or eax, POLLIN
    jmp .out
.m1:
    test dword [rbx + P_FLAGS], PF_SOPENED
    jz .out
    cmp dword [rbx + P_SOPEN], 0
    jne .out
    or eax, POLLHUP
.out:
    pop rbx
    ret

; ============================================================================
;  ioctl: rdi = file, esi = richiesta, rdx = argomento
; ============================================================================
pty_ioctl:
    push rbx
    push r12
    push r13
    sub rsp, 48
    mov r12, rdx
    mov r13, [rdi + F_INODE]
    mov rdi, r13
    call pty_of
    mov rax, -EIO
    test rbx, rbx
    jz .out
    cmp esi, 0x5401             ; TCGETS
    je .tcgets
    cmp esi, 0x5402             ; TCSETS
    je .tcsets
    cmp esi, 0x5403             ; TCSETSW
    je .tcsets
    cmp esi, 0x5404             ; TCSETSF: scarta anche i tasti non letti
    je .tcsetsf
    cmp esi, 0x5413             ; TIOCGWINSZ
    je .gwinsz
    cmp esi, 0x5414             ; TIOCSWINSZ
    je .swinsz
    cmp esi, 0x540F             ; TIOCGPGRP
    je .gpgrp
    cmp esi, 0x5410             ; TIOCSPGRP
    je .spgrp
    cmp esi, 0x5429             ; TIOCGSID
    je .gsid
    cmp esi, 0x540E             ; TIOCSCTTY
    je .sctty
    cmp esi, 0x5422             ; TIOCNOTTY
    je .notty
    cmp esi, 0x541B             ; FIONREAD
    je .fionread
    cmp esi, 0x5411             ; TIOCOUTQ
    je .outq
    cmp esi, 0x540B             ; TCFLSH
    je .flush
    cmp esi, 0x5409             ; TCSBRK (tcdrain)
    je .ok
    cmp esi, 0x540A             ; TCXONC
    je .ok
    cmp esi, 0x80045430         ; TIOCGPTN: quale /dev/pts/N
    je .gptn
    cmp esi, 0x40045431         ; TIOCSPTLCK (unlockpt)
    je .ok
    cmp esi, 0x5441             ; TIOCGPTPEER: apre lo slave
    je .peer
    mov rax, -ENOTTY
    jmp .out
.ok:
    xor eax, eax
    jmp .out
.tcgets:
    mov rdi, r12
    lea rsi, [rbx + P_TERMIOS]
    mov edx, 36
    call copy_to_user
    jmp .out
.tcsetsf:
    mov qword [rbx + P_ILEN], 0
    mov qword [rbx + P_IAVAIL], 0
    mov qword [rbx + P_LLEN], 0
.tcsets:
    mov rdi, rsp
    mov rsi, r12
    mov edx, 36
    call copy_from_user
    test rax, rax
    jnz .out
    mov eax, [rbx + T_LFLAG]
    xor eax, [rsp + 12]
    lea rdi, [rbx + P_TERMIOS]
    mov rsi, rsp
    mov ecx, 36
    rep movsb
    test eax, ICANON            ; cambio di modo: cio' che c'e' si puo' leggere
    jz .ok
    call commit_line
    mov rax, [rbx + P_ILEN]
    mov [rbx + P_IAVAIL], rax
    call wake_all
    jmp .ok
.gwinsz:
    mov rdi, r12
    lea rsi, [rbx + P_WINSZ]
    mov edx, 8
    call copy_to_user
    jmp .out
.swinsz:
    mov rdi, rsp
    mov rsi, r12
    mov edx, 8
    call copy_from_user
    test rax, rax
    jnz .out
    mov rax, [rsp]
    cmp rax, [rbx + P_WINSZ]
    je .ok
    mov [rbx + P_WINSZ], rax
    mov rdi, [rbx + P_PGRP]     ; i programmi a tutto schermo si ridisegnano
    test rdi, rdi
    jz .ok
    mov esi, SIGWINCH
    call kill_group
    jmp .ok
.gpgrp:
    mov rax, [rbx + P_PGRP]
    jmp .put32
.gsid:
    mov rax, [rbx + P_SID]
.put32:
    mov [rsp], eax
    mov rdi, r12
    mov rsi, rsp
    mov edx, 4
    call copy_to_user
    jmp .out
.spgrp:
    mov rdi, rsp
    mov rsi, r12
    mov edx, 4
    call copy_from_user
    test rax, rax
    jnz .out
    movsxd rax, dword [rsp]
    mov [rbx + P_PGRP], rax
    jmp .ok
.sctty:
    call set_ctty
    jmp .ok
.notty:
    mov rax, [cur_task]
    mov qword [rax + T_CTTY], 0
    jmp .ok
.fionread:
    cmp qword [r13 + I_DEV], DEV_PTM
    jne .fr_slave
    mov rax, [rbx + P_OLEN]
    jmp .put32
.fr_slave:
    call readable
    jmp .put32
.outq:
    mov rax, [rbx + P_OLEN]
    jmp .put32
.flush:
    cmp r12, 1                  ; TCOFLUSH: l'uscita non si butta
    je .ok
    mov qword [rbx + P_ILEN], 0
    mov qword [rbx + P_IAVAIL], 0
    mov qword [rbx + P_LLEN], 0
    jmp .ok
.gptn:
    mov eax, [rbx + P_INDEX]
    jmp .put32
.peer:
    mov rdi, [rbx + P_SINODE]
    mov esi, r12d
    and esi, 3 | O_NONBLOCK
    call file_new
    test rax, rax
    jz .nomem
    mov r13, rax
    mov rdi, rax
    mov esi, r12d
    or esi, 0o400               ; come O_NOCTTY
    call pty_opened
    mov rdi, r13
    xor esi, esi
    call fd_alloc
    test rax, rax
    js .pfail
    test r12d, O_CLOEXEC
    jz .out
    mov byte [fd_cloexec + rax], 1
    jmp .out
.pfail:
    push rax
    mov rdi, r13
    call file_put
    pop rax
    jmp .out
.nomem:
    mov rax, -ENOMEM
.out:
    add rsp, 48
    pop r13
    pop r12
    pop rbx
    ret
