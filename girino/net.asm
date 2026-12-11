; =============================================================================
;  Girino - net.asm: indirizzi e recupero dei contenuti
;  Per ora: file locali e pagine interne (about:). HTTP arriva con il DNS.
; =============================================================================
bits 64
%include "g.inc"

extern env_ptr
extern palloc, read_file, cstr_len, memcpy_, http_fetch, net_msg, final_url, pf_take, req_method

section .rodata
s_file:     db "file://", 0
s_about:    db "about:home", 0
home_page:
    db "<html><head><title>Girino</title><style>", 10
    db "body{margin:40px auto;max-width:560px;background:#f4f8ec}", 10
    db "h1{color:#2e7d32}", 10
    db ".c{border:1px solid #2e7d32;padding:8px;background:#fff}", 10
    db "</style></head><body>", 10
    db "<h1>Girino</h1>", 10
    db "<p>Il browser di Frog: tutto in assembly, nessuna libreria.</p>", 10
    db "<div class=c>Scrivi un indirizzo nella barra in alto e premi Invio.<br>", 10
    db "Frecce, Pag su/gi&ugrave;, Spazio: scorri. Backspace: indietro. F5: ricarica.</div>", 10
    db "<ul><li>HTML e CSS<li>JavaScript<li>HTTP</ul>", 10
    db "</body></html>", 10, 0
err_page:
    db "<html><head><title>Errore</title></head><body><h1>Impossibile aprire la pagina</h1><p>", 0
err_mid:    db "<br>", 0
err_tail:
    db "</p></body></html>", 0

section .bss
fetch_hook: resq 1              ; funzione chiamata per prima da fetch (0 = nessuna)
section .rodata
s_override: db "GIRINO_OVERRIDE="
section .text
global fetch, url_resolve, copy_cstr, err_page, err_tail, err_mid, has_scheme, fetch_hook

; copy_cstr: rdi = dest, rsi = sorgente -> rdi dopo il terminatore scritto (0 incluso, rdi punta al 0)
copy_cstr:
    mov al, [rsi]
    mov [rdi], al
    test al, al
    jz .r
    inc rsi
    inc rdi
    jmp copy_cstr
.r:
    ret

; has_scheme: rsi = testo, rcx = lunghezza -> eax = 1 se comincia con "nome:" (lettere)
has_scheme:
    xor eax, eax
    xor edx, edx
.l:
    cmp rdx, rcx
    jae .no
    mov r8b, [rsi + rdx]
    cmp r8b, ':'
    je .colon
    or r8b, 0x20
    cmp r8b, 'a'
    jb .no
    cmp r8b, 'z'
    ja .no
    inc rdx
    jmp .l
.colon:
    test rdx, rdx
    setnz al
    ret
.no:
    xor eax, eax
    ret

; url_resolve: rdi = destinazione (2048 byte), rsi = base (stringa C), rdx = relativo, rcx = lunghezza
; -> la stringa C completa in rdi
url_resolve:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    cmp r14, 2040
    jb .len
    mov r14d, 2040
.len:
    mov rsi, r13
    mov rcx, r14
    call has_scheme
    test eax, eax
    jnz .abs
    test r14, r14
    jz .base_only
    cmp byte [r13], '#'
    je .frag
    cmp byte [r13], '/'
    jne .rel
    cmp r14, 2                  ; //host/percorso: solo lo schema della base
    jb .root
    cmp byte [r13 + 1], '/'
    je .proto
    jmp .root
.rel:
    ; relativo: la base fino all'ultima '/' (prima di ? e #)
    mov rsi, r12
    call .base_dir
    jmp .append
.proto:
    mov rdi, rbx
    xor eax, eax
.pr:                            ; lo schema della base, ':' compreso
    mov cl, [r12 + rax]
    cmp cl, ':'
    je .pr1
    cmp cl, 'a'                 ; solo lettere: una base senza schema
    jb .prdef                   ; (un file) diventa https:
    cmp cl, 'z'
    ja .prdef
    mov [rdi + rax], cl
    inc eax
    jmp .pr
.pr1:
    mov byte [rdi + rax], ':'
    inc eax
    jmp .append
.prdef:
    mov dword [rdi], 'http'
    mov word [rdi + 4], 's:'
    mov eax, 6
    jmp .append
.root:                          ; /percorso: schema e host della base
    mov rsi, r12
    call .base_host
    jmp .append
.frag:                          ; #ancora: la base senza il frammento di prima
    mov rsi, r12
    call .base_nofrag
    jmp .append
.base_only:
    mov rdi, rbx
    mov rsi, r12
    call copy_cstr
    jmp .done
.abs:
    mov rdi, rbx
    xor ecx, ecx
    jmp .append2
