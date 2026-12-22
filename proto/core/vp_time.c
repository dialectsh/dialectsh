// SPDX-License-Identifier: MIT
// vp_time.c - the clocks and the local time zone of core/vp.c's Lua module: vp.wall, vp.localoff, vp.now and the
// CPU times of vp.rusage (registered in core/vp.c, table F), and vp_localtm, which core/vp_locale.c's strftime uses
// too. MIT
#include <stdlib.h>
#include <time.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include "lua.h"
#include "lauxlib.h"
#include "vp_int.h"
// vp.wall() -> seconds, milliseconds since 1970 (CLOCK_REALTIME, for dsh's now()); vp.localoff(t) -> the local UTC
// offset in seconds at time t (localtime_r's tm_gmtoff: the zone's rule for that date, DST included), the zone's
// abbreviation
int vpl_wall(lua_State *L) {
  struct timespec t;
  clock_gettime(CLOCK_REALTIME, &t);
  lua_pushinteger(L, (lua_Integer)t.tv_sec);
  lua_pushinteger(L, (lua_Integer)(t.tv_nsec / 1000000));
  lua_pushinteger(L, (lua_Integer)(t.tv_nsec / 1000));
  return 3;
}
// TZ='' is UTC, always named "UTC" (glibc names it "Universal" where tzdata-legacy is missing; core/tz.c does the same)
struct tm *vp_localtm(const time_t *t, struct tm *tm) {
  if (!localtime_r(t, tm))
    return 0;
  const char *z = getenv("TZ");
  if (z && !*z)
    tm->tm_zone = "UTC";
  return tm;
}
int vpl_localoff(lua_State *L) {
  static int tzdone;
  if (!tzdone) {
    tzset();
    tzdone = 1;
  }
  time_t t = (time_t)luaL_checkinteger(L, 1);
  struct tm tm;
  if (!vp_localtm(&t, &tm))
    return luaL_error(L, "localoff: time out of range");
  lua_pushinteger(L, (lua_Integer)tm.tm_gmtoff);
  lua_pushstring(L, tm.tm_zone ? tm.tm_zone : "");
  return 2;
}
int vpl_now(lua_State *L) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  lua_pushnumber(L, t.tv_sec + t.tv_nsec / 1e9);
  return 1;
}
// vp.rusage() -> user and system CPU seconds of this process, then of its children that were waited for
int vpl_rusage(lua_State *L) {
  struct rusage a, b;
  getrusage(RUSAGE_SELF, &a);
  getrusage(RUSAGE_CHILDREN, &b);
  lua_pushnumber(L, a.ru_utime.tv_sec + a.ru_utime.tv_usec / 1e6);
  lua_pushnumber(L, a.ru_stime.tv_sec + a.ru_stime.tv_usec / 1e6);
  lua_pushnumber(L, b.ru_utime.tv_sec + b.ru_utime.tv_usec / 1e6);
  lua_pushnumber(L, b.ru_stime.tv_sec + b.ru_stime.tv_usec / 1e6);
  return 4;
}

pid_t vp_waitusage(pid_t pid, int *st, long *rss) {
  struct rusage usage;
  pid_t r = wait4(pid, st, WNOHANG | WUNTRACED | WCONTINUED, &usage);
  if (r > 0 && (WIFEXITED(*st) || WIFSIGNALED(*st)))
    *rss = usage.ru_maxrss;
  return r;
}
// time -f: associate a reaped process's high-water mark with its waiter.
// RUSAGE_CHILDREN would include older commands and other strands' children.
static _Thread_local long childrss;
static _Thread_local unsigned long waits;
int vpl_peakrss(lua_State *L) {
  if (lua_gettop(L) == 0) {
    lua_pushinteger(L, waits);
    return 1;
  }
  long rss = childrss;
  if ((unsigned long)luaL_checkinteger(L, 1) == waits || !rss) {
    // An in-process utility shares the shell's address space.
    struct rusage usage = {0};
    getrusage(RUSAGE_SELF, &usage);
    rss = usage.ru_maxrss;
  }
  lua_pushinteger(L, rss);
  return 1;
}
void vp_waitrss(long rss) {
  childrss = rss;
  waits++;
}
