#!/bin/sh
# Disco di sistema con Alpine Linux (make run-alpine): il "minirootfs"
# ufficiale, preso dal repository git di Alpine, piu' i pochi file di alpine/
# (inittab e script di avvio). ext2 da 96 MiB a blocchi da 4 KiB.
set -e
out=$1
ver=${ALPINE_BRANCH:-v3.22}
dl=build/alpine-dl
root=build/alpine-root
if ! ls $dl/x86_64/alpine-minirootfs-*.tar.gz >/dev/null 2>&1; then
    rm -rf $dl
    git clone -q --depth 1 -b $ver https://github.com/alpinelinux/docker-alpine $dl
fi
rm -rf "$root" && mkdir -p "$root"
tar -xzf $dl/x86_64/alpine-minirootfs-*.tar.gz -C "$root"
cp -a alpine/. "$root"/
[ -d build/alpine-extra ] && cp -a build/alpine-extra/. "$root"/
mkdir -p "$root/usr/local/bin"           # i programmi di Frog (stagno: tasto Super, da inittab)
for p in stagno frogterm girino; do cp build/rootfs/bin/$p "$root/usr/local/bin/"; done
ln -sf stagno "$root/usr/local/bin/ninfea"   # l'editor di testo e' stagno con un altro nome
ln -sf stagno "$root/usr/local/bin/bottega"  # i programmi di Alpine da installare
rm -f "$out"
mke2fs -q -t ext2 -b 4096 -L alpine -d "$root" "$out" 96M
