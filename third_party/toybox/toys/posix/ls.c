/* ls.c - list files
 *
 * Copyright 2012 Andre Renaud <andre@bluewatersys.com>
 * Copyright 2012 Rob Landley <rob@landley.net>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/ls.html
 *
 * Deviations from posix:
 *   add -b (as default instead of -q: -b is unambiguous without collisions)
 *   add -Z -ll --color
 * Deviations from gnu: -N switches off -q (no --show-control-chars)
 *   No --quoting-style=shell-escape, mostly because no short or long opt for it

USE_LS(NEWTOY(ls, "(time-style):(sort):(color):;(full-time)(show-control-chars)\377(block-size)#=1024<1\241(group-directories-first)\376ZgoACFHLNRSUXabcdfhikl@mnpqrstuw#=80<0x1[-Cxm1][-Cxml][-Cxmo][-Cxmg][-cu][-ftS][-HL][-Nqb][-k\377]", TOYFLAG_BIN|TOYFLAG_GNUOPTS|TOYFLAG_ARGFAIL(2)))

config LS
  bool "ls"
  default y
  help
    usage: ls [-1ACFHLNRSUXZabcdfghilmnopqrstuwx] [--color[=auto]] [FILE...]

    List files

    what to show:
    -A  all files except . and ..      -a  all files including .hidden
    -b  escape nongraphic chars        -d  directory, not contents
    -F  append /dir *exe @sym |FIFO    -f  files (no sort/filter/format)
    -H  follow command line symlinks   -i  inode number
    -L  follow symlinks                -N  no escaping, even on tty
    -p  put '/' after dir names        -q  unprintable chars as '?'
    -R  recursively list in subdirs    -s  storage used (units of --block-size)
    -Z  security context

    output formats:
    -1  list one file per line         -C  columns (sorted vertically)
    -g  like -l but no owner           -h  human readable sizes
    -k  reset --block-size to default  -l  long (show full details)
    -m  comma separated                -ll long with nanoseconds (--full-time)
    -n  long with numeric uid/gid      -o  long without group column
    -r  reverse order                  -w  set column width
    -x  columns (horizontal sort)

    sort by:  (also --sort=longname,longname... ends with alphabetical)
    -c  ctime      -r  reverse    -S  size     -t  time    -u  atime    -U  none
    -X  extension  -!  dirfirst   -~  nocase

    --time-style STYLE  locale, iso, long-iso, full-iso or +FORMAT
    --block-size N	block size for -s (default 1024, -k resets to 1024)
    --color  =always (default)  =auto (when stdout is tty) =never
        exe=green  suid=red  suidfile=redback  stickydir=greenback
        device=yellow  symlink=turquoise/red  dir=blue  socket=purple

    Long output uses -cu for display, use -ltc/-ltu to also sort by ctime/atime.
*/

#define FOR_ls
#include "toys.h"
#include <sys/xattr.h>
#include <fnmatch.h>

// test sst output (suid/sticky in ls flaglist)

// ls -lR starts .: then ./subdir:

GLOBALS(
  struct arg_list *hide, *I;
  long w, l;
  char *block_size, *indicator, *quoting;
  long T;
  char *color, *sort, *time_style;

  struct dirtree *files, *singledir;
  unsigned screen_width;
  int nl_title;
  char *escmore;
  int tty, qs, qalign, noexe, eol;
  long long bsize;
  char *bsuffix;
)

// (dialectsh: the LC_TIME of the time column, as GNU ls: month names follow
// it, padded to one width as GNU pads them; 0 is the C locale)
static _Thread_local locale_t ls_time;
static _Thread_local char ls_abmon[12][64];

static void ls_time_init(void)
{
  int i, w[12], max = 0;

  ls_time = 0;
  *ls_abmon[0] = 0;
#if DSH_LOCALE
  if (!(ls_time = vp_timelocale())) return;
  for (i = 0; i<12; i++) {
    char *m = nl_langinfo_l(ABMON_1+i, ls_time), *p = m;
    unsigned wc;
    int len;

    if (strchr(m, '%') || strlen(m)>24) return;
    // a name a byte character type cannot read: no padding (GNU ls with
    // only LC_TIME set to a UTF-8 locale)
    for (w[i] = 0; *p; p += len) {
      if (MB_CUR_MAX==1 && (unsigned char)*p>127) return;
      if ((len = utf8towc(&wc, p, 4))<1) return;
      w[i] += wcwidth(wc)>0 ? wcwidth(wc) : 0;
    }
    if (w[i]>max) max = w[i];
  }
  // a name that starts with a digit (3月) is padded on the left, as GNU ls
  for (i = 0; i<12; i++) {
    char *m = nl_langinfo_l(ABMON_1+i, ls_time);

    if (isdigit(*m)) sprintf(ls_abmon[i], "%*s%s", max-w[i], "", m);
    else sprintf(ls_abmon[i], "%s%*s", m, max-w[i], "");
  }
#endif
}

// Callback from crunch_str to represent unprintable chars
static int crunch_qb(FILE *out, int cols, int wc)
{
  int len = 1;
  char buf[32];

  // (dialectsh: a newline that could be read as the end of the name is a ?, as
  // GNU ls since 9.12, on a terminal or not)
  if (FLAG(q) || (wc=='\n'
      && !(FLAG(b) || FLAG(X23) || FLAG(show_control_chars)))) *buf = '?';
  else {
    if (wc<256) *buf = wc;
    // scrute the inscrutable, eff the ineffable, print the unprintable
    else if ((len = wcrtomb(buf, wc, 0) ) == -1) len = 1;
    if (FLAG(b)) {
      char *to = buf, *from = buf+24;
      int i, j;

      memcpy(from, to, 8);
      for (i = 0; i<len; i++) {
        *to++ = '\\';
        if (strchr(TT.escmore, from[i])) *to++ = from[i];
        else if (-1 != (j = stridx("\\\a\b\e\f\n\r\t\v", from[i])))
          *to++ = "\\abefnrtv"[j];
        else to += sprintf(to, "%03o", from[i]);
      }
      len = to-buf;
    }
  }

  if (cols<len) len = cols;
  if (out) fwrite(buf, len, 1, out);

  return len;
}

// Returns wcwidth(utf8) version of strlen with -qb escapes
static int strwidth(char *s)
{
  return crunch_str(&s, INT_MAX, 0, TT.escmore, crunch_qb);
}

