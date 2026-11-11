#!/bin/sh
# Copia in una cartella alcuni programmi del PC (glibc, dinamici) con tutte le
# librerie che ldd elenca, agli stessi percorsi: servono a provare che Frog
# esegue i binari di Debian/Ubuntu cosi' come sono.
#   addhost.sh CARTELLA programma...
set -e
dst=$1; shift
for prog in "$@"; do
    if [ -f "$prog" ]; then p=$prog; else p=$(command -v "$prog") || continue; fi
    p=$(readlink -f "$p")
    mkdir -p "$dst/opt/host/bin"
    cp -L "$p" "$dst/opt/host/bin/$(basename "$prog")"
    ldd "$p" 2>/dev/null | grep -o '/[^ ]*' | while read -r lib; do
        mkdir -p "$dst$(dirname "$lib")"
        cp -L "$lib" "$dst$lib"
    done
done
