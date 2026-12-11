/* SBR del modello (ISO/IEC 14496-3, 4.6.18): banchi QMF come nella norma, il resto (tabelle
 * delle frequenze, filtro inverso, guadagni, rumore, sinusoidi) come FFmpeg, contro cui si prova. */
#include <string.h>
#include <math.h>
#include "sbrc.h"
#include "aactab.h"
#include "psc.h"

static double qa[32][64][2];    /* analisi: 2 exp(i pi (k+1/2)(2n-1/2)/64) */
static double qs[128][64][2];   /* sintesi: exp(i pi (k+1/2)(2n-255)/128) / 64 */
static int q_ok;

/* lettore di bit (lo stesso di aacc.c) */
static uint32_t gb(Aac *a, int n)
{
    const uint8_t *p = a->bp + (a->pos >> 3);
    uint64_t v = 0;
    for (int i = 0; i < 8; i++) v = v << 8 | p[i];
    v <<= a->pos & 7;
    a->pos += n;
    if (a->pos > a->end) a->err = 1;
    return n ? (uint32_t)(v >> (64 - n)) : 0;
}

static int huff(Aac *a, const int16_t *t)   /* simboli con 128 aggiunto */
{
    int n = 0;
    for (;;) {
        int c = t[2 * n + gb(a, 1)];
        if (c < 0) return ~c - 128;
        n = c;
    }
}

static void turnoff(SbrHdr *h, SbrCh *d0, SbrCh *d1)
{
    h->start = 0;
    h->ready = 0;
    h->kx[1] = 32;
    h->m[1] = 0;
    d0->e_a[1] = d1->e_a[1] = -1;
    h->start_freq = h->stop_freq = h->xover = h->freq_scale = h->alter_scale = h->noise_bands = -1;
}

void sbr_init(Aac *a)
{
    if (!q_ok) {
        for (int k = 0; k < 32; k++)
            for (int n = 0; n < 64; n++) {
                int j = ((2 * k + 1) * (4 * n - 1)) & 511;
                qa[k][n][0] = 2.0 * cos512[j];
                qa[k][n][1] = 2.0 * cos512[(j - 128) & 511];
            }
        for (int n = 0; n < 128; n++)
            for (int k = 0; k < 64; k++) {
                int j = ((2 * k + 1) * (2 * n - 255)) & 511;
                qs[n][k][0] = cos512[j] * (1.0 / 64);
                qs[n][k][1] = cos512[(j - 128) & 511] * (1.0 / 64);
            }
        q_ok = 1;
    }
    for (int e = 0; e < AAC_MAXEL; e++) {
        SbrHdr *h = &a->sh[e];
        h->kx[0] = 32;
        turnoff(h, &a->sc[0], &a->sc[0]);
    }
    for (int c = 0; c < AAC_MAXCH; c++) a->sc[c].e_a[1] = -1;
}

/* ---------------------------------------------------------------- tabelle delle frequenze */
static void sort16(uint16_t *v, int n)
{
    for (int i = 1; i < n; i++)
        for (int j = i; j > 0 && v[j - 1] > v[j]; j--) {
            uint16_t t = v[j]; v[j] = v[j - 1]; v[j - 1] = t;
        }
}

static void sorts16(int16_t *v, int n)
{
    for (int i = 1; i < n; i++)
        for (int j = i; j > 0 && v[j - 1] > v[j]; j--) {
            int16_t t = v[j]; v[j] = v[j - 1]; v[j - 1] = t;
        }
}

/* arrotondamenti come in virgola mobile a 32 bit (FFmpeg usa float) */
static float f32(double x) { return (float)x; }

/* log2 e potenza deterministici, con le stesse operazioni in aac.asm (niente libm) */
static double dlog2(double x)       /* x > 0 */
{
    union { double d; uint64_t u; } v = { x };
    int e = (int)((v.u >> 52) & 0x7ff) - 1023;
    v.u = (v.u & 0x000fffffffffffffull) | 0x3ff0000000000000ull;
    double m = v.d;
    if (m > 1.4142135623730951) { m *= 0.5; e++; }
    double t = (m - 1.0) / (m + 1.0), t2 = t * t, s = 0.0;
    for (int k = 27; k >= 1; k -= 2) s = s * t2 + 1.0 / k;
    return (double)e + 2.0 * t * s * 1.4426950408889634;
}

static double dexp2(double y)
{
    int n = (int)y;
    if ((double)n > y) n--;
    double x = (y - n) * 0.6931471805599453, s = 1.0;
    for (int k = 20; k >= 1; k--) s = 1.0 + s * x / k;
    union { double d; uint64_t u; } v = { .u = (uint64_t)(n + 1023) << 52 };
    return s * v.d;
}

static double dpow(double b, double y) { return dexp2(y * dlog2(b)); }

static void make_bands(int16_t *bands, int start, int stop, int num)
{
    float base = f32(dpow((double)f32((double)stop / start), (double)f32(1.0 / num)));
    float prod = start;
    int prev = start;
    for (int k = 0; k < num - 1; k++) {
        prod = f32((double)prod * base);
        int pres = (int)nearbyint(prod);
        bands[k] = pres - prev;
        prev = pres;
    }
    bands[num - 1] = stop - prev;
}

static int log2b(int num, int den, double mul)  /* lrintf(mul * log2f(num / (float)den)) */
{
    float r = f32((double)num / den);
    float l = f32(dlog2(r));
    return (int)nearbyint(f32(mul * l));
}

static int in_tab(const int16_t *t, int last, int v)
{
    for (int i = 0; i <= last; i++) if (t[i] == v) return 1;
    return 0;
}

static void make_lim(SbrHdr *h)
{
    if (h->lim_bands > 0) {
        static const double warped[3] = { 1.32715174233856803909, 1.18509277094158210129, 1.11987160404675912501 };
        float w = f32(warped[h->lim_bands - 1]);
        int16_t pb[7];
        pb[0] = h->kx[1];
        for (int k = 1; k <= h->num_patches; k++) pb[k] = pb[k - 1] + h->patch_num[k - 1];
        memcpy(h->f_lim, h->f_low, (h->n[0] + 1) * sizeof(h->f_low[0]));
        for (int k = 1; k < h->num_patches; k++) h->f_lim[h->n[0] + k] = pb[k];
        sort16(h->f_lim, h->num_patches + h->n[0]);
        h->n_lim = h->n[0] + h->num_patches - 1;
        uint16_t *in = h->f_lim + 1, *out = h->f_lim;
        while (out < h->f_lim + h->n_lim) {
            if (*in >= f32((double)*out * w)) {
                *++out = *in++;
            } else if (*in == *out || !in_tab(pb, h->num_patches, *in)) {
                in++;
                h->n_lim--;
            } else if (!in_tab(pb, h->num_patches, *out)) {
                *out = *in++;
                h->n_lim--;
            } else {
                *++out = *in++;
            }
        }
    } else {
        h->f_lim[0] = h->f_low[0];
        h->f_lim[1] = h->f_low[h->n[0]];
        h->n_lim = 1;
    }
}

