/* xwrap.c - library function wrappers that exit instead of returning error
 *
 * Functions with the x prefix either succeed or kill the program with an
 * error message, so the caller doesn't have to check for failure. They
 * usually have the same arguments and return value as the function they wrap.
 *
 * Copyright 2006 Rob Landley <rob@landley.net>
 */

#include "toys.h"

// strcpy and strncat with size checking. Size is the total space in "dest",
// including null terminator. Exit if there's not enough space for the string
// (including space for the null terminator), because silently truncating is
// still broken behavior. (And leaving the string unterminated is INSANE.)
void xstrncpy(char *dest, char *src, long size)
{
  if (strlen(src)+1 > size) error_exit("'%s' > %ld bytes", src, size);
  strcpy(dest, src);
}

void xstrncat(char *dest, char *src, long size)
{
  long len = strlen(dest);

  if (len+strlen(src)+1 > size)
    error_exit("'%s%s' > %ld bytes", dest, src, size);
  strcpy(dest+len, src);
}

// We replaced exit(), _exit(), and atexit() with xexit(), _xexit(), and
// sigatexit(). This gives _xexit() the option to siglongjmp(toys.rebound, 1)
// instead of exiting, lets xexit() report stdout flush failures to stderr
// and change the exit code to indicate error, lets our toys.exit function
// change happen for signal exit paths and lets us remove the functions
// after we've called them.

void _xexit(void)
{
  if (toys.rebound) siglongjmp(*toys.rebound, 1);

  _exit(toys.exitval);
}

void xexit(void)
{
  // Call toys.xexit functions in reverse order added.
  while (toys.xexit) {
    struct arg_list *al = llist_pop(&toys.xexit);

    // typecast xexit->arg to a function pointer, then call it using invalid
    // signal 0 to let signal handlers tell actual signal from regular exit.
    ((void (*)(int))(al->arg))(0);

    free(al);
  }
  if (fflush(0) || ferror(stdout)) if (!toys.exitval) perror_msg("write");
  _xexit();
}

void *xmmap(void *addr, size_t length, int prot, int flags, int fd, off_t off)
{
  void *ret = mmap(addr, length, prot, flags, fd, off);
  if (ret == MAP_FAILED) perror_exit("mmap");
  return ret;
}

// Die unless we can allocate memory.
void *xmalloc(long size)
{
  void *ret;
  if (size<0 || !(ret = malloc(size))) error_exit("xmalloc(%ld)", (long)size);

  return ret;
}

// Die unless we can allocate prezeroed memory.
void *xzalloc(long size)
{
  return memset(xmalloc(size), 0, size);
}

// Die unless we can change the size of an existing allocation, possibly
// moving it.  (Notice different arguments from libc function.)
void *xrealloc(void *ptr, long size)
{
  if (size<0 || !(ptr = realloc(ptr, size))) error_exit("xrealloc %ld", size);

  return ptr;
}

// Die unless we can allocate a copy of this many bytes of string.
char *xstrndup(char *s, long size)
{
  char *ret;

  if (size<0 ||!(ret = strndup(s, size))) error_exit("xstrndup");

  return ret;
}

// Die unless we can allocate a copy of this string.
char *xstrdup(char *s)
{
  long len = strlen(s);
  char *c = xmalloc(++len);

  memcpy(c, s, len);

  return c;
}

void *xmemdup(void *s, long len)
{
  void *ret = xmalloc(len);
  memcpy(ret, s, len);

  return ret;
}

// Die unless we can allocate enough space to sprintf() into.
char *xmprintf(char *format, ...)
{
  va_list va, va2;
  int len;
  char *ret;

  va_start(va, format);
  va_copy(va2, va);

  // How long is it?
  len = vsnprintf(0, 0, format, va)+1;
  va_end(va);

  // Allocate and do the sprintf()
  ret = xmalloc(len);
  vsnprintf(ret, len, format, va2);
  va_end(va2);

  return ret;
}

void xferror(FILE *fp)
{
  if (ferror(fp)) perror_exit(fp==stdout ? "stdout" : "write");
}

void xprintf(char *format, ...)
{
  va_list va;
  va_start(va, format);

  vprintf(format, va);
  va_end(va);

  xferror(stdout);
}

// Put string with length (does not append newline) with immediate flush
void xputsl(char *s, int len)
{
  fwrite(s, 1, len, stdout);
  fflush(stdout);
  xferror(stdout);
}

// xputs with no newline
void xputsn(char *s)
{
  xputsl(s, strlen(s));
}

// Write string to stdout with newline, checking for errors
void xputs(char *s)
{
  puts(s);
  xferror(stdout);
}

void xputc(char c)
{
  fputc(c, stdout);
  xferror(stdout);
}

// daemonize via vfork(). Does not chdir("/"), caller should do that first
// note: restarts process from command_main()
void xvdaemon(void)
{
  int fd;

  // vfork and exec /proc/self/exe
  if (toys.stacktop) {
    xpopen_both(0, 0);
    _exit(0);
  }

  // new session id, point fd 0-2 at /dev/null, detach from tty
  chdir("/");
  setsid();
  close(0);
  xopen_stdio("/dev/null", O_RDWR);
  dup2(0, 1);
  if (-1 != (fd = open("/dev/tty", O_RDONLY))) {
    ioctl(fd, TIOCNOTTY);
    close(fd);
  }
  dup2(0, 2);
}

// This is called through the XVFORK macro because parent/child of vfork
// share a stack, so child returning from a function would stomp the return
// address parent would need. Solution: make vfork() an argument so processes
// diverge before function gets called.
pid_t __attribute__((returns_twice)) xvforkwrap(pid_t pid)
{
  if (pid == -1) perror_exit("vfork");

  // Signal to xexec() and friends that we vforked so can't recurse
  if (!pid) toys.stacktop = 0;

  return pid;
}

// Die unless we can exec argv[] (or run builtin command).  Note that anything
// with a path isn't a builtin, so /bin/sh won't match the builtin sh.
void xexec(char **argv)
{
  // Only recurse to builtin when we have multiplexer and !vfork context.
  if (CFG_TOYBOX && !CFG_TOYBOX_NORECURSE)
    if (toys.stacktop && !strchr(*argv, '/')) toy_exec(argv);
  execvp(argv[0], argv);

  toys.exitval = 126+(errno == ENOENT);
  perror_msg("exec %s", argv[0]);
  if (!toys.stacktop) _exit(toys.exitval);
  xexit();
}

