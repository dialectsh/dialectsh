/* dirtree.c - Functions for dealing with directory trees.
 *
 * Copyright 2007 Rob Landley <rob@landley.net>
 */

#include "toys.h"

int isdotdot(char *name)
{
  if (name[0]=='.' && (!name[1] || (name[1]=='.' && !name[2]))) return 1;

  return 0;
}

// Default callback, filters out "." and ".." except at top level.

int dirtree_notdotdot(struct dirtree *catch)
{
  // Should we skip "." and ".."?
  return (!catch->parent||!isdotdot(catch->name))
    *(DIRTREE_SAVE|DIRTREE_RECURSE);
}

// Create a dirtree node from a path, with stat and symlink info.
// (This doesn't open directory filehandles yet so as not to exhaust the
// filehandle space on large trees, dirtree_handle_callback() does that.)

// dialectsh: a walk diagnostic, the path quoted (or described) when the applet
// asks for it
static void dirtree_perror(char *a, char *b, char *c, int opening)
{
  int e = errno;
  char *s = xmprintf("%s%s%s", a, b, c), *q;

  if (toys.errquote) {
    q = toys.errquote(s, opening);
    errno = e;
    perror_msg_raw(q);
    free(q);
  } else {
    errno = e;
    perror_msg_raw(s);
  }
  free(s);
}

struct dirtree *dirtree_add_node(struct dirtree *parent, char *name, int flags)
{
  struct dirtree *dt = 0;
  struct stat st;
  int len = 0, linklen = 0, statless = 0;

  if (name) {
    // open code fd = because haven't got node to call dirtree_parentfd() on yet
    int fd = parent ? parent->dirfd : AT_FDCWD,
      sym = AT_SYMLINK_NOFOLLOW*!(flags&DIRTREE_SYMFOLLOW);

    // stat dangling symlinks
    if (fstatat(fd, name, &st, sym)) {
      // If we got ENOENT without NOFOLLOW, try again with NOFOLLOW.
      if (errno!=ENOENT || sym || fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW)) {
        if (flags&DIRTREE_STATLESS) statless++;
        else goto error;
      }
    }
    if (!statless && S_ISLNK(st.st_mode)) {
      // dialectsh: a link that cannot be read (/proc/N/exe of a kernel
      // thread, EACCES) is still there: its target is empty, not an error
      if (0>(linklen = readlinkat(fd, name, libbuf, 4095))) linklen = 0;
      libbuf[linklen++]=0;
    }
    len = strlen(name);
  }

  // Allocate/populate return structure
  dt = xmalloc((len = sizeof(struct dirtree)+len+1)+linklen);
  memset(dt, 0, sizeof(struct dirtree));
  dt->parent = parent;
  if (statless) dt->again = DIRTREE_STATLESS;
  else memcpy(&dt->st, &st, sizeof(struct stat));
  if (name) strcpy(dt->name, name);
  else *dt->name = 0, dt->st.st_mode = S_IFDIR;
  if (linklen) dt->symlink = memcpy(len+(char *)dt, libbuf, linklen);

  return dt;

error:
  if (!(flags&DIRTREE_SHUTUP) && !isdotdot(name)) {
    char *path = parent ? dirtree_path(parent, 0) : "";

    dirtree_perror(path, parent ? "/" : "", name, 0);
    if (parent) free(path);
  }
  // (dialectsh: "." and ".." are no entries of it: nothing is missing without
  // them, as of an empty directory without the right to search it)
  if (parent && !(name && isdotdot(name))) parent->symlink = (char *)1;
  free(dt);

  return 0;
}

// Return path to this node.

// Initial call can pass in NULL to plen, or point to an int initialized to 0
// to return the length of the path, or a value greater than 0 to allocate
// extra space if you want to append your own text to the string.

char *dirtree_path(struct dirtree *node, int *plen)
{
  struct dirtree *nn;
  char *path;
  int ii, ll, len;

  ll = len = plen ? *plen : 0;
  if (!node->parent)
    return strcpy(xmalloc(strlen(node->name)+ll+1), node->name);
  for (nn = node; nn; nn = nn->parent)
    if ((ii = strlen(nn->name))) len += ii+1-(nn->name[ii-1]=='/');
  if (plen) *plen = len;
  path = xmalloc(len)+len-ll;
  for (nn = node; nn; nn = nn->parent) if ((len = strlen(nn->name))) {
    *--path = '/'*(nn != node);
    if (nn->name[len-1]=='/') len--;
    memcpy(path -= len, nn->name, len);
  }

  return path;
}

