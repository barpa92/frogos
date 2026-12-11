/* PS (stereo parametrico, HE-AACv2, ISO/IEC 14496-3 8.6.4) del modello: lettura dei parametri,
 * banco ibrido, decorrelazione con i filtri passa-tutto, miscela; come FFmpeg. */
#include <string.h>
#include "psc.h"
#include "aactab.h"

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

static int huff(Aac *a, const int16_t *t)
{
    int n = 0;
    for (;;) {
        int c = t[2 * n + gb(a, 1)];
        if (c < 0) return ~c - 128;
        n = c;
    }
}

static const int16_t *const hps[10] = { hps0, hps1, hps2, hps3, hps4, hps5, hps6, hps7, hps8, hps9 };

/* tipo 0 iid, 1 icc, 2 ipd/opd */
static int read_par(Aac *a, PsSt *p, int8_t (*par)[34], int tab, int e, int dt, int type)
{
    int num = type == 0 ? p->nr_iid : type == 1 ? p->nr_icc : p->nr_ipdopd;
    const int16_t *t = hps[tab];
    int val = 0;
    int ep = e ? e - 1 : p->num_env_old - 1;
    if (ep < 0) ep = 0;
    for (int b = 0; b < num; b++) {
        if (dt) val = par[ep][b] + huff(a, t);
        else val += huff(a, t);
        if (type == 2) val &= 7;
        par[e][b] = val;
        if (type == 0 && (par[e][b] > 7 + 8 * p->iid_quant || par[e][b] < -(7 + 8 * p->iid_quant))) return -1;
        if (type == 1 && (uint8_t)par[e][b] > 7) return -1;
    }
    return 0;
}

