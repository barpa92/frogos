; =============================================================================
;  Girino - gc.asm: memoria dei valori JS con raccolta dei rifiuti.
;  Heap a classi di dimensione (pagine da 4 KiB), oggetti grandi a pagine intere.
;  Raccolta "mark & sweep" conservativa e non spostante: le radici (pile, registri,
;  dati del programma, arene) sono lette come se ogni parola potesse essere un
;  puntatore -- grezzo o con i tag NaN-box delle stringhe/oggetti.
;  I collegamenti delle liste libere sono scarti dall'inizio dell'heap (mai puntatori).
; =============================================================================
bits 64
%include "g.inc"

HEAP_SIZE   equ 2 << 30         ; spazio di indirizzi: le pagine arrivano all'uso
HEAP_SOFT   equ 640 << 20       ; oltre, si raccoglie piu' spesso invece di crescere
MAXPAGES    equ HEAP_SIZE >> 12
MSTACK_N    equ 4 << 20
SPANS_N     equ MAXPAGES / 2 + 1 ; tratti liberi: tutti (al peggio una pagina si' e una no)
SPAN_BIG    equ 8               ; da 8 pagine in su stanno in testa all'elenco
GEN_STACK_SZ equ 256*1024
JS_STACK_SZ  equ 40*1024*1024
G_STACK_O   equ 48
G_STATE_O   equ 16
G_SAVED_O   equ 0
G_CALLER_O  equ 8
G_PREV_O    equ 120
G_REG_O     equ 128
PTRMASK     equ 0x0000FFFFFFFFFFFF
MIN_THRESH  equ 16 << 20

section .data
csize:      dw 0, 16, 32, 48, 64, 96, 128, 192, 256, 384, 512, 768, 1024, 1536, 2048
align 8
%macro RCP 1-*                  ; floor(2^32 / dimensione) + 1: x / d = (x * rcp) >> 32, esatto per x < 4096
  %rep %0
    dq (1 << 32) / %1 + 1
    %rotate 1
  %endrep
%endmacro
crcp:       dq 0
            RCP 16, 32, 48, 64, 96, 128, 192, 256, 384, 512, 768, 1024, 1536, 2048

section .rodata
m_heap:     db "girino: memoria JavaScript della pagina esaurita", 10
m_heap_l    equ $ - m_heap

section .bss
global gc_since, gc_count, gc_top, gc_live, heap_base, os_stack_top, gc_last, gc_lcls
heap_base:  resq 1
gc_top:     resq 1              ; prima pagina mai usata
gc_hint:    resq 1
gc_since:   resq 1
gc_thresh:  resq 1
gc_count:   resq 1
gc_live:    resq 1
gc_last:    resq 1
gc_strmode: resq 1
spans:      resq 1
sp_n:       resq 1
gc_lcls:    resq 1
os_stack_top: resq 1
fl:         resq 16             ; liste libere, per classe (0..13)
pg_class:   resq 1
pg_aux:     resq 1
markmap:    resq 1
mstack:     resq 1
cmap:       resb 136

extern js_stack_top, stack_saved, cur_gen, gen_reg, gc_data_start, _end
extern page_base, page_ptr, scr_base, scr_ptr, perm_base, perm_ptr

section .text
global galloc_str, gc_init, galloc, gc_reset, gc_collect, gc_free_last

%macro MMAP 1                   ; %1 = byte -> rax
    xor edi, edi
    mov rsi, %1
    mov edx, 3
    mov r10d, 0x4022
    mov r8, -1
    xor r9d, r9d
    SYS 9
%endmacro

gc_init:
    MMAP HEAP_SIZE
    mov [heap_base], rax
    MMAP MAXPAGES
    mov [pg_class], rax
    MMAP MAXPAGES*4
    mov [pg_aux], rax
    MMAP HEAP_SIZE >> 4
    mov [markmap], rax
    MMAP MSTACK_N*8
    mov [mstack], rax
    MMAP SPANS_N*8
    mov [spans], rax
    mov qword [gc_top], 1
    mov qword [gc_hint], 1
    mov qword [gc_thresh], MIN_THRESH
    ; cmap[g] = classe per (g*16) byte, g = 0..128
    xor ecx, ecx                ; g
    mov edx, 1                  ; classe (1-based)
.g:
    movzx eax, word [csize + rdx*2]
    mov esi, ecx
    shl esi, 4
.up:
    cmp esi, eax
    jbe .ok
    inc edx
    movzx eax, word [csize + rdx*2]
    jmp .up
.ok:
    lea eax, [rdx - 1]
    mov [cmap + rcx], al
    inc ecx
    cmp ecx, 129
    jb .g
    ret

; gc_reset: l'heap torna vuoto (cambio pagina)
gc_reset:
    inc qword [gc_count]
    mov rsi, [gc_top]
    cmp rsi, 1
    jbe .z
    push rsi
    shl rsi, 12
    mov rdi, [heap_base]
    mov edx, 4
    SYS 28
    mov rsi, [rsp]
    add rsi, 4095
    and rsi, -4096
    mov rdi, [pg_class]
    mov edx, 4
    SYS 28
    mov rsi, [rsp]
    shl rsi, 2
    add rsi, 4095
    and rsi, -4096
    mov rdi, [pg_aux]
    mov edx, 4
    SYS 28
    pop rsi
.z:
    xor eax, eax
    lea rdi, [fl]
    mov ecx, 16
.f:
    mov [rdi + rcx*8 - 8], rax
    dec ecx
    jnz .f
    mov qword [gc_top], 1
    mov qword [sp_n], 0
    mov qword [gc_since], 0
    mov qword [gc_last], 0
    mov qword [gc_thresh], MIN_THRESH
    ret

; galloc: rdi = byte -> rax = blocco a zero (16 allineato). Conserva tutti i registri tranne rax, rdi
galloc:
    cmp rdi, 2048
    ja galloc_large
    push rcx
    push rdx
    add rdi, 15
    shr rdi, 4
    movzx ecx, byte [cmap + rdi]
    movzx edx, word [csize + rcx*2 + 2]
    mov rax, [gc_since]
    add rax, rdx
    mov [gc_since], rax
    cmp rax, [gc_thresh]
    ja .gc
.retry:
    mov rax, [fl + rcx*8]
    test rax, rax
    jz .refill
    add rax, [heap_base]
    mov rdi, [rax]
    mov [fl + rcx*8], rdi
    mov [gc_last], rax
    mov [gc_lcls], rcx
    mov rdi, rax
    xor eax, eax
    mov ecx, edx
    shr ecx, 4
.z:
    mov [rdi], rax
    mov [rdi + 8], rax
    add rdi, 16
    dec ecx
    jnz .z
    mov rax, rdi
    sub rax, rdx
    pop rdx
    pop rcx
    ret
.gc:
    call gc_collect_keep
    jmp .retry
.refill:
    call gc_refill
    jmp .retry

; gc_collect_keep: come gc_collect, ma conserva rcx/rdx (usati dal chiamante veloce)
gc_collect_keep:
    push rcx
    push rdx
    call gc_collect
    pop rdx
    pop rcx
    ret

; gc_refill: ecx = classe (0-based): prende una pagina e la riempie di blocchi liberi. Conserva rcx, rdx
gc_refill:
    push rcx
    push rdx
    push rsi
    push r8
    push r9
    mov r8, rcx
    mov ecx, 1
    call find_pages
    lea ecx, [r8d + 1]
    mov rsi, [pg_class]
    mov [rsi + rax], cl
    movzx esi, word [csize + rcx*2]
    mov rcx, rax
    shl rcx, 12
    mov eax, 4096
    xor edx, edx
    div esi
    dec eax
.l:
    mov edx, eax
    imul rdx, rsi
    add rdx, rcx
    mov rdi, rdx
    add rdi, [heap_base]
    mov r9, [fl + r8*8]
    mov [rdi], r9
    mov [fl + r8*8], rdx
    dec eax
    jns .l
    pop r9
    pop r8
    pop rsi
    pop rdx
    pop rcx
    ret

; find_pages: ecx = n pagine -> rax = prima pagina, rdx = 1 se la memoria va azzerata. Clobbera rcx, rsi, rdi
; Prima i "vuoti" lasciati dall'ultima raccolta (elenco di tratti: inizio << 20 | lunghezza), poi la cima.
find_pages:
    push r8
    push r9
    call find_pages_b
    test rax, rax
    jz .full
.ok:
    pop r9
    pop r8
    ret
.full:                          ; heap pieno: si raccoglie e si riprova, poi ci si ferma con un messaggio
    call gc_collect
    call find_pages_b
    test rax, rax
    jnz .ok
    mov edi, 2
    lea rsi, [m_heap]
    mov edx, m_heap_l
    SYS 1
    mov edi, 71
    SYS 231
find_pages_b:
    mov rsi, [spans]
    mov rdi, [sp_n]
    xor eax, eax
    cmp ecx, 1                  ; una pagina: dall'ultimo tratto, senza cercare
    jne .s
    test rdi, rdi
    jz .top
    lea rax, [rdi - 1]
.s:
    cmp rax, rdi
    jae .top
    mov rdx, [rsi + rax*8]
    mov r8d, edx
    and r8d, 0xFFFFF            ; lunghezza
    cmp r8d, ecx
    jae .take
    inc rax
    jmp .s
.take:
    shr rdx, 20                 ; inizio
    sub r8d, ecx
    jz .gone
    lea r9, [rdx + rcx]         ; nuovo inizio
    shl r9, 20
    or r9, r8
    mov [rsi + rax*8], r9
    jmp .got
.gone:
    dec rdi
    mov r9, [rsi + rdi*8]
    mov [rsi + rax*8], r9
    mov [sp_n], rdi
.got:
    mov rax, rdx
    mov edx, 1
    ret
.top:
    mov rax, [gc_top]
    lea rdx, [rax + rcx]
    cmp rdx, MAXPAGES
    jbe .ext
    xor eax, eax
    ret
.ext:
    mov [gc_top], rdx
    xor edx, edx
    ret

; galloc_str: come galloc, ma per i dati di una stringa: se grande non si azzera e non si scandisce
galloc_str:
    cmp rdi, 2048
    jbe galloc
    mov byte [gc_strmode], 1
galloc_large:
    push rcx
    push rdx
    push rsi
    push r8
    push r9
    push r10
    push r11
    movzx r11d, byte [gc_strmode]
    mov byte [gc_strmode], 0
    add rdi, 4095
    shr rdi, 12
    mov r8, rdi                 ; pagine
    mov rax, rdi
    shl rax, 12
    add rax, [gc_since]
    mov [gc_since], rax
    cmp rax, [gc_thresh]
    jbe .nogc
    call gc_collect
.nogc:
    mov ecx, r8d
    call find_pages
    mov r9, rax
    mov rsi, [pg_class]
    mov rdi, [pg_aux]
    mov byte [rsi + rax], 15
    mov [rdi + rax*4], r8d
    test r11d, r11d
    jz .nf
    or dword [rdi + rax*4], 0x80000000   ; dati di stringa: nessun puntatore dentro
.nf:
    mov rcx, 1
.m:
    cmp rcx, r8
    jae .md
    lea r10, [rax + rcx]
    mov byte [rsi + r10], 16
    mov [rdi + r10*4], eax
    inc rcx
    jmp .m
.md:
    mov rdi, r9
    shl rdi, 12
    add rdi, [heap_base]
    mov qword [gc_last], 0
    test r11d, r11d
    jnz .hdr
    test edx, edx
    jz .nz
    mov rcx, r8
    shl rcx, 9
    xor eax, eax
    rep stosq
    mov rdi, r9
    shl rdi, 12
    add rdi, [heap_base]
    jmp .nz
.hdr:                         ; stringa grande: solo l'intestazione va azzerata
    mov qword [rdi], 0
    mov qword [rdi + 8], 0
.nz:
    mov rax, rdi
    pop r11
    pop r10
    pop r9
    pop r8
    pop rsi
    pop rdx
    pop rcx
    ret

; gc_free_last: rdi = blocco. Se e' l'ultimo allocato, torna subito alla lista libera
gc_free_last:
    cmp rdi, [gc_last]
    jne .r
    mov rax, [gc_lcls]
    mov rcx, rdi
    sub rcx, [heap_base]
    mov rdx, [fl + rax*8]
    mov [rdi], rdx
    mov [fl + rax*8], rcx
    mov qword [gc_last], 0
    movzx ecx, word [csize + rax*2 + 2]
    sub [gc_since], rcx
.r:
    ret

; ---------------------------------------------------------------------------------
gc_collect:
    push rax
    push rbx
    push rcx
    push rdx
    push rsi
    push rdi
    push rbp
    push r8
    push r9
    push r10
    push r11
    push r12
    push r13
    push r14
    push r15
    call gc_run
    pop r15
    pop r14
    pop r13
    pop r12
    pop r11
    pop r10
    pop r9
    pop r8
    pop rbp
    pop rdi
    pop rsi
    pop rdx
    pop rcx
    pop rbx
    pop rax
    ret

; gc_range: rdi = da, rsi = a (esclusi) -> segna tutto quel che sembra un puntatore e svuota la pila
gc_range:
    call gc_scan
    jmp gc_drain

; gc_scan: segna i candidati in [rdi, rsi)
gc_scan:
    mov r8, [heap_base]
    mov r9, [gc_top]
    shl r9, 12
    mov r14, PTRMASK
    nop
.l:
    cmp rdi, rsi
    jae .r
    mov rax, [rdi]
    add rdi, 8
    mov rdx, rax
    shr rdx, 48
    jz .p
    cmp edx, 0xFFFA
    je .t
    cmp edx, 0xFFFB
    jne .l
.t:
    and rax, r14
.p:
    mov rcx, rax
    sub rcx, r8
    cmp rcx, r9
    jae .l
    call mark_off
    jmp .l
.r:
    ret

; mark_off: rcx = scarto nell'heap
mark_off:
    mov r10, rcx
    shr rcx, 12
    mov rax, [pg_class]
    movzx edx, byte [rax + rcx]
    test edx, edx
    jz .ret
    cmp edx, 15
    jae .large
    movzx r11d, word [csize + rdx*2]
    mov eax, r10d
    and eax, 4095
    imul rax, [crcp + rdx*8]    ; indice del blocco, senza div
    shr rax, 32
    imul eax, r11d
    lea ecx, [rax + r11]
    cmp ecx, 4096
    ja .ret
    mov rcx, r10
    and rcx, -4096
    add rcx, rax
    jmp .mark
.large:
    je .head
    mov rax, [pg_aux]
    mov eax, [rax + rcx*4]
    mov rcx, rax
    shl rcx, 12
    jmp .mark
.head:
    mov rcx, r10
    and rcx, -4096
.mark:
    mov rax, rcx
    shr rax, 4
    mov rdx, [markmap]
    cmp byte [rdx + rax], 0
    jne .ret
    mov byte [rdx + rax], 1
    mov rax, [mstack]
    lea rdx, [rax + MSTACK_N*8]
    cmp r13, rdx
    jb .push
    mov edi, 72
    SYS 60
.push:
    mov [r13], rcx
    add r13, 8
.ret:
    ret

gc_drain:
    push rbx
    push r12
.d:
    cmp r13, [mstack]
    jbe .done
    sub r13, 8
    mov rbx, [r13]              ; scarto del blocco
    mov rax, rbx
    shr rax, 12
    mov rcx, [pg_class]
    movzx edx, byte [rcx + rax]
    cmp edx, 15
    je .big
    movzx r12d, word [csize + rdx*2]
    jmp .sc
.big:
    mov rcx, [pg_aux]
    mov r12d, [rcx + rax*4]
    test r12d, r12d
    js .d                       ; dati di stringa: niente da scandire
    shl r12, 12
.sc:
    mov rdi, rbx
    add rdi, [heap_base]
    lea rsi, [rdi + r12]
    call gc_scan
    jmp .d
.done:
    pop r12
    pop rbx
    ret

; gc_main_from: rdi = rsp della parte "principale" -> segna le pile principale e di sistema
gc_main_from:
    mov rax, [js_stack_top]
    test rax, rax
    jz .os
    add rax, 64                 ; fine della pila grande
    lea rdx, [rax - JS_STACK_SZ]
    cmp rdi, rdx
    jb .os
    cmp rdi, rax
    jae .os
    mov rsi, rax
    push rdi
    call gc_range
    pop rdi
    mov rdi, [stack_saved]
    test rdi, rdi
    jz .ret
.os:
    mov rsi, [os_stack_top]
    test rsi, rsi
    jz .ret
    cmp rdi, rsi
    jae .ret
    jmp gc_range
.ret:
    ret

gc_run:
    mov r13, [mstack]
    inc qword [gc_count]
    ; --- pila corrente
    lea rdi, [rsp + 8]
    mov rbx, [cur_gen]
    test rbx, rbx
    jnz .ingen
    call gc_main_from
    jmp .gens
.ingen:
    mov rsi, [rbx + G_STACK_O]
    add rsi, GEN_STACK_SZ
    call gc_range
    mov rax, rbx
.out:
    mov rcx, [rax + G_PREV_O]
    test rcx, rcx
    jz .outd
    mov rax, rcx
    jmp .out
.outd:
    mov rdi, [rax + G_CALLER_O]
    call gc_main_from
.gens:
    mov rbx, [gen_reg]
.g:
    test rbx, rbx
    jz .data
    cmp rbx, [cur_gen]
    je .gn
    mov rdi, [rbx + G_STACK_O]
    test rdi, rdi
    jz .gn
    lea rsi, [rdi + GEN_STACK_SZ]
    cmp dword [rbx + G_STATE_O], 1
    jne .full
    mov rdi, [rbx + G_SAVED_O]
.full:
    call gc_range
.gn:
    mov rbx, [rbx + G_REG_O]
    jmp .g
.data:
    lea rdi, [gc_data_start]
    lea rsi, [_end]
    call gc_range
    lea rdi, [gc_data_start + 4]    ; le variabili a 32 bit sfalsano l'allineamento
    lea rsi, [_end - 4]
    call gc_range
    mov rdi, [page_base]
    mov rsi, [page_ptr]
    call gc_range
    mov rdi, [scr_base]
    mov rsi, [scr_ptr]
    call gc_range
    mov rdi, [perm_base]
    mov rsi, [perm_ptr]
    call gc_range
    ; --- sweep
    xor eax, eax
    lea rdi, [fl]
    mov ecx, 16
.fz:
    mov [rdi + rcx*8 - 8], rax
    dec ecx
    jnz .fz
    mov qword [gc_last], 0
    xor r12d, r12d              ; byte vivi
    mov rbx, 1                  ; pagina
.pg:
    cmp rbx, [gc_top]
    jae .end
    mov rax, [pg_class]
    movzx edx, byte [rax + rbx]
    test edx, edx
    jz .next
    cmp edx, 16
    je .next
    cmp edx, 15
    je .large
    ; piccola: edx = classe 1-based
    movzx esi, word [csize + rdx*2]     ; dimensione
    mov ebp, edx
    mov eax, 4096
    xor edx, edx
    div esi
    mov r15d, eax               ; blocchi
    mov rdi, [markmap]
    mov r8, rbx
    shl r8, 8                   ; indice granulo del primo blocco
    mov r9d, esi
    shr r9d, 4                  ; granuli per blocco
    ; passata 1: contare
    xor ecx, ecx
    xor edx, edx
    mov r10, r8
.c1:
    cmp edx, r15d
    jae .c1d
    cmp byte [rdi + r10], 0
    je .c1n
    inc ecx
.c1n:
    add r10, r9
    inc edx
    jmp .c1
.c1d:
    test ecx, ecx
    jnz .keep
    mov rax, [pg_class]
    mov byte [rax + rbx], 0
    jmp .next
.keep:
    ; passata 2 (blocchi dall'ultimo al primo)
    mov eax, r15d
    dec eax
.c2:
    mov edx, eax
    imul rdx, r9
    lea r10, [r8 + rdx]
    cmp byte [rdi + r10], 0
    je .free
    mov byte [rdi + r10], 0
    add r12, rsi
    jmp .c2n
.free:
    mov rdx, rax
    imul rdx, rsi
    mov r11, rbx
    shl r11, 12
    add r11, rdx                ; scarto del blocco
    lea rcx, [rbp - 1]
    mov rdx, [fl + rcx*8]
    mov r10, r11
    add r10, [heap_base]
    mov [r10], rdx
    mov [fl + rcx*8], r11
.c2n:
    dec eax
    jns .c2
    jmp .next
.large:
    mov rax, [pg_aux]
    mov r15d, [rax + rbx*4]     ; pagine
    and r15d, 0x7FFFFFFF
    mov rdi, [markmap]
    mov r8, rbx
    shl r8, 8
    cmp byte [rdi + r8], 0
    je .lfree
    mov byte [rdi + r8], 0
    mov rax, r15
    shl rax, 12
    add r12, rax
    lea rbx, [rbx + r15 - 1]
    jmp .next
.lfree:
    mov rsi, [pg_class]
    add rsi, rbx
    xor ecx, ecx
.lf:
    mov byte [rsi + rcx], 0
    inc ecx
    cmp ecx, r15d
    jb .lf
    cmp r15d, 256
    jb .lskip
    push rbx
    mov rdi, rbx
    shl rdi, 12
    add rdi, [heap_base]
    mov esi, r15d
    shl rsi, 12
    mov edx, 4
    SYS 28
    pop rbx
.lskip:
    lea rbx, [rbx + r15 - 1]
.next:
    inc rbx
    jmp .pg
.end:
    ; elenco dei tratti liberi
    mov rsi, [pg_class]
    mov rdi, [spans]
    xor r8d, r8d                ; quanti
    xor r10d, r10d              ; di cui grandi
    mov rbx, 1
    mov r9, [gc_top]
.sp:
    cmp rbx, r9
    jae .spd
    cmp byte [rsi + rbx], 0
    jne .spn
    mov rcx, rbx                ; inizio tratto
.sp2:
    inc rbx
    cmp rbx, r9
    jae .sp3
    cmp byte [rsi + rbx], 0
    je .sp2
.sp3:
    mov rdx, rbx
    sub rdx, rcx                ; lunghezza
    shl rcx, 20
    or rcx, rdx
    cmp edx, SPAN_BIG
    jb .spa
    mov rax, [rdi + r10*8]      ; il primo dei piccoli va in fondo
    mov [rdi + r10*8], rcx
    inc r10d
    cmp r8d, r10d
    jb .spg
    mov rcx, rax
.spa:
    mov [rdi + r8*8], rcx
.spg:
    inc r8d
    jmp .sp
.spn:
    inc rbx
    jmp .sp
.spd:
    mov [sp_n], r8
    mov [gc_live], r12
    mov rax, r12                ; prossima raccolta dopo 1,5 volte la memoria viva (almeno 16 MB):
    shr rax, 1                  ; con la soglia uguale alla memoria viva, su YouTube (100 MB vivi)
    add rax, r12                ; le raccolte erano quasi un terzo del tempo
    mov rcx, HEAP_SOFT          ; vicino al tetto la soglia scende, ma non sotto meta' del vivo
    sub rcx, r12
    mov rdx, r12
    shr rdx, 1
    cmp rcx, rdx
    cmovl rcx, rdx
    cmp rax, rcx
    cmova rax, rcx
    cmp rax, MIN_THRESH
    jae .th
    mov eax, MIN_THRESH
.th:
    mov [gc_thresh], rax
    mov qword [gc_since], 0
    ret

; gc_blk_cap: rdi = inizio di un blocco dell'heap -> rax = byte disponibili nel blocco (0 se fuori dall'heap).
; Lo usa l'accumulo delle stringhe (s += x) per crescere sul posto. Conserva tutto tranne rax
global gc_blk_cap
gc_blk_cap:
    push rcx
    push rdx
    mov rax, rdi
    sub rax, [heap_base]
    jb .no
    mov rcx, HEAP_SIZE          ; 2 GB non sta in un immediato con segno
    cmp rax, rcx
    jae .no
    test eax, 15
    jnz .no
    mov rdx, rax
    shr rdx, 12                 ; pagina
    mov rcx, [pg_class]
    movzx ecx, byte [rcx + rdx]
    test ecx, ecx
    jz .no
    cmp ecx, 15
    je .large
    movzx eax, word [csize + rcx*2]
    jmp .out
.large:
    test eax, 4095
    jnz .no
    mov rcx, [pg_aux]
    mov eax, [rcx + rdx*4]
    and eax, 0x7fffffff
    shl rax, 12
    jmp .out
.no:
    xor eax, eax
.out:
    pop rdx
    pop rcx
    ret
