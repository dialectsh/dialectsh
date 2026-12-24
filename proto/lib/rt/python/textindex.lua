-- SPDX-License-Identifier: MIT
-- Characters of a str by number. A str is a Lua string of UTF-8 (lone surrogates included), so its length and the
-- place of character i need a walk over the text. This module remembers the walk for the few strings used last:
-- s[i], s[i:j], len(s) and s.find(x, i) in a loop then take constant time.
local M = {}
local len, offset, sub, address = utf8.len, utf8.offset, string.sub, vp.address

-- Shorter strings are walked each time: that costs no more than looking them up.
local SHORT = 128
M.SHORT = SHORT
-- Non-ASCII text gets the byte offset of every STEP-th character, so a walk is never longer than that.
local STEP = 64
-- Two strings compared character by character, and two more. An entry is found by the string's address: `==` between two
-- long strings that are equal, or differ late, reads both to there, at each step of a loop over them.
local SLOTS = 4

-- The slots live in one table that nothing else holds, so that a long string is not kept beyond the next collection.
-- Until then an entry holds its string, whose address is therefore no other's: slots.at[address] is the entry.
local holder = setmetatable({}, {__mode="v"})

-- the entry of a string: n characters, and the marks found so far
local function entry(s)
  local slots, key = holder[1], address(s)
  if not slots then
    slots = {next=0, at={}}
    holder[1] = slots
  end
  local e = slots.at[key]
  if e then return e end
  e = {text=s, key=key, n=len(s, 1, -1, true)}
  local i = slots.next % SLOTS + 1
  if slots[i] then slots.at[slots[i].key] = nil end
  slots[i], slots.next, slots.at[key] = e, i, e
  return e
end

-- len(s) alone is asked of many strings once: only the second time in a row makes an entry.
function M.length(s)
  if #s <= SHORT then return (len(s, 1, -1, true)) end
  local slots, key = holder[1], address(s)
  if not slots or slots.asked == key then return entry(s).n end
  local e = slots.at[key]
  if e then return e.n end
  slots.asked = key
  return (len(s, 1, -1, true))
end

-- Marks are added as far as they are needed: marks[k] is where character k*STEP+1 begins.
local function extend(e)
  local list, last = e.marks, e.last
  if not list then
    list, last = {[0]=1}, 0
    e.marks, e.last = list, last
  end
  local pos = offset(e.text, STEP + 1, list[last])
  if not pos then return false end
  e.last = last + 1
  list[last + 1] = pos
  return true
end

-- the byte where character i begins, 1 <= i <= length+1
local function place(e, i)
  local s, n = e.text, e.n
  if n == #s then return i end
  if i <= STEP then return (offset(s, i)) end
  if i > n then return #s + 1 end
  if n - i < STEP then return (offset(s, i - n - 1)) end
  i = i - 1
  local k = i // STEP
  while (e.last or 0) < k do extend(e) end
  local pos = e.marks[k]
  i = i % STEP
  if i == 0 then return pos end
  return (offset(s, i + 1, pos))
end

-- the byte where character i begins, 1 <= i <= length+1
function M.place(s, i)
  if #s <= SHORT then return (offset(s, i)) end
  return place(entry(s), i)
end

-- how many characters begin before byte pos, itself the first byte of a character or #s+1
function M.count(s, pos)
  if #s <= SHORT then return (len(s, 1, pos - 1, true)) end
  local e = entry(s)
  if e.n == #s then return pos - 1 end
  while (e.last and e.marks[e.last] or 0) < pos and extend(e) do end
  local list = e.marks
  local low, high = 0, e.last
  while low < high do
    local mid = (low + high + 1) // 2
    if list[mid] <= pos then low = mid else high = mid - 1 end
  end
  return low * STEP + len(s, list[low], pos - 1, true)
end

-- character k, counted from 0 or, when negative, from the end; nil when there is none
function M.char(s, k)
  local size = #s
  if size <= SHORT then
    local n = len(s, 1, -1, true)
    if k < 0 then k = k + n end
    if k < 0 or k >= n then return nil end
    if n == size then return sub(s, k + 1, k + 1) end
    local pos = offset(s, k + 1)
    return sub(s, pos, offset(s, 2, pos) - 1)
  end
  local e = entry(s)
  local n = e.n
  if k < 0 then k = k + n end
  if k < 0 or k >= n then return nil end
  if n == size then return sub(s, k + 1, k + 1) end
  local pos = place(e, k + 1)
  return sub(s, pos, offset(s, 2, pos) - 1)
end

-- characters start, start+step ... up to but without stop, counted from 0 and already within the text
function M.slice(s, start, stop, step)
  if step == 1 then
    if start >= stop then return "" end
    if start == 0 and stop == M.length(s) then return s end
    return sub(s, M.place(s, start + 1), M.place(s, stop + 1) - 1)
  end
  if step == -1 and M.length(s) == #s then
    if start <= stop then return "" end
    return sub(s, stop + 2, start + 1):reverse()
  end
  local parts, char = {}, M.char
  for i = start, stop - (step > 0 and 1 or -1), step do parts[#parts+1] = char(s, i) end
  return table.concat(parts)
end

-- The entry's place for what another module derives from the text (re: its code points); nil for a short string.
function M.memo(s)
  return #s > SHORT and entry(s) or nil
end

return M
