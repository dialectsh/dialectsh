/* sort.c - put input lines into order
 *
 * Copyright 2004, 2008 Rob Landley <rob@landley.net>
 *
 * See http://opengroup.org/onlinepubs/007904975/utilities/sort.html
 *
 * Deviations from POSIX: Lots.
 * We invented -x

USE_SORT(NEWTOY(sort, "(check):;(sort):(batch-size):\377(parallel):R(random-sort)" USE_TOYBOX_FLOAT("g(general-numeric-sort)")"S(buffer-size):T(temporary-directory):m(merge)" "o(output)*k(key)*t(field-separator)*" "h(human-numeric-sort)xV(version-sort)b(ignore-leading-blanks)M(month-sort)Ccs(stable)z(zero-terminated)d(dictionary-order)f(ignore-case)i(ignore-nonprinting)r(reverse)u(unique)n(numeric-sort)", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_ARGFAIL(2)|TOYFLAG_MOREHELP(CFG_TOYBOX_FLOAT)|TOYFLAG_GNUOPTS))

config SORT
  bool "sort"
  default y
  help
    usage: sort [-bCcdf!ghiMnrsuxVz] [FILE...] [-k#[,#[x]] [-t X]] [-o FILE]

    Sort lines from files or stdin. Text keys and whole-line ties use byte order.

    -b	Skip leading blanks before counting character positions
    -C	Check whether input is sorted
    -c	Warn if input is unsorted
    -d	Dictionary order (use alphanumeric and whitespace chars only)
    -f	Force uppercase (case insensitive sort)
    !-g	General numeric sort (LC_NUMERIC, including nan and inf)
    -h	Human numeric sort by sign, suffix and number (zero ignores suffix)
    -i	Ignore nonprinting characters
    -k	Sort by KEY (see below)
    -M	Sort by abbreviated month name (LC_TIME)
    -n	Numeric order (instead of alphabetical)
    -o	Output to FILE instead of stdout
    -r	Reverse
    -s	Skip fallback sort (only sort with keys)
    -t	Separate fields with one character instead of runs of blanks
    -u	Unique lines only
    -x	Hexadecimal numerical sort
    -V	Version numbers (name-1.234-rc6.5b.tgz)
    -z	Zero (null) terminated lines

    Sorting by KEY looks at a subset of the words on each line. -k2 uses the
    second word to the end of the line, -k2,2 looks at only the second word,
    -k2,4 looks from the start of the second to the end of the fourth word.
    -k2.4,5 starts from the fourth character of the second word, to the end
    of the fifth word. Field numbers start at 1. Negative fields count from
    the end. Later keys break ties. A modifier such as r in -k2,2r replaces
    the global ordering options for that key. Use one sort type per key.
    Repeated -t or -o options must agree.
*/

#define FOR_sort
#include "toys.h"

GLOBALS(
  struct arg_list *t, *k, *o;
  char *T, *S, *parallel, *batch_size, *sort, *check;
  size_t tlen;

  void *key_list;
  unsigned linecount;
  char **lines, *name, *kspec;
)

// The sort types are n, g, and M.
// u, c, s, and z apply to top level only, not to keys.
// b at top level implies bb.
// The remaining options can be applied to search keys.

#define FLAG_bb (1U<<31)  // Skip leading blanks before the end offset

struct sort_key {
  struct sort_key *next_key;  // linked list
  long range[4];              // start word, start char, end word, end char
  int flags;
};

// dialectsh: text keys and whole-line ties use byte order. Numeric keys
// use the decimal point and thousands separator of LC_NUMERIC.
static _Thread_local char sort_dp, sort_ts;
static _Thread_local locale_t sort_numeric, sort_time;

// (dialectsh: in a UTF-8 locale a key's character positions count
// characters and -d, -i and -f test and fold characters, as GNU sort does
// there; a byte that starts no character is one. In C, bytes.)
static int sort_mblen(char *s, char *lim, wchar_t *wc)
{
  mbstate_t st;
  size_t n;

  if (MB_CUR_MAX == 1 || (unsigned char)*s < 0x80) {
    *wc = (unsigned char)*s;
    return 1;
  }
  memset(&st, 0, sizeof(st));
  n = mbrtowc(wc, s, lim ? lim-s : MB_CUR_MAX, &st);
  if (n == (size_t)-1 || n == (size_t)-2 || !n) {
    *wc = WEOF;
    return 1;
  }

  return n;
}

