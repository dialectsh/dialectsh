/* rm.c - remove files
 *
 * Copyright 2012 Rob Landley <rob@landley.net>
 *
 * See http://pubs.opengroup.org/onlinepubs/9699919799/utilities/rm.html

USE_RM(NEWTOY(rm, "(interactive):;(no-preserve-root)(preserve-root):;\377(one-file-system)d(dir)If(force)iR(recursive)rv(verbose)[-fiI]", TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config RM
  bool "rm"
  default y
  help
    usage: rm [-fiRrv] FILE...

    Remove each argument from the filesystem.

    -f	Force: remove without confirmation, no error if it doesn't exist
    -i	Interactive: prompt for confirmation
    -rR	Recursive: remove directory contents
    -v	Verbose
    --interactive[=never|once|always]  as -f without its silence, -I, -i
*/

#define FOR_rm
#include "toys.h"

GLOBALS(
  char *preserve_root, *interactive;

  int never;
)

// dialectsh: a directory with nothing in it (an unreadable one counts as not)
static int rm_empty(int fd, char *name)
{
  int dfd = openat(fd, name, O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC), n = 0;
  DIR *d = dfd<0 ? 0 : fdopendir(dfd);
  struct dirent *de;

  if (!d) {
    if (dfd>=0) close(dfd);
    return 0;
  }
  while ((de = readdir(d))) if (!isdotdot(de->d_name)) n++;
  closedir(d);

  return !n;
}

static int do_rm(struct dirtree *try)
{
  int fd=dirtree_parentfd(try), dir=S_ISDIR(try->st.st_mode), or=0, using=0;

  // Skip . and .. (yes, even explicitly on the command line: posix says to)
  if (isdotdot(try->name)) return 0;

  // Intentionally fail non-recursive attempts to remove even an empty dir
  // (via wrong flags to unlinkat) because POSIX says to.
  // dialectsh: -d removes an empty one, as GNU rm
  if (dir && !FLAG(r) && !FLAG(R)) {
    if (FLAG(d)) using = AT_REMOVEDIR;
    goto skip;
  }

  // This is either the posix section 2(b) prompt or the section 3 prompt.
  if (!FLAG(f)
    && (!S_ISLNK(try->st.st_mode) && faccessat(fd, try->name, W_OK, 0))) or++;

  // Posix section 1(a), don't prompt for nonexistent.
  if (or && errno == ENOENT) goto skip;

  if (!(dir && try->again) && ((or && isatty(0) && !TT.never) || FLAG(i))) {
    char *s = dirtree_path(try, 0), *what = "regular file";

    // dialectsh: GNU's questions
    if (dir) what = "directory";
    else if (S_ISLNK(try->st.st_mode)) what = "symbolic link";
    else if (S_ISFIFO(try->st.st_mode)) what = "fifo";
    else if (S_ISSOCK(try->st.st_mode)) what = "socket";
    else if (S_ISREG(try->st.st_mode) && !try->st.st_size) what = "regular empty file";
    else if (!S_ISREG(try->st.st_mode)) what = "special file";
    // (an empty directory is asked about once, as GNU rm does: remove it?)
    if (dir && rm_empty(fd, try->name)) {
      fprintf(stderr, "rm: remove %sdirectory '%s'", or ? "write-protected " : "", s);
      free(s);
      if (!yesno(0)) goto nodelete;
      using = AT_REMOVEDIR;
      goto skip;
    }
    if (dir) fprintf(stderr, "rm: descend into %sdirectory '%s'", or ? "write-protected " : "", s);
    else fprintf(stderr, "rm: remove %s%s '%s'", or ? "write-protected " : "", what, s);
    free(s);
    or = yesno(0);
    if (!or) goto nodelete;
  }

  // handle directory recursion
  if (dir) {
    using = AT_REMOVEDIR;
    // Handle chmod 000 directories when -f
    if (faccessat(fd, try->name, R_OK, 0)) {
      if (FLAG(f)) wfchmodat(fd, try->name, 0700);
      else goto skip;
    }
    if (!try->again) return DIRTREE_COMEAGAIN;
    if (try->symlink) goto skip;
    if (FLAG(i)) {
      char *s = dirtree_path(try, 0);

      // This is the section 2(d) prompt. (Yes, posix says to prompt twice.)
      fprintf(stderr, "rm: remove directory '%s'", s);
      free(s);
      or = yesno(0);
      if (!or) goto nodelete;
    }
  }

skip:
  if (!unlinkat(fd, try->name, using)) {
    if (FLAG(v)) {
      char *s = dirtree_path(try, 0);
      // dialectsh: GNU's words, removed 'X' and removed directory 'X'
      printf("removed %s'%s'\n", dir ? "directory " : "", s);
      free(s);
    }
  } else {
    // dialectsh: the whole path, as coreutils says it
    if (!dir || try->symlink != (char *)2) {
      char *s = dirtree_path(try, 0);
      struct stat st;

      // (a link to a directory named with a slash: GNU says what it names
      // without -r; with -r its contents went and the name stays: Not a
      // directory, which -f leaves unsaid, as it does a missing name)
      if (errno == ENOTDIR && FLAG(f) && (FLAG(r) || FLAG(R))) {
        free(s);
        goto nodelete;
      }
      if (errno == ENOTDIR && !FLAG(r) && !FLAG(R) && *s && s[strlen(s)-1] == '/'
          && !stat(s, &st) && S_ISDIR(st.st_mode)) errno = EISDIR;
      perror_msg("cannot remove '%s'", s);
      free(s);
    }
nodelete:
    if (try->parent) try->parent->symlink = (char *)2;
  }

  return 0;
}

