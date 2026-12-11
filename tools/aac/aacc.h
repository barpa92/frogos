/* Modello in C del decodificatore AAC di girino (girino/aac.asm): stessa struttura dello stato,
 * stesse funzioni, stesse operazioni in doppia precisione nello stesso ordine. */
#ifndef AACC_H
#define AACC_H
#include <stdint.h>

#define AAC_MAXCH   8           /* canali del flusso */
#define AAC_MAXEL   8           /* elementi SCE/CPE/LFE */

typedef struct {
    /* ics_info */
    int32_t ws, ws_prev;        /* window_sequence: 0 lunga, 1 inizio, 2 otto corte, 3 fine */
    int32_t shape, shape_prev;  /* 0 seno, 1 KBD */
    int32_t max_sfb, nwin, ngroups, num_swb, tns_max;
    int32_t glen[8];
    const uint16_t *swb;
    uint8_t cb[128];            /* codice di ogni banda [gruppo * max_sfb + banda] */
    double sf[128];
    /* TNS */
    int32_t tns_on;
    int32_t nfilt[8], tlen[8][4], tord[8][4], tdir[8][4];
    double tcoef[8][4][32];
    /* impulsi */
    int32_t npulse, ppos[4], pamp[4];
    int32_t q[1024];            /* valori quantizzati (per gli impulsi) */
    double spec[1024];
    double ovl[1024];           /* seconda meta' della finestra precedente */
    double out[2048];           /* campioni del fotogramma (2048 con l'SBR) */
} AacCh;

typedef struct {
    /* dal flusso */
    int32_t frame_class, add_harm_flag, num_env, num_noise, amp_res;
    uint8_t freq_res[9], df_env[9], df_noise[2];
    uint8_t invf[2][5];         /* [0] attuale, [1] precedente */
    uint8_t add_harm[48];
    uint8_t env_q[9][48];
    uint8_t noise_q[3][5];
    uint8_t t_env[9], t_q[3], t_env_old;
    uint8_t s_idx[9][48];       /* s_indexmapped */
    /* stato */
    int32_t e_a[2];
    int32_t ypos, f_noise, f_sine;
    double env[9][48];
    double noise[3][5];
    double bw[5];
    double ana[320];            /* banco di analisi: x[0] e' il campione piu' recente */
    double syn[1280];           /* banco di sintesi: v */
    double W[2][32][32][2];     /* uscita dell'analisi, due fotogrammi */
    double Y[2][38][64][2];     /* uscita della regolazione, due fotogrammi */
    double g_temp[42][48], q_temp[42][48];
} SbrCh;

typedef struct {
    /* intestazione */
    int32_t start_freq, stop_freq, xover, freq_scale, alter_scale, noise_bands;   /* -1 all'inizio */
    int32_t amp_res_hdr, lim_bands, lim_gains, interpol, smoothing;
    int32_t start, ready, reset, id, coupling, pushed;
    int32_t k[3], kx[2], m[2];
    int32_t n_master, n[2], n_q, n_lim, num_patches;
    uint16_t f_master[49], f_low[25], f_high[49], f_noise[6], f_lim[30];
    uint8_t patch_num[6], patch_start[6];
} SbrHdr;

/* PS (stereo parametrico) */
typedef struct {
    int32_t start, enable_iid, iid_quant, nr_iid, nr_ipdopd, enable_icc, icc_mode, nr_icc;
    int32_t enable_ext, frame_class, num_env_old, num_env, enable_ipdopd, is34, is34_old;
    int32_t border[6];
    int8_t iid[5][34], icc[5][34], ipd[5][34], opd[5][34];
    int8_t ipd_hist[34], opd_hist[34];
    double in_buf[5][44][2];
    double delay[91][46][2];
    double ap_delay[50][3][37][2];
    double peak_nrg[34], power_smooth[34], peak_diff[34];
    double H11[2][6][34], H12[2][6][34], H21[2][6][34], H22[2][6][34];
    double Lbuf[91][32][2], Rbuf[91][32][2];
    double power[34][32], tg[34][32];               /* lavoro */
    int8_t ib[5][34], cb[5][34], pb[5][34], ob[5][34];
} PsSt;

typedef struct {
    int32_t type, tag;          /* 0 SCE, 1 CPE, 3 LFE */
    int32_t ch;                 /* primo canale */
    int32_t present;
} AacEl;

typedef struct {
    /* configurazione */
    int32_t aot, sri, rate, chancfg;
    int32_t sbr;                /* -1 non si sa (implicito), 0 no, 1 si' */
    int32_t ps;                 /* -1 non si sa, 0 no, 1 si' */
    int32_t locked;             /* elementi gia' fissati dal primo fotogramma */
    int32_t lay;                /* disposizione effettiva: 1-7 come chancfg, 0 dal PCE o in ordine */
    int32_t pce;                /* disposizione presa da un PCE */
    int32_t nch, nel;           /* canali ed elementi del flusso */
    int32_t out_ch, out_rate, out_len;
    int32_t skip;               /* campioni iniziali da scartare (libfaac, come FFmpeg) */
    /* lettore di bit */
    const uint8_t *bp;
    int64_t pos, end;           /* in bit */
    int32_t err;
    uint32_t rnd;
    int32_t ms[128];
    AacCh ch[AAC_MAXCH];
    AacEl el[AAC_MAXEL];
    SbrHdr sh[AAC_MAXEL];       /* SBR: un'intestazione per elemento */
    SbrCh sc[AAC_MAXCH + 1];        /* SBR: stato di ogni canale */
    PsSt pst;
    /* SBR: memoria di lavoro */
    double X_low[32][40][2], X_high[64][40][2], X[2][38][64][2];
    double alpha0[64][2], alpha1[64][2];
    double e_orig[8][48], q_map[8][48], e_curr[8][48], q_m[8][48], s_m[8][48], gain[8][48];
    uint8_t s_map[8][48];
    double buf[2048];
    double tmp[2048];
    uint8_t pkt[8192 + 16];     /* copia del pacchetto con 8 byte a zero in fondo */
} Aac;

int aac_init(Aac *a, const uint8_t *asc, int len);
int aac_decode(Aac *a, const uint8_t *data, int len, int16_t *out);

#endif