int dirtree_parentfd(struct dirtree *node)
{
  return node->parent ? node->parent->dirfd : AT_FDCWD;
}

// dialectsh: a walk keeps at most DIRTREE_FDKEEP directory descriptors open
// below its top, however deep the tree (upstream kept two per level, so a
// tree deeper than the descriptor limit failed with "Too many open files").
// Each directory is read whole and its stream closed before its entries are
// handled. Opening a directory closes the one DIRTREE_FDKEEP levels above it
// (never the top), and the way back up opens that one again: with ".." from
// its child, or (a followed link, whose ".." is elsewhere) by name from the
// nearest open ancestor. Every open is checked against the device and inode
// the directory had: one replaced or moved during the walk is not entered,
// and one that cannot be found again ends the walk with an error, so rm -r
// never strays out of the tree it was given. Never chdir: threads share it.

#define DIRTREE_FDKEEP 16

static int dirtree_isat(int fd, dev_t dev, ino_t ino)
{
  struct stat st;

  return !fstat(fd, &st) && st.st_dev == dev && st.st_ino == ino;
}

// Open a directory of node's from at, if it is still the one with dev/ino
// (ino 0: not checked). -1 with errno, -2: something else is there now.
static int dirtree_openat(int at, char *name, dev_t dev, ino_t ino)
{
  int fd = openat(at, name, O_RDONLY|O_DIRECTORY|O_CLOEXEC), e;

  if (fd >= 0 && ino && !dirtree_isat(fd, dev, ino)) {
    e = errno;
    close(fd);
    errno = e;
    fd = -2;
  }

  return fd;
}

// Open node's directory again after a deeper level closed it; childfd is an
// open child's or -1. The same directory or -1.
static int dirtree_reopen(struct dirtree *node, int childfd)
{
  struct dirtree *a, **way;
  int fd, at, n, i;

  if (childfd >= 0) {
    if ((fd = dirtree_openat(childfd, "..", node->fdev, node->fino)) >= 0)
      return fd;
  }
  // By name from the nearest open ancestor (the top is never closed, so
  // there is one), down one level at a time: a loop, not a recursion, since
  // the closed ancestors of a followed link can be thousands of levels deep
  // and the walk has used most of the stack by then.
  for (n = 1, a = node->parent; a->dirfd == DIRTREE_CLOSED; a = a->parent) n++;
  way = xmalloc(n*sizeof(*way));
  for (i = n, a = node; i--; a = a->parent) way[i] = a;
  at = a->dirfd;
  for (i = 0; i < n; i++) {
    fd = dirtree_openat(at, way[i]->name, way[i]->fdev, way[i]->fino);
    if (i) close(at);
    if (fd < 0) break;
    at = fd;
  }
  free(way);

  return fd < 0 ? -1 : fd;
}

// The walk is about to read node's entries: its parent's descriptor too.
static int dirtree_parentopen(struct dirtree *node)
{
  struct dirtree *pp = node->parent;
  int fd;

  if (!pp || pp->dirfd != DIRTREE_CLOSED) return 0;
  if ((fd = dirtree_reopen(pp, node->dirfd)) < 0) {
    char *path = dirtree_path(pp, 0);

    error_msg("%s: directory moved during the walk", path);
    free(path);

    return -1;
  }
  pp->dirfd = fd;

  return 0;
}

// Close the descriptor DIRTREE_FDKEEP levels above node, unless it is the
// top's or one the walk did not open.
static void dirtree_trim(struct dirtree *node)
{
  int i;

  for (i = 0; node && i < DIRTREE_FDKEEP; i++) node = node->parent;
  if (node && node->parent && node->fino && node->dirfd >= 0) {
    close(node->dirfd);
    node->dirfd = DIRTREE_CLOSED;
  }
}

size_t vp_stackleft(void);

static int dirtree_walk(struct dirtree *node,
  int (*callback)(struct dirtree *node), int flags);

