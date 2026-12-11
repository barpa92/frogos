/* h264c.c: modello C del decodificatore H.264 di girino (girino/h264.asm).
   Trascrive i processi della specifica ITU-T H.264 (06/2026) per i profili Constrained
   Baseline, Main e High (8 bit, 4:2:0), un fotogramma alla volta (progressivo).
   Compilare: gcc -O2 -o h264c h264c.c; uso: h264c in.h264 out.yuv (I420 dei fotogrammi
   mostrati, gia' ritagliati, nell'ordine di uscita). */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "h264c.h"
#include "tab.h"

#define MIN(a, b) ((a) < (b) ? (a) : (b))
#define MAX(a, b) ((a) > (b) ? (a) : (b))
static inline int clip3(int lo, int hi, int v) { return v < lo ? lo : v > hi ? hi : v; }
static inline int clip1(int v) { return v < 0 ? 0 : v > 255 ? 255 : v; }
static inline int iabs(int v) { return v < 0 ? -v : v; }
static inline int median(int a, int b, int c) { return MAX(MIN(a, b), MIN(MAX(a, b), c)); }

/* tipi di macroblocco (bit) */
enum {
    MB_I4 = 1, MB_I8 = 2, MB_I16 = 4, MB_PCM = 8, MB_INTRA = 15,
    MB_16x16 = 0x10, MB_16x8 = 0x20, MB_8x16 = 0x40, MB_8x8 = 0x80,
    MB_SKIP = 0x100, MB_DIRECT = 0x200, MB_REF0 = 0x400,
    MB_P0L0 = 0x1000, MB_P0L1 = 0x2000, MB_P1L0 = 0x4000, MB_P1L1 = 0x8000,
};
enum { SL_P = 0, SL_B = 1, SL_I = 2, SL_SP = 3, SL_SI = 4 };

/* --- tabelle piccole (dalla specifica) --- */
static const uint8_t zz4[16] = {0, 1, 4, 8, 5, 2, 3, 6, 9, 12, 13, 10, 7, 11, 14, 15};
static uint8_t zz8[64];
static const uint8_t def4_intra[16] = {6,13,13,20,20,20,28,28,28,28,32,32,32,37,37,42};
static const uint8_t def4_inter[16] = {10,14,14,20,20,20,24,24,24,24,27,27,27,30,30,34};
static const uint8_t def8_intra[64] = {6,10,10,13,11,13,16,16,16,16,18,18,18,18,18,23,23,23,23,23,23,25,25,25,25,25,25,25,27,27,27,27,
    27,27,27,27,29,29,29,29,29,29,29,31,31,31,31,31,31,33,33,33,33,33,36,36,36,36,38,38,38,40,40,42};
static const uint8_t def8_inter[64] = {9,13,13,15,13,15,17,17,17,17,19,19,19,19,19,21,21,21,21,21,21,22,22,22,22,22,22,22,24,24,24,24,
    24,24,24,24,25,25,25,25,25,25,25,27,27,27,27,27,27,28,28,28,28,28,30,30,30,30,32,32,32,33,33,35};
static const uint8_t qpc_tab[52] = {0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,
    29,30,31,32,32,33,34,34,35,35,36,36,37,37,37,38,38,38,39,39,39,39};
static const uint8_t alpha_tab[52] = {0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,4,4,5,6,7,8,9,10,12,13,15,17,20,22,25,28,32,36,40,45,50,56,63,71,
    80,90,101,113,127,144,162,182,203,226,255,255};
static const uint8_t beta_tab[52] = {0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,2,2,2,3,3,3,3,4,4,4,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13,14,14,
    15,15,16,16,17,17,18,18};
static const uint8_t tc0_tab[52][3] = {{0,0,0},{0,0,0},{0,0,0},{0,0,0},{0,0,0},{0,0,0},{0,0,0},{0,0,0},{0,0,0},{0,0,0},{0,0,0},
    {0,0,0},{0,0,0},{0,0,0},{0,0,0},{0,0,0},{0,0,0},{0,0,1},{0,0,1},{0,0,1},{0,0,1},{0,1,1},{0,1,1},{1,1,1},{1,1,1},{1,1,1},
    {1,1,1},{1,1,2},{1,1,2},{1,1,2},{1,1,2},{1,2,3},{1,2,3},{2,2,3},{2,2,4},{2,3,4},{2,3,4},{3,3,5},{3,4,6},{3,4,6},{4,5,7},
    {4,5,8},{4,6,9},{5,7,10},{6,8,11},{6,8,13},{7,10,14},{8,11,16},{9,12,18},{10,13,20},{11,15,23},{13,17,25}};
static const uint8_t norm4[6][3] = {{10,16,13},{11,18,14},{13,20,16},{14,23,18},{16,25,20},{18,29,23}};
static const uint8_t norm8[6][6] = {{20,18,32,19,25,24},{22,19,35,21,28,26},{26,23,42,24,33,31},{28,25,45,26,35,33},
    {32,28,51,30,40,38},{36,32,58,34,46,43}};
/* coded_block_pattern me(v), ChromaArrayType 1 o 2 (tabella 9-4) */
static const uint8_t cbp_intra[48] = {47,31,15,0,23,27,29,30,7,11,13,14,39,43,45,46,16,3,5,10,12,19,21,26,28,35,37,42,44,
    1,2,4,8,17,18,20,24,6,9,22,25,32,33,34,36,40,38,41};
static const uint8_t cbp_inter[48] = {0,16,1,2,4,8,32,3,5,10,12,15,47,7,11,13,14,6,9,31,35,37,42,44,33,34,36,40,39,43,45,46,
    17,18,20,24,19,21,26,28,23,27,29,30,22,25,38,41};
/* B: tipi 1..21 -> parti (bit di MB_*) */
static const uint32_t b_types[22] = {0,
    MB_16x16|MB_P0L0, MB_16x16|MB_P0L1, MB_16x16|MB_P0L0|MB_P0L1,
    MB_16x8|MB_P0L0|MB_P1L0, MB_8x16|MB_P0L0|MB_P1L0, MB_16x8|MB_P0L1|MB_P1L1, MB_8x16|MB_P0L1|MB_P1L1,
    MB_16x8|MB_P0L0|MB_P1L1, MB_8x16|MB_P0L0|MB_P1L1, MB_16x8|MB_P0L1|MB_P1L0, MB_8x16|MB_P0L1|MB_P1L0,
    MB_16x8|MB_P0L0|MB_P1L0|MB_P1L1, MB_8x16|MB_P0L0|MB_P1L0|MB_P1L1,
    MB_16x8|MB_P0L1|MB_P1L0|MB_P1L1, MB_8x16|MB_P0L1|MB_P1L0|MB_P1L1,
    MB_16x8|MB_P0L0|MB_P0L1|MB_P1L0, MB_8x16|MB_P0L0|MB_P0L1|MB_P1L0,
    MB_16x8|MB_P0L0|MB_P0L1|MB_P1L1, MB_8x16|MB_P0L0|MB_P0L1|MB_P1L1,
    MB_16x8|MB_P0L0|MB_P0L1|MB_P1L0|MB_P1L1, MB_8x16|MB_P0L0|MB_P0L1|MB_P1L0|MB_P1L1};
/* sotto-macroblocchi: [tipo] = parti (0 = 8x8, 1 = 8x4, 2 = 4x8, 3 = 4x4), liste (bit 0 L0, bit 1 L1) */
static const uint8_t p_sub[4][2] = {{0,1},{1,1},{2,1},{3,1}};
static const uint8_t b_sub[13][2] = {{0,0},{0,1},{0,2},{0,3},{1,1},{2,1},{1,2},{2,2},{1,3},{2,3},{3,1},{3,2},{3,3}};
static const int MaxDpbMbs[][2] = {{9,396},{10,396},{11,900},{12,2376},{13,2376},{20,2376},{21,4752},{22,8100},
    {30,8100},{31,18000},{32,20480},{40,32768},{41,32768},{42,34816},{50,110400},{51,184320},{52,184320},
    {60,696320},{61,696320},{62,696320},{0,0}};

/* VLC CAVLC: tabelle di ricerca costruite dai codici della specifica */
typedef struct { uint8_t len, val; } VLC;
/* tabelle "zeri iniziali": voce [zeri * 16 + 4 bit dopo il primo 1]; 30 tabelle:
   0..4 coeff_token (nC 0-2, 2-4, 4-8, 8+, -1), 5..19 total_zeros 4x4, 20..22 total_zeros DC croma, 23..29 run_before */
#define T_CT 0
#define T_TZ 5
#define T_TZC 20
#define T_RB 23
VLC vlc_tab[30][256];
static const char *tz_code[15][16] = {
 {"1","011","010","0011","0010","00011","00010","000011","000010","0000011","0000010","00000011","00000010","000000011","000000010","000000001"},
 {"111","110","101","100","011","0101","0100","0011","0010","00011","00010","000011","000010","000001","000000"},
 {"0101","111","110","101","0100","0011","100","011","0010","00011","00010","000001","00001","000000"},
 {"00011","111","0101","0100","110","101","100","0011","011","0010","00010","00001","00000"},
 {"0101","0100","0011","111","110","101","100","011","0010","00001","0001","00000"},
 {"000001","00001","111","110","101","100","011","010","0001","001","000000"},
 {"000001","00001","101","100","011","11","010","0001","001","000000"},
 {"000001","0001","00001","011","11","10","010","001","000000"},
 {"000001","000000","0001","11","10","001","01","00001"},
 {"00001","00000","001","11","10","01","0001"},
 {"0000","0001","001","010","1","011"},
 {"0000","0001","01","1","001"},
 {"000","001","1","01"},
 {"00","01","1"},
 {"0","1"}};
static const char *tzc_code[3][4] = {{"1","01","001","000"},{"1","01","00"},{"1","0"}};
static const char *rb_code[7][15] = {
 {"1","0"},{"1","01","00"},{"11","10","01","00"},{"11","10","01","001","000"},
 {"11","10","011","010","001","000"},{"11","000","001","011","010","101","100"},
 {"111","110","101","100","011","010","001","0001","00001","000001","0000001","00000001","000000001","0000000001","00000000001"}};

void vlc_add(VLC *t, const char *code, int val)
{
    int n = strlen(code), lz = 0;
    while (lz < n && code[lz] == '0') lz++;
    if (lz == n) {                          /* codice di soli zeri */
        for (int z = lz; z < 16; z++) for (int i = 0; i < 16; i++) t[z * 16 + i].len = n, t[z * 16 + i].val = val;
        return;
    }
    int sb = n - lz - 1, v = 0;
    if (sb > 4) { fprintf(stderr, "vlc troppo lungo\n"); exit(1); }
    for (int i = lz + 1; i < n; i++) v = v * 2 + (code[i] - '0');
    for (int i = 0; i < (1 << (4 - sb)); i++) {
        t[lz * 16 + (v << (4 - sb)) + i].len = n;
        t[lz * 16 + (v << (4 - sb)) + i].val = val;
    }
}

static inline uint64_t br_peek64(BR *b);
/* legge un codice con una tabella a zeri iniziali */
static inline int vlc_read(BR *b, const VLC *t)
{
    uint64_t v = br_peek64(b);
    int lz = v ? __builtin_clzll(v) : 64;
    if (lz > 15) lz = 15;
    VLC e = t[lz * 16 + (int)((v << (lz + 1)) >> 60)];
    if (!e.len) return -1;
    b->pos += e.len;
    return e.val;
}

static int tables_ready;
void init_tables(void)
{
    if (tables_ready) return;
    tables_ready = 1;
    for (int c = 0; c < 5; c++)
        for (int t1 = 0; t1 < 4; t1++)
            for (int tc = 0; tc < 17; tc++)
                if (c != 3 && ct_code[c][t1][tc]) vlc_add(vlc_tab[T_CT + c], ct_code[c][t1][tc], tc * 4 + t1);
    for (int t = 0; t < 15; t++)
        for (int z = 0; z < 16; z++)
            if (tz_code[t][z]) vlc_add(vlc_tab[T_TZ + t], tz_code[t][z], z);
    for (int t = 0; t < 3; t++)
        for (int z = 0; z < 4; z++)
            if (tzc_code[t][z]) vlc_add(vlc_tab[T_TZC + t], tzc_code[t][z], z);
    for (int t = 0; t < 7; t++)
        for (int z = 0; z < 15; z++)
            if (rb_code[t][z]) vlc_add(vlc_tab[T_RB + t], rb_code[t][z], z);
    /* zigzag 8x8 (tabella 8-14): diagonali alternate */
    int i = 0;
    for (int s = 0; s < 15; s++)
        for (int k = 0; k < 8; k++) {
            int x, y;
            if (s & 1) { y = k; x = s - k; } else { x = k; y = s - k; }
            if (x < 8 && y < 8 && x >= 0 && y >= 0) zz8[i++] = y * 8 + x;
        }
}

/* =========================================================================== lettore di bit */
static inline uint64_t br_peek64(BR *b)
{
    const uint8_t *p = b->buf + (b->pos >> 3);
    uint64_t v = ((uint64_t)p[0] << 56) | ((uint64_t)p[1] << 48) | ((uint64_t)p[2] << 40) | ((uint64_t)p[3] << 32) |
                 ((uint64_t)p[4] << 24) | ((uint64_t)p[5] << 16) | ((uint64_t)p[6] << 8) | p[7];
    return v << (b->pos & 7);
}
static inline uint32_t br_peek(BR *b, int n) { return n ? br_peek64(b) >> (64 - n) : 0; }
static inline uint32_t br_bits(BR *b, int n)
{
    uint32_t v = br_peek(b, n);
    b->pos += n;
    return v;
}
static inline int br_bit(BR *b) { return br_bits(b, 1); }
static inline uint32_t br_ue(BR *b)
{
    uint64_t v = br_peek64(b);
    int z = v ? __builtin_clzll(v) : 64;
    if (z > 31) { b->pos += 32; return 0; }       /* errore */
    b->pos += z;
    return br_bits(b, z + 1) - 1;
}
static inline int32_t br_se(BR *b)
{
    uint32_t k = br_ue(b);
    return (k & 1) ? (int32_t)((k + 1) >> 1) : -(int32_t)(k >> 1);
}
static inline int br_more(BR *b) { return b->pos < b->end; }

/* copia il NAL togliendo i byte di emulazione (00 00 03) e trova il bit di stop */
void nal_unescape(H *h, const uint8_t *d, int64_t n)
{
    if (h->rbsp_cap < n + 64) {
        free(h->rbsp);
        h->rbsp_cap = n + 4096;
        h->rbsp = malloc(h->rbsp_cap);
    }
    int64_t o = 0, z = 0;
    for (int64_t i = 0; i < n; i++) {
        if (z >= 2 && d[i] == 3) { z = 0; continue; }
        z = d[i] ? 0 : z + 1;
        h->rbsp[o++] = d[i];
    }
    memset(h->rbsp + o, 0, 64);
    while (o > 0 && h->rbsp[o - 1] == 0) o--;       /* cabac_zero_words e riempimento */
    h->br.buf = h->rbsp;
    h->br.pos = 0;
    h->br.end = o ? o * 8 - 1 - __builtin_ctz(h->rbsp[o - 1]) : 0;
}

/* =========================================================================== SPS, PPS */
void scaling_list(BR *b, uint8_t *l, int n, int *present)
{
    int last = 8, next = 8;
    *present = 1;
    for (int j = 0; j < n; j++) {
        if (next) {
            next = (last + br_se(b) + 256) & 255;
            if (j == 0 && next == 0) { *present = 2; return; }   /* predefinita */
        }
        l[j] = next ? next : last;
        last = l[j];
    }
}

void hrd(BR *b)
{
    int n = br_ue(b) + 1;
    br_bits(b, 8);
    for (int i = 0; i < n; i++) { br_ue(b); br_ue(b); br_bit(b); }
    br_bits(b, 20);
}

int parse_sps(H *h)
{
    BR *b = &h->br;
    SPS s;
    memset(&s, 0, sizeof s);
    s.profile_idc = br_bits(b, 8);
    br_bits(b, 8);
    s.level_idc = br_bits(b, 8);
    unsigned id = br_ue(b);
    if (id > 31) return -1;
    s.chroma_format_idc = 1;
    s.bit_depth_luma = s.bit_depth_chroma = 8;
    int p = s.profile_idc;
    if (p == 100 || p == 110 || p == 122 || p == 244 || p == 44 || p == 83 || p == 86 || p == 118 || p == 128 ||
        p == 138 || p == 139 || p == 134 || p == 135) {
        s.chroma_format_idc = br_ue(b);
        if (s.chroma_format_idc == 3) br_bit(b);
        s.bit_depth_luma = br_ue(b) + 8;
        s.bit_depth_chroma = br_ue(b) + 8;
        s.transform_bypass = br_bit(b);
        s.scaling_present = br_bit(b);
        if (s.scaling_present)
            for (int i = 0; i < (s.chroma_format_idc != 3 ? 8 : 12); i++)
                if (br_bit(b)) {
                    if (i < 6) scaling_list(b, s.sl4[i], 16, &s.sl_present[i]);
                    else if (i < 8) scaling_list(b, s.sl8[i - 6], 64, &s.sl_present[i]);
                    else { uint8_t t[64]; int x; scaling_list(b, t, 64, &x); }
                }
    }
    s.log2_max_frame_num = br_ue(b) + 4;
    s.poc_type = br_ue(b);
    if (s.poc_type == 0) s.log2_max_poc_lsb = br_ue(b) + 4;
    else if (s.poc_type == 1) {
        s.delta_pic_order_always_zero = br_bit(b);
        s.offset_for_non_ref_pic = br_se(b);
        s.offset_for_top_to_bottom_field = br_se(b);
        s.num_ref_frames_in_poc_cycle = br_ue(b);
        if (s.num_ref_frames_in_poc_cycle > 255) return -1;
        for (int i = 0; i < s.num_ref_frames_in_poc_cycle; i++) s.offset_for_ref_frame[i] = br_se(b);
    }
    s.max_num_ref_frames = br_ue(b);
    s.gaps_allowed = br_bit(b);
    s.mb_width = br_ue(b) + 1;
    int map_h = br_ue(b) + 1;
    s.frame_mbs_only = br_bit(b);
    s.mb_height = map_h * (2 - s.frame_mbs_only);
    if (!s.frame_mbs_only) s.mbaff = br_bit(b);
    s.direct_8x8_inference = br_bit(b);
    if (br_bit(b)) {
        int cx = s.chroma_format_idc ? 2 : 1, cy = (s.chroma_format_idc == 1 ? 2 : 1) * (2 - s.frame_mbs_only);
        s.crop_left = br_ue(b) * cx;
        s.crop_right = br_ue(b) * cx;
        s.crop_top = br_ue(b) * cy;
        s.crop_bottom = br_ue(b) * cy;
    }
    if (br_bit(b)) {                    /* VUI */
        if (br_bit(b) && br_bits(b, 8) == 255) br_bits(b, 32);
        if (br_bit(b)) br_bit(b);
        if (br_bit(b)) { br_bits(b, 4); if (br_bit(b)) br_bits(b, 24); }
        if (br_bit(b)) { br_ue(b); br_ue(b); }
        if (br_bit(b)) { br_bits(b, 32); br_bits(b, 32); br_bit(b); }
        int nal = br_bit(b);
        if (nal) hrd(b);
        int vcl = br_bit(b);
        if (vcl) hrd(b);
        if (nal || vcl) br_bit(b);
        br_bit(b);
        if (b->pos < b->end && br_bit(b)) {
            s.bitstream_restriction = 1;
            br_bit(b); br_ue(b); br_ue(b); br_ue(b); br_ue(b);
            s.num_reorder_frames = br_ue(b);
            s.max_dec_frame_buffering = br_ue(b);
        }
    }
    if (s.chroma_format_idc != 1 || s.bit_depth_luma != 8 || s.bit_depth_chroma != 8) {
        fprintf(stderr, "h264: formato non gestito (croma %d, %d bit)\n", s.chroma_format_idc, s.bit_depth_luma);
        return -1;
    }
    if (s.mb_width > 256 || s.mb_height > 256) return -1;
    s.valid = 1;
    h->sps[id] = s;
    return 0;
}