// Spawn child process, capturing stdin/stdout.
// argv[]: command to exec. If null, child re-runs original program with
//         toys.stacktop zeroed.
// pipes[2]: Filehandle to move to stdin/stdout of new process.
//           If -1, replace with pipe handle connected to stdin/stdout.
//           NULL treated as {0, 1}, I.E. leave stdin/stdout as is
// return: pid of child process
pid_t xpopen_setup(char **argv, int *pipes, void (*callback)(char **argv))
{
  int cestnepasun[4], pid;

  // Make the pipes?
  memset(cestnepasun, 0, sizeof(cestnepasun));
  if (pipes) for (pid = 0; pid < 2; pid++)
    if (pipes[pid]==-1 && pipe(cestnepasun+(2*pid))) perror_exit("pipe");

  if (!(pid = CFG_TOYBOX_FORK ? xfork() : XVFORK())) {
    // Child process: Dance of the stdin/stdout redirection.
    // cestnepasun[1]->cestnepasun[0] and cestnepasun[3]->cestnepasun[2]
    if (pipes) {
      // if we had no stdin/out, pipe handles could overlap, so test for it
      // and free up potentially overlapping pipe handles before reuse

      // in child, close read end of output pipe, use write end as new stdout
      if (cestnepasun[2]) {
        close(cestnepasun[2]);
        pipes[1] = cestnepasun[3];
      }

      // in child, close write end of input pipe, use read end as new stdin
      if (cestnepasun[1]) {
        close(cestnepasun[1]);
        pipes[0] = cestnepasun[0];
      }

      // If swapping stdin/stdout, dup a filehandle that gets closed before use
      if (!pipes[1]) pipes[1] = dup(0);

      // Are we redirecting stdin?
      if (pipes[0]) {
        dup2(pipes[0], 0);
        close(pipes[0]);
      }

      // Are we redirecting stdout?
      if (pipes[1] != 1) {
        dup2(pipes[1], 1);
        close(pipes[1]);
      }
    }
    if (callback) callback(argv);
    if (argv) xexec(argv);

    // In fork() case, force recursion because we know it's us.
    if (CFG_TOYBOX_FORK) {
      toy_init(toys.which, toys.argv);
      toys.stacktop = 0;
      toys.which->toy_main();
      xexit();
    // In vfork() case, exec /proc/self/exe with high bit of first letter set
    // to tell main() we reentered.
    } else {
      char *s = "/proc/self/exe";

      // We did a nommu-friendly vfork but must exec to continue.
      // setting high bit of argv[0][0] to let new process know
      **toys.argv |= 0x80;
      execv(s, toys.argv);
      if ((s = getenv("_"))) execv(s, toys.argv);
      perror_msg_raw(s);

      _exit(127);
    }
  }

  // Parent process: vfork had a shared environment, clean up.
  if (!CFG_TOYBOX_FORK) **toys.argv &= 0x7f;

  if (pipes) {
    if (cestnepasun[1]) {
      pipes[0] = cestnepasun[1];
      close(cestnepasun[0]);
    }
    if (cestnepasun[2]) {
      pipes[1] = cestnepasun[2];
      close(cestnepasun[3]);
    }
  }

  return pid;
}

pid_t xpopen_both(char **argv, int *pipes)
{
  return xpopen_setup(argv, pipes, 0);
}


// Wait for child process to exit, then return adjusted exit code.
int xwaitpid(pid_t pid)
{
  int status = 127<<8;

  while (-1 == waitpid(pid, &status, 0) && errno == EINTR) errno = 0;

  return WIFEXITED(status) ? WEXITSTATUS(status) : WTERMSIG(status)+128;
}

int xpclose_both(pid_t pid, int *pipes)
{
  if (pipes) {
    if (pipes[0]) close(pipes[0]);
    if (pipes[1]>1) close(pipes[1]);
  }

  return xwaitpid(pid);
}

// Wrapper to xpopen with a pipe for just one of stdin/stdout
pid_t xpopen(char **argv, int *pipe, int isstdout)
{
  int pipes[2], pid;

  pipes[0] = isstdout ? 0 : -1;
  pipes[1] = isstdout ? -1 : 1;
  pid = xpopen_both(argv, pipes);
  *pipe = pid ? pipes[!!isstdout] : -1;

  return pid;
}

int xpclose(pid_t pid, int pipe)
{
  close(pipe);

  return xpclose_both(pid, 0);
}

// Call xpopen and wait for it to finish, keeping existing stdin/stdout.
int xrun(char **argv)
{
  return xpclose_both(xpopen_both(argv, 0), 0);
}

// Run child, writing to_stdin, returning stdout or NULL, pass through stderr
char *xrunread(char *argv[], char *to_stdin)
{
  char *result = 0;
  int pipe[] = {-1, -1}, total = 0, len;
  pid_t pid;

  pid = xpopen_both(argv, pipe);
  if (to_stdin && *to_stdin) writeall(*pipe, to_stdin, strlen(to_stdin));
  close(*pipe);
  for (;;) {
    if (0>=(len = readall(pipe[1], libbuf, sizeof(libbuf)))) break;
    memcpy((result = xrealloc(result, 1+total+len))+total, libbuf, len);
    total += len;
    if (len != sizeof(libbuf)) break;
  }
  if (result) result[total] = 0;
  close(pipe[1]);

  if (xwaitpid(pid)) {
    free(result);

    return 0;
  }

  return result;
}

void xaccess(char *path, int flags)
{
  if (access(path, flags)) perror_exit("Can't access '%s'", path);
}

// Die unless we can delete a file.  (File must exist to be deleted.)
void xunlink(char *path)
{
  if (unlink(path)) perror_exit("unlink '%s'", path);
}

// Die unless we can open/create a file, returning file descriptor.
// The meaning of O_CLOEXEC is reversed (it defaults on, pass it to disable)
// and WARN_ONLY tells us not to exit.
int xcreate_stdio(char *path, int flags, int mode)
{
  int fd = open(path, (flags^O_CLOEXEC)&~WARN_ONLY, mode);

  if (fd == -1) ((flags&WARN_ONLY) ? perror_msg_raw : perror_exit_raw)(path);
  return fd;
}

// Die unless we can open a file, returning file descriptor.
int xopen_stdio(char *path, int flags)
{
  return xcreate_stdio(path, flags, 0);
}

void xpipe(int *pp)
{
  if (pipe(pp)) perror_exit("xpipe");
}

void xclose(int fd)
{
  if (fd != -1 && close(fd)) perror_exit("xclose");
}

int xdup(int fd)
{
  if (fd != -1) {
    fd = dup(fd);
    if (fd == -1) perror_exit("xdup");
  }
  return fd;
}

int xnotstdio(int fd)
{
  if (fd<0) return fd;

  while (fd<3) {
    int fd2 = xdup(fd);

    close(fd);
    xopen_stdio("/dev/null", O_RDWR);
    fd = fd2;
  }

  return fd;
}

void xrename(char *from, char *to)
{
  if (rename(from, to)) perror_exit("rename %s -> %s", from, to);
}

int xtempfile(char *name, char **tempname)
{
  int fd;

  *tempname = xmprintf("%s%s", name, "XXXXXX");
  if(-1 == (fd = mkstemp(*tempname))) perror_exit("no temp file");

  return fd;
}

// Create a file but don't return stdin/stdout/stderr
int xcreate(char *path, int flags, int mode)
{
  return xnotstdio(xcreate_stdio(path, flags, mode));
}

// Open a file descriptor NOT in stdin/stdout/stderr
int xopen(char *path, int flags)
{
  return xnotstdio(xopen_stdio(path, flags));
}

// Open read only, treating "-" as a synonym for stdin, defaulting to warn only
int openro(char *path, int flags)
{
  if (!strcmp(path, "-")) return 0;

  return xopen(path, flags^WARN_ONLY);
}

// Open read only, treating "-" as a synonym for stdin.
int xopenro(char *path)
{
  return openro(path, O_RDONLY|WARN_ONLY);
}

FILE *xfdopen(int fd, char *mode)
{
  FILE *f = fdopen(fd, mode);

  if (!f) perror_exit("xfdopen");

  return f;
}

// Die unless we can open/create a file, returning FILE *.
FILE *xfopen(char *path, char *mode)
{
  FILE *f = fopen(path, mode);
  if (!f) perror_exit("%s", path);
  return f;
}

