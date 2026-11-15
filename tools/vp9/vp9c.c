/* vp9c.c: modello C del decodificatore VP9 in assembly di girino (profilo 0, 4:2:0, 8 bit).
   Stessa struttura e stesse funzioni dell'assembly: serve a verificarlo (anche funzione per
   funzione, collegando insieme C e assembly). Verificato bit per bit contro ffmpeg.
   Uso: vp9c in.ivf out.yuv */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "vp9c.h"

enum { KEY_FRAME = 0 };
enum { BLOCK_4X4, BLOCK_4X8, BLOCK_8X4, BLOCK_8X8, BLOCK_8X16, BLOCK_16X8, BLOCK_16X16,
       BLOCK_16X32, BLOCK_32X16, BLOCK_32X32, BLOCK_32X64, BLOCK_64X32, BLOCK_64X64,
       BLOCK_INVALID = 14 };
enum { PARTITION_NONE, PARTITION_HORZ, PARTITION_VERT, PARTITION_SPLIT };
enum { DC_PRED, V_PRED, H_PRED, D45_PRED, D135_PRED, D117_PRED, D153_PRED, D207_PRED,
       D63_PRED, TM_PRED, NEARESTMV, NEARMV, ZEROMV, NEWMV };
enum { TX_4X4, TX_8X8, TX_16X16, TX_32X32 };
enum { ONLY_4X4, ALLOW_8X8, ALLOW_16X16, ALLOW_32X32, TX_MODE_SELECT };
enum { DCT_DCT, ADST_DCT, DCT_ADST, ADST_ADST };
enum { EIGHTTAP, EIGHTTAP_SMOOTH, EIGHTTAP_SHARP, BILINEAR, SWITCHABLE };
enum { ZERO_TOKEN, ONE_TOKEN, TWO_TOKEN, THREE_TOKEN, FOUR_TOKEN, DCT_VAL_CATEGORY1,
       DCT_VAL_CATEGORY2, DCT_VAL_CATEGORY3, DCT_VAL_CATEGORY4, DCT_VAL_CATEGORY5,
       DCT_VAL_CATEGORY6 };
enum { NONE = -1, INTRA_FRAME = 0, LAST_FRAME, GOLDEN_FRAME, ALTREF_FRAME };
enum { MV_JOINT_ZERO, MV_JOINT_HNZVZ, MV_JOINT_HZVNZ, MV_JOINT_HNZVNZ };
enum { MV_CLASS_0, MV_CLASS_1, MV_CLASS_2, MV_CLASS_3, MV_CLASS_4, MV_CLASS_5, MV_CLASS_6, MV_CLASS_7, MV_CLASS_8, MV_CLASS_9, MV_CLASS_10 };
enum { SINGLE_REFERENCE, COMPOUND_REFERENCE, REFERENCE_MODE_SELECT };
enum { BOTH_ZERO, ZERO_PLUS_PREDICTED, BOTH_PREDICTED, NEW_PLUS_NON_INTRA, BOTH_NEW,
       INTRA_PLUS_NON_INTRA, BOTH_INTRA, INVALID_CASE = 9 };
#define CS_RGB 7
#define BLOCK_SIZES 13
#define BLOCK_SIZE_GROUPS 4
#define PARTITION_CONTEXTS 16
#define MI_SIZE 8
#define MAX_SEGMENTS 8
#define SEG_LVL_ALT_Q 0
#define SEG_LVL_ALT_L 1
#define SEG_LVL_REF_FRAME 2
#define SEG_LVL_SKIP 3
#define SEG_LVL_MAX 4
#define BLOCK_TYPES 2
#define REF_TYPES 2
#define COEF_BANDS 6
#define PREV_COEF_CONTEXTS 6
#define UNCONSTRAINED_NODES 3
#define TX_SIZE_CONTEXTS 2
#define SWITCHABLE_FILTERS 3
#define INTERP_FILTER_CONTEXTS 4
#define SKIP_CONTEXTS 3
#define PARTITION_TYPES 4
#define TX_SIZES 4
#define TX_MODES 5
#define MB_MODE_COUNT 14
#define INTRA_MODES 10
#define INTER_MODES 4
#define INTER_MODE_CONTEXTS 7
#define MV_JOINTS 4
#define MV_CLASSES 11
#define CLASS0_SIZE 2
#define MV_OFFSET_BITS 10
#define MAX_PROB 255
#define MAX_REF_FRAMES 4
#define MAX_MODE_LF_DELTAS 2
#define MVREF_NEIGHBOURS 8
#define IS_INTER_CONTEXTS 4
#define COMP_MODE_CONTEXTS 5
#define REF_CONTEXTS 5
#define MAX_LOOP_FILTER 63
#define MV_BORDER 128
#define INTERP_EXTEND 4
#define BORDERINPIXELS 160
#define COMPANDED_MVREF_THRESH 8

#include "tab.h"
#include "vp9tx.h"

V9 V;
static int32_t coefbuf[1024];
static uint8_t tcbuf[1024];

#define MIN(a, b) ((a) < (b) ? (a) : (b))
#define MAX(a, b) ((a) > (b) ? (a) : (b))
static inline int clip3(int x, int y, int z) { return z < x ? x : (z > y ? y : z); }
static inline int clip1(int x) { return x < 0 ? 0 : (x > 255 ? 255 : x); }
static inline int iabs(int x) { return x < 0 ? -x : x; }

/* tabelle derivate (in assembly: vp9tab.inc generato) */
static uint8_t pareto8[256][8];           /* pareto(nodo+2, p) */
static int16_t nbtab[4][3][1024][2];      /* vicini per [tx][tipo di scansione][c] */
static const int *scans[4][3];

/* =========================== lettura dei bit ============================== */
int hb(int n) {
    int x = 0;
    for (int i = 0; i < n; i++) {
        int b = 0;
        if ((V.hpos >> 3) < V.hlen) b = (V.hbuf[V.hpos >> 3] >> (7 - (V.hpos & 7))) & 1;
        V.hpos++;
        x = 2 * x + b;
    }
    return x;
}
static int hs(int n) { int v = hb(n); return hb(1) ? -v : v; }

/* ==================== decodificatore booleano ============================= */
void bd_fill(BD *b) {
    int shift = 48 - b->count;
    while (shift >= 0) {
        if (b->buf >= b->end) { b->count += 0x4000; break; }   /* dopo la fine: zeri */
        b->value |= (uint64_t)*b->buf++ << shift;
        b->count += 8;
        shift -= 8;
    }
}
void bd_init(BD *b, const uint8_t *p, size_t n) {
    b->buf = p; b->end = p + n; b->value = 0; b->count = -8; b->range = 255;
    bd_fill(b);
}
int bd_read(BD *b, int p) {
    unsigned split = 1 + (((b->range - 1) * p) >> 8);
    uint64_t big = (uint64_t)split << 56;
    int bit;
    if (b->value >= big) { b->range -= split; b->value -= big; bit = 1; }
    else { b->range = split; bit = 0; }
    if (b->range < 128) {
        int shift = __builtin_clz(b->range) - 24;
        b->range <<= shift;
        b->value <<= shift;
        b->count -= shift;
        if (b->count < 0) bd_fill(b);
    }
    return bit;
}
int bd_lit(BD *b, int n) { int x = 0; while (n--) x = 2 * x + bd_read(b, 128); return x; }
int bd_tree(BD *b, const int8_t *tree, const uint8_t *probs) {
    int n = 0;
    do { n = tree[n + bd_read(b, probs[n >> 1])]; } while (n > 0);
    return -n;
}
#define RB(p) bd_read(&V.bd, p)
#define RL(n) bd_lit(&V.bd, n)
#define RT(t, p) bd_tree(&V.bd, t, p)

/* alberi in byte con segno */
static int8_t t_partition[6], t_intra[18], t_segment[14], t_tx32[6], t_tx16[4], t_tx8[2],
    t_inter_mode[6], t_interp[4], t_mv_joint[6], t_mv_class[20], t_mv_fr[6], t_token[20];
static void tree8(int8_t *d, const int *s, int n) { for (int i = 0; i < n; i++) d[i] = s[i]; }
static void cp8(uint8_t *d, const int *s, int n) { for (int i = 0; i < n; i++) d[i] = s[i]; }

void vp9_init_tables(void) {
    tree8(t_partition, partition_tree, 6); tree8(t_intra, intra_mode_tree, 18);
    tree8(t_segment, segment_tree, 14); tree8(t_tx32, tx_size_32_tree, 6);
    tree8(t_tx16, tx_size_16_tree, 4); tree8(t_tx8, tx_size_8_tree, 2);
    tree8(t_inter_mode, inter_mode_tree, 6); tree8(t_interp, interp_filter_tree, 4);
    tree8(t_mv_joint, mv_joint_tree, 6); tree8(t_mv_class, mv_class_tree, 20);
    tree8(t_mv_fr, mv_fr_tree, 6); tree8(t_token, token_tree, 20);
    for (int p = 1; p < 256; p++)
        for (int node = 2; node < 10; node++) {
            int x = (p - 1) / 2, v;
            if (p & 1) v = pareto_table[x][node - 2];
            else v = (pareto_table[x][node - 2] + pareto_table[x + 1][node - 2]) >> 1;
            pareto8[p][node - 2] = v;
        }
    /* scansioni: tipo 0 default, 1 col (DCT_ADST), 2 row (ADST_DCT) */
    scans[0][0] = default_scan_4x4; scans[0][1] = col_scan_4x4; scans[0][2] = row_scan_4x4;
    scans[1][0] = default_scan_8x8; scans[1][1] = col_scan_8x8; scans[1][2] = row_scan_8x8;
    scans[2][0] = default_scan_16x16; scans[2][1] = col_scan_16x16; scans[2][2] = row_scan_16x16;
    scans[3][0] = scans[3][1] = scans[3][2] = default_scan_32x32;
    for (int t = 0; t < 4; t++)
        for (int k = 0; k < 3; k++) {
            int n = 4 << t;
            for (int c = 1; c < n * n; c++) {
                int pos = scans[t][k][c], i = pos / n, j = pos % n, a, b;
                if (i > 0 && j > 0) {
                    int up = (i - 1) * n + j, lf = i * n + j - 1;
                    if (k == 1) a = b = up;            /* DCT_ADST: colonna */
                    else if (k == 2) a = b = lf;       /* ADST_DCT: riga */
                    else { a = up; b = lf; }
                } else if (i > 0) a = b = (i - 1) * n + j;
                else a = b = i * n + j - 1;
                nbtab[t][k][c][0] = a; nbtab[t][k][c][1] = b;
            }
        }
    V.coef = coefbuf;
    V.token_cache = tcbuf;
    V.first_size = 1;
}

/* ======================= probabilita' predefinite ========================= */
static void setup_default_probs(void) {
    cp8(&V.fc.coef[0][0][0][0][0][0], &default_coef_probs[0][0][0][0][0][0], sizeof V.fc.coef);
    cp8(&V.fc.inter_mode[0][0], &default_inter_mode_probs[0][0], sizeof V.fc.inter_mode);
    cp8(&V.fc.interp_filter[0][0], &default_interp_filter_probs[0][0], sizeof V.fc.interp_filter);
    cp8(V.fc.is_inter, default_is_inter_prob, sizeof V.fc.is_inter);
    cp8(V.fc.comp_mode, default_comp_mode_prob, sizeof V.fc.comp_mode);
    cp8(&V.fc.single_ref[0][0], &default_single_ref_prob[0][0], sizeof V.fc.single_ref);
    cp8(V.fc.comp_ref, default_comp_ref_prob, sizeof V.fc.comp_ref);
    cp8(&V.fc.y_mode[0][0], &default_y_mode_probs[0][0], sizeof V.fc.y_mode);
    cp8(&V.fc.uv_mode[0][0], &default_uv_mode_probs[0][0], sizeof V.fc.uv_mode);
    cp8(&V.fc.partition[0][0], &default_partition_probs[0][0], sizeof V.fc.partition);
    cp8(V.fc.mv_joint, default_mv_joint_probs, sizeof V.fc.mv_joint);
    cp8(V.fc.mv_sign, default_mv_sign_prob, sizeof V.fc.mv_sign);
    cp8(&V.fc.mv_class[0][0], &default_mv_class_probs[0][0], sizeof V.fc.mv_class);
    cp8(V.fc.mv_class0_bit, default_mv_class0_bit_prob, sizeof V.fc.mv_class0_bit);
    cp8(&V.fc.mv_bits[0][0], &default_mv_bits_prob[0][0], sizeof V.fc.mv_bits);
    cp8(&V.fc.mv_class0_fr[0][0][0], &default_mv_class0_fr_probs[0][0][0], sizeof V.fc.mv_class0_fr);
    cp8(&V.fc.mv_fr[0][0], &default_mv_fr_probs[0][0], sizeof V.fc.mv_fr);
    cp8(V.fc.mv_class0_hp, default_mv_class0_hp_prob, sizeof V.fc.mv_class0_hp);
    cp8(V.fc.mv_hp, default_mv_hp_prob, sizeof V.fc.mv_hp);
    cp8(&V.fc2.tx[0][0][0], &default_tx_probs[0][0][0], sizeof V.fc2.tx);
    cp8(V.fc2.skip, default_skip_prob, sizeof V.fc2.skip);
}

