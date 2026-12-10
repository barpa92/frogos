; =============================================================================
;  Girino - selfast.inc (incluso da css.asm): selettori senza rileggere tutto ogni volta
;
;  1. Scarto: rule_feat ricava da ogni selettore le chiavi (tag, id, classi) che l'elemento
;     deve avere (R_OWNM) e quelle che devono stare in qualche suo avo (R_ANC); gli avi
;     dell'elemento in corso hanno un filtro di Bloom (anc_sync), come nei browser grandi.
;  2. Memoria: ogni elemento tiene le regole che gli valgono (N_MLIST). Restano buone finche'
;     lui o un avo non cambiano: chi modifica il DOM timbra il nodo (N_SGEN = sel_gen nuovo),
;     e la lista vale se e' piu' recente (N_MGEN) di tutti i timbri da lui alla radice.
;     Le classi e gli attributi che nessun selettore nomina non timbrano niente.
;     Le regole che dipendono da altro (:has, :empty, [style], [class]) si riprovano sempre (R_DYN).
; =============================================================================
AN_MAX      equ 400                 ; profondita' massima dell'albero (oltre: niente filtro ne' memoria)
BL_BYTES    equ 256                 ; filtro: 2048 bit, due per chiave
RF_MAX      equ 64
SL_MAX      equ 8192                ; regole che valgono per un elemento

section .data
sel_gen:    dd 1
rules_gen:  dd 0                    ; sel_gen dell'ultimo css_ix_build

section .bss
alignb 16
bm_sel:     resb 8192               ; nomi presenti in qualche selettore
bm_sib:     resb 8192               ; ...in un selettore con + o ~ (toccano anche i fratelli)
an_top:     resd 2
an_node:    resq AN_MAX
an_gen:     resd AN_MAX             ; timbro piu' recente dalla radice a qui
an_bloom:   resb AN_MAX * BL_BYTES
rf_np:      resd 1                  ; rule_feat: chiavi del pezzo in corso
rf_na:      resd 1                  ; ...degli avi (viste in tutto)
rf_nh:      resd 1                  ; ...tutti i nomi
rf_sib:     resd 1
rf_p:       resd 8
rf_h:       resd RF_MAX
sn_left:    resd 1
sn_ln:      resd 1
sn_list:    resq SL_MAX

section .text
global sel_touch, css_attr_mut, an_top, sel_gen
extern sh_on

; KMIX tipo: eax = hash del nome -> eax = chiave (1 id, 2 classe, 3 tag, 4 attributo)
%macro KMIX 1
    xor eax, (%1 * 0x9E3779B1) & 0xFFFFFFFF
%endmacro

; bm_pos: eax = chiave -> edx = bit nella mappa
%macro BMPOS 0
    mov edx, eax
    shr edx, 16
    xor edx, eax
    movzx edx, dx
%endmacro

; fnv_sel: come fnv, per un nome scritto in un selettore (\x = x)
fnv_sel:
    mov eax, 2166136261
.l:
    cmp rsi, rcx
    jae .r
    movzx edx, byte [rsi]
    cmp dl, 0x5C
    jne .c
    inc rsi
    cmp rsi, rcx
    jae .r
    movzx edx, byte [rsi]
.c:
    test r9d, r9d
    jz .x
    cmp dl, 'A'
    jb .x
    cmp dl, 'Z'
    ja .x
    or dl, 0x20
.x:
    xor eax, edx
    imul eax, eax, 16777619
    inc rsi
    jmp .l
.r:
    ret

; sel_names0: svuota le mappe dei nomi (css_reset); checked, disabled e href contano sempre (pseudo-classi)
sel_names0:
    lea rdi, [bm_sel]
    mov ecx, 2 * 8192 / 8
    xor eax, eax
    rep stosq
    lea rsi, [k_checked]
    call .one
    lea rsi, [k_disabled]
    call .one
    lea rsi, [a_href]
.one:
    mov rcx, rsi
.z:
    inc rcx
    cmp byte [rcx], 0
    jne .z
    xor r9d, r9d
    call fnv
    KMIX 4
    BMPOS
    bts [bm_sel], rdx
    bts [bm_sib], rdx
    ret

; rule_feat: rdi = regola (dopo rule_key) -> R_OWNM, R_ANC, R_DYN e i nomi nelle mappe
rule_feat:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, [rbx + R_SEL]
    mov r13, r12
    add r13, [rbx + R_SLEN]
    xor r14d, r14d                  ; parentesi aperte
    xor eax, eax
    mov [rf_np], eax
    mov [rf_na], eax
    mov [rf_nh], eax
    mov [rf_sib], eax
    mov [rbx + R_DYN], eax
    mov [rbx + R_OWNM], rax
    mov [rbx + R_ANC], rax
    mov [rbx + R_ANC + 8], rax
    mov [rbx + R_ANC + 16], rax
.l:
    cmp r12, r13
    jae .end
    movzx eax, byte [r12]
    cmp al, '"'
    je .str
    cmp al, "'"
    je .str
    cmp al, '('
    je .po
    cmp al, ')'
    je .pc
    cmp al, '['
    je .att
    cmp al, '.'
    je .cls
    cmp al, '#'
    je .id
    cmp al, ':'
    je .psd
    cmp al, ' '
    jbe .comb
    cmp al, '>'
    je .comb
    cmp al, '+'
    je .comb
    cmp al, '~'
    je .comb
    mov rsi, r12                    ; un tag
    mov rdx, r13
    call ident_end
    cmp rcx, r12
    je .skip1
    mov r15, rcx
    test r14d, r14d
    jnz .next
    mov rsi, r12
    mov r9d, 1
    call fnv_sel
    KMIX 3
    call .key
.next:
    mov r12, r15
    jmp .l
.skip1:
    inc r12
    jmp .l
.po:
    inc r14d
    jmp .skip1
.pc:
    dec r14d
    jmp .skip1
.str:
    call .quote
    jmp .l
.cls:
    inc r12
    mov rsi, r12
    mov rdx, r13
    call ident_end
    mov r15, rcx
    mov rsi, r12
    xor r9d, r9d
    call fnv_sel
    KMIX 2
    jmp .name
.id:
    inc r12
    mov rsi, r12
    mov rdx, r13
    call ident_end
    mov r15, rcx
    mov rsi, r12
    xor r9d, r9d
    call fnv_sel
    KMIX 1
.name:
    call .reg
    test r14d, r14d
    jnz .next
    call .key
    jmp .next
.psd:
    inc r12
    cmp r12, r13
    jae .end
    cmp byte [r12], ':'
    je .psd
    mov rsi, r12
    mov rdx, r13
    call ident_end
    mov r15, rcx
    cmp rcx, r12
    je .next
    lea rdi, [k_has]
    call kw_eq
    test eax, eax
    jnz .dyn
    lea rdi, [k_empty]
    call kw_eq
    test eax, eax
    jz .next
.dyn:
    mov dword [rbx + R_DYN], 1
    jmp .next
.att:
    inc r12
    cmp r12, r13
    jae .end
    cmp byte [r12], ' '
    jbe .att
    mov rsi, r12
    mov rdx, r13
    call ident_end
    mov r15, rcx
    mov rsi, r12
    mov rcx, r15
    lea rdi, [a_style]
    call kw_eq
    test eax, eax
    jnz .attd
    lea rdi, [k_class]
    call kw_eq
    test eax, eax
    jz .attn
.attd:
    mov dword [rbx + R_DYN], 1
.attn:
    mov rsi, r12
    mov rcx, r15
    mov r9d, 1
    call fnv_sel
    KMIX 4
    call .reg
    mov r12, r15
.atl:
    cmp r12, r13
    jae .end
    movzx eax, byte [r12]
    cmp al, ']'
    je .skip1
    cmp al, '"'
    je .atq
    cmp al, "'"
    je .atq
    inc r12
    jmp .atl
.atq:
    call .quote
    jmp .atl
.comb:
    test r14d, r14d
    jz .comb0
    cmp al, '+'
    je .cs
    cmp al, '~'
    jne .skip1
.cs:
    mov dword [rf_sib], 1
    jmp .skip1
.comb0:                             ; spazi, >, +, ~: finisce un pezzo
    xor edx, edx
.cl:
    cmp r12, r13
    jae .end                        ; spazi in fondo: il pezzo resta l'ultimo
    movzx eax, byte [r12]
    cmp al, ' '
    jbe .cn
    cmp al, '>'
    je .cn
    cmp al, '+'
    je .c1
    cmp al, '~'
    jne .cd
.c1:
    mov edx, 1
    mov dword [rf_sib], 1
.cn:
    inc r12
    jmp .cl
.cd:
    test edx, edx                   ; a sinistra di + e ~ c'e' un fratello, non un avo
    jnz .cz
    xor ecx, ecx
.ca:
    cmp ecx, [rf_np]
    jae .cz
    mov esi, [rf_p + rcx * 4]
    mov eax, [rf_na]                ; restano le ultime sei, le piu' vicine all'elemento
    xor edx, edx
    mov r8d, 6
    div r8d
    mov [rbx + R_ANC + rdx * 4], esi
    inc dword [rf_na]
    inc ecx
    jmp .ca
.cz:
    mov dword [rf_np], 0
    jmp .l
.end:
    xor ecx, ecx
.o:
    cmp ecx, [rf_np]
    jae .od
    mov eax, [rf_p + rcx * 4]
    shr eax, 26
    bts [rbx + R_OWNM], rax
    inc ecx
    jmp .o
.od:
    cmp dword [rbx + R_KIND], 0     ; :host, ::slotted: niente scarto
    je .sb
    xor eax, eax
    mov [rbx + R_OWNM], rax
    mov [rbx + R_ANC], rax
    mov [rbx + R_ANC + 8], rax
    mov [rbx + R_ANC + 16], rax
.sb:
    cmp dword [rf_sib], 0
    je .out
    mov ecx, [rf_nh]
.s:
    dec ecx
    js .out
    mov eax, [rf_h + rcx * 4]
    BMPOS
    bts [bm_sib], rdx
    jmp .s
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.key:                               ; eax = chiave del pezzo in corso
    mov ecx, [rf_np]
    cmp ecx, 8
    jae .kr
    mov [rf_p + rcx * 4], eax
    inc dword [rf_np]
.kr:
    ret
.reg:                               ; eax = nome da ricordare (conserva eax)
    BMPOS
    bts [bm_sel], rdx
    mov ecx, [rf_nh]
    cmp ecx, RF_MAX
    jae .rs
    mov [rf_h + rcx * 4], eax
    inc dword [rf_nh]
    ret
.rs:
    bts [bm_sib], rdx
    ret
.quote:                             ; r12 = virgoletta -> oltre quella di chiusura
    mov dl, [r12]
.q:
    inc r12
    cmp r12, r13
    jae .qr
    cmp byte [r12], 0x5C
    jne .q1
    inc r12
    jmp .q
.q1:
    cmp [r12], dl
    jne .q
    inc r12
.qr:
    cmp r12, r13
    jbe .qo
    mov r12, r13
.qo:
    ret

; sel_touch: rdi = nodo: le regole sue e dei discendenti vanno ricalcolate. Conserva tutti i registri
sel_touch:
    push rax
    mov eax, [sel_gen]
    inc eax
    mov [sel_gen], eax
    mov [rdi + N_SGEN], eax
    pop rax
    ret

; css_attr_mut: rdi = nodo, rsi/rdx = nome, rcx/r8 = valore vecchio, r9/r10 = nuovo (puntatore 0 = manca).
; Timbra il nodo (o il genitore, se contano i fratelli) quando il cambiamento puo' spostare delle regole
css_attr_mut:
    cmp dword [rdi + N_MGEN], 0     ; mai avuto uno stile e senza figli: niente da rifare
    jne .go
    cmp qword [rdi + N_FIRST], 0
    jne .go
    ret
.go:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov rbx, rdi
    mov r12, rcx
    mov r13, r8
    mov r14, r9
    mov r15, r10
    cmp rdx, 5
    jne .other
    cmp dword [rsi], 'styl'
    jne .ncls0
    cmp byte [rsi + 4], 'e'
    je .out
.ncls0:
    cmp dword [rsi], 'clas'
    jne .other
    cmp byte [rsi + 4], 's'
    jne .other
    mov rsi, r12                    ; class: contano solo le classi nominate dai selettori
    mov rcx, r13
    call cls_sum
    push rax
    push rdx
    mov rsi, r14
    mov rcx, r15
    call cls_sum
    pop rcx
    pop r8
    cmp rdx, rcx
    jne .sib
    cmp rax, r8
    jne .self
    jmp .out
.other:
    mov rbp, rsi
    cmp r13, r15                    ; stesso valore?
    jne .diff
    test r12, r12
    setz al
    test r14, r14
    setz cl
    cmp al, cl
    jne .diff
    mov rsi, r12
    mov rdi, r14
    mov rcx, r13
    cmp rsi, rdi
    je .out
    test rcx, rcx
    jz .out
    repe cmpsb
    je .out
.diff:
    test r12, r12                   ; manca: lunghezza 0
    cmovz r13, r12
    test r14, r14
    cmovz r15, r14
    lea rcx, [rbp + rdx]
    cmp rdx, 2
    jne .an
    cmp word [rbp], 'id'
    jne .an
    push rcx
    mov rsi, r12                    ; id: il valore vecchio o il nuovo in un selettore
    lea rcx, [r12 + r13]
    xor r9d, r9d
    call fnv
    KMIX 1
    BMPOS
    mov r12d, edx
    mov rsi, r14
    lea rcx, [r14 + r15]
    call fnv
    KMIX 1
    BMPOS
    pop rcx
    bt [bm_sib], rdx
    jc .sib
    bt [bm_sib], r12
    jc .sib
    bt [bm_sel], rdx
    jc .self
    bt [bm_sel], r12
    jc .self
.an:
    mov rsi, rbp
    mov r9d, 1
    call fnv
    KMIX 4
    BMPOS
    bt [bm_sib], rdx
    jc .sib
    bt [bm_sel], rdx
    jnc .out
.self:
    mov rdi, rbx
    call sel_touch
    jmp .out
.sib:
    mov rdi, [rbx + N_PARENT]
    test rdi, rdi
    jz .self
    call sel_touch
.out:
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; cls_sum: rsi = testo di class (o 0), rcx = lunghezza -> rax = somma delle classi nominate in un selettore,
; rdx = di quelle in un selettore con + o ~
cls_sum:
    push rbx
    push r12
    push r13
    xor r12d, r12d
    xor r13d, r13d
    test rsi, rsi
    jz .out
    lea r10, [rsi + rcx]
    xor r9d, r9d
.w:
    cmp rsi, r10
    jae .out
    cmp byte [rsi], ' '
    ja .word
    inc rsi
    jmp .w
.word:
    mov rcx, rsi
.e:
    cmp rcx, r10
    jae .d
    cmp byte [rcx], ' '
    jbe .d
    inc rcx
    jmp .e
.d:
    call fnv                        ; rsi = fine della parola
    KMIX 2
    BMPOS
    mov ecx, eax
    imul rcx, rcx, 0x1B873593       ; somme a 64 bit: niente compensazioni
    bt [bm_sel], rdx
    jnc .w
    add r12, rcx
    bt [bm_sib], rdx
    jnc .w
    add r13, rcx
    jmp .w
.out:
    mov rax, r12
    mov rdx, r13
    pop r13
    pop r12
    pop rbx
    ret

; anc_sync: rdi = nodo (0 = nessuno) -> in cima alla pila degli avi c'e' lui (an_top = quanti); CF = 1 se
; l'albero e' troppo profondo. Conserva rbx, r12-r15
anc_sync:
    test rdi, rdi
    jnz .go
    mov dword [an_top], 0
    clc
    ret
.go:
    mov ecx, [an_top]
.f:
    dec ecx
    js .miss
    cmp [an_node + rcx * 8], rdi
    jne .f
    inc ecx
    mov [an_top], ecx
    clc
    ret
.miss:
    push rdi
    mov rdi, [rdi + N_PARENT]
    call anc_sync
    pop rdi
    jc .ret
    mov ecx, [an_top]
    cmp ecx, AN_MAX
    jb .push
    stc
.ret:
    ret
.push:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov [an_node + rcx * 8], rbx
    mov r12d, ecx
    xor eax, eax
    test ecx, ecx
    jz .g0
    mov eax, [an_gen + rcx * 4 - 4]
.g0:
    call node_gen
    mov [an_gen + r12 * 4], eax
    mov r13d, r12d                  ; filtro: quello del padre piu' le chiavi sue
    shl r13d, 8
    lea rdi, [an_bloom]
    add r13, rdi
    mov rdi, r13
    mov ecx, BL_BYTES / 8
    test r12d, r12d
    jz .bz
    lea rsi, [r13 - BL_BYTES]
    rep movsq
    jmp .keys
.bz:
    xor eax, eax
    rep stosq
.keys:
    inc dword [an_top]
    cmp dword [rbx + N_TYPE], NT_ELEMENT
    jne .done
    mov rsi, [rbx + N_TEXT]
    mov rcx, rsi
    add rcx, [rbx + N_TLEN]
    mov r9d, 1
    call fnv
    KMIX 3
    call .add
    xor r9d, r9d
    mov rsi, [rbx + N_ID]
    mov rcx, [rbx + N_IDLEN]
    test rcx, rcx
    jz .cls
    add rcx, rsi
    call fnv
    KMIX 1
    call .add
.cls:
    mov rsi, [rbx + N_CLASS]
    mov r10, [rbx + N_CLASSLEN]
    add r10, rsi
.w:
    cmp rsi, r10
    jae .done
    cmp byte [rsi], ' '
    ja .word
    inc rsi
    jmp .w
.word:
    mov rcx, rsi
.e:
    cmp rcx, r10
    jae .d
    cmp byte [rcx], ' '
    jbe .d
    inc rcx
    jmp .e
.d:
    call fnv
    KMIX 2
    call .add
    jmp .w
.done:
    pop r13
    pop r12
    pop rbx
    clc
    ret
.add:
    mov edx, eax
    and edx, 2047
    bts [r13], rdx
    shr eax, 11
    and eax, 2047
    bts [r13], rax
    ret

; node_gen: rbx = nodo, eax = timbro piu' recente degli avi -> eax con il suo e quello della sua shadow root
node_gen:
    mov edx, [rbx + N_SGEN]
    cmp eax, edx
    cmovb eax, edx
    mov rcx, [rbx + N_SHADOW]
    test rcx, rcx
    jz .r
    mov edx, [rcx + N_SGEN]
    cmp eax, edx
    cmovb eax, edx
.r:
    ret

; sn_rules: rbx = elemento -> r15 = le sue regole nell'ordine della cascata (puntatori), sn_left = quante.
; Ci sono anche quelle di ::before e ::after (R_PE) e quelle da riprovare (R_DYN)
sn_rules:
    cmp dword [sn_pe], 0            ; pseudo-elemento: la lista l'ha appena fatta il suo elemento
    jne .have
    push rbp
    push r12
    cmp byte [ix_ok], 0
    jne .ix
    call css_ix_build
.ix:
    xor r12d, r12d                  ; 1 = non si puo' ricordare
    cmp qword [css_into], 0
    je .sync
    mov dword [an_top], 0           ; getComputedStyle: l'albero puo' essere cambiato
    movzx r12d, byte [sh_on]        ; e con lo shadow DOM non e' quello composto
.sync:
    mov rdi, [rbx + N_PARENT]
    call anc_sync
    mov ebp, -1
    jc .coll
    mov ecx, [an_top]
    xor eax, eax
    test ecx, ecx
    jz .g0
    mov eax, [an_gen + rcx * 4 - 4]
.g0:
    call node_gen
    cmp eax, [rules_gen]
    cmovb eax, [rules_gen]
    xor ebp, ebp
    test r12d, r12d
    jnz .coll
    cmp [rbx + N_MGEN], eax
%ifdef SELCHK                       ; nasm -dSELCHK: ogni lista ricordata contro il calcolo senza scarti
    jb .coll
    call sel_check
    jmp .ok
%else
    jae .ok
%endif
.coll:
    push r12
    call sn_collect                 ; (ebp = -1: niente filtro degli avi)
    pop r12
    test r12d, r12d
    jnz .tmp
    mov eax, [sel_gen]
    mov [rbx + N_MGEN], eax
    test ebp, ebp
    jz .st
    mov dword [rbx + N_MGEN], 1     ; troppo profondo: si rifa' ogni volta
.st:
    mov rdi, [rbx + N_MLIST]
    mov ecx, [sn_ln]
    test rdi, rdi
    jz .new
    cmp [rdi], ecx
    jae .cp
.new:
    lea eax, [ecx + 6]
    push rax
    lea edi, [eax * 8 + 8]
    call palloc
    pop rcx
    mov [rax], ecx
    mov [rbx + N_MLIST], rax
    mov rdi, rax
.cp:
    mov ecx, [sn_ln]
    mov [rdi + 4], ecx
    add rdi, 8
    lea rsi, [sn_list]
    rep movsq
.ok:
    pop r12
    pop rbp
.have:
    xor eax, eax
    mov r15, [rbx + N_MLIST]
    test r15, r15
    jz .n
    mov eax, [r15 + 4]
    add r15, 8
.n:
    mov [sn_left], eax
    ret
.tmp:
    pop r12
    pop rbp
    lea r15, [sn_list]
    mov eax, [sn_ln]
    mov [sn_left], eax
    ret

; sn_collect: rbx = elemento, ebp = 0 se la pila degli avi e' buona -> sn_list, sn_ln
sn_collect:
    push r13
    push r14
    mov dword [sn_ln], 0
    mov rdi, rbx
    call sn_keys
    xor r14d, r14d                  ; chiavi dell'elemento (64 bit)
    mov eax, [sn_tagh]
    KMIX 3
    shr eax, 26
    bts r14, rax
    cmp dword [sn_hasid], 0
    je .cl
    mov eax, [sn_idh]
    KMIX 1
    shr eax, 26
    bts r14, rax
.cl:
    mov ecx, [sn_ncls]
    test ecx, ecx
    jns .c
    mov r14, -1                     ; troppe classi
    jmp .open
.c:
    dec ecx
    js .open
    mov eax, [sn_cls + rcx * 4]
    KMIX 2
    shr eax, 26
    bts r14, rax
    jmp .c
.open:
    not r14
%ifdef SELCHK
    cmp dword [sc_full], 0
    je .nf
    xor r14d, r14d
.nf:
%endif
    mov r13d, [an_top]              ; filtro degli avi
    shl r13d, 8
    lea rax, [an_bloom - BL_BYTES]
    add r13, rax
    call ix_open
    cmp dword [sn_ncur], 0
    jge .rn
    mov r12, [rules]
.r:
    test r12, r12
    jz .out
    test [r12 + R_OWNM], r14        ; una chiave che l'elemento non ha
    jnz .rn
    mov rax, [r12 + R_SCOPE]        ; shadow DOM: ogni foglio vale solo nel suo albero
    mov [sh_cur], rax
    mov ecx, [r12 + R_KIND]
    test ecx, ecx
    jnz .rk
    cmp rax, [rbx + N_SCOPE]
    jne .rn
    jmp .rm
.rk:
    cmp ecx, 1
    jne .rsl
    cmp rax, [rbx + N_SHADOW]       ; :host: l'host di questa shadow root
    jne .rn
    jmp .rm
.rsl:                               ; ::slotted: figlio della luce assegnato a uno slot di questa shadow root
    mov rdx, [rbx + N_PARENT]
    test rdx, rdx
    jz .rn
    cmp qword [rdx + N_TLEN], 4
    jne .rn
    mov rcx, [rdx + N_TEXT]
    cmp dword [rcx], 'slot'
    jne .rn
    cmp rax, [rdx + N_SCOPE]
    jne .rn
.rm:
    mov eax, [r12 + R_KTYPE]        ; la chiave dell'ultimo pezzo, per intero
    test eax, eax
    jz .anc
    mov edx, [r12 + R_KHASH]
    cmp eax, 2
    je .rkc
    jb .rki
    cmp edx, [sn_tagh]
    jne .rn
    jmp .anc
.rki:
    cmp dword [sn_hasid], 0
    je .rn
    cmp edx, [sn_idh]
    jne .rn
    jmp .anc
.rkc:
    mov ecx, [sn_ncls]
    test ecx, ecx
    js .anc
.rkl:
    dec ecx
    js .rn
    cmp edx, [sn_cls + rcx * 4]
    jne .rkl
.anc:                               ; le chiavi che devono stare in un avo
    test ebp, ebp
    jnz .match
    xor ecx, ecx
.al:
    mov eax, [r12 + R_ANC + rcx * 4]
    test eax, eax
    jz .match
    cmp dword [an_top], 0
    je .rn
    mov edx, eax
    and edx, 2047
    bt [r13], rdx
    jnc .rn
    shr eax, 11
    and eax, 2047
    bt [r13], rax
    jnc .rn
    inc ecx
    cmp ecx, 6
    jb .al
.match:
    cmp dword [r12 + R_DYN], 0
    jne .add
    call rule_match
    test eax, eax
    jz .rn
.add:
    mov ecx, [sn_ln]
    cmp ecx, SL_MAX
    jae .out
    mov [sn_list + rcx * 8], r12
    inc dword [sn_ln]
.rn:
    call ix_next
    jmp .r
.out:
    mov qword [sh_cur], 0
    pop r14
    pop r13
    ret

; rule_match: rbx = elemento, r12 = regola -> eax = 1 se il selettore vale
rule_match:
    mov rax, [r12 + R_SCOPE]
    mov [sh_cur], rax
    mov rdi, rbx
    mov rsi, [r12 + R_SEL]
    mov rdx, rsi
    add rdx, [r12 + R_SLEN]
    mov rcx, [r12 + R_LAST]
    jmp match_sel_at

%ifdef SELCHK
section .bss
sc_full:    resd 1
sc_n:       resq 1
section .rodata
sc_msg:     db "SELCHK: lista diversa per <", 0
sc_m2:      db "> class=", 0
sc_m3:      db " regola ", 0
section .text
extern out_flush
sel_check:
    push rbp
    push r12
    push r13
    push r14
    inc qword [sc_n]
    mov ebp, -1
    mov dword [sc_full], 1
    call sn_collect
    mov dword [sc_full], 0
    mov r13, [rbx + N_MLIST]
    xor ecx, ecx
    xor edx, edx                    ; le R_DYN possono essere di piu' senza i filtri: si saltano
.l:
    cmp ecx, [sn_ln]
    jae .e1
    mov rax, [sn_list + rcx * 8]
    cmp dword [rax + R_DYN], 0
    jne .sa
.m:
    cmp edx, [r13 + 4]
    jae .bad
    mov r8, [r13 + rdx * 8 + 8]
    inc edx
    cmp dword [r8 + R_DYN], 0
    jne .m
    cmp rax, r8
    jne .bad
.sa:
    inc ecx
    jmp .l
.e1:
    cmp edx, [r13 + 4]
    jae .ok
    mov rax, [r13 + rdx * 8 + 8]
    inc edx
    cmp dword [rax + R_DYN], 0
    jne .e1
.bad:
    mov r14, rax
    lea rsi, [sc_msg]
    call out_cstr
    mov rsi, [rbx + N_TEXT]
    mov rdx, [rbx + N_TLEN]
    call out_str
    lea rsi, [sc_m2]
    call out_cstr
    mov rsi, [rbx + N_CLASS]
    mov rdx, [rbx + N_CLASSLEN]
    call out_str
    lea rsi, [sc_m3]
    call out_cstr
    mov rsi, [r14 + R_SEL]
    mov rdx, [r14 + R_SLEN]
    call out_str
    mov al, 10
    call out_char
    call out_flush
.ok:
    pop r14
    pop r13
    pop r12
    pop rbp
    ret
%endif

; ---- selettori di JavaScript (querySelector, matches...): domfast.inc ----
QS_MAX      equ 48                  ; selettori di una lista
section .bss
alignb 16
qs_tab:     resb QS_MAX * R_SIZEOF  ; solo R_SEL, R_SLEN, R_LAST
qs_n:       resd 2

section .text
global sel_prep, sel_test
; sel_prep: rsi..rdx = lista di selettori -> qs_tab; eax = quanti (-1 = troppi)
sel_prep:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rsi
    mov r13, rdx
    mov dword [qs_n], 0
    mov qword [sh_cur], 0
.part:
    mov rbx, r12                    ; inizio della parte
    xor ecx, ecx
.l:
    cmp r12, r13
    jae .end
    movzx eax, byte [r12]
    cmp al, 0x5C
    jne .n0
    add r12, 2
    jmp .l
.n0:
    cmp al, '"'
    je .q
    cmp al, "'"
    je .q
    cmp al, '('
    je .o
    cmp al, '['
    je .o
    cmp al, ')'
    je .c
    cmp al, ']'
    je .c
    cmp al, ','
    jne .n
    test ecx, ecx
    jz .end
.n:
    inc r12
    jmp .l
.o:
    inc ecx
    jmp .n
.c:
    dec ecx
    jmp .n
.q:
    inc r12
    cmp r12, r13
    jae .end
    cmp [r12], al
    jne .q
    jmp .n
.end:                               ; rbx..r12 = un selettore
    cmp r12, r13
    jbe .e1
    mov r12, r13
.e1:
    mov r14, r12
.t1:
    cmp rbx, r14
    jae .next
    cmp byte [rbx], ' '
    ja .t2
    inc rbx
    jmp .t1
.t2:
    cmp byte [r14 - 1], ' '
    ja .t3
    dec r14
    jmp .t2
.t3:
    mov ecx, [qs_n]
    cmp ecx, QS_MAX
    jae .many
    imul ecx, ecx, R_SIZEOF
    lea rdi, [qs_tab]
    add rdi, rcx
    mov [rdi + R_SEL], rbx
    mov rax, r14
    sub rax, rbx
    mov [rdi + R_SLEN], rax
    mov rsi, rbx
    mov rdx, r14
    call sel_last
    mov [rdi + R_LAST], rax
    inc dword [qs_n]
.next:
    inc r12
    cmp r12, r13
    jb .part
    mov eax, [qs_n]
    jmp .out
.many:
    mov eax, -1
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; sel_test: rdi = elemento -> eax = 1 se uno dei selettori di sel_prep vale
sel_test:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    lea r12, [qs_tab]
    mov r13d, [qs_n]
.l:
    dec r13d
    js .no
    mov rdi, rbx
    mov rsi, [r12 + R_SEL]
    mov rdx, rsi
    add rdx, [r12 + R_SLEN]
    mov rcx, [r12 + R_LAST]
    call match_sel_at
    test eax, eax
    jnz .out
    add r12, R_SIZEOF
    jmp .l
.no:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret
