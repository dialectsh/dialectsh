// SPDX-License-Identifier: MIT
// vp_locale.c - the locales of core/vp.c: the character type of utilities (vp_ctype), the per-process cache of named
// locales (lcache) with its lock, and the vp module's functions that format, compare or convert under a named locale
// (strftime, cfmt, ldfmt, radix, wprint, coll, ctype, codeset, wcase; registered in core/vp.c, table F). MIT
#include <errno.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <stdio.h>
#include <time.h>
#include <locale.h>
#include <langinfo.h>
#include <limits.h>
#include <wchar.h>
#include <wctype.h>
#include "vp.h"
#include "compat.h"
#include "lua.h"
#include "lauxlib.h"
#include "vp_int.h"
// the character type locale of utilities: C.UTF-8 when the command's environment names a UTF-8 locale
// (LC_ALL, else LC_CTYPE, else LANG), else C, where a byte is a character (GNU tools under LC_ALL=C); one
// immutable object of each for all threads
static locale_t cloc, cbytes;
static void mkcloc(void) {
  cloc = newlocale(LC_CTYPE_MASK, "C.UTF-8", 0);
  cbytes = newlocale(LC_CTYPE_MASK, "C", 0);
}
static locale_t tblocale(const char *n);
static pthread_once_t ctype_once = PTHREAD_ONCE_INIT;
// awk -b requests byte classification without changing the environment.
void vp_ctype_bytes(void) {
  pthread_once(&ctype_once, mkcloc);
  if (cbytes)
    uselocale(cbytes);
}
void vp_ctype(void) {
  pthread_once(&ctype_once, mkcloc);
  const char *n = vp_getenv("LC_ALL");
  if (!n || !*n)
    n = vp_getenv("LC_CTYPE");
  if (!n || !*n)
    n = vp_getenv("LANG");
  int utf = 0;
  if (n && *n && strcmp(n, "C") && strcmp(n, "POSIX")) {
    locale_t x = tblocale(n);
    const char *cs = x ? nl_langinfo_l(CODESET, x) : 0;
    utf = cs && (!strcasecmp(cs, "UTF-8") || !strcasecmp(cs, "UTF8"));
  }
  locale_t l = utf ? cloc : cbytes;
  if (l)
    uselocale(l);
}
/* vp.ctype([name]): set LC_CTYPE only (from the environment when name is absent); returns the locale in force */
// codeset(name): the character set of an installed locale (nil: no such locale)
int vpl_codeset(lua_State *L) {
  locale_t l = newlocale(LC_CTYPE_MASK, ckstr(L, 1), (locale_t)0);
  if (!l) {
    lua_pushnil(L);
    return 1;
  }
  const char *c = nl_langinfo_l(CODESET, l);
  lua_pushstring(L, c ? c : "");
  freelocale(l);
  return 1;
}
// (the process's locale: each strand's shell asks at its start, so the same name is set once, under ctmu, and only
// asked about after; the name is copied before the lock goes, as another call may change what setlocale returned)
static pthread_mutex_t ctmu = PTHREAD_MUTEX_INITIALIZER;
int vpl_ctype(lua_State *L) {
  const char *n = luaL_optstring(L, 1, "");
  static char last[256];
  static int done;
  char o[256];
  pthread_mutex_lock(&ctmu);
  const char *r = 0;
  if (!done || strcmp(last, n)) {
    r = setlocale(LC_CTYPE, n);
    if (r && strlen(n) < sizeof last) {
      done = 1;
      strcpy(last, n);
    }
  }
  if (!r)
    r = setlocale(LC_CTYPE, NULL);
  snprintf(o, sizeof o, "%s", r ? r : "C");
  pthread_mutex_unlock(&ctmu);
  lua_pushstring(L, o);
  return 1;
}
/* vp.coll(a,b,locale): strcoll under the named collation; <0, 0, >0 */
// a utility's name order: strcoll under the collating locale its environment names; byte order under C/POSIX
// locales by categories and name, made once per process and kept: a locale_t is only read, so every strand shares it
// (one cached per thread was lost with the thread: a few hundred bytes per strand that formatted or compared). Past
// the table's 32 a thread keeps its last one, freed when it needs another
static struct {
  int mask;
  char nm[128];
  locale_t x;
} lctab[32];
static pthread_mutex_t tblmu = PTHREAD_MUTEX_INITIALIZER;
static locale_t lcache(int mask, const char *n) {
  if (strlen(n) >= sizeof lctab[0].nm)
    return 0;
  locale_t x = 0;
  pthread_mutex_lock(&tblmu);
  int i = 0;
  for (; i < 32 && lctab[i].x; i++)
    if (lctab[i].mask == mask && !strcmp(lctab[i].nm, n)) {
      x = lctab[i].x;
      break;
    }
  if (!x && i < 32) {
    x = newlocale(mask, n, (locale_t)0);
    if (x) {
      lctab[i].mask = mask;
      strcpy(lctab[i].nm, n);
      lctab[i].x = x;
    }
  }
  pthread_mutex_unlock(&tblmu);
  if (x || i < 32)
    return x;
  static _Thread_local locale_t tl;
  static _Thread_local int tlm;
  static _Thread_local char tln[128];
  if (tl && tlm == mask && !strcmp(tln, n))
    return tl;
  x = newlocale(mask, n, (locale_t)0);
  if (x) {
    if (tl)
      freelocale(tl);
    tl = x;
    tlm = mask;
    strcpy(tln, n);
  }
  return x;
}
static locale_t tblocale(const char *n) {
  return lcache(LC_COLLATE_MASK | LC_CTYPE_MASK, n);
}
/* vp.wcase(s, "u"|"l"|"t" [, locale]): upper, lower or toggled case of each character under that locale's LC_CTYPE
 * (else the process's); bytes that are no character stay */
