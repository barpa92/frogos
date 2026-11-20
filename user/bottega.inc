; ================================================================ bottega
; bottega: i programmi di Alpine da installare, togliere, aggiornare (stagno
; lanciato col nome "bottega"). Niente demoni ne' database propri:
;   - l'elenco e' quello di apk: gli indici in /var/cache/apk (APKINDEX.*.tar.gz,
;     aperti con "tar -xzOf"), i pacchetti installati in /lib/apk/db/installed
;   - le applicazioni (nomi, riassunti in italiano, categorie, icone) dal
;     catalogo AppStream di Alpine, ridotto da "bottega --catalogo" a un file
;     compatto (/var/cache/bottega/catalogo) che all'avvio si mappa e basta
;   - installa, toglie, aggiorna e scarica gli indici apk stesso (dipendenze,
;     firme): bottega lo lancia e ne mostra le righe mentre lavora; le
;     richieste fatte intanto aspettano in coda
;   - ~26 000 pacchetti: una voce di 64 byte e i soli campi che servono; la
;     ricerca scorre tutto a ogni tasto (pochi ms), prima nei nomi
; Schede: Applicazioni (per categoria), Tutti, Installati, Aggiornamenti.
; Tasti: scrivere cerca, Tab scheda, Ctrl-Su/Giu categoria, Invio dettagli,
; Invio nei dettagli o il pulsante installa/toglie/aggiorna (con conferma),
; Ctrl-U aggiorna tutto, F5 indici e catalogo, Esc indietro.

K_ROWH  equ 44
K_MAXPK equ 65536
K_ESZ   equ 64
K_POOL  equ 32 << 20
K_BUFSZ equ 48 << 20
K_HSZ   equ 131072              ; posti della tabella dei nomi (potenza di 2)
K_BTNW  equ 92
K_SBW   equ 150                 ; colonna delle categorie
K_CATH  equ 26
K_NCAT  equ 10
K_MAXAPP equ 4096
K_ASZ   equ 48                  ; applicazione del catalogo
K_IS    equ 48                  ; lato delle icone del catalogo
K_ICON  equ K_IS * K_IS * 4
K_QMAX  equ 64
; voce: nome, versione, descrizione, url, licenza, dimensioni, versione installata
KE_NAME equ 0                   ; dword posizione, word lunghezza
KE_NLEN equ 4
KE_FLAGS equ 6                  ; word
KE_VER  equ 8
KE_VLEN equ 12
KE_ILEN equ 14                  ; versione installata
KE_DESC equ 16
KE_DLEN equ 20
KE_ULEN equ 22
KE_URL  equ 24
KE_LIC  equ 28
KE_LLEN equ 32
KE_ISZ  equ 36                  ; dimensione installata (byte)
KE_IVER equ 40
KE_DSZ  equ 44                  ; dimensione da scaricare (byte)
KE_DEP  equ 48                  ; dipendenze (D:)
KE_DPLEN equ 52                 ; word
KE_QST  equ 54                  ; byte: 1 = in coda
KE_APP  equ 56                  ; applicazione del catalogo + 1 (0 = nessuna)
KE_IPATH equ 60                 ; installato: il suo PNG migliore (posizione nel pool, 0 = nessuno)
K_MAXLIC equ 512                ; icone locali in memoria
; applicazione del catalogo (file): pacchetto, categorie, nome, icona, riassunto, descrizione
KA_PKG  equ 0
KA_PLEN equ 4
KA_CATS equ 6
KA_NAME equ 8
KA_NLEN equ 12
KA_ICO  equ 14                  ; word: 1 se c'e' l'icona
KA_SUM  equ 16
KA_SLEN equ 20
KA_DESC equ 24
KA_DSLEN equ 28
KA_DID  equ 32                  ; il file .desktop ("firefox.desktop")
KA_DIDLEN equ 36
KA_REPO equ 38                  ; (per la costruzione) repo dell'icona
KF_INST equ 1
KF_CMD  equ 2
KF_UPD  equ 4
KF_AUX  equ 8                   ; -doc, -dev, -dbg...: non e' un'applicazione
KF_REPO equ 16
KT_APPS equ 0
KT_ALL  equ 1
KT_INST equ 2
KT_UPD  equ 3
KA_ADD  equ 1
KA_DEL  equ 2
KA_UPG  equ 3
KA_IDX  equ 4
KA_ALL  equ 5
C_UPD   equ 0x1C71D8

section .rodata
s_bottega: db "bottega", 0
s_btitle:  db "Bottega", 0
bn_shop:   db "Bottega", 0
s_kcarg:   db "--catalogo", 0
s_kcache:  db "/var/cache/apk", 0
s_kcache2: db "/var/cache/apk/", 0
s_kinst:   db "/lib/apk/db/installed", 0
s_kcat:    db "/var/cache/bottega/catalogo", 0
s_kcatnew: db "/var/cache/bottega/catalogo.nuovo", 0
s_kxmlp:   db "/var/cache/bottega/", 0
s_kxmls:   db ".xml.gz", 0
s_kicop:   db "/var/cache/bottega/icone/", 0
s_krepos:  dq s_kmain, s_kcomm, 0
s_kmain:   db "main", 0
s_kcomm:   db "community", 0
s_ktar:    db "/bin/tar", 0
s_ktarn:   db "tar", 0
s_kxz:     db "-xzOf", 0
s_kidx:    db "APKINDEX", 0
s_kgz:     db "/bin/gzip", 0
s_kgzn:    db "gzip", 0
s_kdc:     db "-dc", 0
s_kgir1:   db "/usr/local/bin/girino", 0
s_kgir2:   db "/bin/girino", 0
s_kgirn:   db "girino", 0
s_kimg:    db "--img", 0
s_kpfx:    db "APKINDEX.", 0
s_ksfx:    db ".tar.gz", 0
s_kapk:    db "/sbin/apk", 0
s_kapkn:   db "apk", 0
s_kadd:    db "add", 0
s_kdel:    db "del", 0
s_kupgr:   db "upgrade", 0
s_knop:    db "--no-progress", 0
s_ksh:     db "/bin/sh", 0
s_kshn:    db "sh", 0
s_kshc:    db "-c", 0
; F5: indici di apk, catalogo e icone di AppStream, poi bottega --catalogo
s_kscript: db "set -e; apk update; v=v$(cut -d. -f1,2 /etc/alpine-release); "
           db "mkdir -p /var/cache/bottega; cd /var/cache/bottega; "
           db "for r in main community; do echo Scarico il catalogo delle applicazioni: $r; "
           db "u=https://appstream.alpinelinux.org/data/$v/$r; "
           db "wget -q -O $r.xml.gz $u/Components-x86_64.xml.gz; "
           db "wget -q -O icone-$r.tar.gz $u/icons-64x64.tar.gz; "
           db "rm -rf icone/$r; mkdir -p icone/$r; tar -xzf icone-$r.tar.gz -C icone/$r; "
           db "rm -f icone-$r.tar.gz; done; exec bottega --catalogo", 0
k_tabs:    dq s_kt0, s_kt1, s_kt2, s_kt3
s_kt0:     db "Applicazioni", 0
s_kt1:     db "Tutti", 0
s_kt2:     db "Installati", 0
s_kt3:     db "Aggiornamenti", 0
k_cats:    dq s_kc0, s_kc1, s_kc2, s_kc3, s_kc4, s_kc5, s_kc6, s_kc7, s_kc8, s_kc9, s_kc10
s_kc0:     db "Tutte", 0
s_kc1:     db "Audio e video", 0
s_kc2:     db "Grafica", 0
s_kc3:     db "Internet", 0
s_kc4:     db "Giochi", 0
s_kc5:     db "Ufficio", 0
s_kc6:     db "Sviluppo", 0
s_kc7:     db "Istruzione", 0
s_kc8:     db "Scienza", 0
s_kc9:     db "Sistema", 0
s_kc10:    db "Accessori", 0
; categorie freedesktop -> bit: lunghezza, nome, bit
k_cattab:  db 10, "AudioVideo", 0, 5, "Audio", 0, 5, "Video", 0, 8, "Graphics", 1
           db 7, "Network", 2, 4, "Game", 3, 6, "Office", 4, 11, "Development", 5
           db 9, "Education", 6, 7, "Science", 7, 6, "System", 8, 8, "Settings", 8
           db 7, "Utility", 9, 0
