/* find.c - Search directories for matching files.
 *
 * Copyright 2014 Rob Landley <rob@landley.net>
 *
 * See http://pubs.opengroup.org/onlinepubs/9699919799/utilities/find.c
 *
 * Our "unspecified" behavior for no paths is to use "."
 * Parentheses can only stack 4096 deep
 * TODO: -context

USE_FIND(NEWTOY(find, "?^HLP[-HLP]", TOYFLAG_USR|TOYFLAG_BIN))

config FIND
  bool "find"
  default y
  help
    usage: find [-HL] [DIR...] [<options>]

    Search directories for matching files.
    Default: search ".", match all, -print matches.
    The whole expression is checked before any action runs.

    -H  Follow command line symlinks         -L  Follow all symlinks
    -newer and -newerXY use a reference link's own time unless -H, -L
    or a preceding -follow selects its target. A dangling link keeps its time.

    Match filters:
    -name  PATTERN   filename with wildcards   -iname      ignore case -name
    -path  PATTERN   path name with wildcards  -ipath      ignore case -path
    -lname PATTERN   link target with wildcards -ilname    ignore case -lname
    -mount           like -xdev, and leaves the mount point out too
    -user  UNAME     belongs to user UNAME     -nouser     user ID not known
    -group GROUP     belongs to group GROUP    -nogroup    group ID not known
    -perm  [-/]MODE  permissions (-=min /=any) -prune      ignore dir contents
    -size  N[c]      512 byte blocks (c=bytes) -xdev       only this filesystem
    -links N         hardlink count            -empty      empty files and dirs
    -atime N[u]      accessed N units ago      -true       always true
    -ctime N[u]      created N units ago       -false      always false
    -mtime N[u]      modified N units ago      -executable access(X_OK) perm+ACL
    -inum  N         inode number N            -readable   access(R_OK) perm+ACL
    -context PATTERN security context          -depth      contents before dir
    -samefile FILE   hardlink to FILE          -maxdepth N at most N dirs down
    -newer    FILE   newer mtime than FILE     -mindepth N at least N dirs down
    -newerXY  FILE   X=acm time > FILE's Y=acm time (Y=t: FILE is literal time)
    -type [bcdflps]  type is (block, char, dir, file, symlink, pipe, socket)
    -xtype [bcdflps] as -type, links followed  -writable   access(W_OK) perm+ACL
    -regex RE        whole path matches RE     -iregex RE  ignore case -regex
    -regextype TYPE  emacs (default), posix-basic, posix-extended (and their aliases)

    For -type and -xtype, separate distinct letters with commas.
    Numbers N may be prefixed by - (less than) or + (greater than). Units for
    -[acm]time are d (days, default), h (hours), m (minutes), or s (seconds).

    Combine matches with:
    !, -a, -o, ( )    not, and, or, group expressions

    Actions:
    -print  Print match with newline  -print0        Print match with null
    -exec   Run command with path     -execdir       Run command in file's dir
    -ok     Ask before exec           -okdir         Ask before execdir
    -delete Remove matching file/dir  -printf FORMAT Print using format string
    -quit   Exit immediately

    Commands substitute "{}" with matched file. End with ";" to run each file.
    Later file status tests read the file again after such a command.
    For -exec and -execdir, use a single "{}" before "+" to batch files.
    -execdir and -okdir run in the containing directory with "./name", also
    for explicit paths. -quit runs pending batches before exiting.

    -printf FORMAT characters are \ escapes and:
    %b  512 byte blocks used %k 1K blocks used       %d  depth below DIR
    %f  basename            %g  textual gid          %G  numeric gid
    %h  leading directories %i  decimal inode        %l  target of symlink
    %m  octal mode          %M  ls format type/mode  %P  path to file minus DIR
    %p  path to file        %s  size in bytes        %H  the DIR it is under
    %u  username            %U  numeric uid          %Z  security context
    %n  hardlink count      %D  device number        %y  type (fdlbcps)
    %Y  type, links followed (N missing, L loop)
    %t %a %c  mod/access/change time   %Tk %Ak %Ck  the same, k: strftime
    letter, @ (seconds since 1970), + (date+time)
*/

#define FOR_find
#include "toys.h"

GLOBALS(
  char **filter;
  struct double_list *argdata;
  int topdir, startfd, xdev, depth, sawdepth, sawprune, sawdelete;
  time_t now;
  long max_bytes, nowns;
  char *start;
  int regextype;
  struct arg_list *regs;
  long maxdepth, mindepth;
  int daystart;
)

struct execdir_data {
  int namecount, dirfd;
  struct double_list *names;
};

// None of this can go in TT because you can have more than one -exec
struct exec_range {
  char *next, *prev;  // layout compatible with struct double_list

  int dir, plus, arglen, argsize, curly;
  char **argstart;
  struct execdir_data exec;
};

// dialectsh: ARG with each "{}" in it replaced by NAME
static char *curly_subst(char *arg, char *name)
{
  char *s, *out, *o;
  int n = 0;

  for (s = arg; (s = strstr(s, "{}")); s += 2) n++;
  o = out = xmalloc(strlen(arg)+n*strlen(name)+1);
  while ((s = strstr(arg, "{}"))) {
    memcpy(o, arg, s-arg);
    o += s-arg;
    o = stpcpy(o, name);
    arg = s+2;
  }
  strcpy(o, arg);

  return out;
}

// dialectsh: a diagnostic about a file, named as findutils quotes it; with a
// message, errno is not told
static void find_perror(struct dirtree *new, char *msg)
{
  int e = errno;
  char *s = dirtree_path(new, 0), *q = gnu_quote(s);

  errno = e;
  if (msg) error_msg("%s: %s", q, msg);
  else perror_msg_raw(q);
  free(q);
  free(s);
}

static char *find_errquote(char *s, int opening)
{
  (void)opening;

  return gnu_quote(s);
}

// A command can remove the file or change its size before -size 0 -delete.
// Refresh only when the walk or a later action or test needs the status.
enum find_status { FIND_CURRENT, FIND_STALE, FIND_GONE };

static enum find_status find_restat(struct dirtree *new)
{
  struct stat st;
  char *s;
  int follow = FLAG(L) || (FLAG(H) && !new->parent);

  if (!fstatat(dirtree_parentfd(new), new->name, &st,
      follow ? 0 : AT_SYMLINK_NOFOLLOW)) {
    new->st = st;

    return FIND_CURRENT;
  }
  if (follow && errno == ENOENT && !fstatat(dirtree_parentfd(new), new->name,
      &st, AT_SYMLINK_NOFOLLOW)) {
    new->st = st;

    return FIND_CURRENT;
  }
  find_perror(new, 0);

