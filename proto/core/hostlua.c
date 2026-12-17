// SPDX-License-Identifier: MIT
/* hostlua.c: main of the plain Lua that build.sh compiles first (stage 0) to run its build steps (core/mk*.lua,
 * core/files.lua, core/gate.lua). It is the vendored Lua plus a small `fs` table: mkdir, dir, type, link, mode, chmod,
 * a `zlib` table (the vendored zlib, compiled in with it): compress, uncompress, and a `zstd` table (the vendored zstd
 * with its dictionary builder, also compiled in here only): train, compress, decompress, for the embedded library
 * (core/mkembed.lua). With it the build needs only a C compiler and a POSIX sh: no mkdir, cp, rm, ln, sed, awk,
 * readelf, nm or gzip. usage: hostlua SCRIPT [ARG...]; the script sees arg[0] = SCRIPT and arg[1..]. MIT, like Lua. */
#include <dirent.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "zlib.h"
#define ZSTD_STATIC_LINKING_ONLY
#define ZDICT_STATIC_LINKING_ONLY
#include "zstd.h"
#include "zdict.h"

static int fail(lua_State *L, const char *p) {
  luaL_pushfail(L);
  lua_pushfstring(L, "%s: %s", p, strerror(errno));
  return 2;
}
/* fs.mkdir(path): true, also when a directory is there already */
static int fs_mkdir(lua_State *L) {
  const char *p = luaL_checkstring(L, 1);
  struct stat st;
  if (mkdir(p, 0777) == 0 || (errno == EEXIST && stat(p, &st) == 0 && S_ISDIR(st.st_mode))) {
    lua_pushboolean(L, 1);
    return 1;
  }
  return fail(L, p);
}
/* fs.dir(path): a list of the names in a directory, without . and .., in no order */
static int fs_dir(lua_State *L) {
  const char *p = luaL_checkstring(L, 1);
  DIR *d = opendir(p);
  struct dirent *e;
  int n = 0;
  if (!d)
    return fail(L, p);
  lua_newtable(L);
  while ((e = readdir(d))) {
    if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, ".."))
      continue;
    lua_pushstring(L, e->d_name);
    lua_rawseti(L, -2, ++n);
  }
  closedir(d);
  return 1;
}
/* fs.type(path): "file", "dir", "link" or "other" (lstat: links are not followed), or nil when missing */
static int fs_type(lua_State *L) {
  struct stat st;
  const char *p = luaL_checkstring(L, 1);
  if (lstat(p, &st) != 0)
    return fail(L, p);
  lua_pushstring(L, S_ISREG(st.st_mode)   ? "file"
                    : S_ISDIR(st.st_mode) ? "dir"
                    : S_ISLNK(st.st_mode) ? "link"
                                          : "other");
  return 1;
}
/* fs.link(old, new): a hard link */
static int fs_link(lua_State *L) {
  const char *a = luaL_checkstring(L, 1), *b = luaL_checkstring(L, 2);
  if (link(a, b) != 0)
    return fail(L, b);
  lua_pushboolean(L, 1);
  return 1;
}
/* fs.mode(path): the permission bits; fs.chmod(path, bits) */
static int fs_mode(lua_State *L) {
  struct stat st;
  const char *p = luaL_checkstring(L, 1);
  if (stat(p, &st) != 0)
    return fail(L, p);
  lua_pushinteger(L, st.st_mode & 07777);
  return 1;
}
static int fs_chmod(lua_State *L) {
  const char *p = luaL_checkstring(L, 1);
  if (chmod(p, (mode_t)luaL_checkinteger(L, 2)) != 0)
    return fail(L, p);
  lua_pushboolean(L, 1);
  return 1;
}
static const luaL_Reg fs[] = {{"mkdir", fs_mkdir}, {"dir", fs_dir},     {"type", fs_type}, {"link", fs_link},
                              {"mode", fs_mode},   {"chmod", fs_chmod}, {NULL, NULL}};

