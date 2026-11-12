; Frog OS - gui.inc: strutture condivise tra il compositore (gui.asm) e il
; protocollo Wayland (wl.asm)

SCR_W       equ 1024
SCR_H       equ 768
TITLE_H     equ 22          ; barra del titolo
BORDER      equ 1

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
W_SIZEOF    equ 136

WF_CONSOLE  equ 1           ; la finestra con la console di testo del kernel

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
SU_SIZEOF   equ 160

SUF_CONFIG  equ 1           ; configure gia' spedito
SUF_DAMAGE  equ 2           ; c'e' un danno in attesa
