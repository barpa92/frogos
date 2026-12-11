; =============================================================================
;  Girino - webm.asm: contenitore WebM (Matroska/EBML), solo cio' che serve per il video VP8
;
;  webm_parse(rdi = file, rsi = byte, rdx = tabella video o 0, rcx = tabella audio o 0)
;      -> eax = fotogrammi della traccia V_VP8, webm_na = pacchetti della traccia A_OPUS;
;      le tabelle hanno 16 byte per fotogramma: dati (qword), byte (dword), tempo in ms (dword);
;      dopo: webm_w, webm_h (dimensioni dichiarate), webm_dur (durata in ms),
;      webm_ach (canali dell'audio), webm_preskip (campioni da scartare all'inizio, a 48 kHz)
;      Con webm_vorbis = 1 (Raganella) vale anche una traccia A_VORBIS: allora webm_acodec = 2,
;      webm_arate, webm_ahdr (le tre intestazioni: puntatore e byte, da CodecPrivate).
;  vp8_webm(rdi = file, rsi = byte) -> eax = 0: decodifica e scrive i fotogrammi I420 (prove)
;
;  Il file si percorre in modo piatto: negli elementi contenitore che interessano (Segment, Info,
;  Tracks, TrackEntry, Video, Cluster, BlockGroup) si entra, tutti gli altri si saltano. Cosi'
;  vanno bene anche le dimensioni "sconosciute" dei file scritti in diretta.
; =============================================================================
bits 64
default rel
%include "g.inc"

extern vp8_decode, vp8_dump, opus_decoder_init, opus_decode, vp9_reset, vp9_decode_chunk, vp9_dump

section .bss
global webm_w, webm_h, webm_dur, webm_na, webm_ach, webm_preskip, webm_vcodec
w_state:
webm_vcodec: resd 1             ; codifica della traccia video: 8 (VP8) o 9 (VP9)
webm_na:    resd 1
webm_ach:   resd 1
webm_preskip: resd 1
w_atrack:   resd 1
w_copus:    resd 1
w_cpriv:    resq 1              ; CodecPrivate della traccia che si sta leggendo
w_cplen:    resd 1
w_alast:    resd 1
w_atab:     resq 1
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
w_nv:       resd 1              ; fotogrammi video gia' in tabella (modo a pezzi)
w_state_end:
w_feed:     resd 1              ; 1 = analisi a pezzi (MSE)
w_pos:      resq 1
alignb 16
global opus_state
opus_state: resb 72 + 8600 + 18304 ; decodificatore Opus stereo (vedi opus.asm)
w_pcm:      resw 5760 * 2

global webm_vorbis, webm_acodec, webm_arate, webm_ahdr, webm_adisc
webm_adisc: resq 1              ; DiscardPadding (ns) dell'ultimo blocco che lo dichiara
webm_acodec: resd 1             ; 1 Opus, 2 Vorbis
webm_arate: resd 1
webm_ahdr:  resq 6

section .data
webm_vorbis: db 0               ; 1 = si accettano anche le tracce A_VORBIS

section .rodata
s_vp8:      db "V_VP8"
s_opus:     db "A_OPUS"
s_vorbis:   db "A_VORBIS"

section .text
global webm_parse, vp8_webm, opus_webm, webm_stream_init, webm_stream_feed, webm_stream_info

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
    je .a
    cmp dword [w_vtrack], 0
    jne .a
    mov eax, [w_cnum]
    mov [w_vtrack], eax
    mov eax, [w_cvp8]
    mov [webm_vcodec], eax
    mov eax, [w_cw]
    mov [webm_w], eax
    mov eax, [w_ch]
    mov [webm_h], eax
.a:
    cmp dword [w_copus], 0      ; Opus: canali e pre-skip da OpusHead
    je .r
    cmp dword [w_atrack], 0
    jne .r
    cmp dword [w_copus], 2
    je .vb
    mov eax, [w_cnum]
    mov [w_atrack], eax
    mov dword [webm_acodec], 1
    mov dword [webm_ach], 2
    mov dword [webm_preskip], 0
    mov rax, [w_cpriv]
    test rax, rax
    jz .r
    cmp dword [w_cplen], 19
    jb .r
    cmp dword [rax], 'Opus'
    jne .r
    movzx ecx, byte [rax + 9]
    mov [webm_ach], ecx
    movzx ecx, word [rax + 10]
    mov [webm_preskip], ecx
    jmp .r
