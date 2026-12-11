#!/usr/bin/env python3
"""Prove della crittografia e del TLS di Girino, sul PC (sono normali programmi Linux).
Confronta SHA-256, HMAC, X25519, ChaCha20-Poly1305 con le librerie standard e fa un
handshake TLS 1.3 vero contro 'openssl s_server'.   Uso: python3 girino/tests/crypto.py"""
import hashlib, hmac, os, subprocess, sys, tempfile, time, socket
from cryptography.hazmat.primitives.ciphers.aead import ChaCha20Poly1305
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey

G = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
T = tempfile.mkdtemp()
def build():
    for f in ("sha256", "sha512", "bn", "pk", "x509", "x25519", "chacha", "gcm", "tls"):
        subprocess.check_call(["nasm", "-f", "elf64", "-I", G, f"{G}/{f}.asm", "-o", f"{T}/{f}.o"])
    for f in ("ctest", "tlstest"):
        subprocess.check_call(["nasm", "-f", "elf64", f"{G}/tests/{f}.asm", "-o", f"{T}/{f}.o"])
    objs = [f"{T}/{o}.o" for o in ("sha256", "x25519", "chacha", "gcm", "sha512", "bn", "pk", "x509", "tls")]
    subprocess.check_call(["ld", "-o", f"{T}/ctest", f"{T}/ctest.o"] + [f"{T}/{o}.o" for o in ("sha256", "x25519", "chacha", "gcm")])
    subprocess.check_call(["ld", "-o", f"{T}/tlstest", f"{T}/tlstest.o"] + objs)
res = []
def check(name, ok):
    print(("  [OK] " if ok else "  [KO] ") + name); res.append(ok)
def run(mode, data, sw=False):
    return subprocess.run([f"{T}/ctest", mode] + (["sw"] if sw else []), input=data, capture_output=True)

build()
print("--- crittografia ---")
check("SHA-256 (0..300 byte, anche a pezzi)", all(run("sha", d).stdout == hashlib.sha256(d).digest()
      for d in (os.urandom(n) for n in range(0, 300, 7))) and
      all(run("i", bytes([c]) + d).stdout == hashlib.sha256(d).digest() for c in (3, 64, 65) for d in (os.urandom(n) for n in (0, 55, 56, 64, 300))))
ok = True
for kl in (0, 1, 32, 64, 65, 200):
    k, m = os.urandom(kl), os.urandom(77)
    ok &= run("hmac", bytes([kl]) + k + m).stdout == hmac.new(k, m, "sha256").digest()
check("HMAC-SHA256 (chiavi corte e lunghe)", ok)
k = bytes.fromhex("a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4")
u = bytes.fromhex("e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c")
check("X25519: vettore RFC 7748", run("x", k + u).stdout.hex() == "c3da55379de9c6908e94ea4df28d084f32eccf03491c71f754b4075577a28552")
ok = True
for _ in range(50):
    a, b = X25519PrivateKey.generate(), X25519PrivateKey.generate()
    raw = lambda p: p.private_bytes_raw()
    pub = b.public_key().public_bytes_raw()
    ok &= run("x", raw(a) + pub).stdout == a.exchange(X25519PublicKey.from_public_bytes(pub))
