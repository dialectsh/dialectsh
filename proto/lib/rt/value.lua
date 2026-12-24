-- SPDX-License-Identifier: MIT
-- nu/rt.lua: value layer of the nushell-like dialect: types, operators, formatting, streams, env, externals. MIT
-- Values are plain tables/Lua scalars so they survive the ABI's deep copy into strands:
--   int/float = Lua numbers, string, bool; null = NULL ({t="null"}), list = {t="list",...}, record = {t="rec",k={keys},v={map}},
--   duration {t="dur",n=ns}, filesize {t="fs",n=bytes}, range {t="range",...}, binary {t="bin",s=bytes}, closure {t="closure",f=fn}
--   TOML local dates and datetimes keep their spelling in date.toml. A time alone retains its text and TOML kind.
--   streams {t="stream",nx=fn,cl=fn} are lazy (pull) sequences; {t="bytes",...} are byte streams from externals.
local N = {}
local mtype, floor, concat = math.type, math.floor, table.concat
local NULL = {t="null"}
N.NULL = NULL
__NULL = NULL -- canonical object: the strand copier maps null to it
local P -- parse module for unit tables
function N.setparse(p) P = p end

-- constructors ---------------------------------------------------------------
local function list(t) t = t or {} t.t = "list" return t end
local function rec() return {t="rec", k={}, v={}} end
local function rset(r, k, v) if r.v[k] == nil then r.k[#r.k + 1] = k end r.v[k] = v end
local function recof(pairs_) local r = rec() for _, p in ipairs(pairs_) do rset(r, p[1], p[2]) end return r end
N.list, N.rec, N.rset, N.recof = list, rec, rset, recof
function N.dur(n) return {t="dur", n=n} end
function N.fs(n) return {t="fs", n=n} end
function N.closure(f, np, req, direct)
  if direct then return {t="closure", f=f(), np=np, req=req, direct=f} end
  return {t="closure", f=f, np=np, req=req}
end
function N.bin(s) return {t="bin", s=s} end
-- text from bytes as Rust's String::from_utf8_lossy: each maximal invalid subpart becomes one U+FFFD
local U8SECOND = {[0xE0] = {0xA0, 0xBF}, [0xED] = {0x80, 0x9F}, [0xF0] = {0x90, 0xBF}, [0xF4] = {0x80, 0x8F}}
function N.utf8lossy(s)
  if utf8.len(s) then return s end
  local o, i, n = {}, 1, #s
  while i <= n do
    local ok, bad = utf8.len(s, i)
    if ok then o[#o + 1] = s:sub(i) break end
    o[#o + 1] = s:sub(i, bad - 1)
    local b, need = s:byte(bad), 0
    if b >= 0xC2 and b <= 0xDF then need = 1 elseif b >= 0xE0 and b <= 0xEF then need = 2 elseif b >= 0xF0 and b <= 0xF4 then need = 3 end
    local j = bad + 1
    for k = 1, need do
      local c = s:byte(j) local r = k == 1 and U8SECOND[b] or nil
      local lo, hi = r and r[1] or 0x80, r and r[2] or 0xBF
      if not c or c < lo or c > hi then break end
      j = j + 1
    end
    o[#o + 1] = "\u{FFFD}"
    i = j
  end
  return concat(o)
end

local function isnull(v) return v == NULL or v == nil or (type(v) == "table" and v.t == "null") end
N.isnull = isnull

-- errors ------------------------------------------------------------------------
-- {k="err", value=<record>, status=1, msg=...}: the ABI's tagged error value.
-- quiet: nothing is printed when it ends the script (a failed external: nu only passes its status on).
-- unsup: a refusal of ours ("unsupported: ..."), not an error nu would raise: try, do -i and the other catch points
-- pass it on, so valid code never takes its fallback instead
local function throw(msg, extra, quiet)
  local v = rec() rset(v, "msg", msg)
  if extra then for _, p in ipairs(extra) do rset(v, p[1], p[2]) end end
  error({k="err", msg=msg, value=v, status=1, quiet=quiet, unsup=type(msg) == "string" and msg:find("^unsupported") ~= nil or nil}, 0)
end
N.throw = throw
-- an error with nu's code (the codes and texts of nu/errors.lua E.CODES): msg is nu's message, label the text nu
-- puts under the span, help nu's help; fe_nu prints it in nu's layout and try/catch shows it in $e.details
local function fail(code, msg, label, help, extra, quiet)
  local v = rec() rset(v, "msg", msg)
  if extra then for _, p in ipairs(extra) do rset(v, p[1], p[2]) end end
  error({k="err", msg=msg, value=v, status=1, quiet=quiet, code=code, label=label, help=help,
      unsup=type(msg) == "string" and msg:find("^unsupported:") ~= nil or nil}, 0)
end
N.fail = fail
function N.noserial(v)
  if N.typeof(v) == "closure" then
    fail("nu::shell::unsupported_input", "Unsupported input", "closures are currently not deserializable (use --serialize to serialize as a string)")
  end
  fail("nu::shell::unsupported_input", "Unsupported input", "cannot serialize "..N.typeof(v))
end

local function typeof(v)
  local ty = type(v)
  if ty == "number" then return mtype(v) == "integer" and "int" or "float" end
  if ty == "string" then return "string" elseif ty == "boolean" then return "bool" elseif ty == "nil" then return "nothing" end
  local t = v.t
  if t == "toml-local" then return "string" end
  if t == "null" then return "nothing" elseif t == "rec" then return "record" elseif t == "dur" then return "duration"
  elseif t == "fs" then return "filesize" elseif t == "date" then return "datetime" elseif t == "bin" then return "binary" elseif t == "list" then
    return "list" elseif t == "stream" then return "list" elseif t == "bytes" then return "string" elseif t == "cpv" then return "cell-path" end
  return t
end
N.typeof = typeof
-- a cell path value as nu writes it: `$.a.0?`
local function cpvstr(v)
  local o = {"$"}
  for _, e in ipairs(v.path) do
    local k = e.k
    if type(k) == "string" and not k:match("^[%w_%-]+$") then k = '"'..k:gsub('[\\"]', "\\%0")..'"' end
    o[#o + 1] = "."..tostring(k)..(e.opt and "?" or "")
  end
  return table.concat(o)
end
local function istable(v)
  if v.t ~= "list" or #v == 0 then
    return false
  end
  for i = 1, #v do
    if type(v[i]) ~= "table" or v[i].t ~= "rec" then
      return false
    end
  end
  return true
end

-- describe-style type strings, after nu's type algebra (nu-protocol ty.rs): a type is a name ("int", "any", ...) or
-- {k="list", e=T}, {k="rec"|"tab", c={{name, T}, ...}} or {k="oneof", ts={T, ...}}. A list's type is the union of its
-- items' types: int and float widen to number, records and tables to their common columns, the rest to a oneof.
local ty_union
local function ty_eq(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  if a.k ~= b.k then return false end
  if a.k == "list" then return ty_eq(a.e, b.e) end
  local x, y = a.c or a.ts, b.c or b.ts
  if #x ~= #y then return false end
  for i = 1, #x do
    if a.c then if x[i][1] ~= y[i][1] or not ty_eq(x[i][2], y[i][2]) then return false end
    elseif not ty_eq(x[i], y[i]) then return false end
  end
  return true
end
local function rel_combine(a, b)
  if b == "eq" then return a elseif a == "eq" then return b elseif a == b then return a end
  return nil
end
local function rel_rev(r) if r == "sub" then return "sup" elseif r == "sup" then return "sub" end return r end
local ty_cmp
local function cols_get(c, name) for _, p in ipairs(c) do if p[1] == name then return p[2] end end end
local function cols_cmp(a, b)
  if #a == 0 and #b == 0 then return "eq" elseif #a == 0 then return "sup" elseif #b == 0 then return "sub" end
  local flipped = #a > #b
  local lhs, rhs = a, b
  if flipped then lhs, rhs = b, a end
  local acc = #a == #b and "eq" or "sup"
  for _, p in ipairs(lhs) do
    local rt = cols_get(rhs, p[1])
    if rt == nil then return nil end
    local e = (p[2] == "any" or rt == "any") and "eq" or ty_cmp(p[2], rt)
    if e == nil then return nil end
    acc = rel_combine(acc, e)
    if acc == nil then return nil end
  end
  return flipped and rel_rev(acc) or acc
end
local function isk(t, k) return type(t) == "table" and t.k == k end
local function oneof_sub(ts, t) for _, x in ipairs(ts) do local r = ty_cmp(x, t) if r ~= "sub" and r ~= "eq" then return false end end return true end
local function oneof_sup(ts, t) for _, x in ipairs(ts) do local r = ty_cmp(x, t) if r == "sup" or r == "eq" then return true end end return false end
function ty_cmp(a, b)
  if b == "any" then return "sub" elseif a == "any" then return "sup" end
  if (a == "int" or a == "float") and b == "number" then return "sub" end
  if a == "number" and (b == "int" or b == "float") then return "sup" end
  if isk(a, "list") and isk(b, "list") then return ty_cmp(a.e, b.e) end
  if (isk(a, "rec") and isk(b, "rec")) or (isk(a, "tab") and isk(b, "tab")) then return cols_cmp(a.c, b.c) end
  if isk(a, "tab") and isk(b, "list") then
    if b.e == "any" then return "sub" elseif isk(b.e, "rec") then return cols_cmp(a.c, b.e.c) end
    return ty_cmp({k="rec", c=a.c}, b.e)
  end
  if isk(a, "list") and isk(b, "tab") then
    if a.e == "any" then return "sup" elseif isk(a.e, "rec") then return cols_cmp(a.e.c, b.c) end
    return ty_cmp(a.e, {k="rec", c=b.c})
  end
  if isk(a, "oneof") or isk(b, "oneof") then
    local sub, sup
    if isk(a, "oneof") and isk(b, "oneof") then
      sub = true for _, x in ipairs(a.ts) do if not oneof_sup(b.ts, x) then sub = false end end
      sup = true for _, y in ipairs(b.ts) do if not oneof_sup(a.ts, y) then sup = false end end
    elseif isk(a, "oneof") then sub, sup = oneof_sub(a.ts, b), oneof_sup(a.ts, b)
    else sub, sup = oneof_sup(b.ts, a), oneof_sub(b.ts, a) end
    if sub and sup then return "eq" elseif sub then return "sub" elseif sup then return "sup" end
    return nil
  end
  if ty_eq(a, b) then return "eq" end
  return nil
end
local function widen_cols(l, r)
  if #l == 0 or #r == 0 then return {} end
  local small, big = l, r
  if #l > #r then small, big = r, l end
  local o = {}
  for _, p in ipairs(small) do local bt = cols_get(big, p[1]) if bt ~= nil then o[#o + 1] = {p[1], ty_union(p[2], bt)} end end
  return o
end
-- the supertype of two types without a oneof, or nil when they are unrelated
local function flat_widen(a, b)
  if a == "any" or b == "any" then return "any" end
  if (a == "int" and b == "float") or (a == "float" and b == "int") then return "number" end
  if isk(a, "rec") and isk(b, "rec") then return {k="rec", c=widen_cols(a.c, b.c)} end
  if isk(a, "tab") and isk(b, "tab") then return {k="tab", c=widen_cols(a.c, b.c)} end
  if (isk(a, "list") and isk(b, "tab")) or (isk(a, "tab") and isk(b, "list")) then return nil end
  local r = ty_cmp(a, b)
  if r == "sub" then return b elseif r == "eq" or r == "sup" then return a end
  return nil
end
local function oneof_add(items, t)
  if isk(t, "oneof") then for _, x in ipairs(t.ts) do oneof_add(items, x) end return end
  for i, x in ipairs(items) do local w = flat_widen(x, t) if w ~= nil then items[i] = w return end end
  items[#items + 1] = t
end
function ty_union(a, b)
  local w = flat_widen(a, b)
  if w ~= nil then return w end
  local items = {}
  if isk(a, "oneof") and isk(b, "oneof") then
    local big, small = a.ts, b.ts
    if #a.ts < #b.ts then big, small = b.ts, a.ts end
    for _, x in ipairs(big) do items[#items + 1] = x end
    for _, x in ipairs(small) do oneof_add(items, x) end
  elseif isk(a, "oneof") then for _, x in ipairs(a.ts) do items[#items + 1] = x end oneof_add(items, b)
  elseif isk(b, "oneof") then for _, x in ipairs(b.ts) do items[#items + 1] = x end oneof_add(items, a)
  else oneof_add(items, a) oneof_add(items, b) end
  return {k="oneof", ts=items}
end
local function tyof(v)
  if type(v) ~= "table" then return typeof(v) end
  local t = v.t
  if t == "stream" then v = N.collect(v) t = "list" end
  if t == "list" then
    if #v == 0 then return {k="list", e="any"} end
    local acc = tyof(v[1])
    for i = 2, #v do acc = ty_union(acc, tyof(v[i])) if acc == "any" then break end end
    if isk(acc, "rec") then return {k="tab", c=acc.c} end
    return {k="list", e=acc}
  elseif t == "rec" then
    local c = {} for i, k in ipairs(v.k) do c[i] = {k, tyof(v.v[k])} end
    return {k="rec", c=c}
  end
  return typeof(v)
end
local function tystr(t)
  if type(t) ~= "table" then return t end
  if t.k == "list" then return "list<"..tystr(t.e)..">" end
  if t.k == "oneof" then local o = {} for i, x in ipairs(t.ts) do o[i] = tystr(x) end return "oneof<"..concat(o, ", ")..">" end
  local o = {} for i, p in ipairs(t.c) do o[i] = (p[1]:match("^[%w_%-]+$") and p[1] or string.format("%q", p[1]))..": "..tystr(p[2]) end
  local head = t.k == "rec" and "record" or "table"
  return #o == 0 and head or head.."<"..concat(o, ", ")..">"
end
local function describe(v) return tystr(tyof(v)) end
N.tyof = tyof
N.describe = describe

-- number formatting ------------------------------------------------------------
local function digits(x) -- shortest round-trip digits and exponent
  for p = 1, 17 do local s = string.format("%."..(p - 1).."e", x) if tonumber(s) == x then
    local m, e = s:match("^(-?[%d.]+)e([+-]%d+)$") return (m:gsub("%.", "")), tonumber(e) end end
end
N.digits = digits
local function fmtfloat(x, json)
  if x ~= x then return "NaN" end
  if x == math.huge then return "inf" elseif x == -math.huge then return "-inf" end
  if x == 0 then return (1 / x < 0) and "-0.0" or "0.0" end
  local neg = x < 0 if neg then x = -x end
  local d, e = digits(x)
  local s
  if json and (e < -5 or e >= 16) then
    s = d:sub(1, 1)..(#d > 1 and "."..d:sub(2) or "").."e"..(e < 0 and "-" or "+")..math.abs(e)
    if e < 0 then s = s:gsub("e%-", "e-") end
    s = s:gsub("e%+(%d)", "e+%1")
    if e > 0 then s = s end
    return (neg and "-" or "")..s
  end
  -- an integral float prints its exact value with one decimal, as Rust's {:.1}
  if e >= #d - 1 then s = string.format("%.1f", x)
  elseif e >= 0 then s = d:sub(1, e + 1).."."..d:sub(e + 2)
  else s = "0."..string.rep("0", -e - 1)..d end
  return (neg and "-" or "")..s
end
N.fmtfloat = fmtfloat
-- Rust's Display of a float (into string): shortest digits, an integral value without ".0"
function N.fmtfloat_plain(x)
  if x ~= x or x == math.huge or x == -math.huge or x == 0 or x ~= floor(x) then return (fmtfloat(x):gsub("%.0$", "")) end
  local d, e = digits(math.abs(x))
  return (x < 0 and "-" or "")..d..string.rep("0", e - #d + 1)
end
local function fmtnum(x) if mtype(x) == "integer" then return tostring(x) end return fmtfloat(x) end

-- datetime: {t="date", s=whole seconds since the epoch, ns=nanoseconds 0..999999999 (nil: 0), off=seconds east of UTC (nil: 0)}
local BILLION = 1000000000
local function mkdate(s, ns, off)
  ns = ns or 0
  if mtype(s) ~= "integer" then local w = floor(s) ns = ns + floor((s - w) * 1e9 + 0.5) s = math.tointeger(w) or w end
  s = s + ns // BILLION ns = ns % BILLION
  return {t="date", s=s, ns=ns, off=off}
end
N.mkdate = mkdate
-- nanoseconds since the epoch
function N.datens(d) return d.s * BILLION + (d.ns or 0) end
local function fmtoff(off, colon)
  off = off or 0
  local a = math.abs(off)
  return string.format("%s%02d%s%02d", off < 0 and "-" or "+", a // 3600, colon and ":" or "", a % 3600 // 60)
end
N.fmtoff = fmtoff
-- the fraction as chrono's %.f prints it: nothing, or 3, 6 or 9 digits
local function fracstr(ns)
  if ns == 0 then return "" end
  if ns % 1000000 == 0 then return string.format(".%03d", ns // 1000000)
  elseif ns % 1000 == 0 then return string.format(".%06d", ns // 1000) end
  return string.format(".%09d", ns)
end
N.fracstr = fracstr
local function fmtdate(d)
  return os.date("!%Y-%m-%dT%H:%M:%S", d.s + (d.off or 0))..fracstr(d.ns or 0)..fmtoff(d.off, true)
end
N.fmtdate = fmtdate
-- nu's filesize display: the largest metric unit, one decimal, truncated (1GiB is "1.0 GB")
local FSU = {"kB", "MB", "GB", "TB", "PB", "EB"}
local function fmtfs(b)
  if mtype(b) ~= "integer" then
    local i = math.tointeger(floor(b))
    if not i then fail("nu::shell::operator_overflow", "Operator overflow.", "filesize out of range") end
    b = i
  end
  local a = b < 0 and -b or b
  if b == math.mininteger then a = math.maxinteger end
  if a < 1000 then return b.." B" end
  local u, unit = 1, 1000
  while u < #FSU and a // 1000 >= unit do unit = unit * 1000 u = u + 1 end
  return (b < 0 and "-" or "")..(a // unit).."."..(a % unit // (unit // 10)).." "..FSU[u]
end
local DURU = {{"wk", 604800000000000}, {"day", 86400000000000}, {"hr", 3600000000000}, {"min", 60000000000}, {"sec", 1000000000}, {"ms", 1000000},
    {"µs", 1000}, {"ns", 1}}
local function fmtdur(n)
  if n == 0 then return "0sec" end
  local sign = n < 0 and "-" or "" n = math.abs(n)
  local o = {}
  for _, u in ipairs(DURU) do if n >= u[2] then local c = n // u[2] n = n - c * u[2] o[#o + 1] = c..u[1] end end
  return sign..concat(o, " ")
end
N.fmtfs, N.fmtdur = fmtfs, fmtdur

-- formatting: nuon / json / display -------------------------------------------------
-- nu quotes a string that is empty, true/false/null, a float word in any case with an optional sign
-- (inf, infinity, nan), or has a digit, a delimiter, a control character or Unicode whitespace
local NUONRES = {["true"]=1, ["false"]=1, ["null"]=1, inf=1, nan=1, infinity=1}
local USPACE = {"\u{85}", "\u{a0}", "\u{1680}", "\u{2028}", "\u{2029}", "\u{202f}", "\u{205f}", "\u{3000}"}
for c = 0x2000, 0x200a do USPACE[#USPACE + 1] = utf8.char(c) end
local function uspace(s)
  if not s:find("[\194\225\226\227]") then return false end
  for _, w in ipairs(USPACE) do if s:find(w, 1, true) then return true end end
  return false
end
local function nuonstr(s)
  local bare = s ~= "" and not s:find("[%s%c%.,:=%{%}%[%]%(%)%$#;|\"'`!?%d]") and not NUONRES[s] and not uspace(s)
  if bare then
    local w = s:gsub("^[+-]", ""):lower()
    bare = not NUONRES[w] or w == "true" or w == "false" or w == "null"
  end
  if bare then return s end
  return '"'..s:gsub('[\\"]', "\\%0"):gsub("\0", "\\0")..'"'
end
local function nuonkey(s) return nuonstr(s) end
local to_nuon
local function rangestr(v, f)
  -- `..5` starts at 0 (nu fills the start in when the range is made)
  if v.from == nil then v = {from=0, step=v.step, to=v.to, excl=v.excl, stepabs=v.stepabs} end
  if v.step == nil and v.to ~= nil and v.from ~= nil and v.to < v.from then v = {from=v.from, step=v.from - 1, to=v.to, excl=v.excl} end
  local o = (v.from ~= nil and f(v.from) or "")
  if v.stepabs then
    if v.step ~= 1 then o = o..".."..f(v.from + v.step) end
  elseif v.step ~= nil and v.step - v.from ~= 1 then o = o..".."..f(v.step) end
  o = o..(v.excl and "..<" or "..")..(v.to ~= nil and f(v.to) or "")
  return o
end
-- a float range as nu 0.117 makes it: the step is the second value minus the first, or without one, 1 (or -1)
-- for ends at least 1 apart and the power of ten below their distance for nearer ends; with a step below 1 every
-- value start + n*step is rounded half away from zero to the step's decimals (prec)
local function fexp(x) return tonumber(string.format("%.11e", x):match("e([-+]%d+)$")) end
function N.frange(from, step, to, excl)
  local f = (from or 0) + 0.0
  local inc
  if step ~= nil then inc = step - f
  elseif to == nil then inc = 1.0
  else
    local d = to - f
    if d == 0 then fail("nu::shell::range_to_countable", "Can't convert range to countable values", "can't convert to countable values") end
    inc = math.abs(d) < 1 and 10.0 ^ fexp(math.abs(d)) or 1.0
    if d < 0 then inc = -inc end
  end
  local prec = math.abs(inc) < 1 and -fexp(math.abs(inc)) or nil
  return {t="range", fl=true, from=f, step=inc, stepabs=true, prec=prec, to=to and to + 0.0, excl=excl}
end
local function fround(x, p)
  local m = 10.0 ^ p
  local r = floor(math.abs(x) * m + 0.5) / m
  if x < 0 then r = -r end
  return r
end
-- membership as nu tests it: inside the bounds and exactly start + n*step for the nearest n (no rounding)
function N.fcontains(r, x)
  if type(x) ~= "number" then return false end
  local from, inc, to = r.from, r.step, r.to
  if inc > 0 then if x < from or (to and (x > to or (r.excl and x == to))) then return false end
  elseif x > from or (to and (x < to or (r.excl and x == to))) then return false end
  return from + floor((x - from) / inc + 0.5) * inc == x
end
function N.range_norm(r)
  -- explicit step semantics: store second value as step increment
  return r
end
local CS, KS = ", ", ": "
function to_nuon(v, keys)
  local ty = type(v)
  if ty == "number" then return fmtnum(v) elseif ty == "string" then return nuonstr(v) elseif ty == "boolean" then return tostring(v) end
  local t = v.t
  if t == "null" then return "null"
  elseif t == "list" then
    if #v > 0 and istable(v) then
      local ks = v[1].k local same = #ks > 0
      for i = 2, #v do local r = v[i] if #r.k ~= #ks then same = false break end for j = 1, #ks do if r.k[j] ~= ks[j] then same = false end end end
      if same then
        local h = {} for j, k in ipairs(ks) do h[j] = nuonkey(k) end
        local rows = {} for i = 1, #v do local c = {} for j, k in ipairs(ks) do c[j] = to_nuon(v[i].v[k], keys) end rows[i] = "["..concat(c, CS).."]" end
        return "[["..concat(h, CS).."];"..CS:sub(2)..concat(rows, CS).."]"
      end
    end
    local o = {} for i = 1, #v do o[i] = to_nuon(v[i], keys) end return "["..concat(o, CS).."]"
  elseif t == "rec" then
    local o = {} for i, k in ipairs(v.k) do o[i] = nuonkey(k)..KS..to_nuon(v.v[k], keys) end return "{"..concat(o, CS).."}"
  elseif t == "dur" then return v.n.."ns" elseif t == "fs" then return v.n.."b"
  elseif t == "bin" then return "0x["..(v.s:gsub(".", function(c) return string.format("%02X", c:byte()) end)).."]"
  elseif t == "range" then return rangestr(v, fmtnum)
  elseif t == "date" then return fmtdate(v)
  elseif t == "toml-local" then return nuonstr(v.s)
  elseif t == "stream" then return to_nuon(N.collect(v), keys)
  elseif t == "bytes" then return nuonstr(N.val(v))
  elseif t == "cpv" then return cpvstr(v)
  end
  N.noserial(v)
end
-- to nuon --raw: no spaces between items
function N.to_nuon_raw(v) CS, KS = ",", ":" local ok, r = pcall(to_nuon, v) CS, KS = ", ", ": " if not ok then error(r, 0) end return r end
N.to_nuon = to_nuon

local function jstr(s)
  return '"'..s:gsub('[%c"\\]', function(c)
    if c == '"' then return '\\"' elseif c == "\\" then return "\\\\" elseif c == "\n" then return "\\n" elseif c == "\r" then return "\\r"
    elseif c == "\t" then return "\\t" elseif c == "\b" then return "\\b" elseif c == "\f" then return "\\f" end
    return string.format("\\u%04x", c:byte()) end)..'"'
end
local function to_json(v, raw, ind, lvl)
  local ty = type(v)
  if ty == "number" then if mtype(v) == "integer" then return tostring(v) end if v ~= v or v - v ~= 0 then return "null" end return fmtfloat(v, true)
  elseif ty == "string" then return jstr(v) elseif ty == "boolean" then return tostring(v) end
  local t = v.t
  if t == "null" then return "null" end
  if t == "dur" or t == "fs" then return tostring(v.n) end
  if t == "date" then return jstr(fmtdate(v)) end
  if t == "toml-local" then return jstr(v.s) end
  if t == "bin" then local o = {} for i = 1, #v.s do o[i] = v.s:byte(i) end v = list(o) t = "list" end
  if t == "stream" then v = N.collect(v) t = "list" end
  if t == "bytes" then return jstr(N.val(v)) end
  if t == "cpv" then return jstr(cpvstr(v)) end
  -- a range as the whole input is its list; inside a structure it is its text
  if t == "range" then if lvl > 0 then return jstr(rangestr(v, fmtnum)) end v = N.collect(v) t = "list" end
  local nl, pad, pad2, sep = "", "", "", ":"
  if not raw then nl = "\n" pad = string.rep(" ", ind * (lvl + 1)) pad2 = string.rep(" ", ind * lvl) sep = ": " end
  if t == "list" then
    if #v == 0 then return "[]" end
    local o = {} for i = 1, #v do o[i] = pad..to_json(v[i], raw, ind, lvl + 1) end
    return "["..nl..concat(o, ","..nl)..nl..pad2.."]"
  elseif t == "rec" then
    if #v.k == 0 then return "{}" end
    local o = {} for i, k in ipairs(v.k) do o[i] = pad..jstr(k)..sep..to_json(v.v[k], raw, ind, lvl + 1) end
    return "{"..nl..concat(o, ","..nl)..nl..pad2.."}"
  end
  N.noserial(v)
end
function N.to_json(v, raw, ind) return to_json(v, raw, ind or 2, 0) end

-- text conversion (interpolation, str join, to text on scalars)
local function to_str(v)
  local ty = type(v)
  if ty == "string" then return v elseif ty == "number" then return fmtnum(v) elseif ty == "boolean" then return tostring(v) end
  local t = v.t
  if t == "null" then return "" elseif t == "dur" then return fmtdur(v.n) elseif t == "fs" then return fmtfs(v.n)
  elseif t == "bytes" then return N.val(v) end
  if t == "range" then return rangestr(v, fmtnum) end
  if t == "date" then return fmtdate(v) end
  if t == "toml-local" then return v.s end
  if t == "closure" then return "closure" end
  if t == "stream" then v = N.collect(v) t = "list" end
  -- nu's to_expanded_string: lists and records with their items as text, strings unquoted, null empty, binary as bytes
  if t == "bin" then local o = {} for i = 1, #v.s do o[i] = v.s:byte(i) end return "["..concat(o, ", ").."]" end
  if t == "list" then local o = {} for i = 1, #v do o[i] = to_str(v[i]) end return "["..concat(o, ", ").."]" end
  if t == "rec" then local o = {} for i, k in ipairs(v.k) do o[i] = k..": "..to_str(v.v[k]) end return "{"..concat(o, ", ").."}" end
  return to_nuon(v)
end
N.to_str = to_str
-- value as one printed block (final output): scalars raw, structures as nuon
-- a binary value as nu's hex dump: a length line, then 16 bytes a line in groups of 4 and their characters
local function hexdump(s, stream)
  local o = {stream and "Length: unknown (stream)" or string.format("Length: %d (0x%x) bytes", #s, #s)}
  for at = 1, #s, 16 do
    local hx, ch = {}, {}
    for i = at, math.min(at + 15, #s) do
      local b = s:byte(i)
      local g = (i - at) // 4 + 1
      hx[g] = (hx[g] and hx[g].." " or "")..string.format("%02x", b)
      local c
      if b == 0 then c = "0" elseif b == 32 then c = " " elseif b >= 9 and b <= 13 then c = "_"
      elseif b > 32 and b < 127 then c = string.char(b) elseif b < 128 then c = "\u{2022}" else c = "\u{d7}" end
      ch[#ch + 1] = c
    end
    local h = concat(hx, "  ")
    o[#o + 1] = string.format("%08x:   ", at - 1)..h..string.rep(" ", 50 - #h).."   "..concat(ch)
  end
  return concat(o, "\n")
end
N.hexdump = hexdump
function N.display(v)
  if type(v) == "table" then
    local t = v.t
    if t == "list" or t == "rec" or t == "range" then
      return to_nuon(v)
    elseif t == "bin" then
      return hexdump(v.s, v.stream)
    end
  end
  return to_str(v)
end

-- streams ---------------------------------------------------------------------------
local function range_iter(r)
  local from, to, step = r.from or 0, r.to, r.step
  local isf = mtype(from) == "float" or (to ~= nil and mtype(to) == "float") or (step ~= nil and mtype(step) == "float")
  local inc
  if step ~= nil then inc = step - from else inc = (to ~= nil and to < from) and -1 or 1 end
  if r.step ~= nil and r.stepabs then inc = step end
  if inc == 0 then fail("nu::shell::range_to_countable", "Can't convert range to countable values", "can't convert to countable values") end
  local cur, first = from, true
  local n, prec = 0, r.prec
  return function()
    local v
    if r.fl then
      v = from + n * inc n = n + 1
      if prec then v = fround(v, prec) end
    elseif first then v = from first = false else cur = cur + inc v = cur end
    if to ~= nil then
      if inc > 0 then if v > to or (r.excl and v == to) then return nil end
      else if v < to or (r.excl and v == to) then return nil end end
    end
    if isf and mtype(v) == "integer" then v = v + 0.0 end
    return v
  end
end
local function mkstream(nx, cl) return {t="stream", nx=nx, cl=cl} end
N.stream = mkstream
function N.iter(x)
  local ty = type(x)
  if ty ~= "table" then return function() local v = x x = nil return v end end
  local t = x.t
  if t == "list" then local i = 0 return function() i = i + 1 return x[i] end
  elseif t == "stream" then return x.nx, x.cl
  elseif t == "range" then return range_iter(x)
  elseif t == "null" then return function() return nil end
  elseif t == "bytes" then return N.iter(N.val(x)) end
  local done = false return function() if done then return nil end done = true return x end
end
function N.close(x)
  if type(x) == "table" and x.t == "stream" and x.cl then
    local c = x.cl x.cl = nil c()
  elseif type(x) == "table" and x.t == "bytes" and x.cl then
    local c = x.cl x.cl = nil c()
  end
end
function N.collect(x)
  if type(x) == "table" then
    if x.t == "list" then return x end
    if x.t == "stream" or x.t == "range" then
      local nx, cl = N.iter(x) local o = list() local n = 0
      while true do local v = nx() if v == nil then break end n = n + 1 o[n] = v end
      if cl then cl() end
      return o
    end
  end
  return x
end
-- value of pipeline data: lists materialised, byte streams to string/binary
function N.val(x)
  if type(x) ~= "table" then return x end
  local t = x.t
  if t == "stream" or (t == "range" and false) then return N.collect(x) end
  if t == "bytes" then return N.bytes_val(x) end
  return x
end
function N.drain(x)
  if type(x) ~= "table" then return end
  local t = x.t
  if t == "stream" then local nx, cl = x.nx, x.cl while nx() ~= nil do end if cl then cl() end
  elseif t == "bytes" then N.bytes_val(x) end
end
-- lazy map/filter helpers for commands
function N.map(inp, f) -- f(v) -> value or nil (skip); returns stream
  local nx, cl = N.iter(inp)
  return mkstream(function() while true do local v = nx() if v == nil then return nil end local r = f(v) if r ~= nil then return r end end end,
    function() if cl then cl() end end)
end

-- equality / ordering -----------------------------------------------------------------
-- nu's ordering of all values: by type rank first, then by value. `==` is "orders equal", so records ignore key
-- order, datetimes compare instants, ranges compare start, step and end, and floats compare with a relative epsilon.
local RANK = {boolean=0, number=1, string=2, fs=3, dur=4, date=5, range=6, rec=7, list=8, closure=9, err=10, bin=11, cellpath=12, null=14}
local function rank(v)
  local ty = type(v)
  if ty ~= "table" then return RANK[ty] or 14 end
  return RANK[v.t] or 13
end
local function sgn(a, b) if a < b then return -1 elseif a > b then return 1 end return 0 end
local function fcmp(a, b)
  local prec = math.max(2.220446049250313e-16, math.max(math.abs(a), math.abs(b)) * 2.220446049250313e-16)
  if a - a == 0 and b - b == 0 and math.abs(b - a) <= prec then return 0 end
  if a ~= a or b ~= b then return nil end
  return sgn(a, b)
end
-- a range as nu holds it: start, step, end bound kind ("in", "ex" or nil for none) and end value
local function rangeparts(r)
  local from = r.from or 0
  local step
  if r.step ~= nil then step = r.stepabs and r.step or r.step - from
  else step = (r.to ~= nil and r.to < from) and -1 or 1 end
  local kind = r.to ~= nil and (r.excl and "ex" or "in") or nil
  return from, step, kind, r.to
end
N.rangeparts = rangeparts
local order
local function ordnum(a, b)
  if mtype(a) == "integer" and mtype(b) == "integer" then return sgn(a, b) end
  return fcmp(a + 0.0, b + 0.0)
end
local function ordrange(a, b)
  local af, as, ak, at = rangeparts(a)
  local bf, bs, bk, bt = rangeparts(b)
  local c = ordnum(af, bf) if c ~= 0 then return c end
  c = ordnum(as, bs) if c ~= 0 then return c end
  if ak == nil or bk == nil then
    if ak == bk then return 0 end
    return ak == nil and 1 or -1
  end
  c = ordnum(at, bt)
  if c == nil then return nil end
  if ak ~= bk and c == 0 then return ak == "in" and 1 or -1 end
  if as < 0 then c = -c end
  return c
end
local function sortedkeys(r) local ks = {} for i, k in ipairs(r.k) do ks[i] = k end table.sort(ks) return ks end
-- A time without a date compares as its text. Only serialization needs its TOML kind.
local function timetext(v)
  if type(v) == "table" and v.t == "toml-local" then return v.s end
  return v
end
function order(a, b)
  if type(a) == "table" then local t = a.t if t == "stream" then a = N.collect(a) elseif t == "bytes" then a = N.val(a) end end
  if type(b) == "table" then local t = b.t if t == "stream" then b = N.collect(b) elseif t == "bytes" then b = N.val(b) end end
  if a == nil then a = NULL end
  if b == nil then b = NULL end
  a, b = timetext(a), timetext(b)
  local ra, rb = rank(a), rank(b)
  if ra ~= rb then return ra < rb and -1 or 1 end
  local ty = type(a)
  if ty == "number" then return ordnum(a, b)
  elseif ty == "string" then return sgn(a, b)
  elseif ty == "boolean" then if a == b then return 0 end return a and 1 or -1 end
  local t = a.t
  if t == "null" or t == "err" then return 0
  elseif t == "dur" or t == "fs" then return sgn(a.n, b.n)
  elseif t == "date" then local c = sgn(a.s, b.s) if c ~= 0 then return c end return sgn(a.ns or 0, b.ns or 0)
  elseif t == "bin" then return sgn(a.s, b.s)
  elseif t == "range" then return ordrange(a, b)
  elseif t == "list" then
    for i = 1, math.min(#a, #b) do local c = order(a[i], b[i]) if c ~= 0 then return c end end
    return sgn(#a, #b)
  elseif t == "rec" then
    local ka, kb = sortedkeys(a), sortedkeys(b)
    local n = math.min(#ka, #kb)
    for i = 1, n do if ka[i] ~= kb[i] then return ka[i] < kb[i] and -1 or 1 end end
    for i = 1, n do local c = order(a.v[ka[i]], b.v[kb[i]]) if c ~= 0 then return c end end
    return sgn(#ka, #kb)
  end
  if rawequal(a, b) then return 0 end
  return sgn(tostring(a), tostring(b))
end
N.order = order
local function eq(a, b) return order(a, b) == 0 end
N.eq = eq
-- a canonical text key with record columns sorted (uniq and friends group by it)
local function sortcols(v, fold)
  if fold and type(v) == "string" then return N.recase(v, false, true) end
  if type(v) ~= "table" then return v end
  if v.t == "list" then local o = list() for i = 1, #v do o[i] = sortcols(v[i], fold) end return o end
  if v.t == "rec" then local r = rec() for _, k in ipairs(sortedkeys(v)) do rset(r, k, sortcols(v.v[k], fold)) end return r end
  return v
end
function N.key(v, fold) return to_nuon(sortcols(v, fold), true) end
-- Table groups compare instants and treat the two floating zeros as equal.
function N.groupkey(v)
  if mtype(v) == "float" and v == 0 then v = 0.0 end
  if type(v) == "table" and v.t == "date" then v = mkdate(v.s, v.ns, 0) end
  return N.key(v)
end
local function cmp(a, b, op)
  a, b = timetext(a), timetext(b)
  local ta, tb = type(a), type(b)
  if ta == "number" and tb == "number" then return a < b and -1 or (a > b and 1 or 0) end
  if ta == "string" and tb == "string" then return a < b and -1 or (a > b and 1 or 0) end
  if ta == "boolean" and tb == "boolean" then return (a == b) and 0 or (a and 1 or -1) end
  if ta == "table" and tb == "table" and a.t == b.t then
    if a.t == "dur" or a.t == "fs" then return a.n < b.n and -1 or (a.n > b.n and 1 or 0) end
    if a.t == "date" then return order(a, b) end
    if a.t == "null" then return 0 end
  end
  N.opincompat(op or "<", a, b)
end
N.cmp = cmp

-- arithmetic -----------------------------------------------------------------------------
-- operand types as nu names them in operator errors (list<int>, record<a: int>)
local function optype(v) if type(v) == "table" and (v.t == "list" or v.t == "rec") and N.describe then return N.describe(v) end return typeof(v) end
local function incompat(op, a, b)
  local x, y = optype(a), optype(b)
  fail("nu::shell::operator_incompatible_types", "Types '"..x.."' and '"..y.."' are not compatible for the '"..op.."' operator.",
      "does not operate between '"..x.."' and '"..y.."'")
end
-- an operator that takes one type only (and, or, ++ on a list): nu names the operand it cannot use
local function unsupported(op, a)
  local x = optype(a)
  fail("nu::shell::operator_unsupported_type", "The '"..op.."' operator does not work on values of type '"..x.."'.", "does not support '"..x.."'")
end
N.opunsupported, N.opincompat = unsupported, incompat
-- both operands of a one-type operator: the first that is not of that type is the unsupported one
local function need2(op, a, b, ok) if not ok(a) then unsupported(op, a) end if not ok(b) then unsupported(op, b) end end
local function isstr(v) return type(v) == "string" end
local function isbool(v) return type(v) == "boolean" end
local function isint(v) return mtype(v) == "integer" end
local OVFHELP = "Consider using floating point values for increased range by promoting operand with 'into float'. Note: float has reduced precision!"
local function ovf(what, nohelp) fail("nu::shell::operator_overflow", "Operator overflow.", what.." operation overflowed", not nohelp and OVFHELP or nil) end
local function divzero() fail("nu::shell::division_by_zero", "Division by zero.", "division by zero") end
-- a duration or filesize count from a float result: truncated toward zero (a filesize times a float rounds, as nu)
local function unitn(r, what, round)
  if mtype(r) == "integer" then return r end
  if round then r = r >= 0 and floor(r + 0.5) or -floor(-r + 0.5) else r = r >= 0 and floor(r) or -floor(-r) end
  local i = math.tointeger(r) if not i then ovf(what) end
  return i
end
-- integer division truncated toward zero, as nu's / on a duration or filesize by an int
local function tdiv(a, b)
  if a == math.mininteger and b == -1 then ovf("division", true) end
  local q = a // b if a % b ~= 0 and (a < 0) ~= (b < 0) then q = q + 1 end
  return q
end
local function add(a, b)
  local ta, tb = mtype(a), mtype(b)
  if ta == "integer" and tb == "integer" then local r = a + b if (a >= 0) == (b >= 0) and (r >= 0) ~= (a >= 0) then ovf("add") end return r end
  if ta and tb then return a + b end
  if type(a) == "string" and type(b) == "string" then return a..b end
  local x, y = type(a) == "table" and a.t, type(b) == "table" and b.t
  if x == "date" and y == "dur" then return mkdate(a.s + b.n // BILLION, (a.ns or 0) + b.n % BILLION, a.off) end
  if x == "dur" and y == "date" then return mkdate(b.s + a.n // BILLION, (b.ns or 0) + a.n % BILLION, b.off) end
  if (x == "dur" or x == "fs") and x == y then return {t=x, n=add(a.n, b.n)} end
  incompat("+", a, b)
end
local function sub(a, b)
  local ta, tb = mtype(a), mtype(b)
  if ta == "integer" and tb == "integer" then local r = a - b if (a >= 0) ~= (b >= 0) and (r >= 0) ~= (a >= 0) then ovf("subtraction") end return r end
  if ta and tb then return a - b end
  local x, y = type(a) == "table" and a.t, type(b) == "table" and b.t
  if x == "date" and y == "date" then return {t="dur", n=(a.s - b.s) * BILLION + (a.ns or 0) - (b.ns or 0)} end
  if x == "date" and y == "dur" then return mkdate(a.s - b.n // BILLION, (a.ns or 0) - b.n % BILLION, a.off) end
  if (x == "dur" or x == "fs") and x == y then return {t=x, n=sub(a.n, b.n)} end
  incompat("-", a, b)
end
local function mul(a, b)
  local ta, tb = mtype(a), mtype(b)
  if ta == "integer" and tb == "integer" then
    if a ~= 0 and b ~= 0 then
      local r = a * b
      if r // b ~= a or (a == -1 and b == math.mininteger) or (b == -1 and a == math.mininteger) then
        ovf("multiply")
      end
      return r
    end
    return 0 end
  if ta and tb then return a * b end
  local x, y = type(a) == "table" and a.t, type(b) == "table" and b.t
  if (x == "dur" or x == "fs") and tb then return {t=x, n=tb == "integer" and mul(a.n, b) or unitn(a.n * b, "multiply", x == "fs")} end
  if (y == "dur" or y == "fs") and ta then return {t=y, n=ta == "integer" and mul(a, b.n) or unitn(a * b.n, "multiply", y == "fs")} end
  incompat("*", a, b)
end
local function div(a, b)
  local ta, tb = mtype(a), mtype(b)
  if ta and tb then if b == 0 then divzero() end return a / b end
  local x, y = type(a) == "table" and a.t, type(b) == "table" and b.t
  if (x == "dur" or x == "fs") and x == y then if b.n == 0 then divzero() end return a.n / b.n end
  if (x == "dur" or x == "fs") and tb then if b == 0 then divzero() end return {t=x, n=tb == "integer" and tdiv(a.n, b) or unitn(a.n / b, "division")} end
  incompat("/", a, b)
end
local function idiv(a, b)
  local ta, tb = mtype(a), mtype(b)
  if ta and tb then
    if b == 0 then divzero() end
    if ta == "integer" and tb == "integer" then if a == math.mininteger and b == -1 then ovf("division", true) end return a // b end
    return (a // b) + 0.0 end
  local x, y = type(a) == "table" and a.t, type(b) == "table" and b.t
  if (x == "dur" or x == "fs") and x == y then if b.n == 0 then divzero() end return a.n // b.n end
  if (x == "dur" or x == "fs") and tb then if b == 0 then divzero() end return {t=x, n=a.n // b} end
  incompat("//", a, b)
end
local function mod(a, b)
  local ta, tb = mtype(a), mtype(b)
  if ta and tb then
    if b == 0 then divzero() end
    if ta == "integer" and tb == "integer" then return a % b end
    local r = math.fmod(a, b) if r ~= 0 and (r < 0) ~= (b < 0) then r = r + b end return r end
  local x, y = type(a) == "table" and a.t, type(b) == "table" and b.t
  if (x == "dur" or x == "fs") and x == y then if b.n == 0 then divzero() end return {t=x, n=a.n % b.n} end
  incompat("mod", a, b)
end
local function pow(a, b)
  local ta, tb = mtype(a), mtype(b)
  if ta == "integer" and tb == "integer" then
    if b < 0 then fail("nu::shell::incorrect_value", "Incorrect value.", "Negative exponent for integer power is unsupported; use floats instead.") end
    local r = 1 for _ = 1, b do local nr = r * a if a ~= 0 and nr // a ~= r then ovf("pow") end r = nr end return r end
  if ta and tb then return a ^ b end
  incompat("**", a, b)
end
local function concatop(a, b)
  if type(a) == "string" and type(b) == "string" then return a..b end
  if type(a) == "table" and a.t == "list" and type(b) == "table" and b.t == "list" then
    local o = list() for i = 1, #a do o[i] = a[i] end for i = 1, #b do o[#o + 1] = b[i] end return o end
  if type(a) == "table" and a.t == "bin" and type(b) == "table" and b.t == "bin" then return N.bin(a.s..b.s) end
  if type(a) == "table" and a.t == "list" then
    fail("nu::shell::operator_unsupported_type", "The '++' operator does not work on values of type '"..typeof(b).."'.", "does not support '"..typeof(b).."'",
      "if you meant to append a value to a list or a record to a table, use the `append` command or wrap the value in a list. For example: `$list ++ $value` should be `$list ++ [$value]` or `$list | append $value`.")
  end
  incompat("++", a, b)
end
local function bit(op, a, b)
  need2(op, a, b, isint)
  if op == "bit-and" then return a & b elseif op == "bit-or" then return a | b elseif op == "bit-xor" then return a ~ b
  end
  -- shifts as Rust's checked_shl/checked_shr on i64: a count outside 0..63 overflows, and bit-shr keeps the sign
  if b < 0 or b > 63 then
    fail("nu::shell::operator_overflow", "Operator overflow.", "right operand to "..op.." exceeds available bits in underlying data",
        "Limit operand to 0 <= rhs < 64")
  end
  if op == "bit-shl" then return a << b end
  if a >= 0 then return a >> b end
  return ~(~a >> b)
end
local function needbool(op, a, b) need2(op, a, b, isbool) end
-- regex: translate the common subset of Rust regex syntax to Lua patterns is lossy; use a small backtracking engine
N.re = nil
-- a pattern Rust's regex rejects too is nu's invalid_value; one the engine lacks stays its own refusal
local INVALID = {"unclosed class", "unclosed group", "nothing to repeat", "unmatched %)", "lookbehind", "backreference"}
local function reg(pat)
  if not N.re then N.re = R.need("regex") end
  local ok, r = pcall(N.re.compile, pat, true)
  if ok then return r end
  local m = type(r) == "table" and r.msg
  if type(m) == "string" then for _, w in ipairs(INVALID) do if m:find(w) then
    fail("nu::shell::invalid_value", "Invalid value", "expected a valid regular expression, but got '"..pat.."'")
  end end end
  error(r, 0)
end
N.reg = reg
local function has(a, b)
  if type(a) == "table" and a.t == "rec" then if type(b) ~= "string" then incompat("in", b, a) end return a.v[b] ~= nil end
  if type(a) == "table" and a.t == "list" then for i = 1, #a do if eq(a[i], b) then return true end end return false end
  -- nu evaluates `a has b` as `b in a`
  if type(a) == "string" then if type(b) ~= "string" then incompat("in", b, a) end return a:find(b, 1, true) ~= nil end
  unsupported("in", a)
end
local function inop(a, b)
  if type(b) == "string" then if type(a) ~= "string" then incompat("in", a, b) end return b:find(a, 1, true) ~= nil end
  if type(b) == "table" then
    if b.t == "list" or b.t == "stream" then
      local nx, cl = N.iter(b)
      while true do
        local v = nx()
        if v == nil then
          break
        end
        if eq(a, v) then
          if cl then
            cl()
          end
          return true
        end
      end
      return false
    end
    if b.t == "rec" then if type(a) ~= "string" then incompat("in", a, b) end return b.v[a] ~= nil end
    if b.t == "range" and b.fl then return N.fcontains(b, a) end
    if b.t == "range" then
      local nx = range_iter(b)
      while true do
        local v = nx()
        if v == nil then
          return false
        end
        if v == a then
          return true
        end
        if type(a) == "number" and ((b.step == nil and ((b.to or math.huge) < (b.from or 0))) and v < a or v > a) then
          if not b.to or b.to >= (b.from or 0) then
            if v > a then
              return false
            end
          end
        end
      end
    end
  end
  incompat("in", a, b)
end
N.OPS = {
  ["+"]=add, ["-"]=sub, ["*"]=mul, ["/"]=div, ["//"]=idiv, mod=mod, ["**"]=pow, ["++"]=concatop,
  ["=="]=function(a, b) return eq(a, b) end, ["!="]=function(a, b) return not eq(a, b) end,
  ["<"]=function(a, b) if a == NULL or b == NULL then return NULL end return cmp(a, b, "<") < 0 end,
  ["<="]=function(a, b) if a == NULL or b == NULL then return NULL end return cmp(a, b, "<=") <= 0 end,
  [">"]=function(a, b) if a == NULL or b == NULL then return NULL end return cmp(a, b, ">") > 0 end,
  [">="]=function(a, b) if a == NULL or b == NULL then return NULL end return cmp(a, b, ">=") >= 0 end,
  ["in"]=inop, ["not-in"]=function(a, b) return not inop(a, b) end, has=has, ["not-has"]=function(a, b) return not has(a, b) end,
  ["=~"]=function(a, b) need2("=~", a, b, isstr) return reg(b):find(a) ~= nil end,
  ["!~"]=function(a, b) need2("!~", a, b, isstr) return reg(b):find(a) == nil end,
  ["starts-with"]=function(a, b) need2("starts-with", a, b, isstr) return a:sub(1, #b) == b end,
  ["ends-with"]=function(a, b) need2("ends-with", a, b, isstr) return b == "" or a:sub(-#b) == b end,
  ["not-starts-with"]=function(a, b) need2("not-starts-with", a, b, isstr) return a:sub(1, #b) ~= b end,
  ["not-ends-with"]=function(a, b) need2("not-ends-with", a, b, isstr) return not (b == "" or a:sub(-#b) == b) end,
  xor=function(a, b) needbool("xor", a, b) return a ~= b end,
  ["bit-and"]=function(a, b) return bit("bit-and", a, b) end, ["bit-or"]=function(a, b) return bit("bit-or", a, b) end,
  ["bit-xor"]=function(a, b)
    return bit("bit-xor", a, b)
  end, ["bit-shl"]=function(a, b)
    return bit("bit-shl", a, b)
  end, ["bit-shr"]=function(a, b)
    return bit("bit-shr", a, b)
  end,
}
N.OPS["<<"] = N.OPS["bit-shl"] N.OPS[">>"] = N.OPS["bit-shr"]
N.OPS.like = N.OPS["=~"] N.OPS["not-like"] = N.OPS["!~"]
-- the compiler's check of an operator on two literals (nu rejects mismatched types at parse time): the message of a
-- type mismatch, or nil. Pure: a regex operator checks its operand types only (its pattern is compiled when it runs)
local TYPEONLY = {["=~"]=true, ["!~"]=true, like=true, ["not-like"]=true}
function N.optype(op, a, b)
  local f = N.OPS[op] if not f then return nil end
  if TYPEONLY[op] then if type(a) == "string" and type(b) == "string" then return nil end f = function() need2(op, a, b, isstr) end end
  local ok, e = pcall(f, a, b)
  if not ok and type(e) == "table" and (e.code == "nu::shell::operator_incompatible_types" or e.code == "nu::shell::operator_unsupported_type") then
    return e.msg
  end
end
function N.neg(a)
  if mtype(a) == "integer" then if a == math.mininteger then ovf("multiply") end return -a elseif mtype(a) == "float" then return -a end
  if type(a) == "table" and (a.t == "dur" or a.t == "fs") then return {t=a.t, n=-a.n} end
  -- nu negates by multiplying with -1
  unsupported("*", a)
end
function N.not_(a)
  if type(a) ~= "boolean" then
    fail("nu::shell::cant_convert", "Can't convert to boolean.", "can't convert "..typeof(a).." to boolean")
  end
  return not a
end
-- the condition of if and while
function N.cond(a) if type(a) ~= "boolean" then fail("nu::shell::type_mismatch", "Type mismatch.", "expected bool") end return a end
-- a match guard
function N.guard(a)
  if type(a) ~= "boolean" then
    fail("nu::shell::match_guard_not_bool", "Match guard not bool", "not a boolean expression", "Match guards should evaluate to a boolean")
  end
  return a
end
function N.andf(a) if type(a) ~= "boolean" then unsupported("and", a) end return a end

-- cell paths ---------------------------------------------------------------------------------
local function colerr(k)
  k = tostring(k)
  fail("nu::shell::column_not_found", "Cannot find column '"..k.."'", "column '"..k.."' is missing in one or more values",
    "If some rows have this column, try using '"..k.."?' for optional access, or pre-fill using the `default` command")
end
N.colerr = colerr
-- an index past the end of a list (n items) or binary
local function beyond(n)
  if n == 0 then fail("nu::shell::access_empty_content", "Cannot access empty content.", "content is empty") end
  fail("nu::shell::access_beyond_end", "Row number too large (max: "..(n - 1)..").", "index too large (max: "..(n - 1)..")")
end
N.beyond = beyond
N.beyond = beyond
-- an insert past the next free row of a list of n items
local function badinsert(n)
  fail("nu::shell::access_beyond_end", "Inserted at wrong row number (should be "..n..").", "can't insert at index (the next available index is "..n..")")
end
N.badinsert = badinsert
local function nopath(v) fail("nu::shell::incompatible_path_access", "Data cannot be accessed with a cell path", typeof(v).." doesn't support cell paths") end
local function getstep(v, el, strict)
  local k, opt = el.k, el.opt
  if type(v) == "table" and v.t == "stream" then v = N.collect(v) end
  if type(v) == "table" and v.t == "range" then v = N.collect(v) end
  if isnull(v) then if opt then return NULL end nopath(NULL) end
  local t = type(v) == "table" and v.t
  if t == "rec" then
    if type(k) == "number" then
      if opt then
        return NULL
      end fail("nu::shell::type_mismatch", "Type mismatch.", "Can't access record values with a row index. Try specifying a column name instead")
    end
    local r = v.v[k]
    if r == nil then
      for _, kk in ipairs(v.k) do if kk:lower() == tostring(k):lower() and false then return v.v[kk] end end
      if opt then return NULL end colerr(k)
    end
    return r
  elseif t == "list" then
    if type(k) == "number" then
      if k < 0 or k >= #v then if opt then return NULL end beyond(#v) end
      return v[k + 1]
    end
    local o = list()
    for i = 1, #v do
      local row = v[i]
      if type(row) == "table" and row.t == "rec" then
        local r = row.v[k]
        if r == nil then if opt then r = NULL else colerr(k) end end
        o[#o + 1] = r
      elseif opt then o[#o + 1] = NULL
      else colerr(k) end
    end
    return o
  elseif t == "bin" and type(k) == "number" then
    if k < 0 or k >= #v.s then if opt then return NULL end beyond(#v.s) end
    return v.s:byte(k + 1)
  end
  if opt and not strict then return NULL end
  nopath(v)
end
function N.get(v, path)
  for i = 1, #path do v = getstep(v, path[i]) if v == NULL and path[i].opt and false then end end
  return v
end
-- A grouper allows missing optional fields but rejects incompatible scalar access.
function N.getp(v, path, strict)
  local rootopt = path.rootopt
  for i = 1, #path do
    local el = path[i]
    if (rootopt or (i > 1 and path[i - 1].opt)) and isnull(v) then return NULL end
    v = getstep(v, el, strict)
  end
  return v
end
local function copyrec(r) local n = rec() for i, k in ipairs(r.k) do n.k[i] = k n.v[k] = r.v[k] end return n end
local function copylist(l) local n = list() for i = 1, #l do n[i] = l[i] end return n end
N.copyrec, N.copylist = copyrec, copylist
-- mode: "update" | "upsert" | "insert"; fn(old, existed) -> new
local function setp(v, path, idx, mode, fn)
  if idx > #path then return fn(v, true) end
  local el = path[idx] local k = el.k
  v = N.val(v)
  if type(v) == "table" and v.t == "range" then v = N.collect(v) end
  local t = type(v) == "table" and v.t
  if t == "rec" then
    if type(k) == "number" then fail("nu::shell::not_a_list", "Not a list value", "value not a list") end
    local old = v.v[k]
    local r = copyrec(v)
    if old == nil then
      if mode == "update" then if el.opt then return v end colerr(k) end
      if idx == #path then rset(r, k, fn(NULL, false)) else rset(r, k, setp(rec(), path, idx + 1, mode, fn)) end
    else
      if mode == "insert" and idx == #path then fail("nu::shell::column_already_exists", "Column already exists", "column '"..k.."' already exists") end
      r.v[k] = setp(old, path, idx + 1, mode, fn)
    end
    return r
  elseif t == "list" then
    if type(k) == "number" then
      local n = #v
      if mode == "insert" and idx == #path then
        if k > n or k < 0 then badinsert(n) end
        local old = v[k + 1]
        local r = copylist(v) table.insert(r, k + 1, fn(old == nil and NULL or old, k < n)) return r end
      if k < 0 or (k >= n and mode == "update") then beyond(n) end
      if k > n then badinsert(n) end
      local r = copylist(v)
      if k == n then r[n + 1] = fn(NULL, false) else r[k + 1] = setp(v[k + 1], path, idx + 1, mode, fn) end
      return r
    end
    local r = list()
    for i = 1, #v do
      if type(v[i]) ~= "table" or v[i].t ~= "rec" then colerr(k) end
      r[i] = setp(v[i], path, idx, mode, function(old, ex) return fn(old, ex) end)
    end
    return r
  elseif isnull(v) and mode ~= "update" and false then
  end
  if type(k) == "number" then fail("nu::shell::not_a_list", "Not a list value", "value not a list") end
  colerr(k)
end
function N.setp(v, path, mode, fn) return setp(v, path, 1, mode, fn) end
-- table update with row-wise closures: fn gets the row for closure-valued updates
function N.rejectp(v, path, idx)
  idx = idx or 1
  if idx > #path then return v end
  v = N.val(v)
  local el = path[idx] local k = el.k
  local t = type(v) == "table" and v.t
  if t == "rec" then
    if type(k) == "number" then fail("nu::shell::not_a_list", "Not a list value", "value not a list") end
    if v.v[k] == nil then if el.opt then return v end colerr(k) end
    local r = rec()
    for _, kk in ipairs(v.k) do
      if kk ~= k then rset(r, kk, v.v[kk]) elseif idx < #path then rset(r, kk, N.rejectp(v.v[kk], path, idx + 1)) end
    end
    return r
  elseif t == "list" then
    if type(k) == "number" then
      if k < 0 or k >= #v then if el.opt then return v end beyond(#v) end
      local r = list() for i = 1, #v do if i ~= k + 1 then r[#r + 1] = v[i] elseif idx < #path then r[#r + 1] = N.rejectp(v[i], path, idx + 1) end end return r
    end
    local r = list() for i = 1, #v do r[i] = N.rejectp(v[i], path, idx) end return r
  end
  if type(k) == "number" then fail("nu::shell::not_a_list", "Not a list value", "value not a list") end
  colerr(k)
end

-- environment ------------------------------------------------------------------------------------
-- nu env vars live in S.vars with x=true: v = string form (what children see), nv = native value (lists, records, ints)
local function envstr(v)
  if type(v) == "string" then return v end
  if type(v) == "table" and v.t == "list" then local o = {} for i = 1, #v do o[i] = to_str(v[i]) end return concat(o, ":") end
  return to_str(v)
end
function N.envget(S, name, opt)
  local x = S.vars[name]
  if name == "config" and not x then return R.need("vconfig").default(S) end
  if x and (x.x or x.e) then
    if x.nv ~= nil and envstr(x.nv) == x.v then return x.nv end
    if name == "PATH" or name == "Path" then local o = list() for p in (x.v..":"):gmatch("([^:]*):") do if p ~= "" then o[#o + 1] = p end end return o end
    return x.v
  end
  if opt then return NULL end
  colerr(name)
end
-- the value a nested assignment ($env.X.a = v) starts from: X, or an empty record when X is not set
function N.envbase(S, name)
  local v = N.envget(S, name, true)
  if v == NULL or v == nil then return rec() end
  return v
end
local function envlog(S, name)
  local j = S.nuj if not j then j = {} S.nuj = j end
  local x = S.vars[name]
  j[#j + 1] = {name, x and {v=x.v, x=x.x, nv=x.nv, e=x.e} or false}
end
function N.envset(S, name, val)
  if type(val) == "table" and (val.t == "closure" or val.t == "stream") then val = N.val(val) end
  if type(val) == "table" and val.t == "closure" then throw("unsupported: a closure in the environment variable '"..name.."'") end
  if name == "PWD" then fail("nu::compile::automatic_env_var_set_manually", "'PWD' cannot be changed manually.", "cannot change 'PWD' manually") end
  if name == "config" then val = R.need("vconfig").set(S, val) end
  envlog(S, name)
  local scalar = type(val) ~= "table" or val.t == "dur" or val.t == "fs"
  S.vars[name] = {v=envstr(val), x=(scalar or name == "PATH" or name == "Path") and true or nil, e=true, nv=(type(val) == "string") and nil or val}
end
function N.envdel(S, name) envlog(S, name) S.vars[name] = nil end
-- scope: undo env/cwd changes made after mark (to-be-closed value)
function N.mark(S) return #(S.nuj or {}) end
local scope_mt = {__close = function(sc)
  local S, m = sc[1], sc[2]
  local j = S.nuj if not j then return end
  for i = #j, m + 1, -1 do
    local e = j[i]
    if e[1] == "PWD" then if e[2] then vp.chdir(e[2].v) S.cwd = e[2].v end end
    S.vars[e[1]] = e[2] or nil
    j[i] = nil
  end
end}
function N.scope(S) return setmetatable({S, #(S.nuj or {})}, scope_mt) end
-- overlays: each active one's place in the journal and the order it was made active; hiding one undoes the changes
-- made while it was the top one, except to names an overlay above it changed since (the directory too, as nu)
function N.ovmark(S, key)
  local o = S.nuov if not o then o = {n = 0, m = {}} S.nuov = o end
  o.n = o.n + 1 o.m[key] = {#(S.nuj or {}), o.n}
end
function N.ovhide(S, key)
  local o = S.nuov local me = o and o.m[key]
  if not me then return end
  o.m[key] = nil
  local j = S.nuj or {}
  local hi = #j
  for _, x in pairs(o.m) do if x[2] > me[2] and x[1] < hi then hi = x[1] end end
  local later = {} for i = hi + 1, #j do later[j[i][1]] = true end
  local first, names = {}, {}
  for i = me[1] + 1, hi do local e = j[i] if first[e[1]] == nil then first[e[1]] = e[2] names[#names + 1] = e[1] end end
  for _, n in ipairs(names) do
    if not later[n] then
      envlog(S, n)
      if n == "PWD" then if first[n] then vp.chdir(first[n].v) S.cwd = first[n].v end end
      S.vars[n] = first[n] or nil
    end
  end
end
function N.envrec(S)
  local r = rec() local ks = {}
  for k, x in pairs(S.vars) do if x.x or x.e then ks[#ks + 1] = k end end
  table.sort(ks)
  for _, k in ipairs(ks) do rset(r, k, N.envget(S, k)) end
  return r
end
function N.cd(S, dir)
  local cur = S.cwd or (S.vars.PWD and S.vars.PWD.v) or vp.getcwd()
  if dir == nil then dir = S.vars.HOME and S.vars.HOME.v or "/" end
  if dir == "-" then local o = S.vars.OLDPWD if not o then throw("OLDPWD not set") end dir = o.v end
  if dir:sub(1, 1) ~= "/" then dir = cur.."/"..dir end
  local o = {} for c in dir:gmatch("[^/]+") do if c == ".." then o[#o] = nil elseif c ~= "." then o[#o + 1] = c end end
  local t = "/"..concat(o, "/")
  local st = vp.stat(t)
  if not st then fail("nu::shell::io::directory_not_found", "Directory not found", "Directory not found", "'"..t.."' does not exist") end
  if st.type ~= "d" then fail("nu::shell::io::not_a_directory", "I/O error", "Not a directory") end
  local ok, e = vp.chdir(t)
  if not ok then throw("Cannot change directory: "..tostring(e)) end
  envlog(S, "PWD") envlog(S, "OLDPWD")
  S.vars.OLDPWD = {v=cur, x=true, e=true}
  S.vars.PWD = {v=t, x=true, e=true}
  S.cwd = t
end

return N
