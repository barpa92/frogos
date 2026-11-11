#!/usr/bin/env python3
"""Crea un repository apk (non firmato) da una cartella di pacchetti .apk:

    mkrepo.py CARTELLA_REPO pacchetto.apk [...]

Copia i pacchetti in CARTELLA_REPO/x86_64/ e scrive l'indice
APKINDEX.tar.gz, lo stesso file che apk scarica dai repository di Alpine.
Per ogni pacchetto l'indice riporta nome, versione, dimensioni e "C:", cioe'
lo SHA-1 del primo segmento gzip del pacchetto (quello di controllo).
Uso da Frog:  apk add --allow-untrusted -X http://10.0.2.2:8000/repo NOME
"""
import base64, gzip, hashlib, io, os, shutil, sys, tarfile, time, zlib


def control_segment(raw):
    """Il primo flusso gzip di un .apk non firmato: (byte compressi, tar)."""
    d = zlib.decompressobj(16 + zlib.MAX_WBITS)
    tar = d.decompress(raw)
    return raw[:len(raw) - len(d.unused_data)], tar


def pkginfo(tar):
    tar += b"\0" * 1024                     # il segmento non ha la fine del tar
    with tarfile.open(fileobj=io.BytesIO(tar)) as t:
        text = t.extractfile(".PKGINFO").read().decode()
    info = {}
    for line in text.splitlines():
        if " = " in line:
            k, v = line.split(" = ", 1)
            info.setdefault(k, v)
    return info


def main():
    repo, apks = sys.argv[1], sys.argv[2:]
    arch = os.path.join(repo, "x86_64")
    os.makedirs(arch, exist_ok=True)
    entries = []
    for apk in apks:
        raw = open(apk, "rb").read()
        seg, tar = control_segment(raw)
        i = pkginfo(tar)
        name = f"{i['pkgname']}-{i['pkgver']}.apk"
        shutil.copy(apk, os.path.join(arch, name))
        csum = base64.b64encode(hashlib.sha1(seg).digest()).decode()
        entries.append("\n".join([
            "C:Q1" + csum, "P:" + i["pkgname"], "V:" + i["pkgver"], "A:" + i.get("arch", "x86_64"),
            f"S:{len(raw)}", "I:" + i.get("size", "0"), "T:" + i.get("pkgdesc", ""),
            "U:" + i.get("url", ""), "L:" + i.get("license", ""), "o:" + i.get("origin", i["pkgname"]),
            "t:" + i.get("builddate", "0")]) + "\n")
    index = ("\n".join(entries) + "\n").encode()
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w", format=tarfile.USTAR_FORMAT) as t:
        for fname, data in (("DESCRIPTION", b"Repository di prova di Frog OS\n"), ("APKINDEX", index)):
            ti = tarfile.TarInfo(fname)
            ti.size, ti.mode, ti.mtime = len(data), 0o644, int(time.time())
            t.addfile(ti, io.BytesIO(data))
    with open(os.path.join(arch, "APKINDEX.tar.gz"), "wb") as f:
        with gzip.GzipFile(fileobj=f, mode="wb", mtime=0) as g:
            g.write(buf.getvalue())


main()
