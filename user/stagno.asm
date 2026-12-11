; stagno: il file manager di Frog. Tutto in assembly, nessuna libreria:
; solo chiamate di sistema e protocollo Wayland parlato a mano.
;   - font e tastiera sono quelli del kernel (/proc/font, /proc/keymap)
;   - un solo pool di memoria condivisa grande quanto lo schermo: cambiare
;     dimensione alla finestra crea solo un wl_buffer nuovo, niente mmap
;   - si ridisegnano solo le righe cambiate, al ritmo dei frame callback
;   - una cartella = un getdents64 + un fstatat per voce, ordinamento Shell
;   stagno [cartella]
; Tasti: frecce, PagSu/PagGiu, Inizio/Fine, Invio apre, Backspace sale,
; F2 rinomina, F7 nuova cartella, Canc elimina, F4 vi, F5 ricarica,
; Ctrl-H nascosti, Ctrl-T terminale, Ctrl-Q esce, F1 aiuto; lettere: salta.
; Super, Ctrl-F (o stagno --cerca): la griglia delle applicazioni (native e .desktop)
; Lanciato come "ninfea" e' l'editor di testo, come "bottega" i programmi di
; Alpine da installare (user/bottega.inc).
; con un campo che cerca anche programmi, file e cartelle.
bits 64
default rel

