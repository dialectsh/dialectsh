/* cat.c - copy inputs to stdout.
 *
 * Copyright 2006 Rob Landley <rob@landley.net>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/cat.html

USE_CAT(NEWTOY(cat, "n(number)b(number-nonblank)s(squeeze-blank)A(show-all)E(show-ends)T(show-tabs)uv(show-nonprinting)te", TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config CAT
  bool "cat"
  default y
  help
    usage: cat [-AETbenstuv] [FILE...]

    Copy (concatenate) files to stdout.  If no files listed, copy from stdin.
    Filename "-" is a synonym for stdin.

    -A	Same as -vET (--show-all)
    -E	Mark each newline with $, a CR before it as ^M (--show-ends)
    -T	Show tabs as ^I (--show-tabs)
    -b	Number nonblank lines (--number-nonblank), overrides -n
    -e	Same as -vE
    -n	Number all lines, %6d and a tab (--number)
    -s	Squeeze repeated blank lines into one (--squeeze-blank)
    -t	Same as -vT
    -u	Copy one byte at a time (slow)
    -v	Display nonprinting characters as escape sequences with M-x for
    	high ascii characters (>127), and ^x for other nonprinting chars
    --show-nonprinting  Same as -v
*/

#define FOR_cat
#define FORCE_FLAGS
#include "toys.h"

// cr: a carriage return held back, which -E shows as ^M before a newline (GNU)
// line, bol, blank: -n/-b/-s state that goes on across files (GNU): the last
// line number, at the start of a line, the previous line was empty
GLOBALS(
  int cr, bol, blank;
  long line;
)

// Return the extra bytes needed for this character, optionally writing it.
// *cr holds a carriage return back until the next byte shows whether -E marks
// it (GNU cat: \r\n is ^M$, also across files). -v marks every CR anyway.
static int cat_byte(unsigned char c, int emit, int *cr)
{
  int extra = 0;

  if (*cr) {
    *cr = 0;
    if (c=='\n') {
      if (emit) printf("^M$\n");
      return 2;
    }
    if (emit) xputc('\r');
  }
  if (c=='\r' && FLAG(E) && !FLAG(v)) {
    *cr = 1;
    return 0;
  }
  if (c>127 && FLAG(v)) {
    if (emit) printf("M-");
    extra = 2;
    c -= 128;
    if (c<32) {
      if (emit) printf("^%c", c+'@');
      return extra+1;
    }
  }
  if (c==127 && FLAG(v)) {
    if (emit) printf("^?");
    return extra+1;
  }
  if (c=='\n') {
    if (FLAG(E)) {
      if (emit) xputc('$');
      extra++;
    }
  } else if (c<32 && (c=='\t' ? FLAG(T) : FLAG(v))) {
    if (emit) printf("^%c", c+'@');
    return extra+1;
  }
  if (emit) xputc(c);

  return extra;
}

// -n, -b and -s act at the start of each line, then the byte goes on to cat_byte
static void cat_line_byte(unsigned char c)
{
  if (TT.bol) {
    if (c=='\n') {
      if (FLAG(s) && TT.blank) return;
      TT.blank = 1;
      if (FLAG(n) && !FLAG(b)) printf("%6ld\t", ++TT.line);
    } else {
      TT.blank = 0;
      if (FLAG(n) || FLAG(b)) printf("%6ld\t", ++TT.line);
    }
  }
  TT.bol = c=='\n';
  cat_byte(c, 1, &TT.cr);
}

static void do_cat(int fd, char *name)
{
  int size = FLAG(u) ? 1 : sizeof(toybuf);
  int convert = toys.optflags&~FLAG_u;
  ssize_t i, len;
  char *buf = toybuf;
  struct stat in, out;
  off_t start;
  int cr;

  if (!fstat(1, &out) && S_ISREG(out.st_mode) && !fstat(fd, &in)
      && same_file(&in, &out)) {
    int flags;
    off_t pos;

    if (!in.st_size) return;
    // (the room check below cannot count line numbers or squeezed lines)
    if (FLAG(n) || FLAG(b) || FLAG(s)) goto alias;
    if ((convert && fflush(stdout))
        || (flags = fcntl(1, F_GETFL))<0
        || (flags&O_APPEND) || (pos = lseek(1, 0, SEEK_CUR))<0
        || (start = lseek(fd, 0, SEEK_CUR))<pos) goto alias;

    // Equal offsets are safe only if reading leaves the write position alone.
    if (start==pos) {
      int input = fcntl(fd, F_GETFL);

      if (input<0) goto alias;
      if ((input&O_ACCMODE)==(flags&O_ACCMODE)
#ifdef F_DUPFD_QUERY
          && fcntl(fd, F_DUPFD_QUERY, 1)
#endif
      ) goto alias;
    }

    if (convert) {
      off_t room = start-pos;

      // Check the entire suffix before writing any of it.
      if (start>in.st_size || in.st_size-start>SSIZE_MAX) goto alias;
      len = in.st_size-start;
      if (!len) return;
      buf = xmalloc(len);
      if (readall(fd, buf, len)!=len) goto alias;
      cr = TT.cr;
      for (i = 0; i<len; i++) if ((room -= cat_byte(buf[i], 0, &cr))<0) goto alias;
    }
  }

  for(;;) {
    if (buf==toybuf) len = read(fd, buf, size);
    if (len<0) perror_msg_raw(name);
    if (len<1) break;
    if (convert) {
      for (i = 0; i<len; i++) cat_line_byte(buf[i]);
      if (buf!=toybuf) {
        free(buf);
        return;
      }
    } else xwrite(1, toybuf, len);
  }
  return;

alias:
  if (buf!=toybuf) {
    lseek(fd, start, SEEK_SET);
    free(buf);
  }
  error_msg("%s: input file is output file", name);
}

void cat_main(void)
{
  // GNU and BSD: -A is -vET, -e is -vE, -t is -vT
  if (FLAG(A)) toys.optflags |= FLAG_v|FLAG_E|FLAG_T;
  if (FLAG(e)) toys.optflags |= FLAG_v|FLAG_E;
  if (FLAG(t)) toys.optflags |= FLAG_v|FLAG_T;
  TT.cr = TT.blank = TT.line = 0;
  TT.bol = 1;
  loopfiles(toys.optargs, do_cat);
  if (TT.cr) xputc('\r');
}
