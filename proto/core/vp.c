// vp.c - strands (fork-like threads with a private fd table, cwd, Lua state) and applet threads.
// Experiment code, Linux/Android only. SPDX-License-Identifier: MIT
#include <grp.h>
#include <sys/socket.h>
#include <netdb.h>
#include <sys/uio.h>
#include "vp.h"
#include <sched.h>
#include <pthread.h>
#include <sys/prctl.h>
#include <semaphore.h>
#include <sys/mman.h>
#include <termios.h>
#include <errno.h>
#include <setjmp.h>
#include <signal.h>
#include <stdatomic.h>
#include <limits.h>
#include <wchar.h>
#include <wctype.h>
#include <spawn.h>
#include <glob.h>
#include <fnmatch.h>
// strftime as glibc's off glibc; realpath and ttyname through this thread's fd table on Bionic
#include "compat.h"
#if defined(__ANDROID__)
#include <android/fdsan.h>
#endif
// extended patterns: glibc's fnmatch has them (FNM_EXTMATCH); with another C library, or -DDSH_OWN_FNMATCH=1, dsh's own
// matcher (pmatch.c)
#if defined(FNM_EXTMATCH) && !DSH_OWN_FNMATCH
#define FNM_EXT FNM_EXTMATCH
#define pmatch fnmatch
#else
#include "pmatch.h"
#define FNM_EXT DSH_FNM_EXTMATCH
#define pmatch dsh_fnmatch
#endif
// a foreground job gets the terminal from posix_spawn (glibc 2.35); without that call, from vspawn's own vfork
#if defined(__GLIBC__) && (__GLIBC__ > 2 || __GLIBC_MINOR__ >= 35)
#define HAVE_TCSETPGRP_NP 1
#else
#define HAVE_TCSETPGRP_NP 0
#endif
#include <time.h>
#include <poll.h>
#include <limits.h>
#include <stdlib.h>
#include <stddef.h>
#include <stdint.h>
#include <locale.h>
#include <langinfo.h>
#include <dirent.h>
#include <sys/uio.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <sys/syscall.h>
#include <sys/random.h>
#define FUTEX_WAIT 0 /* Linux ABI values (<linux/futex.h>), here so that the build needs no kernel headers */
#define FUTEX_WAKE 1
#include <fcntl.h>
#include <sys/resource.h>
#include <malloc.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "acct.h"
void dsh_mods_open(lua_State *);
int toybox_run(int, char **);
const char *toybox_opts(const char *);
const char *toybox_name(int);
#define FDBASE 512
#define VPID0 (1 << 23) // above Linux pid_max (2^22): an outside kill(2) on it gives ESRCH
#define SIGWAKE (SIGRTMIN + 3)
#ifndef DSH_CHILD
#define DSH_CHILD 1
#endif
#ifndef DSH_EMBED
#define DSH_EMBED 1
#endif
#if !DSH_CHILD && !DSH_EMBED
#error "DSH_EMBED=0 and DSH_CHILD=0 leave no way to run utilities"
#endif
// vfork, or fork where a sandbox's seccomp filter refuses vfork (the child then cannot report its exec error in memory:
// it exits 127)
#define VFORK(p)                                                                                                       \
  do {                                                                                                                 \
    p = vfork();                                                                                                       \
    if (p < 0 && (errno == EPERM || errno == ENOSYS || errno == EACCES))                                               \
      p = fork();                                                                                                      \
  } while (0)
enum { K_STRAND, K_APPLET, K_PROC }; // K_PROC: an external process; id = pid once it runs (ready)
typedef struct Blk {
  struct Blk *n, *p;
  Acct *a;
  size_t sz;
} Blk; // a: the account it is charged to (acct.h)
struct Vp {
  struct rlimit rl[RLIM_NLIMITS];
  unsigned rlset; // ulimit: limits for the processes this strand starts (rlset: which); the shell's own stay
  int id, kind, status, done, reaped;
  pid_t tid;
  pthread_t th;
  _Atomic unsigned long long pend; // pending signals, one bit each (64 is bit 0): a second one never replaces the first
  atomic_int live;                 // thread still targetable
  Vp *next;
  lua_State *L;
  char **env;
  FILE *f[3];
  int sigd;  /* died from this signal (a status of 128+n alone may be a plain exit) */
  int rderr; // rderr: errno of a failed read of standard input, see vmain
  Blk heap;
  jmp_buf jb;
  AppletFn fn;
  int argc;
  char **argv, **jav;
  int *internal, nint, cint;
  FILE **files;
  int nfiles;
  char **env0, **envx;
  int closing, parent, bg, waiters, gone, core, pg;
  _Atomic unsigned long long trapmask, ignmask;
  unsigned long long told; /* mu: signals passed to it */
  int untrusted;           /* the script's Lua runs in a state of its own; inherited, never taken back */
  int jctl;                /* a strand: its terminal, +1. A process: in a group of its own */
  int again;               /* keep what was passed: it is tried another way */
  int rfd;                 /* a strand as a process: its result */
  int stopped, stopsig;
  lua_Integer stopseq;
  struct termios *tio; /* modes it stopped with */
  char *code;
  size_t codelen;
  lua_State *PL;
  int pidx, aidx;
  lua_State *rs;
  int counted;  /* among the live strands (the session's count, vc) */
  char nocount; /* a utility process's one utility: the process's slot (a job's, or none for a command) stands for it */
  struct Own *own;
  int err, orphan, daemon, mask, scope, newscope;
  unsigned long long wce, wcehit;
      /* wce: group signals held until the foreground children are done (mask) */ // scope: what this belongs to;
                                                                                  // newscope: what its next children
                                                                                  // belong to // own: what must be
                                                                                  // released when the strand ends; err:
                                                                                  // why it could not start
  unsigned long long coproc; // hidden pipe ends (R.hifd, up to 63) available to command substitutions
  int *drop;
  int ndrop;
  int ready;
  unsigned long long ino;
  unsigned sigseen; /* mu, a process: swin when it was ready (the handler had run for every signal that came before it
                       existed) */
  char nm[64];      /* an applet's command line, cut short: what ps shows for it (mu) */
  int hold;  /* mu: started, but waits for go() before it runs: the launcher first puts its own descriptor table back */
  int vs;    /* its entry in the session's strand table, plus one (0: none) */
  int image; /* mu: the utility this strand runs as its last command, as exec would: ps shows them as one */
  int inwait;             /* mu: inside vp.waitset's ppoll: a child that ends pokes it */
  unsigned long long gen; /* set once, under mu: tells a record from a later one with the same id (a pid used again) */
  Acct *acct; /* the memory account it charges (acct.h): untrusted or under a policy, else none. Inherited, as untrusted
                 is */
  int memhit; /* it did not start: its account could not hold its state */
  char emsg[200]; /* it did not start: why, when that is no errno (its set-up failed: runtime.lua's __strand) */
  int rsv;    /* a pipeline stage: it holds one more strand slot (in the count while it is counted), for its command */
  int helper; /* bg "thread": a background helper of the shell itself (the prompt's file system workers), no job: it
                 stays a thread and its result comes back */
  int ccell;
  unsigned ctok; /* a process strand: its own cell in the session's count (index+1) and the cell's token */
  long long
      rsvch; /* a pipeline stage: its command's environment copy, charged to its account ahead (vp.strand's reserve) */
  long long envch;   /* an applet: what its environment copy is charged to its account */
  long long prepaid; /* an applet: what is left of its start-up allowance (APPLET_START), charged with its launch */
};
_Thread_local Vp *vp_cur;
static _Thread_local char *stktop; // where this strand's stack started
static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t cv = PTHREAD_COND_INITIALIZER;
static Vp *all;
static int nextid = VPID0;
static size_t stacksz = 8 << 20; // virtual; committed lazily
static const char *boot;
static size_t bootlen; // runtime bytecode
static atomic_int swon;
static atomic_uint swin, swpub,
    swdone; // the sigwake thread runs; signals the handler took / has handed on (sgfrom or posted) / sigwake finished
static atomic_uint sgseq[65]; // swin as the handler last took that signal from outside
static atomic_long n_spawn, n_strand, n_applet;
// how many live strands an untrusted one may start (R.limits.strands; spec/16 §1); counted in the session's count (vc)
static atomic_int strandmax = 1000, strandset;
static _Thread_local int overlimit;
static _Thread_local int memfail; // the last launch failed for want of memory in the run account (acct.h)
extern char **environ;

// ---------- heap tracked per virtual process, charged to its account: a utility over it ends with a message (toybox
// and awk use what malloc gives without a check), so it never sees NULL for the account
static int errstat(const char *n) {
  return !strcmp(n, "sort") || !strcmp(n, "awk") || strstr(n, "grep") ? 2 : !strcmp(n, "sed") ? 4 : 1;
}
// what a utility allocates for its start before it can fail cleanly: toybox's set-up (toy_init: its option tables,
// the argument list, the stdout buffer, the locale). Measured over 70 utilities under a policy, threads and
// processes: at most 9.6 KiB (ls -la) besides the argument list; 16 KiB, and two pointers per argument. Its launch
// charges it ahead with its environment copy (a stage's reservation holds it for its command, no arguments), so an
// account without room refuses the launch (status 126) instead of a utility that starts and then dies for want of
// memory (t/policy.sh memory-strand-sweep); what is left goes back once it has started (vp_startdone)
#define APPLET_START(argc) ((16LL << 10) + ((long long)(argc) + 1) * 2 * (long long)sizeof(char *))
static void *overmem(Vp *v) {
  if (v->kind == K_APPLET && v->argv && v->argv[0]) {
    char m[320];
    fprintf(vp_stderr(), "%s: %s\n", v->argv[0], acct_msg(m, sizeof m, acct_hit));
    vp_exit(errstat(v->argv[0]));
  }
  errno = ENOMEM;
  return 0;
}
// malloc itself failed (the address space is full): a utility ends with a message, as a program whose malloc fails
// does; callers such as vp_getdelim need not check (seq 40000 | sort under ulimit -v 300000 wrote through NULL)
static void *nomalloc(Vp *v) {
  if (v && v->kind == K_APPLET && !v->closing && v->argv && v->argv[0]) {
    dprintf(2, "%s: not enough memory\n", v->argv[0]);
    vp_exit(errstat(v->argv[0]));
  }
  errno = ENOMEM;
  return 0;
}
// a block is charged its size, its header and malloc's own (ACCT_OVH)
#define BOVH ((long long)(sizeof(Blk) + ACCT_OVH))
// n bytes for v's heap in account a: first from what its launch charged ahead for its start (prepaid), the rest
// charged now. *pre: what came from the allowance (it goes back there if the block is not made)
static int vcharge(Vp *v, Acct *a, long long n, long long *pre) {
  *pre = 0;
  if (v->prepaid > 0 && a == v->acct) {
    *pre = n < v->prepaid ? n : v->prepaid;
    v->prepaid -= *pre;
  }
  if (n > *pre && !acct_charge(a, n - *pre)) {
    v->prepaid += *pre;
    *pre = 0;
    return 0;
  }
  return 1;
}
static void vrefund(Vp *v, Acct *a, long long n, long long pre) {
  v->prepaid += pre;
  if (n > pre)
    acct_charge(a, -(n - pre));
}
// the start-up allowance goes once the utility has started (toybox: after its own set-up, vp_startdone), or with it
void vp_startdone(void) {
  Vp *v = vp_cur;
  if (!v || v->prepaid <= 0)
    return;
  if (v->acct)
    acct_charge(v->acct, -v->prepaid);
  v->prepaid = 0;
}
static void prepdrop(Vp *v) {
  if (v->prepaid > 0 && v->acct)
    acct_charge(v->acct, -v->prepaid);
  v->prepaid = 0;
}
void *vp_malloc(size_t n) {
  if (n > PTRDIFF_MAX - sizeof(Blk)) {
    errno = ENOMEM;
    return 0;
  }
  Vp *v = vp_cur;
  Acct *a = v->acct;
  long long pre = 0;
  if (a && !vcharge(v, a, (long long)n + BOVH, &pre))
    return overmem(v);
  Blk *b = malloc(sizeof *b + n);
  if (!b) {
    if (a)
      vrefund(v, a, (long long)n + BOVH, pre);
    return nomalloc(v);
  }
  b->a = a;
  b->sz = n;
  Blk *h = &v->heap;
  b->n = h->n;
  b->p = h;
  if (h->n)
    h->n->p = b;
  h->n = b;
  return b + 1;
}
void vp_free(void *p) {
  if (!p)
    return;
  Blk *b = (Blk *)p - 1;
  b->p->n = b->n;
  if (b->n)
    b->n->p = b->p;
  if (b->a)
    acct_charge(b->a, -((long long)b->sz + BOVH));
  free(b);
}
void *vp_calloc(size_t a, size_t b) {
  if (b && a > SIZE_MAX / b)
    return 0;
  size_t n = a * b;
  void *p = vp_malloc(n);
  if (p)
    memset(p, 0, n);
  return p;
}
void *vp_realloc(void *p, size_t n) {
  if (!p)
    return vp_malloc(n);
  if (n > PTRDIFF_MAX - sizeof(Blk)) {
    errno = ENOMEM;
    return 0;
  }
  Blk *b = (Blk *)p - 1;
  Acct *a = b->a;
  long long d = (long long)n - (long long)b->sz, pre = 0;
  if (a && d > 0 && !vcharge(vp_cur, a, d, &pre))
    return overmem(vp_cur);
  Blk *pp = b->p, *nn = b->n;
  Blk *c = realloc(b, sizeof *b + n);
  if (!c) {
    if (a && d > 0)
      vrefund(vp_cur, a, d, pre);
    if (d <= 0)
      return p;
    return nomalloc(vp_cur);
  }
  if (a && d < 0)
    acct_charge(a, d);
  c->sz = n;
  pp->n = c;
  if (nn)
    nn->p = c;
  return c + 1;
}
char *vp_strdup(const char *s) {
  size_t n = strlen(s) + 1;
  char *p = vp_malloc(n);
  if (p)
    memcpy(p, s, n);
  return p;
}
static void heap_drop(Vp *v) {
  Blk *b = v->heap.n;
  while (b) {
    Blk *n = b->n;
    if (b->a)
      acct_charge(b->a, -((long long)b->sz + BOVH));
    free(b);
    b = n;
  }
  v->heap.n = 0;
}
Acct *vp_acct(void) {
  return vp_cur ? vp_cur->acct : 0;
}
// v charges the run account from now on (untrusted, or under a policy). glibc gives each new thread an arena of its
// own, up to 8 per core: what a strand freed stays there, so the process can grow far past the account
// (870 MB at a 512 MiB limit). Restricted, the process has at most 8
// Under an address-space limit (ulimit -v) each arena's 64 MiB reservation counts: four strands of a pipeline took
// 256 MB, and seq 40000 | sort died at 300 MB. One arena for each 256 MiB of the limit, 1 to 8 (from
// 2 GiB on as many as before: fewer there lets more strands start and their Lua states run out of memory instead)
#ifdef M_ARENA_MAX
static int arenacap = 8;
#endif
static void arenasfit(void) {
#ifdef M_ARENA_MAX
  struct rlimit r;
  if (!getrlimit(RLIMIT_AS, &r) && r.rlim_cur != RLIM_INFINITY) {
    rlim_t n = r.rlim_cur / ((rlim_t)256 << 20);
    arenacap = n < 1 ? 1 : n > 8 ? 8 : (int)n;
    mallopt(M_ARENA_MAX, arenacap);
  }
#endif
}
static void runacct(Vp *v) {
  v->acct = &acct_run;
#ifdef M_ARENA_MAX
  static atomic_int once;
  if (!atomic_exchange(&once, 1))
    mallopt(M_ARENA_MAX, arenacap);
#endif
}
// ---------- things a strand owns besides memory and descriptors: released newest first when it ends, however it ends
typedef struct Own {
  struct Own *n;
  void *p;
  void (*fn)(void *p, int x);
  int x;
} Own;
static int own(void *p, void (*fn)(void *, int), int x) {
  Own *o = malloc(sizeof *o);
  if (!o)
    return -1;
  *o = (Own){vp_cur->own, p, fn, x};
  vp_cur->own = o;
  return 0;
}
static int disown(void *p, int *x) {
  for (Own **q = &vp_cur->own; *q; q = &(*q)->n)
    if ((*q)->p == p) {
      Own *o = *q;
      *q = o->n;
      if (x)
        *x = o->x;
      free(o);
      return 1;
    }
  return 0;
}
static void ownrelease(Vp *v) {
  while (v->own) {
    Own *o = v->own;
    v->own = o->n;
    o->fn(o->p, o->x);
    free(o);
  }
}
static void delint(int fd);
static void dropdir(void *p, int x) {
  (void)x;
  closedir(p);
}
static void dropfile(void *p, int x) {
  (void)x;
  if (vp_cur)
    delint(fileno(p));
  fclose(p);
}
// A sort comparison may need the locale until the last input line. Release it even on cancellation.
static void droplocale(void *p, int x) {
  (void)x;
  freelocale(p);
}
locale_t vp_applet_locale(int mask, const char *name) {
  locale_t l = newlocale(mask, name, 0);
  if (l && own(l, droplocale, 0)) {
    freelocale(l);
    errno = ENOMEM;
    return 0;
  }
  return l;
}
static const char *vproc(const char *p, char *b, size_t *keep);
static int vcmdline(const char *p, int fl);
DIR *vp_opendir(const char *p) {
  char vb[PATH_MAX];
  p = vproc(p, vb, 0);
  DIR *d = opendir(p);
  if (d && own(d, dropdir, 0)) {
    closedir(d);
    errno = ENOMEM;
    return 0;
  }
  return d;
}
DIR *vp_fdopendir(int fd) {
  DIR *d = fdopendir(fd);
  if (d && own(d, dropdir, 0)) {
    closedir(d);
    errno = ENOMEM;
    return 0;
  }
  return d;
}
int vp_closedir(DIR *d) {
  disown(d, 0);
  return closedir(d);
}
// the character type locale of utilities: C.UTF-8 when the command's environment names a UTF-8 locale
// (LC_ALL, else LC_CTYPE, else LANG), else C, where a byte is a character (GNU tools under LC_ALL=C); one
// immutable object of each for all threads
static locale_t cloc, cbytes;
static void mkcloc(void) {
  cloc = newlocale(LC_CTYPE_MASK, "C.UTF-8", 0);
  cbytes = newlocale(LC_CTYPE_MASK, "C", 0);
}
static locale_t tblocale(const char *n);
void vp_ctype(void) {
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  pthread_once(&once, mkcloc);
  const char *n = vp_getenv("LC_ALL");
  if (!n || !*n)
    n = vp_getenv("LC_CTYPE");
  if (!n || !*n)
    n = vp_getenv("LANG");
  int utf = 0;
  if (n && *n && strcmp(n, "C") && strcmp(n, "POSIX")) {
    locale_t x = tblocale(n);
    const char *cs = x ? nl_langinfo_l(CODESET, x) : 0;
    utf = cs && (!strcasecmp(cs, "UTF-8") || !strcasecmp(cs, "UTF8"));
  }
  locale_t l = utf ? cloc : cbytes;
  if (l)
    uselocale(l);
}
// ---------- env, stdio
char **vp_environ(void) {
  return vp_cur && vp_cur->env ? vp_cur->env : environ;
}
char *vp_getenv(const char *k) {
  size_t n = strlen(k);
  for (char **e = vp_environ(); *e; e++)
    if (!strncmp(*e, k, n) && (*e)[n] == '=')
      return *e + n + 1;
  return 0;
}
// "r" streams are not dup'ed: they are a FILE on the strand's own fd number
/* a closed (or read-only) standard output or error: writes fail as write(2) would, EBADF, so a utility reports
   them (as it does when it runs as a process); not /dev/null, where they would quietly succeed */
static ssize_t sf_badw(void *c, const char *b, size_t n) {
  (void)c;
  (void)b;
  (void)n;
  errno = EBADF;
  return -1;
}
// no memory for a stream (each try below allocates): a utility ends as on a failed malloc, its message written with
// no FILE (dprintf takes no heap); other code gets sfb[i], made at start, on its own fd i. Never NULL: toybox's
// setvbuf(stdout) and error_exit's stderr do not check, so NULL would cause SIGSEGV under ulimit -v
static FILE *sfb[3];
static int sfnomem; // sfnomem (DSH_TESTNOMEM=stream, tests only): a utility gets no stream
static ssize_t sfb_w(void *c, const char *b, size_t n) {
  ssize_t r;
  do
    r = write((int)(intptr_t)c, b, n);
  while (r < 0 && errno == EINTR);
  return r;
}
static ssize_t sfb_r(void *c, char *b, size_t n) {
  ssize_t r;
  do
    r = read((int)(intptr_t)c, b, n);
  while (r < 0 && errno == EINTR);
  return r;
}
// a stream of these calls: read (cookier) or write (cookiew; bad: writes fail, sf_badw)
#if defined(__BIONIC__)
// Bionic has no fopencookie; its funopen (BSD) takes the same calls with int counts
static int sfb_ri(void *c, char *b, int n) {
  return (int)sfb_r(c, b, (size_t)n);
}
static int sfb_wi(void *c, const char *b, int n) {
  return (int)sfb_w(c, b, (size_t)n);
}
static int sf_badwi(void *c, const char *b, int n) {
  return (int)sf_badw(c, b, (size_t)n);
}
static FILE *cookier(void *c) {
  return funopen(c, sfb_ri, 0, 0, 0);
}
static FILE *cookiew(void *c, int bad) {
  return funopen(c, 0, bad ? sf_badwi : sfb_wi, 0, 0);
}
#else
static FILE *cookier(void *c) {
  cookie_io_functions_t io = {0};
  io.read = sfb_r;
  return fopencookie(c, "r", io);
}
static FILE *cookiew(void *c, int bad) {
  cookie_io_functions_t io = {0};
  io.write = bad ? sf_badw : sfb_w;
  return fopencookie(c, "w", io);
}
#endif
static void sfbinit(void) {
  for (int i = 0; i < 3; i++) {
    sfb[i] = i ? cookiew((void *)(intptr_t)i, 0) : cookier((void *)(intptr_t)i);
    if (!sfb[i]) {
      static const char e[] = "dialectsh: not enough memory\n";
      ssize_t w = write(2, e, sizeof e - 1);
      (void)w;
      _exit(2);
    }
    setvbuf(sfb[i], 0, _IONBF, 0);
  }
}
static FILE *sf(int i) {
  Vp *v = vp_cur;
  if (!v->f[i] && !(sfnomem && v->kind == K_APPLET)) {
    v->f[i] = fdopen(i, i ? "w" : "r");
    if (!v->f[i] && i)
      v->f[i] = cookiew(0, 1);
    if (!v->f[i])
      v->f[i] = fopen("/dev/null", "w"); /* unreadable standard input: reading must fail, not look empty */
    if (v->f[i] && i == 2)
      setvbuf(v->f[i], 0, _IONBF, 0);
  }
  if (!v->f[i]) {
    if (v->kind == K_APPLET && !v->closing && v->argv && v->argv[0]) {
      dprintf(2, "%s: not enough memory\n", v->argv[0]);
      vp_exit(errstat(v->argv[0]));
    }
    return sfb[i];
  }
  return v->f[i];
}
FILE *vp_stdin(void) {
  return sf(0);
}
FILE *vp_stdout(void) {
  return sf(1);
}
FILE *vp_stderr(void) {
  return sf(2);
}
int vp_fflush(FILE *f) {
  if (f)
    return fflush(f);
  int r = 0;
  for (int i = 1; i < 3; i++)
    if (vp_cur->f[i])
      r |= fflush(vp_cur->f[i]);
  return r;
} // fflush(NULL) must never reach other strands
int vp_fclose(FILE *f) {
  if (f && (f == sfb[0] || f == sfb[1] || f == sfb[2]))
    return 0;
  disown(f, 0);
  for (int i = 0; i < 3; i++)
    if (vp_cur->f[i] == f)
      vp_cur->f[i] = 0;
  for (int i = 0; i < vp_cur->nfiles; i++)
    if (vp_cur->files[i] == f)
      vp_cur->files[i] = 0;
  return fclose(f);
}
// FILEs opened by an applet die with it. vp_trackroom makes a free slot first (0, ENOMEM, when it cannot), so that
// vp_track cannot fail after a stream exists: fdopen and fopencookie leave the descriptor or cookie to their caller
// when they fail, and a stream closed here would close it a second time (grep's cookie close, its close(fd)).
static int nomemtrack; // (DSH_TESTNOMEM=track, tests only: no slot for a utility's stream)
int vp_trackroom(void) {
  Vp *v = vp_cur;
  if (nomemtrack && v->kind == K_APPLET) {
    errno = ENOMEM;
    return 0;
  }
  for (int i = 0; i < v->nfiles; i++)
    if (!v->files[i])
      return 1;
  FILE **q = realloc(v->files, (v->nfiles + 8) * sizeof *v->files);
  if (!q) {
    errno = ENOMEM;
    return 0;
  }
  v->files = q;
  memset(v->files + v->nfiles, 0, 8 * sizeof *v->files);
  v->nfiles += 8;
  return 1;
}
// (a stream the caller owns outright, fopen's, is closed when no slot can be made)
FILE *vp_track(FILE *f) {
  Vp *v = vp_cur;
  if (f) {
    if (!vp_trackroom()) {
      fclose(f);
      errno = ENOMEM;
      return 0;
    }
    for (int i = 0; i < v->nfiles; i++)
      if (!v->files[i]) {
        v->files[i] = f;
        break;
      }
  }
  return f;
}
// a utility's read stream on its own calls (tbshim.h); Bionic's funopen takes int counts, so its calls go through a
// small record the close frees
#if defined(__BIONIC__)
struct vpck {
  void *c;
  ssize_t (*rd)(void *, char *, size_t);
  int (*cl)(void *);
};
static int vpck_r(void *p, char *b, int n) {
  struct vpck *k = p;
  return (int)k->rd(k->c, b, (size_t)n);
}
static int vpck_c(void *p) {
  struct vpck *k = p;
  int r = k->cl ? k->cl(k->c) : 0;
  free(k);
  return r;
}
FILE *vp_cookie_r(void *c, ssize_t (*rd)(void *, char *, size_t), int (*cl)(void *)) {
  if (!vp_trackroom())
    return 0;
  struct vpck *k = malloc(sizeof *k);
  if (!k) {
    errno = ENOMEM;
    return 0;
  }
  k->c = c;
  k->rd = rd;
  k->cl = cl;
  FILE *f = funopen(k, vpck_r, 0, 0, vpck_c);
  if (!f) {
    int e = errno;
    free(k);
    errno = e;
    return 0;
  }
  return vp_track(f);
}
#else
FILE *vp_cookie_r(void *c, ssize_t (*rd)(void *, char *, size_t), int (*cl)(void *)) {
  cookie_io_functions_t io = {0};
  io.read = rd;
  io.close = cl;
  return vp_trackroom() ? vp_track(fopencookie(c, "r", io)) : 0;
}
#endif
FILE *vp_fdopen(int fd, const char *m) {
  if (fd == 0 && *m == 'r') {
    int fl = fcntl(0, F_GETFL);
    if (vp_cur && (fl < 0 || (fl & O_ACCMODE) == O_WRONLY))
      vp_cur->rderr = EBADF;
  }
  return vp_trackroom() ? vp_track(fdopen(fd, m)) : 0;
}
// a failed read that is not empty input: standard input, a directory read as a file, or a regular file or disk (EIO, a
// bad sector); other descriptors (sockets, terminals, /proc of an exited task) are left to the utility
static int rdfail(int f, int e) {
  struct stat st;
  return e != EAGAIN && e != ESRCH &&
         (f == 0 || e == EISDIR || (!fstat(f, &st) && (S_ISREG(st.st_mode) || S_ISBLK(st.st_mode))));
}
int vp_rderror(void) {
  return vp_cur ? vp_cur->rderr : 0;
}
ssize_t vp_read(int f, void *b, size_t n) {
  for (;;) {
    vp_poll();
    ssize_t r = read(f, b, n);
    if (r >= 0 || errno != EINTR) {
      if (r < 0 && vp_cur) {
        int e = errno;
        if (rdfail(f, e))
          vp_cur->rderr = e;
        errno = e;
      }
      return r;
    }
  }
} // (a directory read as a file, sed '' . or sort .: a read error, not empty input)
ssize_t vp_write(int f, const void *b, size_t n) {
  for (;;) {
    vp_poll();
    ssize_t r = write(f, b, n);
    if (r >= 0 || errno != EINTR)
      return r;
  }
}
ssize_t vp_writev(int f, const struct iovec *v, int n) {
  for (;;) {
    vp_poll();
    ssize_t r = writev(f, v, n);
    if (r >= 0 || errno != EINTR)
      return r;
  }
}
ssize_t vp_getdelim(char **l, size_t *z, int d, FILE *f) {
  size_t n = 0;
  if (!*l || !*z) {
    *z = 128;
    *l = vp_realloc(*l, *z);
  }
  int c;
  vp_poll();
  while ((c = getc_unlocked(f)) != EOF) {
    if (!(n & 65535) && n)
      vp_poll(); /* an endless line (/dev/zero) still ends on timeout or ^C */
    if (n + 2 > *z) {
      *z *= 2;
      *l = vp_realloc(*l, *z);
    }
    (*l)[n++] = c;
    if (c == d)
      break;
  }
  if (c == EOF && ferror(f)) {
    int e = errno ? errno : EIO;
    if (f == vp_cur->f[0] ? e != EAGAIN : rdfail(fileno(f), e))
      vp_cur->rderr = e;
    errno = e;
  }
  if (!n) {
    return -1;
  }
  (*l)[n] = 0;
  return n;
}
ssize_t vp_getline(char **l, size_t *z, FILE *f) {
  return vp_getdelim(l, z, '\n', f);
}
char *vp_strndup(const char *s, size_t n) {
  size_t k = strnlen(s, n);
  char *p = vp_malloc(k + 1);
  if (p) {
    memcpy(p, s, k);
    p[k] = 0;
  }
  return p;
}
char *vp_getcwd(char *b, size_t n) {
  char t[8192];
  if (b)
    return getcwd(b, n);
  return getcwd(t, sizeof t) ? vp_strdup(t) : 0;
}
// per-applet environment; the array may have been replaced by the applet, strings are tracked heap
int vp_unsetenv(const char *k) {
  size_t n = strlen(k);
  char **e = vp_environ(), **w = e;
  for (; *e; e++)
    if (!(!strncmp(*e, k, n) && (*e)[n] == '='))
      *w++ = *e;
  *w = 0;
  return 0;
}
int vp_setenv(const char *k, const char *v, int o) {
  if (!o && vp_getenv(k))
    return 0;
  vp_unsetenv(k);
  int c = 0;
  for (char **e = vp_environ(); *e; e++)
    c++;
  char **n = vp_malloc((c + 2) * sizeof *n);
  memcpy(n, vp_environ(), c * sizeof *n);
  char *s = vp_malloc(strlen(k) + strlen(v) + 2);
  sprintf(s, "%s=%s", k, v);
  n[c] = s;
  n[c + 1] = 0;
  vp_cur->env = n;
  return 0;
}
int vp_puts(const char *s) {
  return fputs(s, vp_stdout()) < 0 || putc(10, vp_stdout()) < 0 ? -1 : 1;
}
void vp_perror(const char *s) {
  fprintf(vp_stderr(), "%s: %s\n", s, strerror(errno));
}
char ***vp_environp(void) {
  return &vp_cur->env;
}
static int fdnum(const char *p) {
  int n = 0;
  if (!*p)
    return -1;
  for (; *p; p++) {
    if (*p < '0' || *p > '9' || n > 99999)
      return -1;
    n = n * 10 + *p - '0';
  }
  return n;
}
static int devfd(const char *p) { // /dev/fd & friends resolve through the thread-group leader's table: rewrite
  if (!strncmp(p, "/dev/fd/", 8))
    return fdnum(p + 8);
  if (!strncmp(p, "/proc/self/fd/", 14))
    return fdnum(p + 14);
  if (!strncmp(p, "/proc/thread-self/fd/", 21))
    return fdnum(p + 21);
  if (!strcmp(p, "/dev/stdin"))
    return 0;
  if (!strcmp(p, "/dev/stdout"))
    return 1;
  if (!strcmp(p, "/dev/stderr"))
    return 2;
  return -1;
}
// Opening a regular file through its descriptor path needs a new offset and the requested
// flags (in particular O_APPEND). Keep duplicating pipe and socket endpoints.
static int endpoint(const char *p) {
  int d = p ? devfd(p) : -1;
  struct stat st;
  return d >= 0 && !fstat(d, &st) && (S_ISFIFO(st.st_mode) || S_ISSOCK(st.st_mode)) ? d : -1;
}
static int strandpart(const char *t) {
  return (!strncmp(t, "fd", 2) && (!t[2] || t[2] == '/')) || (!strncmp(t, "cwd", 3) && (!t[3] || t[3] == '/'));
}
// Inspect link components before an open in a private table. Expand ordinary links only
// to find /proc/self, including in a relative chain or a directory link. Leave other
// paths to the kernel, especially procfs magic links whose text need not be a pathname.
static const char *openpath(int at, const char *p, char *b, int fl) {
  const char *q = vproc(p, b, 0);
  if (!vp_cur || !vp_cur->parent || !*q || strlen(q) >= PATH_MAX)
    return q;
  char cur[PATH_MAX], link[PATH_MAX];
  strcpy(cur, q);
  int hops = 0;
  struct stat proc, st;
  int have = 0;
  // cd supplies an absolute path even for a single step. The physical cwd prefix
  // has no links to inspect, and walking it again at every depth is costly.
  char *x = cur;
  if ((fl & O_DIRECTORY) && at == AT_FDCWD && *x == '/' && getcwd(link, sizeof link)) {
    size_t n = strlen(link);
    if (!strncmp(x, link, n) && x[n] == '/')
      x += n;
  }
  for (; *x;) {
    x += strspn(x, "/");
    if (!*x)
      break;
    char *end = x + strcspn(x, "/");
    char sep = *end;
    if (!sep && ((fl & O_NOFOLLOW) || ((fl & O_CREAT) && (fl & O_EXCL))))
      break;
    *end = 0;
    int r = fstatat(at, cur, &st, AT_SYMLINK_NOFOLLOW);
    *end = sep;
    if (r) {
      if (errno == ENOENT || errno == ENOTDIR)
        break;
      return 0;
    }
    if (!S_ISLNK(st.st_mode)) {
      x = end;
      continue;
    }
    if (!have) {
      if (lstat("/proc/self", &proc))
        return errno == ENOENT ? q : 0;
      have = 1;
    }
    if (st.st_dev == proc.st_dev) {
      const char *t = end + strspn(end, "/");
      while (t[0] == '.' && t[1] == '/') {
        t++;
        t += strspn(t, "/");
      }
      if (st.st_ino == proc.st_ino && strandpart(t)) {
        if (snprintf(b, PATH_MAX, "/proc/thread-self%s", end) >= PATH_MAX) {
          errno = ENAMETOOLONG;
          return 0;
        }
        q = b;
        strcpy(cur, b);
        x = cur + strlen("/proc/thread-self");
      } else
        x = end;
      continue;
    }
    if (++hops > 40) {
      errno = ELOOP;
      return 0;
    }
    *end = 0;
    ssize_t n = readlinkat(at, cur, link, sizeof link);
    *end = sep;
    if (n <= 0)
      return 0;
    if (link[0] == '/')
      x = cur;
    size_t tail = strlen(end) + 1;
    if ((size_t)(x - cur) + n + tail > sizeof cur) {
      errno = ENAMETOOLONG;
      return 0;
    }
    memmove(x + n, end, tail);
    memcpy(x, link, n);
  }
  return q;
}
// Creating, renaming or removing an entry acts on the final name itself.
// Map only its parent and retain any trailing slashes for the kernel.
static const char *entrypath(int at, const char *p, char *b) {
  size_t n = strlen(p);
  if (n >= PATH_MAX) {
    errno = ENAMETOOLONG;
    return 0;
  }
  while (n && p[n - 1] == '/')
    n--;
  while (n && p[n - 1] != '/')
    n--;
  if (n <= 1)
    return p;
  char dir[PATH_MAX];
  memcpy(dir, p, n);
  dir[n] = 0;
  const char *q = openpath(at, dir, b, 0);
  if (!q || q == dir)
    return q ? p : 0;
  if (!*q || strlen(q) + strlen(p + n) >= PATH_MAX) {
    errno = ENAMETOOLONG;
    return 0;
  }
  strcat(b, p + n);
  return b;
}
int vp_renameat(int a, const char *p, int d, const char *t) {
  char from[PATH_MAX], to[PATH_MAX];
  p = entrypath(a, p, from);
  if (!p)
    return -1;
  t = entrypath(d, t, to);
  return t ? renameat(a, p, d, t) : -1;
}
int vp_unlinkat(int a, const char *p, int flags) {
  char b[PATH_MAX];
  p = entrypath(a, p, b);
  return p ? unlinkat(a, p, flags) : -1;
}
int vp_mkdirat(int a, const char *p, mode_t mode) {
  char b[PATH_MAX];
  p = entrypath(a, p, b);
  return p ? mkdirat(a, p, mode) : -1;
}
int vp_symlinkat(const char *target, int a, const char *p) {
  char b[PATH_MAX];
  p = entrypath(a, p, b);
  return p ? symlinkat(target, a, p) : -1;
}
static const char *metapath(int a, const char *p, char *b, int flags) {
  return openpath(a, p, b, flags & AT_SYMLINK_NOFOLLOW ? O_NOFOLLOW : 0);
}
int vp_fchmodat(int a, const char *p, mode_t mode, int flags) {
  char b[PATH_MAX];
  p = metapath(a, p, b, flags);
  return p ? fchmodat(a, p, mode, flags) : -1;
}
int vp_utimensat(int a, const char *p, const struct timespec times[2], int flags) {
  char b[PATH_MAX];
  p = metapath(a, p, b, flags);
  return p ? utimensat(a, p, times, flags) : -1;
}
// a full buffer may be a path cut short: ENAMETOOLONG
static int fdpath(int fd, char *b) {
  char p[64];
  snprintf(p, sizeof p, "/proc/thread-self/fd/%d", fd);
  ssize_t n = readlink(p, b, PATH_MAX - 1);
  if (n < 0)
    return -1;
  if (n == PATH_MAX - 1) {
    errno = ENAMETOOLONG;
    return -1;
  }
  b[n] = 0;
  return 0;
}
// open record: where a path leads, from directory `at`; nofollow -1: existing links are followed, one to nothing is an
// error. An existing file is held open itself (base empty); for a new one, its directory and the last name. real: the
// path shown
static int orec(int at, const char *p, int nofollow, char *base, char *real) {
  char d[PATH_MAX], t[PATH_MAX], cur[PATH_MAX], n2[PATH_MAX];
  *base = 0;
  if (strlen(p) >= PATH_MAX) {
    errno = ENAMETOOLONG;
    return -1;
  }
  int fd = openat(at, p, O_PATH | O_CLOEXEC | (nofollow > 0 ? nofollow : 0));
  if (fd >= 0) {
    if (fdpath(fd, real)) {
      int e = errno;
      close(fd);
      errno = e;
      return -1;
    }
    return fd;
  }
  if (errno != ENOENT || !*p)
    return -1;
  strcpy(cur, p);
  for (int n = 0; n < 40; n++) {
    char *q = strrchr(cur, '/');
    const char *bn = q ? q + 1 : cur;
    if (!*bn || !strcmp(bn, ".") || !strcmp(bn, "..")) {
      errno = ENOENT;
      return -1;
    }
    strcpy(d, cur);
    if (q)
      d[q == cur ? 1 : q - cur] = 0;
    else
      strcpy(d, ".");
    fd = openat(at, d, O_PATH | O_DIRECTORY | O_CLOEXEC);
    if (fd < 0)
      return -1;
    ssize_t k = readlinkat(fd, bn, t, sizeof t - 1); // a link to nothing: creating makes its target
    if (k >= 0) {
      t[k] = 0;
      close(fd);
      if (nofollow) {
        errno = nofollow < 0 ? ENOENT : ELOOP;
        return -1;
      }
      if (*t == '/')
        strcpy(cur, t);
      else {
        if ((size_t)snprintf(n2, sizeof n2, "%s/%s", d, t) >= sizeof n2) {
          errno = ENAMETOOLONG;
          return -1;
        }
        strcpy(cur, n2);
      }
      continue;
    }
    if (fdpath(fd, t) || strlen(t) + strlen(bn) + 2 > PATH_MAX) {
      close(fd);
      errno = ENAMETOOLONG;
      return -1;
    }
    strcpy(base, bn);
    strcpy(real, t[1] ? t : "");
    strcat(real, "/");
    strcat(real, bn);
    return fd;
  }
  errno = ELOOP;
  return -1;
}
// where a path that does not resolve would lead, for a policy to be asked about before the failure shows (a missing or
// wrong entry inside a denied tree reads as denied). Walked a name at a time: while the names exist, links are followed
// (their text takes the link's place, also a dangling one, so ok/ln -> ../secret/a/b leads into secret even when
// secret/a is missing); from the first name that does not exist the rest is taken as written, '..' dropping a name.
// It always gives a path to judge: skipping the policy on failure would reveal whether denied entries exist:
// past 40 links (a loop), or where a link's text with the rest would not fit, links are no longer followed and the
// rest is taken as written, the link's own name kept, as after a missing name; a name too long to exist is one that
// does not exist; a path longer than PATH_MAX is cut at the last name that fits.
// '..' after a missing name drops a name as written, so secret/missing/../../ok/y is asked as ok/y, out of the denied
// tree: the kernel resolves secret/realdir/../../ok/y to ok/y as well, so keeping the
// missing name instead would answer "denied" for secret/missing and not for secret/realdir, telling them apart. Once
// a name is missing, a '..' back into an existing directory does not follow links again (opening fails at the
// missing name anyway). Returns 0; -1 when p names nothing (empty, or PATH_MAX long: refused whatever exists, nothing
// to ask); -2 when where it starts cannot be named (a working directory beyond PATH_MAX): the caller refuses it
static int lexreal(int at, const char *p, char *out) {
  char cur[PATH_MAX], rest[PATH_MAX], t[PATH_MAX], nx[PATH_MAX];
  size_t n = strlen(p);
  if (!n || n >= PATH_MAX)
    return -1;
  // (a removed working directory is named where it was: /proc shows it with " (deleted)" after it)
  if (*p == '/')
    cur[0] = 0;
  else {
    if (at == AT_FDCWD) {
      if (!getcwd(cur, sizeof cur)) {
        ssize_t l = readlink("/proc/thread-self/cwd", cur, sizeof cur - 1);
        if (l <= 0 || *cur != '/')
          return -2;
        cur[l] = 0;
        if (l > 10 && !strcmp(cur + l - 10, " (deleted)"))
          cur[l - 10] = 0;
      }
    } else if (fdpath(at, cur))
      return -2;
    if (!strcmp(cur, "/"))
      cur[0] = 0;
  }
  memcpy(rest, p, n + 1);
  int exists = 1, hops = 0;
  for (;;) {
    char *r = rest;
    while (*r == '/')
      r++;
    if (!*r)
      break;
    char *e = strchr(r, '/');
    size_t cl = e ? (size_t)(e - r) : strlen(r), k = strlen(cur);
    if (cl == 1 && *r == '.') {
      memmove(rest, r + 1, strlen(r + 1) + 1);
      continue;
    }
    if (cl == 2 && r[0] == '.' && r[1] == '.') {
      char *q = strrchr(cur, '/');
      if (q)
        *q = 0;
      memmove(rest, r + 2, strlen(r + 2) + 1);
      continue;
    }
    if (k + cl + 2 > PATH_MAX)
      break;
    cur[k] = '/';
    memcpy(cur + k + 1, r, cl);
    cur[k + 1 + cl] = 0;
    memmove(rest, r + cl, strlen(r + cl) + 1);
    if (!exists)
      continue;
    if (cl > NAME_MAX) {
      exists = 0;
      continue;
    }
    ssize_t l = readlink(cur, t, sizeof t - 1);
    if (l >= 0) {
      t[l] = 0;
      if (++hops > 40 || (size_t)snprintf(nx, sizeof nx, "%s/%s", t, rest) >= sizeof nx) {
        exists = 0;
        continue;
      }
      cur[k] = 0;
      if (*t == '/')
        cur[0] = 0;
      strcpy(rest, nx);
      continue;
    }
    struct stat st;
    if (lstat(cur, &st))
      exists = 0;
  }
  if (!cur[0])
    strcpy(cur, "/");
  strcpy(out, cur);
  return 0;
}
static const char *policy, *policypath;
static size_t policylen;
static int askopen(const char *path, const char *real, const char *mode, int excl);
// a directory read is not asked about (listing it is not opening a file), except where vp_openask opens it to act on it
static __thread int forceask;
// what a utility opens, with a policy: shown, then exactly that is opened
// A failed link walk (p == NULL) still asks about the original path.
static int popen_(int at, const char *shown, const char *p, int fl, int m) {
  char base[PATH_MAX], real[PATH_MAX];
  int acc = fl & O_ACCMODE, excl = (fl & O_CREAT) && (fl & O_EXCL),
      h = p ? orec(at, p, excl ? O_NOFOLLOW : fl & O_NOFOLLOW, base, real) : -1;
  struct stat s;
  int fd = -1, e;
  const char *md = acc == O_RDONLY ? "<" : fl & O_APPEND ? ">>" : acc == O_RDWR && !(fl & O_TRUNC) ? "<>" : ">";
  // (it does not resolve: the policy answers first, about where it would lead)
  // (lexreal -1: p names nothing, refused alike whatever exists; -2: where it leads cannot be told, refused)
  if (h < 0) {
    e = errno;
    int lr = lexreal(at, p ? p : shown, real);
    if (lr == -2 || (!lr && askopen(shown, real, md, excl)))
      e = EACCES;
    errno = e;
    return -1;
  }
  if (!*base && fstat(h, &s)) {
    e = errno;
    goto out;
  }
  if (!*base && vp_isown(h)) {
    e = EACCES;
    goto out;
  } // the runtime's own (vp_ownobj)
  // (asked before what is there shows: exists, a link, missing)
  if (!(!*base && S_ISDIR(s.st_mode) && acc == O_RDONLY && !forceask) && askopen(shown, real, md, excl)) {
    e = EACCES;
    goto out;
  }
  if (!*base && excl) {
    e = EEXIST;
    goto out;
  }
  if (!*base && S_ISLNK(s.st_mode)) {
    e = ELOOP;
    goto out;
  }
  if (*base && !(fl & O_CREAT)) {
    e = ENOENT;
    goto out;
  }
  if (*base)
    fd = openat(h, base, fl | O_CLOEXEC | O_NOFOLLOW, m);
  else {
    char t[64];
    snprintf(t, sizeof t, "/proc/thread-self/fd/%d", h);
    fd = open(t, (fl & ~(O_CREAT | O_EXCL | O_NOFOLLOW)) | O_CLOEXEC);
  }
  e = errno;
out:
  close(h);
  errno = e;
  return fd;
}
static int shown(int fl) {
  return policy && vp_cur && vp_cur->kind == K_APPLET && !(fl & O_PATH);
}
int vp_isown(int fd); // a runtime-owned object (vp_ownobj): never opened for a script by a path
static FILE *fown(FILE *f) {
  if (f && vp_isown(fileno(f))) {
    fclose(f);
    errno = EACCES;
    return 0;
  }
  return f;
}
// a strand's /proc/PID/cmdline (vcmdline) is made, not opened: a utility's open of it is still asked about
static int cmdlineask(int c, const char *p, int fl) {
  if (c >= 0 && shown(fl) && askopen(p, p, "<", 0)) {
    close(c);
    errno = EACCES;
    return -1;
  }
  return c;
}
int vp_open(const char *p, int fl, ...) {
  int m = 0;
  if (fl & O_CREAT) {
    va_list a;
    va_start(a, fl);
    m = va_arg(a, int);
    va_end(a);
  }
  int c = vcmdline(p, fl);
  if (c >= 0)
    return cmdlineask(c, p, fl);
  const char *p0 = p;
  char vb[PATH_MAX];
  p = openpath(AT_FDCWD, p, vb, fl);
  if (!p && !shown(fl))
    return -1;
  int d = endpoint(p);
  if (d >= 0)
    return vp_ownobj(fcntl(d, F_DUPFD_CLOEXEC, 3));
  if (shown(fl))
    return vp_ownobj(popen_(AT_FDCWD, p0, p, fl, m));
  return vp_ownobj(open(p, fl | O_CLOEXEC, m));
}
// an open the policy is asked about even for a directory read: sync -f DIR acts on what holds it
int vp_openask(const char *p, int fl) {
  forceask = 1;
  int fd = vp_open(p, fl);
  int e = errno;
  forceask = 0;
  errno = e;
  return fd;
}
// for C modules of Lua utilities
int vp_sopen(const char *p, int fl, int m) {
  const char *p0 = p;
  char vb[PATH_MAX];
  p = openpath(AT_FDCWD, p, vb, fl);
  if (!p && !policy)
    return -1;
  if (policy && !vp_cur) {
    errno = EACCES;
    return -1;
  } /* no strand to ask for: refused */
  return vp_ownobj(policy ? popen_(AT_FDCWD, p0, p, fl, m) : open(p, fl | O_CLOEXEC, m));
}
int vp_openat(int at, const char *p, int fl, ...) {
  int m = 0;
  if (fl & O_CREAT) {
    va_list a;
    va_start(a, fl);
    m = va_arg(a, int);
    va_end(a);
  }
  int c = vcmdline(p, fl);
  if (c >= 0)
    return cmdlineask(c, p, fl);
  const char *p0 = p;
  char vb[PATH_MAX];
  p = openpath(at, p, vb, fl);
  if (!p && !shown(fl))
    return -1;
  if (shown(fl)) {
    char f[PATH_MAX];
    if (!p || *p == '/' || at == AT_FDCWD || fdpath(at, f) || strlen(f) + strlen(p) + 2 > PATH_MAX)
      return vp_ownobj(popen_(at, p0, p, fl, m));
    strcat(f, "/");
    strcat(f, p);
    return vp_ownobj(popen_(at, f, p, fl, m));
  }
  return vp_ownobj(openat(at, p, fl | O_CLOEXEC, m));
} // (close-on-exec as vp_open: never passed to a program a strand of the utility runs)
FILE *vp_fopen(const char *p, const char *m) {
  const char *p0 = p;
  char vb[PATH_MAX];
  p = openpath(AT_FDCWD, p, vb, strchr(m, 'x') ? O_CREAT | O_EXCL : 0);
  if (!p && !shown(0))
    return 0;
  int d = endpoint(p);
  if (d >= 0) {
    int n = vp_ownobj(fcntl(d, F_DUPFD_CLOEXEC, 3));
    return n < 0 ? 0 : vp_track(fdopen(n, m));
  }
  if (shown(0)) {
    int plus = strchr(m, '+') != 0, fl = *m == 'r' ? 0 : *m == 'w' ? O_CREAT | O_TRUNC : O_CREAT | O_APPEND;
    fl |= plus ? O_RDWR : *m == 'r' ? O_RDONLY : O_WRONLY;
    if (strchr(m, 'x'))
      fl |= O_EXCL;
    int fd = vp_ownobj(popen_(AT_FDCWD, p0, p, fl, 0666));
    if (fd < 0)
      return 0;
    FILE *f = fdopen(fd, m);
    if (!f)
      close(fd);
    return vp_track(f);
  }
  char mm[8];
  snprintf(mm, sizeof mm, "%se", m);
  return vp_track(fown(fopen(p, mm)));
}
_Noreturn void vp_exit(int s) {
  vp_cur->status = s & 255;
  longjmp(vp_cur->jb, 1);
}
#define BIT(s) (1ull << ((s) & 63))
#define HARMLESS(s)                                                                                                    \
  ((s) == SIGCHLD || (s) == SIGCONT || (s) == SIGWINCH || (s) == SIGURG || (s) == SIGSTOP || (s) == SIGTSTP ||         \
   (s) == SIGTTIN || (s) == SIGTTOU) // do not end a strand
static void post(Vp *v, int s) {
  atomic_fetch_or(&v->pend, BIT(s));
}
// lowest set bit of x (not 0); plain C, so compilers without __builtin_ctzll build it
static int lowbit(unsigned long long x) {
  int b = 0;
  while (!(x & 1)) {
    x >>= 1;
    b++;
  }
  return b;
}
// the next one to act on: KILL, then those that end the strand, then trapped ones
static int nextsig(Vp *v, unsigned long long among) {
  unsigned long long p = atomic_load(&v->pend) & among;
  if (!p)
    return 0;
  if (p & BIT(9))
    return 9;
  unsigned long long f = p & ~atomic_load(&v->trapmask);
  int b = lowbit(f ? f : p);
  return b ? b : 64;
}
static int takesig(Vp *v, unsigned long long among) {
  int s;
  while ((s = nextsig(v, among)) && !(atomic_fetch_and(&v->pend, ~BIT(s)) & BIT(s)))
    ;
  return s;
}
int vp_restricted(void) {
  return policy || (vp_cur && vp_cur->untrusted);
}
// the utilities' hard links and device nodes (spec/06): refused while restricted, as no open event would see them.
// A hard link is a second path to a file whose path a policy denies; a node is a FIFO, a socket or a device
int vp_linkat(int d, const char *a, int e, const char *b, int fl) {
  if (vp_restricted()) {
    errno = EPERM;
    return -1;
  }
  char from[PATH_MAX], to[PATH_MAX];
  a = fl & AT_SYMLINK_FOLLOW ? openpath(d, a, from, 0) : entrypath(d, a, from);
  if (!a)
    return -1;
  b = entrypath(e, b, to);
  return b ? linkat(d, a, e, b, fl) : -1;
}
int vp_link(const char *a, const char *b) {
  return vp_linkat(AT_FDCWD, a, AT_FDCWD, b, 0);
}
int vp_mknod(const char *p, mode_t m, dev_t d) {
  if (vp_restricted()) {
    errno = EPERM;
    return -1;
  }
  return mknod(p, m, d);
}
int vp_mknodat(int f, const char *p, mode_t m, dev_t d) {
  if (vp_restricted()) {
    errno = EPERM;
    return -1;
  }
  return mknodat(f, p, m, d);
}
int vp_mkfifo(const char *p, mode_t m) {
  if (vp_restricted()) {
    errno = EPERM;
    return -1;
  }
  return mkfifo(p, m);
}
int vp_mkfifoat(int f, const char *p, mode_t m) {
  if (vp_restricted()) {
    errno = EPERM;
    return -1;
  }
  return mkfifoat(f, p, m);
}
// toybox's temporary files (sed -i, patch, dos2unix, ln -f): made through vp_open, so a policy is asked as for any new
// file
int vp_mkstemp(char *t) {
  size_t n = strlen(t);
  if (n < 6 || strcmp(t + n - 6, "XXXXXX")) {
    errno = EINVAL;
    return -1;
  }
  static const char a[] = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";
  for (int i = 0; i < 100; i++) {
    unsigned char r[8];
    if (getrandom(r, 6, GRND_NONBLOCK) != 6) {
      struct timespec ts;
      clock_gettime(CLOCK_MONOTONIC, &ts);
      unsigned long long x =
          (unsigned long long)ts.tv_nsec * 2654435761u ^ (unsigned long long)(uintptr_t)t ^ (unsigned)i;
      memcpy(r, &x, 8);
    }
    for (int k = 0; k < 6; k++)
      t[n - 6 + k] = a[r[k] % 62];
    int fd = vp_open(t, O_RDWR | O_CREAT | O_EXCL, 0600);
    if (fd >= 0 || errno != EEXIST)
      return fd;
  }
  errno = EEXIST;
  return -1;
}
// a name a utility removes, replaces or renames something over (sed -i and its backup, patch, tar -x, cp -f, ln -f):
// under a policy, first asked as a write of that name, from directory `at`. The name itself, never where a link leads;
// a name that does not resolve is asked where it would lead, so a denied tree does not tell what is in it
static int askrep(int at, const char *p, int excl) {
  char vb[PATH_MAX], base[PATH_MAX], real[PATH_MAX], f[PATH_MAX];
  const char *q = entrypath(at, p, vb);
  int h = q ? orec(at, q, O_NOFOLLOW, base, real) : -1;
  if (h >= 0)
    close(h);
  else {
    int e = errno, lr = lexreal(at, q ? q : p, real);
    if (lr) {
      errno = lr == -2 ? EACCES : e;
      return -1;
    }
  }
  if (*p != '/' && at != AT_FDCWD && !fdpath(at, f) && strlen(f) + strlen(p) + 2 <= PATH_MAX) {
    strcat(f, "/");
    strcat(f, p);
    p = f;
  }
  if (askopen(p, real, ">", excl)) {
    errno = EACCES;
    return -1;
  }
  return 0;
}
int vp_askreplaceat(int at, const char *p) {
  return shown(O_WRONLY) ? askrep(at, p, 0) : 0;
}
int vp_askreplace(const char *p) {
  return vp_askreplaceat(AT_FDCWD, p);
}
// the same for C modules of Lua utilities (as vp_sopen): gzip's input and the file it renames its output over
int vp_saskreplace(const char *p) {
  return policy ? askrep(AT_FDCWD, p, 0) : 0;
}
int vp_saskcreate(const char *p) {
  return policy ? askrep(AT_FDCWD, p, 1) : 0;
}
void vp_poll(void) {
  int s = takesig(vp_cur, ~0ull);
  if (s) {
    vp_cur->sigd = s;
    vp_exit(128 + s);
  }
}
// ---------- lifecycle
static Vp *find(int id);
// ---------- the session's strand table. Our processes of one session (a shell and the jobs it started as processes)
// share it: a virtual pid is unique in the session, ps lists every member's strands and kill reaches them, as a
// child's pid would be seen and reached under bash. A memfd mapped shared (sealed: its size cannot change), handed
// only to our own children. No lock lives in it: entries are claimed by compare-and-swap, a dead member's are taken
// over. It only routes: a member acts on its own records alone, so the table cannot name a target that does not exist
#define VT_MAGIC 0x34747664u
#define VT_SLOTS 16384
#define VT_MEMB 512
#define VT_TRIES 64
// st: incarnation<<2 | state (0 free, 1 held, 2 being claimed): a claim from a value seen earlier fails once the
// slot changed hands. vid: the virtual pid the slot routes (0: none, the record is a process now); the rest is
// what ps shows, written by the owner under seq (odd while it writes)
typedef struct {
  _Atomic unsigned st;
  _Atomic int memb, gen, vid;
  _Atomic unsigned seq;
  int id, pp, kind, sh;
  char nm[64];
  _Atomic unsigned long long pend, gpend;
} VtSlot;
// pid: the member; -1 being claimed; -pid: it is replacing its image (execve), not to be taken while it lives
typedef struct {
  _Atomic int pid, gen;
  _Atomic unsigned long long start;
  _Atomic unsigned word, req, done, ack;
} VtMemb; // ack: the last word the helper has acted on
typedef struct {
  unsigned magic, size;
  _Atomic unsigned ctr;
  VtMemb m[VT_MEMB];
  VtSlot s[VT_SLOTS];
} VtTab;
static ino_t vtino;
static dev_t vtdev; // the table's identity (vp_ownobj)
static VtTab *vt;
static int vthfd = -1, vtme = -1, vtgen, vtsk, vthok;
static pid_t vthtid;
static sem_t
    vthsem; // vthfd: the memfd, open only in the helper thread's own table (a script sees no descriptor of ours)
static long vtfutex(_Atomic unsigned *w, int op, unsigned v, const struct timespec *t) {
  return syscall(SYS_futex, (unsigned *)w, op, v, t, 0, 0);
}
// field 22 of /proc/PID/stat, when it started (with the pid: one process, never a reused number), and its state; 0 when
// unreadable
static unsigned long long pstart(pid_t p, char *state) {
  char f[48], b[1024];
  snprintf(f, sizeof f, "/proc/%d/stat", (int)p);
  int d = open(f, O_RDONLY | O_CLOEXEC);
  if (d < 0)
    return 0;
  ssize_t n = read(d, b, sizeof b - 1);
  close(d);
  if (n <= 0)
    return 0;
  b[n] = 0;
  char *q = strrchr(b, ')');
  if (!q || !q[1])
    return 0;
  q++;
  if (state)
    *state = q[1];
  for (int i = 0; i < 19 && q; i++)
    q = strchr(q + 1, ' ');
  return q ? strtoull(q + 1, 0, 10) : 0;
}
// gone for sure: no such process, or another one under that number. Anything else (no descriptor left, /proc
// unreadable) counts as alive: never take a live member's entries on a guess
static int pgone(pid_t p, unsigned long long st) {
  if (kill(p, 0) && errno == ESRCH)
    return 1;
  unsigned long long s = pstart(p, 0);
  return s && s != st;
}
static int vtlive(int m, int gen) {
  if (m < 0 || m >= VT_MEMB)
    return 0;
  VtMemb *b = &vt->m[m];
  int p = atomic_load(&b->pid);
  if (p <= 0 || atomic_load(&b->gen) != gen)
    return 0;
  if (p == getpid())
    return m == vtme && gen == vtgen;
  return !pgone(p, atomic_load(&b->start));
}
static int vtjoin(void) {
  pid_t me = getpid();
  unsigned long long st = pstart(me, 0);
  if (!st)
    return 0;
  for (int i = 0; i < VT_MEMB; i++) {
    VtMemb *b = &vt->m[i];
    int p = atomic_load(&b->pid);
    if (p == -1 || (p != 0 && !pgone(p < 0 ? -p : p, atomic_load(&b->start))))
      continue;
    if (!atomic_compare_exchange_strong(&b->pid, &p, -1))
      continue;
    atomic_store(&b->start, st);
    atomic_store(&b->word, 0);
    atomic_store(&b->req, 0);
    atomic_store(&b->done, 0);
    vtgen = atomic_fetch_add(&b->gen, 1) + 1;
    vtme = i;
    atomic_store(&b->pid, me);
    return 1;
  }
  return 0;
}
static int vtclaim(int id) {
  VtSlot *s = &vt->s[id % VT_SLOTS];
  unsigned o = atomic_load(&s->st), k = o & 3;
  if (k == 2 || (k == 1 && vtlive(atomic_load(&s->memb), atomic_load(&s->gen))))
    return -1; // free, or a dead member's
  unsigned inc = (o >> 2) + 1;
  if (!atomic_compare_exchange_strong(&s->st, &o, inc << 2 | 2))
    return -1;
  unsigned q = atomic_load(&s->seq);
  if (q & 1)
    atomic_store(&s->seq, q + 1); // its last owner died while writing
  atomic_store(&s->memb, vtme);
  atomic_store(&s->gen, vtgen);
  atomic_store(&s->vid, id);
  s->sh = 0;
  atomic_store(&s->pend, 0);
  atomic_store(&s->gpend, 0);
  atomic_store(&s->st, inc << 2 | 1);
  return id % VT_SLOTS;
}
static VtSlot *vtmine(int k) {
  VtSlot *s = &vt->s[k];
  return (atomic_load(&s->st) & 3) == 1 && atomic_load(&s->memb) == vtme && atomic_load(&s->gen) == vtgen ? s : 0;
}
static void vtunroute(Vp *v) {
  VtSlot *s = vt && v->vs ? vtmine(v->vs - 1) : 0;
  if (s)
    atomic_store(&s->vid, 0);
} // its id is a process's now (or none): still shown, no longer reached by the old number
// a kill from another member: the bits wait in the slot, its owner is woken and delivers them to its own record
static int vtkill(int id, int sig, int grp) {
  if (!vt || vtme < 0 || id < VPID0)
    return ESRCH;
  VtSlot *s = &vt->s[id % VT_SLOTS];
  unsigned o = atomic_load(&s->st);
  int m = atomic_load(&s->memb), g = atomic_load(&s->gen);
  if ((o & 3) != 1 || atomic_load(&s->vid) != id || (m == vtme && g == vtgen) || !vtlive(m, g))
    return ESRCH;
  if (!sig)
    return 0;
  _Atomic unsigned long long *w = grp ? &s->gpend : &s->pend;
  atomic_fetch_or(w, BIT(sig));
  if (atomic_load(&s->st) != o || atomic_load(&s->vid) != id) {
    atomic_fetch_and(w, ~BIT(sig));
    return ESRCH;
  } // it changed hands meanwhile
  VtMemb *b = &vt->m[m];
  unsigned nw = atomic_fetch_add(&b->word, 1) + 1;
  vtfutex(&b->word, FUTEX_WAKE, INT_MAX, 0);
  // delivered before we return, as kill(2) leaves a signal pending: `kill A B` reaches A first (bats kills its test
  // shell, then the test's sleep: the shell must have the signal when it sees the sleep end). A stopped member is not
  // waited for; a stuck one at most 2 s (100 ms was seen to be too short on a busy host)
  char sta = 0;
  int p = atomic_load(&b->pid);
  if (p > 0) {
    pstart(p, &sta);
    if (sta == 'T' || sta == 't')
      return 0;
  }
  for (int i = 0; i < 400; i++) {
    unsigned a = atomic_load(&b->ack);
    if ((int)(a - nw) >= 0 || atomic_load(&b->pid) <= 0)
      break;
    struct timespec to = {0, 5000000};
    vtfutex(&b->ack, FUTEX_WAIT, a, &to);
  }
  return 0;
}
typedef struct {
  int id, pp, kind;
  char nm[64];
} PsRow;
static int psrow(Vp *v, PsRow *r);
static void cancel(Vp *v, int sig);
static void groupsig(Vp *v, int sig);
static void kickmon(void);
static void vtsync(void) {
  for (Vp *v = all; v; v = v->next) {
    VtSlot *s = v->vs ? vtmine(v->vs - 1) : 0;
    if (!s)
      continue;
    PsRow r;
    int sh = v->parent && psrow(v, &r); // a process's first strand is the process: /proc and its launcher show it
    atomic_fetch_add(&s->seq, 1);
    s->sh = sh;
    if (sh) {
      s->id = r.id;
      s->pp = r.pp;
      s->kind = r.kind;
      memcpy(s->nm, r.nm, sizeof s->nm);
    }
    atomic_fetch_add(&s->seq, 1);
  }
}
// a real signal sent to this process before something else happened here (a child ended, a strand of ours was sent a
// signal through the table) is posted first: `kill -TERM $$ $kid` runs the shell's TERM trap before the shell goes on
// from the command that died, as in bash, also when $kid is a strand. The handler may not have run yet (the signal is
// pending in the process) or sigwake may not have posted it: wait, briefly (at most 0.2 s), for both
static void onreal(int, siginfo_t *, void *);
static void sigsettle(void) {
  for (int t = 0; t < 4000; t++) {
    sigset_t p;
    int any = 0;
    if (!sigpending(&p))
      for (int s = 1; s < 32 && !any; s++)
        if (s != SIGCHLD && sigismember(&p, s)) {
          struct sigaction q;
          if (!sigaction(s, 0, &q) && (q.sa_flags & SA_SIGINFO) && q.sa_sigaction == onreal)
            any = 1;
        }
    if (!any && (!atomic_load(&swon) || atomic_load(&swdone) == atomic_load(&swin)))
      return;
    usleep(50);
  }
}
// the helper: delivers what other members sent (under mu, to the record the slot still routes for) and writes rows when
// asked close lo..hi in this thread's table. close_range may be refused (a seccomp filter) or refuse ~0 as its end
// (gVisor 2024: EINVAL): then one at a time, up to the descriptor limit. A helper thread that unshared its table and
// kept a copy of a pipe's write end would hold the pipe open: a $( ) would never see its end
static void closefds(unsigned lo, unsigned hi) {
  if (!syscall(SYS_close_range, lo, hi, 0u))
    return;
  if (hi > (unsigned)INT_MAX && !syscall(SYS_close_range, lo, (unsigned)INT_MAX, 0u))
    return;
  struct rlimit r;
  unsigned top = !getrlimit(RLIMIT_NOFILE, &r) && r.rlim_cur < (1u << 20) ? (unsigned)r.rlim_cur : (1u << 20);
  for (unsigned i = lo; i <= hi && i < top; i++)
    close((int)i);
}
// this thread's id as /proc names it: a /proc mounted for another pid namespace (bwrap --unshare-pid without --proc,
// nsjail without its own) numbers threads its own way, and gettid's number is not there
static pid_t proctid(void) {
  char l[64];
  ssize_t n = readlink("/proc/thread-self", l, sizeof l - 1);
  if (n > 0) {
    l[n] = 0;
    const char *t = strstr(l, "/task/");
    if (t && atoi(t + 6) > 0)
      return atoi(t + 6);
  }
  return (pid_t)syscall(SYS_gettid);
}
static void *vthelper(void *a) {
  int f = (int)(intptr_t)a;
  if (unshare(CLONE_FILES)) {
    vthok = 0;
    sem_post(&vthsem);
    return 0;
  } // cannot hold the descriptor alone: no table here
  if (f > 0)
    closefds(0u, (unsigned)f - 1);
  closefds((unsigned)f + 1, ~0u);
  vthfd = f;
  vthtid = proctid();
  vthok = 1;
  sem_post(&vthsem);
  VtMemb *b = &vt->m[vtme];
  for (;;) {
    unsigned w = atomic_load(&b->word), rq = atomic_load(&b->req);
    int hit = 0;
    sigsettle();
    pthread_mutex_lock(&mu);
    for (Vp *v = all; v; v = v->next) {
      VtSlot *s = v->vs ? vtmine(v->vs - 1) : 0;
      if (!s)
        continue;
      unsigned long long p = atomic_exchange(&s->pend, 0), g = atomic_exchange(&s->gpend, 0);
      if (!(p | g) || v->id != atomic_load(&s->vid) || v->done)
        continue;
      for (int k = 1; k <= 64; k++) {
        if (p & BIT(k)) {
          cancel(v, k);
          hit = 1;
        }
        if ((g & BIT(k)) && !v->done) {
          groupsig(v, k);
          hit = 1;
        }
      }
    } // as vsig and vgsig
    if (hit) {
      pthread_cond_broadcast(&cv);
      kickmon();
    }
    if (rq != atomic_load(&b->done))
      vtsync();
    pthread_mutex_unlock(&mu);
    if (rq != atomic_load(&b->done)) {
      atomic_store(&b->done, rq);
      vtfutex(&b->done, FUTEX_WAKE, INT_MAX, 0);
    }
    atomic_store(&b->ack, w);
    vtfutex(&b->ack, FUTEX_WAKE, INT_MAX, 0); // what was posted before word reached w is delivered
    vtfutex(&b->word, FUTEX_WAIT, w, 0);
  }
  return 0;
}
static int vtstart(int f) {
  sem_init(&vthsem, 0, 0);
  sigset_t bl, o;
  sigfillset(&bl);
  pthread_sigmask(SIG_SETMASK, &bl, &o);
  pthread_t t;
  int r = pthread_create(&t, 0, vthelper, (void *)(intptr_t)f);
  pthread_sigmask(SIG_SETMASK, &o, 0);
  if (r)
    return 0;
  pthread_detach(t);
  while (sem_wait(&vthsem) && errno == EINTR)
    ;
  return vthok;
}
// a descriptor of the table for a child we start (the caller's own table, close-on-exec; -1: none)
static int dupfd(int fd);
__attribute__((noinline)) static int vtopen(void) {
  if (!vt || vthfd < 0)
    return -1;
  char p[64];
  snprintf(p, sizeof p, "/proc/self/task/%d/fd/%d", (int)vthtid, vthfd);
  int n = open(p, O_RDWR | O_CLOEXEC);
  if (n < 0)
    return -1;
  int h = dupfd(n);
  if (h >= 0) {
    close(n);
    n = h;
  }
  return n;
}
// the other members' strands as ps shows them: each live one that is not stopped is asked to write its rows first
// (one that does not answer soon shows what it wrote last)
static int vtrows(PsRow **rp, int **own, int n, int *cap) {
  if (!vt || vtme < 0)
    return n;
  unsigned want[VT_MEMB];
  char ok[VT_MEMB];
  for (int i = 0; i < VT_MEMB; i++) {
    want[i] = 0;
    ok[i] = 0;
    if (i == vtme)
      continue;
    VtMemb *b = &vt->m[i];
    int p = atomic_load(&b->pid);
    if (p <= 0)
      continue;
    char sta = 0;
    unsigned long long st = pstart(p, &sta);
    if (st && st != atomic_load(&b->start))
      continue;
    if (!st && pgone(p, atomic_load(&b->start)))
      continue;
    ok[i] = 1;
    if (sta == 'T' || sta == 't')
      continue;
    want[i] = atomic_fetch_add(&b->req, 1) + 1;
    atomic_fetch_add(&b->word, 1);
    vtfutex(&b->word, FUTEX_WAKE, INT_MAX, 0);
  }
  struct timespec t0, t;
  clock_gettime(CLOCK_MONOTONIC, &t0);
  for (int i = 0; i < VT_MEMB; i++)
    while (want[i]) {
      unsigned d = atomic_load(&vt->m[i].done);
      if ((int)(d - want[i]) >= 0 || atomic_load(&vt->m[i].pid) <= 0)
        break;
      clock_gettime(CLOCK_MONOTONIC, &t);
      long ms = (t.tv_sec - t0.tv_sec) * 1000 + (t.tv_nsec - t0.tv_nsec) / 1000000;
      if (ms >= 300)
        break;
      struct timespec to = {0, 20000000};
      vtfutex(&vt->m[i].done, FUTEX_WAIT, d, &to);
    }
  for (int k = 0; k < VT_SLOTS; k++) {
    VtSlot *s = &vt->s[k];
    if ((atomic_load(&s->st) & 3) != 1)
      continue;
    int m = atomic_load(&s->memb);
    if (m < 0 || m >= VT_MEMB || m == vtme || !ok[m] || atomic_load(&s->gen) != atomic_load(&vt->m[m].gen))
      continue;
    PsRow r;
    int sh = 0, tries = 0;
    unsigned a, z;
    do {
      a = atomic_load(&s->seq);
      sh = s->sh;
      r.id = s->id;
      r.pp = s->pp;
      r.kind = s->kind;
      memcpy(r.nm, s->nm, sizeof r.nm);
      z = atomic_load(&s->seq);
    } while ((a != z || (a & 1)) && ++tries < 100);
    if (!sh || tries >= 100)
      continue;
    r.nm[63] = 0;
    int dup = 0;
    for (int i = 0; i < n && !dup; i++)
      if ((*rp)[i].id == r.id) {
        dup = 1;
        if (r.id == getpid() && r.kind == K_PROC)
          (*rp)[i].pp = r.pp;
      }
    if (dup)
      continue; // this process as its launcher placed it
    if (n == *cap) {
      PsRow *q = realloc(*rp, 2 * *cap * sizeof *q);
      int *o = realloc(*own, 2 * *cap * sizeof *o);
      if (q)
        *rp = q;
      if (o)
        *own = o;
      if (!q || !o)
        break;
      *cap *= 2;
    }
    (*rp)[n] = r;
    (*own)[n] = atomic_load(&vt->m[m].pid);
    n++;
  }
  return n;
}
// the table: inherited from the dsh that started us (DSH_VPTAB), else a new session's. 0: none (ids stay this
// process's) our own memfds (the strand table, the policy copy, a strand's state for its process) are not the user's
// files: a file size limit the shell was started under must not kill it over them. Around such a write SIGXFSZ is
// ignored and the soft limit raised as far as the hard one goes; past the hard one the write fails (EFBIG) and the
// caller copes The limit and the signal's action are the process's: strands that do this at once share one window
// (counted under fszmu), the first saves what was there and the last puts it back, so that no strand restores another's
// raised limit
typedef struct {
  int on;
} Fsz;
static pthread_mutex_t fszmu = PTHREAD_MUTEX_INITIALIZER;
static int fszn, fszraised, fszsaved;
static struct sigaction fszsa;
static struct rlimit fszrl;
static void fszon(Fsz *g) {
  int e = errno;
  pthread_mutex_lock(&fszmu);
  g->on = 1;
  if (!fszn++) {
    fszsaved = fszraised = 0;
    if (!getrlimit(RLIMIT_FSIZE, &fszrl) && fszrl.rlim_cur != RLIM_INFINITY) {
      fszsaved = 1;
      struct sigaction ig = {0};
      ig.sa_handler = SIG_IGN;
      sigaction(SIGXFSZ, &ig, &fszsa);
      if (fszrl.rlim_cur != fszrl.rlim_max) {
        struct rlimit r = {fszrl.rlim_max, fszrl.rlim_max};
        fszraised = !setrlimit(RLIMIT_FSIZE, &r);
      }
    }
  }
  pthread_mutex_unlock(&fszmu);
  errno = e;
}
static void fszoff(Fsz *g) {
  if (!g->on)
    return;
  g->on = 0;
  int e = errno;
  pthread_mutex_lock(&fszmu);
  if (!--fszn && fszsaved) {
    if (fszraised)
      setrlimit(RLIMIT_FSIZE, &fszrl);
    sigaction(SIGXFSZ, &fszsa, 0);
    fszsaved = fszraised = 0;
  }
  pthread_mutex_unlock(&fszmu);
  errno = e;
}
static int vtinit(void) {
  const char *e = getenv("DSH_VPTAB");
  int f = -1;
  int seals = F_SEAL_SHRINK | F_SEAL_GROW;
  if (e) {
    f = atoi(e);
    unsetenv("DSH_VPTAB");
    struct stat st;
    VtTab *t = MAP_FAILED;
    int sl = f >= 3 ? fcntl(f, F_GET_SEALS) : -1;
    if (sl < 0 || (sl & seals) != seals || fstat(f, &st) || st.st_size != (off_t)sizeof(VtTab) ||
        (t = mmap(0, sizeof(VtTab), PROT_READ | PROT_WRITE, MAP_SHARED, f, 0)) == MAP_FAILED || t->magic != VT_MAGIC ||
        t->size != sizeof(VtTab)) {
      if (t != MAP_FAILED)
        munmap(t, sizeof(VtTab));
      static const char m[] = "dialectsh: DSH_VPTAB: not a session's strand table\n";
      ssize_t w = write(2, m, sizeof m - 1);
      (void)w;
      _exit(125);
    }
    vt = t;
    fcntl(f, F_SETFD, FD_CLOEXEC);
  } else {
    f = memfd_create("dsh-strands", MFD_CLOEXEC | MFD_ALLOW_SEALING);
    Fsz g;
    fszon(&g);
    int tr = f < 0 || ftruncate(f, sizeof(VtTab));
    fszoff(&g);
    if (tr || fcntl(f, F_ADD_SEALS, seals)) {
      if (f >= 0)
        close(f);
      return 0;
    }
    VtTab *t = mmap(0, sizeof(VtTab), PROT_READ | PROT_WRITE, MAP_SHARED, f, 0);
    if (t == MAP_FAILED) {
      close(f);
      return 0;
    }
    t->magic = VT_MAGIC;
    t->size = sizeof(VtTab);
    vt = t;
  }
  int g = dupfd(f);
  if (g >= 0) {
    close(f);
    f = g;
  }
  if (!vtjoin() || !vtstart(f)) {
    if (vtme >= 0)
      atomic_store(&vt->m[vtme].pid, 0);
    vtme = -1;
    munmap(vt, sizeof(VtTab));
    vt = 0;
    close(f);
    return 0;
  } // the helper keeps it (a helper that failed has returned)
  {
    struct stat st;
    if (!fstat(f, &st)) {
      vtino = st.st_ino;
      vtdev = st.st_dev;
    }
  }
  close(f);
  return 1;
}
static int wrapped;      // the counter came round: skip ids a record still holds (as its id or as a parent)
static int newid(void) { // under mu; ids stay in [VPID0, INT_MAX]: a pid_t, never negative (kill would read a group)
  vtsk = -1;
  if (vt)
    for (int t = 0; t < VT_TRIES; t++) {
      unsigned u = atomic_fetch_add(&vt->ctr, 1);
      int id = VPID0 + (int)(u % (unsigned)(INT_MAX - VPID0));
      if ((vtsk = vtclaim(id)) >= 0)
        return id;
    } // the session's counter
  if (vt)
    wrapped = 1; // the table is full: ids from our own counter, checked against our records (the session's may repeat:
                 // not routed)
  for (;;) {
    int id = nextid;
    if (nextid == INT_MAX) {
      nextid = VPID0;
      wrapped = 1;
    } else
      nextid++;
    if (!wrapped)
      return id;
    int used = 0;
    for (Vp *v = all; v && !used; v = v->next)
      used = v->id == id || v->parent == id;
    if (!used)
      return id;
  }
}
// in a child between fork and exec: the limits its strand set (ulimit). Only setrlimit: safe after vfork
static void applyrl(const Vp *v) {
  if (v)
    for (int k = 0; k < RLIM_NLIMITS; k++)
      if (v->rlset & (1u << k))
        setrlimit(k, &v->rl[k]);
}
// our own binary is not limited at its exec (the runtime writes its own files, starts threads): it gets the limits as
// DSH_RLIM=res:cur:max,... and a utility takes them for real once it is about to run (rlapply); a shell keeps them
// for what it starts. ev: a malloc'd list (freelist), returned grown
static char **rladd(char **ev, const Vp *v) {
  if (!v->rlset)
    return ev;
  int k = 0, z = 0;
  while (ev[k])
    k++;
  ev = realloc(ev, (k + 2) * sizeof *ev);
  for (int i = 0; i < k; i++)
    if (strncmp(ev[i], "DSH_RLIM=", 9))
      ev[z++] = ev[i];
    else
      free(ev[i]);
  char *b = malloc(16 + RLIM_NLIMITS * 48), *q = b;
  q += sprintf(q, "DSH_RLIM=");
  for (int r = 0; r < RLIM_NLIMITS; r++)
    if (v->rlset & (1u << r))
      q += sprintf(q, "%s%d:%llu:%llu", q[-1] == '=' ? "" : ",", r, (unsigned long long)v->rl[r].rlim_cur,
                   (unsigned long long)v->rl[r].rlim_max);
  ev[z++] = b;
  ev[z] = 0;
  return ev;
}
static void rlenv(Vp *m) {
  const char *e = getenv("DSH_RLIM");
  if (!e)
    return;
  while (*e) {
    int r;
    unsigned long long c, x;
    int n = 0;
    if (sscanf(e, "%d:%llu:%llu%n", &r, &c, &x, &n) != 3 || n <= 0)
      break;
    if (r >= 0 && r < RLIM_NLIMITS) {
      m->rl[r].rlim_cur = (rlim_t)c;
      m->rl[r].rlim_max = (rlim_t)x;
      m->rlset |= 1u << r;
    }
    e += n;
    if (*e == ',')
      e++;
    else
      break;
  }
  unsetenv("DSH_RLIM");
}
// a new record; 0: no memory for it (the caller fails the launch). Tests only (DSH_TESTNOMEM): nomemrec fails every
// record but the main one, nomemcode the copy of a strand's code
static int nomemrec, nomemcode;
static Vp *vnewbg(int kind, int bg) {
  Vp *v = nomemrec && vp_cur ? 0 : calloc(1, sizeof *v);
  if (!v)
    return 0;
  v->kind = kind;
  v->bg = bg;
  v->parent = vp_cur ? vp_cur->id : 0;
  if (vp_cur) {
    memcpy(v->rl, vp_cur->rl, sizeof v->rl);
    v->rlset = vp_cur->rlset;
  }
  v->scope = v->newscope = vp_cur ? vp_cur->newscope : 0;
  v->untrusted = vp_cur ? vp_cur->untrusted : 0;
  v->acct = vp_cur ? vp_cur->acct : 0;
  pthread_mutex_lock(&mu);
  {
    static unsigned long long g;
    v->gen = ++g;
  }
  v->id = newid();
  v->vs = vtsk + 1;
  v->next = all;
  all = v;
  pthread_mutex_unlock(&mu);
  return v;
}
static Vp *vnew(int kind) {
  return vnewbg(kind, 0);
}
static void closeall(Vp *v) {
  v->closing = 1;
  for (int i = 0; i < v->nfiles; i++)
    if (v->files[i])
      fclose(v->files[i]);
  free(v->files);
  v->files = 0;
  v->nfiles = 0;
  for (int i = 0; i < 3; i++)
    if (v->f[i]) {
      fclose(v->f[i]);
      v->f[i] = 0;
    }
  closefds(0u, ~0u);
}
static void freeenv(char **e) {
  if (e) {
    for (char **p = e; *p; p++)
      free(*p);
    free(e);
  }
}
static void envdrop(Vp *v) {
  freeenv(v->env0);
  if (v->envch) {
    acct_charge(v->acct, -v->envch);
    v->envch = 0;
  }
}
// a pipeline stage's reservation (vp.strand's reserve): a strand slot for its command, counted with its own, and its
// command's environment copy charged ahead. Its first launch takes it over (launch, l_applet); it goes when the
// command runs here, in place (vp.unreserve), is a process (l_spawn), or the stage ends without one
// ---------- the session's strand count (R.limits.strands, spec/16 §1). One memfd page set, made by the first process
// of a session as it starts and handed only to our own re-exec (DSH_VPCNT, as DSH_VPTAB; also to an untrusted one,
// which gets no strand table): a process strand, and our own binary launched or exec'd while untrusted or under a
// policy (childenv). It holds the live total and one cell per process: a cell's word is its owner's token (high half)
// and the slots that process holds (low half). Every count change goes to the total and to the process's own cell.
// A process strand's own slot (two for a stage) is in its own cell, from its launch, so what a cell holds is work of
// that process: its own slot, its threads' and utilities' slots. A cell is released by taking it to 0 and the slots it
// held off the total: by the process at a clean exit, or by its parent when it reaps it, whoever comes first (the
// token tells a cell taken over since). So a job killed with KILL leaks nothing, and a parent that exits takes nothing
// off for the jobs that outlive it; only the cell of an orphan that dies uncleanly stays held: that fails closed.
// vc, vcme and vctok are set while the process starts (vcinherit, strandmain, vcshare), before any strand or utility
// thread exists, and never change after: what counts reads them without a lock. A process that has no page (no memfd
// on the host) counts in itself (vclocal); an untrusted or policy launch of a process strand is then refused (EAGAIN,
// with the reason), as it is with no cell left
#define VC_MAGIC 0x746e6376u
#define VC_CELLS 4096
typedef struct {
  unsigned magic, size;
  _Atomic int total;
  _Atomic unsigned tok, hint;
  _Atomic unsigned long long cell[VC_CELLS], own[VC_CELLS];
} VcTab;
static VcTab vclocal;
static VcTab *_Atomic vc = &vclocal;
static int vcfd = -1, vcme = -1;
static pid_t vchtid;
static sem_t vchsem;
static int vchok;
static unsigned vctok;
static ino_t vcino;
static dev_t vcdev;
static void cellfree(int i, unsigned tok);
static int vcsweep(void);
// k more slots in cell i (token tok; -1: none, the total only); check: refused (EAGAIN) past the limit, after the
// cells of processes that are gone are released (vcsweep)
static int cntcell(int i, unsigned tok, int k, int check) {
  VcTab *c = atomic_load(&vc);
  for (int a = 0; atomic_fetch_add(&c->total, k) + k > atomic_load(&strandmax) && check; a++) {
    atomic_fetch_sub(&c->total, k);
    if (a || !vcsweep())
      return EAGAIN;
  }
  if (i >= 0) {
    _Atomic unsigned long long *w = &c->cell[i];
    unsigned long long o = atomic_load(w);
    do {
      if ((unsigned)(o >> 32) != tok) {
        atomic_fetch_sub(&c->total, k);
        return EAGAIN;
      }
    } while (!atomic_compare_exchange_weak(w, &o, o + (unsigned)k));
  } // released: its process is ending
  return 0;
}
// k more slots for this process
static int cntup(int k, int check) {
  return cntcell(vcme, vctok, k, check);
}
static void cntdown(int k) {
  VcTab *c = atomic_load(&vc);
  if (vcme >= 0) {
    _Atomic unsigned long long *w = &c->cell[vcme];
    unsigned long long o = atomic_load(w);
    unsigned d;
    do {
      if ((unsigned)(o >> 32) != vctok)
        return;
      d = (unsigned)o < (unsigned)k ? (unsigned)o : (unsigned)k;
    } while (!atomic_compare_exchange_weak(w, &o, o - d));
    k = (int)d;
  } // released already: so were its slots
  atomic_fetch_sub(&c->total, k);
}
// one slot this process holds passes to cell `to` (a new process's): the total stays. Our cell released already
// (we are ending): the slot went off the total with it, and comes back in its new cell
static void cellpass(int to, unsigned tok) {
  VcTab *c = atomic_load(&vc);
  int had = 1;
  if (vcme >= 0) {
    _Atomic unsigned long long *w = &c->cell[vcme];
    unsigned long long o = atomic_load(w);
    do {
      if ((unsigned)(o >> 32) != vctok || !(unsigned)o) {
        had = 0;
        break;
      }
    } while (!atomic_compare_exchange_weak(w, &o, o - 1));
  }
  if (!had)
    atomic_fetch_add(&c->total, 1);
  _Atomic unsigned long long *w = &c->cell[to];
  unsigned long long o = atomic_load(w);
  do {
    if ((unsigned)(o >> 32) != tok) {
      atomic_fetch_sub(&c->total, 1);
      return;
    }
  } while (!atomic_compare_exchange_weak(w, &o, o + 1));
}
// a cell for a new process: its index, or -1 (none free); *tok its token
static int cellnew(unsigned *tok) {
  VcTab *c = atomic_load(&vc);
  if (c == &vclocal)
    return -1;
  unsigned t;
  do
    t = atomic_fetch_add(&c->tok, 1) + 1;
  while (!t);
  for (int a = 0; a < 2; a++) {
    for (int i = 0; i < VC_CELLS; i++) {
      unsigned h = atomic_fetch_add(&c->hint, 1) % VC_CELLS;
      unsigned long long z = 0;
      if (atomic_compare_exchange_strong(&c->cell[h], &z, (unsigned long long)t << 32)) {
        *tok = t;
        return (int)h;
      }
    }
    if (a || !vcsweep())
      break;
  }
  return -1;
}
// cell i (token tok) belongs to process pid: recorded by its launcher once it exists and by the process as it starts
// (the same pid: an exec keeps it), for vcsweep. Tied to the token: a record for a cell taken over since is not it
static void cellown(int i, unsigned tok, pid_t pid) {
  VcTab *c = atomic_load(&vc);
  if (i < 0 || i >= VC_CELLS || c == &vclocal || pid <= 0)
    return;
  atomic_store(&c->own[i], ((unsigned long long)tok << 32) | (unsigned)pid);
}
// the work of a cell ends with its process; nobody may be left to release it: an orphan that died uncleanly, or one
// that became a program of another kind (exec) and ended. On the way to a refusal (the limit, no cell left) the
// cells whose recorded process no longer exists (kill 0: ESRCH) are released; a zombie still holds its cell until it
// is reaped, a pid used again keeps it held (both fail closed). -> how many were released
static int vcsweep(void) {
  VcTab *c = atomic_load(&vc);
  if (c == &vclocal)
    return 0;
  int n = 0, e = errno;
  for (int i = 0; i < VC_CELLS; i++) {
    unsigned long long w = atomic_load(&c->cell[i]);
    unsigned t = (unsigned)(w >> 32);
    if (!t)
      continue;
    unsigned long long o = atomic_load(&c->own[i]);
    if ((unsigned)(o >> 32) != t)
      continue;
    pid_t p = (pid_t)(unsigned)o;
    if (p <= 0 || kill(p, 0) == 0 || errno != ESRCH)
      continue;
    unsigned long long x = w;
    while ((unsigned)(x >> 32) == t && !atomic_compare_exchange_weak(&c->cell[i], &x, 0))
      ;
    if ((unsigned)(x >> 32) == t) {
      atomic_fetch_sub(&c->total, (int)(unsigned)x);
      n++;
    }
  }
  errno = e;
  return n;
}
static void cellfree(int i, unsigned tok) {
  VcTab *c = atomic_load(&vc);
  if (i < 0 || i >= VC_CELLS || c == &vclocal)
    return;
  _Atomic unsigned long long *w = &c->cell[i];
  unsigned long long o = atomic_load(w);
  while ((unsigned)(o >> 32) == tok)
    if (atomic_compare_exchange_weak(w, &o, 0)) {
      atomic_fetch_sub(&c->total, (int)(unsigned)o);
      return;
    }
}
// this process ends cleanly: its own cell goes
static void vcexit(void) {
  if (vcme >= 0)
    cellfree(vcme, vctok);
}
// the page: inherited (DSH_VPCNT, at start), else made here as the process starts (vcshare). 0: none
static int vcmap(int f, int seals) {
  struct stat st;
  VcTab *t = MAP_FAILED;
  int sl = f >= 3 ? fcntl(f, F_GET_SEALS) : -1;
  if (sl < 0 || (sl & seals) != seals || fstat(f, &st) || st.st_size != (off_t)sizeof(VcTab) ||
      (t = mmap(0, sizeof(VcTab), PROT_READ | PROT_WRITE, MAP_SHARED, f, 0)) == MAP_FAILED)
    return 0;
  if (t->magic != VC_MAGIC || t->size != sizeof(VcTab)) {
    munmap(t, sizeof(VcTab));
    return 0;
  }
  vcino = st.st_ino;
  vcdev = st.st_dev;
  atomic_store(&vc, t);
  return 1;
}
// the page's descriptor is held by a thread with a table of its own (as the strand table's, vthelper): a script
// sees no descriptor of ours. vcopen opens it again for a child. A path to it (/proc/PID/task/TID/fd/N) is refused
// by every open of ours (vp_ownobj)
static void *vcholder(void *a) {
  int f = (int)(intptr_t)a;
  if (unshare(CLONE_FILES)) {
    vchok = 0;
    sem_post(&vchsem);
    return 0;
  }
  if (f > 0)
    closefds(0u, (unsigned)f - 1);
  closefds((unsigned)f + 1, ~0u);
  vcfd = f;
  vchtid = proctid();
  vchok = 1;
  sem_post(&vchsem);
  for (;;)
    pause();
  return 0;
}
static int vchold(int f) {
  sem_init(&vchsem, 0, 0);
  sigset_t bl, o;
  sigfillset(&bl);
  pthread_sigmask(SIG_SETMASK, &bl, &o);
  pthread_attr_t at;
  pthread_attr_init(&at);
  pthread_attr_setstacksize(&at, 1 << 16);
  pthread_t t;
  int r = pthread_create(&t, &at, vcholder, (void *)(intptr_t)f);
  pthread_attr_destroy(&at);
  pthread_sigmask(SIG_SETMASK, &o, 0);
  if (!r) {
    pthread_detach(t);
    while (sem_wait(&vchsem) && errno == EINTR)
      ;
  }
  if (!r && vchok) {
    close(f);
    return 1;
  }
  vcfd = f;
  vchtid = 0;
  return 1;
} // no table of its own (the host refuses unshare, strands are processes): kept in ours
// DSH_VPCNT=FD (a process strand: its cell comes in its state, strandmain) or FD,CELL,TOKEN (our binary launched or
// exec'd: the cell its launcher took for it, or its own): the cell must be held with that token
static _Noreturn void vcbad(const char *m) {
  ssize_t w = write(2, m, strlen(m));
  (void)w;
  _exit(125);
}
static void vcinherit(void) {
  const char *e = getenv("DSH_VPCNT");
  if (!e)
    return;
  char *q;
  long f = strtol(e, &q, 10);
  long cell = -1;
  unsigned long tok = 0;
  if (*q == ',') {
    cell = strtol(q + 1, &q, 10);
    if (*q == ',')
      tok = strtoul(q + 1, &q, 10);
    else
      cell = -2;
  }
  int bad = *q || f < 3 || f > INT_MAX || cell < -1 || cell >= VC_CELLS || (cell >= 0 && (!tok || tok > UINT_MAX));
  unsetenv("DSH_VPCNT");
  if (bad || !vcmap((int)f, F_SEAL_SHRINK | F_SEAL_GROW))
    vcbad("dialectsh: DSH_VPCNT: not a session's strand count\n");
  if (cell >= 0) {
    if ((unsigned)(atomic_load(&atomic_load(&vc)->cell[cell]) >> 32) != (unsigned)tok)
      vcbad("dialectsh: DSH_VPCNT: not a cell of the session's strand count\n");
    vcme = (int)cell;
    vctok = (unsigned)tok;
    cellown(vcme, vctok, getpid());
  }
  fcntl((int)f, F_SETFD, FD_CLOEXEC);
  int h = dupfd((int)f);
  if (h >= 0) {
    close((int)f);
    f = h;
  }
  vchold((int)f);
}
// as the process starts (no strand yet): the page, made unless inherited, and a cell of this process's own unless it
// came with one. 0: no page
static int vcerr; // why the page could not be made (memfd_create refused by a sandbox): named when a process strand is
                  // refused for it
static int vcshare(void) {
  if (atomic_load(&vc) == &vclocal) {
    int seals = F_SEAL_SHRINK | F_SEAL_GROW, f = memfd_create("dsh-count", MFD_CLOEXEC | MFD_ALLOW_SEALING);
    if (f < 0)
      vcerr = errno;
    Fsz g;
    fszon(&g);
    int bad = f < 0 || ftruncate(f, sizeof(VcTab));
    fszoff(&g);
    VcTab *t = bad || fcntl(f, F_ADD_SEALS, seals) ? MAP_FAILED
                                                   : mmap(0, sizeof(VcTab), PROT_READ | PROT_WRITE, MAP_SHARED, f, 0);
    if (t == MAP_FAILED) {
      if (f >= 0)
        close(f);
      return 0;
    }
    t->magic = VC_MAGIC;
    t->size = sizeof(VcTab);
    munmap(t, sizeof(VcTab));
    {
      int h = dupfd(f);
      if (h >= 0) {
        close(f);
        f = h;
      }
    } // up among our own first: with stdin closed the memfd is 0, which vcmap refuses
    if (!vcmap(f, seals)) {
      close(f);
      return 0;
    }
    vchold(f);
  }
  if (vcme < 0) {
    unsigned tok = 0;
    int me = cellnew(&tok);
    if (me >= 0) {
      vctok = tok;
      vcme = me;
    }
  }
  cellown(vcme, vctok, getpid());
  return 1;
}
// runtime-owned objects (the count page, the strand table) are never a script's: every open of ours that takes a path
// a script gave checks what it opened (a path such as /proc/PID/task/TID/fd/N reaches them). fd: what the open gave;
// when it is one of them it is closed and -1 (EACCES) comes back. Whatever the policy says, trusted or not
int vp_isown(int fd) {
  struct stat st;
  if (fd < 0 || (!vcino && !vtino) || fstat(fd, &st))
    return 0;
  return (vcino && st.st_ino == vcino && st.st_dev == vcdev) || (vtino && st.st_ino == vtino && st.st_dev == vtdev);
}
int vp_ownobj(int fd) {
  if (vp_isown(fd)) {
    close(fd);
    errno = EACCES;
    return -1;
  }
  return fd;
}
static void unreserve(Vp *v) {
  if (v->rsv) {
    v->rsv = 0;
    if (v->counted)
      cntdown(1);
  }
  if (v->rsvch) {
    acct_charge(v->acct, -v->rsvch);
    v->rsvch = 0;
  }
}
// a process with a cell of its own (a process strand, our binary launched): its slots are there, and the cell goes
// when it is reaped (killed, nothing ran its clean exit); without one, its slots are in ours
static void uncount(Vp *v) {
  if (v->ccell) {
    v->rsv = 0;
    v->counted = 0;
    cellfree(v->ccell - 1, v->ctok);
    v->ccell = 0;
  }
  unreserve(v);
  if (v->counted) {
    v->counted = 0;
    cntdown(1);
  }
}
static void reap_locked(Vp *v) {
  prepdrop(v);
  if (v->kind == K_PROC && (v->counted || v->ccell))
    uncount(v);
  if (v->rsvch) {
    acct_charge(v->acct, -v->rsvch);
    v->rsvch = 0;
  }
  if (v->vs && vt) {
    VtSlot *s = vtmine(v->vs - 1);
    if (s)
      atomic_store(&s->st, atomic_load(&s->st) & ~3u);
  }
  free(v->tio);
  for (Vp **p = &all; *p; p = &(*p)->next)
    if (*p == v) {
      *p = v->next;
      break;
    }
  if (v->rs)
    lua_close(v->rs);
  free(v->code);
  free(v);
} // mu held: the one place a record dies
static void cancel(Vp *v, int sig);
static void kickmon(void);
static void wcedone(Vp *w);
static void poke(Vp *v);
static Vp *mainvp;
// mu held: v has ended (both places that end a record: finish() and the reaper). Its launcher, when it waits in
// vp.waitset, is poked: that ends its ppoll. Nobody else is poked, so a strand outside the wait sees no new EINTR
static void setdone(Vp *v) {
  v->done = 1;
  Vp *o = v->parent ? find(v->parent) : 0;
  if (o && o->inwait)
    poke(o);
}
static void finish(Vp *v) {
  atomic_store(&v->live, 0);
  v->closing = 1;
  prepdrop(v);
  ownrelease(v);
  closeall(v);
  heap_drop(v);
  envdrop(v);
  free(v->envx);
  v->env = v->env0 = v->envx = 0;
  free(v->internal);
  v->internal = 0;
  v->nint = 0;
  // only the launcher may wait for a child: when it ends, its children reap themselves. They pass to its own launcher,
  // so cancelling that one still reaches them a signal sent to it after its last look (the body returned, the record
  // not done yet): a process would have died of it. Else a group INT that came then is lost: the shell waiting for it
  // (wce) sees a normal end and goes on (a loop of applets)
  pthread_mutex_lock(&mu);
  if (!v->sigd && v != mainvp) {
    unsigned long long p = atomic_load(&v->pend) & v->told & ~atomic_load(&v->trapmask) & ~atomic_load(&v->ignmask);
    for (int s = 1; s < 64; s++)
      if (p & BIT(s) && !HARMLESS(s)) {
        atomic_fetch_and(&v->pend, ~BIT(s));
        v->sigd = s;
        v->status = 128 + s;
        break;
      }
  }
  for (Vp *w = all, *n; w; w = n) {
    n = w->next;
    if (w->parent == v->id && w != v) {
      if (w->hold) {
        w->hold = 0;
        pthread_cond_broadcast(&cv);
      }
      if (w->done && !w->waiters)
        reap_locked(w);
      else {
        if (v->sigd && !w->bg && !(w->told & BIT(v->sigd)))
          cancel(w, v->sigd); /* started while the signal was on its way */
        w->orphan = 1;
        w->parent = v->parent;
        if (v->bg)
          w->bg = 1;
      }
    }
  } // what a background strand started is background for everyone above
  setdone(v);
  wcedone(v);
  vp_cur = 0;
  pthread_cond_broadcast(&cv);
  if (v->sigd)
    kickmon();
  if (v->orphan && !v->waiters)
    reap_locked(v);
  pthread_mutex_unlock(&mu);
}
static int l_open(lua_State *);
static int strand_main(Vp *v);
static void ready(Vp *v) {
  pthread_mutex_lock(&mu);
  v->ready = 1;
  pthread_cond_broadcast(&cv);
  while (v->hold && !atomic_load(&v->pend))
    pthread_cond_wait(&cv, &mu);
  v->hold = 0;
  pthread_mutex_unlock(&mu);
}                    // launched with hold: wait for go() (a signal for it ends the wait: it is on its way out)
static int utilproc; // this process is one utility (--applet or by name)
static void addint(int fd);
static int coprocfd(Vp *v, int fd) {
  return (unsigned)fd < 64 && (v->coproc & BIT(fd));
}
static void *vmain(void *a) {
  Vp *v = a;
  vp_cur = v;
  stktop = (char *)__builtin_frame_address(0); /* the frame, not a local: ASan may keep locals on a heap "fake stack" */
  if (v->again != 3) {
    sigset_t b;
    sigfillset(&b);
    sigdelset(&b, SIGWAKE);
    sigdelset(&b, SIGPIPE);
    sigdelset(&b, SIGSEGV);
    sigdelset(&b, SIGBUS);
    sigdelset(&b, SIGABRT);
    sigdelset(&b, SIGFPE);
    sigdelset(&b, SIGILL);
    {
      struct sigaction q;
      if (!sigaction(SIGTTIN, 0, &q) && q.sa_handler == SIG_DFL && !(q.sa_flags & SA_SIGINFO))
        sigdelset(&b, SIGTTIN);
    } /* a read of the terminal from the background stops the process, as it stops a program (EIO only when TTIN is
         ignored) */
    if (utilproc) {
      sigdelset(&b, SIGTTIN);
      sigdelset(&b, SIGXFSZ);
      sigdelset(&b, SIGXCPU);
    }
    pthread_sigmask(SIG_SETMASK, &b, 0);
  } /* a utility process: terminal reads and limits act on it as on any program */
  {
    pid_t t = syscall(SYS_gettid);
    pthread_mutex_lock(&mu);
    v->tid = t;
    pthread_mutex_unlock(&mu);
  }
  if (v->again != 3 && unshare(CLONE_FS | CLONE_FILES)) {
    v->err = errno;
    vp_cur = 0;
    uncount(v);
    pthread_mutex_lock(&mu);
    v->ready = 1;
    pthread_cond_broadcast(&cv);
    pthread_mutex_unlock(&mu);
    return 0;
  }
  // fork-like: the parent is parked until we own our copy; drop only runtime-internal fds
  for (int i = 0; i < v->ndrop; i++) {
    int fd = v->drop[i];
    if (coprocfd(v, fd))
      addint(fd);
    else
      close(fd);
  }
  // a utility with a closed standard descriptor (cmd >&-) finds it unusable, as a process would: /dev/null opened the
  // other way holds the number (a read or a write there fails with EBADF), so the utility's first open (toybox's
  // loopfiles, which then moves it and puts /dev/null there) does not land on it and its output does not vanish
  if (v->kind == K_APPLET)
    for (int i = 0; i < 3; i++)
      if (fcntl(i, F_GETFD) < 0 && errno == EBADF) {
        int n = open("/dev/null", (i ? O_RDONLY : O_WRONLY) | O_CLOEXEC);
        if (n >= 0 && n != i) {
          dup2(n, i);
          close(n);
        }
      }
  atomic_store(&v->live, 1);
  if (v->kind == K_APPLET) {
    ready(v);
    char **av = malloc((v->argc + 1) * sizeof *av);
    if (av)
      memcpy(av, v->argv, (v->argc + 1) * sizeof *av); // applets may permute argv
    if (!av) {
      dprintf(2, "%s: not enough memory\n", v->argc ? v->argv[0] : "utility");
      v->status = v->argc ? errstat(v->argv[0]) : 1;
    }
    v->jav = av;
    if (av && !setjmp(v->jb)) {
      v->status = v->fn(v->argc, av) & 255;
      {
        int s = takesig(v, ~0ull);
        if (s) {
          v->status = 128 + s;
          v->sigd = s;
        }
      }
    } // a signal it gave up on: a process would have died of it
    // Grep handles operand read failures itself, including -q success after an error.
    // Other utilities that ignored a read error still fail.
    if (!v->closing && v->kind == K_APPLET && !strstr(v->argv[0], "grep") && !v->status) {
      if (!v->rderr && v->f[0] && ferror(v->f[0]))
        v->rderr = EIO;
      if (v->rderr) {
        const char *n = v->argv[0];
        int told = v->status;
        v->status = !strcmp(n, "sort") || !strcmp(n, "awk") || strstr(n, "grep") ? 2 : !strcmp(n, "sed") ? 4 : 1;
        if (!told)
          dprintf(2, "%s: read error: %s\n", n, strerror(v->rderr));
      }
    }
    // a lost final write is a failure: report it while the descriptors still exist
    if (v->f[1] && !v->closing) {
      errno = 0;
      int bad = fflush(v->f[1]) | ferror(v->f[1]);
      if (bad) {
        int e = errno;
        if (!v->status) {
          v->status = 1;
          dprintf(2, "%s: write error: %s\n", v->argv[0], strerror(e ? e : EIO));
        }
      }
    }
    free(v->jav);
    for (int i = 0; i < v->argc; i++)
      free(v->argv[i]);
    free(v->argv);
  } else if (strand_main(v))
    return 0; // it did not start: the launcher has the record
  uncount(v);
  finish(v);
  return 0;
}
static _Thread_local int lasterr, lastid; // of the last launch: the record itself may be gone
static _Thread_local char lastmsg[200];   // of the last launch, when it failed with a message of its own (Vp.emsg)
static _Thread_local int xcross; // the last launch as a process was refused: its state holds a value that cannot cross
static int policyfd =
    -1; // the session's policy, sealed: what our own children read instead of the file (which may change)
static int dupfd(int fd);
// the start channel: a job's child keeps its end until its code runs (vp.started); the launcher keeps the other end
// of each job it started from the main strand (startfds), and an exiting shell waits for those to be closed: a job
// that has not started yet is not left to whatever ends the shell's process group (bash's child is a copy: running)
static int startchan = -1;
static int *startfds, nstart, cstart; // startfds: mu
static void startprune(int ms) {
  struct pollfd *p = calloc(nstart + 1, sizeof *p);
  if (!p)
    return;
  for (int i = 0; i < nstart; i++) {
    p[i].fd = startfds[i];
    p[i].events = POLLIN;
  }
  struct timespec t0;
  clock_gettime(CLOCK_MONOTONIC, &t0);
  for (;;) {
    int n = 0;
    for (int i = 0; i < nstart; i++)
      if (p[i].fd >= 0)
        n++;
    if (!n)
      break;
    int r = poll(p, nstart, ms > 0 ? 20 : 0);
    (void)r;
    for (int i = 0; i < nstart; i++)
      if (p[i].fd >= 0 && (p[i].revents & (POLLHUP | POLLERR | POLLIN | POLLNVAL))) {
        close(p[i].fd);
        p[i].fd = -1;
      }
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    if (ms <= 0 || (t.tv_sec - t0.tv_sec) * 1000 + (t.tv_nsec - t0.tv_nsec) / 1000000 >= ms)
      break;
  }
  int z = 0;
  for (int i = 0; i < nstart; i++)
    if (p[i].fd >= 0)
      startfds[z++] = p[i].fd;
  nstart = z;
  free(p);
}
static int l_started(lua_State *L) {
  (void)L;
  if (startchan >= 0) {
    close(startchan);
    startchan = -1;
  }
  return 0;
}
static void sealpolicy(void) {
  if (!policy || policyfd >= 0)
    return;
  int f = memfd_create("dsh-policy", MFD_CLOEXEC | MFD_ALLOW_SEALING);
  size_t o = 0;
  Fsz g;
  fszon(&g);
  while (f >= 0 && o < policylen) {
    ssize_t k = write(f, policy + o, policylen - o);
    if (k < 0 && errno == EINTR)
      continue;
    if (k <= 0) {
      close(f);
      f = -1;
    } else
      o += k;
  }
  fszoff(&g);
  if (f >= 0 && !fcntl(f, F_ADD_SEALS, F_SEAL_SHRINK | F_SEAL_GROW | F_SEAL_WRITE | F_SEAL_SEAL)) {
    policyfd = dupfd(f);
  }
  if (f >= 0)
    close(f);
} // without it, our own children are refused (l_spawn): never the file again
static Vp *mainvp;
static char **margv; // our own argv: a strand run as a process shows it, as a forked shell would
static int refused(int);
static int launch(Vp *v) {
  Vp *p = vp_cur;
  {
    unsigned long long g = atomic_load(&p->ignmask);
    atomic_store(&v->ignmask, g);
    atomic_store(&v->trapmask, g);
  } // ignored signals are inherited, trapped ones are not
  v->drop = p->internal;
  v->ndrop = p->nint;
  overlimit = 0;
  memfail = 0;
  lastmsg[0] = 0;
  // untrusted code has a number of live threads: past it a launch is refused as a full process table would be
  // a stage's command takes the slot its stage holds for it: that launch is never refused for the limit
  int k = v->nocount ? 0 : 1 + v->rsv, took = !v->nocount && p->rsv && p->counted;
  if (took) {
    p->rsv = 0;
    k--;
  }
  if (k && cntup(k, v->untrusted)) {
    if (took)
      p->rsv = 1;
    overlimit = 1;
    int id = v->id;
    pthread_mutex_lock(&mu);
    if (v->argv) {
      for (int i = 0; i < v->argc; i++)
        free(v->argv[i]);
      free(v->argv);
    }
    envdrop(v);
    if (v->envx != v->env0)
      free(v->envx);
    reap_locked(v);
    pthread_mutex_unlock(&mu);
    lasterr = EAGAIN;
    lastid = id;
    return EAGAIN;
  }
  v->counted = !v->nocount;
  pthread_attr_t at;
  pthread_attr_init(&at);
  pthread_attr_setstacksize(&at, stacksz);
  pthread_attr_setdetachstate(&at, PTHREAD_CREATE_DETACHED);
  int r = pthread_create(&v->th, &at, vmain, v);
  pthread_attr_destroy(&at);
  int id = v->id;
  if (r)
    uncount(v);
  pthread_mutex_lock(&mu);
  if (!r) {
    while (!v->ready)
      pthread_cond_wait(&cv, &mu);
    r = v->err;
    memfail = r == ENOMEM && v->memhit;
    if (r)
      memcpy(lastmsg, v->emsg, sizeof lastmsg);
  }
  if (r && v->again && refused(r)) {
    v->err = 0;
    v->ready = 0;
    pthread_mutex_unlock(&mu);
    lasterr = r;
    lastid = id;
    return r;
  }
  if (r) {
    if (v->argv) {
      for (int i = 0; i < v->argc; i++)
        free(v->argv[i]);
      free(v->argv);
    }
    envdrop(v);
    if (v->envx != v->env0)
      free(v->envx);
    reap_locked(v);
  } // nothing ran
  pthread_mutex_unlock(&mu);
  lasterr = r;
  lastid = id;
  return r;
}
static Vp *find(int id) {
  for (Vp *v = all; v; v = v->next)
    if (v->id == id)
      return v;
  return 0;
}
// /proc/ID for a strand or utility (ID: its virtual pid, above pid_max) is its thread's /proc entry: the shell's own
// file access rewrites it (programs outside see no such process). keep: how much of the result stands for /proc/ID
// /proc/self/fd and /proc/self/cwd use the leader's state. Keep the original
// prefix in glob results while doing the lookup in the calling thread.
static const char *vfdpath(const char *p, char *b, size_t *keep) {
  const char *rest;
  if (!strncmp(p, "/proc/self/", 11) && strandpart(p + 11)) {
    if (keep)
      *keep = strlen("/proc/thread-self");
    return snprintf(b, PATH_MAX, "/proc/thread-self%s", p + 10) >= PATH_MAX ? "" : b;
  }
  if (!strncmp(p, "/dev/fd", 7) && (!p[7] || p[7] == '/'))
    rest = p + 7;
  else if (keep)
    return p;
  else if (!strcmp(p, "/dev/stdin"))
    rest = "/0";
  else if (!strcmp(p, "/dev/stdout"))
    rest = "/1";
  else if (!strcmp(p, "/dev/stderr"))
    rest = "/2";
  else
    return p;
  if (keep)
    *keep = strlen("/proc/thread-self/fd");
  return snprintf(b, PATH_MAX, "/proc/thread-self/fd%s", rest) >= PATH_MAX ? "" : b;
}
static char selfexe[PATH_MAX]; // this binary: what /proc/self/exe names, or (no /proc) the path it was run by
static const char *vproc(const char *p, char *b, size_t *keep) {
  if (selfexe[0] && p[0] == '/' && !strcmp(p, "/proc/self/exe") && access(p, F_OK))
    return selfexe; // no /proc (a sandbox)
  if (*p == '/' && (p[1] == 'd' || p[1] == 'p')) {
    const char *q = vfdpath(p, b, keep);
    if (q != p)
      return q;
  }
  if (strncmp(p, "/proc/", 6))
    return p;
  const char *q = p + 6;
  long n = 0;
  while (*q >= '0' && *q <= '9' && n < INT_MAX / 10)
    n = n * 10 + *q++ - '0';
  if (q == p + 6 || (*q && *q != '/') || n < VPID0)
    return p;
  pid_t t = 0;
  pthread_mutex_lock(&mu);
  Vp *v = find((int)n);
  if (v && v->kind != K_PROC && !v->done)
    t = v->tid;
  pthread_mutex_unlock(&mu);
  if (!t)
    return p;
  int k = snprintf(b, PATH_MAX, "/proc/%d", (int)t);
  if (k < 0 || (size_t)k + strlen(q) >= PATH_MAX)
    return p;
  strcpy(b + k, q);
  if (keep)
    *keep = (size_t)k;
  return b;
}
// /proc/ID/cmdline of a strand: its thread's entry would show the whole process's command line. It is the strand's
// own name (a subshell has none: the shell it is a copy of), words split at blanks. -1: not such a path
static int vcmdline(const char *p, int fl) {
  if (strncmp(p, "/proc/", 6) || (fl & O_ACCMODE) != O_RDONLY)
    return -1;
  const char *q = p + 6;
  long n = 0;
  while (*q >= '0' && *q <= '9' && n < INT_MAX / 10)
    n = n * 10 + *q++ - '0';
  if (q == p + 6 || strcmp(q, "/cmdline") || n < VPID0)
    return -1;
  char nm[sizeof((Vp *)0)->nm];
  nm[0] = 0;
  int found = 0;
  pthread_mutex_lock(&mu);
  Vp *v = find((int)n);
  if (v && v->kind != K_PROC && !v->done) {
    found = 1;
    for (int k = 0; v && !v->nm[0] && k < 64; k++)
      v = v->parent ? find(v->parent) : 0;
    if (v)
      memcpy(nm, v->nm, sizeof nm);
  }
  pthread_mutex_unlock(&mu);
  if (!found || !nm[0])
    return -1;
  nm[sizeof nm - 1] = 0;
  int fd = memfd_create("cmdline", MFD_CLOEXEC);
  if (fd < 0)
    return -1;
  size_t l = strlen(nm);
  for (size_t i = 0; i < l; i++)
    if (nm[i] == ' ')
      nm[i] = 0;
  if (write(fd, nm, l + 1) != (ssize_t)(l + 1) || lseek(fd, 0, SEEK_SET)) {
    close(fd);
    return -1;
  }
  return fd;
}
static Vp *mine(int id) {
  Vp *v = find(id);
  return v && v->parent == vp_cur->id ? v : 0;
} // only the launcher waits
// cancellation: pending word + wakeup, resent by a monitor thread until the target has acted on it
static pthread_cond_t mcv = PTHREAD_COND_INITIALIZER;
static int mon;
// a poke that cannot be queued (EAGAIN: RLIMIT_SIGPENDING used up) is counted; the monitor sends it again, and a
// vp.waitset looks again after WS_SAFETY at the latest
static atomic_long n_pokefail;
// a process-wide helper thread (reaper, monitor) started by whichever strand needed it first: its own fd table and
// working directory, so it neither keeps that strand's directory in use nor sees its descriptors (the strand's end
// closes them under it); the terminal the reaper hands to a recipe is /dev/tty, opened when first needed
static void helperalone(void) {
  if (!unshare(CLONE_FS | CLONE_FILES)) {
    closefds(0u, ~0u);
    if (chdir("/")) {
    }
  }
}
static int ttyfd(void) {
  static int f = -2;
  if (f == -2)
    f = open("/dev/tty", O_RDWR | O_NOCTTY | O_CLOEXEC);
  return f;
} // reaper thread only
static void poke(Vp *v) {
  if (!v->done && atomic_load(&v->live) && syscall(SYS_tgkill, getpid(), v->tid, SIGWAKE) < 0 && errno == EAGAIN)
    atomic_fetch_add(&n_pokefail, 1);
}
static void *monitor(void *a) {
  (void)a;
  helperalone();
  pthread_mutex_lock(&mu);
  for (;;) {
    int busy = 0;
    // a strand in vp.waitset under vp.mask with no KILL pending would not act on what it has: not poked every 5 ms
    for (Vp *v = all; v; v = v->next)
      if (!v->done && v->kind != K_PROC && atomic_load(&v->pend)) {
        if (v->inwait && v->mask && !(atomic_load(&v->pend) & BIT(9)))
          continue;
        poke(v);
        busy = 1;
      }
    if (!busy)
      pthread_cond_wait(&mcv, &mu);
    else {
      pthread_mutex_unlock(&mu);
      usleep(5000);
      pthread_mutex_lock(&mu);
    }
  }
  return 0;
}
static void kickmon(void) {
  if (!mon) {
    sigset_t b, o;
    sigfillset(&b);
    pthread_sigmask(SIG_SETMASK, &b, &o);
    pthread_t t;
    if (!pthread_create(&t, 0, monitor, 0)) {
      mon = 1;
      pthread_detach(t);
    }
    pthread_sigmask(SIG_SETMASK, &o, 0);
  }
  pthread_cond_signal(&mcv);
}
static int killerr; // mu: why the last kill(2) of a process strand failed (EPERM: an LSM such as AppArmor refused it),
                    // for vsig
// mu: what a signal to a stopped job does besides (vp.kill's 5th argument): 0 continues it after any signal but a
// harmless one; 1 (bash, a pid) never: the signal stays pending until something continues it; 2 (bash, a job spec)
// after TERM and HUP only
static int contmode;
static int cancel1(Vp *v, int sig) { // mu held. v alone; 1: its children are to have it too. A strand that traps or
                                     // ignores sig keeps its children
  v->told |= BIT(sig);
  if (v->kind == K_PROC) {
    if (!v->done) {
      if (v->ready) {
        if (kill(v->jctl ? -v->id : v->id, sig))
          killerr = errno;
        if (v->stopped && (sig == SIGCONT ||
                           (!HARMLESS(sig) && (!contmode || (contmode == 2 && (sig == SIGTERM || sig == SIGHUP)))))) {
          v->stopped = 0;
          if (sig != SIGCONT)
            kill(-v->id, SIGCONT);
        }
      } else
        post(v, sig);
    }
    return 0;
  } // not reaped while mu is held: the pid is this process
  if (v->done || (sig < 64 && (atomic_load(&v->ignmask) >> sig & 1)))
    return 0;
  if (HARMLESS(sig) && !(atomic_load(&v->trapmask) >> sig & 1))
    return 0;
  post(v, sig);
  poke(v);
  return !(sig < 64 && (atomic_load(&v->trapmask) >> sig & 1));
}
static void cancel(Vp *v, int sig) {
  if (!cancel1(v, sig))
    return;
  for (Vp *w = all; w; w = w->next)
    if (w->parent == v->id && !w->bg && w != v)
      cancel(w, sig);
}
// a process group: every member has the signal and acts on it alone, whether an ancestor traps it or not.
// A process that is a group of its own is outside it
static int fgkids(Vp *v) {
  int n = 0;
  for (Vp *w = all; w; w = w->next)
    if (w->parent == v->id && w != v && !w->bg && !w->done && !(w->kind == K_PROC && w->jctl))
      n++;
  return n;
}
// a shell that waits for a foreground child acts on a group's INT when the child is done (it ends only if the child
// ended from it: the child may have handled it), and on a trapped signal then (it runs the trap); any other signal acts
// at once (bash: only SIGINT waits for the child). A second held signal joins the first (wce is a mask)
// gskipseq: the signal's handler count (sgseq). A process started after the signal came (not ready then, or ready only
// after the handler ran) did not get it from the kernel: it gets it from us, as the shell's command would have
static int gskipproc;
static unsigned gskipseq; // mu: groupsig leaves processes alone (the kernel gave them the group's signal already)
static void groupsig(Vp *v, int sig) {
  if (gskipproc && v->kind == K_PROC && v->ready && (int)(v->sigseen - gskipseq) < 0) {
    v->told |= BIT(sig);
    return;
  }
  if (v->kind != K_PROC && !v->done && fgkids(v) && sig < 64 && !(atomic_load(&v->ignmask) >> sig & 1) &&
      !HARMLESS(sig) && (sig == SIGINT || (atomic_load(&v->trapmask) >> sig & 1))) {
    v->wce |= BIT(sig);
    v->wcehit &= ~BIT(sig);
    v->told |= BIT(sig);
  } else
    cancel1(v, sig);
  for (Vp *w = all; w; w = w->next)
    if (w->parent == v->id && w != v && !w->done && !(w->kind == K_PROC && w->jctl))
      groupsig(w, sig);
}
static void wcedone(Vp *w) {
  Vp *p = w->parent ? find(w->parent) : 0;
  if (!p || !p->wce || p->done)
    return;
  if (w->sigd > 0 && w->sigd < 64 && (p->wce & BIT(w->sigd)))
    p->wcehit |= BIT(w->sigd);
  if (!fgkids(p)) {
    unsigned long long m = p->wce, h = p->wcehit;
    p->wce = 0;
    p->wcehit = 0;
    int any = 0;
    for (int s = 1; s < 64; s++)
      if (m & BIT(s) && (h & BIT(s) || (atomic_load(&p->trapmask) >> s & 1))) {
        post(p, s);
        any = 1;
      }
    if (any) {
      poke(p);
      kickmon();
    }
  }
}
static int vgsig(int id, int sig) {
  int rc = ESRCH;
  pthread_mutex_lock(&mu);
  Vp *v = find(id);
  if (v && !v->done) {
    rc = 0;
    if (sig) {
      groupsig(v, sig);
      pthread_cond_broadcast(&cv);
      kickmon();
    }
  }
  pthread_mutex_unlock(&mu);
  return rc;
}
static int vsig(int id, int sig, int strict, int cont) {
  int rc = ESRCH;
  pthread_mutex_lock(&mu);
  Vp *v = find(id);
  if (v && !v->done) {
    rc = 0;
    if (sig) {
      killerr = 0;
      contmode = cont;
      cancel(v, sig);
      contmode = 0;
      if (v->kind == K_PROC && killerr)
        rc = killerr;
      pthread_cond_broadcast(&cv);
      kickmon();
    }
  } else if (v && !v->gone && v->kind != K_PROC && !strict)
    rc = 0; // a process that could not be signalled: kill says so // strict: one that ended is gone (a shell that reaps
            // at once)
  pthread_mutex_unlock(&mu);
  return rc;
}
static void recipeadopt(Vp *v);
static int recipetty(Vp *v, int sig);
static int recipeproc(Vp *v);
// the only place that reaps external processes. waitid looks without taking; taking happens with mu held, so a pid in a
// record is never stale
static pthread_cond_t rcv = PTHREAD_COND_INITIALIZER;
static int reaper_on;
static atomic_int starting;
static atomic_int jobctl; // a strand has a terminal: stops count too
static void *reaper(void *a) {
  (void)a;
  helperalone();
  int fails = 0;
  lua_Integer stopseq = 0;
  for (;;) {
    siginfo_t si = {0};
    int r = waitid(P_ALL, 0, &si,
                   WEXITED | WNOWAIT | WSTOPPED |
                       WCONTINUED); // stops always: a job of monitor mode may start while this waits
    if (!r && si.si_code != CLD_STOPPED && si.si_code != CLD_CONTINUED && si.si_code != CLD_TRAPPED)
      sigsettle();
    pthread_mutex_lock(&mu);
    int took = 0;
    if (r)
      while (1) {
        int any = 0;
        for (Vp *v = all; v; v = v->next)
          if (v->kind == K_PROC && !v->done)
            any = 1;
        if (any || atomic_load(&starting))
          break;
        fails = 0;
        pthread_cond_wait(&rcv, &mu);
      } // no children: sleep until there is one
    else
      for (Vp *v = all, *n; v; v = n) {
        n = v->next;
        int st;
        if (v->kind != K_PROC || v->done || !v->ready || waitpid(v->id, &st, WNOHANG | WUNTRACED | WCONTINUED) <= 0)
          continue;
        if (WIFSTOPPED(st)) {
          took = 1;
          if (v->jctl && !recipetty(v, WSTOPSIG(st))) {
            v->stopped = 1;
            v->stopsig = WSTOPSIG(st);
            v->stopseq = ++stopseq;
          }
          continue;
        }
        if (WIFCONTINUED(st)) {
          took = 1;
          v->stopped = 0;
          continue;
        } // a job in its own group: stopped and continued, by whoever sent it
        took = 1;
        if (v->jctl && v->scope)
          recipeadopt(v);
        v->status = WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st);
        v->sigd = WIFEXITED(st) ? 0 : WTERMSIG(st);
        v->core = WIFSIGNALED(st) && WCOREDUMP(st);
        setdone(v);
        wcedone(v);
        if (v->counted || v->ccell)
          uncount(v);
        if (v->orphan && !v->waiters)
          reap_locked(v);
      } // a process strand holds its slots until it is reaped
    // a dead child no record claims, with no launch in flight (one inherited across exec: `cmd & exec dsh`): nobody
    // else forks here, so take it, or waitid would keep returning it
    if (!r && !took && si.si_pid > 0 && (si.si_code == CLD_STOPPED || si.si_code == CLD_CONTINUED) &&
        !atomic_load(&starting)) {
      int st;
      if (waitpid(si.si_pid, &st, WNOHANG | WUNTRACED | WCONTINUED) > 0)
        took = 1;
    } // a stop nobody tracks: taken (not reaped), or it comes back at once
    else if (!r && !took && si.si_pid > 0 && si.si_code != CLD_TRAPPED && !atomic_load(&starting)) {
      int mine = 0;
      for (Vp *v = all; v; v = v->next)
        if (v->kind == K_PROC && v->id == si.si_pid) {
          mine = 1;
          break;
        }
      if (!mine) {
        int st;
        if (waitpid(si.si_pid, &st, WNOHANG) > 0) {
          took = 1;
          recipeadopt(0);
        }
      }
    }
    if (took)
      pthread_cond_broadcast(&cv);
    pthread_mutex_unlock(&mu);
    if (took)
      fails = 0;
    else if (!r || fails++)
      usleep(r ? 50 : 200);
  }
  return 0;
} // one of somebody else's (libc's own, or not yet recorded)
static int startreaper(void) {
  pthread_mutex_lock(&mu);
  if (!reaper_on) {
    sigset_t b, o;
    sigfillset(&b);
    pthread_sigmask(SIG_SETMASK, &b, &o);
    pthread_t t;
    if (!pthread_create(&t, 0, reaper, 0)) {
      pthread_detach(t);
      reaper_on = 1;
    }
    pthread_sigmask(SIG_SETMASK, &o, 0);
  }
  int k = reaper_on;
  pthread_mutex_unlock(&mu);
  return k;
}
static _Thread_local int gotsig, gotcore; // signal the strand or applet died from, 0 for an exit
static _Thread_local lua_State *got;      // result state of the last successful vwait
static void condwait(void) {
  struct timespec t;
  clock_gettime(CLOCK_REALTIME, &t);
  t.tv_nsec += 50000000;
  if (t.tv_nsec >= 1000000000) {
    t.tv_sec++;
    t.tv_nsec -= 1000000000;
  }
  pthread_cond_timedwait(&cv, &mu, &t);
} // mu held
static lua_State *result(int fd);
static void letgo(int id) {
  pthread_mutex_lock(&mu);
  Vp *v = find(id);
  if (v && v->hold) {
    v->hold = 0;
    pthread_cond_broadcast(&cv);
  }
  pthread_mutex_unlock(&mu);
}
// a stop the reaper took may be over already: continued (and perhaps killed) before the reaper saw it, as bash would
// have seen it in a wait that takes every pending change first. Only a process the kernel shows stopped is stopped
static int stillstopped(Vp *v) {
  if (!v->stopped || v->kind != K_PROC)
    return v->stopped;
  char fn[48], b[512];
  snprintf(fn, sizeof fn, "/proc/%d/stat", (int)v->id);
  int fd = open(fn, O_RDONLY | O_CLOEXEC);
  if (fd < 0)
    return 1;
  ssize_t k = read(fd, b, sizeof b - 1);
  close(fd);
  if (k <= 0)
    return 1;
  b[k] = 0;
  char *c = strrchr(b, ')');
  return !c || c[1] != ' ' || c[2] == 'T' || c[2] == 't';
}
static int vwait(int id, int nohang) {
  got = 0;
  int fd = 0;
  letgo(id); // status, -1 unknown, -2 not done, -3 interrupted
  pthread_mutex_lock(&mu);
  Vp *v = mine(id);
  int r = -1;
  if (v) {
    v->waiters++;
    while (!v->done && !nohang && !stillstopped(v) && !atomic_load(&vp_cur->pend))
      condwait();
    v->waiters--;
    if (v->done) {
      r = v->status;
      gotsig = v->sigd;
      gotcore = v->core;
      v->gone = 1;
      got = v->rs;
      v->rs = 0;
      if (v->rfd) {
        fd = v->rfd;
        v->rfd = 0;
      }
    } else
      r = nohang ? -2 : stillstopped(v) ? -4 : -3;
    if (v->gone && !v->waiters)
      reap_locked(v);
  }
  pthread_mutex_unlock(&mu);
  if (fd)
    got = result(fd);
  return r;
}
typedef struct {
  const char *p, *e;
  int bad;
} Rd;
static int rval(Rd *r, lua_State *L);
// ---------- deep copy of plain data between states (parent is parked)
static _Thread_local int xbad; // set when something cannot cross (function, coroutine, too deep)
// a table reached by several paths (or a cycle) is copied once: the copy keeps the sharing, as fork() would, and a
// small graph of shared subtables cannot grow into an exponential tree. xseen: B's index of {source table -> copy}
static _Thread_local int xseen;
// ---------- registered types (vp.xtype): a table whose metatable is registered crosses as a deep copy of its contents
// and gets the metatable of the same name on the far side; a refused one names why (xmsg). No Lua runs in the source
// state (it is parked or another thread's), so the contents are the serialised form. Registry of each state at XTK:
// {[mt] = name | {message}, [name] = mt}. A state where the name is not registered loads its module (R.pure of the
// name's part before the first "."); a state without the runtime keeps a stand-in metatable that carries the name on
char vp_missing; // vp.MISSING: a cell the row does not have (tables); one address, so it crosses every copy as itself
static char XTK;
static _Thread_local char xmsg[200];
static void xrefuse(const char *m) {
  if (!xmsg[0])
    snprintf(xmsg, sizeof xmsg, "%s", m);
}
// the table at i of A (absolute): 0 not registered, 1 its type name pushed on A, 2 refused (xmsg)
static int xtof(lua_State *A, int i) {
  if (!lua_getmetatable(A, i))
    return 0;
  if (lua_rawgetp(A, LUA_REGISTRYINDEX, &XTK) != LUA_TTABLE) {
    lua_pop(A, 2);
    return 0;
  }
  lua_pushvalue(A, -2);
  int t = lua_rawget(A, -2);
  lua_remove(A, -2);
  lua_remove(A, -2);
  if (t == LUA_TSTRING)
    return 1;
  if (t == LUA_TTABLE) {
    lua_rawgeti(A, -1, 1);
    xrefuse(lua_isstring(A, -1) ? lua_tostring(A, -1) : "a value of this type cannot cross strands");
    lua_pop(A, 2);
    return 2;
  }
  lua_pop(A, 1);
  return 0;
}
// the metatable for name pushed on B (B protected: it may raise and allocate)
static int xtget(lua_State *B, const char *n) {
  if (lua_rawgetp(B, LUA_REGISTRYINDEX, &XTK) != LUA_TTABLE) {
    lua_pop(B, 1);
    return 0;
  }
  if (lua_getfield(B, -1, n) != LUA_TTABLE) {
    lua_pop(B, 2);
    return 0;
  }
  lua_remove(B, -2);
  return 1;
}
static void xtreg(lua_State *B) {
  if (lua_rawgetp(B, LUA_REGISTRYINDEX, &XTK) == LUA_TTABLE)
    return;
  lua_pop(B, 1);
  lua_newtable(B);
  lua_pushvalue(B, -1);
  lua_rawsetp(B, LUA_REGISTRYINDEX, &XTK);
}
static int xtset(lua_State *B, const char *n) {
  if (!xtget(B, n)) {
    const char *e = strchr(n, '.');
    if (lua_getglobal(B, "R") == LUA_TTABLE) {
      if (lua_getfield(B, -1, "pure") == LUA_TFUNCTION) {
        lua_pushlstring(B, n, e ? (size_t)(e - n) : strlen(n));
        if (lua_pcall(B, 1, 0, 0))
          lua_pop(B, 1);
      } else
        lua_pop(B, 1);
    }
    lua_pop(B, 1);
    if (!xtget(B, n)) {
      xtreg(B);
      lua_pushfstring(B, "?%s", n);
      if (lua_rawget(B, -2) != LUA_TTABLE) {
        lua_pop(B, 1);
        lua_newtable(B);
        lua_pushfstring(B, "?%s", n);
        lua_pushvalue(B, -2);
        lua_rawset(B, -4);
        lua_pushvalue(B, -1);
        lua_pushstring(B, n);
        lua_rawset(B, -4);
      }
      lua_remove(B, -2);
    }
  }
  lua_setmetatable(B, -2);
  // the type's own rebuild, in B (protected): mt.__xrebuild(copy), e.g. charging the copy to B's memory budget. Its
  // error (the budget refused) refuses the value, with the message -> 1
  if (lua_getmetatable(B, -1)) {
    lua_pushliteral(B, "__xrebuild");
    if (lua_rawget(B, -2) == LUA_TFUNCTION) {
      lua_pushvalue(B, -3);
      if (lua_pcall(B, 1, 0, 0)) {
        const char *m = lua_tostring(B, -1);
        if (!m && lua_istable(B, -1)) {
          lua_getfield(B, -1, "msg");
          m = lua_tostring(B, -1);
          if (m)
            xrefuse(m);
          lua_pop(B, 1);
        } else
          xrefuse(m ? m : "a value could not be rebuilt");
        lua_pop(B, 2);
        return 1;
      }
      lua_pop(B, 1);
    } else
      lua_pop(B, 2);
  }
  // the type's own value for the copy, which takes its place: mt.__xintern(copy) (protected). A value interned per
  // state (a Rational, lib/rt/dshcore.lua) is looked up again here, so raw == and table keys see one form per value
  if (lua_getmetatable(B, -1)) {
    lua_pushliteral(B, "__xintern");
    if (lua_rawget(B, -2) == LUA_TFUNCTION) {
      lua_remove(B, -2);
      lua_pushvalue(B, -2);
      if (lua_pcall(B, 1, 1, 0)) {
        const char *m = lua_tostring(B, -1);
        xrefuse(m ? m : "a value could not be rebuilt");
        lua_pop(B, 1);
        return 1;
      }
      lua_remove(B, -2);
    } else
      lua_pop(B, 2);
  }
  return 0;
}
// vp.xtype(mt, name): tables with metatable mt cross strands, rebuilt with the metatable registered as name there (and
// its __xrebuild run on the copy);
// vp.xtype(mt, false, message): they are refused with message
static int l_xtype(lua_State *L) {
  luaL_checktype(L, 1, LUA_TTABLE);
  xtreg(L);
  lua_pushvalue(L, 1);
  if (lua_isstring(L, 2)) {
    lua_pushvalue(L, 2);
    lua_rawset(L, -3);
    lua_pushvalue(L, 2);
    lua_pushvalue(L, 1);
    lua_rawset(L, -3);
  } else {
    lua_createtable(L, 1, 0);
    lua_pushstring(L, luaL_checkstring(L, 3));
    lua_rawseti(L, -2, 1);
    lua_rawset(L, -3);
  }
  return 0;
}
static void xcopyr(lua_State *A, int i, lua_State *B, int d) {
  i = lua_absindex(A, i);
  switch (lua_type(A, i)) {
  case LUA_TNIL:
    lua_pushnil(B);
    break;
  case LUA_TBOOLEAN:
    lua_pushboolean(B, lua_toboolean(A, i));
    break;
  case LUA_TNUMBER:
    if (lua_isinteger(A, i))
      lua_pushinteger(B, lua_tointeger(A, i));
    else
      lua_pushnumber(B, lua_tonumber(A, i));
    break;
  case LUA_TSTRING: {
    size_t n;
    const char *s = lua_tolstring(A, i, &n);
    lua_pushlstring(B, s, n);
    break;
  }
  case LUA_TLIGHTUSERDATA:
    lua_pushlightuserdata(B, lua_touserdata(A, i));
    break;
  case LUA_TTABLE:
    lua_pushliteral(A, "t");
    lua_rawget(A, i);
    if (lua_type(A, -1) == LUA_TSTRING && !strcmp(lua_tostring(A, -1), "null")) {
      lua_pop(A, 1);
      if (lua_getglobal(B, "__NULL") != LUA_TNIL)
        break;
      lua_pop(B, 1);
    } else
      lua_pop(A, 1);
    lua_pushlightuserdata(B, (void *)lua_topointer(A, i));
    if (lua_rawget(B, xseen) != LUA_TNIL)
      break;
    lua_pop(B, 1);
    {
      int xt = d < 60 && lua_checkstack(A, 24) ? xtof(A, i) : 0;
      if (xt == 2) {
        xbad = 1;
        lua_pushnil(B);
        break;
      }
      lua_newtable(B);
      lua_pushlightuserdata(B, (void *)lua_topointer(A, i));
      lua_pushvalue(B, -2);
      lua_rawset(B, xseen);
      if (d >= 60 || !lua_checkstack(A, 20) || !lua_checkstack(B, 20))
        xbad = 1;
      else {
        lua_pushnil(A);
        while (lua_next(A, i)) {
          xcopyr(A, -2, B, d + 1);
          xcopyr(A, -1, B, d + 1);
          lua_rawset(B, -3);
          lua_pop(A, 1);
        }
      }
      // (xseen: a value xtset put in the copy's place is what the other paths to it get)
      if (xt == 1) {
        if (xtset(B, lua_tostring(A, -1)))
          xbad = 1;
        lua_pop(A, 1);
        lua_pushlightuserdata(B, (void *)lua_topointer(A, i));
        lua_pushvalue(B, -2);
        lua_rawset(B, xseen);
      }
    }
    break;
  default:
    xbad = 1;
    lua_pushnil(B);
  }
}
// B must be in a protected call: a failed allocation raises there
static void xcopy(lua_State *A, int i, lua_State *B, int d) {
  int o = xseen;
  i = lua_absindex(A, i);
  lua_newtable(B);
  xseen = lua_gettop(B);
  xcopyr(A, i, B, d);
  lua_remove(B, xseen);
  xseen = o;
}
static void hook(lua_State *L, lua_Debug *a) {
  (void)a;
  if (atomic_load(&vp_cur->pend) && (!vp_cur->mask || (atomic_load(&vp_cur->pend) & BIT(9)))) {
    lua_getglobal(L, "__onsignal");
    if (lua_isfunction(L, -1)) {
      int s = takesig(vp_cur, ~0ull);
      lua_pushinteger(L, s);
      lua_call(L, 1, 0);
    } else
      lua_pop(L, 1);
  }
}
static const char *libdir_(void);
static void needboot(void);
// a state's libraries, runtime and policy, run protected: a failed allocation is an error here, not a panic.
// A runtime or policy that fails for want of memory fails the state (0), the same text failing otherwise as before
static int nomem(lua_State *L, int e) {
  const char *m = e ? lua_tostring(L, -1) : 0;
  return e == LUA_ERRMEM || (m && strstr(m, "not enough memory"));
}
static int mkinit(lua_State *L) {
  luaL_openlibs(L);
  lua_pushstring(L, libdir_());
  lua_setglobal(L, "DSH_LIB");
  l_open(L);
  lua_setglobal(L, "vp");
  dsh_mods_open(L);
  int e = luaL_loadbuffer(L, boot, bootlen, "=runtime");
  if (!e)
    e = lua_pcall(L, 0, 0, 0);
  if (nomem(L, e))
    return lua_error(L);
  if (e) {
    fprintf(stderr, "boot: %s\n", lua_tostring(L, -1));
    lua_pop(L, 1);
  }
  // policy: the text read at start, the same for every state. One that does not load ends the process
  lua_getglobal(L, "__policy");
  if (policy)
    lua_pushlstring(L, policy, policylen);
  else
    lua_pushnil(L);
  lua_pushstring(L, policypath);
  e = lua_pcall(L, 2, 0, 0);
  if (nomem(L, e))
    return lua_error(L);
  if (e) {
    dprintf(2, "dialectsh: policy: %s\n", lua_tostring(L, -1));
    _exit(125);
  }
  return 0;
}
static lua_State *mkstate(void) {
  needboot();
  lua_State *L = acct_newstate(0);
  if (!L)
    return 0;
  lua_pushcfunction(L, mkinit);
  if (lua_pcall(L, 0, 0, 0)) {
    lua_close(L);
    return 0;
  }
  return L;
}
int vp_pending_sig(void) {
  return nextsig(vp_cur, ~0ull);
}
void vp_checkint(lua_State *L) {
  if (atomic_load(&vp_cur->pend))
    hook(L, 0);
} // for C Lua modules: cancellation point that raises the runtime's error
static lua_State *pool[16];
static int npool;
static int poolmax = 8;
// a state for strand code, taken on for account a (all it holds is charged while it is used; force: a policy hook's,
// charged but never refused). 0: no memory, or a cannot hold it (acct_hit says which)
static lua_State *getstate(Acct *a, int force) {
  lua_State *L = 0;
  pthread_mutex_lock(&mu);
  if (npool)
    L = pool[--npool];
  pthread_mutex_unlock(&mu);
  if (!L)
    L = mkstate();
  if (!L)
    return 0;
  if (!acct_lattach(acct_lof(L), a, force)) {
    lua_settop(L, 0);
    pthread_mutex_lock(&mu);
    if (npool < poolmax) {
      pool[npool++] = L;
      L = 0;
    }
    pthread_mutex_unlock(&mu);
    if (L)
      lua_close(L);
    return 0;
  }
  lua_sethook(L, hook, LUA_MASKCOUNT, 1000);
  return L;
} // cancellation hook only while strand code runs: never during boot or reset
// the reset runs charged and is never refused for memory; then the account is given back what the state holds
static void putstate(lua_State *L) {
  AcctL *s = acct_lof(L);
  lua_sethook(L, 0, 0, 0);
  lua_settop(L, 0);
  if (s && s->a)
    s->force = 1;
  lua_getglobal(L, "__reset");
  int clean = !lua_pcall(L, 0, 1, 0) && lua_toboolean(L, -1); /* a reset that fails: the state is closed */
  lua_settop(L, 0);
  acct_ldetach(s);
  pthread_mutex_lock(&mu);
  if (clean && npool < poolmax) {
    pool[npool++] = L;
    L = 0;
  }
  pthread_mutex_unlock(&mu);
  if (L)
    lua_close(L);
}
// ---------- copies that cannot end the process: each runs protected in the state it fills, so a failed allocation
// there is an error (0 back), as a value that cannot cross is (xbad). The source is only read
typedef struct {
  lua_State *A;
  int i;
  Rd *r;
} Xs;
static int xcopyp(lua_State *B) {
  Xs *x = lua_touserdata(B, 1);
  lua_pop(B, 1);
  if (x->r)
    rval(x->r, B);
  else
    xcopy(x->A, x->i, B, 0);
  return 1;
}
static int xsafe(lua_State *A, int i, Rd *r, lua_State *B) {
  Xs x = {A, A ? lua_absindex(A, i) : 0, r};
  if (!lua_checkstack(B, 4))
    return 0;
  lua_pushcfunction(B, xcopyp);
  lua_pushlightuserdata(B, &x);
  if (lua_pcall(B, 1, 1, 0)) {
    lua_pop(B, 1);
    return 0;
  }
  return 1;
}
// a fresh state holding {__xerr = msg}: what a waiter gets for a result that could not be passed (0 when even that
// fails)
static int xerrp(lua_State *B) {
  const char *m = lua_touserdata(B, 1);
  lua_newtable(B);
  lua_pushstring(B, m);
  lua_setfield(B, -2, "__xerr");
  return 1;
}
static lua_State *xerrstate(const char *m) {
  lua_State *B = luaL_newstate();
  if (!B)
    return 0;
  lua_pushcfunction(B, xerrp);
  lua_pushlightuserdata(B, (void *)m);
  if (lua_pcall(B, 1, 1, 0)) {
    lua_close(B);
    return 0;
  }
  return B;
}
// a value read from a result or state file into a fresh state (0: no memory for it)
static lua_State *rvalstate(Rd *r) {
  lua_State *B = acct_newstate(vp_acct());
  if (B && !xsafe(0, 0, r, B)) {
    lua_close(B);
    B = 0;
  }
  return B;
}
// what the new strand starts with: its runtime entry, its code, and copies of the launcher's state and arguments
static int strandargs(lua_State *L) {
  Vp *v = lua_touserdata(L, 1);
  lua_pop(L, 1);
  lua_getglobal(L, "__strand");
  lua_pushlstring(L, v->code, v->codelen);
  xcopy(v->PL, v->pidx, L, 0);
  if (v->aidx)
    xcopy(v->PL, v->aidx, L, 0);
  else
    lua_pushnil(L);
  return 4;
}
// it cannot start (no memory for its state or its copies): the launcher gets err as a failed launch and drops the
// record, so v is not touched after this. In a --strand child nobody waits on it: the caller reports it
static int nostart(Vp *v, lua_State *L, int err) {
  if (L)
    lua_close(L);
  v->L = 0;
  atomic_store(&v->live, 0);
  uncount(v);
  vp_cur = 0;
  pthread_mutex_lock(&mu);
  v->err = err;
  v->ready = 1;
  pthread_cond_broadcast(&cv);
  pthread_mutex_unlock(&mu);
  return 1;
}
// the signal an error stands for ({k="sig",n=N}: cancelled outside the body), else 0
static int sigerr(lua_State *L) {
  int n = 0;
  if (lua_istable(L, -1)) {
    lua_getfield(L, -1, "k");
    const char *k = lua_tostring(L, -1);
    if (k && !strcmp(k, "sig")) {
      lua_getfield(L, -2, "n");
      n = (int)lua_tointeger(L, -1);
      lua_pop(L, 1);
    }
    lua_pop(L, 1);
  }
  return n;
}
static int strand_main(Vp *v) {
  acct_hit = 0;
  lua_State *L = v->L = getstate(v->acct, 0);
  v->memhit = acct_hit != 0;
  if (!L || !lua_checkstack(v->PL, 200) || !lua_checkstack(L, 200))
    return nostart(v, L, ENOMEM);
  xbad = 0;
  xmsg[0] = 0;
  lua_pushcfunction(L, strandargs);
  lua_pushlightuserdata(L, v);
  if (lua_pcall(L, 1, 4, 0)) {
    v->memhit = acct_hit != 0;
    return nostart(v, L, ENOMEM);
  }
  int bad = xbad;
  if (bad) {
    ready(v);
    dprintf(2, "strand: %s\n", xmsg[0] ? xmsg : "state or arguments hold a value that cannot cross");
    v->status = 125;
    lua_settop(L, 0);
    putstate(L);
    return 0;
  }
  // its set-up, __strand(code,S,args) -> the function that runs it: the libraries its code needs, the code itself.
  // Signals wait meanwhile (KILL excepted). A failure here is a failed launch, never a strand that ran and failed
  v->mask++;
  acct_hit = 0;
  int e = lua_pcall(L, 3, 1, 0);
  v->mask--;
  int n = e ? sigerr(L) : 0;
  if (e && !n) {
    const char *m = lua_type(L, -1) == LUA_TSTRING ? lua_tostring(L, -1) : 0;
    if (e == LUA_ERRMEM || (m && strstr(m, "not enough memory"))) {
      v->memhit = acct_hit != 0;
      return nostart(v, L, ENOMEM);
    }
    snprintf(v->emsg, sizeof v->emsg, "%s", m ? m : "its set-up failed");
    return nostart(v, L, EINVAL);
  }
  ready(v);
  if (n || lua_pcall(L, 0, 2, 0)) {
    if (!n)
      n = sigerr(L); // cancelled outside the body
    if (n) {
      v->status = (128 + n) & 255;
      v->sigd = n;
    } else {
      dprintf(2, "strand: %s\n", lua_tostring(L, -1));
      v->status = 125;
    }
  } else {
    v->status = (int)lua_tointeger(L, -2) & 255;
    if (!lua_isnil(L, -1)) {
      lua_State *rs = acct_newstate(v->acct);
      xbad = 0;
      xmsg[0] = 0;
      if (rs && !xsafe(L, -1, 0, rs)) {
        lua_close(rs);
        rs = 0;
      }
      if (!rs)
        v->rs = xerrstate("not enough memory to pass the strand's result");
      else if (xbad) {
        lua_close(rs);
        v->rs = xerrstate(xmsg[0] ? xmsg : "value cannot cross strands");
      } else
        v->rs = rs;
    }
  }
  putstate(L);
  return 0;
}
static int askopen(const char *path, const char *real, const char *mode, int excl) {
  lua_State *L = getstate(vp_cur->acct, 1);
  if (!L)
    return 1; /* no state to ask in: denied */
  lua_getglobal(L, "__openhook");
  lua_pushstring(L, path);
  lua_pushstring(L, real);
  lua_pushstring(L, mode);
  lua_pushboolean(L, excl);
  int m = vp_cur->mask;
  vp_cur->mask = m + 1; /* signals wait until the answer is there, KILL excepted */
  int bad = lua_pcall(L, 4, 1, 0), deny = bad || !lua_isboolean(L, -1) || lua_toboolean(L, -1);
  vp_cur->mask = m;
  if (bad && lua_istable(L, -1)) {
    lua_getfield(L, -1, "k");
    const char *k = lua_tostring(L, -1);
    int sig = k && !strcmp(k, "sig");
    lua_pop(L, 1);
    if (sig) {
      lua_getfield(L, -1, "n");
      post(vp_cur, (int)lua_tointeger(L, -1));
    }
  } // not the hook's: back to the utility
  putstate(L);
  if (vp_cur->kind == K_APPLET)
    vp_poll();
  return deny;
}
// ---------- Lua API
// text that C will read as a name: a NUL would make the name that runs differ from the name that was checked
// an int argument: a value beyond an int is refused, never cut to its low bits (4294967296 would be 0, our own group)
static int ckint(lua_State *L, int i) {
  lua_Integer v = luaL_checkinteger(L, i);
  luaL_argcheck(L, v >= INT_MIN && v <= INT_MAX, i, "number out of range");
  return (int)v;
}
static int optint(lua_State *L, int i, int d) {
  return lua_isnoneornil(L, i) ? d : ckint(L, i);
}
static const char *ckstr(lua_State *L, int i) {
  size_t n;
  const char *s = luaL_checklstring(L, i, &n);
  if (strlen(s) != n)
    luaL_error(L, "a name holds a NUL byte");
  return s;
}
static int err(lua_State *L) {
  int e = errno;
  lua_pushnil(L);
  lua_pushstring(L, strerror(e));
  lua_pushinteger(L, e);
  return 3;
}
static int ok(lua_State *L, int r) {
  if (r < 0)
    return err(L);
  lua_pushinteger(L, r);
  return 1;
}
static void addint(int fd) {
  Vp *v = vp_cur;
  if (v->nint == v->cint) {
    v->cint = v->cint ? v->cint * 2 : 16;
    v->internal = realloc(v->internal, v->cint * sizeof(int));
  }
  v->internal[v->nint++] = fd;
}
static void delint(int fd) {
  Vp *v = vp_cur;
  if ((unsigned)fd < 64)
    v->coproc &= ~BIT(fd);
  for (int i = 0; i < v->nint; i++)
    if (v->internal[i] == fd) {
      v->internal[i] = v->internal[--v->nint];
      return;
    }
}
// runtime descriptors live above user ones: at FDBASE, or lower when RLIMIT_NOFILE leaves no room there
static int dupfd(int fd) {
  int n = fcntl(fd, F_DUPFD_CLOEXEC, FDBASE);
  if (n < 0 && (errno == EINVAL || errno == EMFILE)) {
    struct rlimit r;
    if (!getrlimit(RLIMIT_NOFILE, &r) && r.rlim_cur < 2 * FDBASE && r.rlim_cur >= 8)
      n = fcntl(fd, F_DUPFD_CLOEXEC, (int)(r.rlim_cur / 2 > 10 ? r.rlim_cur / 2 : r.rlim_cur >= 14 ? 10 : 4));
  }
  return n;
} // (a very low limit: the runtime's above the first few, as many as fit)
static int hi(int fd) {
  int n = dupfd(fd);
  {
    int e = errno;
    close(fd);
    errno = e;
  }
  if (n >= 0)
    addint(n);
  return n;
}
// pipe() -> read end, write end | nil, message, errno (no pipe, or no room for its ends: RLIMIT_NOFILE)
static int l_pipe(lua_State *L) {
  int p[2];
  if (pipe2(p, O_CLOEXEC))
    return err(L);
  int a = hi(p[0]);
  if (a < 0) {
    int e = errno;
    close(p[1]);
    errno = e;
    return err(L);
  }
  int b = hi(p[1]);
  if (b < 0) {
    int e = errno;
    delint(a);
    close(a);
    errno = e;
    return err(L);
  }
  lua_pushinteger(L, a);
  lua_pushinteger(L, b);
  return 2;
}
static int l_save(lua_State *L) {
  int n = dupfd(ckint(L, 1));
  if (n >= 0)
    addint(n);
  return ok(L, n);
}
static int l_dup2(lua_State *L) {
  int a = ckint(L, 1), b = ckint(L, 2);
  if (a != b)
    delint(b);
  return ok(L, dup2(a, b));
}
// A command substitution can redirect from these ends. Its own commands still drop them.
static int l_hide(lua_State *L) {
  int f = ckint(L, 1);
  if (fcntl(f, F_SETFD, FD_CLOEXEC))
    return err(L);
  addint(f);
  if (f < 64)
    vp_cur->coproc |= BIT(f);
  lua_pushboolean(L, 1);
  return 1;
}
static int l_close(lua_State *L) {
  int f = ckint(L, 1);
  delint(f);
  return ok(L, close(f));
}
void vp_fdgone(int fd) {
  if (vp_cur)
    delint(fd);
} // for C modules that close a runtime descriptor themselves
static int l_adopt(lua_State *L) {
  int f = ckint(L, 1);
  delint(f);
  return ok(L, fcntl(f, F_SETFD, 0));
}
static int openm0(int at, const char *p, const char *m, int x);
static int openm(int at, const char *p, const char *m, int x) {
  return vp_ownobj(openm0(at, p, m, x));
}
static int openm0(int at, const char *p, const char *m,
                  int x) { // mode letter to descriptor, relative to directory `at` (or AT_FDCWD)
#define OP(fl) (at == AT_FDCWD ? vp_open(p, (fl) | x, 0666) : openat(at, p, (fl) | x | O_CLOEXEC, 0666))
  if (!strcmp(m, "p"))
    return at == AT_FDCWD ? vp_open(p, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | x, 0600)
                          : openat(at, p, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | x | O_CLOEXEC,
                                   0600); // private: the runtime's own temporary files
  if (!strcmp(m, "C")) {
    int fd = OP(O_WRONLY | O_CREAT | O_EXCL);
    if (fd < 0 && errno == EEXIST) {
      fd = OP(O_WRONLY);
      struct stat st;
      if (fd >= 0 && !fstat(fd, &st) && S_ISREG(st.st_mode)) {
        close(fd);
        errno = EEXIST;
        return -1;
      }
    }
    return fd;
  }
  return OP(!strcmp(m, "r")   ? O_RDONLY
            : !strcmp(m, "w") ? O_WRONLY | O_CREAT | O_TRUNC
            : !strcmp(m, "a") ? O_WRONLY | O_CREAT | O_APPEND
            : !strcmp(m, "x") ? O_WRONLY | O_CREAT | O_EXCL
                              : O_RDWR | O_CREAT);
}
int vp_fstatat(int a, const char *p, struct stat *b, int f) {
  char v[PATH_MAX];
  p = metapath(a, p, v, f);
  return p ? fstatat(a, p, b, f) : -1;
}
int vp_stat(const char *p, struct stat *b) {
  return vp_fstatat(AT_FDCWD, p, b, 0);
}
int vp_lstat(const char *p, struct stat *b) {
  return vp_fstatat(AT_FDCWD, p, b, AT_SYMLINK_NOFOLLOW);
}
int vp_access(const char *p, int m) {
  char v[PATH_MAX];
  return access(vproc(p, v, 0), m);
}
int vp_faccessat(int a, const char *p, int m, int f) {
  char v[PATH_MAX];
  return faccessat(a, vproc(p, v, 0), m, f);
}
ssize_t vp_readlink(const char *p, char *b, size_t n) {
  char v[PATH_MAX];
  return readlink(vproc(p, v, 0), b, n);
}
ssize_t vp_readlinkat(int a, const char *p, char *b, size_t n) {
  char v[PATH_MAX];
  return readlinkat(a, vproc(p, v, 0), b, n);
}
int vp_chdir(const char *p) {
  char v[PATH_MAX];
  p = openpath(AT_FDCWD, p, v, O_DIRECTORY);
  return p ? chdir(p) : -1;
}
static int l_openf(lua_State *L) {
  if (!strcmp(ckstr(L, 2), "r")) {
    int c = vcmdline(ckstr(L, 1), O_RDONLY);
    if (c >= 0)
      return ok(L, hi(c));
  }
  int fd = openm(AT_FDCWD, ckstr(L, 1), ckstr(L, 2), 0);
  if (fd < 0)
    return err(L);
  return ok(L, hi(fd));
}
// openrec(path, how): how true: a link to nothing is an error; "n": a link is not followed (an exclusive create)
static int l_openrec(lua_State *L) {
  char vb[PATH_MAX];
  const char *p = openpath(AT_FDCWD, ckstr(L, 1), vb, lua_type(L, 2) == LUA_TSTRING ? O_NOFOLLOW : 0);
  if (!p)
    return err(L);
  char r[PATH_MAX], b[PATH_MAX];
  if (endpoint(p) >= 0) {
    lua_pushboolean(L, 0);
    return 1;
  }
  int fd = orec(AT_FDCWD, p, lua_type(L, 2) == LUA_TSTRING ? O_NOFOLLOW : lua_toboolean(L, 2) ? -1 : 0, b, r);
  if (fd >= 0 && !*b)
    fd = vp_ownobj(fd);
  if (fd < 0)
    return err(L);
  fd = hi(fd);
  if (fd < 0)
    return err(L);
  lua_pushinteger(L, fd);
  if (*b)
    lua_pushstring(L, b);
  else
    lua_pushnil(L);
  lua_pushstring(L, r);
  return 3;
}
// lexreal(path): where a path that does not resolve would lead (see lexreal above); nil when the path names nothing
// (empty or too long: refused whatever exists), false when where it leads cannot be told (the caller refuses)
static int l_lexreal(lua_State *L) {
  char vb[PATH_MAX], r[PATH_MAX];
  int lr = lexreal(AT_FDCWD, vproc(ckstr(L, 1), vb, 0), r);
  if (lr == -1)
    return 0;
  if (lr)
    lua_pushboolean(L, 0);
  else
    lua_pushstring(L, r);
  return 1;
}
// openheld(fd, mode): the held file itself
static int l_openheld(lua_State *L) {
  int h = ckint(L, 1);
  const char *m = ckstr(L, 2);
  char t[64];
  struct stat s;
  if (fstat(h, &s))
    return err(L);
  if (*m == 'x' || *m == 'p' || (*m == 'C' && S_ISREG(s.st_mode))) {
    errno = EEXIST;
    return err(L);
  }
  snprintf(t, sizeof t, "/proc/thread-self/fd/%d", h);
  int fd = vp_ownobj(open(t, (*m == 'r'   ? O_RDONLY
                              : *m == 'w' ? O_WRONLY | O_TRUNC
                              : *m == 'a' ? O_WRONLY | O_APPEND
                              : *m == 'C' ? O_WRONLY
                                          : O_RDWR) |
                                 O_CLOEXEC));
  if (fd < 0)
    return err(L);
  return ok(L, hi(fd));
}
// inet(host, port, udp): a socket connected to it, for bash's /dev/tcp/HOST/PORT and /dev/udp/HOST/PORT; never in
// an untrusted session. Each address getaddrinfo gives is tried in turn
static int l_inet(lua_State *L) {
  const char *h = ckstr(L, 1), *p = ckstr(L, 2);
  int udp = lua_toboolean(L, 3);
  if (vp_cur && vp_cur->untrusted) {
    errno = EACCES;
    return err(L);
  }
  struct addrinfo hi_ = {0}, *ai = 0;
  hi_.ai_family = AF_UNSPEC;
  hi_.ai_socktype = udp ? SOCK_DGRAM : SOCK_STREAM;
  int g = getaddrinfo(h, p, &hi_, &ai);
  if (g) {
    lua_pushnil(L);
    lua_pushstring(L, g == EAI_SYSTEM ? strerror(errno) : gai_strerror(g));
    lua_pushinteger(L, EINVAL);
    lua_pushstring(L, g == EAI_SERVICE ? p : h);
    return 4;
  } // (the name that did not resolve)
  int fd = -1, e = ECONNREFUSED;
  for (struct addrinfo *a = ai; a; a = a->ai_next) {
    fd = socket(a->ai_family, a->ai_socktype | SOCK_CLOEXEC, a->ai_protocol);
    if (fd < 0) {
      e = errno;
      continue;
    }
    int r;
    while ((r = connect(fd, a->ai_addr, a->ai_addrlen)) < 0 && errno == EINTR)
      ;
    if (!r)
      break;
    e = errno;
    close(fd);
    fd = -1;
  }
  freeaddrinfo(ai);
  if (fd < 0) {
    errno = e;
    return err(L);
  }
  return ok(L, hi(fd));
}
static int l_openat(lua_State *L) {
  int fd = openm(ckint(L, 1), ckstr(L, 2), ckstr(L, 3), O_NOFOLLOW);
  if (fd < 0)
    return err(L);
  return ok(L, hi(fd));
}
// tmpopen(dir or held directory, named): a new file without a name (O_TMPFILE|O_EXCL, 0600) in that directory, open
// for reading and writing; no other process can see, swap, fill or link it. named: where the file system cannot hold
// unnamed files (EOPNOTSUPP, EISDIR, EINVAL), a named one, removed at once while the name is still ours (never under a
// policy: only the runtime's own spool files without one)
static int l_tmpopen(lua_State *L) {
  int at = AT_FDCWD;
  const char *d = ".";
  char vb[PATH_MAX];
  if (lua_type(L, 1) == LUA_TNUMBER)
    at = ckint(L, 1);
  else
    d = vproc(ckstr(L, 1), vb, 0);
  int fd = openat(at, d, O_TMPFILE | O_RDWR | O_EXCL | O_CLOEXEC, 0600);
  if (fd < 0 && (errno == EOPNOTSUPP || errno == EISDIR || errno == EINVAL) && lua_toboolean(L, 2)) {
    int e0 = errno, dfd = openat(at, d, O_PATH | O_DIRECTORY | O_CLOEXEC);
    if (dfd < 0)
      return err(L);
    char n[32];
    for (int i = 0; i < 100; i++) {
      unsigned char r[8];
      if (getrandom(r, 6, GRND_NONBLOCK) != 6) {
        struct timespec ts;
        clock_gettime(CLOCK_MONOTONIC, &ts);
        unsigned long long x = (unsigned long long)ts.tv_nsec * 2654435761u ^ (unsigned)i;
        memcpy(r, &x, 8);
      }
      snprintf(n, sizeof n, "dialectsh-%02x%02x%02x%02x%02x%02x", r[0], r[1], r[2], r[3], r[4], r[5]);
      fd = openat(dfd, n, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
      if (fd >= 0 || errno != EEXIST)
        break;
    }
    if (fd >= 0) {
      struct stat a, b;
      if (!fstat(fd, &a) && !fstatat(dfd, n, &b, AT_SYMLINK_NOFOLLOW) && a.st_dev == b.st_dev && a.st_ino == b.st_ino)
        unlinkat(dfd, n, 0);
    } else if (errno == EEXIST)
      errno = e0;
    int e = errno;
    close(dfd);
    errno = e;
  }
  if (fd < 0)
    return err(L);
  return ok(L, hi(fd));
}
// launch record of a file: the file itself, held open. execrec(path) -> fd, real, type, executable, first bytes
static int l_execrec(lua_State *L) {
  char vb[PATH_MAX];
  const char *p = vproc(ckstr(L, 1), vb, 0);
  char r[PATH_MAX], t[64], b[256];
  int fd = vp_ownobj(open(p, O_PATH | O_CLOEXEC));
  if (fd < 0)
    return err(L);
  struct stat s;
  if (fstat(fd, &s) || fdpath(fd, r)) {
    int e = errno;
    close(fd);
    errno = e;
    return err(L);
  }
  fd = hi(fd);
  if (fd < 0)
    return err(L);
  snprintf(t, sizeof t, "/proc/thread-self/fd/%d", fd);
  ssize_t n = -1;
  if (S_ISREG(s.st_mode)) {
    int rd = open(t, O_RDONLY | O_CLOEXEC);
    if (rd >= 0) {
      n = read(rd, b, 256);
      close(rd);
    }
  }
  lua_pushinteger(L, fd);
  lua_pushstring(L, r);
  lua_pushstring(L, S_ISREG(s.st_mode) ? "f" : S_ISDIR(s.st_mode) ? "d" : "o");
  lua_pushboolean(L, !access(t, X_OK));
  if (n < 0)
    lua_pushnil(L);
  else
    lua_pushlstring(L, b, n);
  return 5;
}
static int l_reopen(lua_State *L) {
  char t[64];
  snprintf(t, sizeof t, "/proc/thread-self/fd/%d", ckint(L, 1));
  int fd = vp_ownobj(open(t, O_RDONLY | O_CLOEXEC));
  if (fd < 0)
    return err(L);
  return ok(L, hi(fd));
}
// seek(fd, off [,whence "set"|"cur"|"end"]) -> new offset, or nil,err (not seekable: a pipe)
static int l_seek(lua_State *L) {
  int fd = ckint(L, 1);
  off_t o = luaL_checkinteger(L, 2);
  const char *w = luaL_optstring(L, 3, "set");
  off_t r = lseek(fd, o, w[0] == 'c' ? SEEK_CUR : w[0] == 'e' ? SEEK_END : SEEK_SET);
  if (r < 0)
    return err(L);
  lua_pushinteger(L, r);
  return 1;
}
// an interrupted call: a signal from outside is posted by sigwake, not the handler; it has had its chance (at most
// 0.2 s) before the call is restarted, or a trap would wait for the call to end (a read of a fifo: bash runs it now)
static int eintr(void) {
  for (int t = 0;
       t < 4000 && atomic_load(&swon) && atomic_load(&swdone) != atomic_load(&swin) && !atomic_load(&vp_cur->pend); t++)
    usleep(50);
  return !atomic_load(&vp_cur->pend);
}
static int l_read(lua_State *L) {
  int fd = ckint(L, 1);
  size_t n = luaL_optinteger(L, 2, 65536);
  luaL_Buffer b;
  char *p = luaL_buffinitsize(L, &b, n);
  ssize_t r;
  do
    r = read(fd, p, n);
  while (r < 0 && errno == EINTR && eintr());
  if (r < 0)
    return err(L);
  luaL_pushresultsize(&b, r);
  return 1;
}
// readline(fd) -> text, true (a newline ended it) | text, false (end of input) | text, nil, message, errno (a read
// error, or EINTR with a signal pending: the text so far is consumed, the caller acts on the signal and reads on)
static int l_readline(lua_State *L) { // byte-wise: never over-reads a shared fd
  int fd = ckint(L, 1);
  luaL_Buffer b;
  luaL_buffinit(L, &b);
  char c;
  int got = 0;
  for (;;) {
    ssize_t r = read(fd, &c, 1);
    if (r < 0 && errno == EINTR && eintr())
      continue;
    if (r < 0) {
      int e = errno;
      luaL_pushresult(&b);
      lua_pushnil(L);
      lua_pushstring(L, strerror(e));
      lua_pushinteger(L, e);
      return 4;
    }
    if (!r) {
      luaL_pushresult(&b);
      lua_pushboolean(L, 0);
      return 2;
    }
    got = 1;
    if (c == '\n')
      break;
    luaL_addchar(&b, c);
  }
  (void)got;
  luaL_pushresult(&b);
  lua_pushboolean(L, 1);
  return 2;
}
// readdelim(fd, delim, esc): the bytes up to the first delim byte (not included), for bash's read. esc: a backslash
// takes the byte after it, which then ends nothing. A regular file is read in blocks and the offset put back just
// past the delimiter (bash's zsyncfd); anything else byte by byte, so a shared pipe or terminal is never over-read.
// -> text, true (the delimiter was read) | text, false (end of input) | text, nil, message, errno (a read error, or
// EINTR with a signal pending: the text read so far is consumed)
static int l_readdelim(lua_State *L) {
  int fd = ckint(L, 1);
  size_t dl;
  const char *ds = luaL_checklstring(L, 2, &dl);
  int d = dl ? (unsigned char)ds[0] : 0, esc = lua_toboolean(L, 3);
  struct stat st;
  int blk = fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && lseek(fd, 0, SEEK_CUR) >= 0;
  luaL_Buffer b;
  luaL_buffinit(L, &b);
  char buf[4096];
  int bs = 0;
  for (;;) {
    ssize_t r = read(fd, buf, blk ? sizeof buf : 1);
    if (r < 0) {
      int e = errno;
      if (e == EINTR && eintr())
        continue;
      luaL_pushresult(&b);
      lua_pushnil(L);
      lua_pushstring(L, strerror(e));
      lua_pushinteger(L, e);
      return 4;
    }
    if (r == 0) {
      luaL_pushresult(&b);
      lua_pushboolean(L, 0);
      return 2;
    }
    for (ssize_t i = 0; i < r; i++) {
      int c = (unsigned char)buf[i];
      if (bs)
        bs = 0;
      else if (esc && c == '\\')
        bs = 1;
      else if (c == d) {
        luaL_addlstring(&b, buf, i);
        if (blk && i + 1 < r)
          lseek(fd, (off_t)(i + 1 - r), SEEK_CUR);
        luaL_pushresult(&b);
        lua_pushboolean(L, 1);
        return 2;
      }
    }
    luaL_addlstring(&b, buf, r);
  }
}
// a builtin's write (printf, echo) is cut short only by a signal that ends the strand: a trapped one (trap : CHLD,
// USR1) runs its trap once the whole text is written, as in bash (else the output after the first pipe buffer was lost)
static int wrstop(void) {
  Vp *v = vp_cur;
  return !v->mask && (atomic_load(&v->pend) & ~atomic_load(&v->trapmask));
}
static int wr(int fd, const char *s, size_t n) {
  while (n) {
    ssize_t r = write(fd, s, n);
    if (r < 0) {
      if (errno == EPIPE)
        post(vp_cur, SIGPIPE);
      if (errno == EINTR && !wrstop())
        continue;
      return -1;
    }
    s += r;
    n -= r;
  }
  return 0;
}
static int l_write(lua_State *L) {
  size_t n;
  int fd = ckint(L, 1);
  const char *s = luaL_checklstring(L, 2, &n);
  return ok(L, wr(fd, s, n));
}
static int l_writesome(lua_State *L) {
  size_t n;
  int fd = ckint(L, 1);
  const char *s = luaL_checklstring(L, 2, &n);
  size_t o = luaL_optinteger(L, 3, 0);
  if (o > n)
    o = n;
  ssize_t r = write(fd, s + o, n - o);
  if (r < 0 && (errno == EAGAIN || errno == EINTR))
    r = 0;
  return ok(L, r);
}
// trapmask(sig, trapped, ignored); KILL and STOP can be neither. ignored() lists this strand's ignored signals
static int l_trapmask(lua_State *L) {
  int s = ckint(L, 1);
  if (s > 0 && s < 64 && s != SIGKILL && s != SIGSTOP && s != SIGWAKE) {
    unsigned long long b = 1ull << s;
    Vp *v = vp_cur;
    if (lua_toboolean(L, 2))
      atomic_fetch_or(&v->trapmask, b);
    else
      atomic_fetch_and(&v->trapmask, ~b);
    if (lua_toboolean(L, 3))
      atomic_fetch_or(&v->ignmask, b);
    else
      atomic_fetch_and(&v->ignmask, ~b);
  }
  return 0;
}
static int l_ignored(lua_State *L) {
  unsigned long long g = atomic_load(&vp_cur->ignmask);
  lua_newtable(L);
  for (int s = 1, i = 0; s < 64; s++)
    if (g >> s & 1) {
      lua_pushinteger(L, s);
      lua_rawseti(L, -2, ++i);
    }
  return 1;
}
// waitany({ids}): index of one that has finished (not reaped); nil when interrupted or no id is known
static int l_waitany(lua_State *L) {
  int n = luaL_len(L, 1);
  int *id = malloc((n + 1) * sizeof *id);
  for (int i = 0; i < n; i++) {
    lua_rawgeti(L, 1, i + 1);
    id[i] = lua_tointeger(L, -1);
    lua_pop(L, 1);
  }
  int r = 0, known = 1;
  pthread_mutex_lock(&mu);
  while (!r && known && !atomic_load(&vp_cur->pend)) {
    known = 0;
    for (int i = 0; i < n && !r; i++) {
      Vp *v = mine(id[i]);
      if (v) {
        known = 1;
        if (v->done)
          r = i + 1;
      }
    }
    if (!r && known)
      condwait();
  }
  pthread_mutex_unlock(&mu);
  free(id);
  if (!r)
    return 0;
  lua_pushinteger(L, r);
  return 1;
}
static int l_realpath(lua_State *L) {
  char b[PATH_MAX], vb[PATH_MAX];
  if (!realpath(vproc(ckstr(L, 1), vb, 0), b))
    return err(L);
  lua_pushstring(L, b);
  return 1;
}
// process-wide immutable code store: states carry handles, not bytes
static struct {
  char *p;
  size_t n;
  int next;
} *cs;
static int ncs, ccs, cb[4096]; /* chains: index+1 */
static pthread_mutex_t cmu = PTHREAD_MUTEX_INITIALIZER;
static int intern(const char *s, size_t n) {
  unsigned h = 2166136261u;
  for (size_t k = 0; k < n; k++)
    h = (h ^ (unsigned char)s[k]) * 16777619u;
  h = (h ^ h >> 15) & 4095;
  pthread_mutex_lock(&cmu);
  int i;
  for (i = cb[h] - 1; i >= 0; i = cs[i].next - 1)
    if (cs[i].n == n && !memcmp(cs[i].p, s, n))
      break;
  if (i < 0) {
    if (ncs == ccs) {
      ccs = ccs ? ccs * 2 : 64;
      cs = realloc(cs, ccs * sizeof *cs);
    }
    cs[ncs].p = malloc(n);
    memcpy(cs[ncs].p, s, n);
    cs[ncs].n = n;
    cs[ncs].next = cb[h];
    i = ncs++;
    cb[h] = ncs;
  }
  pthread_mutex_unlock(&cmu);
  return i + 1;
}
static int l_intern(lua_State *L) {
  size_t n;
  const char *s = luaL_checklstring(L, 1, &n);
  lua_pushinteger(L, intern(s, n));
  return 1;
}
static int l_code(lua_State *L) {
  int i = ckint(L, 1) - 1;
  pthread_mutex_lock(&cmu);
  const char *p = 0;
  size_t n = 0;
  if (i >= 0 && i < ncs) {
    p = cs[i].p;
    n = cs[i].n;
  }
  pthread_mutex_unlock(&cmu);
  if (!p)
    return 0;
  lua_pushlstring(L, p, n);
  return 1;
}
static int l_dropstd(lua_State *L) {
  (void)L;
  int n = open("/dev/null", O_RDWR | O_CLOEXEC);
  if (n >= 0) {
    for (int i = 0; i < 3; i++)
      dup2(n, i);
    close(n);
  }
  for (int i = 3; i < FDBASE; i++)
    close(i);
  Vp *v = vp_cur;
  for (int i = 0; i < v->nint; i++)
    close(v->internal[i]);
  v->nint = 0;
  v->coproc = 0;
  return 0;
}
static int l_tbopts(lua_State *L) {
  const char *o = toybox_opts(ckstr(L, 1));
  if (!o)
    return 0;
  lua_pushstring(L, o);
  return 1;
}
// the process takes this strand's place: same launcher, same foreground or background
static int l_chdir(lua_State *L) {
  return ok(L, vp_chdir(ckstr(L, 1)));
}
// the working directory held as a descriptor, to come back to it when its path cannot be walked again
static int l_cwdfd(lua_State *L) {
  int fd = open(".", O_PATH | O_DIRECTORY | O_CLOEXEC);
  if (fd < 0)
    return err(L);
  return ok(L, hi(fd));
}
static int l_fchdir(lua_State *L) {
  return ok(L, fchdir(ckint(L, 1)));
}
static int l_getcwd(lua_State *L) {
  char b[4096];
  if (!getcwd(b, sizeof b))
    return err(L);
  lua_pushstring(L, b);
  return 1;
}
static int l_umask(lua_State *L) {
  mode_t o;
  if (lua_isnone(L, 1)) {
    o = umask(0);
    umask(o);
  } else
    o = umask(luaL_checkinteger(L, 1));
  lua_pushinteger(L, o);
  return 1;
}
// the list at i made ready for tolist, before anything is allocated: what can raise (a value converted to a string,
// a NUL byte) raises here. A list holding a value that is no string is replaced at i by a list of their strings.
// Returns its length
static int strlist(lua_State *L, int i) {
  int c = (int)luaL_len(L, i), conv = 0;
  for (int k = 0; k < c && !conv; k++) {
    conv = lua_rawgeti(L, i, k + 1) != LUA_TSTRING;
    lua_pop(L, 1);
  }
  if (conv) {
    lua_createtable(L, c, 0);
    for (int k = 0; k < c; k++) {
      lua_rawgeti(L, i, k + 1);
      luaL_tolstring(L, -1, 0);
      lua_rawseti(L, -3, k + 1);
      lua_pop(L, 1);
    }
    lua_replace(L, i);
  }
  for (int k = 0; k < c; k++) {
    size_t z;
    lua_rawgeti(L, i, k + 1);
    int bad = strlen(lua_tolstring(L, -1, &z)) != z;
    lua_pop(L, 1);
    if (bad)
      luaL_error(L, "an argument or variable holds a NUL byte");
  }
  return c;
}
// the c strings of the list at i (strlist), malloc'd; raises nothing. 0: no memory (nothing kept), never a list cut
// short
static char **tolist(lua_State *L, int i, int c) {
  char **v = calloc(c + 1, sizeof *v);
  if (!v)
    return 0;
  for (int k = 0; k < c; k++) {
    size_t z;
    lua_rawgeti(L, i, k + 1);
    const char *s = lua_tolstring(L, -1, &z);
    v[k] = malloc(z + 1);
    if (v[k])
      memcpy(v[k], s, z + 1);
    lua_pop(L, 1);
    if (!v[k]) {
      for (int q = 0; q < k; q++)
        free(v[q]);
      free(v);
      errno = ENOMEM;
      return 0;
    }
  }
  return v;
}
static void freelist(char **v) {
  for (char **p = v; *p; p++)
    free(*p);
  free(v);
}

// ---------- unshare refused: a strand is a child process of our own binary. State, code and result cross as bytes in
// anonymous files; same record rules
static atomic_int nounshare;
typedef struct {
  char *p;
  size_t n, c;
  int bad;
} Buf;
static void bput(Buf *b, const void *s, size_t n) {
  if (!n || b->bad)
    return;
  if (b->n + n > b->c) {
    size_t c = (b->n + n) * 2 + 256;
    char *q = realloc(b->p, c);
    if (!q) {
      b->bad = 1;
      return;
    }
    b->p = q;
    b->c = c;
  }
  memcpy(b->p + b->n, s, n);
  b->n += n;
}
static void bstr(Buf *b, const char *s, size_t n) {
  bput(b, &n, sizeof n);
  bput(b, s, n);
}
// tables written so far, by address -> their number (1, 2, ...): a table met again is written as a reference (103)
typedef struct {
  const void **k;
  int *v;
  size_t cap, n;
} Pm;
static size_t pmh(const Pm *m, const void *p) {
  return (size_t)(((uintptr_t)p >> 4) * 11400714819323198485ull) & (m->cap - 1);
}
static int pmget(const Pm *m, const void *p) {
  if (!m->cap)
    return 0;
  for (size_t h = pmh(m, p); m->k[h]; h = (h + 1) & (m->cap - 1))
    if (m->k[h] == p)
      return m->v[h];
  return 0;
}
static int pmput(Pm *m, const void *p, int v) {
  if ((m->n + 1) * 2 > m->cap) {
    Pm g = {0};
    g.cap = m->cap ? m->cap * 2 : 64;
    g.k = calloc(g.cap, sizeof *g.k);
    g.v = calloc(g.cap, sizeof *g.v);
    if (!g.k || !g.v) {
      free(g.k);
      free(g.v);
      return -1;
    }
    for (size_t j = 0; j < m->cap; j++)
      if (m->k[j]) {
        size_t h = pmh(&g, m->k[j]);
        while (g.k[h])
          h = (h + 1) & (g.cap - 1);
        g.k[h] = m->k[j];
        g.v[h] = m->v[j];
      }
    free(m->k);
    free(m->v);
    g.n = m->n;
    *m = g;
  }
  size_t h = pmh(m, p);
  while (m->k[h])
    h = (h + 1) & (m->cap - 1);
  m->k[h] = p;
  m->v[h] = v;
  m->n++;
  return 0;
}
static _Thread_local Pm *bseen;
static _Thread_local int bnext;
static void bvalr(Buf *b, lua_State *L, int i, int d) {
  i = lua_absindex(L, i);
  char t = (char)lua_type(L, i);
  if (d >= 60 || !lua_checkstack(L, 6)) {
    b->bad = 1;
    t = LUA_TNIL;
  }
  switch (t) {
  case LUA_TNIL:
    bput(b, &t, 1);
    break;
  case LUA_TBOOLEAN: {
    char v = (char)lua_toboolean(L, i);
    bput(b, &t, 1);
    bput(b, &v, 1);
    break;
  }
  case LUA_TNUMBER:
    if (lua_isinteger(L, i)) {
      lua_Integer v = lua_tointeger(L, i);
      t = 100;
      bput(b, &t, 1);
      bput(b, &v, sizeof v);
    } else {
      lua_Number v = lua_tonumber(L, i);
      bput(b, &t, 1);
      bput(b, &v, sizeof v);
    }
    break;
  case LUA_TSTRING: {
    size_t n;
    const char *s = lua_tolstring(L, i, &n);
    bput(b, &t, 1);
    bstr(b, s, n);
    break;
  }
  // vp.MISSING (104): the receiver's own address
  case LUA_TLIGHTUSERDATA:
    if (lua_touserdata(L, i) == &vp_missing) {
      t = 104;
      bput(b, &t, 1);
    } else {
      b->bad = 1;
      t = LUA_TNIL;
      bput(b, &t, 1);
    }
    break;
  case LUA_TTABLE:
    if (lua_getfield(L, i, "t") == LUA_TSTRING && !strcmp(lua_tostring(L, -1), "null")) {
      lua_pop(L, 1);
      t = 102;
      bput(b, &t, 1);
      break;
    }
    lua_pop(L, 1); // dsh's null: the receiver's own __NULL (as xcopy)
    {
      const void *p = lua_topointer(L, i);
      int id = pmget(bseen, p);
      if (id) {
        t = 103;
        bput(b, &t, 1);
        bput(b, &id, sizeof id);
        break;
      }
      int xt = xtof(L, i);
      if (xt == 2) {
        b->bad = 1;
        t = LUA_TNIL;
        bput(b, &t, 1);
        break;
      }
      if (pmput(bseen, p, ++bnext))
        b->bad = 1;
      // a registered type (105): its name, then the table as any other
      if (xt == 1) {
        size_t n;
        const char *s = lua_tolstring(L, -1, &n);
        char x = 105;
        bput(b, &x, 1);
        bstr(b, s, n);
        lua_pop(L, 1);
      }
    }
    bput(b, &t, 1);
    lua_pushnil(L);
    while (lua_next(L, i)) {
      bvalr(b, L, -2, d + 1);
      bvalr(b, L, -1, d + 1);
      lua_pop(L, 1);
    }
    t = 101;
    bput(b, &t, 1);
    break;
  default:
    b->bad = 1;
    t = LUA_TNIL;
    bput(b, &t, 1);
  }
}
static void bval(Buf *b, lua_State *L, int i, int d) {
  Pm m = {0}, *o = bseen;
  int on = bnext;
  bseen = &m;
  bnext = 0;
  bvalr(b, L, i, d);
  free(m.k);
  free(m.v);
  bseen = o;
  bnext = on;
}
static const void *rget(Rd *r, size_t n) {
  if (r->bad || (size_t)(r->e - r->p) < n) {
    r->bad = 1;
    return 0;
  }
  const void *q = r->p;
  r->p += n;
  return q;
}
static size_t rlen(Rd *r) {
  const void *q = rget(r, sizeof(size_t));
  size_t n = 0;
  if (q)
    memcpy(&n, q, sizeof n);
  return n;
}
static int r_int(Rd *r) {
  const void *q = rget(r, sizeof(int));
  int n = 0;
  if (q)
    memcpy(&n, q, sizeof n);
  return n;
}
// rseen: L's index of the tables read so far, by number, for the references (103)
static _Thread_local int rseen, rnext;
static int rvalr(Rd *r, lua_State *L) {
  const char *t = rget(r, 1);
  if (!t || !lua_checkstack(L, 6)) {
    r->bad = 1;
    lua_pushnil(L);
    return 1;
  }
  const void *q;
  switch (*t) {
  case 101:
    return 0;
  case LUA_TBOOLEAN:
    q = rget(r, 1);
    lua_pushboolean(L, q && *(const char *)q);
    break;
  case 100: {
    lua_Integer v = 0;
    if ((q = rget(r, sizeof v)))
      memcpy(&v, q, sizeof v);
    lua_pushinteger(L, v);
    break;
  }
  case LUA_TNUMBER: {
    lua_Number v = 0;
    if ((q = rget(r, sizeof v)))
      memcpy(&v, q, sizeof v);
    lua_pushnumber(L, v);
    break;
  }
  case LUA_TSTRING: {
    size_t n = rlen(r);
    q = rget(r, n);
    if (q)
      lua_pushlstring(L, q, n);
    else
      lua_pushnil(L);
    break;
  }
  case 102:
    if (lua_getglobal(L, "__NULL") == LUA_TNIL) {
      lua_pop(L, 1);
      lua_newtable(L);
      lua_pushliteral(L, "null");
      lua_setfield(L, -2, "t");
    }
    break;
  case 104:
    lua_pushlightuserdata(L, &vp_missing);
    break;
  case 105: {
    size_t n = rlen(r);
    q = rget(r, n);
    const char *u = rget(r, 1);
    if (!q || !u || *u != LUA_TTABLE || n > 255) {
      r->bad = 1;
      lua_pushnil(L);
      break;
    }
    char nm[256];
    memcpy(nm, q, n);
    nm[n] = 0;
    int id = ++rnext;
    lua_newtable(L);
    lua_pushvalue(L, -1);
    lua_rawseti(L, rseen, id);
    while (!r->bad && rvalr(r, L)) {
      if (!rvalr(r, L)) {
        r->bad = 1;
        lua_pop(L, 1);
        break;
      }
      if (lua_isnil(L, -2))
        lua_pop(L, 2);
      else
        lua_rawset(L, -3);
    }
    if (!r->bad && xtset(L, nm))
      r->bad = 1;
    lua_pushvalue(L, -1);
    lua_rawseti(L, rseen, id);
    break;
  }
  case 103: {
    int id = 0;
    if ((q = rget(r, sizeof id)))
      memcpy(&id, q, sizeof id);
    if (id < 1 || id > rnext) {
      r->bad = 1;
      lua_pushnil(L);
    } else
      lua_rawgeti(L, rseen, id);
    break;
  }
  case LUA_TTABLE:
    lua_newtable(L);
    lua_pushvalue(L, -1);
    lua_rawseti(L, rseen, ++rnext);
    while (!r->bad && rvalr(r, L)) {
      if (!rvalr(r, L)) {
        r->bad = 1;
        lua_pop(L, 1);
        break;
      }
      if (lua_isnil(L, -2))
        lua_pop(L, 2);
      else
        lua_rawset(L, -3);
    }
    break;
  default:
    lua_pushnil(L);
  }
  return 1;
}
// L must be in a protected call (xsafe): a failed allocation raises there
static int rval(Rd *r, lua_State *L) {
  int o = rseen, on = rnext;
  if (!lua_checkstack(L, 8)) {
    r->bad = 1;
    lua_pushnil(L);
    return 1;
  }
  lua_newtable(L);
  rseen = lua_gettop(L);
  rnext = 0;
  int k = rvalr(r, L);
  lua_remove(L, rseen);
  rseen = o;
  rnext = on;
  return k;
}
// past a file size limit (bfile): a pipe made big enough holds it, its writer closed (the reader takes it to EOF)
static int bpipe(const Buf *b) {
  int p[2];
  if (pipe2(p, O_CLOEXEC))
    return -1;
  if (fcntl(p[1], F_SETPIPE_SZ, (int)(b->n < 4096 ? 4096 : b->n > INT_MAX / 2 ? INT_MAX / 2 : b->n)) < (long)b->n) {
    close(p[0]);
    close(p[1]);
    errno = EFBIG;
    return -1;
  }
  size_t o = 0;
  while (o < b->n) {
    ssize_t k = write(p[1], b->p + o, b->n - o);
    if (k < 0 && errno == EINTR)
      continue;
    if (k <= 0) {
      close(p[0]);
      close(p[1]);
      errno = EFBIG;
      return -1;
    }
    o += k;
  }
  close(p[1]);
  int h = dupfd(p[0]);
  close(p[0]);
  return h;
}
static int bfile(const Buf *b) {
  int fd = memfd_create("dsh", MFD_CLOEXEC);
  if (fd < 0)
    return -1;
  int h = dupfd(fd);
  close(fd);
  if (h < 0)
    return -1;
  size_t o = 0;
  Fsz g = {0};
  struct rlimit rl; /* the window only when the text is past the soft limit */
  if (!getrlimit(RLIMIT_FSIZE, &rl) && rl.rlim_cur != RLIM_INFINITY && b->n > rl.rlim_cur)
    fszon(&g);
  while (o < b->n) {
    ssize_t k = write(h, b->p + o, b->n - o);
    if (k < 0 && errno == EINTR)
      continue;
    if (k <= 0) {
      fszoff(&g);
      if (!k)
        errno = EFBIG;
      close(h);
      return k < 0 && errno == EFBIG ? bpipe(b) : -1;
    }
    o += k;
  }
  fszoff(&g);
  lseek(h, 0, SEEK_SET);
  return h;
}
// a text as a descriptor to read from: a memfd written in full (our own write, not under the script's file size limit)
static int l_textfd(lua_State *L) {
  size_t n;
  const char *s = luaL_checklstring(L, 1, &n);
  Buf b = {(char *)s, n, n, 0};
  int h = bfile(&b);
  if (h < 0)
    return err(L);
  addint(h);
  return ok(L, h);
}
static char *rfile(int fd, size_t *n) {
  struct stat s;
  if (fstat(fd, &s))
    return 0;
  if (S_ISFIFO(s.st_mode)) {
    size_t c = 65536, o = 0;
    char *p = malloc(c + 1);
    while (p) {
      if (o == c) {
        char *q = realloc(p, 2 * c + 1);
        if (!q) {
          free(p);
          return 0;
        }
        p = q;
        c *= 2;
      }
      ssize_t k = read(fd, p + o, c - o);
      if (k < 0 && errno == EINTR)
        continue;
      if (k < 0) {
        free(p);
        return 0;
      }
      if (!k)
        break;
      o += k;
    }
    if (p)
      *n = o;
    return p;
  } /* (bpipe) */
  char *p = malloc(s.st_size + 1);
  size_t o = 0;
  while (p && o < (size_t)s.st_size) {
    ssize_t k = pread(fd, p + o, s.st_size - o, o);
    if (k < 0 && errno == EINTR)
      continue;
    if (k < 0) {
      free(p);
      return 0;
    }
    if (!k)
      break;
    o += k;
  }
  if (p)
    *n = o;
  return p;
}
static lua_State *result(int fd) {
  size_t n = 0;
  char *p = rfile(fd, &n);
  delint(fd);
  close(fd);
  if (!p)
    return 0;
  if (!n) {
    free(p);
    return 0;
  }
  Rd r = {p, p + n, 0};
  lua_State *L = rvalstate(&r);
  free(p);
  return L ? L : xerrstate("not enough memory to pass the strand's result");
}
static const char *untenv(int l) {
  return l >= 3 ? "DSH_UNTRUSTED=3" : "DSH_UNTRUSTED=1";
} // what children get: the level of untrusted code (spec/10-dsh.md)
// compiled library chunks of this process, by path (vp.chunk): a child strand gets them with its state, with the
// runtime's own (boot), and so does not compile what its parent compiled. Only the runtime fills it, from files it
// loaded as text; the child's copy comes over the authenticated channel, as its code does
// p: being compiled by a start-up helper (precompile): a reader waits for it (chcv). v 0: none (the file failed)
static pthread_mutex_t chmu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t chcv = PTHREAD_COND_INITIALIZER;
static struct {
  char *k;
  char *v;
  size_t n;
  int p;
} *chk;
static int nchk, cchk, chpend;
// a new entry for k (chmu held): -1 when there is no memory for it (the chunk is not kept)
static int chadd(const char *k) {
  if (nchk == cchk) {
    int c = cchk ? 2 * cchk : 32;
    void *q = realloc(chk, c * sizeof *chk);
    if (!q)
      return -1;
    chk = q;
    cchk = c;
  }
  char *kc = strdup(k);
  if (!kc)
    return -1;
  chk[nchk].k = kc;
  chk[nchk].v = 0;
  chk[nchk].n = 0;
  chk[nchk].p = 0;
  return nchk++;
}
// No Lua call may raise while a lock is held (a failed allocation would leave it held, and the next caller would wait
// for ever): a getter makes room first, then copies under the lock into it, and pushes the copy after
static int l_chunk(lua_State *L) {
  size_t kl;
  const char *k = luaL_checklstring(L, 1, &kl);
  size_t n = 0;
  const char *v = lua_isnoneornil(L, 2) ? 0 : luaL_checklstring(L, 2, &n);
  if (!v) {
    char *b = 0;
    size_t room = 0;
    for (;;) {
      pthread_mutex_lock(&chmu);
      int i = 0;
      for (; i < nchk && strcmp(chk[i].k, k); i++)
        ;
      while (i < nchk && chk[i].p)
        pthread_cond_wait(&chcv, &chmu);
      if (i >= nchk || !chk[i].v) {
        pthread_mutex_unlock(&chmu);
        lua_pushnil(L);
        return 1;
      }
      size_t cn = chk[i].n;
      if (b && cn <= room) {
        memcpy(b, chk[i].v, cn);
        pthread_mutex_unlock(&chmu);
        lua_pushlstring(L, b, cn);
        return 1;
      }
      pthread_mutex_unlock(&chmu);
      if (b)
        lua_pop(L, 1);
      b = lua_newuserdatauv(L, cn ? cn : 1, 0);
      room = cn;
    }
  }
  // (a setter copies before the lock; without memory for the copy or an entry the chunk is not kept, and one being
  // compiled is no longer waited for)
  char *vc = malloc(n ? n : 1);
  if (vc)
    memcpy(vc, v, n);
  pthread_mutex_lock(&chmu);
  int i = 0;
  for (; i < nchk && strcmp(chk[i].k, k); i++)
    ;
  if (i == nchk && vc)
    i = chadd(k);
  if (i >= 0 && i < nchk) {
    if (chk[i].p) {
      chk[i].p = 0;
      chpend--;
      pthread_cond_broadcast(&chcv);
    }
    free(chk[i].v);
    chk[i].v = vc;
    chk[i].n = vc ? n : 0;
    vc = 0;
  }
  pthread_mutex_unlock(&chmu);
  free(vc);
  return 0;
}
// compile cache (rt/ccache.lua) --------------------------------------------------------------------------------
// SHA-256 (FIPS 180-4): vp.sha256(s, ...) -> the hex digest of the strings one after another
static const uint32_t K256[64] = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2};
typedef struct {
  uint32_t h[8];
  unsigned char b[64];
  size_t nb;
  uint64_t len;
} Sha;
#define ROR(x, n) (((x) >> (n)) | ((x) << (32 - (n))))
static void shablock(Sha *s, const unsigned char *p) {
  uint32_t w[64], a[8];
  for (int i = 0; i < 16; i++)
    w[i] = (uint32_t)p[4 * i] << 24 | (uint32_t)p[4 * i + 1] << 16 | (uint32_t)p[4 * i + 2] << 8 | p[4 * i + 3];
  for (int i = 16; i < 64; i++) {
    uint32_t s0 = ROR(w[i - 15], 7) ^ ROR(w[i - 15], 18) ^ (w[i - 15] >> 3),
             s1 = ROR(w[i - 2], 17) ^ ROR(w[i - 2], 19) ^ (w[i - 2] >> 10);
    w[i] = w[i - 16] + s0 + w[i - 7] + s1;
  }
  memcpy(a, s->h, sizeof a);
  for (int i = 0; i < 64; i++) {
    uint32_t S1 = ROR(a[4], 6) ^ ROR(a[4], 11) ^ ROR(a[4], 25), ch = (a[4] & a[5]) ^ (~a[4] & a[6]),
             t1 = a[7] + S1 + ch + K256[i] + w[i];
    uint32_t S0 = ROR(a[0], 2) ^ ROR(a[0], 13) ^ ROR(a[0], 22), mj = (a[0] & a[1]) ^ (a[0] & a[2]) ^ (a[1] & a[2]),
             t2 = S0 + mj;
    memmove(a + 1, a, 7 * sizeof *a);
    a[4] += t1;
    a[0] = t1 + t2;
  }
  for (int i = 0; i < 8; i++)
    s->h[i] += a[i];
}
static void shaadd(Sha *s, const unsigned char *p, size_t n) {
  s->len += n;
  if (s->nb) {
    size_t k = 64 - s->nb < n ? 64 - s->nb : n;
    memcpy(s->b + s->nb, p, k);
    s->nb += k;
    p += k;
    n -= k;
    if (s->nb < 64)
      return;
    shablock(s, s->b);
    s->nb = 0;
  }
  for (; n >= 64; p += 64, n -= 64)
    shablock(s, p);
  memcpy(s->b, p, n);
  s->nb = n;
}
static int l_sha256(lua_State *L) {
  Sha s = {{0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19}, {0}, 0, 0};
  for (int i = 1; i <= lua_gettop(L); i++) {
    size_t n;
    const char *p = luaL_checklstring(L, i, &n);
    shaadd(&s, (const unsigned char *)p, n);
  }
  uint64_t bits = s.len * 8;
  unsigned char pad[72] = {0x80};
  size_t pn = (s.nb < 56 ? 56 : 120) - s.nb;
  for (int i = 0; i < 8; i++)
    pad[pn + i] = (unsigned char)(bits >> (56 - 8 * i));
  shaadd(&s, pad, pn + 8);
  char hex[65];
  for (int i = 0; i < 8; i++)
    snprintf(hex + 8 * i, 9, "%08x", s.h[i]);
  lua_pushlstring(L, hex, 64);
  return 1;
}
// vp.xxh64(s) -> s's XXH64 as 16 hex digits (zstd's copy, linked in): a fast digest of large, trusted text
unsigned long long ZSTD_XXH64(const void *, size_t, unsigned long long);
static int l_xxh64(lua_State *L) {
  size_t n;
  const char *p = luaL_checklstring(L, 1, &n);
  char hex[17];
  snprintf(hex, sizeof hex, "%016llx", ZSTD_XXH64(p, n, 0));
  lua_pushlstring(L, hex, 16);
  return 1;
}
// vp.ccmem(key [, value]): compiled texts kept for the whole process (every strand), at most CCMEM bytes; the
// oldest go first. Not given to a child process
#define CCMEM (32u << 20)
static pthread_mutex_t ccmu = PTHREAD_MUTEX_INITIALIZER;
static struct {
  char *k;
  char *v;
  size_t n;
} *cce;
static int ncc, ccc;
static size_t ccbytes;
static void ccdrop(int i) {
  ccbytes -= cce[i].n;
  free(cce[i].k);
  free(cce[i].v);
  memmove(cce + i, cce + i + 1, (ncc - i - 1) * sizeof *cce);
  ncc--;
}
static int l_ccmem(lua_State *L) {
  const char *k = luaL_checkstring(L, 1);
  size_t n = 0;
  const char *v = lua_isnoneornil(L, 2) ? 0 : luaL_checklstring(L, 2, &n);
  if (!v) {
    char *b = 0;
    size_t room = 0;
    for (;;) {
      pthread_mutex_lock(&ccmu);
      int i = 0;
      for (; i < ncc && strcmp(cce[i].k, k); i++)
        ;
      if (i >= ncc) {
        pthread_mutex_unlock(&ccmu);
        lua_pushnil(L);
        return 1;
      }
      size_t cn = cce[i].n;
      if (b && cn <= room) {
        memcpy(b, cce[i].v, cn);
        pthread_mutex_unlock(&ccmu);
        lua_pushlstring(L, b, cn);
        return 1;
      }
      pthread_mutex_unlock(&ccmu);
      if (b)
        lua_pop(L, 1);
      b = lua_newuserdatauv(L, cn ? cn : 1, 0);
      room = cn;
    }
  } // (copied under the lock: see l_chunk)
  pthread_mutex_lock(&ccmu);
  int i = 0;
  for (; i < ncc && strcmp(cce[i].k, k); i++)
    ;
  if (i < ncc)
    ccdrop(i);
  if (n <= CCMEM / 4) {
    while (ncc && ccbytes + n > CCMEM)
      ccdrop(0);
    char *kc = strdup(k), *vc = malloc(n ? n : 1);
    if (kc && vc && ncc == ccc) {
      int c = ccc ? 2 * ccc : 64;
      void *q = realloc(cce, c * sizeof *cce);
      if (q) {
        cce = q;
        ccc = c;
      }
    }
    if (kc && vc && ncc < ccc) {
      memcpy(vc, v, n);
      cce[ncc].k = kc;
      cce[ncc].v = vc;
      cce[ncc].n = n;
      ncc++;
      ccbytes += n;
    } else {
      free(kc);
      free(vc);
    }
  }
  pthread_mutex_unlock(&ccmu);
  return 0;
}
// vp.ccdir(path) -> true when the cache directory is usable: made (0700) when missing, its parent there; ours
// alone (not a link, owned by us, no access for others)
static int l_ccdir(lua_State *L) {
  const char *p = luaL_checkstring(L, 1);
  struct stat s;
  if (lstat(p, &s) && errno == ENOENT)
    mkdir(p, 0700);
  lua_pushboolean(L, !lstat(p, &s) && S_ISDIR(s.st_mode) && s.st_uid == geteuid() && !(s.st_mode & 077));
  return 1;
}
// vp.ccread(path) -> its text | nil: only a regular file of ours that no one else can write
static int l_ccread(lua_State *L) {
  int f = open(luaL_checkstring(L, 1), O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
  if (f < 0)
    return 0;
  int fd = dupfd(f);
  close(f);
  if (fd < 0)
    return 0;
  struct stat s;
  if (fstat(fd, &s) || !S_ISREG(s.st_mode) || s.st_uid != geteuid() || (s.st_mode & 022) || s.st_size > (off_t)CCMEM) {
    close(fd);
    return 0;
  }
  char *b = malloc(s.st_size + 1);
  size_t o = 0;
  while (b && o < (size_t)s.st_size) {
    ssize_t k = read(fd, b + o, s.st_size - o);
    if (k < 0 && errno == EINTR)
      continue;
    if (k <= 0)
      break;
    o += k;
  }
  close(fd);
  if (b && o == (size_t)s.st_size)
    lua_pushlstring(L, b, o);
  else
    lua_pushnil(L);
  free(b);
  return 1;
}
// vp.ccwrite(dir, name, text, cap): written whole under a temporary name, then renamed (a reader sees the old file
// or the new one); then, past cap bytes in all, the oldest entries are removed down to three quarters of it
typedef struct {
  double t;
  off_t n;
  char nm[96];
} Cce;
static int ccold(const void *a, const void *b) {
  double x = ((const Cce *)a)->t, y = ((const Cce *)b)->t;
  return x < y ? -1 : x > y;
}
static int l_ccwrite(lua_State *L) {
  const char *d = luaL_checkstring(L, 1), *nm = luaL_checkstring(L, 2);
  size_t n;
  const char *v = luaL_checklstring(L, 3, &n);
  lua_Integer cap = luaL_checkinteger(L, 4);
  char tmp[PATH_MAX], fin[PATH_MAX];
  snprintf(fin, sizeof fin, "%s/%s", d, nm);
  snprintf(tmp, sizeof tmp, "%s/.tmp.%ld.%s", d, (long)syscall(SYS_gettid), nm);
  int f = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
  if (f < 0)
    return 0;
  int fd = dupfd(f);
  close(f);
  if (fd < 0) {
    unlink(tmp);
    return 0;
  }
  size_t o = 0;
  while (o < n) {
    ssize_t k = write(fd, v + o, n - o);
    if (k < 0 && errno == EINTR)
      continue;
    if (k <= 0)
      break;
    o += k;
  }
  if (close(fd) || o < n || rename(tmp, fin)) {
    unlink(tmp);
    return 0;
  }
  if (cap <= 0) {
    lua_pushboolean(L, 1);
    return 1;
  } // cap 0: written, no look at the rest (most writes)
  DIR *dp = opendir(d);
  if (!dp)
    return 0;
  Cce *e = 0;
  int ne = 0, ce = 0;
  off_t tot = 0;
  struct dirent *de;
  while ((de = readdir(dp))) {
    struct stat s;
    size_t l = strlen(de->d_name);
    if (l < 4 || l >= sizeof e->nm || strcmp(de->d_name + l - 3, ".dc") ||
        fstatat(dirfd(dp), de->d_name, &s, AT_SYMLINK_NOFOLLOW) || !S_ISREG(s.st_mode))
      continue;
    if (ne == ce) {
      Cce *q = realloc(e, (ce = ce ? 2 * ce : 64) * sizeof *e);
      if (!q)
        break;
      e = q;
    }
    e[ne].t = s.st_mtim.tv_sec + s.st_mtim.tv_nsec / 1e9;
    e[ne].n = (off_t)s.st_blocks * 512;
    memcpy(e[ne].nm, de->d_name, l + 1);
    ne++;
    tot += e[ne - 1].n;
  } // what the disk holds (a small entry takes a block)
  if (tot > cap) {
    qsort(e, ne, sizeof *e, ccold);
    for (int i = 0; i < ne && tot > cap / 4 * 3; i++)
      if (!unlinkat(dirfd(dp), e[i].nm, 0))
        tot -= e[i].n;
  }
  closedir(dp);
  free(e);
  lua_pushboolean(L, 1);
  return 1;
}
// a descriptor of the page for a child we start (close-on-exec, checked to be the page): -1 none
__attribute__((noinline)) static int vcopen(void) {
  if (vcfd < 0 || atomic_load(&vc) == &vclocal)
    return -1;
  int n;
  if (vchtid) {
    char p[64];
    snprintf(p, sizeof p, "/proc/self/task/%d/fd/%d", (int)vchtid, vcfd);
    n = open(p, O_RDWR | O_CLOEXEC);
  } else
    n = fcntl(vcfd, F_DUPFD_CLOEXEC, 3);
  if (n < 0)
    return -1;
  int h = dupfd(n);
  if (h >= 0) {
    close(n);
    n = h;
  }
  struct stat st;
  if (fstat(n, &st) || st.st_ino != vcino || st.st_dev != vcdev) {
    close(n);
    return -1;
  }
  return n;
}
// a strand as a process could not start because the host refused what it needs: the message names it (a sandbox
// that refuses a system call gives EPERM, which alone reads as a permission problem of the script's)
static void sysmsg(const char *what, int e) {
  snprintf(lastmsg, sizeof lastmsg, "%s: %s (a strand as a process needs it%s)", what, strerror(e),
           e == EPERM || e == ENOSYS || e == EACCES || e == ENOENT ? "; refused by a sandbox?" : "");
}
static int childstrand(Vp *v) { // v: not started, ours; becomes the record of a process
#if DSH_CHILD
  lua_State *L = v->PL;
  Buf b = {0};
  unsigned long long ign = atomic_load(&vp_cur->ignmask);
  bput(&b, &ign, sizeof ign);
  bput(&b, &v->untrusted, sizeof(int));
  {
    int mx = atomic_load(&strandset) ? atomic_load(&strandmax) : -1, cell = v->ccell - 1;
    unsigned tok = v->ctok;
    bput(&b, &mx, sizeof mx);
    bput(&b, &cell, sizeof cell);
    bput(&b, &tok, sizeof tok);
  } // the policy's limit, and its own cell in the session's count
  bstr(&b, policy ? policy : "", policy ? policylen : 0);
  bstr(&b, policypath ? policypath : "",
       policypath ? strlen(policypath) : 0); // the session's policy, not what the path holds now
  pthread_mutex_lock(&cmu);
  bput(&b, &ncs, sizeof ncs);
  for (int i = 0; i < ncs; i++)
    bstr(&b, cs[i].p, cs[i].n);
  pthread_mutex_unlock(&cmu);
  bstr(&b, v->code, v->codelen);
  needboot();
  bstr(&b, boot, bootlen);
  pthread_mutex_lock(&chmu);
  while (chpend)
    pthread_cond_wait(&chcv, &chmu);
  int nv = 0;
  for (int i = 0; i < nchk; i++)
    nv += chk[i].v != 0;
  bput(&b, &nv, sizeof nv);
  for (int i = 0; i < nchk; i++)
    if (chk[i].v) {
      bstr(&b, chk[i].k, strlen(chk[i].k));
      bstr(&b, chk[i].v, chk[i].n);
    }
  pthread_mutex_unlock(&chmu);
  int *keep = 0, nk = 0, ck = 0;
  DIR *dp = opendir("/proc/thread-self/fd");
  if (!dp) {
    int e = errno ? errno : EMFILE;
    free(b.p);
    sysmsg("/proc/thread-self/fd", e);
    return e;
  }
  {
    struct dirent *de;
    while ((de = readdir(dp))) {
      if (de->d_name[0] == '.')
        continue;
      int f = atoi(de->d_name), in = f < 3 || f == dirfd(dp);
      for (int i = 0; i < vp_cur->nint; i++)
        if (vp_cur->internal[i] == f && !coprocfd(v, f))
          in = 1;
      int fl = fcntl(f, F_GETFD);
      if (!in && fl >= 0 && (fl & FD_CLOEXEC) && f < FDBASE) {
        if (nk == ck) {
          ck = ck ? ck * 2 : 64;
          int *q = realloc(keep, ck * sizeof *q);
          if (!q) {
            free(keep);
            closedir(dp);
            free(b.p);
            return ENOMEM;
          }
          keep = q;
        }
        keep[nk++] = f;
      }
    }
    closedir(dp);
  }
  bput(&b, &v->coproc, sizeof v->coproc);
  bput(&b, &nk, sizeof nk);
  bput(&b, keep, nk * sizeof(int));
  bval(&b, L, v->pidx, 0);
  int ha = v->aidx != 0;
  bput(&b, &ha, sizeof ha);
  if (ha)
    bval(&b, L, v->aidx, 0);
  if (b.bad) {
    free(b.p);
    free(keep);
    xcross = 1;
    return EINVAL;
  }
  int in = bfile(&b);
  free(b.p);
  if (in < 0) {
    int e = errno;
    free(keep);
    sysmsg("memfd_create(2)", e);
    return e;
  }
  int out = -1;
  if (!v->bg) {
    Buf none = {0};
    out = bfile(&none);
    if (out < 0) {
      int e = errno;
      close(in);
      free(keep);
      sysmsg("memfd_create(2)", e);
      return e;
    }
  } // a job's result is its status: no file
  // the child is told which descriptor is its channel to us; there it proves we are its parent and running the
  // same binary, then receives the state and result files over it (worker mode is not reachable by arguments)
  int sp[2];
  if (socketpair(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0, sp)) {
    int e = errno;
    close(in);
    close(out);
    free(keep);
    sysmsg("socketpair(2)", e);
    return e;
  }
  char *av0[] = {"dsh", 0};
  char **av = margv && margv[0] ? margv : av0;
  char e1[PATH_MAX + 16], e2[PATH_MAX + 16], e3[64], e4[32], e6[32];
  int n = 0;
  while (environ[n])
    n++;
  char **ev = malloc((n + 8) * sizeof *ev);
  int z = 0;
  for (int i = 0; i < n; i++)
    if (strncmp(environ[i], "DSH_LIB=", 8) && strncmp(environ[i], "DSH_RLIM=", 9) &&
        strncmp(environ[i], "DSH_POLICY=", 11) && strncmp(environ[i], "DSH_UNTRUSTED=", 14) &&
        strncmp(environ[i], "DSH_STRAND=", 11) && strncmp(environ[i], "DSH_VPTAB=", 10) &&
        strncmp(environ[i], "DSH_VPCNT=", 10))
      ev[z++] = environ[i];
  snprintf(e1, sizeof e1, "DSH_LIB=%s", libdir_());
  ev[z++] = e1;
  if (policy) {
    snprintf(e2, sizeof e2, "DSH_POLICY=%s", policypath);
    ev[z++] = e2;
  }
  if (v->untrusted)
    ev[z++] = (char *)untenv(v->untrusted);
  {
    struct stat st;
    unsigned long long si = fstat(sp[1], &st) ? 0 : (unsigned long long)st.st_ino;
    snprintf(e3, sizeof e3, "DSH_STRAND=%d:%llu", sp[1], si);
  }
  ev[z++] = e3;
  int vtp = v->untrusted ? -1 : vtopen();
  if (vtp >= 0) {
    snprintf(e4, sizeof e4, "DSH_VPTAB=%d", vtp);
    ev[z++] = e4;
  }
  int vcp = vcopen();
  if (vcp >= 0) {
    snprintf(e6, sizeof e6, "DSH_VPCNT=%d", vcp);
    ev[z++] = e6;
  }
  char *e5 = 0;
  if (v->rlset) {
    char **t = calloc(1, sizeof *t);
    t = rladd(t, v);
    e5 = t[0];
    free(t);
    ev[z++] = e5;
  }
  ev[z] = 0; // the session's strand table: not to an untrusted job
  if (vcp < 0 && v->ccell) {
    free(ev);
    free(e5);
    close(in);
    close(out);
    close(sp[0]);
    close(sp[1]);
    if (vtp >= 0)
      close(vtp);
    if (vcp >= 0)
      close(vcp);
    free(keep);
    snprintf(lastmsg, sizeof lastmsg, "the session's strand count is not open here (R.limits.strands)");
    return EAGAIN;
  } // its cell would be counted nowhere
  if (!startreaper()) {
    free(ev);
    free(e5);
    close(in);
    close(out);
    close(sp[0]);
    close(sp[1]);
    if (vtp >= 0)
      close(vtp);
    if (vcp >= 0)
      close(vcp);
    free(keep);
    return EAGAIN;
  }
  sigset_t full, old, nos;
  sigfillset(&full);
  sigemptyset(&nos);
  volatile int er = 0;
  pthread_mutex_lock(&mu);
  v->kind = K_PROC;
  pthread_mutex_unlock(&mu);
  atomic_fetch_add(&starting, 1);
  pthread_sigmask(SIG_SETMASK, &full, &old);
  pid_t pid;
  VFORK(pid);
  if (!pid) {
    for (int k = 1; k < 64; k++)
      if (k != SIGKILL && k != SIGSTOP && k != 32 && k != 33) {
        struct sigaction a = {0};
        a.sa_handler = ign & BIT(k) ? SIG_IGN : SIG_DFL;
        sigaction(k, &a, 0);
      }
    if (v->pg)
      setpgid(0, 0);
    for (int i = 0; i < nk; i++)
      fcntl(keep[i], F_SETFD, 0);
    fcntl(sp[1], F_SETFD, 0);
    if (vtp >= 0)
      fcntl(vtp, F_SETFD, 0);
    if (vcp >= 0)
      fcntl(vcp, F_SETFD, 0);
    sigprocmask(SIG_SETMASK, &nos, 0);
    execve("/proc/self/exe", av, ev);
    er = errno;
    _exit(127);
  }
  int r = pid < 0 ? errno : er;
  pthread_sigmask(SIG_SETMASK, &old, 0);
  if (r)
    sysmsg(pid < 0 ? "fork" : "exec of /proc/self/exe", r);
  if (pid > 0 && v->ccell)
    cellown(v->ccell - 1, v->ctok, pid);
  close(sp[1]);
  if (vtp >= 0)
    close(vtp);
  if (vcp >= 0)
    close(vcp);
  free(keep);
  if (!r && v->pg) {
    setpgid(pid, pid);
    v->jctl = 1;
    atomic_store(&jobctl, 1);
  } // both sides: no race with a signal to the group
  if (!r) {
    int fds[2] = {in, out}, nf = out < 0 ? 1 : 2;
    char one = 1;
    struct iovec io = {&one, 1};
    union {
      char b[CMSG_SPACE(sizeof fds)];
      struct cmsghdr a;
    } cb;
    memset(&cb, 0, sizeof cb);
    struct msghdr mh = {.msg_iov = &io, .msg_iovlen = 1, .msg_control = cb.b, .msg_controllen = sizeof cb.b};
    struct cmsghdr *cm = CMSG_FIRSTHDR(&mh);
    cm->cmsg_level = SOL_SOCKET;
    cm->cmsg_type = SCM_RIGHTS;
    mh.msg_controllen = CMSG_SPACE(nf * sizeof(int));
    cm->cmsg_len = CMSG_LEN(nf * sizeof(int));
    memcpy(CMSG_DATA(cm), fds, nf * sizeof(int));
    ssize_t k;
    do
      k = sendmsg(sp[0], &mh, MSG_NOSIGNAL);
    while (k < 0 && errno == EINTR);
    if (k < 0) {
      r = errno;
      kill(pid, SIGKILL);
    }
  }
  {
    int kept = -1;
    if (!r && v->bg && vp_cur == mainvp && (kept = dupfd(sp[0])) >= 0) {
      pthread_mutex_lock(&mu);
      startprune(0);
      if (nstart == cstart) {
        int c = cstart ? 2 * cstart : 8, *q = realloc(startfds, c * sizeof *q);
        if (q) {
          startfds = q;
          cstart = c;
        }
      }
      if (nstart < cstart)
        startfds[nstart++] = kept;
      else
        close(kept);
      pthread_mutex_unlock(&mu);
    }
  }
  close(sp[0]);
  if (pid > 0 && r)
    waitpid(pid, 0, 0);
  free(ev);
  free(e5);
  close(in);
  if (r && out >= 0)
    close(out);
  pthread_mutex_lock(&mu);
  if (!r) {
    for (Vp *o = all, *nx; o; o = nx) {
      nx = o->next;
      if (o != v && o->id == pid) {
        if (o->waiters) {
          o->id = -1;
          vtunroute(o);
        } else
          reap_locked(o);
      }
    }
    vtunroute(v);
    v->id = pid;
    if (out >= 0) {
      v->rfd = out;
      addint(out);
    }
    free(v->code);
    v->code = 0;
    v->ready = 1;
    v->sigseen = atomic_load(&swin);
    v->PL = 0;
    int s;
    while ((s = takesig(v, ~0ull)))
      kill(v->pg ? -pid : pid, s); /* its own group: the whole group, as cancel1 */
    lastid = pid;
  }
  atomic_fetch_sub(&starting, 1);
  pthread_cond_broadcast(&rcv);
  pthread_mutex_unlock(&mu);
  return r;
#else
  (void)v;
  return EPERM;
#endif
}
static int refused(int e) {
  return DSH_CHILD && (e == EPERM || e == ENOSYS || e == EACCES);
}
static int bgthread; // DSH_BGTHREAD=1: jobs as threads, as before (for comparison)
// a strand as a process holds one slot until it ends, two for a stage (its command's too), as a thread would; the
// limit it checks against is the session's one shared count (spec/16 §1). The slots are in a cell of its own, taken
// here (a stage's reservation passes into it), so they go when its work ends: at its clean exit or when it is reaped,
// not when we exit; with no cell (a trusted session out of cells) they are in ours. Untrusted or under a policy, no
// cell (no page, or none free) refuses it. Its command's environment copy is charged in that process
static int countproc(Vp *v) {
  Vp *p = vp_cur;
  overlimit = 0;
  int k = 1 + v->rsv, took = p->rsv && p->counted;
  if (took) {
    p->rsv = 0;
    k--;
  }
  unsigned tok = 0;
  int cell = cellnew(&tok);
  if (cell < 0 && (v->untrusted || policy)) {
    if (took)
      p->rsv = 1;
    if (atomic_load(&vc) == &vclocal && vcerr)
      snprintf(
          lastmsg, sizeof lastmsg,
          "no shared strand count in this session (R.limits.strands): memfd_create(2): %s (a strand as a process needs it%s)",
          strerror(vcerr), refused(vcerr) ? "; refused by a sandbox?" : "");
    else
      snprintf(lastmsg, sizeof lastmsg, "%s",
               atomic_load(&vc) == &vclocal
                   ? "no shared strand count in this session for a strand as a process (R.limits.strands)"
                   : "the session's strand count has no cell left (4096 processes at once; R.limits.strands)");
    lasterr = EAGAIN;
    lastid = v->id;
    pthread_mutex_lock(&mu);
    reap_locked(v);
    pthread_mutex_unlock(&mu);
    return EAGAIN;
  }
  if (k && cntcell(cell >= 0 ? cell : vcme, cell >= 0 ? tok : vctok, k, v->untrusted)) {
    if (cell >= 0)
      cellfree(cell, tok);
    if (took)
      p->rsv = 1;
    overlimit = 1;
    lasterr = EAGAIN;
    lastid = v->id;
    pthread_mutex_lock(&mu);
    reap_locked(v);
    pthread_mutex_unlock(&mu);
    return EAGAIN;
  }
  if (took && cell >= 0)
    cellpass(cell, tok);
  v->counted = 1;
  v->ccell = cell + 1;
  v->ctok = tok;
  return 0;
}
// a strand as a process of its own: counted in this process (countproc), then started
static int procstrand(Vp *v) {
  if (v->rsvch) {
    acct_charge(v->acct, -v->rsvch);
    v->rsvch = 0;
  }
  int e = countproc(v);
  if (e)
    return e;
  if (recipeproc(v))
    v->pg = 1;
  e = childstrand(v);
  if (e) {
    pthread_mutex_lock(&mu);
    uncount(v);
    reap_locked(v);
    pthread_mutex_unlock(&mu);
  }
  lasterr = e;
  return e;
} // failed before it became K_PROC too: its slot and cell go back
// a job (also a process substitution or a coproc) is a process of its own: it outlives the shell, $! is its pid. It
// holds its slot in R.limits.strands until it is reaped, as any process strand (spec/16 §1)
// can a strand be a process here? Its channel is a socketpair and its state a memfd: a sandbox's seccomp filter may
// refuse either (EPERM, ENOSYS, EACCES), and without /proc it cannot start. Then jobs run as threads, as with
// DSH_BGTHREAD=1 (asked once)
static _Atomic int procst; // 0 not asked, 1 yes, 2 no
static int procok(void) {
  int s = atomic_load(&procst);
  if (s)
    return s == 1;
  int sp[2], ok = !access("/proc/thread-self/fd", F_OK) ||
                  errno != ENOENT; // no /proc: it lists our descriptors, and is how a process strand runs this binary
  if (socketpair(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0, sp))
    ok = !refused(errno);
  else {
    close(sp[0]);
    close(sp[1]);
  }
  if (ok) {
    int f = memfd_create("dsh-probe", MFD_CLOEXEC);
    if (f < 0)
      ok = !refused(errno);
    else
      close(f);
  }
  atomic_store(&procst, ok ? 1 : 2);
  return ok;
}
static int startstrand(Vp *v) {
  lastmsg[0] = 0;
  if (v->bg && DSH_CHILD && !bgthread && !v->hold && !v->helper && (atomic_load(&nounshare) || procok()))
    return procstrand(v);
  int rs = v->rsv;
  if (!atomic_load(&nounshare)) {
    v->again = 1;
    int e = launch(v);
    if (!e || !refused(e))
      return e;
    atomic_store(&nounshare, 1);
    v->again = 0;
  }
  v->rsv = rs;
  return procstrand(v);
}
static int l_nounshare(lua_State *L) {
  lua_pushboolean(L, atomic_load(&nounshare));
  return 1;
}
#if DSH_CHILD
static void startsigwake(void);
static void onreal(int, siginfo_t *, void *);
// worker mode: the channel must be a socket whose other end is our parent, running this same binary
// a sandbox's seccomp filter may refuse getsockopt (EPERM, ENOSYS): then the socket is the one whose inode the
// launcher named (DSH_STRAND=fd:inode) and the launcher is our parent process, the same check of its image below
static int sockblocked(void) {
  return errno == EPERM || errno == ENOSYS || errno == EACCES;
}
static int strandchan(int sk, unsigned long long ino, int *in, int *out) {
  struct ucred cr;
  socklen_t cl = sizeof cr;
  int ty = 0;
  socklen_t tl = sizeof ty;
  if (getsockopt(sk, SOL_SOCKET, SO_TYPE, &ty, &tl) == 0 && getsockopt(sk, SOL_SOCKET, SO_PEERCRED, &cr, &cl) == 0) {
    if (ty != SOCK_SEQPACKET || cr.uid != getuid())
      return 0;
  } else if (sockblocked()) {
    struct stat st;
    if (!ino || fstat(sk, &st) || !S_ISSOCK(st.st_mode) || (unsigned long long)st.st_ino != ino)
      return 0;
    cr.pid = getppid();
  } else
    return 0;
  // the launcher runs this same binary, or is ending (a job started just before its shell exited): its image is gone
  char a[PATH_MAX], b[PATH_MAX], pp[64];
  snprintf(pp, sizeof pp, "/proc/%d/exe", (int)cr.pid);
  ssize_t x = readlink("/proc/self/exe", a, sizeof a - 1), y = readlink(pp, b, sizeof b - 1);
  // an LSM may hide the parent's image (AppArmor under crun with no-new-privileges: EACCES): then the channel's peer
  // being our own parent stands alone
  int ye = y < 0 ? errno : 0;
  char sl[32];
  ssize_t sn = readlink("/proc/self", sl, sizeof sl - 1);
  if (sn > 0)
    sl[sn] = 0;
  int foreign =
      sn > 0 &&
      atoi(sl) !=
          getpid(); /* a /proc of another pid namespace: PIDs there are not ours, the image check cannot be made */
  if (!foreign && !(y < 0 && (ye == ENOENT || ye == ESRCH || ((ye == EACCES || ye == EPERM) && cr.pid == getppid()))) &&
      (x <= 0 || y != x || memcmp(a, b, x)))
    return 0;
  int fds[2];
  char one;
  struct iovec io = {&one, 1};
  union {
    char b[CMSG_SPACE(sizeof fds)];
    struct cmsghdr a;
  } cb;
  struct msghdr mh = {.msg_iov = &io, .msg_iovlen = 1, .msg_control = cb.b, .msg_controllen = sizeof cb.b};
  ssize_t k;
  do
    k = recvmsg(sk, &mh, MSG_CMSG_CLOEXEC);
  while (k < 0 && errno == EINTR);
  startchan = dupfd(sk);
  close(sk);
  struct cmsghdr *cm = k == 1 ? CMSG_FIRSTHDR(&mh) : 0;
  int nf = cm && cm->cmsg_len == CMSG_LEN(sizeof(int)) ? 1 : 2;
  fds[1] = -1;
  if (!cm || cm->cmsg_level != SOL_SOCKET || cm->cmsg_type != SCM_RIGHTS || cm->cmsg_len != CMSG_LEN(nf * sizeof(int)))
    return 0;
  memcpy(fds, CMSG_DATA(cm), nf * sizeof(int));
  for (int i = 0; i < nf; i++) {
    int h = dupfd(fds[i]);
    close(fds[i]);
    if (h < 0)
      return 0;
    fds[i] = h;
  } // up among our own descriptors, out of the script's range
  *in = fds[0];
  *out = fds[1];
  return 1;
}
static int strandmain(int in, int out, Vp *m) {
  size_t n;
  char *p = rfile(in, &n);
  close(in);
  if (!p)
    return 125;
  Rd r = {p, p + n, 0};
  unsigned long long ign = 0;
  const void *q = rget(&r, sizeof ign);
  if (q)
    memcpy(&ign, q, sizeof ign);
  atomic_store(&m->ignmask, ign);
  atomic_store(&m->trapmask, ign);
  {
    int ul = r_int(&r);
    if (ul > m->untrusted)
      m->untrusted = ul;
  }
  {
    int mx = r_int(&r), cell = r_int(&r);
    unsigned tok = (unsigned)r_int(&r);
    if (mx >= 0) {
      atomic_store(&strandmax, mx);
      atomic_store(&strandset, 1);
    }
    if (cell >= 0 && cell < VC_CELLS && atomic_load(&vc) != &vclocal) {
      vctok = tok;
      vcme = cell;
      cellown(vcme, vctok, getpid());
    }
  }
  if (out >= 0) {
    fcntl(out, F_SETFD, FD_CLOEXEC);
    addint(out);
  } /* kept to the end: not among what a tail drops, nor what the script sees */
  {
    size_t pl = rlen(&r);
    const char *pq = rget(&r, pl);
    size_t ql = rlen(&r);
    const char *qq = rget(&r, ql);
    if (pq && pl) {
      char *pc = malloc(pl + 1);
      memcpy(pc, pq, pl);
      pc[pl] = 0;
      policy = pc;
      policylen = pl;
    }
    if (qq && ql) {
      policypath = strndup(qq, ql);
    }
    sealpolicy();
  }
  if (policy || m->untrusted)
    runacct(m);
  int k = r_int(&r);
  if (k < 0)
    return 125;
  cs = calloc(k + 1, sizeof *cs);
  ccs = k + 1;
  for (int i = 0; i < k && !r.bad; i++) {
    size_t z = rlen(&r);
    const char *s = rget(&r, z);
    if (s)
      intern(s, z);
  }
  m->codelen = rlen(&r);
  q = rget(&r, m->codelen);
  if (!q)
    return 125;
  m->code = malloc(m->codelen);
  memcpy(m->code, q, m->codelen);
  {
    size_t bl = rlen(&r);
    const char *bq = rget(&r, bl);
    if (bq && bl) {
      char *c = malloc(bl);
      memcpy(c, bq, bl);
      boot = c;
      bootlen = bl;
    }
    int nc = r_int(&r);
    for (int i = 0; i < nc && !r.bad; i++) {
      size_t kl = rlen(&r);
      const char *kq = rget(&r, kl);
      size_t vl = rlen(&r);
      const char *vq = rget(&r, vl);
      if (!kq || !vq)
        break;
      if (nchk == cchk) {
        int c = cchk ? 2 * cchk : 32;
        void *cq = realloc(chk, c * sizeof *chk);
        if (!cq)
          continue;
        chk = cq;
        cchk = c;
      }
      char *kc = strndup(kq, kl), *vc = malloc(vl ? vl : 1);
      if (!kc || !vc) {
        free(kc);
        free(vc);
        continue;
      } /* (not kept: compiled again) */
      memcpy(vc, vq, vl);
      chk[nchk].k = kc;
      chk[nchk].v = vc;
      chk[nchk].n = vl;
      chk[nchk].p = 0;
      nchk++;
    }
  } // the parent's compiled runtime and libraries
  q = rget(&r, sizeof m->coproc);
  if (q)
    memcpy(&m->coproc, q, sizeof m->coproc);
  k = r_int(&r);
  for (int i = 0; i < k && !r.bad; i++) {
    int fd = r_int(&r);
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    if (coprocfd(m, fd))
      addint(fd);
  }
  lua_State *P = luaL_newstate();
  int mem = !P || !xsafe(0, 0, &r, P);
  m->PL = P;
  m->pidx = 1;
  if (!mem && r_int(&r)) {
    mem = !xsafe(0, 0, &r, P);
    m->aidx = 2;
  }
  free(p);
  if (mem) {
    dprintf(2, "strand: cannot create strand: %s\n", strerror(ENOMEM));
    return 125;
  }
  if (r.bad) {
    dprintf(2, "strand: bad state\n");
    return 125;
  }
  for (int s = 1; s < 32; s++)
    if (s != SIGKILL && s != SIGPIPE && s != SIGSEGV && s != SIGBUS && s != SIGFPE && s != SIGILL && s != SIGABRT &&
        !HARMLESS(s) && !(ign & BIT(s))) {
      struct sigaction a = {0};
      a.sa_sigaction = onreal;
      a.sa_flags = SA_SIGINFO;
      sigaction(s, &a, 0);
    }
  startsigwake();
  if (strand_main(m)) {
    char b[320];
    dprintf(2, "strand: cannot create strand: %s\n",
            m->err == ENOMEM && m->memhit ? acct_msg(b, sizeof b, &acct_run)
            : m->emsg[0]                  ? m->emsg
                                          : strerror(m->err));
    return 125;
  }
  fflush(stdout);
  if (m->rs && out >= 0) {
    Buf b = {0};
    bval(&b, m->rs, lua_gettop(m->rs), 0);
    size_t o = 0;
    while (o < b.n) {
      ssize_t w = write(out, b.p + o, b.n - o);
      if (w < 0 && errno == EINTR)
        continue;
      if (w <= 0)
        break;
      o += w;
    }
  }
  int sd = m->sigd, st = m->status;
  if (sd && sd < 32 && sd != SIGCHLD) { // what it started and still runs ends with it
    pthread_mutex_lock(&mu);
    for (Vp *w = all; w; w = w->next)
      if (w->parent == m->id && !w->bg && !w->done && !(w->told & BIT(sd)))
        cancel(w, sd); /* (one that had it already, with the group's, not twice) */
    // and this process, which stands for them where it was started (a timeout's command, a pipeline's stage), ends
    // after them: one that traps or ignores the signal keeps it running, as a thread strand's command stays in its
    // scope
    while (fgkids(m)) {
      struct timespec t;
      clock_gettime(CLOCK_REALTIME, &t);
      t.tv_nsec += 50000000;
      if (t.tv_nsec >= 1000000000) {
        t.tv_sec++;
        t.tv_nsec -= 1000000000;
      }
      pthread_cond_timedwait(&cv, &mu, &t);
    }
    pthread_mutex_unlock(&mu);
    vcexit();
    struct sigaction a = {0};
    sigaction(sd, &a, 0);
    sigset_t u;
    sigemptyset(&u);
    sigaddset(&u, sd);
    pthread_sigmask(SIG_UNBLOCK, &u, 0);
    struct rlimit c0 = {0, 0};
    setrlimit(RLIMIT_CORE, &c0);
    kill(getpid(), sd);
  }
  return st;
}
#endif
// a seccomp filter that refuses clone3 with EPERM (not ENOSYS: older container profiles) leaves glibc unable to
// create any thread, which pthread_create reports as EAGAIN: the message names the cause instead (probed with an
// invalid call, EINVAL where clone3 is allowed, so nothing is created)
static const char *clone3why(void) {
#ifdef SYS_clone3
  static _Atomic int k;
  if (!atomic_load(&k)) {
    int e = errno;
    long r = syscall(SYS_clone3, (void *)0, (size_t)0);
    atomic_store(&k, r < 0 && (errno == EPERM || errno == EACCES) ? 2 : 1);
    errno = e;
  }
  if (atomic_load(&k) == 2)
    return "clone3(2) is refused with EPERM by a sandbox's seccomp filter (it must fail with ENOSYS for glibc to fall back to clone), so no thread can be created";
#endif
  return 0;
}
// a launch that failed: nil and why. Past the untrusted limit the message names it
static int nolaunch(lua_State *L) {
  lua_pushnil(L);
  const char *c3 = lasterr == EAGAIN && !overlimit ? clone3why() : 0;
  if (c3)
    lua_pushfstring(L, "cannot create strand: %s", c3);
  else if (overlimit && lasterr == EAGAIN)
    lua_pushfstring(
        L,
        "cannot create strand: %s (the untrusted limit of %d live strands is reached; R.limits.strands in the policy)",
        strerror(lasterr), (int)atomic_load(&strandmax));
  else if (memfail && lasterr == ENOMEM) {
    char m[320];
    lua_pushfstring(L, "cannot create strand: %s", acct_msg(m, sizeof m, &acct_run));
  } else if (lastmsg[0])
    lua_pushfstring(L, "cannot create strand: %s", lastmsg);
  else
    lua_pushfstring(L, "cannot create strand: %s", strerror(lasterr));
  return 2;
}
// vp.unreserve() -> whether this strand held a reservation: its command runs here, in place, and the slot and the
// charge kept for it go. False when none was held (no stage, or its command was launched)
static int l_unreserve(lua_State *L) {
  Vp *c = vp_cur;
  int had = c->rsv || c->rsvch;
  unreserve(c);
  lua_pushboolean(L, had);
  return 1;
}
// the charge of a utility's copy of an environment of n strings (at i of L, or e): its list, twice, and the strings
static long long envcharge(lua_State *L, int i, char **e, int n) {
  long long ch = 2 * (long long)(n + 1) * sizeof(char *) + 2 * ACCT_OVH;
  for (int k = 0; k < n; k++) {
    size_t z = 0;
    if (e)
      z = strlen(e[k]);
    else {
      lua_rawgeti(L, i, k + 1);
      if (lua_type(L, -1) == LUA_TSTRING)
        lua_tolstring(L, -1, &z);
      lua_pop(L, 1);
    }
    ch += (long long)z + 1 + ACCT_OVH;
  }
  return ch;
}
// vp.strand(code, state, bg, args, hold, pg, reserve): bg "thread", a helper of the shell that is no job (a thread, its
// result returned); reserve, a pipeline stage: environ(state) -> the environment its command will get. The launch takes
// a strand slot for the command besides the stage's own, and charges the command's environment copy (environ is called
// only where there is an account), so that nothing the stage does after can fail its start for want of a strand: a
// failure after is the stage's outcome (spec/16 S6)
static int l_strand(lua_State *L) {
  size_t n;
  const char *s = luaL_checklstring(L, 1, &n);
  long long ch = 0;
  int want = !lua_isnoneornil(L, 7), rs = want && !atomic_load(&nounshare);
  if (rs && vp_cur->acct && lua_isfunction(L, 7)) {
    lua_pushvalue(L, 7);
    lua_pushvalue(L, 2);
    lua_call(L, 1, 1);
    if (lua_istable(L, -1)) {
      int k = (int)lua_rawlen(L, -1);
      ch = envcharge(L, lua_gettop(L), 0, k) + APPLET_START(0);
    }
    lua_pop(L, 1);
  }
  Vp *v = vnewbg(K_STRAND, lua_toboolean(L, 3));
  if (v) {
    v->code = nomemcode ? 0 : malloc(n ? n : 1);
    if (!v->code) {
      pthread_mutex_lock(&mu);
      reap_locked(v);
      pthread_mutex_unlock(&mu);
      v = 0;
    }
  }
  if (!v) {
    lua_pushnil(L);
    lua_pushfstring(L, "cannot create strand: %s", strerror(ENOMEM));
    return 2;
  } // no memory for its record or code: a failed launch
  if (lua_toboolean(L, 8))
    v->coproc = vp_cur->coproc;
  v->helper = lua_type(L, 3) == LUA_TSTRING && !strcmp(lua_tostring(L, 3), "thread");
  memcpy(v->code, s, n);
  v->codelen = n;
  v->PL = L;
  v->pidx = 2;
  v->aidx = lua_isnoneornil(L, 4) ? 0 : 4;
  v->hold = lua_toboolean(L, 5);
  v->pg = lua_toboolean(L, 6);
  n_strand++;
  if (ch && v->acct) {
    acct_hit = 0;
    if (!acct_charge(v->acct, ch)) {
      char m[320];
      acct_msg(m, sizeof m, acct_hit ? acct_hit : v->acct);
      pthread_mutex_lock(&mu);
      reap_locked(v);
      pthread_mutex_unlock(&mu);
      lua_pushnil(L);
      lua_pushfstring(L, "cannot create strand: %s", m);
      return 2;
    }
    v->rsvch = ch;
  }
  v->rsv = want; // under DSH_NOUNSHARE the slot is held in this count, the charge in the process
  xcross = 0;
  xmsg[0] = 0;
  if (startstrand(v)) {
    lua_pushnil(L);
    if (xcross && xmsg[0])
      lua_pushfstring(L, "cannot create strand: %s", xmsg);
    else if (xcross)
      lua_pushliteral(L, "cannot create strand: the shell state holds a value that cannot cross into a process");
    else
      return nolaunch(L);
    return 2;
  }
  lua_pushinteger(L, lastid);
  return 1;
}
static const Applet *aplt(const char *s) {
  static const Applet tb = {"toybox", toybox_run};
  if (toybox_opts(s))
    return &tb;
  for (const Applet *a = vp_applets; a->name; a++)
    if (!strcmp(a->name, s))
      return a;
  return 0;
}
static int l_isapplet(lua_State *L) {
  lua_pushboolean(L, !!aplt(ckstr(L, 1)));
  return 1;
}
// every applet name of this binary, toybox's then the rest (core/applets.c), each once: the applet registry check
// (lib/applets.lua)
static int l_applets(lua_State *L) {
  lua_newtable(L);
  int n = 0;
  const char *s;
  for (int i = 0; (s = toybox_name(i)); i++) {
    lua_pushstring(L, s);
    lua_rawseti(L, -2, ++n);
  }
  for (const Applet *a = vp_applets; a->name; a++)
    if (!toybox_opts(a->name)) {
      lua_pushstring(L, a->name);
      lua_rawseti(L, -2, ++n);
    }
  return 1;
}
static int l_utilproc(lua_State *L) {
  (void)L;
  utilproc = 1;
  return 0;
}
static int l_applet(lua_State *L) {
  if (!DSH_EMBED && !utilproc)
    return luaL_error(L, "built without embedded utilities");
  const Applet *a = aplt(ckstr(L, 1));
  if (!a)
    return 0;
  int ac = strlist(L, 2), n = strlist(L, 3);
  char **av = tolist(L, 2, ac), **e0 = av ? tolist(L, 3, n) : 0, **e = e0 ? malloc((n + 1) * sizeof(char *)) : 0;
  if (!e) {
    if (av)
      freelist(av);
    if (e0)
      freelist(e0);
    lua_pushnil(L);
    lua_pushfstring(L, "cannot create strand: %s", strerror(ENOMEM));
    return 2;
  } // no memory for its copies: a failed launch
  Vp *v = vnew(K_APPLET);
  if (!v) {
    freelist(av);
    freelist(e0);
    free(e);
    lua_pushnil(L);
    lua_pushfstring(L, "cannot create strand: %s", strerror(ENOMEM));
    return 2;
  }
  v->fn = a->fn;
  v->argv = av;
  v->argc = ac;
  {
    char nm[64];
    nm[0] = 0;
    for (int i = 0, o = 0; i < v->argc && o < (int)sizeof nm - 1; i++)
      o += snprintf(nm + o, sizeof nm - o, i ? " %s" : "%s", v->argv[i]);
    pthread_mutex_lock(&mu);
    memcpy(v->nm, nm, sizeof nm);
    v->hold = lua_toboolean(L, 4);
    if (lua_toboolean(L, 5) && vp_cur->parent) {
      vp_cur->image = v->id;
      memcpy(vp_cur->nm, nm, sizeof nm);
    } /* image: this strand's last command (exec) */
    pthread_mutex_unlock(&mu);
  }
  v->env0 = e0;
  v->env = e;
  memcpy(v->env, v->env0, (n + 1) * sizeof(char *));
  v->envx = v->env;
  n_applet++;
  // its copy of the environment is charged to the account (a large variable is copied for every utility)
  // a stage's first command takes over what the stage charged ahead for it, and is charged only the difference
  // and so is its start-up allowance (APPLET_START)
  if (v->acct) {
    long long ch = envcharge(L, 0, v->env0, n), need = ch + APPLET_START(v->argc),
              held = vp_cur->acct == v->acct ? vp_cur->rsvch : 0;
    acct_hit = 0;
    if (need > held && !acct_charge(v->acct, need - held)) {
      for (int i = 0; i < v->argc; i++)
        free(v->argv[i]);
      free(v->argv);
      freeenv(v->env0);
      free(v->envx);
      pthread_mutex_lock(&mu);
      if (vp_cur->image == v->id)
        vp_cur->image = 0;
      reap_locked(v);
      pthread_mutex_unlock(&mu);
      char m[320];
      lua_pushnil(L);
      lua_pushfstring(L, "cannot create strand: %s", acct_msg(m, sizeof m, acct_hit));
      return 2;
    }
    if (held) {
      if (need < held)
        acct_charge(v->acct, need - held);
      vp_cur->rsvch = 0;
    }
    v->envch = ch;
    v->prepaid = need - ch;
  }
  // strands are processes: no thread for it. The record goes at once, as launch() drops one that did not start
  if (atomic_load(&nounshare)) {
    for (int i = 0; i < v->argc; i++)
      free(v->argv[i]);
    free(v->argv);
    envdrop(v);
    if (v->envx != v->env0)
      free(v->envx);
    pthread_mutex_lock(&mu);
    if (vp_cur->image == v->id)
      vp_cur->image = 0;
    reap_locked(v);
    pthread_mutex_unlock(&mu);
    lasterr = EPERM;
    lua_pushnil(L);
    lua_pushfstring(L, "cannot create strand: %s", strerror(lasterr));
    return 2;
  }
  if (launch(v)) {
    if (refused(lasterr))
      atomic_store(&nounshare, 1);
    return nolaunch(L);
  }
  lua_pushinteger(L, lastid);
  return 1;
}
static int l_wait(lua_State *L) {
  int id = ckint(L, 1), nh = lua_toboolean(L, 2);
  int r = vwait(id, nh);
  if (r < 0) {
    lua_pushnil(L);
    lua_pushinteger(L, r);
    return 2;
  }
  lua_pushinteger(L, r);
  if (got) {
    lua_State *g = got;
    got = 0;
    xbad = 0;
    int ok = xsafe(g, 1, 0, L);
    lua_close(g);
    if (!ok)
      return luaL_error(L, "not enough memory for the strand's result");
  } else
    lua_pushnil(L);
  if (gotsig)
    lua_pushinteger(L, gotsig);
  else
    lua_pushnil(L);
  lua_pushboolean(L, gotsig && gotcore);
  return 4;
}
// Ctrl-C at a prompt: tell the strands and utilities this strand waits for; background ones keep running
static int l_cancelkids(lua_State *L) {
  int sig = ckint(L, 1);
  pthread_mutex_lock(&mu);
  for (Vp *w = all; w; w = w->next)
    if (w->parent == vp_cur->id && !w->bg && !w->done)
      cancel(w, sig);
  pthread_cond_broadcast(&cv);
  kickmon();
  pthread_mutex_unlock(&mu);
  return 0;
}
// scopes: membership is set at launch and kept through adoption. A scope lies in the one its opener launched into
static struct {
  int up, recipe;
} *scopes;
static int nscope = 1, cscope;
static int inscope(int s, int of) {
  while (s && s != of)
    s = scopes[s].up;
  return s != 0;
} // mu held
// A recipe has a private group for each process launched from its strands. When a
// leader exits, the subreaper inherits the remaining children. Keep their group
// until the reaper has taken the last status, even if the shell already waited.
typedef struct RecipeGroup {
  int scope;
  pid_t pg;
  struct RecipeGroup *next;
} RecipeGroup;
static RecipeGroup *adopted;
static int recipeproc(Vp *v) {
  if (!v->scope)
    return 0;
  pthread_mutex_lock(&mu);
  int r = scopes[v->scope].recipe;
  pthread_mutex_unlock(&mu);
  return r;
}
// A foreground recipe that reads the controlling terminal needs its group
// in front. The reaper blocks SIGTTOU and gives the terminal back on exit.
static int recipetty(Vp *v, int sig) {
  if (v->bg || !v->scope || !scopes[v->scope].recipe || sig != SIGTTIN || tcgetpgrp(ttyfd()) != getpgrp())
    return 0;
  if (tcsetpgrp(ttyfd(), v->id))
    return 0;
  kill(-v->id, SIGCONT);
  return 1;
}
static int groupchild(pid_t pg) {
  siginfo_t si;
  int r;
  do
    r = waitid(P_PGID, pg, &si, WEXITED | WNOHANG | WNOWAIT);
  while (r && errno == EINTR);
  return !r;
}
static void recipeadopt(Vp *v) { // mu held, immediately after waitpid
  if (v) {
    if (!scopes[v->scope].recipe)
      return;
    if (tcgetpgrp(ttyfd()) == v->id)
      tcsetpgrp(ttyfd(), getpgrp());
    if (!groupchild(v->id))
      return;
    RecipeGroup *g = malloc(sizeof *g);
    if (!g) {
      int st;
      kill(-v->id, SIGKILL);
      while (waitpid(-v->id, &st, 0) > 0 || errno == EINTR) {
      }
      return;
    }
    *g = (RecipeGroup){v->scope, v->id, adopted};
    adopted = g;
  } else
    for (RecipeGroup **p = &adopted; *p;) {
      RecipeGroup *g = *p;
      if (groupchild(g->pg))
        p = &g->next;
      else {
        *p = g->next;
        free(g);
      }
    }
}
static int
l_scope(lua_State *L) { // scope() -> id, former: children launched from now on belong to it; scope(id) sets it back
  if (!lua_isnoneornil(L, 1)) {
    int s = ckint(L, 1);
    pthread_mutex_lock(&mu);
    int valid = s >= 0 && s < nscope;
    pthread_mutex_unlock(&mu);
    if (!valid)
      return luaL_argerror(L, 1, "unknown scope");
    vp_cur->newscope = s;
    return 0;
  }
  int recipe = lua_toboolean(L, 2);
  if (recipe && prctl(PR_SET_CHILD_SUBREAPER, 1, 0, 0, 0))
    return luaL_error(L, "cannot adopt recipe jobs: %s", strerror(errno));
  if (recipe && isatty(0) && !startreaper())
    return luaL_error(L, "cannot start recipe reaper");
  pthread_mutex_lock(&mu);
  if (nscope >= cscope) {
    int cap = cscope ? cscope * 2 : 64;
    void *p = realloc(scopes, cap * sizeof *scopes);
    if (!p) {
      pthread_mutex_unlock(&mu);
      return luaL_error(L, "cannot create scope: %s", strerror(ENOMEM));
    }
    scopes = p;
    cscope = cap;
  }
  int s = nscope++;
  scopes[s].up = vp_cur->newscope;
  scopes[s].recipe = recipe || (scopes[s].up && scopes[scopes[s].up].recipe);
  pthread_mutex_unlock(&mu);
  lua_pushinteger(L, s);
  lua_pushinteger(L, vp_cur->newscope);
  vp_cur->newscope = s;
  return 2;
}
// the processes descended from the nr pids of r (not those): /proc read once, each one's parent from its stat
static int descend(const pid_t *r, int nr, pid_t **out) {
  *out = 0;
  DIR *d = opendir("/proc");
  if (!d)
    return 0;
  pid_t *pp = 0, *pa = 0;
  int np = 0, cp = 0;
  struct dirent *de;
  while ((de = readdir(d))) {
    if (de->d_name[0] < '1' || de->d_name[0] > '9')
      continue;
    char fn[sizeof de->d_name + 12], b[512];
    snprintf(fn, sizeof fn, "/proc/%s/stat", de->d_name);
    int fd = open(fn, O_RDONLY | O_CLOEXEC);
    if (fd < 0)
      continue;
    ssize_t k = read(fd, b, sizeof b - 1);
    close(fd);
    if (k <= 0)
      continue;
    b[k] = 0;
    char *c = strrchr(b, ')');
    int ppid;
    char st;
    if (!c || sscanf(c + 1, " %c %d", &st, &ppid) != 2)
      continue;
    if (np == cp) {
      cp = cp ? 2 * cp : 256;
      pid_t *q1 = realloc(pp, cp * sizeof *q1);
      if (!q1)
        break;
      pp = q1;
      pid_t *q2 = realloc(pa, cp * sizeof *q2);
      if (!q2)
        break;
      pa = q2;
    }
    pp[np] = atoi(de->d_name);
    pa[np] = ppid;
    np++;
  }
  closedir(d);
  pid_t *o = malloc((np + nr + 1) * sizeof *o);
  int no = 0;
  if (!o) {
    free(pp);
    free(pa);
    return 0;
  }
  for (int i = 0; i < nr; i++)
    o[no++] = r[i];
  for (int h = 0; h < no; h++)
    for (int i = 0; i < np; i++)
      if (pa[i] == o[h] && pp[i] > 0) {
        int dup = 0;
        for (int j = 0; j < no; j++)
          if (o[j] == pp[i]) {
            dup = 1;
            break;
          }
        if (!dup)
          o[no++] = pp[i];
      }
  free(pp);
  free(pa);
  memmove(o, o + nr, (no - nr) * sizeof *o);
  *out = o;
  return no - nr;
}
// A bundled timeout signals the tree by pid. Mark its INT to another copy
// of this binary so that sigwake includes the child's in-process commands.
// The sender need not lead the process group. Other programs get kill(2).
#define SCOPE_INT 0x44534802
// scopesig(): a process of this binary (a process strand) has a scope's signal marked as the group's: it acts on it as
// a process of a group would (bash waiting for its command goes only if the command went), and does not pass it on to
// its own children, which have it already (timeout without --foreground signals the whole tree once)
static int scopesig(pid_t pid, int sig) {
  char path[64];
  struct stat a, b;
  snprintf(path, sizeof path, "/proc/%d/exe", pid);
  if (stat(path, &a) || stat("/proc/self/exe", &b) || a.st_dev != b.st_dev || a.st_ino != b.st_ino)
    return 0;
  return sigqueue(pid, sig, (union sigval){.sival_int = SCOPE_INT}) == 0;
}
// scopekill(scope, sig, tree, waiter): tree, the processes those of the scope started have it too, as a process group
// would (timeout)
static int l_scopekill(lua_State *L) {
  int s = ckint(L, 1), sig = ckint(L, 2), n = 0, tree = lua_toboolean(L, 3);
  pid_t *r = 0, *ds = 0;
  int nr = 0, nd = 0;
  int waiter = optint(L, 4, 0);
  Vp *command = 0;
  if (tree && sig) {
    pthread_mutex_lock(&mu);
    int c = 0;
    for (Vp *w = all; w; w = w->next)
      c++;
    r = malloc((c + 1) * sizeof *r);
    if (r)
      for (Vp *w = all; w; w = w->next)
        if (!w->done && !w->daemon && w->kind == K_PROC && w->ready && w->id > 0 && inscope(w->scope, s))
          r[nr++] = w->id;
    pthread_mutex_unlock(&mu);
    if (nr)
      nd = descend(r, nr, &ds);
  } // read before any of them ends: their children are then another's
  pthread_mutex_lock(&mu);
  // An adopted child can leave its group with setsid or setpgid without
  // producing a wait status. Drop empty groups before counting or signalling.
  if (adopted)
    recipeadopt(0);
  // Leave the worker to collect the external process or bundled shell's
  // status, but still stop a worker that hasn't launched its command yet.
  if (waiter)
    for (Vp *w = all; w; w = w->next)
      if (w->parent == waiter && (w->kind == K_PROC || w->kind == K_STRAND) && !w->bg && inscope(w->scope, s)) {
        command = w;
        break;
      }
  if (waiter && !tree) { // --foreground: signal only the command or its launching worker
    Vp *v = command ? command : find(waiter);
    if (v && !v->done && inscope(v->scope, s)) {
      n++;
      if (sig)
        cancel(v, sig);
    }
  } else {
    for (RecipeGroup *g = adopted; g; g = g->next)
      if (inscope(g->scope, s)) {
        n++;
        if (sig)
          kill(-g->pg, sig);
      }
    for (Vp *w = all; w; w = w->next)
      if (!w->done && !w->daemon && inscope(w->scope, s)) {
        n++;
        if (command && w->id == waiter)
          continue;
        if (tree && sig && sig != SIGKILL && w->kind == K_PROC && w->ready && !w->jctl && scopesig(w->id, sig)) {
          w->told |= BIT(sig);
          continue;
        }
        if (sig && !(w->kind != K_PROC && nextsig(w, BIT(sig))))
          cancel1(w, sig); /* every member is met here: once */
      }
  }
  pthread_cond_broadcast(&cv);
  kickmon();
  pthread_mutex_unlock(&mu);
  for (int i = 0; i < nd; i++)
    if (sig == SIGKILL || !scopesig(ds[i], sig))
      kill(ds[i], sig);
  free(ds);
  free(r);
  lua_pushinteger(L, n);
  return 1;
}
static int l_scopelive(lua_State *L) {
  int s = ckint(L, 1), n = 0;
  pthread_mutex_lock(&mu);
  for (Vp *w = all; w; w = w->next)
    if (!w->done && !w->bg && inscope(w->scope, s))
      n++;
  pthread_mutex_unlock(&mu);
  lua_pushinteger(L, n);
  return 1;
}
// how many foreground children still run
// procs() -> {{pid, ppid, kind, name}...}: the live strands, utilities and processes as ps shows them. A strand or
// utility is its thread id (the main strand's is the process id), a process its pid; ppid is the parent's, as shown
static int psid(Vp *v) {
  return v->kind == K_PROC || v->parent ? v->id : getpid();
} // a strand or utility by its virtual pid; the first strand is the process
static int psrow(Vp *v, PsRow *r) {
  if (v->done || !v->ready || (v->kind != K_PROC && !v->tid && v->parent))
    return 0; // mu held
  if (v->kind == K_APPLET && v->parent) {
    Vp *p = find(v->parent);
    if (p && p->image == v->id && !p->done)
      return 0;
  } /* shown by the strand it is the image of */
  Vp *p = v->parent ? find(v->parent) : 0;
  r->id = psid(v);
  r->pp = p ? psid(p) : v->parent ? getpid() : getppid();
  r->kind = v->kind;
  memcpy(r->nm, v->nm, sizeof r->nm);
  return 1;
}
static int l_procs(lua_State *L) {
  int n = 0, cap = 64;
  PsRow *r = malloc(cap * sizeof *r);
  int *own = calloc(cap, sizeof *own);
  if (!r || !own) {
    free(r);
    free(own);
    return luaL_error(L, "out of memory");
  }
  pthread_mutex_lock(
      &mu); // copied under the lock; Lua values are made after it (an allocation error must not leave mu held)
  for (Vp *v = all; v; v = v->next) {
    if (n == cap) {
      PsRow *q = realloc(r, 2 * cap * sizeof *r);
      int *o = realloc(own, 2 * cap * sizeof *o);
      if (q)
        r = q;
      if (o)
        own = o;
      if (!q || !o)
        break;
      cap *= 2;
    }
    if (psrow(v, &r[n])) {
      own[n] = 0;
      n++;
    }
  }
  pthread_mutex_unlock(&mu);
  n = vtrows(&r, &own, n, &cap);
  lua_createtable(L, n, 0);
  for (int i = 0; i < n; i++) {
    lua_createtable(L, 5, 0);
    lua_pushinteger(L, r[i].id);
    lua_rawseti(L, -2, 1);
    lua_pushinteger(L, r[i].pp);
    lua_rawseti(L, -2, 2);
    lua_pushstring(L, r[i].kind == K_PROC ? "proc" : r[i].kind == K_APPLET ? "applet" : "strand");
    lua_rawseti(L, -2, 3);
    r[i].nm[63] = 0;
    lua_pushstring(L, r[i].nm);
    lua_rawseti(L, -2, 4);
    if (own[i]) {
      lua_pushinteger(L, own[i]);
      lua_rawseti(L, -2, 5);
    }
    lua_rawseti(L, -2, i + 1);
  } // 5: the member process it runs in, for another one's
  free(r);
  free(own);
  return 1;
}
static int l_go(lua_State *L) {
  letgo(ckint(L, 1));
  return 0;
}
static int l_setname(lua_State *L) {
  const char *n = ckstr(L, 1);
  int id = optint(L, 2, 0);
  pthread_mutex_lock(&mu);
  Vp *v = id ? mine(id) : vp_cur;
  if (v)
    snprintf(v->nm, sizeof v->nm, "%s", n);
  pthread_mutex_unlock(&mu);
  return 0;
} // vp.setname(name [, id of a child])
static int l_kids(lua_State *L) {
  int n = 0;
  pthread_mutex_lock(&mu);
  for (Vp *w = all; w; w = w->next)
    if (w->parent == vp_cur->id && !w->bg && !w->done)
      n++;
  pthread_mutex_unlock(&mu);
  lua_pushinteger(L, n);
  return 1;
}
static int l_daemon(lua_State *L) {
  pthread_mutex_lock(&mu);
  Vp *w = mine(ckint(L, 1));
  if (w)
    w->daemon = 1;
  pthread_mutex_unlock(&mu);
  return 0;
}
// wait until no background strand runs, whoever started it; false when a signal came
static int l_drain(lua_State *L) {
  int live = 1;
  pthread_mutex_lock(&mu);
  while (!atomic_load(&vp_cur->pend)) {
    live = 0;
    for (Vp *w = all; w; w = w->next)
      if (w != vp_cur && w->kind != K_PROC && w->bg && !w->daemon && !w->done)
        live = 1;
    if (!live)
      break;
    condwait();
  }
  pthread_mutex_unlock(&mu);
  lua_pushboolean(L, !live);
  return 1;
}
// a region where signals other than KILL wait: cleanup that must finish. Returns the former depth
static int l_mask(lua_State *L) {
  lua_pushinteger(L, vp_cur->mask);
  vp_cur->mask = ckint(L, 1);
  return 1;
}
static int l_died(lua_State *L) {
  vp_cur->sigd = ckint(L, 1);
  return 0;
}
// posix_spawn cannot make a child ignore a signal, nor set its limits; tty>=0: the child's group gets that terminal
static int vspawn(pid_t *pid, const char *path, char **av, char **ev, unsigned long long ign, int pg, int tty,
                  const Vp *lim) {
  sigset_t all, old, none;
  sigfillset(&all);
  sigemptyset(&none);
  volatile int e = 0;
  pthread_sigmask(SIG_SETMASK, &all, &old);
  pid_t p;
  VFORK(p);
  if (!p) {
    for (int k = 1; k < 64; k++)
      if (k != SIGKILL && k != SIGSTOP && k != 32 && k != 33) {
        struct sigaction a = {0};
        a.sa_handler = ign & BIT(k) ? SIG_IGN : SIG_DFL;
        sigaction(k, &a, 0);
      }
    if (pg)
      setpgid(0, 0);
    if (tty >= 0)
      tcsetpgrp(tty, getpid());
    applyrl(lim);
    sigprocmask(SIG_SETMASK, &none, 0);
    execve(path, av, ev);
    e = errno;
    _exit(127);
  }
  int r = p < 0 ? errno : e;
  pthread_sigmask(SIG_SETMASK, &old, 0);
  if (p > 0 && r)
    waitpid(p, 0, 0);
  *pid = p;
  return r;
}
static void termfg(pid_t g) {
  sigset_t b, o;
  sigemptyset(&b);
  sigaddset(&b, SIGTTOU);
  pthread_sigmask(SIG_BLOCK, &b, &o);
  tcsetpgrp(vp_cur->jctl - 1, g ? g : getpgrp());
  pthread_sigmask(SIG_SETMASK, &o, 0);
}
// jobctl(): this strand has the terminal and starts foreground commands in groups of their own
static int l_jobctl(lua_State *L) {
  if (vp_cur->jctl) {
    lua_pushboolean(L, 1);
    return 1;
  }
  int fd = open("/dev/tty", O_RDWR | O_CLOEXEC);
  if (fd >= 0)
    fd = hi(fd);
  int k = fd >= 0 && tcgetpgrp(fd) == getpgrp();
  if (k) {
    // A terminal multiplexer can start the shell with SIGTTIN ignored. Its jobs need the default for terminal reads.
    atomic_fetch_and(&vp_cur->ignmask, ~BIT(SIGTTIN));
    vp_cur->jctl = fd + 1;
    atomic_store(&jobctl, 1);
  } else if (fd >= 0) {
    delint(fd);
    close(fd);
  }
  lua_pushboolean(L, k);
  return 1;
}
// termfg(): the terminal is ours again; termfg(id): it is that process's, with the modes it stopped with. 2nd result of
// termfg(): it is stopped
static int l_termfg(lua_State *L) {
  if (!vp_cur->jctl)
    return 0;
  int id = optint(L, 1, 0), tf = vp_cur->jctl - 1;
  struct termios t;
  pthread_mutex_lock(&mu);
  Vp *v = id ? mine(id) : 0;
  int give = lua_toboolean(L, 2);
  if (!v || !v->jctl || v->done) {
    pthread_mutex_unlock(&mu);
    if (!give)
      termfg(0);
    return 0;
  }
  // Once the shell takes the terminal back, this job is outside foreground cancellation, including after bg.
  v->bg = !give;
  if (give) {
    if (v->tio)
      tcsetattr(tf, TCSADRAIN, v->tio);
    termfg(v->id);
    kill(-v->id, SIGCONT);
    v->stopped = 0;
  } // (its modes while the terminal is still ours: a background group that sets them is stopped by SIGTTOU)
  else {
    if (!tcgetattr(tf, &t)) {
      if (!v->tio)
        v->tio = malloc(sizeof t);
      if (v->tio)
        *v->tio = t;
    }
    termfg(0);
  }
  pthread_mutex_unlock(&mu);
  lua_pushboolean(L, 1);
  return 1;
}
// untrusted([true | level]) -> Boolean, level. The level only rises: 1 for untrusted, 3 for dsh in a state of its own
// (spec/10-dsh.md) level 3: the state the trusted runtime runs in is charged to the run account from now on, before the
// script's source is read and compiled there (tokens, syntax tree, generated Lua: spec/16 §1, §6.7), and may be refused
// past it. A strand's state has it already (getstate); the shell's main state starts without one: only that one is
// taken on here (a state being made for a strand, whose policy says level 3, is taken on by getstate)
static AcctL *main3; // the main state, taken on at level 3
static void acct3(lua_State *L) {
  AcctL *s = L && mainvp && mainvp->L ? acct_lof(L) : 0;
  if (s && s == acct_lof(mainvp->L) && !s->a && vp_cur && vp_cur->acct) {
    acct_lattach(s, vp_cur->acct, 1);
    s->force = 0;
    main3 = s;
  }
}
// the main state at level 3 was refused memory outside a bridge (reading or compiling the script, the runtime's own
// work): the run ends. What is left (the report, the exit) is charged but never refused. Into m: the message, as the
// bridge words it (mod_usand.c pushtmem); 0: not that
static int memout(char *m, size_t n) {
  if (!main3 || !acct_hit)
    return 0;
  main3->force = 1;
  char a[320];
  const char *t = acct_msg(a, sizeof a, acct_hit);
  acct_hit = 0;
  if (!strncmp(t, "out of memory: ", 15))
    t += 15;
  snprintf(m, n, "not enough memory on the runtime's side of the script: %s", t);
  return 1;
}
// acct3(): the runtime calls it once it knows the script is dialectsh script at level 3, before reading the source
// (R.main, in a protected call); another dialect at --untrusted=3 runs at level 2, its state not taken on
static int l_acct3(lua_State *L) {
  if (vp_cur && vp_cur->untrusted == 3)
    acct3(L);
  return 0;
}
static int l_memout(lua_State *L) {
  char m[400];
  if (!memout(m, sizeof m))
    return 0;
  lua_pushstring(L, m);
  return 1;
}
static int l_untrusted(lua_State *L) {
  int l = lua_isinteger(L, 1) ? (lua_tointeger(L, 1) >= 3 ? 3 : 1) : lua_toboolean(L, 1);
  if (l > vp_cur->untrusted)
    vp_cur->untrusted = l;
  if (vp_cur->untrusted)
    runacct(vp_cur);
  lua_pushboolean(L, vp_cur->untrusted);
  lua_pushinteger(L, vp_cur->untrusted);
  return 2;
}
static int l_stopped(lua_State *L) {
  int id = ckint(L, 1);
  pthread_mutex_lock(&mu);
  Vp *v = mine(id);
  int s = v && !v->done && v->stopped ? (v->stopsig ? v->stopsig : SIGTSTP) : 0;
  lua_Integer seq = s ? v->stopseq : 0;
  pthread_mutex_unlock(&mu);
  if (!s) {
    lua_pushboolean(L, 0);
    return 1;
  }
  lua_pushinteger(L, s);
  lua_pushinteger(L, seq);
  return 2;
}
// what a child under a policy or untrusted code never gets from the script: what changes the code a nested dialectsh
// or the dynamic loader loads (loadsenv). The start-only names are what a nested dialectsh takes from its start
// environment as the runtime's own (CA, proxy, temporary files: spec/16 §5.1) and what steers glibc, Lua, curl or a
// foreign shell; also every SSL_CERT_*, every *_PROXY in any case and BASH_FUNC_*. A child gets each with the value
// our process started with, whether the script changed it or unset it (startfix). The proxy and CA names of common
// foreign programs (Go, git, Python requests, pip, Node, the AWS tools, SOCKS clients) are among them: hygiene for
// what the policy lets run, defence in depth beside the egress policy (spec/16 §5.1)
static const char *const startonly[] = {"TMPDIR",
                                        "CURL_CA_BUNDLE",
                                        "TZDIR",
                                        "GLIBC_TUNABLES",
                                        "LOCPATH",
                                        "NLSPATH",
                                        "HOSTALIASES",
                                        "RES_OPTIONS",
                                        "MALLOC_TRACE",
                                        "GETCONF_DIR",
                                        "LUA_PATH",
                                        "LUA_PATH_5_4",
                                        "LUA_CPATH",
                                        "LUA_CPATH_5_4",
                                        "LUA_INIT",
                                        "LUA_INIT_5_4",
                                        "BASH_ENV",
                                        "ENV",
                                        "SHELLOPTS",
                                        "BASHOPTS",
                                        "GOPROXY",
                                        "GONOPROXY",
                                        "GIT_PROXY_COMMAND",
                                        "SOCKS_SERVER",
                                        "SOCKS5_SERVER",
                                        "REQUESTS_CA_BUNDLE",
                                        "NODE_EXTRA_CA_CERTS",
                                        "GIT_SSL_CAINFO",
                                        "GIT_SSL_CAPATH",
                                        "GIT_SSL_NO_VERIFY",
                                        "PIP_CERT",
                                        "AWS_CA_BUNDLE",
                                        0};
// the policy's own start-only names (R.env.startonly): exact names, or prefixes ending in *. Set once, by the first
// state that loads the policy, before any script runs; read only after that
static char **polstart;
static pthread_mutex_t polstartmu = PTHREAD_MUTEX_INITIALIZER;
// memlimit([n]) -> n, used: the run account's limit in bytes (R.limits.memory; acct.h) and what it holds now. The
// limit is set once, by the first state that loads the policy, before any script runs
static atomic_int memchild_; // a child applet that took DSH_MEMLIM: the limit only ever goes down in it
static atomic_int
    memset_; // the limit is fixed once: by the first state that loads the policy, or by DSH_MEMLIM at a child start
static int l_memlimit(lua_State *L) {
  atomic_int *setp = &memset_;
  if (!lua_isnoneornil(L, 1)) {
    lua_Integer n = luaL_checkinteger(L, 1);
    luaL_argcheck(L, n >= 0, 1, "out of range");
    if (atomic_load(&memchild_)) {
      long long c = atomic_load(&acct_run.lim);
      if ((long long)n < c)
        atomic_store(&acct_run.lim, (long long)n);
    } else {
      int z = 0;
      if (atomic_compare_exchange_strong(setp, &z, 1))
        atomic_store(&acct_run.lim, (long long)n);
    }
  }
  lua_pushinteger(L, (lua_Integer)atomic_load(&acct_run.lim));
  lua_pushinteger(L, (lua_Integer)atomic_load(&acct_run.used));
  return 2;
}
// memforce(on) -> before: while on, what this state takes is charged but never refused (a policy hook runs so)
static int l_memforce(lua_State *L) {
  AcctL *s = acct_lof(L);
  int o = s ? s->force : 0;
  if (s && s->a)
    s->force = lua_toboolean(L, 1);
  lua_pushboolean(L, o);
  return 1;
}
// memwhy() -> text | nil: when the run account refused memory on this thread since the last call, what the limit is
// (for a "not enough memory" that would not say it); the text is made without the limit
static int l_memwhy(lua_State *L) {
  if (!acct_hit)
    return 0;
  char m[320];
  acct_msg(m, sizeof m, acct_hit);
  acct_hit = 0;
  AcctL *s = acct_lof(L);
  int f = s ? s->force : 0;
  if (s)
    s->force = 1;
  lua_pushstring(L, m);
  if (s)
    s->force = f;
  return 1;
}
// membudget([n]) -> token | nil, message: bytes a Lua builder holds (table chunks, a join's build side, a collect, a
// Table copied in from a strand), charged to the run account (acct.h) where nothing else charges them: in a state no
// account holds (acct_lof(L)->a NULL: the level-2 main state) on a strand that has one (vp_acct()). In a state charged
// as a whole (a strand's, level 3's shell state while the script runs) or in trusted code it charges nothing. n: the
// token starts holding n bytes. t:add(n) -> true | nil, the account's message: a refusal collects garbage and tries
// once more (a dead token gives back what it held); n < 0 gives back part. t:held() -> bytes; t:release(); __close and
// __gc release. memheld() -> what this state's tokens hold: a state that holds some is not pooled (__reset)
typedef struct {
  Acct *a;
  long long held;
} Mbud;
#define MBMAX (1LL << 52)
static Mbud *mbtok(lua_State *L) {
  return luaL_checkudata(L, 1, "dsh.membudget");
}
static void mbgive(lua_State *L, Mbud *t, long long n) {
  if (n <= 0)
    return;
  acct_charge(t->a, -n);
  t->held -= n;
  AcctL *s = acct_lof(L);
  if (s)
    s->budget -= n;
}
// charge n >= 0 to token t of state L: 0 when refused (acct_hit says by which account; nothing charged)
static int mbcharge(lua_State *L, Mbud *t, long long n) {
  // charged only where the state is not: a state an account takes on later (level 3) is charged nothing more here
  AcctL *s = acct_lof(L);
  Acct *a = s && !s->a ? vp_acct() : 0;
  if (!t->held)
    t->a = a;
  else if (a != t->a)
    a = 0;
  if (!n || !a)
    return 1;
  acct_hit = 0;
  int ok = n <= MBMAX && acct_charge(a, n);
  if (!ok && n <= MBMAX) {
    lua_gc(L, LUA_GCCOLLECT, 0);
    acct_hit = 0;
    ok = acct_charge(a, n);
  }
  if (!ok) {
    if (!acct_hit)
      acct_hit = a;
    return 0;
  }
  t->held += n;
  s->budget += n;
  return 1;
}
static int mbfail(lua_State *L) {
  char m[320];
  acct_msg(m, sizeof m, acct_hit);
  acct_hit = 0;
  luaL_pushfail(L);
  lua_pushstring(L, m);
  return 2;
}
static int mb_release(lua_State *L) {
  Mbud *t = mbtok(L);
  mbgive(L, t, t->held);
  return 0;
}
static int mb_held(lua_State *L) {
  lua_pushinteger(L, (lua_Integer)mbtok(L)->held);
  return 1;
}
static int mb_add(lua_State *L) {
  Mbud *t = mbtok(L);
  lua_Integer n = luaL_checkinteger(L, 2);
  if (n < 0) {
    if (n < -t->held)
      return luaL_error(L, "membudget: add(%I) gives back more than the token holds (%I)", n, (lua_Integer)t->held);
    mbgive(L, t, -n);
  } else if (!mbcharge(L, t, n))
    return mbfail(L);
  lua_pushboolean(L, 1);
  return 1;
}
// C callers (a copier rebuilding a Table in the receiving state): pushes a token holding n bytes and returns 1;
// refused, 0 with a token holding nothing pushed and acct_hit set (acct_msg). It may run a full collection of L
int vp_membudget(lua_State *L, long long n) {
  Mbud *t = lua_newuserdatauv(L, sizeof *t, 0);
  t->a = 0;
  t->held = 0;
  if (luaL_newmetatable(L, "dsh.membudget")) {
    static const luaL_Reg m[] = {{"add", mb_add}, {"held", mb_held}, {"release", mb_release}, {0, 0}};
    luaL_newlib(L, m);
    lua_setfield(L, -2, "__index");
    lua_pushcfunction(L, mb_release);
    lua_setfield(L, -2, "__gc");
    lua_pushcfunction(L, mb_release);
    lua_setfield(L, -2, "__close");
  }
  lua_setmetatable(L, -2);
  return n <= 0 || mbcharge(L, t, n);
}
static int l_membudget(lua_State *L) {
  lua_Integer n = luaL_optinteger(L, 1, 0);
  if (n < 0)
    return luaL_error(L, "membudget(%I): a number of bytes, 0 or more", n);
  return vp_membudget(L, n) ? 1 : mbfail(L);
}
static int l_memheld(lua_State *L) {
  AcctL *s = acct_lof(L);
  lua_pushinteger(L, s ? (lua_Integer)s->budget : 0);
  return 1;
}
// strandlimit([n]) -> n: the live strands an untrusted session may have (R.limits.strands). Set once, by the first
// state that loads the policy, before any script runs
// strandcount() -> live strands of the session (the shared total when there is one), this process's own cell (or
// nil), whether the count is shared: what a policy hook sees, for tests
static int l_strandcount(lua_State *L) {
  VcTab *c = atomic_load(&vc);
  lua_pushinteger(L, atomic_load(&c->total));
  if (vcme >= 0)
    lua_pushinteger(L, (unsigned)atomic_load(&c->cell[vcme]));
  else
    lua_pushnil(L);
  lua_pushboolean(L, c != &vclocal);
  return 3;
}
static int l_strandlimit(lua_State *L) {
  if (!lua_isnoneornil(L, 1)) {
    lua_Integer n = luaL_checkinteger(L, 1);
    luaL_argcheck(L, n >= 1 && n <= INT_MAX, 1, "out of range");
    int z = 0;
    if (atomic_compare_exchange_strong(&strandset, &z, 1))
      atomic_store(&strandmax, (int)n);
  }
  lua_pushinteger(L, atomic_load(&strandmax));
  return 1;
}
static int l_startonly(lua_State *L) {
  luaL_checktype(L, 1, LUA_TTABLE);
  int n = (int)luaL_len(L, 1);
  if (n < 0)
    n = 0; // the list is made before the lock: no Lua call raises while it is held
  char **a = calloc(n + 1, sizeof *a);
  for (int i = 0; a && i < n; i++) {
    lua_rawgeti(L, 1, i + 1);
    const char *s = lua_tostring(L, -1);
    a[i] = strdup(s ? s : "");
    lua_pop(L, 1);
  }
  pthread_mutex_lock(&polstartmu);
  if (!polstart) {
    polstart = a;
    a = 0;
  }
  int set = polstart != 0;
  pthread_mutex_unlock(&polstartmu);
  if (a) {
    for (int i = 0; i < n; i++)
      free(a[i]);
    free(a);
  }
  lua_pushboolean(L, set);
  return 1;
}
static int startname(const char *e) {
  const char *q = strchr(e, '=');
  size_t k = q ? (size_t)(q - e) : strlen(e);
  if (!strncmp(e, "SSL_CERT_", 9) || !strncmp(e, "BASH_FUNC_", 10))
    return 1;
  if (k >= 6) {
    const char *t = e + k - 6, *w = "_proxy";
    int m = 1;
    for (int i = 0; i < 6; i++)
      if ((t[i] >= 'A' && t[i] <= 'Z' ? t[i] + 32 : t[i]) != w[i])
        m = 0;
    if (m)
      return 1;
  }
  for (const char *const *n = startonly; *n; n++)
    if (strlen(*n) == k && !strncmp(e, *n, k))
      return 1;
  if (polstart)
    for (char **n = polstart; *n; n++) {
      size_t m = strlen(*n);
      if (m && (*n)[m - 1] == '*') {
        if (k >= m - 1 && !strncmp(e, *n, m - 1))
          return 1;
      } else if (m == k && !strncmp(e, *n, k))
        return 1;
    }
  return 0;
}
static int loadsenv(const char *e) {
  return !strncmp(e, "DSH_", 4) || !strncmp(e, "LD_", 3) || !strncmp(e, "GCONV_PATH=", 11) || startname(e);
}
// ev without what loadsenv names, then our start values of the start-only names, with room for extra more; *zp: its
// length
static char **startfix(char **ev, int extra, int *zp) {
  int k = 0, z = 0, r = 0;
  while (ev[k])
    k++;
  for (char **e = environ; *e; e++)
    if (startname(*e))
      r++;
  ev = realloc(ev, (k + r + extra + 1) * sizeof *ev);
  for (int i = 0; i < k; i++)
    if (!loadsenv(ev[i]))
      ev[z++] = ev[i];
    else
      free(ev[i]);
  for (char **e = environ; *e; e++)
    if (startname(*e))
      ev[z++] = strdup(*e);
  ev[z] = 0;
  *zp = z;
  return ev;
}
// what a child of ours gets: path (a launch record's file: arg 4) and environment; our own binary gets the
// session's policy (sealed copy: *passpfd, its descriptor must be inheritable at the launch) and trust level, and
// *samep is set: it must join the session's strand count too (vcpass), or it is not started
static char **childenv(lua_State *L, const char **pathp, char **ev, char *fp, int *passpfdp, int *samep) {
  const char *path = *pathp;
  int passpfd = 0, own = 0;
  if (!lua_isnoneornil(L, 4)) {
    snprintf(fp, 64, "/proc/self/fd/%d", ckint(L, 4));
    path = fp;
  } // the file of a launch record: the child's own table
  if (policy || vp_cur->untrusted) {
    struct stat a, b;
    if (!stat(strcmp(path, "/proc/self/exe") && !strncmp(path, "/proc/self/fd/", 14)
                  ? (snprintf(fp, 64, "/proc/thread-self/fd/%d", atoi(path + 14)), fp)
                  : path,
              &a) &&
        !stat("/proc/self/exe", &b) && a.st_ino == b.st_ino && a.st_dev == b.st_dev) {
      int z;
      own = 1;
      ev = startfix(ev, 4, &z);
      if (vp_cur->untrusted)
        ev[z++] = strdup(untenv(vp_cur->untrusted));
      if (policy) {
        ev[z] = malloc(strlen(policypath) + 12);
        sprintf(ev[z++], "DSH_POLICY=%s", policypath);
        ev[z] = malloc(32);
        sprintf(ev[z++], "DSH_POLICY_FD=%d", policyfd);
        passpfd = 1;
      }
      if (atomic_load(&memset_) || atomic_load(&memchild_)) {
        ev[z] = malloc(32);
        sprintf(ev[z++], "DSH_MEMLIM=%lld", (long long)atomic_load(&acct_run.lim));
      } /* the parent's limit: the child, which never loads the policy, applies it before it runs */
      ev[z] = malloc(strlen(libdir_()) + 9);
      sprintf(ev[z++], "DSH_LIB=%s", libdir_());
      ev = realloc(ev, (z + 2) * sizeof *ev);
      if (lua_toboolean(L, 6))
        ev[z++] = strdup("DSH_APPLET_OK=1"); /* the runtime has authorized this utility already */
      ev[z] = 0;
    }
    if (!lua_isnoneornil(L, 4)) {
      snprintf(fp, 64, "/proc/self/fd/%d", (int)lua_tointeger(L, 4));
      path = fp;
    }
  } // our own children get our policy, whatever the script exported
  // any other child (env, a foreign shell) may start our binary in turn: it gets the same forced settings, and nothing
  // the script set that changes what a dialectsh or the loader loads (DSH_LIB, DSH_BLOCK_PATH, LD_PRELOAD...)
  if ((policy || vp_cur->untrusted) && !own) {
    int z;
    ev = startfix(ev, 4, &z);
    if (vp_cur->untrusted)
      ev[z++] = strdup(untenv(vp_cur->untrusted));
    if (policy) {
      ev[z] = malloc(strlen(policypath) + 12);
      sprintf(ev[z++], "DSH_POLICY=%s", policypath);
    }
    ev[z] = malloc(strlen(libdir_()) + 9);
    sprintf(ev[z++], "DSH_LIB=%s", libdir_());
    ev[z] = 0;
  }
  *pathp = path;
  *passpfdp = passpfd;
  *samep = own;
  return ev;
}
// The exec hook's environment for a held program. Use the same arguments as spawn, without argv.
// Build the map in a protected call so an allocation failure releases the native copy.
static int pushchildenv(lua_State *L) {
  char **ev = lua_touserdata(L, 1);
  lua_newtable(L);
  for (char **e = ev; *e; e++) {
    const char *q = strchr(*e, '=');
    if (!q)
      continue;
    lua_pushlstring(L, *e, q - *e);
    lua_pushstring(L, q + 1);
    lua_rawset(L, -3);
  }
  return 1;
}
static int l_childenv(lua_State *L) {
  const char *path = ckstr(L, 1);
  int n = strlist(L, 3), pass, same;
  char fp[64];
  ckint(L, 4);
  char **ev = tolist(L, 3, n);
  if (!ev)
    return luaL_error(L, "out of memory");
  ev = childenv(L, &path, ev, fp, &pass, &same);
  lua_pushcfunction(L, pushchildenv);
  lua_pushlightuserdata(L, ev);
  int err = lua_pcall(L, 1, 1, 0);
  freelist(ev);
  return err ? lua_error(L) : 1;
}
// our own binary started or exec'd into while untrusted or under a policy (childenv's *samep): it joins the session's
// strand count in cell (the one its launcher took for it, or on exec this process's own), so it does not start a
// count of its own (spec/16 §1). DSH_VPCNT=FD,CELL,TOKEN goes into *evp and the page's descriptor, *fdp, is
// inheritable in this strand's table until the caller closes it. 0: no page or no cell: the launch is refused
static int vcpass(char ***evp, int cell, unsigned tok, int *fdp) {
  *fdp = -1;
  if (cell < 0)
    return 0;
  int f = vcopen();
  if (f < 0)
    return 0;
  char s[64];
  snprintf(s, sizeof s, "DSH_VPCNT=%d,%d,%u", f, cell, tok);
  int n = 0;
  while ((*evp)[n])
    n++;
  char *d = strdup(s);
  char **q = d ? realloc(*evp, (n + 2) * sizeof *q) : 0;
  if (q)
    *evp = q;
  if (!q || fcntl(f, F_SETFD, 0)) {
    free(d);
    close(f);
    return 0;
  }
  q[n] = d;
  q[n + 1] = 0;
  *fdp = f;
  return 1;
}
static const char vcnopass[] = "the session's strand count cannot be passed on to it (R.limits.strands)";
// a process is no strand: a stage's reservation goes (launched or not, what it held is for no other command)
static int l_spawn(lua_State *L) {
  unreserve(vp_cur);
  int passpfd = 0;
  char vb[PATH_MAX];
  const char *path = vproc(ckstr(L, 1), vb, 0);
  int na = strlist(L, 2), n = strlist(L, 3);
  if (!lua_isnoneornil(L, 4))
    ckint(L, 4);
  char **av = tolist(L, 2, na), **ev = tolist(L, 3, n);
  if (!av || !ev) {
    if (av)
      freelist(av);
    if (ev)
      freelist(ev);
    lua_pushnil(L);
    lua_pushstring(L, strerror(ENOMEM));
    lua_pushinteger(L, ENOMEM);
    return 3;
  }
  pid_t pid;
  posix_spawnattr_t at;
  posix_spawnattr_init(&at);
  sigset_t s;
  sigemptyset(&s);
  posix_spawnattr_setsigmask(&at, &s);
  // the command ignores what this strand ignores, and nothing else
  unsigned long long ign = atomic_load(&vp_cur->ignmask), have = 0;
  for (int k = 1; k < 64; k++) {
    struct sigaction q;
    if (k == SIGKILL || k == SIGSTOP || k == 32 || k == 33)
      continue;
    if (!sigaction(k, 0, &q) && q.sa_handler == SIG_IGN)
      have |= BIT(k);
    if (!(ign & BIT(k)))
      sigaddset(&s, k);
  }
  posix_spawnattr_setsigdefault(&at, &s);
  posix_spawnattr_setflags(&at, POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK);
  char fp[64];
  int own = !strcmp(ckstr(L, 1), "/proc/self/exe"), same = 0;
  ev = childenv(L, &path, ev, fp, &passpfd, &same);
  int vcf = -1, vcell = -1;
  unsigned vctk = 0;
  if (same) {
    vcell = cellnew(&vctk);
    if (!vcpass(&ev, vcell, vctk, &vcf)) {
      if (vcell >= 0)
        cellfree(vcell, vctk);
      freelist(av);
      freelist(ev);
      posix_spawnattr_destroy(&at);
      lua_pushnil(L);
      lua_pushstring(L, vcnopass);
      lua_pushinteger(L, EAGAIN);
      return 3;
    }
  }
  const Vp *lim = vp_cur->rlset && !own ? vp_cur : 0;
  if (own)
    ev = rladd(ev, vp_cur);
  if (passpfd && (policyfd < 0 || fcntl(policyfd, F_SETFD, 0))) {
    if (vcf >= 0)
      close(vcf);
    if (vcell >= 0)
      cellfree(vcell, vctk);
    freelist(av);
    freelist(ev);
    posix_spawnattr_destroy(&at);
    lua_pushnil(L);
    lua_pushliteral(L, "the session's policy copy is not open here");
    lua_pushinteger(L, EBADF);
    return 3;
  } // in this strand's own table only
  // the record exists before the process: a signal that comes meanwhile is delivered when it runs
  if (!startreaper()) {
    if (passpfd)
      fcntl(policyfd, F_SETFD, FD_CLOEXEC);
    if (vcf >= 0)
      close(vcf);
    if (vcell >= 0)
      cellfree(vcell, vctk);
    freelist(av);
    freelist(ev);
    posix_spawnattr_destroy(&at);
    lua_pushnil(L);
    {
      const char *c3 = clone3why();
      if (c3)
        lua_pushfstring(L, "cannot create a thread: %s", c3);
      else
        lua_pushliteral(L, "cannot create a thread");
    }
    lua_pushinteger(L, EAGAIN);
    return 3;
  }
  // A directly launched & job is background from registration, independently of monitor mode.
  Vp *w = vnewbg(K_PROC, lua_toboolean(L, 8));
  if (w && vcell >= 0) {
    w->ccell = vcell + 1;
    w->ctok = vctk;
  } /* its cell goes when it is reaped */
  if (!w) {
    if (passpfd)
      fcntl(policyfd, F_SETFD, FD_CLOEXEC);
    if (vcf >= 0)
      close(vcf);
    if (vcell >= 0)
      cellfree(vcell, vctk);
    freelist(av);
    freelist(ev);
    posix_spawnattr_destroy(&at);
    lua_pushnil(L);
    lua_pushstring(L, strerror(ENOMEM));
    lua_pushinteger(L, ENOMEM);
    return 3;
  }
  atomic_fetch_add(&starting, 1);
  int r;
  if (vp_cur->jctl && lua_toboolean(L, 5) &&
      isatty(0)) { // a foreground command of a prompt: its own group, and the terminal is its before it runs (a signal
                   // ignored from the start that the shell now catches: vspawn ignores it in the child, as posix_spawn
                   // cannot)
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
#if HAVE_TCSETPGRP_NP
    posix_spawn_file_actions_addtcsetpgrp_np(&fa, vp_cur->jctl - 1);
#endif
    posix_spawnattr_setpgroup(&at, 0);
    posix_spawnattr_setflags(&at, POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETPGROUP);
    w->jctl = 1;
    r = lim || !HAVE_TCSETPGRP_NP || ign & ~have ? vspawn(&pid, path, av, ev, ign, 1, vp_cur->jctl - 1, lim)
                                                 : posix_spawn(&pid, path, &fa, &at, av, ev);
    if (!r && lim)
      setpgid(pid, pid);
    posix_spawn_file_actions_destroy(&fa);
    if (r)
      termfg(0);
  } else {
    int pg = lua_toboolean(L, 7) || recipeproc(w);
    if (pg) {
      posix_spawnattr_setpgroup(&at, 0);
      posix_spawnattr_setflags(&at, POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETPGROUP);
    } // a job of monitor mode: its own group
    r = ign & ~have || lim ? vspawn(&pid, path, av, ev, ign, pg, -1, lim) : posix_spawn(&pid, path, 0, &at, av, ev);
    if (!r && pg) {
      setpgid(pid, pid);
      w->jctl = 1;
      atomic_store(&jobctl, 1);
    }
  } // monitor mode: its stops count
  if (passpfd)
    fcntl(policyfd, F_SETFD, FD_CLOEXEC);
  if (vcf >= 0)
    close(vcf);
  if (!r && vcell >= 0)
    cellown(vcell, vctk, pid);
  pthread_mutex_lock(&mu);
  if (r)
    reap_locked(w);
  else {
    for (Vp *o = all, *n; o; o = n) {
      n = o->next;
      if (o != w && o->id == pid) {
        if (o->waiters) {
          o->id = -1;
          vtunroute(o);
        } else
          reap_locked(o);
      }
    } // a status nobody took, its number used again
    vtunroute(w);
    w->id = pid;
    w->ready = 1;
    w->sigseen = atomic_load(&swin);
    if (!w->bg)
      atomic_fetch_or(&w->pend, atomic_load(&vp_cur->pend) & ~atomic_load(&vp_cur->trapmask) & ~BIT(SIGPIPE));
    int s;
    while ((s = takesig(w, ~0ull)))
      kill(w->jctl ? -pid : pid, s);
  }
  atomic_fetch_sub(&starting, 1);
  pthread_cond_broadcast(&rcv);
  pthread_mutex_unlock(&mu);
  posix_spawnattr_destroy(&at);
  freelist(av);
  freelist(ev);
  if (r) {
    lua_pushnil(L);
    lua_pushstring(L, strerror(r));
    lua_pushinteger(L, r);
    return 3;
  }
  n_spawn++;
  lua_pushinteger(L, pid);
  return 1;
}
// execve(path, argv, env[, fd[, approved]]): this process becomes the command (`exec` of the main shell).
// Only from the main strand while no other strand or utility runs (a busy shell gets nil, "busy": the caller
// runs it as a child and relays). On failure everything is as it was and nil, message, errno come back.
static int l_execve(lua_State *L) {
  pthread_mutex_lock(&mu);
  int busy = vp_cur != mainvp || atomic_load(&starting) > 0;
  for (Vp *w = all; w && !busy; w = w->next)
    if (w != mainvp && w->kind != K_PROC && !w->done && w->id > 0)
      busy = 1;
  pthread_mutex_unlock(&mu);
  if (busy) {
    lua_pushnil(L);
    lua_pushliteral(L, "busy");
    lua_pushinteger(L, EBUSY);
    return 3;
  }
  int passpfd = 0;
  char vb[PATH_MAX], fp[64];
  int own = !strcmp(ckstr(L, 1), "/proc/self/exe");
  const char *path = vproc(ckstr(L, 1), vb, 0);
  int na = strlist(L, 2), n = strlist(L, 3);
  if (!lua_isnoneornil(L, 4))
    ckint(L, 4);
  char **av = tolist(L, 2, na), **ev = tolist(L, 3, n);
  if (!av || !ev) {
    if (av)
      freelist(av);
    if (ev)
      freelist(ev);
    lua_pushnil(L);
    lua_pushstring(L, strerror(ENOMEM));
    lua_pushinteger(L, ENOMEM);
    return 3;
  }
  int same = 0, vcf = -1;
  ev = childenv(L, &path, ev, fp, &passpfd, &same);
  if (own)
    ev = rladd(ev, vp_cur);
  if (same && !vcpass(&ev, vcme, vctok, &vcf)) {
    freelist(av);
    freelist(ev);
    lua_pushnil(L);
    lua_pushstring(L, vcnopass);
    lua_pushinteger(L, EAGAIN);
    return 3;
  } // the new image keeps this process's cell
  if (passpfd && (policyfd < 0 || fcntl(policyfd, F_SETFD, 0))) {
    if (vcf >= 0)
      close(vcf);
    freelist(av);
    freelist(ev);
    lua_pushnil(L);
    lua_pushliteral(L, "the session's policy copy is not open here");
    lua_pushinteger(L, EBADF);
    return 3;
  }
  pthread_mutex_lock(&mu);
  startprune(2000);
  pthread_mutex_unlock(
      &mu); // jobs still starting check that their launcher runs this binary: before the image goes (bounded)
  vp_fflush(0);
  fflush(stdout);
  fflush(stderr);
  // the command ignores what the shell ignores (trap '' PIPE too, as bash passes it on) and nothing else; nothing
  // blocked. Every signal is blocked first: no handler runs after that (the runtime threads block all, no strand is
  // live). sigwake finishes what it was handed; then mu is held to the end, so nothing pokes (SIGWAKE) the main thread
  unsigned long long ign = atomic_load(&vp_cur->ignmask);
  static struct sigaction old[65];
  static char chg[65];
  sigset_t blk, om, none, wk;
  sigfillset(&blk);
  sigemptyset(&none);
  pthread_sigmask(SIG_SETMASK, &blk, &om);
  for (int t = 0; atomic_load(&swon) && atomic_load(&swdone) != atomic_load(&swin) && t < 20000; t++)
    usleep(50);
  pthread_mutex_lock(&mu);
  int busy2 = atomic_load(&starting) > 0;
  for (Vp *w = all; w && !busy2; w = w->next)
    if (w != mainvp && w->kind != K_PROC && !w->done && w->id > 0)
      busy2 = 1;
  if (busy2) {
    pthread_mutex_unlock(&mu);
    pthread_sigmask(SIG_SETMASK, &om, 0);
    if (passpfd)
      fcntl(policyfd, F_SETFD, FD_CLOEXEC);
    if (vcf >= 0)
      close(vcf);
    freelist(av);
    freelist(ev);
    lua_pushnil(L);
    lua_pushliteral(L, "busy");
    lua_pushinteger(L, EBUSY);
    return 3;
  }
  sigemptyset(&wk);
  sigaddset(&wk, SIGWAKE);
  {
    struct timespec z = {0, 0};
    while (sigtimedwait(&wk, 0, &z) > 0)
      ;
  } // a poke already sent: it would kill the new image
  // each signal gets the command's disposition before anything is unblocked: one that lands between the unblocking
  // and execve then acts on us as it would on the command (a handler would take it and lose it with the image).
  // SIGWAKE keeps its handler (nothing pokes while mu is held; execve resets it)
  for (int k = 1; k < 65; k++) {
    chg[k] = 0;
    if (k == SIGKILL || k == SIGSTOP || k == 32 || k == 33 || k == SIGWAKE)
      continue;
    struct sigaction c;
    if (sigaction(k, 0, &c))
      continue;
    int want = (ign & BIT(k)) != 0;
    void (*to)(int) = want ? SIG_IGN : SIG_DFL;
    if (c.sa_handler != to || (c.sa_flags & SA_SIGINFO)) {
      struct sigaction a = {0};
      a.sa_handler = to;
      old[k] = c;
      sigaction(k, &a, 0);
      chg[k] = 1;
    }
  }
  // a signal the shell took but has not acted on yet acts now, by default, as it would on a child about to exec
  unsigned long long pd = atomic_load(&mainvp->pend);
  for (int k = 1; k < 65; k++)
    if ((pd & BIT(k)) && !(ign & BIT(k)) && k != SIGWAKE && !HARMLESS(k))
      kill(getpid(), k); // its disposition is the default now
  int vtpid = vt && vtme >= 0 ? getpid() : 0;
  if (vtpid)
    atomic_store(&vt->m[vtme].pid, -vtpid); // the new image is not a member (nobody takes the entry while it lives)
  struct rlimit rlold[RLIM_NLIMITS];
  const Vp *lim = own ? 0 : vp_cur;
  for (int k = 0; k < RLIM_NLIMITS; k++)
    if (lim && (lim->rlset & (1u << k)))
      getrlimit(k, &rlold[k]);
  applyrl(lim); // the command gets the limits ulimit set
  pthread_sigmask(SIG_SETMASK, &none, 0);
  execve(path, av, ev);
  int e = errno;
  for (int k = 0; k < RLIM_NLIMITS; k++)
    if (lim && (lim->rlset & (1u << k)))
      setrlimit(k, &rlold[k]);
  if (vtpid) {
    atomic_store(&vt->m[vtme].pid, vtpid);
    for (Vp *w = all; w; w = w->next)
      if (w->vs && !vtmine(w->vs - 1))
        w->vs = 0;
  } // a slot taken over meanwhile is no longer this record's
  pthread_sigmask(SIG_SETMASK, &blk, 0);
  for (int k = 1; k < 65; k++)
    if (chg[k])
      sigaction(k, &old[k], 0);
  pthread_mutex_unlock(&mu);
  pthread_sigmask(SIG_SETMASK, &om, 0);
  if (passpfd)
    fcntl(policyfd, F_SETFD, FD_CLOEXEC);
  if (vcf >= 0)
    close(vcf);
  freelist(av);
  freelist(ev);
  lua_pushnil(L);
  lua_pushstring(L, strerror(e));
  lua_pushinteger(L, e);
  return 3;
}
// rlimit(res) -> soft, hard (-1: unlimited) as this strand's children get them; rlimit(res, soft, hard) sets them for
// what this strand (and the strands it starts) launches, never for the shell's process: true, or nil, message. The
// kernel judges it, in a child that takes the strand's limits and then the new one. limited() -> any set
static lua_Integer rlnum(rlim_t v) {
  return v == RLIM_INFINITY ? -1 : (lua_Integer)v;
}
static rlim_t rlval(lua_Integer v) {
  return v == -1 ? RLIM_INFINITY : (rlim_t)(lua_Unsigned)v;
} // (other negatives: 2^63 and up)
static int l_rlimit(lua_State *L) {
  int k = ckint(L, 1);
  if (k < 0 || k >= RLIM_NLIMITS)
    return luaL_error(L, "rlimit: no such resource");
  struct rlimit c;
  if (vp_cur->rlset & (1u << k))
    c = vp_cur->rl[k];
  else if (getrlimit(k, &c))
    return err(L);
  if (lua_isnoneornil(L, 2)) {
    lua_pushinteger(L, rlnum(c.rlim_cur));
    lua_pushinteger(L, rlnum(c.rlim_max));
    return 2;
  }
  struct rlimit n = {rlval(luaL_checkinteger(L, 2)), rlval(luaL_checkinteger(L, 3))};
  // (counted as a launch in flight: the reaper leaves the trial child to us, else a fork's child could be reaped first
  // and its error lost)
  const Vp *v = vp_cur;
  volatile int e = 0;
  sigset_t all, old;
  sigfillset(&all);
  pthread_sigmask(SIG_SETMASK, &all, &old);
  pid_t p;
  atomic_fetch_add(&starting, 1);
  VFORK(p);
  if (!p) {
    applyrl(v);
    if (setrlimit(k, &n))
      e = errno;
    _exit(e & 255);
  } // (a fork's child: the error comes as its status)
  int r = p < 0 ? errno : e, st = 0;
  pthread_sigmask(SIG_SETMASK, &old, 0);
  if (p > 0) {
    pid_t w;
    while ((w = waitpid(p, &st, __WALL)) < 0 && errno == EINTR)
      ;
    if (w == p && !r && WIFEXITED(st))
      r = WEXITSTATUS(st);
  }
  atomic_fetch_sub(&starting, 1);
  if (r) {
    lua_pushnil(L);
    lua_pushstring(L, strerror(r));
    return 2;
  }
  vp_cur->rl[k] = n;
  vp_cur->rlset |= 1u << k;
  lua_pushboolean(L, 1);
  return 1;
}
// rlapply(): this process is a utility about to run: the limits it was given become its own (and so its children's)
static int l_rlapply(lua_State *L) {
  (void)L;
  applyrl(vp_cur);
  vp_cur->rlset = 0;
  return 0;
}
static int l_limited(lua_State *L) {
  lua_pushboolean(L, vp_cur->rlset != 0);
  return 1;
}
static int l_kill(lua_State *L) {
  int id = ckint(L, 1), sig = ckint(L, 2);
  pthread_mutex_lock(&mu);
  Vp *k = id > 0 ? find(id) : 0;
  pthread_mutex_unlock(&mu);
  if (!k && id > 0 && id != getpid()) {
    pthread_mutex_lock(&mu);
    for (Vp *w = all; w; w = w->next)
      if (w->tid == id && w->kind != K_PROC && !w->done) {
        k = w;
        id = w->id;
        break;
      }
    pthread_mutex_unlock(&mu);
  } /* a strand's thread id: kill(2) on it would reach the whole process */
  if (id >= VPID0 || k) {
    int r = lua_toboolean(L, 3) ? vgsig(id, sig) : vsig(id, sig, lua_toboolean(L, 4), (int)luaL_optinteger(L, 5, 0));
    if (r == ESRCH && !k)
      r = vtkill(id, sig, lua_toboolean(L, 3)); /* another member's */
    if (r) {
      errno = r;
      return err(L);
    }
    lua_pushinteger(L, 0);
    return 1;
  }
  if (id == getpid() && sig == SIGPIPE && !lua_toboolean(L, 3)) {
    pthread_mutex_lock(&mu);
    if (!(atomic_load(&mainvp->ignmask) & BIT(SIGPIPE)))
      post(mainvp, sig);
    poke(mainvp);
    pthread_cond_broadcast(&cv);
    pthread_mutex_unlock(&mu);
    lua_pushinteger(L, 0);
    return 1;
  } // our handler takes SIGPIPE for writes to closed pipes: the shell's own PIPE goes to its signal path
  // PIPE to a group we are in (kill -PIPE 0, -PGID): the kernel's delivery to us looks like our own write's, so the
  // shell gets it as above
  if (sig == SIGPIPE && (id == 0 || (id < -1 && -id == getpgrp()))) {
    int r = kill(id, sig);
    if (r)
      return err(L);
    pthread_mutex_lock(&mu);
    if (!(atomic_load(&mainvp->ignmask) & BIT(SIGPIPE)))
      post(mainvp, sig);
    poke(mainvp);
    pthread_cond_broadcast(&cv);
    pthread_mutex_unlock(&mu);
    lua_pushinteger(L, 0);
    return 1;
  }
  return ok(L, kill(id, sig));
}
static int l_stat(lua_State *L) {
  char vb[PATH_MAX];
  const char *p = vproc(ckstr(L, 1), vb, 0);
  struct stat s;
  if (lua_toboolean(L, 2) ? lstat(p, &s) : stat(p, &s))
    return err(L);
  lua_createtable(L, 0, 12);
  const char *t = S_ISREG(s.st_mode)    ? "f"
                  : S_ISDIR(s.st_mode)  ? "d"
                  : S_ISLNK(s.st_mode)  ? "l"
                  : S_ISFIFO(s.st_mode) ? "p"
                  : S_ISCHR(s.st_mode)  ? "c"
                  : S_ISBLK(s.st_mode)  ? "b"
                                        : "s";
  lua_pushstring(L, t);
  lua_setfield(L, -2, "type");
  lua_pushinteger(L, s.st_size);
  lua_setfield(L, -2, "size");
  lua_pushinteger(L, s.st_mode & 07777);
  lua_setfield(L, -2, "mode");
  lua_pushnumber(L, s.st_mtim.tv_sec + s.st_mtim.tv_nsec / 1e9);
  lua_setfield(L, -2, "mtime");
  lua_pushinteger(L, (lua_Integer)s.st_mtim.tv_sec * 1000000000 + s.st_mtim.tv_nsec);
  lua_setfield(L, -2, "mtns");
  lua_pushnumber(L, s.st_atim.tv_sec + s.st_atim.tv_nsec / 1e9);
  lua_setfield(L, -2, "atime");
  lua_pushnumber(L, s.st_ctim.tv_sec + s.st_ctim.tv_nsec / 1e9);
  lua_setfield(L, -2, "ctime");
  lua_pushinteger(L, s.st_blocks);
  lua_setfield(L, -2, "blocks");
  lua_pushboolean(L, s.st_uid == geteuid());
  lua_setfield(L, -2, "own");
  lua_pushboolean(L, s.st_gid == getegid());
  lua_setfield(L, -2, "grp");
  lua_pushinteger(L, s.st_ino);
  lua_setfield(L, -2, "ino");
  lua_pushinteger(L, s.st_dev);
  lua_setfield(L, -2, "dev");
  return 1;
}
static int l_access(lua_State *L) {
  const char *m = ckstr(L, 2);
  char vb[PATH_MAX];
  lua_pushboolean(L, !access(vproc(ckstr(L, 1), vb, 0), *m == 'r' ? R_OK : *m == 'w' ? W_OK : *m == 'x' ? X_OK : F_OK));
  return 1;
}
static int l_isatty(lua_State *L) {
  lua_pushboolean(L, isatty(luaL_checkinteger(L, 1)));
  return 1;
}
// bash's isnetconn: is the descriptor a connected socket (sshd, rshd)? getpeername's not-a-socket errors say no
static int l_isnetconn(lua_State *L) {
  struct sockaddr_storage sa;
  socklen_t l = sizeof sa;
  int rv = getpeername(luaL_checkinteger(L, 1), (struct sockaddr *)&sa, &l);
  lua_pushboolean(L, !(rv < 0 && (errno == ENOTSOCK || errno == ENOTCONN || errno == EINVAL || errno == EBADF)));
  return 1;
}
/* flags (bash): e extended patterns, i case-insensitive, p a leading dot must match explicitly, / slashes match only
 * slashes */
static int fnflags(const char *f) {
  int r = 0;
  for (; f && *f; f++) {
    if (*f == 'e')
      r |= FNM_EXT;
    else if (*f == 'i')
      r |= FNM_CASEFOLD;
    else if (*f == 'p')
      r |= FNM_PERIOD;
    else if (*f == '/')
      r |= FNM_PATHNAME;
  }
  return r;
}
// a pattern that ends in a lone backslash: it matches a backslash (bash; fnmatch(3) would match nothing)
// flag c: the call runs in the C locale (a byte is a character: a script whose locale is not a UTF-8 one); this
// thread's ctype is C.UTF-8 otherwise (vp_ctype)
static locale_t bytloc;
static void mkbyt(void) {
  bytloc = newlocale(LC_CTYPE_MASK, "C", 0);
}
static locale_t bytes_on(const char *f) {
  if (!f || !strchr(f, 'c'))
    return 0;
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  pthread_once(&once, mkbyt);
  return bytloc ? uselocale(bytloc) : 0;
}
static int l_fnmatch(lua_State *L) {
  size_t n;
  const char *p = luaL_checklstring(L, 1, &n);
  size_t k = 0;
  while (k < n && p[n - 1 - k] == '\\')
    k++;
  const char *fs = luaL_optstring(L, 3, "");
  int fl = fnflags(fs);
  const char *s = ckstr(L, 2);
  locale_t old = bytes_on(fs);
  if (k % 2 && !(fl & FNM_NOESCAPE)) {
    char *q = malloc(n + 2);
    if (!q) {
      if (old)
        uselocale(old);
      return luaL_error(L, "out of memory");
    }
    memcpy(q, p, n);
    q[n] = '\\';
    q[n + 1] = 0;
    int r = pmatch(q, s, fl);
    free(q);
    if (old)
      uselocale(old);
    lua_pushboolean(L, !r);
    return 1;
  }
  int r = pmatch(p, s, fl);
  if (old)
    uselocale(old);
  lua_pushboolean(L, !r);
  return 1;
}
/* POSIX extended regex: regex(pattern,subject[,icase]) -> {[0]=whole,[1]=group...} | false | nil,error */
#include <regex.h>
#include <iconv.h>
// regex(pattern, string, icase, flags): flags "c" matches bytes (the script's locale is not a multibyte one)
/* (5th: the shell's LC_CTYPE locale name, which its variables name and the process never set: one process) */
size_t vp_stackleft(void) {
  if (!stktop)
    return (size_t)-1;
  size_t u = (size_t)(stktop - (char *)__builtin_frame_address(0));
  return u < stacksz ? stacksz - u : 0;
}
// compiled expressions (the vendored regex, third_party/freebsd-regex: <regex.h> is its) and iconv descriptors are not
// in the strand's heap: a utility that ends without regfree or iconv_close (toybox's free is off) would leave them in
// the shell for good. Its strand owns each one it compiles or opens and releases it at the end. The record is a copy of
// the regex_t: regfree through it is the same, and toybox may move or free what it compiled in. It is found again by
// re_g, the pointer to the compiled form (unique while it lives).
static void dropre(void *p, int x) {
  (void)x;
  regfree(p);
  free(p);
}
static void reown(regex_t *re) {
  if (!vp_cur || vp_cur->kind != K_APPLET)
    return;
  regex_t *c = malloc(sizeof *c);
  if (!c)
    return;
  memcpy(c, re, sizeof *c);
  if (own(c, dropre, 0))
    free(c);
}
#define SAMERE(a, b) ((a)->re_g && (a)->re_g == (b)->re_g)
// a match the engine gave up (REG_ESPACE: a back-reference that backtracked past its budget or the stack) ends a
// utility with status 2 and "UTILITY: regular expression: Memory exhausted", as GNU grep's "memory exhausted": not a
// quiet no-match
int vp_regexec(const regex_t *re, const char *s, size_t n, regmatch_t *m, int f) {
  int r = regexec(re, s, n, m, f);
  if (r == REG_ESPACE && vp_cur && vp_cur->kind == K_APPLET) {
    char b[128];
    regerror(r, re, b, sizeof b);
    const char *a = vp_cur->argv && vp_cur->argv[0] ? vp_cur->argv[0] : "regex";
    const char *q = strrchr(a, '/');
    vp_fflush(0);
    dprintf(2, "%s: regular expression: %s\n", q ? q + 1 : a, b);
    vp_exit(2);
  }
  return r;
}
void vp_regfree(regex_t *re) {
  if (vp_cur && vp_cur->kind == K_APPLET)
    for (Own **q = &vp_cur->own; *q; q = &(*q)->n)
      if ((*q)->fn == dropre && SAMERE((regex_t *)(*q)->p, re)) {
        Own *o = *q;
        *q = o->n;
        free(o->p);
        free(o);
        break;
      }
  regfree(re);
}
// iconv_t as void * (vp.h): glibc's and musl's are, Bionic's is a pointer to a struct of its own
static void dropic(void *p, int x) {
  (void)x;
  iconv_close((iconv_t)p);
}
void *vp_iconv_open(const char *to, const char *from) {
  iconv_t c = iconv_open(to, from);
  if (c != (iconv_t)-1 && vp_cur && vp_cur->kind == K_APPLET && own((void *)c, dropic, 0)) {
    iconv_close(c);
    errno = ENOMEM;
    return (void *)(iconv_t)-1;
  }
  return (void *)c;
}
int vp_iconv_close(void *c) {
  if (vp_cur && vp_cur->kind == K_APPLET)
    disown(c, 0);
  return iconv_close((iconv_t)c);
}
int vp_regcomp(regex_t *re, const char *p, int fl) {
  int d = 0, m = 0;
  for (const char *c = p; *c; c++) {
    if (*c == '(') {
      if (++d > m)
        m = d;
    } else if (*c == ')' && d > 0)
      d--;
  }
  if (m > 1000)
    return REG_ESPACE;
  int r = regcomp(re, p, fl);
  if (!r)
    reown(re);
  return r;
}
static int l_regex(lua_State *L) {
  size_t sl;
  const char *p = ckstr(L, 1), *s = luaL_checklstring(L, 2, &sl);
  locale_t old = bytes_on(luaL_optstring(L, 4, ""));
  locale_t nl = 0;
  /* the script's locale for it: characters and classes from 5 (LC_CTYPE); 6 (LC_COLLATE) is set up too, though the
     vendored regex orders ranges by code point and takes an equivalence class as its one character, on every C library
   */
  if (!old && (lua_isstring(L, 5) || lua_isstring(L, 6))) {
    locale_t b = duplocale(LC_GLOBAL_LOCALE);
    if (b && lua_isstring(L, 5)) {
      locale_t t = newlocale(LC_CTYPE_MASK, lua_tostring(L, 5), b);
      if (t)
        b = t;
    }
    if (b && lua_isstring(L, 6)) {
      locale_t t = newlocale(LC_COLLATE_MASK, lua_tostring(L, 6), b);
      if (t)
        b = t;
    }
    if (b) {
      nl = b;
      old = uselocale(nl);
    }
  }
  regex_t re;
  int r = vp_regcomp(&re, p, REG_EXTENDED | (lua_toboolean(L, 3) ? REG_ICASE : 0));
  if (r) {
    char b[256];
    regerror(r, &re, b, sizeof b);
    if (old)
      uselocale(old);
    if (nl)
      freelocale(nl);
    lua_pushnil(L);
    lua_pushstring(L, b);
    return 2;
  }
  regmatch_t m[100];
  size_t n = re.re_nsub + 1;
  if (n > 100)
    n = 100;
  r = regexec(&re, s, n, m, 0);
  if (old)
    uselocale(old);
  if (nl)
    freelocale(nl);
  if (r == REG_NOMATCH) {
    vp_regfree(&re);
    lua_pushboolean(L, 0);
    return 1;
  }
  if (r) {
    char b[256];
    regerror(r, &re, b, sizeof b);
    vp_regfree(&re);
    lua_pushnil(L);
    lua_pushstring(L, b);
    return 2;
  } /* REG_ESPACE: a back-reference backtracked too long */
  lua_newtable(L);
  for (size_t i = 0; i < n; i++) {
    if (m[i].rm_so < 0)
      lua_pushboolean(L, 0);
    else
      lua_pushlstring(L, s + m[i].rm_so, (size_t)(m[i].rm_eo - m[i].rm_so));
    lua_rawseti(L, -2, (lua_Integer)i);
  }
  /* second result: where each group is, byte offsets start (from 1) and end, 2i+1 and 2i+2; -1 for a group not taking
   * part (zsh's $MBEGIN, $mend) */
  lua_newtable(L);
  for (size_t i = 0; i < n; i++) {
    lua_pushinteger(L, m[i].rm_so < 0 ? -1 : (lua_Integer)m[i].rm_so + 1);
    lua_rawseti(L, -2, (lua_Integer)(2 * i + 1));
    lua_pushinteger(L, m[i].rm_so < 0 ? -1 : (lua_Integer)m[i].rm_eo);
    lua_rawseti(L, -2, (lua_Integer)(2 * i + 2));
  }
  vp_regfree(&re);
  return 2;
}
// a directory being read into a table: a Lua error there (out of memory) leaves it to this guard's __gc to close
static int dirgc(lua_State *L) {
  DIR **g = lua_touserdata(L, 1);
  if (*g)
    closedir(*g);
  *g = 0;
  return 0;
}
static int l_readdir(lua_State *L) {
  char vb[PATH_MAX];
  const char *p = vproc(ckstr(L, 1), vb, 0);
  DIR **g = lua_newuserdatauv(L, sizeof *g, 0);
  *g = 0;
  if (luaL_newmetatable(L, "vp.dirguard")) {
    lua_pushcfunction(L, dirgc);
    lua_setfield(L, -2, "__gc");
  }
  lua_setmetatable(L, -2);
  DIR *d = opendir(p);
  if (!d) {
    lua_pushnil(L);
    lua_pushstring(L, strerror(errno));
    return 2;
  }
  *g = d;
  lua_newtable(L);
  struct dirent *e;
  int i = 0;
  while ((e = readdir(d))) {
    lua_pushstring(L, e->d_name);
    lua_rawseti(L, -2, ++i);
  }
  closedir(d);
  *g = 0;
  return 1;
}
static int l_rusage(lua_State *L) {
  struct rusage a, b;
  getrusage(RUSAGE_SELF, &a);
  getrusage(RUSAGE_CHILDREN, &b);
  lua_pushnumber(L, a.ru_utime.tv_sec + a.ru_utime.tv_usec / 1e6);
  lua_pushnumber(L, a.ru_stime.tv_sec + a.ru_stime.tv_usec / 1e6);
  lua_pushnumber(L, b.ru_utime.tv_sec + b.ru_utime.tv_usec / 1e6);
  lua_pushnumber(L, b.ru_stime.tv_sec + b.ru_stime.tv_usec / 1e6);
  return 4;
}
// Bionic's glob (FreeBSD's) has no GLOB_PERIOD: a wildcard never matches a leading dot there, so dotglob patterns go
// to the shell's own walk (vp.GLOBDOT false; needwalk in lib/rt/bash.lua)
#ifdef GLOB_PERIOD
#define GLOBDOT 1
#else
#define GLOBDOT 0
#define GLOB_PERIOD 0
#endif
static int l_glob(lua_State *L) {
  glob_t g;
  const char *f = luaL_optstring(L, 2, ""), *p0 = ckstr(L, 1);
  char vb[PATH_MAX];
  size_t k = 0;
  const char *p = vproc(p0, vb, &k);
  size_t ok0 = p != p0 ? (p0[1] == 'd' ? 7 : strcspn(p0 + 6, "/") + 6) : 0; // original /dev/fd or /proc prefix
  locale_t old = bytes_on(f);
  int r = glob(p, strchr(f, '.') ? GLOB_PERIOD : 0, 0, &g);
  if (old)
    uselocale(old);
  lua_newtable(L);
  if (!r) {
    for (size_t i = 0; i < g.gl_pathc; i++) {
      const char *x = g.gl_pathv[i];
      if (ok0 && strlen(x) >= k) {
        lua_pushlstring(L, p0, ok0);
        lua_pushstring(L, x + k);
        lua_concat(L, 2);
      } else
        lua_pushstring(L, x);
      lua_rawseti(L, -2, i + 1);
    }
    globfree(&g);
  }
  return 1;
}
static Vp *mainvp;
static const char *libdir;
static sem_t sigsem;
static _Atomic long long inttime; // when the last real INT came
static _Atomic int
    sgtag[65]; // the handler took that signal marked as a scope's (scopesig): the group's if its sender is an ancestor
static _Atomic int
    intgrp; // and whether it was the group's (a terminal's, timeout's) or the process's alone (kill -INT pid)
// who sent a signal that came from outside: -1 a terminal or a parent's marked scope INT, else the sender's pid; read
// by sigwake
static _Atomic int sgfrom[65];
// swon: sigwake runs: it delivers what came from outside (else the handler posts it to the main strand)
// swin, swdone: signals taken by the handler / by sigwake's finished rounds (l_execve waits for them to meet)
static void onreal(int s, siginfo_t *si, void *u) {
  (void)u;
  unsigned q = atomic_fetch_add(&swin, 1) + 1;
  int f = si && si->si_code == SI_KERNEL ? -1 : si && si->si_pid > 0 ? si->si_pid : 0;
  if (s == SIGINT && si && si->si_code == SI_QUEUE && si->si_value.sival_int == SCOPE_INT && f == getppid())
    f = -1;
  if (s > 0 && s < 65 && s != SIGCHLD && atomic_load(&swon) && f != getpid()) {
    atomic_store(&sgtag[s], si && si->si_code == SI_QUEUE && si->si_value.sival_int == SCOPE_INT);
    atomic_store(&sgseq[s], q);
    atomic_store(&sgfrom[s], f ? f : -2);
  } else {
    if (s == SIGINT)
      atomic_store(&intgrp, f == -1 && !atomic_load(&swon));
    post(mainvp, s);
  } /* from ourselves: the shell's alone, at once (kill -USR1 $$ runs its trap before the next command); SIGCHLD (a
       child of the process ended or stopped) is the shell's too, whoever its sender */
  if (s == SIGINT) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    atomic_store(&inttime, t.tv_sec * 1000000000LL + t.tv_nsec);
  }
  atomic_fetch_add(&swpub, 1);
  sem_post(&sigsem);
}
// a signal that comes between a check and a blocking call would only set a bit: the monitor pokes until it is taken
// a signal sent to our whole group (a terminal, timeout(1), kill -- -PGID) reaches the strands and utilities in this
// process too, as it would reach separate processes. One sent to our pid alone does not. The two look alike, so:
// the kernel's, or from a live process that is not ours (nor below us) and sends to groups (groupsender), counts as the
// group's; from ourselves or our own (`kill -USR1 $$` in a job), or from a sender already gone, as ours alone. Children
// that are processes got the group's signal from the kernel already
static int ours(int pid) {
  if (pid == getpid())
    return 1;
  for (int d = 0; d < 64 && pid > 1; d++) {
    char p[64], b[512];
    snprintf(p, sizeof p, "/proc/%d/stat", pid);
    int f = open(p, O_RDONLY | O_CLOEXEC);
    if (f < 0)
      return d > 0 ? 0 : -1;
    ssize_t k = read(f, b, sizeof b - 1);
    close(f);
    if (k <= 0)
      return -1;
    b[k] = 0;
    char *e = strrchr(b, ')');
    int pp = 0;
    if (!e || sscanf(e + 2, "%*c %d", &pp) != 1)
      return -1;
    if (pp == getpid())
      return 1;
    pid = pp;
  }
  return 0;
}
// an outside sender (not ours) that sends to the group rather than to our pid alone, as far as can be told (the
// kernel's siginfo says the same for both): pid 1 (systemd stopping a unit signals every process of its cgroup; a
// utility here is one of them), or an ancestor that leads our process group (timeout(1) without --foreground, which
// signals its group). Any other (`kill -HUP $pid` from elsewhere, timeout --foreground) reaches the shell alone: its
// foreground utility keeps running and the trap runs after it, as bash's external child would not have been signalled
static int ppidof(int pid) {
  char p[64], b[512];
  snprintf(p, sizeof p, "/proc/%d/stat", pid);
  int f = open(p, O_RDONLY | O_CLOEXEC);
  if (f < 0)
    return 0;
  ssize_t k = read(f, b, sizeof b - 1);
  close(f);
  if (k <= 0)
    return 0;
  b[k] = 0;
  char *e = strrchr(b, ')');
  int pp = 0;
  if (!e || sscanf(e + 2, "%*c %d", &pp) != 1)
    return 0;
  return pp;
}
static int groupsender(int f) {
  if (f == 1)
    return 1;
  if (f != getpgrp())
    return 0;
  for (int p = getppid(), d = 0; p > 1 && d < 64; p = ppidof(p), d++)
    if (p == f)
      return 1;
  return 0;
}
static int ancestor(int f) {
  for (int p = getppid(), d = 0; p > 1 && d < 64; p = ppidof(p), d++)
    if (p == f)
      return 1;
  return 0;
}
static void *sigwake(void *a) {
  (void)a;
  if (!unshare(CLONE_FILES))
    closefds(0u, ~0u); /* its own empty fd table: ours() opens /proc files, never in the main strand's table */
  for (;;) {
    while (sem_wait(&sigsem))
      ;
    unsigned g = atomic_load(&swpub); /* only signals whose sgfrom is written: one the handler counted in swin but has
                                         not written yet keeps swdone short of swin until a later round */
    int sg[65], grp[65], n = 0;
    unsigned sq[65];
    for (int s = 1; s < 65; s++) {
      int f = atomic_exchange(&sgfrom[s], 0);
      if (!f)
        continue;
      int tg = atomic_exchange(&sgtag[s], 0);
      int g = f == -1 || (tg && f > 0 && ancestor(f));
      if (f > 0 && ours(f) == 0 && groupsender(f)) {
        g = 1;
        pthread_mutex_lock(&mu);
        for (Vp *w = all; w; w = w->next)
          if (w->kind == K_PROC && w->id == f) {
            g = 0;
            break;
          }
        pthread_mutex_unlock(&mu);
      }
      sg[n] = s;
      sq[n] = atomic_load(&sgseq[s]);
      grp[n++] = g;
    }
    pthread_mutex_lock(&mu);
    for (int i = 0; i < n; i++) {
      if (sg[i] == SIGINT)
        atomic_store(&intgrp, grp[i]);
      if (grp[i]) {
        gskipproc = 1;
        gskipseq = sq[i];
        groupsig(mainvp, sg[i]);
        gskipproc = 0;
      } else
        post(mainvp, sg[i]);
    } // the group's: as bash waiting for its command (it goes only if the command went); ours: the shell's alone
    pthread_cond_broadcast(&cv);
    kickmon();
    pthread_mutex_unlock(&mu);
    atomic_store(&swdone, g);
  }
  return 0;
}
static void startsigwake(void) {
  static int on;
  if (on)
    return;
  sigset_t b, o;
  sigfillset(&b);
  pthread_sigmask(SIG_SETMASK, &b, &o);
  pthread_t t;
  if (!pthread_create(&t, 0, sigwake, 0)) {
    pthread_detach(t);
    atomic_store(&swon, 1);
    on = 1;
  }
  pthread_sigmask(SIG_SETMASK, &o, 0);
} // not started (no thread): tried again on the next call
// vp.settle(): what the handler took from outside is posted (sigwake has done its rounds; at most 0.2 s)
static int l_settle(lua_State *L) {
  (void)L;
  for (int t = 0; t < 4000 && atomic_load(&swon) && atomic_load(&swdone) != atomic_load(&swin); t++)
    usleep(50);
  return 0;
}
// vp.inttime() -> when the last real INT came (CLOCK_MONOTONIC seconds), whether it was the group's (sigwake's class)
static int l_inttime(lua_State *L) {
  lua_pushnumber(L, atomic_load(&inttime) / 1e9);
  lua_pushboolean(L, atomic_load(&intgrp));
  return 2;
}
// vp.takeheld(sig): the group signal held for this strand until its foreground children are done (wce), taken now: its
// command is done and died of it, so the shell acts on it whatever the others (a started job) still do. -> it was held
static int l_takeheld(lua_State *L) {
  int s = ckint(L, 1), r = 0;
  pthread_mutex_lock(&mu);
  Vp *v = vp_cur;
  if (v && s > 0 && s < 64 && (v->wce & BIT(s))) {
    v->wce &= ~BIT(s);
    v->wcehit &= ~BIT(s);
    r = 1;
  }
  pthread_mutex_unlock(&mu);
  lua_pushboolean(L, r);
  return 1;
}
static unsigned long long startign; // ignored when we were started
static int l_startign(lua_State *L) {
  int k = ckint(L, 1);
  lua_pushboolean(L, k > 0 && k < 64 && (startign & BIT(k)));
  return 1;
}
static int l_realtrap(lua_State *L) {
  int s = ckint(L, 1);
  if (s == SIGPIPE || s == SIGWAKE) {
    lua_pushinteger(L, 0);
    return 1;
  }
  const char *m = ckstr(L, 2);
  struct sigaction a = {0};
  if (*m != 'i' && *m != 'd' && vp_cur == mainvp)
    startsigwake();
  if (*m == 'i' && s != SIGCHLD)
    a.sa_handler = SIG_IGN;
  else if (*m == 'd')
    a.sa_handler = SIG_DFL;
  else {
    a.sa_sigaction = onreal;
    a.sa_flags = SA_SIGINFO;
  } /* SIGCHLD is never ignored: statuses would be lost */
  return ok(L, sigaction(s, &a, 0));
}
// vp.wall() -> seconds, milliseconds since 1970 (CLOCK_REALTIME, for dsh's now()); vp.localoff(t) -> the local UTC
// offset in seconds at time t (localtime_r's tm_gmtoff: the zone's rule for that date, DST included), the zone's
// abbreviation
static int l_wall(lua_State *L) {
  struct timespec t;
  clock_gettime(CLOCK_REALTIME, &t);
  lua_pushinteger(L, (lua_Integer)t.tv_sec);
  lua_pushinteger(L, (lua_Integer)(t.tv_nsec / 1000000));
  lua_pushinteger(L, (lua_Integer)(t.tv_nsec / 1000));
  return 3;
}
// TZ='' is UTC, always named "UTC" (glibc names it "Universal" where tzdata-legacy is missing; core/tz.c does the same)
static struct tm *localtm(const time_t *t, struct tm *tm) {
  if (!localtime_r(t, tm))
    return 0;
  const char *z = getenv("TZ");
  if (z && !*z)
    tm->tm_zone = "UTC";
  return tm;
}
static int l_localoff(lua_State *L) {
  static int tzdone;
  if (!tzdone) {
    tzset();
    tzdone = 1;
  }
  time_t t = (time_t)luaL_checkinteger(L, 1);
  struct tm tm;
  if (!localtm(&t, &tm))
    return luaL_error(L, "localoff: time out of range");
  lua_pushinteger(L, (lua_Integer)tm.tm_gmtoff);
  lua_pushstring(L, tm.tm_zone ? tm.tm_zone : "");
  return 2;
}
static int l_now(lua_State *L) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  lua_pushnumber(L, t.tv_sec + t.tv_nsec / 1e9);
  return 1;
}
static int l_sleep(lua_State *L) {
  double d = luaL_checknumber(L, 1);
  struct timespec t = {(time_t)d, (long)((d - (time_t)d) * 1e9)};
  while (nanosleep(&t, &t) && errno == EINTR && (vp_cur->mask || !atomic_load(&vp_cur->pend)))
    ;
  return 0;
}
// poll({{fd=n, w=bool}...}, ms) -> {[i]=true} for those ready; any number of descriptors (the array is Lua's memory)
static int l_poll(lua_State *L) {
  int ms = optint(L, 2, -1);
  int n = luaL_len(L, 1);
  struct pollfd *p = lua_newuserdatauv(L, (n > 0 ? n : 1) * sizeof *p, 0);
  for (int i = 0; i < n; i++) {
    lua_rawgeti(L, 1, i + 1);
    lua_getfield(L, -1, "fd");
    lua_Integer f = lua_tointeger(L, -1);
    if (f < 0 || f > INT_MAX)
      return luaL_error(L, "poll: fds[%d].fd is not a descriptor number", i + 1);
    p[i].fd = (int)f;
    lua_getfield(L, -2, "w");
    p[i].events = lua_toboolean(L, -1) ? POLLOUT : POLLIN;
    p[i].revents = 0;
    lua_pop(L, 3);
  }
  int r = poll(p, n > 0 ? n : 0, ms);
  if (r < 0)
    return err(L);
  lua_newtable(L);
  for (int i = 0; i < n; i++)
    if (p[i].revents) {
      lua_pushboolean(L, 1);
      lua_rawseti(L, -2, i + 1);
    }
  return 1;
}
// the wait (spec/16 8.4). waitset{fds = {{fd = n, w = bool, r = bool}...}, jobs = {id...}, ms = n} -> ready, ended, why
//   ready {[i] = revents} of the descriptors; ended {[i] = true} of the jobs that ended (one that is not the caller's,
//   or is reaped already, counts as ended; a stopped job does not, as for waitany); why "ready", "timeout" or "signal"
//   (a pending signal the strand acts on now: vp.mask is 0, or KILL; it has been acted on before the return, as the
//   count hook would). ms absent, negative or past 2^53: no limit; a fraction of a millisecond counts. The
//   descriptors are always looked at, also when ms is 0 or the time is up. Jobs are not reaped: vp.wait does that;
//   a job launched held (hold) is let go, as vp.wait does.
// SIGWAKE is blocked from the check under mu to the end, and unblocked only inside ppoll: a poke sent after the check
// (a child that ends, a signal for the strand) ends the ppoll at once. inwait is cleared under mu before the mask is
// restored, so every poke meant for this wait is pending by then and taken at the restore, never by a later call.
// A signal the mask holds back does not end the wait: it goes on inside C with the time left.
static atomic_long n_wait, n_wintr,
    n_lostwake; // calls; ppoll rounds a poke ended; a job end or a signal found only by the safety timeout
// no ppoll round is longer (v1 safety net, also for a poke that could not be queued). n_lostwake counts what it
// caught, so it covers only waits longer than this; a lost wake-up in a shorter wait shows as a late return
#define WS_SAFETY 1000000000LL
static long long nsnow(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec * 1000000000LL + t.tv_nsec;
}
static int l_waitset(lua_State *L) {
  luaL_checktype(L, 1, LUA_TTABLE);
  lua_Integer nf = 0, nj = 0;
  double ms = -1;
  lua_getfield(L, 1, "fds");
  if (!lua_isnil(L, -1)) {
    if (!lua_istable(L, -1))
      return luaL_error(L, "waitset: fds is not a list");
    nf = luaL_len(L, -1);
  }
  int fi = lua_gettop(L);
  lua_getfield(L, 1, "jobs");
  if (!lua_isnil(L, -1)) {
    if (!lua_istable(L, -1))
      return luaL_error(L, "waitset: jobs is not a list");
    nj = luaL_len(L, -1);
  }
  int ji = lua_gettop(L);
  lua_getfield(L, 1, "ms");
  if (!lua_isnil(L, -1)) {
    if (!lua_isnumber(L, -1))
      return luaL_error(L, "waitset: ms is not a number");
    ms = lua_tonumber(L, -1);
    if (ms != ms)
      return luaL_error(L, "waitset: ms is not a number (nan)");
  }
  lua_pop(L, 1);
  if (nf < 0 || nj < 0 || nf > 1000000 || nj > 1000000)
    return luaL_error(L, "waitset: bad list length");
  struct pollfd *p = lua_newuserdatauv(L, (nf > 0 ? nf : 1) * sizeof *p, 0);
  int *id = lua_newuserdatauv(L, (nj > 0 ? nj : 1) * sizeof *id, 0);
  unsigned long long *gen = lua_newuserdatauv(L, (nj > 0 ? nj : 1) * sizeof *gen, 0);
  char *end = lua_newuserdatauv(L, nj > 0 ? nj : 1, 0);
  for (int i = 0; i < nf; i++) {
    lua_rawgeti(L, fi, i + 1);
    if (!lua_istable(L, -1))
      return luaL_error(L, "waitset: fds[%d] is not a table", i + 1);
    lua_getfield(L, -1, "fd");
    int isn;
    lua_Integer f = lua_tointegerx(L, -1, &isn);
    if (!isn || f < 0 || f > INT_MAX)
      return luaL_error(L, "waitset: fds[%d].fd is not a descriptor number", i + 1);
    p[i].fd = (int)f;
    lua_getfield(L, -2, "w");
    int w = lua_toboolean(L, -1);
    lua_getfield(L, -3, "r");
    int r = lua_toboolean(L, -1);
    p[i].events = (w ? POLLOUT : 0) | (r || !w ? POLLIN : 0);
    p[i].revents = 0;
    lua_pop(L, 4);
  }
  for (int i = 0; i < nj; i++) {
    lua_rawgeti(L, ji, i + 1);
    int isn;
    lua_Integer j = lua_tointegerx(L, -1, &isn);
    if (!isn)
      return luaL_error(L, "waitset: jobs[%d] is not a job id", i + 1);
    id[i] = j < 0 || j > INT_MAX ? -1 : (int)j; /* out of range: no job of ours, so ended */
    lua_pop(L, 1);
    end[i] = 0;
  }
  // from here to the end no Lua call: nothing may leave with SIGWAKE blocked or inwait set
  Vp *me = vp_cur;
  if (me == mainvp)
    startsigwake(); // a signal from outside is posted by sigwake with a poke, never by the handler alone
  long long lim = -1, t0 = nsnow();
  if (ms >= 0 && ms <= 9007199254740992.0) {
    double x = ms * 1e6;
    lim = (long long)x;
    if ((double)lim < x)
      lim++;
  } // nanoseconds, rounded up
  sigset_t wk, old, in;
  sigemptyset(&wk);
  sigaddset(&wk, SIGWAKE);
  pthread_sigmask(SIG_BLOCK, &wk, &old);
  in = old;
  sigdelset(&in, SIGWAKE);
  atomic_fetch_add(&n_wait, 1);
  int why = 0, fdany = 0, safety = 0, polled = 0, e = 0; // why: 1 ready, 2 timeout, 3 signal, 4 error; polled: the last
                                                         // ppoll timed out (the descriptors were looked at)
  // gen: the record each job had at the start; a later record with the same id (a pid used again) means it ended
  {
    int let = 0;
    pthread_mutex_lock(&mu);
    for (int i = 0; i < nj; i++) {
      Vp *v = find(id[i]);
      gen[i] = v ? v->gen : 0;
      if (v && v->parent == me->id && v->hold) {
        v->hold = 0;
        let = 1;
      }
    }
    if (let)
      pthread_cond_broadcast(&cv);
    pthread_mutex_unlock(&mu);
  }
  for (;;) {
    int any = 0;
    pthread_mutex_lock(&mu);
    for (int i = 0; i < nj; i++) {
      Vp *v = find(id[i]);
      if (!v || v->gen != gen[i] || v->parent != me->id || v->done) {
        end[i] = 1;
        any = 1;
      }
    }
    unsigned long long pd = atomic_load(&me->pend);
    int sig = pd && (!me->mask || (pd & BIT(9)));
    long long left = -1;
    if (lim >= 0) {
      left = lim - (nsnow() - t0);
      if (left < 0)
        left = 0;
    }
    if (!any && !fdany && !sig && left != 0)
      me->inwait = 1;
    pthread_mutex_unlock(&mu);
    if ((any || sig) && safety)
      atomic_fetch_add(&n_lostwake, 1);
    if (any || fdany) {
      why = 1;
      break;
    }
    if (sig) {
      why = 3;
      break;
    }
    if (left == 0) {
      why = 2;
      break;
    }
    long long t = left;
    safety = 0;
    if (t < 0 || t > WS_SAFETY) {
      t = WS_SAFETY;
      safety = 1;
    }
    struct timespec ts = {(time_t)(t / 1000000000LL), (long)(t % 1000000000LL)};
    int r = ppoll(p, nf, t >= 0 ? &ts : 0, &in);
    e = errno;
    pthread_mutex_lock(&mu);
    me->inwait = 0;
    pthread_mutex_unlock(&mu);
    polled = r == 0;
    if (r != 0)
      safety = 0;
    if (r < 0 && e == EINTR) {
      atomic_fetch_add(&n_wintr, 1);
      safety = 0;
      for (int i = 0; i < nf; i++)
        p[i].revents = 0;
      continue;
    }
    if (r < 0) {
      why = 4;
      break;
    }
    if (r > 0) {
      fdany = 1;
      safety = 0;
    }
  }
  // the descriptors were not looked at (a job ended first, the time was up at the check, a signal): look once now
  if ((why == 1 || why == 2 || why == 3) && !fdany && !polled && nf > 0) {
    int r = poll(p, nf, 0);
    if (r > 0) {
      if (why == 2)
        why = 1;
    } else
      for (int i = 0; i < nf; i++)
        p[i].revents = 0;
  }
  // a signal still pending keeps the monitor in its rounds: it skipped this strand while it waited under a mask, and
  // a vp.mask(0) and a blocking read right after this return would otherwise never be poked
  if (atomic_load(&me->pend)) {
    pthread_mutex_lock(&mu);
    kickmon();
    pthread_mutex_unlock(&mu);
  }
  pthread_sigmask(SIG_SETMASK, &old, 0); // a poke still pending is taken here, by the no-op handler
  if (why == 4) {
    errno = e;
    return err(L);
  }
  // a signal the strand acts on is acted on here (raises, or queues a trap), not at the next count hook: also with
  // "ready", so a KILL under vp.mask(1) is never passed over for a ready descriptor
  if (why == 3 || atomic_load(&me->pend))
    vp_checkint(L);
  lua_newtable(L);
  for (int i = 0; i < nf; i++)
    if (p[i].revents) {
      lua_pushinteger(L, p[i].revents);
      lua_rawseti(L, -2, i + 1);
    }
  lua_newtable(L);
  for (int i = 0; i < nj; i++)
    if (end[i]) {
      lua_pushboolean(L, 1);
      lua_rawseti(L, -2, i + 1);
    }
  lua_pushstring(L, why == 1 ? "ready" : why == 2 ? "timeout" : "signal");
  return 3;
}
static int l_nonblock(lua_State *L) {
  int f = ckint(L, 1);
  return ok(L, fcntl(f, F_SETFL, fcntl(f, F_GETFL) | O_NONBLOCK));
}
static int l_counts(lua_State *L) {
  lua_newtable(L);
  lua_pushinteger(L, n_spawn);
  lua_setfield(L, -2, "spawn");
  lua_pushinteger(L, n_strand);
  lua_setfield(L, -2, "strand");
  lua_pushinteger(L, n_applet);
  lua_setfield(L, -2, "applet");
  lua_pushinteger(L, n_wait);
  lua_setfield(L, -2, "waitset");
  lua_pushinteger(L, n_wintr);
  lua_setfield(L, -2, "waitintr");
  lua_pushinteger(L, n_lostwake);
  lua_setfield(L, -2, "lostwake");
  lua_pushinteger(L, n_pokefail);
  lua_setfield(L, -2, "pokefail");
  return 1;
}
static int l_self(lua_State *L) {
  lua_pushinteger(L, vp_cur->id);
  lua_pushinteger(L, getpid());
  lua_pushinteger(L, vp_cur->tid ? vp_cur->tid : getpid());
  lua_pushinteger(L, vp_cur->parent ? vp_cur->id : getpid());
  int pp;
  pthread_mutex_lock(&mu);
  Vp *p = vp_cur->parent ? find(vp_cur->parent) : 0;
  pp = p ? psid(p) : vp_cur->parent ? getpid() : getppid();
  pthread_mutex_unlock(&mu);
  lua_pushinteger(L, pp);
  return 5;
} // id, process, thread, pid as shown (the first strand of a process is the process)
#include <pwd.h>
static int l_homedir(lua_State *L) {
  struct passwd p, *r = 0;
  char b[4096];
  if (lua_isnoneornil(L, 1) ? getpwuid_r(getuid(), &p, b, sizeof b, &r) : getpwnam_r(ckstr(L, 1), &p, b, sizeof b, &r))
    return 0;
  if (!r)
    return 0;
  lua_pushstring(L, p.pw_dir);
  return 1;
} // no name: the user's own
static int l_environ(lua_State *L) {
  lua_newtable(L);
  int i = 0;
  for (char **e = environ; *e; e++) {
    lua_pushstring(L, *e);
    lua_rawseti(L, -2, ++i);
  }
  return 1;
}
static int l_pending(lua_State *L) {
  int only = optint(L, 1, 0);
  lua_pushinteger(L, takesig(vp_cur, only ? BIT(only) : ~0ull));
  return 1;
}
/* vp.ctype([name]): set LC_CTYPE only (from the environment when name is absent); returns the locale in force */
// codeset(name): the character set of an installed locale (nil: no such locale)
static int l_codeset(lua_State *L) {
  locale_t l = newlocale(LC_CTYPE_MASK, ckstr(L, 1), (locale_t)0);
  if (!l) {
    lua_pushnil(L);
    return 1;
  }
  const char *c = nl_langinfo_l(CODESET, l);
  lua_pushstring(L, c ? c : "");
  freelocale(l);
  return 1;
}
// (the process's locale: each strand's shell asks at its start, so the same name is set once, under ctmu, and only
// asked about after; the name is copied before the lock goes, as another call may change what setlocale returned)
static pthread_mutex_t ctmu = PTHREAD_MUTEX_INITIALIZER;
static int l_ctype(lua_State *L) {
  const char *n = luaL_optstring(L, 1, "");
  static char last[256];
  static int done;
  char o[256];
  pthread_mutex_lock(&ctmu);
  const char *r = 0;
  if (!done || strcmp(last, n)) {
    r = setlocale(LC_CTYPE, n);
    if (r && strlen(n) < sizeof last) {
      done = 1;
      strcpy(last, n);
    }
  }
  if (!r)
    r = setlocale(LC_CTYPE, NULL);
  snprintf(o, sizeof o, "%s", r ? r : "C");
  pthread_mutex_unlock(&ctmu);
  lua_pushstring(L, o);
  return 1;
}
/* vp.coll(a,b,locale): strcoll under the named collation; <0, 0, >0 */
// a utility's name order: strcoll under the collating locale its environment names; byte order under C/POSIX
// locales by categories and name, made once per process and kept: a locale_t is only read, so every strand shares it
// (one cached per thread was lost with the thread: a few hundred bytes per strand that formatted or compared). Past
// the table's 32 a thread keeps its last one, freed when it needs another
static struct {
  int mask;
  char nm[128];
  locale_t x;
} lctab[32];
static pthread_mutex_t tblmu = PTHREAD_MUTEX_INITIALIZER;
static locale_t lcache(int mask, const char *n) {
  if (strlen(n) >= sizeof lctab[0].nm)
    return 0;
  locale_t x = 0;
  pthread_mutex_lock(&tblmu);
  int i = 0;
  for (; i < 32 && lctab[i].x; i++)
    if (lctab[i].mask == mask && !strcmp(lctab[i].nm, n)) {
      x = lctab[i].x;
      break;
    }
  if (!x && i < 32) {
    x = newlocale(mask, n, (locale_t)0);
    if (x) {
      lctab[i].mask = mask;
      strcpy(lctab[i].nm, n);
      lctab[i].x = x;
    }
  }
  pthread_mutex_unlock(&tblmu);
  if (x || i < 32)
    return x;
  static _Thread_local locale_t tl;
  static _Thread_local int tlm;
  static _Thread_local char tln[128];
  if (tl && tlm == mask && !strcmp(tln, n))
    return tl;
  x = newlocale(mask, n, (locale_t)0);
  if (x) {
    if (tl)
      freelocale(tl);
    tl = x;
    tlm = mask;
    strcpy(tln, n);
  }
  return x;
}
static locale_t tblocale(const char *n) {
  return lcache(LC_COLLATE_MASK | LC_CTYPE_MASK, n);
}
/* vp.wcase(s, "u"|"l"|"t" [, locale]): upper, lower or toggled case of each character under that locale's LC_CTYPE
 * (else the process's); bytes that are no character stay */
static int l_wcase(lua_State *L) {
  size_t n;
  const char *s = luaL_checklstring(L, 1, &n);
  int m = *luaL_checkstring(L, 2);
  const char *ln = luaL_optstring(L, 3, 0);
  locale_t x = ln && *ln ? tblocale(ln) : 0, old = x ? uselocale(x) : 0;
  luaL_Buffer b;
  luaL_buffinit(L, &b);
  mbstate_t st;
  memset(&st, 0, sizeof st);
  size_t i = 0;
  while (i < n) {
    wchar_t w;
    size_t k = mbrtowc(&w, s + i, n - i, &st);
    if (k == (size_t)-1 || k == (size_t)-2 || k == 0) {
      luaL_addchar(&b, s[i]);
      i++;
      memset(&st, 0, sizeof st);
      continue;
    }
    wint_t c = m == 'u' ? towupper(w) : m == 'l' ? towlower(w) : (iswupper(w) ? towlower(w) : towupper(w));
    char o[MB_LEN_MAX];
    mbstate_t so;
    memset(&so, 0, sizeof so);
    size_t e = wcrtomb(o, (wchar_t)c, &so);
    if (e == (size_t)-1)
      luaL_addlstring(&b, s + i, k);
    else
      luaL_addlstring(&b, o, e);
    i += k;
  }
  if (x)
    uselocale(old);
  luaL_pushresult(&b);
  return 1;
}
int tb_collate(const char *a, const char *b) {
  const char *n = vp_getenv("LC_ALL");
  if (!n || !*n)
    n = vp_getenv("LC_COLLATE");
  if (!n || !*n)
    n = vp_getenv("LANG");
  if (!n || !*n || !strcmp(n, "C") || !strcmp(n, "POSIX") || !strncmp(n, "C.", 2))
    return strcmp(a, b);
  locale_t x = tblocale(n);
  if (!x)
    return strcmp(a, b);
  int r = strcoll_l(a, b, x);
  return r ? r : strcmp(a, b);
}
static int l_coll(lua_State *L) {
  const char *a = luaL_checkstring(L, 1), *b = luaL_checkstring(L, 2), *n = luaL_optstring(L, 3, "C");
  locale_t x = tblocale(n);
  if (!x) {
    lua_pushinteger(L, strcmp(a, b));
    return 1;
  }
  lua_pushinteger(L, strcoll_l(a, b, x));
  return 1;
}
/* vp.strftime(fmt,t[,zone[,locale]]): C strftime in local time (bash's %(fmt)T: every specifier the C library knows);
   with a zone (a TZ value, or false for TZ unset) in that zone instead of the process's (core/tz.c), %s then from t
   itself (the C library's %s goes through mktime in the process's zone); names and %c/%x/%X in the LC_TIME of the
   locale named (each thread keeps the last one it made), else C */
#include "tz.h"
static _Thread_local char timename[128]; // the last name that made a locale, in this thread
static int l_strftime(lua_State *L) {
  const char *ln = luaL_optstring(L, 4, 0);
  locale_t lx = 0;
  if (ln && *ln && strlen(ln) < sizeof timename) {
    lx = lcache(LC_TIME_MASK | LC_CTYPE_MASK, ln);
    /* a name no locale has: bash keeps the one it had (the last good one here, else the startup one) */
    if (lx)
      strcpy(timename, ln);
    else
      lx = lcache(LC_TIME_MASK | LC_CTYPE_MASK, *timename ? timename : "");
  }
  const char *f = luaL_checkstring(L, 1);
  time_t t = (time_t)luaL_checkinteger(L, 2);
  struct tm tm;
  int zoned = !lua_isnoneornil(L, 3);
  if (zoned ? tz_local(lua_isstring(L, 3) ? lua_tostring(L, 3) : NULL, t, &tm) : !localtm(&t, &tm)) {
    lua_pushstring(L, "");
    return 1;
  }
  /* %s (with any flags or width) is t itself in a job's zone: the C library's goes through mktime in the process's */
  if (zoned && strchr(f, 's')) {
    char *g = dsh_strftime_epoch(f, (long long)t, 0);
    if (!g)
      return luaL_error(L, "out of memory");
    lua_pushstring(L, g);
    free(g);
    f = lua_tostring(L, -1);
  }
  if (!*f) {
    lua_pushstring(L, "");
    return 1;
  }
  const char *f2 = lua_pushfstring(L, "%s ", f);
  size_t n = 256;
  for (;;) {
    char *b = malloc(n + 1);
    if (!b)
      return luaL_error(L, "out of memory");
    b[0] = 'x';
    b[1] = 0; /* f2: a trailing space tells an empty result from a short buffer */
    size_t r = lx ? strftime_l(b, n, f2, &tm, lx) : strftime(b, n, f2, &tm);
    if (r) {
      lua_pushlstring(L, b, r - 1);
      free(b);
      return 1;
    }
    free(b);
    if (n >= 65536) {
      lua_pushstring(L, "");
      return 1;
    }
    n *= 4;
  }
}
/* vp.cfmt(spec,v): one printf conversion through C snprintf (any width or precision); spec checked by the caller.
   An integer conversion takes a Lua integer, a floating one a number */
/* ldfmt(spec, text): text read by strtold and formatted as a long double (printf's floating conversions, as bash
   does them); second result: the value was out of range (ERANGE) */
/* the LC_NUMERIC locale a shell's printf formats in, by name (nil or "": the process's), kept once made */
static locale_t numloc(lua_State *L, int i) {
  const char *nm = luaL_optstring(L, i, "");
  return *nm ? lcache(LC_NUMERIC_MASK, nm) : (locale_t)0;
}
/* radix(locale): that locale's decimal point */
static int l_radix(lua_State *L) {
  locale_t lc = numloc(L, 1);
  lua_pushstring(L, lc ? nl_langinfo_l(RADIXCHAR, lc) : ".");
  return 1;
}
/* wprint(code, locale): whether the character prints in that LC_CTYPE (iswprint), the locale kept once made */
static int l_wprint(lua_State *L) {
  lua_Integer c = luaL_checkinteger(L, 1);
  const char *nm = luaL_checkstring(L, 2);
  locale_t lc = lcache(LC_CTYPE_MASK, nm);
  if (!lc) {
    lua_pushnil(L);
    return 1;
  }
  lua_pushboolean(L, iswprint_l((wint_t)c, lc));
  return 1;
}
/* ldfmt and cfmt: the format is made, and the result's room taken, as Lua strings (no stack array sized by the
   spec, no allocation outside the state's accounting); the locale is switched only around the C calls, so that no
   Lua error (out of memory) leaves it switched */
static int l_ldfmt(lua_State *L) {
  const char *sp = luaL_checkstring(L, 1);
  const char *t = luaL_checkstring(L, 2);
  size_t k = strlen(sp);
  if (!k || !strchr("eEfFgGaA", sp[k - 1]))
    return luaL_error(L, "ldfmt: bad conversion");
  luaL_Buffer fb;
  luaL_buffinit(L, &fb);
  luaL_addlstring(&fb, sp, k - 1);
  luaL_addchar(&fb, 'L');
  luaL_addchar(&fb, sp[k - 1]);
  luaL_pushresult(&fb);
  const char *f2 = lua_tostring(L, -1);
  if (!f2)
    return 0;
  locale_t lc = numloc(L, 3), olc = lc ? uselocale(lc) : (locale_t)0;
  errno = 0;
  long double v = strtold(t, 0);
  int er = errno == ERANGE;
  int n = snprintf(0, 0, f2, v);
  if (lc)
    uselocale(olc);
  if (n < 0) {
    errno = EOVERFLOW;
    return err(L);
  }
  luaL_Buffer b;
  char *o = luaL_buffinitsize(L, &b, (size_t)n + 1);
  if (lc)
    olc = uselocale(lc);
  snprintf(o, (size_t)n + 1, f2, v);
  if (lc)
    uselocale(olc);
  luaL_pushresultsize(&b, (size_t)n);
  lua_pushboolean(L, er);
  return 2;
}
/* vp.strerror(n): the text of an error number, glibc's on every C library (core/compat.c, linked over strerror) */
static int l_strerror(lua_State *L) {
  lua_pushstring(L, strerror((int)luaL_checkinteger(L, 1)));
  return 1;
}
/* (the arguments checked before the locale is switched: an error raised in between would leave it switched; %a and %A
   through dialectsh's own formatter, glibc's form on every C library) */
static int l_cfmt(lua_State *L) {
  const char *sp = luaL_checkstring(L, 1);
  size_t k = strlen(sp);
  char c = k ? sp[k - 1] : 0;
  if (!k || !strchr("diouxXceEfFgGaA", c))
    return luaL_error(L, "cfmt: bad conversion");
  int in = strchr("diouxXc", c) != 0, ha = c == 'a' || c == 'A';
  long long iv = 0;
  double dv = 0;
  if (in)
    iv = (long long)luaL_checkinteger(L, 2);
  else
    dv = luaL_checknumber(L, 2);
  const char *f2 = sp;
  if (in) {
    luaL_Buffer fb;
    luaL_buffinit(L, &fb);
    luaL_addlstring(&fb, sp, k - 1);
    luaL_addstring(&fb, "ll");
    luaL_addchar(&fb, c);
    luaL_pushresult(&fb);
    f2 = lua_tostring(L, -1);
    if (!f2)
      return 0;
  }
  locale_t lc = numloc(L, 3), olc = lc ? uselocale(lc) : (locale_t)0;
  int n = in ? snprintf(0, 0, f2, iv) : ha ? dsh_fmt_a(0, 0, sp, dv) : snprintf(0, 0, f2, dv);
  if (lc)
    uselocale(olc);
  if (n < 0) {
    errno = EOVERFLOW;
    return err(L);
  }
  luaL_Buffer b;
  char *o = luaL_buffinitsize(L, &b, (size_t)n + 1);
  if (lc)
    olc = uselocale(lc);
  if (in)
    snprintf(o, (size_t)n + 1, f2, iv);
  else if (ha)
    dsh_fmt_a(o, (size_t)n + 1, sp, dv);
  else
    snprintf(o, (size_t)n + 1, f2, dv);
  if (lc)
    uselocale(olc);
  luaL_pushresultsize(&b, (size_t)n);
  return 1;
}
// the library (spec/01-architecture.md "The library"): every file of it is read here, and nowhere else. A development
// build reads the files under libdir (DSH_LIB, else ../lib beside the binary), so an edit takes effect at once; a
// release build (build.sh DSH_RELEASE=1) reads only the copy inside itself (core/embed.lst, core/mkembed.lua) under
// LIBROOT, a path no file can have, and never looks at DSH_LIB: its runtime is part of the binary
#ifndef DSH_RELEASE
#define DSH_RELEASE 0
#endif
#define LIBROOT "/dev/null/dialectsh/lib"
static char *slurp(const char *p, size_t *n);
// path -> its name below the library root (libdir, LIBROOT in a release build) in nm, with . and .. resolved by name;
// -1 outside the library (not below the root, or above it). *dir: it ends in / or a . or .. name, so it can name only
// a directory. Both builds read through it, so a name means the same in both, and neither reads a file outside the
// library
static int libname(const char *p, char *nm, size_t cap, int *dir) {
  const char *r = libdir_();
  size_t k = strlen(r), o = 0;
  while (k && r[k - 1] == '/')
    k--;
  if (strncmp(p, r, k) || (p[k] && p[k] != '/'))
    return -1;
  p += k;
  *dir = 0;
  while (*p) {
    while (*p == '/')
      p++;
    if (!*p) {
      *dir = 1;
      break;
    }
    const char *e = p;
    while (*e && *e != '/')
      e++;
    size_t l = (size_t)(e - p);
    *dir = l <= 2 && p[0] == '.' && (l == 1 || p[1] == '.');
    if (l == 2 && *dir) {
      size_t s = o;
      while (s > 0 && nm[s - 1] != '/')
        s--;
      if (o > s && !(o - s == 2 && nm[s] == '.' && nm[s + 1] == '.'))
        o = s > 0 ? s - 1 : 0;
      else {
        if (o + 4 > cap)
          return -1;
        if (o)
          nm[o++] = '/';
        nm[o++] = '.';
        nm[o++] = '.';
      }
    } else if (!*dir) {
      if (o + l + 2 > cap)
        return -1;
      if (o)
        nm[o++] = '/';
      memcpy(nm + o, p, l);
      o += l;
    }
    p = e;
  }
  nm[o] = 0;
  return o >= 2 && nm[0] == '.' && nm[1] == '.' && (o == 2 || nm[2] == '/') ? -1 : 0;
}
#if DSH_RELEASE
#define ZSTD_STATIC_LINKING_ONLY
#include <zstd.h>
#include <zstd_errors.h>
// made by core/mkembed.lua: string literals of at most 4095 bytes (chunks), listed in order in dsh_libchunk: first
// the dictionary's (dsh_libdictn of them), then each file's (first, nchunk). A file's first chunk starts with its
// name (nlen bytes); its bytes are one zstd frame against the dictionary (zlen, the stored length), or as they are
// (zlen 0: DSH_EMBEDZ=0, or not smaller)
struct dsh_libchunk {
  const char *p;
  unsigned n;
};
struct dsh_libent {
  unsigned first, nchunk, nlen, len, zlen;
};
extern const struct dsh_libchunk dsh_libchunk[];
extern const unsigned dsh_libdictlen, dsh_libdictn;
extern const struct dsh_libent dsh_libindex[];
extern const unsigned dsh_libcount;
#define LIBNAME(i) (dsh_libchunk[dsh_libindex[i].first].p)
static int libcmp(const char *a, size_t la, unsigned i) {
  size_t lb = dsh_libindex[i].nlen;
  int r = memcmp(a, LIBNAME(i), la < lb ? la : lb);
  return r ? r : la < lb ? -1 : la > lb;
}
// the index entry of a name, or -1
static int libat(const char *nm) {
  size_t l = strlen(nm);
  unsigned a = 0, b = dsh_libcount;
  while (a < b) {
    unsigned m = a + (b - a) / 2;
    int r = libcmp(nm, l, m);
    if (!r)
      return (int)m;
    if (r < 0)
      b = m;
    else
      a = m + 1;
  }
  return -1;
}
// whether a name is a directory: some file's name is it, a / and more
static int libisdir(const char *nm) {
  size_t l = strlen(nm);
  if (!l)
    return 1;
  for (unsigned i = 0; i < dsh_libcount; i++) {
    const char *q = LIBNAME(i);
    if (dsh_libindex[i].nlen > l && q[l] == '/' && !memcmp(q, nm, l))
      return 1;
  }
  return 0;
}
// the index entry of a library file, or -1 and errno as the file system would set it
static int libfind(const char *p) {
  char nm[PATH_MAX];
  int dir;
  if (libname(p, nm, sizeof nm, &dir)) {
    errno = ENOENT;
    return -1;
  }
  int i = libat(nm);
  if (i >= 0 && !dir)
    return i;
  errno = i >= 0 ? ENOTDIR : libisdir(nm) ? EISDIR : ENOENT;
  return -1;
}
// the dictionary, made on the first read of a compressed file and kept for the process (its chunks put together once,
// copied into the DDict and let go; threads share the DDict, read only); a failure (no memory) leaves it to the next
// read
static _Atomic(ZSTD_DDict *) libdd;
static pthread_mutex_t libddmu = PTHREAD_MUTEX_INITIALIZER;
static const ZSTD_DDict *libddict(void) {
  ZSTD_DDict *d = atomic_load(&libdd);
  if (d)
    return d;
  pthread_mutex_lock(&libddmu);
  d = atomic_load(&libdd);
  if (!d) {
    char *b = malloc(dsh_libdictlen + 1);
    if (b) {
      size_t o = 0;
      for (unsigned k = 0; k < dsh_libdictn; k++) {
        memcpy(b + o, dsh_libchunk[k].p, dsh_libchunk[k].n);
        o += dsh_libchunk[k].n;
      }
      d = o == dsh_libdictlen ? ZSTD_createDDict(b, o) : 0;
      free(b);
      atomic_store(&libdd, d);
    }
  }
  pthread_mutex_unlock(&libddmu);
  return d;
}
// a file's bytes into b (len+1 bytes): its chunks fed one after another to the decompressor, or copied when stored.
// 0, or an errno
static int libunpack(const struct dsh_libent *e, char *b) {
  const struct dsh_libchunk *c = dsh_libchunk + e->first;
  if (!e->zlen) {
    size_t o = 0;
    for (unsigned k = 0; k < e->nchunk; k++) {
      size_t s = k ? 0 : e->nlen, l = c[k].n - s;
      if (o + l > e->len)
        return EIO;
      memcpy(b + o, c[k].p + s, l);
      o += l;
    }
    return o == e->len ? 0 : EIO;
  }
  const ZSTD_DDict *dd = libddict();
  if (!dd)
    return ENOMEM;
  ZSTD_DCtx *dc = ZSTD_createDCtx();
  if (!dc)
    return ENOMEM;
  // the whole output is one buffer that stays put, so zstd writes into it and keeps no window of its own
  size_t r = ZSTD_DCtx_refDDict(dc, dd);
  if (!ZSTD_isError(r))
    r = ZSTD_DCtx_setParameter(dc, ZSTD_d_stableOutBuffer, 1);
  ZSTD_outBuffer ob = {b, (size_t)e->len + 1, 0};
  int bad = 0;
  // r is 0 once the frame has ended: input after that, or output past len (the buffer full), is a bad file
  for (unsigned k = 0; k < e->nchunk && !ZSTD_isError(r) && !bad; k++) {
    size_t s = k ? 0 : e->nlen;
    ZSTD_inBuffer ib = {c[k].p + s, c[k].n - s, 0};
    while (ib.pos < ib.size) {
      r = ZSTD_decompressStream(dc, &ob, &ib);
      if (ZSTD_isError(r) || !r || ob.pos == ob.size)
        break;
    }
    if (!ZSTD_isError(r) && (ob.pos == ob.size || (!r && (ib.pos < ib.size || k + 1 < e->nchunk))))
      bad = 1;
  }
  ZSTD_freeDCtx(dc);
  if (ZSTD_isError(r))
    return ZSTD_getErrorCode(r) == ZSTD_error_memory_allocation ? ENOMEM : EIO;
  return !bad && r == 0 && ob.pos == e->len ? 0 : EIO;
}
#else
// the file on disk a library name is (a trailing / kept, so a file named as a directory fails), or -1 outside the
// library
static int libpath(const char *p, char *f, size_t cap) {
  char nm[PATH_MAX];
  int dir;
  if (libname(p, nm, sizeof nm, &dir)) {
    errno = ENOENT;
    return -1;
  }
  const char *r = libdir_();
  size_t k = strlen(r);
  while (k && r[k - 1] == '/')
    k--;
  int n = snprintf(f, cap, "%.*s/%s%s", (int)k, r, nm, dir && *nm ? "/" : "");
  if (n < 0 || (size_t)n >= cap) {
    errno = ENAMETOOLONG;
    return -1;
  }
  return 0;
}
#endif
// a library file's bytes: *own is what to free (0 for a file stored as it is); 0 and errno when there is none. An
// embedded file is decompressed into a buffer of its own on each read, with a context of its own, so the helper
// threads may read at the same time
static const char *libget(const char *p, size_t *n, char **own) {
  *own = 0;
#if DSH_RELEASE
  int i = libfind(p);
  if (i < 0)
    return 0;
  const struct dsh_libent *e = &dsh_libindex[i];
  *n = e->len;
  // stored in one chunk: read in place
  if (!e->zlen && e->nchunk == 1)
    return dsh_libchunk[e->first].p + e->nlen;
  char *b = malloc((size_t)e->len + 1);
  if (!b) {
    errno = ENOMEM;
    return 0;
  }
  int er = libunpack(e, b);
  if (er) {
    free(b);
    errno = er;
    return 0;
  }
  *own = b;
  return b;
#else
  // (slurp refuses what is not a regular file: here, a directory)
  char f[PATH_MAX];
  if (libpath(p, f, sizeof f))
    return 0;
  char *b = slurp(f, n);
  if (!b && errno == EINVAL)
    errno = EISDIR;
  *own = b;
  return b;
#endif
}
// whether a library file is there, without reading it
static int libhas(const char *p) {
#if DSH_RELEASE
  return libfind(p) >= 0;
#else
  char f[PATH_MAX];
  struct stat st;
  return !libpath(p, f, sizeof f) && stat(f, &st) == 0 && S_ISREG(st.st_mode) && access(f, R_OK) == 0;
#endif
}
// (a library file that could not be read for want of memory is a memory error, as one in Lua: never "cannot open")
static int libfail(lua_State *L, const char *p) {
  int e = errno;
  if (e == ENOMEM) {
    lua_pushliteral(L, "not enough memory");
    return lua_error(L);
  }
  luaL_pushfail(L);
  lua_pushfstring(L, "cannot open %s: %s", p, strerror(e));
  return 2;
}
// what a seam call holds while it makes Lua values (a malloc'd file, an open directory): a memory error there leaves
// it to the collector, not leaked
typedef struct {
  void *p;
  int dir;
} Libheld;
static int libheld_gc(lua_State *L) {
  Libheld *h = lua_touserdata(L, 1);
  if (h->p) {
    if (h->dir)
      closedir(h->p);
    else
      free(h->p);
    h->p = 0;
  }
  return 0;
}
static Libheld *libhold(lua_State *L) {
  Libheld *h = lua_newuserdatauv(L, sizeof *h, 0);
  h->p = 0;
  h->dir = 0;
  if (luaL_newmetatable(L, "dsh.libheld")) {
    lua_pushcfunction(L, libheld_gc);
    lua_setfield(L, -2, "__gc");
  }
  lua_setmetatable(L, -2);
  return h;
}
// vp.libread(path) -> the bytes of a library file, or nil, message
static int l_libread(lua_State *L) {
  const char *p = ckstr(L, 1);
  Libheld *h = libhold(L);
  size_t n;
  char *own;
  const char *s = libget(p, &n, &own);
  h->p = own;
  if (!s)
    return libfail(L, p);
  lua_pushlstring(L, s, n);
  h->p = 0;
  free(own);
  return 1;
}
// vp.libload(path [, env]) -> what loadfile(path, "t", env) gives, for a library file
static int l_libload(lua_State *L) {
  const char *p = ckstr(L, 1);
  int env = !lua_isnoneornil(L, 2);
  Libheld *h = libhold(L);
  const char *cn = lua_pushfstring(L, "@%s", p);
  size_t n;
  char *own;
  const char *s = libget(p, &n, &own);
  h->p = own;
  if (!s)
    return libfail(L, p);
  int r = luaL_loadbufferx(L, s, n, cn, "t");
  h->p = 0;
  free(own);
  if (r != LUA_OK) {
    luaL_pushfail(L);
    lua_insert(L, -2);
    return 2;
  }
  if (env) {
    lua_pushvalue(L, 2);
    if (!lua_setupvalue(L, -2, 1))
      lua_pop(L, 1);
  }
  return 1;
}
// vp.liblist(dir) -> the names in a directory of the library (no order, no . or ..), or nil, message
static int l_liblist(lua_State *L) {
  const char *d = ckstr(L, 1);
  int k = 0;
#if DSH_RELEASE
  char nm[PATH_MAX];
  int dir;
  if (libname(d, nm, sizeof nm, &dir)) {
    errno = ENOENT;
    return libfail(L, d);
  }
  if (libat(nm) >= 0) {
    errno = ENOTDIR;
    return libfail(L, d);
  }
  size_t l = strlen(nm);
  lua_newtable(L);
  for (unsigned i = 0; i < dsh_libcount; i++) {
    const char *q = LIBNAME(i);
    size_t ql = dsh_libindex[i].nlen;
    if (l && (ql <= l + 1 || memcmp(q, nm, l) || q[l] != '/'))
      continue;
    if (l) {
      q += l + 1;
      ql -= l + 1;
    }
    const char *sl = memchr(q, '/', ql);
    // a subdirectory: its name once (its files are together, in byte order); not .., the way up to the scripts beside
    // lib
    if (sl) {
      ql = (size_t)(sl - q);
      if (ql == 2 && q[0] == '.' && q[1] == '.')
        continue;
      lua_rawgeti(L, -1, k);
      int dup = k && lua_rawlen(L, -1) == ql && !memcmp(lua_tostring(L, -1), q, ql);
      lua_pop(L, 1);
      if (dup)
        continue;
    }
    lua_pushlstring(L, q, ql);
    lua_rawseti(L, -2, ++k);
  }
  if (!k) {
    lua_pop(L, 1);
    errno = ENOENT;
    return libfail(L, d);
  }
#else
  char f[PATH_MAX];
  if (libpath(d, f, sizeof f))
    return libfail(L, d);
  Libheld *h = libhold(L);
  DIR *D = opendir(f);
  struct dirent *e;
  if (!D)
    return libfail(L, d);
  h->p = D;
  h->dir = 1;
  lua_newtable(L);
  while ((e = readdir(D)))
    if (strcmp(e->d_name, ".") && strcmp(e->d_name, "..")) {
      lua_pushstring(L, e->d_name);
      lua_rawseti(L, -2, ++k);
    }
  h->p = 0;
  closedir(D);
#endif
  return 1;
}
// vp.libhas(path) -> whether a library file is there (no read)
static int l_libhas(lua_State *L) {
  lua_pushboolean(L, libhas(ckstr(L, 1)));
  return 1;
}
// vp.libembedded() -> whether the library is the copy inside the binary (a release build)
static int l_libembedded(lua_State *L) {
  lua_pushboolean(L, DSH_RELEASE);
  return 1;
}
static int l_ccalls(lua_State *L);
static const luaL_Reg F[] = {{"settle", l_settle},
                             {"ccalls", l_ccalls},
                             {"strftime", l_strftime},
                             {"cfmt", l_cfmt},
                             {"strerror", l_strerror},
                             {"ldfmt", l_ldfmt},
                             {"radix", l_radix},
                             {"wprint", l_wprint},
                             {"coll", l_coll},
                             {"ctype", l_ctype},
                             {"codeset", l_codeset},
                             {"wcase", l_wcase},
                             {"pipe", l_pipe},
                             {"utilproc", l_utilproc},
                             {"save", l_save},
                             {"hide", l_hide},
                             {"dup2", l_dup2},
                             {"close", l_close},
                             {"intern", l_intern},
                             {"code", l_code},
                             {"tbopts", l_tbopts},
                             {"dropstd", l_dropstd},
                             {"open", l_openf},
                             {"adopt", l_adopt},
                             {"writesome", l_writesome},
                             {"trapmask", l_trapmask},
                             {"ignored", l_ignored},
                             {"waitany", l_waitany},
                             {"realpath", l_realpath},
                             {"read", l_read},
                             {"seek", l_seek},
                             {"readline", l_readline},
                             {"readdelim", l_readdelim},
                             {"write", l_write},
                             {"chdir", l_chdir},
                             {"textfd", l_textfd},
                             {"cwdfd", l_cwdfd},
                             {"fchdir", l_fchdir},
                             {"getcwd", l_getcwd},
                             {"umask", l_umask},
                             {"strand", l_strand},
                             {"unreserve", l_unreserve},
                             {"applet", l_applet},
                             {"isapplet", l_isapplet},
                             {"wait", l_wait},
                             {"childenv", l_childenv},
                             {"spawn", l_spawn},
                             {"execve", l_execve},
                             {"rlimit", l_rlimit},
                             {"limited", l_limited},
                             {"rlapply", l_rlapply},
                             {"started", l_started},
                             {"chunk", l_chunk},
                             {"sha256", l_sha256},
                             {"xxh64", l_xxh64},
                             {"ccmem", l_ccmem},
                             {"ccdir", l_ccdir},
                             {"ccread", l_ccread},
                             {"ccwrite", l_ccwrite},
                             {"kill", l_kill},
                             {"stat", l_stat},
                             {"access", l_access},
                             {"isatty", l_isatty},
                             {"isnetconn", l_isnetconn},
                             {"fnmatch", l_fnmatch},
                             {"regex", l_regex},
                             {"readdir", l_readdir},
                             {"rusage", l_rusage},
                             {"glob", l_glob},
                             {"now", l_now},
                             {"wall", l_wall},
                             {"localoff", l_localoff},
                             {"realtrap", l_realtrap},
                             {"sleep", l_sleep},
                             {"poll", l_poll},
                             {"waitset", l_waitset},
                             {"nonblock", l_nonblock},
                             {"counts", l_counts},
                             {"self", l_self},
                             {"environ", l_environ},
                             {"homedir", l_homedir},
                             {"pending", l_pending},
                             {"died", l_died},
                             {"cancelkids", l_cancelkids},
                             {"kids", l_kids},
                             {"procs", l_procs},
                             {"go", l_go},
                             {"setname", l_setname},
                             {"startign", l_startign},
                             {"scope", l_scope},
                             {"scopekill", l_scopekill},
                             {"scopelive", l_scopelive},
                             {"mask", l_mask},
                             {"jobctl", l_jobctl},
                             {"nounshare", l_nounshare},
                             {"inttime", l_inttime},
                             {"untrusted", l_untrusted},
                             {"termfg", l_termfg},
                             {"stopped", l_stopped},
                             {"daemon", l_daemon},
                             {"drain", l_drain},
                             {"openrec", l_openrec},
                             {"lexreal", l_lexreal},
                             {"openat", l_openat},
                             {"tmpopen", l_tmpopen},
                             {"startonly", l_startonly},
                             {"strandlimit", l_strandlimit},
                             {"strandcount", l_strandcount},
                             {"memlimit", l_memlimit},
                             {"memforce", l_memforce},
                             {"memwhy", l_memwhy},
                             {"memout", l_memout},
                             {"acct3", l_acct3},
                             {"membudget", l_membudget},
                             {"memheld", l_memheld},
                             {"inet", l_inet},
                             {"openheld", l_openheld},
                             {"execrec", l_execrec},
                             {"reopen", l_reopen},
                             {"libread", l_libread},
                             {"libload", l_libload},
                             {"liblist", l_liblist},
                             {"libhas", l_libhas},
                             {"libembedded", l_libembedded},
                             {"takeheld", l_takeheld},
                             {"applets", l_applets},
                             {0, 0}};
static int l_open(lua_State *L) {
  luaL_newlib(L, F);
  lua_pushlightuserdata(L, &vp_missing);
  lua_setfield(L, -2, "MISSING");
  lua_pushboolean(L, GLOBDOT);
  lua_setfield(L, -2, "GLOBDOT");
  lua_pushcfunction(L, l_xtype);
  lua_setfield(L, -2, "xtype");
  return 1;
}
// applet -> shell re-entry: awk system()/popen run a strand, not /bin/sh. State = env only (as sh -c would see).
// what sub() and vp_spawnv() hand the strand, made protected: without memory for it the launch fails (-1, ENOMEM)
typedef struct {
  const char *cmd;
  char **a;
  int fd, rep, in, out;
} Sa;
static int subargs(lua_State *L) {
  Sa *x = lua_touserdata(L, 1);
  lua_pop(L, 1);
  int i = 0;
  lua_createtable(L, 0, 6);
  lua_newtable(L);
  for (char **e = vp_environ(); *e; e++) {
    lua_pushstring(L, *e);
    lua_rawseti(L, -2, ++i);
  }
  lua_setfield(L, -2, "env");
  if (x->cmd) {
    if (x->rep >= 0) {
      lua_pushinteger(L, x->fd);
      lua_setfield(L, -2, "fd");
      lua_pushinteger(L, x->rep);
      lua_setfield(L, -2, "rep");
    }
    lua_pushstring(L, x->cmd);
    lua_setfield(L, -2, "cmd");
    return 1;
  }
  lua_newtable(L);
  for (i = 0; x->a[i]; i++) {
    lua_pushstring(L, x->a[i]);
    lua_rawseti(L, -2, i + 1);
  }
  lua_setfield(L, -2, "argv");
  if (x->in != 0) {
    lua_pushinteger(L, x->in);
    lua_setfield(L, -2, "in_");
  }
  if (x->out != 1) {
    lua_pushinteger(L, x->out);
    lua_setfield(L, -2, "out");
  }
  return 1;
}
static int shstrand(Sa *x) {
  lua_State *L = luaL_newstate();
  if (L) {
    lua_pushcfunction(L, subargs);
    lua_pushlightuserdata(L, x);
    if (lua_pcall(L, 1, 1, 0)) {
      lua_close(L);
      L = 0;
    }
  }
  if (!L) {
    errno = ENOMEM;
    return -1;
  }
  Vp *v = vnew(K_STRAND);
  if (v && !(v->code = strdup("@sh"))) {
    pthread_mutex_lock(&mu);
    reap_locked(v);
    pthread_mutex_unlock(&mu);
    v = 0;
  }
  if (!v) {
    lua_close(L);
    errno = ENOMEM;
    return -1;
  }
  v->codelen = 3;
  v->PL = L;
  v->pidx = 1;
  n_strand++;
  int r = startstrand(v);
  int id = r ? -1 : lastid;
  lua_close(L);
  if (r)
    errno = r;
  return id;
}
static int sub(const char *cmd, int fd, int rep) {
  Sa x = {cmd, 0, fd, rep, 0, 1};
  return shstrand(&x);
} // run `cmd` in a fresh shell strand with fd `fd` at number rep
int vp_waitid(int id) {
  int r;
  while ((r = vwait(id, 0)) == -3)
    vp_poll();
  return r < 0 ? 127 : r;
}
int vp_spawnv(char **a, int in, int out) {
  Sa x = {0, a, 0, -1, in, out};
  return shstrand(&x);
}
// as vp_spawnv, with the caller's own ends of its pipes kept from the strand (as vp_popen does): a utility's child
// (tar -z's gzip) must not hold the write end of its own input, or it never sees the end
int vp_spawnv_keep(char **a, int in, int out, int k1, int k2) {
  if (k1 >= 0)
    addint(k1);
  if (k2 >= 0)
    addint(k2);
  int id = vp_spawnv(a, in, out);
  if (k1 >= 0)
    delint(k1);
  if (k2 >= 0)
    delint(k2);
  return id;
}
int vp_system(const char *c) {
  vp_fflush(0);
  int id = sub(c, -1, -1);
  int r = id < 0 ? 127 : vp_waitid(id);
  return r << 8;
}
FILE *vp_popen(const char *c, const char *m) {
  int p[2];
  if (pipe2(p, O_CLOEXEC))
    return 0;
  vp_fflush(0);
  int rd = *m == 'r';
  int mine = p[!rd], their = p[rd];
  addint(mine);
  int id = sub(c, their, rd ? 1 : 0);
  close(their);
  // mine stays internal while the stream is open: a second popen's strand must not hold it, or the first command never
  // sees the end (awk with two output pipes)
  if (id < 0) {
    delint(mine);
    close(mine);
    errno = lasterr;
    return 0;
  }
  FILE *f = fdopen(mine, m);
  if (!f) {
    delint(mine);
    close(mine);
  } else if (own(f, dropfile, id)) {
    delint(mine);
    fclose(f);
    f = 0;
  }
  if (!f) {
    int e = errno;
    vwait(id, 0);
    errno = e;
  }
  return f;
}
int vp_pclose(FILE *f) {
  int id;
  if (!disown(f, &id)) {
    errno = ECHILD;
    return -1;
  }
  delint(fileno(f));
  fclose(f);
  return vp_waitid(id) << 8;
}
static void onwake(int s) {
  (void)s;
}
// synchronous EPIPE in an applet: die like SIGPIPE does. Raised by write(2) on the applet's own thread only.
// Not inside a masked section (a policy hook's Lua, which may write to a broken stderr): leaving it by longjmp would
// keep stdio's stderr lock and the Lua state; the write fails with EPIPE there instead
static void onpipe(int s, siginfo_t *si, void *u) {
  if (si && si->si_pid != getpid()) {
    onreal(s, si, u);
    return;
  } /* sent from outside, not our own write: a signal for the shell (L14) */
  Vp *v = vp_cur;
  if (v && v->kind == K_APPLET && !v->closing && !v->mask && !(v->trapmask >> SIGPIPE & 1)) {
    v->closing = 1;
    v->status = 141;
    v->sigd = SIGPIPE;
    longjmp(v->jb, 1);
  }
}
static char *slurp(const char *p, size_t *n) { // a whole regular file, or nothing
  int fd = open(p, O_RDONLY | O_CLOEXEC | O_NONBLOCK);
  struct stat s;
  if (fd < 0)
    return 0;
  if (fstat(fd, &s) || !S_ISREG(s.st_mode)) {
    close(fd);
    errno = EINVAL;
    return 0;
  }
  char *b = malloc((size_t)s.st_size + 1);
  size_t k = 0;
  ssize_t r = 0;
  if (b)
    while (k < (size_t)s.st_size && ((r = read(fd, b + k, s.st_size - k)) > 0 || (r < 0 && errno == EINTR)))
      if (r > 0)
        k += r;
  int e = errno;
  close(fd);
  if (!b || k != (size_t)s.st_size) {
    free(b);
    errno = !b ? ENOMEM : r < 0 ? e : EIO;
    return 0;
  }
  *n = k;
  return b;
} // (no memory for it: ENOMEM, not EIO)
// no memory while the shell starts (the runtime compiled, the first state made): said plainly, status 2 (bash's
// xmalloc failure), never a crash or an internal error (W7-43: ulimit -v about 20 MiB)
static _Noreturn void startnomem(void) {
  static const char e[] = "dialectsh: not enough memory\n";
  ssize_t w = write(2, e, sizeof e - 1);
  (void)w;
  _exit(2);
}
static char *dbuf;
static size_t dcap;
static int dumper(lua_State *L, const void *p, size_t n, void *u) {
  (void)L;
  (void)u;
  if (bootlen + n > dcap) {
    size_t c = dcap ? dcap : 65536;
    while (c < bootlen + n)
      c *= 2;
    char *q = realloc(dbuf, c);
    if (!q)
      return 1;
    dbuf = q;
    dcap = c;
  }
  memcpy(dbuf + bootlen, p, n);
  bootlen += n;
  return 0;
}
static const char *libdir_(void) {
  return libdir ? libdir : ".";
}
// the runtime is compiled once per process, when the first Lua state is made: a plain `--applet` never needs it
static void loadboot(void) {
  if (boot)
    return; /* a child strand got its parent's */
  char pb[4096];
  snprintf(pb, sizeof pb, "%s/runtime.lua", libdir_());
  size_t n;
  char *own;
  const char *src = libget(pb, &n, &own);
  if (!src) {
    if (errno == ENOMEM)
      startnomem();
    perror(pb);
    _exit(2);
  }
  lua_State *T = luaL_newstate();
  if (!T)
    startnomem();
  int e = luaL_loadbuffer(T, src, n, "@runtime.lua");
  if (e == LUA_ERRMEM)
    startnomem();
  if (e) {
    fprintf(stderr, "%s\n", lua_tostring(T, -1));
    _exit(2);
  }
  bootlen = 0;
  if (lua_dump(T, dumper, 0, 0))
    startnomem();
  boot = dbuf;
  lua_close(T);
  free(own);
}
static void needboot(void) {
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  pthread_once(&once, loadboot);
}
// start-up of the bash dialect: its library files are compiled to bytecode on helper threads (bare Lua states)
// while the main thread compiles and runs the runtime; libload (vp.chunk) waits for one still being made. In
// memory only, as libload's own; a file that fails is left to libload, which reports it. Some 40% of `bash -c :`
typedef struct {
  char *b;
  size_t n;
} Dbuf;
static int dwrite(lua_State *L, const void *p, size_t n, void *u) {
  (void)L;
  Dbuf *d = u;
  char *q = realloc(d->b, d->n + n);
  if (!q)
    return 1;
  d->b = q;
  memcpy(q + d->n, p, n);
  d->n += n;
  return 0;
}
// (its own fd table: the library files it opens in a development build never take a number the script is using)
static void *precomp(void *a) {
  const char *const *fs = a;
  if (!unshare(CLONE_FILES))
    closefds(0u, ~0u);
  lua_State *T = luaL_newstate();
  for (; *fs; fs++) {
    char pth[PATH_MAX];
    snprintf(pth, sizeof pth, "%s/%s", libdir_(), *fs);
    Dbuf d = {0, 0};
    size_t sn;
    char *own;
    const char *src = T ? libget(pth, &sn, &own) : 0;
    char cn[PATH_MAX + 1];
    snprintf(cn, sizeof cn, "@%s", pth);
    if (!src || luaL_loadbufferx(T, src, sn, cn, "t") || lua_dump(T, dwrite, &d, 0)) {
      free(d.b);
      d.b = 0;
    }
    if (src)
      free(own);
    if (T)
      lua_settop(T, 0);
    pthread_mutex_lock(&chmu);
    for (int i = 0; i < nchk; i++)
      if (!strcmp(chk[i].k, pth) && chk[i].p) {
        chk[i].v = d.b;
        chk[i].n = d.n;
        d.b = 0;
        chk[i].p = 0;
        chpend--;
      }
    pthread_cond_broadcast(&chcv);
    pthread_mutex_unlock(&chmu);
    free(d.b);
  }
  if (T)
    lua_close(T);
  return 0;
}
static void precompile(void) {
  static const char *const g1[] = {"rt/bash.lua", 0}, *const g2[] = {"rt/bash_b.lua", "cmd/bash.lua", 0},
                           *const g3[] = {"fe_bash.lua", "bash/parse.lua", "bash/deparse.lua", "bash/brace.lua", 0};
  static const char *const *const gs[] = {g1, g2, g3};
  for (int g = 0; g < 3; g++) {
    pthread_mutex_lock(&chmu);
    for (const char *const *f = gs[g]; *f; f++) {
      char pth[PATH_MAX];
      snprintf(pth, sizeof pth, "%s/%s", libdir_(), *f);
      int i = chadd(pth);
      if (i >= 0) {
        chk[i].p = 1;
        chpend++;
      }
    }
    pthread_mutex_unlock(&chmu);
    // (all signals blocked: one sent to the shell is not taken by a helper)
    pthread_t t;
    pthread_attr_t at;
    pthread_attr_init(&at);
    pthread_attr_setdetachstate(&at, PTHREAD_CREATE_DETACHED);
    sigset_t all, old;
    sigfillset(&all);
    pthread_sigmask(SIG_SETMASK, &all, &old);
    int ce = pthread_create(&t, &at, precomp, (void *)gs[g]);
    pthread_sigmask(SIG_SETMASK, &old, 0);
    if (ce) {
      pthread_mutex_lock(&chmu);
      for (int i = 0; i < nchk; i++)
        if (chk[i].p) {
          int own = 0;
          for (const char *const *f = gs[g]; *f; f++) {
            char pth[PATH_MAX];
            snprintf(pth, sizeof pth, "%s/%s", libdir_(), *f);
            own |= !strcmp(chk[i].k, pth);
          }
          if (own) {
            chk[i].p = 0;
            chpend--;
          }
        }
      pthread_cond_broadcast(&chcv);
      pthread_mutex_unlock(&chmu);
    }
    pthread_attr_destroy(&at);
  }
}
int main(int c, char **v) {
  arenasfit();
#if defined(__ANDROID__)
  // Bionic's fdsan keeps one owner tag per descriptor number for the whole process, but a strand has a table of its
  // own: the same number is another file there, and a close or fopen in one strand reads as misuse of another's
  // The process is ours, so its checks are off
  android_fdsan_set_error_level(ANDROID_FDSAN_ERROR_LEVEL_DISABLED);
#endif
  // started set-id (real and effective ids differ): give the extra rights up before reading any environment or
  // file, as bash does without -p. The shell's environment and its library path are the caller's to choose.
  if (getuid() != geteuid() || getgid() != getegid()) {
    if (geteuid() == 0)
      (void)setgroups(0, 0);
    if (setgid(getgid()) || setuid(getuid()) || geteuid() != getuid() || getegid() != getgid()) {
      fputs("dialectsh: cannot drop set-id rights\n", stderr);
      return 126;
    }
  }
  // run again as /proc/self/exe (a utility or shell of ours that a process becomes): the kernel names it exe; it
  // takes its argv[0]'s name, as the program it stands for would have (ps, /proc/PID/comm)
  {
    char cm[17] = {0};
    if (!prctl(PR_GET_NAME, cm, 0, 0, 0) && !strcmp(cm, "exe") && c > 0 && v[0]) {
      const char *b = strrchr(v[0], '/');
      b = b ? b + 1 : v[0];
      if (*b)
        prctl(PR_SET_NAME, b, 0, 0, 0);
    }
  }
  // PIPE ignored when we were started stays ignored for our commands (bash passes SIG_IGN on): looked at before onpipe
  // replaces it
  {
    struct sigaction q;
    if (!sigaction(SIGPIPE, 0, &q) && !(q.sa_flags & SA_SIGINFO) && q.sa_handler == SIG_IGN)
      startign |= BIT(SIGPIPE);
  }
  struct sigaction sa = {.sa_handler = onwake};
  sigaction(SIGWAKE, &sa, 0);
  {
    struct sigaction sp = {.sa_sigaction = onpipe, .sa_flags = SA_NODEFER | SA_SIGINFO};
    sigaction(SIGPIPE, &sp, 0);
  }
  for (int k = 1; k < 32; k++) {
    struct sigaction q;
    if (k != SIGKILL && k != SIGSTOP && k != SIGCHLD && k != SIGPIPE && !sigaction(k, 0, &q) && q.sa_handler == SIG_IGN)
      startign |= BIT(k);
  }
  signal(SIGCHLD, SIG_DFL); // ignored, the kernel would throw statuses away
  sfbinit();
#if !DSH_RELEASE
  {
    const char *t = getenv("DSH_TESTNOMEM");
    sfnomem = t && !strcmp(t, "stream");
    nomemtrack = t && !strcmp(t, "track");
  }
#endif
  vtinit();
  vcinherit();
  Vp *m = vnew(K_STRAND);
  if (!m) {
    static const char e[] = "dialectsh: not enough memory\n";
    ssize_t w = write(2, e, sizeof e - 1);
    (void)w;
    _exit(2);
  }
#if !DSH_RELEASE
  {
    const char *t = getenv("DSH_TESTNOMEM");
    nomemrec = t && !strcmp(t, "record");
    nomemcode = t && !strcmp(t, "code");
  }
#endif
  sem_init(&sigsem, 0, 0);
  vp_cur = m;
  mainvp = m;
  {
    const char *q = getenv("DSH_UNTRUSTED");
    if (q && *q && !((q[0] == '1' || q[0] == '2' || q[0] == '3') && !q[1])) {
      static const char e[] = "dialectsh: DSH_UNTRUSTED must be 1, 2 or 3 (or unset)\n";
      ssize_t w = write(2, e, sizeof e - 1);
      (void)w;
      _exit(2);
    }
    m->untrusted = q && *q ? (q[0] == '3' ? 3 : 1) : 0;
  } /* reject invalid DSH_UNTRUSTED startup values */
  atomic_store(&m->ignmask, startign);
  atomic_store(&m->trapmask, startign);
  m->tid = syscall(SYS_gettid);
  m->ready = 1;
  atomic_store(&m->live, 1);
  static char lib[4096];
  char *dir = DSH_RELEASE ? LIBROOT : getenv("DSH_LIB");
  {
    ssize_t n = readlink("/proc/self/exe", selfexe, sizeof selfexe - 1);
    if (n > 0)
      selfexe[n] = 0;
    else if (!(c > 0 && v[0] && strchr(v[0], '/') && realpath(v[0], selfexe)))
      selfexe[0] = 0;
  } // without /proc (a sandbox): the path we were run by
  if (!dir) {
    ssize_t n = strlen(selfexe);
    if (n > 0 && n < (ssize_t)sizeof lib - 32)
      memcpy(lib, selfexe, n + 1);
    else
      n = 0;
    if (n > 0) {
      lib[n] = 0;
      *strrchr(lib, '/') = 0;
      strcat(lib, "/../lib");
      dir = lib;
      if (access("/proc/self/exe", F_OK))
        setenv("DSH_LIB", lib, 1);
    } /* no /proc: our own children cannot find it either */
    else {
      static const char m[] =
          "dialectsh: cannot find its library: /proc/self/exe cannot be read (no /proc here?) and it was not run by a path; set DSH_LIB\n";
      ssize_t w = write(2, m, sizeof m - 1);
      (void)w;
      return 125;
    }
  }
  libdir = dir;
  if (getenv("DSH_POOL")) {
    poolmax = atoi(getenv("DSH_POOL"));
    if (poolmax < 0 || poolmax > 16)
      poolmax = 16;
  }
  rlenv(m);
  margv = v;
#if !DSH_RELEASE
  bgthread = getenv("DSH_BGTHREAD") && *getenv("DSH_BGTHREAD") == '1';
#endif
  if (getenv("DSH_NOUNSHARE") && *getenv("DSH_NOUNSHARE") == '1')
    atomic_store(&nounshare, 1); // every strand a child process (tests the process path)
#if DSH_CHILD
  {
    const char *sv = getenv("DSH_STRAND");
    if (sv) {
      int sk = atoi(sv), in = -1, out = -1;
      const char *ic = strchr(sv, ':');
      unsigned long long ino = ic ? strtoull(ic + 1, 0, 10) : 0;
      unsetenv("DSH_STRAND");
      if (!strandchan(sk, ino, &in, &out)) {
        static const char e[] =
            "dialectsh: DSH_STRAND: not started by a dialectsh parent (or a sandbox refused the check of its channel)\n";
        ssize_t w = write(2, e, sizeof e - 1);
        (void)w;
        _exit(126);
      }
      int st = strandmain(in, out, m);
      vcexit();
      _exit(st & 255);
    }
  }
#endif
  {
    const char *pf = getenv("DSH_POLICY_FD");
    if (pf) { // a dsh parent's sealed copy: the policy of the session it belongs to, whatever the file holds now
      int f = atoi(pf), sl = fcntl(f, F_GET_SEALS);
      struct stat st;
      char *b = 0;
      if (sl >= 0 && (sl & F_SEAL_WRITE) && (sl & F_SEAL_SHRINK) && !fstat(f, &st) && (b = malloc(st.st_size + 1)) &&
          pread(f, b, st.st_size, 0) == st.st_size) {
        b[st.st_size] = 0;
        policy = b;
        policylen = st.st_size;
        fcntl(f, F_SETFD, FD_CLOEXEC);
        policyfd = f;
      } else {
        free(b);
        static const char e[] = "dialectsh: DSH_POLICY_FD: not a sealed policy copy\n";
        ssize_t w = write(2, e, sizeof e - 1);
        (void)w;
        _exit(125);
      }
      const char *p = getenv("DSH_POLICY");
      policypath = p && *p ? strdup(p) : "(inherited)";
      unsetenv("DSH_POLICY_FD");
    }
  }
  if (!policy) {
    const char *p = getenv("DSH_POLICY");
    if (p && *p) {
      policypath = realpath(p, 0);
      policy = policypath ? slurp(policypath, &policylen) : 0;
      if (!policy) {
        fprintf(stderr, "dialectsh: policy %s: %s\n", p, strerror(errno));
        _exit(125);
      }
    }
  }
  if (policy || m->untrusted) {
    runacct(m);
    vcshare();
  } /* the run account (acct.h) and the session's strand count: untrusted, or under a policy */
  {
    const char *ml = getenv("DSH_MEMLIM");
    if (ml && (policy || m->untrusted)) {
      char *qe;
      errno = 0;
      long long n = strtoll(ml, &qe, 10);
      if (!errno && *ml && !*qe && n >= 0) {
        long long c = atomic_load(&acct_run.lim);
        atomic_store(&memchild_, 1);
        if (n < c)
          atomic_store(&acct_run.lim, n);
      }
    }
    unsetenv("DSH_MEMLIM");
  } /* only our own parent sets it (the environment of everything else we start is stripped of DSH_*) */
  sealpolicy();
  int applok = getenv("DSH_APPLET_OK") != 0;
  (void)applok;
  unsetenv("DSH_APPLET_OK");
#if DSH_CHILD
  // a C utility by `--applet NAME` or by our name (argv[0], as a job's last command is started): no Lua at all.
  // Under a policy only one the shell authorized; else the runtime's hook decides (__main)
  const char *bn = v[0] ? strrchr(v[0], '/') : 0;
  bn = bn ? bn + 1 : v[0];
  int byname = bn && *bn && strncmp(bn, "dsh", 3) && strcmp(bn, "bash") && strcmp(bn, "sh") && strcmp(bn, "-bash") &&
               strcmp(bn, "-sh") && aplt(bn);
  if ((!policy || applok) && ((c > 2 && (!strcmp(v[1], "--applet") || !strcmp(v[1], "--applet-c"))) || byname)) {
    int o = byname && !(c > 2 && !strncmp(v[1], "--applet", 8)) ? 0 : 2;
    const char *nm = o ? v[2] : bn;
    const Applet *a = aplt(nm);
    char lp[4096];
    snprintf(lp, sizeof lp, "%s/cmd/%s.lua", libdir_(), nm);
    if (a && (!libhas(lp) || (o && v[1][8]))) {
      utilproc = 1;
      Vp *k = vnew(K_APPLET);
      if (!k) {
        static const char e[] = "dialectsh: not enough memory\n";
        ssize_t w = write(2, e, sizeof e - 1);
        (void)w;
        _exit(126);
      }
      k->fn = a->fn;
      k->nocount = 1;
      k->argc = c - o;
      k->argv = calloc(c + 1, sizeof *v);
      for (int i = o; i < c; i++)
        k->argv[i - o] = strdup(v[i]);
      if (!o) {
        free(k->argv[0]);
        k->argv[0] = strdup(bn);
      }
      {
        int n = 0;
        while (environ[n])
          n++;
        k->env = k->envx = malloc((n + 1) * sizeof(char *));
        memcpy(k->env, environ, (n + 1) * sizeof(char *));
      } // isolated applet: same code, own process
      applyrl(m);
      m->rlset = k->rlset = 0;
      k->again = 2;
      if (k->acct) {
        acct_hit = 0;
        if (!acct_charge(k->acct, APPLET_START(k->argc))) {
          char mm[320];
          fprintf(stderr, "%s: cannot create strand: %s\n", nm, acct_msg(mm, sizeof mm, acct_hit ? acct_hit : k->acct));
          _exit(126);
        }
        k->prepaid = APPLET_START(k->argc);
      } /* its start-up allowance, as a thread launch charges it */
      if (launch(k)) {
        if (refused(lasterr)) {
          k->again = 3;
          vp_cur = 0;
          vmain(k);
          if (k->sigd > 0 && k->sigd < 32) {
            vcexit();
            struct sigaction d = {0};
            sigaction(k->sigd, &d, 0);
            struct rlimit z = {0, 0};
            setrlimit(RLIMIT_CORE, &z);
            kill(getpid(), k->sigd);
          }
          vcexit();
          _exit(k->status);
        }
        fprintf(stderr, "%s: cannot create strand: %s\n", nm, strerror(lasterr));
        return 126;
      }
      int r = vwait(lastid, 0);
      vcexit();
      _exit(r);
    }
  } /* its cell (a job's, exec'd into this utility) goes with it */
#endif
  vcshare(); /* the session's strand count, made as a shell starts, trusted or not: never moved while strands run
                (spec/16 §1) */
  {
    const char *b = v[0] ? strrchr(v[0], '/') : 0;
    b = b ? b + 1 : v[0];
    const char *as = getenv("DSH_AS");
    const char *np = getenv("DSH_NOPRECOMPILE");
    if (!(np && *np) && ((b && (!strcmp(b, "bash") || !strcmp(b, "-bash"))) ||
                         (as && (!strcmp(as, "bash") || !strcmp(as, "dialectsh-bash")))))
      precompile();
  } /* bash only: plain sh never loads the bash runtime */
  lua_State *L = m->L = mkstate();
  if (!L)
    startnomem();
  lua_sethook(L, hook, LUA_MASKCOUNT, 1000);
  {
    const char *as = getenv("DSH_AS");
    if (as && *as && strlen(as) < 256 && !strchr(as, '/')) {
      lua_pushstring(L, as);
      lua_setglobal(L, "__as");
    }
    unsetenv("DSH_AS");
  } // which frontend, when argv[0] is a name `exec -a` gave
  lua_getglobal(L, "__main");
  lua_createtable(L, c, 0);
  for (int i = 0; i < c; i++) {
    lua_pushstring(L, v[i]);
    lua_rawseti(L, -2, i);
  }
  if (lua_pcall(L, 1, 1, 0)) {
    char mo[400];
    if (memout(mo, sizeof mo)) {
      vp_fflush(0);
      fflush(stdout);
      fprintf(stderr, "%s\n", mo);
      vcexit();
      _exit(1);
    }
    const char *em = lua_tostring(L, -1);
    if (em && (strstr(em, "not enough memory") || strstr(em, strerror(ENOMEM))))
      startnomem();
    fprintf(stderr, "main: %s\n", em);
    return 125;
  }
  int st = (int)lua_tointeger(L, -1);
  vp_fflush(0);
  fflush(stdout);
  pthread_mutex_lock(&mu);
  startprune(2000);
  pthread_mutex_unlock(&mu); // jobs still starting: until their code runs (bounded)
  {
    int sd = m->sigd;
    if (sd > 0 && sd < 32 && sd != SIGKILL && sd != SIGCHLD) { // the shell died of a signal it caught (to run its EXIT
                                                               // trap first): die of it, as a process would
      vcexit();
      struct sigaction a = {0};
      sigaction(sd, &a, 0);
      sigset_t u;
      sigemptyset(&u);
      sigaddset(&u, sd);
      pthread_sigmask(SIG_UNBLOCK, &u, 0);
      struct rlimit c0 = {0, 0};
      setrlimit(RLIMIT_CORE, &c0);
      kill(getpid(), sd);
    }
  }
  vcexit();
  _exit(st & 255);
}
// vp.ccalls() -> the nested C calls of this Lua state and its limit (LUAI_MAXCCALLS, build.sh): a shell function call
// deeper than its room ends as bash's FUNCNEST does, where the room runs out, not as Lua's "C stack overflow" at the
// top
#include "lstate.h"
static int l_ccalls(lua_State *L) {
  lua_pushinteger(L, getCcalls(L));
  lua_pushinteger(L, lua_setcstacklimit(L, 0));
  return 2;
} // (the limit Lua was built with)