  return FIND_GONE;
}

// dialectsh: tests that read the file's status, false for a file that is gone
static int find_statest(char *s)
{
  char *t[] = {"type", "xtype", "perm", "size", "links", "inum", "uid", "gid",
    "user", "group", "samefile", "empty", "nouser", "nogroup", "atime", "ctime",
    "mtime", "amin", "cmin", "mmin", "lname", "ilname", 0};
  int i;

  if (!strncmp(s, "newer", 5)) return 1;
  for (i = 0; t[i]; i++) if (!strcmp(s, t[i])) return 1;

  return 0;
}

// A starting path has no dirtree parent. Keep its directory open until
// its last batch runs. Preserve trailing slashes on a directory operand.
static char *execdir_name(struct dirtree *new, struct execdir_data *bb)
{
  char *base = new->name, *p;

  if (new->parent) bb->dirfd = dirtree_parentfd(new);
  else {
    for (p = base; *p; p++)
      if (*p == '/' && p[1] && p[1] != '/') base = p+1;
    if (base == new->name && *base == '/') base = p;
    if (base == new->name) bb->dirfd = TT.topdir;
    else {
      if (TT.startfd == -1) {
        char *dir = xstrndup(new->name, base-new->name);

        TT.startfd = xopen(dir, O_PATH|O_DIRECTORY);
        free(dir);
      }
      bb->dirfd = TT.startfd;
    }
  }

  return *base ? xmprintf("./%s", base) : xstrdup("/");
}

// The batch keeps its containing directory even when -quit ends the walk.
static int flush_exec(struct exec_range *aa)
{
  struct execdir_data *bb = &aa->exec;
  char **newargs;
  int rc;

  if (!bb->namecount) return 0;

  dlist_terminate(bb->names);
  if (aa->dir && fchdir(bb->dirfd)) perror_exit("-execdir");

  // execdir: accumulated execs in this directory's children.
  newargs = xmalloc(sizeof(char *)*(aa->arglen+bb->namecount+1));
  // dialectsh: in the ";" form every "{}", also inside an argument such as
  // {}.bak, is the name, as findutils
  if (!aa->plus) {
    int i;

    for (i = 0; i < aa->arglen; i++)
      newargs[i] = strstr(aa->argstart[i], "{}")
        ? curly_subst(aa->argstart[i], bb->names->data) : aa->argstart[i];
    newargs[aa->arglen] = 0;
  } else if (aa->curly < 0) {
    memcpy(newargs, aa->argstart, sizeof(char *)*aa->arglen);
    newargs[aa->arglen] = 0;
  } else {
    int pos = aa->curly, rest = aa->arglen - aa->curly;
    struct double_list *dl;

    // Collate argument list
    memcpy(newargs, aa->argstart, sizeof(char *)*pos);
    for (dl = bb->names; dl; dl = dl->next) newargs[pos++] = dl->data;
    rest = aa->arglen - aa->curly - 1;
    memcpy(newargs+pos, aa->argstart+aa->curly+1, sizeof(char *)*rest);
    newargs[pos+rest] = 0;
  }

  rc = xrun(newargs);
  if (!aa->plus) {
    int i;

    for (i = 0; i < aa->arglen; i++)
      if (newargs[i] != aa->argstart[i]) free(newargs[i]);
  }
  free(newargs);

  llist_traverse(bb->names, llist_free_double);
  bb->names = 0;
  bb->namecount = 0;
  if (aa->plus) aa->plus = 1;

  if (aa->dir && fchdir(TT.topdir)) perror_exit("restore working directory");

  return rc;
}

// -regextype NAME: 0 emacs (findutils' default), 1 POSIX basic, 2 POSIX extended
static int regex_type(char *t)
{
  char *e[] = {"findutils-default", "emacs", 0}, *b[] = {"posix-basic", "ed",
    "grep", "sed", "posix-minimal-basic", 0}, *x[] = {"posix-extended", "egrep",
    "posix-egrep", "awk", "gnu-awk", "posix-awk", 0};
  int i;

  for (i = 0; e[i]; i++) if (!strcmp(t, e[i])) return 0;
  for (i = 0; b[i]; i++) if (!strcmp(t, b[i])) return 1;
  for (i = 0; x[i]; i++) if (!strcmp(t, x[i])) return 2;
  error_exit("Unknown regular expression type '%s'; valid types are "
    "'findutils-default', 'ed', 'emacs', 'gnu-awk', 'grep', 'posix-awk', 'awk', "
    "'posix-basic', 'posix-egrep', 'egrep', 'posix-extended', "
    "'posix-minimal-basic', 'sed'.", t);
}

// -regex PATTERN: compiled once, for the type set before it. Emacs syntax is
// POSIX extended with the roles of ( ) | { } and \( \) \| \{ \} swapped
static regex_t *regex_make(char *re, int icase)
{
  regex_t *r = xzalloc(sizeof(regex_t));
  char *t = re, *o;

  if (!TT.regextype) {
    t = o = xmalloc(2*strlen(re)+1);
    for (; *re; re++) {
      // (dialectsh: a bracket expression is copied as it is)
      if (*re == '[') {
        char *e = re+1;

        if (*e == '^') e++;
        if (*e == ']') e++;
        while (*e && *e != ']') e++;
        if (!*e) e--;
        memcpy(o, re, e-re+1);
        o += e-re+1;
        re = e;
      } else if (*re == '\\' && re[1] && strchr("()|{}", re[1])) *o++ = *++re;
      else if (strchr("()|{}", *re)) { *o++ = '\\'; *o++ = *re; }
      else if (*re == '\\' && re[1]) { *o++ = *re++; *o++ = *re; }
      else *o++ = *re;
    }
    *o = 0;
  }
  xregcomp(r, t, (TT.regextype != 1 ? REG_EXTENDED : 0) | (icase ? REG_ICASE : 0));
  if (!TT.regextype) free(t);
  // (dialectsh: kept for regfree at the end, find runs inside the shell)
  {
    struct arg_list *l = xmalloc(sizeof(*l));

    l->arg = (void *)r;
    l->next = TT.regs;
    TT.regs = l;
  }

  return r;
}

