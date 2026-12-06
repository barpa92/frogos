; =============================================================================
;  Girino - brotli.asm: decodificatore Brotli (RFC 7932), per Content-Encoding: br
;
;    brotli_decode(rdi = uscita, rsi = dati compressi, rdx = loro lunghezza, rcx = spazio in uscita)
;        -> rax = byte prodotti, o < 0 se i dati non sono validi o l'uscita non basta
;
;  Tutto in un buffer lineare (la finestra e' l'uscita stessa). Codici prefissi canonici decodificati
;  con una tabella di 8 bit e, per i codici piu' lunghi, bit per bit. Dizionario statico e trasformazioni
;  generati dall'RFC (tools/brotligen.py: brotlidict.bin, brotlitab.inc).
; =============================================================================
bits 64
default rel

; un albero (codice prefisso): singolo (dword, -1 = no) | conteggi per lunghezza (16 word) |
; tabella rapida (256 dword: simbolo << 8 | lunghezza, 0 = codice piu' lungo di 8 bit) | simboli (word)
T_SINGLE    equ 0
T_COUNT     equ 4
T_FAST      equ 36
T_SYM       equ 36 + 1024
%define TSIZE(n) (T_SYM + 2 * (n) + 4) & ~7
LIT_SZ      equ TSIZE(256)
IC_SZ       equ TSIZE(704)
DST_SZ      equ TSIZE(16 + 120 + (48 << 3))
BT_SZ       equ TSIZE(258)
BC_SZ       equ TSIZE(26)
CM_SZ       equ TSIZE(272)

section .rodata
br_dict:    incbin "brotlidict.bin"
%include "brotlitab.inc"
ndbits:     db 0, 0, 0, 0, 10, 10, 11, 11, 10, 10, 10, 10, 10, 9, 9, 8, 7, 7, 8, 7, 7, 6, 6, 5, 5
cl_order:   db 1, 2, 3, 4, 0, 5, 17, 6, 16, 7, 8, 9, 10, 11, 12, 13, 14, 15
ins_base:   dd 0, 1, 2, 3, 4, 5, 6, 8, 10, 14, 18, 26, 34, 50, 66, 98, 130, 194, 322, 578, 1090, 2114, 6210, 22594
ins_extra:  db 0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 7, 8, 9, 10, 12, 14, 24
cpy_base:   dd 2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 14, 18, 22, 30, 38, 54, 70, 102, 134, 198, 326, 582, 1094, 2118
cpy_extra:  db 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 7, 8, 9, 10, 24
blk_base:   dd 1, 5, 9, 13, 17, 25, 33, 41, 49, 65, 81, 97, 113, 145, 177, 209, 241, 305, 369, 497, 753, 1265, 2289, 4337, 8433, 16625
blk_extra:  db 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 6, 6, 7, 8, 9, 10, 11, 12, 13, 24
cell_ins:   db 0, 0, 0, 0, 8, 8, 0, 16, 8, 16, 16
cell_cpy:   db 0, 8, 0, 8, 0, 8, 16, 0, 16, 8, 16
sd_idx:     db 0, 1, 2, 3, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1
sd_delta:   db 0, 0, 0, 0, -1, 1, -2, 2, -3, 3, -1, 1, -2, 2, -3, 3
lut0:
    db 0,  0,  0,  0,  0,  0,  0,  0,  0,  4,  4,  0,  0,  4,  0,  0
    db 0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0
    db 8, 12, 16, 12, 12, 20, 12, 16, 24, 28, 12, 12, 32, 12, 36, 12
    db 44, 44, 44, 44, 44, 44, 44, 44, 44, 44, 32, 32, 24, 40, 28, 12
    db 12, 48, 52, 52, 52, 48, 52, 52, 52, 48, 52, 52, 52, 52, 52, 48
    db 52, 52, 52, 52, 52, 48, 52, 52, 52, 52, 52, 24, 12, 28, 12, 12
    db 12, 56, 60, 60, 60, 56, 60, 60, 60, 56, 60, 60, 60, 60, 60, 56
    db 60, 60, 60, 60, 60, 56, 60, 60, 60, 60, 60, 24, 12, 28, 12,  0
    times 4 db 0, 1, 0, 1, 0, 1, 0, 1, 0, 1, 0, 1, 0, 1, 0, 1
    times 4 db 2, 3, 2, 3, 2, 3, 2, 3, 2, 3, 2, 3, 2, 3, 2, 3
lut1:
    times 32 db 0
    db 0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1
    db 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1
    db 1, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2
    db 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1
    db 1, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3
    db 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 1, 1, 1, 1, 0
    times 96 db 0
    times 32 db 2
lut2:
    db 0
    times 15 db 1
    times 48 db 2
    times 64 db 3
    times 64 db 4
    times 48 db 5
    times 15 db 6
    db 7

section .bss
alignb 16
br_buf:     resq 1              ; bit non ancora usati (dal meno significativo)
br_ptr:     resq 1
br_end:     resq 1
br_cnt:     resd 1
br_err:     resd 1
out_base:   resq 1
out_cap:    resq 1
window:     resq 1
doffset:    resd 26
nbl:        resd 3              ; tipi di blocco per categoria (letterali, inserisci-e-copia, distanze)
bcur:       resd 3
bprev:      resd 3
blen:       resd 3
npostfix:   resd 1
ndirect:    resd 1
ntreesl:    resd 1
ntreesd:    resd 1
dalpha:     resd 1
rb:         resd 4              ; ultime quattro distanze (rb[0] = l'ultima)
cmode:      resb 256
cmapl:      resb 64 * 256
cmapd:      resb 4 * 256
lens:       resb 720
cl_lens:    resb 20
cl_tree:    resb TSIZE(18)
cm_tree:    resb CM_SZ
bt_trees:   resb 3 * BT_SZ
bc_trees:   resb 3 * BC_SZ
lit_trees:  resb 256 * LIT_SZ
ic_trees:   resb 256 * IC_SZ
dst_trees:  resb 256 * DST_SZ
offs:       resw 17
mtf:        resb 256

section .text
global brotli_decode

; --- bit --------------------------------------------------------------------------
; getbits: ecx = n (0..24) -> eax. Tocca solo rax, rcx, rdx.
getbits:
    mov eax, [br_cnt]
    cmp eax, ecx
    jb .fill
.have:
    sub eax, ecx
    mov [br_cnt], eax
    mov rax, [br_buf]
    mov rdx, rax
    shr rdx, cl
    mov [br_buf], rdx
    mov edx, 1
    shl edx, cl
    dec edx
    and eax, edx
    ret
.fill:
    push rcx
.f: mov rdx, [br_ptr]
    cmp rdx, [br_end]
    jae .over
    movzx edx, byte [rdx]
    inc qword [br_ptr]
    mov ecx, eax
    shl rdx, cl
    or [br_buf], rdx
.f2:
    add eax, 8
    cmp eax, [rsp]
    jb .f
    pop rcx
    jmp .have
.over:                          ; oltre la fine: zeri, e l'errore resta segnato
    mov dword [br_err], 1
    jmp .f2

; fill56: almeno 16 bit nel buffer se ci sono dati (per la tabella rapida); tocca rax, rcx, rdx
peek_fill:
    mov eax, [br_cnt]
.l: cmp eax, 16
    jae .r
    mov rdx, [br_ptr]
    cmp rdx, [br_end]
    jae .r
    movzx edx, byte [rdx]
    inc qword [br_ptr]
    mov ecx, eax
    shl rdx, cl
    or [br_buf], rdx
    add eax, 8
    mov [br_cnt], eax
    jmp .l
.r: ret

; --- codici prefissi --------------------------------------------------------------------
; huff_dec: rdi = albero -> eax = simbolo. Tocca rax, rcx, rdx, r8-r11.
huff_dec:
    mov eax, [rdi + T_SINGLE]
    cmp eax, -1
    jne .r
    call peek_fill
    mov eax, [br_buf]
    movzx eax, al               ; i prossimi 8 bit (al contrario: il primo bit e' il piu' basso)
    mov eax, [rdi + T_FAST + rax * 4]
    test eax, eax
    jz .slow
    movzx ecx, al               ; lunghezza
    cmp ecx, [br_cnt]
    ja .slow                    ; non ci sono abbastanza bit: strada lenta (segna l'errore)
    sub [br_cnt], ecx
    shr qword [br_buf], cl
    shr eax, 8
.r: ret
.slow:                          ; bit per bit (come puff)
    push rbx
    xor r8d, r8d                ; codice
    xor r9d, r9d                ; primo codice della lunghezza
    xor r10d, r10d              ; indice
    mov r11d, 1
.l: mov ecx, 1
    call getbits
    or r8d, eax
    movzx edx, word [rdi + T_COUNT + r11 * 2]
    lea eax, [r9 + rdx]
    cmp r8d, eax
    jb .found
    add r10d, edx
    mov r9d, eax
    shl r9d, 1
    shl r8d, 1
    inc r11d
    cmp r11d, 16
    jb .l
    mov dword [br_err], 1
    xor eax, eax
    pop rbx
    ret
.found:
    sub r8d, r9d
    add r10d, r8d
    movzx eax, word [rdi + T_SYM + r10 * 2]
    pop rbx
    ret

; build: rdi = albero, rsi = lunghezze (byte), edx = simboli -> albero canonico (CF se troppi codici)
build:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    mov ebx, edx
    mov dword [r12 + T_SINGLE], -1
    lea rdi, [r12 + T_COUNT]
    xor eax, eax
    mov ecx, (T_SYM - T_COUNT) / 4
    rep stosd
    xor ecx, ecx
.c: cmp ecx, ebx
    jae .cd
    movzx eax, byte [r13 + rcx]
    inc word [r12 + T_COUNT + rax * 2]
    inc ecx
    jmp .c
.cd:
    mov word [r12 + T_COUNT], 0
    xor eax, eax                ; scostamenti
    mov word [offs + 2], 0
    mov ecx, 1
.o: movzx edx, word [r12 + T_COUNT + rcx * 2]
    add eax, edx
    mov [offs + rcx * 2 + 2], ax
    inc ecx
    cmp ecx, 15
    jb .o
    xor ecx, ecx
.s: cmp ecx, ebx
    jae .fast
    movzx eax, byte [r13 + rcx]
    test eax, eax
    jz .sn
    movzx edx, word [offs + rax * 2]
    inc word [offs + rax * 2]
    mov [r12 + T_SYM + rdx * 2], cx
.sn:
    inc ecx
    jmp .s
.fast:                          ; tabella rapida: ogni codice di lunghezza <= 8, rovesciato, ripetuto
    xor r8d, r8d                ; codice canonico
    xor r9d, r9d                ; indice nei simboli
    mov r10d, 1                 ; lunghezza
.fl:
    movzx r11d, word [r12 + T_COUNT + r10 * 2]
.fc:
    test r11d, r11d
    jz .fnext
    ; rovescia r8 su r10 bit
    xor eax, eax
    mov edx, r8d
    mov ecx, r10d
.rv:
    shl eax, 1
    mov ebx, edx
    and ebx, 1
    or eax, ebx
    shr edx, 1
    dec ecx
    jnz .rv
    movzx edx, word [r12 + T_SYM + r9 * 2]
    shl edx, 8
    or edx, r10d
    mov ecx, r10d
    mov ebx, 1
    shl ebx, cl
    mov ecx, ebx
.fp:                            ; tutte le voci che cominciano con questi bit
    cmp eax, 256
    jae .fd
    mov [r12 + T_FAST + rax * 4], edx
    add eax, ecx
    jmp .fp
.fd:
    inc r8d
    inc r9d
    dec r11d
    jmp .fc
.fnext:
    shl r8d, 1
    inc r10d
    cmp r10d, 8
    jbe .fl
    clc
    pop r13
    pop r12
    pop rbx
    ret

; read_prefix: rdi = albero, esi = dimensione dell'alfabeto -> CF se non valido
read_prefix:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    mov r12, rdi
    mov r13d, esi
    mov ecx, 2
    call getbits
    cmp eax, 1
    je .simple
    ; --- complesso: lunghezze del codice delle lunghezze
    mov ebx, eax                ; HSKIP
    lea rdi, [cl_lens]
    xor eax, eax
    mov ecx, 20
    rep stosb
    mov ebp, 32                 ; spazio
    xor r14d, r14d              ; non nulle
    xor r15d, r15d              ; ultimo simbolo non nullo
.cl:
    cmp ebx, 18
    jae .cle
    mov ecx, 2
    call getbits
    xor edx, edx
    cmp eax, 1
    jb .clv                     ; 00 -> 0
    mov edx, 4
    je .clv                     ; 01 -> 4
    mov edx, 3
    cmp eax, 2
    je .clv                     ; 10 -> 3
    mov ecx, 1
    call getbits
    mov edx, 2
    test eax, eax
    jz .clv                     ; 011 -> 2
    mov ecx, 1
    call getbits
    mov edx, 1
    test eax, eax
    jz .clv                     ; 0111 -> 1
    mov edx, 5                  ; 1111 -> 5
.clv:
    movzx eax, byte [cl_order + rbx]
    mov [cl_lens + rax], dl
    inc ebx
    test edx, edx
    jz .cl
    mov r15d, eax
    inc r14d
    mov ecx, edx
    mov eax, 32
    shr eax, cl
    sub ebp, eax
    jg .cl
.cle:
    cmp r14d, 1
    je .one
    test ebp, ebp
    jnz .bad
    lea rdi, [cl_tree]
    lea rsi, [cl_lens]
    mov edx, 18
    call build
    jmp .lens
.one:
    mov dword [cl_tree + T_SINGLE], r15d
.lens:
    ; --- lunghezze dei simboli
    lea rdi, [lens]
    xor eax, eax
    mov ecx, 720
    rep stosb
    xor ebx, ebx                ; simbolo
    mov ebp, 32768              ; spazio
    mov dword [rsp], 8          ; lunghezza precedente non nulla
    mov dword [rsp + 4], 0      ; ripetizione
    mov dword [rsp + 8], 0      ; lunghezza ripetuta
.sl:
    cmp ebx, r13d
    jae .sle
    test ebp, ebp
    jle .sle
    lea rdi, [cl_tree]
    call huff_dec
    cmp dword [br_err], 0
    jne .bad
    cmp eax, 16
    jae .rep
    mov dword [rsp + 4], 0
    mov [lens + rbx], al
    inc ebx
    test eax, eax
    jz .sl
    mov [rsp], eax
    mov ecx, eax
    mov eax, 32768
    shr eax, cl
    sub ebp, eax
    jmp .sl
.rep:
    mov r14d, 2                 ; bit in piu'
    mov r15d, [rsp]             ; nuova lunghezza: la precedente (16) o 0 (17)
    cmp eax, 16
    je .r1
    mov r14d, 3
    xor r15d, r15d
.r1:
    cmp r15d, [rsp + 8]
    je .r2
    mov dword [rsp + 4], 0
    mov [rsp + 8], r15d
.r2:
    mov eax, [rsp + 4]          ; vecchia ripetizione
    mov [rsp + 12], eax
    test eax, eax
    jz .r3
    sub eax, 2
    mov ecx, r14d
    shl eax, cl
.r3:
    mov [rsp + 4], eax
    mov ecx, r14d
    call getbits
    add eax, 3
    add [rsp + 4], eax
    mov eax, [rsp + 4]
    sub eax, [rsp + 12]         ; quante in piu'
    lea edx, [rbx + rax]
    cmp edx, r13d
    ja .bad
    test r15d, r15d
    jz .r5
    mov ecx, 15
    sub ecx, r15d
    mov edx, eax
    shl edx, cl
    sub ebp, edx
.r5:
    test eax, eax
    jz .sl
    mov [lens + rbx], r15b
    inc ebx
    dec eax
    jmp .r5
.sle:
    test ebp, ebp
    jnz .bad
    mov rdi, r12
    lea rsi, [lens]
    mov edx, r13d
    call build
    jmp .ok
.simple:
    ; bit per simbolo: quanti servono per alfabeto - 1
    lea eax, [r13 - 1]
    xor r14d, r14d
.ab:
    test eax, eax
    jz .abd
    inc r14d
    shr eax, 1
    jmp .ab
.abd:
    mov ecx, 2
    call getbits
    lea ebp, [rax + 1]          ; NSYM
    xor ebx, ebx
.ss:
    cmp ebx, ebp
    jae .ssd
    mov ecx, r14d
    call getbits
    cmp eax, r13d
    jae .bad
    mov [rsp + rbx * 4], eax
    inc ebx
    jmp .ss
.ssd:
    xor ebx, ebx                ; tutti diversi?
.dd:
    lea ecx, [rbx + 1]
.dd2:
    cmp ecx, ebp
    jae .ddn
    mov eax, [rsp + rbx * 4]
    cmp eax, [rsp + rcx * 4]
    je .bad
    inc ecx
    jmp .dd2
.ddn:
    inc ebx
    cmp ebx, ebp
    jb .dd
    cmp ebp, 1
    jne .multi
    mov eax, [rsp]
    mov [r12 + T_SINGLE], eax
    jmp .ok
.multi:
    lea rdi, [lens]
    xor eax, eax
    mov ecx, 720
    rep stosb
    mov eax, [rsp]
    mov ecx, [rsp + 4]
    cmp ebp, 2
    jne .m3
    mov byte [lens + rax], 1
    mov byte [lens + rcx], 1
    jmp .mb
.m3:
    mov edx, [rsp + 8]
    cmp ebp, 3
    jne .m4
    mov byte [lens + rax], 1
    mov byte [lens + rcx], 2
    mov byte [lens + rdx], 2
    jmp .mb
.m4:
    mov r8d, [rsp + 12]
    push rax
    push rcx
    push rdx
    mov ecx, 1
    call getbits
    mov r9d, eax
    pop rdx
    pop rcx
    pop rax
    test r9d, r9d
    jnz .m4b
    mov byte [lens + rax], 2
    mov byte [lens + rcx], 2
    mov byte [lens + rdx], 2
    mov byte [lens + r8], 2
    jmp .mb
.m4b:
    mov byte [lens + rax], 1
    mov byte [lens + rcx], 2
    mov byte [lens + rdx], 3
    mov byte [lens + r8], 3
.mb:
    mov rdi, r12
    lea rsi, [lens]
    mov edx, r13d
    call build
.ok:
    cmp dword [br_err], 0
    jne .bad
    clc
    jmp .out
.bad:
    stc
.out:
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; varlen8: NBLTYPES, NTREES (1..256)
varlen8:
    mov ecx, 1
    call getbits
    test eax, eax
    jz .one
    mov ecx, 3
    call getbits
    test eax, eax
    jz .two
    push rbx
    mov ebx, eax
    mov ecx, eax
    call getbits
    mov ecx, ebx
    mov edx, 1
    shl edx, cl
    lea eax, [rax + rdx + 1]
    pop rbx
    ret
.two:
    mov eax, 2
    ret
.one:
    mov eax, 1
    ret

; read_cmap: rdi = mappa, esi = dimensione, edx = NTREES -> CF se non valida
read_cmap:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    mov r14d, edx
    mov ecx, 1
    call getbits
    xor r15d, r15d              ; RLEMAX
    test eax, eax
    jz .rl
    mov ecx, 4
    call getbits
    lea r15d, [rax + 1]
.rl:
    lea rdi, [cm_tree]
    lea esi, [r14 + r15]
    call read_prefix
    jc .bad
    xor ebx, ebx
.l: cmp ebx, r13d
    jae .ld
    lea rdi, [cm_tree]
    call huff_dec
    cmp dword [br_err], 0
    jne .bad
    test eax, eax
    jz .zero
    cmp eax, r15d
    ja .val
    mov ecx, eax                ; ripetizione di zeri: (1 << c) + c bit
    mov edx, 1
    shl edx, cl
    push rdx
    call getbits
    pop rdx
    add eax, edx
    lea edx, [rbx + rax]
    cmp edx, r13d
    ja .bad
.z: mov byte [r12 + rbx], 0
    inc ebx
    dec eax
    jnz .z
    jmp .l
.val:
    sub eax, r15d
    mov [r12 + rbx], al
    inc ebx
    jmp .l
.zero:
    mov byte [r12 + rbx], 0
    inc ebx
    jmp .l
.ld:
    mov ecx, 1
    call getbits
    test eax, eax
    jz .ok
    xor ecx, ecx                ; move-to-front inverso
.mi:
    mov [mtf + rcx], cl
    inc ecx
    cmp ecx, 256
    jb .mi
    xor ebx, ebx
.mt:
    cmp ebx, r13d
    jae .ok
    movzx ecx, byte [r12 + rbx]
    movzx eax, byte [mtf + rcx]
    mov [r12 + rbx], al
.ms:
    test ecx, ecx
    jz .md
    mov dl, [mtf + rcx - 1]
    mov [mtf + rcx], dl
    dec ecx
    jmp .ms
.md:
    mov [mtf], al
    inc ebx
    jmp .mt
.ok:
    cmp dword [br_err], 0
    jne .bad
    clc
    jmp .out
.bad:
    stc
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; block_count: ebx = categoria -> eax = numero di blocchi
block_count:
    imul rdi, rbx, BC_SZ
    lea rax, [bc_trees]
    add rdi, rax
    call huff_dec
    cmp eax, 26
    jae .bad
    push rax
    movzx ecx, byte [blk_extra + rax]
    call getbits
    pop rcx
    add eax, [blk_base + rcx * 4]
    ret
.bad:
    mov dword [br_err], 1
    xor eax, eax
    ret

; block_switch: ebx = categoria: nuovo tipo e nuovo conteggio
block_switch:
    imul rdi, rbx, BT_SZ
    lea rax, [bt_trees]
    add rdi, rax
    call huff_dec
    cmp eax, 1
    ja .abs
    je .next
    mov eax, [bprev + rbx * 4]  ; 0: il tipo precedente
    jmp .set
.next:
    mov eax, [bcur + rbx * 4]   ; 1: il tipo attuale + 1
    inc eax
    jmp .wrap
.abs:
    sub eax, 2
.wrap:
    cmp eax, [nbl + rbx * 4]
    jb .set
    sub eax, [nbl + rbx * 4]
.set:
    mov ecx, [bcur + rbx * 4]
    mov [bprev + rbx * 4], ecx
    mov [bcur + rbx * 4], eax
    call block_count
    mov [blen + rbx * 4], eax
    ret

; =============================================================================
brotli_decode:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 40
    mov [out_base], rdi
    mov [out_cap], rcx
    mov r12, rdi                ; uscita
    xor r13d, r13d              ; posizione
    mov [br_ptr], rsi
    add rdx, rsi
    mov [br_end], rdx
    xor eax, eax
    mov [br_buf], rax
    mov [br_cnt], eax
    mov [br_err], eax
    mov dword [rb], 4
    mov dword [rb + 4], 11
    mov dword [rb + 8], 15
    mov dword [rb + 12], 16
    ; scostamenti del dizionario
    xor eax, eax
    xor ecx, ecx
.do:
    mov [doffset + rcx * 4], eax
    cmp ecx, 25
    jae .dod
    movzx edx, byte [ndbits + rcx]
    cmp ecx, 4
    jb .don
    push rcx
    mov r8d, ecx
    mov ecx, edx
    mov edx, 1
    shl edx, cl
    imul edx, r8d
    pop rcx
    add eax, edx
.don:
    inc ecx
    jmp .do
.dod:
    ; WBITS
    mov ecx, 1
    call getbits
    mov edx, 16
    test eax, eax
    jz .wb
    mov ecx, 3
    call getbits
    lea edx, [rax + 17]
    test eax, eax
    jnz .wb
    mov ecx, 3
    call getbits
    mov edx, 17
    test eax, eax
    jz .wb
    cmp eax, 1
    je .bad                     ; finestra larga: non e' Brotli standard
    lea edx, [rax + 8]
.wb:
    mov ecx, edx
    mov eax, 1
    shl eax, cl
    sub eax, 16
    mov [window], rax
; --- blocchi ------------------------------------------------------------------------
.meta:
    cmp dword [br_err], 0
    jne .bad
    mov ecx, 1
    call getbits
    mov [rsp], eax              ; ISLAST
    test eax, eax
    jz .nl
    mov ecx, 1
    call getbits
    test eax, eax
    jnz .end                    ; ISLASTEMPTY
.nl:
    mov ecx, 2
    call getbits
    cmp eax, 3
    je .metadata
    lea ecx, [rax * 4 + 16]     ; MNIBBLES * 4 bit
    call getbits
    lea r15, [r13 + rax + 1]    ; fine del blocco nell'uscita
    cmp r15, [out_cap]
    ja .bad
    cmp dword [rsp], 0
    jne .comp
    mov ecx, 1
    call getbits
    test eax, eax
    jz .comp
    ; non compresso: al byte, poi copia
    mov ecx, [br_cnt]
    and ecx, 7
    call getbits
.uc:
    cmp r13, r15
    jae .meta
    cmp dword [br_cnt], 0
    je .ucd
    mov ecx, 8
    call getbits
    mov [r12 + r13], al
    inc r13
    jmp .uc
.ucd:
    mov rsi, [br_ptr]
    mov rcx, r15
    sub rcx, r13
    mov rax, [br_end]
    sub rax, rsi
    cmp rcx, rax
    ja .bad
    lea rdi, [r12 + r13]
    add [br_ptr], rcx
    add r13, rcx
    rep movsb
    jmp .meta
.metadata:
    mov ecx, 1
    call getbits
    test eax, eax
    jnz .bad
    mov ecx, 2
    call getbits
    xor ebx, ebx                ; MSKIPLEN
    test eax, eax
    jz .mskip
    lea ecx, [rax * 8]
    call getbits
    lea ebx, [rax + 1]
.mskip:
    mov ecx, [br_cnt]
    and ecx, 7
    call getbits
.ms:
    test ebx, ebx
    jz .msd
    mov ecx, 8
    call getbits
    dec ebx
    jmp .ms
.msd:
    cmp dword [rsp], 0
    jne .end
    jmp .meta
.comp:
    ; tipi di blocco delle tre categorie
    xor ebx, ebx
.cat:
    call varlen8
    mov [nbl + rbx * 4], eax
    mov dword [bcur + rbx * 4], 0
    mov dword [bprev + rbx * 4], 1
    mov dword [blen + rbx * 4], 1 << 24
    cmp eax, 2
    jb .catn
    imul rdi, rbx, BT_SZ
    lea rcx, [bt_trees]
    add rdi, rcx
    lea esi, [rax + 2]
    call read_prefix
    jc .bad
    imul rdi, rbx, BC_SZ
    lea rcx, [bc_trees]
    add rdi, rcx
    mov esi, 26
    call read_prefix
    jc .bad
    call block_count
    mov [blen + rbx * 4], eax
.catn:
    inc ebx
    cmp ebx, 3
    jb .cat
    mov ecx, 2
    call getbits
    mov [npostfix], eax
    mov ecx, 4
    call getbits
    mov ecx, [npostfix]
    shl eax, cl
    mov [ndirect], eax
    mov edx, 48
    shl edx, cl
    lea eax, [rax + rdx + 16]
    mov [dalpha], eax
    xor ebx, ebx                ; modi di contesto
.cmd:
    cmp ebx, [nbl]
    jae .cmdd
    mov ecx, 2
    call getbits
    mov [cmode + rbx], al
    inc ebx
    jmp .cmd
.cmdd:
    call varlen8
    mov [ntreesl], eax
    mov esi, [nbl]
    shl esi, 6
    lea rdi, [cmapl]
    cmp eax, 2
    jae .cml
    mov ecx, esi
    xor eax, eax
    rep stosb
    jmp .cmd2
.cml:
    mov edx, eax
    call read_cmap
    jc .bad
.cmd2:
    call varlen8
    mov [ntreesd], eax
    mov esi, [nbl + 8]
    shl esi, 2
    lea rdi, [cmapd]
    cmp eax, 2
    jae .cmdl
    mov ecx, esi
    xor eax, eax
    rep stosb
    jmp .trees
.cmdl:
    mov edx, eax
    call read_cmap
    jc .bad
.trees:
    xor ebx, ebx
.tl:
    cmp ebx, [ntreesl]
    jae .ti
    imul rdi, rbx, LIT_SZ
    lea rax, [lit_trees]
    add rdi, rax
    mov esi, 256
    call read_prefix
    jc .bad
    inc ebx
    jmp .tl
.ti:
    xor ebx, ebx
.ti2:
    cmp ebx, [nbl + 4]
    jae .td
    imul rdi, rbx, IC_SZ
    lea rax, [ic_trees]
    add rdi, rax
    mov esi, 704
    call read_prefix
    jc .bad
    inc ebx
    jmp .ti2
.td:
    xor ebx, ebx
.td2:
    cmp ebx, [ntreesd]
    jae .cmds
    imul rdi, rbx, DST_SZ
    lea rax, [dst_trees]
    add rdi, rax
    mov esi, [dalpha]
    call read_prefix
    jc .bad
    inc ebx
    jmp .td2
; --- comandi -----------------------------------------------------------------------
.cmds:
    cmp r13, r15
    jae .mend
    cmp dword [br_err], 0
    jne .bad
    cmp dword [blen + 4], 0
    jne .ic
    mov ebx, 1
    call block_switch
.ic:
    dec dword [blen + 4]
    mov eax, [bcur + 4]
    imul rdi, rax, IC_SZ
    lea rax, [ic_trees]
    add rdi, rax
    call huff_dec
    cmp eax, 704
    jae .bad
    mov ebp, eax                ; codice inserisci-e-copia
    mov ecx, eax
    shr ecx, 6
    movzx edx, byte [cell_ins + rcx]
    movzx r8d, byte [cell_cpy + rcx]
    mov ecx, eax
    shr ecx, 3
    and ecx, 7
    add edx, ecx                ; codice della lunghezza da inserire
    and eax, 7
    add r8d, eax                ; codice della lunghezza da copiare
    mov [rsp + 8], r8d
    movzx ecx, byte [ins_extra + rdx]
    push rdx
    call getbits
    pop rdx
    add eax, [ins_base + rdx * 4]
    mov [rsp + 4], eax          ; quanti letterali
    mov r8d, [rsp + 8]
    movzx ecx, byte [cpy_extra + r8]
    call getbits
    mov r8d, [rsp + 8]
    add eax, [cpy_base + r8 * 4]
    mov [rsp + 8], eax          ; lunghezza della copia
    ; letterali
    mov r14d, [rsp + 4]
    lea rax, [r13 + r14]
    cmp rax, r15
    ja .bad
.lit:
    test r14d, r14d
    jz .litd
    cmp dword [blen], 0
    jne .l1
    xor ebx, ebx
    call block_switch
.l1:
    dec dword [blen]
    mov ebx, [bcur]
    movzx eax, byte [cmode + rbx]
    xor ecx, ecx                ; p1
    xor edx, edx                ; p2
    test r13, r13
    jz .ctx
    movzx ecx, byte [r12 + r13 - 1]
    cmp r13, 1
    je .ctx
    movzx edx, byte [r12 + r13 - 2]
.ctx:
    cmp eax, 1
    jb .lsb
    je .msb
    cmp eax, 2
    je .utf
    movzx eax, byte [lut2 + rcx]
    shl eax, 3
    movzx ecx, byte [lut2 + rdx]
    or eax, ecx
    jmp .cid
.lsb:
    mov eax, ecx
    and eax, 63
    jmp .cid
.msb:
    mov eax, ecx
    shr eax, 2
    jmp .cid
.utf:
    movzx eax, byte [lut0 + rcx]
    movzx ecx, byte [lut1 + rdx]
    or eax, ecx
.cid:
    shl ebx, 6
    add ebx, eax
    movzx eax, byte [cmapl + rbx]
    imul rdi, rax, LIT_SZ
    lea rax, [lit_trees]
    add rdi, rax
    call huff_dec
    mov [r12 + r13], al
    inc r13
    dec r14d
    jmp .lit
.litd:
    cmp r13, r15
    jae .mend                   ; blocco finito: la copia non conta
    ; distanza
    cmp ebp, 128
    jae .dexp
    mov eax, [rb]               ; implicita: l'ultima, non si ripete nell'anello
    xor ebp, ebp                ; ebp = 0: niente da registrare
    jmp .dist
.dexp:
    cmp dword [blen + 8], 0
    jne .d1
    mov ebx, 2
    call block_switch
.d1:
    dec dword [blen + 8]
    mov eax, [rsp + 8]
    cmp eax, 5
    jb .dc
    mov eax, 5
.dc:
    sub eax, 2                  ; contesto: 2, 3, 4, piu' di 4
    mov ebx, [bcur + 8]
    lea ebx, [rbx * 4 + rax]
    movzx eax, byte [cmapd + rbx]
    imul rdi, rax, DST_SZ
    lea rax, [dst_trees]
    add rdi, rax
    call huff_dec
    cmp eax, [dalpha]
    jae .bad
    mov ebp, 1                  ; da registrare
    cmp eax, 16
    jae .dlong
    test eax, eax
    jnz .ds
    xor ebp, ebp                ; codice 0: l'ultima, non si registra
.ds:
    movzx ecx, byte [sd_idx + rax]
    movsx edx, byte [sd_delta + rax]
    mov eax, [rb + rcx * 4]
    add eax, edx
    jmp .dist
.dlong:
    sub eax, 16
    cmp eax, [ndirect]
    jae .dx
    inc eax                     ; diretta: 1..NDIRECT
    jmp .dist
.dx:
    sub eax, [ndirect]
    mov r8d, eax                ; d
    mov ecx, [npostfix]
    inc ecx
    shr eax, cl
    inc eax
    mov r9d, eax                ; ndistbits
    mov eax, r8d
    mov ecx, [npostfix]
    shr eax, cl
    and eax, 1
    add eax, 2
    mov ecx, r9d
    shl eax, cl
    sub eax, 4                  ; offset
    mov r10d, eax
    push r8
    push r9
    push r10
    call getbits
    pop r10
    pop r9
    pop r8
    add eax, r10d
    mov ecx, [npostfix]
    shl eax, cl
    mov edx, 1
    shl edx, cl
    dec edx
    and r8d, edx                ; lcode
    add eax, r8d
    add eax, [ndirect]
    inc eax
.dist:                          ; eax = distanza, ebp = 1 se va registrata
    test eax, eax
    jle .bad
    mov ecx, eax
    mov rdx, r13                ; distanza massima: min(posizione, finestra)
    cmp rdx, [window]
    jbe .mx
    mov rdx, [window]
.mx:
    mov r9d, [rsp + 8]          ; lunghezza
    cmp rcx, rdx
    ja .dict
    test ebp, ebp
    jz .cp
    mov eax, [rb + 8]
    mov [rb + 12], eax
    mov eax, [rb + 4]
    mov [rb + 8], eax
    mov eax, [rb]
    mov [rb + 4], eax
    mov [rb], ecx
.cp:
    lea rax, [r13 + r9]
    cmp rax, r15
    ja .bad
    lea rdi, [r12 + r13]
    mov rsi, rdi
    sub rsi, rcx
    mov ecx, r9d
    add r13, r9
    rep movsb                   ; byte per byte: le copie che si sovrappongono si ripetono
    jmp .cmds
.dict:                          ; parola del dizionario statico: rcx = distanza, rdx = massima
    cmp r9d, 4
    jb .bad
    cmp r9d, 24
    ja .bad
    sub rcx, rdx
    dec rcx                     ; word_id
    mov r8, rcx
    movzx ecx, byte [ndbits + r9]
    mov rax, r8
    shr rax, cl                 ; trasformazione
    cmp rax, 120
    ja .bad
    mov r11, rax
    mov eax, 1
    shl eax, cl
    dec eax
    and r8d, eax                ; indice della parola
    imul r8d, r9d
    add r8d, [doffset + r9 * 4]
    lea rsi, [br_dict]
    add rsi, r8                 ; parola base (r9 byte)
    movzx eax, word [br_tr_off + r11 * 2]
    lea r10, [br_tr_data]
    add r10, rax                ; prefisso, tipo, suffisso
    lea rdi, [r12 + r13]
    lea rdx, [r12 + r15]        ; limite del blocco
.pre:
    mov al, [r10]
    inc r10
    test al, al
    jz .pred
    cmp rdi, rdx
    jae .bad
    stosb
    jmp .pre
.pred:
    movzx eax, byte [r10]       ; tipo
    inc r10
    mov ecx, r9d                ; lunghezza della parola
    cmp eax, 3
    jb .tw
    cmp eax, 12
    jae .ol
    sub eax, 2                  ; OmitFirst k
    cmp ecx, eax
    jb .empty
    add rsi, rax
    sub ecx, eax
    xor eax, eax
    jmp .tw
.ol:
    sub eax, 11                 ; OmitLast k
    cmp ecx, eax
    jb .empty
    sub ecx, eax
    xor eax, eax
    jmp .tw
.empty:
    xor ecx, ecx
    xor eax, eax
.tw:
    lea r8, [rdi + rcx]
    cmp r8, rdx
    ja .bad
    mov r8, rdi                 ; inizio della parola nell'uscita
    rep movsb
    mov r9, rdi                 ; fine
    cmp eax, 1
    jb .suf
    ja .fall
    cmp r8, r9                  ; FermentFirst
    jae .suf
    call ferment
    jmp .suf
.fall:
    cmp r8, r9                  ; FermentAll
    jae .suf
    call ferment
    add r8, rax
    jmp .fall
.suf:
    mov al, [r10]
    inc r10
    test al, al
    jz .sud
    cmp rdi, rdx
    jae .bad
    stosb
    jmp .suf
.sud:
    sub rdi, r12
    mov r13, rdi
    jmp .cmds
.mend:
    cmp dword [rsp], 0          ; era l'ultimo?
    je .meta
.end:
    cmp dword [br_err], 0
    jne .bad
    mov rax, r13
    jmp .out
.bad:
    mov rax, -1
.out:
    add rsp, 40
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
; ferment: r8 = byte della parola, r9 = fine -> rax = byte consumati (1, 2 o 3)
ferment:
    movzx eax, byte [r8]
    cmp eax, 192
    jae .f2
    sub eax, 'a'
    cmp eax, 25
    ja .f1
    xor byte [r8], 32
.f1:
    mov eax, 1
    ret
.f2:
    cmp eax, 224
    jae .f3
    lea rax, [r8 + 1]
    cmp rax, r9
    jae .f2r
    xor byte [r8 + 1], 32
.f2r:
    mov eax, 2
    ret
.f3:
    lea rax, [r8 + 2]
    cmp rax, r9
    jae .f3r
    xor byte [r8 + 2], 5
.f3r:
    mov eax, 3
    ret
