/* Copyright 2008 Rob Landley <rob@landley.net>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/cp.html
 * And http://opengroup.org/onlinepubs/9699919799/utilities/mv.html
 * And http://refspecs.linuxfoundation.org/LSB_5.0.0/LSB-Core-generic/LSB-Core-generic.html#INSTALL
 *
 * Posix says "cp -Rf dir file" shouldn't delete file, but our -f does.
 *
 * Deviations from posix: -adlnrsvF, --preserve... about half the
 * functionality in this cp isn't in posix. Posix is stuck in the 1970's.
 *
 * TODO: --preserve=links
 * TODO: what's this _CP_mode system.posix_acl_ business? We chmod()?

// options shared between mv/cp must be in same order (right to left)
// for FLAG macros to work out right in shared infrastructure.

USE_CP(NEWTOY(cp, "<1(preserve):;D(parents)RHLPprudaslv(verbose)nF(remove-destination)fit:T[-HLPd][-ni][+Rr]", TOYFLAG_BIN))
USE_MV(NEWTOY(mv, "<1x(swap)v(verbose)nF(remove-destination)fit:T[-nif]", TOYFLAG_BIN))
USE_INSTALL(NEWTOY(install, "<1cdDp(preserve-timestamps)svt:m:o:g:", TOYFLAG_USR|TOYFLAG_BIN))

config CP
  bool "cp"
  default y
  help
    usage: cp [-aDdFfHiLlnPpRrsTuv] [--preserve=motcxa] [-t TARGET] SOURCE... [DEST]

    Copy files from SOURCE to DEST.  If more than one SOURCE, DEST must
    be a directory.

    -a	Like -dpr, also preserve hard links and extended attributes
    -D	Create leading dirs under DEST (--parents)
    -d	Don't dereference symlinks
    -F	Remove DEST before overwriting it (--remove-destination)
    -f	Delete destination files we can't write to
    -H	Follow symlinks listed on command line
    -i	Interactive, prompt before overwriting existing DEST
    -L	Follow all symlinks
    -l	Hard link instead of copy
    -n	Keep existing files even with --remove-destination
    -P	Do not follow symlinks
    -p	Preserve timestamps, ownership, and mode
    -R	Recurse into subdirectories (DEST must be a directory)
    -r	Synonym for -R
    -s	Make a symlink (absolute SOURCE needed for links outside this directory)
    -T	DEST always treated as file, max 2 arguments
    -t	Copy to TARGET dir (no DEST)
    -u	Copy only newer files, checking before an interactive prompt
    -v	Verbose

    Arguments to --preserve are the first letter(s) of:

            mode - permissions (ignore umask for rwx, copy suid and sticky bit)
       ownership - user and group
      timestamps - file creation, modification, and access times.
         context - security context
           xattr - extended attributes
             all - all of the above

config MV
  bool "mv"
  default y
  help
    usage: mv [-FfinTvx] [-t TARGET] SOURCE... [DEST]

    -F	Delete any existing DEST first (--remove-destination)
    -f	Force replacement (last of -f, -i, -n wins)
    -i	Interactive, prompt before overwriting existing DEST
    -n	No clobber (don't overwrite DEST)
    -t	Move to TARGET dir (no DEST)
    -T	DEST always treated as file, max 2 arguments
    -v	Verbose
    -x	Atomically exchange source/dest (--swap)

config INSTALL
  bool "install"
  default y
  help
    usage: install [-dDpsv] [-o USER] [-g GROUP] [-m MODE] [-t TARGET] [SOURCE...] [DEST]

    Copy files and set attributes.
    Stage each file beside its destination and replace it only on success.

    -d	Act like mkdir -p
    -D	Create leading directories for DEST
    -g	Make copy belong to GROUP
    -m	Set permissions to MODE (symbolic modes start at 0)
    -o	Make copy belong to USER
    -p	Preserve timestamps
    -s	Call "strip -p"
    -t	Copy files to TARGET dir (no DEST)
    -v	Verbose
*/

#define FORCE_FLAGS
#define FOR_cp
#include "toys.h"

GLOBALS(
  union {
    // install's options
    struct {
      char *g, *o, *m, *t;
      int flags;
    } i;
    // cp's options
    struct {
      char *t, *preserve;
    } c;
  };

  char *destname;
  struct stat top;
  int (*callback)(struct dirtree *try);
  uid_t uid;
  gid_t gid;
  int pflags, xloud, nlinks, wrote;
  struct cp_id {
    dev_t dev;
    ino_t ino;
  } *written;
  struct cp_link {
    struct cp_id src, dst;
    char *dest;
  } *links;
)

struct cp_preserve {
  char *name;
} static const cp_preserve[] = TAGGED_ARRAY(CP,
  {"mode"}, {"ownership"}, {"timestamps"}, {"context"}, {"xattr"}, {"links"},
);

// dialectsh: the destination path of a node (the source path with the
// operand replaced by the destination)
static char *cp_destpath(struct dirtree *try)
{
  struct dirtree *top = try;
  char *s, *d;

  if (!try->parent) return xstrdup(TT.destname);
  while (top->parent) top = top->parent;
  s = dirtree_path(try, 0);
  d = xmprintf("%s%s", TT.destname, s+strlen(top->name));
  free(s);

  return d;
}

// dialectsh: copy a file with holes (fewer blocks than its size) as a file
// with holes, as GNU cp --sparse=auto: only the data extents are copied.
// Returns as sendfile_len(), or -3 when the filesystem can't tell holes.
static long long cp_sparse(int fdin, int fdout, off_t size)
{
  off_t at = 0, data, hole;
  long long len;
  struct stat st;

  if (fstat(fdout, &st) || !S_ISREG(st.st_mode)) return -3;

  while (at < size) {
    if ((data = lseek(fdin, at, SEEK_DATA)) < 0) {
      if (errno == ENXIO) break;
      return at ? -2 : -3;
    }
    if ((hole = lseek(fdin, data, SEEK_HOLE)) < 0) return at ? -2 : -3;
    if (hole > size) hole = size;
    if (lseek(fdin, data, SEEK_SET) < 0 || lseek(fdout, data, SEEK_SET) < 0)
      return -1;
    if ((len = sendfile_len(fdin, fdout, hole-data, 0)) < 0) return len;
    if (len != hole-data) break;
    at = hole;
  }
  if (ftruncate(fdout, size)) return -1;

  return size;
}

