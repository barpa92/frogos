#!/usr/bin/env python3
"""Prove HTTP di Girino contro un server locale con i casi limite visti su Internet.
uso: python3 girino/tests/http.py [percorso-di-girino]"""
import os, socket, subprocess, sys, threading, time, zlib, gzip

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
ok = b"Accept-Encoding: gzip, deflate, br" in r.stdout and b"Accept-Language: it" in r.stdout and b"Firefox/140" in r.stdout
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
muto[0] = True
for url in ("http://127.0.0.1:%d/muto" % port, "https://127.0.0.1:%d/muto" % port):
    t = time.time()
    r = subprocess.run([G, "--get", url], capture_output=True, env=env, timeout=60)
    dt = time.time() - t
    ok = r.returncode != 0 and 8 < dt < 25
    male += not ok
    print("%s %-16s %5.1f s  %s" % ("ok  " if ok else "MALE", url.split(":")[0] + " muto", dt, r.stderr.decode(errors="replace").strip()[:70]))
sys.exit(1 if male else 0)
