/* h264c.h: stato del decodificatore H.264 (modello C dell'assembly girino/h264.asm).
   Tutto lo stato sta in una struttura H (una per decodificatore); le strutture usano solo
   interi e puntatori, cosi' l'assembly le raggiunge con gli scostamenti generati. */
#include <stdint.h>
#include <stddef.h>

#define MAXPIC 40               /* fotogrammi nella riserva (DPB + corrente + in uscita) */
#define MAXREF 33               /* voci di una lista di riferimenti (32 + 1 per la modifica) */
#define PADY 48                 /* bordo del luma (il croma ha la meta') */

typedef struct {                /* lettore di bit (RBSP senza byte di emulazione) */
    const uint8_t *buf;
    int64_t pos;                /* bit letti */
    int64_t end;                /* posizione del bit di stop (rbsp_stop_one_bit) */
} BR;

typedef struct {
    int32_t valid, profile_idc, level_idc, chroma_format_idc;
    int32_t bit_depth_luma, bit_depth_chroma, transform_bypass;
    int32_t log2_max_frame_num, poc_type, log2_max_poc_lsb, delta_pic_order_always_zero;
    int32_t offset_for_non_ref_pic, offset_for_top_to_bottom_field, num_ref_frames_in_poc_cycle;
    int32_t max_num_ref_frames, gaps_allowed, mb_width, mb_height, frame_mbs_only, mbaff;
    int32_t direct_8x8_inference;
    int32_t crop_left, crop_right, crop_top, crop_bottom;   /* in campioni di luma */
    int32_t bitstream_restriction, num_reorder_frames, max_dec_frame_buffering;
    int32_t scaling_present;                /* seq_scaling_matrix_present_flag */
    int32_t sl_present[8];                  /* 0 = assente, 1 = letta, 2 = predefinita */
    int32_t offset_for_ref_frame[256];
    uint8_t sl4[6][16], sl8[2][64];         /* in ordine zigzag */
} SPS;

typedef struct {
    int32_t valid, sps_id, cabac, bottom_field_pic_order_in_frame_present, num_slice_groups;
    int32_t num_ref_idx_default[2], weighted_pred, weighted_bipred_idc;
    int32_t pic_init_qp, pic_init_qs, chroma_qp_index_offset, second_chroma_qp_index_offset;
    int32_t deblocking_filter_control_present, constrained_intra_pred, redundant_pic_cnt_present;
    int32_t transform_8x8_mode, scaling_present;
    int32_t sl_present[8];
    uint8_t sl4[6][16], sl8[2][64];
} PPS;

typedef struct Pic {            /* un fotogramma della riserva */
    uint8_t *y, *u, *v;         /* origine dei piani (dentro il bordo) */
    uint8_t *mem;               /* memoria dei piani */
    int16_t *mv[2];             /* [mb*16 + blocco 4x4 in raster] [2] */
    int8_t *refi[2];             /* [mb*4 + blocco 8x8] indice di riferimento (-1 = non usato) */
    int32_t *refid[2];          /* [mb*4 + blocco 8x8] identita' del fotogramma riferito */
    int64_t pts;
    int32_t stride, cstride, w, h, cap;
    int32_t used;               /* 0 = libero */
    int32_t ref;                /* 0 = non riferimento, 1 = breve termine, 2 = lungo termine */
    int32_t output;             /* 1 = da mostrare */
    int32_t held;               /* 1 = consegnato al chiamante (fino al prossimo h264_decode) */
    int32_t poc, top_poc, bottom_poc;
    int32_t frame_num, frame_num_wrap, long_term_idx;
    int32_t serial;             /* numero d'ordine unico (identita' per deblocking e direct) */
    int32_t nonexist, idr, mmco5;
    int32_t crop_l, crop_t, crop_w, crop_h;
} Pic;

typedef struct {                /* un macroblocco della figura corrente */
    uint32_t type;
    int32_t slice;              /* numero della fetta (-1 = non ancora decodificato) */
    uint8_t qp, qpc[2], cbp;    /* cbp: bit 0-3 luma, 4-5 croma */
    uint8_t t8x8, cpm, dcf, direct;  /* dcf: coded_block_flag dei DC (bit 0 Y, 1 Cb, 2 Cr) */
    int8_t dbidc, alpha, beta, pad;
    uint16_t nzmask;            /* blocchi 4x4 di luma con coefficienti (per il deblocking) */
    uint16_t pad2;
    int8_t ipm[16];             /* modi intra 4x4/8x8 (raster), -1 se non NxN */
    uint8_t nnz[24];            /* TotalCoeff: luma raster 16, Cb 4, Cr 4 */
    uint8_t mvd[2][16][2];      /* |mvd| (CABAC) */
} MBI;

