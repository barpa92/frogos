; =============================================================================
;  Frog OS - vfs.inc: strutture e costanti condivise del filesystem
; =============================================================================

; --- inode (152 byte, nell'heap del kernel) -----------------------------------
I_MODE      equ 0           ; dword: tipo + permessi (come st_mode)
I_NLINK     equ 4           ; dword: voci di directory che lo nominano
I_INO       equ 8
I_SIZE      equ 16
I_DATA      equ 24          ; file: contenuto; link: destinazione (con NUL)
I_CAP       equ 32          ; byte allocati; 0 = dati nell'initramfs (sola lettura)
I_PARENT    equ 40          ; directory: genitore ("..")
I_DEV       equ 48          ; dispositivo a caratteri: tipo (DEV_*)
I_MTIME     equ 56
I_REFS      equ 64          ; riferimenti da file aperti e cwd
I_RDEV      equ 72
I_CHILDREN  equ 80          ; directory: prima voce
I_EINO      equ 96          ; ext2: numero di inode sul disco (0 = solo in RAM)
I_ELINKS    equ 104         ; ext2: dword, link sul disco (i_links_count)
I_EFLAGS    equ 108         ; ext2: dword, EF_*
I_HNEXT     equ 112         ; ext2: catena della tabella degli inode caricati
I_EBLOCKS   equ 120         ; ext2: settori da 512 byte occupati (i_blocks)
I_EMNT      equ 128         ; ext2: il mount a cui appartiene (0 = solo in RAM)
I_GEN       equ 136         ; attivita' (eventfd...): epoll EPOLLET la confronta
I_UID       equ 144         ; dword: proprietario
I_GID       equ 148         ; dword: gruppo
I_SIZEOF    equ 152

EF_LOADED   equ 1           ; cartella ext2 gia' letta dal disco
EF_MNTROOT  equ 2           ; radice di un mount (copre la cartella di sotto)
EF_PCACHE   equ 4           ; file con pagine nella cache delle mappature (pcache.asm)

; --- intestazione di un mount ext2 (poi la copia delle sue variabili) --------
M_RO        equ 0
M_DEV       equ 8           ; disco: 0 = vda, 1 = vdb...
M_ROOT      equ 16          ; radice nel VFS
M_PARENT    equ 24          ; mount che contiene la radice (0 = RAM)
M_LINE      equ 32          ; riga di /proc/mounts (320 byte)
M_SAVED     equ 352         ; copia dell'inode coperto (I_SIZEOF byte)
M_CTX       equ 512

; --- voce di directory -------------------------------------------------------
D_NEXT      equ 0           ; deve restare a 0: un puntatore alla voce e' anche
D_INODE     equ 8           ; l'indirizzo del suo campo "next"
D_NAME      equ 16

; --- file aperto ("open file description", condivisa da dup) ----------------
F_INODE     equ 0
F_POS       equ 8
F_FLAGS     equ 16
F_REFS      equ 24
F_DATA      equ 32          ; /proc: contenuto generato all'open
F_LEN       equ 40
F_SIZEOF    equ 48

FD_MAX      equ 1024        ; come RLIMIT_NOFILE di Linux
PATH_MAX    equ 1024
FILE_MAX    equ 256 << 20

S_IFMT      equ 0xF000
S_IFDIR     equ 0x4000
S_IFREG     equ 0x8000
S_IFLNK     equ 0xA000
S_IFCHR     equ 0x2000
S_IFIFO     equ 0x1000
S_IFSOCK    equ 0xC000
S_IFBLK     equ 0x6000

DEV_NULL    equ 1
DEV_ZERO    equ 2
DEV_CONSOLE equ 3
DEV_RANDOM  equ 4
DEV_PROC    equ 5
DEV_VDA     equ 6
DEV_SHM     equ 7           ; file a pagine condivisibili (memfd, MAP_SHARED)
DEV_WAYLAND equ 8           ; (non usato)
DEV_PTMX    equ 9           ; /dev/ptmx: aprirlo crea un terminale (pty.asm)
DEV_PTM     equ 10          ; capo master di un pty
DEV_PTS     equ 11          ; capo slave: /dev/pts/N
DEV_EPOLL   equ 12          ; epoll (epoll.asm): I_DATA = tabella
DEV_EVENTFD equ 13          ; eventfd: I_DATA = contatore
DEV_DSP     equ 14          ; /dev/dsp: scheda audio AC97 (audio.asm)
DEV_INOTIFY equ 15          ; inotify (inotify.asm): I_DATA = coda e stato
DEV_SNDCTL  equ 16          ; /dev/snd/controlC0: controllo ALSA (alsa.asm)
DEV_SNDPCM  equ 17          ; /dev/snd/pcmC0D0p: PCM ALSA (alsa.asm)
DEV_MIXER   equ 18          ; /dev/mixer: mixer OSS (alsa.asm)

O_ACCMODE   equ 3
O_RDONLY    equ 0
O_WRONLY    equ 1
O_RDWR      equ 2
O_CREAT     equ 0x40
O_EXCL      equ 0x80
O_TRUNC     equ 0x200
O_APPEND    equ 0x400
O_NONBLOCK  equ 0x800
O_DIRECTORY equ 0x10000
O_NOFOLLOW  equ 0x20000
O_CLOEXEC   equ 0x80000

AT_FDCWD            equ -100
AT_SYMLINK_NOFOLLOW equ 0x100
AT_REMOVEDIR        equ 0x200
AT_SYMLINK_FOLLOW   equ 0x400
AT_EMPTY_PATH       equ 0x1000

NF_FOLLOW   equ 1           ; namei: segui il link simbolico finale
NF_PARENT   equ 2           ; namei: fermati alla directory che contiene l'ultimo nome

EPERM       equ 1
ENOENT      equ 2
EIO         equ 5
EBADF       equ 9
ENOMEM      equ 12
EACCES      equ 13
EFAULT      equ 14
EBUSY       equ 16
EEXIST      equ 17
EXDEV       equ 18
ENODEV      equ 19
ENOTDIR     equ 20
EISDIR      equ 21
EINVAL      equ 22
EMFILE      equ 24
ENOTTY      equ 25
EFBIG       equ 27
ENOSPC      equ 28
ESPIPE      equ 29
EROFS       equ 30
ERANGE      equ 34
ENAMETOOLONG equ 36
ENOTEMPTY   equ 39
ELOOP       equ 40

HHDM        equ 0xFFFF800000000000

; salta a %1 se rax contiene un errore (-4095..-1), come IS_ERR di Linux
%macro IFERR 1
    cmp rax, -4095
    jae %1
%endmacro
