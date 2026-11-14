// Suona un La (440 Hz) per un secondo su /dev/dsp (OSS), 44100 Hz, 16 bit, stereo.
// Stampa gli esiti degli ioctl: le stesse righe su Linux con OSS e su Frog.
#include <stdio.h>
#include <fcntl.h>
#include <unistd.h>
#include <math.h>
#include <stdlib.h>
#include <sys/ioctl.h>
#include <sys/soundcard.h>

int main(int argc, char **argv) {
    int hz = argc > 1 ? atoi(argv[1]) : 440, secs = argc > 2 ? atoi(argv[2]) : 1;
    int fd = open("/dev/dsp", O_WRONLY);
    if (fd < 0) { perror("/dev/dsp"); return 1; }
    int u8 = argc > 3 && argv[3][0] == 'u';   // "u8": 8 bit senza segno, mono, 22050 Hz (le conversioni del driver)
    int fmt = u8 ? AFMT_U8 : AFMT_S16_LE, ch = u8 ? 1 : 2, rate = u8 ? 22050 : 44100;
    printf("formato %d", ioctl(fd, SNDCTL_DSP_SETFMT, &fmt)); printf(" -> %d\n", fmt);
    printf("canali %d", ioctl(fd, SNDCTL_DSP_CHANNELS, &ch)); printf(" -> %d\n", ch);
    printf("frequenza %d", ioctl(fd, SNDCTL_DSP_SPEED, &rate)); printf(" -> %d\n", rate);
    static short buf[44100 * 2];
    for (int s = 0; s < secs; s++) {
        for (int i = 0; i < rate; i++) {
            short v = (short)(12000 * sin(2 * M_PI * hz * (double)(s * rate + i) / rate));
            if (u8) ((unsigned char *)buf)[i] = (unsigned char)(128 + v / 256);
            else { buf[2 * i] = v; buf[2 * i + 1] = v; }
        }
        ssize_t n = write(fd, buf, (size_t)rate * (u8 ? 1 : 4));
        printf("scritti %zd byte\n", n);
    }
    printf("sync %d\n", ioctl(fd, SNDCTL_DSP_SYNC, 0));
    close(fd);
    puts("TONO OK");
    return 0;
}
