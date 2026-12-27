// SPDX-License-Identifier: MIT
// failalloc.c - preloaded by t/failalloc.sh: the FAILALLOC_N-th allocation made from one of the address ranges
// FAILALLOC_AT ("lo-hi lo-hi ...", hexadecimal, as nm prints them) of the main program fails, in the first process that is
// started with these variables (FAILALLOC_IN=NAME: the first that has the variable NAME too) and in none it starts. A byte
// goes to the file FAILALLOC_HIT when it does. glibc only
//   FAILALLOC_RUN=K   the K-1 of them after it, in the same thread, fail too (Lua collects garbage and tries again)
//   FAILALLOC_OUT     more ranges: an allocation counts only when none of them is among its callers
//   FAILALLOC_UNDER   more ranges: it counts only when one of them is among its callers
//   FAILALLOC_GUARD=1 each of these allocations ends at a page that cannot be written: past its end is a crash
// FAULT=NAME breaks one other thing, in every process: a write of a strand's result (result-full: ENOSPC, result-cut:
// half of it is written and all of it reported, result-damage: another first byte, result-none: the process exits
// with 0 instead), the read of a strand's state (state-read: EIO, state-short: it ends at the half), a stream for standard
// output (stream: ENOMEM, twice), the clone for a large file of the runtime's (clone-refused: EPERM, clone-full: EAGAIN),
// the seal that says a result is whole (seal: EACCES), the look at a process that waitid(2) has just told stopped
// (stop-end: not yet, and it returns when the process has ended, as when a KILL comes between the two).
// FAULT=limit breaks nothing: FAILALLOC_HIT gets an x when a process sets its own file size limit, a c when a child that
// is not a program yet raises its own to the hard one; limit-signal: that child also gets a USR1 then
// A program compiled with _FORTIFY_SOURCE (the default of some distributions' gcc, and of DSH_HARDEN=1) calls the checked
// variant of a function that has one, __NAME_chk: each is replaced beside the plain name, and t/failalloc.sh compares the
// names with the C library's. This file is compiled without the checks
#undef _FORTIFY_SOURCE
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <execinfo.h>
#include <fcntl.h>
#include <link.h>
#include <malloc.h>
#include <sched.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
extern void *__libc_malloc(size_t), *__libc_calloc(size_t, size_t), *__libc_realloc(void *, size_t);
extern void __libc_free(void *);
typedef struct {
  unsigned long lo, hi;
} Range;
typedef struct {
  Range r[32];
  int n;
} Ranges;
static Ranges at, out, under;
static int nth, run = 1, guard;
static atomic_int seen;
static const char *mark, *fault = "";
static pid_t self;
static __thread int busy, more;
static int mainprog(struct dl_phdr_info *i, size_t n, void *base) {
  (void)n;
  *(unsigned long *)base = i->dlpi_addr;
  return 1;
}
static void ranges(Ranges *t, const char *p, unsigned long base) {
  while (p && *p && t->n < 32) {
    char *e;
    t->r[t->n].lo = base + strtoul(p, &e, 16);
    if (*e != '-')
      break;
    t->r[t->n++].hi = base + strtoul(e + 1, &e, 16);
    p = e;
  }
}
static int inside(const Ranges *t, const void *a) {
  unsigned long x = (unsigned long)a;
  for (int i = 0; i < t->n; i++)
    if (x >= t->r[i].lo && x < t->r[i].hi)
      return 1;
  return 0;
}
__attribute__((constructor)) static void start(void) {
  const char *n = getenv("FAILALLOC_N"), *p = getenv("FAILALLOC_AT"), *k = getenv("FAILALLOC_RUN");
  unsigned long base = 0;
  void *f[2];
  mark = getenv("FAILALLOC_HIT");
  if (getenv("FAULT"))
    fault = getenv("FAULT");
  self = getpid();
  if (!n || !p || !mark)
    return;
  const char *in = getenv("FAILALLOC_IN");
  if (in && *in && !getenv(in))
    return;
  dl_iterate_phdr(mainprog, &base);
  ranges(&out, getenv("FAILALLOC_OUT"), base);
  ranges(&under, getenv("FAILALLOC_UNDER"), base);
  if (out.n || under.n)
    backtrace(f, 2); // it loads a library the first time
  if (k)
    run = atoi(k);
  guard = getenv("FAILALLOC_GUARD") != 0;
  ranges(&at, p, base);
  nth = atoi(n);
  unsetenv("FAILALLOC_N"); // not in the programs it starts
}
static void note(const char *c) {
  int f = open(mark, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0600);
  ssize_t w = write(f, c, 1);
  (void)w;
  close(f);
}
static void hit(void) {
  note("x");
}
static int counts(void) { // by its callers
  if (!out.n && !under.n)
    return 1;
  void *f[400];
  int n = backtrace(f, 400), u = !under.n;
  for (int i = 0; i < n; i++) {
    if (inside(&out, f[i]))
      return 0;
    u |= inside(&under, f[i]);
  }
  return u;
}
static int fails(const void *caller) {
  if (busy || !at.n || !inside(&at, caller))
    return 0;
  busy = 1;
  int f = counts();
  if (f && more > 0)
    more--;
  else if (f && (f = atomic_fetch_add(&seen, 1) + 1 == nth)) {
    hit();
    more = run - 1;
  }
  busy = 0;
  if (f)
    errno = ENOMEM;
  return f;
}
// guarded blocks: whole pages, then one without access; the block ends where that begins, to 8 bytes
static struct {
  char *p, *map;
  size_t n, len;
} held[1024];
static atomic_flag holding = ATOMIC_FLAG_INIT;
static void *hold(size_t n) {
  size_t body = (n + 4095) & ~(size_t)4095;
  char *m = mmap(0, body + 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  if (m == MAP_FAILED || mprotect(m + body, 4096, PROT_NONE))
    return 0;
  while (atomic_flag_test_and_set(&holding))
    ;
  int i = 0;
  while (i < 1023 && held[i].p)
    i++;
  held[i].p = m + body - ((n + 7) & ~(size_t)7);
  held[i].map = m;
  held[i].n = n;
  held[i].len = body + 4096;
  atomic_flag_clear(&holding);
  return held[i].p;
}
// p's size when it is a guarded block (drop: and it goes), else -1
static long guarded(void *p, int drop) {
  long n = -1;
  if (!guard || !p)
    return n;
  while (atomic_flag_test_and_set(&holding))
    ;
  for (int i = 0; i < 1024 && n < 0; i++)
    if (held[i].p == p) {
      n = (long)held[i].n;
      if (drop) {
        munmap(held[i].map, held[i].len);
        held[i].p = 0;
      }
    }
  atomic_flag_clear(&holding);
  return n;
}
void *malloc(size_t n) {
  const void *c = __builtin_return_address(0);
  return fails(c) ? 0 : guard && inside(&at, c) ? hold(n) : __libc_malloc(n);
}
void *calloc(size_t n, size_t z) {
  return fails(__builtin_return_address(0)) ? 0 : __libc_calloc(n, z);
}
void *realloc(void *p, size_t n) {
  const void *c = __builtin_return_address(0);
  if (fails(c))
    return 0;
  long o = guarded(p, 0);
  if (o < 0 && !(guard && inside(&at, c)))
    return __libc_realloc(p, n);
  char *q = guard && inside(&at, c) ? hold(n) : __libc_malloc(n);
  if (!q)
    return 0;
  if (p)
    memcpy(q, p, o >= 0 && (size_t)o < n ? (size_t)o : o >= 0 || malloc_usable_size(p) > n ? n : malloc_usable_size(p));
  free(p);
  return q;
}
void free(void *p) {
  if (guarded(p, 1) < 0)
    __libc_free(p);
}
static char *copy(const char *s, size_t n) {
  char *d = __libc_malloc(n + 1);
  if (d) {
    memcpy(d, s, n);
    d[n] = 0;
  }
  return d;
}
char *strdup(const char *s) {
  return fails(__builtin_return_address(0)) ? 0 : copy(s, strlen(s));
}
char *strndup(const char *s, size_t n) {
  return fails(__builtin_return_address(0)) ? 0 : copy(s, strnlen(s, n));
}

// ---- FAULT
static int is(const char *name) {
  return !strcmp(fault, name);
}
// descriptor fd is the anonymous file of this name
static int memfile(int fd, const char *name) {
  char p[64], b[64], want[64];
  snprintf(p, sizeof p, "/proc/thread-self/fd/%d", fd);
  ssize_t n = readlink(p, b, sizeof b - 1);
  b[n > 0 ? n : 0] = 0;
  snprintf(want, sizeof want, "/memfd:%s (deleted)", name);
  return !strcmp(b, want);
}
ssize_t pwrite(int fd, const void *p, size_t n, off_t o) {
  if (!strncmp(fault, "result-", 7) && n && memfile(fd, "dsh-result")) {
    hit();
    if (is("result-none"))
      _exit(0);
    if (is("result-cut"))
      return syscall(SYS_pwrite64, fd, p, n / 2, o) < 0 ? -1 : (ssize_t)n;
    if (is("result-damage"))
      return syscall(SYS_pwrite64, fd, "w", 1, o) == 1 && syscall(SYS_pwrite64, fd, (const char *)p + 1, n - 1, o + 1) >= 0
                 ? (ssize_t)n
                 : -1;
    errno = ENOSPC;
    return -1;
  }
  return syscall(SYS_pwrite64, fd, p, n, o);
}
ssize_t pread(int fd, void *p, size_t n, off_t o) {
  if (is("state-short") && memfile(fd, "dsh")) {
    off_t half = lseek(fd, 0, SEEK_END) / 2;
    hit();
    if (o >= half)
      return 0;
    if ((off_t)n > half - o)
      n = (size_t)(half - o);
  }
  if (is("state-read") && memfile(fd, "dsh")) {
    hit();
    errno = EIO;
    return -1;
  }
  return syscall(SYS_pread64, fd, p, n, o);
}
ssize_t __pread_chk(int fd, void *p, size_t n, off_t o, size_t room) {
  if (n > room)
    abort(); // as the C library does
  return pread(fd, p, n, o);
}
// (the names for files compiled with _FILE_OFFSET_BITS=64)
ssize_t pwrite64(int fd, const void *p, size_t n, off64_t o) __attribute__((alias("pwrite")));
ssize_t pread64(int fd, void *p, size_t n, off64_t o) __attribute__((alias("pread")));
ssize_t __pread64_chk(int fd, void *p, size_t n, off64_t o, size_t room) __attribute__((alias("__pread_chk")));
static __thread pid_t stopped;
// stop-end: the look at the process told stopped sees nothing yet, and returns when it has ended
static int lookstopped(pid_t p) {
  siginfo_t i = {0};
  if (!stopped || p != stopped)
    return 0;
  stopped = 0;
  if (!syscall(SYS_waitid, P_PID, p, &i, WEXITED | WNOWAIT, 0) && i.si_pid == p)
    hit();
  return 1;
}
int waitid(idtype_t t, id_t id, siginfo_t *i, int o) {
  if (t == P_PID && lookstopped((pid_t)id)) {
    i->si_pid = 0;
    return 0;
  }
  int r = (int)syscall(SYS_waitid, t, id, i, o, 0);
  stopped = !r && t == P_ALL && is("stop-end") && i->si_code == CLD_STOPPED ? i->si_pid : 0;
  return r;
}
pid_t wait4(pid_t p, int *st, int o, struct rusage *u) {
  return lookstopped(p) ? 0 : (pid_t)syscall(SYS_wait4, p, st, o, u);
}
static __thread int nostream;
FILE *fdopen(int fd, const char *m) {
  FILE *(*real)(int, const char *) = (FILE * (*)(int, const char *)) dlsym(RTLD_NEXT, "fdopen");
  if (fd != 1 || !is("stream"))
    return real(fd, m);
  hit();
  nostream = 1;
  errno = ENOMEM;
  return 0;
}
FILE *fopencookie(void *c, const char *m, cookie_io_functions_t f) {
  FILE *(*real)(void *, const char *, cookie_io_functions_t) =
      (FILE * (*)(void *, const char *, cookie_io_functions_t)) dlsym(RTLD_NEXT, "fopencookie");
  if (!nostream)
    return real(c, m, f);
  nostream = 0;
  errno = ENOMEM;
  return 0;
}
// (a child that shares our memory has a process id of its own, and limits of its own)
int setrlimit(__rlimit_resource_t r, const struct rlimit *l) {
  if (!strncmp(fault, "limit", 5) && r == RLIMIT_FSIZE) {
    if (getpid() == self)
      hit();
    else if (l->rlim_cur == l->rlim_max) {
      note("c");
      if (is("limit-signal"))
        kill(getpid(), SIGUSR1);
    }
  }
  return (int)syscall(SYS_prlimit64, 0, r, l, 0);
}
// (the program calls one or the other, by the flags a file is compiled with)
int fcntl64(int fd, int cmd, ...) {
  va_list v;
  va_start(v, cmd);
  void *a = va_arg(v, void *);
  va_end(v);
  if (cmd == F_ADD_SEALS && is("seal") && memfile(fd, "dsh-result")) {
    hit();
    errno = EACCES;
    return -1;
  }
  return (int)syscall(SYS_fcntl, fd, cmd, a);
}
int fcntl(int fd, int cmd, ...) __attribute__((alias("fcntl64")));
int clone(int (*f)(void *), void *stk, int flags, void *a, ...) {
  int (*real)(int (*)(void *), void *, int, void *, ...) =
      (int (*)(int (*)(void *), void *, int, void *, ...))dlsym(RTLD_NEXT, "clone");
  if (!is("clone-refused") && !is("clone-full"))
    return real(f, stk, flags, a);
  hit();
  errno = is("clone-full") ? EAGAIN : EPERM;
  return -1;
}
