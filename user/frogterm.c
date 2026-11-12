// frogterm: l'emulatore di terminale di Frog. Un programma Wayland senza
// librerie (protocollo parlato a mano), una shell dentro un pseudo-terminale.
//   - font e layout della tastiera sono quelli del kernel (/proc/font,
//     /proc/keymap): niente tabelle doppie, pochi KiB di programma
//   - un solo buffer condiviso col compositore, ridisegnate solo le righe
//     cambiate, al ritmo dei frame callback
//   - sequenze ANSI/VT100 quanto basta a shell, vi, less, top: colori,
//     movimenti, cancellazioni, zona di scorrimento, schermo alternativo,
//     titolo della finestra
//   frogterm [-e programma argomenti...]
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <time.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <sys/wait.h>

// ---------------------------------------------------------------- Wayland a mano
static int wl;
static uint32_t out[2048]; static int outn, msg0;
static void put(uint32_t v) { out[outn++] = v; }
static void puts_(const char *s) {
    int n = strlen(s) + 1; put(n);
    memset(&out[outn], 0, (n + 3) & ~3); memcpy(&out[outn], s, n); outn += (n + 3) / 4;
}
static void req(uint32_t obj, int op) { msg0 = outn; put(obj); put(op); }
static void end(void) { out[msg0 + 1] |= (uint32_t)((outn - msg0) * 4) << 16; }
static void flush_fd(int pass) {
    if (!outn) return;
    struct iovec iov = { out, outn * 4 };
    char cbuf[CMSG_SPACE(sizeof(int))];
    struct msghdr m = { 0 }; m.msg_iov = &iov; m.msg_iovlen = 1;
    if (pass >= 0) {
        m.msg_control = cbuf; m.msg_controllen = sizeof cbuf;
        struct cmsghdr *c = CMSG_FIRSTHDR(&m);
        c->cmsg_level = SOL_SOCKET; c->cmsg_type = SCM_RIGHTS; c->cmsg_len = CMSG_LEN(sizeof(int));
        memcpy(CMSG_DATA(c), &pass, sizeof(int));
    }
    if (sendmsg(wl, &m, MSG_NOSIGNAL) < 0) exit(1);
    outn = 0;
}
static void flush(void) { flush_fd(-1); }
enum { DISPLAY = 1, REGISTRY, COMPOSITOR, SHM, WM, SEAT, SURFACE, XDG, TOP, POINTER, KEYBOARD, SYNC, FRAME,
       POOL0 = 20 };                    // pool e buffer: una coppia nuova a ogni cambio di dimensione
static uint32_t names[8], pool_id = POOL0;

// ---------------------------------------------------------------- lo schermo di testo
#define CW 8
#define CH 16
typedef struct { uint8_t ch, fg, bg, pad; } Cell;
static int cols = 80, rows = 25, cx, cy, top, bot, sx, sy;
static Cell *grid, *alt_grid;
static uint8_t *dirty;
static uint8_t fg = 7, bg = 0, bold, reverse, cursor_on = 1, wrap_next, in_alt;
static uint32_t *pix; static int pix_fd = -1, pix_size, buffer_id;
static uint8_t font[4096];
static const uint32_t pal[16] = { 0x000000, 0xAA0000, 0x00AA00, 0xAA5500, 0x0000AA, 0xAA00AA, 0x00AAAA, 0xAAAAAA,
                                  0x555555, 0xFF5555, 0x55FF55, 0xFFFF55, 0x5555FF, 0xFF55FF, 0x55FFFF, 0xFFFFFF };
static int configured, waiting, any_dirty = 1, running = 1, focused = 1;
static int pty = -1; static pid_t child;

