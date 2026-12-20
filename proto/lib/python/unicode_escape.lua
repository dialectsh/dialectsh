-- SPDX-License-Identifier: MIT
-- Named escapes and runtime Unicode lookup share a resolver cached from
-- the first supplied data table. Ordinary names expand on demand.
local SBase, VCount, TCount = 0xAC00, 21, 28
local max_name_bytes = 100
local cached
return function(data)
  if cached then return cached end
  local M = {}

  local function positions(list)
    local result = {}
    for i, name in ipairs(list) do result[name] = i - 1 end
    return result
  end

  local lead, vowel, tail = positions(data.lead), positions(data.vowel), positions(data.tail)
  local function hangul(syllable)
    local first, middle, last = syllable:match("^([^AEIOUWY]*)([AEIOUWY]+)(.*)$")
    local l, v, t = lead[first], vowel[middle], tail[last]
    if l and v and t then
      return SBase + (l * VCount + v) * TCount + t
    end
  end

  local function hexadecimal(ranges, digits)
    if #digits > 6 or digits:sub(1, 1) == "0" then
      return nil
    end
    local code = tonumber(digits, 16)
    for i = 1, #ranges, 2 do
      if code >= ranges[i] and code <= ranges[i + 1] then
        return code
      end
    end
  end

  local names
  local function decode()
    -- Codes are consecutive except at @HEX resets. An entry N:suffix
    -- copies the first N bytes of the previous name before its suffix.
    local lookup, previous, code = {}, "", 0
    for entry in data.encoded:gmatch("[^|\n]+") do
      if entry:sub(1, 1) == "@" then
        code = tonumber(entry:sub(2), 16)
      else
        local count, suffix = entry:match("^(%d+):(.*)$")
        if count then entry = previous:sub(1, tonumber(count)) .. suffix end
        lookup[entry] = code
        previous, code = entry, code + 1
      end
    end
    return lookup
  end

  function M.lookup(name)
    if #name > max_name_bytes then return nil end
    name = name:upper()
    local syllable = name:match("^HANGUL SYLLABLE ([A-Z]+)$")
    if syllable then return hangul(syllable) end
    local prefix, digits = name:match("^([A-Z ]+)%-([0-9A-F]+)$")
    if data.hex[prefix] then return hexadecimal(data.hex[prefix], digits) end
    if not names then names = decode() end
    return names[name]
  end

  cached = M
  return M
end
