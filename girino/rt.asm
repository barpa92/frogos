; =============================================================================
;  Girino - rt.asm: le fondamenta. Niente libreria C: chiamate di sistema,
;  memoria "ad arena" e poche funzioni per stringhe e numeri.
;  Una pagina web vive in un'arena: si alloca spostando un puntatore, non si
;  libera mai un pezzo alla volta, e cambiando pagina l'arena torna vuota in
;  un colpo solo (madvise: le pagine tornano al sistema, e tornano a zero).
; =============================================================================
bits 64
%include "g.inc"

ARENA_SIZE  equ 512 << 20       ; spazio di indirizzi, non memoria: le pagine arrivano all'uso
PERM_SIZE   equ 16 << 20

section .data
global gc_data_start
gc_data_start: dq 0

section .bss
global page_base, page_ptr, scr_base, scr_ptr, perm_base, perm_ptr
perm_base:  resq 1
page_base:  resq 1
page_ptr:   resq 1
page_lim:   resq 1              ; fine dell'arena della pagina
scr_lim:    resq 1
perm_ptr:   resq 1
ast_base:   resq 1              ; arena dell'albero sintattico del JS: non la legge il GC (vedi aalloc)
ast_ptr:    resq 1
ast_lim:    resq 1
keep_blk:   resq 1              ; ast_keep: blocco corrente (nell'arena della pagina) e posti usati
keep_n:     resq 1
scr_base:   resq 1
scr_ptr:    resq 1
out_len:    resq 1
out_buf:    resb 4096
num_buf:    resb 32

section .rodata
m_full:     db "girino: memoria della pagina esaurita", 0

section .text
global salloc, scratch_reset
global rt_init, palloc, aalloc, ast_keep, perm_alloc, page_reset, out_str, out_cstr, out_num, out_char, out_flush
global mem_eq, cstr_len, read_file, utf8_next, parse_uint, fatal, memcpy_, lower_buf, str_eq_c

extern gc_init, gc_reset
rt_init:
    call gc_init
    xor edi, edi
    mov esi, ARENA_SIZE
    mov edx, 3                  ; PROT_READ | PROT_WRITE
    mov r10d, 0x4022            ; MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE
    mov r8, -1
    xor r9d, r9d
    SYS 9
    mov [page_base], rax
    mov [page_ptr], rax
    add rax, ARENA_SIZE
    mov [page_lim], rax
    xor edi, edi
    mov esi, PERM_SIZE
    mov edx, 3
    mov r10d, 0x4022
    mov r8, -1
    xor r9d, r9d
    SYS 9
    mov [perm_ptr], rax
    mov [perm_base], rax
    xor edi, edi
    mov esi, ARENA_SIZE
    mov edx, 3
    mov r10d, 0x4022
    mov r8, -1
    xor r9d, r9d
    SYS 9
    mov [scr_base], rax
    mov [scr_ptr], rax
    add rax, ARENA_SIZE
    mov [scr_lim], rax
    xor edi, edi
    mov esi, ARENA_SIZE
    mov edx, 3
    mov r10d, 0x4022
    mov r8, -1
    xor r9d, r9d
    SYS 9
    mov [ast_base], rax
    mov [ast_ptr], rax
    add rax, ARENA_SIZE
    mov [ast_lim], rax
    ret

; aalloc: come palloc, nell'arena dell'albero sintattico. Il GC non la legge (era piu' grande dello heap
; stesso su YouTube e si rileggeva a ogni raccolta): ci vanno solo nodi che puntano ad altri nodi, a
; numeri e a stringhe internalizzate (vive per la tabella); i valori del GC si tengono con ast_keep
aalloc:
    mov rax, [ast_ptr]
    add rdi, 15
    and rdi, -16
    add rdi, rax
    mov [ast_ptr], rdi
    cmp rdi, [ast_lim]
    ja arena_full
    ret

; ast_keep: rax = valore del GC citato da un nodo dell'albero -> resta vivo quanto la pagina
; (lo si scrive in un blocco dell'arena della pagina, che il GC legge). Conserva tutti i registri
ast_keep:
    push rdi
    push rcx
    mov rcx, [keep_n]
    test rcx, rcx
    jz .new
    cmp rcx, 511
    jb .put
.new:
    push rax
    mov edi, 4096
    call palloc
    mov [keep_blk], rax
    pop rax
    xor ecx, ecx
.put:
    mov rdi, [keep_blk]
    mov [rdi + rcx * 8], rax
    inc rcx
    mov [keep_n], rcx
    pop rcx
    pop rdi
    ret

; salloc: come palloc, ma nell'arena "di lavoro": stili calcolati e lista di
; disegno, che si rifanno da capo a ogni impaginazione
salloc:
    mov rax, [scr_ptr]
    add rdi, 15
    and rdi, -16
    add rdi, rax
    mov [scr_ptr], rdi
    cmp rdi, [scr_lim]
    ja arena_full
    ret

; arena esaurita: meglio fermarsi con un messaggio che scrivere oltre
arena_full:
    lea rsi, [m_full]
    jmp fatal

scratch_reset:
    mov rdi, [scr_base]
    mov rsi, [scr_ptr]
    sub rsi, rdi
    jz .ret
    add rsi, 4095
    and rsi, -4096
    mov edx, 4
    SYS 28
    mov rax, [scr_base]
    mov [scr_ptr], rax
.ret:
    ret

; palloc: rdi = byte -> rax = memoria a zero, allineata a 16, nell'arena della pagina
palloc:
    mov rax, [page_ptr]
    add rdi, 15
    and rdi, -16
    add rdi, rax
    mov [page_ptr], rdi
    cmp rdi, [page_lim]
    ja arena_full
    ret

; perm_alloc: come palloc, ma resta finche' vive il programma
perm_alloc:
    mov rax, [perm_ptr]
    add rdi, 15
    and rdi, -16
    add rdi, rax
    mov [perm_ptr], rdi
    ret

; page_reset: l'arena della pagina torna vuota (e a zero)
page_reset:
    mov rdi, [page_base]
    mov rsi, [page_ptr]
    sub rsi, rdi
    jz .ret
    add rsi, 4095
    and rsi, -4096
    mov edx, 4                  ; MADV_DONTNEED
    SYS 28
    mov rax, [page_base]
    mov [page_ptr], rax
.ret:
    mov qword [keep_n], 0
    mov rdi, [ast_base]
    mov rsi, [ast_ptr]
    sub rsi, rdi
    jz .ar
    add rsi, 4095
    and rsi, -4096
    mov edx, 4
    SYS 28
    mov rax, [ast_base]
    mov [ast_ptr], rax
.ar:
    jmp gc_reset

; --- uscita su stdout, con un piccolo buffer ------------------------------------
out_flush:
    push rdi
    push rsi
    push rdx
    push rcx
    push r11
    mov rdx, [out_len]
    test rdx, rdx
    jz .done
    mov edi, 1
    mov rsi, out_buf
    SYS 1
    mov qword [out_len], 0
.done:
    pop r11
    pop rcx
    pop rdx
    pop rsi
    pop rdi
    ret

out_char:                       ; al
    push rcx
    mov rcx, [out_len]
    mov [out_buf + rcx], al
    inc rcx
    mov [out_len], rcx
    cmp rcx, 4096
    pop rcx
    jb .ret
    call out_flush
.ret:
    ret

out_str:                        ; rsi = testo, rdx = lunghezza
    push rsi
    push rdx
    push rax
.l:
    test rdx, rdx
    jz .done
    mov al, [rsi]
    call out_char
    inc rsi
    dec rdx
    jmp .l
.done:
    pop rax
    pop rdx
    pop rsi
    ret

out_cstr:                       ; rsi = testo terminato da 0
    push rsi
    push rax
.l:
    mov al, [rsi]
    test al, al
    jz .done
    call out_char
    inc rsi
    jmp .l
.done:
    pop rax
    pop rsi
    ret

out_num:                        ; rax = intero con segno
    push rax
    push rcx
    push rdx
    push rsi
    test rax, rax
    jns .pos
    push rax
    mov al, '-'
    call out_char
    pop rax
    neg rax
.pos:
    lea rsi, [num_buf + 31]
    mov ecx, 10
.d:
    xor edx, edx
    div rcx
    add dl, '0'
    dec rsi
    mov [rsi], dl
    test rax, rax
    jnz .d
    lea rdx, [num_buf + 31]
    sub rdx, rsi
    call out_str
    pop rsi
    pop rdx
    pop rcx
    pop rax
    ret

; fatal: rsi = messaggio -> stampato, e il programma finisce
fatal:
    call out_cstr
    mov al, 10
    call out_char
    call out_flush
    mov edi, 1
    SYS 60

; --- memoria e stringhe -----------------------------------------------------------
; mem_eq: rdi, rsi = due zone, rdx = lunghezza -> eax = 1 se uguali
mem_eq:
    mov rcx, rdx
    xor eax, eax
    repe cmpsb
    sete al
    ret

; str_eq_c: rdi = testo, rdx = lunghezza, rsi = stringa C -> eax = 1 se uguali
str_eq_c:
    xor ecx, ecx
.l:
    mov al, [rsi + rcx]
    cmp rcx, rdx
    je .end
    test al, al
    jz .no
    cmp al, [rdi + rcx]
    jne .no
    inc rcx
    jmp .l
.end:
    test al, al
    sete al
    movzx eax, al
    ret
.no:
    xor eax, eax
    ret

cstr_len:                       ; rdi -> rax
    xor eax, eax
.l:
    cmp byte [rdi + rax], 0
    je .ret
    inc rax
    jmp .l
.ret:
    ret

memcpy_:                        ; rdi = dest, rsi = sorgente, rdx = byte (tiene rdi, rsi)
    push rdi
    push rsi
    mov rcx, rdx
    rep movsb
    pop rsi
    pop rdi
    ret

; lower_buf: rdi = testo, rdx = lunghezza -> in minuscolo, sul posto
lower_buf:
    xor ecx, ecx
.l:
    cmp rcx, rdx
    jae .ret
    mov al, [rdi + rcx]
    cmp al, 'A'
    jb .n
    cmp al, 'Z'
    ja .n
    or byte [rdi + rcx], 0x20
.n:
    inc rcx
    jmp .l
.ret:
    ret

; utf8_next: rsi = testo, rdx = fine -> eax = carattere Unicode, rsi avanzato
utf8_next:
    movzx eax, byte [rsi]
    inc rsi
    cmp al, 0x80
    jb .ret
    cmp al, 0xC0
    jb .bad
    mov ecx, 1
    cmp al, 0xE0
    jb .lead
    mov ecx, 2
    cmp al, 0xF0
    jb .lead
    mov ecx, 3
.lead:
    push rbx
    mov ebx, 0x3F
    shr ebx, cl
    and eax, ebx
.cont:
    cmp rsi, rdx
    jae .done
    movzx ebx, byte [rsi]
    mov r8d, ebx
    and r8d, 0xC0
    cmp r8d, 0x80
    jne .done
    and ebx, 0x3F
    shl eax, 6
    or eax, ebx
    inc rsi
    dec ecx
    jnz .cont
.done:
    pop rbx
    ret
.bad:
    mov eax, '?'
.ret:
    ret

; parse_uint: rsi = testo, rdx = fine -> rax = numero, rsi dopo le cifre, ecx = cifre lette
parse_uint:
    xor eax, eax
    xor ecx, ecx
.l:
    cmp rsi, rdx
    jae .ret
    movzx r8d, byte [rsi]
    sub r8d, '0'
    cmp r8d, 9
    ja .ret
    imul rax, rax, 10
    add rax, r8
    inc rsi
    inc ecx
    jmp .l
.ret:
    ret

; read_file: rdi = percorso (stringa C) -> rax = contenuto nell'arena, rdx = byte
; (rax = 0 se non si puo' aprire)
read_file:
    push rbx
    push r12
    push r13
    xor esi, esi
    xor edx, edx
    SYS 2
    test rax, rax
    js .fail
    mov ebx, eax
    mov r12, [page_ptr]
    mov r13, r12
.l:
    mov edi, ebx
    mov rsi, r13
    mov edx, 65536
    SYS 0
    test rax, rax
    jle .eof
    add r13, rax
    jmp .l
.eof:
    mov edi, ebx
    SYS 3
    mov rdx, r13
    sub rdx, r12
    lea rdi, [rdx + 16]         ; uno zero in fondo, e l'arena avanza
    call palloc
    mov rax, r12
    jmp .out
.fail:
    xor eax, eax
    xor edx, edx
.out:
    pop r13
    pop r12
    pop rbx
    ret