int ps_read(Aac *a, int left)
{
    static const int8_t nenv_tab[2][4] = { { 0, 1, 2, 4 }, { 1, 2, 3, 4 } };
    static const int8_t nr_par[6] = { 10, 20, 34, 10, 20, 34 };
    static const int8_t nr_pd[6] = { 5, 11, 17, 5, 11, 17 };
    PsSt *p = &a->pst;
    int64_t start = a->pos;
    int e;
    int header = gb(a, 1);
    if (header) {
        if ((p->enable_iid = gb(a, 1))) {
            int mode = gb(a, 3);
            if (mode > 5) goto err;
            p->nr_iid = nr_par[mode];
            p->iid_quant = mode > 2;
            p->nr_ipdopd = nr_pd[mode];
        }
        if ((p->enable_icc = gb(a, 1))) {
            p->icc_mode = gb(a, 3);
            if (p->icc_mode > 5) goto err;
            p->nr_icc = nr_par[p->icc_mode];
        }
        p->enable_ext = gb(a, 1);
    }
    p->frame_class = gb(a, 1);
    p->num_env_old = p->num_env;
    p->num_env = nenv_tab[p->frame_class][gb(a, 2)];
    p->border[0] = -1;
    if (p->frame_class) {
        for (e = 1; e <= p->num_env; e++) {
            p->border[e] = gb(a, 5);
            if (p->border[e] < p->border[e - 1]) goto err;
        }
    } else {
        static const int8_t lg[5] = { 0, 0, 1, 1, 2 };
        for (e = 1; e <= p->num_env; e++) p->border[e] = (e * 32 >> lg[p->num_env]) - 1;
    }
    if (p->enable_iid) {
        for (e = 0; e < p->num_env; e++) {
            int dt = gb(a, 1);
            static const int tabs[4] = { 2, 0, 3, 1 };     /* df0, df1, dt0, dt1 */
            if (read_par(a, p, p->iid, tabs[2 * dt + p->iid_quant], e, dt, 0)) goto err;
        }
    } else
        memset(p->iid, 0, sizeof(p->iid));
    if (p->enable_icc) {
        for (e = 0; e < p->num_env; e++) {
            int dt = gb(a, 1);
            if (read_par(a, p, p->icc, dt ? 5 : 4, e, dt, 1)) goto err;
        }
    } else
        memset(p->icc, 0, sizeof(p->icc));
    if (p->enable_ext) {
        int cnt = gb(a, 4);
        if (cnt == 15) cnt += gb(a, 8);
        cnt *= 8;
        while (cnt > 7) {
            int id = gb(a, 2);
            int64_t c0 = a->pos;
            if (id == 0) {
                p->enable_ipdopd = gb(a, 1);
                if (p->enable_ipdopd)
                    for (e = 0; e < p->num_env; e++) {
                        int dt = gb(a, 1);
                        read_par(a, p, p->ipd, dt ? 7 : 6, e, dt, 2);
                        dt = gb(a, 1);
                        read_par(a, p, p->opd, dt ? 9 : 8, e, dt, 2);
                    }
                gb(a, 1);
            }
            cnt -= 2 + (int)(a->pos - c0);
        }
        if (cnt < 0) goto err;
        a->pos += cnt;
    }
    if (!p->num_env || p->border[p->num_env] < 31) {    /* inviluppo finto fino alla fine */
        int src = p->num_env ? p->num_env - 1 : p->num_env_old - 1;
        if (src >= 0 && src != p->num_env) {
            if (p->enable_iid) memcpy(p->iid[p->num_env], p->iid[src], 34);
            if (p->enable_icc) memcpy(p->icc[p->num_env], p->icc[src], 34);
            if (p->enable_ipdopd) {
                memcpy(p->ipd[p->num_env], p->ipd[src], 34);
                memcpy(p->opd[p->num_env], p->opd[src], 34);
            }
        }
        if (p->enable_iid)
            for (int b = 0; b < p->nr_iid; b++) {
                int v = p->iid[p->num_env][b];
                if (v > 7 + 8 * p->iid_quant || v < -(7 + 8 * p->iid_quant)) goto err;
            }
        if (p->enable_icc)
            for (int b = 0; b < p->nr_iid; b++)
                if ((uint8_t)p->icc[p->num_env][b] > 7) goto err;
        p->num_env++;
        p->border[p->num_env] = 31;
    }
    p->is34_old = p->is34;
    if (p->enable_iid || p->enable_icc)
        p->is34 = (p->enable_iid && p->nr_iid == 34) || (p->enable_icc && p->nr_icc == 34);
    if (!p->enable_ipdopd) {
        memset(p->ipd, 0, sizeof(p->ipd));
        memset(p->opd, 0, sizeof(p->opd));
    }
    if (header) p->start = 1;
    {
        int used = (int)(a->pos - start);
        if (used <= left) return used;
    }
err:
    p->start = 0;
    a->pos = start + left;
    memset(p->iid, 0, sizeof(p->iid));
    memset(p->icc, 0, sizeof(p->icc));
    memset(p->ipd, 0, sizeof(p->ipd));
    memset(p->opd, 0, sizeof(p->opd));
    return left;
}

/* ---------------------------------------------------------------- banco ibrido */
static void hyb_cx(double (*out)[2], double (*in)[2], const double *f, int stride, int n)
{
    double re0[6], re1[6], im0[6], im1[6];
    for (int j = 0; j < 6; j++) {
        re0[j] = in[j][0] + in[12 - j][0];
        re1[j] = in[j][1] - in[12 - j][1];
        im0[j] = in[j][1] + in[12 - j][1];
        im1[j] = in[j][0] - in[12 - j][0];
    }
    for (int i = 0; i < n; i++) {
        const double *fi = f + 16 * i;
        double sr = fi[12] * in[6][0], si = fi[12] * in[6][1];
        for (int j = 0; j < 6; j++) {
            sr += fi[2 * j] * re0[j] - fi[2 * j + 1] * re1[j];
            si += fi[2 * j] * im0[j] + fi[2 * j + 1] * im1[j];
        }
        out[i * stride][0] = sr;
        out[i * stride][1] = si;
    }
}

static void hyb2_re(double (*in)[2], double (*out)[32][2], int rev)
{
    static const double g1[7] = { 0.0, 0.01899487526049, 0.0, -0.07293139167538, 0.0, 0.30596630545168, 0.5 };
    for (int i = 0; i < 32; i++, in++) {
        double ri = g1[6] * in[6][0], ro = 0, ii = g1[6] * in[6][1], io = 0;
        for (int j = 0; j < 6; j += 2) {
            ro += g1[j + 1] * (in[j + 1][0] + in[12 - j - 1][0]);
            io += g1[j + 1] * (in[j + 1][1] + in[12 - j - 1][1]);
        }
        out[rev][i][0] = ri + ro;
        out[rev][i][1] = ii + io;
        out[!rev][i][0] = ri - ro;
        out[!rev][i][1] = ii - io;
    }
}

