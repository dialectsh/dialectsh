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
 * dialectsh: --get, --preserve-permissions, --gunzip and --ungzip are GNU's
 * other names of -x, -p and -z. (There is no room for another option: 64 flags)
 * Why --exclude pattern but no --include? tar cvzf a.tgz dir --include '*.txt'
 * No --no-null because the args infrastructure isn't ready.

USE_TAR(NEWTOY(tar, "&(recursive-unlink)(exclude-caches)(same-owner)(keep-newer-files)(skip-old-files)(hard-dereference)(exclude-vcs)(utc)(ignore-failed-read)(remove-files)(record-size)#<512(one-file-system)(no-ignore-case)(ignore-case)(show-transformed-names)(selinux)(restrict)(full-time)(no-recursion)(null)(numeric-owner)(no-same-permissions)(overwrite)(exclude)*(sort);*(mode)*(mtime):(group):(owner):(to-command):~(strip-components)(strip)#~(transform)(xform)*~(no-anchored)(anchored)~(no-wildcards)(wildcards)~(no-wildcards-match-slash)(wildcards-match-slash)r(append)u(update)H(format):b(blocking-factor)#<1Z(zstd)o(no-same-owner)p(same-permissions)(preserve-permissions)k(keep-old)(keep-old-files)c(create)h(dereference)x(extract)(get)t(list)v(verbose)J(xz)j(bzip2)z(gzip)(gunzip)(ungzip)S(sparse)O(to-stdout)P(absolute-names)m(touch)X(exclude-from)*T(files-from)*I(use-compress-program):C(directory)*f(file)*as[!jzJa]", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_UMASK|TOYFLAG_ARGFAIL(2)))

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
  struct arg_list *T, *X;
  long b;
  char *H;
  struct arg_list *xform;
  long strip;
  char *to_command, *owner, *group, *mtime;
  struct arg_list *mode, *sort, *exclude;
  long record_size;

  struct double_list *incl, *excl;
  int *dirfds, ncd, current, restricted;

  // dialectsh: a new link or node that is to replace what is there, and the
  // directory it is in
  int tempat;
  char temp[32];
  struct dirlater *dirs;
  char *cwd, **xfsed;
  int fd, ouid, ggid, warn, sparselen, pid, xfpipe[2], ugw, datew;
  long long blocks;
  long rblocks;
  int warned_glob;
  struct tar_removal *rmd, **rmdend;
  char **dirnames;
  int differs, outfd, names, unshown, unfit;
  struct dev_ino archive_di;
  long long *sparse;
  time_t mtt;

  // dialectsh: the prefixes told as removed, the hardlinks seen so far, for
  // --recursive-unlink the directories with something of this run in them, and
  // for -u the names in the archive, each with the newest of its times
  struct tar_set {
    struct tar_seen **bucket;
    unsigned long count, size;
    unsigned long long seed;
  } warned, links, ours, upd;

  // Parsed information about a tar header.
  struct tar_header {
    char *name, *link_target, *uname, *gname, *label;
    long long size, ssize, oldsparse;
    uid_t uid;
    gid_t gid;
    mode_t mode;
    time_t mtime;
    long mtime_nsec;
    dev_t device;
  } hdr;

  // dialectsh: what PAX headers say of the next member (x), and of all that
  // follow (g)
  struct tar_pax {
    char *name, *link, *label;
    long long size, oldsparse;
    struct timespec mtime;
    int timed, sparse;
  } pax, all;

  // (dialectsh: the GNU sparse PAX 0.x attributes read for the next member)
  struct {
    long long size, count, *map;
    int len, bad;
  } sp0;
)

// Each operand keeps the directory and matching options in effect at that point.
struct tar_operand {
  struct double_list node;
  int cd, hit;
  long long flags;
};

// dialectsh: --remove-files: a name stored in the archive, in the directory of
// its operand, and the file as it was read, removed when the archive is safe
struct tar_removal {
  struct tar_removal *next;
  int cd;
  struct stat st;
  char name[];
};

// dialectsh: one entry of a set, its key and what is known about it
struct tar_seen {
  struct tar_seen *next;
  unsigned long long hash;
  char *arg;
  int len;
  char key[];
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
    // (dialectsh: a time before 1970 is negative)
    int first = (long long)val<0 ? 255 : 128;

    for (str += len; len--; val = (long long)val>>8) *--str = val;
    *str = first;
  }
}
#define ITOO(x, y) itoo(x, sizeof(x), y)

// convert octal (or base-256) to int
static unsigned long long otoi(char *str, unsigned len)
{
  unsigned long long val = 0;

  // When tar value too big or octal, use binary encoding with high bit set
  // (dialectsh: with the sign in the next bit; the rest of the first byte is no
  // part of the number, and anything but the sign there is no number at all)
  if (128&*str) {
    if (63&*str && (127&*str)!=127) error_exit("bad header");
    if (64&*str) val--;
    while (--len) {
      if ((long long)val >= 1LL<<55 || (long long)val < -(1LL<<55))
        error_exit("bad header");
      val = (val<<8)+*++str;
    }
  } else {
    while (len && *str == ' ') str++;
    while (len && *str>='0' && *str<='7') val = val*8+*str++-'0', len--;
    if (len && *str && *str != ' ') error_exit("bad header");
  }

  return val;
}
#define OTOI(x) otoi(x, sizeof(x))

// dialectsh: how many bytes follow a member's header, for reading an archive
// and for finding its end alike, as GNU tar has it: size, which is the PAX
// record's (sized) or the header's. A directory has none, also one that an old
// tar stored as a file with a slash at the end of its name, and a link, device
// or FIFO only has what a PAX record says. (Type 0 is a regular file of v7:
// strchr() would find it at the end of any list of types.)
static long long tar_stored(int type, char *name, long long size, int sized)
{
  int len = strlen(name);

  if (type=='5' || ((!type || type=='0' || type=='7') && len
      && name[len-1]=='/')) return 0;
  if (!sized && type>='1' && type<='6') return 0;

  return size;
}

// The name in the header itself, prefix and name glued together with / if
// necessary (only ustar has a prefix: other things are there in a sparse
// member and in GNU's headers, and v7 has nothing there)
static char *tar_fieldname(struct tar_hdr *h)
{
  int i = h->type=='S' || strncmp(h->magic, "ustar", 6) ? 0
    : strnlen(h->prefix, sizeof(h->prefix));

  return xmprintf("%.*s%s%.*s", i, h->prefix,
    (i && h->prefix[i-1] != '/') ? "/" : "", (int)sizeof(h->name), h->name);
}

// dialectsh: wait for the compressor. A failed one is fatal, status 2 as GNU tar
static void tar_child(void)
{
  int status = TT.pid ? xpclose_both(TT.pid, 0) : 0;

  TT.pid = 0;
  if (status) {
    error_msg("Child returned status %d", status);
    toys.exitval = 2;
    error_exit("Error is not recoverable: exiting now");
  }
}

// dialectsh: the archive cannot be written: fatal, status 2 as GNU tar. The
// status of a compressor that gave up says more than the broken pipe to it
static void tar_writefail(void)
{
  char *why = strerror(errno);

  if (TT.pid) {
    close(TT.fd);
    tar_child();
  }
  error_msg("%s: Cannot write: %s", TT.f ? TT.f->arg : "-", why);
  toys.exitval = 2;
  error_exit("Error is not recoverable: exiting now");
}

// dialectsh: write to the archive. A compressor that is gone is an error told
// above, not the end of tar by SIGPIPE
static void tar_write(const void *data, long len)
{
  long done;

  if (TT.pid) vp_pipew(1);
  done = writeall(TT.fd, (void *)data, len);
  if (TT.pid) vp_pipew(-1);
  if (done != len) tar_writefail();
}

// dialectsh: the compressor writes the archive, but a file system can tell a
// failed write as late as when it is closed (NFS, a quota), and not every
// compressor looks. So tar holds the archive too, as a file it opened itself:
// each open file is told of an error once, and the compressor's could take it.
static void tar_hold(void)
{
  struct stat st;
  char self[64];

  // (by the system call itself: a policy was asked about this file already)
  TT.outfd = -1;
  sprintf(self, "/proc/thread-self/fd/%d", TT.fd);
  if (!fstat(TT.fd, &st) && S_ISREG(st.st_mode))
    TT.outfd = syscall(SYS_openat, AT_FDCWD, self, O_WRONLY|O_CLOEXEC);
  if (TT.outfd<0) TT.outfd = fcntl(TT.fd, F_DUPFD_CLOEXEC, 3);
}

// dialectsh: the archive is whole when its descriptor closes well and the
// compressor's status is good. Where files are removed for it, it is on the
// disk before that (not a pipe or a device, nor where fsync() is unknown)
static void tar_finish(void)
{
  struct stat st;
  int fd = TT.fd;

  TT.fd = -1;
  if (TT.pid) {
    close(fd);
    tar_child();
    fd = TT.outfd;
  }
  if (TT.rmd && !fstat(fd, &st) && S_ISREG(st.st_mode) && fsync(fd)
      && errno != EINVAL && errno != EROFS && errno != ENOSYS
      && errno != EOPNOTSUPP) tar_writefail();
  if (close(fd)) tar_writefail();
}

// dialectsh: -v names a stored member on a printable line of its own: control
// characters are shown as "?" here, not in the archive. A line that cannot be
// written does not stop the work; tar_main tells it at the end, as GNU tar
static void tar_show(char *name)
{
  char *display = xstrdup(name);

  for (unsigned char *p = (unsigned char *)display; *p; p++)
    if (*p < 32 || *p == 127) *p = '?';
  if (dprintf(TT.names, "%s\n", display) < 0) TT.unshown = 1;
  free(display);
}

static void tar_zeros(long long len)
{
  static const char zeros[4096];

  for (; len>0; len -= sizeof(zeros)) tar_write(zeros, minof(len, sizeof(zeros)));
}

// dialectsh: store len bytes of a file. One that ends before (it was cut short,
// or is one of sysfs that claims a whole page) or cannot be read on is told and
// filled up with zeros, so the members after it can be read, as GNU tar has
// it. Returns 1 when all of it is stored.
static int tar_store(int fd, char *name, long long len)
{
  long long got, sent = 0;

  if (TT.pid) vp_pipew(1);
  got = sendfile_len(fd, TT.fd, len, &sent);
  if (TT.pid) vp_pipew(-1);
  if (got == len) return 1;
  if (got == -1) tar_writefail();
  if (got == -2) perror_msg("%s: Read error at byte %lld", name, sent);
  else {
    fprintf(stderr, "%s: %s: File shrank by %lld bytes; padding with zeros\n",
      toys.which->name, name, len-sent);
    TT.differs = 1;
  }
  tar_zeros(len-sent);

  return 0;
}

// dialectsh: the same file with the same content, as far as stat() can tell
static int tar_unchanged(struct stat *a, struct stat *b)
{
  return same_file(a, b) && a->st_size == b->st_size
    && a->st_mtim.tv_sec == b->st_mtim.tv_sec
    && a->st_mtim.tv_nsec == b->st_mtim.tv_nsec;
}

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
  tar_write(&tmp, 512);
  tar_write(data, len);
  if (len%512) tar_zeros(512-(len%512));
  TT.blocks += 1+(len+511)/512;
}

static void maybe_prefix_block(char *data, int check, int type)
{
  int len = strlen(data);

  if (len>check) write_prefix_block(data, len+1, type);
}

// dialectsh: a PAX record "LEN KEY=VALUE\n", LEN counting itself
static char *pax_record(char *rec, char *key, char *value)
{
  int n = strlen(key)+strlen(value)+3, len = n, d;

  while (len != n+(d = snprintf(0, 0, "%d", len))) len = n+d;
  rec = xrealloc(rec, (rec ? strlen(rec) : 0)+len+1);
  sprintf(rec+(*rec ? strlen(rec) : 0), "%d %s=%s\n", len, key, value);

  return rec;
}

// dialectsh: the SELinux label of a file or of a link itself, 0 when it has
// none or the file system knows no labels. Another process can make the label
// longer between the two reads, then it is read again.
static char *tar_label(char *name, int islnk)
{
  ssize_t (*get)(const char *, const char *, void *, size_t)
    = islnk ? xattr_lget : xattr_get;
  char *label = 0, *sec = "security.selinux";
  ssize_t len;

  do {
    if ((len = get(name, sec, 0, 0)) > 0) {
      label = xrealloc(label, len+1);
      len = get(name, sec, label, len);
    }
  } while (len<0 && errno==ERANGE);
  if (len>0) {
    label[len] = 0;
    if (*label) return label;
  } else if (len<0 && errno!=ENODATA && errno!=ENOTSUP)
    perror_msg("getfilecon %s", name);
  free(label);

  return 0;
}

// dialectsh: the member's names in the format asked for (--format, -H): GNU
// (the default) and oldgnu with LongLink blocks, posix (pax) with an extended
// header, ustar by splitting the name at a slash into prefix and name, v7 not
// at all. Returns 0 when the member cannot be stored, as GNU tar tells it.
// posix has the fraction of a second of mtime too, and a time before 1970.
// The SELinux label is a PAX record, so posix (tar_main) is the only format.
static int tar_names(struct tar_hdr *hdr, char *name, char *lnk,
  struct timespec *mtime, char *label)
{
  char *f = TT.H ? TT.H : "gnu", *p;
  int nl = strlen(name), ll = lnk ? strlen(lnk) : 0;

