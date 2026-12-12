# Frog OS 0.17

Kernel Unix-like per x86-64 scritto in NASM, con obiettivo di compatibilità binaria con Linux.
Con il sistema: il browser Girino, il file manager Stagno, l'editor Ninfea, Loto (immagini),
Raganella (musica e video) e Libellula (posta), tutti in assembly.

## Schermate

| | |
|---|---|
| ![Girino su Wikipedia](docs/img/girino.png) | ![Libellula, la posta](docs/img/libellula.png) |
| **Girino**, il browser (HTML, CSS, JavaScript, TLS 1.3) | **Libellula**, la posta (IMAP/SMTP, mail HTML) |
| ![Raganella, musica](docs/img/musica.png) | ![Raganella, video H.264](docs/img/video.jpg) |
| **Raganella**, musica: copertina, titolo, elenco | **Raganella**, video: MP4 H.264 + AAC a 720p |
| ![Loto](docs/img/loto.jpg) | ![Stagno](docs/img/stagno.png) |
| **Loto**, le immagini (PNG, JPEG, GIF, WebP, SVG) | **Stagno**, il file manager |

![Le applicazioni (tasto Super)](docs/img/applicazioni.png)

Le schermate vengono da FrogOS in QEMU (1024x768); la posta e' quella del server di prova
`tools/mailtest/`, l'immagine, il brano e il video sono frattali generati con ffmpeg.

## Progetti in sviluppo

- **Compilatori nativi**, scritti da zero in assembly, per compilare dentro FrogOS:
  **Gracida**, assemblatore compatibile con NASM con linker ELF64 (branch `assemblatore`:
  preprocessore, passate, uscita ELF64), e **Rospo**, compilatore C17 con la libc musl di Alpine
  (branch `compilatore-c`: preprocessore, tipi, parser di dichiarazioni, espressioni e istruzioni;
  manca la generazione del codice).
- **Lettore PDF**: struttura e flussi compressi (inflate c'e' gia'), testo, linee e riempimenti,
  immagini JPEG/Flate; poi i font incorporati (TrueType, CFF/Type 1).
- **Multiprocessore (SMP)**: oggi il kernel usa un solo core. Servono l'avvio degli altri
  processori (APIC locale, INIT/SIPI), uno scheduler con una coda per CPU, lock nel kernel,
  TLB shootdown e i thread dei programmi su piu' core.
- **Finestre flottanti come in Windows o Pop!_OS** (col tiling spento): trascinare una finestra
  sul bordo sinistro o destro dello schermo la mette su meta' schermo, in alto la massimizza,
  negli angoli su un quarto (con l'anteprima dell'area); ridimensionamento da tutti i lati e
  gli angoli (oggi solo destro e basso); staccarla dal bordo la riporta alla misura di prima.
- **Miglioramenti di Girino**:
  - impaginazione dei siti grandi: su Wikipedia l'indice laterale spinge giu' il testo e le icone
    fatte con `mask-image` sono quadrati neri;
  - TLS 1.2 (oggi i server solo 1.2 non si aprono), certificati RSA-PSS ed Ed25519, revoca
    (OCSP/CRL);
  - MSE con MP4 frammentati (H.264/AAC in streaming), H.264 interlacciato e a 10 bit, VP9 a 10 bit;
  - emoji e caratteri fuori dal font (oggi un quadratino);
  - JavaScript: BigInt a precisione arbitraria, regex piu' veloci su testi grandi, interprete e
    GC piu' rapidi (YouTube impiega ancora ~14 s di CPU per arrivare a riposo).

## Requisiti
`nasm`, `binutils` (ld, objcopy), `gcc` con glibc statica (`libc6-dev`),
`python3`, `qemu-system-x86_64`, `make`.

## Uso
    make                # compila build/frog.bin (immagine) e build/frog.elf (simboli)
    make run            # avvia in QEMU con finestra VGA (128 MiB)
    make run MEM=2G     # ...con piu' RAM
    make run-serial     # avvia in QEMU nel terminale (seriale)
    make run-disk       # avvia dal disco: radice ext2 su /dev/vda, dati su /dev/vdb
    make rootdisk       # ricrea da capo il disco di sistema (build/root.img)
    make run-alpine     # Alpine Linux (programmi dinamici, apk) sul kernel Frog
    make test           # test automatici (128 MiB e 2 GiB)
    FROG_BIGMEM=1 make test   # anche 5 GiB: serve molta RAM sul PC

## Programmi Linux
I programmi in `user/` sono normali eseguibili Linux statici (C con glibc o
assembly). `make` li compila in `build/rootfs/bin/` e li impacchetta in
`build/initramfs.cpio` (formato cpio newc, come Linux), che QEMU passa al
kernel come modulo. Dalla shell di Frog:

    ls /bin             # elenca una cartella (anche: cat, cd, pwd)
    ciao uno due        # esegue /bin/ciao con due argomenti
    saluta              # /bin/saluta e' un link simbolico a ciao
    fstest /tmp         # prova il filesystem (stesso output che su Linux)
    strace hello        # mostra le chiamate di sistema

All'avvio l'initramfs diventa un filesystem in RAM modificabile (come il
rootfs di Linux), con /dev (null, zero, console, tty, random, urandom) e
/tmp. I file in `rootfs/` finiscono cosi' come sono nell'initramfs.

Per provarne uno tuo: mettilo in `user/` (oppure copia un binario statico in
`build/rootfs/bin/`) e rilancia `make run`.

## Mappa della memoria virtuale (come Linux x86-64)
    0x0000000000000000  meta' bassa: processi utente 
    0xFFFF800000000000  mappa diretta di tutta la RAM fisica
    0xFFFFC00000000000  heap del kernel (kmalloc/kfree)
    0xFFFFFFFF80000000  immagine del kernel

## Dischi (virtio-blk + ext2)
Frog gestisce fino a quattro dischi virtio (`/dev/vda` ... `/dev/vdd`, maggiore
254 come su Linux) e piu' filesystem ext2 montati insieme, anche uno dentro
l'altro. Le richieste al disco finiscono con un interrupt: il processo che
aspetta dorme e la CPU passa agli altri. Una buffer cache unica (1/16 della
RAM) tiene blocchi di dati e metadati; i blocchi letti in sequenza arrivano
a gruppi di 16 KiB.

`make` crea due immagini:
- `build/disk.img`: disco dei dati, ext2 da 4 MiB costruito da `disk/`;
- `build/root.img`: disco di sistema, ext2 da 32 MiB con lo stesso albero
  dell'initramfs (BusyBox, /etc, i programmi di prova). Si crea una volta
  sola, cosi' le modifiche restano; `make rootdisk` lo ricrea.

Con `make run` si parte dall'initramfs e il disco dei dati e' `/dev/vda`:

    mount /mnt                  # come in /etc/fstab: mount -t ext2 /dev/vda /mnt
    ls -l /mnt; df /mnt
    echo ciao > /mnt/nota.txt   # si legge e si scrive davvero sul disco
    cp /bin/busybox /mnt/ && /mnt/busybox echo eseguito dal disco
    sync                        # metadati subito sul disco
    umount /mnt                 # EBUSY se qualcosa sotto /mnt e' in uso
    mount -o ro -t ext2 /dev/vda /mnt     # sola lettura (EROFS)

Con `make run-disk` il kernel riceve `root=/dev/vda`: monta l'ext2 del disco
di sistema su `/` e lancia `/sbin/init` da li'. `/dev`, `/proc` e `/tmp`
restano in RAM sopra le cartelle omonime del disco (come devtmpfs, proc e
tmpfs su Linux); `rcS` monta il disco dei dati `/dev/vdb` su `/mnt`. Tutto
cio' che si cambia fuori da /tmp resta dopo il riavvio. `poweroff` lascia i
dischi "puliti".

Il driver ext2: file, cartelle, link simbolici e fisici, rename, troncamento,
permessi e date, blocchi diretti, indiretti e doppi indiretti, file
cancellati ma ancora aperti, disco pieno (ENOSPC), EXDEV tra dischi diversi.
Le cartelle si leggono dal disco solo quando servono; i dati dei file vanno
subito sul disco, mentre bitmap, inode e cartelle restano in cache e vengono
scritti con `sync`, `umount`, allo spegnimento oppure da soli dopo un
secondo di inattivita'. Dalla shell del kernel (`-append frogsh`) il comando
`disco` mostra interrupt e statistiche della cache.

Dopo l'uso si possono controllare le immagini dal PC:

    e2fsck -fn build/root.img
    debugfs -R "ls -l /" build/disk.img

### ext4
Lo stesso driver legge e scrive ext3 ed ext4 (`src/ext4.inc`), anche un
disco creato con `mkfs.ext4` senza opzioni (su Fedora: has_journal, extent,
64bit, flex_bg, metadata_csum, metadata_csum_seed, orphan_file...):

    mount -t ext4 /dev/vda /mnt         # /proc/mounts dice ext2, ext3 o ext4

- extent: albero di qualsiasi profondita' in lettura; scrivendo, l'extent
  precedente si allunga se il blocco nuovo e' contiguo (balloc prova per primo
  il blocco subito dopo), una foglia piena si divide e una radice piena scende
  di un livello; il troncamento libera extent e nodi rimasti vuoti. Gli
  extent preallocati (`fallocate`) si leggono come zeri e alla prima
  scrittura si azzerano sul disco. I file nuovi usano gli extent, fino a
  2^32 blocchi;
- descrittori di gruppo da 64 byte (fino a 2^32 blocchi), flex_bg, sparse_super2;
- gruppi mai inizializzati (BLOCK_UNINIT, INODE_UNINIT, itable_unused): la
  bitmap si ricostruisce la prima volta che si alloca li';
- checksum crc32c (metadata_csum) di superblocco, descrittori, bitmap, inode,
  nodi degli extent, blocchi delle cartelle (la coda da 12 byte) e degli
  attributi estesi; crc16 dei descrittori (gdt_csum) sui dischi piu' vecchi.
  I checksum dei blocchi nella cache si calcolano quando il blocco va sul
  disco, quelli di bitmap e descrittori quando si scrivono i descrittori;
- inode da 256 byte con i campi estesi (crtime, extra_isize);
- il journal non si usa: un disco smontato bene ha il journal vuoto e resta
  coerente senza. Se il journal va recuperato (needs_recovery) il disco si
  monta in sola lettura: prima `e2fsck`. Anche quota, project, verity e
  funzioni sconosciute "di sola lettura" danno un mount in sola lettura;
- le cartelle con l'indice htree si leggono come lineari e perdono l'indice
  alla prima modifica (come in ext2): con i checksum i blocchi dell'indice
  diventano blocchi normali con la loro coda.

Vengono rifiutati: inline_data, bigalloc, meta_bg, cifratura, casefold,
journal esterno. Dopo l'uso `e2fsck -fn` sul PC non trova errori; la
prova `ext4` di `tools/test.py` lo controlla.

## Alpine Linux e programmi dinamici
`make run-alpine` avvia Frog con un disco che contiene il "minirootfs"
ufficiale di Alpine Linux, senza ricompilare nulla: `init` e la shell sono il
BusyBox dinamico di Alpine, caricato dal linker `ld-musl` con le sue librerie
condivise. Il kernel offre quello che serve a una distribuzione:

- linker dinamico (PT_INTERP), `mmap` di file a qualsiasi offset, librerie
  condivise musl e glibc;
- thread POSIX (clone con memoria condivisa, futex, TLS, attese a tempo);
- utenti e permessi: proprietario e gruppo dei file, setuid, `adduser`, `su`;
- il gestore di pacchetti `apk`:

      apk add --allow-untrusted /root/frog-saluto-1.0-r0.apk
      saluto
      apk del frog-saluto

  (il pacchetto di prova e' creato da `tools/mkapk.py` a partire da `pkg/`).

Sotto `/opt/host/bin` ci sono alcuni programmi **glibc** copiati dal PC con le
loro librerie (`tools/addhost.sh`): `bash`, `perl`, `ls` e `threads-dyn`
(`user/threads.c`). Girano cosi' come sono:

    /opt/host/bin/bash -c 'echo $BASH_VERSION'
    /opt/host/bin/perl -e 'print sqrt(2), "\n"'
    /opt/host/bin/threads-dyn

Il disco si crea la prima volta con `git clone` del repository ufficiale
`alpinelinux/docker-alpine`.

## Rete
Frog ha uno stack TCP/IP scritto in assembly e i socket di Linux:

- driver **virtio-net** (`src/virtnet.asm`): la scheda e' `eth0`;
- **ARP, IPv4, ICMP, UDP, TCP** (`src/net.asm`, `src/tcp.asm`): connessioni
  in uscita e in entrata, finestre, ritrasmissioni con attesa che raddoppia,
  ritrasmissione rapida, controllo della congestione essenziale, loopback;
- **socket** (`src/socket.asm`): `socket`, `bind`, `listen`, `accept`,
  `connect`, `send*`/`recv*`, `poll`, `select`, opzioni, e gli ioctl usati da
  `ifconfig` e `route`. TCP, UDP e socket RAW per il ping; solo IPv4.

`make run`, `make run-disk` e `make run-alpine` collegano la scheda alla rete
"user" di QEMU: Frog e' 10.0.2.15, il gateway 10.0.2.2, il DNS 10.0.2.3 (in
`/etc/resolv.conf`), e attraverso il PC si esce su Internet. La porta 8080
del PC arriva alla 80 di Frog. Da dentro Frog:

    ifconfig                    # eth0 e lo
    ping -c 3 10.0.2.2
    nslookup alpinelinux.org
    wget -O - http://example.org/
    httpd -p 80 -h /etc         # dal PC: http://localhost:8080/motd
    nc -l -p 5000               # un server TCP al volo

Su Alpine (`make run-alpine`) `apk` scarica dai repository. Verificato con
un repository HTTP locale (`apk add -X http://.../repo NOME`); i repository
ufficiali, che usano HTTPS, restano da provare su una macchina con accesso
a Internet:

    apk update && apk add nano

Gli indirizzi si cambiano con `ifconfig eth0 <ip> netmask <maschera>` e
`route add default gw <gateway>`; non c'e' ancora un client DHCP.

I test della rete (`tools/test.py`, serve root) usano un'interfaccia tap: il
PC diventa il vicino 10.0.2.2 e offre HTTP, DNS ed eco UDP con
`tools/netpeer.py`; `tools/mkrepo.py` crea un piccolo repository apk. Il
cavo virtuale viene staccato a meta' dei trasferimenti per provare le
ritrasmissioni.

