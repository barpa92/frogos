#!/usr/bin/env python3
"""Tabelle del decodificatore AAC (girino/aac.asm e il suo modello tools/aac/aacc.c).

  python3 tools/aac/aacgen.py FFSRC

FFSRC e' una cartella con alcuni file di libavcodec di FFmpeg (aactab.c, aacsbrdata.h,
aacsbr_common.c, sbrdsp_template.c, aacpsdata.c): da li' si prendono solo i dati della norma
ISO/IEC 14496-3 (codici di Huffman, bande dei fattori di scala, finestra dei QMF, tabella del
rumore dell'SBR), che sono numeri e non codice. Il resto (finestre seno e KBD, fattori di
rotazione delle trasformate, 2^(x/4), coefficienti del TNS) si calcola qui in doppia precisione.

Scrive tools/aac/aactab.h (per il modello in C) e girino/aactab.inc (per NASM): stessi numeri,
stessi bit.
"""
import math, os, re, struct, sys

T = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(T))
src = sys.argv[1] if len(sys.argv) > 1 else os.environ.get("FFSRC", "")

def read(name):
    for n in (name, name.replace("/", "_")):
        p = os.path.join(src, n)
        if os.path.exists(p):
            return open(p).read()
    raise SystemExit("manca %s in %s" % (name, src))

def carray(text, name):
    m = re.search(r"\b%s\)?\s*\[[^\]]*\]\s*(?:\[[^\]]*\]\s*)*=\s*\{(.*?)\};" % re.escape(name), text, re.S)
    if not m:
        raise SystemExit("tabella %s non trovata" % name)
    body = re.sub(r"/\*.*?\*/", "", m.group(1), flags=re.S)
    body = re.sub(r"//[^\n]*", "", body)
    body = re.sub(r"-Q31\(\s*", "Q31(-", body)
    body = re.sub(r"Q31\(([^)]*)\)", r"\1", body)
    body = body.replace("--", "")
    vals = [v.strip() for v in re.split(r"[,{}\s]+", body) if v.strip()]
    return vals

def ints(vals):
    return [int(v, 0) for v in vals]

def floats(vals):
    return [float(v.rstrip("f")) for v in vals]

aactab = read("aactab.c")
sbrdata = read("aacsbrdata.h")
sbrcommon = read("aacsbr_common.c")
sbrdsp = read("sbrdsp_template.c")
psdata = read("aacpsdata.c")

C = []      # righe del file C
A = []      # righe del file NASM

def emit(name, ctype, vals, per=12):
    asmt = {"int8_t": "db", "uint8_t": "db", "int16_t": "dw", "uint16_t": "dw",
            "int32_t": "dd", "uint32_t": "dd", "double": "dq"}[ctype]
    C.append("static const %s %s[%d] = {" % (ctype, name, len(vals)))
    A.append("global %s" % name)
    A.append("align 16")
    A.append("%s:" % name)
    for i in range(0, len(vals), per):
        chunk = vals[i:i + per]
        if ctype == "double":
            C.append("    " + ", ".join(repr(float(v)) for v in chunk) + ",")
            A.append("    dq " + ", ".join("0x%016X" % struct.unpack("<Q", struct.pack("<d", v))[0] for v in chunk))
        else:
            C.append("    " + ", ".join(str(int(v)) for v in chunk) + ",")
            A.append("    %s %s" % (asmt, ", ".join(str(int(v)) for v in chunk)))
    C.append("};")

def tree(codes, lens, syms=None):
    """albero binario: nodo i = (figlio0, figlio1); figlio >= 0 nodo interno, < 0 foglia ~simbolo"""
    if syms is None:
        syms = list(range(len(codes)))
    nodes = [[None, None]]
    for code, ln, s in zip(codes, lens, syms):
        n = 0
        for b in range(ln - 1, -1, -1):
            bit = (code >> b) & 1
            if b == 0:
                assert nodes[n][bit] is None, "codice doppio"
                nodes[n][bit] = ~s
            else:
                if nodes[n][bit] is None:
                    nodes.append([None, None])
                    nodes[n][bit] = len(nodes) - 1
                n = nodes[n][bit]
                assert n >= 0
    out = []
    for a, b in nodes:
        out += [a if a is not None else ~0x3FFF, b if b is not None else ~0x3FFF]   # 0x3FFF: codice inesistente
    return out