int parse_pps(H *h)
{
    BR *b = &h->br;
    PPS q;
    memset(&q, 0, sizeof q);
    unsigned id = br_ue(b);
    if (id > 255) return -1;
    q.sps_id = br_ue(b);
    if (q.sps_id > 31) return -1;
    q.cabac = br_bit(b);
    q.bottom_field_pic_order_in_frame_present = br_bit(b);
    q.num_slice_groups = br_ue(b) + 1;
    if (q.num_slice_groups > 1) {
        fprintf(stderr, "h264: gruppi di fette (FMO) non gestiti\n");
        return -1;
    }
    q.num_ref_idx_default[0] = br_ue(b) + 1;
    q.num_ref_idx_default[1] = br_ue(b) + 1;
    q.weighted_pred = br_bit(b);
    q.weighted_bipred_idc = br_bits(b, 2);
    q.pic_init_qp = 26 + br_se(b);
    q.pic_init_qs = 26 + br_se(b);
    q.chroma_qp_index_offset = br_se(b);
    q.deblocking_filter_control_present = br_bit(b);
    q.constrained_intra_pred = br_bit(b);
    q.redundant_pic_cnt_present = br_bit(b);
    q.second_chroma_qp_index_offset = q.chroma_qp_index_offset;
    if (br_more(b)) {
        q.transform_8x8_mode = br_bit(b);
        q.scaling_present = br_bit(b);
        if (q.scaling_present) {
            int cf = h->sps[q.sps_id].valid ? h->sps[q.sps_id].chroma_format_idc : 1;
            for (int i = 0; i < 6 + (cf != 3 ? 2 : 6) * q.transform_8x8_mode; i++)
                if (br_bit(b)) {
                    if (i < 6) scaling_list(b, q.sl4[i], 16, &q.sl_present[i]);
                    else if (i < 8) scaling_list(b, q.sl8[i - 6], 64, &q.sl_present[i]);
                    else { uint8_t t[64]; int x; scaling_list(b, t, 64, &x); }
                }
        }
        q.second_chroma_qp_index_offset = br_se(b);
    }
    q.valid = 1;
    h->pps[id] = q;
    return 0;
}

/* matrici di quantizzazione effettive (regole di ripiego A e B, tabella 7-2) e tabelle di scala */
void setup_dequant(H *h)
{
    SPS *s = h->s;
    PPS *q = h->p;
    uint8_t s4[6][16], s8[2][64], p4[6][16], p8[2][64];
    for (int i = 0; i < 6; i++) {
        if (!s->scaling_present) memset(s4[i], 16, 16);
        else if (s->sl_present[i] == 1) memcpy(s4[i], s->sl4[i], 16);
        else if (s->sl_present[i] == 2 || i == 0 || i == 3) memcpy(s4[i], i < 3 ? def4_intra : def4_inter, 16);
        else memcpy(s4[i], s4[i - 1], 16);
    }
    for (int i = 0; i < 2; i++) {
        if (!s->scaling_present) memset(s8[i], 16, 64);
        else if (s->sl_present[6 + i] == 1) memcpy(s8[i], s->sl8[i], 64);
        else memcpy(s8[i], i ? def8_inter : def8_intra, 64);
    }
    if (!q->scaling_present) { memcpy(p4, s4, sizeof p4); memcpy(p8, s8, sizeof p8); }
    else {
        for (int i = 0; i < 6; i++) {
            if (q->sl_present[i] == 1) memcpy(p4[i], q->sl4[i], 16);
            else if (q->sl_present[i] == 2) memcpy(p4[i], i < 3 ? def4_intra : def4_inter, 16);
            else if (i == 0 || i == 3) memcpy(p4[i], s4[i], 16);
            else memcpy(p4[i], p4[i - 1], 16);
        }
        for (int i = 0; i < 2; i++) {
            if (q->sl_present[6 + i] == 1) memcpy(p8[i], q->sl8[i], 64);
            else if (q->sl_present[6 + i] == 2) memcpy(p8[i], i ? def8_inter : def8_intra, 64);
            else memcpy(p8[i], s8[i], 64);
        }
    }
    for (int l = 0; l < 6; l++)
        for (int qp = 0; qp < 52; qp++)
            for (int k = 0; k < 16; k++) {
                int pos = zz4[k], x = pos & 3, y = pos >> 2;
                int n = (x & 1) == 0 && (y & 1) == 0 ? 0 : (x & 1) && (y & 1) ? 1 : 2;
                h->dq4[l][qp][pos] = (p4[l][k] * norm4[qp % 6][n]) << (qp / 6);
            }
    for (int l = 0; l < 2; l++)
        for (int qp = 0; qp < 52; qp++)
            for (int k = 0; k < 64; k++) {
                int pos = zz8[k], x = pos & 7, y = pos >> 3, n;
                if ((x & 3) == 0 && (y & 3) == 0) n = 0;
                else if ((x & 1) && (y & 1)) n = 1;
                else if ((x & 3) == 2 && (y & 3) == 2) n = 2;
                else if (((x & 3) == 0 && (y & 1)) || ((x & 1) && (y & 3) == 0)) n = 3;
                else if (((x & 3) == 0 && (y & 3) == 2) || ((x & 3) == 2 && (y & 3) == 0)) n = 4;
                else n = 5;
                h->dq8[l][qp][pos] = (p8[l][k] * norm8[qp % 6][n]) << (qp / 6);
            }
    for (int c = 0; c < 2; c++) {
        int off = c ? q->second_chroma_qp_index_offset : q->chroma_qp_index_offset;
        for (int qp = 0; qp < 52; qp++) h->chroma_qp[c][qp] = qpc_tab[clip3(0, 51, qp + off)];
    }
}

/* =========================================================================== intestazione della fetta */
int parse_slice_header(H *h, SH *sh, int nut, int nri)
{
    BR *b = &h->br;
    memset(sh, 0, offsetof(SH, mmco));
    sh->nal_unit_type = nut;
    sh->nal_ref_idc = nri;
    sh->idr = nut == 5;
    sh->first_mb = br_ue(b);
    sh->slice_type = br_ue(b) % 5;
    sh->pps_id = br_ue(b);
    if (sh->pps_id > 255 || !h->pps[sh->pps_id].valid) return -1;
    PPS *q = &h->pps[sh->pps_id];
    SPS *s = &h->sps[q->sps_id];
    if (!s->valid) return -1;
    sh->frame_num = br_bits(b, s->log2_max_frame_num);
    if (!s->frame_mbs_only) {
        sh->field_pic = br_bit(b);
        if (sh->field_pic) sh->bottom_field = br_bit(b);
    }
    if (sh->idr) sh->idr_pic_id = br_ue(b);
    if (s->poc_type == 0) {
        sh->poc_lsb = br_bits(b, s->log2_max_poc_lsb);
        if (q->bottom_field_pic_order_in_frame_present && !sh->field_pic) sh->delta_poc_bottom = br_se(b);
    }
    if (s->poc_type == 1 && !s->delta_pic_order_always_zero) {
        sh->delta_poc[0] = br_se(b);
        if (q->bottom_field_pic_order_in_frame_present && !sh->field_pic) sh->delta_poc[1] = br_se(b);
    }
    if (q->redundant_pic_cnt_present) sh->redundant_pic_cnt = br_ue(b);
    int st = sh->slice_type;
    if (st == SL_B) sh->direct_spatial = br_bit(b);
    sh->num_ref_idx_active[0] = q->num_ref_idx_default[0];
    sh->num_ref_idx_active[1] = q->num_ref_idx_default[1];
    if (st == SL_P || st == SL_SP || st == SL_B) {
        if (br_bit(b)) {
            sh->num_ref_idx_active[0] = br_ue(b) + 1;
            if (st == SL_B) sh->num_ref_idx_active[1] = br_ue(b) + 1;
        }
    }
    if (st != SL_B) sh->num_ref_idx_active[1] = 0;
    if (st == SL_I || st == SL_SI) sh->num_ref_idx_active[0] = 0;
    int maxref = sh->field_pic ? 32 : 16;
    if (sh->num_ref_idx_active[0] > maxref || sh->num_ref_idx_active[1] > maxref) return -1;
    sh->n_mod[0] = sh->n_mod[1] = 0;
    for (int l = 0; l < (st == SL_B ? 2 : st == SL_I || st == SL_SI ? 0 : 1); l++)
        if (br_bit(b))
            for (;;) {
                int idc = br_ue(b);
                if (idc == 3) break;
                if (idc > 2 || sh->n_mod[l] >= 40) return -1;
                sh->mod[l][sh->n_mod[l]][0] = idc;
                sh->mod[l][sh->n_mod[l]++][1] = br_ue(b);
            }
    if ((q->weighted_pred && (st == SL_P || st == SL_SP)) || (q->weighted_bipred_idc == 1 && st == SL_B)) {
        sh->luma_log2_wd = br_ue(b);
        sh->chroma_log2_wd = br_ue(b);
        if (sh->luma_log2_wd > 7 || sh->chroma_log2_wd > 7) return -1;
        for (int l = 0; l < (st == SL_B ? 2 : 1); l++)
            for (int i = 0; i < sh->num_ref_idx_active[l]; i++) {
                sh->wt[l][i][0][0] = 1 << sh->luma_log2_wd;
                sh->wt[l][i][0][1] = 0;
                if (br_bit(b)) {
                    sh->wflag[l][i] = 1;
                    sh->wt[l][i][0][0] = br_se(b);
                    sh->wt[l][i][0][1] = br_se(b);
                }
                for (int c = 1; c < 3; c++) {
                    sh->wt[l][i][c][0] = 1 << sh->chroma_log2_wd;
                    sh->wt[l][i][c][1] = 0;
                }
                if (br_bit(b)) {
                    sh->wflag[l][i] = 1;
                    for (int c = 1; c < 3; c++) {
                        sh->wt[l][i][c][0] = br_se(b);
                        sh->wt[l][i][c][1] = br_se(b);
                    }
                }
            }
    }
    sh->n_mmco = 0;
    if (nri) {
        if (sh->idr) {
            sh->no_output_of_prior_pics = br_bit(b);
            sh->long_term_reference_flag = br_bit(b);
        } else if ((sh->adaptive_marking = br_bit(b))) {
            for (;;) {
                int op = br_ue(b);
                if (op == 0) break;
                if (op > 6 || sh->n_mmco >= 66) return -1;
                int *m = sh->mmco[sh->n_mmco++];
                m[0] = op;
                m[1] = m[2] = 0;
                if (op == 1 || op == 3) m[1] = br_ue(b);
                if (op == 2) m[1] = br_ue(b);
                if (op == 3 || op == 6) m[2] = br_ue(b);
                if (op == 4) m[1] = br_ue(b);
            }
        }
    }
    if (q->cabac && st != SL_I && st != SL_SI) {
        sh->cabac_init_idc = br_ue(b);
        if (sh->cabac_init_idc > 2) return -1;
    }
    sh->qp_delta = br_se(b);
    if (st == SL_SP || st == SL_SI) {
        if (st == SL_SP) sh->sp_for_switch = br_bit(b);
        sh->qs_delta = br_se(b);
    }
    if (q->deblocking_filter_control_present) {
        sh->dbidc = br_ue(b);
        if (sh->dbidc > 2) return -1;
        if (sh->dbidc != 1) {
            sh->alpha_off = br_se(b) * 2;
            sh->beta_off = br_se(b) * 2;
        }
    }
    return 0;
}

/* =========================================================================== figure e riferimenti */
void *zalloc(size_t n)
{
    void *p = calloc(1, n);
    if (!p) { fprintf(stderr, "h264: memoria esaurita\n"); exit(1); }
    return p;
}

void pic_release_mem(Pic *p)
{
    free(p->mem);
    free(p->mv[0]); free(p->mv[1]); free(p->refi[0]); free(p->refi[1]); free(p->refid[0]); free(p->refid[1]);
    memset(p, 0, sizeof *p);
}

Pic *pic_alloc(H *h)
{
    Pic *p = 0;
    for (int i = 0; i < MAXPIC; i++)
        if (!h->pics[i].used && !h->pics[i].held && h->pics[i].mem && h->pics[i].w == h->width && h->pics[i].h == h->height) {
            p = &h->pics[i];
            break;
        }
    if (!p)
        for (int i = 0; i < MAXPIC; i++)
            if (!h->pics[i].used && !h->pics[i].held) {
                p = &h->pics[i];
                pic_release_mem(p);
                int stride = h->width + 2 * PADY, rows = h->height + 2 * PADY;
                int cstride = stride / 2, crows = rows / 2;
                p->mem = zalloc((size_t)stride * rows + 2 * (size_t)cstride * crows + 64);
                p->stride = stride;
                p->cstride = cstride;
                p->y = p->mem + (size_t)PADY * stride + PADY;
                p->u = p->mem + (size_t)stride * rows + (size_t)(PADY / 2) * cstride + PADY / 2;
                p->v = p->u + (size_t)cstride * crows;
                p->w = h->width;
                p->h = h->height;
                for (int l = 0; l < 2; l++) {
                    p->mv[l] = zalloc(h->mbs * 16 * 4);
                    p->refi[l] = zalloc(h->mbs * 4);
                    p->refid[l] = zalloc(h->mbs * 16);
                }
                break;
            }
    if (!p) { fprintf(stderr, "h264: riserva di fotogrammi esaurita\n"); exit(1); }
    p->used = 1;
    p->ref = 0;
    p->output = 0;
    p->nonexist = p->idr = p->mmco5 = 0;
    p->serial = ++h->cur_serial;
    return p;
}

/* consegna un fotogramma al chiamante */
void output_pic(H *h, Pic *p)
{
    p->output = 0;
    p->held = 1;
    h->outq[(h->outq_r + h->outq_n++) % MAXPIC] = p;
    if (!p->ref) p->used = 0;
}

int dpb_fullness(H *h)
{
    int n = 0;
    for (int i = 0; i < MAXPIC; i++)
        if (h->pics[i].used && &h->pics[i] != h->cur) n++;
    return n;
}

/* "bumping" (C.4.5.3): mostra il fotogramma con il POC piu' piccolo; 0 se non c'e' */
int bump(H *h)
{
    Pic *best = 0;
    for (int i = 0; i < MAXPIC; i++) {
        Pic *p = &h->pics[i];
        if (p->used && p->output && p != h->cur && (!best || p->poc < best->poc)) best = p;
    }
    if (!best) return 0;
    output_pic(h, best);
    return 1;
}

void free_unused(H *h)
{
    for (int i = 0; i < MAXPIC; i++) {
        Pic *p = &h->pics[i];
        if (p->used && p != h->cur && !p->ref && !p->output) p->used = 0;
    }
}

void unmark_all(H *h)
{
    for (int i = 0; i < MAXPIC; i++)
        if (&h->pics[i] != h->cur) h->pics[i].ref = 0;
}

/* finestra scorrevole (8.2.5.3) */
void sliding_window(H *h)
{
    int ns = 0, nl = 0;
    Pic *old = 0;
    for (int i = 0; i < MAXPIC; i++) {
        Pic *p = &h->pics[i];
        if (!p->used || p == h->cur) continue;
        if (p->ref == 1) {
            ns++;
            if (!old || p->frame_num_wrap < old->frame_num_wrap) old = p;
        } else if (p->ref == 2) nl++;
    }
    if (ns + nl >= MAX(h->s->max_num_ref_frames, 1) && ns > 0) old->ref = 0;
}

void calc_frame_num_wrap(H *h, int frame_num)
{
    for (int i = 0; i < MAXPIC; i++) {
        Pic *p = &h->pics[i];
        if (p->used && p->ref == 1)
            p->frame_num_wrap = p->frame_num > frame_num ? p->frame_num - h->max_frame_num : p->frame_num;
    }
}

/* marcatura adattiva (8.2.5.4) */
void mmco(H *h, SH *sh)
{
    Pic *cur = h->cur;
    int curnum = sh->frame_num;
    for (int k = 0; k < sh->n_mmco; k++) {
        int *m = sh->mmco[k];
        switch (m[0]) {
        case 1: case 3: {
            int pn = curnum - (m[1] + 1);
            for (int i = 0; i < MAXPIC; i++) {
                Pic *p = &h->pics[i];
                if (p->used && p != cur && p->ref == 1 && p->frame_num_wrap == pn) {
                    if (m[0] == 1) p->ref = 0;
                    else {
                        for (int j = 0; j < MAXPIC; j++)
                            if (h->pics[j].ref == 2 && h->pics[j].long_term_idx == m[2] && &h->pics[j] != cur)
                                h->pics[j].ref = 0;
                        p->ref = 2;
                        p->long_term_idx = m[2];
                    }
                }
            }
            break;
        }
        case 2:
            for (int i = 0; i < MAXPIC; i++) {
                Pic *p = &h->pics[i];
                if (p->used && p != cur && p->ref == 2 && p->long_term_idx == m[1]) p->ref = 0;
            }
            break;
        case 4:
            h->max_long_term_idx = m[1] - 1;
            for (int i = 0; i < MAXPIC; i++) {
                Pic *p = &h->pics[i];
                if (p != cur && p->ref == 2 && p->long_term_idx > h->max_long_term_idx) p->ref = 0;
            }
            break;
        case 5:
            unmark_all(h);
            h->max_long_term_idx = -1;
            cur->mmco5 = 1;
            break;
        case 6:
            for (int i = 0; i < MAXPIC; i++) {
                Pic *p = &h->pics[i];
                if (p != cur && p->ref == 2 && p->long_term_idx == m[2]) p->ref = 0;
            }
            cur->ref = 2;
            cur->long_term_idx = m[2];
            break;
        }
    }
}

