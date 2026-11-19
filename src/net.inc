; =============================================================================
;  Frog OS - net.inc: strutture condivise dallo stack di rete
;  Indirizzi IP: dword cosi' come stanno nel pacchetto (ordine di rete).
;  Porte: nell'ordine della CPU.
; =============================================================================

; --- socket (nell'heap; S_NEXT li tiene tutti in una lista) -------------------
S_NEXT      equ 0
S_TYPE      equ 8           ; dword: SOCK_STREAM, SOCK_DGRAM, SOCK_RAW
S_PROTO     equ 12          ; dword
S_STATE     equ 16          ; dword: ST_* (TCP)
S_FLAGS     equ 20          ; dword: SF_*
S_LADDR     equ 24          ; dword
S_LPORT     equ 28          ; dword
S_RADDR     equ 32          ; dword
S_RPORT     equ 36          ; dword
S_ERR       equ 40          ; dword: errore in sospeso (SO_ERROR)
S_REFS      equ 44          ; dword: chiamate di sistema che lo stanno usando
S_RXBUF     equ 48          ; TCP: anello di ricezione / UDP, RAW: primo datagramma
S_RXHEAD    equ 56          ; TCP: testa               / UDP, RAW: ultimo
S_RXLEN     equ 64          ; TCP: byte presenti       / UDP, RAW: byte in coda
S_TXBUF     equ 72          ; TCP: anello di spedizione (dal byte snd_una)
S_TXHEAD    equ 80
S_TXLEN     equ 88          ; byte non ancora confermati (spediti e no)
S_SND_UNA   equ 96          ; dword
S_SND_NXT   equ 100
S_SND_WND   equ 104         ; finestra dell'altro capo
S_ISS       equ 108
S_RCV_NXT   equ 112
S_IRS       equ 116
S_MSS       equ 120
S_CWND      equ 124         ; finestra di congestione (byte)
S_RTX       equ 128         ; qword: tick della ritrasmissione (0 = spento)
S_RTO       equ 136         ; dword: attesa corrente (tick)
S_RTXN      equ 140         ; dword: ritrasmissioni di fila
S_PARENT    equ 144         ; socket in ascolto che ha generato questo
S_ACCQ      equ 152         ; in ascolto: connessioni pronte per accept
S_ANEXT     equ 160
S_BACKLOG   equ 168         ; dword
S_PENDING   equ 172         ; dword: figli non ancora accettati
S_TIMER2    equ 176         ; qword: tick di fine vita (TIME_WAIT, orfani)
S_DUPACK    equ 184         ; dword
S_SSTHRESH  equ 188         ; dword
S_RCVTIMEO  equ 192         ; qword: tick (0 = nessun limite)
S_SNDTIMEO  equ 200
S_LASTWND   equ 208         ; dword: ultima finestra annunciata
S_SND_MAX   equ 212         ; dword: il numero di sequenza piu' alto mai spedito
S_GEN       equ 216         ; attivita' (sock_wake): epoll EPOLLET la confronta
S_SIZEOF    equ 224

SOCK_STREAM equ 1
SOCK_DGRAM  equ 2
SOCK_RAW    equ 3
SOCK_UNIX   equ 5           ; AF_UNIX verso il compositore: S_RXBUF = programma Wayland (wl.asm)

SF_BOUND    equ 1
SF_ORPHAN   equ 2           ; il file e' chiuso: il TCP finisce da solo
SF_FINPEND  equ 4           ; l'applicazione ha chiuso la scrittura
SF_FINSENT  equ 8
SF_FINACKED equ 0x10
SF_FINRCVD  equ 0x20
SF_CONN     equ 0x40        ; UDP con destinazione fissa (connect)
SF_REUSE    equ 0x80
SF_DEAD     equ 0x100       ; da liberare appena nessuno lo usa
SF_BROADCAST equ 0x200
SF_HDRINCL  equ 0x400

ST_CLOSED     equ 0
ST_LISTEN     equ 1
ST_SYN_SENT   equ 2
ST_SYN_RCVD   equ 3
ST_EST        equ 4
ST_FIN_WAIT1  equ 5
ST_FIN_WAIT2  equ 6
ST_CLOSE_WAIT equ 7
ST_CLOSING    equ 8
ST_LAST_ACK   equ 9
ST_TIME_WAIT  equ 10

TCP_BUF     equ 65536       ; anelli di ricezione e spedizione
TCP_MSS     equ 1460

; datagramma in coda (UDP, RAW)
DG_NEXT     equ 0
DG_LEN      equ 8
DG_ADDR     equ 16          ; dword: mittente
DG_PORT     equ 20          ; dword
DG_DATA     equ 24


ENETUNREACH equ 101
ECONNRESET  equ 104
ENOBUFS     equ 105
EISCONN     equ 106
ENOTCONN    equ 107
ETIMEDOUT   equ 110
ECONNREFUSED equ 111
EHOSTUNREACH equ 113
EALREADY    equ 114
EINPROGRESS equ 115
EMSGSIZE    equ 90
EPROTOTYPE  equ 91
ESOCKTNOSUPPORT equ 94
EPROTONOSUPPORT equ 93
EOPNOTSUPP  equ 95
EAFNOSUPPORT equ 97
EADDRINUSE  equ 98
EADDRNOTAVAIL equ 99
ENOTSOCK    equ 88
EDESTADDRREQ equ 89
ENOPROTOOPT equ 92
EAGAIN      equ 11
EINTR       equ 4
EPIPE       equ 32
EOPNOTSUP   equ 95