static int make_master(SbrHdr *h, int rate)
{
    const int8_t *off;
    switch (rate) {
    case 16000: off = sbr_offset; break;
    case 22050: off = sbr_offset + 16; break;
    case 24000: off = sbr_offset + 32; break;
    case 32000: off = sbr_offset + 48; break;
    case 44100: case 48000: case 64000: off = sbr_offset + 64; break;
    case 88200: case 96000: case 128000: case 176400: case 192000: off = sbr_offset + 80; break;
    default: return -1;
    }
    int temp = rate < 32000 ? 3000 : rate < 64000 ? 4000 : 5000;
    int start_min = ((temp << 7) + (rate >> 1)) / rate;
    int stop_min = ((temp << 8) + (rate >> 1)) / rate;
    h->k[0] = start_min + off[h->start_freq];
    if (h->stop_freq < 14) {
        int16_t dk[13];
        h->k[2] = stop_min;
        make_bands(dk, stop_min, 64, 13);
        sorts16(dk, 13);
        for (int k = 0; k < h->stop_freq; k++) h->k[2] += dk[k];
    } else if (h->stop_freq == 14) {
        h->k[2] = 2 * h->k[0];
    } else {
        h->k[2] = 3 * h->k[0];
    }
    if (h->k[2] > 64) h->k[2] = 64;
    int maxq = rate <= 32000 ? 48 : rate == 44100 ? 35 : 32;
    if (h->k[2] - h->k[0] > maxq) return -1;
    if (!h->freq_scale) {
        int dk = h->alter_scale + 1;
        h->n_master = ((h->k[2] - h->k[0] + (dk & 2)) >> dk) << 1;
        if (h->n_master <= 0 || h->xover >= h->n_master) return -1;
        for (int k = 1; k <= h->n_master; k++) h->f_master[k] = dk;
        int diff = h->k[2] - h->k[0] - h->n_master * dk;
        if (diff < 0) {
            h->f_master[1]--;
            h->f_master[2] -= diff < -1;
        } else if (diff) {
            h->f_master[h->n_master]++;
        }
        h->f_master[0] = h->k[0];
        for (int k = 1; k <= h->n_master; k++) h->f_master[k] += h->f_master[k - 1];
    } else {
        int half = 7 - h->freq_scale, two, nb0;
        int16_t vk0[49];
        if (49 * h->k[2] > 110 * h->k[0]) { two = 1; h->k[1] = 2 * h->k[0]; }
        else { two = 0; h->k[1] = h->k[2]; }
        nb0 = log2b(h->k[1], h->k[0], half) * 2;
        if (nb0 <= 0) return -1;
        vk0[0] = 0;
        make_bands(vk0 + 1, h->k[0], h->k[1], nb0);
        sorts16(vk0 + 1, nb0);
        int vdk0_max = vk0[nb0];
        vk0[0] = h->k[0];
        for (int k = 1; k <= nb0; k++) {
            if (vk0[k] <= 0) return -1;
            vk0[k] += vk0[k - 1];
        }
        if (two) {
            int16_t vk1[49];
            double iw = h->alter_scale ? (double)f32(0.76923076923076923077) : 1.0;
            float r = f32((double)h->k[2] / h->k[1]);
            int nb1 = (int)nearbyint(f32((double)f32(half * iw) * f32(dlog2(r)))) * 2;
            make_bands(vk1 + 1, h->k[1], h->k[2], nb1);
            int vdk1_min = vk1[1];
            for (int i = 2; i <= nb1; i++) if (vk1[i] < vdk1_min) vdk1_min = vk1[i];
            if (vdk1_min < vdk0_max) {
                sorts16(vk1 + 1, nb1);
                int ch = vdk0_max - vk1[1], c2 = (vk1[nb1] - vk1[1]) >> 1;
                if (c2 < ch) ch = c2;
                vk1[1] += ch;
                vk1[nb1] -= ch;
            }
            sorts16(vk1 + 1, nb1);
            vk1[0] = h->k[1];
            for (int k = 1; k <= nb1; k++) {
                if (vk1[k] <= 0) return -1;
                vk1[k] += vk1[k - 1];
            }
            h->n_master = nb0 + nb1;
            if (h->xover >= h->n_master) return -1;
            for (int i = 0; i <= nb0; i++) h->f_master[i] = vk0[i];
            for (int i = 1; i <= nb1; i++) h->f_master[nb0 + i] = vk1[i];
        } else {
            h->n_master = nb0;
            if (h->xover >= h->n_master) return -1;
            for (int i = 0; i <= nb0; i++) h->f_master[i] = vk0[i];
        }
    }
    return 0;
}

static int patches(SbrHdr *h, int rate)
{
    int i, k, last_k = -1, last_msb = -1, sb = 0;
    int msb = h->k[0], usb = h->kx[1];
    int goal = ((1000 << 11) + (rate >> 1)) / rate;
    h->num_patches = 0;
    if (goal < h->kx[1] + h->m[1]) {
        for (k = 0; h->f_master[k] < goal; k++) ;
    } else
        k = h->n_master;
    do {
        int odd = 0;
        if (k == last_k && msb == last_msb) return -1;
        last_k = k;
        last_msb = msb;
        for (i = k; i == k || sb > (h->k[0] - 1 + msb - odd); i--) {
            sb = h->f_master[i];
            odd = (sb + h->k[0]) & 1;
        }
        if (h->num_patches > 5) return -1;
        int n = sb - usb > 0 ? sb - usb : 0;
        h->patch_num[h->num_patches] = n;
        h->patch_start[h->num_patches] = h->k[0] - odd - n;
        if (n > 0) {
            usb = sb;
            msb = sb;
            h->num_patches++;
        } else
            msb = h->kx[1];
        if (h->f_master[k] - sb < 3) k = h->n_master;
    } while (sb != h->kx[1] + h->m[1]);
    if (h->num_patches > 1 && h->patch_num[h->num_patches - 1] < 3) h->num_patches--;
    return 0;
}

