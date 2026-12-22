/* cut.c - print selected ranges from a file
 *
 * Copyright 2016 Rob Landley <rob@landley.net>
 *
 * http://pubs.opengroup.org/onlinepubs/9699919799/utilities/cut.html
 *
 * Deviations from posix: added -DF. We can only accept 512 selections, and
 * "-" counts as start to end. Using spaces to separate a comma-separated list
 * is silly and inconsistent with dd, ps, cp, and mount.
 *
 * TODO: -s with -c

USE_CUT(NEWTOY(cut, "\377(complement)z(zero-terminated)b(bytes)*c(characters)*f(fields)*F(regex-fields)*C*O(output-delimiter):d(delimiter):s(only-delimited)D(allow-duplicates)n[!cbfF]", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config CUT
  bool "cut"
  default y
  help
    usage: cut [-Ds] [-bcCfF LIST] [-dO DELIM] [FILE...]

    Print selected parts of lines from each FILE to standard output.

    Each selection LIST is comma separated, either numbers (counting from 1)
    or dash separated ranges (inclusive, with X- meaning to end of line and -X
    from start). By default selection ranges are sorted and collated, use -D
    to prevent that.

    -b	Select bytes (with -n round start/end down to start of utf8 char)
    -c	Select UTF-8 characters
    -C	Select unicode columns
    -d	Input delimiter (default is TAB for -f, run of whitespace for -F)
    -D	Don't sort/collate selections or match -fF lines without delimiter
    -f	Select fields (words) separated by single DELIM character
    -F	Select fields separated by DELIM regex
    -O	Output separator (default one space for -F, input delim for -f)
    -s	Skip lines without delimiters
*/
#define FOR_cut
#include "toys.h"

GLOBALS(
  char *d, *O;
  struct arg_list *select[5]; // we treat them the same, so loop through

  unsigned line;
  int pairs, eol;
  regex_t reg;
  unsigned *pp;
)