.vb:                            ; Vorbis: CodecPrivate = 2, due lunghezze in lacing Xiph, i 3 pacchetti
    push rsi
    push rdx
    push r8
    push r9
    call w_vhdr
    pop r9
    pop r8
    pop rdx
    pop rsi
.r:
    mov dword [w_cvp8], 0
    mov dword [w_copus], 0
    mov qword [w_cpriv], 0
    ret

; w_vhdr: le tre intestazioni Vorbis da CodecPrivate (tocca rax, rcx, rdx, rsi, r8, r9)
w_vhdr:
    mov rsi, [w_cpriv]
    test rsi, rsi
    jz .r
    mov ecx, [w_cplen]
    lea rdx, [rsi + rcx]        ; fine
    cmp byte [rsi], 2
    jne .r
    inc rsi
    xor r8d, r8d                ; prima lunghezza
.l1:
    cmp rsi, rdx
    jae .r
    movzx eax, byte [rsi]
    inc rsi
    add r8d, eax
    cmp eax, 255
    je .l1
    xor r9d, r9d                ; seconda
.l2:
    cmp rsi, rdx
    jae .r
    movzx eax, byte [rsi]
    inc rsi
    add r9d, eax
    cmp eax, 255
    je .l2
    mov rax, rdx
    sub rax, rsi
    sub rax, r8
    sub rax, r9
    jle .r                      ; la terza: il resto
    cmp r8d, 30
    jb .r
    mov [webm_ahdr], rsi
    mov [webm_ahdr + 8], r8
    lea rcx, [rsi + r8]
    mov [webm_ahdr + 16], rcx
    mov [webm_ahdr + 24], r9
    add rcx, r9
    mov [webm_ahdr + 32], rcx
    mov [webm_ahdr + 40], rax
    movzx eax, byte [rsi + 11]
    mov [webm_ach], eax
    mov eax, [rsi + 12]
    mov [webm_arate], eax
    mov dword [webm_preskip], 0
    mov dword [webm_acodec], 2
    mov eax, [w_cnum]
    mov [w_atrack], eax
.r:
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
    mov [w_atab], rcx
    xor r15d, r15d              ; fotogrammi
    xor eax, eax
    mov [webm_w], eax
    mov [webm_h], eax
    mov [webm_dur], eax
    mov [webm_vcodec], eax
    mov [w_vtrack], eax
    mov [w_atrack], eax
    mov [webm_na], eax
    mov [w_copus], eax
    mov [w_alast], eax
    mov [webm_ach], eax
    mov [webm_preskip], eax
    mov [webm_acodec], eax
    mov [webm_adisc], rax
    mov [w_cpriv], rax
    mov [w_cnum], eax
    mov [w_cvp8], eax
    mov [w_last], eax
    mov [w_prev], eax
    mov [w_ctc], rax
    mov [w_durf], rax
    mov [w_feed], eax
    mov qword [w_scale], 1000000
    jmp .next
; ingresso a pezzi (webm_stream_feed): stato gia' nei globali, r12..r15 pronti
.feed:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    sub rsp, 8
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15d, [w_nv]
.next:
    mov [w_pos], r12            ; inizio dell'elemento (per fermarsi qui se incompleto)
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
    mov dword [rsp], 0
    cmp rbx, rax                ; sconosciuta o troppo lunga: fino alla fine
    jbe .sz
    mov rbx, rax
    mov dword [rsp], 1          ; (incompleta)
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
    cmp dword [w_feed], 0       ; a pezzi: un elemento foglia incompleto si aspetta
    je .n2a
    cmp dword [rsp], 0
    jne .end
.n2a:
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
    cmp ebp, 0x63A2             ; CodecPrivate
    jne .n5a
    mov [w_cpriv], rsi
    mov [w_cplen], ebx
    jmp .skip
.n5a:
    cmp ebp, 0x86               ; CodecID
    jne .n6
    cmp rbx, 6
    jne .n5b
    mov eax, [rsi]
    cmp eax, [s_opus]
    jne .skip
    cmp word [rsi + 4], 'US'
    jne .skip
    mov dword [w_copus], 1
    jmp .skip
