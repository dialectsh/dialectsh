/* factor.c - Factor integers
 *
 * Copyright 2014 Rob Landley <rob@landley.net>
 *
 * See https://man7.org/linux/man-pages/man1/factor.1.html
 *
 * -h and -x options come from https://man.netbsd.org/factor.6

USE_FACTOR(NEWTOY(factor, "?h(exponents)x", TOYFLAG_USR|TOYFLAG_BIN))

config FACTOR
  bool "factor"
  default y
  help
    usage: factor [-hx] NUMBER...

    Factor integers.

    -h	Human readable: show repeated factors as x^n
    -x	Hexadecimal output
*/

#define FOR_factor
#include "toys.h"

static void factor(char *s)
{
  unsigned long long l, ll, lll;
  char *pat1 = FLAG(x) ? " %llx" : " %llu", *pat2 = FLAG(x) ? "^%x" : "^%u";

  for (;;) {
    char *tok, *e;
    int ii;

    // dialectsh: as GNU factor, a number is decimal (010 is ten) and not
    // negative; 0 and 1 have no prime factors
    while(isspace(*s)) s++;
    if (!*(tok = s)) return;
    if (*s=='+') s++;

    errno = 0;
    l = isdigit(*s) ? strtoull(s, &s, 10) : 0;
    if (!isdigit(tok[*tok=='+']) || errno || (*s && !isspace(*s))) {
      for (e = s; *e && !isspace(*e);) e++;
      if (errno == ERANGE) error_msg("'%.*s' is too large", (int)(e-tok), tok);
      else error_msg("'%.*s' is not a valid positive integer", (int)(e-tok),
        tok);
      s = e;
      continue;
    }

    printf(pat1+1, l);
    xputc(':');

    // test 2 and odd numbers until square is > remainder or integer wrap.
    for (ll = 2;; ll += 1+(ll!=2)) {
      lll = ll*ll;
      if (lll>l || lll<ll) {
        if (l>1) printf(pat1, l);
        break;
      }
      for (ii = 0; !(l%ll); ii++) {
        if (!ii || !FLAG(h)) printf(pat1, ll);
        l /= ll;
      }
      if (ii>1 && FLAG(h)) printf(pat2, ii);
    }
    xputc('\n');
  }
}

void factor_main(void)
{
  char *s = 0, **ss;
  size_t len = 0;

  if (toys.optc) for (ss = toys.optargs; *ss; ss++) factor(*ss);
  else for (;;) {
    if (-1 == getline(&s, &len, stdin)) break;
    factor(s);
  }
}
