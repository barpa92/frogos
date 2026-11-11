#!/usr/bin/env python3
"""Crea un pacchetto .apk (formato apk-tools v2) senza gli strumenti di Alpine.

    mkapk.py NOME VERSIONE CARTELLA USCITA.apk [--post-install SCRIPT]

Un .apk e' la concatenazione di due archivi tar compressi con gzip:
  - controllo: .PKGINFO (e gli script), senza i blocchi finali del tar;
  - dati: i file, ognuno con l'intestazione pax APK-TOOLS.checksum.SHA1.
Non e' firmato: si installa con  apk add --allow-untrusted FILE.apk
"""
import gzip, hashlib, io, os, sys, tarfile, time

def tar_bytes(members, cut=False):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w", format=tarfile.PAX_FORMAT) as t:
        for info, data in members:
            t.addfile(info, io.BytesIO(data) if data is not None else None)
    raw = buf.getvalue()
    if cut:                                 # via i blocchi di fine archivio
        raw = raw.rstrip(b"\0")
        raw += b"\0" * (-len(raw) % 512)
    return raw

def gz(raw):
    out = io.BytesIO()
    with gzip.GzipFile(fileobj=out, mode="wb", mtime=0) as g:
        g.write(raw)
    return out.getvalue()

def main():
    name, ver, root, out = sys.argv[1:5]
    post = None
    if "--post-install" in sys.argv:
        post = open(sys.argv[sys.argv.index("--post-install") + 1], "rb").read()
    now = int(time.time())
    members, size = [], 0
    for d, dirs, files in sorted(os.walk(root)):
        dirs.sort()
        rel = os.path.relpath(d, root)
        if rel != ".":
            ti = tarfile.TarInfo(rel + "/")
            ti.type, ti.mode, ti.mtime = tarfile.DIRTYPE, 0o755, now
            ti.uname = ti.gname = "root"
            members.append((ti, None))
        for f in sorted(files):
            p = os.path.join(d, f)
            ti = tarfile.TarInfo(os.path.normpath(os.path.join(rel, f)))
            ti.mtime, ti.uname, ti.gname = now, "root", "root"
            if os.path.islink(p):
                ti.type, ti.linkname, ti.mode = tarfile.SYMTYPE, os.readlink(p), 0o777
                ti.pax_headers = {"APK-TOOLS.checksum.SHA1":
                                  hashlib.sha1(os.readlink(p).encode()).hexdigest()}
                members.append((ti, None))
                continue
            data = open(p, "rb").read()
            ti.size, ti.mode = len(data), os.stat(p).st_mode & 0o7777
            ti.pax_headers = {"APK-TOOLS.checksum.SHA1": hashlib.sha1(data).hexdigest()}
            size += len(data)
            members.append((ti, data))
    data_gz = gz(tar_bytes(members))
    info = (f"pkgname = {name}\npkgver = {ver}\npkgdesc = Pacchetto di prova per Frog OS\n"
            f"url = https://example.org\nbuilddate = {now}\npackager = Frog OS\n"
            f"size = {size}\narch = x86_64\norigin = {name}\nlicense = MIT\n"
            f"datahash = {hashlib.sha256(data_gz).hexdigest()}\n").encode()
    ctrl = []
    ti = tarfile.TarInfo(".PKGINFO"); ti.size, ti.mode, ti.mtime = len(info), 0o644, now
    ctrl.append((ti, info))
    if post:
        ti = tarfile.TarInfo(".post-install"); ti.size, ti.mode, ti.mtime = len(post), 0o755, now
        ctrl.append((ti, post))
    open(out, "wb").write(gz(tar_bytes(ctrl, cut=True)) + data_gz)

main()
