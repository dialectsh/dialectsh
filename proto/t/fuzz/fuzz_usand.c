// SPDX-License-Identifier: MIT
// fuzz_usand.c - core/mod_usand.c's bridge (level-3 untrusted Lua) with the stub runtime of t/usand (stub.c): value
// graphs built from the input cross both ways, U -> T as a call's arguments and T -> U as its results and as the
// arguments of a marked function the runtime calls back (re-entrant). The graphs mix deep and wide tables, cycles,
// huge strings, numbers, handles of runtime objects and marked functions; the untrusted state's cap (16 KiB .. 8 MiB)
// comes from the input, so allocation fails at changing points, and the trusted state's own cap (twice it) too.
// After each run the trusted state must be as before (its allocator, error handler and C-call count), as t/usand.sh
// asks; a difference aborts. Input: a cap byte, a byte n, n bytes of the untrusted side's graph, the trusted side's.
// The graph language (both sides, gr below): each byte an op, its operands the bytes after it. MIT
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include <stdlib.h>
#include <string.h>
#include "fz.h"
int luaopen_usand(lua_State *L), luaopen_probe(lua_State *L);
#define GRAPH \
  "local function gr(s, mk, here)\n" \
  "  local st, i = {}, 1\n" \
  "  local function b() local c = s:byte(i) or 0 i = i + 1 return c end\n" \
  "  while i <= #s and #st < 200 do local op = b() % 12\n" \
  "    if op == 0 then st[#st + 1] = b() - 128\n" \
  "    elseif op == 1 then st[#st + 1] = string.rep('s', b() * b() * 16)\n" \
  "    elseif op == 2 then st[#st + 1] = (b() - 128) / 7\n" \
  "    elseif op == 3 then local k, t = b() % 9, {} for j = 1, k do t[j] = table.remove(st) end st[#st + 1] = t\n" \
  "    elseif op == 4 then local v = table.remove(st) local t = st[#st] if type(t) == 'table' then t['k' .. b()] = v end\n" \
  "    elseif op == 5 then local v = table.remove(st) for _ = 1, b() do v = {v} end st[#st + 1] = v\n" \
  "    elseif op == 6 then st[#st + 1] = mk('f', b())\n" \
  "    elseif op == 7 then st[#st + 1] = mk('h', b() % 50 + 1)\n" \
  "    elseif op == 8 then local t = st[#st] if type(t) == 'table' then t[#t + 1] = t end\n" \
  "    elseif op == 9 then st[#st + 1] = ({true, false, math.maxinteger, math.mininteger, 0/0, 1/0})[b() % 6 + 1]\n" \
  "    elseif op == 10 then local t = {} for j = 1, b() * 64 do t[j] = j end st[#st + 1] = t\n" \
  "    else st[#st + 1] = here end end\n" \
  "  return table.unpack(st, 1, math.min(#st, 20)) end\n"
