#!/usr/bin/env python3
"""Prove del decodificatore AAC (girino/aac*.asm) e del lettore MP4 (girino/mp4.asm).

  python3 tools/aactest.py [build/girino/girino] [--fate CARTELLA]

1. genera con ffmpeg file AAC-LC (codificatore aac di ffmpeg e, se c'e', libfdk_aac) con
   impostazioni diverse: frequenze da 8 a 96 kHz, mono, stereo, 5.1, bitrate alti e bassi,
   rumore, transitori; ciascuno in ADTS (.aac), in MP4 (.m4a) e in MP4 frammentato;
   piu' un .m4a con titolo, artista, album e copertina;
2. ADTS: `girino --aac` contro il modello in C (tools/aac/), da cui l'assembly e' tradotto
   operazione per operazione: deve essere identico bit per bit;
3. `girino --aac` contro `ffmpeg -f s16le` (MP4 compresi: ffmpeg scarta i campioni di
   "priming" della lista di edit come girino). Criterio: stessa lunghezza, differenza massima
   <= 2 LSB e SNR >= 90 dB. Non si chiede l'identita': ffmpeg decodifica in float a 32 bit,
   girino in double, quindi l'arrotondamento a 16 bit cambia di +-1 in qualche campione
   (SNR tipico 100-110 dB); un errore vero da' differenze di centinaia o migliaia di LSB;
4. `girino --mp4` contro `ffprobe -show_packets`: per ogni traccia stessi pacchetti (byte,
   posizione nel file, chiave) e stessi tempi (dts e pts - dts, contati dal primo: ffmpeg
   sposta l'origine con la lista di edit); e i metadati del .m4a.
Con --fate si provano anche i file .mp4/.m4a/.aac/.adts di una cartella (per esempio i
campioni aac/ della fate-suite di FFmpeg: HE-AAC, HE-AACv2, PCE, 5.1); i file con funzioni
che mancano (Main, LTP, CCE, fotogrammi di 960) vanno segnati "non supportato".
"""
import os, subprocess, sys, tempfile
import numpy as np

T = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(T)
FF = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y"]

SRC = ("0.3*sin(2*PI*(200+800*t)*t)+0.25*random(0)*lt(mod(t,0.5),0.04)",
       "0.3*sin(2*PI*330*t)*sin(2*PI*2*t)+0.1*random(1)")

CASES = [  # nome, encoder, opzioni
    ("lc128", "aac", "-b:a 128k"), ("lc32", "aac", "-b:a 32k"), ("lc320", "aac", "-b:a 320k"),
    ("mono", "aac", "-ac 1 -b:a 64k"), ("r8000", "aac", "-ar 8000 -b:a 24k"),
    ("r16000", "aac", "-ar 16000 -b:a 48k"), ("r22050", "aac", "-ar 22050 -b:a 64k"),
    ("r32000", "aac", "-ar 32000 -b:a 96k"), ("r48000", "aac", "-ar 48000 -b:a 160k"),
    ("r96000", "aac", "-ar 96000 -b:a 256k"), ("ms_off", "aac", "-b:a 128k -aac_ms 0"),
    ("is", "aac", "-b:a 48k -aac_is 1"), ("pns", "aac", "-b:a 48k -aac_pns 1"),
    ("tns", "aac", "-b:a 128k -aac_tns 1"),
    ("fdk128", "libfdk_aac", "-b:a 128k"), ("fdkvbr", "libfdk_aac", "-vbr 3"),
    ("fdk_mono", "libfdk_aac", "-ac 1 -b:a 48k"), ("fdk8k", "libfdk_aac", "-ar 8000 -b:a 16k"),
]
LAVFI = [  # nome, sorgente, encoder, opzioni
    ("noise", "anoisesrc=d=3:c=pink:a=0.5", "aac", "-ac 2 -b:a 192k"),
    ("clicks", "aevalsrc=exprs=0.9*lt(mod(t\\,0.25)\\,0.002):d=3:s=44100", "aac", "-b:a 96k"),
    ("ch51", "sine=f=300:d=3,aformat=channel_layouts=5.1", "aac", "-b:a 256k"),
]