// Check the entire operand during the syntax pass, including the unit.
static long long find_number(char *arg, char *units)
{
  char *p = arg + (*arg == '+' || *arg == '-'), *end;
  long long n;

  if (!isdigit(*p)) error_exit("%s not [+-]N", p);
  n = xstrtol(p, &end, 10);
  if (*end && (stridx(units, tolower(*end)) < 0 || end[1]))
    error_exit("not integer: %s", p);

  return n;
}

// Return numeric value with explicit sign
static int compare_numsign(long long val, long units, char *str)
{
  char sign = 0;
  long long myval;

  if (*str == '+' || *str == '-') sign = *(str++);
  else if (!isdigit(*str)) error_exit("%s not [+-]N", str);
  myval = atolx(str);
  if (units && isdigit(str[strlen(str)-1])
      && __builtin_mul_overflow(myval, units, &myval)) myval = LLONG_MAX;

  if (sign == '+') return val > myval;
  if (sign == '-') return val < myval;
  return val == myval;
}

// dialectsh: -size N[cwbkMG] as findutils counts: the size in units (512 bytes
// without one) rounded up, for every type of file
static int compare_size(long long size, char *str)
{
  char sign = 0, *s, *units = "cwbkMG";
  long long n, unit = 512, v;

  if (*str == '+' || *str == '-') sign = *(str++);
  if (!isdigit(*str)) error_exit("%s not [+-]N", str);
  n = xstrtol(str, &s, 10);
  if (*s) {
    char *u = strchr(units, *s);

    if (!u || s[1]) error_exit("invalid -size type `%c'", *s);
    unit = (long long []){1, 2, 512, 1024, 1<<20, 1<<30}[u-units];
  }
  v = (size+unit-1)/unit;
  if (sign == '+') return v > n;
  if (sign == '-') return v < n;

  return v == n;
}

// dialectsh: the seconds from t to now; a file can have any 64-bit time, so the
// difference is cut to what fits
static long long find_age(time_t t)
{
  long long age;

  if (__builtin_sub_overflow((long long)TT.now, (long long)t, &age))
    age = t < 0 ? LLONG_MAX : LLONG_MIN;

  return age;
}

// dialectsh: -ls, a line as findutils writes it: inode, 1K blocks, ls -dils
// columns, the name with C escapes and a link's target
static void find_ls(struct dirtree *new)
{
  struct stat *st = &new->st;
  char perm[11], when[32], *name = dirtree_path(new, 0), *u, *g, *lnk = 0;
  struct passwd *pw = bufgetpwuid(st->st_uid);
  struct group *gr = bufgetgrgid(st->st_gid);
  time_t t = st->st_mtime;
  long long age = find_age(t);
  char *p;

  mode_to_string(st->st_mode, perm);
  strftime_secs(when, sizeof(when), (age > 31556952/2 || age < -3600)
    ? "%b %e  %Y" : "%b %e %H:%M", t);
  u = pw ? xstrdup(pw->pw_name) : xmprintf("%u", (unsigned)st->st_uid);
  g = gr ? xstrdup(gr->gr_name) : xmprintf("%u", (unsigned)st->st_gid);
  xprintf("%9llu %6llu %s %3lu %-8s %-8s %8llu %s ",
    (unsigned long long)st->st_ino, (unsigned long long)(st->st_blocks+1)/2,
    perm, (unsigned long)st->st_nlink, u, g,
    (unsigned long long)st->st_size, when);
  for (p = name; *p; p++) {
    if (*p == '\\') xputsn("\\\\");
    else if (*p == '\n') xputsn("\\n");
    else if (*p == '\t') xputsn("\\t");
    else if ((unsigned char)*p < 32 || *p == 127) xprintf("\\%03o", (unsigned char)*p);
    else xputc(*p);
  }
  if (S_ISLNK(st->st_mode))
    lnk = xreadlinkat(dirtree_parentfd(new), new->name);
  if (lnk) xprintf(" -> %s", lnk);
  xputc('\n');
  free(lnk);
  free(u);
  free(g);
  free(name);
}

// dialectsh: -Xmin N and -Xtime N without a unit as findutils counts: minutes
// rounded up (N-1 < age <= N, +N: age > N), days rounded down
static int compare_age(struct timespec *ts, int min, char *str)
{
  // whole seconds rounded down, and whether a fraction is left (in nanoseconds
  // a time 292 years away did not fit)
  long long age = find_age(ts->tv_sec), n;
  int more = TT.nowns != ts->tv_nsec;
  char sign = 0;

  if (*str == '+' || *str == '-') sign = *(str++);
  if (!isdigit(*str)) error_exit("%s not [+-]N", str);
  n = atolx(str);
  if (TT.nowns < ts->tv_nsec && age != LLONG_MIN) age--;
  if (min) {
    long long end;

    if (__builtin_mul_overflow(n, 60, &end)) end = LLONG_MAX;
    if (sign == '-') return age < end;
    if (sign == '+') return age > end || (age == end && more);
    return (age < end || (age == end && !more))
      && (age > end-60 || (age == end-60 && more));
  }
  age = age/86400-(age%86400 < 0);
  if (sign == '+') return age > n;
  if (sign == '-') return age < n;
  return age == n;
}

static void do_print(struct dirtree *new, char c)
{
  char *s=dirtree_path(new, 0);

  xprintf("%s%c", s, c);
  free(s);
}

// Flush -execdir + before entering or leaving a directory, while the
// walk still holds its descriptor. Ordinary -exec + spans directories.
static void flush_batches(int all)
{
  struct double_list *dl;

  if (TT.topdir == -1) return;
  for (dl = TT.argdata; dl; dl = dl->next) {
    struct exec_range *aa = (void *)dl;

    if (dl->prev == (void *)1 && (all || aa->dir) && flush_exec(aa))
      toys.exitval = 1;
  }
}

// The type letter of -printf %y and %Y, as findutils
static char find_type(mode_t m)
{
  if (S_ISREG(m)) return 'f';
  if (S_ISDIR(m)) return 'd';
  if (S_ISLNK(m)) return 'l';
  if (S_ISBLK(m)) return 'b';
  if (S_ISCHR(m)) return 'c';
  if (S_ISFIFO(m)) return 'p';
  if (S_ISSOCK(m)) return 's';
  return 'U';
}

