// kbd: mostra o cambia il layout della tastiera (console e programmi grafici).
//   kbd        -> stampa il layout attuale
//   kbd it     -> tastiera italiana       kbd us -> tastiera americana
#include <stdio.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/ioctl.h>

int main(int argc, char **argv) {
    if (argc < 2) {
        char b[8] = ""; int f = open("/proc/kbd", O_RDONLY);
        if (f >= 0) { int n = read(f, b, 7); if (n > 0) b[n] = 0; }
        printf("%s", b);
        return 0;
    }
    int n = !strcmp(argv[1], "it") ? 1 : !strcmp(argv[1], "us") ? 0 : -1;
    int f = open("/dev/console", O_RDWR);
    if (n < 0 || f < 0 || ioctl(f, 0x4B60, n) < 0) { fprintf(stderr, "uso: kbd [us|it]\n"); return 1; }
    return 0;
}
