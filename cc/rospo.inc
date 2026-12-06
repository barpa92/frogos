; =============================================================================
;  Rospo - rospo.inc: macro e strutture comuni del compilatore C.
;  Tutti i campi delle strutture sono di 8 byte (meno errori in assembly).
; =============================================================================
default rel

; --- chiamate di sistema -----------------------------------------------------
%macro SYS 1
    mov eax, %1
    syscall
%endmacro

; --- funzioni: prologo ed epilogo con tutti i registri da salvare ----------
; FN nome, nloc : nloc variabili locali da 8 byte, LV(1)..LV(nloc)
%macro FN 1-2 0
global %1
%1:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
%if (%2) > 0
    sub rsp, (((%2) | 1) * 8)
%else
    sub rsp, 8
%endif
%endmacro

%macro RET_ 0
    lea rsp, [rbp-40]
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
%endmacro

%define LV(n) qword [rbp-40-8*(n)]
%define LA(n) [rbp-40-8*(n)]

; stringa costante: LSTR reg, "testo"
%macro LSTR 2
[section .rodata]
%%s: db %2, 0
__SECT__
    lea %1, [rel %%s]
%endmacro

; EQ reg, "op": eax = 1 se il token e' "op"
%macro EQ 2
    mov rdi, %1
    LSTR rsi, %2
    call equal
%endmacro
; JEQ reg, "op", etichetta
%macro JEQ 3
    EQ %1, %2
    test eax, eax
    jnz %3
%endmacro
%macro JNE_ 3
    EQ %1, %2
    test eax, eax
    jz %3
%endmacro
; SKIPT reg, "op": rax = reg->next, errore se non e' "op"
%macro SKIPT 2
    mov rdi, %1
    LSTR rsi, %2
    call skip
%endmacro
; ERRT tok, "messaggio"
%macro ERRT 2
    mov rdi, %1
    LSTR rsi, %2
    call error_tok
%endmacro

; --- File --------------------------------------------------------------------
FL_NAME     equ 0
FL_NO       equ 8
FL_TEXT     equ 16
FL_DISP     equ 24
FL_LDELTA   equ 32
FL_INCIDX   equ 40     ; cartella degli include dove e' stato trovato (-1)
FL_SIZE     equ 48

; --- Token -------------------------------------------------------------------
TK_IDENT    equ 0
TK_PUNCT    equ 1
TK_KEYWORD  equ 2
TK_STR      equ 3
TK_NUM      equ 4
TK_PP_NUM   equ 5
TK_EOF      equ 6

T_KIND      equ 0
T_NEXT      equ 8
T_VAL       equ 16
T_FVAL      equ 24      ; long double (10 byte, 16 riservati)
T_LOC       equ 40
T_LEN       equ 48
T_TY        equ 56
T_STR       equ 64
T_FILE      equ 72
T_FNAME     equ 80
T_LINE      equ 88
T_LDELTA    equ 96
T_BOL       equ 104     ; byte
T_SPACE     equ 105     ; byte
T_HIDESET   equ 112
T_ORIGIN    equ 120
T_SIZE      equ 128

; --- Type --------------------------------------------------------------------
TY_VOID     equ 0
TY_BOOL     equ 1
TY_CHAR     equ 2
TY_SHORT    equ 3
TY_INT      equ 4
TY_LONG     equ 5
TY_FLOAT    equ 6
TY_DOUBLE   equ 7
TY_LDOUBLE  equ 8
TY_ENUM     equ 9
TY_PTR      equ 10
TY_FUNC     equ 11
TY_ARRAY    equ 12
TY_VLA      equ 13
TY_STRUCT   equ 14
TY_UNION    equ 15

Y_KIND      equ 0
Y_SIZE      equ 8
Y_ALIGN     equ 16
Y_UNS       equ 24
Y_ATOMIC    equ 32
Y_ORIGIN    equ 40
Y_BASE      equ 48
Y_NAME      equ 56
Y_NAMEPOS   equ 64
Y_ALEN      equ 72
Y_VLALEN    equ 80
Y_VLASIZE   equ 88
Y_MEMBERS   equ 96
Y_FLEX      equ 104
Y_PACKED    equ 112
Y_RET       equ 120
Y_PARAMS    equ 128
Y_VARIADIC  equ 136
Y_NEXT      equ 144
Y_CONST     equ 152
Y_SIZE_     equ 160

; --- Member ------------------------------------------------------------------
M_NEXT      equ 0
M_TY        equ 8
M_TOK       equ 16
M_NAME      equ 24
M_IDX       equ 32
M_ALIGN     equ 40
M_OFFSET    equ 48
M_ISBF      equ 56
M_BITOFF    equ 64
M_BITW      equ 72
M_SIZE      equ 80

; --- Obj (variabile o funzione) ---------------------------------------------
O_NEXT      equ 0
O_NAME      equ 8
O_TY        equ 16
O_TOK       equ 24
O_LOCAL     equ 32
O_ALIGN     equ 40
O_OFFSET    equ 48
O_ISFUNC    equ 56
O_ISDEF     equ 64
O_STATIC    equ 72
O_TENT      equ 80
O_TLS       equ 88
O_INIT      equ 96
O_REL       equ 104
O_INLINE    equ 112
O_PARAMS    equ 120
O_BODY      equ 128
O_LOCALS    equ 136
O_VAAREA    equ 144
O_ALLOCA    equ 152
O_STACK     equ 160
O_LIVE      equ 168
O_ROOT      equ 176
O_REFS      equ 184     ; StrArr: dati, capacita', lunghezza (24 byte)
O_REG       equ 208     ; registro assegnato (-O1), 0 = in memoria
O_ADDRT     equ 216     ; indirizzo preso
O_WEAK      equ 224
O_USES      equ 232     ; usi (per scegliere chi va nei registri)
O_ALIAS     equ 240     ; alias="nome" / asm("nome")
O_SECTION   equ 248
O_ASMNAME   equ 256     ; asm("nome") dopo il dichiaratore
O_CTOR      equ 264     ; 1 costruttore, 2 distruttore
O_SIZE      equ 272

