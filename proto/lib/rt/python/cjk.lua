-- SPDX-License-Identifier: MIT
local M = {}
local cache = {}
local gap = string.byte(".")
local function bytes(n)
  if n < 256 then return string.char(n) end
  return string.pack(n < 65536 and ">I2" or ">I3", n)
end

local function mapping(name)
  if cache[name] then return cache[name] end
  local data = R.need("python/cjk/" .. name)
  local map = {read = {}, write = {}, ranges = data.ranges}
  for first, row in data.rows:gmatch("(%x+) ([^\n]+)") do
    local n = tonumber(first, 16)
    for _, cp in utf8.codes(row) do
      if cp ~= gap then
        map.read[n] = utf8.char(cp)
        map.write[cp] = bytes(n)
      end
      n = n + 1
    end
  end
  -- Duplicate decodings use the encoder preference saved by gen_cjk.py.
  for cp, n in data.preferred:gmatch("(%x+) (%x+)") do
    map.write[tonumber(cp, 16)] = bytes(tonumber(n, 16))
  end
  cache[name] = map
  return map
end

-- GB18030 four-byte pointers and Unicode values are both ordered.
-- Rows hold the first pointer, first code point and length of a contiguous run.
local POINTER, CODEPOINT = 1, 2
local function convert(ranges, key, column)
  local low, high = 1, #ranges
  while low <= high do
    local mid = (low + high) // 2
    local r = ranges[mid]
    local delta = key - r[column]
    if delta < 0 then high = mid - 1
    elseif delta >= r[3] then low = mid + 1
    else return r[POINTER + CODEPOINT - column] + delta end
  end
end

-- EUC-KR spells non-KS syllables as filler, initial, vowel and final.
local vowel_count, final_count = 21, 28
local syllables_per_initial = vowel_count * final_count
local initials = {1, 2, 4, 7, 8, 9, 17, 18, 19, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30}
local finals = {52, 1, 2, 3, 4, 5, 6, 7, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 20, 21, 22, 23, 24, 26, 27, 28, 29, 30}
local function position(list, b)
  for i, v in ipairs(list) do
    if b == 160 + v then return i - 1 end
  end
end

local function hangul(s, i)
  local a, l, b, v, c, t = s:byte(i + 2, i + 7)
  if a ~= 164 or b ~= 164 or c ~= 164 or v < 191 or v > 211 then return end
  l, t = position(initials, l), position(finals, t)
  if l and t then return utf8.char(0xac00 + (l * vowel_count + v - 191) * final_count + t) end
end

