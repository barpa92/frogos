#!/usr/bin/env python3
"""Prova di inflate (image.asm) contro zlib: livelli, strategie (fissa, dinamica, solo Huffman, RLE), blocchi stored."""
import os, random, subprocess, sys, tempfile, zlib
G = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
T = tempfile.mkdtemp()
for src, obj in (("image.asm", "image.o"), ("jpeg.asm", "jpeg.o"), ("tests/inftest.asm", "it.o"), ("tests/inftest_stub.asm", "stub.o")):
    subprocess.check_call(["nasm", "-f", "elf64", "-I", G, f"{G}/{src}", "-o", f"{T}/{obj}"])
subprocess.check_call(["ld", "-o", f"{T}/it", f"{T}/it.o", f"{T}/image.o", f"{T}/jpeg.o", f"{T}/stub.o"])
r = random.Random(1); ok = bad = 0
for n in (0, 1, 10, 100, 1000, 70000, 300000):
    for kind in ("rand", "text", "zeros"):
        d = os.urandom(n) if kind == "rand" else (b"\0" * n if kind == "zeros" else bytes(r.choice(b"abcdefgh  ") for _ in range(n)))
        for lvl in (0, 1, 6, 9):
            for strat in (zlib.Z_DEFAULT_STRATEGY, zlib.Z_FIXED, zlib.Z_HUFFMAN_ONLY, zlib.Z_RLE):
                c = zlib.compressobj(lvl, zlib.DEFLATED, -15, 9, strat); z = c.compress(d) + c.flush()
                p = subprocess.run([f"{T}/it"], input=z, capture_output=True)
                if p.returncode == 0 and p.stdout == d: ok += 1
                else: bad += 1
print(f"inflate: {ok} ok, {bad} errati")
sys.exit(1 if bad else 0)
