; =============================================================================
;  Girino - flac.asm: FLAC (Free Lossless Audio Codec), contenitore nativo e decodificatore
;
;  flac_scan(rdi = file, rsi = byte, rdx = tabella o 0) -> eax = fotogrammi (0 = non e' FLAC)
;      Tabella: 16 byte per fotogramma: puntatore, byte (dword), primo campione (dword).
;      Dopo: flac_rate, flac_ch, flac_bps, flac_total (campioni per canale, 0 = ignoto),
;      flac_vc / flac_vclen (blocco VORBIS_COMMENT), flac_pic / flac_piclen (blocco PICTURE).
;      I fotogrammi si trovano dal codice di sincronia, con il CRC-8 dell'intestazione e il CRC-16
;      del fotogramma controllati (un falso inizio dentro i dati non passa).
;  flac_frame(rdi = fotogramma, esi = byte, rdx = uscita) -> eax = campioni per canale (0 = guasto),
;      ecx = canali scritti. Uscita s16 intrecciata, al piu' 2 canali (di piu': i primi due);
;      con flac_raw = 1 invece int32 al valore vero, tutti i canali (le prove bit per bit).
;
;  Tutto il formato: blocchi fissi e variabili, 8-32 bit, 1-8 canali, sotto-fotogrammi costanti,
;  verbatim, fissi (ordine 0-4) e LPC (fino a 32), residui Rice a 4 e 5 bit con le partizioni e i
;  codici di fuga, bit sprecati, stereo sinistro/lato, destro/lato e medio/lato.
; =============================================================================
bits 64
default rel
%include "g.inc"

global flac_scan, flac_frame, flac_rate, flac_ch, flac_bps, flac_total, flac_raw
global flac_vc, flac_vclen, flac_pic, flac_piclen

BS_MAX      equ 65536
CH_MAX      equ 8