// dialectsh: GNU's quoting styles (--quoting-style, -Q, QUOTING_STYLE); the
// first three are toybox's own -q/-b/raw output
enum {QS_DEFAULT, QS_LITERAL, QS_ESCAPE, QS_SHELL, QS_SHELLA, QS_SHELLE, QS_SHELLEA,
  QS_C, QS_LOCALE, QS_CLOCALE};
static char *ls_styles[] = {"", "literal", "escape", "shell", "shell-always",
  "shell-escape", "shell-escape-always", "c", "locale", "clocale", 0};

// the length of the character at s, and whether it is printable here
static int ls_char(char *s, int *printable)
{
  wchar_t wc;
  mbstate_t st;
  size_t n;

  memset(&st, 0, sizeof(st));
  n = mbrtowc(&wc, s, MB_CUR_MAX, &st);
  if (n == (size_t)-1 || n == (size_t)-2 || !n) {
    *printable = 0;
    return 1;
  }
  *printable = iswprint(wc);

  return n;
}

// the C escape of byte c (\n, \t ... or \ooo)
static char *ls_cesc(char *to, unsigned char c)
{
  int j = stridx("\a\b\f\n\r\t\v", c);

  if (j >= 0) to += sprintf(to, "\\%c", "abfnrtv"[j]);
  else to += sprintf(to, "\\%03o", c);

  return to;
}

// name quoted in style TT.qs, in a new string; *quoted says whether quotes
// were added
static char *ls_quote(char *name, int *quoted)
{
  char *out = xmalloc(4*strlen(name)+16), *to = out, *p;
  int k, pr, need = !*name || *name=='#' || *name=='~', ctl = 0, sq = 0, inq;
  int qs = TT.qs;

  for (p = name; *p; p += k) {
    k = ls_char(p, &pr);
    if (!pr) ctl = 1;
    if (*p=='\'') sq = 1;
    if (strchr(" \t\n!\"$&'()*;<=>?[\\]^`|", *p) || (unsigned char)*p < 32 || *p == 127) need = 1;
  }
  *quoted = 1;
  if (qs == QS_C || qs == QS_CLOCALE || qs == QS_LOCALE) {
    char *q = qs != QS_LOCALE ? "\"" : MB_CUR_MAX > 1 ? "\xe2\x80\x98" : "'",
      *e = qs != QS_LOCALE ? "\"" : MB_CUR_MAX > 1 ? "\xe2\x80\x99" : "'";

    to = stpcpy(to, q);
    for (p = name; *p; p += k) {
      k = ls_char(p, &pr);
      if (*p == '\\' || (*p == '"' && qs != QS_LOCALE) || (*p == '\'' && qs == QS_LOCALE && *q == '\'')) {
        *to++ = '\\';
        *to++ = *p;
      } else if (!pr) for (pr = 0; pr<k; pr++) to = ls_cesc(to, p[pr]);
      else to = stpncpy(to, p, k);
    }
    strcpy(to, e);
  } else if (!need && (qs == QS_SHELL || (qs == QS_SHELLE && !ctl))) {
    strcpy(out, name);
    *quoted = 0;
  } else if (qs == QS_SHELL || qs == QS_SHELLA || !ctl) {
    // in "..." when that needs no escapes, else in '...' with '\''
    if (sq && !strpbrk(name, "\"$`\\!")) sprintf(out, "\"%s\"", name);
    else {
      *to++ = '\'';
      for (p = name; *p; p++) {
        if (*p == '\'') to = stpcpy(to, "'\\''");
        else *to++ = *p;
      }
      strcpy(to, "'");
    }
  } else {
    // shell-escape: what is not printable goes in $'...'
    // (inq: 1 in '...', 2 in $'...'; what is not printable in a row shares one)
    *to++ = '\'';
    for (inq = 1, p = name; *p; p += k) {
      k = ls_char(p, &pr);
      if (pr) {
        if (inq != 1) to = stpcpy(to, "''");
        inq = 1;
        if (*p == '\'') to = stpcpy(to, "'\\''");
        else to = stpncpy(to, p, k);
      } else {
        if (inq == 1) to = stpcpy(to, "'$'");
        inq = 2;
        for (pr = 0; pr<k; pr++) to = ls_cesc(to, p[pr]);
      }
    }
    *to++ = '\'';
    *to = 0;
  }

  return out;
}

// the display width of a name as it is printed (and its alignment space)
static int ls_namewidth(char *name)
{
  char *q, *p;
  int quoted, w = 0, k, pr;
  wchar_t wc;
  mbstate_t st;

  if (TT.qs < QS_SHELL) return strwidth(name);
  q = ls_quote(name, &quoted);
  for (p = q; *p; p += k) {
    k = ls_char(p, &pr);
    memset(&st, 0, sizeof(st));
    if (pr && mbrtowc(&wc, p, k, &st) == k && wcwidth(wc) >= 0) w += wcwidth(wc);
    else w++;
  }
  free(q);

  return w + (TT.qalign && !quoted);
}

// print a name in the quoting style
static void ls_putname(char *name)
{
  char *q;
  int quoted;

  q = ls_quote(name, &quoted);
  if (TT.qalign && !quoted) putchar(' ');
  fputs(q, stdout);
  free(q);
}

// pad from column from to column to with tabs where they fit (-T), as GNU
static void ls_indent(unsigned from, unsigned to)
{
  while (from < to) {
    if (TT.T && to/TT.T > (from+1)/TT.T) {
      putchar('\t');
      from += TT.T - from%TT.T;
    } else {
      putchar(' ');
      from++;
    }
  }
}

static char endtype(struct stat *st)
{
  mode_t mode = st->st_mode;
  if ((FLAG(F)||FLAG(p)) && S_ISDIR(mode)) return '/';
  if (FLAG(F)) {
    if (S_ISLNK(mode)) return '@';
    if (S_ISREG(mode) && (mode&0111) && !TT.noexe) return '*';
    if (S_ISFIFO(mode)) return '|';
    if (S_ISSOCK(mode)) return '=';
  }
  return 0;
}

static int numlen(long long ll)
{
  return snprintf(0, 0, "%llu", ll);
}

static int print_with_h(char *s, long long value, int blocks)
{
  // (dialectsh: --si, and --block-size for sizes too, with the suffix it was
  // given without a number, as GNU)
  if (FLAG(X22)) return human_readable(s, blocks ? value*1024 : value, HR_1000);
  if (FLAG(X7F) && !FLAG(h)) {
    unsigned long long b = blocks ? value*1024ULL : value;

    return sprintf(s, "%llu%s", b/TT.bsize + !!(b%TT.bsize), TT.bsuffix);
  }
  if (blocks) value = (value * 1024) / TT.bsize;
  if (FLAG(h)) return human_readable(s, value, 0);
  else return sprintf(s, "%lld", value);
}

