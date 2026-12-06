"""Prova i decodificatori PNG/JPEG di Girino confrontandoli con PIL (pixel per pixel; JPEG entro 3 livelli)."""
import os, random, struct, subprocess, tempfile, zlib
from PIL import Image


def argb(im):
    im = im.convert("RGBA")
    w, h = im.size
    px = im.tobytes()
    out = bytearray()
    for i in range(0, len(px), 4):
        r, g, b, a = px[i:i + 4]
        out += struct.pack("<I", (a << 24) | (r << 16) | (g << 8) | b)
    return w, h, bytes(out)


def run(binary, path):
    p = subprocess.run([binary, "--img", path], capture_output=True)
    if p.returncode:
        return None
    w, h = struct.unpack("<II", p.stdout[:8])
    return w, h, p.stdout[8:]


def noise(rnd, w, h, mode):
    im = Image.new(mode, (w, h))
    im.frombytes(bytes(rnd.randrange(256) for _ in range(w * h * len(im.getbands()))))
    return im


def smooth(w, h):
    im = Image.new("RGB", (w, h))
    px = im.load()
    for y in range(h):
        for x in range(w):
            px[x, y] = (x * 255 // w, y * 255 // h, (x + y) * 255 // (w + h))
    return im


def chunk(t, d):
    return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))


def adam7(rnd, w, h, ch, ct):
    """PNG interlacciato Adam7 a 8 bit, con tutti i tipi di filtro."""
    pix = [[bytes(rnd.randrange(256) for _ in range(ch)) for _ in range(w)] for _ in range(h)]
    raw = b""
    X0, Y0, DX, DY = [0, 4, 0, 2, 0, 1, 0], [0, 0, 4, 0, 2, 0, 1], [8, 8, 4, 4, 2, 2, 1], [8, 8, 8, 4, 4, 2, 2]
    for p in range(7):
        prev = None
        for y in range(Y0[p], h, DY[p]):
            row = b"".join(pix[y][x] for x in range(X0[p], w, DX[p]))
            if not row:
                continue
            prev = prev or bytes(len(row))
            f = (y // DY[p]) % 5
            out = bytearray()
            for i, v in enumerate(row):
                a = row[i - ch] if i >= ch else 0
                b = prev[i]
                c = prev[i - ch] if i >= ch else 0
                if f == 0: pr = 0
                elif f == 1: pr = a
                elif f == 2: pr = b
                elif f == 3: pr = (a + b) // 2
                else:
                    pp = a + b - c
                    pa, pb, pc = abs(pp - a), abs(pp - b), abs(pp - c)
                    pr = a if pa <= pb and pa <= pc else (b if pb <= pc else c)
                out.append((v - pr) & 255)
            raw += bytes([f]) + bytes(out)
            prev = row
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, ct, 0, 0, 1))
            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