.append:
    mov rdi, rbx
    add rdi, rax                ; rax = byte già scritti
.append2:
    mov rsi, r13
    mov rcx, r14
.cp:
    test rcx, rcx
    jz .z
    mov al, [rsi]
    mov [rdi], al
    inc rsi
    inc rdi
    dec rcx
    jmp .cp
.z:
    mov byte [rdi], 0
    mov rdi, rbx
    call normalize
.done:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; .base_dir: rsi = base -> copia in rbx la base fino all'ultima '/' compresa; rax = byte
.base_dir:
    mov rdi, rbx
    xor ecx, ecx                ; byte copiati
    xor r8d, r8d                ; lunghezza fino all'ultima '/'
    xor r9d, r9d
    mov r10, rsi
.bd:
    mov al, [r10 + rcx]
    test al, al
    jz .bdend
    cmp al, '?'
    je .bdend
    cmp al, '#'
    je .bdend
    inc rcx
    cmp al, '/'
    jne .bd
    mov r8, rcx
    jmp .bd
.bdend:
    ; "http://host" senza altre '/': la radice dopo l'host
    cmp r8d, 3
    jb .bdok
    cmp word [r10 + r8 - 2], '//'
    jne .bdok
    cmp byte [r10 + r8 - 3], ':'
    jne .bdok
    mov r8, rcx
    mov rax, r8
    mov byte [rbx + rax], '/'
    mov r9d, 1
.bdok:
    mov rcx, r8
    xor edx, edx
.bdcp:
    cmp rdx, rcx
    jae .bdz
    mov al, [r10 + rdx]
    mov [rbx + rdx], al
    inc rdx
    jmp .bdcp
.bdz:
    mov rax, rdx
    cmp r9d, 0
    je .bdr
    inc rax
.bdr:
    ret