static const char SRC[] = GRAPH
  "local US, probe = ...\n"
  "local ERRMT, OBJMT, OBJMTX = {}, {}, {}\n"
  "local CLASSES, OBJS, POOL = {[OBJMTX] = 'obj'}, {[0] = 0}, {}\n"
  "for i = 1, 50 do POOL[i] = setmetatable({i = i}, OBJMTX) end\n"
  "local O = {}\n"
  "local function guard(ok, ...) if ok then return ... end error((...), 0) end\n"
  "local function dispatch(op, ...) local f = O[op] if not f then error('no such call ' .. tostring(op), 0) end return guard(pcall(f, ...)) end\n"
  "local function tmk(k, n) if k == 'h' then return POOL[n] end return function() return n end end\n"
  "function O.mk(i) return POOL[i] end\n"
  "function O.noop() return true end\n"
  "-- the trusted side: what came in, the graph it builds, and a marked function of the script called with that graph\n"
  "function O.echo(spec, cb, ...)\n"
  "  local out = table.pack(gr(spec, tmk, select(1, ...)))\n"
  "  if type(cb) == 'function' then local r = table.pack(pcall(cb, table.unpack(out, 1, out.n))) out[#out + 1] = r[2] end\n"
  "  return ..., table.unpack(out, 1, out.n) end\n"
  "local prelude = [[\n"
  "local bridge, stopping, release, H, EM, args, here, mark, left = ...\n"
  "H.__gc = function(h) local id = rawget(h, 1) if math.type(id) == 'integer' and id > 0 then release(id) end end\n"
  "local function call(...) local r = table.pack(bridge(...)) if not r[1] then error(r[2], 0) end return table.unpack(r, 2, r.n) end\n"
  "return setmetatable({bridge = bridge, call = call, mark = mark, left = left, args = args}, {__index = _G}) ]]\n"
  "local code = [[" GRAPH "\n"
  "local a = args\n"
  "local function umk(k, n) if k == 'h' then local ok, h = pcall(call, 'mk', n) return ok and h or nil end\n"
  "  return mark(function(...) local r = table.pack(pcall(call, 'noop', ...)) return n, ... end) end\n"
  "local cb = mark(function(...) local v = table.pack(...) local ok, r = pcall(call, 'echo', a[3], false, ...) collectgarbage('step', 8) return ok, r, v.n end)\n"
  "for round = 1, 2 do\n"
  "  local r = table.pack(pcall(call, 'echo', a[2], cb, gr(a[1], umk, a)))\n"
  "  for j = 1, r.n do local x = r[j] if type(x) == 'function' then pcall(x, r) end end\n"
  "  r = nil collectgarbage()\n"
  "end ]]\n"
  "return function(s)\n"
  "  local c, n = s:byte(1, 2) c, n = c or 0, n or 0\n"
  "  local us, ts = s:sub(3, 2 + n), s:sub(3 + n)\n"
  "  local f0, ud0 = probe.allocf() local e1, c1 = probe.errjmp(), probe.nccalls()\n"
  "  local r = table.pack(pcall(US.run, dispatch, OBJS, CLASSES, ERRMT, OBJMT, prelude, code, {us, ts, ts:reverse()}, '=fuzz', (16 << 10) << (c % 10), 0))\n"
  "  if VERBOSE then for i = 1, r.n do io.stderr:write(tostring(r[i]), ' ') end io.stderr:write('\\n') end\n"
  "  local f1, ud1 = probe.allocf()\n"
  "  if f1 ~= f0 or ud1 ~= ud0 or probe.errjmp() ~= e1 or probe.nccalls() ~= c1 then error('FATAL: the trusted state changed', 0) end\n"
  "  collectgarbage()\n"
  "end\n";
static lua_State *L;
int LLVMFuzzerTestOneInput(const uint8_t *d, size_t n) {
  if (!L) {
    L = luaL_newstate(); luaL_openlibs(L); if (getenv("FZ_VERBOSE")) { lua_pushboolean(L, 1); lua_setglobal(L, "VERBOSE"); }
    if (luaL_loadstring(L, SRC)) { fprintf(stderr, "fz: %s\n", lua_tostring(L, -1)); abort(); }
    luaL_requiref(L, "usand", luaopen_usand, 0); luaL_requiref(L, "probe", luaopen_probe, 0);
    if (lua_pcall(L, 2, 1, 0)) { fprintf(stderr, "fz: %s\n", lua_tostring(L, -1)); abort(); }
    lua_setfield(L, LUA_REGISTRYINDEX, "fz.run"); }
  lua_getfield(L, LUA_REGISTRYINDEX, "fz.run"); lua_pushlstring(L, (const char *)d, n);
  if (lua_pcall(L, 1, 0, 0)) {
    const char *e = lua_tostring(L, -1);
    if (e && !strncmp(e, "FATAL", 5)) { fprintf(stderr, "fz: %s\n", e); abort(); } }
  lua_settop(L, 0); return 0; }
