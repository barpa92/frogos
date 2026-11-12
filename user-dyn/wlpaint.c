// wlpaint: un programma Wayland "vero", cioe' collegato alla libwayland-client
// e alla libxkbcommon del sistema (qui: quelle di Debian, copiate cosi' come
// sono). Trascinando col tasto sinistro si disegna, il destro cambia colore,
// "c" pulisce, Esc o il bottone della cornice chiudono. I tasti premuti
// vengono stampati come li traduce xkbcommon con la mappa data dal compositore.
// Il PC su cui si compila non ha gli header di Wayland: le poche dichiarazioni
// che servono (e le tabelle di xdg-shell, di solito generate da
// wayland-scanner) sono scritte qui a mano.
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <unistd.h>
#include <sys/mman.h>
#include <sys/syscall.h>

// --- libwayland-client ---------------------------------------------------------
struct wl_interface;
struct wl_message { const char *name, *signature; const struct wl_interface **types; };
struct wl_interface {
    const char *name; int version;
    int method_count; const struct wl_message *methods;
    int event_count; const struct wl_message *events;
};
struct wl_proxy; struct wl_display; struct wl_array { size_t size, alloc; void *data; };
extern const struct wl_interface wl_registry_interface, wl_compositor_interface, wl_shm_interface,
    wl_shm_pool_interface, wl_buffer_interface, wl_surface_interface, wl_seat_interface,
    wl_pointer_interface, wl_keyboard_interface, wl_callback_interface, wl_output_interface;
struct wl_display *wl_display_connect(const char *);
int wl_display_dispatch(struct wl_display *);
int wl_display_roundtrip(struct wl_display *);
int wl_display_flush(struct wl_display *);
int wl_display_get_error(struct wl_display *);
struct wl_proxy *wl_proxy_marshal_flags(struct wl_proxy *, uint32_t opcode,
    const struct wl_interface *, uint32_t version, uint32_t flags, ...);
int wl_proxy_add_listener(struct wl_proxy *, void (**)(void), void *);

// --- libxkbcommon --------------------------------------------------------------
struct xkb_context; struct xkb_keymap; struct xkb_state;
struct xkb_context *xkb_context_new(int);
struct xkb_keymap *xkb_keymap_new_from_string(struct xkb_context *, const char *, int, int);
struct xkb_state *xkb_state_new(struct xkb_keymap *);
int xkb_state_update_mask(struct xkb_state *, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t);
int xkb_state_key_get_utf8(struct xkb_state *, uint32_t, char *, size_t);
uint32_t xkb_state_key_get_one_sym(struct xkb_state *, uint32_t);
int xkb_keysym_get_name(uint32_t, char *, size_t);

// --- xdg-shell (stable, versione 1) -------------------------------------------------
static const struct wl_interface xdg_wm_base_if, xdg_positioner_if, xdg_surface_if, xdg_toplevel_if, xdg_popup_if;
static const struct wl_interface *t0[4];
static const struct wl_interface *t_pos[] = { &xdg_positioner_if };
static const struct wl_interface *t_xs[] = { &xdg_surface_if, &wl_surface_interface };
static const struct wl_interface *t_top[] = { &xdg_toplevel_if };
static const struct wl_interface *t_pop[] = { &xdg_popup_if, &xdg_surface_if, &xdg_positioner_if };
static const struct wl_interface *t_par[] = { &xdg_toplevel_if };
static const struct wl_interface *t_seat[] = { &wl_seat_interface, 0, 0, 0 };
static const struct wl_interface *t_out[] = { &wl_output_interface };
static const struct wl_message wm_req[] = { {"destroy", "", t0}, {"create_positioner", "n", t_pos},
    {"get_xdg_surface", "no", t_xs}, {"pong", "u", t0} };
static const struct wl_message wm_ev[] = { {"ping", "u", t0} };
static const struct wl_interface xdg_wm_base_if = { "xdg_wm_base", 1, 4, wm_req, 1, wm_ev };
static const struct wl_message xs_req[] = { {"destroy", "", t0}, {"get_toplevel", "n", t_top},
    {"get_popup", "n?oo", t_pop}, {"set_window_geometry", "iiii", t0}, {"ack_configure", "u", t0} };