// Die if there's an error other than EOF.
size_t xread(int fd, void *buf, size_t len)
{
  ssize_t ret = read(fd, buf, len);
  if (ret < 0) perror_exit("xread");

  return ret;
}

void xreadall(int fd, void *buf, size_t len)
{
  if (len != readall(fd, buf, len)) perror_exit("xreadall");
}

// There's no xwriteall(), just xwrite().  When we read, there may or may not
// be more data waiting.  When we write, there is data and it had better go
// somewhere.

void xwrite(int fd, void *buf, size_t len)
{
  // (dialectsh: GNU's words, as seq > /dev/full tells it)
  if (len != writeall(fd, buf, len)) perror_exit("write error");
}

// Die if lseek fails, probably due to being called on a pipe.

off_t xlseek(int fd, off_t offset, int whence)
{
  offset = lseek(fd, offset, whence);
  if (offset<0) perror_exit("lseek");

  return offset;
}

char *xgetcwd(void)
{
  char *buf = getcwd(NULL, 0);
  if (!buf) perror_exit("xgetcwd");

  return buf;
}

void xstat(char *path, struct stat *st)
{
  // dialectsh: GNU's words for the program of this name
  if(stat(path, st)) {
    char *n = toys.which->name;

    if (!strcmp(n, "date")) perror_exit("%s", path);
    if (!strcmp(n, "touch")) perror_exit("failed to get attributes of '%s'", path);
    perror_exit("cannot stat '%s'", path);
  }
}

// Canonicalize path, even to file with one or more missing components at end.
// Returns allocated string for pathname or NULL if doesn't exist. Flags are:
// ABS_PATH:path to last component must exist ABS_FILE: whole path must exist
// ABS_KEEP:keep symlinks in path ABS_LAST: keep symlink at end of path
char *xabspath(char *path, int flags)
{
  struct string_list *todo, *done = 0, *new, **tail;
  int fd, track, len, try = 9999, dirfd = -1, missing = 0;
  char *str;

  // If the last file must exist, path to it must exist.
  if (flags&ABS_FILE) flags |= ABS_PATH;
  // If we don't resolve path's symlinks, don't resolve last symlink.
  if (flags&ABS_KEEP) flags |= ABS_LAST;

  // If this isn't an absolute path, start with cwd. (dialectsh: not with $PWD
  // for ABS_KEEP: GNU's realpath -s and -L name the directory itself, and ..
  // from a linked one is not beside the link)
  if (*path != '/') {
    splitpath(path, splitpath(str = xgetcwd(), &todo));
    free(str);
  } else splitpath(path, &todo);

  // Iterate through path components in todo, prepend processed ones to done.
  while (todo) {
    // break out of endless symlink loops
    if (!try--) {
      errno = ELOOP;
      goto error;
    }

    // Remove . or .. component, tracking dirfd back up tree as necessary
    str = (new = llist_pop(&todo))->str;
    // track dirfd if this component must exist or we're resolving symlinks
    track = ((flags>>!todo) & (ABS_PATH|ABS_KEEP)) ^ ABS_KEEP;
    if (!done && track) dirfd = open("/", O_PATH);
    if (*str=='.' && !str[1+((fd = str[1])=='.')]) {
      free(new);
      if (fd) {
        if (done) free(llist_pop(&done));
        if (missing) missing--;
        else if (track) {
          if (-1 == (fd = openat(dirfd, "..", O_PATH))) goto error;
          close(dirfd);
          dirfd = fd;
        }
      }
      continue;
    }

    // Is this a symlink?
    // dialectsh: below a missing component nothing is looked up (dirfd is
    // still its parent), and a non-directory parent counts as missing (-m)
    if (flags & (ABS_KEEP<<!todo)) len = 0, errno = EINVAL;
    else if (missing) len = 0, errno = ENOENT;
    else {
      // dialectsh: resolve /proc/self before it becomes the leader's pid.
      // The remaining components can come from a symlink such as /dev/fd.
      if (done && !done->next && !strcmp(done->str, "proc") && !strcmp(str, "self")) {
        struct string_list *next = todo;

        while (next && !strcmp(next->str, ".")) next = next->next;
        if (next && (!strcmp(next->str, "fd") || !strcmp(next->str, "cwd")))
          str = "thread-self";
      }
      len = readlinkat(dirfd, str, libbuf, sizeof(libbuf));
    }
    if (len<0 && errno == ENOTDIR && !(flags & ABS_PATH)) errno = ENOENT;
    if (len>4095) goto error;

    // Not a symlink: add to linked list, move dirfd, fail if error
    if (len<1) {
      new->next = done;
      done = new;
      if (errno == ENOENT && !(flags & (ABS_PATH<<!todo))) missing++;
      else if (errno != EINVAL && (flags & (ABS_PATH<<!todo))) goto error;
      else if (track) {
        struct stat st;

        // dialectsh: with -m a file that more components follow is a
        // missing directory, so f/.. is lexical (GNU's realpath -m f/..)
        if (todo && !(flags & ABS_PATH) && !fstatat(dirfd, new->str, &st, 0)
            && !S_ISDIR(st.st_mode)) {
          missing++;
          continue;
        }
        if (-1 == (fd = openat(dirfd, new->str, O_PATH))) goto error;
        close(dirfd);
        dirfd = fd;
      }
      continue;
    }

    // dialectsh: with -m a symlink that loops is kept as it is, as a missing
    // entry (GNU's realpath -m loop)
    if (!(flags & ABS_PATH)) {
      struct stat st;

      if (fstatat(dirfd, new->str, &st, 0) && errno == ELOOP) {
        new->next = done;
        done = new;
        missing++;
        continue;
      }
    }

    // If this symlink is to an absolute path, discard existing resolved path
    libbuf[len] = 0;
    if (*libbuf == '/') {
      llist_traverse(done, free);
      done = 0;
      close(dirfd);
      dirfd = -1;
    }
    free(new);

    // prepend components of new path. Note symlink to "/" will leave new = NULL
    tail = splitpath(libbuf, &new);

    // symlink to "/" will return null and leave tail alone
    if (new) {
      *tail = todo;
      todo = new;
    }
  }
  xclose(dirfd);

  // At this point done has the path, in reverse order. Reverse list
  // (into todo) while calculating buffer length.
  try = 2;
  while (done) {
    struct string_list *temp = llist_pop(&done);

    if (todo) try++;
    try += strlen(temp->str);
    temp->next = todo;
    todo = temp;
  }

  // Assemble return buffer
  *(str = xmalloc(try)) = '/';
  str[try = 1] = 0;
  while (todo) {
    if (try>1) str[try++] = '/';
    try = stpcpy(str+try, todo->str) - str;
    free(llist_pop(&todo));
  }

  return str;

error:
  xclose(dirfd);
  llist_traverse(todo, free);
  llist_traverse(done, free);

  return 0;
}

void xchdir(char *path)
{
  if (chdir(path)) perror_exit("chdir '%s'", path);
}

void xchroot(char *path)
{
  if (chroot(path)) error_exit("chroot '%s'", path);
  xchdir("/");
}

struct passwd *xgetpwuid(uid_t uid)
{
  struct passwd *pwd = getpwuid(uid);
  if (!pwd) error_exit("bad uid %ld", (long)uid);
  return pwd;
}

struct group *xgetgrgid(gid_t gid)
{
  struct group *group = getgrgid(gid);

  if (!group) perror_exit("gid %ld", (long)gid);
  return group;
}