def from_lengths(pairs, offset):
    """codici come ff_vlc_init_tables_from_lengths: in ordine, ciascuno il seguente nell'albero"""
    code = 0
    codes, lens, syms = [], [], []
    for sym, ln in pairs:
        codes.append(code >> (32 - ln))
        lens.append(ln)
        syms.append(sym + offset + 128)     # simboli sempre positivi: valore = simbolo - 128
        code += 1 << (32 - ln)
    return codes, lens, syms

# --- bande dei fattori di scala --------------------------------------------------------------
idx_names = {}
for kind, n in (("1024", 52), ("128", 16)):
    m = re.search(r"ff_swb_offset_%s\[\]\s*=\s*\{(.*?)\};" % kind, aactab, re.S)
    names = re.findall(r"swb_offset_\w+", re.sub(r"/\*.*?\*/", "", m.group(1), flags=re.S))
    flat = []
    for nm in names[:13]:
        v = ints(carray(aactab, nm))
        flat += v + [v[-1]] * (n - len(v))
    emit("swb_%s" % kind, "uint16_t", flat, 16)
emit("num_swb_1024", "uint8_t", ints(carray(aactab, "ff_aac_num_swb_1024")))
emit("num_swb_128", "uint8_t", ints(carray(aactab, "ff_aac_num_swb_128")))
emit("tns_max_1024", "uint8_t", ints(carray(aactab, "ff_tns_max_bands_1024")))
emit("tns_max_128", "uint8_t", ints(carray(aactab, "ff_tns_max_bands_128")))

# --- Huffman ---------------------------------------------------------------------------------
sfc = ints(carray(aactab, "ff_aac_scalefactor_code"))
sfb = ints(carray(aactab, "ff_aac_scalefactor_bits"))
emit("hcb_sf", "int16_t", tree(sfc, sfb), 16)
dims = {1: (4, 3, 1), 2: (4, 3, 1), 3: (4, 3, 0), 4: (4, 3, 0), 5: (2, 9, 4), 6: (2, 9, 4),
        7: (2, 8, 0), 8: (2, 8, 0), 9: (2, 13, 0), 10: (2, 13, 0), 11: (2, 17, 0)}
