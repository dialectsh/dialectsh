-- SPDX-License-Identifier: MIT
-- JSON text <-> values, for any value model: the caller gives constructors. Pure Lua (no I/O). MIT
-- decode(s, mk) -> value | raises {pos =, m =};  mk: list() -> l, push(l, v), map() -> m, put(m, k, v), null (a value), num(text) -> number | nil, why (optional)
-- encode(v, kind, max) -> text (max: the longest text, optional);  kind(v) -> "null" | "bool" | "number" | "string" | "list", n, get(i) | "map", keys, get(k) | "raw", text | nil
local M = {}
-- nesting deeper than this is a parse error with its position (as in xmltext, yamltext and tomltext), not a stack overflow
local MAXDEPTH = 512
M.MAXDEPTH = MAXDEPTH
local sub, byte, find, match, char, concat = string.sub, string.byte, string.find, string.match, string.char, table.concat
local function utf8c(c) return utf8.char(c) end
-- the JSON number at p (RFC 8259 6: -?(0|[1-9]digits)(.digits)?([eE][+-]?digits)?) -> its text, or nil and why; json { }
-- (lib/dsh/json.lua) reads its numbers with this too
function M.number(s, p)
  local q = match(s, "^%-?%d+()", p) if not q then return nil, "a JSON number expected" end
  local d0 = byte(s, p) == 45 and p + 1 or p
  if byte(s, d0) == 48 and q > d0 + 1 then return nil, "JSON numbers have no leading zero" end
  local c = byte(s, q)
  if c == 46 then local f = match(s, "^%.%d+()", q) if not f then return nil, "a JSON number needs a digit after '.'" end q = f c = byte(s, q) end
  if c == 101 or c == 69 then local e = match(s, "^[eE][+-]?%d+()", q) if not e then return nil, "a JSON number needs a digit in its exponent" end q = e end
  return sub(s, p, q - 1) end
