; =============================================================================
;  Girino - raganella.asm: Raganella, il lettore di musica e video
;
;    raganella [file|cartella]           la finestra: elenco di riproduzione della cartella (misto)
;    raganella --pcm FILE [ms] > raw      l'audio come lo suonerebbe (s16, canali e Hz del file)
;    raganella --info FILE                codifica, frequenza, canali, durata, metadati, video
;    raganella --flac FILE > raw          FLAC: i campioni veri in int32, tutti i canali (prove)
;    raganella --pcmraw FILE [ms] > raw   come --pcm ma con tutti i canali, senza mescolarli (prove)
;    raganella --yuv FILE > yuv           il video: ogni fotogramma in I420, in ordine (prove)
;    raganella --shot FILE [L A [ms]]     disegna senza finestra (come --shot di girino)
;
;  Musica: copertina (APIC, METADATA_BLOCK_PICTURE, PICTURE di FLAC, decodificata come in Loto),
;  titolo/artista/album (ID3v2, commenti Vorbis/Opus, FLAC), elenco della cartella. Video: il
;  fotogramma scalato alla finestra; la barra compare muovendo il mouse e sparisce dopo 2,5 s.
;  L'audio lo suona un processo figlio su /dev/dsp (player.asm decodifica); volume e posizione
;  stanno in una pagina condivisa: il figlio applica il volume ai campioni e scrive quanti ne ha
;  suonati la scheda (scritti - SNDCTL_DSP_GETODELAY), che e' l'orologio anche del video. In pausa
;  o cercando, il figlio si ferma e la coda della scheda si svuota; si riparte da li'.
;  Contenitori e codec: le tabelle di player.asm (vedi la sua intestazione per MP4/AAC/H.264).
; =============================================================================
bits 64
default rel
%include "g.inc"

extern ap_open, ap_run, ap_title, ap_fullscreen, ap_dirty, ap_quit, ap_now, ap_shared
extern ap_w, ap_h, ap_ptr_x, ap_ptr_y, ap_mods, ap_btn, ap_dbl, ap_full, ap_xfd
extern ap_cb_draw, ap_cb_key, ap_cb_button, ap_cb_motion, ap_cb_wheel, ap_cb_tick
extern ap_rect, ap_text, ap_textz, ap_textw, ap_maxw, ap_icon, ap_button, ap_slider, ap_disc
extern ap_zone_reset, ap_zone_add, ap_zone_hit, ap_zone_fx
extern ap_blit, ap_bl_src, ap_bl_sw, ap_bl_sh, ap_bl_x, ap_bl_y, ap_bl_w, ap_bl_h, ap_bl_q, ap_bl_alpha
extern ap_fmt_num, ap_fmt_time, ap_shot, ap_list_dir, ap_files, ap_nfiles, ap_cur, ap_basename
extern clip_y0, clip_y1
extern read_file, page_reset, cstr_len, parse_uint, img_decode, img_free
extern out_str, out_cstr, out_num, out_char, out_flush
extern pl_open, pl_stream, pl_video, pl_err_msg, pl_cname
extern pl_acodec, pl_rate, pl_ch, pl_srcch, pl_an, pl_dur, pl_vcodec, pl_vw, pl_vh, pl_vn, pl_vpix
extern pl_warn, pl_vdump
extern pl_title, pl_tlen, pl_artist, pl_arlen, pl_album, pl_allen, pl_cover, pl_covlen
extern flac_scan, flac_frame, flac_raw, vorbis_raw, pl_rawch

global raganella_main

BAR         equ 76              ; barra dei comandi
ROWH        equ 22
C_BAR       equ 0x2E6B3F
C_BG        equ 0x1B1F1C
C_BTN       equ 0x3E8A54
C_SEL       equ 0x2F7D4A
C_TXT       equ 0xE8EEE9
C_DIM       equ 0x9AA89E
Z_PLAY      equ 1
Z_PREV      equ 2
Z_NEXT      equ 3
Z_SEEK      equ 4
Z_VOL       equ 5
Z_MUTE      equ 6
Z_FULL      equ 7
Z_ROW       equ 100             ; righe dell'elenco: Z_ROW + indice visibile
; pagina condivisa con il figlio che suona
SH_VOL      equ 0               ; volume 0..100 (0 anche se muto)
SH_STATUS   equ 4               ; 1 = suona, 2 = finito, 3 = niente scheda
SH_WR       equ 8               ; campioni scritti
SH_PLAYED   equ 16              ; campioni gia' suonati dalla scheda
SH_STAMP    equ 24              ; quando (ms) e' stato scritto SH_PLAYED

section .rodata
rag_exts:   db "mp3", 0, "ogg", 0, "oga", 0, "opus", 0, "flac", 0, "wav", 0, "webm", 0, "mkv", 0
            db "mp4", 0, "m4a", 0, "m4v", 0, "mov", 0, "aac", 0, 0
s_pcm:      db "--pcm", 0
s_info:     db "--info", 0
s_pcmraw:   db "--pcmraw", 0
s_flac:     db "--flac", 0
s_shot:     db "--shot", 0
s_yuv:      db "--yuv", 0
s_title:    db "Raganella", 0
s_appid:    db "raganella", 0
s_sfx:      db " - Raganella", 0
s_dsp:      db "/dev/dsp", 0
s_none:     db "Nessun brano", 0
s_hint:     db "raganella FILE o CARTELLA: MP3, AAC/M4A, Ogg Vorbis e Opus, FLAC, WAV, WebM, MP4", 0
s_nodsp:    db "  (senza scheda audio)", 0
s_khz:      db " Hz  ", 0
s_ch1:      db "mono", 0
s_ch2:      db "stereo", 0
s_chn:      db " canali", 0
s_i_warn:   db "avviso ", 0
s_sl:       db " / ", 0
s_i_codec:  db "audio ", 0
s_i_rate:   db " Hz, canali ", 0
s_i_dur:    db "durata ms ", 0
s_i_title:  db "titolo ", 0
s_i_artist: db "artista ", 0
s_i_album:  db "album ", 0
s_i_cover:  db "copertina byte ", 0
s_i_video:  db "video ", 0
s_i_x:      db "x", 0
s_i_fr:     db " fotogrammi ", 0
s_i_err:    db "errore: ", 0
s_vp:       db "VP8", 0, "VP9", 0, "H.264", 0

section .bss
alignb 8
sh:         resq 1              ; pagina condivisa
cpid:       resd 1              ; figlio che suona (0 = nessuno)
playing:    resd 1              ; 1 = in riproduzione (anche se senza audio)
base_ms:    resd 1              ; posizione da cui e' partito il figlio (o l'orologio)
alignb 8
t_start:    resq 1              ; quando (ms) e' partito
last_move:  resq 1
loaded:     resd 1              ; 1 = brano aperto
lerr:       resd 1              ; errore dell'ultimo brano
vol:        resd 1
muted:      resd 1
nodsp:      resd 1              ; 1 = non c'e' /dev/dsp: si va con l'orologio
seekdrag:   resd 1              ; 1 = si trascina sulla barra
seek_prev:  resd 1              ; ms mostrati durante il trascinamento
voldrag:    resd 1
alignb 8
cov_pix:    resq 1
cov_w:      resd 1
cov_h:      resd 1
list_top:   resd 1              ; prima riga dell'elenco mostrata
shot_ms:    resd 1
dsp_fd:     resd 1
ints:       resd 4
tbuf:       resb 512
tlen:       resd 1
nbuf:       resb 64

