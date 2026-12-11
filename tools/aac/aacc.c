/* Modello in C del decodificatore AAC-LC di girino (ISO/IEC 14496-3, 4.6), scritto per essere
 * tradotto in assembly funzione per funzione (girino/aac.asm). Doppia precisione ovunque,
 * nessuna funzione della libreria matematica (solo sqrt): le tabelle vengono da aacgen.py.
 * Il comportamento (rumore del PNS, casi limite) segue quello di FFmpeg, contro cui si prova. */
#include <string.h>
#include <math.h>
#include "aacc.h"
#include "aactab.h"
#include "sbrc.h"

static const int32_t rates[16] = { 96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050,
                                   16000, 12000, 11025, 8000, 7350, 0, 0, 0 };

static double pow43[8208];      /* |q|^(4/3) */
static int pow43_ok;

/* ---------------------------------------------------------------- lettore di bit */
static uint32_t gb(Aac *a, int n)       /* n <= 32 */
{
    const uint8_t *p = a->bp + (a->pos >> 3);
    uint64_t v = 0;
    for (int i = 0; i < 8; i++) v = v << 8 | p[i];
    v <<= a->pos & 7;
    a->pos += n;
    if (a->pos > a->end) a->err = 1;
    return n ? (uint32_t)(v >> (64 - n)) : 0;
}

static int huff(Aac *a, const int16_t *t)   /* -> simbolo */
{
    int n = 0;
    for (;;) {
        int c = t[2 * n + gb(a, 1)];
        if (c < 0) return ~c;
        n = c;
    }
}

/* ---------------------------------------------------------------- configurazione */
static int pce(Aac *a);

static void set_rate(Aac *a)
{
    a->rate = rates[a->sri];
}

int aac_init(Aac *a, const uint8_t *asc, int len)
{
    memset(a, 0, sizeof(*a));
    a->rnd = 0x1f2e3d4c;
    a->sbr = -1;
    a->ps = -1;
    sbr_init(a);
    if (!pow43_ok) {            /* |q|^(4/3) = q * cbrt(q), cbrt con Newton dal valore precedente */
        double y = 1.0;
        pow43[0] = 0.0;
        for (int q = 1; q < 8208; q++) {
            double x = q;
            for (int i = 0; i < 6; i++) y = y - (y * y * y - x) / (3.0 * y * y);
            pow43[q] = x * y;
        }
        pow43_ok = 1;
    }
    if (len <= 0) return 0;     /* la configurazione arrivera' con l'intestazione ADTS */
    if (len > 64) len = 64;
    memcpy(a->pkt, asc, len);
    memset(a->pkt + len, 0, 16);
    a->bp = a->pkt; a->pos = 0; a->end = (int64_t)len * 8;
    int aot = gb(a, 5);
    if (aot == 31) aot = 32 + gb(a, 6);
    a->sri = gb(a, 4);
    if (a->sri > 12) return -1;
    a->chancfg = gb(a, 4);
    if (aot == 5 || aot == 29) {
        a->sbr = 1;
        if (aot == 29) a->ps = 1;
        if (gb(a, 4) == 15) gb(a, 24);  /* frequenza dell'SBR: sempre il doppio */
        aot = gb(a, 5);
        if (aot == 31) aot = 32 + gb(a, 6);
    }
    if (aot != 2) return -2;            /* solo AAC-LC (eventualmente con SBR/PS) */
    if (gb(a, 1)) return -3;            /* fotogrammi di 960 campioni */
    if (gb(a, 1)) gb(a, 14);            /* dependsOnCoreCoder */
    int ext = gb(a, 1);
    a->lay = a->chancfg;
    int nc = a->chancfg == 7 ? 8 : a->chancfg;
    if (a->chancfg == 0) {
        gb(a, 4);
        nc = pce(a);
        if (nc <= 0) return -4;
    } else if (a->chancfg > 7) return -4;
    if (ext) gb(a, 1);
    if (a->sbr == -1) {                 /* estensione compatibile all'indietro (0x2b7) */
        while (a->end - a->pos > 15) {
            int64_t p = a->pos;
            if (gb(a, 11) == 0x2b7) {
                int e = gb(a, 5);
                if (e == 5) {
                    a->sbr = gb(a, 1);
                    if (a->sbr == 1) {
                        int s = gb(a, 4);
                        if (s == 15) gb(a, 24);
                        else if (s == a->sri) a->sbr = -1;
                    }
                }
                if (a->end - a->pos > 11 && gb(a, 11) == 0x548) a->ps = gb(a, 1);
                break;
            }
            a->pos = p + 1;
        }
    }
    if (a->sbr == 0) a->ps = 0;
    if (nc > 1) a->ps = 0;
    else if (a->sbr == 1 && a->ps == -1) a->ps = 1;
    set_rate(a);
    a->aot = 2;
    return 0;
}

