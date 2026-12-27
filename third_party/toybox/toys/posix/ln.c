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

// a suffix as it can be used, or 0: not empty, and no / before its end, as GNU
// (with one at its end the backup fails)
static char *ln_suffix(char *s)
{
  int len = s ? strcspn(s, "/") : 0;

  return len && !s[len+strspn(s+len, "/")] ? s : 0;
}

// the backup name of NAME: NAME.~N~ one past the highest there (numbered, or
// existing when one is there), else NAME and the suffix (-S, or without it
// SIMPLE_BACKUP_SUFFIX; ~ for one that cannot be used)
static char *ln_backupsuffix(void)
{
  char *suf = ln_suffix(TT.S ? TT.S : getenv("SIMPLE_BACKUP_SUFFIX"));

  return suf ? suf : "~";
}

static char *ln_backupname(char *name, int type)
{
  return gnu_backupname(AT_FDCWD, name, type, ln_backupsuffix());
}

// dialectsh: the end of a backup: with the link made (failed 0) the older one
// goes, else both names are what they were
static void ln_backed(char *name, struct gnu_backup *bak, int failed)
{
  if (!bak->name);
  else if (!failed) {
    // (one that stays is told, and the link counts as made)
    if (bak->old && unlink(bak->old)) {
      int status = toys.exitval;

      perror_msg("cannot remove the older backup '%s'", bak->old);
      toys.exitval = status;
    }
  // (what somebody else has just put there stays, and the backup is one)
  } else if (renameat_new(AT_FDCWD, bak->name, AT_FDCWD, name)) {
    if (errno != EEXIST) perror_msg("cannot restore '%s'", name);
    if (bak->old)
      error_msg("the older backup of '%s' is '%s'", name, bak->old);
  } else if (bak->old && rename(bak->old, bak->name))
    perror_msg("cannot restore '%s'", bak->name);
  free(bak->old);
  free(bak->name);
  *bak = (struct gnu_backup){0};
}

