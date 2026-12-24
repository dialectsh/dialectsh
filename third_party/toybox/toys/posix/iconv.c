/* iconv.c - Convert character encoding
 *
 * Copyright 2014 Felix Janda <felix.janda@posteo.de>
 *
 * See http://pubs.opengroup.org/onlinepubs/9699919799/utilities/iconv.html
 *
 * Deviations from posix: no idea how to implement -l

USE_ICONV(NEWTOY(iconv, "\377(dropped-status)cst:f:", TOYFLAG_USR|TOYFLAG_BIN))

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

  void *ic, *dec, *plain;
  int drop;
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

// dialectsh: how many of the len bytes at in -c drops: the character that TO
// lacks (one more byte at a time until FROM's decoder takes it: the second byte
// of a SHIFT_JIS character can be an ASCII letter, which is not to stay), or
// what is no character, one unit of FROM (4 bytes of UTF-32, not 1)
static size_t dropped(char *in, size_t len)
{
  size_t k = 1, unit = vp_iconv_unit(TT.f);

  if (!TT.dec) TT.dec = iconv_open("UTF-32LE", TT.f);
  if (TT.dec != (iconv_t)-1) for (; k <= len && k <= 16; k++) {
    char buf[64], *i = in, *o = buf;
    size_t il = k, ol = sizeof(buf);

    iconv(TT.dec, 0, 0, 0, 0);
    if (iconv(TT.dec, &i, &il, &o, &ol) != (size_t)-1) return k;
    if (errno != EINVAL) break;
  }

  return unit < len ? unit : len;
}

// dialectsh: whether -c's call of iconv() on this input drops something. With
// //IGNORE the library says so only when the call does not end for another
// reason (E2BIG). A descriptor without it, given the same input and room, goes
// the same way up to the first character dropped, and is not needed after it
static void watch_drop(char *in, size_t inlen, size_t outlen)
{
  char *out = libbuf;

  if (!TT.plain || TT.drop) return;
  errno = 0;
  if (iconv(TT.plain, &in, &inlen, &out, &outlen) == (size_t)-1
      && errno == EILSEQ) TT.drop = 1;
}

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
    watch_drop(in, inlen, outlen);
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
      if (!FLAG(c)) {
        error_msg("illegal input sequence at position %lld", pos);
        return;
      }
      TT.drop = 1;
      // //IGNORE goes on by itself and reports EILSEQ at the end of a call: what
      // is left, if anything, is converted by the next one
      if (inlen && in == toybuf && out == outstart) {
        size_t n = dropped(in, inlen);

        in += n;
        inlen -= n;
        pos += n;
      }
    } else if (r == (size_t)-1 && e == EINVAL && !readlen) {
      toys.exitval = 1;
      error_msg("incomplete character or shift sequence at end of buffer");
      return;
    }
    memmove(toybuf, in, inlen);
  }
}

// dialectsh: the status with --dropped-status when characters were dropped and
// nothing else failed: proto/lib/cmd/iconv.lua asks for it, to write the file of
// -o then, and makes it 1. Without that option it is 1, as GNU iconv's
#define DROPPED 4

void iconv_main(void)
{
  char *to;

  if (!TT.t) TT.t = "UTF-8";
  if (!TT.f) TT.f = "UTF-8";

  to = TT.t;
#if defined(__GLIBC__)
  // dialectsh: -c as GNU iconv has it: the library drops what does not convert,
  // and so keeps the shift state of ISO-2022-JP, UTF-7 and the like
  if (FLAG(c)) {
    to = xmprintf("%s%sIGNORE", to, strstr(to, "//") ? "," : "//");
    if ((TT.plain = iconv_open(TT.t, TT.f)) == (iconv_t)-1) TT.plain = 0;
  }
#endif
  // dialectsh: GNU iconv's words for the side that is not supported
  if ((iconv_t)-1 == (TT.ic = iconv_open(to, TT.f))) {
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
  if (TT.drop && !toys.exitval) toys.exitval = FLAG(X7F) ? DROPPED : 1;
  if (CFG_TOYBOX_FREE) iconv_close(TT.ic);
}
