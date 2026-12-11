/* aacmain FILE.aac > pcm: decodifica un file ADTS con il modello (s16le, canali interlacciati) */
#include <stdio.h>
#include <stdlib.h>
#include "aacc.h"

int main(int argc, char **argv)
{
    if (argc < 2) return 2;
    FILE *f = fopen(argv[1], "rb");
    if (!f) return 2;
    static uint8_t data[64 << 20];
    long n = fread(data, 1, sizeof(data), f);
    fclose(f);
    static Aac a;
    static int16_t out[2048 * 8];
    aac_init(&a, NULL, 0);
    long p = 0;
    int frames = 0, errs = 0;
    while (p + 7 <= n) {
        if (data[p] != 0xFF || (data[p + 1] & 0xF0) != 0xF0) { p++; continue; }
        int len = (data[p + 3] & 3) << 11 | data[p + 4] << 3 | data[p + 5] >> 5;
        if (len < 7 || p + len > n) break;
        int r = aac_decode(&a, data + p, len, out);
        if (r < 0) { errs++; fprintf(stderr, "errore al fotogramma %d\n", frames); }
        else fwrite(out, 2, (size_t)r * a.out_ch, stdout);
        frames++;
        p += len;
    }
    fprintf(stderr, "%d fotogrammi, %d errori, %d canali, %d Hz\n", frames, errs, a.out_ch, a.out_rate);
    return errs != 0;
}
