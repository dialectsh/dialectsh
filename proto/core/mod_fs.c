// mod_fs.c - Lua module "dfs": directory listing and fstat for the Lua utilities. SPDX-License-Identifier: MIT
// Stateless: every call opens and closes its own handle. Not cancellable inside a call (calls are short).
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <dirent.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/resource.h>
#include <sys/sysmacros.h>
#include "lua.h"
#include "lauxlib.h"
int vp_ownobj(int fd); // core/vp.c
// a path or name with a NUL byte is refused: C would stop at the NUL where Lua and the hooks saw the whole string
static const char *ckpath(lua_State *L, int i) {
  size_t n;
  const char *s = luaL_checklstring(L, i, &n);
  if (strlen(s) != n)
    luaL_error(L, "a name holds a NUL byte");
  return s;
}
static int err(lua_State *L) {
  int e = errno;
  lua_pushnil(L);
  lua_pushstring(L, strerror(e));
  lua_pushinteger(L, e);
  return 3;
}
static const char *tname(mode_t m) {
  return S_ISREG(m)    ? "f"
         : S_ISDIR(m)  ? "d"
         : S_ISLNK(m)  ? "l"
         : S_ISFIFO(m) ? "p"
         : S_ISCHR(m)  ? "c"
         : S_ISBLK(m)  ? "b"
                       : "s";
}
// a directory being read into Lua tables: a Lua error there (out of memory) leaves it to this guard's __gc to close
typedef struct {
  DIR *d;
  char **v;
  size_t n;
} Dguard;
static int dguard_gc(lua_State *L) {
  Dguard *g = lua_touserdata(L, 1);
  if (g->d)
    closedir(g->d);
  g->d = 0;
  for (size_t i = 0; i < g->n; i++)
    free(g->v[i] - 1);
  free(g->v);
  g->v = 0;
  g->n = 0;
  return 0;
}
static Dguard *dguard(lua_State *L, const char *mt) {
  Dguard *g = lua_newuserdatauv(L, sizeof *g, 0);
  g->d = 0;
  g->v = 0;
  g->n = 0;
  if (luaL_newmetatable(L, mt)) {
    lua_pushcfunction(L, dguard_gc);
    lua_setfield(L, -2, "__gc");
  }
  lua_setmetatable(L, -2);
  return g;
}
// dfs.readdir(path) -> { {name, type}, ... } | nil, msg, errno ; type "f" "d" "l" or "?" (DT_UNKNOWN resolved by lstat)
static int l_readdir(lua_State *L) {
  const char *p = ckpath(L, 1);
  Dguard *g = dguard(L, "dfs.dirguard");
  DIR *d = opendir(p);
  if (!d)
    return err(L);
  g->d = d;
  int dfd = dirfd(d);
  lua_newtable(L);
  lua_Integer k = 0;
  struct dirent *e;
  while ((e = readdir(d))) {
    if (e->d_name[0] == '.' && (!e->d_name[1] || (e->d_name[1] == '.' && !e->d_name[2])))
      continue;
    const char *t;
    switch (e->d_type) {
    case DT_REG:
      t = "f";
      break;
    case DT_DIR:
      t = "d";
      break;
    case DT_LNK:
      t = "l";
      break;
    case DT_UNKNOWN: {
      struct stat s;
      t = !fstatat(dfd, e->d_name, &s, AT_SYMLINK_NOFOLLOW) ? tname(s.st_mode) : "?";
      break;
    }
    default:
      t = "o";
    }
    lua_createtable(L, 2, 0);
    lua_pushstring(L, e->d_name);
    lua_rawseti(L, -2, 1);
    lua_pushstring(L, t);
    lua_rawseti(L, -2, 2);
    lua_rawseti(L, -2, ++k);
  }
  closedir(d);
  g->d = 0;
  return 1;
}
static int pst(lua_State *L, struct stat *s) {
  lua_createtable(L, 0, 8);
  lua_pushstring(L, tname(s->st_mode));
  lua_setfield(L, -2, "type");
  lua_pushinteger(L, s->st_size);
  lua_setfield(L, -2, "size");
  lua_pushinteger(L, s->st_mode & 07777);
  lua_setfield(L, -2, "mode");
  lua_pushnumber(L, s->st_mtim.tv_sec + s->st_mtim.tv_nsec / 1e9);
  lua_setfield(L, -2, "mtime");
  lua_pushinteger(L, s->st_ino);
  lua_setfield(L, -2, "ino");
  lua_pushinteger(L, s->st_dev);
  lua_setfield(L, -2, "dev");
  lua_pushinteger(L, s->st_uid);
  lua_setfield(L, -2, "uid");
  lua_pushinteger(L, s->st_gid);
  lua_setfield(L, -2, "gid");
  lua_pushinteger(L, s->st_nlink);
  lua_setfield(L, -2, "nlink");
  return 1;
}
static int l_fstat(lua_State *L) {
  struct stat s;
  if (fstat((int)luaL_checkinteger(L, 1), &s))
    return err(L);
  return pst(L, &s);
}
static int l_isreg(lua_State *L) {
  struct stat s;
  lua_pushboolean(L, !stat(ckpath(L, 1), &s) && S_ISREG(s.st_mode));
  return 1;
}
// dfs.stat(path [, nofollow]) -> {type=f|d|l|p|c|b|s, size, mode(with type bits stripped), rdev_major, rdev_minor, ...}
// | nil, msg, errno
static int l_stat(lua_State *L) {
  struct stat s;
  const char *p = ckpath(L, 1);
  if (lua_toboolean(L, 2) ? lstat(p, &s) : stat(p, &s))
    return err(L);
  pst(L, &s);
  lua_pushinteger(L, major(s.st_rdev));
  lua_setfield(L, -2, "rdev_major");
  lua_pushinteger(L, minor(s.st_rdev));
  lua_setfield(L, -2, "rdev_minor");
  lua_pushinteger(L, s.st_mode);
  lua_setfield(L, -2, "fullmode");
  return 1;
}
static int l_readlink(lua_State *L) {
  char b[4096];
  ssize_t n = readlink(ckpath(L, 1), b, sizeof b);
  if (n < 0)
    return err(L);
  lua_pushlstring(L, b, n);
  return 1;
}
// dfs.nice(inc) -> new niceness | nil, msg, errno ; applies to the calling thread (a strand), as Linux defines
// setpriority(PRIO_PROCESS, 0)
static int l_nice(lua_State *L) {
  int inc = (int)luaL_checkinteger(L, 1);
  errno = 0;
  int cur = getpriority(PRIO_PROCESS, 0);
  if (cur == -1 && errno)
    return err(L);
  if (inc) {
    int n = cur + inc;
    if (n > 19)
      n = 19;
    if (n < -20)
      n = -20;
    if (setpriority(PRIO_PROCESS, 0, n))
      return err(L);
    cur = n;
  }
  lua_pushinteger(L, cur);
  return 1;
}
// dfs.times() -> self_user, self_sys, children_user, children_sys (seconds, float)
static int l_times(lua_State *L) {
  struct rusage a, b;
  getrusage(RUSAGE_SELF, &a);
  getrusage(RUSAGE_CHILDREN, &b);
  lua_pushnumber(L, a.ru_utime.tv_sec + a.ru_utime.tv_usec / 1e6);
  lua_pushnumber(L, a.ru_stime.tv_sec + a.ru_stime.tv_usec / 1e6);
  lua_pushnumber(L, b.ru_utime.tv_sec + b.ru_utime.tv_usec / 1e6);
  lua_pushnumber(L, b.ru_stime.tv_sec + b.ru_stime.tv_usec / 1e6);
  return 4;
}
static int pk(lua_State *L, int r) {
  if (r)
    return err(L);
  lua_pushboolean(L, 1);
  return 1;
}
static int l_mkdir(lua_State *L) {
  return pk(L, mkdir(ckpath(L, 1), (mode_t)luaL_optinteger(L, 2, 0777)));
}
static int l_chmod(lua_State *L) {
  return pk(L, chmod(ckpath(L, 1), (mode_t)luaL_checkinteger(L, 2)));
}
static int l_symlink(lua_State *L) {
  return pk(L, symlink(ckpath(L, 1), ckpath(L, 2)));
}
static int l_utime(lua_State *L) {
  double t = luaL_checknumber(L, 2);
  struct timespec ts[2];
  ts[0].tv_sec = ts[1].tv_sec = (time_t)t;
  ts[0].tv_nsec = ts[1].tv_nsec = 0;
  return pk(L, utimensat(AT_FDCWD, ckpath(L, 1), ts, lua_toboolean(L, 3) ? AT_SYMLINK_NOFOLLOW : 0));
}
static int l_rename(lua_State *L) {
  return pk(L, rename(ckpath(L, 1), ckpath(L, 2)));
}

