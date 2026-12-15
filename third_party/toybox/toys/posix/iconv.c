/* iconv.c - Convert character encoding
 *
 * Copyright 2014 Felix Janda <felix.janda@posteo.de>
 *
 * See http://pubs.opengroup.org/onlinepubs/9699919799/utilities/iconv.html
 *
 * Deviations from posix: no idea how to implement -l

USE_ICONV(NEWTOY(iconv, "cst:f:", TOYFLAG_USR|TOYFLAG_BIN))

config ICONV
  bool "iconv"
  default y
  help
    usage: iconv [-f FROM] [-t TO] [FILE...]

    Convert character encoding of files.

    -c	Omit invalid chars
    -f	Convert from (default UTF-8)
    -t	Convert to   (default UTF-8)
*/

#define FOR_iconv
#include "toys.h"
#include <iconv.h>

GLOBALS(
  char *f, *t;

  void *ic;
)

// dialectsh: as GNU iconv, input that can't be converted stops the
// conversion with a diagnostic (status 1); -c drops it and goes on, but the
// status is still 1; a sequence cut by the end of the input is an error
static void do_iconv(int fd, char *name)
{
  char *outstart = toybuf+2048;
  size_t outlen, inlen = 0, r;
  long long pos = 0;
  int readlen = 1, e;

  for (;;) {
    char *in = toybuf, *out = outstart;

    if (readlen && 0>(readlen = read(fd, in+inlen, 2048-inlen))) {
      perror_msg("read '%s'", name);
      return;
    }
    inlen += readlen;
    if (!inlen) break;

    outlen = 2048;
    errno = 0;
    r = iconv(TT.ic, &in, &inlen, &out, &outlen);
    e = errno;
    pos += in-toybuf;
    if (out != outstart) xwrite(1, outstart, out-outstart);
    if (r == (size_t)-1 && e == EILSEQ) {
      toys.exitval = 1;
      if (!FLAG(c)) {
        error_msg("illegal input sequence at position %lld", pos);
        return;
      }
      // //IGNORE consumes the whole buffer and still reports EILSEQ: nothing left to skip
      if (inlen) {
        in++;
        inlen--;
        pos++;
      }
    } else if (r == (size_t)-1 && e == EINVAL && !readlen) {
      toys.exitval = 1;
      error_msg("incomplete character or shift sequence at end of buffer");
      return;
    }
    memmove(toybuf, in, inlen);
  }
}

void iconv_main(void)
{
  if (!TT.t) TT.t = "UTF-8";
  if (!TT.f) TT.f = "UTF-8";

  if ((iconv_t)-1 == (TT.ic = iconv_open(TT.t, TT.f)))
    perror_exit("%s/%s", TT.t, TT.f);
  loopfiles(toys.optargs, do_iconv);
  // dialectsh: return a stateful encoding to its initial shift state
  {
    char *out = toybuf+2048;
    size_t outlen = 2048;

    if (iconv(TT.ic, 0, 0, &out, &outlen) != (size_t)-1 && out != toybuf+2048)
      xwrite(1, toybuf+2048, out-(toybuf+2048));
  }
  if (CFG_TOYBOX_FREE) iconv_close(TT.ic);
}
