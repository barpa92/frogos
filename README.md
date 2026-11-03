# Frog OS

Kernel Unix-like per x86-64 scritto in NASM, con obiettivo di compatibilità binaria con Linux.

## Requisiti
`nasm`, `binutils` (ld, objcopy), `gcc` con glibc statica (`libc6-dev`),
`python3`, `qemu-system-x86_64`, `make`.

## Uso
    make                # compila build/frog.bin (immagine) e build/frog.elf (simboli)
    make run            # avvia in QEMU con finestra VGA (128 MiB)
    make run MEM=2G     # ...con piu' RAM
    make run-serial     # avvia in QEMU nel terminale (seriale)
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

## Disco (virtio-blk + ext2)
`make` crea anche `build/disk.img`: un disco da 8 MiB con un filesystem ext2
da 4 MiB costruito da `mke2fs -d` a partire dalla cartella `disk/`.
`make run` lo collega come disco virtio, che Frog vede come `/dev/vda`:

    mount /mnt                  # come in /etc/fstab: mount -t ext2 /dev/vda /mnt
    ls -l /mnt; df /mnt
    echo ciao > /mnt/nota.txt   # si legge e si scrive davvero sul disco
    cp /bin/busybox /mnt/ && /mnt/busybox echo eseguito dal disco
    sync                        # metadati subito sul disco
    umount /mnt                 # EBUSY se qualcosa sotto /mnt e' in uso
    mount -o ro -t ext2 /dev/vda /mnt     # sola lettura (EROFS)

Il driver ext2 e' completo per l'uso quotidiano: file, cartelle, link
simbolici e fisici, rename, troncamento, permessi e date, blocchi diretti,
indiretti e doppi indiretti, file cancellati ma ancora aperti, disco pieno
(ENOSPC). Le cartelle si leggono dal disco solo quando servono; i dati dei
file vanno subito sul disco, mentre bitmap, inode e cartelle passano da una
piccola cache che viene scritta con `sync`, `umount`, allo spegnimento oppure
da sola dopo un secondo di inattivita'. Dopo l'uso si puo' controllare
l'immagine dal PC:

    e2fsck -fn build/disk.img
    debugfs -R "ls -l /" build/disk.img

Un filesystem creato con `mke2fs -t ext4` viene rifiutato con un messaggio:
servono ext2 o ext3 senza estensioni (extent, 64 bit, flex_bg).