/* liste iniziali (8.2.4.2) e modifica (8.2.4.3) per i fotogrammi */
int cmp_picnum_desc(const void *a, const void *b) { return (*(Pic **)b)->frame_num_wrap - (*(Pic **)a)->frame_num_wrap; }
int cmp_lt_asc(const void *a, const void *b) { return (*(Pic **)a)->long_term_idx - (*(Pic **)b)->long_term_idx; }
int cmp_poc_desc(const void *a, const void *b) { return (*(Pic **)b)->poc - (*(Pic **)a)->poc; }
int cmp_poc_asc(const void *a, const void *b) { return (*(Pic **)a)->poc - (*(Pic **)b)->poc; }

void init_lists(H *h, SH *sh)
{
    Pic *st[MAXPIC], *lt[MAXPIC];
    int ns = 0, nl = 0;
    for (int i = 0; i < MAXPIC; i++) {
        Pic *p = &h->pics[i];
        if (!p->used || p == h->cur) continue;
        if (p->ref == 1) st[ns++] = p;
        else if (p->ref == 2) lt[nl++] = p;
    }
    qsort(lt, nl, sizeof *lt, cmp_lt_asc);
    Pic *init[2][2 * MAXPIC];
    int len[2] = {0, 0};
    if (sh->slice_type == SL_P || sh->slice_type == SL_SP) {
        qsort(st, ns, sizeof *st, cmp_picnum_desc);
        for (int i = 0; i < ns; i++) init[0][len[0]++] = st[i];
        for (int i = 0; i < nl; i++) init[0][len[0]++] = lt[i];
    } else if (sh->slice_type == SL_B) {
        Pic *before[MAXPIC], *after[MAXPIC];
        int nb = 0, na = 0, cp = h->cur->poc;
        for (int i = 0; i < ns; i++) {
            if (st[i]->poc <= cp) before[nb++] = st[i];
            else after[na++] = st[i];
        }
        qsort(before, nb, sizeof *before, cmp_poc_desc);
        qsort(after, na, sizeof *after, cmp_poc_asc);
        for (int i = 0; i < nb; i++) init[0][len[0]++] = before[i];
        for (int i = 0; i < na; i++) init[0][len[0]++] = after[i];
        for (int i = 0; i < na; i++) init[1][len[1]++] = after[i];
        for (int i = 0; i < nb; i++) init[1][len[1]++] = before[i];
        for (int i = 0; i < nl; i++) { init[0][len[0]++] = lt[i]; init[1][len[1]++] = lt[i]; }
        if (len[1] > 1 && len[0] == len[1]) {
            int same = 1;
            for (int i = 0; i < len[0]; i++) if (init[0][i] != init[1][i]) same = 0;
            if (same) { Pic *t = init[1][0]; init[1][0] = init[1][1]; init[1][1] = t; }
        }
    }
    for (int l = 0; l < 2; l++) {
        int n = sh->num_ref_idx_active[l];
        memset(h->list[l], 0, sizeof h->list[l]);
        for (int i = 0; i < n && i < len[l]; i++) h->list[l][i] = init[l][i];
        h->list_len[l] = n;
        /* modifica */
        int pred = sh->frame_num, idx = 0;
        int maxpn = h->max_frame_num;
        for (int k = 0; k < sh->n_mod[l]; k++) {
            int idc = sh->mod[l][k][0], v = sh->mod[l][k][1];
            Pic *pic = 0;
            if (idc < 2) {
                int nw = idc == 0 ? pred - (v + 1) : pred + (v + 1);
                if (nw < 0) nw += maxpn;
                if (nw >= maxpn) nw -= maxpn;
                pred = nw;
                int pn = nw > sh->frame_num ? nw - maxpn : nw;
                for (int i = 0; i < ns; i++) if (st[i]->frame_num_wrap == pn) pic = st[i];
            } else {
                for (int i = 0; i < nl; i++) if (lt[i]->long_term_idx == v) pic = lt[i];
            }
            if (!pic || idx >= n) continue;
            for (int c = n; c > idx; c--) h->list[l][c] = h->list[l][c - 1];
            h->list[l][idx++] = pic;
            int ni = idx;
            for (int c = idx; c <= n; c++)
                if (h->list[l][c] != pic) h->list[l][ni++] = h->list[l][c];
        }
        h->list[l][n] = 0;
        /* voci mancanti: la prima presente (i flussi conformi non le usano) */
        Pic *any = 0;
        for (int i = 0; i < n; i++) if (h->list[l][i]) { any = h->list[l][i]; break; }
        if (!any) any = h->cur;
        for (int i = 0; i < n; i++) if (!h->list[l][i]) h->list[l][i] = any;
    }
}

/* =========================================================================== inizio e fine di una figura */
void deblock_picture(H *h);
void pad_picture(H *h, Pic *p);

void flush_all(H *h)
{
    while (bump(h)) {}
    for (int i = 0; i < MAXPIC; i++) if (&h->pics[i] != h->cur) h->pics[i].used = 0, h->pics[i].ref = 0;
}

int activate_sps(H *h, int id)
{
    SPS *s = &h->sps[id];
    int w = s->mb_width * 16, ht = s->mb_height * 16;
    if (h->s && h->width == w && h->height == ht && h->sps_id_active == id) { h->s = s; return 0; }
    if (h->s && (h->width != w || h->height != ht)) flush_all(h);
    h->s = s;
    h->sps_id_active = id;
    if (h->width != w || h->height != ht) {
        free(h->mbi);
        h->mb_w = s->mb_width;
        h->mb_h = s->mb_height;
        h->mbs = h->mb_w * h->mb_h;
        h->width = w;
        h->height = ht;
        h->mbi = zalloc(sizeof(MBI) * h->mbs);
    }
    h->max_frame_num = 1 << s->log2_max_frame_num;
    int dpb = 0;
    for (int i = 0; MaxDpbMbs[i][0]; i++)
        if (MaxDpbMbs[i][0] == s->level_idc) dpb = MaxDpbMbs[i][1] / h->mbs;
    if (s->level_idc == 11 && 0) {}
    if (!dpb) dpb = 16;
    dpb = MIN(dpb, 16);
    if (s->bitstream_restriction) dpb = MAX(s->max_dec_frame_buffering, 1);
    dpb = MAX(dpb, s->max_num_ref_frames);
    h->dpb_size = dpb;
    return 0;
}

/* POC (8.2.1) */
void compute_poc(H *h, SH *sh, Pic *p)
{
    SPS *s = h->s;
    int fno = 0;
    if (s->poc_type == 0) {
        int msb_prev, lsb_prev, max = 1 << s->log2_max_poc_lsb;
        if (sh->idr) msb_prev = lsb_prev = 0;
        else if (h->prev_mmco5) {
            msb_prev = 0;
            lsb_prev = h->prev_ref_bottom ? 0 : h->prev_ref_top_poc;
        } else { msb_prev = h->poc_msb_prev; lsb_prev = h->poc_lsb_prev; }
        int lsb = sh->poc_lsb, msb;
        if (lsb < lsb_prev && lsb_prev - lsb >= max / 2) msb = msb_prev + max;
        else if (lsb > lsb_prev && lsb - lsb_prev > max / 2) msb = msb_prev - max;
        else msb = msb_prev;
        h->cur_msb = msb;
        p->top_poc = msb + lsb;
        p->bottom_poc = p->top_poc + sh->delta_poc_bottom;
    } else {
        int prev_fno = h->prev_mmco5 ? 0 : h->frame_num_offset_prev;
        if (sh->idr) fno = 0;
        else if (h->prev_frame_num > sh->frame_num) fno = prev_fno + h->max_frame_num;
        else fno = prev_fno;
        if (s->poc_type == 1) {
            int n = s->num_ref_frames_in_poc_cycle, abs = n ? fno + sh->frame_num : 0, exp = 0;
            if (sh->nal_ref_idc == 0 && abs > 0) abs--;
            if (abs > 0) {
                int delta = 0;
                for (int i = 0; i < n; i++) delta += s->offset_for_ref_frame[i];
                int cyc = (abs - 1) / n, in = (abs - 1) % n;
                exp = cyc * delta;
                for (int i = 0; i <= in; i++) exp += s->offset_for_ref_frame[i];
            }
            if (sh->nal_ref_idc == 0) exp += s->offset_for_non_ref_pic;
            p->top_poc = exp + sh->delta_poc[0];
            p->bottom_poc = p->top_poc + s->offset_for_top_to_bottom_field + sh->delta_poc[1];
        } else {
            int t = sh->idr ? 0 : sh->nal_ref_idc == 0 ? 2 * (fno + sh->frame_num) - 1 : 2 * (fno + sh->frame_num);
            p->top_poc = p->bottom_poc = t;
        }
    }
    h->cur_fno = fno;
    p->poc = MIN(p->top_poc, p->bottom_poc);
}

/* fotogrammi "non esistenti" per i salti di frame_num (8.2.5.2) */
void fill_gap(H *h, SH *sh)
{
    if (sh->idr || sh->frame_num == h->prev_ref_frame_num) return;
    int unused = (h->prev_ref_frame_num + 1) % h->max_frame_num;
    while (unused != sh->frame_num) {
        Pic *p = pic_alloc(h);
        Pic *save = h->cur;
        h->cur = p;
        p->nonexist = 1;
        p->frame_num = unused;
        SH g = *sh;
        g.frame_num = unused;
        g.nal_ref_idc = 1;
        g.idr = 0;
        g.delta_poc[0] = g.delta_poc[1] = 0;
        compute_poc(h, &g, p);
        if (h->s->poc_type == 0) p->poc = p->top_poc = p->bottom_poc = 0;
        calc_frame_num_wrap(h, unused);
        sliding_window(h);
        free_unused(h);
        while (dpb_fullness(h) >= h->dpb_size && bump(h)) {}
        p->ref = 1;
        p->output = 0;
        for (int l = 0; l < 2; l++) memset(p->refi[l], -1, h->mbs * 4);
        h->cur = save;
        h->prev_frame_num = unused;
        h->prev_ref_frame_num = unused;
        h->frame_num_offset_prev = h->cur_fno;
        h->prev_mmco5 = 0;
        unused = (unused + 1) % h->max_frame_num;
    }
}

void start_picture(H *h, SH *sh)
{
    activate_sps(h, h->pps[sh->pps_id].sps_id);
    if (!sh->idr && h->prev_ref_frame_num >= 0) fill_gap(h, sh);
    Pic *p = pic_alloc(h);
    h->cur = p;
    p->frame_num = sh->frame_num;
    p->idr = sh->idr;
    p->pts = h->pts;
    compute_poc(h, sh, p);
    SPS *s = h->s;
    p->crop_l = s->crop_left;
    p->crop_t = s->crop_top;
    p->crop_w = h->width - s->crop_left - s->crop_right;
    p->crop_h = h->height - s->crop_top - s->crop_bottom;
    calc_frame_num_wrap(h, sh->frame_num);
    for (int i = 0; i < h->mbs; i++) h->mbi[i].slice = -1;
    h->slice_num = 0;
    h->sh0 = *sh;
    h->pic_started = 1;
    if (getenv("H264DBG")) fprintf(stderr, "pic fn %d poc %d type %d ref %d idr %d\n", sh->frame_num, p->poc, sh->slice_type, sh->nal_ref_idc, sh->idr);
}

void finish_picture(H *h)
{
    if (!h->pic_started) return;
    h->pic_started = 0;
    SH *sh = &h->sh0;
    Pic *cur = h->cur;
    deblock_picture(h);
    pad_picture(h, cur);
    /* marcatura (8.2.5) */
    if (sh->nal_ref_idc) {
        if (sh->idr) {
            unmark_all(h);
            if (sh->long_term_reference_flag) { cur->ref = 2; cur->long_term_idx = 0; h->max_long_term_idx = 0; }
            else { cur->ref = 1; h->max_long_term_idx = -1; }
        } else {
            cur->ref = 1;
            if (sh->adaptive_marking) mmco(h, sh);
            else sliding_window(h);
            if (cur->ref != 2) cur->ref = 1;
        }
    }
    if (cur->mmco5) {
        int t = MIN(cur->top_poc, cur->bottom_poc);
        cur->top_poc -= t;
        cur->bottom_poc -= t;
        cur->poc = 0;
        cur->frame_num = 0;     /* dopo mmco 5 frame_num vale 0 (7.4.3) */
    }
    /* memoria del POC e di frame_num per la figura seguente */
    h->prev_mmco5 = cur->mmco5;
    h->prev_frame_num = cur->mmco5 ? 0 : sh->frame_num;
    h->frame_num_offset_prev = h->cur_fno;
    if (sh->nal_ref_idc) {
        h->prev_ref_frame_num = cur->mmco5 ? 0 : sh->frame_num;
        h->poc_msb_prev = h->cur_msb;
        h->poc_lsb_prev = sh->poc_lsb;
        h->prev_ref_bottom = 0;
        h->prev_ref_top_poc = cur->top_poc;
        if (cur->mmco5) h->poc_msb_prev = 0, h->poc_lsb_prev = cur->top_poc;
    }
    /* memorizzazione nel DPB (C.4.4, C.4.5); h->cur resta escluso dal conteggio */
    if (sh->idr && sh->no_output_of_prior_pics) {
        for (int i = 0; i < MAXPIC; i++)
            if (&h->pics[i] != cur) h->pics[i].used = 0, h->pics[i].output = 0;
    }
    free_unused(h);
    if (sh->idr || cur->mmco5) {
        while (bump(h)) {}
        free_unused(h);
    }
    cur->output = 1;
    if (cur->ref) {
        while (dpb_fullness(h) >= h->dpb_size && bump(h)) {}
    } else {
        for (;;) {
            if (dpb_fullness(h) < h->dpb_size) break;
            int lower = 1;
            for (int i = 0; i < MAXPIC; i++) {
                Pic *p = &h->pics[i];
                if (p->used && p != cur && p->output && p->poc <= cur->poc) lower = 0;
            }
            if (lower) { output_pic(h, cur); break; }
            bump(h);
        }
    }
    h->cur = 0;
}

/* =========================================================================== CABAC (9.3) */
void cabac_init_ctx(H *h)
{
    int k = h->sh.slice_type == SL_I || h->sh.slice_type == SL_SI ? 0 : h->sh.cabac_init_idc + 1;
    int qp = clip3(0, 51, h->p->pic_init_qp + h->sh.qp_delta);
    for (int i = 0; i < 460; i++) {
        int m = cabac_mn[k][i][0], n = cabac_mn[k][i][1];
        int pre = clip3(1, 126, ((m * qp) >> 4) + n);
        h->ctx[i] = pre <= 63 ? (63 - pre) << 1 : ((pre - 64) << 1) | 1;
    }
}

void cabac_init_engine(H *h)
{
    BR *b = &h->br;
    b->pos = (b->pos + 7) & ~7;
    h->c_range = 510;
    h->c_off = br_bits(b, 9);
}

static inline int cabac_decision(H *h, int ci)
{
    int s = h->ctx[ci] >> 1, mps = h->ctx[ci] & 1, bin;
    uint32_t lps = range_lps[s][(h->c_range >> 6) & 3];
    h->c_range -= lps;
    if (h->c_off >= h->c_range) {
        bin = !mps;
        h->c_off -= h->c_range;
        h->c_range = lps;
        if (s == 0) mps = 1 - mps;
        s = trans_lps[s];
    } else {
        bin = mps;
        s = trans_mps[s];
    }
    h->ctx[ci] = (s << 1) | mps;
    if (h->c_range < 256) {
        int sh = __builtin_clz(h->c_range) - 23;
        h->c_range <<= sh;
        h->c_off = (h->c_off << sh) | br_bits(&h->br, sh);
    }
    return bin;
}

static inline int cabac_bypass(H *h)
{
    h->c_off = (h->c_off << 1) | br_bit(&h->br);
    if (h->c_off >= h->c_range) { h->c_off -= h->c_range; return 1; }
    return 0;
}

static inline int cabac_terminate(H *h)
{
    h->c_range -= 2;
    if (h->c_off >= h->c_range) return 1;
    if (h->c_range < 256) {
        int sh = __builtin_clz(h->c_range) - 23;
        h->c_range <<= sh;
        h->c_off = (h->c_off << sh) | br_bits(&h->br, sh);
    }
    return 0;
}

/* =========================================================================== CAVLC (9.2) */
int cavlc_block(H *h, int16_t *coef, const uint8_t *scan, int start, int end, int maxnum, int nc)
{
    BR *b = &h->br;
    int col = nc < 0 ? 4 : nc < 2 ? 0 : nc < 4 ? 1 : nc < 8 ? 2 : 3;
    int total, t1;
    if (col == 3) {
        int v = br_bits(b, 6);
        total = (v >> 2) + 1;
        t1 = v & 3;
        if (v == 3) total = 0, t1 = 0;
        else if (total > 16) return -1;
    } else {
        int e = vlc_read(b, vlc_tab[T_CT + col]);
        if (e < 0) return -1;
        total = e >> 2;
        t1 = e & 3;
    }
    if (total == 0) return 0;
    if (total > maxnum) return -1;
    int level[16], run[16];
    int suffix_len = total > 10 && t1 < 3 ? 1 : 0;
    for (int i = 0; i < total; i++) {
        if (i < t1) { level[i] = br_bit(b) ? -1 : 1; continue; }
        int prefix = 0;
        while (!br_bit(b)) { if (++prefix > 32) return -1; }
        int ssize = prefix == 14 && suffix_len == 0 ? 4 : prefix >= 15 ? prefix - 3 : suffix_len;
        int code = (MIN(15, prefix) << suffix_len) + (ssize ? br_bits(b, ssize) : 0);
        if (prefix >= 15 && suffix_len == 0) code += 15;
        if (prefix >= 16) code += (1 << (prefix - 3)) - 4096;
        if (i == t1 && t1 < 3) code += 2;
        level[i] = code & 1 ? (-code - 1) >> 1 : (code + 2) >> 1;
        if (suffix_len == 0) suffix_len = 1;
        if (iabs(level[i]) > (3 << (suffix_len - 1)) && suffix_len < 6) suffix_len++;
    }
    int zeros = 0;
    if (total < end - start + 1) {
        if (maxnum == 4) {
            zeros = vlc_read(b, vlc_tab[T_TZC + total - 1]);
            if (zeros < 0) return -1;
        } else {
            zeros = vlc_read(b, vlc_tab[T_TZ + total - 1]);
            if (zeros < 0) return -1;
        }
    }
    for (int i = 0; i < total - 1; i++) {
        if (zeros > 0) {
            run[i] = vlc_read(b, vlc_tab[T_RB + MIN(zeros, 7) - 1]);
            if (run[i] < 0) return -1;
            zeros -= run[i];
            if (zeros < 0) return -1;
        } else run[i] = 0;
    }
    run[total - 1] = zeros;
    int pos = -1;
    for (int i = total - 1; i >= 0; i--) {
        pos += run[i] + 1;
        if (start + pos > end) return -1;
        coef[scan[start + pos]] = level[i];
    }
    return total;
}