static Cell blank(void) { Cell c = { ' ', fg, bg, 0 }; return c; }
static void mark(int y) { if (y >= 0 && y < rows) { dirty[y] = 1; any_dirty = 1; } }
static void clear_cells(int y, int x0, int x1) {
    for (int x = x0; x < x1 && x < cols; x++) grid[y * cols + x] = blank();
    mark(y);
}
static void scroll_up(int a, int b, int n) {           // righe a..b (comprese) salgono di n
    if (n > b - a + 1) n = b - a + 1;
    memmove(&grid[a * cols], &grid[(a + n) * cols], (b - a + 1 - n) * cols * sizeof(Cell));
    for (int y = b - n + 1; y <= b; y++) clear_cells(y, 0, cols);
    for (int y = a; y <= b; y++) mark(y);
}
static void scroll_down(int a, int b, int n) {
    if (n > b - a + 1) n = b - a + 1;
    memmove(&grid[(a + n) * cols], &grid[a * cols], (b - a + 1 - n) * cols * sizeof(Cell));
    for (int y = a; y < a + n; y++) clear_cells(y, 0, cols);
    for (int y = a; y <= b; y++) mark(y);
}
static void newline(void) { if (cy == bot) scroll_up(top, bot, 1); else if (cy < rows - 1) { mark(cy); cy++; mark(cy); } }

// Unicode -> carattere del font (CP437), per i simboli piu' comuni
static const uint16_t umap[][2] = { {0xE0,0x85},{0xE8,0x8A},{0xE9,0x82},{0xEC,0x8D},{0xF2,0x95},{0xF9,0x97},{0xE7,0x87},
 {0xC7,0x80},{0xC9,0x90},{0xFC,0x81},{0xF6,0x94},{0xE4,0x84},{0xC4,0x8E},{0xD6,0x99},{0xDC,0x9A},{0xF1,0xA4},{0xD1,0xA5},
 {0xDF,0xE1},{0xB0,0xF8},{0xA3,0x9C},{0xA7,0x15},{0xAC,0xAA},{0xBD,0xAB},{0xBC,0xAC},{0xB2,0xFD},{0xB5,0xE6},{0xB1,0xF1},
 {0xB7,0xFA},{0xAB,0xAE},{0xBB,0xAF},{0xA1,0xAD},{0xBF,0xA8},{0x20AC,0xEE},{0xE2,0x83},{0xEA,0x88},{0xEE,0x8C},{0xF4,0x93},
 {0xFB,0x96},{0xE1,0xA0},{0xED,0xA1},{0xF3,0xA2},{0xFA,0xA3},{0x2500,0xC4},{0x2502,0xB3},{0x250C,0xDA},{0x2510,0xBF},
 {0x2514,0xC0},{0x2518,0xD9},{0x251C,0xC3},{0x2524,0xB4},{0x252C,0xC2},{0x2534,0xC1},{0x253C,0xC5},{0x2588,0xDB},
 {0x2591,0xB0},{0x2592,0xB1},{0x2593,0xB2},{0x2550,0xCD},{0x2551,0xBA},{0x2022,0x07},{0xA0,0x20},{0x2018,0x27},
 {0x2019,0x27},{0x201C,0x22},{0x201D,0x22},{0x2013,0x2D},{0x2014,0x2D},{0x2192,0x1A},{0x2190,0x1B},{0x2191,0x18},{0x2193,0x19} };
static void put_glyph(uint32_t cp) {
    uint8_t ch = '?';
    if (cp < 0x80) ch = cp;
    else for (unsigned i = 0; i < sizeof umap / sizeof *umap; i++) if (umap[i][0] == cp) { ch = umap[i][1]; break; }
    if (wrap_next) { cx = 0; newline(); wrap_next = 0; }
    Cell c = { ch, bold && fg < 8 ? fg + 8 : fg, bg, 0 };
    if (reverse) { uint8_t t = c.fg; c.fg = c.bg; c.bg = t; }
    grid[cy * cols + cx] = c; mark(cy);
    if (cx == cols - 1) wrap_next = 1; else cx++;
}

