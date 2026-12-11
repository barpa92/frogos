#!/usr/bin/env python3
"""Prove del decodificatore FLAC di girino (girino/flac.asm), come tools/mp3test.py.

  python3 tools/flactest.py [build/girino/girino]

Genera con ffmpeg file FLAC con impostazioni diverse (8/16/24 bit, mono, stereo, 6 canali,
livelli di compressione 0-12, blocchi piccoli e grandi, LPC fino a 32, Rice a 5 bit, silenzio,
rumore, onde quadre, frequenze diverse) e li decodifica con `raganella --flac` (i campioni veri,
int32, tutti i canali): devono essere identici bit per bit a ffmpeg. Poi `raganella --pcm`
(quello che si suona: s16, al piu' 2 canali) contro ffmpeg, e `raganella --pcm FILE MS` (dopo
una ricerca) contro la coda giusta. Raganella e' girino lanciato con un altro nome: lo script
crea un link temporaneo.
"""
import os, subprocess, sys, tempfile
import numpy as np

T = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(T)
SRC = "0.4*sin(2*PI*(200+900*t)*t)+0.2*random(0)*lt(mod(t,0.5),0.05)"

CASES = [  # nome, ingresso lavfi, opzioni di ffmpeg
    ("s16", None, "-sample_fmt s16"),
    ("s16_l0", None, "-sample_fmt s16 -compression_level 0"),
    ("s16_l12", None, "-sample_fmt s16 -compression_level 12"),
    ("s16_mono", None, "-sample_fmt s16 -ac 1"),
    ("s24", None, "-sample_fmt s32 -bits_per_raw_sample 24"),
    ("s24_l8", None, "-sample_fmt s32 -bits_per_raw_sample 24 -compression_level 8"),
    ("s16_bs256", None, "-sample_fmt s16 -frame_size 256"),
    ("s16_bs16k", None, "-sample_fmt s16 -frame_size 16384"),
    ("s16_lpc32", None, "-sample_fmt s16 -lpc_type cholesky -lpc_passes 2 -max_prediction_order 32 -exact_rice_parameters 1"),
    ("s16_fixed", None, "-sample_fmt s16 -lpc_type fixed"),
    ("s16_nolpc", None, "-sample_fmt s16 -lpc_type none"),
    ("s16_indep", None, "-sample_fmt s16 -ch_mode indep"),
    ("s16_ls", None, "-sample_fmt s16 -ch_mode left_side"),
    ("s16_rs", None, "-sample_fmt s16 -ch_mode right_side"),
    ("s16_ms", None, "-sample_fmt s16 -ch_mode mid_side"),
    ("s16_8k", None, "-sample_fmt s16 -ar 8000"),
    ("s16_96k", None, "-sample_fmt s16 -ar 96000"),
    ("s16_22k", None, "-sample_fmt s16 -ar 22050"),
    ("noise", "anoisesrc=d=2:c=white:a=0.9", "-sample_fmt s16 -ac 2"),
    ("noise24", "anoisesrc=d=2:c=pink:a=0.7", "-sample_fmt s32 -bits_per_raw_sample 24 -ac 2"),
    ("silence", "anullsrc=r=44100:cl=stereo:d=2", "-sample_fmt s16"),
    ("square", "aevalsrc=exprs=0.95*sgn(sin(2*PI*50*t)):d=2:s=44100", "-sample_fmt s16"),
    ("ch6", "aevalsrc=exprs=0.3*sin(2*PI*220*t)|0.3*sin(2*PI*330*t)|0.2*random(0)|0.1*sin(2*PI*55*t)|0.3*sin(2*PI*440*t)|0.3*sin(2*PI*550*t):d=2:s=48000", "-sample_fmt s16"),

]


def run(cmd, **kw):
    return subprocess.run(cmd, check=True, **kw)