## Grafica (Wayland)
Frog ha un sistema a finestre **compatibile con Wayland**, e il compositore
sta **dentro il kernel**, in assembly. Un programma apre il socket
`$XDG_RUNTIME_DIR/wayland-0` e parla il protocollo di sempre (anche con la
`libwayland-client` di sempre); a rispondere non c'e' un processo, c'e' il
kernel. Ogni richiesta e' una chiamata di sistema eseguita subito: nessun
cambio di contesto tra chi disegna e chi mostra, nessun processo "server".

- **memoria anonima condivisa** (`pc_anon` in `src/pcache.asm`): `mmap(MAP_SHARED | MAP_ANONYMOUS)` resta in comune
  coi processi creati con fork; ogni pagina nasce al primo accesso di chiunque (prova: `shmtest`);
- **memoria condivisa** (`src/shm.asm`): `memfd_create` e `mmap(MAP_SHARED)`
  veri. I pixel di una finestra non si copiano mai: il compositore li legge
  dalle stesse pagine fisiche in cui il programma li scrive;
- **schermo** (`src/gui.asm`): Bochs VBE (la VGA di QEMU), 1024x768 a 32 bit.
  Si ricompongono solo i rettangoli cambiati, una riga per volta in un
  buffer di 4 KiB, poi la riga va sullo schermo: niente copia dello schermo
  in RAM;
- **protocollo** (`src/wl.asm`, `src/unix.asm`): `wl_display`, `wl_registry`,
  `wl_compositor`, `wl_shm` (ARGB8888 e XRGB8888), `wl_surface` con danni e
  frame callback, `wl_seat` con `wl_pointer` e `wl_keyboard` (mappa dei tasti
  xkb, layout US), `wl_output`, `xdg_wm_base`/`xdg_surface`/`xdg_toplevel`,
  `zxdg_decoration_manager_v1`. I file viaggiano sul socket con SCM_RIGHTS;
- **finestre**: cornice e titolo disegnati dal compositore, clic per portare
  in cima e dare la tastiera, trascinamento dalla barra del titolo, bottoni
  per ridurre a icona (nel dock, vedi "Tiling e dock") e per chiudere; mouse PS/2;
- la **console di testo** del kernel diventa una finestra (col font della
  VGA): la shell resta sempre a portata di clic.

Lo schermo resta in modo testo finche' un programma Wayland non si collega.
`XDG_RUNTIME_DIR` e' gia' impostata a `/tmp`. Da `make run`:

    wlraw &                     # una finestra (protocollo parlato a mano, senza librerie)
    wlraw Animata 300 200 a &   # ...animata con i frame callback
    cat /proc/gui               # schermo, puntatore e finestre

e da `make run-alpine`, un programma collegato alle vere libwayland-client e
libxkbcommon di Debian (si disegna trascinando, il tasto destro cambia
colore, `c` pulisce, Esc chiude):

    /opt/host/bin/wlpaint &

Dalla versione 0.15 il protocollo copre anche cio' che serve alle librerie
grafiche: menu e liste a comparsa (`xdg_popup` con `xdg_positioner`),
sottosuperfici, copia-incolla tra programmi (`wl_data_device`), cursori
scelti dal programma, ridimensionamento dai lati destro e basso della
cornice, massimizzazione (doppio clic sul titolo), finestre senza cornice
per chi se la disegna da se', e il protocollo di KDE con cui GTK 3 chiede
la cornice al compositore.

Limiti di oggi: niente trascinamento tra finestre (drag and drop), niente
trasparenze (tranne il cursore), un solo schermo a 1024x768, niente
dmabuf/GPU: chi usa OpenGL passa da Mesa col processore. **Qt non e' stato
provato** (sul PC di sviluppo manca il suo modulo Wayland): usa le stesse
parti del protocollo di GTK, ma finche' non gira non lo do per buono.

## Scrivania: GTK, SDL, terminale (0.15)
`make run-desktop` avvia Alpine con la grafica e alcuni programmi veri,
presi dal PC con le loro librerie e **non ricompilati**:

    frogterm &                          # terminale: una shell in una finestra
    /opt/host/bin/gtkdemo &             # GTK 3: casella, bottone, lista, menu
    SDL_VIDEODRIVER=wayland /opt/host/bin/sdldemo &     # SDL 2 (OpenGL ES via Mesa)
    /opt/host/bin/wlpaint &             # libwayland "nuda"

- **frogterm** (`user/frogterm.c`): emulatore di terminale senza librerie.
  Font e layout di tastiera li chiede al kernel (`/proc/font`,
  `/proc/keymap`); un solo buffer condiviso, ridisegna solo le righe
  cambiate. Ci girano vi, top, less.
- **pseudo-terminali** (`src/pty.asm`): `/dev/ptmx` e `/dev/pts/N` come su
  Linux, con disciplina di linea, Ctrl-C/Ctrl-Z/Ctrl-D, modo raw,
  dimensioni della finestra, terminale di controllo.
