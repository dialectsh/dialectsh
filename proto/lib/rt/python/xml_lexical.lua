-- SPDX-License-Identifier: MIT
-- The tokens of an XML document. Each function reads one token of S from I on and returns nil and a place when the
-- token is not well-formed there; the place is nil when the text ends inside the token.
-- With PLAIN a colon is a character of names like others. Without it a name is one name or prefix:name.
local M = {}

-- Characters of names outside ASCII: the ranges of XML 1.0, fifth edition, which hold all of the older editions.
local starts = {0xC0,0xD6, 0xD8,0xF6, 0xF8,0x2FF, 0x370,0x37D, 0x37F,0x1FFF, 0x200C,0x200D, 0x2070,0x218F,
  0x2C00,0x2FEF, 0x3001,0xD7FF, 0xF900,0xFDCF, 0xFDF0,0xFFFD, 0x10000,0xEFFFF}
local others = {0xB7,0xB7, 0x300,0x36F, 0x203F,0x2040}
local function within(ranges, code)
  for i = 1, #ranges, 2 do
    if code <= ranges[i + 1] then return code >= ranges[i] end
  end
  return false
end

-- The place in the name TEXT where it goes wrong, or nil.
local function wrong(text, plain)
  local first, colon = true, false
  for i, code in utf8.codes(text) do
    local start = code == 95 or code >= 65 and code <= 90 or code >= 97 and code <= 122
      or code == 58 and plain or code > 127 and within(starts, code)
    if first then
      if not start then return i end
      first = false
    elseif code == 58 and not plain then
      if colon then return i end
      colon, first = true, true
    elseif not start and code > 127 and not within(others, code) then return i end
  end
  return first and #text + 1 or nil
end

-- The place after the name at I.
function M.name(s, i, plain)
  local stop = s:match("^[%w_:%-%.\128-\255]+()", i)
  if not stop then return nil, i <= #s and i or nil end
  local text = s:sub(i, stop - 1)
  if text:find("^[%a_][%w_%-%.]*$") then return stop end
  local at = wrong(text, plain)
  if at then
    at = i + at - 1
    return nil, at <= #s and at or nil
  end
  return stop
end

-- The same for a name that is never split: of an entity, of an instruction.
local function whole(s, i, plain)
  local stop, at = M.name(s, i, plain)
  local colon = stop and not plain and s:sub(i, stop - 1):find(":", 1, true)
  if colon then return nil, i + colon - 1 end
  return stop, at
end

-- The first character that no document may hold: a control character, half a surrogate pair, U+FFFE, U+FFFF.
function M.forbidden(s)
  local at = math.huge
  for _, set in ipairs({"[%z\1-\8\11\12\14-\31]", "\239\191[\190\191]", "\237[\160-\191]"}) do
    at = math.min(at, s:find(set) or at)
  end
  return at
end

local function character(code)
  return code == 9 or code == 10 or code == 13 or code >= 32 and code < 0xD800
    or code > 0xDFFF and code < 0xFFFE or code > 0xFFFF and code < 0x110000
end

-- The reference at the "&" at I: the place after it, the name, or for a number the character, false when there is none.
function M.reference(s, i, plain)
  if s:sub(i + 1, i + 1) ~= "#" then
    local stop, at = whole(s, i + 1, plain)
    if not stop then return nil, at end
    if s:sub(stop, stop) ~= ";" then return nil, stop <= #s and stop or nil end
    return stop + 1, s:sub(i + 1, stop - 1)
  end
  local hex = s:sub(i + 2, i + 2) == "x"
  local first = i + (hex and 3 or 2)
  local stop = s:match(hex and "^%x+()" or "^%d+()", first)
  if not stop or s:sub(stop, stop) ~= ";" then
    stop = stop or first
    return nil, stop <= #s and stop or nil
  end
  local digits = s:sub(first, stop - 1):gsub("^0+", "")
  local code = #digits < 9 and tonumber(digits == "" and "0" or digits, hex and 16 or 10)
  return stop + 1, nil, code and character(code) and utf8.char(code) or false
end

