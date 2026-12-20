// SPDX-License-Identifier: MIT
// vp_match.c - the patterns of core/vp.c's Lua module: vp.fnmatch (bash's flags, extended patterns), vp.regex (POSIX
// extended, through vp_regcomp: the vendored engine, owned by the strand) and vp.glob, each optionally in the C
// locale, where a byte is a character (registered in core/vp.c, table F). MIT
#include <errno.h>
#include <limits.h>
#include <locale.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <fnmatch.h>
#include <regex.h>
#include "vp.h"
#include "lua.h"
#include "lauxlib.h"
#include "vp_int.h"
// extended patterns: dsh's own matcher (pmatch.c) takes every pattern with a ?( *( +( @( !( group: glibc's fnmatch
// recurses for each character such a group takes and overflows the stack on a long string. The C library's fnmatch
// takes the rest; with a C library without FNM_EXTMATCH, or -DDSH_OWN_FNMATCH=1, pmatch.c takes all
#include "pmatch.h"
#define FNM_EXT DSH_FNM_EXTMATCH
#if defined(FNM_EXTMATCH) && !DSH_OWN_FNMATCH
static int hasgroup(const char *p) {
  for (; *p; p++)
    if (p[1] == '(' && (*p == '?' || *p == '*' || *p == '+' || *p == '@' || *p == '!'))
      return 1;
  return 0;
}
static int pmatch(const char *p, const char *s, int fl) {
  if ((fl & FNM_EXT) && hasgroup(p))
    return dsh_fnmatch(p, s, fl);
  return fnmatch(p, s, (fl & FNM_EXT ? FNM_EXTMATCH : 0) | (fl & ~FNM_EXT));
}
#else
#define pmatch dsh_fnmatch
#endif
/* flags (bash): e extended patterns, i case-insensitive, p a leading dot must match explicitly, / slashes match only
 * slashes */
