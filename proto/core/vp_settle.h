// SPDX-License-Identifier: MIT
// vp_settle.h - part of core/vp.c (included there): a signal from outside on its way to the strands. It pends in the
// process, its handler runs in the main thread, the handler has counted it (swin), sigwake has posted it (swdone). Who
// must know of a signal that came before something else waits for these in that order: one on its way is then seen in
// one of the looks. sigwake says when it has posted (cv); for the steps before that the kernel has no event, so they are
// looked at again, after longer and longer pauses. The limits are for a signal that does not come through
#define SETTLE_LONG 10000000000LL // ns: a protection against a hang, no more
#define SETTLE_SHORT 200000000LL  // ns: where the wait only puts things in order
#define SETTLE_GAP 200000LL       // ns of the main thread's own time: for MAINRUNS
static atomic_int sgown[65]; // we are sending that signal to our whole group (killgroup)
// the witness (core/vp_witness.h), for what comes before it
static int witspare(int e), witleave(int how);
static int missed(unsigned long long told, long long born, long long over);
static atomic_int witpid, witfd, witmaking; // sigwake makes it (set with mu held)
static int witours;
// sigwake is asked to end it: its place is wanted, at our end, for the monitor
enum { WITPLACE = 1, WITBYE = 2, WITMON = 4 };
static atomic_int witaway;

// tests of these steps (DSH_TESTSLOW=STEP[:MS]; compiled into development builds only): 2 s of sleep, or MS, at one of
// them. main: the main thread takes no signal for that long when it first waits for a child or a strand; launch: before
// each start, when what is started is on the lists already; witness: before it asks to end with its shell; armed:
// after that, before it waits for the end itself
#if DSH_RELEASE
#define SLOW(step) ((void)0)
#define slowmain() ((void)0)
#else
enum { SLOW_COUNT = 1, SLOW_PASS, SLOW_POST, SLOW_MAIN, SLOW_LAUNCH, SLOW_WITNESS, SLOW_ARMED };
static int slowstep, slowms = 2000;
static void slowinit(void) {
  static const char *const n[] = {"count", "pass", "post", "main", "launch", "witness", "armed"};
  const char *e = getenv("DSH_TESTSLOW");
  size_t k = e ? strcspn(e, ":") : 0;
  for (int i = 0; k && i < SLOW_ARMED; i++)
    if (strlen(n[i]) == k && !memcmp(e, n[i], k))
      slowstep = i + 1;
  if (k && e[k])
    slowms = atoi(e + k + 1);
}
static void SLOW(int step) {
  if (slowstep != step)
    return;
  struct timespec t = {slowms / 1000, slowms % 1000 * 1000000L};
  while (nanosleep(&t, &t) && errno == EINTR)
    ;
}
// mu held
static void slowmain(void) {
  if (slowstep != SLOW_MAIN)
    return;
  sigset_t a, o;
  sigfillset(&a);
  pthread_mutex_unlock(&mu);
  pthread_sigmask(SIG_SETMASK, &a, &o);
  SLOW(SLOW_MAIN);
  slowstep = 0;
  pthread_sigmask(SIG_SETMASK, &o, 0);
  pthread_mutex_lock(&mu);
}
#endif

