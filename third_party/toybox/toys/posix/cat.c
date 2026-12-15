/* cat.c - copy inputs to stdout.
 *
 * Copyright 2006 Rob Landley <rob@landley.net>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/cat.html

USE_CAT(NEWTOY(cat, "uvte", TOYFLAG_BIN))

config CAT
  bool "cat"
  default y
  help
    usage: cat [-etuv] [FILE...]

    Copy (concatenate) files to stdout.  If no files listed, copy from stdin.
    Filename "-" is a synonym for stdin.

    -e	Mark each newline with $
    -t	Show tabs as ^I
    -u	Copy one byte at a time (slow)
    -v	Display nonprinting characters as escape sequences with M-x for
    	high ascii characters (>127), and ^x for other nonprinting chars
*/

#define FOR_cat
#define FORCE_FLAGS
#include "toys.h"

// Return the extra bytes needed for this character, optionally writing it.
static int cat_byte(unsigned char c, int emit)
{
  int extra = 0;

  if (c>127 && FLAG(v)) {
    if (emit) printf("M-");
    extra = 2;
    c -= 128;
  }
  if (c==127 && FLAG(v)) {
    if (emit) printf("^?");
    return extra+1;
  }
  if (c=='\n') {
    if (FLAG(e)) {
      if (emit) xputc('$');
      extra++;
    }
  } else if (c<32 && (c=='\t' ? FLAG(t) : FLAG(v))) {
    if (emit) printf("^%c", c+'@');
    return extra+1;
  }
  if (emit) xputc(c);

  return extra;
}

static void do_cat(int fd, char *name)
{
  int size = FLAG(u) ? 1 : sizeof(toybuf);
  int convert = toys.optflags&~FLAG_u;
  ssize_t i, len;
  char *buf = toybuf;
  struct stat in, out;
  off_t start;

  if (!fstat(1, &out) && S_ISREG(out.st_mode) && !fstat(fd, &in)
      && same_file(&in, &out)) {
    int flags;
    off_t pos;

    if (!in.st_size) return;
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
      for (i = 0; i<len; i++) if ((room -= cat_byte(buf[i], 0))<0) goto alias;
    }
  }

  for(;;) {
    if (buf==toybuf) len = read(fd, buf, size);
    if (len<0) perror_msg_raw(name);
    if (len<1) break;
    if (convert) {
      for (i = 0; i<len; i++) cat_byte(buf[i], 1);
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
  loopfiles(toys.optargs, do_cat);
}