static int make_derived(SbrHdr *h, int rate, SbrCh *d0, SbrCh *d1)
{
    h->n[1] = h->n_master - h->xover;
    h->n[0] = (h->n[1] + 1) >> 1;
    memcpy(h->f_high, &h->f_master[h->xover], (h->n[1] + 1) * sizeof(h->f_master[0]));
    h->m[1] = h->f_high[h->n[1]] - h->f_high[0];
    h->kx[1] = h->f_high[0];
    if (h->kx[1] + h->m[1] > 64 || h->kx[1] > 32) return -1;
    h->f_low[0] = h->f_high[0];
    int temp = h->n[1] & 1;
    for (int k = 1; k <= h->n[0]; k++) h->f_low[k] = h->f_high[2 * k - temp];
    h->n_q = log2b(h->k[2], h->kx[1], h->noise_bands);
    if (h->n_q < 1) h->n_q = 1;
    if (h->n_q > 5) { h->n_q = 1; return -1; }
    h->f_noise[0] = h->f_low[0];
    temp = 0;
    for (int k = 1; k <= h->n_q; k++) {
        temp += (h->n[0] - temp) / (h->n_q + 1 - k);
        h->f_noise[k] = h->f_low[temp];
    }
    if (patches(h, rate) < 0) return -1;
    make_lim(h);
    d0->f_noise = d1->f_noise = 0;
    return 0;
}

/* ---------------------------------------------------------------- lettura */
static void read_header(Aac *a, SbrHdr *h)
{
    int old_lim = h->lim_bands;
    int old[6] = { h->start_freq, h->stop_freq, h->xover, h->freq_scale, h->alter_scale, h->noise_bands };
    h->start = 1;
    h->ready = 0;
    h->amp_res_hdr = gb(a, 1);
    h->start_freq = gb(a, 4);
    h->stop_freq = gb(a, 4);
    h->xover = gb(a, 3);
    gb(a, 2);
    int x1 = gb(a, 1), x2 = gb(a, 1);
    if (x1) {
        h->freq_scale = gb(a, 2);
        h->alter_scale = gb(a, 1);
        h->noise_bands = gb(a, 2);
    } else {
        h->freq_scale = 2;
        h->alter_scale = 1;
        h->noise_bands = 2;
    }
    if (old[0] != h->start_freq || old[1] != h->stop_freq || old[2] != h->xover ||
        old[3] != h->freq_scale || old[4] != h->alter_scale || old[5] != h->noise_bands)
        h->reset = 1;
    if (x2) {
        h->lim_bands = gb(a, 2);
        h->lim_gains = gb(a, 2);
        h->interpol = gb(a, 1);
        h->smoothing = gb(a, 1);
    } else {
        h->lim_bands = 2;
        h->lim_gains = 2;
        h->interpol = 1;
        h->smoothing = 1;
    }
    if (h->lim_bands != old_lim && !h->reset) make_lim(h);
}

static int read_grid(Aac *a, SbrHdr *h, SbrCh *d)
{
    static const int8_t ceil_log2[] = { 0, 1, 2, 2, 3, 3 };
    int ptr = 0, trail = 16, lead, rtrail, nenv;
    int old = d->num_env;
    d->freq_res[0] = d->freq_res[d->num_env];
    d->amp_res = h->amp_res_hdr;
    d->t_env_old = d->t_env[old];
    int fc = gb(a, 2);
    switch (fc) {
    case 0:     /* FIXFIX */
        nenv = 1 << gb(a, 2);
        if (nenv > 5) return -1;
        d->num_env = nenv;
        lead = nenv - 1;
        if (nenv == 1) d->amp_res = 0;
        d->t_env[0] = 0;
        d->t_env[nenv] = trail;
        trail = (trail + (nenv >> 1)) / nenv;
        for (int i = 0; i < lead; i++) d->t_env[i + 1] = d->t_env[i] + trail;
        d->freq_res[1] = gb(a, 1);
        for (int i = 1; i < nenv; i++) d->freq_res[i + 1] = d->freq_res[1];
        break;
    case 1:     /* FIXVAR */
        trail += gb(a, 2);
        rtrail = gb(a, 2);
        d->num_env = rtrail + 1;
        d->t_env[0] = 0;
        d->t_env[d->num_env] = trail;
        for (int i = rtrail; i > 0; i--) d->t_env[i] = d->t_env[i + 1] - 2 * gb(a, 2) - 2;
        ptr = gb(a, ceil_log2[d->num_env]);
        for (int i = 0; i < d->num_env; i++) d->freq_res[d->num_env - i] = gb(a, 1);
        break;
    case 2:     /* VARFIX */
        d->t_env[0] = gb(a, 2);
        lead = gb(a, 2);
        d->num_env = lead + 1;
        d->t_env[d->num_env] = trail;
        for (int i = 0; i < lead; i++) d->t_env[i + 1] = d->t_env[i] + 2 * gb(a, 2) + 2;
        ptr = gb(a, ceil_log2[d->num_env]);
        for (int i = 0; i < d->num_env; i++) d->freq_res[i + 1] = gb(a, 1);
        break;
    default:    /* VARVAR */
        d->t_env[0] = gb(a, 2);
        trail += gb(a, 2);
        lead = gb(a, 2);
        rtrail = gb(a, 2);
        nenv = lead + rtrail + 1;
        if (nenv > 5) return -1;
        d->num_env = nenv;
        d->t_env[nenv] = trail;
        for (int i = 0; i < lead; i++) d->t_env[i + 1] = d->t_env[i] + 2 * gb(a, 2) + 2;
        for (int i = nenv - 1; i >= nenv - rtrail; i--) d->t_env[i] = d->t_env[i + 1] - 2 * gb(a, 2) - 2;
        ptr = gb(a, ceil_log2[nenv]);
        for (int i = 0; i < nenv; i++) d->freq_res[i + 1] = gb(a, 1);
        break;
    }
    d->frame_class = fc;
    if (ptr > d->num_env + 1) return -1;
    for (int i = 1; i <= d->num_env; i++)
        if (d->t_env[i - 1] >= d->t_env[i]) return -1;
    d->num_noise = (d->num_env > 1) + 1;
    d->t_q[0] = d->t_env[0];
    d->t_q[d->num_noise] = d->t_env[d->num_env];
    if (d->num_noise > 1) {
        int idx;
        if (fc == 0) idx = d->num_env >> 1;
        else if (fc & 1) idx = d->num_env - (ptr - 1 > 1 ? ptr - 1 : 1);
        else idx = !ptr ? 1 : ptr == 1 ? d->num_env - 1 : ptr - 1;
        d->t_q[1] = d->t_env[idx];
    }
    d->e_a[0] = -(d->e_a[1] != old);
    d->e_a[1] = -1;
    if ((fc & 1) && ptr) d->e_a[1] = d->num_env + 1 - ptr;
    else if (fc == 2 && ptr > 1) d->e_a[1] = ptr - 1;
    return 0;
}

