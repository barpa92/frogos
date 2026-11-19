; =============================================================================
;  Frog OS - task.inc: struttura di un processo (task)
;
;  Lo stato "corrente" (cr3, brk, fd, cwd...) vive in variabili globali usate
;  da tutto il kernel; al cambio di contesto viene salvato nella struttura del
;  processo uscente e caricato da quella del processo entrante.
; =============================================================================
T_NEXT      equ 0           ; lista di tutti i processi
T_PID       equ 8
T_PARENT    equ 16          ; puntatore al task padre
T_STATE     equ 24
T_WCHAN     equ 32          ; su cosa dorme (BLOCKED)
T_RSP       equ 40          ; rsp del kernel salvato da switch_to
T_KSTACK    equ 48          ; base dello stack del kernel (0 per il task 0)
T_KTOP      equ 56
T_STATUS    equ 64          ; stato di uscita nel formato di wait4
T_PGID      equ 72
T_SID       equ 80
T_KILL      equ 88          ; segnale fatale in sospeso (0 = nessuno)
T_FSBASE    equ 96
T_CR3       equ 104         ; 0 = solo meta' alta (task del kernel)
T_BRK_START equ 112
T_BRK       equ 120
T_BRK_MAPPED equ 128
T_MMAP_NEXT equ 136
T_CWD       equ 144
T_UMASK     equ 152
T_NAME      equ 160         ; 32 byte
T_GSBASE    equ 192         ; GS_BASE dell'utente (arch_prctl; wasm2c in Firefox)
; 200-767: liberi (erano i 64 file descriptor, ora in fondo)
T_SIGACT    equ 768         ; 64 x struct k_sigaction (handler, flags, restorer, mask)
T_FX        equ 2816        ; 512 byte per fxsave (allineati a 16)
T_SIGPEND   equ 3328        ; segnali in attesa (bit n-1 = segnale n)
T_SIGMASK   equ 3336        ; segnali bloccati
T_SIGSAVED  equ 3344        ; maschera da ripristinare dopo sigsuspend
T_SIGRESTORE equ 3352
T_UTIME     equ 3360        ; tick passati nel ring 3
T_STIME     equ 3368        ; tick passati nel kernel
T_START     equ 3376        ; tick alla nascita
T_CMDLEN    equ 3384
T_PROCDIR   equ 3392        ; inode di /proc/<pid>
T_CMDLINE   equ 3400        ; argv separati da NUL (128 byte), per /proc
T_SCRATCH   equ 3528        ; copia dei buffer di lavoro mentre dorme sul disco
; --- thread: un thread e' un task che condivide col suo capogruppo memoria,
; file, cartella corrente e gestori dei segnali. Lo stato condiviso (da T_CR3
; a T_SIGACT) vale solo nella struttura del capogruppo.
T_LEADER    equ 3536        ; capogruppo (un processo normale: se stesso)
T_TGID      equ 3544        ; pid del processo (quello di getpid)
T_NTHREADS  equ 3552        ; (capogruppo) thread ancora vivi
T_CTID      equ 3560        ; CLONE_CHILD_CLEARTID: azzerato e svegliato all'uscita
T_DEADLINE  equ 3568        ; attesa a tempo: tick di scadenza (-1 scaduta, -2 svegliata)
T_GEXIT     equ 3576        ; (capogruppo) 1 = tutto il processo sta uscendo
T_GSTATUS   equ 3584        ; (capogruppo) stato di uscita del processo
T_ALARM     equ 3592        ; alarm/setitimer: tick del prossimo SIGALRM (0 = spento)
; --- credenziali del processo (nel capogruppo): reale, effettivo, salvato ---
T_UID       equ 3600        ; dword
T_EUID      equ 3604
T_SUID      equ 3608
T_GID       equ 3612
T_EGID      equ 3616
T_SGID      equ 3620
T_ITIVAL    equ 3624        ; setitimer: intervallo di ripetizione (tick)
T_CTTY      equ 3632        ; terminale di controllo: indice del pty + 1 (0 = la console)
T_EXE       equ 3648        ; (capogruppo) percorso assoluto del programma, per /proc/<pid>/exe (256 byte)
; --- (capogruppo) file descriptor: copiati da/verso fd_table e fd_cloexec al
; cambio di processo, solo fino a T_FDHI (il piu' alto mai usato, +1) ---
T_FDS       equ 3904        ; FD_MAX (1024) puntatori a file
T_CLOEXEC   equ 12096       ; FD_MAX byte
T_FDHI      equ 13120
T_SYSNO     equ 13128       ; syscall in corso (per /proc/tasks)
; --- (capogruppo) riserve di mmap senza PTE (PROT_NONE anonime): (inizio, fine)
RSV_N       equ 128
T_RSV       equ 13136
T_NRSV      equ T_RSV + RSV_N * 16
T_SIZEOF    equ T_NRSV + 8

TS_READY    equ 1
TS_BLOCKED  equ 2
TS_ZOMBIE   equ 3
TS_DEAD     equ 4           ; thread finito (o capogruppo uscito prima degli altri)

KSTACK_SIZE equ 16384

SIG_DFL     equ 0
SIG_IGN     equ 1
SIGINT      equ 2
SIGKILL     equ 9
SIGSEGV     equ 11
SIGPIPE     equ 13
SIGALRM     equ 14
SIGCHLD     equ 17