local function encoded(map, name, cp)
  if cp < 128 then return string.char(cp) end
  if map.write[cp] then return map.write[cp] end
  if map.ranges then
    -- A four-byte pointer has successive radices 126, 10, 126 and 10.
    local p = convert(map.ranges, cp, CODEPOINT)
    if p then return string.char(129 + p // 12600, 48 + p // 1260 % 10, 129 + p // 10 % 126, 48 + p % 10) end
  elseif name == "euc_kr" and cp >= 0xac00 and cp <= 0xd7a3 then
    local n = cp - 0xac00
    local initial = initials[n // syllables_per_initial + 1]
    local vowel = n // final_count % vowel_count
    local final = finals[n % final_count + 1]
    return string.char(164, 212, 164, 160 + initial, 164, 191 + vowel, 164, 160 + final)
  end
end

local illegal = "illegal multibyte sequence"
local ascii, roman, jis = 0x424200, 0x424a00, 0x42c200
local shifts = {[ascii] = "\27(B", [roman] = "\27(J", [jis] = "\27$B"}
function M.encode(P, name, s, mode, final, state)
  state = state or ascii
  local map = mapping(name)
  local out, index = {}, 0
  local iso = name == "iso2022_jp"
  local function shift(target)
    if iso and target ~= state then
      out[#out + 1] = shifts[target]
      state = target
    end
  end
  for _, cp in utf8.codes(s, true) do
    local raw = encoded(map, name, cp)
    local target = ascii
    if iso and (cp == 165 or cp == 8254) then
      raw, target = cp == 165 and "\\" or "~", roman
    elseif raw and cp >= 128 then target = jis
    elseif not raw then
      if mode == "surrogateescape" and cp >= 0xdc80 and cp <= 0xdcff then
        raw, target = string.char(cp - 0xdc00), state
      elseif mode == "replace" then raw = "?"
      elseif mode == "ignore" then raw, target = "", state
      elseif mode == "xmlcharrefreplace" then raw = "&#" .. cp .. ";"
      elseif mode == "backslashreplace" or mode == "namereplace" then
        local label = mode == "namereplace" and P.codec.unicode_name(cp)
        raw = label and ("\\N{" .. label .. "}") or P.codec.escape(cp)
      else
        P.codec.invalid(mode, "UnicodeEncodeError", name, s, index, index + 1, illegal)
      end
    end
    shift(target)
    out[#out + 1] = raw
    index = index + 1
  end
  if final then shift(ascii) end
  return table.concat(out), state
end

-- The low state byte selects G0, the next selects G1. Bit 7 marks
-- double-byte sets. Preserve these flags across incremental calls.
local designations = {["(B"] = 66, ["(J"] = 74, ["$B"] = 194, ["$@"] = 192, ["$(B"] = 194, ["$(@"] = 192}
local passthrough = 0x200000000
local escape_limit = 16
local function japanese(map, s, i, state)
  local a, b = s:byte(i, i + 1)
  if state & passthrough ~= 0 then
    if a >= 64 and a <= 90 then state = state & ~passthrough end
    return utf8.char(a), 1, state
  end
  if a == 27 then
    if not b then return nil, 2 end
    if b == 36 or b == 40 or b == 38 or b == 41 or b == 46 then
      local limit = i + escape_limit - 1
      local last = s:sub(i + 2, limit):find("[@-Z]")
      if last and s:sub(i + 1, i + 2) == "&@" then
        last = s:sub(i + 3, limit):find("[@-Z]")
        if last then last = last + 1 end
      end
      if not last then return nil, limit <= #s and 1 or escape_limit end
      local key = s:sub(i + 1, i + 1 + last)
      if key == "&@\27$B" then key = "$B" end
      local value = designations[key]
      if value then return "", last + 2, (state & ~255) | value end
      if key:find(")", 1, true) then
        value = designations[key:gsub("%)", "(")]
        if value then return "", last + 2, (state & ~0xff00) | (value << 8) end
      end
      return nil, last + 2
    end
    return "\27", 1, state | passthrough
  end
  if a >= 128 then return nil, 1 end
  local set = state & 255
  if a >= 32 and set >= 128 then return b and map.read[a * 256 + b], 2 end
  if set == 74 then
    if a == 92 then return "¥", 1 end
    if a == 126 then return "‾", 1 end
  end
  return string.char(a), 1
end

-- Return the decoded text, byte count and optional new state. A count past
-- the buffer with no text tells incremental decoders to wait for more bytes.
local function unit(map, name, s, i, state)
  if name == "iso2022_jp" then return japanese(map, s, i, state) end
  local a, b, c, d = s:byte(i, i + 3)
  if a < 128 then return string.char(a), 1 end
  if map.read[a] then return map.read[a], 1 end
  if name == "shift_jis" and (a == 128 or a == 160 or a >= 235) then return nil, 1 end
  if not b then return nil, 2 end
  local key = a * 256 + b
  if name == "euc_jp" and a == 143 then
    if not c then return nil, 3 end
    local text = map.read[key * 256 + c]
    return text, text and 3 or 1
  elseif map.ranges and b >= 48 and b <= 57 then
    if not d then return nil, 4 end
    if a >= 129 and a <= 254 and c >= 129 and c <= 254 and d >= 48 and d <= 57 then
      local p = (((a - 129) * 10 + b - 48) * 126 + c - 129) * 10 + d - 48
      local cp = convert(map.ranges, p, POINTER)
      if cp then return utf8.char(cp), 4 end
    end
    return nil, 1
  elseif name == "euc_kr" and key == 0xa4d4 then
    if i + 7 > #s then return nil, 8 end
    local text = hangul(s, i)
    return text, text and 8 or 1
  end
  local text = map.read[key]
  return text, text and 2 or 1
end

function M.decode(P, name, s, mode, final, state)
  state = state or 0x424242
  local map = mapping(name)
  local out, i = {}, 1
  while i <= #s do
    local text, n, next_state = unit(map, name, s, i, state)
    if not text then
      local reason = illegal
      if i + n - 1 > #s then
        if not final then break end
        n = #s - i + 1
        reason = "incomplete multibyte sequence"
      end
      if mode == "ignore" then text = ""
      elseif mode == "replace" then text = "�"
      elseif mode == "backslashreplace" then
        text = s:sub(i, i + n - 1):gsub(".", function(b) return P.codec.escape(b:byte()) end)
      elseif mode == "surrogateescape" and s:byte(i) >= 128 then
        local count = math.min(n, 4)
        n = 1
        while n < count and s:byte(i + n) >= 128 do n = n + 1 end
        text = s:sub(i, i + n - 1):gsub(".", function(b) return utf8.char(0xdc00 + b:byte()) end)
      else
        P.codec.invalid(mode, "UnicodeDecodeError", name, P.bytes(s), i - 1, i + n - 1, reason)
      end
    end
    state = next_state or state
    out[#out + 1] = text
    i = i + n
  end
  return table.concat(out), i - 1, state
end
return M
