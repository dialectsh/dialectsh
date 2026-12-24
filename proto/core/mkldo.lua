-- SPDX-License-Identifier: MIT
-- mkldo.lua IN OUT: Lua's ldo.c, where a stack that has no memory to grow for a call collects garbage and tries again.
-- Every other allocation of Lua's does so (lmem.c); a stack's cannot, because no collection may run while it moves. So
-- under a memory limit (core/acct.h) a call failed now and then for 3 KB with hundreds of KB of garbage there. The
-- places changed are those where Lua allows a collection step just before the stack grows (checkstackGCp). MIT
local i, o = assert(arg[1]), assert(arg[2])
local f = assert(io.open(i, 'rb')); local s = f:read('a'); f:close()
local grow = [[


/* luaD_growstack for a call: after a refusal, a full collection and once more. The first try asks for the size that
   luaD_growstack would; a stack overflow, or a collection that is not allowed now, is left to that */
static void dsh_growstack (lua_State *L, int n) {
  global_State *g = G(L);
  int size = stacksize(L);
  if (size <= LUAI_MAXSTACK && n < LUAI_MAXSTACK && completestate(g) && !g->gcstopem) {
    int newsize = 2 * size, needed = cast_int(L->top.p - L->stack.p) + n;
    if (newsize > LUAI_MAXSTACK) newsize = LUAI_MAXSTACK;
    if (newsize < needed) newsize = needed;
    if (newsize <= LUAI_MAXSTACK) {
      if (luaD_reallocstack(L, newsize, 0)) return;
      luaC_fullgc(L, 1);
    }
  }
  luaD_growstack(L, n, 1);
}

#undef checkstackGCp
#define checkstackGCp(L,n,at)  \
  { if (l_unlikely(L->stack_last.p - L->top.p <= (n))) { \
      ptrdiff_t t__ = savestack(L, at); \
      luaC_checkGC(L); \
      dsh_growstack(L, n); \
      at = restorestack(L, t__); } }
]]
-- after luaD_growstack, before the first use of the macro
local at = '\n/*\n** Compute how much of the stack is being used, by computing the\n'
local a, b = s:find(at, 1, true)
assert(a and not s:find(at, b + 1, true) and not s:sub(1, a):find('checkstackGCp', 1, true), 'mkldo: luaD_growstack')
s = s:sub(1, a - 1) .. grow .. s:sub(a)
f = assert(io.open(o, 'wb')); f:write(s); f:close()