// Skip a run of blanks or non-blanks. Keys and lines end at NUL.
// An invalid byte is one non-blank, as for character positions.
static char *sort_skip(char *s, int blanks)
{
  while (*s) {
    wchar_t wc;
    int n = 1, blank;

    if ((unsigned char)*s < 0x80)
      blank = *s==' ' || *s=='\t' || (FLAG(z) && *s=='\n');
    else {
      n = sort_mblen(s, NULL, &wc);
      blank = !!iswblank(wc);
    }

    if (blank != blanks) break;
    s += n;
  }

  return s;
}

// A field includes its leading blanks, or ends just before the full -t separator.
static char *field_end(char *s, char *lim)
{
  if (TT.t) return strstr(s, TT.t->arg) ?: lim;

  return sort_skip(sort_skip(s, 1), 0);
}

// Start of field n (1-based) of s..lim.
static char *field_begin(char *s, char *lim, long n)
{
  while (s<lim && --n>0) {
    s = field_end(s, lim);
    if (TT.t && s<lim) s += TT.tlen;
  }

  return s;
}

// Fields of s..lim, for toybox's negative field numbers (counted from the end).
static long field_count(char *s, char *lim)
{
  long n = 1;

  if (TT.t) {
    while ((s = strstr(s, TT.t->arg))) s += TT.tlen, n++;
  } else {
    for (n = 0; s<lim; n++) s = field_end(s, lim);
    if (!n) n = 1;
  }

  return n;
}

// s advanced by n characters, at most to lim.
static char *sort_chars(char *s, char *lim, long n)
{
  wchar_t wc;

  while (n-- > 0 && s < lim) s += sort_mblen(s, lim, &wc);

  return s;
}

// Copy of the part of this string corresponding to a key/flags.
static char *get_key_data(char *str, struct sort_key *key, int flags)
{
  char *lim, *start, *end;
  long sf = key->range[0], ef = key->range[2], n;

  // Special case whole string, so we don't have to make a copy
  if (sf==1 && !key->range[1] && !ef && !key->range[3]
    && !(flags&(FLAG_b|FLAG_d|FLAG_i|FLAG_bb|FLAG_f))) return str;

  lim = str+strlen(str);
  if (sf<1 || ef<0) {
    n = field_count(str, lim);
    if (sf<1) sf += n+1;
    if (ef<0) ef += n+1;
    if (sf<1) sf = 1;
    if (ef<1 && key->range[2]) ef = 1;
  }
  start = field_begin(str, lim, sf);
  if (flags&FLAG_b) start = sort_skip(start, 1);
  if (key->range[1]>1) start = sort_chars(start, lim, key->range[1]-1);

  if (!ef) end = lim;
  else {
    end = field_begin(str, lim, ef);
    if (key->range[3]>0) {
      if (flags&FLAG_bb) end = sort_skip(end, 1);
      end = sort_chars(end, lim, key->range[3]);
    // (b on the end skips blanks before its character count; trailing blanks
    // of a field stay, as in GNU sort)
    } else end = field_end(end, lim);
  }

  // Make the copy
  if (end<start) end = start;
  str = xstrndup(start, end-start);

  // Handle -d, -i and -f (which folds to upper case, as GNU sort)
  if (flags&(FLAG_d|FLAG_i|FLAG_f)) {
    char *s = str, *d = str, *e = str+strlen(str), *r;
    wchar_t wc;
    int n;

    // (a folded character may take more bytes than the original: a new copy)
    if ((flags&FLAG_f) && MB_CUR_MAX > 1) d = r = xmalloc((e-s)*MB_CUR_MAX+1);
    else r = str;
    for (; *s; s += n) {
      n = sort_mblen(s, e, &wc);
      if (n == 1 && wc != WEOF) {
        if ((flags&FLAG_d) && !isblank(*s) && !isalnum(*s)) continue;
        if ((flags&FLAG_i) && !isprint(*s)) continue;
        *d++ = (flags&FLAG_f) ? toupper(*s) : *s;
      } else if (wc == WEOF) {
        if (flags&(FLAG_d|FLAG_i)) continue;
        *d++ = *s;
      } else {
        mbstate_t st;
        size_t m;

        if ((flags&FLAG_d) && !iswblank(wc) && !iswalnum(wc)) continue;
        if ((flags&FLAG_i) && !iswprint(wc)) continue;
        memset(&st, 0, sizeof(st));
        if (!(flags&FLAG_f) || (m = wcrtomb(d, towupper(wc), &st)) == (size_t)-1) {
          memmove(d, s, n);
          m = n;
        }
        d += m;
      }
    }
    *d = 0;
    if (r != str) {
      free(str);
      str = r;
    }
  }

  return str;
}