static const struct wl_message xs_ev[] = { {"configure", "u", t0} };
static const struct wl_interface xdg_surface_if = { "xdg_surface", 1, 5, xs_req, 1, xs_ev };
static const struct wl_message top_req[] = { {"destroy", "", t0}, {"set_parent", "?o", t_par},
    {"set_title", "s", t0}, {"set_app_id", "s", t0}, {"show_window_menu", "ouii", t_seat},
    {"move", "ou", t_seat}, {"resize", "ouu", t_seat}, {"set_max_size", "ii", t0},
    {"set_min_size", "ii", t0}, {"set_maximized", "", t0}, {"unset_maximized", "", t0},
    {"set_fullscreen", "?o", t_out}, {"unset_fullscreen", "", t0}, {"set_minimized", "", t0} };
static const struct wl_message top_ev[] = { {"configure", "iia", t0}, {"close", "", t0} };
static const struct wl_interface xdg_toplevel_if = { "xdg_toplevel", 1, 14, top_req, 2, top_ev };
static const struct wl_interface xdg_positioner_if = { "xdg_positioner", 1, 0, 0, 0, 0 };
static const struct wl_interface xdg_popup_if = { "xdg_popup", 1, 0, 0, 0, 0 };

// --- il programma --------------------------------------------------------------
#define W 400
#define H 300
static struct wl_display *dpy;
static struct wl_proxy *registry, *compositor, *shm, *wm, *seat, *surface, *xsurf, *top, *pointer, *keyboard;
static struct wl_proxy *buf[2];
static int busy[2];
static uint32_t *mem[2], canvas[W * H];
static int running = 1, configured, dirty = 1, waiting, down, px, py, color, released, frames;
static struct xkb_context *xctx; static struct xkb_state *xstate;
static const uint32_t palette[] = { 0xFF1B5E20, 0xFFC62828, 0xFF1565C0, 0xFF000000 };

static void dot(int x, int y) {
    for (int dy = -2; dy <= 2; dy++) for (int dx = -2; dx <= 2; dx++) {
        int a = x + dx, b = y + dy;
        if (a >= 0 && a < W && b >= 0 && b < H) canvas[b * W + a] = palette[color];
    }
    dirty = 1;
}
static void line(int x0, int y0, int x1, int y1) {
    int n = abs(x1 - x0) > abs(y1 - y0) ? abs(x1 - x0) : abs(y1 - y0);
    for (int i = 0; i <= n; i++) dot(x0 + (x1 - x0) * i / (n ? n : 1), y0 + (y1 - y0) * i / (n ? n : 1));
}
static void clear(void) {
    for (int i = 0; i < W * H; i++) canvas[i] = 0xFFF5F5DC;
    for (int y = 0; y < 12; y++) for (int x = 0; x < 12; x++) canvas[y * W + x] = palette[color];
    dirty = 1;
}

static void frame_done(void *d, struct wl_proxy *cb, uint32_t t);
static void (*frame_listener[])(void) = { (void (*)(void))frame_done };
static void redraw(void) {
    if (!configured || waiting || !dirty) return;
    int i = !busy[0] ? 0 : !busy[1] ? 1 : -1;
    if (i < 0) return;                                  // tutti e due dal compositore
    for (int y = 0; y < 12; y++) for (int x = 0; x < 12; x++) canvas[y * W + x] = palette[color];
    memcpy(mem[i], canvas, sizeof canvas);
    busy[i] = 1; dirty = 0; waiting = 1;
    struct wl_proxy *cb = wl_proxy_marshal_flags(surface, 3, &wl_callback_interface, 1, 0, NULL);
    wl_proxy_add_listener(cb, frame_listener, 0);
    wl_proxy_marshal_flags(surface, 1, NULL, 4, 0, buf[i], 0, 0);           // attach
    wl_proxy_marshal_flags(surface, 2, NULL, 4, 0, 0, 0, W, H);             // damage
    wl_proxy_marshal_flags(surface, 6, NULL, 4, 0);                         // commit
}
static void frame_done(void *d, struct wl_proxy *cb, uint32_t t) { waiting = 0; frames++; redraw(); }

static void buf_release(void *d, struct wl_proxy *b) { busy[b == buf[1]] = 0; released++; redraw(); }
static void (*buf_listener[])(void) = { (void (*)(void))buf_release };