/* ---------------------------------------------------------------- elementi */
/* senza PCE gli elementi si riconoscono dall'ordine (k-esimo del suo tipo), come FFmpeg */
static int get_el_occ(Aac *a, int type, int k)
{
    for (int i = 0; i < a->nel; i++)
        if (a->el[i].type == type && !k--) return i;
    if (a->locked || a->nel >= AAC_MAXEL) return -1;
    int n = type == 1 ? 2 : 1;
    if (a->nch + n > AAC_MAXCH) return -1;
    AacEl *e = &a->el[a->nel];
    e->type = type; e->tag = 0; e->ch = a->nch;
    a->nch += n;
    return a->nel++;
}

static int get_el(Aac *a, int type, int tag)    /* -> indice dell'elemento, -1 se non c'e' */
{
    for (int i = 0; i < a->nel; i++)
        if (a->el[i].type == type && a->el[i].tag == tag) return i;
    if (a->locked || a->nel >= AAC_MAXEL) return -1;
    int n = type == 1 ? 2 : 1;
    if (a->nch + n > AAC_MAXCH) return -1;
    AacEl *e = &a->el[a->nel];
    e->type = type; e->tag = tag; e->ch = a->nch;
    a->nch += n;
    return a->nel++;
}

/* ---------------------------------------------------------------- ics_info */
static int ics_info(Aac *a, AacCh *c)
{
    gb(a, 1);
    c->ws_prev = c->ws;
    c->ws = gb(a, 2);
    c->shape_prev = c->shape;
    c->shape = gb(a, 1);
    c->ngroups = 1;
    c->glen[0] = 1;
    if (c->ws == 2) {
        c->max_sfb = gb(a, 4);
        for (int i = 0; i < 7; i++) {
            if (gb(a, 1)) c->glen[c->ngroups - 1]++;
            else c->glen[c->ngroups++] = 1;
        }
        c->nwin = 8;
        c->swb = swb_128 + 16 * a->sri;
        c->num_swb = num_swb_128[a->sri];
        c->tns_max = tns_max_128[a->sri];
    } else {
        c->max_sfb = gb(a, 6);
        c->nwin = 1;
        c->swb = swb_1024 + 52 * a->sri;
        c->num_swb = num_swb_1024[a->sri];
        c->tns_max = tns_max_1024[a->sri];
        if (gb(a, 1)) { c->max_sfb = 0; return -1; }    /* predizione: non in AAC-LC */
    }
    if (c->max_sfb > c->num_swb) { c->max_sfb = 0; return -1; }
    return 0;
}

/* ---------------------------------------------------------------- section_data, scalefactor_data */
static int section_data(Aac *a, AacCh *c)
{
    int bits = c->ws == 2 ? 3 : 5, esc = (1 << bits) - 1;
    for (int g = 0; g < c->ngroups; g++) {
        int k = 0;
        while (k < c->max_sfb) {
            int end = k, inc, t = gb(a, 4);
            if (t == 12) return -1;
            do {
                inc = gb(a, bits);
                end += inc;
                if (a->err || end > c->max_sfb) return -1;
            } while (inc == esc);
            for (; k < end; k++) c->cb[g * c->max_sfb + k] = t;
        }
    }
    return 0;
}

