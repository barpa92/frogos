/* Confronta girino/mp3.asm con minimp3 (C, senza SIMD) fotogramma per fotogramma.
   cc -O2 -ffp-contract=off -o mp3cmp mp3cmp.c mp3.o
   ./mp3cmp FILE.mp3 [uscita.raw]   -> differenze; in uscita il PCM dell'assembly (tutti i fotogrammi) */
#define MINIMP3_IMPLEMENTATION
#define MINIMP3_NO_SIMD
#define MINIMP3_ONLY_MP3
#ifdef IBRIDO
#include IBRIDO
#else
#include "minimp3.h"
#endif
#include <stdio.h>
#include <stdlib.h>
extern int mp3_scan(const uint8_t *p, long n, void *tab);
extern int mp3_frame(const uint8_t *f, int n, int16_t *pcm);
extern unsigned mp3_hz, mp3_ch, mp3_spf, mp3_skip;
extern long mp3_total;
struct ent { const uint8_t *p; int n, ms; };
int main(int argc, char **argv) {
    FILE *f = fopen(argv[1], "rb"); if (!f) return 2;
    fseek(f, 0, SEEK_END); long n = ftell(f); rewind(f);
    uint8_t *d = malloc(n + 16); fread(d, 1, n, f); fclose(f);
    int nf = mp3_scan(d, n, 0);
    struct ent *t = calloc(nf + 1, sizeof *t);
    mp3_scan(d, n, t);
    printf("fotogrammi %d, %u Hz, %u canali, %u campioni/fotogramma, salto %u, totale %ld\n", nf, mp3_hz, mp3_ch, mp3_spf, mp3_skip, mp3_total);
    FILE *o = argc > 2 ? fopen(argv[2], "wb") : 0;
    static mp3dec_t dec; mp3dec_init(&dec);
    static int16_t a[1152 * 2], b[1152 * 2];
    long diff = 0, tot = 0; int maxd = 0, bad = 0;
    for (int i = 0; i < nf; i++) {
        mp3dec_frame_info_t info;
        int ns = mp3dec_decode_frame(&dec, t[i].p, t[i].n, b, &info);
        int na = mp3_frame(t[i].p, t[i].n, a);
        int ch = info.channels;
        if (na != ns) { if (bad++ < 5) printf("fotogramma %d: campioni asm %d, C %d\n", i, na, ns); continue; }
        int fd = 0;
        for (int k = 0; k < ns * ch; k++) if (a[k] != b[k]) fd++;
        if (fd && getenv("PERFOT")) printf("fotogramma %d: %d diversi (primo a %d)\n", i, fd, ({int k=0; while(a[k]==b[k]) k++; k;}));
        for (int k = 0; k < ns * ch; k++) {
            int dd = abs(a[k] - b[k]);
            if (dd) { diff++; if (dd > maxd) maxd = dd; if (diff < 5) printf("fotogramma %d campione %d: asm %d C %d\n", i, k, a[k], b[k]); }
        }
        tot += ns * ch;
        if (o) fwrite(a, 2, na * ch, o);
    }
    printf("campioni %ld, diversi %ld, differenza massima %d, fotogrammi con numero diverso %d\n", tot, diff, maxd, bad);
    return diff || bad;
}