// Apply selections to an input line, producing output
static void cut_line(char **pline, long len)
{
  unsigned *pairs = TT.pp, wc;
  char *line;
  int i, j, k, printed = 0;
  size_t dlen = strlen(TT.d) ?: 1;

  if (!pline) return;
  line = *pline;
  if (len && line[len-1]==TT.eol) line[--len] = 0;
  TT.line++;

  // Handle an undelimited line once, regardless of the number of selections.
  if (*TT.d != '\n' && ((FLAG(f) && !memmem(line, len, TT.d, dlen)) ||
      (FLAG(F) && regexec(&TT.reg, line, 0, 0, REG_NOTBOL|REG_NOTEOL)))) {
    if (FLAG(s)) return;
    if (!FLAG(D)) fwrite(line, len, 1, stdout);
    xputc(TT.eol);
    return;
  }

  // Loop through selections
  for (i=0; i<TT.pairs; i++) {
    unsigned start = pairs[2*i], end = pairs[(2*i)+1], count;
    // A line of N delimiters has N+1 fields.
    long limit = len + !!FLAG(f);
    char *s = line, *ss, *sss;

    // when the delimiter is \n output lines.
    if (*TT.d == '\n') {
      if (TT.line<start || TT.line>end) {
        if (i+1 == TT.pairs) return;
        continue;
      }
      fwrite(line, len, 1, stdout);
      break;
    }

    // input: start/end position, count=difference between them
    // output: s = start of string, len = bytes to output

    if (start) start--;
    if (start>=limit) continue;
    if (!end || end>limit) end = limit;
    count = end-start;

    // Find start and end of output string for the relevant selection type
    if (FLAG(b)) {
      if (!FLAG(n)) s += start;
      else {
        if (end>len) end = len;
        for (sss = ss = s; (k = (ss-line))<end;) {
          j = utf8towc(&wc, ss, len-k);
          ss += j<1 ? 1 : j;
          if (ss-line<=end) sss = ss;
          if (ss-line<=start) s = ss;
        }
        if (!(count = sss-s)) continue;
      }
    } else if (FLAG(C)) {
      // crunch_str() currently assumes that combining characters get
      // escaped, to provide an unambiguous visual representation.
      // This assumes the input string is null terminated.
      if (start) crunch_str(&s, start, 0, 0, 0);
      if (!*s) continue;
      start = s-line;
      ss = s;
      crunch_str(&ss, count, 0, 0, 0);
      count = ss-s;

    } else if (FLAG(c)) {

      // Find start
      ss = line+len;
      // (dialectsh: a byte that starts no character is one character, as in
      // GNU cut; it was skipped as if it had no width)
      while (start && s<ss) {
        j = utf8towc(&wc, s, ss-s);
        start--;
        s += (j<1) ? 1 : j;
      }
      if (s == ss) continue;

      // Find end
      end = count;
      sss = s;
      while (end && sss<ss) {
        j = utf8towc(&wc, sss, ss-sss);
        end--;
        sss += (j<1) ? 1 : j;
      }
      count = sss-s;
    } else if (FLAG(f)) {
      // Consume the entire delimiter, including between fields in a range.
      while (start) {
        ss = memmem(s, line+len-s, TT.d, dlen);
        if (!ss) break;
        s = ss+dlen;
        start--;
      }
      if (start) continue;
      while (count--) {
        ss = memmem(s, line+len-s, TT.d, dlen);
        if (printed) {
          if (*TT.O) fputs(TT.O, stdout);
          else xputc(0);
        }
        printed = 1;
        fwrite(s, 1, (ss ? ss : line+len)-s, stdout);
        if (!ss) break;
        s = ss+dlen;
      }
      continue;
    } else {
      regmatch_t match;

      // Loop through skipping appropriate number of fields
      for (j = 0; j<2; j++) {
        ss = s;
        if (j) start = count;
        while (*ss && start) {
          if (regexec(&TT.reg, ss, 1, &match, REG_NOTBOL|REG_NOTEOL)) {
            ss = line+len;
            continue;
          }
          if (!match.rm_eo) break; // zero length match == no delimiter
          ss += (!--start && j) ? match.rm_so : match.rm_eo;
        }
        if (!j) {
          s = ss;
          if (!*s) break;
        }
      }

      if (!j) continue;
      count = ss-s;
    }
    // (an empty --output-delimiter is a NUL, as -f has it and GNU cut)
    if (i && TT.O) {
      if (*TT.O) fputs(TT.O, stdout);
      else xputc(0);
    }
    fwrite(s, count, 1, stdout);
  }
  xputc(TT.eol);
}

// dialectsh: GNU's --complement, the fields or bytes no range names (TT.pp sorted and collated)
static void complement(void)
{
  unsigned *in = TT.pp, *out = xmalloc((TT.pairs+1)*2*sizeof(unsigned)), next = 1;
  int i, n = 0;

  for (i = 0; i<TT.pairs; i++) {
    unsigned a = in[2*i] ? in[2*i] : 1, b = in[2*i+1];

    if (a>next) {
      out[2*n] = next;
      out[2*n+1] = a-1;
      n++;
    }
    if (b == UINT_MAX) break;
    if (b+1>next) next = b+1;
  }
  if (i == TT.pairs) {
    out[2*n] = next;
    out[2*n+1] = UINT_MAX;
    n++;
  }
  free(TT.pp);
  TT.pp = out;
  TT.pairs = n;
}

static void cut_fd(int fd, char *name)
{
  do_lines(fd, TT.eol, cut_line);
}

static int compar(unsigned *a, unsigned *b)
{
  if (*a<*b) return -1;
  if (*a>*b) return 1;
  if (a[1]<b[1]) return -1;
  if (a[1]>b[1]) return 1;

  return 0;
}

