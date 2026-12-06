; =============================================================================
;  gr_sym.inc - gracida: simboli e sezioni.
;  Ogni passata ridefinisce tutte le etichette; se un valore cambia rispetto
;  alla passata prima ([changed]) serve un'altra passata. L'ordine in cui i
;  simboli vengono definiti nell'ultima passata e' quello della tabella ELF.
; =============================================================================

; simbolo
SY_VAL      equ 24              ; valore (offset nella sezione o costante)
SY_SECT     equ 32              ; sezione (0 = assoluto)
SY_KIND     equ 40              ; SK_*
SY_FLAGS    equ 41              ; SF_*
SY_PASS     equ 44              ; passata in cui e' stato definito
SY_INDEX    equ 48              ; indice nella .symtab
SY_STROFF   equ 52              ; posizione del nome nella .strtab
SY_CSIZE    equ 56              ; common: dimensione
SY_CALIGN   equ 64              ; common: allineamento
SY_SIZE     equ 72

SK_UNDEF    equ 0
SK_DEF      equ 1
SK_EXTERN   equ 2
SK_COMMON   equ 3

SF_GLOBAL   equ 1
SF_USED     equ 2
SF_EXTDECL  equ 4               ; dichiarato extern
SF_EMIT     equ 8               ; gia' nella lista di questa passata

