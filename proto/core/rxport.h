// SPDX-License-Identifier: MIT
// rxport.h: force-included into the vendored FreeBSD regex (third_party/freebsd-regex, build.sh), so it matches the
// same on every C library. What the C library would decide is decided here instead:
// - characters are decoded by this file, not mbrtowc: in a multibyte locale (MB_CUR_MAX > 1, which dialectsh only
//   sets up as UTF-8) strict UTF-8; a byte that starts no valid sequence is one character of its own, RX_BADB(b),
//   above Unicode. It matches the same byte in a pattern and nothing else: not ., not a bracket that does not name it,
//   not \w or \W (as glibc, where such a line still matches up to the byte). In a single-byte locale a byte is a
//   character
// - classes and case: the C library's isw*() and tow*() for Unicode characters only; in a single-byte locale bytes
//   from 0x80 are in no class and have no other case (musl would class Latin-1 there, glibc not)
// - backref()'s recursion is bounded by the stack left (rx_stackleft) and its work by RX_BACKREF_BUDGET steps a
// regexec: a
//   deeper or longer one fails with REG_ESPACE ("Memory exhausted"), never overflows or runs for minutes
// - wint_t is an int, as on FreeBSD: the engine keeps negative marks (OUT, BOL ...) in it; glibc's and musl's are
// unsigned
#ifndef DSH_RXPORT_H
#define DSH_RXPORT_H
#include <sys/types.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>
#include <wchar.h>
#include <wctype.h>
#include <sys/resource.h>
#define __unused __attribute__((unused))
#define wint_t int
#define RX_BADB(b) (0x110000 + (unsigned char)(b))
#define RX_BAD(c) ((c) >= 0x110000)

// one character of s[0..n): its length (0 for NUL, as mbrtowc), always at least 1 byte when n > 0
static inline size_t rx_mbrtowc(wchar_t *wc, const char *s, size_t n, mbstate_t *ps) {
  (void)ps;
  if (!n)
    return (size_t)-2;
  const unsigned char *u = (const unsigned char *)s;
  unsigned c = u[0];
  if (c < 0x80 || MB_CUR_MAX == 1) {
    if (wc)
      *wc = (wchar_t)c;
    return c ? 1 : 0;
  }
  unsigned need, lo = 0x80, hi = 0xBF, v;
  if (c >= 0xC2 && c <= 0xDF) {
    need = 1;
    v = c & 0x1F;
  } else if (c >= 0xE0 && c <= 0xEF) {
    need = 2;
    v = c & 0x0F;
    if (c == 0xE0)
      lo = 0xA0;
    else if (c == 0xED)
      hi = 0x9F;
  } else if (c >= 0xF0 && c <= 0xF4) {
    need = 3;
    v = c & 0x07;
    if (c == 0xF0)
      lo = 0x90;
    else if (c == 0xF4)
      hi = 0x8F;
  } else
    goto bad;
  if (n <= need)
    goto bad;
  for (unsigned i = 1; i <= need; i++) {
    unsigned d = u[i];
    if (d < lo || d > hi)
      goto bad;
    lo = 0x80;
    hi = 0xBF;
    v = v << 6 | (d & 0x3F);
  }
  if (wc)
    *wc = (wchar_t)v;
  return need + 1;
bad:
  if (wc)
    *wc = RX_BADB(c);
  return 1;
}
static inline size_t rx_wcrtomb(char *s, wchar_t wc, mbstate_t *ps) {
  (void)ps;
  unsigned c = (unsigned)wc;
  if (c < 0x80 || MB_CUR_MAX == 1) {
    *s = (char)c;
    return 1;
  }
  if (c >= 0x110000) {
    *s = (char)(c - 0x110000);
    return 1;
  }
  if (c < 0x800) {
    s[0] = (char)(0xC0 | c >> 6);
    s[1] = (char)(0x80 | (c & 0x3F));
    return 2;
  }
  if (c < 0x10000) {
    s[0] = (char)(0xE0 | c >> 12);
    s[1] = (char)(0x80 | (c >> 6 & 0x3F));
    s[2] = (char)(0x80 | (c & 0x3F));
    return 3;
  }
  s[0] = (char)(0xF0 | c >> 18);
  s[1] = (char)(0x80 | (c >> 12 & 0x3F));
  s[2] = (char)(0x80 | (c >> 6 & 0x3F));
  s[3] = (char)(0x80 | (c & 0x3F));
  return 4;
}
// the character that ends just before p (begin <= p - 1): a byte that ends no valid sequence is one of its own
static inline int rx_prevc(const char *begin, const char *p) {
  if (MB_CUR_MAX == 1 || (unsigned char)p[-1] < 0x80)
    return (unsigned char)p[-1];
  const char *q = p - 1;
  while (q > begin && p - q < 4 && ((unsigned char)*q & 0xC0) == 0x80)
    q--;
  wchar_t wc;
  if (rx_mbrtowc(&wc, q, (size_t)(p - q), 0) == (size_t)(p - q))
    return wc;
  return RX_BADB(p[-1]);
}
// the character at p (p < end)
static inline int rx_curc(const char *p, const char *end) {
  wchar_t wc;
  rx_mbrtowc(&wc, p, (size_t)(end - p), 0);
  return wc;
}
// p, or the end of the character p is inside (begin <= p <= end): a match starts on a character boundary, as glibc,
// so the walk forward and rx_prevc() see the same characters (REG_STARTEND's rm_so, a start found by the prescreen)
static inline const char *rx_align(const char *begin, const char *p, const char *end) {
  if (MB_CUR_MAX == 1 || p <= begin || p >= end || ((unsigned char)*p & 0xC0) != 0x80)
    return p;
  const char *q = p - 1;
  while (q > begin && p - q < 3 && ((unsigned char)*q & 0xC0) == 0x80)
    q--;
  if ((unsigned char)*q < 0xC2)
    return p;
  size_t n = rx_mbrtowc(NULL, q, (size_t)(end - q), 0);
  return q + n > p ? q + n : p;
}