-- The start tag at I: the place after it, its name, its attributes as {name, value as written, place, place of the
-- value}, and whether it is also the end tag.
function M.tag(s, i, plain)
  local pos, at = M.name(s, i + 1, plain)
  if not pos then return nil, at end
  local name, attributes = s:sub(i + 1, pos - 1), {}
  while true do
    local from = s:match("^%s*()", pos)
    local c = s:sub(from, from)
    if c == ">" then return from + 1, name, attributes, false end
    if c == "/" then
      if s:sub(from + 1, from + 1) == ">" then return from + 2, name, attributes, true end
      return nil, from < #s and from + 1 or nil
    end
    if c == "" then return nil end
    if from == pos then return nil, pos end
    pos, at = M.name(s, from, plain)
    if not pos then return nil, at end
    local key = s:sub(from, pos - 1)
    pos = s:match("^%s*()", pos)
    if s:sub(pos, pos) ~= "=" then return nil, pos <= #s and pos or nil end
    pos = s:match("^%s*()", pos + 1)
    c = s:sub(pos, pos)
    if c ~= "'" and c ~= '"' then return nil, pos <= #s and pos or nil end
    local first, last = pos + 1, s:find(c, pos + 1, true)
    local value = s:sub(first, (last or 0) - 1)
    local less, reference = value:find("<", 1, true), value:find("&", 1, true)
    while reference and (not less or reference < less) do
      local stop
      stop, at = M.reference(s, first + reference - 1, plain)
      if not stop then return nil, at end
      reference = value:find("&", stop - first + 1, true)
    end
    if less then return nil, first + less - 1 end
    if not last then return nil end
    attributes[#attributes + 1] = {key, value, from, first}
    pos = last + 1
  end
end

-- The end tag at I: the place after it, its name.
function M.end_tag(s, i, plain)
  local pos, at = M.name(s, i + 2, plain)
  if not pos then return nil, at end
  local stop = s:match("^%s*()", pos)
  if s:sub(stop, stop) ~= ">" then return nil, stop <= #s and stop or nil end
  return stop + 1, s:sub(i + 2, pos - 1)
end

-- The comment at I: the place after it, its text. "--" may stand only at its end.
function M.comment(s, i)
  local last = s:find("--", i + 4, true)
  if not last or last + 2 > #s then return nil end
  if s:sub(last + 2, last + 2) ~= ">" then return nil, last + 2 end
  return last + 3, s:sub(i + 4, last - 1)
end

-- The processing instruction at I: the place after it, its text, and whether it is an XML declaration.
function M.instruction(s, i, plain)
  local pos, at = whole(s, i + 2, plain)
  if not pos then return nil, at end
  local target = s:sub(i + 2, pos - 1)
  if pos > #s then return nil end
  if target:lower() == "xml" and target ~= "xml" then return nil, pos end
  local last = s:find("?>", pos, true)
  if s:sub(pos, pos) == "?" then
    if last ~= pos then return nil, pos < #s and pos + 1 or nil end
  elseif not s:find("^%s", pos) then return nil, pos end
  if not last then return nil end
  return last + 2, s:sub(i + 2, last - 1), target == "xml"
end

-- The place where the XML declaration at I is wrong, or nil. Its parts have a fixed order, and only the first is needed.
local parts = {
  {"version", function(v) return v:find("^1%.%d+$") end},
  {"encoding", function(v) return v:find("^%a") end},
  {"standalone", function(v) return v == "yes" or v == "no" end},
}
function M.declaration(s, i)
  local stop = s:find("?>", i, true)
  s = s:sub(1, stop - 1)
  local pos, nth = i + 5, 1
  while true do
    local from = s:match("^%s*()", pos)
    if from == stop then return nth == 1 and pos or nil end
    if from == pos then return pos end
    local key, equals = s:match("^([^%s=\128-\255]*)()", from)
    if key == "" then return from end
    equals = s:match("^%s*()", equals)
    if s:sub(equals, equals) ~= "=" then return equals end
    local quote = s:match("^%s*()", equals + 1)
    local c = s:sub(quote, quote)
    if c ~= "'" and c ~= '"' then return quote end
    local last = s:match("^[%w._-]*()", quote + 1)
    if s:sub(last, last) ~= c then return last end
    while nth < 3 and key ~= parts[nth][1] and nth > 1 do nth = nth + 1 end
    if nth > 3 or key ~= parts[nth][1] then return from end
    if not parts[nth][2](s:sub(quote + 1, last - 1)) then return quote + 1 end
    pos, nth = last + 1, nth + 1
  end
end

-- What is wrong with S at I, where a document may hold only comments, instructions, one document type and one element:
-- the place, and whether it is a token at all, in a wrong place.
function M.stray(s, i)
  local c = s:sub(i, i)
  local stop
  if c:find("[%w_:%-%.\128-\255]") then
    stop = s:match("^[%w_:%-%.\128-\255]+()", i)
    if s:find("^[*+?]", stop) or s:find("^[%s>),|%[%%]", stop) or stop > #s then return i, true end
    return stop, false
  elseif c == "'" or c == '"' then
    stop = s:find(c, i + 1, true)
    if not stop then return nil end
    stop = stop + 1
    if stop > #s or s:find("^[%s>%%%[]", stop) then return i, true end
    return stop, false
  elseif c == "<" then
    stop = s:match("^<!%a+()", i)
    if stop and stop > #s then return nil end
    if stop and not s:find("^%s", stop) then return stop, false end
    if stop or s:find("^<!%[", i) then return i, true end
    if s:find("^<[%a_:\128-\255]", i) then return i, true end
    stop = i + (s:sub(i + 1, i + 1) == "!" and 2 or 1)
    if stop > #s then return nil end
    return stop, false
  end
  return i, c:find("^[%[%](),|>%%]") ~= nil
end
return M