/* ======================= riserva dei fotogrammi =========================== */
static int buf_get(int w, int h) {
    for (int i = 0; i < NBUF; i++) {
        Buf *b = &V.bufs[i];
        if (b->refs) continue;
        int aw = ((w + 63) & ~63) + 32, ah = ((h + 63) & ~63) + 32;
        int need = aw * ah;
        if (b->cap < need) {
            free(b->p[0]);
            b->p[0] = malloc(need + need / 2);
            b->cap = need;
        }
        b->stride = aw; b->cstride = aw >> 1;
        b->p[1] = b->p[0] + aw * ah;
        b->p[2] = b->p[1] + (aw >> 1) * (ah >> 1);
        b->w = w; b->h = h; b->refs = 1;
        return i;
    }
    return -1;
}
static void buf_unref(int i) { if (i >= 0) V.bufs[i].refs--; }

/* ======================= intestazione non compressa ======================= */
static void setup_past_independence(void) {
    memset(V.seg_feat, 0, sizeof V.seg_feat);
    memset(V.seg_feat_en, 0, sizeof V.seg_feat_en);
    V.seg_abs = 0;
    if (V.prev_seg) memset(V.prev_seg, 0, V.mi_cap);
    V.lf_delta_en = 1;
    V.lf_ref[0] = 1; V.lf_ref[1] = 0; V.lf_ref[2] = -1; V.lf_ref[3] = -1;
    V.lf_mode[0] = V.lf_mode[1] = 0;
    memset(V.sign_bias, 0, sizeof V.sign_bias);
    setup_default_probs();
}
static void save_probs(int i) { V.saved[i] = V.fc; V.saved2[i] = V.fc2; }

/* (ri)alloca le informazioni dei blocchi */
static int mi_alloc(void) {
    int stride = V.mi_cols + 16, need = stride * (V.mi_rows + 16);
    if (V.mi_cap < need) {
        free(V.mi); free(V.prev_mi); free(V.prev_seg); free(V.cur_seg);
        V.mi = calloc(need, sizeof(MI));
        V.prev_mi = calloc(need, sizeof(MI));
        V.prev_seg = calloc(need, 1);
        V.cur_seg = calloc(need, 1);
        V.mi_cap = need;
    }
    V.mi_stride = stride;
    return 0;
}
static void compute_image_size(void) {
    V.mi_cols = (V.width + 7) >> 3;
    V.mi_rows = (V.height + 7) >> 3;
    V.sb_cols = (V.mi_cols + 7) >> 3;
    V.sb_rows = (V.mi_rows + 7) >> 3;
    int changed = V.first_size || V.width != V.last_w || V.height != V.last_h;
    if (changed) {
        mi_alloc();
        memset(V.prev_seg, 0, V.mi_cap);
        memset(V.cur_seg, 0, V.mi_cap);
    }
    V.use_prev_mvs = !changed && V.last_show && !V.error_res && !V.intra;
    V.first_size = 0;
    V.last_w = V.width; V.last_h = V.height; V.last_show = V.show_frame;
}
static void frame_size(void) {
    V.width = hb(16) + 1;
    V.height = hb(16) + 1;
    compute_image_size();
}
static void render_size(void) { if (hb(1)) hb(32); }
static void color_config(void) {
    if (V.profile >= 2) V.bitdepth = hb(1) ? 12 : 10; else V.bitdepth = 8;
    int cs = hb(3);
    if (cs != CS_RGB) {
        hb(1);
        if (V.profile == 1 || V.profile == 3) { V.subx = hb(1); V.suby = hb(1); hb(1); }
        else V.subx = V.suby = 1;
    } else {
        if (V.profile == 1 || V.profile == 3) { V.subx = V.suby = 0; hb(1); }
    }
}
int uncompressed_header(void) {
    if (hb(2) != 2) return -1;
    int lo = hb(1), hi = hb(1);
    V.profile = (hi << 1) + lo;
    if (V.profile == 3) hb(1);
    V.show_existing = hb(1);
    if (V.show_existing) {
        V.show_idx = hb(3);
        V.header_size = 0; V.refresh_flags = 0; V.lf_level = 0;
        return 0;
    }
    V.last_frame_type = V.frame_type;
    V.frame_type = hb(1);
    V.show_frame = hb(1);
    V.error_res = hb(1);
    if (V.frame_type == KEY_FRAME) {
        if (hb(24) != 0x498342) return -2;
        color_config();
        V.intra = 1; V.intra_only = 0;
        frame_size();
        render_size();
        V.refresh_flags = 0xff;
    } else {
        V.intra_only = V.show_frame ? 0 : hb(1);
        V.intra = V.intra_only;
        V.reset_ctx = V.error_res ? 0 : hb(2);
        if (V.intra_only) {
            if (hb(24) != 0x498342) return -2;
            if (V.profile > 0) color_config();
            else { V.subx = V.suby = 1; V.bitdepth = 8; }
            V.refresh_flags = hb(8);
            frame_size();
            render_size();
        } else {
            V.refresh_flags = hb(8);
            for (int i = 0; i < 3; i++) {
                V.ref_idx[i] = hb(3);
                V.sign_bias[LAST_FRAME + i] = hb(1);
            }
            int found = 0;
            for (int i = 0; i < 3; i++) {
                if (hb(1)) {
                    V.width = V.ref_w[V.ref_idx[i]];
                    V.height = V.ref_h[V.ref_idx[i]];
                    found = 1;
                    break;
                }
            }
            if (!found) frame_size(); else compute_image_size();
            render_size();
            V.allow_hp = hb(1);
            if (hb(1)) V.interp_filter = SWITCHABLE;
            else V.interp_filter = literal_to_type[hb(2)];
        }
    }
    if (!V.error_res) { V.refresh_ctx = hb(1); V.parallel = hb(1); }
    else { V.refresh_ctx = 0; V.parallel = 1; }
    V.ctx_idx = hb(2);
    if (V.intra || V.error_res) {
        setup_past_independence();
        if (V.frame_type == KEY_FRAME || V.error_res || V.reset_ctx == 3)
            for (int i = 0; i < 4; i++) save_probs(i);
        else if (V.reset_ctx == 2) save_probs(V.ctx_idx);
        V.ctx_idx = 0;
    }
    /* filtro */
    V.lf_level = hb(6);
    V.lf_sharp = hb(3);
    V.lf_delta_en = hb(1);
    if (V.lf_delta_en) {
        V.lf_delta_upd = hb(1);
        if (V.lf_delta_upd) {
            for (int i = 0; i < 4; i++) if (hb(1)) V.lf_ref[i] = hs(6);
            for (int i = 0; i < 2; i++) if (hb(1)) V.lf_mode[i] = hs(6);
        }
    }
    /* quantizzazione */
    V.base_q = hb(8);
    V.dq_ydc = hb(1) ? hs(4) : 0;
    V.dq_uvdc = hb(1) ? hs(4) : 0;
    V.dq_uvac = hb(1) ? hs(4) : 0;
    V.lossless = V.base_q == 0 && V.dq_ydc == 0 && V.dq_uvdc == 0 && V.dq_uvac == 0;
    /* segmentazione */
    V.seg_en = hb(1);
    V.seg_map = 0;
    if (V.seg_en) {
        V.seg_map = hb(1);
        if (V.seg_map) {
            for (int i = 0; i < 7; i++) V.seg_tree[i] = hb(1) ? hb(8) : 255;
            V.seg_temporal = hb(1);
            for (int i = 0; i < 3; i++) V.seg_pred[i] = V.seg_temporal ? (hb(1) ? hb(8) : 255) : 255;
        }
        if (hb(1)) {
            V.seg_abs = hb(1);
            for (int i = 0; i < MAX_SEGMENTS; i++)
                for (int j = 0; j < SEG_LVL_MAX; j++) {
                    int v = 0, e = hb(1);
                    V.seg_feat_en[i][j] = e;
                    if (e) {
                        v = hb(segmentation_feature_bits[j]);
                        if (segmentation_feature_signed[j] && hb(1)) v = -v;
                    }
                    V.seg_feat[i][j] = v;
                }
        }
    }
    /* tile */
    int minLog2 = 0, maxLog2 = 1;
    while ((64 << minLog2) < V.sb_cols) minLog2++;
    while ((V.sb_cols >> maxLog2) >= 4) maxLog2++;
    maxLog2--;
    V.tile_cols_log2 = minLog2;
    while (V.tile_cols_log2 < maxLog2) { if (hb(1)) V.tile_cols_log2++; else break; }
    V.tile_rows_log2 = hb(1);
    if (V.tile_rows_log2) V.tile_rows_log2 += hb(1);
    V.header_size = hb(16);
    return 0;
}

/* ======================= intestazione compressa =========================== */
static int inv_recenter_nonneg(int v, int m) {
    if (v > 2 * m) return v;
    if (v & 1) return m - ((v + 1) >> 1);
    return m + (v >> 1);
}
static int diff_update_prob(int prob) {
    if (!RB(252)) return prob;
    int d;
    if (RL(1) == 0) d = RL(4);
    else if (RL(1) == 0) d = RL(4) + 16;
    else if (RL(1) == 0) d = RL(5) + 32;
    else {
        int v = RL(7);
        if (v < 65) d = v + 64;
        else d = (v << 1) - 1 + RL(1);
    }
    int m = prob - 1, v = inv_map_table[d];
    if ((m << 1) <= 255) return 1 + inv_recenter_nonneg(v, m);
    return 255 - inv_recenter_nonneg(v, 255 - 1 - m);
}
static void upd(uint8_t *p, int n) { for (int i = 0; i < n; i++) p[i] = diff_update_prob(p[i]); }
static void upd_mv(uint8_t *p, int n) { for (int i = 0; i < n; i++) if (RB(252)) p[i] = (RL(7) << 1) | 1; }
void compressed_header(void) {
    if (V.lossless) V.tx_mode = ONLY_4X4;
    else {
        V.tx_mode = RL(2);
        if (V.tx_mode == ALLOW_32X32) V.tx_mode += RL(1);
    }
    if (V.tx_mode == TX_MODE_SELECT) {
        for (int i = 0; i < 2; i++) upd(V.fc2.tx[1][i], 1);
        for (int i = 0; i < 2; i++) upd(V.fc2.tx[2][i], 2);
        for (int i = 0; i < 2; i++) upd(V.fc2.tx[3][i], 3);
    }
    int maxTx = tx_mode_to_biggest_tx_size[V.tx_mode];
    for (int t = 0; t <= maxTx; t++)
        if (RL(1))
            for (int i = 0; i < 2; i++)
                for (int j = 0; j < 2; j++)
                    for (int k = 0; k < 6; k++)
                        upd(V.fc.coef[t][i][j][k][0], (k == 0 ? 3 : 6) * 3);
    upd(V.fc2.skip, 3);
    if (!V.intra) {
        upd(&V.fc.inter_mode[0][0], 7 * 3);
        if (V.interp_filter == SWITCHABLE) upd(&V.fc.interp_filter[0][0], 4 * 2);
        upd(V.fc.is_inter, 4);
        int allowed = V.sign_bias[2] != V.sign_bias[1] || V.sign_bias[3] != V.sign_bias[1];
        V.ref_mode = SINGLE_REFERENCE;
        if (allowed && RL(1)) {
            V.ref_mode = RL(1) ? REFERENCE_MODE_SELECT : COMPOUND_REFERENCE;
            if (V.sign_bias[LAST_FRAME] == V.sign_bias[GOLDEN_FRAME]) {
                V.comp_fixed = ALTREF_FRAME; V.comp_var[0] = LAST_FRAME; V.comp_var[1] = GOLDEN_FRAME;
            } else if (V.sign_bias[LAST_FRAME] == V.sign_bias[ALTREF_FRAME]) {
                V.comp_fixed = GOLDEN_FRAME; V.comp_var[0] = LAST_FRAME; V.comp_var[1] = ALTREF_FRAME;
            } else {
                V.comp_fixed = LAST_FRAME; V.comp_var[0] = GOLDEN_FRAME; V.comp_var[1] = ALTREF_FRAME;
            }
        }
        if (V.ref_mode == REFERENCE_MODE_SELECT) upd(V.fc.comp_mode, 5);
        if (V.ref_mode != COMPOUND_REFERENCE) upd(&V.fc.single_ref[0][0], 10);
        if (V.ref_mode != SINGLE_REFERENCE) upd(V.fc.comp_ref, 5);
        upd(&V.fc.y_mode[0][0], 4 * 9);
        upd(&V.fc.partition[0][0], 16 * 3);
        upd_mv(V.fc.mv_joint, 3);
        for (int i = 0; i < 2; i++) {
            upd_mv(&V.fc.mv_sign[i], 1);
            upd_mv(V.fc.mv_class[i], 10);
            upd_mv(&V.fc.mv_class0_bit[i], 1);
            upd_mv(V.fc.mv_bits[i], 10);
        }
        for (int i = 0; i < 2; i++) {
            upd_mv(&V.fc.mv_class0_fr[i][0][0], 6);
            upd_mv(V.fc.mv_fr[i], 3);
        }
        if (V.allow_hp)
            for (int i = 0; i < 2; i++) { upd_mv(&V.fc.mv_class0_hp[i], 1); upd_mv(&V.fc.mv_hp[i], 1); }
    }
}

