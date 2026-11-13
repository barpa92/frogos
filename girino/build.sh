#!/bin/sh
# compila Girino (da girino/)
set -e
mkdir -p ../build/girino
for f in rt html css layout net http ui main; do nasm -f elf64 -g -o ../build/girino/$f.o $f.asm; done
ld -o ../build/girino/girino ../build/girino/rt.o ../build/girino/html.o ../build/girino/css.o ../build/girino/layout.o ../build/girino/net.o ../build/girino/http.o ../build/girino/ui.o ../build/girino/main.o