for cb in range(1, 12):
    codes = ints(carray(aactab, "codes%d" % cb))
    bits = ints(carray(aactab, "bits%d" % cb))
    emit("hcb%d" % cb, "int16_t", tree(codes, bits), 16)
    d, mod, off = dims[cb]
    vals = []
    for i in range(len(codes)):      # valori del gruppo: un byte ciascuno con segno
        if d == 4:
            v = [i // 27 % 3 - off, i // 9 % 3 - off, i // 3 % 3 - off, i % 3 - off]
        else:
            v = [i // mod - off, i % mod - off, 0, 0]
        vals.append(struct.unpack("<i", struct.pack("<4b", *v))[0])
    emit("cbv%d" % cb, "int32_t", vals, 8)

# SBR: 10 tabelle date per lunghezze
pairs = [tuple(ints(p)) for p in re.findall(r"\{\s*(\d+)\s*,\s*(\d+)\s*\}", re.search(
    r"sbr_huffman_tab\[\]\[2\]\s*=\s*\{(.*?)\};", sbrcommon, re.S).group(1))]
nb = ints(carray(sbrcommon, "sbr_huffman_nb_codes"))
offs = ints(carray(sbrcommon, "sbr_vlc_offsets"))
pos = 0
for i in range(10):
    c, l, s = from_lengths(pairs[pos:pos + nb[i]], offs[i])
    pos += nb[i]
    emit("hsbr%d" % i, "int16_t", tree(c, l, s), 16)
assert pos == len(pairs)

pairs = [tuple(ints(p)) for p in re.findall(r"\{\s*(\d+)\s*,\s*(\d+)\s*\}", re.search(
    r"aacps_huff_tabs\[\]\[2\]\s*=\s*\{(.*?)\};", psdata, re.S).group(1))]
nb = ints(carray(psdata, "huff_sizes"))
offs = ints(carray(psdata, "huff_offset"))
pos = 0
for i in range(10):
    c, l, s = from_lengths(pairs[pos:pos + nb[i]], offs[i])
    pos += nb[i]
    emit("hps%d" % i, "int16_t", tree(c, l, s), 16)
assert pos == len(pairs)

# --- finestre --------------------------------------------------------------------------------
def kbd(alpha, n):
    """meta' crescente della finestra Kaiser-Bessel derivata di lunghezza 2n"""
    def i0(x):
        s, t, k = 1.0, 1.0, 1
        while True:
            t *= (x / 2 / k) ** 2
            s += t
            k += 1
            if t < 1e-20 * s:
                return s
    a = alpha * math.pi
    w = [i0(a * math.sqrt(1 - (2.0 * j / n - 1) ** 2)) for j in range(n + 1)]
    tot = sum(w)
    out, acc = [], 0.0
    for j in range(n):
        acc += w[j]
        out.append(math.sqrt(acc / tot))
    return out

emit("win_sine1024", "double", [math.sin(math.pi / 2048 * (i + 0.5)) for i in range(1024)], 4)
emit("win_sine128", "double", [math.sin(math.pi / 256 * (i + 0.5)) for i in range(128)], 4)
emit("win_kbd1024", "double", kbd(4, 1024), 4)
emit("win_kbd128", "double", kbd(6, 128), 4)

# --- trasformate: DCT-IV di M punti con una FFT complessa di M/2 ----------------------------
def tw(M):
    pre, post = [], []
    for n in range(M // 2):
        a = -math.pi * (n + 0.25) / M
        pre += [math.cos(a), math.sin(a)]
        a = -math.pi * n / M
        post += [math.cos(a), math.sin(a)]
    return pre, post
for M in (1024, 128):
    pre, post = tw(M)
    emit("tw%d_pre" % M, "double", pre, 4)
    emit("tw%d_post" % M, "double", post, 4)
emit("fft_tw", "double", sum(([math.cos(-2 * math.pi * k / 512), math.sin(-2 * math.pi * k / 512)] for k in range(256)), []), 4)
emit("cos512", "double", [math.cos(2 * math.pi * j / 512) for j in range(512)], 4)

# --- quantizzazione e TNS --------------------------------------------------------------------
emit("pow2q", "double", [2.0 ** ((i - 256) / 4.0) for i in range(512)], 4)
tns = []
for res in (3, 4):
    for comp in (0, 1):
        ln = res - comp
        iq = ((1 << (res - 1)) - 0.5) / (math.pi / 2)
        iqm = ((1 << (res - 1)) + 0.5) / (math.pi / 2)
        row = []
        for v in range(16):
            t = v if v < (1 << (ln - 1)) else v - (1 << ln)
            row.append(math.sin(t / (iq if t >= 0 else iqm)) if v < (1 << ln) else 0.0)
        tns += row
emit("tns_coef", "double", tns, 4)     # [res-3][compress][valore], 16 ciascuna

# --- SBR -------------------------------------------------------------------------------------
emit("sbr_offset", "int8_t", ints(carray(sbrdata, "sbr_offset")), 16)
emit("sbr_qmfwin", "double", floats(carray(sbrdata, "sbr_qmf_window_us")), 4)
noise = floats(carray(sbrdsp, "AAC_RENAME(ff_sbr_noise_table)") if False else
               re.findall(r"Q31\(\s*([-0-9.]+)f\)", sbrdsp.split("ff_sbr_noise_table))[][2] = {")[1].split("};")[0]))
emit("sbr_noise", "double", noise[:1024], 4)

# --- PS -------------------------------------------------------------------------------------
emit("k_to_i_20", "int8_t", ints(carray(psdata, "ff_k_to_i_20")), 16)
emit("k_to_i_34", "int8_t", ints(carray(psdata, "ff_k_to_i_34")), 16)
s2, s1 = math.sqrt(2), math.sqrt(0.5)
ip_sin = [0, s1, 1, s1, 0, -s1, -1, -s1]
ip_cos = [1, s1, 0, -s1, -1, -s1, 0, s1]
pre, pim = [], []
for p0 in range(8):
    for p1 in range(8):
        for p2 in range(8):
            re = 0.25 * ip_cos[p0] + 0.5 * ip_cos[p1] + ip_cos[p2]
            im = 0.25 * ip_sin[p0] + 0.5 * ip_sin[p1] + ip_sin[p2]
            mag = 1 / math.hypot(im, re)
            pre.append(re * mag); pim.append(im * mag)
emit("ps_pd_re", "double", pre, 4)
emit("ps_pd_im", "double", pim, 4)
iidq = [0.05623413251903, 0.12589254117942, 0.19952623149689, 0.31622776601684,
        0.44668359215096, 0.63095734448019, 0.79432823472428, 1,
        1.25892541179417, 1.58489319246111, 2.23872113856834, 3.16227766016838,
        5.01187233627272, 7.94328234724282, 17.7827941003892,
        0.00316227766017, 0.00562341325190, 0.01, 0.01778279410039,
        0.03162277660168, 0.05623413251903, 0.07943282347243, 0.11220184543020,
        0.15848931924611, 0.22387211385683, 0.31622776601684, 0.39810717055350,
        0.50118723362727, 0.63095734448019, 0.79432823472428, 1,
        1.25892541179417, 1.58489319246111, 1.99526231496888, 2.51188643150958,
        3.16227766016838, 4.46683592150963, 6.30957344480193, 8.91250938133745,
        12.5892541179417, 17.7827941003892, 31.6227766016838, 56.2341325190349,
        100, 177.827941003892, 316.227766016837]
icc_invq = [1, 0.937, 0.84118, 0.60092, 0.36764, 0, -0.589, -1]
acos_icc = [0, 0.35685527, 0.57133466, 0.92614472, 1.1943263, math.pi / 2, 2.2006171, math.pi]
HA, HB = [], []
for c in iidq:
    c1 = s2 / math.sqrt(1 + c * c)
    c2 = c * c1
    for icc in range(8):
        al = 0.5 * acos_icc[icc]
        be = al * (c1 - c2) * s1
        HA += [c2 * math.cos(be + al), c1 * math.cos(be - al), c2 * math.sin(be + al), c1 * math.sin(be - al)]
        rho = max(icc_invq[icc], 0.05)
        al = 0.5 * math.atan2(2 * c * rho, c * c - 1)
        mu = c + 1 / c
        mu = math.sqrt(1 + (4 * rho * rho - 4) / (mu * mu))
        ga = math.atan(math.sqrt((1 - mu) / (1 + mu)))
        if al < 0: al += math.pi / 2
        HB += [s2 * math.cos(al) * math.cos(ga), s2 * math.sin(al) * math.cos(ga),
               -s2 * math.sin(al) * math.sin(ga), s2 * math.cos(al) * math.sin(ga)]
emit("ps_ha", "double", HA, 4)
emit("ps_hb", "double", HB, 4)
def proto(p, bands):
    out = []
    for q in range(bands):
        for n in range(8):
            if n < 7:
                th = 2 * math.pi * (q + 0.5) * (n - 6) / bands
                out += [p[n] * math.cos(th), p[n] * -math.sin(th)]
            else:
                out += [0.0, 0.0]
    return out
emit("ps_f20_0_8", "double", proto([0.00746082949812, 0.02270420949825, 0.04546865930473, 0.07266113929591,
                                    0.09885108575264, 0.11793710567217, 0.125], 8), 4)
emit("ps_f34_0_12", "double", proto([0.04081179924692, 0.03812810994926, 0.05144908135699, 0.06399831151592,
                                     0.07428313801106, 0.08100347892914, 0.08333333333333], 12), 4)
emit("ps_f34_1_8", "double", proto([0.01565675600122, 0.03752716391991, 0.05417891378782, 0.08417044116767,
                                    0.10307344158036, 0.12222452249753, 0.125], 8), 4)
emit("ps_f34_2_4", "double", proto([-0.05908211155639, -0.04871498374946, 0.0, 0.07778723915851,
                                    0.16486303567403, 0.23279856662996, 0.25], 4), 4)
fc20 = [-3, -1, 1, 3, 5, 7, 10, 14, 18, 22]
fc34 = [2, 6, 10, 14, 18, 22, 26, 30, 34, -10, -6, -2, 51, 57, 15, 21, 27, 33, 39, 45, 54, 66, 78, 42,
        102, 66, 78, 90, 102, 114, 126, 90]
links = [0.43, 0.75, 0.347]
qf, pf = [], []
for is34 in (0, 1):
    for k in range(50):
        if not is34:
            f = fc20[k] * 0.125 if k < 10 else k - 6.5
        else:
            f = fc34[k] / 24.0 if k < 32 else k - 26.5
        for m in range(3):
            th = -math.pi * links[m] * f
            qf += [math.cos(th), math.sin(th)]
        th = -math.pi * 0.39 * f
        pf += [math.cos(th), math.sin(th)]
emit("ps_qfract", "double", qf, 6)      # [is34][50][3][2]
emit("ps_phifract", "double", pf, 4)    # [is34][50][2]

hdr = ["/* generato da tools/aac/aacgen.py: non modificare */", "#include <stdint.h>"]
open(os.path.join(T, "aactab.h"), "w").write("\n".join(hdr + C) + "\n")
open(os.path.join(ROOT, "girino", "aactab.inc"), "w").write(
    "; generato da tools/aac/aacgen.py: non modificare\nsection .rodata\n" + "\n".join(A) + "\n")
print("tabelle scritte")
