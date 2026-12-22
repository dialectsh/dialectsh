/* df.c - report free disk space.
 *
 * Copyright 2006 Rob Landley <rob@landley.net>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/df.html

USE_DF(NEWTOY(df, "B(block-size):\377(output):;T(print-type)l(local)x(exclude-type)*H(si)P(portability)kh(human-readable)i(inodes)t(type)*a(all)[-HPh]", TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config DF
  bool "df"
  default y
  help
    usage: df [-aHhikPT] [-t TYPE] [-x TYPE] [--output[=FIELDS]] [FILE...]

    The "disk free" command shows total/used/available disk space for
    each filesystem listed on the command line, or all currently mounted
    filesystems.

    -a	Show all (including /proc and friends)
    -H	Human readable (k=1000)
    -h	Human readable (K=1024)
    -i	Show inodes instead of blocks
    -k	Sets units back to 1024 bytes (the default without -P)
    -P	The SUSv3 "Pedantic" option (512 byte blocks under POSIXLY_CORRECT)
    -T	Show the file system type
    -t TYPE	Display only filesystems of this type
    -x TYPE	Leave out filesystems of this type
    --output=FIELDS	source,fstype,itotal,iused,iavail,ipcent,size,used,avail,pcent,file,target

    Pedantic provides a slightly less useful output format dictated by POSIX,
    and sets the units to 512 bytes instead of the default 1024 bytes.
*/

#define FOR_df
#include "toys.h"

GLOBALS(
  struct arg_list *t, *x;
  char *output, *B;

  long long units;
  int width[12], cols[12], ncols, shown;
  char *file, head[32], suffix[4];
)

// dialectsh: the columns as GNU df lays them out (--output, -T, -i, -P, -h):
// each as wide as its longest entry, the text ones on the left
enum {SRC, TYPE, ITOTAL, IUSED, IAVAIL, IPCENT, SIZE, USED, AVAIL, PCENT, FILE_, TARGET};
static char *df_fields[] = {"source", "fstype", "itotal", "iused", "iavail",
  "ipcent", "size", "used", "avail", "pcent", "file", "target", 0};

static int df_left(int f)
{
  return f==SRC || f==TYPE || f==FILE_ || f==TARGET;
}

static void df_row(char **v, int measuring)
{
  int i, w;

  for (i = 0; i<TT.ncols; i++) {
    w = strlen(v[i]);
    if (measuring) TT.width[i] = maxof(TT.width[i], w);
    else if (df_left(TT.cols[i]))
      printf("%s%-*s", i ? " " : "", i==TT.ncols-1 ? 0 : TT.width[i], v[i]);
    else printf("%s%*s", i ? " " : "", TT.width[i], v[i]);
  }
  if (!measuring) xputc('\n');
}

static void print_header(int measuring)
{
  char *v[12];
  int i, h = FLAG(H)||FLAG(h);

  for (i = 0; i<TT.ncols; i++) {
    switch (TT.cols[i]) {
    case SRC: v[i] = "Filesystem"; break;
    case TYPE: v[i] = "Type"; break;
    case ITOTAL: v[i] = "Inodes"; break;
    case IUSED: v[i] = "IUsed"; break;
    case IAVAIL: v[i] = "IFree"; break;
    case IPCENT: v[i] = "IUse%"; break;
    case SIZE: v[i] = h ? "Size" : *TT.head ? TT.head : TT.units==512 ? "512-blocks"
      : FLAG(P) ? "1024-blocks" : "1K-blocks"; break;
    case USED: v[i] = "Used"; break;
    case AVAIL: v[i] = (h || FLAG(X7F)) ? "Avail" : "Available"; break;
    case PCENT: v[i] = FLAG(P) ? "Capacity" : "Use%"; break;
    case FILE_: v[i] = "File"; break;
    default: v[i] = "Mounted on";
    }
  }
  df_row(v, measuring);
}

