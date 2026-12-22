/* chgrp.c - Change user and group ownership
 *
 * Copyright 2012 Georgi Chorbadzhiyski <georgi@unixsol.org>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/chown.html
 * See http://opengroup.org/onlinepubs/9699919799/utilities/chgrp.html

USE_CHGRP(NEWTOY(chgrp, "<1\377(reference):c(changes)h(no-dereference)PLHR(recursive)f(silent)(quiet)v(verbose)[-HLP]", TOYFLAG_BIN|TOYFLAG_GNUOPTS))
USE_CHOWN(OLDTOY(chown, chgrp, TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config CHGRP
  bool "chgrp"
  default y
  help
    usage: chgrp/chown [-RHLP] [-fvh] GROUP FILE...

    Change group of one or more files.

    -f	Suppress most error messages
    -h	Change symlinks instead of what they point to
    -R	Recurse into subdirectories (implies -h)
    -H	With -R change target of symlink, follow command line symlinks
    -L	With -R change target of symlink, follow all symlinks
    -P	With -R change symlink, do not follow symlinks (default)
    -v	Verbose

config CHOWN
  bool "chown"
  default y
  help
    see: chgrp
*/

#define FOR_chgrp
#define FORCE_FLAGS
#include "toys.h"

GLOBALS(
  char *ref;

  uid_t owner;
  gid_t group;
  char *owner_name, *group_name;
  int symfollow;
)

// dialectsh: an owner as GNU's -v/-c tell it: user, user:group or :group
static char *chgrp_spec(char *buf, uid_t u, gid_t g)
{
  int ischown = toys.which->name[2] == 'o';
  char *gn = (g != -1) ? getgroupname(g) : 0;

  if (!ischown) sprintf(buf, "%.64s", gn ? gn : "");
  else if (u != -1) sprintf(buf, "%.64s%s%.64s", getusername(u), gn ? ":" : "", gn ? gn : "");
  else sprintf(buf, ":%.64s", gn ? gn : "");

  return buf;
}

static int do_chgrp(struct dirtree *node)
{
  int fd, ret;

  // Depth first search
  if (!dirtree_notdotdot(node)) return 0;
  if (FLAG(R) && !(node->again&DIRTREE_COMEAGAIN) && S_ISDIR(node->st.st_mode))
    return DIRTREE_COMEAGAIN|DIRTREE_SYMFOLLOW*FLAG(L);

  fd = dirtree_parentfd(node);
  ret = fchownat(fd, node->name, TT.owner, TT.group,
    AT_SYMLINK_NOFOLLOW*(!(FLAG(L)|FLAG(H)) && (FLAG(h)|FLAG(R))));

  // dialectsh: GNU's -v/-c lines and error words
  if (ret || FLAG(v) || FLAG(c)) {
    char *path = dirtree_path(node, 0), *what = toys.which->name[2]=='o' ? "ownership" : "group",
      old[140], new[140];
    uid_t u = TT.owner;
    gid_t g = TT.group;
    int same = (u == -1 || u == node->st.st_uid) && (g == -1 || g == node->st.st_gid);

    if (toys.which->name[2]=='o' && u == -1 && g == -1) u = node->st.st_uid;
    chgrp_spec(new, u, g);
    chgrp_spec(old, u == -1 ? -1 : node->st.st_uid, g == -1 ? -1 : node->st.st_gid);
    if (ret == -1) {
      if (!FLAG(f)) perror_msg("changing %s of '%s'", what, path);
      if (FLAG(v)) xprintf("failed to change %s of '%s' from %s to %s\n", what, path, old, new);
    } else if (same) {
      if (FLAG(v)) xprintf("%s of '%s' retained as %s\n", what, path, new);
    } else if (FLAG(v) || FLAG(c))
      xprintf("changed %s of '%s' from %s to %s\n", what, path, old, new);
    free(path);
  }
  // dialectsh: status 1, as coreutils (255 made xargs stop the batch)
  if (ret) toys.exitval = 1;

  return 0;
}

void chgrp_main(void)
{
  int ischown = toys.which->name[2] == 'o';
  char **s, *own;

  TT.owner = TT.group = -1;
  TT.owner_name = TT.group_name = "";

  // dialectsh: --reference takes the owner and group of a file, and the
  // operands are all files
  if (FLAG(X7F)) {
    struct stat st;

    if (stat(TT.ref, &st)) perror_exit("failed to get attributes of '%s'", TT.ref);
    if (ischown) TT.owner = st.st_uid;
    TT.group = st.st_gid;
    own = 0;
    toys.optargs--;
  } else if (toys.optc < 2) {
    if (!toys.optc) help_exit("missing operand");
    help_exit("missing operand after '%s'", *toys.optargs);
  } else if (ischown) {
    char *grp;

    own = xstrdup(*toys.optargs);
    if ((grp = strchr(own, ':')) || (grp = strchr(own, '.'))) {
      *(grp++) = 0;
      TT.group_name = grp;
    }
    if (*own) TT.owner = xgetuid(TT.owner_name = own);
  } else TT.group_name = *toys.optargs;

  if (!FLAG(X7F) && TT.group_name && *TT.group_name)
    TT.group = xgetgid(TT.group_name);

  // (dialectsh: an operand that is not there is told as GNU chown tells it)
  for (s=toys.optargs+1; *s; s++) {
    struct stat st;

    if (lstat(*s, &st)) perror_msg("cannot access '%s'", *s);
    else dirtree_flagread(*s, DIRTREE_SYMFOLLOW*(FLAG(H)|FLAG(L)), do_chgrp);
  }

  if (CFG_TOYBOX_FREE && ischown) free(own);
}
