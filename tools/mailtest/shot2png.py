#!/usr/bin/env python3
"""Converte l'uscita di `libellula --shot` (o `girino --shot`) in PNG.
Formato: larghezza e altezza (due dword little-endian), poi i pixel BGRA."""
import struct, sys
from PIL import Image

def converti(src, dst):
    data = open(src, 'rb').read()
    w, h = struct.unpack('<II', data[:8])
    img = Image.frombuffer('RGBA', (w, h), data[8:8 + w * h * 4], 'raw', 'BGRA', 0, 1)
    img.convert('RGB').save(dst)

if __name__ == '__main__':
    if len(sys.argv) != 3:
        sys.exit("uso: shot2png.py SCHERMATA.raw USCITA.png")
    converti(sys.argv[1], sys.argv[2])