/* blocco di coefficienti CABAC (9.3.2.x, 9.3.3.1.3); cat 0..5 */
static const int cbf_base[5] = {85, 89, 93, 97, 101};
static const int sig_base[6] = {105, 120, 134, 149, 152, 402};
static const int last_base[6] = {166, 181, 195, 210, 213, 417};
static const int abs_base[6] = {227, 237, 247, 257, 266, 426};

int cabac_block(H *h, int16_t *coef, const uint8_t *scan, int cat, int maxnum, int cbf_inc, int start)
{
    if (cat != 5 && !cabac_decision(h, cbf_base[cat] + cbf_inc)) return 0;
    int sig[64], n = 0;
    int last = maxnum - 1;
    for (int i = 0; i < maxnum - 1; i++) {
        int si = cat == 5 ? sig8_frame[i] : cat == 3 ? MIN(i, 2) : i;
        int li = cat == 5 ? last8[i] : cat == 3 ? MIN(i, 2) : i;
        if (cabac_decision(h, sig_base[cat] + si)) {
            sig[n++] = i;
            if (cabac_decision(h, last_base[cat] + li)) { last = -1; break; }
        }
    }
    if (last >= 0) sig[n++] = last;
    int eq1 = 0, gt1 = 0;
    for (int k = n - 1; k >= 0; k--) {
        int inc = gt1 ? 0 : MIN(4, 1 + eq1);
        int v;
        if (!cabac_decision(h, abs_base[cat] + inc)) v = 1;
        else {
            int ci = abs_base[cat] + 5 + MIN(4 - (cat == 3), gt1);
            v = 2;
            while (v < 15 && cabac_decision(h, ci)) v++;
            if (v == 15) {          /* suffisso Exp-Golomb k = 0 */
                int k2 = 0;
                while (cabac_bypass(h)) { v += 1 << k2; k2++; if (k2 > 30) return -1; }
                while (k2--) v += cabac_bypass(h) << k2;
            }
        }
        if (v == 1) eq1++; else gt1++;
        coef[scan[start + sig[k]]] = cabac_bypass(h) ? -v : v;
    }
    return n;
}

/* =========================================================================== trasformate inverse (8.5.12, 8.5.13) */
void idct4_add(uint8_t *dst, int stride, int16_t *c)
{
    int t[16];
    for (int i = 0; i < 4; i++) {           /* righe */
        int *d = t + 4 * i;
        int16_t *s = c + 4 * i;
        int e0 = s[0] + s[2], e1 = s[0] - s[2], e2 = (s[1] >> 1) - s[3], e3 = s[1] + (s[3] >> 1);
        d[0] = e0 + e3; d[1] = e1 + e2; d[2] = e1 - e2; d[3] = e0 - e3;
    }
    for (int j = 0; j < 4; j++) {           /* colonne */
        int g0 = t[j] + t[8 + j], g1 = t[j] - t[8 + j], g2 = (t[4 + j] >> 1) - t[12 + j], g3 = t[4 + j] + (t[12 + j] >> 1);
        int hh[4] = {g0 + g3, g1 + g2, g1 - g2, g0 - g3};
        for (int i = 0; i < 4; i++) dst[i * stride + j] = clip1(dst[i * stride + j] + ((hh[i] + 32) >> 6));
    }
    memset(c, 0, 16 * sizeof *c);
}

void idct8_1d(int *d, int s)     /* s = passo fra gli elementi */
{
    int d0 = d[0], d1 = d[s], d2 = d[2 * s], d3 = d[3 * s], d4 = d[4 * s], d5 = d[5 * s], d6 = d[6 * s], d7 = d[7 * s];
    int e0 = d0 + d4, e1 = -d3 + d5 - d7 - (d7 >> 1), e2 = d0 - d4, e3 = d1 + d7 - d3 - (d3 >> 1);
    int e4 = (d2 >> 1) - d6, e5 = -d1 + d7 + d5 + (d5 >> 1), e6 = d2 + (d6 >> 1), e7 = d3 + d5 + d1 + (d1 >> 1);
    int f0 = e0 + e6, f1 = e1 + (e7 >> 2), f2 = e2 + e4, f3 = e3 + (e5 >> 2);
    int f4 = e2 - e4, f5 = (e3 >> 2) - e5, f6 = e0 - e6, f7 = e7 - (e1 >> 2);
    d[0] = f0 + f7; d[s] = f2 + f5; d[2 * s] = f4 + f3; d[3 * s] = f6 + f1;
    d[4 * s] = f6 - f1; d[5 * s] = f4 - f3; d[6 * s] = f2 - f5; d[7 * s] = f0 - f7;
}

void idct8_add(uint8_t *dst, int stride, int16_t *c)
{
    int t[64];
    for (int i = 0; i < 64; i++) t[i] = c[i];
    for (int i = 0; i < 8; i++) idct8_1d(t + 8 * i, 1);
    for (int j = 0; j < 8; j++) idct8_1d(t + j, 8);
    for (int i = 0; i < 8; i++)
        for (int j = 0; j < 8; j++) dst[i * stride + j] = clip1(dst[i * stride + j] + ((t[i * 8 + j] + 32) >> 6));
    memset(c, 0, 64 * sizeof *c);
}

/* =========================================================================== predizione intra (8.3) */
/* T[-1..15]: riga sopra (T[-1] = angolo), L[-1..15]: colonna a sinistra (L[-1] = angolo) */
void pred_nxn(uint8_t *dst, int stride, int n, int mode, const int *T, const int *L, int availT, int availL)
{
#define P(x, y) dst[(y) * stride + (x)]
    for (int y = 0; y < n; y++)
        for (int x = 0; x < n; x++) {
            int v;
            switch (mode) {
            case 0: v = T[x]; break;
            case 1: v = L[y]; break;
            case 2: {
                int s = 0;
                if (availT && availL) { for (int i = 0; i < n; i++) s += T[i] + L[i]; v = (s + n) >> (n == 4 ? 3 : 4); }
                else if (availL) { for (int i = 0; i < n; i++) s += L[i]; v = (s + n / 2) >> (n == 4 ? 2 : 3); }
                else if (availT) { for (int i = 0; i < n; i++) s += T[i]; v = (s + n / 2) >> (n == 4 ? 2 : 3); }
                else v = 128;
                break;
            }
            case 3:
                if (x == n - 1 && y == n - 1) v = (T[2 * n - 2] + 3 * T[2 * n - 1] + 2) >> 2;
                else v = (T[x + y] + 2 * T[x + y + 1] + T[x + y + 2] + 2) >> 2;
                break;
            case 4:
                if (x > y) v = (T[x - y - 2] + 2 * T[x - y - 1] + T[x - y] + 2) >> 2;
                else if (x < y) v = (L[y - x - 2] + 2 * L[y - x - 1] + L[y - x] + 2) >> 2;
                else v = (T[0] + 2 * T[-1] + L[0] + 2) >> 2;
                break;
            case 5: {
                int z = 2 * x - y;
                if (z >= 0 && !(z & 1)) v = (T[x - (y >> 1) - 1] + T[x - (y >> 1)] + 1) >> 1;
                else if (z >= 0) v = (T[x - (y >> 1) - 2] + 2 * T[x - (y >> 1) - 1] + T[x - (y >> 1)] + 2) >> 2;
                else if (z == -1) v = (L[0] + 2 * L[-1] + T[0] + 2) >> 2;
                else v = (L[y - 2 * x - 1] + 2 * L[y - 2 * x - 2] + L[y - 2 * x - 3] + 2) >> 2;
                break;
            }
            case 6: {
                int z = 2 * y - x;
                if (z >= 0 && !(z & 1)) v = (L[y - (x >> 1) - 1] + L[y - (x >> 1)] + 1) >> 1;
                else if (z >= 0) v = (L[y - (x >> 1) - 2] + 2 * L[y - (x >> 1) - 1] + L[y - (x >> 1)] + 2) >> 2;
                else if (z == -1) v = (L[0] + 2 * L[-1] + T[0] + 2) >> 2;
                else v = (T[x - 2 * y - 1] + 2 * T[x - 2 * y - 2] + T[x - 2 * y - 3] + 2) >> 2;
                break;
            }
            case 7:
                if (!(y & 1)) v = (T[x + (y >> 1)] + T[x + (y >> 1) + 1] + 1) >> 1;
                else v = (T[x + (y >> 1)] + 2 * T[x + (y >> 1) + 1] + T[x + (y >> 1) + 2] + 2) >> 2;
                break;
            default: {
                int z = x + 2 * y;
                if (z < 2 * n - 3 && !(z & 1)) v = (L[y + (x >> 1)] + L[y + (x >> 1) + 1] + 1) >> 1;
                else if (z < 2 * n - 3) v = (L[y + (x >> 1)] + 2 * L[y + (x >> 1) + 1] + L[y + (x >> 1) + 2] + 2) >> 2;
                else if (z == 2 * n - 3) v = (L[n - 2] + 3 * L[n - 1] + 2) >> 2;
                else v = L[n - 1];
                break;
            }
            }
            P(x, y) = v;
        }
#undef P
}

/* 16x16 luma (n = 16) e croma 8x8 (n = 8); modi luma: 0 V, 1 H, 2 DC, 3 piano */
void pred_16(uint8_t *dst, int stride, int mode, const int *T, const int *L, int availT, int availL)
{
    int v = 128, s = 0;
    if (mode == 2) {
        if (availT && availL) { for (int i = 0; i < 16; i++) s += T[i] + L[i]; v = (s + 16) >> 5; }
        else if (availL) { for (int i = 0; i < 16; i++) s += L[i]; v = (s + 8) >> 4; }
        else if (availT) { for (int i = 0; i < 16; i++) s += T[i]; v = (s + 8) >> 4; }
    }
    int a = 0, b = 0, c = 0;
    if (mode == 3) {
        int H_ = 0, V_ = 0;
        for (int i = 0; i < 8; i++) { H_ += (i + 1) * (T[8 + i] - T[6 - i]); V_ += (i + 1) * (L[8 + i] - L[6 - i]); }
        a = 16 * (L[15] + T[15]);
        b = (5 * H_ + 32) >> 6;
        c = (5 * V_ + 32) >> 6;
    }
    for (int y = 0; y < 16; y++)
        for (int x = 0; x < 16; x++)
            dst[y * stride + x] = mode == 0 ? T[x] : mode == 1 ? L[y] : mode == 2 ? v : clip1((a + b * (x - 7) + c * (y - 7) + 16) >> 5);
}

/* croma 8x8: 0 DC, 1 H, 2 V, 3 piano */
void pred_chroma(uint8_t *dst, int stride, int mode, const int *T, const int *L, int availT, int availL)
{
    if (mode == 0) {
        for (int by = 0; by < 2; by++)
            for (int bx = 0; bx < 2; bx++) {
                int st = 0, sl = 0, v;
                for (int i = 0; i < 4; i++) { st += T[bx * 4 + i]; sl += L[by * 4 + i]; }
                if ((bx == 0 && by == 0) || (bx && by)) {
                    if (availT && availL) v = (st + sl + 4) >> 3;
                    else if (availL) v = (sl + 2) >> 2;
                    else if (availT) v = (st + 2) >> 2;
                    else v = 128;
                } else if (bx) {
                    if (availT) v = (st + 2) >> 2; else if (availL) v = (sl + 2) >> 2; else v = 128;
                } else {
                    if (availL) v = (sl + 2) >> 2; else if (availT) v = (st + 2) >> 2; else v = 128;
                }
                for (int y = 0; y < 4; y++)
                    for (int x = 0; x < 4; x++) dst[(by * 4 + y) * stride + bx * 4 + x] = v;
            }
        return;
    }
    int a = 0, b = 0, c = 0;
    if (mode == 3) {
        int H_ = 0, V_ = 0;
        for (int i = 0; i < 4; i++) { H_ += (i + 1) * (T[4 + i] - T[2 - i]); V_ += (i + 1) * (L[4 + i] - L[2 - i]); }
        a = 16 * (L[7] + T[7]);
        b = (34 * H_ + 32) >> 6;
        c = (34 * V_ + 32) >> 6;
    }
    for (int y = 0; y < 8; y++)
        for (int x = 0; x < 8; x++)
            dst[y * stride + x] = mode == 1 ? L[y] : mode == 2 ? T[x] : clip1((a + b * (x - 3) + c * (y - 3) + 16) >> 5);
}

/* filtro dei campioni di riferimento per l'intra 8x8 (8.3.2.2.1) */
void filter8(int *T, int *L, int availT, int availL, int availD, int availC)
{
    int t[17], l[9];
    (void)availC;
    if (availD) {
        if (availT && availL) l[0] = (T[0] + 2 * T[-1] + L[0] + 2) >> 2;
        else if (availT) l[0] = (3 * T[-1] + T[0] + 2) >> 2;
        else if (availL) l[0] = (3 * T[-1] + L[0] + 2) >> 2;
        else l[0] = T[-1];
    }
    if (availT) {
        t[1] = availD ? (T[-1] + 2 * T[0] + T[1] + 2) >> 2 : (3 * T[0] + T[1] + 2) >> 2;
        for (int x = 1; x < 15; x++) t[x + 1] = (T[x - 1] + 2 * T[x] + T[x + 1] + 2) >> 2;
        t[16] = (T[14] + 3 * T[15] + 2) >> 2;
    }
    if (availL) {
        l[1] = availD ? (L[-1] + 2 * L[0] + L[1] + 2) >> 2 : (3 * L[0] + L[1] + 2) >> 2;
        for (int y = 1; y < 7; y++) l[y + 1] = (L[y - 1] + 2 * L[y] + L[y + 1] + 2) >> 2;
        l[8] = (L[6] + 3 * L[7] + 2) >> 2;
    }
    if (availT) for (int x = 0; x < 16; x++) T[x] = t[x + 1];
    if (availL) for (int y = 0; y < 8; y++) L[y] = l[y + 1];
    if (availD) T[-1] = L[-1] = l[0];
}

/* =========================================================================== predizione inter (8.4.2) */
#define TAP6(a, b, c, d, e, f) ((a) - 5 * (b) + 20 * (c) + 20 * (d) - 5 * (e) + (f))

/* copia un blocco w x h che parte da (x, y) limitando le coordinate al piano (pw x ph) */
void emu_edge(uint8_t *dst, int ds, const uint8_t *pl, int ps, int pw, int ph, int x, int y, int w, int h)
{
    for (int j = 0; j < h; j++) {
        const uint8_t *row = pl + clip3(0, ph - 1, y + j) * ps;
        for (int i = 0; i < w; i++) dst[j * ds + i] = row[clip3(0, pw - 1, x + i)];
    }
}

/* interpolazione del luma (8.4.2.2.1): src = campione intero, servono 2 campioni prima e 3 dopo */
void mc_luma_blk(uint8_t *dst, int ds, const uint8_t *src, int ss, int w, int h, int xf, int yf)
{
    for (int y = 0; y < h; y++)
        for (int x = 0; x < w; x++) {
            const uint8_t *g = src + y * ss + x;
#define G(dx, dy) g[(dy) * ss + (dx)]
#define B1(dx, dy) TAP6(G(dx - 2, dy), G(dx - 1, dy), G(dx, dy), G(dx + 1, dy), G(dx + 2, dy), G(dx + 3, dy))
#define H1(dx, dy) TAP6(G(dx, dy - 2), G(dx, dy - 1), G(dx, dy), G(dx, dy + 1), G(dx, dy + 2), G(dx, dy + 3))
#define J1(dx, dy) TAP6(B1(dx, dy - 2), B1(dx, dy - 1), B1(dx, dy), B1(dx, dy + 1), B1(dx, dy + 2), B1(dx, dy + 3))
#define HB(dx, dy) clip1((B1(dx, dy) + 16) >> 5)
#define HH(dx, dy) clip1((H1(dx, dy) + 16) >> 5)
#define HJ(dx, dy) clip1((J1(dx, dy) + 512) >> 10)
            int v;
            switch (yf * 4 + xf) {
            case 0: v = G(0, 0); break;
            case 1: v = (G(0, 0) + HB(0, 0) + 1) >> 1; break;
            case 2: v = HB(0, 0); break;
            case 3: v = (G(1, 0) + HB(0, 0) + 1) >> 1; break;
            case 4: v = (G(0, 0) + HH(0, 0) + 1) >> 1; break;
            case 5: v = (HB(0, 0) + HH(0, 0) + 1) >> 1; break;
            case 6: v = (HB(0, 0) + HJ(0, 0) + 1) >> 1; break;
            case 7: v = (HB(0, 0) + HH(1, 0) + 1) >> 1; break;
            case 8: v = HH(0, 0); break;
            case 9: v = (HH(0, 0) + HJ(0, 0) + 1) >> 1; break;
            case 10: v = HJ(0, 0); break;
            case 11: v = (HJ(0, 0) + HH(1, 0) + 1) >> 1; break;
            case 12: v = (G(0, 1) + HH(0, 0) + 1) >> 1; break;
            case 13: v = (HH(0, 0) + HB(0, 1) + 1) >> 1; break;
            case 14: v = (HJ(0, 0) + HB(0, 1) + 1) >> 1; break;
            default: v = (HH(1, 0) + HB(0, 1) + 1) >> 1; break;
            }
            dst[y * ds + x] = v;
        }
}

/* croma bilineare (8.4.2.2.2): src = campione intero, serve un campione dopo */
void mc_chroma_blk(uint8_t *dst, int ds, const uint8_t *src, int ss, int w, int h, int xf, int yf)
{
    int a = (8 - xf) * (8 - yf), b = xf * (8 - yf), c = (8 - xf) * yf, d = xf * yf;
    for (int y = 0; y < h; y++)
        for (int x = 0; x < w; x++) {
            const uint8_t *g = src + y * ss + x;
            dst[y * ds + x] = (a * g[0] + b * g[1] + c * g[ss] + d * g[ss + 1] + 32) >> 6;
        }
}

