/* rev.c - reverse lines of a set of given input files
 *
 * Copyright 2012 Elie De Brauwer <eliedebrauwer@gmail.com>

USE_REV(NEWTOY(rev, NULL, TOYFLAG_USR|TOYFLAG_BIN))

config REV
  bool "rev"
  default y
  help
    usage: rev [FILE...]

    Output each line reversed, when no files are given stdin is used.
*/

#include "toys.h"

// (dialectsh: the line by its length, so a NUL in it is kept; a UTF-8 sequence stays in order, as util-linux rev
// reverses characters; a last line without a newline gets none)
static void rev_span(char *s, long n)
{
  long i;

  for (i = 0; i < n/2; i++) {
    char tmp = s[i];

    s[i] = s[n-1-i];
    s[n-1-i] = tmp;
  }
}

static void rev_line(char **pline, long len)
{
  char *line;
  long i, j;
  int nl;

  if (!pline) return;
  line = *pline;
  nl = len && line[len-1]=='\n';
  if (nl) len--;
  rev_span(line, len);
  // each sequence is now continuation bytes followed by its lead byte: put it back in order
  for (i = 0; i < len; i = j+1) {
    for (j = i; j < len && (line[j]&0xC0) == 0x80; j++);
    if (j < len && j > i && (line[j]&0xC0) == 0xC0 && j-i <= 3) rev_span(line+i, j-i+1);
    else j = i;
  }
  fwrite(line, 1, len, stdout);
  if (nl) xputc('\n');
  else xferror(stdout);
}

void rev_main(void)
{
  loopfiles_lines(toys.optargs, rev_line);
}
