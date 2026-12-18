// SPDX-License-Identifier: MIT
// fuzz_pmatch.c - dialectsh's own pattern matcher, dsh_fnmatch (core/pmatch.c: fnmatch with ksh's extended patterns,
// used where the C library has none), coverage-guided under ASan and UBSan, each input's time bounded by the driver
// (-T). t/pmatch/fuzz.c stays: it compares the answers with glibc's. Input: a flag byte (FNM_PERIOD, FNM_PATHNAME,
// FNM_CASEFOLD, FNM_NOESCAPE, FNM_LEADING_DIR, extended patterns; bit 6: the C locale instead of C.UTF-8), the
// pattern, a NUL, the string. Each input runs in a child and a timeout is not a finding: extended patterns
// backtrack exponentially, here and in glibc's fnmatch alike (+(ab|*)*x on 30 characters: seconds; recorded in
// spec/06, reproducer t/fuzz/known/pmatch-extmatch-exponential), and the target looks for memory errors. MIT
#define _GNU_SOURCE
#include <fnmatch.h>
#include <locale.h>
#include <stdlib.h>
#include <string.h>
#include "pmatch.h"
#include "fz.h"
int fuzz_fork = 1, fuzz_timeouts_ok = 1;
int LLVMFuzzerTestOneInput(const uint8_t *d, size_t n) {
  static locale_t u, c;
  if (!c) {
    c = newlocale(LC_CTYPE_MASK, "C", 0);
    u = newlocale(LC_CTYPE_MASK, "C.UTF-8", 0);
    if (!u)
      u = c;
  }
  if (!n)
    return 0;
  uint8_t f = d[0];
  d++;
  n--;
  char *p = malloc(n + 2);
  if (!p)
    return 0;
  memcpy(p, d, n);
  p[n] = 0;
  p[n + 1] = 0;
  char *s = p + strlen(p) + 1;
  if (s > p + n)
    s = p + n + 1;
  int fl = (f & 1 ? FNM_PERIOD : 0) | (f & 2 ? FNM_PATHNAME : 0) | (f & 4 ? FNM_CASEFOLD : 0) |
           (f & 8 ? FNM_NOESCAPE : 0) | (f & 16 ? FNM_LEADING_DIR : 0) | (f & 32 ? DSH_FNM_EXTMATCH : 0);
  uselocale(f & 64 ? c : u);
  dsh_fnmatch(p, s, fl);
  uselocale(LC_GLOBAL_LOCALE);
  free(p);
  return 0;
}
