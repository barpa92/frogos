; =============================================================================
;  Frog OS - net.asm: il cuore della rete
;    - Ethernet: smistamento dei frame ricevuti (ARP, IPv4)
;    - ARP: tabella di 16 voci, risposte, richieste; un pacchetto in attesa
;      per ogni indirizzo non ancora risolto
;    - IPv4: intestazioni, checksum, instradamento (rete locale o gateway),
;      niente frammentazione (i frammenti in arrivo si scartano)
;    - ICMP: risposta al ping; tutti gli ICMP arrivano anche ai socket RAW
;    - loopback: 127.0.0.0/8 e il proprio indirizzo passano da una coda
;  Tutte le funzioni girano a interrupt disabilitati (da un interrupt, o da
;  una chiamata di sistema dopo cli): un solo flusso alla volta, nessun lock.
; =============================================================================
bits 64
%include "vfs.inc"
%include "net.inc"

extern virtnet_send, nic_present, kmalloc, kfree
extern tcp_input, udp_input, raw_deliver

NARP        equ 16
A_IP        equ 0
A_STATE     equ 4               ; 0 libera, 1 in attesa di risposta, 2 valida
A_MAC       equ 8
A_PEND      equ 16              ; frame in attesa (heap) e sua lunghezza
A_PLEN      equ 24
A_SIZE      equ 32

section .bss
global net_up, my_ip, my_mask, my_gw, my_mac
net_up:     resq 1              ; eth0 configurata e attiva
my_ip:      resd 1
my_mask:    resd 1
my_gw:      resd 1
ip_ident:   resd 1
my_mac:     resb 8
arp_tab:    resb NARP * A_SIZE
arp_next:   resq 1
lo_head:    resq 1
lo_tail:    resq 1
lo_busy:    resq 1
txframe:    resb 1600           ; frame in uscita: Ethernet + IP + dati
arpbuf:     resb 64
icmpbuf:    resb 1600

section .text
global net_set_mac, net_rx, ip_output, ip_src_for, csum, csum_fold

; net_set_mac: rdi = MAC della scheda. eth0 parte con gli indirizzi della
; rete "user" di QEMU (10.0.2.15/24, gateway 10.0.2.2); ifconfig e route
; li cambiano.
net_set_mac:
    mov eax, [rdi]
    mov [my_mac], eax
    mov ax, [rdi + 4]
    mov [my_mac + 4], ax
    mov dword [my_ip], 0x0F02000A       ; 10.0.2.15
    mov dword [my_mask], 0x00FFFFFF     ; 255.255.255.0
    mov dword [my_gw], 0x0202000A       ; 10.0.2.2
    mov qword [net_up], 1
    ret

; csum: rdi = dati, rsi = byte, rdx = somma di partenza -> rax = somma (da
; ripiegare con csum_fold). Le parole si sommano come stanno in memoria: il
; risultato va scritto nel pacchetto cosi' com'e'.
csum:
    mov rax, rdx
.l:
    cmp rsi, 8
    jb .w
    mov ecx, [rdi]
    add rax, rcx
    mov ecx, [rdi + 4]
    add rax, rcx
    add rdi, 8
    sub rsi, 8
    jmp .l
.w:
    cmp rsi, 2
    jb .odd
    movzx ecx, word [rdi]
    add rax, rcx
    add rdi, 2
    sub rsi, 2
    jmp .w
.odd:
    test rsi, rsi
    jz .d
    movzx ecx, byte [rdi]
    add rax, rcx
.d:
    ret

; csum_fold: rax = somma -> ax = checksum (complemento a uno)
csum_fold:
    mov rcx, rax
    shr rcx, 32
    mov eax, eax
    add rax, rcx
.f:
    mov rcx, rax
    shr rcx, 16
    jz .done
    and eax, 0xFFFF
    add rax, rcx
    jmp .f
.done:
    not ax
    movzx eax, ax
    ret

; ============================================================================
;  Ricezione
; ============================================================================
; net_rx: rdi = frame Ethernet, rsi = lunghezza
net_rx:
    cmp rsi, 14
    jb .out
    movzx eax, word [rdi + 12]
    add rdi, 14
    sub rsi, 14
    cmp eax, 0x0008             ; 0x0800: IPv4
    je ip_input
    cmp eax, 0x0608             ; 0x0806: ARP
    je arp_input
.out:
    ret

; ============================================================================
;  ARP
; ============================================================================
; arp_find: ecx = IP -> rax = voce o 0
arp_find:
    mov rax, arp_tab
    mov edx, NARP