// ---------------------------------------------------------------- sequenze di escape
static int est, par[16], npar, priv; static char osc[128]; static int oscn;
static uint32_t ucp; static int uleft;
static void set_title(const char *t) { req(TOP, 2); puts_(t); end(); }
static void sgr(void) {
    for (int i = 0; i < npar; i++) {
        int p = par[i];
        if (p == 0) { fg = 7; bg = 0; bold = reverse = 0; }
        else if (p == 1) bold = 1; else if (p == 22) bold = 0;
        else if (p == 7) reverse = 1; else if (p == 27) reverse = 0;
        else if (p >= 30 && p <= 37) fg = p - 30; else if (p == 39) fg = 7;
        else if (p >= 40 && p <= 47) bg = p - 40; else if (p == 49) bg = 0;
        else if (p >= 90 && p <= 97) fg = p - 90 + 8; else if (p >= 100 && p <= 107) bg = p - 100 + 8;
        else if ((p == 38 || p == 48) && i + 2 < npar && par[i + 1] == 5) {      // 256 colori: i primi 16
            int c = par[i + 2] & 255; if (c > 15) c = c >= 232 ? (c > 243 ? 7 : 8) : 7;
            if (p == 38) fg = c; else bg = c;
            i += 2;
        } else if ((p == 38 || p == 48) && i + 4 < npar && par[i + 1] == 2) i += 4;
    }
}
static void alt_screen(int on) {
    if (on == in_alt) return;
    Cell *t = grid; grid = alt_grid; alt_grid = t; in_alt = on;
    if (on) { for (int y = 0; y < rows; y++) clear_cells(y, 0, cols); sx = cx; sy = cy; cx = cy = 0; }
    else { cx = sx; cy = sy; }
    for (int y = 0; y < rows; y++) mark(y);
}
static void csi(char f) {
    int a = par[0], b = par[1], n = a ? a : 1;
    wrap_next = 0; mark(cy);
    if (priv) {
        if (f == 'h' || f == 'l') for (int i = 0; i < npar; i++) {
            if (par[i] == 25) cursor_on = f == 'h';
            if (par[i] == 1049 || par[i] == 47 || par[i] == 1047) alt_screen(f == 'h');
        }
        mark(cy); return;
    }
    switch (f) {
    case 'A': cy -= n; if (cy < 0) cy = 0; break;
    case 'B': case 'e': cy += n; if (cy >= rows) cy = rows - 1; break;
    case 'C': case 'a': cx += n; if (cx >= cols) cx = cols - 1; break;
    case 'D': cx -= n; if (cx < 0) cx = 0; break;
    case 'G': case '`': cx = n - 1; if (cx >= cols) cx = cols - 1; break;
    case 'd': cy = n - 1; if (cy >= rows) cy = rows - 1; break;
    case 'H': case 'f': cy = (a ? a : 1) - 1; cx = (b ? b : 1) - 1;
        if (cy >= rows) cy = rows - 1; if (cx >= cols) cx = cols - 1; break;
    case 'J':
        if (a == 0) { clear_cells(cy, cx, cols); for (int y = cy + 1; y < rows; y++) clear_cells(y, 0, cols); }
        else if (a == 1) { clear_cells(cy, 0, cx + 1); for (int y = 0; y < cy; y++) clear_cells(y, 0, cols); }
        else for (int y = 0; y < rows; y++) clear_cells(y, 0, cols);
        break;
    case 'K': if (a == 0) clear_cells(cy, cx, cols); else if (a == 1) clear_cells(cy, 0, cx + 1); else clear_cells(cy, 0, cols); break;
    case 'L': if (cy >= top && cy <= bot) scroll_down(cy, bot, n); break;
    case 'M': if (cy >= top && cy <= bot) scroll_up(cy, bot, n); break;
    case 'S': scroll_up(top, bot, n); break;
    case 'T': scroll_down(top, bot, n); break;
    case '@': if (n > cols - cx) n = cols - cx;
        memmove(&grid[cy * cols + cx + n], &grid[cy * cols + cx], (cols - cx - n) * sizeof(Cell)); clear_cells(cy, cx, cx + n); break;
    case 'P': if (n > cols - cx) n = cols - cx;
        memmove(&grid[cy * cols + cx], &grid[cy * cols + cx + n], (cols - cx - n) * sizeof(Cell)); clear_cells(cy, cols - n, cols); break;
    case 'X': clear_cells(cy, cx, cx + n); break;
    case 'm': if (!npar) { npar = 1; par[0] = 0; } sgr(); break;
    case 'r': top = (a ? a : 1) - 1; bot = (b ? b : rows) - 1;
        if (top < 0 || bot >= rows || top >= bot) { top = 0; bot = rows - 1; } cx = cy = 0; break;
    case 's': sx = cx; sy = cy; break;
    case 'u': cx = sx; cy = sy; break;
    case 'n': if (a == 6) { char r[32]; int k = snprintf(r, sizeof r, "\033[%d;%dR", cy + 1, cx + 1); write(pty, r, k); } break;
    case 'c': write(pty, "\033[?6c", 5); break;
    }
    mark(cy);
}
static void feed(const uint8_t *s, int n) {
    for (int i = 0; i < n; i++) {
        uint8_t c = s[i];
        if (est == 0) {
            if (uleft) {                                    // dentro un carattere UTF-8
                if ((c & 0xC0) == 0x80) { ucp = ucp << 6 | (c & 0x3F); if (!--uleft) put_glyph(ucp); continue; }
                uleft = 0;
            }
            if (c >= 0xF0) { ucp = c & 7; uleft = 3; }
            else if (c >= 0xE0) { ucp = c & 15; uleft = 2; }
            else if (c >= 0xC0) { ucp = c & 31; uleft = 1; }
            else if (c >= 0x80) put_glyph('?');
            else if (c >= 32) put_glyph(c);
            else if (c == 27) est = 1;
            else if (c == '\n' || c == 11 || c == 12) { wrap_next = 0; newline(); }
            else if (c == '\r') { mark(cy); cx = 0; wrap_next = 0; }
            else if (c == 8) { if (cx > 0) { mark(cy); cx--; } wrap_next = 0; }
            else if (c == '\t') { mark(cy); cx = (cx + 8) & ~7; if (cx >= cols) cx = cols - 1; }
        } else if (est == 1) {
            est = 0;
            if (c == '[') { est = 2; npar = 0; priv = 0; memset(par, 0, sizeof par); }
            else if (c == ']') { est = 3; oscn = 0; }
            else if (c == '(' || c == ')') est = 5;
            else if (c == '7') { sx = cx; sy = cy; }
            else if (c == '8') { mark(cy); cx = sx; cy = sy; mark(cy); }
            else if (c == 'M') { if (cy == top) scroll_down(top, bot, 1); else if (cy > 0) { mark(cy); cy--; mark(cy); } }
            else if (c == 'D') newline();
            else if (c == 'E') { cx = 0; newline(); }
            else if (c == 'c') { fg = 7; bg = 0; bold = reverse = 0; top = 0; bot = rows - 1; cx = cy = 0;
                for (int y = 0; y < rows; y++) clear_cells(y, 0, cols); }
        } else if (est == 2) {
            if (c >= '0' && c <= '9') { if (!npar) npar = 1; par[npar - 1] = par[npar - 1] * 10 + c - '0'; }
            else if (c == ';') { if (!npar) npar = 1; if (npar < 16) npar++; }
            else if (c == '?' || c == '>' || c == '=') priv = 1;
            else if (c >= 0x40) { est = 0; csi(c); }
        } else if (est == 3) {                              // OSC: "0;titolo" fino a BEL (o ESC e barra rovesciata)
            if (c == 7 || c == 27) {
                osc[oscn] = 0; est = c == 27 ? 4 : 0;
                if ((osc[0] == '0' || osc[0] == '2') && osc[1] == ';') set_title(osc + 2);
            } else if (oscn < (int)sizeof osc - 1) osc[oscn++] = c;
        } else est = 0;                                     // 4: il "\" dopo ESC, 5: scelta del set di caratteri
    }
}

