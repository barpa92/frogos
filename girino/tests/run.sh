#!/bin/sh
# Confronta l'output di Girino con quello di node su tutti i test JavaScript (t1..t10)
# uso: sh girino/tests/run.sh [percorso-di-girino] [percorso-di-node]
G=${1:-build/rootfs/bin/girino}; NODE=${2:-node}; bad=0
for f in girino/tests/t*.js; do
  case $f in *t9.js) continue;; esac          # t9 usa i timer: prova con --run
  if "$G" --js "$f" > /tmp/g.out 2>&1 && $NODE "$f" > /tmp/n.out 2>&1 && cmp -s /tmp/g.out /tmp/n.out; then echo "ok   $f"; else echo "DIFF $f"; bad=1; fi
done
exit $bad