.l:
    cmp dword [rax + A_STATE], 0
    je .n
    cmp [rax + A_IP], ecx
    je .out
.n:
    add rax, A_SIZE
    dec edx
    jnz .l
    xor eax, eax
.out:
    ret

; arp_new: ecx = IP -> rax = voce nuova (una libera, o la piu' vecchia a turno)
arp_new:
    push rbx
    push rcx
    mov rbx, arp_tab
    mov edx, NARP
.l:
    cmp dword [rbx + A_STATE], 0
    je .got
    add rbx, A_SIZE
    dec edx
    jnz .l
    mov rax, [arp_next]
    inc qword [arp_next]
    and eax, NARP - 1
    shl rax, 5
    lea rbx, [arp_tab + rax]
    mov rdi, [rbx + A_PEND]
    test rdi, rdi
    jz .got
    call kfree
.got:
    pop rcx
    mov [rbx + A_IP], ecx
    mov dword [rbx + A_STATE], 1
    mov qword [rbx + A_PEND], 0
    mov rax, rbx
    pop rbx
    ret

; arp_send: edi = operazione (1 richiesta, 2 risposta), rsi = MAC di
; destinazione (0 = a tutti), ecx = IP cercato o destinatario
arp_send:
    push rbx
    mov rbx, arpbuf
    mov rax, -1                 ; Ethernet: destinazione
    test rsi, rsi
    jz .bc
    mov eax, [rsi]
    mov [rbx], eax
    mov ax, [rsi + 4]
    mov [rbx + 4], ax
    mov eax, [rsi]              ; ARP: MAC del destinatario
    mov [rbx + 32], eax
    mov ax, [rsi + 4]
    mov [rbx + 36], ax
    jmp .src
.bc:
    mov [rbx], eax
    mov [rbx + 4], ax
    mov dword [rbx + 32], 0
    mov word [rbx + 36], 0
.src:
    mov eax, [my_mac]
    mov [rbx + 6], eax
    mov [rbx + 22], eax
    mov ax, [my_mac + 4]
    mov [rbx + 10], ax
    mov [rbx + 26], ax
    mov word [rbx + 12], 0x0608
    mov dword [rbx + 14], 0x00080100    ; Ethernet, IPv4
    mov word [rbx + 18], 0x0406         ; 6 byte di MAC, 4 di IP
    mov eax, edi
    xchg al, ah
    mov [rbx + 20], ax
    mov eax, [my_ip]
    mov [rbx + 28], eax
    mov [rbx + 38], ecx
    mov rdi, rbx
    mov esi, 42
    call virtnet_send
    pop rbx
    ret

; arp_input: rdi = pacchetto ARP, rsi = lunghezza
arp_input:
    cmp rsi, 28
    jb .ret
    cmp dword [rdi], 0x00080100
    jne .ret
    cmp qword [net_up], 0
    je .ret
    push rbx
    push r12
    mov r12, rdi
    mov ecx, [r12 + 14]         ; IP di chi scrive
    call arp_find
    mov rbx, rax
    test rax, rax
    jnz .learn
    mov eax, [r12 + 24]         ; non lo conosciamo: lo impariamo solo se
    cmp eax, [my_ip]            ; cerca proprio noi
    jne .reply
    mov ecx, [r12 + 14]
    call arp_new
    mov rbx, rax
.learn:
    mov eax, [r12 + 8]
    mov [rbx + A_MAC], eax
    mov ax, [r12 + 12]
    mov [rbx + A_MAC + 4], ax
    mov dword [rbx + A_STATE], 2
    mov rdi, [rbx + A_PEND]     ; c'era un pacchetto che aspettava questo MAC
    test rdi, rdi
    jz .reply
    mov qword [rbx + A_PEND], 0
    mov eax, [rbx + A_MAC]
    mov [rdi], eax
    mov ax, [rbx + A_MAC + 4]
    mov [rdi + 4], ax
    push rdi
    mov rsi, [rbx + A_PLEN]
    call virtnet_send
    pop rdi
    call kfree
.reply:
    cmp word [r12 + 6], 0x0100  ; richiesta...
    jne .out
    mov ecx, [r12 + 24]         ; ...per il nostro indirizzo
    cmp ecx, [my_ip]
    jne .out
    mov edi, 2
    lea rsi, [r12 + 8]
    mov ecx, [r12 + 14]
    call arp_send
.out:
    pop r12
    pop rbx
.ret:
    ret

; eth_out: txframe contiene un pacchetto IP da rsi byte (frame compreso),
; ecx = prossimo salto. Se il MAC non e' noto il frame aspetta la risposta ARP.
eth_out:
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13d, ecx
    mov eax, [my_mac]
    mov [txframe + 6], eax
    mov ax, [my_mac + 4]
    mov [txframe + 10], ax
    mov word [txframe + 12], 0x0008
    cmp ecx, -1                 ; 255.255.255.255 o broadcast della rete
    je .bcast
    mov eax, [my_mask]
    not eax
    mov edx, ecx
    and edx, eax
    cmp edx, eax
    je .bcast
    call arp_find
    mov rbx, rax
    test rax, rax
    jz .unknown
    cmp dword [rbx + A_STATE], 2
    jne .pending
    mov eax, [rbx + A_MAC]
    mov [txframe], eax
    mov ax, [rbx + A_MAC + 4]
    mov [txframe + 4], ax
.send:
    mov rdi, txframe
    mov rsi, r12
    call virtnet_send
    jmp .out
.bcast:
    mov dword [txframe], -1
    mov word [txframe + 4], -1
    jmp .send
.unknown:
    mov ecx, r13d
    call arp_new
    mov rbx, rax
.pending:
    mov rdi, [rbx + A_PEND]     ; un solo pacchetto in attesa: l'ultimo
    test rdi, rdi
    jz .stash
    call kfree
    mov qword [rbx + A_PEND], 0
.stash:
    mov rdi, r12
    call kmalloc
    test rax, rax
    jz .ask
    mov [rbx + A_PEND], rax
    mov [rbx + A_PLEN], r12
    mov rdi, rax
    mov rsi, txframe
    mov rcx, r12
    rep movsb
.ask:
    mov edi, 1
    xor esi, esi
    mov ecx, r13d
    call arp_send
.out:
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  IPv4
; ============================================================================
; is_local: ecx = IP -> ZF = 1 se e' questa macchina (127.x.x.x o eth0)
is_local:
    cmp cl, 127
    je .out
    cmp qword [net_up], 0
    je .no
    cmp ecx, [my_ip]
    ret
.no:
    or eax, 1                   ; ZF = 0
.out:
    ret

; ip_src_for: ecx = destinazione -> eax = indirizzo di partenza giusto
ip_src_for:
    mov eax, ecx
    call is_local               ; a se stessi: stesso indirizzo
    je .out
    mov eax, [my_ip]
.out:
    ret

; ip_output: rdi = dati (intestazione di trasporto compresa), rsi = byte,
; edx = protocollo, ecx = destinazione, r8d = mittente (0 = lo sceglie)
; -> rax = 0 / -errno
ip_output:
    cmp rsi, 1480
    ja .toobig
    push rbx
    push r12
    push r13
    push r14
    mov r12, rsi
    mov r13d, ecx
    mov r14, rdi
    mov ebx, edx
    test r8d, r8d
    jnz .src
    call ip_src_for
    mov r8d, eax
.src:
    mov ecx, r13d
    call is_local
    je .hdr
    mov rax, -ENETUNREACH
    cmp qword [net_up], 0
    je .out
.hdr:
    mov word [txframe + 14], 0x0045     ; versione 4, 20 byte, TOS 0
    lea eax, [r12 + 20]
    xchg al, ah
    mov [txframe + 16], ax
    inc dword [ip_ident]
    mov eax, [ip_ident]
    xchg al, ah
    mov [txframe + 18], ax
    mov word [txframe + 20], 0x0040     ; non frammentare
    mov byte [txframe + 22], 64         ; TTL
    mov [txframe + 23], bl
    mov word [txframe + 24], 0
    mov [txframe + 26], r8d
    mov [txframe + 30], r13d
    mov rdi, txframe + 14
    mov esi, 20
    xor edx, edx
    call csum
    call csum_fold
    mov [txframe + 24], ax
    mov rdi, txframe + 34
    mov rsi, r14
    mov rcx, r12
    rep movsb
    mov ecx, r13d
    call is_local
    jne .wire
    mov rdi, txframe + 14               ; a noi stessi: in coda, poi si smaltisce
    lea rsi, [r12 + 20]
    call lo_enqueue
    call lo_drain
    xor eax, eax
    jmp .out
.wire:
    mov ecx, r13d                       ; stessa rete: diretto; se no al gateway
    cmp ecx, -1
    je .direct
    mov eax, ecx
    xor eax, [my_ip]
    and eax, [my_mask]
    jz .direct
    mov ecx, [my_gw]
    mov rax, -ENETUNREACH
    test ecx, ecx
    jz .out
.direct:
    lea rsi, [r12 + 34]
    call eth_out
    xor eax, eax
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.toobig:
    mov rax, -EMSGSIZE
    ret

; lo_enqueue: rdi = pacchetto IP, rsi = byte -> copia in coda al loopback
lo_enqueue:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    lea rdi, [rsi + 16]
    call kmalloc
    test rax, rax
    jz .out
    mov qword [rax], 0
    mov [rax + 8], r13
    lea rdi, [rax + 16]
    mov rsi, r12
    mov rcx, r13
    rep movsb
    mov rcx, [lo_tail]
    test rcx, rcx
    jz .first
    mov [rcx], rax
    jmp .tail
.first:
    mov [lo_head], rax
.tail:
    mov [lo_tail], rax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; lo_drain: consegna i pacchetti in coda (uno alla volta: chi risponde
; accoda soltanto, cosi' non si scende mai in ricorsione)
lo_drain:
    cmp qword [lo_busy], 0
    jne .ret
    mov qword [lo_busy], 1
    push rbx
.l:
    mov rbx, [lo_head]
    test rbx, rbx
    jz .done
    mov rax, [rbx]
    mov [lo_head], rax
    test rax, rax
    jnz .go
    mov qword [lo_tail], 0
.go:
    lea rdi, [rbx + 16]
    mov rsi, [rbx + 8]
    call ip_input
    mov rdi, rbx
    call kfree
    jmp .l
.done:
    pop rbx
    mov qword [lo_busy], 0
.ret:
    ret

; ip_input: rdi = pacchetto IP, rsi = byte ricevuti
ip_input:
    cmp rsi, 20
    jb .ret
    movzx eax, byte [rdi]
    mov ecx, eax
    shr ecx, 4
    cmp ecx, 4
    jne .ret
    and eax, 15
    shl eax, 2                  ; lunghezza dell'intestazione
    cmp eax, 20
    jb .ret
    movzx edx, word [rdi + 2]
    xchg dl, dh                 ; lunghezza totale
    cmp rdx, rsi
    ja .ret
    cmp edx, eax
    jb .ret
    test byte [rdi + 6], 0x3F   ; frammenti: non gestiti
    jnz .ret
    cmp byte [rdi + 7], 0
    jne .ret
    mov ecx, [rdi + 16]         ; destinazione: noi, loopback o broadcast
    cmp cl, 127
    je .mine
    cmp ecx, -1
    je .mine
    cmp ecx, [my_ip]
    je .mine
    mov r8d, [my_mask]
    not r8d
    mov r9d, ecx
    and r9d, r8d
    cmp r9d, r8d
    jne .ret
    xor ecx, [my_ip]
    and ecx, [my_mask]
    jnz .ret
.mine:
    push rdi
    push rax
    push rdx
    mov esi, eax                ; checksum dell'intestazione
    xor edx, edx
    call csum
    call csum_fold
    mov ecx, eax
    pop rdx
    pop rax
    pop rdi
    test ecx, ecx
    jnz .ret
    lea rsi, [rdi + rax]        ; dati
    sub edx, eax
    movzx ecx, byte [rdi + 9]
    cmp ecx, 6
    je tcp_input
    cmp ecx, 17
    je udp_input
    cmp ecx, 1
    je icmp_input
.ret:
    ret

; ============================================================================
;  ICMP
; ============================================================================
; icmp_input: rdi = intestazione IP, rsi = messaggio ICMP, rdx = byte
icmp_input:
    cmp rdx, 8
    jb .ret
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rdi, r12                ; checksum del messaggio
    mov rsi, r13
    xor edx, edx
    call csum
    call csum_fold
    test eax, eax
    jnz .out
    mov rdi, rbx                ; una copia a chi ascolta (ping)
    mov rsi, r12
    sub rsi, rbx
    add rsi, r13
    call raw_deliver
    cmp byte [r12], 8           ; echo request -> echo reply
    jne .out
    cmp r13, 1480
    ja .out
    mov rdi, icmpbuf
    mov rsi, r12
    mov rcx, r13
    rep movsb
    mov word [icmpbuf], 0
    mov word [icmpbuf + 2], 0
    mov rdi, icmpbuf
    mov rsi, r13
    xor edx, edx
    call csum
    call csum_fold
    mov [icmpbuf + 2], ax
    mov rdi, icmpbuf
    mov rsi, r13
    mov edx, 1
    mov ecx, [rbx + 12]         ; a chi ha chiesto
    mov r8d, [rbx + 16]         ; dall'indirizzo che ha chiamato...
    cmp r8d, -1
    jne .send
    xor r8d, r8d                ; ...se non era un broadcast
.send:
    call ip_output
.out:
    pop r13
    pop r12
    pop rbx
.ret:
    ret
