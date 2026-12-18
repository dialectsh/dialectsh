// SPDX-License-Identifier: MIT
// driver.c - a small coverage-guided fuzz driver for gcc, where libFuzzer is not available (clang links its own
// libFuzzer instead and this file is left out). The code under test is compiled with
// -fsanitize-coverage=trace-pc,trace-cmp; this file is not, and keeps an edge map, the values compared and the
// byte strings compared (through the sanitizer's memcmp/strcmp hooks) to steer the mutations. MIT
//
// usage: fuzz_NAME [options] PATH...     PATH: corpus directories or files
//   (no -t)    replay: run every file once; exit 0 when none crashed
//   -t SECS    fuzz for SECS seconds from PATH; inputs that reach new code go to -o DIR (default: none kept)
//   -o DIR     where new inputs go          -a DIR   where crash-*, timeout-* go (default .)
//   -m BYTES   longest input (default 4096) -T SECS  one input's time limit (default 10)
//   -s SEED    random seed                  -d FILE  dictionary (AFL/libFuzzer format: one "token" per line)
//   -F         every input in a forked child (also when the target defines fuzz_fork = 1): for code that ends with
//              _exit or keeps state; the edge map is shared memory. A timeout there is not a crash when the target
//              defines fuzz_timeouts_ok = 1 (a program may loop on purpose)
//   -M FILE    minimise a crashing input (forked runs) into FILE.min
// Exit status: 0 done, 1 a crash or timeout found (its input written), 2 usage.
#define _GNU_SOURCE
#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

int LLVMFuzzerTestOneInput(const uint8_t *d, size_t n);
__attribute__((weak)) int LLVMFuzzerInitialize(int *argc, char ***argv);
__attribute__((weak)) int fuzz_fork, fuzz_timeouts_ok;
void __sanitizer_set_death_callback(void (*cb)(void));

// the sanitizers' defaults: a crash exits 86 (a forked child's status tells it from the target's own), an RSS cap
// stands in for ulimit -v, which ASan's address space cannot live under; FUZZ_RSS_MB changes it (run.sh)
const char *__asan_default_options(void) {
  return "exitcode=86:hard_rss_limit_mb=2048:max_allocation_size_mb=1024:allocator_may_return_null=1:detect_leaks=1:handle_abort=1";
}
const char *__ubsan_default_options(void) {
  return "halt_on_error=1:print_stacktrace=1:exitcode=86";
}

// ---- coverage: edges as hashed (previous block, this block) pairs; hit counts in AFL's buckets
#define MAPN (1u << 16)
static uint8_t map0[MAPN], virgin[MAPN];
static uint8_t *map = map0;
static __thread uintptr_t prevloc;
static volatile int on; // the target runs: the hooks record
__attribute__((no_sanitize_address)) void __sanitizer_cov_trace_pc(void) {
  uintptr_t c = ((uintptr_t)__builtin_return_address(0) * 0x9E3779B97F4A7C15ULL) >> 48;
  map[(c ^ prevloc) & (MAPN - 1)]++;
  prevloc = c >> 1;
}