// ---------------------------------------------------------------- disegno
static void draw_row(int y) {
    for (int x = 0; x < cols; x++) {
        Cell c = grid[y * cols + x];
        uint32_t f = pal[c.fg & 15], b = pal[c.bg & 15];
        if (cursor_on && x == cx && y == cy) { uint32_t t = f; f = b; b = focused ? 0xC0C0C0 : 0x606060; if (f == b) f = t ^ 0xFFFFFF; }
        const uint8_t *g = &font[c.ch * 16];
        uint32_t *p = pix + (y * CH) * cols * CW + x * CW;
        for (int r = 0; r < CH; r++, p += cols * CW) {
            uint8_t bits = g[r];
            p[0] = bits & 0x80 ? f : b; p[1] = bits & 0x40 ? f : b; p[2] = bits & 0x20 ? f : b; p[3] = bits & 0x10 ? f : b;
            p[4] = bits & 0x08 ? f : b; p[5] = bits & 0x04 ? f : b; p[6] = bits & 0x02 ? f : b; p[7] = bits & 0x01 ? f : b;
        }
    }
}
static void redraw(void) {
    if (!configured || waiting || !any_dirty) return;
    int y0 = -1, y1 = -1;
    for (int y = 0; y < rows; y++) if (dirty[y]) { draw_row(y); dirty[y] = 0; if (y0 < 0) y0 = y; y1 = y; }
    any_dirty = 0;
    if (y0 < 0) return;
    req(SURFACE, 3); put(FRAME); end();                     // "avvisami quando l'hai mostrato"
    req(SURFACE, 1); put(buffer_id); put(0); put(0); end();
    req(SURFACE, 2); put(0); put(y0 * CH); put(cols * CW); put((y1 - y0 + 1) * CH); end();
    req(SURFACE, 6); end();
    waiting = 1;
}
static void make_buffer(void) {                             // pool e buffer per cols x rows
    if (pix) { munmap(pix, pix_size); close(pix_fd); req(buffer_id, 0); end(); req(pool_id, 1); end(); pool_id += 2; }
    pix_size = cols * CW * rows * CH * 4;
    pix_fd = syscall(SYS_memfd_create, "frogterm", 0);
    if (pix_fd < 0 || ftruncate(pix_fd, pix_size) < 0) exit(1);
    pix = mmap(0, pix_size, PROT_READ | PROT_WRITE, MAP_SHARED, pix_fd, 0);
    if (pix == MAP_FAILED) exit(1);
    buffer_id = pool_id + 1;
    req(SHM, 0); put(pool_id); put(pix_size); end(); flush_fd(pix_fd);
    req(pool_id, 0); put(buffer_id); put(0); put(cols * CW); put(rows * CH); put(cols * CW * 4); put(1); end();
}
static void resize(int nc, int nr) {
    if (nc < 20) nc = 20; if (nr < 4) nr = 4; if (nc > 250) nc = 250; if (nr > 100) nr = 100;
    Cell *g = calloc(nc * nr, sizeof(Cell)), *a = calloc(nc * nr, sizeof(Cell));
    for (int i = 0; i < nc * nr; i++) { g[i].ch = a[i].ch = ' '; g[i].fg = a[i].fg = 7; }
    if (grid) {                                             // si tiene il fondo dello schermo
        int shift = cy >= nr ? cy - nr + 1 : 0;
        for (int y = 0; y + shift < rows && y < nr; y++)
            memcpy(&g[y * nc], &grid[(y + shift) * cols], (cols < nc ? cols : nc) * sizeof(Cell));
        cy -= shift; free(grid); free(alt_grid); free(dirty);
    }
    grid = g; alt_grid = a; cols = nc; rows = nr; top = 0; bot = rows - 1;
    if (cx >= cols) cx = cols - 1; if (cy >= rows) cy = rows - 1;
    dirty = malloc(rows); memset(dirty, 1, rows); any_dirty = 1; wrap_next = 0;
    if (wl) make_buffer();
    if (pty >= 0) { struct winsize ws = { rows, cols, cols * CW, rows * CH }; ioctl(pty, TIOCSWINSZ, &ws); }
}