/* combina le predizioni (8.4.2.3): wm 0 predefinita, 1 pesata; l0, l1 = blocchi (passo 16) o 0 */
void put_pred(uint8_t *dst, int ds, const uint8_t *p0, const uint8_t *p1, int w, int h,
              int logwd, int w0, int w1, int o0, int o1, int wm)
{
    for (int y = 0; y < h; y++)
        for (int x = 0; x < w; x++) {
            int v;
            if (p0 && p1) {
                int a = p0[y * 16 + x], b = p1[y * 16 + x];
                if (!wm) v = (a + b + 1) >> 1;
                else v = clip1(((a * w0 + b * w1 + (1 << logwd)) >> (logwd + 1)) + ((o0 + o1 + 1) >> 1));
            } else {
                int s = p0 ? p0[y * 16 + x] : p1[y * 16 + x], ww = p0 ? w0 : w1, oo = p0 ? o0 : o1;
                if (!wm) v = s;
                else if (logwd >= 1) v = clip1(((s * ww + (1 << (logwd - 1))) >> logwd) + oo);
                else v = clip1(s * ww + oo);
            }
            dst[y * ds + x] = v;
        }
}

/* predice una partizione (x, y, w, h in campioni di luma dentro il MB) e scrive nella figura */
void mc_part(H *h, int x, int y, int w, int ht, int ref0, int ref1, const int16_t *mv0, const int16_t *mv1)
{
    Pic *cur = h->cur;
    int X = h->mb_x * 16 + x, Y = h->mb_y * 16 + y;
    uint8_t p[2][3][256], emu[32 * 24];
    int refi[2] = {ref0, ref1};
    const int16_t *mv[2] = {mv0, mv1};
    for (int l = 0; l < 2; l++) {
        if (refi[l] < 0) continue;
        Pic *r = h->list[l][refi[l]];
        int mx = mv[l][0], my = mv[l][1];
        int sx = X + (mx >> 2) - 2, sy = Y + (my >> 2) - 2;
        const uint8_t *src;
        int ss = r->stride;
        if (sx >= -PADY && sy >= -PADY && sx + w + 5 <= r->w + PADY && sy + ht + 5 <= r->h + PADY)
            src = r->y + (sy + 2) * ss + sx + 2;
        else {
            emu_edge(emu, 32, r->y, ss, r->w, r->h, sx, sy, w + 5, ht + 5);
            src = emu + 2 * 32 + 2;
            ss = 32;
        }
        mc_luma_blk(p[l][0], 16, src, ss, w, ht, mx & 3, my & 3);
        int cx = X / 2 + (mx >> 3), cy = Y / 2 + (my >> 3), cw = w / 2, ch = ht / 2;
        for (int c = 0; c < 2; c++) {
            const uint8_t *pl = c ? r->v : r->u;
            int cs = r->cstride;
            if (cx >= -PADY / 2 && cy >= -PADY / 2 && cx + cw + 1 <= r->w / 2 + PADY / 2 && cy + ch + 1 <= r->h / 2 + PADY / 2)
                src = pl + cy * cs + cx;
            else {
                emu_edge(emu, 32, pl, cs, r->w / 2, r->h / 2, cx, cy, cw + 1, ch + 1);
                src = emu;
                cs = 32;
            }
            mc_chroma_blk(p[l][1 + c], 16, src, cs, cw, ch, mx & 7, my & 7);
        }
    }
    int wmode = h->sh.slice_type == SL_B ? h->p->weighted_bipred_idc : h->p->weighted_pred;
    if (wmode == 2 && !(ref0 >= 0 && ref1 >= 0)) wmode = 0;
    for (int c = 0; c < 3; c++) {
        int logwd = 0, w0 = 1, w1 = 1, o0 = 0, o1 = 0;
        if (wmode == 1) {
            logwd = c ? h->sh.chroma_log2_wd : h->sh.luma_log2_wd;
            if (ref0 >= 0) { w0 = h->sh.wt[0][ref0][c][0]; o0 = h->sh.wt[0][ref0][c][1]; }
            if (ref1 >= 0) { w1 = h->sh.wt[1][ref1][c][0]; o1 = h->sh.wt[1][ref1][c][1]; }
        } else if (wmode == 2) {
            logwd = 5;
            w0 = h->implicit_w[ref0][ref1];
            w1 = 64 - w0;
        }
        uint8_t *d = c == 0 ? cur->y + Y * cur->stride + X : (c == 1 ? cur->u : cur->v) + (Y / 2) * cur->cstride + X / 2;
        put_pred(d, c ? cur->cstride : cur->stride, ref0 >= 0 ? p[0][c] : 0, ref1 >= 0 ? p[1][c] : 0,
                 c ? w / 2 : w, c ? ht / 2 : ht, logwd, w0, w1, o0, o1, wmode != 0);
    }
}

/* =========================================================================== vicini e cache */
#define CI(x, y) (8 * ((y) + 1) + (x) + 1)
#define NA (-2)                 /* non disponibile */
#define NNZ_NA 0x80

void fill_caches(H *h)
{
    int a = h->mb_addr, w = h->mb_w, sl = h->slice_num;
    MBI *mbi = h->mbi;
    h->avail = 0;
    h->mA = h->mB = h->mC = h->mD = 0;
    if (h->mb_x > 0 && mbi[a - 1].slice == sl) { h->avail |= 1; h->mA = &mbi[a - 1]; }
    if (h->mb_y > 0 && mbi[a - w].slice == sl) { h->avail |= 2; h->mB = &mbi[a - w]; }
    if (h->mb_y > 0 && h->mb_x < w - 1 && mbi[a - w + 1].slice == sl) { h->avail |= 4; h->mC = &mbi[a - w + 1]; }
    if (h->mb_y > 0 && h->mb_x > 0 && mbi[a - w - 1].slice == sl) { h->avail |= 8; h->mD = &mbi[a - w - 1]; }
    int ci = h->p->constrained_intra_pred;
    /* modi intra */
    for (int i = 0; i < 4; i++) {
        int v = -1;
        if (h->mA) v = h->mA->type & (MB_I4 | MB_I8) ? h->mA->ipm[i * 4 + 3] : (ci && !(h->mA->type & MB_INTRA)) ? -1 : 2;
        h->ipm_cache[CI(-1, i)] = v;
        v = -1;
        if (h->mB) v = h->mB->type & (MB_I4 | MB_I8) ? h->mB->ipm[12 + i] : (ci && !(h->mB->type & MB_INTRA)) ? -1 : 2;
        h->ipm_cache[CI(i, -1)] = v;
    }
    /* coefficienti */
    memset(h->nnz_cache, 0, sizeof h->nnz_cache);
    for (int i = 0; i < 4; i++) {
        h->nnz_cache[0][CI(-1, i)] = h->mA ? h->mA->nnz[i * 4 + 3] : NNZ_NA;
        h->nnz_cache[0][CI(i, -1)] = h->mB ? h->mB->nnz[12 + i] : NNZ_NA;
    }
    for (int c = 0; c < 2; c++)
        for (int i = 0; i < 2; i++) {
            h->nnz_cache[1 + c][CI(-1, i)] = h->mA ? h->mA->nnz[16 + 4 * c + i * 2 + 1] : NNZ_NA;
            h->nnz_cache[1 + c][CI(i, -1)] = h->mB ? h->mB->nnz[16 + 4 * c + 2 + i] : NNZ_NA;
        }
    /* moto */
    Pic *cur = h->cur;
    for (int l = 0; l < 2; l++) {
        int8_t *rc = h->ref_cache[l];
        int16_t (*mc)[2] = h->mv_cache[l];
        uint8_t (*md)[2] = h->mvd_cache[l];
        memset(rc, NA, 40);
        memset(mc, 0, sizeof h->mv_cache[l]);
        memset(md, 0, sizeof h->mvd_cache[l]);
        if (h->mA) {
            int m = a - 1;
            for (int y = 0; y < 4; y++) {
                rc[CI(-1, y)] = cur->refi[l][m * 4 + (y >> 1) * 2 + 1];
                memcpy(mc[CI(-1, y)], cur->mv[l] + (m * 16 + y * 4 + 3) * 2, 4);
                memcpy(md[CI(-1, y)], h->mA->mvd[l][y * 4 + 3], 2);
            }
        }
        if (h->mB) {
            int m = a - w;
            for (int x = 0; x < 4; x++) {
                rc[CI(x, -1)] = cur->refi[l][m * 4 + 2 + (x >> 1)];
                memcpy(mc[CI(x, -1)], cur->mv[l] + (m * 16 + 12 + x) * 2, 4);
                memcpy(md[CI(x, -1)], h->mB->mvd[l][12 + x], 2);
            }
        }
        if (h->mC) {
            int m = a - w + 1;
            rc[CI(4, -1)] = cur->refi[l][m * 4 + 2];
            memcpy(mc[CI(4, -1)], cur->mv[l] + (m * 16 + 12) * 2, 4);
        }
        if (h->mD) {
            int m = a - w - 1;
            rc[CI(-1, -1)] = cur->refi[l][m * 4 + 3];
            memcpy(mc[CI(-1, -1)], cur->mv[l] + (m * 16 + 15) * 2, 4);
        }
    }
    memset(h->direct_cache, 0, 40);
    for (int y = 0; y < 4; y++) {
        if (h->mA) h->direct_cache[CI(-1, y)] = (h->mA->direct >> ((y >> 1) * 2 + 1)) & 1;
        if (h->mB) h->direct_cache[CI(y, -1)] = (h->mB->direct >> (2 + (y >> 1))) & 1;
    }
}

void fill_rect8(int8_t *c, int x, int y, int w, int ht, int v)
{
    for (int j = 0; j < ht; j++) for (int i = 0; i < w; i++) c[CI(x + i, y + j)] = v;
}
void fill_mv(int16_t (*c)[2], int x, int y, int w, int ht, int mx, int my)
{
    for (int j = 0; j < ht; j++) for (int i = 0; i < w; i++) c[CI(x + i, y + j)][0] = mx, c[CI(x + i, y + j)][1] = my;
}
void fill_mvd(uint8_t (*c)[2], int x, int y, int w, int ht, int mx, int my)
{
    mx = MIN(iabs(mx), 255);
    my = MIN(iabs(my), 255);
    for (int j = 0; j < ht; j++) for (int i = 0; i < w; i++) c[CI(x + i, y + j)][0] = mx, c[CI(x + i, y + j)][1] = my;
}

/* predizione del vettore (8.4.1.3); shape: 0 mediana, 1 16x8 sopra, 2 16x8 sotto, 3 8x16 sinistra, 4 8x16 destra */
void pred_mv(H *h, int l, int ref, int x, int y, int w, int shape, int *mx, int *my)
{
    int8_t *rc = h->ref_cache[l];
    int16_t (*mc)[2] = h->mv_cache[l];
    int iA = CI(x - 1, y), iB = CI(x, y - 1), iC = CI(x + w, y - 1);
    if (rc[iC] == NA) iC = CI(x - 1, y - 1);
    int rA = rc[iA], rB = rc[iB], rC = rc[iC];
    int16_t z[2] = {0, 0};
    const int16_t *mA = rA >= 0 ? mc[iA] : z, *mB = rB >= 0 ? mc[iB] : z, *mC = rC >= 0 ? mc[iC] : z;
    if (shape == 1 && rB == ref) { *mx = mB[0]; *my = mB[1]; return; }
    if (shape == 2 && rA == ref) { *mx = mA[0]; *my = mA[1]; return; }
    if (shape == 3 && rA == ref) { *mx = mA[0]; *my = mA[1]; return; }
    if (shape == 4 && rC == ref) { *mx = mC[0]; *my = mC[1]; return; }
    if (rB == NA && rC == NA && rA != NA) { *mx = mA[0]; *my = mA[1]; return; }
    int n = (rA == ref) + (rB == ref) + (rC == ref);
    if (n == 1) {
        const int16_t *m = rA == ref ? mA : rB == ref ? mB : mC;
        *mx = m[0]; *my = m[1];
        return;
    }
    *mx = median(mA[0], mB[0], mC[0]);
    *my = median(mA[1], mB[1], mC[1]);
}

void pred_pskip(H *h, int *mx, int *my)
{
    int8_t *rc = h->ref_cache[0];
    int16_t (*mc)[2] = h->mv_cache[0];
    int rA = rc[CI(-1, 0)], rB = rc[CI(0, -1)];
    if (rA == NA || rB == NA || (rA == 0 && !mc[CI(-1, 0)][0] && !mc[CI(-1, 0)][1]) ||
        (rB == 0 && !mc[CI(0, -1)][0] && !mc[CI(0, -1)][1])) { *mx = *my = 0; return; }
    pred_mv(h, 0, 0, 0, 0, 4, 0, mx, my);
}

/* --- B diretto (8.4.1.2) --- */
static inline int min_pos(int a, int b) { return a >= 0 && b >= 0 ? MIN(a, b) : MAX(a, b); }

/* moto del blocco co-locato: blocco 4x4 raster b */
void colocated(H *h, int b, int *ref, int *mx, int *my, int *refid)
{
    Pic *c = h->list[1][0];
    int m = h->mb_addr, b8 = (b >> 3) * 2 + ((b & 3) >> 1);
    int l = c->refi[0][m * 4 + b8] >= 0 ? 0 : 1;
    *ref = c->refi[l][m * 4 + b8];
    *refid = c->refid[l][m * 4 + b8];
    if (*ref < 0) { *mx = *my = 0; *ref = -1; return; }
    *mx = c->mv[l][(m * 16 + b) * 2];
    *my = c->mv[l][(m * 16 + b) * 2 + 1];
}

/* calcola il moto diretto dei blocchi 8x8 indicati da mask e lo scrive nella cache */
void pred_direct(H *h, int mask)
{
    int inf = h->s->direct_8x8_inference;
    if (h->sh.direct_spatial) {
        int ref[2], mvp[2][2] = {{0, 0}, {0, 0}}, zero = 0;
        for (int l = 0; l < 2; l++) {
            int8_t *rc = h->ref_cache[l];
            int rCi = rc[CI(4, -1)] != NA ? CI(4, -1) : CI(-1, -1);
            ref[l] = min_pos(rc[CI(-1, 0)], min_pos(rc[CI(0, -1)], rc[rCi]));
            if (ref[l] < -1) ref[l] = -1;
        }
        if (ref[0] < 0 && ref[1] < 0) { ref[0] = ref[1] = 0; zero = 1; }
        for (int l = 0; l < 2; l++)
            if (ref[l] >= 0 && !zero) pred_mv(h, l, ref[l], 0, 0, 4, 0, &mvp[l][0], &mvp[l][1]);
        int lt = h->list[1][0]->ref == 2;
        for (int b8 = 0; b8 < 4; b8++) {
            if (!(mask >> b8 & 1)) continue;
            int x8 = (b8 & 1) * 2, y8 = (b8 >> 1) * 2;
            for (int k = 0; k < 4; k++) {
                int bx = x8 + (k & 1), by = y8 + (k >> 1);
                int cb = inf ? (y8 ? 12 : 0) + (x8 ? 3 : 0) : by * 4 + bx;
                int cr, cx, cy, cid;
                colocated(h, cb, &cr, &cx, &cy, &cid);
                int colzero = !lt && cr == 0 && cx >= -1 && cx <= 1 && cy >= -1 && cy <= 1;
                for (int l = 0; l < 2; l++) {
                    int mx = 0, my = 0;
                    if (!(zero || ref[l] < 0 || (ref[l] == 0 && colzero))) mx = mvp[l][0], my = mvp[l][1];
                    h->ref_cache[l][CI(bx, by)] = ref[l];
                    h->mv_cache[l][CI(bx, by)][0] = mx;
                    h->mv_cache[l][CI(bx, by)][1] = my;
                    h->mvd_cache[l][CI(bx, by)][0] = h->mvd_cache[l][CI(bx, by)][1] = 0;
                }
                h->direct_cache[CI(bx, by)] = 1;
            }
        }
    } else {
        for (int b8 = 0; b8 < 4; b8++) {
            if (!(mask >> b8 & 1)) continue;
            int x8 = (b8 & 1) * 2, y8 = (b8 >> 1) * 2;
            for (int k = 0; k < 4; k++) {
                int bx = x8 + (k & 1), by = y8 + (k >> 1);
                int cb = inf ? (y8 ? 12 : 0) + (x8 ? 3 : 0) : by * 4 + bx;
                int cr, cx, cy, cid, r0 = 0;
                colocated(h, cb, &cr, &cx, &cy, &cid);
                if (cr >= 0) {
                    for (int i = 0; i < h->list_len[0]; i++)
                        if (h->list[0][i]->serial * 4 + 3 == cid) { r0 = i; break; }
                }
                int m0x, m0y, m1x, m1y;
                Pic *p0 = h->list[0][r0], *p1 = h->list[1][0];
                int td = clip3(-128, 127, p1->poc - p0->poc);
                if (p0->ref == 2 || td == 0) { m0x = cx; m0y = cy; m1x = m1y = 0; }
                else {
                    int tb = clip3(-128, 127, h->cur->poc - p0->poc);
                    int tx = (16384 + iabs(td / 2)) / td;
                    int dsf = clip3(-1024, 1023, (tb * tx + 32) >> 6);
                    m0x = (dsf * cx + 128) >> 8; m0y = (dsf * cy + 128) >> 8;
                    m1x = m0x - cx; m1y = m0y - cy;
                }
                h->ref_cache[0][CI(bx, by)] = r0;
                h->ref_cache[1][CI(bx, by)] = 0;
                h->mv_cache[0][CI(bx, by)][0] = m0x; h->mv_cache[0][CI(bx, by)][1] = m0y;
                h->mv_cache[1][CI(bx, by)][0] = m1x; h->mv_cache[1][CI(bx, by)][1] = m1y;
                for (int l = 0; l < 2; l++) h->mvd_cache[l][CI(bx, by)][0] = h->mvd_cache[l][CI(bx, by)][1] = 0;
                h->direct_cache[CI(bx, by)] = 1;
            }
        }
    }
}

/* =========================================================================== elementi sintattici */
int cabac_intra_type(H *h, int base, int islice)
{
    if (islice) {
        int inc = (h->mA && !(h->mA->type & (MB_I4 | MB_I8))) + (h->mB && !(h->mB->type & (MB_I4 | MB_I8)));
        if (!cabac_decision(h, 3 + inc)) return 0;
        base = 6;
        if (cabac_terminate(h)) return 25;
        int t = 1 + 12 * cabac_decision(h, base);
        if (cabac_decision(h, base + 1)) t += 4 + 4 * cabac_decision(h, base + 2);
        t += 2 * cabac_decision(h, base + 3);
        t += cabac_decision(h, base + 4);
        return t;
    }
    if (!cabac_decision(h, base)) return 0;
    if (cabac_terminate(h)) return 25;
    int t = 1 + 12 * cabac_decision(h, base + 1);
    if (cabac_decision(h, base + 2)) t += 4 + 4 * cabac_decision(h, base + 2);
    t += 2 * cabac_decision(h, base + 3);
    t += cabac_decision(h, base + 3);
    return t;
}

