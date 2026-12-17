/* tar.c - create/extract archives
 *
 * Copyright 2014 Ashwini Kumar <ak.ashwini81@gmail.com>
 *
 * For the command, see
 *   http://pubs.opengroup.org/onlinepubs/007908799/xcu/tar.html
 * For the modern file format, see
 *   http://pubs.opengroup.org/onlinepubs/9699919799/utilities/pax.html#tag_20_92_13_06
 *   https://en.wikipedia.org/wiki/Tar_(computing)#File_format
 *   https://www.gnu.org/software/tar/manual/html_node/Tar-Internals.html
 *
 * For writing to external program
 * http://www.gnu.org/software/tar/manual/html_node/Writing-to-an-External-Program.html
 *
 * Toybox will never implement the "pax" command as a matter of policy.
 *
 * We always --verbatim-files-from
 * Why --exclude pattern but no --include? tar cvzf a.tgz dir --include '*.txt'
 * No --no-null because the args infrastructure isn't ready.

USE_TAR(NEWTOY(tar, "&(one-file-system)(no-ignore-case)(ignore-case)(no-anchored)(anchored)(no-wildcards)(wildcards)(no-wildcards-match-slash)(wildcards-match-slash)(show-transformed-names)(selinux)(restrict)(full-time)(no-recursion)(null)(numeric-owner)(no-same-permissions)(overwrite)(exclude)*(sort);*(mode)*(mtime):(group):(owner):(to-command):~(strip-components)(strip)#~(transform)(xform)*Z(zstd)o(no-same-owner)p(same-permissions)k(keep-old)(keep-old-files)c(create)|h(dereference)x(extract)|t(list)|v(verbose)J(xz)j(bzip2)z(gzip)S(sparse)O(to-stdout)P(absolute-names)m(touch)X(exclude-from)*T(files-from)*I(use-compress-program):C(directory)*f(file)*as[!txc][!jzJa]", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_UMASK))

config TAR
  bool "tar"
  default y
  help
    usage: tar [-cxt] [-fvohmjkOS] [-XTCf NAME] [--selinux] [FILE...]

    Create, extract, or list files in a .tar (or compressed t?z) file.

    Options:
    c  Create                x  Extract               t  Test (list)
    f  tar FILE (default -)  C  DIR for later names   v  Verbose display
    J  xz compression        j  bzip2 compression     z  gzip compression
    o  Ignore owner          h  Follow symlinks       m  Ignore mtime
    O  Extract to stdout     X  exclude names in FILE T  include names in FILE
    s  Sort dirs (--sort)    Z  zstd compression     k  Keep existing files

    --exclude        PATTERN to exclude   --full-time         Show seconds with -tv
    --sort[=ORDER]   Sort by name (default) or use none for directory order
    --mode MODE      Adjust permissions   --owner NAME[:UID]  Set file ownership
    --mtime TIME     Override timestamps  --group NAME[:GID]  Set file group
    --sparse         Record sparse files  --selinux           Save/restore labels
    --restrict       All under one dir    --no-recursion      Skip dir contents
    --numeric-owner  Use numeric uid/gid, not user/group names
    --null           Filenames in -T FILE are null-separated, not newline
    --strip-components NUM  Ignore first NUM directory components when extracting
    --xform=SED      Modify filenames via SED expression (ala s/find/replace/g)
    -I PROG          Filter through PROG to compress or PROG -d to decompress

    Filters apply to following patterns. Member names default to anchored
    literal matches, exclusions to unanchored wildcards. Wildcards match /
    by default. Use the no- prefix to disable a setting:

    --anchored  Match at path start       --ignore-case       Case insensitive
    --wildcards Expand *?[] like shell    --wildcards-match-slash
*/

#define FOR_tar
#include "toys.h"

GLOBALS(
  struct arg_list *f, *C;
  char *I;
  struct arg_list *T, *X, *xform;
  long strip;
  char *to_command, *owner, *group, *mtime;
  struct arg_list *mode, *sort, *exclude;

  struct double_list *incl, *excl;
  int *dirfds, ncd, current, restricted;
  struct string_list *dirs;
  char *cwd, **xfsed;
  int fd, ouid, ggid, hlc, warn, sparselen, pid, xfpipe[2];
  struct dev_ino archive_di;
  long long *sparse;
  time_t mtt;

  // hardlinks seen so far (hlc many)
  struct {
    char *arg;
    struct dev_ino di;
  } *hlx;

  // Parsed information about a tar header.
  struct tar_header {
    char *name, *link_target, *uname, *gname;
    long long size, ssize, oldsparse;
    uid_t uid;
    gid_t gid;
    mode_t mode;
    time_t mtime;
    long mtime_nsec;
    dev_t device;
  } hdr;
)

// Each operand keeps the directory and matching options in effect at that point.
struct tar_operand {
  struct double_list node;
  int cd, hit;
  long long flags;
};

// The on-disk 512 byte record structure.
struct tar_hdr {
  char name[100], mode[8], uid[8], gid[8], size[12], mtime[12], chksum[8],
       type, link[100], magic[8], uname[32], gname[32], major[8], minor[8],
       prefix[155], padd[12];
};

// Tar uses ASCII octal when it fits, base-256 otherwise.
static int ascii_fits(unsigned long long val, int len)
{
  return !(val>>(3*(len-1)));
}

// convert from int to octal (or base-256)
static void itoo(char *str, int len, unsigned long long val)
{
  if (ascii_fits(val, len)) sprintf(str, "%0*llo", len-1, val);
  else {
    for (str += len; len--; val >>= 8) *--str = val;
    *str = 128;
  }
}
#define ITOO(x, y) itoo(x, sizeof(x), y)

// convert octal (or base-256) to int
static unsigned long long otoi(char *str, unsigned len)
{
  unsigned long long val = 0;

  // When tar value too big or octal, use binary encoding with high bit set
  if (128&*str) while (--len) {
    if (val<<8 < val) error_exit("bad header");
    val = (val<<8)+*++str;
  } else {
    while (len && *str == ' ') str++;
    while (len && *str>='0' && *str<='7') val = val*8+*str++-'0', len--;
    if (len && *str && *str != ' ') error_exit("bad header");
  }

  return val;
}
#define OTOI(x) otoi(x, sizeof(x))

static void write_prefix_block(char *data, int len, char type)
{
  struct tar_hdr tmp;

  memset(&tmp, 0, sizeof(tmp));
  sprintf(tmp.name, "././@%s", type=='x' ? "PaxHeaders" : "LongLink");
  ITOO(tmp.uid, 0);
  ITOO(tmp.gid, 0);
  ITOO(tmp.size, len);
  ITOO(tmp.mtime, 0);
  tmp.type = type;
  strcpy(tmp.magic, "ustar  ");

  // Historical nonsense to match other implementations. Never used.
  ITOO(tmp.mode, 0644);
  strcpy(tmp.uname, "root");
  strcpy(tmp.gname, "root");

  // Calculate checksum. Since 512*255 = 0377000 in octal, this can never
  // use more than 6 digits. The last byte is ' ' for historical reasons.
  itoo(tmp.chksum, sizeof(tmp.chksum)-1, tar_cksum(&tmp));
  tmp.chksum[7] = ' ';

  // write header and name, padded with NUL to block size
  xwrite(TT.fd, &tmp, 512);
  xwrite(TT.fd, data, len);
  if (len%512) xwrite(TT.fd, toybuf, 512-(len%512));
}

static void maybe_prefix_block(char *data, int check, int type)
{
  int len = strlen(data);

  if (len>check) write_prefix_block(data, len+1, type);
}

static int do_filter(char *pattern, char *name, long long flags)
{
  int ign = !!(flags&FLAG_ignore_case), recurse = !(flags&FLAG_no_recursion);
  size_t len;

  if (flags&FLAG_wildcards)
    return !fnmatch(pattern, name, (recurse ? FNM_LEADING_DIR : 0)
      | (ign ? FNM_CASEFOLD : 0)
      | ((flags&FLAG_wildcards_match_slash) ? 0 : FNM_PATHNAME));

  len = strlen(pattern);
  return !(ign ? strncasecmp : strncmp)(pattern, name, len)
    && (!name[len] || (recurse && name[len]=='/'));
}

