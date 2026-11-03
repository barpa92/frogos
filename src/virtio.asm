; =============================================================================
;  Frog OS - virtio.asm: driver virtio-blk (PCI legacy, porte I/O)
;    - cerca il dispositivo 1AF4:1001 sul bus PCI 0
;    - una virtqueue nella .bss del kernel (fisicamente contigua)
;    - richieste sincrone: intestazione, dati (bounce buffer 4 KiB), stato
;    - /dev/vda: dispositivo a blocchi leggibile e scrivibile byte per byte
; =============================================================================
bits 64
%include "vfs.inc"

extern mknode_path, namei, root_inode, copy_to_user, copy_from_user

KERNEL_VMA  equ 0xFFFFFFFF80000000
VQ_MAX      equ 256
EIO         equ 5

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
vring:      resb 4096 * 4       ; descrittori | avail | ... | used (allineato a 4 KiB)
bounce:     resb 4096           ; dati da e per il disco
req_hdr:    resb 16             ; type, reserved, sector
req_status: resb 16

section .bss
global blk_present, blk_sectors
vio_port:   resq 1
vq_size:    resq 1
vq_used:    resq 1              ; offset dell'anello "used" in vring
avail_idx:  resq 1
last_used:  resq 1
blk_present: resq 1
blk_sectors: resq 1             ; capacita' in settori da 512 byte

section .rodata
s_vda:      db "dev/vda", 0

section .text
global virtio_init, blk_read, blk_write, blkdev_read, blkdev_write

; pci_read: edi = bus/dev/fn/registro (formato di 0xCF8) -> eax
pci_read:
    mov eax, edi
    or eax, 0x80000000
    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    in eax, dx
    ret

virtio_init:
    push rbx
    xor ebx, ebx                ; dispositivo 0..31 del bus 0
.scan:
    mov edi, ebx
    shl edi, 11
    call pci_read
    cmp eax, 0x10011AF4         ; virtio-blk legacy/transitional
    je .found
    inc ebx
    cmp ebx, 32
    jne .scan
    jmp .out
.found:
    shl ebx, 11
    lea edi, [ebx + 0x10]       ; BAR0: porte I/O
    call pci_read
    test al, 1
    jz .out
    and eax, 0xFFFC
    mov [vio_port], rax
    lea edi, [ebx + 0x04]       ; comando: I/O + bus master
    call pci_read
    or eax, 5
    mov ecx, eax
    lea eax, [ebx + 0x04]
    or eax, 0x80000000
    mov dx, 0xCF8
    out dx, eax
    mov eax, ecx
    mov dx, 0xCFC
    out dx, eax

    mov dx, [vio_port]          ; reset, ACKNOWLEDGE, DRIVER
    add dx, VIO_STATUS
    xor al, al
    out dx, al
    mov al, 1
    out dx, al
    mov al, 3
    out dx, al
    mov dx, [vio_port]          ; nessuna funzione opzionale
    add dx, VIO_GFEATURES
    xor eax, eax
    out dx, eax
    mov dx, [vio_port]
    add dx, VIO_QSEL
    xor ax, ax
    out dx, ax
    mov dx, [vio_port]
    add dx, VIO_QSIZE
    in ax, dx
    movzx eax, ax
    test eax, eax
    jz .out
    cmp eax, VQ_MAX
    ja .out
    mov [vq_size], rax
    imul ecx, eax, 18           ; descrittori (16N) + avail (6 + 2N)
    add ecx, 6 + 4095
    and ecx, -4096
    mov [vq_used], rcx          ; "used" alla pagina successiva
    mov rdi, vring
    xor eax, eax
    mov ecx, 4096 * 4 / 8
    rep stosq
    mov rax, vring              ; indirizzo fisico della coda, in pagine
    mov rcx, KERNEL_VMA
    sub rax, rcx
    shr rax, 12
    mov dx, [vio_port]
    add dx, VIO_QADDR
    out dx, eax
    mov dx, [vio_port]          ; DRIVER_OK
    add dx, VIO_STATUS
    mov al, 7
    out dx, al
    mov dx, [vio_port]          ; capacita' (64 bit, in due letture)
    add dx, VIO_CAPACITY
    in eax, dx
    mov ecx, eax
    add dx, 4
    in eax, dx
    shl rax, 32
    or rax, rcx
    mov [blk_sectors], rax
    mov qword [blk_present], 1
    mov rdi, s_vda              ; /dev/vda, maggiore 254 come su Linux
    mov esi, S_IFBLK | 0o660
    mov edx, DEV_VDA
    mov ecx, 0xFE00
    call mknode_path
    mov rdi, s_vda
    mov rsi, [root_inode]
    xor edx, edx
    call namei
    mov rcx, [blk_sectors]
    shl rcx, 9
    mov [rax + I_SIZE], rcx