section .text

raganella_main:
    push rbx
    push r12
    push r13
    push r14
    mov r12d, edi
    mov r13, rsi
    mov edi, 4096
    call ap_shared
    mov [sh], rax
    mov dword [vol], 80
    mov dword [rax + SH_VOL], 80
    cmp r12d, 3
    jb .win
    mov rdi, [r13 + 8]
    lea rsi, [s_pcm]
    call streq
    je .pcm
    mov rdi, [r13 + 8]
    lea rsi, [s_pcmraw]
    call streq
    jne .npr
    mov byte [vorbis_raw], 1    ; tutti i canali (Vorbis) e nessun limite a 2 in player.asm
    mov byte [pl_rawch], 1
    jmp .pcm
.npr:
    mov rdi, [r13 + 8]
    lea rsi, [s_info]
    call streq
    je .info
    mov rdi, [r13 + 8]
    lea rsi, [s_flac]
    call streq
    je .flac
    mov rdi, [r13 + 8]
    lea rsi, [s_shot]
    call streq
    je .shot
    mov rdi, [r13 + 8]
    lea rsi, [s_yuv]
    call streq
    je .yuv
.win:
    call set_cbs
    cmp r12d, 2
    jb .nof
    mov rdi, [r13 + 8]
    lea rsi, [rag_exts]
    call ap_list_dir
.nof:
    lea rdi, [s_title]
    lea rsi, [s_appid]
    mov edx, 760
    mov ecx, 520
    call ap_open
    test eax, eax
    jnz .bye
    mov dword [playing], 1
    call load_cur
    call ap_run
    call stop_child
.bye:
    xor edi, edi
    SYS 231
.pcm:                           ; --pcm FILE [ms]
    mov rdi, [r13 + 16]
    call open_file
    test eax, eax
    jnz .err
    xor ebx, ebx
    cmp r12d, 4
    jb .p1
    mov rdi, [r13 + 24]
    call num_arg
    mov ebx, eax
.p1:
    mov edi, ebx
    lea rsi, [out_sink]
    call pl_stream
    xor edi, edi
    SYS 231
.flac:                          ; --flac FILE: tutti i fotogrammi, int32 veri
    mov rdi, [r13 + 16]
    call read_file
    test rax, rax
    jz .err1
    mov rbx, rax
    mov r14, rdx
    mov rdi, rax
    mov rsi, rdx
    xor edx, edx
    call flac_scan
    test eax, eax
    jz .err1
    mov r12d, eax
    mov edi, eax
    shl rdi, 4
    call perm_alloc_
    mov r13, rax
    mov rdi, rbx
    mov rsi, r14
    mov rdx, r13
    call flac_scan
    mov dword [flac_raw], 1
    xor ebx, ebx
.fl:
    cmp ebx, r12d
    jae .fd
    mov eax, ebx
    shl eax, 4
    mov rdi, [r13 + rax]
    mov esi, [r13 + rax + 8]
    mov rdx, [fbuf]
    call flac_frame
    test eax, eax
    jz .fbad
    imul eax, ecx
    lea esi, [rax * 4]
    mov rdi, [fbuf]
    call out_sink
.fbad:
    inc ebx
    jmp .fl
.fd:
    xor edi, edi
    SYS 231
.err1:
    mov eax, 1
.err:
    mov edi, eax
    SYS 231
.info:
    mov rdi, [r13 + 16]
    call open_file
    mov ebx, eax
    call print_info
    mov edi, ebx
    SYS 231
.yuv:                           ; --yuv FILE: tutti i fotogrammi in I420 (prove)
    mov rdi, [r13 + 16]
    call open_file
    mov ebx, eax
    test eax, eax
    jnz .yv
    call pl_vdump
.yv:
    mov edi, ebx
    SYS 231
.shot:                          ; --shot FILE [L A [ms]]
    call set_cbs
    mov rdi, [r13 + 16]
    lea rsi, [rag_exts]
    call ap_list_dir
    call load_cur
    call stop_child
    mov dword [playing], 0
    mov ebx, 760
    mov r14d, 520
    cmp r12d, 5
    jb .sh
    mov rdi, [r13 + 24]
    call num_arg
    mov ebx, eax
    mov rdi, [r13 + 32]
    call num_arg
    mov r14d, eax
    cmp r12d, 6
    jb .sh
    mov rdi, [r13 + 40]
    call num_arg
    mov [base_ms], eax
    mov edi, eax
    call pl_video
.sh:
    mov edi, ebx
    mov esi, r14d
    call ap_shot
    xor edi, edi
    SYS 231

section .bss
alignb 8
fbuf:   resq 1
section .text
perm_alloc_:                    ; rdi = byte -> rax (mmap)
    mov rsi, rdi
    xor edi, edi
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    SYS 9
    push rax
    mov esi, 65536 * 8 * 4      ; e il buffer d'uscita di --flac
    xor edi, edi
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    SYS 9
    mov [fbuf], rax
    pop rax
    ret

set_cbs:
    lea rax, [draw]
    mov [ap_cb_draw], rax
    lea rax, [on_key]
    mov [ap_cb_key], rax
    lea rax, [on_button]
    mov [ap_cb_button], rax
    lea rax, [on_motion]
    mov [ap_cb_motion], rax
    lea rax, [on_wheel]
    mov [ap_cb_wheel], rax
    lea rax, [on_tick]
    mov [ap_cb_tick], rax
    ret

streq:                          ; rdi, rsi = stringhe C -> ZF se uguali
.l:
    mov al, [rdi]
    cmp al, [rsi]
    jne .r
    test al, al
    jz .r
    inc rdi
    inc rsi
    jmp .l
.r:
    ret

num_arg:                        ; rdi = stringa C -> eax
    push rdi
    call cstr_len
    pop rsi
    lea rdx, [rsi + rax]
    jmp parse_uint

; out_sink: rdi = dati, esi = byte -> scritti su stdout; eax = 0 (continua)
out_sink:
    mov rdx, rsi
    mov edx, esi
    mov rsi, rdi
.w:
    test edx, edx
    jle .d
    mov edi, 1
    push rsi
    push rdx
    SYS 1
    pop rdx
    pop rsi
    test rax, rax
    jle .e
    add rsi, rax
    sub edx, eax
    jmp .w
.d:
    xor eax, eax
    ret
.e:
    mov eax, 1
    ret