static struct double_list *filter(struct double_list *lst, char *name)
{
  struct double_list *end = lst, *match = 0;
  char *ss, *slash;

  if (!lst || !*name) return 0;

  // Match a directory entry "d/" as "d", even without prefix matching.
  slash = strend(name, "/");
  if (slash) *slash = 0;
  do {
    long long flags = ((struct tar_operand *)lst)->flags;

    ss = name;
    do {
      if (do_filter(lst->data, ss, flags)) {
        match = lst;
        break;
      }
      if (flags&FLAG_anchored) break;
      ss = strchr(ss, '/');
    } while (ss && *++ss);
  } while (!match && end != (lst = lst->next));
  if (slash) *slash = '/';

  return match;
}

static void skippy(long long len)
{
  if (lskip(TT.fd, len)) perror_exit("EOF");
}

// allocate and read data from TT.fd
static void alloread(void *buf, int len)
{
  // actually void **, but automatic typecasting doesn't work with void ** :(
  char **b = buf;

  free(*b);
  *b = xmalloc(len+1);
  xreadall(TT.fd, *b, len);
  (*b)[len] = 0;
}

static char *xform(char **name, char type)
{
  char buf[9], *end;
  off_t len;

  if (!TT.xform) return 0;

  buf[8] = 0;
  if (dprintf(TT.xfpipe[0], "%s%c%c", *name, type, 0) != strlen(*name)+2
    || readall(TT.xfpipe[1], buf, 8) != 8
    || !(len = estrtol(buf, &end, 16)) || errno ||*end) error_exit("bad xform");
  xreadall(TT.xfpipe[1], *name = xmalloc(len+1), len);
  (*name)[len] = 0;

  return *name;
}

int dirtree_sort(struct dirtree **aa, struct dirtree **bb)
{
  return (FLAG(ignore_case) ? strcasecmp : strcmp)(aa[0]->name, bb[0]->name);
}

// callback from dirtree to create archive
static int add_to_tar(struct dirtree *node)
{
  struct stat *st = &(node->st);
  struct tar_hdr hdr;
  struct passwd *pw = pw;
  struct group *gr = gr;
  int i, fd = -1, recurse = 0;
  char *name, *lnk, *hname, *xfname = 0;

  if (!dirtree_notdotdot(node)) return 0;
  // dialectsh: with -h a directory link back into the tree being archived
  // is reported and skipped; following it never ends
  if (FLAG(h) && S_ISDIR(st->st_mode) && node->parent
      && !(node->again&(DIRTREE_COMEAGAIN|DIRTREE_BREADTH))) {
    struct dirtree *up;

    for (up = node->parent; up; up = up->parent)
      if (same_file(st, &up->st)) {
        error_msg("'%s': file system loop detected",
          name = dirtree_path(node, 0));
        free(name);

        return 0;
      }
  }
  if (same_dev_ino(st, &TT.archive_di)) {
    error_msg("'%s' file is the archive; not dumped", node->name);
    return 0;
  }

  i = 1;
  name = hname = dirtree_path(node, &i);
  if (filter(TT.excl, name)) goto done;

  if ((FLAG(s)|FLAG(sort)) && !FLAG(no_recursion)) {
    if (S_ISDIR(st->st_mode) && !node->again) {
      free(name);

      return DIRTREE_BREADTH|DIRTREE_SYMFOLLOW*FLAG(h);

    } else if ((node->again&DIRTREE_BREADTH) && node->child) {
      struct dirtree *dt, **sort = xmalloc(sizeof(void *)*node->extra);

      for (node->extra = 0, dt = node->child; dt; dt = dt->next)
        sort[node->extra++] = dt;
      qsort(sort, node->extra--, sizeof(void *), (void *)dirtree_sort);
      node->child = *sort;
      for (i = 0; i<node->extra; i++) sort[i]->next = sort[i+1];
      sort[i]->next = 0;
      free(sort);

      // fall through to add directory
    }
  }

  // Consume the 1 extra byte alocated in dirtree_path()
  if (S_ISDIR(st->st_mode) && (lnk = name+strlen(name))[-1] != '/')
    strcpy(lnk, "/");

  // remove leading / and any .. entries from saved name
  if (!FLAG(P)) {
    while (*hname == '/') hname++;
    for (lnk = hname;;) {
      if (!(lnk = strstr(lnk, ".."))) break;
      if (lnk == hname || lnk[-1] == '/') {
        if (!lnk[2]) goto done;
        if (lnk[2]=='/') {
          lnk = hname = lnk+3;
          continue;
        }
      }
      lnk += 2;
    }
    if (!*hname) hname = "./";
  }
  if (!*hname) goto done;

  if (TT.warn && hname != name) {
    dprintf(2, "removing leading '%.*s' from member names\n",
           (int)(hname-name), name);
    TT.warn = 0;
  }

  // Override dentry data from command line and fill out header data
  if (TT.owner) st->st_uid = TT.ouid;
  if (TT.group) st->st_gid = TT.ggid;
  if (TT.mode) st->st_mode = string_to_mode(TT.mode->arg, st->st_mode);
  if (TT.mtime) st->st_mtime = TT.mtt;
  memset(&hdr, 0, sizeof(hdr));
  ITOO(hdr.mode, st->st_mode &07777);
  ITOO(hdr.uid, st->st_uid);
  ITOO(hdr.gid, st->st_gid);
  ITOO(hdr.size, 0); //set size later
  ITOO(hdr.mtime, st->st_mtime);
  strcpy(hdr.magic, "ustar  ");

  // Are there hardlinks to a non-directory entry?
  lnk = 0;
  if ((st->st_nlink>1 || FLAG(h)) && !S_ISDIR(st->st_mode)) {
    // Have we seen this dev&ino before?
    for (i = 0; i<TT.hlc; i++) if (same_dev_ino(st, &TT.hlx[i].di)) break;
    if (i != TT.hlc) lnk = TT.hlx[i].arg;
    else {
      // first time we've seen it. Store as normal file, but remember it.
      if (!(TT.hlc&255))
        TT.hlx = xrealloc(TT.hlx, sizeof(*TT.hlx)*(TT.hlc+256));
      TT.hlx[TT.hlc].arg = xstrdup(hname);
      TT.hlx[TT.hlc].di.ino = st->st_ino;
      TT.hlx[TT.hlc].di.dev = st->st_dev;
      TT.hlc++;
    }
  }

  xfname = xform(&hname, 'r');
  strncpy(hdr.name, hname, sizeof(hdr.name));

  // Handle file types: 0=reg, 1=hardlink, 2=sym, 3=chr, 4=blk, 5=dir, 6=fifo
  if (lnk || S_ISLNK(st->st_mode)) {
    hdr.type = '1'+!lnk;
    if (lnk) {
      if (!xform(&lnk, 'h')) lnk = xstrdup(lnk);
    } else if (!(lnk = xreadlink(name))) {
      perror_msg("readlink");
      goto done;
    } else xform(&lnk, 's');

    maybe_prefix_block(lnk, sizeof(hdr.link), 'K');
    strncpy(hdr.link, lnk, sizeof(hdr.link));
    free(lnk);
  } else if (S_ISREG(st->st_mode)) {
    hdr.type = '0';
    ITOO(hdr.size, st->st_size);
  } else if (S_ISDIR(st->st_mode)) hdr.type = '5';
  else if (S_ISFIFO(st->st_mode)) hdr.type = '6';
  else if (S_ISBLK(st->st_mode) || S_ISCHR(st->st_mode)) {
    hdr.type = (S_ISCHR(st->st_mode))?'3':'4';
    ITOO(hdr.major, dev_major(st->st_rdev));
    ITOO(hdr.minor, dev_minor(st->st_rdev));
  } else if (S_ISSOCK(st->st_mode)) {
    // dialectsh: a socket is left out with GNU tar's warning, not an error
    fprintf(stderr, "%s: %s: socket ignored\n", toys.which->name, name);
    goto done;
  } else {
    error_msg("unknown file type '%o'", st->st_mode & S_IFMT);
    goto done;
  }

  // write out 'x' prefix header for --selinux data
  if (FLAG(selinux)) {
    int start = 0, sz = 0, temp, len = 0;
    char *buf = 0, *sec = "security.selinux";

    for (;;) {
      // First time get length, second time read data into prepared buffer
      len = (S_ISLNK(st->st_mode) ? xattr_lget : xattr_get)
        (name, sec, buf+start, sz);

      // Handle data or error
      if (len>999999 || (sz && len>sz)) len = -1, errno = E2BIG;
      if (buf || len<1) {
        if (len>0) {
          strcpy(buf+start+sz-1, "\n");
          write_prefix_block(buf, start+sz, 'x');
        } else if (errno==ENODATA || errno==ENOTSUP) len = 0;
        if (len<0) perror_msg("getfilecon %s", name);

        free(buf);
        break;
      }

      // Allocate buffer. Length includes prefix: calculate twice (wrap 99->100)
      temp = snprintf(0, 0, "%d", sz = (start = 22)+len+1);
      start += temp + (temp != snprintf(0, 0, "%d", temp+sz));
      buf = xmprintf("%u RHT.%s=%.*s", start+len, sec, sz = len, "");
    }
  }

  maybe_prefix_block(hname, sizeof(hdr.name), 'L');
  if (!FLAG(numeric_owner)) {
    if ((TT.owner || (pw = bufgetpwuid(st->st_uid))) &&
        ascii_fits(st->st_uid, sizeof(hdr.uid)))
      strncpy(hdr.uname, TT.owner ? : pw->pw_name, sizeof(hdr.uname));
    if ((TT.group || (gr = bufgetgrgid(st->st_gid))) &&
        ascii_fits(st->st_gid, sizeof(hdr.gid)))
      strncpy(hdr.gname, TT.group ? : gr->gr_name, sizeof(hdr.gname));
  }

  TT.sparselen = 0;
  if (hdr.type == '0') {
    // Before we write the header, make sure we can read the file
    if ((fd = open(name, O_RDONLY)) < 0) {
      perror_msg("can't open '%s'", name);
      free(name);

      return 0;
    }
    if (FLAG(S)) {
      long long lo, ld = 0, len = 0;
      int done = 0;

      // Enumerate the extents
      while ((lo = lseek(fd, ld, SEEK_HOLE)) != -1) {
        if (!(TT.sparselen&511))
          TT.sparse = xrealloc(TT.sparse, (TT.sparselen+514)*sizeof(long long));
        if (ld != lo) {
          TT.sparse[TT.sparselen++] = ld;
          len += TT.sparse[TT.sparselen++] = lo-ld;
        }
        if (lo == st->st_size || (ld = lseek(fd, lo, SEEK_DATA)) < lo) {
          done = 1;
          break;
        }
      }

      // If the extents leave a hole, change type to S record (one extent
      // after a hole, or none at all, is sparse too, as GNU tar -S has it)
      if (done && len < st->st_size) {
        TT.sparse[TT.sparselen++] = st->st_size;
        TT.sparse[TT.sparselen++] = 0;
        hdr.type = 'S';
        lnk = (char *)&hdr;
        for (i = 0; i<TT.sparselen && i<8; i++)
          itoo(lnk+386+12*i, 12, TT.sparse[i]);

        // Record if there's overflow records, change length to sparse length,
        // record apparent length
        if (TT.sparselen>8) lnk[482] = 1;
        itoo(lnk+483, 12, st->st_size);
        ITOO(hdr.size, len);
      } else TT.sparselen = 0;
      lseek(fd, 0, SEEK_SET);
    }
  }

  itoo(hdr.chksum, sizeof(hdr.chksum)-1, tar_cksum(&hdr));
  hdr.chksum[7] = ' ';

  if (FLAG(v)) dprintf(1+(TT.fd==1), "%s\n", hname);

  // Write header and data to archive
  xwrite(TT.fd, &hdr, 512);
  if (TT.sparselen>8) {
    char buf[512];

    // write extent overflow blocks
    for (i=8;;i++) {
      int j = (i-8)%42;

      if (!j || i==TT.sparselen) {
        if (i!=8) {
          if (i!=TT.sparselen) buf[504] = 1;
          xwrite(TT.fd, buf, 512);
        }
        if (i==TT.sparselen) break;
        memset(buf, 0, sizeof(buf));
      }
      itoo(buf+12*j, 12, TT.sparse[i]);
    }
  }
  TT.sparselen >>= 1;
  if (hdr.type == '0' || hdr.type == 'S') {
    // the data stored: the whole file, or a sparse file's extents (padded
    // by their own length, not the file's)
    long long stored = st->st_size;

    if (hdr.type == '0') xsendfile_pad(fd, TT.fd, st->st_size);
    else for (stored = i = 0; i<TT.sparselen; i++) {
      if (TT.sparse[i*2] != lseek(fd, TT.sparse[i*2], SEEK_SET))
        perror_msg("%s: seek %lld", name, TT.sparse[i*2]);
      xsendfile_pad(fd, TT.fd, TT.sparse[i*2+1]);
      stored += TT.sparse[i*2+1];
    }
    if (stored%512) writeall(TT.fd, toybuf, (512-(stored%512)));
    close(fd);
  }
  recurse = !FLAG(no_recursion);

done:
  free(xfname);
  free(name);

  if (FLAG(one_file_system) && node->parent
      && node->parent->st.st_dev != node->st.st_dev) recurse = 0;
  return recurse*(DIRTREE_RECURSE|DIRTREE_SYMFOLLOW*FLAG(h));
}

