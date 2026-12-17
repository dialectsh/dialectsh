// mod_sort.c - small C helpers of the dsh library (spec/16 §6.1, §6.6). SPDX-License-Identifier: MIT
// dsort.perm(keys, desc, n): the stable order of the keys keys[1..n], as an array of 1-based indexes, when every key is
// a dsh integer, every key a finite Double, or every key a string (bytes, compared by memcmp over their lengths); nil
// for anything else (the caller falls back to its own comparison). -0.0 and 0.0 are one key. desc: largest first,
// equal keys still in their order.
// dsort.getrandom(n): n bytes from getrandom(2) (n up to 65536).
// dsort.u7(ms, r): the clock of uuid7(), one for the process (every Lua state, both trust levels): ms << 12 | seq,
// where ms never goes back and seq counts up within one millisecond (RFC 9562 6.2 method 1); r: random bits for a new
// seq.
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <sys/random.h>
#include <pthread.h>
#include "lua.h"
#include "lauxlib.h"
typedef struct {
  const char *s;
  size_t n;
} Str;
typedef struct {
  int kind;
  long long *i;
  double *d;
  Str *s;
  int desc;
} Keys;
// -1, 0, 1: key a against key b
static int cmp(const Keys *k, int a, int b) {
  int r;
  if (k->kind == 0)
    r = k->i[a] < k->i[b] ? -1 : k->i[a] > k->i[b];
  else if (k->kind == 1)
    r = k->d[a] < k->d[b] ? -1 : k->d[a] > k->d[b];
  else {
    size_t n = k->s[a].n < k->s[b].n ? k->s[a].n : k->s[b].n;
    r = memcmp(k->s[a].s, k->s[b].s, n);
    if (!r)
      r = k->s[a].n < k->s[b].n ? -1 : k->s[a].n > k->s[b].n;
    else
      r = r < 0 ? -1 : 1;
  }
  return k->desc ? -r : r;
}
// a merge sort of ix[0..n) by the keys: stable, since a tie takes the left run's element first
static void msort(const Keys *k, int *ix, int *tmp, int n) {
  for (int i = 0; i + 1 < n; i += 2)
    if (cmp(k, ix[i], ix[i + 1]) > 0) {
      int t = ix[i];
      ix[i] = ix[i + 1];
      ix[i + 1] = t;
    }
  for (int w = 2; w < n; w *= 2) {
    for (int lo = 0; lo < n; lo += 2 * w) {
      int mid = lo + w, hi = lo + 2 * w;
      if (mid >= n) {
        memcpy(tmp + lo, ix + lo, (n - lo) * sizeof *ix);
        continue;
      }
      if (hi > n)
        hi = n;
      int a = lo, b = mid, o = lo;
      while (a < mid && b < hi)
        tmp[o++] = cmp(k, ix[b], ix[a]) < 0 ? ix[b++] : ix[a++];
      while (a < mid)
        tmp[o++] = ix[a++];
      while (b < hi)
        tmp[o++] = ix[b++];
    }
    int *t = ix;
    memcpy(t, tmp, n * sizeof *ix);
  }
}
// dsort.perm(keys, desc, n): keys[1..n] are read raw (no metamethods); a missing key (nil) or a mixed kind gives nil.
// The working buffers are one userdatum and the result table is made first, so a Lua error (out of memory) leaks
// nothing
static int l_perm(lua_State *L) {
  luaL_checktype(L, 1, LUA_TTABLE);
  Keys k = {0};
  k.desc = lua_toboolean(L, 2);
  lua_Integer n = luaL_checkinteger(L, 3);
  if (n < 0 || n > (1 << 28))
    return 0;
  lua_settop(L, 3);
  if (n == 0) {
    lua_newtable(L);
    return 1;
  }
  int t = lua_rawgeti(L, 1, 1);
  if (t == LUA_TNUMBER)
    k.kind = lua_isinteger(L, -1) ? 0 : 1;
  else if (t == LUA_TSTRING)
    k.kind = 2;
  else
    return 0;
  lua_pop(L, 1);
  // stack: 4 the result, 5 the buffers
  lua_createtable(L, (int)n, 0);
  size_t ksz = k.kind == 0 ? sizeof(long long) : k.kind == 1 ? sizeof(double) : sizeof(Str);
  char *buf = lua_newuserdatauv(L, (size_t)n * (ksz + 2 * sizeof(int)), 0);
  int *ix = (int *)buf, *tmp = ix + n;
  void *keys = tmp + n;
  k.i = keys;
  k.d = keys;
  k.s = keys;
  // the strings stay referenced by the table (the caller keeps it) while their pointers are used
  for (lua_Integer i = 1; i <= n; i++) {
    int ty = lua_rawgeti(L, 1, i), ok = 1;
    if (k.kind == 0) {
      if (ty != LUA_TNUMBER || !lua_isinteger(L, -1))
        ok = 0;
      else {
        k.i[i - 1] = lua_tointeger(L, -1);
      }
    } else if (k.kind == 1) {
      if (ty != LUA_TNUMBER || lua_isinteger(L, -1))
        ok = 0;
      else {
        double v = lua_tonumber(L, -1);
        if (v != v || v - v != 0)
          ok = 0;
        else
          k.d[i - 1] = v == 0 ? 0.0 : v;
      }
    } else {
      if (ty != LUA_TSTRING)
        ok = 0;
      else {
        size_t len;
        k.s[i - 1].s = lua_tolstring(L, -1, &len);
        k.s[i - 1].n = len;
      }
    }
    lua_pop(L, 1);
    if (!ok)
      return 0;
    ix[i - 1] = (int)(i - 1);
  }
  msort(&k, ix, tmp, (int)n);
  for (lua_Integer i = 0; i < n; i++) {
    lua_pushinteger(L, ix[i] + 1);
    lua_rawseti(L, 4, i + 1);
  }
  lua_pushvalue(L, 4);
  return 1;
}
static int l_getrandom(lua_State *L) {
  lua_Integer n = luaL_checkinteger(L, 1);
  if (n < 0 || n > 65536)
    return luaL_error(L, "getrandom: 0 to 65536 bytes");
  luaL_Buffer b;
  char *p = luaL_buffinitsize(L, &b, (size_t)n);
  size_t got = 0;
  while (got < (size_t)n) {
    ssize_t r = getrandom(p + got, (size_t)n - got, 0);
    if (r < 0) {
      if (errno == EINTR)
        continue;
      return luaL_error(L, "getrandom: %s", strerror(errno));
    }
    got += (size_t)r;
  }
  luaL_pushresultsize(&b, (size_t)n);
  return 1;
}
static pthread_mutex_t u7lock = PTHREAD_MUTEX_INITIALIZER;
static long long u7ms = -1, u7seq;
static int l_u7(lua_State *L) {
  lua_Integer t = luaL_checkinteger(L, 1), r = luaL_checkinteger(L, 2);
  if (t < 0 || t >= (1LL << 48))
    return luaL_error(L, "u7: a time in milliseconds");
  pthread_mutex_lock(&u7lock);
  long long seq;
  if (t <= u7ms) {
    t = u7ms;
    seq = u7seq + 1;
    if (seq > 4095) {
      t++;
      seq = r & 0x7F;
    }
  } else
    seq = r & 0x7FF;
  u7ms = t;
  u7seq = seq;
  pthread_mutex_unlock(&u7lock);
  lua_pushinteger(L, t << 12 | seq);
  return 1;
}
static const luaL_Reg F[] = {{"perm", l_perm}, {"getrandom", l_getrandom}, {"u7", l_u7}, {0, 0}};
int luaopen_dsort(lua_State *L) {
  luaL_newlib(L, F);
  return 1;
}
