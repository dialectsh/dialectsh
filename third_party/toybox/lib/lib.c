/* lib.c - various reusable stuff.
 *
 * Copyright 2006 Rob Landley <rob@landley.net>
 */

#define SYSLOG_NAMES
#include "toys.h"

void verror_msg(char *msg, int err, va_list va)
{
  char *s = ": %s";

  // dialectsh: a signal that ends the utility interrupted the call: it ends here, and has nothing to complain about
  if (err == EINTR) vp_poll();

  // Exit silently in a pipeline
  if (err != EPIPE) {
    fprintf(stderr, "%s: ", toys.which->name);
    if (msg) vfprintf(stderr, msg, va);
    else s+=2;
    if (err>0) fprintf(stderr, s, strerror(err));
    // dialectsh: a usage error points to --help as GNU's programs do
    if (err<0)
      fprintf(stderr, "\nTry '%s --help' for more information.", toys.which->name);
    if (msg || err) putc('\n', stderr);
  }
  if (!toys.exitval) toys.exitval = (toys.which->flags>>24) ? : 1;
}

// These functions don't collapse together because of the va_stuff.

void error_msg(char *msg, ...)
{
  va_list va;

  va_start(va, msg);
  verror_msg(msg, 0, va);
  va_end(va);
}

void perror_msg(char *msg, ...)
{
  va_list va;

  va_start(va, msg);
  verror_msg(msg, errno, va);
  va_end(va);
}

// Die with an error message.
void error_exit(char *msg, ...)
{
  va_list va;

  va_start(va, msg);
  verror_msg(msg, 0, va);
  va_end(va);

  xexit();
}

// Die with an error message and strerror(errno)
void perror_exit(char *msg, ...)
{
  va_list va;

  va_start(va, msg);
  verror_msg(msg, errno, va);
  va_end(va);

  xexit();
}

// Exit with an error message after showing help text.
void help_exit(char *msg, ...)
{
  va_list va;

  if (!msg) show_help(1);
  else {
    va_start(va, msg);
    verror_msg(msg, -1, va);
    va_end(va);
  }

  xexit();
}

// If you want to explicitly disable the printf() behavior (because you're
// printing user-supplied data, or because android's static checker produces
// false positives for 'char *s = x ? "blah1" : "blah2"; printf(s);' and it's
// -Werror there for policy reasons).
void error_msg_raw(char *msg)
{
  error_msg("%s", msg);
}

void perror_msg_raw(char *msg)
{
  perror_msg("%s", msg);
}

void error_exit_raw(char *msg)
{
  error_exit("%s", msg);
}

void perror_exit_raw(char *msg)
{
  perror_exit("%s", msg);
}

// Keep reading until full or EOF. Note: assumes sigaction(SA_RESTART),
// otherwise SIGSTOP/SIGCONT can return 0 from read/write without EOF.
ssize_t readall(int fd, void *buf, size_t len)
{
  size_t count = 0;

  while (count<len) {
    int i = read(fd, (char *)buf+count, len-count);
    if (!i) break;
    if (i<0) return i;
    count += i;
  }

  return count;
}

// Keep writing until done or EOF
ssize_t writeall(int fd, void *buf, size_t len)
{
  size_t count = 0;

  while (count<len) {
    int i = write(fd, count+(char *)buf, len-count);
    if (i<1) return i;
    count += i;
  }

  return count;
}

// skip this many bytes of input. Return 0 for success, >0 means this much
// left after input skipped.
off_t lskip(int fd, off_t offset)
{
  off_t cur = lseek(fd, 0, SEEK_CUR);

  if (cur != -1) {
    off_t end = lseek(fd, 0, SEEK_END) - cur;

    if (end > 0 && end < offset) return offset - end;
    end = offset+cur;
    if (end == lseek(fd, end, SEEK_SET)) return 0;
    perror_exit("lseek");
  }

  while (offset>0) {
    int try = offset>sizeof(libbuf) ? sizeof(libbuf) : offset, or;

    or = readall(fd, libbuf, try);
    if (or < 0) perror_exit("lskip to %lld", (long long)offset);
    else offset -= or;
    if (or < try) break;
  }

  return offset;
}

// flags:
// MKPATHAT_MKLAST  make last dir (with mode lastmode, else skips last part)
// MKPATHAT_MAKE    make leading dirs (it's ok if they already exist)
// MKPATHAT_VERBOSE Print what got created to stderr
// returns 0 = path ok, 1 = error
int mkpathat(int atfd, char *dir, mode_t lastmode, int flags)
{
  struct stat buf;
  char *s;

  // mkdir -p one/two/three is not an error if the path already exists,
  // but is if "three" is a file. The others we dereference and catch
  // not-a-directory along the way, but the last one we must explicitly
  // test for. Might as well do it up front.

  if (!fstatat(atfd, dir, &buf, 0)) {
    // Note that mkdir should return EEXIST for already existed directory/file.
    if (!(flags&MKPATHAT_MAKE) || ((flags&MKPATHAT_MKLAST) && !S_ISDIR(buf.st_mode))) {
      errno = EEXIST;
      return 1;
    } else return 0;
  }

  for (s = dir; ;s++) {
    char save = 0;
    mode_t mode = (0777&~toys.old_umask)|0300;

    // find next '/', but don't try to mkdir "" at start of absolute path
    if (*s == '/' && (flags&MKPATHAT_MAKE) && s != dir && s[strspn(s, "/")]) {
      // dialectsh: "." is there when what it is in is: not looked at, or a name
      // with many would take time in the square of their number
      if (s[-1]=='/' || (s[-1]=='.' && (s-dir==1 || s[-2]=='/'))) continue;
      save = *s;
      *s = 0;
    } else if (*s) continue;

    // Use the mode from the -m option only for the last directory.
    if (!save) {
      if (flags&MKPATHAT_MKLAST) mode = lastmode;
      else break;
    }

    // dialectsh: the directories cp, install, tar, cpio and patch make are asked
    // about when a policy is set (core/vp_open.c); mkdir itself is one command,
    // which the policy is asked about by name
    if (strcmp(toys.which->name, "mkdir") && fstatat(atfd, dir, &buf, 0)
        && vp_askreplaceat(atfd, dir)) return 1;
    if (mkdirat(atfd, dir, mode)) {
      if (!(flags&MKPATHAT_MAKE) || errno != EEXIST) return 1;
      // dialectsh: a component in the way that is no directory is the error,
      // named as far as it goes (the path is left cut there), as coreutils;
      // so is a link that leads nowhere, also as the last one
      if (fstatat(atfd, dir, &buf, 0)) {
        errno = EEXIST;
        return 1;
      } else if (!S_ISDIR(buf.st_mode)) {
        errno = save ? ENOTDIR : EEXIST;
        return 1;
      }
    } else {
      // mkdir(2) may clear set-id bits; only the new final directory gets -m.
      if (!save && (flags&MKPATHAT_MODE)) {
        if (fstatat(atfd, dir, &buf, 0)) return 1;
        if (fchmodat(atfd, dir, mode|(buf.st_mode&02000), 0)) return 1;
      }
      if (flags&MKPATHAT_VERBOSE)
        printf("%s: created directory '%s'\n", toys.which->name, dir);
    }

    if (!(*s = save)) break;
  }

  return 0;
}

// The common case
int mkpath(char *dir)
{
  return mkpathat(AT_FDCWD, dir, 0, MKPATHAT_MAKE);
}

// dialectsh: is the directory fd holds the current one, or below it?
int held_inside(int fd)
{
  struct stat here, st, up;
  int at = fd, next, rc = 0;

  if (fd==AT_FDCWD) return 1;
  if (stat(".", &here) || fstat(fd, &st)) return 0;
  while (!(rc = same_file(&st, &here))) {
    if ((next = openat(at, "..", O_PATH|O_DIRECTORY|O_CLOEXEC))<0) break;
    if (at != fd) close(at);
    at = next;
    // (the root is its own parent)
    if (fstat(at, &up) || same_file(&up, &st)) break;
    st = up;
  }
  if (at != fd) close(at);

  return rc;
}