.out:
    pop rbx
    ret

; phys: rax = indirizzo nella .bss del kernel -> fisico
%macro PHYS 1
    mov rax, %1
    mov rcx, KERNEL_VMA
    sub rax, rcx
%endmacro

; blk_rw: rdi = settore, esi = settori (1-8), edx = 1 per scrivere
; Trasferisce tra il disco e "bounce". rax = 0 oppure -EIO.
blk_rw:
    cmp qword [blk_present], 0
    je .eio
    mov [req_hdr], edx          ; 0 = VIRTIO_BLK_T_IN, 1 = OUT
    mov dword [req_hdr + 4], 0
    mov [req_hdr + 8], rdi
    mov byte [req_status], 0xFF
    PHYS req_hdr                ; descrittore 0: intestazione
    mov [vring], rax
    mov dword [vring + 8], 16
    mov word [vring + 12], 1    ; NEXT
    mov word [vring + 14], 1
    PHYS bounce                 ; descrittore 1: dati
    mov [vring + 16], rax
    shl esi, 9
    mov [vring + 24], esi
    mov ax, 1 | 2               ; NEXT | WRITE (il dispositivo scrive)
    test edx, edx
    jz .dir
    mov ax, 1
.dir:
    mov [vring + 28], ax
    mov word [vring + 30], 2
    PHYS req_status             ; descrittore 2: stato
    mov [vring + 32], rax
    mov dword [vring + 40], 1
    mov word [vring + 44], 2    ; WRITE
    mov word [vring + 46], 0
    mov rcx, [vq_size]          ; anello avail subito dopo i descrittori
    shl rcx, 4
    lea r8, [vring + rcx]
    mov rax, [avail_idx]
    xor edx, edx
    div qword [vq_size]
    mov word [r8 + 4 + rdx*2], 0    ; la richiesta parte dal descrittore 0
    mfence
    inc qword [avail_idx]
    mov rax, [avail_idx]
    mov [r8 + 2], ax
    mfence
    mov dx, [vio_port]
    add dx, VIO_NOTIFY
    xor ax, ax
    out dx, ax
    mov r8, [vq_used]           ; attende che il dispositivo finisca
    add r8, vring
    mov ecx, 100000000
.wait:
    mov ax, [r8 + 2]
    cmp ax, [last_used]
    jne .done
    pause
    dec ecx
    jnz .wait
    jmp .eio
.done:
    inc qword [last_used]
    mov dx, [vio_port]          ; conferma l'interrupt
    add dx, VIO_ISR
    in al, dx
    cmp byte [req_status], 0
    jne .eio
    xor eax, eax
    ret
.eio:
    mov rax, -EIO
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
    cmp rsi, 8
    jbe .n
    mov esi, 8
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
    cmp rcx, 8
    jbe .n
    mov ecx, 8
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

; blk_span: r8 = file -> rdi = settore, esi = settori, r9 = offset nel
; primo settore, rdx = byte (limitati a 4 KiB e alla fine del disco), 0 a fine
blk_span:
    mov rax, [r8 + F_POS]
    mov rcx, [blk_sectors]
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
    mov rcx, 4096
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
    mov r8, rdi
    mov rbx, rdi
    mov r12, rsi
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
    mov r8, rdi
    mov rbx, rdi
    mov r12, rsi
    call blk_span
    test rdx, rdx
    jz .nospace
    mov r13, rdx                ; byte
    mov r14, rdi                ; settore
    mov r15, rsi                ; settori
    push r9
    xor edx, edx
    call blk_rw                 ; lettura (per i bordi non allineati)
    pop r9
    test rax, rax
    jnz .out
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
    add [rbx + F_POS], r13
    mov rax, r13
    jmp .out
.nospace:
    mov rax, -28                ; ENOSPC
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