// ---------------------------------------------------------------- tastiera
static uint16_t keytab[4][128];
static uint32_t mods, locked; static int rep_key, rep_rate = 25, rep_delay = 600; static long rep_at;
static long now_ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1000 + t.tv_nsec / 1000000; }
static void load_keymap(void) {
    int f = open("/proc/keymap", O_RDONLY);
    if (f >= 0) { read(f, keytab, sizeof keytab); close(f); }
}
static void key(int code) {
    char b[8]; int n = 0;
    const char *s = 0;
    switch (code) {
    case 28: case 96: s = "\r"; break;
    case 14: s = "\177"; break;
    case 103: s = "\033[A"; break; case 108: s = "\033[B"; break;
    case 106: s = "\033[C"; break; case 105: s = "\033[D"; break;
    case 102: s = "\033[H"; break; case 107: s = "\033[F"; break;
    case 104: s = "\033[5~"; break; case 109: s = "\033[6~"; break;
    case 110: s = "\033[2~"; break; case 111: s = "\033[3~"; break;
    case 59: s = "\033OP"; break; case 60: s = "\033OQ"; break; case 61: s = "\033OR"; break; case 62: s = "\033OS"; break;
    case 63: s = "\033[15~"; break; case 64: s = "\033[17~"; break; case 65: s = "\033[18~"; break;
    case 66: s = "\033[19~"; break; case 67: s = "\033[20~"; break; case 68: s = "\033[21~"; break;
    }
    if (s) { write(pty, s, strlen(s)); return; }
    if (code >= 128) return;
    int level = (mods & 1) | (mods & 0x80 ? 2 : 0);
    uint32_t c = keytab[level][code];
    if (!c) return;
    if ((locked & 2) && ((c | 32) >= 'a' && (c | 32) <= 'z')) c ^= 32;
    if (mods & 4) {                                         // Ctrl
        if ((c | 32) >= 'a' && (c | 32) <= 'z') c &= 31;
        else if (c == ' ' || c == '@') c = 0;
        else if (c >= '[' && c <= '_') c &= 31;
        else if (c == '?') c = 127;
    }
    if (mods & 8) b[n++] = 27;                              // Alt: prefisso ESC
    if (c < 0x80) b[n++] = c;
    else if (c < 0x800) { b[n++] = 0xC0 | c >> 6; b[n++] = 0x80 | (c & 63); }
    else { b[n++] = 0xE0 | c >> 12; b[n++] = 0x80 | ((c >> 6) & 63); b[n++] = 0x80 | (c & 63); }
    write(pty, b, n);
}