static void show_mt(struct mtab_list *mt, int measuring)
{
  unsigned long long n[3], m[3], block, ll;
  char *v[12], num[8][32], *dev;
  int i, k = 0;

  // If we don't have -a, skip overmounted and synthetic filesystems.
  if (!mt || (!FLAG(a) && (!mt->stat.st_dev || !mt->statvfs.f_blocks))) return;

  // If we have -t, skip other filesystem types; -x leaves some out
  if (TT.t) {
    struct arg_list *al;

    for (al = TT.t; al; al = al->next) if (!strcmp(mt->type, al->arg)) break;

    if (!al) return;
  }
  if (TT.x) {
    struct arg_list *al;

    for (al = TT.x; al; al = al->next) if (!strcmp(mt->type, al->arg)) return;
  }

  // (the device as the mount table names it, as GNU: no links resolved)
  dev = mt->device;

  // inodes: total, used, free; blocks: total, used, available (in units)
  n[0] = mt->statvfs.f_files;
  n[1] = mt->statvfs.f_files - mt->statvfs.f_ffree;
  n[2] = geteuid() ? mt->statvfs.f_favail : mt->statvfs.f_ffree;
  block = maxof(mt->statvfs.f_frsize, 1);
  m[0] = mt->statvfs.f_blocks;
  m[1] = mt->statvfs.f_blocks - mt->statvfs.f_bfree;
  m[2] = geteuid() ? mt->statvfs.f_bavail : mt->statvfs.f_bfree;

  for (i = 0; i<TT.ncols; i++) {
    int f = TT.cols[i];
    unsigned long long *a = f<SIZE ? n : m, x;

    if (f==SRC) v[i] = dev;
    else if (f==TYPE) v[i] = mt->type;
    else if (f==FILE_) v[i] = TT.file ? : "-";
    else if (f==TARGET) v[i] = mt->dir;
    else if (!mt->stat.st_dev) v[i] = "-";
    else {
      v[i] = num[k++];
      if (f==IPCENT || f==PCENT) {
        if (f==IPCENT && !a[0]) {
          strcpy(v[i], "-");
          continue;
        }
        x = 0;
        if ((ll = a[1]+a[2])) {
          x = (a[1]*100)/ll;
          if (a[1]*100 != x*ll) x++;
        }
        sprintf(v[i], "%llu%%", x);
      } else {
        x = a[(f-ITOTAL)%4];
        // (rounded up, as GNU df: "sizes are rounded up")
        if (f>=SIZE) x = (block*x+TT.units-1)/TT.units;
        if (FLAG(H)||FLAG(h)) human_readable(v[i], x, HR_1000*FLAG(H));
        else sprintf(v[i], "%llu%s", x, TT.suffix);
      }
    }
  }

  TT.shown = 1;
  df_row(v, measuring);
}

// dialectsh: GNU's -B SIZE: N, a unit (K M G T P E, KiB or KB) or both. The
// header names the size ("1M-blocks", "1kB-blocks", "512B-blocks"); a unit
// given without a number is also printed after each size, as GNU
static void df_blocksize(char *s)
{
  unsigned long long u = 1, p;
  char *e = s, *units = "KMGTPE";
  int i = -1, k;

  if (isdigit(*s)) u = strtoull(s, &e, 10);
  if (*e) {
    if ((i = stridx(units, toupper(*e))) < 0) i = 9;
    else for (k = 0, e++; k <= i; k++) u *= (*e == 'B') ? 1000 : 1024;
    if (*e == 'B' || !strcmp(e, "iB")) e += (*e == 'B') ? 1 : 2;
  }
  if (*e || !u || i == 9) {
    error_msg("invalid -B argument '%s'", s);
    xexit();
  }
  TT.units = u;
  if (!isdigit(*s)) {
    TT.suffix[0] = (e[-1] == 'B' && toupper(*s) == 'K') ? 'k' : toupper(*s);
    strcpy(TT.suffix+1, e[-1] != 'B' ? "" : e[-2] == 'i' ? "iB" : "B");
    sprintf(TT.head, "1%s-blocks", TT.suffix);
    return;
  }
  for (k = 6; k; k--) {
    for (i = 0, p = 1; i < k; i++) p *= 1024;
    if (!(u % p)) break;
    for (i = 0, p = 1; i < k; i++) p *= 1000;
    if (!(u % p)) break;
  }
  if (!k) sprintf(TT.head, "%lluB-blocks", u);
  else sprintf(TT.head, "%llu%c%s-blocks", u/p, (p % 1024) ? "kMGTPE"[k-1]
    : units[k-1], (p % 1024) ? "B" : "");
}

