// SPDX-License-Identifier: MIT
// vp_pathmap.c - a path a utility gives, mapped for the strand's private descriptor table: /dev/fd, /dev/std* and
// /proc/self through the strand's own entries (vp_openpath, vp_entrypath, vp_metapath, vp_endpoint), and the calls
// on a directory entry of the bundled C applets that use them (vp_renameat, vp_renamenew, vp_unlinkat, vp_mkdirat,
// vp_symlinkat, vp_fchmodat, vp_utimensat). A move out of core/vp.c. MIT
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include "vp_int.h"
#include "vp_strand.h"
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
int vp_endpoint(const char *p) {
  int d = p ? devfd(p) : -1;
  struct stat st;
  return d >= 0 && !fstat(d, &st) && (S_ISFIFO(st.st_mode) || S_ISSOCK(st.st_mode)) ? d : -1;
}
int vp_strandpart(const char *t) {
  return (!strncmp(t, "fd", 2) && (!t[2] || t[2] == '/')) || (!strncmp(t, "cwd", 3) && (!t[3] || t[3] == '/'));
}
// Inspect link components before an open in a private table. Expand ordinary links only
// to find /proc/self, including in a relative chain or a directory link. Leave other
// paths to the kernel, especially procfs magic links whose text need not be a pathname.
const char *vp_openpath(int at, const char *p, char *b, int fl) {
  const char *q = vp_vproc(p, b, 0);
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
      if (st.st_ino == proc.st_ino && vp_strandpart(t)) {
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
const char *vp_entrypath(int at, const char *p, char *b) {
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
  const char *q = vp_openpath(at, dir, b, 0);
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
  p = vp_entrypath(a, p, from);
  if (!p)
    return -1;
  t = vp_entrypath(d, t, to);
  return t ? renameat(a, p, d, t) : -1;
}
// the same when nothing is at t, else EEXIST. Not every file system and kernel can (EINVAL, ENOSYS): it is looked first
// there
int vp_renamenew(int a, const char *p, int d, const char *t) {
  char from[PATH_MAX], to[PATH_MAX];
  struct stat st;
  p = vp_entrypath(a, p, from);
  if (!p)
    return -1;
  t = vp_entrypath(d, t, to);
  if (!t)
    return -1;
#ifdef SYS_renameat2
  if (!syscall(SYS_renameat2, a, p, d, t, 1u))
    return 0;
  if (errno != EINVAL && errno != ENOSYS)
    return -1;
#endif
  if (!fstatat(d, t, &st, AT_SYMLINK_NOFOLLOW))
    errno = EEXIST;
  else if (errno == ENOENT)
    return renameat(a, p, d, t);
  return -1;
}
int vp_unlinkat(int a, const char *p, int flags) {
  char b[PATH_MAX];
  p = vp_entrypath(a, p, b);
  return p ? unlinkat(a, p, flags) : -1;
}
int vp_mkdirat(int a, const char *p, mode_t mode) {
  char b[PATH_MAX];
  p = vp_entrypath(a, p, b);
  return p ? mkdirat(a, p, mode) : -1;
}
int vp_symlinkat(const char *target, int a, const char *p) {
  char b[PATH_MAX];
  p = vp_entrypath(a, p, b);
  return p ? symlinkat(target, a, p) : -1;
}
const char *vp_metapath(int a, const char *p, char *b, int flags) {
  return vp_openpath(a, p, b, flags & AT_SYMLINK_NOFOLLOW ? O_NOFOLLOW : 0);
}
int vp_fchmodat(int a, const char *p, mode_t mode, int flags) {
  char b[PATH_MAX];
  p = vp_metapath(a, p, b, flags);
  return p ? fchmodat(a, p, mode, flags) : -1;
}
int vp_utimensat(int a, const char *p, const struct timespec times[2], int flags) {
  char b[PATH_MAX];
  p = vp_metapath(a, p, b, flags);
  return p ? utimensat(a, p, times, flags) : -1;
}
