; ================================================================ bottega
; bottega: i programmi di Alpine da installare, togliere, aggiornare (stagno
; lanciato col nome "bottega"). Niente demoni ne' database propri:
;   - l'elenco e' quello di apk: gli indici in /var/cache/apk (APKINDEX.*.tar.gz,
;     aperti con "tar -xzOf"), i pacchetti installati in /lib/apk/db/installed
;   - installa, toglie, aggiorna e scarica gli indici apk stesso (dipendenze,
;     firme): bottega lo lancia e ne mostra le righe mentre lavora
;   - ~26 000 pacchetti: una voce di 48 byte e i soli campi che servono; la
;     ricerca scorre tutto a ogni tasto (pochi ms), prima nei nomi
; Schede: Applicazioni (forniscono comandi, niente -doc/-dev...), Tutti,
; Installati, Aggiornamenti. Tasti: scrivere cerca, Tab cambia scheda, Invio
; installa/toglie/aggiorna (con conferma), F5 scarica gli indici, Esc.

K_ROWH  equ 44
K_MAXPK equ 65536
K_ESZ   equ 48
K_POOL  equ 32 << 20
K_BUFSZ equ 48 << 20
K_HSZ   equ 131072              ; posti della tabella dei nomi (potenza di 2)
K_BTNW  equ 92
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
C_UPD   equ 0x1C71D8

section .rodata
s_bottega: db "bottega", 0
s_btitle:  db "Bottega", 0
bn_shop:   db "Bottega", 0
s_kcache:  db "/var/cache/apk", 0
s_kcache2: db "/var/cache/apk/", 0
s_kinst:   db "/lib/apk/db/installed", 0
s_ktar:    db "/bin/tar", 0
s_ktarn:   db "tar", 0
s_kxz:     db "-xzOf", 0
s_kidx:    db "APKINDEX", 0
s_kpfx:    db "APKINDEX.", 0
s_ksfx:    db ".tar.gz", 0
s_kapk:    db "/sbin/apk", 0
s_kapkn:   db "apk", 0
s_kadd:    db "add", 0
s_kdel:    db "del", 0
s_kupg:    db "-u", 0
s_kupd:    db "update", 0
s_knop:    db "--no-progress", 0
s_kcmd:    db "cmd:", 0
k_tabs:    dq s_kt0, s_kt1, s_kt2, s_kt3
s_kt0:     db "Applicazioni", 0
s_kt1:     db "Tutti", 0
s_kt2:     db "Installati", 0
s_kt3:     db "Aggiornamenti", 0
s_kph:     db "Cerca", 0
s_kinsta:  db "Installa", 0
s_krem:    db "Rimuovi", 0
s_kupda:   db "Aggiorna", 0
s_kwork:   db "In corso", 0
s_kq_add:  db "Installare ", 0
s_kq_del:  db "Rimuovere ", 0
s_kq_upg:  db "Aggiornare ", 0
s_kq_end:  db "?   Invio si', Esc no", 0
s_kdo_add: db "Installo ", 0
s_kdo_del: db "Rimuovo ", 0
s_kdo_upg: db "Aggiorno ", 0
s_kdo_idx: db "Scarico gli indici dei pacchetti...", 0
s_kok:     db "Fatto: ", 0
s_kfail:   db "apk ha finito con l'errore ", 0
s_kbusy:   db "Attendere: apk e' gia' al lavoro", 0
s_knoidx:  db "Nessun indice dei pacchetti: F5 lo scarica", 0
s_kpkgs:   db " pacchetti", 0
s_kpkg1:   db " pacchetto", 0
s_kinsto:  db "installato ", 0
s_kdot:    db "   -   ", 0
s_kkeys:   db "Invio installa/rimuove   Tab scheda   F5 indici", 0
s_kload:   db "Leggo l'elenco dei pacchetti...", 0
; suffissi dei pacchetti accessori (nascosti tra le applicazioni)
k_aux:     db 4, "-doc", 4, "-dev", 4, "-dbg", 5, "-lang", 7, "-openrc", 5, "-libs"
           db 7, "-static", 4, "-pyc", 11, "-completion", 6, "-tests", 4, "-lib", 0

