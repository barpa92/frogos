; Girino - g.inc: strutture e macro comuni

%macro SYS 1
    mov eax, %1
    syscall
%endmacro

; --- nodo del documento ---------------------------------------------------------
N_TYPE      equ 0               ; dword: NT_*
N_TAG       equ 4               ; dword: T_* (0 = sconosciuto)
N_PARENT    equ 8
N_FIRST     equ 16
N_LAST      equ 24
N_NEXT      equ 32
N_PREV      equ 40
N_TEXT      equ 48              ; testo (nodi di testo) o nome del tag
N_TLEN      equ 56
N_ATTRS     equ 64              ; lista degli attributi
N_STYLE     equ 72              ; stile calcolato
N_JS        equ 80              ; oggetto JavaScript che lo rappresenta
N_ID        equ 88              ; attributo id (ptr, len)
N_IDLEN     equ 96
N_CLASS     equ 104             ; attributo class
N_CLASSLEN  equ 112
N_X         equ 120             ; dword: riquadro dopo l'impaginazione
N_Y         equ 124
N_W         equ 128
N_H         equ 132
N_HANDLERS  equ 136             ; ascoltatori di eventi (JavaScript)
N_NFLAGS    equ 144             ; dword: 1 = script gia' eseguito (o in corso)
N_SHADOW    equ 152             ; host: nodo della sua shadow root (shadow.inc)
N_SCOPE     equ 160             ; shadow root a cui appartiene (0 = documento; shadow.inc)
NF_IMGW     equ 2               ; N_NFLAGS: <img> gia' in lista per load/error (bg.asm)
BK_FETCH    equ 1               ; lavori di bg.asm: fetch/XHR, immagine, script da preparare
BK_IMG      equ 2
BK_PRE      equ 3
NF_PSEUDO   equ 0x40000000      ; N_NFLAGS: nodo di ::before/::after, vive solo durante l'impaginazione
N_MLIST     equ 168             ; regole CSS che gli valgono: dword posti, dword quante, puntatori (selfast.inc)
N_MGEN      equ 176             ; dword: sel_gen di quando e' stata fatta la lista
N_SGEN      equ 180             ; dword: timbro dell'ultima modifica che puo' cambiare le regole
N_HOST      equ 184             ; shadow root: il suo host
N_SIZEOF    equ 192

NT_ELEMENT  equ 1
NT_TEXT     equ 3
NT_COMMENT  equ 8               ; commento (creato da document.createComment; non si disegna)
NT_DOCUMENT equ 9

A_NEXT      equ 0
A_NAME      equ 8
A_NLEN      equ 16
A_VAL       equ 24
A_VLEN      equ 32
A_SIZEOF    equ 40

; --- tag conosciuti (l'ordine e' quello della tabella in html.asm) ---------------
%assign _t 1
%macro TAGDEF 1-*
  %rep %0
    T_%1 equ _t
    %assign _t _t + 1
    %rotate 1
  %endrep
%endmacro
TAGDEF HTML, HEAD, TITLE, BODY, STYLE, SCRIPT, DIV, P, SPAN, A, H1, H2, H3, H4, H5, H6
TAGDEF UL, OL, LI, BR, HR, IMG, B, STRONG, I, EM, U, PRE, CODE, TABLE, TR, TD, TH
TAGDEF BUTTON, INPUT, FORM, CENTER, BLOCKQUOTE, META, LINK, HEADER, FOOTER, NAV
TAGDEF SECTION, ARTICLE, MAIN, SMALL, BIG, FONT, SUP, SUB, LABEL, TEXTAREA, SELECT
TAGDEF OPTION, NOSCRIPT, TBODY, THEAD, TFOOT, DL, DT, DD, ASIDE, FIGURE, CAPTION
TAGDEF IFRAME, SVG, CANVAS, VIDEO, AUDIO, ADDRESS, TT, S, DEL, INS, MARK, KBD
TAGDEF SOURCE, TRACK, EMBED, PARAM, WBR, AREA, COL, BASE
T_COUNT equ _t

