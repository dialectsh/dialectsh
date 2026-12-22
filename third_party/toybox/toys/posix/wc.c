/* wc.c - Word count
 *
 * Copyright 2011 Rob Landley <rob@landley.net>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/wc.html

USE_WC(NEWTOY(wc, "\376(files0-from):\377(total):L(max-line-length)c(bytes)m(chars)w(words)l(lines)", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config WC
  bool "wc"
  default y
  help
    usage: wc [-Llwcm] [FILE...]

    Count lines, words, and characters in input.

    -L	Show max line length
    -l	Show lines
    -w	Show words
    -c	Show bytes
    -m	Show characters

    By default outputs lines, words, bytes, and filename for each
    argument (or from stdin if none). With -mc, prints both characters
    and bytes.
*/

#define FOR_wc
#include "toys.h"

GLOBALS(
  char *total, *files0;
  unsigned long totals[5];
  int width;
)

static void show_lengths(unsigned long *lengths, char *name)
{
  int i, space = 0, first = 1;

  // POSIX says there should never be leading spaces, but accepts that
  // traditional implementations use 7 spaces, unless only one file (or
  // just stdin) is being counted, when there should be no leading spaces,
  // *except* for the case where we're going to output multiple numbers.
  // And, yes, folks have test scripts that rely on all this nonsense :-(
  // Note: sufficiently modern versions of coreutils wc will use the smallest
  // column width necessary to have all columns be equal width rather than 0.
  // dialectsh: GNU's width, from the sizes of the inputs (wc_main)
  space = TT.width;

  for (i = 0; i<ARRAY_LEN(TT.totals); i++) {
    if (toys.optflags&(1<<i) && !(TT.total && !strcmp(TT.total, "only"))) {
      printf(" %*ld"+first, space, lengths[i]);
      first = 0;
    }
    if (i==4) TT.totals[i] = maxof(TT.totals[i], lengths[i]);
    else TT.totals[i] += lengths[i];
  }
  if (*toys.optargs && !(TT.total && !strcmp(TT.total, "only"))) printf(" %s", name);
  if (!(TT.total && !strcmp(TT.total, "only"))) xputc('\n');
}

// dialectsh: GNU's column width. One count of one input: none. Otherwise the
// digits of the inputs' total size, at least 7 when one is not a regular
// file (a pipe, a directory, a terminal).
static int wc_width(char **names)
{
  struct stat st;
  long long size = 0;
  int min = 1, w = 1, n = 0, counts = 0, i;

  for (i = 0; i<5; i++) if (toys.optflags&(1<<i)) counts++;
  for (; names && *names; names++, n++) {
    if (strcmp(*names, "-") ? stat(*names, &st) : fstat(0, &st)) continue;
    if (S_ISREG(st.st_mode)) size += st.st_size;
    else min = 7;
  }
  if (!names || !n) {
    n = 1;
    if (fstat(0, &st) || !S_ISREG(st.st_mode)) min = 7;
    else size = st.st_size;
  }
  if (n == 1 && counts == 1) return 0;
  for (; size>9; size /= 10) w++;

  return w>min ? w : min;
}

