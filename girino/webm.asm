; =============================================================================
;  Girino - webm.asm: contenitore WebM (Matroska/EBML), solo cio' che serve per il video VP8
;
;  webm_parse(rdi = file, rsi = byte, rdx = tabella o 0) -> eax = fotogrammi della traccia V_VP8
;      la tabella ha 16 byte per fotogramma: dati (qword), byte (dword), tempo in ms (dword);
;      dopo: webm_w, webm_h (dimensioni dichiarate), webm_dur (durata in ms)
;  vp8_webm(rdi = file, rsi = byte) -> eax = 0: decodifica e scrive i fotogrammi I420 (prove)
;
;  Il file si percorre in modo piatto: negli elementi contenitore che interessano (Segment, Info,
;  Tracks, TrackEntry, Video, Cluster, BlockGroup) si entra, tutti gli altri si saltano. Cosi'
;  vanno bene anche le dimensioni "sconosciute" dei file scritti in diretta.
; =============================================================================
bits 64
default rel
%include "g.inc"

extern vp8_decode, vp8_dump

section .bss
global webm_w, webm_h, webm_dur
webm_w:     resd 1
webm_h:     resd 1
webm_dur:   resd 1
w_vtrack:   resd 1              ; numero della traccia VP8 scelta (0 = nessuna)
w_cnum:     resd 1              ; traccia che si sta leggendo
w_cvp8:     resd 1
w_cw:       resd 1
w_ch:       resd 1
w_scale:    resq 1              ; nanosecondi per unita' di tempo
w_ctc:      resq 1              ; tempo del cluster
w_durf:     resq 1              ; durata dichiarata (double, in unita')
w_last:     resd 1              ; tempo dell'ultimo fotogramma
w_prev:     resd 1

section .rodata
s_vp8:      db "V_VP8"

section .text
global webm_parse, vp8_webm

; vint: rsi = posizione, r13 = fine -> rax = valore, rsi avanza; %1 = 1 tiene il bit marcatore (ID)
; CF se non valido. Valore con tutti i bit a 1 (dimensione sconosciuta): rax = -1
%macro VINT 1
    cmp rsi, r13
    jae %%bad
    movzx eax, byte [rsi]
    test eax, eax
    jz %%bad
    bsr ecx, eax
    neg ecx
    add ecx, 8                  ; byte totali (1..8)
%if %1
    cmp ecx, 4
    ja %%bad
%endif
    lea rdx, [rsi + rcx]
    cmp rdx, r13
    ja %%bad
    mov r8d, ecx
%if %1 == 0
    mov edx, 0x100              ; si toglie il marcatore: (0x100 >> n) - 1
    shr edx, cl
    dec edx
    and eax, edx
    cmp eax, edx
    sete r10b
%endif
    inc rsi
    dec ecx
%%l:
    test ecx, ecx
    jz %%d
    shl rax, 8
    movzx edx, byte [rsi]
%if %1 == 0
    cmp edx, 0xFF
    je %%one
    xor r10d, r10d
%%one:
%endif
    or rax, rdx
    inc rsi
    dec ecx
    jmp %%l
%%d:
%if %1 == 0
    test r10b, r10b
    jz %%ok
    mov rax, -1
%endif
%%ok:
    clc
    jmp %%end
%%bad:
    stc
%%end:
%endmacro

; uint: rsi = contenuto, rbx = byte -> rax (big endian)
w_uint:
    xor eax, eax
    xor ecx, ecx
.l:
    cmp rcx, rbx
    jae .d
    cmp ecx, 8
    jae .d
    shl rax, 8
    movzx edx, byte [rsi + rcx]
    or rax, rdx
    inc ecx
    jmp .l
.d:
    ret

; commit: la traccia appena letta, se e' VP8 e non ne abbiamo ancora una
w_commit:
    cmp dword [w_cvp8], 0
    je .r
    cmp dword [w_vtrack], 0
    jne .r
    mov eax, [w_cnum]
    mov [w_vtrack], eax
    mov eax, [w_cw]
    mov [webm_w], eax
    mov eax, [w_ch]
    mov [webm_h], eax
.r:
    mov dword [w_cvp8], 0
    ret

webm_parse:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    sub rsp, 8
    mov r12, rdi                ; posizione
    lea r13, [rdi + rsi]        ; fine
    mov r14, rdx                ; tabella
    xor r15d, r15d              ; fotogrammi
    xor eax, eax
    mov [webm_w], eax
    mov [webm_h], eax
    mov [webm_dur], eax
    mov [w_vtrack], eax
    mov [w_cnum], eax
    mov [w_cvp8], eax
    mov [w_last], eax
    mov [w_prev], eax
    mov [w_ctc], rax
    mov [w_durf], rax
    mov qword [w_scale], 1000000
.next:
    mov rsi, r12
    VINT 1
    jc .end
    mov ebp, eax                ; ID
    VINT 0
    jc .end
    mov rbx, rax                ; byte del contenuto
    mov r12, rsi                ; contenuto
    mov rax, r13
    sub rax, r12
    cmp rbx, rax                ; sconosciuta o troppo lunga: fino alla fine
    jbe .sz
    mov rbx, rax
.sz:
    ; contenitori in cui si entra
    cmp ebp, 0x18538067         ; Segment
    je .next
    cmp ebp, 0x1549A966         ; Info
    je .next
    cmp ebp, 0x1654AE6B         ; Tracks
    je .next
    cmp ebp, 0xE0               ; Video
    je .next
    cmp ebp, 0xA0               ; BlockGroup
    je .next
    cmp ebp, 0xAE               ; TrackEntry
    jne .n1
    call w_commit
    mov dword [w_cnum], 0
    mov dword [w_cw], 0
    mov dword [w_ch], 0
    jmp .next
.n1:
    cmp ebp, 0x1F43B675         ; Cluster
    jne .n2
    call w_commit
    jmp .next
.n2:
    mov rsi, r12
    cmp ebp, 0x2AD7B1           ; TimecodeScale
    jne .n3
    call w_uint
    test rax, rax
    jz .skip
    mov [w_scale], rax
    jmp .skip
.n3:
    cmp ebp, 0x4489             ; Duration (float)
    jne .n4
    cmp rbx, 8
    je .d8
    cmp rbx, 4
    jne .skip
    mov eax, [rsi]
    bswap eax
    movd xmm0, eax
    cvtss2sd xmm0, xmm0
    jmp .dset
.d8:
    mov rax, [rsi]
    bswap rax
    movq xmm0, rax
.dset:
    movq [w_durf], xmm0
    jmp .skip
.n4:
    cmp ebp, 0xD7               ; TrackNumber
    jne .n5
    call w_uint
    mov [w_cnum], eax
    jmp .skip
.n5:
    cmp ebp, 0x86               ; CodecID
    jne .n6
    cmp rbx, 5
    jne .skip
    mov eax, [rsi]
    cmp eax, [s_vp8]
    jne .skip
    cmp byte [rsi + 4], '8'
    jne .skip
    mov dword [w_cvp8], 1
    jmp .skip
.n6:
    cmp ebp, 0xB0               ; PixelWidth
    jne .n7
    call w_uint
    mov [w_cw], eax
    jmp .skip
.n7:
    cmp ebp, 0xBA               ; PixelHeight
    jne .n8
    call w_uint
    mov [w_ch], eax
    jmp .skip
.n8:
    cmp ebp, 0xE7               ; Timecode del cluster
    jne .n9
    call w_uint
    mov [w_ctc], rax
    jmp .skip
.n9:
    cmp ebp, 0xA3               ; SimpleBlock
    je .block
    cmp ebp, 0xA1               ; Block
    jne .skip
.block:
    call w_commit
    push r13
    lea r13, [r12 + rbx]        ; fine del blocco
    VINT 0                      ; traccia
    pop r13
    jc .skip
    cmp eax, [w_vtrack]
    jne .skip
    lea rax, [rsi + 3]
    lea rcx, [r12 + rbx]
    cmp rax, rcx
    ja .skip
    test byte [rsi + 2], 0x06   ; fotogrammi "allacciati": non si usano per il video
    jnz .skip
    movzx eax, byte [rsi]       ; tempo relativo al cluster (int16 big endian)
    shl eax, 8
    movzx edx, byte [rsi + 1]
    or eax, edx
    movsx rax, ax
    add rax, [w_ctc]
    imul rax, [w_scale]
    mov ecx, 1000000
    cqo
    idiv rcx                    ; ms
    test r14, r14
    jz .cnt
    mov rdx, r15
    shl rdx, 4
    add rdx, r14
    lea rdi, [rsi + 3]
    mov [rdx], rdi
    lea rcx, [r12 + rbx]
    sub rcx, rdi
    mov [rdx + 8], ecx
    mov [rdx + 12], eax
.cnt:
    mov ecx, [w_last]
    mov [w_prev], ecx
    mov [w_last], eax
    inc r15d
.skip:
    add r12, rbx
    jmp .next
.end:
    call w_commit
    movq xmm0, [w_durf]         ; durata: dichiarata, o l'ultimo fotogramma piu' uno
    xorpd xmm1, xmm1
    ucomisd xmm0, xmm1
    jbe .nodur
    cvtsi2sd xmm1, qword [w_scale]
    mulsd xmm0, xmm1
    mov eax, 1000000
    cvtsi2sd xmm1, eax
    divsd xmm0, xmm1
    cvttsd2si eax, xmm0
    jmp .dur
.nodur:
    mov eax, [w_last]
    mov ecx, eax
    sub ecx, [w_prev]
    cmp r15d, 2
    jae .nd1
    mov ecx, 40
.nd1:
    add eax, ecx
.dur:
    mov [webm_dur], eax
    mov eax, r15d
    add rsp, 8
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; vp8_webm: prove, come vp8_ivf ma da un file WebM
vp8_webm:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13, rsi
    xor edx, edx
    call webm_parse
    test eax, eax
    jz .bad
    mov r14d, eax
    mov rsi, rax                ; tabella
    shl rsi, 4
    xor edi, edi
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    ja .bad
    mov r15, rax
    mov rdi, r12
    mov rsi, r13
    mov rdx, r15
    call webm_parse
    xor ebx, ebx
.l:
    cmp ebx, r14d
    jae .ok
    mov rax, rbx
    shl rax, 4
    mov rdi, [r15 + rax]
    mov esi, [r15 + rax + 8]
    call vp8_decode
    test eax, eax
    jnz .bad
    call vp8_dump
    inc ebx
    jmp .l
.ok:
    xor eax, eax
    jmp .r
.bad:
    mov eax, 1
.r:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
