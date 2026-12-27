/* du.c - disk usage program.
 *
 * Copyright 2012 Ashwini Kumar <ak.ashwini@gmail.com>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/du.html
 *
 * TODO: cleanup (should seen_inode be lib?)
 * 32 bit du -b maxes out at 4 gigs (instead of 2 terabytes via *512 trick)
 * because dirtree->extra is a long.

USE_DU(NEWTOY(du, "\377(apparent-size)\376(inodes)\375(exclude)*B(block-size):0(null)S(separate-dirs)d(max-depth)#<0=-1h(human-readable)ml(count-links)c(total)a(all)HkKL(dereference)s(summarize)x(one-file-system)b(bytes)[-HL][-kKmh]", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config DU
  bool "du"
  default y
  help
    usage: du [-d N] [-abcHKkLlmsx] [FILE...]

    Show disk usage, space consumed by files and directories.

    Size in:
    -b	Apparent bytes (directory listing size, not space used)
    -h	Human readable (e.g., 1K 243M 2G)
    -k	1024 byte blocks (default)
    -K	512 byte blocks (posix)
    -m	Megabytes

    What to show:
    -a	All files, not just directories
    -c	Cumulative total
    -d N	Only depth < N (--max-depth=N)
    -H	Follow symlinks on cmdline
    -L	Follow all symlinks
    -l	Disable hardlink filter
    -s	Only total size of each argument
    -x	Don't leave this filesystem
*/

#define FOR_du
#include "toys.h"
#include <fnmatch.h>

GLOBALS(
  long d;
  char *B;
  struct arg_list *exclude;

  unsigned long depth, total;
  dev_t st_dev;
  void *inodes;
  unsigned long long unit;
  char suffix[4];
)

typedef struct node_size {
  struct dirtree *node;
  long size;
} node_size;

// Print the size and name, given size in bytes
static void print(long long size, struct dirtree *node)
{
  char *name = "total";

  if (TT.depth > TT.d) return;

  // (dialectsh: --inodes counts entries, -B/--block-size sets the unit)
  if (FLAG(X7E)) printf("%llu", size);
  else if (FLAG(h)) {
    human_readable(toybuf, size, 0);
    printf("%s", toybuf);
  } else if (TT.unit)
    printf("%llu%s", size/TT.unit+!!(size%TT.unit), TT.suffix);
  else {
    int bits = 10;

    if (FLAG(K)) bits = 9;
    else if (FLAG(m)) bits = 20;

    if (FLAG(b) && bits == 10 && !FLAG(k)) printf("%llu", size);
    else printf("%llu", (size>>bits)+!!(size&((1<<bits)-1)));
  }
  if (node) name = dirtree_path(node, NULL);
  xprintf("\t%s%c", name, FLAG(0) ? 0 : '\n');
  if (node) free(name);
}

// Return whether or not we've seen this inode+dev, adding it to the list if
// we haven't.
static int seen_inode(void **list, struct stat *st)
{
  if (!st) llist_traverse(st, free);

  // Skipping dir nodes isn't _quite_ right. They're not hardlinked, but could
  // be bind mounted. Still, it's more efficient and the archivers can't use
  // hardlinked directory info anyway. (Note that we don't catch bind mounted
  // _files_ because it doesn't change st_nlink.)
  // (dialectsh: with -L every file counts once, however many symlinks lead
  // to it, as in GNU du)
  else if (!S_ISDIR(st->st_mode) && (st->st_nlink > 1 || FLAG(L))) {
    struct inode_list {
      struct inode_list *next;
      struct dev_ino di;
    } *new;

    for (new = *list; new; new = new->next)
      if(same_dev_ino(st, &new->di)) return 1;

    new = xzalloc(sizeof(*new));
    new->di.ino = st->st_ino;
    new->di.dev = st->st_dev;
    new->next = *list;
    *list = new;
  }

  return 0;
}

