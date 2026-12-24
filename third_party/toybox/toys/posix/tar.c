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
  struct dirlater *dirs;
  char *cwd, **xfsed;
  int fd, ouid, ggid, warn, sparselen, pid, xfpipe[2], ugw, datew;
  long long blocks;
  long rblocks;
  int warned_glob;
  struct arg_list *upd;
  struct tar_removal *rmd, **rmdend;
  char **dirnames;
  int differs, outfd, names, unshown, unfit;
  struct dev_ino archive_di;
  long long *sparse;
  time_t mtt;

  // dialectsh: the prefixes told as removed, the hardlinks seen so far, and for
  // --recursive-unlink the directories with something of this run in them
  struct tar_set {
    struct tar_seen **bucket;
    unsigned long count, size;
    unsigned long long seed;
  } warned, links, ours;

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
  // (dialectsh: with the sign in the next bit)
  if (128&*str) {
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

// dialectsh: a file tar cannot go on without, as GNU tar tells it
static void tar_fatal(char *name, char *what)
{
  perror_msg("%s: Cannot %s", name, what);
  toys.exitval = 2;
  error_exit("Error is not recoverable: exiting now");
}

// dialectsh: walk diagnostics as GNU tar words them
static char *tar_errquote(char *s, int opening)
{
  return xmprintf("%s: %sCannot %s", s,
    FLAG(ignore_failed_read) ? "Warning: " : "", opening ? "open" : "stat");
}

// dialectsh: the entry of KEY in the set, made if it is not there (arg is 0
// then). A hash table: an archive can give every member another prefix. The
// seed and the shift keep an archive from choosing keys of one bucket.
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
  for (hash = set->seed, i = 0; i<len; i++) {
    hash = (hash^((unsigned char *)key)[i])*0x9E3779B97F4A7C15ULL;
    hash ^= hash>>32;
  }
  if (set->size)
    for (ts = old[hash&(set->size-1)]; ts; ts = ts->next)
      if (ts->hash==hash && ts->len==len && !memcmp(ts->key, key, len))
        return ts;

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

static void wsettime(char *s, struct timespec stamp)
{
  struct timespec times[2] = {stamp, stamp};

  if (utimensat(AT_FDCWD, s, times, AT_SYMLINK_NOFOLLOW))
    perror_msg("settime %lld %s", (long long)stamp.tv_sec, s);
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
  dirlater_set(&TT.dirs);
}

// May a member be written at this name?
static int tar_badname(char *name, int isdir)
{
  char *s, *ss;

  // Barf if name not in TT.cwd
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
      if (FLAG(k) || FLAG(skip_old_files)) {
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
  free(s);

  // name was under TT.cwd
  return 0;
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

// dialectsh: --recursive-unlink: the directories that members of this run went
// into, with those above them: the entry of one, which has an arg when it is ours
static struct tar_seen *tar_isours(struct stat *st)
{
  unsigned long long di[2] = {st->st_dev, st->st_ino};

  return tar_seen(&TT.ours, di, sizeof(di));
}

// The directory the member NAME is, or the one it is in, and all above it by
// "..": the name may lead through links, "l/f" into "d/n". Above one marked
// already all are.
static void tar_markours(char *name)
{
  char *dir = xmprintf("%s/.", name), *s;
  struct tar_seen *ts;
  struct stat st;

  // (a link's own directory, not the one it leads to)
  if (S_ISLNK(TT.hdr.mode) || stat(dir, &st)) {
    for (s = name+strlen(name); s>name && s[-1] == '/';) s--;
    while (s>name && s[-1] != '/') s--;
    sprintf(dir, "%.*s.", (int)(s-name), name);
  }
  while (!stat(dir, &st) && !(ts = tar_isours(&st))->arg) {
    ts->arg = xstrdup("");
    s = dir;
    dir = xmprintf("%s/..", s);
    free(s);
  }
  free(dir);
}

static int tar_unlinknode(struct dirtree *try)
{
  int fd = dirtree_parentfd(try), dir = S_ISDIR(try->st.st_mode);
  char *s;

  if (!dirtree_notdotdot(try)) return 0;
  // (one of ours below another that is not: mounted there, and written to by
  // the other way)
  if (dir && tar_isours(&try->st)->arg) return 0;
  if (dir && !(try->again&DIRTREE_COMEAGAIN)) return DIRTREE_COMEAGAIN;
  if (vp_askreplaceat(fd, try->name)
      || unlinkat(fd, try->name, AT_REMOVEDIR*dir)) {
    s = dirtree_path(try, 0);
    perror_msg("%s: Cannot unlink", s);
    free(s);
  }

  return 0;
}

// dialectsh: --recursive-unlink: a directory that is in the way of a member goes
// with all that is in it, but not the one we are in, as GNU tar, nor one that
// this run already wrote into (there GNU tar deletes what it just extracted)
static void tar_unlinktree(char *name)
{
  struct stat st, here;
  char *last = getbasename(name);

  if (lstat(name, &st) || !S_ISDIR(st.st_mode)) return;
  if (isdotdot(last) || (!stat(".", &here) && same_file(&st, &here))) {
    errno = EINVAL;
    perror_msg("%s: Cannot unlink", name);
  } else if (!tar_isours(&st)->arg) dirtree_read(name, tar_unlinknode);
}

static void extract_to_disk(char *name)
{
  int ala = TT.hdr.mode;

  if (tar_badname(name, S_ISDIR(ala))) {
    if (S_ISREG(ala) && !TT.hdr.link_target) skippy(TT.hdr.size);

    return;
  }

  // dialectsh: -k and --skip-old-files keep a file that is there, as GNU
  // tar: -k tells it (a hard link quietly), --skip-old-files never does
  {
    struct stat st;

    // dialectsh: --keep-newer-files keeps a file at least as new as the member
    if (FLAG(keep_newer_files) && !S_ISDIR(ala) && !lstat(name, &st)
        && st.st_mtime >= TT.hdr.mtime) {
      // (a warning, not an error, as GNU tar)
      fprintf(stderr, "%s: Current '%s' is newer or same age\n",
        toys.which->name, name);
      if (S_ISREG(ala) && !TT.hdr.link_target) skippy(TT.hdr.size);

      return;
    }
    if ((FLAG(k) || FLAG(skip_old_files)) && !S_ISDIR(ala) && !lstat(name, &st)) {
      if (FLAG(skip_old_files) || (S_ISREG(ala) && TT.hdr.link_target));
      else if (S_ISLNK(ala))
        error_msg("%s: Cannot create symlink to '%s': File exists", name,
          TT.hdr.link_target);
      else error_msg("%s: Cannot open: File exists", name);
      if (S_ISREG(ala) && !TT.hdr.link_target) skippy(TT.hdr.size);

      return;
    }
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
  if (strrchr(name, '/') && mkpath(name)) {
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
    // (and about the new file, made with O_EXCL, before the old one goes)
    if (S_ISREG(ala) && !TT.hdr.link_target && !FLAG(overwrite)
        ? vp_askrenewat(AT_FDCWD, name, 1) : vp_askreplace(name)) {
      perror_msg("%s", name);
      return skippy(TT.hdr.size);
    }
  // dialectsh: a new directory or link is not opened, so it is asked about
  // here (a new file is where it is opened)
  } else if (!S_ISREG(ala) && lstat(name, &st) && vp_askreplace(name)) {
    perror_msg("%s", name);
    return;
  }
  // dialectsh: a policy that keeps a directory already there from being
  // written (the "./" of an archive unpacked into a tree whose files only it
  // allows) keeps its mode, owner and times; what is in it is still unpacked
  if (S_ISDIR(ala) && !stat(name, &st) && S_ISDIR(st.st_mode)
      && vp_askreplace(name)) return;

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

  if (FLAG(recursive_unlink)) tar_unlinktree(name);

  // remove old file, if exists
  if (!FLAG(k) && !S_ISDIR(ala) && rmdir(name) && errno!=ENOENT && unlink(name))
  {
    perror_msg("can't remove: %s", name);
    return skippy(TT.hdr.size);
  }

  if (S_ISREG(ala)) {
    // hardlink?
    if (TT.hdr.link_target) {
      if (link(TT.hdr.link_target, name))
        perror_msg("%s: Cannot hard link to '%s'", name, TT.hdr.link_target);
      // (dialectsh: what it links to has its owner, mode and time already, or
      // it is a symbolic link, and they would be set where that leads)
      return;
    // write contents
    } else {
      int fd = WARN_ONLY|O_WRONLY|O_CREAT|(FLAG(overwrite) ? O_TRUNC : O_EXCL);

      if ((fd = xcreate(name, fd, 0700)) == -1) return skippy(TT.hdr.size);
      sendfile_sparse(fd);
      // (dialectsh: some file systems tell a failed write only here)
      if (close(fd)) perror_msg("%s: Cannot close", name);
    }
  } else if (S_ISDIR(ala)) {
    if ((mkdir(name, 0700) == -1) && errno != EEXIST)
      return perror_msg("%s: can't create", name);
  } else if (S_ISLNK(ala)) {
    if (symlink(TT.hdr.link_target, name))
      return perror_msg("can't link '%s' -> '%s'", name, TT.hdr.link_target);
  } else if (mknod(name, ala&~toys.old_umask, TT.hdr.device))
    return perror_msg("can't create '%s'", name);

  // dialectsh: --selinux gives the new file its label, after it is made: the
  // label for new files is the thread's, and would stay for others. One that
  // cannot be set is a warning, as in GNU tar. A hard link has its file's. A
  // directory gets it at the end: files without one take after the directory
  if (FLAG(selinux) && TT.hdr.label && !S_ISDIR(ala)
      && !(S_ISREG(ala) && TT.hdr.link_target)
      && xattr_lset(name, "security.selinux", TT.hdr.label,
        strlen(TT.hdr.label)+1, 0))
    fprintf(stderr, "%s: Cannot set SELinux context for file '%s': %s\n",
      toys.which->name, name, strerror(errno));

  // Set ownership (dialectsh: also for --same-owner when not root, which
  // GNU tar tries and reports; the names and --owner/--group are used)
  if (!FLAG(o) && (!geteuid() || FLAG(same_owner))) {
    int u, g;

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
    if (lchown(name, u, g))
      perror_msg("%.*s: Cannot change ownership to uid %d, gid %d",
        (int)strlen(name)-(S_ISDIR(ala) && strlen(name)>1
        && name[strlen(name)-1]=='/'), name, u, g);
  }

  int mode = FLAG(p) ? ala&07777 : ala&0777&~toys.old_umask;
  struct timespec mtime = {TT.hdr.mtime, TT.hdr.mtime_nsec};

  // Writing files into a directory takes a mode that allows it, and changes its
  // time, so both are set when the contents are written.
  if (S_ISDIR(ala)) {
    if (!dirlater_add(&TT.dirs, TT.dirfds ? TT.dirfds[TT.current] : AT_FDCWD,
        name, mode, FLAG(m) ? 0 : &mtime) && FLAG(selinux) && TT.hdr.label)
      TT.dirs->label = xstrdup(TT.hdr.label);
  } else {
    if (!S_ISLNK(ala)) chmod_nofollow(name, mode);
    if (!FLAG(m)) wsettime(name, mtime);
  }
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

static void unpack_tar(char *first)
{
  struct tar_operand *operand;
  struct tar_hdr tar;
  int i, and = 0, have_mtime = 0, sparse_v0 = 0;
  struct timespec pax_mtime;
  long long pax_size = -1, stored;
  unsigned maj, min;
  int sized;
  char *s, *name, *vname;

  for (;;) {
    if (first) {
      memcpy(&tar, first, i = 512);
      first = 0;
    } else {
      // align to next block and read it
      if (TT.hdr.size%512) skippy(512-TT.hdr.size%512);
      i = readall(TT.fd, &tar, 512);
    }

    // dialectsh: a header cut short by the end of the input ends the archive
    // quietly, as GNU tar
    if (i && i!=512) return;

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
    if (TT.hdr.size<0) error_exit("bad header");
    // (dialectsh: Solaris' old name for a PAX header)
    if (tar.type=='X') tar.type = 'x';

    // If this header isn't writing something to the filesystem (dialectsh: the
    // type says so in a header without magic too, where a letter that is not
    // known is a regular file)
    if (tar.type && (*tar.magic ? (tar.type<'0' || tar.type>'7')
        && tar.type!='S' : !!strchr("DKLMVgx", tar.type)))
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
        int named = 0;

        // (dialectsh: of two PAX headers for a member the last tells the label)
        freedup(&TT.hdr.label, 0);
        alloread(&buf, TT.hdr.size);
        for (p = buf; (p-buf)<TT.hdr.size; p += len) {
          i = TT.hdr.size-(p-buf);
          if (!*p) break; // dialectsh: zeros after the last record are padding
          if (1!=sscanf(p, "%u %n", &len, &n) || len<n+4 || len>i || n>i) {
            error_msg("bad header");
            break;
          }
          p[len-1] = 0;
          pp = p+n;
          // Ignore "RHT." prefix, if any.
          strstart(&pp, "RHT.");
          if (strstart(&pp, "security.selinux=")) freedup(&TT.hdr.label, pp);
          else if (strstart(&pp, "mtime=")) {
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
          // (dialectsh: a sparse member's path is a placeholder)
          } else if (strstart(&pp, "path=")) {
            if (!named) freedup(&TT.hdr.name, pp);
          }
          // (dialectsh: the link's target too, over the ustar field's)
          else if (strstart(&pp, "linkpath="))
            freedup(&TT.hdr.link_target, pp);
          else if (strstart(&pp, "GNU.sparse.name=")) {
            if (*pp) {
              freedup(&TT.hdr.name, pp);
              named = 1;
            }
          } else if (strstart(&pp, "GNU.sparse.realsize="))
            TT.hdr.oldsparse = atoll(pp);
          // PAX 0.x stores extents in attributes, 1.0 in the member data.
          else if (strstart(&pp, "GNU.sparse.") && sparse0_field(pp, !sparse_v0))
            sparse_v0 |= TT.hdr.size>1<<20 ? 2 : 1;
        }
        free(buf);
      }

      continue;
    }
    if ((sized = pax_size >= 0)) {
      TT.hdr.size = pax_size;
      pax_size = -1;
    }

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
    // (dialectsh: v7 has no magic, but its links are links)
    if (tar.type<'0' || tar.type>'7') TT.hdr.mode |= 0x8000;
    else TT.hdr.mode |= (char []){8,8,10,2,6,4,1,8}[tar.type-'0']<<12;
    TT.hdr.uid = OTOI(tar.uid);
    TT.hdr.gid = OTOI(tar.gid);
    TT.hdr.mtime = have_mtime ? pax_mtime.tv_sec : OTOI(tar.mtime);
    TT.hdr.mtime_nsec = have_mtime ? pax_mtime.tv_nsec : 0;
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
    if (S_ISREG(TT.hdr.mode) && (s = strend(TT.hdr.name, "/"))) {
      *s = 0;
      TT.hdr.mode = (TT.hdr.mode & ~S_IFMT) | S_IFDIR;
    }

    // Non-regular files have no contents (dialectsh: what is stored for one
    // all the same is passed over).
    if (TT.hdr.link_target || !S_ISREG(TT.hdr.mode)) {
      skippy(stored+(-stored&511));
      stored = TT.hdr.ssize = 0;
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
      } else {
        extract_to_disk(name);
        if (FLAG(recursive_unlink)) tar_markours(name);
      }
    }

done:
    have_mtime = sparse_v0 = 0;
    free(TT.hdr.name);
    free(TT.hdr.link_target);
    free(TT.hdr.uname);
    free(TT.hdr.gname);
    free(TT.hdr.label);
    TT.hdr.name = TT.hdr.link_target = TT.hdr.label = 0;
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

// dialectsh: read what must be there of an archive that is to be written on
static void tar_need(void *buf, long len)
{
  if (readall(TT.fd, buf, len) != len) tar_unusable("Unexpected EOF in archive");
}

// dialectsh: the records of a PAX header that say where the next member ends
// and, for -u, what it is
static void tar_seekpax(char *buf, long left, char **name, long long *size,
  struct timespec *mtime)
{
  int named = 0;
  char *p, *end;
  long len;

  // (zeros after the last record are padding)
  for (; left>0 && *buf; left -= len, buf += len) {
    len = strtol(buf, &p, 10);
    if (*p != ' ' || len<=p-buf || len>left) tar_unusable("bad header");
    buf[len-1] = 0;
    p++;
    strstart(&p, "RHT.");
    if (strstart(&p, "size=")) {
      errno = 0;
      *size = strtoll(p, &end, 10);
      if (errno || end==p || *end || *size<0) tar_unusable("bad PAX size");
    } else if (strstart(&p, "mtime=")) {
      long scale = 100000000;

      mtime->tv_sec = strtoll(p, &end, 10);
      mtime->tv_nsec = 0;
      if (*end=='.') for (; isdigit(*++end); scale /= 10)
        mtime->tv_nsec += (*end-'0')*scale;
      if (*p=='-' && mtime->tv_nsec) {
        mtime->tv_sec--;
        mtime->tv_nsec = 1000000000-mtime->tv_nsec;
      }
    } else if (strstart(&p, "GNU.sparse.name=")) {
      named = 1;
      freedup(name, p);
    } else if (strstart(&p, "path=") && !named) freedup(name, p);
  }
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
  struct timespec none = {0, 999999999}, mtime = none;
  long long off = 0, size, pax_size = -1, all_size = -1;
  char *name = 0, *buf = 0;
  int i, len, zeros = 0, paxed = 0, waiting = 0, was = toys.exitval;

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
    if (len != 512 || !is_tar_header(&h)) {
      if (zeros) break;
      if (!off && tar_compression((char *)&h))
        tar_unusable("Cannot update compressed archives");
      error_msg("This does not look like a tar archive");
      error_exit("there were errors (see above)");
    }
    zeros = 0;
    size = OTOI(h.size);
    // Metadata for the next member, or a member
    if (h.type && strchr("KLgxX", h.type)) {
      if (size<0 || (S_ISREG(st.st_mode) && size>st.st_size) || size>1<<28)
        tar_unusable("Unexpected EOF in archive");
      if (h.type != 'g') waiting = 1;
      free(buf);
      buf = xzalloc(size+512);
      tar_need(buf, (size+511)/512*512);
      buf[size] = 0;
      if (h.type == 'L') freedup(&name, buf);
      else if (h.type == 'x' || h.type == 'X') {
        paxed = 1;
        tar_seekpax(buf, size, &name, &pax_size, &mtime);
      } else if (h.type == 'g') {
        struct timespec when;
        char *path = 0;

        // One size for all members: they are not read like that
        tar_seekpax(buf, size, &path, &all_size, &when);
        free(path);
        if (all_size>=0) tar_unusable("PAX size for all members");
      }
    } else {
      if (!name) name = tar_fieldname(&h);
      if (pax_size>=0) size = pax_size;
      size = tar_stored(h.type, name, size, pax_size>=0);
      if (FLAG(u)) {
        struct arg_list *al = xzalloc(sizeof(*al));

        if (!mtime.tv_sec && mtime.tv_nsec == none.tv_nsec) {
          mtime.tv_sec = OTOI(h.mtime);
          if (paxed) mtime.tv_nsec = 0;
        }
        al->arg = xmprintf("%lld %ld %s", (long long)mtime.tv_sec,
          mtime.tv_nsec, name);
        al->next = TT.upd;
        TT.upd = al;
      }
      // The rest of a sparse member's map lies before its data, not counted
      if (h.type == 'S' && ((char *)&h)[482]) {
        char map[512];

        do tar_need(map, 512); while (map[504]);
      }
      off = lseek(TT.fd, 0, SEEK_CUR);
      if (size<0 || size>LLONG_MAX-512-off || (S_ISREG(st.st_mode)
          && size+(-size&511)>st.st_size-off))
        tar_unusable("Unexpected EOF in archive");
      if (lseek(TT.fd, size+(-size&511), SEEK_CUR)<0) perror_exit("seek");
      freedup(&name, 0);
      pax_size = -1;
      mtime = none;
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
  struct arg_list *al;
  char *s, *n = xstrdup(name);
  int len = strlen(n);

  while (len>1 && n[len-1] == '/') n[--len] = 0;
  for (al = TT.upd; al; al = al->next) {
    long long t = strtoll(al->arg, &s, 10);
    long ns = strtol(s, &s, 10);
    int l = strlen(++s);

    while (l>1 && s[l-1] == '/') l--;
    if (l == len && !strncmp(s, n, l) && (t > mtime->tv_sec
        || (t == mtime->tv_sec && ns >= mtime->tv_nsec))) break;
  }
  free(n);

  return !!al;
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
        long long how = tar_compression(hdr);

        if (how) toys.optflags |= how;
        else {
          // (dialectsh: GNU tar's messages and status 2)
          error_msg("This does not look like a tar archive");
          if (len>0) error_msg("Skipping to next header");
          toys.exitval = 2;
          error_exit("there were errors (see above)");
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
        tar_filter("-d"), pipefd);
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

    if (FLAG(x)) sigatexit(tar_dirsdone);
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
    free(TT.cwd);
    close(TT.fd);
  }
}
