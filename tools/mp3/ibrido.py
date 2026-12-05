#!/usr/bin/env python3
"""Riferimento "ibrido": minimp3 con alcune funzioni prese da girino/mp3.asm.

  python3 tools/mp3/ibrido.py L3_imdct_short L3_reorder > /tmp/ibr.h
  (poi mp3cmp.c compilato con -DIBRIDO='"/tmp/ibr.h"' al posto di minimp3.h)
Le funzioni nominate restano nel C col suffisso _c; le chiamate vanno all'assembly.
"""
import os, re, sys
D = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(D, "minimp3.h")).read()
protos = []
for name in sys.argv[1:]:
    m = re.search(r"static ((?:const )?\w+\s*\*?)\s*" + name + r"\(([^)]*)\)\s*\n\{", src)
    if not m: sys.exit("non trovo " + name)
    protos.append("%s %s(%s);" % (m.group(1), name, m.group(2)))
    src = src[:m.start()] + src[m.start():m.end()].replace(name + "(", name + "_c(", 1) + src[m.end():]
# i prototipi subito dopo le strutture (prima della prima funzione)
k = src.index("static void bs_init")
src = src[:k] + "\n".join(protos) + "\n" + src[k:]
print(src)
