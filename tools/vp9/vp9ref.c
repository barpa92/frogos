/* vp9ref.c: decodificatore VP9 (profilo 0) scritto direttamente dalla specifica
   "VP9 Bitstream & Decoding Process Specification v0.6". Solo strumento di sviluppo:
   serve da riferimento per la traduzione in assembly.
   Uso: vp9ref in.ivf out.yuv  (scrive i fotogrammi mostrati in I420) */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

enum { KEY_FRAME = 0, NON_KEY_FRAME = 1 };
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
enum { MV_CLASS_0, MV_CLASS_1, MV_CLASS_2, MV_CLASS_3, MV_CLASS_4, MV_CLASS_5, MV_CLASS_6,
       MV_CLASS_7, MV_CLASS_8, MV_CLASS_9, MV_CLASS_10 };
enum { SINGLE_REFERENCE, COMPOUND_REFERENCE, REFERENCE_MODE_SELECT };
enum { BOTH_ZERO, ZERO_PLUS_PREDICTED, BOTH_PREDICTED, NEW_PLUS_NON_INTRA, BOTH_NEW,
       INTRA_PLUS_NON_INTRA, BOTH_INTRA, INVALID_CASE = 9 };
#define CS_BT_601 1
#define CS_RGB 7
#define REFS_PER_FRAME 3
#define MV_FR_SIZE 4
#define MVREF_NEIGHBOURS 8
#define BLOCK_SIZE_GROUPS 4
#define BLOCK_SIZES 13
#define PARTITION_CONTEXTS 16
#define MI_SIZE 8
#define MIN_TILE_WIDTH_B64 4
#define MAX_TILE_WIDTH_B64 64
#define MAX_MV_REF_CANDIDATES 2
#define NUM_REF_FRAMES 8
#define MAX_REF_FRAMES 4
#define IS_INTER_CONTEXTS 4
#define COMP_MODE_CONTEXTS 5
#define REF_CONTEXTS 5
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
#define MAX_MODE_LF_DELTAS 2
#define COMPANDED_MVREF_THRESH 8
#define MAX_LOOP_FILTER 63
#define REF_SCALE_SHIFT 14
#define SUBPEL_BITS 4
#define SUBPEL_SHIFTS 16
#define SUBPEL_MASK 15
#define MV_BORDER 128
#define INTERP_EXTEND 4
#define BORDERINPIXELS 160
#define MAX_UPDATE_FACTOR 128
#define COUNT_SAT 20

#include "tab.h"

static int Abs(int x) { return x < 0 ? -x : x; }
static int Min(int a, int b) { return a < b ? a : b; }
static int Max(int a, int b) { return a > b ? a : b; }
static int Clip3(int x, int y, int z) { return z < x ? x : (z > y ? y : z); }
static int BitDepth = 8;
static int Clip1(int x) { return Clip3(0, (1 << BitDepth) - 1, x); }
static int Round2(int x, int n) { if (n == 0) return x; return (x + (1 << (n - 1))) >> n; }
static int64_t Round2l(int64_t x, int n) { return (x + ((int64_t)1 << (n - 1))) >> n; }

/* ---- lettura dei bit ---- */
static const uint8_t *bs;
static size_t bpos, bsize_bytes;
static int rbit(void) {
    int b = 0;
    if ((bpos >> 3) < bsize_bytes) b = (bs[bpos >> 3] >> (7 - (bpos & 7))) & 1;
    bpos++;
    return b;
}
static int f(int n) { int x = 0; for (int i = 0; i < n; i++) x = 2 * x + rbit(); return x; }
static int s_(int n) { int v = f(n); return f(1) ? -v : v; }

/* ---- decodificatore booleano (9.2) ---- */
static int BoolValue, BoolRange, BoolMaxBits;
static int read_bool(int p) {
    int split = 1 + (((BoolRange - 1) * p) >> 8), b;
    if (BoolValue < split) { BoolRange = split; b = 0; }
    else { BoolRange -= split; BoolValue -= split; b = 1; }
    while (BoolRange < 128) {
        int nb = 0;
        if (BoolMaxBits > 0) { nb = rbit(); BoolMaxBits--; }
        BoolRange *= 2;
        BoolValue = (BoolValue << 1) + nb;
    }
    return b;
}
static void init_bool(int sz) {
    BoolValue = f(8); BoolRange = 255; BoolMaxBits = 8 * sz - 8;
    read_bool(128);
}
static void exit_bool(void) { bpos += BoolMaxBits; BoolMaxBits = 0; }
static int L(int n) { int x = 0; for (int i = 0; i < n; i++) x = 2 * x + read_bool(128); return x; }
static int read_tree(const int *tree, const int *probs) {
    int n = 0;
    do { n = tree[n + read_bool(probs[n >> 1])]; } while (n > 0);
    return -n;
}

/* ---- tabelle di probabilità ---- */
typedef struct {
    int coef_probs[4][2][2][6][6][3];
    int inter_mode_probs[7][3];
    int interp_filter_probs[4][2];
    int is_inter_prob[4];
    int comp_mode_prob[5];
    int single_ref_prob[5][2];
    int comp_ref_prob[5];
    int y_mode_probs[4][9];
    int uv_mode_probs[10][9];
    int partition_probs[16][3];
    int mv_joint_probs[3];
    int mv_sign_prob[2];
    int mv_class_probs[2][10];
    int mv_class0_bit_prob[2];
    int mv_bits_prob[2][10];
    int mv_class0_fr_probs[2][2][3];
    int mv_fr_probs[2][3];
    int mv_class0_hp_prob[2];
    int mv_hp_prob[2];
} FC;
typedef struct { int tx_probs[4][2][3]; int skip_prob[3]; } FC2;
static FC fc, savedFC[4];
static FC2 fc2, savedFC2[4];

static struct {
    int intra_mode[4][10], uv_mode[10][10], partition[16][4], interp_filter[4][3],
        inter_mode[7][4], tx_size[4][2][4], is_inter[4][2], comp_mode[5][2],
        single_ref[5][2][2], comp_ref[5][2], skip[3][2], mv_joint[4], mv_sign[2][2],
        mv_class[2][11], mv_class0_bit[2][2], mv_class0_fr[2][2][4], mv_class0_hp[2][2],
        mv_bits[2][10][2], mv_fr[2][4], mv_hp[2][2], token[4][2][2][6][6][3],
        more_coefs[4][2][2][6][6][2];
} cnt;

static void setup_default_probs(void) {
    memcpy(fc.coef_probs, default_coef_probs, sizeof fc.coef_probs);
    memcpy(fc.inter_mode_probs, default_inter_mode_probs, sizeof fc.inter_mode_probs);
    memcpy(fc.interp_filter_probs, default_interp_filter_probs, sizeof fc.interp_filter_probs);
    memcpy(fc.is_inter_prob, default_is_inter_prob, sizeof fc.is_inter_prob);
    memcpy(fc.comp_mode_prob, default_comp_mode_prob, sizeof fc.comp_mode_prob);
    memcpy(fc.single_ref_prob, default_single_ref_prob, sizeof fc.single_ref_prob);
    memcpy(fc.comp_ref_prob, default_comp_ref_prob, sizeof fc.comp_ref_prob);
    memcpy(fc.y_mode_probs, default_y_mode_probs, sizeof fc.y_mode_probs);
    memcpy(fc.uv_mode_probs, default_uv_mode_probs, sizeof fc.uv_mode_probs);
    memcpy(fc.partition_probs, default_partition_probs, sizeof fc.partition_probs);
    memcpy(fc.mv_joint_probs, default_mv_joint_probs, sizeof fc.mv_joint_probs);
    memcpy(fc.mv_sign_prob, default_mv_sign_prob, sizeof fc.mv_sign_prob);
    memcpy(fc.mv_class_probs, default_mv_class_probs, sizeof fc.mv_class_probs);
    memcpy(fc.mv_class0_bit_prob, default_mv_class0_bit_prob, sizeof fc.mv_class0_bit_prob);
    memcpy(fc.mv_bits_prob, default_mv_bits_prob, sizeof fc.mv_bits_prob);
    memcpy(fc.mv_class0_fr_probs, default_mv_class0_fr_probs, sizeof fc.mv_class0_fr_probs);
    memcpy(fc.mv_fr_probs, default_mv_fr_probs, sizeof fc.mv_fr_probs);
    memcpy(fc.mv_class0_hp_prob, default_mv_class0_hp_prob, sizeof fc.mv_class0_hp_prob);
    memcpy(fc.mv_hp_prob, default_mv_hp_prob, sizeof fc.mv_hp_prob);
    memcpy(fc2.tx_probs, default_tx_probs, sizeof fc2.tx_probs);
    memcpy(fc2.skip_prob, default_skip_prob, sizeof fc2.skip_prob);
}

/* ---- stato del fotogramma ---- */
static int Profile, show_existing_frame, frame_to_show_map_idx, frame_type, LastFrameType,
    show_frame, error_resilient_mode, intra_only, FrameIsIntra, reset_frame_context,
    refresh_frame_flags, ref_frame_idx[3], ref_frame_sign_bias[4], allow_high_precision_mv,
    interpolation_filter, refresh_frame_context, frame_parallel_decoding_mode,
    frame_context_idx, color_space, color_range, subsampling_x, subsampling_y;
static int FrameWidth, FrameHeight, MiCols, MiRows, Sb64Cols, Sb64Rows;
static int loop_filter_level, loop_filter_sharpness, loop_filter_delta_enabled,
    loop_filter_delta_update, loop_filter_ref_deltas[4], loop_filter_mode_deltas[2];
static int base_q_idx, delta_q_y_dc, delta_q_uv_dc, delta_q_uv_ac, Lossless;
static int segmentation_enabled, segmentation_update_map, segmentation_tree_probs[7],
    segmentation_pred_prob[3], segmentation_temporal_update, segmentation_update_data,
    segmentation_abs_or_delta_update, FeatureEnabled[8][4], FeatureData[8][4];
static int tile_cols_log2, tile_rows_log2, header_size_in_bytes;
static int tx_mode, reference_mode, CompFixedRef, CompVarRef[2];
static int UsePrevFrameMvs, LastWidth, LastHeight, LastShowFrame, first_size = 1;
static int RefFrameWidth[8], RefFrameHeight[8];

/* fotogrammi */
typedef struct { int w, h, stride, cstride, ah, cah; uint8_t *p[3]; } Frame;
static Frame Cur, FrameStore[8];

/* matrici per posizione (8x8) */
#define MAXC 520
#define MAXR 520
#define IX(r, c) ((r) * MAXC + (c))
static uint8_t Skips[MAXR * MAXC], TxSizes[MAXR * MAXC], MiSizes[MAXR * MAXC],
    YModes[MAXR * MAXC], SegmentIds[MAXR * MAXC], PrevSegmentIds[MAXR * MAXC],
    InterpFilters[MAXR * MAXC], SubModes[MAXR * MAXC][4];
static int8_t RefFrames[MAXR * MAXC][2], PrevRefFrames[MAXR * MAXC][2];
static int16_t Mvs[MAXR * MAXC][2][2], PrevMvs[MAXR * MAXC][2][2], SubMvs[MAXR * MAXC][2][4][2];

static uint8_t AboveNonzeroContext[3][MAXC * 2 + 64], LeftNonzeroContext[3][MAXR * 2 + 64];
static uint8_t AbovePartitionContext[MAXC + 64], LeftPartitionContext[MAXR + 64];
static uint8_t AboveSegPredContext[MAXC + 64], LeftSegPredContext[MAXR + 64];

/* blocco corrente */
static int MiRow, MiCol, MiSize, AvailU, AvailL, MiRowStart, MiRowEnd, MiColStart, MiColEnd;
static int segment_id, skip, tx_size, is_inter, y_mode, uv_mode, sub_modes[4], interp_filter;
static int ref_frame[2], EobTotal, TxType;
static int LeftRefFrame[2], AboveRefFrame[2], LeftIntra, AboveIntra, LeftSingle, AboveSingle;
static int Mv[2][2], BlockMvs[2][4][2], NearestMv[2][2], NearMv[2][2], BestMv[2][2];
static int RefListMv[2][2], RefMvCount, CandidateMv[2][2], CandidateFrame[2], ModeContext[4];
static int Tokens[1024], TokenCache[1024];
static int LvlLookup[8][4][2];

/* ---- intestazione non compressa (6.2) ---- */
static void setup_past_independence(void) {
    memset(FeatureData, 0, sizeof FeatureData);
    memset(FeatureEnabled, 0, sizeof FeatureEnabled);
    segmentation_abs_or_delta_update = 0;
    memset(PrevSegmentIds, 0, sizeof PrevSegmentIds);
    loop_filter_delta_enabled = 1;
    loop_filter_ref_deltas[INTRA_FRAME] = 1;
    loop_filter_ref_deltas[LAST_FRAME] = 0;
    loop_filter_ref_deltas[GOLDEN_FRAME] = -1;
    loop_filter_ref_deltas[ALTREF_FRAME] = -1;
    loop_filter_mode_deltas[0] = loop_filter_mode_deltas[1] = 0;
    memset(ref_frame_sign_bias, 0, sizeof ref_frame_sign_bias);
    setup_default_probs();
}
static void save_probs(int i) { savedFC[i] = fc; savedFC2[i] = fc2; }
static void load_probs(int i) { fc = savedFC[i]; }
static void load_probs2(int i) { fc2 = savedFC2[i]; }

