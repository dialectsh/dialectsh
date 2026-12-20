-- SPDX-License-Identifier: MIT
-- The lexer calls normalize to validate original identifier characters and return NFKC text.
-- Invalid characters return nil, byte position and code point.
local data = require("identifier_data")
local M = {}

-- Each run gives an inclusive source range and its first destination.
for i = 1, #data.runs, 3 do
  local first, last, target = data.runs[i], data.runs[i + 1], data.runs[i + 2]
  for code = first, last do data.decompose[code] = target + code - first end
end

local function valid(code, first)
  local mask = first and 1 or 2
  local xid = data.xid
  -- Each entry is (inclusive endpoint << 2) | start_bit | continue_bit.
  local low, high = 1, #xid
  while low < high do
    local mid = (low + high) // 2
    if xid[mid] >> 2 < code then low = mid + 1 else high = mid end
  end
  return xid[low] & mask ~= 0
end

local function decompose(input)
  local result = {}
  for pos, code in utf8.codes(input) do
    if not valid(code, pos == 1) then return nil, pos, code end
    local replacement = data.decompose[code]
    if type(replacement) == "table" then
      table.move(replacement, 1, #replacement, #result + 1, result)
    else
      result[#result + 1] = replacement or code
    end
  end
  return result
end

-- Keep equal combining classes in source order. Most runs are ordered
-- already. Bound the work on arbitrarily long runs of disordered marks.
local combining = data.combining
local function reorder(codes)
  local first, last, dirty = 1, 0, false
  for i = 1, #codes + 1 do
    local rank = combining[codes[i]] or 0
    if rank == 0 then
      if dirty then
        local indices, sorted = {}, {}
        for j = first, i - 1 do indices[#indices + 1] = j end
        table.sort(indices, function(a, b)
          local x, y = combining[codes[a]], combining[codes[b]]
          return x < y or (x == y and a < b)
        end)
        for k, j in ipairs(indices) do sorted[k] = codes[j] end
        table.move(sorted, 1, #sorted, first, codes)
      end
      first, dirty = i + 1, false
    elseif rank < last then
      dirty = true
    end
    last = rank
  end
end

local SBase, VCount, TCount = 0xAC00, 21, 28
local code_point_bits = 21

-- Hangul syllables are already composed. Leave them intact on input, and
-- combine Jamo algorithmically here. A final consonant can also extend an
-- existing LV syllable. No other character composes with a Hangul syllable.
local function pair(a, b)
  if a >= 0x1100 and a < 0x1113 and b >= 0x1161 and b < 0x1176 then
    return SBase + ((a - 0x1100) * VCount + b - 0x1161) * TCount
  end
  if a >= SBase and a <= 0xD7A3 and (a - SBase) % TCount == 0 and b > 0x11A7 and b < 0x11C3 then
    return a + b - 0x11A7
  end
  return data.compose[(a << code_point_bits) | b]
end

local function compose(codes)
  local out, starter, at, last = {}, nil, nil, 0
  for _, code in ipairs(codes) do
    local rank = combining[code] or 0
    local combined
    if starter and (last == 0 or last < rank) then
      combined = pair(starter, code)
    end
    if combined then
      starter, out[at] = combined, utf8.char(combined)
    else
      out[#out + 1] = utf8.char(code)
      if rank == 0 then starter, at = code, #out end
      last = rank
    end
  end
  return table.concat(out)
end

function M.normalize(input)
  local codes, bad, code = decompose(input)
  if not codes then return nil, bad, code end
  reorder(codes)
  return compose(codes)
end

return M