; open_file: rdi = percorso -> eax = 0 o errore di pl_open (arena della pagina azzerata prima)
open_file:
    push rbx
    mov rbx, rdi
    call page_reset
    mov rdi, rbx
    call read_file
    test rax, rax
    jz .no
    mov rdi, rax
    mov rsi, rdx
    call pl_open
    pop rbx
    ret
.no:
    mov eax, 1
    pop rbx
    ret

; print_info: ebx = errore
print_info:
    test ebx, ebx
    jz .ok
    lea rsi, [s_i_err]
    call out_cstr
    mov rax, [pl_err_msg]
    lea rcx, [pl_err_msg]
    mov rsi, [rcx + rbx * 8]
    call out_cstr
    mov al, 10
    call out_char
    jmp .fl
.ok:
    cmp dword [pl_an], 0
    je .nv0
    lea rsi, [s_i_codec]
    call out_cstr
    mov eax, [pl_acodec]
    lea rcx, [pl_cname]
    mov rsi, [rcx + rax * 8]
    call out_cstr
    mov al, ' '
    call out_char
    mov eax, [pl_rate]
    call out_num
    lea rsi, [s_i_rate]
    call out_cstr
    mov eax, [pl_srcch]
    call out_num
    mov al, 10
    call out_char
.nv0:
    mov rsi, [pl_warn]
    test rsi, rsi
    jz .nw
    push rsi
    lea rsi, [s_i_warn]
    call out_cstr
    pop rsi
    call out_cstr
    mov al, 10
    call out_char
.nw:
    lea rsi, [s_i_dur]
    call out_cstr
    mov eax, [pl_dur]
    call out_num
    mov al, 10
    call out_char
    lea rsi, [s_i_title]
    mov rdi, [pl_title]
    mov ecx, [pl_tlen]
    call .kv
    lea rsi, [s_i_artist]
    mov rdi, [pl_artist]
    mov ecx, [pl_arlen]
    call .kv
    lea rsi, [s_i_album]
    mov rdi, [pl_album]
    mov ecx, [pl_allen]
    call .kv
    cmp qword [pl_cover], 0
    je .nc
    lea rsi, [s_i_cover]
    call out_cstr
    mov eax, [pl_covlen]
    call out_num
    mov rdi, [pl_cover]
    mov esi, [pl_covlen]
    call img_decode
    test rax, rax
    jz .nc1
    push rcx
    push rdx
    mov al, ' '
    call out_char
    pop rax
    call out_num
    lea rsi, [s_i_x]
    call out_cstr
    pop rax
    call out_num
.nc1:
    mov al, 10
    call out_char
.nc:
    cmp dword [pl_vn], 0
    je .fl
    lea rsi, [s_i_video]
    call out_cstr
    call vname
    call out_cstr
    mov al, ' '
    call out_char
    mov eax, [pl_vw]
    call out_num
    lea rsi, [s_i_x]
    call out_cstr
    mov eax, [pl_vh]
    call out_num
    lea rsi, [s_i_fr]
    call out_cstr
    mov eax, [pl_vn]
    call out_num
    mov al, 10
    call out_char
.fl:
    call out_flush
    ret
.kv:
    test rdi, rdi
    jz .kr
    push rdi
    push rcx
    call out_cstr
    pop rdx
    pop rsi
    call out_str
    mov al, 10
    call out_char
.kr:
    ret

vname:                          ; -> rsi = nome del codec video
    lea rsi, [s_vp]
    mov ecx, [pl_vcodec]        ; (lodsb cambia al: il contatore sta in ecx)
.l:
    dec ecx
    jle .r
.s:
    lodsb
    test al, al
    jnz .s
    jmp .l
.r:
    ret

; ============================================================================
;  Riproduzione
; ============================================================================
; load_cur: apre ap_files[ap_cur]: copertina, titolo, primo fotogramma; se playing, suona
load_cur:
    push rbx
    call stop_child
    mov dword [loaded], 0
    mov dword [base_ms], 0
    mov dword [list_top], -1
    mov rdi, [cov_pix]
    test rdi, rdi
    jz .nc
    mov esi, [cov_w]
    imul esi, [cov_h]
    call img_free
    mov qword [cov_pix], 0
.nc:
    cmp dword [ap_nfiles], 0
    je .out
    mov ecx, [ap_cur]
    mov rax, [ap_files]
    mov rdi, [rax + rcx * 8]
    call open_file
    mov [lerr], eax
    test eax, eax
    jnz .t
    mov dword [loaded], 1
    mov rdi, [pl_cover]
    test rdi, rdi
    jz .v
    mov esi, [pl_covlen]
    call img_decode
    test rax, rax
    jz .v
    mov [cov_pix], rax
    mov [cov_w], edx
    mov [cov_h], ecx
.v:
    xor edi, edi
    call pl_video
.t:
    call set_title
    cmp dword [loaded], 0
    je .out
    cmp dword [playing], 0
    je .out
    call start_play
.out:
    mov byte [ap_dirty], 1
    pop rbx
    ret

set_title:
    call track_name             ; rsi, ecx
    lea rdi, [tbuf]
    cmp ecx, 400
    jbe .c
    mov ecx, 400
.c:
    rep movsb
    lea rsi, [s_sfx]
.e:
    lodsb
    stosb
    test al, al
    jnz .e
    lea rdi, [tbuf]
    jmp ap_title

; track_name: -> rsi, ecx: il titolo (metadati) o il nome del file senza estensione
track_name:
    cmp dword [loaded], 0
    je .file
    mov rsi, [pl_title]
    mov ecx, [pl_tlen]
    test rsi, rsi
    jz .file
    test ecx, ecx
    jnz .r
.file:
    mov ecx, [ap_cur]
    mov edi, ecx
    jmp file_name
.r:
    ret

; file_name: edi = indice -> rsi, ecx = nome del file senza cartella ne' estensione
file_name:
    xor ecx, ecx
    cmp edi, [ap_nfiles]
    jae .r
    mov rax, [ap_files]
    mov rdi, [rax + rdi * 8]
    call ap_basename
    mov rsi, rax
    mov rdi, rax
    call cstr_len
    mov ecx, eax
    mov edx, eax                ; via l'estensione
.d:
    dec edx
    jle .r
    cmp byte [rsi + rdx], '.'
    jne .d
    mov ecx, edx
.r:
    ret

; cur_ms: -> eax = posizione corrente (ms)
cur_ms:
    cmp dword [seekdrag], 0
    je .n
    mov eax, [seek_prev]
    ret
.n:
    mov eax, [base_ms]
    cmp dword [playing], 0
    je .clamp
    cmp dword [cpid], 0
    je .clock
    mov rcx, [sh]               ; dall'audio: suonati + il tempo da quando lo sono
    mov rax, [rcx + SH_STAMP]
    test rax, rax
    jz .z
    call ap_now
    sub rax, [rcx + SH_STAMP]
    cmp rax, 300
    jbe .t
    mov eax, 300
