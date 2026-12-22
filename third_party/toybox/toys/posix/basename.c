/* basename.c - Return non-directory portion of a pathname
 *
 * Copyright 2012 Tryn Mirell <tryn@mirell.org>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/basename.html


USE_BASENAME(NEWTOY(basename, "^<1z(zero)a(multiple)s(suffix):", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config BASENAME
  bool "basename"
  default y
  help
    usage: basename [-a] [-s SUFFIX] NAME... | NAME [SUFFIX]

    Return non-directory portion of a pathname removing suffix.

    -a		All arguments are names
    -s SUFFIX	Remove suffix (implies -a)
*/

#define FOR_basename
#include "toys.h"

GLOBALS(
  char *s;
)

void basename_main(void)
{
  char **arg, *base, *p;

  if (FLAG(s)) toys.optflags |= FLAG_a;

  if (!FLAG(a)) {
    if (toys.optc>2) help_exit("extra operand '%s'", toys.optargs[2]);
    TT.s = toys.optargs[1];
    toys.optargs[1] = 0;
  }

  for (arg = toys.optargs; *arg; ++arg) {
    // (dialectsh: an empty name stays empty, as GNU)
    if (!**arg) {
      putchar(FLAG(z) ? 0 : '\n');
      continue;
    }
    // Chop off the suffix if provided.
    base = basename(*arg);
    if (TT.s && *TT.s && (p = strend(base, TT.s))) *p = 0;
    printf("%s%c", base, FLAG(z) ? 0 : '\n');
  }
}