static int scalefactors(Aac *a, AacCh *c, int gain)
{
    int off0 = gain, off1 = gain - 90, off2 = 0, first = 1;
    for (int g = 0; g < c->ngroups; g++)
        for (int b = 0; b < c->max_sfb; b++) {
            int i = g * c->max_sfb + b, t = c->cb[i], v;
            if (t == 0) {
                c->sf[i] = 0.0;
            } else if (t == 14 || t == 15) {            /* posizione dell'intensita' */
                off2 += huff(a, hcb_sf) - 60;
                v = off2 < -155 ? -155 : off2 > 100 ? 100 : off2;
                c->sf[i] = pow2q[256 - v];
            } else if (t == 13) {                       /* rumore (PNS) */
                if (first) { off1 += (int)gb(a, 9) - 256; first = 0; }
                else off1 += huff(a, hcb_sf) - 60;
                v = off1 < -100 ? -100 : off1 > 155 ? 155 : off1;
                c->sf[i] = pow2q[256 + v];
            } else {
                off0 += huff(a, hcb_sf) - 60;
                if ((unsigned)off0 > 255) return -1;
                c->sf[i] = pow2q[256 + off0 - 100];
            }
        }
    return 0;
}

/* ---------------------------------------------------------------- impulsi e TNS */
static int pulse_data(Aac *a, AacCh *c)
{
    c->npulse = gb(a, 2) + 1;
    int b = gb(a, 6);
    if (b >= c->num_swb) return -1;
    int p = c->swb[b];
    for (int i = 0; i < c->npulse; i++) {
        p += gb(a, 5);
        if (p >= 1024) return -1;
        c->ppos[i] = p;
        c->pamp[i] = gb(a, 4);
    }
    return 0;
}

static int tns_data(Aac *a, AacCh *c)
{
    int s = c->ws == 2;
    for (int w = 0; w < c->nwin; w++) {
        c->nfilt[w] = gb(a, 2 - s);
        if (!c->nfilt[w]) continue;
        int res = gb(a, 1);
        for (int f = 0; f < c->nfilt[w]; f++) {
            c->tlen[w][f] = gb(a, 6 - 2 * s);
            int ord = gb(a, 5 - 2 * s);
            if (ord > (s ? 7 : 12)) { c->tord[w][f] = 0; return -1; }
            c->tord[w][f] = ord;
            if (!ord) continue;
            c->tdir[w][f] = gb(a, 1);
            int comp = gb(a, 1);
            const double *tab = tns_coef + 16 * (res * 2 + comp);
            for (int i = 0; i < ord; i++) c->tcoef[w][f][i] = tab[gb(a, res + 3 - comp)];
        }
    }
    return 0;
}

static void tns_apply(AacCh *c)
{
    int mmm = c->tns_max < c->max_sfb ? c->tns_max : c->max_sfb;
    double lpc[32];
    if (!mmm) return;
    for (int w = 0; w < c->nwin; w++) {
        int bottom = c->num_swb;
        for (int f = 0; f < c->nfilt[w]; f++) {
            int top = bottom;
            bottom = top - c->tlen[w][f];
            if (bottom < 0) bottom = 0;
            int ord = c->tord[w][f];
            if (!ord) continue;
            for (int i = 0; i < ord; i++) {     /* da coefficienti di riflessione a LPC */
                double r = c->tcoef[w][f][i];
                lpc[i] = r;
                for (int j = 0; j < (i + 1) >> 1; j++) {
                    double fj = lpc[j], b = lpc[i - 1 - j];
                    lpc[j] = fj + r * b;
                    lpc[i - 1 - j] = b + r * fj;
                }
            }
            int start = c->swb[bottom < mmm ? bottom : mmm];
            int end = c->swb[top < mmm ? top : mmm];
            int size = end - start, inc = 1;
            if (size <= 0) continue;
            if (c->tdir[w][f]) { inc = -1; start = end - 1; }
            double *x = c->spec + w * 128;
            for (int m = 0; m < size; m++, start += inc) {
                int n = m < ord ? m : ord;
                for (int i = 1; i <= n; i++) x[start] -= x[start - i * inc] * lpc[i - 1];
            }
        }
    }
}