/* ============================ quantizzatori =============================== */
static void setup_quant(void) {
    for (int s = 0; s < 8; s++) {
        int q = V.base_q;
        if (V.seg_en && V.seg_feat_en[s][SEG_LVL_ALT_Q]) {
            q = V.seg_feat[s][SEG_LVL_ALT_Q];
            if (!V.seg_abs) q += V.base_q;
            q = clip3(0, 255, q);
        }
        V.yq[s][0] = dc_qlookup[0][clip3(0, 255, q + V.dq_ydc)];
        V.yq[s][1] = ac_qlookup[0][clip3(0, 255, q)];
        V.uvq[s][0] = dc_qlookup[0][clip3(0, 255, q + V.dq_uvdc)];
        V.uvq[s][1] = ac_qlookup[0][clip3(0, 255, q + V.dq_uvac)];
    }
}

/* ========================== predizione intra ============================== */
/* x, y: posizione nel piano; mode: modo; scrive il blocco predetto nel fotogramma */
void predict_intra(int plane, int x, int y, int haveLeft, int haveAbove, int notOnRight, int txSz, int mode) {
    Buf *f = &V.bufs[V.cur];
    int stride = plane ? f->cstride : f->stride;
    uint8_t *dst = f->p[plane] + (size_t)y * stride + x;
    int size = 4 << txSz, log2Size = txSz + 2;
    int maxX = ((V.mi_cols * 8) >> (plane ? V.subx : 0)) - 1;
    int maxY = ((V.mi_rows * 8) >> (plane ? V.suby : 0)) - 1;
    uint8_t above[80], left[32];
    uint8_t *ar = above + 16;
    if (haveAbove) {
        const uint8_t *s = dst - stride;
        int n = (notOnRight && txSz == 0) ? 2 * size : size;
        if (x + n - 1 <= maxX) memcpy(ar, s, n);
        else {
            int k = maxX - x + 1;           /* >= 1 */
            memcpy(ar, s, k);
            memset(ar + k, s[k - 1], n - k);
        }
        if (n == size) memset(ar + size, ar[size - 1], size);
        ar[-1] = haveLeft ? s[-1] : 129;
    } else {
        memset(ar, 127, 2 * size);
        ar[-1] = 127;
    }
    if (haveLeft) {
        int n = MIN(size, maxY - y + 1);
        for (int i = 0; i < n; i++) left[i] = dst[i * stride - 1];
        for (int i = n; i < size; i++) left[i] = left[n - 1];
    } else memset(left, 129, size);
    int i, j;
#define D(i, j) dst[(i) * stride + (j)]
#define AVG2(a, b) (((a) + (b) + 1) >> 1)
#define AVG3(a, b, c) (((a) + 2 * (b) + (c) + 2) >> 2)
    switch (mode) {
    case V_PRED:
        for (i = 0; i < size; i++) memcpy(&D(i, 0), ar, size);
        break;
    case H_PRED:
        for (i = 0; i < size; i++) memset(&D(i, 0), left[i], size);
        break;
    case D207_PRED: {
        uint8_t col0[32], col1[32];
        for (i = 0; i < size - 1; i++) col0[i] = AVG2(left[i], left[i + 1]);
        col0[size - 1] = left[size - 1];
        for (i = 0; i < size - 2; i++) col1[i] = AVG3(left[i], left[i + 1], left[i + 2]);
        col1[size - 2] = (left[size - 2] + 3 * left[size - 1] + 2) >> 2;
        col1[size - 1] = left[size - 1];
        /* pred[i][j]: j pari -> col0[i + j/2], j dispari -> col1[i + j/2]; oltre il bordo left[size-1] */
        for (i = 0; i < size; i++)
            for (j = 0; j < size; j++) {
                int k = i + (j >> 1);
                D(i, j) = k >= size ? left[size - 1] : ((j & 1) ? col1[k] : col0[k]);
            }
        break;
    }
    case D45_PRED:
        for (i = 0; i < size; i++)
            for (j = 0; j < size; j++)
                D(i, j) = (i + j + 2 < 2 * size) ? AVG3(ar[i + j], ar[i + j + 1], ar[i + j + 2]) : ar[2 * size - 1];
        break;
    case D63_PRED:
        for (i = 0; i < size; i++)
            for (j = 0; j < size; j++) {
                int k = i / 2 + j;
                D(i, j) = (i & 1) ? AVG3(ar[k], ar[k + 1], ar[k + 2]) : AVG2(ar[k], ar[k + 1]);
            }
        break;
    case D117_PRED: {
        /* riga 0 e 1 dall'alto, colonna 0 dal lato, poi pred[i][j] = pred[i-2][j-1] */
        for (j = 0; j < size; j++) D(0, j) = AVG2(ar[j - 1], ar[j]);
        D(1, 0) = AVG3(left[0], ar[-1], ar[0]);
        for (j = 1; j < size; j++) D(1, j) = AVG3(ar[j - 2], ar[j - 1], ar[j]);
        if (size > 2) D(2, 0) = AVG3(ar[-1], left[0], left[1]);
        for (i = 3; i < size; i++) D(i, 0) = AVG3(left[i - 3], left[i - 2], left[i - 1]);
        for (i = 2; i < size; i++)
            for (j = 1; j < size; j++) D(i, j) = D(i - 2, j - 1);
        break;
    }
    case D135_PRED:
        D(0, 0) = AVG3(left[0], ar[-1], ar[0]);
        for (j = 1; j < size; j++) D(0, j) = AVG3(ar[j - 2], ar[j - 1], ar[j]);
        D(1, 0) = AVG3(ar[-1], left[0], left[1]);
        for (i = 2; i < size; i++) D(i, 0) = AVG3(left[i - 2], left[i - 1], left[i]);
        for (i = 1; i < size; i++)
            for (j = 1; j < size; j++) D(i, j) = D(i - 1, j - 1);
        break;
    case D153_PRED:
        D(0, 0) = AVG2(left[0], ar[-1]);
        for (i = 1; i < size; i++) D(i, 0) = AVG2(left[i - 1], left[i]);
        D(0, 1) = AVG3(left[0], ar[-1], ar[0]);
        D(1, 1) = AVG3(ar[-1], left[0], left[1]);
        for (i = 2; i < size; i++) D(i, 1) = AVG3(left[i - 2], left[i - 1], left[i]);
        for (j = 2; j < size; j++) D(0, j) = AVG3(ar[j - 3], ar[j - 2], ar[j - 1]);
        for (i = 1; i < size; i++)
            for (j = 2; j < size; j++) D(i, j) = D(i - 1, j - 2);
        break;
    case TM_PRED:
        for (i = 0; i < size; i++)
            for (j = 0; j < size; j++) D(i, j) = clip1(ar[j] + left[i] - ar[-1]);
        break;
    default: {
        int sum = 0, avg;
        if (haveLeft && haveAbove) {
            for (i = 0; i < size; i++) sum += left[i] + ar[i];
            avg = (sum + size) >> (log2Size + 1);
        } else if (haveLeft) {
            for (i = 0; i < size; i++) sum += left[i];
            avg = (sum + (size >> 1)) >> log2Size;
        } else if (haveAbove) {
            for (i = 0; i < size; i++) sum += ar[i];
            avg = (sum + (size >> 1)) >> log2Size;
        } else avg = 128;
        for (i = 0; i < size; i++) memset(&D(i, 0), avg, size);
    }
    }
#undef D
}

/* ========================== predizione inter ============================== */
static uint8_t emu[(64 + 8) * (64 + 8)];
static uint8_t ptmp[2][64 * 64];
static int16_t itmp[(64 * 5 + 16) * 64];
/* filtro 8 tap in due passi, come la specifica: src punta al pixel (x0, y0) del riferimento */
static void mc(uint8_t *dst, int ds, const uint8_t *src, int ss, int w, int h, int fx, int fy, int filt) {
    const int *kx = subpel_filters[filt][fx], *ky = subpel_filters[filt][fy];
    if (fx == 0 && fy == 0) {
        for (int r = 0; r < h; r++) memcpy(dst + r * ds, src + r * ss, w);
    } else if (fy == 0) {
        for (int r = 0; r < h; r++)
            for (int c = 0; c < w; c++) {
                const uint8_t *s = src + r * ss + c - 3;
                int sum = 0;
                for (int t = 0; t < 8; t++) sum += kx[t] * s[t];
                dst[r * ds + c] = clip1((sum + 64) >> 7);
            }
    } else if (fx == 0) {
        for (int r = 0; r < h; r++)
            for (int c = 0; c < w; c++) {
                const uint8_t *s = src + (r - 3) * ss + c;
                int sum = 0;
                for (int t = 0; t < 8; t++) sum += ky[t] * s[t * ss];
                dst[r * ds + c] = clip1((sum + 64) >> 7);
            }
    } else {
        for (int r = 0; r < h + 7; r++)
            for (int c = 0; c < w; c++) {
                const uint8_t *s = src + (r - 3) * ss + c - 3;
                int sum = 0;
                for (int t = 0; t < 8; t++) sum += kx[t] * s[t];
                itmp[r * 64 + c] = clip1((sum + 64) >> 7);
            }
        for (int r = 0; r < h; r++)
            for (int c = 0; c < w; c++) {
                int sum = 0;
                for (int t = 0; t < 8; t++) sum += ky[t] * itmp[(r + t) * 64 + c];
                dst[r * ds + c] = clip1((sum + 64) >> 7);
            }
    }
}
/* caso generale (riferimento di dimensioni diverse): la specifica alla lettera */
static void mc_scaled(uint8_t *dst, int ds, Buf *ref, int plane, int startX, int startY, int stepX, int stepY,
                      int w, int h, int lastX, int lastY, int filt) {
    int rs = plane ? ref->cstride : ref->stride;
    const uint8_t *rp = ref->p[plane];
    int ih = (((h - 1) * stepY + 15) >> 4) + 8;
    for (int r = 0; r < ih; r++)
        for (int c = 0; c < w; c++) {
            int s = 0, p = startX + stepX * c;
            int yy = clip3(0, lastY, (startY >> 4) + r - 3);
            for (int t = 0; t < 8; t++)
                s += subpel_filters[filt][p & 15][t] * rp[yy * rs + clip3(0, lastX, (p >> 4) + t - 3)];
            itmp[r * 64 + c] = clip1((s + 64) >> 7);
        }
    for (int r = 0; r < h; r++)
        for (int c = 0; c < w; c++) {
            int s = 0, p = (startY & 15) + stepY * r;
            for (int t = 0; t < 8; t++) s += subpel_filters[filt][p & 15][t] * itmp[((p >> 4) + t) * 64 + c];
            dst[r * ds + c] = clip1((s + 64) >> 7);
        }
}
static int rmq2(int v) { return (v < 0 ? v - 1 : v + 1) / 2; }
static int rmq4(int v) { return (v < 0 ? v - 2 : v + 2) / 4; }
void predict_inter(int plane, int x, int y, int w, int h, int blockIdx) {
    Buf *f = &V.bufs[V.cur];
    int ds = plane ? f->cstride : f->stride;
    uint8_t *dst = f->p[plane] + (size_t)y * ds + x;
    int isCompound = V.ref_frame[1] > INTRA_FRAME;
    int sx = plane ? V.subx : 0, sy = plane ? V.suby : 0;
    for (int rl = 0; rl < 1 + isCompound; rl++) {
        int mv[2];
        if (plane == 0 || V.mi_size >= BLOCK_8X8) { mv[0] = V.block_mvs[rl][blockIdx][0]; mv[1] = V.block_mvs[rl][blockIdx][1]; }
        else for (int c = 0; c < 2; c++)
            mv[c] = rmq4(V.block_mvs[rl][0][c] + V.block_mvs[rl][1][c] + V.block_mvs[rl][2][c] + V.block_mvs[rl][3][c]);
        int bh = num_8x8_blocks_high_lookup[V.mi_size], bw = num_8x8_blocks_wide_lookup[V.mi_size];
        int top = -((V.mi_row * MI_SIZE) * 16) >> sy;
        int bottom = (((V.mi_rows - bh - V.mi_row) * MI_SIZE) * 16) >> sy;
        int lft = -((V.mi_col * MI_SIZE) * 16) >> sx;
        int rgt = (((V.mi_cols - bw - V.mi_col) * MI_SIZE) * 16) >> sx;
        int spelLeft = (INTERP_EXTEND + ((bw * MI_SIZE) >> sx)) << 4, spelRight = spelLeft - 16;
        int spelTop = (INTERP_EXTEND + ((bh * MI_SIZE) >> sy)) << 4, spelBottom = spelTop - 16;
        int cmv0 = clip3(top - spelTop, bottom + spelBottom, (2 * mv[0]) >> sy);
        int cmv1 = clip3(lft - spelLeft, rgt + spelRight, (2 * mv[1]) >> sx);
        int refIdx = V.ref_idx[V.ref_frame[rl] - LAST_FRAME];
        Buf *ref = &V.bufs[V.store[refIdx]];
        int lastX = ((V.ref_w[refIdx] + sx) >> sx) - 1, lastY = ((V.ref_h[refIdx] + sy) >> sy) - 1;
        uint8_t *out = isCompound ? ptmp[rl] : dst;
        int os = isCompound ? 64 : ds;
        if (V.ref_w[refIdx] == V.width && V.ref_h[refIdx] == V.height) {
            int sX = (x << 4) + cmv1, sY = (y << 4) + cmv0;
            int x0 = sX >> 4, y0 = sY >> 4, fx = sX & 15, fy = sY & 15;
            int rs = plane ? ref->cstride : ref->stride;
            const uint8_t *src;
            int ss;
            if (x0 - 3 >= 0 && x0 + w + 4 <= lastX && y0 - 3 >= 0 && y0 + h + 4 <= lastY) {
                src = ref->p[plane] + (size_t)y0 * rs + x0;
                ss = rs;
            } else {
                /* blocco con i bordi ripetuti */
                for (int r = 0; r < h + 7; r++)
                    for (int c = 0; c < w + 7; c++)
                        emu[r * 72 + c] = ref->p[plane][(size_t)clip3(0, lastY, y0 - 3 + r) * rs + clip3(0, lastX, x0 - 3 + c)];
                src = emu + 3 * 72 + 3;
                ss = 72;
            }
            mc(out, os, src, ss, w, h, fx, fy, V.interp);
        } else {
            int xScale = (V.ref_w[refIdx] << 14) / V.width, yScale = (V.ref_h[refIdx] << 14) / V.height;
            int baseX = (int)(((int64_t)x * xScale) >> 14), baseY = (int)(((int64_t)y * yScale) >> 14);
            int lumaX = plane ? x << V.subx : x, lumaY = plane ? y << V.suby : y;
            int fracX = (int)(((int64_t)16 * lumaX * xScale) >> 14) & 15;
            int fracY = (int)(((int64_t)16 * lumaY * yScale) >> 14) & 15;
            int dX = (int)(((int64_t)cmv1 * xScale) >> 14) + fracX;
            int dY = (int)(((int64_t)cmv0 * yScale) >> 14) + fracY;
            mc_scaled(out, os, ref, plane, (baseX << 4) + dX, (baseY << 4) + dY, (16 * xScale) >> 14,
                      (16 * yScale) >> 14, w, h, lastX, lastY, V.interp);
        }
    }
    if (isCompound)
        for (int i = 0; i < h; i++)
            for (int j = 0; j < w; j++) dst[i * ds + j] = (ptmp[0][i * 64 + j] + ptmp[1][i * 64 + j] + 1) >> 1;
}

