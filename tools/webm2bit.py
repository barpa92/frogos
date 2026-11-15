# pacchetti Opus di un WebM (SimpleBlock della traccia 1 o 2 con audio) nel formato di opus_demo
import sys, struct
d = open(sys.argv[1], 'rb').read()
def vint(p, keep):
    b = d[p]; n = 1
    while not (b & (0x80 >> (n - 1))): n += 1
    v = b if keep else b & ((0x80 >> (n - 1)) - 1)
    for i in range(1, n): v = (v << 8) | d[p + i]
    return v, p + n
out = open(sys.argv[2], 'wb'); p = 0; npk = 0; preskip = 0
masters = {0x18538067, 0x1F43B675, 0x1654AE6B, 0xAE, 0xA0}
while p < len(d):
    i, p = vint(p, True); s, p = vint(p, False)
    if i in masters: continue
    if i == 0x63A2 and d[p:p+8] == b'OpusHead': preskip = struct.unpack('<H', d[p+10:p+12])[0]
    if i in (0xA3, 0xA1):
        t, q = vint(p, False)
        pk = d[q + 3:p + s]
        out.write(struct.pack('>II', len(pk), 0) + pk); npk += 1
    p += s
print(npk, preskip)
