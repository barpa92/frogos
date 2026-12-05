; =============================================================================
;  Frog OS - audio.asm: scheda audio AC97 (Intel ICH, in QEMU: -device AC97)
;  e /dev/dsp con l'interfaccia OSS di Linux.
;
;  - la scheda suona campioni a 16 bit stereo da una lista di 32 descrittori
;    (BDL), ognuno con un buffer di 4 KB nella memoria del kernel (per il DMA:
;    indirizzo fisico = virtuale - KERNEL_VMA)
;  - write() converte cio' che arriva (8 o 16 bit, mono o stereo, come detto
;    con gli ioctl) e riempie i buffer; se sono tutti in coda aspetta un tick
;  - frequenza variabile (VRA) da 8000 a 48000 Hz
;  Nessun interrupt: la posizione si legge dai registri (CIV) quando serve.
;  - per ALSA (plugin "oss" di alsa-plugins, cosi' suonano Firefox e gli altri
;    programmi ALSA): GETOPTR (posizione di riproduzione, modulo il buffer di
;    SETFRAGMENT), SETTRIGGER, write non bloccante, poll con POLLOUT solo se
;    c'e' posto
; =============================================================================
bits 64
default rel
%include "vfs.inc"

extern copy_from_user, copy_to_user, sleep_on, timer_chan, signal_pending

ENODEV      equ 19
EINTR       equ 4
EINVAL      equ 22
ENOTTY      equ 25
EFAULT      equ 14

