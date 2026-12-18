// SPDX-License-Identifier: MIT
// fuzz_pcre2.c - PCRE2 compile and match as dialectsh runs them on untrusted patterns and subjects, through
// core/mod_pcre.c (its options, newline, nesting and match limits): grep -P and rg (lines(), with and without u and
// i), the dialectsh script's re { } ("u" and the script's flags), jq ("UDJ": deep limits, exec with A/E/N/S, longest()
// by DFA, on valid UTF-8 as jq makes it). Input: a budget byte (fz.h), two flag bytes, the pattern, a NUL, the
// subject. And mod_pcre's own loops (back, fwd, countnl, lastnl, lines, longest) at offsets taken from the flag
// bytes, the buffer's ends and past them included. MIT
#include "lua.h"
#include "lauxlib.h"
#include "fz.h"
int luaopen_pcre(lua_State *L);
static const char SRC[] =
  "local pcre = ...\n"
  "local CF = {'i', 'm', 's', 'x', 'J', 'L'}\n"
  "local MF = {'A', 'E', 'N', 'S'}\n"
  "local function utf8ok(s) local t, i = {}, 1\n"
  "  while true do local n, bad = utf8.len(s, i) if n then t[#t + 1] = s:sub(i) break end\n"
  "    t[#t + 1] = s:sub(i, bad - 1) .. '?' i = bad + 1 end\n"
  "  return table.concat(t) end\n"
  "return function(s)\n"
  "  local a, b = s:byte(1, 2) a, b = a or 0, b or 0\n"
  "  local body = s:sub(3) local z = body:find('\\0', 1, true)\n"
  "  local pat, subj = z and body:sub(1, z - 1) or body, z and body:sub(z + 1) or ''\n"
  "  local kind = a % 4 local fl = ({'', 'u', 'n', 'UDJ'})[kind + 1]\n"
  "  for k = 1, #CF do if (b >> (k - 1)) & 1 == 1 then fl = fl .. CF[k] end end\n"
  "  if kind == 3 then pat, subj = utf8ok(pat), utf8ok(subj) end\n"
  "  local o1 = ((a << 8 | b) % (#subj + 8)) - 2 local o2 = (b * 31 + a) % (#subj + 8) - 2 local k = (a ~ b) % 9 - 1\n"
  "  pcre.back(subj, o1, k) pcre.fwd(subj, o1, k) pcre.countnl(subj, o1, o2) pcre.lastnl(subj)\n"
  "  local re = pcre.compile(pat, fl) if not re then return end\n"
  "  re:ncap() re:names()\n"
  "  re:lines(subj, o2, b & 1 == 1, k) if kind ~= 3 then re:longest(subj, o1) end\n"
  "  local mf = '' for k = 1, 4 do if (a >> (k + 1)) & 1 == 1 then mf = mf .. MF[k] end end\n"
  "  local init = 1 + (b >> 6) * (#subj // 3)\n"
  "  if kind == 3 then re:exec(subj, init, mf) re:longest(subj, init, (mf:gsub('[^AN]', '')))\n"
  "  else re:find(subj, init) re:lines(subj, 0, (a >> 6) & 1 == 1, 1 << 30) re:exec(subj, init, mf) end\n"
  "  re:close()\n"
  "end\n";
int LLVMFuzzerTestOneInput(const uint8_t *d, size_t n) {
  static int init; if (!init) { static const lua_CFunction m[] = {luaopen_pcre, 0}; fz_lua_init(SRC, m); init = 1; }
  if (!n) return 0;
  fz_lua_run(d + 1, n - 1, fz_pickbudget(d[0])); return 0; }
