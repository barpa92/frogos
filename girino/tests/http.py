#!/usr/bin/env python3
"""Prove HTTP di Girino contro un server locale con i casi limite visti su Internet.
uso: python3 girino/tests/http.py [percorso-di-girino]"""
import re, os, socket, subprocess, sys, threading, time, zlib, gzip

G = sys.argv[1] if len(sys.argv) > 1 else "build/girino/girino"
BODY = ("<html><body><p>rana " + "verde " * 3000 + "fine</p></body></html>").encode()
BR = subprocess.run(["node", "-e", "process.stdout.write(require('zlib').brotliCompressSync(require('fs').readFileSync(0)))"],
                    input=BODY, capture_output=True).stdout


def risposta(path, req=b""):
    """-> (intestazioni, corpo, chiudi): chiudi=False tiene aperta la connessione (keep-alive ostinato)"""
    h = ["HTTP/1.1 200 OK", "Content-Type: text/html"]
    if path == "/ck/set":                  # cookie: validi, rifiutati, scaduti, poi reindirizza all'eco
        cs = ["a=1; Path=/", "b=2; Max-Age=3600", "s=x; Secure", "d=4; Domain=127.0.0.1", "p=5; Path=/altro",
              "e=1; Expires=Thu, 01 Jan 1970 00:00:00 GMT", "f=6; expires=Wednesday, 21-Oct-37 07:28:00 GMT",
              "g=7; Domain=com", "h=8; HttpOnly", "__Host-x=1; Path=/", "m=0; Max-Age=0", "q=\"z y\"; SameSite=Lax"]
        return ["HTTP/1.1 302 Found", "Location: /ck/eco", "Content-Length: 0"] + ["Set-Cookie: " + c for c in cs], b"", True
    if path == "/ck/via":                  # sostituzione e cancellazione
        return ["HTTP/1.1 302 Found", "Location: /ck/eco", "Content-Length: 0", "Set-Cookie: a=nuovo; Path=/",
                "Set-Cookie: b=; Max-Age=-1; Path=/ck"], b"", True
    if path == "/ck/set2":
        return ["HTTP/1.1 302 Found", "Location: /ck/via", "Content-Length: 0", "Set-Cookie: a=1; Path=/", "Set-Cookie: b=2"], b"", True
    if path == "/ck/eco":
        ck = [l[8:] for l in req.decode(errors="replace").split("\r\n") if l.lower().startswith("cookie: ")]
        b = ("Cookie: " + (ck[0] if ck else "-")).encode()
        return h + ["Content-Length: %d" % len(b)], b, True
    if path == "/ck/js":                   # document.cookie: niente HttpOnly; i cookie di JS arrivano al server
        b = (b"<html><body><script>console.log('js: ' + document.cookie); document.cookie = 'j=9; path=/';"
             b"document.cookie = 'k=1; HttpOnly'; console.log('js2: ' + document.cookie);"
             b"console.log('srv: ' + __fetch('/ck/eco'));</script></body></html>")
        return h + ["Set-Cookie: h=1; HttpOnly; Path=/", "Set-Cookie: v=2; Path=/", "Content-Length: %d" % len(b)], b, True
    if path == "/lungo-aperto":            # Content-Length, ma la connessione resta aperta
        return h + ["Content-Length: %d" % len(BODY)], BODY, False
    if path == "/chunked-aperto":          # chunked a pezzi, connessione aperta
        b, i = b"", 0
        while i < len(BODY):
            p = BODY[i:i + 777]; b += b"%x\r\n" % len(p) + p + b"\r\n"; i += 777
        return h + ["Transfer-Encoding: chunked"], b + b"0\r\n\r\n", False
    if path == "/br":                      # Brotli (compresso da node: python non ha brotli)
        return h + ["Content-Encoding: br", "Content-Length: %d" % len(BR)], BR, True
    if path == "/br-rotto":
        return h + ["Content-Encoding: br"], BR[:len(BR) // 2] + b"spazzatura", True
    if path == "/eco-intestazioni":
        b = req.split(b"\r\n\r\n")[0]
        return h + ["Content-Length: %d" % len(b)], b, True
    if path == "/gzip":
        return h + ["Content-Encoding: gzip", "Content-Length: %d" % len(gzip.compress(BODY))], gzip.compress(BODY), True
    if path == "/zlib":
        z = zlib.compress(BODY)
        return h + ["Content-Encoding: deflate", "Content-Length: %d" % len(z)], z, True
    if path == "/deflate-puro":
        c = zlib.compressobj(9, zlib.DEFLATED, -15); z = c.compress(BODY) + c.flush()
        return h + ["Content-Encoding: deflate"], z, True
    if path == "/gzip-chunked":
        z = gzip.compress(BODY); b = b"%x\r\n" % len(z) + z + b"\r\n0\r\n\r\n"
        return h + ["Content-Encoding: gzip", "Transfer-Encoding: chunked"], b, False
    if path == "/enorme":                  # 30 MB: oltre il massimo di una risposta (24 MB)
        b = (b"<p>" + b"rana " * 200 + b"</p>\n") * 30000
        return h + ["Content-Length: %d" % len(b)], b, True
    if path == "/bomba":                   # gzip che si espande a 40 MB
        z = gzip.compress(b"a" * (40 << 20), 1)
        return h + ["Content-Encoding: gzip", "Content-Length: %d" % len(z)], z, True
    if path == "/rotto":
        return h + ["Content-Encoding: gzip"], b"\x1f\x8b\x08\x00" + b"spazzatura" * 5, True
    if path.startswith("/modulo"):        # moduli inviati dagli script: GET, POST urlencoded, multipart, 303
        enc, act, meth = {"/modulo": ("", "/eco-post?x=1", "post"), "/modulo-mp": ("multipart/form-data", "/eco-post", "post"),
                          "/modulo-get": ("", "/eco-post?via=1#f", "get"), "/modulo-303": ("", "/dopo-post", "post")}[path]
        b = ('<html><body><form method="%s" action="%s" enctype="%s"><input name="nome" value="rana verde &amp; co">'
             '<input type="checkbox" name="c1" checked><input type="checkbox" name="c2" value="no">'
             '<select name="s"><option>a<option selected>b</select><textarea name="t">riga1\nriga2</textarea>'
             '<input type="submit" name="invia" value="Vai"><input name="vuoto" disabled value="x"></form>'
             '<script>document.querySelector("form").requestSubmit(document.querySelector("[type=submit]"))</script>'
             '</body></html>' % (meth, act, enc)).encode()
        return h + ["Content-Length: %d" % len(b)], b, True
    if path == "/fd":                      # fetch con FormData (multipart, con un file)
        b = (b"<html><body><script>var f = new FormData(); f.append('a', '1'); f.append('file', new Blob(['ciao'], {type: 'text/plain'}), 'x.txt');"
             b"fetch('/eco-post', {method: 'POST', body: f}).then(function (r) { return r.text(); }).then(function (t) { console.log(t.replace(/----girino\\w+/g, 'B').replace(/\\r?\\n/g, '|')); });"
             b"</script></body></html>")
        return h + ["Content-Length: %d" % len(b)], b, True
    if path.startswith("/eco-post"):
        hd, body = req.split(b"\r\n\r\n", 1)
        l = hd.decode().split("\r\n")
        k = [x for x in l[1:] if x.lower().split(":")[0] in ("content-type", "origin", "content-length")]
        b = ("%s\n%s\n" % (l[0], "\n".join(k))).encode() + body
        return h + ["Content-Length: %d" % len(b)], b, True
    if path == "/dopo-post":
        return ["HTTP/1.1 303 See Other", "Location: /eco-post?dopo", "Content-Length: 0"], b"", True
    if path.startswith("/c/"):            # cache: quante volte il server vede ogni indirizzo
        visti[path] = visti.get(path, 0) + 1
        if path == "/c/pagina":
            b = (b"<html><body><script>var u = ['/c/max', '/c/etag', '/c/lm', '/c/nostore', '/c/ck', '/c/vary', '/c/scaduta'];"
                 b"for (var k = 0; k < 3; k++) for (var i = 0; i < u.length; i++) { var t = __fetch(u[i]); if (k == 2) console.log(u[i] + ' ' + t); }"
                 b"</script></body></html>")
            return h + ["Content-Length: %d" % len(b), "Cache-Control: no-store"], b, False
        b = ("contenuto di " + path).encode()
        x = {"/c/max": ["Cache-Control: public, max-age=600"], "/c/lm": ["Last-Modified: Tue, 01 Jan 2019 10:00:00 GMT"],
             "/c/nostore": ["Cache-Control: no-store, max-age=600"], "/c/ck": ["Cache-Control: max-age=600", "Set-Cookie: z=1"],
             "/c/vary": ["Cache-Control: max-age=600", "Vary: User-Agent"], "/c/scaduta": ["Expires: 0"],
             "/c/etag": ['ETag: "v1"', "Cache-Control: no-cache"]}[path]
        if path == "/c/etag" and b'if-none-match: "v1"' in req.lower():
            return ["HTTP/1.1 304 Not Modified", 'ETag: "v1"', "Content-Length: 0"], b"", False
        return h + x + ["Content-Length: %d" % len(b)], b, False
    if path == "/ka":
        b = (b"<html><body><script>var n = 0; for (var i = 0; i < 5; i++) n += __fetch('/x' + i).length;"
             b"console.log('letti ' + n); __fetch('/chiudi'); console.log('dopo ' + __fetch('/y').length);</script></body></html>")
        return h + ["Content-Length: %d" % len(b)], b, False
    if path in ("/x0", "/x1", "/x2", "/x3", "/x4", "/y"):
        b = b"dato " + path.encode()
        return h + ["Content-Length: %d" % len(b)], b, False
    if path == "/chiudi":
        return h + ["Content-Length: 2", "Connection: close"], b"ok", True
    if path.startswith("/rimanda/"):
        n = int(path.split("/")[2])
        loc = "/rimanda/%d" % (n - 1) if n > 1 else "/lungo-aperto"
        return ["HTTP/1.1 302 Found", "Location: " + loc, "Content-Length: 0"], b"", False
    if path == "/vuoto":
        return ["HTTP/1.1 204 No Content"], b"", False
    if path == "/lento":                   # a gocce: 10 pezzi, uno ogni 0,3 s, poi chiude
        return h, None, True
    return ["HTTP/1.1 404 Not Found", "Content-Length: 9"], b"non c'e'\n", True


conn = [0]
visti = {}


def servi(c):
    conn[0] += 1
    try:
        if muto[0]:                        # accetta e tace (HTTP e TLS): Girino deve arrendersi da solo
            time.sleep(40); c.close(); return
        c.settimeout(30)
        while True:                        # HTTP/1.1: piu' richieste sulla stessa connessione
            req = b""
            while b"\r\n\r\n" not in req:
                d = c.recv(4096)
                if not d: return
                req += d
            hd = req.split(b"\r\n\r\n")[0].decode(errors="replace").lower()
            n = [int(l[15:]) for l in hd.split("\r\n") if l.startswith("content-length:")]
            while n and len(req.split(b"\r\n\r\n", 1)[1]) < n[0]:   # il corpo (POST)
                d = c.recv(65536)
                if not d: return
                req += d
            path = req.split(b" ")[1].decode()
            h, body, chiudi = risposta(path, req)
            c.sendall(("\r\n".join(h) + "\r\n\r\n").encode())
            if body is None:
                for i in range(10):
                    c.sendall(b"goccia %d\n" % i); time.sleep(0.3)
            else:
                for i in range(0, len(body), 1000):     # a pezzi, come una rete vera
                    c.sendall(body[i:i + 1000])
            if chiudi:
                break                      # altrimenti resta aperta (30 s) per la prossima richiesta
    except OSError:
        pass
    finally:
        c.close()


s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", 0)); s.listen(16); port = s.getsockname()[1]
threading.Thread(target=lambda: [threading.Thread(target=servi, args=(s.accept()[0],), daemon=True).start() for _ in iter(int, 1)], daemon=True).start()

muto = [False]
env = dict(os.environ, GIRINO_FONT="girino/tests/font.bin")
casi = [("/lungo-aperto", BODY), ("/chunked-aperto", BODY), ("/gzip", BODY), ("/zlib", BODY), ("/deflate-puro", BODY),
        ("/gzip-chunked", BODY), ("/rimanda/5", BODY), ("/vuoto", b""), ("/lento", b"".join(b"goccia %d\n" % i for i in range(10))),
        ("/rotto", None), ("/rimanda/11", None), ("/enorme", "troncata"), ("/bomba", 40 << 20),
        ("/br", BODY), ("/br-rotto", None),
        ("/ck/set", b"Cookie: a=1; b=2; d=4; f=6; h=8; q=\"z y\""), ("/ck/set2", b"Cookie: a=nuovo")]
male = 0
for path, atteso in casi:
    t = time.time()
    r = subprocess.run([G, "--get", "http://127.0.0.1:%d%s" % (port, path)], capture_output=True, env=env, timeout=60)
    dt = time.time() - t
    if atteso == "troncata":               # i primi 24 MB, senza crash
        ok = r.returncode == 0 and 23 << 20 < len(r.stdout) <= 24 << 20 and r.stdout.startswith(b"<p>rana")
    elif isinstance(atteso, int):
        ok = r.returncode == 0 and r.stdout == b"a" * atteso
    else:
        ok = (r.stdout == atteso) if atteso is not None else (r.returncode != 0 and r.stdout == b"")
    ok = ok and dt < 6
    male += not ok
    print("%s %-16s %5.1f s  %7d byte  %s" % ("ok  " if ok else "MALE", path, dt, len(r.stdout), r.stderr.decode(errors="replace").strip()[:70]))
r = subprocess.run([G, "--get", "http://127.0.0.1:%d/eco-intestazioni" % port], capture_output=True, env=env, timeout=60)
ok = b"Accept-Encoding: gzip, deflate, br" in r.stdout and b"Accept-Language: it" in r.stdout and b"User-Agent: Girino/0.2" in r.stdout
male += not ok
print("%s %-16s %s" % ("ok  " if ok else "MALE", "intestazioni", r.stdout.decode(errors="replace").split("\r\n")[2:6]))
r = subprocess.run([G, "--run", "http://127.0.0.1:%d/ck/js" % port, "800"], capture_output=True, env=env, timeout=60)
righe = [l for l in r.stdout.decode(errors="replace").splitlines() if l[:3] in ("js:", "js2", "srv")]
ok = righe == ["js: v=2", "js2: v=2; j=9", "srv: Cookie: h=1; v=2; j=9"]
male += not ok
print("%s %-16s %s" % ("ok  " if ok else "MALE", "document.cookie", " | ".join(righe)))
# keep-alive: piu' richieste sulla stessa connessione (e ripresa quando il server la chiude)
conn[0] = 0
r = subprocess.run([G, "--run", "http://127.0.0.1:%d/ka" % port, "800"], capture_output=True, env=env, timeout=60)
righe = [l for l in r.stdout.decode(errors="replace").splitlines() if l.startswith(("letti", "dopo"))]
ok = righe == ["letti 40", "dopo 7"] and conn[0] == 2
male += not ok
print("%s %-16s %s, %d connessioni (attese 2)" % ("ok  " if ok else "MALE", "keep-alive", righe, conn[0]))
# moduli e FormData
def corri(u):
    r = subprocess.run([G, "--run", "http://127.0.0.1:%d%s" % (port, u), "800"], capture_output=True, env=env, timeout=60)
    return r.stdout.decode(errors="replace")
U = "http://127.0.0.1:%d" % port
attesi = [
    ("/modulo", "navigazione %s/eco-post?x=1\nPOST /eco-post?x=1 HTTP/1.1\nOrigin: %s\nContent-Type: application/x-www-form-urlencoded\nContent-Length: 61\n"
                "nome=rana+verde+%%26+co&c1=on&s=b&t=riga1%%0D%%0Ariga2&invia=Vai" % (U, U)),
    ("/modulo-get", "navigazione %s/eco-post?nome=rana+verde+%%26+co&c1=on&s=b&t=riga1%%0D%%0Ariga2&invia=Vai\n" % U),
    ("/modulo-303", "navigazione %s/dopo-post\nGET /eco-post?dopo HTTP/1.1\n" % U),
]
for u, att in attesi:
    out = corri(u)
    ok = out.startswith(att)
    male += not ok
    print("%s %-16s %s" % ("ok  " if ok else "MALE", u, "" if ok else repr(out[:400])))
out = corri("/modulo-mp")
ok = ('Content-Type: multipart/form-data; boundary=----girino' in out and 'Content-Disposition: form-data; name="nome"\r\n\r\nrana verde & co\r\n' in out
      and 'name="t"\r\n\r\nriga1\r\nriga2\r\n' in out and "--\r\n" in out)
male += not ok
print("%s %-16s %s" % ("ok  " if ok else "MALE", "/modulo-mp", "" if ok else repr(out[:600])))
out = [l for l in corri("/fd").splitlines() if l.startswith("POST")]
att = ('POST /eco-post HTTP/1.1|Origin: %s|Content-Type: multipart/form-data; boundary=B|Content-Length: 191|--B|Content-Disposition: form-data; name="a"||1|--B|'
       'Content-Disposition: form-data; name="file"; filename="x.txt"|Content-Type: text/plain||ciao|--B--|' % U)
ok = len(out) == 1 and re.sub(r"Content-Length: \d+", "Content-Length: 191", out[0].replace("content-type:", "Content-Type:")) == att
male += not ok
print("%s %-16s %s" % ("ok  " if ok else "MALE", "fetch FormData", "" if ok else repr(out)))
# cache: fresca (max-age, Last-Modified) senza rete, ETag riconvalidato con 304, il resto sempre dal server
out = corri("/c/pagina")
att = {"/c/max": 1, "/c/etag": 3, "/c/lm": 1, "/c/nostore": 3, "/c/ck": 3, "/c/vary": 3, "/c/scaduta": 3, "/c/pagina": 1}
testi = [l for l in out.splitlines() if l.startswith("/c/")]
ok = visti == att and testi == ["%s contenuto di %s" % (u, u) for u in ("/c/max", "/c/etag", "/c/lm", "/c/nostore", "/c/ck", "/c/vary", "/c/scaduta")]
male += not ok
print("%s %-16s %s" % ("ok  " if ok else "MALE", "cache", "" if ok else "%r %r" % (visti, testi)))
muto[0] = True
for url in ("http://127.0.0.1:%d/muto" % port, "https://127.0.0.1:%d/muto" % port):
    t = time.time()
    r = subprocess.run([G, "--get", url], capture_output=True, env=env, timeout=60)
    dt = time.time() - t
    ok = r.returncode != 0 and 8 < dt < 25
    male += not ok
    print("%s %-16s %5.1f s  %s" % ("ok  " if ok else "MALE", url.split(":")[0] + " muto", dt, r.stderr.decode(errors="replace").strip()[:70]))
sys.exit(1 if male else 0)
