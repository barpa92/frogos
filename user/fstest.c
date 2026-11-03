/* fstest - mette alla prova il filesystem con le normali funzioni di libc.
 * Lavora dentro la cartella passata come argomento. L'output non contiene
 * nulla che dipenda dal sistema, cosi' si confronta riga per riga tra
 * Linux e Frog. */
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

static int ok = 0, falliti = 0;

static void r(const char *cosa, long v)
{
    if (v < 0)
        printf("%-40s errore: %s\n", cosa, strerror(errno));
    else
        printf("%-40s %ld\n", cosa, v);
}

static void atteso(const char *cosa, int cond)
{
    printf("%-40s %s\n", cosa, cond ? "ok" : "SBAGLIATO");
    cond ? ok++ : falliti++;
}

static void elenca(const char *dir)
{
    char *nomi[64];
    int n = 0;
    DIR *d = opendir(dir);
    struct dirent *e;
    if (!d) {
        r("opendir", -1);
        return;
    }
    while ((e = readdir(d)) && n < 64)
        if (strcmp(e->d_name, ".") && strcmp(e->d_name, ".."))
            nomi[n++] = strdup(e->d_name);
    closedir(d);
    for (int i = 0; i < n; i++)             /* ordine alfabetico: readdir */
        for (int j = i + 1; j < n; j++)     /* non garantisce un ordine   */
            if (strcmp(nomi[i], nomi[j]) > 0) {
                char *t = nomi[i]; nomi[i] = nomi[j]; nomi[j] = t;
            }
    printf("contenuto di %s:", dir);
    for (int i = 0; i < n; i++) {
        struct stat st;
        lstat(nomi[i], &st);
        printf(" %s%s", nomi[i], S_ISDIR(st.st_mode) ? "/" : S_ISLNK(st.st_mode) ? "@" : "");
        free(nomi[i]);
    }
    printf("\n");
}

static long leggi(const char *nome, char *buf, size_t max)
{
    int fd = open(nome, O_RDONLY);
    if (fd < 0)
        return -1;
    long n = read(fd, buf, max - 1);
    close(fd);
    buf[n < 0 ? 0 : n] = 0;
    return n;
}