  if (*f == 'g' || *f == 'o') {
    if (lnk) maybe_prefix_block(lnk, sizeof(hdr->link), 'K');
    maybe_prefix_block(name, sizeof(hdr->name), 'L');
  } else if (*f == 'p') {
    char *rec = xzalloc(1);

    if (nl > 100) rec = pax_record(rec, "path", name);
    if (ll > 100) rec = pax_record(rec, "linkpath", lnk);
    if (mtime->tv_nsec || mtime->tv_sec<0) {
      long long sec = mtime->tv_sec;
      long ns = mtime->tv_nsec;
      char when[64];
      int neg = sec<0, i;

      if (neg) {
        ITOO(hdr->mtime, 0);
        sec = -sec;
        if (ns) sec--, ns = 1000000000-ns;
      }
      i = sprintf(when, "%s%lld.%09ld", neg ? "-" : "", sec, ns);
      while (when[i-1] == '0') when[--i] = 0;
      if (when[i-1] == '.') when[i-1] = 0;
      rec = pax_record(rec, "mtime", when);
    }
    if (label) rec = pax_record(rec, "RHT.security.selinux", label);
    if (*rec) write_prefix_block(rec, strlen(rec), 'x');
    free(rec);
  } else {
    // (--ignore-failed-read is not about these)
    if (ll > 100) {
      error_msg("%s: link name is too long; not dumped", name);
      TT.unfit = 1;
      return 0;
    }
    if (nl > 100) {
      for (p = name+nl-1; *f == 'u' && p > name; p--)
        if (*p == '/' && p-name <= 155 && name+nl-p-1 <= 100 && p[1]) break;
      if (*f == 'v' || p == name) {
        error_msg("%s: file name is too long (cannot be split); not dumped",
          name);
        TT.unfit = 1;
        return 0;
      }
      memset(hdr->name, 0, sizeof(hdr->name));
      memcpy(hdr->prefix, name, p-name);
      strncpy(hdr->name, p+1, sizeof(hdr->name));
    }
  }
  if (*f == 'v') memset(hdr->magic, 0, sizeof(hdr->magic));
  else if (*f == 'u' || *f == 'p') memcpy(hdr->magic, "ustar\0" "00", 8);
  if (lnk) strncpy(hdr->link, lnk, sizeof(hdr->link));

  return 1;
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

// dialectsh: the archive ends too early, as GNU tar tells it
static void tar_short(void)
{
  error_msg("Unexpected EOF in archive");
  toys.exitval = 2;
  error_exit("Error is not recoverable: exiting now");
}

// dialectsh: a file tar cannot go on without, as GNU tar tells it
static void tar_fatal(char *name, char *what)
{
  perror_msg("%s: Cannot %s", name, what);
  toys.exitval = 2;
  error_exit("Error is not recoverable: exiting now");
}

// dialectsh: read what must be there of the archive. An error is told as one, not
// as the end of the archive
static void tar_readfail(void)
{
  tar_fatal(TT.f ? TT.f->arg : "-", "read");
}

static void tar_read(void *buf, long len)
{
  long got = readall(TT.fd, buf, len);

  if (got<0) tar_readfail();
  if (got!=len) tar_short();
}

// (up to the last byte, which is read: a file can be left behind by a seek)
static void skippy(long long len)
{
  if (len>1 && lseek(TT.fd, len-1, SEEK_CUR)>=0) len = 1;
  for (int now; len>0; len -= now)
    tar_read(libbuf, now = len>sizeof(libbuf) ? sizeof(libbuf) : len);
}

// dialectsh: a size no archive can have, which would overflow when it is rounded
static int tar_badsize(long long size)
{
  return size<0 || size>LLONG_MAX/2;
}

// allocate and read data from TT.fd
static void alloread(void *buf, int len)
{
  // actually void **, but automatic typecasting doesn't work with void ** :(
  char **b = buf;

  free(*b);
  *b = xmalloc(len+1);
  tar_read(*b, len);
  (*b)[len] = 0;
}

static char *xform(char **name, char type)
{
  char buf[9], *end;
  off_t len;

  // (dialectsh: an empty link target has nothing to transform, as in GNU tar)
  if (!TT.xform || !**name) return 0;

  buf[8] = 0;
  if (dprintf(TT.xfpipe[0], "%s%c%c", *name, type, 0) != strlen(*name)+2
    || readall(TT.xfpipe[1], buf, 8) != 8
    || !(len = estrtol(buf, &end, 16)) || errno ||*end) error_exit("bad xform");
  xreadall(TT.xfpipe[1], *name = xmalloc(len+1), len);
  (*name)[len] = 0;

  return *name;
}

static int tar_uptodate(char *name, struct timespec *mtime);

// dialectsh: walk diagnostics as GNU tar words them
static char *tar_errquote(char *s, int opening)
{
  return xmprintf("%s: %sCannot %s", s,
    FLAG(ignore_failed_read) ? "Warning: " : "", opening ? "open" : "stat");
}

// dialectsh: the hash of KEY in the set. The seed and the shift keep an archive
// from choosing keys of one bucket.
static unsigned long long tar_hash(struct tar_set *set, void *key, int len)
{
  unsigned long long hash = set->seed;
  int i;

  for (i = 0; i<len; i++) {
    hash = (hash^((unsigned char *)key)[i])*0x9E3779B97F4A7C15ULL;
    hash ^= hash>>32;
  }

  return hash;
}

// dialectsh: the entry of KEY in the set, 0 if it is not there
static struct tar_seen *tar_find(struct tar_set *set, void *key, int len)
{
  unsigned long long hash = tar_hash(set, key, len);
  struct tar_seen *ts;

  if (set->size)
    for (ts = set->bucket[hash&(set->size-1)]; ts; ts = ts->next)
      if (ts->hash==hash && ts->len==len && !memcmp(ts->key, key, len))
        return ts;

  return 0;
}

// dialectsh: the same, made if it is not there (arg is 0 then). A hash table:
// an archive can give every member another prefix.
static struct tar_seen *tar_seen(struct tar_set *set, void *key, int len)
{
  struct tar_seen *ts, **old = set->bucket;
  unsigned long long hash;
  unsigned long i;

  if (!set->seed) {
    struct timespec now;

    clock_gettime(CLOCK_REALTIME, &now);
    set->seed = now.tv_sec*1000000000ULL+now.tv_nsec;
    set->seed = (set->seed^(unsigned long)set)|1;
  }
  if ((ts = tar_find(set, key, len))) return ts;
  hash = tar_hash(set, key, len);

  if (set->count>=set->size) {
    unsigned long size = set->size ? set->size*2 : 64;

    set->bucket = xzalloc(size*sizeof(*old));
    for (i = 0; i<set->size; i++) while ((ts = old[i])) {
      old[i] = ts->next;
      ts->next = set->bucket[ts->hash&(size-1)];
      set->bucket[ts->hash&(size-1)] = ts;
    }
    set->size = size;
    free(old);
  }
  ts = xzalloc(sizeof(*ts)+len);
  ts->hash = hash;
  memcpy(ts->key, key, ts->len = len);
  ts->next = set->bucket[hash&(set->size-1)];
  set->bucket[hash&(set->size-1)] = ts;
  set->count++;

  return ts;
}

static void tar_forget(struct tar_set *set)
{
  unsigned long i;
  struct tar_seen *ts;

  for (i = 0; i<set->size; i++) while ((ts = set->bucket[i])) {
    set->bucket[i] = ts->next;
    free(ts->arg);
    free(ts);
  }
  free(set->bucket);
  memset(set, 0, sizeof(*set));
}

// dialectsh: for -u, a name less its slashes at the end, and which is newer
static int tar_namelen(char *name)
{
  int len = strlen(name);

  while (len>1 && name[len-1] == '/') len--;

  return len;
}

static int tar_newer(struct timespec *a, struct timespec *b)
{
  return a->tv_sec>b->tv_sec || (a->tv_sec==b->tv_sec && a->tv_nsec>b->tv_nsec);
}

// dialectsh: "Removing leading `P' from member names", once for each
// distinct P, as GNU tar
static void tar_warnprefix(char *name, int len, char *what)
{
  struct tar_seen *ts = tar_seen(&TT.warned, name, len);

  if (ts->arg) return;
  ts->arg = xstrdup("");
  fprintf(stderr, "%s: Removing leading `%.*s' from %s\n", toys.which->name,
    len, name, what);
}

// dialectsh: a member name less its leading slashes and everything up to its
// last ".." component, as GNU tar reads it; *dotdot says there was one
static char *tar_safename(char *name, int *dotdot, char *what)
{
  char *p = name+strspn(name, "/"), *c, *e;

  *dotdot = 0;
  for (c = p; *c; c = e+strspn(e, "/")) {
    e = c+strcspn(c, "/");
    if (e-c == 2 && *c == '.' && c[1] == '.') {
      *dotdot = 1;
      p = e+strspn(e, "/");
    }
  }
  if (p != name) tar_warnprefix(name, p-name, what);

  return p;
}

int dirtree_sort(struct dirtree **aa, struct dirtree **bb)
{
  return (FLAG(ignore_case) ? strcasecmp : strcmp)(aa[0]->name, bb[0]->name);
}

// dialectsh: --exclude-caches: does this directory hold a cache directory tag
static int tar_cachedir(int dirfd)
{
  char *sig = "Signature: 8a477f597d28d172789f06886806bc55", buf[43];
  int fd = openat(dirfd, "CACHEDIR.TAG", O_RDONLY|O_CLOEXEC|O_NOFOLLOW), n;

  if (fd < 0) return 0;
  n = readall(fd, buf, sizeof(buf));
  close(fd);

  return n == sizeof(buf) && !memcmp(buf, sig, n);
}

// callback from dirtree to create archive
static int add_to_tar(struct dirtree *node)
{
  int cut = 0; // dialectsh: how much of the name is left out of the member's
  struct stat *st = &(node->st), was = node->st, now;
  struct tar_hdr hdr;
  struct passwd *pw = pw;
  struct group *gr = gr;
  int i, fd = -1, recurse = 0, whole = 1;
  struct tar_seen *seen = 0;
  char *name, *lnk, *hname, *xfname = 0, *target = 0, *label = 0;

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
  i = 1;
  name = hname = dirtree_path(node, &i);
  if (filter(TT.excl, name)) goto done;
  // (dialectsh: a warning, not an error, and none for an excluded name, as
  // GNU tar)
  if (same_dev_ino(st, &TT.archive_di)) {
    fprintf(stderr, "%s: %s: archive cannot contain itself; not dumped\n",
      toys.which->name, name);
    goto done;
  }
  if (FLAG(exclude_caches) && node->parent && strcmp(node->name, "CACHEDIR.TAG")
      && tar_cachedir(dirtree_parentfd(node))) goto done;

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
    cut = hname-name;
    if (!*hname) hname = "./";
  }
  if (!*hname) goto done;

  if (cut) tar_warnprefix(name, cut, "member names");

  // Override dentry data from command line and fill out header data
  if (TT.owner) st->st_uid = TT.ouid;
  if (TT.group) st->st_gid = TT.ggid;
  if (TT.mode) st->st_mode = string_to_mode(TT.mode->arg, st->st_mode);
  if (TT.mtime) st->st_mtim = (struct timespec){.tv_sec = TT.mtt};
  memset(&hdr, 0, sizeof(hdr));
  ITOO(hdr.mode, st->st_mode &07777);
  ITOO(hdr.uid, st->st_uid);
  ITOO(hdr.gid, st->st_gid);
  ITOO(hdr.size, 0); //set size later
  ITOO(hdr.mtime, st->st_mtime);
  strcpy(hdr.magic, "ustar  ");

  // Are there hardlinks to a non-directory entry?
  lnk = 0;
  if ((st->st_nlink>1 || FLAG(h)) && !S_ISDIR(st->st_mode)
      && !FLAG(hard_dereference)) {
    // Have we seen this dev&ino before?
    unsigned long long di[2] = {st->st_dev, st->st_ino};

    // (dialectsh: a set, not a list searched for every file)
    seen = tar_seen(&TT.links, di, sizeof(di));
    if (seen->arg) {
      lnk = seen->arg;
      seen = 0;
    // first time we've seen it. Store as normal file, but remember it.
    } else seen->arg = xstrdup(hname);
  }

  // (dialectsh: -u leaves out what the archive already holds as new; a
  // directory's contents are still looked at; no other name becomes a link to a
  // member that may be an older file)
  if (FLAG(u) && tar_uptodate(hname, &st->st_mtim)) {
    recurse = S_ISDIR(st->st_mode) && !FLAG(no_recursion);
    goto done;
  }