static void do_wc(int fd, char *name)
{
  int len = 0, clen = 1, space = 0;
  int multibyte = MB_CUR_MAX>1;
  unsigned long word = 0, lengths[ARRAY_LEN(TT.totals)] = {0}, line = 0;

  // Count from the current offset and consume shared regular-file input.
  if (toys.optflags == FLAG_c) {
    struct stat st;

    // On Linux, files in /proc often report their size as 0.
    if (!fstat(fd, &st) && S_ISREG(st.st_mode) && st.st_size) {
      off_t pos = lseek(fd, 0, SEEK_CUR), end;

      if (pos >= st.st_size) goto show;
      if (pos >= 0 && (end = lseek(fd, 0, SEEK_END)) >= 0) {
        if (end > pos) lengths[3] = end-pos;
        goto show;
      }
    }
  }

  for (;;) {
    int pos, done = 0, len2 = read(fd, toybuf+len, sizeof(toybuf)-len);
    unsigned wchar;

    if (len2<0) perror_msg_raw(name);
    else {
      len += len2;
      lengths[3] += len2;
    }
    if (len2<1) done++;

    for (pos = 0; pos<len; pos++) {
      if (toybuf[pos]=='\n') lengths[0]++;
      if (FLAG(m)||FLAG(L)||(FLAG(w) && multibyte)) {
        // If we've consumed next wide char
        if (--clen<1) {
          // next wide size, don't count invalid, fetch more data if necessary
          // (dialectsh: in a locale that is not UTF-8 each byte is a
          // character, as GNU wc counts under LC_ALL=C)
          if (!multibyte) {
            wchar = (unsigned char)toybuf[pos];
            clen = 1;
          } else clen = utf8towc(&wchar, toybuf+pos, len-pos);
          if (clen == -2 && !done) break;
          if (clen < 0) {
            // dialectsh: an invalid byte is a non-space, only not a character
            clen = 1;
            space = 0;
            goto word;
          }

          lengths[2]++;
          if (FLAG(L)) line += maxof(wcwidth(wchar), 0);
          if (wchar=='\t') line += 8-(line&7);
          else if (wchar=='\n' || wchar=='\r' || wchar=='\f') { // (dialectsh: \f too, as coreutils)
            if (line>lengths[4]) lengths[4] = line;
            line = 0;
          }

          // (dialectsh: the no-break spaces part words too, as coreutils)
          space = iswspace(wchar) || ((wchar==0xa0 || wchar==0x2007
            || wchar==0x202f) && !getenv("POSIXLY_CORRECT"));
        }
      } else space = isspace(toybuf[pos])
        || ((unsigned char)toybuf[pos]==0xa0 && !getenv("POSIXLY_CORRECT"));

word:
      if (space) word=0;
      else {
        if (!word) lengths[1]++;
        word=1;
      }
    }
    if (done) break;
    if (pos != len) memmove(toybuf, toybuf+pos, len-pos);
    len -= pos;
  }
  if (line>lengths[4]) lengths[4] = line;

show:
  show_lengths(lengths, name);
}

void wc_main(void)
{
  char **names = toys.optargs, *list = 0, *how;

  if (!(toys.optflags&(FLAG_L|FLAG_c|FLAG_m|FLAG_w|FLAG_l)))
    toys.optflags |= FLAG_l|FLAG_w|FLAG_c;
  // --files0-from=F: the names, NUL-ended, from F ("-": standard input)
  if (TT.files0) {
    int fd = strcmp(TT.files0, "-") ? xopenro(TT.files0) : 0, n = 0;
    off_t len = 0;
    char *s;

    if (toys.optc) help_exit("extra operand '%s'", *toys.optargs);
    // (dialectsh: a directory there, or a failed read, is an error, in GNU's
    // words; it crashed)
    if (!(list = readfd(fd, 0, &len))) perror_exit("%s: read error", TT.files0);
    if (fd) close(fd);
    names = xzalloc((len+2)*sizeof(char *));
    for (s = list; s < list+len; s += strlen(s)+1) names[n++] = s;
    toys.optargs = names;
    toys.optc = n;
  }
  how = TT.total ? TT.total : "auto";
  if (strcmp(how, "auto") && strcmp(how, "always") && strcmp(how, "only")
      && strcmp(how, "never"))
    help_exit("invalid argument '%s' for '--total'", how);
  TT.width = !strcmp(how, "only") ? 0 : wc_width(toys.optc ? names : 0);
  loopfiles(toys.optargs, do_wc);
  if (!strcmp(how, "only")) {
    int i, first = 1;

    TT.total = 0;
    for (i = 0; i<5; i++) if (toys.optflags&(1<<i)) {
      printf(" %ld"+first, TT.totals[i]);
      first = 0;
    }
    xputc('\n');
  } else if ((toys.optc>1 && strcmp(how, "never")) || !strcmp(how, "always")) {
    TT.total = 0;
    show_lengths(TT.totals, "total");
  }
}