/* ---------------------------------------------------------------- spettro */
static int spectral_data(Aac *a, AacCh *c)
{
    for (int w = 0; w < c->nwin; w++) {
        int from = w * 128 + c->swb[c->max_sfb], to = (w + 1) * 128;
        if (c->nwin == 1) to = 1024;
        for (int k = from; k < to; k++) { c->spec[k] = 0.0; c->q[k] = 0; }
    }
    int base = 0;               /* primo coefficiente del gruppo */
    for (int g = 0; g < c->ngroups; g++) {
        for (int b = 0; b < c->max_sfb; b++) {
            int i = g * c->max_sfb + b, t = c->cb[i];
            int k0 = c->swb[b], k1 = c->swb[b + 1];
            double sf = c->sf[i];
            for (int w = 0; w < c->glen[g]; w++) {
                double *x = c->spec + base + w * 128;
                int32_t *q = c->q + base + w * 128;
                if (t == 0 || t >= 14) {
                    for (int k = k0; k < k1; k++) { x[k] = 0.0; q[k] = 0; }
                } else if (t == 13) {
                    double e = 0.0;
                    for (int k = k0; k < k1; k++) {
                        a->rnd = a->rnd * 1664525u + 1013904223u;
                        double v = (double)(int32_t)a->rnd;
                        x[k] = v;
                        q[k] = 0;
                        e += v * v;
                    }
                    double s = sf / sqrt(e);
                    for (int k = k0; k < k1; k++) x[k] *= s;
                } else {
                    static const int16_t *trees[11] = { hcb1, hcb2, hcb3, hcb4, hcb5, hcb6, hcb7, hcb8, hcb9, hcb10, hcb11 };
                    static const int32_t *vals[11] = { cbv1, cbv2, cbv3, cbv4, cbv5, cbv6, cbv7, cbv8, cbv9, cbv10, cbv11 };
                    int quad = t <= 4, uns = !(t == 1 || t == 2 || t == 5 || t == 6);
                    for (int k = k0; k < k1; k += quad ? 4 : 2) {
                        int32_t pv = vals[t - 1][huff(a, trees[t - 1])];
                        int v[4];
                        for (int j = 0; j < 4; j++) v[j] = (int8_t)(pv >> (8 * j));
                        int n = quad ? 4 : 2;
                        if (uns)
                            for (int j = 0; j < n; j++)
                                if (v[j] && gb(a, 1)) v[j] = -v[j];
                        if (t == 11)
                            for (int j = 0; j < 2; j++) {
                                if (v[j] != 16 && v[j] != -16) continue;
                                int nb = 0;
                                while (gb(a, 1)) if (++nb > 8) return -1;
                                int e = (1 << (nb + 4)) + gb(a, nb + 4);
                                v[j] = v[j] < 0 ? -e : e;
                            }
                        for (int j = 0; j < n; j++) {
                            q[k + j] = v[j];
                            x[k + j] = v[j] < 0 ? -pow43[-v[j]] * sf : pow43[v[j]] * sf;
                        }
                    }
                }
            }
        }
        base += c->glen[g] * 128;
    }
    if (a->err) return -1;
    for (int p = 0; p < c->npulse; p++) {   /* impulsi: solo finestre lunghe */
        int pos = c->ppos[p], b = 0;
        while (c->swb[b + 1] <= pos) b++;
        int t = c->cb[b];
        if (t == 0 || t >= 13) continue;
        int v = c->q[pos];
        v = v > 0 ? v + c->pamp[p] : v - c->pamp[p];
        c->q[pos] = v;
        c->spec[pos] = v < 0 ? -pow43[-v] * c->sf[b] : pow43[v] * c->sf[b];
    }
    return 0;
}

/* individual_channel_stream */
static int ics(Aac *a, AacCh *c, int common)
{
    int gain = gb(a, 8);
    if (!common && ics_info(a, c)) return -1;
    if (section_data(a, c)) return -1;
    if (scalefactors(a, c, gain)) return -1;
    c->npulse = 0;
    if (gb(a, 1)) {
        if (c->ws == 2) return -1;
        if (pulse_data(a, c)) return -1;
    }
    c->tns_on = gb(a, 1);
    if (c->tns_on && tns_data(a, c)) { c->tns_on = 0; return -1; }
    if (gb(a, 1)) return -1;            /* controllo del guadagno (SSR): no */
    return spectral_data(a, c);
}

