#!/usr/bin/env python3
# ufontgen.py: genera girino/ufont.inc, i glifi 8x16 che mancano al font CP437 del kernel
# (Latino esteso, greco, cirillico, punteggiatura, valute...). Fonte: LatGrkCyr-8x16 del pacchetto
# kbd (pubblico dominio, vedi README.LatGrkCyr), piu' qualche simbolo disegnato qui e il riquadro
# vuoto ("tofu") per tutto il resto (emoji, CJK...). Uso: python3 tools/ufontgen.py [font.psfu.gz]
import gzip, re, struct, sys, os

def load_psf(path):
    d = gzip.open(path).read()
    if d[:2] == b'\x36\x04':                       # PSF1
        mode, h = d[2], d[3]; n = 512 if mode & 1 else 256
        gl = [d[4 + i * h:4 + (i + 1) * h] for i in range(n)]
        tab = d[4 + n * h:]; um = {}; i = 0; g = 0
        while g < n and i + 1 < len(tab):
            u = struct.unpack('<H', tab[i:i + 2])[0]; i += 2
            if u == 0xFFFF: g += 1
            elif u != 0xFFFE: um.setdefault(u, g)
        return gl, um
    raise SystemExit('font PSF2 non gestito')

def pic(rows):                                     # 16 righe di '#'/'.' -> 16 byte
    return bytes(int(r.replace('#', '1').replace('.', '0'), 2) for r in rows)

E = ['........'] * 16
HAND = {
    0x2713: pic(E[:5] + ['.......#', '......##', '#....##.', '##..##..', '.####...', '..##....'] + E[:5]),  # ✓
    0x2715: pic(E[:4] + ['##....##', '.##..##.', '..####..', '...##...', '..####..', '.##..##.', '##....##'] + E[:5]),  # ✕
    0x25B6: pic(E[:3] + ['##......', '####....', '######..', '########', '######..', '####....', '##......'] + E[:6]),  # ▶
    0x25C0: pic(E[:3] + ['......##', '....####', '..######', '########', '..######', '....####', '......##'] + E[:6]),  # ◀
    0x2605: pic(E[:3] + ['...##...', '...##...', '########', '.######.', '..####..', '.##..##.', '##....##'] + E[:6]),  # ★
    0x2606: pic(E[:3] + ['...##...', '...##...', '###..###', '.#....#.', '..#..#..', '.#.##.#.', '##....##'] + E[:6]),  # ☆
    0x2764: pic(E[:4] + ['.##..##.', '########', '########', '.######.', '..####..', '...##...'] + E[:6]),  # ❤
    0x25CF: pic(E[:4] + ['..####..', '.######.', '########', '########', '.######.', '..####..'] + E[:6]),  # ●
}
ALIAS = {0x2716: 0x2715, 0x2717: 0x2715, 0x2714: 0x2713, 0x2B50: 0x2605, 0x25B8: 0x25B6, 0x25C2: 0x25C0,
         0x2665: 0x2764, 0x2B24: 0x25CF, 0x2219: 0x2022, 0x2044: 0x2F, 0x2215: 0x2F, 0x2010: 0x2D, 0x2011: 0x2D}
TOFU = pic(['........', '........', '.######.', '.#....#.', '.#....#.', '.#....#.', '.#....#.', '.#....#.',
            '.#....#.', '.#....#.', '.#....#.', '.######.', '........', '........', '........', '........'])

here = os.path.dirname(os.path.abspath(__file__))
src = sys.argv[1] if len(sys.argv) > 1 else '/usr/lib/kbd/consolefonts/LatGrkCyr-8x16.psfu.gz'
gl, um = load_psf(src)
umap = open(os.path.join(here, '../girino/umap.inc')).read()
known = set(int(x, 16) for x in re.findall(r'0x([0-9A-Fa-f]+), 0x[0-9A-Fa-f]+', umap))  # gia' nel font CP437
cps = {}
for u, g in um.items():
    if u >= 0xA0 and u not in known and u <= 0xFFFF and not (0xE000 <= u < 0xF900):
        cps[u] = gl[g]
for u, b in HAND.items(): cps[u] = b
for u, t in ALIAS.items():
    if t in cps and u not in cps: cps[u] = cps[t]
keys = sorted(cps)
out = ['; generato da tools/ufontgen.py (glifi: LatGrkCyr-8x16 di kbd, pubblico dominio): non modificare',
       'UF_N equ %d                 ; glifi in piu\' (indici 256..), poi il riquadro vuoto' % len(keys),
       'uf_cp:']
for i in range(0, len(keys), 12):
    out.append('    dw ' + ', '.join('0x%X' % k for k in keys[i:i + 12]))
out.append('uf_glyph:')
for k in keys + [None]:
    b = cps[k] if k is not None else TOFU
    out.append('    db ' + ', '.join('0x%02X' % x for x in b) + ('  ; U+%04X' % k if k else '  ; riquadro'))
open(os.path.join(here, '../girino/ufont.inc'), 'w').write('\n'.join(out) + '\n')
print(len(keys), 'glifi')
