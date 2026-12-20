// SPDX-License-Identifier: MIT
// vp_path.c - where a path leads, for core/vp.c's opening under a policy: vp_fdpath (the path a descriptor names),
// vp_orec (the open record: the file held open, or its directory and last name) and vp_lexreal (where a path that
// does not resolve would lead); for core/vp.c's helper threads, vp_closefds and vp_proctid. MIT
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include "vp_int.h"
// a full buffer may be a path cut short: ENAMETOOLONG
int vp_fdpath(int fd, char *b) {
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
int vp_orec(int at, const char *p, int nofollow, char *base, char *real) {
  char d[PATH_MAX], t[PATH_MAX], cur[PATH_MAX], n2[PATH_MAX];
  *base = 0;
  if (strlen(p) >= PATH_MAX) {
    errno = ENAMETOOLONG;
    return -1;
  }
  int fd = openat(at, p, O_PATH | O_CLOEXEC | (nofollow > 0 ? nofollow : 0));
  if (fd >= 0) {
    if (vp_fdpath(fd, real)) {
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
    if (vp_fdpath(fd, t) || strlen(t) + strlen(bn) + 2 > PATH_MAX) {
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
int vp_lexreal(int at, const char *p, char *out) {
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
    } else if (vp_fdpath(at, cur))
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
// close lo..hi in this thread's table. close_range may be refused (a seccomp filter) or refuse ~0 as its end (gVisor
// 2024: EINVAL): then one at a time, up to the descriptor limit. A helper thread that unshared its table and kept a
// copy of a pipe's write end would hold the pipe open: a $( ) would never see its end
void vp_closefds(unsigned lo, unsigned hi) {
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
pid_t vp_proctid(void) {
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
