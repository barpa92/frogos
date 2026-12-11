; =============================================================================
;  Girino - player.asm: il motore di Raganella (musica e video da file)
;
;  pl_open(rdi = file, rsi = byte) -> eax = 0, o un errore (PE_*): riconosce il contenitore
;      (tabella dei demuxer), prepara la tabella dei pacchetti audio e quella dei fotogrammi video,
;      legge titolo, artista, album e copertina
;  pl_stream(edi = da dove in ms, rsi = funzione) -> decodifica l'audio e passa alla funzione
;      rdi = campioni s16 intrecciati (pl_ch canali, pl_rate Hz), esi = byte; se la funzione rende
;      eax != 0 si smette
;  pl_video(edi = ms) -> eax = 1 se in pl_vpix (ARGB, pl_vw x pl_vh) c'e' un fotogramma nuovo:
;      decodifica dal fotogramma chiave giusto fino al tempo chiesto
;
;  ---------------------------------------------------------------------------------------------
;  Contenitori e codec in piu' (per agganciarli basta una riga nelle tabelle qui sotto)
;
;  demux_tab: coppie (riconosce, apre).  riconosce(rdi = file, rsi = byte) -> eax = 1 se e' suo;
;      apre(rdi = file, rsi = byte) -> CF se non va. Deve riempire:
;        pl_acodec (AC_*), pl_rate, pl_srcch, pl_atab/pl_an (16 byte per pacchetto: puntatore,
;        byte (dword), inizio in campioni a pl_rate (dword, -1 = ignoto)), pl_preskip (campioni da
;        togliere all'inizio), pl_end (campioni, 0 = fino all'ultimo pacchetto), pl_dur (ms),
;        pl_ahdr/pl_ahlen (intestazione del codec: AudioSpecificConfig per AAC);
;        pl_vcodec (VC_*), pl_vw, pl_vh, pl_vtab/pl_vn (16 byte: puntatore, byte, tempo in ms;
;        in ordine di decodifica), pl_vhdr/pl_vhlen (avcC per H.264); i metadati con pl_meta_*.
;
;  MP4 (girino/mp4.asm): open_mp4 apre il file in memoria con mp4_open (contesto pl_mp4,
;      chiuso al file seguente), prende la prima traccia AAC e la prima video e copia la tabella
;      dei campioni (mp4_sample) in pl_atab con l'inizio dts * frequenza / scala; il "priming"
;      della lista di edit diventa pl_preskip; titolo, artista, album e copertina da MP_*.
;  ADTS (.aac): open_adts conta i fotogrammi con aac_adts_len (anche dopo un ID3).
;
;  acodec_tab: per ogni AC_*: (inizia, decodifica, pre-rollio in campioni)
;      inizia() -> eax = 0 se pronto (legge pl_ahdr se serve);
;      decodifica(rdi = pacchetto, esi = byte, rdx = uscita s16) -> eax = campioni per canale
;      (0 = niente), ecx = canali; l'uscita ha posto per 65536 x 2 campioni.
;      AAC (girino/aac.asm): aac_init/aac_decode con lo stato in aac_st; frequenza, canali e
;        campioni per pacchetto (raddoppiati dall'SBR) dal primo pacchetto decodificato.
;      Oltre 2 canali: dmix li mescola in stereo (pesi in dm_w), per tutti i codec.
;
;  vcodec_tab: per ogni VC_*: (e' chiave?, decodifica, piani, azzera)
;      chiave(rdi = pacchetto, esi = byte) -> eax = 1 se e' un fotogramma chiave;
;      decodifica(rdi, esi) -> eax = 0 se va; piani(rdi = 7 qword: y, u, v, passo y, passo uv,
;      larghezza, altezza) -> eax = 1 se c'e' un fotogramma da mostrare; azzera() prima di ripartire
;      da un chiave. I420 (4:2:0, 8 bit).
;      H.264 (girino/h264.asm): un decodificatore per file (h264_new, h264_avcc dall'avcC);
;        chiave = c'e' un NAL IDR; decodifica = h264_decode di un campione MP4 intero (flag 3);
;        piani = l'ultima figura uscita da h264_frame, copiata (ritagliata) in hv_buf perche'
;        la figura vale solo fino alla h264_decode seguente; azzera = h264_flush e si buttano
;        le figure rimaste. Tempi della tabella: dts + cto del primo - lista di edit, in ms.
; =============================================================================
bits 64
default rel
%include "g.inc"

global pl_open, pl_stream, pl_video, pl_err_msg, pl_rawch
global pl_acodec, pl_rate, pl_ch, pl_srcch, pl_atab, pl_an, pl_preskip, pl_end, pl_dur
global pl_ahdr, pl_ahlen, pl_vcodec, pl_vw, pl_vh, pl_vtab, pl_vn, pl_vhdr, pl_vhlen, pl_vpix
global pl_warn, pl_vdump
global hv_open, hv_key, hv_dec, hv_dec_chk, hv_planes, hv_reset   ; anche per <video> di girino (media.asm)
global pl_title, pl_tlen, pl_artist, pl_arlen, pl_album, pl_allen, pl_cover, pl_covlen, pl_cname

extern palloc, read_file
extern mp4_ctx_size, mp4_open, mp4_track, mp4_sample, mp4_close
extern aac_state_size, aac_init, aac_decode, aac_adts_len
extern h264_new, h264_avcc, h264_decode, h264_frame, h264_flush, h264_free
%include "h264off.inc"
extern mp3_scan, mp3_reset, mp3_frame, mp3_ch, mp3_hz, mp3_spf, mp3_skip, mp3_total
extern ogg_scan, ogg_codec, ogg_ch, ogg_rate, ogg_preskip, ogg_end, ogg_join, ogg_hdr
extern vorbis_ok, vorbis_start, vorbis_packet
extern webm_parse, webm_w, webm_h, webm_dur, webm_na, webm_preskip, webm_vcodec
extern webm_vorbis, webm_acodec, webm_arate, webm_ahdr, webm_ach, vorbis_blocksize, webm_adisc
extern opus_state, opus_decoder_init, opus_decode
extern flac_scan, flac_frame, flac_rate, flac_ch, flac_bps, flac_total, flac_vc, flac_vclen, flac_pic, flac_piclen
extern vp8_decode, vp8_y, vp8_u, vp8_v, vp8_ys, vp8_uvs, vp8_w, vp8_h, vp8_shown
extern vp9_decode_chunk, vp9_is_key, vp9_planes, vp9_reset

AC_NONE     equ 0
AC_PCM      equ 1
AC_MP3      equ 2
AC_OPUS     equ 3
AC_VORBIS   equ 4
AC_FLAC     equ 5
AC_AAC      equ 6
AC_N        equ 7
VC_NONE     equ 0
VC_VP8      equ 1
VC_VP9      equ 2
VC_H264     equ 3
VC_N        equ 4
PE_OPEN     equ 1               ; errori di pl_open
PE_FORMAT   equ 2
PE_CODEC    equ 3
PE_H264     equ 4
WAV_CHUNK   equ 4096            ; campioni per "pacchetto" di un WAV

section .rodata
align 8
demux_tab:
    dq is_wav, open_wav
    dq is_flac, open_flac
    dq is_ogg, open_ogg
    dq is_webm, open_webm
    dq mp4_probe, open_mp4
    dq is_adts, open_adts
    dq is_mp3, open_mp3         ; l'ultimo: l'MP3 non ha una firma sicura
    dq 0
acodec_tab:                     ; inizia, decodifica, pre-rollio
    dq ac_none, ac_none, 0
    dq pcm_start, pcm_packet, 0
    dq mp3_start, mp3_packet, 2304
    dq opus_start, opus_packet, 3840
    dq vorb_start, vorb_packet, 0
    dq ac_ok, flac_packet, 0
    dq aac_start, aac_packet, 8192    ; AAC: due o piu' pacchetti prima (finestre, SBR)
vcodec_tab:                     ; chiave, decodifica, piani, azzera
    dq vc_no, vc_no, vc_no, vc_nop
    dq vp8_key, vp8_dec, vp8_planes, vc_nop
    dq vp9_is_key, vp9_dec, vp9_planes, vp9_reset
    dq hv_key, hv_dec, hv_planes, hv_reset
pl_cname:                       ; nomi dei codec audio (per la barra)
    dq s_none, s_pcm, s_mp3, s_opus, s_vorbis, s_flac, s_aac
s_none:     db "", 0
s_pcm:      db "WAV", 0
s_mp3:      db "MP3", 0
s_opus:     db "Opus", 0
s_vorbis:   db "Vorbis", 0
s_flac:     db "FLAC", 0
s_aac:      db "AAC", 0
pl_err_msg: dq s_none, s_eopen, s_eformat, s_ecodec, s_eh264
s_eopen:    db "non riesco ad aprire il file", 0
s_eformat:  db "formato non riconosciuto", 0
s_ecodec:   db "codifica non ancora supportata", 0
align 4
; pesi (sinistro, destro) x1024 per 3..8 canali, poi l'AAC a 4 (FL FR FC BC); e i divisori
dm_w:       dw 1024,0, 0,1024, 724,724, 0,0, 0,0, 0,0, 0,0, 0,0          ; FL FR FC
            dw 1024,0, 0,1024, 724,0, 0,724, 0,0, 0,0, 0,0, 0,0          ; FL FR BL BR
            dw 1024,0, 0,1024, 724,724, 724,0, 0,724, 0,0, 0,0, 0,0      ; FL FR FC BL BR
            dw 1024,0, 0,1024, 724,724, 0,0, 724,0, 0,724, 0,0, 0,0      ; 5.1
            dw 1024,0, 0,1024, 724,724, 0,0, 512,512, 724,0, 0,724, 0,0  ; 6.1
            dw 1024,0, 0,1024, 724,724, 0,0, 724,0, 0,724, 724,0, 0,724  ; 7.1
            dw 1024,0, 0,1024, 724,724, 724,724, 0,0, 0,0, 0,0, 0,0      ; AAC 4.0
dm_div:     dd 1748, 1748, 2472, 2472, 2984, 3196, 2472
asc_rates:  dd 96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350
s_eh264:    db "video H.264 non supportato (interlacciato, 4:2:2 o oltre 8 bit)", 0
s_wvideo:   db "video non supportato (solo l'audio)", 0
k_title:    db "TITLE=", 0
k_artist:   db "ARTIST=", 0
k_album:    db "ALBUM=", 0
k_pic:      db "METADATA_BLOCK_PICTURE=", 0

section .data
pl_rawch:   db 0                ; prove (--pcmraw): tutti i canali in uscita
section .bss
alignb 8
pl_data:    resq 1
pl_len:     resq 1
pl_atab:    resq 1
pl_vtab:    resq 1
pl_ahdr:    resq 1
pl_vhdr:    resq 1
pl_vpix:    resq 1
pl_vcap:    resq 1
pl_title:   resq 1
pl_artist:  resq 1
pl_album:   resq 1
pl_cover:   resq 1
pl_acodec:  resd 1
pl_rate:    resd 1
pl_ch:      resd 1              ; canali in uscita (1 o 2)
pl_srcch:   resd 1
pl_bits:    resd 1              ; WAV: bit per campione
pl_an:      resd 1
pl_preskip: resd 1
pl_end:     resd 1
pl_dur:     resd 1
pl_ahlen:   resd 1
pl_vcodec:  resd 1
pl_vw:      resd 1
pl_vh:      resd 1
pl_vn:      resd 1
pl_vhlen:   resd 1
pl_vcur:    resd 1              ; ultimo fotogramma decodificato (-1 = nessuno)
pl_tlen:    resd 1
pl_arlen:   resd 1
pl_allen:   resd 1
pl_covlen:  resd 1
pl_spf:     resd 1
pl_warn:    resq 1              ; avviso da mostrare (stringa C) o 0
hv_dec_p:   resq 1              ; decodificatore H.264 del file aperto (0 = nessuno)
hv_buf:     resq 1              ; l'ultima figura, I420 compatto
hv_cap:     resq 1
hv_nallen:  resd 1              ; byte del prefisso di lunghezza dei NAL (avcC)
hv_one:     resd 1              ; 1 = hv_planes prende una figura sola (pl_vdump)
pl_mp4:     resb 2048           ; contesto di mp4.asm (mp4_ctx_size e' minore)
pl_mp4on:   resd 1              ; 1 = pl_mp4 aperto (da chiudere col prossimo file)
aac_st:     resq 1              ; stato del decodificatore AAC (mmap, una volta sola)
aac_asc:    resb 2              ; AudioSpecificConfig fatto da frequenza e canali (senza esds)
alignb 8
vplanes:    resq 7
mbuf:       resb 1536           ; titolo, artista, album in UTF-8
mbuf_n:     resd 1
alignb 16
pcm:        resw 65536 * 2 + 64
pcm2:       resw 65536 * 2

section .text

; ============================================================================
;  Apertura
; ============================================================================
pl_open:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    push qword [pl_vpix]        ; tutto a zero, salvo il buffer del video
    push qword [pl_vcap]
    lea rdi, [pl_atab]
    lea rcx, [pl_spf + 4]
    sub rcx, rdi
    xor eax, eax
    rep stosb
    pop qword [pl_vcap]
    pop qword [pl_vpix]
    mov dword [mbuf_n], 0
    mov dword [pl_vcur], -1
    mov qword [pl_warn], 0
    cmp dword [pl_mp4on], 0     ; un MP4 di prima: via le sue tabelle
    je .nm
    mov dword [pl_mp4on], 0
    lea rdi, [pl_mp4]
    call mp4_close
.nm:
    mov [pl_data], r12
    mov [pl_len], r13
    mov eax, PE_FORMAT
    cmp r13, 12
    jb .out
    lea rbx, [demux_tab]
.l:
    mov rax, [rbx]
    test rax, rax
    jz .fmt
    mov rdi, r12
    mov rsi, r13
    call rax
    test eax, eax
    jnz .mine
    add rbx, 16
    jmp .l
.mine:
    mov rdi, r12
    mov rsi, r13
    call [rbx + 8]
    jc .fmt
    ; si puo' suonare o mostrare qualcosa?
    mov eax, [pl_an]
    test eax, eax
    jz .na
    cmp dword [pl_acodec], AC_NONE
    je .na
    mov eax, [pl_srcch]         ; canali in uscita
    cmp byte [pl_rawch], 0      ; prove: tutti
    jne .c
    cmp eax, 2
    jbe .c
    mov eax, 2
.c:
    test eax, eax
    jnz .c1
    mov eax, 2
.c1:
    mov [pl_ch], eax
    cmp dword [pl_rate], 0
    je .noa
    mov eax, [pl_acodec]        ; il codec c'e' davvero?
    imul eax, 24
    lea rcx, [acodec_tab]
    call [rcx + rax]
    test eax, eax
    jz .na
.noa:
    mov dword [pl_an], 0
    mov dword [pl_acodec], AC_NONE
.na:
    cmp dword [pl_vn], 0
    jne .ok
    cmp dword [pl_an], 0
    jne .ok
    mov eax, PE_CODEC
    mov rcx, [pl_warn]          ; solo un video H.264: lo si dice
    lea rdx, [s_eh264]
    cmp rcx, rdx
    jne .out
    mov eax, PE_H264
    jmp .out
.ok:
    xor eax, eax
    jmp .out
.fmt:
    mov eax, PE_FORMAT
.out:
    pop r13
    pop r12
    pop rbx
    ret

; ---------------------------------------------------------------- WAV
is_wav:
    xor eax, eax
    cmp dword [rdi], 'RIFF'
    jne .r
    cmp dword [rdi + 8], 'WAVE'
    sete al
.r:
    ret

open_wav:
    push rbx
    push r12
    push r13
    lea r13, [rdi + rsi]
    lea rbx, [rdi + 12]
    xor r12d, r12d              ; dati
.ck:
    lea rax, [rbx + 8]
    cmp rax, r13
    ja .end
    mov ecx, [rbx + 4]
    cmp dword [rbx], 'fmt '
    jne .nf
    cmp ecx, 16
    jb .bad
    movzx eax, word [rbx + 8]
    cmp eax, 1
    je .pf
    cmp eax, 0xFFFE
    jne .bad
.pf:
    movzx eax, word [rbx + 10]
    mov [pl_srcch], eax
    mov eax, [rbx + 12]
    mov [pl_rate], eax
    movzx eax, word [rbx + 22]
    mov [pl_bits], eax
    jmp .nx
.nf:
    cmp dword [rbx], 'data'
    jne .nx
    lea r12, [rbx + 8]
    mov rax, r13
    sub rax, r12
    cmp rcx, rax
    jbe .dl
    mov rcx, rax
.dl:
    mov r13, rcx                ; byte dei dati
    jmp .end
.nx:
    lea rbx, [rbx + rcx + 8]
    test ecx, 1
    jz .ck
    inc rbx
    jmp .ck
.end:
    test r12, r12
    jz .bad
    mov eax, [pl_srcch]
    test eax, eax
    jz .bad
    cmp eax, 8
    ja .bad
    mov ecx, [pl_bits]
    cmp ecx, 8
    je .bok
    cmp ecx, 16
    je .bok
    cmp ecx, 24
    je .bok
    cmp ecx, 32
    jne .bad
.bok:
    shr ecx, 3
    imul ecx, eax               ; byte per campione (tutti i canali)
    mov rax, r13
    xor edx, edx
    div rcx
    mov r13, rax                ; campioni
    mov [pl_end], eax
    mov eax, WAV_CHUNK          ; "pacchetti" di WAV_CHUNK campioni
    imul eax, ecx
    mov ebx, eax                ; byte per pacchetto
    mov rax, r13
    add rax, WAV_CHUNK - 1
    shr rax, 12
    mov [pl_an], eax
    mov edi, eax
    shl rdi, 4
    call palloc
    mov [pl_atab], rax
    xor edx, edx                ; pacchetto
    mov r8, r13
.t:
    cmp edx, [pl_an]
    jae .td
    mov r9, rdx
    shl r9, 4
    mov [rax + r9], r12
    mov r10d, ebx
    cmp r8, WAV_CHUNK
    jae .tl
    mov r10d, r8d
    imul r10d, ecx
.tl:
    mov [rax + r9 + 8], r10d
    mov r10d, edx
    shl r10d, 12
    mov [rax + r9 + 12], r10d
    add r12, rbx
    sub r8, WAV_CHUNK
    inc edx
    jmp .t
.td:
    mov dword [pl_acodec], AC_PCM
    call set_dur
    clc
    jmp .out
.bad:
    stc
.out:
    pop r13
    pop r12
    pop rbx
    ret

set_dur:                        ; pl_dur = (pl_end - pl_preskip) * 1000 / pl_rate
    mov eax, [pl_end]
    sub eax, [pl_preskip]
    jns .p
    xor eax, eax
.p:
    mov ecx, 1000
    mul rcx
    mov ecx, [pl_rate]
    test ecx, ecx
    jz .r
    div rcx
    mov [pl_dur], eax
.r:
    ret

; ---------------------------------------------------------------- FLAC
is_flac:
    xor eax, eax
    cmp dword [rdi], 'fLaC'
    je .y
    mov ecx, [rdi]              ; ID3 e poi fLaC
    and ecx, 0xFFFFFF
    cmp ecx, 'ID3'
    jne .r
    call id3_size
    lea rcx, [rax + 4]
    xor eax, eax
    cmp rcx, rsi
    ja .r
    sub rcx, 4
    cmp dword [rdi + rcx], 'fLaC'
    jne .r
.y:
    mov eax, 1
.r:
    ret

id3_size:                       ; rdi = "ID3..." -> rax = byte del tag (10 + corpo)
    xor eax, eax
    mov ecx, 6
.l:
    shl eax, 7
    movzx edx, byte [rdi + rcx]
    and edx, 0x7F
    or eax, edx
    inc ecx
    cmp ecx, 10
    jb .l
    add eax, 10
    ret

open_flac:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    mov ecx, [rdi]
    and ecx, 0xFFFFFF
    cmp ecx, 'ID3'
    jne .n
    call id3_meta
.n:
    mov rdi, r12
    mov rsi, r13
    xor edx, edx
    call flac_scan
    test eax, eax
    jz .bad
    mov [pl_an], eax
    mov edi, eax
    shl rdi, 4
    call palloc
    mov [pl_atab], rax
    mov rdi, r12
    mov rsi, r13
    mov rdx, rax
    call flac_scan
    mov dword [pl_acodec], AC_FLAC
    mov eax, [flac_rate]
    mov [pl_rate], eax
    mov eax, [flac_ch]
    mov [pl_srcch], eax
    mov rax, [flac_total]
    mov [pl_end], eax
    test eax, eax
    jnz .e
    mov ecx, [pl_an]            ; lunghezza ignota: dall'ultimo fotogramma
    dec ecx
    shl rcx, 4
    add rcx, [pl_atab]
    mov eax, [rcx + 12]
.e:
    call set_dur
    mov rdi, [flac_vc]
    mov esi, [flac_vclen]
    test rdi, rdi
    jz .p
    call vc_meta
.p:
    mov rdi, [flac_pic]
    mov esi, [flac_piclen]
    test rdi, rdi
    jz .ok
    call pic_block
.ok:
    clc
    jmp .out
.bad:
    stc
.out:
    pop r13
    pop r12
    pop rbx
    ret

; ---------------------------------------------------------------- Ogg
is_ogg:
    xor eax, eax
    cmp dword [rdi], 'OggS'
    sete al
    ret

open_ogg:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    xor edx, edx
    xor ecx, ecx
    mov qword [ogg_hdr + 16], 0
    call ogg_scan
    test eax, eax
    jz .bad
    mov ebx, eax
    mov ecx, [ogg_codec]
    test ecx, ecx
    jz .bad
    mov [pl_an], ebx
    mov edi, ebx
    shl rdi, 4
    call palloc
    mov [pl_atab], rax
    mov rdi, [ogg_join]
    add rdi, 16
    call palloc
    mov rcx, rax
    mov rdi, r12
    mov rsi, r13
    mov rdx, [pl_atab]
    call ogg_scan
    mov eax, [ogg_preskip]
    mov [pl_preskip], eax
    mov rax, [ogg_end]
    mov [pl_end], eax
    mov eax, [ogg_ch]
    mov [pl_srcch], eax
    mov eax, [ogg_rate]
    mov [pl_rate], eax
    mov dword [pl_acodec], AC_OPUS
    cmp dword [ogg_codec], 1
    je .op
    mov dword [pl_acodec], AC_VORBIS
    mov edi, 48                 ; Vorbis: le tre intestazioni
    call palloc
    mov [pl_ahdr], rax
    mov rdi, rax
    lea rsi, [ogg_hdr]
    mov ecx, 6
    rep movsq
    mov rdi, [ogg_hdr + 16]     ; commenti: tipo 3, "vorbis"
    mov esi, [ogg_hdr + 24]
    test rdi, rdi
    jz .d
    add rdi, 7
    sub esi, 7
    jle .d
    call vc_meta
    jmp .d
.op:
    mov dword [pl_srcch], 2     ; il decodificatore Opus da' sempre lo stereo a 48 kHz
    mov dword [pl_rate], 48000
    mov rdi, [ogg_hdr + 16]     ; OpusTags
    mov esi, [ogg_hdr + 24]
    test rdi, rdi
    jz .d
    add rdi, 8
    sub esi, 8
    jle .d
    call vc_meta
.d:
    call set_dur
    clc
    jmp .out
.bad:
    stc
.out:
    pop r13
    pop r12
    pop rbx
    ret

; ---------------------------------------------------------------- WebM
is_webm:
    xor eax, eax
    cmp dword [rdi], 0xA3DF451A
    sete al
    ret

open_webm:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    mov byte [webm_vorbis], 1   ; Raganella sa anche il Vorbis nel WebM
    xor edx, edx
    xor ecx, ecx
    call webm_parse
    mov [pl_vn], eax
    mov ecx, [webm_na]
    mov [pl_an], ecx
    or eax, ecx
    jz .bad
    mov edi, [pl_vn]
    shl rdi, 4
    call palloc
    mov [pl_vtab], rax
    mov edi, [pl_an]
    shl rdi, 4
    add rdi, 16
    call palloc
    mov [pl_atab], rax
    mov rdi, r12
    mov rsi, r13
    mov rdx, [pl_vtab]
    mov rcx, [pl_atab]
    call webm_parse
    mov eax, [webm_dur]
    mov [pl_dur], eax
    cmp dword [pl_vn], 0
    je .au
    mov eax, [webm_w]
    mov [pl_vw], eax
    mov eax, [webm_h]
    mov [pl_vh], eax
    mov dword [pl_vcodec], VC_VP8
    cmp dword [webm_vcodec], 9
    jne .au
    mov dword [pl_vcodec], VC_VP9
.au:
    cmp dword [pl_an], 0
    je .ok
    cmp dword [webm_acodec], 2
    je .vorb
    mov dword [pl_acodec], AC_OPUS
    mov dword [pl_rate], 48000
    mov dword [pl_srcch], 2
    mov eax, [webm_preskip]
    mov [pl_preskip], eax
    mov rcx, [pl_atab]          ; tempi in ms -> campioni a 48 kHz
    xor edx, edx
.t:
    cmp edx, [pl_an]
    jae .te
    mov eax, edx
    shl eax, 4
    imul r8d, [rcx + rax + 12], 48
    mov [rcx + rax + 12], r8d
    inc edx
    jmp .t
.te:
    mov eax, [pl_dur]           ; fine: dalla durata dichiarata, o dall'ultimo pacchetto + 20 ms
    test eax, eax
    jnz .te2
    mov eax, [pl_an]
    dec eax
    shl eax, 4
    mov eax, [rcx + rax + 12]
    add eax, 960
    xor edx, edx
    mov ecx, 48
    div ecx
    mov [pl_dur], eax
.te2:
    imul eax, 48
    add eax, [pl_preskip]
    mov [pl_end], eax
.ok:
    clc
    jmp .out
.vorb:                          ; Vorbis: posizioni esatte dalle misure dei blocchi
    mov dword [pl_acodec], AC_VORBIS
    mov eax, [webm_arate]
    test eax, eax
    jz .bad
    mov [pl_rate], eax
    mov eax, [webm_ach]
    mov [pl_srcch], eax
    mov dword [pl_preskip], 0
    mov edi, 48
    call palloc
    mov [pl_ahdr], rax
    mov rdi, rax
    lea rsi, [webm_ahdr]
    mov ecx, 6
    rep movsq
    mov rdi, [pl_ahdr]
    call vorbis_start
    test eax, eax
    jnz .bad
    mov rbx, [pl_atab]
    movsxd rax, dword [rbx + 12]    ; inizio: il tempo del primo pacchetto (negativo: 0)
    test rax, rax
    jns .vs
    xor eax, eax
.vs:
    mov ecx, [pl_rate]
    imul rax, rcx
    xor edx, edx
    mov ecx, 1000
    div rcx
    mov r12d, eax               ; posizione
    xor r13d, r13d              ; blocco precedente
    push r14
    xor r14d, r14d
.vp:
    cmp r14d, [pl_an]
    jae .vpd
    mov eax, r14d
    shl eax, 4
    mov [rbx + rax + 12], r12d
    mov rdi, [rbx + rax]
    mov esi, [rbx + rax + 8]
    call vorbis_blocksize
    test eax, eax
    jz .vpn
    test r13d, r13d
    jz .vp1
    mov ecx, r13d
    shr ecx, 2
    add r12d, ecx
    mov ecx, eax
    shr ecx, 2
    add r12d, ecx
.vp1:
    mov r13d, eax
.vpn:
    inc r14d
    jmp .vp
.vpd:
    pop r14
    mov rax, [webm_adisc]       ; il riempimento alla fine (DiscardPadding, ns)
    test rax, rax
    jle .vpe
    mov ecx, [pl_rate]
    imul rax, rcx
    add rax, 500000000          ; arrotondato
    xor edx, edx
    mov rcx, 1000000000
    div rcx
    sub r12d, eax
    jns .vpe
    xor r12d, r12d
.vpe:
    mov [pl_end], r12d
    mov eax, r12d
    imul rax, rax, 1000
    xor edx, edx
    mov ecx, [pl_rate]
    div rcx
    mov [pl_dur], eax
    mov rdi, [webm_ahdr + 16]   ; commenti
    mov esi, [webm_ahdr + 24]
    add rdi, 7
    sub esi, 7
    jle .ok
    call vc_meta
    jmp .ok
.bad:
    stc
.out:
    pop r13
    pop r12
    pop rbx
    ret

; ---------------------------------------------------------------- MP4 (mp4.asm) e AAC ADTS
; Costanti di mp4.asm (vedi la sua intestazione)
MP_MEM      equ 8
MP_TITLE    equ 48
MP_TITLEL   equ 56
MP_ARTIST   equ 64
MP_ARTISTL  equ 72
MP_ALBUM    equ 80
MP_ALBUML   equ 88
MP_COVER    equ 96
MP_COVERL   equ 104
TK_TYPE     equ 4
TK_CODEC    equ 8
TK_SCALE    equ 12
TK_DUR      equ 16
TK_W        equ 24
TK_H        equ 28
TK_CH       equ 32
TK_RATE     equ 36
TK_OTI      equ 40
TK_EXTRA    equ 48
TK_EXTRAL   equ 56
TK_NS       equ 60
TK_ELST     equ 88
S_OFF       equ 0
S_DTS       equ 8
S_SIZE      equ 16
S_CTO       equ 20
MS_FLAGS    equ 24

mp4_probe:                      ; "ftyp" (o una scatola d'inizio dei MOV vecchi) a +4
    xor eax, eax
    mov ecx, [rdi + 4]
    cmp ecx, 'ftyp'
    je .y
    cmp ecx, 'moov'
    je .y
    cmp ecx, 'wide'
    je .y
    cmp ecx, 'free'
    je .y
    cmp ecx, 'mdat'
    jne .r
.y:
    mov eax, 1
.r:
    ret

; open_mp4: il file e' in memoria (resta li'): mp4.asm fa le tabelle, qui si copiano in pl_*
open_mp4:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov r12, rdi
    mov r13, rsi
    lea rdi, [pl_mp4]
    mov esi, -1
    mov rdx, r12
    mov rcx, r13
    call mp4_open
    test eax, eax
    jle .bad
    mov dword [pl_mp4on], 1
    mov ebp, eax                ; tracce
    ; metadati iTunes: puntatori dentro il file
    mov rax, [pl_mp4 + MP_TITLE]
    mov [pl_title], rax
    mov eax, [pl_mp4 + MP_TITLEL]
    mov [pl_tlen], eax
    mov rax, [pl_mp4 + MP_ARTIST]
    mov [pl_artist], rax
    mov eax, [pl_mp4 + MP_ARTISTL]
    mov [pl_arlen], eax
    mov rax, [pl_mp4 + MP_ALBUM]
    mov [pl_album], rax
    mov eax, [pl_mp4 + MP_ALBUML]
    mov [pl_allen], eax
    mov rax, [pl_mp4 + MP_COVER]
    mov [pl_cover], rax
    mov eax, [pl_mp4 + MP_COVERL]
    mov [pl_covlen], eax
    ; tracce: la prima AAC e il primo video
    mov r14d, -1                ; audio
    mov r15d, -1                ; video
    xor ebx, ebx
.t:
    cmp ebx, ebp
    jae .td
    lea rdi, [pl_mp4]
    mov esi, ebx
    call mp4_track
    test rax, rax
    jz .tn
    cmp dword [rax + TK_TYPE], 1
    je .tv
    cmp dword [rax + TK_TYPE], 2
    jne .tn
    test r14d, r14d
    jns .tn
    cmp dword [rax + TK_CODEC], 'mp4a'
    jne .tn
    mov ecx, [rax + TK_OTI]     ; 0x40 MPEG-4 AAC, 0x66-0x68 MPEG-2 AAC
    cmp ecx, 0x40
    je .ta
    cmp ecx, 0x66
    jb .tn
    cmp ecx, 0x68
    ja .tn
.ta:
    mov r14d, ebx
    jmp .tn
.tv:
    test r15d, r15d
    jns .tn
    mov r15d, ebx
.tn:
    inc ebx
    jmp .t
.td:
    test r14d, r14d
    js .noa
    mov edi, r14d
    call mp4_audio
.noa:
    test r15d, r15d
    js .ok
    mov edi, r15d
    call mp4_video
.ok:
    cmp dword [pl_an], 0
    jne .ok1
    cmp dword [pl_vn], 0
    jne .ok1
    cmp qword [pl_warn], 0      ; niente da suonare ne' da mostrare: pl_open dira' perche'
    je .bad
.ok1:
    clc
    jmp .out
.bad:
    stc
.out:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; mp4_audio: edi = traccia AAC -> pl_atab/pl_an e il resto (pl_an resta 0 se non si decodifica)
mp4_audio:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r15d, edi
    lea rdi, [pl_mp4]
    mov esi, r15d
    call mp4_track
    mov rbx, rax
    mov rax, [rbx + TK_EXTRA]   ; AudioSpecificConfig dall'esds
    mov [pl_ahdr], rax
    mov eax, [rbx + TK_EXTRAL]
    mov [pl_ahlen], eax
    test eax, eax
    jnz .asc
    call make_asc               ; senza esds: AAC-LC con frequenza e canali di stsd (come FFmpeg)
    test eax, eax
    jnz .r
.asc:
    mov r12d, [rbx + TK_NS]
    test r12d, r12d
    jz .r
    mov dword [pl_acodec], AC_AAC
    ; frequenza, canali e campioni per pacchetto in uscita: dal primo pacchetto con audio
    ; (l'SBR raddoppia la frequenza, l'HE-AAC mono esce stereo)
    call aac_start
    test eax, eax
    jnz .r
    xor r13d, r13d
.p:
    cmp r13d, r12d
    jae .r
    cmp r13d, 16
    jae .r
    lea rdi, [pl_mp4]
    mov esi, r15d
    mov edx, r13d
    call mp4_sample
    inc r13d
    test rax, rax
    jz .p
    mov rdi, [rax + S_OFF]
    mov esi, [rax + S_SIZE]
    lea rcx, [rdi + rsi]
    cmp rcx, [pl_len]
    ja .p
    add rdi, [pl_data]
    call aac_trial
    jc .p
    ; tabella dei pacchetti: inizio = dts * frequenza / scala
    mov [pl_an], r12d
    mov edi, r12d
    shl rdi, 4
    add rdi, 16
    call palloc
    mov [pl_atab], rax
    mov r14, rax
    xor r13d, r13d
.f:
    cmp r13d, r12d
    jae .fd
    lea rdi, [pl_mp4]
    mov esi, r15d
    mov edx, r13d
    call mp4_sample
    mov ecx, r13d
    shl rcx, 4
    add rcx, r14
    mov qword [rcx], 0
    mov dword [rcx + 8], 0
    mov dword [rcx + 12], -1
    test rax, rax
    jz .fn
    mov rdi, [rax + S_OFF]
    mov esi, [rax + S_SIZE]
    lea rdx, [rdi + rsi]
    cmp rdx, [pl_len]
    ja .fn
    add rdi, [pl_data]
    mov [rcx], rdi
    mov [rcx + 8], esi
    mov rax, [rax + S_DTS]
    call to_rate
    mov [rcx + 12], eax
.fn:
    inc r13d
    jmp .f
.fd:
    mov rax, [rbx + TK_ELST]    ; "priming" dalla lista di edit
    test rax, rax
    jns .e
    xor eax, eax
.e:
    call to_rate
    mov [pl_preskip], eax
    lea eax, [r12 - 1]          ; fine: l'ultimo pacchetto intero
    shl rax, 4
    mov eax, [r14 + rax + 12]
    cmp eax, -1
    jne .e1
    mov eax, r12d
    dec eax
    imul eax, [pl_spf]
.e1:
    add eax, [pl_spf]
    mov [pl_end], eax
    call set_dur
.r:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; to_rate: rax = tempo nella scala della traccia rbx -> eax = campioni a pl_rate (rcx conservato)
to_rate:
    push rcx
    mov ecx, [pl_rate]
    mul rcx
    mov ecx, [rbx + TK_SCALE]
    test ecx, ecx
    jnz .d
    mov ecx, [pl_rate]
.d:
    cmp rdx, rcx
    jae .big
    div rcx
    cmp rax, 0x7FFFFFFF
    jbe .r
.big:
    mov eax, 0x7FFFFFFF
.r:
    pop rcx
    ret

; make_asc: rbx = traccia -> eax = 0 e pl_ahdr/pl_ahlen su un ASC di 2 byte (AAC-LC), -1 se no
make_asc:
    mov eax, [rbx + TK_RATE]
    lea rcx, [asc_rates]
    xor edx, edx
.l:
    cmp eax, [rcx + rdx * 4]
    je .f
    inc edx
    cmp edx, 13
    jb .l
    mov eax, -1
    ret
.f:
    mov eax, [rbx + TK_CH]
    cmp eax, 8
    jne .c
    mov eax, 7
.c:
    cmp eax, 1
    jb .no
    cmp eax, 7
    ja .no
    shl eax, 3                  ; 5 bit tipo (2) | 4 frequenza | 4 canali | 3 zeri
    shl edx, 7
    or eax, edx
    or eax, 2 << 11
    xchg al, ah
    mov [aac_asc], ax
    lea rax, [aac_asc]
    mov [pl_ahdr], rax
    mov dword [pl_ahlen], 2
    xor eax, eax
    ret
.no:
    mov eax, -1
    ret

; aac_trial: rdi = pacchetto, esi = byte -> pl_rate, pl_srcch, pl_spf dall'uscita; CF se niente
aac_trial:
    lea rcx, [pcm]
    mov edx, esi
    mov rsi, rdi
    mov rdi, [aac_st]
    call aac_decode
    test eax, eax
    jle .no
    mov [pl_spf], eax
    mov [pl_srcch], ecx
    mov [pl_rate], edx
    clc
    ret
.no:
    stc
    ret

; mp4_video: edi = traccia video -> pl_vtab/pl_vn con H.264 (avc1/avc3); altrimenti un avviso.
;   Un primo fotogramma si decodifica subito: se il flusso non si sa decodificare
;   (interlacciato, 4:2:2, 10 bit...) resta solo l'audio, con l'avviso.
mp4_video:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov r15d, edi
    lea rdi, [pl_mp4]
    mov esi, r15d
    call mp4_track
    mov rbx, rax
    lea rcx, [s_wvideo]
    test rax, rax
    jz .warn
    mov edx, [rax + TK_CODEC]
    cmp edx, 'avc1'
    je .h
    cmp edx, 'avc3'
    jne .warn
.h:
    lea rcx, [s_eh264]
    mov r12d, [rbx + TK_NS]
    test r12d, r12d
    jz .warn
    mov rdi, [rbx + TK_EXTRA]   ; un decodificatore nuovo per ogni file, con l'avcC
    mov esi, [rbx + TK_EXTRAL]
    call hv_open
    lea rcx, [s_eh264]
    test eax, eax
    jnz .warn
    ; tabella: puntatore, byte, tempo (ms) = (dts + cto del primo - lista di edit) / scala
    mov edi, r12d
    shl rdi, 4
    add rdi, 16
    call palloc
    mov [pl_vtab], rax
    mov r14, rax
    xor r13d, r13d              ; scostamento dei tempi (scala della traccia)
    lea rdi, [pl_mp4]
    mov esi, r15d
    xor edx, edx
    call mp4_sample
    test rax, rax
    jz .t0
    movsxd r13, dword [rax + S_CTO]
.t0:
    mov rax, [rbx + TK_ELST]
    test rax, rax
    js .t1
    sub r13, rax
.t1:
    xor ebp, ebp
.f:
    cmp ebp, r12d
    jae .fd
    lea rdi, [pl_mp4]
    mov esi, r15d
    mov edx, ebp
    call mp4_sample
    mov ecx, ebp
    shl rcx, 4
    add rcx, r14
    mov qword [rcx], 0
    mov qword [rcx + 8], 0
    test rax, rax
    jz .fn
    mov rdi, [rax + S_OFF]
    mov esi, [rax + S_SIZE]
    lea rdx, [rdi + rsi]
    cmp rdx, [pl_len]
    ja .fn
    add rdi, [pl_data]
    mov [rcx], rdi
    mov [rcx + 8], esi
    mov rax, [rax + S_DTS]
    add rax, r13
    jns .f1
    xor eax, eax
.f1:
    push rcx
    mov ecx, 1000
    mul rcx
    mov ecx, [rbx + TK_SCALE]
    test ecx, ecx
    jnz .f2
    mov ecx, 1000
.f2:
    cmp rdx, rcx
    jb .f3
    mov eax, 0x7FFFFFFF         ; fuori misura
    jmp .f3b
.f3:
    div rcx
.f3b:
    pop rcx
    cmp rax, 0x7FFFFFFF
    jbe .f4
    mov eax, 0x7FFFFFFF
.f4:
    mov [rcx + 12], eax
.fn:
    inc ebp
    jmp .f
.fd:
    ; prova: il primo campione
    mov rdi, [r14]
    test rdi, rdi
    jz .bad
    mov rsi, rdi
    mov edx, [r14 + 8]
    mov rdi, [hv_dec_p]
    xor ecx, ecx
    mov r8d, 3
    call h264_decode
    test eax, eax
    jnz .bad
    call hv_reset
    mov [pl_vn], r12d
    mov dword [pl_vcodec], VC_H264
    mov eax, [rbx + TK_W]
    mov [pl_vw], eax
    mov eax, [rbx + TK_H]
    mov [pl_vh], eax
    mov eax, [pl_dur]           ; durata: anche dal video (ultimo tempo)
    lea ecx, [r12 - 1]
    shl rcx, 4
    mov ecx, [r14 + rcx + 12]
    cmp ecx, eax
    jbe .out
    mov [pl_dur], ecx
    jmp .out
.bad:
    lea rcx, [s_eh264]
.warn:
    mov [pl_warn], rcx
.out:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ADTS: fotogrammi AAC con intestazione (.aac), anche dopo un'etichetta ID3
adts_start:                     ; rdi = file, rsi = byte -> rax = primo fotogramma (scostamento)
    xor eax, eax
    cmp rsi, 10
    jb .r
    mov ecx, [rdi]
    and ecx, 0xFFFFFF
    cmp ecx, 'ID3'
    jne .r
    push rsi
    call id3_size
    pop rsi
    cmp rax, rsi
    jbe .r
    mov rax, rsi
.r:
    ret

is_adts:                        ; due intestazioni ADTS di fila
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    call adts_start
    mov rbx, rax
    lea rdi, [r12 + rbx]
    mov rsi, r13
    sub rsi, rbx
    call aac_adts_len
    test eax, eax
    jz .no
    add rbx, rax
    cmp rbx, r13
    je .y                       ; un fotogramma solo
    ja .no
    lea rdi, [r12 + rbx]
    mov rsi, r13
    sub rsi, rbx
    call aac_adts_len
    test eax, eax
    jz .no
.y:
    mov eax, 1
    jmp .r
.no:
    xor eax, eax
.r:
    pop r13
    pop r12
    pop rbx
    ret

open_adts:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov r12, rdi
    mov r13, rsi
    mov ecx, [rdi]
    and ecx, 0xFFFFFF
    cmp ecx, 'ID3'
    jne .n
    call id3_meta
.n:
    mov dword [pl_acodec], AC_AAC
    mov qword [pl_ahdr], 0      ; la configurazione viene da ogni intestazione
    mov dword [pl_ahlen], 0
    call aac_start
    test eax, eax
    jnz .nocod
    xor r14d, r14d              ; 0 conta, poi riempie
.pass:
    mov rdi, r12
    mov rsi, r13
    call adts_start
    mov rbx, rax
    xor ebp, ebp                ; fotogrammi
.fr:
    mov rsi, r13
    sub rsi, rbx
    jbe .fe
    lea rdi, [r12 + rbx]
    call aac_adts_len
    test eax, eax
    jnz .got
    lea rdi, [r12 + rbx]        ; spazzatura o un'altra etichetta ID3: si cerca la prossima
    mov ecx, [rdi]
    and ecx, 0xFFFFFF
    mov eax, 1
    cmp ecx, 'ID3'
    jne .sk
    mov rsi, r13
    sub rsi, rbx
    cmp rsi, 10
    jb .sk
    call id3_size
.sk:
    add rbx, rax
    jmp .fr
.got:
    mov ecx, eax
    lea rdx, [rbx + rcx]
    cmp rdx, r13
    ja .fe
    test r14, r14
    jz .cnt
    mov edx, ebp
    shl rdx, 4
    lea rdi, [r12 + rbx]
    mov [r14 + rdx], rdi
    mov [r14 + rdx + 8], ecx
    mov dword [r14 + rdx + 12], -1
.cnt:
    add rbx, rcx
    inc ebp
    jmp .fr
.fe:
    test ebp, ebp
    jz .bad
    test r14, r14
    jnz .filled
    mov edi, ebp
    shl rdi, 4
    add rdi, 16
    call palloc
    mov r14, rax
    jmp .pass
.filled:
    mov [pl_atab], r14
    mov [pl_an], ebp
    xor ebx, ebx                ; frequenza e canali dai primi fotogrammi
.tr:
    cmp ebx, ebp
    jae .nocod
    cmp ebx, 16
    jae .nocod
    mov eax, ebx
    shl rax, 4
    mov rdi, [r14 + rax]
    mov esi, [r14 + rax + 8]
    inc ebx
    call aac_trial
    jc .tr
    xor ecx, ecx                ; inizio di ogni fotogramma: indice * campioni
.st:
    cmp ecx, ebp
    jae .std
    mov eax, ecx
    imul eax, [pl_spf]
    mov edx, ecx
    shl rdx, 4
    mov [r14 + rdx + 12], eax
    inc ecx
    jmp .st
.std:
    mov eax, ebp
    imul eax, [pl_spf]
    mov [pl_end], eax
    call set_dur
    clc
    jmp .out
.nocod:                         ; e' ADTS, ma un AAC che non si sa decodificare (Main, LTP...)
    mov dword [pl_an], 0
    clc
    jmp .out
.bad:
    mov dword [pl_an], 0
    stc
.out:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ---------------------------------------------------------------- MP3
is_mp3:
    mov eax, 1                  ; l'ultimo tentativo: mp3_scan dira'
    ret

open_mp3:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    mov ecx, [rdi]
    and ecx, 0xFFFFFF
    cmp ecx, 'ID3'
    jne .n
    call id3_meta
.n:
    mov rdi, r12
    mov rsi, r13
    xor edx, edx
    call mp3_scan
    test eax, eax
    jz .bad
    mov [pl_an], eax
    mov edi, eax
    shl rdi, 4
    call palloc
    mov [pl_atab], rax
    mov rdi, r12
    mov rsi, r13
    mov rdx, rax
    call mp3_scan
    mov dword [pl_acodec], AC_MP3
    mov eax, [mp3_hz]
    mov [pl_rate], eax
    mov eax, [mp3_ch]
    mov [pl_srcch], eax
    mov eax, [mp3_spf]
    mov [pl_spf], eax
    mov eax, [mp3_skip]
    mov [pl_preskip], eax
    add eax, [mp3_total]
    mov [pl_end], eax
    mov rcx, [pl_atab]          ; inizio di ogni fotogramma: indice * campioni per fotogramma
    xor edx, edx
.t:
    cmp edx, [pl_an]
    jae .td
    mov eax, edx
    imul eax, [pl_spf]
    mov r8d, edx
    shl r8, 4
    mov [rcx + r8 + 12], eax
    inc edx
    jmp .t
.td:
    call set_dur
    clc
    jmp .out
.bad:
    stc
.out:
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  Metadati
; ============================================================================
; mput: rsi = testo UTF-8, ecx = byte -> rax = copia in mbuf (0 se non c'e' posto), ecx = byte
mput:
    push rdi
    mov eax, [mbuf_n]
    lea edx, [rax + rcx]
    cmp edx, 1500
    ja .no
    cmp ecx, 300
    ja .no
    lea rdi, [mbuf]
    add rdi, rax
    push rdi
    push rcx
    rep movsb
    pop rcx
    pop rax
    add [mbuf_n], ecx
    pop rdi
    ret
.no:
    xor eax, eax
    xor ecx, ecx
    pop rdi
    ret

; vc_meta: rdi = commento Vorbis (dalla lunghezza del vendor), esi = byte
vc_meta:
    push rbx
    push rbp
    push r12
    push r13
    mov r12, rdi
    lea r13, [rdi + rsi]
    lea rax, [rdi + 8]
    cmp rax, r13
    ja .out
    mov eax, [r12]
    lea r12, [r12 + rax + 4]
    cmp r12, r13
    jae .out
    mov ebp, [r12]              ; quanti commenti
    add r12, 4
.c:
    test ebp, ebp
    jz .out
    dec ebp
    lea rax, [r12 + 4]
    cmp rax, r13
    ja .out
    mov ebx, [r12]
    add r12, 4
    lea rax, [r12 + rbx]
    cmp rax, r13
    ja .out
    lea rsi, [k_title]
    call .key
    jnz .k2
    cmp qword [pl_title], 0
    jne .nx
    call mput
    mov [pl_title], rax
    mov [pl_tlen], ecx
    jmp .nx
.k2:
    lea rsi, [k_artist]
    call .key
    jnz .k3
    cmp qword [pl_artist], 0
    jne .nx
    call mput
    mov [pl_artist], rax
    mov [pl_arlen], ecx
    jmp .nx
.k3:
    lea rsi, [k_album]
    call .key
    jnz .k4
    cmp qword [pl_album], 0
    jne .nx
    call mput
    mov [pl_album], rax
    mov [pl_allen], ecx
    jmp .nx
.k4:
    lea rsi, [k_pic]
    call .key
    jnz .nx
    cmp qword [pl_cover], 0
    jne .nx
    mov rdi, rsi                ; base64 -> blocco PICTURE
    mov esi, ecx
    call b64_dec
    test rax, rax
    jz .nx
    mov rdi, rax
    mov esi, ecx
    call pic_block
.nx:
    add r12, rbx
    jmp .c
.out:
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.key:                           ; rsi = "CHIAVE=" -> ZF se il commento in r12 (ebx byte) comincia cosi'
    xor ecx, ecx                ; (senza maiuscole); poi rsi = valore, ecx = byte
.kl:
    mov al, [rsi + rcx]
    cmp al, 0
    je .ky
    cmp ecx, ebx
    jae .kn
    mov dl, [r12 + rcx]
    cmp dl, 'a'
    jb .ku
    cmp dl, 'z'
    ja .ku
    sub dl, 32
.ku:
    cmp al, dl
    jne .kn
    inc ecx
    jmp .kl
.ky:
    lea rsi, [r12 + rcx]
    neg ecx
    add ecx, ebx
    xor eax, eax                ; ZF
    ret
.kn:
    or eax, 1
    ret

; b64_dec: rdi = testo base64, esi = byte -> rax = byte decodificati (palloc), ecx = quanti
b64_dec:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13d, esi
    lea edi, [rsi + 16]
    call palloc
    mov rbx, rax
    mov rdi, rax
    xor ecx, ecx                ; bit accumulati
    xor edx, edx                ; quanti
    xor r8d, r8d
.l:
    cmp r8d, r13d
    jae .d
    movzx eax, byte [r12 + r8]
    inc r8d
    cmp al, 'A'
    jb .n1
    cmp al, 'Z'
    ja .n1
    sub eax, 'A'
    jmp .v
.n1:
    cmp al, 'a'
    jb .n2
    cmp al, 'z'
    ja .n2
    sub eax, 'a' - 26
    jmp .v
.n2:
    cmp al, '0'
    jb .n3
    cmp al, '9'
    ja .n3
    add eax, 52 - '0'
    jmp .v
.n3:
    cmp al, '+'
    jne .n4
    mov eax, 62
    jmp .v
.n4:
    cmp al, '/'
    jne .l
    mov eax, 63
.v:
    shl ecx, 6
    or ecx, eax
    add edx, 6
    cmp edx, 8
    jb .l
    sub edx, 8
    mov eax, ecx
    push rcx
    mov ecx, edx
    shr eax, cl
    pop rcx
    stosb
    jmp .l
.d:
    mov rax, rbx
    mov rcx, rdi
    sub rcx, rbx
    pop r13
    pop r12
    pop rbx
    ret

; pic_block: rdi = blocco PICTURE di FLAC (campi big endian), esi = byte -> pl_cover
pic_block:
    lea r8, [rdi + rsi]
    lea rax, [rdi + 8]
    cmp rax, r8
    ja .r
    mov eax, [rdi + 4]          ; tipo MIME
    bswap eax
    lea rdi, [rdi + rax + 8]
    lea rax, [rdi + 4]
    cmp rax, r8
    ja .r
    mov eax, [rdi]              ; descrizione
    bswap eax
    lea rdi, [rdi + rax + 4 + 16]
    lea rax, [rdi + 4]
    cmp rax, r8
    ja .r
    mov eax, [rdi]
    bswap eax
    add rdi, 4
    lea rcx, [rdi + rax]
    cmp rcx, r8
    ja .r
    mov [pl_cover], rdi
    mov [pl_covlen], eax
.r:
    ret

; id3_meta: rdi = tag ID3v2 (v2.2, v2.3, v2.4): TIT2/TPE1/TALB/APIC (TT2/TP1/TAL/PIC)
id3_meta:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov r12, rdi
    call id3_size
    lea r13, [r12 + rax]        ; fine del tag
    movzx r14d, byte [r12 + 3]  ; versione
    lea rbx, [r12 + 10]
    test byte [r12 + 5], 0x40   ; intestazione estesa
    jz .f
    cmp r14d, 3
    jb .f
    mov eax, [rbx]
    bswap eax
    cmp r14d, 4
    jne .x3
    mov rdi, rbx                ; v2.4: dimensione "syncsafe", contata tutta
    sub rdi, 6
    call id3_size
    sub eax, 10
    add rbx, rax
    jmp .f
.x3:
    lea rbx, [rbx + rax + 4]
.f:
    cmp r14d, 2
    je .v2
    lea rax, [rbx + 10]
    cmp rax, r13
    ja .out
    cmp byte [rbx], 0
    je .out
    mov eax, [rbx + 4]
    bswap eax
    cmp r14d, 4
    jne .s3
    mov ecx, eax                ; syncsafe
    xor eax, eax
    mov edx, ecx
    and edx, 0x7F
    or eax, edx
    mov edx, ecx
    shr edx, 8
    and edx, 0x7F
    shl edx, 7
    or eax, edx
    mov edx, ecx
    shr edx, 16
    and edx, 0x7F
    shl edx, 14
    or eax, edx
    shr ecx, 24
    and ecx, 0x7F
    shl ecx, 21
    or eax, ecx
.s3:
    mov ebp, eax                ; byte del corpo
    lea rdi, [rbx + 10]
    lea rax, [rdi + rbp]
    cmp rax, r13
    ja .out
    mov eax, [rbx]
    mov esi, ebp
    call id3_frame
    lea rbx, [rbx + rbp + 10]
    jmp .f
.v2:                            ; v2.2: identificatori di 3 lettere, dimensione di 3 byte
    lea rax, [rbx + 6]
    cmp rax, r13
    ja .out
    cmp byte [rbx], 0
    je .out
    movzx ebp, byte [rbx + 3]
    shl ebp, 16
    movzx eax, byte [rbx + 4]
    shl eax, 8
    or ebp, eax
    movzx eax, byte [rbx + 5]
    or ebp, eax
    lea rdi, [rbx + 6]
    lea rax, [rdi + rbp]
    cmp rax, r13
    ja .out
    mov eax, [rbx]
    and eax, 0xFFFFFF
    cmp eax, 'TT2'
    jne .v2a
    mov eax, 'TIT2'
    jmp .v2c
.v2a:
    cmp eax, 'TP1'
    jne .v2b
    mov eax, 'TPE1'
    jmp .v2c
.v2b:
    cmp eax, 'TAL'
    jne .v2p
    mov eax, 'TALB'
    jmp .v2c
.v2p:
    cmp eax, 'PIC'
    jne .v2n
    mov eax, 'PIC2'
.v2c:
    mov esi, ebp
    call id3_frame
.v2n:
    lea rbx, [rbx + rbp + 6]
    jmp .v2
.out:
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; id3_frame: eax = identificatore, rdi = corpo, esi = byte
id3_frame:
    test esi, esi
    jz .r
    cmp eax, 'TIT2'
    je .tit
    cmp eax, 'TPE1'
    je .art
    cmp eax, 'TALB'
    je .alb
    cmp eax, 'APIC'
    je .apic
    cmp eax, 'PIC2'
    je .pic2
.r:
    ret
.tit:
    cmp qword [pl_title], 0
    jne .r
    call id3_text
    mov [pl_title], rax
    mov [pl_tlen], ecx
    ret
.art:
    cmp qword [pl_artist], 0
    jne .r
    call id3_text
    mov [pl_artist], rax
    mov [pl_arlen], ecx
    ret
.alb:
    cmp qword [pl_album], 0
    jne .r
    call id3_text
    mov [pl_album], rax
    mov [pl_allen], ecx
    ret
.apic:                          ; codifica, MIME\0, tipo, descrizione\0, dati
    cmp qword [pl_cover], 0
    jne .r
    lea r8, [rdi + rsi]
    movzx r9d, byte [rdi]
    inc rdi
.m:
    cmp rdi, r8
    jae .r
    cmp byte [rdi], 0
    lea rdi, [rdi + 1]
    jne .m
    inc rdi                     ; tipo
    jmp .desc
.pic2:                          ; v2.2: codifica, formato (3), tipo, descrizione, dati
    cmp qword [pl_cover], 0
    jne .r
    lea r8, [rdi + rsi]
    movzx r9d, byte [rdi]
    add rdi, 5
.desc:
    cmp r9d, 1                  ; descrizione: in UTF-16 finisce con due zeri allineati
    je .d16
    cmp r9d, 2
    je .d16
.d8:
    cmp rdi, r8
    jae .r
    cmp byte [rdi], 0
    lea rdi, [rdi + 1]
    jne .d8
    jmp .data
.d16:
    lea rax, [rdi + 1]
    cmp rax, r8
    jae .r
    cmp word [rdi], 0
    lea rdi, [rdi + 2]
    jne .d16
.data:
    mov rax, r8
    sub rax, rdi
    jle .r
    mov [pl_cover], rdi
    mov [pl_covlen], eax
    ret

; id3_text: rdi = corpo di un frame di testo (codifica, testo), esi = byte -> rax/ecx in mbuf (UTF-8)
id3_text:
    push rbx
    push r12
    push r13
    sub rsp, 320
    movzx ebx, byte [rdi]
    lea r12, [rdi + 1]
    lea r13, [rdi + rsi]
    mov rdi, rsp                ; testo convertito
    cmp ebx, 3
    je .u8
    test ebx, ebx
    je .lat
    ; UTF-16: con BOM (1) o big endian (2)
    xor r8d, r8d                ; 1 = big endian
    cmp ebx, 2
    jne .bom
    mov r8d, 1
    jmp .u16
.bom:
    lea rax, [r12 + 2]
    cmp rax, r13
    ja .done
    cmp word [r12], 0xFFFE      ; FE FF
    jne .le
    mov r8d, 1
.le:
    add r12, 2
.u16:
    lea rax, [r12 + 2]
    cmp rax, r13
    ja .done
    movzx eax, word [r12]
    add r12, 2
    test r8d, r8d
    jz .u1
    xchg al, ah
.u1:
    test eax, eax
    jz .done
    cmp eax, 0xD800             ; coppie surrogate
    jb .enc
    cmp eax, 0xDC00
    jae .enc
    lea rcx, [r12 + 2]
    cmp rcx, r13
    ja .done
    movzx ecx, word [r12]
    add r12, 2
    test r8d, r8d
    jz .u2
    xchg cl, ch
.u2:
    sub eax, 0xD800
    shl eax, 10
    sub ecx, 0xDC00
    add eax, ecx
    add eax, 0x10000
.enc:
    lea rcx, [rsp + 300]
    cmp rdi, rcx
    jae .done
    call utf8_put
    jmp .u16
.lat:
    cmp r12, r13
    jae .done
    movzx eax, byte [r12]
    inc r12
    test eax, eax
    jz .done
    lea rcx, [rsp + 300]
    cmp rdi, rcx
    jae .done
    call utf8_put
    jmp .lat
.u8:
    cmp r12, r13
    jae .done
    mov al, [r12]
    inc r12
    test al, al
    jz .done
    lea rcx, [rsp + 300]
    cmp rdi, rcx
    jae .done
    stosb
    jmp .u8
.done:
    mov rcx, rdi
    sub rcx, rsp
    mov rsi, rsp
    call mput
    add rsp, 320
    pop r13
    pop r12
    pop rbx
    ret

utf8_put:                       ; eax = carattere, rdi = dove -> rdi avanzato
    cmp eax, 0x80
    jae .2
    stosb
    ret
.2:
    cmp eax, 0x800
    jae .3
    mov edx, eax
    shr eax, 6
    or al, 0xC0
    stosb
    mov eax, edx
    and al, 0x3F
    or al, 0x80
    stosb
    ret
.3:
    mov edx, eax
    cmp eax, 0x10000
    jae .4
    shr eax, 12
    or al, 0xE0
    stosb
    jmp .t2
.4:
    shr eax, 18
    or al, 0xF0
    stosb
    mov eax, edx
    shr eax, 12
    and al, 0x3F
    or al, 0x80
    stosb
.t2:
    mov eax, edx
    shr eax, 6
    and al, 0x3F
    or al, 0x80
    stosb
    mov eax, edx
    and al, 0x3F
    or al, 0x80
    stosb
    ret

; ============================================================================
;  Codec audio
; ============================================================================
ac_none:
    xor eax, eax
    ret
ac_ok:
    xor eax, eax
    ret

pcm_start:
    xor eax, eax
    ret
; pcm_packet: campioni WAV (8 senza segno, 16/24/32 con segno) -> s16, al piu' 2 canali
pcm_packet:
    jmp pcm_conv

; ac_call: decodifica un pacchetto -> eax = campioni per canale, ecx = canali (in pcm)
;   rdi = pacchetto, esi = byte
ac_call:
    lea rdx, [pcm]
    cmp dword [pl_acodec], AC_PCM
    je pcm_conv
    mov eax, [pl_acodec]
    imul eax, 24
    lea rcx, [acodec_tab]
    jmp [rcx + rax + 8]

; pcm_conv: rdi = campioni WAV, esi = byte -> pcm
pcm_conv:
    push rbx
    push r12
    push r13
    mov ebx, [pl_bits]
    shr ebx, 3
    mov r12d, [pl_srcch]
    mov eax, ebx
    imul eax, r12d
    mov ecx, eax
    mov eax, esi
    xor edx, edx
    div ecx
    mov r13d, eax               ; campioni per canale
    lea r8, [pcm]
    mov r9d, [pl_ch]
    xor ecx, ecx                ; campione
.s:
    cmp ecx, r13d
    jae .d
    xor r10d, r10d              ; canale
.c:
    cmp r10d, r9d
    jae .sn
    mov eax, r10d
    imul eax, ebx
    lea r11, [rdi + rax]
    cmp ebx, 1
    je .b8
    cmp ebx, 2
    je .b16
    movzx eax, word [r11 + rbx - 2]     ; 24/32: i due byte alti
    jmp .w
.b16:
    movzx eax, word [r11]
    jmp .w
.b8:
    movzx eax, byte [r11]
    sub eax, 128
    shl eax, 8
.w:
    mov [r8], ax
    add r8, 2
    inc r10d
    jmp .c
.sn:
    mov eax, ebx
    imul eax, r12d
    add rdi, rax
    inc ecx
    jmp .s
.d:
    mov eax, r13d
    mov ecx, r9d
    pop r13
    pop r12
    pop rbx
    ret

mp3_start:
    call mp3_reset
    xor eax, eax
    ret
mp3_packet:
    call mp3_frame
    test eax, eax
    jnz .r
    mov eax, [pl_spf]           ; fotogramma rotto: silenzio della stessa durata
    mov ecx, eax
    imul ecx, [pl_srcch]
    lea rdi, [pcm]
    push rax
    push rcx
    xor eax, eax
    rep stosw
    pop rcx
    pop rax
    mov ecx, [pl_srcch]
.r:
    ret

opus_start:
    lea rdi, [opus_state]
    mov esi, 48000
    mov edx, 2
    call opus_decoder_init
    ret
opus_packet:
    mov rcx, rdx
    mov edx, esi
    mov rsi, rdi
    lea rdi, [opus_state]
    mov r8d, 5760
    xor r9d, r9d
    call opus_decode
    mov ecx, 2
    test eax, eax
    jns .r
    xor eax, eax
.r:
    ret

vorb_start:                     ; Vorbis: solo se vorbis.asm c'e' davvero
    mov eax, 1
    cmp byte [vorbis_ok], 0
    je .r
    mov rdi, [pl_ahdr]
    call vorbis_start
.r:
    ret
vorb_packet:                    ; ecx = canali in uscita: 1, 2 (oltre: mescolati) o tutti
    mov ecx, 65536
    jmp vorbis_packet

flac_packet:
    call flac_frame
    ret

aac_start:                      ; aac_init(stato, pl_ahdr, pl_ahlen); lo stato si alloca una volta
    mov rax, [aac_st]
    test rax, rax
    jnz .i
    mov rsi, [aac_state_size]
    add rsi, 4095
    and rsi, -4096
    xor edi, edi
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    jae .no
    mov [aac_st], rax
.i:
    mov rdi, rax
    mov rsi, [pl_ahdr]
    mov edx, [pl_ahlen]
    jmp aac_init
.no:
    mov eax, 1
    ret
aac_packet:                     ; aac_decode(stato, pacchetto, byte, uscita); rotto: silenzio
    mov rcx, rdx
    mov edx, esi
    mov rsi, rdi
    mov rdi, [aac_st]
    call aac_decode
    test eax, eax
    jns .r
    mov eax, [pl_spf]
    mov ecx, eax
    imul ecx, [pl_srcch]
    lea rdi, [pcm]
    push rax
    xor eax, eax
    rep stosw
    pop rax
    mov ecx, [pl_srcch]
.r:
    ret

; chconv: eax = campioni per canale in pcm, ecx = canali -> nei canali di pl_ch (1 o 2)
chconv:
    lea rdi, [pcm]
    cmp ecx, [pl_ch]
    je .r
    cmp ecx, 1
    jne .down
    mov ecx, eax                ; mono -> stereo, dal fondo
.m:
    dec ecx
    js .r
    movzx edx, word [rdi + rcx * 2]
    mov [rdi + rcx * 4], dx
    mov [rdi + rcx * 4 + 2], dx
    jmp .m
.down:
    cmp ecx, 8                  ; 3-8 canali -> stereo, mescolati (ordine FL FR FC LFE BL BR SL SR)
    ja .first
    cmp dword [pl_ch], 2
    je dmix
.first:                         ; altrimenti: i primi pl_ch
    push rbx
    mov r8d, ecx
    mov r9d, [pl_ch]
    xor ecx, ecx
    lea rsi, [pcm]
.d:
    cmp ecx, eax
    jae .dd
    mov edx, ecx
    imul edx, r8d
    movzx r10d, word [rsi + rdx * 2]
    mov edx, ecx
    imul edx, r9d
    mov [rdi + rdx * 2], r10w
    cmp r9d, 2
    jb .dn
    mov edx, ecx
    imul edx, r8d
    movzx r10d, word [rsi + rdx * 2 + 2]
    mov edx, ecx
    imul edx, r9d
    mov [rdi + rdx * 2 + 2], r10w
.dn:
    inc ecx
    jmp .d
.dd:
    pop rbx
.r:
    ret

; dmix: eax = campioni per canale in pcm, ecx = canali (3-8) -> stereo in pcm (sul posto:
;   ogni uscita sta prima del suo ingresso). Pesi x1024: davanti 1, centro e dietro 0,707, LFE no;
;   divisi per la somma, cosi' non si satura mai.
dmix:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r15d, eax
    mov r13d, ecx
    lea ebx, [rcx - 3]
    cmp ecx, 4                  ; AAC a 4 canali: FL FR FC BC (WAV e FLAC: FL FR BL BR)
    jne .rw
    cmp dword [pl_acodec], AC_AAC
    jne .rw
    mov ebx, 6
.rw:
    lea rax, [dm_div]
    mov ebp, [rax + rbx * 4]
    shl ebx, 5
    lea r12, [dm_w]
    add r12, rbx
    lea rsi, [pcm]
    xor r8d, r8d
.s:
    cmp r8d, r15d
    jae .e
    mov r9d, r8d
    imul r9d, r13d
    lea r9, [rsi + r9 * 2]
    xor r10d, r10d
    xor r11d, r11d
    xor ecx, ecx
.c:
    movsx edi, word [r9 + rcx * 2]
    movsx r14d, word [r12 + rcx * 4]
    imul r14d, edi
    add r10d, r14d
    movsx r14d, word [r12 + rcx * 4 + 2]
    imul r14d, edi
    add r11d, r14d
    inc ecx
    cmp ecx, r13d
    jb .c
    mov eax, r10d
    cdq
    idiv ebp
    mov [rsi + r8 * 4], ax
    mov eax, r11d
    cdq
    idiv ebp
    mov [rsi + r8 * 4 + 2], ax
    inc r8d
    jmp .s
.e:
    mov eax, r15d
    mov ecx, 2
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ============================================================================
;  pl_stream: edi = da dove (ms), rsi = funzione(rdi = s16, esi = byte) -> eax != 0 per smettere
; ============================================================================
pl_stream:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 40                 ; [rsp] T, +4 fine, +8 posizione, +12 campioni, +16 funzione
    mov [rsp + 16], rsi
    cmp dword [pl_an], 0
    je .done
    mov eax, edi
    mov ecx, [pl_rate]
    imul rax, rcx
    xor edx, edx
    mov ecx, 1000
    div rcx
    add eax, [pl_preskip]
    mov [rsp], eax
    mov eax, [pl_end]
    test eax, eax
    jg .e0
    mov eax, 0x7FFFFFFF
.e0:
    mov [rsp + 4], eax
    ; da quale pacchetto: l'ultimo con inizio noto <= T - pre-rollio
    mov eax, [pl_acodec]
    imul eax, 24
    lea rcx, [acodec_tab]
    mov ecx, [rcx + rax + 16]
    mov ebx, [rsp]
    sub ebx, ecx
    mov r14, [pl_atab]
    xor r15d, r15d
    xor eax, eax
    xor edx, edx
.f:
    cmp edx, [pl_an]
    jae .fd
    mov r8d, edx
    shl r8, 4
    mov r9d, [r14 + r8 + 12]
    cmp r9d, -1
    je .fn
    cmp r9d, ebx
    jg .fd
    mov r15d, edx
    mov eax, r9d
.fn:
    inc edx
    jmp .f
.fd:
    mov [rsp + 8], eax
    mov eax, [pl_acodec]
    imul eax, 24
    lea rcx, [acodec_tab]
    call [rcx + rax]
    test eax, eax
    jnz .done
    cmp dword [pl_acodec], AC_VORBIS    ; Vorbis: il primo pacchetto non da' campioni, serve
    jne .loop                           ; quello prima perche' il pacchetto scelto esca intero
    test r15d, r15d
    jz .loop
    lea eax, [r15 - 1]
    shl rax, 4
    mov rdi, [r14 + rax]
    mov esi, [r14 + rax + 8]
    call ac_call
.loop:
    cmp r15d, [pl_an]
    jae .done
    mov eax, r15d
    shl rax, 4
    mov rdi, [r14 + rax]
    mov esi, [r14 + rax + 8]
    inc r15d
    call ac_call
    test eax, eax
    jle .loop
    mov [rsp + 12], eax
    call chconv
    mov eax, [rsp + 8]          ; a = max(posizione, T)
    cmp eax, [rsp]
    jge .a1
    mov eax, [rsp]
.a1:
    mov edx, [rsp + 8]          ; b = min(posizione + n, fine)
    add edx, [rsp + 12]
    cmp edx, [rsp + 4]
    jle .b1
    mov edx, [rsp + 4]
.b1:
    cmp edx, eax
    jle .nw
    sub edx, eax
    sub eax, [rsp + 8]
    imul eax, [pl_ch]
    imul edx, [pl_ch]
    lea rdi, [pcm]
    lea rdi, [rdi + rax * 2]
    lea esi, [rdx * 2]
    call [rsp + 16]
    test eax, eax
    jnz .done
.nw:
    mov eax, [rsp + 12]
    add [rsp + 8], eax
    mov eax, [rsp + 8]
    cmp eax, [rsp + 4]
    jl .loop
.done:
    add rsp, 40
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ============================================================================
;  Video
; ============================================================================
vc_no:
    xor eax, eax
    ret
vc_nop:
    ret
vp8_key:
    movzx eax, byte [rdi]
    not eax
    and eax, 1
    ret
vp8_dec:
    jmp vp8_decode
vp8_planes:
    xor eax, eax
    cmp dword [vp8_shown], 0
    je .r
    mov rax, [vp8_y]
    mov [rdi], rax
    mov rax, [vp8_u]
    mov [rdi + 8], rax
    mov rax, [vp8_v]
    mov [rdi + 16], rax
    mov rax, [vp8_ys]
    mov [rdi + 24], rax
    mov rax, [vp8_uvs]
    mov [rdi + 32], rax
    mov eax, [vp8_w]
    mov [rdi + 40], rax
    mov eax, [vp8_h]
    mov [rdi + 48], rax
    mov eax, 1
.r:
    ret
vp9_dec:
    xor edx, edx
    jmp vp9_decode_chunk
; ---------------------------------------------------------------- H.264 (h264.asm)
; hv_open: rdi = avcC, esi = byte (0: NAL con prefisso di 4 byte) -> eax = 0, o -1.
;   Il decodificatore di prima si butta (ce n'e' uno solo: Raganella o un <video> di girino)
hv_open:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13d, esi
    mov rdi, [hv_dec_p]
    test rdi, rdi
    jz .nw
    call h264_free
    mov qword [hv_dec_p], 0
.nw:
    call h264_new
    test rax, rax
    jz .no
    mov [hv_dec_p], rax
    mov dword [hv_nallen], 4
    cmp r13d, 7
    jb .ok
    movzx eax, byte [r12 + 4]
    and eax, 3
    inc eax
    mov [hv_nallen], eax
    mov rdi, [hv_dec_p]
    mov rsi, r12
    mov edx, r13d
    call h264_avcc
    test eax, eax
    jnz .no
.ok:
    xor eax, eax
    jmp .r
.no:
    mov eax, -1
.r:
    pop r13
    pop r12
    pop rbx
    ret
hv_key:                         ; rdi = campione (NAL con prefisso) -> eax = 1 se c'e' un IDR
    mov ecx, [hv_nallen]
    mov esi, esi
    lea r8, [rdi + rsi]
.l:
    lea r9, [rdi + rcx]
    cmp r9, r8
    jae .no
    xor edx, edx
.b:
    shl edx, 8
    movzx eax, byte [rdi]
    or edx, eax
    inc rdi
    cmp rdi, r9
    jb .b
    cmp rdi, r8
    jae .no
    movzx eax, byte [rdi]
    and eax, 31
    cmp eax, 5
    je .y
    add rdi, rdx
    jc .no
    jmp .l
.y:
    mov eax, 1
    ret
.no:
    xor eax, eax
    ret
hv_dec:                         ; un'unita' d'accesso intera; un errore non ferma il video
    mov edx, esi
    mov rsi, rdi
    mov rdi, [hv_dec_p]
    xor ecx, ecx
    mov r8d, 3
    call h264_decode
    xor eax, eax
    ret
hv_dec_chk:                     ; come hv_dec, ma -> eax = esito di h264_decode (0 / -1)
    mov edx, esi
    mov rsi, rdi
    mov rdi, [hv_dec_p]
    xor ecx, ecx
    mov r8d, 3
    jmp h264_decode
hv_reset:
    mov rdi, [hv_dec_p]
    call h264_flush
.d:
    mov rdi, [hv_dec_p]
    call h264_frame
    test rax, rax
    jnz .d
    ret
; hv_planes: rdi = 7 qword -> eax = 1 con l'ultima figura uscita, copiata (I420 compatto) in hv_buf
hv_planes:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov [rsp], rdi
    xor r12d, r12d
.f:
    mov rdi, [hv_dec_p]
    call h264_frame
    test rax, rax
    jz .fd
    mov r12, rax
    cmp dword [hv_one], 0
    je .f
.fd:
    xor eax, eax
    test r12, r12
    jz .out
    mov r13d, [r12 + PIC_CROP_W]
    mov r14d, [r12 + PIC_CROP_H]
    test r13d, r13d
    jz .out
    test r14d, r14d
    jz .out
    mov eax, r13d               ; byte: w*h + 2 * (w/2)*(h/2)
    imul eax, r14d
    lea ecx, [r13 + 1]
    shr ecx, 1
    lea edx, [r14 + 1]
    shr edx, 1
    imul ecx, edx
    lea rbx, [rax + rcx * 2]
    cmp rbx, [hv_cap]
    jbe .have
    mov rdi, [hv_buf]
    test rdi, rdi
    jz .nf
    mov rsi, [hv_cap]
    SYS 11
.nf:
    lea rsi, [rbx + 0xFFFF]
    and rsi, -65536
    mov [hv_cap], rsi
    xor edi, edi
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    jb .ok
    xor eax, eax
    mov [hv_buf], rax
    mov [hv_cap], rax
    jmp .out
.ok:
    mov [hv_buf], rax
.have:
    mov rdi, [hv_buf]
    mov rbp, [rsp]
    mov [rbp], rdi              ; y
    mov [rbp + 24], r13         ; passo y
    mov [rbp + 40], r13         ; larghezza
    mov [rbp + 48], r14         ; altezza
    mov rsi, [r12 + PIC_Y]      ; luma
    movsxd rdx, dword [r12 + PIC_STRIDE]
    mov eax, [r12 + PIC_CROP_T]
    imul rax, rdx
    add rsi, rax
    movsxd rax, dword [r12 + PIC_CROP_L]
    add rsi, rax
    mov r8d, r13d
    mov r9d, r14d
    call .copy
    lea r15d, [r13 + 1]         ; croma: meta' per lato
    shr r15d, 1
    mov [rbp + 32], r15
    xor ebx, ebx
.c:
    mov [rbp + 8 + rbx * 8], rdi
    mov rsi, [r12 + PIC_U]
    test ebx, ebx
    jz .cu
    mov rsi, [r12 + PIC_V]
.cu:
    movsxd rdx, dword [r12 + PIC_CSTRIDE]
    mov eax, [r12 + PIC_CROP_T]
    shr eax, 1
    imul rax, rdx
    add rsi, rax
    mov eax, [r12 + PIC_CROP_L]
    shr eax, 1
    add rsi, rax
    mov r8d, r15d
    lea r9d, [r14 + 1]
    shr r9d, 1
    call .copy
    inc ebx
    cmp ebx, 2
    jb .c
    mov eax, 1
.out:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
; .copy: rsi = sorgente, rdx = suo passo, rdi = destinazione (avanza), r8d = larghezza, r9d = righe
.copy:
    test r9d, r9d
    jz .cr
    push rsi
    mov ecx, r8d
    rep movsb
    pop rsi
    add rsi, rdx
    dec r9d
    jmp .copy
.cr:
    ret

%macro VCALL 1                  ; chiama la funzione %1 (0 chiave, 1 decodifica, 2 piani, 3 azzera)
    mov eax, [pl_vcodec]
    shl eax, 5
    lea r11, [vcodec_tab]
    call [r11 + rax + %1 * 8]
%endmacro

; pl_video: edi = ms -> eax = 1 se c'e' un fotogramma nuovo in pl_vpix
pl_video:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    cmp dword [pl_vn], 0
    je .none
    mov r12, [pl_vtab]
    mov r13d, [pl_vn]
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
    mov r15d, -1                ; da dove (-1 = da un chiave)
    mov eax, [pl_vcur]
    test eax, eax
    js .key
    cmp eax, r14d
    je .none
    jg .key
    lea r15d, [rax + 1]
.key:
    mov ebp, r14d               ; ultimo chiave <= t
.kl:
    test ebp, ebp
    jz .kd
    mov eax, ebp
    shl eax, 4
    mov rdi, [r12 + rax]
    mov esi, [r12 + rax + 8]
    VCALL 0
    test eax, eax
    jnz .kd
    dec ebp
    jmp .kl
.kd:
    test r15d, r15d             ; dal seguente, se il chiave non e' piu' avanti
    js .from
    cmp ebp, r15d
    jle .go
.from:
    mov r15d, ebp
    VCALL 3
.go:
    xor ebx, ebx                ; mostrato almeno uno?
.dl:
    cmp r15d, r14d
    jg .dd
    mov eax, r15d
    shl eax, 4
    mov rdi, [r12 + rax]
    mov esi, [r12 + rax + 8]
    VCALL 1
    test eax, eax
    jnz .derr
    mov [pl_vcur], r15d
    lea rdi, [vplanes]
    VCALL 2
    or ebx, eax
    inc r15d
    jmp .dl
.derr:
    mov dword [pl_vcur], -1
.dd:
    test ebx, ebx
    jz .none
    call yuv_argb
    mov eax, 1
    jmp .out
.none:
    xor eax, eax
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; pl_vdump: decodifica tutto il video in ordine e scrive ogni fotogramma (I420 compatto,
;   larghezza x altezza visibili) sull'uscita standard -> eax = 0
pl_vdump:
    push rbx
    push r12
    push r13
    sub rsp, 8
    mov dword [hv_one], 1
    VCALL 3
    xor ebx, ebx
.l:
    cmp ebx, [pl_vn]
    jae .end
    mov eax, ebx
    shl rax, 4
    add rax, [pl_vtab]
    mov rdi, [rax]
    mov esi, [rax + 8]
    inc ebx
    test rdi, rdi
    jz .l
    VCALL 1
.w:
    lea rdi, [vplanes]
    VCALL 2
    test eax, eax
    jz .l
    call .put
    jmp .w
.end:
    cmp dword [pl_vcodec], VC_H264  ; le figure ancora nel decodificatore
    jne .out
    mov rdi, [hv_dec_p]
    call h264_flush
.e:
    lea rdi, [vplanes]
    call hv_planes
    test eax, eax
    jz .out
    call .put
    jmp .e
.out:
    mov dword [hv_one], 0
    xor eax, eax
    add rsp, 8
    pop r13
    pop r12
    pop rbx
    ret
.put:                           ; i tre piani di vplanes, riga per riga
    xor r12d, r12d
.p:
    mov r13d, [vplanes + 48]
    mov rsi, [vplanes + r12 * 8]
    mov rdx, [vplanes + 40]
    test r12d, r12d
    jz .r
    add r13d, 1
    shr r13d, 1
    mov rdx, [vplanes + 40]
    add rdx, 1
    shr rdx, 1
.r:
    test r13d, r13d
    jz .pn
    push rsi
    push rdx
    mov edi, 1
.wr:
    push rsi
    push rdx
    SYS 1
    pop rdx
    pop rsi
    test rax, rax
    jle .wd
    add rsi, rax
    sub rdx, rax
    jnz .wr
.wd:
    pop rdx
    pop rsi
    mov rax, [vplanes + 24]
    test r12d, r12d
    jz .st
    mov rax, [vplanes + 32]
.st:
    add rsi, rax
    dec r13d
    jmp .r
.pn:
    inc r12d
    cmp r12d, 3
    jb .p
    ret

; yuv_argb: vplanes (I420) -> pl_vpix (BT.601, gamma ridotta), pl_vw/pl_vh
yuv_argb:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12d, [vplanes + 40]
    mov r13d, [vplanes + 48]
    test r12d, r12d
    jz .out
    test r13d, r13d
    jz .out
    cmp r12d, 4096
    ja .out
    cmp r13d, 4096
    ja .out
    mov [pl_vw], r12d
    mov [pl_vh], r13d
    mov eax, r12d
    imul eax, r13d
    shl rax, 2
    cmp rax, [pl_vcap]
    jbe .have
    mov rsi, rax
    add rsi, 0xFFFF
    and rsi, -65536
    push rsi
    mov rdi, [pl_vpix]
    test rdi, rdi
    jz .nf
    push rsi
    mov rsi, [pl_vcap]
    SYS 11
    pop rsi
.nf:
    xor edi, edi
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    SYS 9
    pop rsi
    cmp rax, -4096
    jae .out
    mov [pl_vpix], rax
    mov [pl_vcap], rsi
.have:
    xor r14d, r14d
.row:
    cmp r14d, r13d
    jae .out
    mov eax, r14d
    imul eax, r12d
    mov rdi, [pl_vpix]
    lea rdi, [rdi + rax * 4]
    mov eax, r14d
    imul rax, [vplanes + 24]
    mov rsi, [vplanes]
    add rsi, rax
    mov eax, r14d
    shr eax, 1
    imul rax, [vplanes + 32]
    mov r8, [vplanes + 8]
    add r8, rax
    mov r9, [vplanes + 16]
    add r9, rax
    xor ecx, ecx
.px:
    cmp ecx, r12d
    jae .rn
    movzx eax, byte [rsi + rcx]
    sub eax, 16
    imul eax, eax, 298
    add eax, 128
    mov edx, ecx
    shr edx, 1
    movzx r10d, byte [r8 + rdx]
    sub r10d, 128
    movzx r11d, byte [r9 + rdx]
    sub r11d, 128
    imul edx, r11d, 409
    add edx, eax
    sar edx, 8
    call .clamp
    mov ebp, edx
    shl ebp, 16
    imul edx, r10d, -100
    imul r15d, r11d, -208
    add edx, r15d
    add edx, eax
    sar edx, 8
    call .clamp
    shl edx, 8
    or ebp, edx
    imul edx, r10d, 516
    add edx, eax
    sar edx, 8
    call .clamp
    or ebp, edx
    or ebp, 0xFF000000
    mov [rdi + rcx * 4], ebp
    inc ecx
    jmp .px
.rn:
    inc r14d
    jmp .row
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.clamp:
    cmp edx, 255
    jbe .cr
    sar edx, 31
    not edx
    and edx, 255
.cr:
    ret