section .bss
kmode:     resb 1
k_tab:     resb 1
k_busy:    resb 1
k_ask:     resb 1
k_act:     resb 1
alignb 8
k_pk:      resq 1               ; voci
k_pool:    resq 1               ; i testi delle voci
k_pooln:   resq 1
k_hash:    resq 1               ; nome -> voce + 1
k_sorted:  resq 1               ; voci in ordine di nome
k_res:     resq 1               ; quelle mostrate
k_buf:     resq 1               ; l'uscita di tar, il file dei pacchetti installati
k_bufn:    resq 1
k_npk:     resd 1
k_pid:     resd 1
k_fd:      resd 1
k_target:  resd 1
k_status:  resd 1
k_lnn:     resd 1
k_qn:      resd 1
k_cnt:     resd 4               ; voci per scheda
k_tabx:    resd 5               ; dove cominciano le schede (e dove finisce l'ultima)
k_inst:    resb 1               ; k_parse: 1 = file dei pacchetti installati
k_hcmd:    resb 1
alignb 8
k_tmp:     resb K_ESZ
k_line:    resb 256             ; l'ultima riga di apk
k_q:       resb 256             ; la ricerca, in minuscolo
k_argv:    resq 8
k_path:    resb 300
k_rd:      resb 4096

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
    call k_commit               ; riga vuota: fine della voce
    lea rdi, [k_tmp]
    xor eax, eax
    mov ecx, K_ESZ / 8
    rep stosq
    mov byte [k_hcmd], 0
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
.desc: cmp byte [k_inst], 0     ; dei pacchetti installati bastano nome e versione
    jne .line
    mov [k_tmp + KE_DLEN], cx
    call k_put
    mov [k_tmp + KE_DESC], eax
    jmp .line
.url: cmp byte [k_inst], 0
    jne .line
    mov [k_tmp + KE_ULEN], cx
    call k_put
    mov [k_tmp + KE_URL], eax
    jmp .line
.lic: cmp byte [k_inst], 0
    jne .line
    mov [k_tmp + KE_LLEN], cx
    call k_put
    mov [k_tmp + KE_LIC], eax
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
.end: call k_commit
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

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

; k_tar: k_path = un APKINDEX.*.tar.gz -> il suo APKINDEX in k_buf (tar -xzOf)
k_tar:
    push rbx
    push r12
    sub rsp, 16
    mov rdi, rsp
    xor esi, esi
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
    mov edi, [rsp]
    mov eax, 3
    syscall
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
    xor esi, esi
    xor edx, edx
    xor r10d, r10d
    mov eax, 61
    syscall
    jmp .r
.cl: mov edi, [rsp]
    mov eax, 3
    syscall
    mov edi, [rsp + 4]
    mov eax, 3
    syscall
.r: add rsp, 16
    pop r12
    pop rbx
    ret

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

; k_load: tutto da capo: gli indici, poi i pacchetti installati, poi l'ordine
k_load:
    push rbx
    push r12
    push r13
    mov dword [k_npk], 0
    mov qword [k_pooln], 0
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
.c1: lodsb
    test al, al
    jz .c2
    stosb
    jmp .c1
.c2: pop rsi
.c3: lodsb
    stosb
    test al, al
    jnz .c3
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
.marks: call k_marks
    call k_sort
    pop r13
    pop r12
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
    inc ebx
    jmp .c
.rd: mov ebx, [k_npk]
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
    movzx edx, word [rax + KE_FLAGS]
    inc dword [k_cnt + KT_ALL * 4]
    test edx, KF_AUX
    jnz .a
    test edx, KF_CMD
    jz .a
    inc dword [k_cnt + KT_APPS * 4]
.a: test edx, KF_INST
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

section .rodata
k_gaps: dd 23592, 10484, 4660, 2071, 920, 409, 182, 77, 33, 13, 5, 1, 0
section .text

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

; k_intab: rax = voce -> zf = 0 se appartiene alla scheda
k_intab:
    movzx edx, word [rax + KE_FLAGS]
    movzx ecx, byte [k_tab]
    cmp ecx, KT_ALL
    je .yes
    cmp ecx, KT_INST
    je .inst
    cmp ecx, KT_UPD
    je .upd
    test edx, KF_AUX
    jnz .no
    test edx, KF_CMD
    ret
.inst: test edx, KF_INST
    ret
.upd: test edx, KF_UPD
    ret
.yes: or edx, 1
    ret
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
.q2: xor r13d, r13d             ; risultati
    xor r14d, r14d              ; passata: 0 nomi, 1 descrizioni
.pass: xor ebx, ebx
.l: cmp ebx, [k_npk]
    jae .pe
    mov rax, [k_sorted]
    mov r12d, [rax + rbx * 4]
    mov eax, r12d
    call k_ent
    push rax
    call k_intab
    pop rax
    jz .n
    push rax
    mov esi, [rax + KE_NAME]
    add rsi, [k_pool]
    movzx ecx, word [rax + KE_NLEN]
    call k_has
    pop rax
    jnz .nm
    test r14d, r14d             ; nessuna corrispondenza nel nome
    jz .n
    cmp dword [k_qn], 0
    je .n
    mov esi, [rax + KE_DESC]
    add rsi, [k_pool]
    movzx ecx, word [rax + KE_DLEN]
    call k_has
    jz .n
    jmp .add
.nm: test r14d, r14d            ; col nome: solo nella prima passata
    jnz .n
.add: mov rax, [k_res]
    mov [rax + r13 * 4], r12d
    inc r13d
.n: inc ebx
    jmp .l
.pe: inc r14d
    cmp r14d, 2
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

; k_init: la prima vista: titolo, elenco, la scheda delle applicazioni
k_init:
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
    mov rsi, K_BUFSZ
    call k_mmap
    mov [k_buf], rax
    mov edi, TOP
    mov esi, 2
    call w_req
    lea rsi, [s_btitle]
    call w_str
    call w_end
    mov dword [k_fd], -1
    call k_load
    cmp dword [k_npk], 0
    jne .ok
    call sb_reset
    lea rsi, [s_knoidx]
    call sb_str
    mov dword [msgcol], C_TEXT
    call set_msg
.ok: jmp k_refilter

; ---------------------------------------------------------------- disegno
; k_header: le schede e il campo di ricerca
k_header:
    push rbx
    push r12
    push r13
    mov eax, [winw]
    FILL 0, 0, eax, HB, C_HDR
    mov r12d, 8                 ; x della scheda
    xor ebx, ebx
.t: cmp ebx, 4
    jae .search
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
    push r8
    call textz
    pop r8
    cmp ebx, KT_UPD
    jne .nx
    mov ecx, [k_cnt + KT_UPD * 4]
    test ecx, ecx
    jz .nx
    lea edi, [rax + 6]          ; il numero in un tondo blu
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
.search: mov [k_tabx + 16], r12d
    add r12d, 8                 ; il campo di ricerca nel resto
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

; k_row: edi = riga sullo schermo
k_row:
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
.bg: xor edi, edi
    mov esi, r13d
    mov edx, [winw]
    mov ecx, K_ROWH
    call fill
    cmp ebx, [nitems]
    jae .r
    mov rax, [k_res]
    mov r15d, [rax + rbx * 4]
    mov eax, r15d
    call k_ent
    mov rbp, rax
    mov esi, [rbp + KE_NAME]    ; la tessera: un colore dal nome, l'iniziale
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
    lea esi, [r13 + 6]
    FILL 10, esi, 32, 32, r8d
    mov esi, [rbp + KE_NAME]
    add rsi, [k_pool]
    movzx edx, byte [rsi]
    lea eax, [rdx - 'a']
    cmp eax, 26
    jae .up
    sub edx, 32
.up: lea esi, [r13 + 6]
    mov edi, 18
    mov ecx, 0xFFFFFF
    call glyph2x
    mov edx, [rbp + KE_NAME]    ; il nome
    add rdx, [k_pool]
    movzx ecx, word [rbp + KE_NLEN]
    mov edi, 52
    lea esi, [r13 + 5]
    mov r8d, r12d
    mov r9d, [winw]
    sub r9d, 52 + K_BTNW + 140
    xor r10d, r10d
    call draw_fit
    lea edi, [rax + 10]         ; la versione, in grigio
    movzx ecx, word [rbp + KE_VLEN]
    test ecx, ecx
    jz .ds
    mov edx, [rbp + KE_VER]
    add rdx, [k_pool]
    lea esi, [r13 + 5]
    mov r8d, r14d
    mov r9d, 130
    xor r10d, r10d
    call draw_fit
.ds: mov edx, [rbp + KE_DESC]   ; la descrizione sotto
    add rdx, [k_pool]
    movzx ecx, word [rbp + KE_DLEN]
    mov edi, 52
    lea esi, [r13 + 23]
    mov r8d, r14d
    mov r9d, [winw]
    sub r9d, 52 + K_BTNW + 24
    xor r10d, r10d
    call draw_fit
    mov edi, [winw]             ; il pulsante
    sub edi, K_BTNW + 12
    lea esi, [r13 + 10]
    movzx eax, word [rbp + KE_FLAGS]
    lea rdx, [s_kinsta]
    mov r8d, C_BTN
    mov r12d, 0xFFFFFF
    cmp byte [k_busy], 0
    je .b0
    cmp r15d, [k_target]
    jne .b0
    lea rdx, [s_kwork]
    mov r8d, 0x9AA49C
    jmp .bd
.b0: test eax, KF_UPD
    jz .b1
    lea rdx, [s_kupda]
    mov r8d, C_UPD
    jmp .bd
.b1: test eax, KF_INST
    jz .bd
    lea rdx, [s_krem]
    mov r8d, 0xD5DCD7
    mov r12d, C_TEXT
.bd: push rdx
    push rdi
    push rsi
    FILL edi, esi, K_BTNW, 24, r8d
    pop rsi
    pop rdi
    pop rdx
    push rdi
    push rsi
    mov rdi, rdx
    call strlen
    mov ecx, eax
    pop rsi
    pop rdi
    add esi, 4
    mov r8d, r12d
    mov r9d, K_BTNW
    mov r10d, 1
    call draw_fit
.r: pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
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
    call sb_reset               ; il pacchetto scelto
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
    jz .url
    lea rsi, [s_kdot]
    call sb_str
    mov rax, [rsp]
    mov esi, [rax + KE_LIC]
    add rsi, [k_pool]
    movzx ecx, word [rax + KE_LLEN]
    call sb_mem
.url: mov rax, [rsp]
    movzx ecx, word [rax + KE_ULEN]
    test ecx, ecx
    jz .done
    lea rsi, [s_kdot]
    call sb_str
    mov rax, [rsp]
    mov esi, [rax + KE_URL]
    add rsi, [k_pool]
    movzx ecx, word [rax + KE_ULEN]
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
    lea rsi, [s_kq_add]
    cmp byte [k_ask], KA_ADD
    je .a1
    lea rsi, [s_kq_del]
    cmp byte [k_ask], KA_DEL
    je .a1
    lea rsi, [s_kq_upg]
.a1: call sb_str
    mov eax, [k_target]
    call k_ent
    mov esi, [rax + KE_NAME]
    add rsi, [k_pool]
    movzx ecx, word [rax + KE_NLEN]
    call sb_mem
    lea rsi, [s_kq_end]
    call sb_str
    mov r8d, C_TEXT
    jmp .txt
.msg: mov edi, 8
    mov esi, ebx
    lea rdx, [msgbuf]
    mov ecx, [msgn]
    mov r8d, [msgcol]
    mov r9d, [winw]
    sub r9d, 16
    xor r10d, r10d
    call draw_fit
    jmp .r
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
.k0: test dword [mods], 4       ; Ctrl-Q, Ctrl-W: esce
    jz .k1
    lea rax, [keytab]
    cmp ebx, 128
    jae .r
    movzx eax, word [rax + rbx * 2]
    or eax, 32
    cmp eax, 'q'
    je .quit
    cmp eax, 'w'
    je .quit
    ret
.k1: cmp dword [msgn], 0        ; un tasto toglie il messaggio (se apk ha finito)
    je .k2
    cmp byte [k_busy], 0
    jne .k2
    mov dword [msgn], 0
    or dword [dirt], D_FTR
.k2: cmp ebx, 1                 ; Esc: via la ricerca, poi esce
    je .esc
    cmp ebx, 15                 ; Tab, Maiusc-Tab: le schede
    je .tab
    cmp ebx, 63                 ; F5: indici nuovi
    je .idx
    cmp ebx, 28
    je .ask
    cmp ebx, 96
    je .ask
    cmp ebx, 111                ; Canc: rimuovi
    je .ask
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
.idx: mov byte [k_act], KA_IDX
    jmp k_run
.ask: xor edi, edi              ; edi = 1: Canc (solo per togliere)
    cmp ebx, 111
    jne .ask1
    inc edi
.ask1: jmp k_asksel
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
    or dword [dirt], D_HDR
    jmp k_refilter

; k_click: tasto sinistro in (ptr_x, ptr_y)
k_click:
    mov eax, [ptr_y]
    cmp eax, HB
    jae .rows
    mov eax, [ptr_x]            ; una scheda?
    xor edi, edi
.t: cmp edi, 4
    jae .r
    cmp eax, [k_tabx + rdi * 4]
    jl .nt
    cmp eax, [k_tabx + rdi * 4 + 4]
    jl k_settab
.nt: inc edi
    jmp .t
.rows: mov ecx, [winh]
    sub ecx, FTR
    cmp eax, ecx
    jae .r
    sub eax, HB
    xor edx, edx
    mov ecx, K_ROWH
    div ecx
    push rdx                    ; y nella riga
    add eax, [top]
    cmp eax, [nitems]
    jae .pop
    cmp byte [k_ask], 0         ; cliccare altrove annulla la domanda
    je .s
    mov byte [k_ask], 0
    or dword [dirt], D_FTR
.s: mov edi, eax
    call set_sel
    pop rdx
    mov eax, [winw]             ; sul pulsante: come Invio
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
; k_asksel: Invio (o il pulsante) sul pacchetto scelto: si chiede conferma;
; edi = 1 per Canc (solo togliere)
k_asksel:
    cmp byte [k_busy], 0
    je .a
    call sb_reset
    lea rsi, [s_kbusy]
    call sb_str
    mov dword [msgcol], C_TEXT
    jmp set_msg
.a: call k_selent
    test rax, rax
    jz .r
    mov [k_target], edx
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

; k_do: risposta si' alla domanda
k_do:
    mov al, [k_ask]
    mov [k_act], al
    mov byte [k_ask], 0
    jmp k_run

; k_run: apk add|del|add -u nome, o apk update; la sua uscita in un tubo letto
; dal ciclo degli eventi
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
    lea rax, [s_kapkn]          ; argv
    mov [k_argv], rax
    lea rax, [s_knop]
    mov [k_argv + 8], rax
    lea rbx, [k_argv + 16]
    movzx eax, byte [k_act]
    cmp eax, KA_IDX
    jne .p
    lea rax, [s_kupd]
    mov [rbx], rax
    mov qword [rbx + 8], 0
    jmp .fork
.p: lea rcx, [s_kadd]
    cmp eax, KA_DEL
    jne .p1
    lea rcx, [s_kdel]
.p1: mov [rbx], rcx
    add rbx, 8
    cmp eax, KA_UPG
    jne .p2
    lea rcx, [s_kupg]
    mov [rbx], rcx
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
    lea rdi, [s_kapk]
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
    push rcx
    lea rdi, [k_line]
    mov edx, ecx
    cmp edx, 255
    jbe .cp
    mov edx, 255
.cp: mov ecx, edx
    rep movsb
    pop rcx
    lea rsi, [k_line]
    cmp ecx, 255
    jbe .cp2
    mov ecx, 255
.cp2: call sb_mem
    mov dword [msgcol], C_BTN
    jmp .after
.fail: lea rsi, [s_kfail]
    call sb_str
    mov eax, [k_status]
    shr eax, 8
    and eax, 0xFF
    call sb_num
    mov dword [msgcol], C_ERR
.after: call set_msg
    mov ebx, [sel]              ; l'elenco nuovo, con la stessa voce scelta
    cmp byte [k_act], KA_IDX
    jne .ri
    call k_load
    jmp .rf
.ri: call k_reinst
.rf: call k_refilter
    mov edi, ebx
    call set_sel
    or dword [dirt], D_ALL
.r: pop rbx
    ret
