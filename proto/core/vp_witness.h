// SPDX-License-Identifier: MIT
// vp_witness.h - part of core/vp.c (included there): was a signal sent to our process group, or to the shell alone? The
// kernel tells both the same way. It matters where a command runs as a strand in this process: the group's signal is the
// command's too, one for the shell alone is not, and its trap waits for the command. So once a strand that has set a trap
// waits for such a command (it "stands", vp.witness), a process of ours is in the group in the commands' place: the
// witness, this binary under a name of its own (witmain). It blocks every signal, so what kill(2) sends it stays pending
// from that moment on, whenever it runs, and its /proc/PID/status shows it.
// It is no child of the shell, or wait loops, `pgrep -P $$` and programs that count children would find it: a process that
// lives until the witness runs starts it (witbetween), and so it goes to init. (Or back to us, when we are the first
// process or a subreaper: then we take it away, witend, and only those who look at the processes see it.) What ties it to
// the shell is a socket, whose other end only sigwake has (that thread has a descriptor table of its own): when that end is
// closed, however the shell went, the kernel sends the witness KILL, and its ppoll returns.
// There is one, for all strands and as long as commands come. sigwake makes it. One that has a signal of the group is of
// no more use, as nothing takes a pending signal away: a new one takes its place. It goes when nobody has needed it for a
// second, when the last place for a process is wanted, with an exec and at the shell's end.
//
// The states, and what a signal does. A command is one that waits in a strand of ours, since a time (witat) at which it
// was settled whether there is a witness: also when none could be made (witborn). A signal from before that time is one
// before the command, which it does not touch: its trap runs first. No command that begins after a signal minds it. The
// cases are those of t/witness.py and, with *, of t/witstates.py; "ends": of the signal, status 128+N, then the trap.
//
//  state                     lone signal, a command runs    the group's                     while one starts, or after it
//  none, nobody has asked    the trap at once               as in ingroup, groupsender      none, leader
//  being made (witmaking)    before the command: early      the same: early                 starting, broken*
//  slow (witfd, no witpid)   ends: nobody can tell          ends; onward* late              slow*, adopted*: it stands when it runs
//  stands (witpid)           works on, then the trap:       ends: made, sleeps; each trap   onward* usual, renewed, named
//                            alone, toldalone               once, both in a row: twice*
//  stands, asked for 1.5 s   (it came alone, may be one of  ends: late, singly, quiet       twice* 900
//  (witlateuntil)            a row to each process)
//  told, being replaced      witpast, witbefore: it is      ends: taken, takenexit          a new one is made: made, onward*
//                            what the old one had
//  gives its place (witaway) judged before it goes: both*   the same: monitor*, crowded     none for a second: few*, scarce
//  gone without us           ends: ended                    ends: ended, dying*             a new one, 3 times: renewed, unwanted
//  none now (WITNOW)         ends: terminated alone         ends: terminated group          works: onward* clone, socket, last
//  none here (WITNONE)       ends: notours                  ends: nobody, refused, notours  works: onward* command, few* execve
//  stopped                   as when it stands            pending even stopped            KILL still ends it: gone*
//  zombie nobody takes       as when gone                 as when gone                    WITNOW after 200 ms: waitless
//  exec                      -                            -                               adopted: reaped first; else the
//                                                                                         socket closes on exec: execed*
//  exec fails, shell stays   as before if still there     the same                        replaced on demand: execfailed*
//  the shell's end           -                              -                               dies, killed, orphan, leaves, gone*
// A signal that only the witness has got is nobody's: stray*. Which place is one that a witness can live in: nobody, hidden*.
#include <sys/prctl.h>
#include <sys/socket.h>
#define WITNAME "signal-witness"
#define WITIDLE 1000000000LL  // ns
#define WITLATE 1500000000LL  // ns: how long after the shell its group may get the same signal
#define WITSLACK 50000000LL   // ns
enum { WITNOW = -1, WITNONE = -2 }; // witpid: none could be made just now; none can live here
static atomic_int witpid;           // 0: none
static _Atomic long long witborn, witused; // since when it stands, or none could be made
// sigwake: the signals that the shell had not taken yet when this one began, and those that the one before had: a command
// that starts may see them and ask for a new one before the shell's handler runs
static unsigned long long witbefore, witpast;
static char witwant;          // mu: a strand waits for one
static _Atomic long long witfull; // when the last place was wanted for something else: none is made for a while
// sigwake's from here on: the socket (with no witpid: of one that has not said yet that it runs) and the process
static atomic_int witfd = -1;
static int witchild;
static int witlost; // how often one ended without us: after the third no other is made
static int witours; // we get the orphans, and so the witness, ourselves
static long long witlateuntil;
// the start of the process, when it is the witness: by its name and its only variable, which nobody inherits, as it starts
// nothing. Every signal is blocked. It sleeps once, or ends: whatever a sandbox refuses, it uses no processor time. The
// kernel sends no KILL for what was before O_ASYNC; ppoll sees that too. Started by anybody else it says so and ends
static void witmain(int c, char **v) {
  const char *e = c == 1 && !strcmp(v[0], WITNAME) ? getenv("DSH_WITNESS") : 0;
  if (!e)
    return;
  char name[16];
  snprintf(name, sizeof name, "witness-%d", atoi(e));
  prctl(PR_SET_NAME, name, 0, 0, 0);
#if !DSH_RELEASE
  slowinit();
  SLOW(SLOW_WITNESS);
#endif
  struct pollfd p = {0, POLLIN, 0};
  struct stat st;
  if (fstat(0, &st) || !S_ISSOCK(st.st_mode) || chdir("/")) {
    dprintf(2, WITNAME ": started by dialectsh only\n"); // (the shell's has no descriptors but the socket)
    _exit(125);
  }
  fcntl(0, F_SETOWN, getpid());
  if (!fcntl(0, F_SETSIG, SIGKILL)) // (else the signal were IO, which is blocked)
    fcntl(0, F_SETFL, O_ASYNC | O_NONBLOCK);
  if (write(0, "", 1) == 1) {
    SLOW(SLOW_ARMED);
    ppoll(&p, 1, 0, 0);
  }
  _exit(0);
}
typedef struct {
  int fd;
  pid_t pid;
  char **av, **ev;
} WitStart;
// the process in between. It shares our memory, and its end sends no signal (vp_memfd.c), so neither the reaper nor a CHLD
// trap sees it
static int witbetween(void *a) {
  WitStart *w = a;
  pid_t p = vfork();
  if (!p) {
    if (dup2(w->fd, 0) == 0) // (never 0 itself: the shell's end has the lower number)
      execve("/proc/self/exe", w->av, w->ev);
    _exit(127);
  }
  w->pid = p;
  return 0;
}
// PID is witness of this shell (its name says so: numbers come again)
static int witis(int pid, Status *st) {
  char name[16];
  snprintf(name, sizeof name, "witness-%d", getpid());
  return procstatus(pid, st) && !strcmp(st->name, name);
}
// (of a signal before this moment a new witness may know nothing, and it was before the command)
static void witbegin(void) {
  atomic_store(&witborn, nsnow());
  witbefore = coming(~0ull);
}
// can one live here? Who gets the children that have lost their parent must wait for them. We do, when that is us; so does
// the first process of the system, which may be hidden from us (Android, hidepid; a kernel without such name spaces has
// no file for them). That of another name space may be a container's own command: only an init does by its name
static int witplace(void) {
  static int can;
  char b[32];
  int sub = 0;
  if (can)
    return can > 0;
  witours = getpid() == 1 || (!prctl(PR_GET_CHILD_SUBREAPER, &sub, 0, 0, 0) && sub);
  ssize_t k = readlink("/proc/self/ns/pid", b, sizeof b - 1);
  b[k > 0 ? k : 0] = 0;
  can = witours || (k < 0 ? errno == ENOENT : !strcmp(b, "pid:[4026531836]")) ? 1 : -1;
  procread(1, "comm", b, sizeof b);
  b[strcspn(b, "\n(")] = 0; // ("init(Debian)": WSL)
  static const char *const n[] = {"systemd", "init", "tini", "docker-init", "podman-init", "catatonit", "dumb-init", "s6-svscan",
                                  "runit", "openrc-init", "dinit", "finit", "procd", "bwrap", "firejail", "pause", "launchd"};
  for (size_t i = 0; i < sizeof n / sizeof *n; i++)
    if (!strcmp(b, n[i]))
      can = 1;
  return can > 0;
}
// a byte from it: 1 it runs, 0 it has ended, -1 neither yet. (A stop and a continue end a call that has a limit of time)
static int withear(int flags) {
  char c;
  ssize_t k;
  while ((k = recv(witfd, &c, 1, flags)) < 0 && errno == EINTR)
    ;
  return (int)k;
}
// it goes, also when it is stopped or still being started; to: 0, or WITNOW when none is to be made for those that wait now
static int witold; // the first that ended and was not seen gone
static long long witoldat;
static void witend(int to) {
  int k;
  if (witfd >= 0) {
    while ((k = withear(MSG_DONTWAIT)) > 0)
      ;
    if (k < 0) // (who holds the other end is there, and the number is its own)
      kill(witchild, SIGKILL);
    else // killed by somebody, or a sandbox lets it not sleep
      witlost++;
    shutdown(witfd, SHUT_WR); // wake ppoll even if kill was refused; still wait for the peer to close
    while ((k = withear(0)) > 0)
      ;
    Status st;
    if (witours && witis(witchild, &st)) // (without a word: no job, no end of a child. The reaper may have been faster)
      waitpid(witchild, 0, k ? WNOHANG : 0);
    close(witfd);
    atomic_store(&witfd, -1);
    if (!witold) {
      witold = witchild;
      witoldat = nsnow();
    }
  }
  atomic_store(&witpid, to);
}
// Outside mu, keep our reaper from taking the witness between identifying it and waiting.
static void witretire(int to) {
  if (witours)
    pthread_mutex_lock(&mu);
  witend(to);
  if (witours)
    pthread_mutex_unlock(&mu);
}
// a process for it is started -> done
static int witfork(void) {
  enum { STACK = 64 << 10 };
  int sv[2];
  if (socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, sv))
    return 0;
  char e[48], lib[4096], *av[] = {WITNAME, 0}, *ev[] = {e, 0, 0, 0};
  const char *l = getenv("LD_LIBRARY_PATH"); // (the binary may need it)
  snprintf(e, sizeof e, "DSH_WITNESS=%d", getpid());
