/* sndtest: prova l'interfaccia ALSA del kernel senza alsa-lib (ioctl e mmap come
   il plugin hw) e il mixer OSS. Scrive "ok ..." o "ERRORE ..." per ogni passo e
   suona 0,5 s di La (440 Hz) a 44100 Hz. Esce con 1 se qualcosa non va. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <fcntl.h>
#include <unistd.h>
#include <poll.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sound/asound.h>
#include <linux/soundcard.h>

static int bad;
#define CHECK(c, ...) do { if (c) printf("ok   " __VA_ARGS__); else { printf("ERRORE " __VA_ARGS__); bad = 1; } putchar('\n'); } while (0)

static struct snd_interval *iv(struct snd_pcm_hw_params *p, int k) { return &p->intervals[k - SNDRV_PCM_HW_PARAM_FIRST_INTERVAL]; }
static void set1(struct snd_pcm_hw_params *p, int k, unsigned v) { struct snd_interval *i = iv(p, k); i->min = i->max = v; i->openmin = i->openmax = 0; i->integer = 1; }
static void any(struct snd_pcm_hw_params *p) {
    memset(p, 0, sizeof *p);
    for (int k = 0; k < 3; k++) memset(p->masks[k].bits, 0xff, sizeof p->masks[k].bits);
    for (int k = SNDRV_PCM_HW_PARAM_FIRST_INTERVAL; k <= SNDRV_PCM_HW_PARAM_LAST_INTERVAL; k++) iv(p, k)->max = ~0u;
    p->rmask = ~0u; p->info = ~0u;
}

int main(void) {
    int c = open("/dev/snd/controlC0", O_RDWR);
    CHECK(c >= 0, "apro /dev/snd/controlC0");
    if (c < 0) return 1;
    struct snd_ctl_card_info ci = {0};
    CHECK(ioctl(c, SNDRV_CTL_IOCTL_CARD_INFO, &ci) == 0 && !strcmp((char *)ci.driver, "FrogAC97"), "CARD_INFO: %s / %s", ci.id, ci.driver);
    int dev = -1;
    CHECK(ioctl(c, SNDRV_CTL_IOCTL_PCM_NEXT_DEVICE, &dev) == 0 && dev == 0, "PCM_NEXT_DEVICE -> %d", dev);
    struct snd_ctl_elem_list el = {0};
    struct snd_ctl_elem_id ids[8];
    el.space = 8; el.pids = ids;
    CHECK(ioctl(c, SNDRV_CTL_IOCTL_ELEM_LIST, &el) == 0 && el.count == 4 && el.used == 4, "ELEM_LIST: %u elementi, il primo \"%s\"", el.count, ids[0].name);
    struct snd_ctl_elem_value ev = {0};
    ev.id.numid = 1; ev.value.integer.value[0] = 20; ev.value.integer.value[1] = 10;
    ioctl(c, SNDRV_CTL_IOCTL_ELEM_WRITE, &ev);
    memset(&ev, 0, sizeof ev);
    ev.id.iface = SNDRV_CTL_ELEM_IFACE_MIXER; strcpy((char *)ev.id.name, "Master Playback Volume");
    CHECK(ioctl(c, SNDRV_CTL_IOCTL_ELEM_READ, &ev) == 0 && ev.value.integer.value[0] == 20 && ev.value.integer.value[1] == 10,
          "ELEM_WRITE/READ Master: %ld %ld", ev.value.integer.value[0], ev.value.integer.value[1]);
    int m = open("/dev/mixer", O_RDWR), vol = 0;
    CHECK(m >= 0 && ioctl(m, SOUND_MIXER_READ_VOLUME, &vol) == 0 && (vol & 0xff) == 65 && (vol >> 8) == 32, "/dev/mixer READ_VOLUME: %d/%d", vol & 0xff, vol >> 8);
    vol = 100 | 100 << 8;
    CHECK(ioctl(m, SOUND_MIXER_WRITE_VOLUME, &vol) == 0 && vol == (100 | 100 << 8), "/dev/mixer WRITE_VOLUME 100");
    close(m);

    int p = open("/dev/snd/pcmC0D0p", O_RDWR);
    CHECK(p >= 0, "apro /dev/snd/pcmC0D0p");
    if (p < 0) return 1;
    CHECK(open("/dev/snd/pcmC0D0p", O_RDWR) < 0, "un secondo open e' rifiutato (EBUSY)");
    struct snd_pcm_info pi = {0};
    CHECK(ioctl(p, SNDRV_PCM_IOCTL_INFO, &pi) == 0 && pi.stream == 0, "INFO: %s", pi.name);
    struct snd_pcm_hw_params hp;
    any(&hp);
    CHECK(ioctl(p, SNDRV_PCM_IOCTL_HW_REFINE, &hp) == 0 && iv(&hp, SNDRV_PCM_HW_PARAM_CHANNELS)->min == 2 &&
          iv(&hp, SNDRV_PCM_HW_PARAM_RATE)->max == 48000, "HW_REFINE: canali %u, frequenza %u-%u",
          iv(&hp, SNDRV_PCM_HW_PARAM_CHANNELS)->min, iv(&hp, SNDRV_PCM_HW_PARAM_RATE)->min, iv(&hp, SNDRV_PCM_HW_PARAM_RATE)->max);
    any(&hp);
    set1(&hp, SNDRV_PCM_HW_PARAM_CHANNELS, 3);
    CHECK(ioctl(p, SNDRV_PCM_IOCTL_HW_REFINE, &hp) < 0, "HW_REFINE con 3 canali e' rifiutato");
    any(&hp);
    hp.masks[0].bits[0] = 1 << SNDRV_PCM_ACCESS_MMAP_INTERLEAVED;
    hp.masks[1].bits[0] = 1 << SNDRV_PCM_FORMAT_S16_LE;
    set1(&hp, SNDRV_PCM_HW_PARAM_RATE, 44100);
    set1(&hp, SNDRV_PCM_HW_PARAM_PERIOD_SIZE, 1024);
    set1(&hp, SNDRV_PCM_HW_PARAM_PERIODS, 4);
    int r = ioctl(p, SNDRV_PCM_IOCTL_HW_PARAMS, &hp);
    CHECK(r == 0 && iv(&hp, SNDRV_PCM_HW_PARAM_BUFFER_SIZE)->min == 4096 && iv(&hp, SNDRV_PCM_HW_PARAM_BUFFER_BYTES)->min == 16384 &&
          iv(&hp, SNDRV_PCM_HW_PARAM_PERIOD_TIME)->min == 23219, "HW_PARAMS: buffer %u frame, %u byte, periodo %u us",
          iv(&hp, SNDRV_PCM_HW_PARAM_BUFFER_SIZE)->min, iv(&hp, SNDRV_PCM_HW_PARAM_BUFFER_BYTES)->min, iv(&hp, SNDRV_PCM_HW_PARAM_PERIOD_TIME)->min);
    struct snd_pcm_sw_params sw = {0};
    sw.avail_min = 1024; sw.start_threshold = 4096; sw.stop_threshold = 4096;
    CHECK(ioctl(p, SNDRV_PCM_IOCTL_SW_PARAMS, &sw) == 0 && sw.boundary > 4096, "SW_PARAMS: boundary %lu", sw.boundary);
    volatile struct snd_pcm_mmap_status *st = mmap(0, 4096, PROT_READ, MAP_SHARED, p, SNDRV_PCM_MMAP_OFFSET_STATUS);
    volatile struct snd_pcm_mmap_control *ct = mmap(0, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, p, SNDRV_PCM_MMAP_OFFSET_CONTROL);
    short *buf = mmap(0, 16384, PROT_READ | PROT_WRITE, MAP_SHARED, p, 0);
    CHECK(st != MAP_FAILED && ct != MAP_FAILED && buf != MAP_FAILED, "mmap di stato, controllo e buffer");
    if (st == MAP_FAILED || ct == MAP_FAILED || buf == MAP_FAILED) return 1;
    CHECK(st->state == SNDRV_PCM_STATE_SETUP, "stato SETUP (%d)", st->state);
    CHECK(ioctl(p, SNDRV_PCM_IOCTL_PREPARE) == 0 && st->state == SNDRV_PCM_STATE_PREPARED, "PREPARE");
    /* mmap: si scrive nel buffer, si avanza appl_ptr nella pagina di controllo */
    unsigned long tot = 22050, done = 0, maxhw = 0;
    int started = 0, backwards = 0, polls = 0;
    while (done < tot) {
        ioctl(p, SNDRV_PCM_IOCTL_HWSYNC);
        if (st->hw_ptr < maxhw) backwards = 1;
        maxhw = st->hw_ptr;
        long avail = st->hw_ptr + 4096 - ct->appl_ptr;
        if (avail < 1024) {
            struct pollfd pf = { p, POLLOUT, 0 };
            poll(&pf, 1, 1000); polls++;
            continue;
        }
        unsigned long a = ct->appl_ptr, n = 1024;
        if (n > tot - done) n = tot - done;
        for (unsigned long i = 0; i < n; i++) {
            short v = 8000 * sin(2 * M_PI * 440 * (done + i) / 44100.0);
            buf[((a + i) % 4096) * 2] = buf[((a + i) % 4096) * 2 + 1] = v;
        }
        ct->appl_ptr = a + n;
        done += n;
        if (!started && ct->appl_ptr >= 4096) { CHECK(ioctl(p, SNDRV_PCM_IOCTL_START) == 0 && st->state == SNDRV_PCM_STATE_RUNNING, "START"); started = 1; }
    }
    CHECK(!backwards && polls > 0, "hw_ptr non torna indietro, poll aspetta il posto (%d volte)", polls);
    struct snd_pcm_status ss = {0};
    CHECK(ioctl(p, SNDRV_PCM_IOCTL_STATUS_EXT, &ss) == 0 && ss.state == SNDRV_PCM_STATE_RUNNING && ss.appl_ptr == tot, "STATUS: appl %lu hw %lu avail %lu", ss.appl_ptr, ss.hw_ptr, ss.avail);
    CHECK(ioctl(p, SNDRV_PCM_IOCTL_DRAIN) == 0 && st->state == SNDRV_PCM_STATE_SETUP && st->hw_ptr >= tot, "DRAIN: hw_ptr %lu", st->hw_ptr);
    /* underrun: si parte con mezzo buffer e non si scrive piu' */
    CHECK(ioctl(p, SNDRV_PCM_IOCTL_PREPARE) == 0, "PREPARE di nuovo");
    memset(buf, 0, 16384);
    ct->appl_ptr = 2048;
    ioctl(p, SNDRV_PCM_IOCTL_START);
    usleep(300000);
    snd_pcm_sframes_t d;
    CHECK(ioctl(p, SNDRV_PCM_IOCTL_DELAY, &d) < 0 && st->state == SNDRV_PCM_STATE_XRUN, "underrun: stato XRUN (%d)", st->state);
    close(p);
    printf(bad ? "sndtest: ERRORI\n" : "sndtest: tutto ok\n");
    return bad;
}
