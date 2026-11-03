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
T_FDS       equ 192         ; 64 puntatori a file
T_CLOEXEC   equ 704         ; 64 byte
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
T_SIZEOF    equ 3536

TS_READY    equ 1
TS_BLOCKED  equ 2
TS_ZOMBIE   equ 3

KSTACK_SIZE equ 16384

SIG_DFL     equ 0
SIG_IGN     equ 1
SIGINT      equ 2
SIGKILL     equ 9
SIGSEGV     equ 11
SIGPIPE     equ 13
SIGCHLD     equ 17