unsigned xgetuid(char *name)
{
  struct passwd *up = getpwnam(name);
  char *s = 0;
  long uid;

  if (up) return up->pw_uid;

  uid = estrtol(name, &s, 10);
  if (!errno && s && !*s && uid>=0 && uid<=UINT_MAX) return uid;

  // dialectsh: GNU's words
  if (!strcmp(toys.which->name, "id")) error_exit("'%s': no such user", name);
  error_exit("invalid user: '%s'", name);
}

unsigned xgetgid(char *name)
{
  struct group *gr = getgrnam(name);
  char *s = 0;
  long gid;

  if (gr) return gr->gr_gid;

  gid = estrtol(name, &s, 10);
  if (!errno && s && !*s && gid>=0 && gid<=UINT_MAX) return gid;

  error_exit("invalid group: '%s'", name);
}

struct passwd *xgetpwnam(char *name)
{
  struct passwd *up = getpwnam(name);

  if (!up) perror_exit("user '%s'", name);
  return up;
}

struct group *xgetgrnam(char *name)
{
  struct group *gr = getgrnam(name);

  if (!gr) perror_exit("group '%s'", name);
  return gr;
}

// setuid() can fail (for example, too many processes belonging to that user),
// which opens a security hole if the process continues as the original user.

void xsetuser(struct passwd *pwd)
{
  if (initgroups(pwd->pw_name, pwd->pw_gid) || setgid(pwd->pw_gid)
      || setuid(pwd->pw_uid)) perror_exit("xsetuser '%s'", pwd->pw_name);
}

// This can return null (meaning file not found).  It just won't return null
// for memory allocation reasons.
char *xreadlinkat(int dir, char *name)
{
  int len, size = 0;
  char *buf = 0;

  // Grow by 64 byte chunks until it's big enough.
  for(;;) {
    size +=64;
    buf = xrealloc(buf, size);
    len = readlinkat(dir, name, buf, size);

    if (len<0) {
      free(buf);
      return 0;
    }
    if (len<size) {
      buf[len]=0;
      return buf;
    }
  }
}

char *xreadlink(char *name)
{
  return xreadlinkat(AT_FDCWD, name);
}


char *xreadfile(char *name, char *buf, off_t len)
{
  if (!(buf = readfile(name, buf, len))) perror_exit("Bad '%s'", name);

  return buf;
}

// The data argument to ioctl() is actually long, but it's usually used as
// a pointer. If you need to feed in a number, do (void *)(long) typecast.
int xioctl(int fd, int request, void *data)
{
  int rc;

  errno = 0;
  rc = ioctl(fd, request, data);
  if (rc == -1 && errno) perror_exit("ioctl %x", request);

  return rc;
}

// Open a /var/run/NAME.pid file, dying if we can't write it or if it currently
// exists and is this executable.
void xpidfile(char *name)
{
  char pidfile[256], spid[32];
  int i, fd;
  pid_t pid;

  sprintf(pidfile, "/var/run/%s.pid", name);
  // Try three times to open the sucker.
  for (i=0; i<3; i++) {
    fd = open(pidfile, O_CREAT|O_EXCL|O_WRONLY, 0644);
    if (fd != -1) break;

    // If it already existed, read it.  Loop for race condition.
    fd = open(pidfile, O_RDONLY);
    if (fd == -1) continue;

    // Is the old program still there?
    spid[xread(fd, spid, sizeof(spid)-1)] = 0;
    close(fd);
    pid = atoi(spid);
    if (pid < 1 || (kill(pid, 0) && errno == ESRCH)) unlink(pidfile);

    // An else with more sanity checking might be nice here.
  }

  if (i == 3) error_exit("xpidfile %s", name);

  xwrite(fd, spid, sprintf(spid, "%ld\n", (long)getpid()));
  close(fd);
}

// error_exit if we couldn't copy all bytes
long long xsendfile_len(int in, int out, long long bytes)
{
  long long len = sendfile_len(in, out, bytes, 0);

  if (len == -2) perror_exit("read error");
  if (len == -1 || (bytes != -1 && bytes != len)) {
    // a lost write to stdout other than a closed pipe is an error (dialectsh: cat FILE >&- or >/dev/full succeeded)
    if (out == 1 && len<0) {
      if (errno != EPIPE && !toys.exitval) {
        perror_msg("write error");
        toys.exitval = 1;
      }
      xexit();
    }
    perror_exit("short %s", (len<0) ? "write" : "read");
  }

  return len;
}

// warn and pad with zeroes if we couldn't copy all bytes
void xsendfile_pad(int in, int out, long long len)
{
  len -= xsendfile_len(in, out, len);
  if (len) {
    perror_msg("short read");
    memset(libbuf, 0, sizeof(libbuf));
    while (len) {
      int i = len>sizeof(libbuf) ? sizeof(libbuf) : len;

      xwrite(out, libbuf, i);
      len -= i;
    }
  }
}

// copy all of in to out
long long xsendfile(int in, int out)
{
  return xsendfile_len(in, out, -1);
}

double xstrtod(char *s)
{
  char *end;
  double d;

  errno = 0;
  d = strtod(s, &end);
  if (end == s || *end) help_exit("invalid floating point argument: '%s'", s);
  if (errno) perror_exit("strtod %s", s);

  return d;
}

// parse fractional seconds with optional s/m/h/d suffix
long xparsetime(char *arg, long zeroes, long *fraction)
{
  long l, fr = 0, mask = 1;
  char *end;

  // (dialectsh: GNU's words)
  if (*arg != '.' && !isdigit(*arg)) help_exit("invalid time interval '%s'", arg);
  l = strtoul(arg, &end, 10);
  if (*end == '.') {
    end++;
    while (zeroes--) {
      fr *= 10;
      mask *= 10;
      if (isdigit(*end)) fr += *end++-'0';
    }
    while (isdigit(*end)) end++;
  }

  // Parse suffix
  if (*end) {
    int ismhd[]={1,60,3600,86400}, i = stridx("smhd", *end);

    if (i == -1 || *(end+1)) help_exit("invalid time interval '%s'", arg);
    l *= ismhd[i];
    fr *= ismhd[i];
    l += fr/mask;
    fr %= mask;
  }
  if (fraction) *fraction = fr;

  return l;
}

long long xparsemillitime(char *arg)
{
  long l, ll;

  l = xparsetime(arg, 3, &ll);

  return (l*1000LL)+ll;
}

void xparsetimespec(char *arg, struct timespec *ts)
{
  ts->tv_sec = xparsetime(arg, 9, &ts->tv_nsec);
}


// Compile a regular expression into a regex_t
void xregcomp(regex_t *preg, char *regex, int cflags)
{
  int rc;

  // BSD regex implementations don't support the empty regex (which isn't
  // allowed in the POSIX grammar), but glibc does. Fake it for BSD.
  if (!*regex) {
    regex = "()";
    cflags |= REG_EXTENDED;
  }

  if ((rc = regcomp(preg, regex, cflags))) {
    regerror(rc, preg, libbuf, sizeof(libbuf));
    error_exit("bad regex '%s': %s", regex, libbuf);
  }
}

char *xtzset(char *new)
{
  char *old = getenv("TZ");

  if (old) old = xstrdup(old);
  if (new ? setenv("TZ", new, 1) : unsetenv("TZ")) perror_exit("setenv");
  tzset();

  return old;
}