; .base_host: "schema://host" della base (per file:// niente host)
.base_host:
    xor ecx, ecx
    mov r10, rsi
    ; cerca "://"
.bh:
    mov al, [r10 + rcx]
    test al, al
    jz .bhnone
    cmp al, ':'
    je .bhc
    inc rcx
    jmp .bh
.bhc:
    cmp word [r10 + rcx + 1], '//'
    jne .bhnone
    add rcx, 3
.bh2:
    mov al, [r10 + rcx]
    test al, al
    jz .bhdone
    cmp al, '/'
    je .bhdone
    inc rcx
    jmp .bh2
.bhnone:
    xor ecx, ecx
.bhdone:
    xor edx, edx
.bhcp:
    cmp rdx, rcx
    jae .bhz
    mov al, [r10 + rdx]
    mov [rbx + rdx], al
    inc rdx
    jmp .bhcp
.bhz:
    mov rax, rdx
    ret

.base_nofrag:
    xor ecx, ecx
.bn:
    mov al, [rsi + rcx]
    test al, al
    jz .bnz
    cmp al, '#'
    je .bnz
    mov [rbx + rcx], al
    inc rcx
    jmp .bn
.bnz:
    mov rax, rcx
    ret

; normalize: rdi = stringa C: toglie "./" e risolve "../" nel percorso
normalize:
    push rbx
    mov rbx, rdi
    ; salta "schema://host"
    xor ecx, ecx
.s:
    mov al, [rbx + rcx]
    test al, al
    jz .out
    cmp al, ':'
    je .sc
    inc rcx
    jmp .s
.sc:
    cmp word [rbx + rcx + 1], '//'
    jne .nohost
    add rcx, 3
    cmp dword [rbx], 'file'
    je .path0
.h:
    mov al, [rbx + rcx]
    test al, al
    jz .out
    cmp al, '/'
    je .path0
    inc rcx
    jmp .h
.nohost:
    xor ecx, ecx
.path0:
    lea rsi, [rbx + rcx]        ; lettura
    mov rdi, rsi                ; scrittura
.l:
    mov al, [rsi]
    test al, al
    jz .end
    cmp al, '?'
    je .copyrest
    cmp al, '#'
    je .copyrest
    cmp al, '/'
    jne .ch
    ; siamo su '/': guarda il segmento dopo
    cmp byte [rsi + 1], '.'
    jne .ch
    cmp byte [rsi + 2], '/'
    je .dot1
    cmp byte [rsi + 2], 0
    je .dot1
    cmp word [rsi + 1], '..'
    jne .ch
    cmp byte [rsi + 3], '/'
    je .dot2
    cmp byte [rsi + 3], 0
    je .dot2
    jmp .ch
.dot1:                          ; "/./": si salta
    add rsi, 2
    cmp byte [rsi], 0
    jne .l
    mov byte [rdi], '/'
    inc rdi
    jmp .end
.dot2:                          ; "/../": si torna indietro di un segmento
    add rsi, 3
    lea rax, [rbx + rcx]
.back:
    cmp rdi, rax
    jbe .keep
    dec rdi
    cmp byte [rdi], '/'
    jne .back
.keep:
    cmp byte [rsi], 0
    jne .l
    mov byte [rdi], '/'
    inc rdi
    jmp .end
.ch:
    mov [rdi], al
    inc rsi
    inc rdi
    jmp .l
.copyrest:
    mov al, [rsi]
    mov [rdi], al
    inc rsi
    inc rdi
    test al, al
    jnz .copyrest
    jmp .out
.end:
    mov byte [rdi], 0
.out:
    pop rbx
    ret

; fetch: rdi = indirizzo (stringa C) -> rax = contenuto (nell'arena della pagina), rdx = byte
; (rax = 0 se non si riesce)
fetch:
    push rbx
    push r12
    mov rbx, rdi
    mov qword [net_msg], 0
    mov qword [final_url], 0
    mov rax, [fetch_hook]       ; Libellula: cid: dalla mail, la rete solo se l'utente lo chiede
    test rax, rax
    jz .nohook
    call rax                    ; rdi = indirizzo -> CF = 0: rax (0 = niente), rdx; CF = 1: avanti
    jnc .out
    mov rdi, rbx
.nohook:
    mov rsi, s_about
    call .eq
    test eax, eax
    jnz .home
    mov rdi, rbx
    mov rsi, s_file
    mov ecx, 7
    call .prefix
    test eax, eax
    jz .plain
    add rbx, 7
.plain:
    mov rdi, rbx
    mov eax, [rbx]
    or eax, 0x20202020
    cmp eax, 'http'
    je .web
    call read_file
    jmp .out
.web:
    mov rdi, rbx                ; GIRINO_OVERRIDE (sviluppo): copia locale al posto dello script
    call override
    test rax, rax
    jnz .out
    cmp qword [req_method], 0   ; POST e simili: niente precaricamento
    jne .direct
    mov rdi, rbx                ; gia' scaricato in parallelo? (prefetch.asm)
    call pf_take
    jnc .out
.direct:
    mov rdi, rbx
    call http_fetch
    jmp .out
.home:
    mov rdi, home_page
    call cstr_len
    mov r12, rax
    lea rdi, [rax + 1]
    call palloc
    mov rdi, rax
    mov rsi, home_page
    mov rdx, r12
    push rax
    call memcpy_
    pop rax
    mov rdx, r12
    jmp .out
.out:
    pop r12
    pop rbx
    ret
; .eq: rdi, rsi cstr -> eax=1 se uguali
.eq:
    mov al, [rdi]
    cmp al, [rsi]
    jne .ne
    test al, al
    jz .y
    inc rdi
    inc rsi
    jmp .eq
.y:
    mov eax, 1
    ret
.ne:
    xor eax, eax
    ret
; .prefix: rdi cstr comincia con rsi (ecx byte)?
.prefix:
    xor eax, eax
.pl:
    test ecx, ecx
    jz .py
    mov dl, [rdi]
    cmp dl, [rsi]
    jne .pn
    inc rdi
    inc rsi
    dec ecx
    jmp .pl
.py:
    mov eax, 1
.pn:
    ret

; override: rdi = indirizzo -> rax = contenuto del file locale (rdx byte) se GIRINO_OVERRIDE=PARTE=FILE
; e l'indirizzo contiene PARTE; altrimenti rax = 0. Solo per lo sviluppo (aggiungere tracce agli script).
override:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov rbx, [env_ptr]
    test rbx, rbx
    jz .no
.e:
    mov rsi, [rbx]
    test rsi, rsi
    jz .no
    lea rdi, [s_override]
    mov ecx, 16
    repe cmpsb
    je .have
    add rbx, 8
    jmp .e
.have:                          ; rsi = PARTE=FILE (l'ultimo '=': PARTE puo' contenerne, "m=base")
    mov r13, rsi
    xor ecx, ecx
    mov edx, -1
.eq:
    mov al, [r13 + rcx]
    test al, al
    jz .eqe
    cmp al, '='
    jne .eqn
    mov edx, ecx
.eqn:
    inc ecx
    jmp .eq
.eqe:
    test edx, edx
    js .no
    mov ecx, edx
.gotp:                          ; ecx = lunghezza di PARTE: la si cerca nell'indirizzo
    test ecx, ecx
    jz .no
    mov rdi, r12
.s:
    cmp byte [rdi], 0
    je .no
    push rdi
    push rcx
    mov rsi, r13
    repe cmpsb
    pop rcx
    pop rdi
    je .hit
    inc rdi
    jmp .s
.hit:
    lea rdi, [r13 + rcx + 1]
    call read_file
    jmp .out
.no:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret
