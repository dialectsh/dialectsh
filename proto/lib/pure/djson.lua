-- SPDX-License-Identifier: MIT
-- pure/djson.lua: JSON (v.toJson(), s.parseJson(), JSON Lines, ParseFailure) and CSV (s.parseCsv(), s.parseCsvRows(),
-- l.toCsv()) of dialectsh script. A part of lib/rt/dshcore.lua, which loads it at once, where this code was
-- (part("djson", I)); I holds the locals of dshcore.lua it uses. Returns tojson.
return function(M, I)
local type, select, tostring, getmetatable, setmetatable, rawequal, rawget, concat, mtype, fmt = type, select, tostring, getmetatable, setmetatable, rawequal, rawget, table.concat, math.type, string.format
local host, NT, OBJ, LIST, MAP, RANGE, THROWN, BOX, LM, MMETH, SM = I.host, I.NT, I.OBJ, I.LIST, I.MAP, I.RANGE, I.THROWN, I.BOX, I.LM, I.MMETH, I.SM
local fail, isint, isnum, israt, kind, numstr, str, room, MAXSTR = I.fail, I.isint, I.isnum, I.israt, I.kind, I.numstr, I.str, I.room, I.MAXSTR
local newlist, newmap, put, tolist = I.newlist, I.newmap, I.put, I.tolist
-- JSON: v.toJson(), s.parseJson()
local JT
local function jkind(v)
  local t, m = type(v), getmetatable(v)
  if v == nil then
    return "null"
  elseif t == "boolean" then
    return "bool"
  elseif t == "string" then
    return "string"
  end
  if t == "number" or getmetatable(v) == BOX then
    if mtype(v) == "float" and v == v and v ~= math.huge and v ~= -math.huge then return "raw", numstr(v) end
    -- the text dsh shows: the shortest that reads back
    if not israt(v) then return "number" end
    if not M.finite(v) then
      error({m = numstr(v) .. " has no decimal form; round it: x.decimal(n), or x.toDouble()"}, 0)
    end
    return "raw", numstr(v)
  end
  if m == LIST and v.dup and v.n > 0 then error({m = M.dupcol(v.dup, "toJson()")}, 0) end
  if m == LIST or m == RANGE then
    local l = tolist(v)
    return "list", l.n, function(i) return l[i] end
  end
  if m == MAP then
    local ks, orig = {}, {}
    for i, k in ipairs(v.k) do
      local t = k
      if isnum(k) then
        if israt(k) and not M.finite(k) then
          error({m = "the key " .. numstr(k) .. " has no decimal form; round it: x.decimal(n)"}, 0)
        end
        t = str(k)
      elseif type(k) ~= "string" then
        t = str(k)
      end
      if orig[t] ~= nil then
        error(
          {
            m = "two keys become the JSON name \"" .. t .. "\" (" .. kind(orig[t]) .. " and " .. kind(k)
              .. "); a JSON object's names are text"
          },
          0
        )
      end
      ks[i] = t
      orig[t] = k
    end
    return "map", ks, function(t) return v.v[orig[t]] end
  end
  if m == THROWN then return jkind(v.value) end
  if m ~= nil and OBJ[m] and OBJ[m].jtext then return "raw", JT.quote(OBJ[m].jtext(v)) end
  error({m = kind(v) .. " cannot be JSON" .. (m ~= nil and OBJ[m] and OBJ[m].json or "")}, 0)
end
-- toJson(indent = n) (spec/16 §6.4): 0 to 8 spaces, Python's json.dumps(indent=n) layout
local function tojson(v, indent)
  JT = JT or host.json()
  if indent ~= nil and (not isint(indent) or indent < 0 or indent > 8) then
    fail("toJson: indent is 0 to 8 spaces, not " .. str(indent))
  end
  local ok, s
  if indent ~= nil then
    ok, s = pcall(JT.encodei, v, jkind, indent, MAXSTR)
  else
    ok, s = pcall(JT.encode, v, jkind, MAXSTR)
  end
  if not ok then fail("toJson: " .. tostring(type(s) == "table" and s.m or s)) end
  return s
