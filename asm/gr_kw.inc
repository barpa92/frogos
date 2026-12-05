; =============================================================================
;  gr_kw.inc - gracida: parole riservate (registri, istruzioni, prefissi,
;  dimensioni, direttive), in una tabella hash costruita all'avvio.
;  Si cercano senza badare a maiuscole e minuscole.
; =============================================================================

KW_KIND     equ 24
KW_P1       equ 25              ; istruzioni: gestore
KW_P2       equ 26
KW_P3       equ 27
KW_P4       equ 28
KW_P5       equ 29
KW_P6       equ 30
KW_P7       equ 31
KW_SIZE     equ 32

K_REG       equ 1
K_INSN      equ 2
K_PREFIX    equ 3
K_SIZE      equ 4               ; byte word ...: P1 = byte
K_DATA      equ 5               ; db dw ... resb ... incbin equ times
K_DIR       equ 6               ; section bits global ...
K_SPECIAL   equ 7               ; strict short near far rel abs nosplit seg wrt

; K_SPECIAL
SP_STRICT   equ 1
SP_SHORT    equ 2
SP_NEAR     equ 3
SP_FAR      equ 4
SP_REL      equ 5
SP_ABS      equ 6
SP_NOSPLIT  equ 7
SP_SEG      equ 8

; K_PREFIX: P1
PF_LOCK     equ 1
PF_REP      equ 2               ; rep / repe / repz: F3
PF_REPNE    equ 3               ; F2
PF_O16      equ 4
PF_O32      equ 5
PF_O64      equ 6
PF_A32      equ 7
PF_A64      equ 8
PF_SEG      equ 9               ; P2 = byte del prefisso
PF_A16      equ 10

; K_DATA: P1
D_DB        equ 1               ; P2 = dimensione dell'elemento
D_RES       equ 2               ; P2 = dimensione
D_INCBIN    equ 3
D_EQU       equ 4
D_TIMES     equ 5

; K_DIR: P1
DR_SECTION  equ 1
DR_BITS     equ 2
DR_GLOBAL   equ 3
DR_EXTERN   equ 4
DR_DEFAULT  equ 5
DR_ALIGN    equ 6
DR_ALIGNB   equ 7
DR_COMMON   equ 8
DR_ABSOLUTE equ 9
DR_ORG      equ 10
DR_CPU      equ 11
DR_STATIC   equ 12
DR_SECTALIGN equ 13
DR_USE      equ 14              ; use16/use32/use64: P2 = bit
DR_IGNORE   equ 15              ; warning, list...

section .bss
alignb 8
kwtab:      resq 3
kwlow:      resb 64

section .text

; kw_init: costruisce la tabella dalla lista statica
kw_init:
    push rbx
    push r12
    lea rdi, [kwtab]
    mov esi, 2048
    call ht_init
    lea rbx, [kwlist]
.l: movzx r12d, byte [rbx]
    test r12d, r12d
    jz .done
    mov edi, KW_SIZE
    call alloc
    lea rcx, [rbx + 1]
    mov [rax + HE_NAME], rcx
    mov [rax + HE_LEN], r12
    mov rcx, [rbx + r12 + 1]    ; tipo + 7 parametri
    mov [rax + KW_KIND], rcx
    push rax
    lea rdi, [rbx + 1]
    mov rsi, r12
    call hash
    mov rsi, [rsp]
    mov [rsi + HE_HASH], rax
    lea rdi, [kwtab]
    call ht_add
    pop rax
    lea rbx, [rbx + r12 + 9]
    jmp .l
.done:
    pop r12
    pop rbx
    ret

; kw_lookup(rdi = nome, rsi = lunghezza) -> rax = voce o 0
kw_lookup:
    cmp rsi, 63
    ja .none
    test rsi, rsi
    jz .none
    lea r8, [kwlow]
    xor ecx, ecx
.l: movzx eax, byte [rdi + rcx]
    lea edx, [rax - 'A']
    cmp edx, 25
    ja .s
    or eax, 0x20
.s: mov [r8 + rcx], al
    inc rcx
    cmp rcx, rsi
    jb .l
    push rsi
    lea rdi, [kwlow]
    call hash
    pop rdx
    mov rcx, rax
    lea rdi, [kwtab]
    lea rsi, [kwlow]
    jmp ht_find
.none:
    xor eax, eax
    ret

; ---------------------------------------------------------------------------
;  la lista (generata una volta con un piccolo programma, poi curata a mano):
;  lunghezza, nome, tipo, 7 parametri
%macro K 9
  db %%e - %%s
%%s: db %1
%%e: db %2, %3, %4, %5, %6, %7, %8, %9
%endmacro

