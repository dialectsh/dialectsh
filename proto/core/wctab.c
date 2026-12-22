// SPDX-License-Identifier: MIT
// wctab.c - the wide character classes and case mapping of <wctype.h> from PCRE2's Unicode tables, for a C library that
// has none of its own. Bionic keeps them in ICU, which it loads at run time: a static binary has only ASCII. build.sh
// (DSH_WCTAB, on for Bionic) compiles this file and links with -Wl,--wrap for each function here, which sends every
// caller to it: the regex engine, the shell's patterns, ${x^^}, sed's \U, awk, sort, ls. The classes follow glibc's
// C.UTF-8: a decimal digit outside ASCII is alphabetic, a no-break space is no space, print is every assigned
// character but the line and paragraph separators. As there, a locale with one-byte characters knows ASCII only.
// t/wctab.sh checks them. wcwidth is ICU's on Bionic too: it takes the widths the shell itself uses, lib/pure/width.lua
// (width.h, written by core/mkwidth.lua). MIT
#define HAVE_CONFIG_H 1
#define PCRE2_CODE_UNIT_WIDTH 8
#include "config.h"
#include "pcre2_internal.h"
#include <locale.h>
#include <wchar.h>
#include <wctype.h>
#include "width.h"

static int ascii(wint_t c) {
  return c < 0x80;
}
// the character's record, or 0: beyond Unicode, or above ASCII in a locale of one-byte characters
static const ucd_record *rec(wint_t c) {
  return c < 0x110000 && (ascii(c) || MB_CUR_MAX > 1) ? GET_UCD(c) : 0;
}
static int prop(const ucd_record *r, int p) {
  return MAPBIT(PRIV(ucd_boolprop_sets) + UCD_BPROPS_PROP(r), p) != 0;
}

// PCRE2 keeps one other case for a character, and a list (caseset) where more than two match each other. For an upper
// case letter the other case is its lower case; for a lower case one it may be another lower case form (the micro sign
// and mu), so the list's upper case letter is taken. The titlecase digraphs (U+01C5 ...) lie between their two forms.
// Left as they are: letters whose upper case is more than one character (U+00DF, U+0390)
wint_t __wrap_towupper(wint_t c) {
  const ucd_record *r = rec(c);
  if (!r || !prop(r, ucp_Changes_When_Uppercased) || c == 0xDF)
    return c;
  if (c == 0x131) // dotless i
    return 'I';
  if (r->caseset)
    for (const uint32_t *p = PRIV(ucd_caseless_sets) + r->caseset; *p != NOTACHAR; p++)
      if (UCD_CHARTYPE(*p) == ucp_Lu)
        return *p;
  wint_t o = (wint_t)((int32_t)c + r->other_case);
  return UCD_CHARTYPE(o) == ucp_Ll ? c : o;
}
wint_t __wrap_towlower(wint_t c) {
  const ucd_record *r = rec(c);
  if (!r || !prop(r, ucp_Changes_When_Lowercased))
    return c;
  if (c == 0x130) // I with a dot
    return 'i';
  if (c == 0x212A) // the kelvin sign
    return 'k';
  if (r->chartype == ucp_Lt && r->caseset)
    return c + 1;
  return (wint_t)((int32_t)c + r->other_case);
}

// (glibc: a titlecase letter is upper case, a digraph lower case as well)
int __wrap_iswupper(wint_t c) {
  const ucd_record *r = rec(c);
  return r && (prop(r, ucp_Uppercase) || r->chartype == ucp_Lt);
}
int __wrap_iswlower(wint_t c) {
  const ucd_record *r = rec(c);
  return r && (prop(r, ucp_Lowercase) || (r->chartype == ucp_Lt && r->caseset));
}
int __wrap_iswalpha(wint_t c) {
  const ucd_record *r = rec(c);
  return r && (prop(r, ucp_Alphabetic) || (r->chartype == ucp_Nd && !ascii(c)));
}
int __wrap_iswdigit(wint_t c) {
  return c >= '0' && c <= '9';
}
int __wrap_iswxdigit(wint_t c) {
  return __wrap_iswdigit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
}
int __wrap_iswalnum(wint_t c) {
  return __wrap_iswdigit(c) || __wrap_iswalpha(c);
}
static int nobreak(wint_t c) {
  return c == 0xA0 || c == 0x2007 || c == 0x202F;
}
int __wrap_iswblank(wint_t c) {
  const ucd_record *r = rec(c);
  return c == '\t' || (r && r->chartype == ucp_Zs && !nobreak(c));
}
int __wrap_iswspace(wint_t c) {
  const ucd_record *r = rec(c);
  return (c >= '\t' && c <= '\r') || __wrap_iswblank(c) || (r && (r->chartype == ucp_Zl || r->chartype == ucp_Zp));
}
int __wrap_iswcntrl(wint_t c) {
  const ucd_record *r = rec(c);
  return r && (r->chartype == ucp_Cc || r->chartype == ucp_Zl || r->chartype == ucp_Zp);
}
int __wrap_iswprint(wint_t c) {
  const ucd_record *r = rec(c);
  return r && r->chartype != ucp_Cn && r->chartype != ucp_Cs && !__wrap_iswcntrl(c);
}
int __wrap_iswgraph(wint_t c) {
  return __wrap_iswprint(c) && !__wrap_iswspace(c);
}
int __wrap_iswpunct(wint_t c) {
  return __wrap_iswgraph(c) && !__wrap_iswalnum(c);
}
int __wrap_iswprint_l(wint_t c, locale_t l) {
  locale_t old = uselocale(l);
  int r = __wrap_iswprint(c);
  uselocale(old);
  return r;
}

// a wctype_t is the class's place in this table, from 1
static const struct {
  const char *name;
  int (*is)(wint_t);
} CLASS[] = {
    {"alnum", __wrap_iswalnum}, {"alpha", __wrap_iswalpha}, {"blank", __wrap_iswblank},  {"cntrl", __wrap_iswcntrl},
    {"digit", __wrap_iswdigit}, {"graph", __wrap_iswgraph}, {"lower", __wrap_iswlower},  {"print", __wrap_iswprint},
    {"punct", __wrap_iswpunct}, {"space", __wrap_iswspace}, {"upper", __wrap_iswupper},  {"xdigit", __wrap_iswxdigit},
};
#define NCLASS (sizeof CLASS / sizeof *CLASS)
wctype_t __wrap_wctype(const char *name) {
  for (size_t i = 0; i < NCLASS; i++)
    if (!strcmp(name, CLASS[i].name))
      return (wctype_t)(i + 1);
  return 0;
}
int __wrap_iswctype(wint_t c, wctype_t t) {
  size_t i = (size_t)t;
  return i >= 1 && i <= NCLASS && CLASS[i - 1].is(c);
}

// columns on a terminal: 0 for a combining mark, 2 for a wide character, -1 for one that does not print
int __wrap_wcwidth(wchar_t c) {
  if (!c)
    return 0;
  if (!__wrap_iswprint((wint_t)c))
    return -1;
  size_t lo = 0, hi = sizeof WIDTH / sizeof *WIDTH;
  while (lo < hi) {
    size_t i = (lo + hi) / 2;
    if ((unsigned)c > WIDTH[i].last)
      lo = i + 1;
    else if ((unsigned)c < WIDTH[i].first)
      hi = i;
    else
      return WIDTH[i].width;
  }
  return 1;
}
