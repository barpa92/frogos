#!/usr/bin/env python3
# h264inc.py: genera girino/h264off.inc (scostamenti delle strutture di h264c.h) e
# girino/h264tab.inc (tabelle costanti prese dal modello C gia' verificato).
# Uso (da tools/h264): python3 h264inc.py
import re, subprocess, os, tempfile

here = os.path.dirname(os.path.abspath(__file__))
girino = os.path.join(here, '..', '..', 'girino')
hdr = open(os.path.join(here, 'h264c.h')).read()

structs = []
for m in re.finditer(r'typedef struct \w* ?\{(.*?)\} (\w+);', hdr, re.S):
    body, name = m.group(1), m.group(2)
    body = re.sub(r'/\*.*?\*/', '', body, flags=re.S)
    fields = []
    for decl in body.split(';'):
        decl = decl.strip()
        if not decl:
            continue
        decl = re.sub(r'^(const\s+)?(struct\s+)?\w+\s+', '', decl, count=1)
        for part in decl.split(','):
            part = part.strip().lstrip('*').strip()
            mm = re.match(r'\(\*(\w+)', part) or re.match(r'(\w+)', part)
            fields.append(mm.group(1))
    structs.append((name, fields))

prefix = {'BR': 'BR', 'SPS': 'SPS', 'PPS': 'PPS', 'Pic': 'PIC', 'MBI': 'MBI', 'SH': 'SH', 'H': 'H'}
c = ['#define NOMAIN', '#include "h264c.c"', '#include <stdio.h>', 'int main(void) {',
     ' FILE *o = fopen(OFF, "w"), *t = fopen(TAB, "w");',
     ' fprintf(o, "; generato da tools/h264/h264inc.py dalle strutture di h264c.h\\n");']
for name, fields in structs:
    p = prefix[name]
    for f in fields:
        c.append(' fprintf(o, "%%%%define %s_%s %%zu\\n", offsetof(%s, %s));' % (p, f.upper(), name, f))
    c.append(' fprintf(o, "%%%%define %s_SIZE %%zu\\n", sizeof(%s));' % (p, name))
for k in ['MAXPIC', 'MAXREF', 'PADY']:
    c.append(' fprintf(o, "%%%%define H264_%s %%d\\n", %s);' % (k, k))
c.append(r'''
 init_tables();
 fprintf(t, "; generato da tools/h264/h264inc.py (tabelle del modello C e della specifica H.264)\n");
#define DB(lab, p, n) do { const uint8_t *q_ = (const uint8_t *)(p); fprintf(t, "%s:", lab); \
    for (int i_ = 0; i_ < (int)(n); i_++) fprintf(t, "%s%d", i_ % 32 ? ", " : "\n    db ", q_[i_]); fprintf(t, "\n"); } while (0)
#define DSB(lab, p, n) do { const int8_t *q_ = (const int8_t *)(p); fprintf(t, "%s:", lab); \
    for (int i_ = 0; i_ < (int)(n); i_++) fprintf(t, "%s%d", i_ % 32 ? ", " : "\n    db ", q_[i_]); fprintf(t, "\n"); } while (0)
#define DD(lab, p, n) do { const int32_t *q_ = (const int32_t *)(p); fprintf(t, "%s:", lab); \
    for (int i_ = 0; i_ < (int)(n); i_++) fprintf(t, "%s%d", i_ % 16 ? ", " : "\n    dd ", q_[i_]); fprintf(t, "\n"); } while (0)
 fprintf(t, "align 16\n");
 DB("ht_vlc", vlc_tab, sizeof vlc_tab);
 DSB("ht_cabac_mn", cabac_mn, sizeof cabac_mn);
 DB("ht_range_lps", range_lps, sizeof range_lps);
 DB("ht_trans_lps", trans_lps, 64);
 DB("ht_trans_mps", trans_mps, 64);
 DB("ht_zz4", zz4, 16);
 DB("ht_zz8", zz8, 64);
 DB("ht_sig8", sig8_frame, 63);
 DB("ht_last8", last8, 63);
 DB("ht_def4_intra", def4_intra, 16);
 DB("ht_def4_inter", def4_inter, 16);
 DB("ht_def8_intra", def8_intra, 64);
 DB("ht_def8_inter", def8_inter, 64);
 DB("ht_qpc", qpc_tab, 52);
 DB("ht_alpha", alpha_tab, 52);
 DB("ht_beta", beta_tab, 52);
 DB("ht_tc0", tc0_tab, sizeof tc0_tab);
 DB("ht_norm4", norm4, sizeof norm4);
 DB("ht_norm8", norm8, sizeof norm8);
 DB("ht_cbp_intra", cbp_intra, 48);
 DB("ht_cbp_inter", cbp_inter, 48);
 DD("ht_b_types", b_types, 22);
 DB("ht_p_sub", p_sub, sizeof p_sub);
 DB("ht_b_sub", b_sub, sizeof b_sub);
 DB("ht_blk_order", blk_order, 16);
 DB("ht_ident", ident, 16);
 DD("ht_maxdpb", MaxDpbMbs, sizeof MaxDpbMbs / 4);
 fclose(o); fclose(t);
 return 0;
}''')
d = tempfile.mkdtemp()
src = os.path.join(d, 'gen.c')
open(src, 'w').write('\n'.join(c))
exe = os.path.join(d, 'gen')
subprocess.check_call(['gcc', '-w', '-O0', '-I', here, '-DOFF="%s"' % os.path.join(girino, 'h264off.inc'),
                       '-DTAB="%s"' % os.path.join(girino, 'h264tab.inc'), '-o', exe, src])
subprocess.check_call([exe])
print('scritti girino/h264off.inc e girino/h264tab.inc')