; sezione
SE_DATA     equ 24              ; buffer dei byte (solo progbits)
SE_OFF      equ 48              ; posizione corrente ($ - $$)
SE_REL      equ 56              ; buffer delle rilocazioni (RL_SIZE l'una)
SE_TYPE     equ 80              ; 1 = progbits, 8 = nobits
SE_FLAGS    equ 84              ; SHF_*
SE_ALIGN    equ 88
SE_INDEX    equ 96              ; indice della sezione nel file ELF
SE_SYMIDX   equ 100             ; indice del simbolo della sezione
SE_NUM      equ 104             ; ordine di dichiarazione
SE_SHNAME   equ 108             ; posizione del nome in .shstrtab
SE_START    equ 112             ; -f bin: indirizzo di partenza
SE_FOFF     equ 120             ; posizione nel file
SE_RELIDX   equ 128             ; nome della .rela in .shstrtab
SE_NLAB     equ 132             ; etichette definite qui (passata 1)
SE_IMPL     equ 136             ; 1 = .text implicita, non ancora dichiarata
SE_SIZE     equ 144

SHF_WRITE   equ 1
SHF_ALLOC   equ 2
SHF_EXEC    equ 4
SHF_TLS     equ 0x400

; rilocazione
RL_OFF      equ 0
RL_TYPE     equ 8
RL_SYM      equ 16              ; puntatore: sezione (RL_ISSEC = 1) o simbolo
RL_ADD      equ 24
RL_ISSEC    equ 32
RL_SIZE     equ 40

MAXSECT     equ 256

section .bss
alignb 8
symtab:     resq 3              ; tabella hash dei simboli
secttab:    resq 3              ; tabella hash delle sezioni
sections:   resq MAXSECT        ; in ordine di dichiarazione
nsect:      resq 1
cur_sect:   resq 1              ; 0 = absolute
abs_off:    resq 1              ; posizione nella zona absolute
abs_base:   resq 1              ; inizio della zona absolute ($$)
emitlist:   resq 3              ; BUF di puntatori a simboli, nell'ordine di definizione
pass:       resq 1
changed:    resq 1
last_lab:   resq 1              ; ultima etichetta non locale (per .locali)
last_lablen: resq 1
nmbuf:      resb 1024           ; nome completo di un'etichetta locale

section .text

sym_init:
    lea rdi, [symtab]
    mov esi, 4096
    call ht_init
    lea rdi, [secttab]
    mov esi, 64
    jmp ht_init

; sym_fullname(rdi = nome, rsi = lunghezza) -> rdi, rsi: con il prefisso
; dell'ultima etichetta se il nome inizia con un solo punto
sym_fullname:
    cmp byte [rdi], '.'
    jne .ok
    cmp rsi, 1
    jbe .loc
    cmp byte [rdi + 1], '.'
    je .ok                      ; ..@ e simili: nomi speciali, senza prefisso
.loc:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    mov rdx, [last_lablen]
    lea rax, [rdx + rsi]
    cmp rax, 1000
    ja .long
    lea rdi, [nmbuf]
    mov rsi, [last_lab]
    call memcpy
    mov rsi, r12
    mov rdx, r13
    call memcpy                 ; rdi e' gia' avanti
    lea rsi, [nmbuf]
    sub rdi, rsi
    mov rsi, rdi
    lea rdi, [nmbuf]
.long:
    pop r13
    pop r12
    pop rbx
.ok:
    ret

; sym_get(rdi = nome, rsi = lunghezza) -> rax = simbolo (creato se manca)
sym_get:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    call hash
    mov rbx, rax
    lea rdi, [symtab]
    mov rsi, r12
    mov rdx, r13
    mov rcx, rbx
    call ht_find
    test rax, rax
    jnz .out
    lea rdi, [r13 + SY_SIZE + 1]
    call alloc
    push rax
    lea rdi, [rax + SY_SIZE]
    mov [rax + HE_NAME], rdi
    mov [rax + HE_LEN], r13
    mov [rax + HE_HASH], rbx
    mov rsi, r12
    mov rdx, r13
    call memcpy
    mov rsi, [rsp]
    lea rdi, [symtab]
    call ht_add
    pop rax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; sym_define(rdi = simbolo, rsi = sezione o 0, rdx = valore)
sym_define:
    mov rax, [pass]
    cmp [rdi + SY_PASS], eax
    je .redef
    mov [rdi + SY_PASS], eax
    cmp byte [rdi + SY_KIND], SK_DEF
    jne .chg
    cmp [rdi + SY_SECT], rsi
    jne .chg
    cmp [rdi + SY_VAL], rdx
    je .same
.chg:
    mov qword [changed], 1
.same:
    cmp byte [rdi + SY_KIND], SK_EXTERN
    jne .def
    and byte [rdi + SY_FLAGS], ~SF_EXTDECL
.def:
    mov byte [rdi + SY_KIND], SK_DEF
    mov [rdi + SY_SECT], rsi
    mov [rdi + SY_VAL], rdx
    jmp emit_sym
.redef:
    cmp [rdi + SY_SECT], rsi    ; stessa definizione (es. equ ripetuto): niente errore
    jne .err
    cmp [rdi + SY_VAL], rdx
    je .r
.err:
    mov rsi, rdi
    lea rdi, [e_redef]
    jmp asm_error_sym
.r: ret

; emit_sym(rdi = simbolo): in coda alla lista di questa passata
emit_sym:
    test byte [rdi + SY_FLAGS], SF_EMIT
    jnz .r
    or byte [rdi + SY_FLAGS], SF_EMIT
    mov rsi, rdi
    push rdi
    lea rdi, [emitlist]
    push rsi
    mov esi, 8
    call buf_need
    pop rsi
    mov [rax], rsi
    add qword [emitlist + BUF_LEN], 8
    pop rdi
.r: ret

; set_label(rdi = nome, rsi = lunghezza): etichetta qui ($)
; aggiorna l'ultima etichetta non locale
set_label:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    call sym_fullname
    call sym_get
    mov rbx, rax
    ; un nome che non inizia con '.' (e non e' ..@) diventa la base delle locali
    cmp byte [r12], '.'
    je .nobase
    mov [last_lab], r12
    mov [last_lablen], r13
    mov rdi, r12                ; il nome deve restare valido: copia nell'arena
    mov rdi, [rbx + HE_NAME]
    mov [last_lab], rdi
.nobase:
    mov rdi, rbx
    mov rsi, [cur_sect]
    test rsi, rsi
    jz .abs
    mov rdx, [rsi + SE_OFF]
    inc dword [rsi + SE_NLAB]
    call sym_define
    jmp .out
.abs:
    mov rdx, [abs_off]
    call sym_define
.out:
    mov rax, rbx
    pop r13
    pop r12
    pop rbx
    ret

; sect_find(rdi = nome, rsi = lunghezza) -> rax = sezione o 0
sect_find:
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    call hash
    mov rcx, rax
    lea rdi, [secttab]
    mov rsi, r12
    mov rdx, r13
    call ht_find
    pop r13
    pop r12
    ret

; sect_new(rdi = nome, rsi = lunghezza) -> rax: sezione nuova con gli attributi
; predefiniti secondo il nome
sect_new:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    lea rdi, [r13 + SE_SIZE + 1]
    call alloc
    mov rbx, rax
    lea rdi, [rax + SE_SIZE]
    mov [rbx + HE_NAME], rdi
    mov [rbx + HE_LEN], r13
    mov rsi, r12
    mov rdx, r13
    call memcpy
    mov rdi, r12
    mov rsi, r13
    call hash
    mov [rbx + HE_HASH], rax
    lea rdi, [secttab]
    mov rsi, rbx
    call ht_add
    mov rax, [nsect]
    cmp rax, MAXSECT
    jae .full
    mov [sections + rax * 8], rbx
    mov [rbx + SE_NUM], eax
    inc qword [nsect]
    ; attributi predefiniti
    mov dword [rbx + SE_TYPE], 1
    mov dword [rbx + SE_FLAGS], SHF_ALLOC
    mov qword [rbx + SE_ALIGN], 1
    lea r8, [sect_defaults]
.d: movzx ecx, byte [r8]
    test ecx, ecx
    jz .done
    cmp rcx, r13
    jne .dn
    push rcx
    push r8
    lea rdi, [r8 + 1]
    mov rsi, r12
    mov rdx, rcx
    call memeq
    pop r8
    pop rcx
    jne .dn
    movzx eax, byte [r8 + rcx + 1]
    mov [rbx + SE_TYPE], eax
    movzx eax, word [r8 + rcx + 2]
    mov [rbx + SE_FLAGS], eax
    movzx eax, word [r8 + rcx + 4]
    mov [rbx + SE_ALIGN], rax
    jmp .done
.dn:
    lea r8, [r8 + rcx + 7]
    jmp .d
.done:
    mov rax, rbx
    pop r13
    pop r12
    pop rbx
    ret
.full:
    lea rdi, [e_toomanysect]
    jmp die

; sect_reset: inizio di una passata
sect_reset:
    xor ecx, ecx
.l: cmp rcx, [nsect]
    jae .e
    mov rax, [sections + rcx * 8]
    mov qword [rax + SE_DATA + BUF_LEN], 0
    mov qword [rax + SE_OFF], 0
    mov qword [rax + SE_REL + BUF_LEN], 0
    inc rcx
    jmp .l
.e: ret

%macro SECTDEF 5 ; nome, tipo, flag, allineamento
  db %%e - %%s
%%s: db %1
%%e: db %2
  dw %3, %4
  db %5
%endmacro

section .rodata
sect_defaults:
    SECTDEF ".text", 1, SHF_ALLOC | SHF_EXEC, 16, 0
    SECTDEF ".data", 1, SHF_ALLOC | SHF_WRITE, 4, 0
    SECTDEF ".rodata", 1, SHF_ALLOC, 4, 0
    SECTDEF ".bss", 8, SHF_ALLOC | SHF_WRITE, 4, 0
    SECTDEF ".tdata", 1, SHF_ALLOC | SHF_WRITE | SHF_TLS, 4, 0
    SECTDEF ".tbss", 8, SHF_ALLOC | SHF_WRITE | SHF_TLS, 4, 0
    SECTDEF ".comment", 1, 0, 1, 0
    SECTDEF ".init", 1, SHF_ALLOC | SHF_EXEC, 16, 0
    SECTDEF ".fini", 1, SHF_ALLOC | SHF_EXEC, 16, 0
    db 0
e_redef:        db "simbolo ridefinito", 0
e_toomanysect:  db "troppe sezioni", 0

section .text
; sect_tolast(rax = sezione): la sposta in fondo all'elenco (rax resta)
sect_tolast:
    mov ecx, [rax + SE_NUM]
.l: lea rdx, [rcx + 1]
    cmp rdx, [nsect]
    jae .e
    mov r8, [sections + rdx * 8]
    mov [sections + rcx * 8], r8
    mov [r8 + SE_NUM], ecx
    inc rcx
    jmp .l
.e: mov [sections + rcx * 8], rax
    mov [rax + SE_NUM], ecx
    ret

; sect_drop_unused: toglie la .text implicita mai usata (prima di scrivere)
sect_drop_unused:
    xor ecx, ecx
.l: cmp rcx, [nsect]
    jae .r
    mov rax, [sections + rcx * 8]
    cmp qword [rax + SE_IMPL], 0
    je .n
    cmp qword [rax + SE_OFF], 0
    jne .n
    cmp dword [rax + SE_NLAB], 0
    jne .n
    call sect_tolast
    dec qword [nsect]
    ret
.n: inc rcx
    jmp .l
.r: ret
