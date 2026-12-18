// SPDX-License-Identifier: MIT
// fuzz_zlib.c - zlib's inflate as dialectsh runs it on untrusted bytes, through core/mod_gz.c (raw deflate: unzip's
// members, with and without a declared size; the gzip applet's streaming reader) and core/mod_gzc.c (the gzip format
// of the File API, each way lib/rt/dsh_file.lua feeds it, codec.h); and dialectsh's own .Z (LZW) decoder in mod_gz.c,
// r:lzw (mode byte 0xF0 and above; the first parameter byte is the header's flags: block mode, maxbits). Input: a
// budget byte (fz.h), a mode byte, two parameter bytes, the data. MIT
#include "lua.h"
#include "lauxlib.h"
#include "fz.h"
#include "codec.h"
int luaopen_dgz(lua_State *L), luaopen_dgzc(lua_State *L);
static const char SRC[] = CODEC
  "local dgz, dgzc = ...\n"
  "return function(s, fd)\n"
  "  local m, a, b = s:byte(1, 3) m, a, b = m or 0, a or 0, b or 0\n"
  "  local data, op = s:sub(4), m % 4\n"
  "  if m >= 0xF0 then local r = dgz.reader(fd) r:bytes(3) r:lzw(-1, a) r:eof()\n"
  "  elseif op == 0 then dgz.inflate_str(data)\n"
  "  elseif op == 1 then dgz.inflate_str(data, a * 256 + b)\n"
  "  elseif op == 2 then local r = dgz.reader(fd) r:bytes(3) r:inflate(-1) r:eof()\n"
  "  else feeds(function() return dgzc.new('d') end, data, (m >> 2) % 3, 1 + a * 256 + b, 1 + (m >> 4) * 97) end\n"
  "end\n";
int LLVMFuzzerTestOneInput(const uint8_t *d, size_t n) {
  static int init; if (!init) { static const lua_CFunction m[] = {luaopen_dgz, luaopen_dgzc, 0}; fz_lua_init(SRC, m); init = 1; }
  if (!n) return 0;
  fz_lua_run(d + 1, n - 1, fz_pickbudget(d[0])); return 0; }