static void copy_grid(SbrCh *dst, const SbrCh *src)
{
    dst->freq_res[0] = dst->freq_res[dst->num_env];
    dst->t_env_old = dst->t_env[dst->num_env];
    dst->e_a[0] = -(dst->e_a[1] != dst->num_env);
    memcpy(dst->freq_res + 1, src->freq_res + 1, 8);
    memcpy(dst->t_env, src->t_env, sizeof(dst->t_env));
    memcpy(dst->t_q, src->t_q, sizeof(dst->t_q));
    dst->num_env = src->num_env;
    dst->amp_res = src->amp_res;
    dst->num_noise = src->num_noise;
    dst->frame_class = src->frame_class;
    dst->e_a[1] = src->e_a[1];
}

static void read_dtdf(Aac *a, SbrCh *d)
{
    for (int i = 0; i < d->num_env; i++) d->df_env[i] = gb(a, 1);
    for (int i = 0; i < d->num_noise; i++) d->df_noise[i] = gb(a, 1);
}

static void read_invf(Aac *a, SbrHdr *h, SbrCh *d)
{
    memcpy(d->invf[1], d->invf[0], 5);
    for (int i = 0; i < h->n_q; i++) d->invf[0][i] = gb(a, 2);
}

static int read_env(Aac *a, SbrHdr *h, SbrCh *d, int ch)
{
    int bits;
    const int16_t *th, *fh;
    int delta = (ch == 1 && h->coupling == 1) + 1;
    int odd = h->n[1] & 1;
    if (h->coupling && ch) {
        if (d->amp_res) { bits = 5; th = hsbr6; fh = hsbr7; }
        else { bits = 6; th = hsbr2; fh = hsbr3; }
    } else {
        if (d->amp_res) { bits = 6; th = hsbr4; fh = hsbr5; }
        else { bits = 7; th = hsbr0; fh = hsbr1; }
    }
    for (int i = 0; i < d->num_env; i++) {
        int nb = h->n[d->freq_res[i + 1]];
        if (d->df_env[i]) {
            for (int j = 0; j < nb; j++) {
                int k;
                if (d->freq_res[i + 1] == d->freq_res[i]) k = j;
                else if (d->freq_res[i + 1]) k = (j + odd) >> 1;
                else k = j ? 2 * j - odd : 0;
                int v = d->env_q[i][k] + delta * huff(a, th);
                if ((unsigned)v > 127) return -1;
                d->env_q[i + 1][j] = v;
            }
        } else {
            d->env_q[i + 1][0] = delta * gb(a, bits);
            for (int j = 1; j < nb; j++) {
                int v = d->env_q[i + 1][j - 1] + delta * huff(a, fh);
                if ((unsigned)v > 127) return -1;
                d->env_q[i + 1][j] = v;
            }
        }
    }
    memcpy(d->env_q[0], d->env_q[d->num_env], sizeof(d->env_q[0]));
    return 0;
}

static int read_noise(Aac *a, SbrHdr *h, SbrCh *d, int ch)
{
    const int16_t *th, *fh;
    int delta = (ch == 1 && h->coupling == 1) + 1;
    if (h->coupling && ch) { th = hsbr9; fh = hsbr7; }
    else { th = hsbr8; fh = hsbr5; }
    for (int i = 0; i < d->num_noise; i++) {
        if (d->df_noise[i]) {
            for (int j = 0; j < h->n_q; j++) {
                int v = d->noise_q[i][j] + delta * huff(a, th);
                if ((unsigned)v > 30) return -1;
                d->noise_q[i + 1][j] = v;
            }
        } else {
            d->noise_q[i + 1][0] = delta * gb(a, 5);
            for (int j = 1; j < h->n_q; j++) {
                int v = d->noise_q[i + 1][j - 1] + delta * huff(a, fh);
                if ((unsigned)v > 30) return -1;
                d->noise_q[i + 1][j] = v;
            }
        }
    }
    memcpy(d->noise_q[0], d->noise_q[d->num_noise], sizeof(d->noise_q[0]));
    return 0;
}

static void read_harm(Aac *a, SbrHdr *h, SbrCh *d)
{
    if ((d->add_harm_flag = gb(a, 1)))
        for (int i = 0; i < h->n[1]; i++) d->add_harm[i] = gb(a, 1);
}

static int read_data(Aac *a, SbrHdr *h, SbrCh *d0, SbrCh *d1, int id)
{
    h->id = id;
    h->ready = 1;
    if (id == 0) {                      /* SCE */
        if (gb(a, 1)) gb(a, 4);
        if (read_grid(a, h, d0)) return -1;
        read_dtdf(a, d0);
        read_invf(a, h, d0);
        if (read_env(a, h, d0, 0) || read_noise(a, h, d0, 0)) return -2;
        read_harm(a, h, d0);
    } else if (id == 1) {               /* CPE */
        if (gb(a, 1)) gb(a, 8);
        if ((h->coupling = gb(a, 1))) {
            if (read_grid(a, h, d0)) return -1;
            copy_grid(d1, d0);
            read_dtdf(a, d0);
            read_dtdf(a, d1);
            read_invf(a, h, d0);
            memcpy(d1->invf[1], d1->invf[0], 5);
            memcpy(d1->invf[0], d0->invf[0], 5);
            if (read_env(a, h, d0, 0) || read_noise(a, h, d0, 0) ||
                read_env(a, h, d1, 1) || read_noise(a, h, d1, 1)) return -2;
        } else {
            if (read_grid(a, h, d0) || read_grid(a, h, d1)) return -1;
            read_dtdf(a, d0);
            read_dtdf(a, d1);
            read_invf(a, h, d0);
            read_invf(a, h, d1);
            if (read_env(a, h, d0, 0) || read_env(a, h, d1, 1) ||
                read_noise(a, h, d0, 0) || read_noise(a, h, d1, 1)) return -2;
        }
        read_harm(a, h, d0);
        read_harm(a, h, d1);
    } else
        return -1;
    if (gb(a, 1)) {                     /* bs_extended_data */
        int left = gb(a, 4);
        if (left == 15) left += gb(a, 8);
        left <<= 3;
        while (left > 7) {
            left -= 2;
            int id2 = gb(a, 2);
            if (id2 == 2 && a->ps != 0) {
                left -= ps_read(a, left);
            } else {
                a->pos += left;
                left = 0;
            }
        }
        if (left > 0) a->pos += left;
    }
    return 0;
}

