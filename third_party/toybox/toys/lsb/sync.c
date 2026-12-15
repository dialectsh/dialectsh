/* sync.c - Write all pending data to disk.
 *
 * Copyright 2007 Rob Landley <rob@landley.net>
 *
 * http://refspecs.linuxfoundation.org/LSB_4.1.0/LSB-Core-generic/LSB-Core-generic/sync.html
 *
 * dialectsh: FILE operands, -d and -f, as coreutils has them: only the named files are synced.

USE_SYNC(NEWTOY(sync, "d(data)f(file-system)", TOYFLAG_BIN))

config SYNC
  bool "sync"
  default y
  help
    usage: sync [-d|-f] [FILE...]

    Write pending cached data to disk (synchronize), blocking until done.
    With FILEs, only those files.

    -d	File data only, not its metadata
    -f	The file systems that hold the FILEs
*/

#define FOR_sync
#include "toys.h"

void sync_main(void)
{
  char **arg;

  if (FLAG(d) && FLAG(f)) error_exit("cannot specify both --data and --file-system");
  if (FLAG(d) && !*toys.optargs) error_exit("--data needs at least one argument");
  if (!*toys.optargs) {
    sync();
    return;
  }
  for (arg = toys.optargs; *arg; arg++) {
    // dialectsh: a policy is asked about a directory operand too
    int fd = vp_openask(*arg, O_RDONLY|O_NONBLOCK|O_CLOEXEC), r;

    if (fd < 0 && errno == EACCES) fd = vp_openask(*arg, O_WRONLY|O_NONBLOCK|O_CLOEXEC);
    if (fd < 0) {
      perror_msg("error opening '%s'", *arg);
      continue;
    }
    r = FLAG(f) ? syncfs(fd) : FLAG(d) ? fdatasync(fd) : fsync(fd);
    if (r) perror_msg("error syncing '%s'", *arg);
    // dialectsh: a failed close (a delayed write error) is reported too
    if (close(fd) && !r) perror_msg("error closing '%s'", *arg);
  }
}