  // (dialectsh: v7 has neither FIFOs nor devices, as GNU tar)
  if (TT.H && *TT.H == 'v' && (S_ISFIFO(st->st_mode) || S_ISCHR(st->st_mode)
      || S_ISBLK(st->st_mode))) {
    error_msg("%s: Unknown file type; file ignored", name);
    toys.exitval = 2;
    goto done;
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

    target = lnk;
  } else if (S_ISREG(st->st_mode)) {
    hdr.type = '0';
    ITOO(hdr.size, st->st_size);
    // dialectsh: opened before a long name or a label is written: such a header
    // names the member after it, and that would be the next file if this one
    // cannot be read, which --remove-files then removed
    if ((fd = open(name, O_RDONLY)) < 0) {
      perror_msg("%s: %sCannot open", name,
        FLAG(ignore_failed_read) ? "Warning: " : "");
      goto done;
    }
  } else if (S_ISDIR(st->st_mode)) {
    hdr.type = '5';
    // (dialectsh: a directory that cannot be read is told and left out, as
    // GNU tar)
    if (!FLAG(no_recursion)) {
      int dfd = openat(dirtree_parentfd(node), node->name,
        O_RDONLY|O_DIRECTORY|O_CLOEXEC);

      if (dfd < 0) {
        perror_msg("%.*s: %sCannot open", (int)strlen(name)-(strlen(name)>1),
          name, FLAG(ignore_failed_read) ? "Warning: " : "");
        goto done;
      }
      close(dfd);
    }
  }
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

  // dialectsh: a hard link has its file's label, and no record of it
  if (FLAG(selinux) && hdr.type != '1')
    label = tar_label(name, S_ISLNK(st->st_mode));

  if (!tar_names(&hdr, hname, target, &st->st_mtim, label)) goto done;
  if (!FLAG(numeric_owner) && !(TT.H && *TT.H == 'v')) {
    if ((TT.owner || (pw = bufgetpwuid(st->st_uid))) &&
        ascii_fits(st->st_uid, sizeof(hdr.uid)))
      strncpy(hdr.uname, TT.owner ? : pw->pw_name, sizeof(hdr.uname));
    if ((TT.group || (gr = bufgetgrgid(st->st_gid))) &&
        ascii_fits(st->st_gid, sizeof(hdr.gid)))
      strncpy(hdr.gname, TT.group ? : gr->gr_name, sizeof(hdr.gname));
  }

  TT.sparselen = 0;
  if (hdr.type == '0') {
    // (dialectsh: a PAX archive has no such record: the file is stored whole)
    if (FLAG(S) && !(TT.H && *TT.H == 'p')) {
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

  // (dialectsh: v7 has no type letter for a regular file)
  if (TT.H && *TT.H == 'v' && hdr.type == '0') hdr.type = 0;
  itoo(hdr.chksum, sizeof(hdr.chksum)-1, tar_cksum(&hdr));
  hdr.chksum[7] = ' ';

  if (FLAG(v)) tar_show(hname);

  // Write header and data to archive
  seen = 0;
  tar_write(&hdr, 512);
  TT.blocks++;
  if (TT.sparselen>8) {
    char buf[512];

    // write extent overflow blocks
    for (i=8;;i++) {
      int j = (i-8)%42;

      if (!j || i==TT.sparselen) {
        if (i!=8) {
          if (i!=TT.sparselen) buf[504] = 1;
          tar_write(buf, 512);
          TT.blocks++;
        }
        if (i==TT.sparselen) break;
        memset(buf, 0, sizeof(buf));
      }
      itoo(buf+12*j, 12, TT.sparse[i]);
    }
  }
  TT.sparselen >>= 1;
  if (hdr.type == '0' || hdr.type == 'S' || !hdr.type) {
    // the data stored: the whole file, or a sparse file's extents (padded
    // by their own length, not the file's)
    long long stored = st->st_size;

    if (hdr.type != 'S') whole = tar_store(fd, name, st->st_size);
    else for (stored = i = 0; i<TT.sparselen; i++) {
      if (TT.sparse[i*2] != lseek(fd, TT.sparse[i*2], SEEK_SET)) {
        perror_msg("%s: seek %lld", name, TT.sparse[i*2]);
        whole = 0;
      }
      if (!tar_store(fd, name, TT.sparse[i*2+1])) whole = 0;
      stored += TT.sparse[i*2+1];
    }
    if (stored%512) tar_zeros(512-stored%512);
    TT.blocks += (stored+511)/512;
    // (dialectsh: the archive may hold a mixture of the old and the new
    // content: told, status 1, as GNU tar, and never removed)
    if (whole && (fstat(fd, &now) || !tar_unchanged(&was, &now))) {
      fprintf(stderr, "%s: %s: file changed as we read it\n",
        toys.which->name, name);
      TT.differs = 1;
      whole = 0;
    }
  }
  recurse = !FLAG(no_recursion);
  // (dialectsh: --remove-files, once the archive is written)
  if (FLAG(remove_files) && whole) {
    struct tar_removal *r = xzalloc(sizeof(*r)+strlen(name)+1);

    strcpy(r->name, name);
    r->st = was;
    r->cd = TT.current;
    if (!TT.rmd) TT.rmdend = &TT.rmd;
    *TT.rmdend = r;
    TT.rmdend = &r->next;
  }

done:
  if (fd >= 0) close(fd);
  // (dialectsh: a first name that was not stored has no later links)
  if (seen) {
    free(seen->arg);
    seen->arg = 0;
  }
  free(target);
  free(xfname);
  free(label);
  free(name);

  if (FLAG(one_file_system) && node->parent
      && node->parent->st.st_dev != node->st.st_dev) recurse = 0;
  return recurse*(DIRTREE_RECURSE|DIRTREE_SYMFOLLOW*FLAG(h));
}

static void freedup(char **to, char *from)
{
  free(*to);
  *to = from ? xstrdup(from) : 0;
}

// dialectsh: directories get their modes and times when all is extracted (one
// can be of mode 0555, and what is in it can come after other directories):
// this is also the way out of an archive that is broken off
static void tar_dirsdone(int sig)
{
  // (a link or a node that was not yet put in the place of what is there)
  if (*TT.temp) unlinkat(TT.tempat, TT.temp, 0);
  *TT.temp = 0;
  dirlater_set(&TT.dirs);
}

// Hold the directory that NAME, a member's or the target of a hard link, is in
// (see hold_parent()). It must be in ours, whatever links lead to it. (dialectsh:
// a link at the name itself is not followed: it is replaced, wherever it leads,
// as GNU tar does.) -1: it is told, or with ENOENT not, nothing can be done.
static int tar_parent(char *name, char **last, int make, char *from)
{
  int at = -1, e = ENAMETOOLONG;
  char *s = 0, *ss;

  // (dialectsh: GNU tar's limit, the system's. A name of a megabyte is not a
  // tree of half a million directories)
  *last = 0;
  if (strlen(name)<PATH_MAX) {
    at = hold_parent(name, last, make);
    e = errno;
  }

  if (at==-1 && e==ENOENT && !make) return at;
  // --restrict means first entry extracted is what everything must be under
  if (at!=-1 && (FLAG(restrict) || TT.restricted)) {
    if (!(ss = s = xabspath(name, ABS_LAST)) || (TT.cwd[1]
        && (!strstart(&ss, TT.cwd) || (*ss && *ss!='/'))))
    {
      if (at>=0) close(at);
      free(*last);
      at = -1;
      e = EXDEV;
    } else if (FLAG(restrict)) {
      freedup(&TT.cwd, s);
      TT.restricted = 1;
      toys.optflags ^= FLAG_restrict;
    }
  }
  if (at==-1) {
    if (e==EXDEV) {
      if (!s) s = xabspath(name, ABS_LAST);
      if (from) error_msg("'%s' link target '%s' not under '%s'", from, name, TT.cwd);
      else error_msg("'%s' %s not under '%s'", name, s ? : "", TT.cwd);
    } else {
      errno = e;
      if (from) perror_msg("%s: Cannot hard link to '%s'", from, name);
      else if (e==ELOOP) error_msg("'%s' bad symlink", name);
      else perror_msg("%s: can't mkdir", name);
    }
    // (told: not to be taken for a directory that is missing)
    errno = 0;
  }
  free(s);

  return at;
}

// Archive order can differ from operand order. Keep --restrict anchored at its
// first member.
static void change_dir(int cd)
{
  if (cd == TT.current) return;
  if (fchdir(TT.dirfds[cd])) perror_exit("chdir");
  TT.current = cd;
  if (!TT.restricted) {
    free(TT.cwd);
    TT.cwd = xgetcwd();
  }
}

// (change_dir() asks for the directory's name, which may be gone by now)
static void tar_removaldir(int cd)
{
  if (cd == TT.current) return;
  if (fchdir(TT.dirfds[cd])) perror_exit("chdir");
  TT.current = cd;
}

// dialectsh: --remove-files: what is no longer there is fine (an operand given
// twice). A file that is not the one read any more is not in the archive: it
// stays. A followed link (-h) goes itself, not what it leads to.
static void tar_removefile(struct tar_removal *r)
{
  struct stat st;

  tar_removaldir(r->cd);
  if (lstat(r->name, &st)) {
    if (errno != ENOENT) perror_msg("%s: Cannot unlink", r->name);
  } else if (!(FLAG(h) && S_ISLNK(st.st_mode)) && !tar_unchanged(&r->st, &st)) {
    fprintf(stderr, "%s: %s: file changed after it was read; not removed\n",
      toys.which->name, r->name);
    TT.differs = 1;
  } else if (vp_askreplace(r->name) || unlink(r->name))
    perror_msg("%s: Cannot unlink", r->name);
}

static int removal_sort(struct tar_removal **a, struct tar_removal **b)
{
  long la = strlen((*a)->name), lb = strlen((*b)->name);

  return (la<lb)-(la>lb);
}

// dialectsh: remove a directory. "." cannot be removed by that name: one that
// -C went to is removed by the name -C had, from the directory before, as GNU
// tar does it
static void tar_removedir(struct tar_removal *r)
{
  char *name = r->name, *end;
  int cd = r->cd, fd = AT_FDCWD;

  tar_removaldir(cd);
  if (access(name, F_OK) && errno == ENOENT) return;
  for (;;) {
    for (end = name+strlen(name); end-name>1; end--)
      if (end[-1] != '/' && (end[-1] != '.' || end[-2] != '/')) break;
    *end = 0;
    if (!cd || strcmp(name, ".")) break;
    name = TT.dirnames[cd--];
    fd = TT.dirfds[cd];
  }
  if (vp_askreplaceat(fd, name) || unlinkat(fd, name, AT_REMOVEDIR))
    perror_msg("%s: Cannot rmdir", name);
}

// dialectsh: the files first, then the directories, those below others (the
// longer names) before them, whatever the order of the operands
static void tar_removeall(void)
{
  struct tar_removal *r, **dirs;
  long count = 0, i;

  for (r = TT.rmd; r; r = r->next) {
    if (S_ISDIR(r->st.st_mode)) count++;
    else tar_removefile(r);
  }
  dirs = xmalloc((count+1)*sizeof(*dirs));
  for (count = 0, r = TT.rmd; r; r = r->next)
    if (S_ISDIR(r->st.st_mode)) dirs[count++] = r;
  qsort(dirs, count, sizeof(*dirs), (void *)removal_sort);
  for (i = 0; i<count; i++) tar_removedir(dirs[i]);
  free(dirs);
  llist_traverse(TT.rmd, free);
  TT.rmd = 0;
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
      // (dialectsh: only what cannot seek gets the gap as zeros; an offset the
      // file system refuses must not fill the disk)
      if (append || (end = lseek(fd, offset-pos, SEEK_CUR))==-1) {
        if (!append && errno!=ESPIPE) goto write_error;
        while (pos<offset) {
          j = (offset-pos>3072) ? 3072 : offset-pos;
          if (j != writeall(fd, toybuf+512, j)) goto write_error;
          pos += j;
        }
      } else if (!len && ftruncate(fd, end)) perror_msg("ftruncate");
      pos = offset+len;
    } else len = TT.hdr.size;

    // (dialectsh: a failed read of the archive is not the end of it)
    if ((put = sendfile_len(TT.fd, fd, len, &sent)) == -2) tar_readfail();
    used += sent;
    if (put != len) {
      if (put>=0) error_exit("%s: unexpected EOF", TT.hdr.name);
write_error:
      // (dialectsh: a command of --to-command need not read all it gets)
      if (errno!=EPIPE || !FLAG(to_command)) perror_msg("%s: write", TT.hdr.name);
      break;
    }
  } while (++i<TT.sparselen);
  // (dialectsh: also what is stored after the last extent: that is no member)
  skippy(TT.hdr.size-used);
}

// dialectsh: --recursive-unlink: the directories that members of this run went
// into, with those above them: the entry of one, which has an arg when it is ours
static struct tar_seen *tar_isours(struct stat *st)
{
  unsigned long long di[2] = {st->st_dev, st->st_ino};

  return tar_seen(&TT.ours, di, sizeof(di));
}

// The directory LAST in AT, or AT when that is none, and all above it by "..":
// a name may lead through links, "l/f" into "d/n". Above one marked already all
// are.
static void tar_markours(int at, char *last)
{
  struct tar_seen *ts;
  struct stat st;
  int fd = openat(at, last, O_PATH|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC), up;

  if (fd<0) fd = openat(at, ".", O_PATH|O_DIRECTORY|O_CLOEXEC);
  while (fd>=0 && !fstat(fd, &st) && !(ts = tar_isours(&st))->arg) {
    ts->arg = xstrdup("");
    up = openat(fd, "..", O_PATH|O_DIRECTORY|O_CLOEXEC);
    close(fd);
    fd = up;
  }
  if (fd>=0) close(fd);
}

