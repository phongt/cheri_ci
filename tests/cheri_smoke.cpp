// Smoke test: threads, exceptions, atomics, POSIX shared memory, bounds check.
#include <atomic>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <new>
#include <stdexcept>
#include <thread>
#include <fcntl.h>
#include <signal.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

static void on_segv(int sig, siginfo_t *si, void *) {
  char msg[64];
  int n = std::snprintf(msg, sizeof msg, "SIGSEGV si_code=%d\n", si->si_code);
  if (n > 0) (void)write(2, msg, static_cast<size_t>(n));
  _exit(128 + sig);
}

/* call at the start of main() */
static void install_handler() {
  struct sigaction sa = {};
  sa.sa_sigaction = on_segv;
  sa.sa_flags = SA_SIGINFO;
  sigaction(SIGSEGV, &sa, nullptr);
}

static int failures = 0;
static void check(const char *name, bool ok) {
  std::printf("%-12s %s\n", name, ok ? "PASS" : "FAIL");
  if (!ok) ++failures;
}

static bool test_threads() {
  std::atomic<int> n{0};
  auto work = [&n] { for (int i = 0; i < 100000; ++i) n.fetch_add(1); };
  std::thread a(work), b(work);
  a.join(); b.join();
  return n.load() == 200000;
}

static bool test_exceptions() {
  try { throw std::runtime_error("boom"); }
  catch (const std::exception &e) { return std::strcmp(e.what(), "boom") == 0; }
  return false;
}

static bool test_shared_memory() {
  struct Msg { std::atomic<int> ready; int value; };
  const char *name = "/cheri_smoke";
  shm_unlink(name);
  int fd = shm_open(name, O_CREAT | O_EXCL | O_RDWR, 0600);
  if (fd < 0 || ftruncate(fd, sizeof(Msg)) != 0) return false;
  void *p = mmap(nullptr, sizeof(Msg), PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
  if (p == MAP_FAILED) return false;
  Msg *m = new (p) Msg{};
  std::fflush(stdout);
  pid_t pid = fork();
  if (pid < 0) return false;
  if (pid == 0) {
    m->value = 42;
    m->ready.store(1, std::memory_order_release);
    _exit(0);
  }
  int status = 0;
  waitpid(pid, &status, 0);
  bool ok = m->ready.load(std::memory_order_acquire) == 1 && m->value == 42;
  munmap(p, sizeof(Msg)); close(fd); shm_unlink(name);
  return ok;
}

// Deliberate bug: one byte past a heap buffer. Must fault on purecap.
static int overrun() {
  volatile std::size_t i = 64;
  volatile char *buf = static_cast<char *>(std::malloc(64));
  if (!buf) return 1;
  std::puts("writing out of bounds...");
  std::fflush(stdout);
  buf[i] = 'X';
#ifdef __CHERI_PURE_CAPABILITY__
  std::puts("FAIL: purecap capability bounds did not trap OOB write");
  return 1;
#else
  std::puts("EXPECTED: OOB write not trapped (undefined behavior on non-purecap AArch64 without purecap bounds)");
  return 0;
#endif
}

int main(int argc, char **argv) {
  install_handler();
  if (argc > 1 && std::strcmp(argv[1], "oob") == 0) return overrun();
  if (argc > 1 && std::strcmp(argv[1], "segv") == 0) {
    *(volatile int *)0 = 0;
    return 1;
  }
#ifdef __CHERI_PURE_CAPABILITY__
  check("purecap", sizeof(void *) == 16);
#else
  check("aarch64", sizeof(void *) == 8);
#endif
  check("threads", test_threads());
  check("exceptions", test_exceptions());
  check("shared_mem", test_shared_memory());
  return failures ? 1 : 0;
}