-- the escapes of a string, by the byte after '\'
local ESCB = {[98] = "\b", [102] = "\f", [110] = "\n", [114] = "\r", [116] = "\t", [34] = '"', [92] = "\\", [47] = "/"}
-- the parser dispatches on bytes and takes a string without escapes in one piece: about a quarter faster than by
-- one-character strings
-- mk.maxdepth, mk.deepmsg (optional): a lower bound on nesting, and its message
function M.decode(s, mk)
  local p, depth, maxd = 1, 0, mk.maxdepth or MAXDEPTH
  local function fail(m) error({pos = p, m = m}, 0) end
  -- JSON text is UTF-8 (RFC 8259 8.1), as toJson writes it: a stray byte is refused where it stands; ASCII needs no check
  if find(s, "[\128-\255]") then local ok, at = utf8.len(s)
    if not ok then
      p = at fail(string.format("byte 0x%02X is not UTF-8, and JSON text must be; convert it first: run { iconv -f latin1 -t utf-8 }.input(…)", byte(s, at)))
    end
  end
  local function ws() local b = byte(s, p) if b == 32 or b == 10 or b == 13 or b == 9 then p = match(s, "^[ \t\r\n]*()", p) end end
  local value
  local function str()                            -- p at '"'
    local q = p + 1
    local z = find(s, '["\\%z\1-\31]', q)
    if z and byte(s, z) == 34 then p = z + 1 return sub(s, q, z - 1) end
    local o = {}
    while true do
      local a, e = find(s, '^[^"\\%z\1-\31]+', q) if a then o[#o + 1] = sub(s, a, e) q = e + 1 end
      local c = byte(s, q)
      if c == 34 then p = q + 1 return concat(o)
      elseif c == 92 then local x = byte(s, q + 1) local m = ESCB[x]
        if m then o[#o + 1] = m q = q + 2
        elseif x == 117 then local h = match(s, "^%x%x%x%x", q + 2) if not h then p = q fail("bad \\u escape") end
          local c1 = tonumber(h, 16) q = q + 6
          if c1 >= 0xD800 and c1 < 0xDC00 then local h2 = match(s, "^\\u(%x%x%x%x)", q)
            if h2 then
              local c2 = tonumber(h2, 16)
              if c2 >= 0xDC00 and c2 < 0xE000 then
                c1 = 0x10000 + (c1 - 0xD800) * 0x400 + (c2 - 0xDC00) q = q + 6
              end
            end
          end
          -- half of a surrogate pair is no character, and its UTF-8 form no text toJson writes (as selq and tomltext)
          if c1 >= 0xD800 and c1 < 0xE000 then p = q - 6 fail("\\u" .. h .. " is half of a UTF-16 surrogate pair, not a character") end
          o[#o + 1] = utf8c(c1)
        else p = q fail("bad escape") end
      elseif c == nil then fail("unfinished string")
      else p = q fail("control character in a string") end
    end end
  local value0
  local function deeper()
    depth = depth + 1 if depth > maxd then fail(mk.deepmsg or ("nesting deeper than " .. MAXDEPTH)) end end
  local num, push, put, null = mk.num, mk.push, mk.put, mk.null
  function value0()
    ws() local c = byte(s, p)
    if c == 123 then deeper() local m = mk.map() p = p + 1 ws()
      if byte(s, p) == 125 then p = p + 1 depth = depth - 1 return m end
      while true do ws() if byte(s, p) ~= 34 then fail("a key (a string) expected") end
        local k = str() ws() if byte(s, p) ~= 58 then fail("':' expected") end p = p + 1
        put(m, k, value()) ws() local d = byte(s, p) p = p + 1
        if d == 125 then depth = depth - 1 return m elseif d ~= 44 then p = p - 1 fail("',' or '}' expected") end end
    elseif c == 91 then deeper() local l = mk.list() p = p + 1 ws()
      if byte(s, p) == 93 then p = p + 1 depth = depth - 1 return l end
      while true do push(l, value()) ws() local d = byte(s, p) p = p + 1
        if d == 93 then depth = depth - 1 return l elseif d ~= 44 then p = p - 1 fail("',' or ']' expected") end end
    elseif c == 34 then return str()
    elseif c == 116 and sub(s, p, p + 3) == "true" then p = p + 4 return true
    elseif c == 102 and sub(s, p, p + 4) == "false" then p = p + 5 return false
    elseif c == 110 and sub(s, p, p + 3) == "null" then p = p + 4 return null
    else
      if c ~= 45 and not (c and c >= 48 and c <= 57) then fail(c == nil and "unexpected end" or "unexpected '" .. sub(s, p, p) .. "'") end
      local n, why = M.number(s, p) if not n then fail(why) end
      local v, why if num then v, why = num(n) if not v then fail(why or "bad number") end else v = (find(n, "[.eE]") and tonumber(n)) or tonumber(n) end
      if not v then fail("bad number") end p = p + #n return v end
  end
  -- span mode (jsonSet, lib/pure/ddoc.lua): mk.span(v, first, last, c) wraps each scalar with its bytes
  if mk.span then
    function value()
      ws() local a, c = p, sub(s, p, p)
      local v = value0()
      if c == "{" or c == "[" then return v end
      return mk.span(v, a, p - 1, c) end
  else value = value0 end
  local v = value() ws() if p <= #s then fail("text after the value") end
  return v end

local ESC = {['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t"}
for b = 0, 31 do local c = char(b) ESC[c] = ESC[c] or string.format("\\u%04x", b) end
local function qs(s)
  -- JSON text is UTF-8: a Latin-1 byte would make a file no reader takes; ASCII text needs no check
  local ok, at = true, nil if find(s, "[\128-\255]") then ok, at = utf8.len(s) end
  if not ok then local head = s:sub(1, at - 1) if #head > 30 then head = "…" .. head:sub(-30):gsub("^[\128-\191]+", "") end
    error({m = string.format("the text \"%s\\x%02X…\" is not UTF-8 (byte %d), and JSON text must be; convert it first: run { iconv -f latin1 -t utf-8 }.input(…)", head, byte(s, at), at)}, 0)
  end
  -- JSON escapes the bytes below 0x20, the quote and the backslash; DEL (0x7f) stays itself, as Python and Kotlin write it
  if not find(s, '[%z\1-\31"\\]') then return '"' .. s .. '"' end
  return '"' .. s:gsub('[%z\1-\31"\\]', ESC) .. '"' end
M.quote = qs
-- the nesting the writers take is the reader's (MAXDEPTH): a list at depth d is level d + 1
local TOODEEP = "nesting deeper than " .. MAXDEPTH .. " (a cycle?)"
-- c: the bytes written so far and the most allowed ({n =, max =}), or nil for no limit. The count grows with the text,
-- so a value whose text is too long (YAML aliases, one list many times) is refused before the text is built
local function grow(c, k) local n = c.n + k c.n = n if n > c.max then error({m = "the result would be longer than " .. c.max .. " bytes"}, 0) end end
local enc
function enc(v, kind, depth, c)
  local k, a, b = kind(v)
  if (k == "list" or k == "map") and depth >= MAXDEPTH then error({m = TOODEEP}, 0) end
  if k == "null" then if c then grow(c, 4) end return "null"
  elseif k == "bool" then if c then grow(c, v and 4 or 5) end return v and "true" or "false"
  -- number text the caller made
  elseif k == "raw" then if c then grow(c, #a) end return a
elseif k == "number" then
  if v ~= v or v == math.huge or v == -math.huge then
    error({m = "JSON has no " .. (v ~= v and "NaN" or v > 0 and "Infinity" or "-Infinity")}, 0)
  end
    local s
    if math.type(v) == "integer" then s = tostring(v)
    else
      -- round trip (dsh gives "raw": its own shortest text)
      for p = 15, 17 do s = string.format("%." .. p .. "g", v) if tonumber(s) == v then break end end
      -- a float stays a float when read back
      if not s:find("[%.eE]") then s = s .. ".0" end end
    if c then grow(c, #s) end return s
  -- the length is checked before the quoted copy is made, then its escapes are added
  elseif k == "string" then if c then grow(c, #v + 2) end local q = qs(v) if c then grow(c, #q - #v - 2) end return q
  elseif k == "list" then if c then grow(c, a == 0 and 2 or a + 1) end
    local o = {} for i = 1, a do o[i] = enc(b(i), kind, depth + 1, c) end return "[" .. concat(o, ",") .. "]"
  elseif k == "map" then if c then grow(c, #a == 0 and 2 or #a + 1) end
    local o = {} for i, key in ipairs(a) do local q = qs(tostring(key)) if c then grow(c, #q + 1) end o[i] = q .. ":" .. enc(b(key), kind, depth + 1, c) end
    return "{" .. concat(o, ",") .. "}" end
  error({m = "cannot be JSON"}, 0) end
-- encode(v, kind, max): max (optional) is the longest text; a longer one raises {m = "the result would be longer than max bytes"}
function M.encode(v, kind, max) return enc(v, kind, 0, max and {n = 0, max = max}) end
-- encode with an indent of n spaces: the layout of Python's json.dumps(v, indent=n, ensure_ascii=False) (an element
-- or a key per line, ", " never, ": " after a key, [] and {} when empty, no newline at the end)
local enci
function enci(v, kind, n, depth, pre, c)
  local k, a, b = kind(v)
  if (k == "list" or k == "map") and depth >= MAXDEPTH then error({m = TOODEEP}, 0) end
  local inner = "\n" .. pre .. (" "):rep(n)
  if k == "list" then if a == 0 then if c then grow(c, 2) end return "[]" end
    -- the brackets, the line before each element and the commas between them
    if c then grow(c, 3 + #pre + a * #inner + a - 1) end
    local o = {} for i = 1, a do o[i] = enci(b(i), kind, n, depth + 1, pre .. (" "):rep(n), c) end
    return "[" .. inner .. concat(o, "," .. inner) .. "\n" .. pre .. "]"
  elseif k == "map" then if #a == 0 then if c then grow(c, 2) end return "{}" end
    if c then grow(c, 3 + #pre + #a * #inner + #a - 1) end
    local o = {}
    for i, key in ipairs(a) do
      local q = qs(tostring(key))
      if c then
        grow(c, #q + 2)
      end o[i] = q .. ": " .. enci(b(key), kind, n, depth + 1, pre .. (" "):rep(n), c)
    end
    return "{" .. inner .. concat(o, "," .. inner) .. "\n" .. pre .. "}" end
  return enc(v, kind, depth, c) end
-- encodei(v, kind, n, max): max as for encode
function M.encodei(v, kind, n, max) return enci(v, kind, n, 0, "", max and {n = 0, max = max}) end
return setmetatable(M, {__call = function() return M end})