def run_all(binary):
    """-> lista di (nome, ok)"""
    rnd = random.Random(1)
    res = []
    d = tempfile.mkdtemp()

    def check(name, data=None, im=None, tol=0, **kw):
        path = f"{d}/{name}"
        if im is not None:
            im.save(path, **kw)
        else:
            open(path, "wb").write(data)
        ref = argb(Image.open(path))
        got = run(binary, path)
        ok = got is not None and got[:2] == ref[:2]
        if ok:                          # i pixel del tutto trasparenti valgono 0 (il colore non conta)
            clr = lambda b: b"".join(b[i:i + 4] if b[i + 3] else bytes(4) for i in range(0, len(b), 4))
            ref, got = (ref[0], ref[1], clr(ref[2])), (got[0], got[1], clr(got[2]))
            mx = max(abs(a - b) for a, b in zip(ref[2], got[2]))
            ok = mx <= tol
        res.append((name, ok))

    check("rgb.png", im=noise(rnd, 37, 23, "RGB"))
    check("rgba.png", im=noise(rnd, 31, 19, "RGBA"))
    check("gray.png", im=noise(rnd, 17, 13, "L"))
    check("la.png", im=noise(rnd, 17, 13, "LA"))
    check("pal16.png", im=smooth(40, 30).quantize(16))
    check("pal200.png", im=noise(rnd, 20, 20, "RGB").quantize(200))
    check("pal4.png", im=smooth(33, 9).quantize(4))
    check("1bit.png", im=noise(rnd, 33, 9, "L").convert("1"))
    check("stored.png", im=noise(rnd, 40, 40, "RGB"), compress_level=0)
    check("big.png", im=smooth(600, 400), compress_level=9)
    for n, (w, h, ch, ct) in enumerate([(37, 23, 3, 2), (5, 3, 4, 6), (1, 1, 3, 2), (100, 60, 1, 0), (9, 9, 2, 4)]):
        check(f"adam{n}.png", data=adam7(rnd, w, h, ch, ct))
    check("c444.jpg", im=smooth(100, 75), tol=3, quality=90, subsampling=0)
    check("n444.jpg", im=noise(rnd, 37, 23, "RGB"), tol=3, quality=95, subsampling=0)
    check("gray.jpg", im=smooth(50, 40).convert("L"), tol=3, quality=90)
    check("big.jpg", im=smooth(640, 480), tol=3, quality=80)
    check("c420.jpg", im=smooth(100, 75), tol=6, quality=90, subsampling=2)
    # JPEG progressivo (scansioni DC/AC, raffinamenti, EOBRUN, restart)
    check("p444.jpg", im=smooth(100, 75), tol=3, quality=90, subsampling=0, progressive=True)
    check("pn.jpg", im=noise(rnd, 37, 23, "RGB"), tol=3, quality=95, subsampling=0, progressive=True)
    check("p420.jpg", im=smooth(101, 77), tol=6, quality=85, subsampling=2, progressive=True)
    check("pgray.jpg", im=smooth(50, 41).convert("L"), tol=3, quality=90, progressive=True)
    check("pbig.jpg", im=smooth(640, 480), tol=6, quality=80, progressive=True, optimize=True)
    check("pri.jpg", im=smooth(90, 60), tol=6, quality=85, progressive=True, restart_marker_blocks=3)
    # GIF: tavolozze diverse, trasparenza, interlacciata, animata (si confronta il primo fotogramma)
    check("pal.gif", im=smooth(60, 40).quantize(64))
    check("noise.gif", im=noise(rnd, 37, 23, "RGB").quantize(256))
    check("two.gif", im=noise(rnd, 17, 9, "L").convert("1"))
    t = smooth(40, 30).quantize(16)
    t.info["transparency"] = 3
    check("trans.gif", im=t, transparency=3)
    check("inter.gif", im=smooth(41, 37).quantize(32), interlace=True)
    frames = [smooth(30, 20).quantize(8), noise(rnd, 30, 20, "RGB").quantize(8)]
    check("anim.gif", im=frames[0], save_all=True, append_images=frames[1:], duration=100, loop=0)
    # BMP e ICO
    check("rgb.bmp", im=noise(rnd, 37, 23, "RGB"))
    check("pal.bmp", im=smooth(33, 17).quantize(200))
    check("p4.bmp", im=smooth(31, 7).quantize(16), bits=4)
    check("one.bmp", im=noise(rnd, 35, 9, "L").convert("1"))
    check("png.ico", im=noise(rnd, 48, 48, "RGBA"), sizes=[(48, 48)])
    check("bmp.ico", im=noise(rnd, 32, 32, "RGBA"), sizes=[(32, 32)], bitmap_format="bmp")
    # WebP senza perdita (trasformazioni, cache, tavolozza) e con perdita (VP8, alfa)
    check("ll.webp", im=noise(rnd, 37, 23, "RGB"), lossless=True)
    check("lla.webp", im=noise(rnd, 31, 17, "RGBA"), lossless=True, exact=True)
    check("lls.webp", im=smooth(120, 80), lossless=True, method=6)
    check("llp.webp", im=smooth(64, 48).quantize(12).convert("RGB"), lossless=True)
    check("llbig.webp", im=smooth(400, 300), lossless=True, quality=100)
    # meta-codici (immagine di entropia): riquadri di rumore e di sfumatura (Instagram andava in crash)
    mix = smooth(256, 256)
    mix.paste(noise(rnd, 64, 64, "RGB"), (64, 0)); mix.paste(noise(rnd, 64, 64, "RGB"), (0, 64))
    mix.paste(noise(rnd, 64, 64, "RGB"), (192, 128)); mix.paste(noise(rnd, 64, 64, "RGB"), (128, 192))
    check("llmeta.webp", im=mix, lossless=True, method=6, quality=100)
    check("lossy.webp", im=smooth(100, 75), tol=3, quality=90)
    check("lossyn.webp", im=noise(rnd, 33, 21, "RGB"), tol=3, quality=80)
    a = smooth(60, 40).convert("RGBA")
    a.putalpha(Image.linear_gradient("L").resize((60, 40)))
    check("lossya.webp", im=a, tol=3, quality=90)
    return res


if __name__ == "__main__":
    import sys
    for n, ok in run_all(sys.argv[1] if len(sys.argv) > 1 else "build/rootfs/bin/girino"):
        print("ok  " if ok else "FAIL", n)