// Normalize before reversing a comparison.
static int sort_textcmp(char *x, char *y)
{
  int r = strcmp(x, y);

  return r<0 ? -1 : r>0;
}

// Numeric order (-n): blanks, an optional '-', digits with the locale's
// thousands separator between them, the decimal point and more digits; no
// exponent, no '+'. What is no number counts as 0, and -0 is 0.
static void sort_num(char *s, char **ip, long *il, char **fp, long *fl, int *neg)
{
  char *p;
  int z;

  s = sort_skip(s, 1);
  if ((*neg = *s=='-')) s++;
  // integer digits: leading zeros and separators skipped, counted without them
  for (z = 0; *s=='0' || (z && sort_ts && *s==sort_ts && isdigit(s[1])); s++) z = 1;
  *ip = s;
  for (*il = 0, p = s; isdigit(*p) || (sort_ts && *p==sort_ts && isdigit(p[1])
    && p>s && isdigit(p[-1])); p++) *il += *p != sort_ts;
  *fp = p, *fl = 0;
  if (*p == sort_dp) {
    *fp = ++p;
    while (isdigit(p[*fl])) ++*fl;
    // trailing zeros of the fraction do not count
    while (*fl && (*fp)[*fl-1]=='0') --*fl;
  }
  if (!*il && !*fl) *neg = 0;
}

static int sort_numcmp(char *x, char *y)
{
  char *xi, *xf, *yi, *yf;
  long xil, xfl, yil, yfl, i;
  int xn, yn, r = 0;

  sort_num(x, &xi, &xil, &xf, &xfl, &xn);
  sort_num(y, &yi, &yil, &yf, &yfl, &yn);
  if (xn != yn) return xn ? -1 : 1;
  if (xil != yil) r = xil<yil ? -1 : 1;
  else for (i = 0; !r && i<xil; i++, xi++, yi++) {
    // the same count of digits: compared one by one, separators passed over
    while (!isdigit(*xi)) xi++;
    while (!isdigit(*yi)) yi++;
    if (*xi != *yi) r = *xi<*yi ? -1 : 1;
  }
  for (i = 0; !r && (i<xfl || i<yfl); i++) {
    char a = i<xfl ? xf[i] : '0', b = i<yfl ? yf[i] : '0';

    if (a != b) r = a<b ? -1 : 1;
  }

  return xn ? -r : r;
}

// Human numeric order (-h), as GNU sort: the sign, then the SI suffix right
// after the number (none, k or K, M, G, T, P, E, Z, Y, R, Q), then the number
static int sort_hrank(char *s, int *neg)
{
  char *ip, *fp, *p, *si = "KMGTPEZYRQ";
  long il, fl;

  sort_num(s, &ip, &il, &fp, &fl, neg);
  if (!il && !fl) return 0;
  for (p = fp; isdigit(*p); p++);
  if (*p == 'k') return 1;

  return (p = *p ? strchr(si, *p) : 0) ? 1+(p-si) : 0;
}

static int sort_humcmp(char *x, char *y)
{
  int xn, yn, xr = sort_hrank(x, &xn), yr = sort_hrank(y, &yn);

  if (xn != yn) return xn ? -1 : 1;
  if (xr != yr) return (xr<yr) == !xn ? -1 : 1;

  return sort_numcmp(x, y);
}

// append a sort_key to key_list.

static struct sort_key *add_key(void)
{
  struct sort_key **pkey = (struct sort_key **)&TT.key_list;

  while (*pkey) pkey = &((*pkey)->next_key);
  return *pkey = xzalloc(sizeof(struct sort_key));
}

// dialectsh: Version comparison written in a clean room from a behaviour specification and the test vectors in proto/t/vercmp
// ASCII classes are explicit: version order is independent of the locale.
static int version_letter(unsigned char c)
{
  return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z');
}

static int version_digit(unsigned char c)
{
  return c >= '0' && c <= '9';
}

