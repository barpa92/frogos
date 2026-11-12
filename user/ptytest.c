// Pseudo-terminali: una shell dentro un pty, come farebbe un emulatore di terminale.
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <termios.h>
#include <sys/ioctl.h>
#include <sys/wait.h>

static int m;
static char acc[8192]; static int alen;

// legge dal master finche' compare "cosa" (o passano ms millisecondi)
static int expect(const char *cosa, int ms) {
    for (;;) {
        acc[alen] = 0;
        char *p = strstr(acc, cosa);
        if (p) { int k = p + strlen(cosa) - acc; memmove(acc, acc + k, alen - k); alen -= k; return 1; }
        struct pollfd pf = { m, POLLIN };
        if (poll(&pf, 1, ms) <= 0) return 0;
        int n = read(m, acc + alen, sizeof acc - 1 - alen);
        if (n <= 0) return 0;
        alen += n;
    }
}
static void say(const char *s) { write(m, s, strlen(s)); }
static int bad;
static void check(const char *name, int ok) { bad += !ok; printf("%-44s %s\n", name, ok ? "ok" : "FALLITO"); fflush(stdout); }

int main(void) {
    m = posix_openpt(O_RDWR | O_NOCTTY);
    if (m < 0) { perror("posix_openpt"); return 1; }
    check("grantpt e unlockpt", grantpt(m) == 0 && unlockpt(m) == 0);
    char *name = ptsname(m);
    check("ptsname", name && !strncmp(name, "/dev/pts/", 9));
    struct winsize ws = { 30, 100, 0, 0 };
    ioctl(m, TIOCSWINSZ, &ws);
    pid_t pid = fork();
    if (pid == 0) {
        setsid();
        int s = open(name, O_RDWR);
        if (s < 0) _exit(1);
        ioctl(s, TIOCSCTTY, 0);
        dup2(s, 0); dup2(s, 1); dup2(s, 2);
        if (s > 2) close(s);
        close(m);
        setenv("PS1", "pronto> ", 1);
        execl("/bin/sh", "sh", (char *)0);
        _exit(127);
    }
    check("la shell parte nel terminale", expect("pronto> ", 5000));
    say("tty; echo ris-$((6*7))\n");
    check("eco dei tasti", expect("tty; echo ris-$((6*7))\r\n", 3000));
    int ok = expect(name, 3000);
    check("tty dice il nome dello slave", ok);
    check("uscita con a capo tradotto (\\r\\n)", expect("ris-42\r\n", 3000));
    say("stty size\n");
    check("dimensioni della finestra (30x100)", expect("30 100\r\n", 3000));
    say("cat\n"); expect("cat\r\n", 3000); usleep(300000);
    say("corrxx\177\177etto\n");                            // due cancellazioni
    check("cancellazione in modo canonico", expect("corrxx\b \b\b \betto\r\ncorretto\r\n", 3000));
    say("\004");
    expect("pronto> ", 3000);
    say("sleep 100\n");
    expect("sleep 100\r\n", 3000);
    usleep(300000);
    say("\003");                                            // Ctrl-C
    check("Ctrl-C ferma il programma in primo piano", expect("^C", 3000) && expect("pronto> ", 3000));
    say("cat > /tmp/pty.txt\n");
    expect("\r\n", 3000);
    say("riga dal terminale\n\004");                        // Ctrl-D: fine dei dati
    expect("pronto> ", 3000);
    say("cat /tmp/pty.txt; echo x > /dev/tty\n");
    check("Ctrl-D chiude l'ingresso di cat", expect("riga dal terminale\r\n", 3000));
    check("/dev/tty e' questo terminale", expect("x\r\n", 3000));
    say("stty raw -echo; head -c 3 | od -c | head -1; stty sane\n");
    expect("sane\r\n", 3000);
    usleep(300000);
    say("a\rb");                                            // modo raw: nessuna riga, nessun eco
    check("modo raw", expect("a  \\r   b", 3000));
    expect("pronto> ", 3000);
    ws.ws_row = 40; ws.ws_col = 132;
    say("trap 'stty size' WINCH; read x\n"); expect("read x\r\n", 3000);
    usleep(300000);
    ioctl(m, TIOCSWINSZ, &ws);
    usleep(300000);
    say("\n");
    check("SIGWINCH al cambio di dimensioni", expect("40 132", 3000));
    say("exit\n");
    int st = -1; waitpid(pid, &st, 0);
    char c; int n;
    while ((n = read(m, &c, 1)) > 0) ;
    check("la shell esce, il master lo vede (EIO)", WIFEXITED(st) && n < 0 && errno == EIO);
    close(m);
    puts(bad ? "PTY FALLITO" : "PTY OK");
    return bad;
}