static void wm_ping(void *d, struct wl_proxy *p, uint32_t serial) { wl_proxy_marshal_flags(p, 3, NULL, 1, 0, serial); }
static void (*wm_listener[])(void) = { (void (*)(void))wm_ping };
static void xs_configure(void *d, struct wl_proxy *p, uint32_t serial) {
    wl_proxy_marshal_flags(p, 4, NULL, 1, 0, serial);
    if (!configured) { configured = 1; printf("configurata\n"); fflush(stdout); }
    redraw();
}
static void (*xs_listener[])(void) = { (void (*)(void))xs_configure };
static void top_configure(void *d, struct wl_proxy *p, int32_t w, int32_t h, struct wl_array *st) {}
static void top_close(void *d, struct wl_proxy *p) { running = 0; }
static void (*top_listener[])(void) = { (void (*)(void))top_configure, (void (*)(void))top_close };

static void p_enter(void *d, struct wl_proxy *p, uint32_t s, struct wl_proxy *sf, int32_t x, int32_t y) { px = x >> 8; py = y >> 8; }
static void p_leave(void *d, struct wl_proxy *p, uint32_t s, struct wl_proxy *sf) {}
static void p_motion(void *d, struct wl_proxy *p, uint32_t t, int32_t x, int32_t y) {
    if (down) line(px, py, x >> 8, y >> 8);
    px = x >> 8; py = y >> 8;
}
static void p_button(void *d, struct wl_proxy *p, uint32_t s, uint32_t t, uint32_t b, uint32_t st) {
    if (b == 0x110) { down = st; if (st) dot(px, py); }
    if (b == 0x111 && st) { color = (color + 1) % 4; dirty = 1; printf("colore %d\n", color); fflush(stdout); }
}
static void p_axis(void *d, struct wl_proxy *p, uint32_t t, uint32_t a, int32_t v) {}
static void p_frame(void *d, struct wl_proxy *p) { redraw(); }
static void p_src(void *d, struct wl_proxy *p, uint32_t s) {}
static void p_stop(void *d, struct wl_proxy *p, uint32_t t, uint32_t a) {}
static void p_disc(void *d, struct wl_proxy *p, uint32_t a, int32_t v) {}
static void (*p_listener[])(void) = { (void (*)(void))p_enter, (void (*)(void))p_leave, (void (*)(void))p_motion,
    (void (*)(void))p_button, (void (*)(void))p_axis, (void (*)(void))p_frame, (void (*)(void))p_src,
    (void (*)(void))p_stop, (void (*)(void))p_disc };

static void k_keymap(void *d, struct wl_proxy *k, uint32_t fmt, int32_t fd, uint32_t size) {
    char *s = mmap(0, size, PROT_READ, MAP_PRIVATE, fd, 0);
    if (fmt == 1 && s != MAP_FAILED) {
        struct xkb_keymap *km = xkb_keymap_new_from_string(xctx, s, 1, 0);
        if (km) xstate = xkb_state_new(km);
        munmap(s, size);
    }
    close(fd);
    printf("mappa dei tasti: %s\n", xstate ? "accettata da xkbcommon" : "RIFIUTATA"); fflush(stdout);
}
static void k_enter(void *d, struct wl_proxy *k, uint32_t s, struct wl_proxy *sf, struct wl_array *a) {}
static void k_leave(void *d, struct wl_proxy *k, uint32_t s, struct wl_proxy *sf) {}
static void k_key(void *d, struct wl_proxy *k, uint32_t s, uint32_t t, uint32_t key, uint32_t st) {
    if (!st || !xstate) return;
    char utf8[16] = "", name[32] = "";
    uint32_t sym = xkb_state_key_get_one_sym(xstate, key + 8);
    xkb_state_key_get_utf8(xstate, key + 8, utf8, sizeof utf8);
    xkb_keysym_get_name(sym, name, sizeof name);
    printf("tasto: %s [%s]\n", name, (unsigned char)utf8[0] >= 32 ? utf8 : "");
    fflush(stdout);
    if (sym == 0xff1b) running = 0;                     // Escape
    if (sym == 'c') clear();
    redraw();
}
static void k_mods(void *d, struct wl_proxy *k, uint32_t s, uint32_t dep, uint32_t lat, uint32_t lock, uint32_t grp) {
    if (xstate) xkb_state_update_mask(xstate, dep, lat, lock, 0, 0, grp);
}
static void k_repeat(void *d, struct wl_proxy *k, int32_t rate, int32_t delay) {}
static void (*k_listener[])(void) = { (void (*)(void))k_keymap, (void (*)(void))k_enter, (void (*)(void))k_leave,
    (void (*)(void))k_key, (void (*)(void))k_mods, (void (*)(void))k_repeat };