// how much stack a match may still take: what dialectsh's strand has left (core/vp.c) less 128 KB; elsewhere (not a
// strand, or the engine built alone: a weak reference) a quarter of RLIMIT_STACK, at most 2 MB
size_t vp_stackleft(void) __attribute__((weak));
static inline size_t rx_stackleft(void) {
  size_t l = vp_stackleft ? vp_stackleft() : (size_t)-1;
  if (l == (size_t)-1) {
    struct rlimit r;
    l = (size_t)2 << 20;
    if (!getrlimit(RLIMIT_STACK, &r) && r.rlim_cur != RLIM_INFINITY && r.rlim_cur / 4 < l)
      l = (size_t)(r.rlim_cur / 4);
    return l;
  }
  return l > ((size_t)128 << 10) ? l - ((size_t)128 << 10) : 0;
}
static inline int rx_uni(int c) {
  return c >= 0 && c < 0x110000 && (c < 0x80 || MB_CUR_MAX > 1);
}
static inline int rx_iswctype(int c, wctype_t t) {
  return rx_uni(c) && iswctype((wint_t)c, t);
}
static inline int rx_iswalnum(int c) {
  return rx_uni(c) && iswalnum((wint_t)c);
}
static inline int rx_iswalpha(int c) {
  return rx_uni(c) && iswalpha((wint_t)c);
}
static inline int rx_iswupper(int c) {
  return rx_uni(c) && iswupper((wint_t)c);
}
static inline int rx_iswlower(int c) {
  return rx_uni(c) && iswlower((wint_t)c);
}
static inline int rx_towlower(int c) {
  return rx_uni(c) ? (int)towlower((wint_t)c) : c;
}
static inline int rx_towupper(int c) {
  return rx_uni(c) ? (int)towupper((wint_t)c) : c;
}
#define mbrtowc rx_mbrtowc
#define wcrtomb rx_wcrtomb
#define iswctype rx_iswctype
#define iswalnum rx_iswalnum
#define iswalpha rx_iswalpha
#define iswupper rx_iswupper
#define iswlower rx_iswlower
#define towlower rx_towlower
#define towupper rx_towupper
#endif
