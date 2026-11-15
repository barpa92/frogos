/* vp9c.h: stato del decodificatore VP9 (modello C dell'assembly). Tutto lo stato sta in una
   struttura V9 cosi' l'assembly lo raggiunge con gli scostamenti generati (vp9off.inc). */
#include <stdint.h>
#include <stddef.h>

typedef struct {                /* decodificatore booleano a finestra di 64 bit */
    const uint8_t *buf, *end;
    uint64_t value;             /* bit allineati in alto */
    int32_t count;              /* bit validi oltre gli 8 in uso */
    uint32_t range;
} BD;

typedef struct {                /* un fotogramma della riserva */
    uint8_t *p[3];
    int32_t stride, cstride;    /* passi luma e croma */
    int32_t w, h;
    int32_t refs;               /* quanti lo usano (riferimenti, corrente, mostrato) */
    int32_t cap;                /* byte allocati per il luma */
} Buf;

typedef struct {                /* informazioni di un blocco 8x8 (64 byte) */
    uint8_t skip, tx_size, mi_size, y_mode;
    uint8_t seg_id, interp, uv_mode, pad0;
    int8_t ref[2];
    uint8_t pad1[2];
    uint8_t sub_modes[4];
    int16_t mv[2][4][2];        /* [lista][sottoblocco][riga, colonna]; mv[l][3] = Mvs */
    uint8_t pad2[16];
} MI;

typedef struct {                /* probabilita' (tranne tx e skip) */
    uint8_t coef[4][2][2][6][6][3];
    uint8_t inter_mode[7][3];
    uint8_t interp_filter[4][2];
    uint8_t is_inter[4];
    uint8_t comp_mode[5];
    uint8_t single_ref[5][2];
    uint8_t comp_ref[5];
    uint8_t y_mode[4][9];
    uint8_t uv_mode[10][9];
    uint8_t partition[16][3];
    uint8_t mv_joint[3];
    uint8_t mv_sign[2];
    uint8_t mv_class[2][10];
    uint8_t mv_class0_bit[2];
    uint8_t mv_bits[2][10];
    uint8_t mv_class0_fr[2][2][3];
    uint8_t mv_fr[2][3];
    uint8_t mv_class0_hp[2];
    uint8_t mv_hp[2];
    uint8_t pad[3];
} FC;

typedef struct {
    uint8_t tx[4][2][3];        /* [maxTxSize][ctx][nodo] */
    uint8_t skip[3];
    uint8_t pad[1];
} FC2;

typedef struct {
    uint32_t intra_mode[4][10], uv_mode[10][10], partition[16][4], interp_filter[4][3],
        inter_mode[7][4], tx_size[4][2][4], is_inter[4][2], comp_mode[5][2],
        single_ref[5][2][2], comp_ref[5][2], skip[3][2], mv_joint[4], mv_sign[2][2],
        mv_class[2][11], mv_class0_bit[2][2], mv_class0_fr[2][2][4], mv_class0_hp[2][2],
        mv_bits[2][10][2], mv_fr[2][4], mv_hp[2][2];
    uint32_t token[4][2][2][6][6][4];     /* [..][ZERO, ONE, >=TWO, -] */
    uint32_t more_coefs[4][2][2][6][6][2];
} CNT;

#define NBUF 12
#define MAXCOLS 4096            /* larghezza massima in pixel */
#define MAXMIC (MAXCOLS / 8 + 16)

typedef struct {
    BD bd;
    /* lettura dei bit dell'intestazione */
    const uint8_t *hbuf;
    uint64_t hpos, hlen;
    /* intestazione */
    int32_t profile, show_existing, show_idx, frame_type, last_frame_type, show_frame,
        error_res, intra_only, intra, reset_ctx, refresh_flags, ref_idx[3], sign_bias[4],
        allow_hp, interp_filter, refresh_ctx, parallel, ctx_idx, subx, suby, bitdepth;
    int32_t width, height, mi_cols, mi_rows, sb_cols, sb_rows;
    int32_t lf_level, lf_sharp, lf_delta_en, lf_delta_upd, lf_ref[4], lf_mode[2];
    int32_t base_q, dq_ydc, dq_uvdc, dq_uvac, lossless;
    int32_t seg_en, seg_map, seg_temporal, seg_abs, seg_feat_en[8][4], seg_feat[8][4];
    uint8_t seg_tree[8], seg_pred[4];
    int32_t tile_cols_log2, tile_rows_log2, header_size;
    int32_t tx_mode, ref_mode, comp_fixed, comp_var[2];
    int32_t use_prev_mvs, last_w, last_h, last_show, first_size;
    int32_t ref_w[8], ref_h[8];
    int32_t lvl[8][4][2];
    int32_t yq[8][2], uvq[8][2];  /* [segmento][dc, ac] */
    /* fotogrammi */
    Buf bufs[NBUF];
    int32_t cur, shown, store[8];
    /* informazioni dei blocchi */
    MI *mi, *prev_mi;           /* [mi_rows][mi_stride] */
    int32_t mi_stride, mi_cap;
    uint8_t *prev_seg, *cur_seg; /* PrevSegmentIds, SegmentIds */
    /* contesti */
    uint8_t above_nz[3][MAXMIC * 2], left_nz[3][16 * 2 + 16];
    uint8_t above_part[MAXMIC], left_part[16];
    uint8_t above_seg[MAXMIC], left_seg[16];
    /* blocco corrente */
    int32_t mi_row, mi_col, mi_size, avail_u, avail_l, row_start, row_end, col_start, col_end;
    int32_t segment_id, skip, tx_size, is_inter, y_mode, uv_mode, interp, ref_frame[2];
    uint8_t sub_modes[4];
    int32_t eob_total, tx_type;
    int32_t left_ref[2], above_ref[2], left_intra, above_intra, left_single, above_single;
    int32_t mv[2][2], block_mvs[2][4][2], nearest[2][2], near[2][2], best[2][2];
    int32_t ref_list[2][2], ref_count, cand_mv[2][2], cand_frame[2], mode_ctx[4], use_hp;
    int32_t *coef;              /* 1024 coefficienti dequantizzati */
    uint8_t *token_cache;       /* 1024 */
    /* probabilita' */
    FC fc, saved[4];
    FC2 fc2, saved2[4];
    CNT cnt;
    /* uscita */
    int32_t out_w, out_h;
} V9;

extern V9 V;
