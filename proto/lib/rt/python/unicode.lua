-- SPDX-License-Identifier: MIT
-- CPython 3.13 str properties and full Unicode 15.1 case conversion. Decode
-- in lax mode so lone surrogates survive until the stdout encoding step.
local data = R.need("python/unicode_data")
local bits = data.bits
local cased = bits.upper | bits.lower | bits.title
local methods = {}
local M = {methods = methods}

-- First pair whose inclusive end is at least code. Our ranges cover every
-- code point. The shared ignorable ranges have gaps, so also check the start.
local function lookup(ranges, code)
  local low, high = 1, #ranges // 2 + 1
  while low < high do
    local mid = (low + high) // 2
    if ranges[2 * mid] < code then low = mid + 1 else high = mid end
  end
  return ranges[2 * low - 1]
end

local ascii = {}
for code = 0, 127 do ascii[code] = lookup(data.ranges, code) end

local function flags(code)
  return ascii[code] or lookup(data.ranges, code)
end

function M.space(code) return flags(code) & bits.space ~= 0 end
function M.printable(code) return flags(code) & bits.printable ~= 0 end

-- Decimal digits occur in contiguous runs of full ten-character alphabets.
-- Reuse the property table for the numeric constructors, including adjacent
-- alphabets such as the mathematical double-struck and sans-serif digits.
function M.numeric_ascii(text)
  if not text:find("[\128-\255]") then return text end
  local out = {}
  for _, code in utf8.codes(text, true) do
    if code >= 128 then
      if M.space(code) then
        code = 32
      elseif flags(code) & bits.decimal ~= 0 then
        local first = code
        while flags(first-1) & bits.decimal ~= 0 do first = first - 1 end
        code = 48 + (code-first) % 10
      else
        return nil
      end
    end
    out[#out+1] = string.char(code)
  end
  return table.concat(out)
end

local function every(mask, allow_empty)
  return function(text)
    if text == "" then return allow_empty == true end
    for _, code in utf8.codes(text, true) do
      if flags(code) & mask == 0 then return false end
    end
    return true
  end
end

methods.isalpha = every(bits.alpha)
methods.isalnum = every(bits.alpha | bits.numeric)
methods.isdecimal = every(bits.decimal)
methods.isdigit = every(bits.digit)
methods.isnumeric = every(bits.numeric)
methods.isspace = every(bits.space)
methods.isprintable = every(bits.printable, true)

function methods.isascii(text)
  return text:find("[\128-\255]") == nil
end

function methods.isidentifier(text)
  for pos, code in utf8.codes(text, true) do
    local mask = pos == 1 and bits.start or bits.continue
    if flags(code) & mask == 0 then return false end
  end
  return text ~= ""
end

local function uniform_case(mask)
  return function(text)
    local found = false
    for _, code in utf8.codes(text, true) do
      local prop = flags(code)
      if prop & cased ~= 0 then
        if prop & mask == 0 then return false end
        found = true
      end
    end
    return found
  end
end

methods.islower = uniform_case(bits.lower)
methods.isupper = uniform_case(bits.upper)

function methods.istitle(text)
  local found, previous = false, false
  for _, code in utf8.codes(text, true) do
    local prop = flags(code)
    if prop & cased == 0 then
      previous = false
    else
      if previous ~= (prop & bits.lower ~= 0) then return false end
      found, previous = true, true
    end
  end
  return found
end

-- Inspect the original text at capital sigma. Case-ignorable characters
-- may themselves be cased, so check that property first in both directions.
local function cased_neighbor(text, pos, step, ignorable)
  while true do
    pos = utf8.offset(text, step, pos)
    if not pos or pos > #text then return false end
    local code = utf8.codepoint(text, pos, pos, true)
    local start = lookup(ignorable, code)
    if not start or start > code then return flags(code) & cased ~= 0 end
  end
end

local function lowercase(text, pos, code, maps)
  if code == 0x3a3 and cased_neighbor(text, pos, -1, maps.ignorable)
      and not cased_neighbor(text, pos, 2, maps.ignorable) then
    return "ς"
  end
  return maps.lower[code]
end

-- Use gsub's string buffer so a long result needs no table slot per
-- character. ASCII lookup tables avoid the host locale's byte casing.
local ascii_lower, ascii_upper, ascii_swap = {}, {}, {}
for code = 65, 90 do
  local upper, lower = string.char(code), string.char(code + 32)
  ascii_lower[upper], ascii_upper[lower] = lower, upper
  ascii_swap[upper], ascii_swap[lower] = lower, upper
end

local function recase(mode)
  return function(text)
    if mode ~= "capitalize" and mode ~= "title" and methods.isascii(text) then
      if mode == "upper" then return (text:gsub("[a-z]", ascii_upper)) end
      if mode == "swapcase" then return (text:gsub("[a-zA-Z]", ascii_swap)) end
      return (text:gsub("[A-Z]", ascii_lower))
    end
    local maps = R.pure("ucase")
    local previous = false
    local function convert(pos)
      local code = utf8.codepoint(text, pos, pos, true)
      local mapped
      if mode == "casefold" then
        mapped = maps.fold[code] or maps.lower[code]
      elseif mode == "upper" then
        mapped = maps.upper[code]
      elseif mode == "swapcase" then
        local prop = flags(code)
        if prop & bits.upper ~= 0 then
          mapped = lowercase(text, pos, code, maps)
        elseif prop & bits.lower ~= 0 then
          mapped = maps.upper[code]
        end
      elseif (mode == "title" and not previous) or (mode == "capitalize" and pos == 1) then
        mapped = data.title[code] or maps.upper[code]
      else
        mapped = lowercase(text, pos, code, maps)
      end
      if mode == "title" then previous = flags(code) & cased ~= 0 end
      if type(mapped) == "number" then return utf8.char(mapped) end
      -- nil keeps the original character
      return mapped
    end
    return (text:gsub("()" .. utf8.charpattern, convert))
  end
end

for _, name in ipairs({"upper", "lower", "casefold", "swapcase", "title", "capitalize"}) do
  methods[name] = recase(name)
end

return M
