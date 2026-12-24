// SPDX-License-Identifier: MIT
// vp_memfd.c - the runtime's own anonymous files (the strand table, the count page, the policy copy, what crosses
// between a strand and its process): sized and written past the script's file size limit (vp_memsize, vp_memput), made
// from a Buf (vp_bfile) and read back (vp_rfile). MIT
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <sched.h>
#include <signal.h>
#include <stdint.h>
#include <stdlib.h>
#include <unistd.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include "vp_int.h"
// These files are not the user's: a file size limit the shell was started under must not cut them, nor its signal kill
// the shell over them. But the limit and the signal's action belong to the whole process. Were the limit raised here
// for a moment, a program that another strand starts in that moment would keep the raised limit all its life, and a
// utility in another thread would write without one. So the process's limit is never touched: what is larger than the
// soft limit is written by a short-lived child that shares our memory and the open file but has limits of its own
// (setrlimit reaches one thread group). It raises only its own soft limit, as far as the hard one goes. Past the hard
// one the write fails (EFBIG) and the caller copes. A file within the soft limit, nearly every one, costs a getrlimit
typedef struct {
  int fd;
  const char *p; // 0: only the size is set
  size_t n;
} Fill;
_Thread_local const char *vp_memstep = "memfd_create(2)";
// 0, or an errno
static int fill(const Fill *f) {
  if (!f->p)
    return ftruncate(f->fd, (off_t)f->n) ? errno : 0;
  for (size_t o = 0; o < f->n;) {
    ssize_t k = pwrite(f->fd, f->p + o, f->n - o, (off_t)o);
    if (k < 0 && errno == EINTR)
      continue;
    if (k <= 0)
      return k ? errno : EIO;
    o += (size_t)k;
  }
  return 0;
}
static int fillchild(void *a) {
  struct rlimit r;
  if (!getrlimit(RLIMIT_FSIZE, &r)) {
    r.rlim_cur = r.rlim_max;
    setrlimit(RLIMIT_FSIZE, &r);
  }
  return fill(a);
}
int vp_pastlimit(size_t n) {
  struct rlimit r;
  return !getrlimit(RLIMIT_FSIZE, &r) && r.rlim_cur != RLIM_INFINITY && n > r.rlim_cur;
}
// The caller waits in the kernel until the child is done (CLONE_VFORK). The child's end sends no signal, so neither
// the reaper nor a script's CHLD trap sees it: only a wait with __WALL takes it. All signals are blocked in it: a
// SIGXFSZ past the hard limit stays pending there and goes with it. Its answer is its exit status (an errno).
// Where a sandbox refuses this clone, vfork, which every launch uses (fillfork)
static int refusal(int e) {
  return e == EPERM || e == EACCES || e == ENOSYS || e == EINVAL;
}
// (all signals are blocked.) This child's end does send SIGCHLD, and the reaper may take it before we do: it is no
// record of ours, so no trap hears of it, and the answer comes in memory. e: why there was no clone
static int fillfork(const Fill *f, int e) {
  volatile int r = EIO;
  pid_t p = vfork();
  if (!p) {
    r = fillchild((void *)f);
    _exit(0);
  }
  if (p < 0)
    return e;
  while (waitpid(p, 0, __WALL) < 0 && errno == EINTR)
    ;
  vp_memstep = "pwrite(2)";
  return r;
}
static int fillpast(Fill *f) {
  enum { STACK = 64 << 10 };
  char *stk = malloc(STACK);
  if (!stk)
    return ENOMEM;
  sigset_t all, old;
  sigfillset(&all);
  pthread_sigmask(SIG_SETMASK, &all, &old);
  char *top = stk + STACK - ((uintptr_t)(stk + STACK) & 15);
  vp_memstep = "clone(2)";
  pid_t p = clone(fillchild, top, CLONE_VM | CLONE_VFORK | CLONE_FILES, f), w;
  int e = p < 0 ? errno : 0, st = 0;
  if (p < 0 && refusal(e))
    e = fillfork(f, e);
  pthread_sigmask(SIG_SETMASK, &old, 0);
  if (p > 0) {
    vp_memstep = "pwrite(2)";
    while ((w = waitpid(p, &st, __WALL)) < 0 && errno == EINTR)
      ;
    e = w != p ? errno : WIFEXITED(st) ? WEXITSTATUS(st) : EIO;
  }
  free(stk);
  return e;
}
static int put(Fill f) {
  vp_memstep = "pwrite(2)";
  int e = vp_pastlimit(f.n) ? fillpast(&f) : fill(&f);
  errno = e;
  return e ? -1 : 0;
}
int vp_memsize(int fd, size_t n) {
  return put((Fill){fd, 0, n});
}
int vp_memput(int fd, const void *p, size_t n) {
  return n ? put((Fill){fd, p, n}) : 0;
}
int vp_memseal(int fd, int seals) {
  vp_memstep = "fcntl(F_ADD_SEALS)";
  return fcntl(fd, F_ADD_SEALS, seals);
}
// past the hard file size limit (vp_bfile): a pipe made big enough holds it, its writer closed (the reader takes it to EOF)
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
  int h = vp_dupfd(p[0]);
  close(p[0]);
  return h;
}
int vp_bfile(const Buf *b) {
  vp_memstep = "memfd_create(2)";
  int fd = memfd_create("dsh", MFD_CLOEXEC);
  if (fd < 0)
    return -1;
  vp_memstep = "fcntl(F_DUPFD)";
  int h = vp_dupfd(fd), e = errno;
  close(fd);
  errno = e;
  if (h < 0 || !vp_memput(h, b->p, b->n))
    return h;
  e = errno;
  close(h);
  h = vp_pastlimit(b->n) ? bpipe(b) : -1;
  if (h < 0)
    errno = e;
  return h;
}
// p, or 0 with errno e when it could not be read whole
static char *whole(char *p, int e) {
  if (!e)
    return p;
  free(p);
  errno = e;
  return 0;
}
char *vp_rfile(int fd, size_t *n) {
  struct stat s;
  *n = 0;
  if (fstat(fd, &s))
    return 0;
  int pipe = S_ISFIFO(s.st_mode), e = 0; // (bpipe)
  size_t c = pipe ? 65536 : (size_t)s.st_size, o = 0;
  char *p = malloc(c + 1);
  if (!p)
    return whole(0, ENOMEM);
  while (!e && (pipe || o < c)) {
    if (o == c) {
      char *q = realloc(p, 2 * c + 1);
      if (!q)
        return whole(p, ENOMEM);
      p = q;
      c *= 2;
    }
    ssize_t k = pipe ? read(fd, p + o, c - o) : pread(fd, p + o, c - o, (off_t)o);
    if (k > 0)
      o += (size_t)k;
    else if (!k && pipe)
      break;
    else if (!k)
      e = EIO; // shorter than its size
    else if (errno != EINTR)
      e = errno;
  }
  *n = e ? 0 : o;
  return whole(p, e);
}
