-- SPDX-License-Identifier: MIT
-- Literal byte searches shared by str and bytes methods.
local M = {}

-- For valid UTF-8 operands a literal byte match always lands on a
-- code point boundary, including when both byte sequences are reversed.
-- A search from the end of a long text looks at its last bytes first.
local TAIL = 512
function M.locate(obj, needle, right)
  if not right then return (obj:find(needle, 1, true)) end
  local reversed, tail = needle:reverse(), TAIL + #needle
  local pos
  if #obj > 8 * tail then pos = obj:sub(-tail):reverse():find(reversed, 1, true) end
  pos = pos or obj:reverse():find(reversed, 1, true)
  if pos then return #obj - pos - #needle + 2 end
end

-- The same between the bytes first and last of obj. Looking forward to the end of obj copies nothing.
function M.locate_between(obj, needle, right, first, last)
  if not right and last == #obj then return (obj:find(needle, first, true)) end
  if first == 1 and last == #obj then return M.locate(obj, needle, right) end
  local pos = M.locate(obj:sub(first, last), needle, right)
  return pos and first + pos - 1
end

function M.count_nonempty(part, needle)
  local count, pos = 0, 1
  while true do
    local first, last = part:find(needle, pos, true)
    if not first then return count end
    pos, count = last + 1, count + 1
  end
end

function M.matches_affix(part, value, suffix)
  if not part or #value > #part then return false end
  if suffix then return part:sub(#part - #value + 1) == value end
  return part:sub(1, #value) == value
end

-- matches_affix for the bytes first to last of obj
function M.matches_between(obj, first, last, value, suffix)
  if #value > last - first + 1 then return false end
  if suffix then return obj:sub(last - #value + 1, last) == value end
  return obj:sub(first, first + #value - 1) == value
end

function M.split(raw, separator, limit)
  local parts, start = {}, 1
  while #parts ~= limit do
    local first, last = raw:find(separator, start, true)
    if not first then break end
    parts[#parts + 1] = raw:sub(start, first - 1)
    start = last + 1
  end
  parts[#parts + 1] = raw:sub(start)
  return parts
end

return M
