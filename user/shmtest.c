// Memoria condivisa: memfd_create + mmap(MAP_SHARED) tra padre e figlio,
// e un file di /tmp mappato condiviso.
#define _GNU_SOURCE
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <sys/syscall.h>

int main(void) {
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
    printf("shm: %d %d %d %d %d %d\n", ok1, ok2, ok3, ok4, ok5, ok6);
    puts(ok1 && ok2 && ok3 && ok4 && ok5 && ok6 ? "SHM OK" : "SHM FALLITO");
    return 0;
}