// Figure out size of printable entry fields for display indent/wrap

static void entrylen(struct dirtree *dt, unsigned *len)
{
  struct stat *st = &(dt->st);
  char tmp[64];

  *len = ls_namewidth(dt->name);
  if (endtype(st)) ++*len;
  if (FLAG(m)) ++*len;

  len[1] = FLAG(i) ? numlen(st->st_ino) : 0;
  if (FLAG(l)||FLAG(o)||FLAG(n)||FLAG(g)) {
    len[2] = numlen(st->st_nlink);
    len[3] = FLAG(n) ? numlen(st->st_uid) : strwidth(getusername(st->st_uid));
    len[4] = FLAG(n) ? numlen(st->st_gid) : strwidth(getgroupname(st->st_gid));
    // (dialectsh: a ? each for what is not known)
    if (dt->again&DIRTREE_STATLESS) len[3] = len[4] = 1;
    if (S_ISBLK(st->st_mode) || S_ISCHR(st->st_mode)) {
      // cheating slightly here: assuming minor is always 3 digits to avoid
      // tracking another column
      len[5] = numlen(dev_major(st->st_rdev))+5;
    } else len[5] = print_with_h(tmp, st->st_size, 0);
  }

  len[6] = FLAG(s) ? print_with_h(tmp, st->st_blocks, 1) : 0;
  len[7] = FLAG(Z) ? strwidth((char *)dt->extra+1) : 0;
}

// dialectsh: a directory, or a link to one, for --group-directories-first as GNU
static int ls_isdir(struct dirtree *dt)
{
  struct stat st;

  if (S_ISDIR(dt->st.st_mode)) return 1;
  if (!S_ISLNK(dt->st.st_mode)) return 0;

  if (dt->parent && dt->parent->dirfd >= 0)
    return !fstatat(dt->parent->dirfd, dt->name, &st, 0) && S_ISDIR(st.st_mode);
  else {
    char *path = dirtree_path(dt, 0);
    int dir = !stat(path, &st) && S_ISDIR(st.st_mode);

    free(path);
    return dir;
  }
}

// dialectsh: -I, --hide (without -a and -A) and -B leave out matching names
static int ls_hidden(char *name)
{
  struct arg_list *al;

  if (FLAG(B) && *name && name[strlen(name)-1]=='~') return 1;
  for (al = TT.I; al; al = al->next) if (!fnmatch(al->arg, name, FNM_PERIOD)) return 1;
  if (!FLAG(a) && !FLAG(A))
    for (al = TT.hide; al; al = al->next) if (!fnmatch(al->arg, name, FNM_PERIOD)) return 1;

  return 0;
}

// Perform one or more comparisons on a pair of files.
// Reused FLAG_a to mean "alphabetical"
static int do_compare(struct dirtree *a, struct dirtree *b, long long flags)
{
  struct timespec *ts1 = 0, *ts2;
  char *s1, *s2;
  int ret;

// TODO -? nocase  -! dirfirst

  if (flags&FLAG_S) {
    if (a->st.st_size > b->st.st_size) return -1;
    else if (a->st.st_size < b->st.st_size) return 1;
  }
  if (flags&FLAG_t) ts1 = &a->st.st_mtim, ts2 = &b->st.st_mtim;
  if (flags&FLAG_u) ts1 = &a->st.st_atim, ts2 = &b->st.st_atim;
  if (flags&FLAG_c) ts1 = &a->st.st_ctim, ts2 = &b->st.st_ctim;
  if (ts1) {
    // Newest is first by default, so return values are backwards
    if (ts1->tv_sec > ts2->tv_sec) return -1;
    else if (ts1->tv_sec < ts2->tv_sec) return 1;
    else if (ts1->tv_nsec > ts2->tv_nsec) return -1;
    else if (ts1->tv_nsec < ts2->tv_nsec) return 1;
  }
  if (flags&FLAG_X21) // dirfirst
    if (ls_isdir(a)!=ls_isdir(b)) return ls_isdir(a) ? -1 : 1;

  // -X is a form of alphabetical sort, without -~ do case sensitive comparison
  s1 = 0;
  if (flags&FLAG_X) {
    s1 = strrchr(a->name, '.');
    s2 = strrchr(b->name, '.');
    if (s2 && !s1) return -1;
    if (s1 && !s2) return 1;
    if (!(flags&FLAG_X7E)) flags |= FLAG_a;
    // dialectsh: the same extension (or none) sorts by the whole name, as GNU
    if (s1 && (ret = strcmp(s1, s2))) return ret;
    s1 = 0;
  }
  // dialectsh: -v, names in version order
  if (flags&FLAG_v) return strverscmp(a->name, b->name);
  if (!s1) {
    s1 = a->name;
    s2 = b->name;
  }

  // case insensitive sort falls back to case sensitive sort when equal
  ret = (flags&FLAG_X7E) ? strcasecmp(s1, s2) : 0;
  if (!ret && (flags&FLAG_a)) ret = strcmp(s1, s2);

  return ret;
}

int comma_start(char **aa, char *b)
{
  return strstart(aa, b) && (!**aa || **aa==',');
}

// callback for qsort
static int compare(void *a, void *b)
{
  struct dirtree *dta = *(struct dirtree **)a;
  struct dirtree *dtb = *(struct dirtree **)b;
  char *ss = TT.sort;
  long long ll = 0;
  int ret = 0;
// TODO: test --sort=reverse with fallback alphabetical

  // --group-directories-first comes before every sort key and -r does not reverse it, as coreutils; --sort=none
  // (-U) turns it off
  if (FLAG(X21) && !(ss && strstr(ss, "none")) && ls_isdir(dta)!=ls_isdir(dtb))
    return ls_isdir(dta) ? -1 : 1;

  if (ss) for (;;) {
    while (*ss==',') ss++;
    if (!*ss) break;
    if (comma_start(&ss, "reverse")) toys.optflags |= FLAG_r;
    else if (comma_start(&ss, "none")) goto skip;
    else if (comma_start(&ss, "ctime")) ll = FLAG_c;
    else if (comma_start(&ss, "size")) ll = FLAG_S;
    else if (comma_start(&ss, "time")) ll = FLAG_t;
    else if (comma_start(&ss, "atime")) ll = FLAG_u;
    else if (comma_start(&ss, "nocase")) ll = FLAG_X7E;
    else if (comma_start(&ss, "extension")) ll = FLAG_X;
    else if (comma_start(&ss, "dirfirst")) ll = FLAG_X21;
    else error_exit("bad --sort %s", ss);

    if (!ret) ret = do_compare(dta, dtb, ll);
  }

  // Alpha fallback sort, and handle short opts
  if (!ret) {
    ll = toys.optflags|FLAG_a;
    // (dialectsh: an order asked for by name goes before the one -c or -u
    // brings along, as GNU: ls -uX)
    if (FLAG(X)|FLAG(v)) ll &= ~(FLAG_c|FLAG_u);
    // historical nonsense: -lc displays -c but doesn't sort, -ltc sorts.
    if (FLAG(o)|FLAG(l)) {
      if (!FLAG(t)) ll &= ~(FLAG_c|FLAG_u);
      else if (FLAG(c)||FLAG(u)) ll &= ~FLAG_t;
    }
    ret = do_compare(dta, dtb, ll);
  }
skip:
  if (FLAG(r)) ret *= -1;

  return ret;
}