/* zlib.compress(s, level): s as one zlib stream (compress2) */
static int z_compress(lua_State *L) {
  size_t n;
  const char *s = luaL_checklstring(L, 1, &n);
  int lv = (int)luaL_optinteger(L, 2, 9);
  /* zlib counts in uLong (32 bits on some hosts): a length it cannot hold, or whose bound would wrap, is refused */
  luaL_argcheck(L, n <= (uLong)-1 / 2, 1, "too long for zlib");
  uLongf k = compressBound((uLong)n);
  luaL_Buffer b;
  Bytef *o = (Bytef *)luaL_buffinitsize(L, &b, k);
  int r = compress2(o, &k, (const Bytef *)s, (uLong)n, lv);
  if (r != Z_OK)
    return luaL_error(L, "zlib.compress: error %d", r);
  luaL_pushresultsize(&b, k);
  return 1;
}
/* zlib.uncompress(s, n): the n bytes a zlib stream holds, or an error */
static int z_uncompress(lua_State *L) {
  size_t n;
  const char *s = luaL_checklstring(L, 1, &n);
  lua_Integer w = luaL_checkinteger(L, 2);
  /* the buffer is n + 1 bytes: a negative n or one at uLong's end would wrap it to nothing */
  luaL_argcheck(L, w >= 0 && (lua_Unsigned)w < (uLong)-1 && n <= (uLong)-1, 2, "bad length");
  uLongf k = (uLongf)w;
  luaL_Buffer b;
  Bytef *o = (Bytef *)luaL_buffinitsize(L, &b, (size_t)k + 1);
  int r = uncompress(o, &k, (const Bytef *)s, (uLong)n);
  if (r != Z_OK)
    return luaL_error(L, "zlib.uncompress: error %d", r);
  if (k != (uLongf)w)
    return luaL_error(L, "zlib.uncompress: %I bytes, not %I", (lua_Integer)k, w);
  luaL_pushresultsize(&b, k);
  return 1;
}
static const luaL_Reg zl[] = {{"compress", z_compress}, {"uncompress", z_uncompress}, {NULL, NULL}};

/* zstd.train(samples, capacity, level [, k, d]): a dictionary of at most capacity bytes trained (COVER, one thread, so
 * the same samples give the same bytes) on a list of strings, its entropy tables made for compression level level.
 * k and d fixed, or 0 (the default) to let it search */
