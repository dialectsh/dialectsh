/* date.c - set/get the date
 *
 * Copyright 2012 Andre Renaud <andre@bluewatersys.com>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/date.html
 *
 * Note: setting a 2 year date is 50 years back/forward from today,
 * not posix's hardwired magic dates.

USE_DATE(NEWTOY(date, ">1\375(debug)f(file):\376(rfc-3339):R(rfc-email)(rfc-822)(rfc-2822)d(date):I(iso-8601):;r(reference):s(set):u(utc)(universal)[!dr][!df][-IR\376]", TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config DATE
  bool "date"
  default y
  help
    usage: date [-Ru] [-I[RES]] [--rfc-3339=RES] [-r FILE] [-d DATE] [+DISPLAY_FORMAT] [SET]

    Set/get the current date/time. With no SET shows the current date.

    -d	Show DATE instead of current time (convert date format)
    -I[RES]	ISO 8601 with RESolution date/hours/minutes/seconds/ns (or a prefix)
    -R	RFC 5322 (email) format: Mon, 14 Aug 2006 02:34:56 -0600
    --rfc-3339=RES	RFC 3339 with RESolution date/seconds/ns: 2006-08-14 02:34:56-06:00
    -r	Use modification time of FILE instead of current date
    -s DATE	Set the system clock to DATE.
    -u	Use UTC instead of current timezone

    Supported input formats:

    MMDDhhmm[[CC]YY][.ss]     POSIX
    @UNIXTIME[.FRACTION]      seconds since midnight 1970-01-01
    YYYY-MM-DD [hh:mm[:ss]]   ISO 8601
    hh:mm[:ss]                24-hour time today
    Mar 10 12:00:00 2026 GMT  openssl (dialectsh, as GNU date: also RFC 2822
    01 Mar 2026 11:00:03 +0100, Mar 10 2026, 10 Mar 2026, 2026/03/10, YYYYMMDD,
    date's own output Tue Mar 10 12:00:00 CET 2026, and the same without the
    zone, asctime's Tue Mar 10 12:00:00 2026, as local time)

    All input formats can be followed by fractional seconds, and/or a UTC
    offset such as -0800. (dialectsh) A zone name may stand there instead, or
    in date's own output: UTC, GMT, UT or Z; a name $TZ gives that date (CET or
    CEST in Europe/Prague: it picks that side of a repeated hour), with -u also
    one of the $TZ that -u replaced; or the US names of RFC 5322, EST EDT CST
    CDT MST MDT PST PDT. Any other name is a bad date: give a numeric offset
    instead. Relative items as GNU date reads them:
    [+-]N year|month|fortnight|week|day|hour|minute|second [ago], next/last/this
    UNIT or WEEKDAY, tomorrow, yesterday, today, now. Relative items alone count
    from now. After a clock time a signed number is a UTC offset of at
    most 24 hours. Use "30 minutes" to add half an hour.

    All input formats can be preceded by TZ="id" to set the input time zone
    separately from the output time zone. Otherwise $TZ sets both.

    +FORMAT specifies display format string using strftime(3) syntax:

    %% literal %             %n newline              %t tab
    %S seconds (00-60)       %M minute (00-59)       %m month (01-12)
    %H hour (0-23)           %I hour (01-12)         %p AM/PM
    %y short year (00-99)    %Y year                 %C century
    %a short weekday name    %A weekday name         %u day of week (1-7, 1=mon)
    %b short month name      %B month name           %Z timezone name
    %j day of year (001-366) %d day of month (01-31) %e day of month ( 1-31)
    %N nanosec (output only)

    %U Week of year (0-53 start Sunday)   %W Week of year (0-53 start Monday)
    %V Week of year (1-53 start Monday, week < 4 days not part of this year)

    %F "%Y-%m-%d"   %R "%H:%M"        %T "%H:%M:%S"        %z  timezone (-0800)
    %D "%m/%d/%y"   %r "%I:%M:%S %p"  %h "%b"              %:z timezone (-08:00)
    %x locale date  %X locale time    %c locale date/time  %s  unix epoch time
*/

#define FOR_date
#include "toys.h"

