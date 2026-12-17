/* uniq.c - report or filter out repeated lines in a file
 *
 * Copyright 2012 Georgi Chorbadzhiyski <georgi@unixsol.org>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/uniq.html

USE_UNIQ(NEWTOY(uniq, "f#<0s#<0w#<0zicdu", TOYFLAG_USR|TOYFLAG_BIN))

config UNIQ
  bool "uniq"
  default y
  help
    usage: uniq [-cduiz] [-w MAXCHARS] [-f FIELDS] [-s CHAR] [INFILE [OUTFILE]]

    Report or filter out repeated lines in a file

    -c	Show counts before each line
    -d	Show only lines that are repeated
    -u	Show only lines that are unique
    -i	Ignore case when comparing lines
    -z	Lines end with \0 not \n
    -w	Compare maximum X chars per line
    -f	Ignore first X fields
    -s	Ignore first X chars
*/

#define FOR_uniq
#include "toys.h"

GLOBALS(
  long w, s, f;

  long repeats;
)

// (dialectsh: a line is its bytes up to the delimiter, so a NUL inside one is
// data, and a last line without a delimiter equals one with it; output lines
// always end in the delimiter, as in GNU uniq)
// (dialectsh: -s and -w count characters in a UTF-8 locale, as GNU uniq does
// there; a byte that starts no character is one)
static char *uniq_chars(char *s, char *end, long n)
{
  mbstate_t st;
  size_t k;

  while (s<end && n-- > 0) {
    if (MB_CUR_MAX == 1 || (unsigned char)*s < 0x80) k = 1;
    else {
      memset(&st, 0, sizeof(st));
      k = mbrtowc(0, s, end-s, &st);
      if (k == (size_t)-1 || k == (size_t)-2 || !k) k = 1;
    }
    s += k;
  }

  return s;
}

static char *skip(char *str, char *end)
{
  long nchars = TT.s, nfields = TT.f;

  // Skip fields first
  while (str<end && nfields--) {
    while (str<end && isspace(*str)) str++;
    while (str<end && !isspace(*str)) str++;
  }
  // Skip chars
  return uniq_chars(str, end, nchars);
}

static int linediff(char *a, long al, char *b, long bl)
{
  char *ae = a+al, *be = b+bl;
  long i;

  a = skip(a, ae);
  b = skip(b, be);
  al = ae-a;
  bl = be-b;
  if (FLAG(w)) { // (dialectsh: -w 0 compares nothing, as coreutils)
    al = uniq_chars(a, ae, TT.w)-a;
    bl = uniq_chars(b, be, TT.w)-b;
  }
  if (al != bl) return 1;
  for (i = 0; i<al; i++) {
    if (FLAG(i) ? tolower((unsigned char)a[i]) != tolower((unsigned char)b[i])
        : a[i] != b[i]) return 1;
  }

  return 0;
}

static void print_line(FILE *f, char *line, long len)
{
  if (TT.repeats ? FLAG(u) : FLAG(d)) return;
  if (FLAG(c)) fprintf(f, "%7lu ", TT.repeats + 1);
  fwrite(line, 1, len, f);
  fputc(FLAG(z) ? 0 : '\n', f);
}

void uniq_main(void)
{
  FILE *infile = stdin, *outfile = stdout;
  char *thisline = 0, *prevline = 0, *tmpline, eol = '\n';
  size_t thissize = 0, prevsize = 0, tmpsize;
  long thislen, prevlen;

  if (toys.optc>2) error_exit("extra operand '%s'", toys.optargs[2]);

  // (dialectsh: "-" is standard input as INPUT and standard output as
  // OUTPUT, as POSIX says; never a file named "-" overwritten)
  if (toys.optc >= 1 && strcmp(toys.optargs[0], "-"))
    infile = xfopen(toys.optargs[0], "r");
  if (toys.optc >= 2 && strcmp(toys.optargs[1], "-"))
    outfile = xfopen(toys.optargs[1], "w");

  if (FLAG(z)) eol = 0;

  // If first line can't be read
  if ((prevlen = getdelim(&prevline, &prevsize, eol, infile)) < 0) return;
  if (prevlen && prevline[prevlen-1] == eol) prevlen--;

  while ((thislen = getdelim(&thisline, &thissize, eol, infile)) > 0) {
    long tmplen;

    if (thisline[thislen-1] == eol) thislen--;
    if (!linediff(thisline, thislen, prevline, prevlen)) TT.repeats++;
    else {
      print_line(outfile, prevline, prevlen);
      tmplen = prevlen;
      prevlen = thislen;
      thislen = tmplen;

      TT.repeats = 0;

      tmpline = prevline;
      prevline = thisline;
      thisline = tmpline;

      tmpsize = prevsize;
      prevsize = thissize;
      thissize = tmpsize;
    }
  }

  print_line(outfile, prevline, prevlen);

  if (CFG_TOYBOX_FREE) {
    if (outfile != stdout) fclose(outfile);
    if (infile != stdin) fclose(infile);
    free(prevline);
    free(thisline);
  }
}