static int frame_sync_code(void) {
    int a = f(8), b = f(8), c = f(8);
    return a == 0x49 && b == 0x83 && c == 0x42;
}
static void color_config(void) {
    if (Profile >= 2) BitDepth = f(1) ? 12 : 10; else BitDepth = 8;
    color_space = f(3);
    if (color_space != CS_RGB) {
        color_range = f(1);
        if (Profile == 1 || Profile == 3) { subsampling_x = f(1); subsampling_y = f(1); f(1); }
        else subsampling_x = subsampling_y = 1;
    } else {
        color_range = 1;
        if (Profile == 1 || Profile == 3) { subsampling_x = subsampling_y = 0; f(1); }
    }
}
static void compute_image_size(void) {
    MiCols = (FrameWidth + 7) >> 3;
    MiRows = (FrameHeight + 7) >> 3;
    Sb64Cols = (MiCols + 7) >> 3;
    Sb64Rows = (MiRows + 7) >> 3;
    /* 7.2.6 */
    if (first_size || FrameWidth != LastWidth || FrameHeight != LastHeight) {
        memset(SegmentIds, 0, sizeof SegmentIds);
        memset(PrevSegmentIds, 0, sizeof PrevSegmentIds);
    }
    UsePrevFrameMvs = !first_size && FrameWidth == LastWidth && FrameHeight == LastHeight &&
                      LastShowFrame && !error_resilient_mode && !FrameIsIntra;
    first_size = 0;
    LastWidth = FrameWidth; LastHeight = FrameHeight; LastShowFrame = show_frame;
}
static void frame_size(void) {
    FrameWidth = f(16) + 1;
    FrameHeight = f(16) + 1;
    compute_image_size();
}
static void render_size(void) {
    if (f(1)) { f(16); f(16); }
}
static void frame_size_with_refs(void) {
    int found_ref = 0;
    for (int i = 0; i < 3; i++) {
        found_ref = f(1);
        if (found_ref) {
            FrameWidth = RefFrameWidth[ref_frame_idx[i]];
            FrameHeight = RefFrameHeight[ref_frame_idx[i]];
            break;
        }
    }
    if (!found_ref) frame_size(); else compute_image_size();
    render_size();
}
static void read_interpolation_filter(void) {
    if (f(1)) interpolation_filter = SWITCHABLE;
    else interpolation_filter = literal_to_type[f(2)];
}
static void loop_filter_params(void) {
    loop_filter_level = f(6);
    loop_filter_sharpness = f(3);
    loop_filter_delta_enabled = f(1);
    if (loop_filter_delta_enabled) {
        loop_filter_delta_update = f(1);
        if (loop_filter_delta_update) {
            for (int i = 0; i < 4; i++) if (f(1)) loop_filter_ref_deltas[i] = s_(6);
            for (int i = 0; i < 2; i++) if (f(1)) loop_filter_mode_deltas[i] = s_(6);
        }
    }
}
static int read_delta_q(void) { return f(1) ? s_(4) : 0; }
static void quantization_params(void) {
    base_q_idx = f(8);
    delta_q_y_dc = read_delta_q();
    delta_q_uv_dc = read_delta_q();
    delta_q_uv_ac = read_delta_q();
    Lossless = base_q_idx == 0 && delta_q_y_dc == 0 && delta_q_uv_dc == 0 && delta_q_uv_ac == 0;
}
static int read_prob(void) { return f(1) ? f(8) : 255; }
static void segmentation_params(void) {
    segmentation_enabled = f(1);
    if (segmentation_enabled) {
        segmentation_update_map = f(1);
        if (segmentation_update_map) {
            for (int i = 0; i < 7; i++) segmentation_tree_probs[i] = read_prob();
            segmentation_temporal_update = f(1);
            for (int i = 0; i < 3; i++)
                segmentation_pred_prob[i] = segmentation_temporal_update ? read_prob() : 255;
        }
        segmentation_update_data = f(1);
        if (segmentation_update_data) {
            segmentation_abs_or_delta_update = f(1);
            for (int i = 0; i < MAX_SEGMENTS; i++)
                for (int j = 0; j < SEG_LVL_MAX; j++) {
                    int v = 0, e = f(1);
                    FeatureEnabled[i][j] = e;
                    if (e) {
                        v = f(segmentation_feature_bits[j]);
                        if (segmentation_feature_signed[j] && f(1)) v = -v;
                    }
                    FeatureData[i][j] = v;
                }
        }
    } else {
        /* la mappa non viene aggiornata */
        segmentation_update_map = 0;
        segmentation_temporal_update = 0;
    }
}
static void tile_info(void) {
    int minLog2 = 0, maxLog2 = 1;
    while ((MAX_TILE_WIDTH_B64 << minLog2) < Sb64Cols) minLog2++;
    while ((Sb64Cols >> maxLog2) >= MIN_TILE_WIDTH_B64) maxLog2++;
    maxLog2--;
    tile_cols_log2 = minLog2;
    while (tile_cols_log2 < maxLog2) {
        if (f(1)) tile_cols_log2++; else break;
    }
    tile_rows_log2 = f(1);
    if (tile_rows_log2) tile_rows_log2 += f(1);
}
static int uncompressed_header(void) {
    if (f(2) != 2) return -1;
    int lo = f(1), hi = f(1);
    Profile = (hi << 1) + lo;
    if (Profile == 3) f(1);
    show_existing_frame = f(1);
    if (show_existing_frame) {
        frame_to_show_map_idx = f(3);
        header_size_in_bytes = 0;
        refresh_frame_flags = 0;
        loop_filter_level = 0;
        return 0;
    }
    LastFrameType = frame_type;
    frame_type = f(1);
    show_frame = f(1);
    error_resilient_mode = f(1);
    if (frame_type == KEY_FRAME) {
        if (!frame_sync_code()) return -2;
        color_config();
        FrameIsIntra = 1;   /* serve a compute_image_size */
        frame_size();
        render_size();
        refresh_frame_flags = 0xFF;
    } else {
        intra_only = show_frame ? 0 : f(1);
        FrameIsIntra = intra_only;
        reset_frame_context = error_resilient_mode ? 0 : f(2);
        if (intra_only) {
            if (!frame_sync_code()) return -2;
            if (Profile > 0) color_config();
            else { color_space = CS_BT_601; subsampling_x = subsampling_y = 1; BitDepth = 8; }
            refresh_frame_flags = f(8);
            frame_size();
            render_size();
        } else {
            refresh_frame_flags = f(8);
            for (int i = 0; i < 3; i++) {
                ref_frame_idx[i] = f(3);
                ref_frame_sign_bias[LAST_FRAME + i] = f(1);
            }
            frame_size_with_refs();
            allow_high_precision_mv = f(1);
            read_interpolation_filter();
        }
    }
    if (!error_resilient_mode) {
        refresh_frame_context = f(1);
        frame_parallel_decoding_mode = f(1);
    } else {
        refresh_frame_context = 0;
        frame_parallel_decoding_mode = 1;
    }
    frame_context_idx = f(2);
    if (FrameIsIntra || error_resilient_mode) {
        setup_past_independence();
        if (frame_type == KEY_FRAME || error_resilient_mode || reset_frame_context == 3)
            for (int i = 0; i < 4; i++) save_probs(i);
        else if (reset_frame_context == 2)
            save_probs(frame_context_idx);
        frame_context_idx = 0;
    }
    loop_filter_params();
    quantization_params();
    segmentation_params();
    tile_info();
    header_size_in_bytes = f(16);
    return 0;
}

/* ---- intestazione compressa (6.3) ---- */
static int inv_recenter_nonneg(int v, int m) {
    if (v > 2 * m) return v;
    if (v & 1) return m - ((v + 1) >> 1);
    return m + (v >> 1);
}
static int inv_remap_prob(int deltaProb, int prob) {
    int m = prob, v = inv_map_table[deltaProb];
    m--;
    if ((m << 1) <= 255) m = 1 + inv_recenter_nonneg(v, m);
    else m = 255 - inv_recenter_nonneg(v, 255 - 1 - m);
    return m;
}
static int decode_term_subexp(void) {
    if (L(1) == 0) return L(4);
    if (L(1) == 0) return L(4) + 16;
    if (L(1) == 0) return L(5) + 32;
    int v = L(7);
    if (v < 65) return v + 64;
    int bit = L(1);
    return (v << 1) - 1 + bit;
}
static int diff_update_prob(int prob) {
    if (read_bool(252)) prob = inv_remap_prob(decode_term_subexp(), prob);
    return prob;
}
static int update_mv_prob(int prob) {
    if (read_bool(252)) prob = (L(7) << 1) | 1;
    return prob;
}
static void setup_compound_reference_mode(void) {
    if (ref_frame_sign_bias[LAST_FRAME] == ref_frame_sign_bias[GOLDEN_FRAME]) {
        CompFixedRef = ALTREF_FRAME; CompVarRef[0] = LAST_FRAME; CompVarRef[1] = GOLDEN_FRAME;
    } else if (ref_frame_sign_bias[LAST_FRAME] == ref_frame_sign_bias[ALTREF_FRAME]) {
        CompFixedRef = GOLDEN_FRAME; CompVarRef[0] = LAST_FRAME; CompVarRef[1] = ALTREF_FRAME;
    } else {
        CompFixedRef = LAST_FRAME; CompVarRef[0] = GOLDEN_FRAME; CompVarRef[1] = ALTREF_FRAME;
    }
}
static void compressed_header(void) {
    /* tx mode */
    if (Lossless) tx_mode = ONLY_4X4;
    else {
        tx_mode = L(2);
        if (tx_mode == ALLOW_32X32) tx_mode += L(1);
    }
    if (tx_mode == TX_MODE_SELECT) {
        for (int i = 0; i < TX_SIZE_CONTEXTS; i++)
            for (int j = 0; j < 1; j++) fc2.tx_probs[1][i][j] = diff_update_prob(fc2.tx_probs[1][i][j]);
        for (int i = 0; i < TX_SIZE_CONTEXTS; i++)
            for (int j = 0; j < 2; j++) fc2.tx_probs[2][i][j] = diff_update_prob(fc2.tx_probs[2][i][j]);
        for (int i = 0; i < TX_SIZE_CONTEXTS; i++)
            for (int j = 0; j < 3; j++) fc2.tx_probs[3][i][j] = diff_update_prob(fc2.tx_probs[3][i][j]);
    }
    /* coef probs */
    int maxTxSize = tx_mode_to_biggest_tx_size[tx_mode];
    for (int t = TX_4X4; t <= maxTxSize; t++) {
        if (L(1))
            for (int i = 0; i < 2; i++)
                for (int j = 0; j < 2; j++)
                    for (int k = 0; k < 6; k++) {
                        int maxL = k == 0 ? 3 : 6;
                        for (int l = 0; l < maxL; l++)
                            for (int m = 0; m < 3; m++)
                                fc.coef_probs[t][i][j][k][l][m] = diff_update_prob(fc.coef_probs[t][i][j][k][l][m]);
                    }
    }
    for (int i = 0; i < SKIP_CONTEXTS; i++) fc2.skip_prob[i] = diff_update_prob(fc2.skip_prob[i]);
    if (!FrameIsIntra) {
        for (int i = 0; i < INTER_MODE_CONTEXTS; i++)
            for (int j = 0; j < INTER_MODES - 1; j++)
                fc.inter_mode_probs[i][j] = diff_update_prob(fc.inter_mode_probs[i][j]);
        if (interpolation_filter == SWITCHABLE)
            for (int j = 0; j < INTERP_FILTER_CONTEXTS; j++)
                for (int i = 0; i < SWITCHABLE_FILTERS - 1; i++)
                    fc.interp_filter_probs[j][i] = diff_update_prob(fc.interp_filter_probs[j][i]);
        for (int i = 0; i < IS_INTER_CONTEXTS; i++) fc.is_inter_prob[i] = diff_update_prob(fc.is_inter_prob[i]);
        /* frame reference mode */
        int allowed = 0;
        for (int i = 1; i < REFS_PER_FRAME; i++)
            if (ref_frame_sign_bias[i + 1] != ref_frame_sign_bias[1]) allowed = 1;
        if (allowed) {
            if (L(1) == 0) reference_mode = SINGLE_REFERENCE;
            else {
                reference_mode = L(1) ? REFERENCE_MODE_SELECT : COMPOUND_REFERENCE;
                setup_compound_reference_mode();
            }
        } else reference_mode = SINGLE_REFERENCE;
        if (reference_mode == REFERENCE_MODE_SELECT)
            for (int i = 0; i < COMP_MODE_CONTEXTS; i++) fc.comp_mode_prob[i] = diff_update_prob(fc.comp_mode_prob[i]);
        if (reference_mode != COMPOUND_REFERENCE)
            for (int i = 0; i < REF_CONTEXTS; i++) {
                fc.single_ref_prob[i][0] = diff_update_prob(fc.single_ref_prob[i][0]);
                fc.single_ref_prob[i][1] = diff_update_prob(fc.single_ref_prob[i][1]);
            }
        if (reference_mode != SINGLE_REFERENCE)
            for (int i = 0; i < REF_CONTEXTS; i++) fc.comp_ref_prob[i] = diff_update_prob(fc.comp_ref_prob[i]);
        for (int i = 0; i < BLOCK_SIZE_GROUPS; i++)
            for (int j = 0; j < INTRA_MODES - 1; j++) fc.y_mode_probs[i][j] = diff_update_prob(fc.y_mode_probs[i][j]);
        for (int i = 0; i < PARTITION_CONTEXTS; i++)
            for (int j = 0; j < PARTITION_TYPES - 1; j++)
                fc.partition_probs[i][j] = diff_update_prob(fc.partition_probs[i][j]);
        /* mv probs */
        for (int j = 0; j < MV_JOINTS - 1; j++) fc.mv_joint_probs[j] = update_mv_prob(fc.mv_joint_probs[j]);
        for (int i = 0; i < 2; i++) {
            fc.mv_sign_prob[i] = update_mv_prob(fc.mv_sign_prob[i]);
            for (int j = 0; j < MV_CLASSES - 1; j++) fc.mv_class_probs[i][j] = update_mv_prob(fc.mv_class_probs[i][j]);
            fc.mv_class0_bit_prob[i] = update_mv_prob(fc.mv_class0_bit_prob[i]);
            for (int j = 0; j < MV_OFFSET_BITS; j++) fc.mv_bits_prob[i][j] = update_mv_prob(fc.mv_bits_prob[i][j]);
        }
        for (int i = 0; i < 2; i++) {
            for (int j = 0; j < CLASS0_SIZE; j++)
                for (int k = 0; k < MV_FR_SIZE - 1; k++)
                    fc.mv_class0_fr_probs[i][j][k] = update_mv_prob(fc.mv_class0_fr_probs[i][j][k]);
            for (int k = 0; k < MV_FR_SIZE - 1; k++) fc.mv_fr_probs[i][k] = update_mv_prob(fc.mv_fr_probs[i][k]);
        }
        if (allow_high_precision_mv)
            for (int i = 0; i < 2; i++) {
                fc.mv_class0_hp_prob[i] = update_mv_prob(fc.mv_class0_hp_prob[i]);
                fc.mv_hp_prob[i] = update_mv_prob(fc.mv_hp_prob[i]);
            }
    }
}

