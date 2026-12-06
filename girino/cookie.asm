; =============================================================================
;  Girino - cookie.asm: i cookie (RFC 6265)
;
;    cookie_set(rdi = testo di Set-Cookie, rsi = lunghezza, rdx = indirizzo della richiesta, ecx = 1 se da JS)
;    cookie_get(rdi = uscita, rsi = spazio, rdx = indirizzo, ecx = modo) -> rax = byte scritti ("a=1; b=2", con 0 finale)
;        modo: 1 da JavaScript (niente HttpOnly), 2 richiesta da un altro sito (niente SameSite=Strict),
;              4 richiesta da un altro sito non GET (niente SameSite=Strict ne' Lax)
;    nat_cookie([testo]) -> document.cookie: senza argomenti lo legge, con un argomento lo scrive
;    cookie_cross(rdi = indirizzo del documento che chiede, rsi = indirizzo richiesto) -> eax = 1 se altro sito
;
;  Il barattolo sta in memoria condivisa (mmap MAP_SHARED) creata dal processo principale prima dei
;  figli del precaricamento: i cookie arrivati a un figlio valgono per tutti. Un lucchetto (xchg) lo
;  protegge; se chi lo tiene e' stato ucciso, dopo un po' lo si prende lo stesso.
;  Attributi: Expires (tutte le forme di data di RFC 6265 5.1.1), Max-Age, Domain (mai un dominio di primo
;  livello o un suffisso pubblico noto), Path (predefinito: la cartella della richiesta), Secure (solo da
;  https), HttpOnly (invisibili e intoccabili da JS), SameSite (Strict/Lax; senza attributo come None, come
;  Firefox), prefissi __Secure- e __Host-. Nessuna memoria su disco: i cookie durano quanto Girino.
; =============================================================================
bits 64
default rel
%include "g.inc"
%include "js.inc"

extern cur_url, cs_of, str_new

CK_MAX      equ 320             ; cookie al massimo
CK_SLOT     equ 4672            ; byte per cookie
CK_DATA     equ 32              ; nome | valore | dominio | percorso
CK_NV       equ 4096            ; nome + valore al massimo
CK_DP       equ 255             ; dominio e percorso al massimo
JAR_HDR     equ 64              ; lucchetto (4) | . | contatore (8 a +8)
JAR_SIZE    equ JAR_HDR + CK_MAX * CK_SLOT
; un cookie
K_USED      equ 0               ; dword: 1 occupato
K_FLAGS     equ 4               ; dword: F_*
K_EXP       equ 8               ; scadenza (secondi dal 1970), 0 = fine della sessione
K_SEQ       equ 16              ; ordine di creazione (per buttare il piu' vecchio)
K_NLEN      equ 24              ; word ciascuno
K_VLEN      equ 26
K_DLEN      equ 28
K_PLEN      equ 30
F_SECURE    equ 1
F_HTTPONLY  equ 2
F_HOSTONLY  equ 4
F_STRICT    equ 8
F_LAX       equ 16

section .bss
jar:        resq 1
ck_now:     resq 1
ck_https:   resd 1
ck_hlen:    resd 1
ck_plen:    resd 1
ck_host:    resb 256
ck_path:    resb 1024
p_flags:    resd 1
p_hasmax:   resd 1
p_dlen:     resd 1
p_plen:     resd 1
p_exp:      resq 1
p_name:     resq 1
p_nlen:     resq 1
p_val:      resq 1
p_vlen:     resq 1
p_dom:      resb 256
p_path:     resb 256
ck_out:     resb 16384
dt_tok:     resd 6              ; data: ora, minuti, secondi, giorno, mese, anno

section .rodata
a_expires:  db "expires", 0
a_maxage:   db "max-age", 0
a_domain:   db "domain", 0
a_path:     db "path", 0
a_secure:   db "secure", 0
a_httponly: db "httponly", 0
a_samesite: db "samesite", 0
k_strict:   db "strict", 0
k_lax:      db "lax", 0
pre_secure: db "__Secure-"
pre_host:   db "__Host-"
months:     db "janfebmaraprmayjunjulaugsepoctnovdec"
sld_list:   db "co", 0, "com", 0, "org", 0, "net", 0, "gov", 0, "edu", 0, "ac", 0, "ne", 0, "or", 0, "go", 0, "gv", 0, 0

section .text
global cookie_set, cookie_get, cookie_init, nat_cookie, cookie_cross, parse_date

; cookie_init: crea il barattolo (una volta, nel processo principale)
cookie_init:
    cmp qword [jar], 0
    jne .r
    push rdi
    push rsi
    push rdx
    push rcx
    push r8
    push r9
    push r10
    push r11
    xor edi, edi
    mov esi, JAR_SIZE
    mov edx, 3                  ; PROT_READ | PROT_WRITE
    mov r10d, 0x21              ; MAP_SHARED | MAP_ANONYMOUS
    mov r8, -1
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    ja .no
    mov [jar], rax
.no:
    pop r11
    pop r10
    pop r9
    pop r8
    pop rcx
    pop rdx
    pop rsi
    pop rdi
.r: ret

ck_lock:
    push rcx
    push r11
    mov ecx, 200000
.l: mov rax, [jar]
    mov edx, 1
    xchg edx, [rax]
    test edx, edx
    jz .ok
    push rcx
    SYS 24                      ; sched_yield
    pop rcx
    dec ecx
    jnz .l                      ; lucchetto abbandonato (figlio ucciso): lo si prende
.ok:
    pop r11
    pop rcx
    ret
ck_unlock:
    mov rax, [jar]
    mov dword [rax], 0
    ret

; tolower di al
%macro LOWER 1
    cmp %1, 'A'
    jb %%n
    cmp %1, 'Z'
    ja %%n
    or %1, 0x20
%%n:
%endmacro

; url_split: rdi = indirizzo http(s) -> ck_host (minuscolo), ck_path (senza ?query e #), ck_https; CF se no
url_split:
    mov eax, [rdi]
    or eax, 0x20202020
    cmp eax, 'http'
    jne .bad
    mov dword [ck_https], 0
    add rdi, 4
    mov al, [rdi]
    or al, 0x20
    cmp al, 's'
    jne .h
    mov dword [ck_https], 1
    inc rdi
.h:
    cmp byte [rdi], ':'
    jne .bad
    cmp word [rdi + 1], '//'
    jne .bad
    add rdi, 3
    lea rsi, [ck_host]
    xor ecx, ecx
.hl:
    mov al, [rdi]
    test al, al
    jz .he
    cmp al, '/'
    je .he
    cmp al, ':'
    je .port
    cmp al, '?'
    je .he
    cmp al, '#'
    je .he
    cmp al, '@'                 ; credenziali: si ricomincia dopo
    je .user
    cmp ecx, 254
    jae .bad
    LOWER al
    mov [rsi + rcx], al
    inc ecx
    inc rdi
    jmp .hl
.user:
    xor ecx, ecx
    inc rdi
    jmp .hl
.port:
    inc rdi
    mov al, [rdi]
    test al, al
    jz .he
    cmp al, '/'
    je .he
    cmp al, '?'
    je .he
    cmp al, '#'
    je .he
    jmp .port
.he:
    test ecx, ecx
    jz .bad
    cmp byte [rsi + rcx - 1], '.'  ; "esempio.it." = "esempio.it"
    jne .hz
    dec ecx
.hz:
    mov byte [rsi + rcx], 0
    mov [ck_hlen], ecx
    lea rsi, [ck_path]
    xor ecx, ecx
    cmp byte [rdi], '/'
    je .pl
    mov byte [rsi], '/'
    inc ecx
    jmp .pe
.pl:
    mov al, [rdi]
    test al, al
    jz .pe
    cmp al, '?'
    je .pe
    cmp al, '#'
    je .pe
    cmp ecx, 1020
    jae .pe
    mov [rsi + rcx], al
    inc ecx
    inc rdi
    jmp .pl
.pe:
    mov byte [rsi + rcx], 0
    mov [ck_plen], ecx
    clc
    ret
.bad:
    stc
    ret

; now: ck_now = time(NULL)
now:
    push rcx
    push r11
    xor edi, edi
    SYS 201
    mov [ck_now], rax
    pop r11
    pop rcx
    ret

; ieq: rdi = testo (rcx byte), rsi = parola minuscola (C) -> ZF se uguali senza maiuscole
ieq:
    push rdx
    xor edx, edx
.l: mov al, [rsi + rdx]
    test al, al
    jz .end
    cmp rdx, rcx
    jae .ne
    mov ah, [rdi + rdx]
    LOWER ah
    cmp ah, al
    jne .ne
    inc rdx
    jmp .l
.end:
    cmp rdx, rcx
    pop rdx
    ret
.ne:
    or edx, 1                   ; ZF = 0
    pop rdx
    ret

; is_ip: rsi = nome (C) -> eax = 1 se e' un indirizzo numerico (solo cifre e punti)
is_ip:
    xor eax, eax
.l: mov dl, [rsi]
    test dl, dl
    jz .y
    inc rsi
    cmp dl, '.'
    je .l
    cmp dl, '0'
    jb .n
    cmp dl, '9'
    ja .n
    jmp .l
.y: mov eax, 1
.n: ret

; public_suffix: rsi = dominio (C, minuscolo), ecx = lunghezza -> eax = 1 se e' un suffisso pubblico
; (approssimato: una sola etichetta, oppure "co.uk", "com.br", "ac.jp"...: seconda etichetta comune
; davanti a un dominio nazionale di 2 lettere)
public_suffix:
    push rbx
    push r12
    xor edx, edx                ; punti
    xor ebx, ebx
    mov r8, -1                  ; posizione dell'ultimo punto
.c: cmp ebx, ecx
    jae .cd
    cmp byte [rsi + rbx], '.'
    jne .cn
    inc edx
    mov r8, rbx
.cn:
    inc ebx
    jmp .c
.cd:
    mov eax, 1
    test edx, edx
    jz .out                     ; "com", "it"
    xor eax, eax
    cmp edx, 1
    jne .out
    mov r9d, ecx                ; "xx.yy": yy di 2 lettere e xx nell'elenco?
    sub r9, r8
    cmp r9, 3
    jne .out
    lea r12, [sld_list]
.s: cmp byte [r12], 0
    je .out
    xor ebx, ebx
.sc:
    mov al, [r12 + rbx]
    test al, al
    jz .se
    cmp rbx, r8
    jae .sn
    cmp al, [rsi + rbx]
    jne .sn
    inc ebx
    jmp .sc
.se:
    cmp rbx, r8
    jne .sn
    mov eax, 1
    jmp .out
.sn:
    cmp byte [r12], 0           ; parola seguente
    je .s2
    inc r12
    jmp .sn
.s2:
    inc r12
    xor eax, eax
    jmp .s
.out:
    pop r12
    pop rbx
    ret

; dom_match: rsi = dominio del cookie (rcx byte) -> eax = 1 se ck_host e' quel dominio o un suo sottodominio
dom_match:
    mov edx, [ck_hlen]
    cmp edx, ecx
    jb .no
    je .eq
    mov r8d, edx
    sub r8d, ecx
    cmp byte [ck_host + r8 - 1], '.'
    jne .no
    jmp .cmp
.eq:
    xor r8d, r8d
.cmp:
    push rdi
    push rsi
    push rcx
    lea rdi, [ck_host + r8]
    repe cmpsb
    pop rcx
    pop rsi
    pop rdi
    jne .no
    mov eax, 1
    ret
.no:
    xor eax, eax
    ret

; parse_date: rsi = testo, rdx = fine -> rax = secondi dal 1970, CF se non e' una data (RFC 6265 5.1.1)
parse_date:
    push rbx
    push r12
    push r13
    push r14
    xor r12d, r12d              ; trovati: 1 ora, 2 giorno, 4 mese, 8 anno
.tok:                           ; salta i separatori (tutto cio' che non e' lettera, cifra o ':')
    cmp rsi, rdx
    jae .end
    movzx eax, byte [rsi]
    call .tokch
    jnc .start
    inc rsi
    jmp .tok
.start:
    mov rbx, rsi
.te:
    cmp rsi, rdx
    jae .have
    movzx eax, byte [rsi]
    call .tokch
    jc .have
    inc rsi
    jmp .te
.have:                          ; token [rbx, rsi)
    mov r13, rsi
    sub r13, rbx
    test r12d, 1                ; ora: h[h]:m[m]:s[s]
    jnz .nt
    mov rdi, rbx
    call .num
    cmp ecx, 1
    jb .nt
    cmp ecx, 2
    ja .nt
    cmp byte [rdi], ':'
    jne .nt
    mov [dt_tok], eax
    inc rdi
    call .num
    cmp ecx, 1
    jb .nt
    cmp ecx, 2
    ja .nt
    cmp byte [rdi], ':'
    jne .nt
    mov [dt_tok + 4], eax
    inc rdi
    call .num
    cmp ecx, 1
    jb .nt
    cmp ecx, 2
    ja .nt
    mov [dt_tok + 8], eax
    or r12d, 1
    jmp .tok
.nt:
    test r12d, 2                ; giorno: 1-2 cifre
    jnz .nd
    mov rdi, rbx
    call .num
    cmp ecx, 1
    jb .nd
    cmp ecx, 2
    ja .nd
    cmp rdi, rsi
    jb .nd
    mov [dt_tok + 12], eax
    or r12d, 2
    jmp .tok
.nd:
    test r12d, 4                ; mese: le prime 3 lettere
    jnz .nm
    cmp r13, 3
    jb .nm
    movzx eax, byte [rbx]
    or eax, 0x20
    movzx ecx, byte [rbx + 1]
    or ecx, 0x20
    shl ecx, 8
    or eax, ecx
    movzx ecx, byte [rbx + 2]
    or ecx, 0x20
    shl ecx, 16
    or eax, ecx
    lea r14, [months]
    xor ecx, ecx
.ml:
    movzx edi, word [r14]
    movzx r8d, byte [r14 + 2]
    shl r8d, 16
    or edi, r8d
    cmp eax, edi
    je .mf
    add r14, 3
    inc ecx
    cmp ecx, 12
    jb .ml
    jmp .nm
.mf:
    inc ecx
    mov [dt_tok + 16], ecx
    or r12d, 4
    jmp .tok
.nm:
    test r12d, 8                ; anno: 2-4 cifre
    jnz .tok
    mov rdi, rbx
    call .num
    cmp ecx, 2
    jb .tok
    cmp ecx, 4
    ja .tok
    cmp eax, 70
    jb .y2k
    cmp eax, 100
    jae .yok
    add eax, 1900
    jmp .yok
.y2k:
    add eax, 2000
.yok:
    mov [dt_tok + 20], eax
    or r12d, 8
    jmp .tok
.end:
    cmp r12d, 15
    jne .bad
    mov eax, [dt_tok + 12]
    cmp eax, 1
    jb .bad
    cmp eax, 31
    ja .bad
    cmp dword [dt_tok + 20], 1601
    jb .bad
    cmp dword [dt_tok], 23
    ja .bad
    cmp dword [dt_tok + 4], 59
    ja .bad
    cmp dword [dt_tok + 8], 59
    ja .bad
    ; giorni dal 1970 (days_from_civil)
    mov eax, [dt_tok + 20]      ; y
    mov ecx, [dt_tok + 16]      ; m
    cmp ecx, 2
    ja .m3
    dec eax
.m3:
    cdq
    mov r8d, 400
    idiv r8d                    ; eax = era, edx = anno dell'era
    mov r9d, eax
    mov r10d, edx               ; yoe
    mov eax, ecx
    add eax, 9
    cmp ecx, 2
    jbe .mm
    sub eax, 12
.mm:                            ; doy = (153 * mp + 2) / 5 + d - 1
    imul eax, eax, 153
    add eax, 2
    xor edx, edx
    mov r8d, 5
    div r8d
    add eax, [dt_tok + 12]
    dec eax
    mov r11d, eax               ; doy
    imul eax, r10d, 365         ; doe = yoe*365 + yoe/4 - yoe/100 + doy
    mov ecx, r10d
    shr ecx, 2
    add eax, ecx
    push rax
    mov eax, r10d
    xor edx, edx
    mov ecx, 100
    div ecx
    mov ecx, eax
    pop rax
    sub eax, ecx
    add eax, r11d
    movsxd rax, eax
    movsxd r9, r9d
    imul r9, r9, 146097
    add rax, r9
    sub rax, 719468
    imul rax, rax, 86400
    mov ecx, [dt_tok]
    imul ecx, ecx, 3600
    add rax, rcx
    mov ecx, [dt_tok + 4]
    imul ecx, ecx, 60
    add rax, rcx
    mov ecx, [dt_tok + 8]
    add rax, rcx
    clc
    jmp .out
.bad:
    stc
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.tokch:                         ; al: CF = 1 se separatore
    cmp al, ':'
    je .tc0
    cmp al, '0'
    jb .tc1
    cmp al, '9'
    jbe .tc0
    or al, 0x20
    cmp al, 'a'
    jb .tc1
    cmp al, 'z'
    ja .tc1
.tc0:
    clc
    ret
.tc1:
    stc
    ret
.num:                           ; rdi -> eax = valore delle cifre (fino a rsi), ecx = quante; rdi dopo
    xor eax, eax
    xor ecx, ecx
.nl:
    cmp rdi, rsi
    jae .nr
    movzx r8d, byte [rdi]
    sub r8d, '0'
    cmp r8d, 9
    ja .nr
    imul eax, eax, 10
    add eax, r8d
    inc ecx
    inc rdi
    cmp ecx, 8
    jb .nl
.nr:
    ret

; trim: rsi = inizio, rdx = fine -> senza spazi e tabulazioni ai lati
trim:
.a: cmp rsi, rdx
    jae .r
    cmp byte [rsi], ' '
    je .ai
    cmp byte [rsi], 9
    jne .b
.ai:
    inc rsi
    jmp .a
.b: cmp rdx, rsi
    jbe .r
    cmp byte [rdx - 1], ' '
    je .bi
    cmp byte [rdx - 1], 9
    jne .r
.bi:
    dec rdx
    jmp .b
.r: ret

; ----------------------------------------------------------------------------
cookie_set:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov r12, rdi
    lea r13, [rdi + rsi]
    mov r14d, ecx
    mov rbx, rdx
    call cookie_init
    cmp qword [jar], 0
    je .out
    mov rdi, rbx
    call url_split
    jc .out
    call now
    ; nome=valore fino al primo ';'
    mov rsi, r12
.sc:
    cmp rsi, r13
    jae .sce
    cmp byte [rsi], ';'
    je .sce
    inc rsi
    jmp .sc
.sce:
    mov r15, rsi                ; fine di nome=valore
    mov rdi, r12
.eq:
    cmp rdi, r15
    jae .out                    ; senza '=': si ignora
    cmp byte [rdi], '='
    je .eqf
    inc rdi
    jmp .eq
.eqf:
    push rdi
    mov rsi, r12
    mov rdx, rdi
    call trim
    mov [p_name], rsi
    sub rdx, rsi
    mov [p_nlen], rdx
    pop rsi
    inc rsi
    mov rdx, r15
    call trim
    mov [p_val], rsi
    sub rdx, rsi
    mov [p_vlen], rdx
    add rdx, [p_nlen]
    jz .out
    cmp rdx, CK_NV
    ja .out
    mov rsi, [p_name]           ; niente caratteri di controllo
    mov rcx, [p_nlen]
    call .ctl
    jc .out
    mov rsi, [p_val]
    mov rcx, [p_vlen]
    call .ctl
    jc .out
    xor eax, eax
    mov [p_flags], eax
    mov [p_hasmax], eax
    mov [p_dlen], eax
    mov [p_plen], eax
    mov [p_exp], rax
    ; attributi
    mov rbp, r15
.attr:
    cmp rbp, r13
    jae .adone
    inc rbp                     ; dopo il ';'
    mov rsi, rbp
.ae:
    cmp rsi, r13
    jae .aee
    cmp byte [rsi], ';'
    je .aee
    inc rsi
    jmp .ae
.aee:
    mov r15, rsi                ; fine dell'attributo
    mov rdi, rbp                ; nome fino a '='
.an:
    cmp rdi, r15
    jae .anf
    cmp byte [rdi], '='
    je .anf
    inc rdi
    jmp .an
.anf:
    push rdi
    mov rsi, rbp
    mov rdx, rdi
    call trim
    mov rbx, rsi                ; nome
    mov rcx, rdx
    sub rcx, rsi
    pop rsi
    mov rdx, r15
    cmp rsi, rdx
    jae .av
    inc rsi
.av:
    call trim                   ; valore: [rsi, rdx)
    mov [rsp], rdx
    mov rdi, rbx
    push rsi
    lea rsi, [a_expires]
    call ieq
    pop rsi
    je .expires
    push rsi
    lea rsi, [a_maxage]
    call ieq
    pop rsi
    je .maxage
    push rsi
    lea rsi, [a_domain]
    call ieq
    pop rsi
    je .domain
    push rsi
    lea rsi, [a_path]
    call ieq
    pop rsi
    je .path
    push rsi
    lea rsi, [a_secure]
    call ieq
    pop rsi
    je .secure
    push rsi
    lea rsi, [a_httponly]
    call ieq
    pop rsi
    je .httponly
    push rsi
    lea rsi, [a_samesite]
    call ieq
    pop rsi
    je .samesite
.anext:
    mov rbp, r15
    jmp .attr
.expires:
    cmp dword [p_hasmax], 0     ; Max-Age vince
    jne .anext
    mov rdx, [rsp]
    call parse_date
    jc .anext
    cmp rax, 1
    jge .ex1
    mov eax, 1                  ; prima del 1970: gia' scaduto
.ex1:
    mov [p_exp], rax
    jmp .anext
.maxage:
    mov rdx, [rsp]
    xor eax, eax
    xor r8d, r8d                ; segno
    cmp rsi, rdx
    jae .anext
    cmp byte [rsi], '-'
    jne .md
    mov r8d, 1
    inc rsi
.md:
    mov rdi, rsi
.mdl:
    cmp rsi, rdx
    jae .mde
    movzx ecx, byte [rsi]
    sub ecx, '0'
    cmp ecx, 9
    ja .anext                   ; non e' un numero: si ignora
    mov r9, 1 << 40
    cmp rax, r9
    jae .mdn
    imul rax, rax, 10
    add rax, rcx
.mdn:
    inc rsi
    jmp .mdl
.mde:
    cmp rsi, rdi
    je .anext
    mov dword [p_hasmax], 1
    test r8d, r8d
    jnz .mexp
    test rax, rax
    jz .mexp
    add rax, [ck_now]
    mov [p_exp], rax
    jmp .anext
.mexp:
    mov qword [p_exp], 1        ; Max-Age <= 0: scaduto subito
    jmp .anext
.domain:
    mov rdx, [rsp]
    cmp rsi, rdx
    jae .anext
    cmp byte [rsi], '.'
    jne .d1
    inc rsi
.d1:
    mov rcx, rdx
    sub rcx, rsi
    jz .anext
    cmp rcx, CK_DP
    ja .anext
    mov [p_dlen], ecx
    lea rdi, [p_dom]
.dl:
    lodsb
    LOWER al
    stosb
    dec ecx
    jnz .dl
    mov byte [rdi], 0
    jmp .anext
.path:
    mov rdx, [rsp]
    mov rcx, rdx
    sub rcx, rsi
    jz .anext
    cmp byte [rsi], '/'
    jne .anext
    cmp rcx, CK_DP
    ja .anext
    mov [p_plen], ecx
    lea rdi, [p_path]
    rep movsb
    jmp .anext
.secure:
    or dword [p_flags], F_SECURE
    jmp .anext
.httponly:
    or dword [p_flags], F_HTTPONLY
    jmp .anext
.samesite:
    mov rdi, rsi
    mov rcx, [rsp]
    sub rcx, rsi
    push rsi
    lea rsi, [k_strict]
    call ieq
    pop rsi
    jne .ss1
    and dword [p_flags], ~(F_STRICT | F_LAX)
    or dword [p_flags], F_STRICT
    jmp .anext
.ss1:
    push rsi
    lea rsi, [k_lax]
    call ieq
    pop rsi
    jne .anext                  ; None o altro: nessun limite
    and dword [p_flags], ~(F_STRICT | F_LAX)
    or dword [p_flags], F_LAX
    jmp .anext
.adone:
    ; --- controlli
    test dword [p_flags], F_SECURE
    jz .c1
    cmp dword [ck_https], 0     ; Secure solo da una pagina sicura
    je .out
.c1:
    test r14d, r14d
    jz .c2
    test dword [p_flags], F_HTTPONLY
    jnz .out                    ; JS non crea cookie HttpOnly
.c2:
    mov rdi, [p_name]           ; prefissi
    cmp qword [p_nlen], 9
    jb .c3
    lea rsi, [pre_secure]
    mov ecx, 9
    repe cmpsb
    jne .c3
    test dword [p_flags], F_SECURE
    jz .out
.c3:
    mov rdi, [p_name]
    cmp qword [p_nlen], 7
    jb .c4
    lea rsi, [pre_host]
    mov ecx, 7
    repe cmpsb
    jne .c4
    test dword [p_flags], F_SECURE
    jz .out
    cmp dword [p_dlen], 0
    jne .out
    cmp dword [p_plen], 1
    jne .out
    cmp byte [p_path], '/'
    jne .out
.c4:
    mov ecx, [p_dlen]           ; dominio
    test ecx, ecx
    jz .hostonly
    lea rsi, [p_dom]
    call dom_match
    test eax, eax
    jz .out
    mov ecx, [p_dlen]
    cmp ecx, [ck_hlen]
    je .domok                   ; uguale al nome del server: va sempre (anche "localhost" o un IP)
    lea rsi, [ck_host]
    call is_ip
    test eax, eax
    jnz .out                    ; per un indirizzo IP niente sottodomini
    lea rsi, [p_dom]
    mov ecx, [p_dlen]
    call public_suffix
    test eax, eax
    jnz .out
    jmp .domok
.hostonly:
    or dword [p_flags], F_HOSTONLY
    mov ecx, [ck_hlen]
    mov [p_dlen], ecx
    lea rsi, [ck_host]
    lea rdi, [p_dom]
    inc ecx
    rep movsb
.domok:
    cmp dword [p_plen], 0       ; percorso predefinito: la cartella della richiesta
    jne .pok
    mov ecx, [ck_plen]
.pd:
    dec ecx
    js .proot
    cmp byte [ck_path + rcx], '/'
    jne .pd
    test ecx, ecx
    jz .proot
    cmp ecx, CK_DP
    ja .proot
    mov [p_plen], ecx
    lea rsi, [ck_path]
    lea rdi, [p_path]
    rep movsb
    jmp .pok
.proot:
    mov dword [p_plen], 1
    mov byte [p_path], '/'
.pok:
    ; --- nel barattolo
    call ck_lock
    mov rbx, [jar]
    add rbx, JAR_HDR
    xor ebp, ebp                ; indice
    xor r15d, r15d              ; posto libero trovato (0 = nessuno)
.find:
    cmp ebp, CK_MAX
    jae .notfound
    cmp dword [rbx + K_USED], 0
    jne .fu
    test r15, r15
    jnz .fnext
    mov r15, rbx
    jmp .fnext
.fu:
    call same_key
    test eax, eax
    jnz .found
.fnext:
    add rbx, CK_SLOT
    inc ebp
    jmp .find
.found:
    test r14d, r14d             ; JS non sostituisce un cookie HttpOnly
    jz .f1
    test dword [rbx + K_FLAGS], F_HTTPONLY
    jnz .unl
.f1:
    mov rax, [p_exp]
    test rax, rax
    jz .write
    cmp rax, [ck_now]
    jg .write
    mov dword [rbx + K_USED], 0 ; scaduto: si cancella
    jmp .unl
.notfound:
    mov rax, [p_exp]
    test rax, rax
    jz .nf1
    cmp rax, [ck_now]
    jle .unl                    ; nuovo e gia' scaduto: niente
.nf1:
    mov rbx, r15
    test rbx, rbx
    jnz .write
    call evict
    mov rbx, rax
.write:
    mov eax, [p_flags]
    mov [rbx + K_FLAGS], eax
    mov rax, [p_exp]
    mov [rbx + K_EXP], rax
    mov rax, [jar]
    inc qword [rax + 8]
    mov rax, [rax + 8]
    mov [rbx + K_SEQ], rax
    lea rdi, [rbx + CK_DATA]
    mov rsi, [p_name]
    mov rcx, [p_nlen]
    mov [rbx + K_NLEN], cx
    rep movsb
    mov rsi, [p_val]
    mov rcx, [p_vlen]
    mov [rbx + K_VLEN], cx
    rep movsb
    lea rsi, [p_dom]
    mov ecx, [p_dlen]
    mov [rbx + K_DLEN], cx
    rep movsb
    lea rsi, [p_path]
    mov ecx, [p_plen]
    mov [rbx + K_PLEN], cx
    rep movsb
    mov dword [rbx + K_USED], 1
.unl:
    call ck_unlock
.out:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.ctl:                           ; rsi, rcx: CF se c'e' un carattere di controllo
    test rcx, rcx
    jz .ctlok
    cmp byte [rsi], 32
    jae .ctln
    cmp byte [rsi], 9
    jne .ctlbad
.ctln:
    cmp byte [rsi], 127
    je .ctlbad
    inc rsi
    dec rcx
    jmp .ctl
.ctlok:
    clc
    ret
.ctlbad:
    stc
    ret

; same_key: rbx = cookie -> eax = 1 se ha nome, dominio e percorso di quello in p_*
same_key:
    movzx ecx, word [rbx + K_NLEN]
    cmp rcx, [p_nlen]
    jne .no
    movzx edx, word [rbx + K_DLEN]
    cmp edx, [p_dlen]
    jne .no
    movzx eax, word [rbx + K_PLEN]
    cmp eax, [p_plen]
    jne .no
    lea rdi, [rbx + CK_DATA]
    mov rsi, [p_name]
    repe cmpsb
    jne .no
    movzx ecx, word [rbx + K_VLEN]
    add rdi, rcx
    lea rsi, [p_dom]
    mov ecx, edx
    repe cmpsb
    jne .no
    lea rsi, [p_path]
    mov ecx, [p_plen]
    repe cmpsb
    jne .no
    mov eax, 1
    ret
.no:
    xor eax, eax
    ret

; evict: barattolo pieno -> rax = un posto: il primo scaduto, altrimenti il piu' vecchio
evict:
    mov rsi, [jar]
    add rsi, JAR_HDR
    xor ecx, ecx
    mov rax, rsi
    mov rdx, -1                 ; ordine piu' basso visto
.l: cmp ecx, CK_MAX
    jae .r
    mov r8, [rsi + K_EXP]
    test r8, r8
    jz .o
    cmp r8, [ck_now]
    jg .o
    mov rax, rsi
    ret
.o: mov r8, [rsi + K_SEQ]
    cmp r8, rdx
    jae .n
    mov rdx, r8
    mov rax, rsi
.n: add rsi, CK_SLOT
    inc ecx
    jmp .l
.r: ret

; ----------------------------------------------------------------------------
cookie_get:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi                ; uscita
    lea r13, [rdi + rsi - 1]    ; limite (lascia lo spazio per lo 0)
    mov r14d, ecx               ; modo
    mov r15, rdi                ; posizione
    mov byte [rdi], 0
    mov rbx, rdx
    cmp qword [jar], 0
    je .out
    mov rdi, rbx
    call url_split
    jc .out
    call now
    call ck_lock
    mov rbx, [jar]
    add rbx, JAR_HDR
    xor ebp, ebp
.l:
    cmp ebp, CK_MAX
    jae .done
    cmp dword [rbx + K_USED], 0
    je .n
    mov rax, [rbx + K_EXP]
    test rax, rax
    jz .live
    cmp rax, [ck_now]
    jg .live
    mov dword [rbx + K_USED], 0 ; scaduto
    jmp .n
.live:
    mov eax, [rbx + K_FLAGS]
    test r14d, 1
    jz .g1
    test eax, F_HTTPONLY
    jnz .n
.g1:
    test eax, F_SECURE
    jz .g2
    cmp dword [ck_https], 0
    je .n
.g2:
    test r14d, 2
    jz .g3
    test eax, F_STRICT
    jnz .n
.g3:
    test r14d, 4
    jz .g4
    test eax, F_STRICT | F_LAX
    jnz .n
.g4:
    ; dominio
    movzx ecx, word [rbx + K_NLEN]
    movzx edx, word [rbx + K_VLEN]
    lea rsi, [rbx + CK_DATA]
    add rsi, rcx
    add rsi, rdx                ; dominio
    movzx ecx, word [rbx + K_DLEN]
    test eax, F_HOSTONLY
    jz .gd
    cmp ecx, [ck_hlen]
    jne .n
.gd:
    push rsi
    call dom_match
    pop rsi
    test eax, eax
    jz .n
    ; percorso: prefisso, e finisce su '/' (o il cookie finisce con '/')
    movzx ecx, word [rbx + K_DLEN]
    add rsi, rcx
    movzx ecx, word [rbx + K_PLEN]
    cmp ecx, [ck_plen]
    ja .n
    lea rdi, [ck_path]
    push rsi
    push rcx
    repe cmpsb
    pop rcx
    pop rsi
    jne .n
    cmp ecx, [ck_plen]
    je .pm
    cmp byte [rsi + rcx - 1], '/'
    je .pm
    cmp byte [ck_path + rcx], '/'
    jne .n
.pm:
    ; si aggiunge "; nome=valore"
    movzx ecx, word [rbx + K_NLEN]
    movzx edx, word [rbx + K_VLEN]
    lea rax, [r15 + rcx + 3]
    add rax, rdx
    cmp rax, r13
    ja .n                       ; non ci sta
    mov rdi, r15
    cmp rdi, r12
    je .first
    mov word [rdi], '; '
    add rdi, 2
.first:
    lea rsi, [rbx + CK_DATA]
    rep movsb
    movzx ecx, word [rbx + K_NLEN]
    test ecx, ecx
    jz .nv                      ; cookie senza nome: solo il valore
    mov byte [rdi], '='
    inc rdi
.nv:
    mov ecx, edx
    rep movsb
    mov r15, rdi
    mov byte [rdi], 0
.n:
    add rbx, CK_SLOT
    inc ebp
    jmp .l
.done:
    call ck_unlock
.out:
    mov rax, r15
    sub rax, r12
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ----------------------------------------------------------------------------
; site_of: rsi = nome (C, minuscolo), ecx = lunghezza -> rsi, ecx = il "sito" (ultime 2 etichette,
; 3 se le ultime due sono un suffisso pubblico noto come co.uk)
site_of:
    push rbx
    push r12
    mov r12, rsi
    mov ebx, ecx
    lea rsi, [r12]
    call is_ip
    mov rsi, r12
    mov ecx, ebx
    test eax, eax
    jnz .r
    mov edx, 2                  ; etichette da tenere
.again:
    mov ecx, ebx                ; si risale dalla fine contando i punti
    xor r8d, r8d
.l: dec ecx
    js .all
    cmp byte [r12 + rcx], '.'
    jne .l
    inc r8d
    cmp r8d, edx
    jb .l
    lea rsi, [r12 + rcx + 1]
    mov eax, ebx
    sub eax, ecx
    dec eax
    mov ecx, eax
    cmp edx, 2
    jne .r
    push rsi
    push rcx
    call public_suffix
    pop rcx
    pop rsi
    test eax, eax
    jz .r
    mov edx, 3
    jmp .again
.all:
    mov rsi, r12
    mov ecx, ebx
.r: pop r12
    pop rbx
    ret

; cookie_cross: rdi = indirizzo del documento (C, o "" = nessuno), rsi = indirizzo richiesto -> eax = 1 se altro sito
cookie_cross:
    push rbx
    push r12
    push r13
    sub rsp, 272
    mov r12, rsi
    cmp byte [rdi], 0
    je .same
    call url_split
    jc .same
    lea rsi, [ck_host]
    mov ecx, [ck_hlen]
    call site_of
    mov r13d, ecx
    mov rdi, rsp
    rep movsb
    mov rdi, r12
    call url_split
    jc .same
    lea rsi, [ck_host]
    mov ecx, [ck_hlen]
    call site_of
    cmp ecx, r13d
    jne .cross
    mov rdi, rsp
    repe cmpsb
    jne .cross
.same:
    xor eax, eax
    jmp .out
.cross:
    mov eax, 1
.out:
    add rsp, 272
    pop r13
    pop r12
    pop rbx
    ret

; ----------------------------------------------------------------------------
; nat_cookie: document.cookie (rsi = argomenti, rdx = quanti)
nat_cookie:
    push rbx
    test rdx, rdx
    jz .get
    mov rdi, [rsi]
    mov rax, rdi
    shr rax, 48
    cmp eax, 0xFFFA
    jne .undef
    call cs_of
    mov rdi, rax
    mov rsi, rdx
    lea rdx, [cur_url]
    mov ecx, 1
    call cookie_set
.undef:
    mov rax, V_UNDEF
    pop rbx
    ret
.get:
    call cookie_init
    lea rdi, [ck_out]
    mov esi, 16384
    lea rdx, [cur_url]
    mov ecx, 1
    call cookie_get
    lea rdi, [ck_out]
    mov rsi, rax
    call str_new
    mov rcx, STR_TAG
    or rax, rcx
    pop rbx
    ret
