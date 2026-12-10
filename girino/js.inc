; =============================================================================
;  Girino - js.inc: valori, oggetti e albero del programma JavaScript
; =============================================================================
; Un valore e' 8 byte. Se i 16 bit alti sono sotto 0xFFF9 e' un numero (double);
; altrimenti 0xFFF9 = costanti speciali, 0xFFFA = stringa, 0xFFFB = oggetto.
V_UNDEF     equ 0xFFF9000000000000
V_NULL      equ 0xFFF9000000000001
V_FALSE     equ 0xFFF9000000000002
V_TRUE      equ 0xFFF9000000000003
V_SHORT     equ 0xFFF9000000000009  ; interno: catena con ?. interrotta (diventa undefined alla fine)
V_GENRET    equ 0xFFF900000000000A
V_HOLE      equ 0xFFF900000000000B  ; interno: buco di un array ([1,,3], Array(n)): si legge undefined, non e' una chiave  ; interno: "eccezione" che chiude un generatore con return(v) (salta i catch, esegue i finally)
STR_TAG     equ 0xFFFA000000000000
OBJ_TAG     equ 0xFFFB000000000000
PTR_MASK    equ 0x0000FFFFFFFFFFFF
NAN_BITS    equ 0x7FF8000000000000

; stringa: lunghezza, hash (0 = da calcolare), poi i byte (terminati da 0)
JS_LEN      equ 0
JS_HASH     equ 4
JS_DATA     equ 8

; oggetto
O_CLASS     equ 0               ; dword
O_FLAGS     equ 4               ; dword
OF_METHOD   equ 16              ; funzione: metodo di classe (non enumerabile dove la classe lo mette)
OF_CLASSHOME equ 64
OF_FROZEN   equ 256             ; Object.freeze: le proprieta' proprie non si scrivono
OF_NOEXT    equ 512             ; preventExtensions (anche seal/freeze): niente proprieta' nuove
OF_SEALED   equ 1024            ; seal/freeze: niente delete
OF_NONENUM  equ 2048            ; ha chiavi non enumerabili, elencate nell'oggetto nascosto "\x01ne"
OF_DDA      equ 8192            ; come document.all: typeof "undefined", falso, == null
OF_ALLNE    equ 4096            ; nessuna chiave enumerabile (prototipi e costruttori della libreria)
OF_USER     equ OF_FROZEN | OF_NOEXT | OF_SEALED | OF_NONENUM | OF_ALLNE             ; prototype o costruttore di una classe: i suoi metodi non si elencano
O_PROTO     equ 8
O_PROPS     equ 16              ; coppie (chiave interna, valore), 16 byte ciascuna
O_COUNT     equ 24              ; dword
O_CAP       equ 28              ; dword
O_X         equ 32              ; array: elementi; funzione: nodo; nativa: codice; elemento DOM: nodo
ARR_LIMIT   equ 1 << 24         ; massimo numero di elementi di un array
O_LENGTH    equ 40              ; dword: lunghezza dell'array
O_ACAP      equ 44              ; dword: capacita' dell'array
O_SCOPE     equ 48              ; funzione: ambiente di definizione
O_Y         equ 56              ; funzione freccia: il suo "this"; nativa: dato
O_SIZEOF    equ 64
C_OBJECT    equ 0
C_ARRAY     equ 1
C_FUNCTION  equ 2
C_NATIVE    equ 3
C_ELEMENT   equ 4
C_ERROR     equ 5
C_DATE      equ 6
C_ABUF      equ 9               ; ArrayBuffer: O_X = byte (blocco di dati), O_LENGTH = byte
C_TYPED     equ 10              ; Uint8Array...: O_X = primo elemento, O_LENGTH = elementi, O_FLAGS = tipo, O_Y = ArrayBuffer
C_GENERATOR equ 8               ; O_X = blocco di controllo del generatore
C_BIGINT    equ 11              ; BigInt: O_X = 64 bit bassi, O_Y = alti (complemento a due a 128 bit)
C_PROXY     equ 12              ; Proxy: O_X = bersaglio (valore), O_Y = gestore (valore, null se revocato)
C_ACCESSOR  equ 7               ; coppia getter (O_X) / setter (O_Y): vive come valore di una proprieta'

; funzioni del prelude che applicano le trappole dei Proxy (px_call)
PX_GET      equ 0
PX_SET      equ 1
PX_HAS      equ 2
PX_DEL      equ 3
PX_KEYS     equ 4
PX_APPLY    equ 5
PX_NEW      equ 6

; ambiente (variabili locali): genitore, variabili, "this"
SC_PARENT   equ 0
SC_COUNT    equ 8               ; dword
SC_CAP      equ 12              ; dword
SC_VARS     equ 16              ; coppie (nome | 1 se const, valore)
SC_THIS     equ 24
SC_KIND     equ 32              ; 1 = ambiente di funzione (o globale): li' vanno le var
SC_HASH     equ 40              ; indice a hash dei nomi (ambienti grandi), o 0
SC_NT       equ 48              ; ambienti di funzione: new.target (undefined se senza new); with: l'oggetto
SK_WITH     equ 2               ; SC_KIND di un ambiente with: i nomi si cercano prima nell'oggetto
SC_SIZEOF   equ 56

