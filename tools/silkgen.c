/* Scrive girino/silktab.inc: le tabelle del decodificatore SILK (con gli stessi nomi del C) e gli
   offset delle strutture, dal codice di riferimento di Opus (RFC 6716). Si compila dentro la cartella
   del riferimento:
     cc -DOPUS_BUILD -Iinclude -Icelt -Isilk -Isilk/float -o silkgen silkgen.c */
#include <stdio.h>
#include <stddef.h>
#include "main.h"
#include "structs.h"
#include "resampler_structs.h"
#include "tables_gain.c"
#include "tables_LTP.c"
#include "tables_NLSF_CB_NB_MB.c"
#include "tables_NLSF_CB_WB.c"
#include "tables_other.c"
#include "tables_pitch_lag.c"
#include "tables_pulses_per_block.c"
#include "pitch_est_tables.c"
#include "resampler_rom.c"
#include "table_LSF_cos.c"

typedef struct {
    silk_decoder_state channel_state[ DECODER_NUM_CHANNELS ];
    stereo_dec_state sStereo;
    opus_int nChannelsAPI;
    opus_int nChannelsInternal;
    opus_int prev_decode_only_middle;
} silk_decoder;

static void emit(const char *name, const void *p, int bytes, int el, int sgn) {
    const char *k = el == 1 ? "db" : el == 2 ? "dw" : "dd";
    int n = bytes / el, per = el == 1 ? 24 : 16;
    printf("global %s\nalign 8\n%s:", name, name);
    for (int i = 0; i < n; i++) {
        long v = el == 1 ? (sgn ? ((const signed char *)p)[i] : ((const unsigned char *)p)[i])
               : el == 2 ? ((const short *)p)[i] : ((const int *)p)[i];
        if (i % per) printf(", %ld", v); else printf("\n    %s %ld", k, v);
    }
    printf("\n");
}
#define U8(x)  emit(#x, x, sizeof(x), 1, 0)
#define S8(x)  emit(#x, x, sizeof(x), 1, 1)
#define S16(x) emit(#x, x, sizeof(x), 2, 1)
#define S32(x) emit(#x, x, sizeof(x), 4, 1)
#define O(t, f) printf("%-40s equ %zu\n", #t "_" #f, offsetof(t, f))

static void nlsf_cb(const char *name, const silk_NLSF_CB_struct *c, const char *sfx) {
    printf("global %s\nalign 8\n%s:\n    dw %d, %d, %d, %d\n", name, name, c->nVectors, c->order,
           c->quantStepSize_Q16, c->invQuantStepSize_Q6);
    printf("    dq silk_NLSF_CB1_%s_Q8, silk_NLSF_CB1_iCDF_%s, silk_NLSF_PRED_%s_Q8, silk_NLSF_CB2_SELECT_%s\n",
           sfx, sfx, sfx, sfx);
    printf("    dq silk_NLSF_CB2_iCDF_%s, silk_NLSF_CB2_BITS_%s_Q5, silk_NLSF_DELTA_MIN_%s_Q15\n", sfx, sfx, sfx);
}