KERNEL_VMA  equ 0xFFFFFFFF80000000 ; il kernel sta in alto: fisico = virtuale - KERNEL_VMA
NBUF        equ 32              ; descrittori (il massimo dell'AC97)
BUFB        equ 4096            ; byte per buffer: 1024 campioni stereo a 16 bit (all'inizio)
BUFMIN      equ 4096            ; ...da tanto (buffer piccoli: Firefox, poca latenza)
BUFMAX      equ 32768           ; ...fino a tanto, secondo SETFRAGMENT: ogni descrittore ha il suo posto
; registri del bus master (NABM), canale PCM in uscita
PO_BDBAR    equ 0x10
PO_CIV      equ 0x14            ; descrittore in riproduzione
PO_LVI      equ 0x15            ; ultimo descrittore valido
PO_SR       equ 0x16            ; stato: bit 0 = fermo (DCH)
PO_PICB     equ 0x18
PO_CR       equ 0x1B            ; bit 0 = in corsa, bit 1 = reset dei registri
GLOB_CNT    equ 0x2C
GLOB_STA    equ 0x30
; registri del codec (NAM)
NAM_RESET   equ 0x00
NAM_MASTER  equ 0x02
NAM_PCMOUT  equ 0x18
NAM_EXTID   equ 0x28
NAM_EXTCTL  equ 0x2A
NAM_DACRATE equ 0x2C
; formati OSS
AFMT_U8     equ 0x08
AFMT_S16_LE equ 0x10
DSP_CAP_TRIGGER equ 0x1000
PCM_ENABLE_OUTPUT equ 2
POLLOUT     equ 4
EAGAIN      equ 11
EBUSY       equ 16

section .bss
alignb 4096
dsp_bufs:   resb NBUF * BUFMAX
dsp_bdl:    resq NBUF           ; indirizzo (dword), campioni (word), flag (word)
dsp_tmp:    resb 2048
nam_port:   resd 1
nabm_port:  resd 1
dsp_rate:   resd 1
dsp_fmt:    resd 1
dsp_chans:  resd 1
dsp_widx:   resd 1              ; descrittore che si sta riempiendo
dsp_wfill:  resd 1              ; byte gia' scritti in quel buffer
dsp_started: resd 1
dsp_trig:   resd 1              ; 1 = l'uscita puo' partire (SETTRIGGER)
dsp_paused: resd 1              ; 1 = fermata da SETTRIGGER dopo essere partita
dsp_ring:   resd 1              ; byte del buffer dell'utente (SETFRAGMENT), 0 = il nostro
dsp_bsz:    resd 1              ; byte usati di ogni buffer: la coda deve contenere quello dell'utente
dsp_wframes: resq 1             ; frame accettati da RESET in poi
dsp_pmax:   resq 1              ; frame suonati gia' detti: la posizione non torna indietro
dsp_frag:   resd 1              ; byte di un frammento dell'utente (SETFRAGMENT), 0 = nessuno
audio_present: resb 1
dsp_vra:    resb 1

section .rodata
align 8
dsp_lines:  dq t_started, dsp_started, 4, t_trig, dsp_trig, 4, t_paused, dsp_paused, 4
            dq t_rate, dsp_rate, 4, t_chans, dsp_chans, 4, t_fmt, dsp_fmt, 4
            dq t_bsz, dsp_bsz, 4, t_ring, dsp_ring, 4, t_frag, dsp_frag, 4
            dq t_widx, dsp_widx, 4, t_wfill, dsp_wfill, 4, t_wfr, dsp_wframes, 0, 0
t_nodsp:    db "nessuna scheda", 10, 0
t_started:  db "partita ", 0
t_trig:     db 10, "trigger ", 0
t_paused:   db 10, "pausa ", 0
t_rate:     db 10, "frequenza ", 0
t_chans:    db 10, "canali ", 0
t_fmt:      db 10, "formato ", 0
t_bsz:      db 10, "buffer della scheda ", 0
t_ring:     db 10, "buffer dell'utente ", 0
t_frag:     db 10, "frammento ", 0
t_widx:     db 10, "widx ", 0
t_wfill:    db 10, "in riempimento ", 0
t_wfr:      db 10, "frame accettati ", 0
t_infl:     db 10, "buffer in coda ", 0
t_played:   db 10, "frame suonati ", 0
t_civ:      db 10, "civ ", 0
t_lvi:      db " lvi ", 0
t_sr:       db " sr ", 0
t_picb:     db " picb ", 0
t_nl:       db 10, 0
section .text
global audio_init, dsp_write, dsp_ioctl, dsp_release, dsp_poll, audio_present, dsp_emit
global nabm_port, nam_port, dsp_bufs, dsp_bdl, dsp_vra, dsp_hwreset, set_rate
extern alsa_init, alsa_busy
extern emit_str, emit_dec

pci_read:                       ; edi = bus/dev/fn/registro -> eax
    mov eax, edi
    or eax, 0x80000000
    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    in eax, dx
    ret
pci_write:                      ; edi = bus/dev/fn/registro, esi = valore
    mov eax, edi
    or eax, 0x80000000
    mov dx, 0xCF8
    out dx, eax
    mov eax, esi
    mov dx, 0xCFC
    out dx, eax
    ret

; ----------------------------------------------------------------------------
; audio_init: cerca la scheda AC97 (8086:2415) e la prepara
audio_init:
    push rbx
    xor ebx, ebx
.scan:
    mov edi, ebx
    shl edi, 11
    call pci_read
    cmp eax, 0x24158086
    je .found
    inc ebx
    cmp ebx, 32
    jne .scan
    pop rbx
    ret
.found:
    shl ebx, 11
    lea edi, [ebx + 0x10]       ; BAR0: registri del codec (porte I/O)
    call pci_read
    and eax, 0xFFFC
    mov [nam_port], eax
    lea edi, [ebx + 0x14]       ; BAR1: bus master
    call pci_read
    and eax, 0xFFFC
    mov [nabm_port], eax
    lea edi, [ebx + 0x04]       ; I/O e bus master
    call pci_read
    or eax, 5
    mov esi, eax
    lea edi, [ebx + 0x04]
    call pci_write
    mov edx, [nabm_port]        ; fine del reset a freddo
    add edx, GLOB_CNT
    mov eax, 2
    out dx, eax
    mov ecx, 100000             ; il codec e' pronto? (GLOB_STA bit 8)
.ready:
    mov edx, [nabm_port]
    add edx, GLOB_STA
    in eax, dx
    test eax, 0x100
    jnz .rdy
    dec ecx
    jnz .ready
.rdy:
    mov edx, [nam_port]         ; reset del codec, volumi al massimo
    xor eax, eax
    out dx, ax
    mov edx, [nam_port]
    add edx, NAM_MASTER
    xor eax, eax
    out dx, ax
    mov edx, [nam_port]
    add edx, NAM_PCMOUT
    mov eax, 0x0808
    out dx, ax
    mov edx, [nam_port]         ; frequenza variabile, se c'e'
    add edx, NAM_EXTID
    in ax, dx
    test al, 1
    jz .novra
    mov edx, [nam_port]
    add edx, NAM_EXTCTL
    in ax, dx
    or al, 1
    out dx, ax
    mov byte [dsp_vra], 1
.novra:
    mov byte [audio_present], 1
    mov dword [dsp_bsz], BUFB
    call dsp_hwreset
    mov dword [dsp_rate], 8000  ; i valori iniziali di OSS
    mov dword [dsp_fmt], AFMT_U8
    mov dword [dsp_chans], 1
    mov edi, 8000
    call set_rate
    call alsa_init              ; /dev/snd e /proc/asound (alsa.asm)
    pop rbx
    ret

; dsp_hwreset: ferma il canale, azzera i registri, rimette la lista dei descrittori
dsp_hwreset:
    mov edx, [nabm_port]
    add edx, PO_CR
    xor eax, eax
    out dx, al
    mov al, 2                   ; reset dei registri del canale
    out dx, al
    mov ecx, 100000
.w:
    in al, dx
    test al, 2
    jz .ok
    dec ecx
    jnz .w
.ok:
    xor ecx, ecx                ; la lista: un buffer fisso per descrittore
.b:
    mov rax, rcx
    shl rax, 15                 ; BUFMAX
    add rax, dsp_bufs
    mov rdx, KERNEL_VMA
    sub rax, rdx                ; indirizzo fisico
    mov [dsp_bdl + rcx * 8], eax
    mov dword [dsp_bdl + rcx * 8 + 4], 0
    inc ecx
    cmp ecx, NBUF
    jb .b
    mov rax, dsp_bdl
    mov rcx, KERNEL_VMA
    sub rax, rcx
    mov edx, [nabm_port]
    add edx, PO_BDBAR
    out dx, eax
    mov dword [dsp_widx], 0
    mov dword [dsp_wfill], 0
    mov dword [dsp_started], 0
    mov dword [dsp_trig], 1
    mov dword [dsp_paused], 0
    mov qword [dsp_wframes], 0
    mov qword [dsp_pmax], 0
    ret

; dsp_played -> rax = frame suonati da RESET (mai meno dell'ultima volta: la
; stima da CIV e PICB oscilla di qualche byte al cambio di buffer, e ALSA
; prenderebbe un passo indietro per un giro intero del suo buffer)
dsp_played:
    call dsp_queued
    shr eax, 2                  ; frame ancora da suonare
    mov rcx, [dsp_wframes]
    sub rcx, rax
    jns .p1
    xor ecx, ecx
.p1:
    cmp rcx, [dsp_pmax]
    jae .p2
    mov rcx, [dsp_pmax]
.p2:
    mov [dsp_pmax], rcx
    mov rax, rcx
    ret

; dsp_ufb -> eax = byte per frame dell'utente
dsp_ufb:
    mov eax, 1
    cmp dword [dsp_fmt], AFMT_S16_LE
    jne .u1
    mov eax, 2
.u1:
    cmp dword [dsp_chans], 2
    jne .u2
    add eax, eax
.u2:
    ret

; dsp_emit: /proc/dsp, rdi = dove scrivere (avanza)
dsp_emit:
    cmp byte [audio_present], 0
    jne .on
    mov rsi, t_nodsp
    jmp emit_str
.on:
    push rbx
    lea rbx, [dsp_lines]
.l:
    mov rsi, [rbx]
    test rsi, rsi
    jz .regs
    call emit_str
    mov rax, [rbx + 8]
    mov rax, [rax]
    mov ecx, [rbx + 16]
    test ecx, ecx               ; 4 = dword
    jz .q
    mov eax, eax
.q:
    call emit_dec
    add rbx, 24
    jmp .l
.regs:
    call inflight
    push rax
    mov rsi, t_infl
    call emit_str
    pop rax
    call emit_dec
    call dsp_played
    push rax
    mov rsi, t_played
    call emit_str
    pop rax
    call emit_dec
    mov rsi, t_civ
    call emit_str
    mov edx, [nabm_port]
    add edx, PO_CIV
    in al, dx
    movzx eax, al
    call emit_dec
    mov rsi, t_lvi
    call emit_str
    mov edx, [nabm_port]
    add edx, PO_LVI
    in al, dx
    movzx eax, al
    call emit_dec
    mov rsi, t_sr
    call emit_str
    mov edx, [nabm_port]
    add edx, PO_SR
    in ax, dx
    movzx eax, ax
    call emit_dec
    mov rsi, t_picb
    call emit_str
    mov edx, [nabm_port]
    add edx, PO_PICB
    in ax, dx
    movzx eax, ax
    call emit_dec
    mov rsi, t_nl
    call emit_str
    pop rbx
    ret

; dsp_queued -> eax = byte (16 bit stereo) accettati e non ancora suonati
dsp_queued:
    xor r8d, r8d
    xor ecx, ecx                ; da dove contare i buffer in coda
    cmp dword [dsp_started], 0
    je .sum                     ; non ancora partita: tutti quelli in coda
    cmp dword [dsp_paused], 0
    jne .civ
    mov edx, [nabm_port]
    add edx, PO_SR
    in ax, dx
    test al, 1                  ; ferma alla fine della lista: suonato tutto
    jnz .fill
.civ:
    mov edx, [nabm_port]
    add edx, PO_CIV
    in al, dx
    movzx ecx, al
    cmp ecx, [dsp_widx]
    je .fill
    mov edx, [nabm_port]        ; cio' che resta del buffer in riproduzione
    add edx, PO_PICB
    in ax, dx
    movzx eax, ax
    lea r8d, [rax * 2]
    inc ecx
    and ecx, NBUF - 1
.sum:
    cmp ecx, [dsp_widx]
    je .fill
    movzx eax, word [dsp_bdl + rcx * 8 + 4]
    lea r8d, [r8 + rax * 2]
    inc ecx
    and ecx, NBUF - 1
    jmp .sum
.fill:
    mov eax, r8d
    add eax, [dsp_wfill]
    ret

; dsp_poll -> eax = POLLOUT se c'e' posto per un buffer in piu'
dsp_poll:
    cmp byte [audio_present], 0
    je .yes
    cmp dword [alsa_busy], 0
    jne .yes
    call inflight
    cmp eax, NBUF - 2
    ja .no
    cmp dword [dsp_frag], 0     ; con SETFRAGMENT (ALSA): solo se nel buffer
    je .yes                     ; dell'utente c'e' posto per un frammento, come
    call dsp_played             ; OSS su Linux. Altrimenti ALSA non dorme mai e
    mov rcx, [dsp_wframes]      ; legge la posizione in un giro stretto: le
    sub rcx, rax                ; porte I/O della scheda tolgono il tempo a QEMU
    call dsp_ufb                ; che dovrebbe suonarla
    imul rcx, rax               ; byte in sospeso
    mov eax, [dsp_ring]
    sub rax, rcx
    jl .no
    cmp eax, [dsp_frag]
    jb .no
.yes:
    mov eax, POLLOUT
    ret
.no:
    xor eax, eax
    ret

; dsp_go: la scheda parte (o riprende dopo una pausa), se ha qualcosa in coda
dsp_go:
    cmp dword [dsp_started], 0
    je .first
    cmp dword [dsp_paused], 0   ; gia' in corsa: CR non si tocca (in QEMU ogni
    je .r                       ; CR=1 salta al descrittore dopo: buffer persi)
    mov dword [dsp_paused], 0
    jmp .run
.first:
    cmp dword [dsp_widx], 0
    je .r                       ; niente in coda: partira' submit
.run:
    mov edx, [nabm_port]
    add edx, PO_CR
    mov al, 1
    out dx, al
    mov dword [dsp_started], 1
.r:
    ret

; set_rate: edi = Hz -> eax = Hz davvero impostati
set_rate:
    cmp edi, 8000
    jae .a
    mov edi, 8000
.a:
    cmp edi, 48000
    jbe .b
    mov edi, 48000
.b:
    cmp byte [dsp_vra], 0
    jne .vra
    mov eax, 48000              ; senza VRA la scheda va solo a 48 kHz
    mov [dsp_rate], eax
    ret
.vra:
    mov edx, [nam_port]
    add edx, NAM_DACRATE
    mov eax, edi
    out dx, ax
    in ax, dx
    movzx eax, ax
    mov [dsp_rate], eax
    ret

; inflight -> eax = buffer in coda non ancora suonati
inflight:
    cmp dword [dsp_started], 0
    je .zero
    cmp dword [dsp_paused], 0   ; in pausa: la coda e' ancora tutta li'
    jne .civ
    mov edx, [nabm_port]
    add edx, PO_SR
    in ax, dx
    test al, 1                  ; fermo: ha suonato tutto
    jnz .zero
.civ:
    mov edx, [nabm_port]
    add edx, PO_CIV
    in al, dx
    movzx ecx, al
    mov eax, [dsp_widx]
    sub eax, ecx
    and eax, NBUF - 1
    ret
.zero:
    xor eax, eax
    ret

; wait_room: aspetta che ci sia posto per un buffer in piu' -> eax = 0, o -EINTR
wait_room:
.l:
    cli
    call inflight
    cmp eax, NBUF - 2
    jbe .ok
    call signal_pending
    test rax, rax
    jnz .intr
    mov rdi, timer_chan
    call sleep_on
    jmp .l
.ok:
    sti
    xor eax, eax
    ret
.intr:
    sti
    mov rax, -EINTR
    ret

; submit: il buffer in riempimento va in coda alla scheda
submit:
    mov eax, [dsp_widx]
    mov ecx, [dsp_wfill]
    shr ecx, 1                  ; numero di campioni a 16 bit
    mov [dsp_bdl + rax * 8 + 4], cx
    mov word [dsp_bdl + rax * 8 + 6], 0
    cmp dword [dsp_started], 0
    je .lvi
    cmp dword [dsp_paused], 0
    jne .lvi
    mov edx, [nabm_port]        ; gia' partita, ma ferma a fine lista: QEMU ha
    add edx, PO_SR              ; spento l'uscita e un LVI nuovo non la riaccende.
    in ax, dx                   ; Prima CR=1 (CIV va al descrittore dopo, cioe'
    test al, 1                  ; questo, gia' scritto), poi LVI; al contrario
    jz .lvi                     ; LVI sposterebbe CIV e CR=1 salterebbe un buffer
    mov edx, [nabm_port]
    add edx, PO_CR
    mov al, 1
    out dx, al
.lvi:
    mov eax, [dsp_widx]
    mov edx, [nabm_port]
    add edx, PO_LVI
    out dx, al
    cmp dword [dsp_started], 0
    jne .run
    cmp dword [dsp_trig], 0     ; SETTRIGGER a 0: in coda, ma non parte
    je .run
    mov edx, [nabm_port]        ; la prima volta: si parte (dopo RESET CIV = PIV = 0)
    add edx, PO_CR
    mov al, 1
    out dx, al
    mov dword [dsp_started], 1
.run:
    mov eax, [dsp_widx]
    inc eax
    and eax, NBUF - 1
    mov [dsp_widx], eax
    mov dword [dsp_wfill], 0
    ret

; flush: il buffer mezzo pieno va suonato -> eax = 0 o -EINTR
flush:
    cmp dword [dsp_wfill], 0
    je .r
    call wait_room
    test eax, eax
    jnz .r
    call submit
    xor eax, eax
.r:
    ret

; ----------------------------------------------------------------------------
; dsp_write: rdi = file, rsi = buffer utente, rdx = byte -> rax = byte presi
dsp_write:
    cmp byte [audio_present], 0
    jne .go
    mov rax, -ENODEV
    ret
.go:
    cmp dword [alsa_busy], 0    ; la scheda e' di ALSA
    je .free
    mov rax, -EBUSY
    ret
.free:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    push qword [rdi + F_FLAGS]  ; [rsp]: O_NONBLOCK?
    mov r12, rsi                ; dove si legge
    mov r13, rdx                ; quanto resta
    xor r14d, r14d              ; quanto si e' preso
    mov ebp, 1                  ; byte per campione dell'utente
    cmp dword [dsp_fmt], AFMT_S16_LE
    jne .f
    mov ebp, 2
.f:
    mov r15d, ebp               ; byte per frame dell'utente
    cmp dword [dsp_chans], 2
    jne .chunk
    shl r15d, 1
.chunk:
    cmp r13, r15
    jb .done                    ; meno di un frame: resta all'utente
    mov rax, r13
    cmp rax, 2048
    jbe .c1
    mov eax, 2048
.c1:
    xor edx, edx                ; un numero intero di frame
    div r15
    mul r15
    mov rbx, rax
    lea rdi, [dsp_tmp]
    mov rsi, r12
    mov rdx, rbx
    call copy_from_user
    test rax, rax
    jnz .fault
    xor ecx, ecx                ; posizione in dsp_tmp
.frame:
    cmp rcx, rbx
    jae .next
    mov eax, [dsp_bsz]
    cmp [dsp_wfill], eax
    jb .room
    test dword [rsp], O_NONBLOCK
    jz .block
    push rcx
    call inflight
    pop rcx
    cmp eax, NBUF - 2
    ja .full                    ; non bloccante e niente posto
.block:
    push rcx
    call wait_room
    test eax, eax
    jnz .intr
    call submit
    pop rcx
.room:
    cmp ebp, 2                  ; il campione di sinistra, in 16 bit con segno
    je .l16
    movzx eax, byte [dsp_tmp + rcx]
    sub eax, 128
    shl eax, 8
    jmp .lr
.l16:
    movsx eax, word [dsp_tmp + rcx]
.lr:
    mov r8d, eax                ; destra = sinistra, se mono
    cmp dword [dsp_chans], 2
    jne .put
    lea rdx, [rcx + rbp]
    cmp ebp, 2
    je .r16
    movzx r8d, byte [dsp_tmp + rdx]
    sub r8d, 128
    shl r8d, 8
    jmp .put
.r16:
    movsx r8d, word [dsp_tmp + rdx]
.put:
    mov edx, [dsp_widx]
    shl edx, 15                 ; BUFMAX
    add edx, [dsp_wfill]
    mov [dsp_bufs + rdx], ax
    mov [dsp_bufs + rdx + 2], r8w
    add dword [dsp_wfill], 4
    inc qword [dsp_wframes]
    add rcx, r15
    jmp .frame
.next:
    add r12, rbx
    sub r13, rbx
    add r14, rbx
    jmp .chunk
.done:
    cmp dword [dsp_started], 0  ; la scheda e' ferma e c'e' qualcosa: si parte subito
    je .start
    call inflight               ; le resta solo il buffer che sta suonando: il
    cmp eax, 1                  ; pezzo in riempimento parte adesso, mezzo pieno,
    ja .ret                     ; invece di aspettare che si fermi (buchi nel suono)
.start:
    call flush
.ret:
    mov rax, r14
.out:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.intr:
    pop rcx
    mov rax, r14                ; interrotto: quanto preso finora, o -EINTR
    test rax, rax
    jnz .out
    mov rax, -EINTR
    jmp .out
.fault:
    mov rax, r14
    test rax, rax
    jnz .out
    mov rax, -EFAULT
    jmp .out
.full:                          ; preso fin qui (frame interi), o EAGAIN
    lea rax, [r14 + rcx]
    test rax, rax
    jnz .out
    mov rax, -EAGAIN
    jmp .out

; dsp_release: rdi = file che si chiude: cio' che resta va suonato
dsp_release:
    cmp byte [audio_present], 0
    je .r
    cmp dword [alsa_busy], 0
    jne .r
    call flush
.r:
    ret

; ----------------------------------------------------------------------------
; dsp_ioctl: rdi = file, esi = richiesta, rdx = argomento (utente)
dsp_ioctl:
    push rbx
    push r12
    sub rsp, 24
    mov ebx, esi
    mov r12, rdx
    cmp byte [audio_present], 0
    jne .go
    mov rax, -ENODEV
    jmp .out
.go:
    cmp dword [alsa_busy], 0
    je .free
    mov rax, -EBUSY
    jmp .out
.free:
    cmp ebx, 0x5000             ; SNDCTL_DSP_RESET
    je .reset
    cmp ebx, 0x5001             ; SNDCTL_DSP_SYNC
    je .sync
    cmp ebx, 0x5002             ; SNDCTL_DSP_POST
    je .post
    cmp ebx, 0xC0045002         ; SNDCTL_DSP_SPEED
    je .speed
    cmp ebx, 0xC0045003         ; SNDCTL_DSP_STEREO
    je .stereo
    cmp ebx, 0xC0045004         ; SNDCTL_DSP_GETBLKSIZE
    je .blksize
    cmp ebx, 0xC0045005         ; SNDCTL_DSP_SETFMT
    je .setfmt
    cmp ebx, 0xC0045006         ; SNDCTL_DSP_CHANNELS
    je .channels
    cmp ebx, 0xC004500A         ; SNDCTL_DSP_SETFRAGMENT
    je .setfrag
    cmp ebx, 0x40045010         ; SNDCTL_DSP_SETTRIGGER
    je .settrig
    cmp ebx, 0x80045010         ; SNDCTL_DSP_GETTRIGGER
    je .gettrig
    cmp ebx, 0x800C5012         ; SNDCTL_DSP_GETOPTR
    je .getoptr
    cmp ebx, 0x8004500B         ; SNDCTL_DSP_GETFMTS
    je .getfmts
    cmp ebx, 0x8010500C         ; SNDCTL_DSP_GETOSPACE
    je .ospace
    cmp ebx, 0x8004500F         ; SNDCTL_DSP_GETCAPS
    je .caps
    cmp ebx, 0x80045017         ; SNDCTL_DSP_GETODELAY
    je .odelay
    mov rax, -ENOTTY
    jmp .out
.reset:
    call dsp_hwreset
    jmp .zero
.post:
    call flush
    jmp .out
.sync:
    call flush
    test eax, eax
    jnz .out
.sw:
    cli
    call inflight
    test eax, eax
    jz .synced
    call signal_pending
    test rax, rax
    jnz .sintr
    mov rdi, timer_chan
    call sleep_on
    jmp .sw
.synced:
    sti
    jmp .zero
.sintr:
    sti
    mov rax, -EINTR
    jmp .out
.speed:
    call .getint
    jnz .fault
    mov edi, [rsp]
    call set_rate
    mov [rsp], eax
    jmp .putint
.stereo:
    call .getint
    jnz .fault
    mov eax, 1
    cmp dword [rsp], 0
    je .st
    mov eax, 2
.st:
    mov [dsp_chans], eax
    dec eax
    mov [rsp], eax
    jmp .putint
.channels:
    call .getint
    jnz .fault
    mov eax, 1
    cmp dword [rsp], 2
    jb .ch
    mov eax, 2
.ch:
    mov [dsp_chans], eax
    mov [rsp], eax
    jmp .putint
.setfmt:
    call .getint
    jnz .fault
    mov eax, [rsp]
    test eax, eax               ; AFMT_QUERY
    jz .fq
    cmp eax, AFMT_U8
    je .fs
    mov eax, AFMT_S16_LE
.fs:
    mov [dsp_fmt], eax
.fq:
    mov eax, [dsp_fmt]
    mov [rsp], eax
    jmp .putint
.blksize:
    mov eax, [dsp_bsz]
    mov [rsp], eax
    jmp .putint
.getfmts:
    mov dword [rsp], AFMT_U8 | AFMT_S16_LE
    jmp .putint
.caps:
    mov dword [rsp], DSP_CAP_TRIGGER
    jmp .putint
.setfrag:                       ; 0xMMMMSSSS: MMMM frammenti da 2^SSSS byte
    call .getint
    jnz .fault
    mov ecx, [rsp]
    and ecx, 31
    mov eax, 1
    shl eax, cl
    mov [dsp_frag], eax
    movzx ecx, word [rsp + 2]
    imul eax, ecx
    mov [dsp_ring], eax         ; 0 se non ha senso: si usa il nostro
    mov ecx, BUFMIN             ; buffer della scheda: 1/16 di quello dell'utente
.bs:                            ; (da 1 a 32 KB), cosi' la coda (31 buffer) lo
    cmp ecx, BUFMAX             ; contiene sempre: ALSA scrive finche' crede
    jae .bsok                   ; che ci sia posto
    mov edx, ecx
    shl edx, 4
    cmp edx, eax
    jae .bsok
    shl ecx, 1
    jmp .bs
.bsok:
    cmp ecx, [dsp_bsz]
    je .zero
    mov [dsp_bsz], ecx          ; cambia la misura: si ricomincia
    call dsp_hwreset
    jmp .zero
.settrig:
    call .getint
    jnz .fault
    test dword [rsp], PCM_ENABLE_OUTPUT
    jz .trigoff
    mov dword [dsp_trig], 1
    call flush                  ; il buffer mezzo pieno va in coda
    call dsp_go
    jmp .zero
.trigoff:                       ; pausa: la coda resta
    mov dword [dsp_trig], 0
    cmp dword [dsp_started], 0
    je .zero
    mov dword [dsp_paused], 1
    mov edx, [nabm_port]
    add edx, PO_CR
    xor eax, eax
    out dx, al
    jmp .zero
.gettrig:
    mov eax, [dsp_trig]
    add eax, eax                ; PCM_ENABLE_OUTPUT
    mov [rsp], eax
    jmp .putint
.getoptr:                       ; count_info: byte suonati, frammenti, posizione
    call dsp_played
    mov rcx, rax
    call dsp_ufb
    imul rax, rcx               ; byte suonati
    mov [rsp], eax
    mov dword [rsp + 4], 0
    mov ecx, [dsp_ring]
    test ecx, ecx
    jnz .op4
    mov ecx, [dsp_bsz]
    shl ecx, 5                  ; NBUF
.op4:
    xor edx, edx
    div rcx
    mov [rsp + 8], edx
    mov rdi, r12
    mov rsi, rsp
    mov edx, 12
    call copy_to_user
    test rax, rax
    jnz .fault
    jmp .zero
.ospace:                        ; audio_buf_info: frammenti liberi, totali, dimensione, byte
    call inflight
    mov ecx, NBUF - 1
    sub ecx, eax
    jns .os1
    xor ecx, ecx
.os1:
    mov [rsp], ecx
    mov dword [rsp + 4], NBUF - 1
    mov eax, [dsp_bsz]
    mov [rsp + 8], eax
    imul ecx, eax
    mov [rsp + 12], ecx
    mov rdi, r12
    mov rsi, rsp
    mov edx, 16
    call copy_to_user
    test rax, rax
    jnz .fault
    jmp .zero
.odelay:                        ; byte non ancora suonati
    call inflight
    imul eax, [dsp_bsz]
    add eax, [dsp_wfill]
    mov [rsp], eax
    jmp .putint
.putint:
    mov rdi, r12
    mov rsi, rsp
    mov edx, 4
    call copy_to_user
    test rax, rax
    jnz .fault
.zero:
    xor eax, eax
.out:
    add rsp, 24
    pop r12
    pop rbx
    ret
.fault:
    mov rax, -EFAULT
    jmp .out
.getint:                        ; [rsp+8 nel chiamante] = int dell'utente; ZF = 1 se letto
    lea rdi, [rsp + 8]
    mov rsi, r12
    mov edx, 4
    call copy_from_user
    test rax, rax
    ret
