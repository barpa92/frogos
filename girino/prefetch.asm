; =============================================================================
;  Girino - prefetch.asm: le risorse di una pagina si scaricano in parallelo
;
;  Dopo l'analisi dell'HTML si raccolgono gli indirizzi di fogli di stile, script e
;  immagini; un processo figlio per risorsa (fork: ognuno col suo TLS, perche' lo stato
;  di tls.asm e' globale) chiama il solito fetch e manda il risultato al padre su una
;  pipe; fino a PF_PAR figli insieme. Il resto di Girino resta sincrono: fetch() prende
;  da qui cio' che e' gia' arrivato (pf_take) e lo consuma.
;
;  Sulla pipe: dword esito (1 bene, 0 errore), dword n, n byte (indirizzo finale se bene,
;  messaggio d'errore se no), poi il corpo fino alla chiusura.
; =============================================================================
bits 64
%include "g.inc"

extern palloc, memcpy_, cstr_len, fetch, url_resolve, get_attr, cur_url, net_msg, final_url, kc_drop

PF_MAX      equ 128             ; risorse per pagina
PF_PAR      equ 6               ; download contemporanei (come i browser per sito)
PF_CAP      equ (24 << 20) + 4096 ; il massimo di una risposta, piu' l'intestazione
PF_WAIT     equ 60000           ; ms al massimo per tutto il precaricamento
; un elemento della tabella
E_URL       equ 0               ; indirizzo (stringa C)
E_STATE     equ 8               ; 0 vuoto/consumato, 1 in attesa, 2 in corso, 3 pronto
E_FD        equ 12
E_PID       equ 16
E_BUF       equ 24              ; mmap di PF_CAP byte
E_LEN       equ 32
E_SIZE      equ 40

section .bss
pf_tab:     resb PF_MAX * E_SIZE
pf_n:       resd 1
pf_running: resd 1
pf_url:     resb 2048
pf_fds:     resd 2
pf_poll:    resq PF_PAR + 1     ; pollfd (8 byte ciascuno)
pf_idx:     resq PF_PAR + 1     ; elemento di ogni pollfd
pf_start:   resq 2              ; timespec dell'inizio
pf_now:     resq 2

section .rodata
a_rel:      db "rel", 0
a_href:     db "href", 0
a_src:      db "src", 0
k_sheet:    db "stylesheet"

section .text
extern bg_on
global pf_put
global pf_page, pf_take, pf_reset

; ----------------------------------------------------------------------------
; pf_page: rdi = radice del documento appena analizzato: raccoglie e scarica
pf_page:
    push rbx
    push r12
    mov r12, rdi
    call pf_reset
    mov rbx, r12                ; visita in profondita' senza ricorsione
.v:
    test rbx, rbx
    jz .run
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    jne .kids                   ; il documento non e' un elemento, ma ha figli
    mov rdi, rbx
    call pf_node
.kids:
    mov rax, [rbx + N_FIRST]
    test rax, rax
    jz .next
    mov rbx, rax
    jmp .v
.next:                          ; il fratello seguente, o quello di un antenato
    cmp rbx, r12
    je .run
    mov rax, [rbx + N_NEXT]
    test rax, rax
    jnz .sib
    mov rbx, [rbx + N_PARENT]
    test rbx, rbx
    jz .run
    jmp .next
.sib:
    mov rbx, rax
    jmp .v
.run:
    call pf_run
    pop r12
    pop rbx
    ret

; pf_node: rdi = elemento: se e' un foglio di stile, uno script o un'immagine, lo mette in coda
pf_node:
    push rbx
    mov rbx, rdi
    mov eax, [rbx + N_TAG]
    lea rsi, [a_src]
    cmp eax, T_SCRIPT
    je .attr
    cmp eax, T_IMG
    je .img
    cmp eax, T_LINK
    jne .out
    lea rsi, [a_rel]            ; <link rel="... stylesheet ...">
    call get_attr
    test rax, rax
    jz .out
    cmp rdx, 10
    jb .out
    lea rcx, [rax + rdx - 10]
.s:
    cmp rax, rcx
    ja .out
    mov rdi, rax
    lea rsi, [k_sheet]
    push rcx
    mov ecx, 10
    repe cmpsb
    pop rcx
    je .sheet
    inc rax
    jmp .s
.img:                           ; con i serventi le immagini arrivano dopo, a pagina gia' mostrata
    cmp dword [bg_on], 0
    jne .out
    jmp .attr
.sheet:
    lea rsi, [a_href]
.attr:
    mov rdi, rbx
    call get_attr
    test rax, rax
    jz .out
    test rdx, rdx
    jz .out
    cmp rdx, 2000
    ja .out
    lea rdi, [pf_url]
    lea rsi, [cur_url]
    mov rcx, rdx
    mov rdx, rax
    call url_resolve
    mov eax, [pf_url]           ; solo http e https: i file si leggono subito
    or eax, 0x20202020
    cmp eax, 'http'
    jne .out
    lea rdi, [pf_url]
    call pf_add
.out:
    pop rbx
    ret

; pf_add: rdi = indirizzo: in coda se non c'e' gia'
pf_add:
    push rbx
    push r12
    mov r12, rdi
    mov eax, [pf_n]
    cmp eax, PF_MAX
    jae .out
    call pf_find
    test rax, rax
    jnz .out
    mov rdi, r12
    call cstr_len
    push rax
    lea rdi, [rax + 1]
    call palloc
    pop rdx
    mov rdi, rax
    mov rsi, r12
    call memcpy_                ; palloc da' memoria a zero: il terminatore c'e'
    mov ecx, [pf_n]
    imul rbx, rcx, E_SIZE
    add rbx, pf_tab
    mov [rbx + E_URL], rax
    mov dword [rbx + E_STATE], 1
    inc dword [pf_n]
.out:
    pop r12
    pop rbx
    ret

; pf_find: rdi = indirizzo -> rax = elemento con quell'indirizzo (0 se non c'e')
pf_find:
    push rbx
    push r12
    mov r12, rdi
    lea rbx, [pf_tab]
    mov ecx, [pf_n]
.l:
    test ecx, ecx
    jz .no
    mov rsi, [rbx + E_URL]
    mov rdi, r12
.c:
    mov al, [rdi]
    cmp al, [rsi]
    jne .n
    test al, al
    jz .yes
    inc rdi
    inc rsi
    jmp .c
.n:
    add rbx, E_SIZE
    dec ecx
    jmp .l
.yes:
    mov rax, rbx
    jmp .out
.no:
    xor eax, eax
.out:
    pop r12
    pop rbx
    ret

; ----------------------------------------------------------------------------
; pf_run: fa partire i figli e raccoglie i risultati finche' non e' tutto arrivato
pf_run:
    push rbx
    push r12
    push r13
    push r14
    mov edi, 1                  ; CLOCK_MONOTONIC
    lea rsi, [pf_start]
    SYS 228
.loop:
    ; nuovi figli finche' c'e' posto
    lea rbx, [pf_tab]
    mov r12d, [pf_n]
.st:
    test r12d, r12d
    jz .poll
    cmp dword [pf_running], PF_PAR
    jae .poll
    cmp dword [rbx + E_STATE], 1
    jne .stn
    mov rdi, rbx
    call pf_spawn
.stn:
    add rbx, E_SIZE
    dec r12d
    jmp .st
.poll:
    cmp dword [pf_running], 0
    je .done
    xor r13d, r13d              ; pollfd usati
    lea rbx, [pf_tab]
    mov r12d, [pf_n]
.pf:
    test r12d, r12d
    jz .pw
    cmp dword [rbx + E_STATE], 2
    jne .pfn
    mov eax, [rbx + E_FD]
    mov [pf_poll + r13 * 8], eax
    mov dword [pf_poll + r13 * 8 + 4], 1    ; POLLIN
    mov [pf_idx + r13 * 8], rbx
    inc r13d
.pfn:
    add rbx, E_SIZE
    dec r12d
    jmp .pf
.pw:
    call pf_elapsed             ; troppo tempo: si ferma tutto (i fetch avranno gia' i loro tempi massimi)
    cmp rax, PF_WAIT
    jae .giveup
    lea rdi, [pf_poll]
    mov esi, r13d
    mov edx, 1000
    SYS 7
    test eax, eax
    jle .loop
    xor r14d, r14d
.rd:
    cmp r14d, r13d
    jae .loop
    movzx eax, word [pf_poll + r14 * 8 + 6]  ; revents
    test eax, eax
    jz .rdn
    mov rdi, [pf_idx + r14 * 8]
    call pf_read
.rdn:
    inc r14d
    jmp .rd
.giveup:
    lea rbx, [pf_tab]
    mov r12d, [pf_n]
.gl:
    test r12d, r12d
    jz .done
    cmp dword [rbx + E_STATE], 2
    jne .gn
    mov rdi, rbx
    call pf_kill
    mov dword [rbx + E_STATE], 0
.gn:
    add rbx, E_SIZE
    dec r12d
    jmp .gl
.done:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

pf_elapsed:                     ; -> rax = ms da pf_start
    mov edi, 1
    lea rsi, [pf_now]
    SYS 228
    mov rax, [pf_now]
    sub rax, [pf_start]
    imul rax, rax, 1000
    mov rcx, [pf_now + 8]
    sub rcx, [pf_start + 8]
    sar rcx, 20                 ; nanosecondi -> circa millisecondi
    add rax, rcx
    ret

; pf_spawn: rdi = elemento in attesa: pipe, memoria, fork
pf_spawn:
    push rbx
    mov rbx, rdi
    mov dword [rbx + E_STATE], 0    ; se qualcosa va storto resta un fetch normale
    xor edi, edi
    mov esi, PF_CAP
    mov edx, 3                  ; PROT_READ | PROT_WRITE
    mov r10d, 0x4022            ; MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE
    mov r8, -1
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    ja .out
    mov [rbx + E_BUF], rax
    mov qword [rbx + E_LEN], 0
    lea rdi, [pf_fds]
    SYS 22                      ; pipe
    test eax, eax
    jnz .unmap
    SYS 57                      ; fork
    test eax, eax
    js .fail
    jz .child
    mov [rbx + E_PID], eax
    mov edi, [pf_fds + 4]       ; il padre non scrive
    SYS 3
    mov eax, [pf_fds]
    mov [rbx + E_FD], eax
    mov dword [rbx + E_STATE], 2
    inc dword [pf_running]
.out:
    pop rbx
    ret
.fail:
    mov edi, [pf_fds]
    SYS 3
    mov edi, [pf_fds + 4]
    SYS 3
.unmap:
    mov rdi, [rbx + E_BUF]
    mov esi, PF_CAP
    SYS 11
    mov qword [rbx + E_BUF], 0
    jmp .out
.child:                         ; --- nel figlio: il solito fetch, poi tutto sulla pipe
    mov edi, [pf_fds]
    SYS 3
    mov dword [pf_n], 0         ; il figlio non usa la tabella (fetch non deve trovarci nulla)
    call kc_drop                ; ne' la connessione tenuta aperta dal padre
    mov rdi, [rbx + E_URL]
    call fetch
    push rax
    push rdx
    sub rsp, 16
    mov dword [rsp], 1
    test rax, rax
    jnz .ok
    mov dword [rsp], 0
    mov rsi, [net_msg]
    jmp .txt
.ok:
    mov rsi, [final_url]
.txt:
    xor eax, eax
    test rsi, rsi
    jz .tl
    push rsi
    mov rdi, rsi
    call cstr_len
    pop rsi
.tl:
    mov [rsp + 4], eax
    mov [rsp + 8], rsi
    mov rsi, rsp                ; intestazione
    mov edx, 8
    call .write
    mov rsi, [rsp + 8]          ; testo
    mov edx, [rsp + 4]
    call .write
    cmp dword [rsp], 0
    je .exit
    mov rsi, [rsp + 24]         ; corpo
    mov rdx, [rsp + 16]
    call .write
.exit:
    xor edi, edi
    SYS 231                     ; exit_group: niente buffer del padre da svuotare
.write:                         ; rsi, rdx: tutto, anche a pezzi
    test rdx, rdx
    jz .wr
    mov edi, [pf_fds + 4]
    push rsi
    push rdx
    SYS 1
    pop rdx
    pop rsi
    test rax, rax
    jle .wr
    add rsi, rax
    sub rdx, rax
    jmp .write
.wr:
    ret

; pf_read: rdi = elemento in corso: legge cio' che c'e'; alla chiusura e' pronto
pf_read:
    push rbx
    mov rbx, rdi
    mov edi, [rbx + E_FD]
    mov rsi, [rbx + E_BUF]
    add rsi, [rbx + E_LEN]
    mov edx, PF_CAP
    sub rdx, [rbx + E_LEN]
    jz .full
    SYS 0
    test rax, rax
    jle .eof
    add [rbx + E_LEN], rax
    jmp .out
.full:                          ; oltre il massimo: si tiene cio' che c'e' (come fetch, che tronca)
    mov rdi, rbx
    call pf_kill
    jmp .ready
.eof:
    mov edi, [rbx + E_FD]
    SYS 3
    mov edi, [rbx + E_PID]
    xor esi, esi
    xor edx, edx
    xor r10d, r10d
    SYS 61                      ; wait4: niente zombi
    dec dword [pf_running]
.ready:
    mov dword [rbx + E_STATE], 0
    cmp qword [rbx + E_LEN], 8  ; un'intestazione completa?
    jb .out
    mov rax, [rbx + E_BUF]
    mov ecx, [rax + 4]
    add rcx, 8
    cmp rcx, [rbx + E_LEN]
    ja .out
    mov dword [rbx + E_STATE], 3
.out:
    pop rbx
    ret

; pf_kill: rdi = elemento in corso: ferma il figlio
pf_kill:
    push rbx
    mov rbx, rdi
    mov edi, [rbx + E_PID]
    mov esi, 9                  ; SIGKILL
    SYS 62
    mov edi, [rbx + E_FD]
    SYS 3
    mov edi, [rbx + E_PID]
    xor esi, esi
    xor edx, edx
    xor r10d, r10d
    SYS 61
    dec dword [pf_running]
    pop rbx
    ret

; ----------------------------------------------------------------------------
; pf_take: rdi = indirizzo -> CF = 0 se era stato precaricato: rax = dati (0 se errore,
; net_msg spiega), rdx = lunghezza, final_url impostato. CF = 1: non c'e', si scarica.
pf_take:
    push rbx
    push r12
    push r13
    call pf_find
    test rax, rax
    jz .miss
    cmp dword [rax + E_STATE], 3
    jne .miss
    mov rbx, rax
    mov dword [rbx + E_STATE], 0    ; si consuma
    mov r12, [rbx + E_BUF]
    mov r13d, [r12 + 4]         ; lunghezza del testo
    lea rdi, [r13 + 1]          ; il testo (indirizzo finale o messaggio) in una stringa C
    call palloc
    mov rdi, rax
    lea rsi, [r12 + 8]
    mov rdx, r13
    call memcpy_
    cmp dword [r12], 0
    jne .ok
    mov [net_msg], rax          ; errore: com'era nel figlio
    xor eax, eax
    xor edx, edx
    jmp .free
.ok:
    test r13, r13
    jz .nofin
    mov [final_url], rax
.nofin:
    mov rcx, [rbx + E_LEN]      ; il corpo nell'arena della pagina (i chiamanti lo modificano)
    sub rcx, 8
    sub rcx, r13
    push rcx
    lea rdi, [rcx + 16]
    call palloc
    pop rdx
    mov rdi, rax
    lea rsi, [r12 + r13 + 8]
    push rdx
    call memcpy_
    pop rdx
    mov rax, rdi
.free:
    push rax
    push rdx
    mov rdi, [rbx + E_BUF]
    mov esi, PF_CAP
    SYS 11
    mov qword [rbx + E_BUF], 0
    pop rdx
    pop rax
    clc
    jmp .out
.miss:
    stc
.out:
    pop r13
    pop r12
    pop rbx
    ret

; pf_put: rdi = indirizzo, rsi = indirizzo finale ("" = lo stesso), rdx = byte, rcx = quanti: arrivato da
; un servente (bg.asm), il prossimo fetch() di quell'indirizzo lo prende da qui
pf_put:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15, rcx
    call pf_find
    mov rbx, rax
    test rax, rax
    jnz .have
    mov ecx, [pf_n]             ; un posto gia' consumato, altrimenti uno nuovo
    lea rbx, [pf_tab]
.f:
    test ecx, ecx
    jz .new
    cmp dword [rbx + E_STATE], 0
    je .name
    add rbx, E_SIZE
    dec ecx
    jmp .f
.new:
    cmp dword [pf_n], PF_MAX
    jae .out
    inc dword [pf_n]
    mov qword [rbx + E_BUF], 0
.name:
    mov rdi, r12
    call cstr_len
    push rax
    lea rdi, [rax + 1]
    call palloc
    pop rdx
    mov [rbx + E_URL], rax
    mov rdi, rax
    mov rsi, r12
    call memcpy_
    mov dword [rbx + E_STATE], 0
.have:
    cmp dword [rbx + E_STATE], 0
    jne .out                    ; c'e' gia'
    cmp r15, PF_CAP - 4096
    ja .out
    cmp qword [rbx + E_BUF], 0
    jne .buf
    xor edi, edi
    mov esi, PF_CAP
    mov edx, 3
    mov r10d, 0x4022
    mov r8, -1
    xor r9d, r9d
    SYS 9
    cmp rax, -4096
    ja .out
    mov [rbx + E_BUF], rax
.buf:
    mov rdi, r13
    call cstr_len
    mov rdi, [rbx + E_BUF]
    mov dword [rdi], 1
    mov [rdi + 4], eax
    lea rcx, [rax + r15 + 8]
    mov [rbx + E_LEN], rcx
    add rdi, 8
    push rax
    push rdi
    mov rsi, r13
    mov rdx, rax
    call memcpy_
    pop rdi
    pop rax
    add rdi, rax
    mov rsi, r14
    mov rdx, r15
    call memcpy_
    mov dword [rbx + E_STATE], 3
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; pf_reset: si butta via la tabella (pagina nuova): figli fermati, memoria restituita
pf_reset:
    push rbx
    push r12
    lea rbx, [pf_tab]
    mov r12d, [pf_n]
.l:
    test r12d, r12d
    jz .z
    cmp dword [rbx + E_STATE], 2
    jne .m
    mov rdi, rbx
    call pf_kill
.m:
    mov rdi, [rbx + E_BUF]
    test rdi, rdi
    jz .n
    mov esi, PF_CAP
    SYS 11
.n:
    mov qword [rbx + E_BUF], 0
    mov dword [rbx + E_STATE], 0
    add rbx, E_SIZE
    dec r12d
    jmp .l
.z:
    mov dword [pf_n], 0
    mov dword [pf_running], 0
    pop r12
    pop rbx
    ret