def probe(f, what):
    r = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "stream=" + what, "-of", "csv=p=0", f],
                       capture_output=True, text=True).stdout.split()[0]
    return int(r) if r.isdigit() else 0


def main():
    girino = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "build/girino/girino"))
    fails = 0
    with tempfile.TemporaryDirectory() as d:
        rag = os.path.join(d, "raganella")
        os.symlink(girino, rag)
        ff = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y"]
        src = os.path.join(d, "src.wav")
        run(ff + ["-f", "lavfi", "-i", "aevalsrc=exprs=%s|%s:d=3:s=44100" % (SRC.replace(",", "\\,"), SRC.replace(",", "\\,").replace("random(0)", "random(1)")), src])
        print("%-11s %-5s %-24s %-22s %s" % ("file", "bit", "bit per bit (int32)", "--pcm (s16)", "ricerca"))
        for name, lavfi, opts in CASES:
            out = os.path.join(d, name + ".flac")
            inp = ["-i", src] if lavfi is None else ["-f", "lavfi", "-i", lavfi]
            try:
                run(ff + inp + ["-c:a", "flac"] + opts.split() + [out])
            except subprocess.CalledProcessError:
                print("%-11s (ffmpeg non lo sa fare, saltato)" % name)
                continue
            ch = probe(out, "channels")
            bps = probe(out, "bits_per_raw_sample") or 16
            # 1. campioni veri: ffmpeg in s32 (il campione spostato in alto) contro --flac
            ref = subprocess.run(ff + ["-i", out, "-f", "s32le", "-acodec", "pcm_s32le", "-"], capture_output=True).stdout
            b = np.frombuffer(ref, "<i4").astype(np.int64) >> (32 - bps)
            g = subprocess.run([rag, "--flac", out], capture_output=True)
            a = np.frombuffer(g.stdout, "<i4").astype(np.int64)
            if g.returncode != 0:
                r1 = "ERRORE %d" % g.returncode
            elif len(a) != len(b):
                r1 = "lunghezza %d/%d" % (len(a) // ch, len(b) // ch)
            elif (a != b).any():
                r1 = "DIVERSO (%d campioni)" % int((a != b).sum())
            else:
                r1 = "identico"
            # 2. quello che si suona: s16, i primi 2 canali
            oc = min(ch, 2)
            pan = [] if ch <= 2 else ["-af", "pan=stereo|c0=c0|c1=c1"]
            ref16 = subprocess.run(ff + ["-i", out] + pan + ["-f", "s16le", "-acodec", "pcm_s16le", "-"], capture_output=True).stdout
            b16 = np.frombuffer(ref16, "<i2").astype(np.int64)
            g = subprocess.run([rag, "--pcm", out], capture_output=True)
            a16 = np.frombuffer(g.stdout, "<i2").astype(np.int64)
            if g.returncode != 0:
                r2 = "ERRORE %d" % g.returncode
            elif len(a16) != len(b16):
                r2 = "lunghezza %d/%d" % (len(a16) // oc, len(b16) // oc)
            else:
                dm = int(np.abs(a16 - b16).max()) if len(a16) else 0
                r2 = "identico" if dm == 0 else "diff. max %d" % dm
            # 3. ricerca a 1234 ms: la coda dal campione giusto
            rate = probe(out, "sample_rate")
            start = 1234 * rate // 1000
            g = subprocess.run([rag, "--pcm", out, "1234"], capture_output=True)
            a3 = np.frombuffer(g.stdout, "<i2").astype(np.int64)
            tail = b16[start * oc:]
            r3 = "giusta" if len(a3) == len(tail) and (a3 == tail).all() else "SBAGLIATA (%d/%d)" % (len(a3), len(tail))
            ok = r1 == "identico" and r2 == "identico" and r3 == "giusta"
            fails += not ok
            print("%-11s %-5d %-24s %-22s %s" % (name, bps, r1, r2, r3))
    print("tutto bene" if fails == 0 else "%d file con problemi" % fails)
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
