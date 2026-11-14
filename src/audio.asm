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
BUFB        equ 4096            ; byte per buffer: 1024 campioni stereo a 16 bit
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

section .bss
alignb 4096
dsp_bufs:   resb NBUF * BUFB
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
audio_present: resb 1
dsp_vra:    resb 1

section .text
global audio_init, dsp_write, dsp_ioctl, dsp_release, audio_present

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
    call dsp_hwreset
    mov dword [dsp_rate], 8000  ; i valori iniziali di OSS
    mov dword [dsp_fmt], AFMT_U8
    mov dword [dsp_chans], 1
    mov edi, 8000
    call set_rate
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
    shl rax, 12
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
    mov edx, [nabm_port]
    add edx, PO_SR
    in ax, dx
    test al, 1                  ; fermo: ha suonato tutto
    jnz .zero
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
    mov edx, [nabm_port]
    add edx, PO_LVI
    out dx, al
    cmp dword [dsp_started], 0
    jne .run
    mov edx, [nabm_port]        ; la prima volta: si parte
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
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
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
    cmp dword [dsp_wfill], BUFB
    jb .room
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
    shl edx, 12
    add edx, [dsp_wfill]
    mov [dsp_bufs + rdx], ax
    mov [dsp_bufs + rdx + 2], r8w
    add dword [dsp_wfill], 4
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
    call inflight
    test eax, eax
    jnz .ret
.start:
    call flush
.ret:
    mov rax, r14
.out:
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

; dsp_release: rdi = file che si chiude: cio' che resta va suonato
dsp_release:
    cmp byte [audio_present], 0
    je .r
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
    cmp ebx, 0xC004500A         ; SNDCTL_DSP_SETFRAGMENT: si accetta
    je .zero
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
    mov dword [rsp], BUFB
    jmp .putint
.getfmts:
    mov dword [rsp], AFMT_U8 | AFMT_S16_LE
    jmp .putint
.caps:
    mov dword [rsp], 0
    jmp .putint
.ospace:                        ; audio_buf_info: frammenti liberi, totali, dimensione, byte
    call inflight
    mov ecx, NBUF - 1
    sub ecx, eax
    jns .os1
    xor ecx, ecx
.os1:
    mov [rsp], ecx
    mov dword [rsp + 4], NBUF - 1
    mov dword [rsp + 8], BUFB
    shl ecx, 12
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
    shl eax, 12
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