/* extension_payload con SBR: la posizione e' dopo i 4 bit del tipo */
int sbr_extension(Aac *a, AacEl *el, int crc, int cnt)
{
    int e = el - a->el;
    SbrHdr *h = &a->sh[e];
    SbrCh *d0 = &a->sc[el->ch], *d1 = el->type == 1 ? &a->sc[el->ch + 1] : &a->sc[AAC_MAXCH];  /* il secondo canale dell'elemento, se c'e' */
    int64_t p0 = a->pos;
    h->reset = 0;
    if (crc) a->pos += 10;
    h->kx[0] = h->kx[1];
    h->m[0] = h->m[1];
    h->pushed = 1;
    if (gb(a, 1)) read_header(a, h);
    if (h->reset) {
        if (make_master(h, 2 * a->rate) < 0 || make_derived(h, 2 * a->rate, d0, d1) < 0)
            turnoff(h, d0, d1);
    }
    if (h->start) {
        int r = read_data(a, h, d0, d1, el->type);
        if (r == -1) turnoff(h, d0, d1);
        else if (r < 0) {           /* FFmpeg: errore nell'inviluppo -> fotogramma perso */
            turnoff(h, d0, d1);
        }
    }
    int nb = (int)(a->pos - p0);
    int al = (cnt * 8 - 4 - nb) & 7;
    if ((nb + al + 4) >> 3 > cnt) turnoff(h, d0, d1);  /* letto troppo, come FFmpeg */
    return 0;
}

/* ---------------------------------------------------------------- QMF */
static void qmf_analysis(SbrCh *d, const double *in, double W[32][32][2])
{
    double u[64];
    for (int l = 0; l < 32; l++) {
        memmove(d->ana + 32, d->ana, 288 * sizeof(double));
        for (int j = 0; j < 32; j++) d->ana[31 - j] = in[32 * l + j];
        for (int n = 0; n < 64; n++) {
            double s = 0.0;
            for (int j = 0; j < 5; j++) s += d->ana[n + 64 * j] * sbr_qmfwin[2 * (n + 64 * j)];
            u[n] = s;
        }
        for (int k = 0; k < 32; k++) {
            double re = 0.0, im = 0.0;
            for (int n = 0; n < 64; n++) {
                re += u[n] * qa[k][n][0];
                im += u[n] * qa[k][n][1];
            }
            W[l][k][0] = re;
            W[l][k][1] = im;
        }
    }
}

static void qmf_synthesis(SbrCh *d, double X[38][64][2], double *out)
{
    for (int l = 0; l < 32; l++) {
        memmove(d->syn + 128, d->syn, 1152 * sizeof(double));
        for (int n = 0; n < 128; n++) {
            double s = 0.0;
            for (int k = 0; k < 64; k++) s += X[l][k][0] * qs[n][k][0] - X[l][k][1] * qs[n][k][1];
            d->syn[n] = s;
        }
        for (int n = 0; n < 64; n++) {
            double s = 0.0;
            for (int i = 0; i < 5; i++) {
                s += d->syn[256 * i + n] * sbr_qmfwin[128 * i + n];
                s += d->syn[256 * i + 192 + n] * sbr_qmfwin[128 * i + 64 + n];
            }
            out[64 * l + n] = s;
        }
    }
}

/* ---------------------------------------------------------------- generazione e regolazione */
static void dequant(SbrHdr *h, SbrCh *d0, SbrCh *d1, int id)
{
    if (id == 1 && h->coupling) {
        int pan = d0->amp_res ? 12 : 24;
        for (int e = 1; e <= d0->num_env; e++)
            for (int k = 0; k < h->n[d0->freq_res[e]]; k++) {
                double t1, t2;
                if (d0->amp_res) {
                    t1 = ldexp(1.0, d0->env_q[e][k] + 7);
                    t2 = ldexp(1.0, pan - d1->env_q[e][k]);
                } else {
                    t1 = ldexp(1.0, (d0->env_q[e][k] >> 1) + 7) * ((d0->env_q[e][k] & 1) ? M_SQRT2 : 1.0);
                    int p = pan - d1->env_q[e][k];
                    t2 = ldexp(1.0, p >> 1) * ((p & 1) ? M_SQRT2 : 1.0);
                }
                if (t1 > 1e20) t1 = 1;
                double fac = t1 / (1.0 + t2);
                d0->env[e][k] = fac;
                d1->env[e][k] = fac * t2;
            }
        for (int e = 1; e <= d0->num_noise; e++)
            for (int k = 0; k < h->n_q; k++) {
                double t1 = ldexp(1.0, 6 - d0->noise_q[e][k] + 1);
                double t2 = ldexp(1.0, 12 - d1->noise_q[e][k]);
                double fac = t1 / (1.0 + t2);
                d0->noise[e][k] = fac;
                d1->noise[e][k] = fac * t2;
            }
    } else {
        for (int c = 0; c < (id == 1) + 1; c++) {
            SbrCh *d = c ? d1 : d0;
            for (int e = 1; e <= d->num_env; e++)
                for (int k = 0; k < h->n[d->freq_res[e]]; k++) {
                    double v;
                    if (d->amp_res) v = ldexp(1.0, d->env_q[e][k] + 6);
                    else v = ldexp(1.0, (d->env_q[e][k] >> 1) + 6) * ((d->env_q[e][k] & 1) ? M_SQRT2 : 1.0);
                    if (v > 1e20) v = 1;
                    d->env[e][k] = v;
                }
            for (int e = 1; e <= d->num_noise; e++)
                for (int k = 0; k < h->n_q; k++) d->noise[e][k] = ldexp(1.0, 6 - d->noise_q[e][k]);
        }
    }
}