.t:
    mov r8, rax
    mov rax, [rcx + SH_PLAYED]
    mov r9d, 1000
    mul r9
    mov r9d, [pl_rate]
    div r9
    add rax, r8
    add eax, [base_ms]
    jmp .clamp
.z:
    mov eax, [base_ms]
    jmp .clamp
.clock:
    call ap_now
    sub rax, [t_start]
    add eax, [base_ms]
.clamp:
    cmp eax, [pl_dur]
    jbe .r
    mov eax, [pl_dur]
.r:
    ret

; start_play: un figlio suona da base_ms (se c'e' l'audio e la scheda), altrimenti l'orologio
start_play:
    call stop_child
    call ap_now
    mov [t_start], rax
    cmp dword [loaded], 0
    je .r
    cmp dword [pl_an], 0
    je .r
    cmp dword [nodsp], 0
    jne .r
    mov rcx, [sh]
    xor eax, eax
    mov [rcx + SH_WR], rax
    mov [rcx + SH_PLAYED], rax
    mov [rcx + SH_STAMP], rax
    mov dword [rcx + SH_STATUS], 1
    call push_vol
    SYS 57
    test eax, eax
    js .r
    jz child
    mov [cpid], eax
.r:
    ret

push_vol:
    mov eax, [vol]
    cmp dword [muted], 0
    je .v
    xor eax, eax
.v:
    mov rcx, [sh]
    mov [rcx + SH_VOL], eax
    ret

; stop_child: ferma il figlio e svuota la coda della scheda
stop_child:
    mov edi, [cpid]
    test edi, edi
    jz .r
    mov esi, 9
    SYS 62
    mov edi, [cpid]
    xor esi, esi
    xor edx, edx
    xor r10d, r10d
    SYS 61
    mov dword [cpid], 0
    lea rdi, [s_dsp]            ; cio' che era in coda smette subito (SNDCTL_DSP_RESET)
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
    ret

; --- nel figlio: /dev/dsp e via
child:
    lea rdi, [s_dsp]
    mov esi, 1
    xor edx, edx
    SYS 2
    test eax, eax
    js .nodsp
    mov [dsp_fd], eax
    mov dword [ints], 0x10      ; AFMT_S16_LE
    mov edi, eax
    mov esi, 0xC0045005
    lea rdx, [ints]
    SYS 16
    mov eax, [pl_ch]
    mov [ints], eax
    mov edi, [dsp_fd]
    mov esi, 0xC0045006
    lea rdx, [ints]
    SYS 16
    mov eax, [pl_rate]
    mov [ints], eax
    mov edi, [dsp_fd]
    mov esi, 0xC0045002
    lea rdx, [ints]
    SYS 16
    mov edi, [base_ms]
    lea rsi, [dsp_sink]
    call pl_stream
    mov edi, [dsp_fd]           ; aspetta che la scheda abbia suonato tutto
    mov esi, 0x5001
    xor edx, edx
    SYS 16
    mov rcx, [sh]
    mov dword [rcx + SH_STATUS], 2
    xor edi, edi
    SYS 231
.nodsp:
    mov rcx, [sh]
    mov dword [rcx + SH_STATUS], 3
    mov edi, 3
    SYS 231

; dsp_sink: rdi = s16, esi = byte: volume, scrittura, posizione; non piu' di ~0,3 s in coda
dsp_sink:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13d, esi
    mov rcx, [sh]
    mov eax, [rcx + SH_VOL]
    cmp eax, 100
    jae .w
    imul eax, eax               ; guadagno = v^2 / 10000 (l'orecchio sente il logaritmo)
    shl eax, 16
    xor edx, edx
    mov ecx, 10000
    div ecx
    mov ebx, eax                ; 0..65536
    mov ecx, r13d
    shr ecx, 1
    mov rdi, r12
.v:
    test ecx, ecx
    jz .w
    movsx eax, word [rdi]
    imul eax, ebx
    sar eax, 16
    mov [rdi], ax
    add rdi, 2
    dec ecx
    jmp .v
.w:
    mov rsi, r12
    mov edx, r13d
.wl:
    test edx, edx
    jle .wd
    mov edi, [dsp_fd]
    push rsi
    push rdx
    SYS 1
    pop rdx
    pop rsi
    test rax, rax
    jle .stop
    add rsi, rax
    sub edx, eax
    jmp .wl
.wd:
    mov eax, r13d               ; campioni scritti (per canale)
    shr eax, 1
    xor edx, edx
    div dword [pl_ch]
    mov rcx, [sh]
    add [rcx + SH_WR], rax
.dly:
    mov edi, [dsp_fd]           ; SNDCTL_DSP_GETODELAY: byte ancora in coda
    mov esi, 0x80045017
    lea rdx, [ints]
    SYS 16
    test eax, eax
    js .nod
    mov eax, [ints]
    shr eax, 1
    xor edx, edx
    div dword [pl_ch]           ; campioni in coda
    mov rcx, [sh]
    mov rdx, [rcx + SH_WR]
    sub rdx, rax
    jns .p
    xor edx, edx
.p:
    mov [rcx + SH_PLAYED], rdx
    push rax
    call ap_now
    mov rcx, [sh]
    mov [rcx + SH_STAMP], rax
    pop rax
    ; piu' di 0,3 s in coda: si aspetta (il volume cambia presto, la posizione resta fresca)
    mov ecx, [pl_rate]
    imul ecx, 3
    xor edx, edx
    push rax
    mov eax, ecx
    mov ecx, 10
    div ecx
    mov ecx, eax
    pop rax
    cmp eax, ecx
    jbe .ok
    sub rsp, 16
    mov qword [rsp], 0
    mov qword [rsp + 8], 50000000
    mov rdi, rsp
    xor esi, esi
    SYS 35
    add rsp, 16
    jmp .dly
.nod:
    mov rcx, [sh]               ; niente GETODELAY: scritti = suonati
    mov rax, [rcx + SH_WR]
    mov [rcx + SH_PLAYED], rax
    call ap_now
    mov rcx, [sh]
    mov [rcx + SH_STAMP], rax
.ok:
    xor eax, eax
    jmp .out
.stop:
    mov eax, 1
.out:
    pop r13
    pop r12
    pop rbx
    ret

; set_play: edi = 1 suona / 0 pausa
set_play:
    push rbx
    mov ebx, edi
    call cur_ms
    mov [base_ms], eax
    mov [playing], ebx
    test ebx, ebx
    jz .p
    mov eax, [base_ms]          ; alla fine: si ricomincia
    add eax, 250
    cmp eax, [pl_dur]
    jb .s
    mov dword [base_ms], 0
.s:
    call start_play
    jmp .r
.p:
    call stop_child
.r:
    mov byte [ap_dirty], 1
    pop rbx
    ret

toggle_play:
    mov edi, [playing]
    xor edi, 1
    jmp set_play

; seek_to: edi = ms
seek_to:
    test edi, edi
    jns .a
    xor edi, edi
.a:
    cmp edi, [pl_dur]
    jbe .b
    mov edi, [pl_dur]
.b:
    mov [base_ms], edi
    call pl_video
    cmp dword [playing], 0
    je .r
    call start_play
.r:
    mov byte [ap_dirty], 1
    ret

seek_rel:                       ; edi = ms in piu' (o in meno)
    push rdi
    call cur_ms
    pop rdi
    add edi, eax
    jmp seek_to

; go_track: edi = indice (fuori: si gira)
go_track:
    cmp dword [ap_nfiles], 0
    je .r
    test edi, edi
    jns .a
    mov edi, [ap_nfiles]
    dec edi
.a:
    cmp edi, [ap_nfiles]
    jb .b
    xor edi, edi
.b:
    mov [ap_cur], edi
    jmp load_cur
.r:
    ret

next_track:
    mov edi, [ap_cur]
    inc edi
    jmp go_track

prev_track:                     ; dopo 3 s: da capo; prima: il brano prima
    call cur_ms
    cmp eax, 3000
    jbe .p
    xor edi, edi
    jmp seek_to
.p:
    mov edi, [ap_cur]
    dec edi
    jmp go_track

set_vol:                        ; edi = 0..100
    test edi, edi
    jns .a
    xor edi, edi
.a:
    cmp edi, 100
    jbe .b
    mov edi, 100
.b:
    mov [vol], edi
    mov dword [muted], 0
    call push_vol
    mov byte [ap_dirty], 1
    ret

; on_tick: posizione, fine del brano, video, barra che sparisce -> eax = attesa (ms)
on_tick:
    push rbx
    mov edi, [cpid]
    test edi, edi
    jz .nc
    sub rsp, 16
    lea rsi, [rsp]
    mov dword [rsi], 0
    mov edx, 1                  ; WNOHANG
    xor r10d, r10d
    SYS 61
    mov ebx, [rsp]
    add rsp, 16
    test eax, eax
    jle .nc
    mov dword [cpid], 0         ; finito: brano seguente; niente scheda: si va con l'orologio
    shr ebx, 8
    and ebx, 0xFF
    cmp ebx, 3
    jne .end
    mov dword [nodsp], 1
    mov eax, [base_ms]
    call ap_now
    mov [t_start], rax
    jmp .nc
.end:
    call pl_vlast
    call next_or_stop
    jmp .wait
.nc:
    cmp dword [playing], 0
    je .idle
    cmp dword [loaded], 0
    je .idle
    cmp dword [cpid], 0         ; solo orologio (video muto o niente scheda): fine a pl_dur
    jne .vid
    call cur_ms
    cmp eax, [pl_dur]
    jb .vid
    call next_or_stop
    jmp .wait
.vid:
    cmp dword [pl_vn], 0
    je .aud
    call cur_ms
    mov edi, eax
    call pl_video
    test eax, eax
    jz .v1
    mov byte [ap_dirty], 1
.v1:
    mov eax, 15
    jmp .out
.aud:
    mov byte [ap_dirty], 1      ; il tempo che scorre
    mov eax, 250
    jmp .out
.idle:
    cmp dword [pl_vn], 0        ; video in pausa: la barra resta
.wait:
    mov eax, -1
    cmp dword [pl_vn], 0
    je .out
    cmp dword [playing], 0
    je .out
    mov eax, 500
.out:
    pop rbx
    ret

pl_vlast:                       ; alla fine: l'ultimo fotogramma
    mov edi, [pl_dur]
    jmp pl_video

next_or_stop:                   ; fine del brano: il seguente, o fermo se era l'ultimo
    mov eax, [ap_cur]
    inc eax
    cmp eax, [ap_nfiles]
    jb .n
    mov dword [playing], 0
    mov eax, [pl_dur]
    mov [base_ms], eax
    mov byte [ap_dirty], 1
    ret
.n:
    jmp next_track

; ============================================================================
;  Disegno
; ============================================================================
is_video:                       ; -> ZF = 0 se il brano ha un video
    cmp dword [loaded], 0
    je .r
    cmp dword [pl_vn], 0
.r:
    ret

bar_shown:                      ; -> eax = 1 se la barra si vede
    mov eax, 1
    call is_video
    jz .r
    cmp dword [playing], 0
    je .r
    cmp dword [seekdrag], 0
    jne .r
    mov ecx, [ap_h]
    sub ecx, BAR
    cmp [ap_ptr_y], ecx
    jge .r
    call ap_now
    sub rax, [last_move]
    cmp rax, 2500
    mov eax, 1
    jb .r
    xor eax, eax
.r:
    ret

draw:
    push rbx
    push r12
    push r13
    push r14
    push r15
    call ap_zone_reset
    xor edi, edi
    xor esi, esi
    mov edx, [ap_w]
    mov ecx, [ap_h]
    mov r8d, C_BG
    call is_video
    jz .bg
    xor r8d, r8d
.bg:
    call ap_rect
    call is_video
    jz .music
    call draw_video
    jmp .bar
.music:
    call draw_music
.bar:
    call bar_shown
    test eax, eax
    jz .out
    call draw_bar
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

draw_video:
    push rbx
    mov rax, [pl_vpix]
    test rax, rax
    jz .r
    mov [ap_bl_src], rax
    mov eax, [pl_vw]
    mov [ap_bl_sw], eax
    mov ecx, [pl_vh]
    mov [ap_bl_sh], ecx
    ; adatta alla finestra intera (la barra ci passa sopra)
    mov eax, [ap_w]
    shl rax, 16
    xor edx, edx
    div dword [pl_vw]
    mov ebx, eax
    mov eax, [ap_h]
    shl rax, 16
    xor edx, edx
    div dword [pl_vh]
    cmp eax, ebx
    cmova eax, ebx
    mov ebx, eax                ; scala 16.16
    mov eax, [pl_vw]
    imul rax, rbx
    shr rax, 16
    mov [ap_bl_w], eax
    mov ecx, [ap_w]
    sub ecx, eax
    sar ecx, 1
    mov [ap_bl_x], ecx
    mov eax, [pl_vh]
    imul rax, rbx
    shr rax, 16
    mov [ap_bl_h], eax
    mov ecx, [ap_h]
    sub ecx, eax
    sar ecx, 1
    mov [ap_bl_y], ecx
    mov dword [ap_bl_alpha], 0
    xor eax, eax                ; in riproduzione il piu' vicino (veloce), in pausa bilineare
    cmp dword [playing], 0
    jne .q
    mov eax, 1
.q:
    mov [ap_bl_q], eax
    call ap_blit
    call bar_shown
    test eax, eax
    jz .r
    mov edi, 0                  ; titolo in alto, su una striscia scura
    xor esi, esi
    mov edx, [ap_w]
    mov ecx, 30
    mov r8d, 0x60101410
    call ap_rect
    call track_name
    mov rdi, rsi
    mov esi, ecx
    mov edx, 12
    mov ecx, 7
    mov r8d, C_TXT
    mov r9d, 16
    mov eax, [ap_w]
    sub eax, 24
    mov [ap_maxw], eax
    call ap_text
    mov dword [ap_maxw], 0
.r:
    pop rbx
    ret

; draw_music: copertina, titolo, artista, album, elenco
draw_music:
    push rbx
    push r12
    push r13
    push r14
    push r15
    cmp dword [ap_nfiles], 0
    je .empty
    mov r12d, [ap_h]            ; lato della copertina
    sub r12d, BAR + 48
    shr r12d, 1
    cmp r12d, 240
    jbe .s1
    mov r12d, 240
.s1:
    cmp r12d, 96
    jge .s2
    mov r12d, 96
.s2:
    mov rax, [cov_pix]
    test rax, rax
    jz .ph
    mov [ap_bl_src], rax
    mov eax, [cov_w]
    mov [ap_bl_sw], eax
    mov eax, [cov_h]
    mov [ap_bl_sh], eax
    mov dword [ap_bl_x], 24
    mov dword [ap_bl_y], 24
    mov [ap_bl_w], r12d
    mov [ap_bl_h], r12d
    mov dword [ap_bl_q], 1
    mov dword [ap_bl_alpha], 0
    call ap_blit
    jmp .txt
.ph:
    call placeholder
.txt:
    lea r13d, [r12 + 48]        ; x del testo
    mov r14d, [ap_w]
    sub r14d, r13d
    sub r14d, 16
    mov [ap_maxw], r14d
    call track_name
    mov rdi, rsi
    mov esi, ecx
    mov edx, r13d
    mov ecx, 40
    mov r8d, 0xFFFFFF
    mov r9d, 28
    call ap_text
    cmp dword [loaded], 0
    je .err
    mov rdi, [pl_artist]
    test rdi, rdi
    jz .al
    mov esi, [pl_arlen]
    mov edx, r13d
    mov ecx, 80
    mov r8d, 0xBFE3C8
    mov r9d, 20
    call ap_text
.al:
    mov rdi, [pl_album]
    test rdi, rdi
    jz .info
    mov esi, [pl_allen]
    mov edx, r13d
    mov ecx, 110
    mov r8d, C_DIM
    mov r9d, 16
    call ap_text
.info:
    call fmt_info
    lea rdi, [tbuf]
    mov esi, [tlen]
    mov edx, r13d
    mov ecx, 140
    mov r8d, 0x7D8C81
    mov r9d, 16
    call ap_text
    jmp .list
.err:
    mov eax, [lerr]
    lea rcx, [pl_err_msg]
    mov rdi, [rcx + rax * 8]
    mov edx, r13d
    mov ecx, 84
    mov r8d, 0xE08070
    mov r9d, 16
    call ap_textz
.list:
    mov dword [ap_maxw], 0
    ; elenco: da y = lato + 48 fino alla barra
    lea r15d, [r12 + 48]
    mov ebx, [ap_h]
    sub ebx, BAR
    sub ebx, r15d
    mov eax, ebx
    xor edx, edx
    mov ecx, ROWH
    div ecx
    mov ebx, eax                ; righe visibili
    test ebx, ebx
    jz .out
    mov eax, [list_top]         ; la riga corrente sempre in vista
    test eax, eax
    jns .lt
    mov eax, [ap_cur]
    sub eax, 1
.lt:
    mov ecx, [ap_cur]
    cmp ecx, eax
    jge .lt1
    mov eax, ecx
.lt1:
    lea edx, [rax + rbx]
    cmp ecx, edx
    jl .lt2
    mov eax, ecx
    sub eax, ebx
    inc eax
.lt2:
    mov edx, [ap_nfiles]        ; non oltre la fine
    sub edx, ebx
    cmp eax, edx
    jle .lt3
    mov eax, edx
.lt3:
    test eax, eax
    jns .lt4
    xor eax, eax
.lt4:
    mov [list_top], eax
    mov r12d, eax               ; indice
    xor r14d, r14d              ; riga
.row:
    cmp r14d, ebx
    jae .out
    cmp r12d, [ap_nfiles]
    jae .out
    mov eax, r14d
    imul eax, ROWH
    lea r13d, [r15 + rax]       ; y
    cmp r12d, [ap_cur]
    jne .nsel
    mov edi, 16
    mov esi, r13d
    mov edx, [ap_w]
    sub edx, 32
    mov ecx, ROWH
    mov r8d, C_SEL
    call ap_rect
    cmp dword [playing], 0      ; un triangolo davanti al brano che suona
    je .nsel
    mov edi, 24
    lea esi, [r13 + 6]
    mov edx, 8
    mov ecx, 10
    mov r8d, 0xFFFFFF
    xor r9d, r9d
    extern ap_tri
    call ap_tri
.nsel:
    mov edi, 16
    mov esi, r13d
    mov edx, [ap_w]
    sub edx, 32
    mov ecx, ROWH
    lea r8d, [r14 + Z_ROW]
    call ap_zone_add
    mov eax, r12d               ; numero
    inc eax
    lea rdi, [nbuf]
    call ap_fmt_num
    lea rdi, [nbuf]
    mov esi, eax
    mov edx, 40
    lea ecx, [r13 + 3]
    mov r8d, C_DIM
    mov r9d, 16
    call ap_text
    mov edi, r12d
    call file_name
    mov rdi, rsi
    mov esi, ecx
    mov edx, 72
    lea ecx, [r13 + 3]
    mov r8d, C_TXT
    mov r9d, 16
    mov eax, [ap_w]
    sub eax, 100
    mov [ap_maxw], eax
    call ap_text
    mov dword [ap_maxw], 0
    inc r12d
    inc r14d
    jmp .row
.empty:
    lea rdi, [s_none]
    mov edx, 40
    mov ecx, 60
    mov r8d, C_TXT
    mov r9d, 24
    call ap_textz
    lea rdi, [s_hint]
    mov edx, 40
    mov ecx, 100
    mov r8d, C_DIM
    mov r9d, 16
    call ap_textz
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; placeholder: r12d = lato: un quadrato verde con una nota disegnata
placeholder:
    push rbx
    mov edi, 24
    mov esi, 24
    mov edx, r12d
    mov ecx, r12d
    mov r8d, 0x24503A
    call ap_rect
    mov ebx, r12d               ; u = lato / 12
    mov eax, ebx
    xor edx, edx
    mov ecx, 12
    div ecx
    mov ebx, eax
    ; due teste, due gambi, la trave
    imul edi, ebx, 4
    add edi, 24
    imul esi, ebx, 8
    add esi, 24
    mov edx, ebx
    add edx, ebx
    shr edx, 1
    add edx, ebx
    xor ecx, ecx
    mov r8d, 0x8FD19E
    xor r9d, r9d
    push rdx
    call ap_disc
    pop rdx
    imul edi, ebx, 8
    add edi, 24
    imul esi, ebx, 7
    add esi, 24
    xor ecx, ecx
    mov r8d, 0x8FD19E
    xor r9d, r9d
    call ap_disc
    imul edi, ebx, 4            ; gambi
    add edi, 24
    mov eax, ebx
    shr eax, 1
    add edi, eax
    add edi, ebx
    imul esi, ebx, 3
    add esi, 24
    mov edx, ebx
    shr edx, 1
    inc edx
    imul ecx, ebx, 5
    mov r8d, 0x8FD19E
    call ap_rect
    imul edi, ebx, 8
    add edi, 24
    mov eax, ebx
    shr eax, 1
    add edi, eax
    add edi, ebx
    imul esi, ebx, 2
    add esi, 24
    mov edx, ebx
    shr edx, 1
    inc edx
    imul ecx, ebx, 5
    mov r8d, 0x8FD19E
    call ap_rect
    imul edi, ebx, 4            ; trave (due gradini)
    add edi, 24
    mov eax, ebx
    shr eax, 1
    add edi, eax
    add edi, ebx
    imul esi, ebx, 2
    add esi, 24
    imul edx, ebx, 4
    add edx, ebx
    mov ecx, ebx
    mov r8d, 0x8FD19E
    call ap_rect
    pop rbx
    ret

; fmt_info: tbuf = "MP3  44100 Hz  stereo" (o il codec video)
fmt_info:
    mov dword [tlen], 0
    cmp dword [pl_an], 0
    je .v
    mov eax, [pl_acodec]
    lea rcx, [pl_cname]
    mov rsi, [rcx + rax * 8]
    call tput
    mov al, ' '
    call tchar
    mov al, ' '
    call tchar
    mov eax, [pl_rate]
    call tnum
    lea rsi, [s_khz]
    call tput
    lea rsi, [s_ch1]
    cmp dword [pl_srcch], 1
    je .c
    lea rsi, [s_ch2]
    cmp dword [pl_srcch], 2
    je .c
    mov eax, [pl_srcch]         ; 5.1, 7.1...: "6 canali" (si sentono mescolati in stereo)
    call tnum
    lea rsi, [s_chn]
.c:
    call tput
.v:
    cmp dword [pl_vn], 0
    je .d
    mov al, ' '
    call tchar
    call vname
    call tput
.d:
    mov rsi, [pl_warn]          ; per esempio: video H.264 non ancora supportato
    test rsi, rsi
    jz .d1
    push rsi
    mov al, ' '
    call tchar
    mov al, ' '
    call tchar
    pop rsi
    call tput
.d1:
    cmp dword [nodsp], 0
    je .r
    lea rsi, [s_nodsp]
    call tput
.r:
    ret

tput:
    mov eax, [tlen]
    lea rdi, [tbuf]
    add rdi, rax
.l:
    cmp dword [tlen], 500
    jae .r
    lodsb
    test al, al
    jz .r
    stosb
    inc dword [tlen]
    jmp .l
.r:
    ret
tchar:
    mov ecx, [tlen]
    cmp ecx, 500
    jae .r
    lea rdi, [tbuf]
    mov [rdi + rcx], al
    inc dword [tlen]
.r:
    ret
tnum:
    mov ecx, [tlen]
    lea rdi, [tbuf]
    add rdi, rcx
    call ap_fmt_num
    add [tlen], eax
    ret

; draw_bar: in basso: tempo, barra di avanzamento, durata; prec/play/seg al centro, volume, schermo intero
draw_bar:
    push rbx
    push r12
    push r13
    push r14
    mov r12d, [ap_h]
    sub r12d, BAR               ; cima della barra
    mov eax, C_BAR
    call is_video
    jz .c
    mov eax, 0x40183020         ; sul video: semitrasparente
.c:
    xor edi, edi
    mov esi, r12d
    mov edx, [ap_w]
    mov ecx, BAR
    mov r8d, eax
    call ap_rect
    ; riga 1: tempo, barra, durata
    call cur_ms
    mov ebx, eax
    xor edx, edx
    mov ecx, 1000
    div ecx
    lea rdi, [nbuf]
    call ap_fmt_time
    lea rdi, [nbuf]
    mov esi, eax
    mov edx, 12
    lea ecx, [r12 + 8]
    mov r8d, C_TXT
    mov r9d, 16
    call ap_text
    mov eax, [pl_dur]
    xor edx, edx
    mov ecx, 1000
    div ecx
    lea rdi, [nbuf]
    call ap_fmt_time
    mov r13d, eax
    lea rdi, [nbuf]
    mov esi, eax
    mov edx, 16
    call ap_textw
    mov edx, [ap_w]
    sub edx, eax
    sub edx, 12
    lea rdi, [nbuf]
    mov esi, r13d
    lea ecx, [r12 + 8]
    mov r8d, C_TXT
    mov r9d, 16
    call ap_text
    xor r8d, r8d                ; valore della barra: ms / durata
    mov ecx, [pl_dur]
    test ecx, ecx
    jz .sv
    mov eax, ebx
    shl rax, 16
    xor edx, edx
    div rcx
    cmp eax, 65536
    jbe .sv0
    mov eax, 65536
.sv0:
    mov r8d, eax
.sv:
    mov edi, 70
    lea esi, [r12 + 2]
    mov edx, [ap_w]
    sub edx, 140
    mov ecx, 28
    mov r9d, Z_SEEK
    call ap_slider
    ; riga 2: pulsanti al centro
    mov r13d, [ap_w]
    shr r13d, 1
    lea edi, [r13 - 76]
    lea esi, [r12 + 34]
    mov edx, 36
    mov ecx, 3
    mov r8d, Z_PREV
    mov r9d, C_BTN
    call ap_button
    lea edi, [r13 - 20]
    lea esi, [r12 + 32]
    mov edx, 40
    mov ecx, 1
    cmp dword [playing], 0
    je .pi
    mov ecx, 2
.pi:
    mov r8d, Z_PLAY
    mov r9d, 0x4FA866
    call ap_button
    lea edi, [r13 + 40]
    lea esi, [r12 + 34]
    mov edx, 36
    mov ecx, 4
    mov r8d, Z_NEXT
    mov r9d, C_BTN
    call ap_button
    ; volume a destra
    mov r14d, [ap_w]
    sub r14d, 44 + 100 + 40
    mov edi, r14d
    lea esi, [r12 + 36]
    mov edx, 32
    mov ecx, 5
    cmp dword [muted], 0
    je .vi
    mov ecx, 6
.vi:
    mov r8d, Z_MUTE
    mov r9d, C_BAR
    call is_video
    jz .vb
    mov r9d, 0x202820
.vb:
    call ap_button
    mov eax, [vol]
    cmp dword [muted], 0
    je .vv
    xor eax, eax
.vv:
    shl eax, 16
    xor edx, edx
    mov ecx, 100
    div ecx
    mov r8d, eax
    lea edi, [r14 + 36]
    lea esi, [r12 + 38]
    mov edx, 100
    mov ecx, 28
    mov r9d, Z_VOL
    call ap_slider
    mov edi, [ap_w]             ; schermo intero
    sub edi, 44
    lea esi, [r12 + 36]
    mov edx, 32
    mov ecx, 7
    mov r8d, Z_FULL
    mov r9d, C_BTN
    call ap_button
    ; a sinistra: nome del brano (solo musica: nel video sta in alto)
    call is_video
    jnz .out
    cmp dword [ap_nfiles], 0
    je .out
    lea eax, [r13 - 76 - 24]
    cmp eax, 40
    jl .out
    mov [ap_maxw], eax
    call track_name
    mov rdi, rsi
    mov esi, ecx
    mov edx, 12
    lea ecx, [r12 + 44]
    mov r8d, C_DIM
    mov r9d, 16
    call ap_text
    mov dword [ap_maxw], 0
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ============================================================================
;  Eventi
; ============================================================================
toggle_full:
    movzx edi, byte [ap_full]
    xor edi, 1
    jmp ap_fullscreen

on_key:
    call ap_now
    mov [last_move], rax
    mov byte [ap_dirty], 1
    cmp edi, 57                 ; spazio
    je toggle_play
    cmp edi, 105
    je .back
    cmp edi, 106
    je .fwd
    cmp edi, 103
    je .vup
    cmp edi, 108
    je .vdn
    cmp edi, 104                ; PagSu / PagGiu: brano prima / dopo
    je prev_track
    cmp edi, 109
    je next_track
    cmp edi, 102                ; Inizio: da capo
    je .home
    cmp edi, 87
    je toggle_full
    cmp edi, 1
    je .esc
    cmp edi, 28                 ; Invio: suona il brano selezionato (da capo)
    je .enter
    test dword [ap_mods], 4
    jz .ch
    cmp esi, 'q'
    je ap_quit
    cmp esi, 'w'
    je ap_quit
    ret
.ch:
    cmp esi, 'k'
    je toggle_play
    cmp esi, 'm'
    je .mute
    cmp esi, 'n'
    je next_track
    cmp esi, 'p'
    je prev_track
    cmp esi, 'f'
    je toggle_full
    cmp esi, 'q'
    je ap_quit
    cmp esi, 'j'
    je .back
    cmp esi, 'l'
    je .fwd
    ret
.back:
    mov edi, -5000
    test dword [ap_mods], 1
    jz seek_rel
    mov edi, -30000
    jmp seek_rel
.fwd:
    mov edi, 5000
    test dword [ap_mods], 1
    jz seek_rel
    mov edi, 30000
    jmp seek_rel
.vup:
    mov edi, [vol]
    add edi, 5
    jmp set_vol
.vdn:
    mov edi, [vol]
    sub edi, 5
    jmp set_vol
.home:
    xor edi, edi
    jmp seek_to
.esc:
    cmp byte [ap_full], 0
    jne toggle_full
    ret
.enter:
    mov dword [playing], 1
    jmp load_cur
.mute:
    xor dword [muted], 1
    call push_vol
    mov byte [ap_dirty], 1
    ret

on_button:                      ; edi = x, esi = y, edx = tasto, ecx = premuto
    push rbx
    call ap_now
    mov [last_move], rax
    mov byte [ap_dirty], 1
    cmp edx, 0x110
    jne .r
    test ecx, ecx
    jz .up
    push rdi
    push rsi
    call ap_zone_hit
    pop rsi
    pop rdi
    cmp eax, Z_PLAY
    je .play
    cmp eax, Z_PREV
    je .prev
    cmp eax, Z_NEXT
    je .next
    cmp eax, Z_SEEK
    je .seek
    cmp eax, Z_VOL
    je .vol
    cmp eax, Z_MUTE
    je .mute
    cmp eax, Z_FULL
    je .full
    cmp eax, Z_ROW
    jae .row
    cmp byte [ap_dbl], 0        ; doppio clic sul video: schermo intero
    je .r
    call is_video
    jz .r
    call toggle_full
    jmp .r
.play:
    call toggle_play
    jmp .r
.prev:
    call prev_track
    jmp .r
.next:
    call next_track
    jmp .r
.full:
    call toggle_full
    jmp .r
.mute:
    call on_key.mute
    jmp .r
.seek:
    mov dword [seekdrag], 1
    call seek_frac
    jmp .r
.vol:
    mov dword [voldrag], 1
    call vol_frac
    jmp .r
.row:
    sub eax, Z_ROW
    add eax, [list_top]
    cmp byte [ap_dbl], 0        ; doppio clic (o clic su un altro brano): suona quello
    jne .go
    cmp eax, [ap_cur]
    je .r
.go:
    mov dword [playing], 1
    mov edi, eax
    call go_track
    jmp .r
.up:
    mov dword [voldrag], 0
    cmp dword [seekdrag], 0
    je .r
    mov dword [seekdrag], 0
    mov edi, [seek_prev]
    call seek_to
.r:
    pop rbx
    ret

seek_frac:                      ; ap_zone_fx -> seek_prev
    mov eax, [ap_zone_fx]
    mov ecx, [pl_dur]
    imul rax, rcx
    shr rax, 16
    mov [seek_prev], eax
    ret

vol_frac:
    mov eax, [ap_zone_fx]
    imul eax, 100
    add eax, 32768
    shr eax, 16
    mov edi, eax
    jmp set_vol

on_motion:                      ; edi = x, esi = y
    push rdi
    push rsi
    call ap_now
    mov [last_move], rax
    pop rsi
    pop rdi
    mov byte [ap_dirty], 1
    cmp byte [ap_btn], 0
    je .r
    cmp dword [seekdrag], 0
    jne .s
    cmp dword [voldrag], 0
    jne .v
.r:
    ret
.s:                             ; posizione lungo la barra (anche fuori dalla zona)
    sub edi, 70
    jns .s1
    xor edi, edi
.s1:
    mov ecx, [ap_w]
    sub ecx, 140
    cmp edi, ecx
    jbe .s2
    mov edi, ecx
.s2:
    mov eax, edi
    shl rax, 16
    xor edx, edx
    div rcx
    mov [ap_zone_fx], eax
    jmp seek_frac
.v:
    mov eax, [ap_w]
    sub eax, 44 + 100 + 40 - 36
    sub edi, eax
    jns .v1
    xor edi, edi
.v1:
    cmp edi, 100
    jbe .v2
    mov edi, 100
.v2:
    jmp set_vol

on_wheel:                       ; edi = scatti: sull'elenco scorre, altrove volume
    call is_video
    jnz .vol
    mov eax, [ap_h]
    sub eax, BAR
    cmp [ap_ptr_y], eax
    jge .vol
    cmp dword [ap_ptr_y], 200
    jl .vol
    mov eax, [list_top]
    add eax, edi
    add eax, edi
    add eax, edi
    test eax, eax
    jns .l
    xor eax, eax
.l:
    mov [list_top], eax
    mov byte [ap_dirty], 1
    ret
.vol:
    imul edi, -5
    add edi, [vol]
    jmp set_vol
