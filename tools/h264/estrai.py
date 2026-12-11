#!/usr/bin/env python3
# estrai.py SPEC.txt > tab.h: estrae le tabelle grandi dalla specifica H.264 (ITU-T H.264 V16, 06/2026)
# convertita in testo con "pdftotext -layout". Le tabelle piccole sono scritte a mano in h264c.c.
import re, sys

L = open(sys.argv[1]).read().replace('−', '-').split('\n')

def find(title, nth=1):
    return [i for i, l in enumerate(L) if title in l][nth]

def ints(l):
    t = l.split()
    try:
        return [int(x) for x in t]
    except ValueError:
        return None

out = []
# --- Table 9-5: coeff_token (6 colonne di codici) ---
s = find('Table 9-5 – coeff_token mapping')
codes = {}
for l in L[s:s + 200]:
    if l.startswith('9.2.2'):
        break
    m = re.match(r'\s*([0-3])\s+(\d+)\s{2,}(.*)$', l)
    if not m:
        continue
    cols = re.split(r'\s{2,}', m.group(3).strip())
    if len(cols) != 6:
        continue
    codes[(int(m.group(1)), int(m.group(2)))] = [c.replace(' ', '') for c in cols]
assert len(codes) == 62, len(codes)
out.append('/* Tabella 9-5: coeff_token, [colonna nC 0..5][TrailingOnes][TotalCoeff] = "bit" o 0 */')
out.append('static const char *ct_code[6][4][17] = {')
for c in range(6):
    out.append(' {')
    for t1 in range(4):
        row = []
        for tc in range(17):
            v = codes.get((t1, tc))
            row.append('"%s"' % v[c] if v and v[c] != '-' else '0')
        out.append('  {' + ', '.join(row) + '},')
    out.append(' },')
out.append('};')

# --- Tabelle 9-18..9-33: m, n per ctxIdx 70..1023 (I, idc 0, 1, 2) ---
s = find('Table 9-18 – Values')
e = find('Table 9-34')
mn = {}
for l in L[s:e]:
    t = l.split()
    if not t or len(t) % 9:
        continue
    try:
        v = [int(x) if x != 'na' else 0 for x in t]
    except ValueError:
        continue
    for g in range(0, len(v), 9):
        if v[g] not in mn:
            mn[v[g]] = v[g + 1:g + 9]
# 0..69 e 399..401: tabelle 9-12..9-17 (impaginate male nel testo, trascritte a mano)
I0 = [(20,-15),(2,54),(3,74),(20,-15),(2,54),(3,74),(-28,127),(-23,104),(-6,53),(-1,54),(7,51)]
P = [  # ctxIdx 11..59 per cabac_init_idc 0, 1, 2
 [(23,33),(23,2),(21,0),(1,9),(0,49),(-37,118),(5,57),(-13,78),(-11,65),(1,62),(12,49),(-4,73),(17,50),
  (18,64),(9,43),(29,0),(26,67),(16,90),(9,104),(-46,127),(-20,104),(1,67),(-13,78),(-11,65),(1,62),(-6,86),(-17,95),(-6,61),(9,45),
  (-3,69),(-6,81),(-11,96),(6,55),(7,67),(-5,86),(2,88),(0,58),(-3,76),(-10,94),(5,54),(4,69),(-3,81),(0,88),
  (-7,67),(-5,74),(-4,74),(-5,80),(-7,72),(1,58)],
 [(22,25),(34,0),(16,0),(-2,9),(4,41),(-29,118),(2,65),(-6,71),(-13,79),(5,52),(9,50),(-3,70),(10,54),
  (26,34),(19,22),(40,0),(57,2),(41,36),(26,69),(-45,127),(-15,101),(-4,76),(-6,71),(-13,79),(5,52),(6,69),(-13,90),(0,52),(8,43),
  (-2,69),(-5,82),(-10,96),(2,59),(2,75),(-3,87),(-3,100),(1,56),(-3,74),(-6,85),(0,59),(-3,81),(-7,86),(-5,95),
  (-1,66),(-1,77),(1,70),(-2,86),(-5,72),(0,61)],
 [(29,16),(25,0),(14,0),(-10,51),(-3,62),(-27,99),(26,16),(-4,85),(-24,102),(5,57),(6,57),(-17,73),(14,57),
  (20,40),(20,10),(29,0),(54,0),(37,42),(12,97),(-32,127),(-22,117),(-2,74),(-4,85),(-24,102),(5,57),(-6,93),(-14,88),(-6,44),(4,55),
  (-11,89),(-15,103),(-21,116),(19,57),(20,58),(4,84),(6,96),(1,63),(-5,85),(-13,106),(5,63),(6,75),(-3,90),(-1,101),
  (3,55),(-4,79),(-2,75),(-12,97),(-7,50),(1,60)]]