/* ===================== trasformata inversa e somma ======================== */
static void iwht4(int32_t *t, int shift) {
    int a = t[0] >> shift, c = t[1] >> shift, d = t[2] >> shift, b = t[3] >> shift;
    a += c; d -= b;
    int e = (a - d) >> 1;
    b = e - b; c = e - c;
    a -= b; d += c;
    t[0] = a; t[1] = b; t[2] = c; t[3] = d;
}
typedef void (*tx1d)(int32_t *);
static const tx1d idcts[4] = {idct4, idct8, idct16, idct32};
static const tx1d iadsts[3] = {iadst4, iadst8, iadst16};
/* eob: numero di coefficienti letti (ultimo + 1) */
void reconstruct(int plane, int x, int y, int txSz, int eob) {
    Buf *f = &V.bufs[V.cur];
    int stride = plane ? f->cstride : f->stride;
    uint8_t *dst = f->p[plane] + (size_t)y * stride + x;
    int n = 2 + txSz, n0 = 1 << n;
    int32_t *c = V.coef;
    if (V.lossless) {
        int32_t t[4];
        for (int i = 0; i < 4; i++) iwht4(c + 4 * i, 2);
        for (int j = 0; j < 4; j++) {
            for (int i = 0; i < 4; i++) t[i] = c[i * 4 + j];
            iwht4(t, 0);
            for (int i = 0; i < 4; i++) dst[i * stride + j] = clip1(dst[i * stride + j] + t[i]);
        }
        memset(c, 0, 16 * sizeof *c);
        return;
    }
    int shift = MIN(6, n + 2);
    if (eob == 1 && V.tx_type == DCT_DCT) {
        int a = (c[0] * 11585 + 8192) >> 14;
        int b = (a * 11585 + 8192) >> 14;
        int v = (b + (1 << (shift - 1))) >> shift;
        for (int i = 0; i < n0; i++)
            for (int j = 0; j < n0; j++) dst[i * stride + j] = clip1(dst[i * stride + j] + v);
        c[0] = 0;
        return;
    }
    tx1d row = (V.tx_type == DCT_DCT || V.tx_type == ADST_DCT) ? idcts[txSz] : iadsts[txSz];
    tx1d col = (V.tx_type == DCT_DCT || V.tx_type == DCT_ADST) ? idcts[txSz] : iadsts[txSz];
    for (int i = 0; i < n0; i++) {
        int32_t *r = c + i * n0, nz = 0;
        for (int j = 0; j < n0; j++) nz |= r[j];
        if (nz) row(r);
    }
    int32_t t[32];
    for (int j = 0; j < n0; j++) {
        for (int i = 0; i < n0; i++) t[i] = c[i * n0 + j];
        col(t);
        for (int i = 0; i < n0; i++)
            dst[i * stride + j] = clip1(dst[i * stride + j] + ((t[i] + (1 << (shift - 1))) >> shift));
    }
    memset(c, 0, n0 * n0 * sizeof *c);
}

/* ============================ coefficienti ================================ */
/* legge i coefficienti di un blocco di trasformata e li dequantizza in V.coef -> eob */
int tokens(int plane, int startX, int startY, int txSz, int blockIdx) {
    int segEob = 16 << (txSz << 1);
    int tt;
    if (plane > 0 || txSz == TX_32X32) tt = DCT_DCT;
    else if (txSz == TX_4X4) {
        if (V.lossless || V.is_inter) tt = DCT_DCT;
        else tt = mode2txfm_map[V.mi_size < BLOCK_8X8 ? V.sub_modes[blockIdx] : V.y_mode];
    } else tt = mode2txfm_map[V.y_mode];
    V.tx_type = tt;
    int sk = tt == DCT_ADST ? 1 : tt == ADST_DCT ? 2 : 0;
    const int *scan = scans[txSz][sk];
    const int16_t (*nb)[2] = nbtab[txSz][sk];
    const int *band = txSz == TX_4X4 ? coefband_4x4 : coefband_8x8plus;
    int ptype = plane > 0, ref = V.is_inter;
    int dqs = txSz == TX_32X32;
    int *q = plane ? V.uvq[V.segment_id] : V.yq[V.segment_id];
    /* contesto iniziale */
    int sx = plane ? V.subx : 0, sy = plane ? V.suby : 0;
    int maxX = (2 * V.mi_cols) >> sx, maxY = (2 * V.mi_rows) >> sy;
    int x4 = startX >> 2, y4 = startY >> 2, above = 0, left = 0;
    for (int i = 0; i < (1 << txSz); i++) {
        if (x4 + i < maxX) above |= V.above_nz[plane][x4 + i];
        if (y4 + i < maxY) left |= V.left_nz[plane][(y4 + i) & 15];
    }
    int ctx = above + left;
    uint8_t (*probs)[6][3] = V.fc.coef[txSz][ptype][ref];
    uint32_t (*ct)[6][4] = V.cnt.token[txSz][ptype][ref];
    uint32_t (*cm)[6][2] = V.cnt.more_coefs[txSz][ptype][ref];
    uint8_t *tc = V.token_cache;
    int c = 0, checkEob = 1;
    for (; c < segEob; c++) {
        int b = band[c];
        if (c) ctx = (1 + tc[nb[c][0]] + tc[nb[c][1]]) >> 1;
        uint8_t *p = probs[b][ctx];
        if (checkEob) {
            int more = RB(p[0]);
            cm[b][ctx][more]++;
            if (!more) break;
        }
        int pos = scan[c];
        if (!RB(p[1])) {                      /* ZERO_TOKEN */
            ct[b][ctx][0]++;
            tc[pos] = 0;
            checkEob = 0;
            continue;
        }
        checkEob = 1;
        int coef;
        if (!RB(p[2])) {                      /* ONE_TOKEN */
            ct[b][ctx][1]++;
            tc[pos] = 1;
            coef = 1;
        } else {
            ct[b][ctx][2]++;
            const uint8_t *pp = pareto8[p[2]];
            int token;
            /* resto dell'albero dal nodo 4 (indice 2 di pareto8 = nodo 2) */
            int nn = 4;
            do { nn = t_token[nn + RB(pp[(nn >> 1) - 2])]; } while (nn > 0);
            token = -nn;
            tc[pos] = energy_class[token];
            if (token <= FOUR_TOKEN) coef = token;
            else {
                int cat = extra_bits[token][0], ne = extra_bits[token][1];
                coef = extra_bits[token][2];
                for (int e = 0; e < ne; e++) coef += RB(cat_probs[cat][e]) << (ne - 1 - e);
            }
        }
        int v = (coef * q[c > 0]) >> dqs;
        V.coef[pos] = RB(128) ? -v : v;
    }
    return c;
}

/* ============================== residuo =================================== */
static int plane_bsize(int bs, int plane) { return ss_size_lookup[bs][plane ? V.subx : 0][plane ? V.suby : 0]; }
void residual(void) {
    int bsize = V.mi_size < BLOCK_8X8 ? BLOCK_8X8 : V.mi_size;
    for (int plane = 0; plane < 3; plane++) {
        int txSz = plane == 0 ? V.tx_size
                   : (V.mi_size < BLOCK_8X8 ? TX_4X4 : MIN(V.tx_size, max_txsize_lookup[plane_bsize(V.mi_size, 1)]));
        int step = 1 << txSz;
        int psz = plane_bsize(bsize, plane);
        int w4 = num_4x4_blocks_wide_lookup[psz], h4 = num_4x4_blocks_high_lookup[psz];
        int subX = plane ? V.subx : 0, subY = plane ? V.suby : 0;
        int baseX = (V.mi_col * 8) >> subX, baseY = (V.mi_row * 8) >> subY;
        if (V.is_inter) {
            if (V.mi_size < BLOCK_8X8)
                for (int y = 0; y < h4; y++)
                    for (int x = 0; x < w4; x++) predict_inter(plane, baseX + 4 * x, baseY + 4 * y, 4, 4, y * w4 + x);
            else predict_inter(plane, baseX, baseY, w4 * 4, h4 * 4, 0);
        }
        int maxx = (V.mi_cols * 8) >> subX, maxy = (V.mi_rows * 8) >> subY;
        int blockIdx = 0;
        uint8_t *an = V.above_nz[plane], *ln = V.left_nz[plane];
        for (int y = 0; y < h4; y += step)
            for (int x = 0; x < w4; x += step) {
                int sX = baseX + 4 * x, sY = baseY + 4 * y, nz = 0;
                if (sX < maxx && sY < maxy) {
                    if (!V.is_inter) {
                        int mode = plane ? V.uv_mode : (V.mi_size >= BLOCK_8X8 ? V.y_mode : V.sub_modes[blockIdx]);
                        predict_intra(plane, sX, sY, V.avail_l || x > 0, V.avail_u || y > 0, x + step < w4, txSz, mode);
                    }
                    if (!V.skip) {
                        int eob = tokens(plane, sX, sY, txSz, blockIdx);
                        if (eob) { nz = 1; V.eob_total++; reconstruct(plane, sX, sY, txSz, eob); }
                    }
                }
                memset(an + (sX >> 2), nz, step);
                memset(ln + ((sY >> 2) & 15), nz, step);
                blockIdx++;
            }
    }
}