// ---- values compared (trace-cmp) and strings compared (memcmp & co.): tokens for the mutator
#define TORC 1024
typedef struct {
  uint64_t a, b;
  int w;
} Cmp;
static Cmp torc0[TORC], *torc = torc0;
static void cmp(uint64_t a, uint64_t b, int w) {
  if (!on || a == b)
    return;
  unsigned i = (unsigned)((a * 31) ^ (b * 7) ^ (b >> 17)) % TORC;
  torc[i].a = a;
  torc[i].b = b;
  torc[i].w = w;
}
void __sanitizer_cov_trace_cmp2(uint16_t a, uint16_t b) {
  cmp(a, b, 2);
}
void __sanitizer_cov_trace_cmp4(uint32_t a, uint32_t b) {
  cmp(a, b, 4);
}
void __sanitizer_cov_trace_cmp8(uint64_t a, uint64_t b) {
  cmp(a, b, 8);
}
void __sanitizer_cov_trace_cmp1(uint8_t a, uint8_t b) {
  (void)a;
  (void)b;
}
void __sanitizer_cov_trace_const_cmp1(uint8_t a, uint8_t b) {
  cmp(a, b, 1);
}
void __sanitizer_cov_trace_const_cmp2(uint16_t a, uint16_t b) {
  cmp(a, b, 2);
}
void __sanitizer_cov_trace_const_cmp4(uint32_t a, uint32_t b) {
  cmp(a, b, 4);
}
void __sanitizer_cov_trace_const_cmp8(uint64_t a, uint64_t b) {
  cmp(a, b, 8);
}
void __sanitizer_cov_trace_switch(uint64_t v, uint64_t *c) {
  for (uint64_t i = 0; i < c[0] && i < 64; i++)
    cmp(v, c[2 + i], (int)(c[1] / 8));
}
void __sanitizer_cov_trace_cmpf(float a, float b) {
  (void)a;
  (void)b;
}
void __sanitizer_cov_trace_cmpd(double a, double b) {
  (void)a;
  (void)b;
}
#define DICTN 4096
#define TOKMAX 64
typedef struct {
  uint8_t n, s[TOKMAX];
} Tok;
static Tok udict[DICTN], adict0[DICTN], *adict = adict0;
static unsigned nud; // the user's dictionary; tokens seen in comparisons
static void tok(const void *p, size_t n) {
  if (!on || n < 2)
    return;
  if (n > TOKMAX)
    n = TOKMAX;
  unsigned h = 2166136261u;
  for (size_t i = 0; i < n; i++)
    h = (h ^ ((const uint8_t *)p)[i]) * 16777619u;
  Tok *t = &adict[h % DICTN];
  t->n = (uint8_t)n;
  memcpy(t->s, p, n);
}
void __sanitizer_weak_hook_memcmp(void *pc, const void *a, const void *b, size_t n, int r) {
  (void)pc;
  if (r) {
    tok(a, n);
    tok(b, n);
  }
}
void __sanitizer_weak_hook_strncmp(void *pc, const char *a, const char *b, size_t n, int r) {
  (void)pc;
  if (r) {
    tok(a, strnlen(a, n));
    tok(b, strnlen(b, n));
  }
}
void __sanitizer_weak_hook_strcmp(void *pc, const char *a, const char *b, int r) {
  (void)pc;
  if (r) {
    tok(a, strlen(a));
    tok(b, strlen(b));
  }
}
void __sanitizer_weak_hook_strncasecmp(void *pc, const char *a, const char *b, size_t n, int r) {
  __sanitizer_weak_hook_strncmp(pc, a, b, n, r);
}
void __sanitizer_weak_hook_strcasecmp(void *pc, const char *a, const char *b, int r) {
  __sanitizer_weak_hook_strcmp(pc, a, b, r);
}
void __sanitizer_weak_hook_strstr(void *pc, const char *a, const char *b, char *r) {
  (void)pc;
  (void)a;
  if (!r)
    tok(b, strlen(b));
}
void __sanitizer_weak_hook_memmem(void *pc, const void *a, size_t an, const void *b, size_t bn, void *r) {
  (void)pc;
  (void)a;
  (void)an;
  if (!r)
    tok(b, bn);
}

