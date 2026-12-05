; =============================================================================
;  lib.inc - le fondamenta comuni di gracida (assemblatore) e giunco (linker).
;  Niente libreria C: chiamate di sistema Linux, memoria ad arena (si alloca
;  spostando un puntatore, non si libera mai), buffer che crescono, tabelle
;  hash, uscita su stdout/stderr con un piccolo buffer.
;  Convenzione: argomenti in rdi, rsi, rdx, rcx, r8, r9; risultato in rax;
;  rbx, rbp, r12-r15 si conservano (come la ABI System V).
; =============================================================================

SYS_READ    equ 0
SYS_WRITE   equ 1
SYS_OPEN    equ 2
SYS_CLOSE   equ 3
SYS_FSTAT   equ 5
SYS_LSEEK   equ 8
SYS_MMAP    equ 9
SYS_MUNMAP  equ 11
SYS_EXIT    equ 60
SYS_FCHMOD  equ 91

CHUNK       equ 64 << 20        ; l'arena cresce a blocchi (memoria pigra)

%macro SYS 1
    mov eax, %1
    syscall
%endmacro

; buffer che cresce: [ptr, len, cap]
BUF_PTR     equ 0
BUF_LEN     equ 8
BUF_CAP     equ 16
BUF_SIZE    equ 24

; voce di una tabella hash: i primi tre campi sono fissi
HE_NAME     equ 0
HE_LEN      equ 8
HE_HASH     equ 16
; tabella hash: [slot, maschera, quanti]
HT_SLOTS    equ 0
HT_MASK     equ 8
HT_COUNT    equ 16
HT_SIZE     equ 24

section .bss
alignb 8
heap_p:     resq 1
heap_end:   resq 1
argc_:      resq 1
argv_:      resq 1
errbuf:     resq 3

section .text

; mmap_anon(rdi = byte) -> rax (memoria pigra, azzerata)
mmap_anon:
    mov rsi, rdi
    xor edi, edi
    mov edx, 3                  ; PROT_READ | PROT_WRITE
    mov r10d, 0x4022            ; MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE
    mov r8, -1
    xor r9d, r9d
    SYS SYS_MMAP
    cmp rax, -4096
    ja .fail
    ret
.fail:
    lea rdi, [m_nomem]
    jmp die

; alloc(rdi = byte) -> rax: memoria azzerata, allineata a 16
alloc:
    add rdi, 15
    and rdi, -16
    mov rax, [heap_p]
    lea rdx, [rax + rdi]
    cmp rdx, [heap_end]
    ja .more
    mov [heap_p], rdx
    ret
.more:
    push rdi
    cmp rdi, CHUNK / 4
    jae .big
    mov edi, CHUNK
    call mmap_anon
    pop rdi
    lea rdx, [rax + CHUNK]
    mov [heap_end], rdx
    lea rdx, [rax + rdi]
    mov [heap_p], rdx
    ret
.big:                           ; pezzi grandi: una zona a parte
    pop rdi
    jmp mmap_anon

; memcpy(rdi = dst, rsi = src, rdx = n)
memcpy:
    mov rcx, rdx
    rep movsb
    ret

; memeq(rdi, rsi, rdx = n) -> ZF=1 se uguali
memeq:
    mov rcx, rdx
    repe cmpsb
    ret

; strlen(rdi) -> rax
strlen:
    mov rax, rdi
.l: cmp byte [rax], 0
    je .e
    inc rax
    jmp .l
.e: sub rax, rdi
    ret

