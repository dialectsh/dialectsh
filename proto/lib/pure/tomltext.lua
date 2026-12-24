-- SPDX-License-Identifier: MIT
-- TOML 1.0 text <-> values for any value model: nu (lib/rt/toml.lua) and dsh (parseToml, toToml). Our own code. MIT
-- T.parse(s, B) -> the root table, had comments (Boolean). The builder B (as lib/pure/yamltext.lua's): list(), push(l, v),
--   len(l), at(l, i), map(), put(m, k, v), has(m, k), get(m, k), ismap(x), islist(x), num(text, x) -> a number,
--   date(text) -> a date or date-time (text as written, a space or 't' read as 'T'), time(text) -> a local time,
--   bad(m, line); span(v, s, e, style) (optional: the span mode of tomlSet) -> what a scalar becomes; lazynum(text)
--   (optional: a number is not read, only its text kept); bigmsg(text) (optional: the error for an integer too large).
-- T.write(r, A) -> text, in nu's layout: values first, then tables, then arrays of tables. A: kind(v) -> "map" | "list"
--   | "string" | "scalar", keys(m), get(m, k), len(l), at(l, i), scalar(v) -> the text of a non-string scalar, fail(m),
--   max (the longest text, optional).
local concat = table.concat
local T = {}
local MAXDEPTH = 512
-- the control characters a TOML text may not hold: all but the tab, and the newline as \n or \r\n
local CTRL = "\0-\8\11-\31\127"

-- parsing -----------------------------------------------------------------------------------------
local ESC = {b="\b", t="\t", n="\n", f="\f", r="\r", ['"']='"', ["\\"]="\\", e="\27"}
-- a date, time or date-time as TOML and RFC 3339 write them, checked: a day the month has (2027-02-30 is refused, not
-- moved to March), hours 0 to 23, minutes and seconds 0 to 59, a fraction of one to nine digits after a point
local MDAYS = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31}
local function okdate(y, mo, d)
  y, mo, d = tonumber(y), tonumber(mo), tonumber(d)
  if mo < 1 or mo > 12 or d < 1 then return false end
  local last = MDAYS[mo] if mo == 2 and y % 4 == 0 and (y % 100 ~= 0 or y % 400 == 0) then last = 29 end
  return d <= last end
