-- SPDX-License-Identifier: MIT
-- Literal byte searches shared by str and bytes methods.
local M = {}

-- For valid UTF-8 operands a literal byte match always lands on a
-- code point boundary, including when both byte sequences are reversed.
function M.locate(obj, needle, right)
  if not right then return (obj:find(needle, 1, true)) end
  local pos = obj:reverse():find(needle:reverse(), 1, true)
  if pos then return #obj - pos - #needle + 2 end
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
