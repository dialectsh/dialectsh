// mod_gz.c - Lua module "dgz": the byte loops of gzip/gunzip/zcat/zip/unzip on zlib. SPDX-License-Identifier: MIT
// Originally written by Jan Kotek for Appubox (mod_gzipc.c); adapted for dialectsh. A reader is a
// userdata owning its buffer, a deflate call owns its z_stream; nothing is global. Blocking I/O goes through
// mio_read/mio_write (modio.h): a pending signal ends the call and raises the runtime's exit error.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <zlib.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include "lua.h"
#include "lauxlib.h"
// a path or name with a NUL byte is refused: C would stop at the NUL where Lua and the hooks saw the whole string
static const char *ckpath(lua_State *L, int i) {
  size_t n;
  const char *s = luaL_checklstring(L, i, &n);
  if (strlen(s) != n)
    luaL_error(L, "a name holds a NUL byte");
  return s;
}
#include <sys/types.h>
#include "modio.h"
#include "acct.h"
#include "vp.h"
// untrusted or under a policy, zlib's state and this file's buffers are charged to the run account (core/acct.h); a
// buffer remembers its account, so a reader collected on another thread credits the right one
static voidpf zal(voidpf a, uInt n, uInt m) {
  return acct_malloc(a, (size_t)n * m);
}
static void zfr(voidpf a, voidpf p) {
  (void)a;
  acct_free(p);
}
static void zacct(z_stream *z) {
  Acct *a = vp_acct();
  acct_hit = NULL;
  if (a) {
    z->zalloc = zal;
    z->zfree = zfr;
    z->opaque = a;
  }
}
#define malloc(n) acct_malloc(vp_acct(), (n))
#define realloc(p, n) acct_realloc((p), (n))
#define free(p) acct_free(p)
// "memory", or the account's limit when it refused
static _Thread_local char memm[320];
static const char *mwhy(void) {
  return acct_hit ? acct_msg(memm, sizeof memm, acct_hit) : "memory";
}
#define BUFSZ (128 * 1024)
#define READER "dsh.dgz.reader"
static int pe(lua_State *L, int e) {
  if (e == EINTR)
    vp_checkint(L);
  lua_pushnil(L);
  lua_pushstring(L, strerror(e));
  lua_pushinteger(L, e);
  return 3;
}
static int pok(lua_State *L, int r) {
  if (r == 0) {
    lua_pushboolean(L, 1);
    return 1;
  }
  return pe(L, errno);
}
static int wr(int fd, const void *p, size_t n) {
  const char *s = p;
  while (n) {
    ssize_t k = mio_write(fd, s, n);
    if (k < 0)
      return -1;
    s += k;
    n -= k;
  }
  return 0;
}
static const char *tname(mode_t m) {
  return S_ISREG(m)    ? "reg"
         : S_ISDIR(m)  ? "dir"
         : S_ISLNK(m)  ? "lnk"
         : S_ISCHR(m)  ? "chr"
         : S_ISBLK(m)  ? "blk"
         : S_ISFIFO(m) ? "fifo"
                       : "sock";
}
static int pst(lua_State *L, const struct stat *s) {
  lua_createtable(L, 0, 14);
#define SI(k, v)                                                                                                       \
  lua_pushinteger(L, (lua_Integer)(v));                                                                                \
  lua_setfield(L, -2, k)
  lua_pushstring(L, tname(s->st_mode));
  lua_setfield(L, -2, "type");
  SI("mode", s->st_mode & 07777);
  SI("nlink", s->st_nlink);
  SI("uid", s->st_uid);
  SI("gid", s->st_gid);
  SI("size", s->st_size);
  SI("ino", s->st_ino);
  SI("dev", s->st_dev);
  SI("atime", s->st_atim.tv_sec);
  SI("atime_ns", s->st_atim.tv_nsec);
  SI("mtime", s->st_mtim.tv_sec);
  SI("mtime_ns", s->st_mtim.tv_nsec);
  return 1;
}
static int l_fstat(lua_State *L) {
  struct stat s;
  if (fstat((int)luaL_checkinteger(L, 1), &s))
    return pe(L, errno);
  return pst(L, &s);
}
static int l_lstat(lua_State *L) {
  struct stat s;
  if (lstat(ckpath(L, 1), &s))
    return pe(L, errno);
  return pst(L, &s);
}
int vp_sopen(const char *, int, int); // open record when a policy is set
static int l_open(lua_State *L) {
  int fd = vp_sopen(ckpath(L, 1), O_RDONLY | O_NOCTTY | O_CLOEXEC | (lua_toboolean(L, 2) ? O_NOFOLLOW : 0), 0);
  struct stat s;
  if (fd < 0)
    return pe(L, errno);
  if (fstat(fd, &s)) {
    int e = errno;
    close(fd);
    return pe(L, e);
  }
  lua_pushinteger(L, fd);
  pst(L, &s);
  return 2;
}
static int l_create(lua_State *L) {
  int fd = vp_sopen(ckpath(L, 1), O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
  if (fd < 0)
    return pe(L, errno);
  lua_pushinteger(L, fd);
  return 1;
}
static int l_create_temp(lua_State *L) {
  const char *f = ckpath(L, 1);
  const char *sl = strrchr(f, '/');
  char t[PATH_MAX];
  int dl = sl ? (int)(sl - f) + 1 : 0;
  for (int i = 0; i < 100; i++) {
    snprintf(t, sizeof t, "%.*s.%s.%d.%ld.tmp", dl, f, sl ? sl + 1 : f, i, (long)time(NULL) ^ (long)(intptr_t)&t);
    int fd = vp_sopen(t, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd >= 0) {
      lua_pushinteger(L, fd);
      lua_pushstring(L, t);
      return 2;
    }
    if (errno != EEXIST)
      return pe(L, errno);
  }
  return pe(L, EEXIST);
}
// what is at the name removed or renamed over: a policy is asked first as a write of that name (core/vp.c)
static int l_rename(lua_State *L) {
  const char *a = ckpath(L, 1), *b = ckpath(L, 2);
  if (vp_saskreplace(b))
    return pe(L, errno);
  return pok(L, rename(a, b));
}
static int l_unlink(lua_State *L) {
  const char *p = ckpath(L, 1);
  if (vp_saskreplace(p))
    return pe(L, errno);
  return pok(L, unlink(p));
}
static int l_fsync(lua_State *L) {
  int fd = (int)luaL_checkinteger(L, 1);
  struct stat s;
  if (!fstat(fd, &s) && !S_ISREG(s.st_mode)) {
    lua_pushboolean(L, 1);
    return 1;
  }
  return pok(L, fsync(fd) && errno != EINVAL && errno != EROFS ? -1 : 0);
}
static int l_close(lua_State *L) {
  return pok(L, close((int)luaL_checkinteger(L, 1)));
}
static int l_fsyncdir(lua_State *L) {
  int fd = open(ckpath(L, 1), O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  if (fd < 0) {
    lua_pushboolean(L, 1);
    return 1;
  }
  fsync(fd);
  close(fd);
  lua_pushboolean(L, 1);
  return 1;
}
static int l_isatty(lua_State *L) {
  lua_pushboolean(L, isatty((int)luaL_checkinteger(L, 1)));
  return 1;
}
static int l_fg(lua_State *L) {
  lua_pushboolean(L, 1);
  return 1;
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
static int l_readdir(lua_State *L) {
  const char *p = ckpath(L, 1);
  Dguard *g = dguard(L, "dgz.dirguard");
  DIR *d = opendir(p);
  if (!d)
    return pe(L, errno);
  g->d = d;
  lua_newtable(L);
  int k = 0;
  struct dirent *e;
  while ((e = readdir(d))) {
    if (e->d_name[0] == '.' && (!e->d_name[1] || (e->d_name[1] == '.' && !e->d_name[2])))
      continue;
    lua_pushstring(L, e->d_name);
    lua_rawseti(L, -2, ++k);
  }
  closedir(d);
  g->d = 0;
  return 1;
}
static int l_crc32(lua_State *L) {
  size_t n;
  const char *s = luaL_checklstring(L, 1, &n);
  uLong c = (uLong)luaL_optinteger(L, 2, 0);
  lua_pushinteger(L, crc32(c, (const Bytef *)s, n));
  return 1;
}
static int l_ver(lua_State *L) {
  lua_pushstring(L, zlibVersion());
  return 1;
}
static int l_write(lua_State *L) {
  size_t n;
  int fd = (int)luaL_checkinteger(L, 1);
  const char *s = luaL_checklstring(L, 2, &n);
  return pok(L, wr(fd, s, n));
}
// Descriptor-relative integration API for the gzip front end in lib/clitools.
// The Lua adapter owns directory fds and output guards per invocation; no process-global context.
static const char *leaf(const char *p) {
  const char *q = strrchr(p, '/');
  return q ? q + 1 : p;
}
static int l_opendirfd(lua_State *L) {
  int fd = vp_sopen(ckpath(L, 1), O_RDONLY | O_DIRECTORY | O_CLOEXEC, 0);
  if (fd < 0)
    return pe(L, errno);
  lua_pushinteger(L, fd);
  return 1;
}
static int l_lstatat(lua_State *L) {
  struct stat st;
  if (fstatat(luaL_checkinteger(L, 1), leaf(ckpath(L, 2)), &st, AT_SYMLINK_NOFOLLOW))
    return pe(L, errno);
  return pst(L, &st);
}
static int l_createat(lua_State *L) {
  int dir = luaL_checkinteger(L, 1);
  const char *path = ckpath(L, 2);
  if (vp_saskcreate(path))
    return pe(L, errno);
  int fd = openat(dir, leaf(path), O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
  if (fd < 0)
    return pe(L, errno);
  lua_pushinteger(L, fd);
  return 1;
}
static int l_tempat(lua_State *L) {
  int dir = luaL_checkinteger(L, 1);
  const char *path = ckpath(L, 2);
  char name[NAME_MAX + 1];
  if (vp_saskreplace(path))
    return pe(L, errno);
  for (int i = 0; i < 100; ++i) {
    snprintf(name, sizeof name, ".dsh-gzip-%lx-%d", (unsigned long)(uintptr_t)&name ^ (unsigned long)time(NULL), i);
    int fd = openat(dir, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd >= 0) {
      lua_pushinteger(L, fd);
      lua_pushstring(L, name);
      return 2;
    }
    if (errno != EEXIST)
      return pe(L, errno);
  }
  return pe(L, EEXIST);
}
static int l_renameat(lua_State *L) {
  int dir = luaL_checkinteger(L, 1);
  const char *a = ckpath(L, 2), *b = ckpath(L, 3);
  if (vp_saskreplace(b))
    return pe(L, errno);
  return pok(L, renameat(dir, leaf(a), dir, leaf(b)));
}
static int l_unlinkat_same(lua_State *L) {
  int dir = luaL_checkinteger(L, 1);
  const char *name = ckpath(L, 2);
  struct stat st;
  if (fstatat(dir, leaf(name), &st, lua_toboolean(L, 5) ? AT_SYMLINK_NOFOLLOW : 0))
    return pe(L, errno);
  if (st.st_dev != (dev_t)luaL_checkinteger(L, 3) || st.st_ino != (ino_t)luaL_checkinteger(L, 4)) {
    lua_pushnil(L);
    lua_pushliteral(L, "changed");
    return 2;
  }
  if (!lua_isnoneornil(L, 6) && vp_saskreplace(ckpath(L, 6)))
    return pe(L, errno);
  return pok(L, unlinkat(dir, leaf(name), 0));
}
static int l_fsyncdirfd(lua_State *L) {
  int r = fsync(luaL_checkinteger(L, 1));
  return pok(L, r && errno != EINVAL ? -1 : 0);
}
// copystat(fd, st, mtime, mtime_ns) -> utimens_err|false, chmod_err|false   (utimes, then owner, then mode: GNU's
// order)
static int l_copystat(lua_State *L) {
  int fd = (int)luaL_checkinteger(L, 1);
  luaL_checktype(L, 2, LUA_TTABLE);
  lua_getfield(L, 2, "mode");
  mode_t m = (mode_t)lua_tointeger(L, -1);
  lua_pop(L, 1);
  lua_getfield(L, 2, "uid");
  uid_t u = (uid_t)lua_tointeger(L, -1);
  lua_pop(L, 1);
  lua_getfield(L, 2, "gid");
  gid_t g = (gid_t)lua_tointeger(L, -1);
  lua_pop(L, 1);
  lua_getfield(L, 2, "atime");
  time_t as = lua_tointeger(L, -1);
  lua_pop(L, 1);
  lua_getfield(L, 2, "atime_ns");
  long an = lua_tointeger(L, -1);
  lua_pop(L, 1);
  struct timespec ts[2] = {{as, an}, {(time_t)luaL_checkinteger(L, 3), (long)luaL_checkinteger(L, 4)}};
  if (futimens(fd, ts))
    lua_pushstring(L, strerror(errno));
  else
    lua_pushboolean(L, 0);
  if (fchown(fd, u, g))
    m &= ~(mode_t)06000; // like GNU: a failed chown drops set-id bits
  if (fchmod(fd, m))
    lua_pushstring(L, strerror(errno));
  else
    lua_pushboolean(L, 0);
  return 2;
}
// deflate(infd, outfd, level, header, rsyncable) -> in, out, crc | nil, where, msg, errno
static int l_deflate(lua_State *L) {
  int in = (int)luaL_checkinteger(L, 1), out = (int)luaL_checkinteger(L, 2), lvl = (int)luaL_optinteger(L, 3, 6);
  size_t hn;
  const char *h = luaL_optlstring(L, 4, "", &hn);
  int rs = lua_toboolean(L, 5);
  z_stream z;
  memset(&z, 0, sizeof z);
  zacct(&z);
  if (deflateInit2(&z, lvl, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY) != Z_OK) {
    lua_pushnil(L);
    lua_pushliteral(L, "mem");
    lua_pushstring(L, mwhy());
    return 3;
  }
  unsigned char *ib = malloc(BUFSZ), *ob = malloc(BUFSZ);
  if (!ib || !ob) {
    free(ib);
    free(ob);
    deflateEnd(&z);
    lua_pushnil(L);
    lua_pushliteral(L, "mem");
    lua_pushstring(L, mwhy());
    return 3;
  }
  uint64_t tin = 0, tout = 0;
  uLong crc = crc32(0, NULL, 0);
  const char *where = NULL;
  int en = 0;
  int flush = Z_NO_FLUSH;
  uint32_t roll = 0;
  if (hn) {
    if (wr(out, h, hn)) {
      where = "write";
      en = errno;
      goto fail;
    }
    tout += hn;
  }
  for (;;) {
    ssize_t k = mio_read(in, ib, BUFSZ);
    if (k < 0) {
      where = "read";
      en = errno;
      goto fail;
    }
    int last = k == 0;
    tin += k;
    crc = crc32(crc, ib, k);
    z.next_in = ib;
    z.avail_in = k;
    if (rs && !last) { // --rsyncable: restart the compressor at content-defined boundaries (about every 4 KiB)
      size_t a = 0;
      for (size_t i = 0; i < (size_t)k; i++) {
        roll = roll * 31 + ib[i];
        if ((roll & 4095) == 0) {
          z.next_in = ib + a;
          z.avail_in = i + 1 - a;
          do {
            z.next_out = ob;
            z.avail_out = BUFSZ;
            deflate(&z, Z_FULL_FLUSH);
            size_t g = BUFSZ - z.avail_out;
            if (g && wr(out, ob, g)) {
              where = "write";
              en = errno;
              goto fail;
            }
            tout += g;
          } while (z.avail_out == 0);
          a = i + 1;
        }
      }
      z.next_in = ib + a;
      z.avail_in = k - a;
    }
    flush = last ? Z_FINISH : Z_NO_FLUSH;
    do {
      z.next_out = ob;
      z.avail_out = BUFSZ;
      int r = deflate(&z, flush);
      if (r == Z_STREAM_ERROR) {
        where = "mem";
        en = 0;
        goto fail;
      }
      size_t g = BUFSZ - z.avail_out;
      if (g) {
        if (wr(out, ob, g)) {
          where = "write";
          en = errno;
          goto fail;
        }
        tout += g;
      }
    } while (z.avail_out == 0 || (flush == Z_FINISH && z.avail_in));
    if (last)
      break;
  }
  {
    unsigned char t[8];
    uint32_t c = (uint32_t)crc, n = (uint32_t)tin;
    for (int i = 0; i < 4; i++) {
      t[i] = c >> (8 * i);
      t[4 + i] = n >> (8 * i);
    }
    if (wr(out, t, 8)) {
      where = "write";
      en = errno;
      goto fail;
    }
    tout += 8;
  }
  deflateEnd(&z);
  free(ib);
  free(ob);
  lua_pushinteger(L, tin);
  lua_pushinteger(L, tout);
  lua_pushinteger(L, (lua_Integer)crc);
  return 3;
fail:
  deflateEnd(&z);
  free(ib);
  free(ob);
  if (en == EINTR)
    vp_checkint(L);
  lua_pushnil(L);
  lua_pushstring(L, where);
  if (en) {
    lua_pushstring(L, strerror(en));
    lua_pushinteger(L, en);
    return 4;
  }
  lua_pushstring(L, mwhy());
  return 3;
}

// a buffer the Lua state frees when the call that made it is ended by an error (out of memory in lua_pushlstring)
#define BOX "dsh.dgz.box"
static int box_gc(lua_State *L) {
  void **b = lua_touserdata(L, 1);
  if (*b) {
    free(*b);
    *b = NULL;
  }
  return 0;
}
static void **newbox(lua_State *L) {
  void **b = lua_newuserdatauv(L, sizeof *b, 0);
  *b = NULL;
  luaL_setmetatable(L, BOX);
  return b;
}
// deflate_str(s, level) -> raw deflate data, crc32 | nil, msg
static int l_deflate_str(lua_State *L) {
  size_t n;
  const char *src = luaL_checklstring(L, 1, &n);
  int lvl = (int)luaL_optinteger(L, 2, 6);
  void **bx = newbox(L);
  z_stream z;
  memset(&z, 0, sizeof z);
  zacct(&z);
  if (deflateInit2(&z, lvl, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY) != Z_OK) {
    lua_pushnil(L);
    lua_pushstring(L, mwhy());
    return 2;
  }
  uLong cap = deflateBound(&z, n) + 16;
  unsigned char *o = malloc(cap);
  if (!o) {
    deflateEnd(&z);
    lua_pushnil(L);
    lua_pushstring(L, mwhy());
    return 2;
  }
  *bx = o;
  z.next_in = (Bytef *)src;
  z.avail_in = n;
  z.next_out = o;
  z.avail_out = cap;
  int r = deflate(&z, Z_FINISH);
  if (r != Z_STREAM_END) {
    deflateEnd(&z);
    free(o);
    *bx = NULL;
    lua_pushnil(L);
    lua_pushliteral(L, "deflate failed");
    return 2;
  }
  size_t have = cap - z.avail_out;
  deflateEnd(&z);
  lua_pushlstring(L, (char *)o, have);
  free(o);
  *bx = NULL;
  lua_pushinteger(L, (lua_Integer)crc32(crc32(0, NULL, 0), (const Bytef *)src, n));
  return 2;
}
// inflate_str(data [, usize]) -> data, crc32 | nil, msg   (raw deflate; usize is the expected size, used to size the
// buffer) inflate_str(data[, declared]): the raw deflate text expanded; with a declared size, output beyond it is an
// error and no more than that is ever held (a member that says 10 bytes cannot become 300 MB). zlib is fed in pieces of
// at most 1 GiB, as its counters are 32 bits.
#define ZPIECE ((size_t)1 << 30)
static int l_inflate_str(lua_State *L) {
  size_t n;
  const char *src = luaL_checklstring(L, 1, &n);
  lua_Integer dl = luaL_optinteger(L, 2, -1);
  void **bx = newbox(L);
  size_t lim = dl >= 0 ? (size_t)dl : (size_t)-1, cap = n * 4 + 64;
  if (cap > lim)
    cap = lim + 1;
  if (cap < 64)
    cap = 64;
  z_stream z;
  memset(&z, 0, sizeof z);
  zacct(&z);
  if (inflateInit2(&z, -15) != Z_OK) {
    lua_pushnil(L);
    lua_pushstring(L, mwhy());
    return 2;
  }
  unsigned char *o = malloc(cap);
  if (!o) {
    inflateEnd(&z);
    lua_pushnil(L);
    lua_pushstring(L, mwhy());
    return 2;
  }
  *bx = o;
  size_t used = 0, have = 0;
  int r;
  const char *why = 0;
  for (;;) {
    if (have == cap) {
      if (have > lim) {
        why = "more data than declared";
        break;
      }
      size_t nc = cap * 2;
      if (nc > lim)
        nc = lim + 1;
      unsigned char *t = realloc(o, nc);
      if (!t) {
        why = mwhy();
        break;
      }
      o = t;
      *bx = o;
      cap = nc;
    }
    size_t ia = n - used < ZPIECE ? n - used : ZPIECE, oa = cap - have < ZPIECE ? cap - have : ZPIECE;
    z.next_in = (Bytef *)src + used;
    z.avail_in = (uInt)ia;
    z.next_out = o + have;
    z.avail_out = (uInt)oa;
    r = inflate(&z, Z_NO_FLUSH);
    used += ia - z.avail_in;
    have += oa - z.avail_out;
    if (r == Z_STREAM_END) {
      if (have > lim)
        why = "more data than declared";
      break;
    }
    if (r == Z_MEM_ERROR) {
      why = mwhy();
      break;
    }
    if (r != Z_OK && r != Z_BUF_ERROR) {
      why = "invalid compressed data";
      break;
    }
    if (vp_pending_sig()) {
      inflateEnd(&z);
      free(o);
      *bx = NULL;
      vp_checkint(L);
    }
    if (r == Z_BUF_ERROR && used == n && have < cap) {
      why = "unexpected end of data";
      break;
    }
  }
  if (why) {
    inflateEnd(&z);
    free(o);
    *bx = NULL;
    lua_pushnil(L);
    lua_pushstring(L, why);
    return 2;
  }
  inflateEnd(&z);
  uLong c = crc32(0, NULL, 0);
  for (size_t k = 0; k < have; k += ZPIECE)
    c = crc32(c, o + k, (uInt)(have - k < ZPIECE ? have - k : ZPIECE));
  lua_pushlstring(L, (char *)o, have);
  free(o);
  *bx = NULL;
  lua_pushinteger(L, (lua_Integer)c);
  return 2;
}
// ---- reader
typedef struct {
  int fd;
  unsigned char *buf;
  size_t pos, len;
  uint64_t total;
  int eof;
} Rd;
static Rd *rd(lua_State *L) {
  Rd *r = luaL_checkudata(L, 1, READER);
  if (!r->buf)
    luaL_error(L, "reader closed");
  return r;
}
static int fill(Rd *r) { // 1 = data available, 0 = EOF, -1 = error (errno)
  if (r->pos < r->len)
    return 1;
  if (r->eof)
    return 0;
  ssize_t k = mio_read(r->fd, r->buf, BUFSZ);
  if (k < 0)
    return -1;
  if (k == 0) {
    r->eof = 1;
    return 0;
  }
  r->pos = 0;
  r->len = k;
  r->total += k;
  return 1;
}
static int rd_gc(lua_State *L) {
  Rd *r = luaL_checkudata(L, 1, READER);
  free(r->buf);
  r->buf = NULL;
  return 0;
}
static int l_reader(lua_State *L) {
  Rd *r = lua_newuserdatauv(L, sizeof *r, 0);
  memset(r, 0, sizeof *r);
  r->fd = (int)luaL_checkinteger(L, 1);
  acct_hit = NULL;
  r->buf = malloc(BUFSZ);
  luaL_setmetatable(L, READER);
  if (!r->buf)
    return luaL_error(L, "%s", mwhy());
  return 1;
}
static int r_byte(lua_State *L) {
  Rd *r = rd(L);
  int f = fill(r);
  if (f < 0)
    return pe(L, errno);
  if (!f) {
    lua_pushboolean(L, 0);
    return 1;
  }
  lua_pushinteger(L, r->buf[r->pos++]);
  return 1;
}
static int r_bytes(lua_State *L) {
  Rd *r = rd(L);
  lua_Integer n = luaL_checkinteger(L, 2);
  luaL_Buffer b;
  luaL_buffinit(L, &b);
  while (n > 0) {
    int f = fill(r);
    if (f < 0)
      return pe(L, errno);
    if (!f)
      break;
    size_t k = r->len - r->pos;
    if ((lua_Integer)k > n)
      k = n;
    luaL_addlstring(&b, (char *)r->buf + r->pos, k);
    r->pos += k;
    n -= k;
  }
  luaL_pushresult(&b);
  return 1;
}
static int r_peek(lua_State *L) {
  Rd *r = rd(L);
  lua_Integer n = luaL_checkinteger(L, 2);
  if (n > 64)
    n = 64;
  while ((lua_Integer)(r->len - r->pos) < n && !r->eof) {
    memmove(r->buf, r->buf + r->pos, r->len - r->pos);
    r->len -= r->pos;
    r->pos = 0;
    ssize_t k = mio_read(r->fd, r->buf + r->len, BUFSZ - r->len);
    if (k < 0)
      return pe(L, errno);
    if (k == 0) {
      r->eof = 1;
      break;
    }
    r->len += k;
    r->total += k;
  }
  size_t a = r->len - r->pos;
  lua_pushlstring(L, (char *)r->buf + r->pos, a < (size_t)n ? a : (size_t)n);
  return 1;
}
static int r_eof(lua_State *L) {
  Rd *r = rd(L);
  int f = fill(r);
  if (f < 0)
    return pe(L, errno);
  lua_pushboolean(L, f == 0);
  return 1;
}
static int r_count(lua_State *L) {
  Rd *r = rd(L);
  lua_pushinteger(L, r->total - (r->len - r->pos));
  return 1;
}
static int r_total(lua_State *L) {
  Rd *r = rd(L);
  lua_pushinteger(L, r->total);
  return 1;
}
static int kerr(lua_State *L, const char *kind, int e, uint64_t outn) {
  if (e == EINTR)
    vp_checkint(L);
  lua_pushnil(L);
  lua_pushstring(L, kind);
  lua_pushstring(L, e ? strerror(e) : !strcmp(kind, "mem") && acct_hit ? mwhy() : kind);
  lua_pushinteger(L, e);
  lua_pushinteger(L, outn);
  return 5;
}
// inflate(outfd) -> crc, out | nil, kind, msg, errno, out ; kind format|eof|read|write|mem ; outfd < 0 tests
static int r_inflate(lua_State *L) {
  Rd *r = rd(L);
  int out = (int)luaL_checkinteger(L, 2);
  z_stream z;
  memset(&z, 0, sizeof z);
  zacct(&z);
  if (inflateInit2(&z, -15) != Z_OK)
    return kerr(L, "mem", 0, 0);
  unsigned char *ob = malloc(BUFSZ);
  if (!ob) {
    inflateEnd(&z);
    return kerr(L, "mem", 0, 0);
  }
  uLong crc = crc32(0, NULL, 0);
  uint64_t tot = 0;
  int rc = Z_OK;
  while (rc != Z_STREAM_END) {
    int f = fill(r);
    if (f < 0) {
      int e = errno;
      inflateEnd(&z);
      free(ob);
      return kerr(L, "read", e, tot);
    }
    if (!f) {
      inflateEnd(&z);
      free(ob);
      return kerr(L, "eof", 0, tot);
    }
    z.next_in = r->buf + r->pos;
    z.avail_in = r->len - r->pos;
    do {
      z.next_out = ob;
      z.avail_out = BUFSZ;
      rc = inflate(&z, Z_NO_FLUSH);
      if (rc == Z_DATA_ERROR || rc == Z_STREAM_ERROR || rc == Z_NEED_DICT) {
        r->pos = r->len - z.avail_in;
        inflateEnd(&z);
        free(ob);
        return kerr(L, "format", 0, tot);
      }
      if (rc == Z_MEM_ERROR) {
        inflateEnd(&z);
        free(ob);
        return kerr(L, "mem", 0, tot);
      }
      size_t g = BUFSZ - z.avail_out;
      if (g) {
        crc = crc32(crc, ob, g);
        tot += g;
        if (out >= 0 && wr(out, ob, g)) {
          int e = errno;
          inflateEnd(&z);
          free(ob);
          return kerr(L, "write", e, tot);
        }
      }
      if (vp_pending_sig()) {
        inflateEnd(&z);
        free(ob);
        return kerr(L, "read", EINTR, tot);
      }
    } while (z.avail_out == 0 && rc != Z_STREAM_END);
    r->pos = r->len - z.avail_in;
  }
  inflateEnd(&z);
  free(ob);
  lua_pushinteger(L, (lua_Integer)crc);
  lua_pushinteger(L, tot);
  return 2;
}
static int r_stored(lua_State *L) {
  Rd *r = rd(L);
  int out = (int)luaL_checkinteger(L, 2);
  uint64_t n = luaL_checkinteger(L, 3), tot = 0;
  uLong crc = crc32(0, NULL, 0);
  while (n) {
    int f = fill(r);
    if (f < 0)
      return kerr(L, "read", errno, tot);
    if (!f)
      return kerr(L, "eof", 0, tot);
    size_t k = r->len - r->pos;
    if (k > n)
      k = n;
    crc = crc32(crc, r->buf + r->pos, k);
    if (out >= 0 && wr(out, r->buf + r->pos, k))
      return kerr(L, "write", errno, tot);
    r->pos += k;
    n -= k;
    tot += k;
  }
  lua_pushinteger(L, (lua_Integer)crc);
  lua_pushinteger(L, tot);
  return 2;
}
static int r_copy(lua_State *L) {
  Rd *r = rd(L);
  int out = (int)luaL_checkinteger(L, 2);
  uint64_t tot = 0;
  for (;;) {
    int f = fill(r);
    if (f < 0)
      return kerr(L, "read", errno, tot);
    if (!f)
      break;
    size_t k = r->len - r->pos;
    if (wr(out, r->buf + r->pos, k))
      return kerr(L, "write", errno, tot);
    r->pos += k;
    tot += k;
  }
  lua_pushinteger(L, tot);
  return 1;
}
// LZW (.Z, compress(1)) decoder; flags byte already consumed: bit 0x80 block mode, low 5 bits maxbits
static int r_lzw(lua_State *L) {
  Rd *r = rd(L);
  int out = (int)luaL_checkinteger(L, 2);
  int flags = (int)luaL_checkinteger(L, 3);
  int maxbits = flags & 0x1f, block = flags & 0x80;
  if (maxbits < 9 || maxbits > 16)
    return kerr(L, "corrupt", 0, 0);
  size_t maxcode = (size_t)1 << maxbits;
  uint16_t *prefix = malloc(maxcode * sizeof *prefix);
  unsigned char *suffix = malloc(maxcode);
  unsigned char *stack = malloc(maxcode + 1);
  unsigned char *ob = malloc(BUFSZ);
  if (!prefix || !suffix || !stack || !ob) {
    free(prefix);
    free(suffix);
    free(stack);
    free(ob);
    return kerr(L, "mem", 0, 0);
  }
  for (int i = 0; i < 256; i++)
    suffix[i] = i;
  int nbits = 9;
  size_t free_ent = block ? 257 : 256;
  long oldcode = -1;
  int finchar = 0;
  uint64_t tot = 0;
  size_t on = 0;
  uint64_t bitbuf = 0, posbits = 0;
  int bitcnt = 0;
  const char *err = NULL;
  int ioerr = 0;
#define FLUSHO()                                                                                                       \
  do {                                                                                                                 \
    if (on) {                                                                                                          \
      if (out >= 0 && wr(out, ob, on)) {                                                                               \
        ioerr = errno;                                                                                                 \
        err = "write";                                                                                                 \
        goto done;                                                                                                     \
      }                                                                                                                \
      tot += on;                                                                                                       \
      on = 0;                                                                                                          \
    }                                                                                                                  \
  } while (0)
#define NEED(n)                                                                                                        \
  while (bitcnt < (n)) {                                                                                               \
    int f = fill(r);                                                                                                   \
    if (f < 0) {                                                                                                       \
      ioerr = errno;                                                                                                   \
      err = "read";                                                                                                    \
      goto done;                                                                                                       \
    }                                                                                                                  \
    if (!f)                                                                                                            \
      goto flushend;                                                                                                   \
    bitbuf |= (uint64_t)r->buf[r->pos++] << bitcnt;                                                                    \
    bitcnt += 8;                                                                                                       \
  }
  // compress writes codes in groups of nbits bytes: a clear code or a width change pads to the next group boundary
#define ALIGN(w)                                                                                                       \
  do {                                                                                                                 \
    unsigned g = (w) * 8;                                                                                              \
    unsigned skip = (g - (unsigned)(posbits % g)) % g;                                                                 \
    while (skip) {                                                                                                     \
      unsigned t = skip > 32 ? 32 : skip;                                                                              \
      NEED((int)t);                                                                                                    \
      bitbuf >>= t;                                                                                                    \
      bitcnt -= t;                                                                                                     \
      posbits += t;                                                                                                    \
      skip -= t;                                                                                                       \
    }                                                                                                                  \
  } while (0)
  for (;;) {
    if (free_ent > ((size_t)1 << nbits) - 1 && nbits < maxbits) {
      ALIGN(nbits);
      nbits++;
    }
    NEED(nbits);
    size_t code = bitbuf & (((uint64_t)1 << nbits) - 1);
    bitbuf >>= nbits;
    bitcnt -= nbits;
    posbits += nbits;
    if (oldcode == -1) {
      if (code >= 256) {
        err = "corrupt-first";
        goto done;
      }
      finchar = oldcode = code;
      ob[on++] = finchar;
      if (on == BUFSZ)
        FLUSHO();
      continue;
    }
    if (code == 256 && block) {
      ALIGN(nbits);
      free_ent = 256;
      nbits = 9;
      continue;
    }
    size_t incode = code;
    unsigned char *sp = stack + maxcode;
    if (code >= free_ent) {
      if (code > free_ent) {
        err = "corrupt";
        goto done;
      }
      *--sp = finchar;
      code = oldcode;
    }
    while (code >= 256) {
      *--sp = suffix[code];
      code = prefix[code];
    }
    *--sp = finchar = suffix[code];
    size_t ln = stack + maxcode - sp;
    for (size_t i = 0; i < ln; i++) {
      ob[on++] = sp[i];
      if (on == BUFSZ)
        FLUSHO();
    }
    if (free_ent < maxcode) {
      prefix[free_ent] = oldcode;
      suffix[free_ent] = finchar;
      free_ent++;
    }
    oldcode = incode;
    if (vp_pending_sig()) {
      ioerr = EINTR;
      err = "read";
      goto done;
    }
  }
flushend:
  FLUSHO();
done:
  free(prefix);
  free(suffix);
  free(stack);
  free(ob);
  if (err)
    return kerr(L, err, ioerr, tot);
  lua_pushinteger(L, tot);
  return 1;
}
static const luaL_Reg RM[] = {{"byte", r_byte},
                              {"bytes", r_bytes},
                              {"peek", r_peek},
                              {"eof", r_eof},
                              {"count", r_count},
                              {"total", r_total},
                              {"inflate", r_inflate},
                              {"stored", r_stored},
                              {"copy", r_copy},
                              {"lzw", r_lzw},
                              {0, 0}};
int luaopen_dgz(lua_State *L) {
  static const luaL_Reg F[] = {{"open", l_open},
                               {"fstat", l_fstat},
                               {"lstat", l_lstat},
                               {"create", l_create},
                               {"create_temp", l_create_temp},
                               {"rename", l_rename},
                               {"opendirfd", l_opendirfd},
                               {"lstatat", l_lstatat},
                               {"createat", l_createat},
                               {"tempat", l_tempat},
                               {"renameat", l_renameat},
                               {"unlinkat_same", l_unlinkat_same},
                               {"fsyncdirfd", l_fsyncdirfd},
                               {"unlink", l_unlink},
                               {"fsync", l_fsync},
                               {"close", l_close},
                               {"fsyncdir", l_fsyncdir},
                               {"isatty", l_isatty},
                               {"foreground", l_fg},
                               {"readdir", l_readdir},
                               {"crc32", l_crc32},
                               {"zlib_version", l_ver},
                               {"write", l_write},
                               {"copystat", l_copystat},
                               {"deflate", l_deflate},
                               {"deflate_str", l_deflate_str},
                               {"inflate_str", l_inflate_str},
                               {"reader", l_reader},
                               {0, 0}};
  luaL_newmetatable(L, BOX);
  lua_pushcfunction(L, box_gc);
  lua_setfield(L, -2, "__gc");
  lua_pop(L, 1);
  luaL_newmetatable(L, READER);
  lua_pushcfunction(L, rd_gc);
  lua_setfield(L, -2, "__gc");
  luaL_newlib(L, RM);
  lua_setfield(L, -2, "__index");
  lua_pop(L, 1);
  luaL_newlib(L, F);
  return 1;
}