// ---------------------------------------------------------------- eventi Wayland
static void handle(uint32_t obj, int op, uint32_t *a) {
    if (obj == REGISTRY && op == 0) {
        const char *i = (const char *)&a[2];
        int k = !strcmp(i, "wl_compositor") ? COMPOSITOR : !strcmp(i, "wl_shm") ? SHM :
                !strcmp(i, "xdg_wm_base") ? WM : !strcmp(i, "wl_seat") ? SEAT : 0;
        if (k) names[k] = a[0];
    } else if (obj == DISPLAY && op == 0) { fprintf(stderr, "frogterm: %s\n", (char *)&a[3]); exit(1); }
    else if (obj == XDG && op == 0) { req(XDG, 4); put(a[0]); end(); configured = 1; memset(dirty, 1, rows); any_dirty = 1; }
    else if (obj == TOP && op == 0) {                       // dimensione chiesta dal compositore
        int w = a[0], h = a[1];
        if (w > 0 && h > 0 && (w / CW != cols || h / CH != rows)) resize(w / CW, h / CH);
    } else if (obj == TOP && op == 1) running = 0;
    else if (obj == WM && op == 0) { req(WM, 3); put(a[0]); end(); }
    else if (obj == FRAME && op == 0) waiting = 0;
    else if (obj == KEYBOARD && op == 0) load_keymap();     // la mappa e' cambiata: si rilegge dal kernel
    else if (obj == KEYBOARD && op == 1) { focused = 1; mark(cy); }
    else if (obj == KEYBOARD && op == 2) { focused = 0; rep_key = 0; mark(cy); }
    else if (obj == KEYBOARD && op == 3) {
        if (a[3]) { key(a[2]); rep_key = a[2]; rep_at = now_ms() + rep_delay; }
        else if ((int)a[2] == rep_key) rep_key = 0;
    } else if (obj == KEYBOARD && op == 4) { mods = a[1]; locked = a[3]; }
    else if (obj == KEYBOARD && op == 5) { rep_rate = a[0] ? a[0] : 25; rep_delay = a[1]; }
}
static uint32_t in[4096]; static int have;
static int wl_read(void) {
    struct iovec iov = { (char *)in + have, sizeof in - have };
    char cbuf[CMSG_SPACE(4 * sizeof(int))];
    struct msghdr m = { 0 }; m.msg_iov = &iov; m.msg_iovlen = 1; m.msg_control = cbuf; m.msg_controllen = sizeof cbuf;
    int n = recvmsg(wl, &m, 0);
    if (n <= 0) return 0;
    for (struct cmsghdr *c = CMSG_FIRSTHDR(&m); c; c = CMSG_NXTHDR(&m, c))      // la mappa xkb: non serve
        if (c->cmsg_type == SCM_RIGHTS)
            for (unsigned i = 0; i + 4 <= c->cmsg_len - CMSG_LEN(0); i += 4) { int f; memcpy(&f, CMSG_DATA(c) + i, 4); close(f); }
    have += n;
    int p = 0;
    while (have - p >= 8) {
        int len = in[p / 4 + 1] >> 16;
        if (len < 8 || have - p < len) break;
        handle(in[p / 4], in[p / 4 + 1] & 0xFFFF, &in[p / 4 + 2]);
        p += len;
    }
    memmove(in, (char *)in + p, have - p); have -= p;
    return 1;
}

