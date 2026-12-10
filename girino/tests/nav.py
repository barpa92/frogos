# Due pagine di fila nella stessa scheda (girino --tab): la seconda deve avere un DOM intero.
# Uso: python3 girino/tests/nav.py build/girino/girino
import os, socket, subprocess, sys, time
d = os.path.dirname(os.path.abspath(__file__))
fd = os.memfd_create('tab'); os.ftruncate(fd, 196608 + 2 * 1920 * 1232 * 4)
a, b = socket.socketpair()
r, w = os.pipe()
g = os.path.abspath(sys.argv[1])
pid = os.fork()
if pid == 0:
    s2, f2, e2 = (os.dup(x) for x in (b.fileno(), fd, w))
    os.dup2(e2, 1); os.dup2(e2, 2); os.dup2(s2, 3); os.dup2(f2, 4)
    os.execve(g, ['girino', '--tab', 'file://' + d + '/nav/a.html', '800', '500', '0'],
              dict(os.environ, GIRINO_FONT=d + '/font.bin'))
os.close(w); b.close()
time.sleep(2)
os.kill(pid, 9); os.waitpid(pid, 0)
out = os.read(r, 65536).decode()
ok = out == 'seconda pagina: true true x\n'
print('ok   nav.py' if ok else 'DIFF nav.py: ' + out)
sys.exit(not ok)