section .rodata
kwlist:
    K "al", K_REG, 0, 0, RC_R8, 0, 0, 0, 0
    K "cl", K_REG, 0, 1, RC_R8, 0, 0, 0, 0
    K "dl", K_REG, 0, 2, RC_R8, 0, 0, 0, 0
    K "bl", K_REG, 0, 3, RC_R8, 0, 0, 0, 0
    K "ah", K_REG, 0, 4 | RG_HIGH, RC_R8, 0, 0, 0, 0
    K "ch", K_REG, 0, 5 | RG_HIGH, RC_R8, 0, 0, 0, 0
    K "dh", K_REG, 0, 6 | RG_HIGH, RC_R8, 0, 0, 0, 0
    K "bh", K_REG, 0, 7 | RG_HIGH, RC_R8, 0, 0, 0, 0
    K "spl", K_REG, 0, 4 | RG_REX, RC_R8, 0, 0, 0, 0
    K "bpl", K_REG, 0, 5 | RG_REX, RC_R8, 0, 0, 0, 0
    K "sil", K_REG, 0, 6 | RG_REX, RC_R8, 0, 0, 0, 0
    K "dil", K_REG, 0, 7 | RG_REX, RC_R8, 0, 0, 0, 0
    K "r8b", K_REG, 0, 8, RC_R8, 0, 0, 0, 0
    K "r8l", K_REG, 0, 8, RC_R8, 0, 0, 0, 0
    K "r9b", K_REG, 0, 9, RC_R8, 0, 0, 0, 0
    K "r9l", K_REG, 0, 9, RC_R8, 0, 0, 0, 0
    K "r10b", K_REG, 0, 10, RC_R8, 0, 0, 0, 0
    K "r10l", K_REG, 0, 10, RC_R8, 0, 0, 0, 0
    K "r11b", K_REG, 0, 11, RC_R8, 0, 0, 0, 0
    K "r11l", K_REG, 0, 11, RC_R8, 0, 0, 0, 0
    K "r12b", K_REG, 0, 12, RC_R8, 0, 0, 0, 0
    K "r12l", K_REG, 0, 12, RC_R8, 0, 0, 0, 0
    K "r13b", K_REG, 0, 13, RC_R8, 0, 0, 0, 0
    K "r13l", K_REG, 0, 13, RC_R8, 0, 0, 0, 0
    K "r14b", K_REG, 0, 14, RC_R8, 0, 0, 0, 0
    K "r14l", K_REG, 0, 14, RC_R8, 0, 0, 0, 0
    K "r15b", K_REG, 0, 15, RC_R8, 0, 0, 0, 0
    K "r15l", K_REG, 0, 15, RC_R8, 0, 0, 0, 0
    K "ax", K_REG, 0, 0, RC_R16, 0, 0, 0, 0
    K "cx", K_REG, 0, 1, RC_R16, 0, 0, 0, 0
    K "dx", K_REG, 0, 2, RC_R16, 0, 0, 0, 0
    K "bx", K_REG, 0, 3, RC_R16, 0, 0, 0, 0
    K "sp", K_REG, 0, 4, RC_R16, 0, 0, 0, 0
    K "bp", K_REG, 0, 5, RC_R16, 0, 0, 0, 0
    K "si", K_REG, 0, 6, RC_R16, 0, 0, 0, 0
    K "di", K_REG, 0, 7, RC_R16, 0, 0, 0, 0
    K "r8w", K_REG, 0, 8, RC_R16, 0, 0, 0, 0
    K "r9w", K_REG, 0, 9, RC_R16, 0, 0, 0, 0
    K "r10w", K_REG, 0, 10, RC_R16, 0, 0, 0, 0
    K "r11w", K_REG, 0, 11, RC_R16, 0, 0, 0, 0
    K "r12w", K_REG, 0, 12, RC_R16, 0, 0, 0, 0
    K "r13w", K_REG, 0, 13, RC_R16, 0, 0, 0, 0
    K "r14w", K_REG, 0, 14, RC_R16, 0, 0, 0, 0
    K "r15w", K_REG, 0, 15, RC_R16, 0, 0, 0, 0
    K "eax", K_REG, 0, 0, RC_R32, 0, 0, 0, 0
    K "ecx", K_REG, 0, 1, RC_R32, 0, 0, 0, 0
    K "edx", K_REG, 0, 2, RC_R32, 0, 0, 0, 0
    K "ebx", K_REG, 0, 3, RC_R32, 0, 0, 0, 0
    K "esp", K_REG, 0, 4, RC_R32, 0, 0, 0, 0
    K "ebp", K_REG, 0, 5, RC_R32, 0, 0, 0, 0
    K "esi", K_REG, 0, 6, RC_R32, 0, 0, 0, 0
    K "edi", K_REG, 0, 7, RC_R32, 0, 0, 0, 0
    K "r8d", K_REG, 0, 8, RC_R32, 0, 0, 0, 0
    K "r9d", K_REG, 0, 9, RC_R32, 0, 0, 0, 0
    K "r10d", K_REG, 0, 10, RC_R32, 0, 0, 0, 0
    K "r11d", K_REG, 0, 11, RC_R32, 0, 0, 0, 0
    K "r12d", K_REG, 0, 12, RC_R32, 0, 0, 0, 0
    K "r13d", K_REG, 0, 13, RC_R32, 0, 0, 0, 0
    K "r14d", K_REG, 0, 14, RC_R32, 0, 0, 0, 0
    K "r15d", K_REG, 0, 15, RC_R32, 0, 0, 0, 0
    K "rax", K_REG, 0, 0, RC_R64, 0, 0, 0, 0
    K "rcx", K_REG, 0, 1, RC_R64, 0, 0, 0, 0
    K "rdx", K_REG, 0, 2, RC_R64, 0, 0, 0, 0
    K "rbx", K_REG, 0, 3, RC_R64, 0, 0, 0, 0
    K "rsp", K_REG, 0, 4, RC_R64, 0, 0, 0, 0
    K "rbp", K_REG, 0, 5, RC_R64, 0, 0, 0, 0
    K "rsi", K_REG, 0, 6, RC_R64, 0, 0, 0, 0
    K "rdi", K_REG, 0, 7, RC_R64, 0, 0, 0, 0
    K "r8", K_REG, 0, 8, RC_R64, 0, 0, 0, 0
    K "r9", K_REG, 0, 9, RC_R64, 0, 0, 0, 0
    K "r10", K_REG, 0, 10, RC_R64, 0, 0, 0, 0
    K "r11", K_REG, 0, 11, RC_R64, 0, 0, 0, 0
    K "r12", K_REG, 0, 12, RC_R64, 0, 0, 0, 0
    K "r13", K_REG, 0, 13, RC_R64, 0, 0, 0, 0
    K "r14", K_REG, 0, 14, RC_R64, 0, 0, 0, 0
    K "r15", K_REG, 0, 15, RC_R64, 0, 0, 0, 0
    K "es", K_REG, 0, 0, RC_SREG, 0, 0, 0, 0
    K "cs", K_REG, 0, 1, RC_SREG, 0, 0, 0, 0
    K "ss", K_REG, 0, 2, RC_SREG, 0, 0, 0, 0
    K "ds", K_REG, 0, 3, RC_SREG, 0, 0, 0, 0
    K "fs", K_REG, 0, 4, RC_SREG, 0, 0, 0, 0
    K "gs", K_REG, 0, 5, RC_SREG, 0, 0, 0, 0
    K "cr0", K_REG, 0, 0, RC_CR, 0, 0, 0, 0
    K "dr0", K_REG, 0, 0, RC_DR, 0, 0, 0, 0
    K "cr1", K_REG, 0, 1, RC_CR, 0, 0, 0, 0
    K "dr1", K_REG, 0, 1, RC_DR, 0, 0, 0, 0
    K "cr2", K_REG, 0, 2, RC_CR, 0, 0, 0, 0
    K "dr2", K_REG, 0, 2, RC_DR, 0, 0, 0, 0
    K "cr3", K_REG, 0, 3, RC_CR, 0, 0, 0, 0
    K "dr3", K_REG, 0, 3, RC_DR, 0, 0, 0, 0
    K "cr4", K_REG, 0, 4, RC_CR, 0, 0, 0, 0
    K "dr4", K_REG, 0, 4, RC_DR, 0, 0, 0, 0
    K "cr5", K_REG, 0, 5, RC_CR, 0, 0, 0, 0
    K "dr5", K_REG, 0, 5, RC_DR, 0, 0, 0, 0
    K "cr6", K_REG, 0, 6, RC_CR, 0, 0, 0, 0
    K "dr6", K_REG, 0, 6, RC_DR, 0, 0, 0, 0
    K "cr7", K_REG, 0, 7, RC_CR, 0, 0, 0, 0
    K "dr7", K_REG, 0, 7, RC_DR, 0, 0, 0, 0
    K "cr8", K_REG, 0, 8, RC_CR, 0, 0, 0, 0
    K "dr8", K_REG, 0, 8, RC_DR, 0, 0, 0, 0
    K "cr9", K_REG, 0, 9, RC_CR, 0, 0, 0, 0
    K "dr9", K_REG, 0, 9, RC_DR, 0, 0, 0, 0
    K "cr10", K_REG, 0, 10, RC_CR, 0, 0, 0, 0
    K "dr10", K_REG, 0, 10, RC_DR, 0, 0, 0, 0
    K "cr11", K_REG, 0, 11, RC_CR, 0, 0, 0, 0
    K "dr11", K_REG, 0, 11, RC_DR, 0, 0, 0, 0
    K "cr12", K_REG, 0, 12, RC_CR, 0, 0, 0, 0
    K "dr12", K_REG, 0, 12, RC_DR, 0, 0, 0, 0
    K "cr13", K_REG, 0, 13, RC_CR, 0, 0, 0, 0
    K "dr13", K_REG, 0, 13, RC_DR, 0, 0, 0, 0
    K "cr14", K_REG, 0, 14, RC_CR, 0, 0, 0, 0
    K "dr14", K_REG, 0, 14, RC_DR, 0, 0, 0, 0
    K "cr15", K_REG, 0, 15, RC_CR, 0, 0, 0, 0
    K "dr15", K_REG, 0, 15, RC_DR, 0, 0, 0, 0
    K "xmm0", K_REG, 0, 0, RC_XMM, 0, 0, 0, 0
    K "ymm0", K_REG, 0, 0, RC_YMM, 0, 0, 0, 0
    K "xmm1", K_REG, 0, 1, RC_XMM, 0, 0, 0, 0
    K "ymm1", K_REG, 0, 1, RC_YMM, 0, 0, 0, 0
    K "xmm2", K_REG, 0, 2, RC_XMM, 0, 0, 0, 0
    K "ymm2", K_REG, 0, 2, RC_YMM, 0, 0, 0, 0
    K "xmm3", K_REG, 0, 3, RC_XMM, 0, 0, 0, 0
    K "ymm3", K_REG, 0, 3, RC_YMM, 0, 0, 0, 0
    K "xmm4", K_REG, 0, 4, RC_XMM, 0, 0, 0, 0
    K "ymm4", K_REG, 0, 4, RC_YMM, 0, 0, 0, 0
    K "xmm5", K_REG, 0, 5, RC_XMM, 0, 0, 0, 0
    K "ymm5", K_REG, 0, 5, RC_YMM, 0, 0, 0, 0
    K "xmm6", K_REG, 0, 6, RC_XMM, 0, 0, 0, 0
    K "ymm6", K_REG, 0, 6, RC_YMM, 0, 0, 0, 0
    K "xmm7", K_REG, 0, 7, RC_XMM, 0, 0, 0, 0
    K "ymm7", K_REG, 0, 7, RC_YMM, 0, 0, 0, 0
    K "xmm8", K_REG, 0, 8, RC_XMM, 0, 0, 0, 0
    K "ymm8", K_REG, 0, 8, RC_YMM, 0, 0, 0, 0
    K "xmm9", K_REG, 0, 9, RC_XMM, 0, 0, 0, 0
    K "ymm9", K_REG, 0, 9, RC_YMM, 0, 0, 0, 0
    K "xmm10", K_REG, 0, 10, RC_XMM, 0, 0, 0, 0
    K "ymm10", K_REG, 0, 10, RC_YMM, 0, 0, 0, 0
    K "xmm11", K_REG, 0, 11, RC_XMM, 0, 0, 0, 0
    K "ymm11", K_REG, 0, 11, RC_YMM, 0, 0, 0, 0
    K "xmm12", K_REG, 0, 12, RC_XMM, 0, 0, 0, 0
    K "ymm12", K_REG, 0, 12, RC_YMM, 0, 0, 0, 0
    K "xmm13", K_REG, 0, 13, RC_XMM, 0, 0, 0, 0
    K "ymm13", K_REG, 0, 13, RC_YMM, 0, 0, 0, 0
    K "xmm14", K_REG, 0, 14, RC_XMM, 0, 0, 0, 0
    K "ymm14", K_REG, 0, 14, RC_YMM, 0, 0, 0, 0
    K "xmm15", K_REG, 0, 15, RC_XMM, 0, 0, 0, 0
    K "ymm15", K_REG, 0, 15, RC_YMM, 0, 0, 0, 0
    K "st0", K_REG, 0, 0, RC_ST, 0, 0, 0, 0
    K "mm0", K_REG, 0, 0, RC_MMX, 0, 0, 0, 0
    K "st1", K_REG, 0, 1, RC_ST, 0, 0, 0, 0
    K "mm1", K_REG, 0, 1, RC_MMX, 0, 0, 0, 0
    K "st2", K_REG, 0, 2, RC_ST, 0, 0, 0, 0
    K "mm2", K_REG, 0, 2, RC_MMX, 0, 0, 0, 0
    K "st3", K_REG, 0, 3, RC_ST, 0, 0, 0, 0
    K "mm3", K_REG, 0, 3, RC_MMX, 0, 0, 0, 0
    K "st4", K_REG, 0, 4, RC_ST, 0, 0, 0, 0
    K "mm4", K_REG, 0, 4, RC_MMX, 0, 0, 0, 0
    K "st5", K_REG, 0, 5, RC_ST, 0, 0, 0, 0
    K "mm5", K_REG, 0, 5, RC_MMX, 0, 0, 0, 0
    K "st6", K_REG, 0, 6, RC_ST, 0, 0, 0, 0
    K "mm6", K_REG, 0, 6, RC_MMX, 0, 0, 0, 0
    K "st7", K_REG, 0, 7, RC_ST, 0, 0, 0, 0
    K "mm7", K_REG, 0, 7, RC_MMX, 0, 0, 0, 0
    K "byte", K_SIZE, 1, 0, 0, 0, 0, 0, 0
    K "word", K_SIZE, 2, 0, 0, 0, 0, 0, 0
    K "dword", K_SIZE, 4, 0, 0, 0, 0, 0, 0
    K "qword", K_SIZE, 8, 0, 0, 0, 0, 0, 0
    K "tword", K_SIZE, 10, 0, 0, 0, 0, 0, 0
    K "oword", K_SIZE, 16, 0, 0, 0, 0, 0, 0
    K "yword", K_SIZE, 32, 0, 0, 0, 0, 0, 0
    K "zword", K_SIZE, 64, 0, 0, 0, 0, 0, 0
    K "strict", K_SPECIAL, SP_STRICT, 0, 0, 0, 0, 0, 0
    K "short", K_SPECIAL, SP_SHORT, 0, 0, 0, 0, 0, 0
    K "near", K_SPECIAL, SP_NEAR, 0, 0, 0, 0, 0, 0
    K "far", K_SPECIAL, SP_FAR, 0, 0, 0, 0, 0, 0
    K "rel", K_SPECIAL, SP_REL, 0, 0, 0, 0, 0, 0
    K "abs", K_SPECIAL, SP_ABS, 0, 0, 0, 0, 0, 0
    K "nosplit", K_SPECIAL, SP_NOSPLIT, 0, 0, 0, 0, 0, 0
    K "seg", K_SPECIAL, SP_SEG, 0, 0, 0, 0, 0, 0
    K "wrt", K_SPECIAL, SP_SEG, 0, 0, 0, 0, 0, 0
    K "lock", K_PREFIX, PF_LOCK, 0, 0, 0, 0, 0, 0
    K "rep", K_PREFIX, PF_REP, 0, 0, 0, 0, 0, 0
    K "repe", K_PREFIX, PF_REP, 0, 0, 0, 0, 0, 0
    K "repz", K_PREFIX, PF_REP, 0, 0, 0, 0, 0, 0
    K "repne", K_PREFIX, PF_REPNE, 0, 0, 0, 0, 0, 0
    K "repnz", K_PREFIX, PF_REPNE, 0, 0, 0, 0, 0, 0
    K "o16", K_PREFIX, PF_O16, 0, 0, 0, 0, 0, 0
    K "o32", K_PREFIX, PF_O32, 0, 0, 0, 0, 0, 0
    K "o64", K_PREFIX, PF_O64, 0, 0, 0, 0, 0, 0
    K "a16", K_PREFIX, PF_A16, 0, 0, 0, 0, 0, 0
    K "a32", K_PREFIX, PF_A32, 0, 0, 0, 0, 0, 0
    K "a64", K_PREFIX, PF_A64, 0, 0, 0, 0, 0, 0
    K "db", K_DATA, D_DB, 1, 0, 0, 0, 0, 0
    K "dw", K_DATA, D_DB, 2, 0, 0, 0, 0, 0
    K "dd", K_DATA, D_DB, 4, 0, 0, 0, 0, 0
    K "dq", K_DATA, D_DB, 8, 0, 0, 0, 0, 0
    K "dt", K_DATA, D_DB, 10, 0, 0, 0, 0, 0
    K "do", K_DATA, D_DB, 16, 0, 0, 0, 0, 0
    K "dy", K_DATA, D_DB, 32, 0, 0, 0, 0, 0
    K "resb", K_DATA, D_RES, 1, 0, 0, 0, 0, 0
    K "resw", K_DATA, D_RES, 2, 0, 0, 0, 0, 0
    K "resd", K_DATA, D_RES, 4, 0, 0, 0, 0, 0
    K "resq", K_DATA, D_RES, 8, 0, 0, 0, 0, 0
    K "rest", K_DATA, D_RES, 10, 0, 0, 0, 0, 0
    K "reso", K_DATA, D_RES, 16, 0, 0, 0, 0, 0
    K "resy", K_DATA, D_RES, 32, 0, 0, 0, 0, 0
    K "incbin", K_DATA, D_INCBIN, 0, 0, 0, 0, 0, 0
    K "equ", K_DATA, D_EQU, 0, 0, 0, 0, 0, 0
    K "times", K_DATA, D_TIMES, 0, 0, 0, 0, 0, 0
    K "section", K_DIR, DR_SECTION, 0, 0, 0, 0, 0, 0
    K "segment", K_DIR, DR_SECTION, 0, 0, 0, 0, 0, 0
    K "bits", K_DIR, DR_BITS, 0, 0, 0, 0, 0, 0
    K "global", K_DIR, DR_GLOBAL, 0, 0, 0, 0, 0, 0
    K "extern", K_DIR, DR_EXTERN, 0, 0, 0, 0, 0, 0
    K "default", K_DIR, DR_DEFAULT, 0, 0, 0, 0, 0, 0
    K "align", K_DIR, DR_ALIGN, 0, 0, 0, 0, 0, 0
    K "alignb", K_DIR, DR_ALIGNB, 0, 0, 0, 0, 0, 0
    K "common", K_DIR, DR_COMMON, 0, 0, 0, 0, 0, 0
    K "absolute", K_DIR, DR_ABSOLUTE, 0, 0, 0, 0, 0, 0
    K "org", K_DIR, DR_ORG, 0, 0, 0, 0, 0, 0
    K "cpu", K_DIR, DR_CPU, 0, 0, 0, 0, 0, 0
    K "static", K_DIR, DR_STATIC, 0, 0, 0, 0, 0, 0
    K "sectalign", K_DIR, DR_SECTALIGN, 0, 0, 0, 0, 0, 0
    K "use16", K_DIR, DR_USE, 16, 0, 0, 0, 0, 0
    K "use32", K_DIR, DR_USE, 32, 0, 0, 0, 0, 0
    K "use64", K_DIR, DR_USE, 64, 0, 0, 0, 0, 0
    K "warning", K_DIR, DR_IGNORE, 0, 0, 0, 0, 0, 0
    K "list", K_DIR, DR_IGNORE, 0, 0, 0, 0, 0, 0
    K "float", K_DIR, DR_IGNORE, 0, 0, 0, 0, 0, 0
    K "required", K_DIR, DR_EXTERN, 0, 0, 0, 0, 0, 0
    K "nop", K_INSN, H_FIXED, 1, 0x90, 0, 0, 0, 0
    K "hlt", K_INSN, H_FIXED, 1, 0xf4, 0, 0, 0, 0
    K "cli", K_INSN, H_FIXED, 1, 0xfa, 0, 0, 0, 0
    K "sti", K_INSN, H_FIXED, 1, 0xfb, 0, 0, 0, 0
    K "clc", K_INSN, H_FIXED, 1, 0xf8, 0, 0, 0, 0
    K "stc", K_INSN, H_FIXED, 1, 0xf9, 0, 0, 0, 0
    K "cmc", K_INSN, H_FIXED, 1, 0xf5, 0, 0, 0, 0
    K "cld", K_INSN, H_FIXED, 1, 0xfc, 0, 0, 0, 0
    K "std", K_INSN, H_FIXED, 1, 0xfd, 0, 0, 0, 0
    K "cbw", K_INSN, H_FIXED, 2, 0x66, 0x98, 0, 0, 0
    K "cwde", K_INSN, H_FIXED, 1, 0x98, 0, 0, 0, 0
    K "cdqe", K_INSN, H_FIXED, 2, 0x48, 0x98, 0, 0, 0
    K "cwd", K_INSN, H_FIXED, 2, 0x66, 0x99, 0, 0, 0
    K "cdq", K_INSN, H_FIXED, 1, 0x99, 0, 0, 0, 0
    K "cqo", K_INSN, H_FIXED, 2, 0x48, 0x99, 0, 0, 0
    K "pushf", K_INSN, H_FIXED, 1, 0x9c, 0, 0, 0, 0
    K "popf", K_INSN, H_FIXED, 1, 0x9d, 0, 0, 0, 0
    K "pushfq", K_INSN, H_FIXED, 1, 0x9c, 0, 0, 0, 0
    K "popfq", K_INSN, H_FIXED, 1, 0x9d, 0, 0, 0, 0
    K "pushfd", K_INSN, H_FIXED, 1, 0x9c, 0, 0, 0, 0
    K "popfd", K_INSN, H_FIXED, 1, 0x9d, 0, 0, 0, 0
    K "pushfw", K_INSN, H_FIXED, 2, 0x66, 0x9c, 0, 0, 0
    K "popfw", K_INSN, H_FIXED, 2, 0x66, 0x9d, 0, 0, 0
    K "lahf", K_INSN, H_FIXED, 1, 0x9f, 0, 0, 0, 0
    K "sahf", K_INSN, H_FIXED, 1, 0x9e, 0, 0, 0, 0
    K "leave", K_INSN, H_FIXED, 1, 0xc9, 0, 0, 0, 0
    K "int3", K_INSN, H_FIXED, 1, 0xcc, 0, 0, 0, 0
    K "int1", K_INSN, H_FIXED, 1, 0xf1, 0, 0, 0, 0
    K "icebp", K_INSN, H_FIXED, 1, 0xf1, 0, 0, 0, 0
    K "into", K_INSN, H_FIXED, 1, 0xce, 0, 0, 0, 0
    K "ud2", K_INSN, H_FIXED, 2, 0xf, 0xb, 0, 0, 0
    K "ud1", K_INSN, H_FIXED, 2, 0xf, 0xb9, 0, 0, 0
    K "syscall", K_INSN, H_FIXED, 2, 0xf, 0x5, 0, 0, 0
    K "sysret", K_INSN, H_FIXED, 2, 0xf, 0x7, 0, 0, 0
    K "sysenter", K_INSN, H_FIXED, 2, 0xf, 0x34, 0, 0, 0
    K "sysexit", K_INSN, H_FIXED, 2, 0xf, 0x35, 0, 0, 0
    K "iret", K_INSN, H_FIXED, 1, 0xcf, 0, 0, 0, 0
    K "iretd", K_INSN, H_FIXED, 1, 0xcf, 0, 0, 0, 0
    K "iretq", K_INSN, H_FIXED, 2, 0x48, 0xcf, 0, 0, 0
    K "iretw", K_INSN, H_FIXED, 2, 0x66, 0xcf, 0, 0, 0
    K "retfq", K_INSN, H_FIXED, 2, 0x48, 0xcb, 0, 0, 0
    K "cpuid", K_INSN, H_FIXED, 2, 0xf, 0xa2, 0, 0, 0
    K "rdtsc", K_INSN, H_FIXED, 2, 0xf, 0x31, 0, 0, 0
    K "rdtscp", K_INSN, H_FIXED, 3, 0xf, 0x1, 0xf9, 0, 0
    K "rdmsr", K_INSN, H_FIXED, 2, 0xf, 0x32, 0, 0, 0
    K "wrmsr", K_INSN, H_FIXED, 2, 0xf, 0x30, 0, 0, 0
    K "rdpmc", K_INSN, H_FIXED, 2, 0xf, 0x33, 0, 0, 0
    K "pause", K_INSN, H_FIXED, 2, 0xf3, 0x90, 0, 0, 0
    K "mfence", K_INSN, H_FIXED, 3, 0xf, 0xae, 0xf0, 0, 0
    K "lfence", K_INSN, H_FIXED, 3, 0xf, 0xae, 0xe8, 0, 0
    K "sfence", K_INSN, H_FIXED, 3, 0xf, 0xae, 0xf8, 0, 0
    K "stac", K_INSN, H_FIXED, 3, 0xf, 0x1, 0xcb, 0, 0
    K "clac", K_INSN, H_FIXED, 3, 0xf, 0x1, 0xca, 0, 0
    K "swapgs", K_INSN, H_FIXED, 3, 0xf, 0x1, 0xf8, 0, 0
    K "invd", K_INSN, H_FIXED, 2, 0xf, 0x8, 0, 0, 0
    K "wbinvd", K_INSN, H_FIXED, 2, 0xf, 0x9, 0, 0, 0
    K "clts", K_INSN, H_FIXED, 2, 0xf, 0x6, 0, 0, 0
    K "xlatb", K_INSN, H_FIXED, 1, 0xd7, 0, 0, 0, 0
    K "xlat", K_INSN, H_FIXED, 1, 0xd7, 0, 0, 0, 0
    K "wait", K_INSN, H_FIXED, 1, 0x9b, 0, 0, 0, 0
    K "fwait", K_INSN, H_FIXED, 1, 0x9b, 0, 0, 0, 0
    K "monitor", K_INSN, H_FIXED, 3, 0xf, 0x1, 0xc8, 0, 0
    K "mwait", K_INSN, H_FIXED, 3, 0xf, 0x1, 0xc9, 0, 0
    K "xgetbv", K_INSN, H_FIXED, 3, 0xf, 0x1, 0xd0, 0, 0
    K "xsetbv", K_INSN, H_FIXED, 3, 0xf, 0x1, 0xd1, 0, 0
    K "movsb", K_INSN, H_FIXED, 1, 0xa4, 0, 0, 0, 0
    K "movsw", K_INSN, H_FIXED, 2, 0x66, 0xa5, 0, 0, 0
    K "movsq", K_INSN, H_FIXED, 2, 0x48, 0xa5, 0, 0, 0
    K "cmpsb", K_INSN, H_FIXED, 1, 0xa6, 0, 0, 0, 0
    K "cmpsw", K_INSN, H_FIXED, 2, 0x66, 0xa7, 0, 0, 0
    K "cmpsq", K_INSN, H_FIXED, 2, 0x48, 0xa7, 0, 0, 0
    K "stosb", K_INSN, H_FIXED, 1, 0xaa, 0, 0, 0, 0
    K "stosw", K_INSN, H_FIXED, 2, 0x66, 0xab, 0, 0, 0
    K "stosd", K_INSN, H_FIXED, 1, 0xab, 0, 0, 0, 0
    K "stosq", K_INSN, H_FIXED, 2, 0x48, 0xab, 0, 0, 0
    K "lodsb", K_INSN, H_FIXED, 1, 0xac, 0, 0, 0, 0
    K "lodsw", K_INSN, H_FIXED, 2, 0x66, 0xad, 0, 0, 0
    K "lodsd", K_INSN, H_FIXED, 1, 0xad, 0, 0, 0, 0
    K "lodsq", K_INSN, H_FIXED, 2, 0x48, 0xad, 0, 0, 0
    K "scasb", K_INSN, H_FIXED, 1, 0xae, 0, 0, 0, 0
    K "scasw", K_INSN, H_FIXED, 2, 0x66, 0xaf, 0, 0, 0
    K "scasd", K_INSN, H_FIXED, 1, 0xaf, 0, 0, 0, 0
    K "scasq", K_INSN, H_FIXED, 2, 0x48, 0xaf, 0, 0, 0
    K "insb", K_INSN, H_FIXED, 1, 0x6c, 0, 0, 0, 0
    K "insw", K_INSN, H_FIXED, 2, 0x66, 0x6d, 0, 0, 0
    K "insd", K_INSN, H_FIXED, 1, 0x6d, 0, 0, 0, 0
    K "outsb", K_INSN, H_FIXED, 1, 0x6e, 0, 0, 0, 0
    K "outsw", K_INSN, H_FIXED, 2, 0x66, 0x6f, 0, 0, 0
    K "outsd", K_INSN, H_FIXED, 1, 0x6f, 0, 0, 0, 0
    K "emms", K_INSN, H_FIXED, 2, 0xf, 0x77, 0, 0, 0
    K "vzeroupper", K_INSN, H_FIXED, 3, 0xc5, 0xf8, 0x77, 0, 0
    K "fninit", K_INSN, H_FIXED, 2, 0xdb, 0xe3, 0, 0, 0
    K "finit", K_INSN, H_FIXED, 3, 0x9b, 0xdb, 0xe3, 0, 0
    K "fnclex", K_INSN, H_FIXED, 2, 0xdb, 0xe2, 0, 0, 0
    K "fclex", K_INSN, H_FIXED, 3, 0x9b, 0xdb, 0xe2, 0, 0
    K "fld1", K_INSN, H_FIXED, 2, 0xd9, 0xe8, 0, 0, 0
    K "fldl2t", K_INSN, H_FIXED, 2, 0xd9, 0xe9, 0, 0, 0
    K "fldl2e", K_INSN, H_FIXED, 2, 0xd9, 0xea, 0, 0, 0
    K "fldpi", K_INSN, H_FIXED, 2, 0xd9, 0xeb, 0, 0, 0
    K "fldlg2", K_INSN, H_FIXED, 2, 0xd9, 0xec, 0, 0, 0
    K "fldln2", K_INSN, H_FIXED, 2, 0xd9, 0xed, 0, 0, 0
    K "fldz", K_INSN, H_FIXED, 2, 0xd9, 0xee, 0, 0, 0
    K "f2xm1", K_INSN, H_FIXED, 2, 0xd9, 0xf0, 0, 0, 0
    K "fyl2x", K_INSN, H_FIXED, 2, 0xd9, 0xf1, 0, 0, 0
    K "fptan", K_INSN, H_FIXED, 2, 0xd9, 0xf2, 0, 0, 0
    K "fpatan", K_INSN, H_FIXED, 2, 0xd9, 0xf3, 0, 0, 0
    K "fxtract", K_INSN, H_FIXED, 2, 0xd9, 0xf4, 0, 0, 0
    K "fprem1", K_INSN, H_FIXED, 2, 0xd9, 0xf5, 0, 0, 0
    K "fdecstp", K_INSN, H_FIXED, 2, 0xd9, 0xf6, 0, 0, 0
    K "fincstp", K_INSN, H_FIXED, 2, 0xd9, 0xf7, 0, 0, 0
    K "fprem", K_INSN, H_FIXED, 2, 0xd9, 0xf8, 0, 0, 0
    K "fyl2xp1", K_INSN, H_FIXED, 2, 0xd9, 0xf9, 0, 0, 0
    K "fsqrt", K_INSN, H_FIXED, 2, 0xd9, 0xfa, 0, 0, 0
    K "fsincos", K_INSN, H_FIXED, 2, 0xd9, 0xfb, 0, 0, 0
    K "frndint", K_INSN, H_FIXED, 2, 0xd9, 0xfc, 0, 0, 0
    K "fscale", K_INSN, H_FIXED, 2, 0xd9, 0xfd, 0, 0, 0
    K "fsin", K_INSN, H_FIXED, 2, 0xd9, 0xfe, 0, 0, 0
    K "fcos", K_INSN, H_FIXED, 2, 0xd9, 0xff, 0, 0, 0
    K "fchs", K_INSN, H_FIXED, 2, 0xd9, 0xe0, 0, 0, 0
    K "fabs", K_INSN, H_FIXED, 2, 0xd9, 0xe1, 0, 0, 0
    K "ftst", K_INSN, H_FIXED, 2, 0xd9, 0xe4, 0, 0, 0
    K "fxam", K_INSN, H_FIXED, 2, 0xd9, 0xe5, 0, 0, 0
    K "fnop", K_INSN, H_FIXED, 2, 0xd9, 0xd0, 0, 0, 0
    K "fcompp", K_INSN, H_FIXED, 2, 0xde, 0xd9, 0, 0, 0
    K "fucompp", K_INSN, H_FIXED, 2, 0xda, 0xe9, 0, 0, 0
    K "add", K_INSN, H_ALU, 0, 0, 0, 0, 0, 0
    K "or", K_INSN, H_ALU, 1, 0, 0, 0, 0, 0
    K "adc", K_INSN, H_ALU, 2, 0, 0, 0, 0, 0
    K "sbb", K_INSN, H_ALU, 3, 0, 0, 0, 0, 0
    K "and", K_INSN, H_ALU, 4, 0, 0, 0, 0, 0
    K "sub", K_INSN, H_ALU, 5, 0, 0, 0, 0, 0
    K "xor", K_INSN, H_ALU, 6, 0, 0, 0, 0, 0
    K "cmp", K_INSN, H_ALU, 7, 0, 0, 0, 0, 0
    K "rol", K_INSN, H_SHIFT, 0, 0, 0, 0, 0, 0
    K "ror", K_INSN, H_SHIFT, 1, 0, 0, 0, 0, 0
    K "rcl", K_INSN, H_SHIFT, 2, 0, 0, 0, 0, 0
    K "rcr", K_INSN, H_SHIFT, 3, 0, 0, 0, 0, 0
    K "shl", K_INSN, H_SHIFT, 4, 0, 0, 0, 0, 0
    K "shr", K_INSN, H_SHIFT, 5, 0, 0, 0, 0, 0
    K "sal", K_INSN, H_SHIFT, 4, 0, 0, 0, 0, 0
    K "sar", K_INSN, H_SHIFT, 7, 0, 0, 0, 0, 0
    K "not", K_INSN, H_UNARY, 2, 0, 0, 0, 0, 0
    K "neg", K_INSN, H_UNARY, 3, 0, 0, 0, 0, 0
    K "mul", K_INSN, H_UNARY, 4, 0, 0, 0, 0, 0
    K "div", K_INSN, H_UNARY, 6, 0, 0, 0, 0, 0
    K "idiv", K_INSN, H_UNARY, 7, 0, 0, 0, 0, 0
    K "inc", K_INSN, H_INCDEC, 0, 0, 0, 0, 0, 0
    K "dec", K_INSN, H_INCDEC, 1, 0, 0, 0, 0, 0
    K "mov", K_INSN, H_MOV, 0, 0, 0, 0, 0, 0
    K "test", K_INSN, H_TEST, 0, 0, 0, 0, 0, 0
    K "xchg", K_INSN, H_XCHG, 0, 0, 0, 0, 0, 0
    K "lea", K_INSN, H_LEA, 0, 0, 0, 0, 0, 0
    K "movsxd", K_INSN, H_MOVSXD, 0, 0, 0, 0, 0, 0
    K "push", K_INSN, H_PUSH, 0, 0, 0, 0, 0, 0
    K "pop", K_INSN, H_POP, 0, 0, 0, 0, 0, 0
    K "jmp", K_INSN, H_JMP, 0, 0, 0, 0, 0, 0
    K "call", K_INSN, H_CALL, 0, 0, 0, 0, 0, 0
    K "imul", K_INSN, H_IMUL, 0, 0, 0, 0, 0, 0
    K "bswap", K_INSN, H_BSWAP, 0, 0, 0, 0, 0, 0
    K "in", K_INSN, H_IN, 0, 0, 0, 0, 0, 0
    K "out", K_INSN, H_OUT, 0, 0, 0, 0, 0, 0
    K "int", K_INSN, H_INT, 0, 0, 0, 0, 0, 0
    K "movzx", K_INSN, H_MOVX, 182, 0, 0, 0, 0, 0
    K "movsx", K_INSN, H_MOVX, 190, 0, 0, 0, 0, 0
    K "ret", K_INSN, H_RET, 195, 0, 0, 0, 0, 0
    K "retn", K_INSN, H_RET, 195, 0, 0, 0, 0, 0
    K "retf", K_INSN, H_RET, 203, 0, 0, 0, 0, 0
    K "loop", K_INSN, H_LOOP, 226, 0, 0, 0, 0, 0
    K "loope", K_INSN, H_LOOP, 225, 0, 0, 0, 0, 0
    K "loopz", K_INSN, H_LOOP, 225, 0, 0, 0, 0, 0
    K "loopne", K_INSN, H_LOOP, 224, 0, 0, 0, 0, 0
    K "loopnz", K_INSN, H_LOOP, 224, 0, 0, 0, 0, 0
    K "jrcxz", K_INSN, H_LOOP, 227, 8, 0, 0, 0, 0
    K "jecxz", K_INSN, H_LOOP, 227, 4, 0, 0, 0, 0
    K "jcxz", K_INSN, H_LOOP, 227, 2, 0, 0, 0, 0
    K "bt", K_INSN, H_BT, 4, 163, 0, 0, 0, 0
    K "bts", K_INSN, H_BT, 5, 171, 0, 0, 0, 0
    K "btr", K_INSN, H_BT, 6, 179, 0, 0, 0, 0
    K "btc", K_INSN, H_BT, 7, 187, 0, 0, 0, 0
    K "bsf", K_INSN, H_RRM0F, 188, 0, 0, 0, 0, 0
    K "bsr", K_INSN, H_RRM0F, 189, 0, 0, 0, 0, 0
    K "popcnt", K_INSN, H_RRM0F, 184, 243, 0, 0, 0, 0
    K "lzcnt", K_INSN, H_RRM0F, 189, 243, 0, 0, 0, 0
    K "tzcnt", K_INSN, H_RRM0F, 188, 243, 0, 0, 0, 0
    K "shld", K_INSN, H_SHXD, 164, 0, 0, 0, 0, 0
    K "shrd", K_INSN, H_SHXD, 172, 0, 0, 0, 0, 0
    K "xadd", K_INSN, H_XADD, 192, 0, 0, 0, 0, 0
    K "cmpxchg", K_INSN, H_XADD, 176, 0, 0, 0, 0, 0
    K "jo", K_INSN, H_JCC, 0, 0, 0, 0, 0, 0
    K "seto", K_INSN, H_SETCC, 0, 0, 0, 0, 0, 0
    K "cmovo", K_INSN, H_RRM0F, 64, 0, 0, 0, 0, 0
    K "jno", K_INSN, H_JCC, 1, 0, 0, 0, 0, 0
    K "setno", K_INSN, H_SETCC, 1, 0, 0, 0, 0, 0
    K "cmovno", K_INSN, H_RRM0F, 65, 0, 0, 0, 0, 0
    K "jb", K_INSN, H_JCC, 2, 0, 0, 0, 0, 0
    K "setb", K_INSN, H_SETCC, 2, 0, 0, 0, 0, 0
    K "cmovb", K_INSN, H_RRM0F, 66, 0, 0, 0, 0, 0
    K "jc", K_INSN, H_JCC, 2, 0, 0, 0, 0, 0
    K "setc", K_INSN, H_SETCC, 2, 0, 0, 0, 0, 0
    K "cmovc", K_INSN, H_RRM0F, 66, 0, 0, 0, 0, 0
    K "jnae", K_INSN, H_JCC, 2, 0, 0, 0, 0, 0
    K "setnae", K_INSN, H_SETCC, 2, 0, 0, 0, 0, 0
    K "cmovnae", K_INSN, H_RRM0F, 66, 0, 0, 0, 0, 0
    K "jae", K_INSN, H_JCC, 3, 0, 0, 0, 0, 0
    K "setae", K_INSN, H_SETCC, 3, 0, 0, 0, 0, 0
    K "cmovae", K_INSN, H_RRM0F, 67, 0, 0, 0, 0, 0
    K "jnb", K_INSN, H_JCC, 3, 0, 0, 0, 0, 0
    K "setnb", K_INSN, H_SETCC, 3, 0, 0, 0, 0, 0
    K "cmovnb", K_INSN, H_RRM0F, 67, 0, 0, 0, 0, 0
    K "jnc", K_INSN, H_JCC, 3, 0, 0, 0, 0, 0
    K "setnc", K_INSN, H_SETCC, 3, 0, 0, 0, 0, 0
    K "cmovnc", K_INSN, H_RRM0F, 67, 0, 0, 0, 0, 0
    K "je", K_INSN, H_JCC, 4, 0, 0, 0, 0, 0
    K "sete", K_INSN, H_SETCC, 4, 0, 0, 0, 0, 0
    K "cmove", K_INSN, H_RRM0F, 68, 0, 0, 0, 0, 0
    K "jz", K_INSN, H_JCC, 4, 0, 0, 0, 0, 0
    K "setz", K_INSN, H_SETCC, 4, 0, 0, 0, 0, 0
    K "cmovz", K_INSN, H_RRM0F, 68, 0, 0, 0, 0, 0
    K "jne", K_INSN, H_JCC, 5, 0, 0, 0, 0, 0
    K "setne", K_INSN, H_SETCC, 5, 0, 0, 0, 0, 0
    K "cmovne", K_INSN, H_RRM0F, 69, 0, 0, 0, 0, 0
    K "jnz", K_INSN, H_JCC, 5, 0, 0, 0, 0, 0
    K "setnz", K_INSN, H_SETCC, 5, 0, 0, 0, 0, 0
    K "cmovnz", K_INSN, H_RRM0F, 69, 0, 0, 0, 0, 0
    K "jbe", K_INSN, H_JCC, 6, 0, 0, 0, 0, 0
    K "setbe", K_INSN, H_SETCC, 6, 0, 0, 0, 0, 0
    K "cmovbe", K_INSN, H_RRM0F, 70, 0, 0, 0, 0, 0
    K "jna", K_INSN, H_JCC, 6, 0, 0, 0, 0, 0
    K "setna", K_INSN, H_SETCC, 6, 0, 0, 0, 0, 0
    K "cmovna", K_INSN, H_RRM0F, 70, 0, 0, 0, 0, 0
    K "ja", K_INSN, H_JCC, 7, 0, 0, 0, 0, 0
    K "seta", K_INSN, H_SETCC, 7, 0, 0, 0, 0, 0
    K "cmova", K_INSN, H_RRM0F, 71, 0, 0, 0, 0, 0
    K "jnbe", K_INSN, H_JCC, 7, 0, 0, 0, 0, 0
    K "setnbe", K_INSN, H_SETCC, 7, 0, 0, 0, 0, 0
    K "cmovnbe", K_INSN, H_RRM0F, 71, 0, 0, 0, 0, 0
    K "js", K_INSN, H_JCC, 8, 0, 0, 0, 0, 0
    K "sets", K_INSN, H_SETCC, 8, 0, 0, 0, 0, 0
    K "cmovs", K_INSN, H_RRM0F, 72, 0, 0, 0, 0, 0
    K "jns", K_INSN, H_JCC, 9, 0, 0, 0, 0, 0
    K "setns", K_INSN, H_SETCC, 9, 0, 0, 0, 0, 0
    K "cmovns", K_INSN, H_RRM0F, 73, 0, 0, 0, 0, 0
    K "jp", K_INSN, H_JCC, 10, 0, 0, 0, 0, 0
    K "setp", K_INSN, H_SETCC, 10, 0, 0, 0, 0, 0
    K "cmovp", K_INSN, H_RRM0F, 74, 0, 0, 0, 0, 0
    K "jpe", K_INSN, H_JCC, 10, 0, 0, 0, 0, 0
    K "setpe", K_INSN, H_SETCC, 10, 0, 0, 0, 0, 0
    K "cmovpe", K_INSN, H_RRM0F, 74, 0, 0, 0, 0, 0
    K "jnp", K_INSN, H_JCC, 11, 0, 0, 0, 0, 0
    K "setnp", K_INSN, H_SETCC, 11, 0, 0, 0, 0, 0
    K "cmovnp", K_INSN, H_RRM0F, 75, 0, 0, 0, 0, 0
    K "jpo", K_INSN, H_JCC, 11, 0, 0, 0, 0, 0
    K "setpo", K_INSN, H_SETCC, 11, 0, 0, 0, 0, 0
    K "cmovpo", K_INSN, H_RRM0F, 75, 0, 0, 0, 0, 0
    K "jl", K_INSN, H_JCC, 12, 0, 0, 0, 0, 0
    K "setl", K_INSN, H_SETCC, 12, 0, 0, 0, 0, 0
    K "cmovl", K_INSN, H_RRM0F, 76, 0, 0, 0, 0, 0
    K "jnge", K_INSN, H_JCC, 12, 0, 0, 0, 0, 0
    K "setnge", K_INSN, H_SETCC, 12, 0, 0, 0, 0, 0
    K "cmovnge", K_INSN, H_RRM0F, 76, 0, 0, 0, 0, 0
    K "jge", K_INSN, H_JCC, 13, 0, 0, 0, 0, 0
    K "setge", K_INSN, H_SETCC, 13, 0, 0, 0, 0, 0
    K "cmovge", K_INSN, H_RRM0F, 77, 0, 0, 0, 0, 0
    K "jnl", K_INSN, H_JCC, 13, 0, 0, 0, 0, 0
    K "setnl", K_INSN, H_SETCC, 13, 0, 0, 0, 0, 0
    K "cmovnl", K_INSN, H_RRM0F, 77, 0, 0, 0, 0, 0
    K "jle", K_INSN, H_JCC, 14, 0, 0, 0, 0, 0
    K "setle", K_INSN, H_SETCC, 14, 0, 0, 0, 0, 0
    K "cmovle", K_INSN, H_RRM0F, 78, 0, 0, 0, 0, 0
    K "jng", K_INSN, H_JCC, 14, 0, 0, 0, 0, 0
    K "setng", K_INSN, H_SETCC, 14, 0, 0, 0, 0, 0
    K "cmovng", K_INSN, H_RRM0F, 78, 0, 0, 0, 0, 0
    K "jg", K_INSN, H_JCC, 15, 0, 0, 0, 0, 0
    K "setg", K_INSN, H_SETCC, 15, 0, 0, 0, 0, 0
    K "cmovg", K_INSN, H_RRM0F, 79, 0, 0, 0, 0, 0
    K "jnle", K_INSN, H_JCC, 15, 0, 0, 0, 0, 0
    K "setnle", K_INSN, H_SETCC, 15, 0, 0, 0, 0, 0
    K "cmovnle", K_INSN, H_RRM0F, 79, 0, 0, 0, 0, 0
    K "sgdt", K_INSN, H_M0F, 2, 0xf, 0x1, 0x0, 0, 0
    K "sidt", K_INSN, H_M0F, 2, 0xf, 0x1, 0x0, 1, 0
    K "lgdt", K_INSN, H_M0F, 2, 0xf, 0x1, 0x0, 2, 0
    K "lidt", K_INSN, H_M0F, 2, 0xf, 0x1, 0x0, 3, 0
    K "smsw", K_INSN, H_M0F, 2, 0xf, 0x1, 0x0, 4, 1
    K "lmsw", K_INSN, H_M0F, 2, 0xf, 0x1, 0x0, 6, 1
    K "invlpg", K_INSN, H_M0F, 2, 0xf, 0x1, 0x0, 7, 0
    K "sldt", K_INSN, H_M0F, 2, 0xf, 0x0, 0x0, 0, 1
    K "str", K_INSN, H_M0F, 2, 0xf, 0x0, 0x0, 1, 1
    K "lldt", K_INSN, H_M0F, 2, 0xf, 0x0, 0x0, 2, 1
    K "ltr", K_INSN, H_M0F, 2, 0xf, 0x0, 0x0, 3, 1
    K "verr", K_INSN, H_M0F, 2, 0xf, 0x0, 0x0, 4, 1
    K "verw", K_INSN, H_M0F, 2, 0xf, 0x0, 0x0, 5, 1
    K "fxsave", K_INSN, H_M0F, 2, 0xf, 0xae, 0x0, 0, 0
    K "fxrstor", K_INSN, H_M0F, 2, 0xf, 0xae, 0x0, 1, 0
    K "ldmxcsr", K_INSN, H_M0F, 2, 0xf, 0xae, 0x0, 2, 0
    K "stmxcsr", K_INSN, H_M0F, 2, 0xf, 0xae, 0x0, 3, 0
    K "xsave", K_INSN, H_M0F, 2, 0xf, 0xae, 0x0, 4, 0
    K "xrstor", K_INSN, H_M0F, 2, 0xf, 0xae, 0x0, 5, 0
    K "clflush", K_INSN, H_M0F, 2, 0xf, 0xae, 0x0, 7, 0
    K "prefetchnta", K_INSN, H_M0F, 2, 0xf, 0x18, 0x0, 0, 0
    K "prefetcht0", K_INSN, H_M0F, 2, 0xf, 0x18, 0x0, 1, 0
    K "prefetcht1", K_INSN, H_M0F, 2, 0xf, 0x18, 0x0, 2, 0
    K "prefetcht2", K_INSN, H_M0F, 2, 0xf, 0x18, 0x0, 3, 0
    K "fxsave64", K_INSN, H_M0F, 2, 0xf, 0xae, 0x0, 0, 2
    K "fxrstor64", K_INSN, H_M0F, 2, 0xf, 0xae, 0x0, 1, 2
    K "rdrand", K_INSN, H_M0F, 2, 0xf, 0xc7, 0x0, 6, 4
    K "rdseed", K_INSN, H_M0F, 2, 0xf, 0xc7, 0x0, 7, 4
    K "addps", K_INSN, H_SSE, 0x0, 1, 0x58, 0, 0, 0
    K "addpd", K_INSN, H_SSE, 0x66, 1, 0x58, 0, 0, 0
    K "addss", K_INSN, H_SSE, 0xf3, 1, 0x58, 0, 0, 0
    K "addsd", K_INSN, H_SSE, 0xf2, 1, 0x58, 0, 0, 0
    K "subps", K_INSN, H_SSE, 0x0, 1, 0x5c, 0, 0, 0
    K "subpd", K_INSN, H_SSE, 0x66, 1, 0x5c, 0, 0, 0
    K "subss", K_INSN, H_SSE, 0xf3, 1, 0x5c, 0, 0, 0
    K "subsd", K_INSN, H_SSE, 0xf2, 1, 0x5c, 0, 0, 0
    K "mulps", K_INSN, H_SSE, 0x0, 1, 0x59, 0, 0, 0
    K "mulpd", K_INSN, H_SSE, 0x66, 1, 0x59, 0, 0, 0
    K "mulss", K_INSN, H_SSE, 0xf3, 1, 0x59, 0, 0, 0
    K "mulsd", K_INSN, H_SSE, 0xf2, 1, 0x59, 0, 0, 0
    K "divps", K_INSN, H_SSE, 0x0, 1, 0x5e, 0, 0, 0
    K "divpd", K_INSN, H_SSE, 0x66, 1, 0x5e, 0, 0, 0
    K "divss", K_INSN, H_SSE, 0xf3, 1, 0x5e, 0, 0, 0
    K "divsd", K_INSN, H_SSE, 0xf2, 1, 0x5e, 0, 0, 0
    K "minps", K_INSN, H_SSE, 0x0, 1, 0x5d, 0, 0, 0
    K "minpd", K_INSN, H_SSE, 0x66, 1, 0x5d, 0, 0, 0
    K "minss", K_INSN, H_SSE, 0xf3, 1, 0x5d, 0, 0, 0
    K "minsd", K_INSN, H_SSE, 0xf2, 1, 0x5d, 0, 0, 0
    K "maxps", K_INSN, H_SSE, 0x0, 1, 0x5f, 0, 0, 0
    K "maxpd", K_INSN, H_SSE, 0x66, 1, 0x5f, 0, 0, 0
    K "maxss", K_INSN, H_SSE, 0xf3, 1, 0x5f, 0, 0, 0
    K "maxsd", K_INSN, H_SSE, 0xf2, 1, 0x5f, 0, 0, 0
    K "sqrtps", K_INSN, H_SSE, 0x0, 1, 0x51, 0, 0, 0
    K "sqrtpd", K_INSN, H_SSE, 0x66, 1, 0x51, 0, 0, 0
    K "sqrtss", K_INSN, H_SSE, 0xf3, 1, 0x51, 0, 0, 0
    K "sqrtsd", K_INSN, H_SSE, 0xf2, 1, 0x51, 0, 0, 0
    K "rcpps", K_INSN, H_SSE, 0x0, 1, 0x53, 0, 0, 0
    K "rcpss", K_INSN, H_SSE, 0xf3, 1, 0x53, 0, 0, 0
    K "rsqrtps", K_INSN, H_SSE, 0x0, 1, 0x52, 0, 0, 0
    K "rsqrtss", K_INSN, H_SSE, 0xf3, 1, 0x52, 0, 0, 0
    K "andps", K_INSN, H_SSE, 0x0, 1, 0x54, 0, 0, 0
    K "andpd", K_INSN, H_SSE, 0x66, 1, 0x54, 0, 0, 0
    K "andnps", K_INSN, H_SSE, 0x0, 1, 0x55, 0, 0, 0
    K "andnpd", K_INSN, H_SSE, 0x66, 1, 0x55, 0, 0, 0
    K "orps", K_INSN, H_SSE, 0x0, 1, 0x56, 0, 0, 0
    K "orpd", K_INSN, H_SSE, 0x66, 1, 0x56, 0, 0, 0
    K "xorps", K_INSN, H_SSE, 0x0, 1, 0x57, 0, 0, 0
    K "xorpd", K_INSN, H_SSE, 0x66, 1, 0x57, 0, 0, 0
    K "unpcklps", K_INSN, H_SSE, 0x0, 1, 0x14, 0, 0, 0
    K "unpcklpd", K_INSN, H_SSE, 0x66, 1, 0x14, 0, 0, 0
    K "unpckhps", K_INSN, H_SSE, 0x0, 1, 0x15, 0, 0, 0
    K "unpckhpd", K_INSN, H_SSE, 0x66, 1, 0x15, 0, 0, 0
    K "comiss", K_INSN, H_SSE, 0x0, 1, 0x2f, 0, 0, 0
    K "comisd", K_INSN, H_SSE, 0x66, 1, 0x2f, 0, 0, 0
    K "ucomiss", K_INSN, H_SSE, 0x0, 1, 0x2e, 0, 0, 0
    K "ucomisd", K_INSN, H_SSE, 0x66, 1, 0x2e, 0, 0, 0
    K "cvtss2sd", K_INSN, H_SSE, 0xf3, 1, 0x5a, 0, 0, 0
    K "cvtsd2ss", K_INSN, H_SSE, 0xf2, 1, 0x5a, 0, 0, 0
    K "cvtps2pd", K_INSN, H_SSE, 0x0, 1, 0x5a, 0, 0, 0
    K "cvtpd2ps", K_INSN, H_SSE, 0x66, 1, 0x5a, 0, 0, 0
    K "cvtdq2ps", K_INSN, H_SSE, 0x0, 1, 0x5b, 0, 0, 0
    K "cvtps2dq", K_INSN, H_SSE, 0x66, 1, 0x5b, 0, 0, 0
    K "cvttps2dq", K_INSN, H_SSE, 0xf3, 1, 0x5b, 0, 0, 0
    K "cvtdq2pd", K_INSN, H_SSE, 0xf3, 1, 0xe6, 0, 0, 0
    K "cvtpd2dq", K_INSN, H_SSE, 0xf2, 1, 0xe6, 0, 0, 0
    K "cvttpd2dq", K_INSN, H_SSE, 0x66, 1, 0xe6, 0, 0, 0
    K "punpcklbw", K_INSN, H_SSE, 0x66, 1, 0x60, 0, 0, 0
    K "punpcklwd", K_INSN, H_SSE, 0x66, 1, 0x61, 0, 0, 0
    K "punpckldq", K_INSN, H_SSE, 0x66, 1, 0x62, 0, 0, 0
    K "packsswb", K_INSN, H_SSE, 0x66, 1, 0x63, 0, 0, 0
    K "pcmpgtb", K_INSN, H_SSE, 0x66, 1, 0x64, 0, 0, 0
    K "pcmpgtw", K_INSN, H_SSE, 0x66, 1, 0x65, 0, 0, 0
    K "pcmpgtd", K_INSN, H_SSE, 0x66, 1, 0x66, 0, 0, 0
    K "packuswb", K_INSN, H_SSE, 0x66, 1, 0x67, 0, 0, 0
    K "punpckhbw", K_INSN, H_SSE, 0x66, 1, 0x68, 0, 0, 0
    K "punpckhwd", K_INSN, H_SSE, 0x66, 1, 0x69, 0, 0, 0
    K "punpckhdq", K_INSN, H_SSE, 0x66, 1, 0x6a, 0, 0, 0
    K "packssdw", K_INSN, H_SSE, 0x66, 1, 0x6b, 0, 0, 0
    K "punpcklqdq", K_INSN, H_SSE, 0x66, 1, 0x6c, 0, 0, 0
    K "punpckhqdq", K_INSN, H_SSE, 0x66, 1, 0x6d, 0, 0, 0
    K "pcmpeqb", K_INSN, H_SSE, 0x66, 1, 0x74, 0, 0, 0
    K "pcmpeqw", K_INSN, H_SSE, 0x66, 1, 0x75, 0, 0, 0
    K "pcmpeqd", K_INSN, H_SSE, 0x66, 1, 0x76, 0, 0, 0
    K "paddq", K_INSN, H_SSE, 0x66, 1, 0xd4, 0, 0, 0
    K "pmullw", K_INSN, H_SSE, 0x66, 1, 0xd5, 0, 0, 0
    K "psubusb", K_INSN, H_SSE, 0x66, 1, 0xd8, 0, 0, 0
    K "psubusw", K_INSN, H_SSE, 0x66, 1, 0xd9, 0, 0, 0
    K "pminub", K_INSN, H_SSE, 0x66, 1, 0xda, 0, 0, 0
    K "pand", K_INSN, H_SSE, 0x66, 1, 0xdb, 0, 0, 0
    K "paddusb", K_INSN, H_SSE, 0x66, 1, 0xdc, 0, 0, 0
    K "paddusw", K_INSN, H_SSE, 0x66, 1, 0xdd, 0, 0, 0
    K "pmaxub", K_INSN, H_SSE, 0x66, 1, 0xde, 0, 0, 0
    K "pandn", K_INSN, H_SSE, 0x66, 1, 0xdf, 0, 0, 0
    K "pavgb", K_INSN, H_SSE, 0x66, 1, 0xe0, 0, 0, 0
    K "pavgw", K_INSN, H_SSE, 0x66, 1, 0xe3, 0, 0, 0
    K "pmulhuw", K_INSN, H_SSE, 0x66, 1, 0xe4, 0, 0, 0
    K "pmulhw", K_INSN, H_SSE, 0x66, 1, 0xe5, 0, 0, 0
    K "psubsb", K_INSN, H_SSE, 0x66, 1, 0xe8, 0, 0, 0
    K "psubsw", K_INSN, H_SSE, 0x66, 1, 0xe9, 0, 0, 0
    K "pminsw", K_INSN, H_SSE, 0x66, 1, 0xea, 0, 0, 0
    K "por", K_INSN, H_SSE, 0x66, 1, 0xeb, 0, 0, 0
    K "paddsb", K_INSN, H_SSE, 0x66, 1, 0xec, 0, 0, 0
    K "paddsw", K_INSN, H_SSE, 0x66, 1, 0xed, 0, 0, 0
    K "pmaxsw", K_INSN, H_SSE, 0x66, 1, 0xee, 0, 0, 0
    K "pxor", K_INSN, H_SSE, 0x66, 1, 0xef, 0, 0, 0
    K "pmuludq", K_INSN, H_SSE, 0x66, 1, 0xf4, 0, 0, 0
    K "pmaddwd", K_INSN, H_SSE, 0x66, 1, 0xf5, 0, 0, 0
    K "psadbw", K_INSN, H_SSE, 0x66, 1, 0xf6, 0, 0, 0
    K "psubb", K_INSN, H_SSE, 0x66, 1, 0xf8, 0, 0, 0
    K "psubw", K_INSN, H_SSE, 0x66, 1, 0xf9, 0, 0, 0
    K "psubd", K_INSN, H_SSE, 0x66, 1, 0xfa, 0, 0, 0
    K "psubq", K_INSN, H_SSE, 0x66, 1, 0xfb, 0, 0, 0
    K "paddb", K_INSN, H_SSE, 0x66, 1, 0xfc, 0, 0, 0
    K "paddw", K_INSN, H_SSE, 0x66, 1, 0xfd, 0, 0, 0
    K "paddd", K_INSN, H_SSE, 0x66, 1, 0xfe, 0, 0, 0
    K "pshufd", K_INSN, H_SSE, 0x66, 1, 0x70, 1, 0, 0
    K "pshufhw", K_INSN, H_SSE, 0xf3, 1, 0x70, 1, 0, 0
    K "pshuflw", K_INSN, H_SSE, 0xf2, 1, 0x70, 1, 0, 0
    K "shufps", K_INSN, H_SSE, 0x0, 1, 0xc6, 1, 0, 0
    K "shufpd", K_INSN, H_SSE, 0x66, 1, 0xc6, 1, 0, 0
    K "cmpps", K_INSN, H_SSE, 0x0, 1, 0xc2, 1, 0, 0
    K "cmppd", K_INSN, H_SSE, 0x66, 1, 0xc2, 1, 0, 0
    K "cmpss", K_INSN, H_SSE, 0xf3, 1, 0xc2, 1, 0, 0
    K "pshufb", K_INSN, H_SSE, 0x66, 2, 0x0, 0, 0, 0
    K "phaddw", K_INSN, H_SSE, 0x66, 2, 0x1, 0, 0, 0
    K "phaddd", K_INSN, H_SSE, 0x66, 2, 0x2, 0, 0, 0
    K "pmaddubsw", K_INSN, H_SSE, 0x66, 2, 0x4, 0, 0, 0
    K "pmulhrsw", K_INSN, H_SSE, 0x66, 2, 0xb, 0, 0, 0
    K "pabsb", K_INSN, H_SSE, 0x66, 2, 0x1c, 0, 0, 0
    K "pabsw", K_INSN, H_SSE, 0x66, 2, 0x1d, 0, 0, 0
    K "pabsd", K_INSN, H_SSE, 0x66, 2, 0x1e, 0, 0, 0
    K "pmulld", K_INSN, H_SSE, 0x66, 2, 0x40, 0, 0, 0
    K "pminsb", K_INSN, H_SSE, 0x66, 2, 0x38, 0, 0, 0
    K "pminsd", K_INSN, H_SSE, 0x66, 2, 0x39, 0, 0, 0
    K "pminuw", K_INSN, H_SSE, 0x66, 2, 0x3a, 0, 0, 0
    K "pminud", K_INSN, H_SSE, 0x66, 2, 0x3b, 0, 0, 0
    K "pmaxsb", K_INSN, H_SSE, 0x66, 2, 0x3c, 0, 0, 0
    K "pmaxsd", K_INSN, H_SSE, 0x66, 2, 0x3d, 0, 0, 0
    K "pmaxuw", K_INSN, H_SSE, 0x66, 2, 0x3e, 0, 0, 0
    K "pmaxud", K_INSN, H_SSE, 0x66, 2, 0x3f, 0, 0, 0
    K "pcmpeqq", K_INSN, H_SSE, 0x66, 2, 0x29, 0, 0, 0
    K "packusdw", K_INSN, H_SSE, 0x66, 2, 0x2b, 0, 0, 0
    K "pcmpgtq", K_INSN, H_SSE, 0x66, 2, 0x37, 0, 0, 0
    K "pmuldq", K_INSN, H_SSE, 0x66, 2, 0x28, 0, 0, 0
    K "ptest", K_INSN, H_SSE, 0x66, 2, 0x17, 0, 0, 0
    K "pmovsxbw", K_INSN, H_SSE, 0x66, 2, 0x20, 0, 0, 0
    K "pmovsxbd", K_INSN, H_SSE, 0x66, 2, 0x21, 0, 0, 0
    K "pmovsxbq", K_INSN, H_SSE, 0x66, 2, 0x22, 0, 0, 0
    K "pmovsxwd", K_INSN, H_SSE, 0x66, 2, 0x23, 0, 0, 0
    K "pmovsxwq", K_INSN, H_SSE, 0x66, 2, 0x24, 0, 0, 0
    K "pmovsxdq", K_INSN, H_SSE, 0x66, 2, 0x25, 0, 0, 0
    K "pmovzxbw", K_INSN, H_SSE, 0x66, 2, 0x30, 0, 0, 0
    K "pmovzxbd", K_INSN, H_SSE, 0x66, 2, 0x31, 0, 0, 0
    K "pmovzxbq", K_INSN, H_SSE, 0x66, 2, 0x32, 0, 0, 0
    K "pmovzxwd", K_INSN, H_SSE, 0x66, 2, 0x33, 0, 0, 0
    K "pmovzxwq", K_INSN, H_SSE, 0x66, 2, 0x34, 0, 0, 0
    K "pmovzxdq", K_INSN, H_SSE, 0x66, 2, 0x35, 0, 0, 0
    K "aesenc", K_INSN, H_SSE, 0x66, 2, 0xdc, 0, 0, 0
    K "aesenclast", K_INSN, H_SSE, 0x66, 2, 0xdd, 0, 0, 0
    K "aesdec", K_INSN, H_SSE, 0x66, 2, 0xde, 0, 0, 0
    K "aesdeclast", K_INSN, H_SSE, 0x66, 2, 0xdf, 0, 0, 0
    K "aesimc", K_INSN, H_SSE, 0x66, 2, 0xdb, 0, 0, 0
    K "roundps", K_INSN, H_SSE, 0x66, 3, 0x8, 1, 0, 0
    K "roundpd", K_INSN, H_SSE, 0x66, 3, 0x9, 1, 0, 0
    K "roundss", K_INSN, H_SSE, 0x66, 3, 0xa, 1, 0, 0
    K "roundsd", K_INSN, H_SSE, 0x66, 3, 0xb, 1, 0, 0
    K "blendps", K_INSN, H_SSE, 0x66, 3, 0xc, 1, 0, 0
    K "blendpd", K_INSN, H_SSE, 0x66, 3, 0xd, 1, 0, 0
    K "pblendw", K_INSN, H_SSE, 0x66, 3, 0xe, 1, 0, 0
    K "palignr", K_INSN, H_SSE, 0x66, 3, 0xf, 1, 0, 0
    K "pclmulqdq", K_INSN, H_SSE, 0x66, 3, 0x44, 1, 0, 0
    K "aeskeygenassist", K_INSN, H_SSE, 0x66, 3, 0xdf, 1, 0, 0
    K "dpps", K_INSN, H_SSE, 0x66, 3, 0x40, 1, 0, 0
    K "dppd", K_INSN, H_SSE, 0x66, 3, 0x41, 1, 0, 0
    K "mpsadbw", K_INSN, H_SSE, 0x66, 3, 0x42, 1, 0, 0
    K "pclmullqlqdq", K_INSN, H_SSE, 0x66, 3, 0x44, 2, 0x0, 0
    K "pclmulhqlqdq", K_INSN, H_SSE, 0x66, 3, 0x44, 2, 0x1, 0
    K "pclmullqhqdq", K_INSN, H_SSE, 0x66, 3, 0x44, 2, 0x10, 0
    K "pclmulhqhqdq", K_INSN, H_SSE, 0x66, 3, 0x44, 2, 0x11, 0
    K "movss", K_INSN, H_SSEMOV, 0xf3, 0x10, 0x11, 0, 0, 0
    K "movsd", K_INSN, H_SSEMOV, 0xf2, 0x10, 0x11, 0xa5, 0, 0
    K "movups", K_INSN, H_SSEMOV, 0x0, 0x10, 0x11, 0, 0, 0
    K "movupd", K_INSN, H_SSEMOV, 0x66, 0x10, 0x11, 0, 0, 0
    K "movaps", K_INSN, H_SSEMOV, 0x0, 0x28, 0x29, 0, 0, 0
    K "movapd", K_INSN, H_SSEMOV, 0x66, 0x28, 0x29, 0, 0, 0
    K "movdqa", K_INSN, H_SSEMOV, 0x66, 0x6f, 0x7f, 0, 0, 0
    K "movdqu", K_INSN, H_SSEMOV, 0xf3, 0x6f, 0x7f, 0, 0, 0
    K "movlps", K_INSN, H_SSEMOV, 0x0, 0x12, 0x13, 0, 0, 0
    K "movlpd", K_INSN, H_SSEMOV, 0x66, 0x12, 0x13, 0, 0, 0
    K "movhps", K_INSN, H_SSEMOV, 0x0, 0x16, 0x17, 0, 0, 0
    K "movhpd", K_INSN, H_SSEMOV, 0x66, 0x16, 0x17, 0, 0, 0
    K "lddqu", K_INSN, H_SSEMOV, 0xf2, 0xf0, 0x0, 0, 0, 0
    K "movntdq", K_INSN, H_SSEMOV, 102, 0, 231, 0, 0, 0
    K "movntps", K_INSN, H_SSEMOV, 0, 0, 43, 0, 0, 0
    K "movntpd", K_INSN, H_SSEMOV, 102, 0, 43, 0, 0, 0
    K "psrlw", K_INSN, H_SSESHIFT, 0xd1, 0x71, 2, 0, 0, 0
    K "psrld", K_INSN, H_SSESHIFT, 0xd2, 0x72, 2, 0, 0, 0
    K "psrlq", K_INSN, H_SSESHIFT, 0xd3, 0x73, 2, 0, 0, 0
    K "psraw", K_INSN, H_SSESHIFT, 0xe1, 0x71, 4, 0, 0, 0
    K "psrad", K_INSN, H_SSESHIFT, 0xe2, 0x72, 4, 0, 0, 0
    K "psllw", K_INSN, H_SSESHIFT, 0xf1, 0x71, 6, 0, 0, 0
    K "pslld", K_INSN, H_SSESHIFT, 0xf2, 0x72, 6, 0, 0, 0
    K "psllq", K_INSN, H_SSESHIFT, 0xf3, 0x73, 6, 0, 0, 0
    K "psrldq", K_INSN, H_SSESHIFT, 0x0, 0x73, 3, 0, 0, 0
    K "pslldq", K_INSN, H_SSESHIFT, 0x0, 0x73, 7, 0, 0, 0
    K "cvtsi2sd", K_INSN, H_CVTI2F, 242, 0, 0, 0, 0, 0
    K "cvtsi2ss", K_INSN, H_CVTI2F, 243, 0, 0, 0, 0, 0
    K "cvttsd2si", K_INSN, H_CVTF2I, 242, 44, 0, 0, 0, 0
    K "cvtsd2si", K_INSN, H_CVTF2I, 242, 45, 0, 0, 0, 0
    K "cvttss2si", K_INSN, H_CVTF2I, 243, 44, 0, 0, 0, 0
    K "cvtss2si", K_INSN, H_CVTF2I, 243, 45, 0, 0, 0, 0
    K "movq", K_INSN, H_MOVQ, 0, 0, 0, 0, 0, 0
    K "movd", K_INSN, H_MOVD, 0, 0, 0, 0, 0, 0
    K "pmovmskb", K_INSN, H_GPRXMM, 102, 215, 0, 0, 0, 0
    K "movmskps", K_INSN, H_GPRXMM, 0, 80, 0, 0, 0, 0
    K "movmskpd", K_INSN, H_GPRXMM, 102, 80, 0, 0, 0, 0
    K "pextrw", K_INSN, H_GPRXMM, 102, 197, 1, 0, 0, 0
    K "pinsrw", K_INSN, H_PINSRW, 102, 196, 0, 0, 0, 0
    K "fld", K_INSN, H_FPU, 0, 0, 0, 0, 0, 0
    K "fst", K_INSN, H_FPU, 1, 0, 0, 0, 0, 0
    K "fstp", K_INSN, H_FPU, 2, 0, 0, 0, 0, 0
    K "fild", K_INSN, H_FPU, 3, 0, 0, 0, 0, 0
    K "fist", K_INSN, H_FPU, 4, 0, 0, 0, 0, 0
    K "fistp", K_INSN, H_FPU, 5, 0, 0, 0, 0, 0
    K "fisttp", K_INSN, H_FPU, 13, 0, 0, 0, 0, 0
    K "fadd", K_INSN, H_FPU, 6, 0, 0, 0, 0, 0
    K "fmul", K_INSN, H_FPU, 6, 1, 0, 0, 0, 0
    K "fcom", K_INSN, H_FPU, 6, 2, 0, 0, 0, 0
    K "fcomp", K_INSN, H_FPU, 6, 3, 0, 0, 0, 0
    K "fsub", K_INSN, H_FPU, 6, 4, 0, 0, 0, 0
    K "fsubr", K_INSN, H_FPU, 6, 5, 0, 0, 0, 0
    K "fdiv", K_INSN, H_FPU, 6, 6, 0, 0, 0, 0
    K "fdivr", K_INSN, H_FPU, 6, 7, 0, 0, 0, 0
    K "faddp", K_INSN, H_FPU, 7, 0, 0, 0, 0, 0
    K "fmulp", K_INSN, H_FPU, 7, 1, 0, 0, 0, 0
    K "fsubp", K_INSN, H_FPU, 7, 5, 0, 0, 0, 0
    K "fsubrp", K_INSN, H_FPU, 7, 4, 0, 0, 0, 0
    K "fdivp", K_INSN, H_FPU, 7, 7, 0, 0, 0, 0
    K "fdivrp", K_INSN, H_FPU, 7, 6, 0, 0, 0, 0
    K "fxch", K_INSN, H_FPU, 8, 0, 0, 0, 0, 0
    K "fnstsw", K_INSN, H_FPU, 10, 0, 0, 0, 0, 0
    K "fstsw", K_INSN, H_FPU, 10, 1, 0, 0, 0, 0
    K "fcomi", K_INSN, H_FPU, 11, 0xdb, 0xf0, 0, 0, 0
    K "fucomi", K_INSN, H_FPU, 11, 0xdb, 0xe8, 0, 0, 0
    K "fcomip", K_INSN, H_FPU, 11, 0xdf, 0xf0, 0, 0, 0
    K "fucomip", K_INSN, H_FPU, 11, 0xdf, 0xe8, 0, 0, 0
    K "fucom", K_INSN, H_FPU, 11, 0xdd, 0xe0, 0, 0, 0
    K "fucomp", K_INSN, H_FPU, 11, 0xdd, 0xe8, 0, 0, 0
    K "ffree", K_INSN, H_FPU, 11, 0xdd, 0xc0, 0, 0, 0
    K "fcmovb", K_INSN, H_FPU, 11, 0xda, 0xc0, 0, 0, 0
    K "fcmove", K_INSN, H_FPU, 11, 0xda, 0xc8, 0, 0, 0
    K "fcmovbe", K_INSN, H_FPU, 11, 0xda, 0xd0, 0, 0, 0
    K "fcmovu", K_INSN, H_FPU, 11, 0xda, 0xd8, 0, 0, 0
    K "fcmovnb", K_INSN, H_FPU, 11, 0xdb, 0xc0, 0, 0, 0
    K "fcmovne", K_INSN, H_FPU, 11, 0xdb, 0xc8, 0, 0, 0
    K "fcmovnbe", K_INSN, H_FPU, 11, 0xdb, 0xd0, 0, 0, 0
    K "fcmovnu", K_INSN, H_FPU, 11, 0xdb, 0xd8, 0, 0, 0
    K "fldcw", K_INSN, H_FPU, 9, 0xd9, 5, 0x0, 0, 0
    K "fnstcw", K_INSN, H_FPU, 9, 0xd9, 7, 0x0, 0, 0
    K "fstcw", K_INSN, H_FPU, 9, 0xd9, 7, 0x9b, 0, 0
    K "fldenv", K_INSN, H_FPU, 9, 0xd9, 4, 0x0, 0, 0
    K "fnstenv", K_INSN, H_FPU, 9, 0xd9, 6, 0x0, 0, 0
    K "fstenv", K_INSN, H_FPU, 9, 0xd9, 6, 0x9b, 0, 0
    K "frstor", K_INSN, H_FPU, 9, 0xdd, 4, 0x0, 0, 0
    K "fnsave", K_INSN, H_FPU, 9, 0xdd, 6, 0x0, 0, 0
    K "fsave", K_INSN, H_FPU, 9, 0xdd, 6, 0x9b, 0, 0
    K "fbld", K_INSN, H_FPU, 9, 0xdf, 4, 0x0, 0, 0
    K "fbstp", K_INSN, H_FPU, 9, 0xdf, 6, 0x0, 0, 0
    K "enter", K_INSN, H_ENTER, 0, 0, 0, 0, 0, 0
    K "cmpxchg8b", K_INSN, H_M0F, 2, 15, 199, 0, 1, 0
    K "cmpxchg16b", K_INSN, H_M0F, 2, 15, 199, 0, 1, 8
    K "movbe", K_INSN, H_MOVBE, 0, 0, 0, 0, 0, 0
    K "crc32", K_INSN, H_CRC32, 0, 0, 0, 0, 0, 0
    K "movnti", K_INSN, H_MOVNTI, 0, 0, 0, 0, 0, 0
    K "cmpsd", K_INSN, H_STRSSE, 167, 242, 194, 0, 0, 0
    db 0
