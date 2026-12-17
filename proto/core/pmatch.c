// SPDX-License-Identifier: MIT
// pmatch.c - shell pattern matching with ksh extended patterns, as glibc's fnmatch(3) with FNM_EXTMATCH does it,
// for a C library without that flag (musl). vp.c uses it there, or anywhere when built with -DDSH_OWN_FNMATCH=1. MIT
// Characters are UTF-8 sequences when the thread's locale is a multibyte one and both strings are valid in it
// (glibc does the same: an invalid string is matched by bytes). Ranges compare code points.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <fnmatch.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include <wctype.h>
#include <ctype.h>
#include "pmatch.h"

// depth: the matcher's recursion (a group, a star's rest), bounded so that a pattern made of thousands of nested
// groups or stars is no match rather than the end of the stack
typedef struct {
  int fl, mb, depth;
} Pm;
#ifndef PMDEPTH
#define PMDEPTH 10000
#endif
// one character at *s (before e): its code, and *s moves past it
static int ch(const Pm *m, const char **s, const char *e) {
  const unsigned char *u = (const unsigned char *)*s;
  if (!m->mb || *u < 128) {
    (*s)++;
    return *u;
  }
  wchar_t w;
  mbstate_t st;
  memset(&st, 0, sizeof st);
  size_t n = mbrtowc(&w, *s, (size_t)(e - *s), &st);
  if (n == (size_t)-1 || n == (size_t)-2 || n == 0) {
    (*s)++;
    return *u;
  }
  *s += n;
  return (int)w;
}
static int lower(const Pm *m, int c) {
  return m->mb ? (int)towlower((wint_t)c) : c < 128 ? tolower(c) : c;
}
static int upper(const Pm *m, int c) {
  return m->mb ? (int)towupper((wint_t)c) : c < 128 ? toupper(c) : c;
}
static int same(const Pm *m, int a, int b) {
  return a == b || ((m->fl & FNM_CASEFOLD) && lower(m, a) == lower(m, b));
}
// a leading period that must be matched by a period in the pattern
static int guarded(const Pm *m, const char *s, const char *s0) {
  return (m->fl & FNM_PERIOD) && *s == '.' && (s == s0 || ((m->fl & FNM_PATHNAME) && s[-1] == '/'));
}
static int inclass(const Pm *m, const char *name, size_t n, int c) {
  char b[16];
  if (n >= sizeof b)
    return 0;
  memcpy(b, name, n);
  b[n] = 0;
  wctype_t t = wctype(b);
  if (!t)
    return 0;
  // a lone byte above 127 is no character of any class (glibc, matching by bytes in a UTF-8 locale)
  if (!m->mb && c >= 128 && MB_CUR_MAX > 1)
    return 0;
  return iswctype((wint_t)c, t) != 0;
}
// the end of the bracket expression at p ('['), or 0 when it has no ']'
static const char *brend(const Pm *m, const char *p, const char *pe) {
  const char *q = p + 1;
  if (q < pe && (*q == '!' || *q == '^'))
    q++;
  if (q < pe && *q == ']')
    q++;
  while (q < pe && *q != ']') {
    if (*q == '[' && q + 1 < pe && (q[1] == ':' || q[1] == '=' || q[1] == '.')) {
      const char *k = q + 2;
      while (k + 1 < pe && !(k[0] == q[1] && k[1] == ']'))
        k++;
      if (k + 1 < pe) {
        q = k + 2;
        continue;
      }
    }
    if (*q == '\\' && !(m->fl & FNM_NOESCAPE) && q + 1 < pe)
      q++;
    q++;
  }
  return q < pe ? q : 0;
}
// does the bracket expression p..e (e at its ']') take c?
static int bracket(const Pm *m, const char *p, const char *e, int c) {
  const char *q = p + 1;
  int neg = 0, hit = 0;
  if (*q == '!' || *q == '^') {
    neg = 1;
    q++;
  }
  int first = 1;
  while (q < e) {
    int lo;
    if (*q == '[' && q + 1 < e && (q[1] == ':' || q[1] == '=' || q[1] == '.')) {
      const char *k = q + 2;
      while (k + 1 < e + 1 && !(k[0] == q[1] && k[1] == ']'))
        k++;
      if (q[1] == ':') {
        if (inclass(m, q + 2, (size_t)(k - q - 2), c))
          hit = 1;
        q = k + 2;
        first = 0;
        continue;
      }
      // [=c=] and [.c.]: that one character
      const char *x = q + 2;
      lo = ch(m, &x, k);
      q = k + 2;
    } else {
      if (*q == ']' && !first)
        break;
      if (*q == '\\' && !(m->fl & FNM_NOESCAPE) && q + 1 < e)
        q++;
      lo = ch(m, &q, e);
    }
    first = 0;
    if (q + 1 < e && *q == '-' && q[1] != ']') {
      q++;
      int hi;
      if (*q == '[' && q + 1 < e && (q[1] == '=' || q[1] == '.')) {
        const char *k = q + 2;
        while (k + 1 < e + 1 && !(k[0] == q[1] && k[1] == ']'))
          k++;
        const char *x = q + 2;
        hi = ch(m, &x, k);
        q = k + 2;
      } else {
        if (*q == '\\' && !(m->fl & FNM_NOESCAPE) && q + 1 < e)
          q++;
        hi = ch(m, &q, e);
      }
      if ((lo <= c && c <= hi) || ((m->fl & FNM_CASEFOLD) && ((lo <= lower(m, c) && lower(m, c) <= hi) ||
                                                              (lo <= upper(m, c) && upper(m, c) <= hi))))
        hit = 1;
    } else if (same(m, lo, c))
      hit = 1;
  }
  return hit != neg;
}
// a group is scanned as glibc scans it: a bracket runs to the first ']' (classes and backslashes are not looked
// at), only a ( after one of ?*+@! nests, and | separates at the group's own level. bash.lua writes patterns so
// (egesc). Returns the ')' that closes the group whose '(' is at p, or 0
// (a count of the groups open inside it, not a recursion: any depth of nesting)
static const char *grend(const char *p, const char *pe) {
  size_t d = 0;
  for (const char *q = p + 1; q < pe; q++) {
    if (*q == '[') {
      q++;
      if (q < pe && (*q == '!' || *q == '^'))
        q++;
      if (q < pe && *q == ']')
        q++;
      while (q < pe && *q != ']')
        q++;
      if (q >= pe)
        return 0;
    } else if (strchr("?*+@!", *q) && q + 1 < pe && q[1] == '(') {
      d++;
      q++;
    } else if (*q == ')') {
      if (!d)
        return q;
      d--;
    }
  }
  return 0;
}
static int pm1(Pm *m, const char *p, const char *pe, const char *s, const char *se, const char *s0);
// pm: does p..pe take s..se whole (pm1's "no, nor from any later start" is a no here)
static int pm(Pm *m, const char *p, const char *pe, const char *s, const char *se, const char *s0) {
  if (m->depth >= PMDEPTH)
    return 0;
  m->depth++;
  int r = pm1(m, p, pe, s, se, s0);
  m->depth--;
  return r > 0;
}
// does one of the |-separated patterns in a..b (inside a group) take s..se whole?
static int alts(Pm *m, const char *a, const char *b, const char *s, const char *se, const char *s0) {
  const char *x = a;
  for (const char *q = a; q <= b; q++) {
    if (q == b || *q == '|') {
      if (pm(m, x, q, s, se, s0))
        return 1;
      x = q + 1;
      continue;
    }
    if (*q == '[') {
      q++;
      if (q < b && (*q == '!' || *q == '^'))
        q++;
      if (q < b && *q == ']')
        q++;
      while (q < b && *q != ']')
        q++;
    } else if (strchr("?*+@!", *q) && q + 1 < b && q[1] == '(')
      q = grend(q + 1, b);
  }
  return 0;
}
// the group op(a..b) followed by the pattern r..pe, against s..se
static int group1(Pm *m, int op, const char *a, const char *b, const char *r, const char *pe, const char *s,
                  const char *se, const char *s0);
