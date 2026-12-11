; Libellula - posta.inc: strutture comuni del client di posta

; --- un conto (account) ---------------------------------------------------------
AC_ADDR     equ 0               ; puntatori a stringhe C
AC_NAME     equ 8
AC_USER     equ 16
AC_PASS     equ 24
AC_IHOST    equ 32
AC_SHOST    equ 40
AC_IPORT    equ 48              ; dword
AC_SPORT    equ 52              ; dword
AC_SENT     equ 56              ; nomi IMAP delle cartelle speciali (dal LIST), stringhe C
AC_TRASH    equ 64
AC_DRAFTS   equ 72
AC_SIZE     equ 128

; --- capacita' del server IMAP (im_caps) ----------------------------------------
CAP_PLAIN   equ 1
CAP_LOGINDIS equ 2
CAP_MOVE    equ 4
CAP_UIDPLUS equ 8
CAP_IDLE    equ 16
CAP_SPECIAL equ 32
CAP_LITPLUS equ 64
CAP_SASLIR  equ 128
CAP_STARTTLS equ 256

; --- flag dei messaggi ------------------------------------------------------------
MF_SEEN     equ 1
MF_ANSW     equ 2
MF_FLAG     equ 4
MF_DEL      equ 8
MF_DRAFT    equ 16
MF_ATT      equ 0x100           ; ha allegati (da BODYSTRUCTURE)

; --- flag delle cartelle -------------------------------------------------------------
FF_NOSEL    equ 1
FF_SENT     equ 2
FF_TRASH    equ 4
FF_DRAFTS   equ 8
FF_JUNK     equ 16
FF_ARCH     equ 32
FF_ALL      equ 64
FF_INBOX    equ 128

; --- record di un messaggio nell'elenco (im_out) ---------------------------------
;   dd lunghezza del record, seq, uid, flag, dimensione; poi data, mittente, oggetto (stringhe C)
ER_LEN      equ 0
ER_SEQ      equ 4
ER_UID      equ 8
ER_FLAGS    equ 12
ER_SIZE     equ 16
ER_STR      equ 20

; --- record di una cartella (im_out) -------------------------------------------------
;   dd lunghezza, flag; db separatore; nome IMAP (stringa C); nome da mostrare (stringa C)
FR_LEN      equ 0
FR_FLAGS    equ 4
FR_DELIM    equ 8
FR_STR      equ 9
