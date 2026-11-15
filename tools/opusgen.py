#!/usr/bin/env python3
"""Genera girino/opustab.inc dalle tabelle del codice di riferimento di Opus (RFC 6716, appendice A).
Uso: python3 tools/opusgen.py CARTELLA/opus-rfc6716 > girino/opustab.inc"""
import re, sys, struct

src = sys.argv[1]

def text(f):
    s = open(src + '/' + f).read()
    s = re.sub(r'/\*.*?\*/', '', s, flags=re.S)
    return re.sub(r'//[^\n]*', '', s)

def arr(f, name, after=None):
    """valori dell'inizializzatore dell'array `name` (il primo dopo `after`, se c'e')"""
    s = text(f)
    if after:
        s = s[s.index(after):]
    m = re.search(r'\b' + re.escape(name) + r'\s*(\[[^\]]*\]\s*)+=\s*\{', s)
    i = m.end(); depth = 1; j = i
    while depth:
        if s[j] == '{': depth += 1
        elif s[j] == '}': depth -= 1
        j += 1
    body = re.sub(r'[{}]', ' ', s[i:j - 1])
    return [v.strip() for v in body.split(',') if v.strip()]

def num(v):
    v = v.strip().rstrip('fFuUlL')
    return float(v) if re.search(r'[.eE]', v) and not v.startswith('0x') else int(v, 0)

def emit(label, vals, kind):
    print(label + ':')
    per = {'db': 24, 'dw': 16, 'dd': 8}[kind]
    for k in range(0, len(vals), per):
        part = vals[k:k + per]
        if kind == 'dd' and any(isinstance(x, float) for x in part):
            # float: scritto come bit esatti (i valori del C sono letterali float)
            part = ['0x%08x' % struct.unpack('<I', struct.pack('<f', float(x)))[0] for x in part]
        print('    %s %s' % (kind, ', '.join(str(x) for x in part)))

print('; Generato da tools/opusgen.py dal codice di riferimento di Opus (RFC 6716): non modificare a mano')
print('section .rodata')
emit('o_e_prob_model', [num(v) for v in arr('celt/quant_bands.c', 'e_prob_model')], 'db')
emit('o_eMeans', [float(num(v)) for v in arr('celt/quant_bands.c', 'eMeans', after='#else')], 'dd')
emit('o_small_energy_icdf', [num(v) for v in arr('celt/quant_bands.c', 'small_energy_icdf')], 'db')
emit('o_pred_coef', [num(v.split('/')[0]) / 32768. for v in arr('celt/quant_bands.c', 'pred_coef')], 'dd')
emit('o_beta_coef', [num(v.split('/')[0]) / 32768. for v in arr('celt/quant_bands.c', 'beta_coef')], 'dd')
print('o_beta_intra: dd 0x%08x' % struct.unpack('<I', struct.pack('<f', 4915 / 32768.))[0])
emit('o_log2_frac', [num(v) for v in arr('celt/rate.c', 'LOG2_FRAC_TABLE')], 'db')
emit('o_trim_icdf', [num(v) for v in arr('celt/celt.c', 'trim_icdf')], 'db')
emit('o_spread_icdf', [num(v) for v in arr('celt/celt.c', 'spread_icdf')], 'db')
emit('o_tapset_icdf', [num(v) for v in arr('celt/celt.c', 'tapset_icdf')], 'db')
emit('o_tf_select', [num(v) & 0xff for v in arr('celt/celt.c', 'tf_select_table')], 'db')
