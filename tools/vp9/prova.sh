#!/bin/sh
# prova.sh DEC file.ivf...: confronta un decodificatore VP9 (che scrive I420 dei fotogrammi
# mostrati: DEC in.ivf out.yuv) con ffmpeg, fotogramma per fotogramma.
DEC=$1; shift
T=${TMPDIR:-/tmp}/vp9prova.$$
for f in "$@"; do
    ffmpeg -v error -y -i "$f" -f rawvideo -pix_fmt yuv420p $T.ff || exit 1
    rm -f $T.me; $DEC "$f" $T.me 2>/dev/null
    if cmp -s $T.ff $T.me; then echo "$f: uguale"; else echo "$f: DIVERSO"; fi
done
rm -f $T.ff $T.me
