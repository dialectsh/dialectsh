// SPDX-License-Identifier: MIT
// vp_hook.c - the signal poll's scopes (core/vp_poll.h). A strand's count hook is set only while a signal it may
// take is pending: the patched VM (core/mklvm.lua) sets it when it sees one, on the OS thread that runs the code,
// and the hook clears it once nothing is left. Here: which state's code runs on this thread (a stack, as a policy
// hook's state runs nested inside a strand's), and the clearing. Everything runs on the owning thread; nothing is
// done from a signal handler. MIT
#include <stdlib.h>
#include <string.h>
#include "vp_poll.h"
#include "vp_int.h"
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