// dialectsh: --color=always in a listing that goes to no terminal: ours prints
// no colours there, but GNU looks at the files for them, where a terminal or
// $LS_COLORS gives it colours at all
static int ls_colored(void)
{
  char *term = getenv("TERM"), *cc = getenv("LS_COLORS"), *ct = getenv("COLORTERM");

  if (FLAG(color)) return 1;
  if (!TT.color || (strcmp(TT.color, "always") && strcmp(TT.color, "yes")
      && strcmp(TT.color, "force"))) return 0;

  return (cc && *cc) || (ct && *ct) || (term && *term && strcmp(term, "dumb"));
}

// dialectsh: does the listing need more of an entry than its name and type (of
// mode, 0 when that is not known either)? As GNU: a column or an order by size
// or time does of all, a mark or a colour of some types
static int ls_needs(mode_t mode)
{
  if (FLAG(l)||FLAG(o)||FLAG(n)||FLAG(g)||FLAG(i)||FLAG(s)||FLAG(Z)) return 1;
  if (TT.sort) {
    if (strstr(TT.sort, "size") || strstr(TT.sort, "time")) return 1;
  } else if (FLAG(S)||FLAG(t)) return 1;
  else if ((FLAG(u)||FLAG(c)) && !(FLAG(v)||FLAG(X)||FLAG(U)||FLAG(f))) return 1;

  if (!mode || (FLAG(L) && S_ISLNK(mode)))
    if (FLAG(F)||FLAG(p)||FLAG(R)||FLAG(X21)||ls_colored()) return 1;
  if (S_ISLNK(mode)) return FLAG(X21);
  if (S_ISREG(mode) && FLAG(F) && !TT.noexe) return 1;

  return (S_ISREG(mode)||S_ISDIR(mode)) && ls_colored();
}

// dialectsh: an entry of a directory that cannot be looked at (with -L also a
// link that leads nowhere): named, status 1, when the listing needs more than
// is known of it, and listed with ? for that, as GNU
static void ls_lost(struct dirtree *new)
{
  struct stat st;
  int status = toys.exitval, fd;
  mode_t mode = new->st.st_mode&S_IFMT;
  char *path;

  if (!new->parent || !new->parent->parent) return;
  if (!(new->again&DIRTREE_STATLESS) && !(FLAG(L) && S_ISLNK(mode))) return;
  fd = new->parent->dirfd;
  if (!fstatat(fd, new->name, &st, AT_SYMLINK_NOFOLLOW)) mode = st.st_mode&S_IFMT;
  if (ls_needs(mode)
      && fstatat(fd, new->name, &st, FLAG(L) ? 0 : AT_SYMLINK_NOFOLLOW))
  {
    int e = errno;

    path = dirtree_path(new, 0);
    errno = e;
    // (an entry of the directory "." is named without it)
    perror_msg("cannot access '%s'", (new->parent->parent->parent
      || strcmp(new->parent->name, ".")) ? path : new->name);
    toys.exitval = status ? : 1;
    free(path);
  }
  memset(&new->st, 0, sizeof(new->st));
  new->st.st_mode = mode;
  new->again |= DIRTREE_STATLESS;
}

// callback from dirtree_recurse() determining how to handle this entry.

static int filter(struct dirtree *new)
{
  // Special case to handle enormous dirs without running out of memory.
  // (dialectsh: --color=always looks at each entry)
  if (toys.optflags == (FLAG_1|FLAG_f) && !TT.color) {
    xprintf("%s\n", new->name);
    return 0;
  }

  // Skip hidden children before allocating their metadata. Explicit operands
  // have a dummy parent and must still be displayed.
  if (new->parent && new->parent->parent && !FLAG(a) && !FLAG(f)
      && ((!FLAG(A) && *new->name=='.') || !dirtree_notdotdot(new))) return 0;
  if (new->parent && new->parent->parent && ls_hidden(new->name)) return 0;
  ls_lost(new);

  if (FLAG(Z)||FLAG(l)||FLAG(o)||FLAG(n)||FLAG(g)) {
    char *path = dirtree_path(new, 0), *meta;
    int follow = !S_ISLNK(new->st.st_mode);
    ssize_t n = (follow ? getxattr : lgetxattr)(path, "security.selinux", 0, 0);
    ssize_t acl = (follow ? getxattr : lgetxattr)(path, "system.posix_acl_access", 0, 0);
    ssize_t def = S_ISDIR(new->st.st_mode) ? getxattr(path, "system.posix_acl_default", 0, 0) : 0;

    // First byte is the long-listing marker, the rest the -Z context.
    meta = xzalloc((n>0 ? n : 1)+2);
    meta[0] = (new->again&DIRTREE_STATLESS) ? '?' : acl>28 || def>0 ? '+' : n>0 ? '.' : ' ';
    meta[1] = '?';
    if (FLAG(Z) && n>0 && (follow ? getxattr : lgetxattr)(path, "security.selinux", meta+1, n)<0)
      strcpy(meta+1, "?");
    new->extra = (long)meta;
    free(path);
  }

  if (FLAG(u)) new->st.st_mtime = new->st.st_atime;
  if (FLAG(c)) new->st.st_mtime = new->st.st_ctime;
  new->st.st_blocks >>= 1; // Use 1KiB blocks rather than 512B blocks.

  if (FLAG(a)||FLAG(f)) return DIRTREE_SAVE;
  if (!FLAG(A) && *new->name=='.') return 0;

  return dirtree_notdotdot(new) & DIRTREE_SAVE;
}

