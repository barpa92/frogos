#!/bin/sh
# ibrido.sh [NOMI...]: collega girino/h264*.asm (compilati con -DIBRIDO) prima del modello C
# tools/h264/h264c.c: le funzioni gia' tradotte in assembly sostituiscono quelle C.
# Poi prova i flussi di conformita' NOMI (tutti se mancano) con conf.sh.
set -e
D=$(cd "$(dirname "$0")" && pwd)
G=$D/../../girino
T=${TMPDIR:-/tmp}/h264ib
mkdir -p $T
OBJ=
for f in h264; do
    [ -f $G/$f.asm ] || continue
    nasm -f elf64 -g -DIBRIDO -I $G/ -o $T/$f.o $G/$f.asm
    for x in $NOASM; do objcopy --localize-symbol=$x $T/$f.o; done   # NOASM="a b": usa il C per a, b
    OBJ="$OBJ $T/$f.o"
done
gcc -O1 -g -w -no-pie -fno-inline -I $D -o $T/h264ib $OBJ $D/h264c.c -Wl,--allow-multiple-definition
for o in $OBJ; do nm $o | awk '$2 == "T" { print $3 }'; done | tr '\n' ' '; echo
sh $D/conf.sh $T/h264ib $D/../../build/h264conf/x "$@"
