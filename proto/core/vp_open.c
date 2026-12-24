// SPDX-License-Identifier: MIT
// vp_open.c - opening under a policy: what a utility opens is asked about first (vp_open, vp_openat, vp_fopen,
// vp_sopen, vp_openask), its hard links, device nodes and temporary files (vp_linkat, vp_mknod, vp_mkfifo,
// vp_mkstemp), and the names it replaces (vp_askreplace). The policy itself and the hook that answers (vp_askopen) are
// core/vp.c's. A move out of core/vp.c. MIT
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/random.h>
#include <sys/stat.h>
#include "vp_int.h"
#include "vp_strand.h"
// a directory read is not asked about (listing it is not opening a file), except where vp_openask opens it to act on it
static __thread int forceask;
// a new file at a name whose old entry goes first was asked about before that (vp_askrenewat): where it leads, and
// whether exclusive. The next open that makes exactly that file is not asked again, so it cannot be refused by then
static __thread char *renewed;
static __thread int renewexcl;
static int wasrenewed(const char *real, const char *md, int excl) {
  if (!renewed || *md != '>' || md[1] || excl != renewexcl || strcmp(real, renewed))
    return 0;
  free(renewed);
  renewed = 0;
  return 1;
}
// what a utility opens, with a policy: shown, then exactly that is opened
// A failed link walk (p == NULL) still asks about the original path.
static int popen_(int at, const char *shown, const char *p, int fl, int m) {
  char base[PATH_MAX], real[PATH_MAX];
  int acc = fl & O_ACCMODE, excl = (fl & O_CREAT) && (fl & O_EXCL),
      h = p ? vp_orec(at, p, excl ? O_NOFOLLOW : fl & O_NOFOLLOW, base, real) : -1;
  struct stat s;
  int fd = -1, e;
  // (touch makes a file with O_RDONLY|O_CREAT: a write; ">>" promises that what is there stays, so never with O_TRUNC)
  const char *md = ">";
  if (!(fl & O_TRUNC))
    md = acc == O_RDONLY ? (fl & O_CREAT ? ">" : "<") : fl & O_APPEND ? ">>" : acc == O_RDWR ? "<>" : ">";
  // (it does not resolve: the policy answers first, about where it would lead)
  // (vp_lexreal -1: p names nothing, refused alike whatever exists; -2: where it leads cannot be told, refused)
  if (h < 0) {
    e = errno;
    int lr = vp_lexreal(at, p ? p : shown, real);
    if (lr == -2 || (!lr && vp_askopen(shown, real, md, excl)))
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
  if (!(!*base && S_ISDIR(s.st_mode) && acc == O_RDONLY && !forceask) && !wasrenewed(real, md, excl)
      && vp_askopen(shown, real, md, excl)) {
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
  return vp_policy && vp_cur && vp_cur->kind == K_APPLET && !(fl & O_PATH);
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
  if (c >= 0 && shown(fl) && vp_askopen(p, p, "<", 0)) {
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
  int c = vp_vcmdline(p, fl);
  if (c >= 0)
    return cmdlineask(c, p, fl);
  const char *p0 = p;
  char vb[PATH_MAX];
  p = vp_openpath(AT_FDCWD, p, vb, fl);
  if (!p && !shown(fl))
    return -1;
  int d = vp_endpoint(p);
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
  p = vp_openpath(AT_FDCWD, p, vb, fl);
  if (!p && !vp_policy)
    return -1;
  if (vp_policy && !vp_cur) {
    errno = EACCES;
    return -1;
  } /* no strand to ask for: refused */
  return vp_ownobj(vp_policy ? popen_(AT_FDCWD, p0, p, fl, m) : open(p, fl | O_CLOEXEC, m));
}
// (close-on-exec as vp_open: never passed to a program a strand of the utility runs)
int vp_openat(int at, const char *p, int fl, ...) {
  int m = 0;
  if (fl & O_CREAT) {
    va_list a;
    va_start(a, fl);
    m = va_arg(a, int);
    va_end(a);
  }
  int c = vp_vcmdline(p, fl);
  if (c >= 0)
    return cmdlineask(c, p, fl);
  const char *p0 = p;
  char vb[PATH_MAX];
  p = vp_openpath(at, p, vb, fl);
  if (!p && !shown(fl))
    return -1;
  if (shown(fl)) {
    char f[PATH_MAX];
    if (!p || *p == '/' || at == AT_FDCWD || vp_fdpath(at, f) || strlen(f) + strlen(p) + 2 > PATH_MAX)
      return vp_ownobj(popen_(at, p0, p, fl, m));
    strcat(f, "/");
    strcat(f, p);
    return vp_ownobj(popen_(at, f, p, fl, m));
  }
  return vp_ownobj(openat(at, p, fl | O_CLOEXEC, m));
}
FILE *vp_fopen(const char *p, const char *m) {
  const char *p0 = p;
  char vb[PATH_MAX];
  p = vp_openpath(AT_FDCWD, p, vb, strchr(m, 'x') ? O_CREAT | O_EXCL : 0);
  if (!p && !shown(0))
    return 0;
  int d = vp_endpoint(p);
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
int vp_restricted(void) {
  return vp_policy || (vp_cur && vp_cur->untrusted);
}
// the utilities' hard links and device nodes (spec/06): refused while restricted, as no open event would see them.
// A hard link is a second path to a file whose path a policy denies; a node is a FIFO, a socket or a device
int vp_linkat(int d, const char *a, int e, const char *b, int fl) {
  if (vp_restricted()) {
    errno = EPERM;
    return -1;
  }
  char from[PATH_MAX], to[PATH_MAX];
  a = fl & AT_SYMLINK_FOLLOW ? vp_openpath(d, a, from, 0) : vp_entrypath(d, a, from);
  if (!a)
    return -1;
  b = vp_entrypath(e, b, to);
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
// a name a utility removes, replaces or renames something over (sed -i and its backup, patch, tar -x, cp -f, ln -f),
// or makes without opening it (a directory or a symbolic link of cp, tar, cpio, install; mktemp -d):
// under a policy, first asked as a write of that name, from directory `at`. The name itself, never where a link leads;
// a name that does not resolve is asked where it would lead, so a denied tree does not tell what is in it
// (follow: the file a link leads to, for a change that goes through it: chmod, the times touch sets). It is a question
// only: the utility then acts by the name, so a name changed in between by another process is not noticed
static int asknamed(int at, const char *p, int excl, int follow, int renew) {
  char vb[PATH_MAX], base[PATH_MAX], real[PATH_MAX], f[PATH_MAX];
  const char *q = follow ? vp_openpath(at, p, vb, 0) : vp_entrypath(at, p, vb);
  int h = q ? vp_orec(at, q, follow ? 0 : O_NOFOLLOW, base, real) : -1;
  if (h >= 0)
    close(h);
  else {
    int e = errno, lr = vp_lexreal(at, q ? q : p, real);
    if (lr) {
      errno = lr == -2 ? EACCES : e;
      return -1;
    }
  }
  if (*p != '/' && at != AT_FDCWD && !vp_fdpath(at, f) && strlen(f) + strlen(p) + 2 <= PATH_MAX) {
    strcat(f, "/");
    strcat(f, p);
    p = f;
  }
  if (vp_askopen(p, real, ">", excl && !renew) || (renew && excl && vp_askopen(p, real, ">", 1))) {
    errno = EACCES;
    return -1;
  }
  if (renew) {
    free(renewed);
    renewed = strdup(real);
    renewexcl = excl;
  }
  return 0;
}
static int askrep(int at, const char *p, int excl) {
  return asknamed(at, p, excl, 0, 0);
}
// what a change through the name p reaches: a link's target
int vp_askchange(const char *p) {
  return shown(O_WRONLY) ? asknamed(AT_FDCWD, p, 0, 1, 0) : 0;
}
int vp_askreplaceat(int at, const char *p) {
  return shown(O_WRONLY) ? askrep(at, p, 0) : 0;
}
int vp_askreplace(const char *p) {
  return vp_askreplaceat(AT_FDCWD, p);
}
// a new name that must not be there yet: an exclusive create
int vp_askcreate(const char *p) {
  return shown(O_WRONLY) ? askrep(AT_FDCWD, p, 1) : 0;
}
// a name whose entry is removed or moved aside and then made again as a new file (excl: with O_EXCL): both are asked
// before the old entry goes
int vp_askrenewat(int at, const char *p, int excl) {
  return shown(O_WRONLY) ? asknamed(at, p, excl, 0, 1) : 0;
}
// the same for C modules of Lua utilities (as vp_sopen): gzip's input and the file it renames its output over
int vp_saskreplace(const char *p) {
  return vp_policy ? askrep(AT_FDCWD, p, 0) : 0;
}
int vp_saskcreate(const char *p) {
  return vp_policy ? askrep(AT_FDCWD, p, 1) : 0;
}