/* mb_type: I 0..25; P 0..4, intra 5..30; B 0..22, intra 23..48 */
int read_mb_type(H *h)
{
    int st = h->sh.slice_type;
    if (!h->p->cabac) return br_ue(&h->br);
    if (st == SL_I) return cabac_intra_type(h, 3, 1);
    if (st == SL_P) {
        if (!cabac_decision(h, 14)) {
            if (!cabac_decision(h, 15)) return 3 * cabac_decision(h, 16);
            return 2 - cabac_decision(h, 17);
        }
        return 5 + cabac_intra_type(h, 17, 0);
    }
    int inc = (h->mA && !(h->mA->type & MB_DIRECT)) + (h->mB && !(h->mB->type & MB_DIRECT));
    if (!cabac_decision(h, 27 + inc)) return 0;
    if (!cabac_decision(h, 30)) return 1 + cabac_decision(h, 32);
    int bits = cabac_decision(h, 31) << 3;
    bits |= cabac_decision(h, 32) << 2;
    bits |= cabac_decision(h, 32) << 1;
    bits |= cabac_decision(h, 32);
    if (bits < 8) return bits + 3;
    if (bits == 13) return 23 + cabac_intra_type(h, 32, 0);
    if (bits == 14) return 11;
    if (bits == 15) return 22;
    bits = (bits << 1) | cabac_decision(h, 32);
    return bits - 4;
}

int read_sub_type(H *h)
{
    if (!h->p->cabac) return br_ue(&h->br);
    if (h->sh.slice_type == SL_P) {
        if (cabac_decision(h, 21)) return 0;
        if (!cabac_decision(h, 22)) return 1;
        if (cabac_decision(h, 23)) return 2;
        return 3;
    }
    if (!cabac_decision(h, 36)) return 0;
    if (!cabac_decision(h, 37)) return 1 + cabac_decision(h, 39);
    int t = 3;
    if (cabac_decision(h, 38)) {
        if (cabac_decision(h, 39)) return 11 + cabac_decision(h, 39);
        t += 4;
    }
    t += 2 * cabac_decision(h, 39);
    t += cabac_decision(h, 39);
    return t;
}

int read_ref(H *h, int l, int x, int y)
{
    int n = h->sh.num_ref_idx_active[l];
    if (!h->p->cabac) {
        if (n == 2) return !br_bit(&h->br);
        return br_ue(&h->br);
    }
    int8_t *rc = h->ref_cache[l];
    int b = h->sh.slice_type == SL_B;
    int inc = (rc[CI(x - 1, y)] > 0 && !(b && h->direct_cache[CI(x - 1, y)])) +
              2 * (rc[CI(x, y - 1)] > 0 && !(b && h->direct_cache[CI(x, y - 1)]));
    int r = 0;
    if (!cabac_decision(h, 54 + inc)) return 0;
    r = 1;
    int ci = 58;
    while (cabac_decision(h, ci)) { r++; ci = 59; if (r > 32) break; }
    return r;
}

int read_mvd(H *h, int l, int comp, int x, int y)
{
    if (!h->p->cabac) return br_se(&h->br);
    int base = comp ? 47 : 40;
    int s = h->mvd_cache[l][CI(x - 1, y)][comp] + h->mvd_cache[l][CI(x, y - 1)][comp];
    int inc = s < 3 ? 0 : s <= 32 ? 1 : 2;
    if (!cabac_decision(h, base + inc)) return 0;
    int v = 1;
    static const int incs[8] = {3, 4, 5, 6, 6, 6, 6, 6};
    while (v < 9 && cabac_decision(h, base + incs[v - 1])) v++;
    if (v >= 9) {
        int k = 3;
        while (cabac_bypass(h)) { v += 1 << k; k++; if (k > 30) break; }
        while (k--) v += cabac_bypass(h) << k;
    }
    return cabac_bypass(h) ? -v : v;
}

int read_cbp(H *h, int intra)
{
    if (!h->p->cabac) {
        int k = br_ue(&h->br);
        if (k > 47) return -1;
        return intra ? cbp_intra[k] : cbp_inter[k];
    }
    int cbp = 0;
    for (int b8 = 0; b8 < 4; b8++) {
        int bx = b8 & 1, by = b8 >> 1, ca, cb;
        /* sinistra */
        if (bx) ca = !(cbp >> (b8 - 1) & 1);
        else if (!h->mA || (h->mA->type & MB_PCM)) ca = 0;
        else if (h->mA->type & MB_SKIP) ca = 1;
        else ca = !(h->mA->cbp >> (b8 + 1) & 1);
        if (by) cb = !(cbp >> (b8 - 2) & 1);
        else if (!h->mB || (h->mB->type & MB_PCM)) cb = 0;
        else if (h->mB->type & MB_SKIP) cb = 1;
        else cb = !(h->mB->cbp >> (b8 + 2) & 1);
        cbp |= cabac_decision(h, 73 + ca + 2 * cb) << b8;
    }
    int ca = h->mA && ((h->mA->type & MB_PCM) || (!(h->mA->type & MB_SKIP) && (h->mA->cbp >> 4)));
    int cb = h->mB && ((h->mB->type & MB_PCM) || (!(h->mB->type & MB_SKIP) && (h->mB->cbp >> 4)));
    if (cabac_decision(h, 77 + ca + 2 * cb)) {
        ca = h->mA && ((h->mA->type & MB_PCM) || (!(h->mA->type & MB_SKIP) && (h->mA->cbp >> 4) == 2));
        cb = h->mB && ((h->mB->type & MB_PCM) || (!(h->mB->type & MB_SKIP) && (h->mB->cbp >> 4) == 2));
        cbp |= (1 + cabac_decision(h, 81 + ca + 2 * cb)) << 4;
    }
    return cbp;
}

int read_dqp(H *h)
{
    if (!h->p->cabac) return br_se(&h->br);
    if (!cabac_decision(h, 60 + (h->last_dqp != 0))) return 0;
    int k = 1, ci = 62;
    while (cabac_decision(h, ci)) { k++; ci = 63; if (k > 102) return 0; }
    return k & 1 ? (k + 1) >> 1 : -(k >> 1);
}

int read_t8x8(H *h)
{
    if (!h->p->cabac) return br_bit(&h->br);
    int inc = (h->mA && h->mA->t8x8) + (h->mB && h->mB->t8x8);
    return cabac_decision(h, 399 + inc);
}

int read_chroma_mode(H *h)
{
    if (!h->p->cabac) return br_ue(&h->br);
    int inc = (h->mA && (h->mA->type & MB_INTRA) && !(h->mA->type & MB_PCM) && h->mA->cpm) +
              (h->mB && (h->mB->type & MB_INTRA) && !(h->mB->type & MB_PCM) && h->mB->cpm);
    if (!cabac_decision(h, 64 + inc)) return 0;
    if (!cabac_decision(h, 67)) return 1;
    if (!cabac_decision(h, 67)) return 2;
    return 3;
}

int read_ipm(H *h, int pred)
{
    int flag, rem;
    if (!h->p->cabac) {
        flag = br_bit(&h->br);
        if (!flag) rem = br_bits(&h->br, 3);
    } else {
        flag = cabac_decision(h, 68);
        if (!flag) {
            rem = cabac_decision(h, 69);
            rem |= cabac_decision(h, 69) << 1;
            rem |= cabac_decision(h, 69) << 2;
        }
    }
    if (flag) return pred;
    return rem < pred ? rem : rem + 1;
}

/* =========================================================================== residuo (7.3.5.3) */
static const uint8_t ident[16] = {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15};

int nc_of(H *h, int plane, int x, int y)
{
    int a = h->nnz_cache[plane][CI(x - 1, y)], b = h->nnz_cache[plane][CI(x, y - 1)];
    if (a != NNZ_NA && b != NNZ_NA) return (a + b + 1) >> 1;
    if (a != NNZ_NA) return a;
    if (b != NNZ_NA) return b;
    return 0;
}

int cbf_inc(H *h, int plane, int x, int y, int intra)
{
    int a = h->nnz_cache[plane][CI(x - 1, y)], b = h->nnz_cache[plane][CI(x, y - 1)];
    int ca = a == NNZ_NA ? intra : a != 0, cb = b == NNZ_NA ? intra : b != 0;
    return ca + 2 * cb;
}

int dc_inc(H *h, int bit, int intra)
{
    int ca = h->mA ? (h->mA->type & MB_PCM ? 1 : (h->mA->dcf >> bit) & 1) : intra;
    int cb = h->mB ? (h->mB->type & MB_PCM ? 1 : (h->mB->dcf >> bit) & 1) : intra;
    return ca + 2 * cb;
}

int residual(H *h, MBI *m)
{
    int cabac = h->p->cabac, intra = (m->type & MB_INTRA) != 0, i16 = m->type & MB_I16;
    int cbp = h->cbp, n;
    m->dcf = 0;
    if (i16) {
        int16_t *dc = h->dc[0];
        if (cabac) n = cabac_block(h, dc, zz4, 0, 16, dc_inc(h, 0, 1), 0);
        else n = cavlc_block(h, dc, zz4, 0, 15, 16, nc_of(h, 0, 0, 0));
        if (n < 0) return -1;
        if (n) m->dcf |= 1;
    }
    for (int b8 = 0; b8 < 4; b8++) {
        int x8 = (b8 & 1) * 2, y8 = (b8 >> 1) * 2;
        if (!(cbp >> b8 & 1)) {
            for (int k = 0; k < 4; k++) h->nnz_cache[0][CI(x8 + (k & 1), y8 + (k >> 1))] = 0;
            continue;
        }
        if (h->t8x8 && cabac) {
            int16_t *c = h->coef + b8 * 64;
            n = cabac_block(h, c, zz8, 5, 64, 0, 0);
            if (n < 0) return -1;
            for (int k = 0; k < 4; k++) h->nnz_cache[0][CI(x8 + (k & 1), y8 + (k >> 1))] = n;
            continue;
        }
        for (int k = 0; k < 4; k++) {
            int bx = x8 + (k & 1), by = y8 + (k >> 1);
            if (h->t8x8) {          /* CAVLC 8x8: quattro blocchi intercalati */
                int16_t tmp[16] = {0};
                n = cavlc_block(h, tmp, ident, 0, 15, 16, nc_of(h, 0, bx, by));
                if (n < 0) return -1;
                for (int i = 0; i < 16; i++) if (tmp[i]) h->coef[b8 * 64 + zz8[4 * i + k]] = tmp[i];
            } else {
                int16_t *c = h->coef + (by * 4 + bx) * 16;
                if (i16) {
                    if (cabac) n = cabac_block(h, c, zz4, 1, 15, cbf_inc(h, 0, bx, by, intra), 1);
                    else n = cavlc_block(h, c, zz4, 1, 15, 15, nc_of(h, 0, bx, by));
                } else {
                    if (cabac) n = cabac_block(h, c, zz4, 2, 16, cbf_inc(h, 0, bx, by, intra), 0);
                    else n = cavlc_block(h, c, zz4, 0, 15, 16, nc_of(h, 0, bx, by));
                }
                if (n < 0) return -1;
            }
            h->nnz_cache[0][CI(bx, by)] = n;
        }
    }
    /* croma */
    for (int c = 0; c < 2; c++) {
        int16_t *dc = h->dc[1 + c];
        if (cbp >> 4) {
            if (cabac) n = cabac_block(h, dc, ident, 3, 4, dc_inc(h, 1 + c, intra), 0);
            else n = cavlc_block(h, dc, ident, 0, 3, 4, -1);
            if (n < 0) return -1;
            if (n) m->dcf |= 2 << c;
        }
    }
    for (int c = 0; c < 2; c++)
        for (int k = 0; k < 4; k++) {
            int bx = k & 1, by = k >> 1;
            n = 0;
            if ((cbp >> 4) == 2) {
                int16_t *cf = h->coef + 256 + c * 64 + k * 16;
                if (cabac) n = cabac_block(h, cf, zz4, 4, 15, cbf_inc(h, 1 + c, bx, by, intra), 1);
                else n = cavlc_block(h, cf, zz4, 1, 15, 15, nc_of(h, 1 + c, bx, by));
                if (n < 0) return -1;
            }
            h->nnz_cache[1 + c][CI(bx, by)] = n;
        }
    return 0;
}

/* =========================================================================== ricostruzione */
int intra_ok(H *h, MBI *m) { return m && (!h->p->constrained_intra_pred || (m->type & MB_INTRA)); }

static const uint8_t blk_order[16] = {0, 1, 4, 5, 2, 3, 6, 7, 8, 9, 12, 13, 10, 11, 14, 15}; /* indice -> raster */

void get_edges(H *h, int plane, int x0, int y0, int n, int *T, int *L, int *aT, int *aL, int *aD, int *aC, int mbn)
{
    /* x0, y0 dentro il MB; mbn = larghezza del MB nel piano (16 o 8) */
    Pic *c = h->cur;
    uint8_t *pl = plane == 0 ? c->y : plane == 1 ? c->u : c->v;
    int st = plane ? c->cstride : c->stride;
    int X = h->mb_x * mbn + x0, Y = h->mb_y * mbn + y0;
    int okA = intra_ok(h, h->mA), okB = intra_ok(h, h->mB), okC = intra_ok(h, h->mC), okD = intra_ok(h, h->mD);
    *aL = x0 > 0 || okA;
    *aT = y0 > 0 || okB;
    *aD = (x0 > 0 && y0 > 0) || (x0 == 0 && y0 > 0 && okA) || (y0 == 0 && x0 > 0 && okB) || (x0 == 0 && y0 == 0 && okD);
    if (y0 == 0) *aC = x0 + n < mbn ? okB : okC;
    else *aC = 0;               /* deciso dal chiamante per i blocchi interni */
    uint8_t *p = pl + Y * st + X;
    for (int i = 0; i < 2 * n; i++) T[i] = *aT ? p[-st + MIN(i, 2 * n - 1)] : 128;
    for (int i = 0; i < n; i++) L[i] = *aL ? p[i * st - 1] : 128;
    T[-1] = L[-1] = *aD ? p[-st - 1] : 128;
}

void recon_intra_luma(H *h, MBI *m)
{
    Pic *c = h->cur;
    int st = c->stride;
    uint8_t *dst = c->y + h->mb_y * 16 * st + h->mb_x * 16;
    int Tb[34], Lb[18], *T = Tb + 1, *L = Lb + 1, aT, aL, aD, aC;
    if (m->type & MB_I4) {
        for (int i = 0; i < 16; i++) {
            int b = blk_order[i], bx = b & 3, by = b >> 2;
            get_edges(h, 0, bx * 4, by * 4, 4, T, L, &aT, &aL, &aD, &aC, 16);
            if (by > 0) {
                int nb = (by - 1) * 4 + bx + 1, ordn = 0, ordc = i;
                for (int k = 0; k < 16; k++) if (blk_order[k] == nb) ordn = k;
                aC = bx < 3 && ordn < ordc;
            }
            if (aC) { uint8_t *p = dst + (by * 4 - 1) * st + bx * 4; for (int k = 4; k < 8; k++) T[k] = p[k]; }
            else for (int k = 4; k < 8; k++) T[k] = T[3];
            uint8_t *d = dst + by * 4 * st + bx * 4;
            pred_nxn(d, st, 4, m->ipm[b], T, L, aT, aL);
            int16_t *cf = h->coef + b * 16;
            for (int k = 0; k < 16; k++) if (cf[k]) { idct4_add(d, st, cf); break; }
        }
    } else if (m->type & MB_I8) {
        for (int b8 = 0; b8 < 4; b8++) {
            int bx = (b8 & 1) * 8, by = (b8 >> 1) * 8;
            get_edges(h, 0, bx, by, 8, T, L, &aT, &aL, &aD, &aC, 16);
            if (by) aC = bx == 0;
            if (aC) { uint8_t *p = dst + (by - 1) * st + bx; for (int k = 8; k < 16; k++) T[k] = p[k]; }
            else for (int k = 8; k < 16; k++) T[k] = T[7];
            filter8(T, L, aT, aL, aD, aC);
            uint8_t *d = dst + by * st + bx;
            pred_nxn(d, st, 8, m->ipm[(by / 4) * 4 + bx / 4], T, L, aT, aL);
            int16_t *cf = h->coef + b8 * 64;
            for (int k = 0; k < 64; k++) if (cf[k]) { idct8_add(d, st, cf); break; }
        }
    } else {
        get_edges(h, 0, 0, 0, 16, T, L, &aT, &aL, &aD, &aC, 16);
        pred_16(dst, st, h->mb_type_i16_mode, T, L, aT, aL);
    }
}

void dequant(H *h, MBI *m)
{
    int intra = (m->type & MB_INTRA) != 0, qp = h->mb_qp;
    if (m->type & MB_I16) {
        int16_t *c = h->dc[0];
        int t[16], f[16];
        for (int i = 0; i < 4; i++) {         /* righe */
            int a = c[4 * i], b = c[4 * i + 1], d = c[4 * i + 2], e = c[4 * i + 3];
            t[4 * i] = a + b + d + e; t[4 * i + 1] = a + b - d - e; t[4 * i + 2] = a - b - d + e; t[4 * i + 3] = a - b + d - e;
        }
        for (int j = 0; j < 4; j++) {
            int a = t[j], b = t[4 + j], d = t[8 + j], e = t[12 + j];
            f[j] = a + b + d + e; f[4 + j] = a + b - d - e; f[8 + j] = a - b - d + e; f[12 + j] = a - b + d - e;
        }
        int q = h->dq4[0][qp][0];
        for (int k = 0; k < 16; k++) h->coef[k * 16] = (f[k] * q + 32) >> 6;
        memset(c, 0, 32);
    }
    if (h->t8x8) {
        const int32_t *q = h->dq8[intra ? 0 : 1][qp];
        for (int k = 0; k < 256; k++) if (h->coef[k]) h->coef[k] = (h->coef[k] * q[k & 63] + 32) >> 6;
    } else {
        const int32_t *q = h->dq4[intra ? 0 : 3][qp];
        for (int k = 0; k < 256; k++)
            if (h->coef[k] && !((m->type & MB_I16) && (k & 15) == 0)) h->coef[k] = (h->coef[k] * q[k & 15] + 8) >> 4;
    }
    for (int c = 0; c < 2; c++) {
        int qpc = h->chroma_qp[c][qp];
        const int32_t *q = h->dq4[(intra ? 1 : 4) + c][qpc];
        int16_t *d = h->dc[1 + c];
        int16_t *cf = h->coef + 256 + c * 64;
        if (d[0] | d[1] | d[2] | d[3]) {
            int f[4] = {d[0] + d[1] + d[2] + d[3], d[0] - d[1] + d[2] - d[3], d[0] + d[1] - d[2] - d[3], d[0] - d[1] - d[2] + d[3]};
            for (int k = 0; k < 4; k++) cf[k * 16] = (f[k] * q[0]) >> 5;
            memset(d, 0, 8);
        }
        for (int k = 0; k < 64; k++)
            if ((k & 15) && cf[k]) cf[k] = (cf[k] * q[k & 15] + 8) >> 4;
    }
}