int main(void) {
    printf("; Generato da tools/silkgen.c (tabelle e strutture di SILK, riferimento RFC 6716): non modificare\n");
    /* offset delle strutture */
    O(silk_decoder_state, prev_gain_Q16); O(silk_decoder_state, exc_Q14); O(silk_decoder_state, sLPC_Q14_buf);
    O(silk_decoder_state, outBuf); O(silk_decoder_state, lagPrev); O(silk_decoder_state, LastGainIndex);
    O(silk_decoder_state, fs_kHz); O(silk_decoder_state, fs_API_hz); O(silk_decoder_state, nb_subfr);
    O(silk_decoder_state, frame_length); O(silk_decoder_state, subfr_length); O(silk_decoder_state, ltp_mem_length);
    O(silk_decoder_state, LPC_order); O(silk_decoder_state, prevNLSF_Q15); O(silk_decoder_state, first_frame_after_reset);
    O(silk_decoder_state, pitch_lag_low_bits_iCDF); O(silk_decoder_state, pitch_contour_iCDF);
    O(silk_decoder_state, nFramesDecoded); O(silk_decoder_state, nFramesPerPacket); O(silk_decoder_state, ec_prevSignalType);
    O(silk_decoder_state, ec_prevLagIndex); O(silk_decoder_state, VAD_flags); O(silk_decoder_state, LBRR_flag);
    O(silk_decoder_state, LBRR_flags); O(silk_decoder_state, resampler_state); O(silk_decoder_state, psNLSF_CB);
    O(silk_decoder_state, indices); O(silk_decoder_state, sCNG); O(silk_decoder_state, lossCnt);
    O(silk_decoder_state, prevSignalType); O(silk_decoder_state, sPLC);
    printf("%-40s equ %zu\n", "silk_decoder_state_size", sizeof(silk_decoder_state));
    O(silk_decoder_control, pitchL); O(silk_decoder_control, Gains_Q16); O(silk_decoder_control, PredCoef_Q12);
    O(silk_decoder_control, LTPCoef_Q14); O(silk_decoder_control, LTP_scale_Q14);
    printf("%-40s equ %zu\n", "silk_decoder_control_size", sizeof(silk_decoder_control));
    O(SideInfoIndices, GainsIndices); O(SideInfoIndices, LTPIndex); O(SideInfoIndices, NLSFIndices);
    O(SideInfoIndices, lagIndex); O(SideInfoIndices, contourIndex); O(SideInfoIndices, signalType);
    O(SideInfoIndices, quantOffsetType); O(SideInfoIndices, NLSFInterpCoef_Q2); O(SideInfoIndices, PERIndex);
    O(SideInfoIndices, LTP_scaleIndex); O(SideInfoIndices, Seed);
    O(silk_PLC_struct, pitchL_Q8); O(silk_PLC_struct, LTPCoef_Q14); O(silk_PLC_struct, prevLPC_Q12);
    O(silk_PLC_struct, last_frame_lost); O(silk_PLC_struct, rand_seed); O(silk_PLC_struct, randScale_Q14);
    O(silk_PLC_struct, conc_energy); O(silk_PLC_struct, conc_energy_shift); O(silk_PLC_struct, prevLTP_scale_Q14);
    O(silk_PLC_struct, prevGain_Q16); O(silk_PLC_struct, fs_kHz); O(silk_PLC_struct, nb_subfr); O(silk_PLC_struct, subfr_length);
    O(silk_CNG_struct, CNG_exc_buf_Q14); O(silk_CNG_struct, CNG_smth_NLSF_Q15); O(silk_CNG_struct, CNG_synth_state);
    O(silk_CNG_struct, CNG_smth_Gain_Q16); O(silk_CNG_struct, rand_seed); O(silk_CNG_struct, fs_kHz);
    O(silk_resampler_state_struct, sIIR); O(silk_resampler_state_struct, sFIR); O(silk_resampler_state_struct, delayBuf);
    O(silk_resampler_state_struct, resampler_function); O(silk_resampler_state_struct, batchSize);
    O(silk_resampler_state_struct, invRatio_Q16); O(silk_resampler_state_struct, FIR_Order);
    O(silk_resampler_state_struct, FIR_Fracs); O(silk_resampler_state_struct, Fs_in_kHz);
    O(silk_resampler_state_struct, Fs_out_kHz); O(silk_resampler_state_struct, inputDelay); O(silk_resampler_state_struct, Coefs);
    O(silk_NLSF_CB_struct, nVectors); O(silk_NLSF_CB_struct, order); O(silk_NLSF_CB_struct, quantStepSize_Q16);
    O(silk_NLSF_CB_struct, invQuantStepSize_Q6); O(silk_NLSF_CB_struct, CB1_NLSF_Q8); O(silk_NLSF_CB_struct, CB1_iCDF);
    O(silk_NLSF_CB_struct, pred_Q8); O(silk_NLSF_CB_struct, ec_sel); O(silk_NLSF_CB_struct, ec_iCDF);
    O(silk_NLSF_CB_struct, ec_Rates_Q5); O(silk_NLSF_CB_struct, deltaMin_Q15);
    O(stereo_dec_state, pred_prev_Q13); O(stereo_dec_state, sMid); O(stereo_dec_state, sSide);
    O(silk_decoder, channel_state); O(silk_decoder, sStereo); O(silk_decoder, nChannelsAPI);
    O(silk_decoder, nChannelsInternal); O(silk_decoder, prev_decode_only_middle);
    printf("%-40s equ %zu\n", "silk_decoder_size", sizeof(silk_decoder));

    printf("%%ifndef SILK_SOLO_OFFSET\nsection .rodata\n");
    U8(silk_gain_iCDF); U8(silk_delta_gain_iCDF);
    U8(silk_LTP_per_index_iCDF); U8(silk_LTP_gain_iCDF_0); U8(silk_LTP_gain_iCDF_1); U8(silk_LTP_gain_iCDF_2);
    S8(silk_LTP_gain_vq_0); S8(silk_LTP_gain_vq_1); S8(silk_LTP_gain_vq_2);
    printf("global silk_LTP_gain_iCDF_ptrs\nalign 8\nsilk_LTP_gain_iCDF_ptrs: dq silk_LTP_gain_iCDF_0, silk_LTP_gain_iCDF_1, silk_LTP_gain_iCDF_2\n");
    printf("global silk_LTP_vq_ptrs_Q7\nalign 8\nsilk_LTP_vq_ptrs_Q7: dq silk_LTP_gain_vq_0, silk_LTP_gain_vq_1, silk_LTP_gain_vq_2\n");
    U8(silk_NLSF_CB1_NB_MB_Q8); U8(silk_NLSF_CB1_iCDF_NB_MB); U8(silk_NLSF_CB2_SELECT_NB_MB); U8(silk_NLSF_CB2_iCDF_NB_MB);
    U8(silk_NLSF_CB2_BITS_NB_MB_Q5); U8(silk_NLSF_PRED_NB_MB_Q8); S16(silk_NLSF_DELTA_MIN_NB_MB_Q15);
    U8(silk_NLSF_CB1_WB_Q8); U8(silk_NLSF_CB1_iCDF_WB); U8(silk_NLSF_CB2_SELECT_WB); U8(silk_NLSF_CB2_iCDF_WB);
    U8(silk_NLSF_CB2_BITS_WB_Q5); U8(silk_NLSF_PRED_WB_Q8); S16(silk_NLSF_DELTA_MIN_WB_Q15);
    nlsf_cb("silk_NLSF_CB_NB_MB", &silk_NLSF_CB_NB_MB, "NB_MB");
    nlsf_cb("silk_NLSF_CB_WB", &silk_NLSF_CB_WB, "WB");
    S16(silk_stereo_pred_quant_Q13); U8(silk_stereo_pred_joint_iCDF); U8(silk_stereo_only_code_mid_iCDF);
    U8(silk_LBRR_flags_2_iCDF); U8(silk_LBRR_flags_3_iCDF);
    printf("global silk_LBRR_flags_iCDF_ptr\nalign 8\nsilk_LBRR_flags_iCDF_ptr: dq silk_LBRR_flags_2_iCDF, silk_LBRR_flags_3_iCDF\n");
    U8(silk_lsb_iCDF); U8(silk_LTPscale_iCDF); U8(silk_type_offset_VAD_iCDF); U8(silk_type_offset_no_VAD_iCDF);
    U8(silk_NLSF_interpolation_factor_iCDF); S16(silk_Quantization_Offsets_Q10); S16(silk_LTPScales_table_Q14);
    U8(silk_uniform3_iCDF); U8(silk_uniform4_iCDF); U8(silk_uniform5_iCDF); U8(silk_uniform6_iCDF);
    U8(silk_uniform8_iCDF); U8(silk_NLSF_EXT_iCDF);
    U8(silk_pitch_lag_iCDF); U8(silk_pitch_delta_iCDF); U8(silk_pitch_contour_iCDF); U8(silk_pitch_contour_NB_iCDF);
    U8(silk_pitch_contour_10_ms_iCDF); U8(silk_pitch_contour_10_ms_NB_iCDF);
    U8(silk_pulses_per_block_iCDF); U8(silk_rate_levels_iCDF); U8(silk_shell_code_table0); U8(silk_shell_code_table1);
    U8(silk_shell_code_table2); U8(silk_shell_code_table3); U8(silk_shell_code_table_offsets); U8(silk_sign_iCDF);
    S8(silk_CB_lags_stage2); S8(silk_CB_lags_stage2_10_ms); S8(silk_CB_lags_stage3); S8(silk_CB_lags_stage3_10_ms);
    S16(silk_resampler_up2_hq_0); S16(silk_resampler_up2_hq_1); S16(silk_Resampler_3_4_COEFS);
    S16(silk_Resampler_2_3_COEFS); S16(silk_Resampler_1_2_COEFS); S16(silk_Resampler_1_3_COEFS);
    S16(silk_Resampler_1_4_COEFS); S16(silk_Resampler_1_6_COEFS); S16(silk_resampler_frac_FIR_12);
    S16(silk_LSFCosTab_FIX_Q12);
    printf("%%endif\n");
    return 0;
}
