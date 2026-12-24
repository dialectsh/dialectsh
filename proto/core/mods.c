// mods.c - registers the C Lua modules of the CLI utilities (package.preload), called from mkstate.
// SPDX-License-Identifier: MIT
#include "lua.h"
#include "lauxlib.h"
int luaopen_pcre(lua_State *);
int luaopen_dfs(lua_State *);
int luaopen_jqmath(lua_State *);
int luaopen_dtty(lua_State *);
int luaopen_dsql(lua_State *);
int luaopen_dgz(lua_State *);
int luaopen_dzs(lua_State *);
int luaopen_dgzc(lua_State *);
int luaopen_dbz2(lua_State *);
int luaopen_dsort(lua_State *);
int luaopen_dhash(lua_State *);
int luaopen_dhttp(lua_State *);
int luaopen_dtranslit(lua_State *);
// build switches DSH_ZSTD=0, DSH_SQLITE=0 leave a library out; its module then fails with this message
#ifndef DSH_ZSTD
#define DSH_ZSTD 1
#endif
#ifndef DSH_SQLITE
#define DSH_SQLITE 1
#endif
#ifndef DSH_HTTP
#define DSH_HTTP 1
#endif
#if !DSH_ZSTD || !DSH_SQLITE || !DSH_HTTP
static int nomod(lua_State *L) {
  return luaL_error(L, "%s: this dsh was built without it (%s=0)", lua_tostring(L, lua_upvalueindex(1)),
                    lua_tostring(L, lua_upvalueindex(2)));
}
static void without(lua_State *L, const char *mod, const char *lib, const char *sw) {
  lua_pushstring(L, lib);
  lua_pushstring(L, sw);
  lua_pushcclosure(L, nomod, 2);
  lua_setfield(L, -2, mod);
}
#endif
void dsh_mods_open(lua_State *L) {
  luaL_getsubtable(L, LUA_REGISTRYINDEX, LUA_PRELOAD_TABLE);
  lua_pushcfunction(L, luaopen_pcre);
  lua_setfield(L, -2, "pcre");
  lua_pushcfunction(L, luaopen_jqmath);
  lua_setfield(L, -2, "jqmath");
  lua_pushcfunction(L, luaopen_dfs);
  lua_setfield(L, -2, "dfs");
  lua_pushcfunction(L, luaopen_dtty);
  lua_setfield(L, -2, "dtty");
  lua_pushcfunction(L, luaopen_dgz);
  lua_setfield(L, -2, "dgz");
  lua_pushcfunction(L, luaopen_dgzc);
  lua_setfield(L, -2, "dgzc");
  lua_pushcfunction(L, luaopen_dbz2);
  lua_setfield(L, -2, "dbz2");
  lua_pushcfunction(L, luaopen_dsort);
  lua_setfield(L, -2, "dsort");
  lua_pushcfunction(L, luaopen_dhash);
  lua_setfield(L, -2, "dhash");
  lua_pushcfunction(L, luaopen_dtranslit);
  lua_setfield(L, -2, "dtranslit");
#if DSH_HTTP
  lua_pushcfunction(L, luaopen_dhttp);
  lua_setfield(L, -2, "dhttp");
#else
  without(L, "dhttp", "HTTP (curl and TLS)", "DSH_HTTP");
#endif
#if DSH_ZSTD
  lua_pushcfunction(L, luaopen_dzs);
  lua_setfield(L, -2, "dzs");
#else
  without(L, "dzs", "zstd compression", "DSH_ZSTD");
#endif
#if DSH_SQLITE
  lua_pushcfunction(L, luaopen_dsql);
  lua_setfield(L, -2, "dsql");
#else
  without(L, "dsql", "SQLite (sql { })", "DSH_SQLITE");
#endif
  lua_pop(L, 1);
#ifndef DSH_EMBED
#define DSH_EMBED 1
#endif
  lua_pushboolean(L, DSH_EMBED);
  lua_setglobal(L, "DSH_EMBED"); // build switch DSH_EMBED=0: shipped utilities run only as children
#ifndef DSH_CHILD
#define DSH_CHILD 1
#endif
  lua_pushboolean(L, DSH_CHILD);
  lua_setglobal(L, "DSH_CHILD"); // build switch DSH_CHILD=0: shipped utilities run only in-process
}
// libc heap for the third-party libraries (their malloc is renamed to these; the build gate keeps them off the shim)
#include <stdlib.h>
#undef malloc
void *dsh_xmalloc(size_t n) {
  return malloc(n);
}
void dsh_xfree(void *p) {
  free(p);
}
void *dsh_xcalloc(size_t a, size_t b) {
  return calloc(a, b);
}
void *dsh_xrealloc(void *p, size_t n) {
  return realloc(p, n);
}
#include <string.h>
char *dsh_xstrdup(const char *s) {
  return strdup(s);
}

// io.open: close-on-exec, so a file a script has open does not reach the commands it starts
#include <stdio.h>
#include <string.h>
#undef fopen
#include <fcntl.h>
FILE *dsh_tmpfile(void) {
  FILE *f = tmpfile();
  if (f)
    fcntl(fileno(f), F_SETFD, FD_CLOEXEC);
  return f;
}
#include <errno.h>
int vp_isown(int fd); // core/vp.c: a runtime-owned object (the strand count page) is never opened by a path
FILE *dsh_fopen(const char *p, const char *m) {
  char b[16];
  if (strlen(m) > 12)
    return 0;
  strcat(strcpy(b, m), "e");
  FILE *f = fopen(p, b);
  if (f && vp_isown(fileno(f))) {
    fclose(f);
    errno = EACCES;
    return 0;
  }
  return f;
}
// luaL_loadfilex reads a binary chunk's file from its start again, by name: it may lead elsewhere by then
FILE *dsh_freopen(const char *p, const char *m, FILE *f) {
  fclose(f);
  return dsh_fopen(p, m);
}
// Lua's math library, every state's: lmathlib.c's own (renamed by
// core/crmath.h) plus math.cbrt, CORE-MATH's correctly rounded cube root (the C library's in a build without
// CORE-MATH), and math.atan(y) by atan, not lmathlib's atan2(y, 1): the same correctly rounded result, from the
// function it names
int dsh_lmathlib_open(lua_State *L);
#if DSH_CRMATH
double cr_cbrt(double), cr_atan(double), cr_atan2(double, double);
#else
// the C library's is not correctly rounded (glibc's cbrt(27) is 3.0000000000000004): exact cubes are kept whole
#include <math.h>
static double cr_cbrt(double x) {
  double r = cbrt(x), k = nearbyint(r);
  return k * k * k == x ? k : r;
}
#define cr_atan atan
#define cr_atan2 atan2
#endif
static int math_cbrt(lua_State *L) {
  lua_pushnumber(L, cr_cbrt(luaL_checknumber(L, 1)));
  return 1;
}
static int math_atan(lua_State *L) {
  lua_Number y = luaL_checknumber(L, 1);
  lua_pushnumber(L, lua_isnoneornil(L, 2) ? cr_atan(y) : cr_atan2(y, luaL_checknumber(L, 2)));
  return 1;
}
LUAMOD_API int luaopen_math(lua_State *L) {
  dsh_lmathlib_open(L);
  lua_pushcfunction(L, math_cbrt);
  lua_setfield(L, -2, "cbrt");
  lua_pushcfunction(L, math_atan);
  lua_setfield(L, -2, "atan");
  if (lua_getfield(L, -1, "atan2") != LUA_TNIL) {
    lua_pushcfunction(L, math_atan);
    lua_setfield(L, -3, "atan2");
  }
  lua_pop(L, 1);
  return 1;
}