GLOBALS(
  char *s, *r, *I, *D, *d, *rfc, *f, *utz;

  unsigned nano;
)

// Handles any leading `TZ="blah" ` in the input string.
// (dialectsh: isd for -d, read as GNU date reads its -d argument)
static void parse_date(char *str, time_t *t, int isd)
{
  char *new_tz = NULL, *old_tz QUIET, *s = str;

  if (!strncmp(str, "TZ=\"", 4)) {
    // Extract the time zone and skip any whitespace.
    new_tz = str+4;
    if (!(str = strchr(new_tz, '"'))) xvali_date(0, s);
    *str++ = 0;
    while (isspace(*str)) str++;

    // Switch $TZ.
    old_tz = getenv("TZ");
    setenv("TZ", new_tz, 1);
    tzset();
  }
  // (dialectsh: a date of relative items only, as now or 1 day, keeps the
  // clock's nanoseconds, as GNU date: the result moves with the base)
  {
    struct timespec now;
    time_t t2;
    unsigned n2;

    clock_gettime(CLOCK_REALTIME, &now);
    *t = now.tv_sec;
    t2 = now.tv_sec+1;
    xparsedate_tz(str, t, &TT.nano, isd ? 2 : 1, TT.utz);
    xparsedate_tz(str, &t2, &n2, isd ? 2 : 1, TT.utz);
    if (t2 == *t+1) TT.nano = now.tv_nsec;
  }
  if (new_tz) {
    if (old_tz) setenv("TZ", old_tz, 1);
    else unsetenv("TZ");
  }
}

// (dialectsh: the LC_TIME of +FORMAT and of the default format, as GNU date:
// names and %c %x %X %r %p; 0 is the C locale, always for -I and parsing)
static _Thread_local locale_t date_time;

// (dialectsh: strftime of fmt into out, n bytes; a leading blank tells an
// empty result, which GNU date prints, from one that does not fit. out has a
// byte more than n for the blank, so the result may still be n-1 bytes)
static void date_strftime(char *out, size_t n, char *fmt, struct tm *tm)
{
  char *f = xmprintf(" %s", fmt);

  if (!vp_tbstrftime_l(out, n+1, f, tm, date_time))
    error_exit("bad format '%s'", fmt);
  memmove(out, out+1, strlen(out));
  free(f);
}

// (dialectsh: a year before 1000 in %Y, %C and %F has GNU date's width, as
// 0001-01-01, not the C library's 1-01-01: fmt with those years written out,
// or fmt itself)
static char *date_year(char *fmt, struct tm *tm)
{
  long long y = tm->tm_year+1900LL;
  char *s, *out, *o, yy[8];

  if (y<0 || y>999 || !strpbrk(fmt, "YCF")) return fmt;
  o = out = xmalloc(5*strlen(fmt)+1);
  sprintf(yy, "%04lld", y);
  for (s = fmt; *s; s++) {
    if (*s != '%' || !s[1]) *o++ = *s;
    else if (*++s == 'Y') o = stpcpy(o, yy);
    else if (*s == 'C') o += sprintf(o, "%02lld", y/100);
    else if (*s == 'F') o = stpcpy(stpcpy(o, yy), "-%m-%d");
    else *o++ = '%', *o++ = *s;
  }
  *o = 0;

  return out;
}