// For column view, calculate horizontal position (for padding) and return
// index of next entry to display.

static unsigned long next_column(unsigned long ul, unsigned long dtlen,
  unsigned columns, unsigned *xpos)
{
  unsigned height, extra;

  // Horizontal sort is easy
  if (!FLAG(C)) {
    *xpos = ul % columns;
    return ul;
  }

  // vertical sort (-x), uneven rounding goes along right edge
  height = (dtlen+columns-1)/columns; // round up
  extra = dtlen%height; // how many rows are wider?
  if (extra && ul >= extra*columns) ul -= extra*columns--;
  else extra = 0;

  return (*xpos = ul % columns)*height + extra + ul/columns;
}

static int color_from_mode(mode_t mode)
{
  int color = 0;

  if (S_ISDIR(mode)) color = 256+34;
  else if (S_ISLNK(mode)) color = 256+36;
  else if (S_ISBLK(mode) || S_ISCHR(mode)) color = 256+33;
  else if (S_ISREG(mode) && (mode&0111)) color = 256+32;
  else if (S_ISFIFO(mode)) color = 33;
  else if (S_ISSOCK(mode)) color = 256+35;

  return color;
}

static void zprint(int zap, char *pat, int len, unsigned long arg)
{
  char tmp[32];

  sprintf(tmp, "%%*%s", zap ? "s" : pat);
  if (zap && pat[strlen(pat)-1]==' ') strcat(tmp, " ");
  printf(tmp, len, zap ? (unsigned long)"?" : arg);
}

// Display a list of dirtree entries, according to current format
// Output types -1, -l, -C, or stream

// dialectsh: ls -R keeps at most LS_FDKEEP directory descriptors open, however
// deep the tree: below that depth a directory's descriptor is closed while
// a subdirectory is listed, and opened again from it with ".." (by path for
// a followed link), checked against its device and inode (lib/dirtree.c)
#define LS_FDKEEP 16
static int ls_depth;

// (dialectsh: strftime for the date column, with %N, which strftime lacks, and
// the padded month names of ls_time)
static void ls_strftime(char *buf, size_t len, char *f, struct tm *tm, long ns)
{
  char expanded[1024], *to;

  // Expand only unescaped %N and %b.
  for (to = expanded; *f && to-expanded<sizeof(expanded)-64; f++) {
    if (*f=='%' && f[1]=='N') {
      to += sprintf(to, "%09ld", ns);
      f++;
    } else if (*f=='%' && f[1]=='b' && *ls_abmon[0]) {
      to += sprintf(to, "%s", ls_abmon[tm->tm_mon]);
      f++;
    } else {
      *to++ = *f;
      if (*f=='%' && f[1]=='%') *to++ = *++f;
    }
  }
  *to = 0;
  if (!vp_tbstrftime_l(buf, len, expanded, tm, ls_time)) *buf = 0;
}

// (dialectsh: the date column of -l for the time ts)
static void ls_date(char *buf, size_t len, struct timespec *ts)
{
  char fmt[512], *style = TT.time_style, *f, *nl;
  time_t now = time(0), zero = 0;
  // GNU's default distinguishes recent dates from old or future ones.
  int recent = ts->tv_sec<=now && difftime(now, ts->tv_sec)<31556952/2;
  struct tm *tm = localtime(&ts->tv_sec);

  if (!strcmp(style, "full-iso")) f = "%F %T.%N %z";
  else if (!strcmp(style, "long-iso")) f = "%F %H:%M";
  else if (!strcmp(style, "iso")) f = recent ? "%m-%d %H:%M" : "%F ";
  else if (*style=='+') {
    snprintf(fmt, sizeof(fmt), "%s", style+1);
    f = fmt;
    if ((nl = strchr(fmt, '\n'))) {
      *nl++ = 0;
      if (recent) f = nl;
    }
  } else f = recent ? "%b %e %H:%M" : "%b %e  %Y";

  if (tm) ls_strftime(buf, len, f, tm, ts->tv_nsec);
  else {
    // a year that does not fit an int: the number of seconds, to the right in
    // a field as wide as the date of 1970, as GNU ls
    *buf = 0;
    if ((tm = localtime(&zero))) ls_strftime(buf, len, f, tm, 0);
    snprintf(buf, len, "%*lld", (int)strlen(buf), (long long)ts->tv_sec);
  }
}

static int listfiles(int dirfd, struct dirtree *indir, int keep);

static int ls_subdir(int dirfd, struct dirtree *indir, struct dirtree *dt)
{
  struct stat st, st2;
  int fd = openat(dirfd, dt->name, 0), up;
  char *path;

  if (fd == -1 || ls_depth < LS_FDKEEP || fstat(dirfd, &st)) {
    listfiles(fd, dt, 0);

    return dirfd;
  }
  close(dirfd);
  if ((fd = listfiles(fd, dt, 1)) == -1) up = -1;
  else {
    up = openat(fd, "..", O_RDONLY|O_DIRECTORY);
    close(fd);
  }
  if (up != -1 && (fstat(up, &st2) || st2.st_dev != st.st_dev
      || st2.st_ino != st.st_ino)) {
    close(up);
    up = -1;
  }
  path = dirtree_path(indir, 0);
  if (up == -1 && (up = open(path, O_RDONLY|O_DIRECTORY)) != -1
      && (fstat(up, &st2) || st2.st_dev != st.st_dev
      || st2.st_ino != st.st_ino)) {
    close(up);
    up = -1;
  }
  if (up == -1) error_msg("%s: directory moved during the walk", path);
  free(path);

  return up;
}

// dialectsh: ls -R does not enter a directory it is in (a followed link, or a
// mount, that leads back up), as GNU
static int ls_cycle(struct dirtree *dt)
{
  struct dirtree *up;
  char *path;

  for (up = dt->parent; up && up->parent; up = up->parent)
    if (up->st.st_ino==dt->st.st_ino && up->st.st_dev==dt->st.st_dev) break;
  if (!up || !up->parent) return 0;
  path = dirtree_path(dt, 0);
  error_msg("%s: not listing already-listed directory", path);
  toys.exitval = 2;
  free(path);

  return 1;
}

