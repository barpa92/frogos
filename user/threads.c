/* Prova dei thread POSIX: mutex, variabili di condizione, join, memoria per
 * thread, nanosleep in parallelo. Lo stesso binario gira su Linux e su Frog. */
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/syscall.h>

#define N 4
#define GIRI 20000

static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t cv = PTHREAD_COND_INITIALIZER;
static long contatore;
static int turno;
static __thread int mio;            /* una copia per ogni thread */

static void *somma(void *arg)
{
    long id = (long)arg;
    mio = (int)id * 100;
    for (int i = 0; i < GIRI; i++) {
        pthread_mutex_lock(&mu);
        contatore++;
        pthread_mutex_unlock(&mu);
        if (i % 4096 == 0)
            sched_yield();
    }
    mio += 1;
    return (void *)(long)mio;
}

static void *staffetta(void *arg)
{
    long id = (long)arg;
    for (int giro = 0; giro < 3; giro++) {
        pthread_mutex_lock(&mu);
        while (turno != id)
            pthread_cond_wait(&cv, &mu);
        printf("  staffetta: tocca al thread %ld\n", id);
        turno = (turno + 1) % N;
        pthread_cond_broadcast(&cv);
        pthread_mutex_unlock(&mu);
    }
    return NULL;
}

static void *dorme(void *arg)
{
    struct timespec t = { 0, 200 * 1000 * 1000 };
    nanosleep(&t, NULL);
    return arg;
}

int main(void)
{
    pthread_t t[N];
    void *ris;
    long somma_ris = 0;

    setvbuf(stdout, NULL, _IOLBF, 0);
    printf("processo e thread principale: %s\n",
           getpid() == (pid_t)syscall(SYS_gettid) ? "stesso numero" : "DIVERSI");
    for (long i = 0; i < N; i++)
        pthread_create(&t[i], NULL, somma, (void *)i);
    for (int i = 0; i < N; i++) {
        pthread_join(t[i], &ris);
        somma_ris += (long)ris;
    }
    printf("contatore con mutex: %ld (atteso %d)\n", contatore, N * GIRI);
    printf("valori per thread: %ld (atteso %d)\n", somma_ris, 100 * (0 + 1 + 2 + 3) + N);

    for (long i = 0; i < N; i++)
        pthread_create(&t[i], NULL, staffetta, (void *)i);
    for (int i = 0; i < N; i++)
        pthread_join(t[i], NULL);

    struct timespec a, b;
    clock_gettime(CLOCK_MONOTONIC, &a);
    for (long i = 0; i < N; i++)
        pthread_create(&t[i], NULL, dorme, (void *)i);
    for (int i = 0; i < N; i++)
        pthread_join(t[i], NULL);
    clock_gettime(CLOCK_MONOTONIC, &b);
    long ms = (b.tv_sec - a.tv_sec) * 1000 + (b.tv_nsec - a.tv_nsec) / 1000000;
    printf("4 thread che dormono 200 ms insieme: %s\n",
           ms >= 190 && ms < 500 ? "circa 200 ms" : "TEMPO SBAGLIATO");

    pthread_mutex_lock(&mu);
    struct timespec fino;
    clock_gettime(CLOCK_REALTIME, &fino);
    fino.tv_nsec += 100 * 1000 * 1000;
    if (fino.tv_nsec >= 1000000000) { fino.tv_sec++; fino.tv_nsec -= 1000000000; }
    int r = pthread_cond_timedwait(&cv, &mu, &fino);
    pthread_mutex_unlock(&mu);
    printf("attesa a tempo: %s\n", r != 0 ? "scaduta" : "SVEGLIATA?");
    printf("fine\n");
    return 0;
}
