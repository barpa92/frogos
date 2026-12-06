#!/usr/bin/env python3
"""Prova del decodificatore Brotli (brotli.asm) contro quello di node (zlib.brotliCompressSync):
qualita' 0-11, finestre 10-24, modi testo/generico, dati casuali, testo, HTML, ripetizioni, vuoti;
poi dati alterati (niente crash). uso: python3 girino/tests/brotli.py"""
import os, random, subprocess, sys, tempfile
G = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
T = tempfile.mkdtemp()
subprocess.check_call(["nasm", "-f", "elf64", "-I", G + "/", f"{G}/brotli.asm", "-o", f"{T}/br.o"])
subprocess.check_call(["nasm", "-f", "elf64", f"{G}/tests/brtest.asm", "-o", f"{T}/bt.o"])
subprocess.check_call(["ld", "-o", f"{T}/bt", f"{T}/bt.o", f"{T}/br.o"])
r = random.Random(3)
words = open(os.path.join(G, "prelude.js"), "rb").read() + open(os.path.join(G, "..", "README.md"), "rb").read()
html = b"".join(b"<div class=\"art%d\"><a href=\"/notizie/%d\">Titolo della notizia numero %d</a><p>%s</p></div>\n" %
                (i % 7, i, i, words[i * 50:i * 50 + 120]) for i in range(2000))
casi = []
for n in (0, 1, 5, 100, 4000, 70000, 300000):
    casi.append(("casuale%d" % n, os.urandom(n)))
    casi.append(("testo%d" % n, words[:n]))
    casi.append(("lettere%d" % n, bytes(r.choice(b"abcdefgh  \n") for _ in range(n))))
casi += [("html", html), ("zeri", bytes(1 << 20)), ("misto", html[:50000] + os.urandom(30000) + html[50000:200000]),
         ("utf8", ("città perché così òèàù – “virgolette” €" * 3000).encode()), ("binario", bytes(range(256)) * 400)]
js = ("const z=require('zlib');const d=require('fs').readFileSync(0);const [q,w,m]=process.argv.slice(1).map(Number);"
      "process.stdout.write(z.brotliCompressSync(d,{params:{[z.constants.BROTLI_PARAM_QUALITY]:q,[z.constants.BROTLI_PARAM_LGWIN]:w,"
      "[z.constants.BROTLI_PARAM_MODE]:m,[z.constants.BROTLI_PARAM_SIZE_HINT]:d.length}}))")
ok = bad = 0
comp = []
for nome, d in casi:
    for q, w, m in ((0, 22, 0), (1, 16, 0), (2, 18, 1), (4, 20, 1), (5, 10, 0), (6, 22, 1), (9, 24, 2), (11, 22, 1), (11, 16, 0), (11, 24, 0)):
        if len(d) > 100000 and q == 11 and w != 22: continue
        z = subprocess.run(["node", "-e", js, str(q), str(w), str(m)], input=d, capture_output=True).stdout
        comp.append(z)
        p = subprocess.run([f"{T}/bt"], input=z, capture_output=True)
        if p.returncode == 0 and p.stdout == d: ok += 1
        else:
            bad += 1
            print("  KO %s q=%d w=%d m=%d: rc=%d, %d byte invece di %d" % (nome, q, w, m, p.returncode, len(p.stdout), len(d)))
print(f"brotli: {ok} ok, {bad} errati")
crash = 0
for z in r.sample(comp, 60):                   # alterati: errore o dati qualunque, mai un crash
    for _ in range(10):
        b = bytearray(z)
        for _ in range(r.randint(1, 4)):
            if b: b[r.randrange(len(b))] = r.randrange(256)
        p = subprocess.run([f"{T}/bt"], input=bytes(b[:r.randint(0, len(b))] if r.random() < 0.3 else b), capture_output=True)
        crash += p.returncode not in (0, 3)
print(f"brotli alterati: {crash} crash su 600")
sys.exit(1 if bad or crash else 0)
