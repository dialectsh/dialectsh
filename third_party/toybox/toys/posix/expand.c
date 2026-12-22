/* expand.c - expands tabs to space
 *
 * Copyright 2012 Jonathan Clairembault <jonathan at clairembault dot fr>
 *
 * See http://pubs.opengroup.org/onlinepubs/9699919799/utilities/expand.html

USE_EXPAND(NEWTOY(expand, "i(initial)t(tabs)*", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config EXPAND
  bool "expand"
  default y
  help
    usage: expand [-t TABLIST] [FILE...]

    Expand tabs to spaces according to tabstops.

    -t	TABLIST

    Specify tab stops, either a single number instead of the default 8,
    or a comma separated list of increasing numbers representing tabstop
    positions (absolute, not increments) with each additional tab beyond
    that becoming one space.
*/

#define FOR_expand
#include "toys.h"

GLOBALS(
  struct arg_list *t;

  unsigned tabcount, *tab, rep;
  int repmode;
)

// dialectsh: a character is a byte in the C locale and a UTF-8 sequence
// (one column) in a UTF-8 one; a byte that is not UTF-8 is kept as one
// column, a sequence cut by the end of a read is completed by the next one;
// a backspace at column 0 stays there; past a list's last stop a "/N" or
// "+N" stop repeats (as GNU expand), else a tab is one space
static void do_expand(int fd, char *name)
{
  int i, len, x=0, stop = 0, have = 0, mb = MB_CUR_MAX>1, lead = 1;

  for (;;) {
    len = readall(fd, toybuf+have, sizeof(toybuf)-have);
    if (len<0) {
      perror_msg_raw(name);
      return;
    }
    if (!len && !have) break;
    len += have;
    have = 0;
    for (i=0; i<len; i++) {
      unsigned blah;
      int width = mb ? utf8towc(&blah, toybuf+i, len-i) : 1;
      char c;

      if (width == -2 && len == sizeof(toybuf) && i) {
        memmove(toybuf, toybuf+i, have = len-i);
        break;
      }
      if (width > 1) {
        lead = 0;
        if (1 != fwrite(toybuf+i, width, 1, stdout))
          perror_exit("stdout");
        i += width-1;
        x++;
        continue;
      }
      c = toybuf[i];
      width = 1;

      if (c != '\t') {
        if (EOF == putc(c, stdout)) perror_exit(0);

        if (c == '\b') width = x ? -1 : 0;
        if (c == '\n') {
          x = stop = 0;
          lead = 1;
          continue;
        }
        if (c != ' ') lead = 0;
      } else {
        if (TT.tabcount < 2 && !TT.rep) {
          width = TT.tabcount ? *TT.tab : 8;
          width -= x%width;
        } else {
          while (stop < TT.tabcount && TT.tab[stop] <= x) stop++;
          if (stop < TT.tabcount) width = TT.tab[stop] - x;
          else if (TT.rep) {
            unsigned last = TT.tabcount ? TT.tab[TT.tabcount-1] : 0;

            if (TT.repmode == '/') width = TT.rep - x%TT.rep;
            else width = TT.rep - (x-last)%TT.rep;
          }
        }
        // (dialectsh: -i leaves a tab after the first nonblank one)
        if (FLAG(i) && !lead) putchar('\t');
        else xprintf("%*c", width, ' ');
      }
      x += width;
    }
    if (!len) break;
  }
}

// Parse -t options to fill out unsigned array in tablist (if not NULL)
// return number of entries in tablist
static int parse_tablist(unsigned *tablist)
{
  struct arg_list *tabs;
  int tabcount = 0;

  for (tabs = TT.t; tabs; tabs = tabs->next) {
    char *s = tabs->arg;

    while (*s) {
      int count;
      unsigned x, *t = tablist ? tablist+tabcount : &x;

      if (tabcount >= sizeof(toybuf)/sizeof(unsigned)) break;
      // (dialectsh: a last "/N" or "+N" stop repeats)
      if ((*s == '/' || *s == '+') && sscanf(s+1, "%u%n", &x, &count) == 1
          && !s[count+1]) {
        if (!x) error_exit("tab size cannot be 0");
        TT.repmode = *s;
        TT.rep = x;
        s += count+1;
        break;
      }
      if (sscanf(s, "%u%n", t, &count) != 1) break;
      if (!*t) error_exit("tab size cannot be 0");
      if (tabcount++ && tablist && *(t-1) >= *t)
        error_exit("tab sizes must be ascending");
      s += count;
      if (*s==' ' || *s==',') s++;
      else break;
    }
    if (*s) error_exit("bad tablist");
  }

  return tabcount;
}

void expand_main(void)
{
  TT.tabcount = parse_tablist(NULL);

  // Determine size of tablist, allocate memory, fill out tablist
  if (TT.tabcount) {
    TT.tab = xmalloc(sizeof(unsigned)*TT.tabcount);
    parse_tablist(TT.tab);
  }

  loopfiles(toys.optargs, do_expand);
  if (CFG_TOYBOX_FREE) free(TT.tab);
}