void cp_xattr(int fdin, int fdout, char *file)
{
  ssize_t listlen, len;
  char *name, *value, *list;

  // dialectsh: POSIX ACLs (system.posix_acl_*) go with the mode, as
  // coreutils cp -p copies them
  if (!(TT.pflags&(_CP_xattr|_CP_context|_CP_mode))) return;
  if (fdin<0 || fdout<0) return;
  if ((listlen = xattr_flist(fdin, 0, 0))<1) return;

  list = xmalloc(listlen);
  xattr_flist(fdin, list, listlen);
  for (name = list; name-list < listlen; name += strlen(name)+1) {
    // context copies security, xattr copies everything else
    if (!strncmp(name, "system.posix_acl_", 17)) len = _CP_mode;
    else len = strncmp(name, "security.", 9) ? _CP_xattr : _CP_context;
    if (!(TT.pflags&len)) continue;
    if ((len = xattr_fget(fdin, name, 0, 0))>0) {
      value = xmalloc(len);
      if (len == xattr_fget(fdin, name, value, len))
        // (dialectsh: told only when --preserve asked for them; cp -a and mv
        // copy what the destination takes, as GNU)
        if (xattr_fset(fdout, name, value, len, 0) && TT.xloud)
          perror_msg("%s setxattr(%s=%s)", file, name, value);
      free(value);
    }
  }
  free(list);
}

// Callback from dirtree_read() for each file/directory under a source dir.

// dialectsh: something at name in fd is removed or replaced, so a policy is
// asked about writing that name first (core/vp.c); nonzero: denied
static int cp_askat(int fd, char *name)
{
  struct stat st;

  return !fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW)
    && vp_askreplaceat(fd, name);
}

// dialectsh: compare the directories containing two operand names.
static int cp_parentstat(char *path, struct stat *st, int flags)
{
  char *copy = xstrdup(path);
  int rc = fstatat(AT_FDCWD, dirname(copy), st, flags);

  free(copy);
  return rc;
}

// Two names for one symlink can be distinct directory entries.
static int cp_distinct_entries(int from, char *src, int to, char *dest)
{
  struct stat a, b;

  if (strcmp(getbasename(src), getbasename(dest))) return 1;
  if (from==AT_FDCWD ? cp_parentstat(src, &a, 0) : fstat(from, &a)) return 0;
  if (to==AT_FDCWD ? cp_parentstat(dest, &b, 0) : fstat(to, &b)) return 0;
  return !same_file(&a, &b);
}

// Create the replacement exclusively beside the destination, then rename it.
static char *cp_tempname(char *dest)
{
  unsigned long long id;

  xgetrandom(&id, sizeof(id));
  return xmprintf("%.*s.cp-%llx", (int)(getbasename(dest)-dest), dest, id);
}

static int cp_confirm(char *dest)
{
  fprintf(stderr, "%s: overwrite '%s'", toys.which->name, dest);
  if (yesno(0)) return 1;
  toys.exitval = 1;

  return 0;
}

static int cp_matches(struct cp_id id, struct stat *st)
{
  return id.dev == st->st_dev && id.ino == st->st_ino;
}

static void cp_forget(int i)
{
  free(TT.links[i].dest);
  TT.links[i] = TT.links[--TT.nlinks];
}

// Index regular files written by command-line operands, including writes
// through symlinks. A later name can reach the same file.
static int cp_written(struct stat *st, int add)
{
  unsigned slots = 2u*toys.optc+1, h = st->st_ino%slots;

  for (; TT.written[h].ino; h = (h+1)%slots)
    if (cp_matches(TT.written[h], st)) return 1;
  if (add) TT.written[h] = (struct cp_id){st->st_dev, st->st_ino};

  return 0;
}

// dialectsh: as dirtree keeps its source directories (lib/dirtree.c), cp
// keeps at most CP_FDKEEP destination directories open: opening one closes
// the one CP_FDKEEP levels up (never the top's), and the way back up opens it
// again with ".." from its child, checked against its device and inode.
#define CP_FDKEEP 16

static void cp_trim(struct dirtree *try)
{
  int i;

  for (i = 0; try && i < CP_FDKEEP; i++) try = try->parent;
  if (try && try->parent && try->xino && try->extra >= 0) {
    close(try->extra);
    try->extra = DIRTREE_CLOSED;
  }
}

// Back in directory try (its destination open): its parent's destination too
static int cp_parentdest(struct dirtree *try)
{
  struct dirtree *pp = try->parent;
  struct stat st;
  int fd;

  if (!pp || pp->extra != DIRTREE_CLOSED) return 0;
  fd = try->extra < 0 ? -1
    : openat(try->extra, "..", O_RDONLY|O_DIRECTORY|O_CLOEXEC);
  if (fd >= 0 && !fstat(fd, &st) && st.st_dev == pp->xdev
      && st.st_ino == pp->xino) {
    pp->extra = fd;

    return 0;
  }
  if (fd >= 0) close(fd);
  error_msg("'%s': destination directory moved during the copy",
    pp->parent ? pp->name : TT.destname);

  return -1;
}

// traverses two directories in parallel: try->dirfd is source dir,
// try->extra is dest dir.

