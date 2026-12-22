/* tail.c - copy last lines from input to stdout.
 *
 * Copyright 2012 Timothy Elliott <tle@holymonkey.com>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/tail.html

USE_TAIL(NEWTOY(tail, "?(pid)#(retry)(follow):;q(quiet)(silent)v(verbose)z(zero-terminated)fFs(sleep-interval):c(bytes)-n(lines)-[-cn][-fF]", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_LINEBUF|TOYFLAG_GNUOPTS))

config TAIL
  bool "tail"
  default y
  help
    usage: tail [-n|c NUMBER] [-f|F] [-s SECONDS] [--pid PID] [--retry] [FILE...]

    Copy last lines from files to stdout. If no files listed, copy from
    stdin. Filename "-" is a synonym for stdin.

    -n	Output the last NUMBER lines (default 10), +X counts from start
    -c	Output the last NUMBER bytes, +NUMBER counts from start
    -f	Follow FILE(s) by descriptor, waiting for more data to be appended
    -F	Follow FILE(s) by filename, waiting for more data, and retrying
    -s	Used with -F, sleep SECONDS between retries (default 1)
    --follow[=name|descriptor]  -f, or -F without retrying
    --pid=PID  with -f or -F, stop once process PID has ended
    --retry    keep trying to open a file that is not there
*/

#define FOR_tail
#include "toys.h"

GLOBALS(
  long n, c;
  char *s, *follow;
  long pid;

  int file_no, last_fd, ss, eol;
  // (dialectsh: following at all, by name, retrying, and by polling every -s
  // instead of inotify: --pid, --retry and name mode need the poll)
  int fol, byname, retry, poll, nf;
  struct xnotify *not;
  struct {
    char *path;
    int fd, had;
    struct dev_ino di;
  } *F;
)

struct line_list {
  struct line_list *next, *prev;
  char *data;
  int len;
};

static struct line_list *read_chunk(int fd, int len)
{
  struct line_list *line = xmalloc(sizeof(struct line_list)+len);

  memset(line, 0, sizeof(struct line_list));
  line->data = ((char *)line) + sizeof(struct line_list);
  line->len = readall(fd, line->data, len);

  if (line->len < 1) {
    free(line);
    return 0;
  }

  return line;
}

static void write_chunk(void *ptr)
{
  struct line_list *list = ptr;

  xwrite(1, list->data, list->len);
  free(list);
}

// Reading through very large files is slow.  Using lseek can speed things
// up a lot, but isn't applicable to all input (cat | tail).
// Note: bytes and lines are negative here.
static int try_lseek(int fd, long bytes, long lines)
{
  struct line_list *list = 0, *temp;
  int flag = 0, chunk = sizeof(toybuf);
  off_t start = lseek(fd, 0, SEEK_CUR), pos;

  // If lseek() doesn't work on this stream, return now.
  if (start<0 || (pos = lseek(fd, 0, SEEK_END))<0) return 0;
  // Earlier readers may have consumed part of a shared input.
  if (pos<start) pos = start;

  // Seek to the right spot, output data from there.
  if (bytes) {
    lseek(fd, pos+bytes<start ? start : pos+bytes, SEEK_SET);
    xsendfile(fd, 1);
    return 1;
  }

  // Read from end to find enough lines, then output them.

  bytes = pos;
  while (lines && pos>start) {
    int offset;

    // Read in next chunk from end of file
    if (chunk>pos-start) chunk = pos-start;
    pos -= chunk;
    if (pos != lseek(fd, pos, SEEK_SET)) {
      perror_msg("seek failed");
      break;
    }
    if (!(temp = read_chunk(fd, chunk))) break;
    temp->next = list;
    list = temp;

    // Count newlines in this chunk.
    offset = list->len;
    while (offset--) {
      // If the last line ends with a newline, that one doesn't count.
      if (!flag) flag++;

      // Start outputting data right after newline
      else if (list->data[offset] == TT.eol && !++lines) {
        offset++;
        list->data += offset;
        list->len -= offset;

        break;
      }
    }
  }

  // Output stored data
  llist_traverse(list, write_chunk);

  // In case of -f
  lseek(fd, bytes, SEEK_SET);
  return 1;
}

