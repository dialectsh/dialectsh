-- SPDX-License-Identifier: MIT
-- rt/vformats.lua: nu data formats. Loaded by rt/vcmds.lua.
local H = R.need("vcommon")
local N, NULL, throw, fail, list, rec = H.N, H.NULL, H.throw, H.fail, H.list, H.rec
local rset, concat, def, VT, cachedVT, badinput = H.rset, H.concat, H.def, H.VT, H.cachedVT, H.badinput
local needint, needstr, isrec, isstream, islist, val = H.needint, H.needstr, H.isrec, H.isstream, H.islist, H.val
local needpos = R.need("vslice").needpos

-- formats ----------------------------------------------------------------------------------------------------------------------
local function csvq(s, sep)
  if s:find('[\n\r"]') or s:find(sep, 1, true) then
    return '"'..s:gsub('"', '""')..'"'
  end
  return s
end
local function csvheader(ks, sep)
  local h = {}
  for j, k in ipairs(ks) do
    h[j] = csvq(k, sep)
  end
  return #ks == 0 and '""' or concat(h, sep)
end
local function csvrow(row, ks, sep)
  local c = {}
  for j, k in ipairs(ks) do
    local x = row.v[k]
    -- nu refuses a nested list or record cell
    if type(x) == "table" and (x.t == "list" or x.t == "rec" or x.t == "stream") then
      throw("Can't convert to string.", {{"help", "the cell '"..k.."' holds a "..N.typeof(x)}})
    end
    c[j] = x == nil and "" or csvq(N.to_str(x), sep)
  end
  -- One empty field is quoted so the row survives a round trip.
  return (#ks <= 1 and (c[1] or "") == "") and '""' or concat(c, sep)
end
local function tocsv(v, sep, noheaders)
  v = N.collect(val(v))
  if isrec(v) then
    v = list{v}
  end
  if not islist(v) or (#v > 0 and not isrec(v[1])) then
    throw("Command does not support "..N.describe(v).." input.")
  end
  local o = {}
  local ks = {}
  local seen = {}
  for i = 1, #v do
    if not isrec(v[i]) then
      badinput(v[i], "record or table")
    end
    for _, k in ipairs(v[i].k) do
      if not seen[k] then
        seen[k] = true
        ks[#ks + 1] = k
      end
    end
  end
  if not noheaders then
    o[1] = csvheader(ks, sep)
  end
  for i = 1, #v do
    o[#o + 1] = csvrow(v[i], ks, sep)
  end
  return concat(o, "\n")..(#o > 0 and "\n" or "")
end
local function tocsv2(inp, sep, noheaders)
  if not isstream(inp) then
    local VT_ = cachedVT()
    return N.bstr(VT_ and VT_.stored(inp) and VT_.tocsv(inp, sep, noheaders, csvq) or tocsv(inp, sep, noheaders))
  end
  -- Use the declared columns when available. Otherwise the first row fixes the header.
  local nx, close = N.iter(inp)
  local ks, seen, pending = inp.ts and inp.ts.schema.cols
  return N.bstream(N.stream(function()
    if not ks then
      pending = nx()
      if pending == nil then
        return nil
      end
      if not isrec(pending) then
        badinput(pending, "record or table")
      end
      ks, seen = pending.k, {}
      for _, k in ipairs(ks) do
        seen[k] = true
      end
    end
    if not noheaders then
      noheaders = true
      return csvheader(ks, sep).."\n"
    end
    local row = pending or nx()
    pending = nil
    if row == nil then
      return nil
    end
    if not isrec(row) then
      badinput(row, "record or table")
    end
    if seen then
      for _, k in ipairs(row.k) do
        if not seen[k] then
          throw("Streamed CSV schema changed: new column '"..k.."' appeared after output started.", {{"help", "Use collect before formatting rows with different columns."}})
        end
      end
    end
    return csvrow(row, ks, sep).."\n"
  end, close))
end
local function csvsep(v, decode)
  if N.isnull(v) then
    return ","
  end
  local sep = needstr(v)
  if decode and sep:match("^%x%x%x%x$") then
    sep = utf8.char(tonumber(sep, 16))
  end
  if #sep ~= 1 then
    fail("nu::shell::type_mismatch", "Type mismatch.", "use a single-byte CSV separator")
  end
  return sep
end
def("to csv", {ins="stream", flags={noheaders={short="n"}, separator={short="s", val="any"}}, out="value"}, function(S, inp, a, f)
  return tocsv2(inp, csvsep(f.separator), f.noheaders)
end)
def("to tsv", {ins="stream", flags={noheaders={short="n"}}, out="value"}, function(S, inp, a, f)
  return tocsv2(inp, "\t", f.noheaders)
end)
local function infer(s)
  local n = s:match("^-?%d+$") and math.tointeger(tonumber(s))
  if n then
    return n
  end
  local ip, fr, ex = s:match("^(-?%d+)(%.?%d*)(.*)$")
  if ip and ((ex == "" and #fr > 1) or (ex:find("^[eE][+-]?%d+$"))) then
    return tonumber(s) + 0.0
  end
  if s:match("^[-+]?%d+$") then
    return tonumber(s) + 0.0
  end
  local l = s:lower():gsub("^%+", "")
  if l == "nan" or l == "-nan" then
    return 0.0 / 0.0
  elseif l == "inf" or l == "infinity" then
    return math.huge
  elseif l == "-inf" or l == "-infinity" then
    return -math.huge
  end
  return s
end
local CSVCOLS, CSVLINE = 2000, 1 << 26
local function fromcsv(s, sep, noheaders, noinfer)
  local rows_, row, field, i, n = {}, {}, {}, 1, #s
  local inq, any = false, false
  -- untrusted: the store's caps (spec/16 §15), so a header quirk does not pass them
  local cap, start = vp.untrusted(), 1
  local function endrow(e)
    -- Blank physical lines have no fields. An explicitly quoted empty field still counts.
    if e == start or e == start + 1 and s:byte(start) == 13 then
      row = {}
      start = e + 1
      return
    end
    if cap then
      if e - start > CSVLINE then
        throw("line " .. (#rows_ + 1) .. " is longer than " .. CSVLINE .. " bytes")
      end
      if #row > CSVCOLS then
        throw("a table has at most " .. CSVCOLS .. " columns, not " .. #row)
      end
    end
    rows_[#rows_ + 1] = row
    row = {}
    start = e + 1
  end
  local function endfield()
    row[#row + 1] = concat(field)
    field = {}
  end
  while i <= n do
    local c = s:sub(i, i)
    if inq then
      if c == '"' then
        if s:sub(i + 1, i + 1) == '"' then
          field[#field + 1] = '"'
          i = i + 1
        else
          inq = false
        end
      else
        field[#field + 1] = c
      end
    elseif c == '"' and #field == 0 then
      inq = true
    elseif c == sep then
      endfield()
    elseif c == "\n" then
      endfield()
      endrow(i)
    elseif c == "\r" and s:sub(i + 1, i + 1) == "\n" then
    else
      field[#field + 1] = c
    end
    i = i + 1
    if cap and i - start > CSVLINE + 1 then
      throw("line " .. (#rows_ + 1) .. " is longer than " .. CSVLINE .. " bytes")
    end
  end
  if start <= n then
    endfield()
    endrow(n + 1)
  end
  local o = list()
  if #rows_ == 0 then
    return o
  end
  local hdr
  if noheaders then
    hdr = {}
    for j = 1, #rows_[1] do
      hdr[j] = "column"..(j - 1)
    end
  else
    hdr = rows_[1]
  end
  for r = noheaders and 1 or 2, #rows_ do
    if #rows_[r] ~= #hdr then
      fail("nu::shell::delimiter_error", "Delimiter error", "CSV record "..r.." has "..#rows_[r].." fields, expected "..#hdr)
    end
    local rr = rec()
    for j, h in ipairs(hdr) do
      local x = rows_[r][j]
      rset(rr, h, noinfer and x or infer(x))
    end
    o[#o + 1] = rr
  end
  return o
end
-- nu's reader (the csv crate) also ends a record at a lone CR: outside quotes it becomes LF here
local function lonecr(s)
  if not utf8.len(s) then
    fail("nu::shell::delimiter_error", "Delimiter error", "invalid UTF-8 in delimited text")
  end
  if not s:find("\r[^\n]") and s:sub(-1) ~= "\r" then
    return s
  end
  local o, i, n, inq = {}, 1, #s, false
  while i <= n do
    local j = s:find('[\r"]', i)
    if not j then
      o[#o + 1] = s:sub(i)
      break
    end
    o[#o + 1] = s:sub(i, j - 1)
    local c = s:sub(j, j)
    if c == '"' then
      inq = not inq
      o[#o + 1] = c
    elseif inq or s:sub(j + 1, j + 1) == "\n" then
      o[#o + 1] = c
    else
      o[#o + 1] = "\n"
    end
    i = j + 1
  end
  return concat(o)
end
def("from csv", {ins="value", flags={noheaders={short="n"}, separator={short="s", val="any"}, ["no-infer"]={}}, out="list"}, function(S, inp, a, f)
  local s = val(inp)
  if type(s) == "table" and s.t == "bin" then
    s = s.s
  end
  if type(s) ~= "string" then
    throw("from csv: expected a string")
  end
  s = lonecr(s)
  local sep = csvsep(f.separator, true)
  return VT().fromcsv(s, sep, f.noheaders, f["no-infer"]) or fromcsv(s, sep, f.noheaders, f["no-infer"])
end)
def("from tsv", {ins="value", flags={noheaders={short="n"}, ["no-infer"]={}}, out="list"}, function(S, inp, a, f)
  local s = val(inp)
  if type(s) ~= "string" then
    throw("from tsv: expected a string")
  end
  s = lonecr(s)
  return VT().fromcsv(s, "\t", f.noheaders, f["no-infer"]) or fromcsv(s, "\t", f.noheaders, f["no-infer"])
end)
-- JSON parser. strict (from json --strict) takes RFC 8259 JSON only, with serde's EOF messages.
-- Otherwise it also takes nu's relaxed forms: #, // and /* */ comments, trailing commas,
-- a newline instead of a comma, unquoted keys, and one bare top-level line as a string.
local JSONESC = {n="\n", t="\t", r="\r", b="\b", f="\f", ['"']='"', ["\\"]="\\", ["/"]="/"}
local function fromjson(s, strict)
  local _, at = utf8.len(s)
  if at then
    fail("nu::parser::non_utf8_custom", "Non-UTF8 string", "invalid utf-8 sequence of 1 bytes from index "..(at - 1), "see `decode` for handling character sets other than UTF-8")
  end
  if s:sub(1, 3) == "\u{FEFF}" then
    s = s:sub(4)
  end
  local i, n = 1, #s
  local function bad()
    throw("Error while parsing JSON text")
  end
  local function eof(what)
    if not strict then
      bad()
    end
    local line, col = 1, n
    for p in s:gmatch("()\n") do
      line = line + 1
      col = n - p
    end
    throw("Can't convert to structured json data (EOF while parsing "..what.." at line "..line.." column "..col..").")
  end
  local function ws()
    while true do
      i = s:find("[^ \t\r\n]", i) or n + 1
      if strict then
        return
      end
      local c2 = s:sub(i, i + 1)
      if c2:sub(1, 1) == "#" or c2 == "//" then
        i = (s:find("\n", i, true) or n) + 1
      elseif c2 == "/*" then
        local e = s:find("*/", i + 2, true)
        if not e then
          bad()
        end
        i = e + 2
      else
        return
      end
    end
  end
  local function hex4(p)
    local h = s:sub(p, p + 3)
    return h:match("^%x%x%x%x$") and tonumber(h, 16)
  end
  local stop = strict and '[\0-\31"\\]' or '["\\]'
  local function str()
    i = i + 1
    local o = {}
    while true do
      local e = s:find(stop, i)
      if not e then
        eof("a string")
      end
      if e > i then
        o[#o + 1] = s:sub(i, e - 1)
      end
      i = e
      local c = s:sub(i, i)
      if c == '"' then
        i = i + 1
        break
      end
      if c ~= "\\" then
        bad()
      end
      local d = s:sub(i + 1, i + 1)
      if JSONESC[d] then
        o[#o + 1] = JSONESC[d]
        i = i + 2
      elseif d == "u" then
        local cp = hex4(i + 2)
        if not cp then
          bad()
        end
        i = i + 6
        if cp >= 0xD800 and cp < 0xDC00 then
          local lo = s:sub(i, i + 1) == "\\u" and hex4(i + 2)
          if not lo or lo < 0xDC00 or lo > 0xDFFF then
            bad()
          end
          cp = 0x10000 + (cp - 0xD800) * 1024 + (lo - 0xDC00)
          i = i + 6
        elseif cp >= 0xDC00 and cp < 0xE000 then
          bad()
        end
        o[#o + 1] = utf8.char(cp)
      elseif d == "" then
        eof("a string")
      else
        bad()
      end
    end
    return concat(o)
  end
  local function digits()
    if not s:sub(i, i):match("^%d") then
      if i > n then
        eof("a value")
      end
      bad()
    end
    i = s:find("%D", i) or n + 1
  end
  local function num()
    local j = i
    if s:sub(i, i) == "-" then
      i = i + 1
    end
    if s:sub(i, i) == "0" then
      i = i + 1
    else
      digits()
    end
    local fl = false
    if s:sub(i, i) == "." then
      fl = true
      i = i + 1
      digits()
    end
    local e = s:sub(i, i)
    if e == "e" or e == "E" then
      fl = true
      i = i + 1
      if s:sub(i, i) == "+" or s:sub(i, i) == "-" then
        i = i + 1
      end
      digits()
    end
    local t = s:sub(j, i - 1)
    if not fl then
      if t == "-0" and strict then
        return -0.0
      end
      return math.tointeger(tonumber(t)) or tonumber(t) + 0.0
    end
    local v = tonumber(t) + 0.0
    if strict and (v == math.huge or v == -math.huge) then
      bad()
    end
    return v
  end
  local function lit(w, v)
    if s:sub(i, i + #w - 1) == w then
      i = i + #w
      return v
    end
    if i + #w - 1 > n and w:sub(1, n - i + 1) == s:sub(i) then
      eof("a value")
    end
    bad()
  end
  local function key()
    local c = s:sub(i, i)
    if c == '"' then
      return str()
    end
    if c == "" then
      eof("an object")
    end
    if strict then
      bad()
    end
    local k = s:match('^[^%s:,{}%[%]"]+', i)
    if not k then
      bad()
    end
    i = i + #k
    return k
  end
  -- after an item: true when the container closes here
  local function sep(close, what)
    local j = i
    ws()
    local d = s:sub(i, i)
    if d == "" then
      eof(what)
    end
    if d == close then
      i = i + 1
      return true
    end
    if d == "," then
      i = i + 1
      ws()
      if not strict and s:sub(i, i) == close then
        i = i + 1
        return true
      end
      return false
    end
    local nl = s:find("\n", j, true)
    if not strict and nl and nl < i then
      return false
    end
    bad()
  end
  local value
  function value()
    ws()
    local c = s:sub(i, i)
    if c == "{" then
      i = i + 1
      local r = rec()
      ws()
      if s:sub(i, i) == "}" then
        i = i + 1
        return r
      end
      repeat
        ws()
        local k = key()
        ws()
        local d = s:sub(i, i)
        if d == "" then
          eof("an object")
        elseif d ~= ":" then
          bad()
        end
        i = i + 1
        rset(r, k, value())
      until sep("}", "an object")
      return r
    elseif c == "[" then
      i = i + 1
      local l = list()
      ws()
      if s:sub(i, i) == "]" then
        i = i + 1
        return l
      end
      repeat
        l[#l + 1] = value()
      until sep("]", "a list")
      return l
    elseif c == '"' then
      return str()
    elseif c == "t" then
      return lit("true", true)
    elseif c == "f" then
      return lit("false", false)
    elseif c == "n" then
      return lit("null", NULL)
    elseif c == "-" or c:match("^%d") then
      return num()
    elseif c == "" then
      eof("a value")
    end
    bad()
  end
  local function whole()
    i = 1
    local v = value()
    ws()
    if i <= n then
      bad()
    end
    return v
  end
  if s == "" then
    return NULL
  end
  if strict then
    return whole()
  end
  local first = s:match("^[ \t\r\n]*(.?.?.?)")
  if first == "'''" then
    throw("unsupported: from json: ''' multiline strings")
  end
  local c = first:sub(1, 1)
  if c == "{" or c == "[" or c == '"' then
    return whole()
  end
  local ok, v = pcall(whole)
  if ok then
    return v
  end
  if type(v) ~= "table" or v.k ~= "err" or v.unsup then
    error(v, 0)
  end
  -- a bare scalar that is not JSON is a string; with a comment or more lines we cannot tell
  local t = (s:match("^.*[^ \t\r\n]") or ""):gsub("^[ \t\r\n]+", "")
  if t == "" then
    throw("Error while parsing JSON text")
  end
  if not t:find("[\n#]") and not t:find("/[/*]") then
    return t
  end
  throw("unsupported: from json: a bare value that is not JSON")
end
N.fromjson = fromjson
def("from json", {ins="value", flags={strict={short="s"}, objects={short="o"}}, out="value"}, function(S, inp, a, f)
  local s = val(inp)
  if type(s) == "table" and s.t == "bin" then
    s = s.s
  end
  if type(s) ~= "string" then
    throw("from json: expected a string")
  end
  if s:sub(1, 3) == "\239\187\191" then
    s = s:sub(4)
  end
  if f.objects then
    -- --objects: JSON lines, one value a line, blank lines skipped; a list
    local o = list()
    for l in s:gmatch("[^\n]+") do
      if l:find("%S") then
        o[#o + 1] = fromjson(l, f.strict)
      end
    end
    return o
  end
  return fromjson(s, f.strict)
end)
-- NUON parser (the subset that to nuon produces plus plain literals)
-- the escapes of a double-quoted nu string (nu/lex.lua ESC); \u{...} and \uXXXX are read apart
local NUONESC = {['"']='"', ["'"]="'", ["\\"]="\\", ["/"]="/", ["("]="(", [")"]=")", ["{"]="{", ["}"]="}", ["$"]="$",
  ["^"]="^", ["#"]="#", ["|"]="|", ["~"]="~", [" "]=" ", a="\a", b="\b", e="\27", f="\f", n="\n", r="\r", t="\t", ["0"]="\0"}
local function fromnuon(s)
  local P = R.pure("units")
  local i, n = 1, #s
  local function ws()
    i = s:find("[^ \t\r\n]", i) or n + 1
  end
  local function bad(m)
    throw("nuon: "..(m or "parse error").." at "..i)
  end
  local value
  local function qstr()
    local q = s:sub(i, i)
    i = i + 1
    local o = {}
    while true do
      local c = s:sub(i, i)
      if c == "" then
        bad("unterminated string")
      end
      if c == q then
        i = i + 1
        break
      end
      if c == "\\" and q == '"' then
        local d = s:sub(i + 1, i + 1)
        if d == "u" then
          local hx, e = s:match("^{(%x+)}()", i + 2)
          if not hx then
            hx, e = s:match("^(%x%x%x%x)()", i + 2)
          end
          local cp = hx and #hx <= 6 and tonumber(hx, 16)
          if not cp or cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF) then
            bad("invalid unicode escape")
          end
          o[#o + 1] = utf8.char(cp)
          i = e
        else
          local m = NUONESC[d]
          if not m then
            bad("invalid escape \\"..d)
          end
          o[#o + 1] = m
          i = i + 2
        end
      else
        o[#o + 1] = c
        i = i + 1
      end
    end
    return concat(o)
  end
  local function bare()
    local t = s:match("^[^%s,:%[%]{}]+", i)
    if not t then
      bad()
    end
    i = i + #t
    return t
  end
  -- an int as nu writes one: a sign, 0x/0o/0b, underscores anywhere; past i64 it is an error
  local function int(t)
    local sg, body = t:match("^([+-]?)([%w_]+)$")
    if not sg or not body:find("^[_%d]") then
      return nil
    end
    local radix, d = 10, body
    local p = body:match("^_*0([xob])")
    if p then
      radix, d = ({x=16, o=8, b=2})[p], body:gsub("^_*0[xob]", "")
    end
    d = d:gsub("_", "")
    if d == "" or not d:find(({[2]="^[01]+$", [8]="^[0-7]+$", [10]="^%d+$", [16]="^%x+$"})[radix]) then
      return nil
    end
    local v, lim = 0, sg == "-" and math.mininteger or math.maxinteger
    for k = 1, #d do
      local x = tonumber(d:sub(k, k), 16)
      if sg == "-" then
        if v < (lim + x) // radix then
          bad("integer too large")
        end
        v = v * radix - x
      else
        if v > (lim - x) // radix then
          bad("integer too large")
        end
        v = v * radix + x
      end
    end
    return v
  end
  local function scalar(t)
    if t == "true" then
      return true
    elseif t == "false" then
      return false
    elseif t == "null" then
      return NULL
    end
    local iv = int(t)
    if iv then
      return iv
    end
    local ft = t:find("^[+-]?_*%d") and t:gsub("_", "")
    if ft and (ft:match("^[+-]?%d+%.%d*$") or ft:match("^[+-]?%d+%f[%D]%.?%d*[eE][+-]?%d+$")) then
      return tonumber(ft) + 0.0
    end
    -- unit literals as nu writes them (10mb, 1.5gib, 5min)
    local num, unit = t:match("^(-?%d+%f[%D]%.?%d*)([%aµ]+)$")
    if num then
      local d, z = P.UNITS[unit == "µs" and "us" or unit], P.SIZES[unit:lower()]
      local m = d or z
      if m then
        local x = tonumber(num) * m
        x = math.tointeger(x) or math.floor(x)
        return (d and N.dur or N.fs)(x)
      end
    end
    -- date literals (2000-01-01, 2000-01-01T01:02:03.5, with Z or an offset): UTC when they have no offset
    if t:match("^%d%d%d%d%-%d%d%-%d%d$") or t:match("^%d%d%d%d%-%d%d%-%d%d[Tt]%d%d:%d%d:%d%d%.?%d*$")
      or t:match("^%d%d%d%d%-%d%d%-%d%d[Tt]%d%d:%d%d:%d%d%.?%d*[Zz]$") or t:match("^%d%d%d%d%-%d%d%-%d%d[Tt]%d%d:%d%d:%d%d%.?%d*[+-]%d%d:%d%d$") then
      local y, mo, d, h, mi, sc = t:match("^(%d+)%-(%d+)%-(%d+)[Tt]?(%d*):?(%d*):?(%d*)")
      y, mo, d = tonumber(y), tonumber(mo), tonumber(d)
      local dim = ({31, (y % 4 == 0 and y % 100 ~= 0 or y % 400 == 0) and 29 or 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31})[mo]
      if not dim or d < 1 or d > dim or (tonumber(h) or 0) > 23 or (tonumber(mi) or 0) > 59 or (tonumber(sc) or 0) > 60 then
        bad("invalid date")
      end
      local ok, dt = pcall(N.parsedate, t)
      if ok then
        return dt
      end
    end
    local a, b, c = t:match("^(-?%d+)%.%.(<?)(-?%d*)$")
    if a then
      return {t="range", from=math.tointeger(tonumber(a)), to=c ~= "" and math.tointeger(tonumber(c)) or nil, excl=b == "<"}
    end
    local a2, nx, b2, c2 = t:match("^(-?%d+)%.%.(-?%d+)%.%.(<?)(-?%d*)$")
    if a2 then
      return {t="range", from=math.tointeger(tonumber(a2)), step=math.tointeger(tonumber(nx)), to=c2 ~= "" and math.tointeger(tonumber(c2)) or nil, excl=b2 == "<"}
    end
    return t
  end
  function value()
    ws()
    local c = s:sub(i, i)
    if c == "[" then
      i = i + 1
      ws()
      if s:sub(i, i) == "[" then
        -- maybe table
        local save = i
        i = i + 1
        local hdr = {}
        ws()
        local ok = true
        -- a header holds names only; anything else (a nested list) makes it a list
        while s:sub(i, i) ~= "]" do
          ws()
          local ch = s:sub(i, i)
          if ch ~= '"' and ch ~= "'" and not s:find("^[^%s,:%[%]{};]", i) then
            ok = false
            break
          end
          local k = (ch == '"' or ch == "'") and qstr() or bare()
          hdr[#hdr + 1] = k
          ws()
          if s:sub(i, i) == "," then
            i = i + 1
          end
          ws()
          if i > n then
            bad()
          end
        end
        if ok then
          i = i + 1
          ws()
        end
        if ok and s:sub(i, i) == ";" then
          local seen = {}
          for _, k in ipairs(hdr) do
            if seen[k] then
              bad("column defined twice: "..k)
            end
            seen[k] = true
          end
          i = i + 1
          local l = list()
          ws()
          while s:sub(i, i) ~= "]" do
            if s:sub(i, i) ~= "[" then
              bad()
            end
            i = i + 1
            local r = rec()
            local j = 0
            ws()
            while s:sub(i, i) ~= "]" do
              j = j + 1
              rset(r, hdr[j] or bad("too many cells"), value())
              ws()
              if s:sub(i, i) == "," then
                i = i + 1
              end
              ws()
            end
            if j < #hdr then
              bad("missing columns")
            end
            i = i + 1
            l[#l + 1] = r
            ws()
            if s:sub(i, i) == "," then
              i = i + 1
            end
            ws()
          end
          if #l == 0 then
            bad("a table needs a row")
          end
          i = i + 1
          return l
        end
        i = save
      end
      local l = list()
      ws()
      while s:sub(i, i) ~= "]" do
        if i > n then
          bad()
        end
        l[#l + 1] = value()
        ws()
        if s:sub(i, i) == "," then
          i = i + 1
        end
        ws()
      end
      i = i + 1
      return l
    elseif c == "{" then
      i = i + 1
      local r = rec()
      ws()
      while s:sub(i, i) ~= "}" do
        if i > n then
          bad()
        end
        local k = (s:sub(i, i) == '"' or s:sub(i, i) == "'") and qstr() or bare()
        ws()
        if s:sub(i, i) ~= ":" then
          bad("expected :")
        end
        i = i + 1
        if r.v[k] ~= nil then
          bad("column defined twice: "..k)
        end
        rset(r, k, value())
        ws()
        if s:sub(i, i) == "," then
          i = i + 1
        end
        ws()
      end
      i = i + 1
      return r
    elseif c == '"' or c == "'" then
      return qstr()
    elseif s:find("^0[xob]%[", i) then
      -- binary: digits (blanks and commas between), padded with zeros on the left to whole bytes
      local radix, per = ({x=16, o=8, b=2})[s:sub(i + 1, i + 1)], ({x=2, o=3, b=8})[s:sub(i + 1, i + 1)]
      local e = s:find("]", i, true)
      if not e then
        bad()
      end
      local d = s:sub(i + 3, e - 1):gsub("[%s,]", "")
      if d ~= "" and not d:find(({[2]="^[01]+$", [8]="^[0-7]+$", [16]="^%x+$"})[radix]) then
        bad("invalid binary literal")
      end
      d = ("0"):rep((per - #d % per) % per)..d
      local o = {}
      for k = 1, #d, per do
        local v = tonumber(d:sub(k, k + per - 1), radix)
        if v > 255 then
          bad("invalid binary literal")
        end
        o[#o + 1] = string.char(v)
      end
      i = e + 1
      return N.bin(concat(o))
    else
      local t = s:match("^%d%d%d%d%-%d%d%-%d%d[Tt]%d%d:%d%d:%d%d[^%s,%[%]{}]*", i)
      if t then
        i = i + #t
        return scalar(t)
      end
      return scalar(bare())
    end
  end
  ws()
  if i > n then
    return NULL
  end
  local q0 = s:sub(i, i)
  local v = value()
  ws()
  if i <= n then
    bad("trailing characters")
  end
  -- a bare word is a string inside a list or record only
  if type(v) == "string" and q0 ~= '"' and q0 ~= "'" then
    bad("bare word")
  end
  return v
end
N.fromnuon = fromnuon
def("from toml", {ins="value", out="value"}, function(S, inp)
  local s = val(inp)
  if type(s) ~= "string" then
    throw("from toml: expected a string, got "..N.typeof(s))
  end
  return R.need("toml").parse(s, S)
end)
def("to toml", {ins="value", out="value"}, function(S, inp)
  return R.need("toml").write(val(inp))
end)
def("from yaml", {ins="value", out="value"}, function(S, inp)
  local s = val(inp)
  if type(s) ~= "string" then
    throw("from yaml: expected a string, got "..N.typeof(s))
  end
  return R.need("yaml").parse(s)
end)
def("to yaml", {ins="any", out="value"}, function(S, inp)
  return R.need("yaml").write(val(inp))
end)
def("from nuon", {ins="value", out="value"}, function(S, inp)
  local s = val(inp)
  if type(s) ~= "string" then
    throw("from nuon: expected a string")
  end
  return fromnuon(s)
end)
def("to json", {ins="any", flags={raw={short="r"}, indent={short="i", val="any"}, tabs={short="t", val="any"}}, out="value"}, function(S, inp, a, f)
  if f.tabs then
    throw("unsupported: to json --tabs")
  end
  local indent
  if not N.isnull(f.indent) then
    indent = needpos(needint(f.indent))
  end
  return N.to_json(val(inp), f.raw, indent)
end)
def("to nuon", {ins="any", flags={raw={short="r"}, indent={short="i", val="any"}, tabs={short="t", val="any"}}, out="value"}, function(S, inp, a, f)
  if f.indent or f.tabs then
    throw("unsupported: to nuon --indent/--tabs")
  end
  local v = val(inp)
  if type(v) == "string" then
    return '"'..v:gsub('[\\"]', "\\%0"):gsub("\0", "\\0")..'"'
  end
  return f.raw and N.to_nuon_raw(v) or N.to_nuon(v)
end)
def("to text", {ins="any", out="value"}, function(S, inp)
  if type(inp) == "table" and inp.t == "range" then
    inp = inp.to == nil and N.stream(N.iter(inp)) or N.collect(inp)
  end
  if isstream(inp) then
    return N.bstream(N.map(inp, function(x)
      return (isrec(x) and N.to_nuon(x) or N.to_str(x)).."\n"
    end))
  end
  local v = val(inp)
  local function item(x)
    if isrec(x) then
      local o = {}
      for i, k in ipairs(x.k) do
        o[i] = k..": "..N.to_str(x.v[k])
      end
      return concat(o, ", ")
    end
    return N.to_str(x)
  end
  if islist(v) then
    local o = {}
    for i = 1, #v do
      o[i] = item(v[i])
    end
    return concat(o, "\n").."\n"
  end
  if isrec(v) then
    local o = {}
    for i, k in ipairs(v.k) do
      o[i] = k..": "..N.to_str(v.v[k])
    end
    return concat(o, "\n").."\n"
  end
  return N.to_str(v)
end)

return {
  fromjson = fromjson, fromnuon = fromnuon, tocsv = tocsv
}