static int cp_node(struct dirtree *try)
{
  int fdout = -1, cfd = try->parent ? try->parent->extra : AT_FDCWD,
      save = DIRTREE_SAVE*(CFG_MV && *toys.which->name == 'm'), rc = 0, rr = 0,
      bad = 0, linked = 0, remember = 0,
      tfd = dirtree_parentfd(try);
  char *s = 0, *catch = try->parent ? try->name : TT.destname, *err = "%s",
    *temp = 0;
  struct stat cst;

  if (!dirtree_notdotdot(try)) return 0;

  // dialectsh: a followed directory link that leads back into the tree being
  // copied is reported and skipped; recursing into it never ends
  if (FLAG(L) && S_ISDIR(try->st.st_mode) && !(try->again&DIRTREE_COMEAGAIN)) {
    struct dirtree *up;

    for (up = try->parent; up; up = up->parent)
      if (same_file(&try->st, &up->st)) {
        error_msg("cannot copy cyclic symbolic link '%s'",
          s = dirtree_path(try, 0));
        free(s);

        return 0;
      }
  }

  // dialectsh: a link to be followed (-L, -H on an operand) that is still a
  // link here dangles (dirtree fell back to lstat): an error, as coreutils
  if (*toys.which->name == 'c' && S_ISLNK(try->st.st_mode)
      && (FLAG(L) || (FLAG(H) && !try->parent))) {
    errno = ENOENT;
    perror_msg("cannot stat '%s'", s = dirtree_path(try, 0));
    free(s);

    return 0;
  }

  // dialectsh: its source could not be opened or read (DIRTREE_FAILAGAIN):
  // only its destination is closed, which stayed open until the process ended
  if (S_ISDIR(try->st.st_mode) && (try->again&DIRTREE_COMEAGAIN)
      && try->dirfd == -1) {
    if (try->extra >= 0) close(try->extra);
    try->extra = -1;

    return 0;
  }
  // If returning from COMEAGAIN, jump straight to -p logic at end.
  if (S_ISDIR(try->st.st_mode) && (try->again&DIRTREE_COMEAGAIN)) {
    if (cp_parentdest(try)) {
      if (try->extra >= 0) close(try->extra);

      return DIRTREE_ABORT;
    }
    if (try->parent) cfd = try->parent->extra;
    fdout = try->extra;
    err = 0;

    // If mv child had a problem, free data and don't try to delete parent dir.
    if (try->child) {
      save = 0;
      llist_traverse(try->child, free);
    }

    cp_xattr(try->dirfd, try->extra, catch);
  } else {
    int special, remove_link;

    // -d is only the same as -r for symlinks, not for directories
    if (S_ISLNK(try->st.st_mode) && FLAG(d)) rr++;
    special = !S_ISREG(try->st.st_mode) && (try->parent||FLAG(a)||FLAG(P)||FLAG(r)||rr);

    // -n protects the entry even with --remove-destination. A normal copy
    // still has to report a dangling link it would write through.
    if (FLAG(n) && !S_ISDIR(try->st.st_mode)
        && !fstatat(cfd, catch, &cst, AT_SYMLINK_NOFOLLOW)) {
      if (S_ISLNK(cst.st_mode) && !save && !special && !FLAG(F) && !FLAG(l) && !FLAG(s)
          && fstatat(cfd, catch, &cst, 0) && errno == ENOENT) {
        error_msg("not writing through dangling symlink '%s'", s = cp_destpath(try));
        free(s);
      }
      return save;
    }

    // A relative symlink is interpreted from its parent, not the caller's
    // directory. Check before -f or -F can remove an existing destination.
    if (FLAG(s) && !S_ISDIR(try->st.st_mode)) {
      struct dirtree *top = try;
      struct stat cwd;

      while (top->parent) top = top->parent;
      if (*top->name != '/' && (stat(".", &cwd)
          || (try->parent ? fstat(cfd, &cst) : cp_parentstat(catch, &cst, 0))
          || !same_file(&cwd, &cst))) {
        error_msg("%s: can make relative symbolic links only in current directory",
          s = cp_destpath(try));
        free(s);
        return 0;
      }
    }

    // An existing hard link satisfies -l after the usual update and prompt checks.
    if (FLAG(l) && !S_ISDIR(try->st.st_mode)
        && !fstatat(cfd, catch, &cst, AT_SYMLINK_NOFOLLOW)
        && same_file(&cst, &try->st)) {
      if (FLAG(i) && !FLAG(u)) cp_confirm(catch);
      return 0;
    }

    // Hard linking operates on the entry. With --remove-destination keep
    // the identity check for a source reached through a link.
    remove_link = FLAG(F) ? S_ISREG(try->st.st_mode)
      && !fstatat(tfd, try->name, &cst, AT_SYMLINK_NOFOLLOW) && S_ISREG(cst.st_mode)
      : FLAG(l) && !S_ISDIR(try->st.st_mode);

    // Detect recursive copies via repeated top node (cp -R .. .) or
    // identical source/target (fun with hardlinks).
    if ((!remove_link && (!save || S_ISDIR(try->st.st_mode)) && same_file(&TT.top, &try->st)
         && (catch = TT.destname))
        || (!fstatat(cfd, catch, &cst, (save || remove_link) ? AT_SYMLINK_NOFOLLOW : 0)
            && same_file(&cst, &try->st)))
    {
      error_msg("'%s' is '%s'", catch, err = dirtree_path(try, 0));
      free(err);

      return save;
    }

    // dialectsh: a source symlink is the same file as the file it leads to,
    // as coreutils sees it: cp s a (s -> a) truncated a, cp -P s a replaced
    // it by a link to itself. cp -sf must also keep the file s leads to.
    if (S_ISLNK(try->st.st_mode)) {
      struct stat fst, lst;
      int fol = !fstatat(tfd, try->name, &fst, 0),
        aslink = try->parent || FLAG(a) || FLAG(P) || FLAG(r) || FLAG(s) || rr;

      if (!fstatat(cfd, catch, &lst, AT_SYMLINK_NOFOLLOW) && (aslink
          ? (same_file(&lst, &try->st)
              && !(FLAG(s) && cp_distinct_entries(tfd, try->name, cfd, catch)))
            || (fol && same_file(&lst, &fst))
          : fol && !fstatat(cfd, catch, &lst, 0) && same_file(&lst, &fst)))
      {
        char *d;

        if (FLAG(l)) {
          if (FLAG(i) && (!FLAG(u) || nanodiff(&try->st.st_mtim, &lst.st_mtim)<0))
            cp_confirm(catch);
          return 0;
        }
        d = cp_destpath(try);
        error_msg("'%s' and '%s' are the same file",
          s = dirtree_path(try, 0), d);
        free(s);
        free(d);

        return save;
      }
    }

    // Handle -inuvF
    if (!fstatat(cfd, catch, &cst, (save || FLAG(F) || FLAG(l) || FLAG(s) || special)
        ? AT_SYMLINK_NOFOLLOW : 0)
        && !S_ISDIR(cst.st_mode)) {
      if (S_ISDIR(try->st.st_mode))
        error_msg("dir at '%s'", s = dirtree_path(try, 0));
      // Check freshness before asking whether to replace the destination.
      else if (FLAG(n) || (FLAG(u) && nanodiff(&try->st.st_mtim, &cst.st_mtim)>=0))
        return save;
      else if (!try->parent && TT.written && !special && S_ISREG(cst.st_mode)
          && !((TT.pflags & _CP_links) && cst.st_nlink > 1) && cp_written(&cst, 0)) {
        error_msg("will not overwrite just-created '%s' with '%s'", catch, try->name);
        return save;
      } else if (FLAG(i) && !save) rc = cp_confirm(catch);
      else rc++;
      free(s);
      if (!rc) return save;
      // An in-place write can change the bytes without changing the inode.
      // Shared destinations are unlinked separately when preserving links.
      if (cst.st_nlink == 1) for (int i = 0; i < TT.nlinks; i++)
        if (cp_matches(TT.links[i].dst, &cst)) {
          cp_forget(i);
          break;
        }
      // For a content copy, defer removal until the source is open.
      if (FLAG(F) && (save || special || FLAG(l) || FLAG(s))
          && !(save && S_ISLNK(cst.st_mode))
          && (cp_askat(cfd, catch) || unlinkat(cfd, catch, 0))) {
        perror_msg("%s", catch);
        return save;
      }
    }

    // dialectsh: GNU's format, 'a' -> 'b' (mv copying across devices: copied),
    // a file inside a copied directory by its whole destination path (it was
    // its name alone)
    if (FLAG(v)) {
      struct dirtree *top = try;
      char *rel;

      while (top->parent) top = top->parent;
      rel = (s = dirtree_path(try, 0)) + strlen(top->name);
      printf("%s'%s' -> '%s%s%s'\n", *toys.which->name == 'm' ? "copied " : "",
             s, TT.destname, *rel == '/' || !*rel ? "" : "/", rel);
      free(s);
    }

    // Loop for -f retry after unlink
    do {
      int ii, fdin = -1;

      // directory, hardlink, symlink, mknod (char, block, fifo, socket), file

      // Copy directory

      if (S_ISDIR(try->st.st_mode)) {
        struct stat st2;

        if (!FLAG(a) && !FLAG(r) && !rr) {
          err = "Skipped dir '%s'";
          catch = try->name;
          break;
        }

        // Always make directory writeable to us, so we can create files in it.
        //
        // Yes, there's a race window between mkdir() and open() so it's
        // possible that -p can be made to chown a directory other than the one
        // we created. The closest we can do to closing this is make sure
        // that what we open _is_ a directory rather than something else.

        // A cross-device move can replace an empty directory, never merge
        // with one. Let rmdir check emptiness before moving any children.
        if (save && !fstatat(cfd, catch, &st2, AT_SYMLINK_NOFOLLOW)) {
          if (FLAG(n)) return save;
          if (cp_askat(cfd, catch) || unlinkat(cfd, catch, AT_REMOVEDIR)) break;
        }
        if (!mkdirat(cfd, catch, try->st.st_mode | 0200) || (!save && errno == EEXIST))
          if (-1 != (try->extra = openat(cfd, catch, O_NOFOLLOW)))
            if (!fstat(try->extra, &st2) && S_ISDIR(st2.st_mode)) {
              try->xdev = st2.st_dev;
              try->xino = st2.st_ino;
              cp_trim(try);

              return DIRTREE_COMEAGAIN | DIRTREE_FAILAGAIN
                | DIRTREE_SYMFOLLOW*FLAG(L);
            }

      // Hardlink

      } else if (FLAG(l)) {
        int flags = FLAG(L) || (FLAG(H) && !try->parent) ? AT_SYMLINK_FOLLOW : 0;

        if (!linkat(tfd, try->name, cfd, catch, flags)) err = 0;
        // Stage forced replacements too. Unlinking first loses the old
        // destination if the source cannot be linked on this filesystem.
        else if (errno == EEXIST && (FLAG(f) || ((TT.pflags & _CP_links)
            && !fstatat(cfd, catch, &cst, AT_SYMLINK_NOFOLLOW)
            && S_ISREG(cst.st_mode) && cst.st_nlink > 1))) {
          char *tmp = cp_tempname(catch);

          if (!cp_askat(cfd, catch) && !linkat(tfd, try->name, cfd, tmp, flags)) {
            if (!renameat(cfd, tmp, cfd, catch)) err = 0;
            else unlinkat(cfd, tmp, 0);
          }
          free(tmp);
        }
        break;

      // Relative targets have already been checked against the link parent.

      } else if (FLAG(s)) {
        char *s = dirtree_path(try, 0);

        if (!symlinkat(s, cfd, catch)) {
          err = 0;
          fdout = AT_FDCWD;
        }
        free(s);

      // Do something _other_ than copy contents of a file?
      } else if (special) {
        // make symlink, or make block/char/fifo/socket
        if (S_ISLNK(try->st.st_mode)
            ? readlinkat0(tfd, try->name, toybuf, sizeof(toybuf)) &&
              !cp_askat(cfd, catch) &&
              (!unlinkat(cfd, catch, 0) || ENOENT == errno) &&
              !symlinkat(toybuf, cfd, catch)
            : !mknodat(cfd, catch, try->st.st_mode, try->st.st_rdev))
        {
          err = 0;
          fdout = AT_FDCWD;
        }

      // Copy contents of file.
      } else {
        int flags = O_RDWR|O_CREAT|O_TRUNC;

        fdin = openat(tfd, try->name, O_RDONLY);
        if (fdin < 0 || fstat(fdin, &try->st)) {
          perror_msg("cannot open '%s'", s = dirtree_path(try, 0));
          free(s);
          if (fdin >= 0) close(fdin);
          return save;
        }
        if (S_ISDIR(try->st.st_mode)) {
          error_msg("omitting directory '%s'", s = dirtree_path(try, 0));
          free(s);
          close(fdin);
          return save;
        }

        // dialectsh: --preserve=links (cp -a, mv): a file met before under
        // another name is linked to its first copy (mv has removed the
        // names it moved, so the count it sees may have dropped to 1)
        if ((TT.pflags & _CP_links)
            && (try->st.st_nlink > 1 || (save && TT.nlinks))) {
          for (ii = 0; ii < TT.nlinks; ii++)
            if (cp_matches(TT.links[ii].src, &try->st)) {
              // A directory merge may have replaced the remembered name.
              if (!lstat(TT.links[ii].dest, &cst)
                  && cp_matches(TT.links[ii].dst, &cst)) break;
              cp_forget(ii--);
            }
          if (ii < TT.nlinks) {
            if (!linkat(AT_FDCWD, TT.links[ii].dest, cfd, catch, 0)
                || (errno == EEXIST && !cp_askat(cfd, catch)
                    && !unlinkat(cfd, catch, 0)
                    && !linkat(AT_FDCWD, TT.links[ii].dest, cfd, catch, 0)))
            {
              close(fdin);
              fdin = -1;
              err = 0;
              fdout = AT_FDCWD;
              linked++;
              break;
            }
          } else if (try->st.st_nlink > 1) remember = 1;
        }

        // dialectsh: a dangling symlink at the destination is not written
        // through (that made the file it names), as coreutils cp; mv,
        // install and --remove-destination replace it
        {
          struct stat lst;
          int exists = !fstatat(cfd, catch, &lst, AT_SYMLINK_NOFOLLOW),
            link = exists && S_ISLNK(lst.st_mode);

          // A move replaces the link itself, even when its target exists.
          if (save && link) {
            if (cp_askat(cfd, catch)) {
              close(fdin);
              break;
            }
            temp = cp_tempname(catch);
          } else if (FLAG(F) && exists) {
            if (cp_askat(cfd, catch) || unlinkat(cfd, catch, 0)) {
              close(fdin);
              break;
            }
            flags |= O_EXCL;
          } else if (link && fstatat(cfd, catch, &lst, 0) && errno == ENOENT) {
            char *d = cp_destpath(try);

            error_msg("not writing through dangling symlink '%s'", d);
            free(d);
            close(fdin);
            err = 0;
            break;
          }
        }
        // dialectsh: preserving links also separates a destination shared
        // with another name. Open the source before removing that entry.
        if (!temp && (TT.pflags & _CP_links) && !fstatat(cfd, catch, &cst, 0)
            && S_ISREG(cst.st_mode) && cst.st_nlink > 1) {
          if (cp_askat(cfd, catch) || unlinkat(cfd, catch, 0)) {
            close(fdin);
            break;
          }
          flags |= O_EXCL;
        }
        if (save) flags |= O_NOFOLLOW;
        fdout = temp ? openat(cfd, temp, O_RDWR|O_CREAT|O_EXCL, 0600)
                     : openat(cfd, catch, flags, try->st.st_mode);
        if (fdout >= 0) {
          // dialectsh: a failed read or write (EIO, ENOSPC) is told, and mv
          // then keeps the source and removes the partial copy
          long long got = -3;

          if (S_ISREG(try->st.st_mode) && try->st.st_blocks*512LL < try->st.st_size)
            got = cp_sparse(fdin, fdout, try->st.st_size);
          if (got == -3) got = sendfile_len(fdin, fdout, -1, 0);
          if ((bad = got < 0)) {
            int e = errno;
            char *d = cp_destpath(try);

            s = dirtree_path(try, 0);
            errno = e;
            if (got == -2) perror_msg("error reading '%s'", s);
            else perror_msg("error writing '%s'", d);
            free(s);
            free(d);
            s = 0;
          }
          err = 0;
        }

        cp_xattr(fdin, fdout, catch);
      }
      if (fdin != -1) close(fdin);
    } while (err && !temp && FLAG(f) && !FLAG(n) && !cp_askat(cfd, catch)
             && !unlinkat(cfd, catch, 0));
  }

  // Did we make a thing?
  if (fdout != -1) {
    // Inability to set --preserve isn't fatal, some require root access.

    // ownership
    // (dialectsh: not on a hard link to an earlier copy: its chown would
    // clear the set-id bits that copy was given)
    if ((TT.pflags & _CP_ownership) && !linked) {

      // permission bits already correct for mknod and don't apply to symlink
      // If we can't get a filehandle to the actual object, use racy functions
      if (fdout == AT_FDCWD)
        rc = fchownat(cfd, catch, try->st.st_uid, try->st.st_gid,
                      AT_SYMLINK_NOFOLLOW);
      else rc = fchown(fdout, try->st.st_uid, try->st.st_gid);
      if (rc && !geteuid()) {
        char *pp;

        perror_msg("chown '%s'", pp = dirtree_path(try, 0));
        free(pp);
      }
    }

    // timestamp
    if ((TT.pflags & _CP_timestamps) && !linked) {
      struct timespec times[] = {try->st.st_atim, try->st.st_mtim};

      if (fdout == AT_FDCWD) utimensat(cfd, catch, times, AT_SYMLINK_NOFOLLOW);
      else futimens(fdout, times);
    }

    // mode comes last because other syscalls can strip suid bit
    if (fdout != AT_FDCWD) {
      if (TT.pflags & _CP_mode) fchmod(fdout, try->st.st_mode);
      if (!try->parent && TT.written && !bad && !fstat(fdout, &cst)
          && S_ISREG(cst.st_mode)) cp_written(&cst, 1);
      xclose(fdout);
    }

    if (temp && !bad && renameat(cfd, temp, cfd, catch)) {
      perror_msg("%s", catch);
      bad = 1;
    }
    // Only a completed copy can supply the next hard link. On failure
    // the destination might still be the original symlink.
    if (remember && !bad && !fstatat(cfd, catch, &cst, AT_SYMLINK_NOFOLLOW)
        && S_ISREG(cst.st_mode)) {
      if (!(TT.nlinks&63))
        TT.links = xrealloc(TT.links, (TT.nlinks+64)*sizeof(*TT.links));
      TT.links[TT.nlinks].src = (struct cp_id){try->st.st_dev, try->st.st_ino};
      TT.links[TT.nlinks].dst = (struct cp_id){cst.st_dev, cst.st_ino};
      TT.links[TT.nlinks++].dest = cp_destpath(try);
    }
    if (bad) {
      if (save) unlinkat(cfd, temp ? temp : catch, 0);
    } else if (save)
      if (unlinkat(tfd, try->name, S_ISDIR(try->st.st_mode) ? AT_REMOVEDIR :0))
        err = "%s";
  }

  // dialectsh: remember only files written for a command-line operand.
  // Recursive copies can merge directories. A skipped copy claims no name.
  if (!try->parent && !S_ISDIR(try->st.st_mode) && !bad
      && (fdout != -1 || (FLAG(l) && !err))) TT.wrote = 1;

  free(temp);
  if (err) {
    if (catch == try->name) {
      s = dirtree_path(try, 0);
      while (try->parent) try = try->parent;
      catch = xmprintf("%s%s", TT.destname, s+strlen(try->name));
      free(s);
      s = catch;
    } else s = 0;
    perror_msg(err, catch);
    free(s);
  }

  // (a source mv kept: its directory is kept too)
  return bad && try->parent ? save : 0;
}