// the columns: --output's list, or the default ones for -i and -T
static void df_columns(void)
{
  char *s, *e;
  int i;

  if (FLAG(X7F)) {
    if (FLAG(P)) help_exit("options -P and --output are mutually exclusive");
    if (FLAG(i)) help_exit("options -i and --output are mutually exclusive");
    if (FLAG(T)) help_exit("options -T and --output are mutually exclusive");
    if (!TT.output) {
      for (i = 0; df_fields[i]; i++) TT.cols[TT.ncols++] = i;
      return;
    }
    for (s = TT.output; *s; s = e+!!*e) {
      for (e = s; *e && *e!=','; e++);
      for (i = 0; df_fields[i]; i++)
        if (strlen(df_fields[i]) == e-s && !strncmp(df_fields[i], s, e-s)) break;
      if (!df_fields[i]) {
        error_msg("option --output: field '%.*s' unknown", (int)(e-s), s);
        help_exit(0);
      }
      if (TT.ncols==12) help_exit("option --output: field '%s' used more than once", df_fields[i]);
      TT.cols[TT.ncols++] = i;
    }
    return;
  }
  TT.cols[TT.ncols++] = SRC;
  if (FLAG(T)) TT.cols[TT.ncols++] = TYPE;
  for (i = 0; i<4; i++) TT.cols[TT.ncols++] = (FLAG(i) ? ITOTAL : SIZE)+i;
  TT.cols[TT.ncols++] = TARGET;
}

void df_main(void)
{
  struct mtab_list *mt, *mtstart, *mtend, *mt2, *mt3;
  int measuring, i;
  char **next;

  // Units are 512 bytes if you select "pedantic" without "kilobytes" (as GNU,
  // only under POSIXLY_CORRECT).
  if (FLAG(H)||FLAG(h)) TT.units = 1;
  else if (TT.B) df_blocksize(TT.B);
  else TT.units = FLAG(P) && !FLAG(k) && getenv("POSIXLY_CORRECT") ? 512 : 1024;
  df_columns();
  // GNU's narrowest columns: the source 14, the sizes 5
  for (i = 0; i<TT.ncols; i++)
    TT.width[i] = TT.cols[i]==SRC ? 14 : (TT.cols[i]>=SIZE && TT.cols[i]<=AVAIL) ? 5 : 0;

  if (!(mtstart = xgetmountlist(0))) return;
  mtend = dlist_terminate(mtstart);

  // If we have a list of filesystems on the command line, loop through them.
  if (*toys.optargs) {
    // Measure the names then output the table.
    for (measuring = 1;;) {
      for (next = toys.optargs; *next; next++) {
        struct stat st;

        // Stat it (complain if we can't).
        if (stat(*next, &st)) {
          if (!measuring) perror_msg("%s", *next);
        } else {
          // Find and display this filesystem.  Use _last_ hit in case of
          // overmounts (which is first hit in the reversed list).
          for (mt = mtend, mt2 = 0; mt; mt = mt->prev) {
            if (!mt2 && st.st_dev == mt->stat.st_dev) mt2 = mt;
            if (st.st_rdev && (st.st_rdev == mt->stat.st_dev)) break;
          }
          TT.file = *next;
          show_mt(mt ? : mt2, measuring);
        }
      }
      if (!measuring--) break;
      // the header only above something shown, as GNU
      if (TT.shown) print_header(1);
      if (TT.shown) print_header(0);
    }
  } else {
    // Loop through mount list to filter out overmounts.
    for (mt = mtend; mt; mt = mt->prev) {
      for (mt3 = mt, mt2 = mt->prev; mt2; mt2 = mt2->prev) {
        if (mt->stat.st_dev == mt2->stat.st_dev) {
          // For --bind mounts, show earliest mount
          if (!strcmp(mt->device, mt2->device)) {
            mt3->stat.st_dev = 0;
            mt3 = mt2;
          } else mt2->stat.st_dev = 0;
        }
      }
    }

    // Measure the names then output the table (in filesystem creation order).
    for (measuring = 1;;) {
      for (mt = mtstart; mt; mt = mt->next) show_mt(mt, measuring);
      if (!measuring--) break;
      print_header(1);
      print_header(0);
    }
  }

  if (CFG_TOYBOX_FREE) llist_traverse(mtstart, free);
}
