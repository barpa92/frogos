; =============================================================================
;  Frog OS - virtio.asm: driver virtio-blk (PCI legacy, porte I/O)
;    - fino a 4 dischi sul bus PCI 0 (1AF4:1001): /dev/vda, vdb, vdc, vdd
;    - una virtqueue per disco nella .bss del kernel (fisicamente contigua)
;    - richieste di al massimo 256 KiB: intestazione, dati (bounce), stato
;    - fine della richiesta con l'interrupt del disco: il processo dorme e
;      la CPU passa ad altri; a interrupt disabilitati (o senza IRQ) si
;      aspetta girando, come prima
;    - un lock del disco ricorsivo serializza ext2 e /dev/vdX: chi lo tiene
;      puo' dormire durante l'I/O senza che altri tocchino le stesse strutture
; =============================================================================
bits 64
%include "vfs.inc"

extern mknode_path, namei, root_inode, copy_to_user, copy_from_user
extern sleep_disk, wakeup, cur_task, irq_install, bcache_inval_dev

KERNEL_VMA  equ 0xFFFFFFFF80000000
VQ_MAX      equ 256
NDEV        equ 4
VRING_SIZE  equ 16384           ; descrittori + avail + used per VQ_MAX = 256
BOUNCE      equ 262144      ; come PC_BATCH: un pezzo di file mappato in una richiesta
global BOUNCE_SECT
BOUNCE_SECT equ BOUNCE / 512

; registri del dispositivo legacy (offset dalla BAR0)
VIO_FEATURES    equ 0x00
VIO_GFEATURES   equ 0x04
VIO_QADDR       equ 0x08
VIO_QSIZE       equ 0x0C
VIO_QSEL        equ 0x0E
VIO_NOTIFY      equ 0x10
VIO_STATUS      equ 0x12
VIO_ISR         equ 0x13
VIO_CAPACITY    equ 0x14

section .bss nobits alloc noexec write align=4096
vrings:     resb VRING_SIZE * NDEV
bounce:     resb BOUNCE         ; dati da e per il disco
req_hdr:    resb 16             ; type, reserved, sector
req_status: resb 16

section .bss
global blk_present, blk_count, blk_dev, dv_sectors, disk_owner
blk_present:    resq 1          ; quanti dischi (0 = nessuno)
blk_count:      resq 1
blk_dev:        resq 1          ; disco delle prossime blk_read/blk_write
dv_port:        resq NDEV
dv_irq:         resq NDEV       ; 0 = senza interrupt: si aspetta girando
dv_qsize:       resq NDEV
dv_used:        resq NDEV       ; offset dell'anello "used" nella sua vring
dv_avail:       resq NDEV
dv_last:        resq NDEV
dv_sectors:     resq NDEV       ; capacita' in settori da 512 byte
disk_owner:     resq 1          ; task che tiene il lock del disco
disk_depth:     resq 1
blk_chan:       resq 1          ; canale: fine di una richiesta
lock_chan:      resq 1          ; canale: lock del disco libero
global blk_irqs, blk_sleeps
blk_irqs:       resq 1          ; statistiche (comando "disk" del kernel)
blk_sleeps:     resq 1
dev_name:       resb 8

section .text
global virtio_init, blk_read, blk_write, blkdev_read, blkdev_write
global disk_lock, disk_unlock

; pci_read: edi = bus/dev/fn/registro (formato di 0xCF8) -> eax
pci_read:
    mov eax, edi
    or eax, 0x80000000
    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    in eax, dx
    ret

; pci_write: edi = indirizzo, esi = valore
pci_write:
    mov eax, edi
    or eax, 0x80000000
    mov dx, 0xCF8
    out dx, eax
    mov eax, esi
    mov dx, 0xCFC
    out dx, eax
    ret

virtio_init:
    push rbx
    push r12
    xor ebx, ebx                ; dispositivo 0..31 del bus 0
.scan:
    cmp qword [blk_count], NDEV
    jae .out
    mov edi, ebx
    shl edi, 11
    call pci_read
    cmp eax, 0x10011AF4         ; virtio-blk legacy/transitional
    jne .next
    mov edi, ebx
    shl edi, 11
    call dev_init
.next:
    inc ebx
    cmp ebx, 32
    jne .scan
.out:
    mov rax, [blk_count]
    mov [blk_present], rax
    pop r12
    pop rbx
    ret

