// Programmi Wayland scorretti: il compositore sta nel kernel, quindi niente di
// cio' che arriva dal socket deve poterlo mettere in difficolta'. Ogni prova
// apre una connessione sua, manda qualcosa di sbagliato e controlla di essere
// stata scollegata (o servita) con garbo.
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <poll.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/mman.h>
#include <sys/syscall.h>

static int conn(void) {
    struct sockaddr_un sa = { AF_UNIX, "/tmp/wayland-0" };
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0 || connect(fd, (struct sockaddr *)&sa, sizeof sa) < 0) { perror("connect"); exit(2); }
    return fd;
}
static int sendfd(int fd, void *buf, int len, int pass) {
    struct iovec iov = { buf, len };
    char cbuf[CMSG_SPACE(sizeof(int))];
    struct msghdr m = { 0 }; m.msg_iov = &iov; m.msg_iovlen = 1;
    if (pass >= 0) {
        m.msg_control = cbuf; m.msg_controllen = sizeof cbuf;
        struct cmsghdr *c = CMSG_FIRSTHDR(&m);
        c->cmsg_level = SOL_SOCKET; c->cmsg_type = SCM_RIGHTS; c->cmsg_len = CMSG_LEN(sizeof(int));
        memcpy(CMSG_DATA(c), &pass, sizeof(int));
    }
    return sendmsg(fd, &m, MSG_NOSIGNAL);
}
// legge finche' la connessione non si chiude: 1 = e' arrivato wl_display.error
static int drained_error(int fd) {
    uint32_t in[4096]; int n, err = 0, have = 0;
    struct pollfd p = { fd, POLLIN };
    while (poll(&p, 1, 2000) > 0 && (n = read(fd, (char *)in + have, sizeof in - have)) > 0) {
        have += n; int q = 0;
        while (have - q >= 8) {
            int len = in[q / 4 + 1] >> 16;
            if (len < 8 || have - q < len) break;
            if (in[q / 4] == 1 && (in[q / 4 + 1] & 0xFFFF) == 0) err = 1;
            q += len;
        }
        memmove(in, (char *)in + q, have - q); have -= q;
    }
    return err;
}
#define M(obj, op, words) (obj), ((uint32_t)(8 + 4 * (words)) << 16 | (op))
// l'inizio di ogni sessione: registro (2), wl_compositor (3), wl_shm (4), xdg_wm_base (5)
static const uint32_t hello[] = {
    M(1, 1, 1), 2,
    M(2, 0, 8), 1, 14, 0x635f6c77, 0x6f706d6f, 0x6f746973, 0x00000072, 4, 3,   // "wl_compositor"
    M(2, 0, 6), 2, 7, 0x735f6c77, 0x00006d68, 1, 4,                             // "wl_shm"
    M(2, 0, 7), 3, 12, 0x5f676478, 0x625f6d77, 0x00657361, 1, 5,                // "xdg_wm_base"
};
static int session(void) { int fd = conn(); sendfd(fd, (void *)hello, sizeof hello, -1); return fd; }
static int memfd(int size) {
    int m = syscall(SYS_memfd_create, "x", 0);
    ftruncate(m, size); return m;
}