s_kph:     db "Cerca", 0
s_kinsta:  db "Installa", 0
s_krem:    db "Rimuovi", 0
s_kupda:   db "Aggiorna", 0
s_kwork:   db "In corso", 0
s_kqueue:  db "In coda", 0
s_kall:    db "Aggiorna tutto", 0
s_kq_add:  db "Installare ", 0
s_kq_del:  db "Rimuovere ", 0
s_kq_upg:  db "Aggiornare ", 0
s_kq_all:  db "Aggiornare tutti i pacchetti (", 0
s_kpar:    db ")", 0
s_kq_end:  db "?   Invio si', Esc no", 0
s_kdo_add: db "Installo ", 0
s_kdo_del: db "Rimuovo ", 0
s_kdo_upg: db "Aggiorno ", 0
s_kdo_all: db "Aggiorno tutti i pacchetti...", 0
s_kdo_idx: db "Scarico gli indici dei pacchetti e il catalogo...", 0
s_kinq:    db "In coda: ", 0
s_kqn:     db "   (in coda: ", 0
s_kok:     db "Fatto: ", 0
s_kfail:   db "apk ha finito con l'errore ", 0
s_ksig:    db "Interrotto dal segnale ", 0
s_kbusy:   db "Attendere: si stanno scaricando gli indici", 0
s_knoidx:  db "Nessun indice dei pacchetti: F5 lo scarica", 0
s_knocat:  db "F5 scarica gli indici e il catalogo delle applicazioni", 0
s_kpkgs:   db " pacchetti", 0
s_kpkg1:   db " pacchetto", 0
s_kinsto:  db "installato ", 0
s_kdot:    db "   -   ", 0
s_kcomma:  db ", ", 0
s_kd_pkg:  db "Pacchetto: ", 0
s_kd_ins:  db "Installato: ", 0
s_kd_no:   db "non installato", 0
s_kd_dl:   db "Da scaricare: ", 0
s_kd_sz:   db "Su disco: ", 0
s_kd_lic:  db "Licenza: ", 0
s_kd_url:  db "Sito: ", 0
s_kd_dep:  db "Dipende da:", 0
s_kd_nodep: db "nessun altro pacchetto", 0
s_kd_keys: db "Invio installa/rimuove   Su/Giu altro pacchetto   Esc indietro", 0
s_kb_icons: db "Icone: ", 0
s_kb_of:   db " di ", 0
s_kb_apps: db " applicazioni nel catalogo", 10, 0
s_kb_noxml: db "nessun catalogo: prima scaricarlo (F5 in bottega)", 10, 0
s_knl:     db 10, 0
; pacchetti da aggiungere a un'installazione (prefisso del nome, pacchetto):
; Frog non ha X11, e LibreOffice senza libreoffice-gtk sa usare solo X11
k_extras:  db "libreoffice", 0, "libreoffice-gtk", 0, 0
s_khic:    db "usr/share/icons/hicolor/"
s_kpixd:   db "usr/share/pixmaps"
s_kcdir:   db "/var/cache/bottega", 0
s_kldir:   db "/var/cache/bottega/locali", 0
s_klocp:   db "/var/cache/bottega/locali/", 0
; misure delle icone dei temi e quanto ci piacciono (48 e' quella delle celle)
k_hisz:    db 5, "48x48", 10, 5, "64x64", 9, 7, "128x128", 8, 5, "96x96", 7
           db 7, "256x256", 6, 5, "32x32", 5, 7, "512x512", 4, 5, "24x24", 2
           db 5, "22x22", 2, 5, "16x16", 1, 0
; dove cercare l'icona di un .desktop (Icon=nome)
k_hidirs:  dq s_kh48, s_kh64, s_kh128, s_kh96, s_kh256, s_kh32, s_kh512, s_khpx
           dq s_kh24, s_kh22, s_kh16, 0
s_kh48:    db "/usr/share/icons/hicolor/48x48/apps/", 0
s_kh64:    db "/usr/share/icons/hicolor/64x64/apps/", 0
s_kh128:   db "/usr/share/icons/hicolor/128x128/apps/", 0
s_kh96:    db "/usr/share/icons/hicolor/96x96/apps/", 0
s_kh256:   db "/usr/share/icons/hicolor/256x256/apps/", 0
s_kh32:    db "/usr/share/icons/hicolor/32x32/apps/", 0
s_kh512:   db "/usr/share/icons/hicolor/512x512/apps/", 0
s_khpx:    db "/usr/share/pixmaps/", 0
s_kh24:    db "/usr/share/icons/hicolor/24x24/apps/", 0
s_kh22:    db "/usr/share/icons/hicolor/22x22/apps/", 0
s_kh16:    db "/usr/share/icons/hicolor/16x16/apps/", 0
s_kdpng:   db ".png", 0
; suffissi dei pacchetti accessori (nascosti tra le applicazioni)
k_aux:     db 4, "-doc", 4, "-dev", 4, "-dbg", 5, "-lang", 7, "-openrc", 5, "-libs"
           db 7, "-static", 4, "-pyc", 11, "-completion", 6, "-tests", 4, "-lib", 0
k_gaps:    dd 23592, 10484, 4660, 2071, 920, 409, 182, 77, 33, 13, 5, 1, 0

section .bss
kmode:     resb 1
k_tab:     resb 1
k_busy:    resb 1
k_ask:     resb 1
k_act:     resb 1
k_det:     resb 1               ; 1 = pagina del pacchetto
k_curcat:  resb 1               ; 0 = tutte
k_inst:    resb 1               ; k_parse: 1 = file dei pacchetti installati
k_hcmd:    resb 1
alignb 8
k_pk:      resq 1               ; voci
k_pool:    resq 1               ; i testi delle voci
k_pooln:   resq 1
k_hash:    resq 1               ; nome -> voce + 1
k_sorted:  resq 1               ; voci in ordine di nome
k_rk:      resq 1               ; k_refilter: il voto di ognuna
k_res:     resq 1               ; quelle mostrate
k_buf:     resq 1               ; l'uscita dei figli, il file dei pacchetti installati
k_bufn:    resq 1
k_cmap:    resq 1               ; il catalogo mappato
k_cmapn:   resq 1
k_capps:   resq 1               ; le sue applicazioni, i testi, le icone
k_cstr:    resq 1
k_cico:    resq 1
k_lastclk: resq 1
k_maxy:    resq 1               ; k_wrap non scrive sotto
k_girp:    resq 1               ; il girino per le icone
k_ncapps:  resd 1
k_npk:     resd 1
k_pid:     resd 1
k_fd:      resd 1
k_target:  resd 1
k_asktg:   resd 1               ; la voce della domanda in corso
k_status:  resd 1
k_lnn:     resd 1
k_qn:      resd 1
k_quen:    resd 1
k_allx:    resd 2               ; il pulsante "Aggiorna tutto" (x, larghezza)
k_cnt:     resd 4               ; voci per scheda
k_tabx:    resd 5               ; dove cominciano le schede (e dove finisce l'ultima)
alignb 8
k_tmp:     resb K_ESZ
k_cur:     resb 80              ; il componente che si legge (vedi k_xml)
k_line:    resb 256             ; l'ultima riga di apk
k_q:       resb 256             ; la ricerca, in minuscolo
k_argv:    resq 8
k_path:    resb 512
k_rd:      resb 4096
k_quea:    resb K_QMAX          ; coda: azione
alignb 4
k_queu:    resd K_QMAX          ; coda: voce
k_icn:     resq K_MAXAPP        ; il file dell'icona di ogni applicazione (posizione, byte)
; icone locali (dai temi, ridotte e tenute in /var/cache/bottega/locali)
k_lic:     resq 1               ; K_MAXLIC icone K_IS x K_IS
k_lslot:   resq 1               ; bottega: voce -> icona locale + 1 (-1 = nessuna)
k_fdir:    resq 1               ; k_parse: la cartella F: in corso
k_ibdir:   resq 1               ; e il PNG migliore della voce
k_ibname:  resq 1
k_dicon:   resq 1               ; parse_desktop: il valore di Icon=
k_licn:    resd 1
k_fdirl:   resd 1
k_ibdirl:  resd 1
k_ibnl:    resd 1
k_fscore:  resb 1
k_ibest:   resb 1
alignb 8
k_lstat:   resb 144
k_lstat2:  resb 144
k_lkey:    resb 256             ; nome dell'icona (file in locali/)
k_lpng:    resb 512             ; il suo PNG

section .text

; k_mmap: rsi = byte -> rax = memoria anonima (pigra)
k_mmap:
    xor edi, edi
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    mov eax, 9
    syscall
    test rax, rax
    js die
    ret

; k_ent: eax = voce -> rax = suo indirizzo
k_ent:
    imul rax, rax, K_ESZ
    add rax, [k_pk]
    ret

; k_app: rax = voce -> rax = la sua applicazione del catalogo (0 se nessuna)
k_app:
    mov eax, [rax + KE_APP]
    test eax, eax
    jz .r
    dec eax
    imul rax, rax, K_ASZ
    add rax, [k_capps]
.r: ret

; k_put: rsi = byte, ecx = quanti -> eax = posizione nel pool
k_put:
    mov rax, [k_pooln]
    mov rdi, [k_pool]
    add rdi, rax
    add [k_pooln], rcx
    rep movsb
    ret

; k_hashname: rsi = nome, ecx = lunghezza -> eax = posto di partenza
k_hashname:
    mov eax, 2166136261
    xor edx, edx
.l: cmp edx, ecx
    jae .r
    movzx r8d, byte [rsi + rdx]
    xor eax, r8d
    imul eax, eax, 16777619
    inc edx
    jmp .l
.r: and eax, K_HSZ - 1
    ret

; k_find: rsi = nome, ecx = lunghezza -> eax = voce (-1 se manca), rdx = posto libero
k_find:
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13d, ecx
    call k_hashname
    mov ebx, eax
.l: mov rdx, [k_hash]
    lea rdx, [rdx + rbx * 4]
    mov eax, [rdx]
    test eax, eax
    jz .no
    dec eax
    push rax
    call k_ent
    movzx ecx, word [rax + KE_NLEN]
    cmp ecx, r13d
    jne .n
    mov edi, [rax + KE_NAME]
    add rdi, [k_pool]
    mov rsi, r12
    repe cmpsb
    jne .n
    pop rax
    jmp .r
.n: pop rax
    inc ebx
    and ebx, K_HSZ - 1
    jmp .l
.no: mov eax, -1
.r: pop r13
    pop r12
    pop rbx
    ret

; k_commit: la voce in k_tmp entra nell'elenco (o, per i pacchetti installati,
; segna quella che c'e' gia')
k_commit:
    push rbx
    push r12
    movzx ecx, word [k_tmp + KE_NLEN]
    test ecx, ecx
    jz .r
    mov esi, [k_tmp + KE_NAME]
    add rsi, [k_pool]
    call k_find
    cmp eax, -1
    je .new
    cmp byte [k_inst], 0        ; doppione negli indici: vale il primo
    je .r
    call k_ent                  ; installato: la versione che c'e'
    or word [rax + KE_FLAGS], KF_INST
    mov ecx, [k_tmp + KE_VER]
    mov [rax + KE_IVER], ecx
    mov cx, [k_tmp + KE_VLEN]
    mov [rax + KE_ILEN], cx
    mov ecx, [k_tmp + KE_IPATH]
    mov [rax + KE_IPATH], ecx
    jmp .r
.new: mov ebx, [k_npk]
    cmp ebx, K_MAXPK
    jae .r
    lea ecx, [rbx + 1]
    mov [rdx], ecx              ; nella tabella dei nomi
    inc dword [k_npk]
    mov eax, ebx
    call k_ent
    mov rdi, rax
    lea rsi, [k_tmp]
    mov ecx, K_ESZ
    rep movsb
    mov eax, ebx
    call k_ent
    mov r12, rax
    mov cx, KF_REPO
    cmp byte [k_inst], 0
    je .fl
    mov cx, KF_INST             ; installato ma non negli indici
    mov edx, [r12 + KE_VER]
    mov [r12 + KE_IVER], edx
    mov dx, [r12 + KE_VLEN]
    mov [r12 + KE_ILEN], dx
.fl: cmp byte [k_hcmd], 0
    je .f2
    or cx, KF_CMD
.f2: or [r12 + KE_FLAGS], cx
    mov rdi, r12                ; accessorio? (-doc, -dev...)
    call k_isaux
    jnz .r
    or word [r12 + KE_FLAGS], KF_AUX
.r: pop r12
    pop rbx
    ret

; k_isaux: rdi = voce -> zf = 1 se il nome finisce con un suffisso accessorio
k_isaux:
    movzx ecx, word [rdi + KE_NLEN]
    mov r8d, [rdi + KE_NAME]
    add r8, [k_pool]
    add r8, rcx                 ; fine del nome
    lea rsi, [k_aux]
.s: movzx edx, byte [rsi]
    test edx, edx
    jz .no
    inc rsi
    cmp edx, ecx
    ja .nx
    mov r9, r8
    sub r9, rdx
    xor eax, eax
.c: cmp eax, edx
    jae .yes
    mov r10b, [rsi + rax]
    cmp r10b, [r9 + rax]
    jne .nx
    inc eax
    jmp .c
.nx: add rsi, rdx
    jmp .s
.yes: xor eax, eax              ; zf = 1
    ret
.no: or eax, 1                  ; zf = 0
    ret

; k_parse: [k_buf, k_bufn] = righe "X:valore", voci separate da una riga vuota
k_parse:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, [k_buf]
    mov r12, rbx
    add r12, [k_bufn]
    lea rdi, [k_tmp]
    xor eax, eax
    mov ecx, K_ESZ / 8
    rep stosq
    mov byte [k_hcmd], 0
.line: cmp rbx, r12
    jae .end
    mov r13, rbx                ; inizio della riga
.eol: cmp rbx, r12
    jae .got
    cmp byte [rbx], 10
    je .got
    inc rbx
    jmp .eol
.got: mov r14, rbx              ; fine della riga
    inc rbx
    mov rcx, r14
    sub rcx, r13
    jnz .field
    call k_ipfin
    call k_commit               ; riga vuota: fine della voce
    lea rdi, [k_tmp]
    xor eax, eax
    mov ecx, K_ESZ / 8
    rep stosq
    mov byte [k_hcmd], 0
    mov byte [k_ibest], 0
    jmp .line
.field: cmp rcx, 2
    jb .line
    cmp byte [r13 + 1], ':'
    jne .line
    sub rcx, 2                  ; il valore
    cmp rcx, 0xFFFF
    jbe .vl
    mov ecx, 0xFFFF
.vl: lea rsi, [r13 + 2]
    movzx eax, byte [r13]
    cmp al, 'P'
    je .name
    cmp al, 'V'
    je .ver
    cmp byte [k_inst], 0        ; dei pacchetti installati: nome, versione e icona
    jne .instf
    cmp al, 'T'
    je .desc
    cmp al, 'U'
    je .url
    cmp al, 'L'
    je .lic
    cmp al, 'I'
    je .isz
    cmp al, 'S'
    je .dsz
    cmp al, 'D'
    je .dep
    cmp al, 'p'
    je .prov
    jmp .line
.name: mov [k_tmp + KE_NLEN], cx
    call k_put
    mov [k_tmp + KE_NAME], eax
    jmp .line
.ver: mov [k_tmp + KE_VLEN], cx
    call k_put
    mov [k_tmp + KE_VER], eax
    jmp .line
.desc: mov [k_tmp + KE_DLEN], cx
    call k_put
    mov [k_tmp + KE_DESC], eax
    jmp .line
.url: mov [k_tmp + KE_ULEN], cx
    call k_put
    mov [k_tmp + KE_URL], eax
    jmp .line
.lic: mov [k_tmp + KE_LLEN], cx
    call k_put
    mov [k_tmp + KE_LIC], eax
    jmp .line
.dep: mov [k_tmp + KE_DPLEN], cx
    call k_put
    mov [k_tmp + KE_DEP], eax
    jmp .line
.isz: call k_atoi
    mov [k_tmp + KE_ISZ], eax
    jmp .line
.dsz: call k_atoi
    mov [k_tmp + KE_DSZ], eax
    jmp .line
.prov: mov rdx, rsi             ; "cmd:" fra le cose fornite: ha dei comandi
    add rdx, rcx
.pv: lea rax, [rsi + 4]
    cmp rax, rdx
    ja .line
    cmp dword [rsi], 'cmd:'
    je .pc
    inc rsi
    jmp .pv
.pc: mov byte [k_hcmd], 1
    jmp .line
.instf: cmp al, 'F'            ; una cartella dei suoi file
    je .fdir
    cmp al, 'R'                 ; un file della cartella
    jne .line
    cmp byte [k_fscore], 0
    je .line
    cmp ecx, 5                  ; un .png
    jb .line
    cmp dword [rsi + rcx - 4], '.png'
    jne .line
    movzx eax, byte [k_fscore]
    lea edx, [rcx - 4]          ; col nome del pacchetto: meglio
    cmp dx, [k_tmp + KE_NLEN]
    jne .rs
    push rsi
    push rcx
    mov edi, [k_tmp + KE_NAME]
    add rdi, [k_pool]
    mov ecx, edx
    repe cmpsb
    pop rcx
    pop rsi
    jne .rs
    add eax, 16
.rs: cmp al, [k_ibest]
    jbe .line
    mov [k_ibest], al
    mov [k_ibname], rsi
    mov [k_ibnl], ecx
    mov rax, [k_fdir]
    mov [k_ibdir], rax
    mov eax, [k_fdirl]
    mov [k_ibdirl], eax
    jmp .line
.fdir: mov [k_fdir], rsi
    mov [k_fdirl], ecx
    call k_dirscore
    mov [k_fscore], al
    jmp .line
.end: call k_ipfin
    call k_commit
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; k_dirscore: rsi = cartella (senza "/" davanti), ecx = byte -> al = quanto ci
; piacciono le sue icone (0 = non e' una cartella di icone)
k_dirscore:
    push rsi
    push rcx
    lea rdi, [s_khic]           ; usr/share/icons/hicolor/NxN/apps
    mov edx, 24
    cmp ecx, edx
    jbe .pix
    push rsi
    push rcx
    mov ecx, edx
    repe cmpsb
    pop rcx
    pop rsi
    jne .pix
    add rsi, 24
    sub ecx, 24
    cmp ecx, 6
    jb .no
    lea rdx, [rsi + rcx - 5]    ; deve finire con "/apps"
    cmp dword [rdx + 1], 'apps'
    jne .no
    cmp byte [rdx], '/'
    jne .no
    sub ecx, 5                  ; la misura
    lea rdi, [k_hisz]
.t: movzx edx, byte [rdi]
    test edx, edx
    jz .no
    cmp edx, ecx
    jne .tn
    push rsi
    push rdi
    push rcx
    inc rdi
    repe cmpsb
    pop rcx
    pop rdi
    pop rsi
    jne .tn
    mov al, [rdi + rdx + 1]
    jmp .r
.tn: lea rdi, [rdi + rdx + 2]
    jmp .t
.pix: cmp ecx, 17               ; usr/share/pixmaps
    jne .no
    lea rdi, [s_kpixd]
    repe cmpsb
    jne .no
    mov al, 3
    jmp .r
.no: xor eax, eax
.r: pop rcx
    pop rsi
    ret

; k_ipfin: fine di una voce dei pacchetti installati: il PNG migliore nel pool
k_ipfin:
    cmp byte [k_ibest], 0
    je .r
    mov rdi, [k_pool]
    add rdi, [k_pooln]
    mov rdx, rdi
    mov byte [rdi], '/'
    inc rdi
    mov rsi, [k_ibdir]
    mov ecx, [k_ibdirl]
    rep movsb
    mov byte [rdi], '/'
    inc rdi
    mov rsi, [k_ibname]
    mov ecx, [k_ibnl]
    rep movsb
    mov byte [rdi], 0
    inc rdi
    mov rax, rdx
    sub rax, [k_pool]
    mov [k_tmp + KE_IPATH], eax
    sub rdi, rdx
    add [k_pooln], rdi
    mov byte [k_ibest], 0
.r: ret

; k_atoi: rsi = cifre, ecx = quante -> eax (saturato a 4 GiB)
k_atoi:
    xor eax, eax
    xor edx, edx
.l: cmp edx, ecx
    jae .r
    movzx r8d, byte [rsi + rdx]
    sub r8d, '0'
    cmp r8d, 9
    ja .r
    imul rax, rax, 10
    add rax, r8
    inc edx
    jmp .l
.r: mov r8, 0xFFFFFFFF
    cmp rax, r8
    jbe .ok
    mov rax, r8
.ok: ret

; k_readall: edi = file -> in k_buf, k_bufn (fino alla fine)
k_readall:
    push rbx
    mov ebx, edi
    mov qword [k_bufn], 0
.l: mov rsi, [k_buf]
    add rsi, [k_bufn]
    mov rdx, K_BUFSZ
    sub rdx, [k_bufn]
    jz .r
    cmp rdx, 1 << 20
    jbe .rd
    mov edx, 1 << 20
.rd: mov edi, ebx
    xor eax, eax
    syscall
    cmp rax, -4                 ; EINTR
    je .l
    test rax, rax
    jle .r
    add [k_bufn], rax
    jmp .l
.r: pop rbx
    ret

; k_pipe: rdi = programma, k_argv pronto -> la sua uscita in k_buf; eax = stato
k_pipe:
    push rbx
    push r12
    sub rsp, 24
    mov rbx, rdi
    mov qword [k_bufn], 0
    mov rdi, rsp
    mov esi, 0x80000            ; O_CLOEXEC
    mov eax, 293                ; pipe2
    syscall
    test eax, eax
    js .r
    mov eax, 57                 ; fork
    syscall
    test eax, eax
    js .cl
    jnz .par
    mov edi, [rsp + 4]          ; figlio: l'uscita va nel tubo
    mov esi, 1
    mov eax, 33                 ; dup2
    syscall
    mov rdi, rbx
    lea rsi, [k_argv]
    mov rdx, [envp]
    mov eax, 59
    syscall
    mov edi, 127
    mov eax, 231
    syscall
.par: mov r12d, eax
    mov edi, [rsp + 4]
    mov eax, 3
    syscall
    mov edi, [rsp]
    call k_readall
    mov edi, [rsp]
    mov eax, 3
    syscall
    mov edi, r12d               ; il figlio non resta zombie
    lea rsi, [rsp + 8]
    xor edx, edx
    xor r10d, r10d
    mov eax, 61
    syscall
    mov eax, [rsp + 8]
    jmp .r
.cl: mov edi, [rsp]
    mov eax, 3
    syscall
    mov edi, [rsp + 4]
    mov eax, 3
    syscall
.r: add rsp, 24
    pop r12
    pop rbx
    ret

; k_tar: k_path = un APKINDEX.*.tar.gz -> il suo APKINDEX in k_buf (tar -xzOf)
k_tar:
    lea rax, [s_ktarn]
    mov [k_argv], rax
    lea rax, [s_kxz]
    mov [k_argv + 8], rax
    lea rax, [k_path]
    mov [k_argv + 16], rax
    lea rax, [s_kidx]
    mov [k_argv + 24], rax
    mov qword [k_argv + 32], 0
    lea rdi, [s_ktar]
    jmp k_pipe

; k_endswith: rsi = nome (con zero), rdi = suffisso -> zf = 1 se finisce cosi'
k_endswith:
    push rsi
    push rdi
    mov rdi, rsi
    call strlen
    mov ecx, eax
    mov rdi, [rsp]
    push rcx
    call strlen
    pop rcx
    mov edx, eax
    pop rdi
    pop rsi
    cmp edx, ecx
    ja .no
    add rsi, rcx
    sub rsi, rdx
    mov ecx, edx
    repe cmpsb
    ret
.no: or eax, 1
    ret

; k_cpy: rdi = destinazione, rsi = stringa con zero -> rdi sullo zero copiato
k_cpy:
    lodsb
    stosb
    test al, al
    jnz k_cpy
    dec rdi
    ret

; k_load: tutto da capo: gli indici, i pacchetti installati, il catalogo, l'ordine
k_load:
    push rbx
    push r12
    push r13
    mov dword [k_npk], 0
    mov qword [k_pooln], 0
    call k_licreset
    mov rdi, [k_hash]
    xor eax, eax
    mov ecx, K_HSZ
    rep stosd
    mov byte [k_inst], 0
    lea rdi, [s_kcache]         ; gli indici: /var/cache/apk/APKINDEX.*.tar.gz
    mov esi, 0x10000            ; O_DIRECTORY
    mov eax, 2
    syscall
    test eax, eax
    js .inst
    mov ebx, eax
.dents: mov edi, ebx
    lea rsi, [dbuf]
    mov edx, 32768
    mov eax, 217                ; getdents64
    syscall
    test eax, eax
    jle .dclose
    mov r12d, eax
    xor r13d, r13d
.dent: cmp r13d, r12d
    jae .dents
    lea rax, [dbuf]
    lea rsi, [rax + r13 + 19]   ; d_name
    movzx ecx, word [rax + r13 + 16]
    add r13d, ecx
    lea rdi, [s_kpfx]
    mov ecx, 9
    push rsi
    repe cmpsb
    pop rsi
    jne .dent
    lea rdi, [s_ksfx]
    push rsi
    call k_endswith
    pop rsi
    jne .dent
    push rsi                    ; il percorso intero
    lea rdi, [k_path]
    lea rsi, [s_kcache2]
    call k_cpy
    pop rsi
    call k_cpy
    call k_tar
    call k_parse
    jmp .dent
.dclose: mov edi, ebx
    mov eax, 3
    syscall
.inst: mov byte [k_inst], 1     ; i pacchetti installati
    lea rdi, [s_kinst]
    xor esi, esi
    mov eax, 2
    syscall
    test eax, eax
    js .marks
    mov ebx, eax
    mov edi, eax
    call k_readall
    mov edi, ebx
    mov eax, 3
    syscall
    call k_parse
.marks: call k_catload
    call k_marks
    call k_sort
    pop r13
    pop r12
    pop rbx
    ret

; k_catload: il catalogo delle applicazioni (se c'e'), e ogni sua applicazione
; legata al suo pacchetto
k_catload:
    push r12
    call k_catmap
    xor r12d, r12d
.a: cmp r12d, [k_ncapps]
    jae .r
    imul rax, r12, K_ASZ
    add rax, [k_capps]
    mov esi, [rax + KA_PKG]
    add rsi, [k_cstr]
    movzx ecx, word [rax + KA_PLEN]
    call k_find
    cmp eax, -1
    je .an
    call k_ent
    cmp dword [rax + KE_APP], 0 ; piu' applicazioni nello stesso pacchetto: la prima
    jne .an
    lea ecx, [r12 + 1]
    mov [rax + KE_APP], ecx
.an: inc r12d
    jmp .a
.r: pop r12
    ret

; k_catmap: /var/cache/bottega/catalogo mappato (k_capps, k_cstr, k_cico,
; k_ncapps; 0 applicazioni se manca o non torna). Lo usano anche la griglia di
; Super e la ricerca, per le icone.
k_catmap:
    push rbx
    push r12
    mov dword [k_ncapps], 0
    mov rdi, [k_cmap]           ; quello di prima
    test rdi, rdi
    jz .o
    mov rsi, [k_cmapn]
    mov eax, 11
    syscall
    mov qword [k_cmap], 0
.o: lea rdi, [s_kcat]
    xor esi, esi
    mov eax, 2
    syscall
    test eax, eax
    js .r
    mov ebx, eax
    sub rsp, 144
    mov edi, ebx
    mov rsi, rsp
    mov eax, 5                  ; fstat
    syscall
    mov r12, [rsp + 48]         ; st_size
    add rsp, 144
    cmp r12, 16
    jb .cl
    xor edi, edi
    mov rsi, r12
    mov edx, 1                  ; PROT_READ
    mov r10d, 2                 ; MAP_PRIVATE
    mov r8d, ebx
    xor r9d, r9d
    mov eax, 9
    syscall
    test rax, rax
    js .cl
    mov [k_cmap], rax
    mov [k_cmapn], r12
    cmp dword [rax], 'BOT2'
    jne .cl
    mov ecx, [rax + 4]          ; applicazioni
    mov edx, [rax + 8]          ; byte dei testi
    cmp ecx, K_MAXAPP
    ja .cl
    imul r8, rcx, K_ASZ + K_ICON ; la misura torna?
    add r8, rdx
    add r8, 16
    cmp r8, r12
    jne .cl
    lea rsi, [rax + 16]
    mov [k_capps], rsi
    imul r8, rcx, K_ASZ
    add rsi, r8
    mov [k_cstr], rsi
    add rsi, rdx
    mov [k_cico], rsi
    mov [k_ncapps], ecx
.cl: mov edi, ebx
    mov eax, 3
    syscall
.r: pop r12
    pop rbx
    ret

; k_reinst: dopo apk add/del: di nuovo solo i pacchetti installati
k_reinst:
    push rbx
    xor ebx, ebx
.c: cmp ebx, [k_npk]            ; via i segni di prima
    jae .rd
    mov eax, ebx
    call k_ent
    and word [rax + KE_FLAGS], ~(KF_INST | KF_UPD)
    mov word [rax + KE_ILEN], 0
    mov dword [rax + KE_IPATH], 0
    inc ebx
    jmp .c
.rd: call k_licreset
    mov ebx, [k_npk]
    mov byte [k_inst], 1
    lea rdi, [s_kinst]
    xor esi, esi
    mov eax, 2
    syscall
    test eax, eax
    js .m
    push rax
    mov edi, eax
    call k_readall
    pop rdi
    mov eax, 3
    syscall
    call k_parse
.m: call k_marks
    cmp ebx, [k_npk]            ; voci nuove (installate da fuori): l'ordine cambia
    je .r
    call k_sort
.r: pop rbx
    ret

; k_marks: chi ha un aggiornamento (versione installata diversa da quella degli
; indici) e quante voci per scheda
k_marks:
    push rbx
    lea rdi, [k_cnt]
    xor eax, eax
    mov ecx, 4
    rep stosd
    xor ebx, ebx
.l: cmp ebx, [k_npk]
    jae .r
    mov eax, ebx
    call k_ent
    and word [rax + KE_FLAGS], ~KF_UPD
    movzx edx, word [rax + KE_FLAGS]
    inc dword [k_cnt + KT_ALL * 4]
    test edx, KF_INST
    jz .n
    inc dword [k_cnt + KT_INST * 4]
    test edx, KF_REPO
    jz .n
    movzx ecx, word [rax + KE_ILEN]
    cmp cx, [rax + KE_VLEN]
    jne .upd
    mov esi, [rax + KE_IVER]
    mov edi, [rax + KE_VER]
    mov r8, [k_pool]
    add rsi, r8
    add rdi, r8
    repe cmpsb
    je .n
.upd: or word [rax + KE_FLAGS], KF_UPD
    inc dword [k_cnt + KT_UPD * 4]
.n: inc ebx
    jmp .l
.r: pop rbx
    ret

; k_less: eax, edx = voci -> cf = 1 se il nome della prima viene prima
k_less:
    push rsi
    push rdi
    call k_ent
    mov rsi, rax
    mov eax, edx
    call k_ent
    mov rdi, rax
    movzx ecx, word [rsi + KE_NLEN]
    movzx edx, word [rdi + KE_NLEN]
    mov r8d, ecx
    cmp ecx, edx
    jbe .m
    mov ecx, edx
.m: mov esi, [rsi + KE_NAME]
    mov edi, [rdi + KE_NAME]
    mov r9, [k_pool]
    add rsi, r9
    add rdi, r9
    repe cmpsb
    jne .d                      ; cf dal primo byte diverso
    cmp r8d, edx                ; uguali fin qui: il piu' corto prima
.d: pop rdi
    pop rsi
    ret

; k_sort: k_sorted = tutte le voci per nome (Shell sort, salti di Ciura)
k_sort:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rdi, [k_sorted]
    xor eax, eax
.f: cmp eax, [k_npk]
    jae .g
    mov [rdi + rax * 4], eax
    inc eax
    jmp .f
.g: lea rbp, [k_gaps]
.gap: mov r12d, [rbp]
    test r12d, r12d
    jz .r
    add rbp, 4
    cmp r12d, [k_npk]
    jae .gap
    mov r13d, r12d              ; i = gap
.i: cmp r13d, [k_npk]
    jae .gap
    mov r15, [k_sorted]
    mov r14d, [r15 + r13 * 4]   ; quella da inserire
    mov ebx, r13d               ; j
.j: cmp ebx, r12d
    jb .put
    mov ecx, ebx
    sub ecx, r12d
    mov eax, r14d
    mov edx, [r15 + rcx * 4]
    push rcx
    call k_less                 ; la nostra prima di quella a j - gap?
    pop rcx
    jnc .put
    mov eax, [r15 + rcx * 4]
    mov [r15 + rbx * 4], eax
    mov ebx, ecx
    jmp .j
.put: mov [r15 + rbx * 4], r14d
    inc r13d
    jmp .i
.r: pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; k_has: rsi = testo, ecx = byte -> zf = 0 se contiene la ricerca (maiuscole = minuscole)
k_has:
    mov edx, [k_qn]
    test edx, edx
    jz .yes
    sub ecx, edx
    jl .no
    xor r8d, r8d
.p: cmp r8d, ecx
    jg .no
    xor r9d, r9d
.c: cmp r9d, edx
    jae .yes
    lea r10, [r8 + r9]
    movzx eax, byte [rsi + r10]
    lea r11d, [rax - 'A']
    cmp r11d, 26
    jae .lc
    or eax, 32
.lc: lea r10, [k_q]
    cmp al, [r10 + r9]
    jne .nx
    inc r9d
    jmp .c
.nx: inc r8d
    jmp .p
.yes: or eax, 1
    ret
.no: xor eax, eax
    ret

; k_hasdesc: rax = voce -> zf = 0 se la ricerca e' nella descrizione o nel riassunto
k_hasdesc:
    push rax
    mov esi, [rax + KE_DESC]
    add rsi, [k_pool]
    movzx ecx, word [rax + KE_DLEN]
    call k_has
    pop rax
    jnz .r
    call k_app
    test rax, rax
    jz .r
    mov esi, [rax + KA_SUM]
    add rsi, [k_cstr]
    movzx ecx, word [rax + KA_SLEN]
    jmp k_has
.r: ret

; k_intab: rax = voce -> zf = 0 se appartiene alla scheda (e alla categoria)
k_intab:
    movzx edx, word [rax + KE_FLAGS]
    movzx ecx, byte [k_tab]
    cmp ecx, KT_ALL
    je .yes
    cmp ecx, KT_INST
    je .inst
    cmp ecx, KT_UPD
    je .upd
    cmp dword [k_ncapps], 0     ; applicazioni: quelle del catalogo, se c'e'
    je .heur
    call k_app
    test rax, rax
    jz .r                       ; zf = 1
    movzx ecx, byte [k_curcat]
    test ecx, ecx
    jz .yes
    dec ecx
    movzx edx, word [rax + KA_CATS]
    bt edx, ecx
    jnc .no
    jmp .yes
.heur: test edx, KF_AUX         ; senza catalogo: chi fornisce comandi
    jnz .no
    test edx, KF_CMD
    ret
.inst: test edx, KF_INST
    ret
.upd: test edx, KF_UPD
    ret
.yes: or edx, 1
.r: ret
.no: xor edx, edx
    ret

; k_refilter: le voci della scheda che corrispondono alla ricerca: prima quelle
; col testo nel nome, poi quelle col testo solo nella descrizione
k_refilter:
    push rbx
    push r12
    push r13
    push r14
    mov eax, [inpn]             ; la ricerca in minuscolo
    mov [k_qn], eax
    xor ecx, ecx
.q: cmp ecx, eax
    jae .q2
    lea rdx, [inp]
    movzx r8d, byte [rdx + rcx]
    lea r9d, [r8 - 'A']
    cmp r9d, 26
    jae .q1
    or r8d, 32
.q1: lea rdx, [k_q]
    mov [rdx + rcx], r8b
    inc ecx
    jmp .q
.q2: xor ebx, ebx              ; un voto per ogni voce, nell'ordine dei nomi:
.l: cmp ebx, [k_npk]            ; 0 nome uguale, 1 comincia cosi', 2 lo contiene,
    jae .p0                     ; 3 nella descrizione, 255 fuori
    mov rax, [k_sorted]
    mov eax, [rax + rbx * 4]
    call k_ent
    push rax
    call k_intab
    pop rax
    mov ecx, 255
    jz .v
    call k_rank
    mov ecx, eax
    cmp ecx, 4
    jb .v
    mov ecx, 255
.v: mov rax, [k_rk]
    mov [rax + rbx], cl
    inc ebx
    jmp .l
.p0: xor r13d, r13d             ; risultati: prima i voti migliori
    xor r14d, r14d
.pass: xor ebx, ebx
    mov rdx, [k_rk]
.pl: cmp ebx, [k_npk]
    jae .pe
    cmp [rdx + rbx], r14b
    jne .n
    mov rax, [k_sorted]
    mov eax, [rax + rbx * 4]
    mov rcx, [k_res]
    mov [rcx + r13 * 4], eax
    inc r13d
.n: inc ebx
    jmp .pl
.pe: inc r14d
    cmp r14d, 4
    jb .pass
    mov [nitems], r13d
    mov dword [sel], 0
    mov dword [top], 0
    or dword [dirt], D_ALL
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; k_match: rsi = testo, ecx = byte -> eax = 0 uguale alla ricerca, 1 comincia
; cosi', 2 la contiene, 4 no (maiuscole = minuscole)
k_match:
    push rbx
    mov ebx, ecx
    mov edx, [k_qn]
    mov eax, 4
    sub ecx, edx
    jl .r
    xor r8d, r8d
.p: cmp r8d, ecx
    jg .no
    xor r9d, r9d
.c: cmp r9d, edx
    jae .yes
    lea r10, [r8 + r9]
    movzx eax, byte [rsi + r10]
    lea r11d, [rax - 'A']
    cmp r11d, 26
    jae .lc
    or eax, 32
.lc: lea r10, [k_q]
    cmp al, [r10 + r9]
    jne .nx
    inc r9d
    jmp .c
.nx: inc r8d
    jmp .p
.yes: mov eax, 2
    test r8d, r8d
    jnz .r
    mov eax, 1
    cmp ebx, edx
    jne .r
    xor eax, eax
    jmp .r
.no: mov eax, 4
.r: pop rbx
    ret

; k_rank: rax = voce -> eax = quanto corrisponde alla ricerca (vedi k_refilter)
k_rank:
    cmp dword [k_qn], 0
    je .zero
    push rbx
    push r12
    mov rbx, rax
    mov esi, [rbx + KE_NAME]    ; il nome del pacchetto
    add rsi, [k_pool]
    movzx ecx, word [rbx + KE_NLEN]
    call k_match
    mov r12d, eax
    mov rax, rbx                ; quello dell'applicazione
    call k_app
    test rax, rax
    jz .d
    mov esi, [rax + KA_NAME]
    add rsi, [k_cstr]
    movzx ecx, word [rax + KA_NLEN]
    call k_match
    cmp eax, r12d
    jae .d
    mov r12d, eax
.d: cmp r12d, 4                 ; nel nome no: la descrizione
    jb .r
    mov rax, rbx
    call k_hasdesc
    jz .r
    mov r12d, 3
.r: mov eax, r12d
    pop r12
    pop rbx
    ret
.zero: xor eax, eax
    ret

; k_selent: -> rax = voce selezionata (0 se non ce n'e'), edx = suo numero
k_selent:
    xor eax, eax
    mov ecx, [sel]
    cmp ecx, [nitems]
    jae .r
    mov rax, [k_res]
    mov edx, [rax + rcx * 4]
    mov eax, edx
    call k_ent
.r: ret

; k_layout: la colonna delle categorie solo tra le applicazioni del catalogo
k_layout:
    xor eax, eax
    cmp byte [k_tab], KT_APPS
    jne .s
    cmp byte [k_det], 0
    jne .s
    cmp dword [k_ncapps], 0
    je .s
    mov eax, K_SBW
.s: mov [sbw], eax
    mov dword [per], 1
    mov dword [rowh], K_ROWH
    ret

; k_init: la prima vista: titolo, elenco, la scheda delle applicazioni
k_init:
    call k_mem
    mov edi, TOP
    mov esi, 2
    call w_req
    lea rsi, [s_btitle]
    call w_str
    call w_end
    mov dword [k_fd], -1
    call k_load
    call k_layout
    cmp dword [k_npk], 0
    jne .c
    lea rsi, [s_knoidx]
    jmp .m
.c: cmp dword [k_ncapps], 0
    jne .ok
    lea rsi, [s_knocat]
.m: push rsi
    call sb_reset
    pop rsi
    call sb_str
    mov dword [msgcol], C_TEXT
    call set_msg
.ok: jmp k_refilter

; k_mem: le zone di memoria (pigre: le pagine arrivano solo se servono)
k_mem:
    mov rsi, K_MAXPK * K_ESZ
    call k_mmap
    mov [k_pk], rax
    mov rsi, K_POOL
    call k_mmap
    mov [k_pool], rax
    mov rsi, K_HSZ * 4
    call k_mmap
    mov [k_hash], rax
    mov rsi, K_MAXPK * 8
    call k_mmap
    mov [k_sorted], rax
    add rax, K_MAXPK * 4
    mov [k_res], rax
    mov rsi, K_MAXPK
    call k_mmap
    mov [k_rk], rax
    mov rsi, K_BUFSZ
    call k_mmap
    mov [k_buf], rax
    ret

; ---------------------------------------------------------------- disegno
; k_blitn: edi = x, esi = y, rdx = icona K_IS x K_IS ARGB, ecx = lato N ->
; disegnata N x N (ogni punto e' la media della sua zona, i colori pesati
; dall'alfa) e fusa con cio' che c'e' sotto
k_blitn:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 40                 ; zona in y, somme: alfa, rosso, verde, blu, punti
    mov r12d, edi
    mov r13d, esi
    mov rbx, rdx
    mov ebp, ecx
    xor r14d, r14d              ; riga di destinazione
.y: cmp r14d, ebp
    jae .r
    lea eax, [r13 + r14]
    mov ecx, [winh]
    sub ecx, FTR
    cmp eax, ecx
    jae .r
    mov eax, r14d
    call .lo
    mov [rsp], eax
    lea eax, [r14 + 1]
    call .hi
    mov [rsp + 4], eax
    xor r15d, r15d
.x: cmp r15d, ebp
    jae .ny
    lea eax, [r12 + r15]
    cmp eax, [winw]
    jae .nx
    mov eax, r15d
    call .lo
    mov r8d, eax                ; x0
    lea eax, [r15 + 1]
    call .hi
    mov r9d, eax                ; x1
    xor eax, eax
    mov [rsp + 8], rax
    mov [rsp + 16], rax
    mov [rsp + 24], eax
    mov r10d, [rsp]
.sy: cmp r10d, [rsp + 4]
    jae .avg
    mov r11d, r8d
.sx: cmp r11d, r9d
    jae .nsy
    imul eax, r10d, K_IS
    add eax, r11d
    mov eax, [rbx + rax * 4]
    mov ecx, eax
    shr ecx, 24
    add [rsp + 8], ecx
    mov edx, eax
    shr edx, 16
    and edx, 255
    imul edx, ecx
    add [rsp + 12], edx
    mov edx, eax
    shr edx, 8
    and edx, 255
    imul edx, ecx
    add [rsp + 16], edx
    mov edx, eax
    and edx, 255
    imul edx, ecx
    add [rsp + 20], edx
    inc dword [rsp + 24]
    inc r11d
    jmp .sx
.nsy: inc r10d
    jmp .sy
.avg: mov ecx, [rsp + 8]
    test ecx, ecx
    jz .nx                      ; tutto trasparente
    mov eax, ecx
    xor edx, edx
    div dword [rsp + 24]
    mov r10d, eax               ; alfa media
    mov eax, [rsp + 12]
    xor edx, edx
    div ecx
    shl eax, 16
    mov r9d, eax
    mov eax, [rsp + 16]
    xor edx, edx
    div ecx
    shl eax, 8
    or r9d, eax
    mov eax, [rsp + 20]
    xor edx, edx
    div ecx
    or r9d, eax                 ; colore
    lea eax, [r13 + r14]        ; il punto della finestra
    imul eax, [winw]
    lea ecx, [r12 + r15]
    add eax, ecx
    mov r11, [pix]
    lea r11, [r11 + rax * 4]
    cmp r10d, 255
    jb .mix
    mov [r11], r9d
    jmp .nx
.mix: mov r8d, [r11]            ; ogni canale: (s * a + d * (255 - a)) / 255
    mov edi, 255
    sub edi, r10d
    xor esi, esi
    xor ecx, ecx
.ch: mov eax, r9d
    shr eax, cl
    and eax, 255
    imul eax, r10d
    mov edx, r8d
    shr edx, cl
    and edx, 255
    imul edx, edi
    add eax, edx
    imul eax, eax, 257
    add eax, 257
    shr eax, 16
    shl eax, cl
    or esi, eax
    add ecx, 8
    cmp ecx, 24
    jb .ch
    mov [r11], esi
.nx: inc r15d
    jmp .x
.ny: inc r14d
    jmp .y
.r: add rsp, 40
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.lo: imul eax, eax, K_IS        ; eax * K_IS / N, per difetto
    xor edx, edx
    div ebp
    ret
.hi: imul eax, eax, K_IS        ; per eccesso
    add eax, ebp
    dec eax
    xor edx, edx
    div ebp
    ret

; k_catico: eax = applicazione del catalogo + 1 -> rdx = la sua icona (0 se non ce l'ha)
k_catico:
    xor edx, edx
    test eax, eax
    jz .r
    dec eax
    cmp eax, [k_ncapps]
    jae .r
    imul rcx, rax, K_ASZ
    add rcx, [k_capps]
    cmp word [rcx + KA_ICO], 0
    je .r
    imul rdx, rax, K_ICON
    add rdx, [k_cico]
.r: ret

; k_icon: edi = x, esi = y, rbp = voce, ecx = 1 o 2 (doppia): l'icona del
; catalogo, o una tessera col colore dal nome e l'iniziale
k_icon:
    push rbx
    push r12
    push r13
    push r14
    mov r12d, edi
    mov r13d, esi
    mov r14d, ecx
    mov eax, [rbp + KE_APP]
    call k_catico
    test rdx, rdx
    jnz .blit
    call k_pkico                ; installato: l'icona dei suoi file
    test rdx, rdx
    jz .tile
.blit: mov edi, r12d
    mov esi, r13d
    mov ecx, r14d
    shl ecx, 5                  ; 32 o 64
    call k_blitn
    jmp .r
.tile: mov esi, [rbp + KE_NAME]
    add rsi, [k_pool]
    movzx ecx, word [rbp + KE_NLEN]
    xor eax, eax
    xor edx, edx
.h: cmp edx, ecx
    jae .h1
    movzx r8d, byte [rsi + rdx]
    imul eax, eax, 31
    add eax, r8d
    inc edx
    jmp .h
.h1: and eax, 7
    lea rdx, [tilecol]
    mov r8d, [rdx + rax * 4]
    mov edx, 32
    imul edx, r14d
    mov edi, r12d
    mov esi, r13d
    mov ecx, edx
    call fill
    mov esi, [rbp + KE_NAME]
    add rsi, [k_pool]
    movzx edx, byte [rsi]
    lea eax, [rdx - 'a']
    cmp eax, 26
    jae .up
    sub edx, 32
.up: mov edi, r12d
    add edi, 8
    mov esi, r13d
    cmp r14d, 1
    je .one
    add edi, 16                 ; doppia: lettera al centro
    add esi, 16
.one: mov ecx, 0xFFFFFF
    call glyph2x
.r: pop r14
    pop r13
    pop r12
    pop rbx
    ret

; k_header: le schede, "Aggiorna tutto" e il campo di ricerca
k_header:
    push rbx
    push r12
    push r13
    mov eax, [winw]
    FILL 0, 0, eax, HB, C_HDR
    mov r12d, 8                 ; x della scheda
    xor ebx, ebx
.t: cmp ebx, 4
    jae .all
    mov [k_tabx + rbx * 4], r12d
    lea rax, [k_tabs]
    mov rdx, [rax + rbx * 8]
    push rdx
    mov rdi, rdx
    call strlen
    mov ecx, eax
    mov rdx, [rsp]
    call tw
    lea r13d, [rax + 20]        ; larghezza della scheda
    cmp ebx, KT_UPD             ; Aggiornamenti: quanti, se ce ne sono
    jne .w
    cmp dword [k_cnt + KT_UPD * 4], 0
    je .w
    add r13d, 26
.w: cmp bl, [k_tab]
    jne .no
    FILL r12d, 6, r13d, 28, 0xFFFFFF
    mov r8d, C_HDR
    jmp .tx
.no: mov r8d, 0xE4F0E7
.tx: pop rdx
    lea edi, [r12 + 10]
    mov esi, 12
    call textz
    cmp ebx, KT_UPD
    jne .nx
    mov ecx, [k_cnt + KT_UPD * 4]
    test ecx, ecx
    jz .nx
    lea edi, [rax + 6]          ; il numero in un riquadro blu
    push rdi
    push rcx
    FILL edi, 10, 20, 20, C_UPD
    call sb_reset
    pop rax
    call sb_num
    pop rdi
    mov esi, 12
    lea rdx, [sbuf]
    mov ecx, [sbn]
    mov r8d, 0xFFFFFF
    mov r9d, 20
    mov r10d, 1
    call draw_fit
.nx: add r12d, r13d
    add r12d, 4
    inc ebx
    jmp .t
.all: mov [k_tabx + 16], r12d
    mov dword [k_allx + 4], 0
    cmp byte [k_tab], KT_UPD    ; "Aggiorna tutto"
    jne .search
    cmp dword [k_cnt + KT_UPD * 4], 0
    je .search
    add r12d, 8
    mov [k_allx], r12d
    mov dword [k_allx + 4], 124
    FILL r12d, 6, 124, 28, C_UPD
    mov edi, r12d
    mov esi, 12
    lea rdx, [s_kall]
    mov ecx, 14
    mov r8d, 0xFFFFFF
    mov r9d, 124
    mov r10d, 1
    call draw_fit
    add r12d, 124
.search: add r12d, 8            ; il campo di ricerca nel resto
    mov r13d, [winw]
    sub r13d, r12d
    sub r13d, 8
    cmp r13d, 60
    jl .r
    FILL r12d, 6, r13d, 28, 0x245733
    lea edi, [r12 + 1]
    lea edx, [r13 - 2]
    FILL edi, 7, edx, 26, 0xFFFFFF
    cmp dword [inpn], 0
    jne .q
    lea edi, [r12 + 8]
    mov esi, 12
    lea rdx, [s_kph]
    mov r8d, 0x9AA49C
    call textz
    lea eax, [r12 + 7]
    jmp .cur
.q: lea edi, [r12 + 8]
    mov esi, 12
    lea rdx, [inp]
    mov ecx, [inpn]
    mov r8d, C_TEXT
    call text
    inc eax
.cur: FILL eax, 12, 2, 16, C_TEXT
.r: pop r13
    pop r12
    pop rbx
    ret

; k_side: le categorie
k_side:
    cmp dword [sbw], 0
    je .ret
    push rbx
    push r12
    mov edx, [sbw]
    mov ecx, [winh]
    sub ecx, HB + FTR
    FILL 0, HB, edx, ecx, C_SIDE
    mov edx, [sbw]
    dec edx
    mov ecx, [winh]
    sub ecx, HB + FTR
    FILL edx, HB, 1, ecx, 0xC8D2CA
    xor ebx, ebx
.c: cmp ebx, K_NCAT + 1
    jae .r
    mov r12d, ebx
    imul r12d, K_CATH
    add r12d, HB + 8
    mov r8d, C_TEXT
    cmp bl, [k_curcat]
    jne .t
    mov edx, [sbw]
    sub edx, 9
    FILL 4, r12d, edx, K_CATH - 2, C_SEL
    mov r8d, 0xFFFFFF
.t: lea rax, [k_cats]
    mov rdx, [rax + rbx * 8]
    mov edi, 14
    lea esi, [r12 + 4]
    call textz
    inc ebx
    jmp .c
.r: pop r12
    pop rbx
.ret: ret

; k_btn: rbp = voce, ecx = numero della voce -> rdx = testo, r8d = sfondo, r9d = testo
k_btn:
    lea rdx, [s_kinsta]
    mov r8d, C_BTN
    mov r9d, 0xFFFFFF
    cmp byte [k_busy], 0
    je .q
    cmp ecx, [k_target]
    jne .q
    cmp byte [k_act], KA_IDX    ; indici e "aggiorna tutto" non hanno un pacchetto
    jae .q
    lea rdx, [s_kwork]
    jmp .gray
.q: cmp byte [rbp + KE_QST], 0
    je .b0
    lea rdx, [s_kqueue]
.gray: mov r8d, 0x9AA49C
    ret
.b0: movzx eax, word [rbp + KE_FLAGS]
    test eax, KF_UPD
    jz .b1
    lea rdx, [s_kupda]
    mov r8d, C_UPD
    ret
.b1: test eax, KF_INST
    jz .r
    lea rdx, [s_krem]
    mov r8d, 0xD5DCD7
    mov r9d, C_TEXT
.r: ret

; k_drawbtn: edi = x, esi = y, rbp = voce, ecx = suo numero
k_drawbtn:
    push r12
    push r13
    push r14
    mov r12d, edi
    mov r13d, esi
    call k_btn
    mov r14d, r9d
    push rdx
    mov edi, r12d
    mov esi, r13d
    mov edx, K_BTNW
    mov ecx, 24
    call fill
    mov rdi, [rsp]
    call strlen
    mov ecx, eax
    pop rdx
    mov r8d, r14d
    mov edi, r12d
    lea esi, [r13 + 4]
    mov r9d, K_BTNW
    mov r10d, 1
    call draw_fit
    pop r14
    pop r13
    pop r12
    ret

; k_row: edi = riga sullo schermo
k_row:
    cmp byte [k_det], 0
    jne k_detrow
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r13d, edi
    imul r13d, K_ROWH
    add r13d, HB
    mov ebx, [top]
    add ebx, edi
    mov r12d, C_TEXT            ; colore del nome
    mov r14d, C_DIM             ; del resto
    mov r8d, 0xFFFFFF
    test ebx, 1
    jz .bg0
    mov r8d, C_ODD
.bg0: cmp ebx, [nitems]
    jae .bg
    cmp ebx, [sel]
    jne .bg
    mov r8d, C_SEL
    cmp byte [focused], 0
    jne .sf
    mov r8d, C_SELNF
.sf: mov r12d, 0xFFFFFF
    mov r14d, 0xD8ECDC
.bg: mov edi, [sbw]
    mov esi, r13d
    mov edx, [winw]
    sub edx, edi
    mov ecx, K_ROWH
    call fill
    cmp ebx, [nitems]
    jae .r
    mov rax, [k_res]
    mov r15d, [rax + rbx * 4]
    mov eax, r15d
    call k_ent
    mov rbp, rax
    mov edi, [sbw]              ; l'icona
    add edi, 10
    lea esi, [r13 + 6]
    mov ecx, 1
    call k_icon
    mov ebx, [sbw]              ; x del testo
    add ebx, 52
    mov rax, rbp                ; il nome: dell'applicazione, o del pacchetto
    call k_app
    test rax, rax
    jz .pn
    mov edx, [rax + KA_NAME]
    add rdx, [k_cstr]
    movzx ecx, word [rax + KA_NLEN]
    jmp .nm
.pn: mov edx, [rbp + KE_NAME]
    add rdx, [k_pool]
    movzx ecx, word [rbp + KE_NLEN]
.nm: mov edi, ebx
    lea esi, [r13 + 5]
    mov r8d, r12d
    mov r9d, [winw]
    sub r9d, ebx
    sub r9d, K_BTNW + 250
    xor r10d, r10d
    call draw_fit
    lea edi, [rax + 10]         ; in grigio: il pacchetto (se diverso) e la versione
    push rdi
    mov rax, rbp
    call k_app
    pop rdi
    test rax, rax
    jz .v
    mov edx, [rbp + KE_NAME]
    add rdx, [k_pool]
    movzx ecx, word [rbp + KE_NLEN]
    lea esi, [r13 + 5]
    mov r8d, r14d
    mov r9d, 120
    xor r10d, r10d
    call draw_fit
    lea edi, [rax + 8]
.v: movzx ecx, word [rbp + KE_VLEN]
    test ecx, ecx
    jz .ds
    mov edx, [rbp + KE_VER]
    add rdx, [k_pool]
    lea esi, [r13 + 5]
    mov r8d, r14d
    mov r9d, 110
    xor r10d, r10d
    call draw_fit
.ds: mov rax, rbp               ; sotto: il riassunto, o la descrizione
    call k_app
    test rax, rax
    jz .pd
    cmp word [rax + KA_SLEN], 0
    je .pd
    mov edx, [rax + KA_SUM]
    add rdx, [k_cstr]
    movzx ecx, word [rax + KA_SLEN]
    jmp .dd
.pd: mov edx, [rbp + KE_DESC]
    add rdx, [k_pool]
    movzx ecx, word [rbp + KE_DLEN]
.dd: mov edi, ebx
    lea esi, [r13 + 23]
    mov r8d, r14d
    mov r9d, [winw]
    sub r9d, ebx
    sub r9d, K_BTNW + 24
    xor r10d, r10d
    call draw_fit
    mov edi, [winw]             ; il pulsante
    sub edi, K_BTNW + 12
    lea esi, [r13 + 10]
    mov ecx, r15d
    call k_drawbtn
.r: pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; k_wrap: edi = x, esi = y, rdx = testo, ecx = byte, r9d = larghezza, r8d = colore
; -> eax = y sotto l'ultima riga; a capo tra le parole, non sotto k_maxy
k_wrap:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13d, esi
    mov rbx, rdx
    lea rbp, [rdx + rcx]        ; fine
    mov r14d, r9d
    mov r15d, r8d
.line: cmp rbx, rbp
    jae .done
    cmp r13, [k_maxy]
    jge .done
    mov rsi, rbx                ; fin dove arriva la riga
    mov rdi, rbx                ; fine dell'ultima parola che ci sta
.w: cmp rsi, rbp
    jae .fits
.ws: cmp rsi, rbp               ; gli spazi
    jae .fits
    cmp byte [rsi], ' '
    jne .wc
    inc rsi
    jmp .ws
.wc: cmp rsi, rbp               ; la parola
    jae .end
    cmp byte [rsi], ' '
    je .end
    inc rsi
    jmp .wc
.end: push rsi
    push rdi
    mov rdx, rbx
    mov rcx, rsi
    sub rcx, rbx
    call tw
    pop rdi
    pop rsi
    cmp eax, r14d
    jg .over
    mov rdi, rsi
    jmp .w
.fits: mov rdi, rbp
.over: cmp rdi, rbx             ; nemmeno una parola: si taglia
    jne .draw
    mov rdi, rsi
.draw: mov rcx, rdi
    sub rcx, rbx
    push rdi
    mov edi, r12d
    mov esi, r13d
    mov rdx, rbx
    mov r8d, r15d
    mov r9d, r14d
    xor r10d, r10d
    call draw_fit
    pop rbx
.sp: cmp rbx, rbp
    jae .nl
    cmp byte [rbx], ' '
    jne .nl
    inc rbx
    jmp .sp
.nl: add r13d, LINEH
    jmp .line
.done: mov eax, r13d
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; k_kv: rsi = etichetta, rdx = testo, ecx = byte, r13d = y -> una riga "etichetta testo"
k_kv:
    push rdx
    push rcx
    mov rdx, rsi
    mov edi, 24
    mov esi, r13d
    mov r8d, C_DIM
    call textz
    pop rcx
    pop rdx
    lea edi, [rax + 4]
    mov esi, r13d
    mov r8d, C_TEXT
    mov r9d, [winw]
    sub r9d, edi
    sub r9d, 24
    xor r10d, r10d
    call draw_fit
    add r13d, LINEH + 2
    ret

; k_detrow: la pagina del pacchetto, disegnata tutta con la prima riga
k_detrow:
    test edi, edi
    jnz .ret
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov ecx, [winh]
    sub ecx, HB + FTR
    mov eax, [winw]
    FILL 0, HB, eax, ecx, 0xFFFFFF
    mov eax, [winh]
    sub eax, FTR + LINEH
    mov [k_maxy], rax
    call k_selent
    test rax, rax
    jz .r
    mov rbp, rax
    mov r15d, edx
    mov edi, 24                 ; l'icona grande
    mov esi, HB + 20
    mov ecx, 2
    call k_icon
    mov rax, rbp                ; il nome in grande
    call k_app
    test rax, rax
    jz .pn
    mov esi, [rax + KA_NAME]
    add rsi, [k_cstr]
    movzx ecx, word [rax + KA_NLEN]
    jmp .nm
.pn: mov esi, [rbp + KE_NAME]
    add rsi, [k_pool]
    movzx ecx, word [rbp + KE_NLEN]
.nm: mov r12d, 108
    mov r14d, [winw]
    sub r14d, K_BTNW + 40
.big: test ecx, ecx
    jz .sum
    lea eax, [r12 + 16]
    cmp eax, r14d
    jg .sum
    movzx edx, byte [rsi]
    inc rsi
    dec ecx
    cmp edx, 0xC0               ; UTF-8: il resto del carattere si salta
    jae .bq
    cmp edx, 0x80
    jae .big
    jmp .bd
.bq: mov edx, '?'
.bd: push rsi
    push rcx
    mov edi, r12d
    mov esi, HB + 22
    mov ecx, C_TEXT
    call glyph2x
    pop rcx
    pop rsi
    add r12d, 16
    jmp .big
.sum: mov rax, rbp              ; il riassunto sotto il nome
    call k_app
    test rax, rax
    jz .sd
    cmp word [rax + KA_SLEN], 0
    je .sd
    mov edx, [rax + KA_SUM]
    add rdx, [k_cstr]
    movzx ecx, word [rax + KA_SLEN]
    jmp .sw
.sd: mov edx, [rbp + KE_DESC]
    add rdx, [k_pool]
    movzx ecx, word [rbp + KE_DLEN]
.sw: mov edi, 108
    mov esi, HB + 62
    mov r8d, C_DIM
    mov r9d, [winw]
    sub r9d, 108 + K_BTNW + 40
    xor r10d, r10d
    call draw_fit
    mov edi, [winw]             ; il pulsante
    sub edi, K_BTNW + 24
    mov esi, HB + 26
    mov ecx, r15d
    call k_drawbtn
    mov r13d, HB + 104          ; le notizie, una per riga
    call sb_reset
    mov esi, [rbp + KE_NAME]
    add rsi, [k_pool]
    movzx ecx, word [rbp + KE_NLEN]
    call sb_mem
    lea rsi, [s_kdot + 2]
    mov ecx, 3
    call sb_mem
    mov esi, [rbp + KE_VER]
    add rsi, [k_pool]
    movzx ecx, word [rbp + KE_VLEN]
    call sb_mem
    lea rsi, [s_kd_pkg]
    lea rdx, [sbuf]
    mov ecx, [sbn]
    call k_kv
    lea rsi, [s_kd_ins]
    lea rdx, [s_kd_no]
    mov ecx, 14
    test word [rbp + KE_FLAGS], KF_INST
    jz .in
    mov edx, [rbp + KE_IVER]
    add rdx, [k_pool]
    movzx ecx, word [rbp + KE_ILEN]
.in: call k_kv
    mov eax, [rbp + KE_DSZ]
    test eax, eax
    jz .isz
    call sb_reset
    mov eax, [rbp + KE_DSZ]
    call sb_size
    lea rsi, [s_kd_dl]
    lea rdx, [sbuf]
    mov ecx, [sbn]
    call k_kv
.isz: mov eax, [rbp + KE_ISZ]
    test eax, eax
    jz .lic
    call sb_reset
    mov eax, [rbp + KE_ISZ]
    call sb_size
    lea rsi, [s_kd_sz]
    lea rdx, [sbuf]
    mov ecx, [sbn]
    call k_kv
.lic: movzx ecx, word [rbp + KE_LLEN]
    test ecx, ecx
    jz .url
    lea rsi, [s_kd_lic]
    mov edx, [rbp + KE_LIC]
    add rdx, [k_pool]
    call k_kv
.url: movzx ecx, word [rbp + KE_ULEN]
    test ecx, ecx
    jz .desc
    lea rsi, [s_kd_url]
    mov edx, [rbp + KE_URL]
    add rdx, [k_pool]
    call k_kv
.desc: add r13d, 10             ; la descrizione lunga (catalogo) o quella di apk
    mov rax, rbp
    call k_app
    test rax, rax
    jz .dd
    cmp word [rax + KA_DSLEN], 0
    je .dd
    mov edx, [rax + KA_DESC]
    add rdx, [k_cstr]
    movzx ecx, word [rax + KA_DSLEN]
    jmp .dw
.dd: mov edx, [rbp + KE_DESC]
    add rdx, [k_pool]
    movzx ecx, word [rbp + KE_DLEN]
.dw: mov edi, 24
    mov esi, r13d
    mov r9d, [winw]
    sub r9d, 48
    mov r8d, C_TEXT
    call k_wrap
    lea r13d, [rax + 12]
    cmp r13, [k_maxy]
    jge .r
    mov edi, 24                 ; le dipendenze
    mov esi, r13d
    lea rdx, [s_kd_dep]
    mov r8d, C_DIM
    call textz
    add r13d, LINEH + 2
    call k_deps
    mov edi, 24
    mov esi, r13d
    lea rdx, [sbuf]
    mov ecx, [sbn]
    mov r9d, [winw]
    sub r9d, 48
    mov r8d, C_TEXT
    call k_wrap
.r: pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
.ret: ret

; k_deps: rbp = voce -> in sbuf le dipendenze leggibili: "so:libx.so.1" diventa
; "libx.so.1", senza versioni; i "!" (conflitti) restano fuori
k_deps:
    push rbx
    push r12
    push r13
    call sb_reset
    movzx ecx, word [rbp + KE_DPLEN]
    test ecx, ecx
    jz .none
    mov esi, [rbp + KE_DEP]
    add rsi, [k_pool]
    mov rbx, rsi
    lea r12, [rsi + rcx]
.tok: cmp rbx, r12
    jae .r
    cmp byte [rbx], ' '
    jne .t1
    inc rbx
    jmp .tok
.t1: mov r13, rbx               ; fine della parola
.e: cmp r13, r12
    jae .t2
    cmp byte [r13], ' '
    je .t2
    inc r13
    jmp .e
.t2: cmp byte [rbx], '!'        ; conflitto: non e' una dipendenza
    je .skip
    lea rax, [rbx + 3]
    cmp rax, r13
    ja .ver
    cmp word [rbx], 'so'
    jne .ver
    cmp byte [rbx + 2], ':'
    jne .ver
    add rbx, 3
.ver: mov rcx, rbx              ; senza ">=1.2"
.v: cmp rcx, r13
    jae .vp
    cmp byte [rcx], '='
    je .vp
    cmp byte [rcx], '>'
    je .vp
    cmp byte [rcx], '<'
    je .vp
    cmp byte [rcx], '~'
    je .vp
    inc rcx
    jmp .v
.vp: sub rcx, rbx
    jz .skip
    cmp dword [sbn], 0
    je .first
    push rcx
    lea rsi, [s_kcomma]
    call sb_str
    pop rcx
.first: mov rsi, rbx
    call sb_mem
.skip: mov rbx, r13
    jmp .tok
.none: lea rsi, [s_kd_nodep]
    call sb_str
.r: pop r13
    pop r12
    pop rbx
    ret

; k_footer: la domanda in corso, cio' che apk sta facendo, o il pacchetto scelto
k_footer:
    push rbx
    mov ebx, [winh]
    sub ebx, FTR
    mov r8d, C_FTR
    cmp byte [k_ask], 0
    je .bg
    mov r8d, C_ASK
.bg: mov eax, [winw]
    FILL 0, ebx, eax, FTR, r8d
    mov eax, [winw]
    FILL 0, ebx, eax, 1, 0xB4C0B7
    add ebx, 4
    cmp byte [k_ask], 0
    jne .ask
    cmp dword [msgn], 0
    jne .msg
    cmp byte [k_det], 0
    je .sel
    lea rdx, [s_kd_keys]
    mov edi, 8
    mov esi, ebx
    mov r8d, C_DIM
    call textz
    jmp .r
.sel: call sb_reset             ; il pacchetto scelto
    call k_selent
    test rax, rax
    jz .count
    push rax
    mov esi, [rax + KE_NAME]
    add rsi, [k_pool]
    movzx ecx, word [rax + KE_NLEN]
    call sb_mem
    mov rax, [rsp]
    test word [rax + KE_FLAGS], KF_INST
    jz .sz
    lea rsi, [s_kdot]
    call sb_str
    lea rsi, [s_kinsto]
    call sb_str
    mov rax, [rsp]
    mov esi, [rax + KE_IVER]
    add rsi, [k_pool]
    movzx ecx, word [rax + KE_ILEN]
    call sb_mem
.sz: mov rax, [rsp]
    mov eax, [rax + KE_ISZ]
    test eax, eax
    jz .lic
    lea rsi, [s_kdot]
    call sb_str
    mov rax, [rsp]
    mov eax, [rax + KE_ISZ]
    call sb_size
.lic: mov rax, [rsp]
    movzx ecx, word [rax + KE_LLEN]
    test ecx, ecx
    jz .done
    lea rsi, [s_kdot]
    call sb_str
    mov rax, [rsp]
    mov esi, [rax + KE_LIC]
    add rsi, [k_pool]
    movzx ecx, word [rax + KE_LLEN]
    call sb_mem
.done: pop rax
    mov r8d, 0x404840
    jmp .txt
.count: mov eax, [nitems]       ; nessuno scelto: quanti
    push rax
    call sb_num
    pop rax
    lea rsi, [s_kpkgs]
    cmp eax, 1
    jne .c1
    lea rsi, [s_kpkg1]
.c1: call sb_str
    mov r8d, 0x404840
    jmp .txt
.ask: call sb_reset
    cmp byte [k_ask], KA_ALL
    jne .a0
    lea rsi, [s_kq_all]
    call sb_str
    mov eax, [k_cnt + KT_UPD * 4]
    call sb_num
    lea rsi, [s_kpar]
    call sb_str
    jmp .a2
.a0: lea rsi, [s_kq_add]
    cmp byte [k_ask], KA_ADD
    je .a1
    lea rsi, [s_kq_del]
    cmp byte [k_ask], KA_DEL
    je .a1
    lea rsi, [s_kq_upg]
.a1: call sb_str
    mov eax, [k_asktg]
    call k_ent
    mov esi, [rax + KE_NAME]
    add rsi, [k_pool]
    movzx ecx, word [rax + KE_NLEN]
    call sb_mem
.a2: lea rsi, [s_kq_end]
    call sb_str
    mov r8d, C_TEXT
    jmp .txt
.msg: call sb_reset             ; cio' che fa apk, e quanti aspettano
    lea rsi, [msgbuf]
    mov ecx, [msgn]
    call sb_mem
    cmp dword [k_quen], 0
    je .m1
    lea rsi, [s_kqn]
    call sb_str
    mov eax, [k_quen]
    call sb_num
    lea rsi, [s_kpar]
    call sb_str
.m1: mov r8d, [msgcol]
.txt: mov edi, 8
    mov esi, ebx
    lea rdx, [sbuf]
    mov ecx, [sbn]
    mov r9d, [winw]
    sub r9d, 16
    xor r10d, r10d
    call draw_fit
.r: pop rbx
    ret

; ---------------------------------------------------------------- tasti e mouse
; k_key: ebx = tasto
k_key:
    cmp byte [k_ask], 0         ; una domanda in corso: Invio o Esc
    je .k0
    cmp ebx, 28
    je .yes
    cmp ebx, 96
    je .yes
    cmp ebx, 1
    jne .r
    mov byte [k_ask], 0
    or dword [dirt], D_FTR
    ret
.yes: jmp k_do
.k0: test dword [mods], 4       ; Ctrl
    jz .k1
    cmp ebx, 103                ; Ctrl-Su/Giu: categoria
    je .cup
    cmp ebx, 108
    je .cdn
    cmp ebx, 128
    jae .r
    lea rax, [keytab]
    movzx eax, word [rax + rbx * 2]
    or eax, 32
    cmp eax, 'q'
    je .quit
    cmp eax, 'w'
    je .quit
    cmp eax, 'u'
    je k_askall
    ret
.k1: cmp dword [msgn], 0        ; un tasto toglie il messaggio (se apk ha finito)
    je .k2
    cmp byte [k_busy], 0
    jne .k2
    mov dword [msgn], 0
    or dword [dirt], D_FTR
.k2: cmp byte [k_det], 0
    jne .det
    cmp ebx, 1                  ; Esc: via la ricerca, poi esce
    je .esc
    cmp ebx, 15                 ; Tab, Maiusc-Tab: le schede
    je .tab
    cmp ebx, 63                 ; F5: indici e catalogo nuovi
    je .idx
    cmp ebx, 28                 ; Invio: la pagina del pacchetto
    je .open
    cmp ebx, 96
    je .open
    cmp ebx, 111                ; Canc: rimuovi
    je .del
    cmp ebx, 103
    je .up
    cmp ebx, 108
    je .down
    cmp ebx, 104
    je .pgup
    cmp ebx, 109
    je .pgdn
    cmp ebx, 102
    je .home
    cmp ebx, 107
    je .end
    cmp ebx, 14
    je .bs
    mov edi, ebx
    call key_char
    cmp eax, ' '
    jb .r
    call inp_add
    or dword [dirt], D_HDR
    jmp k_refilter
.det: cmp ebx, 1                ; nella pagina: Esc, Backspace indietro
    je .close
    cmp ebx, 14
    je .close
    cmp ebx, 28
    je .act
    cmp ebx, 96
    je .act
    cmp ebx, 111
    je .del
    cmp ebx, 103
    je .dup
    cmp ebx, 108
    je .ddn
    ret
.dup: mov edi, [sel]
    test edi, edi
    jz .r
    dec edi
    jmp .dset
.ddn: mov edi, [sel]
    inc edi
    cmp edi, [nitems]
    jae .r
.dset: call set_sel
    or dword [dirt], D_ALL | D_FTR
    ret
.close: mov byte [k_det], 0
    call k_layout
    or dword [dirt], D_ALL | D_FTR
    ret
.open: cmp dword [nitems], 0
    je .r
    mov byte [k_det], 1
    call k_layout
    or dword [dirt], D_ALL | D_FTR
    ret
.act: xor edi, edi
    jmp k_asksel
.del: mov edi, 1                ; edi = 1: solo per togliere
    jmp k_asksel
.bs: cmp dword [inpn], 0
    je .r
    call inp_bs
    or dword [dirt], D_HDR
    jmp k_refilter
.esc: cmp dword [inpn], 0
    je .quit
    mov dword [inpn], 0
    or dword [dirt], D_HDR
    jmp k_refilter
.tab: movzx edi, byte [k_tab]
    inc edi
    test dword [mods], 1
    jz .t1
    add edi, 2
.t1: and edi, 3
    jmp k_settab
.cup: movzx edi, byte [k_curcat]
    dec edi
    jns k_setcat
    ret
.cdn: movzx edi, byte [k_curcat]
    inc edi
    cmp edi, K_NCAT
    jbe k_setcat
    ret
.idx: cmp byte [k_busy], 0
    jne k_busymsg
    cmp dword [k_quen], 0
    jne k_busymsg
    mov byte [k_act], KA_IDX
    jmp k_run
.up: mov edi, [sel]
    dec edi
    jmp set_sel
.down: mov edi, [sel]
    inc edi
    jmp set_sel
.pgup: call rows_full
    mov edi, [sel]
    sub edi, eax
    jmp set_sel
.pgdn: call rows_full
    mov edi, [sel]
    add edi, eax
    jmp set_sel
.home: xor edi, edi
    jmp set_sel
.end: mov edi, [nitems]
    dec edi
    jmp set_sel
.quit: mov byte [running], 0
.r: ret

; k_settab: edi = scheda
k_settab:
    mov [k_tab], dil
    mov byte [k_det], 0
    call k_layout
    or dword [dirt], D_HDR | D_ALL | D_FTR
    jmp k_refilter

; k_setcat: edi = categoria (0 = tutte)
k_setcat:
    cmp byte [k_tab], KT_APPS
    jne .r
    cmp dword [k_ncapps], 0
    je .r
    mov [k_curcat], dil
    or dword [dirt], D_ALL | D_FTR
    jmp k_refilter
.r: ret

; k_click: tasto sinistro in (ptr_x, ptr_y)
k_click:
    mov eax, [ptr_y]
    cmp eax, HB
    jae .body
    mov eax, [ptr_x]            ; "Aggiorna tutto"?
    mov ecx, [k_allx + 4]
    test ecx, ecx
    jz .tabs
    mov edx, [k_allx]
    cmp eax, edx
    jl .tabs
    add edx, ecx
    cmp eax, edx
    jl k_askall
.tabs: xor edi, edi             ; una scheda?
.t: cmp edi, 4
    jae .r
    cmp eax, [k_tabx + rdi * 4]
    jl .nt
    cmp eax, [k_tabx + rdi * 4 + 4]
    jl k_settab
.nt: inc edi
    jmp .t
.body: mov ecx, [winh]
    sub ecx, FTR
    cmp eax, ecx
    jae .r
    cmp byte [k_ask], 0         ; cliccare altrove annulla la domanda
    je .b0
    mov byte [k_ask], 0
    or dword [dirt], D_FTR
.b0: cmp byte [k_det], 0
    jne .det
    mov ecx, [ptr_x]            ; nella colonna: una categoria
    cmp ecx, [sbw]
    jae .rows
    sub eax, HB + 8
    jl .r
    xor edx, edx
    mov ecx, K_CATH
    div ecx
    mov edi, eax
    cmp edi, K_NCAT
    ja .r
    jmp k_setcat
.det: mov eax, [winw]           ; nella pagina: il pulsante
    sub eax, K_BTNW + 24
    cmp [ptr_x], eax
    jl .r
    add eax, K_BTNW
    cmp [ptr_x], eax
    jge .r
    mov eax, [ptr_y]
    cmp eax, HB + 26
    jl .r
    cmp eax, HB + 50
    jge .r
    xor edi, edi
    jmp k_asksel
.rows: sub eax, HB
    xor edx, edx
    mov ecx, K_ROWH
    div ecx
    push rdx                    ; y nella riga
    add eax, [top]
    cmp eax, [nitems]
    jae .pop
    push rax
    call now_ms                 ; secondo clic sulla stessa riga: la pagina
    mov rcx, rax
    sub rcx, [k_lastclk]
    mov [k_lastclk], rax
    pop rax
    cmp eax, [sel]
    jne .s
    cmp rcx, 450
    ja .s
    pop rdx
    mov eax, [winw]             ; ma non sul pulsante
    sub eax, K_BTNW + 12
    cmp [ptr_x], eax
    jge .r
    mov qword [k_lastclk], 0
    mov byte [k_det], 1
    call k_layout
    or dword [dirt], D_ALL | D_FTR
    ret
.s: mov edi, eax
    call set_sel
    pop rdx
    mov eax, [winw]             ; sul pulsante: l'azione
    sub eax, K_BTNW + 12
    cmp [ptr_x], eax
    jl .r
    add eax, K_BTNW
    cmp [ptr_x], eax
    jge .r
    cmp edx, 10
    jb .r
    cmp edx, 34
    jae .r
    xor edi, edi
    jmp k_asksel
.pop: pop rdx
.r: ret

; ---------------------------------------------------------------- apk
k_busymsg:
    call sb_reset
    lea rsi, [s_kbusy]
    call sb_str
    mov dword [msgcol], C_TEXT
    jmp set_msg

; k_askall: "Aggiorna tutto" (Ctrl-U): si chiede conferma
k_askall:
    cmp dword [k_cnt + KT_UPD * 4], 0
    je .r
    mov byte [k_ask], KA_ALL
    mov dword [msgn], 0
    or dword [dirt], D_FTR
.r: ret

; k_asksel: Invio (o il pulsante) sul pacchetto scelto: si chiede conferma;
; edi = 1 per Canc (solo togliere)
k_asksel:
    call k_selent
    test rax, rax
    jz .r
    cmp byte [rax + KE_QST], 0  ; gia' in coda
    jne .r
    cmp byte [k_busy], 0        ; e' quello che apk sta facendo
    je .a
    cmp edx, [k_target]
    jne .a
    cmp byte [k_act], KA_IDX
    jb .r
.a: mov [k_asktg], edx
    movzx ecx, word [rax + KE_FLAGS]
    mov dl, KA_UPG
    test ecx, KF_UPD
    jnz .s
    mov dl, KA_DEL
    test ecx, KF_INST
    jnz .s
    mov dl, KA_ADD
.s: cmp edi, 1                  ; Canc: solo per togliere
    jne .s1
    cmp dl, KA_ADD
    je .r
    mov dl, KA_DEL
.s1: mov [k_ask], dl
    mov dword [msgn], 0
    or dword [dirt], D_FTR
.r: ret

; k_do: risposta si' alla domanda: subito, o in coda se apk e' gia' al lavoro
k_do:
    movzx eax, byte [k_ask]
    mov byte [k_ask], 0
    or dword [dirt], D_FTR
    cmp byte [k_busy], 0
    jne .queue
    mov [k_act], al
    mov ecx, [k_asktg]
    mov [k_target], ecx
    jmp k_run
.queue: cmp byte [k_act], KA_IDX ; gli indici cambiano le voci: niente coda
    je k_busymsg
    mov ecx, [k_quen]
    cmp ecx, K_QMAX
    jae .r
    lea rdx, [k_quea]
    mov [rdx + rcx], al
    lea rdx, [k_queu]
    mov eax, [k_asktg]
    mov [rdx + rcx * 4], eax
    inc dword [k_quen]
    lea rdx, [k_quea]
    movzx eax, byte [rdx + rcx]
    push rax
    cmp eax, KA_ALL             ; "aggiorna tutto" non segna un pacchetto
    je .q1
    mov eax, [k_asktg]
    call k_ent
    mov byte [rax + KE_QST], 1
.q1: call sb_reset               ; "In coda: nome"
    lea rsi, [s_kinq]
    call sb_str
    pop rax
    cmp eax, KA_ALL
    jne .nm
    lea rsi, [s_kall]
    call sb_str
    jmp .m
.nm: mov eax, [k_asktg]
    call k_ent
    mov esi, [rax + KE_NAME]
    add rsi, [k_pool]
    movzx ecx, word [rax + KE_NLEN]
    call sb_mem
.m: mov dword [msgcol], C_TEXT
    call set_msg
    or dword [dirt], D_ALL
.r: ret

; k_next: apk ha finito: la prossima della coda, se c'e'
k_next:
    cmp dword [k_quen], 0
    je .r
    cmp byte [k_busy], 0
    jne .r
    movzx eax, byte [k_quea]
    mov [k_act], al
    mov eax, [k_queu]
    mov [k_target], eax
    cmp byte [k_act], KA_ALL
    je .d
    call k_ent
    mov byte [rax + KE_QST], 0
.d:
    dec dword [k_quen]          ; via la prima
    mov ecx, [k_quen]
    lea rdi, [k_quea]
    lea rsi, [k_quea + 1]
    rep movsb
    mov ecx, [k_quen]
    lea rdi, [k_queu]
    lea rsi, [k_queu + 4]
    rep movsd
    jmp k_run
.r: ret

; k_run: apk add|del|add -u nome, apk upgrade, o lo script degli indici e del
; catalogo; la sua uscita in un tubo letto dal ciclo degli eventi
k_run:
    push rbx
    cmp byte [k_busy], 0
    jne .r
    sub rsp, 16
    mov rdi, rsp
    mov esi, 0x80000            ; O_CLOEXEC
    mov eax, 293
    syscall
    test eax, eax
    js .free
    movzx eax, byte [k_act]
    cmp eax, KA_IDX
    jne .apk
    lea rax, [s_kshn]           ; sh -c "apk update; ...; bottega --catalogo"
    mov [k_argv], rax
    lea rax, [s_kshc]
    mov [k_argv + 8], rax
    lea rax, [s_kscript]
    mov [k_argv + 16], rax
    mov qword [k_argv + 24], 0
    lea rbx, [s_ksh]
    jmp .fork
.apk: lea rcx, [s_kapkn]        ; argv
    mov [k_argv], rcx
    lea rcx, [s_knop]
    mov [k_argv + 8], rcx
    cmp eax, KA_ALL
    jne .p
    lea rcx, [s_kupgr]
    mov [k_argv + 16], rcx
    mov qword [k_argv + 24], 0
    lea rbx, [s_kapk]
    jmp .fork
.p: lea rbx, [k_argv + 16]
    lea rcx, [s_kadd]
    cmp eax, KA_DEL
    jne .p1
    lea rcx, [s_kdel]
.p1: cmp eax, KA_UPG            ; "upgrade nome": aggiorna senza metterlo in world
    jne .p0
    lea rcx, [s_kupgr]
.p0: mov [rbx], rcx
    add rbx, 8
.p2: mov eax, [k_target]        ; il nome, con lo zero, in k_path
    call k_ent
    mov esi, [rax + KE_NAME]
    add rsi, [k_pool]
    movzx ecx, word [rax + KE_NLEN]
    cmp ecx, 250
    jbe .p3
    mov ecx, 250
.p3: lea rdi, [k_path]
    rep movsb
    mov byte [rdi], 0
    lea rax, [k_path]
    mov [rbx], rax
    mov qword [rbx + 8], 0
    cmp byte [k_act], KA_ADD    ; installando: i pacchetti che servono a Frog
    jne .p4
    call k_extra
.p4: lea rbx, [s_kapk]
.fork: mov eax, 57
    syscall
    test eax, eax
    js .cl
    jnz .par
    mov edi, [rsp + 4]          ; figlio: uscita ed errori nel tubo
    mov esi, 1
    mov eax, 33
    syscall
    mov edi, [rsp + 4]
    mov esi, 2
    mov eax, 33
    syscall
    mov rdi, rbx
    lea rsi, [k_argv]
    mov rdx, [envp]
    mov eax, 59
    syscall
    mov edi, 127
    mov eax, 231
    syscall
.par: mov [k_pid], eax
    mov edi, [rsp + 4]
    mov eax, 3
    syscall
    mov eax, [rsp]
    mov [k_fd], eax
    mov byte [k_busy], 1
    mov dword [k_lnn], 0
    call sb_reset               ; "Installo nome..."
    movzx eax, byte [k_act]
    lea rsi, [s_kdo_idx]
    cmp eax, KA_IDX
    je .m1
    lea rsi, [s_kdo_all]
    cmp eax, KA_ALL
    je .m1
    lea rsi, [s_kdo_add]
    cmp eax, KA_ADD
    je .m0
    lea rsi, [s_kdo_del]
    cmp eax, KA_DEL
    je .m0
    lea rsi, [s_kdo_upg]
.m0: call sb_str
    lea rsi, [k_path]
.m1: call sb_str
    mov dword [msgcol], C_TEXT
    call set_msg
    or dword [dirt], D_ALL
    jmp .free
.cl: mov edi, [rsp]
    mov eax, 3
    syscall
    mov edi, [rsp + 4]
    mov eax, 3
    syscall
.free: add rsp, 16
.r: pop rbx
    ret

; k_child: il tubo di apk ha qualcosa: l'ultima riga intera nella barra di
; stato; alla fine il risultato, e l'elenco si aggiorna
k_child:
    push rbx
    push r12
    mov edi, [k_fd]
    lea rsi, [k_rd]
    mov edx, 4096
    xor eax, eax
    syscall
    test rax, rax
    jle .eof
    mov rbx, rax
    xor ecx, ecx
.c: cmp rcx, rbx
    jae .r
    lea rdx, [k_rd]
    movzx eax, byte [rdx + rcx]
    inc ecx
    cmp al, 10
    je .nl
    cmp al, 13
    je .c
    mov edx, [k_lnn]
    cmp edx, 255
    jae .c
    lea rdi, [k_line]
    mov [rdi + rdx], al
    inc dword [k_lnn]
    jmp .c
.nl: cmp dword [k_lnn], 0
    je .c
    push rcx
    call sb_reset
    lea rsi, [k_line]
    mov ecx, [k_lnn]
    call sb_mem
    mov dword [msgcol], C_TEXT
    call set_msg
    pop rcx
    mov dword [k_lnn], 0
    jmp .c
.eof: cmp rax, -4               ; EINTR: si riprova
    je .r
    cmp rax, -11                ; EAGAIN
    je .r
    mov edi, [k_fd]
    mov eax, 3
    syscall
    mov dword [k_fd], -1
    mov edi, [k_pid]
    lea rsi, [k_status]
    xor edx, edx
    xor r10d, r10d
    mov eax, 61
    syscall
    mov byte [k_busy], 0
    call sb_reset
    mov eax, [k_status]
    test eax, 0xFF7F
    jnz .fail
    lea rsi, [s_kok]            ; "Fatto: " e l'ultima riga di apk
    call sb_str
    lea rsi, [msgbuf]
    mov ecx, [msgn]
    cmp ecx, 400
    jbe .cp
    mov ecx, 400
.cp: call sb_mem
    mov dword [msgcol], C_BTN
    jmp .after
.fail: mov eax, [k_status]
    and eax, 0x7F
    jz .ex
    lea rsi, [s_ksig]           ; ucciso da un segnale
    call sb_str
    mov eax, [k_status]
    and eax, 0x7F
    jmp .num
.ex: lea rsi, [s_kfail]
    call sb_str
    mov eax, [k_status]
    shr eax, 8
    and eax, 0xFF
.num: call sb_num
    mov dword [msgcol], C_ERR
.after: call set_msg
    mov ebx, [sel]              ; l'elenco nuovo, con la stessa voce scelta
    mov r12d, -1                ; (e il pacchetto della pagina aperta)
    call k_selent
    test rax, rax
    jz .ld
    mov r12d, edx
.ld: cmp byte [k_act], KA_IDX
    jne .ri
    mov r12d, -1                ; gli indici rinumerano le voci
    call k_load
    jmp .rf
.ri: call k_reinst
.rf: call k_refilter
    mov edi, ebx
    cmp byte [k_det], 0
    je .ss
    xor ecx, ecx                ; la pagina resta sul suo pacchetto, se c'e' ancora
    mov rax, [k_res]
.f: cmp ecx, [nitems]
    jae .nf
    cmp [rax + rcx * 4], r12d
    je .fd
    inc ecx
    jmp .f
.fd: mov edi, ecx
    jmp .ss
.nf: mov byte [k_det], 0        ; altrimenti si torna all'elenco
    mov edi, ebx
.ss: push rdi
    call k_layout
    pop rdi
    call set_sel
    or dword [dirt], D_ALL | D_HDR | D_FTR
    call k_next                 ; la prossima della coda
.r: pop r12
    pop rbx
    ret

; ================================================================ bottega --catalogo
; k_build: dal catalogo AppStream di Alpine (/var/cache/bottega/{main,community}.xml.gz,
; icone in /var/cache/bottega/icone/<repo>/) al file compatto
; /var/cache/bottega/catalogo: "BOT1", quante applicazioni, byte dei testi; le
; applicazioni da 32 byte; i testi; le icone 32x32 ARGB (da "girino --img",
; ridotte). eax = 0 se fatto
k_build:
    push rbx
    push r12
    push r13
    push r14
    push r15
    call k_mem
    mov rsi, K_MAXAPP * K_ASZ
    call k_mmap
    mov [k_capps], rax
    mov rsi, K_MAXAPP * K_ICON
    call k_mmap
    mov [k_cico], rax
    mov dword [k_ncapps], 0
    mov qword [k_pooln], 0
    call k_girsel
    lea r12, [s_krepos]         ; i due cataloghi
    xor r13d, r13d              ; numero del repo
.repo: mov rsi, [r12]
    test rsi, rsi
    jz .icons
    lea rdi, [k_path]           ; gzip -dc /var/cache/bottega/<repo>.xml.gz
    push rsi
    lea rsi, [s_kxmlp]
    call k_cpy
    pop rsi
    call k_cpy
    lea rsi, [s_kxmls]
    call k_cpy
    lea rax, [s_kgzn]
    mov [k_argv], rax
    lea rax, [s_kdc]
    mov [k_argv + 8], rax
    lea rax, [k_path]
    mov [k_argv + 16], rax
    mov qword [k_argv + 24], 0
    lea rdi, [s_kgz]
    call k_pipe
    mov edi, r13d
    call k_xml
    add r12, 8
    inc r13d
    jmp .repo
.icons: cmp dword [k_ncapps], 0
    jne .ic
    lea rsi, [s_kb_noxml]
    call k_say
    mov eax, 1
    jmp .out
.ic: xor r14d, r14d             ; le icone, una a una
.il: cmp r14d, [k_ncapps]
    jae .write
    imul r15, r14, K_ASZ
    add r15, [k_capps]
    cmp word [r15 + KA_ICO], 0
    je .in
    call k_iconpath
    mov rax, r14
    imul rax, rax, K_ICON
    mov rdi, [k_cico]
    add rdi, rax
    call k_geticon
    mov [r15 + KA_ICO], ax      ; 1 se e' riuscita
.in: inc r14d
    mov eax, r14d               ; a che punto, ogni 50
    xor edx, edx
    mov ecx, 50
    div ecx
    test edx, edx
    jnz .il
    call sb_reset
    lea rsi, [s_kb_icons]
    call sb_str
    mov eax, r14d
    call sb_num
    lea rsi, [s_kb_of]
    call sb_str
    mov eax, [k_ncapps]
    call sb_num
    lea rsi, [s_knl]
    call sb_str
    call k_saysb
    jmp .il
.write: call k_catwrite
    call sb_reset
    mov eax, [k_ncapps]
    call sb_num
    lea rsi, [s_kb_apps]
    call sb_str
    call k_saysb
    xor eax, eax
.out: pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; k_say: rsi = stringa con zero -> sullo standard output
k_say:
    push rsi
    mov rdi, rsi
    call strlen
    mov edx, eax
    pop rsi
    mov edi, 1
    mov eax, 1
    syscall
    ret

; k_saysb: sbuf sullo standard output
k_saysb:
    lea rsi, [sbuf]
    mov edx, [sbn]
    mov edi, 1
    mov eax, 1
    syscall
    ret

; k_iconpath: r14 = numero, r15 = applicazione -> k_path = /var/cache/bottega/icone/<repo>/<file>
k_iconpath:
    lea rdi, [k_path]
    lea rsi, [s_kicop]
    call k_cpy
    movzx eax, word [r15 + KA_REPO]
    lea rsi, [s_krepos]
    mov rsi, [rsi + rax * 8]
    call k_cpy
    mov byte [rdi], '/'
    inc rdi
    lea rax, [k_icn]
    mov esi, [rax + r14 * 8]
    add rsi, [k_pool]
    mov ecx, [rax + r14 * 8 + 4]
    cmp ecx, 400
    jbe .c
    mov ecx, 400
.c: rep movsb
    mov byte [rdi], 0
    ret

; k_geticon: k_path = PNG, rdi = icona K_IS x K_IS ARGB da riempire -> eax = 1 se riuscita.
; Ogni pixel e' la media della sua zona, coi colori pesati dall'alfa.
k_geticon:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24                 ; somme: alfa, rosso, verde, blu, pixel
    mov rbx, rdi
    lea rax, [s_kgirn]
    mov [k_argv], rax
    lea rax, [s_kimg]
    mov [k_argv + 8], rax
    lea rax, [k_path]
    mov [k_argv + 16], rax
    mov qword [k_argv + 24], 0
    mov rdi, [k_girp]
    call k_pipe
    cmp qword [k_bufn], 8
    jbe .no
    mov rbp, [k_buf]
    mov r12d, [rbp]             ; larghezza
    mov r13d, [rbp + 4]         ; altezza
    test r12d, r12d
    jz .no
    test r13d, r13d
    jz .no
    cmp r12d, 4096
    ja .no
    cmp r13d, 4096
    ja .no
    mov eax, r12d
    imul eax, r13d
    shl rax, 2
    add rax, 8
    cmp rax, [k_bufn]
    ja .no
    add rbp, 8                  ; i pixel
    xor r14d, r14d              ; y di destinazione
.y: cmp r14d, K_IS
    jae .ok
    xor r15d, r15d
.x: cmp r15d, K_IS
    jae .ny
    mov eax, r15d               ; la zona sorgente: [x0, x1) x [y0, y1)
    imul eax, r12d
    xor edx, edx
    mov ecx, K_IS
    div ecx
    mov r9d, eax                ; x0
    lea eax, [r15 + 1]
    imul eax, r12d
    add eax, K_IS - 1
    xor edx, edx
    mov ecx, K_IS
    div ecx
    mov r10d, eax               ; x1
    mov eax, r14d
    imul eax, r13d
    xor edx, edx
    mov ecx, K_IS
    div ecx
    mov r11d, eax               ; y0
    lea eax, [r14 + 1]
    imul eax, r13d
    add eax, K_IS - 1
    xor edx, edx
    mov ecx, K_IS
    div ecx
    mov edi, eax                ; y1
    xor eax, eax
    mov [rsp], rax
    mov [rsp + 8], rax
    mov [rsp + 16], rax
.sy: cmp r11d, edi
    jae .avg
    mov ecx, r9d
.sx: cmp ecx, r10d
    jae .nsy
    mov eax, r11d
    imul eax, r12d
    add eax, ecx
    mov eax, [rbp + rax * 4]
    mov esi, eax
    shr esi, 24                 ; alfa
    add [rsp], esi
    mov edx, eax
    shr edx, 16
    and edx, 255
    imul edx, esi
    add [rsp + 4], edx
    mov edx, eax
    shr edx, 8
    and edx, 255
    imul edx, esi
    add [rsp + 8], edx
    mov edx, eax
    and edx, 255
    imul edx, esi
    add [rsp + 12], edx
    inc dword [rsp + 16]
    inc ecx
    jmp .sx
.nsy: inc r11d
    jmp .sy
.avg: xor r8d, r8d
    mov ecx, [rsp]              ; somma delle alfa
    test ecx, ecx
    jz .put
    mov eax, ecx                ; alfa media
    xor edx, edx
    div dword [rsp + 16]
    mov r8d, eax
    shl r8d, 24
    mov eax, [rsp + 4]          ; colori pesati
    xor edx, edx
    div ecx
    shl eax, 16
    or r8d, eax
    mov eax, [rsp + 8]
    xor edx, edx
    div ecx
    shl eax, 8
    or r8d, eax
    mov eax, [rsp + 12]
    xor edx, edx
    div ecx
    or r8d, eax
.put: imul eax, r14d, K_IS
    add eax, r15d
    mov [rbx + rax * 4], r8d
    inc r15d
    jmp .x
.ny: inc r14d
    jmp .y
.ok: mov eax, 1
    jmp .r
.no: xor eax, eax
.r: add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; k_xmlval: rsi = la riga (r12 = sua fine) -> rsi, ecx = il testo dopo il primo
; '>' fino al prossimo '<'
k_xmlval:
.g: cmp rsi, r12
    jae .z
    cmp byte [rsi], '>'
    je .s
    inc rsi
    jmp .g
.s: inc rsi
    mov rdx, rsi
.e: cmp rdx, r12
    jae .d
    cmp byte [rdx], '<'
    je .d
    inc rdx
    jmp .e
.d: mov rcx, rdx
    sub rcx, rsi
    cmp ecx, 4000
    jbe .r
    mov ecx, 4000
.r: ret
.z: xor ecx, ecx
    ret

; k_putx: rsi = testo XML, ecx = byte -> eax = posizione nel pool, ecx = byte
; scritti (con &amp; &lt; &gt; &quot; &apos; &#N; decodificate)
k_putx:
    push rbx
    mov rdi, [k_pool]
    add rdi, [k_pooln]
    mov rbx, rdi
    lea rdx, [rsi + rcx]
.l: cmp rsi, rdx
    jae .e
    lodsb
    cmp al, '&'
    jne .st
    cmp dword [rsi], 'amp;'
    je .amp
    cmp word [rsi], 'lt'
    je .lt
    cmp word [rsi], 'gt'
    je .gt
    cmp dword [rsi], 'quot'
    je .quot
    cmp dword [rsi], 'apos'
    je .apos
    cmp byte [rsi], '#'
    je .num
    jmp .st
.amp: add rsi, 4
    jmp .st
.lt: add rsi, 3
    mov al, '<'
    jmp .st
.gt: add rsi, 3
    mov al, '>'
    jmp .st
.quot: add rsi, 5
    mov al, '"'
    jmp .st
.apos: add rsi, 5
    mov al, "'"
    jmp .st
.num: inc rsi                   ; &#39; e simili: solo ASCII
    xor eax, eax
.nd: cmp rsi, rdx
    jae .nn
    movzx ecx, byte [rsi]
    inc rsi
    cmp ecx, ';'
    je .nn
    sub ecx, '0'
    cmp ecx, 9
    ja .nd
    imul eax, eax, 10
    add eax, ecx
    jmp .nd
.nn: cmp eax, 32
    jb .nq
    cmp eax, 127
    jb .st
.nq: mov al, '?'
.st: stosb
    jmp .l
.e: mov rcx, rdi
    sub rcx, rbx
    mov rax, [k_pooln]
    add [k_pooln], rcx
    pop rbx
    ret

; k_tag: rsi = riga (senza spazi davanti), rdi = tag con zero -> zf = 1 se comincia cosi'
k_tag:
    push rsi
.l: mov al, [rdi]
    test al, al
    jz .y
    cmp al, [rsi]
    jne .n
    inc rsi
    inc rdi
    jmp .l
.y: pop rsi
    xor eax, eax
    ret
.n: pop rsi
    or eax, 1
    ret

; k_xml: edi = repo -> le applicazioni del catalogo in k_buf entrano in k_capps.
; Un tag per riga (come lo scrive appstream-generator); di ogni campo si tiene il
; primo, e quello in italiano se c'e'. k_cur: +0 pacchetto, +8 nome, +16 riassunto,
; +24 descrizione, +32 nome it, +40 descrizione it, +48 riassunto it, +56 file
; dell'icona (posizione dword, byte word), +64 categorie, +72 file .desktop
k_xml:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov ebp, edi
    mov rbx, [k_buf]
    mov r12, rbx
    add r12, [k_bufn]
    xor r15d, r15d              ; dentro un componente che interessa?
    xor r14d, r14d              ; 1 descrizione, 2 sviluppatore, 4 versioni,
                                ; 8 descrizione it, 16 descrizione d'altre lingue
.line: cmp rbx, r12
    jae .end
    cmp byte [rbx], ' '
    jne .ln
    inc rbx
    jmp .line
.ln: mov r13, rbx               ; inizio
.eol: cmp rbx, r12
    jae .got
    cmp byte [rbx], 10
    je .got
    inc rbx
    jmp .eol
.got: push rbx
    push r12
    mov r12, rbx                ; fine della riga, per k_xmlval
    mov rsi, r13
    lea rdi, [.tcomp]
    call k_tag
    je .comp
    test r15d, r15d
    jz .next
    lea rdi, [.tend]
    call k_tag
    je .cend
    lea rdi, [.tdev]
    call k_tag
    je .dev
    lea rdi, [.tdev2]
    call k_tag
    je .dev
    lea rdi, [.tdevx]
    call k_tag
    je .devx
    lea rdi, [.trel]
    call k_tag
    je .rel
    lea rdi, [.trelx]
    call k_tag
    je .relx
    test r14d, 2 | 4            ; sviluppatore e versioni: niente che serva
    jnz .next
    lea rdi, [.tdescit]
    call k_tag
    je .descit
    lea rdi, [.tdescl]
    call k_tag
    je .descl
    lea rdi, [.tdesc]
    call k_tag
    je .desc
    lea rdi, [.tdescx]
    call k_tag
    je .descx
    test r14d, 1 | 8 | 16
    jnz .indesc
    lea rdi, [.tpkg]
    call k_tag
    je .pkg
    lea rdi, [.tnameit]
    call k_tag
    je .nameit
    lea rdi, [.tname]
    call k_tag
    je .name
    lea rdi, [.tsumit]
    call k_tag
    je .sumit
    lea rdi, [.tsum]
    call k_tag
    je .sum
    lea rdi, [.ticon]
    call k_tag
    je .icon
    lea rdi, [.tcat]
    call k_tag
    je .cat
    lea rdi, [.tlaunch]
    call k_tag
    je .launch
    jmp .next
.launch: cmp word [k_cur + 76], 0 ; il primo .desktop
    jne .next
    call k_xmlval
    call k_putx
    mov [k_cur + 72], eax
    mov [k_cur + 76], cx
    jmp .next
.comp: xor r15d, r15d           ; <component type="...">: solo le applicazioni
    xor r14d, r14d
    lea rdi, [k_cur]
    xor eax, eax
    mov ecx, 10
    rep stosq
    lea rsi, [r13 + 11]
    lea rdi, [.tdapp]
    call k_tag
    je .cyes
    lea rdi, [.tcapp]
    call k_tag
    jne .next
.cyes: mov r15d, 1
    jmp .next
.cend: call .commit
    xor r15d, r15d
    jmp .next
.dev: or r14d, 2
    jmp .next
.devx: and r14d, ~2
    jmp .next
.rel: or r14d, 4
    jmp .next
.relx: and r14d, ~4
    jmp .next
.desc: or r14d, 1
    jmp .next
.descit: or r14d, 8
    jmp .next
.descl: or r14d, 16
    jmp .next
.descx: and r14d, ~(1 | 8 | 16)
    jmp .next
.indesc: test r14d, 16          ; il primo paragrafo, in italiano a parte
    jnz .next
    lea rdi, [.tp]
    call k_tag
    jne .next
    test r14d, 8
    jnz .pit
    cmp word [k_cur + 28], 0
    jne .next
    call k_xmlval
    call k_putx
    mov [k_cur + 24], eax
    mov [k_cur + 28], cx
    jmp .next
.pit: cmp word [k_cur + 44], 0
    jne .next
    call k_xmlval
    call k_putx
    mov [k_cur + 40], eax
    mov [k_cur + 44], cx
    jmp .next
.pkg: cmp word [k_cur + 4], 0
    jne .next
    call k_xmlval
    call k_putx
    mov [k_cur], eax
    mov [k_cur + 4], cx
    jmp .next
.name: cmp word [k_cur + 12], 0
    jne .next
    call k_xmlval
    call k_putx
    mov [k_cur + 8], eax
    mov [k_cur + 12], cx
    jmp .next
.nameit: cmp word [k_cur + 36], 0
    jne .next
    call k_xmlval
    call k_putx
    mov [k_cur + 32], eax
    mov [k_cur + 36], cx
    jmp .next
.sum: cmp word [k_cur + 20], 0
    jne .next
    call k_xmlval
    call k_putx
    mov [k_cur + 16], eax
    mov [k_cur + 20], cx
    jmp .next
.sumit: cmp word [k_cur + 52], 0
    jne .next
    call k_xmlval
    call k_putx
    mov [k_cur + 48], eax
    mov [k_cur + 52], cx
    jmp .next
.icon: cmp word [k_cur + 60], 0 ; il file dell'icona (64x64)
    jne .next
    call k_xmlval
    test ecx, ecx
    jz .next
    call k_putx
    mov [k_cur + 56], eax
    mov [k_cur + 60], cx
    jmp .next
.cat: call k_xmlval
    lea rdi, [k_cattab]
.cm: movzx edx, byte [rdi]
    test edx, edx
    jz .next
    cmp edx, ecx
    jne .cn
    push rsi
    push rdi
    push rcx
    inc rdi
    repe cmpsb
    pop rcx
    pop rdi
    pop rsi
    jne .cn
    movzx eax, byte [rdi + rdx + 1]
    bts dword [k_cur + 64], eax
    jmp .next
.cn: lea rdi, [rdi + rdx + 2]
    jmp .cm
.next: pop r12
    pop rbx
    inc rbx
    jmp .line
.end: pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; .commit: k_cur -> una applicazione (se ha un pacchetto)
.commit:
    cmp word [k_cur + 4], 0
    je .cr
    mov eax, [k_ncapps]
    cmp eax, K_MAXAPP
    jae .cr
    inc dword [k_ncapps]
    lea rdx, [k_icn]            ; il file dell'icona a parte
    mov ecx, [k_cur + 56]
    mov [rdx + rax * 8], ecx
    movzx ecx, word [k_cur + 60]
    mov [rdx + rax * 8 + 4], ecx
    imul rax, rax, K_ASZ
    add rax, [k_capps]
    mov ecx, [k_cur]
    mov [rax + KA_PKG], ecx
    mov cx, [k_cur + 4]
    mov [rax + KA_PLEN], cx
    mov ecx, [k_cur + 64]
    mov [rax + KA_CATS], cx
    mov ecx, [k_cur + 8]        ; nome: italiano, se c'e'
    mov dx, [k_cur + 12]
    cmp word [k_cur + 36], 0
    je .c1
    mov ecx, [k_cur + 32]
    mov dx, [k_cur + 36]
.c1: test dx, dx                ; senza nome: quello del pacchetto
    jnz .c1b
    mov ecx, [k_cur]
    mov dx, [k_cur + 4]
.c1b: mov [rax + KA_NAME], ecx
    mov [rax + KA_NLEN], dx
    mov ecx, [k_cur + 16]       ; riassunto
    mov dx, [k_cur + 20]
    cmp word [k_cur + 52], 0
    je .c2
    mov ecx, [k_cur + 48]
    mov dx, [k_cur + 52]
.c2: mov [rax + KA_SUM], ecx
    mov [rax + KA_SLEN], dx
    mov ecx, [k_cur + 24]       ; descrizione
    mov dx, [k_cur + 28]
    cmp word [k_cur + 44], 0
    je .c3
    mov ecx, [k_cur + 40]
    mov dx, [k_cur + 44]
.c3: mov [rax + KA_DESC], ecx
    mov [rax + KA_DSLEN], dx
    xor ecx, ecx                ; l'icona: da prendere dopo
    cmp word [k_cur + 60], 0
    je .c4
    inc ecx
.c4: mov [rax + KA_ICO], cx
    mov [rax + KA_REPO], bp     ; il repo
    mov ecx, [k_cur + 72]
    mov [rax + KA_DID], ecx
    mov cx, [k_cur + 76]
    mov [rax + KA_DIDLEN], cx
.cr: ret

.tcomp: db "<component ", 0
.tend:  db "</component>", 0
.tdev:  db "<developer>", 0          ; (non <developer_name>)
.tdev2: db "<developer ", 0
.tdevx: db "</developer>", 0
.trel:  db "<releases>", 0
.trelx: db "</releases>", 0
.tdescit: db "<description xml:lang=", 34, "it", 34, ">", 0
.tdescl: db "<description xml:lang=", 0
.tdesc: db "<description>", 0
.tdescx: db "</description>", 0
.tpkg:  db "<pkgname>", 0
.tname: db "<name>", 0
.tnameit: db "<name xml:lang=", 34, "it", 34, ">", 0
.tsum:  db "<summary>", 0
.tsumit: db "<summary xml:lang=", 34, "it", 34, ">", 0
.ticon: db "<icon type=", 34, "cached", 34, 0
.tcat:  db "<category>", 0
.tlaunch: db "<launchable type=", 34, "desktop-id", 34, ">", 0
.tp:    db "<p>", 0
.tdapp: db "type=", 34, "desktop-application", 34, 0
.tcapp: db "type=", 34, "console-application", 34, 0

; k_catwrite: il file del catalogo (prima ".nuovo", poi al suo posto)
k_catwrite:
    push rbx
    sub rsp, 16
    lea rdi, [s_kcatnew]
    mov esi, 0x241              ; O_WRONLY | O_CREAT | O_TRUNC
    mov edx, 0o644
    mov eax, 2
    syscall
    test eax, eax
    js .r
    mov ebx, eax
    mov dword [rsp], 'BOT2'
    mov eax, [k_ncapps]
    mov [rsp + 4], eax
    mov rax, [k_pooln]
    mov [rsp + 8], eax
    mov dword [rsp + 12], 0
    mov rsi, rsp
    mov edx, 16
    call .wr
    mov rsi, [k_capps]
    mov eax, [k_ncapps]
    imul rdx, rax, K_ASZ
    call .wr
    mov rsi, [k_pool]
    mov rdx, [k_pooln]
    call .wr
    mov rsi, [k_cico]
    mov eax, [k_ncapps]
    imul rdx, rax, K_ICON
    call .wr
    mov edi, ebx
    mov eax, 3
    syscall
    lea rdi, [s_kcatnew]
    lea rsi, [s_kcat]
    mov eax, 82                 ; rename
    syscall
.r: add rsp, 16
    pop rbx
    ret
.wr: test rdx, rdx              ; rsi, rdx: tutto, anche a pezzi
    jz .wd
    mov edi, ebx
    mov eax, 1
    syscall
    test rax, rax
    jle .wd
    add rsi, rax
    sub rdx, rax
    jmp .wr
.wd: ret

; k_deskapp: l'ultima applicazione aggiunta da un file .desktop (path) -> la sua
; icona nel catalogo: quella col nome dello stesso .desktop, se no quella del
; pacchetto che si chiama come il comando
k_deskapp:
    cmp dword [k_ncapps], 0
    je .ret
    mov eax, [napps]
    test eax, eax
    jz .ret
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    dec eax
    shl rax, 5
    lea rbx, [apps]
    add rbx, rax                ; l'applicazione
    lea rsi, [path]             ; il nome del .desktop
    mov r12, rsi
.b: lodsb
    test al, al
    jz .bd
    cmp al, '/'
    jne .b
    mov r12, rsi
    jmp .b
.bd: mov rdi, r12
    call strlen
    mov r13d, eax
    mov eax, [rbx + 4]          ; il comando: la prima parola, senza cartella
    lea rsi, [apool + rax]
    mov r14, rsi
.c: lodsb
    test al, al
    jz .cd
    cmp al, ' '
    je .cd
    cmp al, '/'
    jne .c
    mov r14, rsi
    jmp .c
.cd: lea r15, [rsi - 1]
    sub r15, r14                ; sua lunghezza
    xor ebp, ebp                ; trovata per il pacchetto (+ 1)
    xor ecx, ecx
.a: cmp ecx, [k_ncapps]
    jae .end
    imul rax, rcx, K_ASZ
    add rax, [k_capps]
    movzx edx, word [rax + KA_DIDLEN]
    cmp edx, r13d
    jne .p
    mov esi, [rax + KA_DID]
    add rsi, [k_cstr]
    mov rdi, r12
    push rcx
    mov ecx, edx
    repe cmpsb
    pop rcx
    jne .p
    lea ebp, [rcx + 1]          ; lo stesso .desktop: questa
    jmp .end
.p: test ebp, ebp
    jnz .n
    movzx edx, word [rax + KA_PLEN]
    cmp edx, r15d
    jne .n
    test edx, edx
    jz .n
    mov esi, [rax + KA_PKG]
    add rsi, [k_cstr]
    mov rdi, r14
    push rcx
    mov ecx, edx
    repe cmpsb
    pop rcx
    jne .n
    lea ebp, [rcx + 1]
.n: inc ecx
    jmp .a
.end: mov [rbx + 16], ebp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
.ret: ret

; ================================================================ icone locali
; Per le applicazioni senza icona nel catalogo: il PNG dei temi
; (/usr/share/icons/hicolor/NxN/apps, /usr/share/pixmaps), decodificato da girino
; una volta sola e tenuto ridotto in /var/cache/bottega/locali/<nome> (K_IS x K_IS
; ARGB, rifatto se il PNG e' piu' nuovo).

; k_girsel: quale girino decodifica le immagini
k_girsel:
    lea rax, [s_kgir1]
    mov [k_girp], rax
    lea rdi, [s_kgir1]
    xor esi, esi
    mov eax, 21                 ; access
    syscall
    test eax, eax
    jz .r
    lea rax, [s_kgir2]
    mov [k_girp], rax
.r: ret

; k_licinit: la memoria (pigra) la prima volta
k_licinit:
    cmp qword [k_lic], 0
    jne .r
    mov rsi, K_MAXLIC * K_ICON
    call k_mmap
    mov [k_lic], rax
    mov rsi, K_MAXPK * 4
    call k_mmap
    mov [k_lslot], rax
    cmp qword [k_buf], 0
    jne .g
    mov rsi, K_BUFSZ
    call k_mmap
    mov [k_buf], rax
.g: call k_girsel
.r: ret

; k_licreset: via le icone locali in memoria (le voci sono cambiate)
k_licreset:
    mov dword [k_licn], 0
    mov rdi, [k_lslot]
    test rdi, rdi
    jz .r
    xor eax, eax
    mov ecx, K_MAXPK
    rep stosd
.r: ret

; k_licptr: eax = icona locale + 1 -> rdx = i suoi punti (0 se nessuna)
k_licptr:
    xor edx, edx
    test eax, eax
    jz .r
    dec eax
    imul rdx, rax, K_ICON
    add rdx, [k_lic]
.r: ret

; k_licget: k_lpng = PNG, k_lkey = nome -> eax = icona locale + 1 (0 se non va)
k_licget:
    push rbx
    call k_licinit
    mov eax, [k_licn]
    cmp eax, K_MAXLIC
    jae .no
    imul rbx, rax, K_ICON
    add rbx, [k_lic]            ; il posto
    lea rdi, [k_lpng]
    lea rsi, [k_lstat]
    mov eax, 4                  ; stat
    syscall
    test eax, eax
    js .no
    call .cpath
    lea rdi, [k_path]           ; gia' ridotta, e non piu' vecchia del PNG?
    lea rsi, [k_lstat2]
    mov eax, 4
    syscall
    test eax, eax
    js .make
    cmp qword [k_lstat2 + 48], K_ICON
    jne .make
    mov rax, [k_lstat2 + 88]    ; st_mtime
    cmp rax, [k_lstat + 88]
    jl .make
    lea rdi, [k_path]
    xor esi, esi
    mov eax, 2
    syscall
    test eax, eax
    js .make
    push rax
    mov edi, eax
    mov rsi, rbx
    mov edx, K_ICON
    xor eax, eax
    syscall
    pop rdi
    push rax
    mov eax, 3
    syscall
    pop rax
    cmp rax, K_ICON
    je .ok
.make: lea rdi, [k_path]        ; da decodificare
    lea rsi, [k_lpng]
    call k_cpy
    mov rdi, rbx
    call k_geticon
    test eax, eax
    jz .no
    lea rdi, [s_kcdir]          ; e da tenere (se si puo')
    mov esi, 0o755
    mov eax, 83                 ; mkdir
    syscall
    lea rdi, [s_kldir]
    mov esi, 0o755
    mov eax, 83
    syscall
    call .cpath
    lea rdi, [k_path]
    mov esi, 0x241              ; O_WRONLY | O_CREAT | O_TRUNC
    mov edx, 0o644
    mov eax, 2
    syscall
    test eax, eax
    js .ok
    push rax
    mov edi, eax
    mov rsi, rbx
    mov edx, K_ICON
    mov eax, 1
    syscall
    pop rdi
    mov eax, 3
    syscall
.ok: inc dword [k_licn]
    mov eax, [k_licn]
    jmp .r
.no: xor eax, eax
.r: pop rbx
    ret
.cpath: lea rdi, [k_path]       ; k_path = /var/cache/bottega/locali/<nome>
    lea rsi, [s_klocp]
    call k_cpy
    lea rsi, [k_lkey]
    jmp k_cpy

; k_setkey: rsi = nome o percorso di un PNG -> k_lkey = il nome, senza cartella
; ne' ".png" (e niente nomi strani)
k_setkey:
    mov rdx, rsi
.b: lodsb
    test al, al
    jz .bd
    cmp al, '/'
    jne .b
    mov rdx, rsi
    jmp .b
.bd: mov rsi, rdx
    lea rdi, [k_lkey]
    mov ecx, 200
.c: lodsb
    test al, al
    jz .e
    cmp al, '.'
    jne .s
    cmp dword [rsi], 'png'      ; ".png" e lo zero
    je .e
.s: stosb
    loop .c
.e: mov byte [rdi], 0
    cmp byte [k_lkey], 0
    je .no
    cmp byte [k_lkey], '.'
    je .no
    or eax, 1                   ; zf = 0: va bene
    ret
.no: xor eax, eax
    ret

; k_pkico: rbp = voce di bottega -> rdx = l'icona dei file del pacchetto installato (0)
k_pkico:
    xor edx, edx
    mov eax, [rbp + KE_IPATH]
    test eax, eax
    jz .r
    push rbx
    call k_licinit
    mov rbx, rbp                ; numero della voce
    sub rbx, [k_pk]
    shr rbx, 6
    mov rcx, [k_lslot]
    mov eax, [rcx + rbx * 4]
    cmp eax, -1
    je .none
    test eax, eax
    jnz .have
    mov esi, [rbp + KE_IPATH]   ; la prima volta: il PNG, ridotto
    add rsi, [k_pool]
    lea rdi, [k_lpng]
    push rsi
    call k_cpy
    pop rsi
    call k_setkey
    jz .fail
    call k_licget
    test eax, eax
    jz .fail
    mov rcx, [k_lslot]
    mov [rcx + rbx * 4], eax
.have: call k_licptr
    pop rbx
.r: ret
.fail: mov rcx, [k_lslot]
    mov dword [rcx + rbx * 4], -1
.none: xor edx, edx
    pop rbx
    ret

; k_deskloc: l'ultima applicazione aggiunta da un .desktop, senza icona del
; catalogo -> l'icona del suo Icon= nei temi (apps +20)
k_deskloc:
    mov eax, [napps]
    test eax, eax
    jz .ret
    push rbx
    dec eax
    shl rax, 5
    lea rbx, [apps]
    add rbx, rax
    mov dword [rbx + 20], 0
    cmp dword [rbx + 16], 0
    jne .r
    mov rsi, [k_dicon]
    test rsi, rsi
    jz .r
    cmp byte [rsi], 0
    je .r
    cmp byte [rsi], '/'         ; un percorso: quel file
    jne .name
    lea rdi, [k_lpng]
    push rsi
    call k_cpy
    pop rsi
    call k_setkey
    jz .r
    jmp .get
.name: call k_setkey            ; un nome: il primo PNG nelle cartelle dei temi
    jz .r
    push r12
    lea r12, [k_hidirs]
.d: mov rsi, [r12]
    test rsi, rsi
    jz .nf
    lea rdi, [k_lpng]
    call k_cpy
    lea rsi, [k_lkey]
    call k_cpy
    lea rsi, [s_kdpng]
    call k_cpy
    lea rdi, [k_lpng]
    lea rsi, [k_lstat]
    mov eax, 4
    syscall
    test eax, eax
    jz .found
    add r12, 8
    jmp .d
.nf: pop r12
    jmp .r
.found: pop r12
.get: call k_licget
    mov [rbx + 20], eax
.r: pop rbx
.ret: ret

; k_appico: rdx = applicazione della griglia -> rdx = la sua icona (catalogo o
; temi), 0 se non ne ha
k_appico:
    push rbx
    mov rbx, rdx
    mov eax, [rbx + 16]
    call k_catico
    test rdx, rdx
    jnz .r
    mov eax, [rbx + 20]
    call k_licptr
.r: pop rbx
    ret

; k_extra: rbx = l'ultimo argomento di apk (il nome, in k_path) -> dopo di lui
; il pacchetto da aggiungere, se il nome comincia come uno di k_extras (e non e'
; gia' quello)
k_extra:
    lea rdx, [k_extras]
.e: cmp byte [rdx], 0
    je .r
    lea rsi, [k_path]           ; il prefisso?
    mov rdi, rdx
.c: mov al, [rdi]
    test al, al
    jz .pre
    cmp al, [rsi]
    jne .nx
    inc rdi
    inc rsi
    jmp .c
.pre: inc rdi                   ; rdi = il pacchetto da aggiungere
    push rdi
    lea rsi, [k_path]
    call strcmp
    pop rdi
    jz .r                       ; e' proprio lui
    mov [rbx + 8], rdi
    mov qword [rbx + 16], 0
.r: ret
.nx: mov rdi, rdx               ; la prossima coppia
    xor eax, eax
    mov rcx, -1
    repne scasb
    repne scasb
    mov rdx, rdi
    jmp .e