static void hyb_analysis(PsSt *p, double out[91][32][2], double X[38][64][2], int is34)
{
    for (int i = 0; i < 5; i++)
        for (int j = 0; j < 38; j++) {
            p->in_buf[i][j + 6][0] = X[j][i][0];
            p->in_buf[i][j + 6][1] = X[j][i][1];
        }
    int first;
    if (is34) {
        for (int i = 0; i < 32; i++) {
            hyb_cx(&out[0][i], p->in_buf[0] + i, ps_f34_0_12, 32, 12);
            hyb_cx(&out[12][i], p->in_buf[1] + i, ps_f34_1_8, 32, 8);
            hyb_cx(&out[20][i], p->in_buf[2] + i, ps_f34_2_4, 32, 4);
            hyb_cx(&out[24][i], p->in_buf[3] + i, ps_f34_2_4, 32, 4);
            hyb_cx(&out[28][i], p->in_buf[4] + i, ps_f34_2_4, 32, 4);
        }
        first = 5;
    } else {
        double t[8][2];
        for (int i = 0; i < 32; i++) {
            hyb_cx(t, p->in_buf[0] + i, ps_f20_0_8, 1, 8);
            out[0][i][0] = t[6][0]; out[0][i][1] = t[6][1];
            out[1][i][0] = t[7][0]; out[1][i][1] = t[7][1];
            out[2][i][0] = t[0][0]; out[2][i][1] = t[0][1];
            out[3][i][0] = t[1][0]; out[3][i][1] = t[1][1];
            out[4][i][0] = t[2][0] + t[5][0]; out[4][i][1] = t[2][1] + t[5][1];
            out[5][i][0] = t[3][0] + t[4][0]; out[5][i][1] = t[3][1] + t[4][1];
        }
        hyb2_re(p->in_buf[1], out + 6, 1);
        hyb2_re(p->in_buf[2], out + 8, 0);
        first = 3;
    }
    int base = is34 ? 27 : 7;
    for (int i = first; i < 64; i++)
        for (int j = 0; j < 32; j++) {
            out[base + i][j][0] = X[j][i][0];
            out[base + i][j][1] = X[j][i][1];
        }
    for (int i = 0; i < 5; i++) memcpy(p->in_buf[i], p->in_buf[i] + 32, 6 * sizeof(p->in_buf[i][0]));
}

static void hyb_synthesis(double X[38][64][2], double in[91][32][2], int is34)
{
    if (is34) {
        for (int n = 0; n < 32; n++) {
            for (int c = 0; c < 2; c++) {
                double s0 = 0, s1 = 0, s2 = 0, s3 = 0, s4 = 0;
                for (int i = 0; i < 12; i++) s0 += in[i][n][c];
                for (int i = 0; i < 8; i++) s1 += in[12 + i][n][c];
                for (int i = 0; i < 4; i++) {
                    s2 += in[20 + i][n][c];
                    s3 += in[24 + i][n][c];
                    s4 += in[28 + i][n][c];
                }
                X[n][0][c] = s0; X[n][1][c] = s1; X[n][2][c] = s2; X[n][3][c] = s3; X[n][4][c] = s4;
            }
        }
        for (int i = 5; i < 64; i++)
            for (int n = 0; n < 32; n++) {
                X[n][i][0] = in[27 + i][n][0];
                X[n][i][1] = in[27 + i][n][1];
            }
    } else {
        for (int n = 0; n < 32; n++)
            for (int c = 0; c < 2; c++) {
                X[n][0][c] = in[0][n][c] + in[1][n][c] + in[2][n][c] + in[3][n][c] + in[4][n][c] + in[5][n][c];
                X[n][1][c] = in[6][n][c] + in[7][n][c];
                X[n][2][c] = in[8][n][c] + in[9][n][c];
            }
        for (int i = 3; i < 64; i++)
            for (int n = 0; n < 32; n++) {
                X[n][i][0] = in[7 + i][n][0];
                X[n][i][1] = in[7 + i][n][1];
            }
    }
}

