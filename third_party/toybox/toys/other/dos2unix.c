/* dos2unix.c - convert newline format
 *
 * Copyright 2012 Rob Landley <rob@landley.net>

USE_DOS2UNIX(NEWTOY(dos2unix, 0, TOYFLAG_BIN))
USE_UNIX2DOS(NEWTOY(unix2dos, 0, TOYFLAG_BIN))

config DOS2UNIX
  bool "dos2unix/unix2dos"
  default y
  help
    usage: dos2unix [FILE...]

    Convert newline format from dos "\r\n" to unix "\n".
    If no files listed copy from stdin, "-" is a synonym for stdin.

config UNIX2DOS
  bool "unix2dos"
  default y
  help
    usage: unix2dos [FILE...]

    Convert newline format from unix "\n" to dos "\r\n".
    If no files listed copy from stdin, "-" is a synonym for stdin.
*/

#define FOR_dos2unix
#include "toys.h"

GLOBALS(
  char *tempfile;
)

// dialectsh: the options are read by hand, in dos2unix's own order: -n
// switches to pairs of INFILE OUTFILE, -o back to files converted in place;
// -k keeps the date, -q drops the messages, -f converts binary files too
static int quiet, keep, force;

// dialectsh: a named file is converted in a temporary copy that replaces it
// only after a clean end of input. Links and anything not a regular file are
// skipped (checked before the open, which would block on a pipe), and so are
// files with non-text control bytes or a UTF-16/32 byte-order mark, which
// a byte conversion would damage. Standard input is converted as a stream.
// a skipped operand is reported, not a failure (status unchanged)
static void skip(char *what, char *name)
{
  if (quiet) return;
  if (!strcmp(what, "symbolic link ") || !strcmp(what, "binary file "))
    fprintf(stderr, "%s: Skipping %s%s%s\n", toys.which->name, what, name,
      *what == 's' ? "." : "");
  else fprintf(stderr, "%s: Skipping %s, not a regular file.\n",
    toys.which->name, name);
}

// convert fd (name) into OUT, or into name itself when OUT is 0
static void do_dos2unix(int fd, char *name, char *out)
{
  char c = toys.which->name[0], *why = 0;
  int outfd = 1, catch = 0, first = 1;
  long line = 1;
  struct stat st;

  if (fd) outfd = copy_tempfile(fd, out ? : name, &TT.tempfile);

  for (;;) {
    int len, in, out;

    len = read(fd, toybuf+(sizeof(toybuf)/2), sizeof(toybuf)/2);
    if (len<0) {
      perror_msg_raw(name);
      if (fd) {
        delete_tempfile(-1, outfd, &TT.tempfile);
        return;
      }
    }
    if (len<1) break;

    if (fd) {
      unsigned char *p = (unsigned char *)toybuf+(sizeof(toybuf)/2);

      if (first && len>1 && ((p[0]==0xff && p[1]==0xfe)
          || (p[0]==0xfe && p[1]==0xff))) why = "UTF-16 or UTF-32 file ";
      else for (in = 0; !force && in<len; in++) {
        unsigned char b = p[in];

        if (b == '\n') line++;
        if (b<32 && b!='\t' && b!='\n' && b!='\f' && b!='\r') {
          why = "binary file ";
          if (!quiet) fprintf(stderr, "%s: Binary symbol 0x%02x found at line %ld\n",
            toys.which->name, b, line);
          break;
        }
      }
      first = 0;
      if (why) {
        skip(why, name);
        delete_tempfile(-1, outfd, &TT.tempfile);
        return;
      }
    }

    for (in = out = 0; in < len; in++) {
      char x = toybuf[in+sizeof(toybuf)/2];

      // Drop \r only if followed by \n in dos2unix mode
      if (catch) {
        if (c == 'u' || x != '\n') toybuf[out++] = '\r';
        catch = 0;
      // Add \r only if \n not after \r in unix2dos mode
      } else if (c == 'u' && x == '\n') toybuf[out++] = '\r';

      if (x == '\r') catch++;
      else toybuf[out++] = x;
    }
    xwrite(outfd, toybuf, out);
  }
  if (catch) xwrite(outfd, "\r", 1);

  if (fd && keep && !fstat(fd, &st)) {
    struct timespec ts[2] = {st.st_atim, st.st_mtim};

    futimens(outfd, ts);
  }
  // (said once the file is known to be text, as dos2unix does)
  if (fd && !quiet) {
    fprintf(stderr, "%s: converting file %s to ", toys.which->name, name);
    if (out) fprintf(stderr, "file %s in ", out);
    fprintf(stderr, "%s format...\n", c == 'u' ? "DOS" : "Unix");
  }
  if (fd) replace_tempfile(-1, outfd, &TT.tempfile);
}

static void do_operand(char *name, char *out)
{
  struct stat st;
  int fd;

  if (lstat(name, &st)) {
    perror_msg_raw(name);
    skip("", name);
    toys.exitval = 2;
    return;
  }
  if (S_ISLNK(st.st_mode)) return skip("symbolic link ", name);
  if (!S_ISREG(st.st_mode))
    return skip("non-regular file ", name);

  // the file may have been swapped for a pipe since
  // the lstat, so the open must not wait for a writer
  if (0>(fd = xnotstdio(open(name, O_RDONLY|O_CLOEXEC|O_NONBLOCK|O_NOFOLLOW))))
    return perror_msg_raw(name);
  if (!fstat(fd, &st) && S_ISREG(st.st_mode)) do_dos2unix(fd, name, out);
  else skip("non-regular file ", name);
  close(fd);
}

void dos2unix_main(void)
{
  char **a = toys.optargs;
  int pairs = 0, files = 0, dash = 0;

  for (; *a; a++) {
    char *o = *a;

    if (!dash && *o == '-' && o[1]) {
      if (!strcmp(o, "--")) dash = 1;
      else if (!strcmp(o, "-k") || !strcmp(o, "--keepdate")) keep = 1;
      else if (!strcmp(o, "-q") || !strcmp(o, "--quiet")) quiet = 1;
      else if (!strcmp(o, "-f") || !strcmp(o, "--force")) force = 1;
      else if (!strcmp(o, "-s") || !strcmp(o, "--safe")) force = 0;
      else if (!strcmp(o, "-n") || !strcmp(o, "--newfile")) pairs = 1;
      else if (!strcmp(o, "-o") || !strcmp(o, "--oldfile")) pairs = 0;
      else {
        fprintf(stderr, "%s: option '%s' unknown\nUsage: %s [options] [file ...]"
          " [-n infile outfile ...]\n", toys.which->name, o, toys.which->name);
        toys.exitval = 1;
        return;
      }
      continue;
    }
    files++;
    if (pairs) {
      // (a last INFILE without its OUTFILE is left alone, as dos2unix does)
      if (!a[1]) break;
      if (!strcmp(*a, "-") || !strcmp(a[1], "-")) {
        error_msg("-n needs file names, not -");
        toys.exitval = 1;
        return;
      }
      do_operand(*a, a[1]);
      a++;
    } else if (!strcmp(*a, "-")) do_dos2unix(0, "-", 0);
    else do_operand(*a, 0);
  }
  if (!files) do_dos2unix(0, "-", 0);
}

void unix2dos_main(void)
{
  dos2unix_main();
}
