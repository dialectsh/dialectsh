/* cpio.c - a basic cpio
 *
 * Copyright 2013 Isaac Dunham <ibid.ag@gmail.com>
 * Copyright 2015 Frontier Silicon Ltd.
 *
 * see https://www.kernel.org/doc/Documentation/early-userspace/buffer-format.txt
 * and http://refspecs.linuxfoundation.org/LSB_4.1.0/LSB-Core-generic/LSB-Core-generic/cpio.html
 * and http://pubs.opengroup.org/onlinepubs/7908799/xcu/cpio.html
 *
 * Yes, that's SUSv2, newer versions removed it, but RPM and initramfs use
 * this archive format. We implement (only) the modern "-H newc" variant which
 * expanded headers to 110 bytes (first field 6 bytes, rest are 8).
 * In order: magic ino mode uid gid nlink mtime filesize devmajor devminor
 * rdevmajor rdevminor namesize check
 * This is the equivalent of mode -H newc in other implementations.
 * We always do --quiet, but accept it as a compatibility NOP.
 *
 * TODO: export/import linux file list text format ala gen_initramfs_list.sh
 * TODO: hardlink deduplication on output, -A, -0, -a, -L, --sparse
 * TODO: --renumber-archives (probably always?) --ignore-devno --reproducible

USE_CPIO(NEWTOY(cpio, "(ignore-devno)(renumber-inodes)(quiet)(no-preserve-owner)R(owner)*md(make-directories)uLH*p|i|t|F:v(verbose)o@|[!pio][!pot][!pF]", TOYFLAG_BIN))

config CPIO
  bool "cpio"
  default y
  help
    usage: cpio -{o|t|i|p DEST} [-dLtuv] [--verbose] [-F FILE] [-H newc] [-R [USER][:GROUP]] [--no-preserve-owner] [PATTERN...]

    Copy files into and out of a "newc" format cpio archive.
    With -i or -t, select names matching any shell pattern given.
    Extraction restores hard links between regular files. Under a policy
    or in an untrusted session, extraction refuses these entries.

    -d	Create directories if needed
    -F FILE	Use archive FILE instead of stdin/stdout
    -H FORMAT	Only newc is supported
    -i	Extract from archive into file system (stdin=archive)
    -L	Follow symlinks
    -o	Create archive (stdin=list of files, stdout=archive)
    -p DEST	Copy-pass mode, copy stdin file list to directory DEST
    -R USER	Replace owner with USER[:GROUP]
    -t	Test files (list only, stdin=archive, stdout=list of files)
    -u	Unlink existing files when extracting
    -v	Verbose
    --no-preserve-owner     Don't set ownership during extract
*/

#define FOR_cpio
#include "toys.h"

GLOBALS(
  long o;
  char *F;
  struct arg_list *H;
  struct arg_list *R;
  struct link_group *groups;
  struct dirlater *dirs;
  char *temp;
)

// Read strings, tail padded to 4 byte alignment. Argument "align" is amount
// by which start of string isn't aligned (usually 0, but header is 110 bytes
// which is 2 bytes off because the first field wasn't expanded from 6 to 8).
static char *strpad(int fd, unsigned len, unsigned align)
{
  char *str;

  align = (align + len) & 3;
  if (align) len += (4-align);
  xreadall(fd, str = xmalloc(len+1), len);
  str[len]=0; // redundant, in case archive is bad

  return str;
}

//convert hex to uint; mostly to allow using bits of non-terminated strings
static unsigned x8u(char *hex)
{
  unsigned val, inpos = 8, outpos;
  char pattern[6];

  while (*hex == '0') {
    hex++;
    if (!--inpos) return 0;
  }
  // Because scanf gratuitously treats %*X differently than printf does.
  sprintf(pattern, "%%%dX%%n", inpos);
  sscanf(hex, pattern, &val, &outpos);
  if (inpos != outpos) error_exit("bad hex");

  return val;
}

struct replacement {
  struct replacement *next;
  char *temp, *name;
};

// Keep a writable descriptor until the payload arrives, even for mode 0444.
// The archive can omit other names, so release it as soon as the data is in.
struct link_group {
  struct link_group *next;
  unsigned maj, min, ino, left;
  int fd;
  char *name;
  struct dev_ino file;
  struct replacement *pending;
};

