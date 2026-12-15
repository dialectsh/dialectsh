// SPDX-License-Identifier: MIT
// compat.c - glibc behaviour that dsh and its utilities rely on, for another C library (musl). MIT
// strftime as glibc's: the ^ flag upper-cases a conversion (%^b), and a conversion the library does not know
// (or a % at the end) is copied as written (\D{%E} in a prompt) instead of failing the whole call.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <time.h>
#include <locale.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <ctype.h>
#include "compat.h"
#if !defined(__GLIBC__)
#undef strftime
#undef strftime_l
// one conversion f[0..k) alone into b[0..n): its length, or -1 when the library fails it
static long conv(char *b, size_t n, const char *f, size_t k, const struct tm *tm, locale_t l) {
  char g[40]; if (k > sizeof g - 2) return -1;
  // a trailing space tells an empty result from a failure
  memcpy(g, f, k); g[k] = ' '; g[k + 1] = 0;
  size_t r = l ? strftime_l(b, n, g, tm, l) : strftime(b, n, g, tm);
  return r ? (long)r - 1 : -1;
}
// glibc's conversions musl lacks or writes otherwise: %k and %l (the hour, blank-padded), %P (am or pm), and %Y, %F
// and %C without flags or width, whose year or century glibc writes as a plain number (0, 10000) where musl pads it
// (0000, 00) or signs it (+10000)
static long glibcext(char *b, size_t n, const char *c, size_t k, const struct tm *tm, locale_t l) {
  char last = c[k - 1], g[40]; long r;
  if (k == 2 && (last == 'Y' || last == 'F' || last == 'C')) {
    long long y = tm->tm_year + 1900LL, cen = y / 100 - (y % 100 < 0);
    r = last == 'Y' ? snprintf(b, n, "%lld", y) : last == 'C' ? snprintf(b, n, "%lld", cen) : snprintf(b, n, "%lld-%02d-%02d", y, tm->tm_mon + 1, tm->tm_mday);
    return r >= 0 && (size_t)r < n ? r : -1;
  }
  if ((last != 'k' && last != 'l' && last != 'P') || k + 1 >= sizeof g || memchr(c, 'E', k) || memchr(c, 'O', k)) return conv(b, n, c, k, tm, l);
  // %k is %_H and %l %_I unless a flag says otherwise; %P is %p in lower case
  size_t o = 0; g[o++] = '%';
  if (last != 'P' && !strchr("_-0", c[1])) g[o++] = '_';
  memcpy(g + o, c + 1, k - 2); o += k - 2; g[o++] = last == 'k' ? 'H' : last == 'l' ? 'I' : 'p';
  r = conv(b, n, g, o, tm, l);
  if (r > 0 && last == 'P' && !memchr(c, '#', k)) for (long q = 0; q < r; q++) b[q] = (char)tolower((unsigned char)b[q]);
  return r;
}
size_t dsh_strftime_l(char *b, size_t n, const char *f, const struct tm *tm, locale_t l) {
  size_t o = 0, i = 0, len = strlen(f);
  while (i < len) {
    size_t j = i + 1;
    if (f[i] == '%') {
      int up = 0;
      while (j < len && strchr("_-0+^#", f[j])) { if (f[j] == '^') up = 1; j++; }
      while (j < len && f[j] >= '0' && f[j] <= '9') j++;
      while (j < len && (f[j] == 'E' || f[j] == 'O')) j++;
      if (j < len) {
        j++;
        char c[40]; size_t k = 0;
        for (size_t q = i; q < j && k < sizeof c - 1; q++) if (f[q] != '^') c[k++] = f[q];
        char t[512]; long r = glibcext(t, sizeof t, c, k, tm, l);
        if (r >= 0) {
          if (o + (size_t)r >= n) return 0;
          for (long q = 0; q < r; q++) b[o + q] = up ? (char)toupper((unsigned char)t[q]) : t[q];
          o += (size_t)r; i = j; continue;
        }
      }
    }
    // text, or a conversion copied as written
    if (o + (j - i) >= n) return 0;
    memcpy(b + o, f + i, j - i); o += j - i; i = j;
  }
  b[o] = 0; return o;
}
size_t dsh_strftime(char *b, size_t n, const char *f, const struct tm *tm) { return dsh_strftime_l(b, n, f, tm, (locale_t)0); }
#endif
