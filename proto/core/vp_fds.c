// SPDX-License-Identifier: MIT
// vp_fds.c - the descriptors of core/vp.c's Lua module: the runtime's own above a script's (vp.pipe, vp.save, vp.dup2,
// vp.hide, vp.close, vp.adopt), and opening for the runtime (vp.openf, vp.openrec, vp.lexreal, vp.openheld,
// vp.inet, vp.openat, vp.tmpopen, vp.execrec, vp.reopen), registered in core/vp.c (table F); with the stat, access,
// readlink and chdir calls of the bundled C applets, through the strand's own table. A move out of core/vp.c. MIT
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <netdb.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/random.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include "vp_int.h"
#include "vp_strand.h"
// A whole-file lock attached to this open description. Unlike POSIX process
// locks this excludes other strands opening the same make output mutex.
int vpl_outputlock(lua_State *L) {
  int fd = vp_ckfd(L, 1);
  struct flock lock = {0};
  lock.l_type = lua_toboolean(L, 2) ? F_WRLCK : F_UNLCK;
  lock.l_whence = SEEK_SET;
  if (fcntl(fd, F_OFD_SETLK, &lock) == 0) {
    lua_pushboolean(L, 1);
    return 1;
  }
  if (errno == EAGAIN || errno == EACCES || errno == EINTR) {
    lua_pushboolean(L, 0);
    return 1;
  }
  return err(L);
}
// pipe() -> read end, write end | nil, message, errno (no pipe, or no room for its ends: RLIMIT_NOFILE)
int vpl_pipe(lua_State *L) {
  int p[2];
  if (pipe2(p, O_CLOEXEC))
    return err(L);
  int a = vp_hi(p[0]);
  if (a < 0) {
    int e = errno;
    close(p[1]);
    errno = e;
    return err(L);
  }
  int b = vp_hi(p[1]);
  if (b < 0) {
    int e = errno;
    vp_delint(a);
    close(a);
    errno = e;
    return err(L);
  }
  lua_pushinteger(L, a);
  lua_pushinteger(L, b);
  return 2;
}
// the runtime's own two in a script's table (core/vp_int.h): dup2 closes the old number, which the script takes
int vp_keptmove(int fd, int move) {
  Vp *v = vp_cur;
  if (fd < 0 || !v || (fd != v->kept[0] && fd != v->kept[1]))
    return 0;
  int n = move ? vp_dupfd(fd) : fd;
  if (n >= 0)
    v->kept[fd != v->kept[0]] = n;
  return n < 0 ? -1 : 1;
}
int vp_ckfd(lua_State *L, int i) {
  int fd = ckint(L, i);
  return vp_keptmove(fd, 0) ? -1 : fd;
}
// dup, dup2 and close of the vendored utilities (core/vpshim.h): the number may be a script's (awk's /dev/fd/N)
int vp_dup(int fd) {
  if (!vp_isown(fd))
    return dup(fd);
  errno = EBADF;
  return -1;
}
int vp_closefd(int fd) {
  if (!vp_isown(fd))
    return close(fd);
  errno = EBADF;
  return -1;
}
int vp_dup2(int fd, int to) {
  if (!vp_isown(fd) && vp_keptmove(to, 1) >= 0)
    return dup2(fd, to);
  errno = EBADF;
  return -1;
}
// fd is a policy copy, this process's or another's (opened through /proc): a file without a name, but for this one
int vp_policycopy(int fd, const struct stat *st) {
  char p[64], l[64];
  if (st->st_nlink || !S_ISREG(st->st_mode))
    return 0;
  snprintf(p, sizeof p, "/proc/thread-self/fd/%d", fd);
  ssize_t k = readlink(p, l, sizeof l);
  return k >= (ssize_t)sizeof "/memfd:" POLICYNAME - 1 &&
         !memcmp(l, "/memfd:" POLICYNAME, sizeof "/memfd:" POLICYNAME - 1);
}
// a strand's result has a number that a script may name, under a low descriptor limit. To the script none is open there:
// it cannot copy or close it (EBADF), and it is moved away when the script takes the number. The same holds for the
// runtime's own two (vp_keptmove)
static int resbad(lua_State *L) {
  errno = EBADF;
  return err(L);
}
int vpl_save(lua_State *L) {
  int f = ckint(L, 1);
  if (vp_resmove(f, 0))
    return resbad(L);
  int n = vp_dupfd(f);
  if (n >= 0 && vp_addint(n)) {
    close(n);
    errno = ENOMEM;
    return err(L);
  }
  return ok(L, n);
}
int vpl_dup2(lua_State *L) {
  int a = ckint(L, 1), b = ckint(L, 2);
  if (vp_resmove(a, 0))
    return resbad(L);
  if (a == b)
    return ok(L, dup2(a, b));
  int moved = vp_resmove(b, 1);
  if (moved < 0)
    return err(L);
  vp_delint(b);
  int r = dup2(a, b);
  if (r < 0 && moved) { // (a is not open: neither is b, for the script)
    int e = errno;
    close(b);
    errno = e;
  }
  return ok(L, r);
}
// A command substitution can redirect from these ends. Its own commands still drop them.
int vpl_hide(lua_State *L) {
  int f = vp_ckfd(L, 1);
  if (fcntl(f, F_SETFD, FD_CLOEXEC) || vp_addint(f))
    return err(L);
  if (f < 64)
    vp_cur->coproc |= BIT(f);
  lua_pushboolean(L, 1);
  return 1;
}
int vpl_close(lua_State *L) {
  int f = ckint(L, 1);
  if (vp_resmove(f, 0))
    return resbad(L);
  vp_delint(f);
  return ok(L, close(f));
}
// for C modules that close a runtime descriptor themselves
void vp_fdgone(int fd) {
  if (vp_cur)
    vp_delint(fd);
}
// the last command of a strand runs: the strand only waits, and must hold no end of a pipe meanwhile. Its standard
// descriptors become /dev/null, every other one is closed but the files of results still to come (vp_resfirst) and the
// runtime's own two (vp_keptmove)
int vpl_dropstd(lua_State *L) {
  (void)L;
  int n = open("/dev/null", O_RDWR | O_CLOEXEC);
  if (n >= 0) {
    for (int i = 0; i < 3; i++)
      dup2(n, i);
    close(n);
  }
  Vp *v = vp_cur;
  int res = vp_resfirst();
  for (int i = 3; i < VP_FDBASE; i++) {
    int k = 0; // (below a low descriptor limit the runtime's are among them)
    while (k < res && v->internal[k] != i)
      k++;
    if (k == res && !vp_keptmove(i, 0))
      close(i);
  }
  for (int i = res; i < v->nint; i++)
    close(v->internal[i]);
  v->nint = res;
  v->coproc = 0;
  return 0;
}
int vpl_adopt(lua_State *L) {
  int f = vp_ckfd(L, 1);
  vp_delint(f);
  return ok(L, fcntl(f, F_SETFD, 0));
}
static int openm0(int at, const char *p, const char *m, int x);
static int openm(int at, const char *p, const char *m, int x) {
  return vp_ownobj(openm0(at, p, m, x));
}
static int openm0(int at, const char *p, const char *m,
                  int x) { // mode letter to descriptor, relative to directory `at` (or AT_FDCWD)
#define OP(fl) (at == AT_FDCWD ? vp_open(p, (fl) | x, 0666) : openat(at, p, (fl) | x | O_CLOEXEC, 0666))
  if (!strcmp(m, "fifo"))
    return OP(O_RDWR | O_NONBLOCK);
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
  p = vp_metapath(a, p, v, f);
  return p ? fstatat(a, p, b, f) : -1;
}
// statx (stat %w, the birth time) through the same path mapping as fstatat (a C library without it: none)
#ifdef STATX_BTIME
int vp_statx(int a, const char *p, int f, unsigned m, struct statx *b) {
  char v[PATH_MAX];
  p = vp_metapath(a, p, v, f);
  return p ? statx(a, p, f, m, b) : -1;
}
#endif
int vp_stat(const char *p, struct stat *b) {
  return vp_fstatat(AT_FDCWD, p, b, 0);
}
int vp_lstat(const char *p, struct stat *b) {
  return vp_fstatat(AT_FDCWD, p, b, AT_SYMLINK_NOFOLLOW);
}
int vp_access(const char *p, int m) {
  char v[PATH_MAX];
  return access(vp_vproc(p, v, 0), m);
}
int vp_faccessat(int a, const char *p, int m, int f) {
  char v[PATH_MAX];
  return faccessat(a, vp_vproc(p, v, 0), m, f);
}
ssize_t vp_readlink(const char *p, char *b, size_t n) {
  char v[PATH_MAX];
  return readlink(vp_vproc(p, v, 0), b, n);
}
ssize_t vp_readlinkat(int a, const char *p, char *b, size_t n) {
  char v[PATH_MAX];
  return readlinkat(a, vp_vproc(p, v, 0), b, n);
}
int vp_chdir(const char *p) {
  char v[PATH_MAX];
  p = vp_openpath(AT_FDCWD, p, v, O_DIRECTORY);
  return p ? chdir(p) : -1;
}
int vpl_openf(lua_State *L) {
  if (!strcmp(ckstr(L, 2), "r")) {
    int c = vp_vcmdline(ckstr(L, 1), O_RDONLY);
    if (c >= 0)
      return ok(L, vp_hi(c));
  }
  int fd = openm(AT_FDCWD, ckstr(L, 1), ckstr(L, 2), 0);
  if (fd < 0)
    return err(L);
  return ok(L, vp_hi(fd));
}
// openrec(path, how): how true: a link to nothing is an error; "n": a link is not followed (an exclusive create)
int vpl_openrec(lua_State *L) {
  char vb[PATH_MAX];
  const char *p = vp_openpath(AT_FDCWD, ckstr(L, 1), vb, lua_type(L, 2) == LUA_TSTRING ? O_NOFOLLOW : 0);
  if (!p)
    return err(L);
  char r[PATH_MAX], b[PATH_MAX];
  if (vp_endpoint(p) >= 0) {
    lua_pushboolean(L, 0);
    return 1;
  }
  int fd = vp_orec(AT_FDCWD, p, lua_type(L, 2) == LUA_TSTRING ? O_NOFOLLOW : lua_toboolean(L, 2) ? -1 : 0, b, r);
  if (fd >= 0 && !*b)
    fd = vp_ownobj(fd);
  if (fd < 0)
    return err(L);
  fd = vp_hi(fd);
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
// lexreal(path): where a path that does not resolve would lead (see vp_lexreal, core/vp_path.c);
// nil when the path names nothing
// (empty or too long: refused whatever exists), false when where it leads cannot be told (the caller refuses)
int vpl_lexreal(lua_State *L) {
  char vb[PATH_MAX], r[PATH_MAX];
  int lr = vp_lexreal(AT_FDCWD, vp_vproc(ckstr(L, 1), vb, 0), r);
  if (lr == -1)
    return 0;
  if (lr)
    lua_pushboolean(L, 0);
  else
    lua_pushstring(L, r);
  return 1;
}
// openheld(fd, mode): the held file itself
int vpl_openheld(lua_State *L) {
  int h = vp_ckfd(L, 1);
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
  return ok(L, vp_hi(fd));
}
// inet(host, port, udp): a socket connected to it, for bash's /dev/tcp/HOST/PORT and /dev/udp/HOST/PORT and Python's TCP
// client. Refused untrusted and under a policy, as every socket of core/vp_sock.c: no policy event sees the connection
// (the shell refuses /dev/tcp under a policy before it comes here). Each address getaddrinfo gives is tried in turn
int vpl_inet(lua_State *L) {
  const char *h = ckstr(L, 1), *p = ckstr(L, 2);
  int udp = lua_toboolean(L, 3);
  if (vp_restricted()) {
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
  return ok(L, vp_hi(fd));
}
int vpl_openat(lua_State *L) {
  int fd = openm(vp_ckfd(L, 1), ckstr(L, 2), ckstr(L, 3), O_NOFOLLOW);
  if (fd < 0)
    return err(L);
  return ok(L, vp_hi(fd));
}
// tmpopen(dir or held directory, named): a new file without a name (O_TMPFILE|O_EXCL, 0600) in that directory, open
// for reading and writing; no other process can see, swap, fill or link it. named: where the file system cannot hold
// unnamed files (EOPNOTSUPP, EISDIR, EINVAL), a named one, removed at once while the name is still ours (never under a
// policy: only the runtime's own spool files without one)
int vpl_tmpopen(lua_State *L) {
  int at = AT_FDCWD;
  const char *d = ".";
  char vb[PATH_MAX];
  if (lua_type(L, 1) == LUA_TNUMBER)
    at = ckint(L, 1);
  else
    d = vp_vproc(ckstr(L, 1), vb, 0);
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
  return ok(L, vp_hi(fd));
}
// launch record of a file: the file itself, held open. execrec(path) -> fd, real, type, executable, first bytes
int vpl_execrec(lua_State *L) {
  char vb[PATH_MAX];
  const char *p = vp_vproc(ckstr(L, 1), vb, 0);
  char r[PATH_MAX], t[64], b[256];
  int fd = vp_ownobj(open(p, O_PATH | O_CLOEXEC));
  if (fd < 0)
    return err(L);
  struct stat s;
  if (fstat(fd, &s) || vp_fdpath(fd, r)) {
    int e = errno;
    close(fd);
    errno = e;
    return err(L);
  }
  fd = vp_hi(fd);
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
int vpl_reopen(lua_State *L) {
  char t[64];
  snprintf(t, sizeof t, "/proc/thread-self/fd/%d", ckint(L, 1));
  int fd = vp_ownobj(open(t, O_RDONLY | O_CLOEXEC));
  if (fd < 0)
    return err(L);
  return ok(L, vp_hi(fd));
}
