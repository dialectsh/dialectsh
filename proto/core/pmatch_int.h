// SPDX-License-Identifier: MIT
// pmatch_int.h - what core/pmatch.c (the run) and core/pmatch_cc.c (the pattern's reading and its graph) share. MIT
#ifndef PMATCH_INT_H
#define PMATCH_INT_H
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <fnmatch.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include "pmatch.h"

// limits: groups nested deeper than PMDEPTH, a graph over PMKEYS thread states, copies of the pattern over PMBYTES,
// more than PMSETS watchers or sets or PMPOOL of their items, thread tables over PMSTAMPS bytes (all depths), more than
// PMWORK steps plus PMWORKCH per byte of the string: an error, not a crash
#ifndef PMDEPTH
#define PMDEPTH 512
#endif
#define PMKEYS ((size_t)1 << 24)
#define PMBYTES ((size_t)1 << 26)
#define PMSETS (1 << 22)
#define PMPOOL ((size_t)1 << 25)
#define PMSTAMPS ((size_t)1 << 28)
// (a step: a thread popped or taken, a closure, an item of a set interned; 30 to 250 million a second at -O2. The
// longest real matches, t/pmatch/limits.c over a million characters, take at most 15 steps a character: 16 a
// character keeps them for any length, and 1e7 more is plenty for a large pattern over a short string. A hostile
// pattern stops in about 0.15 s on a short string and 0.4 s on a million characters, not the 14-35 s of 2e9)
#ifndef PMWORK
#define PMWORK 10000000LL
#endif
#ifndef PMWORKCH
#define PMWORKCH 16LL
#endif

typedef struct {
  int fl, mb;
} Pm;

// nodes: LIT takes character c, ANY a character (?), QANY one after a star (no leading-period rule), BRK one of the
// bracket bp..be; each then goes to next. STARG checks a star's leading period, STAR takes characters and may leave
// for next (a: the exit must be followed by a character before the end of its text, at level lvl). SPLIT goes to
// each of its targets tg[t0 .. t0+nt), NEG is a !( ) group (targets: its alternatives, next: the rest), END ends a
// text of level lvl: A_ACCEPT the pattern, A_LOOP a round of a *( ) or +( ) group (on to next), A_SUB an alternative
// of a !( ). DEAD goes nowhere.
enum { N_DEAD, N_LIT, N_ANY, N_QANY, N_BRK, N_STARG, N_STAR, N_SPLIT, N_NEG, N_END };
enum { A_ACCEPT, A_LOOP, A_SUB };
typedef struct {
  unsigned char t, a;
  int next, lvl, c, t0, nt;
  const char *bp, *be;
} Node;

// a text: the pattern (ROOT), an alternative of a *( ) +( ) !( ) group, matched by itself (ISO), or an alternative
// of a @( ) ?( ) group with the rest of its text after it (BUF: glibc and bash match them as one pattern). s[0..n)
// is known; a BUF is not copied (n = altlen < len) until a token at its end needs what follows
typedef struct {
  const char *s;
  size_t n, len, restoff, altlen;
  int kind, parent, lvl, depth, end, act, loop;
  int *memo;
  char *own;
} Text;
enum { T_ROOT, T_ISO, T_BUF };
typedef struct {
  int node, text;
  size_t off;
} Work;
typedef struct {
  Pm m;
  Node *nd;
  int nn, ncap, *tg, ntg, tgcap;
  Text *tx;
  int ntx, txcap;
  Work *wl;
  int nwl, wlcap;
  size_t bytes;
  int maxlvl, start;
  const char *why;
} Prog;

int ch(const Pm *m, const char **s, const char *e);
int same(const Pm *m, int a, int b);
int bracket(const Pm *m, const char *p, const char *e, int c);
int pm_compile(Prog *P, const char *pat);
void pm_free(Prog *P);
#endif
