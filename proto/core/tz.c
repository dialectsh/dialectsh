// SPDX-License-Identifier: MIT
// Local time in a named zone without touching the process's TZ (MIT, our own code).
// A strand whose exported TZ differs from the process's needs its own zone; setenv+tzset would change every
// strand's local time at once. tz_local reads the zone the way glibc does: unset or ":" → /etc/localtime, "" → UTC
// (named "UTC" always), a leading ':' dropped, then a TZif file (absolute, or under /usr/share/zoneinfo) and else a
// POSIX TZ string (std offset [dst [offset] [,start[/time],end[/time]]]); what neither reads is UTC named after its
// leading letters. Zones are parsed once and kept (immutable, a small table shared by all strands). Leap seconds are
// not applied. A TZif file named by an absolute TZ is a file the script chose: under a policy it is opened through the
// open record (vp_sopen, an open event of mode "<"), so a denied path reads as no zone (UTC named after the text). The
// default /etc/localtime and the names under /usr/share/zoneinfo are the system's zone database and are not asked
// about. Only a regular file is read (a FIFO or a device would block or never end).
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <time.h>
#include <pthread.h>
#include <ctype.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <sys/stat.h>
#include "tz.h"
int vp_sopen(const char *p, int fl, int m);

typedef struct {
  int kind, m, w, d;
  long tm;
} Rule; // kind 'J' (1..365, no Feb 29), 'n' (0..365), 'M' (m.w.d)
typedef struct {
  char std[32], dst[32];
  long soff, doff;
  int hasdst, hasrule;
  Rule r[2];
} Posix; // offsets east of UTC
typedef struct {
  long off;
  int isdst;
  int ab;
} Type;
typedef struct Zone {
  char name[256];
  int nt, ntype;
  int64_t *tt;
  unsigned char *ix;
  Type *ty;
  char *ab;
  int nab;
  Posix ft;
  int hasft;
} Zone;

static Zone *zones[32];
static int nzones;
static pthread_mutex_t zmu = PTHREAD_MUTEX_INITIALIZER;

static int64_t daysfrom(int64_t y, int m, int d) {
  y -= m <= 2;
  int64_t era = (y >= 0 ? y : y - 399) / 400;
  int64_t yoe = y - era * 400;
  int64_t doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
  int64_t doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
  return era * 146097 + doe - 719468;
}
static int leap(int64_t y) {
  return (y % 4 == 0 && y % 100 != 0) || y % 400 == 0;
}
static const int mdays[12] = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};