// Print strftime plus %N and %:z escape(s). Note: modifies fmt in those cases.
static void puts_time(char *fmt, struct tm *tm)
{
  char *s, *snap, *out, *given = fmt, *yfmt = fmt = date_year(fmt, tm);

  for (s = fmt;;s++) {
    long n = 0;

    // Find next %N/%:z or end of format string.
    if (*(snap = s)) {
      if (*s != '%') continue;
      // (dialectsh: a % that ends the format is left to strftime, not read
      // past; %0N is the default 9 digits, as GNU date)
      if (!*++s) {
        s--;
        continue;
      }
      if (*s == 'N') n = 9;
      else if (isdigit(*s) && s[1] == 'N') n = (*s++-'0') ?: 9;
      else if (*s == ':' && s[1] == 'z') s++, n++;
      // (dialectsh: %::z, hours, minutes and seconds, as GNU)
      else if (*s == ':' && s[1] == ':' && s[2] == 'z') s += 2, n = 2;
      // (and %:::z, as short as it can be: +05:30, +00)
      else if (!strncmp(s, ":::z", 4)) s += 3, n = 3;
      else continue;
    }

    // Only modify input string if needed (default format is constant string).
    if (*s) *snap = 0;
    // Do we have any regular work for strftime to do?
    out = toybuf;
    if (*fmt) {
      date_strftime(out, sizeof(toybuf)-12, fmt, tm);
      out += strlen(out);
    }
    // Do we have any custom formatting to append to that?
    if (*s == 'N') {
      sprintf(out, "%09u", TT.nano);
      out[n] = 0;
    } else if (*s == 'z' && n == 3) {
      long off = tm->tm_gmtoff, a = labs(off);

      out += sprintf(out, "%c%02ld", off < 0 ? '-' : '+', a/3600);
      if (a%3600) out += sprintf(out, ":%02ld", a%3600/60);
      if (a%60) sprintf(out, ":%02ld", a%60);
    } else if (*s == 'z') {
      strftime(out, 10, "%z", tm);
      memmove(out+4, out+3, strlen(out+3)+1);
      out[3] = ':';
      if (n == 2) sprintf(out+6, ":%02ld", labs(tm->tm_gmtoff)%60);
    }
    xputsn(toybuf);
    if (!*s || !*(fmt = s+1)) break;
  }
  xputc('\n');
  if (yfmt != given && CFG_TOYBOX_FREE) free(yfmt);
}

// (dialectsh: GNU date's argmatch: an exact name or an unambiguous prefix of
// one of the names in ARGS, else GNU's message and status 1)
static int date_argmatch(char *arg, char **names, int n, char *opt)
{
  int i, len = strlen(arg), found = -1, amb = 0;

  for (i = 0; i<n; i++) {
    if (!strcmp(arg, names[i])) return i;
    if (!strncmp(arg, names[i], len)) {
      if (found<0) found = i;
      else amb++;
    }
  }
  if (found>=0 && !amb) return found;
  fprintf(stderr, "date: %s argument '%s' for '%s'\nValid arguments are:\n",
    found<0 ? "invalid" : "ambiguous", arg, opt);
  for (i = 0; i<n; i++) fprintf(stderr, "  - '%s'\n", names[i]);
  fprintf(stderr, "Try 'date --help' for more information.\n");
  toys.exitval = 1;
  xexit();
}

// (dialectsh: the operand that sets the clock, MMDDhhmm[[CC]YY][.ss])
static int date_posix(char *s)
{
  size_t n = strspn(s, "0123456789");

  if (n != 8 && n != 10 && n != 12) return 0;
  // (the month, day, hour and minute in range: date 13011230 is invalid)
  {
    int v[4], i;

    for (i = 0; i < 4; i++) v[i] = (s[2*i]-'0')*10+s[2*i+1]-'0';
    if (v[0] < 1 || v[0] > 12 || v[1] < 1 || v[1] > 31 || v[2] > 23 || v[3] > 59)
      return 0;
  }
  if (s[n] == '.') return strspn(s+n+1, "0123456789") == 2 && !s[n+3];

  return !s[n];
}