- **audio** (`src/audio.asm`): scheda AC97 (in QEMU `-device AC97`) e `/dev/dsp` con l'interfaccia OSS
  (frequenza 8000-48000 Hz, 8 o 16 bit, mono o stereo, GETOSPACE/GETODELAY/SYNC); 32 buffer da 4 KB in DMA,
  senza interrupt. Prova: `tono [Hz] [secondi] [u8]`. Gli script di avvio (`tools/avvio/`, copiati accanto a
  `frog.bin` nella cartella per l'utente) e `make run*` collegano la scheda agli altoparlanti del PC: `AUDIO`
  vale `auto` (pipewire, poi pa, alsa, sdl: `tools/audiodev.sh`; dsound in `avvia-frog.bat`), `none` (muta) o
  `wav` (registra: `run/audio.wav`; `python3 tools/wavinfo.py run/audio.wav` ne misura durata, buchi e
  frequenze). Senza `-device AC97` FrogOS non ha scheda e non suona nulla.
- **ALSA nativo** (`src/alsa.asm`): `/dev/snd/controlC0` e `/dev/snd/pcmC0D0p` con gli ioctl del plugin `hw`
  di alsa-lib (INFO, HW_REFINE/HW_PARAMS con gli intervalli e le regole del kernel Linux, SW_PARAMS,
  PREPARE/START/DROP/DRAIN/PAUSE, STATUS, DELAY, HWSYNC, SYNC_PTR, CHANNEL_INFO, REWIND/FORWARD,
  WRITEI_FRAMES) e `mmap` del buffer e delle pagine di stato e di controllo; `/proc/asound` (cards, pcm,
  devices, version). La scheda suona direttamente dal buffer di ALSA (un periodo per descrittore, riscritti
  man mano); senza interrupt la posizione si legge a ogni tick e a ogni chiamata. Formato della scheda
  S16_LE stereo 8000-48000 Hz; il driver si chiama `FrogAC97`, alsa-lib non trova un `cards/*.conf` e
  `default` diventa `plug:hw` (plug converte il resto): niente `/etc/asound.conf` da scrivere. Mixer:
  Master e PCM (volume 0-31 e interruttore, `amixer`), anche come OSS su `/dev/mixer`
  (SOUND_MIXER_READ/WRITE_VOLUME e PCM). QEMU accetta i registri del volume ma non li applica al suono.
  Un PCM alla volta; mentre ALSA suona `/dev/dsp` risponde EBUSY. Prove: `sndtest` (gli ioctl senza
  alsa-lib), `python3 tools/test.py audio`; con Alpine e alsa-utils (`sh tools/alsa/mkalsatest.sh
  build/alsatest.img`, poi `root=/dev/vda`): `aplay -l`, `aplay`, `aplay -M`, `speaker-test`, `amixer`.
  `tools/alsa/alsagen.c` genera `src/alsa.inc` (numeri degli ioctl e campi delle strutture) da
  `<sound/asound.h>`.
- **socket Unix tra processi** (`src/unix.asm`): `SOCK_STREAM` e
  `SOCK_DGRAM`, `socketpair`, nomi sul filesystem e astratti, file che
  viaggiano con `SCM_RIGHTS`, `SO_PEERCRED`.
- **tastiera italiana**: `kbd it` (o `kbd=it` sulla riga di comando del
  kernel; `make run-desktop` la usa gia', `KBD=us` per l'americana). Vale
  per la console, che ora parla UTF-8, e per i programmi grafici (mappa
  xkb con AltGr). Le due cose nascono da una sola descrizione in
  `tools/mkkeymap.py`.
- chiamate di sistema aggiunte: `epoll`, `eventfd`, `mremap`, `fallocate`,
  `mincore`, `prctl`, `mknod`, `socketpair`, `clock_getres`, `sendmmsg` e
  `recvmmsg` (il resolver di glibc manda cosi' le domande A e AAAA).

Quanto pesa: GTK 3 apre la finestra in 5-14 secondi sotto emulazione; SDL 2
ne chiede circa 20 e 400 MiB di RAM, quasi tutti di Mesa/LLVM. La causa e'
nota: Frog copia in memoria per intero ogni libreria che un programma
mappa. Caricarle a richiesta, pagina per pagina, e' il prossimo lavoro
sulla leggerezza.

## Stagno: il file manager
`stagno [cartella]` (`user/stagno.asm`): file manager tutto in assembly, senza librerie, come girino
(solo chiamate di sistema e protocollo Wayland parlato a mano). ~19 KiB di codice.
Disposizione alla Nautilus, coi colori di Frog: in alto indietro/avanti, il percorso a pezzi
cliccabili e il bottone griglia/elenco; a sinistra i luoghi (Home = `$HOME`, Radice, Programmi,
Temporanei, Disco, Condivisi); al centro una griglia di icone o un elenco con le dimensioni;
in basso il numero di voci e la voce selezionata.

- font e tastiera del kernel (`/proc/font`, `/proc/keymap`, anche AltGr e lettere accentate);
  il font 8x16 diventa proporzionale come in girino (margine e avanzamento ricavati da ogni
  glifo); fuori da Frog il font si indica con `STAGNO_FONT=file`;
- le icone sono solo rettangoli pieni (nessuna immagine, nessuna trasparenza): cartella,
  foglio con un'etichetta colorata per l'estensione (pagine, immagini, eseguibili), link;
- un solo pool di memoria condivisa grande quanto lo schermo, creato all'avvio: ridimensionare
  la finestra crea solo un `wl_buffer` nuovo; si ridisegnano solo le righe cambiate, al ritmo
  dei frame callback;
- una cartella costa un `getdents64` ogni 32 KiB e un `fstatat` per voce (due per i link);
  cartelle prima, poi nomi senza badare alle maiuscole (ordinamento Shell); fino a 16384 voci;
- cronologia di 16 cartelle; la cartella del processo e' quella mostrata (`chdir`): un
  terminale aperto da li' parte li'; i programmi si staccano con un doppio `fork`.

Tasti: frecce, PagSu/PagGiu, Inizio/Fine; Invio o doppio clic aprono; Backspace o Alt-Su salgono
(selezionando la cartella da cui si viene); Alt-Sinistra/Destra indietro e avanti; una lettera
salta al nome seguente che comincia cosi'; Ctrl-1/Ctrl-2 elenco/griglia; F2 rinomina, F7 o
Ctrl-N nuova cartella, Canc elimina (chiede conferma), F4 apre `vi`, F5 o Ctrl-R ricarica,
Ctrl-H file nascosti, Ctrl-T `frogterm` nella cartella, Ctrl-Q esce, F1 aiuto; la rotella scorre.
Aprire: le cartelle si visitano, le pagine (`.html`) vanno a girino, le immagini (`.png`, `.jpg`,
`.gif`, `.webp`, `.svg`...) a Loto, audio e video (`.mp3`, `.flac`, `.opus`, `.ogg`, `.wav`, `.webm`, `.m4a`, `.mp4`, `.aac`...) a Raganella,
gli eseguibili a `frogterm -e`, il resto a `frogterm -e less`.
`stagno FILE` apre la sua cartella con il file selezionato.

**Applicazioni e ricerca** (il tasto **Super** da qualunque finestra, Ctrl-F in Stagno, o
`stagno --cerca`): come il menu di GNOME, si apre con la griglia delle applicazioni installate.
Le native di Frog (File, Girino, Terminale, Processi, Editor vi: solo se il programma c'e') e le
applicazioni Linux con un file `.desktop` in `/usr/share/applications` o
`/usr/local/share/applications` (`Name[it]`, `Exec` senza i codici `%u %f...`, `Terminal`,
`NoDisplay`/`Hidden`, `Type=Application`); in ordine di nome, con un clic si avviano. Le icone
sono disegnate (una tessera colorata con l'iniziale, o un disegno per le native): leggere i PNG
delle applicazioni chiederebbe inflate e PNG, decine di KiB. Il disco `run-desktop` ha i
`.desktop` dei suoi programmi di prova (`desktop/usr/share/applications`). Scrivendo nel campo
la griglia diventa un elenco: prima le applicazioni che corrispondono, poi si filtrano programmi,
cartelle e file di tutto il sistema (prima i programmi, poi le cartelle,
poi i file; in ognuno prima i nomi che cominciano con cio' che si e' scritto). Invio apre
(i programmi con una finestra loro da soli, gli altri in `frogterm`; cartelle e file come in
Stagno), Alt-Invio mostra la voce in Stagno, Esc chiude. L'indice si costruisce all'apertura,
a pezzi tra un evento e l'altro (la finestra risponde subito): `getdents64` col tipo dato dal
kernel, nessuno `stat` per file; salta `/proc`, `/sys`, `/dev` e i nomi nascosti. Programmi =
voci in `/bin`, `/sbin`, `/usr/bin`, `/usr/sbin`, `/usr/local/bin`. Fino a 131072 voci: indice e
nomi stanno in una `mmap` anonima, le cui pagine arrivano solo quando servono (la bss di un
programma, su Frog, si alloca tutta subito).

Il tasto Super e' globale: quando lo si preme e lascia **da solo** (Super con altri tasti resta
ai programmi, come prima) il compositore aggiunge 1 al contatore di `/dev/frogkey`, un
dispositivo che si legge come un `eventfd` (read bloccante di 8 byte, poll). Lo legge
`stagno --super`, avviato da `/etc/inittab`: dorme in `read` senza consumare nulla e a ogni
tocco apre la finestra di ricerca, o la chiude se e' gia' aperta. Il kernel non avvia
processi dall'interrupt: riconosce il tasto e basta, il resto lo fa il programma.
Vale anche con Alpine come radice (`run-alpine`, `run-desktop`, il disco di Firefox): gli script
dei dischi copiano `stagno`, `frogterm` e `girino` in `/usr/local/bin` e l'`inittab` di Alpine
avvia `/usr/local/bin/stagno --super`. Stagno cerca i suoi programmi in `/usr/local/bin`, `/bin`,
`/usr/bin`, `/sbin`, `/usr/sbin`; il servizio da' ai figli PATH, `XDG_RUNTIME_DIR` e
`WAYLAND_DISPLAY` anche se init non li ha. Firefox (anche come `/usr/lib/firefox/firefox` nel suo `.desktop`) parte da `/root/firefox.sh` o `/root/ff-avvio.sh`, se c'e'.
I programmi da terminale aperti da Stagno o dalla ricerca girano in `frogterm` e alla fine
aspettano Invio, cosi' si vede cosa hanno scritto.

## Ninfea: l'editor di testo
`ninfea [file]` e' `stagno` lanciato con un altro nome (un link): stesso programma, stesso
codice per Wayland, font, tastiera e disegno; l'editor aggiunge ~13 KiB.

- il testo sta in un **gap buffer** (il buco e' dove si scrive: inserire e cancellare spostano
  solo il buco) in una `mmap` anonima di 64 MiB, le cui pagine arrivano solo quando servono;
  il file si legge in fondo al buffer in una volta, si salva con due `write`;
- righe del cursore, della cima e totali contate a ogni passo, mai ricontando il file;
- font a passo fisso, numeri di riga, la riga del cursore piu' scura; scrivendo si ridisegna
  solo la riga che cambia, tutto il resto solo se la vista scorre;
- UTF-8 (lettere accentate), tab ogni 8 colonne, rientro automatico andando a capo;
- **a capo automatico** (Alt-Z lo toglie e lo rimette): le righe lunghe vanno a capo tra le
  parole; frecce, clic e rotella seguono le righe dello schermo; il numero solo sulla prima.
  Senza, si scorre in orizzontale;
- **colori della sintassi**, dal nome del file (o da `#!` in cima): C/C++/JS/TS/Java/Go/Rust/CSS
  (`//`, `/* */` dentro la riga, `#include`), shell/Python/configurazioni/Makefile (`#`),
  NASM (`;`, direttive e istruzioni), Markdown (titoli), HTML/XML (tag, attributi, commenti);
  commenti, stringhe, numeri e parole chiave. Si analizza solo la riga che si disegna (fino a
  2 KiB), dal suo inizio: un `/* */` su piu' righe colora solo la prima;
- un file con un byte zero nei primi 4 KiB e' binario: si apre in sola lettura.

Tasti: frecce, Inizio/Fine, PagSu/PagGiu, Ctrl-Inizio/Fine; con Shift selezionano (anche
trascinando col mouse o con Shift-clic); Ctrl-A tutto; Ctrl-C/X/V copia, taglia, incolla
(appunti interni al programma); Ctrl-Z annulla (le battute consecutive insieme), Ctrl-Y o Ctrl-Shift-Z ripete (scrivendo
qualcosa di nuovo, cio' che si poteva ripetere si perde); Ctrl-F cerca
(Invio o F3 il prossimo, senza badare alle maiuscole); Ctrl-L vai alla riga; Ctrl-O apri (in
un'altra finestra se questa ha un file); Ctrl-S salva (chiede il nome se non c'e'); Ctrl-Q
esce (chiede se ci sono modifiche, anche chiudendo la finestra). Stagno apre con Ninfea i file
che non sono pagine, immagini o programmi (e con F4); nella griglia di Super e' "Editor di testo".

## Tiling (Super+Alt) e dock
Super+Alt (in un ordine o nell'altro) dispone le finestre dei programmi come il layout "dwindle"
di Hyprland; di nuovo Super+Alt e ognuna torna esattamente dov'era, con la sua misura e il suo
stato (anche massimizzata). Nessuna animazione: le finestre ricevono la misura nuova e si
ridisegnano.

- la finestra attiva (quella con la tastiera) diventa la **master**: prende la prima area, la
  meta' sinistra dello schermo; le altre seguono nell'ordine della pila (dal basso). Ognuna
  divide a meta' lo spazio che resta, lungo il lato piu' lungo; 4 punti di spazio fra le
  finestre e attorno;
- **Super+Invio** (anche quello del tastierino) promuove la finestra attiva a master; cambiare
  finestra col clic non sposta niente (come Hyprland). Col tiling spento non fa nulla;
- si dispongono le finestre dei programmi (xdg_toplevel); restano **flottanti** (al loro posto,
  sopra le altre quando nascono) i popup, la console del kernel, i dialoghi (una madre con
  `xdg_toplevel.set_parent`) e le finestre a misura fissa (`set_min_size` = `set_max_size`). Se
  una finestra disposta diventa un dialogo o prende una misura fissa, esce dal tiling e torna
  com'era;
- i programmi ricevono la misura e lo stato "massimizzata" (GTK e Firefox tolgono ombre e
  angoli tondi); un programma con una misura minima piu' grande del suo posto resta piu'
  grande (come in Hyprland), uno che non cambia misura (wlraw) resta della sua;
- ridisposizione automatica, senza buchi: quando una finestra nasce (va in fondo), si chiude,
  viene ridotta a icona o torna dal dock (in fondo) le altre si ridispongono. Una finestra
  disposta non si trascina, non si ridimensiona e non si massimizza (doppio clic, o la
  richiesta del programma): il posto lo decide il tiling. Lo schermo e' fisso a 1024x768 (la
  risoluzione non cambia mai): se un giorno cambiera', basta chiamare `wl_retile`;
- Super+Alt non apre il menu delle applicazioni (Super da solo si'); la ripetizione automatica
  dei tasti non lo riattiva;
- codice: `wl_tile_toggle`, `wl_retile`, `wl_untile`, `wl_tile_new`, `wl_tile_check`,
  `wl_tile_promote` in `wl.asm` (W_TX/W_TY/W_TW/W_TH/W_TMAX salvano com'era la finestra,
  W_TSEQ e' il suo posto nell'ordine); `/proc/gui` ha una riga "tiling N" per ogni finestra
  disposta.

**Ridurre a icona**: il bottone grigio `_` accanto alla chiusura, **Super+H**, o il programma
stesso (`xdg_toplevel.set_minimized`, per chi si disegna la cornice). La finestra sparisce con
i suoi popup e le sue sottosuperfici (i menu aperti si chiudono), perde la tastiera (passa alla
finestra in cima) ed esce dal tiling. **Il dock**: quando c'e' almeno una finestra ridotta e il
puntatore tocca il bordo basso dello schermo, compare in basso al centro, sopra le finestre;
una voce per finestra ridotta, con una tessera colorata con l'iniziale e il titolo (le icone
PNG della griglia di Super e di Bottega le decodificano i programmi, non il kernel). La voce
sotto il puntatore si illumina; un clic rimette la finestra com'era, in cima e con la
tastiera (col tiling acceso rientra nella disposizione, in fondo). Il dock si nasconde quando
il puntatore sale oltre 40 punti sopra di lui, o quando non resta nessuna finestra ridotta.
Se sono tante le voci si stringono. `/proc/gui`: "ridotta N" per ogni finestra nel dock,
"dock N" quando si vede (N voci). Codice: `win_minimize`, `win_unminimize`, `dock_*` in
`gui.asm`.

Per provarli da fuori: `sendkey meta_l-alt`, `sendkey meta_l-h`, `sendkey meta_l-ret` del
monitor di QEMU (i tasti di una combinazione si premono insieme; due `sendkey` separati invece
arrivano uno dopo il rilascio dell'altro), oppure QMP `input-send-event`. `wlraw TITOLO L A
OPZIONI` apre finestre di prova: `a` animata, `f` misura fissa, `d` con un dialogo, `m` si
riduce da se'. `tools/test.py gui` prova tiling, dock e scorciatoie.

## Bottega: i programmi di Alpine
`bottega` e' ancora `stagno` con un altro nome: installa, toglie e aggiorna i pacchetti di
Alpine con la faccia di un negozio di applicazioni. La finestra arriva in ~0,2 s con i
26 000 pacchetti di main e community.

- niente database proprio: legge gli indici di apk (`/var/cache/apk/APKINDEX.*.tar.gz`,
  aperti con `tar -xzOf`) e `/lib/apk/db/installed`; di ogni pacchetto tiene una voce di
  64 byte e i soli testi che mostra (nome, versione, descrizione, licenza, indirizzo, dipendenze);
- le applicazioni vengono dal catalogo AppStream di Alpine
  (`appstream.alpinelinux.org/data/vX.Y/{main,community}`: `Components-x86_64.xml.gz` e
  `icons-64x64.tar.gz`). F5 scarica indici e catalogo, poi `bottega --catalogo` (senza
  finestra) li riduce a un solo file, `/var/cache/bottega/catalogo` (~6,5 MiB per ~700
  applicazioni): per ognuna pacchetto, nome e riassunto (in italiano se ci sono), primo
  paragrafo della descrizione, categorie, il file `.desktop` e un'icona 48x48 ARGB
  (decodificata da `girino --img`, ridotta con la media pesata dall'alfa). All'avvio il file
  si mappa e basta (si leggono solo le pagine delle icone mostrate); le icone si disegnano
  alla misura che serve (32 nelle righe, 64 nella pagina del pacchetto). Sul PC la
  costruzione richiede ~3 s;
- le stesse icone le usano la griglia di Super e la ricerca delle applicazioni (48 e 16
  punti): un'applicazione di un file `.desktop` prende l'icona dell'applicazione del
  catalogo con lo stesso `.desktop`, o del pacchetto che si chiama come il suo comando;
  le applicazioni di Frog restano disegnate;
- senza icona nel catalogo si usa quella dei temi installati: per un `.desktop` il PNG di
  `Icon=` (un percorso, o il nome cercato in `/usr/share/icons/hicolor/NxN/apps`, 48 per
  primo, e in `/usr/share/pixmaps`), per un pacchetto installato il PNG migliore tra i suoi
  file (righe `F:`/`R:` di `/lib/apk/db/installed`; meglio se si chiama come il pacchetto).
  Il PNG si decodifica una volta sola: ridotto a 48x48 resta in
  `/var/cache/bottega/locali/<nome>` (9 KiB, rifatto se il PNG e' piu' nuovo);
- installare, togliere, aggiornare e scaricare gli indici li fa `apk` (dipendenze, firme):
  bottega lo lancia, ne mostra le righe nella barra di stato mentre lavora (la finestra
  resta viva: il tubo di apk sta nel `poll` insieme a Wayland) e alla fine rilegge solo i
  pacchetti installati. Le richieste fatte mentre apk lavora vanno **in coda** (fino a 64:
  il pulsante dice "In coda", la barra di stato quante ne aspettano) e partono una dopo l'altra;
- schede: **Applicazioni** (quelle del catalogo, con la colonna delle categorie: Audio e video,
  Grafica, Internet, Giochi, Ufficio, Sviluppo, Istruzione, Scienza, Sistema, Accessori; senza
  catalogo i pacchetti che forniscono comandi), **Tutti**, **Installati**, **Aggiornamenti**
  (versione installata diversa da quella degli indici, col numero sulla scheda e il pulsante
  **Aggiorna tutto**, cioe' `apk upgrade` dopo una conferma);
- scrivere cerca a ogni tasto (pochi ms): prima il nome uguale alla ricerca, poi i nomi
  (del pacchetto o dell'applicazione) che cominciano cosi', poi quelli che la contengono,
  infine quelli che la hanno solo nella descrizione o nel riassunto;
- "Aggiorna" su un pacchetto e' `apk upgrade nome` (non lo aggiunge a `/etc/apk/world`);
  installando un pacchetto di LibreOffice si aggiunge `libreoffice-gtk` (senza, LibreOffice
  sa usare solo X11, che Frog non ha: tabella `k_extras`);
- ogni riga: icona (o tessera con l'iniziale), nome, pacchetto e versione, riassunto, pulsante
  Installa / Rimuovi / Aggiorna;
- la **pagina del pacchetto** (Invio, o un secondo clic sulla riga): icona grande, nome,
  riassunto, pacchetto e versione, versione installata, dimensioni, licenza, sito, descrizione
  e dipendenze (`so:libx.so.1` diventa `libx.so.1`, senza versioni).

Tasti: scrivere cerca, Esc toglie la ricerca (poi esce), Tab e Maiusc-Tab cambiano scheda,
Ctrl-Su/Giu cambiano categoria, frecce, PagSu/PagGiu, Inizio/Fine; Invio apre la pagina del
pacchetto (Esc o Backspace la chiudono, Su/Giu passano agli altri); nella pagina Invio (o il
pulsante) installa, toglie o aggiorna dopo una domanda di conferma; Canc toglie; Ctrl-U
aggiorna tutto; F5 scarica indici e catalogo; Ctrl-Q esce. Nella griglia di Super e' "Bottega".

## GTK e Qt su Frog
I programmi GTK3, GTK4 e Qt 6 di Alpine girano cosi' come sono; il menu delle applicazioni
(`stagno --super`) e la shell (`/etc/profile.d/frog-gui.sh`) danno loro un ambiente adatto a Frog,
se non e' gia' scelto altrimenti:

| Variabile | Perche' |
|---|---|
| `GDK_BACKEND=wayland`, `QT_QPA_PLATFORM=wayland` | Wayland diretto, senza provare X11 |
| `GDK_DISABLE=gl,vulkan`, `GSK_RENDERER=cairo` | GTK4 disegna con cairo: senza GPU OpenGL sarebbe Mesa con LLVM (~200 MiB), e senza `libGLESv2` GTK4 si fermava (abort) |
| `QT_QUICK_BACKEND=software` | Qt Quick senza OpenGL |
| `NO_AT_BRIDGE=1`, `GTK_A11Y=none`, `QT_ACCESSIBILITY=0` | niente bus dell'accessibilita' (Frog non ha D-Bus) |
| `SAL_USE_VCLPLUGIN=gtk3` | LibreOffice col backend GTK3 (serve `libreoffice-gtk`; bottega lo aggiunge) |

Le librerie arrivano in memoria una pagina alla volta, quando servono (vedi "Pagine dei file
a richiesta"). Misure (KVM, finestra visibile; a freddo dopo il riavvio / di nuovo; memoria
residente):

| Programma | finestra | memoria (prima: tutte le librerie intere) |
|---|---|---|
| mousepad (GTK3) | 0,4 / 0,8 s | 33 MB (40) |
| gnome-text-editor (GTK4) | 2,2 / 0,7 s | prima non partiva |
| qimgv (Qt 6) | 0,7 / 0,4 s | 74 MB (230) |
| LibreOffice Writer | 2,4 / 1,0 s | 230 MB (277) |
| Firefox (finestra / example.com, a freddo) | 6,7 / 12,2 s | 100-180 MB di RAM libera in piu' |

Strumenti: `run-ff/tempo-app.sh` e `run-ff/misura.sh` (dentro la VM), `run-ff/tempo2.sh` per
Firefox.

### inotify
`inotify_init`/`init1`, `inotify_add_watch`, `inotify_rm_watch` come Linux (`src/inotify.asm`):
read di struct inotify_event (nomi con zeri fino a un multiplo di 16, eventi uguali di seguito
fusi, `IN_Q_OVERFLOW` oltre 16 KiB), poll/epoll, `FIONREAD`, `IN_NONBLOCK`/`IN_CLOEXEC`,
`IN_ONLYDIR`, `IN_DONT_FOLLOW`, `IN_MASK_ADD`, `IN_MASK_CREATE`, `IN_ONESHOT`. Eventi:
`IN_CREATE`, `IN_DELETE`, `IN_MOVED_FROM`/`IN_MOVED_TO` (stesso cookie, in coda insieme: GLib li
accoppia in un "renamed"), `IN_MODIFY`, `IN_ATTRIB` (chmod, chown, utimensat, un link in meno),
`IN_CLOSE_WRITE`/`IN_CLOSE_NOWRITE`, `IN_OPEN`, `IN_ACCESS` (read che legge qualcosa, getdents),
`IN_DELETE_SELF`, `IN_MOVE_SELF`, `IN_UNMOUNT`, `IN_IGNORED`; quelli di
un file arrivano anche alle cartelle sorvegliate che lo contengono, col nome. Nascono negli
agganci del VFS (`dir_add`, `dir_remove`, write, l'ultima close, chmod/chown/utimensat,
rename, open, read, getdents, umount): senza sorveglianze costano un confronto. Una
sorveglianza tiene vivo l'inode ma non tiene occupato il disco: umount la ignora (`in_busy`) e,
se nient'altro lo usa, smonta mandando `IN_UNMOUNT` e `IN_IGNORED` a chi sorvegliava i suoi file;
con file aperti rifiuta come prima e le sorveglianze restano.
Prove: `tools/inotify-prova.c` e `tools/inotify-prova2.c` danno le stesse righe di Linux
(`tools/inotify-prova*.txt`) su ext2 e in RAM; GLib (`gio monitor`) e Qt (qimgv che vede
comparire e sparire le immagini) funzionano.

### Pagine dei file a richiesta
`mmap` privato di un file ext2 non legge niente: crea PTE assenti "di file" (`PTE_LAZY` piu'
il bit 52, con lo slot del file nei bit 12-27 e il numero della pagina nei bit 28-51). Al primo
accesso il page fault (`pc_fault` in `pcache.asm`) prende la pagina dalla cache dei file o la
legge (fino a 4 MiB di seguito, fermandosi alla prima gia' in cache), la mappa condivisa
(copy-on-write se scrivibile) e mappa anche le vicine gia' in cache (16 allineate). Ogni file
mappato ha uno slot (`fs_get`) che tiene vivo il suo inode finche' qualche PTE pigra lo nomina:
fork, munmap, mremap, l'uscita dei processi ne tengono il conto; gli slot a zero si rendono in
`fs_gc`, da mmap e munmap. Un fault del kernel su memoria utente (una syscall che legge una
stringa di una libreria) legge dal disco anch'esso, tranne se tiene gia' il disco: allora
`-EFAULT`. Prima: tutto il file al primo mmap, quindi la memoria di tutte le librerie collegate
e la lettura di tutte all'avvio.

## Firefox

Il Firefox ufficiale di Alpine (142, pacchetto `firefox`, glibc no: musl)
gira su Frog senza modifiche: finestra Wayland, schede, HTTPS, i processi
separati per i contenuti e i media. Il disco si prepara sul PC, Firefox si
installa da dentro Frog con `apk`:

    sh tools/mkfirefox.sh build/firefox.img      # Alpine + /root/firefox.sh, ext2 3 GiB
    qemu-system-x86_64 -accel kvm -cpu host -m 3G -kernel build/frog.bin \
        -initrd build/initramfs.cpio -append "root=/dev/vda" \
        -drive file=build/firefox.img,if=virtio,format=raw \
        -netdev user,id=n0 -device virtio-net-pci,netdev=n0
    apk update && apk add firefox font-dejavu alsa-plugins   # ~700 MiB, ~10 minuti con KVM
    sh /root/firefox.sh https://example.com      # finestra dopo ~1-2 minuti

`/root/firefox.sh` imposta `WAYLAND_DISPLAY`, un profilo leggero (un solo
processo dei contenuti, niente Fission, rendering software) e spegne la
sandbox: Frog non ha seccomp ne' namespace, e Firefox lo segnala con una barra
gialla. Spegne anche il proxy Wayland di Firefox, con cui la connessione al
compositore si chiude (da capire). Con 3 GiB di RAM e KVM la finestra arriva
in circa 4 secondi e example.com in circa 7, anche al primo avvio dopo il boot;
poi si naviga con mouse, rotella e tastiera (provati example.com,
info.cern.ch, home.cern, gnu.org, Google, YouTube con l'audio).

Audio: Firefox suona con ALSA (non c'e' PulseAudio). Quando e' stato provato il
kernel aveva solo `/dev/dsp` (OSS): il plugin `oss` di `alsa-plugins`, con `plug`
davanti per convertire il float di Firefox, fa da ponte (`/etc/asound.conf`, che
`tools/mkfirefox.sh` copia da `alpine-firefox/`). Ora c'e' anche ALSA nativo
(`/dev/snd`, vedi sopra): senza quell'`/etc/asound.conf` alsa-lib usa da solo
`plug:hw` (provato con aplay e speaker-test, non ancora con Firefox). Per ALSA `/dev/dsp` ha
`SNDCTL_DSP_GETOPTR` (posizione che non torna mai indietro: ALSA prenderebbe
un passo indietro per un giro intero del suo buffer), `SETTRIGGER`,
`SETFRAGMENT` (i buffer della scheda seguono quello di ALSA), `write` non
bloccante e `poll` con `POLLOUT` solo quando c'e' posto per un frammento.
Lo stato si legge in `/proc/dsp`. Con QEMU bisogna anche far uscire il suono:
`-audiodev pipewire` (o `pa`, `alsa`).

Servivano anche, nel kernel: timer a 1 ms (prima 10: un `nanosleep` di 1 ms ne
durava 10, e Firefox, che fa avanzare la riproduzione a passi di pochi ms,
produceva meno della meta' dell'audio necessario); `poll` che non risponde
`POLLNVAL` a un file valido ma non pronto (ALSA chiede sempre `POLLNVAL` e lo
prende per un errore); `sendmsg` su un socket Unix pieno che fallisce prima di
agganciare i file (`SCM_RIGHTS`: se no arrivavano doppi e l'IPC di Firefox si
chiudeva); `waitid`; il padre di un processo e' il processo che l'ha creato e
non il thread (Firefox crea i figli da thread che poi finiscono).

Dove andavano i 100 secondi di una volta: l'heap del kernel cercava sempre dal
primo blocco (con la cache dei blocchi piena, decine di migliaia: ora next-fit);
il disco riceveva richieste da 16 KiB (ora 256 KiB); Firefox risolveva il nome
della macchina, `frog`, che non era in `/etc/hosts` (5 secondi di timeout del
resolver di musl: ora c'e'); l'allocatore scudo fa ~13000 mmap e munmap al
secondo, e ognuna percorreva le tabelle delle pagine da capo per ogni pagina
con un `invlpg` anche dove non serviva (ora una tabella alla volta, e le PTE
pigre nascono gia' con i permessi giusti).

Per Firefox il kernel ha guadagnato `/proc/<pid>/exe` (il lanciatore ci
ricava la sua cartella; per un link simbolico finale da' il nome del link, non
la destinazione) e 1024 file descriptor per processo invece di 64, anche in
`select`; una page cache condivisa per le mmap private dei file ext2
(`libxul.so` non si copia in ogni processo); riserve PROT_NONE senza PTE e
riuso degli indirizzi di mmap; futex tra processi; GS_BASE per ogni thread
(le librerie di Firefox compilate in WebAssembly con wasm2c usano `%gs`).
Il compositore manda gli eventi a tutti i `wl_pointer` e le `wl_keyboard` di
un programma (GTK e Firefox ne chiedono uno ciascuno), rispetta
`set_input_region` (la sottosuperficie dei contenuti di Firefox ha una regione
vuota: i clic vanno alla finestra sotto) e ha la rotella (mouse PS/2
IntelliMouse, `wl_pointer.axis`). Per indagare: `/proc/tasks` (per ogni
thread: stato, attesa, syscall in corso con i primi argomenti e `@` il RIP
utente da cui e' partita), `/proc/ustack` (gli indirizzi di ritorno sullo
stack utente: "tid inode offset" per i file mappati, "tid 0 indirizzo" per il
resto), `/proc/syscalls`, `/proc/syserr`, `/proc/meminfo` (anche
`KernelHeap`: heap del kernel mappato, in uso e nelle liste per misura; e
`BlockCache`: la cache dei blocchi ext2), `/proc/gui` (anche
`puntatore sulla finestra N` e `input N x0 y0 x1 y1`, la regione di input) e
la riga `frog: segfault ...` sulla console, con file e offset dell'istruzione.

## Girino: il browser (0.16)

`girino` e' un browser web scritto interamente in assembly (NASM, nessuna libreria C,
solo syscall e protocollo Wayland grezzo): ~128 KiB strippato.

    girino [URL|file]          apre la finestra (about:home, file, http://)
    girino --js FILE           esegue uno script con il solo motore JavaScript
    girino --run PAGINA [L]    esegue la pagina (file o URL) senza finestra e stampa l'impaginazione
    girino --img FILE          decodifica un'immagine e scrive larghezza, altezza e pixel ARGB (prove)
    girino --tab URL L A MODO  una scheda (processo figlio della finestra; vedi sotto)

- **HTML**: parser tollerante, ~90 tag, attributi, entita'.
- **CSS**: selettori (tag, id, classe, discendente, figlio...), colori, margini, bordi, display, larghezze.
  Media query (`@media`, `<link media>`, `<style media>`, `matchMedia`) valutate sull'area della pagina, tema chiaro,
  puntatore fine, 1 dppx; `display:table` con celle senza riga. `position` absolute/fixed (fuori dal flusso,
  disposti alla fine sopra il resto, rispetto all'antenato posizionato o alla finestra), relative e sticky
  (spostati, nel flusso), top/right/bottom/left/inset; testo nascosto ai soli occhi (1px, clip, clip-path,
  absolute con opacity: 0) non disegnato. Pseudo-classi: :not(a, b), :first/last/only-child, :empty,
  :checked, :disabled, :enabled; :hover/:focus/:active... non valgono mai (nessuna interazione al caricamento).
  Selettori moderni: attributi (`[a]`, `=`, `~=`, `|=`, `^=`, `$=`, `*=`; il flag `i` si ignora), fratelli `+` e `~`,
  `:is/:where/:matches/:-webkit-any`, `:has()`, `:nth-child/-last-child/-of-type/-last-of-type(an+b)`,
  `:first/last/only-of-type`; pseudo-classi sconosciute non valgono (la regola si tiene, conta la
  specificita'); `\` nei nomi (classi Tailwind come `.md\:flex`, `.w-\[140px\]`). `@layer` vale (ordine
  dei livelli ignorato), `@supports` vale salvo negazioni e funzioni che Girino non ha (color-mix, oklch...),
  l'attributo `hidden` nasconde. box-sizing, min/max-width, min/max-height, line-height, font, font-size
  (px, em, %, rem, parole chiave), vertical-align degli inline-block (top/middle/bottom).
  `inline-block` e' un riquadro vero nella riga (impaginato a parte, largo quanto il contenuto).
  Campi e pulsanti prendono width/height/imbottitura/sfondo/cornice dal CSS; un `<button>` con stile o con
  elementi dentro e' un inline-block.
  Ordine di pittura come in CSS (`paint_order` in `layout.asm`): contesti di impilamento (posizionati con
  z-index, fixed/sticky, opacity < 1, transform), z-index anche negativo, i discendenti di un elemento fixed o
  absolute si disegnano con lui. Gli elementi fixed restano fermi scorrendo (`fix_items`). overflow diverso da
  visible ritaglia in verticale i figli (`clip_items`, campi `I_CY0/I_CY1`); un fixed piu' alto della finestra
  scorre con la pagina (non si sa scorrere al suo interno). `opacity` tra 0 e 1 rende traslucido lo sfondo
  dell'elemento (`S_OTRANS`, composto con l'alfa del colore: il velo nero .6 dei dialoghi si vede come grigio).
  Cascata: ogni regola ha la chiave dell'ultimo pezzo del selettore (id, classe o tag, hash FNV in
  `R_KTYPE/R_KHASH`) e si scarta senza confronto se l'elemento non ce l'ha (prima `match_sel` era meta' del tempo
  su YouTube).
  `calc()`, `min()`, `max()`, `clamp()` (`calc.inc`; `calc(100% - 20px)` si risolve impaginando, nelle imbottiture
  conta solo la percentuale), `transform` e `translate` solo per gli spostamenti, `white-space` nowrap/pre-wrap/pre-line,
  `overflow: hidden` ritaglia nei due sensi (auto e scroll non si scorrono: il riquadro cresce col contenuto).
  Velocita': le regole che valgono per un elemento si ricordano e gli avi si scartano con un filtro di Bloom
  (`selfast.inc`), `querySelector`, `matches`, `closest` sono nativi (`domfast.inc`), come i metodi piu' usati delle
  stringhe (`jsfast.inc`).
  Non gestiti: float, grid (si impagina a blocco), border-radius e ombre, @import, la trasparenza
  degli sfondi (`#fffc` si disegna pieno).
- **JavaScript**: interprete ad albero con valori NaN-boxed, stringhe internalizzate, chiusure,
  let/const, destrutturazione, arrow, spread/rest, template, try/catch, for-of/in, eccezioni.
  Solo poche primitive sono native; il resto della libreria standard (`girino/prelude.js`)
  e' JavaScript interpretato da Girino stesso. Codice strict e non strict (this globale nelle
  chiamate semplici), moduli ES con import map, Date completo (ora locale = UTC), Intl e toLocale*
  (en, it, de, fr, es), URL/URLSearchParams, btoa/atob, crypto.getRandomValues/randomUUID,
  structuredClone, Object.getOwnPropertyDescriptor(s), ArrayBuffer, Int8...Float64Array (elementi nativi, con
  le conversioni di JS), DataView, TextEncoder/TextDecoder. **Proxy** con tutte le trappole (get, set, has,
  deleteProperty, ownKeys, getOwnPropertyDescriptor, defineProperty, apply, construct, getPrototypeOf...;
  `Proxy.revocable`): l'oggetto C_PROXY e' riconosciuto da get_member/set_member/in/delete/chiavi/chiamata/new,
  che chiamano `__pxGet`, `__pxSet`... del prelude; Reflect completo (get/set col ricevente). `with` (anche su un
  Proxy con la trappola has: lo usa il compilatore dei modelli di Vue). `Object.prototype.toString` da' `[object Tipo]`
  (con Symbol.toStringTag).
  Uno script (o timer, o evento) che gira oltre 20 s viene interrotto. L'albero HTML ha al massimo
  512 livelli e sempre html/head/body, come nei browser.
- **DOM**: getElementById, querySelector(All) con selettori completi, createElement, appendChild,
  innerHTML, textContent, attributi, classList (DOMTokenList), dataset, style, eventi (bubbling,
  preventDefault, createEvent; addEventListener con once, signal, oggetti handleEvent, senza doppioni;
  stopImmediatePropagation; proprieta' `onclick`... presenti e null sugli elementi), setTimeout/setInterval, location, history, document.currentScript,
  window.x per le variabili globali, matchMedia, performance.mark/measure/timing,
  Intersection/ResizeObserver (il primo dice sempre "visibile"), MutationObserver vero, custom element e shadow DOM
  (vedi sotto). Ogni modifica reimpagina la pagina.
- **Audio**: `<audio>`/`<video>` con l'API HTMLMediaElement (play/pause con Promise, currentTime anche in
  scrittura, duration, loop, muted, autoplay, `<source>`, `new Audio()`, eventi). File WAV (PCM 8/16 bit),
  **MP3** (`mp3.asm`: minimp3, CC0, tradotto in assembly funzione per funzione e identico bit per bit al C;
  MPEG-1/2/2.5 layer III, tag ID3 saltati, ritardo e riempimento del tag LAME tolti come ffmpeg) e **Ogg**
  (`ogg.asm`: pagine, pacchetti a cavallo di pagine, granule per la durata e i salti) con **Opus** (pre-skip
  tolto) o **Vorbis** (`vorbis.asm`, vedi sotto). `media.asm` scarica il file e fa la tabella dei fotogrammi/pacchetti, un processo figlio decodifica
  da dove serve (anche dopo `currentTime = x`) e suona su `/dev/dsp` con la frequenza e i canali del file
  (la finestra resta viva). `canPlayType` dice il vero (`audio/mpeg` "maybe", con `codecs=mp3` "probably";
  `audio/ogg; codecs=opus` o `codecs=vorbis` "probably"; `audio/aac` e `audio/mp4; codecs="mp4a.40.2"` (anche .5, .29)
  "probably", `audio/mp4` senza codec "maybe", `video/mp4` con video ""; FLAC ""), e `load()` prova i `<source>` in ordine
  passando al seguente se uno non si apre. Prove: `girino --pcm FILE [ms] > pcm` (s16le, quello che
  suonerebbe `<audio>`, anche da un punto), `python3 tools/mp3test.py` (21 file generati con ffmpeg: identici
  a minimp3, stessa lunghezza di ffmpeg e differenza massima 1), `python3 tools/vorbistest.py`. Manca FLAC; il volume (`volume`) non si applica.
- **AAC e MP4**: `aac.asm` (AAC-LC), `aacsbr.asm` (SBR, HE-AAC) e `aacps.asm` (stereo parametrico,
  HE-AACv2) decodificano fino a 8 canali da 8 a 96 kHz, con PCE, ADTS o pacchetti grezzi. Sono tradotti
  funzione per funzione da un modello in C (`tools/aac/`, scritto seguendo la norma e FFmpeg, in double)
  e danno gli stessi campioni del modello bit per bit; contro FFmpeg la differenza e' al piu' 1 (SNR
  97-112 dB). `mp4.asm` legge MP4/M4A/MOV/3GP in memoria o dal descrittore (pread: vanno bene anche file di
  qualche GB): tracce (avc1/avc3/hev1/hvc1/mp4a con avcC/hvcC/ASC), tabelle dei campioni, frammenti
  (moof/trun), lista di edit (il "priming" dell'AAC), metadati iTunes (titolo, artista, album, copertina);
  l'interfaccia e' descritta in testa al file (la usa anche Raganella). `<audio>` suona .aac e .m4a/.mp4
  con audio AAC (5.1 e 7.1 ridotti a stereo, 88,2/96 kHz dimezzati per `/dev/dsp`); `<video>` con un MP4
  H.264 mostra anche il video (vedi H.264 piu' sotto). Prove: `girino --aac FILE > pcm` (s16le, tutti i canali), `girino --mp4
  FILE` (tracce, metadati, una riga per campione), `python3 tools/aactest.py [--fate CARTELLA]`
  (modello C, ffmpeg, ffprobe). Mancano: AAC Main/LTP/SSR, CCE, fotogrammi di 960 campioni, SBR
  "sottocampionato" (esce al doppio della frequenza), ER/LD/ELD/USAC; MediaSource con MP4 frammentato.
  `<audio controls>` e' un pulsante (clic: suona/ferma); senza controls non si vede.
- **Video**: `<video>` con file WebM e codec VP8 (senza audio, per ora). `webm.asm` legge il contenitore
  (EBML, anche con dimensioni sconosciute) e fa la tabella dei fotogrammi; `vp8.asm` e' un decodificatore
  VP8 completo (RFC 6386), tradotto dal decodificatore di riferimento dell'RFC e identico a esso e a
  ffmpeg bit per bit; `__videoFrame(id, ms)` decodifica fino al tempo chiesto (dall'ultimo fotogramma
  chiave se si salta) e converte in RGB. Il riquadro si disegna come un'immagine che cambia: un fotogramma
  nuovo fa solo ridisegnare la finestra. Primo fotogramma al caricamento, play/pause/currentTime/loop,
  videoWidth/videoHeight, `canPlayType('video/webm; codecs="vp8"')`. Un 480x270 a 25 fotogrammi al secondo
  usa il 10% della CPU con KVM. Prova senza finestra: `girino --vp8 FILE.webm` (o `.ivf`) scrive i
  fotogrammi in I420. I file oltre gli 8 MB della risposta HTTP si fermano li'.
- **Video VP9** (`vp9.asm`, profilo 0: 8 bit, 4:2:0): decodificatore completo (intra e inter, compound,
  fotogrammi nascosti e superframe, tile, segmentazione, lossless, filtro di blocco, adattamento delle
  probabilita', riferimenti di dimensioni diverse), identico a ffmpeg bit per bit. Fatto in tre passi
  (`tools/vp9/`): `vp9ref.c` trascrive alla lettera la specifica "VP9 Bitstream & Decoding Process
  Specification v0.6"; `vp9c.c` e' il modello dell'assembly (stato in una struttura sola, decodificatore
  booleano a finestra di 64 bit, scorciatoie esatte); `vp9.asm` lo traduce funzione per funzione,
  verificata dentro il modello (`ibrido.sh`: l'assembly si collega prima del C e sostituisce le funzioni
  gia' tradotte). Scostamenti e tabelle sono generati dal modello (`vp9inc.py`), le trasformate inverse
  da `vp9gen.py` (esegue simbolicamente i passi della specifica: codice senza cicli), il filtro a 8 tap
  della predizione usa SSE2. Sul PC: 133 fotogrammi al secondo a 640x360, 90 a 854x480; nella VM un
  480x270 a 30 fotogrammi al secondo con audio Opus usa il 10% della CPU. Funziona da file (`<video>`,
  traccia `V_VP9` del WebM) e con MSE (`isTypeSupported` accetta `vp9` e `vp09.00.LL.08`, con
  width/height fino a 1920x1080). Prove: `girino --vp8 FILE` riconosce un IVF `VP90` o un WebM VP9;
  `tests/vp9*.ivf` contro l'impronta dell'uscita di ffmpeg. Mancano i profili 1-3 (4:4:4, 10/12 bit).
- **Video H.264/AVC** (`h264.asm` con `h264dsp.asm`): decodificatore dei profili Constrained Baseline,
  Main e High, 8 bit, 4:2:0, immagini progressive: CAVLC e CABAC, tutti i macroblocchi I/P/B, trasformata
  8x8 e matrici di quantizzazione, predizione intra 4x4/8x8/16x16/croma, inter con piu' riferimenti,
  predizione pesata esplicita e implicita, B diretto spaziale e temporale, filtro di blocco, gestione dei
  riferimenti (finestra scorrevole, MMCO, liste e loro modifica, frame_num mancanti), POC 0/1/2, ordine di
  uscita del DPB (C.4.5.3), ritaglio. Fatto come il VP9 (`tools/h264/`): `estrai.py` prende le tabelle dal
  testo della specifica ITU-T H.264 (codici CAVLC, m/n del CABAC...), `h264c.c` e' il modello C (stato in
  una struttura `H`, una per decodificatore), `h264.asm` lo traduce funzione per funzione verificata dentro
  il modello (`ibrido.sh`; `NOASM="f g"` rimette il C per le funzioni indicate), con scostamenti e tabelle
  generati da `h264inc.py`. Interpolazione e combinazione delle predizioni con SSE2. Prove: `girino --h264
  FILE.h264` scrive l'MD5 di ogni fotogramma come `ffmpeg -f framemd5` (`yuv`: i fotogrammi I420, `tempo`:
  solo la velocita'); `tools/h264test.py GIRINO --gen` genera 30 flussi con ffmpeg/openh264 (tre profili,
  CAVLC/CABAC, dimensioni non multiple di 16) e li confronta col decodificatore di ffmpeg, `--conf DIR` con
  i flussi di conformita' JVT (ITU-T H.264.1, presi dal sito dell'ITU) e i loro YUV di riferimento:
  identici 30 su 30 e 100 su 100 progressivi. In FrogOS con KVM, un core: 854x480 a 3 Mbit/s 193
  fotogrammi al secondo, 1280x720 a 5 Mbit/s 99. API per i lettori (Raganella): `h264_new`, `h264_avcc`
  (avcC dell'MP4), `h264_decode` (Annex B o NAL con prefisso di lunghezza, con pts), `h264_frame` (figure
  in ordine di uscita), `h264_flush`, `h264_free`, descritta in testa a `h264.asm`. Mancano: campi e
  MBAFF (interlacciato), FMO/ASO e fette SP/SI (profilo Extended), 4:0:0, 4:2:2 e piu' di 8 bit.
  In `<video>` da file MP4/MOV (traccia avc1/avc3 letta con `mp4.asm`, insieme all'audio AAC): un
  decodificatore solo, condiviso con Raganella (`hv_*` in `player.asm`), riaperto con l'avcC
  dell'elemento che lo usa; la ricerca riparte dall'IDR precedente (`h264_flush` prima); il primo
  campione si decodifica gia' all'apertura, e un flusso che non si sa decodificare lascia solo
  l'audio. `canPlayType('video/mp4; codecs="avc1.42E01E, mp4a.40.2"')` dice "probably" per
  avc1/avc3 con profilo 42 (Baseline), 4D (Main) o 64 (High), "" per gli altri (High 10, 4:2:2...),
  "maybe" senza codecs. MediaSource con MP4 frammentato non c'e' (`isTypeSupported` resta falso).
  Con i fotogrammi B l'immagine mostrata puo' restare indietro di uno o due fotogrammi (si mostra
  l'ultima figura uscita dal DPB dopo il campione col dts giusto).
- **Media Source Extensions**: `MediaSource`, `SourceBuffer` (`appendBuffer`, `buffered`, `remove`, eventi
  `updatestart`/`update`/`updateend`), `MediaSource.isTypeSupported`, `URL.createObjectURL` per i
  MediaSource, collegati a `<video>`/`<audio>`. Ogni SourceBuffer e' un flusso WebM: i byte vanno in una
  zona di memoria riservata (pagine pigre) e `webm_stream_feed` li analizza a pezzi, fermandosi davanti a
  un elemento non ancora arrivato per intero. Il video si decodifica come per i file; l'audio Opus lo
  decodifica e lo scrive il processo stesso (`__mediaPump`, a ogni giro del timer, solo quanto spazio c'e'
  nella scheda secondo SNDCTL_DSP_GETOSPACE). Se mancano i dati il tempo si ferma ('waiting'). Anche
  `fetch().arrayBuffer()` (le risposte di fetch si scaricano quando si chiede il corpo) e XHR con
  `responseType = "arraybuffer"` (`__fetchBin`). Prova: `tests/dom6.html` (pezzi irregolari); nella VM
  20 s di VP8 + Opus versati a pezzi da 128 KB suonano senza buchi.
- **Audio Opus** (`opus.asm`, RFC 6716): decodificatore Opus tradotto dal codice di riferimento dell'RFC
  (libopus in virgola mobile) funzione per funzione, con la stessa interfaccia del C: durante lo sviluppo
  ogni funzione e' stata sostituita dentro il riferimento, che e' rimasto identico bit per bit sui 12
  vettori di prova ufficiali. Fatti: decodificatore a intervalli, CELT completo (energie, allocazione,
  PVQ, bande con stereo e ripiegamento, FFT/MDCT, postfiltro) e il livello del pacchetto (fotogrammi
  multipli, passaggi tra modalita', ridondanza). Tabelle generate da `tools/opusgen.py` e
  `tools/opusmode.c`. **SILK** (il parlato, pacchetti SILK e ibridi) e' in `silk.asm`, tradotto allo stesso
  modo (73 funzioni, punto fisso, tabelle da `tools/silkgen.c`): identico al riferimento sui 12 vettori
  anche con il 10% e il 30% di pacchetti persi, e su flussi SILK/ibridi di libopus 1.6 (mono, stereo,
  10/20/60 ms). Mancano solo i ricampionatori verso il basso (girino suona sempre a 48 kHz) e
  l'occultamento completo delle perdite di CELT (semplificato in silenzio). Nei WebM la traccia
  `A_OPUS` si decodifica al volo nel processo figlio che scrive su `/dev/dsp` (16 bit, stereo, 48 kHz);
  funziona per `<video>` (insieme al VP8) e per `<audio>`. Contro libopus 1.6 (che ha le correzioni
  successive dell'RFC 8251): CELT 99% dei campioni identici; SILK mono identico; SILK stereo e ibrido
  99,5% (le differenze sono le stesse del riferimento del 2012). Prova: `girino --opus FILE.webm > pcm`
  (s16le, stereo, 48 kHz); `tools/webm2bit.py` porta i pacchetti di un WebM nel formato di `opus_demo`.
  Se il fotogramma cambia misure (YouTube scende da 240p a 144p su una rete lenta) il riquadro si adegua.
- **`<iframe>`** (`frame.inc`): ogni `<iframe src="http...">` e' un processo figlio, `girino --frame URL
  REFERENTE L A`, cioe' un girino completo con documento, JavaScript, rete e video suoi. Il figlio
  disegna in una memoria condivisa (fd 4: intestazione di 64 byte e due fotogrammi, uno pubblicato e uno
  in disegno) e avvisa il padre su un socket (fd 3, messaggi di 16 byte); il padre ne mostra i pixel nel
  riquadro come un'immagine che cambia e gli inoltra mouse e tastiera (il figlio cliccato tiene la
  tastiera). Misure da CSS o dagli attributi (300x150), al massimo 4 iframe per pagina; cambiando pagina i
  figli si chiudono. Il Referer del figlio e' la pagina che lo contiene. Prova senza finestra:
  `python3 tools/frametest.py girino URL REFERENTE L A SECONDI uscita.png [x,y]` (fa da padre, clicca nei
  punti dati e salva il fotogramma; con `DUMP=1` il figlio stampa la sua lista di disegno).
  Cosi' funziona il lettore di **YouTube** incorporato in una pagina: VP9 + Opus via MSE (SABR compreso).
  Mancano `contentWindow`/`postMessage` tra padre e figlio.
- **Rete**: HTTP/1.1 con DNS, redirect, chunked, gzip/deflate e **Brotli** (`brotli.asm`, RFC 7932: dizionario
  statico e trasformazioni generati dal testo dell'RFC con `tools/brotligen.py`, CRC controllati; prova contro node:
  `python3 girino/tests/brotli.py`); intestazioni come Firefox 140 ma `User-Agent: Girino/0.2 (FrogOS; x86_64)` (girino si presenta per quello che e'), `Accept-Language: it-IT`; la lettura si ferma
  a Content-Length o all'ultimo pezzo anche se il server non chiude; **keep-alive**: dopo una risposta HTTP/1.1
  di lunghezza nota (e senza `Connection: close`) la connessione, anche TLS, resta aperta e la richiesta
  successiva allo stesso server la riusa (se il server l'ha chiusa nel frattempo si riparte con una nuova;
  SIGPIPE ignorato); **cache** in memoria (`cache.asm`, condivisa con i figli del precaricamento, 64 MB): GET
  con stato 200, senza Set-Cookie e con Vary al piu' Accept-Encoding; fresca secondo Cache-Control max-age,
  Expires o un decimo dell'eta' da Last-Modified (no-store: mai tenuta; no-cache: sempre riconvalidata), poi
  If-None-Match / If-Modified-Since e 304; connessione con tempo massimo di 10 s,
  risposte fino a 24 MB (oltre si tronca); `Referer` come nei browser (strict-origin-when-cross-origin:
  stesso sito l'indirizzo senza #frammento, altro sito solo l'origine, niente da https a http, niente per
  gli indirizzi scritti a mano) e `document.referrer`; **cookie** (`cookie.asm`, RFC 6265): Set-Cookie anche nei
  reindirizzamenti, Expires (tutte le forme di data), Max-Age, Domain (mai un dominio di primo livello o un suffisso
  come co.uk), Path, Secure (solo da https), HttpOnly (invisibili a JS), SameSite Strict/Lax (senza attributo vale
  None, come Firefox; il "sito" e' approssimato con le ultime due etichette del nome), prefissi `__Secure-`/`__Host-`,
  `document.cookie` in lettura e scrittura; fino a 320 cookie in memoria condivisa con i figli del precaricamento,
  niente salvataggio su disco; prove con un server locale: `python3 girino/tests/http.py`;
  fogli, script e immagini di una pagina si scaricano in parallelo (`prefetch.asm`: fino a 6 processi
  figli, ognuno col suo TLS, risultati su pipe); nella finestra `fetch`, XHR, immagini e script dinamici vanno a sei
  processi di servizio per scheda (`bg.asm`, memoria condivisa e connessione tenuta aperta): la pagina si mostra e
  risponde subito, le immagini arrivano dopo, con `load`/`error`, `complete`, `naturalWidth/Height` e `decode()`
  (prova: `girino/tests/bg.py`); con `--run` e `--shot` resta tutto sincrono; **HTTPS** con TLS 1.3 e TLS 1.2 scritti in assembly
  (TLS 1.3: key_share X25519 e P-256, come Firefox, cosi' i server senza X25519 come poste.it non chiedono un HelloRetryRequest; cifrari ChaCha20-Poly1305, AES-128-GCM/SHA-256 e AES-256-GCM/SHA-384; HMAC/HKDF con SHA-256 o SHA-384.
  TLS 1.2, per i server che non hanno il 1.3: solo ECDHE (X25519 o P-256) con AES-128/256-GCM o ChaCha20-Poly1305,
  firma del ServerKeyExchange RSA PKCS#1, RSA-PSS o ECDSA, PRF con SHA-256/384, extended master secret,
  renegotiation_info (la rinegoziazione non si accetta mai), sentinella anti-declassamento del 1.3, richiesta
  di certificato del client con elenco vuoto: `sha256.asm`, `sha512.asm`, `x25519.asm`, `pk.asm` (`p256_ecdh`), `chacha.asm`, `gcm.asm`, `tls.asm`).
  Le primitive sono confrontate con hashlib/cryptography e il TLS con `openssl s_server`
  (`make test-crypto`). `girino --get URL` scarica una pagina e ne scrive il contenuto; se il TLS fallisce, il messaggio
  riporta il codice d'errore e l'eventuale allarme del server (70 = il server vuole TLS 1.0/1.1, 40 = nessun cifrario in comune).
  **Verifica dei certificati** (`x509.asm`, `pk.asm`, `bn.asm`, `sha512.asm`): catena fino a una radice del
  deposito `/etc/ssl/certs/ca-certificates.crt` (PEM, le 117 radici di Mozilla, dal pacchetto `certifi`, incluse nel rootfs), firme RSA PKCS#1 v1.5 e
  RSA-PSS, ECDSA P-256/P-384 (SHA-256/384/512), date di validita', `basicConstraints` CA e `pathLen`,
  nome del sito (SAN dNSName con jolly sul primo livello, SAN iPAddress per gli indirizzi IPv4) e firma
  del `CertificateVerify`. Variabili d'ambiente: `GIRINO_CA=file.pem` (altro deposito di radici),
  `GIRINO_INSECURE=1` (salta la verifica, come `curl -k`). Prove: `python3 girino/tests/pk.py` (matematica e
  catene contro `cryptography`) e `make test-crypto` (handshake veri contro `openssl s_server`: CA giusta/sbagliata,
  nome DNS/IP, deposito mancante; nel 1.2 tutti i cifrari offerti, X25519 e P-256, firme PKCS#1/PSS/ECDSA,
  con e senza extended master secret, richiesta di certificato del client).

- **Memoria**: heap a classi di dimensione con **garbage collector conservativo mark-sweep**
  (`girino/gc.asm`): radici = pile (anche dei generatori), registri, dati e arene; puntatori grezzi
  o NaN-boxed; scope delle chiamate riciclati subito. Le proprieta' di oggetti con molte chiavi usano un
  indice a hash. Una pagina che produce centinaia di MB di spazzatura resta sotto ~30 MB.
- **JSON** nativo (`JSON.parse`, citazione di `stringify`), template taggati, `String.raw`.

Limiti: certificati senza revoca (CRL/OCSP), senza Certificate Transparency e senza name constraints; solo nomi SAN (non il CN); certificati firmati con RSA-PSS o Ed25519 non supportati; se l'orologio e' prima del 2023 le date non si controllano; cifrari TLS: ChaCha20-Poly1305, AES-128-GCM, AES-256-GCM (AES-NI e PCLMULQDQ se la CPU li ha, altrimenti software), niente TLS 1.0/1.1, CBC o scambio RSA statico, BigInt solo a 128 bit, regex con backtracking esponenziale fermate dopo un milione di passi (RangeError), array densi fino a 16 milioni di elementi (oltre: RangeError), regex (con i letterali /../flags), classi, getter/setter, etichette, Symbol, iteratori, generatori, Map/Set, Promise e async/await ci sono; fetch e XMLHttpRequest bloccano la pagina finche arriva la risposta.
**Moduli ES**: `<script type=module>` (inline o `src`), `import`/`export` (default, nominati, `* as`, `export … from`, `export *`), `import()` dinamico, `import.meta.url`, top-level `await`; `new Function(...)`. Il grafo dei moduli si scarica e si trasforma prima di eseguirlo; il sorgente e' riscritto in una funzione: gli export (e le ri-esportazioni) sono accessori definiti prima degli import, cosi' i cicli funzionano; gli import nominati sono **binding vivi**: `__liveScope` mette sopra la funzione del modulo un ambiente di coppie marcate (bit 1 della chiave) che a ogni lettura valgono `esportazioni[nome]` (costanti: assegnarle da' TypeError). Gli errori dei moduli riportano il loro URL. In `export const a = 1, b = 2` si esporta solo il primo nome.
DOM per i framework: DocumentFragment veri (nodeType 11, inseriti portano dentro i figli), `<template>.content`, `importNode`, i commenti sono nodi (nel documento e nei frammenti di `innerHTML`), `before/after` su un nodo senza genitore non fanno nulla, i descrittori di `Node.prototype` (`firstChild`...) sono accessori. Verificato con le build vere: React 18, Vue 3 (compilatore dei modelli compreso), Preact 10, jQuery 3.7 e Svelte 5 (moduli ES non impacchettati) si montano e reagiscono ai clic.

**Web component e siti grandi** (YouTube, Instagram, Facebook, X, TikTok):
- Interfacce del DOM come nei browser: `EventTarget`, `Node` (= il prototipo di tutti i nodi), `CharacterData`, `Text`,
  `Comment`, `Element`, `HTMLElement`, `Document`/`HTMLDocument`, `DocumentFragment`, `ShadowRoot`, `Window`, `SVG*`,
  ~60 `HTML*Element`. Ogni nodo ha il prototipo giusto (`__nodeProtos` in `jsdom.asm`: tabella nome del tag → prototipo).
  `instanceof`, `constructor.name` e i polyfill che leggono `Element.prototype.matches` con
  `getOwnPropertyDescriptor` funzionano.
- Le proprieta' calcolate dell'assembly (`innerHTML`, `id`...) cedono a una proprieta' definita su un prototipo
  sotto `Node.prototype`, cioe' sulla classe di un custom element.
- **Custom element**: `customElements.define/get/getName/whenDefined/upgrade`, aggiornamento degli elementi
  gia' nella pagina, costruttore con `new` e con `createElement`, anche compilato in ES5
  (`Reflect.construct(HTMLElement, [], this.constructor)`). Callback `connected`, `disconnected` e
  `attributeChanged` (con `observedAttributes`).
- **Shadow DOM**: `attachShadow`, `shadowRoot`, `<slot>` (con `name`, `assignedNodes/Elements`, `assignedSlot`,
  `slotchange`), eventi con `composedPath` attraverso le radici, `adoptedStyleSheets` e `CSSStyleSheet.replaceSync`.
- Impaginazione dello shadow DOM: `page_layout_sh` (in `shadow.inc`) compone l'albero sul posto prima di
  `page_layout` e lo rimette com'era dopo. Composto vuol dire:
  - un host con `N_SHADOW` (nuovo campo del nodo) ha per figli quelli della sua radice ombra;
  - ogni `<slot>` ha per figli i nodi assegnati, oppure il suo contenuto di riserva.

  Le scritture sono annotate in un registro e annullate al contrario, quindi `css.asm` e `layout.asm` vedono
  un albero normale.
- Stili dello shadow DOM: ogni regola ricorda l'albero del suo foglio (`R_SCOPE`: la radice ombra, 0 = documento)
  e vale solo per gli elementi di quell'albero (`N_SCOPE`, segnato da `sh_mark` prima di comporre). `:host` e
  `:host(sel)` valgono sull'host (anche come antenato: `:host(.a) .b`), `::slotted(sel)` sui figli della luce
  assegnati a uno slot di quella radice. L'ereditarieta' segue l'albero composto, quindi passa il confine.
  `<style>`/`<link>` nella radice (anche via `innerHTML`) e `adoptedStyleSheets` portano la radice a `__addSheet`.
  Prova: `tests/pos21.html`.
- **MutationObserver** vero: i record (childList, attributes, characterData, subtree, attributeFilter,
  oldValue) arrivano in una micro-attivita'. Anche le proprieta' scritte dall'assembly (`id`, `className`,
  `innerHTML`...) avvisano, tramite `__mutSet`.
- Script con `src="data:..."`.
- Caricamento delle risorse come nei browser (serve al Bootloader di Facebook/Instagram): gli script `async`/`defer`
  della pagina girano dopo quelli normali; `load` arriva per gli script e i fogli dell'HTML e per i `<link>`
  inseriti; un `onload` assegnato dopo il caricamento si chiama lo stesso. `link.sheet`/`style.sheet`
  (`cssRules`), `document.styleSheets`, `document.URL`, `characterSet`, `compatMode`, `domain`... Gli attributi
  riflessi (`async`, `rel`, `target`, `media`...) stanno solo sul prototipo dei tag che li hanno. I timer interni
  di `dom.js` (MessageChannel, rAF, eventi) usano quelli nativi salvati all'avvio, non `window.setTimeout`, che
  le pagine sostituiscono; i timer sono 1024.
- I getter "nativi" presi da `Object.getOwnPropertyDescriptor(Node.prototype, 'firstChild')` leggono il motore
  (`__nodeGet`), non gli accessori messi da una libreria su un prototipo derivato (ShadyDOM di YouTube).
- Canvas 2D finto (`getContext('2d')` accetta le chiamate senza disegnare; webgl: null). `CDATASection`.
- Motore JavaScript:
  - `super` nei metodi degli oggetti letterali;
  - `{__proto__: x}` e `Object.prototype.__proto__`;
  - `super()` adotta l'oggetto restituito dal genitore (anche nativo);
  - `Reflect.construct` con il `new.target` vero;
  - **buchi negli array** (`[1,,3]`, `Array(n)`): valore interno `V_HOLE`, saltato da forEach/map/filter...;
  - `defineProperty` con `value` non chiama il setter che sostituisce.
- Per il codice minificato:
  - `GIRINO_COL=1` mette negli errori la colonna al posto della riga;
  - "x is not a function" dice il tipo del valore;
  - con `GIRINO_TRACE` lo stack esaurito stampa la catena delle chiamate.
Mancano ancora: BigInt di precisione arbitraria (e BigInt64Array), `super` nei metodi degli oggetti letterali, ArrayBuffer ridimensionabili, `writable:false` (le scritture non si rifiutano), il testo sorgente in `Function.prototype.toString`, niente eventi da tastiera nelle pagine.
`eval(...)` diretto gira nell'ambiente di chi chiama (var e funzioni nella funzione, let/const in un ambiente nuovo); `(0, eval)(...)` e gli alias restano globali. Generatori: `return()` esegue i `finally` (il generatore riprende lanciando un valore interno che i `catch` ignorano); `for-of` chiama `return()` dell'iteratore su break/return. `async function*` produce un vero iteratore asincrono (`__asyncGenRun`). Funzioni: `length` (parametri prima del primo predefinito/resto), nomi dedotti dai metodi e dai valori `{ k: function () {} }`, `bind` con `bound f`. `Symbol.toPrimitive`, `Symbol.hasInstance`, `Symbol.description`; `Object.freeze/seal/preventExtensions` (bit in O_FLAGS: scritture ignorate, `push` su array congelato da' TypeError) e chiavi non enumerabili via `defineProperty` (elenco nascosto `"\x01ne"`); i prototipi della libreria non hanno chiavi enumerabili (OF_ALLNE) e for-in elenca anche le chiavi dei prototipi dell'utente. API ES2022-2025: findLastIndex, toSorted/toReversed/toSpliced/with, copyWithin, Array.fromAsync, Object.hasOwn/groupBy, Map.groupBy, Promise.withResolvers/try, AggregateError, Error cause, Error.captureStackTrace/stack, metodi nuovi di Set, helper degli iteratori (Iterator.prototype.map/filter/take...), WeakRef, FinalizationRegistry (non avvisa mai), Atomics (un thread), JSON.rawJSON, isWellFormed.
Regex: il modello si compila in funzioni JavaScript con backtracking; la stringa si converte una volta in un array di unita' UTF-16 (nativa `__codes`, in cache), le posizioni di partenza si saltano col primo atomo; flag `d` (indices), `u` (punti di codice), `v` (classi annidate, `--`, `&&`), `\p{...}` con categorie e scritture principali per intervalli (approssimate), lookbehind, gruppi con nome, `Symbol.replace/split/match/search`.
Le stringhe sono UTF-8 in memoria ma per JavaScript contano unita' UTF-16 (`length`, `charCodeAt`, `slice`, `indexOf`, `s[i]`, `codePointAt`, regex), con surrogati isolati in forma WTF-8; `toUpperCase`/`toLowerCase` coprono Latin-1, Latino esteso-A, greco e cirillico; ci sono `encodeURIComponent`/`decodeURIComponent` e simili. Limite: `indexOf` con un ago che comincia o finisce a meta' di una coppia surrogata non trova nulla.
L'istruzione `nome += x` su una stringa cresce sul posto: il risultato ha spazio doppio e le aggiunte seguenti scrivono in coda finche' nessuno legge la variabile (ogni lettura tramite scope_find/live_val ferma l'accumulo, cosi' nessun alias vede la stringa cambiare): 100000 aggiunte ≈ 30 ms invece di 7 s. `s = s + x` e `o.p += x` copiano ancora. Chiamate di funzione ~40% piu' lente di prima (fib(27) ≈ 90 ms) per il costo dell'allocatore.
- **Tastiera nelle pagine**: clic o Tab portano il fuoco su campi di testo, textarea, caselle,
  radio, select e pulsanti, con contorno blu e cursore; scrittura, Backspace/Canc, frecce,
  Home/Fine, maxlength/readonly/disabled, placeholder, password mascherate; eventi
  `keydown/keypress/keyup/input/change/focus/blur/submit`; Invio o clic su submit inviano il
  modulo: GET con la query, oppure POST `application/x-www-form-urlencoded`, `multipart/form-data` (RFC 7578)
  o `text/plain`, con `formaction`/`formmethod`/`formenctype` del pulsante, `form.submit()` e `requestSubmit()`;
  le richieste non GET mandano `Origin`; dopo un 301/302/303 si prosegue con GET senza corpo. `FormData` (anche
  da un modulo, con file e Blob) va in `fetch`/XHR come multipart. `girino --run` stampa la navigazione chiesta
  dagli script (`navigazione URL`) e, se e' un POST, la risposta.

- **Finestra, schede e barra** (`tabs.inc`, `chrome.inc`): `girino [URL]` e' il processo "ospite" che
  tiene la finestra Wayland, la striscia delle schede e gli appunti; ogni scheda e' un processo figlio
  `girino --tab URL L A MODO` (stesso meccanismo degli iframe: socketpair e memoria condivisa con
  doppio buffer; la storia avanti/indietro sta nella memoria condivisa e sopravvive a un riavvio).
  Una scheda che si blocca o cade non porta giu' le altre (riparte con una pagina d'errore).
  Barra: indietro, avanti, ricarica/ferma, home, indirizzo modificabile (testo che non e' un indirizzo:
  ricerca su DuckDuckGo), lucchetto per HTTPS, stella dei segnalibri; rotellina che gira e barra verde
  mentre carica; scorrimento morbido; indirizzo del collegamento sotto il puntatore.
  Tasti: Ctrl-T nuova scheda, Ctrl-W chiude, Ctrl-Shift-T riapre l'ultima chiusa, Ctrl-Tab /
  Ctrl-Shift-Tab / Ctrl-PagSu/PagGiu' / Ctrl-1..9 cambiano scheda, clic centrale o Ctrl-clic su un
  collegamento: scheda in secondo piano; Ctrl-L / F6 barra dell'indirizzo, Alt-frecce o Alt-Home
  indietro/avanti/home, F5 / Ctrl-R ricarica, Esc ferma, Ctrl-D segnalibro, Ctrl-H cronologia,
  Ctrl-F cerca nella pagina (F3 / Invio successivo, Shift prima, "n di m"), Ctrl +/-/0 zoom (30-300%),
  Ctrl-A / Ctrl-C / Ctrl-V seleziona, copia e incolla (appunti Wayland: `wl_data_device`), trascinando
  si seleziona il testo. Clic destro: menu (apri in nuova scheda, copia indirizzo, salva
  collegamento/immagine, indietro, ricarica, seleziona tutto, copia). Le pagine interne `about:home`,
  `about:cronologia`, `about:segnalibri` si generano dal profilo: `/mnt/.girino` se il disco e'
  montato, altrimenti `$HOME/.config/girino` (file `cronologia` e `segnalibri`, righe
  "URL<tab>titolo"). Risposte `application/*` si salvano in `Scaricati/` (sul disco se c'e'), le
  immagini aperte da sole hanno una pagina che le mostra. Prova senza finestra:
  `python3 tools/tabtest.py girino URL L A uscita.png [passi...]` (fa da ospite: clic, trascinamenti,
  tasti, rotellina, incolla, schermate).

- **Immagini**: `<img>`, `background-image` e indirizzi `data:` (base64 o %xx) mostrano:
  PNG (tutti i tipi di colore, 1-16 bit, palette con trasparenza, interlacciato; inflate scritto da zero);
  JPEG baseline, sequenziale e **progressivo** (scansioni DC/AC con raffinamenti, EOBRUN, restart; un
  progressivo troncato mostra quel che c'e'); **GIF** (`gif.asm`: LZW, tavolozze, trasparenza,
  interlacciate) anche **animate** (tutti i fotogrammi composti con lo smaltimento 0-3, la scheda li
  cambia secondo i tempi); **WebP** (`webp.asm`): con perdita (il fotogramma chiave lo decodifica
  `vp8.asm`, colore sovracampionato come libwebp), senza perdita (`vp8l.asm`: codici prefissi, cache
  dei colori, LZ77, meta-codici, le quattro trasformazioni) e con alfa (ALPH grezzo o VP8L, filtri);
  delle animate il primo fotogramma; **BMP** (1/4/8/24/32 bit) e **ICO** (PNG o BMP dentro, la piu'
  grande); **SVG** (`svg.asm`, sotto). Dimensione reale o da `width`/`height`, ridotta se piu' larga della
  riga, con cache per indirizzo; se manca o non si decodifica resta la cornice con il testo `alt`.
  Prove: `python3 tools/imgtest.py girino` confronta ogni formato con PIL (46 casi, alfa compreso).
  Non gestiti: `srcset`, WebP animate (si vede il primo fotogramma).
- **SVG** (`svg.asm`): `<svg>` nella pagina e file SVG come immagine. Forme `path` (tutti i comandi,
  archi e curve), `rect` (anche rx), `circle`, `ellipse`, `line`, `polygon`, `polyline`, dentro `g`/`svg`
  annidati con `transform`; riempimento nonzero/evenodd con antialiasing, contorni (`stroke`,
  `stroke-width`, giunzioni tonde), `opacity`/`fill-opacity`/`stroke-opacity`, `currentColor`, fill e
  stroke ereditati da attributi e CSS (proprieta' `fill`, `stroke`, `stroke-width`), `viewBox` e misure
  da width/height (px, em, %), `<use href="#id">` con `<symbol>` (sprite di icone). `/>` chiude gli
  elementi dentro `<svg>`. Mancano gradienti (si usa il colore ereditato), `<text>`, clip e maschere,
  e i fogli `<style>` dentro un file SVG.
- **Flex** (`flex.inc`): `display:flex`/`inline-flex` con l'algoritmo dei browser: righe e colonne
  (anche `-reverse`), `flex-wrap`, `flex` / grow / shrink / basis con i limiti min/max (min-width:auto dal
  contenuto), `order`, `gap`, `justify-content` (start, end, center, space-between/around/evenly), `align-items`
  e `align-self` (stretch, start, end, center), margini `auto`, testo diretto come elemento anonimo, absolute
  fuori dal flusso. Mancano `align-content` con piu' righe, baseline, e la grid (si impagina a blocco).

- **Font proporzionale**: il testo della pagina usa avanzamenti per carattere ricavati dal font 8x16
  del kernel (inchiostro del glifo + 1 px, margine sinistro tolto); `<pre>`, campi di modulo e
  interfaccia restano a passo fisso. Qualunque corpo in px (non solo multipli di 16): il glifo si
  ridisegna con antialiasing (4x4 campioni per pixel). Oltre al CP437, 491 glifi di greco, cirillico,
  latino esteso e simboli (`ufont.inc`, generato da `tools/ufontgen.py` dal font LatGrkCyr di kbd, di
  pubblico dominio); diacritici combinanti e caratteri invisibili non occupano spazio; gli altri
  (CJK, emoji) diventano un riquadro vuoto. @font-face e i font di icone non si caricano. Anche `--run`/`--shot` impaginano con il font (`/proc/font`
  o `$GIRINO_FONT`, es. `girino/tests/font.bin`); senza font si torna a 8 px.

- **Strumenti per capire i siti**: gli errori riportano `[script:riga]`. `GIRINO_TRACE=1` scrive ogni
  `throw` con la catena delle chiamate (`da s<script>:<riga> ...`, l'elenco `SCRIPT n url`), ogni
  promise rifiutata con il punto d'origine, le richieste HTTP fatte dal JavaScript e, 3 s dopo il
  caricamento, l'albero del documento con i riquadri; `GIRINO_EXEC='codice'` lo esegue subito dopo
  (es. per interrogare il lettore di una pagina). `GIRINO_OVERRIDE=parte-url=file` sostituisce lo script
  scaricato il cui indirizzo contiene `parte-url` con un file locale (per aggiungervi tracce).
  `girino --run URL LARGHEZZA MS` lascia girare i timer per MS millisecondi; `girino --runshot URL LARGHEZZA MS`
  fa lo stesso e poi scrive la schermata come `--shot` (i messaggi degli script vanno su stderr).
  `GIRINO_COL=1` mette nelle posizioni la colonna al posto della riga (per il codice minificato).
  `GIRINO_STYLE=selettore` (con `--shot`/`--runshot`) stampa per ogni elemento che lo soddisfa le regole che
  vi si applicano e lo stile calcolato, poi i riquadri grandi (da 400x200 in su) con la catena dei nodi.
  `GIRINO_OVERRIDE` divide all'ultimo `=` (le parti degli URL di YouTube contengono `=`). In `--run`/`--runshot`
  la pagina si reimpagina dopo i timer che hanno cambiato il DOM (offsetWidth, getBoundingClientRect).

- **DOM, dettagli di compatibilita'**: `getComputedStyle` calcola la cascata vera dell'elemento (`__cstyle`,
  `css_cs_text` in `css.asm`: display, position, top/left..., width/height, colori, z-index, opacity, margini
  e imbottiture; prima rendeva lo stile inline e Polymer credeva i dialoghi gia' posizionati). `hidden` e
  `inert` riflettono l'attributo. L'operatore `in` sui nodi conosce i tag: `"href" in div` e `"src" in div`
  sono falsi (il sanificatore di YouTube rifiutava gli attributi e registrava centinaia di errori).
  `document.importNode` e `cloneNode` (fuori dal contenuto dei `<template>`) aggiornano subito i custom element
  definiti, come i browser: Polymer assegna le proprieta' legate appena dopo lo stampo.
- **Memoria del JS**: l'albero sintattico vive in un'arena propria (`aalloc`, `ast_base` in `rt.asm`) che il GC
  non scandisce; le stringhe costanti dell'albero sono tenute vive da `ast_keep`. Il GC divide con
  reciproci invece di `div` e riparte a 1,5 volte la memoria viva (minimo 16 MB).

**Robustezza e prove**: fuzzing dei decodificatori PNG/JPEG (220.000 immagini mutate), dell'HTML/CSS (29.000 pagine),
del JavaScript (mutazioni dei test e confronto automatico con node su espressioni casuali), dei certificati X.509 e del TLS
(risposte del server mutate); `girino/tests/t17.js` raccoglie le regressioni, `python3 girino/tests/inflate.py` prova
inflate contro zlib (tutte le strategie).

Pagina di prova: `girino /usr/share/girino/js.html`. Test: `python3 tools/test.py girino`.

## Applicazioni di girino: Loto e Raganella

Girino e' anche altre applicazioni: lo stesso eseguibile guarda il nome con cui e' lanciato
(`basename(argv[0])`, tabella `app_tab` in `girino/main.asm`: nome -> funzione) e il Makefile
mette i link `/bin/loto` e `/bin/raganella` -> `girino`. Per aggiungerne una: una riga in
`app_tab` e un link. Le app hanno la loro finestra Wayland con i colori di Frog e usano la base
comune `girino/app.asm` (finestra, eventi, tasti con ripetizione, doppio clic, pulsanti con
icone disegnate, cursori, zone cliccabili, testo con il font di girino, copia scalata
nearest/bilineare, elenco dei file di una cartella ordinato, memoria condivisa coi figli).
Stagno le mostra nella griglia delle applicazioni e apre con loro immagini, audio e video.

### Loto: le immagini

    loto [file|cartella]       la finestra
    loto --shot FILE [L A]     disegna senza finestra e scrive la schermata (prove)

PNG, JPEG, GIF (anche animate), WebP e SVG con i decodificatori di girino. Adatta alla finestra
o 1:1, zoom con la rotella (attorno al puntatore) e `+`/`-`, trascinamento col mouse, frecce o
PagSu/PagGiu' = immagine precedente/seguente della cartella, Home/Fine la prima e l'ultima,
`r` ruota, `0` adatta, `1` 1:1, `f`/F11 o doppio clic schermo intero, Esc esce dallo schermo
intero, `q` chiude. In alto: nome, misure, zoom, posizione nella cartella. La decodifica
avviene in un processo figlio (la finestra risponde anche con immagini grandi); riducendo si
usa una catena di mezze misure (niente scalettature); sotto le immagini trasparenti una
scacchiera.

### Raganella: musica e video

    raganella [file|cartella]  la finestra
    raganella --info FILE      formato, durata, titolo, artista, album, copertina
    raganella --pcm FILE [MS]  l'audio decodificato (s16, al piu' 2 canali) su stdout, da MS
    raganella --flac FILE      i campioni FLAC veri (int32, tutti i canali), per le prove
    raganella --pcmraw FILE [MS]  come --pcm ma con tutti i canali (prove)
    raganella --yuv FILE       tutti i fotogrammi del video in I420, in ordine (prove)
    raganella --shot FILE [L A [MS]]   la schermata al tempo MS, senza finestra

Un solo lettore per musica e video, con un unico elenco (la cartella del file). Con un file
audio la vista musica: copertina (APIC di ID3v2, PICTURE di FLAC, METADATA_BLOCK_PICTURE di
Vorbis comment/OpusTags, decodificata come in Loto), titolo, artista, album, codec, elenco
scorrevole e cliccabile. Con un video la vista video, adattata alla finestra, con la barra che
compare muovendo il mouse e sparisce dopo 2,5 s. Barra: tempo trascorso/totale, avanzamento
cliccabile e trascinabile (ricerca), indietro/play/avanti, volume (applicato ai campioni),
schermo intero. Tasti: spazio o `k` play/pausa, frecce sinistra/destra +-5 s (Maiusc +-30 s),
su/giu' volume, `m` muto, PagSu/PagGiu' o `p`/`n` brano precedente/seguente (indietro dopo 3 s
ricomincia il brano), `f`/F11 schermo intero, `q` chiude. A fine brano si passa al seguente.

Formati: MP3, Ogg Opus e Vorbis, Opus e Vorbis in WebM, WAV (8/16/24/32 bit), FLAC (`girino/flac.asm`: tutto lo
standard, 8-32 bit, fino a 8 canali; identico bit per bit a ffmpeg, `tools/flactest.py`),
AAC (LC, HE-AAC, HE-AACv2, fino a 8 canali e 96 kHz) in MP4/M4A/MOV/3GP o ADTS (`.aac`), con
titolo, artista, album e copertina dell'MP4, video WebM VP8 e VP9 (4:2:0, 8 bit) con audio Opus e
video MP4 H.264 (Baseline/Main/High, 8 bit, 4:2:0, progressivo) con audio AAC, sincronizzati
sull'audio. Oltre 2 canali (AAC, FLAC, WAV; Vorbis li mescola da se') si mescolano in stereo:
davanti 1, centro e dietro 0,707, LFE escluso, diviso per la somma (niente saturazione). L'audio va su
`/dev/dsp` da un processo figlio; il tempo mostrato viene da quanto la scheda ha davvero
suonato (GETODELAY). Senza `/dev/dsp` il video va lo stesso, col solo orologio.

Il motore e' `girino/player.asm`, a tabelle: contenitori (`demux_tab`: prova, apri), codec
audio (`acodec_tab`: avvio, decodifica, campioni da scartare dopo una ricerca) e video
(`vcodec_tab`: chiave?, decodifica, piani I420, azzera). L'MP4 lo legge `mp4.asm` (in memoria:
la tabella dei campioni diventa quella dei pacchetti, con l'inizio dts x frequenza / scala e il
"priming" della lista di edit da scartare); l'AAC lo decodifica `aac.asm` (frequenza, canali e
campioni per pacchetto dal primo pacchetto: l'SBR li raddoppia), con 8192 campioni di
pre-rollio dopo una ricerca; l'ADTS si conta con `aac_adts_len`. Il video H.264 usa
`h264.asm`; la figura d'uscita si copia (ritagliata) perche' vale solo fino alla decodifica
seguente. Un flusso H.264 interlacciato, 4:2:2 o a 10 bit, o un video di altro tipo (HEVC,
MPEG-4), da' un avviso e si sente solo l'audio. Prove: `raganella --pcmraw` e' identico a
`girino --aac` su tutti i file di `aactest.py` e della fate-suite; `raganella --yuv` identico
a ffmpeg (openh264, anche 1280x720) e allo YUV di riferimento JVT di CABA3_SVA_B (fotogrammi
B). Dopo una ricerca il rumore sintetico dell'AAC (PNS, SBR) puo' differire da quello di una
decodifica da capo (stato casuale), con lo stesso spettro. Mancano: VP9 4:4:4 o 10 bit (lo
schermo resta nero), MP3 dentro MP4, il riempimento finale di Opus in WebM (pochi ms in piu').

**Vorbis** (`girino/vorbis.asm`, usato da Raganella e da `<audio>` di girino): tutto Vorbis I.
Codebook (lunghezze ordinate e sparse, albero canonico come libvorbis piu' una tabella veloce a
10 bit, VQ con lookup 1 e 2), floor 0 (LSP) e floor 1, residue 0, 1 e 2, mapping con
sottomappe e accoppiamento quadrato polare, finestre lunghe/corte e sovrapposizione, IMDCT
con una FFT complessa di N/4 punti (pre-rotazione, FFT radix 2, post-rotazione). Calcoli in
virgola mobile doppia (seno, coseno, arcotangente ed esponenziale con l'x87), fino a 8 canali:
oltre 2 si mescolano in stereo (ordine dei canali di Vorbis, centrale e surround a -3 dB, LFE
escluso). Nell'Ogg la lunghezza viene dalla granule dell'ultima pagina; nel WebM le posizioni
dalle misure dei blocchi (`vorbis_blocksize`) e la fine da DiscardPadding. Dopo una ricerca si
decodifica anche il pacchetto prima (il primo non da' campioni), cosi' il risultato e' identico
a quello senza ricerca. Circa 600 volte il tempo reale sul PC.
Prove: `raganella --pcmraw FILE [ms]` (tutti i canali, senza mescolare) e
`python3 tools/vorbistest.py`: 32 file (qualita' -1..10, bitrate gestito, 1-8 canali, 8-96 kHz,
rumore, silenzio, impulsi, file di 30 ms, WebM) contro ffmpeg sia con libvorbis sia col
decodificatore nativo. Vorbis e' in virgola mobile e ogni decodificatore arrotonda a modo suo
(libvorbis e ffmpeg tra loro differiscono di 1 LSB): il criterio e' stessa lunghezza,
differenza massima 1 LSB su 16 bit e meno dell'1% di campioni diversi (in pratica lo 0,1-0,3%,
come fra libvorbis e ffmpeg); la ricerca deve dare esattamente la coda giusta, e `<audio>` di
girino lo stesso PCM di Raganella. Il floor 0 non si puo' provare (nessun codificatore attuale
lo produce): e' scritto seguendo la specifica.

## Libellula: la posta
`libellula` e' `girino` lanciato con un altro nome (un link, come `ninfea` per `stagno`): un
client di posta IMAP/SMTP con la sua finestra Wayland, tutto in assembly, che usa il TLS di
girino (verifica dei certificati compresa) e il suo motore HTML per mostrare i messaggi. Nella
griglia di Stagno e' "Posta"; un collegamento `mailto:` in girino apre Libellula.

- **Conti** (fino a 4) in `~/.config/libellula/conti` (cartella 0700, file 0600; con
  `LIBELLULA_CONF` un altro file). La prima volta si apre la finestra dei conti: indirizzo,
  nome, password; uscendo dall'indirizzo i server si riempiono da soli per Gmail, Outlook/Hotmail,
  Libero/Virgilio/Tiscali, Fastmail, Yahoo, iCloud, GMX, Posteo, mailbox.org, Zoho (altrimenti
  `imap.dominio` e `smtp.dominio`). Porte 993/465: TLS subito; 143/587: STARTTLS obbligatorio
  (senza, niente password in chiaro).
- **IMAP4rev1**: LOGIN o AUTHENTICATE PLAIN (anche SASL-IR), LIST con SPECIAL-USE (o i nomi
  soliti: Sent/Inviata/Posta inviata, Trash/Cestino/Posta eliminata...), SELECT, FETCH a blocchi
  (gli ultimi 50 subito, poi 100 alla volta scorrendo: anche cartelle con migliaia di messaggi si
  aprono subito), BODY.PEEK[], STORE \Seen, MOVE (o COPY + \Deleted + EXPUNGE), SEARCH (UTF-8
  con letterale), APPEND. NOOP ogni 60 s per la posta nuova (e F5).
- **MIME**: multipart mixed/alternative/related, quoted-printable, base64, intestazioni RFC 2047
  e nomi RFC 2231, UTF-8, ISO-8859-1/15, Windows-1252, format=flowed, nomi di cartella in UTF-7
  modificato. Gli HTML si impaginano con girino **senza JavaScript**; le immagini `cid:` vengono
  dalla mail, quelle remote (e i fogli di stile remoti) restano bloccate finche' non si preme
  "Mostra immagini". Gli allegati si salvano in `~/Scaricati` con un clic (mai sovrascrivendo).
- **SMTP**: AUTH PLAIN o LOGIN, Date, Message-ID, In-Reply-To/References, testo UTF-8
  quoted-printable, allegati in base64; dopo l'invio una copia nella cartella Inviata (APPEND).
- **Scrivere**: Scrivi, Rispondi, A tutti, Inoltra preparano una bozza (righe `A:`, `Cc:`,
  `Ccn:`, `Oggetto:`, `Allegati:` con i percorsi, poi una riga vuota e il testo) e la aprono in
  Ninfea (o in `$LIBELLULA_EDITOR`); salvata e chiusa l'editor, Libellula chiede se inviarla.
- **La rete non blocca la finestra**: per ogni conto un processo di servizio tiene la connessione
  IMAP e risponde alla finestra su un socketpair; l'invio SMTP avviene in un suo figlio (lo stato
  TLS di girino e' uno per processo).

Tasti: frecce su/giu' (messaggio precedente/seguente), PagSu/PagGiu/Spazio e Inizio/Fine nel
messaggio, Canc elimina (nel cestino; dal cestino per sempre), `m` letto/non letto, Ctrl-N scrivi,
Ctrl-R rispondi, Ctrl-Shift-R a tutti, Ctrl-L inoltra, Ctrl-F o `/` cerca (Invio cerca, Esc torna
alla cartella), F5 aggiorna, Ctrl-Q esce. Nella finestra dei conti Tab passa al campo seguente,
Invio o Ctrl-S salva, Esc annulla.

Senza finestra, per le prove e gli script (conto `$LIBELLULA_CONTO`, se no il primo):
`libellula --saluta SERVER PORTA` (solo TLS, certificato e saluto, senza accedere),
`--elenca [CARTELLA] [N]`, `--leggi CARTELLA UID`, `--html CARTELLA UID`, `--cerca CARTELLA
TESTO`, `--salva CARTELLA UID N [DIR]`, `--segna CARTELLA UID +|-`, `--elimina CARTELLA UID`,
`--invia BOZZA`, `--mime FILE.eml [html]` (un messaggio locale), `--shot L A FILE [CARTELLA]
[N|dialogo|nuovo]` (la finestra disegnata in un file, come `girino --shot`;
`tools/mailtest/shot2png.py` la converte in PNG).

Prove: `tools/mailtest/server.py` e' un server IMAP/SMTP di prova (Python, TLS 1.3, porte 9930
IMAP, 10143 IMAP+STARTTLS, 4650 SMTP, 10587 SMTP+STARTTLS) con una casella di messaggi
vari (`casella.py`: charset, codifiche, allegati, HTML con immagini remote e `cid:`, risposte) e
una cartella con molti messaggi; i messaggi inviati finiscono in `DIR/inviati`. Il certificato del
server lo firma una CA di prova passata a Libellula con `GIRINO_CA` (non va mai nel deposito
delle radici di FrogOS).

Limiti: la password e' salvata in chiaro (file leggibile solo dall'utente); niente OAuth2, quindi
niente Outlook/Hotmail personali (Microsoft accetta solo OAuth2) e per Gmail serve una
"password per le app"; si scrive in un editor esterno (niente HTML in uscita); niente IDLE
(si controlla ogni 60 s), niente conteggi dei non letti per cartella, niente cache delle
intestazioni su disco, niente filtri, firme o rubrica; le immagini remote, se le chiedi, si scaricano nella finestra
stessa (che intanto aspetta); una bozza alla volta.

## Licenza
Apache 2.0 (`LICENSE`). Le parti derivate da opere di terzi e le loro licenze sono in `NOTICE`.
