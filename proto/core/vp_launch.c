// SPDX-License-Identifier: MIT
// vp_launch.c - what core/vp.c's launches share: the limits a strand set with ulimit, for the process that gets them, and
// the hand-over of a strand's state to the process that becomes it. Moved out of core/vp.c. MIT
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/prctl.h>
#include <sys/ptrace.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include "vp_int.h"
#include "vp_strand.h"
// in a child between fork and exec: the limits its strand set (ulimit). Only setrlimit: safe after vfork. 0, or the errno
// of one that cannot be set: then the program is not started, it would run without it
int vp_limits(const Vp *v) {
  for (int k = 0; v && k < RLIM_NLIMITS; k++)
    if ((v->rlset & (1u << k)) && setrlimit(k, &v->rl[k]))
      return errno;
  return 0;
}
// the same in the shell's own process, for `exec`, and back when it failed. A hard limit once lowered cannot be raised
// again without privilege (then nonzero, and the soft one goes as high as it can): vp_tryexec comes first
int vp_limitsown(const Vp *v, struct rlimit *old) {
  for (int k = 0; k < RLIM_NLIMITS; k++)
    if (v->rlset & (1u << k))
      getrlimit(k, &old[k]);
  return vp_limits(v);
}
int vp_limitsback(const Vp *v, const struct rlimit *old) {
  int lost = 0;
  for (int k = 0; k < RLIM_NLIMITS; k++) {
    struct rlimit c;
    if (!(v->rlset & (1u << k)) || !setrlimit(k, &old[k]) || getrlimit(k, &c))
      continue;
    lost = 1;
    c.rlim_cur = old[k].rlim_cur < c.rlim_max ? old[k].rlim_cur : c.rlim_max;
    setrlimit(k, &c);
  }
  return lost;
}
// does v lower a hard limit of this process?
static int lowers(const Vp *v) {
  struct rlimit c;
  for (int k = 0; k < RLIM_NLIMITS; k++)
    if ((v->rlset & (1u << k)) && !getrlimit(k, &c) && v->rl[k].rlim_max < c.rlim_max)
      return 1;
  return 0;
}
// wait for p, our child, to end or stop, about MS milliseconds at most: 1 and *st, 0 it has not, -1 it is no child of ours
static int within(pid_t p, int *st, int ms) {
  for (long us = 20, left = ms * 1000L; left > 0; left -= us, us = us < 5000 ? 2 * us : us) {
    pid_t w = waitpid(p, st, __WALL | WUNTRACED | WNOHANG);
    if (w == p)
      return 1;
    if (w < 0 && errno != EINTR)
      return -1;
    usleep((useconds_t)us);
  }
  return 0;
}
// would execve(path, av, ev) under v's limits work? 0: yes, or it cannot be told; else its errno. For a shell that goes on
// when it fails (execfail, a prompt). Only the kernel knows (a busy file, a damaged one, no memory), and once the shell has
// lowered its own hard limits it is too late to ask. So a child tries it, traced: the kernel stops a traced process at the
// end of a successful execve, before the program's first instruction, and there it is killed. Any other end or stop, a
// signal's for one (an execve that fails past its point of no return, for want of address space, ends in SEGV), and any wait
// that takes too long says nothing: the shell then does what it would have done, and gets what the program gets. A child
// that cannot be traced (a sandbox; one that only pretends allows it a second time) does not try: the program must not run
// twice. Nor are EPERM and EACCES answers, which the tracing itself can cause (a security module). Not a vfork: a child
// that is stopped before its exec waits for us. Its end sends no signal (no CHLD trap runs for it). The caller has every
// signal blocked and keeps the reaper away: nothing here waits without a bound
int vp_tryexec(const char *path, char **av, char **ev, const Vp *v) {
  if (!v || !lowers(v))
    return 0;
  pid_t p = (pid_t)syscall(SYS_clone, 0, 0, 0, 0, 0);
  if (!p) {
    struct sigaction a = {0};
    a.sa_handler = SIG_DFL;
    sigaction(SIGTRAP, &a, 0); // (the stop is a TRAP: neither blocked nor ignored)
    sigset_t trap;
    sigemptyset(&trap);
    sigaddset(&trap, SIGTRAP);
    sigprocmask(SIG_UNBLOCK, &trap, 0);
    prctl(PR_SET_PDEATHSIG, SIGKILL); // (we are killed meanwhile: it does not go on without us)
    int e = vp_limits(v);
    if (!e && !ptrace(PTRACE_TRACEME, 0, 0, 0) && ptrace(PTRACE_TRACEME, 0, 0, 0)) {
      execve(path, av, ev);
      e = errno == EPERM || errno == EACCES ? 0 : errno;
    }
    _exit(e & 255);
  }
  int st = 0, w = p < 0 ? -1 : within(p, &st, 2000);
  if (w < 0 || (w && !WIFSTOPPED(st))) // (reaped: its number may be another's)
    return w > 0 && WIFEXITED(st) ? WEXITSTATUS(st) : 0;
  kill(p, SIGKILL);
  within(p, &st, 1000);
  return 0;
}
// (the limits for our own binary, DSH_RLIM: vp_rladd, vp_rlentry, core/vp_env.c)
void vp_limitsenv(Vp *m) {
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
// How a hand-over can end, when the message does not go out, or nobody is left to take it:
// - a signal ended the process before it took its state (ending, or the socket's other end is closed: EPIPE): one to our
//   whole group (a terminal's Ctrl-C, timeout, kill -- -PGID), which our traps handle but not a process that has just
//   started, or KILL from the out-of-memory killer. As in bash, that is a job that started and died: it stays unreaped for the reaper,
//   which gives it the status 128+signal, and the shell goes on;
// - the process ended by itself, with a status (its exec failed, or it refused its socket: strandchan in core/vp.c), or
//   by a signal that its own code or a sandbox raised: it could not become the strand. The launch is refused, with a
//   message, and never counts as a job that ran. The kernel tells the two apart in the way it ended (waitid);
// - the message could not be sent (no memory, too many descriptors in flight): the process has KILL, launch refused.
// In none of them has it run any of the script: it has the policy, the trust level, the limits and the code only from the
// state file. One that ends after its exec, when the message has gone out, is reaped as any job is: by a signal 128+signal; when it could
// not read the state it says so and ends with 125 or 126. One that is stopped (STOP, TSTP) keeps the message in its socket
// until it is continued; stopped before its exec, it holds us in vfork that long
// has our child ended, or begun to, without its exec? When vfork returns, the process has made its exec or is on its way
// out; in the second case its descriptors may still be open, and a message would go into a socket that nobody reads. The
// kernel marks a process as ending (PF_EXITING, in the flags of /proc/PID/stat) before it lets vfork return, so this is
// no matter of time. Without /proc only the EPIPE below tells. (our own child by its parent: a /proc of another PID
// namespace has others under these numbers)
static int ending(pid_t pid) {
  char p[64], b[512];
  snprintf(p, sizeof p, "/proc/%d/stat", (int)pid);
  int fd = open(p, O_RDONLY | O_CLOEXEC);
  if (fd < 0)
    return 0;
  ssize_t n;
  do
    n = read(fd, b, sizeof b - 1);
  while (n < 0 && errno == EINTR);
  close(fd);
  b[n > 0 ? n : 0] = 0;
  char *q = strrchr(b, ')'); // (the name before it may hold anything)
  int parent;
  unsigned flags;
  return q && sscanf(q + 1, " %*c %d %*d %*d %*d %*d %u", &parent, &flags) == 2 && parent == (int)getpid() && (flags & 4);
}
static int fromoutside(pid_t pid) { // the process has ended (or is about to): did a signal from outside end it?
  siginfo_t si = {0};
  int r;
  do
    r = waitid(P_PID, pid, &si, WEXITED | WNOWAIT);
  while (r && errno == EINTR);
  int s = si.si_status;
  return !r && si.si_code != CLD_EXITED && s != SIGSYS && s != SIGSEGV && s != SIGBUS && s != SIGILL && s != SIGFPE;
}
int vp_handover(int sk, pid_t pid, int in, int out) {
  if (ending(pid))
    return fromoutside(pid) ? 0 : EPIPE;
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
    k = sendmsg(sk, &mh, MSG_NOSIGNAL);
  while (k < 0 && errno == EINTR);
  if (k == 1)
    return 0;
  int e = k < 0 ? errno : EIO;
  if (e != EPIPE && e != ECONNRESET)
    kill(pid, SIGKILL);
  else if (fromoutside(pid))
    return 0;
  return e;
}