void cp_main(void)
{
  char *tt = *toys.which->name == 'i' ? TT.i.t : TT.c.t,
    *destname = tt ? : toys.optargs[--toys.optc];
  int i, destdir = !stat(destname, &TT.top);
  unsigned slots = 2u*toys.optc+1;
  char **seen = 0;

  if (!toys.optc) error_exit("Needs 2 arguments");
  if (!destdir && errno==ENOENT && FLAG(D)) {
    if (tt && mkpathat(AT_FDCWD, tt, 0777, MKPATHAT_MAKE|MKPATHAT_MKLAST))
      perror_exit("-t '%s'", tt);
    destdir = 1;
  } else {
    destdir = destdir && S_ISDIR(TT.top.st_mode);
    if (!destdir && (toys.optc>1 || FLAG(D) || tt))
      error_exit("'%s' not directory", destname);
  }

  if (FLAG(T)) {
    if (toys.optc>1) help_exit("Max 2 arguments");
    if (destdir) error_exit("'%s' is a directory", destname);
  }

  // Resolve ordinary source operands before type, identity and time checks.
  if (!FLAG(s) && !(FLAG(a) || FLAG(r) || FLAG(d) || FLAG(P) || FLAG(L)))
    toys.optflags |= FLAG_H;

  // (dialectsh: -a also keeps xattrs and hard links, as GNU cp -a; mv keeps
  // everything)
  if (FLAG(a)||FLAG(p)) TT.pflags |= _CP_mode|_CP_ownership|_CP_timestamps;
  if (FLAG(a)) TT.pflags |= _CP_xattr|_CP_links;

  // Not using comma_args() (yet?) because interpeting as letters.
  if (FLAG(preserve)) {
    char *pre = xstrdup(TT.c.preserve ? TT.c.preserve : "mot"), *s;

    if (comma_remove(pre, "all")) TT.pflags = ~0;
    TT.xloud = 1;
    for (i=0; i<ARRAY_LEN(cp_preserve); i++)
      while (comma_remove(pre, cp_preserve[i].name)) TT.pflags |= 1<<i;
    if (*pre) {

      // Try to interpret as letters, commas won't set anything this doesn't.
      for (s = pre; *s; s++) {
        for (i=0; i<ARRAY_LEN(cp_preserve); i++)
          if (*s == *cp_preserve[i].name) break;
        if (i == ARRAY_LEN(cp_preserve)) {
          if (*s == 'a') TT.pflags = ~0;
          else break;
        } else TT.pflags |= 1<<i;
      }

      if (*s) error_exit("bad --preserve=%s", pre);
    }
    free(pre);
  }
  if (TT.pflags & _CP_mode) umask(0);
  if (!TT.callback) TT.callback = cp_node;
  if (toys.optc>1) {
    seen = xzalloc(slots*sizeof(*seen));
    if (*toys.which->name == 'c' && !FLAG(F) && !FLAG(l) && !FLAG(s))
      TT.written = xzalloc(slots*sizeof(*TT.written));
  }

  // Loop through sources
  for (i=0; i<toys.optc; i++) {
    char *src = toys.optargs[i], *trail, **slot = 0;
    struct stat ss = {0};
    int send = 1;

    TT.wrote = 0;
    if (!(trail = strrchr(src, '/')) || trail[1]) trail = 0;
    else {
      // A trailing slash requires a directory, even before basename lookup.
      if (stat(src, &ss)) {
        perror_msg("cannot stat '%s'", src);
        continue;
      }
      while (trail>src && *trail=='/') *trail-- = 0;
    }

    if (destdir) {
      char *s = FLAG(D) ? src : getbasename(src);

      int sl = *destname && destname[strlen(destname)-1] == '/';

      // dialectsh: DIR/ NAME is DIR/NAME, as GNU says it (it was DIR//NAME)
      TT.destname = xmprintf("%s%s%s", destname, sl ? "" : "/", s);
      // dialectsh: index earlier operands by their name under destname.
      if (seen) {
        unsigned h = 0;
        char *p;

        for (p = s; *p; p++) h = 31*h + (unsigned char)*p;
        for (h %= slots; seen[h]; h = (h+1)%slots)
          if (!strcmp(s, FLAG(D) ? seen[h] : getbasename(seen[h]))) break;
        slot = seen+h;
      }
      if (FLAG(D)) {
        if (!(s = fileunderdir(TT.destname, destname))) {
          error_msg("%s not under %s", TT.destname, destname);
          continue;
        }
        // TODO: .. follows abspath, not links...
        free(s);
        mkpath(TT.destname);
      }
    } else TT.destname = destname;

    // dialectsh: refused before anything changes, as coreutils: a directory
    // copied into itself (cp -R d d/x recursed into its own copy), and for
    // mv a destination that is the source's file (mv a a, a second hard
    // link, or the file a source symlink leads to: rename() made that a
    // link to itself)
    {
      struct stat ds, fs;
      int m = CFG_MV && *toys.which->name == 'm', no = 0;
      char *in;

      // Check the source before a previously written name or -n can skip it.
      // mv moves the directory entry, cp normally reads through a symlink.
      int follow = !m && (trail || FLAG(H) || FLAG(L)
          || !(FLAG(a) || FLAG(r) || FLAG(d) || FLAG(P)));

      if ((m || FLAG(n) || (slot && *slot))
          && fstatat(AT_FDCWD, src, &ss, follow ? 0 : AT_SYMLINK_NOFOLLOW)) {
        perror_msg("cannot stat '%s'", src);
        no++;
      } else if (m && trail && !S_ISDIR(ss.st_mode)) {
        error_msg("'%s/' is not a directory", src);
        no++;
      } else if (slot && *slot) {
        // The slot already matches the basename. Different spellings of
        // its parent can still name the same directory entry.
        if (*toys.which->name == 'c' && !cp_parentstat(src, &ds, AT_SYMLINK_NOFOLLOW)
            && !cp_parentstat(*slot, &fs, AT_SYMLINK_NOFOLLOW) && same_file(&ds, &fs))
          fprintf(stderr, "cp: warning: source file '%s' specified more than once\n", src);
        else if (!FLAG(n) && !(FLAG(l) && !lstat(TT.destname, &ds) && same_file(&ss, &ds))
            && !(FLAG(u) && !stat(src, &ss)
            && !stat(TT.destname, &ds) && nanodiff(&ss.st_mtim, &ds.st_mtim)>=0)) {
          size_t len = strlen(destname);

          error_msg("will not overwrite just-created '%s%s' with '%s'", destname,
            TT.destname+len+(len && destname[len-1]=='/'), src);
        }
        no++;
      } else if (m && !lstat(TT.destname, &ds)
          && (same_file(&ss, &ds) || (S_ISLNK(ss.st_mode)
              && !stat(src, &fs) && same_file(&fs, &ds))))
      {
        error_msg("'%s' and '%s' are the same file", src, TT.destname);
        no++;
      } else if (!m && (FLAG(r) || FLAG(a))
          && !(follow ? stat(src, &ss) : lstat(src, &ss))
          && S_ISDIR(ss.st_mode) && (in = fileunderdir(TT.destname, src)))
      {
        free(in);
        error_msg("cannot copy a directory, '%s', into itself, '%s'", src,
          TT.destname);
        no++;
      }
      if (no) {
        if (trail) trail[1] = '/';
        if (destdir) free(TT.destname);
        continue;
      }
    }

    // "mv across devices" triggers cp fallback path, so set that as default
    errno = EXDEV;
    if (CFG_MV && *toys.which->name == 'm') {
      if (!FLAG(f) || FLAG(n)) {
        struct stat st;
        int exists = !lstat(TT.destname, &st);

        // Prompt if -i or file isn't writable.  Technically "is writable" is
        // more complicated (022 is not writeable by the owner, just everybody
        // _else_) but I don't care.
        if (exists && (FLAG(i) || (!(st.st_mode & 0222) && isatty(0)))) {
          fprintf(stderr, "%s: overwrite '%s'", toys.which->name, TT.destname);
          if (!yesno(0)) {
            if (FLAG(i)) toys.exitval = 1;
            send = 0;
          }
        }
        // if -n and dest exists, don't try to rename() or copy
        if (exists && FLAG(n)) send = 0;
      }
      if (send) {
        send = rename(src, TT.destname);
        if (!send && !S_ISDIR(ss.st_mode)) TT.wrote = 1;
        // dialectsh: mv -v tells a rename too, as GNU mv (it said nothing)
        if (!send && FLAG(v)) printf("renamed '%s' -> '%s'\n", src, TT.destname);
      }
      if (trail) trail[1] = '/';
    }

    // Copy if we didn't mv or hit an error, skipping nonexistent sources
    if (send) {
      if (errno!=EXDEV || dirtree_flagread(src, DIRTREE_SHUTUP+
        DIRTREE_SYMFOLLOW*(trail || FLAG(H) || FLAG(L)), TT.callback))
          perror_msg("bad '%s'", src);
    }
    if (slot && TT.wrote)
      *slot = trail ? xstrndup(src, trail-src+1) : xstrdup(src);
    if (destdir) free(TT.destname);
  }
  if (seen) for (i=0; i<slots; i++) free(seen[i]);
  free(seen);
  free(TT.written);
}

