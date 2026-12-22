-- SPDX-License-Identifier: MIT
-- pure/dstr.lua: the members of strings of dialectsh script (spec/10 "Member access", spec/16 §6.1): trim and blank,
-- case, toAscii, split and replace (text or a regex), lines, substringBefore/After, codecs, documents, checksums,
-- toInt and toDouble, repeat, padStart and padEnd. A part of lib/rt/dshcore.lua, which loads it at once, where this code
-- was (part("dstr", I)); I holds the locals of dshcore.lua it uses. format stays in dshcore.lua.
-- Returns nothing: the rest of dshcore.lua uses none of its locals.
return function(M, I)
local type, select, tostring, getmetatable, setmetatable, rawequal, rawget, concat, mtype, fmt = type, select, tostring, getmetatable, setmetatable, rawequal, rawget, table.concat, math.type, string.format
local host, D, NT, LM, SM, MAXSTR, MININT = I.host, I.D, I.NT, I.LM, I.SM, I.MAXSTR, I.MININT
local fail, fn, count, isint, isnum, kind, numstr, str, room, newlist = I.fail, I.fn, I.count, I.isint, I.isnum, I.kind, I.numstr, I.str, I.room, I.newlist
local sbyte, clen, cend, cstart, cfind, cindex, csub = I.sbyte, I.clen, I.cend, I.cstart, I.cfind, I.cindex, I.csub
local function plain(s, what)
  if type(s) ~= "string" then fail(what .. " needs a string, not " .. kind(s)) end
  return s
end
-- whitespace as Kotlin's isWhitespace: ASCII blanks, \28-\31, and the Unicode space and line separators (NBSP too)
local wsspan
do
  local function wslen(s, i)
    -- bytes of a whitespace character at byte i, or nil
    local b = s:byte(i)
    if not b then return nil end
    if b == 32 or (b >= 9 and b <= 13) or (b >= 28 and b <= 31) then return 1 end
    if b == 0xC2 then return s:byte(i + 1) == 0xA0 and 2 or nil end
    if b == 0xE2 and s:byte(i + 1) == 0x80 then
      local t = s:byte(i + 2)
      if t and (t <= 0x8A or t == 0xA8 or t == 0xA9 or t == 0xAF) and t >= 0x80 then return 3 end
      return nil
    end
    local c = s:sub(i, i + 2)
    if c == "\225\154\128" or c == "\226\129\159" or c == "\227\128\128" then return 3 end
    return nil
  end
  function wsspan(s)
    -- byte range of s without whitespace at its ends: a, z (a nil: all blank)
    if not s:find("[\28-\31\128-\255]") then
      local a = s:find("%S")
      if not a then return nil, 0 end
      return a, s:find("%S%s*$")
    end
    local i, n, a, z = 1, #s, nil, 0
    while i <= n do
      local k = wslen(s, i)
      if k then
        i = i + k
      else
        a = a or i
        i = i + 1
        while i <= n and (s:byte(i) & 0xC0) == 0x80 do
          i = i + 1
        end
        z = i - 1
      end
    end
    return a, z
  end
end
local function blank(s) return (wsspan(s)) == nil end
-- trim("-", "_") as Kotlin's trim(vararg chars): the given characters, each a one-character string (there is no Char),
-- come off both ends (trimStart, trimEnd: one end); without arguments whitespace does
local function charset(what, ...)
  local set = {}
  for i = 1, select("#", ...) do
    local c = select(i, ...)
    if type(c) ~= "string" or clen(c) ~= 1 then
      fail(what .. " takes characters, each a one-character string (" .. what .. "(\"-\", \"_\")), not "
        .. (type(c) == "string" and "the text \"" .. c .. "\"; for a prefix or suffix write removePrefix(s), removeSuffix(s)"
          or kind(c)))
    end
    set[c] = true
  end
  return set
end
local function trimset(s, set, front, back)
  local a, z = 1, #s
  while front and a <= z do
    local e = cend(s, a)
    if not set[s:sub(a, e)] then break end
    a = e + 1
  end
  while back and z >= a do
    local b = z  -- the start of the character that ends at z (a stray byte is one character)
    while b > a and b > z - 3 and (s:byte(b) & 0xC0) == 0x80 do
      b = b - 1
    end
    if cend(s, b) ~= z then b = z end
    if not set[s:sub(b, z)] then break end
    z = b - 1
  end
  return s:sub(a, z)
