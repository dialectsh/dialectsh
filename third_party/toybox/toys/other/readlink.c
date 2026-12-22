/* readlink.c - Return string representation of a symbolic link.
 *
 * Copyright 2007 Rob Landley <rob@landley.net>

USE_READLINK(NEWTOY(readlink, "<1v(verbose)n(no-newline)f(canonicalize)e(canonicalize-existing)m(canonicalize-missing)q(quiet)z(zero)[-mef][-qv]", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_GNUOPTS))
USE_REALPATH(NEWTOY(realpath, "<1(relative-base):R(relative-to):s(no-symlinks)(strip)L(logical)P(physical)e(canonicalize-existing)m(canonicalize-missing)q(quiet)z(zero)[-Ps][-LP][-me]", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config READLINK
  bool "readlink"
  default y
  help
    usage: readlink [-efmnqz] FILE...

    With no options, show what symlink points to, return error if not symlink.

    Options for producing canonical paths (all symlinks/./.. resolved):

    -e	Canonical path to existing entry (fail if missing)
    -f	Full path (fail if directory missing)
    -m	Ignore missing entries, show where it would be
    -n	No trailing newline
    -q	Quiet (no error messages)
    -z	NUL instead of newline

config REALPATH
  bool "realpath"
  default y
  help
    usage: realpath [-LPemqsz] [--relative-base DIR] [-R DIR] FILE...

    Display the canonical absolute pathname

    -R Show ../path relative to DIR (--relative-to)
    -L Logical path (resolve .. before symlinks)
    -P Physical path (default)
    -e Canonical path to existing entry (fail if missing)
    -m Ignore missing entries, show where it would be
    -q Quiet (no error messages)
    -s Don't expand symlinks
    -z NUL instead of newline
    --relative-base  If path under DIR trim off prefix
*/

#define FOR_realpath
#define FORCE_FLAGS
#include "toys.h"

GLOBALS(
  char *R, *relative_base;
)

// test TT.relative_base -RsmLP
// Trim .. out early for -s and -L. TODO: in place in the input string.

// dialectsh: whether a trailing slash, "." or ".." follows a FILE that is there
// and no directory: GNU's "Not a directory" for realpath f/, f/. and f/..
static int notdir(char *arg)
{
  int len = strlen(arg), tail = 0, r;
  struct stat st;
  char *pre;

  for (;;) {
    while (len > 1 && arg[len-1] == '/') len--, tail = 1;
    if (len > 2 && !strncmp(arg+len-2, "/.", 2)) len -= 2;
    else if (len > 3 && !strncmp(arg+len-3, "/..", 3)) len -= 3;
    else break;
    tail = 1;
  }
  if (!tail || !len || (len == 1 && *arg == '/')) return 0;
  pre = xstrndup(arg, len);
  r = !stat(pre, &st) && !S_ISDIR(st.st_mode);
  free(pre);

  return r;
}

// dialectsh: why GNU's realpath -s and -L refuse ARG (0: they do not). Each name
// in it is looked up, through symlinks, on the path as written, .. taken off the
// text: one may be missing unless .. or . follows it (or -e is given), nothing
// can follow a file, and a symlink that loops is an error
static int nolinks(char *arg)
{
  char *cwd = *arg == '/' ? xstrdup("") : xgetcwd(), *path, *end;
  struct stat st;
  int e = 0;

  path = xmalloc(strlen(cwd)+strlen(arg)+3);
  end = stpcpy(path, cwd[0] == '/' && !cwd[1] ? "" : cwd);
  free(cwd);
  while (!e && *(arg += strspn(arg, "/"))) {
    int len = strcspn(arg, "/"), next, dots;
    char *rest = arg+len;

    if (len == 1 && *arg == '.') {
      arg = rest;
      continue;
    }
    if (len == 2 && !strncmp(arg, "..", 2)) {
      while (end>path && *--end != '/');
      *end = 0;
      arg = rest;
      continue;
    }
    end += sprintf(end, "/%.*s", len, arg);
    // what follows: slashes alone or . or .. want a directory here
    next = strspn(rest, "/");
    for (dots = 0; rest[next] == '.' && rest[next+1] == '/'; dots = !rest[next])
      next += 1+strspn(rest+next+1, "/");
    if (!strcmp(rest+next, ".") || !strcmp(rest+next, "..")
        || !strncmp(rest+next, "../", 3)) dots = 1;
    if (stat(path, &st)) {
      if (errno != ENOENT || FLAG(e) || dots) e = errno;
    } else if (next && (dots || !rest[next]) && !S_ISDIR(st.st_mode)) e = ENOTDIR;
    arg = rest;
  }
  free(path);

  return e;
}