static int cpe(Aac *a, AacCh *c0, AacCh *c1)
{
    int common = gb(a, 1), msp = 0;
    if (common) {
        if (ics_info(a, c0)) return -1;
        int sp = c1->shape;             /* la forma precedente resta quella del canale */
        c1->ws = c0->ws; c1->ws_prev = c0->ws_prev;
        c1->shape = c0->shape; c1->shape_prev = sp;
        c1->max_sfb = c0->max_sfb; c1->nwin = c0->nwin; c1->ngroups = c0->ngroups;
        c1->num_swb = c0->num_swb; c1->tns_max = c0->tns_max; c1->swb = c0->swb;
        memcpy(c1->glen, c0->glen, sizeof(c0->glen));
        msp = gb(a, 2);
        if (msp == 3) return -1;
        int n = c0->ngroups * c0->max_sfb;
        for (int i = 0; i < n; i++) a->ms[i] = msp == 1 ? (int)gb(a, 1) : msp == 2;
    }
    if (ics(a, c0, common)) return -1;
    if (ics(a, c1, common)) return -1;
    if (common && msp) {                /* M/S */
        int base = 0;
        for (int g = 0; g < c0->ngroups; g++) {
            for (int b = 0; b < c0->max_sfb; b++) {
                int i = g * c0->max_sfb + b;
                if (!a->ms[i] || c0->cb[i] >= 13 || c1->cb[i] >= 13) continue;
                for (int w = 0; w < c0->glen[g]; w++)
                    for (int k = c0->swb[b]; k < c0->swb[b + 1]; k++) {
                        int j = base + w * 128 + k;
                        double l = c0->spec[j], r = c1->spec[j];
                        c0->spec[j] = l + r;
                        c1->spec[j] = l - r;
                    }
            }
            base += c0->glen[g] * 128;
        }
    }
    int base = 0;                       /* intensita' */
    for (int g = 0; g < c1->ngroups; g++) {
        for (int b = 0; b < c1->max_sfb; b++) {
            int i = g * c1->max_sfb + b, t = c1->cb[i];
            if (t != 14 && t != 15) continue;
            double s = t == 15 ? c1->sf[i] : -c1->sf[i];
            if (msp && a->ms[i]) s = -s;
            for (int w = 0; w < c1->glen[g]; w++)
                for (int k = c1->swb[b]; k < c1->swb[b + 1]; k++) {
                    int j = base + w * 128 + k;
                    c1->spec[j] = c0->spec[j] * s;
                }
        }
        base += c1->glen[g] * 128;
    }
    return 0;
}

/* ---------------------------------------------------------------- IMDCT */
/* FFT complessa di n punti (n = 512 o 64) sul posto, x = (re, im) */
static void fft(double *x, int n)
{
    int stride = 512 / n;
    for (int i = 1, j = 0; i < n; i++) {        /* permutazione a bit invertiti */
        int bit = n >> 1;
        for (; j & bit; bit >>= 1) j ^= bit;
        j |= bit;
        if (i < j) {
            double t0 = x[2 * i], t1 = x[2 * i + 1];
            x[2 * i] = x[2 * j]; x[2 * i + 1] = x[2 * j + 1];
            x[2 * j] = t0; x[2 * j + 1] = t1;
        }
    }
    for (int len = 2; len <= n; len <<= 1) {
        int half = len >> 1, ts = stride * (n / len);
        for (int i = 0; i < n; i += len)
            for (int k = 0; k < half; k++) {
                double wr = fft_tw[2 * k * ts], wi = fft_tw[2 * k * ts + 1];
                double *p = x + 2 * (i + k), *q = x + 2 * (i + k + half);
                double tr = q[0] * wr - q[1] * wi, ti = q[0] * wi + q[1] * wr;
                q[0] = p[0] - tr; q[1] = p[1] - ti;
                p[0] = p[0] + tr; p[1] = p[1] + ti;
            }
    }
}

/* IMDCT di m coefficienti (m = 1024 o 128) -> 2m campioni in out, scala 2/(2m) */
static void imdct(Aac *a, const double *in, double *out, int m)
{
    const double *pre = m == 1024 ? tw1024_pre : tw128_pre;
    const double *post = m == 1024 ? tw1024_post : tw128_post;
    double *z = a->tmp, *u = a->tmp + 1024;
    int h = m / 2;
    for (int n = 0; n < h; n++) {
        double re = in[2 * n], im = in[m - 1 - 2 * n];
        z[2 * n] = re * pre[2 * n] - im * pre[2 * n + 1];
        z[2 * n + 1] = re * pre[2 * n + 1] + im * pre[2 * n];
    }
    fft(z, h);
    double s = 1.0 / m;
    for (int k = 0; k < h; k++) {
        double re = z[2 * k] * post[2 * k] - z[2 * k + 1] * post[2 * k + 1];
        double im = z[2 * k] * post[2 * k + 1] + z[2 * k + 1] * post[2 * k];
        u[2 * k] = re * s;
        u[m - 1 - 2 * k] = -im * s;
    }
    for (int n = 0; n < 2 * m; n++) {           /* estensione simmetrica della DCT-IV */
        int j = n + m / 2;
        out[n] = j < m ? u[j] : j < 2 * m ? -u[2 * m - 1 - j] : -u[j - 2 * m];
    }
}