// dialectsh: a notice on stderr that leaves the exit status alone, as GNU's
// warnings and its messages about files that come and go
static void tail_note(char *fmt, ...)
{
  va_list va;

  fprintf(stderr, "%s: ", toys.which->name);
  va_start(va, fmt);
  vfprintf(stderr, fmt, va);
  va_end(va);
  fputc('\n', stderr);
}

// dialectsh: copy what was appended to fd, with a header when the file
// changes and more than one is followed
static void tail_more(int fd, char *path)
{
  long long pos;
  struct stat sb;
  int len;

  // a file now shorter than what was read was truncated (and maybe written
  // again, copytruncate): read it from the start, as GNU
  if (!fstat(fd, &sb) && S_ISREG(sb.st_mode)
      && sb.st_size < (pos = lseek(fd, 0, SEEK_CUR)) && pos > 0) {
    fprintf(stderr, "%s: %s: file truncated\n", toys.which->name, path);
    lseek(fd, 0, SEEK_SET);
  }
  while ((len = read(fd, toybuf, sizeof(toybuf)))>0) {
    if (((toys.optc > 1 && !FLAG(q)) || FLAG(v)) && TT.last_fd != fd) {
      TT.last_fd = fd;
      xprintf("\n==> %s <==\n", path);
    }
    xwrite(1, toybuf, len);
  }
}

// dialectsh: whether the --pid process has ended (EPERM: it is there)
static int tail_dead(void)
{
  return FLAG(pid) && kill(TT.pid, 0) && errno == ESRCH;
}

// dialectsh: GNU's polling follow, for --pid, --retry and name mode: every -s
// seconds each file is checked (by name: reopened when it was replaced or has
// appeared) and read on; once the --pid process has ended, one last pass
static void tail_poll(void)
{
  struct stat sb;
  int i, fd, live, dead;
  char *path;

  for (;;) {
    dead = tail_dead();
    for (i = live = 0; i < TT.nf; i++) {
      fd = TT.F[i].fd;
      path = TT.F[i].path;
      if (!path) continue;
      if (TT.byname) {
        if (stat(path, &sb)) {
          if (fd >= 0) {
            int e = errno;

            tail_more(fd, path);
            tail_note("'%s' has become inaccessible: %s", path, strerror(e));
            close(fd);
            TT.F[i].fd = -1;
          }
          if (TT.retry) live++;
          continue;
        }
        if (fd < 0 || !same_dev_ino(&sb, &TT.F[i].di)) {
          if (fd >= 0) {
            tail_more(fd, path);
            close(fd);
            TT.F[i].fd = -1;
          }
          if ((fd = open(path, O_RDONLY|O_CLOEXEC)) < 0) {
            if (TT.retry) live++;
            continue;
          }
          tail_note("'%s' has %s;  following new file", path,
            TT.F[i].had ? "been replaced" : "appeared");
          TT.F[i].fd = fd;
          TT.F[i].had = 1;
          TT.F[i].di.dev = sb.st_dev;
          TT.F[i].di.ino = sb.st_ino;
        }
      } else if (fd < 0) {
        // by descriptor only a file missing at the start is tried again
        if (!TT.retry || TT.F[i].had) continue;
        live++;
        if ((fd = open(path, O_RDONLY|O_CLOEXEC)) < 0) continue;
        tail_note("'%s' has appeared;  following new file", path);
        TT.F[i].fd = fd;
        TT.F[i].had = 1;
      }
      live++;
      tail_more(fd, path);
    }
    if (dead) break;
    if (!live) {
      error_msg("no files remaining");
      break;
    }
    msleep(TT.ss);
  }
}

// For -f by descriptor: inotify
static void tail_continue()
{
  char *path;
  int fd;

  for (;;) {
    fd = xnotify_wait(TT.not, &path);
    tail_more(fd, path);
  }
}

