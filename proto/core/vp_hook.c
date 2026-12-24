// SPDX-License-Identifier: MIT
// vp_hook.c - the signal poll's scopes (core/vp_poll.h). A strand's count hook is set only while a signal it may
// take is pending: the patched VM (core/mklvm.lua) sets it when it sees one, on the OS thread that runs the code,
// and the hook clears it once nothing is left. Here: which state's code runs on this thread (a stack, as a policy
// hook's state runs nested inside a strand's), and the clearing. Everything runs on the owning thread; nothing is
// done from a signal handler. Also the string library's polls (core/mklstrlib.lua), vp.ccalls, the C calls a state has room for, and vp_errtext. MIT
#include <stdlib.h>
#include <string.h>
#include "lauxlib.h"
#include "vp_poll.h"
#include "vp_int.h"
#include "modio.h"
// the pending word outside strand code: never set (not const: a 64-bit atomic load may write on some 32-bit targets)
static _Atomic unsigned long long hk_zero;
static const int hk_nomask;
_Thread_local DshPoll dsh_poll = {&hk_zero, &hk_nomask, 0, 0};
#define HK_MAX 16
typedef struct {
  lua_State *L;
  DshPoll saved;
} HkScope;
static _Thread_local HkScope hk_stack[HK_MAX];
static _Thread_local int hk_n;
// development builds: DSH_NOPOLL=1 leaves the poll off (the hook is never set), for the suite's negative controls
static int nopoll(void) {
#if DSH_RELEASE
  return 0;
#else
  static _Atomic int v = -1; // read on any thread (an applet's first scope is a worker's)
  int r = atomic_load_explicit(&v, memory_order_relaxed);
  if (r < 0) {
    const char *e = getenv("DSH_NOPOLL");
    r = e && !strcmp(e, "1");
    atomic_store_explicit(&v, r, memory_order_relaxed);
  }
  return r;
#endif
}
// past HK_MAX nested scopes the state is not entered: its code is then not interrupted by the hook
void hk_enter(lua_State *L, _Atomic unsigned long long *pend, const int *mask, lua_Hook h) {
  if (hk_n >= HK_MAX)
    return;
  hk_stack[hk_n].L = L;
  hk_stack[hk_n].saved = dsh_poll;
  hk_n++;
  dsh_poll.pend = nopoll() ? &hk_zero : pend;
  dsh_poll.mask = mask;
  dsh_poll.g = dsh_lstate_g(L);
  dsh_poll.hook = h;
}
// the scope of L and any opened after it (a leave that was skipped) end
void hk_leave(lua_State *L) {
  for (int k = hk_n - 1; k >= 0; k--)
    if (hk_stack[k].L == L) {
      dsh_poll = hk_stack[k].saved;
      hk_n = k;
      return;
    }
}
int hk_mine(lua_State *L) {
  return dsh_poll.g && dsh_lstate_g(L) == dsh_poll.g;
}
static int want(void) {
  unsigned long long p = atomic_load(dsh_poll.pend);
  return p && (*dsh_poll.mask == 0 || (p & (1ull << 9)));
}
// cleared, then looked at again: a signal posted meanwhile sets it again at once (the VM would at its next poll).
// One still pending after the hook ran keeps it: at a count of 1 when this run took a signal (the next one goes as
// soon), at 1000 when it could take none (no __onsignal yet), so a signal nobody can take costs no hook per step
void hk_done(lua_State *L, lua_Hook h, int took) {
  if (lua_gethook(L) != h)
    return;
  if (want() && hk_mine(L)) {
    lua_sethook(L, h, LUA_MASKCOUNT, took ? 1 : 1000);
    return;
  }
  lua_sethook(L, 0, 0, 0);
  if (want() && hk_mine(L))
    lua_sethook(L, h, LUA_MASKCOUNT, 1);
}
// from lstrlib (core/mklstrlib.lua): a pattern that backtracks is stopped by a signal too, each 0x4000 steps; a plain
// string.find counts the bytes it looks at (dsh_weight), for the state dsh_findL named
static _Thread_local lua_State *fl;
static _Thread_local size_t fw;
void dsh_step(lua_State *L) {
  static _Thread_local unsigned n;
  if (++n & 0x3fff)
    return;
  if (vp_pending_sig())
    vp_checkint(L);
}
void dsh_findL(lua_State *L) {
  fl = L;
}
void dsh_weight(size_t n) {
  fw += n + 16;
  if (fw > (1 << 26)) {
    fw = 0;
    if (vp_pending_sig())
      vp_checkint(fl);
  }
}
// vp.ccalls() -> the nested C calls of this Lua state and its limit (LUAI_MAXCCALLS, build.sh): a shell function call
// deeper than its room ends as bash's FUNCNEST does, where the room runs out, not as Lua's "C stack overflow" at the
// top
#include "lstate.h"
// (the limit Lua was built with)
int vpl_ccalls(lua_State *L) {
  lua_pushinteger(L, getCcalls(L));
  lua_pushinteger(L, lua_setcstacklimit(L, 0));
  return 2;
}
static int errtext1(lua_State *L) {
  luaL_tolstring(L, 1, 0);
  return 1;
}
// arg 1: the error value -> its text
static int errtext(lua_State *L) {
  int t = lua_type(L, 1);
  if (t == LUA_TNUMBER)
    return errtext1(L);
  // (raw: an __index of the value has no place in a report)
  if (t == LUA_TTABLE) {
    lua_pushliteral(L, "msg");
    if (lua_rawget(L, 1) == LUA_TSTRING)
      return 1;
  }
  if (luaL_getmetafield(L, 1, "__tostring") != LUA_TNIL) {
    lua_pushcfunction(L, errtext1);
    lua_pushvalue(L, 1);
    if (!lua_pcall(L, 1, 1, 0) && lua_type(L, -1) == LUA_TSTRING)
      return 1;
  }
  lua_pushfstring(L, "a %s error value", lua_typename(L, t));
  return 1;
}
const char *vp_errtext(lua_State *L) {
  if (lua_type(L, -1) == LUA_TSTRING)
    return lua_tostring(L, -1);
  if (lua_checkstack(L, 1)) {
    lua_pushcfunction(L, errtext);
    lua_insert(L, -2);
    if (!lua_pcall(L, 1, 1, 0) || lua_type(L, -1) == LUA_TSTRING)
      return lua_tostring(L, -1);
  }
  return "not enough memory";
}
