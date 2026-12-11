#!/usr/bin/env python3
"""Prove del decodificatore Vorbis di girino (girino/vorbis.asm), come tools/flactest.py.

  python3 tools/vorbistest.py [build/girino/girino]

Genera con ffmpeg (libvorbis) file Ogg Vorbis diversi: qualita' da -1 a 10, bitrate gestito,
mono, stereo e 3-8 canali, frequenze da 8 a 96 kHz, rumore, silenzio, onda quadra, impulsi
(blocchi corti), file brevissimi; poi WebM con audio Vorbis. Li decodifica con
`raganella --pcmraw` (tutti i canali, s16) e confronta con ffmpeg, sia con il decodificatore di
libvorbis sia con quello nativo di ffmpeg.

Criterio: Vorbis e' definito in virgola mobile e i decodificatori arrotondano in modo diverso
(libvorbis e ffmpeg lavorano in float a 32 bit, vorbis.asm in double); il risultato esatto
non esiste, quindi si chiede la stessa lunghezza, differenza massima di 1 LSB (su 16 bit)
contro entrambi e pochi campioni diversi (sono gli arrotondamenti vicini a mezzo LSB; fra
libvorbis e ffmpeg nativo la differenza e' la stessa). Si prova anche la ricerca
(`--pcm FILE 1234`: la coda giusta dal campione giusto, identica) e, con piu' di 2 canali,
che `--pcm` dia lo stereo mescolato della stessa lunghezza. Per gli Ogg anche girino (`<audio>`:
`girino --pcm FILE [ms]`) deve dare esattamente lo stesso PCM di `raganella --pcm`, anche dopo
la ricerca.

Lunghezze: vale la granule dell'ultima pagina Ogg (la specifica). Su file brevissimi (una sola
pagina audio) ffmpeg toglie 128 campioni in piu' alla fine: li' si chiede la granule e che
ffmpeg sia un prefisso del nostro (il nostro coincide con la sorgente). Nel WebM la fine viene da
DiscardPadding; il decodificatore libvorbis di ffmpeg nel WebM toglie anche 128 campioni
all'inizio (il primo blocco ha tempo -3 ms) mentre quello nativo no: per il WebM si confronta
con il nativo, che coincide con la sorgente.
"""
import os, struct, subprocess, sys, tempfile
import numpy as np

T = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(T)
SRC = "0.4*sin(2*PI*(200+900*t)*t)+0.2*random(0)*lt(mod(t,0.5),0.05)"
SRC2 = "0.3*sin(2*PI*330*t)*sin(2*PI*2*t)+0.1*random(1)"


def lavfi_multi(n, d=2, s=48000):
    ex = ["%.2f*sin(2*PI*%d*t)+0.05*random(%d)" % (0.1 + 0.05 * i, 110 * (i + 1), i) for i in range(n)]
    return "aevalsrc=exprs=%s:d=%d:s=%d" % ("|".join(e.replace(",", "\\,") for e in ex), d, s)


CASES = [  # nome, ingresso lavfi (None = la sorgente stereo), opzioni di ffmpeg
    ("q-1", None, "-q:a -1"), ("q0", None, "-q:a 0"), ("q2", None, "-q:a 2"), ("q4", None, "-q:a 4"),
    ("q6", None, "-q:a 6"), ("q8", None, "-q:a 8"), ("q10", None, "-q:a 10"),
    ("b64k", None, "-b:a 64k"), ("b320k", None, "-b:a 320k"),
    ("mono", None, "-ac 1 -q:a 3"), ("mono_q-1", None, "-ac 1 -q:a -1"),
    ("8k", None, "-ar 8000 -q:a 2"), ("11k", None, "-ar 11025 -q:a 3"), ("16k", None, "-ar 16000"),
    ("22k", None, "-ar 22050 -q:a 5"), ("32k", None, "-ar 32000"), ("48k", None, "-ar 48000 -q:a 7"),
    ("96k", None, "-ar 96000 -q:a 4"),
    ("noise", "anoisesrc=d=2:c=white:a=0.8", "-ac 2 -q:a 5"),
    ("pink_q10", "anoisesrc=d=2:c=pink:a=0.9", "-ac 2 -q:a 10"),
    ("silence", "anullsrc=r=44100:cl=stereo:d=2", "-q:a 3"),
    ("square", "aevalsrc=exprs=0.95*sgn(sin(2*PI*50*t)):d=2:s=44100", "-q:a 4"),
    ("clicks", "aevalsrc=exprs=0.9*lt(mod(t\\,0.25)\\,0.002):d=2:s=44100", "-q:a 4"),
    ("short", "aevalsrc=exprs=0.5*sin(2*PI*440*t):d=0.03:s=44100", "-q:a 4"),
    ("ch3", lavfi_multi(3), "-q:a 4"), ("ch4", lavfi_multi(4), "-q:a 4"), ("ch5", lavfi_multi(5), "-q:a 4"),
    ("ch6", lavfi_multi(6), "-q:a 4"), ("ch7", lavfi_multi(7), "-q:a 3"), ("ch8", lavfi_multi(8), "-q:a 3"),
]


def run(cmd, **kw):
    return subprocess.run(cmd, check=True, **kw)


def probe(f, what):
    r = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "a:0", "-show_entries", "stream=" + what,
                        "-of", "csv=p=0", f], capture_output=True, text=True).stdout.split()
    return int(r[0]) if r and r[0].isdigit() else 0