/* ---------------------------------------------------------------- decorrelazione */
static const int NR_PAR[2] = { 20, 34 }, NR_IPDOPD[2] = { 11, 17 }, NR_BANDS[2] = { 71, 91 };
static const int DECAY_CUTOFF[2] = { 10, 32 }, NR_ALLPASS[2] = { 30, 50 }, SHORT_DELAY[2] = { 42, 62 };

static void decorrelation(PsSt *p, double (*out)[32][2], double (*s)[32][2], int is34)
{
    double (*power)[32] = p->power, (*tg)[32] = p->tg;
    const int8_t *k2i = is34 ? k_to_i_34 : k_to_i_20;
    static const double ap[3] = { 0.65143905753106, 0.56471812200776, 0.48954165955695 };
    memset(power, 0, sizeof(p->power));
    if (is34 != p->is34_old) {
        memset(p->peak_nrg, 0, sizeof(p->peak_nrg));
        memset(p->power_smooth, 0, sizeof(p->power_smooth));
        memset(p->peak_diff, 0, sizeof(p->peak_diff));
        memset(p->delay, 0, sizeof(p->delay));
        memset(p->ap_delay, 0, sizeof(p->ap_delay));
    }
    for (int k = 0; k < NR_BANDS[is34]; k++) {
        int i = k2i[k];
        for (int n = 0; n < 32; n++) power[i][n] += s[k][n][0] * s[k][n][0] + s[k][n][1] * s[k][n][1];
    }
    for (int i = 0; i < NR_PAR[is34]; i++)
        for (int n = 0; n < 32; n++) {
            double dp = 0.76592833836465 * p->peak_nrg[i];
            p->peak_nrg[i] = dp > power[i][n] ? dp : power[i][n];
            p->power_smooth[i] += 0.25 * (power[i][n] - p->power_smooth[i]);
            p->peak_diff[i] += 0.25 * (p->peak_nrg[i] - power[i][n] - p->peak_diff[i]);
            double den = 1.5 * p->peak_diff[i];
            tg[i][n] = den > p->power_smooth[i] ? p->power_smooth[i] / den : 1.0;
        }
    int k;
    for (k = 0; k < NR_ALLPASS[is34]; k++) {
        int b = k2i[k];
        double gds = 1.0 - 0.05 * (k - DECAY_CUTOFF[is34]);
        if (gds < 0) gds = 0;
        if (gds > 1) gds = 1;
        memcpy(p->delay[k], p->delay[k] + 32, 14 * sizeof(p->delay[k][0]));
        memcpy(p->delay[k] + 14, s[k], 32 * sizeof(p->delay[k][0]));
        for (int m = 0; m < 3; m++) memcpy(p->ap_delay[k][m], p->ap_delay[k][m] + 32, 5 * sizeof(p->ap_delay[k][m][0]));
        const double *phi = ps_phifract + 100 * is34 + 2 * k;
        const double *Q = ps_qfract + 300 * is34 + 6 * k;
        double ag[3];
        for (int m = 0; m < 3; m++) ag[m] = ap[m] * gds;
        double (*dl)[2] = p->delay[k] + 12;
        for (int n = 0; n < 32; n++) {
            double ir = dl[n][0] * phi[0] - dl[n][1] * phi[1];
            double ii = dl[n][0] * phi[1] + dl[n][1] * phi[0];
            for (int m = 0; m < 3; m++) {
                double ar = ag[m] * ir, ai = ag[m] * ii;
                double lr = p->ap_delay[k][m][n + 2 - m][0], li = p->ap_delay[k][m][n + 2 - m][1];
                double ar0 = ir, ai0 = ii;
                ir = lr * Q[2 * m] - li * Q[2 * m + 1];
                ir -= ar;
                ii = lr * Q[2 * m + 1] + li * Q[2 * m];
                ii -= ai;
                p->ap_delay[k][m][n + 5][0] = ar0 + ag[m] * ir;
                p->ap_delay[k][m][n + 5][1] = ai0 + ag[m] * ii;
            }
            out[k][n][0] = tg[b][n] * ir;
            out[k][n][1] = tg[b][n] * ii;
        }
    }
    for (; k < NR_BANDS[is34]; k++) {
        int i = k2i[k], d = k < SHORT_DELAY[is34] ? 14 : 1;
        memcpy(p->delay[k], p->delay[k] + 32, 14 * sizeof(p->delay[k][0]));
        memcpy(p->delay[k] + 14, s[k], 32 * sizeof(p->delay[k][0]));
        for (int n = 0; n < 32; n++) {
            out[k][n][0] = p->delay[k][14 - d + n][0] * tg[i][n];
            out[k][n][1] = p->delay[k][14 - d + n][1] * tg[i][n];
        }
    }
}