// dialectsh: Peel complete suffix groups from the right. A failed group
// ends the suffix search; every byte is visited at most once.
static const unsigned char *version_stem(const unsigned char *s,
  const unsigned char *end)
{
  const unsigned char *cut = end, *p;

  while (cut > s) {
    p = cut;
    while (p > s && (version_letter(p[-1]) || version_digit(p[-1])
      || p[-1] == '~')) p--;
    if (p == cut || p == s || p[-1] != '.'
      || !(version_letter(*p) || *p == '~')) break;
    cut = p-1;
  }

  return cut;
}

// dialectsh: End (including the start of a digit run) has weight zero.
static int version_weight(unsigned char c)
{
  if (c == '~') return -1;
  if (!c || version_digit(c)) return 0;
  return version_letter(c) ? c : 256+c;
}

// dialectsh: Compare bounded spans, alternating text and integer runs.
// Significant digit counts decide magnitude before the digits themselves;
// neither leading zeroes nor an absent run contribute to the value.
static int version_span(const unsigned char *a, const unsigned char *ae,
  const unsigned char *b, const unsigned char *be)
{
  const unsigned char *ad, *bd;
  size_t an, bn;
  int aw, bw, r;

  while (a < ae || b < be) {
    while ((a < ae && !version_digit(*a))
      || (b < be && !version_digit(*b))) {
      aw = version_weight(a < ae ? *a : 0);
      bw = version_weight(b < be ? *b : 0);
      if (aw != bw) return aw < bw ? -1 : 1;
      // Equal weights here mean both positions hold a non-digit byte.
      a++;
      b++;
    }
    while (a < ae && *a == '0') a++;
    while (b < be && *b == '0') b++;
    ad = a;
    bd = b;
    while (a < ae && version_digit(*a)) a++;
    while (b < be && version_digit(*b)) b++;
    an = a-ad;
    bn = b-bd;
    if (an != bn) return an < bn ? -1 : 1;
    if (an && (r = memcmp(ad, bd, an))) return r < 0 ? -1 : 1;
  }

  return 0;
}

// dialectsh: Empty, dot, dot-dot, other dot names, then ordinary names.
static int version_name_class(const unsigned char *s)
{
  if (!*s) return 0;
  if (*s != '.') return 4;
  if (!s[1]) return 1;
  if (s[1] == '.' && !s[2]) return 2;
  return 3;
}

static int vercmp(char *x, char *y)
{
  const unsigned char *a = (const unsigned char *)x;
  const unsigned char *b = (const unsigned char *)y, *ae, *be;
  int ac = version_name_class(a), bc = version_name_class(b), r;

  if (ac != bc) return ac < bc ? -1 : 1;
  if (ac < 3) return 0;
  if (ac == 3) a++, b++;
  ae = a+strlen((const char *)a);
  be = b+strlen((const char *)b);
  r = version_span(a, version_stem(a, ae), b, version_stem(b, be));

  return r ? r : version_span(a, ae, b, be);
}

// Match the locale's month prefix, including case pairs such as ä and Ä.
static int sort_month(char *s)
{
  int i;

  s = sort_skip(s, 1);
  for (i = 0; i<12; i++) {
    char *m = nl_langinfo_l(ABMON_1+i, sort_time), *p = s;

    if (!*m) continue;
    while (*p && *m) {
      wchar_t a, b;
      int n = sort_mblen(p, NULL, &a), k = sort_mblen(m, NULL, &b);

      if (a == WEOF || b == WEOF || towupper(a) != towupper(b)) break;
      p += n;
      m += k;
    }
    if (!*m) return i+1;
  }

  return 0;
}

// dialectsh: -R, GNU's random order: keys by a hash with a seed of this run,
// so that equal keys stay together
static _Thread_local unsigned long long sort_seed;
static unsigned long long sort_hash(char *s)
{
  unsigned long long h = sort_seed ^ 14695981039346656037ULL;

  while (*s) h = (h ^ (unsigned char)*s++) * 1099511628211ULL;

  return h ^ (h >> 29);
}

static int sort_random(char *x, char *y)
{
  unsigned long long a = sort_hash(x), b = sort_hash(y);

  if (a != b) return a < b ? -1 : 1;
  return sort_textcmp(x, y);
}

