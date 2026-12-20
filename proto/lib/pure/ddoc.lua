-- SPDX-License-Identifier: MIT
-- structured documents of the dsh library (spec/16 §7.1, §7.4): YAML, TOML, INI and XML to and from dsh values; the
-- XmlNode and DateTime kinds; the span edits yamlSet, tomlSet and jsonSet. MIT
-- Pure: lib/rt/dshcore.lua loads it on first use (M.ext("ddoc")), in the script's own state at level 3. The parsers are
-- lib/pure/yamltext.lua, tomltext.lua and xmltext.lua (nu uses the first two too); bad input is a ParseFailure.
local concat, find, sub, match, mtype = table.concat, string.find, string.sub, string.match, math.type
return function(M)
  local fail, LIST, MAP, D = M.fail, M.LIST, M.MAP, M.D
  local YT, TT, XT = M.ext("yamltext"), M.ext("tomltext"), M.ext("xmltext")
  local function newlist() return setmetatable({n = 0}, LIST) end
  local function newmap() local m = setmetatable({k = {}, v = {}, i = {}}, MAP) m.data = true return m end
  local function mput(m, k, v) if not m.i[k] then local n = #m.k + 1 m.k[n] = k m.i[k] = n end m.v[k] = v end
  local function push(l, v) l.n = l.n + 1 l[l.n] = v end
  local function islist(x) return getmetatable(x) == LIST end
  local function ismap(x) return getmetatable(x) == MAP end
  -- roots read from text that had comments: toYaml()/toToml() of them would drop the comments (§7.4)
  local COMMENTED = setmetatable({}, {__mode = "k"})
  local NODES = 1000000

  -- DateTime (TOML's dates and times, and the datetime cells of tables; spec/16 §15.5, D5): the text as written, and
  -- what it means. One with an offset is an instant plus that offset (s whole seconds since the epoch, ns 0 to
  -- 999999999, off seconds east of UTC), compared by the instant; a local date, time or date-time (no offset)
  -- compares only with one of its own kind, by its fields. The fields are read from the text when first asked for
  local DTM = {__name = "DateTime"}
  local DTI = setmetatable({}, {__mode = "v"})
  local function datetime(t)
    t = t:gsub("^(%d%d%d%d%-%d%d%-%d%d)[ tT]", "%1T") t = t:gsub("^(%d%d%d%d%-.*%d)z$", "%1Z")
    local o = DTI[t]
    if not o then
      o = setmetatable({t = t}, DTM) DTI[t] = o
    end
    return o
  end
  local function isdt(x) return getmetatable(x) == DTM end
  -- days since 1970-01-01 of a date of the proleptic Gregorian calendar, and back (H. Hinnant's algorithms)
  local function days(y, m, d)
    if m <= 2 then y = y - 1 end
    local era = y // 400
    local yoe = y - era * 400
    local doy = (153 * (m > 2 and m - 3 or m + 9) + 2) // 5 + d - 1
    local doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
    return era * 146097 + doe - 719468 end
  local function civil(z)
    z = z + 719468
    local era = z // 146097
    local doe = z - era * 146097
    local yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
    local doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
    local mp = (5 * doy + 2) // 153
    local d = doy - (153 * mp + 2) // 5 + 1
    local m = mp < 10 and mp + 3 or mp - 9
    return yoe + era * 400 + (m <= 2 and 1 or 0), m, d end
  local KINDNAME = {dt = "a date-time with an offset", ldt = "a local date-time", date = "a local date", time = "a local time"}
  -- the fields: o.k (dt, ldt, date, time), o.s (seconds: since the epoch for dt, of the wall clock read as UTC for ldt,
  -- days * 86400 for a date, of the day for a time), o.ns, o.off (dt only)
  local function fields(o)
    if o.k then return o end
    local t = o.t
    local y, mo, d, rest = match(t, "^(%d%d%d%d)%-(%d%d)%-(%d%d)(.*)$")
    local h, mi, se, fr, zone
    if y then
      if rest == "" then o.k = "date" o.s = days(tonumber(y), tonumber(mo), tonumber(d)) * 86400 o.ns = 0 return o end
      h, mi, se, fr, zone = match(rest, "^T(%d%d):(%d%d):(%d%d)(%.?%d*)(.*)$")
    else h, mi, se, fr = match(t, "^(%d%d):(%d%d):(%d%d)(%.?%d*)$") zone = "" end
    local ns = 0 if fr and #fr > 1 then ns = math.tointeger(tonumber((sub(fr, 2) .. "000000000"):sub(1, 9))) end
    local secs = tonumber(h) * 3600 + tonumber(mi) * 60 + tonumber(se)
    if not y then o.k = "time" o.s = secs o.ns = ns return o end
    local s = days(tonumber(y), tonumber(mo), tonumber(d)) * 86400 + secs
    if zone == "" then o.k = "ldt" o.s = s o.ns = ns return o end
    local off = 0
    if not find(zone, "^[Zz]$") then
      local sg, oh, om = match(zone, "^([+-])(%d%d):(%d%d)$") off = (tonumber(oh) * 3600 + tonumber(om) * 60) * (sg == "-" and -1 or 1)
    end
    o.k = "dt" o.s = s - off o.ns = ns o.off = off return o end
  local function two(n) return (n < 10 and "0" or "") .. n end
  -- the canonical text (spec/16 §15.5): RFC 3339, the fraction only when it is not zero (up to nine digits), Z for
  -- offset 0; ldt without an offset
  local function canon(k, s, ns, off)
    local w = s + (off or 0)
    local dd, r = w // 86400, w % 86400
    local y, m, d = civil(dd)
    if y < 0 or y > 9999 then fail("a DateTime is outside the years 0 to 9999") end
    local t = string.format("%04d-%s-%sT%s:%s:%s", y, two(m), two(d), two(r // 3600), two(r % 3600 // 60), two(r % 60))
    if ns ~= 0 then t = t .. (string.format(".%09d", ns):gsub("0+$", "")) end
    if k == "ldt" then return t end
    if off == 0 then return t .. "Z" end
    local a = off < 0 and -off or off
    return t .. (off < 0 and "-" or "+") .. two(a // 3600) .. ":" .. two(a % 3600 // 60) end
  local function make(k, s, ns, off)
    local o = datetime(canon(k, s, ns, off)) if not o.k then o.k, o.s, o.ns, o.off = k, s, ns, off end return o end
  -- a datetime cell {s, ns, off} as a DateTime (lib/pure/dtable.lua)
  local function fromcell(c) return make("dt", c.s, c.ns or 0, c.off or 0) end
  local function nolocal(o, what, way)
    fields(o)
    if o.k ~= "dt" then fail(what .. ": " .. o.t .. " is " .. KINDNAME[o.k] .. " (no offset), not an instant" .. (way or "")) end
    return o end
  -- a DateTime as a cell: one with an offset only
  local function tocell(o, what)
    fields(o)
    if o.k ~= "dt" then
      fail((what or "a cell") .. ": the DateTime " .. o.t .. " is " .. KINDNAME[o.k]
          .. " (no offset), which a table cell cannot hold; write dt.toString() for its text, or give it an offset")
    end
    return {t = "date", s = o.s, ns = o.ns, off = o.off} end
  -- -1, 0, 1 by the instant, or by the fields of two local values of one kind; another mix is an error
  local function dcmp(a, b, op)
    fields(a) fields(b)
    if a.k ~= b.k then
      if a.k == "dt" or b.k == "dt" then
        fail(op .. " compares " .. a.t .. " (" .. KINDNAME[a.k] .. ") with " .. b.t .. " (" .. KINDNAME[b.k]
            .. "): a local value cannot be compared with an instant; give both an offset")
      end
      fail(op .. " compares " .. a.t .. " (" .. KINDNAME[a.k] .. ") with " .. b.t .. " (" .. KINDNAME[b.k] .. "), two different kinds") end
    if a.s ~= b.s then return a.s < b.s and -1 or 1 end
    if a.ns ~= b.ns then return a.ns < b.ns and -1 or 1 end
    return 0 end
  -- seconds as whole nanoseconds: exact when they are whole, else rounded to the nearest
  local function nanos(x, what)
    if not M.isnum(x) then fail(what .. " adds seconds (a number) to a DateTime, not " .. M.kind(x)) end
    if M.isint(x) then
      if x > 9223372035 or x < -9223372035 then fail(what .. ": " .. M.numstr(x) .. " seconds is too far") end
      return x * 1000000000 end
    if M.israt(x) then local ok, e = pcall(M.D.mul, x, 1000000000) if ok and M.isint(e) then return e end end
    local d = M.todouble(x)
    if d ~= d or d == math.huge or d == -math.huge then fail(what .. ": " .. M.str(x) .. " is not a number of seconds") end
    local i = math.tointeger(math.floor(d * 1e9 + 0.5)) if not i then fail(what .. ": " .. M.str(x) .. " seconds is too far") end
    return i end
  local function shift(o, n, what)
    fields(o)
    if o.k == "date" or o.k == "time" then
      fail(what .. ": " .. o.t .. " is " .. KINDNAME[o.k] .. "; seconds are added to a date-time (" .. (o.k == "date" and o.t
          .. "T00:00:00Z" or "2027-01-01T" .. o.t .. "Z") .. ")")
    end
    local s, ns = o.s + n // 1000000000, o.ns + n % 1000000000
    if ns >= 1000000000 then s = s + 1 ns = ns - 1000000000 end
    return make(o.k, s, ns, o.off) end
  -- the difference in seconds, exact, of the type toEpoch() gives
  local function diff(a, b)
    dcmp(a, b, "'-'")
    local ds, dn = a.s - b.s, a.ns - b.ns
    if dn == 0 then return ds end
    return M.D.add(ds, M.D.div(dn, 1000000000)) end
  M.register(DTM, {name = "DateTime", str = function(o) return o.t end, jtext = function(o) return o.t end,
    get = {text = function(o) return o.t end,
      offset = function(o) fields(o) return o.off end,
      ns = function(o)
        nolocal(o, "ns", "; dt.ns is the nanoseconds since the epoch, as toEpoch() reads its seconds")
        local v = (o.s <= 4611686017 and o.s >= -4611686018) and o.s * 1000000000 + o.ns
        if not v or not M.isint(v) then
          fail("ns: " .. o.t .. " is past the nanoseconds an Int holds (the years 1823 to 2116); use toEpoch() for its seconds")
        end
        return v end},
    m = {toEpoch = function(o)
      if not find(o.t, "T") then fail("toEpoch: " .. o.t .. " is a date without a time; write \"" .. o.t .. "T00:00:00Z\".toEpoch()") end
      if not find(o.t, "[Zz]$") and not find(o.t, "[+-]%d%d:%d%d$") then
        fail("toEpoch: " .. o.t .. " is a local date-time (no offset); \"" .. o.t .. "\".toEpochLocal(…) reads local time, or add Z for UTC")
      end
      return M.SM.toEpoch(o.t) end},
    arity = {toEpoch = 0},
    eq = function(a, b) return isdt(b) and dcmp(a, b, "'=='") == 0 end,
    cmp = function(a, b, op)
      if not isdt(b) then
        fail("'" .. op .. "' compares two numbers, two strings or two DateTimes, not a DateTime and " .. M.kind(b))
      end
      return dcmp(a, b, "'" .. op .. "'")
    end,
    add = function(a, b) return shift(a, nanos(b, "'+'"), "'+'") end,
    sub = function(a, b) if isdt(b) then return diff(a, b) end return shift(a, -nanos(b, "'-'"), "'-'") end,
    cross = function(o) return {Dt = o.t} end})

  -- numbers as dsh reads them: an integer in 64 bits, a decimal exact (as parseJson and a literal), else an error
  local function number(fmt, what, text, x)
    if mtype(x) == "integer" then
      if not M.isint(x) then M.pfail(fmt, what .. ": " .. M.bigint(text, fmt)) end return x end
    if x ~= x or x == math.huge or x == -math.huge then return x end
    local t = text:gsub("_", ""):gsub("^%+", "")
    -- digits only, read as a float: an integer past Lua's 64 bits, so past dsh's too
    if find(t, "^%-?%d+$") then M.pfail(fmt, what .. ": " .. M.bigint(t, fmt)) end
    t = t:gsub("^(%-?)%.", "%10."):gsub("%.([eE])", ".0%1"):gsub("%.$", ".0")
    local v, why = M.jnum(t) if v == nil then M.pfail(fmt, what .. ": " .. tostring(why)) end return v end
  -- a deep copy (YAML aliases are expanded as copies), counted against the document's node budget
  local function copier(fmt, what)
    local count = 0
    local function cp(x)
      count = count + 1 if count > NODES then M.pfail(fmt, what .. ": aliases expand to more than " .. NODES .. " nodes (an alias bomb?)") end
      if islist(x) then local o = newlist() for i = 1, x.n do push(o, cp(x[i])) end return o end
      if ismap(x) then local o = newmap() for _, k in ipairs(x.k) do mput(o, k, cp(x.v[k])) end return o end
      return x end
    return cp end
  local SPAN, BORROWED = {}, {}
  -- a number in the span edits: its text only. The edits read no value they do not change, so an unrelated number
  -- that dsh cannot read (a 24-digit id, 1e400) does not stop them (spec/16 §7.4; parked codec bug 1)
  local NUMTOK = {}
  local function numtok(t) return setmetatable({t = t}, NUMTOK) end
  local function yamlbuilder(what, spans, lz)
    local B = {null = nil, list = newlist, push = push, len = function(l) return l.n end, at = function(l, i) return l[i] end,
      map = newmap, put = mput, has = function(m, k) return m.i[k] ~= nil end, get = function(m, k) return m.v[k] end, each = function(m) return m.k end,
      ismap = ismap, islist = islist}
    B.bad = function(m, l) M.pfail("yaml", what .. ": line " .. l .. ": " .. m) end
    B.unsup = function(w, l) M.pfail("yaml", what .. ": line " .. l .. ": YAML " .. w .. " are not read; write plain YAML") end
    B.num = spans and numtok or function(t, x, big)
      if big then M.pfail("yaml", what .. ": " .. M.bigint(t, "yaml")) end
      if x == math.huge or x == -math.huge then
        M.pfail("yaml", what .. ": the number " .. t .. " is past a Double's range; quote it to keep it as text, or write .inf")
      end
      return number("yaml", what, t, x) end
    -- 0644, 01234, 012.5: YAML 1.2 reads 644, YAML 1.1 the octal 420, a ZIP code wants the text; dialectsh refuses to
    -- guess unless the script says which (leadingZero = "text", "octal" or "decimal").
    -- yamlSet (spans) reads no values and keeps the text
    if not spans then B.lead0 = function(t)
      if lz == "text" then return true, t end
      local int = t:find("^[-+]?%d+$") ~= nil
      if lz == "decimal" then return true, number("yaml", what, t, int and tonumber(t) or tonumber(t) + 0.0) end
      if lz == "octal" and int and not t:find("[89]") then local sg, d = t:match("^([-+]?)0*(%d-)$")
        local n = #d > 21 and 2.0^63 or (tonumber(d, 8) or 0) return true, number("yaml", what, t, sg == "-" and -n or n) end
      if lz == "octal" then return false, t .. " is not an octal integer (leadingZero = \"octal\"); quote it for text" end
      return false, t .. " has a leading zero, which YAML readers take differently (" .. (int and "the integer " .. t:gsub("^([-+]?)0+(%d)", "%1%2")
          .. ", or octal" or "the number " .. t:gsub("^([-+]?)0+(%d)", "%1%2") .. ", or text") .. "); quote it for text (\"" .. t .. "\")"
          .. (int and ", or write 0o" .. t:gsub("^[-+]?0+", "") .. " for octal" or "")
          .. "; for a file you do not own: parseYaml(leadingZero = \"text\"), \"octal\" or \"decimal\""
    end
  end
    B.key = function(v, raw, quoted)
      if quoted then return v end
      if raw then return raw end
      if type(v) == "string" then return v end
      if v == nil then return "null" end
      if type(v) == "boolean" or type(v) == "number" then return M.str(v) end
      M.pfail("yaml", what .. ": a key that is a list or a map is not read (complex keys)") end
    local cp = copier("yaml", what)
    B.alias = function(v) return cp(v) end
    if spans then B.span = function(v, s, e, style, flow) return setmetatable({v = v, s = s, e = e, style = style, flow = flow}, SPAN) end
      -- span mode: a scalar reached through an alias or a merge key is the anchor's text, so its span is not this path's
      B.alias = function(v, name, line)
        local function mark(x)
          if getmetatable(x) == SPAN or getmetatable(x) == BORROWED then return setmetatable({v = x.v, anchor = name, line = line}, BORROWED) end
          if islist(x) then local o = newlist() for i = 1, x.n do push(o, mark(x[i])) end return o end
          if ismap(x) then local o = newmap() for _, k in ipairs(x.k) do mput(o, k, mark(x.v[k])) end return o end
          return setmetatable({v = x, anchor = name, line = line}, BORROWED) end
        local r = mark(cp(v)) if getmetatable(r) == BORROWED then r.direct = true end return r end end
    return B end

  local R = {}
  -- DateTime(text): a TOML date, time or date-time (RFC 3339 shapes, with or without an offset), checked
  function R.DateTime(t, ...)
    if select("#", ...) > 0 or type(t) ~= "string" then fail("DateTime takes one text: DateTime(\"2027-01-01T00:00:00Z\")") end
    if not TT.dtvalid(t) then
      fail("DateTime: '" .. t .. "' is not a date (2027-01-01), a time (12:30:00) or a date-time (2027-01-01T12:30:00Z, an offset optional)")
    end
    return datetime(t) end
  -- a UTF-8 byte order mark (files saved on Windows) is not part of the text
  local function nobom(s) if sub(s, 1, 3) == "\239\187\191" then return sub(s, 4) end return s end
  R.nobom = nobom
  local function text(s, what) if type(s) ~= "string" then fail(what .. " reads a string, not " .. M.kind(s)) end return s end
  local function lzopt(o, what)
    if o ~= nil and getmetatable(o) ~= M.NBOX then fail(what .. " takes options by name: " .. what .. "(leadingZero = \"text\")") end
    local lz = o and o.leadingZero
    if lz ~= nil and lz ~= "text" and lz ~= "octal" and lz ~= "decimal" then
      fail(what .. ": leadingZero is \"text\", \"octal\" or \"decimal\", not " .. M.str(lz))
    end
    return lz end
  function R.parseYamlAll(s, o)
    text(s, "parseYamlAll")
    local docs, comments = YT.parseall(s, yamlbuilder("parseYamlAll", nil, lzopt(o, "parseYamlAll")))
    local o = newlist() for i = 1, docs.n do push(o, docs[i]) if comments and type(docs[i]) == "table" then COMMENTED[docs[i]] = true end end
    return o end
  function R.parseYaml(s, o)
    text(s, "parseYaml")
    local docs, comments = YT.parseall(s, yamlbuilder("parseYaml", nil, lzopt(o, "parseYaml")))
    if docs.n > 1 then M.pfail("yaml", "parseYaml: the text has " .. docs.n .. " documents (---); parseYamlAll() reads them as a list") end
    local v = docs[1]
    if comments and type(v) == "table" then COMMENTED[v] = true end
    return v end

  -- writing ---------------------------------------------------------------------------------------
  local function numtext(v, what)
    if mtype(v) == "integer" and M.isint(v) then return tostring(v) end
    if M.israt(v) then
      if not M.finite(v) then
        fail(what .. ": " .. M.numstr(v) .. " has no decimal form; round it: x.decimal(n), or x.toDouble()")
      end
      return M.numstr(v)
    end
    local s = M.numstr(v) s = s:gsub("E", "e"):gsub("e(%d)", "e+%1")
    if find(s, "e") and not find(s, "%.") then s = s:gsub("e", ".0e") end
    return s end
  local function lossy(v, o, what, form)
    if o and o.lossy ~= nil and type(o.lossy) ~= "boolean" then fail(what .. ": lossy is true or false") end
    if COMMENTED[v] and not (o and o.lossy) then
      fail(what .. ": the value was read from text with comments, which " .. what .. "() would drop; edit the text with " .. form
          .. "(q, v) to keep them, or write " .. what .. "(lossy = true)")
    end
  end
  local function opts(what, names, ...)
    if select("#", ...) == 0 then return {} end
    local o = select(select("#", ...), ...)
    if getmetatable(o) ~= M.NBOX or select("#", ...) > 1 then fail(what .. " takes options by name: " .. what .. "(" .. names .. " = …)") end
    return o end
  local function kindof(x)
    if type(x) == "string" then return "string" end
    local m = getmetatable(x)
    if m == MAP then return "map" end
    if m == LIST or m == M.RANGE then return "list" end
    return "scalar" end
  local function utftext(s, what)
    local _, at = utf8.len(s)
    if at then fail(what .. ": the document is not UTF-8 (byte " .. at .. "), convert it to UTF-8 first") end
    return s end
  function R.toYaml(v, ...)
    local o = opts("toYaml", "lossy", ...)
    lossy(v, o, "toYaml", "yamlSet")
    local A = {y11 = true, strict = true, kind = kindof, len = function(l) return M.tolist(l).n end, at = function(l, i) return M.tolist(l)[i] end,
      keys = function(m) return m.k end, get = function(m, k) return m.v[k] end, fail = function(m) fail("toYaml: " .. m) end, max = M.MAXSTR}
    A.keytext = function(k) if type(k) == "string" then return YT.flat(k, true) end return A.scalar(k) end
    A.scalar = function(x)
      if x == nil then return "null" end
      if type(x) == "boolean" then return x and "true" or "false" end
      if M.isnum(x) then
        if x ~= x then return ".nan" elseif x == math.huge then return ".inf" elseif x == -math.huge then return "-.inf" end
        return numtext(x, "toYaml") end
      if isdt(x) then return x.t end
      fail("toYaml: " .. M.kind(x) .. " cannot be YAML" .. (M.objects[getmetatable(x)] and M.objects[getmetatable(x)].name == "Bytes"
          and "; write b.toBase64()" or ""))
    end
    return utftext(YT.write(v, A), "toYaml") end
  -- several documents: each written by toYaml, with --- between them
  function R.toYamlAll(l, ...)
    if not islist(l) then fail("toYamlAll takes a list of documents, not " .. M.kind(l)) end
    local o, size = {}, 0 for i = 1, l.n do o[i] = R.toYaml(l[i], ...) size = size + #o[i] + (i > 1 and 4 or 0) M.room(size, "toYamlAll") end
    return concat(o, "---\n") end
  function R.toToml(v, ...)
    local o = opts("toToml", "lossy", ...)
    lossy(v, o, "toToml", "tomlSet")
    if getmetatable(v) ~= MAP then fail("toToml: TOML's top level is a table, so toToml takes a map, not " .. M.kind(v)) end
    local A = {kind = kindof, len = function(l) return M.tolist(l).n end, at = function(l, i) return M.tolist(l)[i] end,
      keys = function(m)
        for _, k in ipairs(m.k) do
          if type(k) ~= "string" then
            fail("toToml: TOML keys are text, and " .. M.str(k) .. " is " .. M.kind(k) .. "; convert the keys first")
          end
        end
        return m.k
      end,
      get = function(m, k) return m.v[k] end, fail = function(m) fail("toToml: " .. m) end, typeof = M.kind, max = M.MAXSTR}
    A.scalar = function(x)
      if x == nil then fail("toToml: TOML has no null; leave the key out") end
      if type(x) == "boolean" then return x and "true" or "false" end
      if M.isnum(x) then
        if x ~= x then return "nan" elseif x == math.huge then return "inf" elseif x == -math.huge then return "-inf" end
        local s = numtext(x, "toToml") if mtype(x) == "float" and not find(s, "[%.e]") then s = s .. ".0" end return s end
      if isdt(x) then return x.t end
      fail("toToml: " .. M.kind(x) .. " cannot be TOML") end
    return utftext(TT.write(v, A), "toToml") end

  function R.parseToml(s)
    text(s, "parseToml") s = nobom(s)
    local B = {list = newlist, push = push, len = function(l) return l.n end, at = function(l, i) return l[i] end,
      map = newmap, put = mput, has = function(m, k) return m.i[k] ~= nil end, get = function(m, k) return m.v[k] end, ismap = ismap, islist = islist,
      date = datetime, time = datetime, bad = function(m, l) M.pfail("toml", "parseToml: line " .. l .. ": " .. m) end}
    B.num = function(t, x) return number("toml", "parseToml", t, x) end
    B.bigmsg = function(t) return M.bigint(t, "toml") end
    local r, comments = TT.parse(s, B)
    if comments then COMMENTED[r] = true end
    return r end

  -- INI: [sections] of key = value lines; keys before any section under ""; full-line ; and # comments
  function R.parseIni(s)
    text(s, "parseIni") s = nobom(s)
    local o, cur, ln = newmap(), nil, 0
    for line in (s:gsub("\r\n", "\n") .. "\n"):gmatch("([^\n]*)\n") do ln = ln + 1
      local t = YT.rtrim(line) t = sub(t, match(t, "^[ \t]*()"))
      if t == "" or find(t, "^[;#]") then
      elseif find(t, "^%[") then
        local name = match(t, "^%[([^%]]*)%]$") if not name then M.pfail("ini", "parseIni: line " .. ln .. ": a section header is [name] alone on its line") end
        name = YT.rtrim(sub(name, match(name, "^[ \t]*()")))
        if o.i[name] then M.pfail("ini", "parseIni: line " .. ln .. ": the section [" .. name .. "] is given twice") end
        cur = newmap() mput(o, name, cur)
    elseif find(line, "^[ \t]") and cur ~= nil then
      M.pfail("ini", "parseIni: line " .. ln .. ": an indented line (a continuation) is not read; put the value on one line")
      else
        local eq = find(t, "=", 1, true)
        if not eq then
          M.pfail("ini", "parseIni: line " .. ln .. ": '" .. (#t > 40 and sub(t, 1, 37) .. "..." or t) .. "' is not key = value, a [section] or a comment")
        end
        local k, v = YT.rtrim(sub(t, 1, eq - 1)), sub(t, eq + 1) v = sub(v, match(v, "^[ \t]*()"))
        if k == "" then M.pfail("ini", "parseIni: line " .. ln .. ": a key is missing before '='") end
        if not cur then cur = newmap() mput(o, "", cur) end
        if cur.i[k] then M.pfail("ini", "parseIni: line " .. ln .. ": the key " .. k .. " is given twice in its section") end
        mput(cur, k, v) end end
    -- the keys before any section come first
    if o.i[""] and o.k[1] ~= "" then local m = newmap() mput(m, "", o.v[""]) for _, k in ipairs(o.k) do if k ~= "" then mput(m, k, o.v[k]) end end o = m end
    return o end
  function R.toIni(m)
    if getmetatable(m) ~= MAP then fail("toIni takes a map of sections (maps), not " .. M.kind(m)) end
    local o = {}
    local function val(x, where)
      if type(x) == "string" then if find(x, "[\r\n]") then fail("toIni: the value at " .. where .. " has a line break; INI values are one line") end
        if find(x, "^[ \t]") or find(YT.rtrim(x), "^$") and x ~= "" then fail("toIni: the value at " .. where .. " starts with a blank, which INI drops") end
        if #YT.rtrim(x) < #x then fail("toIni: the value at " .. where .. " ends with a blank, which INI drops") end return x end
      if M.israt(x) and not M.finite(x) then
        fail("toIni: the value at " .. where .. ": " .. M.numstr(x) .. " has no decimal form; round it: x.decimal(n), or x.toDouble()")
      end
      if type(x) == "boolean" or M.isnum(x) then return M.str(x) end
      fail("toIni: the value at " .. where .. " is " .. M.kind(x) .. "; INI values are text, numbers or Booleans") end
    local function key(k, where)
      if type(k) ~= "string" or k == "" or find(k, "[=\r\n%[]") or find(k, "^[;#]") or YT.rtrim(k) ~= k or find(k, "^[ \t]") then
        fail("toIni: " .. M.str(k) .. " cannot be an INI key (" .. where .. ")")
      end
      return k
    end
    local first = true
    -- each line and its newline, counted as it is made
    local size = 0
    local function put(s) size = size + #s + 1 M.room(size, "toIni") o[#o + 1] = s end
    for _, sec in ipairs(m.k) do local t = m.v[sec]
      if getmetatable(t) ~= MAP then
        fail("toIni: the section " .. M.str(sec) .. " is " .. M.kind(t) .. "; each value of the top map is a map of key = value")
      end
      if type(sec) ~= "string" or find(sec, "[%]\r\n]") then fail("toIni: " .. M.str(sec) .. " cannot be a section name") end
      if find(sec, "^[ \t]") or YT.rtrim(sec) ~= sec then fail("toIni: the section name \"" .. sec .. "\" starts or ends with a blank, which INI drops") end
      if sec ~= "" then
        if not first then
          put("")
        end put("[" .. sec .. "]")
      elseif not first then
        fail("toIni: the section \"\" (keys before any section) must come first")
      end
      for _, k in ipairs(t.k) do put(key(k, "[" .. sec .. "]") .. " = " .. val(t.v[k], "[" .. sec .. "] " .. M.str(k))) end
      first = false end
    return concat(o, "\n") .. (#o > 0 and "\n" or "") end

  -- XmlNode ---------------------------------------------------------------------------------------
  -- {name, attrs (an ordered map of text), children (a list of XmlNodes and strings)}; a document node is named
  -- "#document" (decl and doctype kept for writing), comments "#comment" and processing instructions "#pi"
  local XN = {__name = "XmlNode"}
  local function isxml(x) return getmetatable(x) == XN end
  local function node(name, attrs, kids) return setmetatable({name = name, attrs = attrs, children = kids}, XN) end
  local function checknode(x, what)
    if not isxml(x) then fail(what .. ": a child is " .. M.kind(x) .. "; children are XmlNodes and strings") end end
  -- o.size: the bytes so far (a node may be a child in many places, so the text can outgrow the tree)
  local function textof(x, o)
    if type(x) == "string" then o.size = o.size + #x M.room(o.size, "text") o[#o + 1] = x return end
    checknode(x, "text")
    if x.name == "#comment" or x.name == "#pi" then return end
    for i = 1, x.children.n do textof(x.children[i], o) end end
  local function xtext(x) local o = {size = 0} textof(x, o) return concat(o) end
  local XA = {kind = function(x)
      if type(x) == "string" then return "text" end
      checknode(x, "toXml")
      if x.name == "#document" then
        return "doc"
      elseif x.name == "#comment" then
        return "comment"
      elseif x.name == "#pi" then
        return "pi"
      end
      return "elem"
    end,
    name = function(x) return x.name end,
    attrs = function(x) local o = {} if getmetatable(x.attrs) ~= MAP then fail("toXml: attrs of <" .. x.name .. "> is " .. M.kind(x.attrs) .. ", not a map") end
      for i, k in ipairs(x.attrs.k) do local v = x.attrs.v[k] if type(k) ~= "string" then fail("toXml: an attribute name is text") end
        if type(v) ~= "string" then
          if v == nil or not (M.isnum(v) or type(v) == "boolean") then
            fail("toXml: the attribute " .. k .. " of <" .. x.name .. "> is " .. M.kind(v) .. "; attributes are text")
          end
          if M.israt(v) and not M.finite(v) then
            fail("toXml: the attribute " .. k .. " of <" .. x.name .. ">: " .. M.numstr(v) .. " has no decimal form; round it: x.decimal(n), or x.toDouble()")
          end v = M.str(v)
        end
        o[i] = {k, v} end return o end,
    kids = function(x)
      if getmetatable(x.children) ~= LIST then fail("toXml: children of <" .. x.name .. "> is " .. M.kind(x.children) .. ", not a list") end
      local o = {}
      for i = 1, x.children.n do
        local c = x.children[i]
        if type(c) ~= "string" then checknode(c, "toXml") end
        o[i] = c end
      return o end,
    data = function(x)
      if type(x) == "string" then
        return x
      end
      local c = x.children
      local t = c.n > 0 and c[1] or ""
      if type(t) ~= "string" then
        fail("toXml: a " .. x.name .. " node holds text")
      end
      return t
    end,
    target = function(x) return M.str(x.attrs.v.target or "") end,
    decl = function(x) return x.decl end, doctype = function(x) return x.doctype end,
    fail = function(m) fail("toXml: " .. m) end, max = M.MAXSTR}
  local function toxml(x, ...)
    local o = opts("toXml", "indent", ...)
    local ind = o.indent
    if ind ~= nil and (not M.isint(ind) or ind < 0 or ind > 8) then fail("toXml: indent is 0 to 8 spaces") end
    return XT.write(x, XA, ind) end
  local function xcopy(x)
    if not isxml(x) then return x end
    local a = newmap() for _, k in ipairs(x.attrs.k) do mput(a, k, x.attrs.v[k]) end a.data = nil
    local c = newlist() for i = 1, x.children.n do push(c, xcopy(x.children[i])) end
    local n = node(x.name, a, c) n.decl, n.doctype = x.decl, x.doctype return n end
  local function xeq(a, b)
    if not isxml(b) or a.name ~= b.name or not D.eq(a.attrs, b.attrs) or a.children.n ~= b.children.n then return false end
    for i = 1, a.children.n do local x, y = a.children[i], b.children[i]
      if isxml(x) then if not xeq(x, y) then return false end elseif x ~= y then return false end end
    return true end
  M.register(XN, {name = "XmlNode",
    get = {name = function(x) return x.name end, attrs = function(x) return x.attrs end, children = function(x) return x.children end, text = xtext},
    set = {attrs = function(x, _, v) if getmetatable(v) ~= MAP then fail("attrs is a map") end x.attrs = v end,
      children = function(x, _, v) if getmetatable(v) ~= LIST then fail("children is a list") end x.children = v end},
    any = function(x, n)
      -- a document node: .project is its root element when that is the root's name (spec/16 §7.1)
      if x.name == "#document" then for i = 1, x.children.n do local c = x.children[i]
        if isxml(c) and c.name:sub(1, 1) ~= "#" then if c.name == n then return c end
          fail("the document's root element is <" .. c.name .. ">, not <" .. tostring(n) .. ">: doc." .. c.name .. " is it") end end end
      fail("XmlNode has no property '" .. tostring(n) .. "'; it has name, attrs, children and text; a child element by name is sel { ." .. tostring(n)
          .. " }.findAll(node)")
    end,
    m = {toXml = toxml, copy = function(x) return xcopy(x) end,
      elements = function(x, n)
        local o = newlist()
        for i = 1, x.children.n do
          local c = x.children[i]
          if isxml(c) and c.name:sub(1, 1) ~= "#" and (n == nil or c.name == n) then
            push(o, c)
          end
        end
        return o
      end},
    opts = {toXml = {"indent"}}, arity = {copy = 0, elements = 1},
    str = function(x) return x.name == "#document" and "XmlNode(#document)" or "<" .. x.name .. (x.children.n == 0 and "/>" or ">…</" .. x.name .. ">") end,
    eq = xeq, json = "; an XmlNode is not JSON: write sel { … }.findAll(node) for the values, or toXml()"})
  R.isxml, R.xtext, R.XN, R.DTM = isxml, xtext, XN, DTM
  R.dtfromcell, R.dttocell, R.dtfields, R.dtcanon = fromcell, tocell, fields, canon
  function R.XmlNode(name, attrs, kids, ...)
    if select("#", ...) > 0 then fail("XmlNode(name, attrs, children) takes three arguments") end
    if type(name) ~= "string" or not find(name, "^[%a_:\128-\255][%w_:%.%-\128-\255]*$") then fail("XmlNode: the name is an XML name, not " .. M.str(name)) end
    if attrs == nil then attrs = newmap() attrs.data = nil end
    if getmetatable(attrs) ~= MAP then fail("XmlNode: attrs is a map of text, not " .. M.kind(attrs)) end
    if kids == nil then kids = newlist() elseif type(kids) == "string" then local l = newlist() push(l, kids) kids = l end
    if getmetatable(kids) ~= LIST then fail("XmlNode: children is a list of XmlNodes and strings, not " .. M.kind(kids)) end
    return node(name, attrs, kids) end
  function R.parseXml(s)
    text(s, "parseXml")
    local B = {
      elem = function(name, attrs, kids) local a = newmap() a.data = nil for _, p in ipairs(attrs) do mput(a, p[1], p[2]) end
        local c = newlist() for _, k in ipairs(kids) do push(c, k) end return node(name, a, c) end,
      comment = function(t) local a = newmap() a.data = nil local c = newlist() push(c, t) return node("#comment", a, c) end,
      pi = function(t, d) local a = newmap() a.data = nil mput(a, "target", t) local c = newlist() push(c, d) return node("#pi", a, c) end,
      doc = function(kids, decl, doctype)
        local a = newmap() a.data = nil
        local c = newlist()
        for _, k in ipairs(kids) do
          push(c, k)
        end
        local n = node("#document", a, c) n.decl, n.doctype = decl, doctype
        return n
      end,
      bad = function(m, l, c) M.pfail("xml", "parseXml: line " .. l .. ", column " .. c .. ": " .. m) end}
    return XT.parse(s, B) end

  -- span edits (§7.4): the text with only the scalar at q rewritten ---------------------------------
  local JT
  local function target(fmt, what, s, q, B, parse)
    local Q = M.ext("dsel").query(q, what)
    if not M.ext("selq").singular(Q.q) then fail(what .. ": the query is a single path (.a.b, .a[0]): no [], .., *, slice or filter") end
    local root = parse(s, B)
    local cur, path = root, ""
    for _, st in ipairs(Q.q) do
      local k = st.key
      if st.hole then k = Q.h[st.hole] end
      if st.k == "sub" then if st.t == "idx" then k = st.i elseif st.t == "str" then k = st.s elseif st.t == "hole" then k = Q.h[st.n] end end
      if getmetatable(cur) == SPAN or getmetatable(cur) == BORROWED then cur = cur.v end
      if ismap(cur) then
        if type(k) ~= "string" then fail(what .. ": " .. (path == "" and "the top" or path) .. " is a map; " .. M.str(k) .. " is not a key") end
        if cur.i[k] == nil then
          fail(what .. ": no key '" .. k .. "' at " .. (path == "" and "the top" or path) .. "; keys: " .. concat(cur.k, ", ") .. " (" .. what
              .. " changes a value; it does not add one)")
        end
        cur = cur.v[k] path = path .. "." .. k
      elseif islist(cur) then
        if not M.isint(k) then fail(what .. ": " .. (path == "" and "the top" or path) .. " is a list; " .. M.str(k) .. " is not an index") end
        local i = k < 0 and cur.n + k + 1 or k + 1
        if i < 1 or i > cur.n then fail(what .. ": no index " .. k .. " at " .. path .. " (size " .. cur.n .. ")") end
        cur = cur[i] path = path .. "[" .. k .. "]"
      else fail(what .. ": " .. (path == "" and "the top" or path) .. " is a scalar; the path goes no deeper") end end
    if getmetatable(cur) == BORROWED then
      fail(what .. ": " .. path .. " comes from the anchor &" .. tostring(cur.anchor) .. (cur.line and " on line " .. cur.line or "") .. " ("
          .. (cur.direct and "an alias" or "through an alias or a merge key <<")
          .. "); editing it would change every user of the anchor: edit the anchor's own path, or " ..
        (cur.direct and "replace the alias *" .. tostring(cur.anchor) .. " in the text" or "add the key under " .. (path:match("^(.*)[%.%[]") or "")
            .. " in the text"))
      end
    if getmetatable(cur) ~= SPAN then
      if ismap(cur) or islist(cur) then
        fail(what .. ": " .. path .. " is a " .. (ismap(cur) and "map" or "list") .. ", not a scalar; " .. what .. " rewrites one scalar")
      end
      fail(what .. ": " .. path .. " cannot be edited in place (a block scalar, | or >, or a string over several lines); edit the text, or parse, change and write it out")
    end
    return cur, path end
  local function newvalue(what, v)
    if type(v) == "string" and what ~= "jsonSet" then
      local _, at = utf8.len(v)
      if at then fail(what .. ": the new value is not UTF-8 (byte " .. at .. "), convert it to UTF-8 first") end end
    if not (v == nil or type(v) == "string" or type(v) == "boolean" or M.isnum(v)) then
      fail(what .. ": the new value is a string, number, Boolean or null, not " .. M.kind(v))
    end
  end
  function R.yamlSet(s, q, v, o)
    text(s, "yamlSet") newvalue("yamlSet", v)
    local dn = o and o.document
    if o then for k in pairs(o) do if k ~= "document" then fail("yamlSet has no option '" .. tostring(k) .. "'; its option is document") end end end
    if dn ~= nil and not M.isint(dn) then fail("yamlSet: document is an index (0-based), not " .. M.kind(dn)) end
    local t = target("yaml", "yamlSet", s, q, yamlbuilder("yamlSet", true), function(x, B) local d = YT.parseall(x, B)
      if dn ~= nil then
        if dn < 0 or dn >= d.n then
          fail("yamlSet: document " .. dn .. " is past the text's " .. d.n .. (d.n == 1 and " document" or " documents") .. " (document is 0-based)")
        end
        return d[dn + 1]
      end
      if d.n ~= 1 then fail("yamlSet: the text has " .. d.n .. " documents; name the one to edit: yamlSet(q, v, document = i), 0-based") end return d[1] end)
    local new
    -- in a flow collection a plain scalar also ends at , [ ] { }
    local plainok = function(x) return not (t.flow and find(x, "[,%[%]{}]")) end
    if type(v) == "string" then
      local plain = YT.flat(v, true)
      if (t.style == "plain" or t.style == "empty") and plain == v and plainok(v) then new = v
      elseif t.style == "'" and not find(v, "[%c\127]") then new = "'" .. v:gsub("'", "''") .. "'"
      else new = YT.dq(v) end
    elseif v == nil then new = "null"
    elseif type(v) == "boolean" then new = tostring(v)
    elseif v ~= v then new = ".nan" elseif v == math.huge then new = ".inf" elseif v == -math.huge then new = "-.inf"
    else new = numtext(v, "yamlSet") end
    if t.style == "empty" then new = " " .. new end
    return sub(s, 1, t.s - 1) .. new .. sub(s, t.e + 1) end
  function R.tomlSet(s, q, v)
    text(s, "tomlSet") if not isdt(v) then newvalue("tomlSet", v) end
    if sub(s, 1, 3) == "\239\187\191" then return sub(s, 1, 3) .. R.tomlSet(sub(s, 4), q, v) end
    if v == nil then fail("tomlSet: TOML has no null") end
    local B = {list = newlist, push = push, len = function(l) return l.n end, at = function(l, i) return l[i] end,
      map = newmap, put = mput, has = function(m, k) return m.i[k] ~= nil end, get = function(m, k) return m.v[k] end, ismap = ismap, islist = islist,
      date = datetime, time = datetime, num = numtok, lazynum = numtok, bad = function(m, l) M.pfail("toml", "tomlSet: line " .. l .. ": " .. m) end,
      span = function(x, a, e, style) return setmetatable({v = x, s = a, e = e, style = style}, SPAN) end}
    local t, tpath = target("toml", "tomlSet", s, q, B, function(x, b) return (TT.parse(x, b)) end)
    local new
    -- a date-time target given text would silently become a string: refused, naming DateTime(…)
    if type(v) == "string" and isdt(t.v) then
      fail("tomlSet: " .. tpath .. " is a date-time (" .. t.v.t .. "), and the new value is text, which would make it a string; write DateTime(\"" .. v
          .. "\")")
    end
    -- a number or a Boolean over a date-time is refused too (parked codec bug 6): a DateTime(…) replaces it
    if isdt(t.v) and not isdt(v) then
      fail("tomlSet: " .. tpath .. " is a date-time (" .. t.v.t .. "), not " .. M.kind(v) .. "; write a new one as DateTime(\"2027-01-01T00:00:00Z\")")
    end
    if isdt(v) then new = v.t
    elseif type(v) == "string" then
      if t.style == "'" and not find(v, "[%c\127']") then new = "'" .. v .. "'"
    else
      new = '"' .. v:gsub('[\\"]', "\\%0"):gsub("[%c\127]", function(c)
        local e = ({["\n"] = "\\n", ["\t"] = "\\t", ["\r"] = "\\r"})[c] return e or ("\\u%04X"):format(c:byte())
      end) .. '"'
    end
    elseif type(v) == "boolean" then new = tostring(v)
    else
      if v ~= v then new = "nan" elseif v == math.huge then new = "inf" elseif v == -math.huge then new = "-inf"
      else new = numtext(v, "tomlSet") if mtype(v) == "float" and not find(new, "[%.e]") then new = new .. ".0" end end end
    return sub(s, 1, t.s - 1) .. new .. sub(s, t.e + 1) end
  function R.jsonSet(s, q, v)
    text(s, "jsonSet") newvalue("jsonSet", v)
    if sub(s, 1, 3) == "\239\187\191" then return sub(s, 1, 3) .. R.jsonSet(sub(s, 4), q, v) end
    JT = JT or M.ext("jsontext")
    local mk = {list = newlist, push = push, map = newmap, put = mput, null = nil, num = numtok,
      span = function(x, a, e, c) return setmetatable({v = x, s = a, e = e, style = c}, SPAN) end}
    local t = target("json", "jsonSet", s, q, mk, function(x, b)
      local ok, r = pcall(JT.decode, x, b)
      if not ok then if type(r) == "table" and r.pos then M.pfail("json", "jsonSet: offset " .. r.pos .. ": " .. tostring(r.m)) end error(r, 0) end
      return r end)
    local new
    if v ~= nil and type(v) ~= "boolean" and M.isnum(v) and (v ~= v or v == math.huge or v == -math.huge) then fail("jsonSet: JSON has no " .. M.numstr(v)) end
    if type(v) == "string" then
      local ok, r = pcall(JT.quote, v)
      if not ok then if type(r) == "table" and r.m then fail("jsonSet: " .. r.m) end error(r, 0) end
      new = r
    elseif v == nil then new = "null" elseif type(v) == "boolean" then new = tostring(v) else new = numtext(v, "jsonSet") end
    return sub(s, 1, t.s - 1) .. new .. sub(s, t.e + 1) end
  R.COMMENTED = COMMENTED
  return R end
