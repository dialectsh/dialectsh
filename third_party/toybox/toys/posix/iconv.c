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

#if !defined(__GLIBC__)
// dialectsh: another C library (musl) writes '*' for a character the target
// can't hold, counts it in iconv()'s positive return and goes on, so the data
// is lost without an error. Without a //SUFFIX, convert one character at a
// time (the input given a byte more until it holds a whole one) and report a
// substituted character as glibc does: EILSEQ, input and output left before it
static size_t strict_iconv(char **in, size_t *inlen, char **out, size_t *outlen)
{
  while (*inlen) {
    char *i, *o;
    size_t k = 0, il, ol, r;

    do {
      i = *in, o = *out, il = ++k, ol = *outlen;
      errno = 0;
      r = iconv(TT.ic, &i, &il, &o, &ol);
    } while (r == (size_t)-1 && errno == EINVAL && k < *inlen);
    if (r == (size_t)-1) return r;
    if (r) {
      errno = EILSEQ;
      return -1;
    }
    *inlen -= i-*in;
    *in = i, *out = o, *outlen = ol;
  }
  return 0;
}
#endif

// dialectsh: as GNU iconv, input that can't be converted stops the
// conversion with a diagnostic (status 1); -c drops it and goes on, but the
// status is still 1; a sequence cut by the end of the input is an error
static void do_iconv(int fd, char *name)
{
  char *outstart = toybuf+2048;
  size_t outlen, inlen = 0, r;
  long long pos = 0;
  int readlen = 1, e = 0;

  for (;;) {
    char *in = toybuf, *out = outstart;

    if (readlen && 0>(readlen = read(fd, in+inlen, 2048-inlen))) {
      perror_msg("read '%s'", name);
      return;
    }
    inlen += readlen;
    // (dialectsh: after E2BIG once more with no input: a //TRANSLIT descriptor
    // writes what it kept and reports a skipped character (core/iconv.c))
    if (!inlen && e != E2BIG) break;

    outlen = 2048;
    errno = 0;
#if !defined(__GLIBC__)
    if (!strstr(TT.t, "//")) r = strict_iconv(&in, &inlen, &out, &outlen);
    else
#endif
    r = iconv(TT.ic, &in, &inlen, &out, &outlen);
    e = r == (size_t)-1 ? errno : 0;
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

  // dialectsh: GNU iconv's words for the side that is not supported
  if ((iconv_t)-1 == (TT.ic = iconv_open(TT.t, TT.f))) {
    iconv_t from = iconv_open("UTF-8", TT.f), to = iconv_open(TT.t, "UTF-8");
    char *msg;

    if (from != (iconv_t)-1) iconv_close(from);
    if (to != (iconv_t)-1) iconv_close(to);
    if (from == (iconv_t)-1 && to == (iconv_t)-1)
      msg = xmprintf("conversions from `%s' and to `%s' are not supported", TT.f, TT.t);
    else if (from == (iconv_t)-1) msg = xmprintf("conversion from `%s' is not supported", TT.f);
    else if (to == (iconv_t)-1) msg = xmprintf("conversion to `%s' is not supported", TT.t);
    else msg = xmprintf("conversion from `%s' to `%s' is not supported", TT.f, TT.t);
    error_msg("%s\nTry `iconv --help' or `iconv --usage' for more information.", msg);
    xexit();
  }
  // (dialectsh: an input that will not open is named as GNU iconv names it)
  if (!toys.optc) do_iconv(0, "-");
  else for (char **ss = toys.optargs; *ss; ss++) {
    int fd = strcmp(*ss, "-") ? open(*ss, O_RDONLY|O_CLOEXEC) : 0;

    if (fd < 0) {
      error_msg("cannot open input file `%s': %s", *ss, strerror(errno));
      continue;
    }
    do_iconv(fd, *ss);
    if (fd) close(fd);
  }
  // dialectsh: return a stateful encoding to its initial shift state
  {
    char *out = toybuf+2048;
    size_t outlen = 2048;

    if (iconv(TT.ic, 0, 0, &out, &outlen) != (size_t)-1 && out != toybuf+2048)
      xwrite(1, toybuf+2048, out-(toybuf+2048));
  }
  if (CFG_TOYBOX_FREE) iconv_close(TT.ic);
}