C60 = [(0,41),(0,63),(0,63),(0,63),(-9,83),(4,86),(0,97),(-7,72),(13,41),(3,62)]
T8 = [[(31,21),(31,31),(25,50)], [(12,40),(11,51),(14,59)], [(25,32),(21,49),(21,54)], [(21,33),(19,50),(17,61)]]
out.append('/* Tabelle 9-12..9-33: m, n di ogni ctxIdx 0..459, [0 = slice I, 1..3 = cabac_init_idc 0..2] */')
out.append('static const signed char cabac_mn[4][460][2] = {')
for k in range(4):
    row = []
    for c in range(460):
        if c < 11:
            v = I0[c]
        elif c < 60:
            v = P[k - 1][c - 11] if k else (0, 0)
        elif c < 70:
            v = C60[c - 60]
        elif c == 276:
            v = (0, 0)
        elif 399 <= c <= 401:
            v = T8[k][c - 399]
        else:
            v = (mn[c][2 * k], mn[c][2 * k + 1])
        row.append('{%d,%d}' % v)
    out.append(' {' + ','.join(row) + '},')
out.append('};')

# --- Tabella 9-43: ctxIdxInc dei blocchi 8x8 ---
s = find('Table 9-43 – Mapping of scanning position')
sig, sigf, last = {}, {}, {}
for l in L[s:s + 200]:
    if l.startswith('Let numDecodAbsLevelEq1'):
        break
    v = ints(l)
    if not v or len(v) not in (4, 8):
        continue
    for g in range(0, len(v), 4):
        sig[v[g]], sigf[v[g]], last[v[g]] = v[g + 1], v[g + 2], v[g + 3]
assert len(sig) == 63, len(sig)
for name, d in (('sig8_frame', sig), ('sig8_field', sigf), ('last8', last)):
    out.append('static const unsigned char %s[63] = {%s};' % (name, ','.join(str(d[i]) for i in range(63))))

# --- Tabella 9-44: rangeTabLPS ---
s = find('Table 9-44 – Specification of rangeTabLPS')
lps = {}
for l in L[s:s + 80]:
    v = ints(l)
    if v and len(v) == 10:
        lps[v[0]] = v[1:5]
        lps[v[5]] = v[6:10]
assert len(lps) == 64
out.append('static const unsigned char range_lps[64][4] = {%s};' %
           ','.join('{%s}' % ','.join(map(str, lps[i])) for i in range(64)))
# --- Tabella 9-45 ---
s = find('Table 9-45 – State transition table')
st, lp, mp = [], [], []
for l in L[s:s + 40]:
    t = l.split()
    if not t:
        continue
    if t[0] == 'pStateIdx': st += map(int, t[1:])
    if t[0] == 'transIdxLPS': lp += map(int, t[1:])
    if t[0] == 'transIdxMPS': mp += map(int, t[1:])
assert st == list(range(64)) and len(lp) == 64 and len(mp) == 64
out.append('static const unsigned char trans_lps[64] = {%s};' % ','.join(map(str, lp)))
out.append('static const unsigned char trans_mps[64] = {%s};' % ','.join(map(str, mp)))
print('/* tab.h: generato da tools/h264/estrai.py dal testo della specifica ITU-T H.264 (06/2026) */')
print('\n'.join(out))