int vpl_wcase(lua_State *L) {
  size_t n;
  const char *s = luaL_checklstring(L, 1, &n);
  int m = *luaL_checkstring(L, 2);
  const char *ln = luaL_optstring(L, 3, 0);
  locale_t x = ln && *ln ? tblocale(ln) : 0, old = x ? uselocale(x) : 0;
  luaL_Buffer b;
  luaL_buffinit(L, &b);
  mbstate_t st;
  memset(&st, 0, sizeof st);
  size_t i = 0;
  while (i < n) {
    wchar_t w;
    size_t k = mbrtowc(&w, s + i, n - i, &st);
    if (k == (size_t)-1 || k == (size_t)-2 || k == 0) {
      luaL_addchar(&b, s[i]);
      i++;
      memset(&st, 0, sizeof st);
      continue;
    }
    wint_t c = m == 'u' ? towupper(w) : m == 'l' ? towlower(w) : (iswupper(w) ? towlower(w) : towupper(w));
    char o[MB_LEN_MAX];
    mbstate_t so;
    memset(&so, 0, sizeof so);
    size_t e = wcrtomb(o, (wchar_t)c, &so);
    if (e == (size_t)-1)
      luaL_addlstring(&b, s + i, k);
    else
      luaL_addlstring(&b, o, e);
    i += k;
  }
  if (x)
    uselocale(old);
  luaL_pushresult(&b);
  return 1;
}
int tb_collate(const char *a, const char *b) {
  const char *n = vp_getenv("LC_ALL");
  if (!n || !*n)
    n = vp_getenv("LC_COLLATE");
  if (!n || !*n)
    n = vp_getenv("LANG");
  if (!n || !*n || !strcmp(n, "C") || !strcmp(n, "POSIX") || !strncmp(n, "C.", 2))
    return strcmp(a, b);
  locale_t x = tblocale(n);
  if (!x)
    return strcmp(a, b);
  int r = strcoll_l(a, b, x);
  return r ? r : strcmp(a, b);
}
int vpl_coll(lua_State *L) {
  const char *a = luaL_checkstring(L, 1), *b = luaL_checkstring(L, 2), *n = luaL_optstring(L, 3, "C");
  locale_t x = tblocale(n);
  if (!x) {
    lua_pushinteger(L, strcmp(a, b));
    return 1;
  }
  lua_pushinteger(L, strcoll_l(a, b, x));
  return 1;
}
/* vp.strftime(fmt,t[,zone[,locale]]): C strftime in local time (bash's %(fmt)T: every specifier the C library knows);
   with a zone (a TZ value, or false for TZ unset) in that zone instead of the process's (core/tz.c), %s then from t
   itself (the C library's %s goes through mktime in the process's zone); names and %c/%x/%X in the LC_TIME of the
   locale named (each thread keeps the last one it made), else C */