// Set a signal handler
void xsignal_flags(int signal, void *handler, int flags)
{
  struct sigaction *sa = (void *)libbuf;

  memset(sa, 0, sizeof(struct sigaction));
  sa->sa_handler = handler;
  sa->sa_flags = flags;

  if (sigaction(signal, sa, 0)) perror_exit("xsignal %d", signal);
}

void xsignal(int signal, void *handler)
{
  xsignal_flags(signal, handler, 0);
}


// (dialectsh: the days of tm's month, so that Feb 29 2026 is refused as GNU does)
static int xvali_mdays(struct tm *tm)
{
  long long y = tm->tm_year+1900LL;

  if (tm->tm_mon == 1) return 28+((!(y%4) && (y%100)) || !(y%400));
  return 31-(tm->tm_mon == 3 || tm->tm_mon == 5 || tm->tm_mon == 8 || tm->tm_mon == 10);
}

time_t xvali_date(struct tm *tm, char *str)
{
  time_t t;

  // (dialectsh: a local time that does not exist, in the gap of a change to
  // summer time, is refused as GNU date does, not moved by mktime; mktime's -1
  // is a second before 1970 when it set tm_wday)
  int hour = tm ? tm->tm_hour : 0, leapsec = tm && tm->tm_sec == 60;

  if (tm && (unsigned)tm->tm_sec<=60 && (unsigned)tm->tm_min<=59
     && (unsigned)tm->tm_hour<=23 && tm->tm_mday && (unsigned)tm->tm_mday<=31
     && (unsigned)tm->tm_mon<=11 && tm->tm_mday<=xvali_mdays(tm)
     && (tm->tm_wday = -1, t = mktime(tm), tm->tm_wday != -1)
     && (leapsec || tm->tm_hour == hour)) return t;

  error_exit(strcmp(toys.which->name, "touch") ? "invalid date '%s'" : "invalid date format '%s'", str);
}

// (dialectsh: relative items as GNU date reads them: "+1 day", "2 weeks ago",
// "next monday", "tomorrow", "10:00"; written from the documented behaviour)
// (fmttime: the date string's format already gave a time of day, so a second
// one is refused, as GNU date refuses "10:00 12:00")
struct relitems {
  long long y, mo, d, secs;
  int items, hastime, h, mi, sec, haswd, wd, wdord, fmttime;
};

static const char *const units[] = {"year", "month", "fortnight", "week", "day",
  "hour", "minute", "min", "second", "sec"};

// Is the word at p (any case, a plural too) one of units[]?
static int rel_unit(char *p)
{
  int j, k;

  for (k = 0; isalpha((unsigned char)p[k]); k++);
  if (k>1 && tolower((unsigned char)p[k-1]) == 's') k--;
  for (j = 0; j<ARRAY_LEN(units); j++)
    if (strlen(units[j]) == k && !strncasecmp(p, units[j], k)) return 1;

  return 0;
}

// Parse relative items from p to its end: 1 when all of it read, else 0.
static int parse_rel(char *p, struct relitems *r)
{
  static const int ufield[] = {0, 1, 2, 2, 2, 3, 3, 3, 3, 3},
    umul[] = {1, 1, 14, 7, 1, 3600, 60, 60, 1, 1};
  static const char *const days[] = {"sunday", "monday", "tuesday", "wednesday",
    "thursday", "friday", "saturday"};
  long long *field[4] = {&r->y, &r->mo, &r->d, &r->secs}, *last = 0, lastv = 0;
  int ord = 0, hasord = 0, wdcomma = 0;

  for (;;) {
    long long n = 1;
    int hasnum = 0, j, k;
    char w[16];

    // a comma only after a weekday name ("monday, 10:00"), as in GNU date
    while (isspace(*p)) p++;
    if (*p == ',') {
      if (!wdcomma) return 0;
      for (p++; isspace(*p);) p++;
    }
    wdcomma = 0;
    if (!*p) return !hasord;
    if (*p == '+' || *p == '-' || isdigit(*p)) {
      int neg = *p == '-', sign = !isdigit(*p);

      if (sign) for (p++; isspace(*p);) p++;
      // (dialectsh: a sign before a unit alone is one of it: "+ day")
      if (sign && isalpha(*p) && rel_unit(p) && !hasord) {
        ord = neg ? -1 : 1, hasord = 1;
        continue;
      }
      if (!isdigit(*p) || hasord) return 0;
      // (dialectsh: every digit counts, "1970-01-01 UTC 1735000000 seconds"
      // is a common form; a number that does not fit is an invalid date)
      for (n = 0; isdigit(*p); p++)
        if (__builtin_mul_overflow(n, 10, &n)
            || __builtin_add_overflow(n, *p-'0', &n)) return 0;
      if (*p == ':' && !sign) {
        unsigned hh = n, mm = 0, ss = 0, len = 0;

        if (1 > sscanf(p, ":%2u%n", &mm, &len) || !len) return 0;
        p += len, len = 0;
        if (*p == ':' && (1 > sscanf(p, ":%2u%n", &ss, &len) || !len)) return 0;
        p += len;
        if (n > 23 || mm > 59 || ss > 60 || r->hastime || r->fmttime) return 0;
        r->hastime = 1, r->h = hh, r->mi = mm, r->sec = ss, r->items++;
        last = 0;
        continue;
      }
      if (neg) n = -n;
      hasnum = 1;
      while (isspace(*p)) p++;
    }
    for (k = 0; isalpha(*p); p++) if (k < 15) w[k++] = tolower(*p);
    w[k] = 0;
    if (*p == '.') p++;
    if (!k) return 0;
    if (!hasnum && !hasord) {
      if (!strcmp(w, "ago")) {
        if (!last) return 0;
        *last -= lastv;
        if (__builtin_sub_overflow(*last, lastv, last)) return 0;
        last = 0;
        continue;
      }
      j = !strcmp(w, "next") ? 1 : !strcmp(w, "last") ? -1 :
        !strcmp(w, "this") ? 0 : 2;
      // (dialectsh: GNU's ordinal words, first to twelfth; "second" is the unit)
      if (j == 2) {
        static const char *const ords[] = {"first", "", "third", "fourth",
          "fifth", "sixth", "seventh", "eighth", "ninth", "tenth", "eleventh",
          "twelfth"};

        int o;

        for (o = 0; o<ARRAY_LEN(ords); o++) if (*ords[o] && !strcmp(w, ords[o])) {
          j = o+1;
          break;
        }
      }
      if (j != 2) {
        ord = j, hasord = 1;
        continue;
      }
      j = !strcmp(w, "tomorrow") ? 1 : !strcmp(w, "yesterday") ? -1 :
        (!strcmp(w, "today") || !strcmp(w, "now")) ? 0 : 2;
      if (j != 2) {
        r->d += j, r->items++;
        last = 0;
        continue;
      }
    }
    if (hasord) n = ord;
    for (j = 0; j<ARRAY_LEN(units); j++) {
      if (!strcmp(w, units[j])) break;
      if (k>1 && w[k-1]=='s' && strlen(units[j])==k-1 && !strncmp(w, units[j], k-1))
        break;
    }
    if (j<ARRAY_LEN(units)) {
      last = field[ufield[j]];
      if (__builtin_mul_overflow(n, umul[j], &lastv)
          || __builtin_add_overflow(*last, lastv, last)) return 0;
      r->items++, hasord = 0;
      continue;
    }
    if (hasnum || k < 3) return 0;
    for (j = 0; j<7; j++) if (!strncmp(w, days[j], k) && k <= strlen(days[j])) break;
    if (j == 7 || r->haswd) return 0;
    r->haswd = 1, r->wd = j, r->wdord = hasord ? ord : 0, r->items++;
    hasord = 0, last = 0, wdcomma = 1;
  }
}