// dialectsh: GNU's --interactive[=WHEN] takes its place among -f, -i and -I
// by command line order, the last one counting; --preserve-root[=all] is the
// default; with --no-preserve-root / is still refused
static void rm_gnulong(void)
{
  char **a, *s, last = 0;

  if (FLAG(preserve_root) && TT.preserve_root && strcmp(TT.preserve_root, "all"))
    error_exit("unrecognized --preserve-root argument: %s", TT.preserve_root);
  if (!FLAG(interactive)) return;
  for (a = toys.argv+1; *a && strcmp(*a, "--"); a++) {
    s = *a;
    if (*s != '-' || !s[1]) continue;
    if (s[1] == '-') {
      int n = strcspn(s+2, "=");

      if (n && !strncmp(s+2, "force", n)) last = 'f';
      else if (n && !strncmp(s+2, "interactive", n)) {
        char *w = s[2+n] ? s+3+n : "always";

        if (!strcmp(w, "never") || !strcmp(w, "no") || !strcmp(w, "none")) last = 'n';
        else if (!strcmp(w, "once")) last = 'I';
        else if (!strcmp(w, "always") || !strcmp(w, "yes")) last = 'i';
        else {
          fprintf(stderr, "rm: invalid argument '%s' for '--interactive'\n"
            "Valid arguments are:\n  - 'never', 'no', 'none'\n  - 'once'\n"
            "  - 'always', 'yes'\nTry 'rm --help' for more information.\n", w);
          toys.exitval = 1;
          xexit();
        }
      }
      continue;
    }
    for (s++; *s; s++) if (strchr("fiI", *s)) last = *s;
  }
  toys.optflags &= ~(FLAG_f|FLAG_i|FLAG_I);
  if (last == 'f') toys.optflags |= FLAG_f;
  else if (last == 'i') toys.optflags |= FLAG_i;
  else if (last == 'I') toys.optflags |= FLAG_I;
  else if (last == 'n') TT.never = 1;
}

void rm_main(void)
{
  char **s;

  rm_gnulong();
  // Can't use <1 in optstring because zero arguments with -f isn't an error
  if (!toys.optc && !FLAG(f)) help_exit("missing operand");

  // dialectsh: GNU's -I, one question for more than three names or a
  // recursive removal
  if (FLAG(I) && (toys.optc > 3 || ((FLAG(r) || FLAG(R)) && toys.optc))) {
    if (FLAG(r) || FLAG(R))
      fprintf(stderr, "rm: remove %d argument%s recursively", toys.optc, toys.optc>1 ? "s" : "");
    else fprintf(stderr, "rm: remove %d arguments", toys.optc);
    if (!yesno(0)) return;
  }

  for (s = toys.optargs; *s; s++) {
    if (!strcmp(*s, "/")) {
      error_msg("rm /. if you mean it");
      continue;
    }
    // "rm dir/.*" can expand to include .. which generally isn't what you want
    // dialectsh: . too (rm -rf d/. emptied d, then failed on d/.), refused
    // before anything is removed, as coreutils; basename() strips trailing
    // slashes in place, so it gets a copy (rm a/ on a file was rm a)
    // Empty names reach lstat unchanged; basename("") would return ".".
    if (**s) {
      char *cp = xstrdup(*s), *bn = basename(cp);
      int dd = !strcmp(bn, ".") || !strcmp(bn, "..");

      free(cp);
      if (dd) {
        error_msg("refusing to remove '.' or '..' directory: skipping '%s'",
          *s);
        continue;
      }
    }

    // Files that already don't exist aren't errors for -f. Use lstat() instead
    // of faccessat() because bionic doesn't support AT_SYMLINK_NOFOLLOW
    if (lstat(*s, (void *)toybuf)) {
      // dialectsh: as coreutils says it (a/ on a file: Not a directory)
      if (FLAG(f) && (errno == ENOENT || errno == ENOTDIR)) continue;
      if (errno == ENOENT || errno == ENOTDIR) {
        perror_msg("cannot remove '%s'", *s);
        continue;
      }
    }

    // There's a race here where a file removed between the above check and
    // dirtree's stat would report the nonexistence as an error, but that's
    // not a normal "it didn't exist" so I'm ok with it.
    dirtree_read(*s, do_rm);
  }
}
