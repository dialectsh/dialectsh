// SPDX-License-Identifier: MIT
// fuzz_tz.c - core/tz.c, dialectsh's own local-time code (a strand's TZ without the process's): its TZif reader and
// POSIX TZ parser, then local time (tz_at) and mktime (tz_mk) in the zone read, at times from the input and around
// its transitions. The file is included, so its static functions are reachable. A zone name without a '/' also
// goes through load (the zone table, the zoneinfo directory, the spare zone once the table is full). Input: a kind
// byte (bit 0: TZif, else a TZ string), 8 bytes of a time, 6 bytes of a broken-down time, the rest. MIT
#define _GNU_SOURCE
#include <sys/mman.h>
#include <unistd.h>
#include "../../core/tz.c"
// tz.c asks the policy through vp_sopen for an absolute TZ path; the harness has no policy
int vp_sopen(const char *p, int fl, int m) {
  return open(p, fl, m);
}
#include "fz.h"
char *vp_getenv(const char *k) {
  (void)k;
  return NULL;
}
// vp_tbstrftime_l (LC_TIME glue, not fuzzed here) calls compat.c's %s rewriter; the harness links no compat.c
char *dsh_strftime_epoch(const char *f, long long t, int gnu) {
  (void)t;
  (void)gnu;
  return strdup(f);
}
static void times(const Zone *z, int64_t t, const uint8_t *b) {
  struct tm tm;
  time_t probe[8] = {t, 0, -1, (time_t)1 << 31, -((time_t)1 << 40), INT64_MAX, INT64_MIN, t ^ 0x5555};
  for (int i = 0; i < 8; i++)
    tz_at(z, probe[i], &tm);
  for (int i = 0; i < z->nt && i < 64; i++) {
    if (z->tt[i] > INT64_MIN)
      tz_at(z, (time_t)z->tt[i] - 1, &tm);
    tz_at(z, (time_t)z->tt[i], &tm);
  }
  struct tm m = {0};
  m.tm_year = (int8_t)b[0] * 8 + 70;
  m.tm_mon = (int8_t)b[1];
  m.tm_mday = (int8_t)b[2];
  m.tm_hour = (int8_t)b[3];
  m.tm_min = (int8_t)b[4];
  m.tm_sec = (int8_t)b[5];
  m.tm_isdst = b[5] % 3 - 1;
  tz_mk(z, &m);
}
int LLVMFuzzerTestOneInput(const uint8_t *d, size_t n) {
  if (n < 15)
    return 0;
  int64_t t;
  memcpy(&t, d + 1, 8);
  const uint8_t *b = d + 9;
  int k = d[0];
  d += 15;
  n -= 15;
  if (k & 1) {
    int fd = memfd_create("tz", MFD_CLOEXEC);
    if (fd < 0)
      return 0;
    size_t o = 0;
    while (o < n) {
      ssize_t w = write(fd, d + o, n - o);
      if (w <= 0)
        break;
      o += (size_t)w;
    }
    char path[64];
    snprintf(path, sizeof path, "/proc/self/fd/%d", fd);
    Zone *z = calloc(1, sizeof *z);
    if (z && tzif(z, path, 1) == 0)
      times(z, t, b);
    else if (z) {
      free(z->tt);
      free(z->ix);
      free(z->ty);
      free(z->ab);
      z->tt = 0;
      z->ix = 0;
      z->ty = 0;
      z->ab = 0;
    }
    zfree(z);
    close(fd);
    return 0;
  }
  char *s = malloc(n + 1);
  if (!s)
    return 0;
  memcpy(s, d, n);
  s[n] = 0;
  Zone z = {0};
  int r = posix(s, &z.ft);
  z.hasft = 1;
  if (r < 0)
    strcpy(z.ft.std, "UTC");
  times(&z, t, b);
  if (!strchr(s, '/')) {
    struct tm tm;
    tz_local(s, (time_t)t, &tm);
    struct tm m = {0};
    m.tm_year = 120;
    m.tm_mday = 1;
    tz_mktime(s, &m);
  }
  free(s);
  return 0;
}
