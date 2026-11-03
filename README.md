# Frog OS

Kernel Unix-like per x86-64 scritto in NASM, con obiettivo di compatibilità binaria con Linux.

## Requisiti
`nasm`, `binutils` (ld, objcopy), `qemu-system-x86_64`, `make`.

## Uso
    make                # compila build/frog.bin (immagine) e build/frog.elf (simboli)
    make run            # avvia in QEMU con finestra VGA (128 MiB)
    make run MEM=2G     # ...con piu' RAM
    make run-serial     # avvia in QEMU nel terminale (seriale)
    make test           # test automatici (128 MiB e 2 GiB)
    FROG_BIGMEM=1 make test   # anche 5 GiB: serve molta RAM sul PC

## Mappa della memoria virtuale (come Linux x86-64)
    0x0000000000000000  meta' bassa: processi utente (oggi vuota)
    0xFFFF800000000000  mappa diretta di tutta la RAM fisica
    0xFFFFC00000000000  heap del kernel (kmalloc/kfree)
    0xFFFFFFFF80000000  immagine del kernel
