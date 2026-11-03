/* ciao - programma C qualunque, compilato con glibc statica per Linux.
 * Usa printf, uname, malloc (piccola via brk, grande via mmap), getpid,
 * fgets da stdin e il codice di uscita. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/utsname.h>

int main(int argc, char **argv)
{
    struct utsname u;
    char nome[64];

    printf("Ciao! Sono %s, un programma Linux compilato con glibc.\n", argv[0]);
    for (int i = 1; i < argc; i++)
        printf("  argomento %d: %s\n", i, argv[i]);

    if (uname(&u) == 0)
        printf("Sistema: %s %s (%s)\n", u.sysname, u.release, u.machine);
    printf("Il mio PID e' %d\n", (int)getpid());

    char *poco = malloc(100);
    char *tanto = malloc(4 << 20);          /* 4 MiB: glibc usa mmap */
    if (!poco || !tanto) {
        printf("malloc fallita\n");
        return 1;
    }
    memset(tanto, 'r', 4 << 20);
    snprintf(poco, 100, "malloc ok: 100 byte e 4 MiB (ultimo byte '%c')", tanto[(4 << 20) - 1]);
    puts(poco);
    free(tanto);
    free(poco);

    printf("Come ti chiami? ");
    fflush(stdout);
    if (!fgets(nome, sizeof nome, stdin)) {
        printf("\nNessun nome: esco con codice 3\n");
        return 3;
    }
    nome[strcspn(nome, "\n")] = 0;
    printf("Piacere, %s! La rana ti saluta.\n", nome);
    return 0;
}