// [+-]hh[:mm[:ss]] (hours up to 167, as POSIX's v3 extension allows for rule times; a long number stops at 1000)
static const char *hms(const char *p, long *out) {
  int neg = 0;
  if (*p == '+' || *p == '-')
    neg = *p++ == '-';
  if (!isdigit((unsigned char)*p))
    return 0;
  long h = 0;
  while (isdigit((unsigned char)*p))
    h = h < 1000 ? h * 10 + (*p++ - '0') : (p++, 1000);
  long m = 0, s = 0;
  if (*p == ':') {
    p++;
    if (!isdigit((unsigned char)*p))
      return 0;
    while (isdigit((unsigned char)*p))
      m = m < 1000 ? m * 10 + (*p++ - '0') : (p++, 1000);
    if (*p == ':') {
      p++;
      if (!isdigit((unsigned char)*p))
        return 0;
      while (isdigit((unsigned char)*p))
        s = s < 1000 ? s * 10 + (*p++ - '0') : (p++, 1000);
    }
  }
  if (h > 167 || m > 59 || s > 59)
    return 0;
  *out = (neg ? -1 : 1) * (h * 3600 + m * 60 + s);
  return p;
}
static const char *zname(const char *p, char *o) {
  int n = 0;
  if (*p == '<') {
    p++;
    while (*p && *p != '>') {
      if (n < 31)
        o[n++] = *p;
      p++;
    }
    if (*p != '>')
      return 0;
    p++;
  } else
    while (isalpha((unsigned char)*p)) {
      if (n < 31)
        o[n++] = *p;
      p++;
    }
  o[n] = 0;
  return n >= 3 ? p : 0;
}
static const char *rule(const char *p, Rule *r) {
  r->tm = 7200;
  if (*p == 'J') {
    p++;
    r->kind = 'J';
    if (!isdigit((unsigned char)*p))
      return 0;
    r->d = (int)strtol(p, (char **)&p, 10);
    if (r->d < 1 || r->d > 365)
      return 0;
  } else if (*p == 'M') {
    p++;
    r->kind = 'M';
    r->m = (int)strtol(p, (char **)&p, 10);
    if (*p++ != '.')
      return 0;
    r->w = (int)strtol(p, (char **)&p, 10);
    if (*p++ != '.')
      return 0;
    r->d = (int)strtol(p, (char **)&p, 10);
    if (r->m < 1 || r->m > 12 || r->w < 1 || r->w > 5 || r->d < 0 || r->d > 6)
      return 0;
  } else if (isdigit((unsigned char)*p)) {
    r->kind = 'n';
    r->d = (int)strtol(p, (char **)&p, 10);
    if (r->d > 365)
      return 0;
  } else
    return 0;
  if (*p == '/') {
    p = hms(p + 1, &r->tm);
    if (!p)
      return 0;
  }
  return p;
}
// 0: the whole string read; 1: only a leading name (glibc's UTC under that name); -1: nothing usable
static int posix(const char *p, Posix *z) {
  memset(z, 0, sizeof *z);
  const char *q = zname(p, z->std);
  if (!q) {
    int n = 0;
    while (isalpha((unsigned char)p[n]) && n < 31) {
      z->std[n] = p[n];
      n++;
    }
    z->std[n] = 0;
    return n ? 1 : -1;
  }
  long o;
  const char *q2 = hms(q, &o);
  if (!q2)
    return 1;
  z->soff = -o;
  p = q2;
  if (!*p)
    return 0;
  q = zname(p, z->dst);
  if (!q)
    return 0;
  z->hasdst = 1;
  z->doff = z->soff + 3600;
  p = q;
  // glibc's default: the US rule; it stays when what follows does not read (rules left unset or half read were used)
  z->hasrule = 1;
  z->r[0] = (Rule){'M', 3, 2, 0, 7200};
  z->r[1] = (Rule){'M', 11, 1, 0, 7200};
  if (*p && *p != ',') {
    q = hms(p, &o);
    if (!q)
      return 0;
    z->doff = -o;
    p = q;
  }
  if (*p == ',') {
    Rule a, b;
    q = rule(p + 1, &a);
    if (!q || *q != ',')
      return 0;
    q = rule(q + 1, &b);
    if (!q)
      return 0;
    z->r[0] = a;
    z->r[1] = b;
    p = q;
  }
  return 0;
}
// the UTC second a rule's local time happens in year y, the local clock then being off seconds east
// (as glibc: a year up to 1970 counts from 1970-01-01, with its own leap day)
static int64_t when(const Rule *r, int64_t y, long off) {
  int64_t d0 = y > 1970 ? daysfrom(y, 1, 1) : 0, d;
  if (r->kind == 'J')
    d = d0 + r->d - 1 + (leap(y) && r->d >= 60);
  else if (r->kind == 'n')
    d = d0 + r->d;
  else {
    int64_t f = d0;
    for (int i = 0; i < r->m - 1; i++)
      f += mdays[i] + (i == 1 && leap(y));
    int wd = (int)(((f % 7) + 11) % 7); /* 1970-01-01 was a Thursday */
    int64_t x = f + ((r->d - wd + 7) % 7) + (int64_t)(r->w - 1) * 7;
    int ml = mdays[r->m - 1] + (r->m == 2 && leap(y));
    while (x >= f + ml)
      x -= 7;
    d = x;
  }
  return d * 86400 + r->tm - off;
}
static void pzone(const Posix *z, int64_t t, long *off, int *isdst, const char **ab) {
  *off = z->soff;
  *isdst = 0;
  *ab = z->std;
  if (!z->hasdst)
    return;
  // past 2^56 s (two billion years; gmtime_r ends sooner) the rule's arithmetic would overflow: standard time
  if (t > ((int64_t)1 << 56) || t < -((int64_t)1 << 56))
    return;
  int64_t y;
  {
    int64_t days = t / 86400 - (t % 86400 < 0); /* the rules of the UTC year, as glibc takes them */
    int64_t lo = 1970 + (days / 365) - 2, hi = lo + 4;
    y = lo;
    for (int64_t k = lo; k <= hi; k++)
      if (daysfrom(k, 1, 1) <= days)
        y = k;
  }
  int64_t a = when(&z->r[0], y, z->soff), b = when(&z->r[1], y, z->doff);
  int in = a < b ? (t >= a && t < b) : !(t >= b && t < a);
  if (in) {
    *off = z->doff;
    *isdst = 1;
    *ab = z->dst;
  }
}