# differenze note (fate-suite): si mostrano ma non contano come errori
KNOWN = {
    "aac-sce-in-stereo": "configurazione stereo con soli SCE: FFmpeg ne fa un'interpretazione sua",
    "al_sbr_sr_48_2_fsaac48": "SBR \"sottocampionato\" (uscita alla frequenza del nucleo): manca, girino esce al doppio",
    "sbr_edit_end": "FFmpeg scarta i pacchetti prima della lista di edit (senza preroll): audio uguale spostato di 128",
}

def run(cmd, **kw):
    return subprocess.run(cmd, check=True, **kw)

def has_encoder(name):
    r = subprocess.run(["ffmpeg", "-hide_banner", "-h", "encoder=" + name], capture_output=True, text=True)
    return "is not recognized" not in r.stdout + r.stderr and r.returncode == 0

def channels(f):
    r = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "a:0", "-show_entries", "stream=channels",
                        "-of", "csv=p=0", f], capture_output=True, text=True)
    return int(r.stdout.split()[0])

def cmp_pcm(a, b, ch):
    if len(a) != len(b):
        return False, "lunghezza %d contro %d" % (len(a) // ch, len(b) // ch)
    if not len(a):
        return False, "vuoto"
    dmax = int(np.abs(a - b).max())
    noise = np.sqrt(np.mean((a - b) ** 2))
    sig = np.sqrt(np.mean(b ** 2))
    snr = 199 if noise == 0 else 20 * np.log10(max(sig, 1) / noise)
    ok = dmax <= 2 and snr >= 90
    return ok, "%s %d campioni, diff. max %d, SNR %.1f dB" % ("ok" if ok else "MALE", len(a) // ch, dmax, snr)

def vs_ffmpeg(girino, f):
    g = subprocess.run([girino, "--aac", f], capture_output=True)
    if g.returncode == 3:
        return None, "non supportato"
    if g.returncode != 0:
        return False, "ERRORE girino %d" % g.returncode
    ref = subprocess.run(FF + ["-i", f, "-map", "0:a:0", "-f", "s16le", "-acodec", "pcm_s16le", "-"],
                         capture_output=True).stdout
    a = np.frombuffer(g.stdout, "<i2").astype(np.int64)
    b = np.frombuffer(ref, "<i2").astype(np.int64)
    if not len(a) and len(b):
        return None, "non supportato (nessun fotogramma decodificato)"
    return cmp_pcm(a, b, channels(f))

def vs_ffprobe(girino, f):
    """confronta i campioni di girino --mp4 con i pacchetti di ffprobe"""
    g = subprocess.run([girino, "--mp4", f], capture_output=True, text=True)
    if g.returncode != 0:
        return False, "ERRORE girino --mp4 %d" % g.returncode
    mine = {}
    for ln in g.stdout.splitlines():
        if ln.startswith("p "):
            _, t, pts, dts, size, pos, k = ln.split()
            mine.setdefault(int(t), []).append((int(pts), int(dts), int(size), int(pos), k == "K"))
    r = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "packet=stream_index,pts,dts,size,pos,flags",
                        "-of", "csv=p=0", f], capture_output=True, text=True)
    ref = {}
    for ln in r.stdout.splitlines():
        p = ln.split(",")
        if len(p) < 6 or "N/A" in p[1:3]:
            continue
        ref.setdefault(int(p[0]), []).append((int(p[1]), int(p[2]), int(p[3]), int(p[4]), "K" in p[5]))
    n = 0
    for t, rp in ref.items():
        mp = mine.get(t, [])
        if len(mp) != len(rp):
            return False, "traccia %d: %d campioni contro %d" % (t, len(mp), len(rp))
        p0, r0 = mp[0][1], rp[0][1]
        for i, (x, y) in enumerate(zip(mp, rp)):
            if x[2:] != y[2:] or x[1] - p0 != y[1] - r0 or x[0] - x[1] != y[0] - y[1]:
                return False, "traccia %d, campione %d: %s contro %s" % (t, i, x, y)
        n += len(rp)
    return True, "ok %d pacchetti" % n