#if !DSH_RELEASE
  char slow[64];
  const char *s = getenv("DSH_TESTSLOW");
  if (s && snprintf(slow, sizeof slow, "DSH_TESTSLOW=%s", s) < (int)sizeof slow)
    ev[1] = slow;
#endif
  if (l && snprintf(lib, sizeof lib, "LD_LIBRARY_PATH=%s", l) < (int)sizeof lib)
    ev[ev[1] ? 2 : 1] = lib;
  WitStart w = {sv[1], 0, av, ev};
  char *stk = malloc(STACK);
  pid_t p = stk ? CLONE(witbetween, stk + STACK - ((uintptr_t)(stk + STACK) & 15), CLONE_VM | CLONE_VFORK, &w) : -1;
  while (p > 0 && waitpid(p, 0, __WALL) < 0 && errno == EINTR)
    ;
  free(stk);
  close(sv[1]);
  struct timeval t = {2, 0};
  setsockopt(sv[0], SOL_SOCKET, SO_RCVTIMEO, &t, sizeof t);
  witchild = w.pid;
  if (w.pid > 0)
    atomic_store(&witfd, sv[0]);
  else {
    close(sv[0]);
    atomic_store(&witfull, nsnow());
  }
  return w.pid > 0;
}
// those of m that end a program
static unsigned long long witends(unsigned long long m) {
  for (int s = 1; m && s < 64; s++)
    if (HARMLESS(s))
      m &= ~BIT(s);
  return m;
}
// -> its number, WITNOW or WITNONE. One that takes long to start is left to it, and stands as soon as it runs
static int witstart(void) {
  Status st;
  int slow = witfd >= 0;
  if (witold && !(witis(witold, &st) && st.state == 'Z'))
    witold = 0;
  if (!slow) {
    if (witlost > 2 || !witplace())
      return WITNONE;
    // (witold: nobody waits for it, a subreaper that does not)
    if ((witold && nsnow() - witoldat > WITIDLE / 5) || nsnow() - atomic_load(&witfull) < WITIDLE || !witfork())
      return WITNOW;
  }
  witbegin();
  int k = withear(slow ? MSG_DONTWAIT : 0);
  if (k < 0)
    return WITNOW;
  int is = witis(witchild, &st);
  if (k && is && !(slow && witends(st.pend))) // (what a slow one has got since is told already)
    return witchild;
  if (k && !is) // no /proc, or another program: /proc/self/exe is Android's linker64, qemu
    witlost++;
  witretire(WITNOW);
  atomic_store(&witfull, nsnow());
  return WITNOW;
}
// not sigwake, mu not held: sigwake is to end it, and has when this returns
static int witleave(int how) {
  if (atomic_load(&witfd) < 0 && !atomic_load(&witmaking))
    return 0;
  atomic_fetch_or(&witaway, how);
  sem_post(&sigsem);
  for (int t = 0; atomic_load(&witaway) & how && t < 5000; t++)
    usleep(20);
  return 1;
}
// a process or thread could not be started (e): is that because the witness has the last place, or is just being made? It
// gives way then. (Or it has for another thread, a moment ago: there may be two places by now)
static int witspare(int e) {
  if (e != EAGAIN || witleave(WITPLACE))
    return e == EAGAIN;
  if (nsnow() - atomic_load(&witfull) > WITSLACK)
    return 0;
  usleep(1000);
  return 1;
}
// mu held: does a strand wait with a witness, since `at` or earlier, but later than `from`?
static int witusers(long long from, long long at) {
  for (Vp *v = all; v; v = v->next) {
    long long t = atomic_load(&v->witat);
    if (!v->done && t > from && t <= at)
      return 1;
  }
  return 0;
}
// the signals it has; ~0: that cannot be told. It is gone or going (KILL is its end)
static unsigned long long witbits(void) {
  Status st;
  int p = atomic_load(&witpid);
  return p > 0 && witis(p, &st) && st.state != 'Z' && !(st.pend & BIT(SIGKILL)) ? st.pend : ~0ull;
}
// those that it has and nobody has been told of since it stands. When that cannot be told there are none
static unsigned long long witnews(void) {
  unsigned long long m = witbits();
  if (m == ~0ull)
    return 0;
  for (int s = 1; m && s < 64; s++)
    if (atomic_load(&sigtold[s]) >= atomic_load(&witborn))
      m &= ~BIT(s);
  return m;
}
// vp.witness() -> t, made: from now on the calling strand waits for commands of ours: one stands, new if this one has had a
// signal already (of the group, or by its pid) or has gone. It could not be made: every signal counts as the group's.
// made: that took a moment, in which a signal may have come: one before the command (rt/apart.lua)
// vp.witness(t): it does so no more, or as before (0: not at all; a trap's commands begin with that).
// The first command that waits within a wait has that one's time: a last stage that runs in the shell itself is fed by
// what was started before it. The next ones (it is a loop) have their own. The lowest bit of the time says: none yet
static int l_witness(lua_State *L) {
  Vp *v = vp_cur;
  long long was = atomic_load(&v->witat);
  int made = 0;
  if (!lua_isnoneornil(L, 1))
    atomic_store(&v->witat, luaL_checkinteger(L, 1));
  else if (was & 1)
    was &= ~1LL; // (which is what is set when this one is over)
  else if (atomic_load(&swon)) {
    long long from = nsnow(); // (a signal from now on is the command's: launch, missed)
    pthread_mutex_lock(&mu);
    int p = atomic_load(&witpid);
    if (p != WITNONE && (p <= 0 || witends(witbits()))) {
      witwant = 1;
      sem_post(&sigsem);
      while (witwant)
        condwait();
      from = atomic_load(&witborn);
      made = 1;
    }
    atomic_store(&v->witat, was ? from & ~1LL : from | 1);
    pthread_mutex_unlock(&mu);
  }
  atomic_store(&witused, nsnow());
  lua_pushinteger(L, was);
  lua_pushboolean(L, made);
  return 2;
}
// vp.became(on): the command that the calling strand starts now is its last, and it ends with its status. A program has the
// group's signals from the kernel, and what it makes of them stands (isprog)
static int l_became(lua_State *L) {
  vp_cur->became = (char)lua_toboolean(L, 1);
  return 0;
}
// mu held, sigwake: was signal s the group's? -1: nobody can tell, and no command of ours runs that would have to know
static int witnessed(int s) {
  long long t = atomic_load(&sigtime[s]), born = atomic_load(&witborn), told = atomic_load(&sigtold[s]);
  int before = witbefore & BIT(s) && t >= born, past = witpast & BIT(s);
  int young = atomic_load(&witpid) > 0 && t >= born;
  witbefore &= ~BIT(s);
  witpast &= ~BIT(s);
  if (young && witbits() & BIT(s))
    return 1;
  if (young && !before)
    return 0;
  if (before) // (when the handler ran is not when it came)
    t = born - 1;
  // (one that came while the one before was passed on is that one: two that pend are one for a process as well)
  if (!past && t < born && told > t - WITSLACK && !witusers(told, t))
    return 0;
  return past || witusers(0, t) ? 1 : -1; // (one from before the command is not the command's)
}
// mu held, sigwake: the group's signal has been passed on to the strands and applets: this witness has done its work
static void wittold(void) {
  if (witusers(0, LLONG_MAX))
    witwant = 1; // (the next one is made at once)
  else
    witend(0);
}
// mu held, sigwake: a supervisor may signal every process of a group by itself, the shell first. So after a signal that seemed to
// be the shell's alone the witness is asked again for a while: what it has got since is the strands' and applets' too.
// (Processes have it from that supervisor themselves)
static void witlate(void) {
  unsigned long long m = witnews();
  long long now = nsnow();
  int told = 0;
  if (!m || atomic_load(&swin) != atomic_load(&swdone))
    return;
  gskipproc = 1;
  gskipseq = atomic_load(&swin) + 1;
  for (int s = 1; s < 64; s++) {
    if (!(m & BIT(s)) || now - atomic_load(&sigtime[s]) > WITLATE)
      continue;
    told = 1;
    atomic_store(&sigcls[s], 1);
    atomic_store(&sigtold[s], now);
    for (Vp *w = all; w; w = w->next)
      if (w->parent == mainvp->id && w != mainvp && !w->done && w->kind != K_PROC)
        groupsig(w, s);
  }
  gskipproc = 0;
  if (!told)
    return;
  kickmon();
  wittold();
}
// mu held, sigwake: this one goes: what it has is passed on, or kept for the signal that is on its way to the shell
static void witsave(void) {
  witlate();
  witpast = witnews();
}
// sigwake is asked for its place, or to end it with the shell. The signals that have come are judged by then
static void witgive(void) {
  Status st;
  int p = witfd >= 0 ? witchild : 0, how = atomic_load(&witaway);
  pthread_mutex_lock(&mu);
  witsave();
  pthread_mutex_unlock(&mu);
  witretire(WITNOW);
  witbegin();
  // (it has its place until init has waited for it; at our end it is enough that it runs no more)
  for (int t = 0; p && t < 1000 && witis(p, &st) && (how & ~WITBYE || st.state != 'Z'); t++)
    usleep(100);
  if (how & ~WITBYE)
    atomic_store(&witfull, nsnow());
  atomic_fetch_and(&witaway, ~how);
  pthread_mutex_lock(&mu);
  if (how & WITMON)
    kickmon();
  pthread_mutex_unlock(&mu);
}
// sigwake: a new one, when one is wanted (all signals are blocked here, and so in it from the start). nap: when the
// witness is to be looked at. -> the same, or a second when one stands
static long witmake(long nap) {
  pthread_mutex_lock(&mu);
  int make = witwant;
  if (make)
    witsave();
  atomic_store(&witmaking, make);
  pthread_mutex_unlock(&mu);
  if (make) {
    if (atomic_load(&witpid) > 0)
      witretire(0);
    int p = witstart();
    if (p < 0)
      witbegin();
    pthread_mutex_lock(&mu);
    atomic_store(&witpid, p);
    witwant = 0;
    atomic_store(&witmaking, 0);
    pthread_cond_broadcast(&cv);
    pthread_mutex_unlock(&mu);
  }
  return nap || witfd < 0 ? nap : atomic_load(&witpid) > 0 ? WITIDLE : WITIDLE / 10;
}
// mu held, sigwake: nothing came for `nap` ns. -> how long to sleep next, 0: until something comes
static long witnap(long nap) {
  long long now = nsnow();
  if (now < witlateuntil) {
    witlate();
    return nap < 50000000 ? 2 * nap : nap;
  }
  if (witfd < 0)
    return 0;
  int users = witusers(0, LLONG_MAX);
  if (users && atomic_load(&witpid) <= 0) { // (it takes long to start: it stands when it runs)
    witwant = 1;
    return nap < WITIDLE / 4 ? 2 * nap : nap;
  }
  if (users)
    return nap < WITIDLE ? WITIDLE : nap < 4 * WITIDLE ? 2 * nap : nap;
  if (now - atomic_load(&witused) < WITIDLE)
    return WITIDLE;
  witend(0);
  return 0;
}
// child w, a strand or applet of vp_cur, has ended by itself with status 0 (told, born, over: w's). -> the signal that
// should have ended it, or 0: what fed it died of one, and it saw the end of its input before the signal got to it. It is
// one that the witness has soon after that end, or one of the group that came while the shell stood for w, or soon after
// (the handler runs a little later than the kill)
static int missed(unsigned long long told, long long born, long long over) {
  long long at = atomic_load(&vp_cur->witat), since = at && at < born ? at : born;
  unsigned long long m = at && nsnow() - over < WITSLACK ? witbits() : 0;
  if (m == ~0ull) // (then only the signals that have come count)
    m = 0;
  told |= atomic_load(&vp_cur->ignmask);
  for (int s = 1; s < 32; s++) {
    long long t = atomic_load(&sigtold[s]);
    if (!HARMLESS(s) && !(told & BIT(s)) && (m & BIT(s) || (t >= since && over > t - WITSLACK)))
      return s;
  }
  return 0;
}
