// SPDX-License-Identifier: MIT
// fuzz_sqlite.c - SQLite as a dialectsh script under untrusted or policy limits runs it, through core/mod_sqlite.c:
// an in-memory database opened by dsql.open (its authorizer, page caps, length limits, defensive mode, progress
// handler), the open hook refusing every file, fuzzed SQL run by db:exec or the last statement read row by row by
// db:iter. The simulated signal (fz.h) ends a statement through the progress handler; without one, the harness
// itself stops a statement after about 2,000,000 VM steps, as Ctrl-C would. Input: a budget byte, a mode byte, the
// SQL text. MIT
#include "lua.h"
#include "lauxlib.h"
#include "fz.h"
int luaopen_dsql(lua_State *L);
static const char SRC[] =
  "local dsql = ...\n"
  "dsql.hook(function() return nil, 'no files in the fuzz harness' end)\n"
  "return function(s)\n"
  "  local m = s:byte(1) or 0 local sql = s:sub(2)\n"
  "  local db = assert(dsql.open(':memory:', 'rwc', 1 << 26))\n"
  "  local ok = pcall(function()\n"
  "    if m % 2 == 0 then db:exec(sql, {}, 0)\n"
  "    else local names, cur = db:iter(sql, {}, 0)\n"
  "      if cur then for _ = 1, 100000 do local row = cur:step() if not row then break end end cur:close() end end\n"
  "  end)\n"
  "  db:close()\n"
  "end\n";
int LLVMFuzzerTestOneInput(const uint8_t *d, size_t n) {
  static int init; if (!init) { static const lua_CFunction m[] = {luaopen_dsql, 0}; fz_lua_init(SRC, m); init = 1; }
  if (!n) return 0;
  // the progress handler polls every 1,000 steps: 2,000 polls bound one input when no signal was asked for
  long b = fz_pickbudget(d[0]); fz_lua_run(d + 1, n - 1, b < 0 ? 2000 : b); return 0; }
