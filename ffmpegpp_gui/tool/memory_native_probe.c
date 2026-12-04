// Linux-only diagnostic preload. Never linked into or shipped with the app.
// glibc counters cover arenas + large malloc mappings, not all native RSS.
#define _GNU_SOURCE
#include <malloc.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <fcntl.h>
#include <time.h>
#include <unistd.h>
#include <string.h>
static pthread_t sampler;
static atomic_int running = 0;
static int descriptor = -1;
static void* sample(void* unused) {
  (void)unused;
  while (atomic_load(&running)) {
    struct mallinfo2 m = mallinfo2();
    struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t);
    char line[384];
    int n = snprintf(line, sizeof(line), "{\"monotonicSeconds\":%.6f,\"pid\":%ld,\"arenaUsed\":%zu,\"largeMallocMappings\":%zu,\"arenaFree\":%zu,\"arenaCapacity\":%zu}\n",
      t.tv_sec + t.tv_nsec / 1e9, (long)getpid(), m.uordblks, m.hblkhd, m.fordblks, m.arena);
    if (n > 0 && n < (int)sizeof(line)) { (void)write(descriptor, line, (size_t)n); }
    struct timespec delay = {1, 0}; nanosleep(&delay, NULL);
  }
  return NULL;
}
__attribute__((constructor)) static void start(void) {
  char executable[1024];
  ssize_t length = readlink("/proc/self/exe", executable, sizeof(executable) - 1);
  if (length <= 0) return;
  executable[length] = 0;
  const char* basename = strrchr(executable, '/');
  if (!basename || strcmp(basename + 1, "ffmpegpp_gui")) return;
  const char* directory = getenv("FFPP_MEMORY_NATIVE_DIR");
  if (!directory || !*directory) return;
  char path[1024];
  int n = snprintf(path, sizeof(path), "%s/native-%ld.jsonl", directory, (long)getpid());
  if (n <= 0 || n >= (int)sizeof(path)) return;
  descriptor = open(path, O_CREAT | O_APPEND | O_WRONLY | O_CLOEXEC, 0600);
  if (descriptor < 0) return;
  atomic_store(&running, 1);
  if (pthread_create(&sampler, NULL, sample, NULL)) { atomic_store(&running, 0); close(descriptor); descriptor = -1; }
}
__attribute__((destructor)) static void stop(void) {
  if (!atomic_exchange(&running, 0)) return;
  pthread_join(sampler, NULL); close(descriptor);
}