static void imdct_window(Aac *a, AacCh *c)
{
    const double *lp = c->shape_prev ? win_kbd1024 : win_sine1024;
    const double *lw = c->shape ? win_kbd1024 : win_sine1024;
    const double *sp = c->shape_prev ? win_kbd128 : win_sine128;
    const double *sw = c->shape ? win_kbd128 : win_sine128;
    double *b = a->buf;
    if (c->ws == 2) {
        double t[256];
        for (int n = 0; n < 2048; n++) b[n] = 0.0;
        for (int w = 0; w < 8; w++) {
            imdct(a, c->spec + 128 * w, t, 128);
            const double *l = w ? sw : sp;
            double *o = b + 448 + 128 * w;
            for (int n = 0; n < 128; n++) {
                o[n] += t[n] * l[n];
                o[128 + n] += t[128 + n] * sw[127 - n];
            }
        }
    } else {
        imdct(a, c->spec, b, 1024);
        if (c->ws == 3) {
            for (int n = 0; n < 448; n++) b[n] = 0.0;
            for (int n = 0; n < 128; n++) b[448 + n] *= sp[n];
        } else {
            for (int n = 0; n < 1024; n++) b[n] *= lp[n];
        }
        if (c->ws == 1) {
            for (int n = 0; n < 128; n++) b[1472 + n] *= sw[127 - n];
            for (int n = 1600; n < 2048; n++) b[n] = 0.0;
        } else {
            for (int n = 0; n < 1024; n++) b[1024 + n] *= lw[1023 - n];
        }
    }
    for (int n = 0; n < 1024; n++) {
        c->out[n] = b[n] + c->ovl[n];
        c->ovl[n] = b[1024 + n];
    }
}

/* ---------------------------------------------------------------- fotogramma */
static int adts(Aac *a)
{
    if (gb(a, 12) != 0xFFF) return -1;
    gb(a, 1); gb(a, 2);
    int noprot = gb(a, 1);
    int aot = gb(a, 2) + 1;
    int sri = gb(a, 4);
    gb(a, 1);
    int cfg = gb(a, 3);
    gb(a, 4);
    gb(a, 13); gb(a, 11);
    int nb = gb(a, 2);
    if (aot != 2 || sri > 12 || nb) return -1;
    if (!noprot) gb(a, 16);
    if (!a->locked || a->sri != sri || a->chancfg != cfg) {
        if (a->locked && (a->sri != sri || a->chancfg != cfg)) return -1;
        a->sri = sri; a->chancfg = cfg; a->aot = 2;
        set_rate(a);
        a->sbr = -1;
        a->ps = -1;
        a->lay = cfg;
    }
    return 0;
}

static void skip_dse(Aac *a)
{
    int align = gb(a, 1), n = gb(a, 8);
    if (n == 255) n += gb(a, 8);
    if (align) a->pos = (a->pos + 7) & ~7;
    a->pos += 8 * n;
}

/* program_config_element: la disposizione dei canali, messa nell'ordine di FFmpeg
 * (FL FR FC LFE BL BR FLC FRC BC SL SR); -> numero di canali, -1 se errato */