static void wsettime(char *s, struct timespec stamp)
{
  struct timespec times[2] = {stamp, stamp};

  if (utimensat(AT_FDCWD, s, times, AT_SYMLINK_NOFOLLOW))
    perror_msg("settime %lld %s", (long long)stamp.tv_sec, s);
}

static void freedup(char **to, char *from)
{
  free(*to);
  *to = xstrdup(from);
}

// Do pending directory utimes(), NULL to flush all.
static int dirflush(char *name, int isdir)
{
  char *s = 0, *ss;

  // Barf if name not in TT.cwd
  if (name) {
    if (!(ss = s = xabspath(name, isdir ? ABS_LAST : 0))) {
      error_msg("'%s' bad symlink", name);

      return 1;
    }
    if (TT.cwd[1] && (!strstart(&ss, TT.cwd) || (*ss && *ss!='/'))) {
      error_msg("'%s' %s not under '%s'", name, s, TT.cwd);
      free(s);

      return 1;
    }

    // --restrict means first entry extracted is what everything must be under
    if (FLAG(restrict)) {
      freedup(&TT.cwd, s);
      TT.restricted = 1;
      toys.optflags ^= FLAG_restrict;
    }
    // use resolved name so trailing / is stripped
    if (isdir) {
      struct stat st;

      // Keep the entry and its metadata under -k. Otherwise ask the policy
      // before removing a conflicting file or link (core/vp.c).
      if (!lstat(s, &st)) {
        if (FLAG(k)) {
          free(s);
          return 1;
        }
        if (!S_ISDIR(st.st_mode)) {
          if (vp_askreplace(s)) {
            perror_msg("%s", name);
            free(s);
            return 1;
          }
          unlink(s);
        }
      }
    }
  }

  // Set deferred utimes() for directories this file isn't under.
  // (Files must be depth-first ordered in tarball for this to matter.)
  while (TT.dirs) {

    // If next file is under (or equal to) this dir, keep waiting
    if (name && strstart(&ss, ss = s) && (!*ss || *ss=='/')) break;

    wsettime(TT.dirs->str+sizeof(struct timespec), *(struct timespec *)TT.dirs->str);
    free(llist_pop(&TT.dirs));
  }
  free(s);

  // name was under TT.cwd
  return 0;
}

