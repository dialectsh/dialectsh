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

// dialectsh: a named file is converted in a temporary copy that replaces it
// only after a clean end of input. Links and anything not a regular file are
// skipped (checked before the open, which would block on a pipe), and so are
// files with non-text control bytes or a UTF-16/32 byte-order mark, which
// a byte conversion would damage. Standard input is converted as a stream.
// a skipped operand is reported, not a failure (status unchanged)
static void skip(char *what, char *name)
{
  fprintf(stderr, "%s: Skipping %s%s\n", toys.which->name, what, name);
}

static void do_dos2unix(int fd, char *name)
{
  char c = toys.which->name[0], *why = 0;
  int outfd = 1, catch = 0, first = 1;

  if (fd) outfd = copy_tempfile(fd, name, &TT.tempfile);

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
      else for (in = 0; in<len; in++) {
        unsigned char b = p[in];

        if (b<32 && b!='\t' && b!='\n' && b!='\f' && b!='\r') {
          why = "binary file ";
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

  if (fd) replace_tempfile(-1, outfd, &TT.tempfile);
}

static void do_operand(char *name)
{
  struct stat st;
  int fd;

  if (lstat(name, &st)) return perror_msg_raw(name);
  if (S_ISLNK(st.st_mode)) return skip("symbolic link ", name);
  if (!S_ISREG(st.st_mode))
    return skip("non-regular file ", name);

  // the file may have been swapped for a pipe since
  // the lstat, so the open must not wait for a writer
  if (0>(fd = xnotstdio(open(name, O_RDONLY|O_CLOEXEC|O_NONBLOCK|O_NOFOLLOW))))
    return perror_msg_raw(name);
  if (!fstat(fd, &st) && S_ISREG(st.st_mode)) do_dos2unix(fd, name);
  else skip("non-regular file ", name);
  close(fd);
}

void dos2unix_main(void)
{
  char **a = toys.optargs;

  if (!*a) do_dos2unix(0, "-");
  else for (; *a; a++) {
    if (!strcmp(*a, "-")) do_dos2unix(0, "-");
    else do_operand(*a);
  }
}

void unix2dos_main(void)
{
  dos2unix_main();
}