// parse A or A-B or A- or -B
static char *get_range(void *data, char *str, int len)
{
  char *end = str;
  unsigned *pairs, i;

  // dialectsh: the selections grow as needed (toybuf held 512, and the check let 1024 overrun it)
  if (!(TT.pairs&255)) TT.pp = xrealloc(TT.pp, (TT.pairs+256)*2*sizeof(unsigned));
  pairs = TT.pp + 2*TT.pairs++;

  pairs[0] = 0;
  pairs[1] = UINT_MAX;
  for (i = 0; ;i++) {
    if (i==2) return end;
    if (isdigit(*end)) {
      long long ll = estrtol(end, &end, 10);

      if (ll<1 || ll>UINT_MAX || errno) {
        // dialectsh: GNU's words for a zero field or position
        if (!ll && !errno)
          help_exit(FLAG(f) ? "fields are numbered from 1" : "byte/character positions are numbered from 1");
        return end;
      }
      pairs[i] = ll;
    }
    if (*end++ != '-') break;
  }
  if (!i) pairs[1] = pairs[0];
  if ((end-str)<len) return end;
  if (pairs[0]>pairs[1]) help_exit("invalid decreasing range");

  // No error
  return 0;
}

void cut_main(void)
{
  int i, lists = 0;
  char buf[8];

  // Parse command line arguments
  // dialectsh: GNU's checks, words and status
  for (i = 0; i<ARRAY_LEN(TT.select); i++)
    if (TT.select[i]) lists += TT.select[i]->next ? 2 : 1;
  if (lists>1) help_exit("only one list may be specified");
  if (!lists) help_exit("you must specify a list of bytes, characters, or fields");
  if ((toys.optflags&(FLAG_s|FLAG_f|FLAG_F))==FLAG_s)
    help_exit("suppressing non-delimited lines makes sense\n\tonly when operating on fields");
  if ((toys.optflags&(FLAG_d|FLAG_f|FLAG_F))==FLAG_d)
    help_exit("an input delimiter may be specified only when operating on fields");
  // (one character: several bytes when it is one multibyte character in
  // the locale, as coreutils 9.12)
  if (TT.d && FLAG(f) && strlen(TT.d)>1) {
    wchar_t wc;
    int len = MB_CUR_MAX>1 ? mbtowc(&wc, TT.d, strlen(TT.d)) : -1;

    if (len<1 || len!=strlen(TT.d))
      help_exit("the delimiter must be a single character");
  }
  TT.eol = FLAG(z) ? 0 : '\n';
  if (!TT.d) TT.d = FLAG(F) ? "[[:space:]][[:space:]]*" : "\t";
  if (FLAG(F)) xregcomp(&TT.reg, TT.d, REG_EXTENDED);
  if (!TT.O) {
    if (FLAG(F)) TT.O = " ";
    else if (FLAG(f)) TT.O = TT.d;
  }

  // Parse ranges, which are attached to a selection type (only one can be set)
  for (i = 0; i<ARRAY_LEN(TT.select); i++) {
    sprintf(buf, "bad -%c", "CFfcb"[i]); // reverse order from newtoy optstr
    if (TT.select[i]) comma_args(TT.select[i], 0, buf, get_range);
  }
  if (!TT.pairs) error_exit("no selections");
  // (dialectsh: -c counts characters under a UTF-8 locale, as the multibyte
  // GNU cut; coreutils 9.7 counts bytes there too)
  if (FLAG(c) && MB_CUR_MAX == 1) toys.optflags ^= FLAG_c|FLAG_b;

  // Sort and collate selections
  if (!FLAG(D)) {
    int from, to;
    unsigned *pairs = TT.pp;

    qsort(pairs, TT.pairs, 8, (void *)compar);
    for (to = 0, from = 2; from/2 < TT.pairs; from += 2) {
      if (pairs[from] > pairs[to+1]) {
        to += 2;
        memcpy(pairs+to, pairs+from, 2*sizeof(unsigned));
      } else if (pairs[from+1] > pairs[to+1]) pairs[to+1] = pairs[from+1];
    }
    TT.pairs = (to/2)+1;
    if (FLAG(X7F)) complement();
  }

  // For each argument, loop through lines of file and call cut_line() on each
  loopfiles_rw(toys.optargs, O_RDONLY|WARN_ONLY, 0, cut_fd);
  free(TT.pp);
}