; --- Relocation --------------------------------------------------------------
R_NEXT      equ 0
R_OFFSET    equ 8
R_LABEL     equ 16      ; char **
R_ADDEND    equ 24
R_SIZE      equ 32

; --- Node --------------------------------------------------------------------
ND_NULL_EXPR equ 0
ND_ADD      equ 1
ND_SUB      equ 2
ND_MUL      equ 3
ND_DIV      equ 4
ND_NEG      equ 5
ND_MOD      equ 6
ND_BITAND   equ 7
ND_BITOR    equ 8
ND_BITXOR   equ 9
ND_SHL      equ 10
ND_SHR      equ 11
ND_EQ       equ 12
ND_NE       equ 13
ND_LT       equ 14
ND_LE       equ 15
ND_ASSIGN   equ 16
ND_COND     equ 17
ND_COMMA    equ 18
ND_MEMBER   equ 19
ND_ADDR     equ 20
ND_DEREF    equ 21
ND_NOT      equ 22
ND_BITNOT   equ 23
ND_LOGAND   equ 24
ND_LOGOR    equ 25
ND_RETURN   equ 26
ND_IF       equ 27
ND_FOR      equ 28
ND_DO       equ 29
ND_SWITCH   equ 30
ND_CASE     equ 31
ND_BLOCK    equ 32
ND_GOTO     equ 33
ND_GOTO_EXPR equ 34
ND_LABEL    equ 35
ND_LABEL_VAL equ 36
ND_FUNCALL  equ 37
ND_EXPR_STMT equ 38
ND_STMT_EXPR equ 39
ND_VAR      equ 40
ND_VLA_PTR  equ 41
ND_NUM      equ 42
ND_CAST     equ 43
ND_MEMZERO  equ 44
ND_ASM      equ 45
ND_CAS      equ 46
ND_EXCH     equ 47
ND_VA_START equ 48
ND_VA_ARG   equ 49
ND_VA_COPY  equ 50
ND_ALLOCA   equ 51
ND_FETCHOP  equ 52      ; __atomic_fetch_* / __sync_*: val = operazione
ND_BUILTIN  equ 53      ; altri builtin: val = quale

N_KIND      equ 0
N_NEXT      equ 8
N_TY        equ 16
N_TOK       equ 24
N_LHS       equ 32
N_RHS       equ 40
N_COND      equ 48      ; anche cas_addr / atomic_addr
N_THEN      equ 56      ; anche cas_old / atomic_expr
N_ELS       equ 64      ; anche cas_new
N_INIT      equ 72
N_INC       equ 80
N_BRK       equ 88
N_CONT      equ 96
N_BODY      equ 104
N_MEMBER    equ 112
N_FUNCTY    equ 120
N_ARGS      equ 128
N_BYSTACK   equ 136
N_RETBUF    equ 144
N_LABEL     equ 152     ; anche asm_str
N_ULABEL    equ 160
N_GOTONEXT  equ 168
N_CASENEXT  equ 176
N_DEFCASE   equ 184
N_BEGIN     equ 192
N_END       equ 200
N_VAR       equ 208
N_VAL       equ 216
N_FVAL      equ 224     ; long double
N_SIZE      equ 240

; --- Hideset -----------------------------------------------------------------
H_NEXT      equ 0
H_NAME      equ 8
H_SIZE      equ 16

; --- HashMap: buckets, capacita', usati; HashEntry: chiave, lunghezza, valore
HM_BUCKETS  equ 0
HM_CAP      equ 8
HM_USED     equ 16
HM_SIZE     equ 24

; --- StrArr: dati, capacita', lunghezza ---------------------------------------
SA_DATA     equ 0
SA_CAP      equ 8
SA_LEN      equ 16
SA_SIZE     equ 24

; --- Buffer crescente (sb): dati, lunghezza, capacita' -------------------------
SB_DATA     equ 0
SB_LEN      equ 8
SB_CAP      equ 16
SB_SIZE     equ 24

; --- dichiarazioni esterne comuni ----------------------------------------------
extern alloc, memcpy_, memset_, memcmp_, strlen_, strcmp_, strncmp_, strdup_, strndup_
extern format, error, error_tok, warn_tok, error_at, equal, skip, consume
extern hm_get, hm_get2, hm_put, hm_put2, hm_del2, sa_push
extern sb_putc, sb_puts, sb_putn, sb_printf, sb_cstr, sb_int, sb_uint, sb_hex, vfmt, getenv_
extern out_str, err_str, out_flush, err_flush, err_num
extern read_file, file_exists, u_decode, u_encode, startswith, strchr_, strrchr_
extern ty_void, ty_bool, ty_char, ty_short, ty_int, ty_long, ty_uchar, ty_ushort
extern ty_uint, ty_ulong, ty_float, ty_double, ty_ldouble