static void inverse_filter(Aac *a, int k0)
{
    for (int k = 0; k < k0; k++) {
        double (*x)[2] = a->X_low[k];
        double phi[3][2][2];
        double r2 = x[0][0] * x[2][0] + x[0][1] * x[2][1];
        double i2 = x[0][0] * x[2][1] - x[0][1] * x[2][0];
        double r1 = 0, i1 = 0, r0 = 0;
        for (int i = 1; i < 38; i++) {
            r0 += x[i][0] * x[i][0] + x[i][1] * x[i][1];
            r1 += x[i][0] * x[i + 1][0] + x[i][1] * x[i + 1][1];
            i1 += x[i][0] * x[i + 1][1] - x[i][1] * x[i + 1][0];
            r2 += x[i][0] * x[i + 2][0] + x[i][1] * x[i + 2][1];
            i2 += x[i][0] * x[i + 2][1] - x[i][1] * x[i + 2][0];
        }
        phi[0][1][0] = r2;
        phi[0][1][1] = i2;
        phi[2][1][0] = r0 + x[0][0] * x[0][0] + x[0][1] * x[0][1];
        phi[1][0][0] = r0 + x[38][0] * x[38][0] + x[38][1] * x[38][1];
        phi[1][1][0] = r1 + x[0][0] * x[1][0] + x[0][1] * x[1][1];
        phi[1][1][1] = i1 + x[0][0] * x[1][1] - x[0][1] * x[1][0];
        phi[0][0][0] = r1 + x[38][0] * x[39][0] + x[38][1] * x[39][1];
        phi[0][0][1] = i1 + x[38][0] * x[39][1] - x[38][1] * x[39][0];
        double dk = phi[2][1][0] * phi[1][0][0] -
                    (phi[1][1][0] * phi[1][1][0] + phi[1][1][1] * phi[1][1][1]) / 1.000001;
        double *a1 = a->alpha1[k], *a0 = a->alpha0[k];
        if (dk == 0.0) {
            a1[0] = a1[1] = 0;
        } else {
            double tr = phi[0][0][0] * phi[1][1][0] - phi[0][0][1] * phi[1][1][1] - phi[0][1][0] * phi[1][0][0];
            double ti = phi[0][0][0] * phi[1][1][1] + phi[0][0][1] * phi[1][1][0] - phi[0][1][1] * phi[1][0][0];
            a1[0] = tr / dk;
            a1[1] = ti / dk;
        }
        if (phi[1][0][0] == 0.0) {
            a0[0] = a0[1] = 0;
        } else {
            double tr = phi[0][0][0] + a1[0] * phi[1][1][0] + a1[1] * phi[1][1][1];
            double ti = phi[0][0][1] + a1[1] * phi[1][1][0] - a1[0] * phi[1][1][1];
            a0[0] = -tr / phi[1][0][0];
            a0[1] = -ti / phi[1][0][0];
        }
        if (a1[0] * a1[0] + a1[1] * a1[1] >= 16.0 || a0[0] * a0[0] + a0[1] * a0[1] >= 16.0)
            a1[0] = a1[1] = a0[0] = a0[1] = 0;
    }
}

static void chirp(SbrHdr *h, SbrCh *d)
{
    static const double tab[4] = { 0.0, 0.75, 0.9, 0.98 };
    for (int i = 0; i < h->n_q; i++) {
        double bw = d->invf[0][i] + d->invf[1][i] == 1 ? 0.6 : tab[d->invf[0][i]];
        if (bw < d->bw[i]) bw = 0.75 * bw + 0.25 * d->bw[i];
        else bw = 0.90625 * bw + 0.09375 * d->bw[i];
        d->bw[i] = bw < 0.015625 ? 0.0 : bw;
    }
}

static int hf_gen(Aac *a, SbrHdr *h, SbrCh *d)
{
    int g = 0, k = h->kx[1];
    for (int j = 0; j < h->num_patches; j++)
        for (int x = 0; x < h->patch_num[j]; x++, k++) {
            int p = h->patch_start[j] + x;
            while (g <= h->n_q && k >= h->f_noise[g]) g++;
            g--;
            if (g < 0) return -1;
            double bw = d->bw[g];
            double al[4];
            al[0] = a->alpha1[p][0] * bw * bw;
            al[1] = a->alpha1[p][1] * bw * bw;
            al[2] = a->alpha0[p][0] * bw;
            al[3] = a->alpha0[p][1] * bw;
            double (*xh)[2] = a->X_high[k] + 2, (*xl)[2] = a->X_low[p] + 2;
            for (int i = 2 * d->t_env[0]; i < 2 * d->t_env[d->num_env]; i++) {
                xh[i][0] = xl[i - 2][0] * al[0] - xl[i - 2][1] * al[1] + xl[i - 1][0] * al[2] - xl[i - 1][1] * al[3] + xl[i][0];
                xh[i][1] = xl[i - 2][1] * al[0] + xl[i - 2][0] * al[1] + xl[i - 1][1] * al[2] + xl[i - 1][0] * al[3] + xl[i][1];
            }
        }
    for (; k < h->m[1] + h->kx[1]; k++) memset(a->X_high[k], 0, sizeof(a->X_high[k]));
    return 0;
}

static int mapping(Aac *a, SbrHdr *h, SbrCh *d)
{
    int kx = h->kx[1];
    memset(d->s_idx[1], 0, 7 * sizeof(d->s_idx[1]));
    for (int e = 0; e < d->num_env; e++) {
        int ilim = h->n[d->freq_res[e + 1]];
        uint16_t *t = d->freq_res[e + 1] ? h->f_high : h->f_low;
        if (kx != t[0]) return -1;
        for (int i = 0; i < ilim; i++)
            for (int m = t[i]; m < t[i + 1]; m++) a->e_orig[e][m - kx] = d->env[e + 1][i];
        int k = d->num_noise > 1 && d->t_env[e] >= d->t_q[1];
        for (int i = 0; i < h->n_q; i++)
            for (int m = h->f_noise[i]; m < h->f_noise[i + 1]; m++) a->q_map[e][m - kx] = d->noise[k + 1][i];
        for (int i = 0; i < h->n[1]; i++)
            if (d->add_harm_flag) {
                int mid = (h->f_high[i] + h->f_high[i + 1]) >> 1;
                d->s_idx[e + 1][mid - kx] = d->add_harm[i] * (e >= d->e_a[1] || d->s_idx[0][mid - kx] == 1);
            }
        for (int i = 0; i < ilim; i++) {
            int add = 0;
            for (int m = t[i]; m < t[i + 1]; m++)
                if (d->s_idx[e + 1][m - kx]) { add = 1; break; }
            memset(&a->s_map[e][t[i] - kx], add, t[i + 1] - t[i]);
        }
    }
    memcpy(d->s_idx[0], d->s_idx[d->num_env], sizeof(d->s_idx[0]));
    return 0;
}