; buf_need(rdi = buf, rsi = byte in piu') -> rax = puntatore alla fine (dove scrivere)
; Non cambia len: chi scrive poi aggiunge.
buf_need:
    mov rax, [rdi + BUF_LEN]
    add rax, rsi
    cmp rax, [rdi + BUF_CAP]
    ja .grow
    mov rax, [rdi + BUF_PTR]
    add rax, [rdi + BUF_LEN]
    ret
.grow:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, [rdi + BUF_CAP]
    add r12, r12
    cmp r12, rax
    jae .ok
    mov r12, rax
.ok:
    cmp r12, 256
    jae .ok2
    mov r12d, 256
.ok2:
    mov rdi, r12
    call alloc
    mov rsi, [rbx + BUF_PTR]
    mov rdi, rax
    mov [rbx + BUF_PTR], rax
    mov [rbx + BUF_CAP], r12
    mov rdx, [rbx + BUF_LEN]
    call memcpy
    mov rax, [rbx + BUF_PTR]
    add rax, [rbx + BUF_LEN]
    pop r12
    pop rbx
    ret

; buf_put(rdi = buf, rsi = dati, rdx = n)
buf_put:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rsi, rdx
    call buf_need
    mov rdi, rax
    mov rsi, r12
    mov rdx, r13
    call memcpy
    add [rbx + BUF_LEN], r13
    pop r13
    pop r12
    pop rbx
    ret

; buf_byte(rdi = buf, sil = byte)
buf_byte:
    push rsi
    push rdi
    mov esi, 1
    call buf_need
    pop rdi
    pop rsi
    mov [rax], sil
    inc qword [rdi + BUF_LEN]
    ret

; buf_zeros(rdi = buf, rsi = n)
buf_zeros:
    push rdi
    push rsi
    call buf_need
    pop rcx
    pop rdi
    add [rdi + BUF_LEN], rcx
    push rdi
    mov rdi, rax
    xor eax, eax
    rep stosb
    pop rdi
    ret

; buf_cstr(rdi = buf, rsi = stringa C)
buf_cstr:
    push rdi
    push rsi
    mov rdi, rsi
    call strlen
    mov rdx, rax
    pop rsi
    pop rdi
    jmp buf_put

; buf_dec(rdi = buf, rsi = numero con segno)
buf_dec:
    sub rsp, 40
    mov rax, rsi
    lea r8, [rsp + 32]
    xor r9d, r9d
    test rax, rax
    jns .pos
    neg rax
    inc r9d
.pos:
    mov ecx, 10
.l: xor edx, edx
    div rcx
    add dl, '0'
    dec r8
    mov [r8], dl
    test rax, rax
    jnz .l
    test r9d, r9d
    jz .w
    dec r8
    mov byte [r8], '-'
.w: mov rsi, r8
    lea rdx, [rsp + 32]
    sub rdx, r8
    call buf_put
    add rsp, 40
    ret

; buf_hex(rdi = buf, rsi = numero): esadecimale con 0x
buf_hex:
    sub rsp, 40
    mov rax, rsi
    lea r8, [rsp + 32]
.l: mov edx, eax
    and edx, 15
    movzx edx, byte [hexdig + rdx]
    dec r8
    mov [r8], dl
    shr rax, 4
    jnz .l
    dec r8
    mov byte [r8], 'x'
    dec r8
    mov byte [r8], '0'
    mov rsi, r8
    lea rdx, [rsp + 32]
    sub rdx, r8
    call buf_put
    add rsp, 40
    ret

; write_all(edi = fd, rsi = dati, rdx = n) -> rax = 0 o -errno
write_all:
    push rbx
    push r12
    push r13
    mov ebx, edi
    mov r12, rsi
    mov r13, rdx
.l: test r13, r13
    jz .ok
    mov edi, ebx
    mov rsi, r12
    mov rdx, r13
    SYS SYS_WRITE
    cmp rax, -4
    je .l                       ; EINTR
    test rax, rax
    js .out
    add r12, rax
    sub r13, rax
    jmp .l
.ok:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; err_flush: scrive su stderr quanto accumulato in errbuf
err_flush:
    mov edi, 2
    mov rsi, [errbuf + BUF_PTR]
    mov rdx, [errbuf + BUF_LEN]
    call write_all
    mov qword [errbuf + BUF_LEN], 0
    ret

; err_cstr(rdi = stringa C) / err_str(rdi, rsi = n) / err_dec(rdi) / err_char(dil)
err_cstr:
    mov rsi, rdi
    lea rdi, [errbuf]
    jmp buf_cstr
err_str:
    mov rdx, rsi
    mov rsi, rdi
    lea rdi, [errbuf]
    jmp buf_put
err_dec:
    mov rsi, rdi
    lea rdi, [errbuf]
    jmp buf_dec
err_char:
    mov esi, edi
    lea rdi, [errbuf]
    jmp buf_byte

; die(rdi = messaggio C): stampa "prog: messaggio" ed esce con 1
die:
    push rdi
    lea rdi, [progname]
    call err_cstr
    lea rdi, [m_colon]
    call err_cstr
    pop rdi
    call err_cstr
    mov edi, 10
    call err_char
    call err_flush
    mov edi, 1
    SYS SYS_EXIT

; exit(edi)
exit_:
    push rdi
    call err_flush
    pop rdi
    SYS SYS_EXIT

; read_file(rdi = percorso C) -> rax = dati (con uno 0 in fondo), rdx = lunghezza;
; rax < 0 = -errno
read_file:
    push rbx
    push r12
    push r13
    sub rsp, 144
    xor esi, esi                ; O_RDONLY
    xor edx, edx
    SYS SYS_OPEN
    test rax, rax
    js .out
    mov ebx, eax
    mov edi, eax
    mov rsi, rsp
    SYS SYS_FSTAT
    test rax, rax
    js .close
    mov r12, [rsp + 48]         ; st_size
    lea rdi, [r12 + 16]
    call alloc
    mov r13, rax
    xor r8d, r8d                ; letti finora
.rd:
    cmp r8, r12
    jae .done
    mov edi, ebx
    lea rsi, [r13 + r8]
    mov rdx, r12
    sub rdx, r8
    push r8
    SYS SYS_READ
    pop r8
    cmp rax, -4
    je .rd
    test rax, rax
    js .close
    jz .done
    add r8, rax
    jmp .rd
.done:
    mov byte [r13 + r8], 0
    mov r12, r8
    mov edi, ebx
    SYS SYS_CLOSE
    mov rax, r13
    mov rdx, r12
    jmp .out
.close:
    push rax
    mov edi, ebx
    SYS SYS_CLOSE
    pop rax
.out:
    add rsp, 144
    pop r13
    pop r12
    pop rbx
    ret

; write_file(rdi = percorso C, rsi = dati, rdx = n, ecx = permessi) -> rax = 0 o -errno
write_file:
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13, rdx
    mov edx, ecx
    mov esi, 0x241              ; O_WRONLY | O_CREAT | O_TRUNC
    SYS SYS_OPEN
    test rax, rax
    js .out
    mov ebx, eax
    mov edi, eax
    mov rsi, r12
    mov rdx, r13
    call write_all
    push rax
    mov edi, ebx
    SYS SYS_CLOSE
    pop rax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; hash(rdi = dati, rsi = n) -> rax (FNV-1a a 64 bit)
hash:
    mov rax, 0xcbf29ce484222325
    mov rdx, 0x100000001b3
    test rsi, rsi
    jz .e
.l: movzx ecx, byte [rdi]
    xor rax, rcx
    imul rax, rdx
    inc rdi
    dec rsi
    jnz .l
.e: ret

; ht_init(rdi = tabella, esi = capacita' iniziale, potenza di 2)
ht_init:
    push rdi
    push rsi
    mov edi, esi
    shl rdi, 3
    call alloc
    pop rsi
    pop rdi
    mov [rdi + HT_SLOTS], rax
    dec esi
    mov [rdi + HT_MASK], rsi
    mov qword [rdi + HT_COUNT], 0
    ret

; ht_find(rdi = tabella, rsi = nome, rdx = lunghezza, rcx = hash) -> rax = voce o 0
ht_find:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov r15, [rdi + HT_SLOTS]
    mov rbx, rcx
    mov r8, [rdi + HT_MASK]
.l: and rbx, r8
    mov rax, [r15 + rbx * 8]
    test rax, rax
    jz .out
    cmp [rax + HE_HASH], r14
    jne .next
    cmp [rax + HE_LEN], r13
    jne .next
    push rax
    mov rdi, [rax + HE_NAME]
    mov rsi, r12
    mov rdx, r13
    call memeq
    pop rax
    je .out
.next:
    inc rbx
    jmp .l
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ht_add(rdi = tabella, rsi = voce): la voce non deve esserci gia'
ht_add:
    mov rax, [rdi + HT_COUNT]
    inc rax
    mov [rdi + HT_COUNT], rax
    add rax, rax
    cmp rax, [rdi + HT_MASK]
    jbe .put
    push rsi
    call ht_grow
    pop rsi
.put:
    mov r8, [rdi + HT_SLOTS]
    mov r9, [rdi + HT_MASK]
    mov rax, [rsi + HE_HASH]
.l: and rax, r9
    cmp qword [r8 + rax * 8], 0
    je .free
    inc rax
    jmp .l
.free:
    mov [r8 + rax * 8], rsi
    ret

; ht_grow(rdi = tabella): raddoppia
ht_grow:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, [rdi + HT_SLOTS]
    mov r13, [rdi + HT_MASK]
    lea rdi, [r13 + 1]
    shl rdi, 4
    call alloc
    mov [rbx + HT_SLOTS], rax
    lea rcx, [r13 + r13 + 1]
    mov [rbx + HT_MASK], rcx
    xor edx, edx
.l: cmp rdx, r13
    ja .done
    mov rsi, [r12 + rdx * 8]
    test rsi, rsi
    jz .n
    mov rax, [rsi + HE_HASH]
.p: and rax, rcx
    mov r8, [rbx + HT_SLOTS]
    cmp qword [r8 + rax * 8], 0
    je .f
    inc rax
    jmp .p
.f: mov [r8 + rax * 8], rsi
.n: inc rdx
    jmp .l
.done:
    mov rdi, rbx
    pop r13
    pop r12
    pop rbx
    ret

; lower(dil) -> al minuscolo
; streq_ci(rdi, rsi, rdx) -> ZF se uguali senza badare a maiuscole
streq_ci:
    test rdx, rdx
    jz .eq
.l: movzx eax, byte [rdi]
    movzx ecx, byte [rsi]
    or eax, 0x20
    or ecx, 0x20
    cmp eax, ecx
    jne .ne
    inc rdi
    inc rsi
    dec rdx
    jnz .l
.eq:
    xor eax, eax
    ret
.ne:
    or eax, 1                   ; ZF = 0
    ret

; cstr_eq(rdi, rsi): due stringhe C uguali? ZF
cstr_eq:
.l: mov al, [rdi]
    cmp al, [rsi]
    jne .ne
    test al, al
    jz .eq
    inc rdi
    inc rsi
    jmp .l
.eq:
    xor eax, eax
.ne:
    ret

section .rodata
hexdig:     db "0123456789abcdef"
m_nomem:    db "memoria esaurita", 0
m_colon:    db ": ", 0
