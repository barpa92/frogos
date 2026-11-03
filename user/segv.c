/* segv - accede a un puntatore nullo: il kernel deve terminare solo lui. */
#include <stdio.h>
int main(void)
{
    volatile int *p = 0;
    printf("Sto per leggere l'indirizzo 0...\n");
    fflush(stdout);
    return *p;
}
