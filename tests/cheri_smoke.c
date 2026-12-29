/* C smoke test for minimal CHERI Linux: threads, atomics, shared memory, bounds. */
#define _GNU_SOURCE
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

static void on_segv(int sig, siginfo_t *si, void *ctx) {
    (void)ctx;
    char msg[64];
    int n = snprintf(msg, sizeof msg, "SIGSEGV si_code=%d\n", si->si_code);
    if (n > 0) (void)write(2, msg, (size_t)n);
    _exit(128 + sig);
}

/* call at the start of main() */
static void install_handler(void) {
    struct sigaction sa = {0};
    sa.sa_sigaction = on_segv;
    sa.sa_flags = SA_SIGINFO;
    sigaction(SIGSEGV, &sa, NULL);
}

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
    install_handler();
    if (argc > 1 && strcmp(argv[1], "oob") == 0) {
        volatile size_t i = 64;
        volatile char *buf = malloc(64);
        if (!buf) return 1;
        puts("writing out of bounds...");
        fflush(stdout);
        buf[i] = 'X';
#ifdef __CHERI_PURE_CAPABILITY__
        puts("FAIL: purecap capability bounds did not trap OOB write");
        return 1;
#else
        puts("EXPECTED: OOB write not trapped (undefined behavior on non-purecap AArch64 without purecap bounds)");
        return 0;
#endif
    }
    if (argc > 1 && strcmp(argv[1], "segv") == 0) {
        *(volatile int *)0 = 0;
        return 1;
    }
#ifdef __CHERI_PURE_CAPABILITY__
    check("purecap", sizeof(void *) == 16);
#else
    check("aarch64", sizeof(void *) == 8);
#endif
    check("threads", test_threads());
    check("shared_mem", test_shared_memory());
    return failures != 0;
}