// Perform actual comparison
static int compare_values(int flags, char *x, char *y)
{
  if (CFG_TOYBOX_FLOAT && (flags & FLAG_g)) {
    char *xx,*yy;
    long double dx = strtold_l(x,&xx,sort_numeric),
                dy = strtold_l(y,&yy,sort_numeric);

    // not numbers < NaN < -infinity < numbers < +infinity

    if (x==xx) return y==yy ? 0 : -1;
    if (y==yy) return 1;

    // Check for isnan
    if (dx!=dx) return (dy!=dy) ? 0 : -1;
    if (dy!=dy) return 1;

    return dx<dy ? -1 : dx>dy;
  } else if (flags & FLAG_M) return sort_month(x)-sort_month(y);
  else if (flags & FLAG_x) {
    long dx = strtol(x, NULL, 16), dy = strtol(y, NULL, 16);

    return dx<dy ? -1 : dx>dy;
  } else if (flags & FLAG_V) return vercmp(x, y);
  else if (flags & FLAG_R) return sort_random(x, y);
  else if (flags & FLAG_n) return sort_numcmp(x, y);
  else if (flags & FLAG_h) return sort_humcmp(x, y);

  return sort_textcmp(x, y);
}

// Iterate through key_list and perform comparisons.
static int compare_keys(const void *xarg, const void *yarg)
{
  int flags, retval = 0;
  char *x, *y, *xx = *(char **)xarg, *yy = *(char **)yarg;
  struct sort_key *key;

  for (key=(void *)TT.key_list; !retval && key; key = key->next_key) {
    flags = key->flags;

    // Chop out and modify key chunks, handling -dfib

    x = get_key_data(xx, key, flags);
    y = get_key_data(yy, key, flags);

    retval = compare_values(flags, x, y);
    if (flags&FLAG_r) retval = -retval;

    // Free the copies get_key_data() made.

    if (x != xx) free(x);
    if (y != yy) free(y);
  }

  // Break ties by the whole line, reversed by the global -r.
  if (!retval && !FLAG(s)) {
    retval = sort_textcmp(xx, yy);
    if (FLAG(r)) retval = -retval;
  }

  return retval;
}

// A stable merge sort of the lines (qsort keeps no order among equal lines).
static void sort_merge(char **a, char **tmp, unsigned n)
{
  unsigned w, lo, i, j, k, mid, hi;

  for (w = 1; w<n; w *= 2) {
    for (lo = 0; lo<n; lo += 2*w) {
      mid = lo+w<n ? lo+w : n;
      hi = lo+2*w<n ? lo+2*w : n;
      for (i = lo, j = mid, k = lo; k<hi; k++)
        tmp[k] = (i<mid && (j>=hi || compare_keys(a+i, a+j)<=0)) ? a[i++] : a[j++];
    }
    memcpy(a, tmp, n*sizeof(char *));
  }
}

static locale_t sort_locale(char *category, int mask)
{
  char *n = getenv("LC_ALL");
  locale_t x;

  if (!n || !*n) n = getenv(category);
  if (!n || !*n) n = getenv("LANG");
  if (!n || !*n) n = "C";
  x = vp_applet_locale(mask, n);
  if (!x && errno == ENOENT) x = vp_applet_locale(mask, "C");
  if (!x) perror_exit("%s", category);

  return x;
}

// Read each line from file, appending to a big array.
static void sort_lines(char **pline, long len)
{
  char *line;

  if (!pline) return;
  line = *pline;
  if (!FLAG(z) && len && line[len-1]=='\n') line[--len] = 0;
  *pline = 0;

  // handle -c here so we don't allocate more memory than necessary.
  if (FLAG(C)||FLAG(c)) {
    if (TT.lines && compare_keys((void *)&TT.lines, &line)>-FLAG(u)) {
      toys.exitval = 1;
      if (FLAG(C)) xexit();
      error_exit("%s:%u: disorder: %s", TT.name, TT.linecount+1, line);
    }
    free(TT.lines);
    TT.lines = (void *)line;
  } else {
    if (!(TT.linecount&63))
      TT.lines = xrealloc(TT.lines, sizeof(char *)*(TT.linecount+64));
    TT.lines[TT.linecount] = line;
  }
  TT.linecount++;
}

// Callback from loopfiles to handle input files.
static void sort_read(int fd, char *name)
{
  TT.name = name;
  do_lines(fd, '\n'*!FLAG(z), sort_lines);
  // dialectsh: a failed read (EIO) is not the end of the input: nothing is
  // written, and sort -o FILE FILE keeps FILE
  if ((errno = vp_rderror())) {
    toys.exitval = 2;
    perror_exit("read failed: %s", name);
  }
}

