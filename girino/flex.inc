; =============================================================================
;  Girino - flex.inc (incluso da layout.asm): display flex
;  flex_children prende il posto di flow_children dentro layout_block quando il
;  blocco e' un contenitore flex. Algoritmo (CSS Flexible Box, semplificato):
;  - gli elementi (ogni figlio a blocco; il testo diretto e' un elemento anonimo)
;    in ordine di `order`; absolute/fixed restano fuori
;  - base: flex-basis, altrimenti width, altrimenti la larghezza comoda del contenuto
;    (misure come per le tabelle); min-width: auto = larghezza minima del contenuto
;  - righe (flex-wrap), poi in ogni riga lo spazio libero va a flex-grow o si toglie
;    secondo flex-shrink x base (con i limiti min/max, in piu' giri), margini auto,
;    justify-content, gap
;  - ogni elemento si impagina come blocco largo quanto deciso; poi l'allineamento
;    trasversale (align-items/align-self: stretch allunga sfondo e cornice; center,
;    end spostano i suoi pezzi della lista di disegno)
;  - in colonna: uno sotto l'altro, larghezza piena o dal contenuto; con un'altezza
;    definita del contenitore lo spazio libero va a flex-grow, margini auto e
;    justify-content
; =============================================================================

FI_NODE     equ 0
FI_ST       equ 8
FI_KIND     equ 16              ; 0 blocco, 1 riquadro (img, input...), 2 testo
FI_ORDER    equ 20
FI_BASE     equ 24              ; misure lungo l'asse principale (riquadro con cornice)
FI_MIN      equ 28
FI_MAX      equ 32
FI_HYP      equ 36
FI_TGT      equ 40
FI_MM       equ 44              ; margini lungo l'asse principale
FI_GROW     equ 48
FI_SHR      equ 52
FI_FROZ     equ 56
FI_X        equ 60
FI_TAIL0    equ 64              ; ultimo pezzo di disegno prima dell'elemento
FI_TAIL1    equ 72              ; suo ultimo pezzo
FI_BG       equ 80
FI_BD       equ 88
FI_H        equ 96              ; altezza esterna (margini compresi)
FI_MT       equ 100
FI_AH       equ 104             ; riquadri: altezza
FI_ML       equ 108
FI_SIZE     equ 112

F_NODE      equ 0
F_ST        equ 8
F_ITEMS     equ 16
F_N         equ 24
F_CX        equ 28
F_CW        equ 32
F_CBH       equ 36
F_GAPM      equ 40
F_GAPX      equ 44
F_LS        equ 48
F_LE        equ 52
F_Y         equ 56
F_FREE      equ 60
F_LINEH     equ 64
F_OLDCX     equ 68
F_OLDCW     equ 72
F_OLDAL     equ 76
F_AUTOM     equ 80              ; margini automatici nella riga
F_SIZE      equ 96

FLEX_MAX    equ 2048            ; elementi al massimo (gli altri si ignorano)

; f_pb: rsi = stile -> eax = imbottitura + cornice orizzontali
f_pb:
    mov eax, [rsi + S_BW]
    shl eax, 1
    add eax, [rsi + S_PL]
    add eax, [rsi + S_PR]
    ret

; f_bbox: eax = lunghezza CSS (S_WIDTH...), ecx = base, rsi = stile -> eax = px del riquadro con
; cornice (o AUTO). Rispetta box-sizing.
f_bbox:
    cmp eax, AUTO
    je .r
    push rdx
    call resolve
    pop rdx
    cmp byte [rsi + S_BOXS], 0
    jne .r
    push rax
    call f_pb
    mov ecx, eax
    pop rax
    add eax, ecx
.r:
    ret

; f_measure: rdi = elemento della riga (FI_*), r15 = contesto -> FI_MIN, FI_MAX (con cornice, senza margini)
f_measure:
    push rbx
    push r12
    mov rbx, rdi
    mov eax, [rbx + FI_KIND]
    cmp eax, 1
    je .atomic
    cmp eax, 2
    je .text
    mov r12, [rbx + FI_ST]      ; misure del contenuto: width non conta (min-width: auto)
    mov ecx, [r12 + S_WIDTH]
    push rcx
    mov dword [r12 + S_WIDTH], AUTO
    mov rdi, [rbx + FI_NODE]
    call measure_block
    pop rcx
    mov [r12 + S_WIDTH], ecx
    mov ecx, [r12 + S_ML]       ; measure_block conta i margini positivi: via
    test ecx, ecx
    js .m1
    sub eax, ecx
    sub edx, ecx
.m1:
    mov ecx, [r12 + S_MR]
    test ecx, ecx
    js .m2
    sub eax, ecx
    sub edx, ecx
.m2:
    jmp .set
.atomic:
    mov rdi, [rbx + FI_NODE]
    call atomic_info
    mov [rbx + FI_AH], edx
    mov edx, eax
    jmp .set
.text:
    mov eax, [m_cur]
    push rax
    mov eax, [m_max]
    push rax
    mov eax, [m_min]
    push rax
    movzx eax, byte [m_space]
    push rax
    xor eax, eax
    mov [m_cur], eax
    mov [m_max], eax
    mov [m_min], eax
    mov [m_space], al
    mov rdi, [rbx + FI_NODE]
    mov rsi, [rbx + FI_ST]
    call measure_text
    call m_break
    mov eax, [m_min]
    mov edx, [m_max]
    pop rcx
    mov [m_space], cl
    pop rcx
    mov [m_min], ecx
    pop rcx
    mov [m_max], ecx
    pop rcx
    mov [m_cur], ecx
.set:
    test eax, eax
    jns .s1
    xor eax, eax
.s1:
    cmp edx, eax
    jge .s2
    mov edx, eax
.s2:
    mov [rbx + FI_MIN], eax
    mov [rbx + FI_MAX], edx
    pop r12
    pop rbx
    ret

; f_text_blank: rdi = nodo di testo -> CF = 1 se e' tutto spazi
f_text_blank:
    mov rsi, [rdi + N_TEXT]
    mov rcx, [rdi + N_TLEN]
.l:
    test rcx, rcx
    jz .yes
    cmp byte [rsi], ' '
    ja .no
    inc rsi
    dec rcx
    jmp .l
.yes:
    stc
    ret
.no:
    clc
    ret

; f_collect: r15 = contesto -> F_ITEMS, F_N (absolute/fixed messi in attesa)
f_collect:
    push rbx
    push r12
    push r13
    mov edi, FLEX_MAX * FI_SIZE
    mov rax, [r15 + F_NODE]
    xor ecx, ecx                ; prima si contano i figli, per non sprecare memoria
    mov rdx, [rax + N_FIRST]
.cnt:
    test rdx, rdx
    jz .cntd
    inc ecx
    mov rdx, [rdx + N_NEXT]
    jmp .cnt
.cntd:
    cmp ecx, FLEX_MAX
    jbe .c1
    mov ecx, FLEX_MAX
.c1:
    imul edi, ecx, FI_SIZE
    add edi, FI_SIZE
    call salloc
    mov [r15 + F_ITEMS], rax
    mov r12, rax
    xor r13d, r13d
    mov rax, [r15 + F_NODE]
    mov rbx, [rax + N_FIRST]
.l:
    test rbx, rbx
    jz .done
    cmp r13d, FLEX_MAX
    jae .done
    mov eax, [rbx + N_TYPE]
    cmp eax, NT_TEXT
    je .txt
    cmp eax, NT_ELEMENT
    jne .n
    mov rsi, [rbx + N_STYLE]
    test rsi, rsi
    jz .n
    cmp byte [rsi + S_DISPLAY], D_NONE
    je .n
    cmp dword [rbx + N_TAG], T_BR
    je .n
    cmp dword [rsi + S_POS], POS_ABSOLUTE
    je .abs
    cmp dword [rsi + S_POS], POS_FIXED
    je .abs
    mov rdi, rsi
    mov ecx, [r15 + F_CW]
    call pad_fix
    mov byte [rsi + S_PPFIX], 1
    mov rdi, rbx
    call atomic_info
    mov ecx, 1
    test eax, eax
    jnz .add
    xor ecx, ecx
    mov rsi, [rbx + N_STYLE]
    jmp .add
.txt:
    mov rdi, rbx
    call f_text_blank
    jc .n
    mov rsi, [r15 + F_ST]
    mov ecx, 2
.add:
    imul rdi, r13, FI_SIZE
    add rdi, r12
    mov [rdi + FI_NODE], rbx
    mov rsi, [rbx + N_STYLE]
    cmp ecx, 2
    jne .a1
    mov rsi, [r15 + F_ST]
.a1:
    mov [rdi + FI_ST], rsi
    mov [rdi + FI_KIND], ecx
    xor eax, eax
    cmp ecx, 2
    je .a2
    mov eax, [rsi + S_ORDER]
.a2:
    mov [rdi + FI_ORDER], eax
    inc r13d
    jmp .n
.abs:
    mov rdi, rbx
    call abs_defer
.n:
    mov rbx, [rbx + N_NEXT]
    jmp .l
.done:
    mov [r15 + F_N], r13d
    ; ordinamento stabile per `order` (per inserimento: di solito e' gia' in ordine)
    mov ecx, 1
.so:
    cmp ecx, r13d
    jae .ret
    imul rsi, rcx, FI_SIZE
    add rsi, r12
    mov eax, [rsi + FI_ORDER]
    cmp eax, [rsi + FI_ORDER - FI_SIZE]
    jge .snext
    sub rsp, FI_SIZE            ; l'elemento si toglie e si infila prima
    mov rdi, rsp
    push rcx
    push rsi
    mov ecx, FI_SIZE
    rep movsb
    pop rsi
    pop rcx
    mov edx, ecx
.sh:
    test edx, edx
    jz .put
    imul r8, rdx, FI_SIZE
    add r8, r12
    mov eax, [r8 + FI_ORDER - FI_SIZE]
    cmp eax, [rsp + FI_ORDER]
    jle .put
    push rcx
    push rsi
    lea rsi, [r8 - FI_SIZE]
    mov rdi, r8
    mov ecx, FI_SIZE
    rep movsb
    pop rsi
    pop rcx
    dec edx
    jmp .sh
.put:
    imul rdi, rdx, FI_SIZE
    add rdi, r12
    push rcx
    lea rsi, [rsp + 8]
    mov ecx, FI_SIZE
    rep movsb
    pop rcx
    add rsp, FI_SIZE
.snext:
    inc ecx
    jmp .so
.ret:
    pop r13
    pop r12
    pop rbx
    ret

; f_shift_range: rsi = pezzo prima (0 = dalla testa), rdi = ultimo pezzo (compreso), edx = dx, ecx = dy
f_shift_range:
    cmp rsi, rdi
    je .r
    mov rax, rsi
    test rax, rax
    jz .head
    mov rax, [rax + I_NEXT]
    jmp .l
.head:
    mov rax, [items_head]
.l:
    test rax, rax
    jz .r
    add [rax + I_X], edx
    add [rax + I_Y], ecx
    cmp rax, rdi
    je .r
    mov rax, [rax + I_NEXT]
    jmp .l
.r:
    ret

; f_place: rbx = elemento della riga, edi = x del margine sinistro, esi = larghezza esterna (margini compresi),
; edx = y di partenza -> impagina; FI_H, FI_MT, FI_TAIL0/1, FI_BG/BD
f_place:
    push r12
    push r13
    push r14
    mov [lcx], edi
    mov [lcw], esi
    mov [ly], edx
    mov dword [lpend], 0
    mov byte [force_w], 0
    mov r14d, edx
    mov rax, [rbx + FI_ST]
    mov al, [rax + S_ALIGN]
    mov [lalign], al
    mov rax, [items_tail]
    mov [rbx + FI_TAIL0], rax
    mov qword [rbx + FI_BG], 0
    mov qword [rbx + FI_BD], 0
    mov dword [rbx + FI_MT], 0
    mov r12, [rbx + FI_ST]
    mov eax, [rbx + FI_KIND]
    cmp eax, 1
    je .atomic
    cmp eax, 2
    je .text
    mov eax, [r12 + S_MT]
    mov [rbx + FI_MT], eax
    ; blocco: larghezza imposta (via width/max-width/min-width per un momento)
    push qword [r12 + S_WIDTH]      ; S_WIDTH e S_HEIGHT
    push qword [r12 + S_MAXW]       ; S_MAXW e S_FLAGS
    push qword [r12 + S_MINW]
    push qword [r12 + S_POS]        ; S_POS e S_TOP
    mov dword [r12 + S_WIDTH], AUTO
    mov dword [r12 + S_MAXW], AUTO
    mov dword [r12 + S_MINW], AUTO
    and dword [r12 + S_FLAGS], ~(SF_MLAUTO | SF_MRAUTO | SF_INLINE)
    cmp dword [r12 + S_POS], POS_ABSOLUTE
    jb .pos
    mov dword [r12 + S_POS], POS_STATIC
.pos:
    mov rdi, [rbx + FI_NODE]
    movzx eax, byte [r12 + S_DISPLAY]
    cmp eax, D_TABLE
    jne .blk
    call layout_table
    xor eax, eax
    mov [blk_bg], rax
    mov [blk_border], rax
    jmp .bd
.blk:
    call layout_block
.bd:
    pop qword [r12 + S_POS]
    pop qword [r12 + S_MINW]
    pop qword [r12 + S_MAXW]
    pop qword [r12 + S_WIDTH]
    mov rax, [blk_bg]
    mov [rbx + FI_BG], rax
    mov rax, [blk_border]
    mov [rbx + FI_BD], rax
    cmp dword [r12 + S_POS], POS_RELATIVE
    jb .end
    cmp dword [r12 + S_POS], POS_ABSOLUTE
    je .end
    cmp dword [r12 + S_POS], POS_FIXED
    je .end
    mov rdi, [rbx + FI_NODE]
    mov rsi, [rbx + FI_TAIL0]
    call rel_shift
    jmp .end
.atomic:
    mov eax, [r12 + S_ML]       ; i margini dei riquadri: a mano
    add [lcx], eax
    mov rdi, [rbx + FI_NODE]
    call atomic_info
    mov ecx, eax                ; larghezza naturale
    mov edx, [rbx + FI_AH]
    mov eax, [lcw]
    sub eax, [rbx + FI_MM]
    cmp qword [at_img], 0       ; immagine ridimensionata: altezza in proporzione
    je .at1
    test ecx, ecx
    jz .at1
    cmp eax, ecx
    je .at1
    push rax
    imul edx, eax
    mov eax, edx
    xor edx, edx
    div ecx
    mov edx, eax
    pop rax
.at1:
    mov rdi, [rbx + FI_NODE]
    call flow_atomic
    call line_flush
    jmp .end
.text:
    mov rdi, [rbx + FI_NODE]
    mov rsi, r12
    call flow_text
    call line_flush
.end:
    mov eax, [ly]
    add eax, [lpend]
    mov dword [lpend], 0
    sub eax, r14d
    jns .h
    xor eax, eax
.h:
    mov [rbx + FI_H], eax
    mov rax, [items_tail]
    mov [rbx + FI_TAIL1], rax
    pop r14
    pop r13
    pop r12
    ret

; f_item: ecx = indice -> rbx = elemento (r15 = contesto)
%macro F_ITEM 1
    imul rbx, %1, FI_SIZE
    add rbx, [r15 + F_ITEMS]
%endmacro

; f_cross_fix: rbx = elemento, eax = nuova altezza esterna: allunga sfondo e cornice (stretch)
f_stretch:
    mov ecx, eax
    sub ecx, [rbx + FI_H]
    jle .r
    mov rdx, [rbx + FI_BG]
    test rdx, rdx
    jz .b
    add [rdx + I_H], ecx
.b:
    mov rdx, [rbx + FI_BD]
    test rdx, rdx
    jz .n
    add [rdx + I_H], ecx
.n:
    mov rdx, [rbx + FI_NODE]
    cmp dword [rdx + N_TYPE], NT_ELEMENT
    jne .r
    add [rdx + N_H], ecx
.r:
    ret

; f_align: ecx = allineamento dell'elemento rbx -> AL_*
f_align:
    mov rax, [rbx + FI_ST]
    movzx ecx, byte [rax + S_ASELF]
    cmp dword [rbx + FI_KIND], 2
    je .c
    test ecx, ecx
    jz .c
    dec ecx
    ret
.c:
    mov rax, [r15 + F_ST]
    movzx ecx, byte [rax + S_AITEMS]
    ret

; ============================================================================
; flex_children: rdi = contenitore flex (chiamata da layout_block al posto di flow_children)
; ============================================================================
flex_children:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov edi, F_SIZE
    call salloc
    mov r15, rax
    mov [r15 + F_NODE], rbx
    mov rsi, [rbx + N_STYLE]
    mov [r15 + F_ST], rsi
    call line_flush
    mov eax, [lpend]            ; niente margini fusi attraverso un contenitore flex
    add [ly], eax
    mov dword [lpend], 0
    mov eax, [lcx]
    mov [r15 + F_CX], eax
    mov [r15 + F_OLDCX], eax
    mov eax, [lcw]
    mov [r15 + F_CW], eax
    mov [r15 + F_OLDCW], eax
    movzx eax, byte [lalign]
    mov [r15 + F_OLDAL], eax
    mov eax, [cb_h]
    mov [r15 + F_CBH], eax
    mov rsi, [r15 + F_ST]
    mov eax, [rsi + S_GAPC]
    mov ecx, [r15 + F_CW]
    call resolve
    mov r12d, eax               ; column-gap
    mov eax, [rsi + S_GAPR]
    mov ecx, [r15 + F_CW]
    call resolve                ; row-gap
    test dword [rsi + S_FLAGS], SF_FCOL
    jnz .gcol
    mov [r15 + F_GAPX], eax
    mov [r15 + F_GAPM], r12d
    jmp .g1
.gcol:
    mov [r15 + F_GAPM], eax
    mov [r15 + F_GAPX], r12d
.g1:
    call f_collect
    cmp dword [r15 + F_N], 0
    je .restore
    mov rsi, [r15 + F_ST]
    test dword [rsi + S_FLAGS], SF_FCOL
    jnz .column
    call f_row
    jmp .restore
.column:
    call f_column
.restore:
    mov eax, [r15 + F_OLDCX]
    mov [lcx], eax
    mov eax, [r15 + F_OLDCW]
    mov [lcw], eax
    mov eax, [r15 + F_OLDAL]
    mov [lalign], al
    mov byte [line_open], 0
    mov byte [line_space], 0
    mov dword [line_x], 0
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; --- f_row: flex in riga ------------------------------------------------------------
f_row:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    ; misure e dimensione ipotetica di ogni elemento
    xor r13d, r13d
.m:
    cmp r13d, [r15 + F_N]
    jae .lines
    F_ITEM r13
    mov rdi, rbx
    call f_measure
    mov rsi, [rbx + FI_ST]
    xor eax, eax                ; margini (gli automatici valgono 0 qui)
    cmp dword [rbx + FI_KIND], 2
    je .mm
    mov eax, [rsi + S_ML]
    mov [rbx + FI_ML], eax
    add eax, [rsi + S_MR]
.mm:
    mov [rbx + FI_MM], eax
    cmp dword [rbx + FI_KIND], 2
    jne .nt
    mov dword [rbx + FI_ML], 0
    mov dword [rbx + FI_GROW], 0    ; il testo anonimo: flex 0 1 auto
    mov dword [rbx + FI_SHR], 100
    mov eax, [rbx + FI_MAX]
    mov [rbx + FI_BASE], eax
    mov eax, [rbx + FI_MIN]
    mov [rbx + FI_MIN], eax
    mov dword [rbx + FI_MAX], 0x3FFFFFFF
    jmp .hyp
.nt:
    mov eax, [rsi + S_GROW]
    mov [rbx + FI_GROW], eax
    mov eax, [rsi + S_SHRINK]
    mov [rbx + FI_SHR], eax
    ; base: flex-basis, width, contenuto
    mov eax, [rsi + S_BASIS]
    mov ecx, [r15 + F_CW]
    cmp eax, AUTO
    je .bw
    call f_bbox
    jmp .bset
.bw:
    mov eax, [rsi + S_WIDTH]
    mov ecx, [r15 + F_CW]
    call f_bbox
    cmp eax, AUTO
    jne .bset
    mov eax, [rbx + FI_MAX]
    cmp dword [rbx + FI_KIND], 1
    jne .bset
.bset:
    mov [rbx + FI_BASE], eax
    ; minimo: min-width, oppure (auto) il contenuto minimo, ma non oltre width
    mov eax, [rsi + S_MINW]
    mov ecx, [r15 + F_CW]
    call f_bbox
    cmp eax, AUTO
    jne .minset
    xor eax, eax
    test byte [rsi + S_OVER], 1
    jnz .minset
    mov eax, [rbx + FI_MIN]
    mov edx, [rsi + S_WIDTH]
    cmp edx, AUTO
    je .minset
    push rax
    mov eax, edx
    mov ecx, [r15 + F_CW]
    call f_bbox
    mov edx, eax
    pop rax
    cmp edx, eax
    cmovl eax, edx
.minset:
    mov [rbx + FI_MIN], eax
    mov eax, [rsi + S_MAXW]
    mov ecx, [r15 + F_CW]
    call f_bbox
    cmp eax, AUTO
    jne .maxset
    mov eax, 0x3FFFFFFF
.maxset:
    cmp eax, [rbx + FI_MIN]
    jge .mx
    mov eax, [rbx + FI_MIN]
.mx:
    mov [rbx + FI_MAX], eax
.hyp:
    mov eax, [rbx + FI_BASE]
    cmp eax, [rbx + FI_MAX]
    jle .h1
    mov eax, [rbx + FI_MAX]
.h1:
    cmp eax, [rbx + FI_MIN]
    jge .h2
    mov eax, [rbx + FI_MIN]
.h2:
    mov [rbx + FI_HYP], eax
    mov [rbx + FI_TGT], eax
    inc r13d
    jmp .m
    ; righe
.lines:
    mov eax, [ly]
    mov [r15 + F_Y], eax
    mov dword [r15 + F_LS], 0
.line:
    mov ecx, [r15 + F_LS]
    cmp ecx, [r15 + F_N]
    jae .end
    ; quanti elementi in questa riga
    xor r12d, r12d              ; somma esterna
    mov r13d, ecx
.lf:
    cmp r13d, [r15 + F_N]
    jae .lfd
    F_ITEM r13
    mov eax, [rbx + FI_HYP]
    add eax, [rbx + FI_MM]
    cmp r13d, [r15 + F_LS]
    je .lf1
    add eax, [r15 + F_GAPM]
    mov rsi, [r15 + F_ST]
    test dword [rsi + S_FLAGS], SF_FWRAP
    jz .lf1
    lea edx, [r12 + rax]
    cmp edx, [r15 + F_CW]
    jg .lfd
.lf1:
    add r12d, eax
    inc r13d
    jmp .lf
.lfd:
    mov [r15 + F_LE], r13d
    mov eax, [r15 + F_CW]
    sub eax, r12d
    mov [r15 + F_FREE], eax
    ; flessibilita': piu' giri, gli elementi bloccati ai limiti escono dal conto
    mov ecx, [r15 + F_LS]
.unf:
    cmp ecx, [r15 + F_LE]
    jae .loop0
    F_ITEM rcx
    mov dword [rbx + FI_FROZ], 0
    inc ecx
    jmp .unf
.loop0:
    mov r14d, 8                 ; giri al massimo
.flexloop:
    ; spazio libero rimasto con le misure attuali
    xor r12d, r12d
    xor ebp, ebp                ; somma dei fattori
    mov ecx, [r15 + F_LS]
.fs:
    cmp ecx, [r15 + F_LE]
    jae .fsd
    F_ITEM rcx
    mov eax, [rbx + FI_TGT]
    add eax, [rbx + FI_MM]
    cmp ecx, [r15 + F_LS]
    je .fs1
    add eax, [r15 + F_GAPM]
.fs1:
    add r12d, eax
    cmp dword [rbx + FI_FROZ], 0
    jne .fs2
    cmp dword [r15 + F_FREE], 0
    jl .fsh
    add ebp, [rbx + FI_GROW]
    jmp .fs2
.fsh:
    mov eax, [rbx + FI_SHR]     ; restringimento pesato dalla base
    imul eax, [rbx + FI_BASE]
    add ebp, eax
.fs2:
    inc ecx
    jmp .fs
.fsd:
    mov eax, [r15 + F_CW]
    sub eax, r12d               ; spazio che manca o avanza adesso
    test ebp, ebp
    jz .flexd
    test eax, eax
    jz .flexd
    cmp dword [r15 + F_FREE], 0
    jl .neg
    test eax, eax
    jl .flexd
    jmp .dist
.neg:
    test eax, eax
    jg .flexd
.dist:
    mov r12d, eax               ; da distribuire
    xor r13d, r13d              ; qualcuno e' stato bloccato?
    mov ecx, [r15 + F_LS]
.d1:
    cmp ecx, [r15 + F_LE]
    jae .d2
    F_ITEM rcx
    cmp dword [rbx + FI_FROZ], 0
    jne .dn
    cmp dword [r15 + F_FREE], 0
    jl .dshr
    mov eax, [rbx + FI_GROW]
    jmp .dmul
.dshr:
    mov eax, [rbx + FI_SHR]
    imul eax, [rbx + FI_BASE]
.dmul:
    movsxd rax, eax
    movsxd rdx, r12d
    imul rax, rdx
    movsxd r8, ebp
    cqo
    idiv r8
    add eax, [rbx + FI_TGT]
    cmp eax, [rbx + FI_MAX]
    jle .dc1
    mov eax, [rbx + FI_MAX]
    mov dword [rbx + FI_FROZ], 1
    inc r13d
.dc1:
    cmp eax, [rbx + FI_MIN]
    jge .dc2
    mov eax, [rbx + FI_MIN]
    mov dword [rbx + FI_FROZ], 1
    inc r13d
.dc2:
    cmp eax, 0
    jge .dc3
    xor eax, eax
.dc3:
    mov [rbx + FI_TGT], eax
.dn:
    inc ecx
    jmp .d1
.d2:
    test r13d, r13d
    jz .flexd
    dec r14d
    jnz .flexloop
.flexd:
    ; spazio che resta: margini automatici, poi justify-content
    xor r12d, r12d
    xor r13d, r13d              ; margini auto
    mov ecx, [r15 + F_LS]
.r1:
    cmp ecx, [r15 + F_LE]
    jae .r2
    F_ITEM rcx
    mov eax, [rbx + FI_TGT]
    add eax, [rbx + FI_MM]
    cmp ecx, [r15 + F_LS]
    je .r1a
    add eax, [r15 + F_GAPM]
.r1a:
    add r12d, eax
    cmp dword [rbx + FI_KIND], 2
    je .r1b
    mov rsi, [rbx + FI_ST]
    test dword [rsi + S_FLAGS], SF_MLAUTO
    jz .r1c
    inc r13d
.r1c:
    test dword [rsi + S_FLAGS], SF_MRAUTO
    jz .r1b
    inc r13d
.r1b:
    inc ecx
    jmp .r1
.r2:
    mov eax, [r15 + F_CW]
    sub eax, r12d
    mov r12d, eax               ; avanzo (anche negativo)
    mov [r15 + F_AUTOM], r13d
    xor r14d, r14d              ; spostamento iniziale
    xor ebp, ebp                ; spazio fra gli elementi in piu'
    test r12d, r12d
    jle .place
    test r13d, r13d
    jz .jc
    mov eax, r12d
    xor edx, edx
    div r13d
    mov [r15 + F_AUTOM], eax    ; ogni margine automatico
    jmp .place
.jc:
    mov rsi, [r15 + F_ST]
    movzx eax, byte [rsi + S_JUSTIFY]
    and eax, 7
    mov ecx, [r15 + F_LE]
    sub ecx, [r15 + F_LS]       ; n
    test dword [rsi + S_FLAGS], SF_FREV ; al contrario: start e end si scambiano
    jz .jc0
    cmp eax, JC_START
    jne .jc00
    mov eax, JC_END
    jmp .jc0
.jc00:
    cmp eax, JC_END
    jne .jc0
    mov eax, JC_START
.jc0:
    cmp eax, JC_END
    jne .jc1
    mov r14d, r12d
    jmp .place
.jc1:
    cmp eax, JC_CENTER
    jne .jc2
    mov r14d, r12d
    shr r14d, 1
    jmp .place
.jc2:
    cmp eax, JC_BETWEEN
    jne .jc3
    dec ecx
    jz .place
    mov eax, r12d
    xor edx, edx
    div ecx
    mov ebp, eax
    jmp .place
.jc3:
    cmp eax, JC_AROUND
    jne .jc4
    mov eax, r12d
    xor edx, edx
    div ecx
    mov ebp, eax
    shr eax, 1
    mov r14d, eax
    jmp .place
.jc4:
    cmp eax, JC_EVENLY
    jne .place
    inc ecx
    mov eax, r12d
    xor edx, edx
    div ecx
    mov ebp, eax
    mov r14d, eax
.place:
    ; posizioni e impaginazione di ogni elemento
    mov r13d, [r15 + F_LS]
    mov r12d, [r15 + F_CX]
    add r12d, r14d              ; x corrente (bordo del margine sinistro)
    mov dword [r15 + F_LINEH], 0
.p1:
    cmp r13d, [r15 + F_LE]
    jae .cross
    F_ITEM r13
    cmp r13d, [r15 + F_LS]
    je .p2
    add r12d, [r15 + F_GAPM]
    add r12d, ebp
.p2:
    mov rsi, [rbx + FI_ST]
    xor r8d, r8d                ; margini automatici di questo elemento
    xor r9d, r9d
    cmp dword [rbx + FI_KIND], 2
    je .p3
    test dword [rsi + S_FLAGS], SF_MLAUTO
    jz .p2a
    mov r8d, [r15 + F_AUTOM]
.p2a:
    test dword [rsi + S_FLAGS], SF_MRAUTO
    jz .p3
    mov r9d, [r15 + F_AUTOM]
.p3:
    add r12d, r8d
    mov edi, r12d
    mov esi, [rbx + FI_TGT]
    add esi, [rbx + FI_MM]
    mov eax, esi
    add eax, r9d
    add r12d, eax
    ; row-reverse: a specchio nel contenitore
    mov rax, [r15 + F_ST]
    test dword [rax + S_FLAGS], SF_FREV
    jz .p4
    mov eax, [r15 + F_CX]
    add eax, [r15 + F_CX]
    add eax, [r15 + F_CW]
    sub eax, edi
    sub eax, esi
    mov edi, eax
.p4:
    mov [rbx + FI_X], edi
    mov edx, [r15 + F_Y]
    call f_place
    mov eax, [rbx + FI_H]
    cmp eax, [r15 + F_LINEH]
    jle .p5
    mov [r15 + F_LINEH], eax
.p5:
    inc r13d
    jmp .p1
.cross:
    ; altezza della riga: con una sola riga e un'altezza definita, quella del contenitore
    mov rsi, [r15 + F_ST]
    test dword [rsi + S_FLAGS], SF_FWRAP
    jnz .c0
    mov eax, [r15 + F_CBH]
    cmp eax, AUTO
    je .c0
    test eax, eax
    jle .c0
    cmp eax, [r15 + F_LINEH]
    jle .c0
    mov [r15 + F_LINEH], eax
.c0:
    mov r13d, [r15 + F_LS]
.c1:
    cmp r13d, [r15 + F_LE]
    jae .nextline
    F_ITEM r13
    mov r14d, [r15 + F_LINEH]
    sub r14d, [rbx + FI_H]      ; spazio in piu' in verticale
    jle .cn
    call f_align
    mov rsi, [rbx + FI_ST]
    cmp dword [rbx + FI_KIND], 2
    je .ca
    mov eax, [rsi + S_FLAGS]    ; margini automatici sopra/sotto: centro o fondo
    and eax, SF_MTAUTO | SF_MBAUTO
    jz .ca
    mov ecx, AL_END
    cmp eax, SF_MTAUTO
    je .ca
    mov ecx, AL_CENTER
    cmp eax, SF_MTAUTO | SF_MBAUTO
    je .ca
    mov ecx, AL_START
.ca:
    cmp ecx, AL_STRETCH
    jne .cnotst
    cmp dword [rbx + FI_KIND], 0
    jne .cn
    cmp dword [rsi + S_HEIGHT], AUTO
    jne .cn
    mov eax, [r15 + F_LINEH]
    call f_stretch
    jmp .cn
.cnotst:
    xor edx, edx
    cmp ecx, AL_END
    jne .cc
    mov edx, r14d
    jmp .cs
.cc:
    cmp ecx, AL_CENTER
    jne .cn
    mov edx, r14d
    shr edx, 1
.cs:
    test edx, edx
    jz .cn
    push rdx
    mov ecx, edx
    xor edx, edx
    mov rsi, [rbx + FI_TAIL0]
    mov rdi, [rbx + FI_TAIL1]
    call f_shift_range
    pop rcx
    mov rdi, [rbx + FI_NODE]
    cmp dword [rdi + N_TYPE], NT_ELEMENT
    jne .cn
    xor edx, edx
    call shift_boxes
.cn:
    inc r13d
    jmp .c1
.nextline:
    mov eax, [r15 + F_LINEH]
    add [r15 + F_Y], eax
    mov eax, [r15 + F_LE]
    mov [r15 + F_LS], eax
    cmp eax, [r15 + F_N]
    jae .end
    mov eax, [r15 + F_GAPX]
    add [r15 + F_Y], eax
    jmp .line
.end:
    mov eax, [r15 + F_Y]
    mov [ly], eax
    mov dword [lpend], 0
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; --- f_column: flex in colonna ----------------------------------------------------------
f_column:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov eax, [ly]
    mov [r15 + F_Y], eax
    mov [r15 + F_LINEH], eax    ; inizio del contenuto
    mov dword [r15 + F_AUTOM], 0
    xor r13d, r13d
.l:
    cmp r13d, [r15 + F_N]
    jae .main
    F_ITEM r13
    test r13d, r13d
    jz .l0
    mov eax, [r15 + F_GAPM]
    add [r15 + F_Y], eax
.l0:
    ; larghezza: piena (stretch) o dal contenuto; x secondo l'allineamento
    mov rsi, [rbx + FI_ST]
    xor r12d, r12d              ; margini
    cmp dword [rbx + FI_KIND], 2
    je .l1
    mov r12d, [rsi + S_ML]
    add r12d, [rsi + S_MR]
.l1:
    call f_align
    mov r14d, ecx
    mov eax, [r15 + F_CW]       ; larghezza esterna
    cmp dword [rbx + FI_KIND], 2
    je .wset
    mov eax, [rsi + S_WIDTH]
    mov ecx, [r15 + F_CW]
    call f_bbox
    cmp eax, AUTO
    jne .wpx
    cmp r14d, AL_STRETCH
    jne .wfit
    cmp dword [rbx + FI_KIND], 1
    je .wfit
    mov eax, [r15 + F_CW]
    jmp .wset
.wfit:
    mov rdi, rbx
    call f_measure
    mov eax, [rbx + FI_MAX]
    mov ecx, [r15 + F_CW]
    sub ecx, r12d
    cmp eax, ecx
    jle .wpx
    mov eax, ecx
    cmp eax, [rbx + FI_MIN]
    jge .wpx
    mov eax, [rbx + FI_MIN]
.wpx:
    mov rsi, [rbx + FI_ST]      ; max-width e min-width
    push rax
    mov eax, [rsi + S_MAXW]
    mov ecx, [r15 + F_CW]
    call f_bbox
    mov edx, eax
    pop rax
    cmp edx, AUTO
    je .wmin
    cmp eax, edx
    cmovg eax, edx
.wmin:
    push rax
    mov eax, [rsi + S_MINW]
    mov ecx, [r15 + F_CW]
    call f_bbox
    mov edx, eax
    pop rax
    cmp edx, AUTO
    je .wm
    cmp eax, edx
    cmovl eax, edx
.wm:
    add eax, r12d
.wset:
    cmp dword [rbx + FI_KIND], 1
    jne .wset2
    push rax
    mov rdi, [rbx + FI_NODE]    ; riquadri: misure naturali (FI_AH)
    call atomic_info
    mov [rbx + FI_AH], edx
    pop rax
.wset2:
    mov [rbx + FI_MM], r12d
    mov [rbx + FI_TGT], eax
    sub [rbx + FI_TGT], r12d
    mov esi, eax
    mov edi, [r15 + F_CX]
    mov eax, [r15 + F_CW]
    sub eax, esi
    jle .x
    mov rdx, [rbx + FI_ST]
    cmp dword [rbx + FI_KIND], 2
    je .x
    test dword [rdx + S_FLAGS], SF_MLAUTO
    jz .xa
    test dword [rdx + S_FLAGS], SF_MRAUTO
    jz .xe
    shr eax, 1
    add edi, eax
    jmp .x
.xa:
    test dword [rdx + S_FLAGS], SF_MRAUTO
    jnz .x
    cmp r14d, AL_END
    jne .xc
.xe:
    add edi, eax
    jmp .x
.xc:
    cmp r14d, AL_CENTER
    jne .x
    shr eax, 1
    add edi, eax
.x:
    mov edx, [r15 + F_Y]
    call f_place
    mov eax, [rbx + FI_H]
    add [r15 + F_Y], eax
    mov rsi, [rbx + FI_ST]      ; margini automatici in verticale
    cmp dword [rbx + FI_KIND], 2
    je .x2
    test dword [rsi + S_FLAGS], SF_MTAUTO
    jz .x1
    inc dword [r15 + F_AUTOM]
.x1:
    test dword [rsi + S_FLAGS], SF_MBAUTO
    jz .x2
    inc dword [r15 + F_AUTOM]
.x2:
    inc r13d
    jmp .l
.main:
    ; spazio libero (solo con un'altezza definita): flex-grow, margini auto, justify-content
    mov eax, [r15 + F_CBH]
    cmp eax, AUTO
    jne .defh
    mov rsi, [r15 + F_ST]       ; altezza automatica: conta min-height in px (min-height: 100vh)
    mov eax, [rsi + S_MINH]
    test eax, PCT
    jnz .end
    test eax, eax
    jle .end
    cmp byte [rsi + S_BOXS], 0
    je .mh
    sub eax, [rsi + S_PT]
    sub eax, [rsi + S_PB]
    sub eax, [rsi + S_BW]
    sub eax, [rsi + S_BW]
.mh:
    mov [r15 + F_CBH], eax
.defh:
    test eax, eax
    jle .end
    mov r12d, [r15 + F_LINEH]   ; inizio del contenuto
    add r12d, eax
    sub r12d, [r15 + F_Y]       ; avanzo
    jle .end
    xor ebp, ebp                ; somma di flex-grow
    xor r13d, r13d
.g:
    cmp r13d, [r15 + F_N]
    jae .gd
    F_ITEM r13
    cmp dword [rbx + FI_KIND], 2
    je .gn
    mov rsi, [rbx + FI_ST]
    add ebp, [rsi + S_GROW]
.gn:
    inc r13d
    jmp .g
.gd:
    xor r14d, r14d              ; spostamento accumulato
    mov rsi, [r15 + F_ST]
    test ebp, ebp
    jnz .grow
    mov ecx, [r15 + F_AUTOM]
    test ecx, ecx
    jnz .autom
    movzx eax, byte [rsi + S_JUSTIFY]
    and eax, 7
    cmp eax, JC_END
    jne .j1
    mov r14d, r12d
    xor r12d, r12d              ; poi niente fra gli elementi
    jmp .shift
.j1:
    cmp eax, JC_CENTER
    jne .j2
    mov r14d, r12d
    shr r14d, 1
    xor r12d, r12d
    jmp .shift
.j2:
    cmp eax, JC_BETWEEN
    jne .end
    mov ecx, [r15 + F_N]
    dec ecx
    jz .end
    mov eax, r12d
    xor edx, edx
    div ecx
    mov r12d, eax               ; fra un elemento e l'altro
    jmp .between
.autom:
    mov eax, r12d
    xor edx, edx
    div ecx
    mov r12d, eax               ; ogni margine automatico
    xor r13d, r13d
.am:
    cmp r13d, [r15 + F_N]
    jae .shdone
    F_ITEM r13
    mov rsi, [rbx + FI_ST]
    cmp dword [rbx + FI_KIND], 2
    je .am3
    test dword [rsi + S_FLAGS], SF_MTAUTO
    jz .am1
    add r14d, r12d
.am1:
    call .mv
    test dword [rsi + S_FLAGS], SF_MBAUTO
    jz .am2
    add r14d, r12d
.am2:
    inc r13d
    jmp .am
.am3:
    call .mv
    inc r13d
    jmp .am
.grow:
    xor r13d, r13d              ; ognuno cresce della sua parte, i seguenti scendono
.gr:
    cmp r13d, [r15 + F_N]
    jae .shdone
    F_ITEM r13
    call .mv
    cmp dword [rbx + FI_KIND], 2
    je .gr2
    mov rsi, [rbx + FI_ST]
    mov eax, [rsi + S_GROW]
    test eax, eax
    jz .gr2
    imul eax, r12d
    xor edx, edx
    div ebp
    push rax
    add eax, [rbx + FI_H]
    call f_stretch
    pop rax
    add r14d, eax
.gr2:
    inc r13d
    jmp .gr
.between:
    xor r13d, r13d
.bt:
    cmp r13d, [r15 + F_N]
    jae .shdone
    F_ITEM r13
    call .mv
    add r14d, r12d
    inc r13d
    jmp .bt
.shift:                         ; tutti giu' di r14d
    xor r13d, r13d
.sh:
    cmp r13d, [r15 + F_N]
    jae .shdone
    F_ITEM r13
    call .mv
    inc r13d
    jmp .sh
.shdone:
    mov eax, [r15 + F_CBH]
    add eax, [r15 + F_LINEH]
    mov [r15 + F_Y], eax
.end:
    mov eax, [r15 + F_Y]
    mov [ly], eax
    mov dword [lpend], 0
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.mv:                            ; sposta l'elemento rbx in giu' di r14d
    test r14d, r14d
    jz .mvr
    push rsi
    xor edx, edx
    mov ecx, r14d
    mov rsi, [rbx + FI_TAIL0]
    mov rdi, [rbx + FI_TAIL1]
    call f_shift_range
    mov rdi, [rbx + FI_NODE]
    cmp dword [rdi + N_TYPE], NT_ELEMENT
    jne .mv1
    xor edx, edx
    mov ecx, r14d
    call shift_boxes
.mv1:
    pop rsi
.mvr:
    ret

; measure_flexrow: rdi = contenitore flex in riga -> m_min, m_max come measure_children (i figli
; uno accanto all'altro: comodo = somma, minimo = somma se non va a capo, altrimenti il piu' grande)
measure_flexrow:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13, [rdi + N_STYLE]
    xor r14d, r14d              ; somma dei minimi / il piu' grande
    xor r15d, r15d              ; somma dei comodi
    sub rsp, FI_SIZE
    mov rbx, [r12 + N_FIRST]
.l:
    test rbx, rbx
    jz .d
    mov eax, [rbx + N_TYPE]
    cmp eax, NT_TEXT
    jne .el
    mov rdi, rbx
    call f_text_blank
    jc .n
    mov [rsp + FI_ST], r13
    mov ecx, 2
    jmp .go
.el:
    cmp eax, NT_ELEMENT
    jne .n
    mov rsi, [rbx + N_STYLE]
    test rsi, rsi
    jz .n
    cmp byte [rsi + S_DISPLAY], D_NONE
    je .n
    cmp dword [rsi + S_POS], POS_ABSOLUTE
    je .n
    cmp dword [rsi + S_POS], POS_FIXED
    je .n
    mov [rsp + FI_ST], rsi
    mov rdi, rbx
    call atomic_info
    mov ecx, 1
    test eax, eax
    jnz .go
    xor ecx, ecx
.go:
    mov [rsp + FI_NODE], rbx
    mov [rsp + FI_KIND], ecx
    mov rdi, rsp
    call f_measure
    mov eax, [rsp + FI_MIN]
    mov edx, [rsp + FI_MAX]
    cmp dword [rsp + FI_KIND], 2
    je .add
    cmp dword [rsp + FI_KIND], 1
    jne .npct
    mov rdi, rbx
    call atomic_pct             ; campo o immagine in percentuale: minimo 0
    jnc .apx
    mov edx, eax
    xor eax, eax
    jmp .npct
.apx:
    mov edx, eax
.npct:
    mov rsi, [rsp + FI_ST]
    mov ecx, [rsi + S_ML]
    add ecx, [rsi + S_MR]
    add eax, ecx
    add edx, ecx
    mov ecx, [rsi + S_MINW]     ; min-width in px
    cmp ecx, AUTO
    je .add
    test ecx, PCT
    jnz .add
    cmp eax, ecx
    cmovl eax, ecx
    cmp edx, ecx
    cmovl edx, ecx
.add:
    test r15d, r15d
    jz .a1
    add edx, [r13 + S_GAPC]
.a1:
    add r15d, edx
    test dword [r13 + S_FLAGS], SF_FWRAP
    jnz .wrap
    add r14d, eax
    jmp .n
.wrap:
    cmp eax, r14d
    jle .n
    mov r14d, eax
.n:
    mov rbx, [rbx + N_NEXT]
    jmp .l
.d:
    add rsp, FI_SIZE
    call m_break
    cmp r14d, [m_min]
    jle .d1
    mov [m_min], r14d
.d1:
    cmp r15d, [m_max]
    jle .d2
    mov [m_max], r15d
.d2:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