; --- stile calcolato ---------------------------------------------------------------
S_DISPLAY   equ 0               ; byte: D_*
S_BOLD      equ 1
S_ITALIC    equ 2
S_UNDER     equ 3
S_ALIGN     equ 4               ; 0 sinistra, 1 centro, 2 destra
S_PRE       equ 5               ; white-space: WS_*
WS_PRE      equ 1               ; pre
WS_LINES    equ 2               ; pre-wrap, pre-line, break-spaces: a capo del testo, e dove serve
WS_NOWRAP   equ 3
S_SCALE     equ 6               ; corpo del testo in px (byte: 16 = normale), ereditato
S_LIST      equ 7               ; 0 niente, 1 pallino, 2 numero
S_COLOR     equ 8               ; dword 0x00RRGGBB
S_BG        equ 12              ; dword; NOCOLOR = trasparente
S_BCOLOR    equ 16
S_BW        equ 20              ; dword: spessore del bordo
S_MT        equ 24              ; margini (dword, px)
S_MR        equ 28
S_MB        equ 32
S_ML        equ 36
S_PT        equ 40              ; imbottitura
S_PR        equ 44
S_PB        equ 48
S_PL        equ 52
S_WIDTH     equ 56              ; dword: px, AUTO, oppure percentuale | PCT
S_HEIGHT    equ 60
S_MAXW      equ 64
S_FLAGS     equ 68              ; dword: SF_*
S_POS       equ 72              ; dword: POS_*
S_TOP       equ 76              ; dword: px, AUTO, percentuale | PCT (come S_WIDTH)
S_RIGHT     equ 80
S_BOTTOM    equ 84
S_LEFT      equ 88
S_BGIMG     equ 96              ; qword: url(...) di background-image (byte, non C) o 0
S_BGILEN    equ 104             ; dword: lunghezza dell'url
S_BGSIZE    equ 108             ; byte: background-size: 0 auto, 1 cover, 2 contain, 3 stirata (100%)
S_BGAX      equ 109             ; byte: background-position x: 0 = px (S_BGPX), 1 centro, 2 fine
S_BGAY      equ 110             ; byte: lo stesso per y
S_BGPX      equ 112             ; dword: posizione in px (anche negativa: sprite)
S_BGPY      equ 116
S_FILL      equ 120             ; dword: fill dell'SVG (colore CSS, NOCOLOR = none), ereditato
S_STROKE    equ 124             ; dword: stroke (NOCOLOR = none), ereditato
S_SWP       equ 128             ; qword: testo di stroke-width (0 = 1), ereditato
S_SWL       equ 136             ; dword: sua lunghezza
S_FILLSET   equ 140             ; byte: fill scritto nel CSS di questo elemento
S_FILLCUR   equ 141             ; byte: fill = currentColor (ereditato)
S_STROKESET equ 142
S_STROKECUR equ 143
S_SWSET     equ 144
S_OTRANS    equ 146             ; byte: trasparenza da opacity (0 opaco .. 255; lo zero vero e' SF_OPAC0)
S_LH        equ 152             ; dword: line-height (0 normale = corpo, >0 px, <0 = -fattore*100), ereditato
S_MINW      equ 156             ; min-width (AUTO = auto), come S_WIDTH
S_MINH      equ 160             ; min-height (0 = nessuno)
S_MAXH      equ 164             ; max-height (AUTO = nessuno)
S_GROW      equ 168             ; flex-grow x 100
S_SHRINK    equ 172             ; flex-shrink x 100 (100)
S_BASIS     equ 176             ; flex-basis (AUTO = dalla larghezza o dal contenuto)
S_JUSTIFY   equ 180             ; byte: justify-content JC_*
S_AITEMS    equ 181             ; byte: align-items AL_*
S_ASELF     equ 182             ; byte: align-self (0 = auto, altrimenti AL_* + 1)
S_ACONTENT  equ 183             ; byte: align-content JC_* (+ 8 = stretch, il normale)
S_GAPR      equ 184             ; row-gap px (o PCT)
S_GAPC      equ 188             ; column-gap
S_ORDER     equ 192             ; order (con segno)
S_BOXS      equ 196             ; byte: 1 = box-sizing: border-box
S_OVER      equ 197             ; byte: overflow non visibile (hidden, auto, scroll, clip): 1 in x, 2 in y;
                                ; hidden o clip: 4 in x, 8 in y (gli altri non si scorrono: il contenuto resta visibile)
S_RADIUS    equ 200             ; border-radius px
S_GRID      equ 208             ; qword: testo di grid-template-columns (0 = nessuno)
S_GRIDL     equ 216             ; dword: sua lunghezza
S_GCS       equ 220             ; grid-column-start (0 = auto, <0 = span n)
S_GCE       equ 224             ; grid-column-end (0 = auto, <0 = span n)
S_VALIGN    equ 228             ; byte: vertical-align 0 baseline, 1 top, 2 middle, 3 bottom
S_ZINDEX    equ 232             ; z-index (con segno; AUTO = auto)
S_LAYER     equ 236             ; impaginazione: livello di pittura dell'elemento (paint_order)
S_LCTX      equ 240             ; impaginazione: contesto di impilamento dei discendenti
S_LFIX      equ 244             ; impaginazione: 1 = dentro un elemento fixed (resta fermo scorrendo)
S_CC0       equ 248             ; impaginazione: ritaglio verticale per i figli (overflow), y minima...
S_CC1       equ 252             ; ...e massima (pagina)
S_NODE      equ 256             ; nodo dello stile e generazione dell'impaginazione: dicono se N_STYLE
S_GEN       equ 264             ; e' ancora buono (getComputedStyle)
S_PPT       equ 272             ; imbottiture in percentuale x 100 (0 = in px): alto, destra, basso, sinistra
S_PPL       equ 284             ; (pad_fix le traduce in S_PT.. con la larghezza del contenitore)
S_ASPECT    equ 288             ; aspect-ratio: altezza / larghezza x 10000 (0 = nessuno)
S_PPFIX     equ 292             ; byte: imbottiture gia' tradotte (flex, absolute)
S_ATOM      equ 293             ; byte: impaginato da flow_atomic (il riquadro viene dalla lista di disegno)
S_BOXED     equ 294             ; byte: impaginato da layout_block (N_X.. gia' a posto)
S_INVIS     equ 295             ; byte: opacity 0, sua o di un antenato: occupa spazio ma non si disegna
S_TXP       equ 296             ; translate di transform: word con segno, x in px e in % del riquadro,
S_TXC       equ 298
S_TYP       equ 300             ; y in px e in %
S_TYC       equ 302
S_CC2       equ 304             ; impaginazione: ritaglio orizzontale per i figli, x minima...
S_CC3       equ 308             ; ...e massima
S_SIZEOF    equ 312
JC_START    equ 0
JC_END      equ 1
JC_CENTER   equ 2
JC_BETWEEN  equ 3
JC_AROUND   equ 4
JC_EVENLY   equ 5
AL_STRETCH  equ 0
AL_START    equ 1
AL_END      equ 2
AL_CENTER   equ 3
AL_BASE     equ 4
POS_STATIC  equ 0
POS_RELATIVE equ 1
POS_ABSOLUTE equ 2
POS_FIXED   equ 3
POS_STICKY  equ 4

D_NONE      equ 0
D_BLOCK     equ 1
D_INLINE    equ 2
D_LISTITEM  equ 3
D_TABLE     equ 4
D_ROW       equ 5
D_CELL      equ 6
D_IBLOCK    equ 7               ; inline-block: un riquadro dentro la riga
NOCOLOR     equ 0xFF000000
AUTO        equ 0x7FFFFFFF
PCT         equ 0x40000000
SF_MLAUTO   equ 1               ; margin-left: auto
SF_MRAUTO   equ 2
SF_CENTER   equ 4               ; tabella da centrare
SF_VHIDDEN  equ 8               ; visibility: hidden/collapse
SF_OPAC0    equ 32              ; opacity: 0 (conta solo per absolute/fixed: livelli invisibili)
SF_ANIM     equ 64              ; ha un'animation CSS (opacity: 0 iniziale di un'entrata animata)
SF_CLIP0    equ 16
SF_FLEX     equ 128             ; display: flex (in riga e senza a capo: una riga di tabella anonima)
SF_FCOL     equ 256             ; flex-direction: column (allora a blocco)
SF_FWRAP    equ 512             ; flex-wrap: wrap
SF_FREV     equ 1024            ; flex-direction: row-reverse / column-reverse
SF_GRIDC    equ 2048            ; display: grid
SF_INLINE   equ 4096            ; inline-flex / inline-grid / inline-block (riquadro largo quanto il contenuto)
SF_MTAUTO   equ 8192            ; margin-top: auto (flex)
SF_MBAUTO   equ 16384           ; margin-bottom: auto
; (SF_CLIP0 = 16: clip/clip-path che non lascia vedere nulla, testo per i lettori di schermo)

; --- elemento della lista di disegno -------------------------------------------------
I_TYPE      equ 0               ; dword: IT_*
I_X         equ 4
I_Y         equ 8
I_W         equ 12
I_H         equ 16
I_COLOR     equ 20
I_TEXT      equ 24
I_TLEN      equ 32
I_NODE      equ 40              ; nodo da cui viene (per i clic)
I_FLAGS     equ 48              ; testo: bit 0 grassetto, 1 corsivo, 2 sottolineato, 8.. scala; cornice: spessore
I_BG        equ 52              ; testo: colore dietro (NOCOLOR = niente)
I_NEXT      equ 56
I_FY        equ 64              ; fixed: y nella finestra (I_Y = I_FY + scorrimento, vedi fix_items)
I_FIX       equ 68              ; 1 = dentro un elemento fixed
I_CY0       equ 72              ; ritaglio verticale (overflow non visibile): da y...
I_CY1       equ 76              ; ...a y (coordinate della pagina)
I_CX0       equ 80              ; ritaglio orizzontale
I_CX1       equ 84
I_SIZEOF    equ 88
OVF_MIN    equ -0x40000000
OVF_MAX    equ 0x3FFFFFFF
IT_RECT     equ 1               ; rettangolo pieno
IT_TEXT     equ 2
IT_IMAGE    equ 4               ; immagine: I_TEXT = pixel ARGB, I_COLOR = larghezza e I_FLAGS = altezza dell'originale
                                ; (o del pezzo mostrato), I_TLEN = passo fra le righe in pixel (0 = I_COLOR)
IT_BORDER   equ 3               ; cornice (spessore in I_FLAGS)
IT_GROUP    equ 5               ; segnaposto di un inline-block nella riga aperta (I_TEXT..I_TLEN = i suoi pezzi)
