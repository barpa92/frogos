/* Scrive in NASM la modalita' statica di CELT a 48 kHz (girino/opusmode.inc), presa dal
   codice di riferimento di Opus (RFC 6716) con la stessa struttura di CELTMode.
   Compilazione: vedi l'intestazione di girino/opusmode.inc */
#include <stdio.h>
#include <string.h>
#include "opus_types.h"
#include "modes.h"
#include "kiss_fft.h"

static void f32(const char *lab, const float *v, int n) {
    printf("%s:", lab);
    for (int i = 0; i < n; i++) { unsigned u; memcpy(&u, &v[i], 4); printf("%s0x%08x", i % 8 ? ", " : "\n    dd ", u); }
    printf("\n");
}
static void i16(const char *lab, const short *v, int n) {
    printf("%s:", lab);
    for (int i = 0; i < n; i++) printf("%s%d", i % 16 ? ", " : "\n    dw ", v[i]);
    printf("\n");
}
static void u8(const char *lab, const unsigned char *v, int n) {
    printf("%s:", lab);
    for (int i = 0; i < n; i++) printf("%s%d", i % 24 ? ", " : "\n    db ", v[i]);
    printf("\n");
}
int main(void) {
    int err;
    const CELTMode *m = opus_custom_mode_create(48000, 960, &err);
    printf("; Generato da tools/opusmode.c (modalita' CELT 48000/960 del riferimento RFC 6716): non modificare\n");
    printf("section .data\nalign 8\nglobal o_mode\no_mode:\n");
    unsigned pe[4]; memcpy(pe, m->preemph, 16);
    printf("    dd %d, %d, %d, %d\n    dd 0x%08x, 0x%08x, 0x%08x, 0x%08x\n", m->Fs, m->overlap, m->nbEBands, m->effEBands, pe[0], pe[1], pe[2], pe[3]);
    printf("    dq om_ebands\n    dd %d, %d, %d, %d\n", m->maxLM, m->nbShortMdcts, m->shortMdctSize, m->nbAllocVectors);
    printf("    dq om_alloc, om_logn, om_window\n");
    printf("    dd %d, %d\n    dq om_kfft0, om_kfft1, om_kfft2, om_kfft3, om_trig\n", m->mdct.n, m->mdct.maxshift);
    printf("    dd %d, 0\n    dq om_cindex, om_cbits, om_ccaps\n", m->cache.size);
    for (int k = 0; k < 4; k++) {
        const kiss_fft_state *s = m->mdct.kfft[k];
        unsigned sc; memcpy(&sc, &s->scale, 4);
        printf("om_kfft%d:\n    dd %d, 0x%08x, %d\n    dw", k, s->nfft, sc, s->shift);
        for (int i = 0; i < 16; i++) printf("%s %d", i ? "," : "", s->factors[i]);
        printf("\n    dd 0\n    dq om_bitrev%d, om_twiddles\n", k);
    }
    printf("section .rodata\n");
    i16("om_ebands", m->eBands, m->nbEBands + 2);
    u8("om_alloc", m->allocVectors, m->nbAllocVectors * m->nbEBands);
    i16("om_logn", m->logN, m->nbEBands);
    f32("om_window", m->window, m->overlap);
    f32("om_trig", m->mdct.trig, m->mdct.n / 4 + 1);
    for (int k = 0; k < 4; k++) { char l[32]; sprintf(l, "om_bitrev%d", k); i16(l, m->mdct.kfft[k]->bitrev, m->mdct.kfft[k]->nfft); }
    f32("om_twiddles", (const float *)m->mdct.kfft[0]->twiddles, 2 * m->mdct.kfft[0]->nfft);
    int ni = (m->maxLM + 2) * m->nbEBands;
    i16("om_cindex", m->cache.index, ni);
    u8("om_cbits", m->cache.bits, m->cache.size);
    u8("om_ccaps", m->cache.caps, (m->maxLM + 1) * 2 * m->nbEBands);
    return 0;
}