static int64_t be(const unsigned char *p, int n) {
  uint64_t v = 0;
  for (int i = 0; i < n; i++)
    v = (v << 8) | p[i];
  return n == 4 ? (int64_t)(int32_t)(uint32_t)v : (int64_t)v;
}
// ask: the path came from TZ itself (absolute), so a policy is asked about it
static int tzif(Zone *z, const char *path, int ask) {
  int fl = O_RDONLY | O_NONBLOCK | O_NOCTTY | O_CLOEXEC, fd = ask ? vp_sopen(path, fl, 0) : open(path, fl);
  if (fd < 0)
    return -1;
  struct stat st;
  if (fstat(fd, &st) || !S_ISREG(st.st_mode)) {
    close(fd);
    return -1;
  }
  unsigned char *b = 0;
  size_t n = 0, cap = 0;
  for (;;) {
    if (n + 65536 > cap) {
      cap = cap ? cap * 2 : 65536;
      if (cap > (1 << 22)) {
        free(b);
        close(fd);
        return -1;
      }
      unsigned char *nb = realloc(b, cap);
      if (!nb) {
        free(b);
        close(fd);
        return -1;
      }
      b = nb;
    }
    ssize_t r = read(fd, b + n, cap - n);
    if (r < 0 && errno == EINTR)
      continue;
    if (r < 0) {
      free(b);
      close(fd);
      return -1;
    }
    if (!r)
      break;
    n += (size_t)r;
  }
  close(fd);
  if (n < 44 || memcmp(b, "TZif", 4)) {
    free(b);
    return -1;
  }
  int ver = b[4];
  const unsigned char *h = b;
  size_t at = 0;
  int w = 4;
// the six counts: none negative or past the file (at most 4 MiB), so the sums below neither wrap nor overflow
#define CNT(i) ((int)be(h + 20 + 4 * (i), 4))
  for (int i = 0; i < 6; i++)
    if (CNT(i) < 0 || CNT(i) > (1 << 22)) {
      free(b);
      return -1;
    }
  if (ver >= '2') {
    size_t s1 = 44 + (size_t)CNT(3) * 5 + (size_t)CNT(4) * 6 + CNT(5) + (size_t)CNT(2) * 8 + CNT(1) + CNT(0);
    if (s1 + 44 > n || memcmp(b + s1, "TZif", 4)) {
      free(b);
      return -1;
    }
    h = b + s1;
    w = 8;
    for (int i = 0; i < 6; i++)
      if (CNT(i) < 0 || CNT(i) > (1 << 22)) {
        free(b);
        return -1;
      }
  }
  int isut = CNT(0), isstd = CNT(1), nleap = CNT(2), nt = CNT(3), nty = CNT(4), nch = CNT(5);
  at = (size_t)(h - b) + 44;
  size_t need = at + (size_t)nt * w + nt + (size_t)nty * 6 + nch + (size_t)nleap * (w + 4) + isstd + isut;
  if (nty < 1 || nty > 256 || nt < 0 || nch < 0 || need > n) {
    free(b);
    return -1;
  }
  z->nt = nt;
  z->ntype = nty;
  z->tt = malloc(sizeof(int64_t) * (nt ? nt : 1));
  z->ix = malloc(nt ? nt : 1);
  z->ty = malloc(sizeof(Type) * nty);
  z->ab = malloc(nch + 1);
  z->nab = nch;
  if (!z->tt || !z->ix || !z->ty || !z->ab) {
    free(b);
    return -1;
  }
  for (int i = 0; i < nt; i++)
    z->tt[i] = be(b + at + (size_t)i * w, w);
  at += (size_t)nt * w;
  for (int i = 0; i < nt; i++) {
    z->ix[i] = b[at + i];
    if (z->ix[i] >= nty) {
      free(b);
      return -1;
    }
  }
  at += nt;
  for (int i = 0; i < nty; i++) {
    z->ty[i].off = (long)be(b + at, 4);
    z->ty[i].isdst = b[at + 4];
    z->ty[i].ab = b[at + 5] < nch ? b[at + 5] : 0;
    at += 6;
  }
  memcpy(z->ab, b + at, nch);
  z->ab[nch] = 0;
  at += nch + (size_t)nleap * (w + 4) + isstd + isut;
  if (w == 8 && at < n && b[at] == '\n') {
    size_t e = at + 1;
    while (e < n && b[e] != '\n')
      e++;
    if (e < n && e - at - 1 < 200) {
      char ft[200];
      memcpy(ft, b + at + 1, e - at - 1);
      ft[e - at - 1] = 0;
      if (*ft && posix(ft, &z->ft) == 0)
        z->hasft = 1;
    }
  }
  free(b);
  return 0;
#undef CNT
}
static void zfree(Zone *z) {
  if (!z)
    return;
  free(z->tt);
  free(z->ix);
  free(z->ty);
  free(z->ab);
  free(z);
}
static const Zone *load(const char *name) {
  pthread_mutex_lock(&zmu);
  for (int i = 0; i < nzones; i++)
    if (!strcmp(zones[i]->name, name)) {
      Zone *z = zones[i];
      pthread_mutex_unlock(&zmu);
      return z;
    }
  pthread_mutex_unlock(&zmu);
  Zone *z = calloc(1, sizeof *z);
  if (!z)
    return 0;
  snprintf(z->name, sizeof z->name, "%s", name);
  int keep = strlen(name) < sizeof z->name; // (a longer name is never found by it: not kept in the table)
  // "" is UTC named "UTC" (glibc reads the zone file Universal, and names it "Universal" where tzdata-legacy is
  // missing); ":" the default zone
  const char *p = *name == ':' ? name + 1 : name;
  int utc = !*name;
  if (!*p && !utc)
    p = "/etc/localtime";
  int done = -1;
  if (*p && !strstr(p, "..")) {
    char path[512];
    if (*p == '/')
      snprintf(path, sizeof path, "%s", p);
    else
      snprintf(path, sizeof path, "/usr/share/zoneinfo/%s", p);
    done = tzif(z, path, *p == '/' && strcmp(p, "/etc/localtime"));
  }
  if (done) {
    free(z->tt);
    free(z->ix);
    free(z->ty);
    free(z->ab);
    z->tt = 0;
    z->ix = 0;
    z->ty = 0;
    z->ab = 0;
    z->nt = 0;
    z->ntype = 0;
    int r = *p ? posix(p, &z->ft) : -1;
    if (r < 0) {
      memset(&z->ft, 0, sizeof z->ft);
      strcpy(z->ft.std, "UTC");
    }
    z->hasft = 1;
  }
  pthread_mutex_lock(&zmu);
  for (int i = 0; i < nzones; i++)
    if (!strcmp(zones[i]->name, name)) {
      Zone *o = zones[i];
      pthread_mutex_unlock(&zmu);
      return o;
    } // (another strand loaded it: a small leak once)
  if (keep && nzones < 32) {
    zones[nzones++] = z;
    pthread_mutex_unlock(&zmu);
    return z;
  }
  pthread_mutex_unlock(&zmu);
  // the table is full: the zone is this strand's spare, freed when the next one comes (a loop over TZ values kept
  // every zone before); a tm_zone from it lives until then
  static __thread Zone *spare;
  zfree(spare);
  spare = z;
  return z;
}