// dialectsh: what --recursive-unlink does with each entry. The first that cannot
// go ends it all, as in GNU tar: the directory stays, so nothing more is lost
static int tar_unlinknode(struct dirtree *try)
{
  int fd = dirtree_parentfd(try), dir = S_ISDIR(try->st.st_mode);
  struct dirtree *up = try->parent;
  char *s;

  if (!dirtree_notdotdot(try)) return 0;
  // (one of ours below another that is not: mounted there, and written to by
  // the other way)
  if (dir && tar_isours(&try->st)->arg) return 0;
  // (a directory is asked about before anything in it goes, and removed twice:
  // the system says "not empty" only when nothing else keeps it, neither the
  // mode or the sticky bit of the one it is in nor something mounted there)
  if ((try->again&DIRTREE_COMEAGAIN) || !vp_askreplaceat(fd, try->name)) {
    if (!unlinkat(fd, try->name, AT_REMOVEDIR*dir) || errno==ENOENT) return 0;
    if (dir && !(try->again&DIRTREE_COMEAGAIN)
        && (errno==ENOTEMPTY || errno==EEXIST)) {
      // (up->parent: below the first one. A btrfs subvolume, say)
      if (!up->parent || try->st.st_dev==up->st.st_dev) return DIRTREE_COMEAGAIN;
      errno = EXDEV;
    }
  }
  s = dirtree_path(try, 0);
  perror_msg("%s: Cannot unlink", s);
  free(s);

  return DIRTREE_ABORT;
}

// Is something mounted below the directory LAST in AT? Then it cannot go, and
// that is known before the first file in it is deleted. When the system does not
// say, tar_unlinknode() still stops there. Nonzero: told
static int tar_mounted(char *name, int at, char *last)
{
  char path[PATH_MAX], self[64], *list, *line, *next, *s;
  int fd = openat(at, last, O_PATH|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC), len, i;

  if (fd<0) return 0;
  sprintf(self, "/proc/thread-self/fd/%d", fd);
  len = readlink(self, path, sizeof(path)-1);
  close(fd);
  if (len<2) return 0;
  path[len] = 0;
  if (!(list = readfile("/proc/self/mountinfo", 0, 0))) return 0;
  // (ID PARENT MAJOR:MINOR ROOT MOUNTPOINT ...)
  for (line = list; line && *line; line = next) {
    if ((next = strchr(line, '\n'))) *next++ = 0;
    for (i = 0, s = line; s && i<4; i++) if ((s = strchr(s, ' '))) s++;
    if (!s) continue;
    s[strcspn(s, " ")] = 0;
    octal_deslash(s);
    if (strncmp(s, path, len) || s[len]!='/') continue;
    error_msg("can't remove: %s: %s is a mount point", name, s);
    break;
  }
  i = line && *line;
  free(list);

  return i;
}

// dialectsh: remove what is in the way of a member. Nonzero: told, it stays
static int tar_remove(char *name, int at, char *last)
{
  if (!unlinkat(at, last, AT_REMOVEDIR) || errno==ENOENT
      || !unlinkat(at, last, 0) || errno==ENOENT) return 0;
  perror_msg("can't remove: %s", name);

  return 1;
}

// dialectsh: --recursive-unlink: a directory that is in the way of a member goes
// with all that is in it, but not the one we are in, as GNU tar, nor one that
// this run already wrote into (there GNU tar deletes what it just extracted)
// Nonzero: told, it stays as it is, and nothing can take its place. The system
// says that a directory is not empty only when it could go otherwise (its parent
// can be written, and not only by the owner of what is in it, nothing is mounted
// there): else nothing in it is touched.
static int tar_unlinktree(char *name, int at, char *last, struct stat *st)
{
  struct stat here;
  int stays = 0;

  if (!S_ISDIR(st->st_mode)) return 0;
  if (isdotdot(last) || (!stat(".", &here) && same_file(st, &here))) {
    errno = EINVAL;
    perror_msg("%s: Cannot unlink", name);
  } else if (!tar_isours(st)->arg) {
    char *dir, *s;

    if (!unlinkat(at, last, AT_REMOVEDIR) || errno==ENOENT) return 0;
    if (errno!=ENOTEMPTY && errno!=EEXIST) {
      perror_msg("can't remove: %s", name);
      return 1;
    }
    if (tar_mounted(name, at, last)) return 1;
    dir = xstrdup(name);
    s = dir+strlen(dir);
    // (the directory it is in, for messages)
    while (s>dir && s[-1]=='/') s--;
    while (s>dir && s[-1]!='/') s--;
    *s = 0;
    stays = dirtree_readat(at, dir, last, tar_unlinknode)==DIRTREE_ABORTVAL;
    free(dir);
  }

  return stays;
}

// dialectsh: open the new file of a member. What was there is removed, also with
// --overwrite, so it is always new: not a second name of another file that some
// other process puts there meanwhile. A policy is asked about the name as
// it is written, so with one the file is opened by it, and must then be the one
// in the directory we hold: another process may have put a link on the way.
static int tar_openfile(char *name, int at, char *last)
{
  // Interrupted tar writes must not leave executable files. Limit the initial
  // mode to the member's masked read bits and owner write, keeping files private
  // while root may still need to restore ownership. The mode comes at the end.
  int flags = O_WRONLY|O_CREAT|O_CLOEXEC|O_NOFOLLOW|O_EXCL,
    mode = TT.hdr.mode & (geteuid() ? 0644 : 0600) & ~toys.old_umask;

  return vp_restricted() ? open(name, flags, mode) : openat(at, last, flags, mode);
}

// The owner of a member, as a warning when it cannot be set. (dialectsh: also
// for --same-owner when not root, which GNU tar tries and reports; the names
// and --owner/--group are used)
static void tar_setowner(char *name, int fd, int at, char *last)
{
  int u, g;

  if (FLAG(o) || (geteuid() && !FLAG(same_owner))) return;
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

  u = TT.hdr.uid, g = TT.hdr.gid;
  if (fd>=0 ? fchown(fd, u, g) : fchownat(at, last, u, g, AT_SYMLINK_NOFOLLOW))
    perror_msg("%.*s: Cannot change ownership to uid %d, gid %d",
      (int)strlen(name)-(strlen(name)>1 && strend(name, "/")), name, u, g);
}

// dialectsh: --selinux gives the new file its label, after it is made: the
// label for new files is the thread's, and would stay for others. One that
// cannot be set is a warning, as in GNU tar. A hard link has its file's. A
// directory gets it at the end: files without one take after the directory
static void tar_setlabel(char *name, int fd, int at, char *last)
{
  char *label = "security.selinux", *path = last;
  int len, rc;

  if (!FLAG(selinux) || !TT.hdr.label) return;
  len = strlen(TT.hdr.label)+1;
  if (fd>=0) rc = xattr_fset(fd, label, TT.hdr.label, len, 0);
  else {
    if (at>=0) path = xmprintf("/proc/thread-self/fd/%d/%s", at, last);
    rc = xattr_lset(path, label, TT.hdr.label, len, 0);
    if (path!=last) {
      int e = errno;

      free(path);
      errno = e;
    }
  }
  if (rc) fprintf(stderr, "%s: Cannot set SELinux context for file '%s': %s\n",
    toys.which->name, name, strerror(errno));
}

// A regular file with its contents, in place of what was removed. Nonzero: the
// contents are still to be passed over
static int extract_file(char *name, int at, char *last, int mode)
{
  struct timespec times[2] = {{TT.hdr.mtime, TT.hdr.mtime_nsec}};
  struct stat st, held;
  int fd = tar_openfile(name, at, last);

  if (fd<0) {
    perror_msg_raw(name);
    return 1;
  }
  // (never written: another process has moved the directory, or put a link on
  // the way of the name that tar_openfile() used. A second name: it was made
  // elsewhere, and linked into the directory we hold)
  if (fstat(fd, &st) || fstatat(at, last, &held, AT_SYMLINK_NOFOLLOW)
      || !same_file(&st, &held) || (vp_restricted() && held.st_nlink>1))
  {
    error_msg("%s: replaced while it was extracted", name);
    close(fd);
    return 1;
  }
  sendfile_sparse(fd);
  tar_setlabel(name, fd, at, last);
  tar_setowner(name, fd, at, last);
  if ((fstat(fd, &st) || (st.st_mode&07777)!=mode) && fchmod(fd, mode))
    perror_msg("%s: Cannot change mode to %04o", name, mode);
  times[1] = times[0];
  if (!FLAG(m) && futimens(fd, times))
    perror_msg("settime %lld %s", (long long)TT.hdr.mtime, name);
  // (dialectsh: some file systems tell a failed write only here)
  if (close(fd)) perror_msg("%s: Cannot close", name);

  return 0;
}

// dialectsh: make a link, a hard link or a node. In place of something, under
// another name first: what is there goes only when the new one could be made
static void extract_node(char *name, int at, char *last, struct stat *old,
  int mode)
{
  struct timespec times[2] = {{TT.hdr.mtime, TT.hdr.mtime_nsec}};
  int ala = TT.hdr.mode, hard = S_ISREG(ala), from = AT_FDCWD, rc;
  char *dest = last, *target = 0, *to = TT.hdr.link_target;

  // The target of a hard link must be in our directory, as a name. When it is a
  // symbolic link this makes another name of that link, wherever it leads: only
  // the directory the target is in counts.
  if (hard) {
    if ((from = tar_parent(to, &target, 0, name))==-1) {
      if (errno==ENOENT)
        perror_msg("%s: Cannot hard link to '%s'", name, to);
      return;
    }
    // (nothing but a directory has a name with a slash at the end)
    if (strend(to, "/")) {
      free(target);
      if (from>=0) close(from);
      errno = ENOTDIR;
      return perror_msg("%s: Cannot hard link to '%s'", name, to);
    }
  }
  if (old) {
    unsigned long long id;

    xgetrandom(&id, sizeof(id));
    TT.tempat = at;
    sprintf(dest = TT.temp, ".tar-%016llx", id);
  }
  if (hard) rc = linkat(from, target, at, dest, 0);
  else if (S_ISLNK(ala)) rc = symlinkat(to, at, dest);
  else rc = mknodat(at, dest, ala&~toys.old_umask, TT.hdr.device);
  if (rc) {
    if (hard) perror_msg("%s: Cannot hard link to '%s'", name, to);
    else if (S_ISLNK(ala)) perror_msg("can't link '%s' -> '%s'", name, to);
    else perror_msg("can't create '%s'", name);
    *TT.temp = 0;
  } else if (old) {
    if (FLAG(recursive_unlink) && tar_unlinktree(name, at, last, old)) rc = 1;
    else if ((S_ISDIR(old->st_mode) && unlinkat(at, last, AT_REMOVEDIR)
        && errno!=ENOENT) || renameat(at, dest, at, last)) {
      perror_msg("can't remove: %s", name);
      rc = 1;
    }
    // (after a rename onto another name of the same file it is still there)
    if (unlinkat(at, dest, 0) && errno!=ENOENT) perror_msg("%s: %s", name, dest);
    *TT.temp = 0;
  }
  free(target);
  if (from>=0) close(from);
  // (dialectsh: what a hard link leads to has its owner, mode and time already,
  // or it is a symbolic link, which keeps its own)
  if (rc || hard) return;

  tar_setlabel(name, -1, at, last);
  tar_setowner(name, -1, at, last);
  if (!S_ISLNK(ala) && chmod_nofollow(at, last, mode))
    perror_msg("%s: Cannot change mode to %04o", name, mode);
  times[1] = times[0];
  if (!FLAG(m) && utimensat(at, last, times, AT_SYMLINK_NOFOLLOW))
    perror_msg("settime %lld %s", (long long)TT.hdr.mtime, name);
}

// A directory: what is there stays when it is one
static void extract_dir(char *name, int at, char *last, struct stat *old,
  int mode)
{
  struct timespec mtime = {TT.hdr.mtime, TT.hdr.mtime_nsec};
  int cd = TT.dirfds ? TT.dirfds[TT.current] : AT_FDCWD;

  // Keep the entry and its metadata under -k
  if (old && (FLAG(k) || FLAG(skip_old_files))) return;
  // dialectsh: a policy is asked before a conflicting file or link is removed. It
  // may also keep a directory already there from being written (the "./" of an
  // archive unpacked into a tree whose files only it allows): that keeps its
  // mode, owner and times; what is in it is still unpacked
  if (vp_askreplace(name)) {
    if (!old || !S_ISDIR(old->st_mode)) perror_msg("%s", name);
    return;
  }
  if (old && !S_ISDIR(old->st_mode) && unlinkat(at, last, 0) && errno!=ENOENT)
    return perror_msg("can't remove: %s", name);
  if (old && FLAG(recursive_unlink) && tar_unlinktree(name, at, last, old))
    return;
  if (mkdirat(at, last, 0700) && errno != EEXIST)
    return perror_msg("%s: can't create", name);
  // Writing files into a directory takes a mode that allows it, and changes its
  // time, so both are set when the contents are written.
  if (dirlater_add(&TT.dirs, cd, name, at, last, mode, FLAG(m) ? 0 : &mtime))
    return perror_msg("%s: Cannot open", name);
  if (FLAG(selinux) && TT.hdr.label) TT.dirs->label = xstrdup(TT.hdr.label);
  tar_setowner(name, -1, at, last);
}