; dev_init: edi = indirizzo PCI del dispositivo (bus 0, funzione 0)
dev_init:
    push rbx
    push r12
    push r13
    mov ebx, edi
    mov r12, [blk_count]        ; indice del nuovo disco
    lea edi, [ebx + 0x10]       ; BAR0: porte I/O
    call pci_read
    test al, 1
    jz .out
    and eax, 0xFFFC
    mov [dv_port + r12*8], rax
    lea edi, [ebx + 0x04]       ; comando: I/O + bus master, INTx attivo
    call pci_read
    or eax, 5
    and eax, ~(1 << 10)
    mov esi, eax
    lea edi, [ebx + 0x04]
    call pci_write
    lea edi, [ebx + 0x3C]       ; linea di interrupt scelta dal BIOS
    call pci_read
    movzx eax, al
    cmp eax, 15
    ja .noirq
    cmp eax, 2
    je .noirq
    test eax, eax
    jz .noirq
    mov [dv_irq + r12*8], rax
.noirq:
    mov r13, r12                ; vring del disco
    shl r13, 14
    add r13, vrings

    mov dx, [dv_port + r12*8]   ; reset, ACKNOWLEDGE, DRIVER
    add dx, VIO_STATUS
    xor al, al
    out dx, al
    mov al, 1
    out dx, al
    mov al, 3
    out dx, al
    mov dx, [dv_port + r12*8]   ; nessuna funzione opzionale
    add dx, VIO_GFEATURES
    xor eax, eax
    out dx, eax
    mov dx, [dv_port + r12*8]
    add dx, VIO_QSEL
    xor ax, ax
    out dx, ax
    mov dx, [dv_port + r12*8]
    add dx, VIO_QSIZE
    in ax, dx
    movzx eax, ax
    test eax, eax
    jz .out
    cmp eax, VQ_MAX
    ja .out
    mov [dv_qsize + r12*8], rax
    imul ecx, eax, 18           ; descrittori (16N) + avail (6 + 2N)
    add ecx, 6 + 4095
    and ecx, -4096
    mov [dv_used + r12*8], rcx  ; "used" alla pagina successiva
    mov rdi, r13
    xor eax, eax
    mov ecx, VRING_SIZE / 8
    rep stosq
    mov rax, r13                ; indirizzo fisico della coda, in pagine
    mov rcx, KERNEL_VMA
    sub rax, rcx
    shr rax, 12
    mov dx, [dv_port + r12*8]
    add dx, VIO_QADDR
    out dx, eax
    mov dx, [dv_port + r12*8]   ; DRIVER_OK
    add dx, VIO_STATUS
    mov al, 7
    out dx, al
    mov dx, [dv_port + r12*8]   ; capacita' (64 bit, in due letture)
    add dx, VIO_CAPACITY
    in eax, dx
    mov ecx, eax
    add dx, 4
    in eax, dx
    shl rax, 32
    or rax, rcx
    mov [dv_sectors + r12*8], rax
    inc qword [blk_count]
    mov rax, [dv_irq + r12*8]
    test rax, rax
    jz .node
    mov rdi, rax
    mov rsi, blk_irq
    call irq_install
.node:
    mov rax, 'dev/vda'          ; /dev/vda, vdb...: maggiore 254, minori 0, 16...
    mov [dev_name], rax
    mov al, 'a'
    add al, r12b
    mov [dev_name + 6], al
    mov byte [dev_name + 7], 0
    mov rdi, dev_name
    mov esi, S_IFBLK | 0o660
    mov edx, DEV_VDA
    mov rcx, r12
    shl ecx, 4
    add ecx, 0xFE00
    call mknode_path
    mov rdi, dev_name
    mov rsi, [root_inode]
    xor edx, edx
    call namei
    mov rcx, [dv_sectors + r12*8]
    shl rcx, 9
    mov [rax + I_SIZE], rcx
.out:
    pop r13
    pop r12
    pop rbx
    ret

