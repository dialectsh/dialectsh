/* stat.c : display file or file system status
 * Copyright 2012 <warior.linux@gmail.com>
 * Copyright 2013 <anand.sinha85@gmail.com>

USE_STAT(NEWTOY(stat, "<1\377(printf):c:(format)f(file-system)L(dereference)t(terse)", TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config STAT
  bool "stat"
  default y
  help
    usage: stat [-tfL] [-c FORMAT] FILE...

    Display status of files or filesystems.

    -c	Output specified FORMAT string instead of default
    -f	Display filesystem status instead of file status
    -L	Follow symlinks
    -t	terse (-c "%n %s %b %f %u %g %D %i %h %t %T %X %Y %Z %o")
    	      (with -f = -c "%n %i %l %t %s %S %b %f %a %c %d")

    The valid format escape sequences for files:
    %a  Access bits (octal) |%A  Access bits (flags)|%b  Size/512
    %B  Bytes per %b (512)  |%C  Security context   |%d  Device ID (dec)
    %D  Device ID (hex)     |%f  All mode bits (hex)|%F  File type
    %g  Group ID            |%G  Group name         |%h  Hard links
    %i  Inode               |%m  Mount point        |%n  Filename
    %N  Long filename       |%o  I/O block size     |%s  Size (bytes)
    %t  Devtype major (hex) |%T  Devtype minor (hex)|%u  User ID
    %U  User name           |%x  Access time        |%X  Access unix time
    %y  Modification time   |%Y  Mod unix time      |%z  Creation time
    %Z  Creation unix time

    The valid format escape sequences for filesystems:
    %a  Available blocks    |%b  Total blocks       |%c  Total inodes
    %d  Free inodes         |%f  Free blocks        |%i  File system ID
    %l  Max filename length |%n  File name          |%s  Best transfer size
    %S  Actual block size   |%t  FS type (hex)      |%T  FS type (driver name)
*/

#define FOR_stat
#include "toys.h"

GLOBALS(
  char *c, *pf;

  union {
    struct stat st;
    struct statfs sf;
  } stat;
  char *file, *pattern;
  int patlen;
  int deflt;
)

// Force numeric output to long long instead of manually typecasting everything
// and safely parse length prefix
static void out(char c, long long val)
{
  sprintf(toybuf, "%.*sll%c", TT.patlen, TT.pattern, c);
  printf(toybuf, val);
}

// Output string with parsed length prefix
static void strout(char *val)
{
  sprintf(toybuf, "%.*ss", TT.patlen, TT.pattern);
  printf(toybuf, val);
}

static void date_stat_format(struct timespec *ts)
{
  strout(format_iso_time(toybuf+128, sizeof(toybuf)-128, ts));
}

// (dialectsh: a name for %N quoted only when a shell needs it, as GNU stat
// 9.12 does: '...' around specials, "..." when the only one is ', and $'\ooo'
// for bytes that are not printable in the locale; coreutils 9.7, Debian 13's,
// quoted every name)
static void stat_quote(char *s)
{
  unsigned char *p;
  int need = !*s || *s=='#' || *s=='~', sq = 0, np = 0, dq = 0, state = 0;

  for (p = (void *)s; *p; p++) {
    if (*p<32 || *p==127 || (*p>127 && MB_CUR_MAX<2)) np = 1;
    else if (*p=='\'') sq = 1;
    else if (strchr(" !\"$&()*;<=>?[\\^`|", *p)) need = 1;
    if (strchr("$`\\\"!", *p)) dq = 1;
  }
  if (!need && !sq && !np) {
    printf("%s", s);
    return;
  }
  if (sq && !np && !dq) {
    printf("\"%s\"", s);
    return;
  }

  // state 1: inside '...', 2: inside $'...'
  putchar('\'');
  state = 1;
  for (p = (void *)s; *p; p++) {
    int bad = *p<32 || *p==127 || (*p>127 && MB_CUR_MAX<2);

    if (bad) {
      char *esc = "\a\b\f\n\r\t\v", *e = strchr(esc, *p);

      if (state == 1) putchar('\'');
      if (state != 2) printf("$'");
      state = 2;
      if (e) printf("\\%c", "abfnrtv"[e-esc]);
      else printf("\\%03o", *p);
    } else {
      if (state == 2) putchar('\'');
      if (state != 1) putchar('\'');
      state = 1;
      if (*p == '\'') printf("'\\''");
      else putchar(*p);
    }
  }
  putchar('\'');
}

// dialectsh: seconds with the precision of %.N (GNU's %.3Y)
static int stat_seconds(struct timespec *ts)
{
  char *dot = memchr(TT.pattern, '.', TT.patlen);
  long ns = ts->tv_nsec;
  int p, i;

  if (!dot) return 0;
  // (%.Y alone: all nine digits)
  p = isdigit(dot[1]) ? atoi(dot+1) : 9;
  if (p > 9) p = 9;
  printf("%lld", (long long)ts->tv_sec);
  if (p) {
    for (i = p; i < 9; i++) ns /= 10;
    printf(".%0*ld", p, ns);
  }

  return 1;
}

