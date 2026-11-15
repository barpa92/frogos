#!/usr/bin/env python3
# vp9inc.py: genera girino/vp9off.inc (scostamenti delle strutture di vp9c.h) e
# girino/vp9tab.inc (tabelle costanti, prese dal modello C gia' verificato).
# Uso (da tools/vp9): python3 vp9inc.py
import re, subprocess, os, sys, tempfile

here = os.path.dirname(os.path.abspath(__file__))
girino = os.path.join(here, '..', '..', 'girino')
hdr = open(os.path.join(here, 'vp9c.h')).read()

# --- strutture: typedef struct { ... } Nome; ---
structs = []
for m in re.finditer(r'typedef struct \{(.*?)\} (\w+);', hdr, re.S):
    body, name = m.group(1), m.group(2)
    body = re.sub(r'/\*.*?\*/', '', body, flags=re.S)
    fields = []
    for decl in body.split(';'):
        decl = decl.strip()
        if not decl: continue
        decl = re.sub(r'^(const\s+)?\w+\s+', '', decl, count=1)   # toglie il tipo
        for part in decl.split(','):
            part = part.strip().lstrip('*').strip()
            f = re.match(r'(\w+)', part).group(1)
            fields.append(f)
    structs.append((name, fields))

prefix = {'BD': 'BD', 'Buf': 'BF', 'MI': 'MI', 'FC': 'FC', 'FC2': 'FC2', 'CNT': 'CN', 'V9': 'V'}
c = ['#define NOMAIN', '#include "vp9c.c"', '#include <stdio.h>', 'int main(void) {',
     ' FILE *o = fopen(OFF, "w"), *t = fopen(TAB, "w");']
c.append(' fprintf(o, "; generato da tools/vp9/vp9inc.py dalle strutture di vp9c.h\\n");')
for name, fields in structs:
    p = prefix[name]
    for f in fields:
        c.append(' fprintf(o, "%%%%define %s_%s %%zu\\n", offsetof(%s, %s));' % (p, f.upper(), name, f))
    c.append(' fprintf(o, "%%%%define %s_SIZE %%zu\\n", sizeof(%s));' % (p, name))
for k in ['NBUF', 'MAXCOLS', 'MAXMIC']:
    c.append(' fprintf(o, "%%%%define VP9_%s %%d\\n", %s);' % (k, k))