// Export cp's flags into mv and install flag context.

static inline int cp_flag_H(void) { return FLAG_H; }
static inline int cp_flag_dpr(void) { return FLAG_d|FLAG_p|FLAG_r; }

#define FOR_mv
#include <generated/flags.h>

void mv_main(void)
{
  toys.optflags |= cp_flag_dpr();
  TT.pflags =~0;

  if (FLAG(x)) {
    if (toys.optc != 2) error_exit("-x needs 2 args");
    if (rename_exchange(toys.optargs[0], toys.optargs[1]))
      perror_exit("-x %s %s", toys.optargs[0], toys.optargs[1]);
  } else cp_main();
}

#define FOR_install
#include <generated/flags.h>

// dialectsh: the destination entry is the source's own file (its real path),
// so removing it would remove the data: install f f, install link-to-f f
static int install_samentry(char *src, char *dest)
{
  char *rs = xabspath(src, ABS_FILE), *rd = xabspath(dest, ABS_PATH|ABS_LAST);
  int same = !rs || !rd || !strcmp(rs, rd);

  free(rs);
  free(rd);

  return same;
}

// strip may rename a new file over its input. Apply attributes to the file
// that will be installed, checking the replacement before changing it.
static int install_strip(char *temp, int *out)
{
  struct stat st;
  int fd = *out;

  if (fchmod(fd, 0600)) return 1;
  *out = -1;
  if (close(fd) || xrun((char *[]){"strip", "-p", "--", temp, 0})) return 1;
  *out = open(temp, O_WRONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC);
  // A read-only descriptor also supports the remaining attribute changes.
  if (*out<0 && errno==EACCES)
    *out = open(temp, O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC);
  return *out<0 || fstat(*out, &st) || !S_ISREG(st.st_mode) || st.st_nlink!=1;
}