def ref(ff, f, dec, ch):
    out = subprocess.run(ff + ["-c:a", dec, "-i", f, "-f", "s16le", "-acodec", "pcm_s16le", "-"],
                         capture_output=True).stdout
    return np.frombuffer(out, "<i2").astype(np.int64).reshape(-1, ch)


def last_granule(f):
    d = open(f, "rb").read()
    p = 0; g = -1
    while p + 27 <= len(d) and d[p:p + 4] == b"OggS":
        g = struct.unpack("<q", d[p + 6:p + 14])[0]
        n = d[p + 26]
        p += 27 + n + sum(d[p + 27:p + 27 + n])
    return g


def compare(a, b, gran=-1):
    """a: nostro (campioni x canali, ordine di Vorbis), b: ffmpeg (il suo ordine): -> testo, ok"""
    note = ""
    if len(a) != len(b):
        if not (len(a) == gran and len(b) < len(a)):
            return "lunghezza %d/%d" % (len(a), len(b)), False
        note = " (granule %d, ffmpeg %d)" % (gran, len(b))
        a = a[:len(b)]
    ch = a.shape[1]
    perm = list(range(ch))
    if len(a) and np.abs(a - b).max() > 1:  # ffmpeg riordina i canali: si cerca quello corrispondente
        perm = []
        for c in range(ch):
            d = [np.abs(a[:, c] - b[:, k]).max() for k in range(ch)]
            perm.append(int(np.argmin(d)))
    if sorted(perm) != list(range(ch)):
        return "canali non corrispondenti", False
    d = np.abs(a - b[:, perm])
    dm = int(d.max()) if len(a) else 0
    nd = int((d > 0).sum())
    frac = nd / max(1, d.size)
    return "max %d, %d diversi%s" % (dm, nd, note), dm <= 1 and frac < 0.01


def main():
    girino = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "build/girino/girino"))
    fails = 0
    with tempfile.TemporaryDirectory() as d:
        rag = os.path.join(d, "raganella")
        os.symlink(girino, rag)
        ff = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y"]
        src = os.path.join(d, "src.wav")
        run(ff + ["-f", "lavfi", "-i", "aevalsrc=exprs=%s|%s:d=3:s=44100" % (SRC.replace(",", "\\,"), SRC2.replace(",", "\\,")), src])
        files = []
        for name, lavfi, opts in CASES:
            out = os.path.join(d, name + ".ogg")
            inp = ["-i", src] if lavfi is None else ["-f", "lavfi", "-i", lavfi]
            run(ff + inp + ["-c:a", "libvorbis"] + opts.split() + [out])
            files.append((name, out))
        for name, opts in [("webm", "-q:a 4"), ("webm_mono", "-ac 1 -q:a 2")]:
            out = os.path.join(d, name + ".webm")
            run(ff + ["-i", src, "-c:a", "libvorbis"] + opts.split() + [out])
            files.append((name, out))
        print("%-10s %-3s %-6s %-24s %-24s %-10s %s" % ("file", "ch", "Hz", "contro libvorbis", "contro ffmpeg", "ricerca", "altro"))
        for name, f in files:
            ch = probe(f, "channels")
            rate = probe(f, "sample_rate")
            g = subprocess.run([rag, "--pcmraw", f], capture_output=True)
            if g.returncode != 0 or len(g.stdout) % (2 * ch):
                print("%-10s ERRORE %d" % (name, g.returncode)); fails += 1; continue
            a = np.frombuffer(g.stdout, "<i2").astype(np.int64).reshape(-1, ch)
            gran = last_granule(f) if f.endswith(".ogg") else -1
            if f.endswith(".webm"):
                r1, ok1 = "- (vedi sopra)", True
            else:
                r1, ok1 = compare(a, ref(ff, f, "libvorbis", ch), gran)
            r2, ok2 = compare(a, ref(ff, f, "vorbis", ch), gran)
            # ricerca: --pcmraw FILE 1234 deve dare la coda esatta
            start = 1234 * rate // 1000
            g = subprocess.run([rag, "--pcmraw", f, "1234"], capture_output=True)
            s = np.frombuffer(g.stdout, "<i2").astype(np.int64).reshape(-1, ch)
            tail = a[start:]
            ok3 = len(s) == len(tail) and (s == tail).all()
            r3 = "giusta" if ok3 else "SBAGLIATA %d/%d" % (len(s), len(tail))
            r4, ok4 = "-", True
            if ch > 2:  # --pcm: lo stereo mescolato
                g = subprocess.run([rag, "--pcm", f], capture_output=True)
                m = np.frombuffer(g.stdout, "<i2").astype(np.int64)
                ok4 = len(m) == 2 * len(a) and np.abs(m).max() > 1000
                r4 = "ok" if ok4 else "NO (%d)" % len(m)
            if f.endswith(".ogg") and rate <= 48000:  # <audio> di girino (fino a 48 kHz): come Raganella
                for extra in ([], ["1234"]):
                    x = subprocess.run([girino, "--pcm", f] + extra, capture_output=True).stdout
                    y = subprocess.run([rag, "--pcm", f] + extra, capture_output=True).stdout
                    if x != y or (not x and not extra):
                        ok4 = False
                        r4 = "<audio> DIVERSO"
                if ok4 and r4 == "-":
                    r4 = "<audio> ok"
            ok = ok1 and ok2 and ok3 and ok4
            fails += not ok
            print("%-10s %-3d %-6d %-24s %-24s %-10s %s%s" % (name, ch, rate, r1, r2, r3, r4, "" if ok else "   <--"))
    print("tutto bene" if fails == 0 else "%d file con problemi" % fails)
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