.n5b:
    cmp rbx, 8
    jne .n5d
    cmp byte [webm_vorbis], 0
    je .skip
    mov rax, [rsi]
    cmp rax, [s_vorbis]
    jne .skip
    mov dword [w_copus], 2
    jmp .skip
.n5d:
    cmp rbx, 5
    jne .skip
    mov eax, [rsi]
    cmp eax, [s_vp8]                ; "V_VP"
    jne .skip
    movzx eax, byte [rsi + 4]
    sub eax, '0'
    cmp eax, 8                      ; V_VP8 o V_VP9
    je .n5c
    cmp eax, 9
    jne .skip
.n5c:
    mov [w_cvp8], eax               ; codifica: 8 o 9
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
    cmp ebp, 0x75A2             ; DiscardPadding (ns): dell'ultimo blocco che ce l'ha
    jne .n9b
    call w_uint
    mov [webm_adisc], rax
    jmp .skip
.n9b:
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
    je .bv
    cmp eax, [w_atrack]
    jne .skip
    test eax, eax
    jz .skip
    ; --- pacchetto audio
    lea rax, [rsi + 3]
    lea rcx, [r12 + rbx]
    cmp rax, rcx
    ja .skip
    test byte [rsi + 2], 0x06
    jnz .skip
    call .btime
    mov rdx, [w_atab]
    test rdx, rdx
    jz .acnt
    mov ecx, [webm_na]
    shl rcx, 4
    add rdx, rcx
    lea rdi, [rsi + 3]
    mov [rdx], rdi
    lea rcx, [r12 + rbx]
    sub rcx, rdi
    mov [rdx + 8], ecx
    mov [rdx + 12], eax
.acnt:
    mov [w_alast], eax
    inc dword [webm_na]
    jmp .skip
.bv:
    test eax, eax
    jz .skip
    lea rax, [rsi + 3]
    lea rcx, [r12 + rbx]
    cmp rax, rcx
    ja .skip
    test byte [rsi + 2], 0x06   ; fotogrammi "allacciati": non si usano per il video
    jnz .skip
    call .btime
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
; .btime: rsi = intestazione del blocco dopo la traccia -> eax = tempo in ms
.btime:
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
    ret
.end:
    cmp dword [w_feed], 0
    je .end0
    mov [w_nv], r15d            ; a pezzi: si riparte dall'elemento non finito
    mov eax, r15d
    jmp .out
.end0:
    call w_commit
    test r15d, r15d             ; solo audio: la durata viene dall'ultimo pacchetto
    jnz .end1
    mov eax, [w_alast]
    add eax, 20
    mov [w_last], eax
    mov dword [w_prev], 0
.end1:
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
.out:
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
    xor ecx, ecx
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
    xor ecx, ecx
    call webm_parse
    cmp dword [webm_vcodec], 9
    jne .v8
    call vp9_reset
.v8:
    xor ebx, ebx
.l:
    cmp ebx, r14d
    jae .ok
    mov rax, rbx
    shl rax, 4
    mov rdi, [r15 + rax]
    mov esi, [r15 + rax + 8]
    cmp dword [webm_vcodec], 9
    je .l9
    call vp8_decode
    test eax, eax
    jnz .bad
    call vp8_dump
    inc ebx
    jmp .l
.l9:
    lea rdx, [vp9_dump]
    call vp9_decode_chunk
    test eax, eax
    jnz .bad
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

; opus_webm: prove, la traccia Opus di un WebM in PCM a 16 bit, stereo, 48 kHz sull'uscita standard
opus_webm:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13, rsi
    xor edx, edx
    xor ecx, ecx
    call webm_parse
    mov r14d, [webm_na]
    test r14d, r14d
    jz .bad
    mov rsi, r14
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
    xor edx, edx
    mov rcx, r15
    call webm_parse
    lea rdi, [opus_state]
    mov esi, 48000
    mov edx, 2
    call opus_decoder_init
    test eax, eax
    jnz .bad
    mov r12d, [webm_preskip]    ; campioni ancora da scartare
    xor ebx, ebx