#include "tz.h"
static _Thread_local char timename[128]; // the last name that made a locale, in this thread
int vpl_strftime(lua_State *L) {
  const char *ln = luaL_optstring(L, 4, 0);
  locale_t lx = 0;
  if (ln && *ln && strlen(ln) < sizeof timename) {
    lx = lcache(LC_TIME_MASK | LC_CTYPE_MASK, ln);
    /* a name no locale has: bash keeps the one it had (the last good one here, else the startup one) */
    if (lx)
      strcpy(timename, ln);
    else
      lx = lcache(LC_TIME_MASK | LC_CTYPE_MASK, *timename ? timename : "");
  }
  const char *f = luaL_checkstring(L, 1);
  time_t t = (time_t)luaL_checkinteger(L, 2);
  struct tm tm;
  int zoned = !lua_isnoneornil(L, 3);
  if (zoned ? tz_local(lua_isstring(L, 3) ? lua_tostring(L, 3) : NULL, t, &tm) : !vp_localtm(&t, &tm)) {
    lua_pushstring(L, "");
    return 1;
  }
  /* %s (with any flags or width) is t itself in a job's zone: the C library's goes through mktime in the process's */
  if (zoned && strchr(f, 's')) {
    char *g = dsh_strftime_epoch(f, (long long)t, 0);
    if (!g)
      return luaL_error(L, "out of memory");
    lua_pushstring(L, g);
    free(g);
    f = lua_tostring(L, -1);
  }
  if (!*f) {
    lua_pushstring(L, "");
    return 1;
  }
  const char *f2 = lua_pushfstring(L, "%s ", f);
  size_t n = 256;
  for (;;) {
    char *b = malloc(n + 1);
    if (!b)
      return luaL_error(L, "out of memory");
    b[0] = 'x';
    b[1] = 0; /* f2: a trailing space tells an empty result from a short buffer */
    size_t r = lx ? strftime_l(b, n, f2, &tm, lx) : strftime(b, n, f2, &tm);
    if (r) {
      lua_pushlstring(L, b, r - 1);
      free(b);
      return 1;
    }
    free(b);
    if (n >= 65536) {
      lua_pushstring(L, "");
      return 1;
    }
    n *= 4;
  }
}
/* vp.cfmt(spec,v): one printf conversion through C snprintf (any width or precision); spec checked by the caller.
   An integer conversion takes a Lua integer, a floating one a number */
/* ldfmt(spec, text): text read by strtold and formatted as a long double (printf's floating conversions, as bash
   does them); second result: the value was out of range (ERANGE) */
/* the LC_NUMERIC locale a shell's printf formats in, by name (nil or "": the process's), kept once made */
static locale_t numloc(lua_State *L, int i) {
  const char *nm = luaL_optstring(L, i, "");
  return *nm ? lcache(LC_NUMERIC_MASK, nm) : (locale_t)0;
}
/* radix(locale): that locale's decimal point */
int vpl_radix(lua_State *L) {
  locale_t lc = numloc(L, 1);
  lua_pushstring(L, lc ? nl_langinfo_l(RADIXCHAR, lc) : ".");
  return 1;
}
/* wprint(code, locale): whether the character prints in that LC_CTYPE (iswprint), the locale kept once made */
int vpl_wprint(lua_State *L) {
  lua_Integer c = luaL_checkinteger(L, 1);
  const char *nm = luaL_checkstring(L, 2);
  locale_t lc = lcache(LC_CTYPE_MASK, nm);
  if (!lc) {
    lua_pushnil(L);
    return 1;
  }
  lua_pushboolean(L, iswprint_l((wint_t)c, lc));
  return 1;
}
/* ldfmt and cfmt: the format is made, and the result's room taken, as Lua strings (no stack array sized by the
   spec, no allocation outside the state's accounting); the locale is switched only around the C calls, so that no
   Lua error (out of memory) leaves it switched */
