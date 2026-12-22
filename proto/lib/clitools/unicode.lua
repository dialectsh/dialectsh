-- SPDX-License-Identifier: MIT
-- unicode: display width of UTF-8 text (wcwidth) from compact range tables: combining/zero-width = 0, East Asian
-- wide and fullwidth, emoji presentation = 2, everything else 1. Approximation of the C-library tables. MIT
local M = {}
local ranges=vp.libload(DSH_LIB.."/pure/width.lua",_ENV)()
function M.wcwidth(c)
  if c==0 then return 0 end
  if c<32 or c>=0x7f and c<0xa0 then return -1 end
  local lo,hi=1,#ranges
  while lo<=hi do
    local mid=(lo+hi)//2
    local row=ranges[mid]
    if c<row[1] then hi=mid-1
    elseif c>row[2] then lo=mid+1
    else return row[3] end
  end
  return 1
end
function M.width(s)
  local w = 0
  local ok = utf8.len(s)
  if ok then for _, c in utf8.codes(s) do local x = M.wcwidth(c) w = w + (x < 0 and 0 or x) end return w end
  for i = 1, #s do w = w + 1 end return w -- invalid UTF-8: one cell per byte
end
return M
