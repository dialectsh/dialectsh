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
#include "mod_fs.h"
#include "modio.h"
// a path or name with a NUL byte is refused: C would stop at the NUL where Lua and the hooks saw the whole string
const char *dfs_ckpath(lua_State *L, int i) {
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
const char *dfs_tname(mode_t m) {
  return S_ISREG(m)    ? "f"
         : S_ISDIR(m)  ? "d"
         : S_ISLNK(m)  ? "l"
         : S_ISFIFO(m) ? "p"
         : S_ISCHR(m)  ? "c"
         : S_ISBLK(m)  ? "b"
                       : "s";
}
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
Dguard *dfs_dguard(lua_State *L, const char *mt) {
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
  const char *p = dfs_ckpath(L, 1);
  Dguard *g = dfs_dguard(L, "dfs.dirguard");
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
      t = !fstatat(dfd, e->d_name, &s, AT_SYMLINK_NOFOLLOW) ? dfs_tname(s.st_mode) : "?";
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
  lua_pushstring(L, dfs_tname(s->st_mode));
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
  // (zsh's zstat: the times in whole seconds, the device a special file is, and the block counts)
  lua_pushinteger(L, s->st_mtim.tv_sec);
  lua_setfield(L, -2, "mtime_s");
  lua_pushinteger(L, s->st_atim.tv_sec);
  lua_setfield(L, -2, "atime_s");
  lua_pushinteger(L, s->st_ctim.tv_sec);
  lua_setfield(L, -2, "ctime_s");
  // (the nanoseconds beside those: a time may be any 64-bit number of seconds, so one number for both can overflow)
  lua_pushinteger(L, s->st_mtim.tv_nsec);
  lua_setfield(L, -2, "mtime_n");
  lua_pushinteger(L, s->st_atim.tv_nsec);
  lua_setfield(L, -2, "atime_n");
  lua_pushinteger(L, s->st_ctim.tv_nsec);
  lua_setfield(L, -2, "ctime_n");
  lua_pushinteger(L, (lua_Integer)s->st_rdev);
  lua_setfield(L, -2, "rdev");
  lua_pushinteger(L, s->st_blksize);
  lua_setfield(L, -2, "blksize");
  lua_pushinteger(L, s->st_blocks);
  lua_setfield(L, -2, "blocks");
  lua_pushinteger(L, s->st_mode);
  lua_setfield(L, -2, "fullmode");
  return 1;
}
static int l_fstat(lua_State *L) {
  struct stat s;
  if (fstat(vp_ckfd(L, 1), &s))
    return err(L);
  return pst(L, &s);
}
static int l_isreg(lua_State *L) {
  struct stat s;
  lua_pushboolean(L, !stat(dfs_ckpath(L, 1), &s) && S_ISREG(s.st_mode));
  return 1;
}
// dfs.stat(path [, nofollow]) -> {type=f|d|l|p|c|b|s, size, mode(with type bits stripped), rdev_major, rdev_minor, ...}
// | nil, msg, errno
static int l_stat(lua_State *L) {
  struct stat s;
  const char *p = dfs_ckpath(L, 1);
  if (lua_toboolean(L, 2) ? lstat(p, &s) : stat(p, &s))
    return err(L);
  pst(L, &s);
  lua_pushinteger(L, major(s.st_rdev));
  lua_setfield(L, -2, "rdev_major");
  lua_pushinteger(L, minor(s.st_rdev));
  lua_setfield(L, -2, "rdev_minor");
  return 1;
}
static int l_readlink(lua_State *L) {
  char b[4096];
  ssize_t n = readlink(dfs_ckpath(L, 1), b, sizeof b);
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
  return pk(L, mkdir(dfs_ckpath(L, 1), (mode_t)luaL_optinteger(L, 2, 0777)));
}
static int l_chmod(lua_State *L) {
  return pk(L, chmod(dfs_ckpath(L, 1), (mode_t)luaL_checkinteger(L, 2)));
}
static int l_symlink(lua_State *L) {
  return pk(L, symlink(dfs_ckpath(L, 1), dfs_ckpath(L, 2)));
}
// dfs.link(src, dst): a hard link; a symlink src is linked itself
static int l_link(lua_State *L) {
  return pk(L, linkat(AT_FDCWD, dfs_ckpath(L, 1), AT_FDCWD, dfs_ckpath(L, 2), 0));
}
// dfs.mknod(path, mode, dev): a FIFO (S_IFIFO in mode) or a device node; dev is the packed device number
static int l_mknod(lua_State *L) {
  mode_t mode = (mode_t)luaL_checkinteger(L, 2);
  dev_t dev = (dev_t)luaL_optinteger(L, 3, 0);
  return pk(L, mknod(dfs_ckpath(L, 1), mode, dev));
}
// dfs.chown(path, uid, gid, nofollow): -1 keeps an id; nofollow changes a symlink itself
static int l_chown(lua_State *L) {
  uid_t uid = (uid_t)luaL_checkinteger(L, 2);
  gid_t gid = (gid_t)luaL_checkinteger(L, 3);
  int flags = lua_toboolean(L, 4) ? AT_SYMLINK_NOFOLLOW : 0;
  return pk(L, fchownat(AT_FDCWD, dfs_ckpath(L, 1), uid, gid, flags));
}
static int l_utime(lua_State *L) {
  // (an integer is taken whole: a double holds no more than 53 bits of it)
  time_t t = lua_isinteger(L, 2) ? (time_t)lua_tointeger(L, 2) : (time_t)luaL_checknumber(L, 2);
  struct timespec ts[2];
  ts[0].tv_sec = ts[1].tv_sec = t;
  ts[0].tv_nsec = ts[1].tv_nsec = 0;
  return pk(L, utimensat(AT_FDCWD, dfs_ckpath(L, 1), ts, lua_toboolean(L, 3) ? AT_SYMLINK_NOFOLLOW : 0));
}
static int l_rename(lua_State *L) {
  return pk(L, rename(dfs_ckpath(L, 1), dfs_ckpath(L, 2)));
}

// ---- the File API of dialectsh scripts (spec/16 §3.4): a path is resolved once into a held directory and a final
// name; every later step acts on that descriptor (openat, unlinkat, mkdirat, renameat2, fchmodat, utimensat, linkat),
// so the name is never looked up again. The descriptors sit high (from 512), out of the script's way, close-on-exec.
// Written for dialectsh from the system calls' manuals.
// The methods of a held path (h:open, h:list, h:rmtree, ...) are in core/mod_fs_held.c; core/mod_fs.h is what the two
// files share.
#include <stdlib.h>
#include <stdio.h>
#include <stdint.h>
#include <limits.h>
#include <time.h>
#include <sys/xattr.h>
#include <sys/random.h>
#include <sys/syscall.h>
#include <pwd.h>
#include <grp.h>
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
#define FDLOW 512
int dfs_high(int fd) {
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
int dfs_dhigh(int fd) {
  int n = fcntl(fd, F_DUPFD_CLOEXEC, FDLOW);
  if (n < 0 && (errno == EINVAL || errno == EMFILE))
    n = fcntl(fd, F_DUPFD_CLOEXEC, 3);
  return n;
}
int dfs_fderr(lua_State *L, int e) {
  if (e == EINTR)
    vp_checkint(L);
  lua_pushnil(L);
  lua_pushstring(L, strerror(e));
  lua_pushinteger(L, e);
  return 3;
}
// A hold is made in two steps so that no descriptor is open while Lua may raise: preheld (an empty hold, before
// anything is opened), then setheld (the descriptors, which it owns from then on, even when it fails)
Held *dfs_preheld(lua_State *L) {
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
Held *dfs_setheld(Held *h, int fd, const char *name, const char *real) {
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
int dfs_nomem(lua_State *L) {
  return luaL_error(L, "out of memory");
}
Held *dfs_ckheld(lua_State *L, int i) {
  Held *h = luaL_checkudata(L, i, HELD);
  if (!h->name)
    luaL_error(L, "the held path is closed");
  return h;
}
// dirpath: the real path of a held directory; a full buffer may be a path cut short, so it is ENAMETOOLONG
int dfs_dirpath(int fd, char *b) {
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
  const char *p = dfs_ckpath(L, 1);
  int follow = lua_toboolean(L, 2), plain = lua_toboolean(L, 3);
  if (!*p)
    return dfs_fderr(L, ENOENT);
  // Recursive copy resolves one destination name in the directory already entered.
  int parent = -1;
  if (!lua_isnoneornil(L, 4)) {
    Held *d = dfs_ckheld(L, 4);
    if (plain || follow || strchr(p, '/') || !strcmp(p, ".") || !strcmp(p, ".."))
      return dfs_fderr(L, EINVAL);
    parent = S_ISDIR(d->mode) ? d->ref : !strcmp(d->name, ".") ? d->fd : -1;
    if (parent < 0)
      return dfs_fderr(L, ENOTDIR);
  }
  Held *hd = dfs_preheld(L);
  if (plain) {
    if (!dfs_setheld(hd, AT_FDCWD, p, p))
      return dfs_nomem(L);
    return 1;
  }
  char cur[PATH_MAX], dir[PATH_MAX], t[PATH_MAX], real[PATH_MAX];
  if (strlen(p) >= PATH_MAX)
    return dfs_fderr(L, ENAMETOOLONG);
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
        return dfs_fderr(L, errno);
      fd = dfs_high(fd);
      if (fd < 0 || dfs_dirpath(fd, real)) {
        int e = errno;
        if (fd >= 0)
          close(fd);
        return dfs_fderr(L, e);
      }
      if (!dfs_setheld(hd, fd, ".", real))
        return dfs_nomem(L);
      return 1;
    }
    if (q) {
      size_t dl = q == cur ? 1 : (size_t)(q - cur);
      memcpy(dir, cur, dl);
      dir[dl] = 0;
    } else
      strcpy(dir, ".");
    int fd = parent >= 0 ? dfs_dhigh(parent) : open(dir, O_PATH | O_DIRECTORY | O_CLOEXEC);
    if (fd < 0)
      return dfs_fderr(L, errno);
    fd = dfs_high(fd);
    if (fd < 0)
      return dfs_fderr(L, errno);
    if (follow) {
      ssize_t m = readlinkat(fd, base, t, sizeof t - 1);
      if (m >= 0) {
        t[m] = 0;
        close(fd);
        if (t[0] == '/')
          strcpy(cur, t);
        else {
          if (strlen(dir) + strlen(t) + 2 > PATH_MAX)
            return dfs_fderr(L, ENAMETOOLONG);
          strcpy(real, dir);
          strcat(real, "/");
          strcat(real, t);
          strcpy(cur, real);
        }
        continue;
      }
    }
    errno = 0;
    if (dfs_dirpath(fd, real) || strlen(real) + strlen(base) + 2 > PATH_MAX) {
      int e = errno ? errno : ENAMETOOLONG;
      close(fd);
      return dfs_fderr(L, e);
    }
    if (strcmp(real, "/"))
      strcat(real, "/");
    strcat(real, base);
    // the entry itself, not followed: a link that appeared since readlinkat is followed again (follow), else held
    int ref = openat(fd, base, O_PATH | O_NOFOLLOW | O_CLOEXEC);
    struct stat rs;
    if (ref >= 0) {
      ref = dfs_high(ref);
      if (ref < 0 || fstat(ref, &rs)) {
        int e = errno;
        if (ref >= 0)
          close(ref);
        close(fd);
        return dfs_fderr(L, e);
      }
      if (follow && S_ISLNK(rs.st_mode)) {
        close(ref);
        close(fd);
        continue;
      }
    }
    if (ref >= 0)
      hd->ref = ref;
    Held *h = dfs_setheld(hd, fd, base, real);
    if (!h)
      return dfs_nomem(L);
    if (ref >= 0) {
      h->dev = rs.st_dev;
      h->ino = rs.st_ino;
      h->mode = rs.st_mode;
    }
    return 1;
  }
  return dfs_fderr(L, ELOOP);
}
// the name still leads to the held entry (0), else -1 with errno ESTALE: it was replaced after the policy was asked
int dfs_same(const Held *h) {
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
// the facts of a file: type (f d l p c b s), size, mode, uid, gid, ino, dev, nlink, mtime (s), mtime_ns
int dfs_pst2(lua_State *L, const struct stat *s) {
  lua_createtable(L, 0, 13);
  lua_pushstring(L, dfs_tname(s->st_mode));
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
static int l_fstat2(lua_State *L) {
  struct stat s;
  if (fstat(vp_ckfd(L, 1), &s))
    return dfs_fderr(L, errno);
  return dfs_pst2(L, &s);
}
int dfs_hok(lua_State *L, int r) {
  if (r)
    return dfs_fderr(L, errno);
  lua_pushboolean(L, 1);
  return 1;
}
int dfs_pushbuf(lua_State *L) {
  lua_pushlstring(L, lua_touserdata(L, 1), (size_t)lua_tointeger(L, 2));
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
  lua_pushcfunction(L, dfs_pushbuf);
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
  Held *a = dfs_ckheld(L, 1), *b = dfs_ckheld(L, 2);
  int nr = lua_toboolean(L, 3);
  if (dfs_same(a))
    return dfs_fderr(L, errno);
#ifdef SYS_renameat2
  if (nr)
    return dfs_hok(L, (int)syscall(SYS_renameat2, a->fd, a->name, b->fd, b->name, 1u));
#else
  if (nr) {
    errno = EINVAL;
    return dfs_hok(L, -1);
  }
#endif
  return dfs_hok(L, renameat(a->fd, a->name, b->fd, b->name));
}
static int l_linkh(lua_State *L) {
  Held *a = dfs_ckheld(L, 1), *b = dfs_ckheld(L, 2);
  if (dfs_same(a))
    return dfs_fderr(L, errno);
  return dfs_hok(L, linkat(a->fd, a->name, b->fd, b->name, 0));
}
// dfs.readall(fd, max) -> text | nil, msg, errno ; more than max bytes: nil, "tooLarge"
static int l_readall(lua_State *L) {
  int fd = vp_ckfd(L, 1);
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
      return dfs_fderr(L, errno);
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
  int fd = vp_ckfd(L, 1);
  size_t n = (size_t)luaL_checkinteger(L, 2);
  luaL_Buffer b;
  char *p = luaL_buffinitsize(L, &b, n);
  ssize_t k = mio_read(fd, p, n);
  if (k < 0)
    return dfs_fderr(L, errno);
  luaL_pushresultsize(&b, (size_t)k);
  return 1;
}
// dfs.write(fd, text) -> true | nil, msg, errno, bytes written before the failure (all of it)
static int l_writeall(lua_State *L) {
  int fd = vp_ckfd(L, 1);
  size_t n;
  const char *s = luaL_checklstring(L, 2, &n);
  while (n) {
    ssize_t k = mio_write(fd, s, n);
    if (k < 0)
      return dfs_fderr(L, errno);
    s += k;
    n -= (size_t)k;
  }
  lua_pushboolean(L, 1);
  return 1;
}
// dfs.copy(in, out, max) -> bytes | nil, msg, errno ; past max: nil, "tooLarge" ; copy_file_range, else read and write
static int l_copy(lua_State *L) {
  int in = vp_ckfd(L, 1), out = vp_ckfd(L, 2);
  lua_Integer max = luaL_optinteger(L, 3, LUA_MAXINTEGER);
  long long tot = 0;
  int cfr = 1;
  char *buf = NULL;
  for (;;) {
    if (vp_pending_sig()) {
      free(buf);
      return dfs_fderr(L, EINTR);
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
          return dfs_fderr(L, e);
        }
      }
    }
    if (!cfr) {
      if (!buf && !(buf = malloc(1 << 17)))
        return dfs_fderr(L, ENOMEM);
      k = mio_read(in, buf, chunk < (1 << 17) ? chunk : 1 << 17);
      if (k < 0) {
        int e = errno;
        free(buf);
        return dfs_fderr(L, e);
      }
      for (ssize_t o = 0; o < k;) {
        ssize_t w = mio_write(out, buf + o, (size_t)(k - o));
        if (w < 0) {
          int e = errno;
          free(buf);
          return dfs_fderr(L, e);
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
  int fd = vp_ckfd(L, 1);
  if (fsync(fd) && errno != EINVAL && errno != EROFS)
    return dfs_fderr(L, errno);
  lua_pushboolean(L, 1);
  return 1;
}
static int l_fdatasync(lua_State *L) {
  int fd = vp_ckfd(L, 1);
  if (fdatasync(fd) && errno != EINVAL && errno != EROFS)
    return dfs_fderr(L, errno);
  lua_pushboolean(L, 1);
  return 1;
}
// dfs.borrow(n) -> fd, identity | nil, msg, errno : the script's descriptor n (0 to 511, open), as a copy of our own
// (it cannot be closed or replaced under us while it is written), and what it is, for the policy
static int l_borrow(lua_State *L) {
  lua_Integer n = luaL_checkinteger(L, 1);
  if (n < 0 || n >= FDLOW)
    return dfs_fderr(L, EBADF);
  int fd = dfs_dhigh(vp_ckfd(L, 1));
  if (fd < 0)
    return dfs_fderr(L, errno);
  char b[PATH_MAX];
  if (dfs_dirpath(fd, b)) {
    int e = errno;
    close(fd);
    return dfs_fderr(L, e);
  }
  lua_pushinteger(L, fd);
  lua_pushstring(L, b);
  return 2;
}
static int l_fchmod(lua_State *L) {
  return dfs_hok(L, fchmod(vp_ckfd(L, 1), (mode_t)luaL_checkinteger(L, 2)));
}
// zstd's per-file output keeps the source identity and precise mtime, without set-id bits.
static int l_zstdmeta(lua_State *L) {
  int out = vp_ckfd(L, 1), in = vp_ckfd(L, 2);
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
  int fd = vp_ckfd(L, 1);
  return dfs_hok(L, close(fd));
}
static int l_blocking(lua_State *L) {
  int fd = vp_ckfd(L, 1);
  int f = fcntl(fd, F_GETFL);
  return dfs_hok(L, f < 0 ? -1 : fcntl(fd, F_SETFL, f & ~O_NONBLOCK));
}
// An SELinux label that could not be set (errno e) is no loss where it is the system's: on a file system mounted with
// context= every file has the mount's label, listed but not settable (EOPNOTSUPP: every container's root on an SELinux
// host), or the new file has the same label already. Every other attribute, and another label, stays an error
static int label_is_systems(int t, const char *nm, const char *val, size_t vl, int e) {
  if (strcmp(nm, "security.selinux"))
    return 0;
  if (e == EOPNOTSUPP || e == ENOTSUP)
    return 1;
  char have[4096];
  ssize_t n = fgetxattr(t, nm, have, sizeof have);
  return n >= 0 && (size_t)n == vl && !memcmp(have, val, vl);
}
// dfs.keepid(tmp, old) -> true | nil, what, errno : the replaced file's owner and group, its extended attributes (ACLs,
// the SELinux label, capabilities: after fchown, which clears capabilities), then its mode last (set-id bits too)
static int l_keepid(lua_State *L) {
  int t = vp_ckfd(L, 1), o = vp_ckfd(L, 2);
  struct stat so, st;
  if (fstat(o, &so) || fstat(t, &st))
    return dfs_fderr(L, errno);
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
      return dfs_fderr(L, ENOMEM);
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
        e = errno;
        if (label_is_systems(t, nm, val, (size_t)vl, e)) {
          e = 0;
          continue;
        }
        bad = nm;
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
      return dfs_fderr(L, ENOMEM);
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
    return dfs_fderr(L, errno);
  lua_pushboolean(L, 1);
  return 1;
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
                               {"zstdmeta", l_zstdmeta}, {"sysconf", l_sysconf},     {"username", l_username},
                               {"groupname", l_groupname}, {"link", l_link},         {"mknod", l_mknod},
                               {"chown", l_chown},       {0, 0}};
  dfs_heldopen(L);
  luaL_newlib(L, F);
  return 1;
}