static int listfiles(int dirfd, struct dirtree *indir, int keep)
{
  struct dirtree *dt, **sort;
  unsigned long dtlen, ul = 0;
  int anymarker = 0, shown = 0;
  unsigned colpos = 0;
  unsigned width, totals[8], len[8], totpad = 0,
    *colsizes = (unsigned *)toybuf, columns = sizeof(toybuf)/4;
  char tmp[1024];

  if (-1 == dirfd) {
    perror_msg_raw(indir->name);

    return -1;
  }

  memset(totals, 0, sizeof(totals));
  memset(len, 0, sizeof(len));

  // Top level directory was already populated by main()
  if (!indir->parent) {
    // Silently descend into single directory listed by itself on command line.
    // In this case only show dirname/total header when given -R.
    dt = indir->child;
    // (dialectsh: only when it was the one operand: ls nope dir names dir, as
    // GNU, though nope is not listed)
    if (dt && S_ISDIR(dt->st.st_mode) && !dt->next && !(FLAG(d)||FLAG(R))
        && toys.optc < 2) {
      listfiles(open(dt->name, 0), TT.singledir = dt, 0);

      return -1;
    }

    // Do preprocessing (Dirtree didn't populate, so callback wasn't called.)
    for (;dt; dt = dt->next) filter(dt);
    if (toys.optflags == (FLAG_1|FLAG_f) && !TT.color) return -1;
  // Read directory contents. We dup() the fd because this will close it.
  // This reads/saves contents to display later, except for in "ls -1f" mode.
  } else {
    int status = toys.exitval;

    dirtree_recurse(indir, filter, dirfd,
      DIRTREE_STATLESS|DIRTREE_SYMFOLLOW*FLAG(L));
    // (dialectsh: 1 for a subdirectory that cannot be read, 2 for an operand)
    if (indir->parent->parent && toys.exitval != status)
      toys.exitval = status ? : 1;
  }

  // Copy linked list to array and sort it. Directories go in array because
  // we visit them in sorted order too. (The nested loops let us measure and
  // fill with the same inner loop.)
  for (sort = 0;;sort = xmalloc(dtlen*sizeof(void *))) {
    for (dtlen = 0, dt = indir->child; dt; dt = dt->next, dtlen++)
      if (sort) sort[dtlen] = dt;
    if (sort || !dtlen) break;
  }

  // Label directory if not top of tree, or if -R
  if (indir->parent && (TT.singledir!=indir || FLAG(R))) {
    // (dialectsh: an operand as it was given, with its slashes)
    char *path = indir->parent->parent ? dirtree_path(indir, 0)
      : xstrdup(indir->name);

    if (TT.nl_title++) xputc('\n');
    xprintf("%s:\n", path);
    free(path);
  }

  // Measure each entry to work out whitespace padding and total blocks
  if (!FLAG(f)) {
    unsigned long long blocks = 0;

    if (!FLAG(U)) qsort(sort, dtlen, sizeof(void *), (void *)compare);
    // (dialectsh: with a shell style in columns or -l, names without quotes
    // move one right when any has them, as GNU)
    TT.qalign = 0;
    if ((TT.qs == QS_SHELL || TT.qs == QS_SHELLE)
        && (FLAG(C)||FLAG(x)||FLAG(l)||FLAG(o)||FLAG(n)||FLAG(g))) {
      for (ul = 0; ul<dtlen && !TT.qalign; ul++) {
        char *q = ls_quote(sort[ul]->name, &TT.qalign);

        free(q);
      }
    }
    for (ul = 0; ul<dtlen; ul++) {
      entrylen(sort[ul], len);
      if (sort[ul]->extra && !strchr(" ?", *(char *)sort[ul]->extra)) anymarker = 1;
      for (width = 0; width<8; width++)
        if (len[width]>totals[width]) totals[width] = len[width];
      blocks += sort[ul]->st.st_blocks;
    }
    totpad = totals[1]+!!totals[1]+totals[6]+!!totals[6]+totals[7]+!!totals[7];
    if ((FLAG(h)||FLAG(l)||FLAG(o)||FLAG(n)||FLAG(g)||FLAG(s)) && indir->parent)
    {
      print_with_h(tmp, blocks, 1);
      xprintf("total %s\n", tmp);
    }
  }

  // Find largest entry in each field for display alignment
  if (FLAG(C)||FLAG(x)) {

    // columns can't be more than toybuf can hold, or more than files,
    // or > 1/2 screen width (one char filename, one space).
    if (columns > TT.screen_width/2) columns = TT.screen_width/2;
    if (columns > dtlen) columns = dtlen;

    // Try to fit as many columns as we can, dropping down by one each time
    for (;columns > 1; columns--) {
      unsigned c, cc, totlen = columns;

      memset(colsizes, 0, columns*sizeof(unsigned));
      for (ul = 0; ul<dtlen; ul++) {
        cc = next_column(ul, dtlen, columns, &c);
        if (cc>=dtlen) break; // tilt: remainder bigger than height
        entrylen(sort[cc], len);
        if (c<columns-1) *len += totpad+2;  // 2 spaces between filenames
        // Expand this column if necessary, break if that puts us over budget
        if (*len > colsizes[c]) {
          totlen += (*len)-colsizes[c];
          colsizes[c] = *len;
          if (totlen > TT.screen_width) break;
        }
      }
      // If everything fit, stop here
      if (ul == dtlen) break;
    }
  }

  // Loop through again to produce output.
  width = 0;
  shown = 0;
  for (ul = 0; ul<dtlen; ul++) {
    int ii, zap;
    unsigned curcol, lastlen = *len, color = 0;
    struct stat *st = &((dt = sort[next_column(ul,dtlen,columns,&curcol)])->st);
    mode_t mode = st->st_mode;
    char et = endtype(st), *ss;

    // If we couldn't stat, output ? for most fields
    zap = !st->st_blksize && !st->st_dev && !st->st_ino;
    if (zap && (FLAG(l)||FLAG(o)||FLAG(n)||FLAG(g))) et = 0;

    // Skip directories at the top of the tree when -d isn't set
    if (S_ISDIR(mode) && !indir->parent && !FLAG(d)) continue;
    TT.nl_title=1;

    // Handle padding and wrapping for display purposes
    // (dialectsh: a separator only after something shown: a directory
    // operand sorted first is listed later, below)
    entrylen(dt, len);
    if (ul && shown) {
      if (FLAG(m)) xputc(',');
      if (FLAG(C)||FLAG(x)) {
        if (!curcol) {
          xputc('\n');
          colpos = 0;
        } else {
          if (ul) next_column(ul-1, dtlen, columns, &curcol);
          // (dialectsh: tabs where they fit, as GNU)
          ls_indent(colpos+lastlen+totpad, colpos+colsizes[ul ? curcol : 0]);
          colpos += colsizes[ul ? curcol : 0];
        }
      } else if (FLAG(1) || width+1+*len > TT.screen_width) {
        xputc(FLAG(1) ? TT.eol : '\n');
        width = 0;
      } else {
        xputsn("  "+FLAG(m));
        width += 2-FLAG(m);
      }
    }
    width += *len;
    shown = 1;

    if (FLAG(i)) zprint(zap, "lu ", totals[1], st->st_ino);

    if (FLAG(s)) {
      print_with_h(tmp, st->st_blocks, 1);
      zprint(zap, "s ", totals[6], (unsigned long)tmp);
    }

    if (FLAG(l)||FLAG(o)||FLAG(n)||FLAG(g)) {
      mode_to_string(mode, tmp);
      if (zap) memset(tmp+1, '?', 9);
      printf("%s", tmp);
      if (anymarker) putchar(dt->extra ? *(char *)dt->extra : ' ');
      zprint(zap, "ld", totals[2]+1, st->st_nlink);

      // print user
      if (!FLAG(g)) {
        putchar(' ');
        ii = -totals[3];
        if (zap || FLAG(n)) zprint(zap, "lu", ii, st->st_uid);
        else draw_trim_esc(getusername(st->st_uid), ii, abs(ii), TT.escmore,
                           crunch_qb);
      }

      // print group
      if (!FLAG(o)) {
        putchar(' ');
        ii = -totals[4];
        if (zap || FLAG(n)) zprint(zap, "lu", ii, st->st_gid);
        else draw_trim_esc(getgroupname(st->st_gid), ii, abs(ii), TT.escmore,
                           crunch_qb);
      }
    }
    if (FLAG(Z)) printf(" %-*s "+!FLAG(l), -(int)totals[7], (char *)dt->extra+1);

    if (FLAG(l)||FLAG(o)||FLAG(n)||FLAG(g)) {
      // print major/minor, or size
      if (!zap && (S_ISCHR(st->st_mode) || S_ISBLK(st->st_mode)))
        printf("% *d,% 4d", totals[5]-4, dev_major(st->st_rdev),
          dev_minor(st->st_rdev));
      else {
        print_with_h(tmp, st->st_size, 0);
        zprint(zap, "s", totals[5]+1, (unsigned long)tmp);
      }

      ls_date(tmp, sizeof(tmp), &st->st_mtim);
      putchar(' ');
      zprint(zap, "s ", zap ? strlen(tmp) : 0, (unsigned long)tmp);
    }

    if (FLAG(color)) {
      color = color_from_mode(st->st_mode);
      if (color) printf("\e[%d;%dm", color>>8, color&255);
    }

    ss = dt->name;
    if (TT.qs >= QS_SHELL) ls_putname(ss);
    else crunch_str(&ss, INT_MAX, stdout, TT.escmore, crunch_qb);
    if (color) printf("\e[0m");

    if ((FLAG(l)||FLAG(o)||FLAG(n)||FLAG(g)) && S_ISLNK(mode) && !zap) {
      printf(" -> ");
      if (!zap && FLAG(color)) {
        struct stat st2;

        if (fstatat(dirfd, dt->symlink, &st2, 0)) color = 256+31;
        else color = color_from_mode(st2.st_mode);

        if (color) printf("\e[%d;%dm", color>>8, color&255);
      }

      if (TT.qs >= QS_SHELL && !zap) {
        int al = TT.qalign;

        TT.qalign = 0;
        ls_putname(dt->symlink);
        TT.qalign = al;
      } else zprint(zap, "s", 0, (unsigned long)dt->symlink);
      if (!zap && color) printf("\e[0m");
    }

    if (et) xputc(et);
  }

  if (width) xputc(FLAG(1) ? TT.eol : '\n');

  // Free directory entries, recursing first if necessary.

  ls_depth++;
  for (ul = 0; ul<dtlen; free(sort[ul++])) {
    if (!FLAG(d) && S_ISDIR(sort[ul]->st.st_mode) && dirfd != -1) {

    // Recurse into dirs if at top of the tree or given -R
    if (!indir->parent || (FLAG(R) && dirtree_notdotdot(sort[ul])
        && !ls_cycle(sort[ul])))
      dirfd = ls_subdir(dirfd, indir, sort[ul]);
    }
    free((void *)sort[ul]->extra);
  }
  ls_depth--;
  free(sort);
  if (keep) return dirfd;
  if (dirfd != AT_FDCWD && dirfd != -1) close(dirfd);

  return -1;
}