int main(int argc, char **argv)
{
    char buf[256], cwd[512];
    struct stat st;
    int fd;

    setvbuf(stdout, NULL, _IOLBF, 0);
    if (argc < 2 || chdir(argv[1]) < 0) {
        printf("uso: fstest CARTELLA\n");
        return 2;
    }
    umask(022);

    printf("== cartelle ==\n");
    r("mkdir prova", mkdir("prova", 0755));
    r("mkdir prova (di nuovo)", mkdir("prova", 0755));
    r("chdir prova", chdir("prova"));

    printf("== scrittura e lettura ==\n");
    fd = open("a.txt", O_CREAT | O_WRONLY | O_TRUNC, 0666);
    atteso("open O_CREAT restituisce fd 3", fd == 3);
    r("write 'ciao rana\\n'", write(fd, "ciao rana\n", 10));
    r("write 'seconda riga\\n'", write(fd, "seconda riga\n", 13));
    r("close", close(fd));
    r("leggo a.txt", leggi("a.txt", buf, sizeof buf));
    printf("  contenuto: %s", buf);
    fd = open("a.txt", O_RDONLY);
    r("lseek SEEK_SET 5", lseek(fd, 5, SEEK_SET));
    r("read 4", read(fd, buf, 4));
    buf[4] = 0;
    printf("  letto: %s\n", buf);
    r("lseek SEEK_END -6", lseek(fd, -6, SEEK_END));
    r("read fino alla fine", read(fd, buf, 100));
    r("read a fine file", read(fd, buf, 100));
    r("write su fd in sola lettura", write(fd, "x", 1));
    r("lseek negativo", lseek(fd, -100, SEEK_SET));
    r("pread 4 byte da offset 15", pread(fd, buf, 4, 15));
    buf[4] = 0;
    printf("  letto: %s\n", buf);
    close(fd);

    fd = open("a.txt", O_WRONLY | O_APPEND);
    r("write in O_APPEND", write(fd, "terza\n", 6));
    close(fd);
    stat("a.txt", &st);
    printf("stat a.txt: regolare=%d dimensione=%ld permessi=%o\n",
           S_ISREG(st.st_mode), (long)st.st_size, st.st_mode & 0777);

    printf("== dimensione ==\n");
    fd = open("a.txt", O_RDWR);
    r("ftruncate a 4", ftruncate(fd, 4));
    r("leggo a.txt", leggi("a.txt", buf, sizeof buf));
    printf("  contenuto: %s\n", buf);
    r("ftruncate a 8 (allunga)", ftruncate(fd, 8));
    r("lseek a 12 e scrivo 'Z'", lseek(fd, 12, SEEK_SET) + write(fd, "Z", 1) - 12);
    long n = pread(fd, buf, 32, 0);
    int zeri = 0;
    for (int i = 4; i < 12; i++)
        zeri += buf[i] == 0;
    printf("  %ld byte, %d zeri nei buchi, ultimo '%c'\n", n, zeri, buf[12]);
    close(fd);

    printf("== nomi ==\n");
    r("mkdir sotto", mkdir("sotto", 0700));
    r("rename a.txt -> sotto/b.txt", rename("a.txt", "sotto/b.txt"));
    r("open a.txt (spostato)", open("a.txt", O_RDONLY));
    r("symlink sotto/b.txt -> link", symlink("sotto/b.txt", "link"));
    n = readlink("link", buf, sizeof buf - 1);
    buf[n < 0 ? 0 : n] = 0;
    printf("readlink link: %s (%ld byte)\n", buf, n);
    r("leggo attraverso il link", leggi("link", buf, sizeof buf));
    lstat("link", &st);
    atteso("lstat: e' un link", S_ISLNK(st.st_mode));
    stat("link", &st);
    atteso("stat: segue il link fino al file", S_ISREG(st.st_mode));
    r("link sotto/b.txt -> duro", link("sotto/b.txt", "duro"));
    stat("duro", &st);
    printf("hard link: nlink=%ld\n", (long)st.st_nlink);
    r("symlink rotto", symlink("non/esiste", "rotto"));
    r("open del link rotto", open("rotto", O_RDONLY));
    r("symlink circolare", symlink("giro", "giro"));
    r("open del link circolare", open("giro", O_RDONLY));
    r("open O_NOFOLLOW su un link", open("link", O_RDONLY | O_NOFOLLOW));
    elenca(".");

    printf("== errori ==\n");
    r("rmdir sotto (non vuota)", rmdir("sotto"));
    r("unlink sotto (cartella)", unlink("sotto"));
    r("open sotto in scrittura", open("sotto", O_WRONLY));
    r("open duro/x (non cartella)", open("duro/x", O_RDONLY));
    r("open non/esiste", open("non/esiste", O_RDONLY));
    r("open O_CREAT|O_EXCL esistente", open("duro", O_CREAT | O_EXCL | O_WRONLY, 0644));
    r("rename sotto -> sotto/dentro", rename("sotto", "sotto/dentro"));
    r("close(99)", close(99));
    r("read(99)", read(99, buf, 1));
    r("open O_DIRECTORY su file", open("duro", O_RDONLY | O_DIRECTORY));

    printf("== file descriptor ==\n");
    fd = open("uscita.txt", O_CREAT | O_WRONLY | O_TRUNC, 0644);
    int salvato = dup(1);
    dup2(fd, 1);
    printf("questa riga finisce nel file, non sullo schermo\n");
    fflush(stdout);
    dup2(salvato, 1);
    close(salvato);
    close(fd);
    r("leggo uscita.txt", leggi("uscita.txt", buf, sizeof buf));
    printf("  contenuto: %s", buf);
    fd = open("uscita.txt", O_RDONLY | O_CLOEXEC);
    atteso("O_CLOEXEC -> FD_CLOEXEC", fcntl(fd, F_GETFD) == FD_CLOEXEC);
    int fd2 = fcntl(fd, F_DUPFD, 10);
    atteso("F_DUPFD 10 restituisce 10", fd2 == 10);
    read(fd, buf, 6);
    atteso("dup condivide l'offset", lseek(fd2, 0, SEEK_CUR) == 6);
    close(fd);
    close(fd2);

    printf("== dispositivi ==\n");
    fd = open("/dev/null", O_RDWR);
    r("write su /dev/null", write(fd, "niente", 6));
    r("read da /dev/null", read(fd, buf, 10));
    close(fd);
    fd = open("/dev/zero", O_RDONLY);
    memset(buf, 'x', 16);
    r("read 16 da /dev/zero", read(fd, buf, 16));
    atteso("sono tutti zeri", !memcmp(buf, "\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0", 16));
    close(fd);

    printf("== mmap di un file ==\n");
    fd = open("sotto/b.txt", O_RDONLY);
    char *m = mmap(NULL, 4096, PROT_READ, MAP_PRIVATE, fd, 0);
    atteso("mmap riuscita", m != MAP_FAILED);
    if (m != MAP_FAILED) {
        atteso("contenuto mappato", !memcmp(m, "ciao", 4));
        munmap(m, 4096);
    }
    close(fd);

    printf("== cartella corrente ==\n");
    getcwd(cwd, sizeof cwd);
    printf("getcwd finisce con: %s\n", strrchr(cwd, '/'));
    chdir("sotto");
    chdir("..");
    chdir("..");
    getcwd(cwd, sizeof cwd);
    atteso("torno alla cartella di partenza", !strcmp(cwd, argv[1]));

    printf("== pulizia ==\n");
    const char *via[] = {"prova/sotto/b.txt", "prova/duro", "prova/link", "prova/rotto",
                         "prova/giro", "prova/uscita.txt"};
    for (int i = 0; i < 6; i++)
        if (unlink(via[i]) < 0)
            printf("unlink %s: %s\n", via[i], strerror(errno));
    r("rmdir prova/sotto", rmdir("prova/sotto"));
    r("rmdir prova", rmdir("prova"));
    r("stat prova (rimossa)", stat("prova", &st));

    if (argc > 2) {             /* file gia' esistente (su Frog: nell'initramfs) */
        char grande[2048];
        printf("== modifica di un file esistente ==\n");
        stat(argv[2], &st);
        long prima = st.st_size;
        fd = open(argv[2], O_WRONLY | O_APPEND);
        atteso("apro in O_APPEND", fd >= 0);
        r("aggiungo una riga", write(fd, "riga aggiunta da fstest\n", 24));
        close(fd);
        n = leggi(argv[2], grande, sizeof grande);
        atteso("la dimensione cresce di 24", n == prima + 24);
        atteso("il contenuto vecchio e' intatto", !strncmp(grande, "   _  _", 7));
        atteso("la riga nuova e' in fondo", !strcmp(grande + n - 24, "riga aggiunta da fstest\n"));
    }

    printf("verifiche: %d ok, %d sbagliate\n", ok, falliti);
    return falliti != 0;
}
