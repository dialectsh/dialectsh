/* comm.c - select or reject lines common to two files
 *
 * Copyright 2012 Ilya Kuzmich <ikv@safe-mail.net>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/comm.html

// <# and ># take single digit, so 321 define flags
USE_COMM(NEWTOY(comm, "<2>2321", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config COMM
  bool "comm"
  default y
  help
    usage: comm [-123] FILE1 FILE2

    Read FILE1 and FILE2, which should be ordered, and produce three text
    columns as output: lines only in FILE1; lines only in FILE2; and lines
    in both files. Filename "-" is a synonym for stdin.

    -1	Suppress the output column of lines unique to FILE1
    -2	Suppress the output column of lines unique to FILE2
    -3	Suppress the output column of lines duplicated in FILE1 and FILE2
*/

#define FOR_comm
#include "toys.h"

// dialectsh: a line is its bytes (NULs too), compared as bytes; unsorted
// input met at an unpairable line is told once per file and makes the status
// 1, as GNU comm (its default order check)
struct cline {
  char *s;
  ssize_t len;
};

static void writeline(struct cline *l, int col)
{
  if (!col && FLAG(1)) return;
  else if (col == 1) {
    if (FLAG(2)) return;
    if (!FLAG(1)) putchar('\t');
  } else if (col == 2) {
    if (FLAG(3)) return;
    if (!FLAG(1)) putchar('\t');
    if (!FLAG(2)) putchar('\t');
  }
  fwrite(l->s, 1, l->len, stdout);
  putchar('\n');
}

static int comm_cmp(struct cline *a, struct cline *b)
{
  int r = memcmp(a->s, b->s, a->len<b->len ? a->len : b->len);

  return r ? r : (a->len>b->len)-(a->len<b->len);
}

static void comm_read(FILE *f, struct cline *l, struct cline *prev)
{
  size_t size = 0;

  free(prev->s);
  *prev = *l;
  l->s = 0;
  if ((l->len = getline(&l->s, &size, f)) < 0) {
    free(l->s);
    l->s = 0;
  } else if (l->len && l->s[l->len-1] == '\n') l->s[--l->len] = 0;
}

static void comm_order(struct cline *l, struct cline *prev, int i, int *told)
{
  if (l->s && prev->s && !told[i] && comm_cmp(prev, l) > 0) {
    fflush(stdout);
    error_msg("file %d is not in sorted order", i+1);
    told[i] = 1;
  }
}

void comm_main(void)
{
  FILE *file[2];
  struct cline line[2] = {{0}}, prev[2] = {{0}};
  int i = 0, told[2] = {0};

  for (i = 0; i<2; i++) {
    file[i] = strcmp(toys.optargs[i], "-")?xfopen(toys.optargs[i], "r"):stdin;
    comm_read(file[i], line+i, prev+i);
  }

  if (toys.optflags == 7) return;

  while (line[0].s && line[1].s) {
    int order = comm_cmp(line, line+1);

    if (!order) {
      writeline(line, 2);
      for (i = 0; i < 2; i++) comm_read(file[i], line+i, prev+i);
    } else {
      for (i = 0; i < 2; i++) comm_order(line+i, prev+i, i, told);
      i = order>0;
      writeline(line+i, i);
      comm_read(file[i], line+i, prev+i);
    }
  }

  // Print rest of the longer file.
  for (i = line[0].s ? 0 : 1; line[i].s;) {
    comm_order(line+i, prev+i, i, told);
    writeline(line+i, i);
    comm_read(file[i], line+i, prev+i);
  }
  if (told[0] || told[1]) {
    fflush(stdout);
    toys.exitval = 1;
    error_msg("input is not in sorted order");
  }

  if (CFG_TOYBOX_FREE) fclose(file[0]), fclose(file[1]);
}
