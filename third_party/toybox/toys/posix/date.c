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
    %k "%_H"        %l "%_I"          %P am/pm             %q  quarter (1-4)
    %G %g year and short year of week %V
    %x locale date  %X locale time    %c locale date/time  %s  unix epoch time

    After the % may come flags, - (no padding), _ (blanks), 0 (zeros), + (zeros,
    and a + before a year over 9999), ^ (capitals), # (the other case), and a
    width. (dialectsh: as GNU date)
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
    if (*t != LLONG_MAX && t2 == *t+1) TT.nano = now.tv_nsec;
  }
  if (new_tz) {
    if (old_tz) setenv("TZ", old_tz, 1);
    else unsetenv("TZ");
  }
}

// (dialectsh: the LC_TIME of +FORMAT and of the default format, as GNU date:
// names and %c %x %X %r %p; 0 is the C locale, always for -I and parsing)
static _Thread_local locale_t date_time;

// (dialectsh: the conversions of +FORMAT as GNU date has them, flags, width and
// letters alike, whatever the C library's strftime knows: it is asked only for
// names, for the locale's own formats and for the week-based year)

// One conversion: %, flags, width, colons or E or O, letter
struct date_spec {
  char *start, *end;     // the text of it, for one that GNU does not know
  char flag, mod, conv;  // the last of - _ 0 +, E or O, the letter
  int upper, swap, width, colons;
};

static void date_fill(int c, long long n)
{
  while (n-->0) xputc(c);
}

// Text, padded with blanks (with zeros after the flags 0 and +)
static void date_text(struct date_spec *sp, char *s, int len)
{
  int i;

  if (sp->flag != '-')
    date_fill((sp->flag=='0' || sp->flag=='+') ? '0' : ' ', sp->width-len);
  for (i = 0; i<len; i++) xputc(sp->upper ? toupper(s[i]) : s[i]);
}

// Sign and digits, padded to the width or, without one, to min characters. year: the most a
// year (9999) or a century or short year (99) shows without a + under that flag
static void date_number(struct date_spec *sp, int neg, unsigned long long n,
  int min, int pad, int year)
{
  char buf[32], sign = neg ? '-' : 0;
  int len = sprintf(buf, "%llu", n), width = sp->width ? : min;

  if (sp->flag) pad = sp->flag;
  if (pad=='+' && year && !neg && (n>year || sp->width>(year>99 ? 4 : 2)))
    sign = '+';
  if (pad=='-') width = 0;
  width -= len+!!sign;
  if (pad=='_') date_fill(' ', width);
  if (sign) xputc(sign);
  if (pad!='_') date_fill('0', width);
  xputsn(buf);
}

// %N: as many digits as the width says; - takes the zeros at the end away (but
// %-N alone is %N, as GNU), and _ makes them blanks
static void date_nano(struct date_spec *sp)
{
  char buf[16];
  int digits = sp->width ? : 9, len = digits<9 ? digits : 9;
  int flag = sp->end-sp->start==3 && !sp->width && sp->flag=='-' ? 0 : sp->flag;

  sprintf(buf, "%09u", TT.nano);
  if (flag=='_' || flag=='-')
    while (len>1 && buf[len-1]=='0') len--;
  xprintf("%.*s", len, buf);
  if (flag!='-') date_fill(flag=='_' ? ' ' : '0', digits-len);
}

// %z %:z %::z %:::z (as short as it can be)
static void date_zone(struct date_spec *sp, long off)
{
  long a = labs(off), h = a/3600, m = a/60%60, s = a%60;
  char buf[64];
  int len, width, colons = sp->colons;

  if (colons==3) colons = s ? 2 : !!m;
  if (!sp->colons) len = sprintf(buf, "%ld", h*100+m);
  else {
    len = sprintf(buf, "%ld", h);
    if (colons) len += sprintf(buf+len, ":%02ld", m);
    if (colons>1) sprintf(buf+len, ":%02ld", s);
  }
  len = strlen(buf)+1;
  width = sp->width ? : sp->colons ? 3+3*colons : 5;
  if (sp->flag=='-') width = 0;
  if (sp->flag=='_') date_fill(' ', width-len);
  xputc(off<0 ? '-' : '+');
  if (sp->flag!='_') date_fill('0', width-len);
  xputsn(buf);
}

// What strftime makes of one conversion, in out (0 bytes: nothing)
static char *date_ask(char *out, int len, char *fmt, struct tm *tm, locale_t loc)
{
  if (!vp_tbstrftime_l(out, len, fmt, tm, loc)) *out = 0;

  return out;
}

static long long date_count(char *fmt, struct tm *tm)
{
  char buf[64];

  return atoll(date_ask(buf, sizeof(buf), fmt, tm, 0));
}

// Is E or O before this letter something GNU date knows?
static int date_modifier(int mod, int conv)
{
  return !mod || (conv && !strchr(mod=='E' ? "aAbBdDeFgGhHIjklmMNSUVwW"
    : "aAcDFxX", conv));
}

