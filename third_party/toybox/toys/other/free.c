/* free.c - Display amount of free and used memory in the system.
 *
 * Copyright 2012 Elie De Brauwer <eliedebrauwer@gmail.com>

// Flag order is signifcant: b-g are units in order, FLAG_h-1 is unit mask
USE_FREE(NEWTOY(free, "hgmkb[!hgmkb]", TOYFLAG_USR|TOYFLAG_BIN))

config FREE
  bool "free"
  default y
  help
    usage: free [-bkmgt]

    Display the total, free and used amount of physical memory and swap space.

    -bkmg	Output units (default is KiB, as procps)
    -h	Human readable (K=1024)
*/

#define FOR_free
#include "toys.h"

GLOBALS(
  unsigned bits;
)

// dialectsh: procps-ng's columns (total used free shared buff/cache available,
// from /proc/meminfo, used = total - available) and its default unit, KiB
static unsigned long long meminfo(char *buf, char *key)
{
  char *s = buf;
  int len = strlen(key);

  while (s && *s) {
    if (!strncmp(s, key, len) && s[len] == ':') return strtoull(s+len+1, 0, 10);
    if ((s = strchr(s, '\n'))) s++;
  }

  return 0;
}

// a count of KiB in the unit asked for; -h as procps: 1023B, 1.5Ki, 43Gi
static char *show(char *out, unsigned long long kib)
{
  if (FLAG(h)) {
    double d = kib*1024.0;
    char *u = "BKiMiGiTiPi";
    int i = 0;

    while (d >= 1024 && i < 5) d /= 1024, i++;
    if (!i) sprintf(out, "%.0fB", d);
    else if (d < 10) sprintf(out, "%.1f%.2s", d, u+1+2*(i-1));
    else sprintf(out, "%llu%.2s", (unsigned long long)d, u+1+2*(i-1));
  } else if (TT.bits < 10) sprintf(out, "%llu", kib*1024);
  else sprintf(out, "%llu", kib>>(TT.bits-10));

  return out;
}

void free_main(void)
{
  char *buf = readfile("/proc/meminfo", 0, 0), o[6][32];
  unsigned long long total, freem, avail, cache, swap, swapfree;

  if (!buf) perror_exit("/proc/meminfo");
  while ((toys.optflags&(FLAG_h-1)) && !(toys.optflags&(1<<TT.bits))) TT.bits++;
  if (!(toys.optflags&(FLAG_h-1))) TT.bits = 1;
  TT.bits *= 10;

  total = meminfo(buf, "MemTotal");
  freem = meminfo(buf, "MemFree");
  cache = meminfo(buf, "Buffers")+meminfo(buf, "Cached")+meminfo(buf, "SReclaimable");
  avail = strstr(buf, "MemAvailable:") ? meminfo(buf, "MemAvailable") : freem;
  if (avail > total) avail = total;
  swap = meminfo(buf, "SwapTotal");
  swapfree = meminfo(buf, "SwapFree");

  xprintf("%-8s %11s %11s %11s %11s %11s %11s\n", "", "total", "used", "free",
    "shared", "buff/cache", "available");
  xprintf("%-8s %11s %11s %11s %11s %11s %11s\n", "Mem:", show(o[0], total),
    show(o[1], total-avail), show(o[2], freem),
    show(o[3], meminfo(buf, "Shmem")), show(o[4], cache), show(o[5], avail));
  xprintf("%-8s %11s %11s %11s\n", "Swap:", show(o[0], swap),
    show(o[1], swap-swapfree), show(o[2], swapfree));
  free(buf);
}
