// mod_fs_held.c - Lua module "dfs" (core/mod_fs.c): the methods of a held path, h:open, h:list, h:rmtree and the
// rest; dfs.hold makes the hold. Every step acts on the held directory descriptor, so the name is never looked up
// again (core/mod_fs.c, "the File API"). SPDX-License-Identifier: MIT
// Written for dialectsh from the system calls' manuals.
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
#include "mod_fs.h"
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
static void refpath(const Held *h, char *b) {
  snprintf(b, 64, "/proc/thread-self/fd/%d", h->ref);
}
static int h_info(lua_State *L) {
  Held *h = dfs_ckheld(L, 1);
  lua_pushstring(L, h->real);
  lua_pushstring(L, h->name);
  lua_pushboolean(L, h->fd == AT_FDCWD);
  return 3;
}
static int h_stat(lua_State *L) {
  Held *h = dfs_ckheld(L, 1);
  struct stat s;
  int nf = lua_toboolean(L, 2);
  if (h->ref >= 0 && (nf || !S_ISLNK(h->mode))) {
    if (fstat(h->ref, &s))
      return dfs_fderr(L, errno);
    return dfs_pst2(L, &s);
  }
  if (fstatat(h->fd, h->name, &s, nf ? AT_SYMLINK_NOFOLLOW : 0))
    return dfs_fderr(L, errno);
  return dfs_pst2(L, &s);
}
static int h_access(lua_State *L) {
  Held *h = dfs_ckheld(L, 1);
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
  Held *h = dfs_ckheld(L, 1);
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
      return dfs_fderr(L, EEXIST);
    if (S_ISLNK(h->mode))
      return dfs_fderr(L, ELOOP);
    refpath(h, p);
    fd = open(p, fl & ~(O_CREAT | O_EXCL | O_NOFOLLOW));
  } else
    fd = openat(h->fd, h->name, h->fd == AT_FDCWD ? fl : fl | O_NOFOLLOW, (mode_t)luaL_optinteger(L, 3, 0666));
  fd = vp_ownobj(fd); // a runtime-owned object (the strand count page): never a script's (core/vp.c)
  if (fd < 0)
    return dfs_fderr(L, errno);
  fd = dfs_high(fd);
  if (fd < 0)
    return dfs_fderr(L, errno);
  lua_pushinteger(L, fd);
  return 1;
}
static int h_unlink(lua_State *L) {
  Held *h = dfs_ckheld(L, 1);
  if (dfs_same(h))
    return dfs_fderr(L, errno);
  if (unlinkat(h->fd, h->name, lua_toboolean(L, 2) ? AT_REMOVEDIR : 0))
    return dfs_fderr(L, errno);
  // the hold is of a free name now: h:open("wx") and h:symlink make a new entry there
  if (h->ref >= 0)
    close(h->ref);
  h->ref = -1;
  h->mode = 0;
  return dfs_hok(L, 0);
}
// h:renew() is h:unlink() for an entry about to be made again with h:open("wx"): under a policy the guard asks about the
// new file as well before the old one goes
// h:claim() -> true: the name may be changed. Under a policy lib/rt/cmdguard.lua's holds answer it by asking
static int h_claim(lua_State *L) {
  dfs_ckheld(L, 1);
  lua_pushboolean(L, 1);
  return 1;
}
static int h_same(lua_State *L) {
  Held *h = dfs_ckheld(L, 1);
  if (h->ref < 0)
    return dfs_fderr(L, ESTALE);
  return dfs_hok(L, dfs_same(h));
}
// mkdir(mode, true) keeps the new directory for traversal or scoped removal.
static int h_mkdir(lua_State *L) {
  Held *h = dfs_ckheld(L, 1);
  if (mkdirat(h->fd, h->name, (mode_t)luaL_optinteger(L, 2, 0777)))
    return dfs_fderr(L, errno);
  if (lua_toboolean(L, 3)) {
    int fd = dfs_high(openat(h->fd, h->name, O_PATH | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC));
    struct stat s;
    if (fd < 0)
      return dfs_fderr(L, errno);
    if (fstat(fd, &s)) {
      int e = errno;
      close(fd);
      return dfs_fderr(L, e);
    }
    if (h->ref >= 0)
      close(h->ref);
    h->ref = fd;
    h->dev = s.st_dev;
    h->ino = s.st_ino;
    h->mode = s.st_mode;
  }
  return dfs_hok(L, 0);
}
static int h_chmod(lua_State *L) {
  Held *h = dfs_ckheld(L, 1);
  mode_t m = (mode_t)luaL_checkinteger(L, 2);
  char p[64];
  if (h->ref >= 0) {
    if (S_ISLNK(h->mode))
      return dfs_fderr(L, ELOOP);
    refpath(h, p);
    return dfs_hok(L, chmod(p, m));
  }
  return dfs_hok(L, fchmodat(h->fd, h->name, m, 0));
}
// left out by h:copyxattr as python's shutil leaves it out: the file system or the user cannot have this attribute
static int xattr_not_here(int e) {
  return e == ENOTSUP || e == EOPNOTSUPP || e == ENODATA || e == EINVAL || e == EPERM || e == EACCES;
}
// the value of an extended attribute, or the list of the names (name NULL), of the file at path, as a userdata on the
// stack (nil when it fails). One that grows while it is read is read again. -> its length, or -1 (errno)
static ssize_t readxattr(lua_State *L, const char *path, const char *name, char **value) {
  ssize_t n = -1;
  lua_pushnil(L);
  for (int i = 0; i < 10; i++) {
    n = name ? getxattr(path, name, NULL, 0) : listxattr(path, NULL, 0);
    if (n < 0)
      break;
    size_t room = (size_t)n + 1;
    lua_pop(L, 1);
    // (Lua's memory, which an error in between cannot leak)
    *value = lua_newuserdatauv(L, room, 0);
    n = name ? getxattr(path, name, *value, room) : listxattr(path, *value, room);
    if (n >= 0 || errno != ERANGE)
      break;
  }
  return n;
}
// a path for what a hold leads to, in b or the hold's own; NULL (errno): nothing, or a link that was not followed
static const char *heldpath(const Held *h, char *b) {
  if (h->ref < 0 && h->fd == AT_FDCWD)
    return h->name;
  errno = h->ref < 0 ? ENOENT : ELOOP;
  if (h->ref < 0 || S_ISLNK(h->mode))
    return NULL;
  refpath(h, b);
  return b;
}
// the extended attribute name goes from the file at from to the one at to -> 0 or errno
static int copyone(lua_State *L, const char *from, const char *to, const char *name) {
  char *value;
  ssize_t size = readxattr(L, from, name, &value);
  int e = size < 0 || setxattr(to, name, value, (size_t)size, 0) ? errno : 0;
  lua_pop(L, 1);
  return e;
}
// h:copyxattr(from, mode, refused) -> true, lost | nil, message, errno: the extended attributes of the held from (its
// ACL and SELinux label are among them) go to this entry, which is to have mode next. What cannot be set there is left
// out; refused: nothing is read, as a policy keeps from from being read. lost: an ACL was left out, and the group bits
// of mode are its mask. Until then the entry has no right that mode does not give it, so an error leaves it private
static int h_copyxattr(lua_State *L) {
  char pf[64], pt[64];
  const char *to = heldpath(dfs_ckheld(L, 1), pt), *from = to ? heldpath(dfs_ckheld(L, 2), pf) : NULL;
  mode_t mode = (mode_t)luaL_checkinteger(L, 3);
  int refused = lua_toboolean(L, 4);
  struct stat st;
  if (!from || stat(to, &st))
    return dfs_fderr(L, errno);
  static const char ACL[] = "system.posix_acl_access";
  // (an ACL that cannot be read is there all the same)
  int lost = getxattr(from, ACL, NULL, 0) >= 0 || (errno != ENODATA && errno != ENOTSUP && errno != EOPNOTSUPP);
  mode_t less = (st.st_mode & mode & (lost ? 07707 : 07777)) | 0600;
  // (one that cannot be made is no error: vfat takes few modes)
  if (less != (st.st_mode & 07777) && chmod(to, less))
    errno = 0;
  if (refused) {
    lua_pushboolean(L, 1);
    lua_pushboolean(L, lost);
    return 2;
  }
  char *names;
  ssize_t n = readxattr(L, from, NULL, &names);
  if (n < 0 && !xattr_not_here(errno))
    return dfs_fderr(L, errno);
  for (ssize_t i = 0; i < n; i += (ssize_t)strlen(names + i) + 1) {
    int e = strcmp(names + i, ACL) ? copyone(L, from, to, names + i) : 0;
    if (e && !xattr_not_here(e))
      return dfs_fderr(L, e);
  }
  // (last: the owner's own entry may not give the right to write, which user.* attributes take)
  int e = lost ? copyone(L, from, to, ACL) : 0;
  if (e && !xattr_not_here(e))
    return dfs_fderr(L, e);
  lost = e != 0;
  lua_pushboolean(L, 1);
  lua_pushboolean(L, lost);
  return 2;
}
// h:chown(uid, gid): -1 keeps an id; the entry itself, so a link that was not followed is changed, not its target
static int h_chown(lua_State *L) {
  Held *h = dfs_ckheld(L, 1);
  uid_t u = (uid_t)luaL_checkinteger(L, 2);
  gid_t g = (gid_t)luaL_checkinteger(L, 3);
  if (h->ref >= 0)
    return dfs_hok(L, fchownat(h->ref, "", u, g, AT_EMPTY_PATH));
  return dfs_hok(L, fchownat(h->fd, h->name, u, g, AT_SYMLINK_NOFOLLOW));
}
static int h_utime(lua_State *L) {
  Held *h = dfs_ckheld(L, 1);
  struct timespec ts[2];
  // (the time of the last access stays, or is what the 4th and 5th argument say; true: now)
  int now = lua_isboolean(L, 4);
  ts[0].tv_sec = now ? 0 : (time_t)luaL_optinteger(L, 4, 0);
  ts[0].tv_nsec = now ? UTIME_NOW : lua_isnoneornil(L, 4) ? UTIME_OMIT : (long)luaL_optinteger(L, 5, 0);
  if (lua_isnoneornil(L, 2)) {
    ts[1].tv_sec = 0;
    ts[1].tv_nsec = UTIME_NOW;
  } else {
    ts[1].tv_sec = (time_t)luaL_checkinteger(L, 2);
    ts[1].tv_nsec = (long)luaL_optinteger(L, 3, 0);
  }
  if (h->ref >= 0) {
    char p[64];
    // (a held link itself, when the 6th argument says so: by its name, as a descriptor of a link has no times to set)
    if (S_ISLNK(h->mode) && lua_toboolean(L, 6))
      return dfs_hok(L, dfs_same(h) ? -1 : utimensat(h->fd, h->name, ts, AT_SYMLINK_NOFOLLOW));
    if (S_ISLNK(h->mode))
      return dfs_fderr(L, ELOOP);
    refpath(h, p);
    return dfs_hok(L, utimensat(AT_FDCWD, p, ts, 0));
  }
  // (a path that was not resolved follows a link, unless the 6th argument says no)
  int follow = h->fd == AT_FDCWD && !lua_toboolean(L, 6);
  return dfs_hok(L, utimensat(h->fd, h->name, ts, follow ? 0 : AT_SYMLINK_NOFOLLOW));
}
static int h_symlink(lua_State *L) {
  Held *h = dfs_ckheld(L, 1);
  return dfs_hok(L, symlinkat(dfs_ckpath(L, 2), h->fd, h->name));
}
static int h_readlink(lua_State *L) {
  Held *h = dfs_ckheld(L, 1);
  char b[PATH_MAX];
  ssize_t n = h->ref >= 0 ? readlinkat(h->ref, "", b, sizeof b) : readlinkat(h->fd, h->name, b, sizeof b);
  if (n < 0)
    return dfs_fderr(L, errno);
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
  fd = dfs_high(fd);
  if (fd < 0)
    return dfs_fderr(L, errno);
  if (dfs_dirpath(fd, real))
    snprintf(real, sizeof real, "?");
  if (!dfs_setheld(hd, fd, ".", real))
    return dfs_nomem(L);
  return 1;
}
// h:dir(held_only) -> the held directory. Only the default form may open a name without a held directory.
static int h_dir(lua_State *L) {
  int held_only = lua_toboolean(L, 2);
  Held *h = dfs_ckheld(L, 1), *hd = dfs_preheld(L);
  int fd;
  if (h->fd != AT_FDCWD && !strcmp(h->name, "."))
    fd = fcntl(h->fd, F_DUPFD_CLOEXEC, 3);
  else if (h->ref >= 0 && S_ISDIR(h->mode))
    fd = fcntl(h->ref, F_DUPFD_CLOEXEC, 3);
  else if (held_only || (h->ref >= 0 && !S_ISLNK(h->mode)))
    return dfs_fderr(L, ENOTDIR);
  else
    fd = openat(h->fd, h->name, O_PATH | O_DIRECTORY | O_CLOEXEC);
  if (fd < 0)
    return dfs_fderr(L, errno);
  return heldir(L, hd, fd);
}
// h:sub(name [, dev, ino]) -> the held directory name below h, never through a link (O_NOFOLLOW); with dev and ino
// it must be that directory (ESTALE otherwise: it was replaced since it was listed). ".." is the parent
static int h_sub(lua_State *L) {
  Held *h = dfs_ckheld(L, 1);
  const char *n = dfs_ckpath(L, 2);
  int id = !lua_isnoneornil(L, 3);
  dev_t dv = id ? (dev_t)luaL_checkinteger(L, 3) : 0;
  ino_t in = id ? (ino_t)luaL_checkinteger(L, 4) : 0;
  Held *hd = dfs_preheld(L);
  int d = hdir(h);
  if (d < 0)
    return dfs_fderr(L, errno);
  int fd = openat(d, n, O_PATH | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
  if (fd < 0)
    return dfs_fderr(L, errno);
  if (id) {
    struct stat s;
    if (fstat(fd, &s)) {
      int e = errno;
      close(fd);
      return dfs_fderr(L, e);
    }
    if (s.st_dev != dv || s.st_ino != in) {
      close(fd);
      return dfs_fderr(L, ESTALE);
    }
  }
  return heldir(L, hd, fd);
}
// h:statat(name) -> the facts of the entry name (pst2), the link itself when it is one
static int h_statat(lua_State *L) {
  Held *h = dfs_ckheld(L, 1);
  const char *n = dfs_ckpath(L, 2);
  struct stat s;
  int d = hdir(h);
  if (d < 0)
    return dfs_fderr(L, errno);
  if (fstatat(d, n, &s, AT_SYMLINK_NOFOLLOW))
    return dfs_fderr(L, errno);
  return dfs_pst2(L, &s);
}
// h:readlinkat(name) -> the target of the link name
static int h_readlinkat(lua_State *L) {
  Held *h = dfs_ckheld(L, 1);
  const char *n = dfs_ckpath(L, 2);
  char b[PATH_MAX];
  int d = hdir(h);
  if (d < 0)
    return dfs_fderr(L, errno);
  ssize_t k = readlinkat(d, n, b, sizeof b);
  if (k < 0)
    return dfs_fderr(L, errno);
  lua_pushlstring(L, b, (size_t)k);
  return 1;
}
// h:readat(name, max) -> the first max bytes of the file name below h (a small file: /proc) | nil, msg, errno
static int h_readat(lua_State *L) {
  Held *h = dfs_ckheld(L, 1);
  const char *n = dfs_ckpath(L, 2);
  lua_Integer max = luaL_checkinteger(L, 3), total = 0;
  int d = hdir(h);
  if (d < 0)
    return dfs_fderr(L, errno);
  // the read is into a C buffer while the file is open (Lua may not raise then): on the stack, then on the heap
  char sb[4096], *buf = sb;
  size_t cap = sizeof sb;
  int fd = openat(d, n, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NOCTTY);
  if (fd < 0)
    return dfs_fderr(L, errno);
  while (total < max) {
    if ((size_t)total == cap) {
      size_t nc = cap * 2 < (size_t)max ? cap * 2 : (size_t)max;
      char *nb = buf == sb ? malloc(nc) : realloc(buf, nc);
      if (!nb) {
        close(fd);
        if (buf != sb)
          free(buf);
        return dfs_fderr(L, ENOMEM);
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
      return dfs_fderr(L, e);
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
  lua_pushcfunction(L, dfs_pushbuf);
  lua_pushlightuserdata(L, buf);
  lua_pushinteger(L, total);
  int r = lua_pcall(L, 2, 1, 0);
  free(buf);
  if (r != LUA_OK)
    return lua_error(L);
  return 1;
}
// h:sibling(name) -> a held name in the same directory
static int h_sibling(lua_State *L) {
  Held *h = dfs_ckheld(L, 1);
  const char *n = dfs_ckpath(L, 2);
  Held *hd = dfs_preheld(L);
  int fd = h->fd == AT_FDCWD ? AT_FDCWD : dfs_dhigh(h->fd);
  if (fd == -1)
    return dfs_fderr(L, errno);
  if (!dfs_setheld(hd, fd, n, n))
    return dfs_nomem(L);
  return 1;
}
// h:temp(mode) -> fd, file, dir : a new file in a new private directory ".dsh.XXXXXXXX" (0700) beside the held name.
// Only we can change what is in it, so what is renamed from it is what we wrote, even when others may rename entries
// in the target's directory. file is held below dir's descriptor; dir is held (with its identity) to remove it.
// Fixed length: a long target name never makes it too long
static int h_temp(lua_State *L) {
  Held *h = dfs_ckheld(L, 1);
  mode_t m = (mode_t)luaL_optinteger(L, 2, 0600);
  static const char A[] = "abcdefghijklmnopqrstuvwxyz0123456789";
  if (h->fd == AT_FDCWD)
    return dfs_fderr(L, EINVAL);
  Held *hf = dfs_preheld(L), *hd2 = dfs_preheld(L);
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
      return dfs_fderr(L, errno);
    }
    struct stat ds;
    int dfd = openat(h->fd, n, O_PATH | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC), e;
    if (dfd < 0 || (dfd = dfs_high(dfd)) < 0 || fstat(dfd, &ds)) {
      e = errno;
      if (dfd >= 0)
        close(dfd);
      unlinkat(h->fd, n, AT_REMOVEDIR);
      return dfs_fderr(L, e);
    }
    int fd = openat(dfd, "f", O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, m);
    if (fd >= 0)
      fd = dfs_high(fd);
    int pfd = fd < 0 ? -1 : dfs_dhigh(h->fd), dfd2 = pfd < 0 ? -1 : dfs_dhigh(dfd);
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
      return dfs_fderr(L, e);
    }
    hd2->ref = dfd2;
    char fp[24];
    snprintf(fp, sizeof fp, "%s/f", n);
    if (!dfs_setheld(hf, dfd, "f", "f")) {
      close(fd);
      close(pfd);
      close(dfd2);
      hd2->ref = -1;
      unlinkat(h->fd, fp, 0);
      unlinkat(h->fd, n, AT_REMOVEDIR);
      return dfs_nomem(L);
    }
    Held *d = dfs_setheld(hd2, pfd, n, n);
    if (!d) {
      close(fd);
      unlinkat(h->fd, fp, 0);
      unlinkat(h->fd, n, AT_REMOVEDIR);
      return dfs_nomem(L);
    }
    lua_pushinteger(L, fd);
    lua_insert(L, -3);
    d->dev = ds.st_dev;
    d->ino = ds.st_ino;
    d->mode = ds.st_mode;
    return 3;
  }
  return dfs_fderr(L, EEXIST);
}
static int bycmp(const void *a, const void *b) {
  const char *x = *(char *const *)a, *y = *(char *const *)b;
  return strcmp(x, y);
}
// h:list() -> sorted names (byte order) with their types: { {name, type}, … } ; type f d l p c b s, "?" when unknown
static int h_list(lua_State *L) {
  Held *h = dfs_ckheld(L, 1);
  Dguard *g = dfs_dguard(L, "dfs.dirguard");
  int fd = h->ref >= 0 ? openat(h->ref, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
                       : openat(h->fd, h->name, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  if (fd < 0)
    return dfs_fderr(L, errno);
  DIR *d = fdopendir(fd);
  if (!d) {
    int e = errno;
    close(fd);
    return dfs_fderr(L, e);
  }
  size_t n = 0, cap = 64;
  char **v = malloc(cap * sizeof *v);
  if (!v) {
    closedir(d);
    return dfs_fderr(L, ENOMEM);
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
      t = !fstatat(dirfd(d), e->d_name, &s, AT_SYMLINK_NOFOLLOW) ? *dfs_tname(s.st_mode) : '?';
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
    return dfs_fderr(L, en);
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
// rmtree's walk (depth 1000 at most, ELOOP past it, as spec/16 says) needs no recursion and keeps at most RM_FDKEEP
// directory descriptors open: a directory is read whole before anything in it is removed; entering one closes the
// descriptor RM_FDKEEP levels up (never the top's), and on the way back that one is opened again with ".." from its
// child, checked against the device and inode it had, so a directory moved away during the walk ends it (ESTALE)
// and nothing outside is touched
#define RM_FDKEEP 16
typedef struct {
  char *name, *ents; // ents: the names read, each ended by a NUL
  size_t len, at;
  int fd; // -1: closed to keep within RM_FDKEEP
  dev_t dev;
  ino_t ino;
} Rmf;
typedef struct {
  Rmf *f;
  size_t n, cap;
  int top; // the descriptor the top directory is named from
  uint64_t mnt;
  long long *count;
  char *where;
} Rmw;
// where: the path from the top name to frame i's entry e (or to frame i itself), cut at PATH_MAX
static void rmwhere(Rmw *w, size_t upto, const char *e) {
  size_t o = 0;
  w->where[0] = 0;
  for (size_t i = 0; i <= upto && i < w->n && o < PATH_MAX; i++)
    o += snprintf(w->where + o, PATH_MAX - o, "%s%s", i ? "/" : "", w->f[i].name);
  if (e && o < PATH_MAX)
    snprintf(w->where + o, PATH_MAX - o, "/%s", e);
}
// open name below at as the next frame, checked for its mount (and for the top, its identity) and read whole
static int rmpush(Rmw *w, int at, const char *name, const Held *root) {
  int fd = openat(at, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC), e = 0, dd = -1;
  uint64_t m;
  struct stat rs;
  DIR *d = 0;
  if (fd < 0)
    return errno;
  if (mntof(fd, &m) || fstat(fd, &rs))
    e = errno;
  else if (m != w->mnt)
    e = EXDEV;
  else if (root && (rs.st_dev != root->dev || rs.st_ino != root->ino))
    e = ESTALE; // the root is the directory the policy was asked about
  else if ((dd = fcntl(fd, F_DUPFD_CLOEXEC, 0)) < 0 || !(d = fdopendir(dd)))
    e = errno;
  if (dd >= 0 && !d)
    close(dd);
  Rmf f = {strdup(name), 0, 0, 0, fd, rs.st_dev, rs.st_ino};
  size_t cap = 0;
  struct dirent *de;
  while (!e && (errno = 0, de = readdir(d))) {
    const char *n = de->d_name;
    size_t l = strlen(n) + 1;
    if (n[0] == '.' && (!n[1] || (n[1] == '.' && !n[2])))
      continue;
    if (f.len + l > cap) {
      char *t = realloc(f.ents, cap = 2 * cap + l + 1024);
      if (!t)
        e = ENOMEM;
      else
        f.ents = t;
    }
    if (!e) {
      memcpy(f.ents + f.len, n, l);
      f.len += l;
    }
  }
  if (!e && errno)
    e = errno;
  if (d)
    closedir(d);
  if (!e && !f.name)
    e = ENOMEM;
  if (!e && w->n == w->cap) {
    Rmf *t = realloc(w->f, (w->cap = 2 * w->cap + 16) * sizeof *t);
    if (!t)
      e = ENOMEM;
    else
      w->f = t;
  }
  if (e) {
    close(fd);
    free(f.name);
    free(f.ents);
    return e;
  }
  w->f[w->n++] = f;
  if (w->n > RM_FDKEEP + 1 && w->f[w->n - 1 - RM_FDKEEP].fd >= 0) {
    close(w->f[w->n - 1 - RM_FDKEEP].fd);
    w->f[w->n - 1 - RM_FDKEEP].fd = -1;
  }
  return 0;
}
// leave the last frame, its directory now empty: its parent opened again if need be, then the directory removed
static int rmpop(Rmw *w) {
  Rmf *f = &w->f[w->n - 1], *p = w->n > 1 ? f - 1 : 0;
  int e = 0;
  if (p && p->fd < 0) {
    struct stat st;
    p->fd = openat(f->fd, "..", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (p->fd < 0)
      e = errno;
    else if (fstat(p->fd, &st) || st.st_dev != p->dev || st.st_ino != p->ino)
      e = ESTALE;
  }
  close(f->fd);
  if (!e && unlinkat(p ? p->fd : w->top, f->name, AT_REMOVEDIR))
    e = errno;
  if (e)
    rmwhere(w, w->n - 1, 0);
  else
    (*w->count)++;
  free(f->name);
  free(f->ents);
  w->n--;
  return e;
}
static int rmstep(Rmw *w) {
  Rmf *f = &w->f[w->n - 1];
  if (f->at >= f->len)
    return rmpop(w);
  if (vp_pending_sig())
    return EINTR;
  const char *e = f->ents + f->at;
  f->at += strlen(e) + 1;
  struct stat s;
  int r = 0;
  if (fstatat(f->fd, e, &s, AT_SYMLINK_NOFOLLOW))
    r = errno;
  else if (S_ISDIR(s.st_mode))
    r = w->n > 1000 ? ELOOP : rmpush(w, f->fd, e, NULL); // the bound spec/16 gives (Table.walk has the same)
  else if (unlinkat(f->fd, e, 0))
    r = errno;
  else
    (*w->count)++;
  if (r)
    rmwhere(w, w->n - 1, e);
  return r;
}
static int rmin(int dfd, const char *name, uint64_t mnt, const Held *root, long long *count, char *where) {
  Rmw w = {0, 0, 0, dfd, mnt, count, where};
  int r = rmpush(&w, dfd, name, root);
  if (r)
    snprintf(where, PATH_MAX, "%s", name);
  while (!r && w.n)
    r = rmstep(&w);
  while (w.n) {
    Rmf *f = &w.f[--w.n];
    if (f->fd >= 0)
      close(f->fd);
    free(f->name);
    free(f->ents);
  }
  free(w.f);
  return r;
}
static int h_rmtree(lua_State *L) {
  Held *h = dfs_ckheld(L, 1);
  struct stat s;
  if (fstatat(h->fd, h->name, &s, AT_SYMLINK_NOFOLLOW))
    return dfs_fderr(L, errno);
  if (h->ref < 0 || s.st_dev != h->dev || s.st_ino != h->ino)
    return dfs_fderr(L, ESTALE);
  long long count = 0;
  char where[PATH_MAX];
  where[0] = 0;
  if (!S_ISDIR(s.st_mode)) {
    if (unlinkat(h->fd, h->name, 0))
      return dfs_fderr(L, errno);
    lua_pushinteger(L, 1);
    return 1;
  }
  uint64_t mnt = 0;
  int r;
  if (h->fd == AT_FDCWD)
    return dfs_fderr(L, EINVAL); // (a plain hold is for looking only)
  r = mntof(h->fd, &mnt) ? errno : 0;
  if (!r)
    r = rmin(h->fd, h->name, mnt, h, &count, where);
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
static int h_fsyncdir(lua_State *L) {
  Held *h = dfs_ckheld(L, 1);
  int fd = h->fd == AT_FDCWD ? open(".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
                             : openat(h->fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  if (fd < 0)
    return dfs_fderr(L, errno);
  int r = fsync(fd);
  int e = errno;
  close(fd);
  if (r && e != EINVAL && e != EROFS)
    return dfs_fderr(L, e);
  lua_pushboolean(L, 1);
  return 1;
}
void dfs_heldopen(lua_State *L) {
  static const luaL_Reg H[] = {{"info", h_info},
                               {"stat", h_stat},
                               {"access", h_access},
                               {"open", h_open},
                               {"unlink", h_unlink},
                               {"claim", h_claim},
                               {"renew", h_unlink},
                               {"mkdir", h_mkdir},
                               {"chmod", h_chmod},
                               {"chown", h_chown},
                               {"copyxattr", h_copyxattr},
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
}
