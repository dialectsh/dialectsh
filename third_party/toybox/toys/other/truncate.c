/* truncate.c - set file length, extending sparsely if necessary
 *
 * Copyright 2011 Rob Landley <rob@landley.net>

USE_TRUNCATE(NEWTOY(truncate, "<1r(reference):s(size):c(no-create)", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config TRUNCATE
  bool "truncate"
  default y
  help
    usage: truncate [-c] -s SIZE file...

    Set length of file(s), extending sparsely if necessary.

    -c	Don't create file if it doesn't exist
    -s	New size (with optional prefix and suffix)

    SIZE prefix: + add, - subtract, < shrink to, > expand to,
                 / multiple rounding down, % multiple rounding up
    SIZE suffix: k=1024, m=1024^2, g=1024^3, t=1024^4, p=1024^5, e=1024^6
*/

#define FOR_truncate
#include "toys.h"

GLOBALS(
  char *s, *r;

  long long size, rsize;
  int type;
)

static void do_truncate(int fd, char *name)
{
  long long size, grow = 0;

  if (TT.type == -1) size = TT.size;
  else {
    // (dialectsh: with -r the relative size works from the reference's)
    long long amount = FLAG(r) ? TT.rsize : TT.size;

    size = FLAG(r) ? TT.size : fdlength(fd);
    if (!TT.type) grow = amount;
    else if (TT.type==1) size -= minof(size, amount);
    else if (TT.type<4) {
      if ((TT.type==2) ? (size <= amount) : (size >= amount)) return;
      size = amount;
    } else {
      long long rem = size%amount;

      if (TT.type==4) size -= rem;
      else if (rem) grow = amount-rem;
    }
    if (__builtin_add_overflow(size, grow, &size)) {
      error_msg("size overflow: %s", name);
      return;
    }
  }
  if (ftruncate(fd, size)) perror_msg("'%s' to '%lld'", name, size);
}

void truncate_main(void)
{
  char **names = toys.optargs;
  int cr = !FLAG(c);
  struct stat st;

  // dialectsh: -r/--reference, and GNU's words
  if (!FLAG(s) && !FLAG(r))
    help_exit("you must specify either '--size' or '--reference'");
  if (FLAG(s)) {
    if (-1 != (TT.type = stridx("+-<>/%", *TT.s))) TT.s++;
    TT.size = atolx_range(TT.s, TT.type>=4 ? 1 : 0, LLONG_MAX);
  } else TT.type = -1;
  if (FLAG(r)) {
    if (stat(TT.r, &st)) perror_exit("cannot stat '%s'", TT.r);
    if (FLAG(s) && TT.type == -1)
      help_exit("you must specify a relative '--size' with '--reference'");
    // the reference's size is the base the relative size works from
    TT.rsize = TT.size;
    TT.size = st.st_size;
    if (TT.type == -1) TT.size = st.st_size;
  }

  // Create files with mask rwrwrw.
  // Nonexistent files are only an error if we're supposed to create them.
  // (dialectsh: every other reason is one with -c too, "-" is a file of that
  // name, as GNU, and a failed close is told. A FIFO without a reader is
  // refused at once, not waited for)
  for (; *names; names++) {
    int fd = xnotstdio(open(*names,
      O_WRONLY|O_CLOEXEC|O_NONBLOCK|(cr ? O_CREAT : 0), 0666));

    if (fd<0) {
      if (cr || errno != ENOENT)
        perror_msg("cannot open '%s' for writing", *names);
      continue;
    }
    do_truncate(fd, *names);
    if (close(fd)) perror_msg("failed to close '%s'", *names);
  }
}