// dialectsh: hold the directory that an archive's member NAME goes into, for
// calls with (it, *last): nobody can put a link in the way between the look at
// the path and its use any more, and *last has no slash after it, with which a
// link would be followed. Links on the way may lead anywhere as long as the end
// is the current directory or below it. Every component is opened once, and "."
// not at all, so the time is linear in the name's length. MAKE: make what is
// missing, as mkpath(). AT_FDCWD: the current directory itself; -1 with errno,
// EXDEV for a directory outside. *last is "." for a name that is a directory by
// its form (d/., x/..), which is held itself then; free it.
int hold_parent(char *name, char **last, int make)
{
  char part[NAME_MAX+1], *text = 0, *s = name, *mine = name, *rest, *path;
  int at = AT_FDCWD, loose = *name=='/', links = 0, len, dotdot, fd;
  struct stat st, here;

  *last = 0;
  if (loose && (at = open("/", O_PATH|O_DIRECTORY|O_CLOEXEC))<0) return -1;
  for (;;) {
    s += strspn(s, "/");
    if (!(len = strcspn(s, "/"))) {
      *last = xstrdup(".");
      break;
    }
    rest = s+len;
    rest += strspn(rest, "/");
    if (len==1 && *s=='.') {
      s = rest;
      continue;
    }
    dotdot = len==2 && !strncmp(s, "..", 2);
    if (!*rest && !dotdot) {
      *last = xstrndup(s, len);
      break;
    }
    if (len>NAME_MAX) {
      errno = ENAMETOOLONG;
      goto error;
    }
    memcpy(part, s, len);
    part[len] = 0;
    fd = openat(at, part, O_PATH|O_NOFOLLOW|O_CLOEXEC);
    // (not what a link names and is not there)
    if (fd<0 && errno==ENOENT && make && s>=mine) {
      int refused;

      if (loose && !held_inside(at)) goto outside;
      // (a policy is asked about the name as it is written)
      path = xstrndup(name, strlen(name)-strlen(s)+len);
      refused = vp_askreplace(path);
      free(path);
      if (refused || (mkdirat(at, part, (0777&~toys.old_umask)|0300)
          && errno != EEXIST)) goto error;
      fd = openat(at, part, O_PATH|O_NOFOLLOW|O_CLOEXEC);
    }
    if (fd<0) goto error;
    if (fstat(fd, &st)) {
      close(fd);
      goto error;
    }
    if (S_ISLNK(st.st_mode)) {
      char link[PATH_MAX], *new;
      int n = readlinkat(at, part, link, sizeof(link)-1);

      close(fd);
      if (n<1 || ++links>40) {
        if (n>0) errno = ELOOP;
        else if (!n) errno = ENOENT;
        goto error;
      }
      link[n] = 0;
      if (*link=='/') {
        if ((fd = open("/", O_PATH|O_DIRECTORY|O_CLOEXEC))<0) goto error;
        if (at>=0) close(at);
        at = fd;
      }
      // The link's text, then what is left; where our own name goes on in it
      new = xmprintf("%s/%s", link, rest);
      mine = new+n+1+(mine>rest ? mine-rest : 0);
      free(text);
      s = text = new;
      loose = 1;
      continue;
    }
    if (!S_ISDIR(st.st_mode)) {
      close(fd);
      errno = ENOTDIR;
      goto error;
    }
    if (dotdot) loose = 1;
    if (at>=0) close(at);
    at = fd;
    s = rest;
  }

  if (loose && !held_inside(at)) {
    // (the name of the current directory itself, from outside)
    if (stat(".", &here) || fstatat(at, *last, &st, AT_SYMLINK_NOFOLLOW)
        || !same_file(&st, &here)) goto outside;
    close(at);
    at = AT_FDCWD;
    strcpy(*last, ".");
  }
  free(text);

  return at;

outside:
  errno = EXDEV;
error:
  len = errno;
  if (at>=0) close(at);
  free(text);
  free(*last);
  *last = 0;
  errno = len;

  return -1;
}

// dialectsh: change the mode of what an O_PATH descriptor holds (fchmod()
// refuses one), which is no link and was opened as name in dirfd: that is used
// where there is no /proc. Nonzero with errno: not done
static int chmod_held(int fd, int dirfd, char *name, mode_t mode)
{
  char self[64];

  sprintf(self, "/proc/thread-self/fd/%d", fd);
  if (!chmod(self, mode)) return 0;

  return errno==ENOENT ? fchmodat(dirfd, name, mode, 0) : -1;
}

// dialectsh: the same for the times
static int utime_held(int fd, int dirfd, char *name, struct timespec *when)
{
  struct timespec times[2] = {*when, *when};
  char self[64];

  sprintf(self, "/proc/thread-self/fd/%d", fd);
  if (!utimensat(AT_FDCWD, self, times, 0)) return 0;

  return errno==ENOENT ? utimensat(dirfd, name, times, AT_SYMLINK_NOFOLLOW)
    : -1;
}

// dialectsh: change the mode of what name in at is, never of what a link there
// leads to. Nonzero with errno: not done
int chmod_nofollow(int at, char *name, mode_t mode)
{
  int fd = openat(at, name, O_PATH|O_NOFOLLOW|O_CLOEXEC), rc = -1, e;
  struct stat st;

  if (fd<0) return -1;
  if (!fstat(fd, &st)) {
    if (S_ISLNK(st.st_mode)) errno = ELOOP;
    else rc = chmod_held(fd, at, name, mode);
  }
  e = errno;
  close(fd);
  errno = e;

  return rc;
}

// How many names lead to name, "." not counted
static int dirlater_depth(char *name)
{
  int depth = 0, len;

  for (; *name; name += len) {
    name += strspn(name, "/");
    len = strcspn(name, "/");
    if (len && (len>1 || *name != '.')) depth++;
  }

  return depth;
}