// (dialectsh: a zone in a date string, read here the same with every C library:
// strptime's %Z skips any word on glibc and fails on musl. Read: UTC, GMT, UT
// and Z; +H[H][:M[M]] or +HHMM; a name the zone in TZ gives that date and time,
// standard or summer, which also picks that side of a repeated hour and then
// holds as a fixed offset (as GNU date: "12:00 EST +1 month" stays -0500); the
// US names of RFC 5322 4.3 (EST EDT CST CDT MST MDT PST PDT), which are fixed
// offsets. A name of the zone that its clock does not show then (EST or EDT in
// the gap of the change to summer time, EST in July) is no zone there, as in
// GNU date.
// *pp moves past it. 0: no zone there, -1: not a zone that fits, 1: the offset
// *off in seconds east of UTC. nametz, when not 0, is
// a second zone whose names are read too, as the offset they give that date:
// the user's zone for date -u, which reads times without a zone as UTC.)
static int zone_read(char **pp, struct tm *tm, char *str, long *off,
  char *nametz);
static char *zone_end(char *p);

// (dialectsh: a fixed standard time zone name may be followed by an offset
// from it, as GNU date reads "UTC+2" or "EST -1:30"; "+2 hours" after it is a
// relative item. Returns 1, the zone found.)
static int zone_adjust(char **pp, struct tm *tm, char *str, long *off)
{
  char *p = *pp+strspn(*pp, " "), *q;
  long o;

  if (*p != '+' && *p != '-') return 1;
  q = zone_end(p);
  if (q == p+1 || rel_unit(q+strspn(q, " "))) return 1;
  if (zone_read(&p, tm, str, &o, 0) == 1) {
    *off += o;
    *pp = p;
  }

  return 1;
}

static int zone_read(char **pp, struct tm *tm, char *str, long *off,
  char *nametz)
{
  static const char rfc[] = "ESTEDTCSTCDTMSTMDTPSTPDT";
  unsigned uu[3] = {0}, n = 0, nn = 0;
  char *p = *pp, sign;
  int k, i;

  for (k = 0; isalpha(p[k]); k++);
  if (k) {
    *off = 0;
    *pp = p+k;
    if ((k == 1 && toupper(*p) == 'Z') || (k == 2 && !strncasecmp(p, "UT", 2))
        || (k == 3 && (!strncasecmp(p, "UTC", 3) || !strncasecmp(p, "GMT", 3))))
      return zone_adjust(pp, tm, str, off);
    for (i = 0; i<2; i++) {
      struct tm c = *tm;

      c.tm_isdst = i;
      if (mktime(&c) != -1 && c.tm_zone && strlen(c.tm_zone) == k
          && !strncasecmp(c.tm_zone, p, k)) {
        if (c.tm_hour != tm->tm_hour || c.tm_min != tm->tm_min) return -1;
        *off = c.tm_gmtoff;
        return 1;
      }
    }
    // a name the zone has a day before or after, or in the other half of
    // that year (EST in July in New York), but not at this time: GNU date
    // reads the local zone's names before its fixed ones, so refuses it
    for (i = 0; i<4; i++) {
      struct tm c = *tm;

      c.tm_isdst = -1;
      if (i<2) c.tm_mday += 2*i-1;
      else c.tm_mon = 6*(i-2), c.tm_mday = 1, c.tm_hour = 12;
      if (mktime(&c) != -1 && c.tm_zone && strlen(c.tm_zone) == k
          && !strncasecmp(c.tm_zone, p, k)) return -1;
    }
    // the fixed names before those of nametz, which agree with them when
    // both know a name: EST is then -0500 all year with date -u, an offset
    // may follow it ("EST+1") in winter too, as in GNU date
    for (i = 0; k == 3 && i<8; i++) if (!strncasecmp(p, rfc+3*i, 3)) {
      *off = 3600L*((i&1)-5-i/2);
      return (i&1) ? 1 : zone_adjust(pp, tm, str, off);
    }
    for (i = 0; nametz && i<2; i++) {
      struct tm c = *tm;

      c.tm_isdst = i;
      if (tz_mktime(nametz, &c) != -1 && c.tm_zone && strlen(c.tm_zone) == k
          && !strncasecmp(c.tm_zone, p, k) && c.tm_hour == tm->tm_hour
          && c.tm_min == tm->tm_min) {
        *off = c.tm_gmtoff;
        return 1;
      }
    }
    *pp = p;
    return 0;
  }
  if (*p != '+' && *p != '-') return 0;
  sign = *p++;
  p += strspn(p, " ");
  if (!isdigit(*p)) return -1;
  // (dialectsh: H, HH, HMM, HHMM or H[H]:M[M], as GNU date: no seconds, and
  // no minutes after HHMM)
  sscanf(p, "%9u%n : %9u%n", uu,&n,uu+1,&nn);
  if (n>2) {
    if (nn>n) xvali_date(0, str);
    uu[1] += uu[0]%100;
    uu[0] /= 100;
  }
  if (n>nn) nn = n;
  // Reject an invalid offset before a shorter date format can
  // reinterpret the clock and signed number as relative items.
  if (isdigit(p[nn]) || p[nn+strspn(p+nn, " ")]==':'
      || 3600ULL*uu[0]+60ULL*uu[1]>24*3600)
    xvali_date(0, str);
  *off = (sign == '-' ? -1 : 1)*(3600L*uu[0]+60L*uu[1]+uu[2]);
  *pp = p+nn;

  return 1;
}

// Where zone_read would stop: a word, or a sign and digits.
static char *zone_end(char *p)
{
  if (isalpha(*p)) while (isalpha(*p)) p++;
  else if (*p == '+' || *p == '-') {
    for (p++; *p == ' ';) p++;
    while (isdigit(*p) || *p == ':') p++;
  }

  return p;
}

// (dialectsh: the forms of GNU date that the formats below do not cover,
// rewritten into ones they do; written from GNU's documentation of date
// input: a comment in parentheses is a space; "10am", "10:30 pm" are 10:00
// and 22:30; a two-digit year "24-02-28" is 2024 (69-99: 19xx); an ISO hour
// with an offset, "2026-01-10T10+02", is 10:00 (alone GNU refuses it); relative items before a calendar date,
// "yesterday 2024-02-28" or "1 day 2024-02-28", count from that date, so they
// go after it. Returns an allocated string.)
static int parse_rel(char *p, struct relitems *r);

static int date_isdate(char *p)
{
  static const char *const mon[] = {"jan", "feb", "mar", "apr", "may", "jun",
    "jul", "aug", "sep", "oct", "nov", "dec"};
  int i, n = strspn(p, "0123456789");

  if (n == 8 && (!p[8] || isspace(p[8]))) return 1;
  if (n && (p[n] == '-' || p[n] == '/')) return 1;
  for (i = 0; i<12; i++) if (!strncasecmp(p, mon[i], 3)) return 1;

  return 0;
}