// -printf FMT as findutils: \ escapes (\c stops), %% and the directives below,
// each with printf's flags and width. new == 0 checks FMT without output: an
// unknown or unsupported directive is refused there, before the walk.
// Times (%a %c %t, %Ak %Ck %Tk): k is a strftime letter, @ (seconds since
// 1970), + (date+time); seconds carry findutils' 10-digit fraction in %t %a %c
// and with @ + S T X
static void find_printf(struct dirtree *new, char *fmt, enum find_status *status)
{
  char *f, *ff, next[48], buf[160], tbuf[96], *str, ch, k;
  long long n;
  int len, num;

  for (f = fmt; *f; f++) {
    if (*f == '\\') {
      unsigned u;

      if (f[1] == 'c') {
        if (new) fflush(stdout);
        return;
      }
      // dialectsh: an unknown escape is told once and kept, as findutils
      if (f[1] && !strchr("abfnrtv\\01234567xuU", f[1])) {
        if (!new) {
          int keep = toys.exitval;

          error_msg("warning: unrecognized escape `\\%c'", f[1]);
          toys.exitval = keep;
        }
        else putchar('\\'), putchar(f[1]);
        f++;
        continue;
      }
      u = unescape2(&f, 0);
      if (new) {
        if (u<128) putchar(u);
        else printf("%.*s", (int)wcrtomb(buf, u, 0), buf);
      }
      f--;
      continue;
    } else if (*f != '%') {
      if (new) putchar(*f);
      continue;
    }
    if (!f[1]) error_exit("error: %% at end of format string");
    if (f[1] == '%') {
      if (new) putchar('%');
      f++;
      continue;
    }
    ff = f;
    f = next_printf(ff, 0);
    if (!f || !*f) error_exit("error: %% at end of format string");
    if ((len = f-ff)>28) error_exit("-printf: bad %.*s", len+1, ff);
    ch = *f;
    k = 0;
    if (ch == 'A' || ch == 'C' || ch == 'T') {
      k = *++f;
      if (!k || (!isalpha(k) && k != '@' && k != '+'))
        error_exit("-printf: bad %%%c%c (the time directives are %%%cK with K a strftime letter, @ or +)", ch, k ? k : ' ', ch);
    } else if (ch == 'F' || ch == 'S')
      error_exit("-printf: %%%c (%s) is not supported", ch, ch == 'F' ? "file system type" : "sparseness");
    else if (!strchr("abcdDfgGhHiklmMnpPstuUyYZ", ch)) {
      // dialectsh: an unknown directive is told once and printed as it is
      if (!new) {
        int keep = toys.exitval;

        error_msg("warning: unrecognized format directive `%%%c'", ch);
        toys.exitval = keep;
      }
      else printf("%.*s", (int)(f-ff+1), ff);
      continue;
    }
    if (!new) continue;
    if (*status == FIND_STALE && !strchr("dfhHpP", ch))
      *status = find_restat(new);

    memcpy(next, ff, len);
    str = 0;
    num = 1;
    n = 0;
    ff = 0;
    if (ch == 'i') n = new->st.st_ino;
    else if (ch == 's') n = new->st.st_size;
    else if (ch == 'b') n = new->st.st_blocks;
    else if (ch == 'k') n = (new->st.st_blocks+1)/2;
    else if (ch == 'n') n = new->st.st_nlink;
    else if (ch == 'D') n = new->st.st_dev;
    else if (ch == 'G') n = new->st.st_gid;
    else if (ch == 'U') n = new->st.st_uid;
    else if (ch == 'd') {
      struct dirtree *dt;

      for (dt = new; dt->parent; dt = dt->parent) n++;
    } else if (ch == 'm') num = 2, n = new->st.st_mode&~S_IFMT;
    else {
      num = 0;
      if (ch == 'f' || ch == 'h') {
        // %f is the path's final part with any trailing slashes kept ("src/"
        // for the operand src/); %h is what comes before that part, less the
        // one slash between them ("." when nothing does, "" for "/")
        char *base, *e;

        str = ff = dirtree_path(new, 0);
        for (base = e = ff; *e; e++)
          if (*e == '/' && e[1] && e[1] != '/') base = e+1;
        if (ch == 'f') str = base;
        else if (base == ff) str = (*ff == '/') ? "" : ".";
        else base[-1] = 0;
      } else if (ch == 'g') str = getgroupname(new->st.st_gid);
      else if (ch == 'u') str = getusername(new->st.st_uid);
      else if (ch == 'H') {
        struct dirtree *dt;

        for (dt = new; dt->parent; dt = dt->parent);
        str = dt->name;
      } else if (ch == 'l') {
        str = ff = S_ISLNK(new->st.st_mode)
          ? xreadlinkat(dirtree_parentfd(new), new->name) : 0;
        if (!str) str = "";
      } else if (ch == 'M') {
        mode_to_string(new->st.st_mode, buf);
        str = buf;
      } else if (ch == 'P') {
        char c = *TT.start;

        *TT.start = 0;
        str = ff = dirtree_path(new, 0);
        *TT.start = c;
      } else if (ch == 'p') str = ff = dirtree_path(new, 0);
      else if (ch == 'y' || ch == 'Y') {
        mode_t m = new->st.st_mode;

        buf[1] = 0;
        if (ch == 'Y' && S_ISLNK(m)) {
          struct stat st;

          if (!fstatat(dirtree_parentfd(new), new->name, &st, 0))
            *buf = find_type(st.st_mode);
          else *buf = errno == ELOOP ? 'L' : errno == ENOENT ? 'N' : '?';
        } else *buf = find_type(m);
        str = buf;
      } else if (ch == 'Z') {
        char *path = dirtree_path(new, 0);

        str = (lsm_get_context(path, &ff) != -1) ? ff : "?";
        free(path);
      } else {
        // the times: %a %c %t (ctime's form), %Ak %Ck %Tk
        struct timespec *ts = (ch == 'a' || ch == 'A') ? &new->st.st_atim
          : (ch == 'c' || ch == 'C') ? &new->st.st_ctim : &new->st.st_mtim;
        struct tm tm;
        char frac[16];

        sprintf(frac, ".%09ld0", (long)ts->tv_nsec);
        // a time whose year does not fit: every directive is the number of
        // seconds, with the fraction where a date has one
        if (!localtime_r(&ts->tv_sec, &tm))
          sprintf(buf, "%lld%s", (long long)ts->tv_sec,
            (!k || strchr("@+STX", k)) ? frac : "");
        else if (!k) {
          // (dialectsh: its own length; len is the format prefix's, used below)
          int tl = strftime(tbuf, 40, "%a %b %e %H:%M:%S", &tm);

          strftime(tbuf+tl, 40, " %Y", &tm);
          sprintf(buf, "%.*s%s%s", tl, tbuf, frac, tbuf+tl);
        } else if (k == '@') sprintf(buf, "%lld%s", (long long)ts->tv_sec, frac);
        else if (k == '+') {
          strftime(tbuf, sizeof(tbuf), "%Y-%m-%d+%H:%M:%S", &tm);
          sprintf(buf, "%s%s", tbuf, frac);
        } else {
          char tf[3] = {'%', k, 0};

          if (!strftime(tbuf, sizeof(tbuf), tf, &tm)) *tbuf = 0;
          sprintf(buf, "%s%s", tbuf, strchr("STX", k) ? frac : "");
        }
        str = buf;
      }
    }
    strcpy(next+len, num == 1 ? "lld" : num == 2 ? "llo" : "s");
    if (num) printf(next, n);
    else printf(next, str ? str : "");
    free(ff);
  }
}