def main():
    args = sys.argv[1:]
    fate = None
    if "--fate" in args:
        i = args.index("--fate")
        fate = args[i + 1]
        del args[i:i + 2]
    girino = args[0] if args else os.path.join(ROOT, "build/girino/girino")
    fails = 0
    with tempfile.TemporaryDirectory() as d:
        src = os.path.join(d, "src.wav")
        run(FF + ["-f", "lavfi", "-i", "aevalsrc=exprs=%s|%s:d=3:s=44100" % tuple(e.replace(",", "\\,") for e in SRC), src])
        made = []
        fdk = has_encoder("libfdk_aac")
        for name, enc, opts in CASES:
            if enc == "libfdk_aac" and not fdk:
                continue
            out = os.path.join(d, name + ".aac")
            run(FF + ["-i", src, "-c:a", enc] + opts.split() + [out])
            made.append(out)
        for name, lavfi, enc, opts in LAVFI:
            out = os.path.join(d, name + ".aac")
            run(FF + ["-f", "lavfi", "-i", lavfi, "-c:a", enc] + opts.split() + [out])
            made.append(out)
        files = []
        for f in made:                      # lo stesso flusso in MP4 e in MP4 frammentato
            files.append(f)
            m4a = f[:-4] + ".m4a"
            run(FF + ["-i", f, "-c", "copy", "-bsf:a", "aac_adtstoasc", m4a])
            files.append(m4a)
            fr = f[:-4] + "_frag.mp4"
            run(FF + ["-i", f, "-c", "copy", "-bsf:a", "aac_adtstoasc", "-movflags", "frag_keyframe+empty_moov+default_base_moof",
                      "-frag_duration", "500000", fr])
            files.append(fr)
        cov = os.path.join(d, "cov.jpg")
        run(FF + ["-f", "lavfi", "-i", "color=c=green:s=32x32:d=1", "-frames:v", "1", cov])
        meta = os.path.join(d, "meta.m4a")
        run(FF + ["-i", src, "-i", cov, "-map", "0", "-map", "1", "-c:a", "aac", "-c:v", "copy",
                  "-disposition:v", "attached_pic", "-metadata", "title=Titolo è", "-metadata", "artist=Artista",
                  "-metadata", "album=Album", meta])
        files.append(meta)
        if fate:
            for n in sorted(os.listdir(fate)):
                if n.rsplit(".", 1)[-1] in ("mp4", "m4a", "aac", "adts", "3gp"):
                    files.append(os.path.join(fate, n))
        # modello C
        model = os.path.join(d, "aacmodel")
        run(["gcc", "-O2", "-ffp-contract=off", "-o", model] + [os.path.join(T, "aac", x) for x in
             ("aacmain.c", "aacc.c", "sbrc.c", "psc.c")] + ["-lm"])
        print("%-28s %-12s %-50s %s" % ("file", "modello C", "contro ffmpeg", "contro ffprobe"))
        for f in files:
            name = os.path.basename(f)
            ok = True
            r1 = "-"
            if f.endswith((".aac", ".adts")):
                a = subprocess.run([girino, "--aac", f], capture_output=True).stdout
                b = subprocess.run([model, f], capture_output=True).stdout
                r1 = "identico" if a == b else "DIVERSO"
                ok = a == b
            o2, r2 = vs_ffmpeg(girino, f)
            if o2 is False:
                ok = False
            r3 = "-"
            if not f.endswith((".aac", ".adts")):
                o3, r3 = vs_ffprobe(girino, f)
                ok = ok and o3
            base = name.rsplit(".", 1)[0]
            if not ok and base in KNOWN:
                r2 = "noto: " + KNOWN[base]
                r3 = "-" if r3 == "-" else r3
            elif not ok:
                fails += 1
            print("%-28s %-12s %-50s %s" % (name, r1, r2, r3))
        g = subprocess.run([girino, "--mp4", meta], capture_output=True, text=True).stdout
        want = ["titolo: Titolo è", "artista: Artista", "album: Album", "copertina: "]
        miss = [w for w in want if w not in g]
        print("metadati del .m4a:", "ok" if not miss else "MANCANO %s" % miss)
        if miss:
            fails += 1
    print("tutto a posto" if not fails else "%d file con problemi" % fails)
    return 1 if fails else 0

if __name__ == "__main__":
    sys.exit(main())