// dialectsh: the directory name (in dirfd) was made or found for an archive's
// member. What goes into it can come at any time, so its owner may write to it
// until dirlater_set() gives it its mode and time (0: none). Nonzero with errno
// when there is no directory, but a link to one, say: that is left alone.
// (at, last) is the same directory, held.
int dirlater_add(struct dirlater **list, int dirfd, char *name, int at,
  char *last, mode_t mode, struct timespec *mtime)
{
  struct dirlater *dl;
  struct stat st;
  int len, fd;
  char *to;

  // (without "." components, which could make it longer than a path may be, and
  // without the slashes at the end, with which a link is followed)
  dl = xzalloc(sizeof(*dl)+strlen(name)+2);
  to = dl->name;
  if (*name=='/') *to++ = '/';
  for (; *name; name += len) {
    name += strspn(name, "/");
    len = strcspn(name, "/");
    if (!len || (len==1 && *name=='.')) continue;
    if (to>dl->name && to[-1] != '/') *to++ = '/';
    memcpy(to, name, len);
    to += len;
  }
  if (to==dl->name) *to = '.';
  fd = openat(at, last, O_PATH|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
  if (fd<0 || fstat(fd, &st)) {
    if (fd>=0) close(fd);
    free(dl);
    return -1;
  }
  // The final mode at once when it lets the owner in. Else only what is missing
  // for that is lent, so a run that is interrupted opens it to nobody else.
  // (One that is not ours stays as it is: dirlater_set() tells it.)
  if ((st.st_mode&07777) != (mode|0700))
    chmod_held(fd, at, last, mode|0700);
  close(fd);
  dl->id.dev = st.st_dev;
  dl->id.ino = st.st_ino;
  dl->dirfd = dirfd;
  dl->depth = dirlater_depth(dl->name);
  dl->order = *list ? (*list)->order+1 : 0;
  dl->mode = mode;
  if ((dl->timed = !!mtime)) dl->mtime = *mtime;
  dl->next = *list;
  *list = dl;

  return 0;
}

// Directories below others first, as the ones above can become closed to us,
// and the entries for one directory together, the last of them last: it counts.
static int dirlater_cmp(const void *a, const void *b)
{
  struct dirlater *aa = *(struct dirlater **)a, *bb = *(struct dirlater **)b;

  if (aa->depth != bb->depth) return bb->depth-aa->depth;
  if (aa->id.dev != bb->id.dev) return aa->id.dev<bb->id.dev ? -1 : 1;
  if (aa->id.ino != bb->id.ino) return aa->id.ino<bb->id.ino ? -1 : 1;
  return (aa->order>bb->order)-(aa->order<bb->order);
}

// The label, while the owner may still open the directory
static void dirlater_label(struct dirlater *dl)
{
  int fd = openat(dl->dirfd, dl->name,
    O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC);
  struct stat st;

  if (fd<0 || fstat(fd, &st) || !same_dev_ino(&st, &dl->id)
      || xattr_fset(fd, "security.selinux", dl->label, strlen(dl->label)+1, 0))
    fprintf(stderr, "%s: Cannot set SELinux context for file '%s': %s\n",
      toys.which->name, dl->name, strerror(errno));
  if (fd>=0) close(fd);
}

// Set modes and times. A directory is known by its device and inode: when
// something else has taken its place since, or a link the place of one above
// it, that is left alone.
void dirlater_set(struct dirlater **list)
{
  struct dirlater *dl, **all;
  long count = 0, i;
  struct stat st;
  int fd;

  if (!*list) return;
  for (dl = *list; dl; dl = dl->next) count++;
  // (this can run as the last of a utility that a signal ended: no way out)
  if (!(all = malloc(count*sizeof(*all)))) {
    perror_msg("Cannot set modes and times");
    return;
  }
  for (i = 0, dl = *list; dl; dl = dl->next) all[i++] = dl;
  *list = 0;
  qsort(all, count, sizeof(*all), dirlater_cmp);
  for (i = 0; i<count; free(all[i]->label), free(all[i++])) {
    dl = all[i];
    if (i+1<count && dl->id.dev==all[i+1]->id.dev
        && dl->id.ino==all[i+1]->id.ino) {
      // dialectsh: a later record without a label leaves the earlier one's
      if (!all[i+1]->label) {
        all[i+1]->label = dl->label;
        dl->label = 0;
      }
      continue;
    }
    fd = openat(dl->dirfd, dl->name, O_PATH|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
    if (fd<0) {
      if (errno != ENOENT && errno != ENOTDIR && errno != ELOOP)
        perror_msg("%s: Cannot set mode and time", dl->name);
      continue;
    }
    if (!fstat(fd, &st) && same_dev_ino(&st, &dl->id)) {
      if (dl->label) dirlater_label(dl);
      // (the time first: "." cannot be reached when its mode has no x)
      if (dl->timed && utime_held(fd, dl->dirfd, dl->name, &dl->mtime))
        perror_msg("settime %lld %s", (long long)dl->mtime.tv_sec, dl->name);
      if ((st.st_mode&07777) != dl->mode
          && chmod_held(fd, dl->dirfd, dl->name, dl->mode))
        perror_msg("%s: Cannot change mode to %04o", dl->name, dl->mode);
    }
    close(fd);
  }
  free(all);
}

// Split a path into linked list of components, tracking head and tail of list.
// Assigns head of list to *list, returns address of ->next entry to extend list
// Filters out // entries with no contents.
struct string_list **splitpath(char *path, struct string_list **list)
{
  char *new = path;

  *list = 0;
  do {
    int len;

    if (*path && *path != '/') continue;
    len = path-new;
    if (len > 0) {
      *list = xmalloc(sizeof(struct string_list) + len + 1);
      (*list)->next = 0;
      memcpy((*list)->str, new, len);
      (*list)->str[len] = 0;
      list = &(*list)->next;
    }
    new = path+1;
  } while (*path++);

  return list;
}

// Find all file in a colon-separated path with access type "type" (generally
// X_OK or R_OK).  Returns a list of absolute paths to each file found, in
// order.

struct string_list *find_in_path(char *path, char *filename)
{
  struct string_list *rlist = NULL, **prlist=&rlist;
  char *cwd;

  if (!path) return 0;

  cwd = xgetcwd();
  for (;;) {
    char *res, *next = strchr(path, ':');
    int len = next ? next-path : strlen(path);
    struct string_list *rnext;
    struct stat st;

    rnext = xmalloc(sizeof(void *) + strlen(filename)
      + (len ? len : strlen(cwd)) + 2);
    if (!len) sprintf(rnext->str, "%s/%s", cwd, filename);
    else {
      memcpy(res = rnext->str, path, len);
      res += len;
      *(res++) = '/';
      strcpy(res, filename);
    }

    // Confirm it's not a directory.
    if (!stat(rnext->str, &st) && S_ISREG(st.st_mode)) {
      *prlist = rnext;
      rnext->next = NULL;
      prlist = &(rnext->next);
    } else free(rnext);

    if (!next) break;
    path += len;
    path++;
  }
  free(cwd);

  return rlist;
}

long long estrtol(char *str, char **end, int base)
{
  char *e;
  long long l;

  errno = 0;
  l = strtoll(str, &e, base);
  // musl sets EINVAL when nothing was converted, glibc does not: callers look at
  // the end pointer for that, so every C library gives the same diagnostic
  if (errno == EINVAL && e == str) errno = 0;
  if (end) *end = e;

  return l;
}

long long xstrtol(char *str, char **end, int base)
{
  long long l = estrtol(str, end, base);

  if (errno) perror_exit_raw(str);

  return l;
}

// atol() with the kilo/mega/giga/tera/peta/exa extensions, plus word and block.
// (zetta and yotta don't fit in 64 bits.)
// dialectsh: GNU's words for a number it cannot read, by program
static void notnum(char *numstr)
{
  char *n = toys.which->name;

  // an option tail's "?" took for a count: GNU's invalid option
  if ((!strcmp(n, "head") || !strcmp(n, "tail")) && *numstr == '-' && isalpha(numstr[1])) {
    toys.exitval = 1;
    fprintf(stderr, "%s: invalid option -- '%c'\nTry '%s --help' for more information.\n", n, numstr[1], n);
    xexit();
  }
  if (!strcmp(n, "head") || !strcmp(n, "tail"))
  {
    char **a;
    int bytes = 0;

    for (a = toys.argv+1; *a; a++)
      if (!strncmp(*a, "--bytes", 7) || (**a == '-' && strchr(*a, 'c') && (*a)[1] != '-')) bytes = 1;
    error_exit("invalid number of %s: '%s'", bytes ? "bytes" : "lines", numstr);
  }
  if (!strcmp(n, "test") || !strcmp(n, "[")) error_exit("invalid integer '%s'", numstr);
  if (!strcmp(n, "truncate")) error_exit("Invalid number: '%s'", numstr);
  error_exit("invalid number: '%s'", numstr);
}

long long atolx(char *numstr)
{
  char *c = numstr, *suffixes="cwbkmgtpe", *end;
  long long val;

  // exclude octal to avoid confusion
  // (dialectsh: a count too large for head and tail is as many as there are, as GNU)
  if (!strcmp(toys.which->name, "head") || !strcmp(toys.which->name, "tail")) {
    val = estrtol(numstr, &c, strstr(numstr, "0x") ? 0 : 10);
    if (errno == ERANGE) val = val<0 ? LLONG_MIN : LLONG_MAX;
    else if (errno) perror_exit_raw(numstr);
  } else val = xstrtol(numstr, &c, strstr(numstr, "0x") ? 0 : 10);
  if (c==numstr) notnum(numstr);
  if (*c && (end = strchr(suffixes, tolower(*c)))) {
    int shift = end-suffixes-2;
    long long scale = 1;

    ++c;
    if (shift==-1) scale = 2;
    else if (!shift) scale = 512;
    else if (shift>0) {
      // (dialectsh: GNU's KB, kB and KiB: B after the letter is decimal, iB binary)
      if (*c && (tolower(*c)=='d' || *c=='B')) {
        c++;
        while (shift--) scale *= 1000;
      } else {
        if (*c=='i' && c[1]=='B') c += 2;
        scale = 1LL<<(shift*10);
      }
    }
    if (__builtin_mul_overflow(val, scale, &val)) error_exit("overflow: %s", numstr);
  }
  while (isspace(*c)) c++;
  if (*c) notnum(numstr);

  return val;
}

long long atolx_range(char *numstr, long long low, long long high)
{
  long long val = atolx(numstr);

  if (val < low) error_exit("%lld < %lld", val, low);
  if (val > high) error_exit("%lld > %lld", val, high);

  return val;
}

int stridx(char *haystack, char needle)
{
  char *off;

  if (!needle) return -1;
  off = strchr(haystack, needle);
  if (!off) return -1;

  return off-haystack;
}

// Convert wc to utf8, returning bytes written. Does not null terminate.
int wctoutf8(char *s, unsigned wc)
{
  int len = (wc>0x7ff)+(wc>0xffff), i;

  if (wc<128) {
    *s = wc;
    return 1;
  } else {
    i = len;
    do {
      s[1+i] = 0x80+(wc&0x3f);
      wc >>= 6;
    } while (i--);
    *s = (((signed char) 0x80) >> (len+1)) | wc;
  }

  return 2+len;
}

// Convert utf8 sequence to a unicode wide character
// returns bytes consumed, or -1 if err, or -2 if need more data.
int utf8towc(unsigned *wc, char *str, unsigned len)
{
  unsigned result, mask, first;
  char *s, c;

  // fast path ASCII
  if (len && *str<128) return !!(*wc = *str);

  result = first = *(s = str++);
  if (result<0xc2 || result>0xf4) return -1;
  for (mask = 6; (first&0xc0)==0xc0; mask += 5, first <<= 1) {
    if (!--len) return -2;
    if (((c = *(str++))&0xc0) != 0x80) return -1;
    result = (result<<6)|(c&0x3f);
  }
  result &= (1<<mask)-1;
  c = str-s;

  // Avoid overlong encodings
  if (result<(unsigned []){0x80,0x800,0x10000}[c-2]) return -1;

  // Limit unicode so it can't encode anything UTF-16 can't.
  if (result>0x10ffff || (result>=0xd800 && result<=0xdfff)) return -1;
  *wc = result;

  return str-s;
}

// Convert string to lower case, utf8 aware.
char *strlower(char *s)
{
  char *try, *new;
  int len, mlen = (strlen(s)|7)+9;
  unsigned c;

  try = new = xmalloc(mlen);

  while (*s) {

    if (1>(len = utf8towc(&c, s, MB_CUR_MAX))) {
      *(new++) = *(s++);

      continue;
    }

    s += len;
    // squash title case too
    c = towlower(c);

    // if we had a valid utf8 sequence, convert it to lower case, and can't
    // encode back to utf8, something is wrong with your libc. But just
    // in case somebody finds an exploit...
    len = wcrtomb(new, c, 0);
    if (len < 1) error_exit("bad utf8 %x", (int)c);
    new += len;

    // Case conversion can expand utf8 representation, but with extra mlen
    // space above we should basically never need to realloc
    if (mlen > (len = new-try)+4) continue;
    try = xrealloc(try, mlen = len+16);
    new = try+len;
  }
  *new = 0;

  return try;
}

// strstr but returns pointer after match
char *strafter(char *haystack, char *needle)
{
  char *s = strstr(haystack, needle);

  return s ? s+strlen(needle) : s;
}

// Remove trailing \n
char *chomp(char *s)
{
  char *p;

  if (s) for (p = s+strlen(s); p>s && (p[-1]=='\r' || p[-1]=='\n'); *--p = 0);

  return s;
}

int unescape(char c)
{
  char *from = "\\abefnrtv", *to = "\\\a\b\e\f\n\r\t\v";
  int idx = stridx(from, c);

  return (idx == -1) ? 0 : to[idx];
}

// parse next character advancing pointer. echo requires leading 0 in octal esc
int unescape2(char **c, int echo)
{
  int idx = *((*c)++), i, off;

  if (idx != '\\' || !**c) return idx;
  if (**c == 'c') return 31&*(++*c);
  for (i = 0; i<4; i++) {
    if (sscanf(*c, (char *[]){"0%3o%n"+!echo, "x%2x%n", "u%4x%n", "U%6x%n"}[i],
        &idx, &off) > 0)
    {
      *c += off;

      return idx;
    }
  }

  if (-1 == (idx = stridx("\\abeEfnrtv'\"?0", **c))) return '\\';
  ++*c;

  return "\\\a\b\e\e\f\n\r\t\v'\"?"[idx];
}

// If string ends with suffix return pointer to start of suffix in string,
// else NULL
char *strend(char *str, char *suffix)
{
  long a = strlen(str), b = strlen(suffix);

  if (a>b && !strcmp(str += a-b, suffix)) return str;

  return 0;
}

// If *a starts with b, advance *a past it and return 1, else return 0;
int strstart(char **a, char *b)
{
  char *c = *a;

  while (*b && *c == *b) b++, c++;
  if (!*b) *a = c;

  return !*b;
}

// If *a starts with b, advance *a past it and return 1, else return 0;
int strcasestart(char **a, char *b)
{
  int len = strlen(b), i = !strncasecmp(*a, b, len);

  if (i) *a += len;

  return i;
}

// does this entire string match one of the strings in try[]?
// Returns 0 if not, index+1 if so
int anystr(char *s, char **try)
{
  char **and = try;

  while (*try) if (!strcmp(s, *try++)) return try-and;

  return 0;
}

int same_file(struct stat *st1, struct stat *st2)
{
  return st1->st_ino==st2->st_ino && st1->st_dev==st2->st_dev;
}

int same_dev_ino(struct stat *st, struct dev_ino *di)
{
  return st->st_ino==di->ino && st->st_dev==di->dev;
}



// Return how long the file at fd is, if there's any way to determine it.
off_t fdlength(int fd)
{
  struct stat st;
  off_t base = 0, range = 1, expand = 1, old;
  unsigned long long size;

  if (!fstat(fd, &st) && S_ISREG(st.st_mode)) return st.st_size;

  // If the ioctl works for this, return it.
  if (get_block_device_size(fd, &size)) return size;

  // If not, do a binary search for the last location we can read.  (Some
  // block devices don't do BLKGETSIZE right.)  This should probably have
  // a CONFIG option...
  old = lseek(fd, 0, SEEK_CUR);
  do {
    char temp;
    off_t pos = base + range / 2;

    if (lseek(fd, pos, 0)>=0 && read(fd, &temp, 1)==1) {
      off_t delta = (pos + 1) - base;

      base += delta;
      if (expand) range = (expand <<= 1) - base;
      else range -= delta;
    } else {
      expand = 0;
      range = pos - base;
    }
  } while (range > 0);

  lseek(fd, old, SEEK_SET);

  return base;
}

char *readfd(int fd, char *ibuf, off_t *plen)
{
  off_t len, rlen;
  char *buf, *rbuf;

  // Unsafe to probe for size with a supplied buffer, don't ever do that.
  if (CFG_TOYBOX_DEBUG && (ibuf ? !*plen : *plen)) error_exit("bad readfileat");

  // If we dunno the length, probe it. If we can't probe, start with 1 page.
  if (!*plen) {
    if ((len = fdlength(fd))>0) *plen = len;
    else len = 4096;
  } else len = *plen-1;

  if (!ibuf) buf = xmalloc(len+1);
  else buf = ibuf;

  for (rbuf = buf;;) {
    rlen = readall(fd, rbuf, len);
    if (*plen || rlen<len) break;

    // If reading unknown size, expand buffer by 1.5 each time we fill it up.
    rlen += rbuf-buf;
    buf = xrealloc(buf, len = (rlen*3)/2);
    rbuf = buf+rlen;
    len -= rlen;
  }
  *plen = len = rlen+(rbuf-buf);

  if (rlen<0) {
    if (ibuf != buf) free(buf);
    buf = 0;
  } else buf[len] = 0;

  return buf;
}

// Read contents of file as a single nul-terminated string.
// measure file size if !len, allocate buffer if !buf
// Existing buffers need len in *plen
// Returns amount of data read in *plen
char *readfileat(int dirfd, char *name, char *ibuf, off_t *plen)
{
  if (-1 == (dirfd = openat(dirfd, name, O_RDONLY))) return 0;

  ibuf = readfd(dirfd, ibuf, plen);
  close(dirfd);

  return ibuf;
}

char *readfile(char *name, char *ibuf, off_t len)
{
  return readfileat(AT_FDCWD, name, ibuf, &len);
}

// Sleep for this many thousandths of a second
void msleep(long milliseconds)
{
  struct timespec ts;

  ts.tv_sec = milliseconds/1000;
  ts.tv_nsec = (milliseconds%1000)*1000000;
  nanosleep(&ts, &ts);
}

// Adjust timespec by nanosecond offset
void nanomove(struct timespec *ts, long long offset)
{
  long long nano = ts->tv_nsec + offset, secs = nano/1000000000;

  ts->tv_sec += secs;
  nano %= 1000000000;
  if (nano<0) {
    ts->tv_sec--;
    nano += 1000000000;
  }
  ts->tv_nsec = nano;
}

// return difference between two timespecs in nanosecs
long long nanodiff(struct timespec *old, struct timespec *new)
{
  return (new->tv_sec - old->tv_sec)*1000000000LL+(new->tv_nsec - old->tv_nsec);
}

// return 1<<x of highest bit set
int highest_bit(unsigned long l)
{
  int i;

  for (i = 0; l; i++) l >>= 1;

  return i-1;
}

// Inefficient, but deals with unaligned access
long long peek_le(void *ptr, unsigned size)
{
  long long ret = 0;
  char *c = ptr;
  int i;

  for (i=0; i<size; i++) ret |= ((long long)c[i])<<(i*8);
  return ret;
}

long long peek_be(void *ptr, unsigned size)
{
  long long ret = 0;
  char *c = ptr;
  int i;

  for (i=0; i<size; i++) ret = (ret<<8)|(c[i]&0xff);
  return ret;
}

long long peek(void *ptr, unsigned size)
{
  return (IS_BIG_ENDIAN ? peek_be : peek_le)(ptr, size);
}

// Iterate through an array of files, opening each one and calling a function
// on that filehandle and name. The special filename "-" means stdin if
// flags is O_RDONLY, stdout otherwise. An empty argument list calls
// function() on just stdin/stdout.
//
// Note: pass O_CLOEXEC to automatically close filehandles when function()
// returns, otherwise filehandles must be closed by function().
// pass WARN_ONLY to produce warning messages about files it couldn't
// open/create, and skip them. Otherwise function is called with fd -1.
// dialectsh: the words GNU's program of this name uses for an input it cannot open
static char *open_words(void)
{
  char *n = toys.which->name;

  if (!strcmp(n, "head") || !strcmp(n, "tail") || !strcmp(n, "split") || !strcmp(n, "fmt"))
    return "cannot open '%s' for reading";
  if (!strcmp(n, "tac")) return "failed to open '%s' for reading";
  if (!strcmp(n, "sort")) return "cannot read: %s";
  if (!strcmp(n, "dd")) return "failed to open '%s'";
  if (!strcmp(n, "truncate")) return "cannot open '%s' for writing";

  return "%s";
}

void loopfiles_rw(char **argv, int flags, int permissions,
  void (*function)(int fd, char *name))
{
  int fd, failok = !(flags&WARN_ONLY), anyway = flags & LOOPFILES_ANYWAY;

  flags &= ~(WARN_ONLY|LOOPFILES_ANYWAY);

  // If no arguments, read from stdin.
  if (!*argv) function((flags & O_ACCMODE) != O_RDONLY ? 1 : 0, "-");
  else do {
    // Filename "-" means read from stdin.
    // Inability to open a file prints a warning, but doesn't exit.

    if (!strcmp(*argv, "-")) fd = 0;
    else if (0>(fd = xnotstdio(open(*argv, flags, permissions))) && !failok) {
      perror_msg(open_words(), *argv);
      if (!anyway) continue;
    }
    function(fd, *argv);
    if ((flags & O_CLOEXEC) && fd>0) close(fd);
  } while (*++argv);
}

// Call loopfiles_rw with O_RDONLY|O_CLOEXEC|WARN_ONLY (common case)
void loopfiles(char **argv, void (*function)(int fd, char *name))
{
  loopfiles_rw(argv, O_RDONLY|O_CLOEXEC|WARN_ONLY, 0, function);
}

// glue to call do_lines() from loopfiles
static void (*do_lines_bridge)(char **pline, long len);
static void loopfile_lines_bridge(int fd, char *name)
{
  do_lines(fd, '\n', do_lines_bridge);
}

void loopfiles_lines(char **argv, void (*function)(char **pline, long len))
{
  do_lines_bridge = function;
  // No O_CLOEXEC because we need to call fclose.
  loopfiles_rw(argv, O_RDONLY|WARN_ONLY, 0, loopfile_lines_bridge);
}

int wfchmodat(int fd, char *name, mode_t mode)
{
  int rc = fchmodat(fd, name, mode, 0);

  if (rc) {
    perror_msg("chmod '%s' to %04o", name, mode);
    toys.exitval=1;
  }
  return rc;
}

static char *tempfile2zap;
static void tempfile_handler(void)
{
  if (1 < (long)tempfile2zap) unlink(tempfile2zap);
}

// dialectsh: the whole value of an extended attribute, or the list of names
// when name is 0, of the file open as fd, or at path when there is one. It is
// malloced and has room for one byte more. One that grows while it is read is
// read again. Returns its length, or -1: errno is 0 when there is none or the
// file system knows none, and else the error (one that went away in between is
// not "none": the caller may have seen it in the mode)
ssize_t xattr_read(int fd, char *path, char *name, char **value)
{
  ssize_t len = -1;
  int i;

  *value = 0;
  for (i = 0; i<10; i++) {
    if (name) len = path ? xattr_get(path, name, 0, 0) : xattr_fget(fd, name, 0, 0);
    else len = path ? xattr_list(path, 0, 0) : xattr_flist(fd, 0, 0);
    if (len<0) {
      if (errno==ENODATA || errno==ENOTSUP || errno==EOPNOTSUPP) errno = 0;
      return -1;
    }
    *value = xmalloc(len+1);
    // (a size of 0 would ask for the length again)
    if (!len) return 0;
    if (name) len = path ? xattr_get(path, name, *value, len)
      : xattr_fget(fd, name, *value, len);
    else len = path ? xattr_list(path, *value, len) : xattr_flist(fd, *value, len);
    if (len>=0) return len;
    free(*value);
    *value = 0;
    if (errno!=ERANGE) break;
  }

  return -1;
}

// dialectsh: one extended attribute of the file open as from, or at frompath,
// goes to the one open as to, or at topath, unless that has the same already.
// Returns 0, or -1 with errno as xattr_read()
int xattr_copy(int from, char *frompath, int to, char *topath, char *name)
{
  char *value, *had;
  ssize_t len = xattr_read(from, frompath, name, &value), hlen;
  int rc, err;

  if (len<0) return -1;
  // (asked first: setting a label again can be refused, and is logged)
  hlen = xattr_read(to, topath, name, &had);
  if (hlen==len && !memcmp(value, had, len)) rc = 0;
  else rc = topath ? xattr_set(topath, name, value, len, 0)
    : xattr_fset(to, name, value, len, 0);
  err = errno;
  free(had);
  free(value);
  errno = err;

  return rc ? -1 : 0;
}

// dialectsh: the ACL and the SELinux label of the file that is replaced, as GNU
// sed keeps them, then its mode. Where the old file has no ACL the new one
// loses what it got from the directory's default. A mode's group bits are the
// ACL's mask: without the ACL they would let the group in, so then they go, and
// the mode comes last, as a file opened too early stays open. (The label of a
// file system mounted with context= is the system's: nothing is to be told.
// Another one that is lost is told, and the edit counts as done.)
static void copy_tempattrs(int from, int to, char *name, mode_t mode)
{
  int status = toys.exitval;

  if (xattr_copy(from, 0, to, 0, "system.posix_acl_access")) {
    if (errno) {
      perror_msg("%s: the ACL is not kept", name);
      status = toys.exitval;
      mode &= ~070;
    } else if (fremovexattr(to, "system.posix_acl_access") && errno != ENODATA
      && errno != ENOTSUP && errno != EOPNOTSUPP) mode &= ~070;
  }
  if (xattr_copy(from, 0, to, 0, "security.selinux") && errno && errno != ENOTSUP
    && errno != EOPNOTSUPP) {
    perror_msg("%s: the SELinux label is not kept", name);
    toys.exitval = status;
  }
  fchmod(to, mode);
}

// Open a temporary file to copy an existing file into.
int copy_tempfile(int fdin, char *name, char **tempname)
{
  struct stat statbuf;
  int fd, ignored __attribute__((__unused__));

  // dialectsh: the copy is renamed over name, so a policy is asked about
  // writing name first (core/vp.c)
  if (vp_askreplace(name)) perror_exit("%s", name);
  fd = xtempfile(name, tempname);

  // Record tempfile for exit cleanup if interrupted
  if (!tempfile2zap) sigatexit(tempfile_handler);
  tempfile2zap = *tempname;

  // (dialectsh: patch makes a new file from none, private until it is chmodded)
  if (fstat(fdin, &statbuf)) return fd;

  // dialectsh: the file stays private until its owner and its ACL are set. The
  // mode leaves out the bits a chown strips, suid and an executable's sgid.
  // Caller has to explicitly switch them back on if they want to keep them.
  statbuf.st_mode &= ~S_ISUID;
  if (statbuf.st_mode & S_IXGRP) statbuf.st_mode &= ~S_ISGID;

  // Suppress warn-unused-result. Both gcc and clang clutch their pearls about
  // this but it's _supposed_ to fail when we're not root.
  ignored = fchown(fd, statbuf.st_uid, statbuf.st_gid);
  copy_tempattrs(fdin, fd, name, statbuf.st_mode & 07777);

  return fd;
}

// Abort the copy and delete the temporary file.
void delete_tempfile(int fdin, int fdout, char **tempname)
{
  close(fdin);
  close(fdout);
  if (*tempname) unlink(*tempname);
  tempfile2zap = (char *)1;
  free(*tempname);
  *tempname = NULL;
}

// Copy the rest of the data and replace the original with the copy.
void replace_tempfile(int fdin, int fdout, char **tempname)
{
  char *temp = xstrdup(*tempname);

  temp[strlen(temp)-6]=0;
  if (fdin != -1) {
    xsendfile(fdin, fdout);
    xclose(fdin);
  }
  xclose(fdout);
  xrename(*tempname, temp);
  tempfile2zap = (char *)1;
  free(*tempname);
  free(temp);
  *tempname = NULL;
}

// Create a 256 entry CRC32 lookup table.

void crc_init(unsigned *crc_table, int little_endian)
{
  unsigned int i;

  // Init the CRC32 table (big endian)
  for (i=0; i<256; i++) {
    unsigned int j, c = little_endian ? i : i<<24;
    for (j=8; j; j--)
      if (little_endian) c = (c&1) ? (c>>1)^0xEDB88320 : c>>1;
      else c=c&0x80000000 ? (c<<1)^0x04c11db7 : (c<<1);
    crc_table[i] = c;
  }
}

// Init base64 table

void base64_init(char *p)
{
  int i;

  for (i = 'A'; i != ':'; i++) {
    if (i == 'Z'+1) i = 'a';
    if (i == 'z'+1) i = '0';
    *(p++) = i;
  }
  *(p++) = '+';
  *(p++) = '/';
}

int yesno(int def)
{
  return fyesno(stdin, def);
}

int fyesno(FILE *in, int def)
{
  char buf;

  int first = 1;

  // dialectsh: GNU's prompt and answer: "? ", then a line that starts with y
  // or Y is yes, any other line no (the default only at the end of input)
  fprintf(stderr, "? ");
  fflush(stderr);
  while (fread(&buf, 1, 1, in)) {
    if (first) def = buf == 'y' || buf == 'Y';
    first = 0;
    if (buf == '\n') break;
  }

  return def;
}

// Handler that sets toys.signal, and writes to toys.signalfd if set
void generic_signal(int sig)
{
  if (toys.signalfd) {
    char c = sig;

    writeall(toys.signalfd, &c, 1);
  }
  toys.signal = sig;
}

// More or less SIG_DFL that runs our atexit list and can siglongjmp.
void exit_signal(int sig)
{
  sigset_t sigset;

  if (sig) toys.exitval = sig|128;
  sigfillset(&sigset);
  sigprocmask(SIG_BLOCK, &sigset, 0);
  xexit();
}

// Install an atexit handler. Also install the same handler on every signal
// that defaults to killing the process, calling the handler on the way out.
// Calling multiple times adds the handlers to a list, to be called in LIFO
// order.
void sigatexit(void *handler)
{
  struct arg_list *al = 0;

  xsignal_all_killers(handler ? exit_signal : SIG_DFL);
  if (handler) {
    al = xmalloc(sizeof(struct arg_list));
    al->next = toys.xexit;
    al->arg = handler;
  } else llist_traverse(toys.xexit, free);
  toys.xexit = al;
}

// Output a nicely formatted table of all the signals.
void list_signals(void)
{
  int i = 1, count = 0;
  unsigned cols = 80;
  char *name;

  terminal_size(&cols, 0);
  cols /= 16;
  for (; i<=NSIG; i++) {
    if ((name = num_to_sig(i))) {
      printf("%2d) SIG%-9s", i, name);
      if (++count % cols == 0) putchar('\n');
    }
  }
  putchar('\n');
}

// premute mode bits based on posix mode strings.
unsigned string_to_mode(char *modestr, unsigned mode)
{
  char *whos = "ogua", *hows = "=+-", *whats = "xwrstX", *whys = "ogu",
       *s, *str = modestr;
  unsigned extrabits = mode & ~(07777), bit;

  // Handle octal mode
  if (isdigit(*str)) {
    long long value = estrtol(str, &s, 8);

    if (errno || *s || value>07777) goto barf;
    return value | extrabits;
  }

  // Gaze into the bin of permission...
  for (;;) {
    int i, j, dowho = 0, dohow = 0, dowhat, amask = 0;

    // Find the who, how, and what stanzas, in that order
    while (*str && (s = strchr(whos, *str))) {
      dowho |= 1<<(s-whos);
      str++;
    }
    // If who isn't specified, like "a" but honoring umask.
    if (!dowho) {
      dowho = 8;
      umask(amask = umask(0));
    }

    // Repeated "hows" are allowed; something like "a=r+w+s" is valid.
    for (;;) {
      if (-1 == stridx(hows, dohow = *str)) goto barf;
      dowhat = 0;
      while (*++str && (s = strchr(whats, *str))) dowhat |= 1<<(s-whats);

      // Convert X to x for directory or if already executable somewhere
      if ((dowhat&32) && (S_ISDIR(mode) || (mode&0111))) dowhat |= 1;

      // Copy mode from another category?
      if (!dowhat && -1 != (i = stridx(whys, *str))) {
        dowhat = (mode>>(3*i))&7;
        str++;
      }

      // Loop through what=xwrs and who=ogu to apply bits to the mode.
      for (i=0; i<4; i++) {
        for (j=0; j<3; j++) {
          int where = 1<<((3*i)+j);

          // dialectsh: = without who clears the bits the umask hides too,
          // and sets only the others (umask 077; chmod =r f: 400), as GNU
          if (amask & where) {
            if (dohow == '=') mode &= ~where;
            continue;
          }

          // Figure out new value at this location
          bit = 0;
          if (i == 3) {
            // suid and sticky
            if (!j) bit = dowhat&16; // o+s = t but a+s doesn't set t, hence t
            else if ((dowhat&8) && (dowho&(8|(1<<j)))) bit++;
          } else {
            if (!(dowho&(8|(1<<i)))) continue;
            else if (dowhat&(1<<j)) bit++;
          }

          // dialectsh: = clears only the special bit of a class it names
          // (sticky o, setgid g, setuid u), and keeps a directory's setgid
          // and setuid unless s is given, as coreutils
          if (i == 3 && dohow == '=' && !bit && (!(dowho&(8|(1<<j)))
              || (j && S_ISDIR(mode) && !(dowhat&8)))) continue;

          // When selection active, modify bit
          if (dohow == '=' || (bit && dohow == '-')) mode &= ~where;
          if (bit && dohow != '-') mode |= where;
        }
      }
      if (!*str) return mode|extrabits;
      if (*str == ',') {
        str++;
        break;
      }
    }
  }

barf:
  // dialectsh: GNU's words (chmod's is a usage error)
  if (!strcmp(toys.which->name, "chmod")) help_exit("invalid mode: '%s'", modestr);
  error_exit("invalid mode '%s'", modestr);
}

// Format access mode into a drwxrwxrwx string
void mode_to_string(unsigned mode, char *buf)
{
  char c, d;
  int i, bit;

  buf[10]=0;
  for (i=0; i<9; i++) {
    bit = mode & (1<<i);
    c = i%3;
    if (!c && (mode & (1<<((d=i/3)+9)))) {
      c = "tss"[d];
      if (!bit) c &= ~0x20;
    } else c = bit ? "xwr"[c] : '-';
    buf[9-i] = c;
  }

  if (S_ISDIR(mode)) c = 'd';
  else if (S_ISBLK(mode)) c = 'b';
  else if (S_ISCHR(mode)) c = 'c';
  else if (S_ISLNK(mode)) c = 'l';
  else if (S_ISFIFO(mode)) c = 'p';
  else if (S_ISSOCK(mode)) c = 's';
  else c = '-';
  *buf = c;
}

// basename() can modify its argument or return a pointer to a constant string
// This just gives after the last '/' or the whole stirng if no /
char *getbasename(char *name)
{
  char *s = strrchr(name, '/');

  if (s) return s+1;

  return name;
}

// Return pointer to xabspath(file) if file is under dir, else 0
char *fileunderdir(char *file, char *dir)
{
  char *s1 = xabspath(dir, ABS_FILE), *s2 = xabspath(file, 0), *ss = s2;
  int rc = s1 && s2 && strstart(&ss, s1) && (!s1[1] || s2[strlen(s1)] == '/');

  free(s1);
  if (!rc) free(s2);

  return rc ? s2 : 0;
}

void *mepcpy(void *to, void *from, unsigned long len)
{
  memcpy(to, from, len);

  return ((char *)to)+len;
}

// return (malloced) relative path to get between two normalized absolute paths
// normalized: no duplicate / or trailing / or .. or . (symlinks optional)
char *relative_path(char *from, char *to, int abs)
{
  char *s, *ret = 0;
  int i, j, k;

  if (abs) {
    if (!(from = xabspath(from, 0))) return 0;
    if (!(to = xabspath(to, 0))) goto error;
  }

  for (i = j = 0;; i++) {
    if (!from[i] || !to[i]) {
      if (from[i]=='/' || to[i]=='/' || from[i]==to[i]) j = i;
      break;
    }
    if (from[i] != to[i]) break;
    if (from[i] == '/') j = i;
  }

  // count remaining destination directories
  for (i = j, k = 0; from[i]; i++) if (from[i] == '/') k++;
  if (!k) {
    if (to[j]=='/') j++;
    ret = xstrdup(to[j] ? to+j : ".");
  } else {
    // (dialectsh: to "/" itself adds no trailing slash: ../.., not ../../)
    s = ret = xmprintf("%*c%s", 3*k-!!k, ' ', strcmp(to+j, "/") ? to+j : "");
    for (i = 0; i<k; i++) s = mepcpy(s, "/.."+!i, 3-!i);
  }

error:
  if (abs) {
    free(from);
    free(to);
  }

  return ret;
}

// Execute a callback for each PID that matches a process name from a list.
void names_to_pid(char **names, int (*callback)(pid_t pid, char *name),
    int scripts)
{
  DIR *dp;
  struct dirent *entry;

  if (!(dp = opendir("/proc"))) perror_exit("no /proc");

  while ((entry = readdir(dp))) {
    unsigned u = atoi(entry->d_name);
    char *cmd = 0, *comm = 0, **cur;
    off_t len;

    if (!u) continue;

    // Comm is original name of executable (argv[0] could be #! interpreter)
    // but it's limited to 15 characters
    if (scripts) {
      sprintf(libbuf, "/proc/%u/comm", u);
      len = sizeof(libbuf);
      if (!(comm = readfileat(AT_FDCWD, libbuf, libbuf, &len)) || !len)
        continue;
      if (libbuf[len-1] == '\n') libbuf[--len] = 0;
    }

    for (cur = names; *cur; cur++) {
      struct stat st1, st2;
      char *bb = getbasename(*cur);
      off_t len = strlen(bb);

      // Fast path: only matching a filename (no path) that fits in comm.
      // `len` must be 14 or less because with a full 15 bytes we don't
      // know whether the name fit or was truncated.
      if (scripts && len<=14 && bb==*cur && !strcmp(comm, bb)) goto match;

      // If we have a path to existing file only match if same inode
      if (bb!=*cur && !stat(*cur, &st1)) {
        char buf[32];

        sprintf(buf, "/proc/%u/exe", u);
        if (stat(buf, &st2) || !same_file(&st1, &st2)) continue;
        goto match;
      }

      // Nope, gotta read command line to confirm
      if (!cmd) {
        sprintf(cmd = libbuf+16, "/proc/%u/cmdline", u);
        len = sizeof(libbuf)-17;
        if (!(cmd = readfileat(AT_FDCWD, cmd, cmd, &len))) continue;
        // readfile only guarantees one null terminator and we need two
        // (yes the kernel should do this for us, don't care)
        cmd[len] = 0;
      }
      if (!strcmp(bb, getbasename(cmd))) goto match;
      if (scripts && !strcmp(bb, getbasename(cmd+strlen(cmd)+1))) goto match;
      continue;
match:
      if (callback(u, *cur)) goto done;
    }
  }
done:
  closedir(dp);
}

// display first "dgt" many digits of number plus unit (kilo-exabytes)
int human_readable_long(char *buf, unsigned long long num, int dgt, int unit,
  int style)
{
  unsigned long long snap = 0;
  int len, divisor = (style&HR_1000) ? 1000 : 1024;

  // Divide rounding up until we have 3 or fewer digits. Since the part we
  // print is decimal, the test is 999 even when we divide by 1024.
  // The largest unit we can detect is 1<<64 = 18 Exabytes, but we added
  // Zettabyte and Yottabyte in case "unit" starts above zero.
  for (;;unit++) {
    if ((len = snprintf(0, 0, "%llu", num))<=dgt) break;
    num = ((snap = num)+(divisor/2))/divisor;
  }
  if (CFG_TOYBOX_DEBUG && unit>8) return sprintf(buf, "%.*s", dgt, "TILT");

  len = sprintf(buf, "%llu", num);
  if (!(style & HR_NODOT) && unit && len == 1) {
    // Redo rounding for 1.2M case, this works with and without HR_1000.
    num = snap/divisor;
    snap -= num*divisor;
    snap = ((snap*100)+50)/divisor;
    snap /= 10;
    len = sprintf(buf, "%llu.%llu", num, snap);
  }
  if (style & HR_SPACE) buf[len++] = ' ';
  if (unit) {
    unit = " kMGTPEZY"[unit];

    if (!(style&HR_1000)) unit = toupper(unit);
    buf[len++] = unit;
  } else if (style & HR_B) buf[len++] = 'B';
  buf[len] = 0;

  return len;
}

// Give 3 digit estimate + units ala 999M or 1.7T
int human_readable(char *buf, unsigned long long num, int style)
{
  return human_readable_long(buf, num, 3, 0, style);
}

// The qsort man page says you can use alphasort, the posix committee
// disagreed, and doubled down: http://austingroupbugs.net/view.php?id=142
// So just do our own. (The const is entirely to humor the stupid compiler.)
int qstrcmp(const void *a, const void *b)
{
  return strcmp(*(char **)a, *(char **)b);
}

// See https://tools.ietf.org/html/rfc4122, specifically section 4.4
// "Algorithms for Creating a UUID from Truly Random or Pseudo-Random
// Numbers".
void create_uuid(char *uuid)
{
  // "Set all the ... bits to randomly (or pseudo-randomly) chosen values".
  xgetrandom(uuid, 16);

  // "Set the four most significant bits ... of the time_hi_and_version
  // field to the 4-bit version number [4]".
  uuid[6] = (uuid[6] & 0x0F) | 0x40;
  // "Set the two most significant bits (bits 6 and 7) of
  // clock_seq_hi_and_reserved to zero and one, respectively".
  uuid[8] = (uuid[8] & 0x3F) | 0x80;
}

char *show_uuid(char *uuid)
{
  char *out = libbuf;
  int i;

  for (i=0; i<16; i++) out+=sprintf(out, "-%02x"+!(0x550&(1<<i)), uuid[i]);
  *out = 0;

  return libbuf;
}

// Returns pointer to letter at end, 0 if none. *start = initial %
char *next_printf(char *s, char **start)
{
  for (; *s; s++) {
    if (*s != '%') continue;
    if (*++s == '%') continue;
    if (start) *start = s-1;
    while (0 <= stridx("0'#-+ ", *s)) s++;
    while (isdigit(*s)) s++;
    if (*s == '.') s++;
    while (isdigit(*s)) s++;

    return s;
  }

  return 0;
}

// Return cached passwd entries.
struct passwd *bufgetpwnamuid(char *name, uid_t uid)
{
  struct pwuidbuf_list {
    struct pwuidbuf_list *next;
    struct passwd pw;
  } *list = 0;
  struct passwd *temp;
  static struct pwuidbuf_list *pwuidbuf;
  static time_t passtime;
  struct stat *st = (void *)libbuf;
  unsigned size = 256;

  // Free cache list if time changes. (stat() cheap due to dentry cache)
  if (!stat("/etc/passwd", st) && passtime!=st->st_mtime) {
    passtime = st->st_mtime;
    while (pwuidbuf) free(llist_pop(&pwuidbuf));
  }

  // If we already have this one, return it.
  for (list = pwuidbuf; list; list = list->next)
    if (name ? !strcmp(name, list->pw.pw_name) : list->pw.pw_uid==uid)
      return &(list->pw);

  for (;;) {
    list = xrealloc(list, size *= 2);
    if (name) errno = getpwnam_r(name, &list->pw, sizeof(*list)+(char *)list,
      size-sizeof(*list), &temp);
    else errno = getpwuid_r(uid, &list->pw, sizeof(*list)+(char *)list,
      size-sizeof(*list), &temp);
    if (errno != ERANGE) break;
  }

  if (!temp) {
    free(list);

    return 0;
  }
  list->next = pwuidbuf;
  pwuidbuf = list;

  return &list->pw;
}

struct passwd *bufgetpwuid(uid_t uid)
{
  return bufgetpwnamuid(0, uid);
}

// Return cached group entries.
struct group *bufgetgrnamgid(char *name, gid_t gid)
{
  struct grgidbuf_list {
    struct grgidbuf_list *next;
    struct group gr;
  } *list = 0;
  struct group *temp;
  static struct grgidbuf_list *grgidbuf;
  static time_t grptime;
  struct stat *st = (void *)libbuf;
  unsigned size = 256;

  // Free cache list if time changes. (stat() cheap due to dentry cache)
  if (!stat("/etc/group", st) && grptime!=st->st_mtime) {
    grptime = st->st_mtime;
    while (grgidbuf) free(llist_pop(&grgidbuf));
  }

  for (list = grgidbuf; list; list = list->next)
    if (name ? !strcmp(name, list->gr.gr_name) : list->gr.gr_gid==gid)
      return &(list->gr);

  for (;;) {
    list = xrealloc(list, size *= 2);
    if (name) errno = getgrnam_r(name, &list->gr, sizeof(*list)+(char *)list,
      size-sizeof(*list), &temp);
    else errno = getgrgid_r(gid, &list->gr, sizeof(*list)+(char *)list,
      size-sizeof(*list), &temp);
    if (errno != ERANGE) break;
  }
  if (!temp) {
    free(list);

    return 0;
  }
  list->next = grgidbuf;
  grgidbuf = list;

  return &list->gr;
}

struct group *bufgetgrgid(gid_t gid)
{
  return bufgetgrnamgid(0, gid);
}


// Always null terminates, returns 0 for failure, len for success
int readlinkat0(int dirfd, char *path, char *buf, int len)
{
  if (!len) return 0;

  len = readlinkat(dirfd, path, buf, len-1);
  if (len<0) len = 0;
  buf[len] = 0;

  return len;
}

int readlink0(char *path, char *buf, int len)
{
  return readlinkat0(AT_FDCWD, path, buf, len);
}

// Do regex matching with len argument to handle embedded NUL bytes in string
int regexec0(regex_t *preg, char *string, long len, int nmatch,
  regmatch_t *pmatch, int eflags)
{
  regmatch_t backup;

  if (!nmatch) pmatch = &backup;
  pmatch->rm_so = 0;
  pmatch->rm_eo = len;
  return regexec(preg, string, nmatch, pmatch, eflags|REG_STARTEND);
}

// Return user name or string representation of number, returned buffer
// lasts until next call.
char *getusername(uid_t uid)
{
  struct passwd *pw = bufgetpwuid(uid);
  static char unum[12];

  sprintf(unum, "%u", (unsigned)uid);
  return pw ? pw->pw_name : unum;
}

// Return group name or string representation of number, returned buffer
// lasts until next call.
char *getgroupname(gid_t gid)
{
  struct group *gr = bufgetgrgid(gid);
  static char gnum[12];

  sprintf(gnum, "%u", (unsigned)gid);
  return gr ? gr->gr_name : gnum;
}

// Iterate over lines in file, calling function. Function can write 0 to
// the line pointer if they want to keep it, or 1 to terminate processing,
// otherwise line is freed. Passed file descriptor is closed at the end.
// At EOF calls function(0, 0)
void do_lines(int fd, char delim, void (*call)(char **pline, long len))
{
  FILE *fp = fd ? xfdopen(fd, "r") : stdin;

  for (;;) {
    char *line = 0;
    ssize_t len;

    len = getdelim(&line, (void *)&len, delim, fp);
    if (len > 0) {
      call(&line, len);
      if (line == (void *)1) break;
      free(line);
    } else break;
  }
  call(0, 0);

  if (fd) fclose(fp);
}

// Return unix time in milliseconds
long long millitime(void)
{
  struct timespec ts;

  clock_gettime(CLOCK_MONOTONIC, &ts);
  return ts.tv_sec*1000+ts.tv_nsec/1000000;
}

// (dialectsh: localtime() for a caller that has no other answer: a time whose
// year does not fit an int ends the command, never a null pointer)
struct tm *xlocaltime(time_t *t)
{
  struct tm *tm = localtime(t);

  if (!tm) error_exit("time %lld is out of range", (long long)*t);

  return tm;
}

// (dialectsh: strftime of the local time t, or its bare number of seconds when
// the year does not fit an int, as GNU ls, stat, find and tar show it. A file
// can have any 64-bit time: tar stores what the archive says. Returns the
// length, 0 when it does not fit in len)
size_t strftime_secs(char *buf, size_t len, char *fmt, time_t t)
{
  struct tm *tm = localtime(&t);
  int n;

  if (tm) return strftime(buf, len, fmt, tm);
  n = snprintf(buf, len, "%lld", (long long)t);

  return n < len ? n : 0;
}

// Formats `ts` in ISO format ("2018-06-28 15:08:58.846386216 -0700").
// (dialectsh: with a year of ten digits and a sign this is 43 characters; a
// time without a year is "9000000000000000000.000000000", as GNU stat)
char *format_iso_time(char *buf, size_t len, struct timespec *ts)
{
  size_t n = strftime_secs(buf, len, "%F %T", ts->tv_sec);
  struct tm *tm = localtime(&(ts->tv_sec));

  n += snprintf(buf+n, len-n, ".%09ld", ts->tv_nsec);
  if (tm && n < len && !strftime(buf+n, len-n, " %z", tm)) buf[n] = 0;

  return buf;
}

// Syslog with the openlog/closelog, autodetecting daemon status via no tty

void loggit(int priority, char *format, ...)
{
  int i, facility = LOG_DAEMON;
  va_list va;

  for (i = 0; i<3; i++) if (isatty(i)) facility = LOG_AUTH;
  openlog(toys.which->name, LOG_PID, facility);
  va_start(va, format);
  vsyslog(priority, format, va);
  va_end(va);
  closelog();
}

// Calculate tar packet checksum, with cksum field treated as 8 spaces
unsigned tar_cksum(void *data)
{
  unsigned i, cksum = 8*' ';

  for (i = 0; i<500; i += (i==147) ? 9 : 1) cksum += ((char *)data)[i];

  return cksum;
}

// is this a valid tar header?
int is_tar_header(void *pkt)
{
  char *p = pkt;
  int i = 0;

  if (p[257] && smemcmp("ustar", p+257, 5)) return 0;
  if (p[148] != '0' && p[148] != ' ') return 0;
  sscanf(p+148, "%8o", &i);

  return i && tar_cksum(pkt) == i;
}

// Remove octal escapes from string (common in kernel exports)
void octal_deslash(char *s)
{
  char *o = s;

  while (*s) {
    if (*s == '\\') {
      int i, oct = 0;

      for (i = 1; i < 4; i++) {
        if (!isdigit(s[i])) break;
        oct = (oct<<3)+s[i]-'0';
      }
      if (i == 4) {
        *o++ = oct;
        s += i;
        continue;
      }
    }
    *o++ = *s++;
  }

  *o = 0;
}

// ASAN flips out about memcmp("a", "abc", 4) but the result is well-defined.
// This one's guaranteed to stop at len _or_ the first difference.
int smemcmp(char *one, char *two, unsigned long len)
{
  int ii = 0;

  // NULL sorts after anything else
  if (one == two) return 0;
  if (!one) return 1;
  if (!two) return -1;

  while (len--) if ((ii = *one++ - *two++)) break;

  return ii;
}


// dialectsh: a file name quoted as GNU tools quote it in diagnostics (gnulib's
// locale style): '...' in a single-byte locale, U+2018/U+2019 in a UTF-8 one;
// a backslash, the quote (straight quotes only), control characters and bytes
// that are not printable characters as C escapes or 3-digit octal. Free it.
char *gnu_quote(char *s)
{
  int utf = MB_CUR_MAX > 1, n;
  char *out = xmalloc(4*strlen(s)+8), *o = out, *e;
  unsigned wc;

  o = stpcpy(o, utf ? "\xe2\x80\x98" : "'");
  while (*s) {
    unsigned char c = *s;

    if (utf && c >= 128 && (n = utf8towc(&wc, s, 4)) > 1 && iswprint(wc)) {
      memcpy(o, s, n);
      o += n;
      s += n;
      continue;
    }
    s++;
    if (c == '\\' || (c == '\'' && !utf)) *o++ = '\\', *o++ = c;
    else if (c >= 32 && c < 127) *o++ = c;
    else if ((e = strchr("\aa\bb\ff\nn\rr\tt\vv", c)) && c) {
      *o++ = '\\';
      *o++ = e[1];
    } else o += sprintf(o, "\\%03o", c);
  }
  strcpy(o, utf ? "\xe2\x80\x99" : "'");

  return out;
}

// dialectsh: the name of name's backup (cp, mv, install, ln), relative to dirfd.
// type 1: with the suffix; 2: NAME.~N~, one past the highest there; 3: as 2 when
// there is a numbered one, else as 1. A directory that cannot be listed, or not
// to its end, may hold more of them: each number is asked for by its name too,
// so no numbered backup is ever taken for the next. 0 with errno: not known
char *gnu_backupname(int dirfd, char *name, int type, char *suffix)
{
  char *base = getbasename(name), *bak, *end;
  long n, max = 0;
  int len = strlen(base), fd, there;
  struct dirent *de;
  struct stat st;
  DIR *dp;

  if (type > 1) {
    bak = base == name ? xstrdup(".") : xstrndup(name, base-name);
    fd = openat(dirfd, bak, O_RDONLY|O_DIRECTORY|O_CLOEXEC);
    free(bak);
    if (fd >= 0 && !(dp = fdopendir(fd))) close(fd);
    else if (fd >= 0) {
      while ((de = readdir(dp))) {
        if (strncmp(de->d_name, base, len) || strncmp(de->d_name+len, ".~", 2))
          continue;
        n = strtol(de->d_name+len+2, &end, 10);
        if (n > max && n < LONG_MAX && end[0] == '~' && !end[1]) max = n;
      }
      closedir(dp);
    }
    for (;; max++) {
      bak = xmprintf("%s.~%ld~", name, max+1);
      there = !fstatat(dirfd, bak, &st, AT_SYMLINK_NOFOLLOW);
      if (!there && (type == 2 || max)
        && (errno == ENOENT || errno == ENAMETOOLONG)) return bak;
      free(bak);
      if (!there) break;
      if (max >= LONG_MAX-1) {
        errno = EOVERFLOW;
        return 0;
      }
    }
    if (errno != ENOENT && errno != ENAMETOOLONG) return 0;
  }

  return xmprintf("%s%s", name, suffix);
}

// dialectsh: is what comes in the place of a name to take it only when it is
// free? With numbered backups: what another program put there is backed up too
int gnu_backupnext(int type, struct gnu_backup *bak)
{
  return type > 1 && (!bak->name || bak->numbered);
}

// dialectsh: move NAME (in dirfd) aside to its backup. A policy is asked about
// both names first (renew: NAME is opened as a new file next). An older backup
// of the same name waits under a name with TAG in it. A numbered backup never
// takes the place of another, also not of one that somebody makes meanwhile.
// -> 0 done, 1 NAME is not there any more (nothing to do), -1 and errno
int gnu_backup(int dirfd, char *name, int type, char *suffix, char *tag,
  int renew, struct gnu_backup *bak)
{
  struct stat st, was;
  int e, asked = 0, rounds = 0;
  char *s;

  for (;;) {
    *bak = (struct gnu_backup){0};
    if (!(bak->name = gnu_backupname(dirfd, name, type, suffix))) return -1;
    s = xmprintf("%s%s", name, suffix);
    bak->numbered = type == 2 || (type == 3 && strcmp(s, bak->name));
    free(s);
    if (!asked++ && (renew ? vp_askrenewat(dirfd, name, 0)
      : vp_askreplaceat(dirfd, name))) break;
    if (vp_askreplaceat(dirfd, bak->name)) break;
    if (bak->numbered) {
      if (!renameat_new(dirfd, name, dirfd, bak->name)) return 0;
      if (errno == ENOENT) {
        // (gone meanwhile. Or there again: another program's file. One look
        // tells, as the next one could say something else)
        if (fstatat(dirfd, name, &st, AT_SYMLINK_NOFOLLOW)) {
          if (errno != ENOENT) break;
          free(bak->name);
          *bak = (struct gnu_backup){0};
          return 1;
        }
        errno = rounds++ < 1000 ? EEXIST : ENOENT;
      }
      if (errno != EEXIST) break;
      free(bak->name);
      continue;
    }
    // (a directory does not take the place of a file, nor a file that of a
    // directory: the rename below says so)
    if (fstatat(dirfd, bak->name, &was, AT_SYMLINK_NOFOLLOW)) {
      if (errno != ENOENT && errno != ENAMETOOLONG) break;
    } else if (!fstatat(dirfd, name, &st, AT_SYMLINK_NOFOLLOW)
      && !S_ISDIR(was.st_mode) && !S_ISDIR(st.st_mode))
    {
      unsigned long long id;

      xgetrandom(&id, sizeof(id));
      bak->old = xmprintf("%.*s%s%llx",
        (int)(getbasename(bak->name)-bak->name), bak->name, tag, id);
      if (renameat(dirfd, bak->name, dirfd, bak->old)) {
        free(bak->old);
        bak->old = 0;
      }
    }
    if (!renameat(dirfd, name, dirfd, bak->name)) return 0;
    e = errno;
    if (bak->old) renameat(dirfd, bak->old, dirfd, bak->name);
    errno = e;
    break;
  }
  e = errno;
  free(bak->name);
  free(bak->old);
  *bak = (struct gnu_backup){0};
  errno = e;
  if (e == ENOENT && fstatat(dirfd, name, &st, AT_SYMLINK_NOFOLLOW)
    && errno == ENOENT) return 1;
  errno = e;

  return -1;
}
