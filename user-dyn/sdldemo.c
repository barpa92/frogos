// sdldemo: un programma SDL 2 vero (la libSDL2 di Ubuntu, non ricompilata).
// Disegna un motivo che si muove, un quadrato che segue il mouse; stampa
// tasti e clic; Esc o la chiusura della finestra terminano.
#include <stdio.h>
#include <stdint.h>
#include <string.h>

typedef struct { uint32_t flags; void *format; int w, h, pitch; void *pixels; } SDL_Surface;
typedef union { uint32_t type; uint8_t raw[64]; int32_t i[16]; } SDL_Event;
int SDL_Init(uint32_t);
const char *SDL_GetError(void);
const char *SDL_GetCurrentVideoDriver(void);
void *SDL_CreateWindow(const char *, int, int, int, int, uint32_t);
SDL_Surface *SDL_GetWindowSurface(void *);
int SDL_UpdateWindowSurface(void *);
int SDL_PollEvent(SDL_Event *);
void SDL_Delay(uint32_t);
uint32_t SDL_GetTicks(void);
void SDL_Quit(void);
const char *SDL_GetKeyName(int32_t);
int SDL_SetHint(const char *, const char *);

int main(void) {
    SDL_SetHint("SDL_FRAMEBUFFER_ACCELERATION", "0");       // niente OpenGL: pixel in memoria condivisa
    if (SDL_Init(0x20) < 0) { printf("sdl: SDL_Init: %s\n", SDL_GetError()); return 1; }
    printf("sdl: driver video %s\n", SDL_GetCurrentVideoDriver()); fflush(stdout);
    void *win = SDL_CreateWindow("SDL su Frog", 0x2FFF0000, 0x2FFF0000, 320, 240, 0);
    if (!win) { printf("sdl: finestra: %s\n", SDL_GetError()); return 1; }
    SDL_Surface *s = SDL_GetWindowSurface(win);
    if (!s) { printf("sdl: superficie: %s\n", SDL_GetError()); return 1; }
    printf("sdl: superficie %dx%d\n", s->w, s->h); fflush(stdout);
    int mx = 160, my = 120, run = 1, frames = 0;
    uint32_t t0 = SDL_GetTicks();
    while (run) {
        SDL_Event e;
        while (SDL_PollEvent(&e)) {
            if (e.type == 0x100) run = 0;                                    // SDL_QUIT
            else if (e.type == 0x300) {                                      // SDL_KEYDOWN
                printf("sdl: tasto %s\n", SDL_GetKeyName(e.i[5])); fflush(stdout);
                if (e.i[5] == 27) run = 0;
            } else if (e.type == 0x400) { mx = e.i[5]; my = e.i[6]; }        // SDL_MOUSEMOTION
            else if (e.type == 0x401) { printf("sdl: clic %d a %d,%d\n", e.raw[16], e.i[5], e.i[6]); fflush(stdout); }
        }
        s = SDL_GetWindowSurface(win);
        uint32_t *p = s->pixels;
        for (int y = 0; y < s->h; y++)
            for (int x = 0; x < s->w; x++)
                p[y * (s->pitch / 4) + x] = 0xFF000000 | (((x + frames) & 255) << 16) | ((y & 255) << 8) | 0x40;
        for (int y = my - 8; y < my + 8; y++)
            for (int x = mx - 8; x < mx + 8; x++)
                if (x >= 0 && y >= 0 && x < s->w && y < s->h) p[y * (s->pitch / 4) + x] = 0xFFFFFFFF;
        SDL_UpdateWindowSurface(win);
        frames++;
        SDL_Delay(20);
    }
    printf("sdl: fine, %d quadri in %u ms\n", frames, SDL_GetTicks() - t0);
    SDL_Quit();
    return 0;
}
