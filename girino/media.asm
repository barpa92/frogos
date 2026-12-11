; =============================================================================
;  Girino - media.asm: <audio> e <video>: WAV, MP3, Ogg (Opus/Vorbis), AAC (ADTS, MP4/M4A),
;  video WebM (VP8/VP9) con audio Opus
;
;  __mediaOpen(url, el)    -> id (>= 0), o -1: scarica il file e ne legge l'intestazione
;  __mediaInfo(id, k)      -> k = 0 canali, 1 frequenza, 2 bit, 3 durata in secondi,
;                             4 larghezza, 5 altezza del video, 6 = 1 se e' un video
;  __videoFrame(id, ms)    -> true se c'e' un fotogramma nuovo: decodifica fino al tempo ms
;                             (dall'ultimo fotogramma chiave se serve) e lo converte in RGB;
;                             la finestra lo ridisegna (media_redraw)
;  media_video(rdi = nodo) -> rax = pixel del video di quell'elemento (0 se nessuno), edx x ecx
;  __mediaPlay(id, ms)     -> 1 se parte: un processo figlio suona su /dev/dsp da ms in poi
;                             (la finestra resta viva: il figlio scrive e aspetta la scheda)
;  __mediaStop(id)         -> ferma il figlio e svuota subito la coda della scheda
;  __mediaDone(id)         -> 1 se non sta suonando (finito o fermato)
; =============================================================================
bits 64
default rel
%include "g.inc"
%include "js.inc"

extern fetch, url_resolve, cur_url, cs_of, unwrap, palloc, dom_dirty
extern webm_stream_init, webm_stream_feed, webm_stream_info
extern vp9_decode_chunk, vp9_is_key, vp9_planes, vp9_reset, webm_vcodec
extern mp3_scan, mp3_reset, mp3_frame, mp3_hz, mp3_ch, mp3_spf, mp3_skip, mp3_total
extern ogg_scan, ogg_codec, ogg_ch, ogg_rate, ogg_preskip, ogg_end, ogg_join, ogg_hdr
extern vorbis_ok, vorbis_start, vorbis_packet
extern aac_stream_open, aac_stream_frame, aac_stream_seek, aac_stream_count
extern mp4_open, mp4_track, mp4_sample, mp4_close
extern hv_open, hv_key, hv_dec, hv_dec_chk, hv_planes, hv_reset
extern webm_parse, webm_w, webm_h, webm_dur, webm_na, webm_preskip, opus_state, opus_decoder_init, opus_decode, vp8_decode, vp8_w, vp8_h, vp8_y, vp8_u, vp8_v, vp8_ys, vp8_uvs, vp8_shown

MEDIA_MAX   equ 16
; un elemento della tabella
M_DATA      equ 0               ; campioni PCM (nell'arena della pagina)
M_LEN       equ 8               ; byte di campioni
M_CH        equ 16              ; dword
M_RATE      equ 20
M_BITS      equ 24
M_PID       equ 28              ; figlio che suona (0 = nessuno)
M_NODE      equ 32              ; video: elemento <video>
M_PIX       equ 40              ; video: fotogramma in ARGB
M_FR        equ 48              ; video: tabella dei fotogrammi (16 byte ciascuno, vedi webm.asm)
M_NF        equ 56
M_VW        equ 60
M_VH        equ 64
M_CUR       equ 68              ; ultimo fotogramma decodificato (-1 = nessuno)
M_DUR       equ 72              ; durata in ms
M_ISV       equ 76
M_AFR       equ 80              ; audio Opus del WebM: tabella dei pacchetti (come M_FR)
M_ANF       equ 88              ; pacchetti (0 = nessun audio Opus)
M_PRESKIP   equ 92
M_ISMSE     equ 96              ; 1 = MediaSource: i dati arrivano a pezzi nei flussi
M_VSB       equ 104             ; flusso video (struttura di webm.asm) o 0
M_ASB       equ 112             ; flusso audio o 0
M_FD        equ 120             ; /dev/dsp aperto dal processo (pompa dell'audio MSE)
M_APOS      equ 124             ; prossimo pacchetto audio da decodificare
M_DISC      equ 128             ; campioni da scartare
M_PEND      equ 132             ; campioni decodificati ancora da scrivere
M_POFF      equ 136             ; da dove (campioni) in m_mpcm
M_VCODEC    equ 140             ; video: 8 (VP8), 9 (VP9) o 264 (H.264 da MP4)
M_PCAP      equ 144             ; pixel (ARGB) che M_PIX puo' contenere
M_ACODEC    equ 152             ; audio da file: 0 WebM/WAV, 1 MP3, 2 Opus in Ogg, 3 Vorbis in Ogg,
                                ; 4 AAC (ADTS o MP4)
M_END       equ 156             ; fin dove suonare (campioni, nella scala del contenitore)
M_SPF       equ 160             ; MP3, AAC: campioni per fotogramma
M_AACF      equ 164             ; AAC: bit 0 = frequenza dimezzata (88,2/96 kHz -> /dev/dsp)
M_HAVCC     equ 168             ; H.264 da MP4: avcC (dentro il file) e byte
M_HAVCL     equ 176
M_SIZE      equ 184

SB_MAX      equ 8
SB_STRUCT   equ 256             ; struttura del flusso (vedi webm.asm: ST_*)
SB_DATA     equ 128 << 20       ; byte riservati per i dati di un flusso
SB_TAB      equ 4 << 20         ; per ciascuna tabella
ST_BUF      equ 0
ST_LEN      equ 8
ST_POS      equ 16
ST_VTAB     equ 24
ST_ATAB     equ 32

section .bss
m_tab:      resb MEDIA_MAX * M_SIZE
m_n:        resd 1
m_url:      resb 2048
m_ints:     resd 4
sb_tab:     resb SB_MAX * SB_STRUCT
sb_n:       resd 1
m_mpcm:     resw 5760 * 2
m_pcm:      resw 5760 * 2
a_pcm:      resw 8192 * 2       ; audio da file (MP3, Ogg): un pacchetto decodificato
vs_planes:  resq 7              ; fotogramma da convertire: y, u, v, passi, larghezza, altezza
vs_have9:   resd 1
hv_owner:   resq 1              ; elemento per cui e' aperto il decodificatore H.264
mv_ctx:     resb 2048           ; contesto di mp4.asm per leggere la traccia video
v_owner:    resq 1              ; elemento che ha lo stato del decodificatore VP8
global media_redraw
media_redraw: resb 1

section .rodata
dsp_path:   db "/dev/dsp", 0

section .text
global nat_media_open, nat_media_info, nat_media_play, nat_media_stop, nat_media_done, media_reset
global media_pcm
global nat_video_frame, media_video, nat_sb_new, nat_sb_append, nat_sb_info, nat_ms_attach, nat_media_pump

; num: rax intero -> rax numero JS
%macro RETNUM 0
    cvtsi2sd xmm0, rax
    movq rax, xmm0
%endmacro

%macro CLAMPB 1
    cmp %1, 255
    jbe %%ok
    sar %1, 31
    not %1
    and %1, 255
%%ok:
%endmacro

; arg_int: rsi = argomenti, rdx = quanti, %1 = indice -> eax (0 se manca)
arg_int:                        ; rdi = valore JS -> rax intero (numeri; il resto 0)
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFF9
    jae .z
    movq xmm0, rdi
    cvttsd2si rax, xmm0
    ret
.z:
    xor eax, eax
    ret

; entry: rdi = valore JS dell'id -> rbx = elemento, CF se non valido
entry:
    call arg_int
    cmp eax, [m_n]
    jae .bad
    test eax, eax
    js .bad
    imul rbx, rax, M_SIZE
    lea rcx, [m_tab]
    add rbx, rcx
    cmp qword [rbx + M_DATA], 0
    je .bad
    clc
    ret
.bad:
    stc
    ret

; media_reset: pagina nuova: si fermano i figli e la tabella si svuota
media_reset:
    push rbx
    xor ebx, ebx
.l:
    cmp ebx, [m_n]
    jae .z
    imul rdi, rbx, M_SIZE
    lea rax, [m_tab]
    add rdi, rax
    call stop_entry
    inc ebx
    jmp .l
.z:
    mov dword [m_n], 0
    mov qword [v_owner], 0
    mov qword [hv_owner], 0
    xor ebx, ebx                ; i flussi MSE della pagina
.s:
    cmp ebx, [sb_n]
    jae .sd
    imul rax, rbx, SB_STRUCT
    lea rcx, [sb_tab]
    mov rdi, [rcx + rax + ST_BUF]
    mov rsi, SB_DATA + 2 * SB_TAB
    SYS 11
    inc ebx
    jmp .s
.sd:
    mov dword [sb_n], 0
    pop rbx
    ret

; ----------------------------------------------------------------------------
nat_media_open:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rax, -1
    test rdx, rdx
    jz .ret
    xor r15d, r15d              ; elemento (secondo argomento)
    cmp rdx, 2
    jb .noel
    push rsi
    push rdx
    mov rdi, [rsi + 8]
    call unwrap
    mov r15, rax
    pop rdx
    pop rsi
.noel:
    mov eax, [m_n]
    cmp eax, MEDIA_MAX
    jae .fail
    mov rdi, [rsi]
    call cs_of
    mov rcx, rdx
    mov rdx, rax
    lea rdi, [m_url]
    lea rsi, [cur_url]
    call url_resolve
    lea rdi, [m_url]
    call fetch
    test rax, rax
    jz .fail
    mov r12, rax                ; file
    lea r13, [rax + rdx]        ; fine
    cmp rdx, 4
    jb .fail
    cmp dword [r12], 0xA3DF451A ; EBML: WebM
    je .webm
    cmp rdx, 44
    jb .other
    cmp dword [r12], 'RIFF'
    jne .other
    cmp dword [r12 + 8], 'WAVE'
    jne .fail
    mov eax, [m_n]
    imul rbx, rax, M_SIZE
    lea rcx, [m_tab]
    add rbx, rcx
    mov dword [rbx + M_CH], 0
    lea rsi, [r12 + 12]         ; i pezzi: "fmt " e "data"
.chunk:
    lea rax, [rsi + 8]
    cmp rax, r13
    ja .fail
    mov ecx, [rsi + 4]          ; dimensione
    cmp dword [rsi], 'fmt '
    jne .notfmt
    movzx eax, word [rsi + 8]   ; 1 = PCM, 0xFFFE = esteso (si accetta)
    cmp eax, 1
    je .pcm
    cmp eax, 0xFFFE
    jne .fail
.pcm:
    movzx eax, word [rsi + 10]
    mov [rbx + M_CH], eax
    mov eax, [rsi + 12]
    mov [rbx + M_RATE], eax
    movzx eax, word [rsi + 22]
    mov [rbx + M_BITS], eax
    jmp .nextc
.notfmt:
    cmp dword [rsi], 'data'
    jne .nextc
    cmp dword [rbx + M_CH], 0   ; "data" prima di "fmt ": non va
    je .fail
    lea rax, [rsi + 8]
    mov [rbx + M_DATA], rax
    mov rdx, r13                ; non oltre la fine del file
    sub rdx, rax
    cmp rcx, rdx
    jbe .len
    mov rcx, rdx
.len:
    mov [rbx + M_LEN], rcx
    jmp .check
.nextc:
    lea rsi, [rsi + rcx + 8]
    test ecx, 1                 ; i pezzi sono allineati a 2 byte
    jz .chunk
    inc rsi
    jmp .chunk
.check:
    mov eax, [rbx + M_CH]       ; solo cio' che /dev/dsp sa suonare
    cmp eax, 1
    jb .bad
    cmp eax, 2
    ja .bad
    mov eax, [rbx + M_BITS]
    cmp eax, 8
    je .okb
    cmp eax, 16
    jne .bad
.okb:
    mov dword [rbx + M_PID], 0
    mov eax, [m_n]
    inc dword [m_n]
    jmp .ret
.bad:
    mov qword [rbx + M_DATA], 0
.fail:
    mov rax, -1
    jmp .ret
.other:                         ; MP3, Ogg (Opus/Vorbis), AAC; MP4 anche con video H.264
    mov eax, [m_n]
    imul rbx, rax, M_SIZE
    lea rcx, [m_tab]
    add rbx, rcx
    mov rdi, r12
    mov rsi, r13
    sub rsi, r12
    call audio_probe
    setnc r14b                  ; c'e' l'audio?
    mov eax, [r12 + 4]
    cmp eax, 'ftyp'
    je .mp4
    cmp eax, 'moov'
    je .mp4
    test r14b, r14b
    jz .fail
    jmp .oadd
.mp4:
    mov rdi, r12
    mov rsi, r13
    sub rsi, r12
    call mp4_vopen
    jnc .mv
    test r14b, r14b             ; niente video H.264: basta l'audio
    jz .fail
    jmp .oadd
.mv:
    mov [rbx + M_DATA], r12
    mov edi, [rbx + M_VW]
    imul edi, [rbx + M_VH]
    shl rdi, 2
    call palloc
    mov [rbx + M_PIX], rax
    mov rdi, rax
    mov ecx, [rbx + M_VW]
    imul ecx, [rbx + M_VH]
    mov [rbx + M_PCAP], ecx
    mov eax, 0xFF000000
    rep stosd
    mov [rbx + M_NODE], r15
    mov dword [rbx + M_ISV], 1
    mov dword [rbx + M_CUR], -1
    xor edi, edi
    call video_show
    mov byte [dom_dirty], 1
.oadd:
    mov eax, [m_n]
    inc dword [m_n]
.ret:
    RETNUM
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.webm:                          ; WebM: fotogrammi VP8 e/o pacchetti Opus
    mov eax, [m_n]
    imul rbx, rax, M_SIZE
    lea rcx, [m_tab]
    add rbx, rcx
    mov rdi, rbx
    mov ecx, M_SIZE
    xor eax, eax
    rep stosb
    mov rdi, r12
    mov rsi, r13
    sub rsi, r12
    xor edx, edx
    xor ecx, ecx
    call webm_parse
    mov [rbx + M_NF], eax
    mov ecx, [webm_vcodec]
    mov [rbx + M_VCODEC], ecx
    mov ecx, [webm_na]
    mov [rbx + M_ANF], ecx
    or eax, ecx
    jz .fail
    mov eax, [webm_preskip]
    mov [rbx + M_PRESKIP], eax
    mov eax, [webm_dur]
    mov [rbx + M_DUR], eax
    cmp dword [rbx + M_NF], 0
    je .wa
    mov eax, [webm_w]
    mov [rbx + M_VW], eax
    mov ecx, [webm_h]
    mov [rbx + M_VH], ecx
    test eax, eax
    jz .fail
    test ecx, ecx
    jz .fail
    cmp eax, 4096
    ja .fail
    cmp ecx, 4096
    ja .fail
    mov edi, [rbx + M_NF]
    shl rdi, 4
    call palloc
    mov [rbx + M_FR], rax
.wa:
    mov edi, [rbx + M_ANF]
    test edi, edi
    jz .wb
    shl rdi, 4
    call palloc
    mov [rbx + M_AFR], rax
.wb:
    mov rdi, r12
    mov rsi, r13
    sub rsi, r12
    mov rdx, [rbx + M_FR]
    mov rcx, [rbx + M_AFR]
    call webm_parse
    mov [rbx + M_DATA], r12
    mov dword [rbx + M_CH], 2   ; l'audio Opus si suona sempre in stereo a 48 kHz
    mov dword [rbx + M_RATE], 48000
    mov dword [rbx + M_BITS], 16
    cmp dword [rbx + M_NF], 0
    je .wdone
    mov edi, [rbx + M_VW]
    imul edi, [rbx + M_VH]
    shl rdi, 2
    call palloc
    mov [rbx + M_PIX], rax
    mov rdi, rax                ; nero finche' non c'e' un fotogramma
    mov ecx, [rbx + M_VW]
    imul ecx, [rbx + M_VH]
    mov [rbx + M_PCAP], ecx
    mov eax, 0xFF000000
    rep stosd
    mov [rbx + M_NODE], r15
    mov dword [rbx + M_ISV], 1
    mov dword [rbx + M_CUR], -1
    xor edi, edi
    call video_show
    mov byte [dom_dirty], 1     ; il riquadro prende le dimensioni del video
.wdone:
    mov eax, [m_n]
    inc dword [m_n]
    jmp .ret

; mp4_vopen: rbx = elemento, rdi = file, rsi = byte -> CF se non c'e' un video H.264 che si sa
;   decodificare; altrimenti M_FR/M_NF (puntatore, byte, ms come in player.asm), M_VW/M_VH,
;   M_VCODEC = 264, M_HAVCC/M_HAVCL, M_DUR. Il primo campione si prova subito (interlacciato,
;   4:2:2, 10 bit: niente video).
mp4_vopen:
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13, rsi
    lea rdi, [mv_ctx]
    mov esi, -1
    mov rdx, r12
    mov rcx, r13
    call mp4_open
    test eax, eax
    jle .no0
    mov ebp, eax
    xor r15d, r15d
.t:
    cmp r15d, ebp
    jae .no
    lea rdi, [mv_ctx]
    mov esi, r15d
    call mp4_track
    test rax, rax
    jz .tn
    cmp dword [rax + 4], 1      ; TK_TYPE: video
    jne .tn
    mov ecx, [rax + 8]          ; TK_CODEC
    cmp ecx, 'avc1'
    je .tf
    cmp ecx, 'avc3'
    je .tf
.tn:
    inc r15d
    jmp .t
.tf:
    mov r14, rax
    mov ecx, [r14 + 60]         ; TK_NS
    test ecx, ecx
    jz .no
    cmp dword [r14 + 24], 0     ; TK_W, TK_H
    je .no
    cmp dword [r14 + 28], 0
    je .no
    cmp dword [r14 + 24], 4096
    ja .no
    cmp dword [r14 + 28], 4096
    ja .no
    mov [rbx + M_NF], ecx
    mov eax, [r14 + 24]
    mov [rbx + M_VW], eax
    mov eax, [r14 + 28]
    mov [rbx + M_VH], eax
    mov rax, [r14 + 48]         ; TK_EXTRA: avcC
    mov [rbx + M_HAVCC], rax
    mov eax, [r14 + 56]
    mov [rbx + M_HAVCL], eax
    mov dword [rbx + M_VCODEC], 264
    mov edi, ecx
    shl rdi, 4
    add rdi, 16
    call palloc
    mov [rbx + M_FR], rax
    ; scostamento dei tempi: cto del primo campione - lista di edit
    push rbx
    mov rbx, rax                ; tabella
    lea rdi, [mv_ctx]
    mov esi, r15d
    xor edx, edx
    call mp4_sample
    xor ebp, ebp
    test rax, rax
    jz .o0
    movsxd rbp, dword [rax + 20]    ; S_CTO
.o0:
    mov rax, [r14 + 88]         ; TK_ELST
    test rax, rax
    js .o1
    sub rbp, rax
.o1:
    xor ecx, ecx
.f:
    cmp ecx, [r14 + 60]
    jae .fd
    push rcx
    lea rdi, [mv_ctx]
    mov esi, r15d
    mov edx, ecx
    call mp4_sample
    pop rcx
    mov r8d, ecx
    shl r8, 4
    add r8, rbx
    mov qword [r8], 0
    mov qword [r8 + 8], 0
    test rax, rax
    jz .fn
    mov rdi, [rax]              ; S_OFF
    mov esi, [rax + 16]         ; S_SIZE
    lea rdx, [rdi + rsi]
    cmp rdx, r13
    ja .fn
    add rdi, r12
    mov [r8], rdi
    mov [r8 + 8], esi
    mov rax, [rax + 8]          ; S_DTS
    add rax, rbp
    jns .f1
    xor eax, eax
.f1:
    push rcx
    mov ecx, 1000
    mul rcx
    mov ecx, [r14 + 12]         ; TK_SCALE
    test ecx, ecx
    jnz .f2
    mov ecx, 1000
.f2:
    mov r9d, 0x7FFFFFFF
    cmp rdx, rcx
    jae .f3
    div rcx
    cmp rax, r9
    cmova rax, r9
    mov r9d, eax
.f3:
    mov [r8 + 12], r9d
    pop rcx
.fn:
    inc ecx
    jmp .f
.fd:
    mov rax, rbx
    pop rbx
    mov ecx, [rbx + M_NF]       ; durata: anche dall'ultimo fotogramma
    dec ecx
    shl rcx, 4
    mov ecx, [rax + rcx + 12]
    cmp ecx, [rbx + M_DUR]
    jbe .d
    mov [rbx + M_DUR], ecx
.d:
    lea rdi, [mv_ctx]
    call mp4_close
    ; prova: il primo campione
    mov rdi, [rbx + M_HAVCC]
    mov esi, [rbx + M_HAVCL]
    call hv_open
    mov qword [hv_owner], 0
    test eax, eax
    jnz .bad
    mov rax, [rbx + M_FR]
    mov rdi, [rax]
    test rdi, rdi
    jz .bad
    mov esi, [rax + 8]
    call hv_dec_chk
    test eax, eax
    jnz .bad
    clc
    jmp .r
.bad:
    mov dword [rbx + M_NF], 0
    mov dword [rbx + M_VCODEC], 0
    stc
    jmp .r
.no:
    lea rdi, [mv_ctx]
    call mp4_close
.no0:
    stc
.r:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    ret

; video_show: rbx = elemento della tabella, edi = tempo in ms -> eax = 1 se c'e' un fotogramma nuovo
video_show:
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov r12, [rbx + M_FR]
    mov r13d, [rbx + M_NF]
    xor r14d, r14d              ; t = ultimo fotogramma con tempo <= ms
    mov ecx, 1
.ft:
    cmp ecx, r13d
    jae .ftd
    mov eax, ecx
    shl eax, 4
    cmp edi, [r12 + rax + 12]
    jl .ftd
    mov r14d, ecx
    inc ecx
    jmp .ft
.ftd:
    mov r15d, -1                ; da dove si riparte (-1 = da un fotogramma chiave)
    cmp [v_owner], rbx
    jne .key
    mov eax, [rbx + M_CUR]
    test eax, eax
    js .key
    cmp eax, r14d
    je .none                    ; gia' mostrato
    jg .key                     ; indietro
    lea r15d, [rax + 1]
.key:
    mov ebp, r14d               ; ultimo fotogramma chiave <= t
.kl:
    test ebp, ebp
    jz .kd
    mov eax, ebp
    shl eax, 4
    cmp dword [rbx + M_VCODEC], 9
    je .k9
    cmp dword [rbx + M_VCODEC], 264
    je .k264
    mov rax, [r12 + rax]
    test byte [rax], 1
    jz .kd
    dec ebp
    jmp .kl
.k264:
    mov rdi, [r12 + rax]
    mov esi, [r12 + rax + 8]
    call hv_key
    test eax, eax
    jnz .kd
    dec ebp
    jmp .kl
.k9:
    mov rdi, [r12 + rax]
    mov esi, [r12 + rax + 8]
    call vp9_is_key
    test eax, eax
    jnz .kd
    dec ebp
    jmp .kl
.kd:
    test r15d, r15d
    js .from
    cmp ebp, r15d
    jle .go
.from:
    mov r15d, ebp
.go:
    mov [v_owner], rbx
    cmp dword [rbx + M_VCODEC], 264
    jne .go0
    cmp [hv_owner], rbx         ; H.264: un decodificatore solo, aperto con l'avcC dell'elemento
    je .gh
    mov rdi, [rbx + M_HAVCC]
    mov esi, [rbx + M_HAVCL]
    call hv_open
    test eax, eax
    jnz .derr
    mov [hv_owner], rbx
    mov r15d, ebp
.gh:
    cmp r15d, ebp
    jne .go1
    call hv_reset
    jmp .go1
.go0:
    cmp dword [rbx + M_VCODEC], 9
    jne .go1
    cmp r15d, ebp               ; VP9: si riparte da un fotogramma chiave
    jne .go1
    call vp9_reset
.go1:
    xor ebp, ebp                ; mostrato almeno uno?
.dl:
    cmp r15d, r14d
    jg .dd
    mov eax, r15d
    shl eax, 4
    mov rdi, [r12 + rax]
    mov esi, [r12 + rax + 8]
    cmp dword [rbx + M_VCODEC], 9
    je .d9
    cmp dword [rbx + M_VCODEC], 264
    je .d264
    call vp8_decode
    test eax, eax
    jnz .derr
    mov [rbx + M_CUR], r15d
    or ebp, [vp8_shown]
    inc r15d
    jmp .dl
.d9:
    xor edx, edx
    call vp9_decode_chunk
    test eax, eax
    jnz .derr
    mov [rbx + M_CUR], r15d
    lea rdi, [vs_planes]
    call vp9_planes
    mov [vs_have9], eax
    or ebp, eax
    inc r15d
    jmp .dl
.d264:                          ; la figura uscita e' gia' copiata (vs_planes resta valido)
    call hv_dec
    mov [rbx + M_CUR], r15d
    lea rdi, [vs_planes]
    call hv_planes
    or ebp, eax
    inc r15d
    jmp .dl
.derr:
    mov qword [v_owner], 0      ; stato incerto: la prossima volta si riparte da un chiave
.dd:
    test ebp, ebp
    jz .none
    cmp dword [rbx + M_VCODEC], 264
    je .y8
    cmp dword [rbx + M_VCODEC], 9
    je .y9
    mov rax, [vp8_y]                ; piani di VP8
    mov [vs_planes], rax
    mov rax, [vp8_u]
    mov [vs_planes + 8], rax
    mov rax, [vp8_v]
    mov [vs_planes + 16], rax
    mov rax, [vp8_ys]
    mov [vs_planes + 24], rax
    mov rax, [vp8_uvs]
    mov [vs_planes + 32], rax
    mov eax, [vp8_w]
    mov [vs_planes + 40], rax
    mov eax, [vp8_h]
    mov [vs_planes + 48], rax
    jmp .y8
.y9:
    cmp dword [vs_have9], 0         ; l'ultimo pacchetto puo' non mostrare nulla
    je .none
.y8:
    call fit_pix
    call yuv2rgb
    mov byte [media_redraw], 1
    mov eax, 1
    jmp .out
.none:
    xor eax, eax
.out:
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    ret

; fit_pix: rbx = elemento: il fotogramma decodificato ha cambiato misure (YouTube passa da 240p a
; 144p e indietro): il buffer ARGB si adegua (piu' grande se serve) e il riquadro si reimpagina
fit_pix:
    mov eax, [vs_planes + 40]
    mov ecx, [vs_planes + 48]
    test eax, eax
    jz .r
    test ecx, ecx
    jz .r
    cmp eax, 4096
    ja .r
    cmp ecx, 4096
    ja .r
    cmp eax, [rbx + M_VW]
    jne .ch
    cmp ecx, [rbx + M_VH]
    je .r
.ch:
    mov [rbx + M_VW], eax
    mov [rbx + M_VH], ecx
    imul eax, ecx
    cmp eax, [rbx + M_PCAP]
    jbe .ok
    push rax
    lea rdi, [rax * 4]
    call palloc
    mov [rbx + M_PIX], rax
    pop rax
    mov [rbx + M_PCAP], eax
.ok:
    mov byte [dom_dirty], 1
.r:
    ret

; yuv2rgb: rbx = elemento: il fotogramma del decodificatore in M_PIX (BT.601, gamma ridotta)
yuv2rgb:
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov r12d, [rbx + M_VW]
    cmp r12d, [vs_planes + 40]
    jbe .w
    mov r12d, [vs_planes + 40]
.w:
    mov r13d, [rbx + M_VH]
    cmp r13d, [vs_planes + 48]
    jbe .h
    mov r13d, [vs_planes + 48]
.h:
    xor r14d, r14d              ; riga
.row:
    cmp r14d, r13d
    jae .done
    mov eax, r14d
    imul eax, [rbx + M_VW]
    mov rdi, [rbx + M_PIX]
    lea rdi, [rdi + rax * 4]
    mov eax, r14d
    imul rax, [vs_planes + 24]
    mov rsi, [vs_planes]
    add rsi, rax
    mov eax, r14d
    shr eax, 1
    imul rax, [vs_planes + 32]
    mov r8, [vs_planes + 8]
    add r8, rax
    mov r9, [vs_planes + 16]
    add r9, rax
    xor ecx, ecx
.px:
    cmp ecx, r12d
    jae .rn
    movzx eax, byte [rsi + rcx]
    sub eax, 16
    imul eax, eax, 298
    add eax, 128                ; c
    mov edx, ecx
    shr edx, 1
    movzx r10d, byte [r8 + rdx]
    sub r10d, 128               ; d (U)
    movzx r11d, byte [r9 + rdx]
    sub r11d, 128               ; e (V)
    imul edx, r11d, 409
    add edx, eax
    sar edx, 8
    CLAMPB edx
    mov ebp, edx
    shl ebp, 16                 ; R
    imul edx, r10d, -100
    imul r15d, r11d, -208
    add edx, r15d
    add edx, eax
    sar edx, 8
    CLAMPB edx
    shl edx, 8
    or ebp, edx                 ; G
    imul edx, r10d, 516
    add edx, eax
    sar edx, 8
    CLAMPB edx
    or ebp, edx                 ; B
    or ebp, 0xFF000000
    mov [rdi + rcx * 4], ebp
    inc ecx
    jmp .px
.rn:
    inc r14d
    jmp .row
.done:
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    ret

; __videoFrame(id, ms)
nat_video_frame:
    push rbx
    push r12
    mov r12, rsi
    cmp rdx, 2
    jb .no
    mov rdi, [rsi]
    call entry
    jc .no
    cmp dword [rbx + M_ISV], 0
    je .no
    cmp dword [rbx + M_ISMSE], 0
    je .vf
    call mse_sync
    cmp dword [rbx + M_NF], 0
    je .no
.vf:
    mov rdi, [r12 + 8]
    call arg_int
    mov edi, eax
    call video_show
    test eax, eax
    jz .no
    mov rax, V_TRUE
    jmp .r
.no:
    mov rax, V_FALSE
.r:
    pop r12
    pop rbx
    ret

; media_video: rdi = nodo -> rax = pixel, edx = larghezza, ecx = altezza (rax = 0 se non c'e')
media_video:
    xor eax, eax
    xor ecx, ecx
    lea rdx, [m_tab]
.l:
    cmp ecx, [m_n]
    jae .no
    cmp dword [rdx + M_ISV], 0
    je .n
    cmp [rdx + M_NODE], rdi
    jne .n
    mov rax, [rdx + M_PIX]
    mov ecx, [rdx + M_VH]
    mov edx, [rdx + M_VW]
    ret
.n:
    add rdx, M_SIZE
    inc ecx
    jmp .l
.no:
    xor eax, eax
    ret

; __mediaInfo(id, k)
nat_media_info:
    push rbx
    push r12
    mov r12, rsi
    cmp rdx, 2
    jb .nan
    mov rdi, [rsi]
    call entry
    jc .nan
    mov rdi, [r12 + 8]
    call arg_int
    cmp eax, 6
    je .isv
    cmp eax, 3
    jne .i1
    cmp dword [rbx + M_ANF], 0
    jne .vdur
    cmp dword [rbx + M_ACODEC], 0   ; MP3, Ogg, AAC: durata calcolata all'apertura
    jne .vdur
.i1:
    cmp dword [rbx + M_ISV], 0
    je .audio
    cmp eax, 3
    je .vdur
    cmp eax, 4
    je .vw
    cmp eax, 5
    jne .nan
    mov eax, [rbx + M_VH]
    RETNUM
    jmp .out
.vw:
    mov eax, [rbx + M_VW]
    RETNUM
    jmp .out
.vdur:
    cvtsi2sd xmm0, dword [rbx + M_DUR]
    mov eax, 1000
    cvtsi2sd xmm1, eax
    divsd xmm0, xmm1
    movq rax, xmm0
    jmp .out
.isv:
    mov eax, [rbx + M_ISV]
    RETNUM
    jmp .out
.audio:
    cmp eax, 3
    je .dur
    cmp eax, 2
    ja .nan
    mov eax, [rbx + M_CH + rax * 4]
    RETNUM
    jmp .out
.dur:                           ; byte / (frequenza * canali * bit/8)
    mov eax, [rbx + M_RATE]
    imul eax, [rbx + M_CH]
    imul eax, [rbx + M_BITS]
    shr eax, 3
    test eax, eax
    jz .nan
    cvtsi2sd xmm1, rax
    mov rax, [rbx + M_LEN]
    cvtsi2sd xmm0, rax
    divsd xmm0, xmm1
    movq rax, xmm0
    jmp .out
.nan:
    mov rax, 0x7FF8000000000000
.out:
    pop r12
    pop rbx
    ret

; stop_entry: rdi = elemento: il figlio si ferma, la coda della scheda si svuota
stop_entry:
    push rbx
    mov rbx, rdi
    mov edi, [rbx + M_FD]       ; pompa MSE: si svuota la coda e si chiude
    test edi, edi
    jz .nf
    mov esi, 0x5000
    xor edx, edx
    SYS 16
    mov edi, [rbx + M_FD]
    SYS 3
    mov dword [rbx + M_FD], 0
.nf:
    mov edi, [rbx + M_PID]
    test edi, edi
    jz .r
    mov esi, 9                  ; SIGKILL
    SYS 62
    mov edi, [rbx + M_PID]
    xor esi, esi
    xor edx, edx
    xor r10d, r10d
    SYS 61
    mov dword [rbx + M_PID], 0
    lea rdi, [dsp_path]         ; cio' che era gia' in coda smette subito (SNDCTL_DSP_RESET)
    mov esi, 1
    xor edx, edx
    SYS 2
    test eax, eax
    js .r
    push rax
    mov edi, eax
    mov esi, 0x5000
    xor edx, edx
    SYS 16
    pop rdi
    SYS 3
.r:
    pop rbx
    ret

nat_media_stop:
    push rbx
    test rdx, rdx
    jz .r
    mov rdi, [rsi]
    call entry
    jc .r
    mov rdi, rbx
    call stop_entry
.r:
    mov rax, V_UNDEF
    pop rbx
    ret

; __mediaDone(id) -> true se nessun figlio sta suonando
nat_media_done:
    push rbx
    test rdx, rdx
    jz .yes
    mov rdi, [rsi]
    call entry
    jc .yes
    mov edi, [rbx + M_PID]
    test edi, edi
    jz .yes
    xor esi, esi
    mov edx, 1                  ; WNOHANG
    xor r10d, r10d
    SYS 61
    test eax, eax
    jz .no                      ; ancora vivo
    mov dword [rbx + M_PID], 0
.yes:
    mov rax, V_TRUE
    pop rbx
    ret
.no:
    mov rax, V_FALSE
    pop rbx
    ret

; __mediaPlay(id, ms)
nat_media_play:
    push rbx
    push r12
    push r13
    mov r12, rsi
    cmp rdx, 1
    jb .no
    mov rdi, [rsi]
    call entry
    jc .no
    cmp dword [rbx + M_ISMSE], 0
    jne .mse
    cmp dword [rbx + M_ACODEC], 0   ; MP3, Ogg
    jne .afile
    cmp dword [rbx + M_ANF], 0  ; audio Opus del WebM
    jne .opus
    cmp dword [rbx + M_ISV], 0  ; video senza audio: parte subito
    jne .vyes
    mov rdi, rbx
    call stop_entry
    xor r13d, r13d              ; da dove (byte)
    mov rdi, [r12 + 8]
    call arg_int
    test rax, rax
    jle .from
    mov ecx, [rbx + M_RATE]     ; ms * frequenza / 1000 frame
    imul rax, rcx
    xor edx, edx
    mov ecx, 1000
    div rcx
    mov ecx, [rbx + M_CH]
    imul ecx, [rbx + M_BITS]
    shr ecx, 3
    imul rax, rcx
    mov r13, rax
    cmp r13, [rbx + M_LEN]
    jae .no
.from:
    SYS 57                      ; fork
    test eax, eax
    js .no
    jz .child
    mov [rbx + M_PID], eax
.vyes:
    mov rax, V_TRUE
    jmp .out
.no:
    mov rax, V_FALSE
.out:
    pop r13
    pop r12
    pop rbx
    ret
.child:                         ; --- nel figlio: /dev/dsp, formato, e via
    lea rdi, [dsp_path]
    mov esi, 1                  ; O_WRONLY
    xor edx, edx
    SYS 2
    test eax, eax
    js .exit
    mov r12d, eax
    mov eax, 0x10               ; AFMT_S16_LE
    cmp dword [rbx + M_BITS], 8
    jne .f
    mov eax, 0x08               ; AFMT_U8
.f:
    mov [m_ints], eax
    mov edi, r12d
    mov esi, 0xC0045005         ; SNDCTL_DSP_SETFMT
    lea rdx, [m_ints]
    SYS 16
    mov eax, [rbx + M_CH]
    mov [m_ints], eax
    mov edi, r12d
    mov esi, 0xC0045006         ; SNDCTL_DSP_CHANNELS
    lea rdx, [m_ints]
    SYS 16
    mov eax, [rbx + M_RATE]
    mov [m_ints], eax
    mov edi, r12d
    mov esi, 0xC0045002         ; SNDCTL_DSP_SPEED
    lea rdx, [m_ints]
    SYS 16
    mov rsi, [rbx + M_DATA]
    add rsi, r13
    mov rdx, [rbx + M_LEN]
    sub rdx, r13
.w:
    test rdx, rdx
    jle .sync
    mov rcx, rdx
    cmp rcx, 16384
    jbe .w1
    mov ecx, 16384
.w1:
    push rsi
    push rdx
    mov edi, r12d
    mov rdx, rcx
    SYS 1
    pop rdx
    pop rsi
    test rax, rax
    jle .sync
    add rsi, rax
    sub rdx, rax
    jmp .w
.sync:
    mov edi, r12d               ; aspetta che la scheda abbia suonato tutto
    mov esi, 0x5001             ; SNDCTL_DSP_SYNC
    xor edx, edx
    SYS 16
.exit:
    xor edi, edi
    SYS 231

; --- WebM con audio Opus: il figlio decodifica i pacchetti e suona (16 bit, stereo, 48 kHz)
.opus:
    mov rdi, rbx
    call stop_entry
    mov rdi, [r12 + 8]
    call arg_int
    test eax, eax
    jns .o0
    xor eax, eax
.o0:
    mov r13d, eax               ; da dove (ms)
    SYS 57
    test eax, eax
    js .no
    jz .ochild
    mov [rbx + M_PID], eax
    mov rax, V_TRUE
    jmp .out
.ochild:
    call dsp_open
    js .exit
    mov r12d, eax
    lea rdi, [opus_state]
    mov esi, 48000
    mov edx, 2
    call opus_decoder_init
    test eax, eax
    jnz .exit
    ; primo pacchetto: 80 ms prima del punto chiesto (il decodificatore ha bisogno di "scaldarsi")
    mov r14, [rbx + M_AFR]
    mov eax, r13d
    sub eax, 80
    xor r15d, r15d              ; indice
.of:
    cmp r15d, [rbx + M_ANF]
    jae .exit
    mov ecx, r15d
    shl ecx, 4
    cmp [r14 + rcx + 12], eax
    jge .ofd
    inc r15d
    jmp .of
.ofd:
    test r15d, r15d             ; campioni da scartare
    jnz .od1
    mov ebp, r13d
    imul ebp, 48
    add ebp, [rbx + M_PRESKIP]
    jmp .ol
.od1:
    mov ecx, r15d
    shl ecx, 4
    mov ebp, r13d
    sub ebp, [r14 + rcx + 12]
    imul ebp, 48
    test ebp, ebp
    jns .ol
    xor ebp, ebp
.ol:
    cmp r15d, [rbx + M_ANF]
    jae .sync
    mov ecx, r15d
    shl ecx, 4
    lea rdi, [opus_state]
    mov rsi, [r14 + rcx]
    mov edx, [r14 + rcx + 8]
    lea rcx, [m_pcm]
    mov r8d, 5760
    xor r9d, r9d
    call opus_decode
    inc r15d
    test eax, eax
    jle .ol
    lea rsi, [m_pcm]
    mov edx, eax
    cmp ebp, edx
    jb .ow0
    sub ebp, edx
    jmp .ol
.ow0:
    sub edx, ebp
    lea rsi, [rsi + rbp * 4]
    xor ebp, ebp
    shl edx, 2
.ow:
    test edx, edx
    jle .ol
    push rsi
    push rdx
    mov edi, r12d
    SYS 1
    pop rdx
    pop rsi
    test rax, rax
    jle .exit
    add rsi, rax
    sub edx, eax
    jmp .ow

.afile:                         ; MP3 e Ogg: il figlio decodifica e suona
    mov rdi, rbx
    call stop_entry
    mov rdi, [r12 + 8]
    call arg_int
    test eax, eax
    jns .af0
    xor eax, eax
.af0:
    mov r13d, eax
    SYS 57
    test eax, eax
    js .no
    jz .afchild
    mov [rbx + M_PID], eax
    mov rax, V_TRUE
    jmp .out
.afchild:
    call dsp_open
    js .exit
    mov r12d, eax
    call astream
    jmp .sync

.mse:                           ; MediaSource: niente processo figlio, la pompa la chiama il JS
    mov rdi, [r12 + 8]
    call arg_int
    test eax, eax
    jns .ms1
    xor eax, eax
.ms1:
    mov r13d, eax
    call mse_play
    mov rax, V_TRUE
    jmp .out

; dsp_open: rbx = elemento: /dev/dsp in 16 bit con i canali e la frequenza dell'elemento
;   -> eax = fd (SF se non si apre)
dsp_open:
    push r12
    lea rdi, [dsp_path]
    mov esi, 1
    xor edx, edx
    SYS 2
    test eax, eax
    js .r
    mov r12d, eax
    mov dword [m_ints], 0x10    ; AFMT_S16_LE
    mov edi, r12d
    mov esi, 0xC0045005
    lea rdx, [m_ints]
    SYS 16
    mov eax, [rbx + M_CH]
    mov [m_ints], eax
    mov edi, r12d
    mov esi, 0xC0045006
    lea rdx, [m_ints]
    SYS 16
    mov eax, [rbx + M_RATE]
    mov [m_ints], eax
    mov edi, r12d
    mov esi, 0xC0045002
    lea rdx, [m_ints]
    SYS 16
    mov eax, r12d
    test eax, eax
.r:
    pop r12
    ret

; =============================================================================
;  Audio da file: MP3 e Ogg (Opus, Vorbis)
; =============================================================================
; audio_probe: rbx = elemento, rdi = file, rsi = byte -> CF se non e' MP3 ne' Ogg
audio_probe:
    push r12
    push r13
    push r14
    mov r12, rdi
    mov r13, rsi
    mov rdi, rbx
    mov ecx, M_SIZE
    xor eax, eax
    rep stosb
    cmp r13, 8
    jb .no
    mov [rbx + M_DATA], r12
    mov [rbx + M_LEN], r13
    mov dword [rbx + M_BITS], 16
    cmp dword [r12], 'OggS'
    je .ogg
    call aac_probe                  ; AAC: ADTS o MP4
    jnc .dur
    cmp dword [r12 + 4], 'ftyp'     ; un MP4 senza AAC: niente
    je .no
    mov [rbx + M_DATA], r12
    mov rdi, r12                ; MP3
    mov rsi, r13
    xor edx, edx
    call mp3_scan
    test eax, eax
    jz .no
    mov [rbx + M_ANF], eax
    mov edi, eax
    shl rdi, 4
    call palloc
    mov [rbx + M_AFR], rax
    mov rdi, r12
    mov rsi, r13
    mov rdx, rax
    call mp3_scan
    mov dword [rbx + M_ACODEC], 1
    mov eax, [mp3_ch]
    mov [rbx + M_CH], eax
    mov eax, [mp3_hz]
    mov [rbx + M_RATE], eax
    mov eax, [mp3_spf]
    mov [rbx + M_SPF], eax
    mov eax, [mp3_skip]
    mov [rbx + M_PRESKIP], eax
    mov rcx, [mp3_total]
    add eax, ecx
    mov [rbx + M_END], eax
    jmp .dur
.ogg:
    mov rdi, r12
    mov rsi, r13
    xor edx, edx
    xor ecx, ecx
    call ogg_scan
    test eax, eax
    jz .no
    mov r14d, eax
    mov ecx, [ogg_codec]
    test ecx, ecx
    jz .no
    cmp ecx, 2
    jne .og1
    cmp byte [vorbis_ok], 0     ; Vorbis solo se il decodificatore c'e'
    je .no
.og1:
    mov [rbx + M_ANF], r14d
    mov edi, r14d
    shl rdi, 4
    call palloc
    mov [rbx + M_AFR], rax
    mov rdi, [ogg_join]
    add rdi, 16
    call palloc
    mov rcx, rax
    mov rdi, r12
    mov rsi, r13
    mov rdx, [rbx + M_AFR]
    call ogg_scan
    cmp dword [ogg_codec], 2
    jne .og2
    mov edi, 48                 ; Vorbis: le intestazioni restano con l'elemento
    call palloc
    mov [rbx + M_FR], rax
    lea rsi, [ogg_hdr]
    mov rdi, rax
    mov ecx, 6
    rep movsq
.og2:
    mov eax, [ogg_codec]
    inc eax                     ; 2 Opus, 3 Vorbis
    mov [rbx + M_ACODEC], eax
    mov eax, [ogg_preskip]
    mov [rbx + M_PRESKIP], eax
    mov rax, [ogg_end]
    mov [rbx + M_END], eax
    cmp dword [rbx + M_ACODEC], 2
    jne .vb
    mov dword [rbx + M_CH], 2   ; Opus: sempre stereo a 48 kHz
    mov dword [rbx + M_RATE], 48000
    jmp .dur
.vb:
    mov eax, [ogg_ch]
    cmp eax, 1
    jb .no
    cmp eax, 2
    jbe .vc
    mov eax, 2                  ; piu' di 2 canali: si suonano i primi due
.vc:
    mov [rbx + M_CH], eax
    mov eax, [ogg_rate]
    cmp eax, 8000
    jb .no
    cmp eax, 48000
    ja .no
    mov [rbx + M_RATE], eax
.dur:                           ; durata in ms: (fine - inizio) / frequenza
    mov eax, [rbx + M_END]
    sub eax, [rbx + M_PRESKIP]
    jns .d1
    xor eax, eax
.d1:
    mov ecx, 1000
    mul rcx
    mov ecx, [rbx + M_RATE]
    div rcx
    mov [rbx + M_DUR], eax
    clc
    jmp .r
.no:
    mov qword [rbx + M_DATA], 0
    stc
.r:
    pop r14
    pop r13
    pop r12
    ret

; astream: rbx = elemento (M_ACODEC != 0), r12d = fd, r13d = da dove (ms): decodifica e scrive fino alla fine
astream:
    push rbp
    push r14
    push r15
    sub rsp, 32                 ; [rsp] T (primo campione da suonare), +4 fine, +8 posizione, +12 campioni
    mov eax, r13d
    mov ecx, [rbx + M_RATE]
    imul rax, rcx
    xor edx, edx
    mov ecx, 1000
    div rcx
    add eax, [rbx + M_PRESKIP]
    mov [rsp], eax
    mov eax, [rbx + M_END]
    test eax, eax
    jg .e0
    mov eax, 0x7FFFFFFF
.e0:
    mov [rsp + 4], eax
    mov r14, [rbx + M_AFR]
    cmp dword [rbx + M_ACODEC], 4
    je .aac
    cmp dword [rbx + M_ACODEC], 1
    jne .og
    mov eax, [rsp]              ; MP3: due fotogrammi prima (riserva di bit, sovrapposizioni)
    xor edx, edx
    div dword [rbx + M_SPF]
    sub eax, 2
    jns .m0
    xor eax, eax
.m0:
    mov r15d, eax
    imul eax, [rbx + M_SPF]
    mov [rsp + 8], eax
    call mp3_reset
    jmp .loop
.og:                            ; Ogg: l'ultimo pacchetto con posizione nota prima del punto
    mov ecx, [rsp]
    cmp dword [rbx + M_ACODEC], 2
    jne .o1
    sub ecx, 3840               ; Opus: 80 ms per "scaldare" il decodificatore
.o1:
    xor r15d, r15d
    xor eax, eax
    xor edx, edx
.f:
    cmp edx, [rbx + M_ANF]
    jae .fd
    mov r8d, edx
    shl r8, 4
    mov r9d, [r14 + r8 + 12]
    cmp r9d, -1
    je .fn
    cmp r9d, ecx
    jg .fd
    mov r15d, edx
    mov eax, r9d
.fn:
    inc edx
    jmp .f
.fd:
    mov [rsp + 8], eax
    cmp dword [rbx + M_ACODEC], 3
    je .vi
    lea rdi, [opus_state]
    mov esi, 48000
    mov edx, 2
    call opus_decoder_init
    jmp .loop
.vi:
    mov rdi, [rbx + M_FR]       ; le tre intestazioni
    call vorbis_start
    test eax, eax
    jnz .done
    test r15d, r15d             ; il primo pacchetto non da' campioni: si decodifica
    jz .loop                    ; anche quello prima, cosi' il pacchetto scelto esce intero
    lea eax, [r15 - 1]
    shl rax, 4
    mov rdi, [r14 + rax]
    mov esi, [r14 + rax + 8]
    lea rdx, [a_pcm]
    mov ecx, 8192
    call vorbis_packet
    jmp .loop
.aac:                           ; AAC: due pacchetti prima (sovrapposizione, SBR)
    mov eax, [rsp]
    xor edx, edx
    div dword [rbx + M_SPF]
    sub eax, 2
    jns .c0
    xor eax, eax
.c0:
    mov r15d, eax
    imul eax, [rbx + M_SPF]
    mov [rsp + 8], eax
    mov rdi, [rbx + M_DATA]
    mov rsi, [rbx + M_LEN]
    call aac_stream_open
    test eax, eax
    jnz .done
    mov edi, r15d
    call aac_stream_seek
    test eax, eax
    jnz .done
.loop:
    cmp dword [rbx + M_ACODEC], 4
    je .daac
    cmp r15d, [rbx + M_ANF]
    jae .done
    mov eax, r15d
    shl rax, 4
    mov rdi, [r14 + rax]
    mov esi, [r14 + rax + 8]
    inc r15d
    cmp dword [rbx + M_ACODEC], 2
    je .dop
    ja .dvb
    lea rdx, [a_pcm]
    call mp3_frame
    test eax, eax
    jnz .got
    mov eax, [rbx + M_SPF]      ; fotogramma rotto: silenzio della stessa durata
    mov ecx, eax
    imul ecx, [rbx + M_CH]
    lea rdi, [a_pcm]
    push rax
    xor eax, eax
    rep stosw
    pop rax
    mov ecx, [rbx + M_CH]
    jmp .got
.daac:
    lea rdi, [a_pcm]
    call aac_stream_frame
    cmp eax, -2
    je .done
    cmp eax, -1
    jne .da1
    mov eax, [rbx + M_SPF]          ; pacchetto rotto: silenzio
    test dword [rbx + M_AACF], 1
    jz .da0
    add eax, eax
.da0:
    mov ecx, eax
    add ecx, ecx
    lea rdi, [a_pcm]
    push rax
    xor eax, eax
    rep stosw
    pop rax
    mov ecx, 2
.da1:
    test eax, eax
    jz .loop
    call aac_pcm                    ; piu' di 2 canali -> stereo; 96 kHz -> 48 kHz
    jmp .got
.dvb:
    lea rdx, [a_pcm]
    mov ecx, 8192
    call vorbis_packet
    test eax, eax
    jle .loop
    jmp .got
.dop:
    mov rdx, rsi
    mov rsi, rdi
    lea rdi, [opus_state]
    lea rcx, [a_pcm]
    mov r8d, 5760
    xor r9d, r9d
    call opus_decode
    test eax, eax
    jle .loop
    mov ecx, 2
.got:
    mov [rsp + 12], eax
    cmp ecx, [rbx + M_CH]
    je .seg
    call chconv
.seg:
    mov eax, [rsp + 8]          ; a = max(pos, T)
    cmp eax, [rsp]
    jge .a1
    mov eax, [rsp]
.a1:
    mov edx, [rsp + 8]          ; b = min(pos + n, fine)
    add edx, [rsp + 12]
    cmp edx, [rsp + 4]
    jle .b1
    mov edx, [rsp + 4]
.b1:
    cmp edx, eax
    jle .nw
    sub edx, eax
    sub eax, [rsp + 8]
    imul eax, [rbx + M_CH]
    imul edx, [rbx + M_CH]
    add eax, eax
    add edx, edx
    lea rsi, [a_pcm]
    add rsi, rax
.wr:
    test edx, edx
    jle .nw
    push rsi
    push rdx
    mov edi, r12d
    SYS 1
    pop rdx
    pop rsi
    test rax, rax
    jle .done
    add rsi, rax
    sub edx, eax
    jmp .wr
.nw:
    mov eax, [rsp + 12]
    add [rsp + 8], eax
    mov eax, [rsp + 8]
    cmp eax, [rsp + 4]
    jl .loop
.done:
    add rsp, 32
    pop r15
    pop r14
    pop rbp
    ret

; aac_probe: rbx = elemento (azzerato), r12 = file, r13 = byte -> CF se non e' AAC
;   Apre il flusso, decodifica i primi pacchetti per sapere canali, frequenza e campioni
;   per pacchetto, conta i pacchetti e calcola "priming" e fine (in campioni d'uscita).
aac_probe:
    push rbp
    push r14
    push r15
    sub rsp, 24
    mov rdi, r12
    mov rsi, r13
    call aac_stream_open
    test eax, eax
    jnz .no
    mov [rsp], ecx                  ; priming (scala della traccia)
    mov [rsp + 4], edx              ; scala (0 = ADTS)
    xor ebp, ebp
.f: lea rdi, [a_pcm]
    call aac_stream_frame
    cmp eax, -2
    je .no
    test eax, eax
    jg .got
    inc ebp
    cmp ebp, 8
    jb .f
    jmp .no
.got:
    mov [rbx + M_SPF], eax
    cmp edx, 8000
    jb .no
    cmp edx, 96000
    ja .no
    mov r14d, edx                   ; frequenza del decodificatore
    cmp edx, 48000
    jbe .r1
    or dword [rbx + M_AACF], 1
    shr edx, 1
    shr dword [rbx + M_SPF], 1
.r1:
    mov [rbx + M_RATE], edx
    cmp ecx, 1
    jb .no
    cmp ecx, 2
    jbe .c1
    mov ecx, 2
.c1:
    mov [rbx + M_CH], ecx
    call aac_stream_count
    imul eax, [rbx + M_SPF]
    mov [rbx + M_END], eax
    mov eax, [rsp]                  ; priming * frequenza d'uscita / scala
    mov ecx, [rsp + 4]
    test ecx, ecx
    jz .p
    mov edx, [rbx + M_RATE]
    imul rax, rdx
    xor edx, edx
    div rcx
.p: mov [rbx + M_PRESKIP], eax
    mov dword [rbx + M_ACODEC], 4
    clc
    jmp .r
.no:
    stc
.r: lea rsp, [rsp + 24]             ; senza toccare CF
    pop r15
    pop r14
    pop rbp
    ret

; aac_pcm: eax = campioni per canale in a_pcm, ecx = canali -> eax, ecx = 1 o 2 canali
;   Piu' di due canali (ordine di FFmpeg: FL FR FC LFE BL BR ...): L = FL + 0,707 FC +
;   0,707 BL, R = FR + 0,707 FC + 0,707 BR, normalizzati (niente saturazione); l'LFE
;   si lascia. Con M_AACF bit 0 la frequenza si dimezza (media di due campioni).
aac_pcm:
    push rbp
    push r12
    push r13
    cmp ecx, 2
    jbe .half
    mov r12d, 3                     ; surround sinistro e destro
    mov r13d, 4
    cmp ecx, 4
    jne .s1
    mov r13d, 3                     ; 4 canali: centro posteriore
.s1:
    cmp ecx, 6
    jb .s2
    mov r12d, 4
    mov r13d, 5
.s2:
    mov ebp, 2472                   ; 1024 + 724 + 724
    cmp ecx, 3
    jne .s3
    mov ebp, 1748
.s3:
    lea rdi, [a_pcm]
    xor r8d, r8d                    ; campione
.l: cmp r8d, eax
    jae .ld
    mov r9d, r8d
    imul r9d, ecx
    lea r9, [rdi + r9 * 2]          ; fotogramma di ingresso
    movsx r10d, word [r9 + 4]       ; centro
    imul r10d, 724
    push rax
    movsx eax, word [r9]
    shl eax, 10
    add eax, r10d
    cmp ecx, 3
    je .l1
    movsx edx, word [r9 + r12 * 2]
    imul edx, 724
    add eax, edx
.l1:
    cdq
    idiv ebp
    mov r11d, eax                   ; sinistro
    movsx eax, word [r9 + 2]
    shl eax, 10
    add eax, r10d
    cmp ecx, 3
    je .l2
    movsx edx, word [r9 + r13 * 2]
    imul edx, 724
    add eax, edx
.l2:
    cdq
    idiv ebp
    mov [rdi + r8 * 4], r11w
    mov [rdi + r8 * 4 + 2], ax
    pop rax
    inc r8d
    jmp .l
.ld:
    mov ecx, 2
.half:
    test dword [rbx + M_AACF], 1
    jz .r
    shr eax, 1                      ; meta' dei campioni: media di coppie
    lea rdi, [a_pcm]
    xor r8d, r8d
.h: cmp r8d, eax
    jae .r
    cmp ecx, 1
    je .hm
    lea r9d, [r8 * 2]
    movsx edx, word [rdi + r9 * 4]
    movsx r10d, word [rdi + r9 * 4 + 4]
    add edx, r10d
    sar edx, 1
    mov [rdi + r8 * 4], dx
    movsx edx, word [rdi + r9 * 4 + 2]
    movsx r10d, word [rdi + r9 * 4 + 6]
    add edx, r10d
    sar edx, 1
    mov [rdi + r8 * 4 + 2], dx
    inc r8d
    jmp .h
.hm:
    lea r9d, [r8 * 2]
    movsx edx, word [rdi + r9 * 2]
    movsx r10d, word [rdi + r9 * 2 + 2]
    add edx, r10d
    sar edx, 1
    mov [rdi + r8 * 2], dx
    inc r8d
    jmp .h
.r: pop r13
    pop r12
    pop rbp
    ret

; chconv: eax = campioni per canale in a_pcm, ecx = canali -> nei canali dell'elemento (1 o 2)
chconv:
    lea rdi, [a_pcm]
    cmp ecx, 1
    jne .tomono
    mov ecx, eax                ; mono -> stereo, dal fondo
.m:
    dec ecx
    js .r
    movzx edx, word [rdi + rcx * 2]
    mov [rdi + rcx * 4], dx
    mov [rdi + rcx * 4 + 2], dx
    jmp .m
.tomono:
    xor ecx, ecx
.s:
    cmp ecx, eax
    jae .r
    movsx edx, word [rdi + rcx * 4]
    movsx esi, word [rdi + rcx * 4 + 2]
    add edx, esi
    sar edx, 1
    mov [rdi + rcx * 2], dx
    inc ecx
    jmp .s
.r:
    ret

; media_pcm(rdi = file, rsi = byte) -> eax = codice d'uscita: girino --pcm FILE scrive sull'uscita
;   standard il PCM s16le che suonerebbe <audio> (MP3, Ogg, AAC), dal punto chiesto alla fine (prove)
media_pcm:                      ; rdi = file, rsi = byte, edx = da dove (ms)
    push rbx
    push r12
    push r13
    push r15
    mov r15d, edx
    lea rbx, [m_tab]
    call audio_probe
    mov eax, 3
    jc .r
    mov r12d, 1
    mov r13d, r15d
    call astream
    xor eax, eax
.r:
    pop r15
    pop r13
    pop r12
    pop rbx
    ret

; =============================================================================
;  MediaSource: flussi WebM che arrivano a pezzi
; =============================================================================
; sb_ptr: rdi = valore JS dell'id -> rbx = struttura, CF se non valido
sb_ptr:
    call arg_int
    cmp eax, [sb_n]
    jae .bad
    test eax, eax
    js .bad
    imul rbx, rax, SB_STRUCT
    lea rcx, [sb_tab]
    add rbx, rcx
    clc
    ret
.bad:
    stc
    ret

; __sbNew() -> id del flusso, o -1
nat_sb_new:
    push rbx
    mov eax, [sb_n]
    cmp eax, SB_MAX
    jae .no
    imul rbx, rax, SB_STRUCT
    lea rcx, [sb_tab]
    add rbx, rcx
    xor edi, edi
    mov rsi, SB_DATA + 2 * SB_TAB
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    ja .no
    mov [rbx + ST_BUF], rax
    lea rcx, [rax + SB_DATA]
    mov [rbx + ST_VTAB], rcx
    add rcx, SB_TAB
    mov [rbx + ST_ATAB], rcx
    mov qword [rbx + ST_LEN], 0
    mov qword [rbx + ST_POS], 0
    mov rdi, rbx
    call webm_stream_init
    mov eax, [sb_n]
    inc dword [sb_n]
    jmp .r
.no:
    mov eax, -1
.r:
    RETNUM
    pop rbx
    ret

; __sbAppend(id, arraybuffer, scarto, byte) -> true se accettato
nat_sb_append:
    push rbx
    push r12
    push r13
    mov r12, rsi
    cmp rdx, 4
    jb .no
    mov rdi, [r12]
    call sb_ptr
    jc .no
    mov rax, [r12 + 8]          ; l'ArrayBuffer
    mov rcx, rax
    shr rcx, 48
    cmp ecx, 0xFFFB
    jne .no
    mov rcx, PTR_MASK
    and rax, rcx
    cmp dword [rax + O_CLASS], C_ABUF
    jne .no
    mov r13, rax
    mov rdi, [r12 + 16]
    call arg_int
    mov r8, rax                 ; scarto
    mov rdi, [r12 + 24]
    call arg_int
    mov rcx, rax                ; byte
    test r8, r8
    js .no
    test rcx, rcx
    js .no
    lea rdx, [r8 + rcx]
    mov eax, [r13 + O_LENGTH]
    cmp rdx, rax
    ja .no
    mov rax, [rbx + ST_LEN]
    lea rdx, [rax + rcx]
    cmp rdx, SB_DATA
    ja .no
    mov rdi, [rbx + ST_BUF]
    add rdi, rax
    mov rsi, [r13 + O_X]
    add rsi, r8
    mov [rbx + ST_LEN], rdx
    rep movsb
    mov rdi, rbx
    call webm_stream_feed
    mov rax, V_TRUE
    jmp .r
.no:
    mov rax, V_FALSE
.r:
    pop r13
    pop r12
    pop rbx
    ret

; __sbInfo(id, k): 0..6 come webm_stream_info; 7 tempo dell'ultimo fotogramma video, 8 dell'ultimo
; pacchetto audio, 9 del primo fotogramma video, 10 del primo pacchetto audio (ms, -1 se nessuno)
nat_sb_info:
    push rbx
    push r12
    mov r12, rsi
    cmp rdx, 2
    jb .nan
    mov rdi, [r12]
    call sb_ptr
    jc .nan
    mov rdi, [r12 + 8]
    call arg_int
    cmp eax, 7
    jge .t
    mov rdi, rbx
    mov esi, eax
    call webm_stream_info
    jmp .num
.t:
    mov r8d, eax
    mov esi, 0                  ; video
    mov r9, [rbx + ST_VTAB]
    cmp r8d, 8
    je .ta
    cmp r8d, 10
    jne .tb
.ta:
    mov esi, 1
    mov r9, [rbx + ST_ATAB]
.tb:
    mov rdi, rbx
    call webm_stream_info       ; quanti
    test eax, eax
    jz .none
    cmp r8d, 9
    jge .first
    dec eax
    shl eax, 4
    mov eax, [r9 + rax + 12]
    jmp .num
.first:
    mov eax, [r9 + 12]
    jmp .num
.none:
    mov eax, -1
.num:
    RETNUM
    jmp .r
.nan:
    mov rax, 0x7FF8000000000000
.r:
    pop r12
    pop rbx
    ret

; __msAttach(el, id flusso video o -1, id flusso audio o -1) -> id del media
nat_ms_attach:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rsi
    cmp rdx, 3
    jb .no
    mov rdi, [r12]
    call unwrap
    mov r14, rax                ; elemento
    xor ecx, ecx                ; c'e' gia' una voce MSE per questo elemento? si riusa
    lea r13, [m_tab]
.find:
    cmp ecx, [m_n]
    jae .new
    cmp dword [r13 + M_ISMSE], 0
    je .fn
    cmp [r13 + M_NODE], r14
    jne .fn
    mov r15d, ecx
    jmp .set
.fn:
    add r13, M_SIZE
    inc ecx
    jmp .find
.new:
    mov eax, [m_n]
    cmp eax, MEDIA_MAX
    jae .no
    mov r15d, eax
    inc dword [m_n]
    imul r13, rax, M_SIZE
    lea rcx, [m_tab]
    add r13, rcx
    mov rdi, r13
    mov ecx, M_SIZE
    xor eax, eax
    rep stosb
    mov [r13 + M_NODE], r14
    mov dword [r13 + M_CUR], -1
.set:
    mov qword [r13 + M_VSB], 0
    mov qword [r13 + M_ASB], 0
    mov rdi, [r12 + 8]
    call sb_ptr
    jc .a
    mov [r13 + M_VSB], rbx
    mov dword [r13 + M_ISV], 1
.a:
    mov rdi, [r12 + 16]
    call sb_ptr
    jc .b
    mov [r13 + M_ASB], rbx
.b:
    mov dword [r13 + M_ISMSE], 1
    mov qword [r13 + M_DATA], 1         ; (l'elemento e' valido)
    mov dword [r13 + M_CH], 2
    mov dword [r13 + M_RATE], 48000
    mov dword [r13 + M_BITS], 16
    mov eax, r15d
    jmp .r
.no:
    mov eax, -1
.r:
    RETNUM
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; mse_sync: rbx = elemento MSE: tabella e dimensioni del video dal flusso; i pixel quando si sa quanto
mse_sync:
    push r12
    mov r12, [rbx + M_VSB]
    test r12, r12
    jz .r
    mov rax, [r12 + ST_VTAB]
    mov [rbx + M_FR], rax
    mov rdi, r12
    xor esi, esi
    call webm_stream_info
    mov [rbx + M_NF], eax
    mov rdi, r12
    mov esi, 7
    call webm_stream_info
    mov [rbx + M_VCODEC], eax
    cmp qword [rbx + M_PIX], 0
    jne .r
    mov rdi, r12
    mov esi, 2
    call webm_stream_info
    mov [rbx + M_VW], eax
    mov rdi, r12
    mov esi, 3
    call webm_stream_info
    mov [rbx + M_VH], eax
    mov eax, [rbx + M_VW]
    mov ecx, [rbx + M_VH]
    test eax, eax
    jz .r
    test ecx, ecx
    jz .r
    cmp eax, 4096
    ja .r
    cmp ecx, 4096
    ja .r
    mov edi, eax
    imul edi, ecx
    shl rdi, 2
    call palloc
    mov [rbx + M_PIX], rax
    mov rdi, rax
    mov ecx, [rbx + M_VW]
    imul ecx, [rbx + M_VH]
    mov [rbx + M_PCAP], ecx
    mov eax, 0xFF000000
    rep stosd
    mov byte [dom_dirty], 1
.r:
    pop r12
    ret

; mse_play: rbx = elemento, r13d = da dove (ms): apre /dev/dsp e prepara la pompa
mse_play:
    push r12
    push r14
    push r15
    mov rdi, rbx
    call stop_entry
    mov r12, [rbx + M_ASB]
    test r12, r12
    jz .r
    call dsp_open
    js .r
    mov [rbx + M_FD], eax
    lea rdi, [opus_state]
    mov esi, 48000
    mov edx, 2
    call opus_decoder_init
    mov rdi, r12
    mov esi, 4
    call webm_stream_info
    mov [rbx + M_PRESKIP], eax
    mov rdi, r12
    mov esi, 1
    call webm_stream_info
    mov r15d, eax               ; pacchetti
    mov r14, [r12 + ST_ATAB]
    mov eax, r13d
    sub eax, 80
    xor ecx, ecx
.f:
    cmp ecx, r15d
    jae .fd
    mov edx, ecx
    shl edx, 4
    cmp [r14 + rdx + 12], eax
    jge .fd
    inc ecx
    jmp .f
.fd:
    mov [rbx + M_APOS], ecx
    mov dword [rbx + M_PEND], 0
    mov dword [rbx + M_POFF], 0
    mov eax, r13d               ; campioni da scartare fino al punto chiesto
    test ecx, ecx
    jnz .d1
    imul eax, eax, 48
    add eax, [rbx + M_PRESKIP]
    jmp .d2
.d1:
    cmp ecx, r15d
    jae .d0
    shl ecx, 4
    sub eax, [r14 + rcx + 12]
    imul eax, eax, 48
    test eax, eax
    jns .d2
.d0:
    xor eax, eax
.d2:
    mov [rbx + M_DISC], eax
.r:
    pop r15
    pop r14
    pop r12
    ret

; __mediaPump(id): l'audio MSE: decodifica e scrive in /dev/dsp quanto c'e' posto (senza bloccare)
nat_media_pump:
    push rbx
    push r12
    push r13
    push r14
    push r15
    test rdx, rdx
    jz .r
    mov rdi, [rsi]
    call entry
    jc .r
    cmp dword [rbx + M_FD], 0
    je .r
    mov r12, [rbx + M_ASB]
    test r12, r12
    jz .r
.l:
    mov edi, [rbx + M_FD]       ; quanto posto c'e'
    mov esi, 0x8010500C
    lea rdx, [m_ints]
    SYS 16
    test eax, eax
    js .r
    mov r13d, [m_ints + 12]
    and r13d, ~3
    jz .r
    mov eax, [rbx + M_PEND]
    test eax, eax
    jnz .w
    ; un pacchetto nuovo
    mov rdi, r12
    mov esi, 1
    call webm_stream_info
    cmp [rbx + M_APOS], eax
    jae .r
    mov eax, [rbx + M_APOS]
    inc dword [rbx + M_APOS]
    shl eax, 4
    mov rcx, [r12 + ST_ATAB]
    lea rdi, [opus_state]
    mov rsi, [rcx + rax]
    mov edx, [rcx + rax + 8]
    lea rcx, [m_mpcm]
    mov r8d, 5760
    xor r9d, r9d
    call opus_decode
    test eax, eax
    jle .l
    xor ecx, ecx                ; scarto
    mov edx, [rbx + M_DISC]
    test edx, edx
    jz .p
    mov ecx, edx
    cmp ecx, eax
    jbe .p1
    mov ecx, eax
.p1:
    sub [rbx + M_DISC], ecx
.p:
    sub eax, ecx
    mov [rbx + M_PEND], eax
    mov [rbx + M_POFF], ecx
    jmp .l
.w:
    shl eax, 2                  ; byte in attesa
    cmp eax, r13d
    jbe .w1
    mov eax, r13d
.w1:
    mov r14d, eax
    mov edi, [rbx + M_FD]
    mov ecx, [rbx + M_POFF]
    lea rsi, [m_mpcm]
    lea rsi, [rsi + rcx * 4]
    mov edx, r14d
    SYS 1
    test rax, rax
    jle .r
    shr eax, 2
    add [rbx + M_POFF], eax
    sub [rbx + M_PEND], eax
    jmp .l
.r:
    mov rax, V_UNDEF
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
