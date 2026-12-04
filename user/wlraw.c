// Un programma Wayland senza libwayland: parla il protocollo a mano sul
// socket, come farebbe un programma scritto in assembly. Apre una finestra
// con un gradiente, stampa gli eventi che riceve (tasti, puntatore), si
// chiude col bottone della cornice o col tasto Esc.
//   wlraw [titolo] [larghezza altezza [opzioni]]
// opzioni (lettere): a = animata (frame callback), f = misura fissa
// (set_min_size = set_max_size), d = apre anche un dialogo ("Dialogo",
// xdg_toplevel.set_parent), m = si riduce a icona da se' (set_minimized)
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <unistd.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/mman.h>
#include <sys/syscall.h>

static int fd;
static uint32_t out[1024]; static int outn;

static void put(uint32_t v) { out[outn++] = v; }
static void puts_(const char *s) {
    int n = strlen(s) + 1; put(n);
    memset(&out[outn], 0, (n + 3) & ~3); memcpy(&out[outn], s, n); outn += (n + 3) / 4;
}
static int msg_start;
static void req(uint32_t obj, int op) { msg_start = outn; put(obj); put(op); }
static void end(void) { out[msg_start + 1] |= (uint32_t)((outn - msg_start) * 4) << 16; }
static void flush_fd(int pass) {
    struct iovec iov = { out, outn * 4 };
    char cbuf[CMSG_SPACE(sizeof(int))];
    struct msghdr m = { 0 }; m.msg_iov = &iov; m.msg_iovlen = 1;
    if (pass >= 0) {
        m.msg_control = cbuf; m.msg_controllen = sizeof cbuf;
        struct cmsghdr *c = CMSG_FIRSTHDR(&m);
        c->cmsg_level = SOL_SOCKET; c->cmsg_type = SCM_RIGHTS; c->cmsg_len = CMSG_LEN(sizeof(int));
        memcpy(CMSG_DATA(c), &pass, sizeof(int));
    }
    if (sendmsg(fd, &m, 0) < 0) { perror("sendmsg"); exit(1); }
    outn = 0;
}
static void flush(void) { flush_fd(-1); }

enum { DISPLAY = 1, REGISTRY, COMPOSITOR, SHM, WM, SEAT, POOL, BUFFER, SURFACE, XDG, TOP, POINTER, KEYBOARD, CB,
       SURFACE2, XDG2, TOP2 };
static int W = 320, H = 200;
static uint32_t *pix;
static int configured, configured2, running = 1, frames;

static void draw(int t) {
    for (int y = 0; y < H; y++)
        for (int x = 0; x < W; x++)
            pix[y * W + x] = 0xFF000000 | ((x * 255 / W) << 16) | ((y * 255 / H) << 8) | ((t * 8) & 255);
    for (int y = 0; y < 16; y++)                 // riquadri agli angoli: per i test
        for (int x = 0; x < 16; x++) {
            pix[y * W + x] = 0xFFFF0000;
            pix[(H - 1 - y) * W + (W - 1 - x)] = 0xFF0000FF;
        }
}

static uint32_t names[8];
static void handle(uint32_t obj, int op, uint32_t *a, int len) {
    if (obj == REGISTRY && op == 0) {
        const char *iface = (const char *)&a[2];
        int k = !strcmp(iface, "wl_compositor") ? COMPOSITOR : !strcmp(iface, "wl_shm") ? SHM :
                !strcmp(iface, "xdg_wm_base") ? WM : !strcmp(iface, "wl_seat") ? SEAT : 0;
        if (k) names[k] = a[0];
    } else if (obj == DISPLAY && op == 0) {
        printf("errore del compositore: oggetto %u codice %u: %s\n", a[0], a[1], (char *)&a[3]);
        exit(1);
    } else if (obj == XDG && op == 0) {
        req(XDG, 4); put(a[0]); end();           // ack_configure
        configured = 1;
    } else if (obj == XDG2 && op == 0) {
        req(XDG2, 4); put(a[0]); end();
        configured2 = 1;
    } else if (obj == TOP2 && op == 1) {
        printf("chiusura del dialogo richiesta\n"); running = 0;
    } else if (obj == TOP && op == 1) {
        printf("chiusura richiesta\n"); running = 0;
    } else if (obj == WM && op == 0) {
        req(WM, 3); put(a[0]); end();            // pong
    } else if (obj == POINTER && op == 0) printf("puntatore: entra %d,%d\n", (int)a[2] >> 8, (int)a[3] >> 8);
    else if (obj == POINTER && op == 1) printf("puntatore: esce\n");
    else if (obj == POINTER && op == 3) printf("puntatore: tasto %u %s\n", a[2], a[3] ? "giu'" : "su");
    else if (obj == KEYBOARD && op == 0) printf("tastiera: mappa di %u byte\n", a[1]);
    else if (obj == KEYBOARD && op == 1) printf("tastiera: entra\n");
    else if (obj == KEYBOARD && op == 2) printf("tastiera: esce\n");
    else if (obj == KEYBOARD && op == 3) {
        printf("tastiera: tasto %u %s\n", a[2], a[3] ? "giu'" : "su");
        if (a[2] == 1 && a[3]) running = 0;      // Esc
    } else if (obj == KEYBOARD && op == 4) printf("tastiera: modificatori %u blocchi %u\n", a[1], a[3]);
    else if (obj == CB && op == 0) {             // quadro mostrato: il prossimo
        frames++;
        draw(frames);
        req(SURFACE, 3); put(CB); end();
        req(SURFACE, 2); put(0); put(0); put(W); put(H); end();
        req(SURFACE, 6); end();
    }
    fflush(stdout);
}

