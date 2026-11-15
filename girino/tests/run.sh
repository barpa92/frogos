#!/bin/sh
# Confronta l'output di Girino con quello di node su tutti i test JavaScript (t1..t10)
# uso: sh girino/tests/run.sh [percorso-di-girino] [percorso-di-node]
G=${1:-build/rootfs/bin/girino}; NODE=${2:-node}; bad=0
for f in girino/tests/t*.js; do
  case $f in *t9.js) continue;; esac          # t9 usa i timer: prova con --run
  if "$G" --js "$f" > /tmp/g.out 2>&1 && TZ=UTC $NODE "$f" > /tmp/n.out 2>&1 && cmp -s /tmp/g.out /tmp/n.out; then echo "ok   $f"; else echo "DIFF $f"; bad=1; fi
done
for f in girino/tests/dom*.html; do           # DOM: righe "dom:" contro il risultato atteso
  if GIRINO_FONT=girino/tests/font.bin timeout 30 "$G" --run "$PWD/$f" 800 2>&1 | grep '^dom:' | cmp -s - "${f%.html}.txt"; then echo "ok   $f"; else echo "DIFF $f"; bad=1; fi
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
exit $bad