static int group(Pm *m, int op, const char *a, const char *b, const char *r, const char *pe, const char *s,
                 const char *se, const char *s0) {
  if (m->depth >= PMDEPTH)
    return 0;
  m->depth++;
  int h = group1(m, op, a, b, r, pe, s, se, s0);
  m->depth--;
  return h;
}
static int group1(Pm *m, int op, const char *a, const char *b, const char *r, const char *pe, const char *s,
                  const char *se, const char *s0) {
  if ((op == '?' || op == '*') && pm(m, r, pe, s, se, s0))
    return 1;
  if (op == '!') {
    for (const char *k = s; k <= se; k++) {
      if (m->mb && k < se && ((unsigned char)*k & 0xC0) == 0x80)
        continue;
      if (!alts(m, a, b, s, k, s0) && pm(m, r, pe, k, se, s0))
        return 1;
    }
    return 0;
  }
  // @ and ?: each pattern with the rest after it, as one pattern (glibc: a \ that ends one escapes the rest)
  if (op == '@' || op == '?') {
    char *buf = malloc((size_t)(b - a) + (size_t)(pe - r) + 1);
    if (!buf)
      return 0;
    const char *x = a;
    int hit = 0;
    for (const char *q = a; q <= b && !hit; q++) {
      if (q == b || *q == '|') {
        size_t n = (size_t)(q - x);
        memcpy(buf, x, n);
        memcpy(buf + n, r, (size_t)(pe - r));
        hit = pm(m, buf, buf + n + (size_t)(pe - r), s, se, s0);
        x = q + 1;
        continue;
      }
      if (*q == '[') {
        q++;
        if (q < b && (*q == '!' || *q == '^'))
          q++;
        if (q < b && *q == ']')
          q++;
        while (q < b && *q != ']')
          q++;
      } else if (strchr("?*+@!", *q) && q + 1 < b && q[1] == '(')
        q = grend(q + 1, b);
    }
    free(buf);
    return hit;
  }
  // + and *: a round that takes nothing ends them
  if (op == '+' && alts(m, a, b, s, s, s0) && pm(m, r, pe, s, se, s0))
    return 1;
  for (const char *k = s + 1; k <= se; k++) {
    if (m->mb && k < se && ((unsigned char)*k & 0xC0) == 0x80)
      continue;
    if (!alts(m, a, b, s, k, s0))
      continue;
    // one more round of the group, or the rest
    if (group(m, '*', a, b, r, pe, k, se, s0))
      return 1;
  }
  return 0;
}
// 1: p..pe takes s..se; 0: it does not; -1: it does not, nor would it from any later s. A star tries each start for
// the rest; when the rest reaches a later star through characters of fixed width (no group) and that star has tried
// every start to the end, an earlier start is no better: -1 ends the earlier star's loop too, so that *a*a*a…*b
// costs a product of lengths, not a power (the plain loop below; a group's matches stay 0 or 1)
static int pm1(Pm *m, const char *p, const char *pe, const char *s, const char *se, const char *s0) {
  while (p < pe) {
    if ((m->fl & DSH_FNM_EXTMATCH) && p + 1 < pe && p[1] == '(' && strchr("?*+@!", *p)) {
      const char *c = grend(p + 1, pe);
      if (c)
        return group(m, *p, p + 2, c, c + 1, pe, s, se, s0);
    }
    switch (*p) {
    case '?':
      if (s >= se || ((m->fl & FNM_PATHNAME) && *s == '/') || guarded(m, s, s0))
        return 0;
      ch(m, &s, se);
      p++;
      continue;
    case '*': {
      // as glibc: a leading period is never matched by a star; stars and ? after it go together, and a ?( ) or
      // *( ) group among them is passed over; a [ ] or a @( ) +( ) !( ) group after them starts before the end
      if (guarded(m, s, s0))
        return 0;
      p++;
      while (p < pe && (*p == '*' || *p == '?')) {
        const char *c = (m->fl & DSH_FNM_EXTMATCH) && p + 1 < pe && p[1] == '(' ? grend(p + 1, pe) : 0;
        if (c) {
          p = c + 1;
          continue;
        }
        if (*p == '?') {
          if (s >= se || ((m->fl & FNM_PATHNAME) && *s == '/'))
            return 0;
          ch(m, &s, se);
        }
        p++;
      }
      if (p == pe)
        return !(m->fl & FNM_PATHNAME) || !memchr(s, '/', (size_t)(se - s));
      if (*p == '[' || ((m->fl & DSH_FNM_EXTMATCH) && p + 1 < pe && p[1] == '(' && strchr("@+!", *p))) {
        const char *end = se;
        if (m->fl & FNM_PATHNAME) {
          const char *sl = memchr(s, '/', (size_t)(se - s));
          if (sl)
            end = sl;
        }
        for (const char *k = s; k < end; ch(m, &k, se))
          if (pm(m, p, pe, k, se, s0))
            return 1;
        return 0;
      }
      if (m->depth >= PMDEPTH)
        return 0;
      m->depth++;
      for (const char *k = s;;) {
        int r = pm1(m, p, pe, k, se, s0);
        if (r) {
          m->depth--;
          return r;
        }
        if (k >= se) {
          m->depth--;
          return -1;
        }
        if ((m->fl & FNM_PATHNAME) && *k == '/') {
          m->depth--;
          return 0;
        }
        ch(m, &k, se);
      }
    }
    case '[': {
      const char *e = brend(m, p, pe);
      if (e) {
        if (s >= se || ((m->fl & FNM_PATHNAME) && *s == '/') || guarded(m, s, s0))
          return 0;
        int c = ch(m, &s, se);
        if (!bracket(m, p, e, c))
          return 0;
        p = e + 1;
        continue;
      }
      break;
    }
    case '\\':
      if (!(m->fl & FNM_NOESCAPE)) {
        if (p + 1 == pe)
          return 0;
        p++;
      }
      break;
    }
    if (s >= se)
      return 0;
    int a = ch(m, &p, pe), b = ch(m, &s, se);
    if (!same(m, a, b))
      return 0;
  }
  return s == se;
}
int dsh_fnmatch(const char *p, const char *s, int fl) {
  Pm m = {fl, MB_CUR_MAX > 1, 0};
  if (m.mb && (mbstowcs(0, p, 0) == (size_t)-1 || mbstowcs(0, s, 0) == (size_t)-1))
    m.mb = 0;
  return pm(&m, p, p + strlen(p), s, s + strlen(s), s) ? 0 : FNM_NOMATCH;
}
