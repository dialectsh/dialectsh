/* chmod.c - Change file mode bits
 *
 * Copyright 2012 Rob Landley <rob@landley.net>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/chmod.html
 *
 * Deviations from posix: -cfv

USE_CHMOD(NEWTOY(chmod, "<1?\377(reference):c(changes)v(verbose)f(silent)(quiet)R(recursive)[-cvf]", TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config CHMOD
  bool "chmod"
  default y
  help
    usage: chmod [-R] MODE FILE...

    Change permission mode of listed file[s] to be readable, writeable, and/or
    executable to the current user, the file's group, or other (everyone else).
    You can also set/clear the suid, guid, and sticky bits.

    -c	Print changes
    -f	Don't print errors
    -R	Recursive
    -v	Verbose

    MODE can be octal or (comma-separated) stanzas of [ugoa][+-=][rwxstXugo]

    Stanzas are applied in order: For each category (u = user,
    g = group, o = other, a = all three, if none specified default is a),
    set (+), clear (-), or copy (=), r = read, w = write, x = execute.
    s = u+s = suid, g+s = sgid, +t = sticky. (o+s ignored so a+s doesn't set +t)
    suid/sgid: execute as the user/group who owns the file.
    sticky: can't delete files you don't own out of this directory
    X = x for directories or if any category already has x set.

    Or MODE can be an octal value up to 7777	ug uuugggooo	top +
    bit 1 = o+x, bit 1<<8 = u+r, 1<<10 = g+s	sstrwxrwxrwx	bottom

    Examples:
    chmod u+w file - allow owner of "file" to write to it.
    chmod 744 file - user can read/write/execute, everyone else read only
*/

#define FOR_chmod
#include "toys.h"

GLOBALS(
  char *ref;

  char *mode;
)

static int do_chmod(struct dirtree *try)
{
  mode_t mode, old;
  char *s, *ss;

  if (!dirtree_notdotdot(try)) return 0;

  if (FLAG(R) && try->parent && S_ISLNK(try->st.st_mode)) {
    // Ignore symlinks found during recursion. We'll only try to modify
    // symlinks mentioned directly as arguments. We'll fail, of course,
    // but that's what you asked for in that case.
  } else {
    mode = string_to_mode(TT.mode, try->st.st_mode) & ~S_IFMT;
    // dialectsh: a numeric mode of up to 4 digits keeps a directory's set-uid
    // and set-gid bits, as GNU chmod (00755 or g-s clears them)
    if (S_ISDIR(try->st.st_mode) && strlen(TT.mode)<5
        && strspn(TT.mode, "01234567")==strlen(TT.mode))
      mode |= try->st.st_mode&(S_ISUID|S_ISGID);
    if (FLAG(v)||FLAG(c)) {
      mode_to_string(old = try->st.st_mode&07777, ss = toybuf+64);
      *toybuf = 0;
      if (old!=mode)
        sprintf(toybuf, "changed from %04o (%s) to", old, ss+(*ss=='-'));
      else if (FLAG(v)) strcpy(toybuf, "retained as");
      if (*toybuf) {
        s = dirtree_path(try, 0);
        mode_to_string(mode, ss);
        printf("mode of '%s' %s %04o (%s)\n", s, toybuf, mode, ss+(*ss=='-'));
        free(s);
      }
    }
    wfchmodat(dirtree_parentfd(try), try->name, mode);
  }

  return FLAG(R)*DIRTREE_RECURSE;
}

void chmod_main(void)
{
  char **file, *first = toys.optargs[0];

  // (dialectsh: an unknown option is taken for an operand here, as -x is a
  // mode; this one asks for protection that chmod does not have)
  // (after -- it is the name of a file)
  for (file = toys.argv+1; *file && strcmp(*file, "--"); file++)
    if (strstart(&(char *){*file}, "--preserve-root"))
      error_exit("unrecognized option '%s'", *file);

  // (dialectsh: --reference takes the mode of a file; then every operand is
  // a file; without it a mode and a file are needed, in GNU's words)
  if (FLAG(X7F)) {
    struct stat st;

    if (stat(TT.ref, &st)) perror_exit("failed to get attributes of '%s'", TT.ref);
    TT.mode = xmprintf("%o", (int)(st.st_mode&07777));
    toys.optargs--;
  } else {
    TT.mode = first;
    if (toys.optc < 2) help_exit("missing operand after '%s'", first);
  }

  // -f means discard stderr, so replace it with the read end of a pipe
  if (FLAG(f)) {
    int pp[2];

    pipe(pp);
    dup2(*pp, 2);
  }

  // (dialectsh: a symlink named on the command line is followed, its
  // target's mode is the base and -R descends into it, as GNU chmod)
  // (dialectsh: an operand that is not there is told as GNU chmod tells it)
  for (file = toys.optargs+1; *file; file++) {
    struct stat st;

    if (stat(*file, &st) && lstat(*file, &st))
      perror_msg("cannot access '%s'", *file);
    else if (S_ISLNK(st.st_mode))
      error_msg("cannot operate on dangling symlink '%s'", *file);
    else dirtree_flagread(*file, DIRTREE_SYMFOLLOW, do_chmod);
  }
}
