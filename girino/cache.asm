; =============================================================================
;  Girino - cache.asm: memoria delle risposte HTTP (RFC 9111, in piccolo)
;
;    cache_init                      crea la memoria (condivisa con i figli del precaricamento)
;    cache_get(rdi = indirizzo)      -> eax = 0 niente, 1 fresca (si usa senza rete), 2 scaduta ma con
;                                       ETag/Last-Modified (si chiede al server se e' cambiata)
;    cache_copy                      -> rax = copia (palloc) della risposta trovata da cache_get, rdx = byte
;                                       (rax = 0 se nel frattempo e' sparita)
;    cache_cond(rdi = richiesta)     -> rdi dopo If-None-Match / If-Modified-Since (se cache_get ha dato 2)
;    cache_put(rdi = indirizzo, rsi = risposta grezza, rdx = byte)   la tiene se si puo'
;    cache_touch(rsi = risposta 304, rdx = byte)   aggiorna la scadenza della voce trovata da cache_get
;
;  Si tiene la risposta grezza (intestazioni e corpo come arrivati, anche compressi o a pezzi): chi la
;  riusa la tratta come se fosse appena arrivata. Solo GET con stato 200 e lunghezza nota, niente
;  Set-Cookie, Vary solo Accept-Encoding, fino a 8 MB. Scadenza: Cache-Control max-age (no-store: mai,
;  no-cache: sempre da riconvalidare), Expires, altrimenti un decimo dell'eta' da Last-Modified (al massimo
;  un giorno). Quando lo spazio (64 MB) finisce si ricomincia da vuota. Niente disco.
; =============================================================================
bits 64
default rel
%include "g.inc"

extern palloc, hdr_find, parse_date
global cache_init, cache_get, cache_copy, cache_cond, cache_put, cache_touch

C_MAX       equ 512             ; voci
C_ENT       equ 1408            ; byte per voce
C_HDR       equ 64              ; lucchetto (4) | . | cima dei dati (8 a +8) | contatore (8 a +16)
C_DATA      equ 64 << 20
C_ONE       equ 8 << 20         ; risposta piu' grande che si tiene
C_TABLE     equ C_HDR
C_DOFF      equ C_HDR + C_MAX * C_ENT
C_SIZE      equ C_DOFF + C_DATA
E_USED      equ 0               ; dword
E_ULEN      equ 4               ; dword
E_EXP       equ 8               ; scadenza (secondi dal 1970)
E_OFF       equ 16              ; dati: scostamento e lunghezza
E_LEN       equ 24
E_TLEN      equ 32              ; word: ETag, Last-Modified
E_LLEN      equ 34
E_SEQ       equ 40
E_URL       equ 64              ; 1024
E_TAG       equ 1088            ; 200
E_LM        equ 1288            ; 100
URL_MAX     equ 1024
TAG_MAX     equ 200
LM_MAX      equ 100

section .bss
cbase:      resq 1
c_idx:      resd 1              ; voce dell'ultimo cache_get (-1 nessuna)
c_cond:     resd 1
c_seq:      resq 1
c_now:      resq 1
f_tag:      resq 1              ; cache_put: ETag e Last-Modified trovati
f_tlen:     resq 1
f_lm:       resq 1
f_llen:     resq 1

section .rodata
h_cc:       db "cache-control:", 0
h_exp:      db "expires:", 0
h_lm:       db "last-modified:", 0
h_etag:     db "etag:", 0
h_vary:     db "vary:", 0
h_setck:    db "set-cookie:", 0
k_nostore:  db "no-store", 0
k_nocache:  db "no-cache", 0
k_maxage:   db "max-age=", 0
k_ae:       db "accept-encoding", 0
k_inm:      db "If-None-Match: ", 0
k_ims:      db "If-Modified-Since: ", 0

section .text

cache_init:
    cmp qword [cbase], 0
    jne .r
    push rdi
    push rsi
    push rdx
    push r8
    push r9
    push r10
    xor edi, edi
    mov esi, C_SIZE
    mov edx, 3                  ; PROT_READ | PROT_WRITE
    mov r10d, 0x21              ; MAP_SHARED | MAP_ANONYMOUS (le pagine si toccano solo quando servono)
    mov r8, -1
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    ja .no
    mov [cbase], rax
.no:
    pop r10
    pop r9
    pop r8
    pop rdx
    pop rsi
    pop rdi
.r: ret

c_lock:
    push rcx
    mov ecx, 200000
.l: mov rax, [cbase]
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
    pop rcx
    ret
c_unlock:
    mov rax, [cbase]
    mov dword [rax], 0
    ret

c_time:
    push rdi
    xor edi, edi
    SYS 201
    mov [c_now], rax
    pop rdi
    ret

; c_find: rdi = indirizzo, ecx = lunghezza -> rbx = voce, CF = 0 se c'e' (lucchetto preso)
c_find:
    mov rbx, [cbase]
    add rbx, C_TABLE
    xor edx, edx
.l: cmp dword [rbx + E_USED], 0
    je .n
    cmp [rbx + E_ULEN], ecx
    jne .n
    push rcx
    push rdi
    lea rsi, [rbx + E_URL]
    repe cmpsb
    pop rdi
    pop rcx
    je .yes
.n: add rbx, C_ENT
    inc edx
    cmp edx, C_MAX
    jb .l
    stc
    ret
.yes:
    mov [c_idx], edx
    clc
    ret

; c_len: rdi = stringa C -> ecx = lunghezza
c_len:
    xor ecx, ecx
.l: cmp byte [rdi + rcx], 0
    je .r
    inc ecx
    jmp .l
.r: ret

cache_get:
    push rbx
    mov dword [c_idx], -1
    mov dword [c_cond], 0
    xor eax, eax
    cmp qword [cbase], 0
    je .r
    call c_len
    cmp ecx, URL_MAX
    jae .z
    call c_time
    call c_lock
    call c_len
    call c_find
    jc .miss
    mov rax, [rbx + E_SEQ]
    mov [c_seq], rax
    mov rax, [c_now]
    cmp rax, [rbx + E_EXP]
    jl .fresh
    mov eax, [rbx + E_TLEN]     ; le due lunghezze insieme
    test eax, eax
    jz .miss
    mov dword [c_cond], 1
    call c_unlock
    mov eax, 2
    jmp .r
.fresh:
    call c_unlock
    mov eax, 1
    jmp .r
.miss:
    mov dword [c_idx], -1
    call c_unlock
.z: xor eax, eax
.r: pop rbx
    ret

; c_entry: voce di cache_get ancora valida? -> rbx, CF = 0 (lucchetto preso in ogni caso)
c_entry:
    call c_lock
    mov eax, [c_idx]
    test eax, eax
    js .no
    imul eax, eax, C_ENT
    mov rbx, [cbase]
    lea rbx, [rbx + rax + C_TABLE]
    cmp dword [rbx + E_USED], 0
    je .no
    mov rax, [rbx + E_SEQ]
    cmp rax, [c_seq]
    jne .no
    clc
    ret
.no:
    stc
    ret

cache_copy:
    push rbx
    push r12
    xor eax, eax
    xor edx, edx
    cmp qword [cbase], 0
    je .r
    call c_entry
    jc .gone
    mov rdi, [rbx + E_LEN]
    inc rdi
    call palloc
    mov r12, rax
    mov rdi, rax
    mov rsi, [cbase]
    add rsi, C_DOFF
    add rsi, [rbx + E_OFF]
    mov rcx, [rbx + E_LEN]
    rep movsb
    mov byte [rdi], 0
    mov rdx, [rbx + E_LEN]
    call c_unlock
    mov rax, r12
    jmp .r
.gone:
    call c_unlock
    xor eax, eax
    xor edx, edx
.r: pop r12
    pop rbx
    ret

cache_cond:
    cmp dword [c_cond], 0
    je .r
    push rbx
    mov r8, rdi
    call c_entry
    mov rdi, r8
    jc .done
    movzx ecx, word [rbx + E_TLEN]
    test ecx, ecx
    jz .lm
    lea rsi, [k_inm]
    call c_cpy
    lea rsi, [rbx + E_TAG]
    movzx ecx, word [rbx + E_TLEN]
    rep movsb
    mov word [rdi], 0x0A0D
    add rdi, 2
.lm:
    movzx ecx, word [rbx + E_LLEN]
    test ecx, ecx
    jz .done
    lea rsi, [k_ims]
    call c_cpy
    lea rsi, [rbx + E_LM]
    movzx ecx, word [rbx + E_LLEN]
    rep movsb
    mov word [rdi], 0x0A0D
    add rdi, 2
.done:
    mov byte [rdi], 0
    push rdi
    call c_unlock
    pop rdi
    pop rbx
.r: ret

; c_cpy: rsi = stringa C -> copiata in rdi (senza lo 0)
c_cpy:
    lodsb
    test al, al
    jz .r
    stosb
    jmp c_cpy
.r: ret

; ci_find: rsi = testo, rcx = lunghezza, rdi = ago minuscolo (C) -> rax = subito dopo l'ago, 0 se non c'e'
ci_find:
    push rbx
    push r8
    lea r8, [rsi + rcx]
.s: mov rbx, rsi
    mov rdx, rdi
.c: mov al, [rdx]
    test al, al
    jz .found
    cmp rbx, r8
    jae .next
    mov ah, [rbx]
    cmp ah, 'A'
    jb .e
    cmp ah, 'Z'
    ja .e
    or ah, 0x20
.e: cmp ah, al
    jne .next
    inc rbx
    inc rdx
    jmp .c
.next:
    inc rsi
    cmp rsi, r8
    jb .s
    xor eax, eax
    jmp .r
.found:
    mov rax, rbx
.r: pop r8
    pop rbx
    ret

; c_fresh: r12 = intestazioni, r13 = fine -> rax = scadenza, -1 = da non tenere (no-store), -2 = niente
; indicazioni (vale Last-Modified); f_tag/f_lm = validatori
c_fresh:
    push rbx
    mov rsi, r12
    mov rdx, r13
    lea rdi, [h_etag]
    call hdr_find
    cmp rcx, TAG_MAX
    jbe .t
    xor eax, eax
.t: mov [f_tag], rax
    mov [f_tlen], rcx
    test rax, rax
    jnz .t2
    mov qword [f_tlen], 0
.t2:
    mov rsi, r12
    mov rdx, r13
    lea rdi, [h_lm]
    call hdr_find
    cmp rcx, LM_MAX
    jbe .l
    xor eax, eax
.l: mov [f_lm], rax
    mov [f_llen], rcx
    test rax, rax
    jnz .l2
    mov qword [f_llen], 0
.l2:
    mov rsi, r12
    mov rdx, r13
    lea rdi, [h_cc]
    call hdr_find
    test rax, rax
    jz .noc
    mov rbx, rax
    push rcx
    mov rsi, rbx
    lea rdi, [k_nostore]
    call ci_find
    pop rcx
    test rax, rax
    jnz .never
    push rcx
    mov rsi, rbx
    lea rdi, [k_nocache]
    call ci_find
    pop rcx
    test rax, rax
    jnz .zero
    mov rsi, rbx
    lea rdi, [k_maxage]
    call ci_find
    test rax, rax
    jz .noc
    xor ecx, ecx                ; max-age=N
    xor edx, edx
.d: movzx esi, byte [rax]
    sub esi, '0'
    cmp esi, 9
    ja .de
    imul rcx, rcx, 10
    add rcx, rsi
    inc rax
    inc edx
    cmp edx, 10
    jb .d
.de:
    test edx, edx
    jz .noc
    mov rax, [c_now]
    add rax, rcx
    jmp .r
.noc:
    mov rsi, r12
    mov rdx, r13
    lea rdi, [h_exp]
    call hdr_find
    test rax, rax
    jz .heur
    mov rsi, rax
    lea rdx, [rax + rcx]
    call parse_date
    jc .zero                    ; Expires non valida ("0", "-1"): gia' scaduta
    jmp .r
.heur:
    mov rax, -2
    mov rsi, [f_lm]
    test rsi, rsi
    jz .r
    mov rdx, [f_llen]
    add rdx, rsi
    call parse_date
    jc .zero
    mov rcx, [c_now]
    sub rcx, rax
    jle .zero
    mov rax, rcx
    xor edx, edx
    mov ecx, 10
    div rcx
    cmp rax, 86400
    jbe .h2
    mov eax, 86400
.h2:
    add rax, [c_now]
    jmp .r
.never:
    mov rax, -1
    jmp .r
.zero:
    xor eax, eax
.r: pop rbx
    ret

cache_put:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    cmp qword [cbase], 0
    je .r
    mov r14, rdi                ; indirizzo
    mov r15, rsi                ; risposta
    mov rbp, rdx
    call c_len
    cmp ecx, URL_MAX
    jae .r
    cmp rbp, C_ONE
    ja .r
    cmp rbp, 16
    jb .r
    cmp dword [r15], 'HTTP'
    jne .r
    cmp dword [r15 + 8], ' 200'
    jne .r
    mov r12, r15                ; fine delle intestazioni
    lea rax, [r15 + rbp - 3]
.h: cmp r12, rax
    jae .r
    cmp dword [r12], 0x0A0D0A0D
    je .he
    inc r12
    jmp .h
.he:
    lea r13, [r12 + 2]
    mov r12, r15
    mov rsi, r12
    mov rdx, r13
    lea rdi, [h_setck]
    call hdr_find
    test rax, rax
    jnz .r
    mov rsi, r12
    mov rdx, r13
    lea rdi, [h_vary]
    call hdr_find
    test rax, rax
    jz .nov
    cmp rcx, 15                 ; solo "Accept-Encoding"
    jne .r
    mov rsi, rax
    lea rdi, [k_ae]
    call ci_find
    test rax, rax
    jz .r
.nov:
    call c_time
    call c_fresh
    cmp rax, -1
    je .r
    cmp rax, -2
    jne .x
    xor eax, eax
.x: mov rbx, rax                ; scadenza
    cmp rax, [c_now]
    jg .ok
    mov rax, [f_tlen]
    or rax, [f_llen]
    jz .r                       ; gia' scaduta e senza validatori: inutile
.ok:
    call c_lock
    mov rdi, r14
    call c_len
    push rbx
    call c_find
    jc .new
    mov dword [rbx + E_USED], 0 ; la vecchia versione se ne va
.new:
    pop rbx
    mov r8, [cbase]             ; posto libero, o il piu' vecchio
    lea rdx, [r8 + C_TABLE]
    xor r9d, r9d                ; migliore
    mov r10, -1
    xor ecx, ecx
.f: cmp dword [rdx + E_USED], 0
    je .free
    cmp [rdx + E_SEQ], r10
    jae .fn
    mov r10, [rdx + E_SEQ]
    mov r9, rdx
.fn:
    add rdx, C_ENT
    inc ecx
    cmp ecx, C_MAX
    jb .f
    mov rdx, r9
.free:
    mov rax, [r8 + 8]           ; spazio dei dati
    add rax, rbp
    cmp rax, C_DATA
    jbe .room
    lea rdi, [r8 + C_TABLE]     ; finito: si ricomincia da vuota
    mov ecx, C_MAX
.clr:
    mov dword [rdi + E_USED], 0
    add rdi, C_ENT
    dec ecx
    jnz .clr
    mov qword [r8 + 8], 0
    lea rdx, [r8 + C_TABLE]
.room:
    inc qword [r8 + 16]
    mov rax, [r8 + 16]
    mov [rdx + E_SEQ], rax
    mov [rdx + E_EXP], rbx
    mov rax, [r8 + 8]
    mov [rdx + E_OFF], rax
    mov [rdx + E_LEN], rbp
    lea rdi, [r8 + C_DOFF]
    add rdi, rax
    add rax, rbp
    add rax, 15
    and rax, -16
    mov [r8 + 8], rax
    mov rsi, r15
    mov rcx, rbp
    rep movsb
    mov rdi, r14
    call c_len
    mov [rdx + E_ULEN], ecx
    lea rdi, [rdx + E_URL]
    mov rsi, r14
    rep movsb
    mov rcx, [f_tlen]
    mov [rdx + E_TLEN], cx
    lea rdi, [rdx + E_TAG]
    mov rsi, [f_tag]
    rep movsb
    mov rcx, [f_llen]
    mov [rdx + E_LLEN], cx
    lea rdi, [rdx + E_LM]
    mov rsi, [f_lm]
    rep movsb
    mov dword [rdx + E_USED], 1
    call c_unlock
.r: pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

cache_touch:
    push rbx
    push r12
    push r13
    cmp qword [cbase], 0
    je .r
    mov r12, rsi
    lea r13, [rsi + rdx]
    call c_time
    call c_fresh
    test rax, rax
    jle .r                      ; nessuna nuova scadenza (o no-store): resta com'era
    mov r8, rax
    call c_entry
    jc .u
    mov [rbx + E_EXP], r8
.u: call c_unlock
.r: pop r13
    pop r12
    pop rbx
    ret
