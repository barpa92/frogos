; =============================================================================
;  Girino - mp4tool.asm: prove da riga di comando del lettore MP4 e dell'AAC
;
;  girino --mp4 FILE   apre il file col descrittore (letto a pezzi, va bene anche
;                      grande) e scrive le tracce, i metadati e una riga per campione:
;                      "p traccia pts dts byte posizione K|_" (vedi tools/aactest.py)
;  girino --aac FILE   decodifica l'AAC (ADTS o la prima traccia mp4a di un MP4) e
;                      scrive PCM s16le con tutti i canali; nell'MP4 scarta i campioni
;                      di "priming" indicati dalla lista di edit (come FFmpeg)
;  Anche aac_open_file/aac_next, usati da media.asm: un flusso AAC da ADTS o MP4
;  in memoria con lo stato del decodificatore allocato con mmap.
; =============================================================================
bits 64
default rel

extern mp4_ctx_size, mp4_open, mp4_track, mp4_next, mp4_sample, mp4_close
extern aac_state_size, aac_init, aac_decode, aac_adts_len

global mp4_dump, aac_dump, aac_stream_open, aac_stream_frame, aac_stream_reset
global aac_stream_seek, aac_stream_count

MP_MEM      equ 8
MP_TITLE    equ 48
MP_ARTIST   equ 64
MP_ALBUM    equ 80
MP_COVER    equ 96
MP_COVERL   equ 104
MP_COVERT   equ 108
MP_SPTS     equ 136
MP_SDTS     equ 144
MP_SKEY     equ 152
MP_SIDX     equ 156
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
S_FLAGS     equ 24

%macro SYS 1
    mov eax, %1
    syscall
%endmacro