static double sum_square(double (*x)[2], int n)
{
    double s0 = 0, s1 = 0;
    for (int i = 0; i < n; i += 2) {
        s0 += x[i][0] * x[i][0];
        s1 += x[i][1] * x[i][1];
        s0 += x[i + 1][0] * x[i + 1][0];
        s1 += x[i + 1][1] * x[i + 1][1];
    }
    return s0 + s1;
}

static void env_estimate(Aac *a, SbrHdr *h, SbrCh *d)
{
    int kx = h->kx[1];
    if (h->interpol) {
        for (int e = 0; e < d->num_env; e++) {
            double rs = 0.5 / (d->t_env[e + 1] - d->t_env[e]);
            int ilb = d->t_env[e] * 2 + 2, iub = d->t_env[e + 1] * 2 + 2;
            if (ilb >= 40) return;
            for (int m = 0; m < h->m[1]; m++)
                a->e_curr[e][m] = sum_square(a->X_high[m + kx] + ilb, iub - ilb) * rs;
        }
    } else {
        for (int e = 0; e < d->num_env; e++) {
            int size = 2 * (d->t_env[e + 1] - d->t_env[e]);
            int ilb = d->t_env[e] * 2 + 2, iub = d->t_env[e + 1] * 2 + 2;
            uint16_t *t = d->freq_res[e + 1] ? h->f_high : h->f_low;
            if (ilb >= 40) return;
            for (int p = 0; p < h->n[d->freq_res[e + 1]]; p++) {
                double s = 0;
                int den = size * (t[p + 1] - t[p]);
                for (int k = t[p]; k < t[p + 1]; k++) s += sum_square(a->X_high[k] + ilb, iub - ilb);
                s /= den;
                for (int k = t[p]; k < t[p + 1]; k++) a->e_curr[e][k - kx] = s;
            }
        }
    }
}

#define FLT_MIN_ 1.17549435082228750797e-38
#define FLT_EPS_ 1.1920928955078125e-07

static void gain_calc(Aac *a, SbrHdr *h, SbrCh *d)
{
    static const double limgain[4] = { 0.70795, 1.0, 1.41254, 10000000000.0 };
    int kx = h->kx[1];
    for (int e = 0; e < d->num_env; e++) {
        int delta = !(e == d->e_a[1] || e == d->e_a[0]);
        for (int k = 0; k < h->n_lim; k++) {
            int m0 = h->f_lim[k] - kx, m1 = h->f_lim[k + 1] - kx;
            double s0 = 0, s1 = 0;
            for (int m = m0; m < m1; m++) {
                double t = a->e_orig[e][m] / (1.0 + a->q_map[e][m]);
                a->q_m[e][m] = sqrt(t * a->q_map[e][m]);
                a->s_m[e][m] = sqrt(t * d->s_idx[e + 1][m]);
                if (!a->s_map[e][m])
                    a->gain[e][m] = sqrt(a->e_orig[e][m] / ((1.0 + a->e_curr[e][m]) * (1.0 + a->q_map[e][m] * delta)));
                else
                    a->gain[e][m] = sqrt(a->e_orig[e][m] * a->q_map[e][m] / ((1.0 + a->e_curr[e][m]) * (1.0 + a->q_map[e][m])));
                a->gain[e][m] += FLT_MIN_;
            }
            for (int m = m0; m < m1; m++) {
                s0 += a->e_orig[e][m];
                s1 += a->e_curr[e][m];
            }
            double gmax = limgain[h->lim_gains] * sqrt((FLT_EPS_ + s0) / (FLT_EPS_ + s1));
            if (gmax > 100000.0) gmax = 100000.0;
            for (int m = m0; m < m1; m++) {
                double qmax = a->q_m[e][m] * gmax / a->gain[e][m];
                if (qmax < a->q_m[e][m]) a->q_m[e][m] = qmax;
                if (gmax < a->gain[e][m]) a->gain[e][m] = gmax;
            }
            s0 = s1 = 0;
            for (int m = m0; m < m1; m++) {
                s0 += a->e_orig[e][m];
                s1 += a->e_curr[e][m] * a->gain[e][m] * a->gain[e][m] + a->s_m[e][m] * a->s_m[e][m]
                      + (delta && !a->s_m[e][m]) * a->q_m[e][m] * a->q_m[e][m];
            }
            double boost = sqrt((FLT_EPS_ + s0) / (FLT_EPS_ + s1));
            if (boost > 1.584893192) boost = 1.584893192;
            for (int m = m0; m < m1; m++) {
                a->gain[e][m] *= boost;
                a->q_m[e][m] *= boost;
                a->s_m[e][m] *= boost;
            }
        }
    }
}