// dialectsh: -k, --skip-old-files and --keep-newer-files: does the entry that is
// there stay? As GNU tar: -k tells it (a hard link already made is fine),
// --skip-old-files never does
static int extract_keeps(char *name, struct stat *old)
{
  int ala = TT.hdr.mode, hard = S_ISREG(ala) && TT.hdr.link_target;
  struct stat target;

  // a file at least as new as the member; a warning, not an error, as GNU tar
  if (FLAG(keep_newer_files) && old->st_mtime >= TT.hdr.mtime) {
    fprintf(stderr, "%s: Current '%s' is newer or same age\n",
      toys.which->name, name);
    return 1;
  }
  if (FLAG(skip_old_files)) return 1;
  if (!FLAG(k)) return 0;
  if (hard && !lstat(TT.hdr.link_target, &target) && same_file(old, &target));
  else if (hard)
    error_msg("%s: Cannot hard link to '%s': File exists", name,
      TT.hdr.link_target);
  else if (S_ISLNK(ala))
    error_msg("%s: Cannot create symlink to '%s': File exists", name,
      TT.hdr.link_target);
  else error_msg("%s: Cannot open: File exists", name);

  return 1;
}

static void tar_refuse(char *name)
{
  if (S_ISREG(TT.hdr.mode)) error_msg("refused hard link '%s' -> '%s' (policy or untrusted)", name, TT.hdr.link_target);
  else error_msg("refused special file '%s' (policy or untrusted)", name);
}

// Make the member NAME, which is LAST in the directory AT holds. Nonzero: a
// file's contents are still to be passed over
static int extract_held(char *name, int at, char *last, int refused)
{
  int ala = TT.hdr.mode, mode = FLAG(p) ? ala&07777 : ala&0777&~toys.old_umask;
  int hard = S_ISREG(ala) && TT.hdr.link_target, file = S_ISREG(ala) && !hard;
  struct stat st, target, *old = &st;

  if (fstatat(at, last, &st, AT_SYMLINK_NOFOLLOW)) {
    if (errno != ENOENT) {
      perror_msg("%s: Cannot stat", name);
      return 1;
    }
    old = 0;
  }
  if (S_ISDIR(ala)) {
    extract_dir(name, at, last, old, mode);
    return 0;
  }
  if (old && extract_keeps(name, old)) return 1;
  if (refused) {
    tar_refuse(name);
    return 0;
  }

  // Stripping or transforming both names can leave the link already in place.
  if (old && hard && !lstat(TT.hdr.link_target, &target)
      && same_file(old, &target)) return 0;
  // dialectsh: what is there is removed, so a policy is asked about writing that
  // name first (core/vp.c), and about the new file, made with O_EXCL, before the
  // old one goes. A new link is not opened, so it is asked about here (a new file
  // is where it is opened)
  if (old && file ? vp_askrenewat(AT_FDCWD, name, 1)
      : (old || !S_ISREG(ala)) && vp_askreplace(name)) {
    perror_msg("%s", name);
    return 1;
  }
  // dialectsh: an empty symlink target is refused before the file there goes
  if (S_ISLNK(ala) && (!TT.hdr.link_target || !*TT.hdr.link_target)) {
    error_msg("can't link '%s': empty link target", name);
    return 0;
  }
  if (!file) {
    extract_node(name, at, last, old, mode);
    return 0;
  }
  if (old) {
    if (FLAG(recursive_unlink) && tar_unlinktree(name, at, last, old)) return 1;
    if (tar_remove(name, at, last)) return 1;
  }

  return extract_file(name, at, last, mode);
}

// Extract a member. Everything is done in its directory, which is held: no path
// is looked up twice, and none that ends in a slash, with which a link would be
// followed, reaches the system.
static void extract_to_disk(char *name)
{
  int ala = TT.hdr.mode, hard = S_ISREG(ala) && TT.hdr.link_target, at,
    len = strlen(name);
  char *last;
  // dialectsh: under a policy or untrusted code no open event sees a hard link
  // (a second path to a file the policy may deny) or a device node: refused,
  // before anything at that name is removed
  int refused = vp_restricted()
    && (hard || !(S_ISREG(ala) || S_ISDIR(ala) || S_ISLNK(ala)));

  // (a directory's name stays as it is written, for messages and the policy)
  if (!S_ISDIR(ala)) while (len>1 && name[len-1]=='/') name[--len] = 0;
  if ((at = tar_parent(name, &last, !refused, 0))==-1) {
    if (errno==ENOENT) tar_refuse(name);
    return skippy(TT.hdr.size);
  }
  if (extract_held(name, at, last, refused)) skippy(TT.hdr.size);
  if (FLAG(recursive_unlink)) tar_markours(at, last);
  if (at>=0) close(at);
  free(last);
}

