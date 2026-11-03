#!/bin/sh
# Crea il disco di prova: ext2 (blocchi da 1 KiB, 4 MiB) da disk/, piu' un
# file binario pseudo-casuale da 300 KiB e un link simbolico, in 8 MiB totali.
set -e
out=$1
root=build/diskroot
rm -rf "$root" && mkdir -p "$root" && cp -r disk/. "$root"/
python3 -c "import random; random.seed(42); open('$root/dati.bin','wb').write(bytes(random.getrandbits(8) for _ in range(300*1024)))"
ln -sfn documenti/appunti.txt "$root/collegamento"
rm -f "$out"
mke2fs -q -t ext2 -b 1024 -L frogdisk -d "$root" "$out" 4096
truncate -s 8M "$out"