end
function SM.trim(s, ...)
  if select("#", ...) > 0 then return trimset(s, charset("trim", ...), true, true) end
  local a, z = wsspan(s)
  if not a then return "" end
  return s:sub(a, z)
end
function SM.compareTo(s, t)
  plain(t, "compareTo")
  return s < t and -1 or s > t and 1 or 0
end
-- by bytes, as < does
function SM.trimStart(s, ...)
  if select("#", ...) > 0 then return trimset(s, charset("trimStart", ...), true, false) end
  local a = wsspan(s)
  if not a then return "" end
  return s:sub(a)
end
function SM.trimEnd(s, ...)
  if select("#", ...) > 0 then return trimset(s, charset("trimEnd", ...), false, true) end
  local _, z = wsspan(s)
  return s:sub(1, z)
end
function SM.removePrefix(s, p)
  plain(p, "removePrefix")
  if s:sub(1, #p) == p then return s:sub(#p + 1) end
  return s
end
function SM.removeSuffix(s, p)
  plain(p, "removeSuffix")
  if #p > 0 and s:sub(-#p) == p then return s:sub(1, -#p - 1) end
  return s
end
function SM.removeSurrounding(s, a, b)
  plain(a, "removeSurrounding")
  b = b == nil and a or b
  plain(b, "removeSurrounding")
  if #s >= #a + #b and s:sub(1, #a) == a and s:sub(#s - #b + 1) == b then return s:sub(#a + 1, #s - #b) end
  return s
end
-- Kotlin's prependIndent: the indent before every line (lines split at LF, CRLF and CR, joined with LF); a blank
-- line shorter than the indent becomes the indent, a longer one stays
function SM.prependIndent(s, ind)
  if getmetatable(ind) == M.NBOX then ind = ind.indent end  -- prependIndent(indent = "> "), Kotlin's parameter name
  if ind == nil then ind = "    " end
  plain(ind, "prependIndent")
  local o, n, size, indlen = {}, 0, 0, clen(ind)
  for l in (s:gsub("\r\n?", "\n") .. "\n"):gmatch("([^\n]*)\n") do
    n = n + 1
    if not blank(l) then
      o[n] = ind .. l
    elseif clen(l) < indlen then
      o[n] = ind
    else
      o[n] = l
    end
    size = size + #o[n] + 1
    room(size, "prependIndent")
  end
  return concat(o, "\n")
end
function SM.take(s, n)
  count(n, "take")
  return csub(s, 0, math.min(n, clen(s)))
end
function SM.drop(s, n)
  count(n, "drop")
  local k = clen(s)
  return csub(s, math.min(n, k), k)
end
function SM.takeLast(s, n)
  count(n, "takeLast")
  local k = clen(s)
  return csub(s, math.max(k - n, 0), k)
end
function SM.dropLast(s, n)
  count(n, "dropLast")
  return csub(s, 0, math.max(clen(s) - n, 0))
end
function SM.isEmpty(s) return #s == 0 end
function SM.isNotEmpty(s) return #s > 0 end
function SM.isBlank(s) return blank(s) end
function SM.isNullOrEmpty(s) return #s == 0 end
function SM.isNullOrBlank(s) return blank(s) end
function SM.ifEmpty(s, f)
  fn(f, "ifEmpty")
  if #s == 0 then return f() end
  return s
end
function SM.ifBlank(s, f)
  fn(f, "ifBlank")
  if blank(s) then return f() end
  return s
end
function SM.toList(s)
  local o, n = newlist(), clen(s)
  for i = 0, n - 1 do
    o.n = o.n + 1
    o[o.n] = csub(s, i, i + 1)
  end
  return o
end
-- its characters, as strings
function SM.first(s, f)
  if f ~= nil then return LM.first(SM.toList(s), f) end
  if #s == 0 then fail("first of an empty string") end
  return csub(s, 0, 1)
end
function SM.last(s, f)
  if f ~= nil then return LM.last(SM.toList(s), f) end
  local n = clen(s)
  if n == 0 then fail("last of an empty string") end
  return csub(s, n - 1, n)
end
-- uppercase()/lowercase(): Unicode full case mapping, as Kotlin (Java's Locale.ROOT): "ß".uppercase() is "SS", a final
-- capital sigma becomes "ς". The table (lib/pure/ucase.lua) loads on the first text with a byte past ASCII; a stray
-- byte stays.
local recase
do
  local UCT
  local function inr(r, c)
    local lo, hi = 1, #r // 2
    while lo <= hi do
      local m = (lo + hi) // 2
      if c < r[2 * m - 1] then
        hi = m - 1
      elseif c > r[2 * m] then
        lo = m + 1
      else
        return true
      end
    end
    return false
  end
  function recase(s, up)
    if not s:find("[\128-\255]") then
      if up then return s:upper() end
      return s:lower()
    end
    UCT = UCT or host.ucase()
    local map, cs, i, n = up and UCT.upper or UCT.lower, {}, 1, #s
    while i <= n do
      -- code points, or a stray byte as its text
      local b, k = s:byte(i), 1
      if b >= 0xF0 then
        k = 4
      elseif b >= 0xE0 then
        k = 3
      elseif b >= 0xC0 then
        k = 2
      end
      local ch = s:sub(i, i + k - 1)
      if b >= 0x80 and (k == 1 or utf8.len(ch) ~= 1) then
        k, ch = 1, s:sub(i, i)
        cs[#cs + 1] = ch
      else
        cs[#cs + 1] = utf8.codepoint(ch)
      end
      i = i + k
    end
    local function cased(j, d)
      -- a cased letter next to j in direction d, past case-ignorable ones
      j = j + d
      while cs[j] ~= nil do
        local c = cs[j]
        if type(c) ~= "number" then return false end
        if inr(UCT.ignorable, c) then
          j = j + d
        elseif inr(UCT.cased, c) then
          return true
        else
          return false
        end
      end
      return false
    end
    local o = {}
    for j, c in ipairs(cs) do
      if type(c) == "string" then
        o[j] = c
      elseif c == 0x3A3 and not up and cased(j, -1) and not cased(j, 1) then
        o[j] = "\u{3C2}"
      else
        local m = map[c]
        if m == nil then
          o[j] = utf8.char(c)
        elseif type(m) == "number" then
          o[j] = utf8.char(m)
        else
          o[j] = m
        end
      end
    end
    return concat(o)
  end
end
function SM.uppercase(s) return recase(s, true) end
function SM.lowercase(s) return recase(s, false) end
-- toAscii(repl): the text in ASCII by the one table of iconv //TRANSLIT (core/translit.c, the same in every locale):
-- accents dropped as Python's NFKD rule ("café" is "cafe"), "ß" "ss", "€" "EUR", Greek and Cyrillic romanized; a
-- character with no ASCII form (CJK, emoji) or a stray byte becomes repl, "?" unless given ("" drops them)
function SM.toAscii(s, r)
  r = r == nil and "?" or plain(r, "toAscii")
  if not s:find("[\128-\255]") then return s end
  local o = M.hosttoascii(s, r, MAXSTR)
  if o == nil then room(MAXSTR + 1, "toAscii") end
  return o
end
function SM.startsWith(s, p)
  plain(p, "startsWith")
  return s:sub(1, #p) == p
end
function SM.endsWith(s, p)
  plain(p, "endsWith")
  return p == "" or s:sub(-#p) == p
end
function SM.contains(s, p)
  if kind(p) == "a regex" then return D.m(p, "containsMatchIn", s) end
  plain(p, "contains")
  return cfind(s, p) >= 0
end
function SM.indexOf(s, p)
  plain(p, "indexOf")
  return cfind(s, p)
end
function SM.lastIndexOf(s, p)
  plain(p, "lastIndexOf")
  if p == "" then return clen(s) end
  local at = -1
  local init = 1
  while true do
    local a = s:find(p, init, true)
    if not a then break end
    if cstart(s, a) and cstart(s, a + #p) then at = cindex(s, a) end
    init = a + 1
  end
  return at
end
function SM.bytes(s)
  local o = newlist(#s)
  for i = 1, #s do o[i] = sbyte(s, i) end
  return o
end
function SM.reversed(s)
  if not s:find("[\128-\255]") then return s:reverse() end
  local r, p, z = {}, 1, #s
  while p <= z do
    local e = cend(s, p)
    if e == p and sbyte(s, p) >= 0x80 then
      fail("reversed() needs valid UTF-8: byte " .. (p - 1) .. " is not part of a character")
    end
    -- reordered, a stray byte would join its neighbours
    r[#r + 1] = s:sub(p, e)
    p = e + 1
  end
  local o, n = {}, #r
  for i = 1, n do o[i] = r[n + 1 - i] end
  return concat(o)
end
function SM.matches(s, r)
  if kind(r) ~= "a regex" then
    fail("matches needs a regex: s.matches(re { … }), or s.matches(p.toRegex()) for a pattern held in a value")
  end
  return D.m(r, "matches", s)
end
-- split("\\.") or replace("\\s+", …) of Java's habit: text with a regex escape that the string does not hold is refused
-- (Kotlin would quietly find nothing); the string holding it literally means the text was meant
-- refused only where the two readings differ here: the text is not in the string, the regex (a small one: escapes, '.',
-- '+ * ?') matches in it; anything else in the text, or no backslash, and it stays text
local ESC = {s = "%s", d = "%d", w = "[%w_]", S = "%S", D = "%D", W = "[^%w_]", t = "\t", n = "\n", r = "\r"}
local function aslua(t)
  local o, i = {}, 1
  while i <= #t do
    local c = t:sub(i, i)
    if c == "\\" then
      local x = t:sub(i + 1, i + 1)
      if x == "" then return nil end
      if ESC[x] then
        o[#o + 1] = ESC[x]
      elseif x:find("%p") then
        o[#o + 1] = "%" .. x
      else
        return nil
      end
      i = i + 2
    else
      if c:find("[%(%)%[%]{}|^$]") then
        return nil
      elseif c == "." or c == "+" or c == "*" or c == "?" then
        o[#o + 1] = c
      elseif c:find("%p") then
        o[#o + 1] = "%" .. c
      else
        o[#o + 1] = c
      end
      i = i + 1
    end
  end
  return concat(o)
end
-- split only (Java's split takes a regex; its replace takes text, as Kotlin's does)
local function regexlike(s, t, limit)
  if not t:find("\\", 1, true) or s:find(t, 1, true) then return end
  local lp = aslua(t)
  if not lp or not s:find(lp) then return end
  -- re { } trims blanks at its ends
  local shown = t:gsub("^ ", "\\x20"):gsub(" $", "\\x20")
  local lim = limit ~= nil and limit ~= 1 and ", " .. str(limit) or ""
  fail("split takes text, not a regex: this string holds no \"" .. t:gsub("\\", "\\\\") .. "\", though the regex " .. t
    .. " matches in it; for the regex write split(re { " .. shown .. " }" .. lim
    .. "); for the text with its backslashes, split(re { " .. t:gsub("[\\.+*?()%[%]{}|^$]", "\\%0") .. " }" .. lim
    .. ")")
end
function SM.replace(s, a, b)
  if kind(a) == "a regex" then return D.m(a, "replace", s, b) end
  plain(a, "replace")
  plain(b, "replace")
  -- an empty text matches before each character and at the end, as Kotlin's
  if a == "" then
    local c = SM.toList(s)
    room(#s + #b * (c.n + 1), "replace")
    local o = {b}
    for i = 1, c.n do
      o[#o + 1] = c[i]
      o[#o + 1] = b
    end
    return concat(o)
  end
  local o, p, size = {}, 1, #s
  while true do
    local x, y = s:find(a, p, true)
    if not x then
      o[#o + 1] = s:sub(p)
      break
    end
    size = size + #b - #a
    room(size, "replace")
    o[#o + 1] = s:sub(p, x - 1)
    o[#o + 1] = b
    p = y + 1
  end
  return concat(o)
end
-- the first occurrence only (Kotlin's replaceFirst); text or a regex, as replace
function SM.replaceFirst(s, a, b)
  if kind(a) == "a regex" then return D.m(a, "replaceFirst", s, b) end
  plain(a, "replaceFirst")
  plain(b, "replaceFirst")
  if a == "" then
    room(#s + #b, "replaceFirst")
    return b .. s
  end
  local x, y = s:find(a, 1, true)
  if not x then return s end
  room(#s + #b - #a, "replaceFirst")
  return s:sub(1, x - 1) .. b .. s:sub(y + 1)
end
-- split(sep, limit): at most limit pieces, the last one the rest of the text (Kotlin's limit; 0 or none: no limit)
local function limitof(n)
  if n == nil then return 0 end
  if not isint(n) or n < 0 then fail("split: the limit is a count of pieces (0 for none), not " .. str(n)) end
  return n
end
M.limitof = limitof
function SM.split(s, sep, limit)
  if getmetatable(limit) == M.NBOX then limit = limit.limit end  -- split(sep, limit = 2), Kotlin's spelling
  if sep == nil then fail("split needs a separator; for runs of whitespace: s.trim().split(re { \\s+ })") end
  if kind(sep) == "a regex" then return D.m(sep, "split", s, limit) end
  plain(sep, "split")
  regexlike(s, sep, limit)
  limit = limitof(limit)
  -- an empty separator splits between characters, with an empty piece at each end, as Kotlin's ("ab" -> "", a, b, "")
  if sep == "" then
    local o, p = newlist(), 1
    o.n = 1
    if limit == 1 then o[1] = s return o end
    o[1] = ""
    -- Stop at the last piece and take the suffix once, even for a long line.
    while p <= #s and (limit == 0 or o.n < limit - 1) do
      local e = cend(s, p)
      o.n = o.n + 1
      o[o.n] = s:sub(p, e)
      p = e + 1
    end
    o.n = o.n + 1
    o[o.n] = s:sub(p)
    return o
  end
  local o, p = newlist(), 1
  while true do
    local x, y = s:find(sep, p, true)
    if limit > 0 and o.n == limit - 1 then x = nil end
    o.n = o.n + 1
    if not x then
      o[o.n] = s:sub(p)
      return o
    end
    o[o.n] = s:sub(p, x - 1)
    p = y + 1
  end
end
-- Kotlin's lines(): CRLF, LF and CR end lines
function SM.lines(s)
  if s == "" then return newlist() end
  local o = newlist()
  s = s:gsub("\r\n?", "\n")
  for l in (s .. "\n"):gmatch("([^\n]*)\n") do
    o.n = o.n + 1
    o[o.n] = l
  end
  if o.n > 0 and o[o.n] == "" and s:sub(-1) == "\n" then
    o[o.n] = nil
    o.n = o.n - 1
  end
  return o
end
function SM.substring(s, a, b)
  local n = clen(s)
  b = b == nil and n or b
  if not isint(a) or not isint(b) then
    fail("substring takes integer positions (start, end), not " .. kind(isint(a) and b or a))
  end
  if a < 0 or b > n or a > b then
    fail("substring(" .. str(a) .. ", " .. str(b) .. ") is out of range (length " .. n .. ")")
  end
  return csub(s, a, b)
end
-- the text before or after the first (or last) sep; without sep, the whole string, as in Kotlin
function SM.substringBefore(s, sep)
  plain(sep, "substringBefore")
  local x = s:find(sep, 1, true)
  return x and s:sub(1, x - 1) or s
end
function SM.substringAfter(s, sep)
  plain(sep, "substringAfter")
  local _, y = s:find(sep, 1, true)
  return y and s:sub(y + 1) or s
end
local function lastfind(s, sep)
  local x, y, p = nil, nil, 1
  while true do
    local a, b = s:find(sep, p, true)
    if not a then return x, y end
    x, y, p = a, b, a + 1
  end
end
function SM.substringBeforeLast(s, sep)
  plain(sep, "substringBeforeLast")
  local x = lastfind(s, sep)
  return x and s:sub(1, x - 1) or s
end
function SM.toBytes(s) return M.ext("dbytes").new(s) end
function SM.zstd(s, ...) return M.ext("dfile").pack(s, "zstd", ...) end
function SM.gzip(s, ...) return M.ext("dfile").pack(s, "gzip", ...) end
function SM.fromHex(s) return M.ext("dbytes").fromHex(s) end
-- codecs (spec/16 §6.1, lib/pure/codec.lua): a string's bytes as text; from text, Bytes
function SM.fromBase64(s) return M.ext("dbytes").from64(s) end
function SM.fromBase64Url(s) return M.ext("dbytes").from64(s, true) end
function SM.toBase64(s) return M.ext("codec").enc64(s) end
function SM.toBase64Url(s) return M.ext("codec").enc64(s, true) end
function SM.toHex(s) return M.ext("codec").tohex(s) end
function SM.crc32(s) return M.ext("codec").crc32(s) end
-- structured documents (spec/16 §7, lib/pure/ddoc.lua) and sel queries (lib/pure/dsel.lua)
function SM.parseYaml(s, o) return M.ext("ddoc").parseYaml(s, o) end
function SM.parseYamlAll(s, o) return M.ext("ddoc").parseYamlAll(s, o) end
function SM.parseToml(s) return M.ext("ddoc").parseToml(s) end
function SM.parseIni(s) return M.ext("ddoc").parseIni(s) end
function SM.parseXml(s) return M.ext("ddoc").parseXml(s) end
-- a span edit takes the query and the new value, always both: a forgotten value is not null (write null for null)
function M.spanargs(n, k)
  if k ~= 2 then
    fail(n .. " takes two arguments, the query and the new value, not " .. k
      .. (k == 1 and "; for null write " .. n .. "(q, null)" or ""))
  end
end
function SM.yamlSet(s, ...)
  local k = select("#", ...)
  local q, v, o = ...
  if k == 3 and getmetatable(o) == M.NBOX then return M.ext("ddoc").yamlSet(s, q, v, o) end
  M.spanargs("yamlSet", k)
  return M.ext("ddoc").yamlSet(s, ...)
end
function SM.tomlSet(s, ...)
  M.spanargs("tomlSet", select("#", ...))
  return M.ext("ddoc").tomlSet(s, ...)
end
function SM.jsonSet(s, ...)
  M.spanargs("jsonSet", select("#", ...))
  return M.ext("ddoc").jsonSet(s, ...)
end
function SM.toQuery(s)
  if s:find("${", 1, true) then
    M.pfail(
      "sel",
      "toQuery: '${' in query text; a hole is bound only in a sel { … } block, and text made at run time is not pasted into a query"
    )
  end
  return M.ext("dsel").new(s)
end
function D.sel(text, ...)
  local h = {...}
  for i = 1, select("#", ...) do
    local _, v = M.unbox(h[i])
    h[i] = v
  end
  return M.ext("dsel").new(text, h)
end
function D.XmlNode(...) return M.ext("ddoc").XmlNode(...) end
function D.DateTime(...) return M.ext("ddoc").DateTime(...) end
-- s.md5(), s.sha1(), s.sha256(), s.sha512(): lower-case hex of the text's bytes (spec/16 §6.1; checksums, not
-- passwords)
function SM.md5(s) return M.ext("dnet").hexof("md5", s, "md5") end
function SM.sha1(s) return M.ext("dnet").hexof("sha1", s, "sha1") end
function SM.sha256(s) return M.ext("dnet").hexof("sha256", s, "sha256") end
function SM.sha512(s) return M.ext("dnet").hexof("sha512", s, "sha512") end
function SM.substringAfterLast(s, sep)
  plain(sep, "substringAfterLast")
  local _, y = lastfind(s, sep)
  return y and s:sub(y + 1) or s
end
-- s.toRegex() (Kotlin): a pattern from a value, compiled when it runs; the regex half comes from the level (M.regex)
function SM.toRegex(s)
  if not M.regex then fail("toRegex is not available here") end
  return M.regex(s)
end
-- as in Kotlin: digits with an optional sign, nothing around them (no blanks, 0x, 1e3 or 3.0); toDouble takes blanks
-- (Java's
-- parseDouble), decimals and exponents, not hex
local function intof(s)
  if not s:find("^[+-]?%d+$") then return nil end
  local n = tonumber(s)
  if mtype(n) == "integer" then return n end
  return nil
end
-- Lua reads one past 64 bits as a Double
-- s.toInt(radix), s.toIntOrNull(radix), n.toString(radix) (spec/16 §6.2): Kotlin's, radix 2 to 36, digits and letters
-- in either case after an optional sign; no prefix (0x)
function NT.radixint(s, radix, what)
  if not isint(radix) or radix < 2 or radix > 36 then
    fail(what .. "(radix): the radix is 2 to 36, not " .. str(radix))
  end
  local sign, digits = s:match("^([+-]?)(%w+)$")
  if not digits then return nil end
  -- kept negative, which reaches -2^63, the least integer; a wrap of n * radix or of the step after shows
  local n = 0
  for i = 1, #digits do
    local c = digits:byte(i)
    local d = c <= 57 and c - 48 or (c | 32) - 87
    if d < 0 or d >= radix then return nil end
    local m = n * radix
    if m // radix ~= n then return nil, true end
    n = m - d
    if n > m then return nil, true end
  end
  if sign == "-" then return n end
  if n == MININT then return nil, true end
  return -n
end
function NT.radixstr(n, radix)
  if not isint(radix) or radix < 2 or radix > 36 then
    fail("toString(radix): the radix is 2 to 36, not " .. str(radix))
  end
  if not isint(n) then
    fail("toString(radix) takes an Int, not " .. kind(n) .. (isnum(n) and " (" .. numstr(n) .. ")" or ""))
  end
  if n == 0 then return "0" end
  local neg, o = n < 0, {}
  -- a negative one gives its last digit first (fmod has the sign of n), so -2^63 needs no magnitude
  if neg then
    local d = -math.fmod(n, radix)
    o[1] = ("0123456789abcdefghijklmnopqrstuvwxyz"):sub(d + 1, d + 1)
    n = -((n + d) // radix)
  end
  while n > 0 do
    local d = n % radix
    o[#o + 1] = ("0123456789abcdefghijklmnopqrstuvwxyz"):sub(d + 1, d + 1)
    n = n // radix
  end
  return (neg and "-" or "") .. concat(o):reverse()
end
function SM.toInt(s, radix)
  if radix ~= nil then
    local n, big = NT.radixint(s, radix, "toInt")
    if n then return n end
    fail("'" .. s .. "' is not " .. (big and "an integer in dialectsh's 64 bits" or "an integer in base " .. radix))
  end
  local n = intof(s)
  if not n then
    fail("'" .. s .. "' is not an integer"
      .. (s:find("^[+-]?%d+$")
          and " in dialectsh's 64 bits (-9223372036854775808 to 9223372036854775807); for an approximate value s.toDouble()"
        or s:find("^%s*[+-]?%d+%s*$") and "; trim() it first"
        or s:find("^[+-]?%d+%.0*$") and "; toDouble().toInt() takes a decimal" or ""))
  end
  return n
end
function SM.toIntOrNull(s, radix)
  if radix ~= nil then return (NT.radixint(s, radix, "toIntOrNull")) end
  return intof(s)
end
-- the exact number a text writes: 12, -0.5, 1e-3, 2/3 (spec/10 "Numbers"); an error when it is none, or does not fit
function SM.toRational(s)
  local n = M.parse(s)
  if n then return n end
  local k, _, _, b = NT.text().shape(s)
  if k == "fraction" and not b:find("[1-9]") then
    fail("'" .. s .. "' is not a number: its denominator is 0")
  end
  if k == "fraction" then
    fail("'" .. s
      .. "' is too large for an exact fraction (dialectsh's numbers keep a numerator and a denominator of 64 bits each)")
  end
  fail("'" .. s .. "' is not "
    .. (M.parse((s:gsub("_", ""))) and "a number (no _ in text)"
      or M.numshape(s) and "a number that fits exactly in 64 bits; for an approximate value s.toDouble()"
      or "a number (12, -0.5, 1e-3 or 2/3)"))
end
SM.toLong = SM.toInt
-- an integer's text becomes a float; a float keeps its sign (-0.0 + 0.0 would be 0.0), and "-0" is -0.0 as Java's
function NT.textdouble(t)
  local n = not t:find("^[+-]?0[xX]") and t:find("%d") and tonumber(t)
  if not n then return nil end
  if mtype(n) == "integer" then
    n = n + 0.0
    if n == 0 and t:find("^%-") then n = -0.0 end
  end
  return n
end
function SM.toDouble(s)
  local n = NT.textdouble(SM.trim(s))
  if not n then fail("'" .. s .. "' is not a number") end
  return n
end
function SM.toDoubleOrNull(s) return NT.textdouble(SM.trim(s)) end
function SM.isNotBlank(s) return not blank(s) end
local function times(k, n, base, what)
  if k > 0 and n > (MAXSTR - base) // k then room(MAXSTR + 1, what) end
end
-- base + k * n, without overflow
SM["repeat"] = function(s, n)
  if not isint(n) or n < 0 then fail("repeat needs a count") end
  times(#s, n, 0, "repeat")
  return s:rep(n)
end
local function pad(s, n, c, what)
  c = c == nil and " " or plain(c, what)
  if not isint(n) then fail(what .. " needs a length") end
  if c ~= " " and clen(c) ~= 1 then fail(what .. " pads with one character, not " .. clen(c)) end
  local k = clen(s)
  if k >= n then return "" end
  times(#c, n - k, #s, what)
  return c:rep(n - k)
end
function SM.padStart(s, n, c) return pad(s, n, c, "padStart") .. s end
function SM.padEnd(s, n, c) return s .. pad(s, n, c, "padEnd") end
end
