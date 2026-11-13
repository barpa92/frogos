#!/bin/sh
# compila Girino (da girino/)
set -e
mkdir -p ../build/girino
for f in rt html css layout main; do nasm -f elf64 -g -o ../build/girino/$f.o $f.asm; done
ld -o ../build/girino/girino ../build/girino/rt.o ../build/girino/html.o ../build/girino/css.o ../build/girino/layout.o ../build/girino/main.o