static char *date_prep(char *str)
{
  char *s = xmalloc(strlen(str)*2+8), *o = s, *p = str, *q;
  int depth = 0;

  // comments, and am/pm after a clock time
  while (*p) {
    if (*p == '(') depth++;
    if (depth) {
      if (*p++ == ')') depth--;
      if (!depth) *o++ = ' ';
      continue;
    }
    if (isdigit(*p) && (p == str || !isalnum(p[-1]))) {
      unsigned h, m = 0, sec = 0, n = 0, k = 0, x = 0;
      char *e;

      if (sscanf(p, "%2u%n:%2u%n:%2u%n", &h, &n, &m, &k, &sec, &x) >= 1) {
        e = p+(x ? x : k ? k : n);
        if (!isdigit(*e)) {
          char *f = e+strspn(e, " ");
          int pm = -1;

          if (!strncasecmp(f, "am", 2) || !strncasecmp(f, "a.m.", 4)) pm = 0;
          else if (!strncasecmp(f, "pm", 2) || !strncasecmp(f, "p.m.", 4)) pm = 1;
          if (pm >= 0 && h >= 1 && h <= 12 && !isalpha(f[f[1] == '.' ? 4 : 2])) {
            h = h%12+12*pm;
            o += sprintf(o, x ? "%02u:%02u:%02u" : "%02u:%02u", h, m, sec);
            p = f+(f[1] == '.' ? 4 : 2);
            continue;
          }
        }
      }
    }
    *o++ = *p++;
  }
  *o = 0;

  // a two-digit year at the start, and an ISO hour without minutes
  p = s+strspn(s, " ");
  if (isdigit(p[0]) && isdigit(p[1]) && p[2] == '-' && isdigit(p[3])) {
    memmove(p+2, p, strlen(p)+1);
    p[0] = (p[2] >= '7' || (p[2] == '6' && p[3] == '9')) ? '1' : '2';
    p[1] = p[0] == '1' ? '9' : '0';
  }
  if ((q = strchr(p, 'T')) && q > p && isdigit(q[-1]) && isdigit(q[1])
      && isdigit(q[2]) && (q[3] == '+' || q[3] == '-') && isdigit(q[4])) {
    memmove(q+6, q+3, strlen(q+3)+1);
    memcpy(q+3, ":00", 3);
  }

  // relative items before a calendar date
  for (q = p; *q;) {
    struct relitems r;
    char c, *rest;

    q += strcspn(q, " ");
    if (!*q) break;
    rest = q+strspn(q, " ");
    if (!date_isdate(rest)) {
      q = rest;
      continue;
    }
    c = *q;
    *q = 0;
    memset(&r, 0, sizeof(r));
    // (a weekday before a month name is date(1)'s own output: left alone)
    if (!strchr(p, ':') && parse_rel(p, &r) && r.items
        && !(r.haswd && r.items == 1 && !isdigit(*rest))) {
      char *t = xmprintf("%s %s", rest, p);

      free(s);
      return t;
    }
    *q = c;
    q = rest;
  }

  return s;
}

// (dialectsh: mktime for a date that relative items moved; -1 is a second
// before 1970 when it set tm_wday, else str is an invalid date)
static time_t rel_mktime(struct tm *tm, char *str)
{
  time_t t;

  tm->tm_isdst = tm->tm_wday = -1;
  if ((t = mktime(tm)) == -1 && tm->tm_wday == -1) xvali_date(0, str);

  return t;
}

// (dialectsh: does the run of digits at s have the length of a format that
// starts with one, "%m%d%H%M" or "%Y%m%d %H%M"? strptime takes one digit for a
// field when two are too many, so "99999999999 days" was September 9 09:09 and
// 9999999 days. The blank in a format matches none too: "202612241030". A
// number before a unit is never a date)
static int date_digits(char *format, char *s)
{
  int len = 0, n = strspn(s, "0123456789");

  while (*format == '%') {
    len += (format[1] == 'Y') ? 4 : 2;
    format += 2;
    if (*format == ' ' && n>len) format++;
  }

  return len<8 || (*format && *format != ' ')
    || (n == len && !rel_unit(s+n+strspn(s+n, " ")));
}

// Parse date string (relative to current *t). Sets time_t and nanoseconds.
void xparsedate(char *str, time_t *t, unsigned *nano, int endian)
{
  xparsedate_tz(str, t, nano, endian, 0);
}

