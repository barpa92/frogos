#!/bin/sh
# prova.sh DEC file.h264...: confronta un decodificatore H.264 (DEC in.h264 out.yuv, I420 ritagliato
# nell'ordine di uscita) con ffmpeg, fotogramma per fotogramma.
DEC=$1; shift
T=${TMPDIR:-/tmp}/h264prova.$$
for f in "$@"; do
    ffmpeg -v error -y -i "$f" -f rawvideo -pix_fmt yuv420p $T.ff 2>/dev/null || { echo "$f: ffmpeg fallisce"; continue; }
    rm -f $T.me; timeout 300 $DEC "$f" $T.me 2>$T.err
    if cmp -s $T.ff $T.me; then echo "$f: uguale ($(tail -1 $T.err))"
    else
        sz=$(ffprobe -v error -select_streams v -show_entries stream=width,height -of csv=p=0 "$f" | head -1)
        python3 - "$T.ff" "$T.me" "$sz" "$f" "$(tail -1 $T.err)" <<'PY'
import sys
a=open(sys.argv[1],'rb').read(); b=open(sys.argv[2],'rb').read()
w,h=map(int,sys.argv[3].split(',')[:2]); fs=w*h*3//2
na,nb=len(a)//fs,len(b)//fs
first=None
for i in range(min(na,nb)):
    if a[i*fs:(i+1)*fs]!=b[i*fs:(i+1)*fs]:
        fa=a[i*fs:(i+1)*fs]; fb=b[i*fs:(i+1)*fs]
        k=next(j for j in range(fs) if fa[j]!=fb[j])
        pl='Y' if k<w*h else 'U' if k<w*h*5//4 else 'V'
        if pl=='Y': pos=(k%w,k//w)
        else: kk=(k-w*h)%(w*h//4); pos=(kk%(w//2),kk//(w//2))
        first=(i,pl,pos); break
print("%s: DIVERSO (ffmpeg %d, noi %d fotogrammi; primo diverso %s) %s"%(sys.argv[4],na,nb,first,sys.argv[5]))
PY
    fi
done
rm -f $T.ff $T.me $T.err