check("X25519: 50 scambi contro la libreria", ok)
ok = True
for n in (0, 1, 15, 16, 17, 63, 64, 65, 1000, 16385):
    for al in (0, 5, 16, 17):
        key, nc, aad, d = os.urandom(32), os.urandom(12), os.urandom(al), os.urandom(n)
        ref = ChaCha20Poly1305(key).encrypt(nc, d, aad)
        ok &= run("e", key + nc + bytes([al]) + aad + d).stdout == ref
        p = run("d", key + nc + bytes([al]) + aad + ref)
        ok &= p.returncode == 0 and p.stdout == d
        if n:
            bad = bytearray(ref); bad[n // 2] ^= 1
            ok &= run("d", key + nc + bytes([al]) + aad + bytes(bad)).returncode != 0
check("ChaCha20-Poly1305: cifra, decifra, manomissione", ok)
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
ok = True
for n in (0, 1, 15, 16, 17, 31, 32, 33, 63, 64, 65, 1000, 16385):
    for al in (0, 5, 16, 17, 29):
        key, nc, aad, d = os.urandom(16), os.urandom(12), os.urandom(al), os.urandom(n)
        ref = AESGCM(key).encrypt(nc, d, aad)
        ok &= run("E", key + bytes(16) + nc + bytes([al]) + aad + d).stdout == ref
        p = run("D", key + bytes(16) + nc + bytes([al]) + aad + ref)
        ok &= p.returncode == 0 and p.stdout == d
        for pos in (n // 2, n + 3):                 # dato o tag alterato
            bad = bytearray(ref); bad[pos] ^= 1
            ok &= run("D", key + bytes(16) + nc + bytes([al]) + aad + bytes(bad)).returncode != 0
check("AES-128-GCM: cifra, decifra, manomissione (contro la libreria)", ok)
ok = True
for n in (0, 1, 15, 16, 17, 33, 1000, 16385):
    for al in (0, 5, 17):
        for kl, E, D in ((16, "E", "D"), (32, "F", "G")):
            key, nc, aad, d = os.urandom(kl), os.urandom(12), os.urandom(al), os.urandom(n)
            ref = AESGCM(key).encrypt(nc, d, aad); k32 = key + bytes(32 - kl)
            ok &= run(E, k32 + nc + bytes([al]) + aad + d, sw=True).stdout == ref
            p = run(D, k32 + nc + bytes([al]) + aad + ref, sw=True); ok &= p.returncode == 0 and p.stdout == d
check("AES-GCM via software (senza AES-NI/PCLMULQDQ, come nella VM)", ok)
ok = True
for n in (0, 1, 15, 16, 17, 31, 32, 33, 63, 64, 65, 1000, 16385):
    for al in (0, 5, 16, 17, 29):
        key, nc, aad, d = os.urandom(32), os.urandom(12), os.urandom(al), os.urandom(n)
        ref = AESGCM(key).encrypt(nc, d, aad)
        ok &= run("F", key + nc + bytes([al]) + aad + d).stdout == ref
        p = run("G", key + nc + bytes([al]) + aad + ref)
        ok &= p.returncode == 0 and p.stdout == d
        for pos in (n // 2, n + 3):
            bad = bytearray(ref); bad[pos] ^= 1
            ok &= run("G", key + nc + bytes([al]) + aad + bytes(bad)).returncode != 0
check("AES-256-GCM: cifra, decifra, manomissione (contro la libreria)", ok)

print("--- TLS 1.3 contro openssl s_server ---")
if subprocess.run(["which", "openssl"], capture_output=True).returncode:
    print("  (openssl non c'e': salto)")
else:
    import datetime, ipaddress
    from cryptography import x509 as cx
    from cryptography.x509.oid import NameOID
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import ec
    now = datetime.datetime.now(datetime.timezone.utc)
    def mk(cn, key, ik, icn, ca, san=None, days=(-1, 2)):
        b = cx.CertificateBuilder().subject_name(cx.Name([cx.NameAttribute(NameOID.COMMON_NAME, cn)])).issuer_name(cx.Name([cx.NameAttribute(NameOID.COMMON_NAME, icn)]))
        b = b.public_key(key.public_key()).serial_number(cx.random_serial_number()).not_valid_before(now + datetime.timedelta(days=days[0])).not_valid_after(now + datetime.timedelta(days=days[1]))
        if ca: b = b.add_extension(cx.BasicConstraints(True, None), True)
        if san: b = b.add_extension(cx.SubjectAlternativeName(san), False)
        return b.sign(ik, hashes.SHA256())
    P = serialization.Encoding.PEM
    cak = ec.generate_private_key(ec.SECP256R1()); ca = mk("Girino Test CA", cak, cak, "Girino Test CA", True)
    otk = ec.generate_private_key(ec.SECP256R1()); other = mk("Altra CA", otk, otk, "Altra CA", True)
    sk = ec.generate_private_key(ec.SECP256R1())
    sc = mk("localhost", sk, cak, "Girino Test CA", False, [cx.DNSName("localhost"), cx.IPAddress(ipaddress.ip_address("127.0.0.1"))])
    open(f"{T}/c.pem", "wb").write(sc.public_bytes(P)); open(f"{T}/ca.pem", "wb").write(ca.public_bytes(P))
    open(f"{T}/other.pem", "wb").write(other.public_bytes(P))
    open(f"{T}/k.pem", "wb").write(sk.private_bytes(P, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()))
    www = f"{T}/www"; os.makedirs(www)
    open(f"{www}/index.html", "w").write("ciao dal server TLS\n")
    big = os.urandom(300000); open(f"{www}/grande.bin", "wb").write(big)
    s = socket.socket(); s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]; s.close()
    srv = subprocess.Popen(["openssl", "s_server", "-accept", str(port), "-cert", f"{T}/c.pem", "-key", f"{T}/k.pem",
                            "-ciphersuites", "TLS_CHACHA20_POLY1305_SHA256", "-tls1_3", "-WWW", "-quiet"],
                           cwd=www, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    time.sleep(1)
    try:
        def tt(path, host="localhost", ca="ca.pem", ins=False):
            a = [f"{T}/tlstest", str(port), path, host, f"{T}/{ca}"] + (["i"] if ins else [])
            return subprocess.run(a, capture_output=True)
        o = tt("/index.html")
        check("handshake con verifica del certificato (CA fidata, nome localhost) e pagina piccola", o.returncode == 0 and b"ciao dal server TLS" in o.stdout)
        check("nome come indirizzo IP (SAN iPAddress 127.0.0.1)", tt("/index.html", "127.0.0.1").returncode == 0)
        check("nome sbagliato rifiutato (-9)", tt("/index.html", "evil.test").returncode == 109)
        check("CA sconosciuta rifiutata (-8)", tt("/index.html", ca="other.pem").returncode == 108)
        check("file delle radici mancante: errore (-11)", tt("/index.html", ca="manca.pem").returncode == 111)
        check("modalita' insicura (GIRINO_INSECURE) accetta tutto", tt("/index.html", "evil.test", "other.pem", True).returncode == 0)
        o = tt("/grande.bin")
        body = o.stdout.split(b"\r\n\r\n", 1)[-1] if b"\r\n\r\n" in o.stdout else o.stdout.split(b"\n\n", 1)[-1]
        check("300 KB in molti record, identici", body == big)
        # stesso server, solo AES-128-GCM e poi solo AES-256-GCM (SHA-384)
        for suite, want in (("TLS_AES_128_GCM_SHA256", 0), ("TLS_AES_256_GCM_SHA384", 1)):
            s2 = socket.socket(); s2.bind(("127.0.0.1", 0)); p2 = s2.getsockname()[1]; s2.close()
            sv = subprocess.Popen(["openssl", "s_server", "-accept", str(p2), "-cert", f"{T}/c.pem", "-key", f"{T}/k.pem",
                                   "-ciphersuites", suite, "-tls1_3", "-WWW", "-quiet"], cwd=www,
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            time.sleep(1)
            try:
                a = lambda path: subprocess.run([f"{T}/tlstest", str(p2), path, "localhost", f"{T}/ca.pem"], capture_output=True)
                if want == 0:
                    o = a("/index.html")
                    check("AES-128-GCM: handshake e pagina piccola", o.returncode == 0 and b"ciao dal server TLS" in o.stdout)
                    o = a("/grande.bin")
                    body = o.stdout.split(b"\r\n\r\n", 1)[-1] if b"\r\n\r\n" in o.stdout else o.stdout.split(b"\n\n", 1)[-1]
                    check("AES-128-GCM: 300 KB in molti record, identici", body == big)
                else:
                    o = a("/index.html")
                    check("AES-256-GCM + SHA-384: handshake (HKDF/HMAC/trascrizione SHA-384) e pagina piccola", o.returncode == 0 and b"ciao dal server TLS" in o.stdout)
                    o = a("/grande.bin")
                    body = o.stdout.split(b"\r\n\r\n", 1)[-1] if b"\r\n\r\n" in o.stdout else o.stdout.split(b"\n\n", 1)[-1]
                    check("AES-256-GCM + SHA-384: 300 KB in molti record, identici", body == big)
            finally:
                sv.kill()
        # server senza X25519 (come poste.it): basta il secondo key_share, P-256, senza HelloRetryRequest
        s2 = socket.socket(); s2.bind(("127.0.0.1", 0)); p2 = s2.getsockname()[1]; s2.close()
        sv = subprocess.Popen(["openssl", "s_server", "-accept", str(p2), "-cert", f"{T}/c.pem", "-key", f"{T}/k.pem",
                               "-groups", "P-256", "-tls1_3", "-WWW", "-quiet"], cwd=www,
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        time.sleep(1)
        try:
            o = subprocess.run([f"{T}/tlstest", str(p2), "/grande.bin", "localhost", f"{T}/ca.pem"], capture_output=True)
            body = o.stdout.split(b"\r\n\r\n", 1)[-1] if b"\r\n\r\n" in o.stdout else o.stdout.split(b"\n\n", 1)[-1]
            check("TLS 1.3 con solo P-256 (ECDHE secp256r1 nel key_share): 300 KB identici", o.returncode == 0 and body == big)
        finally:
            sv.kill()
        # server che chiede un certificato del client (come smtp.gmail.com): Certificate vuoto e avanti
        s2 = socket.socket(); s2.bind(("127.0.0.1", 0)); p2 = s2.getsockname()[1]; s2.close()
        sv = subprocess.Popen(["openssl", "s_server", "-accept", str(p2), "-cert", f"{T}/c.pem", "-key", f"{T}/k.pem",
                               "-verify", "1", "-tls1_3", "-WWW", "-quiet"], cwd=www,
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        time.sleep(1)
        try:
            o = subprocess.run([f"{T}/tlstest", str(p2), "/index.html", "localhost", f"{T}/ca.pem"], capture_output=True)
            check("CertificateRequest del server: Certificate vuoto, poi la pagina", o.returncode == 0 and b"ciao dal server TLS" in o.stdout)
        finally:
            sv.kill()
    finally:
        srv.kill()

print("--- TLS 1.2 contro openssl s_server -tls1_2 ---")
if subprocess.run(["which", "openssl"], capture_output=True).returncode == 0:
    from cryptography.hazmat.primitives.asymmetric import rsa as crsa
    rk = crsa.generate_private_key(65537, 2048)
    rc = mk("localhost", rk, cak, "Girino Test CA", False, [cx.DNSName("localhost")])
    open(f"{T}/rc.pem", "wb").write(rc.public_bytes(P))
    open(f"{T}/rk.pem", "wb").write(rk.private_bytes(P, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()))
    def srv12(cert, key, extra):
        s2 = socket.socket(); s2.bind(("127.0.0.1", 0)); p2 = s2.getsockname()[1]; s2.close()
        sv = subprocess.Popen(["openssl", "s_server", "-accept", str(p2), "-cert", f"{T}/{cert}", "-key", f"{T}/{key}",
                               "-tls1_2", "-WWW", "-quiet"] + extra, cwd=www, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        time.sleep(0.6)
        return sv, p2
    def get12(p2, path="/index.html", host="localhost", ca="ca.pem"):
        return subprocess.run([f"{T}/tlstest", str(p2), path, host, f"{T}/{ca}"], capture_output=True)
    def body(o):
        return o.stdout.split(b"\r\n\r\n", 1)[-1] if b"\r\n\r\n" in o.stdout else o.stdout.split(b"\n\n", 1)[-1]
    casi = [  # certificato, chiave, cifrario, gruppo, firme, altro
        ("c.pem", "k.pem", "ECDHE-ECDSA-AES128-GCM-SHA256", "X25519", "ECDSA+SHA256", []),
        ("c.pem", "k.pem", "ECDHE-ECDSA-AES256-GCM-SHA384", "P-256", "ECDSA+SHA384", []),
        ("c.pem", "k.pem", "ECDHE-ECDSA-CHACHA20-POLY1305", "X25519", "ECDSA+SHA512", []),
        ("c.pem", "k.pem", "ECDHE-ECDSA-AES128-GCM-SHA256", "P-256", "ECDSA+SHA256", ["-no_ems"]),
        ("rc.pem", "rk.pem", "ECDHE-RSA-AES128-GCM-SHA256", "X25519", "RSA+SHA256", []),
        ("rc.pem", "rk.pem", "ECDHE-RSA-AES256-GCM-SHA384", "P-256", "RSA+SHA384", []),
        ("rc.pem", "rk.pem", "ECDHE-RSA-CHACHA20-POLY1305", "X25519", "RSA+SHA512", []),
        ("rc.pem", "rk.pem", "ECDHE-RSA-AES128-GCM-SHA256", "X25519", "rsa_pss_rsae_sha256", []),
        ("rc.pem", "rk.pem", "ECDHE-RSA-AES256-GCM-SHA384", "X25519", "rsa_pss_rsae_sha384", ["-no_ems"]),
        ("rc.pem", "rk.pem", "ECDHE-RSA-AES128-GCM-SHA256", "X25519", "RSA+SHA256", ["-verify", "1"]),
    ]
    for cert, key, ciph, grp, sa, extra in casi:
        sv, p2 = srv12(cert, key, ["-cipher", ciph, "-groups", grp, "-sigalgs", sa] + extra)
        try:
            o = get12(p2)
            ok = o.returncode == 0 and b"ciao dal server TLS" in o.stdout
            ok = ok and body(get12(p2, "/grande.bin")) == big          # 300 KB in molti record
            check(f"{ciph} {grp} {sa} {' '.join(extra)}".rstrip(), ok)
        finally:
            sv.kill()
    sv, p2 = srv12("c.pem", "k.pem", [])
    try:
        check("TLS 1.2: nome sbagliato rifiutato (-9)", get12(p2, host="evil.test").returncode == 109)
        check("TLS 1.2: CA sconosciuta rifiutata (-8)", get12(p2, ca="other.pem").returncode == 108)
    finally:
        sv.kill()
    # cifrari che non offriamo (CBC, RSA senza ECDHE): il server deve rifiutare, non noi bloccarci
    sv, p2 = srv12("rc.pem", "rk.pem", ["-cipher", "AES128-SHA256"])
    try:
        o = get12(p2)
        check("TLS 1.2: nessun cifrario in comune -> allarme (-5), niente blocchi", o.returncode == 105)
    finally:
        sv.kill()
print(f"\nRISULTATO: {sum(res)}/{len(res)} test passati")
sys.exit(0 if all(res) else 1)
