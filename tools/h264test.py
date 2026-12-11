#!/usr/bin/env python3
"""h264test.py: prova il decodificatore H.264 di girino (girino --h264) bit per bit.

  python3 tools/h264test.py GIRINO [--gen] [--conf DIR] [NOMI...]

--gen   genera flussi con ffmpeg (codificatore libopenh264: Constrained Baseline, Main, High,
        CAVLC e CABAC, varie dimensioni, anche non multiple di 16) e confronta l'MD5 di ogni
        fotogramma con quello del decodificatore di ffmpeg;
--conf  prova i flussi di conformita' JVT (ITU-T H.264.1) estratti in DIR/NOME/: il flusso
        (.264 .26l .jsv .avc .h264 .jvt .bit) e lo YUV di riferimento (.yuv o simili),
        confrontati fotogramma per fotogramma. I flussi interlacciati e i profili non gestiti
        vengono contati a parte.
Senza opzioni fa --gen. Uscita: 0 se tutti i flussi provati sono identici.
"""
import hashlib, os, subprocess, sys, tempfile, glob

def girino_md5(girino, path):
    r = subprocess.run([girino, '--h264', path], capture_output=True, timeout=1800)
    lines = [l.split(', ') for l in r.stdout.decode().splitlines() if l.startswith('0, ')]
    return [(int(l[4]), l[5]) for l in lines], r.stderr.decode().strip(), r.returncode

def md5s(data, size):
    return [hashlib.md5(data[i:i + size]).hexdigest() for i in range(0, len(data) - size + 1, size)]

def compare(name, ours, ref, err):
    mine = [m for _, m in ours]
    if mine == ref:
        print('%s: uguale (%d fotogrammi) %s' % (name, len(ref), err.splitlines()[-1] if err else ''))
        return True
    first = next((i for i in range(min(len(mine), len(ref))) if mine[i] != ref[i]), min(len(mine), len(ref)))
    print('%s: DIVERSO (rif %d, noi %d fotogrammi, primo diverso %d) %s' % (name, len(ref), len(mine), first, err))
    return False

def gen(girino, tmp):
    ok = tot = 0
    sizes = [(176, 144), (352, 288), (640, 480), (330, 250), (854, 480)]
    for prof in ['constrained_baseline', 'main', 'high']:
        for coder in ['cavlc', 'cabac']:
            for (w, h) in sizes:
                name = 'o_%s_%s_%dx%d' % (prof, coder, w, h)
                f = os.path.join(tmp, name + '.h264')
                src = 'testsrc2=size=%dx%d:rate=25:duration=2' % (w, h)
                r = subprocess.run(['ffmpeg', '-v', 'error', '-y', '-f', 'lavfi', '-i', src, '-c:v', 'libopenh264',
                                    '-profile:v', prof, '-coder', coder, '-b:v', '%dk' % (w * h // 200),
                                    '-g', '25', f], capture_output=True)
                if r.returncode:
                    print('%s: ffmpeg non codifica (%s)' % (name, r.stderr.decode().strip()[:100]))
                    continue
                ref = subprocess.run(['ffmpeg', '-v', 'error', '-i', f, '-f', 'rawvideo', '-pix_fmt', 'yuv420p', '-'],
                                     capture_output=True).stdout
                ours, err, rc = girino_md5(girino, f)
                tot += 1
                fs = (w & ~1) * (h & ~1) * 3 // 2
                ok += compare(name, ours, md5s(ref, fs), err)
    return ok, tot

STREAM_EXT = ('.264', '.26l', '.jsv', '.avc', '.h264', '.jvt', '.bit')

def conf(girino, d, names):
    ok = tot = skip = 0
    for n in sorted(names or os.listdir(d)):
        p = os.path.join(d, n)
        if not os.path.isdir(p):
            continue
        streams = [f for f in glob.glob(p + '/**/*', recursive=True) if f.lower().endswith(STREAM_EXT)]
        yuvs = [f for f in glob.glob(p + '/**/*', recursive=True)
                if f.lower().endswith(('.yuv', '.qcif', '.cif')) and f not in streams]
        if not streams or not yuvs:
            continue
        ours, err, rc = girino_md5(girino, streams[0])
        if 'interlacciato' in err or 'non gestit' in err:
            print('%s: saltato (%s)' % (n, err.splitlines()[0]))
            skip += 1
            continue
        tot += 1
        if not ours:
            print('%s: DIVERSO (nessun fotogramma) %s' % (n, err))
            continue
        fs = ours[0][0]
        good = False
        for y in yuvs:
            ref = md5s(open(y, 'rb').read(), fs)
            if [m for _, m in ours] == ref:
                good = True
                break
        if good:
            ok += 1
            print('%s: uguale (%d fotogrammi) %s' % (n, len(ours), err.splitlines()[-1] if err else ''))
        else:
            compare(n, ours, ref, err)
    print('saltati (interlacciati o non gestiti): %d' % skip)
    return ok, tot

def main():
    a = sys.argv[1:]
    if not a:
        print(__doc__)
        return 2
    girino = os.path.abspath(a.pop(0))
    ok = tot = 0
    if '--conf' in a:
        i = a.index('--conf')
        d = a[i + 1]
        del a[i:i + 2]
        names = [x for x in a if not x.startswith('--')]
        o, t = conf(girino, d, names)
        ok += o
        tot += t
    if '--gen' in a or not any(x.startswith('--conf') for x in sys.argv):
        with tempfile.TemporaryDirectory() as tmp:
            o, t = gen(girino, tmp)
            ok += o
            tot += t
    print('identici: %d su %d' % (ok, tot))
    return 0 if ok == tot else 1

if __name__ == '__main__':
    sys.exit(main())
