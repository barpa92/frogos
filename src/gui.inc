; Frog OS - gui.inc: strutture condivise tra il compositore (gui.asm) e il
; protocollo Wayland (wl.asm)

SCR_W       equ 1024
SCR_H       equ 768
TITLE_H     equ 22          ; barra del titolo
BORDER      equ 3           ; cornice: i lati destro e basso servono a ridimensionare

; --- finestra (nell'heap; lista dal fondo alla cima) --------------------------
W_NEXT      equ 0
W_X         equ 8           ; dword: angolo del contenuto sullo schermo
W_Y         equ 12
W_W         equ 16          ; dword: dimensioni del contenuto
W_H         equ 20
W_FLAGS     equ 24          ; dword: WF_*
W_ID        equ 28          ; dword: numero progressivo (per /proc/gui)
W_CLIENT    equ 32          ; programma Wayland proprietario (0 = console)
W_SURF      equ 40          ; la sua superficie
W_INODE     equ 48          ; file di memoria condivisa con i pixel (riferimento tenuto)
W_OFF       equ 56          ; qword: dove comincia l'immagine nel file
W_STRIDE    equ 64          ; dword: byte per riga
W_TITLE     equ 72          ; 64 byte, terminato da 0
W_PARENT    equ 136         ; finestra madre (popup, sottosuperfici)
W_RX        equ 144         ; dword: posizione rispetto al contenuto della madre
W_RY        equ 148
W_GX        equ 152         ; dword: angolo della "geometria" dentro il buffer (il
W_GY        equ 156         ; resto, es. le ombre, non si mostra)
W_SX        equ 160         ; posizione e dimensioni prima di massimizzare
W_SY        equ 164
W_SW        equ 168
W_SH        equ 172
W_TX        equ 176         ; posizione, dimensioni e stato prima del tiling (Super+Alt)
W_TY        equ 180
W_TW        equ 184
W_TH        equ 188
W_TMAX      equ 192         ; dword: 1 se era massimizzata
W_TSEQ      equ 196         ; dword con segno: ordine nel tiling (la piu' piccola e' la "master")
W_SIZEOF    equ 200

WF_CONSOLE  equ 1           ; la finestra con la console di testo del kernel
WF_NOFRAME  equ 2           ; senza cornice: la disegna il programma, o e' una figlia
WF_GRAB     equ 4           ; popup che si chiude con un clic altrove
WF_MAX      equ 8           ; massimizzata
WF_CHILD    equ 16          ; popup o sottosuperficie: segue la madre
WF_TILED    equ 32          ; disposta dal tiling (W_T* = com'era prima)
WF_MIN      equ 64          ; ridotta a icona: non si vede, sta nel dock

; --- superficie (wl_surface) ------------------------------------------------
SU_ID       equ 0           ; dword: id dell'oggetto
SU_PEND     equ 4           ; dword: buffer in attesa di commit
SU_PATTACH  equ 8           ; dword: c'e' un attach in attesa
SU_CUR      equ 12          ; dword: buffer mostrato (da rilasciare al prossimo)
SU_WIN      equ 16          ; finestra (0 = non visibile)
SU_XDG      equ 24          ; dword: id di xdg_surface
SU_TOP      equ 28          ; dword: id di xdg_toplevel (0 = nessun ruolo)
SU_FLAGS    equ 32          ; dword: SUF_*
SU_NCB      equ 36          ; dword: frame callback in attesa di commit
SU_CB       equ 40          ; 4 dword
SU_NCC      equ 56          ; dword: frame callback da chiamare al prossimo quadro
SU_CC       equ 60          ; 4 dword
SU_DX0      equ 76          ; danno in attesa (x0, y0, x1, y1), dword
SU_DY0      equ 80
SU_DX1      equ 84
SU_DY1      equ 88
SU_TITLE    equ 96          ; 64 byte
SU_GX       equ 160         ; geometria della finestra dentro la superficie
SU_GY       equ 164         ; (xdg_surface.set_window_geometry; larghezza 0 = tutta)
SU_GW       equ 168
SU_GH       equ 172
SU_ROLE     equ 176         ; dword: SR_*
SU_POPUP    equ 180         ; dword: id di xdg_popup
SU_PARENT   equ 184         ; superficie madre (popup, sottosuperficie)
SU_PX       equ 192         ; dword: posizione rispetto alla madre
SU_PY       equ 196
SU_PW       equ 200         ; dword: dimensione decisa dal posizionatore
SU_PH       equ 204
SU_CLIENT   equ 208
SU_HX       equ 216         ; dword: punto caldo, se fa da cursore
SU_HY       equ 220
SU_IX0      equ 224         ; regione di input in vigore (x0, y0, x1, y1), se SUF_INREG
SU_IY0      equ 228
SU_IX1      equ 232
SU_IY1      equ 236
SU_PIX0     equ 240         ; quella in attesa di commit
SU_PIY0     equ 244
SU_PIX1     equ 248
SU_PIY1     equ 252
SU_TPARENT  equ 256         ; finestra madre (xdg_toplevel.set_parent): un dialogo
SU_MINW     equ 264         ; dword: misure minime e massime chieste (0 = nessuna)
SU_MINH     equ 268
SU_MAXW     equ 272
SU_MAXH     equ 276
SU_SIZEOF   equ 280

SUF_CONFIG  equ 1           ; configure gia' spedito
SUF_DAMAGE  equ 2           ; c'e' un danno in attesa
SUF_CSD     equ 4           ; il programma disegna da se' la cornice
SUF_GRAB    equ 8           ; popup con presa
SUF_MAX     equ 16          ; massimizzata (anche prima di comparire)
SUF_INREG   equ 32          ; ha una regione di input (senza: tutta la superficie)
SUF_PIN     equ 64          ; set_input_region in attesa di commit
SUF_PINR    equ 128         ; ... con una regione (senza: torna tutta)

SR_NONE     equ 0
SR_TOPLEVEL equ 1
SR_POPUP    equ 2
SR_SUB      equ 3
SR_CURSOR   equ 4