// ---- the File API of dialectsh scripts (spec/16 §3.4): a path is resolved once into a held directory and a final
// name; every later step acts on that descriptor (openat, unlinkat, mkdirat, renameat2, fchmodat, utimensat, linkat),
// so the name is never looked up again. The descriptors sit high (from 512), out of the script's way, close-on-exec.
// Written for dialectsh from the system calls' manuals.
#include <stdlib.h>
#include <stdio.h>
#include <stdint.h>
#include <limits.h>
#include <stdatomic.h>
#include <time.h>
#include <sys/xattr.h>
#include <sys/random.h>
#include <sys/syscall.h>
#include <pwd.h>
#include <grp.h>
#include "modio.h"
// Bionic has copy_file_range from API level 34: a build for an older level reads and writes (dfs.copy). It is not
// made by syscall(): an app's seccomp filter on an older Android may not allow it, and that filter kills the process
#if defined(__ANDROID__) && __ANDROID_API__ < 34
static ssize_t copy_file_range(int i, off64_t *io, int o, off64_t *oo, size_t n, unsigned f) {
  (void)i;
  (void)io;
  (void)o;
  (void)oo;
  (void)n;
  (void)f;
  errno = ENOSYS;
  return -1;
}
#endif
#define HELD "dsh.dfs.held"
#define FDLOW 512
// fd AT_FDCWD: the plain form, name is the whole path. ref: the entry the name led to when it was held (O_PATH, not
// followed), or -1 when there was none; what the policy was asked about is then reached through it, not by name again
typedef struct {
  int fd, ref;
  char *name, *real;
  dev_t dev;
  ino_t ino;
  mode_t mode;
} Held;
static int high(int fd) {
  if (fd < 0 || fd >= FDLOW)
    return fd;
  int n = fcntl(fd, F_DUPFD_CLOEXEC, FDLOW);
  if (n < 0)
    n = fcntl(fd, F_DUPFD_CLOEXEC, 3);
  int e = errno;
  close(fd);
  errno = e;
  return n;
}
// a copy of fd above the low ones, or the lowest free one when the descriptor limit is below FDLOW (ulimit -n 20)
static int dhigh(int fd) {
  int n = fcntl(fd, F_DUPFD_CLOEXEC, FDLOW);
  if (n < 0 && (errno == EINVAL || errno == EMFILE))
    n = fcntl(fd, F_DUPFD_CLOEXEC, 3);
  return n;
}
static int fderr(lua_State *L, int e) {
  if (e == EINTR)
    vp_checkint(L);
  lua_pushnil(L);
  lua_pushstring(L, strerror(e));
  lua_pushinteger(L, e);
  return 3;
}
// A hold is made in two steps so that no descriptor is open while Lua may raise: preheld (an empty hold, before
// anything is opened), then setheld (the descriptors, which it owns from then on, even when it fails)
static Held *preheld(lua_State *L) {
  Held *h = lua_newuserdatauv(L, sizeof *h, 0);
  h->fd = h->ref = -1;
  h->name = h->real = NULL;
  h->dev = 0;
  h->ino = 0;
  h->mode = 0;
  luaL_setmetatable(L, HELD);
  return h;
}
// setheld -> h | NULL: no memory for the names; fd and h->ref are closed then
static Held *setheld(Held *h, int fd, const char *name, const char *real) {
  h->name = strdup(name);
  h->real = strdup(real);
  if (!h->name || !h->real) {
    if (fd >= 0)
      close(fd);
    if (h->ref >= 0)
      close(h->ref);
    h->ref = -1;
    free(h->name);
    free(h->real);
    h->name = h->real = NULL;
    return NULL;
  }
  h->fd = fd;
  return h;
}
static int nomem(lua_State *L) {
  return luaL_error(L, "out of memory");
}
static Held *ckheld(lua_State *L, int i) {
  Held *h = luaL_checkudata(L, i, HELD);
  if (!h->name)
    luaL_error(L, "the held path is closed");
  return h;
}
static int h_close(lua_State *L) {
  Held *h = luaL_checkudata(L, 1, HELD);
  if (h->fd >= 0)
    close(h->fd);
  if (h->ref >= 0)
    close(h->ref);
  h->fd = h->ref = -1;
  free(h->name);
  free(h->real);
  h->name = h->real = NULL;
  return 0;
}
// dirpath: the real path of a held directory; a full buffer may be a path cut short, so it is ENAMETOOLONG
static int dirpath(int fd, char *b) {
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
// dfs.hold(path, follow, plain [, parent]) -> held | nil, msg, errno. follow: a symlink as the last name is followed
// (40 at most). plain: no resolution (nothing to ask a policy): the path from the cwd. "/", "." and ".." name the
// directory itself.
static int l_hold(lua_State *L) {
  const char *p = ckpath(L, 1);
  int follow = lua_toboolean(L, 2), plain = lua_toboolean(L, 3);
  if (!*p)
    return fderr(L, ENOENT);
  // Recursive copy resolves one destination name in the directory already entered.
  int parent = -1;
  if (!lua_isnoneornil(L, 4)) {
    Held *d = ckheld(L, 4);
    if (plain || follow || strchr(p, '/') || !strcmp(p, ".") || !strcmp(p, ".."))
      return fderr(L, EINVAL);
    parent = S_ISDIR(d->mode) ? d->ref : !strcmp(d->name, ".") ? d->fd : -1;
    if (parent < 0)
      return fderr(L, ENOTDIR);
  }
  Held *hd = preheld(L);
  if (plain) {
    if (!setheld(hd, AT_FDCWD, p, p))
      return nomem(L);
    return 1;
  }
  char cur[PATH_MAX], dir[PATH_MAX], t[PATH_MAX], real[PATH_MAX];
  if (strlen(p) >= PATH_MAX)
    return fderr(L, ENAMETOOLONG);
  strcpy(cur, p);
  for (int n = 0; n < 40; n++) {
    size_t k = strlen(cur);
    while (k > 1 && cur[k - 1] == '/')
      cur[--k] = 0;
    char *q = strrchr(cur, '/');
    const char *base = q ? q + 1 : cur;
    if (!*base || !strcmp(base, ".") || !strcmp(base, "..")) { // the directory itself
      int fd = open(cur, O_PATH | O_DIRECTORY | O_CLOEXEC);
      if (fd < 0)
        return fderr(L, errno);
      fd = high(fd);
      if (fd < 0 || dirpath(fd, real)) {
        int e = errno;
        if (fd >= 0)
          close(fd);
        return fderr(L, e);
      }
      if (!setheld(hd, fd, ".", real))
        return nomem(L);
      return 1;
    }
    if (q) {
      size_t dl = q == cur ? 1 : (size_t)(q - cur);
      memcpy(dir, cur, dl);
      dir[dl] = 0;
    } else
      strcpy(dir, ".");
    int fd = parent >= 0 ? dhigh(parent) : open(dir, O_PATH | O_DIRECTORY | O_CLOEXEC);
    if (fd < 0)
      return fderr(L, errno);
    fd = high(fd);
    if (fd < 0)
      return fderr(L, errno);
    if (follow) {
      ssize_t m = readlinkat(fd, base, t, sizeof t - 1);
      if (m >= 0) {
        t[m] = 0;
        close(fd);
        if (t[0] == '/')
          strcpy(cur, t);
        else {
          if (strlen(dir) + strlen(t) + 2 > PATH_MAX)
            return fderr(L, ENAMETOOLONG);
          strcpy(real, dir);
          strcat(real, "/");
          strcat(real, t);
          strcpy(cur, real);
        }
        continue;
      }
    }
    errno = 0;
    if (dirpath(fd, real) || strlen(real) + strlen(base) + 2 > PATH_MAX) {
      int e = errno ? errno : ENAMETOOLONG;
      close(fd);
      return fderr(L, e);
    }
    if (strcmp(real, "/"))
      strcat(real, "/");
    strcat(real, base);
    // the entry itself, not followed: a link that appeared since readlinkat is followed again (follow), else held
    int ref = openat(fd, base, O_PATH | O_NOFOLLOW | O_CLOEXEC);
    struct stat rs;
    if (ref >= 0) {
      ref = high(ref);
      if (ref < 0 || fstat(ref, &rs)) {
        int e = errno;
        if (ref >= 0)
          close(ref);
        close(fd);
        return fderr(L, e);
      }
      if (follow && S_ISLNK(rs.st_mode)) {
        close(ref);
        close(fd);
        continue;
      }
    }
    if (ref >= 0)
      hd->ref = ref;
    Held *h = setheld(hd, fd, base, real);
    if (!h)
      return nomem(L);
    if (ref >= 0) {
      h->dev = rs.st_dev;
      h->ino = rs.st_ino;
      h->mode = rs.st_mode;
    }
    return 1;
  }
  return fderr(L, ELOOP);
}
static void refpath(const Held *h, char *b) {
  snprintf(b, 64, "/proc/thread-self/fd/%d", h->ref);
}
// the name still leads to the held entry (0), else -1 with errno ESTALE: it was replaced after the policy was asked
static int same(const Held *h) {
  struct stat s;
  if (h->ref < 0)
    return 0;
  if (fstatat(h->fd, h->name, &s, AT_SYMLINK_NOFOLLOW))
    return -1;
  if (s.st_dev != h->dev || s.st_ino != h->ino) {
    errno = ESTALE;
    return -1;
  }
  return 0;
}
static int h_info(lua_State *L) {
  Held *h = ckheld(L, 1);
  lua_pushstring(L, h->real);
  lua_pushstring(L, h->name);
  lua_pushboolean(L, h->fd == AT_FDCWD);
  return 3;
}
// the facts of a file: type (f d l p c b s), size, mode, uid, gid, ino, dev, nlink, mtime (s), mtime_ns
static int pst2(lua_State *L, const struct stat *s) {
  lua_createtable(L, 0, 13);
  lua_pushstring(L, tname(s->st_mode));
  lua_setfield(L, -2, "type");
#define SF(k, v)                                                                                                       \
  lua_pushinteger(L, (lua_Integer)(v));                                                                                \
  lua_setfield(L, -2, k)
  SF("size", s->st_size);
  SF("mode", s->st_mode & 07777);
  SF("uid", s->st_uid);
  SF("gid", s->st_gid);
  SF("ino", s->st_ino);
  SF("dev", s->st_dev);
  SF("nlink", s->st_nlink);
  SF("mtime", s->st_mtim.tv_sec);
  SF("mtime_ns", s->st_mtim.tv_nsec);
  SF("atime", s->st_atim.tv_sec);
  SF("atime_ns", s->st_atim.tv_nsec);
  SF("blocks", s->st_blocks);
  return 1;
}
static int h_stat(lua_State *L) {
  Held *h = ckheld(L, 1);
  struct stat s;
  int nf = lua_toboolean(L, 2);
  if (h->ref >= 0 && (nf || !S_ISLNK(h->mode))) {
    if (fstat(h->ref, &s))
      return fderr(L, errno);
    return pst2(L, &s);
  }
  if (fstatat(h->fd, h->name, &s, nf ? AT_SYMLINK_NOFOLLOW : 0))
    return fderr(L, errno);
  return pst2(L, &s);
}
static int l_fstat2(lua_State *L) {
  struct stat s;
  if (fstat((int)luaL_checkinteger(L, 1), &s))
    return fderr(L, errno);
  return pst2(L, &s);
}
static int h_access(lua_State *L) {
  Held *h = ckheld(L, 1);
  int m = (int)luaL_checkinteger(L, 2);
  char p[64];
  if (h->ref >= 0 && !S_ISLNK(h->mode)) {
    refpath(h, p);
    lua_pushboolean(L, !faccessat(AT_FDCWD, p, m, AT_EACCESS));
    return 1;
  }
  lua_pushboolean(L, !faccessat(h->fd, h->name, m, AT_EACCESS));
  return 1;
}
// h:open(flags [, mode]) -> fd ; flags: r w (read, write), a append, c create, x exclusive, t truncate, n nonblocking,
// N no symlink as the last name, d a directory
static int h_open(lua_State *L) {
  Held *h = ckheld(L, 1);
  const char *f = luaL_checkstring(L, 2);
  int fl = O_CLOEXEC | O_NOCTTY, r = 0, w = 0;
  for (; *f; f++)
    switch (*f) {
    case 'r':
      r = 1;
      break;
    case 'w':
      w = 1;
      break;
    case 'a':
      fl |= O_APPEND;
      w = 1;
      break;
    case 'c':
      fl |= O_CREAT;
      break;
    case 'x':
      fl |= O_EXCL | O_CREAT;
      break;
    case 't':
      fl |= O_TRUNC;
      break;
    case 'n':
      fl |= O_NONBLOCK;
      break;
    case 'N':
      fl |= O_NOFOLLOW;
      break;
    case 'd':
      fl |= O_DIRECTORY;
      break;
    default:
      return luaL_error(L, "dfs open: bad flag '%c'", *f);
    }
  fl |= r && w ? O_RDWR : w ? O_WRONLY : O_RDONLY;
  int fd;
  // an entry that was there when held is opened through its descriptor (the same file, whatever the name is now);
  // a new one by name below the held directory, never through a link that appeared since
  if (h->ref >= 0) {
    char p[64];
    if (fl & O_EXCL)
      return fderr(L, EEXIST);
    if (S_ISLNK(h->mode))
      return fderr(L, ELOOP);
    refpath(h, p);
    fd = open(p, fl & ~(O_CREAT | O_EXCL | O_NOFOLLOW));
  } else
    fd = openat(h->fd, h->name, h->fd == AT_FDCWD ? fl : fl | O_NOFOLLOW, (mode_t)luaL_optinteger(L, 3, 0666));
  fd = vp_ownobj(fd); // a runtime-owned object (the strand count page): never a script's (core/vp.c)
  if (fd < 0)
    return fderr(L, errno);
  fd = high(fd);
  if (fd < 0)
    return fderr(L, errno);
  lua_pushinteger(L, fd);
  return 1;
}
static int hok(lua_State *L, int r) {
  if (r)
    return fderr(L, errno);
  lua_pushboolean(L, 1);
  return 1;
}
static int h_unlink(lua_State *L) {
  Held *h = ckheld(L, 1);
  if (same(h))
    return fderr(L, errno);
  return hok(L, unlinkat(h->fd, h->name, lua_toboolean(L, 2) ? AT_REMOVEDIR : 0));
}
static int h_same(lua_State *L) {
  Held *h = ckheld(L, 1);
  if (h->ref < 0)
    return fderr(L, ESTALE);
  return hok(L, same(h));
}
// mkdir(mode, true) keeps the new directory for traversal or scoped removal.
static int h_mkdir(lua_State *L) {
  Held *h = ckheld(L, 1);
  if (mkdirat(h->fd, h->name, (mode_t)luaL_optinteger(L, 2, 0777)))
    return fderr(L, errno);
  if (lua_toboolean(L, 3)) {
    int fd = high(openat(h->fd, h->name, O_PATH | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC));
    struct stat s;
    if (fd < 0)
      return fderr(L, errno);
    if (fstat(fd, &s)) {
      int e = errno;
      close(fd);
      return fderr(L, e);
    }
    if (h->ref >= 0)
      close(h->ref);
    h->ref = fd;
    h->dev = s.st_dev;
    h->ino = s.st_ino;
    h->mode = s.st_mode;
  }
  return hok(L, 0);
}
static int h_chmod(lua_State *L) {
  Held *h = ckheld(L, 1);
  mode_t m = (mode_t)luaL_checkinteger(L, 2);
  char p[64];
  if (h->ref >= 0) {
    if (S_ISLNK(h->mode))
      return fderr(L, ELOOP);
    refpath(h, p);
    return hok(L, chmod(p, m));
  }
  return hok(L, fchmodat(h->fd, h->name, m, 0));
}
static int h_utime(lua_State *L) {
  Held *h = ckheld(L, 1);
  struct timespec ts[2];
  ts[0].tv_sec = 0;
  ts[0].tv_nsec = UTIME_OMIT;
  if (lua_isnoneornil(L, 2)) {
    ts[1].tv_sec = 0;
    ts[1].tv_nsec = UTIME_NOW;
  } else {
    ts[1].tv_sec = (time_t)luaL_checkinteger(L, 2);
    ts[1].tv_nsec = (long)luaL_optinteger(L, 3, 0);
  }
  if (h->ref >= 0) {
    char p[64];
    if (S_ISLNK(h->mode))
      return fderr(L, ELOOP);
    refpath(h, p);
    return hok(L, utimensat(AT_FDCWD, p, ts, 0));
  }
  return hok(L, utimensat(h->fd, h->name, ts, 0));
}
static int h_symlink(lua_State *L) {
  Held *h = ckheld(L, 1);
  return hok(L, symlinkat(ckpath(L, 2), h->fd, h->name));
}
static int h_readlink(lua_State *L) {
  Held *h = ckheld(L, 1);
  char b[PATH_MAX];
  ssize_t n = h->ref >= 0 ? readlinkat(h->ref, "", b, sizeof b) : readlinkat(h->fd, h->name, b, sizeof b);
  if (n < 0)
    return fderr(L, errno);
  lua_pushlstring(L, b, n);
  return 1;
}
// ---- per-entry calls on a held directory (the table sources, lib/rt/tsrc.lua; spec/16 §15.3, D4). A held
// directory is a hold of the directory itself (name "."), as h:dir() and h:sub() give; the others refuse (ENOTDIR)
static int hdir(const Held *h) {
  if (h->fd != AT_FDCWD && !strcmp(h->name, "."))
    return h->fd;
  errno = ENOTDIR;
  return -1;
}
// a new hold of the directory itself on descriptor fd (O_PATH), its real path read back
static int heldir(lua_State *L, Held *hd, int fd) {
  char real[PATH_MAX];
  fd = high(fd);
  if (fd < 0)
    return fderr(L, errno);
  if (dirpath(fd, real))
    snprintf(real, sizeof real, "?");
  if (!setheld(hd, fd, ".", real))
    return nomem(L);
  return 1;
}
// h:dir(held_only) -> the held directory. Only the default form may open a name without a held directory.
static int h_dir(lua_State *L) {
  int held_only = lua_toboolean(L, 2);
  Held *h = ckheld(L, 1), *hd = preheld(L);
  int fd;
  if (h->fd != AT_FDCWD && !strcmp(h->name, "."))
    fd = fcntl(h->fd, F_DUPFD_CLOEXEC, 3);
  else if (h->ref >= 0 && S_ISDIR(h->mode))
    fd = fcntl(h->ref, F_DUPFD_CLOEXEC, 3);
  else if (held_only || (h->ref >= 0 && !S_ISLNK(h->mode)))
    return fderr(L, ENOTDIR);
  else
    fd = openat(h->fd, h->name, O_PATH | O_DIRECTORY | O_CLOEXEC);
  if (fd < 0)
    return fderr(L, errno);
  return heldir(L, hd, fd);
}
// h:sub(name [, dev, ino]) -> the held directory name below h, never through a link (O_NOFOLLOW); with dev and ino
// it must be that directory (ESTALE otherwise: it was replaced since it was listed). ".." is the parent
static int h_sub(lua_State *L) {
  Held *h = ckheld(L, 1);
  const char *n = ckpath(L, 2);
  int id = !lua_isnoneornil(L, 3);
  dev_t dv = id ? (dev_t)luaL_checkinteger(L, 3) : 0;
  ino_t in = id ? (ino_t)luaL_checkinteger(L, 4) : 0;
  Held *hd = preheld(L);
  int d = hdir(h);
  if (d < 0)
    return fderr(L, errno);
  int fd = openat(d, n, O_PATH | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
  if (fd < 0)
    return fderr(L, errno);
  if (id) {
    struct stat s;
    if (fstat(fd, &s)) {
      int e = errno;
      close(fd);
      return fderr(L, e);
    }
    if (s.st_dev != dv || s.st_ino != in) {
      close(fd);
      return fderr(L, ESTALE);
    }
  }
  return heldir(L, hd, fd);
}
// h:statat(name) -> the facts of the entry name (pst2), the link itself when it is one
static int h_statat(lua_State *L) {
  Held *h = ckheld(L, 1);
  const char *n = ckpath(L, 2);
  struct stat s;
  int d = hdir(h);
  if (d < 0)
    return fderr(L, errno);
  if (fstatat(d, n, &s, AT_SYMLINK_NOFOLLOW))
    return fderr(L, errno);
  return pst2(L, &s);
}
// h:readlinkat(name) -> the target of the link name
static int h_readlinkat(lua_State *L) {
  Held *h = ckheld(L, 1);
  const char *n = ckpath(L, 2);
  char b[PATH_MAX];
  int d = hdir(h);
  if (d < 0)
    return fderr(L, errno);
  ssize_t k = readlinkat(d, n, b, sizeof b);
  if (k < 0)
    return fderr(L, errno);
  lua_pushlstring(L, b, (size_t)k);
  return 1;
}
static int pushbuf(lua_State *L) {
  lua_pushlstring(L, lua_touserdata(L, 1), (size_t)lua_tointeger(L, 2));
  return 1;
}
// h:readat(name, max) -> the first max bytes of the file name below h (a small file: /proc) | nil, msg, errno
static int h_readat(lua_State *L) {
  Held *h = ckheld(L, 1);
  const char *n = ckpath(L, 2);
  lua_Integer max = luaL_checkinteger(L, 3), total = 0;
  int d = hdir(h);
  if (d < 0)
    return fderr(L, errno);
  // the read is into a C buffer while the file is open (Lua may not raise then): on the stack, then on the heap
  char sb[4096], *buf = sb;
  size_t cap = sizeof sb;
  int fd = openat(d, n, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NOCTTY);
  if (fd < 0)
    return fderr(L, errno);
  while (total < max) {
    if ((size_t)total == cap) {
      size_t nc = cap * 2 < (size_t)max ? cap * 2 : (size_t)max;
      char *nb = buf == sb ? malloc(nc) : realloc(buf, nc);
      if (!nb) {
        close(fd);
        if (buf != sb)
          free(buf);
        return fderr(L, ENOMEM);
      }
      if (buf == sb)
        memcpy(nb, sb, (size_t)total);
      buf = nb;
      cap = nc;
    }
    size_t w = cap - (size_t)total < (size_t)(max - total) ? cap - (size_t)total : (size_t)(max - total);
    ssize_t k = read(fd, buf + total, w);
    if (k < 0 && errno == EINTR)
      continue;
    if (k < 0) {
      int e = errno;
      close(fd);
      if (buf != sb)
        free(buf);
      return fderr(L, e);
    }
    if (k == 0)
      break;
    total += k;
  }
  close(fd);
  if (buf == sb) {
    lua_pushlstring(L, buf, (size_t)total);
    return 1;
  }
  // a raise here would leak buf: the string is made under a protected call
  lua_pushcfunction(L, pushbuf);
  lua_pushlightuserdata(L, buf);
  lua_pushinteger(L, total);
  int r = lua_pcall(L, 2, 1, 0);
  free(buf);
  if (r != LUA_OK)
    return lua_error(L);
  return 1;
}
// dfs.sysconf() -> clock ticks a second, page size ; dfs.username(uid) -> the user's name | nil
static int l_sysconf(lua_State *L) {
  long t = sysconf(_SC_CLK_TCK), p = sysconf(_SC_PAGESIZE);
  lua_pushinteger(L, t > 0 ? t : 100);
  lua_pushinteger(L, p > 0 ? p : 4096);
  return 2;
}
static int l_username(lua_State *L) {
  struct passwd pw, *r = NULL;
  char b[4096];
  uid_t u = (uid_t)luaL_checkinteger(L, 1);
  if (getpwuid_r(u, &pw, b, sizeof b, &r) || !r)
    return 0;
  lua_pushstring(L, pw.pw_name);
  return 1;
}
// dfs.groupname(gid) -> the group's name | nil. A group with many members needs more than 8 KiB: on ERANGE the
// buffer doubles, up to 128 KiB
static int l_groupname(lua_State *L) {
  struct group gr, *r = NULL;
  char sb[8192], *b = sb;
  size_t n = sizeof sb;
  gid_t g = (gid_t)luaL_checkinteger(L, 1);
  int e;
  while ((e = getgrgid_r(g, &gr, b, n, &r)) == ERANGE && n < (128 << 10)) {
    n *= 2;
    char *nb = b == sb ? malloc(n) : realloc(b, n);
    if (!nb)
      break;
    b = nb;
  }
  if (e || !r) {
    if (b != sb)
      free(b);
    return 0;
  }
  if (b == sb) {
    lua_pushstring(L, gr.gr_name);
    return 1;
  }
  // a raise here would leak b: the name is pushed under a protected call
  lua_pushcfunction(L, pushbuf);
  lua_pushlightuserdata(L, gr.gr_name);
  lua_pushinteger(L, (lua_Integer)strlen(gr.gr_name));
  int rc = lua_pcall(L, 2, 1, 0);
  free(b);
  if (rc != LUA_OK)
    return lua_error(L);
  return 1;
}
// dfs.renameh(from, to, noreplace) ; dfs.linkh(from, to): both held
static int l_renameh(lua_State *L) {
  Held *a = ckheld(L, 1), *b = ckheld(L, 2);
  int nr = lua_toboolean(L, 3);
  if (same(a))
    return fderr(L, errno);
#ifdef SYS_renameat2
  if (nr)
    return hok(L, (int)syscall(SYS_renameat2, a->fd, a->name, b->fd, b->name, 1u));
#else
  if (nr) {
    errno = EINVAL;
    return hok(L, -1);
  }
#endif
  return hok(L, renameat(a->fd, a->name, b->fd, b->name));
}
static int l_linkh(lua_State *L) {
  Held *a = ckheld(L, 1), *b = ckheld(L, 2);
  if (same(a))
    return fderr(L, errno);
  return hok(L, linkat(a->fd, a->name, b->fd, b->name, 0));
}
// h:sibling(name) -> a held name in the same directory
static int h_sibling(lua_State *L) {
  Held *h = ckheld(L, 1);
  const char *n = ckpath(L, 2);
  Held *hd = preheld(L);
  int fd = h->fd == AT_FDCWD ? AT_FDCWD : dhigh(h->fd);
  if (fd == -1)
    return fderr(L, errno);
  if (!setheld(hd, fd, n, n))
    return nomem(L);
  return 1;
}
// h:temp(mode) -> fd, file, dir : a new file in a new private directory ".dsh.XXXXXXXX" (0700) beside the held name.
// Only we can change what is in it, so what is renamed from it is what we wrote, even when others may rename entries
// in the target's directory. file is held below dir's descriptor; dir is held (with its identity) to remove it.
// Fixed length: a long target name never makes it too long
static int h_temp(lua_State *L) {
  Held *h = ckheld(L, 1);
  mode_t m = (mode_t)luaL_optinteger(L, 2, 0600);
  static const char A[] = "abcdefghijklmnopqrstuvwxyz0123456789";
  if (h->fd == AT_FDCWD)
    return fderr(L, EINVAL);
  Held *hf = preheld(L), *hd2 = preheld(L);
  char n[16];
  for (int i = 0; i < 100; i++) {
    unsigned char r[8];
    if (getrandom(r, sizeof r, GRND_NONBLOCK) != (ssize_t)sizeof r) {
      struct timespec t;
      clock_gettime(CLOCK_MONOTONIC, &t);
      uint64_t x = (uint64_t)t.tv_nsec * 2654435761u ^ (uint64_t)(uintptr_t)&r ^ (uint64_t)i;
      memcpy(r, &x, 8);
    }
    memcpy(n, ".dsh.", 5);
    for (int k = 0; k < 8; k++)
      n[5 + k] = A[r[k] % 36];
    n[13] = 0;
    if (mkdirat(h->fd, n, 0700)) {
      if (errno == EEXIST)
        continue;
      return fderr(L, errno);
    }
    struct stat ds;
    int dfd = openat(h->fd, n, O_PATH | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC), e;
    if (dfd < 0 || (dfd = high(dfd)) < 0 || fstat(dfd, &ds)) {
      e = errno;
      if (dfd >= 0)
        close(dfd);
      unlinkat(h->fd, n, AT_REMOVEDIR);
      return fderr(L, e);
    }
    int fd = openat(dfd, "f", O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, m);
    if (fd >= 0)
      fd = high(fd);
    int pfd = fd < 0 ? -1 : dhigh(h->fd), dfd2 = pfd < 0 ? -1 : dhigh(dfd);
    if (fd < 0 || pfd < 0 || dfd2 < 0) {
      e = errno;
      if (fd >= 0) {
        close(fd);
        unlinkat(dfd, "f", 0);
      }
      if (pfd >= 0)
        close(pfd);
      close(dfd);
      unlinkat(h->fd, n, AT_REMOVEDIR);
      return fderr(L, e);
    }
    hd2->ref = dfd2;
    char fp[24];
    snprintf(fp, sizeof fp, "%s/f", n);
    if (!setheld(hf, dfd, "f", "f")) {
      close(fd);
      close(pfd);
      close(dfd2);
      hd2->ref = -1;
      unlinkat(h->fd, fp, 0);
      unlinkat(h->fd, n, AT_REMOVEDIR);
      return nomem(L);
    }
    Held *d = setheld(hd2, pfd, n, n);
    if (!d) {
      close(fd);
      unlinkat(h->fd, fp, 0);
      unlinkat(h->fd, n, AT_REMOVEDIR);
      return nomem(L);
    }
    lua_pushinteger(L, fd);
    lua_insert(L, -3);
    d->dev = ds.st_dev;
    d->ino = ds.st_ino;
    d->mode = ds.st_mode;
    return 3;
  }
  return fderr(L, EEXIST);
}
static int bycmp(const void *a, const void *b) {
  const char *x = *(char *const *)a, *y = *(char *const *)b;
  return strcmp(x, y);
}
// h:list() -> sorted names (byte order) with their types: { {name, type}, … } ; type f d l p c b s, "?" when unknown
static int h_list(lua_State *L) {
  Held *h = ckheld(L, 1);
  Dguard *g = dguard(L, "dfs.dirguard");
  int fd = h->ref >= 0 ? openat(h->ref, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
                       : openat(h->fd, h->name, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  if (fd < 0)
    return fderr(L, errno);
  DIR *d = fdopendir(fd);
  if (!d) {
    int e = errno;
    close(fd);
    return fderr(L, e);
  }
  size_t n = 0, cap = 64;
  char **v = malloc(cap * sizeof *v);
  if (!v) {
    closedir(d);
    return fderr(L, ENOMEM);
  }
  g->v = v;
  g->d = d;
  struct dirent *e;
  int en = 0;
  while ((errno = 0, e = readdir(d))) {
    if (e->d_name[0] == '.' && (!e->d_name[1] || (e->d_name[1] == '.' && !e->d_name[2])))
      continue;
    char t = 0;
    switch (e->d_type) {
    case DT_REG:
      t = 'f';
      break;
    case DT_DIR:
      t = 'd';
      break;
    case DT_LNK:
      t = 'l';
      break;
    case DT_FIFO:
      t = 'p';
      break;
    case DT_CHR:
      t = 'c';
      break;
    case DT_BLK:
      t = 'b';
      break;
    case DT_SOCK:
      t = 's';
      break;
    default: {
      struct stat s;
      t = !fstatat(dirfd(d), e->d_name, &s, AT_SYMLINK_NOFOLLOW) ? *tname(s.st_mode) : '?';
    }
    }
    if (n == cap) {
      char **nv = realloc(v, (cap *= 2) * sizeof *v);
      if (!nv) {
        en = ENOMEM;
        break;
      }
      v = g->v = nv;
    }
    size_t l = strlen(e->d_name);
    char *c = malloc(l + 2);
    if (!c) {
      en = ENOMEM;
      break;
    }
    c[0] = t;
    memcpy(c + 1, e->d_name, l + 1);
    v[n++] = c + 1;
    g->n = n;
    if (vp_pending_sig()) {
      en = EINTR;
      break;
    }
  }
  if (!en && errno)
    en = errno;
  closedir(d);
  g->d = 0;
  if (!en)
    qsort(v, n, sizeof *v, bycmp);
  if (!en) {
    lua_createtable(L, (int)n, 0);
    for (size_t i = 0; i < n; i++) {
      lua_createtable(L, 2, 0);
      lua_pushstring(L, v[i]);
      lua_rawseti(L, -2, 1);
      lua_pushlstring(L, v[i] - 1, 1);
      lua_rawseti(L, -2, 2);
      lua_rawseti(L, -2, (lua_Integer)i + 1);
    }
  }
  for (size_t i = 0; i < n; i++)
    free(v[i] - 1);
  free(v);
  g->v = 0;
  g->n = 0;
  if (en)
    return fderr(L, en);
  return 1;
}
// h:rmtree() -> count | nil, msg, errno, where : everything below and the name itself; symlinks are removed, not
// followed. Each directory is checked once it is open, before it is read: one that is not on the mount its parent is
// on (a mount point, a bind mount of the same file system too) is refused, and nothing below it is touched
// musl 1.2.5 has no STATX_MNT_ID; the kernel's stx_mnt_id is its first padding word
#ifndef STATX_MNT_ID
#define STATX_MNT_ID 0x1000U
#define STX_MNT_ID(x) ((x).__pad1[0])
#else
#define STX_MNT_ID(x) ((x).stx_mnt_id)
#endif
static int mntof(int fd, uint64_t *m) {
  struct statx x;
  if (statx(fd, "", AT_EMPTY_PATH | AT_SYMLINK_NOFOLLOW, STATX_MNT_ID, &x))
    return -1;
  if (!(x.stx_mask & STATX_MNT_ID)) {
    errno = ENOSYS;
    return -1;
  }
  *m = STX_MNT_ID(x);
  return 0;
}
static int rmin(int dfd, const char *name, uint64_t mnt, const Held *root, int depth, long long *count, char *where) {
  if (depth > 1000) {
    snprintf(where, PATH_MAX, "%s", name);
    return ELOOP;
  }
  int fd = openat(dfd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
  if (fd < 0) {
    int e = errno;
    snprintf(where, PATH_MAX, "%s", name);
    return e;
  }
  uint64_t m;
  struct stat rs;
  if (mntof(fd, &m)) {
    int e = errno;
    close(fd);
    snprintf(where, PATH_MAX, "%s", name);
    return e;
  }
  if (m != mnt) {
    close(fd);
    snprintf(where, PATH_MAX, "%s", name);
    return EXDEV;
  }
  // the root is the directory the policy was asked about
  if (root && (fstat(fd, &rs) || rs.st_dev != root->dev || rs.st_ino != root->ino)) {
    close(fd);
    snprintf(where, PATH_MAX, "%s", name);
    return ESTALE;
  }
  DIR *d = fdopendir(fd);
  if (!d) {
    int e = errno;
    close(fd);
    snprintf(where, PATH_MAX, "%s", name);
    return e;
  }
  struct dirent *e;
  int r = 0;
  while ((e = readdir(d))) {
    if (e->d_name[0] == '.' && (!e->d_name[1] || (e->d_name[1] == '.' && !e->d_name[2])))
      continue;
    if (vp_pending_sig()) {
      r = EINTR;
      break;
    }
    struct stat s;
    if (fstatat(dirfd(d), e->d_name, &s, AT_SYMLINK_NOFOLLOW)) {
      r = errno;
      snprintf(where, PATH_MAX, "%s/%s", name, e->d_name);
      break;
    }
    if (S_ISDIR(s.st_mode)) {
      r = rmin(dirfd(d), e->d_name, mnt, NULL, depth + 1, count, where);
      if (r) {
        char t[PATH_MAX];
        snprintf(t, sizeof t, "%s/%s", name, where);
        memcpy(where, t, PATH_MAX);
        break;
      }
    } else if (unlinkat(dirfd(d), e->d_name, 0)) {
      r = errno;
      snprintf(where, PATH_MAX, "%s/%s", name, e->d_name);
      break;
    } else
      (*count)++;
  }
  closedir(d);
  if (r)
    return r;
  if (unlinkat(dfd, name, AT_REMOVEDIR)) {
    int e2 = errno;
    snprintf(where, PATH_MAX, "%s", name);
    return e2;
  }
  (*count)++;
  return 0;
}
static int h_rmtree(lua_State *L) {
  Held *h = ckheld(L, 1);
  struct stat s;
  if (fstatat(h->fd, h->name, &s, AT_SYMLINK_NOFOLLOW))
    return fderr(L, errno);
  if (h->ref < 0 || s.st_dev != h->dev || s.st_ino != h->ino)
    return fderr(L, ESTALE);
  long long count = 0;
  char where[PATH_MAX];
  where[0] = 0;
  if (!S_ISDIR(s.st_mode)) {
    if (unlinkat(h->fd, h->name, 0))
      return fderr(L, errno);
    lua_pushinteger(L, 1);
    return 1;
  }
  uint64_t mnt = 0;
  int r;
  if (h->fd == AT_FDCWD)
    return fderr(L, EINVAL); // (a plain hold is for looking only)
  r = mntof(h->fd, &mnt) ? errno : 0;
  if (!r)
    r = rmin(h->fd, h->name, mnt, h, 0, &count, where);
  if (r) {
    if (r == EINTR)
      vp_checkint(L);
    lua_pushnil(L);
    lua_pushstring(L, r == EXDEV ? "a mount point" : strerror(r));
    lua_pushinteger(L, r);
    lua_pushstring(L, where);
    return 4;
  }
  lua_pushinteger(L, count);
  return 1;
}
// dfs.readall(fd, max) -> text | nil, msg, errno ; more than max bytes: nil, "tooLarge"
static int l_readall(lua_State *L) {
  int fd = (int)luaL_checkinteger(L, 1);
  lua_Integer max = luaL_checkinteger(L, 2);
  struct stat s;
  size_t cap = 65536;
  if (!fstat(fd, &s) && S_ISREG(s.st_mode) && s.st_size > 0) {
    if (s.st_size > max) {
      lua_pushnil(L);
      lua_pushliteral(L, "tooLarge");
      return 2;
    }
    cap = (size_t)s.st_size + 1;
  }
  luaL_Buffer b;
  luaL_buffinit(L, &b);
  size_t total = 0;
  for (;;) {
    char *p = luaL_prepbuffsize(&b, cap);
    ssize_t k = mio_read(fd, p, cap);
    if (k < 0)
      return fderr(L, errno);
    if (k == 0)
      break;
    total += (size_t)k;
    if ((lua_Integer)total > max) {
      lua_pushnil(L);
      lua_pushliteral(L, "tooLarge");
      return 2;
    }
    luaL_addsize(&b, (size_t)k);
    if (cap < (1 << 20))
      cap = 1 << 20;
  }
  luaL_pushresult(&b);
  return 1;
}
// dfs.read(fd, n) -> text ("" at the end) | nil, msg, errno
static int l_read(lua_State *L) {
  int fd = (int)luaL_checkinteger(L, 1);
  size_t n = (size_t)luaL_checkinteger(L, 2);
  luaL_Buffer b;
  char *p = luaL_buffinitsize(L, &b, n);
  ssize_t k = mio_read(fd, p, n);
  if (k < 0)
    return fderr(L, errno);
  luaL_pushresultsize(&b, (size_t)k);
  return 1;
}
// dfs.write(fd, text) -> true | nil, msg, errno, bytes written before the failure (all of it)
static int l_writeall(lua_State *L) {
  int fd = (int)luaL_checkinteger(L, 1);
  size_t n, done = 0;
  const char *s = luaL_checklstring(L, 2, &n);
  while (n) {
    ssize_t k = mio_write(fd, s, n);
    if (k < 0) {
      fderr(L, errno);
      lua_pushinteger(L, (lua_Integer)done);
      return 4;
    }
    s += k;
    n -= (size_t)k;
    done += (size_t)k;
  }
  lua_pushboolean(L, 1);
  return 1;
}
// dfs.copy(in, out, max) -> bytes | nil, msg, errno ; past max: nil, "tooLarge" ; copy_file_range, else read and write
static int l_copy(lua_State *L) {
  int in = (int)luaL_checkinteger(L, 1), out = (int)luaL_checkinteger(L, 2);
  lua_Integer max = luaL_optinteger(L, 3, LUA_MAXINTEGER);
  long long tot = 0;
  int cfr = 1;
  char *buf = NULL;
  for (;;) {
    if (vp_pending_sig()) {
      free(buf);
      return fderr(L, EINTR);
    }
    ssize_t k = -1;
    // (at most one byte past max: tooLarge is told without writing a whole chunk beyond it)
    size_t chunk = max - tot < (1 << 20) ? (size_t)(max - tot) + 1 : (size_t)1 << 20;
    if (cfr) {
      k = copy_file_range(in, NULL, out, NULL, chunk, 0);
      if (k < 0 && errno == EINTR)
        continue;
      if (k < 0) {
        if (errno == EXDEV || errno == EINVAL || errno == ENOSYS || errno == EOPNOTSUPP || errno == EBADF)
          cfr = 0;
        else {
          int e = errno;
          free(buf);
          return fderr(L, e);
        }
      }
    }
    if (!cfr) {
      if (!buf && !(buf = malloc(1 << 17)))
        return fderr(L, ENOMEM);
      k = mio_read(in, buf, chunk < (1 << 17) ? chunk : 1 << 17);
      if (k < 0) {
        int e = errno;
        free(buf);
        return fderr(L, e);
      }
      for (ssize_t o = 0; o < k;) {
        ssize_t w = mio_write(out, buf + o, (size_t)(k - o));
        if (w < 0) {
          int e = errno;
          free(buf);
          return fderr(L, e);
        }
        o += w;
      }
    }
    if (k == 0)
      break;
    tot += k;
    if (tot > max) {
      free(buf);
      lua_pushnil(L);
      lua_pushliteral(L, "tooLarge");
      return 2;
    }
  }
  free(buf);
  lua_pushinteger(L, tot);
  return 1;
}
static int l_fsync(lua_State *L) {
  int fd = (int)luaL_checkinteger(L, 1);
  if (fsync(fd) && errno != EINVAL && errno != EROFS)
    return fderr(L, errno);
  lua_pushboolean(L, 1);
  return 1;
}
static int l_fdatasync(lua_State *L) {
  int fd = (int)luaL_checkinteger(L, 1);
  if (fdatasync(fd) && errno != EINVAL && errno != EROFS)
    return fderr(L, errno);
  lua_pushboolean(L, 1);
  return 1;
}
static int h_fsyncdir(lua_State *L) {
  Held *h = ckheld(L, 1);
  int fd = h->fd == AT_FDCWD ? open(".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
                             : openat(h->fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  if (fd < 0)
    return fderr(L, errno);
  int r = fsync(fd);
  int e = errno;
  close(fd);
  if (r && e != EINVAL && e != EROFS)
    return fderr(L, e);
  lua_pushboolean(L, 1);
  return 1;
}
// dfs.borrow(n) -> fd, identity | nil, msg, errno : the script's descriptor n (0 to 511, open), as a copy of our own
// (it cannot be closed or replaced under us while it is written), and what it is, for the policy
static int l_borrow(lua_State *L) {
  lua_Integer n = luaL_checkinteger(L, 1);
  if (n < 0 || n >= FDLOW)
    return fderr(L, EBADF);
  int fd = dhigh((int)n);
  if (fd < 0)
    return fderr(L, errno);
  char b[PATH_MAX];
  if (dirpath(fd, b)) {
    int e = errno;
    close(fd);
    return fderr(L, e);
  }
  lua_pushinteger(L, fd);
  lua_pushstring(L, b);
  return 2;
}
static int l_fchmod(lua_State *L) {
  return hok(L, fchmod((int)luaL_checkinteger(L, 1), (mode_t)luaL_checkinteger(L, 2)));
}
// zstd's per-file output keeps the source identity and precise mtime, without set-id bits.
static int l_zstdmeta(lua_State *L) {
  int out = (int)luaL_checkinteger(L, 1), in = (int)luaL_checkinteger(L, 2);
  struct stat src, dst;
  if (fstat(in, &src) || fstat(out, &dst))
    return err(L);
  if (!S_ISREG(src.st_mode)) {
    lua_pushboolean(L, 1);
    return 1;
  }
  if ((src.st_uid != dst.st_uid || src.st_gid != dst.st_gid) && fchown(out, src.st_uid, src.st_gid) && errno != EPERM)
    return err(L);
  if (fchmod(out, src.st_mode & 0777))
    return err(L);
  struct timespec ts[2] = {{0, UTIME_OMIT}, src.st_mtim};
  return pk(L, futimens(out, ts));
}
static int l_closefd(lua_State *L) {
  int fd = (int)luaL_checkinteger(L, 1);
  return hok(L, close(fd));
}
static int l_blocking(lua_State *L) {
  int fd = (int)luaL_checkinteger(L, 1);
  int f = fcntl(fd, F_GETFL);
  return hok(L, f < 0 ? -1 : fcntl(fd, F_SETFL, f & ~O_NONBLOCK));
}
// dfs.keepid(tmp, old) -> true | nil, what, errno : the replaced file's owner and group, its extended attributes (ACLs,
// the SELinux label, capabilities: after fchown, which clears capabilities), then its mode last (set-id bits too)
static int l_keepid(lua_State *L) {
  int t = (int)luaL_checkinteger(L, 1), o = (int)luaL_checkinteger(L, 2);
  struct stat so, st;
  if (fstat(o, &so) || fstat(t, &st))
    return fderr(L, errno);
  if ((so.st_uid != st.st_uid || so.st_gid != st.st_gid) && fchown(t, so.st_uid, so.st_gid)) {
    int e = errno;
    lua_pushnil(L);
    lua_pushfstring(L, "cannot give the new file the owner %d:%d (%s)", (int)so.st_uid, (int)so.st_gid, strerror(e));
    lua_pushinteger(L, e);
    return 3;
  }
  ssize_t n = flistxattr(o, NULL, 0);
  if (n < 0 && errno != ENOTSUP && errno != EOPNOTSUPP) {
    int e = errno;
    lua_pushnil(L);
    lua_pushfstring(L, "cannot list the extended attributes (%s)", strerror(e));
    lua_pushinteger(L, e);
    return 3;
  }
  if (n > 0) {
    char *names = malloc((size_t)n), *val = NULL;
    size_t vcap = 0;
    if (!names)
      return fderr(L, ENOMEM);
    n = flistxattr(o, names, (size_t)n);
    const char *bad = NULL;
    int e = 0;
    for (ssize_t i = 0; n > 0 && i < n; i += (ssize_t)strlen(names + i) + 1) {
      const char *nm = names + i;
      ssize_t vl = fgetxattr(o, nm, NULL, 0);
      if (vl < 0) {
        bad = nm;
        e = errno;
        break;
      }
      if ((size_t)vl + 1 > vcap) {
        char *nv = realloc(val, (size_t)vl + 1);
        if (!nv) {
          bad = nm;
          e = ENOMEM;
          break;
        }
        val = nv;
        vcap = (size_t)vl + 1;
      }
      vl = fgetxattr(o, nm, val, vcap);
      if (vl < 0) {
        bad = nm;
        e = errno;
        break;
      }
      if (fsetxattr(t, nm, val, (size_t)vl, 0)) {
        bad = nm;
        e = errno;
        break;
      }
    }
    if (n < 0 && !bad) {
      e = errno;
      bad = "(list)";
    }
    if (bad) {
      lua_pushnil(L);
      lua_pushfstring(L, "cannot copy the extended attribute %s (%s)", bad, strerror(e));
      free(names);
      free(val);
      lua_pushinteger(L, e);
      return 3;
    }
    free(names);
    free(val);
  }
  // what the new file got from its directory (a default ACL) and the old one has not: removed, or the old mode would
  // widen the inherited ACL's mask. The security namespace (labels) is the system's
  ssize_t tn = flistxattr(t, NULL, 0);
  if (tn > 0) {
    char *tl = malloc((size_t)tn + 1);
    if (!tl)
      return fderr(L, ENOMEM);
    tn = flistxattr(t, tl, (size_t)tn);
    const char *bad = NULL;
    int e = 0;
    for (ssize_t i = 0; tn > 0 && i < tn; i += (ssize_t)strlen(tl + i) + 1) {
      const char *nm = tl + i;
      if (!strncmp(nm, "security.", 9))
        continue;
      if (fgetxattr(o, nm, NULL, 0) >= 0)
        continue;
      if (errno != ENODATA) {
        bad = nm;
        e = errno;
        break;
      }
      if (fremovexattr(t, nm) && errno != ENODATA) {
        bad = nm;
        e = errno;
        break;
      }
    }
    if (bad) {
      lua_pushnil(L);
      lua_pushfstring(L, "cannot remove the inherited extended attribute %s (%s)", bad, strerror(e));
      free(tl);
      lua_pushinteger(L, e);
      return 3;
    }
    free(tl);
  } else if (tn < 0 && errno != ENOTSUP && errno != EOPNOTSUPP) {
    int e = errno;
    lua_pushnil(L);
    lua_pushfstring(L, "cannot list the new file's extended attributes (%s)", strerror(e));
    lua_pushinteger(L, e);
    return 3;
  }
  if (fchmod(t, so.st_mode & 07777))
    return fderr(L, errno);
  lua_pushboolean(L, 1);
  return 1;
}
// the library write budget (spec/16 §1): bytes the File API and codec streams wrote, per process (every strand)
static _Atomic long long budget_used;
// n more bytes against the budget -> 1 (counted) or 0 (past the limit, not counted); *used: the total after (or before
// a refusal). Lua's dfs.budget and SQLite's file writes (core/mod_sqlite.c) share it
int dfs_budget(long long n, long long lim, long long *used) {
  long long now = atomic_fetch_add(&budget_used, n) + n;
  if (lim >= 0 && now > lim) {
    atomic_fetch_sub(&budget_used, n);
    if (used)
      *used = now - n;
    return 0;
  }
  if (used)
    *used = now;
  return 1;
}
// dfs.budget(n, limit) -> true, used | false, used : n more bytes; past the limit (limit < 0: none) they are not
// counted
static int l_budget(lua_State *L) {
  long long n = (long long)luaL_checkinteger(L, 1), lim = (long long)luaL_checkinteger(L, 2), used;
  int ok = dfs_budget(n, lim, &used);
  lua_pushboolean(L, ok);
  lua_pushinteger(L, used);
  return 2;
}
int luaopen_dfs(lua_State *L) {
  static const luaL_Reg F[] = {{"readdir", l_readdir},   {"fstat", l_fstat},         {"isreg", l_isreg},
                               {"stat", l_stat},         {"readlink", l_readlink},   {"mkdir", l_mkdir},
                               {"chmod", l_chmod},       {"symlink", l_symlink},     {"utime", l_utime},
                               {"rename", l_rename},     {"nice", l_nice},           {"times", l_times},
                               {"hold", l_hold},         {"fstat2", l_fstat2},       {"renameh", l_renameh},
                               {"linkh", l_linkh},       {"readall", l_readall},     {"read", l_read},
                               {"write", l_writeall},    {"copy", l_copy},           {"fdatasync", l_fdatasync},
                               {"closefd", l_closefd},   {"borrow", l_borrow},       {"fsync", l_fsync},
                               {"fchmod", l_fchmod},     {"blocking", l_blocking},   {"keepid", l_keepid},
                               {"zstdmeta", l_zstdmeta}, {"budget", l_budget},       {"sysconf", l_sysconf},
                               {"username", l_username}, {"groupname", l_groupname}, {0, 0}};
  static const luaL_Reg H[] = {{"info", h_info},
                               {"stat", h_stat},
                               {"access", h_access},
                               {"open", h_open},
                               {"unlink", h_unlink},
                               {"mkdir", h_mkdir},
                               {"chmod", h_chmod},
                               {"utime", h_utime},
                               {"symlink", h_symlink},
                               {"readlink", h_readlink},
                               {"sibling", h_sibling},
                               {"temp", h_temp},
                               {"list", h_list},
                               {"rmtree", h_rmtree},
                               {"fsyncdir", h_fsyncdir},
                               {"close", h_close},
                               {"same", h_same},
                               {"dir", h_dir},
                               {"sub", h_sub},
                               {"statat", h_statat},
                               {"readlinkat", h_readlinkat},
                               {"readat", h_readat},
                               {0, 0}};
  luaL_newmetatable(L, HELD);
  lua_pushcfunction(L, h_close);
  lua_setfield(L, -2, "__gc");
  lua_pushcfunction(L, h_close);
  lua_setfield(L, -2, "__close");
  luaL_newlib(L, H);
  lua_setfield(L, -2, "__index");
  lua_pop(L, 1);
  luaL_newlib(L, F);
  return 1;
}