local function oktime(h, mi, se, fr)
  return tonumber(h) < 24 and tonumber(mi) < 60 and tonumber(se) < 60 and (fr == "" or (fr:match("^%.%d+$") ~= nil and #fr <= 10))
end
function T.dtvalid(t)
  local y, mo, d, rest = t:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)(.*)$")
  if y then
    if rest == "" then return okdate(y, mo, d) end
    local h, mi, se, fr, off = rest:match("^[Tt ](%d%d):(%d%d):(%d%d)([%.%d]*)(.*)$")
    if not h or not okdate(y, mo, d) or not oktime(h, mi, se, fr) then return false end
    return off == "" or off:find("^[Zz]$") ~= nil or off:find("^[+-][01]%d:[0-5]%d$") ~= nil or off:find("^[+-]2[0-3]:[0-5]%d$") ~= nil end
  local h, mi, se, fr = t:match("^(%d%d):(%d%d):(%d%d)([%.%d]*)$")
  return h ~= nil and oktime(h, mi, se, fr) end
function T.parse(s, B)
  local i, n, line = 1, #s, 1
  -- the inline tables ({ … }): complete where they are written, so no later key or [header] adds to them
  local frozen = {}
  -- the tables a [header] or a dotted key defined, by the table itself (each element of an array of tables is its
  -- own): a [header] defines no table twice, and a dotted key adds to none that a [header] defined; the arrays made by
  -- [[header]] (a static array x = [ ] cannot be extended by [[x]])
  local headed, dotted, aot = {}, {}, {}
  local comments, depth = false, 0
  local span = B.span
  local function bad(m) B.bad(m, line) end
  local function ws() i = s:match("^[ \t]*()", i) end
  -- a character that may not stand here: \r alone, or another control character
  local function control()
    local c = s:byte(i)
    bad(("control character 0x%02X: a string writes it as \\u%04X"):format(c, c))
  end
  local function comment()
    ws()
    if s:sub(i, i) == "#" then
      comments = true
      i = s:find("[\n" .. CTRL .. "]", i) or n + 1
      if i <= n and not s:find("^\r?\n", i) then control() end
    end
  end
  -- whitespace, newlines and comments (inside arrays)
  local function wsnl()
    while true do
      comment()
      local c = s:sub(i, i)
      if c == "\n" then
        line = line + 1 i = i + 1
      elseif c == "\r" and s:sub(i + 1, i + 1) == "\n" then
        i = i + 1
      else
        break
      end
    end
  end
  local function eol()
    comment()
    local c = s:sub(i, i)
    if c == "\r" and s:sub(i + 1, i + 1) == "\n" then
      i = i + 1
      c = "\n"
    end
    if c == "\n" then
      line = line + 1 i = i + 1
    elseif i <= n then
      bad("expected the end of the line")
    end
  end
  local function basic(multi)
    local o = {}
    while true do
      if i > n then bad("unterminated string") end
      local a, z = s:find('^[^"\\\n' .. CTRL .. ']+', i) if a then o[#o + 1] = s:sub(a, z) i = z + 1 end
      local c = s:sub(i, i)
      if i > n then bad("unterminated string")
      elseif multi and s:sub(i, i + 2) == '"""' then
        -- up to two quotes may end the content
        local q = s:match('^"+', i)
        if #q > 5 then bad("too many quotes") end
        o[#o + 1] = q:sub(1, #q - 3) i = i + #q break
      elseif not multi and c == '"' then i = i + 1 break
      elseif c == '"' then o[#o + 1] = c i = i + 1
      elseif c == "\\" then
        local d = s:sub(i + 1, i + 1)
        if ESC[d] then o[#o + 1] = ESC[d] i = i + 2
        elseif d == "u" or d == "U" then
          local len = d == "u" and 4 or 8
          local hx = s:sub(i + 2, i + 1 + len)
          if not hx:match("^%x+$") or #hx ~= len then bad("bad unicode escape") end
          local cp = tonumber(hx, 16) if cp > 0x10FFFF or (cp >= 0xD800 and cp < 0xE000) then bad("bad unicode escape") end
          o[#o + 1] = utf8.char(cp) i = i + 2 + len
        elseif multi and s:match("^\\[ \t]*\r?\n", i) then
          i = i + 1 while s:sub(i, i):match("[ \t\r\n]") do if s:sub(i, i) == "\n" then line = line + 1 end i = i + 1 end
        else bad("bad escape \\"..d) end
      elseif c == "\n" then if not multi then bad("newline in a string") end line = line + 1 o[#o + 1] = c i = i + 1
      elseif multi and s:sub(i, i + 1) == "\r\n" then o[#o + 1] = c i = i + 1
      else control() end
    end
    return concat(o)
  end
  local function literal(multi)
    local close = multi and "'''" or "'"
    local e = s:find(close, i, true)
    if not e then bad("unterminated string") end
    if multi then e = e + math.min(#s:match("^'*", e + 3), 2) end -- (up to two quotes may end the content)
    local r = s:sub(i, e - 1)
    if not multi and r:find("\n") then bad("newline in a string") end
    local from = i
    while true do
      local at = r:find("[\n" .. CTRL .. "]", i - from + 1)
      if not at then break end
      i = from + at - 1
      if r:sub(at, at) == "\n" then line = line + 1
      elseif not (multi and s:sub(i, i + 1) == "\r\n") then control() end
      i = i + 1
    end
    i = e + #close
    return r
  end
  local function str()
    if s:sub(i, i + 2) == '"""' then
      i = i + 3
      if s:sub(i, i) == "\n" then
        i = i + 1 line = line + 1
      elseif s:sub(i, i + 1) == "\r\n" then
        i = i + 2 line = line + 1
      end
      return basic(true), '"""'
    end
    if s:sub(i, i + 2) == "'''" then
      i = i + 3
      if s:sub(i, i) == "\n" then
        i = i + 1 line = line + 1
      elseif s:sub(i, i + 1) == "\r\n" then
        i = i + 2 line = line + 1
      end
      return literal(true), "'''"
    end
    if s:sub(i, i) == '"' then i = i + 1 return basic(false), '"' end
    i = i + 1 return literal(false), "'"
  end
  local function key()
    local parts = {}
    while true do
      ws()
      local c = s:sub(i, i)
      if c == '"' or c == "'" then if s:sub(i, i + 2) == c:rep(3) then bad("a key cannot be a multi-line string") end parts[#parts + 1] = (str())
      else local k = s:match("^[%w_%-]+", i) if not k then bad("expected a key") end parts[#parts + 1] = k i = i + #k end
      ws()
      if s:sub(i, i) == "." then i = i + 1 else break end
    end
    return parts
  end
  local value
  local function deeper(by)
    depth = depth + by
    if depth > MAXDEPTH then bad("nesting deeper than " .. MAXDEPTH) end
  end
  -- KEY = VALUE in the table t; the parts of a dotted key but the last are tables, made when they are not there
  local function pair(t)
    local k = key()
    if s:sub(i, i) ~= "=" then bad("expected '=' after a key") end
    i = i + 1
    ws()
    local above = depth
    deeper(#k - 1)
    for j = 1, #k - 1 do
      local x = B.get(t, k[j])
      if x == nil then
        x = B.map()
        B.put(t, k[j], x)
      end
      if not B.ismap(x) then bad("key "..k[j].." is not a table") end
      if frozen[x] then bad("key "..k[j].." is an inline table ({ … }), which is complete where it is written") end
      if headed[x] then bad("key "..k[j].." is a table defined by its [header], which a dotted key cannot add to") end
      dotted[x] = true
      t = x
    end
    local last = k[#k]
    if B.has(t, last) then bad("duplicate key "..last) end
    B.put(t, last, value())
    depth = above
  end
  local function inline()
    local r = B.map() frozen[r] = true
    i = i + 1 ws()
    if s:sub(i, i) == "}" then i = i + 1 return r end
    while true do
      pair(r)
      ws()
      local c = s:sub(i, i)
      if c == "," then i = i + 1 ws() elseif c == "}" then i = i + 1 return r else bad("expected ',' or '}'") end
    end
  end
  local function scalar()
    local c = s:sub(i, i)
    if c == '"' or c == "'" then return str() end
    if s:match("^true", i) then i = i + 4 return true, "bare" end
    if s:match("^false", i) then i = i + 5 return false, "bare" end
    -- dates and times
    local d = s:match("^%d%d%d%d%-%d%d%-%d%d[Tt ]%d%d:%d%d:%d%d[%.%d]*[+-]%d%d:%d%d", i) or s:match("^%d%d%d%d%-%d%d%-%d%d[Tt ]%d%d:%d%d:%d%d[%.%d]*[Zz]?", i)
      or s:match("^%d%d%d%d%-%d%d%-%d%d", i)
    -- (past the nanosecond the digits are cut off, not rounded and no error)
    local function cut(text) return (text:gsub("(%.%d%d%d%d%d%d%d%d%d)%d+", "%1")) end
    if d then
      i = i + #d
      d = cut(d)
      if not T.dtvalid(d) then bad("bad date-time '" .. d .. "'") end
      return B.date(d), "bare"
    end
    local t = s:match("^%d%d:%d%d:%d%d[%.%d]*", i)
    if t then
      i = i + #t
      t = cut(t)
      if not T.dtvalid(t) then bad("bad time '" .. t .. "'") end
      return B.time(t), "bare"
    end
    local tok = s:match("^[%w_%.%+%-]+", i)
    if not tok then bad("expected a value") end
    i = i + #tok
    if tok:match("^[+-]?inf$") then return tok:sub(1, 1) == "-" and -math.huge or math.huge, "bare" end
    if tok:match("^[+-]?nan$") then return 0 / 0, "bare" end
    -- TOML 1.0's numbers: an underscore between two digits, no leading zero (01, 00.5), digits on both sides of
    -- the point (1.e2, .5 are errors); a radix integer has no sign
    local hex = tok:match("^0x")
    if tok:find("_", 1, true) and (tok:find(hex and "[^%x]_" or "[^%d]_") or tok:find(hex and "_[^%x]" or "_[^%d]") or tok:find("^_") or tok:find("_$")) then
      bad("bad value '" .. tok .. "': an underscore in a number goes between two digits") end
    if not tok:match("^0[xob]") and tok:match("^[+-]?0[%d_]") then bad("bad value '" .. tok .. "': a number has no leading zero") end
    local u = tok:gsub("_", "")
    local rb = u:match("^0x%x+$") and 16 or u:match("^0o[0-7]+$") and 8 or u:match("^0b[01]+$") and 2
    local isint, isfrac = rb or u:match("^[+-]?%d+$"), u:match("^[+-]?%d+%.%d+$") or u:match("^[+-]?%d+%.%d+[eE][+-]?%d+$") or u:match("^[+-]?%d+[eE][+-]?%d+$")
    if B.lazynum and (isint or isfrac) then return B.lazynum(u), "bare" end
    local function big() bad(B.bigmsg and B.bigmsg(u) or "integer out of range") end
    if rb then
      -- digit by digit, so a long number is out of range instead of wrapping around
      local n = 0 for c in u:sub(3):gmatch(".") do local v = tonumber(c, rb) if n > (math.maxinteger - v) // rb then big() end n = n * rb + v end
      return B.num(u, n), "bare" end
    if isint then local v = tonumber(u) if math.type(v) == "integer" then return B.num(u, v), "bare" end big() end
    if isfrac then local f = tonumber(u) + 0.0
      -- past a Double's range: refused as JSON and YAML refuse it (TOML writes infinity as inf)
      if f == math.huge or f == -math.huge then
        bad("the number " .. tok .. " is past the range of a Double (about 1.8e308); it would be " .. (f > 0 and "Infinity" or "-Infinity")
            .. " (TOML writes infinity as inf)")
      end
      return B.num(u, f), "bare" end
    bad("bad value '"..tok.."'")
  end
  function value()
    local c = s:sub(i, i)
    if c == "[" then
      i = i + 1
      deeper(1)
      local l = B.list()
      while true do
        wsnl()
        if s:sub(i, i) == "]" then i = i + 1 depth = depth - 1 return l end
        B.push(l, value())
        wsnl()
        local d = s:sub(i, i)
        if d == "," then i = i + 1 elseif d == "]" then i = i + 1 depth = depth - 1 return l else bad("expected ',' or ']'") end
      end
    end
    if c == "{" then
      deeper(1)
      local r = inline() depth = depth - 1 return r end
    local a = i
    local v, style = scalar()
    if span then return span(v, a, i - 1, style) end
    return v
  end

  local utf8end = select(2, utf8.len(s))
  if utf8end then
    line = 1 + select(2, s:sub(1, utf8end):gsub("\n", ""))
    bad("not UTF-8 text")
  end
  local root = B.map()
  local cur = root
  -- walk to a table by key parts; arrays of tables continue at their last element
  local function walk(parts, upto)
    local t = root
    depth = 0
    deeper(#parts)
    for j = 1, upto do
      local x = B.get(t, parts[j])
      if x == nil then x = B.map() B.put(t, parts[j], x) end
      if B.islist(x) then if not aot[x] then bad("key "..parts[j].." is a static array, not a table") end x = B.at(x, B.len(x)) end
      if not B.ismap(x) then bad("key "..parts[j].." is not a table") end
      if frozen[x] then bad("key "..parts[j].." is an inline table ({ … }), which is complete where it is written") end
      t = x
    end
    return t
  end
  while true do
    wsnl()
    if i > n then break end
    if s:sub(i, i + 1) == "[[" then
      i = i + 2
      local k = key()
      if s:sub(i, i + 1) ~= "]]" then bad("expected ']]'") end
      i = i + 2
      local parent = walk(k, #k - 1)
      local l = B.get(parent, k[#k])
      if l == nil then l = B.list() aot[l] = true B.put(parent, k[#k], l) end
      if B.islist(l) and not aot[l] then bad("key "..k[#k].." is a static array (= [ … ]); [["..k[#k].."]] extends only an array of tables") end
      if not B.islist(l) then bad("key "..k[#k].." is not an array of tables") end
      cur = B.map()
      headed[cur] = true
      B.push(l, cur)
      eol()
    elseif s:sub(i, i) == "[" then
      i = i + 1
      local k = key()
      if s:sub(i, i) ~= "]" then bad("expected ']'") end
      i = i + 1
      cur = walk(k, #k)
      if headed[cur] or dotted[cur] then bad("table "..concat(k, ".").." defined twice") end
      headed[cur] = true
      eol()
    else
      pair(cur)
      eol()
    end
  end
  return root, comments
end

-- writing (the layout of nu's toml output: values first, then tables, then arrays of tables) --------------
-- a control character is escaped (TOML allows none raw but tab, and newline in a multi-line string)
local CTL = {["\b"] = "\\b", ["\t"] = "\\t", ["\n"] = "\\n", ["\f"] = "\\f", ["\r"] = "\\r", ['"'] = '\\"', ["\\"] = "\\\\"}
local function esc(c) return CTL[c] or string.format("\\u%04X", c:byte()) end
local function qkey(k) if k:match("^[%w_%-]+$") then return k end return '"'..k:gsub('[%c"\\]', esc)..'"' end
local function qstr(v)
  if v:find("\n") and not v:find('"""', 1, true) and not v:find("\r", 1, true) then
    return '"""\n'..v:gsub('[%c\\]', function(c) if c == "\n" or c == "\t" then return c end return esc(c) end)..'"""' end
  return '"'..v:gsub('[%c"\\]', esc)..'"'
end
T.qkey, T.qstr = qkey, qstr
function T.write(r, A)
  if A.kind(r) ~= "map" then A.fail("expected a record, got " .. A.typeof(r)) end
  local function istab(v) return A.kind(v) == "map" end
  local function isarrtab(v)
    if A.kind(v) ~= "list" or A.len(v) == 0 then
      return false
    end
    for i = 1, A.len(v) do
      if not istab(A.at(v, i)) then
        return false
      end
    end
    return true
  end
  -- the size of the text so far, kept as its parts are made (each value counts its own text), so a text longer than
  -- A.max fails before it is built
  local size, max = 0, A.max
  local function grow(n) size = size + n if max and size > max then A.fail("the result would be longer than " .. max .. " bytes") end end
  local inl
  local function scalar(v, inarr, depth)
    if depth > MAXDEPTH then A.fail("the value is nested deeper than " .. MAXDEPTH) end
    local k = A.kind(v)
    if k == "string" then grow(#v) local q = (A.qstr or qstr)(v) grow(#q - #v) return q end
    if k == "list" then
      local nl = A.len(v)
      if nl == 0 then grow(2) return "[]" end
      if inarr then grow(2 * nl) local o = {} for i = 1, nl do o[i] = scalar(A.at(v, i), true, depth + 1) end return "["..concat(o, ", ").."]" end
      grow(3 + 6 * nl)
      local o = {} for i = 1, nl do o[i] = "    "..scalar(A.at(v, i), true, depth + 1)..",\n" end
      return "[\n"..concat(o).."]"
    end
    if k == "map" then return inl(v, depth + 1) end
    local s = A.scalar(v, inarr) grow(#s) return s
  end
  function inl(t, depth)
    local ks = A.keys(t)
    if #ks == 0 then grow(2) return "{}" end
    grow(2 + 2 * #ks)
    local o = {} for j, k in ipairs(ks) do local q = qkey(k) grow(#q + 3) o[j] = q.." = "..scalar(A.get(t, k), true, depth) end
    return "{ "..concat(o, ", ").." }"
  end
  local out = {}
  local function put(s) grow(#s) out[#out + 1] = s end
  local function tbl(t, path, header, depth)
    if depth > MAXDEPTH then A.fail("the value is nested deeper than " .. MAXDEPTH) end
    local vals, subs = {}, {}
    for _, k in ipairs(A.keys(t)) do
      local v = A.get(t, k)
      if istab(v) or isarrtab(v) then subs[#subs + 1] = k else vals[#vals + 1] = k end
    end
    -- a table with only subtables gets no header of its own (unless it is empty)
    if header and (#vals > 0 or #subs == 0) then put(header.."\n") end
    -- the value's text is counted where it is made
    for _, k in ipairs(vals) do local q = qkey(k) grow(#q + 4) out[#out + 1] = q.." = "..scalar(A.get(t, k), false, depth).."\n" end
    for _, k in ipairs(subs) do
      local v, p = A.get(t, k), path == "" and qkey(k) or path.."."..qkey(k)
      if istab(v) then
        if #out > 0 then put("\n") end
        tbl(v, p, "["..p.."]", depth + 1)
      else
        for j = 1, A.len(v) do
          if #out > 0 then put("\n") end
          put("[["..p.."]]\n")
          tbl(A.at(v, j), p, nil, depth + 1)
        end
      end
    end
  end
  tbl(r, "", nil, 0)
  return concat(out)
end
return setmetatable(T, {__call = function() return T end})