void add_residual(H *h, MBI *m)
{
    Pic *c = h->cur;
    int st = c->stride, cs = c->cstride;
    if (!(m->type & (MB_I4 | MB_I8))) {
        uint8_t *dst = c->y + h->mb_y * 16 * st + h->mb_x * 16;
        if (h->t8x8) {
            for (int b8 = 0; b8 < 4; b8++) {
                int16_t *cf = h->coef + b8 * 64;
                for (int k = 0; k < 64; k++)
                    if (cf[k]) { idct8_add(dst + (b8 >> 1) * 8 * st + (b8 & 1) * 8, st, cf); break; }
            }
        } else {
            for (int b = 0; b < 16; b++) {
                int16_t *cf = h->coef + b * 16;
                for (int k = 0; k < 16; k++)
                    if (cf[k]) { idct4_add(dst + (b >> 2) * 4 * st + (b & 3) * 4, st, cf); break; }
            }
        }
    }
    for (int pl = 0; pl < 2; pl++) {
        uint8_t *dst = (pl ? c->v : c->u) + h->mb_y * 8 * cs + h->mb_x * 8;
        for (int b = 0; b < 4; b++) {
            int16_t *cf = h->coef + 256 + pl * 64 + b * 16;
            for (int k = 0; k < 16; k++)
                if (cf[k]) { idct4_add(dst + (b >> 1) * 4 * cs + (b & 1) * 4, cs, cf); break; }
        }
    }
}

void recon_intra_chroma(H *h)
{
    Pic *c = h->cur;
    int Tb[34], Lb[18], *T = Tb + 1, *L = Lb + 1, aT, aL, aD, aC;
    for (int pl = 1; pl < 3; pl++) {
        get_edges(h, pl, 0, 0, 8, T, L, &aT, &aL, &aD, &aC, 8);
        uint8_t *dst = (pl == 1 ? c->u : c->v) + h->mb_y * 8 * c->cstride + h->mb_x * 8;
        pred_chroma(dst, c->cstride, h->intra_chroma, T, L, aT, aL);
    }
}

/* scrive il macroblocco nelle strutture della figura */
void store_mb(H *h, MBI *m)
{
    Pic *c = h->cur;
    int a = h->mb_addr;
    for (int l = 0; l < 2; l++)
        for (int y = 0; y < 4; y++)
            for (int x = 0; x < 4; x++) {
                int intra = m->type & MB_INTRA;
                int r = intra ? -1 : h->ref_cache[l][CI(x, y)];
                if (r < 0) r = -1;
                if ((x & 1) == 0 && (y & 1) == 0) {
                    int b8 = (y >> 1) * 2 + (x >> 1);
                    c->refi[l][a * 4 + b8] = r;
                    c->refid[l][a * 4 + b8] = r >= 0 ? h->list[l][r]->serial * 4 + 3 : -1;
                }
                int16_t *mv = c->mv[l] + (a * 16 + y * 4 + x) * 2;
                mv[0] = r >= 0 ? h->mv_cache[l][CI(x, y)][0] : 0;
                mv[1] = r >= 0 ? h->mv_cache[l][CI(x, y)][1] : 0;
                m->mvd[l][y * 4 + x][0] = intra ? 0 : h->mvd_cache[l][CI(x, y)][0];
                m->mvd[l][y * 4 + x][1] = intra ? 0 : h->mvd_cache[l][CI(x, y)][1];
            }
    m->nzmask = 0;
    for (int y = 0; y < 4; y++)
        for (int x = 0; x < 4; x++) {
            m->nnz[y * 4 + x] = h->nnz_cache[0][CI(x, y)];
            if (h->nnz_cache[0][CI(x, y)]) m->nzmask |= 1 << (y * 4 + x);
        }
    if (h->t8x8)
        for (int b8 = 0; b8 < 4; b8++) {
            int msk = 0x33 << ((b8 >> 1) * 8 + (b8 & 1) * 2);
            if (m->nzmask & msk) m->nzmask |= msk;
        }
    for (int c2 = 0; c2 < 2; c2++)
        for (int k = 0; k < 4; k++) m->nnz[16 + c2 * 4 + k] = h->nnz_cache[1 + c2][CI(k & 1, k >> 1)];
    m->direct = 0;
    for (int b8 = 0; b8 < 4; b8++)
        if (h->direct_cache[CI((b8 & 1) * 2, (b8 >> 1) * 2)]) m->direct |= 1 << b8;
    m->t8x8 = h->t8x8;
    m->qp = h->mb_qp;
    m->qpc[0] = h->chroma_qp[0][h->mb_qp];
    m->qpc[1] = h->chroma_qp[1][h->mb_qp];
    m->dbidc = h->sh.dbidc;
    m->alpha = h->sh.alpha_off;
    m->beta = h->sh.beta_off;
}

/* =========================================================================== macroblocco (7.3.5) */
void inter_pred_mb(H *h, MBI *m);

int decode_mb(H *h, int skip)
{
    MBI *m = &h->mbi[h->mb_addr];
    int st = h->sh.slice_type;
    int cabac = h->p->cabac;
    memset(h->coef, 0, sizeof h->coef);
    memset(h->dc, 0, sizeof h->dc);
    h->t8x8 = 0;
    h->cbp = 0;
    m->cpm = 0;
    m->cbp = 0;
    m->dcf = 0;
    for (int i = 0; i < 16; i++) m->ipm[i] = -1;
    /* l'interno della cache: non disponibile finche' non decodificato */
    for (int l = 0; l < 2; l++)
        for (int y = 0; y < 4; y++)
            for (int x = 0; x < 4; x++) {
                h->ref_cache[l][CI(x, y)] = NA;
                h->mvd_cache[l][CI(x, y)][0] = h->mvd_cache[l][CI(x, y)][1] = 0;
            }
    for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) h->direct_cache[CI(x, y)] = 0;
    if (skip) {
        if (st == SL_B) {
            m->type = MB_SKIP | MB_DIRECT | MB_16x16;
            pred_direct(h, 15);
        } else {
            int mx, my;
            m->type = MB_SKIP | MB_16x16 | MB_P0L0;
            pred_pskip(h, &mx, &my);
            fill_rect8(h->ref_cache[0], 0, 0, 4, 4, 0);
            fill_mv(h->mv_cache[0], 0, 0, 4, 4, mx, my);
            fill_rect8(h->ref_cache[1], 0, 0, 4, 4, -1);
        }
        h->last_dqp = 0;
        memset(h->nnz_cache, 0, sizeof h->nnz_cache);
        for (int c = 0; c < 3; c++) for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) h->nnz_cache[c][CI(x, y)] = 0;
        inter_pred_mb(h, m);
        store_mb(h, m);
        return 0;
    }
    int t = read_mb_type(h);
    int it = -1;                /* tipo intra (numerazione delle fette I) */
    if (st == SL_I) it = t;
    else if (st == SL_P || st == SL_SP) { if (t >= 5) it = t - 5; }
    else if (t >= 23) it = t - 23;
    if (st == SL_SI) { if (t == 0) return -1; it = t - 1; }
    if (it > 25 || (st == SL_B && t > 48) || (st == SL_P && t > 30)) return -1;
    if (it == 25) {             /* I_PCM */
        m->type = MB_PCM;
        BR *b = &h->br;
        b->pos = (b->pos + 7) & ~7;
        Pic *c = h->cur;
        for (int y = 0; y < 16; y++) for (int x = 0; x < 16; x++)
            c->y[(h->mb_y * 16 + y) * c->stride + h->mb_x * 16 + x] = br_bits(b, 8);
        for (int pl = 0; pl < 2; pl++)
            for (int y = 0; y < 8; y++) for (int x = 0; x < 8; x++)
                (pl ? c->v : c->u)[(h->mb_y * 8 + y) * c->cstride + h->mb_x * 8 + x] = br_bits(b, 8);
        if (cabac) cabac_init_engine(h);
        for (int pl = 0; pl < 3; pl++) for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) h->nnz_cache[pl][CI(x, y)] = 16;
        m->dcf = 7;
        m->cbp = 0x2f;
        h->last_dqp = 0;
        store_mb(h, m);
        m->qp = 0;
        m->qpc[0] = h->chroma_qp[0][0];
        m->qpc[1] = h->chroma_qp[1][0];
        m->nzmask = 0xffff;
        return 0;
    }
    if (it >= 0) {
        if (it == 0) {
            m->type = MB_I4;
            if (h->p->transform_8x8_mode && read_t8x8(h)) { h->t8x8 = 1; m->type = MB_I8; }
            for (int i = 0; i < (h->t8x8 ? 4 : 16); i++) {
                int x, y;
                if (h->t8x8) { x = (i & 1) * 2; y = (i >> 1) * 2; }
                else { int b = blk_order[i]; x = b & 3; y = b >> 2; }
                int a = h->ipm_cache[CI(x - 1, y)], bb = h->ipm_cache[CI(x, y - 1)];
                int pred = a < 0 || bb < 0 ? 2 : MIN(a, bb);
                int mode = read_ipm(h, pred);
                if (h->t8x8) {
                    for (int k = 0; k < 4; k++) h->ipm_cache[CI(x + (k & 1), y + (k >> 1))] = mode, m->ipm[(y + (k >> 1)) * 4 + x + (k & 1)] = mode;
                } else { h->ipm_cache[CI(x, y)] = mode; m->ipm[y * 4 + x] = mode; }
            }
        } else {
            m->type = MB_I16;
            h->mb_type_i16_mode = (it - 1) % 4;
            h->cbp = ((it - 1) / 4 % 3) << 4 | (it >= 13 ? 15 : 0);
        }
        h->intra_chroma = read_chroma_mode(h);
        if (h->intra_chroma > 3) return -1;
        m->cpm = h->intra_chroma;
        for (int l = 0; l < 2; l++) fill_rect8(h->ref_cache[l], 0, 0, 4, 4, -1);
    } else {
        /* --- inter --- */
        int nparts, sub8 = 0;
        if (st == SL_B) {
            if (t == 0) m->type = MB_DIRECT | MB_16x16;
            else if (t == 22) m->type = MB_8x8;
            else m->type = b_types[t];
        } else {
            static const uint32_t pt[5] = {MB_16x16 | MB_P0L0, MB_16x8 | MB_P0L0 | MB_P1L0, MB_8x16 | MB_P0L0 | MB_P1L0,
                                           MB_8x8, MB_8x8 | MB_REF0};
            m->type = pt[t];
        }
        int nref[2] = {h->sh.num_ref_idx_active[0], h->sh.num_ref_idx_active[1]};
        int all8 = 1;               /* noSubMbPartSizeLessThan8x8Flag */
        if (m->type & MB_DIRECT) {
            pred_direct(h, 15);
            if (!h->s->direct_8x8_inference) all8 = 0;
        } else if (m->type & MB_8x8) {
            sub8 = 1;
            int dmask = 0;
            for (int i = 0; i < 4; i++) {
                h->sub_type[i] = read_sub_type(h);
                if (h->sub_type[i] > (st == SL_B ? 12 : 3)) return -1;
                if (st == SL_B && h->sub_type[i] == 0) {
                    dmask |= 1 << i;
                    if (!h->s->direct_8x8_inference) all8 = 0;
                } else if ((st == SL_B ? b_sub[h->sub_type[i]][0] : p_sub[h->sub_type[i]][0]) != 0) all8 = 0;
            }
            if (dmask) pred_direct(h, dmask);
            for (int l = 0; l < 2; l++)
                for (int i = 0; i < 4; i++) {
                    int x = (i & 1) * 2, y = (i >> 1) * 2;
                    if (dmask >> i & 1) continue;
                    int lists = st == SL_B ? b_sub[h->sub_type[i]][1] : p_sub[h->sub_type[i]][1];
                    int r = -1;
                    if (lists >> l & 1) r = nref[l] > 1 && !(m->type & MB_REF0) ? read_ref(h, l, x, y) : 0;
                    if (r >= nref[l] && r > 0) return -1;
                    fill_rect8(h->ref_cache[l], x, y, 2, 2, r);
                }
            for (int l = 0; l < 2; l++) {
                int8_t *rc = h->ref_cache[l];
                int save1 = rc[CI(2, 0)], save3 = rc[CI(2, 2)];
                rc[CI(2, 0)] = rc[CI(2, 2)] = NA;
                for (int i = 0; i < 4; i++) {
                    int x = (i & 1) * 2, y = (i >> 1) * 2;
                    if (i == 1) rc[CI(2, 0)] = save1;
                    if (i == 3) rc[CI(2, 2)] = save3;
                    if (dmask >> i & 1) continue;
                    int sub = st == SL_B ? b_sub[h->sub_type[i]][0] : p_sub[h->sub_type[i]][0];
                    int lists = st == SL_B ? b_sub[h->sub_type[i]][1] : p_sub[h->sub_type[i]][1];
                    if (!(lists >> l & 1)) continue;
                    int r = rc[CI(x, y)];
                    int n = sub == 0 ? 1 : sub == 3 ? 4 : 2;
                    for (int j = 0; j < n; j++) {
                        int sx = x, sy = y, w = 2, hh = 2;
                        if (sub == 1) { sy += j; hh = 1; }
                        else if (sub == 2) { sx += j; w = 1; }
                        else if (sub == 3) { sx += j & 1; sy += j >> 1; w = hh = 1; }
                        int mx, my;
                        pred_mv(h, l, r, sx, sy, w, 0, &mx, &my);
                        int dx = read_mvd(h, l, 0, sx, sy), dy = read_mvd(h, l, 1, sx, sy);
                        fill_mv(h->mv_cache[l], sx, sy, w, hh, mx + dx, my + dy);
                        fill_mvd(h->mvd_cache[l], sx, sy, w, hh, dx, dy);
                    }
                }
            }
        } else {
            nparts = m->type & MB_16x16 ? 1 : 2;
            for (int l = 0; l < 2; l++)
                for (int p = 0; p < nparts; p++) {
                    int x = 0, y = 0, w = 4, hh = 4;
                    if (m->type & MB_16x8) { y = 2 * p; hh = 2; }
                    if (m->type & MB_8x16) { x = 2 * p; w = 2; }
                    int r = -1;
                    if (m->type & ((p ? MB_P1L0 : MB_P0L0) << l)) r = nref[l] > 1 ? read_ref(h, l, x, y) : 0;
                    if (r >= nref[l] && r > 0) return -1;
                    fill_rect8(h->ref_cache[l], x, y, w, hh, r);
                }
            for (int l = 0; l < 2; l++)
                for (int p = 0; p < nparts; p++) {
                    int x = 0, y = 0, w = 4, hh = 4, shape = 0;
                    if (m->type & MB_16x8) { y = 2 * p; hh = 2; shape = 1 + p; }
                    if (m->type & MB_8x16) { x = 2 * p; w = 2; shape = 3 + p; }
                    if (!(m->type & ((p ? MB_P1L0 : MB_P0L0) << l))) continue;
                    int r = h->ref_cache[l][CI(x, y)], mx, my;
                    pred_mv(h, l, r, x, y, w, shape, &mx, &my);
                    int dx = read_mvd(h, l, 0, x, y), dy = read_mvd(h, l, 1, x, y);
                    fill_mv(h->mv_cache[l], x, y, w, hh, mx + dx, my + dy);
                    fill_mvd(h->mvd_cache[l], x, y, w, hh, dx, dy);
                }
        }
        (void)sub8;
        h->cbp = read_cbp(h, 0);
        if (h->cbp < 0) return -1;
        if ((h->cbp & 15) && h->p->transform_8x8_mode && all8) h->t8x8 = read_t8x8(h);
    }
    if (it == 0) {
        h->cbp = read_cbp(h, 1);
        if (h->cbp < 0) return -1;
    }
    m->cbp = h->cbp;
    if (m->type & MB_I8) m->t8x8 = 1;
    if (h->cbp || (m->type & MB_I16)) {
        int dq = read_dqp(h);
        if (dq < -26 || dq > 25) return -1;
        h->last_dqp = dq;
        h->mb_qp = (h->mb_qp + dq + 52) % 52;
        if (residual(h, m) < 0) return -1;
    } else {
        h->last_dqp = 0;
        for (int c = 0; c < 3; c++) for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) h->nnz_cache[c][CI(x, y)] = 0;
    }
    dequant(h, m);
    if (m->type & MB_INTRA) {
        recon_intra_luma(h, m);
        recon_intra_chroma(h);
    } else inter_pred_mb(h, m);
    add_residual(h, m);
    store_mb(h, m);
    return 0;
}

void mc_cache(H *h, int x, int y, int w, int ht)    /* x, y, w, h in blocchi 4x4 */
{
    int i = CI(x, y);
    mc_part(h, x * 4, y * 4, w * 4, ht * 4, h->ref_cache[0][i], h->ref_cache[1][i], h->mv_cache[0][i], h->mv_cache[1][i]);
}

void inter_pred_mb(H *h, MBI *m)
{
    int st = h->sh.slice_type, inf = h->s->direct_8x8_inference;
    if (m->type & MB_DIRECT) {
        for (int b8 = 0; b8 < 4; b8++) {
            int x = (b8 & 1) * 2, y = (b8 >> 1) * 2;
            if (inf) mc_cache(h, x, y, 2, 2);
            else for (int k = 0; k < 4; k++) mc_cache(h, x + (k & 1), y + (k >> 1), 1, 1);
        }
    } else if (m->type & MB_16x16) mc_cache(h, 0, 0, 4, 4);
    else if (m->type & MB_16x8) { mc_cache(h, 0, 0, 4, 2); mc_cache(h, 0, 2, 4, 2); }
    else if (m->type & MB_8x16) { mc_cache(h, 0, 0, 2, 4); mc_cache(h, 2, 0, 2, 4); }
    else
        for (int b8 = 0; b8 < 4; b8++) {
            int x = (b8 & 1) * 2, y = (b8 >> 1) * 2;
            int t = h->sub_type[b8];
            int sub = st == SL_B ? b_sub[t][0] : p_sub[t][0];
            if (st == SL_B && t == 0) sub = inf ? 0 : 3;
            if (sub == 0) mc_cache(h, x, y, 2, 2);
            else if (sub == 1) { mc_cache(h, x, y, 2, 1); mc_cache(h, x, y + 1, 2, 1); }
            else if (sub == 2) { mc_cache(h, x, y, 1, 2); mc_cache(h, x + 1, y, 1, 2); }
            else for (int k = 0; k < 4; k++) mc_cache(h, x + (k & 1), y + (k >> 1), 1, 1);
        }
}

