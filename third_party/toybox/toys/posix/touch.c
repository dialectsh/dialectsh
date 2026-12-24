/* touch.c : change timestamp of a file
 *
 * Copyright 2012 Choubey Ji <warior.linux@gmail.com>
 *
 * See http://pubs.opengroup.org/onlinepubs/9699919799/utilities/touch.html
 *
 * -f is ignored for BSD/macOS compatibility. busybox/coreutils also support
 * this, but only coreutils documents it in --help output.

USE_TOUCH(NEWTOY(touch, "<1ac(no-create)d(date):fmr(reference):t:h(no-dereference)", TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config TOUCH
  bool "touch"
  default y
  help
    usage: touch [-amch] [-d DATE] [-t TIME] [-r FILE] FILE...

    Update the access and modification times of each FILE to the current time.

    -a	Change access time
    -m	Change modification time
    -c	Don't create file
    -h	Use symlink itself for both reference and destination
    -d	Set time to DATE (in YYYY-MM-DDThh:mm:SS[.frac][tz] format)
    -t	Set time to TIME (in [[CC]YY]MMDDhhmm[.ss][frac] format)
    -r	Set time same as reference FILE
*/

#define FOR_touch
#include "toys.h"

GLOBALS(
  char *t, *r, *d;
)

// dialectsh: -t is [[CC]YY]MMDDhhmm[.ss] and nothing else, as GNU touch
// (YY 69-99 is 19YY); a field out of range or a time the clock skips is an
// invalid date
static void touch_t(char *arg, time_t *t, unsigned *nano)
{
  struct tm tm;
  int n = strspn(arg, "0123456789"), v[6], i, y;
  char *s = arg;

  if ((n != 8 && n != 10 && n != 12) || (arg[n] && (arg[n] != '.'
      || strspn(arg+n+1, "0123456789") != 2 || arg[n+3])))
    error_exit("invalid date format '%s'", arg);
  tm = *xlocaltime(t);
  for (i = 0; i<n/2; i++, s += 2) v[i] = (s[0]-'0')*10+s[1]-'0';
  i = 0;
  if (n == 12) y = v[0]*100+v[1], i = 2;
  else if (n == 10) y = v[0]+(v[0] < 69 ? 2000 : 1900), i = 1;
  else y = tm.tm_year+1900;
  tm.tm_year = y-1900;
  tm.tm_mon = v[i]-1;
  tm.tm_mday = v[i+1];
  tm.tm_hour = v[i+2];
  tm.tm_min = v[i+3];
  tm.tm_sec = arg[n] ? (s[1]-'0')*10+s[2]-'0' : 0;
  tm.tm_isdst = -1;
  *t = xvali_date(&tm, arg);
  *nano = 0;
}

void touch_main(void)
{
  struct timespec ts[2];
  char **ss;
  int fd;

  // (dialectsh: -t with -d or -r in GNU's words; -d with -r counts from the
  // reference)
  if (FLAG(t) && (FLAG(d) || FLAG(r)))
    help_exit("cannot specify times from more than one source");
  // use current time if no -t or -d
  ts[0].tv_nsec = UTIME_NOW;

  if (FLAG(t) || FLAG(d)) {
    time_t t = time(0);
    unsigned nano;

    if (TT.t) touch_t(TT.t, &t, &nano);
    else xparsedate(TT.d, &t, &nano, 0);
    ts->tv_sec = t;
    ts->tv_nsec = nano;
  }
  ts[1]=ts[0];

  if (TT.r) {
    struct stat st;

    if (fstatat(AT_FDCWD, TT.r, &st, FLAG(h)*AT_SYMLINK_NOFOLLOW))
      perror_exit("failed to get attributes of '%s'", TT.r);
    ts[0] = st.st_atim;
    ts[1] = st.st_mtim;
    // dialectsh: with -d, its relative items count from the reference's
    // times (touch -r ref -d '1 day': a day after each), as GNU
    if (TT.d) {
      int i;

      for (i = 0; i < 2; i++) {
        // (a step towards 1970: the last year that fits stays a year)
        int step = ts[i].tv_sec < 0 ? 1 : -1;
        time_t t = ts[i].tv_sec, t2 = t+step, moved;
        unsigned nano = ts[i].tv_nsec, n2;

        xparsedate(TT.d, &t, &nano, 0);
        xparsedate(TT.d, &t2, &n2, 0);
        // (only relative items, the result moving with the base: the
        // reference's nanoseconds stay)
        if (!__builtin_add_overflow(t, step, &moved) && t2 == moved)
          nano = ts[i].tv_nsec;
        ts[i].tv_sec = t;
        ts[i].tv_nsec = nano;
      }
    }
  }

  // Which time(s) should we actually change?
  if (FLAG(a)^FLAG(m)) ts[!FLAG(m)].tv_nsec = UTIME_OMIT;

  // Loop through files on command line
  for (ss = toys.optargs; *ss;) {
    char *s = *ss++;

    if (!strcmp(s, "-")) {
      if (!futimens(1, ts)) continue;
    } else {
      struct stat st;

      // dialectsh: a policy is asked before the times of what is there change
      // (core/vp_open.c; a new file is asked about where it is made)
      // -h changes the link itself, otherwise the file it leads to
      if (!(FLAG(h) ? lstat(s, &st) : stat(s, &st))
          && (FLAG(h) ? vp_askreplace(s) : vp_askchange(s))) {
        perror_msg("cannot touch '%s'", s);
        continue;
      }
      if (!utimensat(AT_FDCWD, s, ts, FLAG(h)*AT_SYMLINK_NOFOLLOW)) continue;
      if (FLAG(c)) continue;
      // dialectsh: -h creates nothing (coreutils)
      if (FLAG(h)) {
        perror_msg("setting times of '%s'", s);
        continue;
      }
      if (access(s, F_OK) && (-1!=(fd = open(s, O_CREAT, 0666)))) {
        close(fd);
        if (toys.optflags) ss--;
        continue;
      }
    }
    perror_msg("cannot touch '%s'", s);
  }
}
