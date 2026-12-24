// SPDX-License-Identifier: MIT
// vp_lib.c - the library loader of core/vp.c: library names below the root (libname), the copy embedded in a release
// build (its index and zstd dictionary), the files on disk of a development build, and the vp module's libread,
// libload, liblist, libhas and libembedded (registered in core/vp.c, table F); vp_slurp reads a whole file. MIT
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <dirent.h>
#include <unistd.h>
#include <sys/stat.h>
#include "lua.h"
#include "lauxlib.h"
#include "vp_int.h"
// the library (spec/01-architecture.md "The library"): every file of it is read here, and nowhere else. A development
// build reads the files under libdir (DSH_LIB, else ../lib beside the binary), so an edit takes effect at once; a
// release build (build.sh DSH_RELEASE=1) reads only the copy inside itself (core/embed.lst, core/mkembed.lua) under
// LIBROOT, a path no file can have, and never looks at DSH_LIB: its runtime is part of the binary
// path -> its name below the library root (libdir, LIBROOT in a release build) in nm, with . and .. resolved by name;
// -1 outside the library (not below the root, or above it). *dir: it ends in / or a . or .. name, so it can name only
// a directory. Both builds read through it, so a name means the same in both, and neither reads a file outside the
// library
static int libname(const char *p, char *nm, size_t cap, int *dir) {
  const char *r = vp_libdir();
  size_t k = strlen(r), o = 0;
  while (k && r[k - 1] == '/')
    k--;
  if (strncmp(p, r, k) || (p[k] && p[k] != '/'))
    return -1;
  p += k;
  *dir = 0;
  while (*p) {
    while (*p == '/')
      p++;
    if (!*p) {
      *dir = 1;
      break;
    }
    const char *e = p;
    while (*e && *e != '/')
      e++;
    size_t l = (size_t)(e - p);
    *dir = l <= 2 && p[0] == '.' && (l == 1 || p[1] == '.');
    if (l == 2 && *dir) {
      size_t s = o;
      while (s > 0 && nm[s - 1] != '/')
        s--;
      if (o > s && !(o - s == 2 && nm[s] == '.' && nm[s + 1] == '.'))
        o = s > 0 ? s - 1 : 0;
      else {
        if (o + 4 > cap)
          return -1;
        if (o)
          nm[o++] = '/';
        nm[o++] = '.';
        nm[o++] = '.';
      }
    } else if (!*dir) {
      if (o + l + 2 > cap)
        return -1;
      if (o)
        nm[o++] = '/';
      memcpy(nm + o, p, l);
      o += l;
    }
    p = e;
  }
  nm[o] = 0;
  return o >= 2 && nm[0] == '.' && nm[1] == '.' && (o == 2 || nm[2] == '/') ? -1 : 0;
}
#if DSH_RELEASE
#define ZSTD_STATIC_LINKING_ONLY
#include <zstd.h>
#include <zstd_errors.h>
// made by core/mkembed.lua: string literals of at most 4095 bytes (chunks), listed in order in dsh_libchunk: first
// the dictionary's (dsh_libdictn of them), then each file's (first, nchunk). A file's first chunk starts with its
// name (nlen bytes); its bytes are one zstd frame against the dictionary (zlen, the stored length), or as they are
// (zlen 0: DSH_EMBEDZ=0, or not smaller)
struct dsh_libchunk {
  const char *p;
  unsigned n;
};
struct dsh_libent {
  unsigned first, nchunk, nlen, len, zlen;
};
extern const struct dsh_libchunk dsh_libchunk[];
extern const unsigned dsh_libdictlen, dsh_libdictn;
extern const struct dsh_libent dsh_libindex[];
extern const unsigned dsh_libcount;
#define LIBNAME(i) (dsh_libchunk[dsh_libindex[i].first].p)
static int libcmp(const char *a, size_t la, unsigned i) {
  size_t lb = dsh_libindex[i].nlen;
  int r = memcmp(a, LIBNAME(i), la < lb ? la : lb);
  return r ? r : la < lb ? -1 : la > lb;
}
// the index entry of a name, or -1
static int libat(const char *nm) {
  size_t l = strlen(nm);
  unsigned a = 0, b = dsh_libcount;
  while (a < b) {
    unsigned m = a + (b - a) / 2;
    int r = libcmp(nm, l, m);
    if (!r)
      return (int)m;
    if (r < 0)
      b = m;
    else
      a = m + 1;
  }
  return -1;
}
// whether a name is a directory: some file's name is it, a / and more. The names are in byte order, so those that
// start with it and a / are together, from the first name not below that prefix: a binary search, not a walk over
// every name (each in its own chunk: a walk touches every page of the library, and a name looked up that is not
// there, as cmd/NAME.lua for each command, is a walk)
static int libisdir(const char *nm) {
  size_t l = strlen(nm);
  if (!l)
    return 1;
  char k[PATH_MAX + 1];
  if (l + 1 >= sizeof k)
    return 0;
  memcpy(k, nm, l);
  k[l] = '/';
  unsigned a = 0, b = dsh_libcount;
  while (a < b) {
    unsigned m = a + (b - a) / 2;
    if (libcmp(k, l + 1, m) > 0)
      a = m + 1;
    else
      b = m;
  }
  return a < dsh_libcount && dsh_libindex[a].nlen > l && !memcmp(LIBNAME(a), k, l + 1);
}
// the index entry of a library file, or -1 and errno as the file system would set it
static int libfind(const char *p) {
  char nm[PATH_MAX];
  int dir;
  if (libname(p, nm, sizeof nm, &dir)) {
    errno = ENOENT;
    return -1;
  }
  int i = libat(nm);
  if (i >= 0 && !dir)
    return i;
  errno = i >= 0 ? ENOTDIR : libisdir(nm) ? EISDIR : ENOENT;
  return -1;
}
// the dictionary, made on the first read of a compressed file and kept for the process (its chunks put together once,
// copied into the DDict and let go; threads share the DDict, read only); a failure (no memory) leaves it to the next
// read
static _Atomic(ZSTD_DDict *) libdd;
static pthread_mutex_t libddmu = PTHREAD_MUTEX_INITIALIZER;
static const ZSTD_DDict *libddict(void) {
  ZSTD_DDict *d = atomic_load(&libdd);
  if (d)
    return d;
  pthread_mutex_lock(&libddmu);
  d = atomic_load(&libdd);
  if (!d) {
    char *b = malloc(dsh_libdictlen + 1);
    if (b) {
      size_t o = 0;
      for (unsigned k = 0; k < dsh_libdictn; k++) {
        memcpy(b + o, dsh_libchunk[k].p, dsh_libchunk[k].n);
        o += dsh_libchunk[k].n;
      }
      d = o == dsh_libdictlen ? ZSTD_createDDict(b, o) : 0;
      free(b);
      atomic_store(&libdd, d);
    }
  }
  pthread_mutex_unlock(&libddmu);
  return d;
}
// a file's bytes into b (len+1 bytes): its chunks fed one after another to the decompressor, or copied when stored.
// 0, or an errno
static int libunpack(const struct dsh_libent *e, char *b) {
  const struct dsh_libchunk *c = dsh_libchunk + e->first;
  if (!e->zlen) {
    size_t o = 0;
    for (unsigned k = 0; k < e->nchunk; k++) {
      size_t s = k ? 0 : e->nlen, l = c[k].n - s;
      if (o + l > e->len)
        return EIO;
      memcpy(b + o, c[k].p + s, l);
      o += l;
    }
    return o == e->len ? 0 : EIO;
  }
  const ZSTD_DDict *dd = libddict();
  if (!dd)
    return ENOMEM;
  ZSTD_DCtx *dc = ZSTD_createDCtx();
  if (!dc)
    return ENOMEM;
  // the whole output is one buffer that stays put, so zstd writes into it and keeps no window of its own
  size_t r = ZSTD_DCtx_refDDict(dc, dd);
  if (!ZSTD_isError(r))
    r = ZSTD_DCtx_setParameter(dc, ZSTD_d_stableOutBuffer, 1);
  ZSTD_outBuffer ob = {b, (size_t)e->len + 1, 0};
  int bad = 0;
  // r is 0 once the frame has ended: input after that, or output past len (the buffer full), is a bad file
  for (unsigned k = 0; k < e->nchunk && !ZSTD_isError(r) && !bad; k++) {
    size_t s = k ? 0 : e->nlen;
    ZSTD_inBuffer ib = {c[k].p + s, c[k].n - s, 0};
    while (ib.pos < ib.size) {
      r = ZSTD_decompressStream(dc, &ob, &ib);
      if (ZSTD_isError(r) || !r || ob.pos == ob.size)
        break;
    }
    if (!ZSTD_isError(r) && (ob.pos == ob.size || (!r && (ib.pos < ib.size || k + 1 < e->nchunk))))
      bad = 1;
  }
  ZSTD_freeDCtx(dc);
  if (ZSTD_isError(r))
    return ZSTD_getErrorCode(r) == ZSTD_error_memory_allocation ? ENOMEM : EIO;
  return !bad && r == 0 && ob.pos == e->len ? 0 : EIO;
}
#else
// the file on disk a library name is (a trailing / kept, so a file named as a directory fails), or -1 outside the
// library
static int libpath(const char *p, char *f, size_t cap) {
  char nm[PATH_MAX];
  int dir;
  if (libname(p, nm, sizeof nm, &dir)) {
    errno = ENOENT;
    return -1;
  }
  const char *r = vp_libdir();
  size_t k = strlen(r);
  while (k && r[k - 1] == '/')
    k--;
  int n = snprintf(f, cap, "%.*s/%s%s", (int)k, r, nm, dir && *nm ? "/" : "");
  if (n < 0 || (size_t)n >= cap) {
    errno = ENAMETOOLONG;
    return -1;
  }
  return 0;
}
#endif
// a library file's bytes: *own is what to free (0 for a file stored as it is); 0 and errno when there is none. An
// embedded file is decompressed into a buffer of its own on each read, with a context of its own, so the helper
// threads may read at the same time
#if DSH_RELEASE
static const char *libbytes(int i, size_t *n, char **own);
#endif
const char *vp_libget(const char *p, size_t *n, char **own) {
  *own = 0;
#if DSH_RELEASE
  int i = libfind(p);
  if (i < 0)
    return 0;
  return libbytes(i, n, own);
#else
  // (vp_slurp refuses what is not a regular file: here, a directory)
  char f[PATH_MAX];
  if (libpath(p, f, sizeof f))
    return 0;
  char *b = vp_slurp(f, n);
  if (!b && errno == EINVAL)
    errno = EISDIR;
  *own = b;
  return b;
#endif
}
// the bytecode core/mkembed.lua made of a library file (release builds), for any spelling of its path below LIBROOT
// (rt/../pure/x.lua is pure/x.lua); it is named by the file's own name, which vp_libcompile changes to the chunk name
// asked for. 0 when there is none (a development build; a path outside the library)
const char *vp_libgetbc(const char *p, size_t *n, char **own) {
  *own = 0;
#if DSH_RELEASE
  char nm[PATH_MAX], bn[PATH_MAX + 8];
  int dir;
  size_t k = strlen(LIBROOT);
  if (strncmp(p, LIBROOT "/", k + 1) || libname(p, nm, sizeof nm, &dir) || dir)
    return 0;
  snprintf(bn, sizeof bn, "\001bc/%s", nm);
  int i = libat(bn);
  return i < 0 ? 0 : libbytes(i, n, own);
#else
  (void)p;
  (void)n;
  return 0;
#endif
}
#if DSH_RELEASE
static const char *libbytes(int i, size_t *n, char **own) {
  const struct dsh_libent *e = &dsh_libindex[i];
  *n = e->len;
  // stored in one chunk: read in place
  if (!e->zlen && e->nchunk == 1)
    return dsh_libchunk[e->first].p + e->nlen;
  char *b = malloc((size_t)e->len + 1);
  if (!b) {
    errno = ENOMEM;
    return 0;
  }
  int er = libunpack(e, b);
  if (er) {
    free(b);
    errno = er;
    return 0;
  }
  *own = b;
  return b;
}
#endif
// whether a library file is there, without reading it
int vp_libhas(const char *p) {
#if DSH_RELEASE
  return libfind(p) >= 0;
#else
  char f[PATH_MAX];
  struct stat st;
  return !libpath(p, f, sizeof f) && stat(f, &st) == 0 && S_ISREG(st.st_mode) && access(f, R_OK) == 0;
#endif
}
// (a library file that could not be read for want of memory is a memory error, as one in Lua: never "cannot open")
static int libfail(lua_State *L, const char *p) {
  int e = errno;
  if (e == ENOMEM) {
    lua_pushliteral(L, "not enough memory");
    return lua_error(L);
  }
  luaL_pushfail(L);
  lua_pushfstring(L, "cannot open %s: %s", p, strerror(e));
  return 2;
}
// what a seam call holds while it makes Lua values (a malloc'd file, an open directory): a memory error there leaves
// it to the collector, not leaked
typedef struct {
  void *p;
  int dir;
} Libheld;
static int libheld_gc(lua_State *L) {
  Libheld *h = lua_touserdata(L, 1);
  if (h->p) {
    if (h->dir)
      closedir(h->p);
    else
      free(h->p);
    h->p = 0;
  }
  return 0;
}
static Libheld *libhold(lua_State *L) {
  Libheld *h = lua_newuserdatauv(L, sizeof *h, 0);
  h->p = 0;
  h->dir = 0;
  if (luaL_newmetatable(L, "dsh.libheld")) {
    lua_pushcfunction(L, libheld_gc);
    lua_setfield(L, -2, "__gc");
  }
  lua_setmetatable(L, -2);
  return h;
}
// vp.libread(path) -> the bytes of a library file, or nil, message
int vpl_libread(lua_State *L) {
  const char *p = ckstr(L, 1);
  Libheld *h = libhold(L);
  size_t n;
  char *own;
  const char *s = vp_libget(p, &n, &own);
  h->p = own;
  if (!s)
    return libfail(L, p);
  lua_pushlstring(L, s, n);
  h->p = 0;
  free(own);
  return 1;
}
// a library file compiled onto L's stack under chunk name cn: its bytecode when the build has it (vp_libgetbc) in
// this Lua's format (one that is not, as from a cross build's host Lua, is left), else its text. A Lua status, the
// message pushed on failure; LUA_ERRFILE (nothing pushed, errno set) when there is no such file
// The chunk name of a dump is its main function's source, the first thing after Lua 5.4's header and the count of
// upvalues: a size (7 bits a byte, the last byte marked by its top bit; the length plus 1) and the bytes. The
// functions inside have none of their own (the same source as their parent). bcname: where that string is in s (its
// bytes from *at, *len of them, the dump going on at *end); 0 when s is too short or not of that shape
#define BCHEAD (sizeof LUA_SIGNATURE - 1 + 2 + 6 + 3 + sizeof(lua_Integer) + sizeof(lua_Number) + 1)
static int bcname(const char *s, size_t n, size_t *at, size_t *len, size_t *end) {
  size_t x = 0, i = BCHEAD;
  for (;;) {
    if (i >= n || x >> (8 * sizeof x - 8))
      return 0;
    unsigned char b = (unsigned char)s[i++];
    x = x << 7 | (b & 0x7f);
    if (b & 0x80)
      break;
  }
  if (!x || x - 1 > n - i)
    return 0;
  *at = i;
  *len = x - 1;
  *end = i + x - 1;
  return 1;
}
// the dump s under chunk name cn: s itself when that is its name already, else a copy with the name changed (*own,
// to free); 0 when it is not a dump of that shape or there is no memory (the text is compiled instead)
static const char *bcrename(const char *s, size_t *n, const char *cn, char **own) {
  size_t at, len, end, cl = strlen(cn);
  if (!bcname(s, *n, &at, &len, &end))
    return 0;
  if (len == cl && !memcmp(s + at, cn, cl))
    return s;
  unsigned char sz[16];
  int k = 0;
  for (size_t x = cl + 1; k == 0 || x; x >>= 7)
    sz[k++] = x & 0x7f;
  sz[0] |= 0x80;
  size_t m = BCHEAD + k + cl + (*n - end);
  char *b = malloc(m), *q = b;
  if (!b)
    return 0;
  memcpy(q, s, BCHEAD);
  q += BCHEAD;
  while (k)
    *q++ = (char)sz[--k];
  memcpy(q, cn, cl);
  q += cl;
  memcpy(q, s + end, *n - end);
  *own = b;
  *n = m;
  return b;
}
int vp_libcompile(lua_State *L, const char *p, const char *cn) {
  size_t n;
  char *own;
  const char *s = vp_libgetbc(p, &n, &own);
  char *ren = 0;
  if (s && !bcrename(s, &n, cn, &ren)) {
    free(own);
    s = 0;
  }
  if (s) {
    int r = luaL_loadbufferx(L, ren ? ren : s, n, cn, "b");
    free(ren);
    free(own);
    if (r == LUA_OK || r == LUA_ERRMEM)
      return r;
    lua_pop(L, 1);
  }
  s = vp_libget(p, &n, &own);
  if (!s)
    return LUA_ERRFILE;
  int r = luaL_loadbufferx(L, s, n, cn, "t");
  free(own);
  return r;
}
#if DSH_RELEASE
typedef struct {
  char b[BCHEAD];
  size_t n;
} Bchead;
static int bchead(lua_State *L, const void *p, size_t n, void *u) {
  (void)L;
  Bchead *h = u;
  size_t k = n < BCHEAD - h->n ? n : BCHEAD - h->n;
  memcpy(h->b + h->n, p, k);
  h->n += k;
  return 0;
}
#endif
// the bytecode of library file p as it is, for the boot state (core/vp.c loadboot): a malloc'd copy of a release
// build's, *n its length, when it is in this Lua's format (the header of a dump made here, as luaL_loadbufferx checks
// it) and named cn already; else 0 (the file is compiled, then dumped)
char *vp_libbootbc(const char *p, const char *cn, size_t *n) {
#if DSH_RELEASE
  char *own;
  const char *s = vp_libgetbc(p, n, &own);
  size_t at, len, end;
  if (!s || !bcname(s, *n, &at, &len, &end) || len != strlen(cn) || memcmp(s + at, cn, len)) {
    free(own);
    return 0;
  }
  Bchead h = {{0}, 0};
  lua_State *T = luaL_newstate();
  int same = T && luaL_loadstring(T, "") == LUA_OK && lua_dump(T, bchead, &h, 1) == 0 && h.n == BCHEAD &&
             !memcmp(h.b, s, BCHEAD - 1);
  if (T)
    lua_close(T);
  if (same && !own && (own = malloc(*n)))
    memcpy(own, s, *n);
  else if (!same) {
    free(own);
    own = 0;
  }
  return own;
#else
  (void)p;
  (void)cn;
  (void)n;
  return 0;
#endif
}
// vp.libdigest(path) -> the XXH64 of a release build's bytecode of a library file (16 hex digits), or nil (a
// development build, or no such file): what the compile cache keys a compiler by, without dumping what was loaded
unsigned long long ZSTD_XXH64(const void *, size_t, unsigned long long);
int vpl_libdigest(lua_State *L) {
  const char *p = ckstr(L, 1);
  size_t n;
  char *own;
  const char *s = vp_libgetbc(p, &n, &own);
  if (!s) {
    lua_pushnil(L);
    return 1;
  }
  char hex[17];
  snprintf(hex, sizeof hex, "%016llx", ZSTD_XXH64(s, n, 0));
  free(own);
  lua_pushstring(L, hex);
  return 1;
}
// vp.libload(path [, env]) -> what loadfile(path, "t", env) gives, for a library file
int vpl_libload(lua_State *L) {
  const char *p = ckstr(L, 1);
  int env = !lua_isnoneornil(L, 2);
  const char *cn = lua_pushfstring(L, "@%s", p);
  int r = vp_libcompile(L, p, cn);
  if (r == LUA_ERRFILE)
    return libfail(L, p);
  if (r != LUA_OK) {
    luaL_pushfail(L);
    lua_insert(L, -2);
    return 2;
  }
  if (env) {
    lua_pushvalue(L, 2);
    if (!lua_setupvalue(L, -2, 1))
      lua_pop(L, 1);
  }
  return 1;
}
// vp.liblist(dir) -> the names in a directory of the library (no order, no . or ..), or nil, message
int vpl_liblist(lua_State *L) {
  const char *d = ckstr(L, 1);
  int k = 0;
#if DSH_RELEASE
  char nm[PATH_MAX];
  int dir;
  if (libname(d, nm, sizeof nm, &dir)) {
    errno = ENOENT;
    return libfail(L, d);
  }
  if (libat(nm) >= 0) {
    errno = ENOTDIR;
    return libfail(L, d);
  }
  size_t l = strlen(nm);
  lua_newtable(L);
  for (unsigned i = 0; i < dsh_libcount; i++) {
    const char *q = LIBNAME(i);
    size_t ql = dsh_libindex[i].nlen;
    // (the bytecode of the files, mkembed.lua's \1bc/ names, is no directory of the library)
    if (q[0] == '\001')
      continue;
    if (l && (ql <= l + 1 || memcmp(q, nm, l) || q[l] != '/'))
      continue;
    if (l) {
      q += l + 1;
      ql -= l + 1;
    }
    const char *sl = memchr(q, '/', ql);
    // a subdirectory: its name once (its files are together, in byte order); not .., the way up to the scripts beside
    // lib
    if (sl) {
      ql = (size_t)(sl - q);
      if (ql == 2 && q[0] == '.' && q[1] == '.')
        continue;
      lua_rawgeti(L, -1, k);
      int dup = k && lua_rawlen(L, -1) == ql && !memcmp(lua_tostring(L, -1), q, ql);
      lua_pop(L, 1);
      if (dup)
        continue;
    }
    lua_pushlstring(L, q, ql);
    lua_rawseti(L, -2, ++k);
  }
  if (!k) {
    lua_pop(L, 1);
    errno = ENOENT;
    return libfail(L, d);
  }
#else
  char f[PATH_MAX];
  if (libpath(d, f, sizeof f))
    return libfail(L, d);
  Libheld *h = libhold(L);
  DIR *D = opendir(f);
  struct dirent *e;
  if (!D)
    return libfail(L, d);
  h->p = D;
  h->dir = 1;
  lua_newtable(L);
  while ((e = readdir(D)))
    if (strcmp(e->d_name, ".") && strcmp(e->d_name, "..")) {
      lua_pushstring(L, e->d_name);
      lua_rawseti(L, -2, ++k);
    }
  h->p = 0;
  closedir(D);
#endif
  return 1;
}
// vp.libhas(path) -> whether a library file is there (no read)
int vpl_libhas(lua_State *L) {
  lua_pushboolean(L, vp_libhas(ckstr(L, 1)));
  return 1;
}
// vp.libembedded() -> whether the library is the copy inside the binary (a release build)
int vpl_libembedded(lua_State *L) {
  lua_pushboolean(L, DSH_RELEASE);
  return 1;
}
// a whole regular file, or nothing (no memory for it: ENOMEM, not EIO)
char *vp_slurp(const char *p, size_t *n) {
  int fd = vp_ownobj(open(p, O_RDONLY | O_CLOEXEC | O_NONBLOCK));
  struct stat s;
  if (fd < 0)
    return 0;
  if (fstat(fd, &s) || !S_ISREG(s.st_mode)) {
    close(fd);
    errno = EINVAL;
    return 0;
  }
  char *b = malloc((size_t)s.st_size + 1);
  size_t k = 0;
  ssize_t r = 0;
  if (b)
    while (k < (size_t)s.st_size && ((r = read(fd, b + k, s.st_size - k)) > 0 || (r < 0 && errno == EINTR)))
      if (r > 0)
        k += r;
  int e = errno;
  close(fd);
  if (!b || k != (size_t)s.st_size) {
    free(b);
    errno = !b ? ENOMEM : r < 0 ? e : EIO;
    return 0;
  }
  *n = k;
  return b;
}
