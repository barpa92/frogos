# Rete in sottofondo (bg.asm) in una scheda vera, con un server locale lento: timer che girano durante fetch,
# richieste in parallelo, eventi delle immagini, script dinamici in ordine, serventi che spariscono con la scheda.
# Uso: python3 girino/tests/bg.py build/girino/girino
import sys; sys.path.pop(0)       # qui accanto c'e' un altro http.py
import http.server, os, socket, struct, subprocess, threading, time, zlib
d = os.path.dirname(os.path.abspath(__file__))

def png(w, h):
    def c(t, b): return struct.pack('>I', len(b)) + t + b + struct.pack('>I', zlib.crc32(t + b))
    return b'\x89PNG\r\n\x1a\n' + c(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) + \
        c(b'IDAT', zlib.compress((b'\0' + b'\xff\0\0' * w) * h)) + c(b'IEND', b'')

PAGE = b'''<img id=a src="/i.png?1"><img id=b src="/manca.png" alt=x><script>
var a = document.getElementById('a'), b = document.getElementById('b'), n = 0, t0 = Date.now(), left = 8, out = {};
setInterval(function () { n++; }, 10);
function end(k, v) { out[k] = v; if (--left) return; for (var i of Object.keys(out).sort()) console.log(i + ' ' + out[i]); console.log('fine'); }
a.onload = function () { end('img', a.complete + ' ' + a.naturalWidth + 'x' + a.naturalHeight); };
b.onerror = function () { end('img-errore', b.complete + ' ' + b.naturalWidth); };
var i = new Image(); i.onload = function () { end('new-Image', i.naturalWidth); }; i.src = '/i.png?2';
Promise.all([1, 2, 3].map(function (k) { return fetch('/lento?' + k, { method: 'POST', headers: { 'X-K': 'v' + k }, body: 'c' + k })
  .then(function (r) { return r.text().then(function (t) { return r.status + t + r.headers.get('x-r'); }); }); }))
  .then(function (l) { end('fetch', l.join() + ' insieme=' + (Date.now() - t0 < 1400) + ' timer=' + (n > 20)); });
var ac = new AbortController();
fetch('/lento?9', { signal: ac.signal }).catch(function (e) { end('abort', e.name); }); setTimeout(function () { ac.abort(); }, 50);
fetch('http://127.0.0.1:1/').catch(function (e) { end('rifiutata', e.name); });
var x = new XMLHttpRequest(); x.open('GET', '/lento?x'); x.timeout = 100; x.ontimeout = function () { end('xhr-timeout', x.status); }; x.send();
window.seq = [];
['/lento.js', '/svelto.js'].forEach(function (u) { var s = document.createElement('script'); s.async = false; s.src = u;
  s.onload = function () { if (seq.length == 2 && u == '/svelto.js') end('script', seq.join()); }; document.head.appendChild(s); });
</script>'''

class H(http.server.BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    def log_message(self, *a): pass
    def r(self, code, body, ct):
        self.send_response(code); self.send_header('Content-Type', ct); self.send_header('X-R', 'r')
        self.send_header('Content-Length', str(len(body))); self.end_headers(); self.wfile.write(body)
    def do_GET(self):
        p = self.path
        if p == '/': self.r(200, PAGE, 'text/html')
        elif p.startswith('/i.png'): time.sleep(.2); self.r(200, png(30, 20), 'image/png')
        elif p.startswith('/lento.js'): time.sleep(.4); self.r(200, b'seq.push("lento")', 'text/javascript')
        elif p.startswith('/svelto.js'): self.r(200, b'seq.push("svelto")', 'text/javascript')
        elif p.startswith('/lento'): time.sleep(.6); self.r(200, b'ok', 'text/plain')
        else: self.r(404, b'', 'text/plain')
    def do_POST(self):
        b = self.rfile.read(int(self.headers['Content-Length'])); time.sleep(.6)
        self.r(201, b + self.headers['X-K'].encode(), 'text/plain')

s = http.server.ThreadingHTTPServer(('127.0.0.1', 0), H)
threading.Thread(target=s.serve_forever, daemon=True).start()
fd = os.memfd_create('tab'); os.ftruncate(fd, 196608 + 2 * 1920 * 1232 * 4)
a, b = socket.socketpair()
r, w = os.pipe()
p = subprocess.Popen(['sh', '-c', 'exec "$0" --tab "$1" 800 500 0 3<&%d 4<&%d' % (b.fileno(), fd), os.path.abspath(sys.argv[1]),
                      'http://127.0.0.1:%d/' % s.server_port], stdout=w, stderr=w, pass_fds=(b.fileno(), fd),
                     env=dict(os.environ, GIRINO_FONT=d + '/font.bin'))
os.close(w); b.close()
out = b''; t = time.time(); os.set_blocking(r, False)
while b'fine\n' not in out and time.time() - t < 8:
    try: out += os.read(r, 65536)
    except BlockingIOError: time.sleep(.02)
kids = open('/proc/%d/task/%d/children' % (p.pid, p.pid)).read().split()
p.kill(); p.wait(); time.sleep(1)
vivi = [k for k in kids if os.path.exists('/proc/' + k) and ') Z' not in open('/proc/' + k + '/stat').read()]
want = '''abort AbortError
fetch 201c1v1r,201c2v2r,201c3v3r insieme=true timer=true
img true 30x20
img-errore true 0
new-Image 30
rifiutata TypeError
script lento,svelto
xhr-timeout 0
fine
'''
ok = out.decode() == want and len(kids) == 6 and not vivi
print('ok   bg.py' if ok else 'DIFF bg.py: %s serventi %d, rimasti %d' % (out.decode(), len(kids), len(vivi)))
sys.exit(not ok)
