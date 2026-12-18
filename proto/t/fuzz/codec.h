// SPDX-License-Identifier: MIT
// codec.h - Lua text for fuzz_zlib.c and fuzz_zstd.c: the ways lib/rt/dsh_file.lua feeds a decompressing context
// (core/mod_gzc.c, core/mod_zstd.c): the whole text with a cap (fs.unpack), pieces with what is left of the cap
// (fs.codec), and pieces taken in part, at most cap out each time, what was not taken coming again (fs.lnext). MIT
#define CODEC \
  "local function feeds(new, data, how, cap, piece)\n" \
  "  local ctx = new()\n" \
  "  if how == 0 then local t = ctx:feed(data, cap) if t then ctx:finish() end\n" \
  "  elseif how == 1 then\n" \
  "    local made, i = 0, 1\n" \
  "    while true do\n" \
  "      local s = data:sub(i, i + piece - 1) i = i + piece\n" \
  "      if s == '' then ctx:finish() break end\n" \
  "      local t = ctx:feed(s, cap - made) if not t then break end\n" \
  "      made = made + #t end\n" \
  "  else\n" \
  "    local i, pend, flush = 1, nil, nil\n" \
  "    for _ = 1, 100000 do\n" \
  "      local raw\n" \
  "      if pend then raw, pend = pend, nil else raw = data:sub(i, i + piece - 1) i = i + piece end\n" \
  "      if raw == '' and not flush then ctx:finish() break end\n" \
  "      local t, used = ctx:feed(raw, cap, true) if not t then break end\n" \
  "      flush = nil\n" \
  "      if used < #raw then pend = raw:sub(used + 1) elseif #t >= cap then pend, flush = '', true end end\n" \
  "  end\n" \
  "  ctx:close() end\n"