// A zero-size member can be a placeholder. Publish staged names only
// after reading the payload, the last link or a complete archive trailer.
static void finish_links(struct link_group *g, int commit)
{
  while (g->pending) {
    struct replacement *r = llist_pop(&g->pending);
    struct stat st;

    // Renaming two links to the same inode succeeds but keeps both names.
    if (lstat(r->temp, &st) || !same_dev_ino(&st, &g->file))
      error_msg("staged link changed for '%s'", r->name);
    else if (!commit || (!lstat(r->name, &st) && same_dev_ino(&st, &g->file))) {
      if (unlink(r->temp)) perror_msg_raw(r->temp);
    } else if (rename(r->temp, r->name)) {
      perror_msg_raw(r->name);
      unlink(r->temp);
    }
    free(r->temp);
    free(r->name);
    free(r);
  }
}

// A short read can exit from inside a header, name or payload, and a full disk
// from inside a payload: no temporary name stays, and the directories get
// their modes and times.
static void cpio_cleanup(int sig)
{
  struct link_group *g;

  if (TT.temp) unlink(TT.temp);
  for (g = TT.groups; g; g = g->next) finish_links(g, 0);
  dirlater_set(&TT.dirs);
}

static void drop_group(struct link_group **p)
{
  struct link_group *g = llist_pop(p);

  finish_links(g, 1);
  if (g->fd>=0) close(g->fd);
  free(g->name);
  free(g);
}

// Pin the first name again for a later link, checking that it still names
// the inode we extracted. No read permission on the file is needed.
static int group_fd(struct link_group *g)
{
  struct stat st;
  int fd;

  if (g->fd>=0) return g->fd;
  fd = open(g->name, O_PATH|O_NOFOLLOW);
  if (fd>=0 && (fstat(fd, &st) || !same_dev_ino(&st, &g->file))) {
    close(fd);
    errno = ESTALE;
    return -1;
  }
  return fd;
}

