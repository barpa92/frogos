// Memoria condivisa: memfd_create + mmap(MAP_SHARED) tra padre e figlio,
// e un file di /tmp mappato condiviso.
#define _GNU_SOURCE
#include <stdio.h>
#include <errno.h>
#include <time.h>
#include <linux/futex.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <sys/syscall.h>

// memoria anonima condivisa: le pagine nascono al primo accesso di chiunque
static int anonima(void) {
    size_t n = 25 << 20;
    char *m = mmap(0, n, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
    if (m == MAP_FAILED) return 0;
    m[0] = 'P';                                      // toccata prima della fork
    int *fx = (int *)(m + 3 * 4096);                 // mai toccata prima della fork
    pid_t p = fork();
    if (p == 0) {
        if (m[0] != 'P') _exit(1);
        struct timespec t = {5, 0};
        if (syscall(SYS_futex, fx, 0, 0, &t, 0, 0) < 0 && errno == ETIMEDOUT) _exit(2);
        if (*fx != 7) _exit(3);
        strcpy(m + n - 4096, "dal figlio");
        m[0] = 'F';
        pid_t q = fork();                            // anche il nipote
        if (q == 0) { m[5 * 4096] = 'N'; _exit(0); }
        waitpid(q, 0, 0);
        _exit(0);
    }
    usleep(300000);
    *fx = 7;
    syscall(SYS_futex, fx, 1, 1, 0, 0, 0);
    int st = -1;
    waitpid(p, &st, 0);
    int ok = st == 0 && m[0] == 'F' && m[5 * 4096] == 'N' && m[9 * 4096] == 0
             && strcmp(m + n - 4096, "dal figlio") == 0;
    madvise(m, 4096, MADV_DONTNEED);                 // condivisa: il contenuto resta
    ok = ok && m[0] == 'F';
    if (!ok) printf("anonima: stato %x\n", st);
    return munmap(m, n) == 0 && ok;
}

int main(void) {
    int ok7 = anonima();
    for (int i = 0; i < 200; i++) {                  // niente perdite: 5 GB in tutto
        char *m = mmap(0, 25 << 20, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
        if (m == MAP_FAILED) { ok7 = 0; break; }
        for (int k = 0; k < 25 << 20; k += 4096) m[k] = 1;
        munmap(m, 25 << 20);
    }
    int fd = syscall(SYS_memfd_create, "prova", 0);
    if (fd < 0) { perror("memfd_create"); return 1; }
    if (ftruncate(fd, 3 * 4096 + 100) < 0) { perror("ftruncate"); return 1; }
    char *a = mmap(0, 4 * 4096, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    char *b = mmap(0, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 2 * 4096);
    if (a == MAP_FAILED || b == MAP_FAILED) { perror("mmap"); return 1; }
    strcpy(a + 2 * 4096 + 5, "ciao");
    int ok1 = strcmp(b + 5, "ciao") == 0;            // due mappature, stesse pagine
    pid_t p = fork();
    if (p == 0) { strcpy(a + 10, "dal figlio"); b[0] = 'F'; _exit(0); }
    waitpid(p, 0, 0);
    int ok2 = strcmp(a + 10, "dal figlio") == 0 && a[2 * 4096] == 'F';
    char buf[32] = {0};
    pread(fd, buf, 10, 10);                          // read vede le stesse pagine
    int ok3 = strcmp(buf, "dal figlio") == 0;
    pwrite(fd, "scritto", 7, 4096);
    int ok4 = memcmp(a + 4096, "scritto", 7) == 0;
    // una copia privata non deve cambiare il file
    char *c = mmap(0, 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE, fd, 0);
    c[10] = 'X';
    int ok5 = a[10] == 'd' && c[11] == 'a';
    // file normale di /tmp mappato condiviso
    int f2 = open("/tmp/shm.dat", O_RDWR | O_CREAT | O_TRUNC, 0600);
    write(f2, "0123456789", 10);
    char *d = mmap(0, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, f2, 0);
    d[0] = 'Z';
    lseek(f2, 0, SEEK_SET);
    char b2[11] = {0};
    read(f2, b2, 10);
    int ok6 = strcmp(b2, "Z123456789") == 0;
    munmap(a, 4 * 4096); munmap(b, 4096); close(fd);
    printf("shm: %d %d %d %d %d %d %d\n", ok1, ok2, ok3, ok4, ok5, ok6, ok7);
    puts(ok1 && ok2 && ok3 && ok4 && ok5 && ok6 && ok7 ? "SHM OK" : "SHM FALLITO");
    return 0;
}
