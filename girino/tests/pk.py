#!/usr/bin/env python3
"""Prove della crittografia a chiave pubblica e dei certificati di Girino (sul PC)."""
import hashlib, os, subprocess, sys, tempfile
G = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
T = tempfile.mkdtemp()
MODS = [m for m in ("sha512", "bn", "pk", "x509") if os.path.exists(f"{G}/{m}.asm")]
def build():
    for f in MODS + ["sha256"]:
        subprocess.check_call(["nasm", "-f", "elf64", "-I", G, f"{G}/{f}.asm", "-o", f"{T}/{f}.o"])
    subprocess.check_call(["nasm", "-f", "elf64", f"{G}/tests/ptest.asm", "-o", f"{T}/ptest.o"])
    subprocess.check_call(["ld", "-o", f"{T}/ptest", f"{T}/ptest.o"] + [f"{T}/{m}.o" for m in MODS + ["sha256"]])
def run(mode, data):
    return subprocess.run([f"{T}/ptest", mode], input=data, capture_output=True)
res = []
def check(name, ok):
    print(("  [OK] " if ok else "  [KO] ") + name); res.append(ok)
build()
check("SHA-512 e SHA-384 (0..400 byte)", all(
    run("h", b"\0" + d).stdout == hashlib.sha512(d).digest() and run("h", b"\1" + d).stdout == hashlib.sha384(d).digest()
    for d in (os.urandom(n) for n in list(range(0, 300, 13)) + [111, 112, 113, 127, 128, 129, 239, 240, 255, 256, 400])))
import random, hmac
check("HMAC-SHA384 (chiavi 0..128 byte, dati 0..500 byte)", all(
    (lambda kk, dd: run("M", bytes([len(kk)]) + kk + dd).stdout == hmac.new(kk, dd, "sha384").digest())(os.urandom(k), os.urandom(n))
    for k in (0, 1, 32, 48, 100, 128) for n in (0, 1, 47, 48, 111, 112, 128, 300, 500)))
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import rsa, ec, padding, utils
HS = {0: hashes.SHA256(), 1: hashes.SHA384(), 2: hashes.SHA512()}
def vreq(kt, fmt, h, k1, k2, sig, msg):
    return run("v", bytes([kt, fmt, h]) + b"".join(len(x).to_bytes(2, "big") for x in (k1, k2, sig, msg)) + k1 + k2 + sig + msg).stdout == b"\x01"
def rsa_ok(bits, h, fmt):
    key = rsa.generate_private_key(65537, bits)
    pn = key.public_key().public_numbers(); k = bits // 8
    msg = os.urandom(50)
    pad = padding.PKCS1v15() if fmt == 1 else padding.PSS(padding.MGF1(HS[h]), HS[h].digest_size)
    sig = key.sign(msg, pad, HS[h])
    nb, eb = pn.n.to_bytes(k, "big"), pn.e.to_bytes(3, "big")
    good = vreq(1, fmt, h, nb, eb, sig, msg)
    bad = not vreq(1, fmt, h, nb, eb, sig, msg + b"x") and not vreq(1, fmt, h, nb, eb, sig[:-1] + bytes([sig[-1] ^ 1]), msg)
    return good and bad
check("RSA PKCS#1 v1.5 (1024/2048/3072/4096, SHA-256/384/512)", all(rsa_ok(b, h, 1) for b in (1024, 2048, 3072, 4096) for h in (0, 1, 2)))
check("RSA-PSS (2048/3072/4096, SHA-256/384/512)", all(rsa_ok(b, h, 2) for b in (2048, 3072, 4096) for h in (0, 1, 2)))
def ec_ok(curve, kt, h):
    key = ec.generate_private_key(curve)
    pn = key.public_key().public_numbers(); L = (curve.key_size + 7) // 8
    msg = os.urandom(40)
    sig = key.sign(msg, ec.ECDSA(HS[h]))
    pub = pn.x.to_bytes(L, "big") + pn.y.to_bytes(L, "big")
    good = vreq(kt, 3, h, pub, b"", sig, msg)
    bad = (not vreq(kt, 3, h, pub, b"", sig, msg + b"x")) and not vreq(kt, 3, h, pub[:-1] + bytes([pub[-1] ^ 1]), b"", sig, msg)
    return good and bad
check("ECDSA P-256 (SHA-256/384/512)", all(ec_ok(ec.SECP256R1(), 2, h) for h in (0, 1, 2) for _ in range(6)))
check("ECDSA P-384 (SHA-256/384/512)", all(ec_ok(ec.SECP384R1(), 3, h) for h in (0, 1, 2) for _ in range(6)))
def ecdh_ok():
    a = ec.generate_private_key(ec.SECP256R1()); b = ec.generate_private_key(ec.SECP256R1())
    k = a.private_numbers().private_value.to_bytes(32, "big")
    pt = lambda key: (lambda n: n.x.to_bytes(32, "big") + n.y.to_bytes(32, "big"))(key.public_key().public_numbers())
    ok = run("e", k).stdout == pt(a)                                    # chiave pubblica k*G
    ok &= run("e", k + pt(b)).stdout[:32] == a.exchange(ec.ECDH(), b.public_key())
    bad = bytearray(pt(b)); bad[63] ^= 1
    ok &= run("e", k + bytes(bad)).stdout == b""                       # punto fuori dalla curva
    return ok