// dialectsh: the birth time, when the file system keeps one (statx)
static int stat_birth(struct timespec *ts)
{
#ifndef STATX_BTIME
  return 0;
#else
  struct statx sx;

  if (statx(AT_FDCWD, TT.file, FLAG(L) ? 0 : AT_SYMLINK_NOFOLLOW, STATX_BTIME, &sx)
      || !(sx.stx_mask & STATX_BTIME)) return 0;
  ts->tv_sec = sx.stx_btime.tv_sec;
  ts->tv_nsec = sx.stx_btime.tv_nsec;

  return 1;
#endif
}

static void print_stat(char type)
{
  struct stat *stat = (struct stat *)&TT.stat;

  if (type == 'a') out('o', stat->st_mode&~S_IFMT);
  else if (type == 'A') {
    char str[11];

    mode_to_string(stat->st_mode, str);
    strout(str);
  } else if (type == 'b') out('u', stat->st_blocks);
  else if (type == 'B') out('d', 512);
  else if (type == 'C') {
    char *context = NULL;

    strout(lsm_get_context(TT.file, &context) != -1 ? context : "?");
    free(context);
  } else if (type == 'd') out('d', stat->st_dev);
  else if (type == 'D') out('x', stat->st_dev);
  else if (type == 'f') out('x', stat->st_mode);
  else if (type == 'F') {
    // (dialectsh: GNU's names)
    char *t = "character special file\0directory\0block special file\0" \
              "regular file\0symbolic link\0socket\0fifo";
    int i, filetype = stat->st_mode & S_IFMT;

    for (i = 1; filetype != (i*8192) && i < 7; i++) t += strlen(t)+1;
    if (!stat->st_size && filetype == S_IFREG) t = "regular empty file";
    strout(t);
  } else if (type == 'g') out('u', stat->st_gid);
  else if (type == 'G') strout(getgroupname(stat->st_gid));
  else if (type == 'h') out('u', stat->st_nlink);
  else if (type == 'i') out('u', stat->st_ino);
  else if (type == 'm') {
    struct mtab_list *mt = xgetmountlist(0);
    dev_t dev = stat->st_rdev ? : stat->st_dev;

    // This mount point could exist multiple times, so show oldest.
    for (dlist_terminate(mt); mt; mt = mt->next) if (mt->stat.st_dev == dev) {
      strout(mt->dir);
      break;
    }
    llist_traverse(mt, free);
  } else if (type == 'N') {
    stat_quote(TT.file);
    if (S_ISLNK(stat->st_mode))
      if (readlink0(TT.file, toybuf, sizeof(toybuf))) {
        printf(" -> ");
        stat_quote(toybuf);
      }
  } else if (type == 'o') out('u', stat->st_blksize);
  else if (type == 's') out('u', stat->st_size);
  else if (type == 't') out('x', dev_major(stat->st_rdev));
  else if (type == 'T') out('x', dev_minor(stat->st_rdev));
  else if (type == 'u') out('u', stat->st_uid);
  else if (type == 'U') strout(getusername(stat->st_uid));
  else if (type == 'x') date_stat_format(&stat->st_atim);
  else if (type == 'X') stat_seconds(&stat->st_atim) || (out('d', stat->st_atime), 1);
  else if (type == 'y') date_stat_format(&stat->st_mtim);
  else if (type == 'Y') stat_seconds(&stat->st_mtim) || (out('d', stat->st_mtime), 1);
  else if (type == 'z') date_stat_format(&stat->st_ctim);
  else if (type == 'Z') stat_seconds(&stat->st_ctim) || (out('d', stat->st_ctime), 1);
  else if (type == 'r') out('u', stat->st_rdev);
  else if (type == 'R') out('x', stat->st_rdev);
  else if (type == 'w' || type == 'W') {
    struct timespec ts;

    if (!stat_birth(&ts)) type == 'w' ? strout("-") : out('u', 0);
    else if (type == 'w') date_stat_format(&ts);
    else stat_seconds(&ts) || (out('d', ts.tv_sec), 1);
  }
  else putchar('?');
}

static void print_statfs(char type) {
  struct statfs *statfs = (struct statfs *)&TT.stat;

  if (type == 'a') out('u', statfs->f_bavail);
  else if (type == 'b') out('u', statfs->f_blocks);
  else if (type == 'c') out('u', statfs->f_files);
  else if (type == 'd') out('u', statfs->f_ffree);
  else if (type == 'f') out('u', statfs->f_bfree);
  else if (type == 'l') out('d', pathconf(TT.file, _PC_NAME_MAX));
  else if (type == 't') out('x', statfs->f_type);
  else if (type == 'T') strout(fs_type_name(statfs));
  else if (type == 'i') {
    int *val = (int *) &statfs->f_fsid;
    char buf[32];

    sprintf(buf, "%08x%08x", val[0], val[1]);
    strout(buf);
  } else if (type == 's') out('d', statfs_bsize(statfs));
  else if (type == 'S') out('d', statfs_frsize(statfs));
  else strout("?");
}