int main(int argc, char **argv) {
    int f = open("/proc/font", O_RDONLY);
    if (f < 0 || read(f, font, sizeof font) != sizeof font) { fprintf(stderr, "frogterm: manca /proc/font\n"); return 1; }
    close(f);
    load_keymap();
    signal(SIGCHLD, SIG_DFL); signal(SIGPIPE, SIG_IGN);

    const char *dir = getenv("XDG_RUNTIME_DIR"); if (!dir) dir = "/tmp";
    struct sockaddr_un sa = { AF_UNIX };
    snprintf(sa.sun_path, sizeof sa.sun_path, "%s/wayland-0", dir);
    int s = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (s < 0 || connect(s, (struct sockaddr *)&sa, sizeof sa) < 0) { perror("frogterm: compositore"); return 1; }
    wl = s;
    req(DISPLAY, 1); put(REGISTRY); end();
    req(DISPLAY, 0); put(SYNC); end(); flush();
    for (int done = 0; !done; ) {
        int n = read(wl, in, sizeof in), p = 0;
        if (n <= 0) return 1;
        while (p < n) {
            int len = in[p / 4 + 1] >> 16;
            if (in[p / 4] == SYNC) done = 1; else handle(in[p / 4], in[p / 4 + 1] & 0xFFFF, &in[p / 4 + 2]);
            p += len;
        }
    }
    if (!names[COMPOSITOR] || !names[SHM] || !names[WM] || !names[SEAT]) return 1;
#define BIND(k, iface, ver) req(REGISTRY, 0); put(names[k]); puts_(iface); put(ver); put(k); end()
    BIND(COMPOSITOR, "wl_compositor", 4); BIND(SHM, "wl_shm", 1); BIND(WM, "xdg_wm_base", 1); BIND(SEAT, "wl_seat", 5);

    // la shell nel suo pseudo-terminale
    pty = posix_openpt(O_RDWR | O_NOCTTY | O_CLOEXEC);
    if (pty < 0 || grantpt(pty) < 0 || unlockpt(pty) < 0) { perror("frogterm: pty"); return 1; }
    wl = 0; resize(80, 25); wl = s;
    child = fork();
    if (child == 0) {
        setsid();
        int t = open(ptsname(pty), O_RDWR);
        if (t < 0) _exit(1);
        ioctl(t, TIOCSCTTY, 0);
        dup2(t, 0); dup2(t, 1); dup2(t, 2);
        if (t > 2) close(t);
        setenv("TERM", "linux", 1);
        if (argc > 2 && !strcmp(argv[1], "-e")) execvp(argv[2], argv + 2);
        else { const char *sh = getenv("SHELL"); if (!sh) sh = "/bin/sh"; execl(sh, sh, "-l", (char *)0); }
        _exit(127);
    }
    make_buffer();
    req(COMPOSITOR, 0); put(SURFACE); end();
    req(WM, 2); put(XDG); put(SURFACE); end();
    req(XDG, 1); put(TOP); end();
    set_title("Terminale");
    req(TOP, 3); puts_("frogterm"); end();
    req(SEAT, 1); put(KEYBOARD); end();
    req(SURFACE, 6); end(); flush();

    while (running) {
        redraw(); flush();
        struct pollfd pf[2] = { { wl, POLLIN }, { pty, POLLIN } };
        int to = -1;
        if (rep_key) { long d = rep_at - now_ms(); to = d < 0 ? 0 : d; }
        int r = poll(pf, 2, to);
        if (r < 0 && errno != EINTR) break;
        if (rep_key && now_ms() >= rep_at) { key(rep_key); rep_at = now_ms() + 1000 / rep_rate; }
        if (r <= 0) continue;
        if (pf[0].revents && !wl_read()) break;
        if (pf[1].revents) {
            static uint8_t buf[4096];
            int n = read(pty, buf, sizeof buf);
            if (n <= 0) break;                              // la shell e' uscita
            feed(buf, n);
        }
    }
    return 0;
}