static void pump(void) {
    static uint32_t in[2048]; static int have;
    if (outn) flush();
    int n = read(fd, (char *)in + have, sizeof in - have);
    if (n <= 0) { printf("connessione chiusa\n"); exit(1); }
    have += n;
    int p = 0;
    while (have - p >= 8) {
        int len = in[p / 4 + 1] >> 16;
        if (have - p < len) break;
        handle(in[p / 4], in[p / 4 + 1] & 0xFFFF, &in[p / 4 + 2], len - 8);
        p += len;
    }
    memmove(in, (char *)in + p, have - p); have -= p;
}

int main(int argc, char **argv) {
    const char *title = argc > 1 ? argv[1] : "wlraw";
    if (argc > 3) { W = atoi(argv[2]); H = atoi(argv[3]); }
    const char *opt = argc > 4 ? argv[4] : "";
    int animate = strchr(opt, 'a') != 0, fixed = strchr(opt, 'f') != 0;
    int dialog = strchr(opt, 'd') != 0, minimize = strchr(opt, 'm') != 0;
    const char *dir = getenv("XDG_RUNTIME_DIR"); if (!dir) dir = "/tmp";
    struct sockaddr_un sa = { AF_UNIX };
    snprintf(sa.sun_path, sizeof sa.sun_path, "%s/wayland-0", dir);
    fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0 || connect(fd, (struct sockaddr *)&sa, sizeof sa) < 0) { perror("connect"); return 1; }

    req(DISPLAY, 1); put(REGISTRY); end();               // get_registry
    req(DISPLAY, 0); put(CB); end(); flush();            // sync
    for (int done = 0; !done; ) {                        // fino alla risposta al sync
        static uint32_t in[1024]; int n = read(fd, in, sizeof in), p = 0;
        if (n <= 0) return 1;
        while (p < n) {
            int len = in[p / 4 + 1] >> 16;
            if (in[p / 4] == CB) done = 1; else handle(in[p / 4], in[p / 4 + 1] & 0xFFFF, &in[p / 4 + 2], len - 8);
            p += len;
        }
    }
    if (!names[COMPOSITOR] || !names[SHM] || !names[WM]) { printf("mancano interfacce\n"); return 1; }
#define BIND(k, iface, ver) req(REGISTRY, 0); put(names[k]); puts_(iface); put(ver); put(k); end()
    BIND(COMPOSITOR, "wl_compositor", 4); BIND(SHM, "wl_shm", 1); BIND(WM, "xdg_wm_base", 1);
    if (names[SEAT]) { BIND(SEAT, "wl_seat", 5); }

    int size = W * H * 4;
    int mfd = syscall(SYS_memfd_create, "wlraw", 0);
    if (mfd < 0 || ftruncate(mfd, size) < 0) { perror("memfd"); return 1; }
    pix = mmap(0, size, PROT_READ | PROT_WRITE, MAP_SHARED, mfd, 0);
    if (pix == MAP_FAILED) { perror("mmap"); return 1; }
    draw(0);

    req(SHM, 0); put(POOL); put(size); end(); flush_fd(mfd);         // create_pool (col file)
    req(POOL, 0); put(BUFFER); put(0); put(W); put(H); put(W * 4); put(1); end();
    req(COMPOSITOR, 0); put(SURFACE); end();
    req(WM, 2); put(XDG); put(SURFACE); end();
    req(XDG, 1); put(TOP); end();
    req(TOP, 2); puts_(title); end();
    if (fixed) {                                         // set_max_size, set_min_size
        req(TOP, 7); put(W); put(H); end();
        req(TOP, 8); put(W); put(H); end();
    }
    if (dialog) {
        req(COMPOSITOR, 0); put(SURFACE2); end();
        req(WM, 2); put(XDG2); put(SURFACE2); end();
        req(XDG2, 1); put(TOP2); end();
        req(TOP2, 2); puts_("Dialogo"); end();
        req(TOP2, 1); put(TOP); end();                   // set_parent
        req(SURFACE2, 6); end();
    }
    if (names[SEAT]) { req(SEAT, 0); put(POINTER); end(); req(SEAT, 1); put(KEYBOARD); end(); }
    req(SURFACE, 6); end();                              // commit senza buffer: chiede configure
    while (!configured || (dialog && !configured2)) pump();
    req(SURFACE, 1); put(BUFFER); put(0); put(0); end();
    req(SURFACE, 2); put(0); put(0); put(W); put(H); end();
    if (animate) { req(SURFACE, 3); put(CB); end(); }
    req(SURFACE, 6); end();
    if (dialog) {
        req(SURFACE2, 1); put(BUFFER); put(0); put(0); end();
        req(SURFACE2, 2); put(0); put(0); put(W); put(H); end();
        req(SURFACE2, 6); end();
    }
    if (minimize) { req(TOP, 13); end(); }               // set_minimized
    flush();
    printf("finestra aperta: %s %dx%d\n", title, W, H); fflush(stdout);
    while (running) pump();
    printf("fine (%d quadri)\n", frames);
    return 0;
}