void cpio_main(void)
{
  int pipe, afd = FLAG(o), reown = !geteuid() && !FLAG(no_preserve_owner),
      empty = 1, trailer = 0, warned = 0;
  pid_t pid = 0;
  long Ruid = -1, Rgid = -1;
  char *tofree = 0;

  if (FLAG(o) && (TT.o>1 || FLAG(d) || FLAG(m) || FLAG(u) || FLAG(no_preserve_owner))) {
    toys.exitval = 2;
    if (TT.o>1) error_exit("multiple -o options");
    error_exit("copy-out does not accept -d, -m, -u or --no-preserve-owner");
  }
  if (FLAG(o) && toys.optc) {
    toys.exitval = 2;
    error_exit("copy-out reads filenames from stdin");
  }
  if (TT.H && (TT.H->next || strcasecmp(TT.H->arg, "newc"))) {
    toys.exitval = 2;
    if (TT.H->next) error_exit("multiple archive formats");
    error_exit("unsupported format '%s' (use newc)", TT.H->arg);
  }

  for (; TT.R; TT.R = TT.R->next) {
    char *user = TT.R->arg, *group = user+strcspn(user, ":.");

    toys.exitval = 2;
    if (group==user && (!*group || !group[1])) error_exit("missing user and group");
    if (*group) {
      *group++ = 0;
      Rgid = *group ? xgetgid(group) : xgetpwnam(user)->pw_gid;
    }
    if (*user) Ruid = xgetuid(user);
    toys.exitval = 0;
  }

  // In passthrough mode, parent stays in original dir and generates archive
  // to pipe, child does chdir to new dir and reads archive from stdin (pipe).
  if (FLAG(p)) {
    if (FLAG(d)) {
      if (!*toys.optargs) error_exit("need directory for -p");
      if (mkdir(*toys.optargs, 0700) == -1 && errno != EEXIST)
        perror_msg("mkdir %s", *toys.optargs);
    }
    if (toys.stacktop) {
      // xpopen() doesn't return from child due to vfork(), instead restarts
      // with !toys.stacktop
      pid = xpopen(0, &pipe, 0);
      afd = pipe;
    } else {
      // child
      toys.optflags |= FLAG_i;
      xchdir(*toys.optargs);
    }
  }

  if (TT.F) {
    int perm = FLAG(o) ? O_CREAT|O_WRONLY|O_TRUNC : O_RDONLY;

    afd = xcreate(TT.F, perm, 0644);
  }

  // read cpio archive
  if (FLAG(i)) sigatexit(cpio_cleanup);

  if (FLAG(i) || FLAG(t)) for (;; empty = 0) {
    char *name, *data;
    unsigned mode, uid, gid, timestamp, nlink;
    int test = FLAG(t), selected = 1, err = 0, size = 0, len, replace = 0;

    free(tofree);
    tofree = 0;
    // read header, skipping arbitrary leading NUL bytes (concatenated archives)
    for (;;) {
      if (1>(len = readall(afd, toybuf+size, 110-size))) break;
      if (size || *toybuf) {
        size += len;
        break;
      }
      for (size = 0; size<len; size++) if (toybuf[size]) break;
      memmove(toybuf, toybuf+size, len-size);
      size = len-size;
    }
    if (!size) {
      if (empty) error_exit("empty archive");
      if (!trailer || len<0) {
        toys.exitval = 2;
        error_exit("incomplete archive");
      }
      break;
    }
    if (size != 110 || smemcmp(toybuf, "070701", 6)) error_exit("bad header");
    tofree = name = strpad(afd, x8u(toybuf+94), 110);
    trailer = !strcmp("TRAILER!!!", name);
    if (trailer) {
      while (TT.groups) drop_group(&TT.groups);
      continue;
    }

    // Match archive names before changing paths. In pass mode the operand
    // is the destination directory.
    if (!FLAG(p) && toys.optc) {
      char **pat = toys.optargs;

      while (*pat && fnmatch(*pat, name, 0)) pat++;
      if (!*pat) selected = 0;
    }

    // If you want to extract absolute paths, "cd /" and run cpio.
    // dialectsh: and a name that climbs out with .. loses everything up to
    // its last .. (said once, as BusyBox and GNU tar); a name that is .. or
    // ends in it is skipped
    {
      char *start = name, *p;
      int dots = 0;

      for (;; dots = 1) {
        while (*name == '/') name++;
        if (!strncmp(name, "../", 3)) name += 3;
        else if ((p = strstr(name, "/../"))) name = p+4;
        else break;
      }
      if (dots && !warned++)
        fprintf(stderr, "cpio: removing leading '%.*s' from member names\n",
          (int)(name-start), start);
      p = strrchr(name, '/');
      if (!strcmp(p ? p+1 : name, "..")) {
        if (!FLAG(t)) error_msg("skipping unsafe name '%s'", start);
        selected = 0;
      }
    }

    size = x8u(toybuf+54);
    mode = x8u(toybuf+14);
    nlink = S_ISREG(mode) ? x8u(toybuf+38) : 1;
    uid = (Ruid>=0) ? Ruid : x8u(toybuf+22);
    gid = (Rgid>=0) ? Rgid : x8u(toybuf+30);
    timestamp = x8u(toybuf+46); // unsigned 32 bit, so year 2100 problem

    // (This output is unaffected by --quiet.)
    if (!selected) test = 1;
    else if (FLAG(t) || FLAG(v)) puts(name);

    if (!test && nlink>1 && vp_restricted()) {
      error_msg("refused hard link '%s' (policy or untrusted)", name);
      test++;
    }

    // dialectsh: what is there is removed, so a policy is asked about writing
    // that name first (core/vp.c); denied, the entry is skipped
    if (FLAG(u) && !test) {
      struct stat st;

      if (!lstat(name, &st)) {
        if (vp_askreplace(name)) {
          perror_msg("%s", name);
          test++;
        } else if (S_ISDIR(st.st_mode)) rmdir(name);
        else if (S_ISREG(mode)) replace = 1;
        else unlink(name);
      }
    }
    // dialectsh: a new directory or link is not opened: asked about here
    if (!test && !S_ISREG(mode)) {
      struct stat st;

      if (lstat(name, &st) && vp_askreplace(name)) {
        perror_msg("%s", name);
        test++;
      }
    }

    if (!test && FLAG(d) && strrchr(name, '/') && mkpath(name)) {
      perror_msg("mkpath '%s'", name);
      test++;
    }

    // Consume entire record even if it couldn't create file, so we're
    // properly aligned with next file.

    if (S_ISDIR(mode)) {
      struct timespec when = {timestamp, 0};
      struct stat st, here;
      int made, eno = 0;

      if (test) continue;
      // (dialectsh: the directory we are in was not made by the archive, and
      // keeps its owner, mode and time, as with GNU cpio)
      if (!lstat(name, &st) && !stat(".", &here) && same_file(&st, &here))
        continue;
      made = !mkdir(name, 0700) || errno == EEXIST;
      if (!made) eno = errno;

      // Creading dir/dev doesn't give us a filehandle, we have to refer to it
      // by name to chown/utime, but how do we know it's the same item?
      // Check that we at least have the right type of entity open, and do
      // NOT restore dropped suid bit in this case.
      if (made && reown) {
        int fd = open(name, O_RDONLY|O_NOFOLLOW|O_DIRECTORY);

        // (dialectsh: O_DIRECTORY, or a FIFO there waits for a writer)
        if (fd == -1 || fstat(fd, &st) || (st.st_mode&S_IFMT)!=(mode&S_IFMT)
            || fchown(fd, uid, gid)) eno = errno;
        if (fd != -1) close(fd);
      }
      // (dialectsh: the mode and the time when it is filled, also those of one
      // that was there, as cpio -d makes it for a file listed before it, and
      // when its owner could not be set, but no set-id bits then. A link that
      // leads to a directory stays as it is, and so does that directory)
      if (made && dirlater_add(&TT.dirs, AT_FDCWD, name,
            mode&(eno ? 01777 : 07777)&~toys.old_umask, &when)
          && (stat(name, &st) || !S_ISDIR(st.st_mode))) eno = EEXIST;
      if (eno) {
        errno = eno;
        err = 1;
      }
      test = 1;
    } else if (S_ISREG(mode)) {
      struct link_group **p = &TT.groups, *g = 0;
      unsigned maj = 0, min = 0, ino = 0;
      int fd = -1, payload = size!=0;
      unsigned remaining = size;
      char *temp = 0, *dest = name;

      // An unselected name can carry data for an earlier selected link.
      if (!FLAG(t) && nlink>1) {
        maj = x8u(toybuf+62);
        min = x8u(toybuf+70);
        ino = x8u(toybuf+6);

        while ((g = *p) && (g->maj!=maj || g->min!=min || g->ino!=ino))
          p = &g->next;
      }
      // With -u, acquire the new file or link before replacing an entry.
      if (!test && (replace || (FLAG(u) && nlink>1))) {
        unsigned long long id;

        xgetrandom(&id, sizeof(id));
        dest = TT.temp = temp = xmprintf("%.*s.cpio-%llx", (int)(getbasename(name)-name), name, id);
      }
      if (g) {
        char path[64];

        fd = test ? g->fd : group_fd(g);
        sprintf(path, "/proc/thread-self/fd/%d", fd);
        if (!test && (fd<0 || linkat(AT_FDCWD, path, AT_FDCWD, dest, AT_SYMLINK_FOLLOW))) {
          perror_msg("link %s", name);
          test++;
        }
      } else if (!test) {
        fd = open(dest, O_CREAT|O_WRONLY|O_EXCL|O_NOFOLLOW, mode);
        if (fd<0) {
          perror_msg("create %s", name);
          test++;
        } else if (nlink>1) {
          struct stat st;

          if (fstat(fd, &st)) perror_exit("stat %s", name);
          *p = g = xzalloc(sizeof(*g));
          g->maj = maj;
          g->min = min;
          g->ino = ino;
          g->left = nlink;
          g->fd = fd;
          g->name = xstrdup(name);
          g->file.dev = st.st_dev;
          g->file.ino = st.st_ino;
        }
      }

      if (!test && g && temp) {
        struct replacement *r = xmalloc(sizeof(*r));

        r->temp = temp;
        r->name = xstrdup(name);
        r->next = g->pending;
        g->pending = r;
        TT.temp = temp = 0;
      }

      // Some writers include the same payload for every name. Consume
      // each record, but write only the first nonempty one.
      while (remaining) {
        unsigned n = remaining<sizeof(toybuf) ? remaining : sizeof(toybuf);
        unsigned padded = (n+3)&~3;

        if (readall(afd, toybuf, padded)!=padded) {
          toys.exitval = 2;
          error_exit("incomplete archive");
        }
        if (fd>=0 && (!g || g->fd>=0)) xwrite(fd, toybuf, n);
        remaining -= n;
      }

      if (!test) {
        // set owner, restore dropped suid bit
        if (reown && (!g || g->fd>=0)) err = fchown(fd, uid, gid) && fchmod(fd, mode);
        // (dialectsh: a failed close is a failed write: the old file stays)
        if (!g && fd>=0) {
          if (close(fd)) err = 1;
          fd = -1;
        }
        if (temp && (err || (err = rename(temp, name)))) unlink(temp);
        if (g && dest!=name) {
          struct timespec times[2] = {{timestamp, 0}, {timestamp, 0}};

          if (!err) err = utimensat(AT_FDCWD, dest, times, AT_SYMLINK_NOFOLLOW);
          test = 1;
        }
      }
      TT.temp = 0;
      free(temp);
      if (fd>=0 && (!g || g->fd<0 || payload) && close(fd)) err = 1;
      if (g) {
        if (err || payload || g->fd<0) finish_links(g, !err);
        if (payload) g->fd = -1;
        if (!--g->left) drop_group(p);
      }
    } else {
      data = S_ISLNK(mode) ? strpad(afd, size, 0) : 0;
      if (!test) {
        err = data ? symlink(data, name)
          : mknod(name, mode, dev_makedev(x8u(toybuf+78), x8u(toybuf+86)));

        // Can't get a filehandle to a symlink or a node on nodev mount,
        // so do special chown that at least doesn't follow symlinks.
        // We also don't chmod after, so dropped suid bit isn't restored
        if (!err && reown) err = lchown(name, uid, gid);
      }
      free(data);
    }

    // Set timestamp.
    if (!test && !err) {
      struct timespec times[2];

      memset(times, 0, sizeof(struct timespec)*2);
      times[0].tv_sec = times[1].tv_sec = timestamp;
      err = utimensat(AT_FDCWD, name, times, AT_SYMLINK_NOFOLLOW);
    }

    if (err) perror_msg_raw(name);

  // Output cpio archive

  } else {
    char *name = 0;
    size_t size = 0;
    unsigned inode = 0;
    int len;

    for (;;) {
      struct stat st;
      unsigned nlen, error = 0, zero = 0;
      int fd = -1;
      char *link = 0;
      ssize_t llen;

      len = getline(&name, &size, stdin);
      if (len<1) break;
      if (name[len-1] == '\n') name[--len] = 0;
      if (!len) continue;
      nlen = len+1;
      if ((FLAG(L)?stat:lstat)(name, &st) || (S_ISREG(st.st_mode)
          && st.st_size && (fd = open(name, O_RDONLY))<0)
          || (S_ISLNK(st.st_mode) && !(link = xreadlink(name))))
      {
        perror_msg_raw(name);
        continue;
      }
      // encrypted filesystems can stat the wrong link size
      if (link) st.st_size = strlen(link);

      if (Ruid>=0) st.st_uid = Ruid;
      if (Rgid>=0) st.st_gid = Rgid;
      if (FLAG(no_preserve_owner)) st.st_uid = st.st_gid = 0;
      if (!S_ISREG(st.st_mode) && !S_ISLNK(st.st_mode)) st.st_size = 0;
      if (st.st_size >> 32)
        error_msg("skipping '%s': the format has no files of 4 GiB or more", name);
      else {
        if (FLAG(renumber_inodes)) st.st_ino = ++inode;
        if (FLAG(ignore_devno)) st.st_rdev = 0;
        llen = sprintf(toybuf,
          "070701%08X%08X%08X%08X%08X%08X%08X%08X%08X%08X%08X%08X%08X",
          (int)st.st_ino, st.st_mode, st.st_uid, st.st_gid, (int)st.st_nlink,
          (int)st.st_mtime, (int)st.st_size, dev_major(st.st_dev),
          dev_minor(st.st_dev), dev_major(st.st_rdev), dev_minor(st.st_rdev),
          nlen, 0);
        xwrite(afd, toybuf, llen);
        xwrite(afd, name, nlen);

        // NUL Pad header up to 4 multiple bytes.
        llen = (llen + nlen) & 3;
        if (llen) xwrite(afd, &zero, 4-llen);

        // Write out body for symlink or regular file
        if (link) xwrite(afd, link, st.st_size);
        else for (llen = st.st_size; llen; llen -= nlen) {
          nlen = llen > sizeof(toybuf) ? sizeof(toybuf) : llen;
          // If read fails, write anyway (already wrote size in header)
          // (dialectsh: with zeros, not with what the buffer held before; a
          // file that got shorter has no error of its own)
          ssize_t got = readall(fd, toybuf, nlen);

          if (nlen != got) {
            if (!error++) {
              if (got<0) perror_msg("bad read from file '%s'", name);
              else error_msg("file '%s' shrank; padding with zeros", name);
            }
            if (got<0) got = 0;
            memset(toybuf+got, 0, nlen-got);
          }
          xwrite(afd, toybuf, nlen);
        }
        llen = st.st_size & 3;
        if (llen) xwrite(afd, &zero, 4-llen);
      }
      free(link);
      xclose(fd);
    }
    if (CFG_TOYBOX_FREE) free(name);

    // nlink=1, namesize=11, with padding
    // (dialectsh: written with a check, an archive without its end is no success)
    len = sprintf(toybuf, "070701%040X%056X%08XTRAILER!!!", 1, 11, 0);
    memset(toybuf+len, 0, 4);
    xwrite(afd, toybuf, len+4);
  }
  dirlater_set(&TT.dirs);
  if (TT.F) xclose(afd);

  if (FLAG(p) && pid) toys.exitval |= xpclose(pid, pipe);
}