static int pce(Aac *a)
{
    static const int8_t map[4][6] = { { 2, 6, 7, 0, 1, -1 }, { -2, 9, 10, -1, -1, -1 },
                                      { -2, 9, 10, 4, 5, 8 }, { 3, 35, -1, -1, -1, -1 } };
    const int64_t BIG = (int64_t)1 << 62;  /* posizioni sconosciute: in fondo, nell'ordine */
    int8_t ty[64], tg[64], ps[64];
    int64_t av[64];
    int n = 0;
    gb(a, 2); gb(a, 4);
    int nf = gb(a, 4), ns = gb(a, 4), nb = gb(a, 4), nl = gb(a, 2), na = gb(a, 3), ncc = gb(a, 4);
    if (gb(a, 1)) gb(a, 4);
    if (gb(a, 1)) gb(a, 4);
    if (gb(a, 1)) gb(a, 3);
    int cnt[4] = { nf, ns, nb, nl };
    for (int p = 0; p < 4; p++)
        for (int i = 0; i < cnt[p]; i++) {
            ty[n] = p == 3 ? 3 : (int)gb(a, 1);
            tg[n] = gb(a, 4);
            ps[n] = p;
            n++;
        }
    a->pos += 4 * na + 5 * ncc;
    a->pos = (a->pos + 7) & ~7;
    a->pos += 8 * gb(a, 8);
    if (a->err) return -1;
    if (a->locked) return 0;
    /* posizioni come assign_channels di FFmpeg (solo il primo strato) */
    int i = 0;
    for (int p = 0; p < 4; p++) {
        int s = i, nch = 0, par = 0, cpe1 = 0, bad = 0;
        while (i < n && ps[i] == p) {
            if (ty[i] == 1) {
                if (par) { if (p == 0 && !cpe1) par = 0; else bad = 1; }
                nch += 2; cpe1 = 1;
            } else {
                nch++;
                par ^= p != 3;
            }
            i++;
        }
        if (par && p == 0 && cpe1) bad = 1;
        if (nch > 5) bad = 1;
        int k = s;
        if (!bad && p == 3) {
            for (int j = 0; k < i; k++, j++) av[k] = j < 2 ? (int64_t)1 << map[3][j] : BIG + 2 * k;
        } else if (!bad) {
            while ((nch & 1) && map[p][0] >= 0) { av[k++] = (int64_t)1 << map[p][0]; nch--; }
            int j = p != 1 && nch <= 3 ? 3 : 1;
            while (nch >= 2 && k < i) {
                int64_t l = map[p][j] >= 0 ? (int64_t)1 << map[p][j] : BIG + 2 * k;
                int64_t r = map[p][j + 1] >= 0 ? (int64_t)1 << map[p][j + 1] : BIG + 2 * k + 1;
                if (ty[k] == 1) { av[k++] = l | r; nch -= 2; }
                else { av[k++] = l; if (k < i) av[k++] = r; nch -= 2; }
                j += 2;
            }
            while (k < i) { av[k] = map[p][5] >= 0 ? (int64_t)1 << map[p][5] : BIG + 2 * k; k++; }
        }
        for (; k < i; k++) av[k] = BIG + 2 * k;
    }
    /* ordinamento stabile */
    for (int x = 1; x < n; x++)
        for (int y = x; y > 0 && av[y - 1] > av[y]; y--) {
            int64_t t = av[y]; av[y] = av[y - 1]; av[y - 1] = t;
            int8_t u = ty[y]; ty[y] = ty[y - 1]; ty[y - 1] = u;
            u = tg[y]; tg[y] = tg[y - 1]; tg[y - 1] = u;
        }
    a->nel = a->nch = 0;
    for (int x = 0; x < n; x++) get_el(a, ty[x], tg[x]);
    a->lay = 0;
    a->pce = 1;
    return a->nch;
}

static int16_t clip16(double x)
{
    double r = nearbyint(x);
    if (r > 32767.0) return 32767;
    if (r < -32768.0) return -32768;
    return (int16_t)r;
}