// ---- the corpus
typedef struct {
  uint8_t *d;
  size_t n;
} In;
static In *corp;
static size_t ncorp, ccorp;
static void add(const uint8_t *d, size_t n) {
  if (ncorp == ccorp) {
    ccorp = ccorp ? ccorp * 2 : 256;
    corp = realloc(corp, ccorp * sizeof *corp);
    if (!corp)
      abort();
  }
  corp[ncorp].d = malloc(n ? n : 1);
  if (!corp[ncorp].d)
    abort();
  memcpy(corp[ncorp].d, d, n);
  corp[ncorp++].n = n;
}
static uint64_t hash(const uint8_t *d, size_t n) {
  uint64_t h = 1469598103934665603ULL;
  for (size_t i = 0; i < n; i++)
    h = (h ^ d[i]) * 1099511628211ULL;
  return h;
}
static int save(const char *dir, const char *pre, const uint8_t *d, size_t n) {
  char p[4096];
  snprintf(p, sizeof p, "%s/%s%016llx", dir, pre, (unsigned long long)hash(d, n));
  int fd = open(p, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
  if (fd < 0)
    return -1;
  size_t o = 0;
  while (o < n) {
    ssize_t w = write(fd, d + o, n - o);
    if (w <= 0)
      break;
    o += (size_t)w;
  }
  close(fd);
  if (*pre)
    fprintf(stderr, "fuzz: input written to %s (%zu bytes)\n", p, n);
  return 0;
}
static uint8_t *slurp(const char *p, size_t *n, size_t max) {
  int fd = open(p, O_RDONLY | O_CLOEXEC);
  if (fd < 0)
    return NULL;
  struct stat s;
  if (fstat(fd, &s) || !S_ISREG(s.st_mode)) {
    close(fd);
    return NULL;
  }
  size_t z = (size_t)s.st_size;
  if (max && z > max)
    z = max;
  uint8_t *b = malloc(z ? z : 1);
  size_t o = 0;
  while (b && o < z) {
    ssize_t r = read(fd, b + o, z - o);
    if (r <= 0)
      break;
    o += (size_t)r;
  }
  close(fd);
  *n = o;
  return b;
}
static int cmpstr(const void *a, const void *b) {
  return strcmp(*(char *const *)a, *(char *const *)b);
}
// every regular file of a path (a directory's in name order)
static void walk(const char *p, void (*fn)(const char *)) {
  struct stat s;
  if (stat(p, &s)) {
    fprintf(stderr, "fuzz: %s: %s\n", p, strerror(errno));
    return;
  }
  if (!S_ISDIR(s.st_mode)) {
    fn(p);
    return;
  }
  DIR *d = opendir(p);
  if (!d)
    return;
  char **v = NULL;
  size_t k = 0;
  struct dirent *e;
  while ((e = readdir(d))) {
    if (e->d_name[0] == '.')
      continue;
    v = realloc(v, (k + 1) * sizeof *v);
    if (asprintf(&v[k], "%s/%s", p, e->d_name) < 0)
      abort();
    k++;
  }
  closedir(d);
  if (k)
    qsort(v, k, sizeof *v, cmpstr);
  for (size_t i = 0; i < k; i++) {
    fn(v[i]);
    free(v[i]);
  }
  free(v);
}
static void loaddict(const char *p) {
  size_t n;
  char *b = (char *)slurp(p, &n, 1 << 20);
  if (!b) {
    fprintf(stderr, "fuzz: dictionary %s: %s\n", p, strerror(errno));
    exit(2);
  }
  for (size_t i = 0; i < n && nud < DICTN;) {
    size_t e = i;
    while (e < n && b[e] != '\n')
      e++;
    char *q = memchr(b + i, '"', e - i);
    Tok t = {0};
    if (q && b[i] != '#')
      for (q++; q < b + e && *q != '"' && t.n < TOKMAX; q++) {
        if (*q == '\\' && q + 1 < b + e) {
          q++;
          if (*q == 'x' && q + 2 < b + e) {
            char h[3] = {q[1], q[2], 0};
            t.s[t.n++] = (uint8_t)strtol(h, NULL, 16);
            q += 2;
          } else
            t.s[t.n++] = (uint8_t)*q;
        } else
          t.s[t.n++] = (uint8_t)*q;
      }
    if (t.n)
      udict[nud++] = t;
    i = e + 1;
  }
  free(b);
}

// ---- running one input
static const char *artdir = ".";
static int tlimit = 10, forked;
static const uint8_t *cur;
static size_t curn;
static void ondeath(void) {
  if (cur && !forked)
    save(artdir, "crash-", cur, curn);
}
static void onalarm(int s) {
  (void)s;
  static const char m[] = "fuzz: one input ran past its time limit\n";
  if (write(2, m, sizeof m - 1) < 0) {
  }
  if (cur)
    save(artdir, "timeout-", cur, curn);
  _exit(1);
}
// 0 ran, 1 crashed (sanitizer, signal), 2 timed out
static int exec1(const uint8_t *d, size_t n) {
  uint8_t *c = malloc(n ? n : 1);
  if (!c)
    abort();
  memcpy(c, d, n); // exactly n bytes: a read past them is seen
  memset(map, 0, MAPN);
  prevloc = 0;
  cur = c;
  curn = n;
  int r = 0;
  if (!forked) {
    alarm((unsigned)tlimit);
    on = 1;
    LLVMFuzzerTestOneInput(c, n);
    on = 0;
    alarm(0);
  } else {
    fflush(0);
    pid_t p = fork();
    if (p < 0) {
      perror("fuzz: fork");
      exit(2);
    }
    if (!p) {
      on = 1;
      LLVMFuzzerTestOneInput(c, n);
      _exit(0);
    }
    int pf = (int)syscall(SYS_pidfd_open, p, 0), st = 0;
    struct pollfd q = {pf, POLLIN, 0};
    if (pf < 0 || poll(&q, 1, tlimit * 1000) == 0) {
      kill(p, SIGKILL);
      r = 2;
    }
    if (pf >= 0)
      close(pf);
    while (waitpid(p, &st, 0) < 0 && errno == EINTR) {
    }
    if (r != 2 && ((WIFSIGNALED(st) && WTERMSIG(st) != SIGKILL) || (WIFEXITED(st) && WEXITSTATUS(st) == 86)))
      r = 1;
    if (r == 2 && fuzz_timeouts_ok)
      r = 0;
  }
  cur = NULL;
  free(c);
  return r;
}
static const uint8_t bucket[256] = {
    0, 1, 2, 4, 8, 8, 8, 8, [8 ... 15] = 16, [16 ... 31] = 32, [32 ... 127] = 64, [128 ... 255] = 128};
// new edges or new hit-count buckets since the start: merged into virgin
static int newcov(void) {
  int nw = 0;
  uint64_t *w = (uint64_t *)map;
  for (size_t i = 0; i < MAPN / 8; i++)
    if (w[i])
      for (size_t j = i * 8; j < i * 8 + 8; j++) {
        uint8_t b = bucket[map[j]];
        if (b & ~virgin[j]) {
          virgin[j] |= b;
          nw = 1;
        }
      }
  return nw;
}
static size_t edges(void) {
  size_t k = 0;
  for (size_t i = 0; i < MAPN; i++)
    k += virgin[i] != 0;
  return k;
}

// ---- mutations
static uint64_t rs = 88172645463325252ULL;
static uint64_t rnd64(void) {
  rs ^= rs << 13;
  rs ^= rs >> 7;
  rs ^= rs << 17;
  return rs;
}
static size_t rnd(size_t n) {
  return n ? (size_t)(rnd64() % n) : 0;
}
static const int64_t interesting[] = {0,
                                      1,
                                      -1,
                                      2,
                                      7,
                                      8,
                                      16,
                                      32,
                                      64,
                                      100,
                                      127,
                                      128,
                                      255,
                                      256,
                                      512,
                                      1000,
                                      1024,
                                      4096,
                                      32767,
                                      32768,
                                      65535,
                                      65536,
                                      0x7fffffff,
                                      0x80000000LL,
                                      0xffffffffLL,
                                      0x7fffffffffffffffLL};
static size_t ins(uint8_t *d, size_t n, size_t max, size_t at, const uint8_t *s, size_t k) {
  if (n + k > max)
    k = max - n;
  if (!k)
    return n;
  memmove(d + at + k, d + at, n - at);
  memcpy(d + at, s, k);
  return n + k;
}
static void put(uint8_t *d, size_t n, size_t at, uint64_t v, int w, int be) {
  for (int i = 0; i < w && at + i < n; i++)
    d[at + i] = (uint8_t)(be ? v >> (8 * (w - 1 - i)) : v >> (8 * i));
}
static size_t mutate1(uint8_t *d, size_t n, size_t max) {
  uint8_t tmp[TOKMAX];
  switch (rnd(n ? 13 : 2)) {
  case 0: {
    size_t k = 1 + rnd(n < 8 ? 8 : 32);
    if (rnd(2)) {
      uint8_t c = (uint8_t)rnd(256);
      for (size_t i = 0; i < k && i < TOKMAX; i++)
        tmp[i] = c;
    } else
      for (size_t i = 0; i < k && i < TOKMAX; i++)
        tmp[i] = (uint8_t)rnd(256);
    return ins(d, n, max, rnd(n + 1), tmp, k < TOKMAX ? k : TOKMAX);
  }
  case 1: {
    Tok *t = nud && rnd(2) ? &udict[rnd(nud)] : &adict[rnd(DICTN)];
    if (!t->n)
      return n;
    return ins(d, n, max, rnd(n + 1), t->s, t->n);
  }
  case 2:
    d[rnd(n)] ^= (uint8_t)(1u << rnd(8));
    return n;
  case 3:
    d[rnd(n)] = (uint8_t)rnd(256);
    return n;
  case 4: {
    int w = 1 << rnd(4);
    put(d, n, rnd(n), (uint64_t)interesting[rnd(sizeof interesting / sizeof *interesting)], w, (int)rnd(2));
    return n;
  }
  case 5: {
    size_t i = rnd(n);
    d[i] = (uint8_t)(d[i] + (int)rnd(35) - 17);
    return n;
  }
  case 6: {
    if (n < 2)
      return n;
    size_t a = rnd(n), k = 1 + rnd(n - a < 64 ? n - a : 64);
    memmove(d + a, d + a + k, n - a - k);
    return n - k;
  }
  case 7: {
    size_t a = rnd(n), b = rnd(n), k = 1 + rnd(n - (a > b ? a : b));
    if (k > TOKMAX)
      k = TOKMAX;
    memcpy(tmp, d + a, k);
    if (rnd(2)) {
      memcpy(d + b, tmp, k);
      return n;
    }
    return ins(d, n, max, b, tmp, k);
  }
  case 8: {
    Tok *t = nud && rnd(2) ? &udict[rnd(nud)] : &adict[rnd(DICTN)];
    if (!t->n)
      return n;
    size_t a = rnd(n);
    for (size_t i = 0; i < t->n && a + i < n; i++)
      d[a + i] = t->s[i];
    return n;
  }
  case 9:
  case 10: { // a value the code compared with: replace its counterpart where it occurs (either byte order), else put it
             // somewhere
    unsigned i = (unsigned)rnd(TORC);
    int w = torc[i].w;
    if (!w)
      return n;
    uint64_t a = torc[i].a, b = torc[i].b;
    if (rnd(2)) {
      uint64_t t = a;
      a = b;
      b = t;
    }
    for (int be = 0; be < 2; be++)
      for (size_t s = rnd(n), k = 0; k < n; k++, s = (s + 1) % n) {
        if (s + (size_t)w > n)
          continue;
        uint64_t v = 0;
        for (int j = 0; j < w; j++)
          v |= (uint64_t)d[s + j] << (be ? 8 * (w - 1 - j) : 8 * j);
        if (v == (w == 8 ? a : a & ((1ULL << (8 * w)) - 1))) {
          put(d, n, s, b, w, be);
          return n;
        }
      }
    put(d, n, rnd(n), b, w, (int)rnd(2));
    return n;
  }
  case 11: { // a decimal number in the text: replaced by an interesting one
    size_t s = rnd(n), k = 0;
    while (k < n && !(d[(s + k) % n] >= '0' && d[(s + k) % n] <= '9'))
      k++;
    if (k == n)
      return n;
    size_t a = (s + k) % n, e = a;
    while (e < n && d[e] >= '0' && d[e] <= '9')
      e++;
    char num[32];
    int l = snprintf(num, sizeof num, "%lld",
                     (long long)((uint64_t)interesting[rnd(sizeof interesting / sizeof *interesting)] + rnd(3) - 1));
    memmove(d + a, d + e, n - e);
    n -= e - a;
    return ins(d, n, max, a, (uint8_t *)num, (size_t)l);
  }
  default: { // crossover: a piece of another input
    In *o = &corp[rnd(ncorp)];
    if (!o->n)
      return n;
    size_t a = rnd(o->n), k = 1 + rnd(o->n - a);
    if (rnd(2)) {
      size_t at = rnd(n + 1);
      if (n + k > max)
        k = max - n;
      memmove(d + at + k, d + at, n - at);
      memcpy(d + at, o->d + a, k);
      return n + k;
    }
    size_t at = rnd(n);
    if (k > n - at)
      k = n - at;
    memcpy(d + at, o->d + a, k);
    return n;
  }
  }
}

// ---- modes
static size_t maxlen = 4096;
static long nrun, ncrash;
static void replay1(const char *p) {
  size_t n;
  uint8_t *d = slurp(p, &n, 0);
  if (!d)
    return;
  int r = exec1(d, n);
  nrun++;
  if (r) {
    ncrash++;
    fprintf(stderr, "fuzz: %s %s\n", r == 2 ? "timeout" : "crash", p);
  }
  free(d);
}
static void load1(const char *p) {
  size_t n;
  uint8_t *d = slurp(p, &n, maxlen);
  if (!d)
    return;
  int r = exec1(d, n);
  if (r) {
    fprintf(stderr, "fuzz: the corpus input %s %s\n", p, r == 2 ? "times out" : "crashes");
    exit(1);
  }
  newcov();
  add(d, n);
  free(d);
}
static double now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec + t.tv_nsec / 1e9;
}
static int minimise(const char *p) {
  size_t n;
  uint8_t *d = slurp(p, &n, 0);
  if (!d) {
    perror(p);
    return 2;
  }
  forked = 1;
  if (exec1(d, n) != 1) {
    fprintf(stderr, "fuzz: %s does not crash\n", p);
    return 2;
  }
  uint8_t *t = malloc(n ? n : 1);
  for (size_t k = n / 2; k >= 1; k /= 2)
    for (size_t a = 0; a + k <= n;) {
      memcpy(t, d, a);
      memcpy(t + a, d + a + k, n - a - k);
      if (exec1(t, n - k) == 1) {
        memcpy(d, t, n - k);
        n -= k;
      } else
        a += k;
    }
  char o[4096];
  snprintf(o, sizeof o, "%s.min", p);
  int fd = open(o, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (fd < 0 || write(fd, d, n) != (ssize_t)n) {
    perror(o);
    return 2;
  }
  close(fd);
  fprintf(stderr, "fuzz: minimised to %zu bytes: %s\n", n, o);
  return 0;
}

int main(int argc, char **argv) {
  double secs = -1;
  const char *outdir = NULL, *mini = NULL;
  int o;
  if (LLVMFuzzerInitialize)
    LLVMFuzzerInitialize(&argc, &argv);
  rs ^= (uint64_t)time(NULL) * 2654435761u ^ (uint64_t)getpid();
  while ((o = getopt(argc, argv, "t:o:a:m:T:s:d:FM:")) != -1)
    switch (o) {
    case 't':
      secs = atof(optarg);
      break;
    case 'o':
      outdir = optarg;
      break;
    case 'a':
      artdir = optarg;
      break;
    case 'm':
      maxlen = strtoul(optarg, NULL, 10);
      break;
    case 'T':
      tlimit = atoi(optarg);
      break;
    case 's':
      rs = strtoull(optarg, NULL, 10) * 0x9E3779B97F4A7C15ULL | 1;
      break;
    case 'd':
      loaddict(optarg);
      break;
    case 'F':
      forked = 1;
      break;
    case 'M':
      mini = optarg;
      break;
    default:
      return 2;
    }
  if (fuzz_fork)
    forked = 1;
  // forked: the edge map and what the child saw compared live in memory the parent shares
  if (forked) {
    size_t z = MAPN + sizeof torc0 + sizeof adict0;
    uint8_t *m = mmap(NULL, z, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
    if (m == MAP_FAILED) {
      perror("fuzz: mmap");
      return 2;
    }
    map = m;
    torc = (Cmp *)(m + MAPN);
    adict = (Tok *)(m + MAPN + sizeof torc0);
  }
  __sanitizer_set_death_callback(ondeath);
  signal(SIGALRM, onalarm);
  // gcc links UBSan as a library of its own with its own copy of the callback: set there too, or a UBSan report
  // in process would leave no crash-* file
  {
    void *h = dlopen("libubsan.so.1", RTLD_NOW | RTLD_NOLOAD);
    void (*f)(void (*)(void)) = h ? (void (*)(void (*)(void)))dlsym(h, "__sanitizer_set_death_callback") : NULL;
    if (f)
      f(ondeath);
  }
  if (mini)
    return minimise(mini);
  if (secs < 0) {
    for (int i = optind; i < argc; i++)
      walk(argv[i], replay1);
    fprintf(stderr, "fuzz: %ld inputs replayed, %ld crashed\n", nrun, ncrash);
    return ncrash != 0;
  }
  for (int i = optind; i < argc; i++)
    walk(argv[i], load1);
  if (!ncorp)
    add((const uint8_t *)"", 0);
  fprintf(stderr, "fuzz: %zu corpus inputs, %zu edges; %s, %.0f s\n", ncorp, edges(), forked ? "forked" : "in process",
          secs);
  uint8_t *buf = malloc(maxlen + 1);
  double t0 = now(), last = t0;
  long ex = 0;
  for (;;) {
    In *pa = &corp[rnd(ncorp)];
    size_t n = pa->n < maxlen ? pa->n : maxlen;
    memcpy(buf, pa->d, n);
    for (int k = 1 << rnd(4); k--;)
      n = mutate1(buf, n, maxlen);
    int r = exec1(buf, n);
    ex++;
    if (r) {
      save(artdir, r == 2 ? "timeout-" : "crash-", buf, n);
      free(buf);
      return 1;
    }
    if (newcov()) {
      add(buf, n);
      if (outdir)
        save(outdir, "", buf, n);
    }
    if (!(ex & 63)) {
      double t = now();
      if (t - last >= 10 || t - t0 >= secs) {
        last = t;
        fprintf(stderr, "fuzz: %.0f s, %ld runs (%.0f/s), corpus %zu, edges %zu\n", t - t0, ex, ex / (t - t0), ncorp,
                edges());
        if (t - t0 >= secs)
          break;
      }
    }
  }
  free(buf);
  for (size_t i = 0; i < ncorp; i++)
    free(corp[i].d);
  free(corp);
  return 0;
}