// An omitted class in an explicit install mode selects all classes.
static mode_t install_mode(void)
{
  mode_t mask, mode;

  if (!TT.i.m) return 0755;
  mask = umask(0);
  mode = string_to_mode(TT.i.m, 0);
  umask(mask);
  return mode & 07777;
}

static int install_node(struct dirtree *try)
{
  char *src = try->name, *dest = TT.destname, *temp;
  struct stat st, dst;
  int in, out, bad = 1;
  long long got = -3;
  mode_t mode = install_mode();

  // Open the followed source before touching the destination. A dangling
  // link can reach this callback through dirtree's lstat fallback.
  in = open(src, O_RDONLY|O_CLOEXEC);
  if (in < 0 || fstat(in, &st)) perror_msg("cannot open '%s'", src);
  else if (S_ISDIR(st.st_mode)) error_msg("omitting directory '%s'", src);
  else if (!stat(dest, &dst) && same_file(&st, &dst) && install_samentry(src, dest))
    error_msg("'%s' is '%s'", dest, src);
  else if (vp_askreplace(dest)) perror_msg("%s", dest);
  else {
    // Replace a destination link itself, even if it points to the source.
    // Keep the old entry until the copy and its attributes are complete.
    temp = cp_tempname(dest);
    out = open(temp, O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC, 0600);
    if (out < 0) perror_msg("%s", dest);
    else {
      if (S_ISREG(st.st_mode) && st.st_blocks*512LL < st.st_size)
        got = cp_sparse(in, out, st.st_size);
      if (got == -3) got = sendfile_len(in, out, -1, 0);
      if (got < 0) perror_msg("%s", got == -2 ? src : dest);
      // strip needs to reopen the copy even under a restrictive umask.
      else if ((TT.i.flags & FLAG_s) && install_strip(temp, &out))
        error_msg("cannot strip '%s'", dest);
      else if ((TT.i.o || TT.i.g) && fchown(out, TT.uid, TT.gid))
        perror_msg("chown '%s'", dest);
      else if ((TT.i.flags & FLAG_p) &&
          futimens(out, (struct timespec[]){st.st_atim, st.st_mtim}))
        perror_msg("timestamps '%s'", dest);
      else {
        // Drop the inherited access ACL. Chown can clear set-id bits.
        fremovexattr(out, "system.posix_acl_access");
        if (fchmod(out, mode)) perror_msg("chmod '%s'", dest);
        else bad = 0;
      }
      if (out>=0 && close(out)) {
        perror_msg("%s", dest);
        bad = 1;
      }
      if (!bad && rename(temp, dest)) {
        perror_msg("%s", dest);
        bad = 1;
      }
      if (bad) unlink(temp);
      else {
        TT.wrote = 1;
        if (TT.i.flags & FLAG_v) printf("install '%s' -> '%s'\n", src, dest);
      }
    }
    free(temp);
  }
  if (in >= 0) close(in);

  return 0;
}

