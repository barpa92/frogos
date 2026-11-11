; =============================================================================
;  Frog OS - virtnet.asm: scheda di rete virtio-net (PCI legacy, porte I/O)
;    - una scheda (1AF4:1000): eth0, indirizzo MAC letto dal dispositivo
;    - coda 0 = ricezione: 64 buffer da 2 KiB sempre a disposizione della scheda
;    - coda 1 = trasmissione: 64 buffer; un pacchetto = un descrittore
;    - ricezione a interrupt: ogni frame passa subito a net_rx (net.asm)
;    - intestazione virtio di 10 byte davanti a ogni frame, tutta a zero:
;      niente checksum o segmentazione delegati alla scheda
;  Tutto gira a interrupt disabilitati: nessun lock.
; =============================================================================
bits 64
%include "vfs.inc"

extern irq_install, net_rx, net_set_mac

KERNEL_VMA  equ 0xFFFFFFFF80000000
VQ_MAX      equ 256
VRING_SIZE  equ 16384
NBUF        equ 64              ; buffer per direzione
BUFSZ       equ 2048
VHDR        equ 10              ; struct virtio_net_hdr (senza MRG_RXBUF)

VIO_FEATURES    equ 0x00
VIO_GFEATURES   equ 0x04
VIO_QADDR       equ 0x08
VIO_QSIZE       equ 0x0C
VIO_QSEL        equ 0x0E
VIO_NOTIFY      equ 0x10
VIO_STATUS      equ 0x12
VIO_ISR         equ 0x13
VIO_MAC         equ 0x14
F_MAC           equ 1 << 5

section .bss nobits alloc noexec write align=4096
rx_ring:    resb VRING_SIZE
tx_ring:    resb VRING_SIZE
rx_bufs:    resb NBUF * BUFSZ
tx_bufs:    resb NBUF * BUFSZ

section .bss
global nic_present, nic_rx_packets, nic_tx_packets, nic_rx_bytes, nic_tx_bytes, nic_tx_drops
nic_present:    resq 1
nic_port:       resq 1
nic_qsize:      resq 2          ; rx, tx
nic_used:       resq 2          ; offset dell'anello "used"
rx_last:        resq 1          ; prossima voce "used" da leggere
rx_avail:       resq 1
tx_last:        resq 1
tx_avail:       resq 1
tx_free:        resq 1          ; bit = buffer di trasmissione libero
nic_rx_packets: resq 1
nic_tx_packets: resq 1
nic_rx_bytes:   resq 1
nic_tx_bytes:   resq 1
nic_tx_drops:   resq 1
nic_mac:        resb 8

section .text
global virtnet_init, virtnet_send

pci_read:
    mov eax, edi
    or eax, 0x80000000
    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    in eax, dx
    ret

pci_write:
    mov eax, edi
    or eax, 0x80000000
    mov dx, 0xCF8
    out dx, eax
    mov eax, esi
    mov dx, 0xCFC
    out dx, eax
    ret

; PORT reg -> dx = porta del registro
%macro PORT 1
    mov dx, [nic_port]
    add dx, %1
%endmacro

virtnet_init:
    push rbx
    push r12
    push r13
    xor ebx, ebx
.scan:
    mov edi, ebx
    shl edi, 11
    call pci_read
    cmp eax, 0x10001AF4         ; virtio-net legacy/transitional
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
    mov [nic_port], rax
    lea edi, [ebx + 0x04]       ; comando: I/O + bus master, INTx attivo
    call pci_read
    or eax, 5
    and eax, ~(1 << 10)
    mov esi, eax
    lea edi, [ebx + 0x04]
    call pci_write
    lea edi, [ebx + 0x3C]
    call pci_read
    movzx r12d, al              ; linea di interrupt

    PORT VIO_STATUS             ; reset, ACKNOWLEDGE, DRIVER
    xor al, al
    out dx, al
    mov al, 1
    out dx, al
    mov al, 3
    out dx, al
    PORT VIO_FEATURES           ; unica funzione usata: l'indirizzo MAC
    in eax, dx
    and eax, F_MAC
    PORT VIO_GFEATURES
    out dx, eax
    xor ecx, ecx
.mac:
    PORT VIO_MAC
    add dx, cx
    in al, dx
    mov [nic_mac + rcx], al
    inc ecx
    cmp ecx, 6
    jne .mac

    xor r13d, r13d              ; le due code
.queue:
    PORT VIO_QSEL
    mov ax, r13w
    out dx, ax
    PORT VIO_QSIZE
    in ax, dx
    movzx eax, ax
    test eax, eax
    jz .out
    cmp eax, VQ_MAX
    ja .out
    mov [nic_qsize + r13*8], rax
    imul ecx, eax, 18           ; descrittori (16N) + avail (6 + 2N)
    add ecx, 6 + 4095
    and ecx, -4096
    mov [nic_used + r13*8], rcx
    mov rdi, rx_ring
    test r13d, r13d
    jz .zero
    mov rdi, tx_ring
.zero:
    push rdi
    xor eax, eax
    mov ecx, VRING_SIZE / 8
    rep stosq
    pop rax
    mov rcx, KERNEL_VMA
    sub rax, rcx
    shr rax, 12
    PORT VIO_QADDR
    out dx, eax
    inc r13d
    cmp r13d, 2
    jne .queue

    ; ricezione: tutti i buffer alla scheda (descrittore i = buffer i)
    xor ecx, ecx