/* ---- segmentazione ---- */
static int seg_feature_active(int feature) {
    return segmentation_enabled && FeatureEnabled[segment_id][feature];
}
static int get_qindex(void) {
    if (seg_feature_active(SEG_LVL_ALT_Q)) {
        int data = FeatureData[segment_id][SEG_LVL_ALT_Q];
        if (!segmentation_abs_or_delta_update) data += base_q_idx;
        return Clip3(0, 255, data);
    }
    return base_q_idx;
}
static int dc_q(int b) { return dc_qlookup[(BitDepth - 8) >> 1][Clip3(0, 255, b)]; }
static int ac_q(int b) { return ac_qlookup[(BitDepth - 8) >> 1][Clip3(0, 255, b)]; }
static int get_dc_quant(int plane) {
    return dc_q(get_qindex() + (plane == 0 ? delta_q_y_dc : delta_q_uv_dc));
}
static int get_ac_quant(int plane) {
    return ac_q(get_qindex() + (plane == 0 ? 0 : delta_q_uv_ac));
}

/* ---- predizione intra (8.5.1) ---- */
static uint8_t *pix(Frame *fr, int plane, int y, int x) {
    return fr->p[plane] + (size_t)y * (plane ? fr->cstride : fr->stride) + x;
}
static void predict_intra(int plane, int x, int y, int haveLeft, int haveAbove, int notOnRight,
                          int txSz, int blockIdx) {
    int mode = plane > 0 ? uv_mode : (MiSize >= BLOCK_8X8 ? y_mode : sub_modes[blockIdx]);
    int log2Size = txSz + 2, size = 1 << log2Size;
    int maxX = MiCols * 8 - 1, maxY = MiRows * 8 - 1;
    if (plane > 0) {
        maxX = ((MiCols * 8) >> subsampling_x) - 1;
        maxY = ((MiRows * 8) >> subsampling_y) - 1;
    }
    int above[64 + 1], *aboveRow = above + 1, leftCol[32];
    int base = 1 << (BitDepth - 1);
    for (int i = 0; i < size; i++)
        aboveRow[i] = haveAbove ? *pix(&Cur, plane, y - 1, Min(maxX, x + i)) : base - 1;
    for (int i = size; i < 2 * size; i++)
        aboveRow[i] = (haveAbove && notOnRight && txSz == 0) ? *pix(&Cur, plane, y - 1, Min(maxX, x + i))
                                                              : aboveRow[size - 1];
    if (haveAbove && haveLeft) aboveRow[-1] = *pix(&Cur, plane, y - 1, Min(maxX, x - 1));
    else if (haveAbove) aboveRow[-1] = base + 1;
    else aboveRow[-1] = base - 1;
    for (int i = 0; i < size; i++)
        leftCol[i] = haveLeft ? *pix(&Cur, plane, Min(maxY, y + i), x - 1) : base + 1;
    static int pred[32][32];
    int i, j;
    switch (mode) {
    case V_PRED:
        for (i = 0; i < size; i++) for (j = 0; j < size; j++) pred[i][j] = aboveRow[j];
        break;
    case H_PRED:
        for (i = 0; i < size; i++) for (j = 0; j < size; j++) pred[i][j] = leftCol[i];
        break;
    case D207_PRED:
        for (j = 0; j < size; j++) pred[size - 1][j] = leftCol[size - 1];
        for (i = 0; i < size - 1; i++) pred[i][0] = Round2(leftCol[i] + leftCol[i + 1], 1);
        for (i = 0; i < size - 2; i++) pred[i][1] = Round2(leftCol[i] + 2 * leftCol[i + 1] + leftCol[i + 2], 2);
        pred[size - 2][1] = Round2(leftCol[size - 2] + 3 * leftCol[size - 1], 2);
        for (j = 2; j < size; j++)
            for (i = size - 2; i >= 0; i--) pred[i][j] = pred[i + 1][j - 2];
        break;
    case D45_PRED:
        for (i = 0; i < size; i++)
            for (j = 0; j < size; j++)
                pred[i][j] = (i + j + 2 < size * 2)
                                 ? Round2(aboveRow[i + j] + aboveRow[i + j + 1] * 2 + aboveRow[i + j + 2], 2)
                                 : aboveRow[2 * size - 1];
        break;
    case D63_PRED:
        for (i = 0; i < size; i++)
            for (j = 0; j < size; j++)
                pred[i][j] = (i & 1) ? Round2(aboveRow[i / 2 + j] + aboveRow[i / 2 + j + 1] * 2 + aboveRow[i / 2 + j + 2], 2)
                                     : Round2(aboveRow[i / 2 + j] + aboveRow[i / 2 + j + 1], 1);
        break;
    case D117_PRED:
        for (j = 0; j < size; j++) pred[0][j] = Round2(aboveRow[j - 1] + aboveRow[j], 1);
        pred[1][0] = Round2(leftCol[0] + 2 * aboveRow[-1] + aboveRow[0], 2);
        for (j = 1; j < size; j++) pred[1][j] = Round2(aboveRow[j - 2] + 2 * aboveRow[j - 1] + aboveRow[j], 2);
        pred[2][0] = Round2(aboveRow[-1] + 2 * leftCol[0] + leftCol[1], 2);
        for (i = 3; i < size; i++) pred[i][0] = Round2(leftCol[i - 3] + 2 * leftCol[i - 2] + leftCol[i - 1], 2);
        for (i = 2; i < size; i++)
            for (j = 1; j < size; j++) pred[i][j] = pred[i - 2][j - 1];
        break;
    case D135_PRED:
        pred[0][0] = Round2(leftCol[0] + 2 * aboveRow[-1] + aboveRow[0], 2);
        for (j = 1; j < size; j++) pred[0][j] = Round2(aboveRow[j - 2] + 2 * aboveRow[j - 1] + aboveRow[j], 2);
        pred[1][0] = Round2(aboveRow[-1] + 2 * leftCol[0] + leftCol[1], 2);
        for (i = 2; i < size; i++) pred[i][0] = Round2(leftCol[i - 2] + 2 * leftCol[i - 1] + leftCol[i], 2);
        for (i = 1; i < size; i++)
            for (j = 1; j < size; j++) pred[i][j] = pred[i - 1][j - 1];
        break;
    case D153_PRED:
        pred[0][0] = Round2(leftCol[0] + aboveRow[-1], 1);
        for (i = 1; i < size; i++) pred[i][0] = Round2(leftCol[i - 1] + leftCol[i], 1);
        pred[0][1] = Round2(leftCol[0] + 2 * aboveRow[-1] + aboveRow[0], 2);
        pred[1][1] = Round2(aboveRow[-1] + 2 * leftCol[0] + leftCol[1], 2);
        for (i = 2; i < size; i++) pred[i][1] = Round2(leftCol[i - 2] + 2 * leftCol[i - 1] + leftCol[i], 2);
        for (j = 2; j < size; j++) pred[0][j] = Round2(aboveRow[j - 3] + 2 * aboveRow[j - 2] + aboveRow[j - 1], 2);
        for (i = 1; i < size; i++)
            for (j = 2; j < size; j++) pred[i][j] = pred[i - 1][j - 2];
        break;
    case TM_PRED:
        for (i = 0; i < size; i++)
            for (j = 0; j < size; j++) pred[i][j] = Clip1(aboveRow[j] + leftCol[i] - aboveRow[-1]);
        break;
    default: { /* DC_PRED */
        int avg, sum = 0;
        if (haveLeft && haveAbove) {
            for (int k = 0; k < size; k++) sum += leftCol[k] + aboveRow[k];
            avg = (sum + size) >> (log2Size + 1);
        } else if (haveLeft) {
            for (int k = 0; k < size; k++) sum += leftCol[k];
            avg = (sum + (1 << (log2Size - 1))) >> log2Size;
        } else if (haveAbove) {
            for (int k = 0; k < size; k++) sum += aboveRow[k];
            avg = (sum + (1 << (log2Size - 1))) >> log2Size;
        } else avg = 1 << (BitDepth - 1);
        for (i = 0; i < size; i++) for (j = 0; j < size; j++) pred[i][j] = avg;
    }
    }
    for (i = 0; i < size; i++)
        for (j = 0; j < size; j++) *pix(&Cur, plane, y + i, x + j) = pred[i][j];
}

/* ---- predizione inter (8.5.2) ---- */
static int round_mv_comp_q2(int v) { return (v < 0 ? v - 1 : v + 1) / 2; }
static int round_mv_comp_q4(int v) { return (v < 0 ? v - 2 : v + 2) / 4; }
static void predict_inter(int plane, int x, int y, int w, int h, int blockIdx) {
    int isCompound = ref_frame[1] > INTRA_FRAME;
    static int preds[2][64][64];
    for (int refList = 0; refList < 1 + isCompound; refList++) {
        int mv[2];
        if (plane == 0 || MiSize >= BLOCK_8X8) { mv[0] = BlockMvs[refList][blockIdx][0]; mv[1] = BlockMvs[refList][blockIdx][1]; }
        else if (subsampling_x == 0 && subsampling_y == 0) { mv[0] = BlockMvs[refList][blockIdx][0]; mv[1] = BlockMvs[refList][blockIdx][1]; }
        else if (subsampling_x == 0 && subsampling_y == 1)
            for (int c = 0; c < 2; c++) mv[c] = round_mv_comp_q2(BlockMvs[refList][blockIdx][c] + BlockMvs[refList][blockIdx + 2][c]);
        else if (subsampling_x == 1 && subsampling_y == 0)
            for (int c = 0; c < 2; c++) mv[c] = round_mv_comp_q2(BlockMvs[refList][blockIdx][c] + BlockMvs[refList][blockIdx + 1][c]);
        else
            for (int c = 0; c < 2; c++)
                mv[c] = round_mv_comp_q4(BlockMvs[refList][0][c] + BlockMvs[refList][1][c] +
                                         BlockMvs[refList][2][c] + BlockMvs[refList][3][c]);
        /* 8.5.2.2 */
        int sx = plane ? subsampling_x : 0, sy = plane ? subsampling_y : 0;
        int bh = num_8x8_blocks_high_lookup[MiSize], bw = num_8x8_blocks_wide_lookup[MiSize];
        int mbToTopEdge = -((MiRow * MI_SIZE) * 16) >> sy;
        int mbToBottomEdge = (((MiRows - bh - MiRow) * MI_SIZE) * 16) >> sy;
        int mbToLeftEdge = -((MiCol * MI_SIZE) * 16) >> sx;
        int mbToRightEdge = (((MiCols - bw - MiCol) * MI_SIZE) * 16) >> sx;
        int spelLeft = (INTERP_EXTEND + ((bw * MI_SIZE) >> sx)) << SUBPEL_BITS;
        int spelRight = spelLeft - SUBPEL_SHIFTS;
        int spelTop = (INTERP_EXTEND + ((bh * MI_SIZE) >> sy)) << SUBPEL_BITS;
        int spelBottom = spelTop - SUBPEL_SHIFTS;
        int cmv0 = Clip3(mbToTopEdge - spelTop, mbToBottomEdge + spelBottom, (2 * mv[0]) >> sy);
        int cmv1 = Clip3(mbToLeftEdge - spelLeft, mbToRightEdge + spelRight, (2 * mv[1]) >> sx);
        /* 8.5.2.3 */
        int refIdx = ref_frame_idx[ref_frame[refList] - LAST_FRAME];
        int xScale = (RefFrameWidth[refIdx] << REF_SCALE_SHIFT) / FrameWidth;
        int yScale = (RefFrameHeight[refIdx] << REF_SCALE_SHIFT) / FrameHeight;
        int baseX = (int)(((int64_t)x * xScale) >> REF_SCALE_SHIFT);
        int baseY = (int)(((int64_t)y * yScale) >> REF_SCALE_SHIFT);
        int lumaX = plane > 0 ? x << subsampling_x : x;
        int lumaY = plane > 0 ? y << subsampling_y : y;
        int fracX = (int)(((int64_t)16 * lumaX * xScale) >> REF_SCALE_SHIFT) & SUBPEL_MASK;
        int fracY = (int)(((int64_t)16 * lumaY * yScale) >> REF_SCALE_SHIFT) & SUBPEL_MASK;
        int dX = (int)(((int64_t)cmv1 * xScale) >> REF_SCALE_SHIFT) + fracX;
        int dY = (int)(((int64_t)cmv0 * yScale) >> REF_SCALE_SHIFT) + fracY;
        int stepX = (16 * xScale) >> REF_SCALE_SHIFT;
        int stepY = (16 * yScale) >> REF_SCALE_SHIFT;
        int startX = (baseX << SUBPEL_BITS) + dX;
        int startY = (baseY << SUBPEL_BITS) + dY;
        /* 8.5.2.4 */
        Frame *ref = &FrameStore[refIdx];
        int lastX = ((RefFrameWidth[refIdx] + sx) >> sx) - 1;
        int lastY = ((RefFrameHeight[refIdx] + sy) >> sy) - 1;
        int ih = (((h - 1) * stepY + 15) >> 4) + 8;
        static int inter[64 * 5 + 16][64];
        for (int r = 0; r < ih; r++)
            for (int c = 0; c < w; c++) {
                int s = 0, p = startX + stepX * c;
                for (int t = 0; t < 8; t++)
                    s += subpel_filters[interp_filter][p & 15][t] *
                         *pix(ref, plane, Clip3(0, lastY, (startY >> 4) + r - 3), Clip3(0, lastX, (p >> 4) + t - 3));
                inter[r][c] = Clip1(Round2(s, 7));
            }
        for (int r = 0; r < h; r++)
            for (int c = 0; c < w; c++) {
                int s = 0, p = (startY & 15) + stepY * r;
                for (int t = 0; t < 8; t++) s += subpel_filters[interp_filter][p & 15][t] * inter[(p >> 4) + t][c];
                preds[refList][r][c] = Clip1(Round2(s, 7));
            }
    }
    for (int i = 0; i < h; i++)
        for (int j = 0; j < w; j++)
            *pix(&Cur, plane, y + i, x + j) = isCompound ? Round2(preds[0][i][j] + preds[1][i][j], 1) : preds[0][i][j];
}

