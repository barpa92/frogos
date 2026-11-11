; =============================================================================
;  Frog OS - tcp.asm: il protocollo TCP
;    - apertura attiva (connect) e passiva (listen/accept), chiusura con FIN
;      nei due sensi, RST, TIME_WAIT breve
;    - dati: anello di spedizione (dal primo byte non confermato) e anello di
;      ricezione da 64 KiB; la finestra annunciata e' lo spazio libero
;    - affidabilita': un timer di ritrasmissione per connessione con attesa
;      che raddoppia, ritrasmissione rapida dopo 3 conferme doppie, ripartenza
;      dal primo byte non confermato (go-back-N); i segmenti fuori ordine si
;      scartano e si richiede di nuovo quello atteso
;    - congestione: partenza lenta e crescita lineare (Reno ridotto all'osso)
;    - opzione MSS; niente scala della finestra, SACK o timestamp
;  Come il resto della rete, gira a interrupt disabilitati.
; =============================================================================
bits 64
%include "vfs.inc"
%include "net.inc"

extern ip_output, csum, csum_fold, kmalloc, kfree, rand64, ticks
extern sock_list, sock_alloc, sock_wake, sock_free

TH_FIN      equ 1
TH_SYN      equ 2
TH_RST      equ 4
TH_PSH      equ 8
TH_ACK      equ 0x10

RTO_SYN     equ 100             ; 1 s
RTO_MIN     equ 30              ; 300 ms
RTO_MAX     equ 800
RTX_SYN     equ 5               ; tentativi prima di arrendersi
RTX_DATA    equ 9
LINGER      equ 6000            ; un orfano vive al massimo 60 s
TW_TICKS    equ 100

section .bss
segbuf:     resb 1600           ; segmento in costruzione
x_src:      resd 1
x_dst:      resd 1
x_sport:    resd 1
x_dport:    resd 1
x_seq:      resd 1
x_ack:      resd 1
x_flags:    resd 1
x_win:      resd 1
in_win:     resd 1              ; finestra del segmento in arrivo
in_ip:      resq 1
in_tcp:     resq 1
in_hlen:    resd 1
need_ack:   resd 1

section .text
global tcp_input, tcp_output, tcp_connect, tcp_close, tcp_shutdown_wr, net_tick
global tcp_window_update

; tcp_xmit: parametri in x_*, ecx = byte di dati gia' in segbuf + 20
tcp_xmit:
    push rbx
    push r12
    mov r12d, ecx
    mov rbx, segbuf
    mov eax, [x_sport]
    xchg al, ah
    mov [rbx], ax
    mov eax, [x_dport]
    xchg al, ah
    mov [rbx + 2], ax
    mov eax, [x_seq]
    bswap eax
    mov [rbx + 4], eax
    mov eax, [x_ack]
    bswap eax
    mov [rbx + 8], eax
    mov edx, 20
    test byte [x_flags], TH_SYN
    jz .nosyn
    mov dword [rbx + 20], 0xB4050402    ; opzione MSS = 1460
    mov edx, 24
.nosyn:
    lea eax, [edx*4]            ; lunghezza dell'intestazione nei 4 bit alti
    mov [rbx + 12], al
    mov al, [x_flags]
    mov [rbx + 13], al
    mov eax, [x_win]
    xchg al, ah
    mov [rbx + 14], ax
    mov dword [rbx + 16], 0
    add r12d, edx
    mov edx, [x_src]            ; pseudo-intestazione: indirizzi, 6, lunghezza
    mov ecx, [x_dst]
    add rdx, rcx
    add rdx, 0x0600
    mov eax, r12d
    xchg al, ah
    movzx eax, ax
    add rdx, rax
    mov rdi, rbx
    mov rsi, r12
    call csum
    call csum_fold
    mov [rbx + 16], ax
    mov rdi, rbx
    mov rsi, r12
    mov edx, 6
    mov ecx, [x_dst]
    mov r8d, [x_src]
    call ip_output
    pop r12
    pop rbx
    ret

; rcv_window: rbx = socket -> eax = finestra da annunciare
rcv_window:
    mov eax, TCP_BUF
    sub rax, [rbx + S_RXLEN]
    cmp eax, 65535
    jbe .ok
    mov eax, 65535
.ok:
    ret

; tcp_send_seg: rbx = socket, edi = flag, esi = numero di sequenza, ecx = byte
; di dati, r8 = loro posizione nell'anello a partire dalla testa
tcp_send_seg:
    push r12
    push r13
    push r14
    mov r12d, edi
    mov r13d, esi
    mov r14d, ecx
    test r14d, r14d
    jz .hdr
    mov rax, [rbx + S_TXHEAD]
    add rax, r8
    and eax, TCP_BUF - 1
    mov rsi, [rbx + S_TXBUF]
    add rsi, rax
    mov rdi, segbuf + 20
    mov ecx, TCP_BUF
    sub ecx, eax                ; byte prima del giro dell'anello
    cmp ecx, r14d
    jb .two
    mov ecx, r14d
    rep movsb
    jmp .hdr
.two:
    mov edx, r14d
    sub edx, ecx
    rep movsb
    mov rsi, [rbx + S_TXBUF]
    mov ecx, edx
    rep movsb
.hdr:
    mov eax, [rbx + S_LADDR]
    mov [x_src], eax
    mov eax, [rbx + S_RADDR]
    mov [x_dst], eax
    mov eax, [rbx + S_LPORT]
    mov [x_sport], eax
    mov eax, [rbx + S_RPORT]
    mov [x_dport], eax
    mov [x_seq], r13d
    mov [x_flags], r12d
    xor eax, eax
    test r12d, TH_ACK
    jz .ack
    mov eax, [rbx + S_RCV_NXT]
.ack:
    mov [x_ack], eax
    call rcv_window
    mov [x_win], eax
    mov [rbx + S_LASTWND], eax
    mov ecx, r14d
    call tcp_xmit
    pop r14
    pop r13
    pop r12
    ret

; note_max: rbx = socket -> S_SND_MAX segue S_SND_NXT quando avanza
note_max:
    mov eax, [rbx + S_SND_NXT]
    mov ecx, eax
    sub ecx, [rbx + S_SND_MAX]
    jle .r
    mov [rbx + S_SND_MAX], eax
.r:
    ret

; arm_rtx: rbx = socket -> il timer parte se era fermo
arm_rtx:
    cmp qword [rbx + S_RTX], 0
    jne .out
    mov eax, [rbx + S_RTO]
    add rax, [ticks]
    mov [rbx + S_RTX], rax
.out:
    ret

; tcp_output: rbx = socket -> spedisce cio' che finestra e congestione
; permettono, poi il FIN se l'applicazione ha chiuso
tcp_output:
    mov eax, [rbx + S_STATE]
    cmp eax, ST_EST
    jb .ret
    cmp eax, ST_FIN_WAIT2
    je .ret
    cmp eax, ST_TIME_WAIT
    je .ret
    push r12
    push r13
.loop:
    test dword [rbx + S_FLAGS], SF_FINSENT
    jnz .out
    mov r12d, [rbx + S_SND_NXT]
    sub r12d, [rbx + S_SND_UNA] ; byte in volo
    mov r13, [rbx + S_TXLEN]
    sub r13, r12                ; byte mai spediti
    jle .fin
    mov eax, [rbx + S_SND_WND]
    cmp eax, [rbx + S_CWND]
    jbe .w
    mov eax, [rbx + S_CWND]
.w:
    sub eax, r12d
    jg .room
    test r12d, r12d             ; finestra chiusa e niente in volo: il timer
    jnz .out                    ; mandera' una sonda
    call arm_rtx
    jmp .out
.room:
    cmp rax, r13
    jbe .n1
    mov rax, r13
.n1:
    cmp eax, [rbx + S_MSS]
    jbe .n2
    mov eax, [rbx + S_MSS]
.n2:
    mov ecx, eax
    mov edi, TH_ACK
    cmp rcx, r13
    jne .nopsh
    or edi, TH_PSH
.nopsh:
    mov esi, [rbx + S_SND_NXT]
    mov r8, r12
    push rcx
    call tcp_send_seg
    pop rcx
    add [rbx + S_SND_NXT], ecx
    call note_max
    call arm_rtx
    jmp .loop
.fin:
    test dword [rbx + S_FLAGS], SF_FINPEND
    jz .out
    mov edi, TH_FIN | TH_ACK
    mov esi, [rbx + S_SND_NXT]
    xor ecx, ecx
    call tcp_send_seg
    inc dword [rbx + S_SND_NXT]
    or dword [rbx + S_FLAGS], SF_FINSENT
    call note_max
    call arm_rtx
.out:
    pop r13
    pop r12
.ret:
    ret

; tcp_window_update: rbx = socket. L'applicazione ha letto: se la finestra
; annunciata era quasi chiusa e ora c'e' spazio, lo si fa sapere subito.
tcp_window_update:
    mov eax, [rbx + S_STATE]
    cmp eax, ST_EST
    jb .ret
    cmp eax, ST_FIN_WAIT2
    ja .ret
    call rcv_window
    mov ecx, eax
    sub ecx, [rbx + S_LASTWND]
    cmp ecx, 2 * TCP_MSS
    jl .ret
    cmp dword [rbx + S_LASTWND], 4 * TCP_MSS
    ja .ret
    mov edi, TH_ACK
    mov esi, [rbx + S_SND_NXT]
    xor ecx, ecx
    jmp tcp_send_seg
.ret:
    ret

; tcp_bufs: rbx = socket -> anelli allocati; rax = 0 / -ENOMEM
tcp_bufs:
    cmp qword [rbx + S_TXBUF], 0
    jne .reset                  ; secondo tentativo di connect: gia' pronti
    mov edi, TCP_BUF
    call kmalloc
    mov [rbx + S_RXBUF], rax
    test rax, rax
    jz .nomem
    mov edi, TCP_BUF
    call kmalloc
    mov [rbx + S_TXBUF], rax
    test rax, rax
    jz .nomem
.reset:
    xor eax, eax
    mov [rbx + S_RXHEAD], rax
    mov [rbx + S_RXLEN], rax
    mov [rbx + S_TXHEAD], rax
    mov [rbx + S_TXLEN], rax
    ret
.nomem:
    mov rax, -ENOMEM
    ret

; tcp_init_seq: rbx = socket -> numeri di sequenza e parametri di partenza
tcp_init_seq:
    call rand64
    mov [rbx + S_ISS], eax
    mov [rbx + S_SND_UNA], eax
    inc eax
    mov [rbx + S_SND_NXT], eax
    mov [rbx + S_SND_MAX], eax
    mov dword [rbx + S_MSS], 536
    mov dword [rbx + S_CWND], 10 * TCP_MSS
    mov dword [rbx + S_SSTHRESH], 0x100000
    mov dword [rbx + S_RTO], RTO_SYN
    mov dword [rbx + S_RTXN], 0
    mov dword [rbx + S_DUPACK], 0
    ret

; tcp_connect: rbx = socket con indirizzi e porte -> parte il SYN
tcp_connect:
    call tcp_bufs
    test rax, rax
    jnz .out
    call tcp_init_seq
    mov dword [rbx + S_STATE], ST_SYN_SENT
    mov dword [rbx + S_ERR], 0
    mov edi, TH_SYN
    mov esi, [rbx + S_ISS]
    xor ecx, ecx
    call tcp_send_seg
    mov qword [rbx + S_RTX], 0
    call arm_rtx
    xor eax, eax
.out:
    ret

; tcp_drop: rbx = socket, eax = errore. La connessione non esiste piu'.
tcp_drop:
    mov [rbx + S_ERR], eax
    mov ecx, [rbx + S_STATE]
    mov dword [rbx + S_STATE], ST_CLOSED
    mov qword [rbx + S_RTX], 0
    mov qword [rbx + S_TIMER2], 0
    test dword [rbx + S_FLAGS], SF_ORPHAN
    jnz .dead
    cmp ecx, ST_SYN_RCVD        ; un figlio mai arrivato ad accept
    jne .wake
    mov rax, [rbx + S_PARENT]
    test rax, rax
    jz .dead
    dec dword [rax + S_PENDING]
.dead:
    or dword [rbx + S_FLAGS], SF_DEAD
.wake:
    mov rdi, rbx
    jmp sock_wake

; tcp_send_rst: rbx = socket -> RST all'altro capo
tcp_send_rst:
    mov edi, TH_RST | TH_ACK
    mov esi, [rbx + S_SND_NXT]
    xor ecx, ecx
    jmp tcp_send_seg

; tcp_shutdown_wr: rbx = socket. L'applicazione non scrivera' piu': FIN dopo
; i dati in coda.
tcp_shutdown_wr:
    test dword [rbx + S_FLAGS], SF_FINPEND
    jnz .ret
    mov eax, [rbx + S_STATE]
    cmp eax, ST_EST
    je .est
    cmp eax, ST_CLOSE_WAIT
    jne .ret
    mov dword [rbx + S_STATE], ST_LAST_ACK
    jmp .go
.est:
    mov dword [rbx + S_STATE], ST_FIN_WAIT1
.go:
    or dword [rbx + S_FLAGS], SF_FINPEND
    jmp tcp_output
.ret:
    ret

; tcp_close: rbx = socket il cui file e' stato chiuso
tcp_close:
    mov eax, [rbx + S_STATE]
    cmp eax, ST_LISTEN
    je .listen
    cmp eax, ST_EST
    jb .dead                    ; mai connesso (o SYN in corso): sparisce
    cmp qword [rbx + S_RXLEN], 0
    je .graceful
    cmp eax, ST_CLOSE_WAIT      ; dati mai letti: chiusura brusca, come Linux
    ja .graceful
    call tcp_send_rst
.dead:
    mov dword [rbx + S_STATE], ST_CLOSED
    or dword [rbx + S_FLAGS], SF_DEAD
    ret
.graceful:
    or dword [rbx + S_FLAGS], SF_ORPHAN
    mov rax, [ticks]
    add rax, LINGER
    mov [rbx + S_TIMER2], rax
    call tcp_shutdown_wr
    cmp dword [rbx + S_STATE], ST_CLOSED
    je .dead
    ret
.listen:                        ; via anche le connessioni mai accettate
    push r12
    mov r12, rbx
    mov rbx, [sock_list]
.l:
    test rbx, rbx
    jz .ldone
    cmp [rbx + S_PARENT], r12
    jne .ln
    test dword [rbx + S_FLAGS], SF_DEAD
    jnz .ln
    mov qword [rbx + S_PARENT], 0
    cmp dword [rbx + S_STATE], ST_CLOSED
    je .lk
    call tcp_send_rst
.lk:
    mov dword [rbx + S_STATE], ST_CLOSED
    mov qword [rbx + S_RTX], 0
    or dword [rbx + S_FLAGS], SF_DEAD
.ln:
    mov rbx, [rbx + S_NEXT]
    jmp .l
.ldone:
    mov rbx, r12
    pop r12
    jmp .dead

; ----------------------------------------------------------------------------
; reply_rst: risposta a un segmento che non appartiene a nessuna connessione
; (in_ip, in_tcp; r12d = seq, r13d = ack, r14d = flag, ebp = byte di dati)
reply_rst:
    test r14d, TH_RST
    jnz .ret
    mov rax, [in_ip]
    mov ecx, [rax + 16]
    cmp ecx, -1                 ; mai in risposta a un broadcast
    je .ret
    mov [x_src], ecx
    mov ecx, [rax + 12]
    mov [x_dst], ecx
    mov rax, [in_tcp]
    movzx ecx, word [rax + 2]
    xchg cl, ch
    mov [x_sport], ecx
    movzx ecx, word [rax]
    xchg cl, ch
    mov [x_dport], ecx
    mov dword [x_win], 0
    test r14d, TH_ACK
    jz .noack
    mov [x_seq], r13d
    mov dword [x_ack], 0
    mov dword [x_flags], TH_RST
    jmp .send
.noack:
    mov dword [x_seq], 0
    mov eax, r12d
    add eax, ebp
    test r14d, TH_SYN
    jz .nf
    inc eax
.nf:
    test r14d, TH_FIN
    jz .ns
    inc eax
.ns:
    mov [x_ack], eax
    mov dword [x_flags], TH_RST | TH_ACK
.send:
    xor ecx, ecx
    jmp tcp_xmit
.ret:
    ret

; peer_mss: rbx = socket -> S_MSS dall'opzione MSS del SYN in arrivo
peer_mss:
    mov rsi, [in_tcp]
    mov ecx, [in_hlen]
    mov edx, 20
.opt:
    cmp edx, ecx
    jae .done
    movzx eax, byte [rsi + rdx]
    test eax, eax
    jz .done
    cmp eax, 1
    jne .len
    inc edx
    jmp .opt
.len:
    lea r8d, [edx + 1]
    cmp r8d, ecx
    jae .done
    movzx r8d, byte [rsi + rdx + 1]
    cmp r8d, 2
    jb .done
    cmp eax, 2
    jne .skip
    cmp r8d, 4
    jne .skip
    movzx eax, word [rsi + rdx + 2]
    xchg al, ah
    cmp eax, 64
    jb .done
    cmp eax, TCP_MSS
    jbe .set
    mov eax, TCP_MSS
.set:
    mov [rbx + S_MSS], eax
    ret
.skip:
    add edx, r8d
    jmp .opt
.done:
    ret

; tcp_input: rdi = intestazione IP, rsi = segmento TCP, rdx = byte
tcp_input:
    cmp rdx, 20
    jb .ret0
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov [in_ip], rdi
    mov [in_tcp], rsi
    mov rbx, rdx                ; lunghezza del segmento
    mov eax, [rdi + 12]         ; checksum con la pseudo-intestazione
    mov ecx, [rdi + 16]
    mov edx, eax
    add rdx, rcx
    add rdx, 0x0600
    mov eax, ebx
    xchg al, ah
    movzx eax, ax
    add rdx, rax
    mov rdi, rsi
    mov rsi, rbx
    call csum
    call csum_fold
    test eax, eax
    jnz .out
    mov rsi, [in_tcp]
    movzx eax, byte [rsi + 12]
    shr eax, 4
    shl eax, 2
    cmp eax, 20
    jb .out
    cmp rax, rbx
    ja .out
    mov [in_hlen], eax
    mov ebp, ebx
    sub ebp, eax                ; byte di dati
    lea r15, [rsi + rax]        ; dati
    mov r12d, [rsi + 4]
    bswap r12d                  ; seq
    mov r13d, [rsi + 8]
    bswap r13d                  ; ack
    movzx r14d, byte [rsi + 13] ; flag
    movzx eax, word [rsi + 14]
    xchg al, ah
    mov [in_win], eax
    mov dword [need_ack], 0

    ; --- a quale socket? prima le connessioni, poi chi ascolta ---------------
    mov rdi, [in_ip]
    movzx ecx, word [rsi + 2]
    xchg cl, ch                 ; porta di destinazione (nostra)
    movzx edx, word [rsi]
    xchg dl, dh                 ; porta di chi scrive
    mov r8d, [rdi + 12]         ; il suo indirizzo
    mov r9d, [rdi + 16]         ; il nostro
    xor r10d, r10d              ; candidato in ascolto
    mov rbx, [sock_list]
.find:
    test rbx, rbx
    jz .nomatch
    cmp dword [rbx + S_TYPE], SOCK_STREAM
    jne .fnext
    test dword [rbx + S_FLAGS], SF_DEAD
    jnz .fnext
    cmp [rbx + S_LPORT], ecx
    jne .fnext
    mov eax, [rbx + S_STATE]
    cmp eax, ST_LISTEN
    je .flisten
    cmp eax, ST_CLOSED
    je .fnext
    cmp [rbx + S_RPORT], edx
    jne .fnext
    cmp [rbx + S_RADDR], r8d
    jne .fnext
    cmp [rbx + S_LADDR], r9d
    je .conn
    jmp .fnext
.flisten:
    mov eax, [rbx + S_LADDR]
    test eax, eax
    jz .fl_ok
    cmp eax, r9d
    jne .fnext
.fl_ok:
    mov r10, rbx
.fnext:
    mov rbx, [rbx + S_NEXT]
    jmp .find
.nomatch:
    mov rbx, r10
    test rbx, rbx
    jnz .listen
    call reply_rst
    jmp .out

    ; --- socket in ascolto: un SYN crea la connessione ------------------------
.listen:
    test r14d, TH_RST
    jnz .out
    test r14d, TH_ACK
    jz .l_syn
    call reply_rst
    jmp .out
.l_syn:
    test r14d, TH_SYN
    jz .out
    mov eax, [rbx + S_PENDING]
    cmp eax, [rbx + S_BACKLOG]
    jae .out                    ; coda piena: il SYN verra' ritrasmesso
    push rbx
    mov edi, SOCK_STREAM
    call sock_alloc
    pop rcx                     ; chi ascolta
    test rax, rax
    jz .out
    mov rbx, rax
    mov [rbx + S_PARENT], rcx
    push rcx
    call tcp_bufs
    pop rcx
    test rax, rax
    jz .l_ok
    mov qword [rbx + S_PARENT], 0
    or dword [rbx + S_FLAGS], SF_DEAD
    jmp .out
.l_ok:
    inc dword [rcx + S_PENDING]
    mov dword [rbx + S_PROTO], 6
    mov rdi, [in_ip]
    mov rsi, [in_tcp]
    mov eax, [rdi + 16]
    mov [rbx + S_LADDR], eax
    mov eax, [rdi + 12]
    mov [rbx + S_RADDR], eax
    movzx eax, word [rsi + 2]
    xchg al, ah
    mov [rbx + S_LPORT], eax
    movzx eax, word [rsi]
    xchg al, ah
    mov [rbx + S_RPORT], eax
    or dword [rbx + S_FLAGS], SF_BOUND
    call tcp_init_seq
    call peer_mss
    mov [rbx + S_IRS], r12d
    lea eax, [r12d + 1]
    mov [rbx + S_RCV_NXT], eax
    mov eax, [in_win]
    mov [rbx + S_SND_WND], eax
    mov dword [rbx + S_STATE], ST_SYN_RCVD
.synack:
    mov edi, TH_SYN | TH_ACK
    mov esi, [rbx + S_ISS]
    xor ecx, ecx
    call tcp_send_seg
    mov qword [rbx + S_RTX], 0
    call arm_rtx
    jmp .out

    ; --- connessione esistente -------------------------------------------------
.conn:
    cmp dword [rbx + S_STATE], ST_SYN_SENT
    jne .synced
    test r14d, TH_ACK
    jz .out
    mov eax, [rbx + S_ISS]
    inc eax
    cmp r13d, eax
    je .ss_ack
    call reply_rst              ; conferma di una connessione vecchia rimasta
    jmp .out                    ; all'altro capo: RST, poi il SYN riprovera'
.ss_ack:
    test r14d, TH_RST
    jz .ss_syn
    mov eax, ECONNREFUSED
    call tcp_drop
    jmp .out
.ss_syn:
    test r14d, TH_SYN
    jz .out
    mov [rbx + S_IRS], r12d
    lea eax, [r12d + 1]
    mov [rbx + S_RCV_NXT], eax
    mov [rbx + S_SND_UNA], r13d
    mov eax, [in_win]
    mov [rbx + S_SND_WND], eax
    call peer_mss
    mov dword [rbx + S_STATE], ST_EST
    mov qword [rbx + S_RTX], 0
    mov dword [rbx + S_RTXN], 0
    mov dword [rbx + S_RTO], RTO_MIN
    mov edi, TH_ACK
    mov esi, [rbx + S_SND_NXT]
    xor ecx, ecx
    call tcp_send_seg
    mov rdi, rbx
    call sock_wake
    jmp .out

.synced:
    test r14d, TH_RST
    jz .norst
    mov eax, ECONNRESET
    call tcp_drop
    jmp .out
.norst:
    test r14d, TH_SYN
    jz .nosyn
    cmp dword [rbx + S_STATE], ST_SYN_RCVD  ; SYN ripetuto: di nuovo SYN+ACK
    jne .out
    cmp r12d, [rbx + S_IRS]
    je .synack
    jmp .out
.nosyn:
    test r14d, TH_ACK
    jz .out

    ; --- conferme ----------------------------------------------------------------
    cmp dword [rbx + S_STATE], ST_SYN_RCVD
    jne .ack
    mov eax, [rbx + S_ISS]
    inc eax
    cmp r13d, eax
    jne .out
    mov dword [rbx + S_STATE], ST_EST       ; connessione pronta per accept
    mov [rbx + S_SND_UNA], r13d
    mov eax, [in_win]
    mov [rbx + S_SND_WND], eax
    mov qword [rbx + S_RTX], 0
    mov dword [rbx + S_RTXN], 0
    mov dword [rbx + S_RTO], RTO_MIN
    mov rdi, [rbx + S_PARENT]
    test rdi, rdi
    jz .data
    mov qword [rbx + S_ANEXT], 0
    lea rcx, [rdi + S_ACCQ]
.aq:
    mov rax, [rcx]
    test rax, rax
    jz .aq_put
    lea rcx, [rax + S_ANEXT]
    jmp .aq
.aq_put:
    mov [rcx], rbx
    call sock_wake
    jmp .data
.ack:
    mov eax, r13d
    sub eax, [rbx + S_SND_UNA]              ; byte confermati ora
    mov ecx, [rbx + S_SND_NXT]
    sub ecx, [rbx + S_SND_UNA]              ; in volo
    test eax, eax
    jz .dup
    js .data                                ; conferma vecchia
    mov edx, [rbx + S_SND_MAX]              ; vale tutto cio' che e' stato spedito,
    sub edx, [rbx + S_SND_UNA]              ; anche prima di una ritrasmissione
    cmp eax, edx
    ja .ack_future
    mov edx, eax
    test dword [rbx + S_FLAGS], SF_FINPEND
    jz .adv
    mov rcx, [rbx + S_TXLEN]                ; il nostro FIN viene dopo tutti i dati
    inc rcx
    cmp rdx, rcx
    jne .adv
    or dword [rbx + S_FLAGS], SF_FINACKED | SF_FINSENT
    dec edx
.adv:
    cmp rdx, [rbx + S_TXLEN]
    jbe .adv2
    mov rdx, [rbx + S_TXLEN]
.adv2:
    sub [rbx + S_TXLEN], rdx
    add rdx, [rbx + S_TXHEAD]
    and edx, TCP_BUF - 1
    mov [rbx + S_TXHEAD], rdx
    mov [rbx + S_SND_UNA], r13d
    mov eax, [rbx + S_SND_NXT]              ; l'altro capo aveva gia' piu' di
    sub eax, r13d                           ; quanto stavamo rispedendo
    jns .nxt_ok
    mov [rbx + S_SND_NXT], r13d
.nxt_ok:
    mov dword [rbx + S_RTXN], 0
    mov dword [rbx + S_DUPACK], 0
    mov dword [rbx + S_RTO], RTO_MIN
    mov qword [rbx + S_RTX], 0
    cmp r13d, [rbx + S_SND_NXT]
    je .cwnd
    call arm_rtx
.cwnd:
    mov eax, [rbx + S_CWND]
    mov ecx, [rbx + S_MSS]
    cmp eax, [rbx + S_SSTHRESH]
    jb .grow                                ; partenza lenta: +1 MSS a conferma
    push rax
    mov eax, ecx
    imul eax, ecx
    xor edx, edx
    div dword [rsp]
    mov ecx, eax                            ; poi MSS*MSS/cwnd
    pop rax
    test ecx, ecx
    jnz .grow
    mov ecx, 1
.grow:
    add eax, ecx
    cmp eax, 0x100000
    jbe .cw
    mov eax, 0x100000
.cw:
    mov [rbx + S_CWND], eax
    mov eax, [in_win]
    mov [rbx + S_SND_WND], eax
    mov rdi, rbx
    call sock_wake                          ; spazio per chi scrive
    test dword [rbx + S_FLAGS], SF_FINACKED
    jz .data
    mov eax, [rbx + S_STATE]
    cmp eax, ST_FIN_WAIT1
    jne .fa1
    mov dword [rbx + S_STATE], ST_FIN_WAIT2
    jmp .data
.fa1:
    cmp eax, ST_CLOSING
    jne .fa2
    call enter_time_wait
    jmp .data
.fa2:
    cmp eax, ST_LAST_ACK
    jne .data
    xor eax, eax                            ; chiusura completa nei due sensi
    call tcp_drop
    jmp .out
.ack_future:
    mov dword [need_ack], 1
    jmp .data
.dup:
    test ebp, ebp
    jnz .wnd
    test ecx, ecx
    jz .wnd
    test r14d, TH_FIN
    jnz .wnd
    mov eax, [in_win]
    cmp eax, [rbx + S_SND_WND]
    jne .wnd
    inc dword [rbx + S_DUPACK]
    cmp dword [rbx + S_DUPACK], 3
    jne .wnd
    call rtx_reset                          ; ritrasmissione rapida
    mov eax, [rbx + S_SSTHRESH]
    mov [rbx + S_CWND], eax
.wnd:
    mov eax, [in_win]
    mov [rbx + S_SND_WND], eax

    ; --- dati ------------------------------------------------------------------
.data:
    test ebp, ebp
    jnz .has_data
    cmp r12d, [rbx + S_RCV_NXT]             ; segmento vuoto fuori sequenza: e'
    je .fin                                 ; una sonda (finestra, keepalive) e
    cmp dword [rbx + S_STATE], ST_EST       ; vuole una conferma con la finestra
    jb .fin
    mov dword [need_ack], 1
    jmp .fin
.has_data:
    mov dword [need_ack], 1
    mov eax, [rbx + S_STATE]
    cmp eax, ST_EST
    jb .fin
    cmp eax, ST_FIN_WAIT2
    ja .fin
    mov eax, [rbx + S_RCV_NXT]
    sub eax, r12d                           ; byte che abbiamo gia'
    js .ooo                                 ; buco: segmento fuori ordine
    cmp eax, ebp
    jae .fin                                ; tutto gia' ricevuto
    test dword [rbx + S_FLAGS], SF_ORPHAN
    jz .accept
    call tcp_send_rst                       ; dati per un socket chiuso
    mov eax, ECONNRESET
    call tcp_drop
    jmp .out
.accept:
    mov ecx, ebp
    sub ecx, eax                            ; byte nuovi
    lea rsi, [r15 + rax]
    mov edx, TCP_BUF
    sub rdx, [rbx + S_RXLEN]                ; spazio libero
    cmp rcx, rdx
    jbe .fit
    mov ecx, edx
.fit:
    test ecx, ecx
    jz .fin
    mov rax, [rbx + S_RXHEAD]
    add rax, [rbx + S_RXLEN]
    and eax, TCP_BUF - 1                    ; coda dell'anello
    mov rdi, [rbx + S_RXBUF]
    add rdi, rax
    mov edx, TCP_BUF
    sub edx, eax
    add [rbx + S_RXLEN], rcx
    add [rbx + S_RCV_NXT], ecx
    cmp edx, ecx
    jae .one
    sub ecx, edx
    xchg ecx, edx
    rep movsb
    mov rdi, [rbx + S_RXBUF]
    mov ecx, edx
.one:
    rep movsb
    mov rdi, rbx
    call sock_wake
    jmp .fin
.ooo:
    jmp .reply

    ; --- FIN -------------------------------------------------------------------
.fin:
    test r14d, TH_FIN
    jz .reply
    mov dword [need_ack], 1
    mov eax, r12d
    add eax, ebp
    cmp eax, [rbx + S_RCV_NXT]              ; solo se tutti i dati sono arrivati
    jne .reply
    test dword [rbx + S_FLAGS], SF_FINRCVD
    jnz .reply
    mov eax, [rbx + S_STATE]
    cmp eax, ST_EST
    jb .reply
    inc dword [rbx + S_RCV_NXT]
    or dword [rbx + S_FLAGS], SF_FINRCVD
    cmp eax, ST_EST
    jne .f1
    mov dword [rbx + S_STATE], ST_CLOSE_WAIT
    jmp .fwake
.f1:
    cmp eax, ST_FIN_WAIT1
    jne .f2
    mov dword [rbx + S_STATE], ST_CLOSING
    test dword [rbx + S_FLAGS], SF_FINACKED
    jz .fwake
    call enter_time_wait
    jmp .fwake
.f2:
    cmp eax, ST_FIN_WAIT2
    jne .fwake
    call enter_time_wait
.fwake:
    mov rdi, rbx
    call sock_wake
.reply:
    cmp dword [need_ack], 0
    je .send
    cmp dword [rbx + S_STATE], ST_CLOSED
    je .out
    mov edi, TH_ACK
    mov esi, [rbx + S_SND_NXT]
    xor ecx, ecx
    call tcp_send_seg
.send:
    call tcp_output
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
.ret0:
    ret

; enter_time_wait: rbx = socket
enter_time_wait:
    mov dword [rbx + S_STATE], ST_TIME_WAIT
    mov qword [rbx + S_RTX], 0
    mov rax, [ticks]
    add rax, TW_TICKS
    mov [rbx + S_TIMER2], rax
    ret

; rtx_reset: rbx = socket -> si riparte dal primo byte non confermato, con
; la finestra di congestione dimezzata
rtx_reset:
    mov eax, [rbx + S_SND_UNA]
    mov [rbx + S_SND_NXT], eax
    test dword [rbx + S_FLAGS], SF_FINACKED
    jnz .cw
    and dword [rbx + S_FLAGS], ~SF_FINSENT
.cw:
    mov eax, [rbx + S_CWND]
    shr eax, 1
    mov ecx, [rbx + S_MSS]
    shl ecx, 1
    cmp eax, ecx
    jae .ss
    mov eax, ecx
.ss:
    mov [rbx + S_SSTHRESH], eax
    mov qword [rbx + S_RTX], 0
    ret

; tcp_timeout: rbx = socket il cui timer di ritrasmissione e' scaduto
tcp_timeout:
    mov qword [rbx + S_RTX], 0
    inc dword [rbx + S_RTXN]
    mov eax, [rbx + S_STATE]
    mov ecx, RTX_DATA
    cmp eax, ST_SYN_RCVD
    ja .limit
    mov ecx, RTX_SYN
.limit:
    cmp [rbx + S_RTXN], ecx
    jbe .again
    mov eax, ETIMEDOUT
    jmp tcp_drop
.again:
    mov ecx, [rbx + S_RTO]      ; attesa doppia la prossima volta
    shl ecx, 1
    cmp ecx, RTO_MAX
    jbe .rto
    mov ecx, RTO_MAX
.rto:
    mov [rbx + S_RTO], ecx
    cmp eax, ST_SYN_SENT
    jne .t1
    mov edi, TH_SYN
    jmp .syn
.t1:
    cmp eax, ST_SYN_RCVD
    jne .t2
    mov edi, TH_SYN | TH_ACK
.syn:
    mov esi, [rbx + S_ISS]
    xor ecx, ecx
    call tcp_send_seg
    jmp arm_rtx
.t2:
    mov ecx, [rbx + S_SND_NXT]
    sub ecx, [rbx + S_SND_UNA]
    jnz .resend
    cmp qword [rbx + S_TXLEN], 0
    je .ret
    mov edi, TH_ACK             ; finestra chiusa: una sonda da un byte
    mov esi, [rbx + S_SND_NXT]
    mov ecx, 1
    xor r8d, r8d
    call tcp_send_seg
    inc dword [rbx + S_SND_NXT]
    call note_max
    jmp arm_rtx
.resend:
    call rtx_reset
    mov eax, [rbx + S_MSS]
    mov [rbx + S_CWND], eax
    call tcp_output
    jmp arm_rtx
.ret:
    ret

; net_tick: a ogni tick del timer. Ritrasmissioni, fine dei TIME_WAIT e
; degli orfani, pulizia dei socket finiti.
net_tick:
    push rbx
    push r12
    push r13
    mov r13, [ticks]
    mov rbx, [sock_list]
.l:
    test rbx, rbx
    jz .out
    mov r12, [rbx + S_NEXT]
    test dword [rbx + S_FLAGS], SF_DEAD
    jz .alive
    mov rdi, rbx
    call sock_free
    jmp .n
.alive:
    cmp dword [rbx + S_TYPE], SOCK_STREAM
    jne .n
    mov rax, [rbx + S_RTX]
    test rax, rax
    jz .t2
    cmp r13, rax
    jb .t2
    call tcp_timeout
.t2:
    mov rax, [rbx + S_TIMER2]
    test rax, rax
    jz .n
    cmp r13, rax
    jb .n
    mov qword [rbx + S_TIMER2], 0
    cmp dword [rbx + S_STATE], ST_TIME_WAIT
    je .tw
    test dword [rbx + S_FLAGS], SF_ORPHAN
    jz .n
    cmp dword [rbx + S_STATE], ST_CLOSED    ; orfano che non finisce mai
    je .kill
    call tcp_send_rst
    jmp .kill
.tw:
    mov dword [rbx + S_STATE], ST_CLOSED
    mov rdi, rbx
    call sock_wake
    test dword [rbx + S_FLAGS], SF_ORPHAN
    jz .n
.kill:
    mov dword [rbx + S_STATE], ST_CLOSED
    or dword [rbx + S_FLAGS], SF_DEAD
.n:
    mov rbx, r12
    jmp .l
.out:
    pop r13
    pop r12
    pop rbx
    ret
