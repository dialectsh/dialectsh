/* mkdir.c - Make directories
 *
 * Copyright 2012 Georgi Chorbadzhiyski <georgi@unixsol.org>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/mkdir.html

USE_MKDIR(NEWTOY(mkdir, "<1"SKIP_TOYBOX_LSM_NONE("Z:")"vp(parent)(parents)m:", TOYFLAG_BIN|TOYFLAG_UMASK|TOYFLAG_MOREHELP(!CFG_TOYBOX_LSM_NONE)|TOYFLAG_GNUOPTS))

config MKDIR
  bool "mkdir"
  default y
  help
    usage: mkdir [-vp] ![!-!Z! !c!o!n!t!e!x!t!]! [-m MODE] [DIR...]

    Create one or more directories.

    -m	Set permissions of directory to mode
    -p	Make parent directories as needed
    -v	Verbose
    !-Z	Set security context
*/

#define FOR_mkdir
#include "toys.h"

GLOBALS(
  char *m, *Z;
)

void mkdir_main(void)
{
  char **s;
  mode_t mode = (0777&~toys.old_umask);

  if (FLAG(Z)) if (0>lsm_set_create(TT.Z)) perror_exit("-Z '%s' failed", TT.Z);

  // dialectsh: a MODE without who (=rx) honours the umask, as GNU's; the
  // applet cleared it (TOYFLAG_UMASK), so it is put back while MODE is read
  if (TT.m) {
    umask(toys.old_umask);
    mode = string_to_mode(TT.m, 0777);
    umask(0);
  }

  // Note, -p and -v flags line up with mkpathat() flags
  for (s=toys.optargs; *s; s++) {
    if (mkpathat(AT_FDCWD, *s, mode, (toys.optflags&7)|MKPATHAT_MKLAST|(TT.m ? MKPATHAT_MODE : 0)))
      perror_msg("cannot create directory '%s'", *s);
  }
}