// Archive order can differ from operand order. Finish relative timestamps
// in the old directory and keep --restrict anchored at its first member.
static void change_dir(int cd)
{
  if (cd == TT.current) return;
  dirflush(0, 0);
  if (fchdir(TT.dirfds[cd])) perror_exit("chdir");
  TT.current = cd;
  if (!TT.restricted) {
    free(TT.cwd);
    TT.cwd = xgetcwd();
  }
}

// write data to file
static void sendfile_sparse(int fd)
{
  long long len, used = 0, sent, put, pos = 0;
  int i = 0, j;
  int append = TT.sparselen && (fcntl(fd, F_GETFL)&O_APPEND);

  do {
    if (TT.sparselen) {
      long long offset = TT.sparse[i*2];
      off_t end;

      len = TT.sparse[i*2+1];
      if (offset<pos || len<0 || len>TT.hdr.size-used || offset>LLONG_MAX-len)
        error_exit("sparse overflow");
      // Standard output may already contain earlier members. Fill only the
      // gap since the last extent, keeping the stored length for the copy.
      if (append || (end = lseek(fd, offset-pos, SEEK_CUR))==-1) {
        while (pos<offset) {
          j = (offset-pos>3072) ? 3072 : offset-pos;
          if (j != writeall(fd, toybuf+512, j)) goto write_error;
          pos += j;
        }
      } else if (!len && ftruncate(fd, end)) perror_msg("ftruncate");
      pos = offset+len;
    } else len = TT.hdr.size;

    // (dialectsh: a failed read of the archive is not the end of it)
    if ((put = sendfile_len(TT.fd, fd, len, &sent)) == -2)
      perror_exit("read error");
    used += sent;
    if (put != len) {
      if (put>=0) error_exit("%s: unexpected EOF", TT.hdr.name);
write_error:
      perror_msg("%s: write", TT.hdr.name);
      skippy(TT.hdr.size-used);

      break;
    }
  } while (++i<TT.sparselen);
}

static void extract_to_disk(char *name)
{
  int ala = TT.hdr.mode;

  if (dirflush(name, S_ISDIR(ala))) {
    if (S_ISREG(ala) && !TT.hdr.link_target) skippy(TT.hdr.size);

    return;
  }

  // dialectsh: under a policy or untrusted code no open event sees a hard link
  // (a second path to a file the policy may deny) or a device node: refused,
  // before anything at that name is removed
  if (vp_restricted() && ((S_ISREG(ala) && TT.hdr.link_target)
      || !(S_ISREG(ala) || S_ISDIR(ala) || S_ISLNK(ala)))) {
    if (S_ISREG(ala)) error_msg("refused hard link '%s' -> '%s' (policy or untrusted)", name, TT.hdr.link_target);
    else error_msg("refused special file '%s' (policy or untrusted)", name);
    return;
  }

  // create path before file if necessary
  if (strrchr(name, '/') && mkpath(name) && errno!=EEXIST) {
    perror_msg("%s: can't mkdir", name);
    return skippy(TT.hdr.size);
  }

  // dialectsh: what is there is removed, so a policy is asked about writing
  // that name first (core/vp.c)
  struct stat st;
  if (!FLAG(k) && !S_ISDIR(ala) && !lstat(name, &st)) {
    struct stat target;

    // Stripping or transforming both names can leave the link already in place.
    if (S_ISREG(ala) && TT.hdr.link_target && !lstat(TT.hdr.link_target, &target)
        && same_file(&st, &target)) return;
    if (vp_askreplace(name)) {
      perror_msg("%s", name);
      return skippy(TT.hdr.size);
    }
  }

  // dialectsh: a hard link whose target is missing must not cost the file
  // already there
  struct stat lt;
  if (S_ISREG(ala) && TT.hdr.link_target && lstat(TT.hdr.link_target, &lt)
      && !FLAG(k) && !lstat(name, &st)) {
    perror_msg("can't link '%s' -> '%s'", name, TT.hdr.link_target);
    return;
  }

  // dialectsh: an empty symlink target is refused before the file there goes
  if (S_ISLNK(ala) && (!TT.hdr.link_target || !*TT.hdr.link_target))
    return error_msg("can't link '%s': empty link target", name);

  // dialectsh: a hard link target must resolve inside the destination, as a
  // name; checked before the file already there is removed
  if (S_ISREG(ala) && TT.hdr.link_target) {
    char *abs = xabspath(TT.hdr.link_target, 0), *ss = abs;

    if (!abs || (TT.cwd[1] && (!strstart(&ss, TT.cwd) || (*ss && *ss!='/')))) {
      error_msg("'%s' link target '%s' not under '%s'", name, TT.hdr.link_target, TT.cwd);
      free(abs);
      return;
    }
    free(abs);
  }

  // remove old file, if exists
  if (!FLAG(k) && !S_ISDIR(ala) && rmdir(name) && errno!=ENOENT && unlink(name))
    return perror_msg("can't remove: %s", name);

  if (S_ISREG(ala)) {
    // hardlink?
    if (TT.hdr.link_target) {
      if (link(TT.hdr.link_target, name))
        return perror_msg("can't link '%s' -> '%s'", name, TT.hdr.link_target);
    // write contents
    } else {
      int fd = WARN_ONLY|O_WRONLY|O_CREAT|(FLAG(overwrite) ? O_TRUNC : O_EXCL);

      if ((fd = xcreate(name, fd, 0700)) == -1) return skippy(TT.hdr.size);
      sendfile_sparse(fd);
      close(fd);
    }
  } else if (S_ISDIR(ala)) {
    if ((mkdir(name, 0700) == -1) && errno != EEXIST)
      return perror_msg("%s: can't create", name);
  } else if (S_ISLNK(ala)) {
    if (symlink(TT.hdr.link_target, name))
      return perror_msg("can't link '%s' -> '%s'", name, TT.hdr.link_target);
  } else if (mknod(name, ala&~toys.old_umask, TT.hdr.device))
    return perror_msg("can't create '%s'", name);

  // Set ownership
  if (!FLAG(o) && !geteuid()) {
    int u = TT.hdr.uid, g = TT.hdr.gid;

    if (TT.owner) TT.hdr.uid = TT.ouid;
    else if (!FLAG(numeric_owner) && *TT.hdr.uname) {
      struct passwd *pw = bufgetpwnamuid(TT.hdr.uname, 0);
      if (pw) TT.hdr.uid = pw->pw_uid;
    }

    if (TT.group) TT.hdr.gid = TT.ggid;
    else if (!FLAG(numeric_owner) && *TT.hdr.uname) {
      struct group *gr = bufgetgrnamgid(TT.hdr.gname, 0);
      if (gr) TT.hdr.gid = gr->gr_gid;
    }

    if (lchown(name, u, g)) perror_msg("chown %d:%d '%s'", u, g, name);;
  }

  if (!S_ISLNK(ala)) chmod(name, FLAG(p) ? ala : ala&0777&~toys.old_umask);

  // Apply mtime.
  if (!FLAG(m)) {
    if (S_ISDIR(ala)) {
      struct string_list *sl;

      // Writing files into a directory changes directory timestamps, so
      // defer mtime updates until contents written.

      sl = xmalloc(sizeof(struct string_list)+sizeof(struct timespec)+strlen(name)+1);
      *(struct timespec *)sl->str = (struct timespec){TT.hdr.mtime, TT.hdr.mtime_nsec};
      strcpy(sl->str+sizeof(struct timespec), name);
      sl->next = TT.dirs;
      TT.dirs = sl;
    } else wsettime(name, (struct timespec){TT.hdr.mtime, TT.hdr.mtime_nsec});
  }
}

// (dialectsh: a name as GNU tar lists it: backslash, \a\b\f\n\r\t\v and the
// bytes that do not make a printable character in the locale as escapes)
static void tar_putname(FILE *out, char *s)
{
  char *esc = "\\\a\b\f\n\r\t\v", *e;
  unsigned wc;
  int len;

  while (*s) {
    unsigned char c = *s;

    if ((e = strchr(esc, c))) fprintf(out, "\\%c", "\\abfnrtv"[e-esc]);
    else if (c>=0x80 && MB_CUR_MAX>1 && (len = utf8towc(&wc, s, 4))>0
             && iswprint(wc)) {
      fwrite(s, len, 1, out);
      s += len;
      continue;
    } else if (c<32 || c>=127) fprintf(out, "\\%03o", c);
    else fputc(c, out);
    s++;
  }
}