check("ECDH P-256 (chiave pubblica e segreto contro la libreria, punto non valido)", all(ecdh_ok() for _ in range(10)))
def mexp(L, rnd):
    n = rnd.getrandbits(L * 8) | 1 | (1 << (L * 8 - 1))
    b = rnd.randrange(n); e = rnd.getrandbits(L * 8)
    data = L.to_bytes(2, "big") + n.to_bytes(L, "big") + b.to_bytes(L, "big") + e.to_bytes(L, "big")
    return run("m", data).stdout == pow(b, e, n).to_bytes(L, "big")
rnd = random.Random(7)
check("modexp Montgomery (8..512 byte, moduli dispari qualunque)", all(mexp(L, rnd) for L in (8, 16, 32, 48, 64, 100, 128, 256, 512) for _ in range(3)))

# ---- certificati e catene ----
import datetime, ipaddress
from cryptography import x509 as cx
from cryptography.x509.oid import NameOID
from cryptography.hazmat.primitives import serialization
NOW = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)
def mkkey(kind):
    return {"rsa": lambda: rsa.generate_private_key(65537, 2048), "p256": lambda: ec.generate_private_key(ec.SECP256R1()),
            "p384": lambda: ec.generate_private_key(ec.SECP384R1())}[kind]()
def mkcert(cn, key, issuer_cn, issuer_key, ca=False, san=None, pathlen=None, days=(-5, 300), hs=hashes.SHA256()):
    b = cx.CertificateBuilder().subject_name(cx.Name([cx.NameAttribute(NameOID.COMMON_NAME, cn)]))
    b = b.issuer_name(cx.Name([cx.NameAttribute(NameOID.COMMON_NAME, issuer_cn)])).public_key(key.public_key())
    b = b.serial_number(random.getrandbits(64)).not_valid_before(NOW + datetime.timedelta(days=days[0])).not_valid_after(NOW + datetime.timedelta(days=days[1]))
    if ca: b = b.add_extension(cx.BasicConstraints(True, pathlen), True)
    if san: b = b.add_extension(cx.SubjectAlternativeName(san), False)
    return b.sign(issuer_key, hs)
def der(c): return c.public_bytes(serialization.Encoding.DER)
def pem(*cs): return b"".join(c.public_bytes(serialization.Encoding.PEM) for c in cs)
def cmsg(*cs):
    body = b"".join(len(der(c)).to_bytes(3, "big") + der(c) + b"\0\0" for c in cs)
    return b"\0" + len(body).to_bytes(3, "big") + body
CVCTX = b" " * 64 + b"TLS 1.3, server CertificateVerify\0"
def chk(roots, msg, host, sigalg=0, sig=b"", th=b"\0" * 32):
    pf = os.path.join(T, "roots.pem"); open(pf, "wb").write(roots)
    r = run("c", bytes([len(pf)]) + pf.encode() + b"\0" + bytes([len(host)]) + host.encode() + b"\0" + sigalg.to_bytes(2, "big") + len(sig).to_bytes(2, "big") + sig + bytes([len(th)]) + th + msg).stdout
    return (r[0] - 256 if r[0] > 127 else r[0]), r[1]
def sign_cv(key, th, sigalg):
    m = CVCTX + th
    if sigalg == 0x0804: return key.sign(m, padding.PSS(padding.MGF1(hashes.SHA256()), 32), hashes.SHA256())
    if sigalg == 0x0805: return key.sign(m, padding.PSS(padding.MGF1(hashes.SHA384()), 48), hashes.SHA384())
    return key.sign(m, ec.ECDSA(hashes.SHA256() if sigalg == 0x0403 else hashes.SHA384()))
def chain(kroot, kint, kleaf, san=None, hs=hashes.SHA256(), **kw):
    rk, ik, lk = mkkey(kroot), mkkey(kint), mkkey(kleaf)
    root = mkcert("Root", rk, "Root", rk, ca=True, hs=hs)
    inter = mkcert("Inter", ik, "Root", rk, ca=True, pathlen=0, hs=hs)
    leaf = mkcert("leaf", lk, "Inter", ik, san=san or [cx.DNSName("example.test")], hs=hs, **kw)
    return rk, ik, lk, root, inter, leaf