/* ========================= informazioni di modo =========================== */
static MI *mi_at(int r, int c) { return &V.mi[r * V.mi_stride + c]; }
static int seg_active(int f) { return V.seg_en && V.seg_feat_en[V.segment_id][f]; }
static void read_skip(void) {
    if (seg_active(SEG_LVL_SKIP)) { V.skip = 1; return; }
    int ctx = 0;
    if (V.avail_u) ctx += mi_at(V.mi_row - 1, V.mi_col)->skip;
    if (V.avail_l) ctx += mi_at(V.mi_row, V.mi_col - 1)->skip;
    V.skip = RB(V.fc2.skip[ctx]);
    V.cnt.skip[ctx][V.skip]++;
}
static void read_tx_size(int allowSelect) {
    int maxTx = max_txsize_lookup[V.mi_size];
    if (allowSelect && V.tx_mode == TX_MODE_SELECT && V.mi_size >= BLOCK_8X8) {
        int above = maxTx, left = maxTx;
        MI *a = V.avail_u ? mi_at(V.mi_row - 1, V.mi_col) : 0, *l = V.avail_l ? mi_at(V.mi_row, V.mi_col - 1) : 0;
        if (a && !a->skip) above = a->tx_size;
        if (l && !l->skip) left = l->tx_size;
        if (!l) left = above;
        if (!a) above = left;
        int ctx = (above + left) > maxTx;
        const int8_t *t = maxTx == TX_32X32 ? t_tx32 : maxTx == TX_16X16 ? t_tx16 : t_tx8;
        V.tx_size = RT(t, V.fc2.tx[maxTx][ctx]);
        V.cnt.tx_size[maxTx][ctx][V.tx_size]++;
    } else V.tx_size = MIN(maxTx, tx_mode_to_biggest_tx_size[V.tx_mode]);
}
void intra_frame_mode_info(void) {
    V.segment_id = (V.seg_en && V.seg_map) ? RT(t_segment, V.seg_tree) : 0;
    read_skip();
    read_tx_size(1);
    V.ref_frame[0] = INTRA_FRAME; V.ref_frame[1] = NONE;
    V.is_inter = 0;
    MI *a = V.avail_u ? mi_at(V.mi_row - 1, V.mi_col) : 0, *l = V.avail_l ? mi_at(V.mi_row, V.mi_col - 1) : 0;
    if (V.mi_size >= BLOCK_8X8) {
        int am = a ? a->sub_modes[2] : DC_PRED, lm = l ? l->sub_modes[1] : DC_PRED;
        uint8_t pr[9];
        cp8(pr, kf_y_mode_probs[am][lm], 9);
        V.y_mode = RT(t_intra, pr);
        memset(V.sub_modes, V.y_mode, 4);
    } else {
        int w = num_4x4_blocks_wide_lookup[V.mi_size], h = num_4x4_blocks_high_lookup[V.mi_size], m = 0;
        for (int idy = 0; idy < 2; idy += h)
            for (int idx = 0; idx < 2; idx += w) {
                int am = idy ? V.sub_modes[idx] : (a ? a->sub_modes[2 + idx] : DC_PRED);
                int lm = idx ? V.sub_modes[idy * 2] : (l ? l->sub_modes[1 + idy * 2] : DC_PRED);
                uint8_t pr[9];
                cp8(pr, kf_y_mode_probs[am][lm], 9);
                m = RT(t_intra, pr);
                for (int y2 = 0; y2 < h; y2++)
                    for (int x2 = 0; x2 < w; x2++) V.sub_modes[(idy + y2) * 2 + idx + x2] = m;
            }
        V.y_mode = m;
    }
    uint8_t pr[9];
    cp8(pr, kf_uv_mode_probs[V.y_mode], 9);
    V.uv_mode = RT(t_intra, pr);
}
static int get_segment_id(void) {
    int bw = num_8x8_blocks_wide_lookup[V.mi_size], bh = num_8x8_blocks_high_lookup[V.mi_size];
    int xm = MIN(V.mi_cols - V.mi_col, bw), ym = MIN(V.mi_rows - V.mi_row, bh), seg = 7;
    for (int y = 0; y < ym; y++)
        for (int x = 0; x < xm; x++) seg = MIN(seg, V.prev_seg[(V.mi_row + y) * V.mi_stride + V.mi_col + x]);
    return seg;
}
static void inter_segment_id(void) {
    if (!V.seg_en) { V.segment_id = 0; return; }
    int pred = get_segment_id();
    if (!V.seg_map) { V.segment_id = pred; return; }
    if (V.seg_temporal) {
        int ctx = V.left_seg[V.mi_row & 7] + V.above_seg[V.mi_col];
        int sp = RB(V.seg_pred[ctx]);
        V.segment_id = sp ? pred : RT(t_segment, V.seg_tree);
        memset(V.above_seg + V.mi_col, sp, num_8x8_blocks_wide_lookup[V.mi_size]);
        int bh = num_8x8_blocks_high_lookup[V.mi_size];
        for (int i = 0; i < bh; i++) V.left_seg[(V.mi_row + i) & 7] = sp;
    } else V.segment_id = RT(t_segment, V.seg_tree);
}
static void intra_block_mode_info(void) {
    V.ref_frame[0] = INTRA_FRAME; V.ref_frame[1] = NONE;
    if (V.mi_size >= BLOCK_8X8) {
        int ctx = size_group_lookup[V.mi_size];
        V.y_mode = RT(t_intra, V.fc.y_mode[ctx]);
        V.cnt.intra_mode[ctx][V.y_mode]++;
        memset(V.sub_modes, V.y_mode, 4);
    } else {
        int w = num_4x4_blocks_wide_lookup[V.mi_size], h = num_4x4_blocks_high_lookup[V.mi_size], m = 0;
        for (int idy = 0; idy < 2; idy += h)
            for (int idx = 0; idx < 2; idx += w) {
                m = RT(t_intra, V.fc.y_mode[0]);
                V.cnt.intra_mode[0][m]++;
                for (int y2 = 0; y2 < h; y2++)
                    for (int x2 = 0; x2 < w; x2++) V.sub_modes[(idy + y2) * 2 + idx + x2] = m;
            }
        V.y_mode = m;
    }
    V.uv_mode = RT(t_intra, V.fc.uv_mode[V.y_mode]);
    V.cnt.uv_mode[V.y_mode][V.uv_mode]++;
}

/* contesti dei riferimenti (specifica 9.3.2) */
#define AvailU V.avail_u
#define AvailL V.avail_l
#define AboveIntra V.above_intra
#define LeftIntra V.left_intra
#define AboveSingle V.above_single
#define LeftSingle V.left_single
#define AboveRefFrame V.above_ref
#define LeftRefFrame V.left_ref
#define CompFixedRef V.comp_fixed
#define CompVarRef V.comp_var
static int ctx_comp_mode(void) {
    int ctx;
    if (AvailU && AvailL) {
        if (AboveSingle && LeftSingle) ctx = (AboveRefFrame[0] == CompFixedRef) ^ (LeftRefFrame[0] == CompFixedRef);
        else if (AboveSingle) ctx = 2 + (AboveRefFrame[0] == CompFixedRef || AboveIntra);
        else if (LeftSingle) ctx = 2 + (LeftRefFrame[0] == CompFixedRef || LeftIntra);
        else ctx = 4;
    } else if (AvailU) ctx = AboveSingle ? AboveRefFrame[0] == CompFixedRef : 3;
    else if (AvailL) ctx = LeftSingle ? LeftRefFrame[0] == CompFixedRef : 3;
    else ctx = 1;
    return ctx;
}
static int ctx_comp_ref(void) {
    int FixRefIdx = V.sign_bias[CompFixedRef], VarRefIdx = !FixRefIdx, ctx;
    if (AvailU && AvailL) {
        if (AboveIntra && LeftIntra) ctx = 2;
        else if (LeftIntra) {
            if (AboveSingle) ctx = 1 + 2 * (AboveRefFrame[0] != CompVarRef[1]);
            else ctx = 1 + 2 * (AboveRefFrame[VarRefIdx] != CompVarRef[1]);
        } else if (AboveIntra) {
            if (LeftSingle) ctx = 1 + 2 * (LeftRefFrame[0] != CompVarRef[1]);
            else ctx = 1 + 2 * (LeftRefFrame[VarRefIdx] != CompVarRef[1]);
        } else {
            int vrfa = AboveSingle ? AboveRefFrame[0] : AboveRefFrame[VarRefIdx];
            int vrfl = LeftSingle ? LeftRefFrame[0] : LeftRefFrame[VarRefIdx];
            if (vrfa == vrfl && CompVarRef[1] == vrfa) ctx = 0;
            else if (LeftSingle && AboveSingle) {
                if ((vrfa == CompFixedRef && vrfl == CompVarRef[0]) || (vrfl == CompFixedRef && vrfa == CompVarRef[0])) ctx = 4;
                else if (vrfa == vrfl) ctx = 3;
                else ctx = 1;
            } else if (LeftSingle || AboveSingle) {
                int vrfc = LeftSingle ? vrfa : vrfl, rfs = AboveSingle ? vrfa : vrfl;
                if (vrfc == CompVarRef[1] && rfs != CompVarRef[1]) ctx = 1;
                else if (rfs == CompVarRef[1] && vrfc != CompVarRef[1]) ctx = 2;
                else ctx = 4;
            } else if (vrfa == vrfl) ctx = 4;
            else ctx = 2;
        }
    } else if (AvailU) {
        if (AboveIntra) ctx = 2;
        else if (AboveSingle) ctx = 3 * (AboveRefFrame[0] != CompVarRef[1]);
        else ctx = 4 * (AboveRefFrame[VarRefIdx] != CompVarRef[1]);
    } else if (AvailL) {
        if (LeftIntra) ctx = 2;
        else if (LeftSingle) ctx = 3 * (LeftRefFrame[0] != CompVarRef[1]);
        else ctx = 4 * (LeftRefFrame[VarRefIdx] != CompVarRef[1]);
    } else ctx = 2;
    return ctx;
}
static int ctx_single_ref_p1(void) {
    int ctx;
    if (AvailU && AvailL) {
        if (AboveIntra && LeftIntra) ctx = 2;
        else if (LeftIntra) {
            if (AboveSingle) ctx = 4 * (AboveRefFrame[0] == LAST_FRAME);
            else ctx = 1 + (AboveRefFrame[0] == LAST_FRAME || AboveRefFrame[1] == LAST_FRAME);
        } else if (AboveIntra) {
            if (LeftSingle) ctx = 4 * (LeftRefFrame[0] == LAST_FRAME);
            else ctx = 1 + (LeftRefFrame[0] == LAST_FRAME || LeftRefFrame[1] == LAST_FRAME);
        } else {
            if (AboveSingle && LeftSingle) ctx = 2 * (AboveRefFrame[0] == LAST_FRAME) + 2 * (LeftRefFrame[0] == LAST_FRAME);
            else if (!AboveSingle && !LeftSingle)
                ctx = 1 + (AboveRefFrame[0] == LAST_FRAME || AboveRefFrame[1] == LAST_FRAME ||
                           LeftRefFrame[0] == LAST_FRAME || LeftRefFrame[1] == LAST_FRAME);
            else {
                int rfs = AboveSingle ? AboveRefFrame[0] : LeftRefFrame[0];
                int crf1 = AboveSingle ? LeftRefFrame[0] : AboveRefFrame[0];
                int crf2 = AboveSingle ? LeftRefFrame[1] : AboveRefFrame[1];
                if (rfs == LAST_FRAME) ctx = 3 + (crf1 == LAST_FRAME || crf2 == LAST_FRAME);
                else ctx = crf1 == LAST_FRAME || crf2 == LAST_FRAME;
            }
        }
    } else if (AvailU) {
        if (AboveIntra) ctx = 2;
        else if (AboveSingle) ctx = 4 * (AboveRefFrame[0] == LAST_FRAME);
        else ctx = 1 + (AboveRefFrame[0] == LAST_FRAME || AboveRefFrame[1] == LAST_FRAME);
    } else if (AvailL) {
        if (LeftIntra) ctx = 2;
        else if (LeftSingle) ctx = 4 * (LeftRefFrame[0] == LAST_FRAME);
        else ctx = 1 + (LeftRefFrame[0] == LAST_FRAME || LeftRefFrame[1] == LAST_FRAME);
    } else ctx = 2;
    return ctx;
}
static int ctx_single_ref_p2(void) {
    int ctx;
    if (AvailU && AvailL) {
        if (AboveIntra && LeftIntra) ctx = 2;
        else if (LeftIntra) {
            if (AboveSingle) {
                if (AboveRefFrame[0] == LAST_FRAME) ctx = 3;
                else ctx = 4 * (AboveRefFrame[0] == GOLDEN_FRAME);
            } else ctx = 1 + 2 * (AboveRefFrame[0] == GOLDEN_FRAME || AboveRefFrame[1] == GOLDEN_FRAME);
        } else if (AboveIntra) {
            if (LeftSingle) {
                if (LeftRefFrame[0] == LAST_FRAME) ctx = 3;
                else ctx = 4 * (LeftRefFrame[0] == GOLDEN_FRAME);
            } else ctx = 1 + 2 * (LeftRefFrame[0] == GOLDEN_FRAME || LeftRefFrame[1] == GOLDEN_FRAME);
        } else {
            if (AboveSingle && LeftSingle) {
                if (AboveRefFrame[0] == LAST_FRAME && LeftRefFrame[0] == LAST_FRAME) ctx = 3;
                else if (AboveRefFrame[0] == LAST_FRAME) ctx = 4 * (LeftRefFrame[0] == GOLDEN_FRAME);
                else if (LeftRefFrame[0] == LAST_FRAME) ctx = 4 * (AboveRefFrame[0] == GOLDEN_FRAME);
                else ctx = 2 * (AboveRefFrame[0] == GOLDEN_FRAME) + 2 * (LeftRefFrame[0] == GOLDEN_FRAME);
            } else if (!AboveSingle && !LeftSingle) {
                if (AboveRefFrame[0] == LeftRefFrame[0] && AboveRefFrame[1] == LeftRefFrame[1])
                    ctx = 3 * (AboveRefFrame[0] == GOLDEN_FRAME || AboveRefFrame[1] == GOLDEN_FRAME);
                else ctx = 2;
            } else {
                int rfs = AboveSingle ? AboveRefFrame[0] : LeftRefFrame[0];
                int crf1 = AboveSingle ? LeftRefFrame[0] : AboveRefFrame[0];
                int crf2 = AboveSingle ? LeftRefFrame[1] : AboveRefFrame[1];
                if (rfs == GOLDEN_FRAME) ctx = 3 + (crf1 == GOLDEN_FRAME || crf2 == GOLDEN_FRAME);
                else if (rfs == ALTREF_FRAME) ctx = crf1 == GOLDEN_FRAME || crf2 == GOLDEN_FRAME;
                else ctx = 1 + 2 * (crf1 == GOLDEN_FRAME || crf2 == GOLDEN_FRAME);
            }
        }
    } else if (AvailU) {
        if (AboveIntra || (AboveRefFrame[0] == LAST_FRAME && AboveSingle)) ctx = 2;
        else if (AboveSingle) ctx = 4 * (AboveRefFrame[0] == GOLDEN_FRAME);
        else ctx = 3 * (AboveRefFrame[0] == GOLDEN_FRAME || AboveRefFrame[1] == GOLDEN_FRAME);
    } else if (AvailL) {
        if (LeftIntra || (LeftRefFrame[0] == LAST_FRAME && LeftSingle)) ctx = 2;
        else if (LeftSingle) ctx = 4 * (LeftRefFrame[0] == GOLDEN_FRAME);
        else ctx = 3 * (LeftRefFrame[0] == GOLDEN_FRAME || LeftRefFrame[1] == GOLDEN_FRAME);
    } else ctx = 2;
    return ctx;
}
static void read_ref_frames(void) {
    if (seg_active(SEG_LVL_REF_FRAME)) {
        V.ref_frame[0] = V.seg_feat[V.segment_id][SEG_LVL_REF_FRAME];
        V.ref_frame[1] = NONE;
        return;
    }
    int comp;
    if (V.ref_mode == REFERENCE_MODE_SELECT) {
        int ctx = ctx_comp_mode();
        comp = RB(V.fc.comp_mode[ctx]);
        V.cnt.comp_mode[ctx][comp]++;
    } else comp = V.ref_mode;
    if (comp == COMPOUND_REFERENCE) {
        int idx = V.sign_bias[V.comp_fixed], ctx = ctx_comp_ref();
        int cr = RB(V.fc.comp_ref[ctx]);
        V.cnt.comp_ref[ctx][cr]++;
        V.ref_frame[idx] = V.comp_fixed;
        V.ref_frame[!idx] = V.comp_var[cr];
    } else {
        int ctx = ctx_single_ref_p1(), p1 = RB(V.fc.single_ref[ctx][0]);
        V.cnt.single_ref[ctx][0][p1]++;
        if (p1) {
            int c2 = ctx_single_ref_p2(), p2 = RB(V.fc.single_ref[c2][1]);
            V.cnt.single_ref[c2][1][p2]++;
            V.ref_frame[0] = p2 ? ALTREF_FRAME : GOLDEN_FRAME;
        } else V.ref_frame[0] = LAST_FRAME;
        V.ref_frame[1] = NONE;
    }
}