// Call this with 0 for first pass argument parsing and syntax checking (which
// populates argdata). Later commands traverse argdata (in order) when they
// need "do once" results.
static int do_find(struct dirtree *new)
{
  int pcount = 0, print = 0, not = 0, active = !!new, test = active, recurse,
    lvl = 0, atmax, need = 1;
  enum find_status status = FIND_CURRENT;
  struct double_list *argdata = TT.argdata;
  char *s, **ss, *arg;

  // (dialectsh: -depth also comes to a directory that cannot be read, as GNU)
  recurse = DIRTREE_STATLESS|DIRTREE_COMEAGAIN|DIRTREE_FAILAGAIN
    |DIRTREE_SYMFOLLOW*FLAG(L);

  // skip . and .. below topdir, handle -xdev and -depth
  if (new) {
    // Handle stat failures first.
    if (new->again&DIRTREE_STATLESS) {
      // (dialectsh: no word about "." and ".." of a directory without search
      // permission)
      if (new->parent && !dirtree_notdotdot(new)) return 0;
      if (!new->parent || errno != ENOENT) {
        find_perror(new, 0);
      }
      return 0;
    }
    if (new->parent) {
      if (!dirtree_notdotdot(new)) return 0;
      if (TT.xdev && new->st.st_dev != new->parent->st.st_dev) {
        // dialectsh: -mount leaves out the mount point too (findutils 4.10)
        if (TT.xdev == 2) return 0;
        recurse = 0;
      }
    } else TT.start = new->name;

    // dialectsh: -maxdepth and -mindepth hold for the whole walk wherever they
    // stand, as findutils: nothing below the maximum is visited (an action
    // before them in the expression, such as -delete, never reached deeper
    // files either), nothing above the minimum is tested
    {
      struct dirtree *n;

      for (n = new->parent; n; n = n->parent) lvl++;
    }
    atmax = TT.maxdepth >= 0 && lvl >= TT.maxdepth;

    if (S_ISDIR(new->st.st_mode)) {
      // Descending into new directory
      if (!(new->again&DIRTREE_COMEAGAIN)) {
        struct dirtree *n;

        for (n = new->parent; n; n = n->parent) {
          if (same_file(&n->st, &new->st)) {
            find_perror(new, "loop detected");

            return 0;
          }
        }

        // (nor does -depth come back to a mount point it does not enter)
        if (atmax || !recurse) recurse = 0;
        else if (TT.depth || lvl < TT.mindepth) {
          flush_batches(0);

          return recurse;
        }
      // Done with directory (COMEAGAIN call)
      } else {
        flush_batches(0);
        recurse = 0;
        if (!TT.depth || lvl < TT.mindepth) return 0;
      }
    }
    if (lvl < TT.mindepth) return 0;
  }

  // pcount: parentheses stack depth (using toybuf bytes, 4096 max depth)
  // test: result of most recent test
  // active: if 0 don't perform tests
  // not: a pending ! applies to this test (only set if performing tests)
  // print: saw one of print/ok/exec, no need for default -print

  if (TT.filter) for (ss = TT.filter; (s = *ss); ss++) {
    int check = active && test;

    // if (!new) perform one-time setup, if (check) perform test

    // Check operators independently of evaluation and short-circuiting.
    if (!new) {
      int binary = !strcmp(s, "-a") || !strcmp(s, "-and")
                || !strcmp(s, "-o") || !strcmp(s, "-or");

      if (need && (binary || !strcmp(s, ")"))) goto error;
      need = binary || !strcmp(s, "(") || !strcmp(s, "!") || !strcmp(s, "-not");
    }

    // handle ! ( ) using toybuf as a stack
    if (*s != '-') {
      if (!*s || s[1]) goto error;

      if (*s == '!') {
        // Don't invert if we're not making a decision
        if (check) not = !not;

      // Save old "not" and "active" on toybuf stack.
      // Deactivate this parenthetical if !test
      // Note: test value should never change while !active
      } else if (*s == '(') {
        if (pcount == sizeof(toybuf)) goto error;
        toybuf[pcount++] = not+(active<<1);
        if (!check) active = 0;
        not = 0;

      // Pop status, apply deferred not to test
      } else if (*s == ')') {
        if (--pcount < 0) error_exit("you have too many ')'");
        // Pop active state, apply deferred not (which was only set if checking)
        active = (toybuf[pcount]>>1)&1;
        if (active && (toybuf[pcount]&1)) test = !test;
        not = 0;
      } else goto error;

      continue;
    } else s++;

    if (check && status != FIND_CURRENT) {
      int statest = find_statest(s);

      if (status == FIND_STALE && (statest || !strcmp(s, "delete")
          || !strcmp(s, "prune")))
        status = find_restat(new);
      if (status == FIND_GONE && statest) check = test = 0;
    }

    // dialectsh: -anewer and -cnewer are -neweram and -newercm (findutils)
    if (!strcmp(s, "anewer")) s = "neweram";
    else if (!strcmp(s, "cnewer")) s = "newercm";

    if (!strcmp(s, "xdev")) {
      if (!TT.xdev) TT.xdev = 1;
    } else if (!strcmp(s, "mount")) TT.xdev = 2;
    // dialectsh: -daystart measures -Xtime and -Xmin from the end of today
    // (local time), as findutils
    else if (!strcmp(s, "daystart")) {
      if (!new && !TT.daystart) {
        struct tm *tm = xlocaltime(&TT.now);

        TT.now += 86400-(tm->tm_hour*3600+tm->tm_min*60+tm->tm_sec);
        TT.nowns = 0;
        TT.daystart = 1;
      }
    } else if (!strcmp(s, "ls")) {
      print++;
      if (check) find_ls(new);
    }
    // (dialectsh: -follow, the older spelling of -L, still in scripts)
    else if (!strcmp(s, "follow")) {
      if (!new) toys.optflags = (toys.optflags&~(FLAG_H|FLAG_P))|FLAG_L;
    } else if (!strcmp(s, "delete")) {
      // Delete forces depth first
      TT.depth = 1;
      if (!new) TT.sawdelete = 1;
      // an action, as in findutils: no default -print
      print++;
      // dialectsh: a failed removal is told, status 1, as findutils
      // (dialectsh: the starting point "." is never removed, as findutils)
      if (new && check && !new->parent && !strcmp(new->name, "."));
      else if (new && check) {
        test = !unlinkat(dirtree_parentfd(new), new->name,
          S_ISDIR(new->st.st_mode) ? AT_REMOVEDIR : 0);
        if (!test && !(status == FIND_GONE && errno == ENOENT)) {
          char *p = dirtree_path(new, 0), *q = gnu_quote(p);

          perror_msg("cannot delete %s", q);
          free(q);
          free(p);
        }
      }
    } else if (!strcmp(s, "depth") || !strcmp(s, "d")) TT.depth = TT.sawdepth = 1;
    else if (!strcmp(s, "o") || !strcmp(s, "or")) {
      if (active) {
        if (!test) test = 1;
        else active = 0;     // decision has been made until next ")"
      }
    } else if (!strcmp(s, "not")) {
      if (check) not = !not;
      continue;
    } else if (!strcmp(s, "true")) {
      if (check) test = 1;
    } else if (!strcmp(s, "false")) {
      if (check) test = 0;

    // Mostly ignore NOP argument
    } else if (!strcmp(s, "a") || !strcmp(s, "and") || !strcmp(s, "noleaf")) {

    } else if (!strcmp(s, "print") || !strcmp("print0", s)) {
      print++;
      if (check) do_print(new, s[5] ? 0 : '\n');

    } else if (!strcmp(s, "empty")) {
      if (check) {
        // Alas neither st_size nor st_blocks reliably show an empty directory
        if (S_ISDIR(new->st.st_mode)) {
          int fd = openat(dirtree_parentfd(new), new->name, O_RDONLY);
          DIR *dfd = fdopendir(fd);
          struct dirent *de = (void *)1;
          if (dfd) {
            while ((de = readdir(dfd)) && isdotdot(de->d_name));
            closedir(dfd);
          }
          if (de) test = 0;
        } else if (S_ISREG(new->st.st_mode)) {
          if (new->st.st_size) test = 0;
        } else test = 0;
      }
    } else if (!strcmp(s, "nouser")) {
      if (check && bufgetpwuid(new->st.st_uid)) test = 0;
    } else if (!strcmp(s, "nogroup")) {
      if (check && bufgetgrgid(new->st.st_gid)) test = 0;
    } else if (!strcmp(s, "prune")) {
      if (!new) TT.sawprune = 1;
      if (check && S_ISDIR(new->st.st_mode) && !TT.depth) recurse = 0;
    } else if (!strcmp(s, "executable") || !strcmp(s, "readable")
            || !strcmp(s, "writable")) {
      // (dialectsh: -writable too, findutils)
      if (check && faccessat(dirtree_parentfd(new), new->name,
          *s=='r' ? R_OK : *s=='w' ? W_OK : X_OK, 0)) test = 0;
    } else if (!strcmp(s, "quit")) {
      if (check) {
        flush_batches(1);
        xexit();
      }

    // Remaining filters take an argument
    } else {
      arg = *++ss;
      if (!strcmp(s, "name") || !strcmp(s, "iname")
        || !strcmp(s, "wholename") || !strcmp(s, "iwholename")
        || !strcmp(s, "path") || !strcmp(s, "ipath")
        || !strcmp(s, "lname") || !strcmp(s, "ilname"))
      {
        int i = (*s == 'i'), is_path = (s[i] != 'n');
        char *path = 0, *name = new ? new->name : arg;

        // Handle path expansion and case flattening
        if (new && s[i] == 'l')
          name = path = check && S_ISLNK(new->st.st_mode)
            ? xreadlinkat(dirtree_parentfd(new), new->name) : 0;
        else if (new && is_path) name = path = dirtree_path(new, 0);
        if (i) {
          if ((check || !new) && name) name = strlower(name);
          if (!new) dlist_add(&TT.argdata, name);
          else arg = ((struct double_list *)llist_pop(&argdata))->data;
        }

        if (check) {
          test = name && !fnmatch(arg, is_path ? name : basename(name),
            FNM_PATHNAME*(!is_path));
          if (i) free(name);
        }
        free(path);
      } else if (!strcmp(s, "regextype")) {
        if (!new && arg) TT.regextype = regex_type(arg);
      } else if (!strcmp(s, "regex") || !strcmp(s, "iregex")) {
        regex_t *r;

        // the whole path must match, as findutils
        if (!new) {
          if (arg) dlist_add(&TT.argdata, (void *)regex_make(arg, *s == 'i'));
        } else {
          r = (void *)((struct double_list *)llist_pop(&argdata))->data;
          if (check) {
            char *path = dirtree_path(new, 0);
            regmatch_t m;

            test = !regexec(r, path, 1, &m, 0) && !m.rm_so
              && m.rm_eo == (regoff_t)strlen(path);
            free(path);
          }
        }
      } else if (!CFG_TOYBOX_LSM_NONE && !strcmp(s, "context")) {
        if (check) {
          char *path = dirtree_path(new, 0), *context;

          if (lsm_get_context(path, &context) != -1) {
            test = !fnmatch(arg, context, 0);
            free(context);
          } else test = 0;
          free(path);
        }
      } else if (!strcmp(s, "perm")) {
        if (!arg) goto error;
        int match_min = *arg == '-', match_any = *arg == '/';
        char *mode = arg+(match_min || match_any);

        if (!new) {
          // dialectsh: findutils' wording for a bad mode
          if ((isdigit(*mode) && (xstrtol(mode, 0, 8) > 07777
              || strspn(mode, "01234567") != strlen(mode)))
              || (!isdigit(*mode) && !*mode))
            error_exit("invalid mode '%s'", mode);
          dlist_add(&TT.argdata, (void *)(long)string_to_mode(mode, 0));
        } else {
          mode_t m1 = (long)((struct double_list *)llist_pop(&argdata))->data,
                 m2 = new->st.st_mode & 07777;

          if (match_min || match_any) m2 &= m1;
          if (check) test = match_any ? !m1 || m2 : m1 == m2;
        }
      } else if (!strcmp(s, "type") || !strcmp(s, "xtype")) {
        if (!new && arg) {
          char *p = arg;

          if (!*p) error_exit("-%s needs a type letter", s);
          for (;;) {
            if (stridx("bcdlpfs", *p) < 0)
              error_exit("Unknown argument to -%s: %c", s, *p);
            if (strchr(p+1, *p) || (p[1] && (p[1] != ',' || !p[2])))
              error_exit("bad -%s '%s' (use distinct letters separated by commas)", s, arg);
            if (!p[1]) break;
            p += 2;
          }
        }
        if (check) {
          mode_t mode = new->st.st_mode;
          struct stat st;

          // dialectsh: -xtype (findutils) is the type the other way about:
          // a link's target, or the link itself under -L; a dangling link
          // stays l
          if (*s == 'x' && !fstatat(dirtree_parentfd(new), new->name, &st,
              S_ISLNK(mode) ? 0 : AT_SYMLINK_NOFOLLOW)) mode = st.st_mode;
          test = !!strchr(arg, find_type(mode));
        }
      } else if (*s && strchr("acm", *s)
        && (!strcmp(s+1, "time") || !strcmp(s+1, "min")))
      {
        if (!new && arg && !isdigit(arg[*arg == '+' || *arg == '-']))
          error_exit("invalid argument `%s' to `-%s'", arg, s);
        // (dialectsh: compare_age and compare_numsign take any number)
        if (!new && arg) find_number(arg, "dhms");
        if (check) {
          // (dialectsh: it was an array of int, too short after 2038)
          time_t thyme = (time_t []){new->st.st_atime, new->st.st_ctime,
                                  new->st.st_mtime}[stridx("acm", *s)];
          int len = strlen(arg), uu, units = (s[1]=='m') ? 60 : 86400;

          if (len && -1!=(uu = stridx("dhms",tolower(arg[len-1])))) {
            arg = xstrdup(arg);
            arg[--len] = 0;
            units = (int []){86400, 3600, 60, 1}[uu];
            test = compare_numsign(find_age(thyme), units, arg);
          } else {
            struct timespec tt = (struct timespec []){new->st.st_atim,
              new->st.st_ctim, new->st.st_mtim}[stridx("acm", *s)];

            test = compare_age(&tt, s[1]=='m', arg);
          }
          if (*ss != arg) free(arg);
        }
      } else if (!strcmp(s, "uid") || !strcmp(s, "gid")) {
        if (!new && arg) find_number(arg, "");
        if (check) test = compare_numsign(*s == 'u' ? new->st.st_uid : new->st.st_gid, 0, arg);
      } else if (!strcmp(s, "size")) {
        if (!new && arg) compare_size(0, arg);
        if (check) test = compare_size(new->st.st_size, arg);
      } else if (!strcmp(s, "links")) {
        if (!new && arg) find_number(arg, "");
        if (check) test = compare_numsign(new->st.st_nlink, 0, arg);
      } else if (!strcmp(s, "inum")) {
        if (!new && arg) find_number(arg, "");
        if (check) test = compare_numsign(new->st.st_ino, 0, arg);
      } else if (!strcmp(s, "mindepth") || !strcmp(s, "maxdepth")) {
        // (dialectsh: global, see the start of the walk above; here true)
        if (!new && arg) {
          if (!isdigit(*arg))
            error_exit("Expected a positive decimal integer argument to -%s, but got '%s'", s, arg);
          *(s[1] == 'i' ? &TT.mindepth : &TT.maxdepth) = find_number(arg, "");
        }
        if (check) test = 1;
      } else if (!strcmp(s, "user") || !strcmp(s, "group")
              || !strncmp(s, "newer", 5) || !strcmp(s, "samefile"))
      {
        int macoff[] = {offsetof(struct stat, st_mtim),
          offsetof(struct stat, st_atim), offsetof(struct stat, st_ctim)};
        struct {
          void *next, *prev;
          union {
            uid_t uid;
            gid_t gid;
            struct timespec tm;
            struct dev_ino di;
          };
        } *udl;
        struct stat st;

        if (!new) {
          if (arg) {
            udl = xmalloc(sizeof(*udl));
            dlist_add_nomalloc(&TT.argdata, (void *)udl);

            if (strchr("sn", *s)) {
              if (*s=='n' && s[5] && (strlen(s) != 7 || !strchr("mac", s[5]) || !strchr("tmac", s[6])))
                goto error;
              if (*s=='s' || !s[5] || s[6]!='t') {
                // A dangling timestamp reference keeps the link's own time.
                if (!FLAG(L) && !FLAG(H)) {
                  if (lstat(arg, &st))
                    perror_exit("%s", gnu_quote(arg));
                } else if (stat(arg, &st) && (*s=='s' ||
                    (errno != ENOENT && errno != ENOTDIR) || lstat(arg, &st)))
                  perror_exit("%s", gnu_quote(arg));
                if (*s=='s') udl->di.dev = st.st_dev, udl->di.ino = st.st_ino;
                else udl->tm = *(struct timespec *)(((char *)&st)
                               + macoff[!s[5] ? 0 : stridx("ac", s[6])+1]);
              } else if (s[6] == 't') {
                unsigned nano;

                // dialectsh: a relative date ("1 day ago") counts from now,
                // not from 1970
                udl->tm.tv_sec = TT.now;

                xparsedate(arg, &(udl->tm.tv_sec), &nano, 1);
                udl->tm.tv_nsec = nano;
              }
            } else if (!*arg) goto error;
            else {
              // dialectsh: findutils' wording for a user or group not known
              int num = strspn(arg, "0123456789") == strlen(arg);

              if (*s == 'u' && !num && !getpwnam(arg))
                error_exit("invalid user name or UID argument to -user: '%s'", arg);
              if (*s == 'g' && !num && !getgrnam(arg))
                error_exit("invalid group name or GID argument to -group: '%s'", arg);
              if (*s == 'u') udl->uid = xgetuid(arg);
              else udl->gid = xgetgid(arg);
            }
          }
        } else {
          udl = (void *)llist_pop(&argdata);
          if (check) {
            if (*s == 'u') test = new->st.st_uid == udl->uid;
            else if (*s == 'g') test = new->st.st_gid == udl->gid;
            else if (*s == 's') test = same_dev_ino(&new->st, &udl->di);
            else {
              struct timespec *tm = (void *)(((char *)&new->st)
                + macoff[!s[5] ? 0 : stridx("ac", s[5])+1]);

              test = (tm->tv_sec == udl->tm.tv_sec)
                ? tm->tv_nsec > udl->tm.tv_nsec
                : tm->tv_sec > udl->tm.tv_sec;
            }
          }
        }
      } else if (!strcmp(s, "exec") || !strcmp("ok", s)
              || !strcmp(s, "execdir") || !strcmp(s, "okdir"))
      {
        struct exec_range *aa;

        print++;

        // Initial argument parsing pass
        if (!new) {
          int len, substitutions = 0;

          // catch "-exec" with no args and "-exec \;"
          if (!arg || !strcmp(arg, ";")) error_exit("missing argument to `-%s'", s);

          dlist_add_nomalloc(&TT.argdata, (void *)(aa = xzalloc(sizeof(*aa))));
          aa->dir = !!strchr(s, 'd');
          if (aa->dir && strstr(arg, "{}"))
            error_exit("-%s cannot substitute {} in the command name", s);
          aa->argstart = ss;
          aa->curly = -1;

          // Record command line arguments to -exec
          for (len = 0; ss[len]; len++) {
            if (!strcmp(ss[len], ";")) break;
            if (strstr(ss[len], "{}")) substitutions++;
            if (!strcmp(ss[len], "{}")) {
              aa->curly = len;
              if (*s == 'e' && ss[len+1] && !strcmp(ss[len+1], "+")) {
                if (substitutions != 1) error_exit("-%s ... + needs a single {}", s);
                aa->plus++;
                len++;
                break;
              }
            } else aa->argsize += sizeof(char *) + strlen(ss[len]) + 1;
          }
          if (!ss[len]) error_exit("missing argument to `-%s'", s);
          ss += len;
          aa->arglen = len;
          if (TT.topdir == -1) TT.topdir = xopenro(".");

        // collect names and execute commands
        } else {
          char *name;
          struct execdir_data *bb;

          // Grab command line exec argument list
          aa = (void *)llist_pop(&argdata);
          ss += aa->arglen;

          if (!check) goto cont;
          bb = &aa->exec;

          // name is always a new malloc, so we can always free it.
          // (-execdir: "./name", as findutils: a name that starts with "-" is
          // no option of the command)
          name = aa->dir ? execdir_name(new, bb) : dirtree_path(new, 0);

          if (*s == 'o') {
            fprintf(stderr, "[%s] %s", arg, name);
            if (!(test = yesno(0))) {
              free(name);
              goto cont;
            }
          }

          // Add next name to list (global list without -dir, local with)
          dlist_add(&bb->names, name);
          bb->namecount++;

          // -exec + collates and saves result in exitval
          if (aa->plus) {
            // Mark this pending action for flush_batches().
            // This is never a valid pointer value for prev to have otherwise
            // Done here vs argument parsing pass so it's after dlist_terminate
            aa->prev = (void *)1;

            // Flush if the child's environment space gets too large.
            // Linux caps individual arguments/variables at 131072 bytes,
            // so this counter can't wrap.
            if ((aa->plus += sizeof(char *)+strlen(name)+1) > TT.max_bytes) {
              if (flush_exec(aa)) toys.exitval = 1;
            }
          } else {
            test = !flush_exec(aa);
            status = FIND_STALE;
          }
        }

        // Argument consumed, skip the check.
        goto cont;
      } else if (!strcmp(s, "printf")) {
        print++;
        // checked once before the walk (arg is there in the first pass), so a
        // bad directive fails before any output; then each file's line
        if (!new && arg) find_printf(0, arg, 0);
        if (check) find_printf(new, arg, &status);
      } else goto error;

      // Unknown predicates have already been diagnosed above.
      if (!arg) error_exit("missing argument to `%s'", s-1);
    }
cont:
    // Apply pending "!" to result
    if (active && not) test = !test;
    not = 0;
  }

  if (new) {
    // If there was no action, print
    if (!print && test) do_print(new, '\n');

    // The next call will visit entries in a different directory.
    if (S_ISDIR(new->st.st_mode) && recurse) {
      if (status == FIND_STALE) status = find_restat(new);
      if (status == FIND_GONE) return 0;
      flush_batches(0);
    }

  } else {
    if (pcount) error_exit("missing ')'");
    if (need && *TT.filter) error_exit("expected an expression after '%s'", ss[-1]);
    dlist_terminate(TT.argdata);
  }

  return recurse;

error:
  if (!*ss) --ss;
  error_exit("bad arg '%s' (an unknown test or action, or one missing its value)", *ss);
}