/* ---- trasformate inverse (8.7) ---- */
static int T[64];
static int64_t S[64];
static int brev(int numBits, int x) {
    int t = 0;
    for (int i = 0; i < numBits; i++) t += ((x >> i) & 1) << (numBits - 1 - i);
    return t;
}
static int cos64(int angle) {
    int a2 = angle & 127;
    if (a2 <= 32) return cos64_lookup[a2];
    if (a2 <= 64) return -cos64_lookup[64 - a2];
    if (a2 <= 96) return -cos64_lookup[a2 - 64];
    return cos64_lookup[128 - a2];
}
static int sin64(int angle) { return cos64(angle - 32); }
static void B(int a, int b, int angle, int fl) {
    int64_t x = (int64_t)T[a] * cos64(angle) - (int64_t)T[b] * sin64(angle);
    int64_t y = (int64_t)T[a] * sin64(angle) + (int64_t)T[b] * cos64(angle);
    T[a] = (int)Round2l(x, 14);
    T[b] = (int)Round2l(y, 14);
    if (fl) { int t = T[a]; T[a] = T[b]; T[b] = t; }
}
static void H(int a, int b, int fl) {
    if (fl) { int t = a; a = b; b = t; }
    int x = T[a], y = T[b];
    T[a] = x + y;
    T[b] = x - y;
}
static void SB(int a, int b, int angle, int fl) {
    S[a] = (int64_t)T[a] * cos64(angle) - (int64_t)T[b] * sin64(angle);
    S[b] = (int64_t)T[a] * sin64(angle) + (int64_t)T[b] * cos64(angle);
    if (fl) { int64_t t = S[a]; S[a] = S[b]; S[b] = t; }
}
static void SH(int a, int b) {
    int64_t sa = S[a], sb = S[b];
    T[a] = (int)Round2l(sa + sb, 14);
    T[b] = (int)Round2l(sa - sb, 14);
}
static void idct_perm(int n) {
    int c[64];
    memcpy(c, T, sizeof(int) << n);
    for (int i = 0; i < (1 << n); i++) T[i] = c[brev(n, i)];
}
static void idct(int n) {
    int n0 = 1 << n, n1 = 1 << (n - 1), n2 = 1 << (n - 2), n3 = n >= 3 ? 1 << (n - 3) : 0;
    if (n == 2) B(0, 1, 16, 1); else idct(n - 1);
    for (int i = 0; i < n2; i++) B(n1 + i, n0 - 1 - i, 32 - brev(5, n1 + i), 0);
    if (n >= 3)
        for (int i = 0; i < n3; i++)
            for (int j = 0; j < 2; j++) H(n1 + 4 * i + 2 * j, n1 + 1 + 4 * i + 2 * j, j);
    if (n == 5) {
        for (int i = 0; i < 2; i++)
            for (int j = 0; j < 2; j++) B(n0 - n + 3 - n2 * j - 4 * i, n1 + n - 4 + n2 * j + 4 * i, 28 - 16 * i + 56 * j, 1);
        for (int i = 0; i < 2; i++)
            for (int j = 0; j < 4; j++) H(n1 + n3 * j + i, n1 + n2 - 5 + n3 * j - i, j & 1);
    }
    if (n >= 4) {
        for (int i = 0; i <= (n == 5); i++)
            for (int j = 0; j < 2; j++) B(n0 - n + 2 - i - n2 * j, n1 + n - 3 + i + n2 * j, 24 + 48 * j, 1);
        for (int i = 0; i <= 2 * n - 7; i++)
            for (int j = 0; j < 2; j++) H(n1 + n2 * j + i, n1 + n2 - 1 + n2 * j - i, j & 1);
    }
    if (n >= 3)
        for (int i = 0; i < n3; i++) B(n0 - n3 - 1 - i, n1 + n3 + i, 16, 1);
    for (int i = 0; i < n1; i++) H(i, n0 - 1 - i, 0);
}
static void adst_in_perm(int n) {
    int c[64], n0 = 1 << n, n1 = 1 << (n - 1);
    memcpy(c, T, sizeof(int) << n);
    for (int i = 0; i < n1; i++) { T[2 * i] = c[n0 - 1 - 2 * i]; T[2 * i + 1] = c[2 * i]; }
}
static void adst_out_perm(int n) {
    int c[64];
    memcpy(c, T, sizeof(int) << n);
    if (n == 4) {
        for (int a = 0; a < 2; a++) for (int b = 0; b < 2; b++) for (int cc = 0; cc < 2; cc++) for (int d = 0; d < 2; d++)
            T[8 * a + 4 * b + 2 * cc + d] = c[8 * (d ^ cc) + 4 * (cc ^ b) + 2 * (b ^ a) + a];
    } else {
        for (int a = 0; a < 2; a++) for (int b = 0; b < 2; b++) for (int cc = 0; cc < 2; cc++)
            T[4 * a + 2 * b + cc] = c[4 * (cc ^ b) + 2 * (b ^ a) + a];
    }
}
#define SINPI_1_9 5283
#define SINPI_2_9 9929
#define SINPI_3_9 13377
#define SINPI_4_9 15212
static void adst4(void) {
    int64_t s0 = (int64_t)SINPI_1_9 * T[0], s1 = (int64_t)SINPI_2_9 * T[0], s2 = (int64_t)SINPI_3_9 * T[1],
            s3 = (int64_t)SINPI_4_9 * T[2], s4 = (int64_t)SINPI_1_9 * T[2], s5 = (int64_t)SINPI_2_9 * T[3],
            s6 = (int64_t)SINPI_4_9 * T[3];
    int v = T[0] - T[2] + T[3];
    int64_t s7 = (int64_t)SINPI_3_9 * v;
    int64_t x0 = s0 + s3 + s5, x1 = s1 - s4 - s6, x2 = s7, x3 = s2;
    s0 = x0 + x3; s1 = x1 + x3; s2 = x2; s3 = x0 + x1 - x3;
    T[0] = (int)Round2l(s0, 14); T[1] = (int)Round2l(s1, 14);
    T[2] = (int)Round2l(s2, 14); T[3] = (int)Round2l(s3, 14);
}
static void adst8(void) {
    adst_in_perm(3);
    for (int i = 0; i < 4; i++) SB(2 * i, 1 + 2 * i, 30 - 8 * i, 1);
    for (int i = 0; i < 4; i++) SH(i, 4 + i);
    for (int i = 0; i < 2; i++) SB(4 + 3 * i, 5 + i, 24 - 16 * i, 1);
    for (int i = 0; i < 2; i++) SH(4 + i, 6 + i);
    for (int i = 0; i < 2; i++) H(i, 2 + i, 0);
    for (int i = 0; i < 2; i++) B(2 + 4 * i, 3 + 4 * i, 16, 1);
    adst_out_perm(3);
    for (int i = 0; i < 4; i++) T[1 + 2 * i] = -T[1 + 2 * i];
}
static void adst16(void) {
    adst_in_perm(4);
    for (int i = 0; i < 8; i++) SB(2 * i, 1 + 2 * i, 31 - 4 * i, 1);
    for (int i = 0; i < 8; i++) SH(i, 8 + i);
    for (int i = 0; i < 4; i++) SB(8 + 2 * i, 9 + 2 * i, 28 - 16 * i, 1);
    for (int i = 0; i < 4; i++) SH(8 + i, 12 + i);
    for (int i = 0; i < 4; i++) H(i, 4 + i, 0);
    for (int i = 0; i < 2; i++) for (int j = 0; j < 2; j++) SB(4 + 8 * i + 3 * j, 5 + 8 * i + j, 24 - 16 * j, 1);
    for (int i = 0; i < 2; i++) for (int j = 0; j < 2; j++) SH(4 + 8 * j + i, 6 + 8 * j + i);
    for (int i = 0; i < 2; i++) for (int j = 0; j < 2; j++) H(8 * j + i, 2 + 8 * j + i, 0);
    for (int i = 0; i < 2; i++) for (int j = 0; j < 2; j++) B(2 + 4 * j + 8 * i, 3 + 4 * j + 8 * i, 48 + 64 * (i ^ j), 0);
    adst_out_perm(4);
    for (int i = 0; i < 2; i++) for (int j = 0; j < 2; j++) T[1 + 12 * j + 2 * i] = -T[1 + 12 * j + 2 * i];
}
static void adst(int n) { if (n == 2) adst4(); else if (n == 3) adst8(); else adst16(); }
static void iwht(int shift) {
    int a = T[0] >> shift, c = T[1] >> shift, d = T[2] >> shift, b = T[3] >> shift;
    a += c; d -= b;
    int e = (a - d) >> 1;
    b = e - b; c = e - c;
    a -= b; d += c;
    T[0] = a; T[1] = b; T[2] = c; T[3] = d;
}
static int Dequant[32][32];
static void inverse_transform_2d(int n) {
    int n0 = 1 << n;
    for (int i = 0; i < n0; i++) {
        for (int j = 0; j < n0; j++) T[j] = Dequant[i][j];
        if (Lossless) iwht(2);
        else if (TxType == DCT_DCT || TxType == ADST_DCT) { idct_perm(n); idct(n); }
        else adst(n);
        for (int j = 0; j < n0; j++) Dequant[i][j] = T[j];
    }
    for (int j = 0; j < n0; j++) {
        for (int i = 0; i < n0; i++) T[i] = Dequant[i][j];
        if (Lossless) iwht(0);
        else if (TxType == DCT_DCT || TxType == DCT_ADST) { idct_perm(n); idct(n); }
        else adst(n);
        for (int i = 0; i < n0; i++) Dequant[i][j] = Lossless ? T[i] : Round2(T[i], Min(6, n + 2));
    }
}
static void reconstruct(int plane, int x, int y, int txSz) {
    int dqDenom = txSz == TX_32X32 ? 2 : 1, n = 2 + txSz, n0 = 1 << n;
    int acq = get_ac_quant(plane), dcq = get_dc_quant(plane);
    for (int i = 0; i < n0; i++)
        for (int j = 0; j < n0; j++) Dequant[i][j] = (Tokens[i * n0 + j] * acq) / dqDenom;
    Dequant[0][0] = (Tokens[0] * dcq) / dqDenom;
    inverse_transform_2d(n);
    for (int i = 0; i < n0; i++)
        for (int j = 0; j < n0; j++) {
            uint8_t *p = pix(&Cur, plane, y + i, x + j);
            *p = Clip1(*p + Dequant[i][j]);
        }
}

