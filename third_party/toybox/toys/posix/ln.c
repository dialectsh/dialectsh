/* ln.c - Create filesystem links
 *
 * Copyright 2012 Andre Renaud <andre@bluewatersys.com>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/ln.html

USE_LN(NEWTOY(ln, "<1\243(backup):;L(logical)P(physical)bS(suffix):r(relative)t(target-directory):T(no-target-directory)v(verbose)n(no-dereference)f(force)s(symbolic)", TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config LN
  bool "ln"
  default y
  help
    usage: ln [-fnrsTv] [-t DIR] [FROM...] TO

    Create a link between FROM and TO.
    One/two/many arguments work like "mv" or "cp".

    -f	Replace an existing entry unless it is the source file
    -n	Symlink at TO treated as file
    -r	Create relative symlink from -> to
    -s	Create a symbolic link
    -t	Create links in DIR
    -T	TO always treated as file, max 2 arguments
    -v	Verbose
*/

#define FOR_ln
#include "toys.h"

GLOBALS(
  char *t, *S, *backup;
)

// dialectsh: GNU's --backup[=CONTROL], -b and -S: 0 none, 1 simple, 2
// numbered, 3 existing (CONTROL, else VERSION_CONTROL, else existing)
static int ln_backuptype(void)
{
  char *types[] = {"none", "off", "simple", "never", "numbered", "t",
    "existing", "nil"}, *arg = FLAG(X23) ? TT.backup : 0;
  int i;

  if (!FLAG(X23) && !FLAG(b) && !FLAG(S)) return 0;
  if (!arg) arg = getenv("VERSION_CONTROL");
  if (!arg || !*arg) arg = "existing";
  for (i = 0; i < ARRAY_LEN(types); i++) if (!strcmp(arg, types[i])) break;
  if (i == ARRAY_LEN(types)) {
    fprintf(stderr, "ln: invalid argument '%s' for 'backup type'\nValid arguments"
      " are:\n  - 'none', 'off'\n  - 'simple', 'never'\n  - 'existing', 'nil'\n"
      "  - 'numbered', 't'\nTry 'ln --help' for more information.\n", arg);
    toys.exitval = 1;
    xexit();
  }

  return i/2;
}

// the backup name of NAME: NAME.~N~ one past the highest there (numbered, or
// existing when one is there), else NAME and the suffix (-S, a valid
// SIMPLE_BACKUP_SUFFIX, else ~)
static char *ln_backupname(char *name, int type)
{
  char *base = getbasename(name), *dir = base == name ? xstrdup(".")
    : xstrndup(name, base-name), *suf = TT.S;
  long n, max = 0;
  int len = strlen(base);
  DIR *dp;
  struct dirent *de;

  if (type > 1 && (dp = opendir(dir))) {
    while ((de = readdir(dp))) {
      char *end;

      if (strncmp(de->d_name, base, len) || strncmp(de->d_name+len, ".~", 2))
        continue;
      n = strtol(de->d_name+len+2, &end, 10);
      if (n > max && end[0] == '~' && !end[1]) max = n;
    }
    closedir(dp);
  }
  free(dir);
  if (type == 2 || (type == 3 && max)) return xmprintf("%s.~%ld~", name, max+1);
  if (!suf || !*suf || strchr(suf, '/')) suf = getenv("SIMPLE_BACKUP_SUFFIX");
  if (!suf || !*suf || strchr(suf, '/')) suf = "~";

  return xmprintf("%s%s", name, suf);
}