/* =========================================================================== deblocking (8.7) */
int mv_bs(H *h, int mp, int bp, int mq, int bq)
{
    Pic *c = h->cur;
    int b8p = (bp >> 3) * 2 + ((bp & 3) >> 1), b8q = (bq >> 3) * 2 + ((bq & 3) >> 1);
    int rp0 = c->refid[0][mp * 4 + b8p], rp1 = c->refid[1][mp * 4 + b8p];
    int rq0 = c->refid[0][mq * 4 + b8q], rq1 = c->refid[1][mq * 4 + b8q];
    int16_t *p0 = c->mv[0] + (mp * 16 + bp) * 2, *p1 = c->mv[1] + (mp * 16 + bp) * 2;
    int16_t *q0 = c->mv[0] + (mq * 16 + bq) * 2, *q1 = c->mv[1] + (mq * 16 + bq) * 2;
#define DIFF(a, b) (iabs((a)[0] - (b)[0]) >= 4 || iabs((a)[1] - (b)[1]) >= 4)
    int np = (rp0 >= 0) + (rp1 >= 0), nq = (rq0 >= 0) + (rq1 >= 0);
    if (np != nq) return 1;
    if (np == 1) {
        int rp = rp0 >= 0 ? rp0 : rp1, rq = rq0 >= 0 ? rq0 : rq1;
        int16_t *mp_ = rp0 >= 0 ? p0 : p1, *mq_ = rq0 >= 0 ? q0 : q1;
        if (rp != rq) return 1;
        return DIFF(mp_, mq_);
    }
    if (np == 0) return 0;
    if (!((rp0 == rq0 && rp1 == rq1) || (rp0 == rq1 && rp1 == rq0))) return 1;
    if (rp0 != rp1) {
        if (rp0 == rq0) return DIFF(p0, q0) || DIFF(p1, q1);
        return DIFF(p0, q1) || DIFF(p1, q0);
    }
    return (DIFF(p0, q0) || DIFF(p1, q1)) && (DIFF(p0, q1) || DIFF(p1, q0));
#undef DIFF
}

void filter_line(uint8_t *p, int step, int bs, int alpha, int beta, int ia, int chroma)
{
    int p0 = p[-step], p1 = p[-2 * step], q0 = p[0], q1 = p[step];
    if (!(iabs(p0 - q0) < alpha && iabs(p1 - p0) < beta && iabs(q1 - q0) < beta)) return;
    int p2 = chroma ? 0 : p[-3 * step], q2 = chroma ? 0 : p[2 * step];
    if (bs < 4) {
        int tc0 = tc0_tab[ia][bs - 1];
        int ap = iabs(p2 - p0), aq = iabs(q2 - q0);
        int tc = chroma ? tc0 + 1 : tc0 + (ap < beta) + (aq < beta);
        int d = clip3(-tc, tc, (((q0 - p0) << 2) + (p1 - q1) + 4) >> 3);
        p[-step] = clip1(p0 + d);
        p[0] = clip1(q0 - d);
        if (!chroma) {
            if (ap < beta) p[-2 * step] = p1 + clip3(-tc0, tc0, (p2 + ((p0 + q0 + 1) >> 1) - (p1 << 1)) >> 1);
            if (aq < beta) p[step] = q1 + clip3(-tc0, tc0, (q2 + ((p0 + q0 + 1) >> 1) - (q1 << 1)) >> 1);
        }
    } else {
        if (chroma) {
            p[-step] = (2 * p1 + p0 + q1 + 2) >> 2;
            p[0] = (2 * q1 + q0 + p1 + 2) >> 2;
            return;
        }
        int ap = iabs(p2 - p0), aq = iabs(q2 - q0), p3 = p[-4 * step], q3 = p[3 * step];
        int strong = iabs(p0 - q0) < ((alpha >> 2) + 2);
        if (ap < beta && strong) {
            p[-step] = (p2 + 2 * p1 + 2 * p0 + 2 * q0 + q1 + 4) >> 3;
            p[-2 * step] = (p2 + p1 + p0 + q0 + 2) >> 2;
            p[-3 * step] = (2 * p3 + 3 * p2 + p1 + p0 + q0 + 4) >> 3;
        } else p[-step] = (2 * p1 + p0 + q1 + 2) >> 2;
        if (aq < beta && strong) {
            p[0] = (p1 + 2 * p0 + 2 * q0 + 2 * q1 + q2 + 4) >> 3;
            p[step] = (p0 + q0 + q1 + q2 + 2) >> 2;
            p[2 * step] = (2 * q3 + 3 * q2 + q1 + q0 + p0 + 4) >> 3;
        } else p[0] = (2 * q1 + q0 + p1 + 2) >> 2;
    }
}

void deblock_mb(H *h, int mb)
{
    MBI *m = &h->mbi[mb];
    if (m->dbidc == 1 || m->slice < 0) return;
    Pic *c = h->cur;
    int w = h->mb_w, mx = mb % w, my = mb / w;
    int st = c->stride, cs = c->cstride;
    uint8_t *Y = c->y + my * 16 * st + mx * 16;
    uint8_t *U = c->u + my * 8 * cs + mx * 8, *V = c->v + my * 8 * cs + mx * 8;
    for (int dir = 0; dir < 2; dir++) {
        int mbn = dir ? mb - w : mb - 1;
        int avail = dir ? my > 0 : mx > 0;
        if (avail && m->dbidc == 2 && h->mbi[mbn].slice != m->slice) avail = 0;
        int bs[4][4];
        for (int e = 0; e < 4; e++)
            for (int k = 0; k < 4; k++) {
                int bq = dir ? e * 4 + k : k * 4 + e;
                int mp = mb, bp;
                if (e == 0) {
                    if (!avail) { bs[e][k] = 0; continue; }
                    mp = mbn;
                    bp = dir ? 12 + k : k * 4 + 3;
                } else bp = dir ? bq - 4 : bq - 1;
                MBI *pm = &h->mbi[mp];
                int v;
                if ((m->type & MB_INTRA) || (pm->type & MB_INTRA)) v = e == 0 ? 4 : 3;
                else if ((m->nzmask >> bq & 1) || (pm->nzmask >> bp & 1)) v = 2;
                else v = mv_bs(h, mp, bp, mb, bq);
                bs[e][k] = v;
            }
        for (int e = 0; e < 4; e++) {
            if (e == 0 && !avail) continue;
            MBI *pm = e == 0 ? &h->mbi[mbn] : m;
            /* luma */
            if (!(m->t8x8 && (e & 1))) {
                int qp = (pm->qp + m->qp + 1) >> 1;
                int ia = clip3(0, 51, qp + m->alpha), ib = clip3(0, 51, qp + m->beta);
                int alpha = alpha_tab[ia], beta = beta_tab[ib];
                for (int i = 0; i < 16; i++) {
                    int b = bs[e][i >> 2];
                    if (!b) continue;
                    uint8_t *p = dir ? Y + e * 4 * st + i : Y + i * st + e * 4;
                    filter_line(p, dir ? st : 1, b, alpha, beta, ia, 0);
                }
            }
        }
        for (int e = 0; e < 4; e += 2) {
            if (e == 0 && !avail) continue;
            MBI *pm = e == 0 ? &h->mbi[mbn] : m;
            for (int pl = 0; pl < 2; pl++) {
                int qp = (pm->qpc[pl] + m->qpc[pl] + 1) >> 1;
                int ia = clip3(0, 51, qp + m->alpha), ib = clip3(0, 51, qp + m->beta);
                int alpha = alpha_tab[ia], beta = beta_tab[ib];
                uint8_t *C = pl ? V : U;
                for (int i = 0; i < 8; i++) {
                    int b = bs[e][i >> 1];
                    if (!b) continue;
                    uint8_t *p = dir ? C + (e / 2) * 4 * cs + i : C + i * cs + (e / 2) * 4;
                    filter_line(p, dir ? cs : 1, b, alpha, beta, ia, 1);
                }
            }
        }
    }
}

void deblock_picture(H *h)
{
    for (int mb = 0; mb < h->mbs; mb++) deblock_mb(h, mb);
}

/* bordo per la compensazione del moto: ripete i campioni dei lati (PADY luma, PADY/2 croma) */
void pad_plane(uint8_t *pl, int st, int w, int h, int pad)
{
    for (int y = 0; y < h; y++) {
        uint8_t *r = pl + y * st;
        memset(r - pad, r[0], pad);
        memset(r + w, r[w - 1], pad);
    }
    for (int y = 1; y <= pad; y++) {
        memcpy(pl - y * st - pad, pl - pad, w + 2 * pad);
        memcpy(pl + (h - 1 + y) * st - pad, pl + (h - 1) * st - pad, w + 2 * pad);
    }
}

void pad_picture(H *h, Pic *p)
{
    (void)h;
    pad_plane(p->y, p->stride, p->w, p->h, PADY);
    pad_plane(p->u, p->cstride, p->w / 2, p->h / 2, PADY / 2);
    pad_plane(p->v, p->cstride, p->w / 2, p->h / 2, PADY / 2);
}

/* =========================================================================== fetta */
int decode_slice(H *h)
{
    SH *sh = &h->sh;
    h->p = &h->pps[sh->pps_id];
    setup_dequant(h);
    if (sh->slice_type == SL_P || sh->slice_type == SL_SP || sh->slice_type == SL_B) {
        init_lists(h, sh);
        for (int l = 0; l < (sh->slice_type == SL_B ? 2 : 1); l++)
            for (int i = 0; i < h->list_len[l]; i++) if (!h->list[l][i]) return -1;
    }
    if (sh->slice_type == SL_B && h->p->weighted_bipred_idc == 2)
        for (int i = 0; i < h->list_len[0]; i++)
            for (int j = 0; j < h->list_len[1]; j++) {
                Pic *p0 = h->list[0][i], *p1 = h->list[1][j];
                int td = clip3(-128, 127, p1->poc - p0->poc), w = 32;
                if (td && p0->ref != 2 && p1->ref != 2) {
                    int tb = clip3(-128, 127, h->cur->poc - p0->poc);
                    int tx = (16384 + iabs(td / 2)) / td;
                    int dsf = clip3(-1024, 1023, (tb * tx + 32) >> 6);
                    if ((dsf >> 2) >= -64 && (dsf >> 2) <= 128) w = 64 - (dsf >> 2);
                }
                h->implicit_w[i][j] = w;
            }
    h->mb_qp = h->p->pic_init_qp + sh->qp_delta;
    if (h->mb_qp < 0 || h->mb_qp > 51) return -1;
    h->last_dqp = 0;
    int cabac = h->p->cabac, islice = sh->slice_type == SL_I || sh->slice_type == SL_SI;
    if (cabac) { cabac_init_ctx(h); cabac_init_engine(h); }
    int addr = sh->first_mb;
    if (addr >= h->mbs) return -1;
    int more = 1;
    while (more) {
        int skip = 0, run = 0;
        if (!islice && !cabac) {
            run = br_ue(&h->br);
            if (run > h->mbs - addr) return -1;
            while (run--) {
                h->mb_addr = addr; h->mb_x = addr % h->mb_w; h->mb_y = addr / h->mb_w;
                h->mbi[addr].slice = h->slice_num;
                fill_caches(h);
                decode_mb(h, 1);
                addr++;
            }
            if (!br_more(&h->br)) break;
            if (addr >= h->mbs) return -1;
        }
        h->mb_addr = addr; h->mb_x = addr % h->mb_w; h->mb_y = addr / h->mb_w;
        h->mbi[addr].slice = h->slice_num;
        fill_caches(h);
        if (!islice && cabac) {
            int inc = (h->mA && !(h->mA->type & MB_SKIP)) + (h->mB && !(h->mB->type & MB_SKIP));
            skip = cabac_decision(h, (sh->slice_type == SL_B ? 24 : 11) + inc);
        }
        if (decode_mb(h, skip) < 0) {
            fprintf(stderr, "h264: errore nel macroblocco %d\n", addr);
            return -1;
        }
        addr++;
        if (cabac) more = !cabac_terminate(h);
        else more = br_more(&h->br);
        if (more && addr >= h->mbs) return -1;
    }
    return 0;
}

/* stesso fotogramma della fetta precedente? (7.4.1.2.4) */
int new_picture(H *h, SH *a)
{
    if (!h->pic_started) return 1;
    SH *b = &h->sh0;
    SPS *s = &h->sps[h->pps[a->pps_id].sps_id];
    if (a->frame_num != b->frame_num || a->pps_id != b->pps_id || a->field_pic != b->field_pic ||
        a->bottom_field != b->bottom_field || (!a->nal_ref_idc) != (!b->nal_ref_idc) || a->idr != b->idr)
        return 1;
    if (s->poc_type == 0 && (a->poc_lsb != b->poc_lsb || a->delta_poc_bottom != b->delta_poc_bottom)) return 1;
    if (s->poc_type == 1 && (a->delta_poc[0] != b->delta_poc[0] || a->delta_poc[1] != b->delta_poc[1])) return 1;
    if (a->idr && a->idr_pic_id != b->idr_pic_id) return 1;
    return 0;
}

int decode_nal(H *h, const uint8_t *d, int64_t n)
{
    if (n < 1) return 0;
    int nri = (d[0] >> 5) & 3, nut = d[0] & 31;
    nal_unescape(h, d + 1, n - 1);
    switch (nut) {
    case 1: case 5: {
        SH sh;
        if (parse_slice_header(h, &sh, nut, nri) < 0) return -1;
        if (sh.redundant_pic_cnt > 0) return 0;
        if (h->pps[sh.pps_id].sps_id != h->sps_id_active && h->pic_started) finish_picture(h);
        if (sh.field_pic || h->sps[h->pps[sh.pps_id].sps_id].mbaff) {
            fprintf(stderr, "h264: interlacciato non gestito\n");
            return -1;
        }
        if (new_picture(h, &sh)) {
            finish_picture(h);
            start_picture(h, &sh);
        } else h->slice_num++;
        h->sh = sh;
        if (h->pps[sh.pps_id].sps_id != h->sps_id_active) return -1;
        return decode_slice(h);
    }
    case 7: return parse_sps(h);
    case 8: return parse_pps(h);
    case 9: case 10: case 11:
        finish_picture(h);
        return 0;
    default: return 0;
    }
}

/* =========================================================================== API */
H *h264_new(void)
{
    init_tables();
    H *h = zalloc(sizeof(H));
    h->prev_ref_frame_num = -1;
    h->max_long_term_idx = -1;
    h->sps_id_active = -1;
    return h;
}

void release_held(H *h)
{
    for (int i = 0; i < MAXPIC; i++) if (h->pics[i].held == 2) h->pics[i].held = 0;
}

/* data: flusso Annex B (con codici d'inizio) o unita' con lunghezze di 4 byte se flags & 2;
   flags & 1: i dati sono un'unita' d'accesso completa (la figura si chiude subito) */
int h264_decode(H *h, const uint8_t *data, int64_t len, int64_t pts, int flags)
{
    release_held(h);
    h->pts = pts;
    int err = 0;
    if (flags & 2) {
        int64_t i = 0;
        while (i + 4 <= len) {
            int64_t n = ((int64_t)data[i] << 24) | (data[i + 1] << 16) | (data[i + 2] << 8) | data[i + 3];
            i += 4;
            if (n > len - i) break;
            if (decode_nal(h, data + i, n) < 0) err = -1;
            i += n;
        }
    } else {
        int64_t i = 0, start = -1;
        while (i + 2 < len) {
            if (data[i] == 0 && data[i + 1] == 0 && data[i + 2] == 1) {
                if (start >= 0) {
                    int64_t e = i;
                    while (e > start && data[e - 1] == 0) e--;
                    if (decode_nal(h, data + start, e - start) < 0) err = -1;
                }
                i += 3;
                start = i;
            } else i++;
        }
        if (start >= 0 && decode_nal(h, data + start, len - start) < 0) err = -1;
    }
    if (flags & 1) finish_picture(h);
    return err;
}

Pic *h264_frame(H *h)
{
    if (!h->outq_n) return 0;
    Pic *p = h->outq[h->outq_r];
    h->outq_r = (h->outq_r + 1) % MAXPIC;
    h->outq_n--;
    p->held = 2;
    return p;
}

void h264_flush(H *h)
{
    finish_picture(h);
    while (bump(h)) {}
}

void h264_free(H *h)
{
    for (int i = 0; i < MAXPIC; i++) pic_release_mem(&h->pics[i]);
    free(h->mbi);
    free(h->rbsp);
    free(h);
}

#ifndef NOMAIN
/* h264c in.h264 out.yuv: scrive i fotogrammi in I420 (ritagliati) nell'ordine di uscita */
void write_frames(H *h, FILE *o, int *n)
{
    Pic *p;
    while ((p = h264_frame(h))) {
        for (int y = 0; y < p->crop_h; y++) fwrite(p->y + (p->crop_t + y) * p->stride + p->crop_l, 1, p->crop_w, o);
        for (int pl = 0; pl < 2; pl++)
            for (int y = 0; y < p->crop_h / 2; y++)
                fwrite((pl ? p->v : p->u) + (p->crop_t / 2 + y) * p->cstride + p->crop_l / 2, 1, p->crop_w / 2, o);
        (*n)++;
    }
}

int main(int argc, char **argv)
{
    if (argc < 3) { fprintf(stderr, "uso: h264c in.h264 out.yuv\n"); return 2; }
    FILE *f = fopen(argv[1], "rb");
    if (!f) return 2;
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    fseek(f, 0, SEEK_SET);
    uint8_t *d = malloc(n + 8);
    if (fread(d, 1, n, f) != (size_t)n) return 2;
    fclose(f);
    FILE *o = fopen(argv[2], "wb");
    H *h = h264_new();
    int frames = 0, err = 0;
    /* NAL per NAL, cosi' le figure si chiudono all'inizio della successiva */
    long i = 0, start = -1;
    while (i + 2 < n) {
        if (d[i] == 0 && d[i + 1] == 0 && d[i + 2] == 1) {
            if (start >= 0) {
                long e = i;
                while (e > start && d[e - 1] == 0) e--;
                if (h264_decode(h, d + start - 3, e - start + 3, 0, 0) < 0) err = 1;
                write_frames(h, o, &frames);
            }
            i += 3;
            start = i;
        } else i++;
    }
    if (start >= 0 && h264_decode(h, d + start - 3, n - start + 3, 0, 0) < 0) err = 1;
    h264_flush(h);
    write_frames(h, o, &frames);
    fclose(o);
    fprintf(stderr, "%d fotogrammi%s\n", frames, err ? " (con errori)" : "");
    h264_free(h);
    return err;
}
#endif
