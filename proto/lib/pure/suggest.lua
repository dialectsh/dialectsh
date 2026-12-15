-- SPDX-License-Identifier: MIT
-- suggest.lua: the known name closest to a mistyped one, for the "did you mean" part of an error message. MIT
-- S.near(word, names) -> name or nil. names is a list of strings or a table whose string keys are the names.
-- A name is close when its edit distance (insert, delete, change, swap of two neighbours; case counts as half)
-- is at most 1 for a word of up to 4 characters, 2 up to 8, else 3; a word under 3 characters has no near names
-- (any one-letter name is one edit from any other). Of equally close names the shortest, then the
-- first in byte order, wins, so the answer does not depend on table order.
local S = {}

local function dist(a, b, cap)
  local la, lb = #a, #b
  if math.abs(la - lb) > cap then return cap + 1 end
  local prev2, prev, cur = {}, {}, {}
  for j = 0, lb do prev[j] = j end
  for i = 1, la do
    cur = {[0] = i}
    local ca = a:sub(i, i)
    local best = i
    for j = 1, lb do
      local cb = b:sub(j, j)
      local cost = 0
      if ca ~= cb then cost = (ca:lower() == cb:lower()) and 0.5 or 1 end
      local d = math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
      if i > 1 and j > 1 and ca == b:sub(j - 1, j - 1) and a:sub(i - 1, i - 1) == cb then d = math.min(d, prev2[j - 2] + 1) end
      cur[j] = d
      if d < best then best = d end
    end
    if best > cap then return cap + 1 end
    prev2, prev = prev, cur
  end
  return prev[lb]
end
S.dist = dist

function S.near(word, names)
  if type(word) ~= "string" or #word < 3 or not names then return nil end
  local cap = #word <= 4 and 1 or #word <= 8 and 2 or 3
  local best, bd
  local function try(n)
    if type(n) ~= "string" or n == word then return end
    local d = dist(word, n, cap)
    if d <= cap and (not bd or d < bd or d == bd and (#n < #best or #n == #best and n < best)) then best, bd = n, d end
  end
  if names[1] ~= nil then for _, n in ipairs(names) do try(n) end
  else for n in pairs(names) do try(n) end end
  return best
end

return S
