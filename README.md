# Frog OS

Kernel Unix-like per x86-64 scritto in NASM, con obiettivo di compatibilità binaria con Linux.

## Requisiti
`nasm`, `binutils` (ld, objcopy), `qemu-system-x86_64`, `make`.

## Uso
    make            # compila build/frog.elf
    make run        # avvia in QEMU con finestra VGA
    make run-serial # avvia in QEMU nel terminale (seriale)
    python3 tools/test.py   # test automatici
