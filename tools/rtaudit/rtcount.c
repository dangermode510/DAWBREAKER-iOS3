/* Counts heap allocations and waiting mutex locks made by a thread while it is "armed"
 * (the audio render under test). Preloaded into the check's process; glibc only. */
#define _GNU_SOURCE
#include <stddef.h>
#include <pthread.h>
#include <dlfcn.h>
#include <stdatomic.h>
#include <execinfo.h>
#include <stdlib.h>
#include <unistd.h>

extern void *__libc_malloc(size_t);
extern void *__libc_calloc(size_t, size_t);
extern void *__libc_realloc(void *, size_t);
extern void *__libc_memalign(size_t, size_t);

static __thread int armed = 0;
static __thread int tracing = 0;
static atomic_long traced = 0;
/* RT_TRACE=n: print the call stack of the first n allocations made while armed. */
static void trace(void) {
    static long limit = -1;
    if (limit < 0) { const char *e = getenv("RT_TRACE"); limit = e ? atol(e) : 0; }
    if (tracing || atomic_load(&traced) >= limit) return;
    tracing = 1; armed = 0;
    atomic_fetch_add(&traced, 1);
    void *frames[24];
    int n = backtrace(frames, 24);
    if (write(2, "--- allocation\n", 15) < 0) return;
    backtrace_symbols_fd(frames, n, 2);
    armed = 1; tracing = 0;
}
static atomic_long allocs = 0, locks = 0;

void rtcount_arm(int on) { armed = on; }
long rtcount_allocs(void) { return atomic_load(&allocs); }
long rtcount_locks(void) { return atomic_load(&locks); }

void *malloc(size_t n) { if (armed) { atomic_fetch_add(&allocs, 1); trace(); } return __libc_malloc(n); }
void *calloc(size_t a, size_t b) { if (armed) atomic_fetch_add(&allocs, 1); return __libc_calloc(a, b); }
void *realloc(void *p, size_t n) { if (armed) atomic_fetch_add(&allocs, 1); return __libc_realloc(p, n); }
int posix_memalign(void **out, size_t align, size_t n) {
    if (armed) atomic_fetch_add(&allocs, 1);
    void *p = __libc_memalign(align, n);
    if (!p) return 12;
    *out = p; return 0;
}
void *aligned_alloc(size_t align, size_t n) { if (armed) atomic_fetch_add(&allocs, 1); return __libc_memalign(align, n); }

typedef int (*lock_fn)(pthread_mutex_t *);
int pthread_mutex_lock(pthread_mutex_t *m) {
    static lock_fn real = 0;
    if (!real) real = (lock_fn)dlsym(RTLD_NEXT, "pthread_mutex_lock");
    if (armed) atomic_fetch_add(&locks, 1);
    return real(m);
}
