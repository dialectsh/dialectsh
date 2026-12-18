// SPDX-License-Identifier: MIT
// vp_poll.h - the signal poll that Lua's VM reads (the build's patched lvm.c, core/mklvm.lua) and core/vp_hook.c
// keeps: per OS thread, the pending word of the strand whose code runs there and the state that code belongs to.
// The VM looks at it on backward jumps, numeric and generic for loops, function entry, the return to a Lua caller and
// the return of an explicit C call (core/mklvm.lua lists them); when a signal the strand may act on is pending and no
// hook is set, it sets the strand's count hook (vp.c's hook), which then takes it. MIT
#ifndef VP_POLL_H
#define VP_POLL_H
#include <stdatomic.h>
#include "lua.h"
typedef struct DshPoll {
  _Atomic unsigned long long *pend; // the strand's pending signals (a word that stays 0 outside strand code)
  const int *mask;                        // the strand's mask depth: while it is above 0 only KILL (bit 9) counts
  const void *g;                          // the global state of the strand code's Lua state (lua_State's l_G)
  lua_Hook hook;                          // what to set: vp.c's hook
} DshPoll;
extern _Thread_local DshPoll dsh_poll;
// G(L) for core/vp_hook.c, which does not see Lua's internals (defined in the patched lvm.c)
const void *dsh_lstate_g(lua_State *L);
#endif