.l:
    cmp ebx, r14d
    jae .ok
    mov rax, rbx
    shl rax, 4
    lea rdi, [opus_state]
    mov rsi, [r15 + rax]
    mov edx, [r15 + rax + 8]
    lea rcx, [w_pcm]
    mov r8d, 5760
    xor r9d, r9d
    call opus_decode
    test eax, eax
    js .bad
    lea rsi, [w_pcm]
    mov edx, eax
    cmp r12d, edx
    jb .w0
    sub r12d, edx
    jmp .n
.w0:
    sub edx, r12d
    lea rsi, [rsi + r12 * 4]
    xor r12d, r12d
    shl edx, 2                  ; 2 canali x 2 byte
.w:
    test edx, edx
    jle .n
    push rsi
    push rdx
    mov edi, 1
    SYS 1
    pop rdx
    pop rsi
    test rax, rax
    jle .bad
    add rsi, rax
    sub edx, eax
    jmp .w
.n:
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

; =============================================================================
;  Flussi a pezzi (MSE): ogni SourceBuffer ha un suo flusso
;  struttura: ST_BUF dati, ST_LEN byte arrivati, ST_POS byte analizzati, ST_VTAB/ST_ATAB tabelle,
;  ST_STATE copia dello stato dell'analizzatore
; =============================================================================
ST_BUF      equ 0
ST_LEN      equ 8
ST_POS      equ 16
ST_VTAB     equ 24
ST_ATAB     equ 32
ST_STATE    equ 40
W_STATE_SIZE equ w_state_end - w_state

; webm_stream_init(rdi = struttura): stato iniziale (le tabelle e il buffer li mette chi chiama)
webm_stream_init:
    push rdi
    lea rdi, [rdi + ST_STATE]
    mov ecx, W_STATE_SIZE
    xor eax, eax
    rep stosb
    pop rdi
    lea rax, [rdi + ST_STATE + (w_scale - w_state)]
    mov qword [rax], 1000000
    ret

; webm_stream_feed(rdi = struttura): analizza i byte nuovi; -> eax = fotogrammi video
webm_stream_feed:
    push rbx
    mov rbx, rdi
    lea rsi, [rbx + ST_STATE]
    lea rdi, [w_state]
    mov ecx, W_STATE_SIZE
    rep movsb
    mov rax, [rbx + ST_ATAB]
    mov [w_atab], rax
    mov dword [w_feed], 1
    mov rdi, [rbx + ST_BUF]
    mov rsi, rdi
    add rdi, [rbx + ST_POS]
    add rsi, [rbx + ST_LEN]
    mov rdx, [rbx + ST_VTAB]
    call webm_parse.feed
    mov rax, [w_pos]
    sub rax, [rbx + ST_BUF]
    mov [rbx + ST_POS], rax
    mov dword [w_feed], 0
    lea rsi, [w_state]
    lea rdi, [rbx + ST_STATE]
    mov ecx, W_STATE_SIZE
    rep movsb
    mov eax, [w_nv]
    pop rbx
    ret

; webm_stream_info(rdi = struttura, esi = k) -> eax: 0 fotogrammi video, 1 pacchetti audio,
;   2 larghezza, 3 altezza, 4 pre-skip, 5 traccia VP8 (0 = no), 6 traccia Opus (0 = no)
webm_stream_info:
    lea rdi, [rdi + ST_STATE]
    xor eax, eax
    cmp esi, 0
    jne .1
    mov eax, [rdi + (w_nv - w_state)]
    ret
.1: cmp esi, 1
    jne .2
    mov eax, [rdi + (webm_na - w_state)]
    ret
.2: cmp esi, 2
    jne .3
    mov eax, [rdi + (webm_w - w_state)]
    ret
.3: cmp esi, 3
    jne .4
    mov eax, [rdi + (webm_h - w_state)]
    ret
.4: cmp esi, 4
    jne .5
    mov eax, [rdi + (webm_preskip - w_state)]
    ret
.5: cmp esi, 5
    jne .6
    mov eax, [rdi + (w_vtrack - w_state)]
    ret
.6: cmp esi, 6
    jne .7
    mov eax, [rdi + (w_atrack - w_state)]
    ret
.7: cmp esi, 7
    jne .r
    mov eax, [rdi + (webm_vcodec - w_state)]
.r:
    ret