// A run of slashes separates two components, including in hard-link targets.
static char *strip_components(char *name)
{
  long n = TT.strip;

  if (n) name += strspn(name, "/");
  while (n-- && *name) {
    name += strcspn(name, "/");
    name += strspn(name, "/");
  }
  return name;
}

static void unpack_tar(char *first)
{
  struct tar_operand *operand;
  struct tar_hdr tar;
  int i, sefd = -1, and = 0, have_mtime = 0, sparse_v0 = 0;
  struct timespec pax_mtime;
  long long pax_size = -1;
  unsigned maj, min;
  char *s, *name;

  for (;;) {
    if (first) {
      memcpy(&tar, first, i = 512);
      first = 0;
    } else {
      // align to next block and read it
      if (TT.hdr.size%512) skippy(512-TT.hdr.size%512);
      i = readall(TT.fd, &tar, 512);
    }

    if (i && i!=512) error_exit("short header");

    // Two consecutive empty headers ends tar even if there's more data
    if (!i || !*tar.name) {
      if (!i || and++) return;
      TT.hdr.size = 0;
      continue;
    }
    // ensure null temination even of pathological packets
    tar.padd[0] = and = 0;

    // Is this a valid TAR header?
    if (!is_tar_header(&tar)) error_exit("bad header");
    TT.hdr.size = OTOI(tar.size);

    // If this header isn't writing something to the filesystem
    if ((tar.type<'0' || tar.type>'7') && tar.type!='S'
        && (*tar.magic && tar.type))
    {
      // Skipping a large PAX header can discard the member's sparse map.
      if (FLAG(x) && tar.type=='x' && TT.hdr.size>1<<20)
        error_exit("PAX header exceeds 1 MiB");
      // Skip to next record if unknown type or payload > 1 megabyte
      if (!strchr("KLx", tar.type) || TT.hdr.size>1<<20) skippy(TT.hdr.size);
      // Read link or long name
      else if (tar.type != 'x')
        alloread(tar.type=='K'?&TT.hdr.link_target:&TT.hdr.name, TT.hdr.size);
      // Loop through 'x' payload records in "LEN NAME=VALUE\n" format
      else {
        char *p, *pp, *buf = 0;
        unsigned i, len, n;

        alloread(&buf, TT.hdr.size);
        for (p = buf; (p-buf)<TT.hdr.size; p += len) {
          i = TT.hdr.size-(p-buf);
          if (1!=sscanf(p, "%u %n", &len, &n) || len<n+4 || len>i || n>i) {
            error_msg("bad header");
            break;
          }
          p[len-1] = 0;
          pp = p+n;
          // Ignore "RHT." prefix, if any.
          strstart(&pp, "RHT.");
          if ((FLAG(selinux) && !(FLAG(t)|FLAG(O)))
              && strstart(&pp, "security.selinux="))
          {
            i = strlen(pp);
            sefd = xopen("/proc/self/attr/fscreate", O_WRONLY|WARN_ONLY);
            if (sefd==-1 ||  i!=write(sefd, pp, i))
              perror_msg("setfscreatecon %s", pp);
          } else if (strstart(&pp, "mtime=")) {
            char *end;
            long ns = 0, scale = 100000000;
            long long sec;
            int negative = *pp=='-';

            errno = 0;
            sec = strtoll(pp, &end, 10);
            if (errno || end==pp) error_exit("bad PAX mtime");
            if (*end=='.') {
              if (!isdigit(*++end)) error_exit("bad PAX mtime");
              while (isdigit(*end)) {
                ns += (*end++-'0')*scale;
                scale /= 10;
              }
            }
            if (*end || (negative && ns && sec==LLONG_MIN)) error_exit("bad PAX mtime");
            if (negative && ns) sec--, ns = 1000000000-ns;
            pax_mtime = (struct timespec){sec, ns};
            have_mtime = 1;
          // (dialectsh: the member's size, over the ustar field's: a file of
          // 8 GiB or more has it only here, and was cut short)
          } else if (strstart(&pp, "size=")) {
            char *end;

            errno = 0;
            pax_size = strtoll(pp, &end, 10);
            if (errno || end==pp || *end || pax_size<0)
              error_exit("bad PAX size");
          } else if (strstart(&pp, "path=")) freedup(&TT.hdr.name, pp);
          // (dialectsh: the link's target too, over the ustar field's)
          else if (strstart(&pp, "linkpath="))
            freedup(&TT.hdr.link_target, pp);
          // PAX 0.x stores extents in attributes, 1.0 in the member data.
          else if (strstart(&pp, "GNU.sparse.size=") || strstart(&pp, "GNU.sparse.map=")
                   || strstart(&pp, "GNU.sparse.offset=")) sparse_v0 = 1;
          else if (strstart(&pp, "GNU.sparse.name=")) freedup(&TT.hdr.name, pp);
          else if (strstart(&pp, "GNU.sparse.realsize="))
            TT.hdr.oldsparse = atoll(pp);
        }
        free(buf);
      }

      continue;
    }
    if (pax_size >= 0) {
      TT.hdr.size = pax_size;
      pax_size = -1;
    }

    // Handle sparse file type
    TT.sparselen = 0;
    if (tar.type == 'S') {
      char sparse[512];
      int max = 8;

      // Load 4 pairs of offset/len from S block, plus 21 pairs from each
      // continuation block, list says where to seek/write sparse file contents
      s = 386+(char *)&tar;
      *sparse = i = 0;

      for (;;) {
        if (!(TT.sparselen&511))
          TT.sparse = xrealloc(TT.sparse, (TT.sparselen+512)*sizeof(long long));

        // If out of data in block check continue flag, stop or load next block
        if (++i>max || !*s) {
          if (!(*sparse ? sparse[504] : ((char *)&tar)[482])) break;
          xreadall(TT.fd, s = sparse, 512);
          max = 41;
          i = 0;
        }
        // Load next entry
        TT.sparse[TT.sparselen++] = otoi(s, 12);
        s += 12;
      }

      // Odd number of entries (from corrupted tar) would be dropped here
      TT.sparselen /= 2;
      if (TT.sparselen)
        TT.hdr.ssize = TT.sparse[2*TT.sparselen-1]+TT.sparse[2*TT.sparselen-2];
    } else {
      TT.hdr.ssize = TT.hdr.size;

      // Handle GNU sparse PAX 1.0
      if (TT.hdr.oldsparse>0) {
        char sparse[512], c;
        long long ll = 0, msize = TT.hdr.size;

        s = sparse+512;
        for (i = 0;;) {
          if (s == sparse+512) {
            if (TT.hdr.size<512) break;
            xreadall(TT.fd, s = sparse, 512);
            TT.hdr.size -= 512;
          } else if (!(c = *s++)) break;
          else if (isdigit(c)) {
            if (ll>LLONG_MAX/10-1) {
              toys.exitval = 2;
              error_exit("bad sparse map");
            }
            ll = (10*ll)+c-'0';
          }
          else {
            if (!TT.sparselen) {
              // (dialectsh: the count comes from the archive, bound it)
              // each entry is two numbers of at least a digit and a newline
              if (ll<0 || ll>4000000 || ll>msize/4) {
                toys.exitval = 2;
                error_exit("bad sparse map");
              }
              free(TT.sparse);
              TT.sparse = xzalloc((ll+1)*2*sizeof(long long));
              TT.sparselen = ll;
            } else TT.sparse[i++] = ll;
            ll = 0;
            if (i >= TT.sparselen*2) break;
          }
        }
        if (TT.sparselen) {
          ll = TT.sparse[2*(TT.sparselen-1)]+TT.sparse[2*TT.sparselen-1];
          if (TT.hdr.oldsparse>ll)
            TT.sparse[2*TT.sparselen++] = TT.hdr.oldsparse;
        }
        // dialectsh: the member's size is the real one, not the stored one
        ll = TT.sparselen ? TT.sparse[2*TT.sparselen-1]
          +TT.sparse[2*TT.sparselen-2] : 0;
        TT.hdr.ssize = TT.hdr.oldsparse>ll ? TT.hdr.oldsparse : ll;
        TT.hdr.oldsparse = 0;
      }
    }

    // At this point, we have something to output. Convert metadata.
    TT.hdr.mode = OTOI(tar.mode)&0xfff;
    if (tar.type == 'S' || !tar.type || !*tar.magic) TT.hdr.mode |= 0x8000;
    else TT.hdr.mode |= (char []){8,8,10,2,6,4,1,8}[tar.type-'0']<<12;
    TT.hdr.uid = OTOI(tar.uid);
    TT.hdr.gid = OTOI(tar.gid);
    TT.hdr.mtime = have_mtime ? pax_mtime.tv_sec : OTOI(tar.mtime);
    TT.hdr.mtime_nsec = have_mtime ? pax_mtime.tv_nsec : 0;
    maj = OTOI(tar.major);
    min = OTOI(tar.minor);
    TT.hdr.device = dev_makedev(maj, min);
    TT.hdr.uname = xstrndup(TT.owner ? : tar.uname, sizeof(tar.uname));
    TT.hdr.gname = xstrndup(TT.group ? : tar.gname, sizeof(tar.gname));

    if (TT.owner) TT.hdr.uid = TT.ouid;
    else if (!FLAG(numeric_owner)) {
      struct passwd *pw = bufgetpwnamuid(TT.hdr.uname, 0);
      if (pw && (TT.owner || !FLAG(numeric_owner))) TT.hdr.uid = pw->pw_uid;
    }

    if (TT.group) TT.hdr.gid = TT.ggid;
    else if (!FLAG(numeric_owner)) {
      struct group *gr = bufgetgrnamgid(TT.hdr.gname, 0);
      if (gr) TT.hdr.gid = gr->gr_gid;
    }

    if (!TT.hdr.link_target && *tar.link)
      TT.hdr.link_target = xstrndup(tar.link, sizeof(tar.link));
    if (!TT.hdr.name) {
      // Glue prefix and name fields together with / if necessary
      i = (tar.type=='S') ? 0 : strnlen(tar.prefix, sizeof(tar.prefix));
      TT.hdr.name = xmprintf("%.*s%s%.*s", i, tar.prefix,
        (i && tar.prefix[i-1] != '/') ? "/" : "",
        (int)sizeof(tar.name), tar.name);
    }

    // Old broken tar recorded dir as "file with trailing slash"
    if (S_ISREG(TT.hdr.mode) && (s = strend(TT.hdr.name, "/"))) {
      *s = 0;
      TT.hdr.mode = (TT.hdr.mode & ~S_IFMT) | S_IFDIR;
    }

    // Non-regular files don't have contents stored in archive.
    if ((TT.hdr.link_target && *TT.hdr.link_target)
      || (tar.type && !S_ISREG(TT.hdr.mode)))
        TT.hdr.size = 0;

    // Files are seen even if excluded, so check them here.
    // dialectsh: the first operand (in command line order) that matches is
    // marked found, as GNU tar; the list keeps its order
    operand = (struct tar_operand *)filter(TT.incl, TT.hdr.name);
    if (operand) operand->hit = 1;

    // Skip excluded files, filtering on the untransformed name.
    if (filter(TT.excl, name = TT.hdr.name) || (TT.incl && !operand)) {
      skippy(TT.hdr.size);
      goto done;
    }
    if (operand) change_dir(operand->cd);

    // We accept --show-transformed but always do, so it's a NOP.
    name = TT.hdr.name;
    if (xform(&name, 'r')) {
      free(TT.hdr.name);
      TT.hdr.name = name;
    }
    if ((i = "\0hs"[stridx("12", tar.type)+1])) xform(&TT.hdr.link_target, i);

    // dialectsh: a member with too few components is skipped whatever its
    // type, and a hard link's target loses as many, as GNU tar (a short file
    // name overwrote a file of that name at the top)
    name = strip_components(name);
    if (*name && TT.strip && tar.type == '1' && TT.hdr.link_target) {
      char *l = strip_components(TT.hdr.link_target);

      if (!*l) *name = 0;
      memmove(TT.hdr.link_target, l, strlen(l)+1);
    }

    if (!*name) skippy(TT.hdr.size);
    else if (FLAG(t)) {
      if (FLAG(v)) {
        struct tm *lc = localtime(TT.mtime ? &TT.mtt : &TT.hdr.mtime);
        char perm[12], gname[12];

        mode_to_string(TT.hdr.mode, perm);
        printf("%s", perm);
        sprintf(perm, "%u", TT.hdr.uid);
        sprintf(gname, "%u", TT.hdr.gid);
        printf(" %s/%s ", *TT.hdr.uname ? TT.hdr.uname : perm,
          *TT.hdr.gname ? TT.hdr.gname : gname);
        if (tar.type=='3' || tar.type=='4') printf("%u,%u", maj, min);
        else printf("%9lld", TT.hdr.ssize);
        sprintf(perm, ":%02d", lc->tm_sec);
        printf("  %d-%02d-%02d %02d:%02d%s ", 1900+lc->tm_year, 1+lc->tm_mon,
          lc->tm_mday, lc->tm_hour, lc->tm_min, FLAG(full_time) ? perm : "");
      }
      // (dialectsh: link targets only with -v, names quoted as GNU tar does)
      tar_putname(stdout, name);
      if (FLAG(v) && TT.hdr.link_target) {
        printf(" %s ", tar.type=='2' ? "->" : "link to");
        tar_putname(stdout, TT.hdr.link_target);
      }
      xputc('\n');
      skippy(TT.hdr.size);
    } else if (sparse_v0) {
      error_msg("%s: unsupported GNU sparse PAX 0.x (use version 1.0)", name);
      skippy(TT.hdr.size);
    } else {
      if (FLAG(v)) {
        FILE *out = FLAG(O) ? stderr : stdout;

        tar_putname(out, name);
        fputc('\n', out);
        xferror(out);
      }
      if (FLAG(O)) sendfile_sparse(1);
      else if (FLAG(to_command)) {
        if (S_ISREG(TT.hdr.mode)) {
          int fd, pid;

          xsetenv("TAR_FILETYPE", "f");
          xsetenv(xmprintf("TAR_MODE=%o", TT.hdr.mode), 0);
          xsetenv(xmprintf("TAR_SIZE=%lld", TT.hdr.ssize), 0);
          xsetenv("TAR_FILENAME", name);
          xsetenv("TAR_UNAME", TT.hdr.uname);
          xsetenv("TAR_GNAME", TT.hdr.gname);
          xsetenv(xmprintf("TAR_MTIME=%llo", (long long)TT.hdr.mtime), 0);
          xsetenv(xmprintf("TAR_UID=%o", TT.hdr.uid), 0);
          xsetenv(xmprintf("TAR_GID=%o", TT.hdr.gid), 0);

          pid = xpopen((char *[]){"sh", "-c", TT.to_command, NULL}, &fd, 0);
          // TODO: short write exits tar here, other skips data.
          sendfile_sparse(fd);
          close(fd);
          fd = xpclose_both(pid, 0);
          if (fd) error_msg("%d: Child returned %d", pid, fd);
        }
      } else extract_to_disk(name);
    }

done:
    have_mtime = sparse_v0 = 0;
    if (sefd != -1) {
      // zero length write resets fscreate context to default
      (void)write(sefd, 0, 0);
      close(sefd);
      sefd = -1;
    }
    free(TT.hdr.name);
    free(TT.hdr.link_target);
    free(TT.hdr.uname);
    free(TT.hdr.gname);
    TT.hdr.name = TT.hdr.link_target = 0;
  }
}

