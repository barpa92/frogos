#!/usr/bin/env python3
"""Crea un initramfs cpio "newc" (lo stesso formato di Linux) da una cartella.

uso: mkinitramfs.py CARTELLA USCITA.cpio
"""
import os, stat, sys


def entry(out, ino, name, mode, data=b""):
    name_b = name.encode() + b"\0"
    hdr = "070701" + "".join(f"{v:08X}" for v in (
        ino, mode, 0, 0, 1, 0, len(data), 0, 0, 0, 0, len(name_b), 0))
    out += hdr.encode() + name_b
    out += b"\0" * (-len(out) % 4)
    out += data
    out += b"\0" * (-len(out) % 4)


def main():
    root, dest = sys.argv[1], sys.argv[2]
    out = bytearray()
    ino = 1
    for dirpath, dirnames, filenames in sorted(os.walk(root)):
        dirnames.sort()
        rel = os.path.relpath(dirpath, root)
        if rel != ".":
            entry(out, ino, rel, stat.S_IFDIR | 0o755)
            ino += 1
        for f in sorted(filenames + [d for d in dirnames
                                     if os.path.islink(os.path.join(dirpath, d))]):
            path = os.path.join(dirpath, f)
            name = os.path.normpath(os.path.join(rel, f))
            st = os.lstat(path)
            if stat.S_ISLNK(st.st_mode):        # link simbolico: i dati sono la destinazione
                entry(out, ino, name, stat.S_IFLNK | 0o777, os.readlink(path).encode())
            else:
                with open(path, "rb") as fh:
                    entry(out, ino, name, stat.S_IFREG | (st.st_mode & 0o777), fh.read())
            ino += 1
    entry(out, 0, "TRAILER!!!", 0)
    out += b"\0" * (-len(out) % 512)
    with open(dest, "wb") as fh:
        fh.write(out)


if __name__ == "__main__":
    main()