void date_main(void)
{
  char *default_format = "%a %b %e %H:%M:%S %Z %Y",
    *setdate = *toys.optargs, *format_string = default_format, *tz = NULL;
  time_t t;
  struct tm *tm;

  // (dialectsh: -I, -R and --rfc-3339 as GNU date's, always in the C locale;
  // the last of them wins; with +FORMAT too, GNU's error)
  if (FLAG(I)) {
    char *iso_formats[] = {"%FT%H%:z","%FT%R%:z","%F","%FT%T%:z","%FT%T,%N%:z"},
      *names[] = {"hours", "minutes", "date", "seconds", "ns"};

    format_string = xstrdup(iso_formats[TT.I ? date_argmatch(TT.I, names, 5,
      "--iso-8601") : 2]);
  } else if (FLAG(R)) format_string = xstrdup("%a, %d %b %Y %H:%M:%S %z");
  else if (FLAG(X7E)) {
    char *rfc_formats[] = {"%F","%F %T%:z","%F %T.%N%:z"},
      *names[] = {"date", "seconds", "ns"};

    format_string = xstrdup(rfc_formats[date_argmatch(TT.rfc, names, 3,
      "--rfc-3339")]);
  }

  if (FLAG(u)) {
    tz = getenv("TZ");
    // (dialectsh: the names of the zone -u replaced are read too, so that
    // date -u -d "$(date)" works; ":" is the default zone)
    TT.utz = tz ? xstrdup(tz) : ":";
    setenv("TZ", "UTC", 1);
    tzset();
  }

  if (TT.d) parse_date(TT.d, &t, 1);
  else {
    struct timespec ts;
    struct stat st;

    if (TT.r) {
      xstat(TT.r, &st);
      ts = st.st_mtim;
    } else clock_gettime(CLOCK_REALTIME, &ts);

    t = ts.tv_sec;
    TT.nano = ts.tv_nsec;
  }

  // (dialectsh: as GNU date, with -d or -r an operand is a +FORMAT and -s is
  // refused; the operand that sets the clock is MMDDhhmm[[CC]YY][.ss] only,
  // so "date -I hours" or "date tomorrow" is a bad date, not a new clock)
  if (TT.d || TT.r || FLAG(f)) {
    if (setdate && *setdate != '+') {
      toys.exitval = 1;
      error_exit("the argument '%s' lacks a leading '+';\nwhen using an option"
        " to specify date(s), any non-option\nargument must be a format string"
        " beginning with '+'\nTry 'date --help' for more information.", setdate);
    }
    if (FLAG(s)) {
      toys.exitval = 1;
      error_exit("the options to print and set the time may not be used "
        "together\nTry 'date --help' for more information.");
    }
  }
  if (setdate && *setdate != '+' && !date_posix(setdate)) {
    toys.exitval = 1;
    error_exit("invalid date '%s'", setdate);
  }

  if (FLAG(s)) {
    if (setdate) help_exit("can't set two dates at once");
    setdate = TT.s;
  }

  // Fall through to display if no arguments
  if (!setdate);
  // Supplying a format argument means display
  else if (toys.optc && *toys.optargs[0] == '+') {
    if (format_string != default_format) {
      toys.exitval = 1;
      error_exit("multiple output formats specified");
    }
    format_string = toys.optargs[0]+1;
  }

  // Set the date
  else {
    struct timeval tv;

    parse_date(setdate, &t, 0);
    tv.tv_sec = t;
    tv.tv_usec = TT.nano/1000;
    if (settimeofday(&tv, NULL) < 0) perror_msg("cannot set date");
  }

  if (!(tm = localtime(&t))) error_exit("time %lld is out of range", (long long)t);
  // (dialectsh: a named LC_TIME on glibc, GNU date's default format is the
  // locale's, _DATE_FMT; -I stays in the C locale)
  date_time = 0;
#if DSH_LOCALE
  if (!(toys.optflags & (FLAG_I|FLAG_R|FLAG_X7E)) && (date_time = vp_timelocale())
      && format_string == default_format && vp_datefmt(date_time))
    format_string = xstrdup(vp_datefmt(date_time));
#endif
  // (dialectsh: -f FILE, a date for each line, as GNU: a bad one is told and
  // the status is 1)
  if (FLAG(f)) {
    FILE *fp = strcmp(TT.f, "-") ? fopen(TT.f, "r") : stdin;
    char *line;
    int bad;

    if (!fp) perror_exit("%s", TT.f);
    while ((line = xgetline(fp))) {
      WOULD_EXIT(bad, parse_date(line, &t, 1));
      if (bad) toys.exitval = 1;
      else if (!(tm = localtime(&t))) error_msg("time %lld is out of range", (long long)t);
      else puts_time(format_string, tm);
      free(line);
    }
    if (fp != stdin) fclose(fp);
  } else puts_time(format_string, tm);

  if (FLAG(u)) {
    if (tz) setenv("TZ", tz, 1);
    else unsetenv("TZ");
    tzset();
  }
  if (CFG_TOYBOX_FREE && (toys.optflags & (FLAG_I|FLAG_R|FLAG_X7E)))
    free(format_string);
}
