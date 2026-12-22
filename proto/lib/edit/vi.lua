-- SPDX-License-Identifier: MIT
-- Small vi command map. The editor keeps insertion points between clusters.
local function normal(e)
  e.viop = nil
  e.normal = true
  if e.cur > #e.buf then e.cur = e:left(e.cur) end
end

local function key(e, k)
  local op = e.viop
  e.viop = nil
  if op then
    if k == "w" then
      e:delete(e.cur, e:wordright(), true)
    elseif k == op then
      e:delete(1, #e.buf + 1, true)
    else
      return
    end
    if op == "c" then e.normal = nil end
  elseif k == "d" or k == "c" then
    e.viop = k
  elseif k == "b" then
    e.cur = e:wordleft()
  elseif k == "h" then
    e.cur = e:left(e.cur)
  elseif k == "l" then
    e.cur = e:right(e.cur)
  elseif k == "0" then
    e.cur = 1
  elseif k == "$" then
    e.cur = #e.buf + 1
  elseif k == "x" then
    e:delete(e.cur, e:right(e.cur), true)
  elseif k == "i" or k == "I" or k == "a" or k == "A" then
    if k == "I" then e.cur = 1 end
    if k == "a" then e.cur = e:right(e.cur) end
    if k == "A" then e.cur = #e.buf + 1 end
    e.normal = nil
  end
  if e.normal and e.cur > #e.buf then e.cur = e:left(e.cur) end
end
return {normal = normal, key = key}