// dialectsh: of --sort and the letters for an order (-t -S -X -v -U -f) the last
// one counts, as GNU: a letter behind --sort switches it off
static void ls_lastsort(void)
{
  char **a = toys.argv, *c;

  while (*a && (TT.sort<*a || TT.sort>*a+strlen(*a))) a++;
  while (*a && *++a && strcmp(*a, "--")) if (**a == '-' && (*a)[1] != '-') {
    for (c = *a+1; *c; c++) {
      if (strchr("tSXvUf", *c)) {
        TT.sort = 0;
        return;
      }
      // (an option with an argument: the rest of the word, or the next one)
      if (strchr("IwT", *c)) {
        if (!c[1] && a[1]) a++;
        break;
      }
    }
  }
}

void ls_main(void)
{
  char **s, *noargs[] = {".", 0};
  struct dirtree *dt;
  int userb = FLAG(b);

  if (TT.sort) ls_lastsort();
  if (FLAG(full_time)) {
    toys.optflags |= FLAG_l;
    TT.l = 2;
  }

  if (!TT.time_style) TT.time_style = TT.l>1 ? "full-iso" : getenv("TIME_STYLE");
  if (!TT.time_style) TT.time_style = "locale";
  if (!strncmp(TT.time_style, "posix-", 6)) {
    char *loc = getenv("LC_ALL");
    if (!loc || !*loc) loc = getenv("LC_TIME");
    if (!loc || !*loc) loc = getenv("LANG");
    TT.time_style = !loc || !strcmp(loc, "C") || !strcmp(loc, "POSIX") ? "locale" : TT.time_style+6;
  }
  ls_time_init();
  if (*TT.time_style!='+' && strcmp(TT.time_style, "locale") && strcmp(TT.time_style, "iso") && strcmp(TT.time_style, "long-iso") && strcmp(TT.time_style, "full-iso")) {
    toys.exitval = 2;
    error_exit("invalid time style '%s'", TT.time_style);
  }

  // Do we have an implied -1
  if ((TT.tty = isatty(1))) {
    if (!FLAG(show_control_chars)) toys.optflags |= FLAG_b;
    if (FLAG(l)||FLAG(o)||FLAG(n)||FLAG(g)) toys.optflags |= FLAG_1;
    else if (!(FLAG(1)||FLAG(x)||FLAG(m))) toys.optflags |= FLAG_C;
  } else {
    if (!FLAG(m)) toys.optflags |= FLAG_1;
    if (TT.color) toys.optflags ^= FLAG_color;
  }

  // -N *doesn't* disable -q; you need --show-control-chars for that.
  if (FLAG(N)) toys.optflags &= ~FLAG_b;

  // dialectsh: GNU's quoting styles: --quoting-style, -Q, QUOTING_STYLE, and
  // shell-escape by default on a terminal
  {
    char *q = TT.quoting ? : FLAG(Q) ? "c" : 0;
    int i;

    if (!q && !FLAG(N) && !FLAG(q) && !userb && !FLAG(show_control_chars)) {
      q = getenv("QUOTING_STYLE");
      for (i = 1; q && ls_styles[i] && strcmp(q, ls_styles[i]); i++);
      if (q && !ls_styles[i]) q = 0;
      if (!q && TT.tty) q = "shell-escape";
    }
    if (q) {
      for (i = 1; ls_styles[i] && strcmp(q, ls_styles[i]); i++);
      if (!ls_styles[i]) {
        toys.exitval = 2;
        error_exit("invalid argument '%s' for '--quoting-style'", q);
      }
      TT.qs = i;
      toys.optflags &= ~(FLAG_b|FLAG_q);
      if (i == QS_ESCAPE) toys.optflags |= FLAG_b;
    }
  }

  // dialectsh: --indicator-style, --zero, --block-size as GNU
  if (TT.indicator) {
    if (!strcmp(TT.indicator, "none")) toys.optflags &= ~(FLAG_F|FLAG_p);
    else if (!strcmp(TT.indicator, "slash")) toys.optflags |= FLAG_p;
    else if (!strcmp(TT.indicator, "file-type")) toys.optflags |= FLAG_F, TT.noexe = 1;
    else if (!strcmp(TT.indicator, "classify")) toys.optflags |= FLAG_F;
    else {
      toys.exitval = 2;
      error_exit("invalid argument '%s' for '--indicator-style'", TT.indicator);
    }
  }
  TT.eol = '\n';
  if (FLAG(X23)) {
    TT.eol = 0;
    if (!FLAG(l)&&!FLAG(o)&&!FLAG(n)&&!FLAG(g)&&!FLAG(m)) toys.optflags |= FLAG_1;
    toys.optflags &= ~(FLAG_C|FLAG_x);
  }
  TT.bsize = 1024;
  TT.bsuffix = "";
  if (FLAG(X7F)) {
    char *s = TT.block_size, *e;
    int i;

    if (!strcmp(s, "human-readable")) toys.optflags |= FLAG_h;
    else if (!strcmp(s, "si")) toys.optflags |= FLAG_X22;
    else {
      TT.bsize = isdigit(*s) ? strtoll(s, &e, 10) : (e = s, 1);
      if (*e) {
        if ((i = stridx("KMGTPE", toupper(*e))) < 0) i = -9;
        if (!isdigit(*s)) TT.bsuffix = e;
        e++;
        while (i-- >= 0) TT.bsize *= (*e == 'B') ? 1000 : 1024;
        if (*e == 'B' || !strcmp(e, "iB")) e += (*e == 'B') ? 1 : 2;
        if (i < -2 || *e) TT.bsize = 0;
      }
      if (TT.bsize <= 0) {
        toys.exitval = 2;
        error_exit("invalid --block-size argument '%s'", TT.block_size);
      }
    }
  }

  TT.screen_width = 80;
  if (FLAG(w)) TT.screen_width = TT.w+2;
  else terminal_size(&TT.screen_width, NULL);
  if (TT.screen_width<2) TT.screen_width = 2;
  if (FLAG(b)) TT.escmore = " \\";

  // The optflags parsing infrastructure should really do this for us,
  // but currently it has "switch off when this is set", so "-dR" and "-Rd"
  // behave differently
  if (FLAG(d)) toys.optflags &= ~FLAG_R;

  // Iterate through command line arguments, collecting directories and files.
  // Non-absolute paths are relative to current directory. Top of tree is
  // a dummy node to collect command line arguments into pseudo-directory.
  TT.files = dirtree_add_node(0, 0, 0);
  TT.files->dirfd = AT_FDCWD;
  for (s = *toys.optargs ? toys.optargs : noargs; *s; s++) {
    // (dialectsh: also -g, -n and -o are the long format, file-type is not -F)
    int sym = !(FLAG(l)||FLAG(o)||FLAG(n)||FLAG(g)||FLAG(d)
      ||(FLAG(F) && !TT.noexe)) || FLAG(L) || FLAG(H);

    dt = dirtree_add_node(0, *s, DIRTREE_STATLESS|DIRTREE_SYMFOLLOW*sym);
    // dialectsh: without -L and -H only a link to a directory is followed. One
    // to something else, to nothing or in a circle is listed itself; one whose
    // target cannot be reached is an error, and with -L or -H also one that
    // leads nowhere, as GNU
    if (dt && sym && !FLAG(L) && !FLAG(H) && !S_ISDIR(dt->st.st_mode)) {
      if (!(dt->again&DIRTREE_STATLESS) || errno==ELOOP) {
        free(dt);
        dt = dirtree_add_node(0, *s, DIRTREE_STATLESS);
      }
    } else if (dt && sym && S_ISLNK(dt->st.st_mode)) {
      dt->again |= DIRTREE_STATLESS;
      errno = ENOENT;
    }

    // note: double_list->prev temporarily goes in dirtree->parent
    if (dt) {
      if (dt->again&DIRTREE_STATLESS) {
        perror_msg("cannot access '%s'", *s);
        free(dt);
      } else dlist_add_nomalloc((void *)&TT.files->child, (void *)dt);
    } else toys.exitval = 1;
  }

  // Convert double_list into dirtree.
  dlist_terminate(TT.files->child);
  for (dt = TT.files->child; dt; dt = dt->next) dt->parent = TT.files;

  // Display the files we collected
  listfiles(AT_FDCWD, TT.files, 0);

  if (CFG_TOYBOX_FREE) free(TT.files);
}
