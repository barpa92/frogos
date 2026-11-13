// Socket Unix tra processi: stream, messaggi, nomi, file in viaggio.
// Stampa le stesse righe su Linux e su Frog.
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <netinet/in.h>
#include <arpa/inet.h>

static int sendfd(int s, int fd, const char *text) {
    struct iovec iov = { (void *)text, strlen(text) };
    char cbuf[CMSG_SPACE(sizeof(int))];
    struct msghdr m = { 0 }; m.msg_iov = &iov; m.msg_iovlen = 1;
    m.msg_control = cbuf; m.msg_controllen = sizeof cbuf;
    struct cmsghdr *c = CMSG_FIRSTHDR(&m);
    c->cmsg_level = SOL_SOCKET; c->cmsg_type = SCM_RIGHTS; c->cmsg_len = CMSG_LEN(sizeof(int));
    memcpy(CMSG_DATA(c), &fd, sizeof(int));
    return sendmsg(s, &m, 0);
}
static int recvfd(int s, char *text, int max) {
    struct iovec iov = { text, max };
    char cbuf[CMSG_SPACE(sizeof(int))];
    struct msghdr m = { 0 }; m.msg_iov = &iov; m.msg_iovlen = 1;
    m.msg_control = cbuf; m.msg_controllen = sizeof cbuf;
    int n = recvmsg(s, &m, 0), fd = -1;
    if (n >= 0) text[n] = 0;
    struct cmsghdr *c = CMSG_FIRSTHDR(&m);
    if (c && c->cmsg_type == SCM_RIGHTS) memcpy(&fd, CMSG_DATA(c), sizeof(int));
    return fd;
}

