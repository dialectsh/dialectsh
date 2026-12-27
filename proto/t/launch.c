// SPDX-License-Identifier: MIT
// launch.c - preloaded by t/launch.sh: one fault in the launch of a process, by LAUNCH_FAULT. "take" is the time between
// the start of a process that is to be a strand and the moment it has its state; the fault comes in the LAUNCH_NTH of
// them (default 1; counted over all processes by the bytes of the file LAUNCH_HIT, which gets one for each)
//   exec:N      signal N ends the process just before its exec of our binary: it is dead when its state is sent
//   group:N     the same, and the shell that starts it gets the signal too, as from timeout or a terminal
//   start:N     signal N ends it in the new program, before the first line of main, when its state has been sent
//   leave:N     it ends by itself with status N just before its exec: nobody takes the state
//   stop        it is stopped before main, and continued a moment later
//   send        its state cannot be sent (ENOBUFS)
//   dup2:E      the LAUNCH_NTH dup2 onto another number fails with errno E
//   pipe        PIPE comes from another process as our program begins, at its call of signal(CHLD)
// and for every process, each time with a byte in LAUNCH_HIT:
//   limit:N     resource N cannot be limited (setrlimit: EPERM), from the LAUNCH_NTH time on
//   read        a read of 64 KiB from a pipe fails (EIO)
//   ptrace      a process cannot be traced (EPERM)
//   traceme     the same, but the call says it worked (a sandbox's filter that answers 0)
//   denied:P    the first exec of P is refused (EACCES), as a security module does to a traced process; then it works
//   change:P    as long as nothing is traced, exec of P works, then it fails (ETXTBSY)
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ptrace.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>
extern char **environ;
static const char *fault = "", *mark;
static int nth = 1;
// LAUNCH_FAULT is NAME[:VALUE]: the value (0: none), or 0 when it is another fault
static const char *is(const char *name) {
  size_t n = strlen(name);
  return strncmp(fault, name, n) || (fault[n] && fault[n] != ':') ? 0 : fault[n] ? fault + n + 1 : "0";
}
static long note(void) { // how many there are with this one
  struct stat st;
  int f = open(mark, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0600);
  ssize_t w = write(f, "x", 1);
  (void)w;
  long n = fstat(f, &st) ? 0 : (long)st.st_size;
  close(f);
  return n;
}
static void die(int sig) {
  signal(sig, SIG_DFL);
  sigset_t none;
  sigemptyset(&none);
  sigprocmask(SIG_SETMASK, &none, 0);
  kill(getpid(), sig);
}
static void rest(long ms) {
  struct timespec t = {ms / 1000, ms % 1000 * 1000000};
  while (nanosleep(&t, &t) && errno == EINTR)
    ;
}
// another process, which has no parent to hear of its end, sends us sig after ms milliseconds
static void sendme(int sig, long ms) {
  pid_t me = getpid();
  if (!syscall(SYS_clone, 0, 0, 0, 0, 0)) {
    rest(ms);
    kill(me, sig);
    _exit(0);
  }
}
__attribute__((constructor)) static void start(void) {
  if (getenv("LAUNCH_NTH"))
    nth = atoi(getenv("LAUNCH_NTH"));
  mark = getenv("LAUNCH_HIT");
  if (mark && getenv("LAUNCH_FAULT"))
    fault = getenv("LAUNCH_FAULT");
  if (!getenv("DSH_STRAND"))
    return;
  if (is("start") && note() == nth) {
    rest(100);
    die(atoi(is("start")));
  }
  if (is("stop") && note() == nth) {
    sendme(SIGCONT, 200);
    kill(getpid(), SIGSTOP);
  }
}
__sighandler_t signal(int sig, __sighandler_t h) {
  struct sigaction a = {0}, o;
  a.sa_handler = h;
  if (is("pipe") && sig == SIGCHLD && note() == nth) {
    sendme(SIGPIPE, 0);
    rest(200);
  }
  return sigaction(sig, &a, &o) ? SIG_ERR : o.sa_handler;
}
int execve(const char *p, char *const *av, char *const *ev) {
  int strand = 0;
  for (char *const *e = ev; *e; e++)
    strand |= !strncmp(*e, "DSH_STRAND=", 11);
  if (strand && is("exec") && note() == nth)
    die(atoi(is("exec")));
  if (strand && is("group") && note() == nth) {
    kill(getppid(), atoi(is("group"))); // (one signal to the group would reach us first, and the shell perhaps too late)
    die(atoi(is("group")));
  }
  if (strand && is("leave") && note() == nth)
    _exit(atoi(is("leave")));
  if (is("change") && !strcmp(p, is("change")) && note() > 1) {
    errno = ETXTBSY;
    return -1;
  }
  if (is("denied") && !strcmp(p, is("denied")) && note() == 1) {
    errno = EACCES;
    return -1;
  }
  return (int)syscall(SYS_execve, p, av, ev);
}
ssize_t sendmsg(int s, const struct msghdr *m, int f) {
  if (is("send") && note() == nth) {
    errno = ENOBUFS;
    return -1;
  }
  return syscall(SYS_sendmsg, s, m, f);
}
int dup2(int a, int b) {
  if (a != b && is("dup2") && note() == nth) {
    errno = atoi(is("dup2"));
    return -1;
  }
  return a != b ? (int)syscall(SYS_dup3, a, b, 0) : fcntl(a, F_GETFD) < 0 ? -1 : a;
}
int setrlimit(__rlimit_resource_t k, const struct rlimit *l) {
  if (is("limit") && atoi(is("limit")) == (int)k && note() >= nth) {
    errno = EPERM;
    return -1;
  }
  return (int)syscall(SYS_prlimit64, 0, k, l, 0);
}
ssize_t read(int fd, void *p, size_t n) {
  struct stat st;
  if (n == 65536 && is("read") && !fstat(fd, &st) && S_ISFIFO(st.st_mode)) {
    note();
    errno = EIO;
    return -1;
  }
  return syscall(SYS_read, fd, p, n);
}
long ptrace(enum __ptrace_request r, ...) {
  va_list a;
  va_start(a, r);
  pid_t pid = va_arg(a, pid_t);
  void *addr = va_arg(a, void *), *data = va_arg(a, void *);
  va_end(a);
  if (is("traceme")) {
    note();
    return 0;
  }
  if (is("ptrace")) {
    note();
    errno = EPERM;
    return -1;
  }
  return syscall(SYS_ptrace, r, pid, addr, data);
}
