-- SPDX-License-Identifier: MIT
-- rt/python/html_references.lua: HTML's character references for Python's html, html.entities and html.parser: the
-- table of names, made when a text first needs it, and the text with its references resolved.
local M = {}

-- names[NAME] the characters of &NAME; short[NAME] whether &NAME counts without the semicolon
local loaded
function M.load()
  if loaded then return loaded end
  local names, short = {}, {}
  for name, kind, codes in R.need("python/html_names"):gmatch("(%w+)([!_])([%x,]+)") do
    local points = {}
    for code in codes:gmatch("%x+") do points[#points + 1] = tonumber(code, 16) end
    names[name], short[name] = utf8.char(table.unpack(points)), kind == "!" or nil
  end
  loaded = {names = names, short = short}
  return loaded
end
-- the longest name that counts without its semicolon
local LONGEST = 6

-- What the numbers 128 to 159 stand for: Windows' characters where it has one
local CONTROLS = "€\u{81}‚ƒ„…†‡ˆ‰Š‹Œ\u{8d}Ž\u{8f}\u{90}‘’“”•–—˜™š›œ\u{9d}žŸ"
local function numbered(n)
  if n >= 0xfdd0 and n <= 0xfdef then return "" end
  if n == 0 or n > 0x10ffff or n >= 0xd800 and n <= 0xdfff then return "\u{fffd}" end
  if n >= 128 and n <= 159 then return utf8.char(utf8.codepoint(CONTROLS, utf8.offset(CONTROLS, n - 127))) end
  if n < 9 or n == 11 or n >= 14 and n <= 31 or n == 127 or n % 65536 >= 65534 then return "" end
  return utf8.char(n)
end
local function number(key, semi)
  local digits, base = key:match("^#(%d+)"), 10
  local from = 2
  if not digits then
    digits, base, from = key:match("^#[xX](%x+)"), 16, 3
    if not digits then return end
  end
  local tail = key:sub(from + #digits)
  local n = digits:gsub("^0+", "")
  local text = #n > 10 and "\u{fffd}" or numbered(tonumber(n == "" and "0" or n, base))
  return text .. tail .. (tail == "" and "" or semi)
end

-- attribute: the text is an attribute's value, where a name without its semicolon stays as it is when more letters,
-- digits or a = come after it (a query's &copy=1)
function M.resolve(s, attribute)
  if not s:find("&", 1, true) then return s end
  return (s:gsub("&(#?%w+)(;?)()", function(key, semi, after)
    if key:sub(1, 1) == "#" then return number(key, semi) end
    local table = M.load()
    if semi ~= "" and table.names[key] then return table.names[key] end
    for n = math.min(LONGEST, #key), 2, -1 do
      local name = key:sub(1, n)
      if table.short[name] then
        if attribute and (n < #key or s:sub(after, after) == "=") then return end
        return table.names[name] .. key:sub(n + 1) .. semi
      end
    end
  end))
end
return M