/* ---------------------------------------------------------------- miscela */
static void map34_20(int8_t *o, const int8_t *p, int full)
{
    o[0] = (2 * p[0] + p[1]) / 3; o[1] = (p[1] + 2 * p[2]) / 3;
    o[2] = (2 * p[3] + p[4]) / 3; o[3] = (p[4] + 2 * p[5]) / 3;
    o[4] = (p[6] + p[7]) / 2; o[5] = (p[8] + p[9]) / 2;
    o[6] = p[10]; o[7] = p[11];
    o[8] = (p[12] + p[13]) / 2; o[9] = (p[14] + p[15]) / 2;
    o[10] = p[16];
    if (full) {
        o[11] = p[17]; o[12] = p[18]; o[13] = p[19];
        o[14] = (p[20] + p[21]) / 2; o[15] = (p[22] + p[23]) / 2;
        o[16] = (p[24] + p[25]) / 2; o[17] = (p[26] + p[27]) / 2;
        o[18] = (p[28] + p[29] + p[30] + p[31]) / 4;
        o[19] = (p[32] + p[33]) / 2;
    }
}

static void map10_20(int8_t *o, const int8_t *p, int full)
{
    int b;
    if (full) b = 9;
    else { b = 4; o[10] = 0; }
    for (; b >= 0; b--) o[2 * b + 1] = o[2 * b] = p[b];
}

static void map20_34(int8_t *o, const int8_t *p, int full)
{
    if (full) {
        o[33] = o[32] = p[19];
        o[31] = o[30] = o[29] = o[28] = p[18];
        o[27] = o[26] = p[17];
        o[25] = o[24] = p[16];
        o[23] = o[22] = p[15];
        o[21] = o[20] = p[14];
        o[19] = p[13]; o[18] = p[12]; o[17] = p[11];
    }
    o[16] = p[10];
    o[15] = o[14] = p[9];
    o[13] = o[12] = p[8];
    o[11] = p[7]; o[10] = p[6];
    o[9] = o[8] = p[5];
    o[7] = o[6] = p[4];
    o[5] = p[3];
    o[4] = (p[2] + p[3]) / 2;
    o[3] = p[2]; o[2] = p[1];
    o[1] = (p[0] + p[1]) / 2;
    o[0] = p[0];
}

static void map10_34(int8_t *o, const int8_t *p, int full)
{
    if (full) {
        o[33] = o[32] = o[31] = o[30] = o[29] = o[28] = p[9];
        o[27] = o[26] = o[25] = o[24] = p[8];
        o[23] = o[22] = o[21] = o[20] = p[7];
        o[19] = o[18] = p[6];
        o[17] = o[16] = p[5];
    } else
        o[16] = 0;
    o[15] = o[14] = o[13] = o[12] = p[4];
    o[11] = o[10] = p[3];
    o[9] = o[8] = o[7] = o[6] = p[2];
    o[5] = o[4] = o[3] = p[1];
    o[2] = o[1] = o[0] = p[0];
}

static void mapval34_20(double *p)
{
    p[0] = (2 * p[0] + p[1]) * (double)0.33333333f;
    p[1] = (p[1] + 2 * p[2]) * (double)0.33333333f;
    p[2] = (2 * p[3] + p[4]) * (double)0.33333333f;
    p[3] = (p[4] + 2 * p[5]) * (double)0.33333333f;
    p[4] = (p[6] + p[7]) * 0.5; p[5] = (p[8] + p[9]) * 0.5;
    p[6] = p[10]; p[7] = p[11];
    p[8] = (p[12] + p[13]) * 0.5; p[9] = (p[14] + p[15]) * 0.5;
    p[10] = p[16]; p[11] = p[17]; p[12] = p[18]; p[13] = p[19];
    p[14] = (p[20] + p[21]) * 0.5; p[15] = (p[22] + p[23]) * 0.5;
    p[16] = (p[24] + p[25]) * 0.5; p[17] = (p[26] + p[27]) * 0.5;
    p[18] = (p[28] + p[29] + p[30] + p[31]) * 0.25;
    p[19] = (p[32] + p[33]) * 0.5;
}

