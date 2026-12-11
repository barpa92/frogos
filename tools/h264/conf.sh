#!/bin/sh
# conf.sh DEC DIR [NOME...]: prova DEC (DEC in.h264 out.yuv) sui flussi di conformita' JVT estratti in
# DIR/NOME/ (uno per cartella) contro lo YUV di riferimento del pacchetto (decodificatore JM).
DEC=$1; DIR=$2; shift 2
T=${TMPDIR:-/tmp}/h264conf.$$
if [ $# -eq 0 ]; then set -- $(ls $DIR); fi
for n in "$@"; do
    d=$DIR/$n
    f=$(find $d -type f \( -iname '*.264' -o -iname '*.26l' -o -iname '*.jsv' -o -iname '*.avc' -o -iname '*.h264' -o -iname '*.jvt' -o -iname '*.bit' \) | head -1)
    ys=$(find $d -type f \( -iname '*.yuv' -o -iname '*.qcif' -o -iname '*.cif' \) -printf '%s %p\n' | sort -rn | cut -d' ' -f2)
    y=$(echo "$ys" | head -1)
    [ -n "$f" ] && [ -n "$y" ] || { echo "$n: manca il flusso o lo YUV"; continue; }
    rm -f $T.me; timeout 600 $DEC "$f" $T.me 2>$T.err
    msg=$(sort $T.err | uniq -c | sort -rn | head -2 | tr -s ' \n' ' ')
    ok=; for c in $ys; do cmp -s "$c" $T.me && ok=1; done
    if [ -n "$ok" ]; then echo "$n: uguale ($msg)"
    else
        python3 - "$y" "$T.me" "$n" "$msg" <<'PY'
import sys
a=open(sys.argv[1],'rb').read(); b=open(sys.argv[2],'rb').read()
n=next((i for i in range(min(len(a),len(b))) if a[i]!=b[i]), min(len(a),len(b)))
print("%s: DIVERSO (rif %d byte, noi %d, primo byte diverso %d) %s"%(sys.argv[3],len(a),len(b),n,sys.argv[4]))
PY
    fi
done
rm -f $T.me $T.err