/* ---- coefficienti (6.4.24) ---- */
static const int *get_scan(int plane, int txSz, int blockIdx) {
    if (plane > 0 || txSz == TX_32X32) TxType = DCT_DCT;
    else if (txSz == TX_4X4) {
        if (Lossless || is_inter) TxType = DCT_DCT;
        else TxType = mode2txfm_map[MiSize < BLOCK_8X8 ? sub_modes[blockIdx] : y_mode];
    } else TxType = mode2txfm_map[y_mode];
    if (txSz == TX_4X4) return TxType == ADST_DCT ? row_scan_4x4 : TxType == DCT_ADST ? col_scan_4x4 : default_scan_4x4;
    if (txSz == TX_8X8) return TxType == ADST_DCT ? row_scan_8x8 : TxType == DCT_ADST ? col_scan_8x8 : default_scan_8x8;
    if (txSz == TX_16X16) return TxType == ADST_DCT ? row_scan_16x16 : TxType == DCT_ADST ? col_scan_16x16 : default_scan_16x16;
    return default_scan_32x32;
}
static int pareto(int node, int prob) {
    if (node < 2) return prob;
    int x = (prob - 1) / 2;
    if (prob & 1) return pareto_table[x][node - 2];
    return (pareto_table[x][node - 2] + pareto_table[x + 1][node - 2]) >> 1;
}
static int read_coef(int token) {
    int cat = extra_bits[token][0], numExtra = extra_bits[token][1], coef = extra_bits[token][2];
    if (token == DCT_VAL_CATEGORY6)
        for (int e = 0; e < BitDepth - 8; e++) coef += read_bool(255) << (5 + BitDepth - e);
    for (int e = 0; e < numExtra; e++) coef += read_bool(cat_probs[cat][e]) << (numExtra - 1 - e);
    return coef;
}
static int tokens(int plane, int startX, int startY, int txSz, int blockIdx) {
    int segEob = 16 << (txSz << 1);
    const int *scan = get_scan(plane, txSz, blockIdx);
    int checkEob = 1, c;
    int ptype = plane > 0;
    for (c = 0; c < segEob; c++) {
        int pos = scan[c];
        int band = txSz == TX_4X4 ? coefband_4x4[c] : coefband_8x8plus[c];
        int ctx;
        if (c == 0) {
            int sx = plane > 0 ? subsampling_x : 0, sy = plane > 0 ? subsampling_y : 0;
            int maxX = (2 * MiCols) >> sx, maxY = (2 * MiRows) >> sy;
            int numpts = 1 << txSz, x4 = startX >> 2, y4 = startY >> 2, above = 0, left = 0;
            for (int i = 0; i < numpts; i++) {
                if (x4 + i < maxX) above |= AboveNonzeroContext[plane][x4 + i];
                if (y4 + i < maxY) left |= LeftNonzeroContext[plane][y4 + i];
            }
            ctx = above + left;
        } else {
            int n = 4 << txSz, i = pos / n, j = pos % n, nb0, nb1;
            if (i > 0 && j > 0) {
                int a = (i - 1) * n + j, a2 = i * n + j - 1;
                if (TxType == DCT_ADST) { nb0 = a; nb1 = a; }
                else if (TxType == ADST_DCT) { nb0 = a2; nb1 = a2; }
                else { nb0 = a; nb1 = a2; }
            } else if (i > 0) nb0 = nb1 = (i - 1) * n + j;
            else nb0 = nb1 = i * n + j - 1;
            ctx = (1 + TokenCache[nb0] + TokenCache[nb1]) >> 1;
        }
        int *probs = fc.coef_probs[txSz][ptype][is_inter][band][ctx];
        if (checkEob) {
            int more = read_bool(probs[0]);
            cnt.more_coefs[txSz][ptype][is_inter][band][ctx][more]++;
            if (!more) break;
        }
        /* token: albero con probabilità pareto */
        int n = 0;
        do {
            int node = n >> 1;
            int p = pareto(node, probs[Min(2, 1 + node)]);
            n = token_tree[n + read_bool(p)];
        } while (n > 0);
        int token = -n;
        cnt.token[txSz][ptype][is_inter][band][ctx][Min(2, token)]++;
        TokenCache[pos] = energy_class[token];
        if (token == ZERO_TOKEN) { Tokens[pos] = 0; checkEob = 0; }
        else {
            int coef = read_coef(token);
            Tokens[pos] = L(1) ? -coef : coef;
            checkEob = 1;
        }
    }
    int nonzero = c > 0;
    EobTotal += nonzero;
    for (int i = c; i < segEob; i++) Tokens[scan[i]] = 0;
    return nonzero;
}

static int get_plane_block_size(int subsize, int plane) {
    int subx = plane > 0 ? subsampling_x : 0, suby = plane > 0 ? subsampling_y : 0;
    return ss_size_lookup[subsize][subx][suby];
}
static int get_uv_tx_size(void) {
    if (MiSize < BLOCK_8X8) return TX_4X4;
    return Min(tx_size, max_txsize_lookup[get_plane_block_size(MiSize, 1)]);
}
static void residual(void) {
    int bsize = MiSize < BLOCK_8X8 ? BLOCK_8X8 : MiSize;
    for (int plane = 0; plane < 3; plane++) {
        int txSz = plane > 0 ? get_uv_tx_size() : tx_size;
        int step = 1 << txSz;
        int planeSz = get_plane_block_size(bsize, plane);
        int num4x4w = num_4x4_blocks_wide_lookup[planeSz], num4x4h = num_4x4_blocks_high_lookup[planeSz];
        int subX = plane > 0 ? subsampling_x : 0, subY = plane > 0 ? subsampling_y : 0;
        int baseX = (MiCol * 8) >> subX, baseY = (MiRow * 8) >> subY;
        if (is_inter) {
            if (MiSize < BLOCK_8X8)
                for (int y = 0; y < num4x4h; y++)
                    for (int x = 0; x < num4x4w; x++)
                        predict_inter(plane, baseX + 4 * x, baseY + 4 * y, 4, 4, y * num4x4w + x);
            else predict_inter(plane, baseX, baseY, num4x4w * 4, num4x4h * 4, 0);
        }
        int maxx = (MiCols * 8) >> subX, maxy = (MiRows * 8) >> subY;
        int blockIdx = 0;
        for (int y = 0; y < num4x4h; y += step)
            for (int x = 0; x < num4x4w; x += step) {
                int startX = baseX + 4 * x, startY = baseY + 4 * y, nonzero = 0;
                if (startX < maxx && startY < maxy) {
                    if (!is_inter)
                        predict_intra(plane, startX, startY, AvailL || x > 0, AvailU || y > 0,
                                      x + step < num4x4w, txSz, blockIdx);
                    if (!skip) {
                        nonzero = tokens(plane, startX, startY, txSz, blockIdx);
                        reconstruct(plane, startX, startY, txSz);
                    }
                }
                for (int i = 0; i < step; i++) {
                    AboveNonzeroContext[plane][(startX >> 2) + i] = nonzero;
                    LeftNonzeroContext[plane][(startY >> 2) + i] = nonzero;
                }
                blockIdx++;
            }
    }
}

/* ---- informazioni di modo ---- */
static void read_segment_id(void) { segment_id = read_tree(segment_tree, segmentation_tree_probs); }
static void read_skip(void) {
    if (seg_feature_active(SEG_LVL_SKIP)) skip = 1;
    else {
        int ctx = 0;
        if (AvailU) ctx += Skips[IX(MiRow - 1, MiCol)];
        if (AvailL) ctx += Skips[IX(MiRow, MiCol - 1)];
        skip = read_bool(fc2.skip_prob[ctx]);
        cnt.skip[ctx][skip]++;
    }
}
static void read_tx_size(int allowSelect) {
    int maxTxSize = max_txsize_lookup[MiSize];
    if (allowSelect && tx_mode == TX_MODE_SELECT && MiSize >= BLOCK_8X8) {
        int above = maxTxSize, left = maxTxSize;
        if (AvailU && !Skips[IX(MiRow - 1, MiCol)]) above = TxSizes[IX(MiRow - 1, MiCol)];
        if (AvailL && !Skips[IX(MiRow, MiCol - 1)]) left = TxSizes[IX(MiRow, MiCol - 1)];
        if (!AvailL) left = above;
        if (!AvailU) above = left;
        int ctx = (above + left) > maxTxSize;
        const int *tree = maxTxSize == TX_32X32 ? tx_size_32_tree : maxTxSize == TX_16X16 ? tx_size_16_tree : tx_size_8_tree;
        tx_size = read_tree(tree, fc2.tx_probs[maxTxSize][ctx]);
        cnt.tx_size[maxTxSize][ctx][tx_size]++;
    } else tx_size = Min(maxTxSize, tx_mode_to_biggest_tx_size[tx_mode]);
}
static void intra_frame_mode_info(void) {
    segment_id = 0;
    if (segmentation_enabled && segmentation_update_map) read_segment_id();
    read_skip();
    read_tx_size(1);
    ref_frame[0] = INTRA_FRAME; ref_frame[1] = NONE;
    is_inter = 0;
    if (MiSize >= BLOCK_8X8) {
        int am = AvailU ? SubModes[IX(MiRow - 1, MiCol)][2] : DC_PRED;
        int lm = AvailL ? SubModes[IX(MiRow, MiCol - 1)][1] : DC_PRED;
        y_mode = read_tree(intra_mode_tree, kf_y_mode_probs[am][lm]);
        for (int b = 0; b < 4; b++) sub_modes[b] = y_mode;
    } else {
        int w = num_4x4_blocks_wide_lookup[MiSize], h = num_4x4_blocks_high_lookup[MiSize], m = 0;
        for (int idy = 0; idy < 2; idy += h)
            for (int idx = 0; idx < 2; idx += w) {
                int am, lm;
                if (idy) am = sub_modes[idx];
                else am = AvailU ? SubModes[IX(MiRow - 1, MiCol)][2 + idx] : DC_PRED;
                if (idx) lm = sub_modes[idy * 2];
                else lm = AvailL ? SubModes[IX(MiRow, MiCol - 1)][1 + idy * 2] : DC_PRED;
                m = read_tree(intra_mode_tree, kf_y_mode_probs[am][lm]);
                for (int y2 = 0; y2 < h; y2++)
                    for (int x2 = 0; x2 < w; x2++) sub_modes[(idy + y2) * 2 + idx + x2] = m;
            }
        y_mode = m;
    }
    uv_mode = read_tree(intra_mode_tree, kf_uv_mode_probs[y_mode]);
}
static int get_segment_id(void) {
    int bw = num_8x8_blocks_wide_lookup[MiSize], bh = num_8x8_blocks_high_lookup[MiSize];
    int xmis = Min(MiCols - MiCol, bw), ymis = Min(MiRows - MiRow, bh), seg = 7;
    for (int y = 0; y < ymis; y++)
        for (int x = 0; x < xmis; x++) seg = Min(seg, PrevSegmentIds[IX(MiRow + y, MiCol + x)]);
    return seg;
}
static void inter_segment_id(void) {
    if (segmentation_enabled) {
        int pred = get_segment_id();
        if (segmentation_update_map) {
            if (segmentation_temporal_update) {
                int ctx = LeftSegPredContext[MiRow] + AboveSegPredContext[MiCol];
                int sp = read_bool(segmentation_pred_prob[ctx]);
                if (sp) segment_id = pred; else read_segment_id();
                for (int i = 0; i < num_8x8_blocks_wide_lookup[MiSize]; i++) AboveSegPredContext[MiCol + i] = sp;
                for (int i = 0; i < num_8x8_blocks_high_lookup[MiSize]; i++) LeftSegPredContext[MiRow + i] = sp;
            } else read_segment_id();
        } else segment_id = pred;
    } else segment_id = 0;
}
static void read_is_inter(void) {
    if (seg_feature_active(SEG_LVL_REF_FRAME)) is_inter = FeatureData[segment_id][SEG_LVL_REF_FRAME] != INTRA_FRAME;
    else {
        int ctx;
        if (AvailU && AvailL) ctx = (LeftIntra && AboveIntra) ? 3 : (LeftIntra || AboveIntra);
        else if (AvailU || AvailL) ctx = 2 * (AvailU ? AboveIntra : LeftIntra);
        else ctx = 0;
        is_inter = read_bool(fc.is_inter_prob[ctx]);
        cnt.is_inter[ctx][is_inter]++;
    }
}
static void intra_block_mode_info(void) {
    ref_frame[0] = INTRA_FRAME; ref_frame[1] = NONE;
    if (MiSize >= BLOCK_8X8) {
        int ctx = size_group_lookup[MiSize];
        y_mode = read_tree(intra_mode_tree, fc.y_mode_probs[ctx]);
        cnt.intra_mode[ctx][y_mode]++;
        for (int b = 0; b < 4; b++) sub_modes[b] = y_mode;
    } else {
        int w = num_4x4_blocks_wide_lookup[MiSize], h = num_4x4_blocks_high_lookup[MiSize], m = 0;
        for (int idy = 0; idy < 2; idy += h)
            for (int idx = 0; idx < 2; idx += w) {
                m = read_tree(intra_mode_tree, fc.y_mode_probs[0]);
                cnt.intra_mode[0][m]++;
                for (int y2 = 0; y2 < h; y2++)
                    for (int x2 = 0; x2 < w; x2++) sub_modes[(idy + y2) * 2 + idx + x2] = m;
            }
        y_mode = m;
    }
    uv_mode = read_tree(intra_mode_tree, fc.uv_mode_probs[y_mode]);
    cnt.uv_mode[y_mode][uv_mode]++;
}

/* contesti dei riferimenti (9.3.2) */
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
    int FixRefIdx = ref_frame_sign_bias[CompFixedRef], VarRefIdx = !FixRefIdx, ctx;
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
    if (seg_feature_active(SEG_LVL_REF_FRAME)) {
        ref_frame[0] = FeatureData[segment_id][SEG_LVL_REF_FRAME];
        ref_frame[1] = NONE;
    } else {
        int comp_mode;
        if (reference_mode == REFERENCE_MODE_SELECT) {
            int ctx = ctx_comp_mode();
            comp_mode = read_bool(fc.comp_mode_prob[ctx]);
            cnt.comp_mode[ctx][comp_mode]++;
        } else comp_mode = reference_mode;
        if (comp_mode == COMPOUND_REFERENCE) {
            int idx = ref_frame_sign_bias[CompFixedRef];
            int ctx = ctx_comp_ref();
            int comp_ref = read_bool(fc.comp_ref_prob[ctx]);
            cnt.comp_ref[ctx][comp_ref]++;
            ref_frame[idx] = CompFixedRef;
            ref_frame[!idx] = CompVarRef[comp_ref];
        } else {
            int ctx = ctx_single_ref_p1();
            int p1 = read_bool(fc.single_ref_prob[ctx][0]);
            cnt.single_ref[ctx][0][p1]++;
            if (p1) {
                int ctx2 = ctx_single_ref_p2();
                int p2 = read_bool(fc.single_ref_prob[ctx2][1]);
                cnt.single_ref[ctx2][1][p2]++;
                ref_frame[0] = p2 ? ALTREF_FRAME : GOLDEN_FRAME;
            } else ref_frame[0] = LAST_FRAME;
            ref_frame[1] = NONE;
        }
    }
}

