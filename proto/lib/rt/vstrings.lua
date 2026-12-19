-- SPDX-License-Identifier: MIT
-- rt/vstrings.lua: nu strings and parsing. Loaded by rt/vcmds.lua.
local H = R.need("vcommon")
local N, NULL, throw, fail, list, rec = H.N, H.NULL, H.throw, H.fail, H.list, H.rec
local rset, concat, def, isclosure, noconv, badinput = H.rset, H.concat, H.def, H.isclosure, H.noconv, H.badinput
local needint, intrange, needstr, isstream, islist, val = H.needint, H.intrange, H.needstr, H.isstream, H.islist, H.val
local mapover = H.mapover
local slice = R.need("vslice")
local needpos, twice = slice.needpos, slice.twice

-- strings --------------------------------------------------------------------------------------------------------
local function strcmd(name, extra)
  def("str "..name, {ins="stream", out="value", rest=extra.rest, pos=extra.pos, flags=extra.flags}, function(S, inp, a, f)
    return mapover(inp, function(x)
      if type(x) ~= "string" then
        badinput(x, "string, list<string>, table, and record")
      end
      return extra.fn(x, a, f)
    end)
  end)
end
-- trim ASCII whitespace (nu trims no other), or every leading/trailing copy of one character ch (a UTF-8 sequence)
local function trimset(s, left, right, ch)
  local function at(i)
    if ch then
      return s:sub(i, i + #ch - 1) == ch and #ch or nil
    end
    local b = s:byte(i)
    if b == 32 or (b and b >= 9 and b <= 13) then
      return 1
    end
    return nil
  end
  local function atend(j)
    if ch then
      return j - #ch + 1 >= 1 and s:sub(j - #ch + 1, j) == ch and #ch or nil
    end
    local b = s:byte(j)
    if b == 32 or (b and b >= 9 and b <= 13) then
      return 1
    end
    return nil
  end
  local i, j = 1, #s
  if left then
    while i <= j do
      local n = at(i)
      if not n then
        break
      end
      i = i + n
    end
  end
  if right then
    while j >= i do
      local n = atend(j)
      if not n then
        break
      end
      j = j - n
    end
  end
  return s:sub(i, j)
end
strcmd("trim", {flags={left={short="l"}, right={short="r"}, char={short="c", val="any"}}, fn=function(s, a, f)
  local l, r = f.left, f.right
  if not l and not r then
    l, r = true, true
  end
  local ch = f.char
  if ch ~= nil then
    needstr(ch)
    if ch == "" then
      ch = nil
    elseif utf8.len(ch) ~= 1 then
      fail("nu::shell::error", "Trim only works with single character", "needs single character")
    end
  end
  return trimset(s, l, r, ch)
end})
-- Unicode full case mapping as Rust's str::to_uppercase/to_lowercase ("ß" becomes "SS", a final capital sigma "ς");
-- the tables (lib/pure/ucase.lua) load on the first text past ASCII, and invalid UTF-8 stays as it is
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
local function recase(s, up, fold)
  if not s:find("[\128-\255]") then
    if up then
      return s:upper()
    end
    return s:lower()
  end
  if not utf8.len(s) then
    return up and s:upper() or s:lower()
  end
  UCT = UCT or R.pure("ucase")
  local map, cs = up and UCT.upper or UCT.lower, {}
  for _, c in utf8.codes(s) do
    cs[#cs + 1] = c
  end
  local function cased(j, d)
    j = j + d
    while cs[j] ~= nil do
      local c = cs[j]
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
    if c == 0x3A3 and not up and not fold and cased(j, -1) and not cased(j, 1) then
      o[j] = "\u{3C2}"
    else
      local m = fold and UCT.fold[c] or map[c]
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
N.recase = recase
strcmd("upcase", {fn=function(s)
  return recase(s, true)
end})
strcmd("downcase", {fn=function(s)
  return recase(s, false)
end})
-- the names since nu 0.114
strcmd("uppercase", {fn=function(s)
  return recase(s, true)
end})
strcmd("lowercase", {fn=function(s)
  return recase(s, false)
end})
-- Unicode character classes of one character (Rust's char::is_alphanumeric, is_lowercase, is_uppercase): ASCII here,
-- other characters by PCRE2's Unicode properties
local UPAT, UCLS = {alnum="^[\\p{Alphabetic}\\p{N}]$", lower="^\\p{Lowercase}$", upper="^\\p{Uppercase}$"}, {}
local AREP = {alnum="^%w$", lower="^%l$", upper="^%u$"}
local function uis(cls, ch)
  if ch:byte() < 128 then
    return ch:find(AREP[cls]) ~= nil
  end
  local r = UCLS[cls]
  if not r then
    r = assert(require("pcre").compile(UPAT[cls], "u"))
    UCLS[cls] = r
  end
  return r:find(ch) ~= nil
end
local function uchars(s)
  local cs = {}
  if utf8.len(s) then
    for _, c in utf8.codes(s) do
      cs[#cs + 1] = utf8.char(c)
    end
  else
    for i = 1, #s do
      cs[i] = s:sub(i, i)
    end
  end
  return cs
end
-- case conversions as nu's (the heck crate): words are the runs of alphanumerics, split after a lowercase character
-- (digits keep the case before them) followed by a capital, and before the last capital of a run followed by a lowercase (HTMLFile)
local function words(s)
  local cs, o, i = uchars(s), {}, 1
  local n = #cs
  while i <= n do
    while i <= n and not uis("alnum", cs[i]) do
      i = i + 1
    end
    local j = i
    while j <= n and uis("alnum", cs[j]) do
      j = j + 1
    end
    local init, mode = i, "b"
    for k = i, j - 1 do
      local c = cs[k]
      if k < j - 1 then
        local nx = cs[k + 1]
        local nm = uis("lower", c) and "l" or uis("upper", c) and "u" or mode
        if nm == "l" and uis("upper", nx) then
          o[#o + 1] = concat(cs, "", init, k)
          init, mode = k + 1, "b"
        elseif mode == "u" and uis("upper", c) and uis("lower", nx) then
          o[#o + 1] = concat(cs, "", init, k - 1)
          init, mode = k, "b"
        else
          mode = nm
        end
      else
        o[#o + 1] = concat(cs, "", init, k)
      end
    end
    i = j
  end
  return o
end
local function lower(w)
  return recase(w, false)
end
local function upper(w)
  return recase(w, true)
end
local function cap(w)
  local n = utf8.offset(w, 2) or 2
  return recase(w:sub(1, n - 1), true)..recase(w:sub(n), false)
end
local function casecmd(name, sep, f1, fn)
  strcmd(name, {fn=function(s)
    local w = words(s)
    for i = 1, #w do
      w[i] = i == 1 and f1(w[i]) or fn(w[i])
    end
    return concat(w, sep)
  end})
end
casecmd("snake-case", "_", lower, lower)
casecmd("kebab-case", "-", lower, lower)
casecmd("screaming-snake-case", "_", upper, upper)
casecmd("camel-case", "", lower, cap)
casecmd("pascal-case", "", cap, cap)
casecmd("title-case", " ", cap, cap)
-- the number of extended grapheme clusters (PCRE2's \X)
local GRE
local function graphemes(s)
  if not s:find("[\128-\255\r]") then
    return #s
  end
  GRE = GRE or assert(require("pcre").compile("\\X", "u"))
  local n, p = 0, 1
  while p <= #s do
    local _, e = GRE:find(s, p)
    if not e or e < p then
      break
    end
    n = n + 1
    p = e + 1
  end
  return n
end
-- the byte offsets (1-based) where the grapheme clusters of s start, and #s + 1 after the last
local function gstarts(s)
  local o = {}
  if not s:find("[\128-\255\r]") then
    for i = 1, #s + 1 do
      o[i] = i
    end
    return o
  end
  GRE = GRE or assert(require("pcre").compile("\\X", "u"))
  local p = 1
  while p <= #s do
    local _, e = GRE:find(s, p)
    if not e or e < p then
      e = p
    end
    o[#o + 1] = p
    p = e + 1
  end
  o[#o + 1] = #s + 1
  return o
end
def("fill", {ins="stream", flags={
    width={short="w", val="any"},
    alignment={short="a", val="any"},
    character={short="c", val="any"}
  }, out="value"}, function(S, inp, a, f)
  local w = needint(f.width or 1, "fill")
  if w < 0 then
    fail("nu::shell::needs_positive_value", "Negative value passed when positive one is required", "use a positive value")
  end
  local al = f.alignment and N.to_str(f.alignment):lower() or "left"
  local AL = {left="left", l="left", right="right", r="right", center="center", c="center", middle="center", m="center",
    middleright="mr", mr="mr", centerright="mr", cr="mr"}
  if not AL[al] then
    fail("nu::shell::invalid_value", "Invalid value", "expected one of: left (l), right (r), center/middle (c/m), centerright/middleright (cr/mr), but got '"..N.to_str(f.alignment).."'")
  end
  al = AL[al]
  local ch = f.character and needstr(f.character) or " "
  return mapover(inp, function(x)
    if type(x) ~= "string" and type(x) ~= "number" then
      throw("fill: expected a string or number, got "..N.typeof(x))
    end
    local s = N.to_str(x)
    local pad = w - graphemes(s)
    if pad <= 0 then
      return s
    end
    if al == "left" then
      return s..ch:rep(pad)
    elseif al == "right" then
      return ch:rep(pad)..s
    elseif al == "center" then
      return ch:rep(pad // 2)..s..ch:rep(pad - pad // 2)
    end
    return ch:rep(pad - pad // 2)..s..ch:rep(pad // 2)
  end)
end)
strcmd("capitalize", {fn=function(s)
  local n = s:find("[\128-\255]") == 1 and utf8.len(s, 1, 1) and utf8.offset(s, 2) or 2
  return recase(s:sub(1, n - 1), true)..s:sub(n)
end})
strcmd("reverse", {fn=function(s)
  if not s:find("[\128-\255]") or not utf8.len(s) then
    return s:reverse()
  end
  local cs = uchars(s)
  local o = {}
  for i = #cs, 1, -1 do
    o[#o + 1] = cs[i]
  end
  return concat(o)
end})
strcmd("length", {flags={["grapheme-clusters"]={short="g"}, chars={short="c"}, ["utf-8-bytes"]={short="b"}}, fn=function(s, a, f)
  if f["grapheme-clusters"] then
    return graphemes(s)
  end
  if f.chars then
    return utf8.len(s) or #s
  end
  return #s
end})
strcmd("contains", {pos={"any"}, flags={["ignore-case"]={short="i"}}, fn=function(s, a, f)
  local t = needstr(a[1])
  if f["ignore-case"] then
    return recase(s, false):find(recase(t, false), 1, true) ~= nil
  end
  return s:find(t, 1, true) ~= nil
end})
strcmd("starts-with", {pos={"any"}, flags={["ignore-case"]={short="i"}}, fn=function(s, a, f)
  local t = needstr(a[1])
  if f["ignore-case"] then
    s, t = recase(s, false), recase(t, false)
  end
  return s:sub(1, #t) == t
end})
strcmd("ends-with", {pos={"any"}, flags={["ignore-case"]={short="i"}}, fn=function(s, a, f)
  local t = needstr(a[1])
  if f["ignore-case"] then
    s, t = recase(s, false), recase(t, false)
  end
  return t == "" or s:sub(-#t) == t
end})
-- -g: indexes count grapheme clusters, not bytes (-b, the default)
strcmd("index-of", {pos={"any"}, flags={["grapheme-clusters"]={short="g"}, ["utf-8-bytes"]={short="b"}}, fn=function(s, a, f)
  local i = s:find(needstr(a[1]), 1, true)
  if not i then
    return -1
  end
  if not f["grapheme-clusters"] then
    return i - 1
  end
  local g = gstarts(s)
  local k = 0
  while g[k + 2] and g[k + 2] <= i do
    k = k + 1
  end
  return k
end})
local function bounds(r, n)
  if type(r) == "number" then
    needint(r)
    r = {t="range", from=r, to=r}
  end
  if type(r) ~= "table" or r.t ~= "range" then
    noconv(r, "range")
  end
  intrange(r)
  local from, to = r.from or 0, r.to
  if from < 0 then
    from = n + from
  end
  if to == nil then
    to = n - 1
  elseif to < 0 then
    to = n + to
  end
  if r.excl and r.to ~= nil then
    to = to - 1
  end
  return from, to
end
strcmd("substring", {pos={"any"}, flags={["grapheme-clusters"]={short="g"}, ["utf-8-bytes"]={short="b"}}, fn=function(s, a, f)
  if f["grapheme-clusters"] then
    local g = gstarts(s)
    local n = #g - 1
    local from, to = bounds(a[1], n)
    if from < 0 then
      from = 0
    end
    if to >= n then
      to = n - 1
    end
    if from > to then
      return ""
    end
    return s:sub(g[from + 1], g[to + 2] - 1)
  end
  local from, to = bounds(a[1], #s)
  if from < 0 then
    from = 0
  end
  if to >= #s then
    to = #s - 1
  end
  if from > to then
    return ""
  end
  return N.utf8lossy(s:sub(from + 1, to + 1))
end})
local function esc_pat(s)
  return (s:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"))
end
local function reptext(rep, m, caps)
  if type(rep) == "string" then
    return rep
  end
  local np = rep.np or 0
  if np > #caps then
    fail("nu::shell::missing_parameter", "Missing parameter: "..(np == 1 and "x" or "arg")..".", "missing parameter")
  end
  local r = val(rep.f(m, table.unpack(caps, 1, math.max(np, 0))))
  if type(r) ~= "string" then
    fail("nu::shell::type_mismatch", "Type mismatch", "expected string, but got "..N.typeof(r))
  end
  return r
end
-- the matches of re in s as Rust's find_iter: an empty match right where the previous match ended is skipped, and the
-- search goes on past it by one character (never inside a UTF-8 sequence). each(i, e, caps) (e exclusive) returns true to stop
local function nextch(s, i)
  local b = s:byte(i)
  if b and b >= 194 and b <= 244 then
    return i + 1 + #s:match("^[\128-\191]*", i + 1)
  end
  return i + 1
end
local function rematch(re, s, each)
  local init, last = 1, nil
  while init <= #s + 1 do
    local i, e, caps = re:find(s, init)
    if not i then
      return
    end
    if e == i and i == last then
      init = nextch(s, i)
    else
      if each(i, e, caps) then
        return
      end
      last = e
      if e > i then
        init = e
      else
        init = nextch(s, i)
      end
    end
  end
end
N.rematch = rematch
local function replace(s, find, rep, all, regex)
  if not regex and type(rep) ~= "string" then
    local o, p = {}, 1
    if find == "" then
      throw("unsupported: str replace of an empty string with a closure")
    end
    while true do
      local i, e = s:find(find, p, true)
      if not i then
        break
      end
      o[#o + 1] = s:sub(p, i - 1)
      o[#o + 1] = reptext(rep, find, {find})
      p = e + 1
      if not all then
        break
      end
    end
    o[#o + 1] = s:sub(p)
    return concat(o)
  end
  if not regex then
    local o, p = {}, 1
    if find == "" then
      if not all then
        return rep..s
      end
      local t = {rep}
      for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        t[#t + 1] = ch
        t[#t + 1] = rep
      end
      return concat(t)
    end
    while true do
      local i, e = s:find(find, p, true)
      if not i then
        break
      end
      o[#o + 1] = s:sub(p, i - 1)
      o[#o + 1] = rep
      p = e + 1
      if not all then
        break
      end
    end
    o[#o + 1] = s:sub(p)
    return concat(o)
  end
  local re = N.reg(find)
  local o, p = {}, 1
  rematch(re, s, function(i, e, caps)
    o[#o + 1] = s:sub(p, i - 1)
    if type(rep) ~= "string" then
      local cs = {}
      for k = 1, re.ncap do
        cs[k] = caps[k * 2 - 1] and s:sub(caps[k * 2 - 1], caps[k * 2] - 1) or NULL
      end
      o[#o + 1] = reptext(rep, s:sub(i, e - 1), cs)
    else
      -- Scan once so a literal dollar or captured text stays literal.
      local j = 1
      while true do
        local d = rep:find("$", j, true)
        if not d then
          o[#o + 1] = rep:sub(j)
          break
        end
        o[#o + 1] = rep:sub(j, d - 1)
        local name, after = rep:match("^%{([^}]*)%}()", d + 1)
        if not name then
          name, after = rep:match("^([%w_]+)()", d + 1)
        end
        if name then
          local idx = tonumber(name) or re.names[name]
          if idx == 0 then
            o[#o + 1] = s:sub(i, e - 1)
          elseif idx and caps[idx * 2 - 1] then
            o[#o + 1] = s:sub(caps[idx * 2 - 1], caps[idx * 2] - 1)
          end
          j = after
        else
          o[#o + 1] = "$"
          j = d + (rep:sub(d + 1, d + 1) == "$" and 2 or 1)
        end
      end
    end
    p = e
    return not all
  end)
  o[#o + 1] = s:sub(p)
  return concat(o)
end
strcmd("replace", {pos={"any", "any"}, flags={all={short="a"}, regex={short="r"}}, fn=function(s, a, f)
  local rep = a[2]
  if type(rep) ~= "string" and not isclosure(rep) then
    fail("nu::shell::type_mismatch", "Type mismatch.", "unsupported replacement value type")
  end
  return replace(s, needstr(a[1]), rep, f.all, f.regex)
end})
def("str join", {ins="list", pos={"any"}, out="value"}, function(S, inp, a)
  local l = N.collect(val(inp))
  local sep = a[1] == nil and "" or needstr(a[1])
  if type(l) == "string" then
    return N.bstr(l, true)
  end
  if not islist(l) then
    throw("Command does not support "..N.describe(l).." input.")
  end
  local o = {}
  for i = 1, #l do
    o[i] = N.to_str(l[i])
  end
  return N.bstr(concat(o, sep), true)
end)

-- splitting / parsing -----------------------------------------------------------------------------------------------
local function splitplain(s, sep, max)
  local o, p = list(), 1
  if sep == "" then
    if max == 1 then
      return list{s}
    end
    o[1] = ""
    while p <= #s and (not max or #o < max - 1) do
      local q = nextch(s, p)
      o[#o + 1], p = s:sub(p, q - 1), q
    end
    o[#o + 1] = s:sub(p)
    return o
  end
  while true do
    if max and #o >= max - 1 then
      break
    end
    local i, e = s:find(sep, p, true)
    if not i then
      break
    end
    o[#o + 1] = s:sub(p, i - 1)
    p = e + 1
  end
  o[#o + 1] = s:sub(p)
  return o
end
local function splitre(s, pat, max)
  local re = N.reg(pat)
  local o, p = list(), 1
  if max and max <= 1 then
    o[1] = s
    return o
  end
  rematch(re, s, function(i, e)
    o[#o + 1] = s:sub(p, i - 1)
    p = e
    return max and #o >= max - 1
  end)
  o[#o + 1] = s:sub(p)
  return o
end
-- A string can yield zero or more fields or matches. Buffer only the current string's results.
local function batches(inp, one)
  local nx, close = N.iter(inp)
  local batch, i = {}, 0
  return N.stream(function()
    while i == #batch do
      local s = nx()
      if s == nil then
        return nil
      end
      batch, i = one(s), 0
    end
    i = i + 1
    return batch[i]
  end, close)
end
def("split row", {ins="stream", pos={"any"}, flags={regex={short="r"}, number={short="n", val="any"}}, out="list"}, function(S, inp, a, f)
  needstr(a[1])
  local max
  if not N.isnull(f.number) then
    max = needpos(needint(f.number))
  end
  if max == 0 then
    N.close(inp)
    return list()
  end
  local function one(s)
    if type(s) ~= "string" then
      throw("split row: expected a string")
    end
    if f.regex then
      return splitre(s, a[1], max)
    end
    return splitplain(s, a[1], max)
  end
  if isstream(inp) then
    return batches(inp, one)
  end
  local v = val(inp)
  if islist(v) then
    local o = list()
    for i = 1, #v do
      local r = one(v[i])
      for j = 1, #r do
        o[#o + 1] = r[j]
      end
    end
    return o
  end
  return one(v)
end)
local function splitwords(s)
  if type(s) ~= "string" then
    throw("split words: expected a string")
  end
  local o = list()
  if not s:find("[\128-\255]") then
    for w in s:gmatch("[%w']+") do
      o[#o + 1] = w
    end
    return o
  end
  local r, p = N.WORDRE or assert(require("pcre").compile("[\\p{L}\\p{N}']+", "u")), 1
  N.WORDRE = r
  while true do
    local i, e = r:find(s, p)
    if not i then
      break
    end
    o[#o + 1] = s:sub(i, e)
    p = e + 1
  end
  return o
end
def("split words", {ins="stream", out="list"}, function(S, inp)
  return mapover(inp, splitwords)
end)
local function splitchars(s)
  if type(s) ~= "string" then
    throw("split chars: expected a string")
  end
  local o = list()
  for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    o[#o + 1] = ch
  end
  return o
end
def("split chars", {ins="stream", out="list"}, function(S, inp)
  return mapover(inp, splitchars)
end)
def("split column", {ins="stream", pos={"any"}, rest="any", flags={regex={short="r"}}, out="list"}, function(S, inp, a, f)
  local seen = {}
  for i = 1, #a do
    local name = needstr(a[i])
    if i > 1 then
      if seen[name] then
        twice(name)
      end
      seen[name] = true
    end
  end
  local function one(s)
    if type(s) ~= "string" then
      badinput(s, "string or list<string>")
    end
    local parts = f.regex and splitre(s, a[1]) or splitplain(s, a[1])
    local r = rec()
    for i = 1, (#a > 1 and math.min(#parts, #a - 1) or #parts) do
      local name = a[i + 1] or ("column"..(i - 1))
      if r.v[name] ~= nil then
        twice(name)
      end
      rset(r, name, parts[i])
    end
    return r
  end
  if isstream(inp) then
    return N.map(inp, one)
  end
  local v = val(inp)
  local o = list()
  if islist(v) then
    for i = 1, #v do
      o[#o + 1] = one(v[i])
    end
  else
    o[1] = one(v)
  end
  return o
end)
local function lines_iter(inp, skipempty)
  -- Byte chunks can split a line. Each string item ends its own last line.
  local buf, done = "", false
  local bytes = type(inp) == "table" and inp.t == "bytes"
  local get
  if bytes then
    get = function()
      return N.bytes_read(inp)
    end
  elseif isstream(inp) or islist(inp) or type(inp) == "string" then
    get = N.iter(inp)
  else
    badinput(inp, "string or byte stream")
  end
  -- pos: the start of the unread part of buf, so a line costs its own length, not the rest of the input's
  local pos = 1
  local function nextline()
    while true do
      local e = buf:find("\n", pos, true)
      if e then
        local l = buf:sub(pos, e - 1)
        pos = e + 1
        if l:sub(-1) == "\r" then
          l = l:sub(1, -2)
        end
        return l
      end
      if (done or not bytes) and pos <= #buf then
        local l = buf:sub(pos)
        buf, pos = "", 1
        return l
      end
      if done then
        return nil
      end
      local d = get()
      if d == nil then
        done = true
      elseif bytes then
        buf, pos = buf:sub(pos)..d, 1
      else
        buf, pos = N.to_str(d), 1
      end
    end
  end
  return N.stream(function()
    while true do
      local l = nextline()
      if l == nil then
        return nil
      end
      if not (skipempty and l == "") then
        return l
      end
    end
  end, function()
    N.close(inp)
  end)
end
def("lines", {ins="any", flags={["skip-empty"]={short="s"}}, out="stream"}, function(S, inp, a, f)
  return lines_iter(inp, f["skip-empty"])
end)
local function pattern_re(pat)
  local names, o = {}, {"^"}
  local p = 1
  while true do
    local i, e, nm = pat:find("{([%w_]*)}", p)
    if not i then
      o[#o + 1] = (pat:sub(p):gsub("[%^%$%(%)%.%[%]%*%+%?{}|\\]", "\\%0"))
      break
    end
    o[#o + 1] = (pat:sub(p, i - 1):gsub("[%^%$%(%)%.%[%]%*%+%?{}|\\]", "\\%0"))
    names[#names + 1] = nm
    o[#o + 1] = "(.*?)"
    p = e + 1
  end
  o[#o + 1] = "$"
  return concat(o), names
end
def("parse", {ins="any", pos={"any"}, flags={regex={short="r"}}, out="list"}, function(S, inp, a, f)
  local pat = needstr(a[1])
  local re, names
  if f.regex then
    re = N.reg(pat)
  else
    local p, n = pattern_re(pat)
    re = N.reg(p)
    names = n
  end
  local function cols(i)
    local c = {}
    if names then
      for j, n in ipairs(names) do
        c[j] = n ~= "" and n or ("capture"..(j - 1))
      end
    else
      local byidx = {}
      for n, idx in pairs(re.names) do
        byidx[idx] = n
      end
      for j = 1, re.ncap do
        c[j] = byidx[j] or ("capture"..(j - 1))
      end
    end
    return c
  end
  local c = cols()
  local function one(s, o)
    if type(s) ~= "string" then
      throw("parse: expected string input")
    end
    rematch(re, s, function(i, e, caps)
      local r = rec()
      for j = 1, #c do
        rset(r, c[j], caps[j * 2 - 1] and s:sub(caps[j * 2 - 1], caps[j * 2] - 1) or (f.regex and NULL or ""))
      end
      o[#o + 1] = r
    end)
    return o
  end
  if isstream(inp) then
    return batches(inp, function(s)
      return one(s, list())
    end)
  end
  local v, o = val(inp), list()
  if islist(v) then
    for i = 1, #v do
      one(v[i], o)
    end
  else
    one(v, o)
  end
  return o
end)

return {
  lower = lower
}
