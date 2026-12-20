// SPDX-License-Identifier: MIT
// vp_wire.c - how core/vp.c's strands pass plain Lua data as bytes when unshare is refused and a strand is a child
// process of our own binary: the byte form (vp_bval writes it, vp_rval reads it back, same record rules as the deep
// copy of core/vp_xcopy.c), the anonymous files it crosses in (vp_bfile, vp_rfile), and the window in which our own
// writes to them are not under the script's file size limit (vp_fszon, vp_fszoff). A move out of core/vp.c. MIT
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include "lua.h"
#include "lauxlib.h"
#include "vp_int.h"
// our own memfds (the strand table, the policy copy, a strand's state for its process) are not the user's
// files: a file size limit the shell was started under must not kill it over them. Around such a write SIGXFSZ is
// ignored and the soft limit raised as far as the hard one goes; past the hard one the write fails (EFBIG) and the
// caller copes The limit and the signal's action are the process's: strands that do this at once share one window
// (counted under fszmu), the first saves what was there and the last puts it back, so that no strand restores another's
// raised limit
static pthread_mutex_t fszmu = PTHREAD_MUTEX_INITIALIZER;
static int fszn, fszraised, fszsaved;
static struct sigaction fszsa;
static struct rlimit fszrl;
void vp_fszon(Fsz *g) {
  int e = errno;
  pthread_mutex_lock(&fszmu);
  g->on = 1;
  if (!fszn++) {
    fszsaved = fszraised = 0;
    if (!getrlimit(RLIMIT_FSIZE, &fszrl) && fszrl.rlim_cur != RLIM_INFINITY) {
      fszsaved = 1;
      struct sigaction ig = {0};
      ig.sa_handler = SIG_IGN;
      sigaction(SIGXFSZ, &ig, &fszsa);
      if (fszrl.rlim_cur != fszrl.rlim_max) {
        struct rlimit r = {fszrl.rlim_max, fszrl.rlim_max};
        fszraised = !setrlimit(RLIMIT_FSIZE, &r);
      }
    }
  }
  pthread_mutex_unlock(&fszmu);
  errno = e;
}
void vp_fszoff(Fsz *g) {
  if (!g->on)
    return;
  g->on = 0;
  int e = errno;
  pthread_mutex_lock(&fszmu);
  if (!--fszn && fszsaved) {
    if (fszraised)
      setrlimit(RLIMIT_FSIZE, &fszrl);
    sigaction(SIGXFSZ, &fszsa, 0);
    fszsaved = fszraised = 0;
  }
  pthread_mutex_unlock(&fszmu);
  errno = e;
}
void vp_bput(Buf *b, const void *s, size_t n) {
  if (!n || b->bad)
    return;
  if (b->n + n > b->c) {
    size_t c = (b->n + n) * 2 + 256;
    char *q = realloc(b->p, c);
    if (!q) {
      b->bad = 1;
      return;
    }
    b->p = q;
    b->c = c;
  }
  memcpy(b->p + b->n, s, n);
  b->n += n;
}
void vp_bstr(Buf *b, const char *s, size_t n) {
  vp_bput(b, &n, sizeof n);
  vp_bput(b, s, n);
}
// tables written so far, by address -> their number (1, 2, ...): a table met again is written as a reference (103)
typedef struct {
  const void **k;
  int *v;
  size_t cap, n;
} Pm;
static size_t pmh(const Pm *m, const void *p) {
  return (size_t)(((uintptr_t)p >> 4) * 11400714819323198485ull) & (m->cap - 1);
}
static int pmget(const Pm *m, const void *p) {
  if (!m->cap)
    return 0;
  for (size_t h = pmh(m, p); m->k[h]; h = (h + 1) & (m->cap - 1))
    if (m->k[h] == p)
      return m->v[h];
  return 0;
}
static int pmput(Pm *m, const void *p, int v) {
  if ((m->n + 1) * 2 > m->cap) {
    Pm g = {0};
    g.cap = m->cap ? m->cap * 2 : 64;
    g.k = calloc(g.cap, sizeof *g.k);
    g.v = calloc(g.cap, sizeof *g.v);
    if (!g.k || !g.v) {
      free(g.k);
      free(g.v);
      return -1;
    }
    for (size_t j = 0; j < m->cap; j++)
      if (m->k[j]) {
        size_t h = pmh(&g, m->k[j]);
        while (g.k[h])
          h = (h + 1) & (g.cap - 1);
        g.k[h] = m->k[j];
        g.v[h] = m->v[j];
      }
    free(m->k);
    free(m->v);
    g.n = m->n;
    *m = g;
  }
  size_t h = pmh(m, p);
  while (m->k[h])
    h = (h + 1) & (m->cap - 1);
  m->k[h] = p;
  m->v[h] = v;
  m->n++;
  return 0;
}
static _Thread_local Pm *bseen;
static _Thread_local int bnext;
static void bvalr(Buf *b, lua_State *L, int i, int d) {
  i = lua_absindex(L, i);
  char t = (char)lua_type(L, i);
  if (d >= 60 || !lua_checkstack(L, 6)) {
    b->bad = 1;
    t = LUA_TNIL;
  }
  switch (t) {
  case LUA_TNIL:
    vp_bput(b, &t, 1);
    break;
  case LUA_TBOOLEAN: {
    char v = (char)lua_toboolean(L, i);
    vp_bput(b, &t, 1);
    vp_bput(b, &v, 1);
    break;
  }
  case LUA_TNUMBER:
    if (lua_isinteger(L, i)) {
      lua_Integer v = lua_tointeger(L, i);
      t = 100;
      vp_bput(b, &t, 1);
      vp_bput(b, &v, sizeof v);
    } else {
      lua_Number v = lua_tonumber(L, i);
      vp_bput(b, &t, 1);
      vp_bput(b, &v, sizeof v);
    }
    break;
  case LUA_TSTRING: {
    size_t n;
    const char *s = lua_tolstring(L, i, &n);
    vp_bput(b, &t, 1);
    vp_bstr(b, s, n);
    break;
  }
  // vp.MISSING (104): the receiver's own address
  case LUA_TLIGHTUSERDATA:
    if (lua_touserdata(L, i) == &vp_missing) {
      t = 104;
      vp_bput(b, &t, 1);
    } else {
      b->bad = 1;
      t = LUA_TNIL;
      vp_bput(b, &t, 1);
    }
    break;
  case LUA_TTABLE:
    if (lua_getfield(L, i, "t") == LUA_TSTRING && !strcmp(lua_tostring(L, -1), "null")) {
      lua_pop(L, 1);
      t = 102;
      vp_bput(b, &t, 1);
      break;
    }
    lua_pop(L, 1); // dsh's null: the receiver's own __NULL (as vp_xcopy)
    {
      const void *p = lua_topointer(L, i);
      int id = pmget(bseen, p);
      if (id) {
        t = 103;
        vp_bput(b, &t, 1);
        vp_bput(b, &id, sizeof id);
        break;
      }
      int xt = vp_xtof(L, i);
      if (xt == 2) {
        b->bad = 1;
        t = LUA_TNIL;
        vp_bput(b, &t, 1);
        break;
      }
      if (pmput(bseen, p, ++bnext))
        b->bad = 1;
      // a registered type (105): its name, then the table as any other
      if (xt == 1) {
        size_t n;
        const char *s = lua_tolstring(L, -1, &n);
        char x = 105;
        vp_bput(b, &x, 1);
        vp_bstr(b, s, n);
        lua_pop(L, 1);
      }
    }
    vp_bput(b, &t, 1);
    lua_pushnil(L);
    while (lua_next(L, i)) {
      bvalr(b, L, -2, d + 1);
      bvalr(b, L, -1, d + 1);
      lua_pop(L, 1);
    }
    t = 101;
    vp_bput(b, &t, 1);
    break;
  default:
    b->bad = 1;
    t = LUA_TNIL;
    vp_bput(b, &t, 1);
  }
}
void vp_bval(Buf *b, lua_State *L, int i, int d) {
  Pm m = {0}, *o = bseen;
  int on = bnext;
  bseen = &m;
  bnext = 0;
  bvalr(b, L, i, d);
  free(m.k);
  free(m.v);
  bseen = o;
  bnext = on;
}
const void *vp_rget(Rd *r, size_t n) {
  if (r->bad || (size_t)(r->e - r->p) < n) {
    r->bad = 1;
    return 0;
  }
  const void *q = r->p;
  r->p += n;
  return q;
}
size_t vp_rlen(Rd *r) {
  const void *q = vp_rget(r, sizeof(size_t));
  size_t n = 0;
  if (q)
    memcpy(&n, q, sizeof n);
  return n;
}
int vp_rint(Rd *r) {
  const void *q = vp_rget(r, sizeof(int));
  int n = 0;
  if (q)
    memcpy(&n, q, sizeof n);
  return n;
}
// rseen: L's index of the tables read so far, by number, for the references (103)
static _Thread_local int rseen, rnext;
static int rvalr(Rd *r, lua_State *L) {
  const char *t = vp_rget(r, 1);
  if (!t || !lua_checkstack(L, 6)) {
    r->bad = 1;
    lua_pushnil(L);
    return 1;
  }
  const void *q;
  switch (*t) {
  case 101:
    return 0;
  case LUA_TBOOLEAN:
    q = vp_rget(r, 1);
    lua_pushboolean(L, q && *(const char *)q);
    break;
  case 100: {
    lua_Integer v = 0;
    if ((q = vp_rget(r, sizeof v)))
      memcpy(&v, q, sizeof v);
    lua_pushinteger(L, v);
    break;
  }
  case LUA_TNUMBER: {
    lua_Number v = 0;
    if ((q = vp_rget(r, sizeof v)))
      memcpy(&v, q, sizeof v);
    lua_pushnumber(L, v);
    break;
  }
  case LUA_TSTRING: {
    size_t n = vp_rlen(r);
    q = vp_rget(r, n);
    if (q)
      lua_pushlstring(L, q, n);
    else
      lua_pushnil(L);
    break;
  }
  case 102:
    if (lua_getglobal(L, "__NULL") == LUA_TNIL) {
      lua_pop(L, 1);
      lua_newtable(L);
      lua_pushliteral(L, "null");
      lua_setfield(L, -2, "t");
    }
    break;
  case 104:
    lua_pushlightuserdata(L, &vp_missing);
    break;
  case 105: {
    size_t n = vp_rlen(r);
    q = vp_rget(r, n);
    const char *u = vp_rget(r, 1);
    if (!q || !u || *u != LUA_TTABLE || n > 255) {
      r->bad = 1;
      lua_pushnil(L);
      break;
    }
    char nm[256];
    memcpy(nm, q, n);
    nm[n] = 0;
    int id = ++rnext;
    lua_newtable(L);
    lua_pushvalue(L, -1);
    lua_rawseti(L, rseen, id);
    while (!r->bad && rvalr(r, L)) {
      if (!rvalr(r, L)) {
        r->bad = 1;
        lua_pop(L, 1);
        break;
      }
      if (lua_isnil(L, -2))
        lua_pop(L, 2);
      else
        lua_rawset(L, -3);
    }
    if (!r->bad && vp_xtset(L, nm))
      r->bad = 1;
    lua_pushvalue(L, -1);
    lua_rawseti(L, rseen, id);
    break;
  }
  case 103: {
    int id = 0;
    if ((q = vp_rget(r, sizeof id)))
      memcpy(&id, q, sizeof id);
    if (id < 1 || id > rnext) {
      r->bad = 1;
      lua_pushnil(L);
    } else
      lua_rawgeti(L, rseen, id);
    break;
  }
  case LUA_TTABLE:
    lua_newtable(L);
    lua_pushvalue(L, -1);
    lua_rawseti(L, rseen, ++rnext);
    while (!r->bad && rvalr(r, L)) {
      if (!rvalr(r, L)) {
        r->bad = 1;
        lua_pop(L, 1);
        break;
      }
      if (lua_isnil(L, -2))
        lua_pop(L, 2);
      else
        lua_rawset(L, -3);
    }
    break;
  default:
    lua_pushnil(L);
  }
  return 1;
}
// L must be in a protected call (xsafe): a failed allocation raises there
int vp_rval(Rd *r, lua_State *L) {
  int o = rseen, on = rnext;
  if (!lua_checkstack(L, 8)) {
    r->bad = 1;
    lua_pushnil(L);
    return 1;
  }
  lua_newtable(L);
  rseen = lua_gettop(L);
  rnext = 0;
  int k = rvalr(r, L);
  lua_remove(L, rseen);
  rseen = o;
  rnext = on;
  return k;
}
// past a file size limit (vp_bfile): a pipe made big enough holds it, its writer closed (the reader takes it to EOF)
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
  int fd = memfd_create("dsh", MFD_CLOEXEC);
  if (fd < 0)
    return -1;
  int h = vp_dupfd(fd);
  close(fd);
  if (h < 0)
    return -1;
  size_t o = 0;
  Fsz g = {0};
  struct rlimit rl; /* the window only when the text is past the soft limit */
  if (!getrlimit(RLIMIT_FSIZE, &rl) && rl.rlim_cur != RLIM_INFINITY && b->n > rl.rlim_cur)
    vp_fszon(&g);
  while (o < b->n) {
    ssize_t k = write(h, b->p + o, b->n - o);
    if (k < 0 && errno == EINTR)
      continue;
    if (k <= 0) {
      vp_fszoff(&g);
      if (!k)
        errno = EFBIG;
      close(h);
      return k < 0 && errno == EFBIG ? bpipe(b) : -1;
    }
    o += k;
  }
  vp_fszoff(&g);
  lseek(h, 0, SEEK_SET);
  return h;
}
char *vp_rfile(int fd, size_t *n) {
  struct stat s;
  if (fstat(fd, &s))
    return 0;
  if (S_ISFIFO(s.st_mode)) {
    size_t c = 65536, o = 0;
    char *p = malloc(c + 1);
    while (p) {
      if (o == c) {
        char *q = realloc(p, 2 * c + 1);
        if (!q) {
          free(p);
          return 0;
        }
        p = q;
        c *= 2;
      }
      ssize_t k = read(fd, p + o, c - o);
      if (k < 0 && errno == EINTR)
        continue;
      if (k < 0) {
        free(p);
        return 0;
      }
      if (!k)
        break;
      o += k;
    }
    if (p)
      *n = o;
    return p;
  } /* (bpipe) */
  char *p = malloc(s.st_size + 1);
  size_t o = 0;
  while (p && o < (size_t)s.st_size) {
    ssize_t k = pread(fd, p + o, s.st_size - o, o);
    if (k < 0 && errno == EINTR)
      continue;
    if (k < 0) {
      free(p);
      return 0;
    }
    if (!k)
      break;
    o += k;
  }
  if (p)
    *n = o;
  return p;
}