static int t_short(void)   { int fd = conn(); uint32_t m[] = { 1, 4 << 16 }; sendfd(fd, m, 8, -1); return drained_error(fd); }
static int t_noobj(void)   { int fd = conn(); uint32_t m[] = { M(77, 0, 1), 5 }; sendfd(fd, m, 12, -1); return drained_error(fd); }
static int t_hugeid(void)  { int fd = conn(); uint32_t m[] = { M(1, 1, 1), 0x7FFFFFFF }; sendfd(fd, m, 12, -1); return drained_error(fd); }
static int t_dupid(void)   { int fd = conn(); uint32_t m[] = { M(1, 1, 1), 2, M(1, 1, 1), 2 }; sendfd(fd, m, 24, -1); return drained_error(fd); }
static int t_string(void)  { int fd = conn(); uint32_t m[] = { M(1, 1, 1), 2, M(2, 0, 4), 1, 0xFFFFFF00, 4, 3 }; sendfd(fd, m, 36, -1); return drained_error(fd); }
static int t_garbage(void) {
    int fd = conn(); uint32_t m[512]; srand(7);
    for (int i = 0; i < 512; i++) m[i] = rand();
    sendfd(fd, m, sizeof m, -1); drained_error(fd); return 1;      // basta sopravvivere
}
static int t_nofd(void)    { int fd = session(); uint32_t m[] = { M(4, 0, 2), 6, 4096 }; sendfd(fd, m, 16, -1); return drained_error(fd); }
static int t_badfd(void)   {
    int fd = session(), p[2]; pipe(p);
    uint32_t m[] = { M(4, 0, 2), 6, 4096 }; sendfd(fd, m, 16, p[0]); return drained_error(fd);
}
static int t_stride(void)  {
    int fd = session(), mf = memfd(4096);
    uint32_t m[] = { M(4, 0, 2), 6, 4096, M(6, 0, 6), 7, 0, 64, 64, 256, 1 };   // 64x64 in 4096 byte
    sendfd(fd, m, sizeof m, mf); return drained_error(fd);
}
static int t_attach(void)  {
    int fd = session();
    uint32_t m[] = { M(3, 0, 1), 8, M(5, 2, 2), 9, 8, M(9, 1, 1), 10, M(8, 1, 3), 55, 0, 0, M(8, 6, 0) };
    sendfd(fd, m, sizeof m, -1); return drained_error(fd);
}
// una finestra vera, poi il file dei pixel viene accorciato a zero sotto il naso del compositore
static int t_truncate(void) {
    int fd = session(), mf = memfd(64 * 64 * 4);
    uint32_t m[] = { M(4, 0, 2), 6, 64 * 64 * 4, M(6, 0, 6), 7, 0, 64, 64, 256, 1,
        M(3, 0, 1), 8, M(5, 2, 2), 9, 8, M(9, 1, 1), 10, M(8, 1, 3), 7, 0, 0, M(8, 6, 0) };
    sendfd(fd, m, sizeof m, mf);
    usleep(100000);
    ftruncate(mf, 0);
    usleep(100000);                         // il compositore ridisegna: non deve leggere pagine sparite
    uint32_t s[] = { M(1, 0, 1), 20 };      // ed e' ancora li' a rispondere
    sendfd(fd, s, 12, -1);
    uint32_t in[256]; struct pollfd p = { fd, POLLIN };
    int ok = poll(&p, 1, 2000) > 0 && read(fd, in, sizeof in) > 0;
    close(fd);                              // chiusura brusca, con la finestra aperta
    return ok;
}
static int t_flood(void) {                  // migliaia di richieste senza mai leggere le risposte
    int fd = conn(); uint32_t m[300]; int r = 0;
    for (int i = 0; i < 100; i++) { m[i * 3] = 1; m[i * 3 + 1] = 12 << 16; m[i * 3 + 2] = 100 + i; }
    for (int i = 0; i < 200 && r >= 0; i++) r = sendfd(fd, m, sizeof m, -1);
    return r < 0 && errno == EPIPE;
}
static int t_refused(void) {
    struct sockaddr_un sa = { AF_UNIX, "/tmp/altro-socket" };
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    return connect(fd, (struct sockaddr *)&sa, sizeof sa) < 0 && errno == ECONNREFUSED;
}

int main(void) {
    struct { const char *name; int (*f)(void); } t[] = {
        {"messaggio troppo corto", t_short}, {"oggetto inesistente", t_noobj}, {"id enorme", t_hugeid},
        {"id doppio", t_dupid}, {"stringa fuori dal messaggio", t_string}, {"byte a caso", t_garbage},
        {"pool senza file", t_nofd}, {"pool con una pipe", t_badfd}, {"buffer fuori dal pool", t_stride},
        {"attach di un buffer inesistente", t_attach}, {"file accorciato sotto la finestra", t_truncate},
        {"alluvione senza leggere", t_flood}, {"altro socket Unix", t_refused},
    };
    int bad = 0;
    for (unsigned i = 0; i < sizeof t / sizeof *t; i++) {
        int ok = t[i].f();
        printf("%-36s %s\n", t[i].name, ok ? "ok" : "FALLITO");
        bad += !ok;
    }
    puts(bad ? "WLBAD FALLITO" : "WLBAD OK");
    return bad;
}