static long long nsnow(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec * 1000000000LL + t.tv_nsec;
}
// mu held: until something happens (cv), at most ns (under a second)
static void condwaitns(long ns) {
  struct timespec t;
  clock_gettime(CLOCK_REALTIME, &t);
  t.tv_nsec += ns;
  if (t.tv_nsec >= 1000000000) {
    t.tv_sec++;
    t.tv_nsec -= 1000000000;
  }
  pthread_cond_timedwait(&cv, &mu, &t);
}
static unsigned long long startblk; // blocked when we were started, and so for good: never on its way
// a signal that pends goes to a handler, or ends us. (One that stops us is the kernel's business: nothing waits for it)
static int acts(int s) {
  struct sigaction q;
  if (s == SIGCHLD || s == SIGWAKE || s == SIGSTOP || sigaction(s, 0, &q) || q.sa_handler == SIG_IGN)
    return 0;
  return q.sa_handler != SIG_DFL ||
         !(s == SIGCONT || s == SIGURG || s == SIGWINCH || s == SIGTSTP || s == SIGTTIN || s == SIGTTOU);
}
static int procread(int pid, const char *name, char *b, size_t n) {
  char fn[64];
  snprintf(fn, sizeof fn, "/proc/%d/%s", pid, name);
  int f = open(fn, O_RDONLY | O_CLOEXEC);
  ssize_t k = f < 0 ? 0 : read(f, b, n - 1);
  if (f >= 0)
    close(f);
  b[k > 0 ? k : 0] = 0;
  return k > 0;
}
// /proc/PID/status: the masks as BIT has them, pend: the signals of a thread and those of the process. ~0: no such line
typedef struct {
  char name[24], state;
  unsigned long long pend, blocked;
} Status;
static void statusline(const char *l, Status *st) {
  static const char *const n[] = {"Name:\t", "State:\t", "SigPnd:\t", "ShdPnd:\t", "SigBlk:\t"};
  int i = 0;
  while (i < 5 && strncmp(l, n[i], strlen(n[i])))
    i++;
  if (i == 5)
    return;
  l += strlen(n[i]);
  unsigned long long m = i > 1 ? strtoull(l, 0, 16) << 1 : 0;
  if (!i)
    snprintf(st->name, sizeof st->name, "%s", l);
  else if (i == 1)
    st->state = *l;
  else if (i == 4)
    st->blocked = m;
  else
    st->pend = i == 2 ? m : st->pend == ~0ull ? m : st->pend | m;
}
// (the line of the groups may have any length)
static int procstatus(int pid, Status *st) {
  char b[4096], *l, *e;
  size_t n = 0;
  int skip = 0;
  *st = (Status){.pend = ~0ull, .blocked = ~0ull};
  snprintf(b, sizeof b, "/proc/%d/status", pid);
  int f = open(b, O_RDONLY | O_CLOEXEC);
  if (f < 0)
    return 0;
  for (ssize_t k; st->blocked == ~0ull && (k = read(f, b + n, sizeof b - 1 - n)) > 0;) {
    b[n += (size_t)k] = 0;
    for (l = b; (e = strchr(l, '\n')); l = e + 1, skip = 0) {
      *e = 0;
      if (!skip)
        statusline(l, st);
    }
    n -= (size_t)(l - b);
    memmove(b, l, n);
    if (n > sizeof b / 2) {
      skip = 1;
      n = 0;
    }
  }
  close(f);
  return st->state != 0;
}
// those of m whose handler runs in the main thread, or is about to: the kernel blocks a signal there meanwhile, which
// shows before the handler has counted it. A launch blocks all for a moment, which says nothing. MAINRUNS as well: the
// thread is not asleep, so it can be at the point where the kernel has taken a signal and not blocked it yet (seen a few
// times in a million): neither look shows that one
#define MAINRUNS BIT(0)
static unsigned long long mainhandles(unsigned long long m) {
  Status st;
  if (!procstatus(getpid(), &st))
    return 0;
  unsigned long long k = st.blocked, all31 = 0xfffffffe & ~BIT(SIGKILL) & ~BIT(SIGSTOP);
  unsigned long long runs = st.state == 'R' ? MAINRUNS : 0;
  return runs | (((k | startblk) & all31) == all31 ? 0 : k & ~startblk & m);
}
// the signals that have not been counted yet: those that pend, and of m those whose handler runs
static unsigned long long coming(unsigned long long m) {
  unsigned long long c = 0;
  sigset_t p;
  if (!sigpending(&p))
    for (int s = 1; s < 32; s++)
      if (sigismember(&p, s) && !(startblk & BIT(s)) && acts(s))
        c |= BIT(s);
  return m ? c | mainhandles(m) : c;
}
// is what was counted up to q posted? (sigwake that did not come round within the long limit is not waited for again
// until it has: swlate)
static atomic_int swlate;
static int posted(unsigned q) {
  if (!atomic_load(&swon))
    return 1;
  if ((int)(atomic_load(&swdone) - q) >= 0) {
    atomic_store(&swlate, 0);
    return 1;
  }
  return atomic_load(&swlate);
}
// the processor time the main thread has used (0: not known). It passes the point of MAINRUNS within some microseconds
// of it, however long it has to wait for a processor there
static long long maincpu(void) {
  clockid_t c;
  struct timespec t;
  if (pthread_getcpuclockid(mainvp->th, &c) || clock_gettime(c, &t))
    return 0;
  return t.tv_sec * 1000000000LL + t.tv_nsec;
}
// signals posted to the main strand that end it, and with it this process, its threads too. Once a command of a strand is
// seen to have died of the same one, the strands are ended by it as well (endgroup, core/vp_reap.h), and do not go on
// with the next command while the main strand runs a trap on EXIT. Not INT, which a shell holds while a command runs
static _Atomic unsigned long long dying;
// was process pid sent signal s? One that a signal ends keeps it among those that pend for the process until it is reaped,
// and kill(-PGID) signals the newest members first: when our handler has it, our children have it too (measured: 80,000
// of 80,000 times, and never when we were signalled alone). One that catches or ignores s has not
static int hassignal(int pid, int s) {
  Status st;
  return procstatus(pid, &st) && st.pend & BIT(s);
}
// mu held
static void maindies(int s, unsigned seq) {
  if (s >= 32 || s == SIGINT || HARMLESS(s) || (atomic_load(&mainvp->trapmask) | atomic_load(&mainvp->ignmask)) & BIT(s))
    return;
  if (!(atomic_load(&dying) & BIT(s))) {
    // who had it is settled now, before the main strand runs a trap: what that trap starts, or ends (a server by its pid
    // file), is none of them. A command that is just being started counts as signalled, a strand as one that was there
    for (Vp *w = all; w; w = w->next)
      if (w != mainvp && !w->done && (w->kind != K_PROC || (w->ended ? w->endsig == s : !w->ready || hassignal(w->id, s))))
        w->had |= BIT(s);
    for (Vp *w = all; w; w = w->next)
      if (w->kind == K_PROC && w->ready && (int)(w->sigseen - seq) < 0) // (as groupsig: not one started since)
        w->past |= BIT(s);
  }
  atomic_fetch_or(&dying, BIT(s));
}
// mu held: v had a signal that ends it (INT that it holds until its command is done does not)
static int isended(const Vp *v) {
  unsigned long long t = v->told & ~v->wce & ~atomic_load(&v->trapmask) & ~atomic_load(&v->ignmask);
  for (int s = 1; t && s < 64; s++)
    if (t & BIT(s) && !HARMLESS(s))
      return 1;
  return 0;
}
// what the handler took from outside is posted. Not with mu held, nor in sigwake
static void swsettle(void) {
  unsigned q = atomic_load(&swin);
  if (posted(q))
    return;
  long long t = nsnow();
  pthread_mutex_lock(&mu);
  while (!posted(q)) {
    if (nsnow() - t >= SETTLE_LONG)
      atomic_store(&swlate, 1);
    else
      condwaitns(50000000);
  }
  pthread_mutex_unlock(&mu);
}
// a real signal sent to this process before a strand of ours was sent one through the table is posted first: `kill -TERM
// $$ $kid` runs the shell's TERM trap before the shell goes on from the command that died, as in bash, also when $kid is
// a strand
static void sigsettle(void) {
  long long t = nsnow();
  while ((coming(0) || !posted(atomic_load(&swin))) && nsnow() - t < SETTLE_SHORT)
    usleep(50);
}
// a strand is about to start a process: a signal that came before is posted first. The kernel sent it to the group as it
// was then, and the new process gets it from us only when the handler had not counted it before the process was there
// (sigseen). One that does not come through is not waited for again until it has. The main strand need not look: its
// own thread runs the handler, before the new process is recorded
static void launchsettle(void) {
  static _Atomic unsigned long long stuck;
  const unsigned long long outside = 0xfffffffe & ~BIT(SIGCHLD) & ~MAINRUNS;
  if (vp_cur == mainvp || !atomic_load(&swon))
    return;
  long long t = nsnow(), age;
  // c: those on their way at the first look, and in every one since; q: what was counted by then. In a flood one of a kind
  // is always on its way: after 64 more none is left of the first look (31 kinds, one that pends and one in the handler)
  unsigned long long c = outside;
  unsigned q = atomic_load(&swin);
  for (int counted = 0; !counted || !posted(q);) {
    if (!counted && atomic_load(&swin) - q >= 64)
      c &= atomic_load(&stuck);
    if (!counted && !((c &= coming(outside)) & ~atomic_load(&stuck))) {
      q = atomic_load(&swin);
      counted = 1;
      continue;
    }
    if ((age = nsnow() - t) >= SETTLE_LONG) {
      if (counted)
        atomic_store(&swlate, 1);
      break;
    }
    usleep(age < 1000000 ? 50 : age > 20000000 ? 5000 : age / 4000);
  }
  atomic_store(&stuck, c);
}
