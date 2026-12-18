// SPDX-License-Identifier: MIT
// fuzz_zstd.c - zstd's decoder as dialectsh runs it on untrusted bytes, through core/mod_zstd.c: the File API's
// context (window limit 10..27 bits as maxWindow allows, the frame header checked by the glue first; each way
// lib/rt/dsh_file.lua feeds it, codec.h), and the unzstd/zstdcat path between descriptors, with and without
// passthrough (zstd -dcf). Input: a budget byte (fz.h), a mode byte, two parameter bytes, the data (the descriptor
// path reads all of it, the mode bytes included). MIT
#include "lua.h"
#include "lauxlib.h"
#include "fz.h"
#include "codec.h"
int luaopen_dzs(lua_State *L);
static const char SRC[] = CODEC
  "local dzs = ...\n"
  "return function(s, fd)\n"
  "  local m, a, b = s:byte(1, 3) m, a, b = m or 0, a or 0, b or 0\n"
  "  local data = s:sub(4)\n"
  "  if m % 4 == 0 then dzs.decompress(fd, -1, (m >> 2) % 2 == 1)\n"
  "  else local w = 10 + a % 18\n"
  "    feeds(function() return dzs.new('d', w) end, data, (m >> 2) % 3, 1 + (b * 4099) % 70000, 1 + (m >> 4) * 97) end\n"
  "end\n";
int LLVMFuzzerTestOneInput(const uint8_t *d, size_t n) {
  static int init; if (!init) { static const lua_CFunction m[] = {luaopen_dzs, 0}; fz_lua_init(SRC, m); init = 1; }
  if (!n) return 0;
  fz_lua_run(d + 1, n - 1, fz_pickbudget(d[0])); return 0; }