/* ---- predizione dei vettori di moto (6.5) ---- */
static int is_inside(int r, int c) { return r >= 0 && r < MiRows && c >= MiColStart && c < MiColEnd; }
static int clamp_mv_row(int mvec, int border) {
    int bh = num_8x8_blocks_high_lookup[MiSize];
    int top = -((MiRow * MI_SIZE) * 8), bottom = ((MiRows - bh - MiRow) * MI_SIZE) * 8;
    return Clip3(top - border, bottom + border, mvec);
}
static int clamp_mv_col(int mvec, int border) {
    int bw = num_8x8_blocks_wide_lookup[MiSize];
    int left = -((MiCol * MI_SIZE) * 8), right = ((MiCols - bw - MiCol) * MI_SIZE) * 8;
    return Clip3(left - border, right + border, mvec);
}
static void add_mv_ref_list(int refList) {
    if (RefMvCount >= 2) return;
    if (RefMvCount > 0 && CandidateMv[refList][0] == RefListMv[0][0] && CandidateMv[refList][1] == RefListMv[0][1]) return;
    RefListMv[RefMvCount][0] = CandidateMv[refList][0];
    RefListMv[RefMvCount][1] = CandidateMv[refList][1];
    RefMvCount++;
}
static void get_block_mv(int r, int c, int refList, int usePrev) {
    int i = IX(r, c);
    if (usePrev) {
        CandidateMv[refList][0] = PrevMvs[i][refList][0]; CandidateMv[refList][1] = PrevMvs[i][refList][1];
        CandidateFrame[refList] = PrevRefFrames[i][refList];
    } else {
        CandidateMv[refList][0] = Mvs[i][refList][0]; CandidateMv[refList][1] = Mvs[i][refList][1];
        CandidateFrame[refList] = RefFrames[i][refList];
    }
}
static void if_same_ref_frame_add_mv(int r, int c, int refFrame, int usePrev) {
    for (int j = 0; j < 2; j++) {
        get_block_mv(r, c, j, usePrev);
        if (CandidateFrame[j] == refFrame) { add_mv_ref_list(j); return; }
    }
}
static void scale_mv(int refList, int refFrame) {
    int candFrame = CandidateFrame[refList];
    if (ref_frame_sign_bias[candFrame] != ref_frame_sign_bias[refFrame])
        for (int j = 0; j < 2; j++) CandidateMv[refList][j] *= -1;
}
static void if_diff_ref_frame_add_mv(int r, int c, int refFrame, int usePrev) {
    for (int j = 0; j < 2; j++) get_block_mv(r, c, j, usePrev);
    int mvsSame = CandidateMv[0][0] == CandidateMv[1][0] && CandidateMv[0][1] == CandidateMv[1][1];
    if (CandidateFrame[0] > INTRA_FRAME && CandidateFrame[0] != refFrame) { scale_mv(0, refFrame); add_mv_ref_list(0); }
    if (CandidateFrame[1] > INTRA_FRAME && CandidateFrame[1] != refFrame && !mvsSame) { scale_mv(1, refFrame); add_mv_ref_list(1); }
}
static void find_mv_refs(int refFrame, int block) {
    RefMvCount = 0;
    int differentRefFound = 0, contextCounter = 0;
    RefListMv[0][0] = RefListMv[0][1] = RefListMv[1][0] = RefListMv[1][1] = 0;
    const int (*search)[2] = mv_ref_blocks[MiSize];
    for (int i = 0; i < 2; i++) {
        int r = MiRow + search[i][0], c = MiCol + search[i][1];
        if (is_inside(r, c)) {
            differentRefFound = 1;
            contextCounter += mode_2_counter[YModes[IX(r, c)]];
            for (int j = 0; j < 2; j++) {
                if (RefFrames[IX(r, c)][j] == refFrame) {
                    int idx = block >= 0 ? idx_n_column_to_subblock[block][search[i][1] == 0] : 3;
                    CandidateMv[j][0] = SubMvs[IX(r, c)][j][idx][0];
                    CandidateMv[j][1] = SubMvs[IX(r, c)][j][idx][1];
                    add_mv_ref_list(j);
                    break;
                }
            }
        }
    }
    for (int i = 2; i < MVREF_NEIGHBOURS; i++) {
        int r = MiRow + search[i][0], c = MiCol + search[i][1];
        if (is_inside(r, c)) { differentRefFound = 1; if_same_ref_frame_add_mv(r, c, refFrame, 0); }
    }
    if (UsePrevFrameMvs) if_same_ref_frame_add_mv(MiRow, MiCol, refFrame, 1);
    if (differentRefFound)
        for (int i = 0; i < MVREF_NEIGHBOURS; i++) {
            int r = MiRow + search[i][0], c = MiCol + search[i][1];
            if (is_inside(r, c)) if_diff_ref_frame_add_mv(r, c, refFrame, 0);
        }
    if (UsePrevFrameMvs) if_diff_ref_frame_add_mv(MiRow, MiCol, refFrame, 1);
    ModeContext[refFrame] = counter_to_context[contextCounter];
    for (int i = 0; i < MAX_MV_REF_CANDIDATES; i++) {
        RefListMv[i][0] = clamp_mv_row(RefListMv[i][0], MV_BORDER);
        RefListMv[i][1] = clamp_mv_col(RefListMv[i][1], MV_BORDER);
    }
}
static int use_mv_hp(const int *d) {
    return (Abs(d[0]) >> 3) < COMPANDED_MVREF_THRESH && (Abs(d[1]) >> 3) < COMPANDED_MVREF_THRESH;
}
static void find_best_ref_mvs(int refList) {
    for (int i = 0; i < MAX_MV_REF_CANDIDATES; i++) {
        int dr = RefListMv[i][0], dc = RefListMv[i][1];
        if (!allow_high_precision_mv || !use_mv_hp(RefListMv[i])) {
            if (dr & 1) dr += dr > 0 ? -1 : 1;
            if (dc & 1) dc += dc > 0 ? -1 : 1;
        }
        RefListMv[i][0] = clamp_mv_row(dr, (BORDERINPIXELS - INTERP_EXTEND) << 3);
        RefListMv[i][1] = clamp_mv_col(dc, (BORDERINPIXELS - INTERP_EXTEND) << 3);
    }
    for (int k = 0; k < 2; k++) {
        NearestMv[refList][k] = RefListMv[0][k];
        NearMv[refList][k] = RefListMv[1][k];
        BestMv[refList][k] = RefListMv[0][k];
    }
}
static void append_sub8x8_mvs(int block, int refList) {
    int sub[3][2], dst = 0;
    find_mv_refs(ref_frame[refList], block);
#define SAME(a, b) ((a)[0] == (b)[0] && (a)[1] == (b)[1])
#define CP(a, b) ((a)[0] = (b)[0], (a)[1] = (b)[1])
    if (block == 0) {
        for (int i = 0; i < 2; i++) { CP(sub[dst], RefListMv[i]); dst++; }
    } else if (block <= 2) {
        CP(sub[dst], BlockMvs[refList][0]); dst++;
    } else {
        CP(sub[dst], BlockMvs[refList][2]); dst++;
        for (int idx = 1; idx >= 0 && dst < 2; idx--)
            if (!SAME(BlockMvs[refList][idx], sub[0])) { CP(sub[dst], BlockMvs[refList][idx]); dst++; }
    }
    for (int n = 0; n < 2 && dst < 2; n++)
        if (!SAME(RefListMv[n], sub[0])) { CP(sub[dst], RefListMv[n]); dst++; }
    if (dst < 2) { sub[dst][0] = sub[dst][1] = 0; dst++; }
    CP(NearestMv[refList], sub[0]);
    CP(NearMv[refList], sub[1]);
}
static int UseHp;
long st_comp, st_sub8, st_intra_in_inter, st_switch, st_seg, st_sf, st_exist, st_tiles, st_scaled, st_hidden;
static int read_mv_component(int comp) {
    int sign = read_bool(fc.mv_sign_prob[comp]);
    cnt.mv_sign[comp][sign]++;
    int cls = read_tree(mv_class_tree, fc.mv_class_probs[comp]);
    cnt.mv_class[comp][cls]++;
    int mag;
    if (cls == MV_CLASS_0) {
        int b0 = read_bool(fc.mv_class0_bit_prob[comp]);
        cnt.mv_class0_bit[comp][b0]++;
        int fr = read_tree(mv_fr_tree, fc.mv_class0_fr_probs[comp][b0]);
        cnt.mv_class0_fr[comp][b0][fr]++;
        int hp = UseHp ? read_bool(fc.mv_class0_hp_prob[comp]) : 1;
        cnt.mv_class0_hp[comp][hp]++;
        mag = ((b0 << 3) | (fr << 1) | hp) + 1;
    } else {
        int d = 0;
        for (int i = 0; i < cls; i++) {
            int b = read_bool(fc.mv_bits_prob[comp][i]);
            cnt.mv_bits[comp][i][b]++;
            d |= b << i;
        }
        mag = CLASS0_SIZE << (cls + 2);
        int fr = read_tree(mv_fr_tree, fc.mv_fr_probs[comp]);
        cnt.mv_fr[comp][fr]++;
        int hp = UseHp ? read_bool(fc.mv_hp_prob[comp]) : 1;
        cnt.mv_hp[comp][hp]++;
        mag += ((d << 3) | (fr << 1) | hp) + 1;
    }
    return sign ? -mag : mag;
}
static void read_mv(int ref) {
    int diff[2] = {0, 0};
    UseHp = allow_high_precision_mv && use_mv_hp(BestMv[ref]);
    int j = read_tree(mv_joint_tree, fc.mv_joint_probs);
    cnt.mv_joint[j]++;
    if (j == MV_JOINT_HZVNZ || j == MV_JOINT_HNZVNZ) diff[0] = read_mv_component(0);
    if (j == MV_JOINT_HNZVZ || j == MV_JOINT_HNZVNZ) diff[1] = read_mv_component(1);
    Mv[ref][0] = BestMv[ref][0] + diff[0];
    Mv[ref][1] = BestMv[ref][1] + diff[1];
}
static void assign_mv(int isCompound) {
    Mv[1][0] = Mv[1][1] = 0;
    for (int i = 0; i < 1 + isCompound; i++) {
        if (y_mode == NEWMV) read_mv(i);
        else if (y_mode == NEARESTMV) CP(Mv[i], NearestMv[i]);
        else if (y_mode == NEARMV) CP(Mv[i], NearMv[i]);
        else Mv[i][0] = Mv[i][1] = 0;
    }
}
static int read_inter_mode(void) {
    int ctx = ModeContext[ref_frame[0]];
    int m = read_tree(inter_mode_tree, fc.inter_mode_probs[ctx]);
    cnt.inter_mode[ctx][m]++;
    return m;
}
static void inter_block_mode_info(void) {
    read_ref_frames();
    for (int j = 0; j < 2; j++)
        if (ref_frame[j] > INTRA_FRAME) { find_mv_refs(ref_frame[j], -1); find_best_ref_mvs(j); }
    int isCompound = ref_frame[1] > INTRA_FRAME;
    st_comp += isCompound; st_sub8 += MiSize < BLOCK_8X8;
    if (seg_feature_active(SEG_LVL_SKIP)) y_mode = ZEROMV;
    else if (MiSize >= BLOCK_8X8) y_mode = NEARESTMV + read_inter_mode();
    if (interpolation_filter == SWITCHABLE) {
        int li = (AvailL && LeftRefFrame[0] > INTRA_FRAME) ? InterpFilters[IX(MiRow, MiCol - 1)] : 3;
        int ai = (AvailU && AboveRefFrame[0] > INTRA_FRAME) ? InterpFilters[IX(MiRow - 1, MiCol)] : 3;
        int ctx;
        if (li == ai) ctx = li;
        else if (li == 3 && ai != 3) ctx = ai;
        else if (li != 3 && ai == 3) ctx = li;
        else ctx = 3;
        interp_filter = read_tree(interp_filter_tree, fc.interp_filter_probs[ctx]);
        cnt.interp_filter[ctx][interp_filter]++;
    } else interp_filter = interpolation_filter;
    if (MiSize < BLOCK_8X8) {
        int w = num_4x4_blocks_wide_lookup[MiSize], h = num_4x4_blocks_high_lookup[MiSize];
        for (int idy = 0; idy < 2; idy += h)
            for (int idx = 0; idx < 2; idx += w) {
                y_mode = NEARESTMV + read_inter_mode();
                if (y_mode == NEARESTMV || y_mode == NEARMV)
                    for (int j = 0; j < 1 + isCompound; j++) append_sub8x8_mvs(idy * 2 + idx, j);
                assign_mv(isCompound);
                for (int y2 = 0; y2 < h; y2++)
                    for (int x2 = 0; x2 < w; x2++) {
                        int block = (idy + y2) * 2 + idx + x2;
                        for (int rl = 0; rl < 1 + isCompound; rl++) CP(BlockMvs[rl][block], Mv[rl]);
                    }
            }
    } else {
        assign_mv(isCompound);
        for (int rl = 0; rl < 1 + isCompound; rl++)
            for (int b = 0; b < 4; b++) CP(BlockMvs[rl][b], Mv[rl]);
    }
}
static void inter_frame_mode_info(void) {
    LeftRefFrame[0] = AvailL ? RefFrames[IX(MiRow, MiCol - 1)][0] : INTRA_FRAME;
    AboveRefFrame[0] = AvailU ? RefFrames[IX(MiRow - 1, MiCol)][0] : INTRA_FRAME;
    LeftRefFrame[1] = AvailL ? RefFrames[IX(MiRow, MiCol - 1)][1] : NONE;
    AboveRefFrame[1] = AvailU ? RefFrames[IX(MiRow - 1, MiCol)][1] : NONE;
    LeftIntra = LeftRefFrame[0] <= INTRA_FRAME;
    AboveIntra = AboveRefFrame[0] <= INTRA_FRAME;
    LeftSingle = LeftRefFrame[1] <= NONE;
    AboveSingle = AboveRefFrame[1] <= NONE;
    inter_segment_id();
    read_skip();
    read_is_inter();
    read_tx_size(!skip || !is_inter);
    if (is_inter) inter_block_mode_info();
    else intra_block_mode_info();
}