void find_main(void)
{
  int i, len;
  char **ss = (char *[]){"."};

  TT.topdir = TT.maxdepth = -1;
  toys.errquote = find_errquote;
  TT.max_bytes = sysconf(_SC_ARG_MAX) - environ_bytes();

  // Distinguish paths from filters
  for (len = 0; toys.optargs[len]; len++)
    if (*toys.optargs[len] && strchr("-!(", *toys.optargs[len])) break;
  TT.filter = toys.optargs+len;

  // use "." if no paths
  if (len) ss = toys.optargs;
  else len = 1;

  // first pass argument parsing, verify args match up, handle "evaluate once"
  {
    struct timespec ts;

    clock_gettime(CLOCK_REALTIME, &ts);
    TT.now = ts.tv_sec;
    TT.nowns = ts.tv_nsec;
  }
  do_find(0);

  // As findutils: -delete turns on -depth, under which -prune does not stop the
  // descent, so -prune with -delete would delete inside the pruned tree. Refuse
  // before touching anything unless -depth was asked for explicitly.
  if (TT.sawdelete && TT.sawprune && !TT.sawdepth)
    error_exit("-prune has no effect with -delete, which implies -depth; add -depth to run it anyway");

  // Loop through paths
  for (i = 0; i < len; i++) {
    TT.startfd = -1;
    dirtree_flagread(ss[i],
      DIRTREE_STATLESS|(DIRTREE_SYMFOLLOW*!!(toys.optflags&(FLAG_H|FLAG_L))),
      do_find);
    flush_batches(0);
    if (TT.startfd != -1) close(TT.startfd);
  }

  flush_batches(1);

  // dialectsh: the compiled -regex patterns hold libc memory the tracked heap
  // does not see
  while (TT.regs) {
    struct arg_list *l = TT.regs;

    regfree((void *)l->arg);
    TT.regs = l->next;
    free(l);
  }

  if (CFG_TOYBOX_FREE) {
    close(TT.topdir);
    llist_traverse(TT.argdata, free);
  }
}
