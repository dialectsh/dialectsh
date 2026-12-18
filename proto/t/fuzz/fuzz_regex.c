// SPDX-License-Identifier: MIT
// fuzz_regex.c - dialectsh's one regex engine (third_party/freebsd-regex, adapted by core/rxport.h: grep, sed, find
// -regex, expr, vp.regex and bash's =~ all match with it), coverage-guided under ASan and UBSan, each input's time
// bounded by the driver (-T). Input: two flag bytes, an offset byte, the pattern, a NUL, the subject.
//   a: 1 REG_EXTENDED, 2 REG_ICASE, 4 REG_NEWLINE, 8 REG_NOSUB, 16 REG_NOTBOL, 32 REG_NOTEOL, 64 the C locale (else
//      C.UTF-8), 128 REG_STARTEND
//   b, c: REG_STARTEND's rm_so (b) and rm_eo (rm_so + c), anywhere in the subject, inside a character included
// Each compiled pattern runs on the subject as a string (to its first NUL), on [rm_so, rm_eo) with REG_STARTEND (the
// subject in a buffer of exactly its length, so a read past rm_eo is ASan's), and in the loop of toybox's sed s///g
// and grep -o: from each match's end, one byte on after an empty match. Every answer must lie in what was searched:
// rm_so <= rm_eo, the subexpressions inside the match, or -1. A back-reference that backtracks too long answers
// REG_ESPACE (engine.c's RX_BACKREF_BUDGET), so a timeout is a finding. MIT
#define _GNU_SOURCE
#include <locale.h>
#include <regex.h>
#include <stdlib.h>
#include <string.h>
#include "fz.h"
#define NM 10
static void check(const regex_t *re, int r, const regmatch_t *m, regoff_t so, regoff_t eo, int nosub) {
  if (r != 0 && r != REG_NOMATCH && r != REG_ESPACE)
    abort();
  if (r || nosub)
    return;
  if (m[0].rm_so < so || m[0].rm_so > m[0].rm_eo || m[0].rm_eo > eo)
    abort();
  for (size_t i = 1; i < NM; i++) {
    if (m[i].rm_so == -1 && m[i].rm_eo == -1)
      continue;
    if (i > re->re_nsub || m[i].rm_so < m[0].rm_so || m[i].rm_so > m[i].rm_eo || m[i].rm_eo > m[0].rm_eo)
      abort();
  }
}
int LLVMFuzzerTestOneInput(const uint8_t *d, size_t n) {
  static locale_t u, c;
  if (!c) {
    c = newlocale(LC_ALL_MASK, "C", 0);
    u = newlocale(LC_ALL_MASK, "C.UTF-8", 0);
    if (!u)
      u = c;
  }
  if (n < 3)
    return 0;
  uint8_t a = d[0], b = d[1], k = d[2];
  d += 3;
  n -= 3;
  const uint8_t *z = memchr(d, 0, n);
  size_t pl = z ? (size_t)(z - d) : n;
  char *pat = malloc(pl + 1);
  if (!pat)
    return 0;
  memcpy(pat, d, pl);
  pat[pl] = 0;
  size_t sl = z ? n - pl - 1 : 0;
  char *s = malloc(sl ? sl : 1);
  char *sz = malloc(sl + 1);
  if (!s || !sz) {
    free(pat);
    free(s);
    free(sz);
    return 0;
  }
  memcpy(s, z ? z + 1 : d, sl);
  memcpy(sz, s, sl);
  sz[sl] = 0;
  int cf = (a & 1 ? REG_EXTENDED : 0) | (a & 2 ? REG_ICASE : 0) | (a & 4 ? REG_NEWLINE : 0) | (a & 8 ? REG_NOSUB : 0);
  int ef = (a & 16 ? REG_NOTBOL : 0) | (a & 32 ? REG_NOTEOL : 0);
  uselocale(a & 64 ? c : u);
  regex_t re;
  char err[128];
  int r = regcomp(&re, pat, cf);
  if (r) {
    regerror(r, &re, err, sizeof err);
    goto out;
  }
  regmatch_t m[NM];
  // the string
  memset(m, 0x5a, sizeof m);
  r = regexec(&re, sz, NM, m, ef);
  check(&re, r, m, 0, (regoff_t)strlen(sz), cf & REG_NOSUB);
  if (r == REG_ESPACE)
    regerror(r, &re, err, sizeof err);
  // [rm_so, rm_eo) of a buffer without a NUL
  if (a & 128) {
    regoff_t so = (regoff_t)(b % (sl + 1)), eo = so + (regoff_t)(k % (sl - (size_t)so + 1));
    memset(m, 0x5a, sizeof m);
    m[0].rm_so = so;
    m[0].rm_eo = eo;
    r = regexec(&re, s, NM, m, ef | REG_STARTEND);
    check(&re, r, m, so, eo, cf & REG_NOSUB);
  }
  // sed s///g and grep -o: every match, one byte on after an empty one
  if (!(cf & REG_NOSUB)) {
    regoff_t at = 0;
    int left = 64;
    while (at <= (regoff_t)sl && left--) {
      m[0].rm_so = at;
      m[0].rm_eo = (regoff_t)sl;
      r = regexec(&re, s, NM, m, ef | REG_STARTEND);
      check(&re, r, m, at, (regoff_t)sl, 0);
      if (r)
        break;
      at = m[0].rm_eo > m[0].rm_so ? m[0].rm_eo : m[0].rm_eo + 1;
    }
  }
  regfree(&re);
out:
  uselocale(LC_GLOBAL_LOCALE);
  free(pat);
  free(s);
  free(sz);
  return 0;
}
