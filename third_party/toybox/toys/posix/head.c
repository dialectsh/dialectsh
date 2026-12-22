/* head.c - copy first lines from input to stdout.
 *
 * Copyright 2006 Timothy Elliott <tle@holymonkey.com>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/head.html
 *
 * Deviations from posix: -c

USE_HEAD(NEWTOY(head, "?z(zero-terminated)n(lines)#=10c(bytes)#q(quiet)(silent)v(verbose)[-nc]", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_LINEBUF|TOYFLAG_GNUOPTS))

config HEAD
  bool "head"
  default y
  help
    usage: head [-cn NUM] [-qv] [FILE...]

    Copy first lines from files to stdout. If no files listed, copy from
    stdin. Filename "-" is a synonym for stdin.

    -n	Number of lines to copy (-N: all but the last N)
    -c	Number of bytes to copy (-N: all but the last N)
    -q	Never print headers
    -v	Always print headers
*/

#define FOR_head
#include "toys.h"

GLOBALS(
  long c, n;

  int file_no, eol;
)

// (dialectsh: -n -N and -c -N, GNU's "all but the last N": what may be among
// the last N is held back, the rest written as it comes)
static void head_allbut(int fd, char *name, long n, int bytes)
{
  char *hold = 0, *s;
  long used = 0, size = 0, len, nl = 0, i;

  for (;;) {
    if (size-used < sizeof(toybuf))
      hold = xrealloc(hold, size = 2*size+sizeof(toybuf));
    if ((len = read(fd, hold+used, size-used))<0) perror_msg("error reading '%s'", name);
    if (len<1) break;
    if (!bytes) for (i = used; i<used+len; i++) nl += hold[i]==TT.eol;
    used += len;
    // what cannot be among the last n bytes or lines
    if (bytes) i = used>n ? used-n : 0;
    else for (i = 0, s = hold; nl>n; nl--)
      i = (s = (char *)memchr(s, TT.eol, hold+used-s)+1)-hold;
    if (i) {
      xwrite(1, hold, i);
      memmove(hold, hold+i, used -= i);
    }
  }
  // an unended last line is a line too: with n ended ones before it, the
  // first of those is not among the last n
  if (!bytes && used && hold[used-1]!=TT.eol && nl==n && (s = memchr(hold, TT.eol, used)))
    xwrite(1, hold, s+1-hold);
  free(hold);
}

static void do_head(int fd, char *name)
{
  long i = 0, len = 0, lines = TT.n, bytes = TT.c;

  TT.eol = FLAG(z) ? 0 : '\n';

  if ((toys.optc > 1 && !FLAG(q)) || FLAG(v)) {
    // Print an extra newline for all but the first file
    if (TT.file_no) xprintf("\n");
    // (dialectsh: GNU head names standard input this way)
    xprintf("==> %s <==\n", fd ? name : "'standard input'");
  }
  if (FLAG(c) ? bytes<0 : lines<0) {
    head_allbut(fd, name, FLAG(c) ? -bytes : -lines, FLAG(c));
    TT.file_no++;
    return;
  }

  while (FLAG(c) ? bytes : lines) {
    len = read(fd, toybuf,
      FLAG(c) && bytes<sizeof(toybuf) ? bytes : sizeof(toybuf));
    if (len<0) perror_msg("error reading '%s'", name);
    if (len<1) break;

    if (bytes) {
      i = bytes >= len ? len : bytes;
      bytes -= i;
    } else for(i = 0; i<len;) if (toybuf[i++] == TT.eol && !--lines) break;

    xwrite(1, toybuf, i);
  }

  // attempt to unget extra data
  if (len>i) lseek(fd, i-len, SEEK_CUR);

  TT.file_no++;
}

// (dialectsh: the value given to -n/--lines (c 'n') or -c/--bytes, last one wins,
// is -0, -00 or -0 with a multiplier GNU knows (-0K, -0b): GNU's "all but the
// last 0", which is everything; the letter may follow others in one word, as -qn -0.
// The value is already read as 0, so its digits are zeros)
static int head_negzero(char c, char *lng)
{
  char **a, *v = 0, *s, *f;
  int ll = strlen(lng);

  for (a = toys.argv+1; *a && strcmp(*a, "--"); a++) {
    s = 0;
    if (**a=='-' && (*a)[1]!='-') {
      // the first letter that takes a value: its value is the rest of the
      // word or the next argument
      for (f = *a+1; *f && *f!='n' && *f!='c'; f++);
      if (*f) {
        s = f[1] ? f+1 : a[1];
        if (*f!=c) s = 0;
        if (!f[1] && a[1]) a++;
      }
    } else if (!strncmp(*a, "--", 2) && !strncmp(*a+2, lng, ll)) {
      s = (*a)[2+ll]=='=' ? *a+3+ll : (*a)[2+ll] ? 0 : a[1];
      if (s && s==a[1]) a++;
    }
    if (s) v = s;
  }
  if (!v || *v!='-' || v[1]!='0') return 0;
  v += 1+strspn(v+1, "0");
  return !*v || (!v[1] && strchr("bkKmMGTPE", *v));
}

// dialectsh: an operand after "--" is a file, never an obsolete -NUM count (GNU's head -- -1)
static int after_dashdash(char *arg)
{
  char **a;

  for (a = toys.argv+1; *a && *a != arg; a++) if (!strcmp(*a, "--")) return 1;

  return 0;
}

void head_main(void)
{
  char *arg = *toys.optargs;

  if (FLAG(n) && !TT.n && head_negzero('n', "lines")) TT.n = LONG_MAX;
  if (FLAG(c) && !TT.c && head_negzero('c', "bytes")) TT.c = LONG_MAX;

  // handle old "-42" style arguments
  if (arg && *arg == '-' && arg[1] && !after_dashdash(arg)) {
    TT.n = atolx(arg+1);
    toys.optc--;
  } else arg = 0;
  loopfiles(toys.optargs+!!arg, do_head);
}
