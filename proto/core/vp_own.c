// SPDX-License-Identifier: MIT
// vp_own.c - what a strand owns besides memory and descriptors, released newest first when it ends, however it ends:
// the directory streams and locales of a utility (vp_opendir, vp_applet_locale), its compiled expressions and iconv
// descriptors (vp_regcomp, vp_iconv_open), and any other thing vp_own registers. A move out of core/vp.c. Also vp_make
// and vp_pushfree, for what one C function holds while it makes Lua values. MIT
#include <dirent.h>
#include <errno.h>
#include <limits.h>
#include <locale.h>
#include <stdlib.h>
#include <string.h>
#include <regex.h>
#include "vp_int.h"
#include "vp_strand.h"
typedef struct Own {
  struct Own *n;
  void *p;
  void (*fn)(void *p, int x);
  int x;
} Own;
int vp_make(lua_State *L, lua_CFunction make, void *p) {
  // (neither push takes memory)
  lua_pushcfunction(L, make);
  lua_pushlightuserdata(L, p);
  return lua_pcall(L, 1, 1, 0);
}
typedef struct {
  char *b;
  size_t n;
} Text;
static int textvalue(lua_State *L) {
  Text *t = lua_touserdata(L, 1);
  lua_pushlstring(L, t->b, t->n);
  return 1;
}
void vp_pushfree(lua_State *L, char *b, size_t n) {
  int st = vp_make(L, textvalue, &(Text){b, n});
  free(b);
  if (st)
    lua_error(L);
}
int vp_nomem(lua_State *L) {
  // (the text is there since the state was made, and lua_error knows it: neither takes memory)
  lua_pushliteral(L, "not enough memory");
  return lua_error(L);
}
int vp_own(void *p, void (*fn)(void *, int), int x) {
  Own *o = malloc(sizeof *o);
  if (!o)
    return -1;
  *o = (Own){vp_cur->own, p, fn, x};
  vp_cur->own = o;
  return 0;
}
int vp_disown(void *p, int *x) {
  for (Own **q = &vp_cur->own; *q; q = &(*q)->n)
    if ((*q)->p == p) {
      Own *o = *q;
      *q = o->n;
      if (x)
        *x = o->x;
      free(o);
      return 1;
    }
  return 0;
}
void vp_ownrelease(Vp *v) {
  while (v->own) {
    Own *o = v->own;
    v->own = o->n;
    o->fn(o->p, o->x);
    free(o);
  }
}
static void dropdir(void *p, int x) {
  (void)x;
  closedir(p);
}
// A sort comparison may need the locale until the last input line. Release it even on cancellation.
static void droplocale(void *p, int x) {
  (void)x;
  freelocale(p);
}
locale_t vp_applet_locale(int mask, const char *name) {
  locale_t l = newlocale(mask, name, 0);
  if (l && vp_own(l, droplocale, 0)) {
    freelocale(l);
    errno = ENOMEM;
    return 0;
  }
  return l;
}
DIR *vp_opendir(const char *p) {
  char vb[PATH_MAX];
  p = vp_vproc(p, vb, 0);
  DIR *d = opendir(p);
  if (d && vp_own(d, dropdir, 0)) {
    closedir(d);
    errno = ENOMEM;
    return 0;
  }
  return d;
}
DIR *vp_fdopendir(int fd) {
  DIR *d = fdopendir(fd);
  if (d && vp_own(d, dropdir, 0)) {
    closedir(d);
    errno = ENOMEM;
    return 0;
  }
  return d;
}
int vp_closedir(DIR *d) {
  vp_disown(d, 0);
  return closedir(d);
}
// what a utility's strand owns of the regex engine and iconv, released when it ends
// compiled expressions (the vendored regex, third_party/freebsd-regex: <regex.h> is its) and iconv descriptors are not
// in the strand's heap: a utility that ends without regfree or iconv_close (toybox's free is off) would leave them in
// the shell for good. Its strand owns each one it compiles or opens and releases it at the end. The record is a copy of
// the regex_t: regfree through it is the same, and toybox may move or free what it compiled in. It is found again by
// re_g, the pointer to the compiled form (unique while it lives).
static void dropre(void *p, int x) {
  (void)x;
  regfree(p);
  free(p);
}
static void reown(regex_t *re) {
  if (!vp_cur || vp_cur->kind != K_APPLET)
    return;
  regex_t *c = malloc(sizeof *c);
  if (!c)
    return;
  memcpy(c, re, sizeof *c);
  if (vp_own(c, dropre, 0))
    free(c);
}
#define SAMERE(a, b) ((a)->re_g && (a)->re_g == (b)->re_g)
// a match the engine gave up (REG_ESPACE: a back-reference that backtracked past its budget or the stack) ends a
// utility with status 2 and "UTILITY: regular expression: Memory exhausted", as GNU grep's "memory exhausted": not a
// quiet no-match
int vp_regexec(const regex_t *re, const char *s, size_t n, regmatch_t *m, int f) {
  int r = regexec(re, s, n, m, f);
  if (r == REG_ESPACE && vp_cur && vp_cur->kind == K_APPLET) {
    char b[128];
    regerror(r, re, b, sizeof b);
    const char *a = vp_cur->argv && vp_cur->argv[0] ? vp_cur->argv[0] : "regex";
    const char *q = strrchr(a, '/');
    vp_fflush(0);
    dprintf(2, "%s: regular expression: %s\n", q ? q + 1 : a, b);
    vp_exit(2);
  }
  return r;
}
void vp_regfree(regex_t *re) {
  if (vp_cur && vp_cur->kind == K_APPLET)
    for (Own **q = &vp_cur->own; *q; q = &(*q)->n)
      if ((*q)->fn == dropre && SAMERE((regex_t *)(*q)->p, re)) {
        Own *o = *q;
        *q = o->n;
        free(o->p);
        free(o);
        break;
      }
  regfree(re);
}
// a descriptor of core/iconv.c (vp.h), which holds the C library's iconv_t
static void dropic(void *p, int x) {
  (void)x;
  dsh_ic_close(p);
}
void *vp_iconv_open(const char *to, const char *from) {
  void *c = dsh_ic_open(to, from);
  if (c != (void *)-1 && vp_cur && vp_cur->kind == K_APPLET && vp_own(c, dropic, 0)) {
    dsh_ic_close(c);
    errno = ENOMEM;
    return (void *)-1;
  }
  return c;
}
int vp_iconv_close(void *c) {
  if (vp_cur && vp_cur->kind == K_APPLET)
    vp_disown(c, 0);
  return dsh_ic_close(c);
}
int vp_regcomp(regex_t *re, const char *p, int fl) {
  int d = 0, m = 0;
  for (const char *c = p; *c; c++) {
    if (*c == '(') {
      if (++d > m)
        m = d;
    } else if (*c == ')' && d > 0)
      d--;
  }
  if (m > 1000)
    return REG_ESPACE;
  int r = regcomp(re, p, fl);
  if (!r)
    reown(re);
  return r;
}