/* ---- blocchi e partizioni (6.4) ---- */
static void decode_block(int r, int c, int subsize) {
    MiRow = r; MiCol = c; MiSize = subsize;
    AvailU = r > 0;
    AvailL = c > MiColStart;
    if (FrameIsIntra) intra_frame_mode_info(); else inter_frame_mode_info();
    EobTotal = 0;
    residual();
    if (is_inter && subsize >= BLOCK_8X8 && EobTotal == 0) skip = 1;
    for (int y = 0; y < num_8x8_blocks_high_lookup[subsize]; y++)
        for (int x = 0; x < num_8x8_blocks_wide_lookup[subsize]; x++) {
            if (r + y >= MAXR || c + x >= MAXC) continue;
            int i = IX(r + y, c + x);
            Skips[i] = skip; TxSizes[i] = tx_size; MiSizes[i] = MiSize; YModes[i] = y_mode;
            SegmentIds[i] = segment_id;
            RefFrames[i][0] = ref_frame[0]; RefFrames[i][1] = ref_frame[1];
            if (is_inter) {
                InterpFilters[i] = interp_filter;
                for (int rl = 0; rl < 2; rl++) {
                    Mvs[i][rl][0] = BlockMvs[rl][3][0]; Mvs[i][rl][1] = BlockMvs[rl][3][1];
                    for (int b = 0; b < 4; b++) { SubMvs[i][rl][b][0] = BlockMvs[rl][b][0]; SubMvs[i][rl][b][1] = BlockMvs[rl][b][1]; }
                }
            } else
                for (int b = 0; b < 4; b++) SubModes[i][b] = sub_modes[b];
        }
}
static void decode_partition(int r, int c, int bsize) {
    if (r >= MiRows || c >= MiCols) return;
    int num8x8 = num_8x8_blocks_wide_lookup[bsize], half = num8x8 >> 1;
    int hasRows = (r + half) < MiRows, hasCols = (c + half) < MiCols;
    /* contesto */
    int bsl = mi_width_log2_lookup[bsize], boffset = mi_width_log2_lookup[BLOCK_64X64] - bsl;
    int above = 0, left = 0;
    for (int i = 0; i < num8x8; i++) { above |= AbovePartitionContext[c + i]; left |= LeftPartitionContext[r + i]; }
    above = (above & (1 << boffset)) > 0;
    left = (left & (1 << boffset)) > 0;
    int ctx = bsl * 4 + left * 2 + above;
    const int *probs = FrameIsIntra ? kf_partition_probs[ctx] : fc.partition_probs[ctx];
    int partition;
    if (hasRows && hasCols) partition = read_tree(partition_tree, probs);
    else if (hasCols) partition = read_bool(probs[1]) ? PARTITION_SPLIT : PARTITION_HORZ;
    else if (hasRows) partition = read_bool(probs[2]) ? PARTITION_SPLIT : PARTITION_VERT;
    else partition = PARTITION_SPLIT;
    cnt.partition[ctx][partition]++;
    int subsize = subsize_lookup[partition][bsize];
    if (subsize < BLOCK_8X8 || partition == PARTITION_NONE) decode_block(r, c, subsize);
    else if (partition == PARTITION_HORZ) {
        decode_block(r, c, subsize);
        if (hasRows) decode_block(r + half, c, subsize);
    } else if (partition == PARTITION_VERT) {
        decode_block(r, c, subsize);
        if (hasCols) decode_block(r, c + half, subsize);
    } else {
        decode_partition(r, c, subsize);
        decode_partition(r, c + half, subsize);
        decode_partition(r + half, c, subsize);
        decode_partition(r + half, c + half, subsize);
    }
    if (bsize == BLOCK_8X8 || partition != PARTITION_SPLIT)
        for (int i = 0; i < num8x8; i++) {
            AbovePartitionContext[c + i] = 15 >> b_width_log2_lookup[subsize];
            LeftPartitionContext[r + i] = 15 >> b_height_log2_lookup[subsize];
        }
}
static int get_tile_offset(int tileNum, int mis, int log2) {
    int sbs = (mis + 7) >> 3, off = ((tileNum * sbs) >> log2) << 3;
    return Min(off, mis);
}
static void decode_tiles(int sz) {
    int tileCols = 1 << tile_cols_log2, tileRows = 1 << tile_rows_log2;
    memset(AboveNonzeroContext, 0, sizeof AboveNonzeroContext);
    memset(AbovePartitionContext, 0, sizeof AbovePartitionContext);
    memset(AboveSegPredContext, 0, sizeof AboveSegPredContext);
    for (int tr = 0; tr < tileRows; tr++)
        for (int tc = 0; tc < tileCols; tc++) {
            int last = tr == tileRows - 1 && tc == tileCols - 1, tile_size;
            if (last) tile_size = sz;
            else { tile_size = f(32); sz -= tile_size + 4; }
            MiRowStart = get_tile_offset(tr, MiRows, tile_rows_log2);
            MiRowEnd = get_tile_offset(tr + 1, MiRows, tile_rows_log2);
            MiColStart = get_tile_offset(tc, MiCols, tile_cols_log2);
            MiColEnd = get_tile_offset(tc + 1, MiCols, tile_cols_log2);
            size_t endpos = bpos + 8 * (size_t)tile_size;
            init_bool(tile_size);
            for (int r = MiRowStart; r < MiRowEnd; r += 8) {
                memset(LeftNonzeroContext, 0, sizeof LeftNonzeroContext);
                memset(LeftPartitionContext, 0, sizeof LeftPartitionContext);
                memset(LeftSegPredContext, 0, sizeof LeftSegPredContext);
                for (int c = MiColStart; c < MiColEnd; c += 8) decode_partition(r, c, BLOCK_64X64);
            }
            exit_bool();
            bpos = endpos;
        }
}

/* ---- filtro di blocco (8.8) ---- */
static void lf_frame_init(void) {
    int nShift = loop_filter_level >> 5;
    for (int seg = 0; seg < MAX_SEGMENTS; seg++) {
        int lvlSeg = loop_filter_level;
        if (segmentation_enabled && FeatureEnabled[seg][SEG_LVL_ALT_L]) {
            if (segmentation_abs_or_delta_update) lvlSeg = FeatureData[seg][SEG_LVL_ALT_L];
            else lvlSeg = FeatureData[seg][SEG_LVL_ALT_L] + loop_filter_level;
            lvlSeg = Clip3(0, MAX_LOOP_FILTER, lvlSeg);
        }
        if (!loop_filter_delta_enabled) {
            for (int ref = 0; ref < MAX_REF_FRAMES; ref++)
                for (int m = 0; m < MAX_MODE_LF_DELTAS; m++) LvlLookup[seg][ref][m] = lvlSeg;
        } else {
            int intraLvl = lvlSeg + (loop_filter_ref_deltas[INTRA_FRAME] << nShift);
            LvlLookup[seg][INTRA_FRAME][0] = Clip3(0, MAX_LOOP_FILTER, intraLvl);
            for (int ref = LAST_FRAME; ref < MAX_REF_FRAMES; ref++)
                for (int m = 0; m < MAX_MODE_LF_DELTAS; m++) {
                    int interLvl = lvlSeg + (loop_filter_ref_deltas[ref] << nShift) + (loop_filter_mode_deltas[m] << nShift);
                    LvlLookup[seg][ref][m] = Clip3(0, MAX_LOOP_FILTER, interLvl);
                }
        }
    }
}
static int filter4_clamp(int v) { return Clip3(-(1 << (BitDepth - 1)), (1 << (BitDepth - 1)) - 1, v); }
static void sample_filter(int x, int y, int plane, int limit, int blimit, int thresh, int dx, int dy, int filterSize) {
#define P(k) (*pix(&Cur, plane, y - dy * ((k) + 1), x - dx * ((k) + 1)))
#define Q(k) (*pix(&Cur, plane, y + dy * (k), x + dx * (k)))
    int q0 = Q(0), q1 = Q(1), q2 = Q(2), q3 = Q(3), p0 = P(0), p1 = P(1), p2 = P(2), p3 = P(3);
    int sh = BitDepth - 8;
    int hevMask = (Abs(p1 - p0) > (thresh << sh)) | (Abs(q1 - q0) > (thresh << sh));
    int lim = limit << sh, blim = blimit << sh, mask = 0;
    mask |= Abs(p3 - p2) > lim; mask |= Abs(p2 - p1) > lim; mask |= Abs(p1 - p0) > lim;
    mask |= Abs(q1 - q0) > lim; mask |= Abs(q2 - q1) > lim; mask |= Abs(q3 - q2) > lim;
    mask |= Abs(p0 - q0) * 2 + Abs(p1 - q1) / 2 > blim;
    int filterMask = mask == 0, flatMask = 0, flatMask2 = 0, th = 1 << sh;
    if (filterSize >= TX_8X8) {
        mask = 0;
        mask |= Abs(p1 - p0) > th; mask |= Abs(q1 - q0) > th; mask |= Abs(p2 - p0) > th;
        mask |= Abs(q2 - q0) > th; mask |= Abs(p3 - p0) > th; mask |= Abs(q3 - q0) > th;
        flatMask = mask == 0;
    }
    if (filterSize >= TX_16X16) {
        mask = 0;
        for (int k = 4; k < 8; k++) { mask |= Abs(P(k) - p0) > th; mask |= Abs(Q(k) - q0) > th; }
        flatMask2 = mask == 0;
    }
    if (!filterMask) return;
    if (filterSize == TX_4X4 || !flatMask) {
        int o = 0x80 << sh;
        int ps1 = p1 - o, ps0 = p0 - o, qs0 = q0 - o, qs1 = q1 - o;
        int filter = hevMask ? filter4_clamp(ps1 - qs1) : 0;
        filter = filter4_clamp(filter + 3 * (qs0 - ps0));
        int filter1 = filter4_clamp(filter + 4) >> 3, filter2 = filter4_clamp(filter + 3) >> 3;
        Q(0) = filter4_clamp(qs0 - filter1) + o;
        P(0) = filter4_clamp(ps0 + filter2) + o;
        if (!hevMask) {
            filter = Round2(filter1, 1);
            Q(1) = filter4_clamp(qs1 - filter) + o;
            P(1) = filter4_clamp(ps1 + filter) + o;
        }
    } else {
        int log2Size = (filterSize == TX_8X8 || !flatMask2) ? 3 : 4;
        int n = (1 << (log2Size - 1)) - 1, F[16];
        for (int i = -n; i < n; i++) {
            int t = *pix(&Cur, plane, y + i * dy, x + i * dx);
            for (int j = -n; j <= n; j++) {
                int p = Clip3(-(n + 1), n, i + j);
                t += *pix(&Cur, plane, y + p * dy, x + p * dx);
            }
            F[i + n] = Round2(t, log2Size);
        }
        for (int i = -n; i < n; i++) *pix(&Cur, plane, y + i * dy, x + i * dx) = F[i + n];
    }
#undef P
#undef Q
}
static void sb_loop_filter(int plane, int pass, int row, int col) {
    int subX = plane ? subsampling_x : 0, subY = plane ? subsampling_y : 0;
    int dx, dy, sub, edgeLen;
    if (pass == 0) { dx = 1; dy = 0; sub = subX; edgeLen = 64 >> subY; }
    else { dy = 1; dx = 0; sub = subY; edgeLen = 64 >> subX; }
    for (int edge = 0; edge < (16 >> sub); edge++)
        for (int i = 0; i < edgeLen; i++) {
            int x, y;
            if (pass == 0) { x = col * 8 + edge * (4 << subX); y = row * 8 + (i << subY); }
            else { x = col * 8 + (i << subX); y = row * 8 + edge * (4 << subY); }
            /* onScreen prima di tutto, per non leggere fuori dalle matrici */
            if (x >= 8 * MiCols || y >= 8 * MiRows) continue;
            if (pass == 0 && x == 0) continue;
            if (pass == 1 && y == 0) continue;
            int loopCol = ((x >> 3) >> subX) << subX, loopRow = ((y >> 3) >> subY) << subY;
            int k = IX(loopRow, loopCol);
            int miSize = MiSizes[k], txs = TxSizes[k];
            int txSz;
            if (plane > 0) {
                if (miSize < BLOCK_8X8) txSz = TX_4X4;
                else txSz = Min(txs, max_txsize_lookup[ss_size_lookup[miSize][subsampling_x][subsampling_y]]);
            } else txSz = txs;
            int sbSize = sub == 0 ? miSize : Max(BLOCK_16X16, miSize);
            int skp = Skips[k], isIntra = RefFrames[k][0] <= INTRA_FRAME;
            int isBlockEdge = 0;
            if (pass == 0 && x % (8 * num_8x8_blocks_wide_lookup[sbSize]) == 0) isBlockEdge = 1;
            if (pass == 1 && y % (8 * num_8x8_blocks_high_lookup[sbSize]) == 0) isBlockEdge = 1;
            int isTxEdge;
            if (pass == 1 && subX == 1 && (MiCols & 1) && (edge & 1) && (x + 8) >= MiCols * 8) isTxEdge = 0;
            else isTxEdge = edge % (1 << txSz) == 0;
            int is32Edge = edge % 8 == 0;
            int applyFilter;
            if (isBlockEdge) applyFilter = 1;
            else if (isTxEdge && isIntra) applyFilter = 1;
            else if (isTxEdge && !skp) applyFilter = 1;
            else applyFilter = 0;
            /* 8.8.3 */
            int baseSize = (txSz == TX_4X4 && is32Edge) ? TX_8X8 : Min(TX_16X16, txSz);
            int filterSize;
            if (pass == 0 && subX == 1 && baseSize == TX_16X16 && (x >> 3) == MiCols - 1) filterSize = TX_8X8;
            else if (pass == 1 && subY == 1 && baseSize == TX_16X16 && (y >> 3) == MiRows - 1) filterSize = TX_8X8;
            else filterSize = baseSize;
            /* 8.8.4 */
            int segment = SegmentIds[k], ref = RefFrames[k][0], mode = YModes[k];
            int modeType = (mode == NEARESTMV || mode == NEARMV || mode == NEWMV);
            int lvl = LvlLookup[segment][ref][modeType];
            int shift = loop_filter_sharpness > 4 ? 2 : loop_filter_sharpness > 0 ? 1 : 0;
            int limit = loop_filter_sharpness > 0 ? Clip3(1, 9 - loop_filter_sharpness, lvl >> shift) : Max(1, lvl >> shift);
            int blimit = 2 * (lvl + 2) + limit, thresh = lvl >> 4;
            if (applyFilter && lvl > 0)
                sample_filter(x >> subX, y >> subY, plane, limit, blimit, thresh, dx, dy, filterSize);
        }
}
static void loop_filter(void) {
    lf_frame_init();
    for (int row = 0; row < MiRows; row += 8)
        for (int col = 0; col < MiCols; col += 8)
            for (int plane = 0; plane < 3; plane++)
                for (int pass = 0; pass < 2; pass++) sb_loop_filter(plane, pass, row, col);
}

