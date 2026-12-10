#!/bin/sh
# Confronta l'output di Girino con quello di node su tutti i test JavaScript (t1..t10)
# uso: sh girino/tests/run.sh [percorso-di-girino] [percorso-di-node]
G=${1:-build/rootfs/bin/girino}; NODE=${2:-node}; bad=0; T=$(mktemp -d)
for f in girino/tests/t*.js; do
  case $f in *t9.js) continue;; esac          # t9 usa i timer: prova con --run
  if "$G" --js "$f" > $T/g.out 2>&1 && TZ=UTC $NODE "$f" > $T/n.out 2>&1 && cmp -s $T/g.out $T/n.out; then echo "ok   $f"; else echo "DIFF $f"; bad=1; fi
done
for f in girino/tests/dom*.html; do           # DOM: righe "dom:" contro il risultato atteso (<!-- ms=N -->: durata)
  if GIRINO_FONT=girino/tests/font.bin timeout 30 "$G" --run "$PWD/$f" 800 $(sed -n 's/.*<!-- ms=\([0-9]*\) -->.*/\1/p' "$f") 2>&1 | grep '^dom:' | cmp -s - "${f%.html}.txt"; then echo "ok   $f"; else echo "DIFF $f"; bad=1; fi
done
for f in girino/tests/media*.html; do         # CSS: colore e testo di ogni riga contro il risultato atteso
  if GIRINO_FONT=girino/tests/font.bin timeout 30 "$G" --run "$f" 800 2>&1 | sed -n 's/^TESTO [0-9]* [0-9]* [0-9]* [0-9]* \(#[0-9a-f]*\) [0-9]* /\1 /p' | cmp -s - "${f%.html}.txt"; then echo "ok   $f"; else echo "DIFF $f"; bad=1; fi
done
for f in girino/tests/pos*.html; do           # impaginazione: tutta l'uscita contro il risultato atteso
  if GIRINO_FONT=girino/tests/font.bin timeout 30 "$G" --run "$PWD/$f" 800 2>&1 | cmp -s - "${f%.html}.txt"; then echo "ok   $f"; else echo "DIFF $f"; bad=1; fi
done
for f in girino/tests/vp9*.ivf; do            # video VP9: fotogrammi I420 identici a ffmpeg
  h=$("$G" --vp8 "$f" | sha256sum | cut -c1-64)
  if grep -q "^$h  ${f##*/}$" girino/tests/vp9.sha; then echo "ok   $f"; else echo "DIFF $f"; bad=1; fi
done
for f in girino/tests/vp8*.ivf; do            # video VP8: fotogrammi I420 identici a dixie (RFC 6386)
  h=$("$G" --vp8 "$f" | sha256sum | cut -c1-64)
  if grep -q "^$h  ${f##*/}$" girino/tests/vp8.sha; then echo "ok   $f"; else echo "DIFF $f"; bad=1; fi
done
for f in girino/tests/opus*.webm; do           # audio Opus: PCM uguale a quello verificato (99% identico a libopus)
  h=$("$G" --opus "$f" | sha256sum | cut -c1-64)
  if grep -q "^$h  ${f##*/}$" girino/tests/opus.sha; then echo "ok   $f"; else echo "DIFF $f"; bad=1; fi
done
# controlli a pixel (tools/pixcheck.py): background-image (sprite giallo, cover rosso sopra e verde sotto),
# trasparenza rgba sul rosso
pix() { f=$1; shift; if GIRINO_FONT=girino/tests/font.bin timeout 30 "$G" --shot "$PWD/$f" 300 | python3 tools/pixcheck.py "$@"; then echo "ok   $f (pixel)"; else echo "DIFF $f (pixel)"; bad=1; fi; }
pix girino/tests/pos6.html 20,177,ffff00 20,42,ff0000 20,67,00a000
pix girino/tests/pos9.html 50,60,80007f 50,80,660000 50,100,7f8000 50,120,ff0000 50,140,000000
# opacity tra 0 e 1: velo nero a .6 sopra il bianco
pix girino/tests/dom18.html 5,45,666666 200,50,666666
# SVG in linea: rect (attributo e CSS), circle currentColor, contorni di line e path ereditati
pix girino/tests/svg1.html 30,65,ff0000 30,40,0000ff 10,62,008000 5,92,ffff00 20,80,ff00ff 60,50,ffffff
# overflow ritaglia anche in orizzontale (non gli absolute di un contenitore piu' in alto); maschera SVG vuota
pix girino/tests/clip1.html 99,52,ff0000 101,52,ffffff 50,71,ff0000 140,82,00ff00 19,102,ffffff 21,102,0000ff 119,102,0000ff 121,102,ffffff 10,137,ffffff 10,162,00ffff
# due pagine di fila nella stessa scheda
python3 girino/tests/nav.py "$G" || bad=1
# fetch, immagini e script in sottofondo, con un server lento
python3 girino/tests/bg.py "$G" || bad=1
exit $bad
