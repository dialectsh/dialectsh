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
// strftime as glibc's off glibc; realpath and ttyname through this thread's fd table on Bionic
#include "compat.h"
#if defined(__ANDROID__)
#include <android/fdsan.h>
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
#include "vp_int.h"
#include "vp_strand.h"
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

// ---------- (the heap tracked per virtual process, vp_malloc and the like, and the run account: core/vp_heap.c)
// ---------- (things a strand owns besides memory and descriptors, vp_own and vp_ownrelease: core/vp_own.c)
static void dropfile(void *p, int x) {
  (void)x;
  if (vp_cur)
    vp_delint(fileno(p));
  fclose(p);
}
// ---------- (env, stdio: core/vp_stdio.c)
// ---------- (a path mapped for the strand's private table, vp_openpath and vp_entrypath: core/vp_pathmap.c)
// ---------- (where a path leads, vp_fdpath, vp_orec and vp_lexreal: core/vp_path.c)
// ---------- opening under a policy: what a utility opens is asked about first (vp_open and the like: core/vp_open.c)
const char *vp_policy, *vp_policypath;
size_t vp_policylen;
_Noreturn void vp_exit(int s) {
  vp_cur->status = s & 255;
  longjmp(vp_cur->jb, 1);
}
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
// its id is a process's now (or none): still shown, no longer reached by the old number
static void vtunroute(Vp *v) {
  VtSlot *s = vt && v->vs ? vtmine(v->vs - 1) : 0;
  if (s)
    atomic_store(&s->vid, 0);
}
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
// asked (closefds, proctid: core/vp_path.c)
static void *vthelper(void *a) {
  int f = (int)(intptr_t)a;
  if (unshare(CLONE_FILES)) {
    vthok = 0;
    sem_post(&vthsem);
    return 0;
  } // cannot hold the descriptor alone: no table here
  if (f > 0)
    vp_closefds(0u, (unsigned)f - 1);
  vp_closefds((unsigned)f + 1, ~0u);
  vthfd = f;
  vthtid = vp_proctid();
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
__attribute__((noinline)) static int vtopen(void) {
  if (!vt || vthfd < 0)
    return -1;
  char p[64];
  snprintf(p, sizeof p, "/proc/self/task/%d/fd/%d", (int)vthtid, vthfd);
  int n = open(p, O_RDWR | O_CLOEXEC);
  if (n < 0)
    return -1;
  int h = vp_dupfd(n);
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
// process's)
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
    vp_fszon(&g);
    int tr = f < 0 || ftruncate(f, sizeof(VtTab));
    vp_fszoff(&g);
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
  int g = vp_dupfd(f);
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
// record but the main one, nomemcode the copy of a strand's code, nomemintern a process strand's rebuilt code store
static int nomemrec, nomemcode, nomemintern;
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
  vp_closefds(0u, ~0u);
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
    vp_closefds(0u, (unsigned)f - 1);
  vp_closefds((unsigned)f + 1, ~0u);
  vcfd = f;
  vchtid = vp_proctid();
  vchok = 1;
  sem_post(&vchsem);
  for (;;)
    pause();
  return 0;
}
// no table of its own (the host refuses unshare, strands are processes): kept in ours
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
}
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
  int h = vp_dupfd((int)f);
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
    vp_fszon(&g);
    int bad = f < 0 || ftruncate(f, sizeof(VcTab));
    vp_fszoff(&g);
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
      int h = vp_dupfd(f);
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
// mu held: the one place a record dies
static void reap_locked(Vp *v) {
  vp_prepdrop(v);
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
}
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
  vp_prepdrop(v);
  vp_ownrelease(v);
  closeall(v);
  vp_heapdrop(v);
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
// launched with hold: wait for go() (a signal for it ends the wait: it is on its way out)
static void ready(Vp *v) {
  pthread_mutex_lock(&mu);
  v->ready = 1;
  pthread_cond_broadcast(&cv);
  while (v->hold && !atomic_load(&v->pend))
    pthread_cond_wait(&cv, &mu);
  v->hold = 0;
  pthread_mutex_unlock(&mu);
}
static int utilproc; // this process is one utility (--applet or by name)
static int coprocfd(Vp *v, int fd) {
  return (unsigned)fd < 64 && (v->coproc & BIT(fd));
}
static void *vrun(Vp *v);
// a strand's thread: its own stack for the crash handler (core/vp_crash.c) while it runs; the previous one comes back
static void *vmain(void *a) {
  stktop = (char *)__builtin_frame_address(0); /* the frame, not a local: ASan may keep locals on a heap "fake stack" */
  stack_t os;
  void *ss = vp_crashstk_on(&os), *r = vrun(a);
  vp_crashstk_off(ss, &os);
  return r;
}
int vp_crashwho(void) {
  return !vp_cur ? -1 : vp_cur == mainvp ? 0 : vp_cur->id;
}
static void *vrun(Vp *v) {
  vp_cur = v;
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
      vp_addint(fd);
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
      v->status = v->argc ? vp_errstat(v->argv[0]) : 1;
    }
    v->jav = av;
    vp_crashtag('a', v->argc ? v->argv[0] : 0);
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
    vp_crashtag(0, 0);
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
int vp_policyfd =
    -1; // the session's policy, sealed: what our own children read instead of the file (which may change)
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
// without it, our own children are refused (l_spawn): never the file again
static void sealpolicy(void) {
  if (!vp_policy || vp_policyfd >= 0)
    return;
  int f = memfd_create("dsh-policy", MFD_CLOEXEC | MFD_ALLOW_SEALING);
  size_t o = 0;
  Fsz g;
  vp_fszon(&g);
  while (f >= 0 && o < vp_policylen) {
    ssize_t k = write(f, vp_policy + o, vp_policylen - o);
    if (k < 0 && errno == EINTR)
      continue;
    if (k <= 0) {
      close(f);
      f = -1;
    } else
      o += k;
  }
  vp_fszoff(&g);
  if (f >= 0 && !fcntl(f, F_ADD_SEALS, F_SEAL_SHRINK | F_SEAL_GROW | F_SEAL_WRITE | F_SEAL_SEAL)) {
    vp_policyfd = vp_dupfd(f);
  }
  if (f >= 0)
    close(f);
}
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
  if (!strncmp(p, "/proc/self/", 11) && vp_strandpart(p + 11)) {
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
const char *vp_vproc(const char *p, char *b, size_t *keep) {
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
int vp_vcmdline(const char *p, int fl) {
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
// only the launcher waits
static Vp *mine(int id) {
  Vp *v = find(id);
  return v && v->parent == vp_cur->id ? v : 0;
}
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
    vp_closefds(0u, ~0u);
    if (chdir("/")) {
    }
  }
}
// reaper thread only
static int ttyfd(void) {
  static int f = -2;
  if (f == -2)
    f = open("/dev/tty", O_RDWR | O_NOCTTY | O_CLOEXEC);
  return f;
}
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
// mu held
static void condwait(void) {
  struct timespec t;
  clock_gettime(CLOCK_REALTIME, &t);
  t.tv_nsec += 50000000;
  if (t.tv_nsec >= 1000000000) {
    t.tv_sec++;
    t.tv_nsec -= 1000000000;
  }
  pthread_cond_timedwait(&cv, &mu, &t);
}
static long long nsnow(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec * 1000000000LL + t.tv_nsec;
}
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
// ---------- (the deep copy of plain data between states, and vp.xtype: core/vp_xcopy.c)
// set by Lua's VM only while a signal the strand may take is pending (core/vp_hook.c), and cleared after it
static void hook(lua_State *L, lua_Debug *a) {
  (void)a;
  int took = 0;
  if (hk_mine(L) && atomic_load(&vp_cur->pend) && (!vp_cur->mask || (atomic_load(&vp_cur->pend) & BIT(9)))) {
    lua_getglobal(L, "__onsignal");
    if (lua_isfunction(L, -1)) {
      int s = takesig(vp_cur, ~0ull);
      took = 1;
      lua_pushinteger(L, s);
      lua_call(L, 1, 0);
    } else
      lua_pop(L, 1);
  }
  hk_done(L, hook, took);
}
static void needboot(void);
// a state's libraries, runtime and policy, run protected: a failed allocation is an error here, not a panic.
// A runtime or policy that fails for want of memory fails the state (0), the same text failing otherwise as before
static int nomem(lua_State *L, int e) {
  const char *m = e ? lua_tostring(L, -1) : 0;
  return e == LUA_ERRMEM || (m && strstr(m, "not enough memory"));
}
static int mkinit(lua_State *L) {
  luaL_openlibs(L);
  lua_pushstring(L, vp_libdir());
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
    fprintf(stderr, "boot: %s\n", vp_errtext(L));
    lua_pop(L, 1);
  }
  // policy: the text read at start, the same for every state. One that does not load ends the process
  lua_getglobal(L, "__policy");
  if (vp_policy)
    lua_pushlstring(L, vp_policy, vp_policylen);
  else
    lua_pushnil(L);
  lua_pushstring(L, vp_policypath);
  e = lua_pcall(L, 2, 0, 0);
  if (nomem(L, e))
    return lua_error(L);
  if (e) {
    dprintf(2, "dialectsh: policy: %s\n", vp_errtext(L));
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
// for C Lua modules: cancellation point that raises the runtime's error
void vp_checkint(lua_State *L) {
  if (atomic_load(&vp_cur->pend))
    hook(L, 0);
}
// a state made for the pool (a strand's, or the one a utility's open asks the policy in) passes on the bytecode of
// the library files it compiled (R.chunkflush), so the next one loads them without compiling them again: under a
// policy no state goes back to the pool, and each open a utility makes boots a new one (spec/06 "Policy")
static lua_State *newpooled(void) {
  lua_State *L = mkstate();
  if (!L)
    return 0;
  lua_getglobal(L, "R");
  if (lua_istable(L, -1)) {
    lua_getfield(L, -1, "chunkflush");
    if (lua_isfunction(L, -1))
      lua_pcall(L, 0, 0, 0);
  }
  lua_settop(L, 0);
  return L;
}
static lua_State *pool[16];
static int npool;
static int poolmax = 8;
// a state for strand code, taken on for account a (all it holds is charged while it is used; force: a policy hook's,
// charged but never refused). 0: no memory, or a cannot hold it (acct_hit says which)
// cancellation hook only while strand code runs: never during boot or reset
static lua_State *getstate(Acct *a, int force) {
  lua_State *L = 0;
  pthread_mutex_lock(&mu);
  if (npool)
    L = pool[--npool];
  pthread_mutex_unlock(&mu);
  if (!L)
    L = newpooled();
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
  return L;
}
// the reset runs charged and is never refused for memory; then the account is given back what the state holds
static void putstate(lua_State *L) {
  AcctL *s = acct_lof(L);
  hk_leave(L);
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
// there is an error (0 back), as a value that cannot cross is (vp_xbad). The source is only read
typedef struct {
  lua_State *A;
  int i;
  Rd *r;
} Xs;
static int xcopyp(lua_State *B) {
  Xs *x = lua_touserdata(B, 1);
  lua_pop(B, 1);
  if (x->r)
    vp_rval(x->r, B);
  else
    vp_xcopy(x->A, x->i, B, 0);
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
  vp_xcopy(v->PL, v->pidx, L, 0);
  if (v->aidx)
    vp_xcopy(v->PL, v->aidx, L, 0);
  else
    lua_pushnil(L);
  return 4;
}
// it cannot start (no memory for its state or its copies): the launcher gets err as a failed launch and drops the
// record, so v is not touched after this. In a --strand child nobody waits on it: the caller reports it
static int nostart(Vp *v, lua_State *L, int err) {
  if (L) {
    hk_leave(L);
    lua_close(L);
  }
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
  // the stacks grow charged too: a refusal there is the account's, as one for the state is
  if (!L || !lua_checkstack(v->PL, 200) || !lua_checkstack(L, 200)) {
    v->memhit = acct_hit != 0;
    return nostart(v, L, ENOMEM);
  }
  hk_enter(L, &v->pend, &v->mask, hook);
  vp_xbad = 0;
  vp_xmsg[0] = 0;
  lua_pushcfunction(L, strandargs);
  lua_pushlightuserdata(L, v);
  if (lua_pcall(L, 1, 4, 0)) {
    v->memhit = acct_hit != 0;
    return nostart(v, L, ENOMEM);
  }
  int bad = vp_xbad;
  if (bad) {
    ready(v);
    dprintf(2, "strand: %s\n", vp_xmsg[0] ? vp_xmsg : "state or arguments hold a value that cannot cross");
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
      dprintf(2, "strand: %s\n", vp_errtext(L));
      v->status = 125;
    }
  } else {
    v->status = (int)lua_tointeger(L, -2) & 255;
    if (!lua_isnil(L, -1)) {
      lua_State *rs = acct_newstate(v->acct);
      vp_xbad = 0;
      vp_xmsg[0] = 0;
      if (rs && !xsafe(L, -1, 0, rs)) {
        lua_close(rs);
        rs = 0;
      }
      if (!rs)
        v->rs = xerrstate("not enough memory to pass the strand's result");
      else if (vp_xbad) {
        lua_close(rs);
        v->rs = xerrstate(vp_xmsg[0] ? vp_xmsg : "value cannot cross strands");
      } else
        v->rs = rs;
    }
  }
  putstate(L);
  return 0;
}
int vp_askopen(const char *path, const char *real, const char *mode, int excl) {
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
  hk_enter(L, &vp_cur->pend, &vp_cur->mask, hook);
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
void vp_addint(int fd) {
  Vp *v = vp_cur;
  if (v->nint == v->cint) {
    v->cint = v->cint ? v->cint * 2 : 16;
    v->internal = realloc(v->internal, v->cint * sizeof(int));
  }
  v->internal[v->nint++] = fd;
}
void vp_delint(int fd) {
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
// (a very low limit: the runtime's above the first few, as many as fit)
int vp_dupfd(int fd) {
  int n = fcntl(fd, F_DUPFD_CLOEXEC, FDBASE);
  if (n < 0 && (errno == EINVAL || errno == EMFILE)) {
    struct rlimit r;
    if (!getrlimit(RLIMIT_NOFILE, &r) && r.rlim_cur < 2 * FDBASE && r.rlim_cur >= 8)
      n = fcntl(fd, F_DUPFD_CLOEXEC, (int)(r.rlim_cur / 2 > 10 ? r.rlim_cur / 2 : r.rlim_cur >= 14 ? 10 : 4));
  }
  return n;
}
static int hi(int fd) {
  int n = vp_dupfd(fd);
  {
    int e = errno;
    close(fd);
    errno = e;
  }
  if (n >= 0)
    vp_addint(n);
  return n;
}
int vp_hi(int fd) {
  return hi(fd);
}
// (the runtime's descriptors and opening for Lua, vp.pipe ... vp.reopen, and vp_stat and the like: core/vp_fds.c)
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
      if (errno == EPIPE && !(atomic_load(&vp_cur->ignmask) & BIT(SIGPIPE)))
        post(vp_cur, SIGPIPE); /* an ignored PIPE (inherited or trap '') is not posted, as the kernel drops it */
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
// ---------- (the file queries, vp.realpath, vp.stat, vp.access, vp.readdir and the like: core/vp_fsinfo.c)
// ---------- the code store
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
      void *q = realloc(cs, (ccs ? ccs * 2 : 64) * sizeof *cs);
      if (q) {
        cs = q;
        ccs = ccs ? ccs * 2 : 64;
      }
    }
    char *p = ncs < ccs ? malloc(n ? n : 1) : 0;
    if (!p) {
      pthread_mutex_unlock(&cmu);
      return 0;
    }
    memcpy(p, s, n);
    cs[ncs].p = p;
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
  int h = intern(s, n);
  if (!h)
    return luaL_error(L, "not enough memory");
  lua_pushinteger(L, h);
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
// (the argument and variable lists, vp_strlist and vp_tolist: core/vp_env.c)

// ---------- unshare refused: a strand is a child process of our own binary. State, code and result cross as bytes in
// anonymous files; same record rules (the byte form, vp_bval and vp_rval, and its files: core/vp_wire.c)
static atomic_int nounshare;
// a text as a descriptor to read from: a memfd written in full (our own write, not under the script's file size limit)
static int l_textfd(lua_State *L) {
  size_t n;
  const char *s = luaL_checklstring(L, 1, &n);
  Buf b = {(char *)s, n, n, 0};
  int h = vp_bfile(&b);
  if (h < 0)
    return err(L);
  vp_addint(h);
  return ok(L, h);
}
static lua_State *result(int fd) {
  size_t n = 0;
  char *p = vp_rfile(fd, &n);
  vp_delint(fd);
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
// ---------- (digests and the compile cache, vp.sha256, vp.xxh64, vp.ccmem/ccdir/ccread/ccwrite: core/vp_ccache.c)
// ---------- the strand count's page, passed to a child process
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
  int h = vp_dupfd(n);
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
  vp_bput(&b, &ign, sizeof ign);
  vp_bput(&b, &v->untrusted, sizeof(int));
  {
    int mx = atomic_load(&strandset) ? atomic_load(&strandmax) : -1, cell = v->ccell - 1;
    unsigned tok = v->ctok;
    vp_bput(&b, &mx, sizeof mx);
    vp_bput(&b, &cell, sizeof cell);
    vp_bput(&b, &tok, sizeof tok);
  } // the policy's limit, and its own cell in the session's count
  vp_bstr(&b, vp_policy ? vp_policy : "", vp_policy ? vp_policylen : 0);
  vp_bstr(&b, vp_policypath ? vp_policypath : "",
          vp_policypath ? strlen(vp_policypath) : 0); // the session's policy, not what the path holds now
  pthread_mutex_lock(&cmu);
  vp_bput(&b, &ncs, sizeof ncs);
  for (int i = 0; i < ncs; i++)
    vp_bstr(&b, cs[i].p, cs[i].n);
  pthread_mutex_unlock(&cmu);
  vp_bstr(&b, v->code, v->codelen);
  needboot();
  vp_bstr(&b, boot, bootlen);
  pthread_mutex_lock(&chmu);
  while (chpend)
    pthread_cond_wait(&chcv, &chmu);
  int nv = 0;
  for (int i = 0; i < nchk; i++)
    nv += chk[i].v != 0;
  vp_bput(&b, &nv, sizeof nv);
  for (int i = 0; i < nchk; i++)
    if (chk[i].v) {
      vp_bstr(&b, chk[i].k, strlen(chk[i].k));
      vp_bstr(&b, chk[i].v, chk[i].n);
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
  vp_bput(&b, &v->coproc, sizeof v->coproc);
  vp_bput(&b, &nk, sizeof nk);
  vp_bput(&b, keep, nk * sizeof(int));
  vp_bval(&b, L, v->pidx, 0);
  int ha = v->aidx != 0;
  vp_bput(&b, &ha, sizeof ha);
  if (ha)
    vp_bval(&b, L, v->aidx, 0);
  if (b.bad) {
    free(b.p);
    free(keep);
    xcross = 1;
    return EINVAL;
  }
  int in = vp_bfile(&b);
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
    out = vp_bfile(&none);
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
  snprintf(e1, sizeof e1, "DSH_LIB=%s", vp_libdir());
  ev[z++] = e1;
  if (vp_policy) {
    snprintf(e2, sizeof e2, "DSH_POLICY=%s", vp_policypath);
    ev[z++] = e2;
  }
  if (v->untrusted)
    ev[z++] = (char *)vp_untenv(v->untrusted);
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
    if (!r && v->bg && vp_cur == mainvp && (kept = vp_dupfd(sp[0])) >= 0) {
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
      vp_addint(out);
    }
    v->isstrand = 1;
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
  if (cell < 0 && (v->untrusted || vp_policy)) {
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
// failed before it became K_PROC too: its slot and cell go back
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
}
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
  startchan = vp_dupfd(sk);
  close(sk);
  struct cmsghdr *cm = k == 1 ? CMSG_FIRSTHDR(&mh) : 0;
  int nf = cm && cm->cmsg_len == CMSG_LEN(sizeof(int)) ? 1 : 2;
  fds[1] = -1;
  if (!cm || cm->cmsg_level != SOL_SOCKET || cm->cmsg_type != SCM_RIGHTS || cm->cmsg_len != CMSG_LEN(nf * sizeof(int)))
    return 0;
  memcpy(fds, CMSG_DATA(cm), nf * sizeof(int));
  for (int i = 0; i < nf; i++) {
    int h = vp_dupfd(fds[i]);
    close(fds[i]);
    if (h < 0)
      return 0;
    fds[i] = h;
  } // up among our own descriptors, out of the script's range
  *in = fds[0];
  *out = fds[1];
  return 1;
}
// a process strand that a signal ended stands for what it started where it was started (a timeout's command, a
// pipeline's stage, a job): it ends after them. They had the signal; one that traps or ignores it, or does not end,
// gets KILLGRACE (as dsh's commands, lib/rt/sh.lua GRACE; timeout -k and systemd escalate so too), then SIGKILL and
// REAPGRACE. A process strand among them does the same with its own, so it gets that time first: KILL on it would
// leave its children running. One still there (uninterruptible sleep) is left to init, or to the session's subreaper,
// which reaps it: this process ends all the same, so a stubborn child never holds the job or its `wait` for longer.
// After a HUP they are only left, never killed: one that ignores it was meant to outlive the terminal (nohup)
#define KILLGRACE 2000000000LL
#define REAPGRACE 1000000000LL
static void endkids(Vp *m, int sd) { // mu held
  long long t0 = nsnow(), dl[] = {KILLGRACE, 2 * KILLGRACE + REAPGRACE, 2 * KILLGRACE + 2 * REAPGRACE};
  int step = 0; // 0: they have the signal; 1: other processes have KILL; 2: process strands too
  while (fgkids(m)) {
    if (nsnow() - t0 < dl[step]) {
      condwait();
      continue;
    }
    if (step == 2 || sd == SIGHUP)
      return;
    for (Vp *w = all; w; w = w->next)
      if (w->parent == m->id && !w->bg && !w->done && !(w->kind == K_PROC && w->jctl) && (step || !w->isstrand))
        cancel(w, SIGKILL);
    step++;
  }
}
// a strand that cannot rebuild its parent's state for want of memory says so, as its other start-up failures do
static int strandnomem(void) {
  dprintf(2, "strand: cannot create strand: %s\n", strerror(ENOMEM));
  return 125;
}
static int strandmain(int in, int out, Vp *m) {
  size_t n;
  char *p = vp_rfile(in, &n);
  close(in);
  if (!p)
    return 125;
  Rd r = {p, p + n, 0};
  unsigned long long ign = 0;
  const void *q = vp_rget(&r, sizeof ign);
  if (q)
    memcpy(&ign, q, sizeof ign);
  atomic_store(&m->ignmask, ign);
  atomic_store(&m->trapmask, ign);
  {
    int ul = vp_rint(&r);
    if (ul > m->untrusted)
      m->untrusted = ul;
  }
  {
    int mx = vp_rint(&r), cell = vp_rint(&r);
    unsigned tok = (unsigned)vp_rint(&r);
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
    vp_addint(out);
  } /* kept to the end: not among what a tail drops, nor what the script sees */
  {
    size_t pl = vp_rlen(&r);
    const char *pq = vp_rget(&r, pl);
    size_t ql = vp_rlen(&r);
    const char *qq = vp_rget(&r, ql);
    if (pq && pl) {
      char *pc = malloc(pl + 1);
      if (!pc)
        return strandnomem();
      memcpy(pc, pq, pl);
      pc[pl] = 0;
      vp_policy = pc;
      vp_policylen = pl;
    }
    if (qq && ql) {
      vp_policypath = strndup(qq, ql);
    }
    sealpolicy();
  }
  if (vp_policy || m->untrusted)
    vp_runacct(m);
  int k = vp_rint(&r);
  if (k < 0)
    return 125;
  cs = calloc(k + 1, sizeof *cs);
  if (!cs)
    return strandnomem();
  ccs = k + 1;
  for (int i = 0; i < k && !r.bad; i++) {
    size_t z = vp_rlen(&r);
    const char *s = vp_rget(&r, z);
    if (s && (nomemintern || !intern(s, z)))
      return strandnomem();
  }
  m->codelen = vp_rlen(&r);
  q = vp_rget(&r, m->codelen);
  if (!q)
    return 125;
  m->code = malloc(m->codelen ? m->codelen : 1);
  if (!m->code)
    return strandnomem();
  memcpy(m->code, q, m->codelen);
  {
    size_t bl = vp_rlen(&r);
    const char *bq = vp_rget(&r, bl);
    if (bq && bl) {
      char *c = malloc(bl);
      if (!c)
        return strandnomem();
      memcpy(c, bq, bl);
      boot = c;
      bootlen = bl;
    }
    int nc = vp_rint(&r);
    for (int i = 0; i < nc && !r.bad; i++) {
      size_t kl = vp_rlen(&r);
      const char *kq = vp_rget(&r, kl);
      size_t vl = vp_rlen(&r);
      const char *vq = vp_rget(&r, vl);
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
  q = vp_rget(&r, sizeof m->coproc);
  if (q)
    memcpy(&m->coproc, q, sizeof m->coproc);
  k = vp_rint(&r);
  for (int i = 0; i < k && !r.bad; i++) {
    int fd = vp_rint(&r);
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    if (coprocfd(m, fd))
      vp_addint(fd);
  }
  lua_State *P = luaL_newstate();
  int mem = !P || !xsafe(0, 0, &r, P);
  m->PL = P;
  m->pidx = 1;
  if (!mem && vp_rint(&r)) {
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
    vp_bval(&b, m->rs, lua_gettop(m->rs), 0);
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
    endkids(m, sd);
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
    return "clone3(2) is refused with EPERM by a sandbox's seccomp filter (it must fail with ENOSYS for glibc to fall "
           "back to clone), so no thread can be created";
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
  vp_xmsg[0] = 0;
  if (startstrand(v)) {
    lua_pushnil(L);
    if (xcross && vp_xmsg[0])
      lua_pushfstring(L, "cannot create strand: %s", vp_xmsg);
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
  int ac = vp_strlist(L, 2), n = vp_strlist(L, 3);
  char **av = vp_tolist(L, 2, ac), **e0 = av ? vp_tolist(L, 3, n) : 0, **e = e0 ? malloc((n + 1) * sizeof(char *)) : 0;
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
    vp_xbad = 0;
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
// mu held
static int inscope(int s, int of) {
  while (s && s != of)
    s = scopes[s].up;
  return s != 0;
}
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
// scope() -> id, former: children launched from now on belong to it; scope(id) sets it back
static int l_scope(lua_State *L) {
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
      nd = vp_descend(r, nr, &ds);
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
// a strand or utility by its virtual pid; the first strand is the process
static int psid(Vp *v) {
  return v->kind == K_PROC || v->parent ? v->id : getpid();
}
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
// vp.setname(name [, id of a child])
static int l_setname(lua_State *L) {
  const char *n = ckstr(L, 1);
  int id = optint(L, 2, 0);
  pthread_mutex_lock(&mu);
  Vp *v = id ? mine(id) : vp_cur;
  if (v)
    snprintf(v->nm, sizeof v->nm, "%s", n);
  pthread_mutex_unlock(&mu);
  return 0;
}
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
    vp_delint(fd);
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
    vp_runacct(vp_cur);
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
// (the child environment, vp_childenv, vp_untenv and the start-only names: core/vp_env.c)
// (vp.memlimit, vp.memforce, vp.memwhy, vp.membudget and vp.memheld: core/vp_mem.c)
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
  const char *path = vp_vproc(ckstr(L, 1), vb, 0);
  int na = vp_strlist(L, 2), n = vp_strlist(L, 3);
  if (!lua_isnoneornil(L, 4))
    ckint(L, 4);
  char **av = vp_tolist(L, 2, na), **ev = vp_tolist(L, 3, n);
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
  ev = vp_childenv(L, &path, ev, fp, &passpfd, &same);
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
  if (passpfd && (vp_policyfd < 0 || fcntl(vp_policyfd, F_SETFD, 0))) {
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
      fcntl(vp_policyfd, F_SETFD, FD_CLOEXEC);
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
      fcntl(vp_policyfd, F_SETFD, FD_CLOEXEC);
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
    fcntl(vp_policyfd, F_SETFD, FD_CLOEXEC);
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
  const char *path = vp_vproc(ckstr(L, 1), vb, 0);
  int na = vp_strlist(L, 2), n = vp_strlist(L, 3);
  if (!lua_isnoneornil(L, 4))
    ckint(L, 4);
  char **av = vp_tolist(L, 2, na), **ev = vp_tolist(L, 3, n);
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
  ev = vp_childenv(L, &path, ev, fp, &passpfd, &same);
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
  if (passpfd && (vp_policyfd < 0 || fcntl(vp_policyfd, F_SETFD, 0))) {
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
      fcntl(vp_policyfd, F_SETFD, FD_CLOEXEC);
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
    fcntl(vp_policyfd, F_SETFD, FD_CLOEXEC);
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
// (other negatives: 2^63 and up)
static rlim_t rlval(lua_Integer v) {
  return v == -1 ? RLIM_INFINITY : (rlim_t)(lua_Unsigned)v;
}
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
// ---------- (the patterns for Lua, vp.fnmatch, vp.regex and vp.glob: core/vp_match.c)
size_t vp_stackleft(void) {
  if (!stktop)
    return (size_t)-1;
  size_t u = (size_t)(stktop - (char *)__builtin_frame_address(0));
  return u < stacksz ? stacksz - u : 0;
}
// ---------- (what a utility's strand owns of the regex engine and iconv: core/vp_own.c)
// ---------- (resource use, vp.rusage: core/vp_time.c)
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
// async: the errno of the code it interrupted is kept (sem_post or a later call here may set it)
static void onreal(int s, siginfo_t *si, void *u) {
  (void)u;
  int e = errno;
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
  errno = e;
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
// its own empty fd table: ours() opens /proc files, never in the main strand's table. Without one (the host refuses
// unshare) it does not run: a /proc file it opened would take a number the script then dup2s onto or closes, and it
// would read and close the script's file. Strands and utilities are processes then (got a group's signal from the
// kernel), so the handler posts each signal to the main strand, as when no thread starts
static sem_t swstart;
static int swpriv;
static void *sigwake(void *a) {
  (void)a;
  swpriv = !unshare(CLONE_FILES);
  sem_post(&swstart);
  if (!swpriv)
    return 0;
  vp_closefds(0u, ~0u);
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
// not started (no thread): tried again on the next call
static void startsigwake(void) {
  static int on;
  if (on)
    return;
  sigset_t b, o;
  sigfillset(&b);
  pthread_sigmask(SIG_SETMASK, &b, &o);
  pthread_t t;
  sem_init(&swstart, 0, 0);
  if (!pthread_create(&t, 0, sigwake, 0)) {
    pthread_detach(t);
    while (sem_wait(&swstart) && errno == EINTR)
      ;
    if (swpriv)
      atomic_store(&swon, 1);
    on = 1;
  }
  pthread_sigmask(SIG_SETMASK, &o, 0);
}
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
  if (vp_crashsig(s)) // the crash handler stays; it applies this to the signal as kill(2) sends it
    return vp_crashtrap(s, *m, onreal), ok(L, 0);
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
// ---------- (time, vp.wall, vp.localoff, vp.now and vp_localtm: core/vp_time.c)
// ---------- waiting: vp.sleep, vp.poll, vp.waitset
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
  // why: 1 ready, 2 timeout, 3 signal, 4 error; polled: the last ppoll timed out (the descriptors were looked at)
  int why = 0, fdany = 0, safety = 0, polled = 0, e = 0;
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
// id, process, thread, pid as shown (the first strand of a process is the process)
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
}
#include <pwd.h>
// no name: the user's own
static int l_homedir(lua_State *L) {
  struct passwd p, *r = 0;
  char b[4096];
  if (lua_isnoneornil(L, 1) ? getpwuid_r(getuid(), &p, b, sizeof b, &r) : getpwnam_r(ckstr(L, 1), &p, b, sizeof b, &r))
    return 0;
  if (!r)
    return 0;
  lua_pushstring(L, p.pw_dir);
  return 1;
}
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
/* vp.strerror(n): the text of an error number, glibc's on every C library (core/compat.c, linked over strerror) */
static int l_strerror(lua_State *L) {
  lua_pushstring(L, strerror((int)luaL_checkinteger(L, 1)));
  return 1;
}
// ---------- (the library loader: core/vp_lib.c)
static const luaL_Reg F[] = {{"settle", l_settle},
                             {"ccalls", vpl_ccalls},
                             {"crashtag", vpl_crashtag},
#if DSH_TESTAPPLETS
                             {"xcrash", vpl_xcrash},
#endif
                             {"strftime", vpl_strftime},
                             {"cfmt", vpl_cfmt},
                             {"strerror", l_strerror},
                             {"ldfmt", vpl_ldfmt},
                             {"radix", vpl_radix},
                             {"wprint", vpl_wprint},
                             {"coll", vpl_coll},
                             {"ctype", vpl_ctype},
                             {"codeset", vpl_codeset},
                             {"wcase", vpl_wcase},
                             {"pipe", vpl_pipe},
                             {"utilproc", l_utilproc},
                             {"save", vpl_save},
                             {"hide", vpl_hide},
                             {"dup2", vpl_dup2},
                             {"close", vpl_close},
                             {"intern", l_intern},
                             {"code", l_code},
                             {"tbopts", l_tbopts},
                             {"dropstd", l_dropstd},
                             {"open", vpl_openf},
                             {"adopt", vpl_adopt},
                             {"writesome", l_writesome},
                             {"trapmask", l_trapmask},
                             {"ignored", l_ignored},
                             {"waitany", l_waitany},
                             {"realpath", vpl_realpath},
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
                             {"childenv", vpl_childenv},
                             {"spawn", l_spawn},
                             {"execve", l_execve},
                             {"rlimit", l_rlimit},
                             {"limited", l_limited},
                             {"rlapply", l_rlapply},
                             {"started", l_started},
                             {"chunk", l_chunk},
                             {"sha256", vpl_sha256},
                             {"xxh64", vpl_xxh64},
                             {"ccmem", vpl_ccmem},
                             {"ccdir", vpl_ccdir},
                             {"ccread", vpl_ccread},
                             {"ccwrite", vpl_ccwrite},
                             {"kill", l_kill},
                             {"stat", vpl_stat},
                             {"access", vpl_access},
                             {"isatty", vpl_isatty},
                             {"isnetconn", vpl_isnetconn},
                             {"fnmatch", vpl_fnmatch},
                             {"regex", vpl_regex},
                             {"readdir", vpl_readdir},
                             {"rusage", vpl_rusage},
                             {"glob", vpl_glob},
                             {"now", vpl_now},
                             {"wall", vpl_wall},
                             {"localoff", vpl_localoff},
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
                             {"openrec", vpl_openrec},
                             {"lexreal", vpl_lexreal},
                             {"openat", vpl_openat},
                             {"tmpopen", vpl_tmpopen},
                             {"startonly", vpl_startonly},
                             {"strandlimit", l_strandlimit},
                             {"strandcount", l_strandcount},
                             {"memlimit", vpl_memlimit},
                             {"memforce", vpl_memforce},
                             {"memwhy", vpl_memwhy},
                             {"memout", l_memout},
                             {"acct3", l_acct3},
                             {"membudget", vpl_membudget},
                             {"memheld", vpl_memheld},
                             {"inet", vpl_inet},
                             {"openheld", vpl_openheld},
                             {"execrec", vpl_execrec},
                             {"reopen", vpl_reopen},
                             {"libread", vpl_libread},
                             {"libload", vpl_libload},
                             {"liblist", vpl_liblist},
                             {"libhas", vpl_libhas},
                             {"libembedded", vpl_libembedded},
                             {"takeheld", l_takeheld},
                             {"applets", l_applets},
                             {0, 0}};
static int l_open(lua_State *L) {
  luaL_newlib(L, F);
  luaL_setfuncs(L, vp_sockfns, 0); // vp.socket, vp.bind, vp.listen, vp.accept and the like (core/vp_sock.c)
  luaL_setfuncs(L, vp_dgramfns, 0); // vp.sendto, vp.recvfrom, vp.send, vp.recv (core/vp_dgram.c)
  lua_pushlightuserdata(L, &vp_missing);
  lua_setfield(L, -2, "MISSING");
  lua_pushboolean(L, GLOBDOT);
  lua_setfield(L, -2, "GLOBDOT");
  lua_pushcfunction(L, vp_l_xtype);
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
// run `cmd` in a fresh shell strand with fd `fd` at number rep
static int sub(const char *cmd, int fd, int rep) {
  Sa x = {cmd, 0, fd, rep, 0, 1};
  return shstrand(&x);
}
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
    vp_addint(k1);
  if (k2 >= 0)
    vp_addint(k2);
  int id = vp_spawnv(a, in, out);
  if (k1 >= 0)
    vp_delint(k1);
  if (k2 >= 0)
    vp_delint(k2);
  return id;
}
int vp_system(const char *c) {
  vp_fflush(0);
  int id = sub(c, -1, -1);
  int r = id < 0 ? 127 : vp_waitid(id);
  return r << 8;
}
// a popen "w" stream's write is under way (d 1) or over (d -1): onpipe leaves its EPIPE to it (core/vp_popw.c)
void vp_pipew(int d) {
  if (vp_cur)
    vp_cur->pipew += d;
}
void vp_popwclosed(int fd) {
  if (vp_cur)
    vp_delint(fd);
}
FILE *vp_popen(const char *c, const char *m) {
  int p[2];
  if (pipe2(p, O_CLOEXEC))
    return 0;
  vp_fflush(0);
  int rd = *m == 'r';
  int mine = p[!rd], their = p[rd];
  vp_addint(mine);
  int id = sub(c, their, rd ? 1 : 0);
  close(their);
  // mine stays internal while the stream is open: a second popen's strand must not hold it, or the first command never
  // sees the end (awk with two output pipes)
  if (id < 0) {
    vp_delint(mine);
    close(mine);
    errno = lasterr;
    return 0;
  }
  FILE *f = rd ? fdopen(mine, m) : vp_popw(mine);
  if (!f) {
    vp_delint(mine);
    close(mine);
  } else if (vp_own(f, dropfile, id)) {
    vp_delint(mine);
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
  if (!vp_disown(f, &id)) {
    errno = ECHILD;
    return -1;
  }
  vp_delint(fileno(f));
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
  int e = errno;
  if (si && si->si_pid != getpid()) {
    onreal(s, si, u);
    return;
  } /* sent from outside, not our own write: a signal for the shell (L14) */
  Vp *v = vp_cur;
  if (v && v->kind == K_APPLET && !v->closing && !v->mask && !v->pipew && !(v->trapmask >> SIGPIPE & 1)) {
    v->closing = 1;
    v->status = 141;
    v->sigd = SIGPIPE;
    longjmp(v->jb, 1);
  } /* the longjmp leaves the interrupted write for good; returning, it gets its errno (EPIPE) back */
  errno = e;
}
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
const char *vp_libdir(void) {
  return libdir ? libdir : ".";
}
// the runtime is compiled once per process, when the first Lua state is made: a plain `--applet` never needs it
// a development build has no library inside: it reads proto/lib, found by DSH_LIB or as ../lib beside the binary
static void libadvice(void) {
  if (getenv("DSH_LIB"))
    fputs("dialectsh: DSH_LIB names a directory without the Lua library; set it to proto/lib of the source tree\n",
          stderr);
  else
    fputs("dialectsh: this development build reads its Lua library from ../lib beside the binary, so it does not run "
          "when copied elsewhere. Install a release build (cd proto && DSH_RELEASE=1 ./build.sh), make a symbolic "
          "link to this binary, or set DSH_LIB to proto/lib of the source tree\n",
          stderr);
}
static void loadboot(void) {
  if (boot)
    return; /* a child strand got its parent's */
  char pb[4096];
  snprintf(pb, sizeof pb, "%s/runtime.lua", vp_libdir());
  size_t n;
  char *own;
  const char *src = vp_libget(pb, &n, &own);
  if (!src) {
    if (errno == ENOMEM)
      startnomem();
    int en = errno;
    fprintf(stderr, "dialectsh: %s: %s\n", pb, strerror(en)); /* (the library is missing: DSH_LIB) */
    if (!DSH_RELEASE && (en == ENOENT || en == ENOTDIR))
      libadvice();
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
// (its own fd table: the library files it opens in a development build never take a number the script is using;
// without one, a development build's helper compiles nothing: the files are marked done, and the shell compiles them)
static void *precomp(void *a) {
  const char *const *fs = a;
  int priv = !unshare(CLONE_FILES);
  if (priv)
    vp_closefds(0u, ~0u);
  lua_State *T = priv || DSH_RELEASE ? luaL_newstate() : 0;
  for (; *fs; fs++) {
    char pth[PATH_MAX];
    snprintf(pth, sizeof pth, "%s/%s", vp_libdir(), *fs);
    Dbuf d = {0, 0};
    size_t sn;
    char *own;
    const char *src = T ? vp_libget(pth, &sn, &own) : 0;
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
      snprintf(pth, sizeof pth, "%s/%s", vp_libdir(), *f);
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
            snprintf(pth, sizeof pth, "%s/%s", vp_libdir(), *f);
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
  vp_arenasfit();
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
  vp_crashinit(); // a crash names what ran (core/vp_crash.c); after startign, which reads what we were started with
  vp_sfbinit();
#if !DSH_RELEASE
  {
    const char *t = getenv("DSH_TESTNOMEM");
    vp_sfnomem = t && !strcmp(t, "stream");
    vp_nomemtrack = t && !strcmp(t, "track");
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
    nomemintern = t && !strcmp(t, "intern");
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
        vp_policy = b;
        vp_policylen = st.st_size;
        fcntl(f, F_SETFD, FD_CLOEXEC);
        vp_policyfd = f;
      } else {
        free(b);
        static const char e[] = "dialectsh: DSH_POLICY_FD: not a sealed policy copy\n";
        ssize_t w = write(2, e, sizeof e - 1);
        (void)w;
        _exit(125);
      }
      const char *p = getenv("DSH_POLICY");
      vp_policypath = p && *p ? strdup(p) : "(inherited)";
      unsetenv("DSH_POLICY_FD");
    }
  }
  if (!vp_policy) {
    const char *p = getenv("DSH_POLICY");
    if (p && *p) {
      vp_policypath = realpath(p, 0);
      vp_policy = vp_policypath ? vp_slurp(vp_policypath, &vp_policylen) : 0;
      if (!vp_policy) {
        fprintf(stderr, "dialectsh: policy %s: %s\n", p, strerror(errno));
        _exit(125);
      }
    }
  }
  if (vp_policy || m->untrusted) {
    vp_runacct(m);
    vcshare();
  } /* the run account (acct.h) and the session's strand count: untrusted, or under a policy */
  {
    const char *ml = getenv("DSH_MEMLIM");
    if (ml && (vp_policy || m->untrusted)) {
      char *qe;
      errno = 0;
      long long n = strtoll(ml, &qe, 10);
      if (!errno && *ml && !*qe && n >= 0) {
        long long c = atomic_load(&acct_run.lim);
        atomic_store(&vp_memchild, 1);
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
  if ((!vp_policy || applok) && ((c > 2 && (!strcmp(v[1], "--applet") || !strcmp(v[1], "--applet-c"))) || byname)) {
    int o = byname && !(c > 2 && !strncmp(v[1], "--applet", 8)) ? 0 : 2;
    const char *nm = o ? v[2] : bn;
    const Applet *a = aplt(nm);
    char lp[4096];
    snprintf(lp, sizeof lp, "%s/cmd/%s.lua", vp_libdir(), nm);
    if (a && (!vp_libhas(lp) || (o && v[1][8]))) {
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
  hk_enter(L, &m->pend, &m->mask, hook);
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
  int st = 0, sg = 0;
  if (lua_pcall(L, 1, 1, 0) && !(sg = sigerr(L))) {
    char mo[400];
    if (memout(mo, sizeof mo)) {
      vp_fflush(0);
      fflush(stdout);
      fprintf(stderr, "%s\n", mo);
      vcexit();
      _exit(1);
    }
    const char *em = vp_errtext(L);
    if (strstr(em, "not enough memory") || strstr(em, strerror(ENOMEM)))
      startnomem();
    fprintf(stderr, "main: %s\n", em);
    return 125;
  }
  if (sg)
    m->sigd = sg; // a signal that ended the start itself (--help into a closed pipe): die of it, as below
  st = sg ? 128 + sg : (int)lua_tointeger(L, -1);
  vp_fflush(0);
  fflush(stdout);
  pthread_mutex_lock(&mu);
  startprune(2000);
  pthread_mutex_unlock(&mu); // jobs still starting: until their code runs (bounded)
  {
    int sd = m->sigd;
    // the shell died of a signal it caught (to run its EXIT trap first): die of it, as a process would
    if (sd > 0 && sd < 32 && sd != SIGKILL && sd != SIGCHLD) {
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
