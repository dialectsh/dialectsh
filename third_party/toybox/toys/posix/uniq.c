/* uniq.c - report or filter out repeated lines in a file
 *
 * Copyright 2012 Georgi Chorbadzhiyski <georgi@unixsol.org>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/uniq.html

USE_UNIQ(NEWTOY(uniq, "\376(group):;D(all-repeated):;f(skip-fields)#<0s(skip-chars)#<0w(check-chars)#<0z(zero-terminated)i(ignore-case)c(count)d(repeated)u(unique)", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_GNUOPTS))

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
  char *D, *group;

  long repeats;
  int method, groups;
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

static int uniq_blank(char c)
{
  return c == ' ' || c == '\t' || c == '\n';
}

static char *skip(char *str, char *end)
{
  long nchars = TT.s, nfields = TT.f;

  // Skip fields first
  // (dialectsh: fields are set apart by blanks, and with -z by newlines, as in
  // GNU uniq: a CR is part of its field)
  while (str<end && nfields--) {
    while (str<end && uniq_blank(*str)) str++;
    while (str<end && !uniq_blank(*str)) str++;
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
  if (FLAG(D) || FLAG(X7E)) return;
  if (TT.repeats ? FLAG(u) : FLAG(d)) return;
  if (FLAG(c)) fprintf(f, "%7lu ", TT.repeats + 1);
  fwrite(line, 1, len, f);
  fputc(FLAG(z) ? 0 : '\n', f);
}

// dialectsh: -D/--all-repeated and --group print every line of a group, with
// a separator line chosen by METHOD: 0 none, 1 prepend, 2 separate, 3 append,
// 4 both
static void group_line(FILE *f, char *line, long len, int newgroup)
{
  char eol = FLAG(z) ? 0 : '\n';

  if (newgroup && (TT.groups++ ? TT.method : TT.method==1 || TT.method==4))
    fputc(eol, f);
  fwrite(line, 1, len, f);
  fputc(eol, f);
}

static int uniq_method(char *s, char **names, char *opt)
{
  int i;

  if (!s) return 0;
  for (i = 0; names[i]; i++) if (*names[i] && !strcmp(s, names[i])) return i;
  error_msg("invalid argument '%s' for '--%s'", s, opt);
  help_exit(0);
}

void uniq_main(void)
{
  FILE *infile = stdin, *outfile = stdout;
  char *thisline = 0, *prevline = 0, *tmpline, eol = '\n';
  size_t thissize = 0, prevsize = 0, tmpsize;
  long thislen, prevlen;

  if (toys.optc>2) help_exit("extra operand '%s'", toys.optargs[2]);

  // (dialectsh: "-" is standard input as INPUT and standard output as
  // OUTPUT, as POSIX says; never a file named "-" overwritten)
  if (toys.optc >= 1 && strcmp(toys.optargs[0], "-"))
    infile = xfopen(toys.optargs[0], "r");

  if (FLAG(z)) eol = 0;
  if (FLAG(D)) TT.method = uniq_method(TT.D,
    (char *[]){"none", "prepend", "separate", 0}, "all-repeated");
  if (FLAG(X7E)) {
    TT.method = TT.group ? uniq_method(TT.group,
      (char *[]){"", "prepend", "separate", "append", "both", 0}, "group") : 2;
    if (FLAG(c)||FLAG(d)||FLAG(u)||FLAG(D)) help_exit("--group is mutually exclusive with -c/-d/-D/-u");
  }
  if (FLAG(D) && FLAG(c)) help_exit("printing all duplicated lines and repeat counts is meaningless");

  // (dialectsh: opened, and so emptied, only once the options are good)
  if (toys.optc >= 2 && strcmp(toys.optargs[1], "-"))
    outfile = xfopen(toys.optargs[1], "w");

  // If first line can't be read
  if ((prevlen = getdelim(&prevline, &prevsize, eol, infile)) < 0) goto done;
  if (prevlen && prevline[prevlen-1] == eol) prevlen--;
  if (FLAG(X7E)) group_line(outfile, prevline, prevlen, 1);

  while ((thislen = getdelim(&thisline, &thissize, eol, infile)) > 0) {
    long tmplen;

    if (thisline[thislen-1] == eol) thislen--;
    if (!linediff(thisline, thislen, prevline, prevlen)) {
      if (FLAG(D) && !TT.repeats) group_line(outfile, prevline, prevlen, 1);
      if (FLAG(D) || FLAG(X7E)) group_line(outfile, thisline, thislen, 0);
      TT.repeats++;
    } else {
      if (FLAG(X7E)) group_line(outfile, thisline, thislen, 1);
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
  if (FLAG(X7E) && (TT.method==3 || TT.method==4)) fputc(eol, outfile);

done:
  // dialectsh: a named output that is not written whole is an error, as one on
  // standard output (which xexit() checks)
  if (outfile != stdout) {
    int bad = ferror(outfile);

    if (fclose(outfile) || bad) perror_msg("write error");
  }
  if (CFG_TOYBOX_FREE) {
    if (infile != stdin) fclose(infile);
    free(prevline);
    free(thisline);
  }
}
