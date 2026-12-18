-- SPDX-License-Identifier: MIT
-- mklvm.lua IN OUT: Lua's lvm.c with dialectsh's signal poll (core/vp_poll.h). The VM checks the running strand's
-- pending word on backward jumps, numeric for steps, generic for calls (before the iterator), function entry (calls,
-- tail calls, Lua metamethods, Lua called from C, a resumed coroutine), the return to a Lua caller and the return of
-- an explicit call of a C function (OP_CALL; not a C metamethod or iterator inside a VM helper), and sets the count hook when a signal can be taken, so the hook costs nothing while no signal is
-- pending. MIT
local i, o = assert(arg[1]), assert(arg[2])
local f = assert(io.open(i, 'rb')); local s = f:read('a'); f:close()
-- replace the one occurrence of OLD (plain text) with NEW
local function sub(old, new)
  local a, b = s:find(old, 1, true)
  assert(a and not s:find(old, b + 1, true), 'mklvm: ' .. old:sub(1, 40) .. ': not found exactly once')
  s = s:sub(1, a - 1) .. new .. s:sub(b + 1)
end
local poll = [[

#include "vp_poll.h"

const void *dsh_lstate_g (lua_State *L) {
  return G(L);
}

/* set the strand's hook on L: only when L is strand code's and has no hook (a running count is never restarted,
   a foreign hook such as the sandbox's is never replaced); it only stores, so no state needs saving */
static void dsh_arm (lua_State *L, const DshPoll *dp) {
  if (G(L) == dp->g && L->hook == NULL)
    lua_sethook(L, dp->hook, LUA_MASKCOUNT, 1);
}

/* a signal the strand may act on: any while it is unmasked, KILL (bit 9) while masked */
#define dshwant(dp)  (dshp = atomic_load_explicit((dp)->pend, memory_order_relaxed), \
  dshp && (*(dp)->mask == 0 || (dshp & 512)))

#define dshpoll()  { if (l_unlikely(!trap && dshwant(dp))) { dsh_arm(L, dp); updatetrap(ci); } }
]]
sub('#include "lvm.h"\n', '#include "lvm.h"\n' .. poll)
sub('#define dojump(ci,i,e)\t{ pc += GETARG_sJ(i) + e; updatetrap(ci); }',
  '#define dojump(ci,i,e)\t{ int dshj = GETARG_sJ(i) + e; pc += dshj; \\\n  if (dshj < 0) dshpoll(); updatetrap(ci); }')
sub('  int trap;\n#if LUA_USE_JUMPTABLE',
  '  int trap;\n  const DshPoll *const dp = &dsh_poll;\n  unsigned long long dshp;\n#if LUA_USE_JUMPTABLE')
-- function entry and the return to a Lua caller (a deep stack unwinds with a poll at each frame): one site, at the
-- label both reach. It tests L->hookmask, not trap: a frame's trap flag can outlive a removed hook (or be set by a stack
-- reallocation), and such a stale trap must not skip the poll; trap keeps what it had
sub(' returning:  /* trap already set */\n',
  ' returning:  /* trap already set */\n  if (l_unlikely(!L->hookmask && dshwant(dp))) {\n    dsh_arm(L, dp);\n    trap |= L->hookmask;\n  }\n')
sub('        updatetrap(ci);  /* allows a signal to break the loop */',
  '        dshpoll();\n        updatetrap(ci);  /* allows a signal to break the loop */')
-- an explicit call of a C function has returned (a run of C calls has a poll between each two); L->hookmask, as at
-- returning. A C metamethod or iterator that a VM helper calls is not polled on its return: the next site sees it
sub('          updatetrap(ci);  /* C call; nothing else to be done */',
  '          { if (l_unlikely(!L->hookmask && dshwant(dp))) dsh_arm(L, dp); updatetrap(ci); }  /* C call */')
sub('        L->top.p = ra + 4 + 3;\n        ProtectNT(luaD_call(L, ra + 4, GETARG_C(i)));',
  '        L->top.p = ra + 4 + 3;\n        dshpoll();\n        ProtectNT(luaD_call(L, ra + 4, GETARG_C(i)));')
f = assert(io.open(o, 'wb')); f:write(s); f:close()