// dialectsh: the date column of tar -tv for the time t: the number of seconds
// when its year does not fit an int, as GNU tar
static void tar_date(char *buf, time_t t)
{
  struct tm *tm = (FLAG(utc) ? gmtime : localtime)(&t);

  if (!tm) sprintf(buf, "%lld", (long long)t);
  else {
    buf += sprintf(buf, "%lld-%02d-%02d %02d:%02d", 1900LL+tm->tm_year,
      1+tm->tm_mon, tm->tm_mday, tm->tm_hour, tm->tm_min);
    if (FLAG(full_time)) sprintf(buf, ":%02d", tm->tm_sec);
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

// dialectsh: GNU sparse PAX 0.x keeps the map in the attributes, as repeated
// offset and numbytes records (0.0) or as one comma separated list (0.1).
// Collect them, s is the attribute after "GNU.sparse."; 0 if it is another one.
static int sparse0_field(char *s, int first)
{
  long long ll, *to = 0;
  int list = 0, want = -1;

  if (strstart(&s, "size=")) to = &TT.sp0.size;
  else if (strstart(&s, "numblocks=")) to = &TT.sp0.count;
  else if (strstart(&s, "offset=")) want = 0;
  else if (strstart(&s, "numbytes=")) want = 1;
  else if (strstart(&s, "map=")) list = 1;
  else return 0;

  if (first) {
    TT.sp0.size = TT.sp0.count = -1;
    TT.sp0.len = TT.sp0.bad = 0;
  }
  if (list) TT.sp0.len = 0;
  else if (want>=0 && (TT.sp0.len&1) != want) TT.sp0.bad = 1;

  do {
    if (*s<'0' || *s>'9') break;
    for (ll = 0; *s>='0' && *s<='9'; s++) {
      if (ll>(LLONG_MAX-(*s-'0'))/10) {
        TT.sp0.bad = 1;
        return 1;
      }
      ll = 10*ll+(*s-'0');
    }
    if (!*s || (list && *s==',')) {
      if (to) *to = ll;
      else {
        // room for the extent sparse0_map() can add
        if (!(TT.sp0.len&511))
          TT.sp0.map = xrealloc(TT.sp0.map, (TT.sp0.len+514)*sizeof(ll));
        TT.sp0.map[TT.sp0.len++] = ll;
      }
      if (!*s) return 1;
    }
  } while (list && *s++==',');
  TT.sp0.bad = 1;

  return 1;
}

// Check the collected 0.x map against the member and use it: extents in order
// and apart, inside the file's size, and together exactly the data stored.
static int sparse0_map(void)
{
  long long *map = TT.sp0.map, pos = 0, stored = 0;
  int i, len = TT.sp0.len;

  if (TT.sp0.bad || TT.sp0.size<0 || (len&1) || TT.sp0.count != len/2) return 0;
  for (i = 0; i<len; i += 2) {
    if (map[i]<pos || map[i]>TT.sp0.size || map[i+1]>TT.sp0.size-map[i])
      return 0;
    pos = map[i]+map[i+1];
    stored += map[i+1];
  }
  if (stored != TT.hdr.size) return 0;

  // an empty extent at the end gives the file its size after a last hole
  if (!len) map = xrealloc(map, 2*sizeof(*map));
  if (!len || pos<TT.sp0.size) {
    map[len++] = TT.sp0.size;
    map[len++] = 0;
  }
  free(TT.sparse);
  TT.sparse = map;
  TT.sp0.map = 0;
  TT.sparselen = len/2;
  TT.hdr.ssize = TT.sp0.size;

  return 1;
}

// dialectsh: where the last extent of a sparse map ends
static long long tar_mapend(void)
{
  long long *last = TT.sparse+2*TT.sparselen-2;

  if (tar_badsize(last[0]) || tar_badsize(last[1])) {
    toys.exitval = 2;
    error_exit("bad sparse map");
  }

  return last[0]+last[1];
}

// dialectsh: Solaris' access control list. It stands between a file's PAX header and
// the file, which both belong to. A header without magic (v7) has no such type
static int tar_acl(struct tar_hdr *tar)
{
  return tar->type=='A' && *tar->magic;
}

// dialectsh: a volume label (V) and GNU's old list of long names (N) are no files
// either, but members to the headers before them
static int tar_nofile(struct tar_hdr *tar)
{
  return tar->type=='V' || (tar->type=='N' && *tar->magic) || tar_acl(tar);
}

// dialectsh: no type of a member that is known here: it is a regular file, as
// POSIX has it, and told. (D is a directory of a GNU incremental archive, M the
// rest of a file that begins in another volume.)
static int tar_unknown(int type)
{
  return type && (type<'0' || type>'7') && type!='D' && type!='M'
    && type!='S';
}

// (the type itself may be any byte)
static char *tar_typename(int type)
{
  static char buf[8];

  sprintf(buf, type<32 || type>126 ? "\\%03o" : "%c", type);

  return buf;
}

// dialectsh: is this a header? Its magic is known or missing, and the checksum is
// right as GNU tar has it: of the whole block (star has a signature at its end)
// or of signed bytes (old writers). With a long name outside ASCII the sum has
// six digits, which is_tar_header() does not take.
// A listing also takes a PAX header with another magic, and tells it
static int tar_isheader(struct tar_hdr *h)
{
  int i, sum = 8*' ', high = 0;
  char *p = (void *)h, text[9];

  if (*h->magic && smemcmp(h->magic, "ustar", 5)
      && !(FLAG(t) && h->type && strchr("gxX", h->type))) return 0;
  for (i = 0; i<512; i += i==147 ? 9 : 1) {
    sum += p[i];
    high += p[i]>127;
  }
  memcpy(text, h->chksum, 8);
  text[8] = 0;
  p = text+strspn(text, " ");
  if (!isdigit(*p)) return 0;
  i = strtol(p, 0, 8);

  return i==sum || i==sum-256*high || is_tar_header(h);
}

// dialectsh: whatever ends the reading of an archive is status 2, as in GNU tar
static void tar_status(int sig)
{
  if (toys.exitval==1) toys.exitval = 2;
}

// dialectsh: the data of a large PAX header, read in blocks: it can be made of
// millions of records
struct tar_paxin {
  long long left;
  unsigned at, got;
  char buf[4096];
};

// the next LEN bytes, which must be there; TO can be 0: pass them over
static void paxin_read(struct tar_paxin *in, char *to, long long len)
{
  unsigned n;

  for (; len; len -= n) {
    if (in->at==in->got) {
      if (!to && len>=sizeof(in->buf)) {
        in->left -= len;
        return skippy(len);
      }
      in->at = 0;
      in->got = in->left>sizeof(in->buf) ? sizeof(in->buf) : in->left;
      tar_read(in->buf, in->got);
      in->left -= in->got;
    }
    n = in->got-in->at;
    if (n>len) n = len;
    if (to) to = (char *)memcpy(to, in->buf+in->at, n)+n;
    in->at += n;
  }
}

// dialectsh: the records of a PAX header over 1 MiB. A large vendor attribute need
// not prevent extraction: what is kept stays within 1 MiB, and larger values are
// passed over after a look at their key. A sparse map or a path is never lost
// without a word
static unsigned compact_pax(char **result, long long left)
{
  unsigned used = 0, limit = 1<<20;
  struct tar_paxin in = {left};
  char prefix[256], *buf = *result = xmalloc(limit+sizeof(prefix));

  while (left) {
    char *key, *end;
    unsigned n = 0;
    long long len;

    for (;;) {
      if (n==sizeof(prefix)-1 || n>=left) error_exit("bad PAX length");
      paxin_read(&in, prefix+n, 1);
      // Zeros after the last record are padding.
      if (!n && !*prefix) {
        paxin_read(&in, 0, left-1);
        buf[used] = 0;
        return used;
      }
      if (prefix[n]<'0' || prefix[n]>'9') break;
      n++;
    }
    if (!n || prefix[n]!=' ') error_exit("bad PAX length");
    prefix[n++] = 0;
    errno = 0;
    len = strtoll(prefix, &end, 10);
    if (errno || *end || len<n+3 || len>left) error_exit("bad PAX length");
    prefix[n-1] = ' ';
    // Bound the retained data plus one record length field. The
    // length itself is framing, not part of the key and value.
    if (len-n <= (long long)limit-used) {
      memcpy(buf+used, prefix, n);
      paxin_read(&in, buf+used+n, len-n);
      used += len;
      if (buf[used-1]!='\n') error_exit("bad PAX terminator");
    } else {
      char last;

      key = prefix+n;
      while (1) {
        if (n==sizeof(prefix)-1 || n>=len-1) error_exit("bad PAX key");
        paxin_read(&in, prefix+n, 1);
        if (!prefix[n] || prefix[n]=='\n') error_exit("bad PAX key");
        if (prefix[n++]=='=') break;
      }
      prefix[n-1] = 0;
      if (!*key || !strcmp(key, "path") || !strcmp(key, "linkpath")
          || !strcmp(key, "size") || !strcmp(key, "mtime")
          || !strcmp(key, "security.selinux")
          || !strcmp(key, "RHT.security.selinux") || !strncmp(key, "GNU.sparse.", 11))
        error_exit("PAX metadata exceeds 1 MiB");
      paxin_read(&in, 0, len-n-1);
      paxin_read(&in, &last, 1);
      if (last!='\n') error_exit("bad PAX terminator");
    }
    left -= len;
  }
  buf[used] = 0;
  return used;
}

static void tar_nopax(struct tar_pax *pax)
{
  free(pax->name);
  free(pax->link);
  free(pax->label);
  memset(pax, 0, sizeof(*pax));
  pax->size = -1;
}

// a PAX time: seconds, also negative ones, with or without a fraction
static int tar_paxtime(char *s, struct timespec *to)
{
  int negative = *s=='-';
  long scale = 100000000;
  char *end;

  if (!isdigit(s[negative])) return 0;
  errno = to->tv_nsec = 0;
  to->tv_sec = strtoll(s, &end, 10);
  if (*end=='.') {
    for (end++; isdigit(*end); scale /= 10) to->tv_nsec += (*end++-'0')*scale;
  }
  if (errno || *end || (negative && to->tv_nsec && to->tv_sec==LLONG_MIN))
    return 0;
  if (negative && to->tv_nsec) {
    to->tv_sec--;
    to->tv_nsec = 1000000000-to->tv_nsec;
  }

  return 1;
}

// a PAX size, or -1
static long long tar_paxsize(char *s)
{
  long long size;
  char *end;

  errno = 0;
  size = strtoll(s, &end, 10);

  return !isdigit(*s) || errno || *end || tar_badsize(size) ? -1 : size;
}

// dialectsh: read a PAX header, "LEN NAME=VALUE\n" records: x for the next member,
// g for all that follow. As in GNU tar it takes the place of all that one of its
// type said before, an empty value is none, and what comes after a malformed
// record does not count. The archive is read once, from wherever it comes: what a
// header changes is applied here, never by a look ahead. Returns 1 for a malformed
// record
static int tar_readpax(struct tar_pax *pax, int all)
{
  char *buf = 0, *p, *pp, *end;
  unsigned bytes, len;
  int named = 0, blanks;
  long long record;

  tar_nopax(pax);
  if (TT.hdr.size>1<<20) bytes = compact_pax(&buf, TT.hdr.size);
  else alloread(&buf, bytes = TT.hdr.size);
  // (zeros after the last record are padding. Not sscanf(), which looks for the
  // end of all records each time: the time would grow with the square)
  for (p = buf; p-buf<bytes && *p; p += len) {
    pp = p+strspn(p, " \t");
    if (!isdigit(*pp)) break;
    record = strtoll(pp, &pp, 10);
    if (record<=pp-p+1 || record>bytes-(p-buf) || p[record-1]!='\n') break;
    p[(len = record)-1] = 0;
    if (!(blanks = strspn(pp, " \t"))) break;
    pp += blanks;
    // (a zero in the name ends the search)
    if (!strchr(pp, '=')) break;
    // (Red Hat's older name of the label: no other key has the prefix)
    if (strstart(&pp, "RHT.security.selinux=")) pp -= 17;
    if (strstart(&pp, "mtime=")) {
      if (!(pax->timed = tar_paxtime(pp, &pax->mtime)))
        error_msg("Malformed extended header: invalid mtime");
    // (the member's size, over the ustar field's: a file of 8 GiB or more has it
    // only here. A listing can go on by the field; to extract it is too unsure)
    } else if (strstart(&pp, "size=")) {
      if ((pax->size = tar_paxsize(pp))<0) {
        if (!FLAG(t)) error_exit("bad PAX size");
        error_msg("bad PAX size");
      }
    // (a sparse member's path is a placeholder)
    } else if (strstart(&pp, "path=")) {
      if (*pp && !named) freedup(&pax->name, pp);
    } else if (strstart(&pp, "linkpath=")) {
      if (*pp) freedup(&pax->link, pp);
    } else if (all) continue;
    else if (strstart(&pp, "security.selinux=")) freedup(&pax->label, pp);
    else if (strstart(&pp, "GNU.sparse.name=")) {
      if (*pp) {
        freedup(&pax->name, pp);
        named = 1;
      }
    } else if (strstart(&pp, "GNU.sparse.realsize=")) {
      if ((pax->oldsparse = tar_paxsize(pp))<0) error_msg("bad PAX size");
    }
    // PAX 0.x stores extents in attributes, 1.0 in the member data.
    else if (strstart(&pp, "GNU.sparse.") && sparse0_field(pp, !pax->sparse))
      pax->sparse |= TT.hdr.size>1<<20 ? 2 : 1;
  }
  if ((named = p-buf<bytes && *p)) error_msg("Malformed extended header");
  free(buf);

  return named;
}

// dialectsh: a number with something else in its field
static int tar_badfield(char *s, int len)
{
  if (*s&128) return 0;
  while (len && *s==' ') s++, len--;
  while (len && *s>='0' && *s<='7') s++, len--;

  return len && *s && *s!=' ';
}

// dialectsh: GNU tar's messages and status 2; LEN bytes of the first block are there
static void tar_noarchive(int len)
{
  error_msg("This does not look like a tar archive");
  if (len>0) error_msg("Skipping to next header");
  toys.exitval = 2;
  error_exit("there were errors (see above)");
}

static void unpack_tar(char *first)
{
  struct tar_operand *operand;
  struct tar_hdr tar;
  int i, and = 0, begun = 0, acl, sparse_v0;
  struct timespec mtime;
  long long stored;
  unsigned maj, min;
  int sized;
  char *s, *name, *vname, *longname = 0, *longlink = 0;

  tar_nopax(&TT.pax);
  tar_nopax(&TT.all);
  for (;;) {
    if (first) {
      memcpy(&tar, first, i = 512);
      first = 0;
    } else {
      // align to next block and read it
      if (TT.hdr.size%512) skippy(512-TT.hdr.size%512);
      if ((i = readall(TT.fd, &tar, 512))<0) tar_readfail();
      // (dialectsh: a decompressor gave less than a block: its status first)
      if (!begun && i!=512) {
        tar_child();
        tar_noarchive(i);
      }
    }
    begun = 1;

    // dialectsh: a header cut short by the end of the input ends the archive
    // quietly, as GNU tar
    if (i && i!=512) return;

    // Two consecutive empty headers ends tar even if there's more data
    if (!i || !*tar.name) {
      if (!i || and++) return;
      TT.hdr.size = 0;
      continue;
    }
    // Is this a valid TAR header?
    if (!tar_isheader(&tar)) error_exit("bad header");
    // ensure null temination even of pathological packets
    tar.padd[0] = and = 0;
    TT.hdr.size = OTOI(tar.size);
    if (tar_badsize(TT.hdr.size)) error_exit("bad header");
    // (dialectsh: Solaris' old name for a PAX header)
    if (tar.type=='X') tar.type = 'x';

    // If this header isn't writing something to the filesystem
    if (tar.type && strchr("KLgx", tar.type)) {
      if (*tar.magic && smemcmp(tar.magic, "ustar", 5))
        error_msg("Invalid extended header signature");
      if (tar.type=='x') tar_readpax(&TT.pax, 0);
      else if (tar.type=='g') tar_readpax(&TT.all, 1);
      // Read link or long name (dialectsh: a member never goes by the cut name in
      // its header instead)
      else if (TT.hdr.size>1<<20) error_exit("long name exceeds 1 MiB");
      else alloread(tar.type=='K'?&TT.hdr.link_target:&TT.hdr.name, TT.hdr.size);

      continue;
    }

    // dialectsh: what the PAX headers say counts over GNU's long names and the
    // fields, as in GNU tar
    acl = tar_acl(&tar);
    if ((sized = !acl && (TT.pax.size>=0 || TT.all.size>=0)))
      TT.hdr.size = TT.pax.size>=0 ? TT.pax.size : TT.all.size;
    // (dialectsh: no file, so never extracted; a listing shows it as an empty file.
    // It takes the names and records before it, but an access control list leaves
    // them to its file, and is listed under the same name)
    if (tar_nofile(&tar)) {
      skippy(TT.hdr.size+(-TT.hdr.size&511));
      TT.hdr.size = 0;
      if (!FLAG(t)) {
        if (acl) continue;
        goto done;
      }
      if (acl) {
        freedup(&longname, TT.hdr.name);
        freedup(&longlink, TT.hdr.link_target);
      } else TT.pax.sparse = TT.pax.oldsparse = 0;
      tar.type = '0';
    }
    if ((s = TT.pax.name ? : TT.all.name)) freedup(&TT.hdr.name, s);
    if ((s = TT.pax.link ? : TT.all.link)) freedup(&TT.hdr.link_target, s);
    freedup(&TT.hdr.label, TT.pax.label);
    TT.hdr.oldsparse = acl ? 0 : TT.pax.oldsparse;
    sparse_v0 = acl ? 0 : TT.pax.sparse;

    // Handle sparse file type
    TT.sparselen = 0;
    // dialectsh: sparse_v0 stays set for a 0.x member that is refused: a bad
    // map, or one from attributes over the 1 MiB budget (still listed)
    if (sparse_v0) {
      if ((tar.type && tar.type != '0') || TT.hdr.oldsparse>0 || !sparse0_map())
        sparse_v0 = 1;
      else if (FLAG(t) || !(sparse_v0&2)) sparse_v0 = 0;
    }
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
          tar_read(s = sparse, 512);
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
    } else if (!TT.sparselen) {
      TT.hdr.ssize = TT.hdr.size;

      // Handle GNU sparse PAX 1.0
      if (TT.hdr.oldsparse>0) {
        char sparse[512], c;
        long long ll = 0, msize = TT.hdr.size;

        s = sparse+512;
        for (i = 0;;) {
          if (s == sparse+512) {
            if (TT.hdr.size<512) break;
            tar_read(s = sparse, 512);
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
          ll = tar_mapend();
          if (TT.hdr.oldsparse>ll)
            TT.sparse[2*TT.sparselen++] = TT.hdr.oldsparse;
        }
        // dialectsh: the member's size is the real one, not the stored one
        ll = TT.sparselen ? tar_mapend() : 0;
        TT.hdr.ssize = TT.hdr.oldsparse>ll ? TT.hdr.oldsparse : ll;
        TT.hdr.oldsparse = 0;
      }
    }

    // At this point, we have something to output. Convert metadata.
    // (dialectsh: a damaged mode does not keep a listing from its name)
    if (FLAG(t) && tar_badfield(tar.mode, sizeof(tar.mode))) {
      error_msg("Invalid mode");
      TT.hdr.mode = 0;
    } else TT.hdr.mode = OTOI(tar.mode)&0xfff;
    // (dialectsh: v7 has no magic, but its links are links. The directory of a
    // GNU incremental archive is type D, its data the names that were in it:
    // passed over below, and nothing is deleted for it)
    if (tar.type=='D') TT.hdr.mode |= S_IFDIR;
    else if (tar.type<'0' || tar.type>'7') TT.hdr.mode |= 0x8000;
    else TT.hdr.mode |= (char []){8,8,10,2,6,4,1,8}[tar.type-'0']<<12;
    TT.hdr.uid = OTOI(tar.uid);
    TT.hdr.gid = OTOI(tar.gid);
    if (TT.pax.timed) mtime = TT.pax.mtime;
    else if (TT.all.timed) mtime = TT.all.mtime;
    else mtime = (struct timespec){OTOI(tar.mtime), 0};
    TT.hdr.mtime = mtime.tv_sec;
    TT.hdr.mtime_nsec = mtime.tv_nsec;
    // (dialectsh: v7 has no device numbers, whatever is there)
    maj = *tar.magic ? OTOI(tar.major) : 0;
    min = *tar.magic ? OTOI(tar.minor) : 0;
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

    // (dialectsh: only a link has a target, whatever the field holds)
    if (tar.type!='1' && tar.type!='2') freedup(&TT.hdr.link_target, 0);
    // (dialectsh: an empty one too, which is refused when it is made)
    else if (!TT.hdr.link_target)
      TT.hdr.link_target = xstrndup(tar.link, sizeof(tar.link));
    if (!TT.hdr.name) TT.hdr.name = tar_fieldname(&tar);
    stored = tar_stored(tar.type, TT.hdr.name, TT.hdr.size, sized);

    // Old broken tar recorded dir as "file with trailing slash"
    // (dialectsh: not as a hard link)
    if (S_ISREG(TT.hdr.mode) && tar.type!='1'
        && (s = strend(TT.hdr.name, "/"))) {
      if (tar_unknown(tar.type)) *s = 0;
      else TT.hdr.mode = (TT.hdr.mode & ~S_IFMT) | S_IFDIR;
    }

    // Non-regular files have no contents (dialectsh: what is stored for one
    // all the same is passed over).
    if (TT.hdr.link_target || !S_ISREG(TT.hdr.mode)) {
      skippy(stored+(-stored&511));
      // (a listing shows how long the list of names is, as GNU tar)
      if (tar.type!='D') TT.hdr.ssize = 0;
      stored = 0;
    }
    TT.hdr.size = stored;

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

    // dialectsh: a listing shows the stored names unless asked for the
    // transformed ones (--show-transformed-names), as GNU tar
    name = TT.hdr.name;
    if (!FLAG(t) || FLAG(show_transformed_names)) {
      if (xform(&name, 'r')) {
        free(TT.hdr.name);
        TT.hdr.name = name;
      }
      if ((i = "\0hs"[stridx("12", tar.type)+1]))
        xform(&TT.hdr.link_target, i);
    }

    // dialectsh: as GNU tar, no member is written outside the directory: a
    // leading / and anything up to a ".." component are dropped (and told,
    // also when listing), a name with a ".." component is not extracted
    if (!FLAG(P)) {
      int dd;
      char *sn = tar_safename(name, &dd, "member names");

      if (!FLAG(t)) {
        if (dd) {
          error_msg("%s: Member name contains '..'", name);
          toys.exitval = 2;
          skippy(TT.hdr.size);
          goto done;
        }
        name = sn;
        if (tar.type == '1' && TT.hdr.link_target) {
          char *l = tar_safename(TT.hdr.link_target, &dd, "hard link targets");

          memmove(TT.hdr.link_target, l, strlen(l)+1);
        }
      }
    }

    // dialectsh: a member with too few components is skipped whatever its
    // type, and a hard link's target loses as many, as GNU tar (a short file
    // name overwrote a file of that name at the top)
    vname = name;
    name = strip_components(name);
    if (*name && TT.strip && tar.type == '1' && TT.hdr.link_target) {
      char *l = strip_components(TT.hdr.link_target);

      if (!*l) *name = 0;
      memmove(TT.hdr.link_target, l, strlen(l)+1);
    }

    if (*name && sparse_v0) error_msg((sparse_v0&2)
      ? "%s: sparse map in a PAX header over 1 MiB" : "%s: bad sparse map", name);
    // (dialectsh: GNU tar takes "." for the name, which a file cannot have)
    if (!*vname && !FLAG(t) && !S_ISDIR(TT.hdr.mode))
      error_msg("member without a name: not extracted");
    if (!*name) skippy(TT.hdr.size);
    else if (FLAG(t)) {
      if (FLAG(v)) {
        char perm[12], ug[200], size[48], date[48];
        int pad;

        // dialectsh: GNU tar's columns: owner/group and size share a field
        // of 19 that widens for the rest of the listing when one is longer;
        // a hard link is type h; --numeric-owner shows the ids
        mode_to_string(TT.hdr.mode, perm);
        if (tar.type == '1') *perm = 'h';
        else if (tar_unknown(tar.type)) *perm = '?';
        else if (tar.type == 'M') *perm = 'M';
        printf("%s ", perm);
        if (FLAG(numeric_owner) || !*TT.hdr.uname || !*TT.hdr.gname)
          snprintf(ug, sizeof(ug), "%u/%u", TT.hdr.uid, TT.hdr.gid);
        else snprintf(ug, sizeof(ug), "%s/%s", TT.hdr.uname, TT.hdr.gname);
        if (tar.type=='3' || tar.type=='4') sprintf(size, "%u,%u", maj, min);
        else sprintf(size, "%lld", TT.hdr.ssize);
        if ((pad = strlen(ug)+1+strlen(size)) > TT.ugw) TT.ugw = pad;
        printf("%s%*s", ug, (int)(TT.ugw-strlen(ug)), size);
        tar_date(date, TT.mtime ? TT.mtt : TT.hdr.mtime);
        if (strlen(date) > TT.datew) TT.datew = strlen(date);
        printf(" %-*s ", TT.datew, date);
      }
      // (dialectsh: link targets only with -v, names quoted as GNU tar does)
      tar_putname(stdout, name);
      if (FLAG(v) && TT.hdr.link_target) {
        printf(" %s ", tar.type=='2' ? "->" : "link to");
        tar_putname(stdout, TT.hdr.link_target);
      }
      if (FLAG(v) && tar_unknown(tar.type))
        printf(" unknown file type '%s'", tar_typename(tar.type));
      // (where in the file it goes on: GNU's header has it before the sparse map)
      if (FLAG(v) && tar.type == 'M')
        printf("--Continued at byte %lld--", otoi(369+(char *)&tar, 12));
      xputc('\n');
      skippy(TT.hdr.size);
    } else if (sparse_v0) {
      skippy(TT.hdr.size);
    } else {
      if (FLAG(v)) {
        FILE *out = FLAG(O) ? stderr : stdout;

        // (dialectsh: the name before --strip-components, as GNU tar)
        tar_putname(out, vname);
        // (dialectsh: a name that cannot be shown does not end the extraction,
        // tar_main tells it)
        fputc('\n', out);
        if (fflush(out) || ferror(out)) TT.unshown = 1;
      }
      // (dialectsh: a warning, not an error, as GNU tar)
      if (tar_unknown(tar.type))
        fprintf(stderr, "%s: %s: Unknown file type '%s', extracted as normal "
          "file\n", toys.which->name, name, tar_typename(tar.type));
      // (dialectsh: the beginning is not here: no file, told, as GNU tar)
      if (tar.type == 'M') {
        error_msg("%s: Cannot extract -- file is continued from another volume",
          name);
        skippy(TT.hdr.size);
      } else if (FLAG(O)) sendfile_sparse(1);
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
          vp_pipew(1);
          sendfile_sparse(fd);
          vp_pipew(-1);
          close(fd);
          fd = xpclose_both(pid, 0);
          if (fd) error_msg("%d: Child returned %d", pid, fd);
        }
      } else {
        extract_to_disk(name);
      }
    }

done:
    if (!acl) tar_nopax(&TT.pax);
    free(TT.hdr.name);
    free(TT.hdr.link_target);
    free(TT.hdr.uname);
    free(TT.hdr.gname);
    free(TT.hdr.label);
    TT.hdr.label = TT.hdr.uname = TT.hdr.gname = 0;
    TT.hdr.name = longname;
    TT.hdr.link_target = longlink;
    longname = longlink = 0;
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
  int fd = strcmp(file, "-") ? open(file, O_RDONLY|O_CLOEXEC) : 0,
    delim = list==&TT.incl && (flags&FLAG_null) ? 0 : '\n';
  FILE *fp = fd > 0 ? xfdopen(fd, "r") : stdin;
  char *line = 0;
  size_t size = 0;
  ssize_t len;

  if (fd < 0) tar_fatal(file, "stat");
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
// (dialectsh: --anchored, --wildcards and --wildcards-match-slash share their
// flag with their no- form, so tar fits toybox's 64 flag bits; the flag says
// one of the two was given, the words here which and where. ignore-case keeps
// two flags: sorting reads FLAG(ignore_case).)
static void pattern_option(char *word, long long *incl, long long *excl)
{
  static const struct {
    const char *name;
    long long flag, clear;
  } opts[] = {
    {"wildcards", FLAG_wildcards}, {"no-wildcards", FLAG_wildcards, FLAG_wildcards},
    {"wildcards-match-slash", FLAG_wildcards_match_slash},
    {"no-wildcards-match-slash", FLAG_wildcards_match_slash,
      FLAG_wildcards_match_slash},
    {"anchored", FLAG_anchored}, {"no-anchored", FLAG_anchored, FLAG_anchored},
    {"ignore-case", FLAG_ignore_case}, {"no-ignore-case", FLAG_no_ignore_case, FLAG_ignore_case},
    {"no-recursion", FLAG_no_recursion}, {"null", FLAG_null}
  };
  int i;
  size_t len;

  if (!strstart(&word, "--") || !*word) return;
  len = strlen(word);
  for (i = 0; i<ARRAY_LEN(opts); i++) {
    if (!(toys.optflags&opts[i].flag) || strncmp(word, opts[i].name, len)) continue;
    *incl = (*incl & ~opts[i].clear) | (opts[i].flag & ~opts[i].clear);
    *excl = (*excl & ~opts[i].clear) | (opts[i].flag & ~opts[i].clear);
    break;
  }
}

// dialectsh: a usage error as GNU tar reports it, status 2
static void tar_usage(char *msg)
{
  error_msg("%s", msg);
  fprintf(stderr, "Try '%s --help' or '%s --usage' for more information.\n",
    toys.which->name, toys.which->name);
  toys.exitval = 2;
  xexit();
}

// the option for a compressed file that starts with these bytes, or 0
static long long tar_compression(char *hdr)
{
  // (dialectsh: compress, which gzip reads, and lzop)
  if (SWAP_BE16(*(short *)hdr)==0x1f9d || !smemcmp(hdr, "\x89LZO\0\r\n\x1a\n", 9)) {
    TT.I = *hdr==0x1f ? "gzip" : "lzop";
    return FLAG_I;
  }
  if (SWAP_BE16(*(short *)hdr)==0x1f8b) return FLAG_z;
  if (!smemcmp(hdr, "BZh", 3)) return FLAG_j;
  if (!smemcmp(hdr, "\x28\xb5\x2f\xfd", 4)) return FLAG_Z;
  if (peek_be(hdr, 7) == 0xfd377a585a0000ULL) return FLAG_J;

  return 0;
}

// dialectsh: this archive is not written to: status 2 as GNU tar
static void tar_unusable(char *why)
{
  error_msg("%s", why);
  toys.exitval = 2;
  error_exit("Error is not recoverable: exiting now");
}

// dialectsh: an archive without members is zeros to its end. What has more
// after them (a disk image) is no archive to write on
static int tar_onlyzeros(void)
{
  long i, len;

  while ((len = read(TT.fd, toybuf, sizeof(toybuf)))>0)
    for (i = 0; i<len; i++) if (toybuf[i]) return 0;

  return !len;
}

// dialectsh: -r and -u write after the last member of the archive (where
// its zero blocks start); -u keeps each member's name and mtime. What cannot
// be followed to its end is not written on
static void tar_seekend(void)
{
  struct tar_hdr h;
  struct stat st;
  // (a header's time stands for its whole second, with a PAX header for its
  // start, as GNU tar has it)
  struct timespec mtime;
  long long off = 0, size;
  char *name = 0, *buf = 0, *s;
  int i, len, zeros = 0, paxed = 0, waiting = 0, was = toys.exitval;

  tar_nopax(&TT.pax);
  tar_nopax(&TT.all);
  toys.exitval = 2;
  if (fstat(TT.fd, &st)) perror_exit("stat");
  for (;;) {
    memset(&h, 0, sizeof(h));
    if ((len = readall(TT.fd, &h, 512)) < 0) perror_exit("read");
    for (i = 0; i<512 && !((char *)&h)[i]; i++);
    // (a long name, or a PAX header, of a member that is not there: the first
    // one written after it would get them)
    if (waiting && (len != 512 || i == 512))
      tar_unusable("Unexpected EOF in archive");
    if (!len || (off && len != 512)) break;
    // (a listing goes on after one block of zeros: so do we)
    if (i == 512 && len == 512 && (off || tar_onlyzeros())) {
      if (!off || zeros++) break;
      continue;
    }
    if (len != 512 || !tar_isheader(&h)) {
      if (zeros) break;
      if (!off && tar_compression((char *)&h))
        tar_unusable("Cannot update compressed archives");
      error_msg("This does not look like a tar archive");
      error_exit("there were errors (see above)");
    }
    zeros = 0;
    size = OTOI(h.size);
    // Metadata for the next member, or a member
    if (tar_acl(&h)) {
      if (size<0 || (S_ISREG(st.st_mode) && size>st.st_size))
        tar_unusable("Unexpected EOF in archive");
      skippy(size+(-size&511));
    } else if (h.type && strchr("KLgxX", h.type)) {
      if (size<0 || (S_ISREG(st.st_mode) && size>st.st_size) || size>1<<28)
        tar_unusable("Unexpected EOF in archive");
      if (h.type != 'g') waiting = 1;
      if (strchr("KL", h.type)) {
        free(buf);
        buf = xzalloc(size+1);
        tar_read(buf, size);
        if (h.type == 'L') freedup(&name, buf);
      } else {
        // (what is wrong but does not hide the end is told, and is status 2)
        TT.hdr.size = size;
        toys.exitval = 0;
        i = tar_readpax(h.type=='g' ? &TT.all : &TT.pax, h.type=='g');
        if (toys.exitval) was = 2;
        toys.exitval = 2;
        if (i) error_exit("Error is not recoverable: exiting now");
        // One name or size for all members: the new ones would get it, and with
        // --remove-files nothing else had their names
        if (TT.all.size>=0) tar_unusable("PAX size for all members");
        if (TT.all.name) tar_unusable("PAX path for all members");
        if (TT.all.link) tar_unusable("PAX linkpath for all members");
        if (h.type != 'g') paxed = 1;
      }
      skippy(-size&511);
    } else {
      if ((s = TT.pax.name ? : TT.all.name)) freedup(&name, s);
      if (!name) name = tar_fieldname(&h);
      if (TT.pax.size>=0) size = TT.pax.size;
      size = tar_stored(h.type, name, size, TT.pax.size>=0);
      if (FLAG(u)) {
        struct tar_seen *ts;
        struct timespec *newest;

        if (TT.pax.timed) mtime = TT.pax.mtime;
        else if (TT.all.timed) mtime = TT.all.mtime;
        else mtime = (struct timespec){OTOI(h.mtime), paxed ? 0 : 999999999};
        // (of several members with one name the newest counts)
        ts = tar_seen(&TT.upd, name, tar_namelen(name));
        newest = (void *)ts->arg;
        if (!newest) ts->arg = (void *)(newest = xmemdup(&mtime, sizeof(mtime)));
        else if (tar_newer(&mtime, newest)) *newest = mtime;
      }
      // The rest of a sparse member's map lies before its data, not counted
      if (h.type == 'S' && ((char *)&h)[482]) {
        char map[512];

        do tar_read(map, 512); while (map[504]);
      }
      off = lseek(TT.fd, 0, SEEK_CUR);
      if (size<0 || size>LLONG_MAX-512-off || (S_ISREG(st.st_mode)
          && size+(-size&511)>st.st_size-off))
        tar_unusable("Unexpected EOF in archive");
      if (lseek(TT.fd, size+(-size&511), SEEK_CUR)<0) perror_exit("seek");
      freedup(&name, 0);
      tar_nopax(&TT.pax);
      paxed = waiting = 0;
    }
    off = lseek(TT.fd, 0, SEEK_CUR);
  }
  free(name);
  free(buf);
  if (lseek(TT.fd, off, SEEK_SET) != off) perror_exit("seek");
  toys.exitval = was;
  TT.blocks = off/512;
}

// dialectsh: -u leaves out a file the archive holds as new or newer
static int tar_uptodate(char *name, struct timespec *mtime)
{
  struct tar_seen *ts = tar_find(&TT.upd, name, tar_namelen(name));

  return ts && !tar_newer(mtime, (void *)ts->arg);
}

static char *get_archiver()
{
  return TT.I ? : FLAG(z)?"gzip" : FLAG(j)?"bzip2" : FLAG(Z)?"zstd" : "xz";
}

// dialectsh: the (de)compressor's command line; -I PROG may carry options
// ("gzip -9"), split at blanks as GNU tar does
static char **tar_filter(char *dflag)
{
  char **argv = xzalloc(sizeof(char *)*(strlen(get_archiver())/2+3)), *s, *t;
  int n = 0;

  for (s = t = xstrdup(get_archiver()); *s; ) {
    while (*s == ' ' || *s == '\t') *s++ = 0;
    if (!*s) break;
    argv[n++] = s;
    while (*s && *s != ' ' && *s != '\t') s++;
  }
  if (!n) argv[n++] = t;
  if (dflag) argv[n++] = dflag;

  return argv;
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
  TT.ugw = 19;
  TT.datew = 16;
  // dialectsh: where -v shows names; not on a file opened later that got the
  // number of a closed standard output
  TT.names = fcntl(1, F_GETFD) < 0 ? -1 : 1;
  toys.errquote = tar_errquote;
  // dialectsh: one mode, checked here to word it as GNU tar
  ii = !!FLAG(t)+!!FLAG(x)+!!FLAG(c)+!!FLAG(r)+!!FLAG(u);
  if (!ii) tar_usage("You must specify one of the '-Acdtrux', '--delete' or "
    "'--test-label' options");
  if (ii>1) tar_usage("You may not specify more than one '-Acdtrux', "
    "'--delete' or  '--test-label' option");
  if (TT.H) {
    char *f[] = {"gnu", "oldgnu", "ustar", "posix", "pax", "v7", 0};

    for (ii = 0; f[ii] && strcmp(f[ii], TT.H); ii++);
    if (!f[ii]) tar_usage("Invalid archive format");
    if (ii == 4) TT.H = "posix";
    // dialectsh: ustar and v7 have no sparse files, GNU tar's words
    if (FLAG(S) && (FLAG(c)||FLAG(r)||FLAG(u)) && (ii == 2 || ii == 5))
      tar_usage("GNU features wanted on incompatible archive format");
  }
  // dialectsh: only a PAX record can hold a label, as GNU tar has it
  if (FLAG(selinux) && (FLAG(c)||FLAG(r)||FLAG(u))) {
    if (TT.H && *TT.H != 'p')
      tar_usage("--selinux can be used only on POSIX archives");
    TT.H = "posix";
  }
  if (FLAG(exclude_vcs)) {
    char *v[] = {"CVS", "RCS", "SCCS", ".git", ".gitignore", ".gitattributes",
      ".gitmodules", ".arch-ids", "{arch}", "=RELEASE-ID", "=meta-update",
      "=update", ".bzr", ".bzrignore", ".bzrtags", ".hg", ".hgignore",
      ".hgtags", "_darcs", 0};

    for (ii = 0; v[ii]; ii++) add_pattern(&TT.excl, v[ii], excl);
  }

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
    TT.dirnames = xzalloc(ii*sizeof(char *));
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
      if (fd < 0) tar_fatal(TT.C->arg, "open");
      TT.dirfds[++TT.ncd] = fd;
      TT.dirnames[TT.ncd] = xstrdup(TT.C->arg);
      TT.C = TT.C->next;
    } else if (option_value(*word, TT.T)) {
      // -T is always --verbatim-files-from: no quote removal or -arg handling
      read_patterns(&TT.incl, TT.T->arg, incl);
      TT.T = TT.T->next;
    } else if (*word!=archive && *word!=TT.I) pattern_option(*word, &incl, &excl);
  }

  // If include file list empty, don't create empty archive
  if (FLAG(c) || FLAG(r) || FLAG(u)) {
    // (dialectsh: GNU tar's words and status 2)
    if (!TT.incl && !FLAG(T))
      tar_usage("Cowardly refusing to create an empty archive");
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
    if (archive && strcmp(archive, "-")) {
      TT.fd = open(archive, O_CLOEXEC|((FLAG(r)||FLAG(u)) ? O_RDWR|O_CREAT
                   : TT.fd*(O_WRONLY|O_CREAT|O_TRUNC)), 0666&~toys.old_umask);
      if (TT.fd < 0) tar_fatal(archive, "open");
      // (dialectsh: not on the place of a closed standard descriptor, which a
      // compressor needs)
      if (TT.fd < 3) {
        ii = fcntl(TT.fd, F_DUPFD_CLOEXEC, 3);
        close(TT.fd);
        if ((TT.fd = ii) < 0) tar_fatal(archive, "open");
      }
    } else if (!FLAG(x) && !FLAG(t)) TT.names = 2;
  }

  // Get destination directory
  TT.cwd = xgetcwd();
  if (!TT.incl) change_dir(TT.ncd);

  // Remember archive inode so we don't overwrite it or add it to itself
  {
    struct stat st;

    // (dialectsh: an archive on a device, /dev/null, is no file to skip)
    if (!fstat(TT.fd, &st) && !S_ISCHR(st.st_mode)) {
      TT.archive_di.ino = st.st_ino;
      TT.archive_di.dev = st.st_dev;
    }
  }

  // Are we reading?
  if (FLAG(x)||FLAG(t)) {
    char *hdr = 0;

    vp_atend(tar_status);

    // autodetect compression type when not specified
    if (!(FLAG(j)||FLAG(z)||FLAG(I)||FLAG(J)||FLAG(Z))) {
      // dialectsh: the whole first block (or all there is before EOF), as a
      // pipe can hand it over in several reads
      len = readall(TT.fd, hdr = toybuf+sizeof(toybuf)-512, 512);
      if (len<0) tar_readfail();
      // dialectsh: a first block of zeroes is an archive with no member (as
      // tar -c writes when it leaves everything out), as GNU tar reads it
      for (ii = 0; len==512 && ii<512 && !hdr[ii]; ii++);
      if (ii==512) {
        if (!lseek(TT.fd, -len, SEEK_CUR)) hdr = 0;
      } else if (len!=512 || !tar_isheader((void *)hdr)) {
        long long how = tar_compression(hdr);

        if (how) toys.optflags |= how;
        else tar_noarchive(len);

        // if we can seek back we don't need to loop and copy data
        if (!lseek(TT.fd, -len, SEEK_CUR)) hdr = 0;
        // (dialectsh: one that cannot be read again from its start, a pipe,
        // would need a forked copy of tar to feed the decompressor, which a
        // threaded utility cannot make: GNU tar's message and status 2, as
        // GNU tar refuses it too)
        else {
          error_msg("Archive is compressed. Use %s option", FLAG(z) ? "-z"
            : FLAG(I) ? (*TT.I=='g' ? "-I gzip" : "-I lzop") : FLAG(j) ? "-j" : FLAG(J) ? "-J" : "--zstd");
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
      // (dialectsh: there is a built-in xzcat but no xz)
      TT.pid = xpopen_both(zcat ? (char *[]){zcat->str, 0} :
        FLAG(J) && !FLAG(I) ? (char *[]){"xzcat", 0} : tar_filter("-d"), pipefd);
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

    if (FLAG(x)) vp_atend(tar_dirsdone);
    unpack_tar(hdr);
    tar_dirsdone(0);
    if (FLAG(x) && FLAG(k) && toys.exitval) toys.exitval = 2;
    // Shut up archiver about inability to write all trailing NULs to pipe buf
    while (0<read(TT.fd, toybuf, sizeof(toybuf)));

    // dialectsh: each operand no entry matched is named, as GNU tar, with
    // status 2
    if (TT.incl) {
      struct double_list *dl = TT.incl;

      do {
        if (!((struct tar_operand *)dl)->hit) {
          // FLAG(wildcards): --wildcards or --no-wildcards was given
          if (!FLAG(wildcards) && !TT.warned_glob
              && strpbrk(dl->data, "*?[")) {
            error_msg("Pattern matching characters used in file names");
            error_msg("Use --wildcards to enable pattern matching, or "
              "--no-wildcards to suppress this warning");
            TT.warned_glob = 1;
          }
          error_msg("%s: Not found in archive", dl->data);
          toys.exitval = 2;
        }
      } while ((dl = dl->next) != TT.incl);
    }

  // are we writing? (Don't have to test flag here, one of 3 must be set)
  } else {
    struct double_list *dl = TT.incl;

    if (FLAG(r) || FLAG(u)) {
      if (FLAG(j)||FLAG(z)||FLAG(I)||FLAG(J)||FLAG(Z)) {
        toys.exitval = 2;
        error_exit("Cannot update compressed archives");
      }
      if (!archive || !strcmp(archive, "-")) {
        toys.exitval = 2;
        error_exit("Options '-Aru' are incompatible with '-f -'");
      }
      tar_seekend();
    }

    // autodetect compression type based on -f name. (Use > to avoid.)
    if (!FLAG(r) && !FLAG(u) && archive
        && !(FLAG(j)||FLAG(z)||FLAG(I)||FLAG(J)||FLAG(Z))) {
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

      // (dialectsh: xz has no built-in compressor; a missing one is told as
      // GNU tar tells it, before anything is written)
      if (!FLAG(I) && FLAG(J) && !find_in_path(getenv("PATH"), "xz")) {
        errno = ENOENT;
        perror_msg("xz: Cannot exec");
        toys.exitval = 2;
        error_exit("Error is not recoverable: exiting now");
      }
      tar_hold();
      TT.pid = xpopen_both(tar_filter(0), pipefd);
      close(TT.fd);
      TT.fd = pipefd[0];
    }
    TT.rblocks = FLAG(b) ? TT.b : FLAG(record_size) ? TT.record_size/512 : 20;
    if (FLAG(record_size) && TT.record_size%512) {
      toys.exitval = 2;
      error_exit("%ld: Invalid record size", TT.record_size);
    }
    if (dl) do {
      struct tar_operand *op = (struct tar_operand *)dl;
      int was = toys.exitval;

      change_dir(op->cd);
      toys.optflags = (toys.optflags & ~FLAG_no_recursion) | (op->flags & FLAG_no_recursion);
      TT.warn = 1;
      dirtree_flagread(dl->data,
        DIRTREE_SYMFOLLOW*FLAG(h)|DIRTREE_BREADTH*(FLAG(sort)|FLAG(s)),
        add_to_tar);
      // (dialectsh: --ignore-failed-read: what could not be read was a
      // warning only; a name the format cannot hold stays an
      // error)
      if (FLAG(ignore_failed_read) && !TT.unfit) toys.exitval = was;
    } while (TT.incl != (dl = dl->next));

    // dialectsh: two zero blocks end the archive, and it is padded with
    // zeroes to a whole record of 20 blocks, as GNU tar writes it
    TT.blocks += 2;
    tar_zeros(512LL*(2+(TT.rblocks-TT.blocks%TT.rblocks)%TT.rblocks));
    // (dialectsh: nothing is removed before the archive is known to be whole)
    tar_finish();
    tar_removeall();
  }
  if (TT.dirfds) for (ii = 0; ii <= TT.ncd; ii++) close(TT.dirfds[ii]);
  // (dialectsh: the decompressor; a missing member's status stays)
  tar_child();
  // dialectsh: GNU tar keeps status 1 for files that differ or changed
  if (toys.exitval == 1) toys.exitval = 2;
  if (toys.exitval) error_msg("there were errors (see above)");
  else if (TT.differs) toys.exitval = 1;
  // dialectsh: lost output, of -t too: the work is done, but status 2
  if (fflush(stdout) || ferror(stdout) || TT.unshown) {
    error_msg("%s: write error", TT.names == 2 || (FLAG(x) && FLAG(O))
      ? "stderr" : "stdout");
    toys.exitval = 2;
  }

  if (CFG_TOYBOX_FREE) {
    llist_traverse(TT.excl, llist_free_double);
    llist_traverse(TT.incl, llist_free_double);
    free(TT.dirfds);
    tar_forget(&TT.warned);
    tar_forget(&TT.links);
    tar_forget(&TT.ours);
    tar_forget(&TT.upd);
    free(TT.cwd);
    close(TT.fd);
  }
}
