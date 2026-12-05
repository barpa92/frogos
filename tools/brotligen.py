#!/usr/bin/env python3
"""Genera i dati di Brotli per girino dall'RFC 7932 (testo): girino/brotlidict.bin (dizionario statico,
122784 byte, appendice A) e girino/brotlitab.inc (le 121 trasformazioni, appendice B). Controlla i CRC-32
dati dall'RFC.   uso: python3 tools/brotligen.py rfc7932.txt   (https://www.rfc-editor.org/rfc/rfc7932.txt)"""
import os, re, sys, zlib, ast
t = open(sys.argv[1]).read().splitlines()
G = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "girino")
a = next(i for i, l in enumerate(t) if l.startswith("Appendix A.  Static Dictionary Data"))
hx = []
for l in t[a:]:
    if l.startswith("Appendix B."): break
    s = l.strip()
    if re.fullmatch(r"[0-9a-f]{2,64}", s) and len(s) % 2 == 0: hx.append(s)
d = bytes.fromhex("".join(hx))
assert len(d) == 122784 and zlib.crc32(d) == 0x5136cb04, (len(d), hex(zlib.crc32(d)))
open(os.path.join(G, "brotlidict.bin"), "wb").write(d)
b = next(i for i, l in enumerate(t) if l.startswith("Appendix B.  List of Word Transformations"))
names = {"Identity": 0, "FermentFirst": 1, "FermentAll": 2}
names.update({"OmitFirst%d" % k: 2 + k for k in range(1, 10)})
names.update({"OmitLast%d" % k: 11 + k for k in range(1, 10)})
tr = {}
for l in t[b:]:
    if l.startswith("Appendix C."): break
    m = re.fullmatch(r'\s*(\d+)\s+("(?:[^"\\]|\\.)*")\s+(\w+)\s+("(?:[^"\\]|\\.)*")\s*', l)
    if m:
        cv = lambda s: ast.literal_eval("b" + s)
        tr[int(m.group(1))] = (cv(m.group(2)), names[m.group(3)], cv(m.group(4)))
assert sorted(tr) == list(range(121))
seq = b"".join(p + b"\0" + bytes([k]) + s + b"\0" for p, k, s in (tr[i] for i in range(121)))
assert len(seq) == 648 and zlib.crc32(seq) == 0x3d965f81, (len(seq), hex(zlib.crc32(seq)))
with open(os.path.join(G, "brotlitab.inc"), "w") as f:
    f.write("; generato da tools/brotligen.py dall'RFC 7932, appendice B: per ogni trasformazione\n")
    f.write("; prefisso, 0, tipo (0 Identity, 1 FermentFirst, 2 FermentAll, 3-11 OmitFirst1-9, 12-20 OmitLast1-9), suffisso, 0\n")
    f.write("br_tr_data:\n")
    offs = []
    for i in range(121):
        offs.append(sum(len(x[0]) + len(x[2]) + 3 for x in (tr[j] for j in range(i))))
        p, k, s = tr[i]
        f.write("    db " + ", ".join(str(c) for c in p + b"\0" + bytes([k]) + s + b"\0") + "\n")
    f.write("br_tr_off:\n")
    for i in range(0, 121, 16):
        f.write("    dw " + ", ".join(str(o) for o in offs[i:i + 16]) + "\n")
print("dizionario e trasformazioni: CRC giusti")
