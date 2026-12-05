#!/bin/sh
# Disco di prova per ALSA (make alsatest): il minirootfs di Alpine, come
# tools/mkalpine.sh, piu' alsa-lib e alsa-utils (aplay, speaker-test, amixer)
# dai pacchetti ufficiali di Alpine, nessun /etc/asound.conf (alsa-lib deve
# trovare la scheda da solo) e un WAV di prova. ext2 da 64 MiB.
set -e
out=$1
ver=${ALPINE_BRANCH:-v3.22}
dl=build/alpine-dl
pk=build/alsa-dl
root=build/alsatest-root
if ! ls $dl/x86_64/alpine-minirootfs-*.tar.gz >/dev/null 2>&1; then
    rm -rf $dl
    git clone -q --depth 1 -b $ver https://github.com/alpinelinux/docker-alpine $dl
fi
mkdir -p $pk
for p in alsa-lib-1.2.14-r0 alsa-utils-1.2.14-r0; do
    [ -f $pk/$p.apk ] || curl -sSfL -o $pk/$p.apk https://dl-cdn.alpinelinux.org/alpine/$ver/main/x86_64/$p.apk
done
rm -rf "$root" && mkdir -p "$root"
tar -xzf $dl/x86_64/alpine-minirootfs-*.tar.gz -C "$root"
cp -a alpine/. "$root"/
for p in $pk/*.apk; do tar -xzf $p -C "$root" 2>/dev/null || true; done
rm -f "$root"/.PKGINFO "$root"/.SIGN.* "$root"/.post-* "$root"/.pre-* "$root"/.trigger
# 1 s di La a 440 Hz, 44100 Hz stereo 16 bit
python3 -c '
import math, struct, sys
n = 44100
d = b"".join(struct.pack("<hh", int(8000*math.sin(2*math.pi*440*i/44100)), int(8000*math.sin(2*math.pi*660*i/44100))) for i in range(n))
h = b"RIFF" + struct.pack("<I", 36 + len(d)) + b"WAVEfmt " + struct.pack("<IHHIIHH", 16, 1, 2, 44100, 176400, 4, 16) + b"data" + struct.pack("<I", len(d))
sys.stdout.buffer.write(h + d)' > "$root/root/la.wav"
rm -f "$out"
mke2fs -q -t ext2 -b 4096 -L alsatest -d "$root" "$out" 64M
