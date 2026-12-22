-- SPDX-License-Identifier: MIT
-- mkwidth.lua TABLE OUT: the display widths of lib/pure/width.lua as a C table for core/wctab.c, run by the plain Lua
-- that build.sh builds first. The ranges {first, last, width} are in order and do not overlap (checked here). MIT
local ranges = dofile(assert(arg[1], "usage: mkwidth.lua TABLE OUT"))
local out = {"static const struct {\n  unsigned first, last;\n  int width;\n} WIDTH[] = {\n"}
local last = -1
for _, r in ipairs(ranges) do
  assert(r[1] > last and r[2] >= r[1], "ranges out of order")
  last = r[2]
  out[#out + 1] = ("  {%d, %d, %d},\n"):format(r[1], r[2], r[3])
end
out[#out + 1] = "};\n"
local f = assert(io.open(arg[2], "wb"))
f:write(table.concat(out))
f:close()