// whether S is BASE or below it
static int under(char *s, char *base)
{
  int n = strlen(base);

  if (n == 1 && *base == '/') return 1;
  return !strncmp(s, base, n) && (!s[n] || s[n] == '/');
}

static char *resolve(char *arg)
{
  int flags = FLAG(e) ? ABS_FILE : FLAG(m) ? 0 : ABS_PATH;
  char *s, *ss = 0, *dd = 0;

  if (!*arg) {
    errno = ENOENT;
    if (!FLAG(q)) perror_msg_raw("''");
    toys.exitval = 1;
    return 0;
  }

  if (!FLAG(m) && (FLAG(s) || FLAG(L) ? (errno = nolinks(arg))
      : notdir(arg) && (errno = ENOTDIR))) {
    if (!FLAG(q)) perror_msg_raw(arg);
    toys.exitval = 1;
    return 0;
  }

  // dialectsh: -s takes the path as it is written (nolinks has checked it); an
  // unresolved path is not made relative (it crashed)
  if (FLAG(s)) flags = ABS_KEEP;
  else if (FLAG(L)) dd = xabspath(arg, ABS_KEEP);
  if (!(s = xabspath(dd ? : arg, flags)) && !FLAG(q)) perror_msg_raw(arg);
  free(dd);
  if (!s) return 0;

  // (dialectsh: GNU's --relative-base: a path below it is made relative, to
  // --relative-to when that is below it too, else to the base; with a
  // --relative-to outside it every path stays absolute)
  if (TT.relative_base) {
    if (under(s, TT.relative_base) && (!TT.R || under(TT.R, TT.relative_base)))
      ss = relative_path(TT.R ? : TT.relative_base, s, 0);
  } else if (TT.R) ss = relative_path(TT.R, s, 0);
  if (ss) {
    free(s);
    s = ss;
  }

  return s;
}

// dialectsh: with -e --relative-to and --relative-base want a directory, as GNU
static char *resolve_dir(char *arg)
{
  char *s = resolve(arg);
  struct stat st;

  if (s && FLAG(e) && !stat(s, &st) && !S_ISDIR(st.st_mode)) {
    errno = ENOTDIR;
    if (!FLAG(q)) perror_msg_raw(arg);
    toys.exitval = 1;
    free(s);
    s = 0;
  }

  return s;
}

// Uses realpath flag context: flags (1 = resolve, 2 = -n)
static void do_paths(int flags)
{
  char **arg, *s;

  // (both, when both are given, each without the other)
  {
    char *base = TT.relative_base, *to = TT.R;

    TT.relative_base = TT.R = 0;
    if (base && !(base = resolve_dir(base))) xexit();
    if (to && !(to = resolve_dir(to))) xexit();
    TT.relative_base = base;
    TT.R = to;
  }

  for (arg = toys.optargs; *arg; arg++) {
    if (!(s = (flags&1) ? resolve(*arg) : xreadlink(*arg))) {
      if (!(flags&1) && !FLAG(q)) perror_msg_raw(*arg);
      toys.exitval = 1;
    }
    else xprintf(((flags&2) && !arg[1]) ? "%s" : "%s%c", s, '\n'*!FLAG(z));
    free(s);
  }
}

void realpath_main(void)
{
  do_paths(1);
}

#define FOR_readlink
#include "generated/flags.h"

// Convert readlink flag context to realpath (feeding in -nf separately)
void readlink_main(void)
{
  int nf = (toys.optflags/FLAG_f)|!!(FLAG(m)|FLAG(e)), v = FLAG(v);

  // (dialectsh: -v kept past the mask, so it tells the reason as GNU; -n with
  // several names is ignored, as GNU says)
  if (FLAG(n) && toys.optc > 1) {
    error_msg("ignoring --no-newline with multiple arguments");
    toys.exitval = 0;
    nf &= ~2;
  }
  toys.optflags &= FLAG_f-1;
  if (!v) toys.optflags |= FLAG_q;
  do_paths(nf);
}