// Called for each file listed on command line, and/or stdin
static void do_tail(int fd, char *name)
{
  long bytes = TT.c, lines = TT.n;
  int linepop = 1, pipe_stdin = 0;

  if (TT.byname && !fd) perror_exit("no -F with '-'");
  if (fd == -1) {
    // (dialectsh: a file not there at the start is looked for again by name
    // or with --retry)
    if (TT.poll && (TT.byname || TT.retry)) {
      TT.F[TT.nf].fd = -1;
      TT.F[TT.nf++].path = name;
    }
    return;
  }
  if (TT.fol) {
    struct stat sb;

    if (!fstat(fd, &sb)) {
      if (S_ISDIR(sb.st_mode)) {
        if (fd) close(fd);
        return error_msg("error reading '%s': %s", name, strerror(EISDIR));
      }
      pipe_stdin = !fd && S_ISFIFO(sb.st_mode);
    }
    if (!TT.poll && !pipe_stdin) {
      if (!TT.not) TT.not = xnotify_init(toys.optc);
      xnotify_add(TT.not, fd, fd ? name : "/proc/self/fd/0");
    }
    if (TT.poll && !pipe_stdin) {
      TT.F[TT.nf].di.dev = sb.st_dev;
      TT.F[TT.nf].di.ino = sb.st_ino;
      TT.F[TT.nf].fd = fd;
      TT.F[TT.nf].had = 1;
      TT.F[TT.nf++].path = fd ? name : "standard input";
    }
  }

  // (dialectsh: GNU tail names standard input this way; -q and -v as GNU's)
  if ((toys.optc > 1 && !FLAG(q)) || FLAG(v)) {
    if (TT.file_no) xputc('\n');
    xprintf("==> %s <==\n", fd ? name : "'standard input'");
  }
  TT.file_no++;
  TT.last_fd = fd;

  // (dialectsh: a directory is an error, as GNU tells it)
  if (!TT.fol) {
    struct stat sb;

    if (!fstat(fd, &sb) && S_ISDIR(sb.st_mode))
      return error_msg("error reading '%s': %s", name, strerror(EISDIR));
  }

  // (dialectsh: a count of 0 shows nothing, as in GNU tail; -f follows on
  // from the end)
  if (TT.c ? !bytes : !lines) {
    // Drain piped stdin before waiting for other files, even at count zero.
    if (pipe_stdin) while (read(fd, toybuf, sizeof(toybuf))>0) {}
    else if (TT.fol) lseek(fd, 0, SEEK_END);
    return;
  }

  // Are we measuring from the end of the file?

  if (bytes<0 || lines<0) {
    struct line_list *list = 0, *new;

    // The slow codepath is always needed, and can handle all input,
    // so make lseek support optional.
    if (try_lseek(fd, bytes, lines)) return;

    // Read data until we run out, keep a trailing buffer
    for (;;) {
      // Read next page of data, appending to linked list in order
      if (!(new = read_chunk(fd, sizeof(toybuf)))) break;
      dlist_add_nomalloc((void *)&list, (void *)new);

      // If tracing bytes, add until we have enough, discarding overflow.
      if (TT.c) {
        bytes += new->len;
        if (bytes > 0) {
          while (list->len <= bytes) {
            bytes -= list->len;
            free(dlist_pop(&list));
          }
          list->data += bytes;
          list->len -= bytes;
          bytes = 0;
        }
      } else {
        int len = new->len, count;
        char *try = new->data;

        // First character _after_ a newline starts a new line, which
        // works even if file doesn't end with a newline
        for (count=0; count<len; count++) {
          if (linepop) lines++;
          linepop = try[count] == TT.eol;

          if (lines > 0) {
            char c;

            do {
              c = *list->data;
              if (!--(list->len)) free(dlist_pop(&list));
              else list->data++;
            } while (c != TT.eol);
            lines--;
          }
        }
      }
    }

    // Output/free the buffer.
    llist_traverse(list, write_chunk);

  // Measuring from the beginning of the file.
  } else for (;;) {
    int len, offset = 0;

    // Error while reading does not exit.  Error writing does.
    len = read(fd, toybuf, sizeof(toybuf));
    if (len<1) break;
    while (bytes > 1 || lines > 1) {
      bytes--;
      if (toybuf[offset++] == TT.eol) lines--;
      if (offset >= len) break;
    }
    if (offset<len) xwrite(1, toybuf+offset, len-offset);
  }
}