// Handle callback for a node in the tree. Returns saved node(s) if
// callback returns DIRTREE_SAVE, otherwise frees consumed nodes and
// returns NULL. If !callback return top node unchanged.
// If !new return DIRTREE_ABORTVAL

static struct dirtree *dirtree_handle_callback(struct dirtree *new,
  int (*callback)(struct dirtree *node))
{
  int flags, df = DIRTREE_RECURSE|DIRTREE_COMEAGAIN|DIRTREE_BREADTH,
      fd = AT_FDCWD;

  if (!new) return DIRTREE_ABORTVAL;
  if (!callback) return new;
  flags = callback(new);

  if (S_ISDIR(new->st.st_mode) && (flags & df)) {
    struct stat st;

    // dialectsh: about 300 bytes of stack per level; a tree deeper than the
    // stack allows is an error, not a crash
    if (vp_stackleft() < 262144) {
      char *path = dirtree_path(new, 0);

      error_msg("%s: directory tree too deep", path);
      free(path);

      return DIRTREE_ABORTVAL;
    }
    if (*new->name) {
      fd = dirtree_openat(dirtree_parentfd(new), new->name,
        new->st.st_dev, (new->again&DIRTREE_STATLESS) ? 0 : new->st.st_ino);
      if (fd == -2) {
        char *path = dirtree_path(new, 0);

        error_msg("%s: directory replaced during the walk, not entered", path);
        free(path);
        fd = -1;
        errno = 0;
        flags |= DIRTREE_SHUTUP;
      } else if (fd >= 0 && !fstat(fd, &st)) {
        new->fdev = st.st_dev;
        new->fino = st.st_ino;
        dirtree_trim(new);
      }
    }
    new->dirfd = fd;
    if (flags&DIRTREE_BREADTH) {
      new->again |= DIRTREE_BREADTH;
      if ((DIRTREE_ABORT & dirtree_walk(new, 0, flags)) ||
          (DIRTREE_ABORT & (flags = callback(new)))) {
        if (new->dirfd >= 0 && *new->name) close(new->dirfd);
        new->dirfd = -1;
        return DIRTREE_ABORTVAL;
      }
    }
    flags = dirtree_walk(new, callback, flags);
    if (new->dirfd >= 0 && *new->name) close(new->dirfd);
    new->dirfd = -1;
  }

  // Free node that didn't request saving and has no saved children.
  if (!new->child && !(flags & DIRTREE_SAVE)) {
    free(new);
    new = 0;
  }

  return (flags & DIRTREE_ABORT)==DIRTREE_ABORT ? DIRTREE_ABORTVAL : new;
}

// One entry read ahead: its d_type, then its name and a NUL.
struct dirtree_ents {
  char *buf;
  size_t len, cap;
};

static void dirtree_addent(struct dirtree_ents *ee, struct dirent *entry)
{
  size_t n = strlen(entry->d_name)+2;

  if (ee->len+n > ee->cap) {
    ee->cap = (ee->cap ? 2*ee->cap : 4096) + n;
    ee->buf = xrealloc(ee->buf, ee->cap);
  }
  ee->buf[ee->len] = entry->d_type;
  memcpy(ee->buf+ee->len+1, entry->d_name, n-1);
  ee->len += n;
}

// Read node's directory (node->dirfd, which the walk may close and open
// again, so node->dirfd is current when it returns) and handle its entries.