static void mapval20_34(double *p)
{
    p[33] = p[32] = p[19];
    p[31] = p[30] = p[29] = p[28] = p[18];
    p[27] = p[26] = p[17];
    p[25] = p[24] = p[16];
    p[23] = p[22] = p[15];
    p[21] = p[20] = p[14];
    p[19] = p[13]; p[18] = p[12]; p[17] = p[11]; p[16] = p[10];
    p[15] = p[14] = p[9];
    p[13] = p[12] = p[8];
    p[11] = p[7]; p[10] = p[6];
    p[9] = p[8] = p[5];
    p[7] = p[6] = p[4];
    p[5] = p[3];
    p[4] = (p[2] + p[3]) * 0.5;
    p[3] = p[2]; p[2] = p[1];
    p[1] = (p[0] + p[1]) * 0.5;
}

static int8_t (*remap(int8_t (*buf)[34], int8_t (*par)[34], int num, int nenv, int full, int is34))[34]
{
    for (int e = 0; e < nenv; e++) {
        if (is34) {
            if (num == 20 || num == 11) map20_34(buf[e], par[e], full);
            else if (num == 10 || num == 5) map10_34(buf[e], par[e], full);
            else return par;
        } else {
            if (num == 34 || num == 17) map34_20(buf[e], par[e], full);
            else if (num == 10 || num == 5) map10_20(buf[e], par[e], full);
            else return par;
        }
    }
    return buf;
}

