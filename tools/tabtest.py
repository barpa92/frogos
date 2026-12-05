# tabtest.py: fa da finestra (padre) a una scheda "girino --tab" senza Wayland, sul PC.
# Uso: python3 tools/tabtest.py GIRINO URL L A USCITA.png PASSO [PASSO ...]
# PASSI: wait:S  click:X,Y[,b]  move:X,Y  key:CODICE[,MOD]  wheel:N  paste:TESTO  shot:file.png  stato
# (coordinate della scheda: la barra e' in 0..32). Stampa i messaggi ricevuti (tipo, dati) e lo stato.
import os, socket, struct, sys, time, mmap, select
from PIL import Image
g, url, w, h, out = sys.argv[1:6]
steps = sys.argv[6:]
w, h = int(w), int(h)
BUF = 1920 * 1232 * 4; HDR = 196608; SIZE = HDR + 2 * BUF
fd = os.memfd_create('tab'); os.ftruncate(fd, SIZE)
mem = mmap.mmap(fd, SIZE)
a, b = socket.socketpair()
env = dict(os.environ)
pid = os.fork()
if pid == 0:
    s2, f2 = os.dup(b.fileno()), os.dup(fd)
    os.dup2(s2, 3); os.dup2(f2, 4)
    args = ['girino', '--tab', url, str(w), str(h), os.environ.get('MODO', '0')]
    if os.environ.get('GDB'): os.execvp('gdb', ['gdb', '-q', '-batch', '-ex', 'run', '-ex', 'bt', '-ex', 'info registers', '--args', g] + args[1:])
    os.execve(g, args, env)
b.close()
NOMI = {1: 'FRAME', 2: 'STATE', 3: 'NEWTAB', 4: 'COPY', 5: 'CLOSE'}
def cs(o, n): return mem[o:o + n].split(b'\0')[0].decode('utf-8', 'replace')
def pump(t):
    end = time.time() + t
    while time.time() < end:
        r, _, _ = select.select([a], [], [], 0.05)
        if r:
            d = a.recv(4096)
            if not d: print('figlio finito'); return False
            for i in range(0, len(d) - 15, 16):
                m = struct.unpack_from('<4i', d, i)
                if m[0] != 1:
                    extra = ''
                    if m[0] == 3: extra = cs(HDR - HDR + 2368, 2048)
                    if m[0] == 4: extra = repr(mem[8192:8192 + m[1]].decode('utf-8', 'replace'))
                    print('msg', NOMI.get(m[0], m[0]), m[1:], extra)
    return True
def stato():
    fl, hn, fn, z = struct.unpack_from('<4i', mem, 16)
    print('stato: flags=%d indietro=%d avanti=%d zoom=%d titolo=%r url=%r' % (fl, hn, fn, z, cs(64, 256), cs(320, 2048)))
def shot(f):
    fw, fh, seq, front = struct.unpack_from('<4i', mem, 0)
    if not fw: print('nessun fotogramma'); return
    o = HDR + (front & 1) * BUF
    Image.frombuffer('RGBA', (fw, fh), mem[o:o + fw * fh * 4], 'raw', 'BGRA', 0, 1).convert('RGB').save(f)
def send(*m): a.send(struct.pack('<4i', *m))
pump(float(os.environ.get('ATTESA', '3')))
for s in steps:
    k, _, v = s.partition(':')
    if k == 'wait': pump(float(v))
    elif k == 'click':
        p = list(map(int, v.split(','))); bt = p[2] if len(p) > 2 else 0
        send(1, p[0], p[1], 0); send(2, 1, bt, 0); send(2, 0, bt, 0); pump(0.5)
    elif k == 'drag':
        p = list(map(int, v.split(',')))
        send(1, p[0], p[1], 0); send(2, 1, 0, 0); send(1, p[2], p[3], 0); send(2, 0, 0, 0); pump(0.5)
    elif k == 'move': p = list(map(int, v.split(','))); send(1, p[0], p[1], 0); pump(0.3)
    elif k == 'key':
        p = list(map(int, v.split(','))); mod = p[1] if len(p) > 1 else 0
        send(3, p[0], 1, mod); send(3, p[0], 0, mod); pump(0.3)
    elif k == 'wheel': send(5, int(v), 0, 0); pump(0.6)
    elif k == 'paste':
        t = v.encode(); mem[36864:36864 + len(t)] = t; send(6, len(t), 0, 0); pump(0.5)
    elif k == 'shot': shot(v)
    elif k == 'stato': stato()
stato(); shot(out)
try: os.kill(pid, 9); os.waitpid(pid, 0)
except OSError: pass