void install_main(void)
{
  char **ss;

  TT.uid = TT.i.o ? xgetuid(TT.i.o) : -1;
  TT.gid = TT.i.g ? xgetgid(TT.i.g) : -1;

  if (FLAG(d)) {
    int mode = install_mode();

    for (ss = toys.optargs; *ss; ss++) {
      char *p, *s = *ss, *new = 0;
      struct stat st;

      if (FLAG(v)) printf("%s\n", *ss);
      // the first parent made: the parents made get 0755 whatever the umask, as GNU's
      for (p = s; (p = strchr(p+1, '/'));) {
        *p = 0;
        if (*s && access(s, F_OK)) { new = p; *p = '/'; break; }
        *p = '/';
      }
      if (mkpathat(AT_FDCWD, *ss, mode, MKPATHAT_MKLAST | MKPATHAT_MAKE)
          || stat(*ss, &st)) {
        perror_msg("cannot create directory '%s'", *ss);
        continue;
      }
      if (!S_ISDIR(st.st_mode)) {
        error_msg("'%s' is not a directory", *ss);
        continue;
      }
      for (p = new; p; p = strchr(p+1, '/')) {
        *p = 0;
        if (*s && p[1]) chmod(s, 0755);
        *p = '/';
      }
      if (FLAG(g)||FLAG(o))
        if (lchown(*ss, TT.uid, TT.gid)) perror_msg("chown '%s'", *ss);
      if (chmod(*ss, mode & 07777)) perror_msg("chmod '%s'", *ss);
    }

    return;
  }

  if (FLAG(D)) {
    char *destname = TT.i.t ? : (TT.destname = toys.optargs[toys.optc-1]);
    if (mkpathat(AT_FDCWD, destname, 0777, MKPATHAT_MAKE|MKPATHAT_MKLAST*FLAG(t)))
      perror_exit("-D '%s'", destname);
    if (toys.optc == !FLAG(t)) return;
  }

  // cp_main handles the operands and follows source links. Keep install's
  // own flags for the callback, since the two flag layouts differ.
  TT.i.flags = toys.optflags;
  toys.optflags = cp_flag_H();
  TT.callback = install_node;
  cp_main();
}
