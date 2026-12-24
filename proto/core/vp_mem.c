// SPDX-License-Identifier: MIT
// vp_mem.c - the memory functions of core/vp.c's Lua module over the run account (acct.h): vp.memlimit,
// vp.memforce, vp.memwhy, and the budget tokens of Lua builders, vp.membudget and vp.memheld (registered in
// core/vp.c, table F), with vp_membudget for C callers. A move out of core/vp.c. MIT
#include <stdatomic.h>
#include <stdio.h>
#include "lua.h"
#include "lauxlib.h"
#include "acct.h"
#include "vp_int.h"
// memlimit([n]) -> n, used: the run account's limit in bytes (R.limits.memory; acct.h) and what it holds now. The
// limit is set once, by the first state that loads the policy, before any script runs
atomic_int vp_memchild; // a child applet that took DSH_MEMLIM: the limit only ever goes down in it
atomic_int
    vp_memfixed; // the limit is fixed once: by the first state that loads the policy, or by DSH_MEMLIM at a child start
int vpl_memlimit(lua_State *L) {
  atomic_int *setp = &vp_memfixed;
  if (!lua_isnoneornil(L, 1)) {
    lua_Integer n = luaL_checkinteger(L, 1);
    luaL_argcheck(L, n >= 0, 1, "out of range");
    if (atomic_load(&vp_memchild)) {
      long long c = atomic_load(&acct_run.lim);
      if ((long long)n < c)
        atomic_store(&acct_run.lim, (long long)n);
    } else {
      int z = 0;
      if (atomic_compare_exchange_strong(setp, &z, 1))
        atomic_store(&acct_run.lim, (long long)n);
    }
  }
  lua_pushinteger(L, (lua_Integer)atomic_load(&acct_run.lim));
  lua_pushinteger(L, (lua_Integer)atomic_load(&acct_run.used));
  return 2;
}
// memforce(on) -> before: while on, what this state takes is charged but never refused (a policy hook runs so)
int vpl_memforce(lua_State *L) {
  AcctL *s = acct_lof(L);
  int o = s ? s->force : 0;
  if (s && s->a)
    s->force = lua_toboolean(L, 1);
  lua_pushboolean(L, o);
  return 1;
}
// memwhy() -> text | nil: when the run account refused memory on this thread since the last call, what the limit is
// (for a "not enough memory" that would not say it); the text is made without the limit
int vpl_memwhy(lua_State *L) {
  if (!acct_hit)
    return 0;
  char m[320];
  acct_msg(m, sizeof m, acct_hit);
  acct_hit = 0;
  AcctL *s = acct_lof(L);
  int f = s ? s->force : 0;
  if (s)
    s->force = 1;
  lua_pushstring(L, m);
  if (s)
    s->force = f;
  return 1;
}
// membudget([n]) -> token | nil, message: bytes a Lua builder holds (table chunks, a join's build side, a collect, a
// Table copied in from a strand), charged to the run account (acct.h) where nothing else charges them: in a state no
// account holds (acct_lof(L)->a NULL: the level-2 main state) on a strand that has one (vp_acct()). In a state charged
// as a whole (a strand's) or in trusted code it charges nothing. n: the
// token starts holding n bytes. t:add(n) -> true | nil, the account's message: a refusal collects garbage and tries
// once more (a dead token gives back what it held); n < 0 gives back part. t:held() -> bytes; t:release(); __close and
// __gc release. memheld() -> what this state's tokens hold: a state that holds some is not pooled (__reset)
typedef struct {
  Acct *a;
  long long held;
} Mbud;
#define MBMAX (1LL << 52)
static Mbud *mbtok(lua_State *L) {
  return luaL_checkudata(L, 1, "dsh.membudget");
}
static void mbgive(lua_State *L, Mbud *t, long long n) {
  if (n <= 0)
    return;
  acct_charge(t->a, -n);
  t->held -= n;
  AcctL *s = acct_lof(L);
  if (s)
    s->budget -= n;
}
// charge n >= 0 to token t of state L: 0 when refused (acct_hit says by which account; nothing charged)
static int mbcharge(lua_State *L, Mbud *t, long long n) {
  // charged only where the state is not
  AcctL *s = acct_lof(L);
  Acct *a = s && !s->a ? vp_acct() : 0;
  if (!t->held)
    t->a = a;
  else if (a != t->a)
    a = 0;
  if (!n || !a)
    return 1;
  acct_hit = 0;
  int ok = n <= MBMAX && acct_charge(a, n);
  if (!ok && n <= MBMAX) {
    lua_gc(L, LUA_GCCOLLECT, 0);
    acct_hit = 0;
    ok = acct_charge(a, n);
  }
  if (!ok) {
    if (!acct_hit)
      acct_hit = a;
    return 0;
  }
  t->held += n;
  s->budget += n;
  return 1;
}
static int mbfail(lua_State *L) {
  char m[320];
  acct_msg(m, sizeof m, acct_hit);
  acct_hit = 0;
  luaL_pushfail(L);
  lua_pushstring(L, m);
  return 2;
}
static int mb_release(lua_State *L) {
  Mbud *t = mbtok(L);
  mbgive(L, t, t->held);
  return 0;
}
static int mb_held(lua_State *L) {
  lua_pushinteger(L, (lua_Integer)mbtok(L)->held);
  return 1;
}
static int mb_add(lua_State *L) {
  Mbud *t = mbtok(L);
  lua_Integer n = luaL_checkinteger(L, 2);
  if (n < 0) {
    if (n < -t->held)
      return luaL_error(L, "membudget: add(%I) gives back more than the token holds (%I)", n, (lua_Integer)t->held);
    mbgive(L, t, -n);
  } else if (!mbcharge(L, t, n))
    return mbfail(L);
  lua_pushboolean(L, 1);
  return 1;
}
// C callers (a copier rebuilding a Table in the receiving state): pushes a token holding n bytes and returns 1;
// refused, 0 with a token holding nothing pushed and acct_hit set (acct_msg). It may run a full collection of L
int vp_membudget(lua_State *L, long long n) {
  Mbud *t = lua_newuserdatauv(L, sizeof *t, 0);
  t->a = 0;
  t->held = 0;
  if (luaL_newmetatable(L, "dsh.membudget")) {
    static const luaL_Reg m[] = {{"add", mb_add}, {"held", mb_held}, {"release", mb_release}, {0, 0}};
    luaL_newlib(L, m);
    lua_setfield(L, -2, "__index");
    lua_pushcfunction(L, mb_release);
    lua_setfield(L, -2, "__gc");
    lua_pushcfunction(L, mb_release);
    lua_setfield(L, -2, "__close");
  }
  lua_setmetatable(L, -2);
  return n <= 0 || mbcharge(L, t, n);
}
int vpl_membudget(lua_State *L) {
  lua_Integer n = luaL_optinteger(L, 1, 0);
  if (n < 0)
    return luaL_error(L, "membudget(%I): a number of bytes, 0 or more", n);
  return vp_membudget(L, n) ? 1 : mbfail(L);
}
int vpl_memheld(lua_State *L) {
  AcctL *s = acct_lof(L);
  lua_pushinteger(L, s ? (lua_Integer)s->budget : 0);
  return 1;
}
// vp.address(string) -> its address, as a light userdata: what a string is known by, as long as somebody holds it, where
// comparing two long ones byte by byte would take too long (lib/rt/python/textindex.lua)
int vpl_address(lua_State *L) {
  luaL_checktype(L, 1, LUA_TSTRING);
  lua_pushlightuserdata(L, (void *)lua_topointer(L, 1));
  return 1;
}
