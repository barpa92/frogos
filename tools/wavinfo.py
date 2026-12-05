#!/usr/bin/env python3
"""Analizza una registrazione dell'uscita audio di QEMU (-audiodev wav).

  python3 tools/wavinfo.py run/audio.wav [finestra_s]

Stampa durata, tratti con suono (soglia), buchi > 10 ms in mezzo al suono e la frequenza
dominante di ogni canale per finestre (FFT). Serve a verificare che FrogOS suoni davvero.
"""
import struct, sys
import numpy as np

def read_wav(path):
    """WAV PCM; tollera le dimensioni a zero che QEMU scrive solo alla chiusura."""
    d = open(path, "rb").read()
    assert d[:4] == b"RIFF" and d[8:12] == b"WAVE", "non e' un WAV"
    p, sr, ch, sw, data = 12, 44100, 2, 2, b""
    while p + 8 <= len(d):
        cid, ln = d[p:p+4], struct.unpack("<I", d[p+4:p+8])[0]
        if cid == b"fmt ":
            _, ch, sr, _, _, bits = struct.unpack("<HHIIHH", d[p+8:p+24]); sw = bits // 8
        elif cid == b"data":
            data = d[p+8:p+8+ln] if ln else d[p+8:]
            break
        p += 8 + ln + (ln & 1)
    data = data[:len(data) // (ch*sw) * ch * sw]
    return sr, ch, sw, data

def main():
    path = sys.argv[1]
    win = float(sys.argv[2]) if len(sys.argv) > 2 else 1.0
    sr, ch, sw, raw = read_wav(path)
    if sw == 2:
        a = np.frombuffer(raw, "<i2").astype(np.float64) / 32768
    elif sw == 1:
        a = (np.frombuffer(raw, "u1").astype(np.float64) - 128) / 128
    else:
        a = np.frombuffer(raw, "<i4").astype(np.float64) / 2**31
    a = a.reshape(-1, ch)
    n = len(a)
    print(f"{path}: {sr} Hz, {ch} canali, {sw*8} bit, {n/sr:.3f} s")
    lvl = np.abs(a).max(axis=1)
    on = lvl > 0.003
    if not on.any():
        print("SILENZIO: nessun campione sopra la soglia")
        return 1
    idx = np.nonzero(on)[0]
    print(f"suono da {idx[0]/sr:.3f} s a {idx[-1]/sr:.3f} s, picco {lvl.max():.3f}")
    # buchi: tratti consecutivi silenziosi > 10 ms tra il primo e l'ultimo campione con suono
    gaps, start = [], None
    for i in range(idx[0], idx[-1]):
        if not on[i]:
            if start is None: start = i
        elif start is not None:
            if i - start > sr // 100: gaps.append((start / sr, (i - start) / sr))
            start = None
    print(f"buchi > 10 ms: {len(gaps)}" + "".join(f"\n  a {t:.3f} s lungo {d*1000:.0f} ms" for t, d in gaps[:10]))
    step = int(sr * win)
    for s in range(idx[0], idx[-1], step):
        seg = a[s:s + step]
        if len(seg) < 256: break
        out = []
        for c in range(ch):
            x = seg[:, c] * np.hanning(len(seg))
            f = np.abs(np.fft.rfft(x))
            k = int(f[1:].argmax()) + 1
            rms = np.sqrt((seg[:, c] ** 2).mean())
            out.append(f"c{c} {k*sr/len(seg):7.1f} Hz rms {rms:.3f}")
        print(f"{s/sr:7.2f} s  " + "  ".join(out))
    return 0

if __name__ == "__main__":
    sys.exit(main())