int vpl_ldfmt(lua_State *L) {
  const char *sp = luaL_checkstring(L, 1);
  const char *t = luaL_checkstring(L, 2);
  size_t k = strlen(sp);
  if (!k || !strchr("eEfFgGaA", sp[k - 1]))
    return luaL_error(L, "ldfmt: bad conversion");
  luaL_Buffer fb;
  luaL_buffinit(L, &fb);
  luaL_addlstring(&fb, sp, k - 1);
  luaL_addchar(&fb, 'L');
  luaL_addchar(&fb, sp[k - 1]);
  luaL_pushresult(&fb);
  const char *f2 = lua_tostring(L, -1);
  if (!f2)
    return 0;
  locale_t lc = numloc(L, 3), olc = lc ? uselocale(lc) : (locale_t)0;
  errno = 0;
  long double v = strtold(t, 0);
  int er = errno == ERANGE;
  int n = snprintf(0, 0, f2, v);
  if (lc)
    uselocale(olc);
  if (n < 0) {
    errno = EOVERFLOW;
    return err(L);
  }
  luaL_Buffer b;
  char *o = luaL_buffinitsize(L, &b, (size_t)n + 1);
  if (lc)
    olc = uselocale(lc);
  snprintf(o, (size_t)n + 1, f2, v);
  if (lc)
    uselocale(olc);
  luaL_pushresultsize(&b, (size_t)n);
  lua_pushboolean(L, er);
  return 2;
}
/* (the arguments checked before the locale is switched: an error raised in between would leave it switched; %a and %A
   through dialectsh's own formatter, glibc's form on every C library) */
int vpl_cfmt(lua_State *L) {
  const char *sp = luaL_checkstring(L, 1);
  size_t k = strlen(sp);
  char c = k ? sp[k - 1] : 0;
  if (!k || !strchr("diouxXceEfFgGaA", c))
    return luaL_error(L, "cfmt: bad conversion");
  int in = strchr("diouxXc", c) != 0, ha = c == 'a' || c == 'A';
  long long iv = 0;
  double dv = 0;
  if (in)
    iv = (long long)luaL_checkinteger(L, 2);
  else
    dv = luaL_checknumber(L, 2);
  const char *f2 = sp;
  if (in) {
    luaL_Buffer fb;
    luaL_buffinit(L, &fb);
    luaL_addlstring(&fb, sp, k - 1);
    luaL_addstring(&fb, "ll");
    luaL_addchar(&fb, c);
    luaL_pushresult(&fb);
    f2 = lua_tostring(L, -1);
    if (!f2)
      return 0;
  }
  locale_t lc = numloc(L, 3), olc = lc ? uselocale(lc) : (locale_t)0;
  int n = in ? snprintf(0, 0, f2, iv) : ha ? dsh_fmt_a(0, 0, sp, dv) : snprintf(0, 0, f2, dv);
  if (lc)
    uselocale(olc);
  if (n < 0) {
    errno = EOVERFLOW;
    return err(L);
  }
  luaL_Buffer b;
  char *o = luaL_buffinitsize(L, &b, (size_t)n + 1);
  if (lc)
    olc = uselocale(lc);
  if (in)
    snprintf(o, (size_t)n + 1, f2, iv);
  else if (ha)
    dsh_fmt_a(o, (size_t)n + 1, sp, dv);
  else
    snprintf(o, (size_t)n + 1, f2, dv);
  if (lc)
    uselocale(olc);
  luaL_pushresultsize(&b, (size_t)n);
  return 1;
}
