; =============================================================================
;  Girino - mp4.asm: lettore (demuxer) di file MP4 / M4A / MOV (ISO BMFF, ISO/IEC 14496-12)
;
;  Legge moov/trak/mdia/minf/stbl (stsd con avc1/avc3/hev1/hvc1/mp4a, esds, avcC,
;  hvcC, stts, ctts, stsc, stsz/stz2, stco/co64, stss), mvhd/tkhd/mdhd/hdlr, la
;  prima voce utile di elst, i frammenti (mvex/trex, moof/traf/tfhd/tfdt/trun) e
;  i metadati iTunes (moov/udta/meta/ilst: ©nam ©ART ©alb covr).
;  Il file puo' stare in memoria oppure restare su disco (descrittore): allora si
;  legge a pezzi con pread e in memoria vanno solo moov e le tabelle (file di
;  qualche GB vanno bene). I dati sono non fidati: ogni lunghezza e' controllata.
;
;  Interfaccia (System V: rbx, rbp, r12-r15 conservati; nessuna libc):
;
;  mp4_ctx_size (dq): byte del contesto (MP_SIZE). Lo alloca chi chiama (bss,
;      pila o arena); mp4_open lo azzera. Le tabelle dei campioni e la copia di
;      moov (modo descrittore) sono allocate da mp4_open con mmap e liberate da
;      mp4_close.
;  mp4_open(rdi = ctx, esi = fd o -1, rdx = file in memoria, rcx = byte)
;      Con esi >= 0 si legge dal descrittore (rdx, rcx ignorati: la dimensione
;      viene da fstat); con esi = -1 il file e' rdx..rdx+rcx e deve restare li'.
;      -> eax = numero di tracce (>= 0); errori: -1 non e' un MP4 (niente moov),
;         -2 lettura fallita, -3 memoria (mmap), -4 struttura rotta.
;  mp4_track(rdi = ctx, esi = indice) -> rax = traccia (struttura TK_*, sola
;      lettura) o 0. Campi: TK_TYPE (1 video, 2 audio, 0 altro), TK_CODEC (i 4
;      byte del file: 'avc1', 'avc3', 'hev1', 'hvc1', 'mp4a', ...), TK_SCALE
;      (unita' di tempo al secondo), TK_DUR (durata, qword), TK_W/TK_H (video),
;      TK_CH/TK_RATE (audio, dalla voce di stsd), TK_OTI (esds: 0x40 AAC, 0x6B
;      MP3...), TK_EXTRA/TK_EXTRAL (avcC/hvcC intero o AudioSpecificConfig,
;      puntatore dentro moov), TK_NS (campioni), TK_ELST (media_time della
;      prima voce di elst, -1 se manca: per l'AAC sono i campioni di "priming"
;      da scartare), TK_TAB (tabella: TK_NS voci di 32 byte, vedi S_*).
;  mp4_next(rdi = ctx, esi = traccia, rdx = destinazione, ecx = spazio)
;      Copia il prossimo campione della traccia e avanza.
;      -> eax = byte (>= 0); -1 finiti, -2 spazio insufficiente (il cursore non
;         avanza), -3 lettura fallita. Del campione copiato: [ctx+MP_SPTS] pts,
;         [ctx+MP_SDTS] dts (qword, nella scala della traccia), [ctx+MP_SKEY] = 1
;         se e' un punto d'accesso (fotogramma chiave), [ctx+MP_SIDX] indice.
;  mp4_seek(rdi = ctx, esi = traccia, rdx = tempo nella scala della traccia)
;      -> eax = indice del campione chiave con dts <= tempo (0 se nessuno),
;         che diventa il prossimo di mp4_next; -1 traccia non valida.
;  mp4_sample(rdi = ctx, esi = traccia, edx = indice) -> rax = voce S_* o 0.
;      Nel modo in memoria i byte sono a [MP_MEM] + [voce+S_OFF].
;  mp4_close(rdi = ctx): libera tabelle e copie (il contesto si puo' riusare).
;  Metadati (puntatori dentro moov, testo UTF-8 non terminato, 0 se manca):
;      MP_TITLE/MP_TITLEL, MP_ARTIST/..L, MP_ALBUM/..L, MP_COVER/MP_COVERL
;      (immagine), MP_COVERT (13 JPEG, 14 PNG).
;
;  Manca: tracce cifrate (enca/encv: si vedono col loro codec ma non servono),
;  liste di edit con piu' segmenti (si usa solo la prima voce utile), sidx/mfra
;  (non servono: i frammenti si leggono tutti all'apertura).
; =============================================================================
bits 64
default rel

global mp4_ctx_size, mp4_open, mp4_track, mp4_next, mp4_seek, mp4_sample, mp4_close
global TK_SIZE_G

MP4_MAXTRK  equ 8

; contesto
MP_FD       equ 0           ; dd
MP_NTRK     equ 4           ; dd
MP_MEM      equ 8           ; dq file in memoria (0 = descrittore)
MP_FSIZE    equ 16          ; dq
MP_MOOV     equ 24          ; dq contenuto di moov
MP_MOOVL    equ 32          ; dq
MP_MOOVM    equ 40          ; dq byte mappati per moov (0 = dentro il file in memoria)
MP_TITLE    equ 48
MP_TITLEL   equ 56
MP_ARTIST   equ 64
MP_ARTISTL  equ 72
MP_ALBUM    equ 80
MP_ALBUML   equ 88
MP_COVER    equ 96
MP_COVERL   equ 104
MP_COVERT   equ 108
MP_MVTS     equ 112         ; dd scala di mvhd
MP_FRAG     equ 116         ; dd 1 = ci sono frammenti
MP_BUF      equ 120         ; dq memoria per leggere un moof (modo descrittore)
MP_BUFL     equ 128         ; dq
MP_SPTS     equ 136         ; dq
MP_SDTS     equ 144         ; dq
MP_SKEY     equ 152         ; dd
MP_SIDX     equ 156         ; dd
MP_HDR      equ 160         ; 16 byte: intestazione di una scatola letta dal disco
MP_PASS     equ 176         ; dd 0 conta, 1 riempie
MP_TRK      equ 192
MP_SIZE     equ MP_TRK + MP4_MAXTRK * 128

; traccia
TK_ID       equ 0
TK_TYPE     equ 4
TK_CODEC    equ 8
TK_SCALE    equ 12
TK_DUR      equ 16          ; dq
TK_W        equ 24
TK_H        equ 28
TK_CH       equ 32
TK_RATE     equ 36
TK_OTI      equ 40
TK_EXTRA    equ 48          ; dq
TK_EXTRAL   equ 56
TK_NS       equ 60
TK_TAB      equ 64          ; dq
TK_TABM     equ 72          ; dq byte mappati
TK_CUR      equ 80
TK_ELST     equ 88          ; dq (con segno)
TK_STBL     equ 96          ; dq inizio di stbl (interno)
TK_STBLE    equ 104         ; dq fine
TK_DDUR     equ 112         ; trex: durata, byte, flag predefiniti
TK_DSIZE    equ 116
TK_DFLAGS   equ 120
TK_NFR      equ 124         ; campioni nei frammenti (prima passata), poi riempiti
TK_SIZE     equ 128
TK_FDTS     equ 96          ; dopo la tabella: dts del prossimo frammento (riusa TK_STBL)

; voce della tabella dei campioni
S_OFF       equ 0           ; dq posizione nel file
S_DTS       equ 8           ; dq
S_SIZE      equ 16          ; dd
S_CTO       equ 20          ; dd (con segno): pts = dts + cto
S_FLAGS     equ 24          ; dd bit 0 = chiave
S_ESIZE     equ 32

section .rodata
mp4_ctx_size: dq MP_SIZE
TK_SIZE_G:    dq TK_SIZE

section .text

%macro SYS 1
    mov eax, %1
    syscall
%endmacro

; be32 r, [m]
%macro BE32 2
    mov %1, %2
    bswap %1
%endmacro

; ---------------------------------------------------------------- memoria
; mmap_anon(rdi = byte) -> rax = memoria o 0
mmap_anon:
    mov rsi, rdi
    xor edi, edi
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    jb .r
    xor eax, eax
.r: ret

; rd(r15 = ctx, rsi = posizione, rdx = byte, rdi = destinazione) -> CF se non riesce
rd:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rdx
    mov rbx, rsi
    mov rax, rsi
    add rax, rdx
    jc .no
    cmp rax, [r15+MP_FSIZE]
    ja .no
    mov rax, [r15+MP_MEM]
    test rax, rax
    jz .fd
    lea rsi, [rax+rbx]
    mov rcx, rdx
    rep movsb
    clc
    jmp .r
.fd:
    test r13, r13
    jz .ok
    mov edi, [r15+MP_FD]
    mov rsi, r12
    mov rdx, r13
    mov r10, rbx
    SYS 17
    test rax, rax
    jle .no
    add r12, rax
    add rbx, rax
    sub r13, rax
    jmp .fd
.ok:
    clc
    jmp .r
.no:
    stc
.r: pop r13
    pop r12
    pop rbx
    ret

; ---------------------------------------------------------------- scatole
; box_next(rsi = cursore, rdx = fine) -> CF se finite; eax = tipo, r8 = contenuto,
; r9 = fine del contenuto, rsi = scatola successiva
box_next:
    mov rcx, rdx
    sub rcx, rsi
    cmp rcx, 8
    jb .no
    mov r9d, [rsi]
    bswap r9d
    lea r8, [rsi+8]
    cmp r9, 1
    jne .s0
    cmp rcx, 16
    jb .no
    mov r9, [rsi+8]
    bswap r9
    add r8, 8
    jmp .chk
.s0:
    test r9, r9
    jnz .chk
    mov r9, rcx
.chk:
    cmp r9, rcx
    ja .no
    mov rax, r8
    sub rax, rsi
    cmp r9, rax
    jb .no
    add r9, rsi
    mov eax, [rsi+4]
    mov rsi, r9
    clc
    ret
.no:
    stc
    ret

; desc_len(rsi = cursore, rdx = fine) -> eax = lunghezza del descrittore MPEG-4, rsi dopo; CF se rotto
desc_len:
    xor eax, eax
    mov ecx, 4
.l: cmp rsi, rdx
    jae .no
    movzx r8d, byte [rsi]
    inc rsi
    shl eax, 7
    mov r9d, r8d
    and r9d, 0x7f
    or eax, r9d
    test r8d, 0x80
    jz .ok
    dec ecx
    jnz .l
.no:
    stc
    ret
.ok:
    clc
    ret

; ---------------------------------------------------------------- apertura
; mp4_open(rdi = ctx, esi = fd o -1, rdx = memoria, rcx = byte) -> eax
mp4_open:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 152                    ; struct stat
    mov r15, rdi
    mov ebx, esi
    mov r12, rdx
    mov r13, rcx
    mov rdi, r15
    mov ecx, MP_SIZE
    xor eax, eax
    rep stosb
    mov [r15+MP_FD], ebx
    test ebx, ebx
    js .mem
    mov edi, ebx
    mov rsi, rsp
    SYS 5
    test rax, rax
    js .e2
    mov rax, [rsp+48]               ; st_size
    mov [r15+MP_FSIZE], rax
    jmp .scan
.mem:
    mov [r15+MP_MEM], r12
    mov [r15+MP_FSIZE], r13
.scan:                              ; prima passata: moov, e i moof si contano
    mov dword [r15+MP_PASS], 0
    xor ebp, ebp                    ; posizione
    xor r14d, r14d                  ; moov trovato
.t: call top_box                    ; -> eax tipo, rbx contenuto (posizione), r12 byte, rbp successiva
    jc .tend
    cmp eax, 'moov'
    jne .t1
    test r14d, r14d
    jnz .t
    mov r14d, 1
    call load_moov
    test eax, eax
    jnz .ret
    jmp .t
.t1:
    cmp eax, 'moof'
    jne .t
    test r14d, r14d                 ; frammenti prima di moov: si ignorano
    jz .t
    mov dword [r15+MP_FRAG], 1
    call do_moof
    jmp .t
.tend:
    test r14d, r14d
    jz .e1
    xor ecx, ecx                    ; tabelle
.al:
    cmp ecx, [r15+MP_NTRK]
    jge .fill
    imul eax, ecx, TK_SIZE
    lea rbx, [r15+MP_TRK+rax]
    push rcx
    call stbl_count                 ; eax = campioni di stbl
    add eax, [rbx+TK_NFR]
    jc .toomany
    cmp eax, 0x4000000
    jb .al1
.toomany:
    mov eax, 0x4000000
.al1:
    mov [rbx+TK_NS], eax
    test eax, eax
    jz .al2
    mov edi, eax
    shl rdi, 5
    add rdi, 4095
    and rdi, -4096
    mov [rbx+TK_TABM], rdi
    call mmap_anon
    mov [rbx+TK_TAB], rax
    test rax, rax
    jnz .al2
    mov qword [rbx+TK_TABM], 0
    pop rcx
    jmp .e3
.al2:
    pop rcx
    inc ecx
    jmp .al
.fill:
    xor ecx, ecx
.fl:
    cmp ecx, [r15+MP_NTRK]
    jge .frag
    imul eax, ecx, TK_SIZE
    lea rbx, [r15+MP_TRK+rax]
    push rcx
    call stbl_fill                  ; eax = campioni riempiti
    mov [rbx+TK_NFR], eax           ; da qui si aggiungono i frammenti
    mov rcx, [rbx+TK_TAB]
    xor edx, edx
    xor r8d, r8d
    test eax, eax
    jz .fl1
    dec eax                         ; dts del prossimo: ultimo + (durata stimata = 0)
    shl rax, 5
    mov rdx, [rcx+rax+S_DTS]
.fl1:
    mov [rbx+TK_FDTS], rdx
    pop rcx
    inc ecx
    jmp .fl
.frag:
    cmp dword [r15+MP_FRAG], 0
    je .fdone
    mov dword [r15+MP_PASS], 1
    xor ebp, ebp
.f2:
    call top_box
    jc .fdone
    cmp eax, 'moof'
    jne .f2
    call do_moof
    jmp .f2
.fdone:
    xor ecx, ecx                    ; durata dai frammenti se mdhd non la dice
.fd1:
    cmp ecx, [r15+MP_NTRK]
    jge .done
    imul eax, ecx, TK_SIZE
    lea rbx, [r15+MP_TRK+rax]
    mov eax, [rbx+TK_NFR]
    mov [rbx+TK_NS], eax
    cmp dword [r15+MP_FRAG], 0
    je .fd2
    cmp qword [rbx+TK_DUR], 0
    jne .fd2
    mov rax, [rbx+TK_FDTS]
    mov [rbx+TK_DUR], rax
.fd2:
    inc ecx
    jmp .fd1
.done:
    xor ecx, ecx                    ; le tracce senza campioni restano, vuote
.dn:
    cmp ecx, [r15+MP_NTRK]
    jge .dn2
    imul eax, ecx, TK_SIZE
    mov dword [r15+MP_TRK+rax+TK_CUR], 0
    inc ecx
    jmp .dn
.dn2:
    mov eax, [r15+MP_NTRK]
    jmp .ret
.e1:
    mov eax, -1
    jmp .ret
.e2:
    mov eax, -2
    jmp .ret
.e3:
    mov rdi, r15
    call mp4_close
    mov eax, -3
.ret:
    add rsp, 152
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; top_box: r15 = ctx, rbp = posizione -> CF alla fine; eax = tipo, rbx = posizione del
; contenuto, r12 = byte del contenuto, rbp = scatola successiva
top_box:
    mov rax, [r15+MP_FSIZE]
    sub rax, rbp
    jbe .no
    cmp rax, 8
    jb .no
    mov edx, 16
    cmp rax, 16
    jae .h
    mov edx, 8
.h: lea rdi, [r15+MP_HDR]
    mov rsi, rbp
    push rax
    call rd
    pop rax
    jc .no
    mov ecx, [r15+MP_HDR]
    bswap ecx
    mov rdx, 8
    cmp rcx, 1
    jne .s0
    cmp rax, 16
    jb .no
    mov rcx, [r15+MP_HDR+8]
    bswap rcx
    mov edx, 16
    jmp .c
.s0:
    test rcx, rcx
    jnz .c
    mov rcx, rax
.c: cmp rcx, rax
    ja .no
    cmp rcx, rdx
    jb .no
    lea rbx, [rbp+rdx]
    mov r12, rcx
    sub r12, rdx
    add rbp, rcx
    mov eax, [r15+MP_HDR+4]
    clc
    ret
.no:
    stc
    ret

; get_box: rbx = posizione, r12 = byte -> rax = contenuto in memoria (o 0); nel modo
; descrittore usa MP_BUF (al massimo 64 MB)
get_box:
    mov rax, [r15+MP_MEM]
    test rax, rax
    jz .fd
    add rax, rbx
    ret
.fd:
    cmp r12, 64 << 20
    ja .no
    cmp r12, [r15+MP_BUFL]
    jbe .rd
    mov rdi, [r15+MP_BUF]
    test rdi, rdi
    jz .m
    mov rsi, [r15+MP_BUFL]
    SYS 11
    mov qword [r15+MP_BUF], 0
    mov qword [r15+MP_BUFL], 0
.m: lea rdi, [r12+4095]
    and rdi, -4096
    push rdi
    call mmap_anon
    pop rdi
    test rax, rax
    jz .no
    mov [r15+MP_BUF], rax
    mov [r15+MP_BUFL], rdi
.rd:
    mov rdi, [r15+MP_BUF]
    mov rsi, rbx
    mov rdx, r12
    call rd
    jc .no
    mov rax, [r15+MP_BUF]
    ret
.no:
    xor eax, eax
    ret

; load_moov: rbx = posizione, r12 = byte -> eax = 0 o errore
load_moov:
    push rbp
    mov rax, [r15+MP_MEM]
    test rax, rax
    jz .fd
    add rax, rbx
    jmp .p
.fd:
    cmp r12, 256 << 20
    ja .e4
    lea rdi, [r12+4095]
    and rdi, -4096
    mov [r15+MP_MOOVM], rdi
    call mmap_anon
    test rax, rax
    jz .e3
    mov [r15+MP_MOOV], rax
    mov rdi, rax
    mov rsi, rbx
    mov rdx, r12
    call rd
    jc .e2
    mov rax, [r15+MP_MOOV]
.p: mov [r15+MP_MOOV], rax
    mov [r15+MP_MOOVL], r12
    mov rsi, rax
    lea rdx, [rax+r12]
.l: call box_next
    jc .ok
    push rsi
    push rdx
    cmp eax, 'mvhd'
    jne .a
    call do_mvhd
    jmp .n
.a: cmp eax, 'trak'
    jne .b
    call do_trak
    jmp .n
.b: cmp eax, 'mvex'
    jne .c
    call do_mvex
    jmp .n
.c: cmp eax, 'udta'
    jne .n
    call do_udta
.n: pop rdx
    pop rsi
    jmp .l
.ok:
    xor eax, eax
    pop rbp
    ret
.e2:
    mov eax, -2
    pop rbp
    ret
.e3:
    mov qword [r15+MP_MOOVM], 0
    mov eax, -3
    pop rbp
    ret
.e4:
    mov eax, -4
    pop rbp
    ret

; do_mvhd(r8 = contenuto, r9 = fine)
do_mvhd:
    mov rax, r9
    sub rax, r8
    cmp byte [r8], 1
    je .v1
    cmp rax, 16
    jb .r
    BE32 eax, [r8+12]
    jmp .s
.v1:
    cmp rax, 24
    jb .r
    BE32 eax, [r8+20]
.s: mov [r15+MP_MVTS], eax
.r: ret

; do_mvex: trex -> valori predefiniti della traccia
do_mvex:
    mov rsi, r8
    mov rdx, r9
.l: call box_next
    jc .r
    cmp eax, 'trex'
    jne .l
    mov rax, r9
    sub rax, r8
    cmp rax, 24
    jb .l
    BE32 eax, [r8+4]
    call trk_by_id
    test rcx, rcx
    jz .l
    BE32 eax, [r8+12]
    mov [rcx+TK_DDUR], eax
    BE32 eax, [r8+16]
    mov [rcx+TK_DSIZE], eax
    BE32 eax, [r8+20]
    mov [rcx+TK_DFLAGS], eax
    jmp .l
.r: ret

; trk_by_id(eax = id) -> rcx = traccia o 0
trk_by_id:
    xor ecx, ecx
.l: cmp ecx, [r15+MP_NTRK]
    jge .no
    imul r10d, ecx, TK_SIZE
    lea r10, [r15+MP_TRK+r10]
    cmp [r10+TK_ID], eax
    je .y
    inc ecx
    jmp .l
.y: mov rcx, r10
    ret
.no:
    xor ecx, ecx
    ret

; do_udta: meta/ilst
do_udta:
    mov rsi, r8
    mov rdx, r9
.l: call box_next
    jc .r
    cmp eax, 'meta'
    jne .l
    mov rsi, r8
    mov rdx, r9
    mov rax, rdx
    sub rax, rsi
    cmp rax, 4
    jb .r
    cmp dword [rsi], 0              ; meta e' una FullBox (ISO); in QuickTime no
    jne .m
    add rsi, 4
.m: call box_next
    jc .r
    cmp eax, 'ilst'
    jne .m
    mov rsi, r8
    mov rdx, r9
.i: call box_next
    jc .r
    lea r11, [r15+MP_TITLE]
    cmp eax, 0x6D616EA9             ; ©nam
    je .d
    lea r11, [r15+MP_ARTIST]
    cmp eax, 0x545241A9             ; ©ART
    je .d
    lea r11, [r15+MP_ALBUM]
    cmp eax, 0x626C61A9             ; ©alb
    je .d
    lea r11, [r15+MP_COVER]
    cmp eax, 'covr'
    jne .i
.d: push rsi
    push rdx
    mov rsi, r8
    mov rdx, r9
    call box_next
    jc .d2
    cmp eax, 'data'
    jne .d2
    mov rax, r9
    sub rax, r8
    cmp rax, 8
    jb .d2
    lea rax, [r8+8]
    mov [r11], rax
    mov rax, r9
    sub rax, r8
    sub eax, 8
    mov [r11+8], eax
    lea rax, [r15+MP_COVER]
    cmp r11, rax
    jne .d2
    BE32 eax, [r8]
    and eax, 0xFFFFFF
    mov [r15+MP_COVERT], eax
.d2:
    pop rdx
    pop rsi
    jmp .i
.r: ret

; do_trak(r8, r9)
do_trak:
    push rbx
    mov eax, [r15+MP_NTRK]
    cmp eax, MP4_MAXTRK
    jae .r
    imul eax, eax, TK_SIZE
    lea rbx, [r15+MP_TRK+rax]
    mov qword [rbx+TK_ELST], -1
    mov rsi, r8
    mov rdx, r9
.l: call box_next
    jc .end
    push rsi
    push rdx
    cmp eax, 'tkhd'
    jne .a
    mov rax, r9
    sub rax, r8
    mov ecx, 12
    cmp byte [r8], 1
    jne .t0
    mov ecx, 20
.t0:
    lea rdx, [rcx+4]
    cmp rax, rdx
    jb .n
    BE32 eax, [r8+rcx]
    mov [rbx+TK_ID], eax
    jmp .n
.a: cmp eax, 'edts'
    jne .b
    call do_edts
    jmp .n
.b: cmp eax, 'mdia'
    jne .n
    call do_mdia
.n: pop rdx
    pop rsi
    jmp .l
.end:
    cmp qword [rbx+TK_STBL], 0      ; senza stbl la traccia non conta
    je .r
    inc dword [r15+MP_NTRK]
.r: pop rbx
    ret

; do_edts: prima voce di elst con media_time >= 0
do_edts:
    mov rsi, r8
    mov rdx, r9
.l: call box_next
    jc .r
    cmp eax, 'elst'
    jne .l
    mov rax, r9
    sub rax, r8
    cmp rax, 8
    jb .r
    BE32 ecx, [r8+4]                ; voci
    lea rsi, [r8+8]
    cmp byte [r8], 1
    je .v1
.v0:
    test ecx, ecx
    jz .r
    lea rax, [rsi+12]
    cmp rax, r9
    ja .r
    BE32 eax, [rsi+4]
    add rsi, 12
    dec ecx
    cmp eax, -1
    je .v0
    movsxd rax, eax
    mov [rbx+TK_ELST], rax
    ret
.v1:
    test ecx, ecx
    jz .r
    lea rax, [rsi+20]
    cmp rax, r9
    ja .r
    mov rax, [rsi+8]
    bswap rax
    add rsi, 20
    dec ecx
    cmp rax, -1
    je .v1
    mov [rbx+TK_ELST], rax
.r: ret

; do_mdia (rbx = traccia)
do_mdia:
    mov rsi, r8
    mov rdx, r9
.l: call box_next
    jc .r
    cmp eax, 'mdhd'
    jne .a
    mov rax, r9
    sub rax, r8
    cmp byte [r8], 1
    je .m1
    cmp rax, 20
    jb .l
    BE32 eax, [r8+12]
    mov [rbx+TK_SCALE], eax
    BE32 eax, [r8+16]
    mov [rbx+TK_DUR], rax
    jmp .l
.m1:
    cmp rax, 32
    jb .l
    BE32 eax, [r8+20]
    mov [rbx+TK_SCALE], eax
    mov rax, [r8+24]
    bswap rax
    mov [rbx+TK_DUR], rax
    jmp .l
.a: cmp eax, 'hdlr'
    jne .b
    mov rax, r9
    sub rax, r8
    cmp rax, 12
    jb .l
    mov eax, [r8+8]
    mov ecx, 1
    cmp eax, 'vide'
    je .h
    mov ecx, 2
    cmp eax, 'soun'
    je .h
    xor ecx, ecx
.h: mov [rbx+TK_TYPE], ecx
    jmp .l
.b: cmp eax, 'minf'
    jne .l
    push rsi
    push rdx
    mov rsi, r8
    mov rdx, r9
.c: call box_next
    jc .c2
    cmp eax, 'stbl'
    jne .c
    mov [rbx+TK_STBL], r8
    mov [rbx+TK_STBLE], r9
    call do_stsd
.c2:
    pop rdx
    pop rsi
    jmp .l
.r: ret

; find(rbx = traccia, edi = tipo) -> r8, r9 della scatola in stbl; CF se manca
find:
    mov rsi, [rbx+TK_STBL]
    mov rdx, [rbx+TK_STBLE]
    test rsi, rsi
    jz .no
.l: call box_next
    jc .no
    cmp eax, edi
    jne .l
    clc
    ret
.no:
    stc
    ret

; do_stsd: codec, dimensioni, extradata
do_stsd:
    push rsi
    push rdx
    mov edi, 'stsd'
    call find
    jc .r
    mov rax, r9
    sub rax, r8
    cmp rax, 8
    jb .r
    lea rsi, [r8+8]                 ; prima voce
    mov rdx, r9
    call box_next
    jc .r
    mov [rbx+TK_CODEC], eax
    cmp dword [rbx+TK_TYPE], 1
    je .vid
    cmp dword [rbx+TK_TYPE], 2
    jne .r
    mov rax, r9                     ; audio: voce di 28 byte (+16 v1, +36 v2)
    sub rax, r8
    cmp rax, 28
    jb .r
    movzx ecx, word [r8+16]
    xchg cl, ch
    mov [rbx+TK_CH], ecx
    movzx ecx, word [r8+24]
    xchg cl, ch
    mov [rbx+TK_RATE], ecx
    movzx ecx, word [r8+8]
    xchg cl, ch
    lea rsi, [r8+28]
    cmp ecx, 1
    jne .a2
    add rsi, 16
.a2:
    cmp ecx, 2
    jne .a3
    add rsi, 36
    cmp rax, 64
    jb .a3
    mov rcx, [r8+32]                ; v2: frequenza double e canali
    bswap rcx
    movq xmm0, rcx
    cvttsd2si ecx, xmm0
    mov [rbx+TK_RATE], ecx
    BE32 ecx, [r8+40]
    mov [rbx+TK_CH], ecx
.a3:
    mov rdx, r9
.ab:
    call box_next
    jc .r
    cmp eax, 'esds'
    je .esds
    cmp eax, 'wave'                 ; QuickTime: esds dentro wave
    jne .ab
    mov rsi, r8
    mov rdx, r9
    jmp .ab
.esds:
    lea rsi, [r8+4]
    mov rdx, r9
    cmp rsi, rdx
    jae .r
    cmp byte [rsi], 3
    jne .r
    inc rsi
    call desc_len
    jc .r
    lea rax, [rsi+3]
    cmp rax, rdx
    ja .r
    movzx ecx, byte [rsi+2]
    add rsi, 3
    test ecx, 0x80
    jz .e1
    add rsi, 2
.e1:
    test ecx, 0x40
    jz .e2
    cmp rsi, rdx
    jae .r
    movzx eax, byte [rsi]
    lea rsi, [rsi+rax+1]
.e2:
    test ecx, 0x20
    jz .e3
    add rsi, 2
.e3:
    cmp rsi, rdx
    jae .r
    cmp byte [rsi], 4
    jne .r
    inc rsi
    call desc_len
    jc .r
    lea rax, [rsi+13]
    cmp rax, rdx
    ja .r
    movzx eax, byte [rsi]
    mov [rbx+TK_OTI], eax
    add rsi, 13
    cmp rsi, rdx
    jae .r
    cmp byte [rsi], 5
    jne .r
    inc rsi
    call desc_len
    jc .r
    lea rcx, [rsi+rax]
    cmp rcx, rdx
    ja .r
    mov [rbx+TK_EXTRA], rsi
    mov [rbx+TK_EXTRAL], eax
    jmp .r
.vid:
    mov rax, r9
    sub rax, r8
    cmp rax, 78
    jb .r
    movzx ecx, word [r8+24]
    xchg cl, ch
    mov [rbx+TK_W], ecx
    movzx ecx, word [r8+26]
    xchg cl, ch
    mov [rbx+TK_H], ecx
    lea rsi, [r8+78]
    mov rdx, r9
.vb:
    call box_next
    jc .r
    cmp eax, 'avcC'
    je .vx
    cmp eax, 'hvcC'
    jne .vb
.vx:
    mov [rbx+TK_EXTRA], r8
    mov rax, r9
    sub rax, r8
    mov [rbx+TK_EXTRAL], eax
.r: pop rdx
    pop rsi
    ret

; ---------------------------------------------------------------- tabelle da stbl
; stbl_count(rbx = traccia) -> eax = campioni (da stsz/stz2)
stbl_count:
    mov edi, 'stsz'
    call find
    jnc .s
    mov edi, 'stz2'
    call find
    jc .no
.s: mov rax, r9
    sub rax, r8
    cmp rax, 12
    jb .no
    BE32 eax, [r8+8]
    ret
.no:
    xor eax, eax
    ret

; stbl_fill(rbx = traccia) -> eax = campioni scritti
SF_N    equ 0       ; campioni (da stsz)
SF_CS   equ 4       ; dimensione costante (0 = tabella)
SF_FS   equ 8       ; bit per voce (stz2) o 32
SF_SZ   equ 16      ; dq voci di stsz
SF_SZE  equ 24
SF_CO   equ 32      ; dq voci di stco/co64
SF_NC   equ 40      ; chunk
SF_C64  equ 44
SF_SC   equ 48      ; dq stsc
SF_NSC  equ 56
SF_S    equ 60      ; campioni scritti
SF_SIZE equ 64
stbl_fill:
    push rbp
    push r12
    push r13
    push r14
    sub rsp, SF_SIZE
    mov dword [rsp+SF_S], 0
    mov r14, [rbx+TK_TAB]
    test r14, r14
    jz .out
    mov dword [rsp+SF_FS], 32
    mov edi, 'stsz'
    call find
    jnc .z1
    mov edi, 'stz2'
    call find
    jc .out
    mov rax, r9
    sub rax, r8
    cmp rax, 12
    jb .out
    movzx eax, byte [r8+7]
    mov [rsp+SF_FS], eax
    mov dword [rsp+SF_CS], 0
    jmp .z2
.z1:
    mov rax, r9
    sub rax, r8
    cmp rax, 12
    jb .out
    BE32 eax, [r8+4]
    mov [rsp+SF_CS], eax
.z2:
    BE32 eax, [r8+8]
    cmp eax, [rbx+TK_NS]
    jbe .z3
    mov eax, [rbx+TK_NS]
.z3:
    mov [rsp+SF_N], eax
    lea rax, [r8+12]
    mov [rsp+SF_SZ], rax
    mov [rsp+SF_SZE], r9
    mov dword [rsp+SF_C64], 0       ; chunk
    mov edi, 'stco'
    call find
    jnc .c1
    mov edi, 'co64'
    call find
    jc .out
    mov dword [rsp+SF_C64], 1
.c1:
    mov rax, r9
    sub rax, r8
    cmp rax, 8
    jb .out
    sub rax, 8
    shr rax, 2
    cmp dword [rsp+SF_C64], 0
    je .c2
    shr rax, 1
.c2:
    BE32 ecx, [r8+4]
    cmp rcx, rax
    jbe .c3
    mov ecx, eax
.c3:
    mov [rsp+SF_NC], ecx
    lea rax, [r8+8]
    mov [rsp+SF_CO], rax
    mov edi, 'stsc'
    call find
    jc .out
    mov rax, r9
    sub rax, r8
    cmp rax, 8
    jb .out
    sub rax, 8
    xor edx, edx
    mov ecx, 12
    div rcx
    BE32 ecx, [r8+4]
    cmp rcx, rax
    jbe .c4
    mov ecx, eax
.c4:
    mov [rsp+SF_NSC], ecx
    lea rax, [r8+8]
    mov [rsp+SF_SC], rax
    ; posizioni e dimensioni
    xor r12d, r12d                  ; voce di stsc
    xor ebp, ebp                    ; campione
.e: cmp r12d, [rsp+SF_NSC]
    jge .sz
    imul eax, r12d, 12
    add rax, [rsp+SF_SC]
    BE32 r13d, [rax]                ; primo chunk (da 1)
    BE32 r10d, [rax+4]              ; campioni per chunk
    mov r11d, [rsp+SF_NC]           ; ultimo
    lea ecx, [r12+1]
    cmp ecx, [rsp+SF_NSC]
    jge .e1
    BE32 r11d, [rax+12]
    dec r11d
    cmp r11d, [rsp+SF_NC]
    jbe .e1
    mov r11d, [rsp+SF_NC]
.e1:
    test r13d, r13d
    jz .en
.ch:
    cmp r13d, r11d
    ja .en
    mov rax, [rsp+SF_CO]            ; posizione del chunk
    lea ecx, [r13-1]
    cmp dword [rsp+SF_C64], 0
    jne .ch64
    BE32 r8d, [rax+rcx*4]
    jmp .ch1
.ch64:
    mov r8, [rax+rcx*8]
    bswap r8
.ch1:
    xor r9d, r9d
.k: cmp r9d, r10d
    jae .chn
    cmp ebp, [rsp+SF_N]
    jae .sz
    call samp_size                  ; ebp -> eax
    mov rcx, rbp
    shl rcx, 5
    mov [r14+rcx+S_OFF], r8
    mov [r14+rcx+S_SIZE], eax
    mov qword [r14+rcx+S_DTS], 0
    mov dword [r14+rcx+S_CTO], 0
    mov dword [r14+rcx+S_FLAGS], 1
    add r8, rax
    inc ebp
    inc r9d
    jmp .k
.chn:
    inc r13d
    jmp .ch
.en:
    inc r12d
    jmp .e
.sz:
    mov [rsp+SF_S], ebp
    ; tempi
    mov edi, 'stts'
    call find
    jc .ct
    mov rax, r9
    sub rax, r8
    cmp rax, 8
    jb .ct
    BE32 ecx, [r8+4]
    lea rsi, [r8+8]
    xor edx, edx                    ; dts
    xor ebp, ebp
.tt:
    test ecx, ecx
    jz .ct
    lea rax, [rsi+8]
    cmp rax, r9
    ja .ct
    BE32 r10d, [rsi]
    BE32 r11d, [rsi+4]
    add rsi, 8
    dec ecx
.t1:
    test r10d, r10d
    jz .tt
    cmp ebp, [rsp+SF_S]
    jae .ct
    mov rax, rbp
    shl rax, 5
    mov [r14+rax+S_DTS], rdx
    add rdx, r11
    inc ebp
    dec r10d
    jmp .t1
.ct:
    mov edi, 'ctts'
    call find
    jc .ss
    mov rax, r9
    sub rax, r8
    cmp rax, 8
    jb .ss
    BE32 ecx, [r8+4]
    lea rsi, [r8+8]
    xor ebp, ebp
.c5:
    test ecx, ecx
    jz .ss
    lea rax, [rsi+8]
    cmp rax, r9
    ja .ss
    BE32 r10d, [rsi]
    BE32 r11d, [rsi+4]
    add rsi, 8
    dec ecx
.c6:
    test r10d, r10d
    jz .c5
    cmp ebp, [rsp+SF_S]
    jae .ss
    mov rax, rbp
    shl rax, 5
    mov [r14+rax+S_CTO], r11d
    inc ebp
    dec r10d
    jmp .c6
.ss:
    mov edi, 'stss'
    call find
    jc .out
    mov rax, r9
    sub rax, r8
    cmp rax, 8
    jb .out
    xor ebp, ebp                    ; tutti non chiave
.s0:
    cmp ebp, [rsp+SF_S]
    jae .s1
    mov rax, rbp
    shl rax, 5
    mov dword [r14+rax+S_FLAGS], 0
    inc ebp
    jmp .s0
.s1:
    BE32 ecx, [r8+4]
    lea rsi, [r8+8]
.s2:
    test ecx, ecx
    jz .out
    lea rax, [rsi+4]
    cmp rax, r9
    ja .out
    BE32 eax, [rsi]
    add rsi, 4
    dec ecx
    dec eax
    cmp eax, [rsp+SF_S]
    jae .s2
    shl rax, 5
    mov dword [r14+rax+S_FLAGS], 1
    jmp .s2
.out:
    mov eax, [rsp+SF_S]
    add rsp, SF_SIZE
    pop r14
    pop r13
    pop r12
    pop rbp
    ret

; samp_size: ebp = campione, [rsp+8+SF_*] -> eax (0 se fuori dalla tabella)
samp_size:
    mov eax, [rsp+8+SF_CS]
    test eax, eax
    jnz .r
    mov rsi, [rsp+8+SF_SZ]
    mov rdx, [rsp+8+SF_SZE]
    mov ecx, [rsp+8+SF_FS]
    cmp ecx, 32
    je .b32
    cmp ecx, 16
    je .b16
    cmp ecx, 8
    je .b8
    mov eax, ebp                    ; 4 bit
    shr eax, 1
    add rsi, rax
    cmp rsi, rdx
    jae .z
    movzx eax, byte [rsi]
    test ebp, 1
    jnz .lo
    shr eax, 4
    ret
.lo:
    and eax, 15
    ret
.b8:
    add rsi, rbp
    cmp rsi, rdx
    jae .z
    movzx eax, byte [rsi]
    ret
.b16:
    lea rsi, [rsi+rbp*2]
    lea rax, [rsi+2]
    cmp rax, rdx
    ja .z
    movzx eax, word [rsi]
    xchg al, ah
    ret
.b32:
    lea rsi, [rsi+rbp*4]
    lea rax, [rsi+4]
    cmp rax, rdx
    ja .z
    BE32 eax, [rsi]
.r: ret
.z: xor eax, eax
    ret

; ---------------------------------------------------------------- frammenti
; do_moof: rbx = posizione del contenuto, r12 = byte; MP_PASS 0 conta, 1 riempie
do_moof:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    sub rsp, 48                     ; [rsp] inizio del moof nel file, +8 traccia, +16 base, +24 dati
    lea rax, [rbx-8]                ; l'inizio della scatola (intestazione di 8 byte)
    mov [rsp], rax
    call get_box
    test rax, rax
    jz .r
    mov rsi, rax
    lea rdx, [rax+r12]
.l: call box_next
    jc .r
    cmp eax, 'traf'
    jne .l
    push rsi
    push rdx
    mov qword [rsp+16+8], 0
    mov rax, [rsp+16]
    mov [rsp+16+16], rax            ; base = inizio del moof
    mov [rsp+16+24], rax
    mov rsi, r8
    mov rdx, r9
.t: call box_next
    jc .tn
    cmp eax, 'tfhd'
    jne .t2
    mov rax, r9
    sub rax, r8
    cmp rax, 8
    jb .t
    BE32 eax, [r8+4]
    push rdx
    call trk_by_id
    pop rdx
    mov [rsp+16+8], rcx
    test rcx, rcx
    jz .t
    BE32 r10d, [r8]
    and r10d, 0xFFFFFF
    lea r11, [r8+8]
    test r10d, 1
    jz .h1
    lea rax, [r11+8]
    cmp rax, r9
    ja .t
    mov rax, [r11]
    bswap rax
    mov [rsp+16+16], rax
    mov [rsp+16+24], rax
    add r11, 8
.h1:
    test r10d, 2
    jz .h2
    add r11, 4
.h2:
    mov eax, [rcx+TK_DDUR]          ; predefiniti di questo traf
    mov [rsp+16+32], eax
    mov eax, [rcx+TK_DSIZE]
    mov [rsp+16+36], eax
    mov eax, [rcx+TK_DFLAGS]
    mov [rsp+16+40], eax
    test r10d, 8
    jz .h3
    lea rax, [r11+4]
    cmp rax, r9
    ja .t
    BE32 eax, [r11]
    mov [rsp+16+32], eax
    add r11, 4
.h3:
    test r10d, 0x10
    jz .h4
    lea rax, [r11+4]
    cmp rax, r9
    ja .t
    BE32 eax, [r11]
    mov [rsp+16+36], eax
    add r11, 4
.h4:
    test r10d, 0x20
    jz .t
    lea rax, [r11+4]
    cmp rax, r9
    ja .t
    BE32 eax, [r11]
    mov [rsp+16+40], eax
    jmp .t
.t2:
    mov rcx, [rsp+16+8]
    test rcx, rcx
    jz .t
    cmp eax, 'tfdt'
    jne .t3
    cmp dword [r15+MP_PASS], 0
    je .t
    mov rax, r9
    sub rax, r8
    cmp byte [r8], 1
    je .d1
    cmp rax, 8
    jb .t
    BE32 eax, [r8+4]
    mov [rcx+TK_FDTS], rax
    jmp .t
.d1:
    cmp rax, 12
    jb .t
    mov rax, [r8+4]
    bswap rax
    mov [rcx+TK_FDTS], rax
    jmp .t
.t3:
    cmp eax, 'trun'
    jne .t
    push rsi
    push rdx
    call do_trun
    pop rdx
    pop rsi
    jmp .t
.tn:
    pop rdx
    pop rsi
    jmp .l
.r: add rsp, 48
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; do_trun: r8, r9 = contenuto; rcx = traccia; [rsp+8+16+16...] lo stato del traf
; (chiamata da do_moof con due push: lo stato e' a rsp+8+16+16)
TR      equ 8+16+16
do_trun:
    push rbx
    push rbp
    push r12
    push r13
    push r14
TRB     equ TR+40
    mov rbx, rcx
    mov rax, r9
    sub rax, r8
    cmp rax, 8
    jb .r
    BE32 r10d, [r8]
    and r10d, 0xFFFFFF              ; flag
    BE32 r12d, [r8+4]               ; campioni
    lea rsi, [r8+8]
    mov r13, [rsp+TRB+24]           ; posizione dei dati
    test r10d, 1
    jz .f1
    lea rax, [rsi+4]
    cmp rax, r9
    ja .r
    BE32 eax, [rsi]
    movsxd rax, eax
    add rax, [rsp+TRB+16]
    mov r13, rax
    add rsi, 4
.f1:
    mov r14d, -1                    ; flag del primo campione
    test r10d, 4
    jz .f2
    lea rax, [rsi+4]
    cmp rax, r9
    ja .r
    BE32 r14d, [rsi]
    add rsi, 4
.f2:
    xor ecx, ecx                    ; byte per campione
    mov eax, r10d
    shr eax, 8
    and eax, 15
.pc:
    test eax, eax
    jz .pc2
    mov edx, eax
    and edx, 1
    add ecx, edx
    shr eax, 1
    jmp .pc
.pc2:
    shl ecx, 2
    mov rax, r9                     ; non piu' campioni di quanti ne stanno
    sub rax, rsi
    test ecx, ecx
    jz .f3
    xor edx, edx
    div rcx
    cmp r12, rax
    jbe .f3
    mov r12d, eax
.f3:
    cmp dword [r15+MP_PASS], 0
    jne .fill
    mov eax, r12d
    cmp eax, 0x1000000
    jb .f4
    mov eax, 0x1000000
.f4:
    add [rbx+TK_NFR], eax
    jnc .r
    mov dword [rbx+TK_NFR], 0x3000000
    jmp .r
.fill:
    xor ebp, ebp
.s: cmp ebp, r12d
    jae .end
    mov eax, [rbx+TK_NFR]
    cmp eax, [rbx+TK_NS]
    jae .end
    mov r8d, [rsp+TRB+32]           ; durata
    mov r9d, [rsp+TRB+36]           ; byte
    mov r11d, [rsp+TRB+40]          ; flag
    test ebp, ebp
    jnz .s0
    cmp r14d, -1
    je .s0
    mov r11d, r14d
.s0:
    xor edx, edx                    ; cto
    test r10d, 0x100
    jz .s1
    BE32 r8d, [rsi]
    add rsi, 4
.s1:
    test r10d, 0x200
    jz .s2
    BE32 r9d, [rsi]
    add rsi, 4
.s2:
    test r10d, 0x400
    jz .s3
    BE32 r11d, [rsi]
    add rsi, 4
.s3:
    test r10d, 0x800
    jz .s4
    BE32 edx, [rsi]
    add rsi, 4
.s4:
    mov rcx, [rbx+TK_TAB]
    shl rax, 5
    add rcx, rax
    mov [rcx+S_OFF], r13
    mov rax, [rbx+TK_FDTS]
    mov [rcx+S_DTS], rax
    add rax, r8
    mov [rbx+TK_FDTS], rax
    mov [rcx+S_SIZE], r9d
    mov [rcx+S_CTO], edx
    xor eax, eax
    test r11d, 0x10000              ; sample_is_non_sync_sample
    setz al
    mov [rcx+S_FLAGS], eax
    add r13, r9
    inc dword [rbx+TK_NFR]
    inc ebp
    jmp .s
.end:
    mov [rsp+TRB+24], r13
.r: pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ---------------------------------------------------------------- accesso
; mp4_track(rdi = ctx, esi = indice) -> rax
mp4_track:
    xor eax, eax
    cmp esi, [rdi+MP_NTRK]
    jae .r
    imul eax, esi, TK_SIZE
    lea rax, [rdi+MP_TRK+rax]
.r: ret

; mp4_sample(rdi = ctx, esi = traccia, edx = indice) -> rax
mp4_sample:
    call mp4_track
    test rax, rax
    jz .r
    cmp edx, [rax+TK_NS]
    jae .no
    mov rax, [rax+TK_TAB]
    shl rdx, 5
    add rax, rdx
    ret
.no:
    xor eax, eax
.r: ret

; mp4_next(rdi = ctx, esi = traccia, rdx = destinazione, ecx = spazio) -> eax
mp4_next:
    push rbx
    push r12
    push r15
    mov r15, rdi
    mov r12, rdx
    mov r8d, ecx
    call mp4_track
    test rax, rax
    jz .end
    mov rbx, rax
    mov edx, [rbx+TK_CUR]
    cmp edx, [rbx+TK_NS]
    jae .end
    mov [r15+MP_SIDX], edx
    shl rdx, 5
    add rdx, [rbx+TK_TAB]
    mov eax, [rdx+S_SIZE]
    cmp eax, r8d
    ja .small
    mov rcx, [rdx+S_DTS]
    mov [r15+MP_SDTS], rcx
    movsxd rax, dword [rdx+S_CTO]
    add rcx, rax
    mov [r15+MP_SPTS], rcx
    mov eax, [rdx+S_FLAGS]
    and eax, 1
    mov [r15+MP_SKEY], eax
    mov rsi, [rdx+S_OFF]
    mov edx, [rdx+S_SIZE]
    push rdx
    mov rdi, r12
    call rd
    pop rax
    jc .err
    inc dword [rbx+TK_CUR]
    jmp .r
.end:
    mov eax, -1
    jmp .r
.small:
    mov eax, -2
    jmp .r
.err:
    mov eax, -3
.r: pop r15
    pop r12
    pop rbx
    ret

; mp4_seek(rdi = ctx, esi = traccia, rdx = tempo) -> eax
mp4_seek:
    call mp4_track
    test rax, rax
    jz .bad
    mov r8, [rax+TK_TAB]
    xor ecx, ecx                    ; indice
    xor r9d, r9d                    ; ultimo chiave con dts <= tempo
.l: cmp ecx, [rax+TK_NS]
    jae .d
    mov r10, rcx
    shl r10, 5
    cmp [r8+r10+S_DTS], rdx
    jg .d
    test dword [r8+r10+S_FLAGS], 1
    jz .n
    mov r9d, ecx
.n: inc ecx
    jmp .l
.d: mov [rax+TK_CUR], r9d
    mov eax, r9d
    ret
.bad:
    mov eax, -1
    ret

; mp4_close(rdi = ctx)
mp4_close:
    push rbx
    push r12
    mov rbx, rdi
    xor r12d, r12d
.l: cmp r12d, MP4_MAXTRK
    jge .m
    imul eax, r12d, TK_SIZE
    lea rcx, [rbx+MP_TRK+rax]
    mov rdi, [rcx+TK_TAB]
    mov rsi, [rcx+TK_TABM]
    mov qword [rcx+TK_TAB], 0
    mov qword [rcx+TK_TABM], 0
    mov dword [rcx+TK_NS], 0
    test rdi, rdi
    jz .n
    test rsi, rsi
    jz .n
    SYS 11
.n: inc r12d
    jmp .l
.m: mov rdi, [rbx+MP_MOOV]
    mov rsi, [rbx+MP_MOOVM]
    test rsi, rsi
    jz .b
    test rdi, rdi
    jz .b
    SYS 11
.b: mov qword [rbx+MP_MOOVM], 0
    mov qword [rbx+MP_MOOV], 0
    mov rdi, [rbx+MP_BUF]
    mov rsi, [rbx+MP_BUFL]
    test rdi, rdi
    jz .r
    SYS 11
    mov qword [rbx+MP_BUF], 0
    mov qword [rbx+MP_BUFL], 0
.r: mov dword [rbx+MP_NTRK], 0
    pop r12
    pop rbx
    ret