ok = True
for kr, ki, kl, sa, h in (("rsa", "rsa", "rsa", 0x0804, hashes.SHA256()), ("rsa", "rsa", "rsa", 0x0805, hashes.SHA384()),
                          ("p256", "p256", "p256", 0x0403, hashes.SHA256()), ("p384", "p384", "p384", 0x0503, hashes.SHA384()),
                          ("rsa", "p256", "p384", 0x0503, hashes.SHA512()), ("p384", "rsa", "rsa", 0x0804, hashes.SHA384())):
    rk, ik, lk, root, inter, leaf = chain(kr, ki, kl, hs=h)
    th = os.urandom(random.choice((32, 48))); sig = sign_cv(lk, th, sa)
    r = chk(pem(root), cmsg(leaf, inter), "example.test", sa, sig, th)
    ok &= r == (0, 1)
    ok &= chk(pem(root), cmsg(leaf, inter), "example.test", sa, sig, os.urandom(len(th))) == (0, 0)
check("catena foglia/intermedio/radice + CertificateVerify (RSA, P-256, P-384, firme miste)", ok)
rk, ik, lk, root, inter, leaf = chain("rsa", "rsa", "rsa")
other = mkcert("Root", mkkey("rsa"), "Root", mkkey("rsa"), ca=True)
t = bytearray(der(leaf)); t[200] ^= 1
bad_leaf = cx.load_der_x509_certificate(bytes(t)) if False else None
def mm(*ders):
    body = b"".join(len(d).to_bytes(3, "big") + d + b"\0\0" for d in ders)
    return b"\0" + len(body).to_bytes(3, "big") + body
ok = chk(pem(root), cmsg(leaf, inter), "example.test")[0] == 0
ok &= chk(pem(root), cmsg(leaf, inter), "altro.test")[0] == -9
ok &= chk(pem(other), cmsg(leaf, inter), "example.test")[0] == -8
ok &= chk(pem(root), cmsg(leaf), "example.test")[0] == -8                 # manca l'intermedio
ok &= chk(pem(root, other), cmsg(leaf, inter), "example.test")[0] == 0     # piu' radici
ok &= chk(pem(root), mm(bytes(t), der(inter)), "example.test")[0] == -8    # certificato alterato
ok &= chk(b"", cmsg(leaf, inter), "example.test")[0] == -11
check("rifiuti: nome errato, radice sconosciuta, intermedio mancante, certificato alterato, nessuna radice", ok)
rk = mkkey("p256"); root = mkcert("Root", rk, "Root", rk, ca=True)
def one(san, host, **kw):
    lk = mkkey("p256"); lf = mkcert("l", lk, "Root", rk, san=san, **kw)
    return chk(pem(root), cmsg(lf), host)[0]
ok = one([cx.DNSName("*.example.test")], "www.example.test") == 0
ok &= one([cx.DNSName("*.example.test")], "example.test") == -9
ok &= one([cx.DNSName("*.example.test")], "a.b.example.test") == -9
ok &= one([cx.DNSName("WWW.Example.TEST")], "www.example.test") == 0
ok &= one([cx.DNSName("a.test"), cx.DNSName("b.test")], "b.test") == 0
ok &= one([cx.IPAddress(ipaddress.ip_address("127.0.0.1"))], "127.0.0.1") == 0
ok &= one([cx.IPAddress(ipaddress.ip_address("127.0.0.1"))], "127.0.0.2") == -9
ok &= one([cx.DNSName("example.test")], "127.0.0.1") == -9
check("nomi: SAN DNS, jolly sul primo livello, maiuscole, SAN IP", ok)
ok = one(None, "example.test") in (-9,)
ok &= one([cx.DNSName("example.test")], "example.test", days=(-300, -10)) == -8   # scaduto
ok &= one([cx.DNSName("example.test")], "example.test", days=(10, 300)) == -8     # non ancora valido
ok &= one([cx.DNSName("example.test")], "example.test", hs=hashes.SHA384()) == 0
check("validita' (scaduto, futuro) e foglia senza SAN", ok)
lk = mkkey("p256"); ik = mkkey("p256")
nc = mkcert("Inter", ik, "Root", rk, ca=False)                                    # intermedio non CA
lf = mkcert("l", lk, "Inter", ik, san=[cx.DNSName("example.test")])
check("intermedio senza basicConstraints CA rifiutato", chk(pem(root), cmsg(lf, nc), "example.test")[0] == -8)
try:
    bundle = open(os.path.join(G, "..", "rootfs/etc/ssl/certs/ca-certificates.crt"), "rb").read()   # quello che va in FrogOS
    rk = mkkey("p256"); root = mkcert("Root", rk, "Root", rk, ca=True); lk = mkkey("p256")
    lf = mkcert("l", lk, "Root", rk, san=[cx.DNSName("example.test")])
    nb = bundle.count(b"BEGIN CERT")
    check(f"deposito reale di radici ({nb} certificati) caricato, radice nostra in fondo", nb < 400 and chk(bundle + pem(root), cmsg(lf), "example.test")[0] == 0)
    check("il deposito reale non fida della nostra radice", chk(bundle, cmsg(lf), "example.test")[0] == -8)
except FileNotFoundError:
    pass
if __name__ == "__main__":
    sys.exit(0 if all(res) else 1)