; blk_irq: un disco ha finito (la linea puo' essere condivisa: si guardano tutti)
blk_irq:
    push rbx
    xor ebx, ebx
.l:
    cmp rbx, [blk_count]
    jae .wake
    mov dx, [dv_port + rbx*8]
    add dx, VIO_ISR
    in al, dx                   ; la lettura conferma e abbassa la linea
    inc rbx
    jmp .l
.wake:
    inc qword [blk_irqs]
    mov rdi, blk_chan
    call wakeup
    pop rbx
    ret

; ----------------------------------------------------------------------------
; disk_lock / disk_unlock: lock ricorsivo; chi aspetta dorme
disk_lock:
    pushfq
    mov rax, [cur_task]
    cmp [disk_owner], rax
    je .again
.wait:
    cli
    cmp qword [disk_owner], 0
    je .take
    mov rdi, lock_chan
    call sleep_disk
    jmp .wait
.take:
    mov rax, [cur_task]
    mov [disk_owner], rax
    mov qword [disk_depth], 1
    popfq
    ret
.again:
    inc qword [disk_depth]
    popfq
    ret

disk_unlock:
    dec qword [disk_depth]
    jnz .out
    mov qword [disk_owner], 0
    pushfq
    cli
    mov rdi, lock_chan
    call wakeup
    popfq
.out:
    ret

; phys: rax = indirizzo nella .bss del kernel -> fisico
%macro PHYS 1
    mov rax, %1
    mov rcx, KERNEL_VMA
    sub rax, rcx
%endmacro

; blk_rw: rdi = settore, esi = settori (1-512), edx = 1 per scrivere, sul
; disco [blk_dev]. Trasferisce tra il disco e "bounce". rax = 0 oppure -EIO.
blk_rw:
    push rbx
    push r12
    push r13
    mov r12, [blk_dev]
    cmp r12, [blk_count]
    jae .eio
    mov rbx, r12
    shl rbx, 14
    add rbx, vrings             ; vring del disco
    mov [req_hdr], edx          ; 0 = VIRTIO_BLK_T_IN, 1 = OUT
    mov dword [req_hdr + 4], 0
    mov [req_hdr + 8], rdi
    mov byte [req_status], 0xFF
    PHYS req_hdr                ; descrittore 0: intestazione
    mov [rbx], rax
    mov dword [rbx + 8], 16
    mov word [rbx + 12], 1      ; NEXT
    mov word [rbx + 14], 1
    PHYS bounce                 ; descrittore 1: dati
    mov [rbx + 16], rax
    shl esi, 9
    mov [rbx + 24], esi
    mov ax, 1 | 2               ; NEXT | WRITE (il dispositivo scrive)
    test edx, edx
    jz .dir
    mov ax, 1
.dir:
    mov [rbx + 28], ax
    mov word [rbx + 30], 2
    PHYS req_status             ; descrittore 2: stato
    mov [rbx + 32], rax
    mov dword [rbx + 40], 1
    mov word [rbx + 44], 2      ; WRITE
    mov word [rbx + 46], 0
    mov rcx, [dv_qsize + r12*8] ; anello avail subito dopo i descrittori
    shl rcx, 4
    lea r8, [rbx + rcx]
    mov rax, [dv_avail + r12*8]
    xor edx, edx
    div qword [dv_qsize + r12*8]
    mov word [r8 + 4 + rdx*2], 0    ; la richiesta parte dal descrittore 0
    mfence
    inc qword [dv_avail + r12*8]
    mov rax, [dv_avail + r12*8]
    mov [r8 + 2], ax
    mfence
    mov r13, [dv_used + r12*8]  ; anello "used"
    add r13, rbx
    pushfq
    pop rax
    test eax, 0x200             ; interrupt abilitati: si puo' dormire
    jz .poll_notify
    cmp qword [dv_irq + r12*8], 0
    je .poll_notify
    cli                         ; nessun interrupt perso tra notifica e attesa
    call notify
.sleep:
    mov ax, [r13 + 2]
    cmp ax, [dv_last + r12*8]
    jne .woken
    inc qword [blk_sleeps]
    mov rdi, blk_chan
    call sleep_disk
    cli
    jmp .sleep
.woken:
    sti
    jmp .done
.poll_notify:
    call notify
    mov ecx, 100000000
.wait:
    mov ax, [r13 + 2]
    cmp ax, [dv_last + r12*8]
    jne .polled
    pause
    dec ecx
    jnz .wait
    jmp .eio
.polled:
    mov dx, [dv_port + r12*8]   ; conferma l'interrupt
    add dx, VIO_ISR
    in al, dx
.done:
    inc qword [dv_last + r12*8]
    cmp byte [req_status], 0
    jne .eio
    xor eax, eax
    jmp .out
.eio:
    mov rax, -EIO
.out:
    pop r13
    pop r12
    pop rbx
    ret

; notify (per blk_rw): r12 = disco
notify:
    mov dx, [dv_port + r12*8]
    add dx, VIO_NOTIFY
    xor ax, ax
    out dx, ax
    ret

; blk_read: rdi = settore, rsi = settori, rdx = destinazione (kernel)
blk_read:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
.chunk:
    test r12, r12
    jz .ok
    mov rsi, r12
    cmp rsi, BOUNCE_SECT
    jbe .n
    mov esi, BOUNCE_SECT
.n:
    push rsi
    mov rdi, rbx
    xor edx, edx
    call blk_rw
    pop rcx
    test rax, rax
    jnz .out
    add rbx, rcx
    sub r12, rcx
    shl ecx, 9
    mov rdi, r13
    mov rsi, bounce
    add r13, rcx
    rep movsb
    jmp .chunk
.ok:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; blk_write: rdi = settore, rsi = settori, rdx = sorgente (kernel)
blk_write:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
.chunk:
    test r12, r12
    jz .ok
    mov rcx, r12
    cmp rcx, BOUNCE_SECT
    jbe .n
    mov ecx, BOUNCE_SECT
.n:
    push rcx
    shl ecx, 9
    mov rsi, r13
    mov rdi, bounce
    add r13, rcx
    rep movsb
    mov rsi, [rsp]
    mov rdi, rbx
    mov edx, 1
    call blk_rw
    pop rcx
    test rax, rax
    jnz .out
    add rbx, rcx
    sub r12, rcx
    jmp .chunk
.ok:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; ----------------------------------------------------------------------------
;  /dev/vdX: lettura e scrittura byte per byte
; ----------------------------------------------------------------------------
; dev_of: r8 = file -> blk_dev impostato dal minore del nodo; CF = 1 se non c'e'
dev_of:
    mov rax, [r8 + F_INODE]
    mov rax, [rax + I_RDEV]
    shr eax, 4
    and eax, 0xF
    cmp rax, [blk_count]
    jae .bad
    mov [blk_dev], rax
    clc
    ret
.bad:
    stc
    ret

; blk_span: r8 = file -> rdi = settore, esi = settori, r9 = offset nel
; primo settore, rdx = byte (limitati al bounce e alla fine del disco), 0 a fine
blk_span:
    mov rax, [r8 + F_POS]
    mov rcx, [blk_dev]
    mov rcx, [dv_sectors + rcx*8]
    shl rcx, 9
    sub rcx, rax
    jbe .end
    cmp rdx, rcx
    jbe .a
    mov rdx, rcx
.a:
    mov rdi, rax
    shr rdi, 9
    mov r9, rax
    and r9, 511
    mov rcx, BOUNCE
    sub rcx, r9
    cmp rdx, rcx
    jbe .b
    mov rdx, rcx
.b:
    lea rsi, [r9 + rdx + 511]
    shr rsi, 9
    ret
.end:
    xor edx, edx
    ret

; blkdev_read: rdi = file, rsi = buffer utente, rdx = byte
blkdev_read:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    call disk_lock
    mov r8, rbx
    call dev_of
    mov rax, -ENODEV
    jc .out
    mov rdx, r13
    call blk_span
    test rdx, rdx
    jz .zero
    mov r13, rdx
    push r9
    xor edx, edx
    call blk_rw
    pop r9
    test rax, rax
    jnz .out
    mov rdi, r12
    lea rsi, [bounce + r9]
    mov rdx, r13
    call copy_to_user
    test rax, rax
    jnz .out
    add [rbx + F_POS], r13
    mov rax, r13
    jmp .out
.zero:
    xor eax, eax
.out:
    push rax
    call disk_unlock
    pop rax
    pop r13
    pop r12
    pop rbx
    ret

; blkdev_write: come sopra; i settori parziali vengono prima letti
blkdev_write:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    call disk_lock
    mov r8, rbx
    call dev_of
    mov rax, -ENODEV
    jc .out
    mov rdx, r13
    call blk_span
    test rdx, rdx
    jz .nospace
    mov r13, rdx                ; byte
    mov r14, rdi                ; settore
    mov r15, rsi                ; settori
    test r9, r9                 ; bordi non allineati: prima si legge
    jnz .rmw
    test r13, 511
    jz .fill
.rmw:
    push r9
    xor edx, edx
    call blk_rw
    pop r9
    test rax, rax
    jnz .out
.fill:
    lea rdi, [bounce + r9]
    mov rsi, r12
    mov rdx, r13
    call copy_from_user
    test rax, rax
    jnz .out
    mov rdi, r14
    mov rsi, r15
    mov edx, 1
    call blk_rw
    test rax, rax
    jnz .out
    mov rdi, [blk_dev]          ; la cache non deve tenere copie vecchie
    call bcache_inval_dev
    add [rbx + F_POS], r13
    mov rax, r13
    jmp .out
.nospace:
    mov rax, -ENOSPC
.out:
    push rax
    call disk_unlock
    pop rax
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
