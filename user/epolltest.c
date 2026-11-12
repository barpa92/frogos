// epoll ed eventfd: stesse righe su Linux e su Frog.
#define _GNU_SOURCE
#include <stdio.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <stdint.h>
#include <sys/epoll.h>
#include <sys/eventfd.h>
#include <sys/wait.h>

int main(void) {
    setvbuf(stdout, 0, _IONBF, 0);
    int ep = epoll_create1(EPOLL_CLOEXEC), p[2], q[2];
    pipe(p); pipe(q);
    int ev = eventfd(0, EFD_NONBLOCK);
    struct epoll_event e = { EPOLLIN, { .u32 = 1 } }, got[8];
    printf("add %d", epoll_ctl(ep, EPOLL_CTL_ADD, p[0], &e));
    e.data.u32 = 2; printf(" %d", epoll_ctl(ep, EPOLL_CTL_ADD, q[0], &e));
    e.data.u32 = 3; printf(" %d", epoll_ctl(ep, EPOLL_CTL_ADD, ev, &e));
    int r = epoll_ctl(ep, EPOLL_CTL_ADD, ev, &e);
    printf(", doppio: %d %s\n", r, errno == EEXIST ? "EEXIST" : "?");
    printf("niente pronto: %d\n", epoll_wait(ep, got, 8, 0));
    write(q[1], "x", 1);
    uint64_t one = 5; write(ev, &one, 8);
    int n = epoll_wait(ep, got, 8, 1000);
    printf("pronti %d:", n);
    for (int i = 0; i < n; i++) printf(" %u", got[i].data.u32);
    uint64_t v = 0; read(ev, &v, 8);
    r = read(ev, &v, 8);
    printf("\neventfd valeva %llu, poi %d %s\n", (unsigned long long)v, r, errno == EAGAIN ? "EAGAIN" : "?");
    if (fork() == 0) { usleep(200000); write(p[1], "y", 1); _exit(0); }   // sveglia chi aspetta
    char c; read(q[0], &c, 1);
    n = epoll_wait(ep, got, 8, 3000);
    printf("svegliato dal figlio: %d (%u)\n", n, n > 0 ? got[0].data.u32 : 0);
    wait(0);
    epoll_ctl(ep, EPOLL_CTL_DEL, p[0], 0);
    printf("dopo DEL: %d\n", epoll_wait(ep, got, 8, 0));
    e.events = EPOLLIN | EPOLLET; e.data.u32 = 9; epoll_ctl(ep, EPOLL_CTL_ADD, p[0], &e);
    printf("EPOLLET: %d poi %d\n", epoll_wait(ep, got, 8, 0), epoll_wait(ep, got, 8, 0));
    close(p[0]);                                        // un fd chiuso sparisce da solo
    printf("dopo close: %d\n", epoll_wait(ep, got, 8, 100));
    puts("EPOLL OK");
    return 0;
}
