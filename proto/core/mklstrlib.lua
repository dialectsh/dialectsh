-- SPDX-License-Identifier: MIT
-- mklstrlib.lua IN OUT: Lua's lstrlib.c with dsh's hooks (step counting in pattern matching, the string.find weight). MIT
local i, o = assert(arg[1]), assert(arg[2])
local f = assert(io.open(i, 'rb')); local s = f:read('a'); f:close()
-- insert TEXT as a line before (or after) the one line that starts with PREFIX
local function at(prefix, text, after)
  local r, n = {}, 0
  for l in (s .. '\n'):gmatch('(.-)\n') do
    if l:sub(1, #prefix) == prefix then
      n = n + 1
      if after then r[#r + 1] = l; r[#r + 1] = text else r[#r + 1] = text; r[#r + 1] = l end
    else r[#r + 1] = l end
  end
  assert(n == 1, 'mklstrlib: ' .. prefix .. ': ' .. n .. ' lines')
  s = table.concat(r, '\n')
end
at('  if (l_unlikely(ms->matchdepth-- == 0))', '  dsh_step(ms->L);')
at('static const char *match (MatchState *ms, const char *s, const char *p);', 'void dsh_step (lua_State *L); void dsh_findL (lua_State *L); void dsh_weight (size_t n);')
at('      init++;   ', '      dsh_weight(l2);', true)
at('    const char *s2 = lmemfind', '    dsh_findL(L);')
at('static const char *lmemfind', 'void dsh_weight (size_t n);')
at('static int str_find_aux', 'void dsh_findL (lua_State *L);')
-- string.format('%a'): dialectsh's formatter, glibc's form on every C library (core/compat.c)
at('#if !defined(lua_number2strx)', '#undef lua_number2strx\nint dsh_fmt_a (char *b, size_t n, const char *spec, double x);\n#define lua_number2strx(L,b,sz,f,n) ((void)(L), dsh_fmt_a(b,sz,f,(double)(n)))')
-- an empty string repeated n times is empty at once: Lua's loop of n empty copies runs with no cancel point
local n0; s, n0 = s:gsub('\n  if %(n <= 0%)\n    lua_pushliteral', '\n  if (n <= 0 || l + lsep == 0)\n    lua_pushliteral')
assert(n0 == 1, 'mklstrlib: str_rep')
f = assert(io.open(o, 'wb')); f:write(s); f:close()