static void date_conv(struct date_spec *sp, struct tm *tm)
{
  long long year = tm->tm_year+1900LL, n;
  unsigned long long y = year<0 ? -year : year;
  char buf[1024], fmt[4] = {'%', sp->conv, 0}, c = sp->conv;
  int hour = tm->tm_hour%12 ? : 12, i;

  if (!date_modifier(sp->mod, c)) c = 0;

  // The locale's own years and names (%EY, %OB) are what strftime says, and the
  // Persian digits of %Od, which GNU date prints in all its versions; those of
  // other locales (ja_JP, my_MM) only up to 9.7, so they are ASCII here
  if (sp->mod && c && strchr("cCxXyYbBhdeHkIlmMSuwUVW", c)) {
    char mod[4] = {'%', sp->mod, c, 0};

    date_ask(buf, sizeof(buf), mod, tm, date_time);
    if (sp->mod=='O' && buf[0]=='\xdb' && (buf[1]&0xf0)==0xb0)
      return date_text(sp, buf, strlen(buf));
    if (*buf && *buf!='%') {
      strcpy(fmt, mod);
      if (sp->mod=='E' && strchr("CyY", c))
        return date_text(sp, buf, strlen(buf));
    }
  }

  if (c=='Y') date_number(sp, year<0, y, 4, '0', 9999);
  else if (c=='C') date_number(sp, year<0, y/100, 2, '0', 99);
  else if (c=='y') date_number(sp, 0, y%100, 2, '0', 99);
  else if (c=='G' || c=='g') {
    n = date_count("%G", tm);
    if (c=='G') date_number(sp, n<0, llabs(n), 4, '0', 9999);
    else date_number(sp, 0, llabs(n)%100, 2, '0', 99);
  } else if (c=='F') {
    struct date_spec part = *sp;

    // the year takes what the width leaves
    if (!sp->flag && !sp->width) part.flag = '+', part.width = 4;
    else part.width = sp->width>6 ? sp->width-6 : 0;
    date_number(&part, year<0, y, 0, '0', 9999);
    xprintf("-%02d-%02d", tm->tm_mon+1, tm->tm_mday);
  } else if (c=='q') date_number(sp, 0, tm->tm_mon/3+1, 1, '0', 0);
  else if (c=='m') date_number(sp, 0, tm->tm_mon+1, 2, '0', 0);
  else if (c=='d') date_number(sp, 0, tm->tm_mday, 2, '0', 0);
  else if (c=='e') date_number(sp, 0, tm->tm_mday, 2, '_', 0);
  else if (c=='j') date_number(sp, 0, tm->tm_yday+1, 3, '0', 0);
  else if (c=='H') date_number(sp, 0, tm->tm_hour, 2, '0', 0);
  else if (c=='k') date_number(sp, 0, tm->tm_hour, 2, '_', 0);
  else if (c=='I') date_number(sp, 0, hour, 2, '0', 0);
  else if (c=='l') date_number(sp, 0, hour, 2, '_', 0);
  else if (c=='M') date_number(sp, 0, tm->tm_min, 2, '0', 0);
  else if (c=='S') date_number(sp, 0, tm->tm_sec, 2, '0', 0);
  else if (c=='w') date_number(sp, 0, tm->tm_wday, 1, '0', 0);
  else if (c=='u') date_number(sp, 0, tm->tm_wday ? : 7, 1, '0', 0);
  else if (c=='U')
    date_number(sp, 0, (tm->tm_yday+7-tm->tm_wday)/7, 2, '0', 0);
  else if (c=='W')
    date_number(sp, 0, (tm->tm_yday+7-(tm->tm_wday+6)%7)/7, 2, '0', 0);
  else if (c=='V') date_number(sp, 0, date_count("%V", tm), 2, '0', 0);
  else if (c=='s') {
    n = date_count("%s", tm);
    date_number(sp, n<0, llabs(n), 1, '0', 0);
  } else if (c=='N') date_nano(sp);
  else if (c=='z') date_zone(sp, tm->tm_gmtoff);
  else if (c=='%' && sp->end-sp->start==2 && sp->end[-1]=='%') xputc('%');
  else if (c && strchr("aAbBhcDnpPrRtTxXZ", c)) {
    if (c=='D') sprintf(buf, "%02d/%02d/%02d", tm->tm_mon+1, tm->tm_mday,
      (int)(y%100));
    else date_ask(buf, sizeof(buf), fmt, tm, date_time);
    // # is the other case: small letters for PM and the zone, else capitals
    if (sp->swap && strchr("aAbBh", c)) sp->upper = 1;
    if (c=='P' || (sp->swap && strchr("pZ", c))) {
      sp->upper = 0;
      for (i = 0; buf[i]; i++) buf[i] = tolower(buf[i]);
    }
    date_text(sp, buf, strlen(buf));
  // Any other stays as it is written, as GNU
  } else date_text(sp, sp->start, sp->end-sp->start);
}

// Print the date in this format, and a newline
static void puts_time(char *fmt, struct tm *tm)
{
  char *s = fmt;
  int i;

  while (*s) {
    struct date_spec sp = {s};

    if (*s != '%') {
      xputc(*s++);
      continue;
    }
    for (s++; *s && strchr("-_0+^#", *s); s++) {
      if (*s=='^') sp.upper = 1;
      else if (*s=='#') sp.swap = 1;
      else sp.flag = *s;
    }
    for (; isdigit(*s); s++)
      sp.width = sp.width>(INT_MAX-9)/10 ? INT_MAX : sp.width*10+*s-'0';
    if (*s=='E' || *s=='O') sp.mod = *s++;
    // (colons before anything but z are no conversion)
    i = sp.mod ? 0 : strspn(s, ":");
    if (i && i<4 && s[i]=='z') sp.colons = i, s += i;
    // (a % that ends the format has no letter, and one after flags or a width
    // begins the next conversion)
    if ((sp.conv = *s) && (*s!='%' || s==sp.start+1)) s++;
    sp.end = s;
    date_conv(&sp, tm);
  }
  xputc('\n');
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

  tm = xlocaltime(&t);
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
