# eco.py: server di prova per fetch/XHR (girino/tests/fetch1.html): rimanda metodo, intestazioni e corpo,
# fa redirect 303/307, risponde 404 su /manca e byte 0..255 su /bin. Uso: python3 tools/eco.py
import http.server, json, sys
class H(http.server.BaseHTTPRequestHandler):
    def _go(self):
        n = int(self.headers.get('Content-Length') or 0); body = self.rfile.read(n)
        if self.path.startswith('/r303'): self.send_response(303); self.send_header('Location','/eco'); self.send_header('Content-Length','0'); self.end_headers(); return
        if self.path.startswith('/r307'): self.send_response(307); self.send_header('Location','/eco'); self.send_header('Content-Length','0'); self.end_headers(); return
        if self.path.startswith('/bin'):
            d = bytes(range(256))*3; self.send_response(200); self.send_header('Content-Type','application/octet-stream'); self.send_header('Content-Length',str(len(d))); self.end_headers(); self.wfile.write(d); return
        if self.path.startswith('/ref'):    # pagina che prova il Referer (stessa origine, altra origine) e document.referrer
            d = (b"<script>var o=function(u){return fetch(u).then(function(r){return r.json()}).then(function(j){return j.r})};"
                 b"Promise.all([o('/eco?a#f'),o('http://localhost:'+location.port+'/eco')]).then(function(v){console.log('dom:ref',JSON.stringify(v),JSON.stringify(document.referrer))})</script>")
            self.send_response(200); self.send_header('Content-Type','text/html'); self.send_header('Content-Length',str(len(d))); self.end_headers(); self.wfile.write(d); return
        r = json.dumps({'r': self.headers.get('Referer'), 'm': self.command, 'p': self.path, 'ct': self.headers.get('Content-Type'), 'x': self.headers.get('X-Prova'), 'n': n, 'b': body.decode('latin1')}).encode()
        self.send_response(404 if self.path.startswith('/manca') else 200)
        self.send_header('Content-Type','application/json'); self.send_header('X-Server','eco'); self.send_header('Content-Length',str(len(r))); self.end_headers(); self.wfile.write(r)
    do_GET = do_POST = do_PUT = _go
    def log_message(self, *a): pass
http.server.HTTPServer(("127.0.0.1", int(sys.argv[1]) if len(sys.argv) > 1 else 8001), H).serve_forever()
