// SPDX-License-Identifier: MIT
// vp_time.c - the clocks and the local time zone of core/vp.c's Lua module: vp.wall, vp.localoff, vp.now and the
// CPU times of vp.rusage (registered in core/vp.c, table F), and vp_localtm, which core/vp_locale.c's strftime uses
// too. MIT
#include <stdlib.h>
#include <time.h>
#include <sys/resource.h>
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
