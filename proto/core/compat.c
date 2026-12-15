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
        char t[512]; long r = conv(t, sizeof t, c, k, tm, l);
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