section .bss
alignb 8
flac_total: resq 1
flac_vc:    resq 1
flac_pic:   resq 1
flac_rate:  resd 1
flac_ch:    resd 1
flac_bps:   resd 1
flac_vclen: resd 1
flac_piclen: resd 1
flac_raw:   resd 1
fl_minbs:   resd 1              ; blocco minimo di STREAMINFO (blocchi fissi: numero di fotogramma * questo)
fl_maxbs:   resd 1
alignb 8
br_p:       resq 1              ; lettore di bit: prossimo byte, fine, riserva (allineata in alto), bit validi
br_end:     resq 1
br_buf:     resq 1
br_cnt:     resd 1
br_err:     resd 1              ; 1 = dati guasti
br_over:    resd 1              ; bit finti (zeri) messi nella riserva oltre la fine
; intestazione del fotogramma
fh_bs:      resd 1
fh_rate:    resd 1
fh_chan:    resd 1              ; assegnazione dei canali (0-10)
fh_nch:     resd 1
fh_bps:     resd 1
fh_num:     resq 1              ; numero del fotogramma o del campione
fh_var:     resd 1              ; 1 = blocchi variabili (fh_num e' un campione)
crc_ok:     resd 1
crc8t:      resb 256
crc16t:     resw 256
alignb 16
fl_qlp:     resd 32
fl_smp:     resd CH_MAX * BS_MAX ; campioni decodificati, un canale dopo l'altro

section .text

; ---------------------------------------------------------------- tabelle CRC
crc_init:
    cmp dword [crc_ok], 0
    jne .r
    mov dword [crc_ok], 1
    xor ecx, ecx
.c8:
    mov eax, ecx
    mov edx, 8
.b8:
    shl al, 1
    jnc .n8
    xor al, 0x07
.n8:
    dec edx
    jnz .b8
    lea rdx, [crc8t]
    mov [rdx + rcx], al
    inc ecx
    cmp ecx, 256
    jb .c8
    xor ecx, ecx
.c16:
    mov eax, ecx
    shl eax, 8
    mov edx, 8
.b16:
    shl ax, 1
    jnc .n16
    xor ax, 0x8005
.n16:
    dec edx
    jnz .b16
    lea rdx, [crc16t]
    mov [rdx + rcx * 2], ax
    inc ecx
    cmp ecx, 256
    jb .c16
.r:
    ret

; crc8: rdi = dati, rcx = byte -> eax
crc8:
    xor eax, eax
    lea r8, [crc8t]
.l:
    test rcx, rcx
    jz .r
    xor al, [rdi]
    movzx eax, byte [r8 + rax]
    inc rdi
    dec rcx
    jmp .l
.r:
    ret

; crc16: rdi = dati, rcx = byte -> eax
crc16:
    xor eax, eax
    lea r8, [crc16t]
.l:
    test rcx, rcx
    jz .r
    mov edx, eax
    shr edx, 8
    xor dl, [rdi]
    movzx edx, dl
    shl eax, 8
    xor ax, [r8 + rdx * 2]
    movzx eax, ax
    inc rdi
    dec rcx
    jmp .l
.r:
    ret

; ---------------------------------------------------------------- lettore di bit
br_init:                        ; rdi = inizio, rsi = fine
    mov [br_p], rdi
    mov [br_end], rsi
    mov qword [br_buf], 0
    mov dword [br_cnt], 0
    mov dword [br_err], 0
    mov dword [br_over], 0
    ret

br_fill:                        ; riempie la riserva fino a piu' di 56 bit (oltre la fine: zeri, contati in br_over)
    push rcx
    push rdx
    push rsi
    mov rsi, [br_p]
    mov rdx, [br_buf]
    mov ecx, [br_cnt]
.l:
    cmp ecx, 56
    ja .d
    movzx eax, byte [rsi]
    cmp rsi, [br_end]
    jb .ok
    xor eax, eax
    add dword [br_over], 8
    jmp .sh
.ok:
    inc rsi
.sh:
    push rcx
    neg ecx
    add ecx, 56
    shl rax, cl
    pop rcx
    or rdx, rax
    add ecx, 8
    jmp .l
.d:
    mov [br_p], rsi
    mov [br_buf], rdx
    mov [br_cnt], ecx
    pop rsi
    pop rdx
    pop rcx
    ret

; br_chk: -> CF se si sono letti bit oltre la fine dei dati (o il flusso e' guasto)
br_chk:
    cmp dword [br_err], 0
    jne .bad
    push rax
    mov eax, [br_cnt]
    cmp eax, [br_over]          ; CF se cnt < over: consumati bit finti
    pop rax
    ret
.bad:
    stc
    ret

; getbits: ecx = n (0..32) -> eax senza segno
getbits:
    test ecx, ecx
    jz .z
    cmp [br_cnt], ecx
    jae .h
    call br_fill
.h:
    mov rax, [br_buf]
    shl qword [br_buf], cl
    sub [br_cnt], ecx
    neg ecx
    add ecx, 64
    shr rax, cl
    ret
.z:
    xor eax, eax
    ret

; getsbits: ecx = n (1..32) -> eax con segno (estesa a 64 bit in rax)
getsbits:
    test ecx, ecx
    jz getbits.z
    cmp [br_cnt], ecx
    jae .h
    call br_fill
.h:
    mov rax, [br_buf]
    shl qword [br_buf], cl
    sub [br_cnt], ecx
    neg ecx
    add ecx, 64
    sar rax, cl
    ret

; unary: -> eax = zeri prima del primo 1 (consumato anche l'1)
unary:
    push rcx
    xor ecx, ecx
.l:
    mov rax, [br_buf]
    test rax, rax
    jnz .one
    add ecx, [br_cnt]
    mov dword [br_cnt], 0
    cmp dword [br_over], 64
    jae .bad
    call br_fill
    cmp ecx, 1 << 20
    ja .bad
    jmp .l
.one:
    bsr rax, rax
    neg eax
    add eax, 63                 ; zeri in testa
    add ecx, eax
    inc eax
    push rcx
    mov ecx, eax
    shl qword [br_buf], cl
    sub [br_cnt], ecx
    pop rcx
    mov eax, ecx
    pop rcx
    ret
.bad:
    mov dword [br_err], 1
    xor eax, eax
    pop rcx
    ret

; ---------------------------------------------------------------- intestazione del fotogramma
; frame_hdr: rdi = fotogramma, rsi = fine -> CF se non e' un'intestazione valida (CRC-8 compreso);
;   fh_* riempiti, br_* posizionato dopo l'intestazione
frame_hdr:
    push rbx
    push r12
    mov r12, rdi
    lea rax, [rdi + 6]
    cmp rax, rsi
    ja .bad
    cmp byte [rdi], 0xFF
    jne .bad
    mov al, [rdi + 1]
    and al, 0xFE
    cmp al, 0xF8
    jne .bad
    call br_init
    mov ecx, 15
    call getbits                ; sincronia e riservato
    mov ecx, 1
    call getbits
    mov [fh_var], eax
    mov ecx, 4
    call getbits
    mov ebx, eax                ; codice del blocco
    mov ecx, 4
    call getbits
    push rax                    ; codice della frequenza
    mov ecx, 4
    call getbits
    cmp eax, 10
    ja .bad1
    mov [fh_chan], eax
    lea ecx, [rax + 1]
    cmp eax, 8
    jb .ch
    mov ecx, 2
.ch:
    mov [fh_nch], ecx
    mov ecx, 3
    call getbits
    lea rdx, [bps_tab]
    movzx eax, byte [rdx + rax]
    cmp eax, 255
    je .bad1
    test eax, eax
    jnz .bp
    mov eax, [flac_bps]
.bp:
    mov [fh_bps], eax
    mov ecx, 1
    call getbits
    ; numero (UTF-8 esteso: fino a 7 byte, 36 bit)
    mov ecx, 8
    call getbits
    mov edx, eax
    xor r8d, r8d                ; byte che seguono
    test al, 0x80
    jz .u1
    mov ecx, 0x40
    mov r9d, 0x3F
.uc:
    test eax, ecx
    jz .ud
    inc r8d
    shr ecx, 1
    shr r9d, 1
    cmp r8d, 6
    ja .bad1
    jmp .uc
.ud:
    test r8d, r8d
    jz .bad1
    and edx, r9d
    movsxd rdx, edx
.un:
    test r8d, r8d
    jz .u1
    push rdx
    mov ecx, 8
    call getbits
    pop rdx
    mov ecx, eax
    and ecx, 0xC0
    cmp ecx, 0x80
    jne .bad1
    shl rdx, 6
    and eax, 0x3F
    or rdx, rax
    dec r8d
    jmp .un
.u1:
    mov [fh_num], rdx
    ; dimensione del blocco
    cmp ebx, 6
    je .b8
    cmp ebx, 7
    je .b16
    lea rdx, [bs_tab]
    mov eax, [rdx + rbx * 4]
    test eax, eax
    jz .bad1
    jmp .bs
.b8:
    mov ecx, 8
    call getbits
    inc eax
    jmp .bs
.b16:
    mov ecx, 16
    call getbits
    inc eax
.bs:
    mov [fh_bs], eax
    pop rbx                     ; frequenza
    cmp ebx, 12
    je .r8
    cmp ebx, 13
    je .r16
    cmp ebx, 14
    je .r10
    cmp ebx, 15
    je .bad
    lea rdx, [sr_tab]
    mov eax, [rdx + rbx * 4]
    test eax, eax
    jnz .rs
    mov eax, [flac_rate]
    jmp .rs
.r8:
    mov ecx, 8
    call getbits
    imul eax, 1000
    jmp .rs
.r16:
    mov ecx, 16
    call getbits
    jmp .rs
.r10:
    mov ecx, 16
    call getbits
    imul eax, 10
.rs:
    mov [fh_rate], eax
    ; CRC-8: l'intestazione finisce qui (siamo allineati al byte)
    mov eax, [br_cnt]
    shr eax, 3
    mov rcx, [br_p]
    sub rcx, rax
    mov rbx, rcx                ; posizione del CRC
    cmp rbx, [br_end]
    jae .bad
    sub rcx, r12
    mov rdi, r12
    call crc8
    cmp al, [rbx]
    jne .bad
    mov ecx, 8
    call getbits
    cmp dword [fh_bps], 0
    je .bad
    clc
    jmp .out
.bad1:
    pop rax
.bad:
    stc
.out:
    pop r12
    pop rbx
    ret

section .rodata
bps_tab:    db 0, 8, 12, 255, 16, 20, 24, 32
alignb 4
bs_tab:     dd 0, 192, 576, 1152, 2304, 4608, 0, 0, 256, 512, 1024, 2048, 4096, 8192, 16384, 32768
sr_tab:     dd 0, 88200, 176400, 192000, 8000, 16000, 22050, 24000, 32000, 44100, 48000, 96000
section .text

; ---------------------------------------------------------------- contenitore
flac_scan:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov r12, rdi
    lea r13, [rdi + rsi]
    mov r14, rdx
    call crc_init
    xor eax, eax
    mov [flac_total], rax
    mov [flac_vc], rax
    mov [flac_pic], rax
    mov [flac_vclen], eax
    mov [flac_piclen], eax
    mov [flac_rate], eax
    xor r15d, r15d              ; fotogrammi
    ; un tag ID3v2 davanti si salta
    lea rax, [r12 + 10]
    cmp rax, r13
    ja .no
    mov eax, [r12]
    and eax, 0xFFFFFF
    cmp eax, 'ID3'
    jne .sig
    xor eax, eax
    mov ecx, 6
.id:
    shl eax, 7
    movzx edx, byte [r12 + rcx]
    and edx, 0x7F
    or eax, edx
    inc ecx
    cmp ecx, 10
    jb .id
    lea r12, [r12 + rax + 10]
.sig:
    lea rax, [r12 + 8]
    cmp rax, r13
    ja .no
    cmp dword [r12], 'fLaC'
    jne .no
    add r12, 4
.blk:                           ; blocchi di metadati
    lea rax, [r12 + 4]
    cmp rax, r13
    ja .no
    movzx ebx, byte [r12]
    movzx ecx, byte [r12 + 1]
    shl ecx, 16
    movzx edx, byte [r12 + 2]
    shl edx, 8
    or ecx, edx
    movzx edx, byte [r12 + 3]
    or ecx, edx                 ; lunghezza
    lea rbp, [r12 + 4]          ; corpo
    lea rax, [rbp + rcx]
    cmp rax, r13
    ja .no
    mov eax, ebx
    and eax, 0x7F
    test eax, eax
    jz .si
    cmp eax, 4
    je .vc
    cmp eax, 6
    je .pic
    jmp .bn
.si:                            ; STREAMINFO
    cmp ecx, 34
    jb .no
    movzx eax, word [rbp]
    xchg al, ah
    mov [fl_minbs], eax
    movzx eax, word [rbp + 2]
    xchg al, ah
    mov [fl_maxbs], eax
    mov rax, [rbp + 10]         ; 20 frequenza, 3 canali-1, 5 bps-1, 36 campioni (big endian)
    bswap rax
    mov rdx, rax
    shr rdx, 44
    mov [flac_rate], edx
    mov rdx, rax
    shr rdx, 41
    and edx, 7
    inc edx
    mov [flac_ch], edx
    mov rdx, rax
    shr rdx, 36
    and edx, 31
    inc edx
    mov [flac_bps], edx
    mov rdx, 0xFFFFFFFFF
    and rax, rdx
    mov [flac_total], rax
    jmp .bn
.vc:
    mov [flac_vc], rbp
    mov [flac_vclen], ecx
    jmp .bn
.pic:
    cmp qword [flac_pic], 0     ; la prima (di solito la copertina)
    jne .bn
    mov [flac_pic], rbp
    mov [flac_piclen], ecx
.bn:
    lea r12, [rbp + rcx]
    test bl, 0x80               ; ultimo blocco
    jz .blk
    cmp dword [flac_rate], 0
    je .no
    ; fotogrammi
.fr:
    mov rdi, r12
    mov rsi, r13
    call frame_hdr
    jc .resync
    ; posizione del fotogramma: campione
    mov rax, [fh_num]
    cmp dword [fh_var], 0
    jne .smp
    mov ecx, [fl_minbs]
    test ecx, ecx
    jnz .mb
    mov ecx, [fh_bs]
.mb:
    imul rax, rcx
.smp:
    mov [rsp], eax
    ; fine: il prossimo inizio valido dopo l'intestazione, con il CRC-16 di questo fotogramma giusto
    lea rbx, [r12 + 8]
.nx:
    lea rax, [rbx + 2]
    cmp rax, r13
    jae .last
    cmp byte [rbx], 0xFF
    jne .nn
    mov al, [rbx + 1]
    and al, 0xFE
    cmp al, 0xF8
    jne .nn
    mov rdi, r12                ; CRC-16 fino a qui
    mov rcx, rbx
    sub rcx, r12
    sub rcx, 2
    call crc16
    movzx edx, word [rbx - 2]
    xchg dl, dh
    cmp eax, edx
    jne .nn
    push rax
    mov rdi, rbx
    mov rsi, r13
    call frame_hdr              ; anche l'intestazione seguente deve essere buona
    pop rax
    jnc .got
.nn:
    inc rbx
    jmp .nx
.last:
    mov rbx, r13
.got:
    test r14, r14
    jz .cnt
    mov rax, r15
    shl rax, 4
    mov [r14 + rax], r12
    mov rcx, rbx
    sub rcx, r12
    mov [r14 + rax + 8], ecx
    mov ecx, [rsp]
    mov [r14 + rax + 12], ecx
.cnt:
    inc r15d
    mov r12, rbx
    cmp r12, r13
    jb .fr
    jmp .end
.resync:
    inc r12
    lea rax, [r12 + 2]
    cmp rax, r13
    jb .fr
.end:
    mov eax, r15d
    jmp .out
.no:
    xor eax, eax
.out:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ---------------------------------------------------------------- decodifica
; flac_frame: rdi = fotogramma, esi = byte, rdx = uscita
flac_frame:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    mov [rsp], rdx
    call crc_init
    mov eax, esi
    lea rsi, [rdi + rax]
    call frame_hdr
    jc .bad
    mov eax, [fh_bs]
    cmp eax, BS_MAX
    ja .bad
    mov eax, [fh_nch]
    cmp eax, CH_MAX
    ja .bad
    xor r12d, r12d              ; canale
.sub:
    cmp r12d, [fh_nch]
    jae .dec
    mov ebx, [fh_bps]           ; bit di questo sotto-fotogramma: il "lato" ne ha uno in piu'
    mov eax, [fh_chan]
    cmp eax, 8
    jne .s9
    cmp r12d, 1
    jne .sb
    inc ebx
    jmp .sb
.s9:
    cmp eax, 9
    jne .s10
    test r12d, r12d
    jnz .sb
    inc ebx
    jmp .sb
.s10:
    cmp eax, 10
    jne .sb
    cmp r12d, 1
    jne .sb
    inc ebx
.sb:
    mov eax, r12d
    imul eax, BS_MAX * 4
    lea rdi, [fl_smp]
    add rdi, rax
    mov esi, ebx
    call subframe
    jc .bad
    inc r12d
    jmp .sub
.dec:
    call br_chk
    jc .bad
    ; stereo
    mov ecx, [fh_bs]
    lea rsi, [fl_smp]
    lea rdi, [fl_smp + BS_MAX * 4]
    mov eax, [fh_chan]
    cmp eax, 8
    je .ls
    cmp eax, 9
    je .rs
    cmp eax, 10
    je .ms
    jmp .out0
.ls:                            ; destro = sinistro - lato
    dec ecx
    js .out0
    mov eax, [rsi + rcx * 4]
    sub eax, [rdi + rcx * 4]
    mov [rdi + rcx * 4], eax
    jmp .ls
.rs:                            ; sinistro = lato + destro
    dec ecx
    js .out0
    mov eax, [rsi + rcx * 4]
    add eax, [rdi + rcx * 4]
    mov [rsi + rcx * 4], eax
    jmp .rs
.ms:
    dec ecx
    js .out0
    movsxd rax, dword [rsi + rcx * 4]   ; medio
    movsxd rdx, dword [rdi + rcx * 4]   ; lato
    shl rax, 1
    mov r8, rdx
    and r8, 1
    or rax, r8
    lea r8, [rax + rdx]
    sar r8, 1
    sub rax, rdx
    sar rax, 1
    mov [rsi + rcx * 4], r8d
    mov [rdi + rcx * 4], eax
    jmp .ms
.out0:
    ; uscita
    mov rdi, [rsp]
    mov r13d, [fh_bs]
    mov r14d, [fh_nch]
    cmp dword [flac_raw], 0
    jne .raw
    mov r15d, r14d
    cmp r15d, 2
    jbe .c2
    mov r15d, 2
.c2:
    mov ecx, [fh_bps]           ; spostamento verso 16 bit: positivo = a destra
    sub ecx, 16
    xor ebx, ebx                ; campione
.o16:
    cmp ebx, r13d
    jae .ok16
    xor ebp, ebp
.oc:
    cmp ebp, r15d
    jae .on
    mov eax, ebp
    imul eax, BS_MAX
    add eax, ebx
    lea rdx, [fl_smp]
    mov eax, [rdx + rax * 4]
    test ecx, ecx
    js .left
    sar eax, cl
    jmp .st
.left:
    neg ecx
    shl eax, cl
    neg ecx
.st:
    mov [rdi], ax
    add rdi, 2
    inc ebp
    jmp .oc
.on:
    inc ebx
    jmp .o16
.ok16:
    mov eax, r13d
    mov ecx, r15d
    jmp .ret
.raw:
    xor ebx, ebx
.or:
    cmp ebx, r13d
    jae .okr
    xor ebp, ebp
.orc:
    cmp ebp, r14d
    jae .orn
    mov eax, ebp
    imul eax, BS_MAX
    add eax, ebx
    lea rdx, [fl_smp]
    mov eax, [rdx + rax * 4]
    stosd
    inc ebp
    jmp .orc
.orn:
    inc ebx
    jmp .or
.okr:
    mov eax, r13d
    mov ecx, r14d
    jmp .ret
.bad:
    xor eax, eax
    xor ecx, ecx
.ret:
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; subframe: rdi = campioni (int32), esi = bit per campione -> CF se guasto
subframe:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    mov ecx, 1
    call getbits                ; zero
    test eax, eax
    jnz .bad
    mov ecx, 6
    call getbits
    mov ebx, eax                ; tipo
    mov ecx, 1
    call getbits
    xor r14d, r14d              ; bit sprecati
    test eax, eax
    jz .nw
    call unary
    lea r14d, [rax + 1]
    sub r13d, r14d
    jle .bad
.nw:
    mov r15d, [fh_bs]
    test ebx, ebx
    jz .const
    cmp ebx, 1
    je .verb
    cmp ebx, 8
    jb .bad
    cmp ebx, 12
    jbe .fixed
    cmp ebx, 32
    jb .bad
    ; LPC
    lea ebp, [rbx - 31]         ; ordine
    cmp ebp, r15d
    ja .bad
    xor ebx, ebx
.lw:
    cmp ebx, ebp
    jae .lw2
    mov ecx, r13d
    call getsbits
    mov [r12 + rbx * 4], eax
    inc ebx
    jmp .lw
.lw2:
    mov ecx, 4
    call getbits
    cmp eax, 15
    je .bad
    lea ebx, [rax + 1]          ; precisione dei coefficienti
    mov ecx, 5
    call getsbits
    test eax, eax
    js .bad
    push rax                    ; spostamento
    xor ecx, ecx
.lc:
    cmp ecx, ebp
    jae .lc2
    push rcx
    mov ecx, ebx
    call getsbits
    pop rcx
    lea rdx, [fl_qlp]
    mov [rdx + rcx * 4], eax
    inc ecx
    jmp .lc
.lc2:
    mov rdi, r12
    mov esi, ebp
    call residual
    pop rcx
    jc .bad
    ; s[i] += sum(qlp[j] * s[i-1-j]) >> spostamento
    mov ebx, ebp                ; i
.lp:
    cmp ebx, r15d
    jae .wasted
    xor eax, eax
    xor edx, edx                ; j
    lea r8, [r12 + rbx * 4 - 4]
    lea r9, [fl_qlp]
.lpj:
    cmp edx, ebp
    jae .lpd
    movsxd r10, dword [r9 + rdx * 4]
    neg rdx
    movsxd r11, dword [r8 + rdx * 4]
    neg rdx
    imul r10, r11
    add rax, r10
    inc edx
    jmp .lpj
.lpd:
    sar rax, cl
    add [r12 + rbx * 4], eax
    inc ebx
    jmp .lp
.const:
    mov ecx, r13d
    call getsbits
    xor ecx, ecx
.cl:
    cmp ecx, r15d
    jae .wasted
    mov [r12 + rcx * 4], eax
    inc ecx
    jmp .cl
.verb:
    xor ebx, ebx
.vl:
    cmp ebx, r15d
    jae .wasted
    mov ecx, r13d
    call getsbits
    mov [r12 + rbx * 4], eax
    inc ebx
    jmp .vl
.fixed:
    lea ebp, [rbx - 8]          ; ordine 0-4
    cmp ebp, r15d
    ja .bad
    xor ebx, ebx
.fw:
    cmp ebx, ebp
    jae .fw2
    mov ecx, r13d
    call getsbits
    mov [r12 + rbx * 4], eax
    inc ebx
    jmp .fw
.fw2:
    mov rdi, r12
    mov esi, ebp
    call residual
    jc .bad
    mov ebx, ebp
.fl:
    cmp ebx, r15d
    jae .wasted
    lea r8, [r12 + rbx * 4]
    movsxd rax, dword [r8 - 4]
    cmp ebp, 1
    je .f1
    jb .fnext
    movsxd rdx, dword [r8 - 8]
    cmp ebp, 2
    je .f2
    movsxd r9, dword [r8 - 12]
    cmp ebp, 3
    je .f3
    ; 4: 4a - 6b + 4c - d
    movsxd r10, dword [r8 - 16]
    shl rax, 2
    imul rdx, 6
    sub rax, rdx
    lea rax, [rax + r9 * 4]
    sub rax, r10
    jmp .fa
.f3:                            ; 3a - 3b + c
    imul rax, 3
    imul rdx, 3
    sub rax, rdx
    add rax, r9
    jmp .fa
.f2:                            ; 2a - b
    shl rax, 1
    sub rax, rdx
.f1:
.fa:
    add [r8], eax
.fnext:
    inc ebx
    jmp .fl
.wasted:
    test r14d, r14d
    jz .ok
    mov ecx, r14d
    xor ebx, ebx
.wl:
    cmp ebx, r15d
    jae .ok
    shl dword [r12 + rbx * 4], cl
    inc ebx
    jmp .wl
.ok:
    clc
    jmp .out
.bad:
    stc
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; residual: rdi = campioni, esi = ordine del predittore -> i residui da s[ordine] in poi; CF se guasto
residual:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    mov ecx, 2
    call getbits
    cmp eax, 1
    ja .bad
    mov r14d, 4                 ; bit del parametro
    mov r15d, 15                ; fuga
    jb .m
    mov r14d, 5
    mov r15d, 31
.m:
    mov ecx, 4
    call getbits
    mov ebp, eax                ; ordine delle partizioni
    mov eax, [fh_bs]
    mov ecx, ebp
    shr eax, cl
    mov ebx, eax                ; campioni per partizione
    shl eax, cl
    cmp eax, [fh_bs]
    jne .bad
    cmp ebx, r13d
    jb .bad
    mov eax, 1
    shl eax, cl
    mov ebp, eax                ; partizioni
    mov r8d, r13d               ; posizione
    xor r9d, r9d                ; partizione
.part:
    cmp r9d, ebp
    jae .ok
    mov r10d, ebx               ; fine della partizione
    imul r10d, r9d
    add r10d, ebx
    push r8
    push r9
    push r10
    mov ecx, r14d
    call getbits
    pop r10
    pop r9
    pop r8
    cmp eax, r15d
    je .esc
    mov r11d, eax               ; parametro di Rice
.rice:
    cmp r8d, r10d
    jae .pn
    call unary
    mov edx, eax
    mov ecx, r11d
    shl edx, cl
    push rdx
    call getbits
    pop rdx
    or eax, edx
    mov edx, eax
    shr eax, 1
    and edx, 1
    neg edx
    xor eax, edx
    mov [r12 + r8 * 4], eax
    inc r8d
    jmp .rice
.esc:
    push r8
    push r9
    push r10
    mov ecx, 5
    call getbits
    pop r10
    pop r9
    pop r8
    mov r11d, eax
.el:
    cmp r8d, r10d
    jae .pn
    mov ecx, r11d
    call getsbits
    mov [r12 + r8 * 4], eax
    inc r8d
    jmp .el
.pn:
    inc r9d
    call br_chk
    jc .bad
    jmp .part
.ok:
    clc
    jmp .out
.bad:
    stc
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