/* ===================== predizione dei vettori (6.5) ======================= */
static int clamp_row(int v, int border) {
    int bh = num_8x8_blocks_high_lookup[V.mi_size];
    return clip3(-((V.mi_row * MI_SIZE) * 8) - border, ((V.mi_rows - bh - V.mi_row) * MI_SIZE) * 8 + border, v);
}
static int clamp_col(int v, int border) {
    int bw = num_8x8_blocks_wide_lookup[V.mi_size];
    return clip3(-((V.mi_col * MI_SIZE) * 8) - border, ((V.mi_cols - bw - V.mi_col) * MI_SIZE) * 8 + border, v);
}
static void add_ref(int r0, int c0) {
    if (V.ref_count >= 2) return;
    if (V.ref_count && r0 == V.ref_list[0][0] && c0 == V.ref_list[0][1]) return;
    V.ref_list[V.ref_count][0] = r0;
    V.ref_list[V.ref_count][1] = c0;
    V.ref_count++;
}
/* aggiunge il vettore della lista j del blocco m (scalato col segno se serve) */
static void add_diff(const MI *m, int refFrame) {
    int f0 = m->ref[0], f1 = m->ref[1];
    int same = m->mv[0][3][0] == m->mv[1][3][0] && m->mv[0][3][1] == m->mv[1][3][1];
    if (f0 > INTRA_FRAME && f0 != refFrame) {
        int r = m->mv[0][3][0], c = m->mv[0][3][1];
        if (V.sign_bias[f0] != V.sign_bias[refFrame]) { r = -r; c = -c; }
        add_ref(r, c);
    }
    if (f1 > INTRA_FRAME && f1 != refFrame && !same) {
        int r = m->mv[1][3][0], c = m->mv[1][3][1];
        if (V.sign_bias[f1] != V.sign_bias[refFrame]) { r = -r; c = -c; }
        add_ref(r, c);
    }
}
static void add_same(const MI *m, int refFrame) {
    for (int j = 0; j < 2; j++)
        if (m->ref[j] == refFrame) { add_ref(m->mv[j][3][0], m->mv[j][3][1]); return; }
}
void find_mv_refs(int refFrame, int block) {
    V.ref_count = 0;
    int different = 0, counter = 0;
    V.ref_list[0][0] = V.ref_list[0][1] = V.ref_list[1][0] = V.ref_list[1][1] = 0;
    const int (*search)[2] = mv_ref_blocks[V.mi_size];
    const MI *cand[8];
    for (int i = 0; i < 8; i++) {
        int r = V.mi_row + search[i][0], c = V.mi_col + search[i][1];
        cand[i] = (r >= 0 && r < V.mi_rows && c >= V.col_start && c < V.col_end) ? mi_at(r, c) : 0;
    }
    for (int i = 0; i < 2; i++) {
        const MI *m = cand[i];
        if (!m) continue;
        different = 1;
        counter += mode_2_counter[m->y_mode];
        for (int j = 0; j < 2; j++)
            if (m->ref[j] == refFrame) {
                int idx = block >= 0 ? idx_n_column_to_subblock[block][search[i][1] == 0] : 3;
                add_ref(m->mv[j][idx][0], m->mv[j][idx][1]);
                break;
            }
    }
    for (int i = 2; i < 8; i++)
        if (cand[i]) { different = 1; add_same(cand[i], refFrame); }
    const MI *pm = V.use_prev_mvs ? &V.prev_mi[V.mi_row * V.mi_stride + V.mi_col] : 0;
    if (pm) add_same(pm, refFrame);
    if (different)
        for (int i = 0; i < 8; i++)
            if (cand[i]) add_diff(cand[i], refFrame);
    if (pm) add_diff(pm, refFrame);
    V.mode_ctx[refFrame] = counter_to_context[counter];
    for (int i = 0; i < 2; i++) {
        V.ref_list[i][0] = clamp_row(V.ref_list[i][0], MV_BORDER);
        V.ref_list[i][1] = clamp_col(V.ref_list[i][1], MV_BORDER);
    }
}
static int use_hp(int r, int c) { return (iabs(r) >> 3) < COMPANDED_MVREF_THRESH && (iabs(c) >> 3) < COMPANDED_MVREF_THRESH; }
static void find_best_ref_mvs(int rl) {
    for (int i = 0; i < 2; i++) {
        int dr = V.ref_list[i][0], dc = V.ref_list[i][1];
        if (!V.allow_hp || !use_hp(dr, dc)) {
            if (dr & 1) dr += dr > 0 ? -1 : 1;
            if (dc & 1) dc += dc > 0 ? -1 : 1;
        }
        V.ref_list[i][0] = clamp_row(dr, (BORDERINPIXELS - INTERP_EXTEND) << 3);
        V.ref_list[i][1] = clamp_col(dc, (BORDERINPIXELS - INTERP_EXTEND) << 3);
    }
    V.nearest[rl][0] = V.best[rl][0] = V.ref_list[0][0];
    V.nearest[rl][1] = V.best[rl][1] = V.ref_list[0][1];
    V.near[rl][0] = V.ref_list[1][0];
    V.near[rl][1] = V.ref_list[1][1];
}
static void append_sub8x8_mvs(int block, int rl) {
    int sub[3][2], dst = 0;
    find_mv_refs(V.ref_frame[rl], block);
    if (block == 0) {
        sub[0][0] = V.ref_list[0][0]; sub[0][1] = V.ref_list[0][1];
        sub[1][0] = V.ref_list[1][0]; sub[1][1] = V.ref_list[1][1];
        dst = 2;
    } else if (block <= 2) {
        sub[0][0] = V.block_mvs[rl][0][0]; sub[0][1] = V.block_mvs[rl][0][1];
        dst = 1;
    } else {
        sub[0][0] = V.block_mvs[rl][2][0]; sub[0][1] = V.block_mvs[rl][2][1];
        dst = 1;
        for (int idx = 1; idx >= 0 && dst < 2; idx--)
            if (V.block_mvs[rl][idx][0] != sub[0][0] || V.block_mvs[rl][idx][1] != sub[0][1]) {
                sub[dst][0] = V.block_mvs[rl][idx][0]; sub[dst][1] = V.block_mvs[rl][idx][1]; dst++;
            }
    }
    for (int n = 0; n < 2 && dst < 2; n++)
        if (V.ref_list[n][0] != sub[0][0] || V.ref_list[n][1] != sub[0][1]) {
            sub[dst][0] = V.ref_list[n][0]; sub[dst][1] = V.ref_list[n][1]; dst++;
        }
    if (dst < 2) { sub[dst][0] = sub[dst][1] = 0; dst++; }
    V.nearest[rl][0] = sub[0][0]; V.nearest[rl][1] = sub[0][1];
    V.near[rl][0] = sub[1][0]; V.near[rl][1] = sub[1][1];
}
static int read_mv_component(int comp) {
    int sign = RB(V.fc.mv_sign[comp]);
    V.cnt.mv_sign[comp][sign]++;
    int cls = RT(t_mv_class, V.fc.mv_class[comp]);
    V.cnt.mv_class[comp][cls]++;
    int mag;
    if (cls == 0) {
        int b0 = RB(V.fc.mv_class0_bit[comp]);
        V.cnt.mv_class0_bit[comp][b0]++;
        int fr = RT(t_mv_fr, V.fc.mv_class0_fr[comp][b0]);
        V.cnt.mv_class0_fr[comp][b0][fr]++;
        int hp = V.use_hp ? RB(V.fc.mv_class0_hp[comp]) : 1;
        V.cnt.mv_class0_hp[comp][hp]++;
        mag = ((b0 << 3) | (fr << 1) | hp) + 1;
    } else {
        int d = 0;
        for (int i = 0; i < cls; i++) {
            int b = RB(V.fc.mv_bits[comp][i]);
            V.cnt.mv_bits[comp][i][b]++;
            d |= b << i;
        }
        mag = CLASS0_SIZE << (cls + 2);
        int fr = RT(t_mv_fr, V.fc.mv_fr[comp]);
        V.cnt.mv_fr[comp][fr]++;
        int hp = V.use_hp ? RB(V.fc.mv_hp[comp]) : 1;
        V.cnt.mv_hp[comp][hp]++;
        mag += ((d << 3) | (fr << 1) | hp) + 1;
    }
    return sign ? -mag : mag;
}
static void read_mv(int ref) {
    int d0 = 0, d1 = 0;
    V.use_hp = V.allow_hp && use_hp(V.best[ref][0], V.best[ref][1]);
    int j = RT(t_mv_joint, V.fc.mv_joint);
    V.cnt.mv_joint[j]++;
    if (j == MV_JOINT_HZVNZ || j == MV_JOINT_HNZVNZ) d0 = read_mv_component(0);
    if (j == MV_JOINT_HNZVZ || j == MV_JOINT_HNZVNZ) d1 = read_mv_component(1);
    V.mv[ref][0] = V.best[ref][0] + d0;
    V.mv[ref][1] = V.best[ref][1] + d1;
}
static void assign_mv(int isCompound) {
    V.mv[1][0] = V.mv[1][1] = 0;
    for (int i = 0; i < 1 + isCompound; i++) {
        if (V.y_mode == NEWMV) read_mv(i);
        else if (V.y_mode == NEARESTMV) { V.mv[i][0] = V.nearest[i][0]; V.mv[i][1] = V.nearest[i][1]; }
        else if (V.y_mode == NEARMV) { V.mv[i][0] = V.near[i][0]; V.mv[i][1] = V.near[i][1]; }
        else V.mv[i][0] = V.mv[i][1] = 0;
    }
}
static int read_inter_mode(void) {
    int ctx = V.mode_ctx[V.ref_frame[0]];
    int m = RT(t_inter_mode, V.fc.inter_mode[ctx]);
    V.cnt.inter_mode[ctx][m]++;
    return m;
}
static void inter_block_mode_info(void) {
    read_ref_frames();
    for (int j = 0; j < 2; j++)
        if (V.ref_frame[j] > INTRA_FRAME) { find_mv_refs(V.ref_frame[j], -1); find_best_ref_mvs(j); }
    int isCompound = V.ref_frame[1] > INTRA_FRAME;
    if (seg_active(SEG_LVL_SKIP)) V.y_mode = ZEROMV;
    else if (V.mi_size >= BLOCK_8X8) V.y_mode = NEARESTMV + read_inter_mode();
    if (V.interp_filter == SWITCHABLE) {
        int li = (V.avail_l && V.left_ref[0] > INTRA_FRAME) ? mi_at(V.mi_row, V.mi_col - 1)->interp : 3;
        int ai = (V.avail_u && V.above_ref[0] > INTRA_FRAME) ? mi_at(V.mi_row - 1, V.mi_col)->interp : 3;
        int ctx;
        if (li == ai) ctx = li;
        else if (li == 3 && ai != 3) ctx = ai;
        else if (li != 3 && ai == 3) ctx = li;
        else ctx = 3;
        V.interp = RT(t_interp, V.fc.interp_filter[ctx]);
        V.cnt.interp_filter[ctx][V.interp]++;
    } else V.interp = V.interp_filter;
    memset(V.block_mvs, 0, sizeof V.block_mvs);
    if (V.mi_size < BLOCK_8X8) {
        int w = num_4x4_blocks_wide_lookup[V.mi_size], h = num_4x4_blocks_high_lookup[V.mi_size];
        for (int idy = 0; idy < 2; idy += h)
            for (int idx = 0; idx < 2; idx += w) {
                V.y_mode = NEARESTMV + read_inter_mode();
                if (V.y_mode == NEARESTMV || V.y_mode == NEARMV)
                    for (int j = 0; j < 1 + isCompound; j++) append_sub8x8_mvs(idy * 2 + idx, j);
                assign_mv(isCompound);
                for (int y2 = 0; y2 < h; y2++)
                    for (int x2 = 0; x2 < w; x2++) {
                        int b = (idy + y2) * 2 + idx + x2;
                        for (int rl = 0; rl < 1 + isCompound; rl++) {
                            V.block_mvs[rl][b][0] = V.mv[rl][0]; V.block_mvs[rl][b][1] = V.mv[rl][1];
                        }
                    }
            }
    } else {
        assign_mv(isCompound);
        for (int rl = 0; rl < 1 + isCompound; rl++)
            for (int b = 0; b < 4; b++) { V.block_mvs[rl][b][0] = V.mv[rl][0]; V.block_mvs[rl][b][1] = V.mv[rl][1]; }
    }
}
void inter_frame_mode_info(void) {
    MI *a = V.avail_u ? mi_at(V.mi_row - 1, V.mi_col) : 0, *l = V.avail_l ? mi_at(V.mi_row, V.mi_col - 1) : 0;
    V.left_ref[0] = l ? l->ref[0] : INTRA_FRAME;
    V.above_ref[0] = a ? a->ref[0] : INTRA_FRAME;
    V.left_ref[1] = l ? l->ref[1] : NONE;
    V.above_ref[1] = a ? a->ref[1] : NONE;
    V.left_intra = V.left_ref[0] <= INTRA_FRAME;
    V.above_intra = V.above_ref[0] <= INTRA_FRAME;
    V.left_single = V.left_ref[1] <= NONE;
    V.above_single = V.above_ref[1] <= NONE;
    inter_segment_id();
    read_skip();
    if (seg_active(SEG_LVL_REF_FRAME)) V.is_inter = V.seg_feat[V.segment_id][SEG_LVL_REF_FRAME] != INTRA_FRAME;
    else {
        int ctx;
        if (a && l) ctx = (V.left_intra && V.above_intra) ? 3 : (V.left_intra || V.above_intra);
        else if (a || l) ctx = 2 * (a ? V.above_intra : V.left_intra);
        else ctx = 0;
        V.is_inter = RB(V.fc.is_inter[ctx]);
        V.cnt.is_inter[ctx][V.is_inter]++;
    }
    read_tx_size(!V.skip || !V.is_inter);
    if (V.is_inter) inter_block_mode_info();
    else intra_block_mode_info();
}

