/* pwdx.c - report current directory of a process.
 *
 * Copyright 2013 Lukasz Skalski <l.skalski@partner.samsung.com>

USE_PWDX(NEWTOY(pwdx, "<1a", TOYFLAG_USR|TOYFLAG_BIN))

config PWDX
  bool "pwdx"
  default y
  help
    usage: pwdx PID...

    Print working directory of processes listed on command line.
*/

#include "toys.h"

void pwdx_main(void)
{
  char **optargs;

  for (optargs = toys.optargs; *optargs; optargs++) {
    char *path = toybuf, *end;
    long pid = strtol(*optargs, &end, 10);

    // dialectsh: procps's words, on stderr: a pid that is not one, and one
    // with no process
    if (!**optargs || *end || pid < 1) {
      error_msg("invalid process id: %s", *optargs);
      continue;
    }
    sprintf(toybuf, "/proc/%ld/cwd", pid);
    if (!readlink0(path, toybuf, sizeof(toybuf))) {
      path = errno == ENOENT ? "No such process" : strerror(errno);
      toys.exitval = 1;
      fflush(stdout);
      fprintf(stderr, "%s: %s\n", *optargs, path);
      continue;
    }

    xprintf("%s: %s\n", *optargs, path);
  }
}