int main(void) {
    char buf[256];
    int sv[2];
    signal(SIGPIPE, SIG_IGN);
    setvbuf(stdout, 0, _IONBF, 0);

    // 1. socketpair: un megabyte dal figlio al padre, poi fine dei dati
    socketpair(AF_UNIX, SOCK_STREAM, 0, sv);
    if (fork() == 0) {
        close(sv[0]);
        char blk[5000];
        for (int i = 0; i < 200; i++) { memset(blk, 'a' + i % 26, sizeof blk); write(sv[1], blk, sizeof blk); }
        _exit(0);
    }
    close(sv[1]);
    long tot = 0, sum = 0; int n;
    char big[7000];
    while ((n = read(sv[0], big, sizeof big)) > 0) { tot += n; for (int i = 0; i < n; i++) sum += big[i]; }
    wait(0);
    printf("stream: %ld byte, somma %ld, fine %d\n", tot, sum, n);
    close(sv[0]);

    // 2. server con un nome sul filesystem
    struct sockaddr_un sa = { AF_UNIX, "/tmp/prova.sock" };
    unlink(sa.sun_path);
    int ls = socket(AF_UNIX, SOCK_STREAM, 0);
    printf("bind %d\n", bind(ls, (struct sockaddr *)&sa, sizeof sa));
    struct stat st; stat(sa.sun_path, &st);
    printf("nodo socket: %d\n", S_ISSOCK(st.st_mode));
    int l2 = socket(AF_UNIX, SOCK_STREAM, 0);
    int r = bind(l2, (struct sockaddr *)&sa, sizeof sa);
    printf("secondo bind: %d %s\n", r, errno == EADDRINUSE ? "EADDRINUSE" : "?");
    close(l2);
    int c0 = socket(AF_UNIX, SOCK_STREAM, 0);       // prima di listen: rifiutato
    r = connect(c0, (struct sockaddr *)&sa, sizeof sa);
    printf("connect senza listen: %d %s\n", r, errno == ECONNREFUSED ? "ECONNREFUSED" : "?");
    close(c0);
    listen(ls, 5);
    pid_t p = fork();
    if (p == 0) {
        int c = socket(AF_UNIX, SOCK_STREAM, 0);
        if (connect(c, (struct sockaddr *)&sa, sizeof sa) < 0) { perror("connect"); _exit(1); }
        write(c, "ciao server", 11);
        n = read(c, buf, sizeof buf); buf[n > 0 ? n : 0] = 0;
        printf("cliente riceve: %s\n", buf); fflush(stdout);
        struct ucred uc; socklen_t ul = sizeof uc;
        getsockopt(c, SOL_SOCKET, SO_PEERCRED, &uc, &ul);
        printf("il server e' mio padre: %d\n", uc.pid == getppid()); fflush(stdout);
        _exit(0);
    }
    struct pollfd pf = { ls, POLLIN };
    printf("poll in ascolto: %d\n", poll(&pf, 1, 5000));
    int a = accept(ls, 0, 0);
    n = read(a, buf, sizeof buf); buf[n > 0 ? n : 0] = 0;
    struct ucred uc; socklen_t ul = sizeof uc;
    getsockopt(a, SOL_SOCKET, SO_PEERCRED, &uc, &ul);
    write(a, "ciao cliente", 12);
    waitpid(p, 0, 0);
    printf("server riceve: %s\n", buf);
    printf("il cliente e' mio figlio: %d\n", uc.pid == p);
    n = read(a, buf, sizeof buf);
    printf("dopo la chiusura del cliente: read %d\n", n);
    r = send(a, "x", 1, MSG_NOSIGNAL);
    printf("scrivere a chi ha chiuso: %d %s\n", r, errno == EPIPE ? "EPIPE" : "?");
    close(a); close(ls); unlink(sa.sun_path);
    int c1 = socket(AF_UNIX, SOCK_STREAM, 0);
    r = connect(c1, (struct sockaddr *)&sa, sizeof sa);
    printf("connect a un nome sparito: %d %s\n", r, errno == ENOENT ? "ENOENT" : errno == ECONNREFUSED ? "ECONNREFUSED" : "?");
    close(c1);

    // 3. nome astratto e file in viaggio
    struct sockaddr_un ab = { AF_UNIX, "\0frog-astratto" };
    socklen_t alen = sizeof(sa_family_t) + 14;
    ls = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    printf("bind astratto %d\n", bind(ls, (struct sockaddr *)&ab, alen));
    listen(ls, 1);
    p = fork();
    if (p == 0) {
        int c = socket(AF_UNIX, SOCK_STREAM, 0);
        connect(c, (struct sockaddr *)&ab, alen);
        int pp[2]; pipe(pp);
        sendfd(c, pp[0], "ecco un file");               // il capo di lettura di una pipe
        write(pp[1], "attraverso la pipe", 18);
        close(pp[1]);
        int f = open("/tmp/passato.txt", O_RDWR | O_CREAT | O_TRUNC, 0600);
        write(f, "contenuto del file", 18);
        sendfd(c, f, "e un altro");
        _exit(0);
    }
    a = accept4(ls, 0, 0, SOCK_CLOEXEC);
    int f1 = recvfd(a, buf, sizeof buf - 1);
    printf("messaggio: %s (file %s)\n", buf, f1 >= 0 ? "arrivato" : "ASSENTE");
    char t[64]; n = read(f1, t, sizeof t - 1); t[n > 0 ? n : 0] = 0;
    printf("dal file ricevuto: %s\n", t);
    int f2 = recvfd(a, buf, sizeof buf - 1);
    lseek(f2, 0, SEEK_SET); n = read(f2, t, sizeof t - 1); t[n > 0 ? n : 0] = 0;
    printf("messaggio: %s; dal secondo file: %s\n", buf, t);
    waitpid(p, 0, 0);
    close(a); close(ls); unlink("/tmp/passato.txt");

    // 4. messaggi (SOCK_DGRAM): confini rispettati
    socketpair(AF_UNIX, SOCK_DGRAM, 0, sv);
    write(sv[0], "uno", 3); write(sv[0], "due e mezzo", 11);
    n = read(sv[1], buf, sizeof buf); printf("messaggio di %d", n);
    n = read(sv[1], buf, sizeof buf); printf(", poi di %d\n", n);
    close(sv[0]); close(sv[1]);
    struct sockaddr_un da = { AF_UNIX, "/tmp/dgram.sock" };
    unlink(da.sun_path);
    int d = socket(AF_UNIX, SOCK_DGRAM, 0), e = socket(AF_UNIX, SOCK_DGRAM, 0);
    bind(d, (struct sockaddr *)&da, sizeof da);
    r = sendto(e, "al nome", 7, 0, (struct sockaddr *)&da, sizeof da);
    n = recv(d, buf, sizeof buf, 0); buf[n > 0 ? n : 0] = 0;
    printf("sendto %d, ricevuto: %s\n", r, buf);
    fcntl(d, F_SETFL, O_NONBLOCK);
    r = recv(d, buf, sizeof buf, 0);
    printf("coda vuota: %d %s\n", r, errno == EAGAIN ? "EAGAIN" : "?");
    close(d); close(e); unlink(da.sun_path);

    // 5. non bloccante: l'anello si riempie, poi si svuota
    socketpair(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK, 0, sv);
    tot = 0;
    while ((n = write(sv[0], big, sizeof big)) > 0) tot += n;
    printf("anello pieno: %s, scritti piu' di 16 KiB: %d\n", errno == EAGAIN ? "EAGAIN" : "?", tot > 16384);
    struct pollfd pw = { sv[0], POLLOUT };
    printf("poll scrittura con l'anello pieno: %d\n", poll(&pw, 1, 0));
    long got = 0;
    while ((n = read(sv[1], big, sizeof big)) > 0) got += n;
    printf("riletti tutti: %d, poll scrittura: %d\n", got == tot, poll(&pw, 1, 0));

    // 6. piu' messaggi in una chiamata (sendmmsg/recvmmsg), come il resolver di glibc
    for (int fam = 0; fam < 2; fam++) {
        int x, y;
        if (fam == 0) {
            socketpair(AF_UNIX, SOCK_DGRAM, 0, sv); x = sv[0]; y = sv[1];
        } else {
            struct sockaddr_in ia = { AF_INET, 0, { htonl(INADDR_LOOPBACK) } };
            socklen_t il = sizeof ia;
            y = socket(AF_INET, SOCK_DGRAM, 0);
            bind(y, (struct sockaddr *)&ia, sizeof ia);
            getsockname(y, (struct sockaddr *)&ia, &il);
            x = socket(AF_INET, SOCK_DGRAM, 0);
            connect(x, (struct sockaddr *)&ia, sizeof ia);
        }
        struct iovec io[3] = { { "domanda A", 9 }, { "domanda AAAA", 12 }, { "terza", 5 } };
        struct mmsghdr mm[3] = { 0 };
        for (int i = 0; i < 3; i++) { mm[i].msg_hdr.msg_iov = &io[i]; mm[i].msg_hdr.msg_iovlen = 1; }
        r = sendmmsg(x, mm, 2, MSG_NOSIGNAL);
        printf("%s sendmmsg %d: lunghezze %u %u\n", fam ? "udp" : "unix", r, mm[0].msg_len, mm[1].msg_len);
        char rb[3][32];
        struct iovec ri[3];
        struct mmsghdr rm[3] = { 0 };
        for (int i = 0; i < 3; i++) {
            ri[i].iov_base = rb[i]; ri[i].iov_len = sizeof rb[i];
            rm[i].msg_hdr.msg_iov = &ri[i]; rm[i].msg_hdr.msg_iovlen = 1;
        }
        r = recvmmsg(y, rm, 3, MSG_WAITFORONE, 0);
        printf("recvmmsg %d: %.*s / %.*s\n", r, (int)rm[0].msg_len, rb[0], (int)rm[1].msg_len, rb[1]);
        r = sendmmsg(x, mm, 0, 0);
        printf("sendmmsg di nessun messaggio: %d\n", r);
        close(x); close(y);
    }
    puts("UNIX OK");
    return 0;
}
