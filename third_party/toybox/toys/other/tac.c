/* tac.c - output lines in reverse order
 *
 * Copyright 2012 Rob Landley <rob@landley.net>

USE_TAC(NEWTOY(tac, NULL, TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config TAC
  bool "tac"
  default y
  help
    usage: tac [FILE...]

    Output lines in reverse order.
*/

#define FOR_tac
#include "toys.h"

GLOBALS(
  struct double_list *dl;
)

// dialectsh: each line keeps its length, so a NUL in it is written too
struct tac_line {
  long len;
  char *s;
};

static void do_tac(char **pline, long len)
{
  if (pline) {
    struct tac_line *tl = xmalloc(sizeof(*tl));

    tl->len = len;
    tl->s = *pline;
    dlist_add(&TT.dl, (void *)tl);
    *pline = 0;
  } else while (TT.dl) {
    struct double_list *dl = dlist_lpop(&TT.dl);
    struct tac_line *tl = (void *)dl->data;

    fwrite(tl->s, 1, tl->len, stdout);
    xferror(stdout);
    free(tl->s);
    free(tl);
    free(dl);
  }
}

void tac_main(void)
{
  loopfiles_lines(toys.optargs, do_tac);
}
