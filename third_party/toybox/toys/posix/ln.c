/* ln.c - Create filesystem links
 *
 * Copyright 2012 Andre Renaud <andre@bluewatersys.com>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/ln.html

USE_LN(NEWTOY(ln, "<1rt:Tvnfs", TOYFLAG_BIN))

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
  char *t;
)

void ln_main(void)
{
  char *dest = TT.t ? TT.t : toys.optargs[--toys.optc], *new;
  struct stat buf;
  int i, rc;

  if (FLAG(T) && toys.optc>1) help_exit("Max 2 arguments");

  // With one argument, create link in current directory.
  if (!toys.optc) {
    toys.optc++;
    dest = ".";
  }

  // Is destination a directory?
  // dialectsh: both calls spelled out, so tbshim.h's stat and lstat apply
  if (!((FLAG(n)||FLAG(T)) ? lstat(dest, &buf) : stat(dest, &buf))) {
    if ((i = S_ISDIR(buf.st_mode)) ? FLAG(T) : (toys.optc>1 || TT.t))
      error_exit("'%s' %s a directory", dest, i ? "is" : "not");
  } else buf.st_mode = 0;

  for (i=0; i<toys.optc; i++) {
    char *oldnew = 0, *try = toys.optargs[i], *ss;

    if (S_ISDIR(buf.st_mode)) new = xmprintf("%s/%s", dest, basename(try));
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
      if (!lstat(new, &dst)
          && ((!(FLAG(s) ? stat(src, &sst) : lstat(src, &sst))
               && same_file(&sst, &dst))
              || (tmp && !stat(toys.optargs[i], &sst) && same_file(&sst, &dst))))
      {
        same = 1;
        if (!FLAG(s)) {
          e1 = xabspath(src, ABS_PATH|ABS_LAST);
          e2 = xabspath(new, ABS_PATH|ABS_LAST);
          if (e1 && e2 && strcmp(e1, e2)) same = 2;
          free(e1);
          free(e2);
        }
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

    rc = FLAG(s) ? symlink(try, new) : link(try, new);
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
    if (rc) perror_msg("cannot create %s link from '%s' to '%s'",
                       FLAG(s) ? "symbolic" : "hard", try, new);
    else if (FLAG(v)) fprintf(stderr, "'%s' -> '%s'\n", new, try);

    if (try != toys.optargs[i]) free(try);
    if (new != dest) free(new);
  }
}