typedef struct {
    int32_t first_mb, slice_type, pps_id, frame_num, field_pic, bottom_field, idr_pic_id;
    int32_t poc_lsb, delta_poc_bottom, delta_poc[2], redundant_pic_cnt, direct_spatial;
    int32_t num_ref_idx_active[2], cabac_init_idc, qp_delta, sp_for_switch, qs_delta;
    int32_t dbidc, alpha_off, beta_off, idr, nal_ref_idc, nal_unit_type;
    int32_t long_term_reference_flag, adaptive_marking, no_output_of_prior_pics;
    int32_t n_mmco, n_mod[2];
    int32_t mod[2][40][2];      /* modifica delle liste: idc, valore */
    int32_t mmco[66][3];        /* operazione, valore 1, valore 2 */
    int32_t luma_log2_wd, chroma_log2_wd;
    int16_t wt[2][32][3][2];    /* [lista][rif][Y,Cb,Cr][peso, scostamento] */
    int32_t wflag[2][32];       /* peso esplicito presente (luma o croma) */
} SH;

typedef struct H {
    /* --- lettura --- */
    BR br;
    uint8_t *rbsp;              /* NAL senza byte di emulazione */
    int64_t rbsp_cap;
    /* --- CABAC --- */
    uint32_t c_range, c_off;
    uint8_t ctx[460];
    /* --- parametri --- */
    SPS sps[32];
    PPS pps[256];
    SPS *s;                     /* SPS attivo */
    PPS *p;                     /* PPS della fetta corrente */
    SH sh;
    SH sh0;                     /* prima fetta della figura corrente */
    int32_t slice_num, mb_w, mb_h, mbs, width, height;
    int32_t chroma_qp[2][52];   /* QPc dalla tabella 8-15 con gli scostamenti del PPS */
    int32_t dq4[6][52][16];     /* LevelScale4x4 << (qp/6), raster */
    int32_t dq8[2][52][64];
    /* --- figura corrente --- */
    Pic pics[MAXPIC];
    Pic *cur;
    MBI *mbi;                   /* [mbs] */
    int32_t pic_started, cur_serial, have_pts;
    int64_t pts, next_pts;
    int32_t poc_msb_prev, poc_lsb_prev, frame_num_offset_prev, prev_frame_num;
    int32_t prev_ref_frame_num, prev_mmco5, prev_ref_bottom, prev_ref_top_poc;
    int32_t cur_msb, cur_fno, sps_id_active;
    int32_t max_long_term_idx;  /* -1 = nessuno */
    int32_t max_frame_num, dpb_size, reorder;
    Pic *list[2][MAXREF];
    int32_t list_len[2];
    int32_t implicit_w[32][32]; /* peso w0 implicito (w1 = 64 - w0) */
    int32_t dist_scale[32];     /* direct temporale */
    /* --- uscita --- */
    Pic *outq[MAXPIC];
    int32_t outq_n, outq_r;
    /* --- macroblocco corrente --- */
    int32_t mb_x, mb_y, mb_addr, mb_type, mb_qp, last_dqp, skip_run, prev_skip;
    int32_t cbp, t8x8, intra_chroma, mb_field, mb_type_i16_mode;
    int32_t sub_type[4];
    int32_t ref_cache_ok;
    uint32_t avail;             /* bit 0 A (sinistra), 1 B (sopra), 2 C (sopra a destra), 3 D (sopra a sinistra) */
    MBI *mA, *mB, *mC, *mD;
    /* cache dei vicini: indice 8*(y+1) + x+1, x in -1..4, y in -1..3 */
    int8_t ref_cache[2][40];
    int16_t mv_cache[2][40][2];
    uint8_t mvd_cache[2][40][2];
    int8_t direct_cache[40];
    int8_t ipm_cache[40];
    uint8_t nnz_cache[3][40];   /* luma e croma (il croma usa x, y in -1..1) */
    int32_t refid_cache[2][40];
    int16_t coef[16 * 16 + 2 * 4 * 16];   /* luma raster di blocchi 4x4 (o 8x8), poi Cb, Cr */
    int16_t dc[3][16];
    uint32_t cmask;             /* blocchi con coefficienti: bit 0-15 luma, 16-19 Cb, 20-23 Cr */
    uint8_t pred_tmp[2][16 * 16 + 2 * 8 * 8];  /* predizioni delle due liste */
    int32_t nal_len;            /* byte del prefisso di lunghezza dei NAL (avcC; 0 = 4) */
} H;

/* API */
H *h264_new(void);
int h264_decode(H *h, const uint8_t *data, int64_t len, int64_t pts, int flags);
int h264_avcc(H *h, const uint8_t *data, int64_t len);
Pic *h264_frame(H *h);
void h264_flush(H *h);
void h264_free(H *h);