// t as local time in zone z
static int tz_at(const Zone *z, time_t t, struct tm *tm) {
  long off = 0;
  int isdst = 0;
  const char *ab = "UTC";
  if (z->ntype && (z->nt == 0 || t < z->tt[0])) {
    const Type *y = &z->ty[0];
    off = y->off;
    isdst = y->isdst;
    ab = z->ab + y->ab;
  } else if (z->ntype && (t < z->tt[z->nt - 1] || !z->hasft)) {
    int lo = 0, hi = z->nt - 1;
    while (lo < hi) {
      int m = (lo + hi + 1) / 2;
      if (z->tt[m] <= t)
        lo = m;
      else
        hi = m - 1;
    }
    const Type *y = &z->ty[z->ix[lo]];
    off = y->off;
    isdst = y->isdst;
    ab = z->ab + y->ab;
  } else
    pzone(&z->ft, (int64_t)t, &off, &isdst, &ab);
  time_t l;
  // tm stays as it was when the year does not fit an int (glibc's gmtime_r fills in half of it first; mktime's callers
  // tell its error from -1, a second before 1970, by tm_wday)
  struct tm r;
  if (__builtin_add_overflow(t, (time_t)off, &l) || !gmtime_r(&l, &r))
    return -1;
  *tm = r;
  tm->tm_isdst = isdst;
  tm->tm_gmtoff = off;
  tm->tm_zone = ab;
  return 0;
}
int tz_local(const char *tz, time_t t, struct tm *tm) {
  const Zone *z = load(tz ? tz : "/etc/localtime");
  return z ? tz_at(z, t, tm) : -1;
}