static int zs_train(lua_State *L) {
  size_t cap = (size_t)luaL_checkinteger(L, 2), tot = 0, at = 0;
  int lv = (int)luaL_checkinteger(L, 3);
  unsigned k = (unsigned)luaL_optinteger(L, 4, 0), d = (unsigned)luaL_optinteger(L, 5, 0), n, i;
  luaL_checktype(L, 1, LUA_TTABLE);
  n = (unsigned)lua_rawlen(L, 1);
  for (i = 1; i <= n; i++) {
    size_t l;
    lua_rawgeti(L, 1, i);
    luaL_checklstring(L, -1, &l);
    tot += l;
    lua_pop(L, 1);
  }
  size_t *sz = lua_newuserdatauv(L, (n + 1) * sizeof *sz, 0);
  char *all = lua_newuserdatauv(L, tot + 1, 0);
  for (i = 1; i <= n; i++) {
    size_t l;
    const char *s;
    lua_rawgeti(L, 1, i);
    s = lua_tolstring(L, -1, &l);
    memcpy(all + at, s, l);
    at += l;
    sz[i - 1] = l;
    lua_pop(L, 1);
  }
  luaL_Buffer b;
  char *o = luaL_buffinitsize(L, &b, cap);
  ZDICT_cover_params_t p;
  size_t r;
  memset(&p, 0, sizeof p);
  p.k = k;
  p.d = d;
  p.nbThreads = 1;
  p.zParams.compressionLevel = lv;
  r = k ? ZDICT_trainFromBuffer_cover(o, cap, all, sz, n, p)
        : ZDICT_optimizeTrainFromBuffer_cover(o, cap, all, sz, n, &p);
  if (ZDICT_isError(r))
    return luaL_error(L, "zstd.train: %s", ZDICT_getErrorName(r));
  luaL_pushresultsize(&b, r);
  lua_pushinteger(L, p.k);
  lua_pushinteger(L, p.d);
  return 3;
}
/* zstd.compress(s, level [, dict]): s as one zstd frame (content size in it, no checksum, no dictionary ID) */
static int zs_compress(lua_State *L) {
  size_t n, dn = 0;
  const char *s = luaL_checklstring(L, 1, &n), *dict = luaL_optlstring(L, 3, NULL, &dn);
  int lv = (int)luaL_checkinteger(L, 2);
  ZSTD_CCtx *c = ZSTD_createCCtx();
  size_t r;
  if (!c)
    return luaL_error(L, "zstd.compress: out of memory");
  ZSTD_CCtx_setParameter(c, ZSTD_c_compressionLevel, lv);
  ZSTD_CCtx_setParameter(c, ZSTD_c_dictIDFlag, 0);
  r = dict ? ZSTD_CCtx_loadDictionary(c, dict, dn) : 0;
  if (!ZSTD_isError(r)) {
    size_t k = ZSTD_compressBound(n);
    luaL_Buffer b;
    char *o = luaL_buffinitsize(L, &b, k);
    r = ZSTD_compress2(c, o, k, s, n);
    if (!ZSTD_isError(r)) {
      ZSTD_freeCCtx(c);
      luaL_pushresultsize(&b, r);
      return 1;
    }
  }
  ZSTD_freeCCtx(c);
  return luaL_error(L, "zstd.compress: %s", ZSTD_getErrorName(r));
}
/* zstd.decompress(s, n [, dict]): the n bytes one zstd frame holds, or an error */
static int zs_decompress(lua_State *L) {
  size_t m, dn = 0;
  const char *s = luaL_checklstring(L, 1, &m), *dict = luaL_optlstring(L, 3, NULL, &dn);
  lua_Integer w = luaL_checkinteger(L, 2);
  ZSTD_DCtx *d;
  size_t r;
  luaL_argcheck(L, w >= 0 && (lua_Unsigned)w < (size_t)-1 / 2, 2, "bad length");
  d = ZSTD_createDCtx();
  if (!d)
    return luaL_error(L, "zstd.decompress: out of memory");
  luaL_Buffer b;
  char *o = luaL_buffinitsize(L, &b, (size_t)w + 1);
  r = ZSTD_decompress_usingDict(d, o, (size_t)w + 1, s, m, dict, dn);
  ZSTD_freeDCtx(d);
  if (ZSTD_isError(r))
    return luaL_error(L, "zstd.decompress: %s", ZSTD_getErrorName(r));
  if (r != (size_t)w)
    return luaL_error(L, "zstd.decompress: %I bytes, not %I", (lua_Integer)r, w);
  luaL_pushresultsize(&b, r);
  return 1;
}
static const luaL_Reg zs[] = {
    {"train", zs_train}, {"compress", zs_compress}, {"decompress", zs_decompress}, {NULL, NULL}};

static int run(lua_State *L) {
  int argc = (int)lua_tointeger(L, 1), i;
  char **argv = lua_touserdata(L, 2);
  luaL_openlibs(L);
  luaL_newlib(L, fs);
  lua_setglobal(L, "fs");
  luaL_newlib(L, zl);
  lua_setglobal(L, "zlib");
  luaL_newlib(L, zs);
  lua_setglobal(L, "zstd");
  lua_createtable(L, argc, 1);
  for (i = 1; i < argc; i++) {
    lua_pushstring(L, argv[i]);
    lua_rawseti(L, -2, i - 1);
  }
  lua_setglobal(L, "arg");
  if (luaL_loadfile(L, argv[1]) != LUA_OK)
    return lua_error(L);
  luaL_checkstack(L, argc, "too many arguments");
  for (i = 2; i < argc; i++)
    lua_pushstring(L, argv[i]);
  lua_call(L, argc - 2, 0);
  return 0;
}
static int traceback(lua_State *L) {
  luaL_traceback(L, L, lua_tostring(L, 1), 1);
  return 1;
}
int main(int argc, char **argv) {
  lua_State *L = luaL_newstate();
  int rc;
  if (argc < 2) {
    fputs("usage: hostlua SCRIPT [ARG...]\n", stderr);
    return 2;
  }
  if (!L) {
    fputs("hostlua: out of memory\n", stderr);
    return 1;
  }
  lua_pushcfunction(L, traceback);
  lua_pushcfunction(L, run);
  lua_pushinteger(L, argc);
  lua_pushlightuserdata(L, argv);
  rc = lua_pcall(L, 2, 0, 1);
  if (rc != LUA_OK)
    fprintf(stderr, "hostlua: %s\n", lua_tostring(L, -1));
  lua_close(L);
  return rc == LUA_OK ? 0 : 1;
}