/* ======================== blocchi e partizioni ============================ */
void decode_block(int r, int c, int subsize) {
    V.mi_row = r; V.mi_col = c; V.mi_size = subsize;
    V.avail_u = r > 0;
    V.avail_l = c > V.col_start;
    if (V.intra) intra_frame_mode_info(); else inter_frame_mode_info();
    V.eob_total = 0;
    residual();
    if (V.is_inter && subsize >= BLOCK_8X8 && V.eob_total == 0) V.skip = 1;
    MI m;
    memset(&m, 0, sizeof m);
    m.skip = V.skip; m.tx_size = V.tx_size; m.mi_size = subsize; m.y_mode = V.y_mode;
    m.seg_id = V.segment_id; m.uv_mode = V.uv_mode;
    m.ref[0] = V.ref_frame[0]; m.ref[1] = V.ref_frame[1];
    if (V.is_inter) {
        m.interp = V.interp;
        for (int rl = 0; rl < 2; rl++)
            for (int b = 0; b < 4; b++) { m.mv[rl][b][0] = V.block_mvs[rl][b][0]; m.mv[rl][b][1] = V.block_mvs[rl][b][1]; }
    } else memcpy(m.sub_modes, V.sub_modes, 4);
    int bh = num_8x8_blocks_high_lookup[subsize], bw = num_8x8_blocks_wide_lookup[subsize];
    int xm = MIN(bw, V.mi_cols - c), ym = MIN(bh, V.mi_rows - r);
    for (int y = 0; y < ym; y++)
        for (int x = 0; x < xm; x++) {
            *mi_at(r + y, c + x) = m;
            V.cur_seg[(r + y) * V.mi_stride + c + x] = V.segment_id;
        }
}
void decode_partition(int r, int c, int bsize) {
    if (r >= V.mi_rows || c >= V.mi_cols) return;
    int num8x8 = num_8x8_blocks_wide_lookup[bsize], half = num8x8 >> 1;
    int hasRows = (r + half) < V.mi_rows, hasCols = (c + half) < V.mi_cols;
    int bsl = mi_width_log2_lookup[bsize], boff = 3 - bsl;
    int above = 0, left = 0;
    for (int i = 0; i < num8x8; i++) { above |= V.above_part[c + i]; left |= V.left_part[(r + i) & 7]; }
    above = (above >> boff) & 1;
    left = (left >> boff) & 1;
    int ctx = bsl * 4 + left * 2 + above;
    uint8_t kp[3];
    const uint8_t *probs;
    if (V.intra) { cp8(kp, kf_partition_probs[ctx], 3); probs = kp; }
    else probs = V.fc.partition[ctx];
    int p;
    if (hasRows && hasCols) p = RT(t_partition, probs);
    else if (hasCols) p = RB(probs[1]) ? PARTITION_SPLIT : PARTITION_HORZ;
    else if (hasRows) p = RB(probs[2]) ? PARTITION_SPLIT : PARTITION_VERT;
    else p = PARTITION_SPLIT;
    V.cnt.partition[ctx][p]++;
    int sub = subsize_lookup[p][bsize];
    if (sub < BLOCK_8X8 || p == PARTITION_NONE) decode_block(r, c, sub);
    else if (p == PARTITION_HORZ) {
        decode_block(r, c, sub);
        if (hasRows) decode_block(r + half, c, sub);
    } else if (p == PARTITION_VERT) {
        decode_block(r, c, sub);
        if (hasCols) decode_block(r, c + half, sub);
    } else {
        decode_partition(r, c, sub);
        decode_partition(r, c + half, sub);
        decode_partition(r + half, c, sub);
        decode_partition(r + half, c + half, sub);
    }
    if (bsize == BLOCK_8X8 || p != PARTITION_SPLIT) {
        memset(V.above_part + c, 15 >> b_width_log2_lookup[sub], num8x8);
        for (int i = 0; i < num8x8; i++) V.left_part[(r + i) & 7] = 15 >> b_height_log2_lookup[sub];
    }
}
static int tile_off(int k, int mis, int log2) {
    int sbs = (mis + 7) >> 3, off = ((k * sbs) >> log2) << 3;
    return MIN(off, mis);
}
int decode_tiles(const uint8_t *p, size_t sz) {
    int tileCols = 1 << V.tile_cols_log2, tileRows = 1 << V.tile_rows_log2;
    memset(V.above_nz, 0, sizeof V.above_nz);
    memset(V.above_part, 0, sizeof V.above_part);
    memset(V.above_seg, 0, sizeof V.above_seg);
    for (int tr = 0; tr < tileRows; tr++)
        for (int tc = 0; tc < tileCols; tc++) {
            size_t ts;
            if (tr == tileRows - 1 && tc == tileCols - 1) ts = sz;
            else {
                if (sz < 4) return -1;
                ts = (size_t)p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3];
                p += 4; sz -= 4;
                if (ts > sz) return -1;
            }
            V.row_start = tile_off(tr, V.mi_rows, V.tile_rows_log2);
            V.row_end = tile_off(tr + 1, V.mi_rows, V.tile_rows_log2);
            V.col_start = tile_off(tc, V.mi_cols, V.tile_cols_log2);
            V.col_end = tile_off(tc + 1, V.mi_cols, V.tile_cols_log2);
            bd_init(&V.bd, p, ts);
            if (RB(128)) return -1;          /* bit marcatore */
            for (int r = V.row_start; r < V.row_end; r += 8) {
                memset(V.left_nz, 0, sizeof V.left_nz);
                memset(V.left_part, 0, sizeof V.left_part);
                memset(V.left_seg, 0, sizeof V.left_seg);
                for (int c = V.col_start; c < V.col_end; c += 8) decode_partition(r, c, BLOCK_64X64);
            }
            p += ts; sz -= ts;
        }
    return 0;
}

/* ========================= filtro di blocco =============================== */
static void lf_init(void) {
    int shift = V.lf_level >> 5;
    for (int s = 0; s < 8; s++) {
        int lvl = V.lf_level;
        if (V.seg_en && V.seg_feat_en[s][SEG_LVL_ALT_L]) {
            lvl = V.seg_abs ? V.seg_feat[s][SEG_LVL_ALT_L] : V.seg_feat[s][SEG_LVL_ALT_L] + V.lf_level;
            lvl = clip3(0, MAX_LOOP_FILTER, lvl);
        }
        if (!V.lf_delta_en) {
            for (int r = 0; r < 4; r++) V.lvl[s][r][0] = V.lvl[s][r][1] = lvl;
        } else {
            V.lvl[s][0][0] = V.lvl[s][0][1] = clip3(0, MAX_LOOP_FILTER, lvl + (V.lf_ref[0] << shift));
            for (int r = 1; r < 4; r++)
                for (int m = 0; m < 2; m++)
                    V.lvl[s][r][m] = clip3(0, MAX_LOOP_FILTER, lvl + (V.lf_ref[r] << shift) + (V.lf_mode[m] << shift));
        }
    }
}
static inline int fclamp(int v) { return v < -128 ? -128 : (v > 127 ? 127 : v); }
/* filtra cnt campioni lungo un bordo: p punta a q0 del primo; across = passo verso q1,
   along = passo al campione seguente lungo il bordo */
void lf_edge(uint8_t *p, int across, int along, int cnt, int fsize, int limit, int blimit, int thresh) {
    for (int k = 0; k < cnt; k++, p += along) {
#define PX(i) p[-(i + 1) * across]
#define QX(i) p[(i) * across]
        int p3 = PX(3), p2 = PX(2), p1 = PX(1), p0 = PX(0), q0 = QX(0), q1 = QX(1), q2 = QX(2), q3 = QX(3);
        if (iabs(p3 - p2) > limit || iabs(p2 - p1) > limit || iabs(p1 - p0) > limit || iabs(q1 - q0) > limit ||
            iabs(q2 - q1) > limit || iabs(q3 - q2) > limit || iabs(p0 - q0) * 2 + iabs(p1 - q1) / 2 > blimit)
            continue;
        int flat = 0, flat2 = 0;
        if (fsize >= TX_8X8)
            flat = iabs(p1 - p0) <= 1 && iabs(q1 - q0) <= 1 && iabs(p2 - p0) <= 1 && iabs(q2 - q0) <= 1 &&
                   iabs(p3 - p0) <= 1 && iabs(q3 - q0) <= 1;
        if (fsize == TX_4X4 || !flat) {
            int hev = iabs(p1 - p0) > thresh || iabs(q1 - q0) > thresh;
            int ps1 = p1 - 128, ps0 = p0 - 128, qs0 = q0 - 128, qs1 = q1 - 128;
            int f = hev ? fclamp(ps1 - qs1) : 0;
            f = fclamp(f + 3 * (qs0 - ps0));
            int f1 = fclamp(f + 4) >> 3, f2 = fclamp(f + 3) >> 3;
            QX(0) = fclamp(qs0 - f1) + 128;
            PX(0) = fclamp(ps0 + f2) + 128;
            if (!hev) {
                f = (f1 + 1) >> 1;
                QX(1) = fclamp(qs1 - f) + 128;
                PX(1) = fclamp(ps1 + f) + 128;
            }
            continue;
        }
        if (fsize >= TX_16X16) {
            flat2 = 1;
            for (int i = 4; i < 8; i++)
                if (iabs(PX(i) - p0) > 1 || iabs(QX(i) - q0) > 1) { flat2 = 0; break; }
        }
        int n = (fsize == TX_8X8 || !flat2) ? 3 : 7, l2 = n == 3 ? 3 : 4;
        int s[16], F[16];
        for (int i = -(n + 1); i <= n; i++) s[i + 8] = p[i * across];
        /* somma scorrevole: t = s[i] + somma di s[clip(i+j)] per j = -n..n */
        int sum = 0;
        for (int j = -n; j <= n; j++) sum += s[clip3(-(n + 1), n, -n + j) + 8];
        for (int i = -n; i < n; i++) {
            F[i + 8] = (sum + s[i + 8] + (1 << (l2 - 1))) >> l2;
            sum += s[MIN(n, i + n + 1) + 8] - s[MAX(-(n + 1), i - n) + 8];
        }
        for (int i = -n; i < n; i++) p[i * across] = F[i + 8];
#undef PX
#undef QX
    }
}
/* filtro di un superblocco, un piano, una direzione (specifica 8.8.2, a gruppi di 8 campioni) */
void lf_sb(int plane, int pass, int row, int col) {
    Buf *f = &V.bufs[V.cur];
    int subX = plane ? V.subx : 0, subY = plane ? V.suby : 0;
    int stride = plane ? f->cstride : f->stride;
    int sub = pass == 0 ? subX : subY;
    int edgeLen = pass == 0 ? 64 >> subY : 64 >> subX;
    for (int edge = 0; edge < (16 >> sub); edge++)
        for (int i0 = 0; i0 < edgeLen; i0 += 8) {
            int x, y;
            if (pass == 0) { x = col * 8 + edge * (4 << subX); y = row * 8 + (i0 << subY); }
            else { x = col * 8 + (i0 << subX); y = row * 8 + edge * (4 << subY); }
            if (x >= 8 * V.mi_cols || y >= 8 * V.mi_rows) continue;
            if (pass == 0 && x == 0) continue;
            if (pass == 1 && y == 0) continue;
            /* campioni del gruppo ancora dentro l'immagine */
            int cnt;
            if (pass == 0) cnt = MIN(8, ((8 * V.mi_rows - y) + (1 << subY) - 1) >> subY);
            else cnt = MIN(8, ((8 * V.mi_cols - x) + (1 << subX) - 1) >> subX);
            int loopCol = ((x >> 3) >> subX) << subX, loopRow = ((y >> 3) >> subY) << subY;
            MI *m = mi_at(loopRow, loopCol);
            int miSize = m->mi_size, txSz;
            if (plane) txSz = miSize < BLOCK_8X8 ? TX_4X4 : MIN(m->tx_size, max_txsize_lookup[ss_size_lookup[miSize][V.subx][V.suby]]);
            else txSz = m->tx_size;
            int sbSize = sub == 0 ? miSize : MAX(BLOCK_16X16, miSize);
            int isIntra = m->ref[0] <= INTRA_FRAME;
            int blockEdge = pass == 0 ? x % (8 * num_8x8_blocks_wide_lookup[sbSize]) == 0
                                      : y % (8 * num_8x8_blocks_high_lookup[sbSize]) == 0;
            int txEdge;
            if (pass == 1 && subX && (V.mi_cols & 1) && (edge & 1) && (x + 8) >= V.mi_cols * 8) txEdge = 0;
            else txEdge = edge % (1 << txSz) == 0;
            if (!(blockEdge || (txEdge && (isIntra || !m->skip)))) continue;
            int base = (txSz == TX_4X4 && edge % 8 == 0) ? TX_8X8 : MIN(TX_16X16, txSz), fs = base;
            if (pass == 0 && subX && base == TX_16X16 && (x >> 3) == V.mi_cols - 1) fs = TX_8X8;
            else if (pass == 1 && subY && base == TX_16X16 && (y >> 3) == V.mi_rows - 1) fs = TX_8X8;
            int mode = m->y_mode;
            int lvl = V.lvl[m->seg_id][m->ref[0]][mode == NEARESTMV || mode == NEARMV || mode == NEWMV];
            if (!lvl) continue;
            int shift = V.lf_sharp > 4 ? 2 : V.lf_sharp > 0 ? 1 : 0;
            int limit = V.lf_sharp > 0 ? clip3(1, 9 - V.lf_sharp, lvl >> shift) : MAX(1, lvl >> shift);
            int blimit = 2 * (lvl + 2) + limit, thresh = lvl >> 4;
            uint8_t *p = f->p[plane] + (size_t)(y >> subY) * stride + (x >> subX);
            if (pass == 0) lf_edge(p, 1, stride, cnt, fs, limit, blimit, thresh);
            else lf_edge(p, stride, 1, cnt, fs, limit, blimit, thresh);
        }
}
void loop_filter(void) {
    lf_init();
    for (int row = 0; row < V.mi_rows; row += 8)
        for (int col = 0; col < V.mi_cols; col += 8)
            for (int plane = 0; plane < 3; plane++)
                for (int pass = 0; pass < 2; pass++) lf_sb(plane, pass, row, col);
}

