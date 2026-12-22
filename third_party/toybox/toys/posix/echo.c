/* echo.c - echo supporting -n and -e.
 *
 * Copyright 2007 Rob Landley <rob@landley.net>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/echo.html
 *
 * Deviations from posix: we parse command line options, as Linux has
 * consistently done since 1992. Posix defaults -e to on, we require -e.
 * An argument -- is printed, as GNU echo and the shells' echo do (a call
 * through env, nice or xargs reaches this applet).

USE_ECHO(NEWTOY(echo, "^?Een[-eE]", TOYFLAG_BIN|TOYFLAG_MAYFORK|TOYFLAG_LINEBUF))

config ECHO
  bool "echo"
  default y
  help
    usage: echo [-Een] [ARG...]

    Write each argument to stdout, one space between each, followed by a newline.

    -E	Print escape sequences literally (default)
    -e	Process the following escape sequences:
    	\\  Backslash		\0NNN Octal (1-3 digit)	\xHH Hex (1-2 digit)
    	\a  Alert (beep/flash)	\b  Backspace		\c  Stop here (no \n)
    	\f  Form feed		\n  Newline		\r  Carriage return
    	\t  Horizontal tab	\v  Vertical tab
    -n	No trailing newline
*/

#define FOR_echo
#include "toys.h"

void echo_main(void)
{
  int i = 0, n = 0, dash = 0;
  char *arg, *c, out[8];

  // (dialectsh: under POSIXLY_CORRECT only a first -n is an option and
  // escapes are always read, as GNU echo)
  if (getenv("POSIXLY_CORRECT")) {
    char **a = toys.argv+1;

    toys.optflags = FLAG_e;
    if (*a && !strcmp(*a, "-n")) {
      toys.optflags |= FLAG_n;
      a++;
    }
    toys.optargs = a;
    for (toys.optc = 0; a[toys.optc]; toys.optc++);
    dash = 1;
  }

  // lib/args.c took a -- that ended the options: it is an operand here
  while (!dash && toys.argv[n]) n++;
  if (dash) dash = 0;
  else if (n-1>toys.optc && !strcmp(toys.argv[n-1-toys.optc], "--")) {
    xprintf("--");
    dash = 1;
  }
  while ((arg = toys.optargs[i])) {
    if (i++ || dash) putchar(' ');

    // Should we output arg verbatim?

    if (!FLAG(e)) {
      xprintf("%s", arg);
      continue;
    }

    // Handle -e

    for (c = arg; *c; ) {
      unsigned u;

      if (*c == '\\' && c[1] == 'c') return;
      // (dialectsh: \NNN, \0NNN and \xHH are bytes, as GNU echo)
      if (*c == '\\' && ((c[1] >= '0' && c[1] <= '7') || (c[1] == 'x' && isxdigit(c[2])))) {
        int k, base = c[1] == 'x' ? 16 : 8, max = base == 16 ? 2 : 3;

        c += 1 + (c[1] == 'x' || c[1] == '0');
        for (u = k = 0; k < max && (base == 16 ? isxdigit(*c) : (*c >= '0' && *c <= '7')); k++, c++)
          u = u*base + (isdigit(*c) ? *c-'0' : (*c|32)-'a'+10);
        putchar(u);
        continue;
      }
      if ((u = unescape2(&c, 1))<128) putchar(u);
      else printf("%.*s", (int)wcrtomb(out, u, 0), out);
    }
  }

  // Output "\n" if no -n
  if (!FLAG(n)) putchar('\n');
}