static int fnflags(const char *f) {
  int r = 0;
  for (; f && *f; f++) {
    if (*f == 'e')
      r |= FNM_EXT;
    else if (*f == 'i')
      r |= FNM_CASEFOLD;
    else if (*f == 'p')
      r |= FNM_PERIOD;
    else if (*f == '/')
      r |= FNM_PATHNAME;
  }
  return r;
}
// a pattern that ends in a lone backslash: it matches a backslash (bash; fnmatch(3) would match nothing)
// flag c: the call runs in the C locale (a byte is a character: a script whose locale is not a UTF-8 one); this
// thread's ctype is C.UTF-8 otherwise (vp_ctype)
static locale_t bytloc;
static void mkbyt(void) {
  bytloc = newlocale(LC_CTYPE_MASK, "C", 0);
}
static locale_t bytes_on(const char *f) {
  if (!f || !strchr(f, 'c'))
    return 0;
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  pthread_once(&once, mkbyt);
  return bytloc ? uselocale(bytloc) : 0;
}
// the answer, or the error of a pattern too deep or too costly for dsh's matcher (never a quiet "no match"): raised,
// or with flag E returned as nil and the message
static int fnresult(lua_State *L, int r, const char *fs) {
  if (r < 0 && strchr(fs, 'E')) {
    lua_pushnil(L);
    lua_pushstring(L, dsh_fnmatch_why());
    return 2;
  }
  if (r < 0)
    return luaL_error(L, "%s", dsh_fnmatch_why());
  lua_pushboolean(L, !r);
  return 1;
}
int vpl_fnmatch(lua_State *L) {
  size_t n;
  const char *p = luaL_checklstring(L, 1, &n);
  size_t k = 0;
  while (k < n && p[n - 1 - k] == '\\')
    k++;
  const char *fs = luaL_optstring(L, 3, "");
  int fl = fnflags(fs);
  const char *s = ckstr(L, 2);
  locale_t old = bytes_on(fs);
  if (k % 2 && !(fl & FNM_NOESCAPE)) {
    char *q = malloc(n + 2);
    if (!q) {
      if (old)
        uselocale(old);
      return luaL_error(L, "out of memory");
    }
    memcpy(q, p, n);
    q[n] = '\\';
    q[n + 1] = 0;
    int r = pmatch(q, s, fl);
    free(q);
    if (old)
      uselocale(old);
    return fnresult(L, r, fs);
  }
  int r = pmatch(p, s, fl);
  if (old)
    uselocale(old);
  return fnresult(L, r, fs);
}
/* POSIX extended regex: regex(pattern,subject[,icase]) -> {[0]=whole,[1]=group...} | false | nil,error */
// regex(pattern, string, icase, flags): flags "c" matches bytes (the script's locale is not a multibyte one)
/* (5th: the shell's LC_CTYPE locale name, which its variables name and the process never set: one process) */
int vpl_regex(lua_State *L) {
  size_t sl;
  const char *p = ckstr(L, 1), *s = luaL_checklstring(L, 2, &sl);
  locale_t old = bytes_on(luaL_optstring(L, 4, ""));
  locale_t nl = 0;
  /* the script's locale for it: characters and classes from 5 (LC_CTYPE); 6 (LC_COLLATE) is set up too, though the
     vendored regex orders ranges by code point and takes an equivalence class as its one character, on every C library
   */
  if (!old && (lua_isstring(L, 5) || lua_isstring(L, 6))) {
    locale_t b = duplocale(LC_GLOBAL_LOCALE);
    if (b && lua_isstring(L, 5)) {
      locale_t t = newlocale(LC_CTYPE_MASK, lua_tostring(L, 5), b);
      if (t)
        b = t;
    }
    if (b && lua_isstring(L, 6)) {
      locale_t t = newlocale(LC_COLLATE_MASK, lua_tostring(L, 6), b);
      if (t)
        b = t;
    }
    if (b) {
      nl = b;
      old = uselocale(nl);
    }
  }
  regex_t re;
  int r = vp_regcomp(&re, p, REG_EXTENDED | (lua_toboolean(L, 3) ? REG_ICASE : 0));
  if (r) {
    char b[256];
    regerror(r, &re, b, sizeof b);
    if (old)
      uselocale(old);
    if (nl)
      freelocale(nl);
    lua_pushnil(L);
    lua_pushstring(L, b);
    return 2;
  }
  regmatch_t m[100];
  size_t n = re.re_nsub + 1;
  if (n > 100)
    n = 100;
  r = regexec(&re, s, n, m, 0);
  if (old)
    uselocale(old);
  if (nl)
    freelocale(nl);
  if (r == REG_NOMATCH) {
    vp_regfree(&re);
    lua_pushboolean(L, 0);
    return 1;
  }
  if (r) {
    char b[256];
    regerror(r, &re, b, sizeof b);
    vp_regfree(&re);
    lua_pushnil(L);
    lua_pushstring(L, b);
    return 2;
  } /* REG_ESPACE: a back-reference backtracked too long */
  lua_newtable(L);
  for (size_t i = 0; i < n; i++) {
    if (m[i].rm_so < 0)
      lua_pushboolean(L, 0);
    else
      lua_pushlstring(L, s + m[i].rm_so, (size_t)(m[i].rm_eo - m[i].rm_so));
    lua_rawseti(L, -2, (lua_Integer)i);
  }
  /* second result: where each group is, byte offsets start (from 1) and end, 2i+1 and 2i+2; -1 for a group not taking
   * part (zsh's $MBEGIN, $mend) */
  lua_newtable(L);
  for (size_t i = 0; i < n; i++) {
    lua_pushinteger(L, m[i].rm_so < 0 ? -1 : (lua_Integer)m[i].rm_so + 1);
    lua_rawseti(L, -2, (lua_Integer)(2 * i + 1));
    lua_pushinteger(L, m[i].rm_so < 0 ? -1 : (lua_Integer)m[i].rm_eo);
    lua_rawseti(L, -2, (lua_Integer)(2 * i + 2));
  }
  vp_regfree(&re);
  return 2;
}
int vpl_glob(lua_State *L) {
  glob_t g;
  const char *f = luaL_optstring(L, 2, ""), *p0 = ckstr(L, 1);
  char vb[PATH_MAX];
  size_t k = 0;
  const char *p = vp_vproc(p0, vb, &k);
  size_t ok0 = p != p0 ? (p0[1] == 'd' ? 7 : strcspn(p0 + 6, "/") + 6) : 0; // original /dev/fd or /proc prefix
  locale_t old = bytes_on(f);
  int r = glob(p, strchr(f, '.') ? GLOB_PERIOD : 0, 0, &g);
  if (old)
    uselocale(old);
  lua_newtable(L);
  if (!r) {
    for (size_t i = 0; i < g.gl_pathc; i++) {
      const char *x = g.gl_pathv[i];
      if (ok0 && strlen(x) >= k) {
        lua_pushlstring(L, p0, ok0);
        lua_pushstring(L, x + k);
        lua_concat(L, 2);
      } else
        lua_pushstring(L, x);
      lua_rawseti(L, -2, i + 1);
    }
    globfree(&g);
  }
  return 1;
}