// tm->tm_isdst 1 or 0 picks that side of a repeated hour; a time in a gap moves by the jump
static time_t tz_mk(const Zone *z, struct tm *tm) {
  int64_t y = tm->tm_year + 1900LL, mon = tm->tm_mon;
  y += mon / 12;
  mon %= 12;
  if (mon < 0) {
    mon += 12;
    y--;
  }
  int64_t loc = (daysfrom(y, (int)mon + 1, 1) + tm->tm_mday - 1) * 86400 + (int64_t)tm->tm_hour * 3600 +
                (int64_t)tm->tm_min * 60 + tm->tm_sec;
  struct tm a, b;
  if (tz_at(z, (time_t)loc, &a))
    return -1;
  time_t t = (time_t)(loc - a.tm_gmtoff);
  if (tz_at(z, t, &b))
    return -1;
  if (b.tm_gmtoff != a.tm_gmtoff) {
    time_t t2 = (time_t)(loc - b.tm_gmtoff);
    struct tm c;
    if (!tz_at(z, t2, &c) && c.tm_gmtoff == b.tm_gmtoff)
      t = t2;
  }
  // a repeated hour: both readings are right, tm_isdst says which one. The offsets a day before and after are tried
  // too: when loc and t both fall after the change (Europe/Prague's 02:30 on its last Sunday of October), a and b are
  // the same side and the other is found only there
  if (tm->tm_isdst >= 0) {
    struct tm c;
    if (!tz_at(z, t, &c) && c.tm_isdst != (tm->tm_isdst > 0)) {
      long offs[4] = {a.tm_gmtoff, b.tm_gmtoff, a.tm_gmtoff, b.tm_gmtoff};
      if (!tz_at(z, (time_t)(loc - 86400), &c))
        offs[2] = c.tm_gmtoff;
      if (!tz_at(z, (time_t)(loc + 86400), &c))
        offs[3] = c.tm_gmtoff;
      for (int i = 0; i < 4; i++) {
        struct tm d;
        time_t u = (time_t)(loc - offs[i]);
        if (u != t && !tz_at(z, u, &d) && d.tm_gmtoff == offs[i] && d.tm_isdst == (tm->tm_isdst > 0)) {
          t = u;
          break;
        }
      }
    }
  }
  if (tz_at(z, t, tm))
    return -1;
  return t;
}