// (dialectsh: whether the count was given as +0, which the parsed 0 does not
// tell from 0 or -0; +0 counts from the start, like +1)
static int plus_zero(void)
{
  char **a, *s;

  for (a = toys.argv+1; *a; a++) {
    if (!strcmp(*a, "--")) break;
    if (!(s = strrchr(*a, '+')) || !s[1] || strspn(s+1, "0") != strlen(s+1))
      continue;
    if (s == *a || s[-1] == '=' || s[-1] == 'n' || s[-1] == 'c') return 1;
  }

  return 0;
}

// dialectsh: an operand after "--" is a file, never an obsolete -NUM count (GNU's head -- -1)
static int after_dashdash(char *arg)
{
  char **a;

  for (a = toys.argv+1; *a && *a != arg; a++) if (!strcmp(*a, "--")) return 1;

  return 0;
}

void tail_main(void)
{
  char **args = toys.optargs;

  TT.eol = FLAG(z) ? 0 : '\n';
  if (!FLAG(n) && !FLAG(c)) {
    char *arg = *args;

    // handle old "-42" / "+42" style arguments, else default to last 10 lines
    if (arg && (*arg == '-' || *arg == '+') && arg[1] && !after_dashdash(arg)) {
      TT.n = atolx(*(args++));
      toys.optc--;
    } else TT.n = -10;
  }
  if (FLAG(c) ? !TT.c : !TT.n) {
    if (plus_zero()) {
      if (FLAG(c)) TT.c = 1;
      else TT.n = 1;
    }
  }

  // (dialectsh: GNU's --follow[=descriptor|name], --retry and --pid; -F is
  // --follow=name --retry)
  TT.fol = FLAG(f) || FLAG(F) || FLAG(follow);
  if (FLAG(follow) && TT.follow) {
    int len = strlen(TT.follow);

    if (len && !strncmp(TT.follow, "name", len)) TT.byname = 1;
    else if (!len || strncmp(TT.follow, "descriptor", len)) {
      fprintf(stderr, "%s: invalid argument '%s' for '--follow'\n"
        "Valid arguments are:\n  - 'descriptor'\n  - 'name'\n"
        "Try '%s --help' for more information.\n", toys.which->name,
        TT.follow, toys.which->name);
      toys.exitval = 1;
      xexit();
    }
  }
  if (FLAG(F)) TT.byname = 1;
  TT.retry = FLAG(F) || FLAG(retry);
  if (FLAG(retry) && !TT.fol)
    tail_note("warning: --retry ignored; --retry is useful only when following");
  else if (FLAG(retry) && !TT.byname)
    tail_note("warning: --retry only effective for the initial open");
  if (FLAG(pid) && !TT.fol)
    tail_note("warning: PID ignored; --pid=PID is useful only when following");
  if (!TT.fol) TT.retry = 0;
  TT.poll = TT.fol && (TT.byname || TT.retry || FLAG(pid));
  if (TT.poll) TT.F = xzalloc((toys.optc+1)*sizeof(*TT.F));
  TT.ss = TT.s ? xparsemillitime(TT.s) : 1000;

  loopfiles_rw(args,
    O_RDONLY|WARN_ONLY|LOOPFILES_ANYWAY|O_CLOEXEC*!TT.fol,
    0, do_tail);

  // Wait for more data when following files
  if (TT.poll && TT.nf) tail_poll();
  else if (TT.not) tail_continue();
}