void stat_main(void)
{
  int i;
  char *format, *f;

  if (FLAG(t)) format = FLAG(f)
    ? "%n %i %l %t %s %S %b %f %a %c %d"
    : "%n %s %b %f %u %g %D %i %h %t %T %X %Y %Z %W %o";
  else format = FLAG(f)
    ? "  File: \"%n\"\n    ID: %i Namelen: %l    Type: %T\n"
      "Block Size: %s    Fundamental block size: %S\n"
      "Blocks: Total: %b\tFree: %f\tAvailable: %a\n"
      "Inodes: Total: %c\tFree: %d"
    // (dialectsh: GNU's layout; the device type only for a device)
    : "  File: %N\n  Size: %-10s\tBlocks: %-10b IO Block: %-6o %F\n"
      "Device: %Hd,%Ld\tInode: %-11i Links: %h\n"
      "Access: (%04a/%10.10A)  Uid: (%5u/%8U)   Gid: (%5g/%8G)\n"
      "Access: %x\nModify: %y\nChange: %z\n Birth: %w";
  char *device = "  File: %N\n  Size: %-10s\tBlocks: %-10b IO Block: %-6o %F\n"
      "Device: %Hd,%Ld\tInode: %-11i Links: %-5h Device type: %Hr,%Lr\n"
      "Access: (%04a/%10.10A)  Uid: (%5u/%8U)   Gid: (%5g/%8G)\n"
      "Access: %x\nModify: %y\nChange: %z\n Birth: %w", *given;

  if (FLAG(c)) format = TT.c;
  if (FLAG(X7F)) format = TT.pf;
  TT.deflt = !FLAG(c) && !FLAG(X7F) && !FLAG(t) && !FLAG(f);
  given = format;

  // loop through files listed on command line
  for (i = 0; toys.optargs[i]; i++) {

    // stat the file or filesystem
    TT.file = toys.optargs[i];
    if (FLAG(f) && !statfs(TT.file, (void *)&TT.stat));
    else if (FLAG(f) || (FLAG(L) ? stat : lstat)(TT.file, (void *)&TT.stat)) {
      // dialectsh: GNU's words
      if (FLAG(f)) perror_msg("cannot read file system information for '%s'", TT.file);
      else perror_msg("cannot statx '%s'", TT.file);
      continue;
    }

    format = TT.deflt && (S_ISCHR(TT.stat.st.st_mode) || S_ISBLK(TT.stat.st.st_mode))
      ? device : given;
    // parse format and print what it says
    for (f = format; *f; f++) {
      // dialectsh: --printf takes backslash escapes and adds no newline
      if (FLAG(X7F) && *f == '\\' && f[1]) {
        char *esc = "abfnrtv\\\"", *e = strchr(esc, f[1]);

        if (e) {
          putchar("\a\b\f\n\r\t\v\\\""[e-esc]);
          f++;
        } else if (f[1] >= '0' && f[1] <= '7') {
          int v = 0, k;

          for (k = 0; k < 3 && f[1] >= '0' && f[1] <= '7'; k++) v = v*8 + *++f - '0';
          putchar(v);
        } else if (f[1] == 'x' && isxdigit(f[2])) {
          int v = 0, k;

          for (f++, k = 0; k < 2 && isxdigit(f[1]); k++, f++)
            v = v*16 + (isdigit(f[1]) ? f[1]-'0' : (f[1]|32)-'a'+10);
          putchar(v);
        } else putchar(*f);
      } else if (*f != '%' || !f[1]) putchar(*f);
      else if (f[1]=='%') putchar(*f++);
      else {
        f = next_printf(f, &TT.pattern);
        TT.patlen = f-TT.pattern;
        if (!*f || TT.patlen>99) error_exit("bad %s", TT.pattern);
        // (GNU's %Hd %Ld %Hr %Lr: the major and minor of the device or of
        // the device the node is)
        if (!FLAG(f) && strchr("HL", *f) && f[1] && strchr("dr", f[1])) {
          struct stat *st = (struct stat *)&TT.stat;
          dev_t d = f[1] == 'd' ? st->st_dev : st->st_rdev;

          out('u', *f++ == 'H' ? dev_major(d) : dev_minor(d));
        } else if (*f == 'n') strout(TT.file);
        else if (FLAG(f)) print_statfs(*f);
        else print_stat(*f);
      }
    }
    if (!FLAG(X7F)) xputc('\n');
  }
}