time_t tz_mktime(const char *tz, struct tm *tm) {
  const Zone *z = load(tz ? tz : "/etc/localtime");
  return z ? tz_mk(z, tm) : -1;
}

char *vp_getenv(const char *);
struct tm *vp_localtime_r(const time_t *t, struct tm *tm) {
  return tz_local(vp_getenv("TZ"), *t, tm) ? 0 : tm;
}
struct tm *vp_localtime(const time_t *t) {
  static __thread struct tm b;
  return vp_localtime_r(t, &b);
}
time_t vp_mktime(struct tm *tm) {
  return tz_mktime(vp_getenv("TZ"), tm);
}
void vp_tzset(void) {
}
// strftime for applets: %s from the broken-down time and its own offset (the C library's %s goes through mktime in the
// process's zone, so date -u +%s was an hour off in Europe/Prague), with any flags or width, padded as the GNU tools
// pad it (zeros by default: date +%10s; core/compat.c). With
// another C library than glibc, strftime is dialectsh's own (core/compat.c), which takes %Z from tm_zone.
#include "compat.h"
#include <langinfo.h>
// With l (vp_timelocale), the names and %c %x %X %r %p of that LC_TIME; 0 is the C locale
size_t vp_tbstrftime_l(char *b, size_t n, const char *f, const struct tm *tm, locale_t l) {
  if (!strchr(f, 's'))
    return l ? strftime_l(b, n, f, tm, l) : strftime(b, n, f, tm);
  int64_t t = (daysfrom(tm->tm_year + 1900LL, tm->tm_mon + 1, 1) + tm->tm_mday - 1) * 86400 +
              (int64_t)tm->tm_hour * 3600 + tm->tm_min * 60 + tm->tm_sec - tm->tm_gmtoff;
  char *g = dsh_strftime_epoch(f, (long long)t, 1);
  if (!g)
    return 0;
  size_t r = l ? strftime_l(b, n, g, tm, l) : strftime(b, n, g, tm);
  free(g);
  return r;
}
size_t vp_tbstrftime(char *b, size_t n, const char *f, const struct tm *tm) {
  return vp_tbstrftime_l(b, n, f, tm, 0);
}
// The LC_TIME of date, ls -l and awk's strftime: the applet's LC_ALL, else LC_TIME, else LANG (sort -M's choice), so
// names and %c %x %X %r %p follow it as in GNU date, GNU ls and gawk. Owned by the applet (vp_applet_locale). 0, the C
// locale, for C, POSIX, unset or a locale this system lacks; and always with another C library than glibc (dialectsh's
// own strftime prints the C names there: core/compat.c) or in a build without locale support (DSH_LOCALE=0)
locale_t vp_applet_locale(int mask, const char *name);
locale_t vp_timelocale(void) {
#if DSH_LOCALE && defined(__GLIBC__)
  const char *n = vp_getenv("LC_ALL");
  if (!n || !*n)
    n = vp_getenv("LC_TIME");
  if (!n || !*n)
    n = vp_getenv("LANG");
  if (!n || !*n || !strcmp(n, "C") || !strcmp(n, "POSIX"))
    return 0;
  return vp_applet_locale(LC_TIME_MASK, n);
#else
  return 0;
#endif
}
// glibc's date(1) format of l (_DATE_FMT, GNU date's default), or 0 for toybox's (the C locale's)
const char *vp_datefmt(locale_t l) {
#if DSH_LOCALE && defined(__GLIBC__)
  const char *f = l ? nl_langinfo_l(_DATE_FMT, l) : 0;
  return f && *f ? f : 0;
#else
  (void)l;
  return 0;
#endif
}