.rxfill:
    mov rax, rcx
    shl rax, 11
    add rax, rx_bufs
    mov rdx, KERNEL_VMA
    sub rax, rdx
    mov rdx, rcx
    shl rdx, 4
    mov [rx_ring + rdx], rax
    mov dword [rx_ring + rdx + 8], BUFSZ
    mov word [rx_ring + rdx + 12], 2    ; WRITE: scrive la scheda
    mov rax, [nic_qsize]
    shl rax, 4
    mov [rx_ring + rax + 4 + rcx*2], cx
    inc ecx
    cmp ecx, NBUF
    jne .rxfill
    mov qword [rx_avail], NBUF
    mov rax, [nic_qsize]
    shl rax, 4
    mov word [rx_ring + rax + 2], NBUF
    ; trasmissione: niente interrupt a pacchetto spedito
    mov rax, [nic_qsize + 8]
    shl rax, 4
    mov word [tx_ring + rax], 1         ; VRING_AVAIL_F_NO_INTERRUPT
    mov qword [tx_free], -1

    PORT VIO_STATUS             ; DRIVER_OK
    mov al, 7
    out dx, al
    PORT VIO_NOTIFY             ; ci sono buffer per ricevere
    xor ax, ax
    out dx, ax
    mov qword [nic_present], 1
    mov rdi, nic_mac
    call net_set_mac
    cmp r12d, 15
    ja .out
    test r12d, r12d
    jz .out
    cmp r12d, 2
    je .out
    mov edi, r12d
    mov rsi, virtnet_irq
    call irq_install
.out:
    pop r13
    pop r12
    pop rbx
    ret

; virtnet_irq: frame arrivati -> net_rx, poi i buffer tornano alla scheda
virtnet_irq:
    cmp qword [nic_present], 0
    je .ret
    push rbx
    push r12
    push r13
    PORT VIO_ISR
    in al, dx                   ; conferma (la linea puo' essere condivisa)
    mov r12, [nic_used]
    add r12, rx_ring            ; anello "used"
    xor r13d, r13d              ; buffer restituiti
.next:
    mov ax, [r12 + 2]
    cmp ax, [rx_last]
    je .done
    mov rax, [rx_last]
    xor edx, edx
    div qword [nic_qsize]
    mov ebx, [r12 + 4 + rdx*8]      ; id = buffer
    mov esi, [r12 + 8 + rdx*8]      ; byte scritti dalla scheda
    inc qword [rx_last]
    cmp ebx, NBUF
    jae .next
    sub esi, VHDR
    jbe .recycle
    cmp esi, BUFSZ - VHDR
    ja .recycle
    inc qword [nic_rx_packets]
    add [nic_rx_bytes], rsi
    mov rdi, rbx
    shl rdi, 11
    lea rdi, [rx_bufs + rdi + VHDR]
    call net_rx
.recycle:
    mov rax, [rx_avail]
    xor edx, edx
    div qword [nic_qsize]
    mov rax, [nic_qsize]
    shl rax, 4
    mov [rx_ring + rax + 4 + rdx*2], bx
    inc qword [rx_avail]
    mov rcx, [rx_avail]
    mov [rx_ring + rax + 2], cx
    inc r13d
    jmp .next
.done:
    test r13d, r13d
    jz .out
    mfence
    PORT VIO_NOTIFY
    xor ax, ax
    out dx, ax
.out:
    pop r13
    pop r12
    pop rbx
.ret:
    ret

; virtnet_send: rdi = frame Ethernet, rsi = lunghezza (<= 1514). A interrupt
; disabilitati. Se la scheda non ha ancora spedito i precedenti, il pacchetto
; si perde (ci pensano le ritrasmissioni).
virtnet_send:
    cmp qword [nic_present], 0
    je .ret
    cmp rsi, 1514
    ja .ret
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    mov rbx, [nic_used + 8]
    add rbx, tx_ring
.reclaim:                       ; buffer gia' spediti: di nuovo liberi
    mov ax, [rbx + 2]
    cmp ax, [tx_last]
    je .pick
    mov rax, [tx_last]
    xor edx, edx
    div qword [nic_qsize + 8]
    mov eax, [rbx + 4 + rdx*8]
    and eax, NBUF - 1
    bts qword [tx_free], rax
    inc qword [tx_last]
    jmp .reclaim
.pick:
    bsf rbx, [tx_free]
    jz .drop
    btr qword [tx_free], rbx
    mov rdi, rbx
    shl rdi, 11
    add rdi, tx_bufs
    mov rdx, rdi
    xor eax, eax
    mov [rdi], rax              ; intestazione virtio a zero
    mov [rdi + 8], ax
    add rdi, VHDR
    mov rsi, r12
    mov rcx, r13
    rep movsb
    mov rcx, r13
    cmp rcx, 60                 ; un frame Ethernet ha almeno 60 byte
    jae .len
    mov ecx, 60
    sub rcx, r13
    xor eax, eax
    rep stosb
    mov ecx, 60
.len:
    add ecx, VHDR
    mov rax, KERNEL_VMA
    sub rdx, rax
    mov rax, rbx
    shl rax, 4
    mov [tx_ring + rax], rdx
    mov [tx_ring + rax + 8], ecx
    mov word [tx_ring + rax + 12], 0
    mov rax, [tx_avail]
    xor edx, edx
    div qword [nic_qsize + 8]
    mov rax, [nic_qsize + 8]
    shl rax, 4
    mov [tx_ring + rax + 4 + rdx*2], bx
    mfence
    inc qword [tx_avail]
    mov rcx, [tx_avail]
    mov [tx_ring + rax + 2], cx
    mfence
    PORT VIO_NOTIFY
    mov ax, 1
    out dx, ax
    inc qword [nic_tx_packets]
    add [nic_tx_bytes], r13
    jmp .out
.drop:
    inc qword [nic_tx_drops]
.out:
    pop r13
    pop r12
    pop rbx
.ret:
    ret