section .bss
alignb 16
t_ctx:      resb 4096           ; contesto MP4 (mp4_ctx_size e' minore)
t_line:     resb 512
t_pcm:      resw 2048 * 8
t_pkt:      resb 65536
; flusso AAC per media.asm
as_state:   resq 1              ; stato del decodificatore (mmap)
as_mp4:     resd 1              ; 1 = MP4, 0 = ADTS
as_trk:     resd 1
as_data:    resq 1
as_len:     resq 1
as_pos:     resq 1              ; ADTS: prossimo fotogramma; MP4: prossimo campione
as_asc:     resq 1
as_ascl:    resd 1
as_mkasc:   resb 4
as_start:   resq 1              ; ADTS: primo fotogramma (dopo l'ID3)              ; configurazione ricavata da stsd se manca in esds

section .rodata
s_trk:      db "traccia ", 0
s_vid:      db ": video ", 0
s_aud:      db ": audio ", 0
s_oth:      db ": altro ", 0
s_scale:    db " scala ", 0
s_dur:      db " durata ", 0
s_wh:       db " dimensioni ", 0
s_x:        db "x", 0
s_ch:       db " canali ", 0
s_rate:     db " frequenza ", 0
s_oti:      db " oti ", 0
s_extra:    db " extradata ", 0
s_elst:     db " elst ", 0
s_ns:       db " campioni ", 0
s_title:    db "titolo: ", 0
s_artist:   db "artista: ", 0
s_album:    db "album: ", 0
s_cover:    db "copertina: ", 0
s_cbytes:   db " byte, tipo ", 0
s_err:      db "mp4: errore ", 0
s_nl:       db 10, 0
sri_tab:    dd 96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350

section .text

; ---------------------------------------------------------------- scrittura
; ln_* scrivono in t_line; rdi = cursore
ln_str:                             ; rsi = stringa C
.l: mov al, [rsi]
    test al, al
    jz .r
    mov [rdi], al
    inc rdi
    inc rsi
    jmp .l
.r: ret

ln_num:                             ; rax = numero con segno
    test rax, rax
    jns ln_u
    mov byte [rdi], '-'
    inc rdi
    neg rax
ln_u:
    push rbx
    sub rsp, 32
    mov rbx, rsp
    add rbx, 31
    mov rcx, 10
.l: xor edx, edx
    div rcx
    add dl, '0'
    mov [rbx], dl
    dec rbx
    test rax, rax
    jnz .l
.c: inc rbx
    mov al, [rbx]
    mov [rdi], al
    inc rdi
    lea rax, [rsp+31]
    cmp rbx, rax
    jb .c
    add rsp, 32
    pop rbx
    ret

ln_flush:                           ; scrive t_line..rdi sull'uscita
    lea rsi, [t_line]
    mov rdx, rdi
    sub rdx, rsi
    mov edi, 1
    SYS 1
    lea rdi, [t_line]
    ret

; ln_text(rsi = testo, ecx = byte) (al massimo 400)
ln_text:
    cmp ecx, 400
    jbe .c
    mov ecx, 400
.c: rep movsb
    ret

; ---------------------------------------------------------------- --mp4
; mp4_dump(rdi = percorso) -> eax = codice d'uscita
mp4_dump:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    xor esi, esi
    xor edx, edx
    SYS 2
    test eax, eax
    js .fail
    lea rdi, [t_ctx]
    mov esi, eax
    xor edx, edx
    xor ecx, ecx
    call mp4_open
    mov r12d, eax
    test eax, eax
    jns .ok
    lea rdi, [t_line]
    lea rsi, [s_err]
    call ln_str
    movsxd rax, r12d
    call ln_num
    lea rsi, [s_nl]
    call ln_str
    call ln_flush
.fail:
    mov eax, 1
    jmp .ret
.ok:
    xor ebx, ebx                    ; tracce
.t: cmp ebx, r12d
    jge .meta
    lea rdi, [t_ctx]
    mov esi, ebx
    call mp4_track
    mov r13, rax
    lea rdi, [t_line]
    lea rsi, [s_trk]
    call ln_str
    mov eax, ebx
    call ln_u
    lea rsi, [s_vid]
    cmp dword [r13+TK_TYPE], 1
    je .t1
    lea rsi, [s_aud]
    cmp dword [r13+TK_TYPE], 2
    je .t1
    lea rsi, [s_oth]
.t1:
    call ln_str
    mov eax, [r13+TK_CODEC]
    mov [rdi], eax
    add rdi, 4
    lea rsi, [s_scale]
    call ln_str
    mov eax, [r13+TK_SCALE]
    call ln_u
    lea rsi, [s_dur]
    call ln_str
    mov rax, [r13+TK_DUR]
    call ln_u
    cmp dword [r13+TK_TYPE], 1
    jne .t2
    lea rsi, [s_wh]
    call ln_str
    mov eax, [r13+TK_W]
    call ln_u
    lea rsi, [s_x]
    call ln_str
    mov eax, [r13+TK_H]
    call ln_u
    jmp .t3
.t2:
    lea rsi, [s_ch]
    call ln_str
    mov eax, [r13+TK_CH]
    call ln_u
    lea rsi, [s_rate]
    call ln_str
    mov eax, [r13+TK_RATE]
    call ln_u
    lea rsi, [s_oti]
    call ln_str
    mov eax, [r13+TK_OTI]
    call ln_u
.t3:
    lea rsi, [s_extra]
    call ln_str
    mov eax, [r13+TK_EXTRAL]
    call ln_u
    lea rsi, [s_elst]
    call ln_str
    mov rax, [r13+TK_ELST]
    call ln_num
    lea rsi, [s_ns]
    call ln_str
    mov eax, [r13+TK_NS]
    call ln_u
    lea rsi, [s_nl]
    call ln_str
    call ln_flush
    inc ebx
    jmp .t
.meta:
    lea r14, [t_ctx]
    lea rsi, [s_title]
    lea r15, [r14+MP_TITLE]
    call .txt
    lea rsi, [s_artist]
    lea r15, [r14+MP_ARTIST]
    call .txt
    lea rsi, [s_album]
    lea r15, [r14+MP_ALBUM]
    call .txt
    cmp qword [r14+MP_COVER], 0
    je .samp
    lea rdi, [t_line]
    lea rsi, [s_cover]
    call ln_str
    mov eax, [r14+MP_COVERL]
    call ln_u
    lea rsi, [s_cbytes]
    call ln_str
    mov eax, [r14+MP_COVERT]
    call ln_u
    lea rsi, [s_nl]
    call ln_str
    call ln_flush
.samp:                              ; campioni, traccia per traccia
    xor ebx, ebx
.st:
    cmp ebx, r12d
    jge .end
    xor ebp, ebp
.ss:
    lea rdi, [t_ctx]
    mov esi, ebx
    mov edx, ebp
    call mp4_sample
    test rax, rax
    jz .sn
    mov r13, rax
    lea rdi, [t_line]
    mov word [rdi], 'p '
    add rdi, 2
    mov eax, ebx
    call ln_u
    mov byte [rdi], ' '
    inc rdi
    mov rax, [r13+S_DTS]
    movsxd rcx, dword [r13+S_CTO]
    add rax, rcx
    call ln_num
    mov byte [rdi], ' '
    inc rdi
    mov rax, [r13+S_DTS]
    call ln_num
    mov byte [rdi], ' '
    inc rdi
    mov eax, [r13+S_SIZE]
    call ln_u
    mov byte [rdi], ' '
    inc rdi
    mov rax, [r13+S_OFF]
    call ln_u
    mov byte [rdi], ' '
    mov al, '_'
    test dword [r13+S_FLAGS], 1
    jz .k
    mov al, 'K'
.k: mov [rdi+1], al
    mov byte [rdi+2], 10
    add rdi, 3
    call ln_flush
    inc ebp
    jmp .ss
.sn:
    inc ebx
    jmp .st
.end:
    lea rdi, [t_ctx]
    call mp4_close
    xor eax, eax
.ret:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.txt:                               ; rsi = etichetta, r15 = puntatore e lunghezza
    cmp qword [r15], 0
    je .tr
    lea rdi, [t_line]
    call ln_str
    mov rsi, [r15]
    mov ecx, [r15+8]
    call ln_text
    mov byte [rdi], 10
    inc rdi
    call ln_flush
.tr:
    ret

; ---------------------------------------------------------------- flusso AAC
; skip_id3(rdi = dati, rsi = byte) -> rax = byte da saltare
skip_id3:
    xor eax, eax
    cmp rsi, 10
    jb .r
    mov ecx, [rdi]
    and ecx, 0xFFFFFF
    cmp ecx, 'ID3'
    jne .r
    xor eax, eax                    ; 4 byte da 7 bit
    mov ecx, 6
.l: shl eax, 7
    movzx edx, byte [rdi+rcx]
    and edx, 0x7F
    or eax, edx
    inc ecx
    cmp ecx, 10
    jl .l
    add eax, 10
    cmp rax, rsi
    jbe .r
    mov rax, rsi
.r: ret

; aac_stream_open(rdi = file in memoria, rsi = byte) -> eax = 0 pronto, < 0 no
;   eax = -1 non e' AAC, -2 memoria, -3 configurazione non supportata.
;   Dopo: ecx = campioni di "priming" da scartare (MP4, nella scala della traccia),
;   edx = scala della traccia (0 per l'ADTS), r8d = campioni (MP4) o 0,
;   r9 = durata nella scala (MP4)
aac_stream_open:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    mov [as_data], rdi
    mov [as_len], rsi
    mov qword [as_pos], 0
    cmp qword [as_state], 0
    jne .st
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
    jae .e2
    mov [as_state], rax
.st:
    cmp r13, 12
    jb .e1
    cmp dword [r12+4], 'ftyp'
    je .mp4
    mov rdi, r12                    ; ADTS (dopo un eventuale ID3)
    mov rsi, r13
    call skip_id3
    mov [as_pos], rax
    mov [as_start], rax
    lea rdi, [r12+rax]
    mov rsi, r13
    sub rsi, rax
    call aac_adts_len
    test eax, eax
    jz .e1
    mov dword [as_mp4], 0
    mov qword [as_asc], 0
    mov dword [as_ascl], 0
    call aac_stream_reset
    test eax, eax
    jnz .e3
    xor ecx, ecx
    xor edx, edx
    xor r8d, r8d
    xor r9d, r9d
    jmp .ret
.mp4:
    lea rdi, [t_ctx]
    mov esi, -1
    mov rdx, r12
    mov rcx, r13
    call mp4_open
    test eax, eax
    jle .e1
    mov r12d, eax
    xor ebx, ebx
.t: cmp ebx, r12d
    jge .e1
    lea rdi, [t_ctx]
    mov esi, ebx
    call mp4_track
    cmp dword [rax+TK_CODEC], 'mp4a'
    jne .tn
    mov ecx, [rax+TK_OTI]           ; 0x40 MPEG-4, 0x66-0x68 MPEG-2 AAC
    cmp ecx, 0x40
    je .ok
    cmp ecx, 0x66
    jb .tn
    cmp ecx, 0x68
    jbe .ok
.tn:
    inc ebx
    jmp .t
.ok:
    mov r13, rax
    mov [as_trk], ebx
    mov dword [as_mp4], 1
    mov rax, [r13+TK_EXTRA]
    mov [as_asc], rax
    mov eax, [r13+TK_EXTRAL]
    mov [as_ascl], eax
    test eax, eax
    jnz .asc
    call make_asc                   ; come FFmpeg: AAC-LC con frequenza e canali di stsd
    test eax, eax
    jnz .e3
.asc:
    call aac_stream_reset
    test eax, eax
    jnz .e3
    mov rcx, [r13+TK_ELST]
    test rcx, rcx
    jns .p
    xor ecx, ecx
.p: mov edx, [r13+TK_SCALE]
    mov r8d, [r13+TK_NS]
    mov r9, [r13+TK_DUR]
    xor eax, eax
    jmp .ret
.e1:
    mov eax, -1
    jmp .ret
.e2:
    mov eax, -2
    jmp .ret
.e3:
    mov eax, -3
.ret:
    pop r13
    pop r12
    pop rbx
    ret

; make_asc(r13 = traccia) -> eax = 0 e as_asc/as_ascl pronti, -1 se frequenza o canali strani
make_asc:
    mov eax, [r13+TK_RATE]
    lea rcx, [sri_tab]
    xor edx, edx
.l: cmp eax, [rcx+rdx*4]
    je .f
    inc edx
    cmp edx, 13
    jb .l
    mov eax, -1
    ret
.f: mov eax, [r13+TK_CH]
    cmp eax, 8
    jne .c
    mov eax, 7
.c: cmp eax, 1
    jb .no
    cmp eax, 7
    ja .no
    shl eax, 3
    shl edx, 7
    or eax, edx
    or eax, 2 << 11
    xchg al, ah
    mov [as_mkasc], ax
    lea rax, [as_mkasc]
    mov [as_asc], rax
    mov dword [as_ascl], 2
    xor eax, eax
    ret
.no:
    mov eax, -1
    ret

; aac_stream_reset -> eax = esito di aac_init; il flusso riparte dal punto as_pos
; (per l'MP4 as_pos e' l'indice del campione)
aac_stream_reset:
    mov rdi, [as_state]
    mov rsi, [as_asc]
    mov edx, [as_ascl]
    jmp aac_init

; adts_skip -> CF alla fine; altrimenti as_pos passa al fotogramma successivo
adts_skip:
.sync:
    mov rdx, [as_pos]
    mov rsi, [as_len]
    sub rsi, rdx
    jbe .end
    mov rdi, [as_data]
    add rdi, rdx
    push rdi
    push rsi
    call aac_adts_len
    pop rsi
    pop rdi
    test eax, eax
    jnz .ok
    call skip_id3
    test rax, rax
    jnz .sk
    mov eax, 1
.sk:
    add [as_pos], rax
    jmp .sync
.ok:
    cmp rax, rsi
    ja .end
    add [as_pos], rax
    clc
    ret
.end:
    stc
    ret

; aac_stream_count -> eax = pacchetti del flusso (ADTS: li conta leggendo le intestazioni)
aac_stream_count:
    cmp dword [as_mp4], 0
    je .a
    lea rdi, [t_ctx]
    mov esi, [as_trk]
    call mp4_track
    mov eax, [rax+TK_NS]
    ret
.a: push rbx
    push qword [as_pos]
    mov rax, [as_start]
    mov [as_pos], rax
    xor ebx, ebx
.l: call adts_skip
    jc .d
    inc ebx
    jmp .l
.d: pop qword [as_pos]
    mov eax, ebx
    pop rbx
    ret

; aac_stream_seek(edi = pacchetto) -> eax = esito di aac_init: il prossimo aac_stream_frame
;   decodifica quel pacchetto, con il decodificatore azzerato
aac_stream_seek:
    cmp dword [as_mp4], 0
    je .a
    mov eax, edi
    mov [as_pos], rax
    jmp aac_stream_reset
.a: push rbx
    mov ebx, edi
    mov rax, [as_start]
    mov [as_pos], rax
.l: test ebx, ebx
    jz .d
    call adts_skip
    jc .d
    dec ebx
    jmp .l
.d: pop rbx
    jmp aac_stream_reset

; aac_stream_frame(rdi = uscita, 2048 * 8 campioni) -> eax = campioni per canale
;   (-1 pacchetto rotto: silenzio; -2 finito), ecx = canali, edx = frequenza
aac_stream_frame:
    push rbx
    push r12
    mov r12, rdi
    cmp dword [as_mp4], 0
    jne .mp4
.sync:
    mov rbx, [as_pos]
    mov rsi, [as_len]
    sub rsi, rbx
    jbe .end
    mov rdi, [as_data]
    add rdi, rbx
    push rdi
    push rsi
    call aac_adts_len
    pop rsi
    pop rdi
    test eax, eax
    jnz .ok
    call skip_id3                   ; un'etichetta ID3 in mezzo (file attaccati) o spazzatura:
    test rax, rax                   ; si salta e si cerca la prossima intestazione
    jnz .sk
    mov eax, 1
.sk:
    add [as_pos], rax
    jmp .sync
.ok:
    mov edx, eax
    mov rcx, [as_len]
    sub rcx, rbx
    cmp rdx, rcx
    ja .end
    add [as_pos], rdx
    mov rsi, [as_data]
    add rsi, rbx
    jmp .dec
.mp4:
    lea rdi, [t_ctx]
    mov esi, [as_trk]
    mov edx, [as_pos]
    call mp4_sample
    test rax, rax
    jz .end
    inc qword [as_pos]
    mov rsi, [as_data]
    add rsi, [rax+S_OFF]
    mov edx, [rax+S_SIZE]
.dec:
    mov rdi, [as_state]
    mov rcx, r12
    call aac_decode
    jmp .r
.end:
    mov eax, -2
.r: pop r12
    pop rbx
    ret

; ---------------------------------------------------------------- --aac
; aac_dump(rdi = file, rsi = byte) -> eax = codice d'uscita
aac_dump:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 8
    call aac_stream_open
    test eax, eax
    jnz .fail
    xor r13d, r13d                  ; da scartare: priming (MP4) in campioni d'uscita
    mov r14d, ecx                   ; priming nella scala della traccia
    mov ebx, edx                    ; scala
    mov r12d, 1                     ; primo fotogramma: converte la scala
.l: lea rdi, [t_pcm]
    call aac_stream_frame
    cmp eax, -2
    je .done
    test eax, eax
    jle .l
    test r12d, r12d
    jz .w
    xor r12d, r12d
    test ebx, ebx
    jz .w
    push rax
    push rcx
    mov eax, r14d                   ; priming * frequenza d'uscita / scala
    imul rax, rdx
    xor edx, edx
    div rbx
    mov r13d, eax
    pop rcx
    pop rax
.w: mov edx, eax                    ; campioni per canale
    xor esi, esi
    cmp r13d, 0
    jle .w1
    mov esi, r13d
    cmp esi, edx
    jbe .w0
    mov esi, edx
.w0:
    sub r13d, esi
.w1:
    sub edx, esi
    jz .l
    imul esi, ecx
    imul edx, ecx
    add esi, esi
    add edx, edx
    lea rsi, [t_pcm+rsi]
.wr:
    test edx, edx
    jle .l
    push rsi
    push rdx
    mov edi, 1
    SYS 1
    pop rdx
    pop rsi
    test rax, rax
    jle .done
    add rsi, rax
    sub edx, eax
    jmp .wr
.done:
    xor eax, eax
    jmp .ret
.fail:
    mov eax, 3
.ret:
    add rsp, 8
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
