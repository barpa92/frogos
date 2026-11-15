#!/bin/sh
# ibrido.sh video.ivf...: collega girino/vp9.asm (compilato con -DIBRIDO) prima del modello
# C tools/vp9/vp9c.c: le funzioni gia' tradotte in assembly sostituiscono quelle C, le altre
# restano in C. Poi confronta il risultato con ffmpeg (prova.sh).
set -e
D=$(cd "$(dirname "$0")" && pwd)
G=$D/../../girino
T=${TMPDIR:-/tmp}/vp9ib
mkdir -p $T
nasm -f elf64 -g -DIBRIDO -I $G/ -o $T/vp9.o $G/vp9.asm
python3 $D/vp9gen.py > $T/vp9tx.h
gcc -O0 -g -w -no-pie -I $D -I $T -o $T/vp9ib $T/vp9.o $D/vp9c.c -Wl,--allow-multiple-definition
# controlla quali funzioni vengono dall'assembly
nm $T/vp9.o | awk '$2 == "T" { print $3 }' | tr '\n' ' '; echo
sh $D/prova.sh $T/vp9ib "$@"