// (dialectsh: xparsedate that also reads the zone names of nametz, a TZ value
// with ":" for the default zone; date -u passes the zone it replaced by UTC)
void xparsedate_tz(char *str, time_t *t, unsigned *nano, int endian,
  char *nametz)
{
  struct tm tm;
  struct relitems rel;
  time_t now = *t;
  int len = 0, i = 0, tzchanged = 0, found = 0, hasdate = 0, zr;
  long long ll;
  long off;
  // Formats with seconds come first. Posix can't agree on whether 12 digits
  // has year before (touch -t) or year after (date), so support both.
  // (dialectsh: then the forms GNU date also reads: openssl's notAfter, RFC 2822,
  // "Mar 10 2026", "10 Mar", "03/10/2026" or "03/10/26" (month first),
  // "2026/03/10", "20260310")
  char *s = str, *prep, *p, *oldtz = 0, *zp, *z, fb[32], *formats[] = {"%Y-%m-%d %T", "%Y-%m-%dT%T",
    "%a %b %e %H:%M:%S %Z %Y", // date(1) output format in POSIX/C locale.
    "%H:%M:%S", "%Y-%m-%d %H:%M", "%Y-%m-%d", "%H:%M", "%m%d%H%M",
    endian ? "%m%d%H%M%y" : "%y%m%d%H%M",
    endian ? "%m%d%H%M%C%y" : "%C%y%m%d%H%M",
    "%Y-%m-%dT%H:%M", "%b %e %H:%M:%S %Y", "%a, %d %b %Y %T",
    "%a %d %b %Y %T", "%d %b %Y %T", "%a, %d %b %Y %H:%M", "%d %b %Y %H:%M",
    "%b %d, %Y %T", "%b %d, %Y %H:%M", "%b %d %Y %T", "%b %d %Y %H:%M",
    "%b %d, %Y", "%b %d %Y", "%d %b %Y", "%b %d", "%d %b",
    "%d-%b-%Y %T", "%d-%b-%Y %H:%M", "%d-%b-%Y", "%Y%m%d %H%M",
    "%m/%d/%y %T", "%m/%d/%Y %T", "%m/%d/%y %H:%M", "%m/%d/%Y %H:%M",
    "%m/%d/%y", "%m/%d/%Y",
    "%Y/%m/%d %T", "%Y/%m/%d %H:%M", "%Y/%m/%d", "%Y%m%d",
    "%a %b %e %H:%M:%S %Y"}; // (dialectsh: asctime, local time)

  *nano = 0;
  // (dialectsh: *t may be the time of a file, touch -r FILE -d DATE. GNU touch
  // refuses every date then when its year does not fit an int)
  if (!localtime_r(&now, &tm)) xvali_date(0, str);
  s = prep = date_prep(str);

  // Parse @UNIXTIME[.FRACTION] (dialectsh: blanks around it, as GNU)
  s += strspn(s, " \t");
  errno = 0;
  if (1 == sscanf(s, "@%lld%n", &ll, &len)) {
    if (errno == ERANGE) xvali_date(0, str);
    if (*(s+=len)=='.') for (len = 0, s++; len<9; len++) {
      *nano *= 10;
      if (isdigit(*s)) *nano += *s++-'0';
    }
    // Can't be sure t is 64 bit (yet) for %lld above
    *t = ll;
    // (dialectsh: before 1970 the fraction counts back too: @-1.5 is -2 + .5)
    if (strchr(str, '-') && *nano) {
      if (__builtin_sub_overflow(*t, 1, t)) xvali_date(0, str);
      *nano = 1000000000-*nano;
    }
    s += strspn(s, " \t");
    if (!*s) {
      free(prep);
      return;
    }
    xvali_date(0, str);
  }

  // Try each format
  for (i = 0; i<ARRAY_LEN(formats); i++) {
    // (dialectsh: for date -d, eight digits are YYYYMMDD as in GNU date, not
    // the MMDDhhmm of setting the clock)
    if (endian == 2 && i>=7 && i<=9 && strspn(s, "0123456789") == 8) continue;
    if (!date_digits(formats[i], s)) continue;
    // (dialectsh: a zone read for a format that then failed is dropped again)
    if (tzchanged) {
      if (oldtz) setenv("TZ", oldtz, 1);
      else unsetenv("TZ");
    }
    localtime_r(&now, &tm);
    tm.tm_hour = tm.tm_min = tm.tm_sec = 0;
    // (dialectsh: no side of a repeated hour preferred, for touch too: its
    // endian 0 asked for standard time, which GNU touch does not)
    tm.tm_isdst = -1;
    *nano = 0;
    memset(&rel, 0, sizeof(rel));

    // (dialectsh: the zone in date(1)'s output is read by zone_read, after the
    // year, not by strptime's %Z)
    zp = 0;
    if ((z = strstr(formats[i], " %Z"))) {
      snprintf(fb, sizeof(fb), "%.*s", (int)(z-formats[i]), formats[i]);
      if ((p = strptime(s, fb, &tm))) {
        while (isspace(*p)) p++;
        zp = p;
        p = zone_end(p);
        p = (p == zp || !isspace(*p)) ? 0 : strptime(p, z+3, &tm);
      }
    } else p = strptime(s, formats[i], &tm);
    if (p) {
      // Handle optional fractional seconds.
      if (*p == '.') {
        p++;
        // If format didn't already specify seconds, grab seconds
        if (!strstr(formats[i], "%S") && !strstr(formats[i], "%T")) {
          len = 0;
          sscanf(p, "%2u%n", &tm.tm_sec, &len);
          p += len;
        }
        // nanoseconds
        for (len = 0; len<9; len++) {
          *nano *= 10;
          if (isdigit(*p)) *nano += *p++-'0';
        }
      }

      // (dialectsh: relative items, read before a zone so that "+1 day" after a
      // date is no offset; after a time GNU date reads "+1" as the zone UTC+1)
      if (!strstr(formats[i], "%H") && !strstr(formats[i], "%T")
          && parse_rel(p, &rel)) {
        found = 1;
        break;
      }
      memset(&rel, 0, sizeof(rel));

      // Handle optional Z or +HH[[:]MM] timezone (dialectsh: or a zone name,
      // and the zone inside date(1)'s output; zone_read says which)
      while (isspace(*p)) p++;
      if (zp) {
        z = zone_end(zp);
        if ((zr = zone_read(&zp, &tm, str, &off, nametz)) < 1 || zp != z) continue;
      // (a signed number after a date without a time is no zone: GNU
      // refuses "2024-02-28 +1")
      } else if (!strstr(formats[i], "%H") && !strstr(formats[i], "%T")
          && (*p == '+' || *p == '-')) continue;
      else if ((zr = zone_read(&p, &tm, str, &off, nametz)) < 0) continue;
      if (zr) {
        if (!tzchanged) {
          oldtz = getenv("TZ");
          if (oldtz) oldtz = xstrdup(oldtz);
          tzchanged = 1;
        }
        // flip sign because POSIX UTC offsets are backwards
        if (!off) strcpy(libbuf, "UTC0");
        else sprintf(libbuf, "UTC%c%02ld:%02ld:%02ld", "+-"[off>0],
          labs(off)/3600, labs(off)/60%60, labs(off)%60);
        setenv("TZ", libbuf, 1);
      }

      rel.fmttime = strstr(formats[i], "%H") || strstr(formats[i], "%T");
      if (parse_rel(p, &rel)) {
        found = 1;
        break;
      }
    }
  }

  // A calendar date takes precedence over a weekday item, even next/last.
  // A format with only a time still lets the weekday select the date.
  if (found) hasdate = strstr(formats[i], "%d") || strstr(formats[i], "%e");

  // (dialectsh: only relative items: from now, keeping the time of day; a
  // weekday alone means its midnight)
  if (!found) {
    if (tzchanged) {
      if (oldtz) setenv("TZ", oldtz, 1);
      else unsetenv("TZ");
    }
    localtime_r(&now, &tm);
    tm.tm_isdst = -1;
    *nano = 0;
    memset(&rel, 0, sizeof(rel));
    if (parse_rel(s, &rel) && rel.items) {
      found = 1;
      if (rel.haswd && !rel.hastime) tm.tm_hour = tm.tm_min = tm.tm_sec = 0;
    }
  }
  if (found && rel.hastime) {
    tm.tm_hour = rel.h;
    tm.tm_min = rel.mi;
    tm.tm_sec = rel.sec;
  }

  // Sanity check field ranges
  *t = xvali_date(found ? &tm : 0, str);

  // (dialectsh: years, months and days move the calendar date, a weekday with
  // no calendar date selects the day, hours to seconds the time itself)
  if (rel.y || rel.mo || rel.d) {
    if (__builtin_add_overflow(tm.tm_year, rel.y, &tm.tm_year)
        || __builtin_add_overflow(tm.tm_mon, rel.mo, &tm.tm_mon)
        || __builtin_add_overflow(tm.tm_mday, rel.d, &tm.tm_mday))
      xvali_date(0, str);
    *t = rel_mktime(&tm, str);
  }
  if (rel.haswd && !hasdate) {
    tm.tm_mday += (rel.wd-tm.tm_wday+7)%7
      + 7*(rel.wdord-(rel.wdord>0 && tm.tm_wday!=rel.wd));
    *t = rel_mktime(&tm, str);
  }
  if (__builtin_add_overflow(*t, rel.secs, t)) xvali_date(0, str);

  // (dialectsh: an unset TZ is unset again, so that the date shows in local time)
  if (oldtz) setenv("TZ", oldtz, 1);
  else if (tzchanged) unsetenv("TZ");
  free(oldtz);
  free(prep);
}

// Return line of text from file.
char *xgetdelim(FILE *fp, int delim)
{
  char *new = 0;
  size_t len = 0;
  long ll;

  errno = 0;
  if (1>(ll = getdelim(&new, &len, delim, fp))) {
    // (dialectsh: a read error only when the stream says so; Bionic's stdio
    // leaves ENOTTY at a clean end of /dev/null)
    if (ferror(fp) && errno != EINTR) perror_msg("getline");
    free(new);
    new = 0;
  }

  return new;
}

// Return line of text from file. Strips trailing newline (if any).
char *xgetline(FILE *fp)
{
  return chomp(xgetdelim(fp, '\n'));
}

time_t xmktime(struct tm *tm, int utc)
{
  char *old_tz = utc ? xtzset("UTC0") : 0;
  time_t result;

  if ((result = mktime(tm)) < 0) error_exit("mktime");
  if (utc) {
    free(xtzset(old_tz));
    free(old_tz);
  }
  return result;
}