void ln_main(void)
{
  char *dest = TT.t ? TT.t : toys.optargs[--toys.optc], *new;
  struct stat buf;
  int i, rc, btype = ln_backuptype(), made = 0;
  char **created = xzalloc((toys.optc+1)*sizeof(char *));

  if (FLAG(T) && toys.optc>1) help_exit("Max 2 arguments");

  // With one argument, create link in current directory.
  if (!toys.optc) {
    toys.optc++;
    dest = ".";
  }

  // Is destination a directory?
  // dialectsh: both calls spelled out, so tbshim.h's stat and lstat apply
  if (!((FLAG(n)||FLAG(T)) ? lstat(dest, &buf) : stat(dest, &buf))) {
    if ((i = S_ISDIR(buf.st_mode)) ? FLAG(T) : (toys.optc>1 || TT.t)) {
      if (i) error_exit("'%s': cannot overwrite directory", dest);
      // (dialectsh: GNU's two wordings, for -t and for several operands)
      if (TT.t) error_exit("target '%s' is not a directory", dest);
      errno = ENOTDIR;
      perror_exit("target '%s'", dest);
    }
  } else {
    // (dialectsh: -t, or several operands, name a directory that must be
    // there, as GNU: ln a b missing made a link named missing)
    if (TT.t) perror_exit("failed to access '%s'", dest);
    if (toys.optc > 1) perror_exit("target '%s'", dest);
    buf.st_mode = 0;
  }
  // (dialectsh: as GNU, -r makes only symbolic links)
  if (FLAG(r) && !FLAG(s)) error_exit("cannot do --relative without --symbolic");

  for (i=0; i<toys.optc; i++) {
    char *oldnew = 0, *try = toys.optargs[i], *ss, *bak = 0;
    struct stat bst;
    int k;

    if (S_ISDIR(buf.st_mode))
      new = xmprintf("%s%s%s", dest, *dest && dest[strlen(dest)-1] == '/' ? "" : "/",
        basename(try));
    else new = dest;

    if (FLAG(r)) {
      ss = xstrdup(new);
      try = relative_path(dirname(ss), try, 1);
      free(ss);
      if (!try) {
        if (new != dest) free(new);
        continue;
      }
      toys.optflags |= FLAG_s;
    }

    // dialectsh: a name this ln made is not replaced by a later operand
    // (ln -f a/x b/x dir), as GNU; with -b alone it is moved aside instead
    for (k = 0; FLAG(f) && k < made; k++) if (!strcmp(created[k], new)) break;
    if (FLAG(f) && k < made) {
      error_msg("will not overwrite just-created '%s' with '%s'", new, try);
      if (try != toys.optargs[i]) free(try);
      if (new != dest) free(new);
      continue;
    }

    // Force needs to unlink the existing target (if any). Do that by creating
    // a temp version and renaming it over the old one, so we can retain the
    // old file in cases we can't replace it (such as hardlink between mounts).
    // dialectsh: -f onto the file the link leads to (ln -sf a a, ln -f a a)
    // would replace it by a link to itself: refused, as coreutils; a second
    // hard link that is already there is left as it is (no stray temp link)
    if (FLAG(f)) {
      struct stat sst, dst;
      char *src = try, *tmp = 0, *e1, *e2;
      int same = 0;

      if (FLAG(s) && *try != '/') {
        ss = xstrdup(new);
        src = tmp = xmprintf("%s/%s", dirname(ss), try);
        free(ss);
      }
      // Check the source operand as well as the proposed link relative to
      // its parent. In "ln -sf dir/file dir/" only the former names file.
      // (a symbolic link is refused only onto the very name it points to,
      // its target as given: GNU's same name, not a second hard link)
      if (FLAG(s) && !lstat(new, &dst)) {
        e1 = xabspath(toys.optargs[i], ABS_PATH|ABS_LAST);
        e2 = xabspath(new, ABS_PATH|ABS_LAST);
        same = e1 && e2 && !strcmp(e1, e2);
        free(e1);
        free(e2);
      } else if (!FLAG(s) && !lstat(new, &dst) && !lstat(src, &sst)
          && same_file(&sst, &dst))
      {
        // (another name of the same file: kept, or with a backup moved aside)
        same = 1;
        e1 = xabspath(src, ABS_PATH|ABS_LAST);
        e2 = xabspath(new, ABS_PATH|ABS_LAST);
        if (e1 && e2 && strcmp(e1, e2)) same = btype ? 0 : 2;
        free(e1);
        free(e2);
      }
      free(tmp);
      if (same) {
        if (same == 1)
          error_msg("'%s' and '%s' are the same file", try, new);
        if (try != toys.optargs[i]) free(try);
        if (new != dest) free(new);
        continue;
      }
    }

    // dialectsh: -b moves an existing name aside first (SUFFIX, default ~);
    // a hard link onto the very name it links to is refused first, so the
    // file is not moved away (ln -b a a, as GNU)
    // (a hard link to a directory or to nothing fails before anything is
    // moved aside, so an older backup is kept)
    if (btype && !FLAG(s)) {
      struct stat sst;
      int bad = lstat(try, &sst) ? 1 : S_ISDIR(sst.st_mode) ? 2 : 0;

      if (bad) {
        if (bad == 2) error_msg("%s: hard link not allowed for directory", try);
        else perror_msg("failed to access '%s'", try);
        if (try != toys.optargs[i]) free(try);
        if (new != dest) free(new);
        continue;
      }
    }
    if (btype && !FLAG(s) && !lstat(new, &bst)) {
      char *e1 = xabspath(try, ABS_PATH|ABS_LAST), *e2 = xabspath(new, ABS_PATH|ABS_LAST);
      int same = e1 && e2 && !strcmp(e1, e2);

      free(e1);
      free(e2);
      if (same) {
        error_msg("'%s' and '%s' are the same file", try, new);
        if (try != toys.optargs[i]) free(try);
        if (new != dest) free(new);
        continue;
      }
    }
    // (a hard link that a policy refuses, vp_linkat in core/vp_open.c, fails
    // before anything is moved aside)
    if (btype && !FLAG(s) && vp_restricted()) {
      errno = EPERM;
      perror_msg("failed to create hard link '%s' => '%s'", new, try);
      if (try != toys.optargs[i]) free(try);
      if (new != dest) free(new);
      continue;
    }

    oldnew = new;
    if (FLAG(f)) {
      struct stat st;

      // dialectsh: what is at the name is replaced, so a policy is asked
      // about writing it first (core/vp.c); denied, or no temporary name to
      // make the link at, nothing is replaced
      if (!lstat(oldnew, &st) && vp_askreplace(oldnew)) {
        perror_msg("%s", oldnew);
        rc = -1;
      } else {
        new = xmprintf("%s_XXXXXX", new);
        rc = mkstemp(new);
        if (rc < 0) {
          perror_msg("%s", oldnew);
          free(new);
          new = oldnew;
        } else {
          close(rc);
          rc = 0;
          if (unlink(new)) perror_msg("unlink '%s'", new);
        }
      }
      if (rc) {
        if (try != toys.optargs[i]) free(try);
        if (new != dest) free(new);
        continue;
      }
    }

    // dialectsh: the old name moves aside only now that a new link can be made,
    // and is put back when it fails (ln -b /proc/version r keeps r)
    if (btype && !lstat(oldnew, &bst)) {
      bak = ln_backupname(oldnew, btype);
      // (a policy is asked about both names, core/vp_open.c; without its
      // backup the name is left as it is)
      if (vp_askreplace(oldnew) || vp_askreplace(bak) || rename(oldnew, bak)) {
        perror_msg("cannot backup '%s'", oldnew);
        free(bak);
        if (new != oldnew) free(new);
        new = oldnew;
        if (try != toys.optargs[i]) free(try);
        if (new != dest) free(new);
        continue;
      }
    }

    rc = FLAG(s) ? symlink(try, new)
      : linkat(AT_FDCWD, try, AT_FDCWD, new, FLAG(L) ? AT_SYMLINK_FOLLOW : 0);
    if (FLAG(f)) {
      if (!rc) {
        int temp;

        rc = rename(new, oldnew);
        temp = errno;
        if (rc && unlink(new)) perror_msg("unlink '%s'", new);
        errno = temp;
      }
      free(new);
      new = oldnew;
    }
    // dialectsh: GNU's words; a hard link names its target unless the name
    // was taken
    if (rc) {
      struct stat sst;
      int e = errno;

      if (!FLAG(s) && lstat(try, &sst)) perror_msg("failed to access '%s'", try);
      else if (!FLAG(s) && S_ISDIR(sst.st_mode))
        error_msg("%s: hard link not allowed for directory", try);
      else {
        errno = e;
        if (FLAG(s) || e == EEXIST)
          perror_msg("failed to create %s link '%s'", FLAG(s) ? "symbolic" : "hard", new);
        else perror_msg("failed to create hard link '%s' => '%s'", new, try);
      }
      if (bak && rename(bak, new)) perror_msg("cannot restore '%s'", new);
    } else {
      // (GNU's verbose line: the backup first, => for a hard link)
      if (FLAG(v)) {
        if (bak) printf("'%s' ~ ", bak);
        printf("'%s' %s '%s'\n", new, FLAG(s) ? "->" : "=>", try);
      }
      if (S_ISDIR(buf.st_mode)) created[made++] = xstrdup(new);
    }

    free(bak);
    if (try != toys.optargs[i]) free(try);
    if (new != dest) free(new);
  }
  while (made) free(created[--made]);
  free(created);
}
