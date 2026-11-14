/* Genera girino/vp8tab.inc dalle tabelle di dixie (RFC 6386) */
#include <stdio.h>
#include "dixie.h"
#include "vp8_prob_data.h"
#include "modemv_data.h"
#include "dequant_data.h"

static void bytes(const char *name, const unsigned char *p, int n) {
    printf("%s:", name);
    for (int i = 0; i < n; i++) printf("%s%d", i % 24 ? ", " : "\n    db ", p[i]);
    printf("\n");
}
static void ints_b(const char *name, const int *p, int n) {   /* alberi: interi piccoli con segno */
    printf("%s:", name);
    for (int i = 0; i < n; i++) printf("%s%d", i % 24 ? ", " : "\n    db ", p[i]);
    printf("\n");
}
static void words(const char *name, const int *p, int n) {
    printf("%s:", name);
    for (int i = 0; i < n; i++) printf("%s%d", i % 16 ? ", " : "\n    dw ", p[i]);
    printf("\n");
}
int main(void) {
    printf("; Generato da dixie (RFC 6386, sezione 20) con gen.c: non modificare a mano\n");
    printf("section .rodata\n");
    bytes("vt_coeff_upd", &k_coeff_entropy_update_probs[0][0][0][0], sizeof k_coeff_entropy_update_probs);
    bytes("vt_coeff_def", &k_default_coeff_probs[0][0][0][0], sizeof k_default_coeff_probs);
    bytes("vt_ymode_def", k_default_y_mode_probs, 4);
    bytes("vt_uvmode_def", k_default_uv_mode_probs, 3);
    bytes("vt_mv_upd", &k_mv_entropy_update_probs[0][0], sizeof k_mv_entropy_update_probs);
    bytes("vt_mv_def", &k_default_mv_probs[0][0], sizeof k_default_mv_probs);
    bytes("vt_kf_ymode", kf_y_mode_probs, 4);
    bytes("vt_kf_uvmode", kf_uv_mode_probs, 3);
    bytes("vt_kf_bmode", &kf_b_mode_probs[0][0][0], sizeof kf_b_mode_probs);
    bytes("vt_bmode_def", default_b_mode_probs, 9);
    bytes("vt_mvcnt", &mv_counts_to_probs[0][0], sizeof mv_counts_to_probs);
    bytes("vt_split_p", split_mv_probs, 3);
    bytes("vt_submv_p", &submv_ref_probs2[0][0], sizeof submv_ref_probs2);
    ints_b("vt_kf_ytree", kf_y_mode_tree, sizeof kf_y_mode_tree / sizeof(int));
    ints_b("vt_ytree", y_mode_tree, sizeof y_mode_tree / sizeof(int));
    ints_b("vt_uvtree", uv_mode_tree, 6);
    ints_b("vt_btree", b_mode_tree, 18);
    ints_b("vt_smvtree", small_mv_tree, 14);
    ints_b("vt_mvreftree", mv_ref_tree, 8);
    ints_b("vt_submvtree", submv_ref_tree, 6);
    ints_b("vt_splittree", split_mv_tree, 6);
    ints_b("vt_mvpart", &mv_partitions[0][0], 64);
    words("vt_dcq", dc_q_lookup, 128);
    words("vt_acq", ac_q_lookup, 128);
    return 0;
}
