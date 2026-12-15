/* split.c - split a file into smaller files
 *
 * Copyright 2013 Rob Landley <rob@landley.net>
 *
 * See http://pubs.opengroup.org/onlinepubs/9699919799/utilities/split.html
 *
 * Standard does not cover:
 * - should splitting an empty file produce an empty outfile? (Went with "no".)
 * - permissions on output file

USE_SPLIT(NEWTOY(split, ">2a#<1=2>9b#<1l#<1n#<1[!bl][!bn][!ln]", TOYFLAG_USR|TOYFLAG_BIN))

config SPLIT
  bool "split"
  default y
  help
    usage: split [-a SUFFIX_LEN] [-b BYTES] [-l LINES] [-n PARTS] [INPUT [OUTPUT]]

    Copy INPUT (or stdin) data to a series of OUTPUT (or "x") files with
    alphabetically increasing suffix (aa, ab, ac... az, ba, bb...).

    -a	Suffix length (default 2, increased as needed for -n)
    -b	BYTES/file (10, 10k, 10m, 10g...)
    -l	LINES/file (default 1000)
    -n	PARTS many equal length files
*/

#define FOR_split
#include "toys.h"

GLOBALS(
  long n, l, b, a;

  char *outfile;
)

static void do_split(int infd, char *in)
{
  unsigned long bytesleft, linesleft, filenum, len, pos;
  int outfd = -1;
  off_t size = 0, start;
  struct stat st, out;

  if (fstat(infd, &st)) perror_exit_raw(in);

  if (TT.n) {
    start = lseek(infd, 0, SEEK_CUR);
    if (start<0 || (size = st.st_size-start)<=0
        || (size<TT.n && !S_ISREG(st.st_mode)))
      return error_msg("%s: no size", in);
    TT.b = size/TT.n;
  }
  len = pos = filenum = bytesleft = linesleft = 0;
  for (;;) {
    int i, j;

    // When each byte gets its own part, the remaining parts are empty.
    if (TT.n && !TT.b && filenum>=size) {
      if (filenum==TT.n) break;
    } else if (len == pos) {
      if (!(len = xread(infd, toybuf, sizeof(toybuf)))) break;
      pos = 0;
    }

    // Start new output file?
    if (((TT.b || TT.n) && !bytesleft) || (TT.l && !linesleft)) {
      char *s = TT.outfile + strlen(TT.outfile);
      unsigned long suffix = filenum++;

      for (i = 0; i<TT.a; i++) {
        *(--s) = 'a'+(suffix%26);
        suffix /= 26;
      }
      if (suffix) error_exit("bad suffix");
      bytesleft = TT.b + (TT.n && filenum <= size%TT.n);
      linesleft = TT.l;
      xclose(outfd);
      // Check the opened file before truncating, including aliases of stdin.
      outfd = xcreate(TT.outfile, O_RDWR|O_CREAT, st.st_mode & 0777);
      if (fstat(outfd, &out)) perror_exit_raw(TT.outfile);
      if (same_file(&st, &out)) error_exit("%s: would overwrite input", TT.outfile);
      if (S_ISREG(out.st_mode) && ftruncate(outfd, 0)) perror_exit_raw(TT.outfile);
      if (TT.n && !bytesleft) continue;
    }

    // Write next chunk of output.
    if (TT.l) {
      for (i = pos; i < len; ) {
        if (toybuf[i++] == '\n' && !--linesleft) break;
        if (!--bytesleft) break;
      }
      j = i - pos;
    } else {
      j = len - pos;
      if (j > bytesleft) j = bytesleft;
      bytesleft -= j;
    }
    xwrite(outfd, toybuf+pos, j);
    pos += j;
  }

  if (CFG_TOYBOX_FREE) {
    xclose(outfd);
    if (infd) close(infd);
    free(TT.outfile);
  }
  xexit();
}

void split_main(void)
{
  if (!TT.b && !TT.l && !TT.n) TT.l = 1000;

  // Size the suffix for the last part before creating any files.
  if (TT.n) {
    long last = TT.n-1, width = 1;

    while (last >= 26) last /= 26, width++;
    if (width > TT.a) {
      if (FLAG(a)) error_exit("suffix too short: need %ld letters", width);
      TT.a = width;
    }
  }

  // Allocate template for output filenames
  TT.outfile = xmprintf("%s%*c", (toys.optc == 2) ? toys.optargs[1] : "x",
    (int)TT.a, ' ');

  // We only ever use one input, but this handles '-' or no input for us.
  if (toys.optc == 2) toys.optargs[1] = 0;
  loopfiles(toys.optargs, do_split);
}