c.append('''
 vp9_init_tables();
 setup_default_probs();
 fprintf(t, "; generato da tools/vp9/vp9inc.py (tabelle del modello C e della specifica VP9)\\n");
#define DB(lab, p, n) do { const uint8_t *q_ = (const uint8_t *)(p); fprintf(t, "%s:", lab); \\
    for (int i_ = 0; i_ < (int)(n); i_++) fprintf(t, "%s%d", i_ % 24 ? ", " : "\\n    db ", q_[i_]); fprintf(t, "\\n"); } while (0)
#define DBI(lab, p, n) do { const int *q_ = (const int *)(p); fprintf(t, "%s:", lab); \\
    for (int i_ = 0; i_ < (int)(n); i_++) fprintf(t, "%s%d", i_ % 24 ? ", " : "\\n    db ", q_[i_]); fprintf(t, "\\n"); } while (0)
#define DWI(lab, p, n) do { const int *q_ = (const int *)(p); fprintf(t, "%s:", lab); \\
    for (int i_ = 0; i_ < (int)(n); i_++) fprintf(t, "%s%d", i_ % 16 ? ", " : "\\n    dw ", q_[i_]); fprintf(t, "\\n"); } while (0)
#define DW16(lab, p, n) do { const int16_t *q_ = (const int16_t *)(p); fprintf(t, "%s:", lab); \\
    for (int i_ = 0; i_ < (int)(n); i_++) fprintf(t, "%s%d", i_ % 16 ? ", " : "\\n    dw ", q_[i_]); fprintf(t, "\\n"); } while (0)
 fprintf(t, "align 16\\n");
 DB("vt_default_fc", &V.fc, sizeof V.fc);
 DB("vt_default_fc2", &V.fc2, sizeof V.fc2);
 DBI("vt_kf_y_mode", kf_y_mode_probs, 10 * 10 * 9);
 DBI("vt_kf_uv_mode", kf_uv_mode_probs, 10 * 9);
 DBI("vt_kf_partition", kf_partition_probs, 16 * 3);
 DB("vt_pareto8", pareto8, sizeof pareto8);
 DB("vt_t_partition", t_partition, 6); DB("vt_t_intra", t_intra, 18); DB("vt_t_segment", t_segment, 14);
 DB("vt_t_tx32", t_tx32, 6); DB("vt_t_tx16", t_tx16, 4); DB("vt_t_tx8", t_tx8, 2);
 DB("vt_t_inter_mode", t_inter_mode, 6); DB("vt_t_interp", t_interp, 4); DB("vt_t_mv_joint", t_mv_joint, 6);
 DB("vt_t_mv_class", t_mv_class, 20); DB("vt_t_mv_fr", t_mv_fr, 6); DB("vt_t_token", t_token, 20);
 DBI("vt_band4", coefband_4x4, 16);
 DBI("vt_band8", coefband_8x8plus, 1024);
 DBI("vt_energy", energy_class, 12);
 DBI("vt_extra_bits", extra_bits, 33);
 DBI("vt_cat_probs", cat_probs, 7 * 14);
 DBI("vt_b_wlog2", b_width_log2_lookup, 13); DBI("vt_b_hlog2", b_height_log2_lookup, 13);
 DBI("vt_n4w", num_4x4_blocks_wide_lookup, 13); DBI("vt_n4h", num_4x4_blocks_high_lookup, 13);
 DBI("vt_miwlog2", mi_width_log2_lookup, 13);
 DBI("vt_n8w", num_8x8_blocks_wide_lookup, 13); DBI("vt_n8h", num_8x8_blocks_high_lookup, 13);
 DBI("vt_size_group", size_group_lookup, 13); DBI("vt_max_tx", max_txsize_lookup, 13);
 DBI("vt_txmode_max", tx_mode_to_biggest_tx_size, 5);
 DBI("vt_subsize", subsize_lookup, 4 * 13);
 { int uv[13]; for (int i = 0; i < 13; i++) uv[i] = ss_size_lookup[i][1][1]; DBI("vt_uv_bsize", uv, 13); }
 DBI("vt_mode2txfm", mode2txfm_map, 14);
 DBI("vt_mv_ref_blocks", mv_ref_blocks, 13 * 8 * 2);
 DBI("vt_mode_2_counter", mode_2_counter, 14);
 DBI("vt_counter_to_ctx", counter_to_context, 19);
 DBI("vt_idx_n_col", idx_n_column_to_subblock, 8);
 DBI("vt_inv_map", inv_map_table, 254);
 DBI("vt_literal_to_type", literal_to_type, 4);
 DBI("vt_seg_bits", segmentation_feature_bits, 4); DBI("vt_seg_signed", segmentation_feature_signed, 4);
 fprintf(t, "align 16\\n");
 DWI("vt_dc_q", dc_qlookup[0], 256); DWI("vt_ac_q", ac_qlookup[0], 256);
 DWI("vt_subpel", subpel_filters, 4 * 16 * 8);
 { char lab[32];
   for (int tt = 0; tt < 4; tt++) for (int k = 0; k < 3; k++) {
     if (tt == 3 && k) { fprintf(t, "vt_scan3_%d equ vt_scan3_0\\nvt_nb3_%d equ vt_nb3_0\\n", k, k); continue; }
     int n = 16 << (2 * tt), s[1024];
     for (int i = 0; i < n; i++) s[i] = scans[tt][k][i];
     sprintf(lab, "vt_scan%d_%d", tt, k); DWI(lab, s, n);
     sprintf(lab, "vt_nb%d_%d", tt, k); DW16(lab, nbtab[tt][k], 2 * n);
   } }
 fclose(o); fclose(t);
 return 0;
}''')
d = tempfile.mkdtemp()
src = os.path.join(d, 'dump.c')
open(src, 'w').write('\n'.join(c))
subprocess.check_call(['python3', os.path.join(here, 'vp9gen.py')], stdout=open(os.path.join(d, 'vp9tx.h'), 'w'))
exe = os.path.join(d, 'dump')
subprocess.check_call(['gcc', '-O1', '-w', '-I', here, '-I', d, '-DOFF="%s"' % os.path.join(girino, 'vp9off.inc'),
                       '-DTAB="%s"' % os.path.join(girino, 'vp9tab.inc'), '-o', exe, src])
subprocess.check_call([exe])
print('scritti girino/vp9off.inc e girino/vp9tab.inc')
