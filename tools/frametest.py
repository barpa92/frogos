# frametest.py: fa da padre a "girino --frame" (il processo di un <iframe>) senza finestra.
# Uso: python3 tools/frametest.py GIRINO URL REFERENTE L A SECONDI USCITA.png [x,y ...]
# Aspetta i fotogrammi per SECONDI (cliccando nei punti dati a meta' tempo) e salva l'ultimo.
import os, socket, struct, sys, time, mmap, select
from PIL import Image

g, url, ref, w, h, secs, out = sys.argv[1:8]
clicks = [tuple(map(int, c.split(','))) for c in sys.argv[8:]]
w, h, secs = int(w), int(h), float(secs)
TOOL_H, BUF = 32, 1920 * 1232 * 4
HDR = 196608                          # intestazione (FR_HDR in frame.inc)
SIZE = HDR + 2 * BUF
fd = os.memfd_create('frame'); os.ftruncate(fd, SIZE)
mem = mmap.mmap(fd, SIZE)
a, b = socket.socketpair()
pid = os.fork()
if pid == 0:
    s2, f2 = os.dup(b.fileno()), os.dup(fd)    # prima fuori dalla strada di 3 e 4
    os.dup2(s2, 3); os.dup2(f2, 4)
    os.execv(g, ['girino', '--frame', url, ref, str(w), str(h)])
b.close()
t0, n, clicked = time.time(), 0, False
while time.time() - t0 < secs:
    if clicks and not clicked and time.time() - t0 > secs / 2:
        for x, y in clicks:
            for m in ((1, x, y + TOOL_H, 0), (2, 1, 0, 0), (2, 0, 0, 0)):
                a.send(struct.pack('<4i', *m))
        clicked = True
    r, _, _ = select.select([a], [], [], 0.2)
    if r:
        d = a.recv(4096)
        if not d: break
        n += len(d) // 16
if os.environ.get('DUMP'):         # il figlio stampa la sua lista di disegno
    a.send(struct.pack('<4i', 9, 0, 0, 0)); time.sleep(1)
print("figlio", os.waitpid(pid, os.WNOHANG))
fw, fh, seq, front = struct.unpack_from('<4i', mem, 0)
print('fotogrammi', n, 'misure', fw, fh, 'contatore', seq)
if fw:
    o = HDR + (front & 1) * BUF        # il fotogramma pubblicato
    px = mem[o:o + fw * fh * 4]
    im = Image.frombuffer('RGBA', (fw, fh), px, 'raw', 'BGRA', 0, 1).convert('RGB')
    im.crop((0, TOOL_H, fw, fh)).save(out)
try: os.kill(pid, 9); os.waitpid(pid, 0)
except OSError: pass