int aac_decode(Aac *a, const uint8_t *data, int len, int16_t *out)
{
    if (len <= 0 || len > 8192) return -1;
    memcpy(a->pkt, data, len);
    memset(a->pkt + len, 0, 16);
    a->bp = a->pkt; a->pos = 0; a->end = (int64_t)len * 8; a->err = 0;
    if (len >= 7 && data[0] == 0xFF && (data[1] & 0xF0) == 0xF0)
        if (adts(a)) return -1;
    if (!a->aot) return -1;
    if (!a->locked && a->lay) {         /* elementi della configurazione: in ordine */
        static const uint8_t layout[8][8] = { {0}, {1, 0}, {1, 1}, {2, 0, 1}, {3, 0, 1, 0},
                                              {3, 0, 1, 1}, {4, 0, 1, 1, 3}, {5, 0, 1, 1, 1, 3} };
        if (a->lay > 7) return -1;
        if (!a->nel) {
            int tags[4] = { 0, 0, 0, 0 };
            for (int i = 1; i <= layout[a->lay][0]; i++) {
                int t = layout[a->lay][i];
                get_el(a, t, tags[t]++);
            }
        }
    }
    int last = -1, samples = 0, occ[4] = { 0, 0, 0, 0 };
    for (;;) {
        int type = gb(a, 3);
        if (a->err) return -1;
        if (type == 7) break;
        int tag = gb(a, 4);
        if (type <= 3 && type != 2) {
            if (!a->locked && !a->pce && ((a->lay == 2 && type == 0) || (a->lay == 1 && type == 1))) {
                /* stereo fatto di due SCE, o mono fatto di un CPE (come FFmpeg) */
                if (a->lay == 1) a->ps = 0;
                a->lay = 0;
                a->nel = a->nch = 0;
            }
            int e = a->pce ? get_el(a, type, tag) : get_el_occ(a, type, occ[type]++);
            if (e < 0) return -1;
            AacEl *el = &a->el[e];
            el->present = 1;
            samples = 1024;
            int r = type == 1 ? cpe(a, &a->ch[el->ch], &a->ch[el->ch + 1])
                              : ics(a, &a->ch[el->ch], 0);
            if (r) return -1;
            last = e;
        } else if (type == 2) {
            return -1;                  /* CCE: non ancora */
        } else if (type == 4) {
            skip_dse(a);
        } else if (type == 5) {
            pce(a);
            if (a->err) return -1;
        } else {                        /* FIL */
            int n = tag;
            if (n == 15) n += gb(a, 8) - 1;
            int64_t endp = a->pos + 8 * n;
            if (endp > a->end) return -1;
            if (n > 0) {
                int t = gb(a, 4);
                if (t == 0 && n >= 10 && !a->locked) {  /* EXT_FILL: "libfaac x.y" -> 1024 campioni di ritardo */
                    char b[16];
                    gb(a, 13);
                    for (int i = 0; i < 8; i++) b[i] = gb(a, 8);
                    if (!memcmp(b, "libfaac ", 8)) {
                        int c = gb(a, 8);
                        if (c >= '0' && c <= '9') a->skip = 1024;
                    }
                }
                if ((t == 13 || t == 14) && last >= 0 && a->sbr != 0) {
                    AacEl *el = &a->el[last];
                    if (a->sbr == -1 && a->locked) {
                        /* SBR implicito trovato dopo il primo fotogramma: si ignora */
                    } else {
                        if (a->sbr == -1) {
                            a->sbr = 1;
                            if (a->ps == -1 && a->nch == 1) a->ps = 1;
                        }
                        if (sbr_extension(a, el, t == 14, n)) return -1;
                    }
                }
            }
            a->pos = endp;
        }
        if (a->end - a->pos < 3) return -1;
    }
    if (!samples) return 0;
    a->locked = 1;
    for (int e = 0; e < a->nel; e++) {
        AacEl *el = &a->el[e];
        int n = el->type == 1 ? 2 : 1;
        if (!el->present) {
            for (int i = 0; i < n; i++) memset(a->ch[el->ch + i].out, 0, sizeof(a->ch[0].out));
            continue;
        }
        for (int i = 0; i < n; i++) {
            AacCh *c = &a->ch[el->ch + i];
            if (c->tns_on) tns_apply(c);
            imdct_window(a, c);
        }
        if (a->sbr == 1) sbr_apply(a, el);
        el->present = 0;
    }
    int len2 = a->sbr == 1 ? 2048 : 1024;
    int nch = a->nch;
    if (a->ps == 1 && a->nch == 1) nch = 2;
    a->out_ch = nch;
    a->out_rate = a->sbr == 1 ? 2 * a->rate : a->rate;
    a->out_len = len2;
    static const uint8_t order[7][6] = { {0}, {0}, {0}, {1, 2, 0}, {1, 2, 0, 3}, {1, 2, 0, 3, 4},
                                         {1, 2, 0, 5, 3, 4} };   /* come FFmpeg: FL FR FC LFE BL BR */
    int sk = a->skip < len2 ? a->skip : len2;
    a->skip -= sk;
    len2 -= sk;
    for (int c = 0; c < nch; c++) {
        int s = a->lay >= 3 && a->lay <= 6 && nch == a->lay ? order[a->lay][c] : c;
        for (int n = 0; n < len2; n++) out[n * nch + c] = clip16(a->ch[s].out[n + sk]);
    }
    return len2;
}