; nodo dell'albero
JN_TYPE     equ 0               ; dword
JN_OP       equ 4               ; dword
JN_A        equ 8
JN_B        equ 16
JN_C        equ 24
JN_D        equ 32
JN_NEXT     equ 40
JN_LINE     equ 48              ; dword
JN_FLAGS    equ 52
JN_NAME     equ 56              ; nome per la visualizzazione (metodi, var f = function...)              ; dword
JN_SIZEOF   equ 64

JF_SCOPE    equ 1               ; il blocco dichiara let/const/funzioni: vuole un ambiente suo
JF_ARROW    equ 2
JF_CLOSURE  equ 4               ; il ciclo contiene funzioni
JF_ARGS     equ 8               ; la funzione usa "arguments"
JF_CONST    equ 16
JF_LET      equ 32
JF_GEN      equ 64              ; function* (anche async: e' un generatore pilotato da una Promise)
JF_ASYNC    equ 128
JF_STRICT   equ 256             ; codice strict: this resta undefined nelle chiamate semplici
JF_AGEN     equ 512             ; async function*: la pilota __asyncGenRun (gli yield sono marcati, flag 4)

; tipi di nodo: espressioni
E_NUM       equ 1
E_STR       equ 2
E_IDENT     equ 3
E_TRUE      equ 4
E_FALSE     equ 5
E_NULL      equ 6
E_UNDEF     equ 7
E_THIS      equ 8
E_ARRAY     equ 9
E_OBJECT    equ 10
E_FUNC      equ 11
E_UNARY     equ 12
E_BINARY    equ 13
E_LOGICAL   equ 14
E_ASSIGN    equ 15
E_UPDATE    equ 16
E_COND      equ 17
E_CALL      equ 18
E_NEW       equ 19
E_MEMBER    equ 20
E_INDEX     equ 21
E_SEQ       equ 22
E_TEMPLATE  equ 23
E_PROP      equ 24              ; elemento di un oggetto letterale: chiave (a), valore (b)
E_TYPEOF    equ 25
E_DELETE    equ 26
E_SPREAD    equ 27
E_CLASS     equ 28              ; nome (NAME), extends (a), membri E_PROP (b), costruttore (c)
E_SUPER     equ 29
E_YIELD     equ 30              ; operando (a), flag 1 = yield*
E_TAGGED    equ 32              ; modello etichettato: callee (a), modello (b)
E_REGEX     equ 31              ; letterale /.../flags: testo completo (a)
E_NEWTARGET equ 33              ; new.target
E_BIGINT    equ 34              ; letterale 123n: testo delle cifre (a)
; istruzioni
S_EXPR      equ 40
S_VAR       equ 41
S_IF        equ 42
S_FOR       equ 43
S_FORIN     equ 44
S_WHILE     equ 45
S_DOWHILE   equ 46
S_RETURN    equ 47
S_BREAK     equ 48
S_CONTINUE  equ 49
S_BLOCK     equ 50
S_FUNC      equ 51
S_TRY       equ 52
S_THROW     equ 53
S_SWITCH    equ 54
S_EMPTY     equ 55
S_DECL      equ 56              ; dichiarazione: nome (a), inizializzazione (b)
S_CASE      equ 57
S_LABEL     equ 58              ; nome (a), istruzione (b)
S_WITH      equ 59              ; with (oggetto (a)) istruzione (b)
J_TYPES     equ 60

; operatori (codici dei "punteggiatori")
P_EQ3       equ 128
P_NE3       equ 129
P_EQ2       equ 130
P_NE2       equ 131
P_LE        equ 132
P_GE        equ 133
P_ANDAND    equ 134
P_OROR      equ 135
P_NULLISH   equ 136
P_ARROW     equ 137
P_INC       equ 138
P_DEC       equ 139
P_ADDEQ     equ 140
P_SUBEQ     equ 141
P_MULEQ     equ 142
P_DIVEQ     equ 143
P_MODEQ     equ 144
P_SHL       equ 145
P_SHR       equ 146
P_USHR      equ 147
P_POW       equ 148
P_ELLIPSIS  equ 149
P_ANDEQ     equ 150
P_OREQ      equ 151
P_XOREQ     equ 152
P_QDOT      equ 153             ; ?.
P_ANDANDEQ  equ 154
P_OROREQ    equ 155
P_NULLEQ    equ 156
P_SHLEQ     equ 157             ; <<=
P_SHREQ     equ 158             ; >>=
P_USHREQ    equ 159             ; >>>=
P_POWEQ     equ 170             ; **=

; token
TK_EOF      equ 0
TK_NUM      equ 1
TK_STR      equ 2
TK_IDENT    equ 3
TK_PUNCT    equ 4
TK_TEMPLATE equ 5
TK_REGEX    equ 6
TK_BIGINT   equ 7               ; 123n: tok_val = stringa delle cifre

; esiti di un'istruzione
X_NORMAL    equ 0
X_BREAK     equ 1
X_CONTINUE  equ 2
X_RETURN    equ 3

OP_INSTANCEOF equ 160
OP_IN         equ 161