W_MAX   equ 1024
H_MAX   equ 768
POOLSZ  equ W_MAX * H_MAX * 4
HB      equ 40                  ; barra in alto: indietro, avanti, percorso, vista
ROWH    equ 20                  ; altezza di una riga dell'elenco
CELLW   equ 96                  ; griglia: cella
CELLH   equ 84
SBW     equ 150                 ; barra laterale dei luoghi
PLH     equ 28                  ; altezza di un luogo
SEPW    equ 14                  ; separatore "/" tra i pezzi del percorso
DOTSW   equ 20                  ; "..." davanti al percorso tagliato
MAXSEG  equ 64
HMAX    equ 16                  ; cartelle nella cronologia (512 byte l'una)
HELPW   equ 360
HELPH   equ 17 * 18 + 20
FTR     equ 22                  ; barra di stato
NAMEX   equ 32                  ; dove inizia il nome
MAXE    equ 16384               ; voci al massimo in una cartella
MAXI    equ 131072              ; voci al massimo nell'indice della ricerca
NAMESZ  equ 8 << 20             ; byte per i nomi (la memoria si usa solo se serve)
SW_W    equ 720                 ; finestra delle applicazioni e della ricerca
SW_H    equ 520
MAXAPP  equ 128
APOOLSZ equ 16384
DFILESZ equ 16384
APPBIT  equ 0x40000000          ; item_get: e' un'applicazione
EBSZ    equ 64 << 20            ; ninfea: testo (memoria pigra), annulla, appunti
UNDOSZ  equ 4 << 20
CLIPSZ  equ 4 << 20
LINEH   equ 18
E_OPEN  equ 10                  ; ninfea: le domande nella barra in basso
E_SAVEAS equ 11
E_FIND  equ 12
E_GOTO  equ 13
E_QUIT  equ 14
C_SELTX equ 0xB7D9C0
HLMAX   equ 2048                ; righe piu' lunghe: senza colori
L_NONE  equ 0                   ; linguaggi per i colori
L_C     equ 1
L_SH    equ 2
L_ASM   equ 3
L_MD    equ 4
L_HTML  equ 5
ACELLH  equ 100                 ; cella della griglia delle applicazioni (nome su due righe)
IK_LETTER equ 0                 ; disegni delle icone delle applicazioni
IK_FOLDER equ 1
IK_TERM equ 2
IK_BARS equ 3
IK_PAGE equ 4
IK_PHOTO equ 5                  ; Loto: una foto con montagne e sole
IK_NOTE equ 6                   ; Raganella: una nota musicale
IK_MAIL equ 7                   ; Libellula: una busta
RROWH   equ 24
RMAX    equ 1000                ; risultati al massimo per elenco
NLIST   equ 6                   ; programmi, cartelle, file; ognuno: inizio del nome, altrove
F_PATH  equ 0x20                ; cartella del PATH: chi c'e' dentro e' un programma
MAXROWS equ 64

; oggetti Wayland (id scelti da noi)
DISPLAY    equ 1
REGISTRY   equ 2
COMPOSITOR equ 3
SHM        equ 4
WM         equ 5
SEAT       equ 6
SURFACE    equ 7
XDG        equ 8
TOP        equ 9
POINTER    equ 10
KEYBOARD   equ 11
SYNC       equ 12
FRAME      equ 13
POOL       equ 20
BUF0       equ 21

; voce: +0 posizione del nome, +4 lunghezza, +6 tipo, +8 dimensione
T_FILE  equ 0
T_DIR   equ 1
T_EXEC  equ 2
T_DRIVE equ 3                   ; solo per i luoghi
T_LINK  equ 16

; parti da ridisegnare
D_HDR   equ 1
D_FTR   equ 2
D_ALL   equ 4

; modi
M_LIST  equ 0
M_REN   equ 1
M_MKDIR equ 2
M_DEL   equ 3
M_HELP  equ 4

; colori
C_HDR   equ 0x2E6B3F
C_SEL   equ 0x2F7D4A
C_SELNF equ 0x8AA894
C_ODD   equ 0xF2F6F3
C_TEXT  equ 0x1E1E1E
C_DIM   equ 0x707870
C_FTR   equ 0xE4E8E5
C_ASK   equ 0xFFF1B8
C_ERR   equ 0xA02020
C_BTN   equ 0x3E8A54
C_DIS   equ 0x8FB89A
C_SIDE  equ 0xEDF1EE

section .rodata
s_font:   db "/proc/font", 0
s_keymap: db "/proc/keymap", 0
s_xdg:    db "XDG_RUNTIME_DIR=", 0
s_fontv:  db "STAGNO_FONT=", 0
s_tmp:    db "/tmp", 0
s_wl:     db "/wayland-0", 0
s_comp:   db "wl_compositor", 0
s_shm:    db "wl_shm", 0
s_wm:     db "xdg_wm_base", 0
s_seat:   db "wl_seat", 0
s_memfd:  db "stagno", 0
s_title:  db "Stagno - ", 0
s_dot:    db ".", 0
s_dotdot: db "..", 0
s_term:   db "frogterm", 0       ; senza cartella: si cerca in progdirs
s_e:      db "-e", 0
s_less:   db "less", 0
s_vi:     db "vi", 0
s_girino: db "girino", 0
s_nofont: db "stagno: manca /proc/font", 10
nofont_n  equ $ - s_nofont
s_nowl:   db "stagno: nessun compositore Wayland", 10
nowl_n    equ $ - s_nowl
s_elem:   db " elementi", 0
s_elem1:  db " elemento", 0
s_hid:    db ", nascosti: ", 0
s_ren:    db "Nuovo nome: ", 0
s_mk:     db "Nuova cartella: ", 0
s_del1:   db "Eliminare ", 0
s_del2:   db "? (s/n)", 0
s_open:   db "Aperto: ", 0
s_e_cd:   db "Non entro", 0
s_e_ren:  db "Non rinomino", 0
s_e_mk:   db "Non creo la cartella", 0
s_e_del:  db "Non elimino", 0
s_e_dir:  db "Non leggo la cartella", 0
s_many:   db "Troppe voci: mostrate le prime", 0
s_errno:  db ": errore ", 0
; spiegazioni per gli errori piu' comuni: numero, testo
errtab:   db 2, "non esiste", 0
          db 13, "permesso negato", 0
          db 17, "esiste gia'", 0
          db 20, "non e' una cartella", 0
          db 21, "e' una cartella", 0
          db 30, "sola lettura", 0
          db 39, "la cartella non e' vuota", 0
          db 18, "dispositivi diversi", 0
          db 22, "nome non valido", 0
          db 0
; estensioni (in minuscolo, impacchettate) -> 1 pagina (girino), 2 immagine (loto),
; 3 audio o video (raganella)
extkind:  dd 'html', 1, 'htm', 1, 'png', 2, 'jpg', 2, 'jpeg', 2, 'svg', 2, 'gif', 2, 'webp', 2
          dd 'bmp', 2, 'ico', 2, 'jpe', 2
          dd 'mp3', 3, 'ogg', 3, 'oga', 3, 'opus', 3, 'flac', 3, 'wav', 3, 'webm', 3, 'mkv', 3
          dd 'mp4', 3, 'm4a', 3, 'm4v', 3, 'mov', 3, 'aac', 3, 0
s_loto:   db "loto", 0
s_rag:    db "raganella", 0
bn_loto:  db "Loto", 0
bn_rag:   db "Raganella", 0
; il programma per ogni tipo di extkind
kindprog: dq 0, s_girino, s_loto, s_rag
dots3:    db ".../"
s_sep:    db "   ", 0
s_cart:   db "cartella", 0
s_f1:     db "F1 aiuto", 0
s_home:   db "HOME=", 0
s_cerca_arg: db "--cerca", 0
s_super_arg: db "--super", 0
s_frogkey: db "/dev/frogkey", 0
s_xdgdef: db "XDG_RUNTIME_DIR=/tmp", 0
s_cerca_t: db "Applicazioni", 0
s_napps:  db " applicazioni", 0
s_ninfea: db "ninfea", 0
s_ero:    db "Sola lettura", 0
s_ebig:   db "File troppo grande", 0
s_enoundo: db "Niente da annullare", 0
s_enoredo: db "Niente da ripetere", 0
s_ewrap1: db "A capo automatico", 0
s_ewrap0: db "Righe intere (si scorre in orizzontale)", 0
; colori: testo, commento, stringa, numero, parola chiave
hlcol:    dd C_TEXT, 0x7A8A7E, 0xB5521B, 0x1A6DB8, 0x8E3BA6
; nome intero o estensione -> linguaggio
langnames: db "Makefile", 0, L_SH, "makefile", 0, L_SH, "GNUmakefile", 0, L_SH, "inittab", 0, L_SH
          db "profile", 0, L_SH, "fstab", 0, L_SH, "Dockerfile", 0, L_SH, "APKBUILD", 0, L_SH, 0
langexts: db "c", 0, L_C, "h", 0, L_C, "cc", 0, L_C, "cpp", 0, L_C, "hpp", 0, L_C, "js", 0, L_C
          db "mjs", 0, L_C, "ts", 0, L_C, "java", 0, L_C, "go", 0, L_C, "rs", 0, L_C, "css", 0, L_C
          db "json", 0, L_C, "sh", 0, L_SH, "bash", 0, L_SH, "py", 0, L_SH, "conf", 0, L_SH
          db "cfg", 0, L_SH, "mk", 0, L_SH, "yml", 0, L_SH, "yaml", 0, L_SH, "toml", 0, L_SH
          db "pl", 0, L_SH, "rb", 0, L_SH, "ini", 0, L_SH, "asm", 0, L_ASM, "s", 0, L_ASM
          db "inc", 0, L_ASM, "md", 0, L_MD, "html", 0, L_HTML, "htm", 0, L_HTML, "xml", 0, L_HTML
          db "svg", 0, L_HTML, 0
kw_c:     db "if",0,"else",0,"for",0,"while",0,"do",0,"return",0,"break",0,"continue",0,"switch",0
          db "case",0,"default",0,"struct",0,"typedef",0,"enum",0,"union",0,"static",0,"const",0
          db "extern",0,"void",0,"int",0,"char",0,"long",0,"short",0,"unsigned",0,"signed",0
          db "float",0,"double",0,"sizeof",0,"goto",0,"function",0,"var",0,"let",0,"new",0
          db "class",0,"this",0,"true",0,"false",0,"null",0,"NULL",0,"import",0,"export",0
          db "from",0,"async",0,"await",0,"try",0,"catch",0,"throw",0,"typeof",0,"of",0,"in",0
          db "delete",0,"yield",0,"fn",0,"pub",0,"use",0,"mut",0,"impl",0,"package",0,"func",0
          db "interface",0,"public",0,"private",0,"bool",0,"inline",0,"volatile",0,"undefined",0,0
kw_sh:    db "if",0,"then",0,"else",0,"elif",0,"fi",0,"for",0,"while",0,"do",0,"done",0,"case",0
          db "esac",0,"in",0,"function",0,"return",0,"local",0,"export",0,"def",0,"class",0
          db "import",0,"from",0,"as",0,"with",0,"try",0,"except",0,"finally",0,"raise",0,"pass",0
          db "break",0,"continue",0,"lambda",0,"yield",0,"None",0,"True",0,"False",0,"and",0
          db "or",0,"not",0,"is",0,"echo",0,"exit",0,"set",0,"unset",0,"shift",0,"source",0
          db "alias",0,"read",0,"print",0,"self",0,"global",0,"assert",0,"del",0,"elif",0,0
kw_asm:   db "section",0,"segment",0,"global",0,"extern",0,"bits",0,"default",0,"rel",0,"db",0
          db "dw",0,"dd",0,"dq",0,"resb",0,"resw",0,"resd",0,"resq",0,"equ",0,"times",0,"align",0
          db "alignb",0,"%macro",0,"%endmacro",0,"%define",0,"%include",0,"%assign",0,"%rep",0
          db "%endrep",0,"%if",0,"%ifdef",0,"%else",0,"%endif",0,"mov",0,"movzx",0,"movsx",0
          db "lea",0,"call",0,"ret",0,"jmp",0,"push",0,"pop",0,"syscall",0,"cmp",0,"test",0
          db "add",0,"sub",0,"inc",0,"dec",0,"xor",0,"and",0,"or",0,"not",0,"neg",0,"shl",0
          db "shr",0,"sar",0,"imul",0,"mul",0,"div",0,"idiv",0,"je",0,"jne",0,"jz",0,"jnz",0
          db "jl",0,"jle",0,"jg",0,"jge",0,"jb",0,"jbe",0,"ja",0,"jae",0,"js",0,"jns",0,"loop",0
          db "rep",0,"repe",0,"repne",0,"stosb",0,"stosd",0,"stosq",0,"movsb",0,"movsq",0
          db "lodsb",0,"scasb",0,"cmovnz",0,"cmovz",0,"sete",0,"setne",0,"setnz",0,"std",0,"cld",0,0
s_enotf:  db "Non trovato", 0
s_enew:   db "File nuovo", 0
s_eopen:  db "Non apro il file", 0
s_ebin:   db "File binario: sola lettura", 0
s_edir:   db "E' una cartella", 0
s_esaved: db "Salvato: ", 0
s_ebytes: db " byte", 0
s_esave:  db "Non salvo", 0
s_etitle: db "Ninfea - ", 0
s_enoname: db "Senza nome", 0
s_estar:  db " *", 0
s_ebullet: db 7, 0
s_erotag: db "sola lettura", 0
s_eq_open: db "Apri: ", 0
s_eq_saveas: db "Salva come: ", 0
s_eq_find: db "Cerca: ", 0
s_eq_goto: db "Vai alla riga: ", 0
s_eq_quit: db "Ci sono modifiche non salvate. Uscire lo stesso? (s/n)", 0
s_erow:   db "Riga ", 0
s_ecol:   db ", colonna ", 0
s_esel1:  db "   (", 0
s_esel2:  db " byte selezionati)", 0
s_ekeys:  db "Ctrl-S salva   Ctrl-F cerca   Ctrl-Z annulla   Alt-Z a capo", 0
s_ekeys_n equ $ - s_ekeys - 1
s_napp1:  db " applicazione", 0
s_akeys:  db "Scrivi per cercare   Esc chiudi", 0
s_akeys_n equ $ - s_akeys - 1
s_appk:   db "applicazione", 0
s_apps1:  db "/usr/share/applications", 0
s_apps2:  db "/usr/local/share/applications", 0
s_dotdesk: db ".desktop", 0
s_dent:   db "[Desktop Entry]", 0
k_name:   db "Name=", 0
k_nameit: db "Name[it]=", 0
k_exec:   db "Exec=", 0
k_iconkey: db "Icon=", 0
k_term:   db "Terminal=true", 0
k_nodisp: db "NoDisplay=true", 0
k_hidden: db "Hidden=true", 0
k_type:   db "Type=", 0
s_appl:   db "Application", 0
bn_file:  db "File", 0
bn_gir:   db "Girino", 0
bn_term:  db "Terminale", 0
bn_top:   db "Processi", 0
bn_vi:    db "Editor di testo", 0
bn_mail:  db "Posta", 0
s_libel:  db "libellula", 0
be_top:   db "top", 0
; native: nome, comando, opzioni (1 = da terminale) | disegno << 8, colore
builtins: dq bn_file, s_stagno, IK_FOLDER << 8, 0
          dq bn_gir, s_girino, IK_LETTER << 8, 0x2E8B57
          dq bn_term, s_term, IK_TERM << 8, 0
          dq bn_top, be_top, 1 | IK_BARS << 8, 0
          dq bn_vi, s_ninfea, IK_PAGE << 8, 0
          dq bn_mail, s_libel, IK_MAIL << 8, 0x1C71D8
          dq bn_shop, s_bottega, IK_LETTER << 8, 0xC64600
          dq bn_loto, s_loto, IK_PHOTO << 8, 0xC0457E
          dq bn_rag, s_rag, IK_NOTE << 8, 0x26A269
          dq 0
tilecol:  dd 0xE66100, 0x9141AC, 0x1C71D8, 0x2E8B57, 0xC64600, 0x613583, 0x26A269, 0xA51D2D
s_ph:     db "Cerca applicazioni, programmi, file e cartelle", 0
s_idx:    db "Indicizzo... ", 0
s_voci:   db " voci", 0
s_ris:    db " risultati", 0
s_ris1:   db " risultato", 0
s_none:   db "Nessun risultato", 0
s_keys:   db "Invio apri   Alt-Invio mostra   Esc chiudi", 0
s_keys_n  equ $ - s_keys - 1
s_stagno: db "stagno", 0
; dove si cercano i programmi di Frog (sull'initramfs in /bin, su Alpine in /usr/local/bin)
progdirs: db "/usr/local/bin", 0, "/bin", 0, "/usr/bin", 0, "/sbin", 0, "/usr/sbin", 0, 0
s_firefox: db "firefox", 0
; Firefox su Frog parte da uno script (ambiente, profilo): il primo che c'e'
s_ffsh:   db "/root/firefox.sh", 0, "/root/ff-avvio.sh", 0, 0
s_sh:     db "/bin/sh", 0
s_c:      db "-c", 0
; un programma da terminale: alla fine il terminale aspetta Invio (si vede cosa ha scritto)
s_hold:   db '"$0" "$@"; printf "\n[fine di %s: Invio chiude]" "$0"; read x', 0
s_pathdef: db "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin", 0
s_wld:    db "WAYLAND_DISPLAY=", 0
s_wlddef: db "WAYLAND_DISPLAY=wayland-0", 0
; GTK e Qt su Frog: Wayland diretto, niente OpenGL/Vulkan (sarebbe Mesa con LLVM,
; ~200 MiB: GTK4 senza libGLESv2 si fermava), niente accessibilita' (nessun bus);
; LibreOffice col backend GTK3 (senza X11). Come /etc/profile.d/frog-gui.sh.
tkdefs:   dq tk1, tk2, tk3, tk4, tk5, tk6, tk7, tk8, tk9, 0
tk1:      db "GDK_BACKEND=wayland", 0
tk2:      db "GDK_DISABLE=gl,vulkan", 0
tk3:      db "GSK_RENDERER=cairo", 0
tk4:      db "NO_AT_BRIDGE=1", 0
tk5:      db "GTK_A11Y=none", 0
tk6:      db "QT_QPA_PLATFORM=wayland", 0
tk7:      db "QT_ACCESSIBILITY=0", 0
tk8:      db "QT_QUICK_BACKEND=software", 0
tk9:      db "SAL_USE_VCLPLUGIN=gtk3", 0
pathdirs: db "/bin", 0, "/sbin", 0, "/usr/bin", 0, "/usr/sbin", 0, "/usr/local/bin", 0, 0
skiproot: db "proc", 0, "sys", 0, "dev", 0, 0
guiapps:  db "girino", 0, "stagno", 0, "frogterm", 0, "wlraw", 0, "firefox", 0, "loto", 0, "raganella", 0
          db "gtkdemo", 0, "sdldemo", 0, "wlpaint", 0, "libellula", 0, 0
s_slash:  db "/", 0
s_root:   db "/root", 0
s_bin:    db "/bin", 0
s_mnt:    db "/mnt", 0
s_share:  db "/usr/share", 0
l_home:   db "Home", 0
l_root:   db "Radice", 0
l_bin:    db "Programmi", 0
l_tmp:    db "Temporanei", 0
l_mnt:    db "Disco", 0
l_share:  db "Condivisi", 0
help:     db "Stagno", 0, "il file manager di Frog", 0
          db "", 0, "", 0
          db "Frecce, PagSu/PagGiu", 0, "muoversi", 0
          db "Invio, doppio clic", 0, "apri", 0
          db "Backspace, Alt-Su", 0, "cartella sopra", 0
          db "Alt-Sinistra/Destra", 0, "indietro / avanti", 0
          db "una lettera", 0, "salta al nome", 0
          db "Ctrl-1, Ctrl-2", 0, "elenco / griglia", 0
          db "F2", 0, "rinomina", 0
          db "F7, Ctrl-N", 0, "nuova cartella", 0
          db "Canc", 0, "elimina", 0
          db "F4", 0, "modifica (Ninfea)", 0
          db "F5, Ctrl-R", 0, "ricarica", 0
          db "Ctrl-H", 0, "file nascosti", 0
          db "Ctrl-F", 0, "cerca programmi e file", 0
          db "Ctrl-T", 0, "terminale qui", 0
          db "Ctrl-Q", 0, "esci", 0
          db 1
; Unicode -> carattere del font (CP437), per i simboli piu' comuni
umap:     dw 0xE0,0x85, 0xE8,0x8A, 0xE9,0x82, 0xEC,0x8D, 0xF2,0x95, 0xF9,0x97, 0xE7,0x87
          dw 0xC7,0x80, 0xC9,0x90, 0xFC,0x81, 0xF6,0x94, 0xE4,0x84, 0xC4,0x8E, 0xD6,0x99, 0xDC,0x9A
          dw 0xF1,0xA4, 0xD1,0xA5, 0xDF,0xE1, 0xB0,0xF8, 0xA3,0x9C, 0xA7,0x15, 0xE2,0x83, 0xEA,0x88
          dw 0xEE,0x8C, 0xF4,0x93, 0xFB,0x96, 0xE1,0xA0, 0xED,0xA1, 0xF3,0xA2, 0xFA,0xA3, 0xC0,0x41
          dw 0xC8,0x45, 0xCC,0x49, 0xD2,0x4F, 0xD9,0x55, 0x20AC,0xEE, 0xB5,0xE6, 0xAB,0xAE, 0xBB,0xAF
          dw 0x2018,0x27, 0x2019,0x27, 0x201C,0x22, 0x201D,0x22, 0x2013,0x2D, 0x2014,0x2D, 0xA0,0x20
          dw 0
units:    db "KMGT"
modkeys:  db 29, 42, 54, 56, 58, 97, 100, 125, 126, 0

section .data
; luoghi della barra laterale: nome, cartella, icona (Home prende $HOME)
places:   dq l_home, s_root, T_DIR
          dq l_root, s_slash, T_DRIVE
          dq l_bin, s_bin, T_DIR
          dq l_tmp, s_tmp, T_DIR
          dq l_mnt, s_mnt, T_DRIVE
          dq l_share, s_share, T_DIR
NPLACES   equ 6

section .bss
alignb 16
out:      resb 8192             ; richieste da spedire
inb:      resb 16384            ; eventi ricevuti
cbuf:     resb 128              ; dati di controllo (descrittori)
mh:       resq 7                ; msghdr
iov:      resq 2
font:     resb 4096
keytab:   resw 512              ; [4 livelli][128 tasti] -> Unicode
cwd:      resb 4096
path:     resb 4096             ; percorso assoluto da aprire / da raggiungere
want:     resb 4096             ; nome da selezionare dopo il caricamento
sbuf:     resb 512              ; costruzione dei testi
msgbuf:   resb 512
inp:      resb 256              ; riga di inserimento
statb:    resb 256
sun:      resb 112              ; sockaddr_un
pfd:      resq 2                ; pollfd: Wayland, apk (bottega)
ts:       resq 2
argv:     resq 16
tokp:     resq 8
tment:    resq 2
gname:    resd 8                ; nomi globali del registro
dbuf:     resb 32768            ; getdents64
p_ents:   resq 1                ; voci e nomi: in una mmap anonima, le pagine
p_names:  resq 1                ; arrivano solo quando si usano (la bss no)
rowdirty: resb MAXROWS
lbear:    resb 256              ; font proporzionale: colonne vuote a sinistra
adv:      resb 256              ; ...e avanzamento di ogni carattere
extbuf:   resb 8
hist:     resb HMAX * 512
alignb 4
segst:    resd MAXSEG           ; pezzi del percorso: inizio, fine, larghezza, x
segen:    resd MAXSEG
segw:     resd MAXSEG
segx:     resd MAXSEG
nseg:     resd 1
segfirst: resd 1
sbw:      resd 1
per:      resd 1                ; voci per riga (griglia) o 1
rowh:     resd 1
cellx0:   resd 1
hpos:     resd 1
hn:       resd 1
nitems:   resd 1                ; voci mostrate (cartella o risultati)
qpos:     resd 1                ; indice: prossima cartella da leggere
filt_done: resd 1               ; indice: voci gia' confrontate con la ricerca
nres:     resd 1
nr:       resd NLIST            ; risultati: programmi, cartelle, file (prima chi comincia cosi')
qlen:     resd 1
pstack:   resd 128
res:      resd NLIST * RMAX
qlow:     resb 256
xpath:    resb 512              ; programma cercato nelle cartelle (nel figlio)
senv:     resq 66               ; ambiente per i figli del servizio
spid:     resd 1                ; la finestra di ricerca aperta dal servizio
apps:     resb MAXAPP * 32      ; +0 nome, +4 comando (in apool), +8 opzioni, +9 disegno, +12 colore,
                                ; +16 icona del catalogo di bottega + 1, +20 icona dei temi + 1
atmp:     resb 32
apool:    resb APOOLSZ
dfile:    resb DFILESZ
abuf:     resb 512
amatch:   resd MAXAPP
apooln:   resd 1
napps:    resd 1
nam:      resd 1                ; applicazioni che corrispondono alla ricerca
eb:       resq 1                ; ninfea: il gap buffer
eg0:      resq 1
eg1:      resq 1
e_line:   resq 1                ; riga del cursore (da 0)
e_nl:     resq 1                ; righe
e_top:    resq 1                ; inizio della prima riga mostrata
e_tl:     resq 1                ; e il suo numero
e_want:   resq 1                ; colonna voluta andando su e giu' (-1 = quella attuale)
e_anchor: resq 1                ; l'altro capo della selezione (-1 = nessuna)
undo_p:   resq 1
undo_n:   resq 1
clip_p:   resq 1
clip_n:   resq 1
o_top:    resq 1
o_line:   resq 1
o_nl:     resq 1
lstart:   resq MAXROWS + 1      ; dove comincia ogni riga dello schermo
send:     resq MAXROWS + 1      ; dove finisce
lnum:     resq MAXROWS + 1      ; il numero della sua riga del file
lfirst:   resb MAXROWS + 1      ; 1 = e' l'inizio di una riga del file
shard:    resb MAXROWS + 1      ; 1 = finisce col "\n" (o col file), 0 = a capo automatico
redo_p:   resq 1
redo_n:   resq 1
hltxt:    resb HLMAX + 16
hlbuf:    resb HLMAX + 16
extl:     resb 16
e_wrap:   resb 1                ; a capo automatico
e_lang:   resb 1
in_redo:  resb 1
fname:    resb 4096
e_left:   resd 1                ; prima colonna mostrata
e_gw:     resd 1
e_cvis:   resd 1
e_crow:   resd 1
e_ccol:   resd 1
o_left:   resd 1
o_segs:   resd 1
o_len:    resq 1
o_mod:    resb 1
o_sel:    resb 1
emode:    resb 1                ; 1 = ninfea
btn_down: resb 1
e_mod:    resb 1
e_ro:     resb 1
e_merge:  resb 1
e_mergd:  resb 1
smode:    resb 1                ; 1 = finestra di ricerca
indexing: resb 1
view:     resb 1                ; 0 griglia, 1 elenco
hist_nav: resb 1
alignb 8
envp:     resq 1
pfdn:     resd 1
pix:      resq 1
rep_at:   resq 1
click_at: resq 1
outn:     resd 1
msg0:     resd 1
have:     resd 1
wlfd:     resd 1
winw:     resd 1
winh:     resd 1
pend_w:   resd 1
pend_h:   resd 1
bufid:    resd 1
clipx:    resd 1
nent:     resd 1
namen:    resd 1
nhid:     resd 1
sel:      resd 1
top:      resd 1
mode:     resd 1
inpn:     resd 1
sbn:      resd 1
msgn:     resd 1
msgcol:   resd 1
cwdn:     resd 1
mods:     resd 1
locked:   resd 1
rep_key:  resd 1
rep_rate: resd 1
rep_delay: resd 1
ptr_x:    resd 1
ptr_y:    resd 1
click_row: resd 1
dirt:     resd 1
hdr_from: resd 1                ; primo carattere del percorso mostrato
configured: resb 1
waiting:  resb 1
running:  resb 1
synced:   resb 1
hidden:   resb 1
focused:  resb 1

section .text
global _start

; ---------------------------------------------------------------- piccole utilita'
; strlen: rdi = stringa -> rax
strlen:
    mov rax, rdi
.l: cmp byte [rax], 0
    je .e
    inc rax
    jmp .l
.e: sub rax, rdi
    ret

; strcmp: rdi, rsi -> eax = 0 se uguali (zf)
strcmp:
.l: mov al, [rdi]
    cmp al, [rsi]
    jne .ne
    inc rdi
    inc rsi
    test al, al
    jnz .l
    xor eax, eax
    ret
.ne: mov eax, 1
    test eax, eax
    ret

; getenv: rdi = "NOME=" -> rax = valore o 0
getenv:
    push rbx
    push r12
    mov r12, rdi
    mov rbx, [envp]
.l: mov rsi, [rbx]
    test rsi, rsi
    jz .no
    add rbx, 8
    mov rdi, r12
.c: mov al, [rdi]
    test al, al
    jz .yes
    cmp al, [rsi]
    jne .l
    inc rdi
    inc rsi
    jmp .c
.yes: mov rax, rsi
    jmp .r
.no: xor eax, eax
.r: pop r12
    pop rbx
    ret

now_ms:
    mov eax, 228                ; clock_gettime(CLOCK_MONOTONIC)
    mov edi, 1
    lea rsi, [ts]
    syscall
    imul rax, [ts], 1000
    mov rcx, [ts + 8]
    imul rcx, rcx, 4295         ; ~ / 1000000 (moltiplica e sposta)
    shr rcx, 32
    add rax, rcx
    ret

; ---------------------------------------------------------------- testi (sbuf)
sb_reset:
    mov dword [sbn], 0
    ret
; sb_mem: rsi = byte, ecx = quanti
sb_mem:
    mov eax, [sbn]
    lea edx, [rax + rcx]
    cmp edx, 500
    jbe .ok
    mov ecx, 500
    sub ecx, eax
    mov edx, 500
.ok: lea rdi, [sbuf]
    add rdi, rax
    mov [sbn], edx
    rep movsb
    mov byte [rdi], 0
    ret
sb_str:                         ; rsi = stringa con zero
    mov rdi, rsi
    call strlen
    mov ecx, eax
    jmp sb_mem
sb_num:                         ; rax = numero
    lea rsi, [tment + 15]
    mov ecx, 10
.l: xor edx, edx
    div rcx
    add dl, '0'
    dec rsi
    mov [rsi], dl
    test rax, rax
    jnz .l
    lea rcx, [tment + 15]
    sub rcx, rsi
    jmp sb_mem
; sb_size: rax = byte -> "123 B", "1,5 K", "120 M"
sb_size:
    push rbx
    cmp rax, 1024
    jae .big
    call sb_num
    lea rsi, [.b]
    mov ecx, 2
    call sb_mem
    pop rbx
    ret
.big: xor ebx, ebx              ; unita': K
.u: cmp rax, 1024 * 1024
    jb .f
    cmp ebx, 3
    jae .f
    shr rax, 10
    inc ebx
    jmp .u
.f: imul rax, rax, 10           ; decimi di unita'
    shr rax, 10
    xor edx, edx
    mov ecx, 10
    div rcx                     ; rax = intera, rdx = decimi
    push rdx
    push rax
    call sb_num
    pop rax
    pop rdx
    cmp rax, 100
    jae .nd
    lea rsi, [sbuf]
    mov ecx, [sbn]
    mov byte [rsi + rcx], ','
    add dl, '0'
    mov [rsi + rcx + 1], dl
    add dword [sbn], 2
.nd: lea rsi, [sbuf]
    mov ecx, [sbn]
    mov byte [rsi + rcx], ' '
    lea rax, [units]
    mov al, [rax + rbx]
    mov [rsi + rcx + 1], al
    add dword [sbn], 2
    pop rbx
    ret
.b: db " B"

; sb_err: rsi = prefisso, eax = -errno -> messaggio d'errore in rosso
sb_err:
    push rbx
    mov ebx, eax
    neg ebx
    call sb_reset
    call sb_str
    lea rsi, [s_errno]
    call sb_str
    lea rsi, [errtab]
.t: movzx eax, byte [rsi]
    test eax, eax
    jz .num
    inc rsi
    cmp eax, ebx
    je .txt
.s: lodsb
    test al, al
    jnz .s
    jmp .t
.txt: sub dword [sbn], 7        ; via "errore ": resta ": " + spiegazione
    call sb_str
    jmp .done
.num: mov eax, ebx
    call sb_num
.done: mov dword [msgcol], C_ERR
    pop rbx
    jmp set_msg
; set_msg: sbuf diventa il messaggio della barra di stato
set_msg:
    mov ecx, [sbn]
    mov [msgn], ecx
    lea rsi, [sbuf]
    lea rdi, [msgbuf]
    rep movsb
    or dword [dirt], D_FTR
    ret

; ---------------------------------------------------------------- Wayland: richieste
; w_req: edi = oggetto, esi = richiesta
w_req:
    mov eax, [outn]
    cmp eax, 7000
    jb .ok
    push rdi
    push rsi
    mov edi, -1
    call flush
    pop rsi
    pop rdi
    xor eax, eax
.ok: mov [msg0], eax
    lea rdx, [out]
    mov [rdx + rax], edi
    mov [rdx + rax + 4], esi
    add eax, 8
    mov [outn], eax
    ret
w_put:                          ; edi = parola
    mov eax, [outn]
    lea rdx, [out]
    mov [rdx + rax], edi
    add eax, 4
    mov [outn], eax
    ret
w_str:                          ; rsi = stringa con zero
    mov rdi, rsi
    call strlen
    lea ecx, [rax + 1]
    mov edi, ecx
    call w_put
    mov eax, [outn]
    lea rdi, [out]
    add rdi, rax
    lea edx, [rcx + 3]
    and edx, -4
    add [outn], edx
    mov dword [rdi + rdx - 4], 0
    rep movsb
    ret
w_end:
    mov eax, [outn]
    mov ecx, [msg0]
    sub eax, ecx
    shl eax, 16
    lea rdx, [out]
    or [rdx + rcx + 4], eax
    ret

; flush: edi = descrittore da passare (-1 nessuno)
flush:
    mov eax, [outn]
    test eax, eax
    jz .r
    lea rsi, [mh]
    xor ecx, ecx
    mov [rsi], rcx
    mov [rsi + 8], rcx
    lea rdx, [iov]
    mov [rsi + 16], rdx
    mov qword [rsi + 24], 1
    mov [rsi + 32], rcx
    mov [rsi + 40], rcx
    mov [rsi + 48], rcx
    lea rcx, [out]
    mov [rdx], rcx
    mov [rdx + 8], rax
    test edi, edi
    js .send
    lea rdx, [cbuf]
    mov qword [rdx], 20         ; CMSG_LEN(4)
    mov dword [rdx + 8], 1      ; SOL_SOCKET
    mov dword [rdx + 12], 1     ; SCM_RIGHTS
    mov [rdx + 16], edi
    mov [rsi + 32], rdx
    mov qword [rsi + 40], 24
.send: mov edi, [wlfd]
    mov edx, 0x4000             ; MSG_NOSIGNAL
    mov eax, 46                 ; sendmsg
    syscall
    test rax, rax
    js die
    mov dword [outn], 0
.r: ret

die:
    mov edi, 1
    mov eax, 231
    syscall

; ---------------------------------------------------------------- Wayland: eventi
; wl_read: -> eax = 0 se il compositore ha chiuso
wl_read:
    push rbx
    push r12
    push r13
    lea rsi, [mh]
    xor ecx, ecx
    mov [rsi], rcx
    mov [rsi + 8], rcx
    lea rdx, [iov]
    mov [rsi + 16], rdx
    mov qword [rsi + 24], 1
    lea rax, [cbuf]
    mov [rsi + 32], rax
    mov qword [rsi + 40], 128
    mov [rsi + 48], rcx
    mov qword [cbuf], 0         ; nessun descrittore finche' il kernel non li scrive
    mov eax, [have]
    lea rcx, [inb]
    add rcx, rax
    mov [rdx], rcx
    mov ecx, 16384
    sub ecx, eax
    mov [rdx + 8], rcx
    mov edi, [wlfd]
    xor edx, edx
    mov eax, 47                 ; recvmsg
    syscall
    test rax, rax
    jle .zero
    add [have], eax
    ; i descrittori ricevuti (la mappa xkb) non servono: si chiudono
    lea rbx, [cbuf]
    mov r12, [mh + 40]
    add r12, rbx
.cm: lea rax, [rbx + 16]
    cmp rax, r12
    ja .ev
    mov r13, [rbx]
    cmp r13, 16
    jb .ev
    cmp dword [rbx + 12], 1
    jne .nx
    push rbx
    lea rax, [rbx + r13]
    push rax
    add rbx, 16
.cl: lea rax, [rbx + 4]
    cmp rax, [rsp]
    ja .cld
    mov edi, [rbx]
    mov eax, 3
    syscall
    add rbx, 4
    jmp .cl
.cld: pop rax
    pop rbx
.nx: add r13, 7
    and r13, -8
    add rbx, r13
    jmp .cm
.ev: xor ebx, ebx               ; posizione nel buffer
.m: mov eax, [have]
    sub eax, ebx
    cmp eax, 8
    jb .mv
    lea rsi, [inb]
    movzx r12d, word [rsi + rbx + 6]
    cmp r12d, 8
    jb .mv
    cmp eax, r12d
    jb .mv
    mov edi, [rsi + rbx]
    movzx eax, word [rsi + rbx + 4]
    lea rdx, [rsi + rbx + 8]
    mov esi, eax
    call handle
    add ebx, r12d
    jmp .m
.mv: mov ecx, [have]            ; il resto va all'inizio
    sub ecx, ebx
    mov [have], ecx
    lea rdi, [inb]
    lea rsi, [rdi + rbx]
    rep movsb
    mov eax, 1
    jmp .r
.zero: xor eax, eax
.r: pop r13
    pop r12
    pop rbx
    ret

; handle: edi = oggetto, esi = evento, rdx = argomenti
handle:
    push rbx
    mov rbx, rdx
    cmp edi, REGISTRY
    je .reg
    cmp edi, DISPLAY
    je .disp
    cmp edi, POINTER
    je .ptr
    cmp edi, KEYBOARD
    je .kbd
    cmp edi, FRAME
    je .frame
    cmp edi, XDG
    je .xdg
    cmp edi, TOP
    je .top
    cmp edi, WM
    je .wm
    cmp edi, SYNC
    je .sync
.r: pop rbx
    ret
.disp: test esi, esi            ; errore del protocollo: fine
    jnz .r
    jmp die
.sync: mov byte [synced], 1
    jmp .r
.frame: mov byte [waiting], 0
    jmp .r
.wm: test esi, esi              ; ping -> pong
    jnz .r
    mov edi, WM
    mov esi, 3
    call w_req
    mov edi, [rbx]
    call w_put
    call w_end
    jmp .r
.xdg: test esi, esi             ; configure: si conferma e si applica
    jnz .r
    mov edi, XDG
    mov esi, 4
    call w_req
    mov edi, [rbx]
    call w_put
    call w_end
    call apply_size
    mov byte [configured], 1
    jmp .r
.top: cmp esi, 1
    je .close
    test esi, esi
    jnz .r
    mov eax, [rbx]
    mov [pend_w], eax
    mov eax, [rbx + 4]
    mov [pend_h], eax
    jmp .r
.close: cmp byte [emode], 0      ; ninfea con modifiche: prima si chiede
    je .cl0
    cmp byte [e_mod], 0
    je .cl0
    mov dword [mode], E_QUIT
    or dword [dirt], D_FTR
    jmp .r
.cl0: mov byte [running], 0
    jmp .r
.reg: test esi, esi
    jnz .r
    lea rdi, [rbx + 8]
    lea rsi, [s_comp]
    mov ecx, COMPOSITOR
    call .chk
    lea rsi, [s_shm]
    mov ecx, SHM
    call .chk
    lea rsi, [s_wm]
    mov ecx, WM
    call .chk
    lea rsi, [s_seat]
    mov ecx, SEAT
    call .chk
    jmp .r
.chk: push rdi
    push rcx
    call strcmp
    pop rcx
    pop rdi
    jnz .chkr
    mov eax, [rbx]
    lea rdx, [gname]
    mov [rdx + rcx * 4], eax
.chkr: ret
.ptr: cmp esi, 2
    je .motion
    test esi, esi
    je .enter
    cmp esi, 3
    je .button
    cmp esi, 4
    je .axis
    jmp .r
.enter: mov eax, [rbx + 8]
    sar eax, 8
    mov [ptr_x], eax
    mov eax, [rbx + 12]
    sar eax, 8
    mov [ptr_y], eax
    jmp .r
.motion: mov eax, [rbx + 4]
    sar eax, 8
    mov [ptr_x], eax
    mov eax, [rbx + 8]
    sar eax, 8
    mov [ptr_y], eax
    cmp byte [btn_down], 0      ; trascinando nell'editor: selezione
    je .r
    cmp byte [emode], 0
    je .r
    call e_drag
    jmp .r
.button: cmp dword [rbx + 8], 0x110     ; BTN_LEFT
    jne .r
    cmp dword [rbx + 12], 1
    je .press
    mov byte [btn_down], 0
    cmp byte [emode], 0
    je .r
    call e_release
    jmp .r
.press: call click
    jmp .r
.axis: cmp dword [rbx + 4], 0           ; solo verticale
    jne .r
    mov eax, [rbx + 8]
    cdq
    mov ecx, 10 << 8
    idiv ecx
    test eax, eax
    jnz .ax
    mov eax, 1
    cmp dword [rbx + 8], 0
    jg .ax
    jl .neg
    jmp .r
.neg: neg eax
.ax: mov edi, eax              ; griglia: una fila per scatto; elenco: tre righe
    cmp byte [view], 0
    je .ax1
    imul edi, eax, 3
.ax1: cmp byte [emode], 0
    je .ax2
    call e_scroll
    jmp .r
.ax2: call scroll_by
    jmp .r
.kbd: cmp esi, 3
    je .key
    cmp esi, 4
    je .mods
    test esi, esi
    jz .keymap
    cmp esi, 1
    je .focus
    cmp esi, 2
    je .unfocus
    cmp esi, 5
    je .rep
    jmp .r
.keymap: call load_keymap
    jmp .r
.focus: mov byte [focused], 1
    call mark_sel
    jmp .r
.unfocus: mov byte [focused], 0
    mov dword [rep_key], 0
    call mark_sel
    jmp .r
.mods: mov eax, [rbx + 4]
    mov [mods], eax
    mov eax, [rbx + 12]
    mov [locked], eax
    jmp .r
.rep: mov eax, [rbx]
    test eax, eax
    jnz .rr
    mov eax, 25
.rr: mov [rep_rate], eax
    mov eax, [rbx + 4]
    mov [rep_delay], eax
    jmp .r
.key: mov edi, [rbx + 8]
    cmp dword [rbx + 12], 0
    je .up
    push rdi
    call key_press
    pop rdi
    call repeatable
    jz .r
    mov [rep_key], edi
    call now_ms
    mov ecx, [rep_delay]
    add rax, rcx
    mov [rep_at], rax
    jmp .r
.up: cmp [rep_key], edi
    jne .r
    mov dword [rep_key], 0
    jmp .r

; repeatable: edi = tasto -> zf = 0 se si ripete tenendolo premuto
repeatable:
    cmp byte [emode], 0         ; nell'editor si ripete anche Invio e Canc
    je .fm
    cmp edi, 1
    je .no
    cmp edi, 59
    jb .yes
    cmp edi, 68
    jbe .no
    jmp .yes
.fm: cmp edi, 28                 ; Invio
    je .no
    cmp edi, 96
    je .no
    cmp edi, 111                ; Canc
    je .no
    cmp edi, 1                  ; Esc
    je .no
    cmp edi, 59                 ; F1..F10
    jb .yes
    cmp edi, 68
    jbe .no
.yes: or edi, edi               ; edi != 0: zf = 0
    ret
.no: xor eax, eax
    ret

load_keymap:
    mov eax, 2
    lea rdi, [s_keymap]
    xor esi, esi
    syscall
    test eax, eax
    js .r
    push rax
    mov edi, eax
    lea rsi, [keytab]
    mov edx, 1024
    xor eax, eax
    syscall
    pop rdi
    mov eax, 3
    syscall
.r: ret

; ---------------------------------------------------------------- dimensioni e buffer
apply_size:
    mov eax, [pend_w]
    mov ecx, [pend_h]
    test eax, eax
    jle .keep
    test ecx, ecx
    jle .keep
    cmp eax, 240
    jge .a
    mov eax, 240
.a: cmp eax, W_MAX
    jle .b
    mov eax, W_MAX
.b: cmp ecx, 120
    jge .c
    mov ecx, 120
.c: cmp ecx, H_MAX
    jle .d
    mov ecx, H_MAX
.d: cmp eax, [winw]
    jne .new
    cmp ecx, [winh]
    jne .new
.keep: cmp dword [bufid], 0
    jne .r
    mov eax, [winw]
    mov ecx, [winh]
.new: mov [winw], eax
    mov [winh], ecx
    mov eax, [bufid]
    test eax, eax
    jz .mk
    mov edi, eax                ; wl_buffer.destroy
    xor esi, esi
    call w_req
    call w_end
    inc dword [bufid]
    jmp .mk2
.mk: mov dword [bufid], BUF0
.mk2: mov edi, POOL             ; wl_shm_pool.create_buffer
    xor esi, esi
    call w_req
    mov edi, [bufid]
    call w_put
    xor edi, edi
    call w_put
    mov edi, [winw]
    call w_put
    mov edi, [winh]
    call w_put
    mov edi, [winw]
    shl edi, 2
    call w_put
    mov edi, 1                  ; XRGB8888
    call w_put
    call w_end
    mov eax, [winw]
    mov [clipx], eax
    call layout
    call fix_top
    or dword [dirt], D_HDR | D_FTR | D_ALL
.r: ret

; ---------------------------------------------------------------- disegno
; fill: edi = x, esi = y, edx = larghezza, ecx = altezza, r8d = colore
fill:
    test edi, edi
    jns .x0
    add edx, edi
    xor edi, edi
.x0: test esi, esi
    jns .y0
    add ecx, esi
    xor esi, esi
.y0: mov eax, [winw]
    sub eax, edi
    cmp edx, eax
    jle .w
    mov edx, eax
.w: mov eax, [winh]
    sub eax, esi
    cmp ecx, eax
    jle .h
    mov ecx, eax
.h: test edx, edx
    jle .r
    test ecx, ecx
    jle .r
    mov r9d, ecx
    imul esi, [winw]
    add esi, edi
    mov r10, [pix]
    lea r10, [r10 + rsi * 4]
    mov r11d, [winw]
    shl r11, 2
    mov eax, r8d
.l: mov rdi, r10
    mov ecx, edx
    rep stosd
    add r10, r11
    dec r9d
    jnz .l
.r: ret

; glyph: edi = x, esi = y, edx = carattere, ecx = colore (solo i punti accesi)
glyph:
    test edi, edi
    js .r
    test esi, esi
    js .r
    lea eax, [rdi + 8]
    cmp eax, [winw]
    jg .r
    lea eax, [rsi + 16]
    cmp eax, [winh]
    jg .r
    movzx edx, dl
    shl edx, 4
    lea r8, [font]
    add r8, rdx
    imul esi, [winw]
    add esi, edi
    mov r9, [pix]
    lea r9, [r9 + rsi * 4]
    mov r10d, [winw]
    shl r10, 2
    mov r11d, 16
.row: movzx eax, byte [r8]
    inc r8
    test eax, eax
    jz .nx
%assign b 0
%rep 8
    mov edx, [r9 + b * 4]       ; senza salti: legge, sceglie, scrive
    test al, 0x80 >> b
    cmovnz edx, ecx
    mov [r9 + b * 4], edx
%assign b b + 1
%endrep
.nx: add r9, r10
    dec r11d
    jnz .row
.r: ret

; font_adv_init: da ogni glifo 8x16 il margine sinistro e l'avanzamento (come girino)
font_adv_init:
    xor ecx, ecx
.c: cmp ecx, 256
    jae .d
    lea rsi, [font]
    mov edx, ecx
    shl edx, 4
    add rsi, rdx
    xor eax, eax
    xor edx, edx
.o: or al, [rsi + rdx]
    inc edx
    cmp edx, 16
    jb .o
    lea rsi, [lbear]
    lea rdi, [adv]
    test al, al
    jz .blank
    bsr edx, eax
    neg edx
    add edx, 7
    mov [rsi + rcx], dl
    bsf eax, eax
    neg eax
    add eax, 7
    sub eax, edx
    add eax, 2
    cmp eax, 3
    jae .s
    mov eax, 3
    jmp .s
.blank: mov byte [rsi + rcx], 0
    mov eax, 4
.s: mov [rdi + rcx], al
    inc ecx
    jmp .c
.d: ret

; next_ch: rbx = testo UTF-8, r14 = fine -> eax = carattere del font, rbx avanzato
next_ch:
    movzx eax, byte [rbx]
    inc rbx
    cmp eax, 0x80
    jb .r
    cmp eax, 0xC0
    jb .bad
    mov edx, eax
    mov ecx, 1
    and edx, 31
    cmp eax, 0xE0
    jb .c
    mov ecx, 2
    and edx, 15
    cmp eax, 0xF0
    jb .c
    mov ecx, 3
    and edx, 7
.c: cmp rbx, r14
    jae .bad
    movzx eax, byte [rbx]
    mov esi, eax
    and esi, 0xC0
    cmp esi, 0x80
    jne .bad
    inc rbx
    shl edx, 6
    and eax, 63
    or edx, eax
    dec ecx
    jnz .c
    lea rsi, [umap]             ; codice Unicode -> font
.u: movzx eax, word [rsi]
    test eax, eax
    jz .bad
    add rsi, 4
    cmp eax, edx
    jne .u
    movzx eax, word [rsi - 2]
.r: ret
.bad: mov eax, '?'
    ret

; tw: rdx = byte, ecx = quanti -> eax = larghezza in punti
tw:
    push rbx
    push r14
    push r15
    mov rbx, rdx
    lea r14, [rdx + rcx]
    xor r15d, r15d
.l: cmp rbx, r14
    jae .d
    call next_ch
    lea rdx, [adv]
    movzx eax, byte [rdx + rax]
    add r15d, eax
    jmp .l
.d: mov eax, r15d
    pop r15
    pop r14
    pop rbx
    ret

; text: edi = x, esi = y, rdx = byte (UTF-8), ecx = quanti, r8d = colore
;       -> eax = x dopo l'ultimo carattere (si ferma a clipx)
text:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13d, esi
    mov rbx, rdx
    lea r14, [rdx + rcx]
    mov r15d, r8d
.l: cmp rbx, r14
    jae .done
    call next_ch
    lea rcx, [adv]
    movzx ebp, byte [rcx + rax]
    lea esi, [r12 + rbp]
    cmp esi, [clipx]
    jg .done
    lea rcx, [lbear]
    movzx edi, byte [rcx + rax]
    neg edi
    add edi, r12d
    mov esi, r13d
    mov edx, eax
    mov ecx, r15d
    call glyph
    add r12d, ebp
    jmp .l
.done: mov eax, r12d
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; textz: edi = x, esi = y, rdx = stringa con zero, r8d = colore
textz:
    push rdi
    mov rdi, rdx
    call strlen
    mov ecx, eax
    pop rdi
    jmp text

; draw_fit: come text, ma al massimo r9d punti (se non ci sta: taglio e "...");
;           r10d = 1 per centrare nello spazio -> eax = x finale
draw_fit:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    mov r12d, edi
    mov r13d, esi
    mov rbx, rdx
    mov r14d, ecx
    mov r15d, r8d
    mov ebp, r9d
    mov [rsp], r10d
    mov dword [rsp + 4], 0
    call tw
    cmp eax, ebp
    jle .ok
    lea rcx, [adv]
    movzx eax, byte [rcx + '.']
    imul eax, eax, 3
    mov [rsp + 8], eax          ; larghezza di "..."
    mov ecx, ebp
    sub ecx, eax
    mov [rsp + 12], ecx         ; spazio per il testo
    mov [rsp + 16], rbx
    add r14, rbx                ; fine
    xor edi, edi
.c: cmp rbx, r14
    jae .cut
    mov r8, rbx
    call next_ch
    lea rcx, [adv]
    movzx eax, byte [rcx + rax]
    add eax, edi
    cmp eax, [rsp + 12]
    jg .back
    mov edi, eax
    jmp .c
.back: mov rbx, r8
.cut: mov rax, [rsp + 16]
    mov r14, rbx
    sub r14, rax                ; byte che restano
    mov rbx, rax
    add edi, [rsp + 8]
    mov eax, edi
    mov dword [rsp + 4], 1
.ok: cmp dword [rsp], 0
    je .draw
    mov ecx, ebp
    sub ecx, eax
    sar ecx, 1
    add r12d, ecx
.draw: mov edi, r12d
    mov esi, r13d
    mov rdx, rbx
    mov ecx, r14d
    mov r8d, r15d
    call text
    cmp dword [rsp + 4], 0
    je .r
    mov edi, eax
    mov esi, r13d
    lea rdx, [dots3]
    mov ecx, 3
    mov r8d, r15d
    call text
.r: add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ---------------------------------------------------------------- impaginazione
; layout: barra laterale, voci per riga e altezza delle righe secondo vista e finestra
layout:
    xor eax, eax
    cmp byte [kmode], 0
    jne k_layout
.nk: cmp byte [emode], 0
    je .ne
    mov [sbw], eax
    mov dword [per], 1
    mov dword [rowh], LINEH
    ret
.ne: cmp byte [smode], 0
    je .fm
    mov [sbw], eax
    mov byte [view], 0          ; campo vuoto: la griglia delle applicazioni
    cmp dword [inpn], 0
    je .s
    mov byte [view], 1
    mov dword [per], 1
    mov dword [rowh], RROWH
    ret
.fm:
    cmp dword [winw], 480
    jl .s
    mov eax, SBW
.s: mov [sbw], eax
    cmp byte [view], 0
    jne .list
    mov ecx, [winw]
    sub ecx, eax
    sub ecx, 8
    mov eax, ecx
    xor edx, edx
    mov esi, CELLW
    div esi
    cmp eax, 1
    jge .p
    mov eax, 1
    xor edx, edx
.p: mov [per], eax
    shr edx, 1
    add edx, [sbw]
    add edx, 4
    mov [cellx0], edx
    mov dword [rowh], CELLH
    cmp byte [smode], 0
    je .gr
    mov dword [rowh], ACELLH
.gr: ret
.list: mov dword [per], 1
    mov dword [rowh], ROWH
    ret

rows_full:                      ; -> eax = righe intere visibili
    mov eax, [winh]
    sub eax, HB + FTR
    xor edx, edx
    div dword [rowh]
    cmp eax, 1
    jge .a
    mov eax, 1
.a: cmp eax, MAXROWS
    jle .r
    mov eax, MAXROWS
.r: ret

rows_draw:                      ; -> eax = righe da disegnare (anche l'ultima a meta')
    mov eax, [winh]
    sub eax, HB + FTR
    add eax, [rowh]
    dec eax
    xor edx, edx
    div dword [rowh]
    cmp eax, MAXROWS
    jle .r
    mov eax, MAXROWS
.r: ret

nrows:                          ; -> eax = righe di voci
    mov eax, [nitems]
    add eax, [per]
    dec eax
    xor edx, edx
    div dword [per]
    ret

; ---------------------------------------------------------------- icone (solo rettangoli pieni)
%macro FILL 5
    mov edi, %1
    mov esi, %2
    mov edx, %3
    mov ecx, %4
    mov r8d, %5
    call fill
%endmacro

; icon_small: edi = x, esi = y della riga, edx = tipo
icon_small:
    push rbx
    push r12
    push r13
    mov r12d, edi
    mov r13d, esi
    mov ebx, edx
    mov eax, ebx
    and eax, 15
    cmp eax, T_DIR
    je .dir
    cmp eax, T_DRIVE
    je .drive
    lea eax, [r13 + 2]
    FILL r12d, eax, 12, 16, 0x88929C
    mov eax, ebx
    and eax, 15
    mov r8d, 0xFFFFFF
    cmp eax, T_EXEC
    jne .w
    mov r8d, 0x7DCB82
.w: lea edi, [r12 + 1]
    lea esi, [r13 + 3]
    mov edx, 10
    mov ecx, 14
    call fill
    jmp .link
.dir: lea eax, [r13 + 4]
    FILL r12d, eax, 7, 3, 0xD39A22
    lea eax, [r13 + 6]
    FILL r12d, eax, 17, 11, 0xD39A22
    lea eax, [r12 + 1]
    lea ecx, [r13 + 8]
    FILL eax, ecx, 15, 8, 0xF2C75C
    jmp .link
.drive: lea eax, [r13 + 6]
    FILL r12d, eax, 17, 10, 0x6E7880
    lea eax, [r12 + 1]
    lea ecx, [r13 + 7]
    FILL eax, ecx, 15, 8, 0xC8CED3
    lea eax, [r12 + 11]
    lea ecx, [r13 + 12]
    FILL eax, ecx, 3, 2, C_SEL
.link: test bl, T_LINK
    jz .r
    lea eax, [r12 + 9]
    lea ecx, [r13 + 12]
    FILL eax, ecx, 6, 6, 0x00838F
.r: pop r13
    pop r12
    pop rbx
    ret

; ent_ext: rbx = voce -> eax = lunghezza dell'estensione (0 se manca o e' piu' lunga di 4),
;          extbuf = estensione in maiuscolo, edx = 1 pagina, 2 immagine, 0 altro
ent_ext:
    mov esi, [rbx]
    mov rcx, [p_names]
    add rsi, rcx
    movzx ecx, word [rbx + 4]
    lea rdi, [rsi + rcx]
    mov r8, rdi
.f: dec rdi
    cmp rdi, rsi
    jbe .none                   ; niente punto, o solo all'inizio (.nascosto)
    cmp byte [rdi], '.'
    jne .f
    inc rdi
    mov rcx, r8
    sub rcx, rdi
    jz .none
    cmp rcx, 4
    ja .none
    mov eax, ecx                ; dall'ultimo carattere al primo
    xor r9d, r9d                ; in minuscolo, impacchettata in una parola
.c: dec eax
    js .k
    movzx edx, byte [rdi + rax]
    mov r10d, edx
    lea r11d, [rdx - 'A']
    cmp r11d, 26
    jae .l1
    or r10d, 32
.l1: lea r11d, [rdx - 'a']
    cmp r11d, 26
    jae .u1
    sub edx, 32
.u1: lea r11, [extbuf]
    mov [r11 + rax], dl
    shl r9d, 8
    or r9d, r10d
    jmp .c
.k: xor edx, edx
    lea rsi, [extkind]
.t: mov r10d, [rsi]
    test r10d, r10d
    jz .d
    add rsi, 8
    cmp r10d, r9d
    jne .t
    mov edx, [rsi - 4]
.d: mov eax, ecx
    ret
.none: xor eax, eax
    xor edx, edx
    ret

; icon_big: edi = x, esi = y, rdx = voce (48 x 48)
icon_big:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13d, esi
    mov rbx, rdx
    movzx eax, byte [rbx + 6]
    and eax, 15
    cmp eax, T_DIR
    jne .file
    lea eax, [r12 + 3]
    lea ecx, [r13 + 6]
    FILL eax, ecx, 18, 6, 0xD39A22
    lea eax, [r12 + 3]
    lea ecx, [r13 + 10]
    FILL eax, ecx, 42, 32, 0xD39A22
    lea eax, [r12 + 3]
    lea ecx, [r13 + 16]
    FILL eax, ecx, 42, 26, 0xF2C75C
    lea eax, [r12 + 3]
    lea ecx, [r13 + 16]
    FILL eax, ecx, 42, 2, 0xF8DC8E
    jmp .link
.file: lea eax, [r12 + 9]
    lea ecx, [r13 + 2]
    FILL eax, ecx, 30, 44, 0x88929C
    lea eax, [r12 + 10]
    lea ecx, [r13 + 3]
    FILL eax, ecx, 28, 42, 0xFFFFFF
    lea eax, [r12 + 30]
    lea ecx, [r13 + 3]
    FILL eax, ecx, 8, 8, 0xD5DAE0
%assign k 0
%rep 3
    lea eax, [r12 + 14]
    lea ecx, [r13 + 14 + k * 5]
    FILL eax, ecx, 20, 2, 0xD0D6DB
%assign k k + 1
%endrep
    ; una fascia colorata col tipo: pagina, immagine, eseguibile, altro
    call ent_ext
    mov r15d, eax
    mov r14d, 0x6E7880
    cmp edx, 1
    jne .i
    mov r14d, 0xE66100
.i: cmp edx, 2
    jne .i3
    mov r14d, 0x9141AC
.i3: cmp edx, 3
    jne .x
    mov r14d, 0x1C71D8
.x: movzx ecx, byte [rbx + 6]
    and ecx, 15
    cmp ecx, T_EXEC
    jne .b
    mov r14d, 0x2E8B3E
    jmp .band
.b: test r15d, r15d
    jz .link
.band: lea eax, [r12 + 5]      ; un'etichetta un po' piu' larga del foglio
    lea ecx, [r13 + 28]
    FILL eax, ecx, 38, 16, r14d
    test r15d, r15d
    jz .play
    lea edi, [r12 + 5]
    lea esi, [r13 + 28]
    lea rdx, [extbuf]
    mov ecx, r15d
    mov r8d, 0xFFFFFF
    mov r9d, 38
    mov r10d, 1
    call draw_fit
    jmp .link
.play: lea edi, [r12 + 20]      ; eseguibile senza estensione: un triangolo
    lea esi, [r13 + 28]
    mov edx, 0x10
    mov ecx, 0xFFFFFF
    call glyph
.link: test byte [rbx + 6], T_LINK
    jz .r
    lea eax, [r12 + 34]
    lea ecx, [r13 + 34]
    FILL eax, ecx, 10, 10, 0xFFFFFF
    lea eax, [r12 + 35]
    lea ecx, [r13 + 35]
    FILL eax, ecx, 8, 8, 0x00838F
.r: pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ---------------------------------------------------------------- disegno delle parti
; draw_header: indietro, avanti, il percorso a pezzi cliccabili, la vista
draw_header:
    cmp byte [kmode], 0
    jne k_header
    cmp byte [emode], 0
    jne e_header
    cmp byte [smode], 0
    jne s_header
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov eax, [winw]
    FILL 0, 0, eax, HB, C_HDR
    mov eax, [winw]
    FILL 0, HB - 1, eax, 1, 0x245733
    mov ebx, C_DIS              ; indietro
    cmp dword [hpos], 0
    je .b1
    FILL 8, 6, 28, 28, C_BTN
    mov ebx, 0xFFFFFF
.b1: mov edi, 18
    mov esi, 12
    mov edx, 0x11
    mov ecx, ebx
    call glyph
    mov ebx, C_DIS              ; avanti
    mov eax, [hpos]
    inc eax
    cmp eax, [hn]
    jae .b2
    FILL 40, 6, 28, 28, C_BTN
    mov ebx, 0xFFFFFF
.b2: mov edi, 50
    mov esi, 12
    mov edx, 0x10
    mov ecx, ebx
    call glyph
    ; la vista: il bottone mostra l'altra
    mov r12d, [winw]
    sub r12d, 36
    FILL r12d, 6, 28, 28, C_BTN
    add r12d, 7
    cmp byte [view], 0
    jne .sq
%assign k 0
%rep 3
    FILL r12d, 13 + k * 6, 14, 3, 0xFFFFFF
%assign k k + 1
%endrep
    jmp .segs
.sq: FILL r12d, 13, 6, 6, 0xFFFFFF
    lea eax, [r12 + 8]
    FILL eax, 13, 6, 6, 0xFFFFFF
    FILL r12d, 21, 6, 6, 0xFFFFFF
    lea eax, [r12 + 8]
    FILL eax, 21, 6, 6, 0xFFFFFF
.segs: ; i pezzi: "/" e poi uno per cartella
    lea rbx, [cwd]
    mov dword [segst], 0
    mov dword [segen], 1
    mov r12d, 1                 ; pezzi
    mov eax, 1                  ; posizione
.sp: cmp eax, [cwdn]
    jae .sw
    cmp r12d, MAXSEG
    jae .sw
    lea rcx, [segst]
    mov [rcx + r12 * 4], eax
.sc: cmp eax, [cwdn]
    jae .se
    cmp byte [rbx + rax], '/'
    je .se
    inc eax
    jmp .sc
.se: lea rcx, [segen]
    mov [rcx + r12 * 4], eax
    inc r12d
    inc eax
    jmp .sp
.sw: mov [nseg], r12d
    ; larghezze e totale
    xor r13d, r13d              ; totale
    xor r14d, r14d
.wl: cmp r14d, r12d
    jae .wd
    lea rcx, [segst]
    mov eax, [rcx + r14 * 4]
    lea rdx, [cwd]
    add rdx, rax
    lea rcx, [segen]
    mov ecx, [rcx + r14 * 4]
    sub ecx, eax
    call tw
    add eax, 16
    lea rcx, [segw]
    mov [rcx + r14 * 4], eax
    add r13d, eax
    cmp r14d, 2
    jb .wn
    add r13d, SEPW
.wn: inc r14d
    jmp .wl
.wd: ; se non ci sta si tolgono i primi pezzi (al loro posto "...")
    mov ebp, [winw]
    sub ebp, 48 + 76            ; spazio
    xor r14d, r14d
.dr: cmp r13d, ebp
    jle .dd
    lea eax, [r12 - 1]
    cmp r14d, eax
    jae .dd
    lea rcx, [segw]
    sub r13d, [rcx + r14 * 4]
    test r14d, r14d
    jnz .d1
    add r13d, DOTSW
.d1: cmp r14d, 1
    jb .d2
    sub r13d, SEPW
.d2: inc r14d
    jmp .dr
.dd: mov [segfirst], r14d
    mov r15d, 76                ; x
    test r14d, r14d
    jz .dl
    mov edi, r15d
    mov esi, 12
    lea rdx, [dots3]
    mov ecx, 3
    mov r8d, C_DIS
    call text
    add r15d, DOTSW
.dl: cmp r14d, r12d
    jae .r
    cmp r14d, 2
    jb .ns
    cmp r14d, [segfirst]
    je .ns
    lea edi, [r15 + 4]
    mov esi, 12
    lea rdx, [dots3 + 3]        ; "/"
    mov ecx, 1
    mov r8d, C_DIS
    call text
    add r15d, SEPW
.ns: lea rcx, [segx]
    mov [rcx + r14 * 4], r15d
    lea eax, [r12 - 1]
    cmp r14d, eax
    jne .tx
    lea rcx, [segw]
    mov eax, [rcx + r14 * 4]
    FILL r15d, 6, eax, 28, C_BTN
.tx: mov r9d, [winw]
    sub r9d, 48 + 8
    sub r9d, r15d
    cmp r9d, 8
    jl .r
    lea rcx, [segst]
    mov eax, [rcx + r14 * 4]
    lea rdx, [cwd]
    add rdx, rax
    lea rcx, [segen]
    mov ecx, [rcx + r14 * 4]
    sub ecx, eax
    lea edi, [r15 + 8]
    mov esi, 12
    mov r8d, 0xFFFFFF
    xor r10d, r10d
    call draw_fit
    lea rcx, [segw]
    add r15d, [rcx + r14 * 4]
    inc r14d
    jmp .dl
.r: pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; draw_side: la barra laterale con i luoghi
draw_side:
    cmp byte [kmode], 0
    jne k_side
    cmp dword [sbw], 0
    je .ret
    push rbx
    push r12
    push r13
    mov edx, [sbw]
    dec edx
    mov ecx, [winh]
    sub ecx, HB + FTR
    mov r8d, C_SIDE
    xor edi, edi
    mov esi, HB
    call fill
    mov edi, [sbw]
    dec edi
    mov ecx, [winh]
    sub ecx, HB + FTR
    mov esi, HB
    mov edx, 1
    mov r8d, 0xC8D0CA
    call fill
    xor ebx, ebx
.l: cmp ebx, NPLACES
    jae .hint
    imul r12d, ebx, PLH
    add r12d, HB + 6
    imul eax, ebx, 24
    lea rcx, [places]
    lea rax, [rcx + rax]
    mov rsi, [rax + 8]
    lea rdi, [cwd]
    call strcmp
    mov r13d, C_TEXT
    jnz .ic
    mov edx, [sbw]
    dec edx
    xor edi, edi
    mov esi, r12d
    mov ecx, PLH
    mov r8d, C_SEL
    cmp byte [focused], 0
    jne .f
    mov r8d, C_SELNF
.f: call fill
    mov r13d, 0xFFFFFF
.ic: imul eax, ebx, 24
    lea rcx, [places]
    mov edx, [rcx + rax + 16]
    mov edi, 10
    lea esi, [r12 + 4]
    call icon_small
    imul eax, ebx, 24
    lea rcx, [places]
    mov rdi, [rcx + rax]
    push rdi
    call strlen
    mov ecx, eax
    pop rdx
    mov edi, 34
    lea esi, [r12 + 6]
    mov r8d, r13d
    mov r9d, [sbw]
    sub r9d, 40
    xor r10d, r10d
    call draw_fit
    inc ebx
    jmp .l
.hint: mov esi, [winh]
    sub esi, FTR + 24
    cmp esi, HB + 6 + NPLACES * PLH
    jl .r
    mov edi, 12
    lea rdx, [s_f1]
    mov r8d, C_DIM
    call textz
.r: pop r13
    pop r12
    pop rbx
.ret: ret

; draw_vrow: edi = riga sullo schermo (griglia: una fila di celle)
draw_vrow:
    cmp byte [kmode], 0
    jne k_row
    cmp byte [emode], 0
    jne e_row
    cmp byte [smode], 0
    jne s_row
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov r12d, edi
    imul r13d, edi, 1
    imul r13d, [rowh]
    add r13d, HB
    mov eax, [top]
    add eax, edi
    imul eax, [per]
    mov r14d, eax               ; prima voce della riga
    mov r8d, 0xFFFFFF
    cmp byte [view], 0
    je .bg
    test r14d, 1
    jz .bg
    mov r8d, C_ODD
.bg: mov edi, [sbw]
    mov esi, r13d
    mov edx, [winw]
    sub edx, edi
    mov ecx, [rowh]
    call fill
    cmp byte [view], 0
    jne .list
    xor r15d, r15d
.g: cmp r15d, [per]
    jae .r
    lea ebx, [r14 + r15]
    cmp ebx, [nent]
    jae .r
    mov ebp, ebx
    shl rbp, 4
    mov rax, [p_ents]
    add rbp, rax
    imul eax, r15d, CELLW
    add eax, [cellx0]
    mov [rsp], eax              ; x della cella
    mov dword [rsp + 4], C_TEXT
    cmp ebx, [sel]
    jne .ic
    lea edi, [rax + 2]
    lea esi, [r13 + 2]
    mov edx, CELLW - 4
    mov ecx, CELLH - 4
    mov r8d, C_SEL
    cmp byte [focused], 0
    jne .sf
    mov r8d, C_SELNF
.sf: call fill
    mov dword [rsp + 4], 0xFFFFFF
.ic: mov edi, [rsp]
    add edi, (CELLW - 48) / 2
    lea esi, [r13 + 6]
    mov rdx, rbp
    call icon_big
    mov edi, [rsp]
    add edi, 4
    lea esi, [r13 + 58]
    mov edx, [rbp]
    mov rax, [p_names]
    add rdx, rax
    movzx ecx, word [rbp + 4]
    mov r8d, [rsp + 4]
    mov r9d, CELLW - 8
    mov r10d, 1
    call draw_fit
    inc r15d
    jmp .g
.list: mov ebx, r14d
    cmp ebx, [nent]
    jae .r
    mov ebp, ebx
    shl rbp, 4
    mov rax, [p_ents]
    add rbp, rax
    mov r14d, C_TEXT
    mov r15d, C_DIM
    cmp ebx, [sel]
    jne .li
    mov edi, [sbw]
    mov esi, r13d
    mov edx, [winw]
    sub edx, edi
    mov ecx, ROWH
    mov r8d, C_SEL
    cmp byte [focused], 0
    jne .lf
    mov r8d, C_SELNF
.lf: call fill
    mov r14d, 0xFFFFFF
    mov r15d, 0xD8ECDC
.li: mov edi, [sbw]
    add edi, 8
    mov esi, r13d
    movzx edx, byte [rbp + 6]
    call icon_small
    mov edi, [sbw]
    add edi, NAMEX
    lea esi, [r13 + 2]
    mov edx, [rbp]
    mov rax, [p_names]
    add rdx, rax
    movzx ecx, word [rbp + 4]
    mov r8d, r14d
    mov r9d, [winw]
    sub r9d, edi
    sub r9d, 90
    xor r10d, r10d
    call draw_fit
    movzx eax, byte [rbp + 6]   ; dimensione, a destra (non per le cartelle)
    and eax, 15
    cmp eax, T_DIR
    je .r
    call sb_reset
    mov rax, [rbp + 8]
    call sb_size
    lea rdx, [sbuf]
    mov ecx, [sbn]
    call tw
    mov edi, [winw]
    sub edi, 10
    sub edi, eax
    lea esi, [r13 + 2]
    lea rdx, [sbuf]
    mov ecx, [sbn]
    mov r8d, r15d
    call text
.r: add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

draw_footer:
    cmp byte [kmode], 0
    jne k_footer
    cmp byte [emode], 0
    jne e_footer
    cmp byte [smode], 0
    jne s_footer
    push rbx
    push r12
    mov ebx, [winh]
    sub ebx, FTR
    mov r8d, C_FTR
    mov eax, [mode]
    cmp eax, M_REN
    jb .bg
    cmp eax, M_DEL
    ja .bg
    mov r8d, C_ASK
.bg: xor edi, edi
    mov esi, ebx
    mov edx, [winw]
    mov ecx, FTR
    call fill
    mov eax, [winw]
    FILL 0, ebx, eax, 1, 0xB4C0B7
    add ebx, 4
    call sb_reset
    mov eax, [mode]
    cmp eax, M_REN
    je .ren
    cmp eax, M_MKDIR
    je .mk
    cmp eax, M_DEL
    je .del
    cmp dword [msgn], 0
    jne .msg
    ; a sinistra quante voci; a destra la voce selezionata
    mov eax, [nent]
    push rax
    call sb_num
    pop rax
    lea rsi, [s_elem]
    cmp eax, 1
    jne .pl
    lea rsi, [s_elem1]
.pl: call sb_str
    cmp dword [nhid], 0
    je .st
    lea rsi, [s_hid]
    call sb_str
    mov eax, [nhid]
    call sb_num
.st: mov edi, 8
    mov esi, ebx
    lea rdx, [sbuf]
    mov ecx, [sbn]
    mov r8d, 0x404840
    call text
    cmp dword [mode], M_LIST
    jne .r
    cmp dword [nent], 0
    je .r
    call sb_reset
    call sel_ent
    mov r12, rax
    mov esi, [rax]
    mov rcx, [p_names]
    add rsi, rcx
    movzx ecx, word [rax + 4]
    call sb_mem
    lea rsi, [s_sep]
    call sb_str
    movzx eax, byte [r12 + 6]
    and eax, 15
    cmp eax, T_DIR
    jne .sz
    lea rsi, [s_cart]
    call sb_str
    jmp .sr
.sz: mov rax, [r12 + 8]
    call sb_size
.sr: lea rdx, [sbuf]
    mov ecx, [sbn]
    call tw
    mov r9d, [winw]
    shr r9d, 1
    cmp eax, r9d
    jle .sw
    mov eax, r9d
.sw: mov edi, [winw]
    sub edi, 8
    sub edi, eax
    mov esi, ebx
    lea rdx, [sbuf]
    mov ecx, [sbn]
    mov r8d, C_DIM
    xor r10d, r10d
    call draw_fit
    jmp .r
.msg: mov edi, 8
    mov esi, ebx
    lea rdx, [msgbuf]
    mov ecx, [msgn]
    mov r8d, [msgcol]
    call text
    jmp .r
.del: lea rsi, [s_del1]
    call sb_str
    call sel_ent
    mov esi, [rax]
    mov rcx, [p_names]
    add rsi, rcx
    movzx ecx, word [rax + 4]
    call sb_mem
    lea rsi, [s_del2]
    call sb_str
    jmp .st
.ren: lea rsi, [s_ren]
    jmp .ask
.mk: lea rsi, [s_mk]
.ask: call sb_str
    lea rsi, [inp]
    mov ecx, [inpn]
    call sb_mem
    mov edi, 8
    mov esi, ebx
    lea rdx, [sbuf]
    mov ecx, [sbn]
    mov r8d, C_TEXT
    call text
    inc eax                     ; il cursore
    FILL eax, ebx, 2, 16, C_TEXT
.r: pop r12
    pop rbx
    ret

draw_help:
    push rbx
    push r12
    push r13
    mov r12d, [winw]            ; x della cornice
    sub r12d, HELPW
    sar r12d, 1
    mov r13d, HB + 10
    FILL r12d, r13d, HELPW, HELPH, C_HDR
    lea eax, [r12 + 2]
    lea ecx, [r13 + 2]
    FILL eax, ecx, HELPW - 4, HELPH - 4, 0xFFFFF4
    lea rbx, [help]
    add r13d, 10
.l: cmp byte [rbx], 1
    je .r
    lea edi, [r12 + 14]
    mov esi, r13d
    mov rdx, rbx
    mov r8d, C_HDR
    call textz
    mov rdi, rbx
    call strlen
    lea rbx, [rbx + rax + 1]
    lea edi, [r12 + 14 + 170]
    mov esi, r13d
    mov rdx, rbx
    mov r8d, C_TEXT
    call textz
    mov rdi, rbx
    call strlen
    lea rbx, [rbx + rax + 1]
    add r13d, 18
    jmp .l
.r: pop r13
    pop r12
    pop rbx
    ret

; redraw: disegna cio' che e' cambiato e lo consegna al compositore
redraw:
    cmp byte [configured], 0
    je .ret
    cmp byte [waiting], 0
    jne .ret
    push rbx
    push r12
    push r13
    push r14
    mov r12d, [winh]            ; danno: da r12d a r13d
    xor r13d, r13d
    mov eax, [dirt]
    test eax, D_HDR | D_ALL
    jz .side
    call draw_header
    xor r12d, r12d
    mov r13d, HB
.side: test dword [dirt], D_ALL
    jz .rows
    call draw_side
.rows: cmp byte [emode], 0
    je .rw
    call e_prep
.rw: call rows_draw
    mov r14d, eax
    xor ebx, ebx
.rl: cmp ebx, r14d
    jae .help
    lea rax, [rowdirty]
    test dword [dirt], D_ALL
    jnz .dr
    cmp byte [rax + rbx], 0
    je .rn
.dr: mov byte [rax + rbx], 0
    mov edi, ebx
    call draw_vrow
    lea eax, [r14 - 1]          ; l'ultima riga sconfina nella barra di stato
    cmp ebx, eax
    jne .d0
    or dword [dirt], D_FTR
.d0: mov eax, ebx
    imul eax, [rowh]
    add eax, HB
    cmp eax, r12d
    jae .d1
    mov r12d, eax
.d1: add eax, [rowh]
    cmp eax, r13d
    jbe .rn
    mov r13d, eax
.rn: inc ebx
    jmp .rl
.help: test dword [dirt], D_ALL
    jz .ftr
    cmp dword [mode], M_HELP
    jne .full
    call draw_help
.full: xor r12d, r12d
    mov r13d, [winh]
    or dword [dirt], D_FTR
.ftr: test dword [dirt], D_FTR
    jz .commit
    call draw_footer
    mov eax, [winh]
    sub eax, FTR
    cmp eax, r12d
    jae .f1
    mov r12d, eax
.f1: mov r13d, [winh]
.commit: mov dword [dirt], 0
    cmp r13d, [winh]
    jbe .cl
    mov r13d, [winh]
.cl: cmp r13d, r12d
    jbe .done
    mov edi, SURFACE            ; frame: avvisami quando l'hai mostrato
    mov esi, 3
    call w_req
    mov edi, FRAME
    call w_put
    call w_end
    mov edi, SURFACE            ; attach
    mov esi, 1
    call w_req
    mov edi, [bufid]
    call w_put
    xor edi, edi
    call w_put
    xor edi, edi
    call w_put
    call w_end
    mov edi, SURFACE            ; damage
    mov esi, 2
    call w_req
    xor edi, edi
    call w_put
    mov edi, r12d
    call w_put
    mov edi, [winw]
    call w_put
    mov edi, r13d
    sub edi, r12d
    call w_put
    call w_end
    mov edi, SURFACE            ; commit
    mov esi, 6
    call w_req
    call w_end
    mov byte [waiting], 1
.done: pop r14
    pop r13
    pop r12
    pop rbx
.ret: ret

; ---------------------------------------------------------------- selezione
; mark_row: edi = indice della voce -> la sua riga va ridisegnata
mark_row:
    mov eax, edi
    xor edx, edx
    div dword [per]
    sub eax, [top]
    js .r
    cmp eax, MAXROWS
    jae .r
    lea rcx, [rowdirty]
    mov byte [rcx + rax], 1
.r: ret
mark_sel:
    mov edi, [sel]
    jmp mark_row

; fix_top: selezione dentro i limiti e la sua riga visibile
fix_top:
    push rbx
    mov eax, [sel]
    mov ecx, [nitems]
    dec ecx
    cmp eax, ecx
    jle .a
    mov eax, ecx
.a: test eax, eax
    jns .b
    xor eax, eax
.b: mov [sel], eax
    call rows_full
    mov ebx, eax                ; righe intere
    mov eax, [sel]
    xor edx, edx
    div dword [per]
    mov edx, eax                ; riga della selezione
    mov eax, [top]
    cmp edx, eax
    jge .c
    mov eax, edx
.c: lea esi, [rax + rbx]
    cmp edx, esi
    jl .d
    mov eax, edx
    sub eax, ebx
    inc eax
.d: push rax
    call nrows                  ; niente vuoto in fondo
    mov edx, eax
    pop rax
    sub edx, ebx
    jns .e
    xor edx, edx
.e: cmp eax, edx
    jle .f
    mov eax, edx
.f: test eax, eax
    jns .g
    xor eax, eax
.g: cmp eax, [top]
    je .r
    mov [top], eax
    or dword [dirt], D_ALL
.r: pop rbx
    ret

; set_sel: edi = nuova voce selezionata
set_sel:
    push rbx
    push r12
    mov ebx, [sel]
    mov r12d, [top]
    mov [sel], edi
    call fix_top
    or dword [dirt], D_FTR
    cmp r12d, [top]
    jne .r
    mov edi, ebx
    call mark_row
    call mark_sel
.r: pop r12
    pop rbx
    ret

; scroll_by: edi = righe (positivo = in basso)
scroll_by:
    push rdi
    call nrows
    push rax
    call rows_full
    pop rcx
    pop rdi
    sub ecx, eax
    jns .a
    xor ecx, ecx
.a: mov eax, [top]
    add eax, edi
    cmp eax, ecx
    jle .b
    mov eax, ecx
.b: test eax, eax
    jns .c
    xor eax, eax
.c: cmp eax, [top]
    je .r
    mov [top], eax
    or dword [dirt], D_ALL
.r: ret

; sel_ent: -> rax = voce selezionata
sel_ent:
    mov eax, [sel]
    shl rax, 4
    mov rcx, [p_ents]
    add rax, rcx
    ret

; is_dotdot: rax = voce -> zf = 1 se e' ".."
is_dotdot:
    cmp word [rax + 4], 2
    jne .r
    mov ecx, [rax]
    mov rdx, [p_names]
    cmp word [rdx + rcx], '..'
.r: ret

; ---------------------------------------------------------------- la cartella
; add_ent: rsi = nome con zero
add_ent:
    push rbx
    push r12
    mov eax, [nent]
    cmp eax, MAXE
    jae .full
    mov rdi, rsi
    push rsi
    call strlen
    pop rsi
    mov r12d, eax
    mov ecx, [namen]
    lea edx, [rcx + rax + 1]
    cmp edx, NAMESZ
    ja .full
    mov [namen], edx
    mov ebx, [nent]
    shl rbx, 4
    mov rax, [p_ents]
    add rbx, rax
    mov [rbx], ecx
    mov [rbx + 4], r12w
    mov byte [rbx + 6], T_FILE
    mov qword [rbx + 8], 0
    mov rdi, [p_names]
    add rdi, rcx
    lea ecx, [r12 + 1]
    rep movsb
    inc dword [nent]
    ; tipo e dimensione: senza seguire i link, poi seguendoli
    mov eax, 262                ; newfstatat
    mov edi, -100
    mov esi, [rbx]
    mov rdx, [p_names]
    add rsi, rdx
    lea rdx, [statb]
    mov r10d, 0x100             ; AT_SYMLINK_NOFOLLOW
    push rsi
    syscall
    pop rsi
    test eax, eax
    js .r
    mov eax, [statb + 24]
    and eax, 0xF000
    cmp eax, 0xA000
    jne .typ
    mov byte [rbx + 6], T_LINK
    mov eax, 262
    mov edi, -100
    lea rdx, [statb]
    xor r10d, r10d
    syscall
    test eax, eax
    js .r
.typ: mov eax, [statb + 24]
    mov rcx, [statb + 48]
    mov [rbx + 8], rcx
    mov ecx, eax
    and ecx, 0xF000
    cmp ecx, 0x4000
    jne .reg
    or byte [rbx + 6], T_DIR
    jmp .r
.reg: cmp ecx, 0x8000
    jne .r
    test eax, 0o111
    jz .r
    or byte [rbx + 6], T_EXEC
.r: pop r12
    pop rbx
    ret
.full: mov byte [.warn], 1
    jmp .r
section .data
add_ent.warn: db 0
section .text

; cmp_ent: rdi, rsi = voci -> eax < 0 se la prima viene prima
cmp_ent:
    movzx eax, byte [rdi + 6]
    and eax, 15
    cmp eax, T_DIR
    sete al
    movzx ecx, byte [rsi + 6]
    and ecx, 15
    cmp ecx, T_DIR
    sete cl
    cmp al, cl
    je .name
    movzx eax, al
    movzx ecx, cl
    sub ecx, eax
    mov eax, ecx
    ret
.name: movzx r8d, word [rdi + 4]
    movzx r9d, word [rsi + 4]
    mov r10, [p_names]
    mov eax, [rdi]
    lea rdi, [r10 + rax]
    mov eax, [rsi]
    lea rsi, [r10 + rax]
    xor edx, edx
.l: cmp edx, r8d
    je .len
    cmp edx, r9d
    je .len
    movzx eax, byte [rdi + rdx]
    movzx ecx, byte [rsi + rdx]
    lea r10d, [rax - 'A']
    cmp r10d, 26
    jae .a
    or eax, 32
.a: lea r10d, [rcx - 'A']
    cmp r10d, 26
    jae .b
    or ecx, 32
.b: inc edx
    sub eax, ecx
    jz .l
    ret
.len: mov eax, r8d
    sub eax, r9d
    ret

; sort: edi = prima voce da ordinare (Shell sort, salti 3h+1)
sort:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r13d, [nent]
    sub r13d, edi
    cmp r13d, 2
    jl .r
    mov r12d, edi
    shl r12, 4
    mov rax, [p_ents]
    add r12, rax                ; base
    mov r14d, 1
.h: mov eax, r13d
    xor edx, edx
    mov ecx, 3
    div ecx
    cmp r14d, eax
    jae .pass
    lea r14d, [r14 * 2 + r14 + 1]
    jmp .h
.pass: mov r15d, r14d           ; i
.i: cmp r15d, r13d
    jae .nexth
    mov eax, r15d
    shl rax, 4
    mov rcx, [r12 + rax]
    mov rdx, [r12 + rax + 8]
    mov [tment], rcx
    mov [tment + 8], rdx
    mov ebx, r15d               ; j
.j: cmp ebx, r14d
    jb .put
    mov ebp, ebx
    sub ebp, r14d
    mov edi, ebp
    shl rdi, 4
    add rdi, r12
    lea rsi, [tment]
    call cmp_ent
    test eax, eax
    jle .put
    mov eax, ebp
    shl rax, 4
    mov rcx, [r12 + rax]
    mov rdx, [r12 + rax + 8]
    mov eax, ebx
    shl rax, 4
    mov [r12 + rax], rcx
    mov [r12 + rax + 8], rdx
    mov ebx, ebp
    jmp .j
.put: mov eax, ebx
    shl rax, 4
    mov rcx, [tment]
    mov rdx, [tment + 8]
    mov [r12 + rax], rcx
    mov [r12 + rax + 8], rdx
    inc r15d
    jmp .i
.nexth: cmp r14d, 1
    je .r
    mov eax, r14d
    xor edx, edx
    mov ecx, 3
    div ecx
    mov r14d, eax
    jmp .pass
.r: pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; load_dir: legge la cartella corrente; poi seleziona il nome in want
load_dir:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov eax, 79                 ; getcwd
    lea rdi, [cwd]
    mov esi, 4096
    syscall
    lea rdi, [cwd]
    test rax, rax
    jg .cw
    mov word [rdi], '/'
.cw: call strlen
    mov [cwdn], eax
    xor eax, eax
    mov [nent], eax
    mov [namen], eax
    mov [nhid], eax
    mov [add_ent.warn], al
    xor ebp, ebp                ; prima voce da ordinare
    ; cronologia: una cartella nuova si aggiunge dopo quella attuale
    cmp byte [hist_nav], 0
    je .h0
    mov byte [hist_nav], 0
    jmp .open
.h0: cmp dword [cwdn], 511
    jae .open
    mov eax, [hn]
    test eax, eax
    jz .h2
    mov eax, [hpos]
    shl eax, 9
    lea rsi, [hist]
    add rsi, rax
    lea rdi, [cwd]
    call strcmp
    jz .open
    mov eax, [hpos]
    inc eax
    cmp eax, HMAX
    jb .h1
    lea rdi, [hist]
    lea rsi, [rdi + 512]
    mov ecx, (HMAX - 1) * 512
    rep movsb
    mov eax, HMAX - 1
.h1: mov [hpos], eax
    jmp .h3
.h2: mov dword [hpos], 0
.h3: mov eax, [hpos]
    lea ecx, [rax + 1]
    mov [hn], ecx
    shl eax, 9
    lea rdi, [hist]
    add rdi, rax
    lea rsi, [cwd]
    mov ecx, [cwdn]
    inc ecx
    rep movsb
.open: mov eax, 2
    lea rdi, [s_dot]
    mov esi, 0x90000            ; O_RDONLY | O_DIRECTORY | O_CLOEXEC
    syscall
    test eax, eax
    jns .ok
    lea rsi, [s_e_dir]
    call sb_err
    jmp .sort
.ok: mov r12d, eax
.rd: mov eax, 217               ; getdents64
    mov edi, r12d
    lea rsi, [dbuf]
    mov edx, 32768
    syscall
    test eax, eax
    jle .end
    lea r13, [dbuf]
    lea r14, [r13 + rax]
.e: cmp r13, r14
    jae .rd
    movzx ebx, word [r13 + 16]
    lea rsi, [r13 + 19]
    cmp byte [rsi], '.'
    jne .add
    cmp byte [rsi + 1], 0
    je .skip
    cmp word [rsi + 1], '.'     ; ".." seguito da zero
    je .skip
    cmp byte [hidden], 0
    jne .add
    inc dword [nhid]
    jmp .skip
.add: call add_ent
.skip: add r13, rbx
    jmp .e
.end: mov edi, r12d
    mov eax, 3
    syscall
.sort: mov edi, ebp
    call sort
    cmp byte [add_ent.warn], 0
    je .sel
    call sb_reset
    lea rsi, [s_many]
    call sb_str
    mov dword [msgcol], C_ERR
    call set_msg
.sel: ; il nome voluto, altrimenti la prima voce vera
    mov [sel], ebp
    cmp byte [want], 0
    je .fix
    lea rdi, [want]
    call strlen
    mov r12d, eax
    xor ebx, ebx
.f: cmp ebx, [nent]
    jae .fix
    mov eax, ebx
    shl rax, 4
    mov rcx, [p_ents]
    add rax, rcx
    movzx ecx, word [rax + 4]
    cmp ecx, r12d
    jne .fn
    mov esi, [rax]
    mov rdx, [p_names]
    add rsi, rdx
    lea rdi, [want]
    repe cmpsb
    jne .fn
    mov [sel], ebx
    jmp .fix
.fn: inc ebx
    jmp .f
.fix: mov byte [want], 0
    mov eax, [nent]
    mov [nitems], eax
    call fix_top
    or dword [dirt], D_HDR | D_FTR | D_ALL
    call set_title
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; set_title: "Stagno - nome della cartella"
set_title:
    call sb_reset
    lea rsi, [s_title]
    call sb_str
    lea rsi, [cwd]
    mov ecx, [cwdn]
    lea rdi, [rsi + rcx]
.b: cmp rdi, rsi
    je .c
    cmp byte [rdi - 1], '/'
    je .c
    dec rdi
    jmp .b
.c: mov rsi, rdi
    cmp byte [rsi], 0
    jne .d
    lea rsi, [cwd]
.d: call sb_str
    mov edi, TOP
    mov esi, 2
    call w_req
    lea rsi, [sbuf]
    call w_str
    jmp w_end

; keep_sel: il nome selezionato va in want (per ritrovarlo dopo)
keep_sel:
    cmp dword [nent], 0
    je .r
    call sel_ent
    mov esi, [rax]
    mov rcx, [p_names]
    add rsi, rcx
    movzx ecx, word [rax + 4]
    lea rdi, [want]
    rep movsb
    mov byte [rdi], 0
.r: ret

reload:
    call keep_sel
    jmp load_dir

; go_up: alla cartella sopra, selezionando quella da cui si viene
go_up:
    cmp dword [cwdn], 1
    je .r
    lea rsi, [cwd]
    mov ecx, [cwdn]
    lea rdi, [rsi + rcx]
.b: cmp byte [rdi - 1], '/'
    je .c
    dec rdi
    jmp .b
.c: mov rsi, rdi
    lea rdi, [want]
.cp: lodsb
    stosb
    test al, al
    jnz .cp
    mov eax, 80                 ; chdir("..")
    lea rdi, [s_dotdot]
    syscall
    test eax, eax
    js .r
    mov dword [top], 0
    jmp load_dir
.r: ret

; enter_dir: rdi = cartella; want = nome da selezionare dentro
enter_dir:
    mov eax, 80
    syscall
    test eax, eax
    js .err
    mov dword [top], 0
    jmp load_dir
.err: mov byte [want], 0
    lea rsi, [s_e_cd]
    jmp sb_err

; sel_path: path = percorso assoluto della voce selezionata -> rax = nome
sel_path:
    lea rdi, [path]
    lea rsi, [cwd]
    mov ecx, [cwdn]
    rep movsb
    cmp dword [cwdn], 1
    je .n
    mov byte [rdi], '/'
    inc rdi
.n: push rdi
    call sel_ent
    mov esi, [rax]
    mov rcx, [p_names]
    add rsi, rcx
    movzx ecx, word [rax + 4]
    pop rdi
    push rsi
    rep movsb
    mov byte [rdi], 0
    pop rax
    ret

; spawn: argv pronto -> programma staccato (doppio fork: niente zombie)
spawn:
    mov eax, 57                 ; fork
    syscall
    test eax, eax
    js .r
    jnz .wait
    mov eax, 57
    syscall
    test eax, eax
    jnz .quit
    mov eax, 112                ; setsid
    syscall
    call exec_argv
    mov edi, 127
    mov eax, 231
    syscall
.quit: xor edi, edi
    mov eax, 231
    syscall
.wait: mov edi, eax
    xor esi, esi
    xor edx, edx
    xor r10d, r10d
    mov eax, 61                 ; wait4
    syscall
.r: ret

; exec_argv: execve di argv; un nome senza "/" si cerca in progdirs (torna solo se fallisce)
exec_argv:
    push rbx
    mov rbx, [argv]
    mov rdi, rbx
.s: mov al, [rdi]
    test al, al
    jz .look
    inc rdi
    cmp al, '/'
    jne .s
    mov rdi, rbx                ; percorso: cosi' com'e'
    lea rsi, [argv]
    mov rdx, [envp]
    mov eax, 59
    syscall
    jmp .r
.look: lea rsi, [progdirs]
.d: cmp byte [rsi], 0
    je .r
    lea rdi, [xpath]
.c: lodsb                       ; cartella
    test al, al
    jz .n
    stosb
    jmp .c
.n: mov al, '/'
    stosb
    push rsi
    mov rsi, rbx
.m: lodsb                       ; + nome
    stosb
    test al, al
    jnz .m
    lea rdi, [xpath]
    lea rsi, [argv]
    mov rdx, [envp]
    mov eax, 59
    syscall
    pop rsi
    jmp .d
.r: pop rbx
    ret

; open_sel: apre la voce selezionata
open_sel:
    push rbx
    cmp dword [nent], 0
    je .r
    call sel_ent
    mov rbx, rax
    call is_dotdot
    je .up
    movzx eax, byte [rbx + 6]
    and eax, 15
    cmp eax, T_DIR
    jne .file
    mov edi, [rbx]
    mov rax, [p_names]
    add rdi, rax
    mov byte [want], 0
    call enter_dir
    jmp .r
.up: call go_up
    jmp .r
.file: call sel_path
    call open_file
    call sb_reset
    lea rsi, [s_open]
    call sb_str
    mov esi, [rbx]
    mov rax, [p_names]
    add rsi, rax
    movzx ecx, word [rbx + 4]
    call sb_mem
    mov dword [msgcol], C_DIM
    call set_msg
.r: pop rbx
    ret

edit_sel:
    cmp dword [nent], 0
    je .r
    call sel_ent
    movzx ecx, byte [rax + 6]
    and ecx, 15
    cmp ecx, T_DIR
    je .r
    call sel_path
    lea rax, [s_ninfea]
    mov [argv], rax
    lea rax, [path]
    mov [argv + 8], rax
    mov qword [argv + 16], 0
    jmp spawn
.r: ret

terminal:
    lea rax, [s_term]
    mov [argv], rax
    mov qword [argv + 8], 0
    jmp spawn

; inp_z: la riga inserita con lo zero in fondo -> rdi
inp_z:
    lea rdi, [inp]
    mov eax, [inpn]
    mov byte [rdi + rax], 0
    ret

; do_ask: Invio nella riga di inserimento
do_ask:
    cmp dword [inpn], 0
    je .cancel
    cmp dword [mode], M_MKDIR
    je .mk
    call sel_ent                ; rinomina
    mov r8d, [rax]
    call inp_z
    mov rsi, rdi
    mov rdi, [p_names]
    add rdi, r8
    mov eax, 82                 ; rename
    syscall
    lea rsi, [s_e_ren]
    jmp .done
.mk: call inp_z
    mov esi, 0o755
    mov eax, 83                 ; mkdir
    syscall
    lea rsi, [s_e_mk]
.done: mov dword [mode], M_LIST
    or dword [dirt], D_FTR
    test eax, eax
    js sb_err
    call inp_z                  ; si ricarica e si seleziona il nome nuovo
    mov rsi, rdi
    lea rdi, [want]
    mov ecx, [inpn]
    inc ecx
    rep movsb
    jmp load_dir
.cancel: mov dword [mode], M_LIST
    or dword [dirt], D_FTR
    ret

do_delete:
    call sel_ent
    mov rdx, rax
    mov edi, [rax]
    mov rcx, [p_names]
    add rdi, rcx
    mov eax, 87                 ; unlink
    movzx ecx, byte [rdx + 6]
    cmp ecx, T_DIR              ; cartella vera (non un link): rmdir
    jne .go
    mov eax, 84
.go: syscall
    test eax, eax
    jns .ok
    lea rsi, [s_e_del]
    jmp sb_err
.ok: push qword [sel]
    mov byte [want], 0
    call load_dir
    pop rax                     ; la selezione resta allo stesso posto
    mov [sel], eax
    jmp fix_top

; ---------------------------------------------------------------- tastiera e mouse
; key_char: edi = tasto -> eax = carattere Unicode (0 se nessuno)
key_char:
    xor eax, eax
    cmp edi, 128
    jae .r
    mov ecx, [mods]
    mov edx, ecx
    and ecx, 1                  ; Shift
    test edx, 0x80              ; AltGr
    jz .l
    or ecx, 2
.l: shl ecx, 7
    add ecx, edi
    lea rdx, [keytab]
    movzx eax, word [rdx + rcx * 2]
    test dword [locked], 2      ; BlocMaiusc
    jz .r
    mov ecx, eax
    or ecx, 32
    sub ecx, 'a'
    cmp ecx, 26
    jae .r
    xor eax, 32
.r: ret

; set_view: edi = 0 griglia, 1 elenco
set_view:
    cmp [view], dil
    je .r
    mov [view], dil
    call layout
    mov dword [top], 0
    call fix_top
    or dword [dirt], D_HDR | D_FTR | D_ALL
.r: ret

; cronologia: hist[hpos] e' la cartella mostrata
go_back:
    mov eax, [hpos]
    test eax, eax
    jz go_fwd.r
    dec eax
    jmp hist_go
go_fwd:
    mov eax, [hpos]
    inc eax
    cmp eax, [hn]
    jb hist_go
.r: ret
hist_go:                        ; eax = posizione nella cronologia
    push rax
    shl eax, 9
    lea rdi, [hist]
    add rdi, rax
    mov eax, 80
    syscall
    pop rcx
    test eax, eax
    js .err
    mov [hpos], ecx
    mov byte [hist_nav], 1
    mov byte [want], 0
    mov dword [top], 0
    jmp load_dir
.err: lea rsi, [s_e_cd]
    jmp sb_err

; nav_prefix: ebx = fine di un pezzo del percorso -> si va li', selezionando il pezzo dopo
nav_prefix:
    lea rsi, [cwd]
    lea rdi, [path]
    mov ecx, ebx
    rep movsb
    mov byte [rdi], 0
    mov eax, ebx
    cmp eax, 1
    je .w
    inc eax
.w: lea rsi, [cwd]
    add rsi, rax
    lea rdi, [want]
.wl: lodsb
    cmp al, '/'
    je .wd
    test al, al
    jz .wd
    stosb
    jmp .wl
.wd: mov byte [rdi], 0
    lea rdi, [path]
    jmp enter_dir

; key_press: edi = tasto premuto
key_press:
    push rbx
    mov ebx, edi
    lea rax, [modkeys]          ; i modificatori da soli non fanno nulla
.mk0: movzx ecx, byte [rax]
    test ecx, ecx
    jz .m0
    inc rax
    cmp ecx, ebx
    jne .mk0
    pop rbx
    ret
.m0: cmp byte [kmode], 0
    je .m02
    call k_key
    pop rbx
    ret
.m02: cmp byte [emode], 0
    je .m01
    call e_key
    pop rbx
    ret
.m01: cmp byte [smode], 0
    je .m00
    call s_key
    pop rbx
    ret
.m00: cmp dword [msgn], 0
    je .m
    mov dword [msgn], 0
    or dword [dirt], D_FTR
.m: mov eax, [mode]
    cmp eax, M_HELP
    je .help_off
    cmp eax, M_DEL
    je .del
    cmp eax, M_LIST
    jne .ask
    test dword [mods], 4        ; Ctrl
    jnz .ctrl
    test dword [mods], 8        ; Alt
    jnz .alt
    cmp ebx, 103
    je .up
    cmp ebx, 108
    je .down
    cmp ebx, 105
    je .left
    cmp ebx, 106
    je .right
    cmp ebx, 104
    je .pgup
    cmp ebx, 109
    je .pgdn
    cmp ebx, 102
    je .home
    cmp ebx, 107
    je .end
    cmp ebx, 28
    je .open
    cmp ebx, 96
    je .open
    cmp ebx, 14
    je .back
    cmp ebx, 111
    je .delask
    cmp ebx, 60
    je .ren
    cmp ebx, 65
    je .mk
    cmp ebx, 63
    je .reload
    cmp ebx, 62
    je .edit
    cmp ebx, 59
    je .help
    ; una lettera: la prossima voce che comincia cosi'
    mov edi, ebx
    call key_char
    cmp eax, ' '
    jbe .r
    cmp eax, 0x80
    jae .r
    call jump_to
    jmp .r
.alt: cmp ebx, 105
    je .hback
    cmp ebx, 106
    je .hfwd
    cmp ebx, 103
    je .back
    cmp ebx, 108
    je .open
    jmp .r
.hback: call go_back
    jmp .r
.hfwd: call go_fwd
    jmp .r
.up: mov edi, [sel]
    sub edi, [per]
    jmp .set
.down: mov edi, [sel]
    add edi, [per]
    jmp .set
.left: cmp byte [view], 0       ; elenco: sale; griglia: la voce prima
    jne .back
    mov edi, [sel]
    dec edi
    jmp .set
.right: cmp byte [view], 0
    jne .open
    mov edi, [sel]
    inc edi
    jmp .set
.pgup: call rows_full
    imul eax, [per]
    mov edi, [sel]
    sub edi, eax
    jmp .set
.pgdn: call rows_full
    imul eax, [per]
    mov edi, [sel]
    add edi, eax
    jmp .set
.home: xor edi, edi
    jmp .set
.end: mov edi, [nent]
    dec edi
.set: call set_sel
    jmp .r
.open: call open_sel
    jmp .r
.back: call go_up
    jmp .r
.reload: call reload
    jmp .r
.edit: call edit_sel
    jmp .r
.help: mov dword [mode], M_HELP
    or dword [dirt], D_ALL
    jmp .r
.help_off: mov dword [mode], M_LIST
    or dword [dirt], D_ALL
    jmp .r
.delask: cmp dword [nent], 0
    je .r
    mov dword [mode], M_DEL
    or dword [dirt], D_FTR
    jmp .r
.ren: cmp dword [nent], 0
    je .r
    call sel_ent
    movzx ecx, word [rax + 4]
    cmp ecx, 250
    ja .r
    mov [inpn], ecx
    mov esi, [rax]
    mov rax, [p_names]
    add rsi, rax
    lea rdi, [inp]
    rep movsb
    mov dword [mode], M_REN
    or dword [dirt], D_FTR
    jmp .r
.mk: mov dword [inpn], 0
    mov dword [mode], M_MKDIR
    or dword [dirt], D_FTR
    jmp .r
.ctrl: lea rax, [keytab]        ; Ctrl + tasto (livello senza Shift)
    cmp ebx, 128
    jae .r
    movzx eax, word [rax + rbx * 2]
    cmp eax, '1'
    je .vlist
    cmp eax, '2'
    je .vgrid
    or eax, 32
    cmp eax, 'q'
    je .quit
    cmp eax, 'h'
    je .hid
    cmp eax, 't'
    je .term
    cmp eax, 'r'
    je .reload
    cmp eax, 'n'
    je .mk
    cmp eax, 'f'
    je .find
    jmp .r
.find: lea rax, [s_stagno]      ; la finestra di ricerca
    mov [argv], rax
    lea rax, [s_cerca_arg]
    mov [argv + 8], rax
    mov qword [argv + 16], 0
    call spawn
    jmp .r
.vlist: mov edi, 1
    call set_view
    jmp .r
.vgrid: xor edi, edi
    call set_view
    jmp .r
.quit: mov byte [running], 0
    jmp .r
.hid: xor byte [hidden], 1
    jmp .reload
.term: call terminal
    jmp .r
.del: mov dword [mode], M_LIST
    or dword [dirt], D_FTR
    mov edi, ebx
    call key_char
    or eax, 32
    cmp eax, 's'
    je .yes
    cmp eax, 'y'
    jne .r
.yes: call do_delete
    jmp .r
.ask: cmp ebx, 1                ; Esc
    je .cancel
    cmp ebx, 28
    je .enter
    cmp ebx, 96
    je .enter
    or dword [dirt], D_FTR
    cmp ebx, 14
    je .bs
    mov edi, ebx
    call key_char
    cmp eax, ' '
    jb .r
    cmp eax, '/'
    je .r
    call inp_add
    jmp .r
.bs: call inp_bs
    jmp .r
.cancel: mov dword [mode], M_LIST
    or dword [dirt], D_FTR
    jmp .r
.enter: call do_ask
.r: pop rbx
    ret

; jump_to: eax = carattere -> la prossima voce che comincia con esso
jump_to:
    or eax, 32
    mov r8d, eax
    mov ecx, [nent]
    test ecx, ecx
    jz .r
    mov edx, 1
.l: cmp edx, ecx
    ja .r
    mov eax, [sel]
    add eax, edx
    push rdx
    xor edx, edx
    div ecx
    mov edi, edx                ; (sel + k) % n
    pop rdx
    mov eax, edi
    shl rax, 4
    mov rsi, [p_ents]
    mov eax, [rsi + rax]
    mov rsi, [p_names]
    movzx eax, byte [rsi + rax]
    or eax, 32
    cmp eax, r8d
    je set_sel
    inc edx
    jmp .l
.r: ret

; click: tasto sinistro in (ptr_x, ptr_y)
click:
    cmp byte [kmode], 0
    jne k_click
    cmp byte [emode], 0
    jne e_click
    push rbx
    cmp dword [msgn], 0
    je .c0
    mov dword [msgn], 0
    or dword [dirt], D_FTR
.c0: cmp dword [mode], M_LIST
    je .m
    mov dword [mode], M_LIST    ; un clic chiude aiuto e domande
    or dword [dirt], D_ALL | D_FTR
    jmp .r
.m: mov eax, [ptr_y]
    cmp byte [smode], 0         ; ricerca: solo i risultati
    je .m1
    cmp eax, HB
    jl .r
    mov ecx, [winh]
    sub ecx, FTR
    cmp eax, ecx
    jge .r
    cmp byte [view], 0
    je .body                    ; la griglia: come quella delle cartelle
    sub eax, HB
    xor edx, edx
    div dword [rowh]
    add eax, [top]
    jmp .hit
.m1: cmp eax, HB
    jl .hdr
    mov ecx, [winh]
    sub ecx, FTR
    cmp eax, ecx
    jge .r
.body: mov ecx, [ptr_x]
    cmp ecx, [sbw]
    jl .side
    sub eax, HB
    xor edx, edx
    div dword [rowh]
    add eax, [top]
    cmp byte [view], 0
    jne .hit
    mov ebx, eax                ; griglia: quale cella
    mov eax, [ptr_x]
    sub eax, [cellx0]
    js .r
    xor edx, edx
    mov ecx, CELLW
    div ecx
    cmp eax, [per]
    jae .r
    mov ecx, eax
    mov eax, ebx
    imul eax, [per]
    add eax, ecx
.hit: cmp eax, [nitems]
    jae .r
    cmp byte [smode], 0         ; applicazioni: basta un clic
    je .h1
    cmp byte [view], 0
    jne .h1
    mov [sel], eax
    xor edi, edi
    call s_launch
    jmp .r
.h1: mov ebx, eax
    call now_ms
    mov rcx, rax
    sub rcx, [click_at]
    mov [click_at], rax
    cmp ebx, [sel]
    jne .one
    cmp ebx, [click_row]
    jne .one
    cmp rcx, 450
    ja .one
    mov qword [click_at], 0     ; doppio clic
    xor edi, edi
    cmp byte [smode], 0
    jne .so
    call open_sel
    jmp .r
.so: call s_open
    jmp .r
.one: mov [click_row], ebx
    mov edi, ebx
    call set_sel
    jmp .r
.side: sub eax, HB + 6          ; un luogo
    js .r
    xor edx, edx
    mov ecx, PLH
    div ecx
    cmp eax, NPLACES
    jae .r
    imul eax, eax, 24
    lea rcx, [places]
    mov rdi, [rcx + rax + 8]
    mov byte [want], 0
    call enter_dir
    jmp .r
.hdr: mov eax, [ptr_x]
    cmp eax, 8
    jl .r
    cmp eax, 36
    jl .hb
    cmp eax, 40
    jl .r
    cmp eax, 68
    jl .hf
    mov ecx, [winw]
    sub ecx, 36
    cmp eax, ecx
    jl .seg
    add ecx, 28
    cmp eax, ecx
    jge .r
    movzx edi, byte [view]
    xor edi, 1
    call set_view
    jmp .r
.hb: call go_back
    jmp .r
.hf: call go_fwd
    jmp .r
.seg: mov ebx, [segfirst]       ; un pezzo del percorso
.sl: cmp ebx, [nseg]
    jae .r
    lea rcx, [segx]
    mov edx, [rcx + rbx * 4]
    cmp eax, edx
    jl .sn
    lea rcx, [segw]
    add edx, [rcx + rbx * 4]
    cmp eax, edx
    jge .sn
    mov ecx, [nseg]
    dec ecx
    cmp ebx, ecx
    je .r                       ; e' la cartella attuale
    lea rcx, [segen]
    mov ebx, [rcx + rbx * 4]
    call nav_prefix
    jmp .r
.sn: inc ebx
    jmp .sl
.r: pop rbx
    ret

; ================================================================ cerca
; stagno --cerca: una finestra con un campo. L'indice di tutto il disco si
; costruisce a pezzi tra un evento e l'altro (la finestra risponde subito):
; getdents64 e il tipo dato dal kernel (d_type), nessuno stat per file.
; Chi sta in una cartella del PATH e' un programma.

; open_file: rbx = voce, path = percorso -> lo apre col programma giusto
open_file:
    call ent_ext                ; pagina: girino; immagine: loto; audio o video: raganella
    test edx, edx
    jz .other
    lea rax, [kindprog]
    mov rax, [rax + rdx * 8]
    mov [argv], rax
    lea rax, [path]
    mov [argv + 8], rax
    mov qword [argv + 16], 0
    jmp spawn
.other: lea rax, [s_term]
    mov [argv], rax
    lea rax, [s_e]
    mov [argv + 8], rax
    lea rax, [path]
    mov [argv + 16], rax
    mov qword [argv + 24], 0
    movzx eax, byte [rbx + 6]
    and eax, 15
    cmp eax, T_EXEC
    jne .less
    call is_gui                 ; programma con una finestra sua: da solo
    jnz .term
    mov edi, [rbx]              ; Firefox: col suo script di avvio, se c'e'
    add rdi, [p_names]
    lea rsi, [s_firefox]
    call strcmp
    jnz .plain
    call ff_script
    test rax, rax
    jz .plain
    mov [argv + 8], rax
    lea rax, [s_sh]
    mov [argv], rax
    mov qword [argv + 16], 0
    jmp spawn
.plain: lea rax, [path]
    mov [argv], rax
    mov qword [argv + 8], 0
    jmp spawn
.term: lea rax, [s_sh]          ; frogterm -e sh -c "...; read" programma
    mov [argv + 16], rax
    lea rax, [s_c]
    mov [argv + 24], rax
    lea rax, [s_hold]
    mov [argv + 32], rax
    lea rax, [path]
    mov [argv + 40], rax
    mov qword [argv + 48], 0
    jmp spawn
.less: lea rax, [s_ninfea]      ; il resto: ninfea file
    mov [argv], rax
    lea rax, [path]
    mov [argv + 8], rax
    mov qword [argv + 16], 0
    jmp spawn

; ff_script: -> rax = lo script di avvio di Firefox che c'e' (0 se nessuno)
ff_script:
    push rbx
    lea rbx, [s_ffsh]
.l: cmp byte [rbx], 0
    je .no
    mov eax, 21                 ; access(script, R_OK)
    mov rdi, rbx
    mov esi, 4
    syscall
    test eax, eax
    jz .yes
    mov rdi, rbx
    call strlen
    lea rbx, [rbx + rax + 1]
    jmp .l
.yes: mov rax, rbx
    pop rbx
    ret
.no: xor eax, eax
    pop rbx
    ret

; is_gui: rbx = voce -> zf = 1 se il nome e' di un programma grafico
is_gui:
    lea rdx, [guiapps]
.l: cmp byte [rdx], 0
    je .no
    mov esi, [rbx]
    mov rax, [p_names]
    add rsi, rax
    mov rdi, rdx
    call strcmp
    jz .r
.n: inc rdx                     ; prossimo nome
    cmp byte [rdx - 1], 0
    jne .n
    jmp .l
.no: or edi, 1                  ; zf = 0
.r: ret

; build_path: edi = voce dell'indice (-1 = radice) -> path, eax = lunghezza
build_path:
    xor r8d, r8d
    mov eax, edi
.up: cmp eax, -1
    je .mk
    cmp r8d, 128
    jae .mk
    lea rdx, [pstack]
    mov [rdx + r8 * 4], eax
    inc r8d
    shl rax, 4
    mov rdx, [p_ents]
    mov eax, [rdx + rax + 8]
    jmp .up
.mk: lea rdi, [path]
    test r8d, r8d
    jnz .c
    mov byte [rdi], '/'
    inc rdi
    jmp .z
.c: dec r8d
    js .z
    lea rax, [path + 3800]
    cmp rdi, rax
    jae .z
    mov byte [rdi], '/'
    inc rdi
    lea rdx, [pstack]
    mov eax, [rdx + r8 * 4]
    shl rax, 4
    mov rdx, [p_ents]
    add rdx, rax
    mov esi, [rdx]
    mov rax, [p_names]
    add rsi, rax
    movzx ecx, word [rdx + 4]
    rep movsb
    jmp .c
.z: mov byte [rdi], 0
    lea rax, [path]
    sub rdi, rax
    mov eax, edi
    ret

; idx_add: rsi = nome, ecx = lunghezza, dl = tipo, r8d = genitore -> eax = voce (-1 se pieno)
idx_add:
    mov eax, [nent]
    cmp eax, MAXI
    jae .full
    mov r9d, [namen]
    lea r10d, [r9 + rcx + 1]
    cmp r10d, NAMESZ
    ja .full
    mov [namen], r10d
    mov r11d, eax
    shl r11, 4
    mov rdi, [p_ents]
    add r11, rdi
    mov [r11], r9d
    mov [r11 + 4], cx
    mov [r11 + 6], dl
    mov [r11 + 8], r8d
    mov rdi, [p_names]
    add rdi, r9
    rep movsb
    mov byte [rdi], 0
    inc dword [nent]
    ret
.full: mov eax, -1
    ret

; in_list: rdi = nome, rsi = elenco di nomi (finisce con 0) -> zf = 1 se c'e'
in_list:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
.l: cmp byte [r12], 0
    je .no
    mov rdi, rbx
    mov rsi, r12
    call strcmp
    jz .r
.n: inc r12
    cmp byte [r12 - 1], 0
    jne .n
    jmp .l
.no: or ebx, 1
.r: pop r12
    pop rbx
    ret

; scan_dir: edi = genitore (-1 = radice), esi = 1 se e' una cartella del PATH; path = percorso
scan_dir:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov ebx, edi
    mov r12d, esi
    lea rdi, [path]
    call strlen
    mov r15d, eax
    mov eax, 2
    lea rdi, [path]
    mov esi, 0x90000            ; O_RDONLY | O_DIRECTORY | O_CLOEXEC
    syscall
    test eax, eax
    js .r
    mov r13d, eax
.rd: mov eax, 217               ; getdents64
    mov edi, r13d
    lea rsi, [dbuf]
    mov edx, 32768
    syscall
    test eax, eax
    jle .end
    lea r14, [dbuf]
    lea rbp, [r14 + rax]
.e: cmp r14, rbp
    jae .rd
    lea rsi, [r14 + 19]
    cmp byte [rsi], '.'         ; nascosti, "." e ".."
    je .skip
    cmp ebx, -1
    jne .ty
    mov rdi, rsi                ; nella radice: niente /proc, /sys, /dev
    lea rsi, [skiproot]
    call in_list
    jz .skip
.ty: movzx eax, byte [r14 + 18]
    test eax, eax
    jnz .t
    mov eax, 262                ; tipo sconosciuto: si chiede
    mov edi, r13d
    lea rsi, [r14 + 19]
    lea rdx, [statb]
    mov r10d, 0x100
    syscall
    mov ecx, eax
    mov eax, 8
    test ecx, ecx
    js .t
    mov eax, [statb + 24]
    shr eax, 12
.t: mov edx, T_DIR
    cmp eax, 4
    je .add
    xor edx, edx
    test r12d, r12d
    jz .lk
    mov edx, T_EXEC
.lk: cmp eax, 10
    jne .add
    or edx, T_LINK
.add: lea rdi, [r14 + 19]
    push rdx
    call strlen
    pop rdx
    mov ecx, eax
    lea rsi, [r14 + 19]
    mov r8d, ebx
    push rdx
    call idx_add
    pop rdx
    cmp eax, -1
    je .end                     ; indice pieno
    cmp edx, T_DIR
    jne .skip
    ; una cartella: e' del PATH? (percorso + "/" + nome)
    push rax
    lea rdi, [want]
    lea rsi, [path]
    mov ecx, r15d
    rep movsb
    cmp r15d, 1
    je .s1
    mov byte [rdi], '/'
    inc rdi
.s1: lea rsi, [r14 + 19]
.s2: lodsb
    stosb
    test al, al
    jnz .s2
    lea rdi, [want]
    lea rsi, [pathdirs]
    call in_list
    pop rax
    jnz .skip
    shl rax, 4
    mov rcx, [p_ents]
    or byte [rcx + rax + 6], F_PATH
.skip: movzx eax, word [r14 + 16]
    add r14, rax
    jmp .e
.end: mov edi, r13d
    mov eax, 3
    syscall
.r: pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; idx_step: un pezzo dell'indice (qualche decina di cartelle), poi i risultati nuovi
idx_step:
    push rbx
    push r12
    mov r12d, 48
.l: dec r12d
    js .done
    mov eax, [qpos]
.f: cmp eax, [nent]
    jae .fin
    mov ecx, eax
    shl rcx, 4
    mov rdx, [p_ents]
    movzx ecx, byte [rdx + rcx + 6]
    and ecx, 15
    cmp ecx, T_DIR
    je .got
    inc eax
    jmp .f
.got: lea ecx, [rax + 1]
    mov [qpos], ecx
    mov ebx, eax
    mov edi, eax
    call build_path
    mov eax, ebx
    shl rax, 4
    mov rdx, [p_ents]
    movzx esi, byte [rdx + rax + 6]
    shr esi, 5                  ; F_PATH
    and esi, 1
    mov edi, ebx
    call scan_dir
    jmp .l
.fin: mov byte [indexing], 0
.done: cmp dword [inpn], 0
    je .ft
    mov ebx, [nres]
    mov edi, [filt_done]
    call refilter
    cmp ebx, [nres]
    je .ft
    or dword [dirt], D_ALL
.ft: or dword [dirt], D_FTR
    pop r12
    pop rbx
    ret

; match: r13 = voce -> eax = 2 se il nome comincia con la ricerca, 1 se la contiene,
;        0 se no (senza badare alle maiuscole)
match:
    mov esi, [r13]
    add rsi, [p_names]
    movzx r8d, word [r13 + 4]
; match_str: rsi = nome, r8d = lunghezza -> come match
match_str:
    mov ecx, [qlen]
    sub r8d, ecx
    js .no
    mov r11, rsi
    lea r9, [qlow]
    movzx r10d, byte [r9]
.s: movzx eax, byte [rsi]
    lea edx, [rax - 'A']
    cmp edx, 26
    jae .a
    or eax, 32
.a: cmp eax, r10d
    jne .nx
    mov edx, 1
.c: cmp edx, ecx
    jae .yes
    movzx eax, byte [rsi + rdx]
    lea edi, [rax - 'A']
    cmp edi, 26
    jae .b
    or eax, 32
.b: cmp al, [r9 + rdx]
    jne .nx
    inc edx
    jmp .c
.nx: inc rsi
    dec r8d
    jns .s
.no: xor eax, eax
    ret
.yes: mov eax, 1
    cmp rsi, r11
    jne .y1
    inc eax
.y1: ret

; refilter: edi = prima voce da guardare (0 = da capo) -> programmi, cartelle, file
refilter:
    push rbx
    push r12
    push r13
    mov ebx, edi
    test ebx, ebx
    jnz .go
    call clear_res
.go: mov r12d, [nent]
.l: cmp ebx, r12d
    jae .d
    mov r13d, ebx
    shl r13, 4
    mov rax, [p_ents]
    add r13, rax
    call match
    test eax, eax
    jz .n
    mov edx, eax
    movzx eax, byte [r13 + 6]
    and eax, 15
    mov ecx, 4                  ; file
    cmp eax, T_DIR
    jne .k1
    mov ecx, 2
.k1: cmp eax, T_EXEC
    jne .k2
    xor ecx, ecx
.k2: cmp edx, 2                 ; comincia cosi': nell'elenco prima
    je .k3
    inc ecx
.k3: lea rdx, [nr]
    mov eax, [rdx + rcx * 4]
    cmp eax, RMAX
    jae .n
    inc dword [rdx + rcx * 4]
    imul ecx, ecx, RMAX
    add eax, ecx
    lea rdx, [res]
    mov [rdx + rax * 4], ebx
.n: inc ebx
    jmp .l
.d: mov [filt_done], r12d
    xor eax, eax
    xor ecx, ecx
    lea rdx, [nr]
.sum: add eax, [rdx + rcx * 4]
    inc ecx
    cmp ecx, NLIST
    jb .sum
    mov [nres], eax
    add eax, [nam]
    mov [nitems], eax
    pop r13
    pop r12
    pop rbx
    ret

; res_get: eax = posizione tra i risultati -> eax = voce dell'indice (-1 se nessuna)
res_get:
    lea rcx, [nr]
    xor edx, edx
.l: cmp eax, [rcx + rdx * 4]
    jb .f
    sub eax, [rcx + rdx * 4]
    inc edx
    cmp edx, NLIST
    jb .l
    mov eax, -1
    ret
.f: imul edx, edx, RMAX
    add eax, edx
    lea rcx, [res]
    mov eax, [rcx + rax * 4]
    ret

clear_res:
    xor eax, eax
    lea rdi, [nr]
    mov ecx, NLIST
    rep stosd
    ret

; q_changed: la ricerca e' cambiata
q_changed:
    mov ecx, [inpn]
    mov [qlen], ecx
    lea rsi, [inp]
    lea rdi, [qlow]
.l: test ecx, ecx
    jz .d
    lodsb
    lea edx, [rax - 'A']
    cmp dl, 26
    jae .s
    or al, 32
.s: stosb
    dec ecx
    jmp .l
.d: xor eax, eax
    mov [nres], eax
    mov [nam], eax
    call clear_res
    mov eax, [napps]            ; campo vuoto: tutte le applicazioni
    mov [nitems], eax
    cmp dword [inpn], 0
    je .z
    push rbx                    ; le applicazioni che corrispondono, prima di tutto
    xor ebx, ebx
.am: cmp ebx, [napps]
    jae .amd
    mov eax, ebx
    shl rax, 5
    lea rcx, [apps]
    mov eax, [rcx + rax]
    lea rsi, [apool + rax]
    mov rdi, rsi
    push rsi
    call strlen
    pop rsi
    mov r8d, eax
    call match_str
    test eax, eax
    jz .an
    mov eax, [nam]
    lea rcx, [amatch]
    mov [rcx + rax * 4], ebx
    inc dword [nam]
.an: inc ebx
    jmp .am
.amd: pop rbx
    xor edi, edi
    call refilter
.z: call layout
    mov dword [sel], 0
    mov dword [top], 0
    or dword [dirt], D_ALL | D_HDR | D_FTR
    ret

; inp_add: eax = carattere -> in UTF-8 in fondo alla riga di inserimento
inp_add:
    mov ecx, [inpn]
    cmp ecx, 250
    ja .r
    lea rdx, [inp]
    add rdx, rcx
    cmp eax, 0x80
    jae .u2
    mov [rdx], al
    inc dword [inpn]
    ret
.u2: cmp eax, 0x800
    jae .u3
    mov ecx, eax
    shr ecx, 6
    or cl, 0xC0
    mov [rdx], cl
    and al, 63
    or al, 0x80
    mov [rdx + 1], al
    add dword [inpn], 2
    ret
.u3: mov ecx, eax
    shr ecx, 12
    or cl, 0xE0
    mov [rdx], cl
    mov ecx, eax
    shr ecx, 6
    and cl, 63
    or cl, 0x80
    mov [rdx + 1], cl
    and al, 63
    or al, 0x80
    mov [rdx + 2], al
    add dword [inpn], 3
.r: ret

; inp_bs: via l'ultimo carattere intero
inp_bs:
    mov ecx, [inpn]
    lea rdx, [inp]
.l: test ecx, ecx
    jz .d
    dec ecx
    mov al, [rdx + rcx]
    and al, 0xC0
    cmp al, 0x80
    je .l
.d: mov [inpn], ecx
    ret

; s_launch: edi = 1 per mostrarlo in Stagno invece di aprirlo
s_launch:
    push rbx
    push r12
    mov r12d, edi
    mov eax, [sel]
    cmp eax, [nitems]
    jae .r
    call item_get
    cmp eax, -1
    je .r
    test eax, APPBIT
    jz .ent
    and eax, ~APPBIT
    call app_launch
    jmp .r
.ent: mov ebx, eax
    mov edi, eax
    call build_path
    shl rbx, 4
    mov rax, [p_ents]
    add rbx, rax
    test r12d, r12d
    jnz .show
    movzx eax, byte [rbx + 6]
    and eax, 15
    cmp eax, T_DIR
    je .show
    test byte [rbx + 6], T_LINK ; un link a una cartella: in Stagno
    jz .file
    mov eax, 262
    mov edi, -100
    lea rsi, [path]
    lea rdx, [statb]
    xor r10d, r10d
    syscall
    test eax, eax
    js .file
    mov eax, [statb + 24]
    and eax, 0xF000
    cmp eax, 0x4000
    je .show
.file: call open_file
    jmp .quit
.show: lea rax, [s_stagno]      ; stagno percorso: la cartella, o il file selezionato
    mov [argv], rax
    lea rax, [path]
    mov [argv + 8], rax
    mov qword [argv + 16], 0
    call spawn
.quit: mov byte [running], 0
.r: pop r12
    pop rbx
    ret

; s_key: ebx = tasto premuto nella finestra di ricerca
s_key:
    cmp ebx, 1                  ; Esc
    je .quit
    test dword [mods], 4
    jz .k
    lea rax, [keytab]
    cmp ebx, 128
    jae .r
    movzx eax, word [rax + rbx * 2]
    or eax, 32
    cmp eax, 'q'
    je .quit
    cmp eax, 'w'
    je .quit
    ret
.k: cmp ebx, 28
    je .open
    cmp ebx, 96
    je .open
    cmp ebx, 103
    je .up
    cmp ebx, 108
    je .down
    cmp ebx, 105
    je .left
    cmp ebx, 106
    je .right
    cmp ebx, 104
    je .pgup
    cmp ebx, 109
    je .pgdn
    cmp ebx, 14
    je .bs
    mov edi, ebx
    call key_char
    cmp eax, ' '
    jb .r
    call inp_add
    jmp q_changed
.bs: call inp_bs
    jmp q_changed
.open: mov edi, [mods]          ; Alt-Invio: mostra in Stagno
    shr edi, 3
    and edi, 1
    jmp s_launch
.up: mov edi, [sel]
    sub edi, [per]
    jmp set_sel
.down: mov edi, [sel]
    add edi, [per]
    jmp set_sel
.left: cmp byte [view], 0       ; nella griglia: la voce prima, quella dopo
    jne .r
    mov edi, [sel]
    dec edi
    jmp set_sel
.right: cmp byte [view], 0
    jne .r
    mov edi, [sel]
    inc edi
    jmp set_sel
.pgup: call rows_full
    imul eax, [per]
    mov edi, [sel]
    sub edi, eax
    jmp set_sel
.pgdn: call rows_full
    imul eax, [per]
    mov edi, [sel]
    add edi, eax
    jmp set_sel
.quit: mov byte [running], 0
.r: ret

; s_header: il campo di ricerca
s_header:
    mov eax, [winw]
    FILL 0, 0, eax, HB, C_HDR
    mov eax, [winw]
    sub eax, 16
    FILL 8, 6, eax, 28, 0x245733
    mov eax, [winw]
    sub eax, 18
    FILL 9, 7, eax, 26, 0xFFFFFF
    cmp dword [inpn], 0
    jne .q
    mov edi, 16
    mov esi, 12
    lea rdx, [s_ph]
    mov r8d, 0x9AA49C
    call textz
    mov eax, 15
    jmp .cur
.q: mov edi, 16
    mov esi, 12
    lea rdx, [inp]
    mov ecx, [inpn]
    mov r8d, C_TEXT
    call text
    inc eax
.cur: FILL eax, 12, 2, 16, C_TEXT
    ret

; s_row: edi = riga dei risultati
s_row:
    cmp byte [view], 0
    je s_grow
    push rbx
    push rbp
    push r12
    push r13
    mov r13d, edi
    imul r13d, RROWH
    add r13d, HB
    mov ebx, [top]
    add ebx, edi
    mov r12d, C_TEXT
    mov r8d, 0xFFFFFF
    cmp ebx, [nitems]
    jae .bg
    cmp ebx, [sel]
    jne .bg
    mov r8d, C_SEL
    cmp byte [focused], 0
    jne .sf
    mov r8d, C_SELNF
.sf: mov r12d, 0xFFFFFF
.bg: xor edi, edi
    mov esi, r13d
    mov edx, [winw]
    mov ecx, RROWH
    call fill
    cmp ebx, [nitems]
    jae .r
    mov eax, ebx
    call item_get
    cmp eax, -1
    je .r
    test eax, APPBIT
    jz .ent
    and eax, ~APPBIT            ; un'applicazione: tessera, nome, "applicazione"
    mov ebp, eax
    shl rbp, 5
    lea rax, [apps]
    add rbp, rax
    mov edi, 10
    lea esi, [r13 + 2]
    mov rdx, rbp
    mov ecx, 1
    call app_icon
    mov eax, [rbp]
    lea rdi, [apool + rax]
    push rdi
    call strlen
    mov ecx, eax
    pop rdx
    mov edi, 34
    lea esi, [r13 + 4]
    mov r8d, r12d
    mov r9d, [winw]
    shr r9d, 1
    xor r10d, r10d
    call draw_fit
    lea edi, [rax + 12]
    lea esi, [r13 + 4]
    lea rdx, [s_appk]
    mov r8d, C_DIM
    cmp r12d, C_TEXT
    je .ak
    mov r8d, 0xD8ECDC
.ak: call textz
    jmp .r
.ent: mov ebp, eax
    shl rbp, 4
    mov rax, [p_ents]
    add rbp, rax
    mov edi, 10
    lea esi, [r13 + 2]
    movzx edx, byte [rbp + 6]
    call icon_small
    mov edi, 34
    lea esi, [r13 + 4]
    mov edx, [rbp]
    mov rax, [p_names]
    add rdx, rax
    movzx ecx, word [rbp + 4]
    mov r8d, r12d
    mov r9d, [winw]
    shr r9d, 1
    xor r10d, r10d
    call draw_fit
    lea ebx, [rax + 12]         ; dopo il nome, dov'e' (in grigio)
    mov edi, [rbp + 8]
    call build_path
    mov r9d, [winw]
    sub r9d, ebx
    sub r9d, 8
    cmp r9d, 24
    jl .r
    mov ecx, eax
    mov edi, ebx
    lea esi, [r13 + 4]
    lea rdx, [path]
    mov r8d, C_DIM
    cmp r12d, C_TEXT
    je .p
    mov r8d, 0xD8ECDC
.p: xor r10d, r10d
    call draw_fit
.r: pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; s_footer: a che punto e' l'indice, quanti risultati, i tasti
s_footer:
    push rbx
    mov ebx, [winh]
    sub ebx, FTR
    mov eax, [winw]
    FILL 0, ebx, eax, FTR, C_FTR
    mov eax, [winw]
    FILL 0, ebx, eax, 1, 0xB4C0B7
    add ebx, 4
    call sb_reset
    cmp byte [indexing], 0
    je .ni
    cmp dword [inpn], 0
    je .apps
    lea rsi, [s_idx]
    call sb_str
    mov eax, [nent]
    call sb_num
    lea rsi, [s_voci]
    call sb_str
    jmp .left
.ni: cmp dword [inpn], 0
    jne .res
.apps: mov eax, [napps]
    push rax
    call sb_num
    pop rax
    lea rsi, [s_napps]
    cmp eax, 1
    jne .ap1
    lea rsi, [s_napp1]
.ap1: call sb_str
    jmp .left
.res: mov eax, [nres]
    test eax, eax
    jnz .n
    lea rsi, [s_none]
    call sb_str
    jmp .left
.n: push rax
    call sb_num
    pop rax
    lea rsi, [s_ris]
    cmp eax, 1
    jne .p
    lea rsi, [s_ris1]
.p: call sb_str
.left: mov edi, 8
    mov esi, ebx
    lea rdx, [sbuf]
    mov ecx, [sbn]
    mov r8d, 0x404840
    call text
    cmp dword [winw], 460
    jl .r
    lea rdx, [s_keys]
    mov ecx, s_keys_n
    cmp dword [inpn], 0
    jne .kk
    lea rdx, [s_akeys]
    mov ecx, s_akeys_n
.kk: push rdx
    call tw
    pop rdx
    mov edi, [winw]
    sub edi, 8
    sub edi, eax
    mov esi, ebx
    mov r8d, C_DIM
    call textz
.r: pop rbx
    ret

; super_main: stagno --super, il servizio del tasto Super (da /etc/inittab).
; Dorme in read su /dev/frogkey (nessun consumo); a ogni Super premuto da solo
; apre la finestra di ricerca, o la chiude se e' gia' aperta. Non torna.
super_main:
    ; i figli hanno un ambiente completo anche se init ne da' poco (Alpine):
    ; PATH con /usr/local/bin, il compositore (XDG_RUNTIME_DIR, WAYLAND_DISPLAY)
    lea rbx, [senv]
    lea rax, [s_pathdef]
    mov [rbx], rax
    mov ecx, 1
    push rcx
    lea rdi, [s_xdg]
    call getenv
    pop rcx
    test rax, rax
    jnz .e1
    lea rax, [s_xdgdef]
    mov [rbx + rcx * 8], rax
    inc ecx
.e1: push rcx
    lea rdi, [s_wld]
    call getenv
    pop rcx
    test rax, rax
    jnz .e2
    lea rax, [s_wlddef]
    mov [rbx + rcx * 8], rax
    inc ecx
.e2: lea r8, [tkdefs]           ; GTK e Qt leggeri (se non gia' scelti)
.td: mov rdx, [r8]
    test rdx, rdx
    jz .e3
    xor r9d, r9d                ; lunghezza di "NOME="
.tl: cmp byte [rdx + r9], '='
    je .tle
    inc r9d
    jmp .tl
.tle: inc r9d
    mov rsi, [envp]
.ts: mov rax, [rsi]
    test rax, rax
    jz .tadd
    xor r10d, r10d
.tc: cmp r10d, r9d
    jae .tnx                    ; c'e' gia'
    mov r11b, [rax + r10]
    cmp r11b, [rdx + r10]
    jne .tdf
    inc r10d
    jmp .tc
.tdf: add rsi, 8
    jmp .ts
.tadd: cmp ecx, 48
    jae .tnx
    mov [rbx + rcx * 8], rdx
    inc ecx
.tnx: add r8, 8
    jmp .td
.e3: mov rsi, [envp]            ; il resto, tranne il vecchio PATH
.ce: mov rax, [rsi]
    test rax, rax
    jz .ced
    add rsi, 8
    cmp ecx, 64
    jae .ced
    cmp dword [rax], 'PATH'
    jne .keep
    cmp byte [rax + 4], '='
    je .ce
.keep: mov [rbx + rcx * 8], rax
    inc ecx
    jmp .ce
.ced: mov qword [rbx + rcx * 8], 0
    mov [envp], rbx
.env: mov eax, 2
    lea rdi, [s_frogkey]
    mov esi, 0x80000            ; O_RDONLY | O_CLOEXEC
    syscall
    test eax, eax
    js .idle                    ; kernel senza /dev/frogkey: si aspetta e basta
    mov ebx, eax
.l: xor eax, eax                ; read: blocca fino al prossimo Super
    mov edi, ebx
    lea rsi, [tment]
    mov edx, 8
    syscall
    cmp eax, -4                 ; EINTR
    je .l
    cmp eax, 8
    jne .idle
    mov edi, [spid]
    test edi, edi
    jz .new
    mov eax, 61                 ; wait4(spid, WNOHANG): ancora aperta?
    xor esi, esi
    mov edx, 1
    xor r10d, r10d
    syscall
    test eax, eax
    jnz .new                    ; chiusa (o sparita): se ne apre una
    mov edi, [spid]             ; aperta: Super la chiude
    mov esi, 15                 ; SIGTERM
    mov eax, 62
    syscall
    mov edi, [spid]
    xor esi, esi
    xor edx, edx
    xor r10d, r10d
    mov eax, 61
    syscall
    mov dword [spid], 0
    jmp .l
.new: mov dword [spid], 0
    mov eax, 57                 ; fork
    syscall
    test eax, eax
    js .l
    jnz .par
    mov eax, 112                ; setsid
    syscall
    lea rax, [s_stagno]
    mov [argv], rax
    lea rax, [s_cerca_arg]
    mov [argv + 8], rax
    mov qword [argv + 16], 0
    call exec_argv
    mov edi, 127
    mov eax, 231
    syscall
.par: mov [spid], eax
    jmp .l
.idle: mov eax, 34              ; pause
    syscall
    jmp .idle

; start_view: la prima cosa da mostrare (la cartella, o l'indice per la ricerca)
start_view:
    cmp byte [kmode], 0
    jne k_init
    cmp byte [emode], 0
    jne e_init
    cmp byte [smode], 0
    je load_dir
    mov edi, TOP
    mov esi, 2
    call w_req
    lea rsi, [s_cerca_t]
    call w_str
    call w_end
    call apps_load
    mov eax, [napps]
    mov [nitems], eax
    call layout
    mov word [path], '/'
    mov edi, -1
    xor esi, esi
    call scan_dir
    mov byte [indexing], 1
    mov dword [qpos], 0
    or dword [dirt], D_ALL | D_HDR | D_FTR
    ret

; start_arg: rdi = argomento: "--cerca", una cartella, o un file (si apre la sua cartella e lo si seleziona)
start_arg:
    push rbx
    mov rbx, rdi
    lea rsi, [s_cerca_arg]
    call strcmp
    jz .cerca
    mov rdi, rbx
    lea rsi, [s_super_arg]
    call strcmp
    jz super_main
    mov rdi, rbx
    mov eax, 80
    syscall
    test eax, eax
    jns .r
    lea rdi, [path]             ; cartella + nome
    mov rsi, rbx
.cp: lodsb
    stosb
    test al, al
    jnz .cp
    dec rdi
    lea rsi, [path]
.f: cmp rdi, rsi
    je .r
    dec rdi
    cmp byte [rdi], '/'
    jne .f
    lea rsi, [rdi + 1]          ; il nome va in want
    push rdi
    lea rdi, [want]
.w: lodsb
    stosb
    test al, al
    jnz .w
    pop rdi
    lea rax, [path]
    cmp rdi, rax
    jne .cut
    inc rdi                     ; "/nome": la cartella e' "/"
.cut: mov byte [rdi], 0
    mov eax, 80
    lea rdi, [path]
    syscall
    jmp .r
.cerca: mov byte [smode], 1
    mov dword [winw], SW_W
    mov dword [winh], SW_H
.r: pop rbx
    ret

; ================================================================ applicazioni
; La griglia di Super, come il menu di GNOME: le applicazioni native di Frog
; (se il programma c'e') e quelle Linux con un file .desktop. Icone disegnate:
; una tessera colorata con l'iniziale, o un disegno per le native.

; pfx: rdi = riga, rsi = prefisso -> zf = 1 se comincia cosi', rax = dopo il prefisso
pfx:
.l: mov al, [rsi]
    test al, al
    jz .yes
    cmp al, [rdi]
    jne .no
    inc rsi
    inc rdi
    jmp .l
.yes: mov rax, rdi
    cmp eax, eax
    ret
.no: test rsp, rsp
    ret

; prog_exists: rdi = comando (la prima parola conta) -> zf = 1 se il programma c'e'
prog_exists:
    push rbx
    lea rbx, [abuf]
    mov rsi, rdi
    mov rdi, rbx
    xor edx, edx                ; c'e' una "/"?
.c: lodsb
    cmp al, ' '
    je .e
    test al, al
    jz .e
    cmp al, '/'
    jne .s
    inc edx
.s: stosb
    jmp .c
.e: mov byte [rdi], 0
    test edx, edx
    jz .look
    mov rdi, rbx
    mov esi, 1                  ; X_OK
    mov eax, 21
    syscall
    test eax, eax
    jmp .r
.look: lea rsi, [progdirs]
.d: cmp byte [rsi], 0
    je .no
    lea rdi, [xpath]
.dc: lodsb
    test al, al
    jz .dn
    stosb
    jmp .dc
.dn: mov al, '/'
    stosb
    push rsi
    mov rsi, rbx
.m: lodsb
    stosb
    test al, al
    jnz .m
    lea rdi, [xpath]
    mov esi, 1
    mov eax, 21
    syscall
    pop rsi
    test eax, eax
    jz .r
    jmp .d
.no: test rsp, rsp
.r: pop rbx
    ret

; apool_put: rsi = stringa -> eax = posizione in apool (-1 se piena)
apool_put:
    mov rdi, rsi
    call strlen
    mov ecx, [apooln]
    lea edx, [rcx + rax + 1]
    cmp edx, APOOLSZ
    ja .full
    mov [apooln], edx
    lea rdi, [apool]
    add rdi, rcx
    push rcx
    lea ecx, [rax + 1]
    rep movsb
    pop rax
    ret
.full: mov eax, -1
    ret

; app_add: rsi = nome, rdx = comando, ecx = opzioni | icona << 8, r9d = colore
app_add:
    mov eax, [napps]
    cmp eax, MAXAPP
    jae .r
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13, rdx
    mov ebx, eax
    shl rbx, 5
    lea rax, [apps]
    add rbx, rax
    mov [rbx + 8], ecx
    mov [rbx + 12], r9d
    mov dword [rbx + 16], 0
    mov dword [rbx + 20], 0
    mov rsi, r12
    call apool_put
    test eax, eax
    js .x
    mov [rbx], eax
    mov rsi, r13
    call apool_put
    test eax, eax
    js .x
    mov [rbx + 4], eax
    inc dword [napps]
.x: pop r13
    pop r12
    pop rbx
.r: ret

; name_color: rsi = nome -> eax = colore della tessera (dalla somma dei byte)
name_color:
    xor eax, eax
    xor ecx, ecx
.l: mov cl, [rsi]
    test cl, cl
    jz .d
    add eax, ecx
    inc rsi
    jmp .l
.d: and eax, 7
    lea rcx, [tilecol]
    mov eax, [rcx + rax * 4]
    ret

; parse_desktop: path = file .desktop -> un'applicazione (se e' da mostrare)
parse_desktop:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov eax, 2
    lea rdi, [path]
    mov esi, 0x80000
    syscall
    test eax, eax
    js .r
    mov ebx, eax
    xor eax, eax
    mov edi, ebx
    lea rsi, [dfile]
    mov edx, DFILESZ - 1
    syscall
    push rax
    mov edi, ebx
    mov eax, 3
    syscall
    pop rax
    test eax, eax
    jle .r
    lea rbx, [dfile]
    mov byte [rbx + rax], 0
    xor r12d, r12d              ; Name=
    xor r13d, r13d              ; Name[it]=
    xor r14d, r14d              ; Exec=
    xor r15d, r15d              ; 1 terminale, 2 da non mostrare
    xor ebp, ebp                ; dentro [Desktop Entry]
    mov qword [k_dicon], 0      ; Icon=
.line: cmp byte [rbx], 0
    je .done
    mov rdi, rbx                ; fine della riga
.f: mov al, [rdi]
    test al, al
    jz .fe
    cmp al, 10
    je .fz
    inc rdi
    jmp .f
.fz: mov byte [rdi], 0
    inc rdi
.fe: push rdi
    cmp byte [rbx], '['
    jne .kv
    mov rdi, rbx
    lea rsi, [s_dent]
    call strcmp
    sete al
    movzx ebp, al
    jmp .nx
.kv: test ebp, ebp
    jz .nx
    mov rdi, rbx
    lea rsi, [k_name]
    call pfx
    jnz .k2
    test r12, r12
    jnz .nx
    mov r12, rax
    jmp .nx
.k2: mov rdi, rbx
    lea rsi, [k_nameit]
    call pfx
    jnz .k3
    mov r13, rax
    jmp .nx
.k3: mov rdi, rbx
    lea rsi, [k_exec]
    call pfx
    jnz .k3b
    mov r14, rax
    jmp .nx
.k3b: mov rdi, rbx
    lea rsi, [k_iconkey]
    call pfx
    jnz .k4
    mov [k_dicon], rax
    jmp .nx
.k4: mov rdi, rbx
    lea rsi, [k_term]
    call strcmp
    jnz .k5
    or r15d, 1
    jmp .nx
.k5: mov rdi, rbx
    lea rsi, [k_nodisp]
    call strcmp
    jz .hide
    mov rdi, rbx
    lea rsi, [k_hidden]
    call strcmp
    jz .hide
    mov rdi, rbx
    lea rsi, [k_type]
    call pfx
    jnz .nx
    mov rdi, rax
    lea rsi, [s_appl]
    call strcmp
    jz .nx
.hide: or r15d, 2
.nx: pop rbx
    jmp .line
.done: test r15d, 2
    jnz .r
    test r14, r14
    jz .r
    test r13, r13
    jnz .nm
    mov r13, r12
.nm: test r13, r13
    jz .r
    mov rsi, r13
    call name_color
    mov r9d, eax
    mov rsi, r13
    mov rdx, r14
    mov ecx, r15d
    and ecx, 1
    or ecx, IK_LETTER << 8
    call app_add
    call k_deskapp              ; l'icona vera, se il catalogo di bottega ce l'ha
    call k_deskloc              ; se no quella dei temi (Icon=)
.r: pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; load_desktops: rdi = cartella -> le applicazioni dei suoi file .desktop
load_desktops:
    push rbx
    push r12
    push r13
    push r14
    mov r14, rdi
    mov eax, 2
    mov esi, 0x90000
    syscall
    test eax, eax
    js .r
    mov r12d, eax
.rd: mov eax, 217
    mov edi, r12d
    lea rsi, [dbuf]
    mov edx, 32768
    syscall
    test eax, eax
    jle .end
    lea r13, [dbuf]
    lea rbx, [r13 + rax]
.e: cmp r13, rbx
    jae .rd
    lea rdi, [r13 + 19]
    call strlen
    cmp eax, 8
    jb .n
    lea rsi, [r13 + 19 + rax - 8]
    lea rdi, [s_dotdesk]
    call strcmp
    jnz .n
    lea rdi, [path]             ; cartella/nome
    mov rsi, r14
.c1: lodsb
    stosb
    test al, al
    jnz .c1
    mov byte [rdi - 1], '/'
    lea rsi, [r13 + 19]
.c2: lodsb
    stosb
    test al, al
    jnz .c2
    call parse_desktop
.n: movzx eax, word [r13 + 16]
    add r13, rax
    jmp .e
.end: mov edi, r12d
    mov eax, 3
    syscall
.r: pop r14
    pop r13
    pop r12
    pop rbx
    ret

; app_cmp: rdi, rsi = applicazioni -> eax < 0 se la prima viene prima (nome, senza maiuscole)
app_cmp:
    mov eax, [rdi]
    lea rdi, [apool + rax]
    mov eax, [rsi]
    lea rsi, [apool + rax]
.l: movzx eax, byte [rdi]
    movzx ecx, byte [rsi]
    lea edx, [rax - 'A']
    cmp edx, 26
    jae .a
    or eax, 32
.a: lea edx, [rcx - 'A']
    cmp edx, 26
    jae .b
    or ecx, 32
.b: sub eax, ecx
    jnz .r
    test ecx, ecx
    jz .r
    inc rdi
    inc rsi
    jmp .l
.r: ret

; apps_load: native (se c'e' il programma) + .desktop, in ordine di nome
apps_load:
    push rbx
    push r12
    push r13
    call k_catmap               ; le icone del catalogo di bottega (se c'e')
    lea rbx, [builtins]
.b: mov rsi, [rbx]
    test rsi, rsi
    jz .desk
    mov rdi, [rbx + 8]
    call prog_exists
    jnz .bn
    mov rsi, [rbx]
    mov rdx, [rbx + 8]
    mov ecx, [rbx + 16]
    mov r9d, [rbx + 24]
    call app_add
.bn: add rbx, 32
    jmp .b
.desk: lea rdi, [s_apps1]
    call load_desktops
    lea rdi, [s_apps2]
    call load_desktops
    mov r12d, 1                 ; ordinamento per inserzione (sono poche)
.i: cmp r12d, [napps]
    jae .r
    mov eax, r12d
    shl rax, 5
    lea rsi, [apps + rax]
    lea rdi, [atmp]
    mov ecx, 32
    rep movsb
    mov r13d, r12d
.j: test r13d, r13d
    jz .put
    lea eax, [r13 - 1]
    shl rax, 5
    lea rdi, [apps + rax]
    lea rsi, [atmp]
    call app_cmp
    jle .put
    lea eax, [r13 - 1]
    shl rax, 5
    lea rsi, [apps + rax]
    lea rdi, [rsi + 32]
    mov ecx, 32
    rep movsb
    dec r13d
    jmp .j
.put: mov eax, r13d
    shl rax, 5
    lea rdi, [apps + rax]
    lea rsi, [atmp]
    mov ecx, 32
    rep movsb
    inc r12d
    jmp .i
.r: pop r13
    pop r12
    pop rbx
    ret

; glyph2x: edi = x, esi = y, edx = carattere, ecx = colore -> il glifo a misura doppia
glyph2x:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13d, esi
    movzx edx, dl
    shl edx, 4
    lea rbx, [font + rdx]
    mov r14d, ecx
    xor r15d, r15d
.row: cmp r15d, 16
    jae .r
    movzx ebp, byte [rbx + r15]
    mov edi, r12d
.bit: test ebp, ebp
    jz .nr
    test ebp, 0x80
    jz .nb
    push rdi
    lea esi, [r13 + r15 * 2]
    mov edx, 2
    mov ecx, 2
    mov r8d, r14d
    call fill
    pop rdi
.nb: add edi, 2
    shl ebp, 1
    and ebp, 0xFF
    jmp .bit
.nr: inc r15d
    jmp .row
.r: pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; app_letter: rbx = applicazione -> eax = iniziale (maiuscola) del nome
app_letter:
    mov eax, [rbx]
    movzx eax, byte [apool + rax]
    lea ecx, [rax - 'a']
    cmp ecx, 26
    jae .r
    sub eax, 32
.r: cmp eax, 0x80
    jb .ok
    mov eax, '?'
.ok: ret

; app_icon: edi = x, esi = y, rdx = applicazione, ecx = 1 per la piccola (16)
app_icon:
    push rbx
    push r12
    push r13
    push r14
    mov r12d, edi
    mov r13d, esi
    mov rbx, rdx
    movzx r14d, byte [rbx + 9]  ; disegno
    push rcx
    mov rdx, rbx                ; l'icona del catalogo o dei temi, se c'e'
    call k_appico
    pop rcx
    test rdx, rdx
    jz .draw
    mov edi, r12d
    mov esi, r13d
    test ecx, ecx
    mov ecx, 48
    jz .cat
    add esi, 2
    mov ecx, 16
.cat: call k_blitn
    jmp .r
.draw: test ecx, ecx
    jnz .small
    cmp r14d, IK_FOLDER
    je .folder
    cmp r14d, IK_PAGE
    je .page
    mov r8d, [rbx + 12]
    cmp r14d, IK_TERM
    jne .t1
    mov r8d, 0x263238
.t1: cmp r14d, IK_BARS
    jne .t2
    mov r8d, C_HDR
.t2: lea edi, [r12 + 2]
    lea esi, [r13 + 2]
    mov edx, 44
    mov ecx, 44
    call fill
    cmp r14d, IK_TERM
    je .term
    cmp r14d, IK_BARS
    je .bars
    cmp r14d, IK_PHOTO
    je .photo
    cmp r14d, IK_NOTE
    je .note
    cmp r14d, IK_MAIL
    je .mail
    call app_letter
    lea edi, [r12 + 16]
    lea esi, [r13 + 8]
    mov edx, eax
    mov ecx, 0xFFFFFF
    call glyph2x
    jmp .r
.term: lea edi, [r12 + 8]
    lea esi, [r13 + 8]
    mov edx, '>'
    mov ecx, 0x7DCB82
    call glyph2x
    lea edi, [r12 + 24]
    lea esi, [r13 + 8]
    mov edx, '_'
    mov ecx, 0x7DCB82
    call glyph2x
    jmp .r
.mail: lea eax, [r12 + 8]           ; la busta e la sua piega a V
    lea ecx, [r13 + 13]
    FILL eax, ecx, 32, 22, 0xFFFFFF
%assign k 0
%rep 8
    lea eax, [r12 + 9 + k * 2]
    lea ecx, [r13 + 14 + k * 2]
    FILL eax, ecx, 2, 2, 0x1C71D8
    lea eax, [r12 + 37 - k * 2]
    lea ecx, [r13 + 14 + k * 2]
    FILL eax, ecx, 2, 2, 0x1C71D8
%assign k k + 1
%endrep
    jmp .r
.bars: lea eax, [r12 + 10]
    lea ecx, [r13 + 28]
    FILL eax, ecx, 7, 12, 0xFFFFFF
    lea eax, [r12 + 20]
    lea ecx, [r13 + 14]
    FILL eax, ecx, 7, 26, 0xFFFFFF
    lea eax, [r12 + 30]
    lea ecx, [r13 + 22]
    FILL eax, ecx, 7, 18, 0xFFFFFF
    jmp .r
.photo: lea eax, [r12 + 8]       ; cornice bianca, cielo, sole, due montagne
    lea ecx, [r13 + 10]
    FILL eax, ecx, 32, 26, 0xFFFFFF
    lea eax, [r12 + 10]
    lea ecx, [r13 + 12]
    FILL eax, ecx, 28, 22, 0x8FD3F4
    lea eax, [r12 + 30]
    lea ecx, [r13 + 14]
    FILL eax, ecx, 4, 6, 0xF6D32D
    lea eax, [r12 + 29]
    lea ecx, [r13 + 15]
    FILL eax, ecx, 6, 4, 0xF6D32D
%assign k 0
%rep 12
    lea eax, [r12 + 19 - k]
    lea ecx, [r13 + 22 + k]
    FILL eax, ecx, 2 + 2 * k, 1, 0x3C8D40
%assign k k + 1
%endrep
%assign k 0
%rep 8
    lea eax, [r12 + 31 - k]
    lea ecx, [r13 + 26 + k]
%if k < 7
    FILL eax, ecx, 2 + 2 * k, 1, 0x2B6B30
%else
    FILL eax, ecx, 7 + k, 1, 0x2B6B30
%endif
%assign k k + 1
%endrep
    jmp .r
.note: lea eax, [r12 + 27]        ; asta, bandiera e testa ovale
    lea ecx, [r13 + 9]
    FILL eax, ecx, 3, 24, 0xFFFFFF
%assign k 0
%rep 4
    lea eax, [r12 + 30]
    lea ecx, [r13 + 9 + k * 2]
    FILL eax, ecx, 9 - k * 2, 2, 0xFFFFFF
%assign k k + 1
%endrep
    lea eax, [r12 + 36]
    lea ecx, [r13 + 15]
    FILL eax, ecx, 3, 6, 0xFFFFFF
%assign k 0
%rep 11
%if k == 0 || k == 10
%assign hw 3
%elif k == 1 || k == 9
%assign hw 5
%elif k == 2 || k == 8
%assign hw 6
%else
%assign hw 7
%endif
    lea eax, [r12 + 23 - hw]
    lea ecx, [r13 + 28 + k]
    FILL eax, ecx, 2 * hw, 1, 0xFFFFFF
%assign k k + 1
%endrep
    jmp .r
.page: lea eax, [r12 + 9]
    lea ecx, [r13 + 2]
    FILL eax, ecx, 30, 44, 0x88929C
    lea eax, [r12 + 10]
    lea ecx, [r13 + 3]
    FILL eax, ecx, 28, 42, 0xFFFFFF
%assign k 0
%rep 5
    lea eax, [r12 + 14]
    lea ecx, [r13 + 10 + k * 6]
    FILL eax, ecx, 20, 2, 0x88929C
%assign k k + 1
%endrep
    lea eax, [r12 + 14]          ; il cursore
    lea ecx, [r13 + 38]
    FILL eax, ecx, 2, 6, C_SEL
    jmp .r
.folder: lea eax, [r12 + 3]
    lea ecx, [r13 + 6]
    FILL eax, ecx, 18, 6, 0xD39A22
    lea eax, [r12 + 3]
    lea ecx, [r13 + 10]
    FILL eax, ecx, 42, 32, 0xD39A22
    lea eax, [r12 + 3]
    lea ecx, [r13 + 16]
    FILL eax, ecx, 42, 26, 0xF2C75C
    lea eax, [r12 + 3]
    lea ecx, [r13 + 16]
    FILL eax, ecx, 42, 2, 0xF8DC8E
    jmp .r
.small: cmp r14d, IK_FOLDER
    jne .s1
    mov edi, r12d
    mov esi, r13d
    mov edx, T_DIR
    call icon_small
    jmp .r
.s1: mov r8d, [rbx + 12]
    cmp r14d, IK_LETTER
    je .s2
    cmp r14d, IK_PHOTO
    jae .s2
    mov r8d, 0x263238
    cmp r14d, IK_TERM
    je .s2
    mov r8d, C_HDR
    cmp r14d, IK_BARS
    je .s2
    mov r8d, 0x6E7880
.s2: mov edi, r12d
    lea esi, [r13 + 2]
    mov edx, 16
    mov ecx, 16
    call fill
    call app_letter
    cmp r14d, IK_TERM
    jne .s3
    mov eax, '>'
.s3: lea edi, [r12 + 4]
    lea esi, [r13 + 2]
    mov edx, eax
    mov ecx, 0xFFFFFF
    call glyph
.r: pop r14
    pop r13
    pop r12
    pop rbx
    ret

; s_grow: edi = riga della griglia delle applicazioni
s_grow:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    imul r13d, edi, ACELLH
    add r13d, HB
    mov eax, [top]
    add eax, edi
    imul eax, [per]
    mov r14d, eax
    xor edi, edi
    mov esi, r13d
    mov edx, [winw]
    mov ecx, ACELLH
    mov r8d, 0xFFFFFF
    call fill
    xor r15d, r15d
.g: cmp r15d, [per]
    jae .r
    lea ebx, [r14 + r15]
    cmp ebx, [napps]
    jae .r
    mov ebp, ebx
    shl rbp, 5
    lea rax, [apps]
    add rbp, rax
    imul eax, r15d, CELLW
    add eax, [cellx0]
    mov [rsp], eax
    mov dword [rsp + 4], C_TEXT
    cmp ebx, [sel]
    jne .ic
    lea edi, [rax + 2]
    lea esi, [r13 + 2]
    mov edx, CELLW - 4
    mov ecx, ACELLH - 4
    mov r8d, C_SEL
    cmp byte [focused], 0
    jne .sf
    mov r8d, C_SELNF
.sf: call fill
    mov dword [rsp + 4], 0xFFFFFF
.ic: mov edi, [rsp]
    add edi, (CELLW - 48) / 2
    lea esi, [r13 + 6]
    mov rdx, rbp
    xor ecx, ecx
    call app_icon
    mov eax, [rbp]
    lea rdi, [apool + rax]
    push rdi
    call strlen
    mov ecx, eax
    pop rdx
    mov edi, [rsp]
    add edi, 4
    lea esi, [r13 + 58]
    mov r8d, [rsp + 4]
    mov r9d, CELLW - 8
    call draw_two
    inc r15d
    jmp .g
.r: add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; draw_two: edi = x, esi = y, rdx = byte, ecx = quanti, r8d = colore, r9d = larghezza:
;   centrato; se non ci sta, va a capo all'ultimo spazio utile (la seconda riga si taglia)
draw_two:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13d, esi
    mov rbx, rdx
    mov r14d, ecx
    mov r15d, r8d
    mov ebp, r9d
    call tw
    cmp eax, ebp
    jle .one
    mov ecx, r14d               ; l'ultimo spazio dopo cui la prima riga ci sta
.sp: dec ecx
    jle .one
    cmp byte [rbx + rcx], ' '
    jne .sp
    push rcx
    mov rdx, rbx
    call tw
    pop rcx
    cmp eax, ebp
    jg .sp
    push rcx
    mov edi, r12d
    mov esi, r13d
    mov rdx, rbx
    mov r8d, r15d
    mov r9d, ebp
    mov r10d, 1
    call draw_fit
    pop rcx
    lea rdx, [rbx + rcx + 1]
    sub r14d, ecx
    dec r14d
    mov ecx, r14d
    mov edi, r12d
    lea esi, [r13 + 16]
    jmp .fit
.one: mov edi, r12d
    mov esi, r13d
    mov rdx, rbx
    mov ecx, r14d
.fit: mov r8d, r15d
    mov r9d, ebp
    mov r10d, 1
    call draw_fit
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; item_get: eax = posizione -> eax = voce dell'indice, o APPBIT | applicazione (-1 se nessuna)
item_get:
    cmp dword [inpn], 0
    jne .l
    cmp eax, [napps]
    jae .none
    or eax, APPBIT
    ret
.l: cmp eax, [nam]
    jae .idx
    lea rcx, [amatch]
    mov eax, [rcx + rax * 4]
    or eax, APPBIT
    ret
.idx: sub eax, [nam]
    jmp res_get
.none: mov eax, -1
    ret

; app_launch: eax = applicazione -> la avvia (dal suo comando, senza i codici %f %u...)
app_launch:
    push rbx
    push r12
    mov ebx, eax
    shl rbx, 5
    lea rax, [apps]
    add rbx, rax
    mov eax, [rbx + 4]
    lea rsi, [apool + rax]
    lea rdi, [abuf]
    mov ecx, 500
.cp: lodsb
    stosb
    test al, al
    jz .tk
    loop .cp
    mov byte [rdi], 0
.tk: lea rsi, [abuf]            ; in parole
    xor r12d, r12d
.w: cmp byte [rsi], ' '
    jne .w1
    mov byte [rsi], 0
    inc rsi
    jmp .w
.w1: cmp byte [rsi], 0
    je .go
    mov al, ' '                 ; fine della parola: spazio (o virgolette)
    cmp byte [rsi], '"'
    jne .w2
    inc rsi
    mov al, '"'
.w2: cmp byte [rsi], '%'        ; %f %u %F %U ...: via
    je .skip
    cmp r12d, 8
    jae .skip
    lea rdx, [tokp]
    mov [rdx + r12 * 8], rsi
    inc r12d
.skip: cmp byte [rsi], 0
    je .go
    cmp [rsi], al
    je .we
    inc rsi
    jmp .skip
.we: mov byte [rsi], 0
    inc rsi
    jmp .w
.go: test r12d, r12d
    jz .r
    mov rdi, [tokp]             ; Firefox (anche /usr/lib/firefox/firefox): col suo
    mov rsi, rdi                ; script di avvio, se c'e'
.bn: lodsb
    test al, al
    jz .bd
    cmp al, '/'
    jne .bn
    mov rdi, rsi
    jmp .bn
.bd: lea rsi, [s_firefox]
    call strcmp
    jnz .nf
    call ff_script
    test rax, rax
    jz .nf
    mov [argv + 8], rax
    lea rax, [s_sh]
    mov [argv], rax
    mov qword [argv + 16], 0
    jmp .spawn
.nf: lea rdi, [argv]
    test byte [rbx + 8], 1      ; da terminale: frogterm -e sh -c "...; read" comando...
    jz .args
    lea rax, [s_term]
    mov [rdi], rax
    lea rax, [s_e]
    mov [rdi + 8], rax
    lea rax, [s_sh]
    mov [rdi + 16], rax
    lea rax, [s_c]
    mov [rdi + 24], rax
    lea rax, [s_hold]
    mov [rdi + 32], rax
    add rdi, 40
.args: lea rsi, [tokp]
    mov ecx, r12d
    rep movsq
    mov qword [rdi], 0
.spawn: call spawn
    mov byte [running], 0
.r: pop r12
    pop rbx
    ret

; ================================================================ ninfea
; ninfea [file]: l'editor di testo (stagno lanciato col nome "ninfea").
; Il testo sta in un gap buffer: [0, g0) e [g1, EBSZ), il buco e' il cursore;
; scrivere e cancellare spostano solo il buco. Righe del cursore e della cima
; contate a ogni passo, mai ricontando il file. Font a larghezza fissa.
; Annulla: un registro di inserimenti e cancellazioni (battute consecutive
; insieme). Appunti interni al programma.

; e_len: -> rax = lunghezza del testo
e_len:
    mov rax, [eg0]
    add rax, EBSZ
    sub rax, [eg1]
    ret

; e_at: rsi = posizione -> eax = byte (0 oltre la fine). Tocca solo rax.
e_at:
    cmp rsi, [eg0]
    jae .b
    mov rax, [eb]
    movzx eax, byte [rax + rsi]
    ret
.b: mov rax, rsi
    sub rax, [eg0]
    add rax, [eg1]
    cmp rax, EBSZ
    jae .z
    add rax, [eb]
    movzx eax, byte [rax]
    ret
.z: xor eax, eax
    ret

; e_cnt: rsi = byte, rcx = quanti -> rax = quanti "\n" (rsi, rcx restano)
e_cnt:
    push rsi
    push rcx
    xor eax, eax
    test rcx, rcx
    jz .d
.l: cmp byte [rsi], 10
    jne .n
    inc rax
.n: inc rsi
    dec rcx
    jnz .l
.d: pop rcx
    pop rsi
    ret

; e_move: rdi = nuova posizione del cursore (il buco va li')
e_move:
    mov rax, [eg0]
    cmp rdi, rax
    je .r
    jb .back
    mov rcx, rdi                ; avanti: [g1, g1+d) -> [g0, g0+d)
    sub rcx, rax
    mov rsi, [eb]
    add rsi, [eg1]
    call e_cnt
    add [e_line], rax
    mov rdi, [eb]
    add rdi, [eg0]
    add [eg0], rcx
    add [eg1], rcx
    rep movsb
.r: ret
.back: mov rcx, rax             ; indietro: [pos, g0) -> [g1-d, g1), copiando dalla fine
    sub rcx, rdi
    mov rsi, [eb]
    add rsi, rdi
    call e_cnt
    sub [e_line], rax
    sub [eg0], rcx
    sub [eg1], rcx
    mov rdi, [eb]
    add rdi, [eg1]
    lea rsi, [rsi + rcx - 1]
    lea rdi, [rdi + rcx - 1]
    std
    rep movsb
    cld
    ret

; e_ro_msg: -> zf = 0 (e un messaggio) se il file e' di sola lettura
e_ro_msg:
    cmp byte [e_ro], 0
    je .r
    call sb_reset
    lea rsi, [s_ero]
    call sb_str
    mov dword [msgcol], C_ERR
    call set_msg
    test rsp, rsp
.r: ret

; e_insert: rsi = byte, rcx = quanti, edx = 1 per registrarlo (annulla)
e_insert:
    push rbx
    push rsi
    push rcx
    push rdx
    call e_ro_msg
    pop rdx
    pop rcx
    pop rsi
    jnz .r
    mov rax, [eg1]
    sub rax, [eg0]
    cmp rcx, rax
    jbe .ok
    call sb_reset
    lea rsi, [s_ebig]
    call sb_str
    mov dword [msgcol], C_ERR
    call set_msg
    jmp .r
.ok: test edx, edx
    jz .nl
    push rsi
    push rcx
    mov rdi, [eg0]
    call undo_ins
    pop rcx
    pop rsi
.nl: call e_cnt
    add [e_line], rax
    add [e_nl], rax
    mov rbx, [eg0]              ; prima della cima: la cima si sposta
    cmp rbx, [e_top]
    jae .cp
    add [e_top], rcx
    add [e_tl], rax
.cp: mov rdi, [eb]
    add rdi, [eg0]
    add [eg0], rcx
    rep movsb
    mov byte [e_mod], 1
.r: pop rbx
    ret

; e_del: rdi = posizione, rcx = quanti, edx = 1 per registrarlo
e_del:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rcx
    mov r13d, edx
    call e_ro_msg
    jnz .r
    test r12, r12
    jz .r
    mov rdi, rbx
    call e_move
    mov rsi, [eb]
    add rsi, [eg1]
    mov rcx, r12
    call e_cnt
    sub [e_nl], rax
    test r13d, r13d
    jz .nl
    push rax
    mov rdi, rbx
    mov rsi, [eb]
    add rsi, [eg1]
    mov rcx, r12
    call undo_del
    pop rax
.nl: add [eg1], r12
    mov byte [e_mod], 1
    lea rcx, [rbx + r12]        ; la cima: prima, dentro o dopo cio' che sparisce
    cmp rcx, [e_top]
    ja .in
    sub [e_top], r12
    sub [e_tl], rax
    jmp .r
.in: cmp rbx, [e_top]
    jae .r
    mov rsi, rbx
    call e_linestart
    mov [e_top], rax
    mov rax, [e_line]
    mov [e_tl], rax
.r: pop r13
    pop r12
    pop rbx
    ret

; --- annulla: record [tipo][pos][lunghezza][dati][lunghezza del record]
; undo_last: -> rax = record in cima (0 se nessuno). Tocca solo rax, r8, r9
; (chi la chiama ha ancora in rcx quanti byte registrare)
undo_last:
    mov rax, [undo_n]
    test rax, rax
    jz .r
    mov r8, [undo_p]
    mov r9d, [r8 + rax - 4]
    sub rax, r9
    add rax, r8
.r: ret

; undo_ins: rdi = posizione, rcx = quanti
undo_ins:
    cmp byte [in_redo], 0
    jne .k
    mov qword [redo_n], 0
.k: cmp byte [e_merge], 0
    je .new
    call undo_last
    test rax, rax
    jz .new
    cmp dword [rax], 1
    jne .new
    mov edx, [rax + 4]
    add edx, [rax + 8]
    cmp edx, edi
    jne .new
    add [rax + 8], ecx          ; continua l'inserimento di prima
    ret
.new: mov rax, [undo_n]
    add rax, 16
    cmp rax, UNDOSZ
    jbe .ok
    mov qword [undo_n], 0       ; pieno: la storia ricomincia
.ok: mov rax, [undo_p]
    add rax, [undo_n]
    mov dword [rax], 1
    mov [rax + 4], edi
    mov [rax + 8], ecx
    mov dword [rax + 12], 16
    add qword [undo_n], 16
    mov byte [e_merge], 1
    ret

; undo_del: rdi = posizione, rsi = byte cancellati, rcx = quanti
undo_del:
    cmp byte [in_redo], 0
    jne .k
    mov qword [redo_n], 0
.k: push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rcx
    mov rax, [undo_n]           ; ci sta?
    lea rax, [rax + r13 + 16]
    cmp rax, UNDOSZ
    jbe .fit
    mov qword [undo_n], 0
    lea rax, [r13 + 16]
    cmp rax, UNDOSZ
    ja .r                       ; troppo grande anche da solo: niente storia
.fit: cmp byte [e_mergd], 0
    je .new
    call undo_last
    test rax, rax
    jz .new
    cmp dword [rax], 2
    jne .new
    mov edx, [rax + 4]
    cmp rdx, rbx
    je .app                     ; Canc: stessa posizione, in coda
    lea rcx, [rbx + r13]
    cmp rcx, rdx
    jne .new
    ; Backspace: i byte nuovi vanno davanti a quelli del record
    mov r8, rax
    mov ecx, [r8 + 8]
    add ecx, 4                  ; dati + chiusura si spostano di r13
    lea rsi, [r8 + 12 + rcx - 1]
    lea rdi, [rsi + r13]
    std
    rep movsb
    cld
    lea rdi, [r8 + 12]
    mov rsi, r12
    mov rcx, r13
    rep movsb
    mov [r8 + 4], ebx
    add [r8 + 8], r13d
    mov eax, [r8 + 8]
    add eax, 16
    mov ecx, [r8 + 8]
    mov [r8 + 12 + rcx], eax
    add [undo_n], r13
    jmp .r
.app: mov r8, rax
    mov ecx, [r8 + 8]
    lea rdi, [r8 + 12 + rcx]    ; al posto della chiusura
    mov rsi, r12
    mov rcx, r13
    rep movsb
    add [r8 + 8], r13d
    mov eax, [r8 + 8]
    add eax, 16
    mov [rdi], eax
    add [undo_n], r13
    jmp .r
.new: mov rax, [undo_p]
    add rax, [undo_n]
    mov dword [rax], 2
    mov [rax + 4], ebx
    mov [rax + 8], r13d
    lea rdi, [rax + 12]
    mov rsi, r12
    mov rcx, r13
    rep movsb
    lea eax, [r13 + 16]
    mov [rdi], eax
    add [undo_n], rax
    mov byte [e_mergd], 1
.r: pop r13
    pop r12
    pop rbx
    ret

; --- righe e colonne
; e_linestart: rsi = posizione -> rax = inizio della sua riga
e_linestart:
    mov rcx, rsi
.l: test rcx, rcx
    jz .d
    lea rsi, [rcx - 1]
    call e_at
    cmp eax, 10
    je .d
    dec rcx
    jmp .l
.d: mov rax, rcx
    ret

; e_lineend: rsi = posizione -> rax = il suo "\n" (o la fine)
e_lineend:
    push rbx
    mov rbx, rsi
    call e_len
    mov rcx, rax
.l: cmp rbx, rcx
    jae .d
    mov rsi, rbx
    call e_at
    cmp eax, 10
    je .d
    inc rbx
    jmp .l
.d: mov rax, rbx
    pop rbx
    ret

; e_next / e_prev: rsi = posizione -> rax = carattere dopo / prima (UTF-8 intero)
e_next:
    push rbx
    lea rbx, [rsi + 1]
    call e_len
    mov rcx, rax
.l: cmp rbx, rcx
    jae .d
    mov rsi, rbx
    call e_at
    and eax, 0xC0
    cmp eax, 0x80
    jne .d
    inc rbx
    jmp .l
.d: mov rax, rbx
    pop rbx
    ret
e_prev:
    mov rcx, rsi
.l: test rcx, rcx
    jz .d
    dec rcx
    mov rsi, rcx
    call e_at
    and eax, 0xC0
    cmp eax, 0x80
    je .l
.d: mov rax, rcx
    ret

; e_col: rsi = posizione -> eax = colonna sullo schermo (tab ogni 8)
e_col:
    push rbx
    push r12
    mov rbx, rsi
    call e_linestart
    mov rsi, rax
    xor r12d, r12d
.l: cmp rsi, rbx
    jae .d
    call e_at
    inc rsi
    cmp eax, 9
    jne .n
    add r12d, 8
    and r12d, -8
    jmp .l
.n: and eax, 0xC0
    cmp eax, 0x80
    je .l
    inc r12d
    jmp .l
.d: mov eax, r12d
    pop r12
    pop rbx
    ret

; e_atcol: rsi = inizio di una riga, edx = colonna -> rax = posizione li' (o fine riga)
e_atcol:
    push rbx
    push r12
    push r13
    mov rbx, rsi
    xor r12d, r12d
    mov r13d, edx
    call e_len
    mov r8, rax
.l: cmp r12d, r13d
    jae .d
    cmp rbx, r8
    jae .d
    mov rsi, rbx
    call e_at
    cmp eax, 10
    je .d
    lea ecx, [r12 + 1]
    cmp eax, 9
    jne .w
    lea ecx, [r12 + 8]
    and ecx, -8
.w: mov r12d, ecx
    mov rsi, rbx
    push r8
    call e_next
    pop r8
    mov rbx, rax
    jmp .l
.d: mov rax, rbx
    pop r13
    pop r12
    pop rbx
    ret

; e_ch: rsi = posizione -> eax = carattere del font, rsi = dopo (UTF-8)
e_ch:
    call e_at
    inc rsi
    cmp eax, 0x80
    jb .r
    cmp eax, 0xC0
    jb .bad
    mov edx, eax
    mov ecx, 1
    and edx, 31
    cmp eax, 0xE0
    jb .c
    mov ecx, 2
    and edx, 15
    cmp eax, 0xF0
    jb .c
    mov ecx, 3
    and edx, 7
.c: call e_at
    mov r9d, eax
    and r9d, 0xC0
    cmp r9d, 0x80
    jne .bad
    inc rsi
    shl edx, 6
    and eax, 63
    or edx, eax
    dec ecx
    jnz .c
    lea r9, [umap]
.u: movzx eax, word [r9]
    test eax, eax
    jz .bad
    add r9, 4
    cmp eax, edx
    jne .u
    movzx eax, word [r9 - 2]
.r: ret
.bad: mov eax, '?'
    ret

; e_metrics: larghezza dei numeri di riga, colonne visibili
e_metrics:
    mov rax, [e_nl]
    mov ecx, 1
    mov r8d, 10
.l: cmp rax, 10
    jb .d
    xor edx, edx
    div r8
    inc ecx
    jmp .l
.d: cmp ecx, 2
    jae .g
    mov ecx, 2
.g: shl ecx, 3
    add ecx, 16
    mov [e_gw], ecx
    mov eax, [winw]
    sub eax, ecx
    sub eax, 16
    shr eax, 3
    cmp eax, 1
    jge .v
    mov eax, 1
.v: mov [e_cvis], eax
    ret

; --- segmenti: con l'a capo automatico una riga del file e' fatta di piu' righe
; dello schermo (segmenti), spezzate tra le parole; senza, segmento = riga.
; e_segend: rsi = inizio di un segmento -> rax = fine, edx = 1 se finisce col "\n" (o col file)
e_segend:
    cmp byte [e_wrap], 0
    jne .w
    call e_lineend
    mov edx, 1
    ret
.w: push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rsi
    mov r12, rsi
    xor r13d, r13d              ; colonna
    mov r14, -1                 ; ultimo spazio
    call e_len
    mov r15, rax
.l: cmp rbx, r15
    jae .hard
    mov rsi, rbx
    call e_at
    cmp eax, 10
    je .hard
    mov ecx, 1
    cmp eax, 9
    jne .w1
    lea ecx, [r13 + 8]
    and ecx, -8
    sub ecx, r13d
    jmp .w2
.w1: mov edx, eax
    and edx, 0xC0
    cmp edx, 0x80
    jne .w2
    xor ecx, ecx                ; dentro un carattere UTF-8
.w2: lea edx, [r13 + rcx]
    cmp edx, [e_cvis]
    jle .fit
    cmp rbx, r12
    je .fit                     ; almeno un carattere per riga
    xor edx, edx                ; non ci sta: dopo l'ultimo spazio, o qui
    mov rax, rbx
    cmp r14, -1
    je .ret
    lea rax, [r14 + 1]
    jmp .ret
.fit: cmp eax, ' '
    jne .ns
    mov r14, rbx
.ns: mov r13d, edx
    inc rbx
    jmp .l
.hard: mov rax, rbx
    mov edx, 1
.ret: pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; e_nextseg: rsi = segmento -> rax = il prossimo (-1 se nessuno), edx = 1 se e' una riga nuova
e_nextseg:
    call e_segend
    test edx, edx
    jz .r
    push rax
    call e_len
    pop rcx
    cmp rcx, rax
    jae .none
    lea rax, [rcx + 1]
    mov edx, 1
.r: ret
.none: mov rax, -1
    ret

; e_prevseg: rsi = segmento -> rax = quello prima (-1 se nessuno), edx = 1 se di un'altra riga
e_prevseg:
    test rsi, rsi
    jz .none
    push rbx
    push r12
    mov rbx, rsi
    lea rsi, [rbx - 1]
    call e_at
    xor r12d, r12d
    cmp eax, 10
    jne .mid
    mov r12d, 1                 ; inizio di riga: l'ultimo segmento della riga prima
    lea rsi, [rbx - 1]
    call e_linestart
    jmp .scan
.mid: mov rsi, rbx
    call e_linestart
.scan: mov rsi, rax
.l: push rsi
    call e_segend
    pop rcx
    test edx, edx
    jnz .last
    cmp rax, rbx
    jae .last
    mov rsi, rax
    jmp .l
.last: mov rax, rcx
    mov edx, r12d
    pop r12
    pop rbx
    ret
.none: mov rax, -1
    xor edx, edx
    ret

; e_segof: rsi = posizione -> rax = inizio del segmento che la contiene
e_segof:
    push rbx
    mov rbx, rsi
    call e_linestart
    mov rsi, rax
.l: push rsi
    call e_segend
    pop rcx
    test edx, edx
    jnz .r
    cmp rbx, rax
    jb .r
    mov rsi, rax
    jmp .l
.r: mov rax, rcx
    pop rbx
    ret

; e_segcol: rsi = segmento, rdi = posizione -> eax = colonna dentro il segmento
e_segcol:
    xor ecx, ecx
.l: cmp rsi, rdi
    jae .d
    call e_at
    inc rsi
    cmp eax, 9
    jne .n
    add ecx, 8
    and ecx, -8
    jmp .l
.n: and eax, 0xC0
    cmp eax, 0x80
    je .l
    inc ecx
    jmp .l
.d: mov eax, ecx
    ret

; e_atcol2: rsi = segmento, edx = colonna -> rax = posizione (dentro il segmento)
e_atcol2:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rsi
    mov r15, rsi
    mov r13d, edx
    call e_segend
    mov r14, rax                ; fine
    mov r12d, edx               ; dura?
    xor ecx, ecx
.l: cmp ecx, r13d
    jae .d
    cmp rbx, r14
    jae .d
    mov rsi, rbx
    call e_at
    lea edx, [rcx + 1]
    cmp eax, 9
    jne .w
    lea edx, [rcx + 8]
    and edx, -8
.w: mov ecx, edx
    push rcx
    mov rsi, rbx
    call e_next
    pop rcx
    mov rbx, rax
    jmp .l
.d: cmp rbx, r14                ; a capo morbido: si resta prima dello spazio finale
    jb .r
    test r12d, r12d
    jnz .r
    cmp r14, r15
    je .r
    mov rsi, r14
    call e_prev
    mov rbx, rax
.r: mov rax, rbx
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; e_up / e_down: una riga dello schermo su o giu', alla colonna voluta
e_wantcol:
    cmp qword [e_want], -1
    jne .r
    mov rsi, [eg0]
    call e_segof
    mov rsi, rax
    mov rdi, [eg0]
    call e_segcol
    mov [e_want], rax
.r: ret
e_up:
    call e_wantcol
    mov rsi, [eg0]
    call e_segof
    mov rsi, rax
    call e_prevseg
    cmp rax, -1
    je .top
    mov rsi, rax
    mov edx, [e_want]
    call e_atcol2
    mov rdi, rax
    jmp e_move
.top: xor edi, edi
    jmp e_move
e_down:
    call e_wantcol
    mov rsi, [eg0]
    call e_segof
    mov rsi, rax
    call e_nextseg
    cmp rax, -1
    je .end
    mov rsi, rax
    mov edx, [e_want]
    call e_atcol2
    mov rdi, rax
    jmp e_move
.end: call e_len
    mov rdi, rax
    jmp e_move

; e_center: la riga del cursore a meta' della finestra
e_center:
    push rbx
    push r12
    call e_metrics
    call rows_full
    shr eax, 1
    mov r12d, eax
    mov rsi, [eg0]
    call e_segof
    mov rbx, rax
    mov rax, [e_line]
    mov [e_tl], rax
.l: test r12d, r12d
    jz .d
    mov rsi, rbx
    call e_prevseg
    cmp rax, -1
    je .d
    mov rbx, rax
    test edx, edx
    jz .n
    dec qword [e_tl]
.n: dec r12d
    jmp .l
.d: mov [e_top], rbx
    pop r12
    pop rbx
    ret

; e_fix_view: la vista segue il cursore
e_fix_view:
    push rbx
    push r12
    push r13
    call e_metrics
    cmp byte [e_wrap], 0
    je .hz
    mov dword [e_left], 0
    jmp .v
.hz: mov rsi, [eg0]              ; senza a capo: in orizzontale
    call e_col
    mov ecx, [e_left]
    cmp eax, ecx
    jae .h2
    sub eax, 8
    jns .h1
    xor eax, eax
.h1: mov [e_left], eax
    jmp .v
.h2: add ecx, [e_cvis]
    cmp eax, ecx
    jb .v
    sub eax, [e_cvis]
    add eax, 8
    mov [e_left], eax
.v: call rows_full
    mov r12d, eax
    mov rsi, [eg0]
    call e_segof
    mov rbx, rax                ; il segmento del cursore
    cmp rbx, [e_top]
    jb .totop
    mov rsi, [e_top]            ; e' tra quelli visibili?
    xor r13d, r13d
.f: cmp rsi, rbx
    je .r
    inc r13d
    cmp r13d, r12d
    jae .bottom
    call e_nextseg
    cmp rax, -1
    je .bottom
    cmp rax, rbx
    ja .bottom
    mov rsi, rax
    jmp .f
.totop: mov [e_top], rbx
    mov rax, [e_line]
    mov [e_tl], rax
    jmp .r
.bottom: mov [e_top], rbx       ; sotto: il cursore nell'ultima riga
    mov rax, [e_line]
    mov [e_tl], rax
    dec r12d
.b: test r12d, r12d
    jle .r
    mov rsi, [e_top]
    call e_prevseg
    cmp rax, -1
    je .r
    mov [e_top], rax
    test edx, edx
    jz .b1
    dec qword [e_tl]
.b1: dec r12d
    jmp .b
.r: pop r13
    pop r12
    pop rbx
    ret

; e_scroll: edi = righe (rotella): si muove la vista, non il cursore
e_scroll:
    push rbx
    mov ebx, edi
.l: test ebx, ebx
    jz .d
    mov rsi, [e_top]
    js .up
    call e_nextseg
    cmp rax, -1
    je .d
    mov [e_top], rax
    add [e_tl], rdx
    dec ebx
    jmp .l
.up: call e_prevseg
    cmp rax, -1
    je .d
    mov [e_top], rax
    sub [e_tl], rdx
    inc ebx
    jmp .l
.d: or dword [dirt], D_ALL
    pop rbx
    ret

; e_prep: prima di disegnare: i segmenti di ogni riga dello schermo, il cursore
e_prep:
    push rbx
    push r12
    push r13
    push r14
    push r15
    call e_metrics
    cmp byte [e_wrap], 0
    je .nw
    mov dword [e_left], 0
    mov rsi, [e_top]            ; la cima comincia un segmento (la larghezza cambia)
    call e_segof
    mov [e_top], rax
.nw: call rows_draw
    mov r12d, eax
    mov rbx, [e_top]
    mov r13, [e_tl]
    mov r15d, 1                 ; il segmento comincia una riga?
    test rbx, rbx
    jz .f0
    lea rsi, [rbx - 1]
    call e_at
    cmp eax, 10
    je .f0
    xor r15d, r15d
.f0: xor r14d, r14d
.l: cmp r14d, r12d
    ja .cur
    lea rcx, [lstart]
    cmp rbx, -1
    jne .v
    mov qword [rcx + r14 * 8], -1
    jmp .n
.v: mov [rcx + r14 * 8], rbx
    lea rcx, [lnum]
    mov [rcx + r14 * 8], r13
    lea rcx, [lfirst]
    mov [rcx + r14], r15b
    mov rsi, rbx
    call e_segend
    lea rcx, [send]
    mov [rcx + r14 * 8], rax
    lea rcx, [shard]
    mov [rcx + r14], dl
    xor r15d, r15d
    test edx, edx
    jz .soft
    mov rbx, rax
    call e_len
    cmp rbx, rax
    jae .end
    inc rbx
    inc r13
    mov r15d, 1
    jmp .n
.end: mov rbx, -1
    jmp .n
.soft: mov rbx, rax
.n: inc r14d
    jmp .l
.cur: mov dword [e_crow], -1    ; in quale riga e' il cursore
    mov rdi, [eg0]
    xor r14d, r14d
.c: cmp r14d, r12d
    ja .r
    lea rcx, [lstart]
    mov rsi, [rcx + r14 * 8]
    cmp rsi, -1
    je .r
    cmp rdi, rsi
    jb .cn
    lea rcx, [send]
    mov rax, [rcx + r14 * 8]
    cmp rdi, rax
    jb .hit
    jne .cn
    lea rcx, [shard]
    cmp byte [rcx + r14], 0
    jne .hit
.cn: inc r14d
    jmp .c
.hit: mov [e_crow], r14d
    call e_segcol
    mov [e_ccol], eax
.r: pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; e_row: edi = riga dello schermo
e_row:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 56                 ; sel [0] [8], fine [16], dopo [24], car [32], largh [36], riga [40], colori [48]
    mov r12d, edi
    imul r13d, edi, LINEH
    add r13d, HB
    call e_sel
    jnz .s
    mov rax, -1
    mov rdx, rax
.s: mov [rsp], rax
    mov [rsp + 8], rdx
    mov r8d, 0xFFFFFF
    cmp r12d, [e_crow]
    jne .bg
    mov r8d, C_ODD
.bg: mov edi, [e_gw]
    mov esi, r13d
    mov edx, [winw]
    sub edx, edi
    mov ecx, LINEH
    call fill
    xor edi, edi
    mov esi, r13d
    mov edx, [e_gw]
    mov ecx, LINEH
    mov r8d, C_SIDE
    call fill
    lea rax, [lstart]
    mov rbx, [rax + r12 * 8]
    cmp rbx, -1
    je .r
    lea rax, [send]
    mov rax, [rax + r12 * 8]
    mov [rsp + 16], rax
    lea rax, [lfirst]           ; il numero, solo sulla prima riga dello schermo
    cmp byte [rax + r12], 0
    je .hl
    call sb_reset
    lea rax, [lnum]
    mov rax, [rax + r12 * 8]
    inc rax
    call sb_num
    mov edi, [e_gw]
    sub edi, 8
    mov eax, [sbn]
    shl eax, 3
    sub edi, eax
    lea esi, [r13 + 1]
    lea rdx, [sbuf]
    mov ecx, [sbn]
    mov r8d, C_DIM
    cmp r12d, [e_crow]
    jne .num
    mov r8d, C_TEXT
.num: call e_mono
.hl: mov qword [rsp + 48], 0    ; i colori della sintassi
    cmp byte [e_lang], 0
    je .go
    mov rsi, rbx
    call e_linestart
    mov [rsp + 40], rax
    mov rsi, rax
    mov rdx, [rsp + 16]
    call e_hl
    mov [rsp + 48], rax
.go: xor r14d, r14d
    mov ebp, [e_gw]
    add ebp, 8
.c: cmp rbx, [rsp + 16]
    jae .tail
    mov rsi, rbx
    call e_at
    mov ecx, 1
    cmp eax, 9
    jne .ch
    lea ecx, [r14 + 8]
    and ecx, -8
    sub ecx, r14d
    mov dword [rsp + 32], ' '
    lea rax, [rbx + 1]
    mov [rsp + 24], rax
    jmp .w
.ch: mov rsi, rbx
    push rcx
    call e_ch
    pop rcx
    mov [rsp + 32], eax
    mov [rsp + 24], rsi
.w: mov [rsp + 36], ecx
    mov eax, [e_left]
    add eax, [e_cvis]
    cmp r14d, eax
    jae .tail
    lea eax, [r14 + rcx]
    cmp eax, [e_left]
    jbe .nx
    mov edi, r14d
    sub edi, [e_left]
    jns .x
    xor edi, edi
.x: shl edi, 3
    add edi, ebp
    mov r15d, edi
    cmp rbx, [rsp]
    jb .g
    cmp rbx, [rsp + 8]
    jae .g
    mov esi, r13d
    mov edx, [rsp + 36]
    shl edx, 3
    mov ecx, LINEH
    mov r8d, C_SELTX
    call fill
.g: mov edx, [rsp + 32]
    cmp edx, ' '
    je .nx
    mov ecx, C_TEXT
    cmp qword [rsp + 48], 0
    je .gl
    mov rax, rbx
    sub rax, [rsp + 40]
    lea rcx, [hlbuf]
    movzx eax, byte [rcx + rax]
    lea rcx, [hlcol]
    mov ecx, [rcx + rax * 4]
.gl: mov edi, r15d
    lea esi, [r13 + 1]
    call glyph
.nx: add r14d, [rsp + 36]
    mov rbx, [rsp + 24]
    jmp .c
.tail: lea rax, [shard]         ; il "\n" selezionato: un segno
    cmp byte [rax + r12], 0
    je .cur
    cmp rbx, [rsp]
    jb .cur
    cmp rbx, [rsp + 8]
    jae .cur
    mov edi, r14d
    sub edi, [e_left]
    js .cur
    cmp edi, [e_cvis]
    jae .cur
    shl edi, 3
    add edi, ebp
    mov esi, r13d
    mov edx, 6
    mov ecx, LINEH
    mov r8d, C_SELTX
    call fill
.cur: cmp r12d, [e_crow]
    jne .r
    cmp byte [focused], 0
    je .r
    mov edi, [e_ccol]
    sub edi, [e_left]
    js .r
    cmp edi, [e_cvis]
    ja .r
    shl edi, 3
    add edi, ebp
    dec edi
    lea esi, [r13 + 1]
    mov edx, 2
    mov ecx, 16
    mov r8d, C_TEXT
    call fill
.r: add rsp, 56
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; --- colori della sintassi: una riga per volta, dal suo inizio
; e_hl: rsi = inizio della riga, rdx = fin dove serve -> eax = 1 (hlbuf pronto) o 0
e_hl:
    mov rcx, rdx
    sub rcx, rsi
    cmp rcx, HLMAX
    ja .no
    push rbx
    push r12
    mov rbx, rsi
    mov r12, rcx
    lea rdi, [hltxt]
    xor ecx, ecx
.cp: cmp rcx, r12
    jae .lex
    lea rsi, [rbx + rcx]
    call e_at
    mov [rdi + rcx], al
    inc rcx
    jmp .cp
.lex: mov rdi, r12
    call e_lex
    pop r12
    pop rbx
    mov eax, 1
    ret
.no: xor eax, eax
    ret

; wordch: eax = byte -> zf = 0 se lettera, cifra o _
wordch:
    cmp eax, '_'
    je .y
    cmp eax, 0x80               ; le lettere accentate
    jae .y
    push rax
    or eax, 32
    sub eax, 'a'
    cmp eax, 26
    pop rax
    jb .y
    push rax
    sub eax, '0'
    cmp eax, 10
    pop rax
    jb .y
    cmp eax, eax
    ret
.y: test rsp, rsp
    ret

; e_lex: hltxt[0..rdi) -> hlbuf (0 testo, 1 commento, 2 stringa, 3 numero, 4 parola chiave)
e_lex:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    lea rbx, [hltxt]
    lea rbp, [hlbuf]
    mov r12, rdi
    xor r13d, r13d
    movzx r14d, byte [e_lang]
    mov rdi, rbp                ; tutto testo, poi si colora
    mov rcx, r12
    xor eax, eax
    rep stosb
    cmp r14d, L_MD              ; Markdown: i titoli
    jne .l
    test r12, r12
    jz .done
    cmp byte [rbx], '#'
    jne .done
    mov r15d, 4
    jmp .rest
.l: cmp r13, r12
    jae .done
    movzx eax, byte [rbx + r13]
    lea rdx, [r13 + 1]          ; il byte dopo (0 oltre la fine)
    xor ecx, ecx
    cmp rdx, r12
    jae .nb
    movzx ecx, byte [rbx + rdx]
.nb: cmp r14d, L_C
    jne .k1
    cmp eax, '/'
    jne .str
    cmp ecx, '/'
    je .com
    cmp ecx, '*'
    je .block
    jmp .str
.k1: cmp r14d, L_SH
    jne .k2
    cmp eax, '#'
    jne .str
    test r13, r13               ; # all'inizio o dopo uno spazio
    jz .com
    movzx edx, byte [rbx + r13 - 1]
    cmp edx, ' '
    je .com
    cmp edx, 9
    je .com
    jmp .str
.k2: cmp r14d, L_ASM
    jne .k3
    cmp eax, ';'
    je .com
    jmp .str
.k3: cmp r14d, L_HTML
    jne .str
    cmp eax, '<'
    je .tag
    jmp .next                   ; HTML: fuori dai tag e' testo
.com: mov r15d, 1
.rest: mov rcx, r13             ; fino alla fine della riga
.rf: cmp rcx, r12
    jae .done
    mov [rbp + rcx], r15b
    inc rcx
    jmp .rf
.block: mov byte [rbp + r13], 1 ; /* ... */ (dentro la riga)
    mov byte [rbp + r13 + 1], 1
    add r13, 2
.bl: cmp r13, r12
    jae .done
    mov byte [rbp + r13], 1
    cmp byte [rbx + r13], '*'
    jne .bn
    lea rdx, [r13 + 1]
    cmp rdx, r12
    jae .bn
    cmp byte [rbx + rdx], '/'
    jne .bn
    mov byte [rbp + rdx], 1
    add r13, 2
    jmp .l
.bn: inc r13
    jmp .bl
.str: cmp eax, '"'
    je .s0
    cmp eax, 39                 ; '
    jne .numw
.s0: mov edx, eax               ; fino alla stessa virgoletta (con \ davanti non conta)
    mov byte [rbp + r13], 2
    inc r13
.sl: cmp r13, r12
    jae .done
    mov byte [rbp + r13], 2
    movzx eax, byte [rbx + r13]
    inc r13
    cmp eax, '\'
    jne .se
    cmp r13, r12
    jae .done
    mov byte [rbp + r13], 2
    inc r13
    jmp .sl
.se: cmp eax, edx
    jne .sl
    jmp .l
.numw: test r13, r13            ; inizio di una parola?
    jz .ws
    push rax
    movzx eax, byte [rbx + r13 - 1]
    call wordch
    pop rax
    jnz .next
.ws: mov edx, eax
    sub edx, '0'
    cmp edx, 10
    jb .num
    cmp eax, '%'                ; NASM: %macro, %define...
    jne .w1
    cmp r14d, L_ASM
    je .word
.w1: cmp eax, '#'               ; C: #include, #define...
    jne .w2
    cmp r14d, L_C
    je .word
.w2: call wordch
    jz .next
.word: mov rcx, r13             ; la parola: [r13, rcx)
    inc rcx
.wl: cmp rcx, r12
    jae .we
    movzx eax, byte [rbx + rcx]
    call wordch
    jz .we
    inc rcx
    jmp .wl
.we: mov rdx, rcx
    sub rdx, r13                ; lunghezza
    xor r15d, r15d
    cmp r14d, L_C
    jne .kw
    cmp byte [rbx + r13], '#'
    jne .kw
    mov r15d, 4
    jmp .wf
.kw: push rcx
    call kw_find
    pop rcx
    jz .wf
    mov r15d, 4
.wf: mov [rbp + r13], r15b
    inc r13
    cmp r13, rcx
    jb .wf
    jmp .l
.num: mov byte [rbp + r13], 3   ; numeri (anche 0x1F, 12px...)
    inc r13
    cmp r13, r12
    jae .done
    movzx eax, byte [rbx + r13]
    call wordch
    jnz .num
    jmp .l
.tag: mov rcx, r13              ; HTML: <!-- commento --> o <tag attributi>
    add rcx, 4
    cmp rcx, r12
    ja .tg
    cmp dword [rbx + r13], '<!--'
    jne .tg
.tc: cmp r13, r12
    jae .done
    mov byte [rbp + r13], 1
    lea rcx, [r13 + 3]
    cmp rcx, r12
    ja .tcn
    cmp word [rbx + r13], '--'
    jne .tcn
    cmp byte [rbx + r13 + 2], '>'
    jne .tcn
    mov byte [rbp + r13 + 1], 1
    mov byte [rbp + r13 + 2], 1
    add r13, 3
    jmp .l
.tcn: inc r13
    jmp .tc
.tg: cmp r13, r12
    jae .done
    movzx eax, byte [rbx + r13]
    cmp eax, '"'
    jne .tg1
    mov byte [rbp + r13], 2     ; un attributo tra virgolette
    inc r13
.tq: cmp r13, r12
    jae .done
    mov byte [rbp + r13], 2
    inc r13
    cmp byte [rbx + r13 - 1], '"'
    jne .tq
    jmp .tg
.tg1: mov byte [rbp + r13], 4
    inc r13
    cmp eax, '>'
    jne .tg
    jmp .l
.next: inc r13
    jmp .l
.done: pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; kw_find: rbx + r13 = parola, rdx = lunghezza, r14d = linguaggio -> zf = 0 se e' una parola chiave
kw_find:
    lea rsi, [kw_c]
    cmp r14d, L_C
    je .go
    lea rsi, [kw_sh]
    cmp r14d, L_SH
    je .go
    lea rsi, [kw_asm]
    cmp r14d, L_ASM
    je .go
    cmp eax, eax
    ret
.go: cmp byte [rsi], 0
    je .no
    lea r8, [rbx + r13]         ; la parola
.go2: xor ecx, ecx              ; confronta parola e voce
.c: cmp rcx, rdx
    je .end
    mov al, [rsi + rcx]
    test al, al
    jz .skip
    cmp al, [r8 + rcx]
    jne .skip
    inc rcx
    jmp .c
.end: cmp byte [rsi + rcx], 0
    je .yes
.skip: lodsb                    ; prossima voce
    test al, al
    jnz .skip
    jmp .go
.yes: test rsp, rsp
    ret
.no: cmp eax, eax
    ret

; e_lang_detect: il linguaggio dal nome del file (o da "#!" in cima)
e_lang_detect:
    push rbx
    mov byte [e_lang], L_NONE
    call e_basename
    mov rbx, rsi
    lea rdx, [langnames]        ; nomi interi (Makefile, inittab...)
.n: cmp byte [rdx], 0
    je .ext
    mov rdi, rbx
    mov rsi, rdx
    push rdx
    call strcmp
    pop rdx
    jz .hitn
.nn: inc rdx
    cmp byte [rdx - 1], 0
    jne .nn
    inc rdx                     ; il byte del linguaggio
    jmp .n
.hitn: mov rdi, rdx
    call strlen
    mov al, [rdx + rax + 1]
    mov [e_lang], al
    jmp .r
.ext: mov rsi, rbx              ; dopo l'ultimo punto, in minuscolo
    xor edi, edi
.e: lodsb
    test al, al
    jz .e1
    cmp al, '.'
    jne .e
    mov rdi, rsi
    jmp .e
.e1: test rdi, rdi
    jz .bang
    lea rcx, [extl]
    mov rsi, rdi
.lw: lodsb
    test al, al
    jz .lw1
    lea edx, [rax - 'A']
    cmp dl, 26
    jae .lw0
    or al, 32
.lw0: mov [rcx], al
    inc rcx
    lea rdx, [extl + 15]
    cmp rcx, rdx
    jb .lw
.lw1: mov byte [rcx], 0
    lea rdx, [langexts]
.x: cmp byte [rdx], 0
    je .bang
    lea rdi, [extl]
    mov rsi, rdx
    push rdx
    call strcmp
    pop rdx
    jz .hitn
.xn: inc rdx
    cmp byte [rdx - 1], 0
    jne .xn
    inc rdx
    jmp .x
.bang: mov rax, [eb]            ; "#!": uno script
    add rax, [eg1]
    call e_len
    cmp rax, 2
    jb .r
    xor esi, esi
    call e_at
    cmp eax, '#'
    jne .r
    mov esi, 1
    call e_at
    cmp eax, '!'
    jne .r
    mov byte [e_lang], L_SH
.r: pop rbx
    ret

; --- annulla e ripeti
; rec_last: rdi = base, rsi = usati -> rax = ultimo record (0 se nessuno)
rec_last:
    xor eax, eax
    test rsi, rsi
    jz .r
    mov eax, [rdi + rsi - 4]
    neg rax
    add rax, rsi
    add rax, rdi
.r: ret

; redo_push: edi = tipo, esi = posizione, ecx = lunghezza, rdx = dati (0 = nessuno)
redo_push:
    push rbx
    mov ebx, 16
    test rdx, rdx
    jz .s
    add ebx, ecx
.s: mov rax, [redo_n]
    add rax, rbx
    cmp rax, UNDOSZ
    jbe .ok
    mov qword [redo_n], 0
    cmp rbx, UNDOSZ
    ja .r
.ok: mov rax, [redo_p]
    add rax, [redo_n]
    mov [rax], edi
    mov [rax + 4], esi
    mov [rax + 8], ecx
    lea rdi, [rax + 12]
    test rdx, rdx
    jz .t
    mov rsi, rdx
    rep movsb
.t: mov [rdi], ebx
    add [redo_n], rbx
.r: pop rbx
    ret

e_undo:
    mov rdi, [undo_p]
    mov rsi, [undo_n]
    call rec_last
    test rax, rax
    jnz .go
    lea rsi, [s_enoundo]
    jmp e_note
.go: push rbx
    mov rbx, rax
    sub rax, [undo_p]           ; la pila finisce dove cominciava il record
    mov [undo_n], rax
    mov byte [e_merge], 0
    mov byte [e_mergd], 0
    mov qword [e_anchor], -1
    cmp dword [rbx], 1
    jne .d
    mov edi, [rbx + 4]          ; un inserimento: lo si toglie (e si ricorda per ripetere)
    call e_move
    mov edi, 1
    mov esi, [rbx + 4]
    mov ecx, [rbx + 8]
    mov rdx, [eb]
    add rdx, [eg1]
    call redo_push
    mov edi, [rbx + 4]
    mov ecx, [rbx + 8]
    xor edx, edx
    call e_del
    jmp .c
.d: mov edi, 2                  ; una cancellazione: la si rimette
    mov esi, [rbx + 4]
    mov ecx, [rbx + 8]
    xor edx, edx
    call redo_push
    mov edi, [rbx + 4]
    call e_move
    lea rsi, [rbx + 12]
    mov ecx, [rbx + 8]
    xor edx, edx
    call e_insert
.c: mov qword [e_want], -1
    call e_center
    pop rbx
    ret

e_redo:
    mov rdi, [redo_p]
    mov rsi, [redo_n]
    call rec_last
    test rax, rax
    jnz .go
    lea rsi, [s_enoredo]
    jmp e_note
.go: push rbx
    mov rbx, rax
    sub rax, [redo_p]
    mov [redo_n], rax
    mov byte [e_merge], 0
    mov byte [e_mergd], 0
    mov qword [e_anchor], -1
    mov byte [in_redo], 1       ; registra per annullare, ma non svuota "ripeti"
    cmp dword [rbx], 1
    jne .d
    mov edi, [rbx + 4]
    call e_move
    lea rsi, [rbx + 12]
    mov ecx, [rbx + 8]
    mov edx, 1
    call e_insert
    jmp .c
.d: mov edi, [rbx + 4]
    mov ecx, [rbx + 8]
    mov edx, 1
    call e_del
.c: mov byte [in_redo], 0
    mov byte [e_merge], 0
    mov byte [e_mergd], 0
    mov qword [e_want], -1
    call e_center
    pop rbx
    ret

; e_note: rsi = messaggio grigio nella barra in basso
e_note:
    push rsi
    call sb_reset
    pop rsi
    call sb_str
    mov dword [msgcol], C_DIM
    jmp set_msg

; e_pos_at: (ptr_x, ptr_y) -> rax = posizione nel testo
e_pos_at:
    call e_prep
    mov eax, [ptr_y]
    sub eax, HB
    jns .a
    xor eax, eax
.a: xor edx, edx
    mov ecx, LINEH
    div ecx
    push rax
    call rows_draw
    pop rcx
    cmp ecx, eax
    jbe .b
    mov ecx, eax
.b: lea rax, [lstart]
    mov rsi, [rax + rcx * 8]
    cmp rsi, -1
    jne .c
    jmp e_len
.c: mov edx, [ptr_x]
    sub edx, [e_gw]
    sub edx, 8 - 4
    jns .d
    xor edx, edx
.d: shr edx, 3
    add edx, [e_left]
    jmp e_atcol2

; e_sel: -> rax, rdx = inizio e fine della selezione (zf = 1 se non c'e')
e_sel:
    mov rax, [e_anchor]
    mov rdx, [eg0]
    cmp rax, -1
    je .no
    cmp rax, rdx
    je .no
    jb .r
    xchg rax, rdx
.r: test rsp, rsp
    ret
.no: cmp eax, eax
    ret

; e_delsel: cancella la selezione, se c'e' -> eax = 1 se c'era
e_delsel:
    call e_sel
    jz .no
    mov byte [e_mergd], 0
    mov byte [e_merge], 0
    mov rdi, rax
    mov rcx, rdx
    sub rcx, rax
    mov edx, 1
    call e_del
    mov qword [e_anchor], -1
    mov byte [e_mergd], 0
    mov eax, 1
    ret
.no: xor eax, eax
    ret

; e_copy: la selezione negli appunti
e_copy:
    call e_sel
    jz .r
    push rbx
    mov rbx, rax
    mov rcx, rdx
    sub rcx, rax
    cmp rcx, CLIPSZ
    jbe .n
    mov ecx, CLIPSZ
.n: mov [clip_n], rcx
    mov rdi, [clip_p]
.l: test rcx, rcx
    jz .d
    mov rsi, rbx
    call e_at
    stosb
    inc rbx
    dec rcx
    jmp .l
.d: pop rbx
.r: ret

; e_type: eax = carattere Unicode da scrivere
e_type:
    lea rdi, [abuf]
    cmp eax, 0x80
    jae .u2
    stosb
    jmp .ins
.u2: cmp eax, 0x800
    jae .u3
    mov ecx, eax
    shr ecx, 6
    or cl, 0xC0
    mov [rdi], cl
    and al, 63
    or al, 0x80
    mov [rdi + 1], al
    add rdi, 2
    jmp .ins
.u3: mov ecx, eax
    shr ecx, 12
    or cl, 0xE0
    mov [rdi], cl
    mov ecx, eax
    shr ecx, 6
    and cl, 63
    or cl, 0x80
    mov [rdi + 1], cl
    and al, 63
    or al, 0x80
    mov [rdi + 2], al
    add rdi, 3
.ins: lea rcx, [abuf]
    sub rdi, rcx
    push rdi
    call e_delsel
    pop rcx
    lea rsi, [abuf]
    mov edx, 1
    mov byte [e_mergd], 0
    call e_insert
    mov qword [e_want], -1
    ret

; e_enter: a capo, con lo stesso rientro della riga
e_enter:
    push rbx
    call e_delsel
    lea rdi, [abuf]
    mov byte [rdi], 10
    mov rsi, [eg0]
    call e_linestart
    mov rbx, rax
    mov r8d, 1
.l: cmp rbx, [eg0]
    jae .d
    cmp r8d, 200
    jae .d
    mov rsi, rbx
    call e_at
    cmp eax, ' '
    je .k
    cmp eax, 9
    jne .d
.k: lea rcx, [abuf]
    mov [rcx + r8], al
    inc r8d
    inc rbx
    jmp .l
.d: lea rsi, [abuf]
    mov ecx, r8d
    mov edx, 1
    mov byte [e_mergd], 0
    call e_insert
    mov qword [e_want], -1
    pop rbx
    ret

; e_find: dal cursore in avanti (e da capo), senza badare alle maiuscole
e_find:
    push rbx
    push r12
    push r13
    mov r13d, [inpn]
    test r13d, r13d
    jz .r
    call e_len
    mov r12, rax
    test r12, r12
    jz .no
    mov rbx, [eg0]
    xor r8d, r8d                ; quante posizioni provate
.p: cmp r8, r12
    jae .no
    cmp rbx, r12
    jb .t
    xor ebx, ebx
.t: xor ecx, ecx
.c: cmp ecx, r13d
    jae .yes
    lea rsi, [rbx + rcx]
    call e_at
    lea edx, [rax - 'A']
    cmp edx, 26
    jae .a
    or eax, 32
.a: lea rdx, [inp]
    movzx edx, byte [rdx + rcx]
    lea r9d, [rdx - 'A']
    cmp r9d, 26
    jae .b
    or edx, 32
.b: cmp eax, edx
    jne .n
    inc ecx
    jmp .c
.n: inc rbx
    inc r8
    jmp .p
.yes: mov [e_anchor], rbx
    lea rdi, [rbx + r13]
    call e_move
    mov qword [e_want], -1
    call rows_full              ; fuori vista: al centro
    mov rcx, [e_line]
    sub rcx, [e_tl]
    cmp rcx, rax
    jb .r
    call e_center
    jmp .r
.no: call sb_reset
    lea rsi, [s_enotf]
    call sb_str
    mov dword [msgcol], C_ERR
    call set_msg
.r: pop r13
    pop r12
    pop rbx
    ret

; e_goto: la riga scritta nel campo
e_goto:
    xor eax, eax
    xor ecx, ecx
    lea rsi, [inp]
.n: cmp ecx, [inpn]
    jae .go
    movzx edx, byte [rsi + rcx]
    sub edx, '0'
    cmp edx, 9
    ja .go
    imul rax, rax, 10
    add rax, rdx
    inc ecx
    jmp .n
.go: test rax, rax
    jz .one
    dec rax
.one: push rbx
    mov rbx, rax                ; righe da saltare
    xor edi, edi
    call e_move
.l: test rbx, rbx
    jz .d
    mov rsi, [eg0]
    call e_lineend
    push rax
    call e_len
    pop rdi
    cmp rdi, rax
    jae .d
    inc rdi
    call e_move
    dec rbx
    jmp .l
.d: mov qword [e_anchor], -1
    mov qword [e_want], -1
    call e_center
    pop rbx
    ret

; --- file
; wr_all: edi = descrittore, rsi = byte, rdx = quanti -> eax < 0 se errore
wr_all:
.l: test rdx, rdx
    jz .ok
    push rdi
    push rsi
    push rdx
    mov eax, 1
    syscall
    pop rdx
    pop rsi
    pop rdi
    test rax, rax
    js .r
    jz .ok
    add rsi, rax
    sub rdx, rax
    jmp .l
.ok: xor eax, eax
.r: ret

e_reset:
    mov qword [eg0], 0
    mov qword [eg1], EBSZ
    mov qword [e_nl], 1
    xor eax, eax
    mov [e_line], rax
    mov [e_top], rax
    mov [e_tl], rax
    mov [e_left], eax
    mov [undo_n], rax
    mov [redo_n], rax
    mov byte [e_mod], 0
    mov byte [e_ro], 0
    mov qword [e_want], -1
    mov qword [e_anchor], -1
    ret

; e_load: fname -> il testo (un file che non c'e' e' un file nuovo)
e_load:
    push rbx
    push r12
    call e_reset
    cmp byte [fname], 0
    je .r
    mov eax, 2
    lea rdi, [fname]
    mov esi, 0x80000
    syscall
    test eax, eax
    jns .open
    cmp eax, -2
    jne .err
    call sb_reset
    lea rsi, [s_enew]
    call sb_str
    mov dword [msgcol], C_DIM
    call set_msg
    jmp .r
.err: lea rsi, [s_eopen]
    call sb_err
    jmp .r
.open: mov ebx, eax
    mov eax, 5                  ; fstat
    mov edi, ebx
    lea rsi, [statb]
    syscall
    mov eax, [statb + 24]
    and eax, 0xF000
    cmp eax, 0x4000
    je .dir
    mov r12, [statb + 48]
    cmp r12, EBSZ - (1 << 20)
    ja .big
    mov rsi, [eb]               ; in fondo al buffer: il buco resta davanti
    add rsi, EBSZ
    sub rsi, r12
    mov [eg1], rsi
    sub qword [eg1], 0
    mov rax, [eb]
    sub [eg1], rax
    xor r12d, r12d              ; letti
.rd: mov rax, [statb + 48]
    sub rax, r12
    jbe .rdd
    mov rdx, rax
    xor eax, eax
    mov edi, ebx
    mov rsi, [eb]
    add rsi, [eg1]
    add rsi, r12
    syscall
    test rax, rax
    jle .rdd
    add r12, rax
    jmp .rd
.rdd: mov rax, EBSZ             ; quanto letto davvero: il resto e' buco
    sub rax, r12
    mov rcx, [eg1]
    mov [eg1], rax
    cmp rcx, rax
    je .cnt
    mov rsi, [eb]               ; letto meno del previsto: si accosta in fondo
    add rsi, rcx
    mov rdi, [eb]
    add rdi, rax
    mov rcx, r12
    lea rsi, [rsi + rcx - 1]
    lea rdi, [rdi + rcx - 1]
    std
    rep movsb
    cld
.cnt: mov rsi, [eb]
    add rsi, [eg1]
    mov rcx, r12
    call e_cnt
    inc rax
    mov [e_nl], rax
    mov rcx, r12                ; un byte zero nei primi 4 KiB: binario
    cmp rcx, 4096
    jbe .bz
    mov ecx, 4096
.bz: mov rdi, [eb]
    add rdi, [eg1]
    xor eax, eax
    repne scasb
    jne .cl
    mov byte [e_ro], 1
    call sb_reset
    lea rsi, [s_ebin]
    call sb_str
    mov dword [msgcol], C_ERR
    call set_msg
    jmp .cl
.dir: lea rsi, [s_edir]
    call .msg
    jmp .cl
.big: lea rsi, [s_ebig]
    call .msg
.cl: mov edi, ebx
    mov eax, 3
    syscall
.r: pop r12
    pop rbx
    ret
.msg: call sb_reset
    call sb_str
    mov dword [msgcol], C_ERR
    jmp set_msg

; e_save: fname <- il testo
e_save:
    cmp byte [e_ro], 0
    je .w
    jmp e_ro_msg
.w: cmp byte [fname], 0
    jne .go
    mov dword [mode], E_SAVEAS  ; senza nome: si chiede
    mov dword [inpn], 0
    ret
.go: push rbx
    mov eax, 2
    lea rdi, [fname]
    mov esi, 0x80241            ; O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC
    mov edx, 0o644
    syscall
    test eax, eax
    js .err
    mov ebx, eax
    mov edi, ebx
    mov rsi, [eb]
    mov rdx, [eg0]
    call wr_all
    test eax, eax
    js .werr
    mov edi, ebx
    mov rsi, [eb]
    add rsi, [eg1]
    mov rdx, EBSZ
    sub rdx, [eg1]
    call wr_all
    test eax, eax
    js .werr
    mov edi, ebx
    mov eax, 3
    syscall
    mov byte [e_mod], 0
    call sb_reset
    lea rsi, [s_esaved]
    call sb_str
    call e_len
    call sb_num
    lea rsi, [s_ebytes]
    call sb_str
    mov dword [msgcol], C_DIM
    call set_msg
    pop rbx
    ret
.werr: push rax
    mov edi, ebx
    mov eax, 3
    syscall
    pop rax
.err: lea rsi, [s_esave]
    pop rbx
    jmp sb_err

; e_title: "Ninfea - nome" (con * se modificato)
e_basename:                     ; -> rsi = nome del file, senza cartella ("" se nessuno)
    lea rsi, [fname]
    mov rdi, rsi
.l: lodsb
    test al, al
    jz .d
    cmp al, '/'
    jne .l
    mov rdi, rsi
    jmp .l
.d: mov rsi, rdi
    ret
e_title:
    call sb_reset
    lea rsi, [s_etitle]
    call sb_str
    call e_basename
    cmp byte [rsi], 0
    jne .n
    lea rsi, [s_enoname]
.n: call sb_str
    cmp byte [e_mod], 0
    je .t
    lea rsi, [s_estar]
    call sb_str
.t: mov edi, TOP
    mov esi, 2
    call w_req
    lea rsi, [sbuf]
    call w_str
    jmp w_end

; e_init: memoria (pigra), il file, la finestra
e_init:
    xor edi, edi
    mov rsi, EBSZ + 2 * UNDOSZ + CLIPSZ
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    mov eax, 9
    syscall
    test rax, rax
    js die
    mov [eb], rax
    add rax, EBSZ
    mov [undo_p], rax
    add rax, UNDOSZ
    mov [redo_p], rax
    add rax, UNDOSZ
    mov [clip_p], rax
    mov byte [e_wrap], 1
    call e_load
    call e_lang_detect
    call e_title
    or dword [dirt], D_ALL | D_HDR | D_FTR
    ret

; --- disegno
; e_mono: edi = x, esi = y, rdx = testo ASCII, ecx = quanti, r8d = colore (a passo fisso)
e_mono:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13d, esi
    mov rbx, rdx
    mov r14d, ecx
    mov r15d, r8d
.l: test r14d, r14d
    jz .d
    movzx edx, byte [rbx]
    mov edi, r12d
    mov esi, r13d
    mov ecx, r15d
    call glyph
    inc rbx
    add r12d, 8
    dec r14d
    jmp .l
.d: pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

e_header:
    push rbx
    mov eax, [winw]
    FILL 0, 0, eax, HB, C_HDR
    mov eax, [winw]
    FILL 0, HB - 1, eax, 1, 0x245733
    call e_basename
    mov rbx, rsi
    cmp byte [rsi], 0
    jne .n
    lea rbx, [s_enoname]
.n: mov edi, 12
    mov esi, 12
    mov rdx, rbx
    mov r8d, 0xFFFFFF
    call textz
    mov ebx, eax
    cmp byte [e_mod], 0
    je .ro
    lea edi, [rbx + 6]
    mov esi, 12
    lea rdx, [s_ebullet]
    mov r8d, 0xF2C75C
    call textz
    mov ebx, eax
.ro: cmp byte [e_ro], 0
    je .dir
    lea edi, [rbx + 10]
    mov esi, 12
    lea rdx, [s_erotag]
    mov r8d, C_DIS
    call textz
    mov ebx, eax
.dir: call e_basename           ; la cartella, in chiaro
    lea rdx, [fname]
    mov rcx, rsi
    sub rcx, rdx
    jz .r
    lea edi, [rbx + 14]
    mov esi, 12
    mov r8d, C_DIS
    mov r9d, [winw]
    sub r9d, edi
    sub r9d, 12
    cmp r9d, 20
    jl .r
    xor r10d, r10d
    call draw_fit
.r: pop rbx
    ret

e_footer:
    push rbx
    mov ebx, [winh]
    sub ebx, FTR
    mov r8d, C_FTR
    cmp dword [mode], M_LIST
    je .bg
    mov r8d, C_ASK
.bg: mov eax, [winw]
    FILL 0, ebx, eax, FTR, r8d
    mov eax, [winw]
    FILL 0, ebx, eax, 1, 0xB4C0B7
    add ebx, 4
    call sb_reset
    mov eax, [mode]
    lea rsi, [s_eq_open]
    cmp eax, E_OPEN
    je .ask
    lea rsi, [s_eq_saveas]
    cmp eax, E_SAVEAS
    je .ask
    lea rsi, [s_eq_find]
    cmp eax, E_FIND
    je .ask
    lea rsi, [s_eq_goto]
    cmp eax, E_GOTO
    je .ask
    cmp eax, E_QUIT
    je .quit
    cmp dword [msgn], 0
    jne .msg
    lea rsi, [s_erow]           ; Riga N, colonna M
    call sb_str
    mov rax, [e_line]
    inc rax
    call sb_num
    lea rsi, [s_ecol]
    call sb_str
    mov rsi, [eg0]
    call e_col
    inc eax
    call sb_num
    call e_sel
    jz .st
    sub rdx, rax
    push rdx
    lea rsi, [s_esel1]
    call sb_str
    pop rax
    call sb_num
    lea rsi, [s_esel2]
    call sb_str
.st: mov edi, 8
    mov esi, ebx
    lea rdx, [sbuf]
    mov ecx, [sbn]
    mov r8d, 0x404840
    call text
    cmp dword [winw], 600
    jl .r
    lea rdx, [s_ekeys]
    mov ecx, s_ekeys_n
    call tw
    mov edi, [winw]
    sub edi, 8
    sub edi, eax
    mov esi, ebx
    lea rdx, [s_ekeys]
    mov r8d, C_DIM
    call textz
    jmp .r
.msg: mov edi, 8
    mov esi, ebx
    lea rdx, [msgbuf]
    mov ecx, [msgn]
    mov r8d, [msgcol]
    call text
    jmp .r
.quit: mov edi, 8
    mov esi, ebx
    lea rdx, [s_eq_quit]
    mov r8d, C_TEXT
    call textz
    jmp .r
.ask: call sb_str
    lea rsi, [inp]
    mov ecx, [inpn]
    call sb_mem
    mov edi, 8
    mov esi, ebx
    lea rdx, [sbuf]
    mov ecx, [sbn]
    mov r8d, C_TEXT
    call text
    inc eax
    FILL eax, ebx, 2, 16, C_TEXT
.r: pop rbx
    ret

; --- eventi
; e_begin / e_end: prima e dopo un'azione: cosa ridisegnare
e_begin:
    mov rax, [e_top]
    mov [o_top], rax
    mov eax, [e_left]
    mov [o_left], eax
    mov rax, [e_line]
    mov [o_line], rax
    mov rax, [e_nl]
    mov [o_nl], rax
    mov al, [e_mod]
    mov [o_mod], al
    call e_len
    mov [o_len], rax
    mov rsi, [eg0]
    call e_lsegs
    mov [o_segs], eax
    call e_sel
    setnz [o_sel]
    ret

; e_lsegs: rsi = posizione -> eax = righe dello schermo occupate dalla sua riga
e_lsegs:
    push rbx
    call e_linestart
    mov rsi, rax
    xor ebx, ebx
.l: inc ebx
    call e_segend
    test edx, edx
    jnz .d
    mov rsi, rax
    jmp .l
.d: mov eax, ebx
    pop rbx
    ret

; e_markline: rdi = riga del file -> le sue righe dello schermo vanno ridisegnate
e_markline:
    push rbx
    mov rbx, rdi
    call rows_draw
    xor ecx, ecx
.l: cmp ecx, eax
    ja .r
    cmp ecx, MAXROWS
    jae .r
    lea rdx, [lstart]
    cmp qword [rdx + rcx * 8], -1
    je .r
    lea rdx, [lnum]
    cmp [rdx + rcx * 8], rbx
    jne .n
    lea rdx, [rowdirty]
    mov byte [rdx + rcx], 1
.n: inc ecx
    jmp .l
.r: pop rbx
    ret
e_end:
    call e_fix_view
    or dword [dirt], D_FTR
    mov rax, [e_top]
    cmp rax, [o_top]
    jne .all
    mov eax, [e_left]
    cmp eax, [o_left]
    jne .all
    mov rax, [e_nl]
    cmp rax, [o_nl]
    jne .all
    cmp byte [o_sel], 0
    jne .all
    call e_sel
    jnz .all
    call e_len                  ; testo cambiato: la riga occupa le stesse righe?
    cmp rax, [o_len]
    je .mk
    mov rsi, [eg0]
    call e_lsegs
    cmp eax, [o_segs]
    jne .all
.mk: mov rdi, [o_line]          ; solo le righe del cursore, prima e dopo
    call e_markline
    mov rdi, [e_line]
    call e_markline
    jmp .h
.all: or dword [dirt], D_ALL
.h: mov al, [e_mod]
    cmp al, [o_mod]
    je .r
    or dword [dirt], D_HDR
    call e_title
.r: ret

; e_shift: con Shift la selezione parte (o continua), senza la si toglie
e_shift:
    test dword [mods], 1
    jz .off
    cmp qword [e_anchor], -1
    jne .r
    mov rax, [eg0]
    mov [e_anchor], rax
    ret
.off: mov qword [e_anchor], -1
.r: ret

; e_key: ebx = tasto premuto
e_key:
    push r12
    call e_begin
    mov eax, [mode]
    cmp eax, M_LIST
    jne .prompt
    test dword [mods], 4
    jnz .ctrl
    test dword [mods], 8        ; Alt-Z: a capo automatico si' o no
    jz .na
    cmp ebx, 128
    jae .done
    lea rax, [keytab]
    movzx eax, word [rax + rbx * 2]
    or eax, 32
    cmp eax, 'z'
    jne .done
    xor byte [e_wrap], 1
    mov dword [e_left], 0
    call e_center
    or dword [dirt], D_ALL
    lea rsi, [s_ewrap1]
    cmp byte [e_wrap], 0
    jne .wn
    lea rsi, [s_ewrap0]
.wn: call e_note
    jmp .done
.na:
    cmp ebx, 105
    je .left
    cmp ebx, 106
    je .right
    cmp ebx, 103
    je .up
    cmp ebx, 108
    je .down
    cmp ebx, 102
    je .home
    cmp ebx, 107
    je .end
    cmp ebx, 104
    je .pgup
    cmp ebx, 109
    je .pgdn
    cmp ebx, 14
    je .bs
    cmp ebx, 111
    je .del
    cmp ebx, 28
    je .enter
    cmp ebx, 96
    je .enter
    cmp ebx, 15
    je .tab
    cmp ebx, 61
    je .f3
    cmp ebx, 1                  ; Esc: via la selezione
    je .esc
    mov edi, ebx
    call key_char
    cmp eax, ' '
    jb .done
    cmp eax, 127
    je .done
    call e_type
    jmp .done
.esc: mov qword [e_anchor], -1
    jmp .done
.left: call e_shift
    mov rsi, [eg0]
    call e_prev
    mov rdi, rax
    call e_move
    jmp .mvh
.right: call e_shift
    mov rsi, [eg0]
    call e_len
    cmp rsi, rax
    jae .mvh
    call e_next
    mov rdi, rax
    call e_move
    jmp .mvh
.home: call e_shift
    mov rsi, [eg0]
    call e_linestart
    mov rdi, rax
    call e_move
    jmp .mvh
.end: call e_shift
    mov rsi, [eg0]
    call e_lineend
    mov rdi, rax
    call e_move
    jmp .mvh
.up: call e_shift
    call e_up
    jmp .mvd
.down: call e_shift
    call e_down
    jmp .mvd
.pgup: call e_shift
    call rows_full
    lea r12d, [rax - 1]
.pu: call e_up
    dec r12d
    jg .pu
    jmp .mvd
.pgdn: call e_shift
    call rows_full
    lea r12d, [rax - 1]
.pd: call e_down
    dec r12d
    jg .pd
    jmp .mvd
.mvh: mov qword [e_want], -1
.mvd: mov byte [e_merge], 0
    mov byte [e_mergd], 0
    jmp .done
.bs: mov byte [e_merge], 0
    call e_delsel
    test eax, eax
    jnz .done
    mov rsi, [eg0]
    test rsi, rsi
    jz .done
    call e_prev
    mov rdi, rax
    mov rcx, [eg0]
    sub rcx, rax
    mov edx, 1
    call e_del
    mov qword [e_want], -1
    jmp .done
.del: mov byte [e_merge], 0
    call e_delsel
    test eax, eax
    jnz .done
    call e_len
    mov rsi, [eg0]
    cmp rsi, rax
    jae .done
    call e_next
    mov rcx, rax
    mov rdi, [eg0]
    sub rcx, rdi
    mov edx, 1
    call e_del
    mov qword [e_want], -1
    jmp .done
.enter: call e_enter
    jmp .done
.tab: mov eax, 9
    call e_type
    jmp .done
.f3: call e_find
    jmp .done
.ctrl: cmp ebx, 102             ; Ctrl-Inizio / Ctrl-Fine
    je .top
    cmp ebx, 107
    je .bot
    cmp ebx, 128
    jae .done
    lea rax, [keytab]
    movzx eax, word [rax + rbx * 2]
    or eax, 32
    cmp eax, 's'
    je .save
    cmp eax, 'z'
    je .undo
    cmp eax, 'y'
    je .redo
    cmp eax, 'c'
    je .copy
    cmp eax, 'x'
    je .cut
    cmp eax, 'v'
    je .paste
    cmp eax, 'a'
    je .all
    cmp eax, 'f'
    je .find
    cmp eax, 'l'
    je .goto
    cmp eax, 'o'
    je .open
    cmp eax, 'q'
    je .quit
    jmp .done
.top: call e_shift
    xor edi, edi
    call e_move
    jmp .mvh
.bot: call e_shift
    call e_len
    mov rdi, rax
    call e_move
    jmp .mvh
.save: call e_save
    jmp .done
.undo: test dword [mods], 1     ; Ctrl-Shift-Z: ripeti
    jnz .redo
    call e_undo
    jmp .done
.redo: call e_redo
    jmp .done
.copy: call e_copy
    jmp .done
.cut: call e_copy
    call e_delsel
    jmp .done
.paste: mov rcx, [clip_n]
    test rcx, rcx
    jz .done
    call e_delsel
    mov rsi, [clip_p]
    mov rcx, [clip_n]
    mov edx, 1
    mov byte [e_merge], 0
    mov byte [e_mergd], 0
    call e_insert
    mov byte [e_merge], 0
    mov qword [e_want], -1
    jmp .done
.all: mov qword [e_anchor], 0
    call e_len
    mov rdi, rax
    call e_move
    jmp .mvh
.find: mov dword [mode], E_FIND
    jmp .done
.goto: mov dword [mode], E_GOTO
    mov dword [inpn], 0
    jmp .done
.open: mov dword [mode], E_OPEN
    mov dword [inpn], 0
    jmp .done
.quit: cmp byte [e_mod], 0
    je .bye
    mov dword [mode], E_QUIT
    jmp .done
.bye: mov byte [running], 0
    jmp .done
.prompt: cmp eax, E_QUIT
    jne .p1
    mov dword [mode], M_LIST
    mov edi, ebx
    call key_char
    or eax, 32
    cmp eax, 's'
    je .bye
    cmp eax, 'y'
    je .bye
    jmp .done
.p1: cmp ebx, 1                 ; Esc
    jne .p2
    mov dword [mode], M_LIST
    jmp .done
.p2: cmp ebx, 28
    je .pe
    cmp ebx, 96
    je .pe
    cmp ebx, 61                 ; F3 cercando: il prossimo
    jne .p3
    cmp dword [mode], E_FIND
    je .f3
.p3: cmp ebx, 14
    jne .p4
    call inp_bs
    jmp .done
.p4: mov edi, ebx
    call key_char
    cmp eax, ' '
    jb .done
    call inp_add
    jmp .done
.pe: mov eax, [mode]            ; Invio nel campo
    cmp eax, E_FIND
    je .f3
    mov dword [mode], M_LIST
    cmp eax, E_GOTO
    jne .pe1
    call e_goto
    jmp .done
.pe1: cmp dword [inpn], 0
    je .done
    lea rdi, [inp]              ; il nome scritto, con lo zero
    mov ecx, [inpn]
    mov byte [rdi + rcx], 0
    cmp eax, E_SAVEAS
    jne .pe2
    lea rsi, [inp]
    lea rdi, [fname]
    mov ecx, [inpn]
    inc ecx
    rep movsb
    or dword [dirt], D_HDR | D_ALL
    call e_save
    call e_lang_detect
    call e_title
    jmp .done
.pe2: cmp byte [fname], 0       ; Apri: qui se la finestra e' vuota, se no un'altra
    jne .win
    cmp byte [e_mod], 0
    jne .win
    lea rsi, [inp]
    lea rdi, [fname]
    mov ecx, [inpn]
    inc ecx
    rep movsb
    call e_load
    call e_lang_detect
    call e_title
    or dword [dirt], D_ALL | D_HDR
    jmp .done
.win: lea rax, [s_ninfea]
    mov [argv], rax
    lea rax, [inp]
    mov [argv + 8], rax
    mov qword [argv + 16], 0
    call spawn
.done: call e_end
    pop r12
    ret

e_click:
    call e_begin
    cmp dword [mode], M_LIST
    je .m
    mov dword [mode], M_LIST
.m: mov dword [msgn], 0
    mov eax, [ptr_y]
    cmp eax, HB
    jl .e
    mov ecx, [winh]
    sub ecx, FTR
    cmp eax, ecx
    jge .e
    call e_pos_at
    push rax
    test dword [mods], 1        ; Shift-clic: la selezione arriva fin qui
    jz .ns
    cmp qword [e_anchor], -1
    jne .mv
    mov rcx, [eg0]
    mov [e_anchor], rcx
    jmp .mv
.ns: mov rcx, [rsp]
    mov [e_anchor], rcx
.mv: pop rdi
    call e_move
    mov byte [btn_down], 1
    mov qword [e_want], -1
    mov byte [e_merge], 0
    mov byte [e_mergd], 0
.e: jmp e_end

e_drag:
    call e_begin
    call e_pos_at
    mov rdi, rax
    call e_move
    mov qword [e_want], -1
    jmp e_end

e_release:
    mov rax, [e_anchor]
    cmp rax, [eg0]
    jne .r
    mov qword [e_anchor], -1
.r: ret

; ---------------------------------------------------------------- avvio
_start:
    mov rax, [rsp]
    lea rbx, [rsp + 8]
    lea rcx, [rbx + rax * 8 + 8]
    mov [envp], rcx
    xor edi, edi                ; voci e nomi
    mov esi, MAXI * 16 + NAMESZ
    mov edx, 3                  ; PROT_READ | PROT_WRITE
    mov r10d, 0x22              ; MAP_PRIVATE | MAP_ANONYMOUS
    mov r8, -1
    xor r9d, r9d
    mov eax, 9
    syscall
    test rax, rax
    js die
    mov [p_ents], rax
    add rax, MAXI * 16
    mov [p_names], rax
    mov rax, [rbx - 8]          ; di nuovo argc
    mov byte [running], 1
    mov byte [focused], 1
    mov dword [winw], 640
    mov dword [winh], 480
    mov dword [rep_rate], 25
    mov dword [rep_delay], 600
    push rax                    ; lanciato come "ninfea": l'editor
    mov rsi, [rbx]
    mov rdi, rsi
.a0: lodsb
    test al, al
    jz .a1
    cmp al, '/'
    jne .a0
    mov rdi, rsi
    jmp .a0
.a1: push rdi
    lea rsi, [s_bottega]
    call strcmp
    pop rdi
    jnz .a3
    pop rax
    mov byte [kmode], 1         ; lanciato come "bottega": i pacchetti di Alpine
    cmp rax, 2                  ; bottega --catalogo: solo il catalogo, niente finestra
    jb .a4
    mov rdi, [rbx + 8]
    lea rsi, [s_kcarg]
    call strcmp
    jnz .a4
    call k_build
    mov edi, eax
    mov eax, 231
    syscall
.a4:
    mov byte [view], 1
    mov dword [winw], 820
    mov dword [winh], 580
    jmp .font
.a3: lea rsi, [s_ninfea]
    call strcmp
    pop rax
    jnz .nn
    mov byte [emode], 1
    mov byte [view], 1
    mov dword [winw], SW_W
    mov dword [winh], SW_H
    cmp rax, 2
    jb .font
    mov rsi, [rbx + 8]          ; ninfea file
    lea rdi, [fname]
    mov ecx, 4000
.a2: lodsb
    stosb
    test al, al
    jz .font
    loop .a2
    mov byte [rdi], 0
    jmp .font
.nn: cmp rax, 2
    jb .font
    mov rdi, [rbx + 8]          ; stagno cartella | file | --cerca
    call start_arg
.font: lea rdi, [s_fontv]       ; STAGNO_FONT=file (fuori da Frog)
    call getenv
    test rax, rax
    jnz .fo
    lea rax, [s_font]
.fo: mov rdi, rax
    mov eax, 2
    xor esi, esi
    syscall
    test eax, eax
    js .nofont
    mov ebx, eax
    mov edi, eax
    lea rsi, [font]
    mov edx, 4096
    xor eax, eax
    syscall
    cmp eax, 4096
    jne .nofont
    mov edi, ebx
    mov eax, 3
    syscall
    call font_adv_init
    call load_keymap
    lea rdi, [s_home]           ; Home = $HOME
    call getenv
    test rax, rax
    jz .nh
    cmp byte [rax], 0
    je .nh
    mov [places + 8], rax
.nh:
    ; il compositore: $XDG_RUNTIME_DIR/wayland-0
    lea rdi, [s_xdg]
    call getenv
    test rax, rax
    jnz .x
    lea rax, [s_tmp]
.x: lea rdi, [sun]
    mov word [rdi], 1           ; AF_UNIX
    add rdi, 2
    mov rsi, rax
    mov ecx, 90
.xc: lodsb
    test al, al
    jz .xd
    stosb
    loop .xc
.xd: lea rsi, [s_wl]
.xe: lodsb
    stosb
    test al, al
    jnz .xe
    mov eax, 41                 ; socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC)
    mov edi, 1
    mov esi, 0x80001
    xor edx, edx
    syscall
    test eax, eax
    js .nowl
    mov [wlfd], eax
    mov edi, eax
    mov eax, 42                 ; connect
    lea rsi, [sun]
    mov edx, 110
    syscall
    test eax, eax
    js .nowl
    mov edi, DISPLAY            ; get_registry, poi sync
    mov esi, 1
    call w_req
    mov edi, REGISTRY
    call w_put
    call w_end
    mov edi, DISPLAY
    xor esi, esi
    call w_req
    mov edi, SYNC
    call w_put
    call w_end
    mov edi, -1
    call flush
.sy: cmp byte [synced], 0
    jne .bind
    call wl_read
    test eax, eax
    jz .nowl
    jmp .sy
.bind: lea rbx, [gname]
    cmp dword [rbx + COMPOSITOR * 4], 0
    je .nowl
    cmp dword [rbx + SHM * 4], 0
    je .nowl
    cmp dword [rbx + WM * 4], 0
    je .nowl
    cmp dword [rbx + SEAT * 4], 0
    je .nowl
    mov r12d, COMPOSITOR
    lea r13, [s_comp]
    mov r14d, 4
    call .bindone
    mov r12d, SHM
    lea r13, [s_shm]
    mov r14d, 1
    call .bindone
    mov r12d, WM
    lea r13, [s_wm]
    mov r14d, 1
    call .bindone
    mov r12d, SEAT
    lea r13, [s_seat]
    mov r14d, 5
    call .bindone
    ; il pool: grande quanto lo schermo, una volta per tutte
    mov eax, 319                ; memfd_create(MFD_CLOEXEC)
    lea rdi, [s_memfd]
    mov esi, 1
    syscall
    test eax, eax
    js die
    mov r15d, eax
    mov edi, eax
    mov esi, POOLSZ
    mov eax, 77                 ; ftruncate
    syscall
    test eax, eax
    js die
    xor edi, edi
    mov esi, POOLSZ
    mov edx, 3                  ; PROT_READ | PROT_WRITE
    mov r10d, 1                 ; MAP_SHARED
    mov r8d, r15d
    xor r9d, r9d
    mov eax, 9
    syscall
    test rax, rax
    js die
    mov [pix], rax
    mov edi, SHM                ; create_pool (il descrittore viaggia a parte)
    xor esi, esi
    call w_req
    mov edi, POOL
    call w_put
    mov edi, POOLSZ
    call w_put
    call w_end
    mov edi, r15d
    call flush
    mov edi, r15d
    mov eax, 3
    syscall
    ; la finestra
    mov edi, COMPOSITOR
    xor esi, esi
    call w_req
    mov edi, SURFACE
    call w_put
    call w_end
    mov edi, WM
    mov esi, 2
    call w_req
    mov edi, XDG
    call w_put
    mov edi, SURFACE
    call w_put
    call w_end
    mov edi, XDG
    mov esi, 1
    call w_req
    mov edi, TOP
    call w_put
    call w_end
    mov edi, TOP                ; app_id
    mov esi, 3
    call w_req
    lea rsi, [s_memfd]
    call w_str
    call w_end
    mov edi, SEAT
    xor esi, esi
    call w_req
    mov edi, POINTER
    call w_put
    call w_end
    mov edi, SEAT
    mov esi, 1
    call w_req
    mov edi, KEYBOARD
    call w_put
    call w_end
    mov eax, [winw]
    mov [clipx], eax
    call layout
    call start_view             ; la cartella (anche il titolo), o l'indice
    mov edi, SURFACE
    mov esi, 6
    call w_req
    call w_end
    mov edi, -1
    call flush

.loop: cmp byte [running], 0
    je .bye
    cmp byte [indexing], 0
    je .rd
    call idx_step
.rd: call redraw
    mov edi, -1
    call flush
    mov eax, [wlfd]
    mov [pfd], eax
    mov dword [pfd + 4], 1      ; POLLIN
    mov esi, 1
    cmp byte [k_busy], 0        ; bottega: apk al lavoro, la sua uscita
    je .pf
    mov eax, [k_fd]
    mov [pfd + 8], eax
    mov dword [pfd + 12], 1
    mov esi, 2
.pf: mov [pfdn], esi
    mov edx, -1
    cmp byte [indexing], 0      ; indice in corso: non si aspetta
    je .rk
    xor edx, edx
    jmp .poll
.rk: cmp dword [rep_key], 0
    je .poll
    call now_ms
    mov rdx, [rep_at]
    sub rdx, rax
    jns .poll
    xor edx, edx
.poll: mov eax, 7
    lea rdi, [pfd]
    mov esi, [pfdn]
    syscall
    mov ebx, eax
    cmp dword [rep_key], 0      ; tasto tenuto premuto
    je .ev
    call now_ms
    cmp rax, [rep_at]
    jb .ev
    mov ecx, 1000
    xor edx, edx
    push rax
    mov eax, ecx
    div dword [rep_rate]
    pop rcx
    add rax, rcx
    mov [rep_at], rax
    mov edi, [rep_key]
    call key_press
.ev: test ebx, ebx
    jle .loop
    cmp dword [pfdn], 2
    jb .wl
    test word [pfd + 14], 0x19  ; apk: dati, fine o errore
    jz .wl
    call k_child
.wl: test word [pfd + 6], 0x19   ; Wayland
    jz .loop
    call wl_read
    test eax, eax
    jnz .loop
.bye: xor edi, edi
    mov eax, 231
    syscall

.bindone:                       ; r12d = oggetto, r13 = interfaccia, r14d = versione
    mov edi, REGISTRY
    xor esi, esi
    call w_req
    lea rax, [gname]
    mov edi, [rax + r12 * 4]
    call w_put
    mov rsi, r13
    call w_str
    mov edi, r14d
    call w_put
    mov edi, r12d
    call w_put
    jmp w_end

.nofont: mov eax, 1
    mov edi, 2
    lea rsi, [s_nofont]
    mov edx, nofont_n
    syscall
    jmp die
.nowl: mov eax, 1
    mov edi, 2
    lea rsi, [s_nowl]
    mov edx, nowl_n
    syscall
    jmp die

%include "user/bottega.inc"