static void hf_assemble(Aac *a, SbrHdr *h, SbrCh *d, double Y1[38][64][2])
{
    static const double h_smooth[5] = { 0.33333333333333, 0.30150283239582, 0.21816949906249,
                                        0.11516383427084, 0.03183050093751 };
    int hsl = 4 * !h->smoothing, kx = h->kx[1], mmax = h->m[1];
    int in = d->f_noise, is = d->f_sine;
    if (h->reset) {
        for (int i = 0; i < hsl; i++) {
            memcpy(d->g_temp[i + 2 * d->t_env[0]], a->gain[0], mmax * sizeof(double));
            memcpy(d->q_temp[i + 2 * d->t_env[0]], a->q_m[0], mmax * sizeof(double));
        }
    } else if (hsl) {
        for (int i = 0; i < 4; i++) {
            memcpy(d->g_temp[i + 2 * d->t_env[0]], d->g_temp[i + 2 * d->t_env_old], sizeof(d->g_temp[0]));
            memcpy(d->q_temp[i + 2 * d->t_env[0]], d->q_temp[i + 2 * d->t_env_old], sizeof(d->q_temp[0]));
        }
    }
    for (int e = 0; e < d->num_env; e++)
        for (int i = 2 * d->t_env[e]; i < 2 * d->t_env[e + 1]; i++) {
            memcpy(d->g_temp[hsl + i], a->gain[e], mmax * sizeof(double));
            memcpy(d->q_temp[hsl + i], a->q_m[e], mmax * sizeof(double));
        }
    for (int e = 0; e < d->num_env; e++) {
        int ea = e == d->e_a[0] || e == d->e_a[1];
        for (int i = 2 * d->t_env[e]; i < 2 * d->t_env[e + 1]; i++) {
            double gf[48], qf[48], *g, *q;
            if (hsl && !ea) {
                for (int m = 0; m < mmax; m++) {
                    gf[m] = 0; qf[m] = 0;
                    for (int j = 0; j <= hsl; j++) {
                        gf[m] += d->g_temp[i + hsl - j][m] * h_smooth[j];
                        qf[m] += d->q_temp[i + hsl - j][m] * h_smooth[j];
                    }
                }
                g = gf; q = qf;
            } else {
                g = d->g_temp[i + hsl];
                q = d->q_temp[i];
            }
            for (int m = 0; m < mmax; m++) {
                Y1[i][m + kx][0] = a->X_high[m + kx][i + 2][0] * g[m];
                Y1[i][m + kx][1] = a->X_high[m + kx][i + 2][1] * g[m];
            }
            double *sm = a->s_m[e];
            if (!ea) {
                double p0, p1;
                switch (is) {
                case 0: p0 = 1; p1 = 0; break;
                case 1: p0 = 0; p1 = 1 - 2 * (kx & 1); break;
                case 2: p0 = -1; p1 = 0; break;
                default: p0 = 0; p1 = -(1 - 2 * (kx & 1)); break;
                }
                int nz = in;
                for (int m = 0; m < mmax; m++) {
                    double y0 = Y1[i][m + kx][0], y1 = Y1[i][m + kx][1];
                    nz = (nz + 1) & 0x1ff;
                    if (sm[m] != 0.0) {
                        y0 += sm[m] * p0;
                        y1 += sm[m] * p1;
                    } else {
                        y0 += q[m] * sbr_noise[2 * nz];
                        y1 += q[m] * sbr_noise[2 * nz + 1];
                    }
                    Y1[i][m + kx][0] = y0;
                    Y1[i][m + kx][1] = y1;
                    p1 = -p1;
                }
            } else {
                int idx = is & 1;
                int A = 1 - ((is + (kx & 1)) & 2);
                int B = (A ^ (-idx)) + idx;
                for (int m = 0; m < mmax; m++)
                    Y1[i][m + kx][idx] += sm[m] * ((m & 1) ? B : A);
            }
            in = (in + mmax) & 0x1ff;
            is = (is + 1) & 3;
        }
    }
    d->f_noise = in;
    d->f_sine = is;
}

static void x_gen(Aac *a, SbrHdr *h, SbrCh *d, double X[38][64][2], double Y0[38][64][2], double Y1[38][64][2])
{
    int it = 2 * d->t_env_old - 32;
    if (it < 0) it = 0;
    memset(X, 0, sizeof(a->X[0]));
    int k;
    for (k = 0; k < h->kx[0]; k++)
        for (int i = 0; i < it; i++) {
            X[i][k][0] = a->X_low[k][i + 2][0];
            X[i][k][1] = a->X_low[k][i + 2][1];
        }
    for (; k < h->kx[0] + h->m[0]; k++)
        for (int i = 0; i < it; i++) {
            X[i][k][0] = Y0[i + 32][k][0];
            X[i][k][1] = Y0[i + 32][k][1];
        }
    for (k = 0; k < h->kx[1]; k++)
        for (int i = it; i < 38; i++) {
            X[i][k][0] = a->X_low[k][i + 2][0];
            X[i][k][1] = a->X_low[k][i + 2][1];
        }
    for (; k < h->kx[1] + h->m[1]; k++)
        for (int i = it; i < 32; i++) {
            X[i][k][0] = Y1[i][k][0];
            X[i][k][1] = Y1[i][k][1];
        }
}

void sbr_apply(Aac *a, AacEl *el)
{
    int e = el - a->el;
    SbrHdr *h = &a->sh[e];
    int nch = el->type == 1 ? 2 : 1;
    SbrCh *d0 = &a->sc[el->ch], *d1 = el->type == 1 ? &a->sc[el->ch + 1] : &a->sc[AAC_MAXCH];  /* il secondo canale dell'elemento, se c'e' */
    if (el->type != h->id) turnoff(h, d0, d1);
    if (h->start && !h->ready) turnoff(h, d0, d1);
    if (!h->pushed) {
        h->kx[0] = h->kx[1];
        h->m[0] = h->m[1];
    } else
        h->pushed = 0;
    if (h->start) {
        dequant(h, d0, d1, el->type);
        h->ready = 0;
    }
    for (int c = 0; c < nch; c++) {
        SbrCh *d = c ? d1 : d0;
        qmf_analysis(d, a->ch[el->ch + c].out, d->W[d->ypos]);
        /* banda bassa: 8 intervalli dal fotogramma precedente */
        memset(a->X_low, 0, sizeof(a->X_low));
        for (int k = 0; k < h->kx[1]; k++)
            for (int i = 8; i < 40; i++) {
                a->X_low[k][i][0] = d->W[d->ypos][i - 8][k][0];
                a->X_low[k][i][1] = d->W[d->ypos][i - 8][k][1];
            }
        for (int k = 0; k < h->kx[0]; k++)
            for (int i = 0; i < 8; i++) {
                a->X_low[k][i][0] = d->W[1 - d->ypos][i + 24][k][0];
                a->X_low[k][i][1] = d->W[1 - d->ypos][i + 24][k][1];
            }
        d->ypos ^= 1;
        if (h->start) {
            inverse_filter(a, h->k[0]);
            chirp(h, d);
            hf_gen(a, h, d);
            if (!mapping(a, h, d)) {
                env_estimate(a, h, d);
                gain_calc(a, h, d);
                hf_assemble(a, h, d, d->Y[d->ypos]);
            } else
                turnoff(h, d0, d1);
        }
        x_gen(a, h, d, a->X[c], d->Y[1 - d->ypos], d->Y[d->ypos]);
    }
    if (a->ps == 1 && el->type == 0) {
        if (a->pst.start) ps_apply(a, h->kx[1] + h->m[1]);
        else memcpy(a->X[1], a->X[0], sizeof(a->X[0]));
        nch = 2;
    }
    qmf_synthesis(d0, a->X[0], a->ch[el->ch].out);
    if (nch == 2) qmf_synthesis(d1, a->X[1], a->ch[el->ch + 1].out);
}