end
-- an integer past dsh's 64 bits is an
-- error (as a literal is): as a Double it would be rounded, and two ids would be equal
-- a JSON number with a point or an exponent is the exact number its decimal text says, as a literal is (0.1 from JSON
-- equals the literal 0.1); one whose exact value does not fit is a Double only when the Double says the same digits
-- (1e300) or the Double is that whole number, else an error: it would be rounded; -0.0 stays the Double, for its sign
function M.dnorm(s)
  local ip, fr, ex = s:match("^[+-]?(%d*)%.?(%d*)[eE]?([+-]?%d*)")
  local d, e = ip .. fr, (tonumber(ex) or 0) - #fr
  -- (the trailing zeros counted from the end once: "^(.-)0*$" retries every run of zeros inside the digits)
  local z = d:match("^0*(.-)$")
  local n = 0
  while z:byte(#z - n) == 48 do
    n = n + 1
  end
  if n == #z then return "0", 0 end
  return z:sub(1, #z - n), e + n
end
local function jnum(n)
  if n:find("[.eE]") then
    local x = M.parse(n)
    if x and not (x == 0 and n:byte() == 45) then return x end
    local d = tonumber(n)
    if d == math.huge or d == -math.huge then
      return nil, "the number " .. n .. " is past the range of a Double (about 1.8e308); it would be Infinity"
    end
    local a, b = M.dnorm(n)
    if #a <= 17 and (d ~= 0 or a == "0") then return d end
    local c, e = M.dnorm(NT.shortest(d))
    if a ~= c or b ~= e then
      local f, g = M.dnorm(string.format("%.0f", d))
      if a == f and b == g then return d end
      return nil, "the number " .. n
        .. " cannot be kept exactly (dialectsh's numbers keep a numerator and a denominator of 64 bits each, a Double about 17 digits); as a Double it would be rounded to "
        .. numstr(d) .. "; quote it in the document to keep it as a string, or round it where the document is made"
    end
    return d
  end
  local i = tonumber(n)
  if mtype(i) == "integer" then return i end
  return nil, M.bigint(n, "json")
end
-- one wording for an integer of a document (JSON, YAML, TOML) past dsh's 64 bits; only the advice at the end is the
-- format's own (parked codec bug 5: the YAML error carried the JSON hint, TOML said only "integer out of range")
function M.bigint(n, fmt)
  local s = "the integer " .. n
    .. " does not fit in dialectsh's integers (64 bits, -9223372036854775808 to 9223372036854775807); as a Double it would be rounded"
  if fmt == "json" then
    return s
      .. [[. Best quote the id where the JSON is made; or quote it first: s.replace(re { ([:\[,]\s*)(-?\d{19,})(?=\s*[,\]}]) }) { it.groups[1] + "\"" + it.groups[2] + "\"" }]]
  end
  return s .. "; quote it in the " .. (fmt == "toml" and "TOML" or "YAML") .. " text to keep it as a string"
end
M.jnum = jnum
local MK = {
  num = jnum,
  list = function() return newlist() end,
  push = function(l, v)
    l.n = l.n + 1
    l[l.n] = v
  end,
  map = function()
    local m = newmap()
    m.data = true
    return m
  end,
  put = function(m, k, v) put(m, k, v) end,
  null = nil
}
-- bad input to a parser is a ParseFailure record (spec/16 §1): an Error with kind "parse" and its format, raised where
-- the parser finds it; other failures (memory, a bad argument) stay what they are
-- ParseFailure: format, docLine and docColumn (the place in the document, 1-based, null when unknown; the readers'
-- messages start "name: line L[, column C]: "), and path (the file, from f.readJson() and the other File readers)
function M.pfail(format, text, dline, dcol)
  local _, e = pcall(fail, text)
  if type(e) ~= "string" then error(e, 0) end
  if not dline then
    local l, c = text:match("^[%w]+: line (%d+), column (%d+):")
    dline, dcol = l or text:match("^[%w]+: line (%d+):"), c
  end
  local r = M.errval(e, "parse")
  r.cls = "ParseFailure"
  put(r, "format", format)
  put(r, "docLine", dline and math.tointeger(tonumber(dline)))
  put(r, "docColumn", dcol and math.tointeger(tonumber(dcol)))
  put(r, "path", nil)
  error(setmetatable({value = r}, THROWN), 0)
end
-- JSON Lines: one value per line (LF or CRLF), a last line end optional; an empty line is an error, as a value is
-- missing
-- (empty lines at the end of the text are not values: an editor's last newline)
function SM.parseJsonLines(s)
  JT = JT or host.json()
  local o, ln = newlist(), 0
  if s:sub(1, 3) == "\239\187\191" then s = s:sub(4) end
  -- Search once from the last non-space. Trying a suffix pattern at every blank line is quadratic.
  local tail = s:find("[\r\n]", s:match("^.*%S()") or 1)
  if tail then s = s:sub(1, tail - 1) .. "\n" end
  if s == "" or s == "\n" then return o end
  for l in (s:sub(-1) == "\n" and s or s .. "\n"):gmatch("([^\n]*)\n") do
    ln = ln + 1
    if l:sub(-1) == "\r" then l = l:sub(1, -2) end
    if l:find("^%s*$") then
      M.pfail("jsonl", "parseJsonLines: line " .. ln .. " is empty; JSON Lines has one value on each line", ln)
    end
    local ok, v = pcall(JT.decode, l, MK)
    if not ok then
      if type(v) == "table" and v.pos then
        M.pfail("jsonl", "parseJsonLines: line " .. ln .. ", column " .. v.pos .. ": " .. tostring(v.m))
      end
      fail("parseJsonLines: " .. tostring(type(v) == "table" and v.m or v))
    end
    o.n = o.n + 1
    o[o.n] = v
  end
  return o
end
function LM.toYaml(l, ...) return M.ext("ddoc").toYaml(l, ...) end
function LM.toYamlAll(l, ...) return M.ext("ddoc").toYamlAll(l, ...) end
function MMETH.toYaml(m, ...) return M.ext("ddoc").toYaml(m, ...) end
function MMETH.toToml(m, ...) return M.ext("ddoc").toToml(m, ...) end
function MMETH.toIni(m) return M.ext("ddoc").toIni(m) end
function LM.toJsonLines(l)
  local o, size = {}, 0
  for i = 1, l.n do
    local t = tojson(l[i])
    size = size + #t + 1
    room(size, "toJsonLines")
    o[i] = t
  end
  if l.n == 0 then return "" end
  return concat(o, "\n") .. "\n"
end
function SM.parseJson(s)
  JT = JT or host.json()
  if s:sub(1, 3) == "\239\187\191" then s = s:sub(4) end
  local ok, v = pcall(JT.decode, s, MK)
  if not ok then
    if type(v) == "table" and v.pos then
      -- A compact export can be one very long line. Count line ends once,
      -- without copying the prefix or searching for a last LF at every byte.
      local line, start = 1, 1
      while true do
        local nl = s:find("\n", start, true)
        if not nl or nl >= v.pos then break end
        line, start = line + 1, nl + 1
      end
      M.pfail("json", "parseJson: line " .. line .. ", column " .. (v.pos - start + 1) .. ": "
        .. tostring(v.m))
    end
    fail("parseJson: " .. tostring(type(v) == "table" and v.m or v))
  end
  return v
end
-- how many arguments each method takes, read from its definition in this file: a call with more is an error, not a
-- quiet drop (Kotlin's add(i, x) once lost x). A method with ... takes any number; an alias takes its original's
-- CSV: RFC 4180, strict. s.parseCsv(sep?) gives
-- rows keyed by the header (strict like SQL rows: a misspelled column is an error), s.parseCsvRows(sep?) lists of
-- fields; values stay text. l.toCsv(sep?) writes maps (header from the first) or lists, quoting where needed, LF ends.
-- the separator is given as it is, ";", or by name, sep = ";" (spec/10)
local function csvsep(sep, what)
  if getmetatable(sep) == M.NBOX then sep = sep.sep end
  if sep == nil then return "," end
  if type(sep) ~= "string" or #sep ~= 1 or sep:byte() > 127 or sep == '"' or sep == "\r" or sep == "\n" then
    fail(what .. ": the separator is one ASCII character, not a quote or a line end, like \";\"")
  end
  return sep
end
-- -> records (arrays of fields), the line each starts on; its failures are bad input (ParseFailure)
local function csvrecords(s, sep, what)
  if s:sub(1, 3) == "\239\187\191" then s = s:sub(4) end
  -- a UTF-8 BOM (Excel)
  -- Locate the last non-line-end in one pass, even with a long run of blank lines inside a quoted field.
  local e = s:match("^.*[^\r\n]()") or 1
  -- blank lines at the end are dropped (an export's), as the table readers do
  local tail = s:sub(e)
  if tail:find("\n.*\n") and not tail:gsub("\r\n", ""):find("\r") then s = s:sub(1, e - 1) .. "\n" end
  if s == "\n" or s == "\r\n" then s = "" end
  -- one final line end is dropped, also when it is all there is
  local recs, at, n = newlist(), {}, #s
  if n == 0 then return recs, at end
  local stop = "[" .. sep:gsub("%p", "%%%0") .. "\r\n]"
  local p, line, rec, recline, quoted = 1, 1, newlist(), 1, false
  local function fail(t) M.pfail("csv", t, recline) end
  while true do
    local field
    if s:byte(p) == 34 then
      -- a quoted field: "" is a quote; line ends inside are text
      local buf, q, first = {}, p + 1, line
      while true do
        local a = s:find('"', q, true)
        if not a then
          local prefix = first == recline and ": " or ": line " .. recline .. ": "
          fail(what .. prefix .. "the quoted field that starts on line " .. first .. " has no closing quote")
        end
        buf[#buf + 1] = s:sub(q, a - 1)
        if s:byte(a + 1) == 34 then
          buf[#buf + 1] = '"'
          q = a + 2
        else
          p = a + 1
          break
        end
      end
      quoted = true
      field = concat(buf)
      local _, nl = field:gsub("\n", "")
      line = line + nl
      local c = s:sub(p, p)
      if c ~= sep and c ~= "\n" and c ~= "\r" and c ~= "" then
        fail(what .. ": line " .. recline .. ": text after a closing quote; a quote inside a quoted field is doubled: \"\"")
      end
    else
      local a = s:find(stop, p) or n + 1
      field = s:sub(p, a - 1)
      p = a
      if field:find('"', 1, true) then
        fail(what .. ": line " .. recline .. ": a quote inside an unquoted field (" .. field
          .. "); quote the field and double the quote: \"5\"\" disk\"")
      end
    end
    rec.n = rec.n + 1
    rec[rec.n] = field
    local c = s:sub(p, p)
    if c == sep then
      p = p + 1
    else
      if c == "\r" then
        if s:byte(p + 1) ~= 10 then fail(what .. ": line " .. recline .. ": a CR that is not followed by LF") end
        p = p + 2
      elseif c == "\n" then
        p = p + 1
      end
      if rec.n == 1 and field == "" and not quoted then
        -- a blank line is no row (a row of one empty field is written "")
        fail(what .. ": line " .. recline .. " is blank; a row with one empty field is written \"\"")
      end
      recs.n = recs.n + 1
      recs[recs.n], at[recs.n] = rec, recline
      line = line + 1
      rec, recline, quoted = newlist(), line, false
      if p > n then break end
    end
  end
  return recs, at
end
function SM.parseCsvRows(s, sep)
  sep = csvsep(sep, "parseCsvRows")
  return (csvrecords(s, sep, "parseCsvRows"))
end
-- built as lists: no copy
function SM.parseCsv(s, sep)
  sep = csvsep(sep, "parseCsv")
  local recs, at = csvrecords(s, sep, "parseCsv")
  local o = newlist()
  local h = recs[1]
  if not h then return o end
  local seen = {}
  for j, name in ipairs(h) do
    if name == "" then
      M.pfail("csv", "parseCsv: header column " .. j .. " has no name; for a file without a header use parseCsvRows()", 1)
    end
    if seen[name] then
      M.pfail("csv", "parseCsv: the header names '" .. name .. "' twice (columns " .. seen[name] .. " and " .. j
        .. "); parseCsvRows() reads it by position", 1)
    end
    seen[name] = j
  end
  for i = 2, #recs do
    local r = recs[i]
    if #r ~= #h then
      M.pfail("csv", "parseCsv: line " .. at[i] .. " has " .. #r .. " field" .. (#r == 1 and "" or "s")
        .. ", the header " .. #h, at[i])
    end
    local m = newmap()
    for j, name in ipairs(h) do put(m, name, r[j]) end
    m.cols = true
    o.n = o.n + 1
    o[o.n] = m
  end
  return o
end
local function csvfield(v, sep)
  local t
  if v == nil then
    return ""
  elseif type(v) == "string" then
    t = v
  elseif type(v) == "boolean" then
    t = tostring(v)
  elseif isnum(v) then
    t = numstr(v)
    if mtype(v) == "float" and (v ~= v or v == math.huge or v == -math.huge) then
      fail("toCsv: " .. t .. " is not a number a reader can take")
    end
    if t:find("/", 1, true) then
      fail("toCsv: " .. t .. " has no decimal form; round it: x.decimal(n), or x.toDouble()")
    end
  else
    fail("toCsv: a field is text, a number, a Boolean or null, not " .. kind(v)
      .. (getmetatable(v) == LIST and "; join it first: joinToString(\" \")" or ""))
  end
  if t:find('[' .. sep:gsub("%p", "%%%0") .. '"\r\n]') or t:sub(1, 3) == "\239\187\191" then
    t = '"' .. t:gsub('"', '""') .. '"'
  end
  -- a leading BOM unquoted would be read as the file's
  return t
end
function LM.toCsv(l, sep)
  sep = csvsep(sep, "toCsv")
  local out, size, keys = {}, 0, nil
  local function line(fields)
    local t = concat(fields, sep) .. "\n"
    size = size + #t
    room(size, "toCsv")
    out[#out + 1] = t
  end
  for i = 1, l.n do
    local x = l[i]
    if getmetatable(x) == MAP then
      if i == 1 then
        keys = x.k
        local h = {}
        if #keys == 0 then fail("toCsv: element 1 has no keys; a row with no fields cannot be read back") end
        for j, k in ipairs(keys) do
          if type(k) ~= "string" then
            fail("toCsv: a header name is text, not " .. kind(k) .. " (" .. str(k) .. "); a header is read back as text")
          end
          h[j] = csvfield(k, sep)
        end
        line(h)
      elseif not keys then
        fail("toCsv: element " .. i .. " is a map, the first a list; all rows are maps or all are lists")
      end
      if #x.k ~= #keys then
        fail("toCsv: element " .. i .. " has other keys than the first (" .. #x.k .. " for " .. #keys .. ")")
      end
      local f = {}
      for j, k in ipairs(keys) do
        if x.i[k] == nil then
          fail("toCsv: element " .. i .. " has no key '" .. str(k) .. "' (the header comes from the first)")
        end
        f[j] = csvfield(x.v[k], sep)
      end
      if #f == 1 and f[1] == "" then f[1] = '""' end
      line(f)
    elseif getmetatable(x) == LIST then
      if keys then
        fail("toCsv: element " .. i .. " is a list, the first a map; all rows are maps or all are lists")
      end
      if x.n == 0 then
        fail("toCsv: element " .. i .. " has no fields; a row with no fields cannot be read back")
      end
      if i > 1 and x.n ~= l[1].n then
        fail("toCsv: element " .. i .. " has " .. x.n .. " field" .. (x.n == 1 and "" or "s") .. ", the first "
          .. l[1].n .. "; rows of one file have one length")
      end
      local f = {}
      for j = 1, x.n do f[j] = csvfield(x[j], sep) end
      if x.n == 1 and f[1] == "" then f[1] = '""' end
      line(f)
    else
      fail("toCsv: each element is a row, a map or a list, not " .. kind(x))
    end
  end
  return concat(out)
end
return {tojson = tojson}
end