static void add_pattern(struct double_list **list, char *name, long long flags)
{
  struct tar_operand *op = xzalloc(sizeof(*op));
  size_t i = strlen(name);

  if (list==&TT.incl) while (i>1 && name[i-1]=='/') i--;
  op->node.data = xstrndup(name, i);
  op->cd = TT.ncd;
  op->flags = flags;
  dlist_add_nomalloc(list, &op->node);
}

static void read_patterns(struct double_list **list, char *file, long long flags)
{
  int fd = xopenro(file), delim = list==&TT.incl && (flags&FLAG_null) ? 0 : '\n';
  FILE *fp = fd ? xfdopen(fd, "r") : stdin;
  char *line = 0;
  size_t size = 0;
  ssize_t len;

  while ((len = getdelim(&line, &size, delim, fp))>0) {
    if (list==&TT.incl && delim && memchr(line, 0, len)) {
      toys.exitval = 2;
      error_exit("NUL in '%s' (use --null before -T)", file);
    }
    if (line[len-1]==delim) line[len-1] = 0;
    add_pattern(list, line, flags);
  }
  if (ferror(fp)) {
    toys.exitval = 2;
    perror_exit("reading '%s'", file);
  }
  free(line);
  if (fd) fclose(fp);
}

// args.c has already checked long options and resolved ambiguous prefixes.
// Replay the positional switches alongside the parsed operands and lists.
static void pattern_option(char *word, long long *incl, long long *excl)
{
  static const struct {
    const char *name;
    long long flag, clear;
  } opts[] = {
    {"wildcards", FLAG_wildcards}, {"no-wildcards", FLAG_no_wildcards, FLAG_wildcards},
    {"wildcards-match-slash", FLAG_wildcards_match_slash},
    {"no-wildcards-match-slash", FLAG_no_wildcards_match_slash, FLAG_wildcards_match_slash},
    {"anchored", FLAG_anchored}, {"no-anchored", FLAG_no_anchored, FLAG_anchored},
    {"ignore-case", FLAG_ignore_case}, {"no-ignore-case", FLAG_no_ignore_case, FLAG_ignore_case},
    {"no-recursion", FLAG_no_recursion}, {"null", FLAG_null}
  };
  int i;
  size_t len;

  if (!strstart(&word, "--") || !*word) return;
  len = strlen(word);
  for (i = 0; i<ARRAY_LEN(opts); i++) {
    if (!(toys.optflags&opts[i].flag) || strncmp(word, opts[i].name, len)) continue;
    *incl = (*incl & ~opts[i].clear) | opts[i].flag;
    *excl = (*excl & ~opts[i].clear) | opts[i].flag;
    break;
  }
}

