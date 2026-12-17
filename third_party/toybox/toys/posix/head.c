/* head.c - copy first lines from input to stdout.
 *
 * Copyright 2006 Timothy Elliott <tle@holymonkey.com>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/head.html
 *
 * Deviations from posix: -c

USE_HEAD(NEWTOY(head, "?n(lines)#=10c(bytes)#qv[-nc]", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_LINEBUF))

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

  int file_no;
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
    if ((len = read(fd, hold+used, size-used))<0) perror_msg_raw(name);
    if (len<1) break;
    if (!bytes) for (i = used; i<used+len; i++) nl += hold[i]=='\n';
    used += len;
    // what cannot be among the last n bytes or lines
    if (bytes) i = used>n ? used-n : 0;
    else for (i = 0, s = hold; nl>n; nl--)
      i = (s = (char *)memchr(s, '\n', hold+used-s)+1)-hold;
    if (i) {
      xwrite(1, hold, i);
      memmove(hold, hold+i, used -= i);
    }
  }
  // an unended last line is a line too: with n ended ones before it, the
  // first of those is not among the last n
  if (!bytes && used && hold[used-1]!='\n' && nl==n && (s = memchr(hold, '\n', used)))
    xwrite(1, hold, s+1-hold);
  free(hold);
}

static void do_head(int fd, char *name)
{
  long i = 0, len = 0, lines = TT.n, bytes = TT.c;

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
    if (len<0) perror_msg_raw(name);
    if (len<1) break;

    if (bytes) {
      i = bytes >= len ? len : bytes;
      bytes -= i;
    } else for(i = 0; i<len;) if (toybuf[i++] == '\n' && !--lines) break;

    xwrite(1, toybuf, i);
  }

  // attempt to unget extra data
  if (len>i) lseek(fd, i-len, SEEK_CUR);

  TT.file_no++;
}

// (dialectsh: the value given to -n/--lines (c 'n') or -c/--bytes, last one wins,
// is -0 or -00...: GNU's "all but the last 0", which is everything)
static int head_negzero(char c, char *lng)
{
  char **a, *v = 0, *s;
  int ll = strlen(lng);

  for (a = toys.argv+1; *a && strcmp(*a, "--"); a++) {
    s = 0;
    if (**a=='-' && (*a)[1]==c) s = (*a)[2] ? *a+2 : a[1];
    else if (!strncmp(*a, "--", 2) && !strncmp(*a+2, lng, ll))
      s = (*a)[2+ll]=='=' ? *a+3+ll : (*a)[2+ll] ? 0 : a[1];
    if (s) v = s;
  }
  return v && *v=='-' && v[1] && strspn(v+1, "0")==strlen(v+1);
}

void head_main(void)
{
  char *arg = *toys.optargs;

  if (FLAG(n) && !TT.n && head_negzero('n', "lines")) TT.n = LONG_MAX;
  if (FLAG(c) && !TT.c && head_negzero('c', "bytes")) TT.c = LONG_MAX;

  // handle old "-42" style arguments
  if (arg && *arg == '-' && arg[1]) {
    TT.n = atolx(arg+1);
    toys.optc--;
  } else arg = 0;
  loopfiles(toys.optargs+!!arg, do_head);
}
