/* memprot - verifica copy-on-write, W^X e mprotect.
 * Ogni operazione "pericolosa" gira in un processo figlio: si guarda con
 * quale segnale muore. L'output e' lo stesso su Linux e su Frog. */
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

static const char *esito(int status)
{
    if (WIFEXITED(status))
        return WEXITSTATUS(status) == 0 ? "ok" : "SBAGLIATO";
    return WTERMSIG(status) == SIGSEGV ? "SIGSEGV" : "altro segnale";
}

static void prova(const char *cosa, void (*f)(void))
{
    fflush(stdout);
    pid_t p = fork();
    if (p == 0) {
        f();
        _exit(0);
    }
    int st;
    waitpid(p, &st, 0);
    printf("%-46s %s\n", cosa, esito(st));
}

__attribute__((noinline, used)) int funzione(void) { return 7; }
static void scrivi_codice(void) { *(volatile char *)(void *)funzione = 0; }
static void esegui_stack(void)
{
    unsigned char codice[16] = {0xC3};          /* ret */
    ((void (*)(void))codice)();
}
static char *pagina;
static void scrivi_sola_lettura(void) { pagina[0] = 1; }
static void leggi_prot_none(void) { volatile char c = pagina[0]; (void)c; }
static const char costante[] = "costante";
static void scrivi_rodata(void) { *(volatile char *)costante = 'C'; }

int main(void)
{
    setvbuf(stdout, NULL, _IOLBF, 0);

    printf("== copy-on-write ==\n");
    size_t n = 4 << 20;
    char *buf = malloc(n);
    memset(buf, 'p', n);
    int tubo[2];
    pipe(tubo);
    pid_t p = fork();
    if (p == 0) {
        int ok = buf[0] == 'p' && buf[n - 1] == 'p';    /* vede i dati del padre */
        memset(buf, 'f', n);                            /* li modifica: copia */
        ok = ok && buf[n / 2] == 'f';
        write(tubo[1], &ok, sizeof ok);
        _exit(0);
    }
    int ok_figlio = 0;
    read(tubo[0], &ok_figlio, sizeof ok_figlio);
    waitpid(p, NULL, 0);
    printf("%-46s %s\n", "il figlio vede la memoria del padre", ok_figlio ? "ok" : "SBAGLIATO");
    int intatto = 1;
    for (size_t i = 0; i < n; i += 4096)
        intatto &= buf[i] == 'p';
    printf("%-46s %s\n", "le sue scritture non toccano il padre", intatto ? "ok" : "SBAGLIATO");
    int figli_ok = 1;
    for (int i = 0; i < 20; i++) {                      /* tanti fork di fila */
        pid_t q = fork();
        if (q == 0) {
            buf[i * 4096] = 'x';
            _exit(buf[i * 4096] == 'x' ? 0 : 1);
        }
        int st;
        waitpid(q, &st, 0);
        figli_ok &= WIFEXITED(st) && WEXITSTATUS(st) == 0 && buf[i * 4096] == 'p';
    }
    printf("%-46s %s\n", "20 fork che scrivono, padre sempre intatto", figli_ok ? "ok" : "SBAGLIATO");

    printf("== W^X ==\n");
    printf("%-46s %s\n", "eseguire il codice", funzione() == 7 ? "ok" : "SBAGLIATO");
    prova("scrivere nel codice del programma", scrivi_codice);
    prova("scrivere in una costante (.rodata)", scrivi_rodata);
    prova("eseguire codice sullo stack", esegui_stack);

    printf("== mprotect ==\n");
    pagina = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    pagina[0] = 'a';
    printf("%-46s %s\n", "mmap RW: scrittura", pagina[0] == 'a' ? "ok" : "SBAGLIATO");
    mprotect(pagina, 4096, PROT_READ);
    printf("%-46s %s\n", "dopo PROT_READ: lettura", pagina[0] == 'a' ? "ok" : "SBAGLIATO");
    prova("dopo PROT_READ: scrittura", scrivi_sola_lettura);
    mprotect(pagina, 4096, PROT_NONE);
    prova("dopo PROT_NONE: lettura", leggi_prot_none);
    mprotect(pagina, 4096, PROT_READ | PROT_WRITE);
    unsigned char jit[] = {0xB8, 42, 0, 0, 0, 0xC3};    /* mov eax, 42; ret */
    memcpy(pagina, jit, sizeof jit);
    mprotect(pagina, 4096, PROT_READ | PROT_EXEC);
    int r = ((int (*)(void))pagina)();
    printf("%-46s %s\n", "JIT: scrivo codice, PROT_EXEC, lo eseguo", r == 42 ? "ok" : "SBAGLIATO");
    prova("JIT: la pagina eseguibile non e' scrivibile", scrivi_sola_lettura);
    return 0;
}