/* ===================== adattamento delle probabilita' ===================== */
static int merge_prob(int pre, unsigned ct0, unsigned ct1, int sat, int muf) {
    unsigned den = ct0 + ct1;
    int prob = den == 0 ? 128 : clip3(1, 255, (int)(((uint64_t)ct0 * 256 + (den >> 1)) / den));
    int count = MIN(den, (unsigned)sat);
    int factor = muf * count / sat;
    return (pre * (256 - factor) + prob * factor + 128) >> 8;
}
static unsigned merge_probs(const int8_t *tree, int i, uint8_t *probs, const uint32_t *counts, int sat, int muf) {
    int s = tree[i];
    unsigned l = s <= 0 ? counts[-s] : merge_probs(tree, s, probs, counts, sat, muf);
    int r = tree[i + 1];
    unsigned rr = r <= 0 ? counts[-r] : merge_probs(tree, r, probs, counts, sat, muf);
    probs[i >> 1] = merge_prob(probs[i >> 1], l, rr, sat, muf);
    return l + rr;
}
#define ADP(p, c) (p) = merge_prob(p, (c)[0], (c)[1], 20, 128)
#define ADT(t, p, c) merge_probs(t, 0, p, c, 20, 128)
void adapt_coef_probs(void) {
    int uf = V.intra ? 112 : (V.last_frame_type == KEY_FRAME ? 128 : 112);
    for (int t = 0; t < 4; t++)
        for (int i = 0; i < 2; i++)
            for (int j = 0; j < 2; j++)
                for (int k = 0; k < 6; k++)
                    for (int l = 0; l < (k == 0 ? 3 : 6); l++) {
                        uint8_t *p = V.fc.coef[t][i][j][k][l];
                        uint32_t *c = V.cnt.token[t][i][j][k][l], *m = V.cnt.more_coefs[t][i][j][k][l];
                        p[0] = merge_prob(p[0], m[0], m[1], 24, uf);
                        p[1] = merge_prob(p[1], c[0], c[1] + c[2], 24, uf);
                        p[2] = merge_prob(p[2], c[1], c[2], 24, uf);
                    }
}
void adapt_noncoef_probs(void) {
    FC *f = &V.fc;
    CNT *c = &V.cnt;
    for (int i = 0; i < 4; i++) ADP(f->is_inter[i], c->is_inter[i]);
    for (int i = 0; i < 5; i++) ADP(f->comp_mode[i], c->comp_mode[i]);
    for (int i = 0; i < 5; i++) ADP(f->comp_ref[i], c->comp_ref[i]);
    for (int i = 0; i < 5; i++)
        for (int j = 0; j < 2; j++) ADP(f->single_ref[i][j], c->single_ref[i][j]);
    for (int i = 0; i < 7; i++) ADT(t_inter_mode, f->inter_mode[i], c->inter_mode[i]);
    for (int i = 0; i < 4; i++) ADT(t_intra, f->y_mode[i], c->intra_mode[i]);
    for (int i = 0; i < 10; i++) ADT(t_intra, f->uv_mode[i], c->uv_mode[i]);
    for (int i = 0; i < 16; i++) ADT(t_partition, f->partition[i], c->partition[i]);
    for (int i = 0; i < 3; i++) ADP(V.fc2.skip[i], c->skip[i]);
    if (V.interp_filter == SWITCHABLE)
        for (int i = 0; i < 4; i++) ADT(t_interp, f->interp_filter[i], c->interp_filter[i]);
    if (V.tx_mode == TX_MODE_SELECT)
        for (int i = 0; i < 2; i++) {
            ADT(t_tx8, V.fc2.tx[1][i], c->tx_size[1][i]);
            ADT(t_tx16, V.fc2.tx[2][i], c->tx_size[2][i]);
            ADT(t_tx32, V.fc2.tx[3][i], c->tx_size[3][i]);
        }
    ADT(t_mv_joint, f->mv_joint, c->mv_joint);
    for (int i = 0; i < 2; i++) {
        ADP(f->mv_sign[i], c->mv_sign[i]);
        ADT(t_mv_class, f->mv_class[i], c->mv_class[i]);
        ADP(f->mv_class0_bit[i], c->mv_class0_bit[i]);
        for (int j = 0; j < 10; j++) ADP(f->mv_bits[i][j], c->mv_bits[i][j]);
        for (int j = 0; j < 2; j++) ADT(t_mv_fr, f->mv_class0_fr[i][j], c->mv_class0_fr[i][j]);
        ADT(t_mv_fr, f->mv_fr[i], c->mv_fr[i]);
        if (V.allow_hp) {
            ADP(f->mv_class0_hp[i], c->mv_class0_hp[i]);
            ADP(f->mv_hp[i], c->mv_hp[i]);
        }
    }
}

/* ============================= fotogramma ================================= */
/* decodifica un fotogramma -> 0 e V.shown = indice del fotogramma da mostrare (o -1) */
int vp9_decode_frame(const uint8_t *data, size_t sz) {
    V.hbuf = data; V.hpos = 0; V.hlen = sz;
    buf_unref(V.shown);
    V.shown = -1;
    int e = uncompressed_header();
    if (e) return e;
    if (V.show_existing) {
        int b = V.store[V.show_idx];
        if (b < 0) return -6;
        V.shown = b;
        V.bufs[b].refs++;
        return 0;
    }
    if (V.header_size == 0) return -3;
    if (V.subx != 1 || V.suby != 1 || V.bitdepth != 8) return -4;
    if (V.width > MAXCOLS) return -5;
    if (!V.intra)
        for (int i = 0; i < 3; i++) if (V.store[V.ref_idx[i]] < 0) return -6;
    size_t hdr = (V.hpos + 7) >> 3;
    if (hdr + V.header_size > sz) return -7;
    V.cur = buf_get(V.width, V.height);
    if (V.cur < 0) return -8;
    V.fc = V.saved[V.ctx_idx];
    V.fc2 = V.saved2[V.ctx_idx];
    memset(&V.cnt, 0, sizeof V.cnt);
    bd_init(&V.bd, data + hdr, V.header_size);
    if (RB(128)) { buf_unref(V.cur); return -9; }
    compressed_header();
    setup_quant();
    hdr += V.header_size;
    if (decode_tiles(data + hdr, sz - hdr)) { buf_unref(V.cur); return -10; }
    if (!V.error_res && !V.parallel) {
        V.fc = V.saved[V.ctx_idx];
        adapt_coef_probs();
        if (!V.intra) {
            V.fc2 = V.saved2[V.ctx_idx];
            adapt_noncoef_probs();
        }
    }
    if (V.refresh_ctx) save_probs(V.ctx_idx);
    if (V.lf_level) loop_filter();
    if (V.seg_en && V.seg_map) memcpy(V.prev_seg, V.cur_seg, V.mi_cap);
    for (int i = 0; i < 8; i++)
        if ((V.refresh_flags >> i) & 1) {
            buf_unref(V.store[i]);
            V.store[i] = V.cur;
            V.bufs[V.cur].refs++;
            V.ref_w[i] = V.width;
            V.ref_h[i] = V.height;
        }
    if (V.show_frame) { V.shown = V.cur; V.bufs[V.cur].refs++; }
    buf_unref(V.cur);
    MI *t = V.mi; V.mi = V.prev_mi; V.prev_mi = t;
    return 0;
}
void vp9_reset(void) {
    for (int i = 0; i < 8; i++) V.store[i] = -1;
    V.shown = -1;
    V.cur = -1;
}
/* superframe (allegato B): chiama vp9_decode_frame per ognuno; cb per ogni fotogramma mostrato */
int vp9_decode_chunk(const uint8_t *d, size_t sz, void (*cb)(void)) {
    if (sz == 0) return -1;
    uint8_t last = d[sz - 1];
    if ((last & 0xe0) == 0xc0) {
        int szb = ((last >> 3) & 3) + 1, nf = (last & 7) + 1;
        size_t idx = 2 + (size_t)nf * szb;
        if (sz >= idx && d[sz - idx] == last) {
            const uint8_t *p = d + sz - idx + 1;
            size_t off = 0;
            for (int i = 0; i < nf; i++) {
                size_t fs = 0;
                for (int b = 0; b < szb; b++) fs |= (size_t)p[b] << (8 * b);
                p += szb;
                if (off + fs > sz - idx) return -1;
                if (fs == 0) continue;
                int e = vp9_decode_frame(d + off, fs);
                if (e) return e;
                if (V.shown >= 0 && cb) cb();
                off += fs;
            }
            return 0;
        }
    }
    int e = vp9_decode_frame(d, sz);
    if (!e && V.shown >= 0 && cb) cb();
    return e;
}

#ifndef NOMAIN
static FILE *out;
static int nout;
static void write_frame(void) {
    Buf *b = &V.bufs[V.shown];
    int w = b->w, h = b->h, cw = (w + 1) >> 1, ch = (h + 1) >> 1;
    for (int y = 0; y < h; y++) fwrite(b->p[0] + (size_t)y * b->stride, 1, w, out);
    for (int p = 1; p < 3; p++)
        for (int y = 0; y < ch; y++) fwrite(b->p[p] + (size_t)y * b->cstride, 1, cw, out);
    nout++;
}
int main(int argc, char **argv) {
    if (argc < 3) { fprintf(stderr, "uso: vp9c in.ivf out.yuv\n"); return 1; }
    FILE *in = fopen(argv[1], "rb");
    if (!in) return 1;
    out = fopen(argv[2], "wb");
    uint8_t hdr[32], fh[12];
    if (fread(hdr, 1, 32, in) != 32 || memcmp(hdr, "DKIF", 4)) { fprintf(stderr, "non IVF\n"); return 1; }
    static uint8_t buf[8 << 20];
    vp9_init_tables();
    vp9_reset();
    int n = 0;
    while (fread(fh, 1, 12, in) == 12) {
        uint32_t len = fh[0] | fh[1] << 8 | fh[2] << 16 | (uint32_t)fh[3] << 24;
        if (len > sizeof buf || fread(buf, 1, len, in) != len) break;
        int e = vp9_decode_chunk(buf, len, write_frame);
        if (e) { fprintf(stderr, "errore %d al pacchetto %d\n", e, n); return 2; }
        n++;
    }
    fprintf(stderr, "%d pacchetti, %d fotogrammi\n", n, nout);
    fclose(out);
    return 0;
}
#endif
