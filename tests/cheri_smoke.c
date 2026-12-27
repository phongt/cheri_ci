/* C smoke test for minimal CHERI Linux: threads, atomics, shared memory, bounds. */
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

static atomic_int counter;
static int failures;

static void check(const char *name, int ok) {
    printf("%-10s %s\n", name, ok ? "PASS" : "FAIL");
    if (!ok) failures++;
}

static void *work(void *arg) {
    (void)arg;
    for (int i = 0; i < 100000; i++) atomic_fetch_add(&counter, 1);
    return NULL;
}

static int test_threads(void) {
    pthread_t a, b;
    if (pthread_create(&a, NULL, work, NULL)) return 0;
    if (pthread_create(&b, NULL, work, NULL)) return 0;
    pthread_join(a, NULL);
    pthread_join(b, NULL);
    return atomic_load(&counter) == 200000;
}

/* Anonymous shared mapping, so /dev/shm is not needed. */
static int test_shared_memory(void) {
    int *p = mmap(NULL, sizeof *p, PROT_READ | PROT_WRITE,
                  MAP_SHARED | MAP_ANONYMOUS, -1, 0);
    if (p == MAP_FAILED) return 0;
    fflush(stdout);
    pid_t pid = fork();
    if (pid < 0) return 0;
    if (pid == 0) { *p = 42; _exit(0); }
    waitpid(pid, NULL, 0);
    return *p == 42;
}

int main(int argc, char **argv) {
    if (argc > 1 && strcmp(argv[1], "oob") == 0) {
        volatile size_t i = 64;
        volatile char *buf = malloc(64);
        if (!buf) return 1;
        puts("writing out of bounds...");
        fflush(stdout);
        buf[i] = 'X';
        puts("FAIL: write was not stopped");
        return 1;
    }
#ifdef __CHERI_PURE_CAPABILITY__
    check("purecap", sizeof(void *) == 16);
#else
    check("purecap", 0);
#endif
    check("threads", test_threads());
    check("shared_mem", test_shared_memory());
    return failures != 0;
}