static char *get_archiver()
{
  return TT.I ? : FLAG(z)?"gzip" : FLAG(j)?"bzip2" : FLAG(Z)?"zstd" : "xz";
}

// args.c points into the original argument for attached option values.
static int option_value(char *word, struct arg_list *opt)
{
  return opt && (uintptr_t)opt->arg-(uintptr_t)word <= strlen(word);
}

void tar_main(void)
{
  char *s, **xfsed, **args = toys.optargs, **word;
  char *archive = TT.f ? TT.f->arg : 0;
  int len = 0, ii;
  long long incl = FLAG_anchored|FLAG_wildcards_match_slash;
  long long excl = FLAG_wildcards|FLAG_wildcards_match_slash;

  // Needed when extracting to command
  signal(SIGPIPE, SIG_IGN);

  // Get possible early errors out of the way
  if (FLAG(k) && FLAG(overwrite)) {
    toys.exitval = 2;
    error_exit("-k conflicts with --overwrite");
  }
  if (!geteuid() && !FLAG(no_same_permissions)) toys.optflags |= FLAG_p;
  if (FLAG(no_same_permissions)) toys.optflags &= ~FLAG_p;
  if (TT.owner) {
    if (!(s = strchr(TT.owner, ':'))) TT.ouid = xgetuid(TT.owner);
    else {
      TT.owner = xstrndup(TT.owner, s++-TT.owner);
      TT.ouid = atolx_range(s, 0, INT_MAX);
    }
  }
  if (TT.group) {
    if (!(s = strchr(TT.group, ':'))) TT.ggid = xgetgid(TT.group);
    else {
      TT.group = xstrndup(TT.group, s++-TT.group);
      TT.ggid = atolx_range(s, 0, INT_MAX);
    }
  }
  if (TT.mtime) xparsedate(TT.mtime, &TT.mtt, (void *)&s, 1);

  toys.exitval = 2;
  if (TT.f && TT.f->next) error_exit("multiple archive files");
  if (TT.strip<0) error_exit("--strip-components needs a nonnegative count");
  while (TT.mode) {
    s = TT.mode->arg;
    // Listing and extraction only validate the operand. A numeric change
    // has the same octal range as an absolute mode.
    if (!FLAG(c) && *s && strchr("+-=", *s) && isdigit(s[1])) s++;
    string_to_mode(s, 0);
    if (!TT.mode->next) break;
    TT.mode = TT.mode->next;
  }
  for (; TT.sort; TT.sort = TT.sort->next) {
    s = TT.sort->arg;
    if (!s || !strcmp(s, "name")) toys.optflags |= FLAG_sort;
    else if (!strcmp(s, "none")) toys.optflags &= ~FLAG_sort;
    else if (!FLAG(t) || strcmp(s, "inode"))
      error_exit("unsupported sort '%s' (use name or none)", s);
  }
  toys.exitval = 0;

  // Merge operands, patterns and -C in argv order. Hold each directory
  // relative to the preceding one, leaving -f and -T relative to the caller.
  if (TT.C) {
    struct arg_list *c = TT.C;

    for (ii = 1; c; c = c->next) ii++;
    TT.dirfds = xmalloc(ii*sizeof(int));
    TT.dirfds[0] = xopen(".", O_PATH|O_DIRECTORY);
  }
  for (word = toys.argv+1; *word; word++) {
    if (*word == *args) add_pattern(&TT.incl, *args++, incl);
    else if (option_value(*word, TT.exclude)) {
      add_pattern(&TT.excl, TT.exclude->arg, excl);
      TT.exclude = TT.exclude->next;
    } else if (option_value(*word, TT.X)) {
      read_patterns(&TT.excl, TT.X->arg, excl);
      TT.X = TT.X->next;
    } else if (option_value(*word, TT.C)) {
      int fd;

      if (TT.incl && !*args && !TT.T) {
        if (FLAG(c)) {
          error_msg("-C '%s' has no following operand", TT.C->arg);
          toys.exitval = 2;
        }
        TT.C = TT.C->next;
        continue;
      }
      fd = openat(TT.dirfds[TT.ncd], TT.C->arg, O_PATH|O_DIRECTORY);
      if (fd < 0) {
        toys.exitval = 2;
        perror_exit("chdir '%s'", TT.C->arg);
      }
      TT.dirfds[++TT.ncd] = fd;
      TT.C = TT.C->next;
    } else if (option_value(*word, TT.T)) {
      // -T is always --verbatim-files-from: no quote removal or -arg handling
      read_patterns(&TT.incl, TT.T->arg, incl);
      TT.T = TT.T->next;
    } else if (*word!=archive && *word!=TT.I) pattern_option(*word, &incl, &excl);
  }

  // If include file list empty, don't create empty archive
  if (FLAG(c)) {
    if (!TT.incl && !FLAG(T)) error_exit("empty archive");
    TT.fd = 1;
  }

  if (TT.xform) {
    struct arg_list *al;

    for (ii = 0, al = TT.xform; al; al = al->next) ii++;
    xfsed = xmalloc((ii+2)*2*sizeof(char *));
    xfsed[0] = "sed";
    xfsed[1] = "--tarxform";
    for (ii = 2, al = TT.xform; al; al = al->next) {
      xfsed[ii++] = "-e";
      xfsed[ii++] = al->arg;
    }
    xfsed[ii] = 0;
    {
      // Check every expression at EOF before opening the archive or sending names.
      int fd, pid = xpopen(xfsed, &fd, 0);

      if (xpclose(pid, fd)) {
        toys.exitval = 2;
        error_exit("bad xform");
      }
    }
    TT.xfpipe[0] = TT.xfpipe[1] = -1;
    xpopen_both(xfsed, TT.xfpipe);
    free(xfsed);
  }

  // nommu reentry for nonseekable input skips this, parent did it for us
  if (toys.stacktop) {
    if (archive && strcmp(archive, "-"))
      TT.fd = xcreate(archive, TT.fd*(O_WRONLY|O_CREAT|O_TRUNC),
                      0666&~toys.old_umask);
  }

  // Get destination directory
  TT.cwd = xgetcwd();
  if (!TT.incl) change_dir(TT.ncd);

  // Remember archive inode so we don't overwrite it or add it to itself
  {
    struct stat st;

    if (!fstat(TT.fd, &st)) {
      TT.archive_di.ino = st.st_ino;
      TT.archive_di.dev = st.st_dev;
    }
  }

  // Are we reading?
  if (FLAG(x)||FLAG(t)) {
    char *hdr = 0;

    // autodetect compression type when not specified
    if (!(FLAG(j)||FLAG(z)||FLAG(I)||FLAG(J)||FLAG(Z))) {
      // dialectsh: the whole first block (or all there is before EOF), as a
      // pipe can hand it over in several reads
      len = readall(TT.fd, hdr = toybuf+sizeof(toybuf)-512, 512);
      if (len<0) perror_exit("xread");
      // dialectsh: a first block of zeroes is an archive with no member (as
      // tar -c writes when it leaves everything out), as GNU tar reads it
      for (ii = 0; len==512 && ii<512 && !hdr[ii]; ii++);
      if (ii==512) {
        if (!lseek(TT.fd, -len, SEEK_CUR)) hdr = 0;
      } else if (len!=512 || !is_tar_header(hdr)) {
        // detect gzip and bzip signatures
        if (SWAP_BE16(*(short *)hdr)==0x1f8b) toys.optflags |= FLAG_z;
        else if (!smemcmp(hdr, "BZh", 3)) toys.optflags |= FLAG_j;
        else if (!smemcmp(hdr, "\x28\xb5\x2f\xfd", 4)) toys.optflags|=FLAG_Z;
        else if (peek_be(hdr, 7) == 0xfd377a585a0000ULL) toys.optflags |= FLAG_J;
        else {
          // (dialectsh: GNU tar's message and status 2)
          toys.exitval = 2;
          error_exit("This does not look like a tar archive");
        }

        // if we can seek back we don't need to loop and copy data
        if (!lseek(TT.fd, -len, SEEK_CUR)) hdr = 0;
        // (dialectsh: one that cannot be read again from its start, a pipe,
        // would need a forked copy of tar to feed the decompressor, which a
        // threaded utility cannot make: GNU tar's message and status 2, as
        // GNU tar refuses it too)
        else {
          error_msg("Archive is compressed. Use %s option", FLAG(z) ? "-z"
            : FLAG(j) ? "-j" : FLAG(J) ? "-J" : "--zstd");
          toys.exitval = 2;
          error_exit("Error is not recoverable: exiting now");
        }
      }
    }

    if (FLAG(j)||FLAG(z)||FLAG(I)||FLAG(J)||FLAG(Z)) {
      int pipefd[2] = {hdr ? -1 : TT.fd, -1}, i, pid;
      struct string_list *zcat = FLAG(I) ? 0 : find_in_path(getenv("PATH"),
        FLAG(z)?"zcat" : FLAG(j)?"bzcat" : FLAG(Z)?"zstdcat" : "xzcat");

      // Toybox provides more decompressors than compressors, so try them first
      TT.pid = xpopen_both(zcat ? (char *[]){zcat->str, 0} :
        (char *[]){get_archiver(), "-d", 0}, pipefd);
      if (CFG_TOYBOX_FREE) llist_traverse(zcat, free);

      if (!hdr) {
        // If we could seek, child gzip inherited fd and we read its output
        close(TT.fd);
        TT.fd = pipefd[1];

      } else {

        // If we autodetected type but then couldn't lseek to put the data back
        // we have to loop reading data from TT.fd and pass it to gzip ourselves
        // (starting with the block of data we read to autodetect).

        // dirty trick: move gzip input pipe to stdin so child closes spare copy
        dup2(pipefd[0], 0);
        if (pipefd[0]) close(pipefd[0]);

        // Fork a copy of ourselves to handle extraction (reads from zip output
        // pipe, writes to stdout).
        pipefd[0] = pipefd[1];
        pipefd[1] = 1;
        pid = xpopen_both(0, pipefd);
        close(pipefd[1]);

        // loop writing collated data to zip proc
        xwrite(0, hdr, len);
        for (;;) {
          if ((i = read(TT.fd, toybuf, sizeof(toybuf)))<1) {
            close(0);
            xwaitpid(pid);
            return;
          }
          xwrite(0, toybuf, i);
        }
      }
    }

    unpack_tar(hdr);
    dirflush(0, 0);
    if (FLAG(x) && FLAG(k) && toys.exitval) toys.exitval = 2;
    // Shut up archiver about inability to write all trailing NULs to pipe buf
    while (0<read(TT.fd, toybuf, sizeof(toybuf)));

    // dialectsh: each operand no entry matched is named, as GNU tar, with
    // status 2
    if (TT.incl) {
      struct double_list *dl = TT.incl;

      do {
        if (!((struct tar_operand *)dl)->hit) {
          error_msg("%s: Not found in archive", dl->data);
          toys.exitval = 2;
        }
      } while ((dl = dl->next) != TT.incl);
    }

  // are we writing? (Don't have to test flag here, one of 3 must be set)
  } else {
    struct double_list *dl = TT.incl;

    // autodetect compression type based on -f name. (Use > to avoid.)
    if (archive && !(FLAG(j)||FLAG(z)||FLAG(I)||FLAG(J)||FLAG(Z))) {
      char *tbz[] = {".tbz", ".tbz2", ".tar.bz", ".tar.bz2"};
      if (strend(archive, ".tgz") || strend(archive, ".tar.gz"))
        toys.optflags |= FLAG_z;
      else if (strend(archive, ".txz") || strend(archive, ".tar.xz"))
        toys.optflags |= FLAG_J;
      else if (strend(archive, ".tzst") || strend(archive, ".tar.zst"))
        toys.optflags |= FLAG_Z;
      else for (len = 0; len<ARRAY_LEN(tbz); len++)
        if (strend(archive, tbz[len])) toys.optflags |= FLAG_j;
    }

    if (FLAG(j)||FLAG(z)||FLAG(I)||FLAG(J)||FLAG(Z)) {
      int pipefd[2] = {-1, TT.fd};

      TT.pid = xpopen_both((char *[]){get_archiver(), 0}, pipefd);
      close(TT.fd);
      TT.fd = pipefd[0];
    }
    if (dl) do {
      struct tar_operand *op = (struct tar_operand *)dl;

      change_dir(op->cd);
      toys.optflags = (toys.optflags & ~FLAG_no_recursion) | (op->flags & FLAG_no_recursion);
      TT.warn = 1;
      dirtree_flagread(dl->data,
        DIRTREE_SYMFOLLOW*FLAG(h)|DIRTREE_BREADTH*(FLAG(sort)|FLAG(s)),
        add_to_tar);
    } while (TT.incl != (dl = dl->next));

    writeall(TT.fd, toybuf, 1024);
    close(TT.fd);
  }
  if (TT.dirfds) for (ii = 0; ii <= TT.ncd; ii++) close(TT.dirfds[ii]);
  if (TT.pid) {
    TT.pid = xpclose_both(TT.pid, 0);
    // dialectsh: a failed (de)compressor is fatal, status 2 as GNU tar; a
    // missing member's status stays
    if (TT.pid) {
      error_msg("Child returned status %d", TT.pid);
      toys.exitval = 2;
    }
  }
  if (toys.exitval) error_msg("there were errors (see above)");

  if (CFG_TOYBOX_FREE) {
    llist_traverse(TT.excl, llist_free_double);
    llist_traverse(TT.incl, llist_free_double);
    free(TT.dirfds);
    while(TT.hlc) free(TT.hlx[--TT.hlc].arg);
    free(TT.hlx);
    free(TT.cwd);
    close(TT.fd);
  }
}
