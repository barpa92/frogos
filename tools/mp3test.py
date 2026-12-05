#!/usr/bin/env python3
"""Prove del decodificatore MP3 di girino (girino/mp3.asm), come tools/imgtest.py per le immagini.

  python3 tools/mp3test.py [build/girino/girino]

1. genera con ffmpeg (libmp3lame) file con impostazioni diverse: MPEG-1/2/2.5, mono, stereo
   congiunto e no, CBR/VBR/ABR, senza riserva di bit, senza Xing, rumore, silenzio, onda quadra;
2. confronta mp3.asm con minimp3 in C (tools/mp3/, senza SIMD) fotogramma per fotogramma:
   deve essere identico bit per bit;
3. se c'e' girino: `girino --pcm FILE` (il PCM che suonerebbe <audio>) contro ffmpeg: stessa
   lunghezza (ritardo e riempimento del tag LAME tolti come fa ffmpeg) e differenza piccola
   (i due decodificatori arrotondano in modo diverso).
"""
import os, subprocess, sys, tempfile
import numpy as np

T = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(T)

SRC = ("0.3*sin(2*PI*(200+800*t)*t)+0.25*random(0)*lt(mod(t,0.5),0.04)",
       "0.3*sin(2*PI*330*t)*sin(2*PI*2*t)+0.1*random(1)")

CASES = [  # nome, opzioni di ffmpeg dopo l'ingresso
    ("cbr128", "-b:a 128k"), ("vbr0", "-q:a 0"), ("vbr9", "-q:a 9"), ("cbr320", "-b:a 320k"),
    ("cbr32", "-b:a 32k"), ("mono", "-ac 1 -b:a 64k"), ("48k", "-ar 48000 -b:a 192k"),
    ("32k", "-ar 32000 -b:a 96k"), ("22k", "-ar 22050 -b:a 64k"), ("24k_mono", "-ar 24000 -ac 1 -b:a 32k"),
    ("16k", "-ar 16000 -b:a 48k"), ("11k", "-ar 11025 -b:a 24k"), ("8k_mono", "-ar 8000 -ac 1 -b:a 16k"),
    ("12k", "-ar 12000 -b:a 32k"), ("stereo", "-b:a 128k -joint_stereo 0"), ("nores", "-b:a 128k -reservoir 0"),
    ("noxing", "-b:a 128k -write_xing 0 -id3v2_version 0"), ("abr", "-b:a 128k -abr 1"),
]

def run(cmd, **kw):
    return subprocess.run(cmd, check=True, **kw)

def main():
    girino = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "build/girino/girino")
    fails = 0
    with tempfile.TemporaryDirectory() as d:
        ff = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y"]
        src = os.path.join(d, "src.wav")
        run(ff + ["-f", "lavfi", "-i", "aevalsrc=exprs=%s|%s:d=4:s=44100" % tuple(e.replace(",", "\\,") for e in SRC), src])
        files = []
        for name, opts in CASES:
            out = os.path.join(d, name + ".mp3")
            run(ff + ["-i", src, "-c:a", "libmp3lame"] + opts.split() + [out])
            files.append(out)
        for name, lavfi, opts in [("noise", "anoisesrc=d=3:c=pink:a=0.5", "-ac 2 -b:a 256k"),
                                  ("silence", "anullsrc=r=44100:cl=stereo:d=2", "-b:a 128k"),
                                  ("square", "aevalsrc=exprs=0.95*sgn(sin(2*PI*50*t)):d=2:s=44100", "-b:a 192k")]:
            out = os.path.join(d, name + ".mp3")
            run(ff + ["-f", "lavfi", "-i", lavfi, "-c:a", "libmp3lame"] + opts.split() + [out])
            files.append(out)
        # riferimento C
        obj = os.path.join(d, "mp3.o")
        run(["nasm", "-f", "elf64", "-I", os.path.join(ROOT, "girino") + "/", "-o", obj, os.path.join(ROOT, "girino/mp3.asm")])
        cmp_ = os.path.join(d, "mp3cmp")
        run(["gcc", "-O2", "-ffp-contract=off", "-I", os.path.join(T, "mp3"), "-o", cmp_, os.path.join(T, "mp3/mp3cmp.c"), obj])
        print("%-10s %-32s %s" % ("file", "contro minimp3 (C)", "contro ffmpeg"))
        for f in files:
            name = os.path.basename(f)[:-4]
            r = subprocess.run([cmp_, f], capture_output=True, text=True)
            same = r.returncode == 0
            last = r.stdout.strip().splitlines()[-1]
            res1 = "identico" if same else "DIVERSO " + last
            res2 = "-"
            if os.path.exists(girino):
                g = subprocess.run([girino, "--pcm", f], capture_output=True)
                ch = int(subprocess.run(["ffprobe", "-v", "error", "-show_entries", "stream=channels", "-of", "csv=p=0", f],
                                        capture_output=True, text=True).stdout.split()[0])
                ref = subprocess.run(ff + ["-i", f, "-f", "s16le", "-acodec", "pcm_s16le", "-"], capture_output=True).stdout
                a = np.frombuffer(g.stdout, "<i2").astype(np.int64)
                b = np.frombuffer(ref, "<i2").astype(np.int64)
                if g.returncode != 0:
                    res2 = "ERRORE girino %d" % g.returncode
                elif len(a) != len(b):
                    res2 = "lunghezza %d contro %d" % (len(a) // ch, len(b) // ch)
                else:
                    dmax = int(np.abs(a - b).max()) if len(a) else 0
                    noise = np.sqrt(np.mean((a - b) ** 2)) if len(a) else 0
                    sig = np.sqrt(np.mean(b ** 2)) if len(b) else 0
                    snr = 99 if noise == 0 else 20 * np.log10(max(sig, 1) / noise)
                    ok = dmax <= 4 or snr > 60
                    res2 = "%s %d campioni, diff. max %d, SNR %.0f dB" % ("ok" if ok else "MALE", len(a) // ch, dmax, snr)
                    same = same and ok
            if not same: fails += 1
            print("%-10s %-32s %s" % (name, res1, res2))
    print("tutto a posto" if not fails else "%d file con problemi" % fails)
    return 1 if fails else 0

if __name__ == "__main__":
    sys.exit(main())
