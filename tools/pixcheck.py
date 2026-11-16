# pixcheck.py: legge l'uscita di "girino --shot" (larghezza, altezza, pixel BGRA) da stdin e controlla
# il colore di alcuni punti. Uso: girino --shot pagina.html 300 | python3 tools/pixcheck.py x,y,rrggbb ...
# (y conta dall'alto della finestra, barra compresa). Esce con 1 e scrive le differenze se non tornano.
import sys, struct
d = sys.stdin.buffer.read()
w, h = struct.unpack('<2i', d[:8])
bad = 0
for a in sys.argv[1:]:
    x, y, c = a.split(',')
    o = 8 + (int(y) * w + int(x)) * 4
    got = '%02x%02x%02x' % (d[o + 2], d[o + 1], d[o])
    if got != c.lower(): print('punto', x, y, 'atteso', c, 'trovato', got); bad = 1
sys.exit(bad)
