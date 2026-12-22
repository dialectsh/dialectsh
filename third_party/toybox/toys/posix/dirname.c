/* dirname.c - show directory portion of path
 *
 * Copyright 2011 Rob Landley <rob@landley.net>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/dirname.html

USE_DIRNAME(NEWTOY(dirname, "<1z(zero)", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config DIRNAME
  bool "dirname"
  default y
  help
    usage: dirname PATH...

    Show directory portion of path.
*/

#define FOR_dirname
#include "toys.h"

void dirname_main(void)
{
  char **arg;

  // (dialectsh: a root of only slashes is "/", as GNU)
  for (arg = toys.optargs; *arg; ++arg) {
    char *d = dirname(*arg);

    // (dialectsh: -z ends each with NUL)
    printf("%s%c", *d == '/' && !d[strspn(d, "/")] ? "/" : d, FLAG(z) ? 0 : '\n');
  }
}