/* ---- adattamento delle probabilità (8.4) ---- */
static int merge_prob(int preProb, int ct0, int ct1, int countSat, int maxUpdateFactor) {
    int den = ct0 + ct1;
    int prob = den == 0 ? 128 : Clip3(1, 255, (int)(((int64_t)ct0 * 256 + (den >> 1)) / den));
    int count = Min(ct0 + ct1, countSat);
    int factor = maxUpdateFactor * count / countSat;
    return Round2(preProb * (256 - factor) + prob * factor, 8);
}
static int merge_probs(const int *tree, int i, int *probs, const int *counts, int countSat, int muf) {
    int s = tree[i];
    int leftCount = s <= 0 ? counts[-s] : merge_probs(tree, s, probs, counts, countSat, muf);
    int r = tree[i + 1];
    int rightCount = r <= 0 ? counts[-r] : merge_probs(tree, r, probs, counts, countSat, muf);
    probs[i >> 1] = merge_prob(probs[i >> 1], leftCount, rightCount, countSat, muf);
    return leftCount + rightCount;
}
static void adapt_probs(const int *tree, int *probs, const int *counts) {
    merge_probs(tree, 0, probs, counts, COUNT_SAT, MAX_UPDATE_FACTOR);
}
static int adapt_prob(int prob, const int *counts) {
    return merge_prob(prob, counts[0], counts[1], COUNT_SAT, MAX_UPDATE_FACTOR);
}
static void adapt_coef_probs(void) {
    int uf = FrameIsIntra ? 112 : (LastFrameType == KEY_FRAME ? 128 : 112);
    for (int t = 0; t < 4; t++)
        for (int i = 0; i < 2; i++)
            for (int j = 0; j < 2; j++)
                for (int k = 0; k < 6; k++) {
                    int maxL = k == 0 ? 3 : 6;
                    for (int l = 0; l < maxL; l++) {
                        merge_probs(small_token_tree, 2, fc.coef_probs[t][i][j][k][l], cnt.token[t][i][j][k][l], 24, uf);
                        merge_probs(binary_tree, 0, fc.coef_probs[t][i][j][k][l], cnt.more_coefs[t][i][j][k][l], 24, uf);
                    }
                }
}
static void adapt_noncoef_probs(void) {
    for (int i = 0; i < IS_INTER_CONTEXTS; i++) fc.is_inter_prob[i] = adapt_prob(fc.is_inter_prob[i], cnt.is_inter[i]);
    for (int i = 0; i < COMP_MODE_CONTEXTS; i++) fc.comp_mode_prob[i] = adapt_prob(fc.comp_mode_prob[i], cnt.comp_mode[i]);
    for (int i = 0; i < REF_CONTEXTS; i++) fc.comp_ref_prob[i] = adapt_prob(fc.comp_ref_prob[i], cnt.comp_ref[i]);
    for (int i = 0; i < REF_CONTEXTS; i++)
        for (int j = 0; j < 2; j++) fc.single_ref_prob[i][j] = adapt_prob(fc.single_ref_prob[i][j], cnt.single_ref[i][j]);
    for (int i = 0; i < INTER_MODE_CONTEXTS; i++) adapt_probs(inter_mode_tree, fc.inter_mode_probs[i], cnt.inter_mode[i]);
    for (int i = 0; i < BLOCK_SIZE_GROUPS; i++) adapt_probs(intra_mode_tree, fc.y_mode_probs[i], cnt.intra_mode[i]);
    for (int i = 0; i < INTRA_MODES; i++) adapt_probs(intra_mode_tree, fc.uv_mode_probs[i], cnt.uv_mode[i]);
    for (int i = 0; i < PARTITION_CONTEXTS; i++) adapt_probs(partition_tree, fc.partition_probs[i], cnt.partition[i]);
    for (int i = 0; i < SKIP_CONTEXTS; i++) fc2.skip_prob[i] = adapt_prob(fc2.skip_prob[i], cnt.skip[i]);
    if (interpolation_filter == SWITCHABLE)
        for (int i = 0; i < INTERP_FILTER_CONTEXTS; i++)
            adapt_probs(interp_filter_tree, fc.interp_filter_probs[i], cnt.interp_filter[i]);
    if (tx_mode == TX_MODE_SELECT)
        for (int i = 0; i < TX_SIZE_CONTEXTS; i++) {
            adapt_probs(tx_size_8_tree, fc2.tx_probs[TX_8X8][i], cnt.tx_size[TX_8X8][i]);
            adapt_probs(tx_size_16_tree, fc2.tx_probs[TX_16X16][i], cnt.tx_size[TX_16X16][i]);
            adapt_probs(tx_size_32_tree, fc2.tx_probs[TX_32X32][i], cnt.tx_size[TX_32X32][i]);
        }
    adapt_probs(mv_joint_tree, fc.mv_joint_probs, cnt.mv_joint);
    for (int i = 0; i < 2; i++) {
        fc.mv_sign_prob[i] = adapt_prob(fc.mv_sign_prob[i], cnt.mv_sign[i]);
        adapt_probs(mv_class_tree, fc.mv_class_probs[i], cnt.mv_class[i]);
        fc.mv_class0_bit_prob[i] = adapt_prob(fc.mv_class0_bit_prob[i], cnt.mv_class0_bit[i]);
        for (int j = 0; j < MV_OFFSET_BITS; j++) fc.mv_bits_prob[i][j] = adapt_prob(fc.mv_bits_prob[i][j], cnt.mv_bits[i][j]);
        for (int j = 0; j < CLASS0_SIZE; j++) adapt_probs(mv_fr_tree, fc.mv_class0_fr_probs[i][j], cnt.mv_class0_fr[i][j]);
        adapt_probs(mv_fr_tree, fc.mv_fr_probs[i], cnt.mv_fr[i]);
        if (allow_high_precision_mv) {
            fc.mv_class0_hp_prob[i] = adapt_prob(fc.mv_class0_hp_prob[i], cnt.mv_class0_hp[i]);
            fc.mv_hp_prob[i] = adapt_prob(fc.mv_hp_prob[i], cnt.mv_hp[i]);
        }
    }
}

/* ---- fotogramma ---- */
static void frame_alloc(Frame *fr, int w, int h) {
    int aw = ((w + 63) & ~63) + 64, ah = ((h + 63) & ~63) + 64;
    for (int p = 0; p < 3; p++) free(fr->p[p]);
    fr->w = w; fr->h = h; fr->stride = aw; fr->ah = ah;
    fr->cstride = aw >> 1; fr->cah = ah >> 1;
    fr->p[0] = calloc((size_t)aw * ah, 1);
    fr->p[1] = calloc((size_t)fr->cstride * fr->cah, 1);
    fr->p[2] = calloc((size_t)fr->cstride * fr->cah, 1);
}
static void frame_copy(Frame *d, const Frame *s) {
    frame_alloc(d, s->w, s->h);
    memcpy(d->p[0], s->p[0], (size_t)s->stride * s->ah);
    memcpy(d->p[1], s->p[1], (size_t)s->cstride * s->cah);
    memcpy(d->p[2], s->p[2], (size_t)s->cstride * s->cah);
}
static FILE *out;
static int nout;
static void output_frame(const Frame *fr) {
    int w = fr->w, h = fr->h, cw = (w + 1) >> 1, ch = (h + 1) >> 1;
    for (int y = 0; y < h; y++) fwrite(fr->p[0] + (size_t)y * fr->stride, 1, w, out);
    for (int p = 1; p < 3; p++)
        for (int y = 0; y < ch; y++) fwrite(fr->p[p] + (size_t)y * fr->cstride, 1, cw, out);
    nout++;
}
static int decode_frame(const uint8_t *data, size_t sz) {
    bs = data; bpos = 0; bsize_bytes = sz;
    int e = uncompressed_header();
    if (e) { fprintf(stderr, "intestazione errata %d\n", e); return e; }
    while (bpos & 7) bpos++;
    if (show_existing_frame) {
        st_exist++;
        output_frame(&FrameStore[frame_to_show_map_idx]);
        return 0;
    }
    if (header_size_in_bytes == 0) { fprintf(stderr, "header_size 0\n"); return -3; }
    if (subsampling_x != 1 || subsampling_y != 1 || BitDepth != 8) { fprintf(stderr, "solo 4:2:0 8 bit\n"); return -4; }
    if (MiCols > MAXC - 8 || MiRows > MAXR - 8) { fprintf(stderr, "troppo grande\n"); return -5; }
    if (Cur.w != FrameWidth || Cur.h != FrameHeight || !Cur.p[0]) frame_alloc(&Cur, FrameWidth, FrameHeight);
    load_probs(frame_context_idx);
    load_probs2(frame_context_idx);
    memset(&cnt, 0, sizeof cnt);
    size_t start = bpos;
    init_bool(header_size_in_bytes);
    compressed_header();
    exit_bool();
    bpos = start + 8 * (size_t)header_size_in_bytes;
    int headerBytes = (int)(bpos / 8);
    decode_tiles((int)sz - headerBytes);
    /* refresh probs */
    if (!error_resilient_mode && !frame_parallel_decoding_mode) {
        load_probs(frame_context_idx);
        adapt_coef_probs();
        if (!FrameIsIntra) {
            load_probs2(frame_context_idx);
            adapt_noncoef_probs();
        }
    }
    if (refresh_frame_context) save_probs(frame_context_idx);
    st_switch += interpolation_filter == SWITCHABLE && !FrameIsIntra; st_seg += segmentation_enabled; st_tiles += tile_cols_log2 + tile_rows_log2 > 0; st_hidden += !show_frame;
    if (!FrameIsIntra) for (int i = 0; i < 3; i++) st_scaled += RefFrameWidth[ref_frame_idx[i]] != FrameWidth;
    /* 8.1 */
    if (loop_filter_level) loop_filter();
    if (segmentation_enabled && segmentation_update_map) memcpy(PrevSegmentIds, SegmentIds, sizeof SegmentIds);
    if (show_frame) output_frame(&Cur);
    for (int i = 0; i < NUM_REF_FRAMES; i++)
        if ((refresh_frame_flags >> i) & 1) {
            RefFrameWidth[i] = FrameWidth;
            RefFrameHeight[i] = FrameHeight;
            frame_copy(&FrameStore[i], &Cur);
        }
    memcpy(PrevRefFrames, RefFrames, sizeof RefFrames);
    memcpy(PrevMvs, Mvs, sizeof Mvs);
    return 0;
}
static int decode_chunk(const uint8_t *d, size_t sz) {
    /* Annex B: superframe */
    uint8_t last = d[sz - 1];
    if ((last & 0xe0) == 0xc0) {
        int szb = ((last >> 3) & 3) + 1, nf = (last & 7) + 1;
        size_t idx = 2 + (size_t)nf * szb;
        if (sz >= idx && d[sz - idx] == last) {
            st_sf++;
            const uint8_t *p = d + sz - idx + 1;
            size_t off = 0;
            for (int i = 0; i < nf; i++) {
                size_t fs = 0;
                for (int b = 0; b < szb; b++) fs |= (size_t)p[b] << (8 * b);
                p += szb;
                if (fs == 0) continue;
                int e = decode_frame(d + off, fs);
                if (e) return e;
                off += fs;
            }
            return 0;
        }
    }
    return decode_frame(d, sz);
}
int main(int argc, char **argv) {
    if (argc < 3) { fprintf(stderr, "uso: vp9ref in.ivf out.yuv\n"); return 1; }
    FILE *in = fopen(argv[1], "rb");
    if (!in) return 1;
    out = fopen(argv[2], "wb");
    uint8_t hdr[32];
    if (fread(hdr, 1, 32, in) != 32 || memcmp(hdr, "DKIF", 4)) { fprintf(stderr, "non IVF\n"); return 1; }
    uint8_t fh[12];
    static uint8_t buf[8 << 20];
    int n = 0;
    while (fread(fh, 1, 12, in) == 12) {
        uint32_t len = fh[0] | fh[1] << 8 | fh[2] << 16 | (uint32_t)fh[3] << 24;
        if (len > sizeof buf || fread(buf, 1, len, in) != len) break;
        if (decode_chunk(buf, len)) { fprintf(stderr, "errore al pacchetto %d\n", n); return 2; }
        n++;
    }
    fprintf(stderr, "%d pacchetti, %d fotogrammi\n", n, nout);
    if (getenv("VP9DBG")) fprintf(stderr, "comp %ld sub8 %ld switch %ld seg %ld superframe %ld esistenti %ld tiles %ld nascosti %ld scalati %ld\n", st_comp, st_sub8, st_switch, st_seg, st_sf, st_exist, st_tiles, st_hidden, st_scaled);
    fclose(out);
    return 0;
}