// dialectsh: would the backup of new overwrite the file try names (ln -b a~ a,
// in any spelling)? GNU ln does it, and both names then have the old content:
// refused, as GNU cp -l. (ln -sb a~ a only writes a name: done, as GNU)
static int ln_ownbackup(char *try, char *new, int type)
{
  char *bak = ln_backupname(new, type), *b1, *b2;
  struct stat a, b;
  int own = 0;

  if (bak && !lstat(bak, &b) && !lstat(try, &a)) {
    if (same_file(&a, &b)) {
      // (another hard link of the backup's file is not harmed)
      b1 = xabspath(try, ABS_PATH|ABS_LAST);
      b2 = xabspath(bak, ABS_PATH|ABS_LAST);
      own = a.st_nlink == 1 || !b1 || !b2 || !strcmp(b1, b2);
      free(b1);
      free(b2);
    } else own = FLAG(L) && !stat(try, &a) && same_file(&a, &b);
  }
  free(bak);

  return own;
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
      if (i && TT.t) error_exit("cannot combine --target-directory and "
        "--no-target-directory");
      if (i) error_exit("%s: cannot overwrite directory", dest);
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
    char *oldnew = 0, *try = toys.optargs[i], *ss;
    struct gnu_backup bak = {0};
    struct stat bst;
    int k, linked = 0;

    if (S_ISDIR(buf.st_mode)) {
      // (dialectsh: basename() cuts a slash at the end off, and "ln f/ d"
      // linked the file f)
      ss = xstrdup(try);
      new = xmprintf("%s%s%s", dest, *dest && dest[strlen(dest)-1] == '/' ? "" : "/",
        basename(ss));
      free(ss);
    } else new = dest;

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
    // (ln -f a/x b/x dir), as GNU; with -b alone, or numbered backups, it is
    // moved aside instead
    for (k = 0; FLAG(f) && btype != 2 && k < made; k++)
      if (!strcmp(created[k], new)) break;
    if (FLAG(f) && btype != 2 && k < made) {
      error_msg("will not overwrite just-created '%s' with '%s'", new, try);
      if (try != toys.optargs[i]) free(try);
      if (new != dest) free(new);
      continue;
    }

    // dialectsh: a directory is neither replaced nor moved aside, as GNU
    if ((FLAG(f) || btype) && !lstat(new, &bst) && S_ISDIR(bst.st_mode)) {
      error_msg("%s: cannot overwrite directory", new);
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
        // (dialectsh: nor onto the only name of the file that the operand
        // leads to, ln -sf l f with l -> f: a loop would be left of it)
        if (!same && !btype && dst.st_nlink == 1)
          same = !stat(toys.optargs[i], &sst) && same_file(&sst, &dst);
      } else if (!FLAG(s) && !lstat(new, &dst)
          && !(FLAG(L) ? stat(src, &sst) : lstat(src, &sst))
          && same_file(&sst, &dst))
      {
        // (another name of the same file: kept, or with a backup moved aside;
        // dialectsh: a link to it, with -L, is no other name)
        same = 1;
        e1 = xabspath(src, ABS_PATH|ABS_LAST);
        e2 = xabspath(new, ABS_PATH|ABS_LAST);
        if (e1 && e2 && strcmp(e1, e2) && dst.st_nlink > 1) same = btype ? 0 : 2;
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
    if (btype && !FLAG(s) && !lstat(new, &bst) && ln_ownbackup(try, new, btype)) {
      error_msg("backing up '%s' might destroy source;  '%s' not linked", new, try);
      if (try != toys.optargs[i]) free(try);
      if (new != dest) free(new);
      continue;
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

    // (dialectsh: what is at the name must be known to be replaced, as GNU)
    if ((FLAG(f) || btype) && lstat(new, &bst) && errno != ENOENT) {
      perror_msg("failed to access '%s'", new);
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
    for (;;) {
      int next;

      rc = 0;
      if (btype) {
        if (lstat(oldnew, &bst)) {
          // (not known to be free: nothing is put there)
          if ((rc = errno != ENOENT)) perror_msg("failed to access '%s'", oldnew);
        // (without its backup the name is left as it is)
        } else if ((rc = gnu_backup(AT_FDCWD, oldnew, btype, ln_backupsuffix(),
          ".ln-", 0, &bak) < 0)) perror_msg("cannot backup '%s'", oldnew);
        if (rc) break;
      }
      next = gnu_backupnext(btype, &bak);
      if (!linked) {
        rc = FLAG(s) ? symlink(try, new) : linkat(AT_FDCWD, try, AT_FDCWD, new,
          FLAG(L) ? AT_SYMLINK_FOLLOW : 0);
        linked = !rc;
      }
      if (FLAG(f) && linked)
        rc = (next ? renameat_new : renameat)(AT_FDCWD, new, AT_FDCWD, oldnew);
      if (!rc || errno != EEXIST || !next || (FLAG(f) && !linked)) break;
      // (what somebody else has just put there gets the next number)
      ln_backed(oldnew, &bak, 0);
    }
    if (FLAG(f)) {
      int e = errno;

      if (rc && linked && unlink(new)) perror_msg("unlink '%s'", new);
      free(new);
      new = oldnew;
      errno = e;
    }
    // (told)
    if (rc > 0) {
      if (try != toys.optargs[i]) free(try);
      if (new != dest) free(new);
      continue;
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
      ln_backed(new, &bak, 1);
    } else {
      // (GNU's verbose line: the backup first, => for a hard link)
      if (FLAG(v)) {
        if (bak.name) printf("'%s' ~ ", bak.name);
        printf("'%s' %s '%s'\n", new, FLAG(s) ? "->" : "=>", try);
      }
      ln_backed(new, &bak, 0);
      if (S_ISDIR(buf.st_mode)) created[made++] = xstrdup(new);
    }

    if (try != toys.optargs[i]) free(try);
    if (new != dest) free(new);
  }
  while (made) free(created[--made]);
  free(created);
}