// A field number may count from the end. Only an end character offset
// may be zero, meaning the end of its field.
static long sort_position(char **p, int part)
{
  char *start = *p;
  long n;

  errno = 0;
  n = strtol(start, p, 10);
  // dialectsh: GNU's words for a zero field or offset
  if (!n && *p != start && !errno && part != 3)
    error_exit("%s is zero: invalid field specification '%s'",
      part&1 ? "character offset" : "field number", TT.kspec);
  if (errno == ERANGE || *p == start || (!n && part != 3) || ((part&1) && (n<0 || *start=='-')))
    error_exit("invalid key position '%s'", start);

  return n;
}

void sort_main(void)
{
  int idx, jdx, fd = 1, modes = 0;
  struct arg_list *arg;
  struct sort_key *key;

  toys.exitval = 2;
  if (TT.o) for (arg = TT.o->next; arg; arg = arg->next)
    if (strcmp(arg->arg, TT.o->arg)) error_exit("specify only one output file");
  if (TT.t) {
    char *t = TT.t->arg;
    wchar_t wc;

    TT.tlen = strlen(t);
    if (!TT.tlen) error_exit("empty tab");
    if (sort_mblen(t, t+TT.tlen, &wc) != TT.tlen || wc == WEOF)
      error_exit("multi-character tab '%s'", t);
    for (arg = TT.t->next; arg; arg = arg->next)
      if (strcmp(arg->arg, t)) error_exit("specify only one field separator");
  }
  // dialectsh: GNU's --check[=WHEN]: quiet and silent are -C, diagnose-first
  // (and none) -c; checking takes one file
  if (FLAG(check)) {
    char *w = TT.check;

    if (w && (!strcmp(w, "quiet") || !strcmp(w, "silent"))) toys.optflags |= FLAG_C;
    else if (!w || !strcmp(w, "diagnose-first")) toys.optflags |= FLAG_c;
    else {
      fprintf(stderr, "sort: invalid argument '%s' for '--check'\nValid arguments"
        " are:\n  - 'quiet', 'silent'\n  - 'diagnose-first'\nTry 'sort --help'"
        " for more information.\n", w);
      toys.exitval = 1;
      xexit();
    }
  }
  if ((FLAG(c) || FLAG(C)) && toys.optc > 1) {
    error_msg("extra operand '%s' not allowed with -%c", toys.optargs[1],
      FLAG(c) ? 'c' : 'C');
    toys.exitval = 2;
    xexit();
  }
  if (FLAG(c) && FLAG(C)) error_exit("use only one of -c and -C");
  if ((FLAG(c) || FLAG(C)) && TT.o) error_exit("cannot use -o when checking order");
  if (FLAG(u)) toys.optflags |= FLAG_s;
  // (dialectsh: GNU's --sort=WORD is the letter's order; -S, -T,
  // --parallel and --batch-size bound memory and temporary files, which this
  // sort, keeping its lines in memory, does not use)
  if (TT.S) {
    char *e = TT.S+strspn(TT.S, "0123456789");

    if (e == TT.S || (*e && (!strchr("%bkKmMgGtTpPeEzZyY", *e) || e[1])))
      error_exit("invalid -S argument '%s'", TT.S);
  }
  if (TT.sort) {
    char *w[] = {"general-numeric", "human-numeric", "month", "numeric",
      "random", "version"};
    long long f[] = {FLAG_g, FLAG_h, FLAG_M, FLAG_n, FLAG_R, FLAG_V};

    for (idx = 0; idx<ARRAY_LEN(w); idx++) if (!strcmp(TT.sort, w[idx])) break;
    if (idx == ARRAY_LEN(w)) {
      fprintf(stderr, "sort: invalid argument '%s' for '--sort'\nValid arguments are:\n"
        "  - 'general-numeric'\n  - 'human-numeric'\n  - 'month'\n  - 'numeric'\n"
        "  - 'random'\n  - 'version'\nTry 'sort --help' for more information.\n", TT.sort);
      toys.exitval = 1;
      xexit();
    }
    toys.optflags |= f[idx];
  }

  // Parse -k sort keys.
  if (TT.k) {
    for (arg = TT.k; arg; arg = arg->next) {
      char *temp, *temp2, *optlist;
      int flag;

      key = add_key();
      temp = TT.kspec = arg->arg;
      for (idx = 0; ; idx++) {
        key->range[2*idx] = sort_position(&temp, 2*idx);
        if (*temp=='.') {
          temp++;
          key->range[2*idx+1] = sort_position(&temp, 2*idx+1);
        }

        for (; *temp && *temp!=','; temp++) {
          // Which flag is this, and can it apply to a key? (dialectsh: by name,
          // so that g, general numeric, is one: the bit counted from the end of
          // the option string was wrong for it)
          optlist = "bdfghiMnrVxR";
          if (!(temp2 = strchr(optlist, *temp)))
            error_exit("Unknown key option.");
          flag = (int []){FLAG_b, FLAG_d, FLAG_f, FLAG_g, FLAG_h, FLAG_i, FLAG_M, FLAG_n,
            FLAG_r, FLAG_V, FLAG_x, FLAG_R}[temp2-optlist];

          // b after the comma affects the end position.
          if (idx && flag==FLAG_b) flag = FLAG_bb;
          key->flags |= flag;
        }
        if (!*temp) break;
        if (idx) error_exit("too many key positions");
        temp++;
      }
    }
  }

  if (FLAG(b)) toys.optflags |= FLAG_bb;
  if (!TT.key_list) add_key()->range[0] = 1;

  // Any local modifier, including r alone, replaces the global ordering.
  for (key = TT.key_list; key; key = key->next_key) {
    int mode;

    if (!key->flags) key->flags = toys.optflags;
    mode = key->flags & (FLAG_n|FLAG_g|FLAG_h|FLAG_M|FLAG_V|FLAG_x|FLAG_R);
    modes |= mode;
    if ((mode & (mode-1)) || (mode && mode!=FLAG_V && (key->flags & (FLAG_d|FLAG_i))))
      error_exit("incompatible ordering options for one key");
  }
  if (modes & FLAG_M) sort_time = sort_locale("LC_TIME", LC_TIME_MASK);
  if (modes & (FLAG_n|FLAG_g|FLAG_h)) {
    char *c;

    sort_numeric = sort_locale("LC_NUMERIC", LC_NUMERIC_MASK);
    sort_dp = '.', sort_ts = 0;
    c = nl_langinfo_l(RADIXCHAR, sort_numeric);
    if (c && c[0] && !c[1]) sort_dp = *c;
    c = nl_langinfo_l(THOUSEP, sort_numeric);
    if (c && c[0] && !c[1]) sort_ts = *c;
  }
  toys.exitval = 0;
  if (modes & FLAG_R) xgetrandom(&sort_seed, sizeof(sort_seed));

  // Open input files and read data, populating TT.lines[TT.linecount]
  loopfiles(toys.optargs, sort_read);
  // dialectsh: an input that could not be opened ends the run before any
  // output, as GNU sort: sort -o FILE keeps FILE (it was truncated before)
  if (toys.exitval) xexit();

  // The compare (-c) logic was handled in sort_read(),
  // so if we got here, we're done.
  if (FLAG(C)||FLAG(c)) goto exit_now;

  // Perform the actual sort
  if (TT.linecount>1) {
    char **tmp = xmalloc(TT.linecount*sizeof(char *));

    sort_merge(TT.lines, tmp, TT.linecount);
    free(tmp);
  }

  // handle unique (-u)
  if (FLAG(u)) {
    for (jdx=0, idx=1; idx<TT.linecount; idx++) {
      if (!compare_keys(&TT.lines[jdx], &TT.lines[idx])) free(TT.lines[idx]);
      else TT.lines[++jdx] = TT.lines[idx];
    }
    if (TT.linecount) TT.linecount = jdx+1;
  }

  // Open output file if necessary. We can't do this until we've finished
  // reading in case the output file is one of the input files.
  if (TT.o) fd = xcreate(TT.o->arg, O_CREAT|O_TRUNC|O_WRONLY, 0666);

  // Output result
  for (idx = 0; idx<TT.linecount; idx++) {
    char *s = TT.lines[idx];
    unsigned i = strlen(s);

    if (!FLAG(z)) s[i] = '\n';
    xwrite(fd, s, i+1);
    if (CFG_TOYBOX_FREE) free(s);
  }

exit_now:
  // dialectsh: a failed close of -o's file is a failed write, status 2 as GNU
  if (fd != 1 && close(fd)) {
    toys.exitval = 2;
    perror_exit("close failed: %s", TT.o->arg);
  }
  if (CFG_TOYBOX_FREE) {
    free(TT.lines);
  }
}
