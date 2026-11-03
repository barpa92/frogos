/* ostile - prova a fare danni: il kernel deve rifiutare tutto senza
 * mandare in panico il sistema e senza lasciar leggere la sua memoria. */
#include <stdio.h>
#include <string.h>
#include <errno.h>
#include <unistd.h>
#include <sys/syscall.h>
#include <sys/mman.h>

#define KERNEL ((void *)0xffffffff80100000UL)

static void prova(const char *cosa, long r, long atteso)
{
    printf("%-44s -> %-6ld %s\n", cosa, r, r == atteso ? "ok" : "SBAGLIATO");
}

int main(int argc, char **argv)
{
    setvbuf(stdout, NULL, _IONBF, 0);
    prova("write da puntatore non mappato", syscall(SYS_write, 1, (void *)0xdead0000, 8), -1);
    prova("write dalla memoria del kernel", syscall(SYS_write, 1, KERNEL, 8), -1);
    prova("read verso la memoria del kernel", syscall(SYS_read, 0, KERNEL, 8), -1);
    prova("uname su un puntatore del kernel", syscall(SYS_uname, KERNEL), -1);
    prova("arch_prctl(SET_FS) a un indirizzo kernel", syscall(SYS_arch_prctl, 0x1002, KERNEL), -1);
    prova("mmap da 1 TiB", (long)mmap(0, 1UL << 40, 3, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0), -1);
    prova("mmap MAP_FIXED sopra il kernel", (long)mmap(KERNEL, 4096, 3, MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED, -1, 0), -1);
    prova("syscall inesistente (999)", syscall(999), -1);

    if (argc > 1 && !strcmp(argv[1], "cli")) {
        printf("eseguo cli (istruzione privilegiata)...\n");
        __asm__ volatile("cli");
    } else {
        printf("leggo direttamente la memoria del kernel...\n");
        printf("letto: %lx\n", *(volatile long *)KERNEL);
    }
    printf("SBAGLIATO: sono ancora vivo\n");
    return 0;
}
