#!/bin/sh
# compila Girino (da girino/)
set -e
mkdir -p ../build/girino
for f in rt html css layout net http ui jsval jslex jsparse jseval jslib jsdom main; do nasm -f elf64 -g -o ../build/girino/$f.o $f.asm; done
ld -o ../build/girino/girino ../build/girino/rt.o ../build/girino/html.o ../build/girino/css.o ../build/girino/layout.o ../build/girino/net.o ../build/girino/http.o ../build/girino/ui.o ../build/girino/jsval.o ../build/girino/jslex.o ../build/girino/jsparse.o ../build/girino/jseval.o ../build/girino/jslib.o ../build/girino/jsdom.o ../build/girino/main.o