static int dirtree_walk(struct dirtree *node,
  int (*callback)(struct dirtree *node), int flags)
{
  struct dirtree *new = 0, *next, **ddt = &(node->child);
  struct dirtree_ents ee = {0};
  struct dirent *entry;
  DIR *dir = 0;
  size_t at;
  int fd;

  // fdopendir() doesn't support AT_FDCWD, closedir() closes fd from opendir()
  if (AT_FDCWD == node->dirfd) dir = opendir(".");
  else if (node->dirfd >= 0) {
    if ((fd = fcntl(node->dirfd, F_DUPFD_CLOEXEC, 0)) >= 0
        && !(dir = fdopendir(fd))) close(fd);
  }

  if (!dir) {
unread:
    if (!(flags & DIRTREE_SHUTUP)) {
      char *path = dirtree_path(node, 0);

      dirtree_perror(path, "", "", 1);
      free(path);
    }
    if (callback && (flags & DIRTREE_COMEAGAIN) && (flags & DIRTREE_FAILAGAIN)) {
      node->again |= DIRTREE_COMEAGAIN;
      // (as after an entry that failed: what is in it is not complete)
      node->symlink = (char *)1;
      callback(node);
    }
    goto done;
  }

  // Iterate through stored entries, if any
  if (callback && *ddt) {
    closedir(dir);
    dir = 0;
    while (*ddt) {
      next = (*ddt)->next;
      if (!(new = dirtree_handle_callback(*ddt, callback))) *ddt = next;
      else if (new == DIRTREE_ABORTVAL) goto done;
      else ddt = &new->next;
    }
  } else {
    while ((errno = 0, entry = readdir(dir))) {
      if ((flags&DIRTREE_PROC) && !isdigit(*entry->d_name)) continue;
      if ((flags&DIRTREE_BREADTH) && isdotdot(entry->d_name)) continue;
      dirtree_addent(&ee, entry);
    }
    // dialectsh: a listing that fails is an error as a failed open is, not the
    // end of the directory: a copy would lack files without a word
    fd = errno;
    closedir(dir);
    dir = 0;
    errno = fd;
    if (errno) goto unread;
    for (at = 0; at < ee.len; at += strlen(ee.buf+at+1)+2) {
      if (!(new = dirtree_add_node(node, ee.buf+at+1, flags))) continue;
      if ((flags&DIRTREE_SYMFOLLOW) && ee.buf[at]==DT_LNK
        && !S_ISLNK(new->st.st_mode)) new->again |= DIRTREE_SYMFOLLOW;
      if (!new->st.st_blksize && !new->st.st_mode)
        new->st.st_mode = (unsigned char)ee.buf[at]<<12;
      new = dirtree_handle_callback(new, callback);
      if (new == DIRTREE_ABORTVAL) goto done;
      if (new) {
        *ddt = new;
        ddt = &((*ddt)->next);
        if (flags&DIRTREE_BREADTH) node->extra++;
      }
    }
  }

  // node's own descriptor is open again (its last deep child saw to it)
  if (dirtree_parentopen(node)) {
    new = DIRTREE_ABORTVAL;
    goto done;
  }

  if (callback && (flags & DIRTREE_COMEAGAIN)) {
    node->again |= DIRTREE_COMEAGAIN;
    flags = callback(node);
  }

done:
  free(ee.buf);

  return (new == DIRTREE_ABORTVAL) ? DIRTREE_ABORT : flags;
}

// Recursively read/process children of directory node, filtering through
// callback(). The caller keeps dirfd and closes it.

int dirtree_recurse(struct dirtree *node,
          int (*callback)(struct dirtree *node), int dirfd, int flags)
{
  node->dirfd = dirfd;
  flags = dirtree_walk(node, callback, flags);
  if (node->dirfd >= 0 && node->dirfd != dirfd) close(node->dirfd);
  node->dirfd = -1;

  return flags;
}

// Create dirtree from path, using callback to filter nodes. If !callback
// return just the top node. Use dirtree_notdotdot callback to allocate a
// tree of struct dirtree nodes and return pointer to root node for later
// processing.
// Returns DIRTREE_ABORTVAL if path didn't exist (use DIRTREE_SHUTUP to handle
// error message yourself).

struct dirtree *dirtree_flagread(char *path, int flags,
  int (*callback)(struct dirtree *node))
{
  return dirtree_handle_callback(dirtree_add_node(0, path, flags), callback);
}

// Common case
struct dirtree *dirtree_read(char *path, int (*callback)(struct dirtree *node))
{
  return dirtree_flagread(path, 0, callback);
}

// dialectsh: the same for name in the directory at, called dir in messages: the
// node above the first one is ours, and the walk does not close it
struct dirtree *dirtree_readat(int at, char *dir, char *name,
  int (*callback)(struct dirtree *node))
{
  struct dirtree *top = xzalloc(sizeof(*top)+strlen(dir)+1), *root;

  top->dirfd = at;
  strcpy(top->name, dir);
  root = dirtree_add_node(top, name, 0);
  if (root) root = dirtree_handle_callback(root, callback);
  free(top);

  return root;
}