// dirtree callback, compute/display size of node
static int do_du(struct dirtree *node)
{
  unsigned long blocks, again = node->again&DIRTREE_COMEAGAIN;

  if (!node->parent) TT.st_dev = node->st.st_dev;
  else if (!dirtree_notdotdot(node)) return 0;

  // detect swiching filesystems
  if (FLAG(x) && TT.st_dev != node->st.st_dev) return 0;

  // (dialectsh: --exclude=PATTERN leaves out what matches by name)
  if (node->parent && TT.exclude) {
    struct arg_list *al;

    for (al = TT.exclude; al; al = al->next)
      if (!fnmatch(al->arg, node->name, 0)) return 0;
  }

  // (dialectsh: a symlink that -L or -H should follow but cannot is an
  // error, as in GNU du, not a size of 0)
  if ((FLAG(L) || (FLAG(H) && !node->parent)) && S_ISLNK(node->st.st_mode)) {
    char *path = dirtree_path(node, 0);

    fflush(stdout);
    error_msg("cannot access '%s'", path);
    free(path);
    return 0;
  }

  // Don't loop endlessly on recursive directory symlink
  if (FLAG(L)) {
    struct dirtree *try = node;

    while ((try = try->parent)) if (same_file(&node->st, &try->st)) return 0;
  }

  // Don't count hard links twice
  if (!FLAG(l) && !again)
    if (seen_inode(&TT.inodes, &node->st)) return 0;

  // Collect child info before printing directory size
  if (S_ISDIR(node->st.st_mode)) {
    if (!again) {
      TT.depth++;
      // (dialectsh: one that cannot be read has its line too, as in GNU du)
      return DIRTREE_COMEAGAIN|DIRTREE_FAILAGAIN|DIRTREE_SYMFOLLOW*FLAG(L);
    } else TT.depth--;
  }

  // Modern compilers' optimizers are insane and think signed overflow
  // behaves differently than unsigned overflow. Sigh. Big hammer.
  // (dialectsh: -b, the apparent size, counts nothing for a directory
  // itself, as GNU du 9 does)
  // (dialectsh: --apparent-size as -b, in the unit asked for; --inodes
  // counts one for each entry; -S leaves a subdirectory out of its parent)
  if (FLAG(X7E)) blocks = 1;
  else blocks = (FLAG(b)||FLAG(X7F)) ? (S_ISDIR(node->st.st_mode) ? 0 : node->st.st_size)
    : node->st.st_blocks;
  blocks += (unsigned long)node->extra;
  node->extra = blocks;
  if (node->parent) {
    if (!FLAG(S) || !S_ISDIR(node->st.st_mode))
      node->parent->extra = (unsigned long)node->parent->extra+blocks;
  } else TT.total += node->extra;

  if (FLAG(a) || !node->parent || (S_ISDIR(node->st.st_mode) && !FLAG(s))) {
    blocks = node->extra;
    print((FLAG(b)||FLAG(X7F)||FLAG(X7E)) ? blocks : blocks*512LL, node);
  }

  return 0;
}

void du_main(void)
{
  char *noargs[] = {".", 0}, **args;

  // dialectsh: -s with -a is refused as coreutils does
  if (FLAG(s) && FLAG(a)) {
    error_msg("cannot both summarize and show all entries\n"
      "Try 'du --help' for more information.");
    return;
  }

  // (dialectsh: GNU's block sizes: N with K M G T P E, KiB or KB)
  if (FLAG(B)) {
    char *s = TT.B, *e;
    int i;

    TT.unit = isdigit(*s) ? strtoull(s, &e, 10) : (e = s, 1);
    if (*e) {
      if ((i = stridx("KMGTPE", toupper(*e))) < 0) error_exit("invalid --block-size argument '%s'", TT.B);
      e++;
      while (i-- >= 0) TT.unit *= (*e == 'B') ? 1000 : 1024;
      // (a unit without a number is printed after each size: -BK 1954K,
      // -BKB 2000kB, -BMiB 2MiB, as GNU)
      if (!isdigit(*s)) {
        TT.suffix[0] = (*e == 'B' && toupper(e[-1]) == 'K') ? 'k' : toupper(e[-1]);
        strncpy(TT.suffix+1, *e == 'B' ? "B" : !strcmp(e, "iB") ? "iB" : "", 3);
      }
      if (*e == 'B' || !strcmp(e, "iB")) e += (*e == 'B') ? 1 : 2;
      if (*e) error_exit("invalid --block-size argument '%s'", TT.B);
    }
    if (!TT.unit) error_exit("invalid --block-size argument '%s'", TT.B);
  } else if (FLAG(b)) TT.unit = 1;
  else if (FLAG(X7F) && !FLAG(h) && !FLAG(m) && !FLAG(K)) TT.unit = 1024;

  // Loop over command line arguments, recursing through children
  for (args = toys.optc ? toys.optargs : noargs; *args; args++) {
    struct stat st;

    // (dialectsh: an operand that is not there, in GNU's words)
    if (lstat(*args, &st)) {
      perror_msg("cannot access '%s'", *args);
      continue;
    }
    dirtree_flagread(*args, DIRTREE_SYMFOLLOW*(FLAG(H)|FLAG(L)), do_du);
  }
  if (FLAG(c)) print((FLAG(b)||FLAG(X7F)||FLAG(X7E)) ? TT.total : TT.total*512, 0);

  if (CFG_TOYBOX_FREE) seen_inode(TT.inodes, 0);
}