static void stereo(PsSt *p, double (*l)[32][2], double (*r)[32][2], int is34)
{
    int8_t (*ib)[34] = p->ib, (*cb)[34] = p->cb, (*pb)[34] = p->pb, (*ob)[34] = p->ob;
    const int8_t *k2i = is34 ? k_to_i_34 : k_to_i_20;
    const double *lut = p->icc_mode < 3 ? ps_ha : ps_hb;
    double (*H[4])[6][34] = { p->H11, p->H12, p->H21, p->H22 };
    if (p->num_env_old)
        for (int j = 0; j < 4; j++)
            for (int c = 0; c < 2; c++) memcpy(H[j][c][0], H[j][c][p->num_env_old], sizeof(H[j][c][0]));
    int8_t (*iid)[34] = remap(ib, p->iid, p->nr_iid, p->num_env, 1, is34);
    int8_t (*icc)[34] = remap(cb, p->icc, p->nr_icc, p->num_env, 1, is34);
    int8_t (*ipd)[34] = pb, (*opd)[34] = ob;
    if (p->enable_ipdopd) {
        ipd = remap(pb, p->ipd, p->nr_ipdopd, p->num_env, 0, is34);
        opd = remap(ob, p->opd, p->nr_ipdopd, p->num_env, 0, is34);
    }
    if (is34 && !p->is34_old) {
        for (int j = 0; j < 4; j++) { mapval20_34(H[j][0][0]); mapval20_34(H[j][1][0]); }
        memset(p->ipd_hist, 0, 17); memset(p->opd_hist, 0, 17);
    } else if (!is34 && p->is34_old) {
        for (int j = 0; j < 4; j++) { mapval34_20(H[j][0][0]); mapval34_20(H[j][1][0]); }
        memset(p->ipd_hist, 0, 17); memset(p->opd_hist, 0, 17);
    }
    for (int e = 0; e < p->num_env; e++) {
        for (int b = 0; b < NR_PAR[is34]; b++) {
            const double *hl = lut + 32 * (iid[e][b] + 7 + 23 * p->iid_quant) + 4 * icc[e][b];
            double h11 = hl[0], h12 = hl[1], h21 = hl[2], h22 = hl[3];
            if (p->enable_ipdopd && b < NR_IPDOPD[is34]) {
                int oi = p->opd_hist[b] * 8 + opd[e][b];
                int ii = p->ipd_hist[b] * 8 + ipd[e][b];
                double ore = ps_pd_re[oi], oim = ps_pd_im[oi], ire = ps_pd_re[ii], iim = ps_pd_im[ii];
                p->opd_hist[b] = oi & 0x3F;
                p->ipd_hist[b] = ii & 0x3F;
                double are = ore * ire + oim * iim;
                double aim = oim * ire - ore * iim;
                double h11i = h11 * oim, h12i = h12 * aim, h21i = h21 * oim, h22i = h22 * aim;
                h11 = h11 * ore; h12 = h12 * are; h21 = h21 * ore; h22 = h22 * are;
                p->H11[1][e + 1][b] = h11i;
                p->H12[1][e + 1][b] = h12i;
                p->H21[1][e + 1][b] = h21i;
                p->H22[1][e + 1][b] = h22i;
            }
            p->H11[0][e + 1][b] = h11;
            p->H12[0][e + 1][b] = h12;
            p->H21[0][e + 1][b] = h21;
            p->H22[0][e + 1][b] = h22;
        }
        for (int k = 0; k < NR_BANDS[is34]; k++) {
            double h[2][4], hs[2][4];
            int start = p->border[e], stop = p->border[e + 1];
            double width = 1.0 / ((stop - start) ? (stop - start) : 1);
            int b = k2i[k];
            for (int j = 0; j < 4; j++) h[0][j] = H[j][0][e][b];
            if (p->enable_ipdopd) {
                double sg = (is34 && k <= 13 && k >= 9) || (!is34 && k <= 1) ? -1.0 : 1.0;
                for (int j = 0; j < 4; j++) h[1][j] = sg * H[j][1][e][b];
            }
            for (int j = 0; j < 4; j++) hs[0][j] = (H[j][0][e + 1][b] - h[0][j]) * width;
            if (p->enable_ipdopd)
                for (int j = 0; j < 4; j++) hs[1][j] = (H[j][1][e + 1][b] - h[1][j]) * width;
            if (!(stop - start)) continue;
            double (*L)[2] = l[k] + 1 + start, (*R)[2] = r[k] + 1 + start;
            for (int n = 0; n < stop - start; n++) {
                double lr = L[n][0], li = L[n][1], rr = R[n][0], ri = R[n][1];
                for (int j = 0; j < 4; j++) h[0][j] += hs[0][j];
                if (p->enable_ipdopd) {
                    for (int j = 0; j < 4; j++) h[1][j] += hs[1][j];
                    L[n][0] = h[0][0] * lr + h[0][2] * rr - h[1][0] * li - h[1][2] * ri;
                    L[n][1] = h[0][0] * li + h[0][2] * ri + h[1][0] * lr + h[1][2] * rr;
                    R[n][0] = h[0][1] * lr + h[0][3] * rr - h[1][1] * li - h[1][3] * ri;
                    R[n][1] = h[0][1] * li + h[0][3] * ri + h[1][1] * lr + h[1][3] * rr;
                } else {
                    L[n][0] = h[0][0] * lr + h[0][2] * rr;
                    L[n][1] = h[0][0] * li + h[0][2] * ri;
                    R[n][0] = h[0][1] * lr + h[0][3] * rr;
                    R[n][1] = h[0][1] * li + h[0][3] * ri;
                }
            }
        }
    }
}

void ps_apply(Aac *a, int top)
{
    PsSt *p = &a->pst;
    int is34 = p->is34;
    top += NR_BANDS[is34] - 64;
    if (top < NR_BANDS[is34]) memset(p->delay + top, 0, (NR_BANDS[is34] - top) * sizeof(p->delay[0]));
    if (top < NR_ALLPASS[is34]) memset(p->ap_delay + top, 0, (NR_ALLPASS[is34] - top) * sizeof(p->ap_delay[0]));
    hyb_analysis(p, p->Lbuf, a->X[0], is34);
    decorrelation(p, p->Rbuf, p->Lbuf, is34);
    stereo(p, p->Lbuf, p->Rbuf, is34);
    hyb_synthesis(a->X[0], p->Lbuf, is34);
    hyb_synthesis(a->X[1], p->Rbuf, is34);
}