static void *bind(uint32_t name, const struct wl_interface *iface, uint32_t ver) {
    return wl_proxy_marshal_flags(registry, 0, iface, ver, 0, name, iface->name, ver, NULL);
}
static void reg_global(void *d, struct wl_proxy *r, uint32_t name, const char *iface, uint32_t ver) {
    if (!strcmp(iface, "wl_compositor")) compositor = bind(name, &wl_compositor_interface, 4);
    else if (!strcmp(iface, "wl_shm")) shm = bind(name, &wl_shm_interface, 1);
    else if (!strcmp(iface, "xdg_wm_base")) wm = bind(name, &xdg_wm_base_if, 1);
    else if (!strcmp(iface, "wl_seat")) seat = bind(name, &wl_seat_interface, ver < 5 ? ver : 5);
}
static void reg_remove(void *d, struct wl_proxy *r, uint32_t name) {}
static void (*reg_listener[])(void) = { (void (*)(void))reg_global, (void (*)(void))reg_remove };

int main(void) {
    dpy = wl_display_connect(NULL);
    if (!dpy) { perror("wl_display_connect"); return 1; }
    xctx = xkb_context_new(1);                          // senza cercare file di configurazione
    registry = wl_proxy_marshal_flags((struct wl_proxy *)dpy, 1, &wl_registry_interface, 1, 0, NULL);
    wl_proxy_add_listener(registry, reg_listener, 0);
    wl_display_roundtrip(dpy);
    if (!compositor || !shm || !wm) { printf("mancano interfacce\n"); return 1; }
    printf("collegato con libwayland\n"); fflush(stdout);
    wl_proxy_add_listener(wm, wm_listener, 0);

    int size = W * H * 4 * 2;
    int fd = syscall(SYS_memfd_create, "wlpaint", 0);
    if (fd < 0 || ftruncate(fd, size) < 0) { perror("memfd"); return 1; }
    mem[0] = mmap(0, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (mem[0] == MAP_FAILED) { perror("mmap"); return 1; }
    mem[1] = mem[0] + W * H;
    struct wl_proxy *pool = wl_proxy_marshal_flags(shm, 0, &wl_shm_pool_interface, 1, 0, NULL, fd, size);
    for (int i = 0; i < 2; i++) {
        buf[i] = wl_proxy_marshal_flags(pool, 0, &wl_buffer_interface, 1, 0, NULL, i * W * H * 4, W, H, W * 4, 1);
        wl_proxy_add_listener(buf[i], buf_listener, 0);
    }
    close(fd);
    surface = wl_proxy_marshal_flags(compositor, 0, &wl_surface_interface, 4, 0, NULL);
    xsurf = wl_proxy_marshal_flags(wm, 2, &xdg_surface_if, 1, 0, NULL, surface);
    wl_proxy_add_listener(xsurf, xs_listener, 0);
    top = wl_proxy_marshal_flags(xsurf, 1, &xdg_toplevel_if, 1, 0, NULL);
    wl_proxy_add_listener(top, top_listener, 0);
    wl_proxy_marshal_flags(top, 2, NULL, 1, 0, "Disegno (libwayland)");
    if (seat) {
        pointer = wl_proxy_marshal_flags(seat, 0, &wl_pointer_interface, 5, 0, NULL);
        wl_proxy_add_listener(pointer, p_listener, 0);
        keyboard = wl_proxy_marshal_flags(seat, 1, &wl_keyboard_interface, 5, 0, NULL);
        wl_proxy_add_listener(keyboard, k_listener, 0);
    }
    clear();
    wl_proxy_marshal_flags(surface, 6, NULL, 4, 0);     // primo commit: chiede la configurazione
    while (running && wl_display_dispatch(dpy) >= 0) ;
    printf("fine: %d quadri, %d buffer restituiti, errore %d\n", frames, released, wl_display_get_error(dpy));
    return 0;
}
