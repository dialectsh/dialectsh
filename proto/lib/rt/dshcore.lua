-- SPDX-License-Identifier: MIT
-- the pure part of the dsh runtime: values, operators, members of lists, maps, strings and ranges, JSON, loops, try.
-- MIT
-- No R, vp, io, os, debug or load: it runs in the shell's state (lib/rt/dsh.lua: trusted and level 2) and inside the
-- separate state of an untrusted script (lib/rt/dprelude.lua: level 3). The host gives what differs:
--   where() -> source, line of the script now;  untrusted() -> Boolean;  json() -> lib/pure/jsontext.lua;  control(e)
-- -> an error no catch takes
--   spec(o, mt) -> the registered type of an object (default: M.register's list);  iter(x, mt) -> f(x) giving a for
-- loop's values, or nil
--   memory(n) (optional) -> fails when a string of n bytes would not fit (level 3: the state's cap)
--   ucase() -> lib/pure/ucase.lua (case tables, asked for on first use);  numtext() -> lib/pure/numtext.lua (exact
-- number text)
--   source (optional) -> this file's text, from which the methods' numbers of arguments are read (ARITY)
--   lib(n) -> the function of lib/pure/<n>.lua (extensions);  libtext(n) -> its text;  libchunk(n, text) -> the
-- function of lib/pure/<n>.lua from that text, as lib(n) gives it (the parts of this file: one read for both)
--   trace(e, flags, [thread, line]...) (optional) -> records the script's frames now, for the trace of e if it ends the
--     script (M.traced); first the stacks of the async tasks e came through, each with the line where it started
local host = ...
local M = {}
local type, select, tostring, getmetatable, setmetatable, rawequal, rawget, concat, mtype, fmt = type, select, tostring, getmetatable, setmetatable, rawequal, rawget, table.concat, math.type, string.format
local LIST, MAP, RANGE, PBOX, THROWN = {__name = "list"}, {__name = "map"}, {__name = "range"}, {}, {__name = "thrown"}
M.LIST, M.MAP, M.RANGE, M.PBOX, M.THROWN = LIST, MAP, RANGE, PBOX, THROWN
-- the options box of a call (spec/16 L1): name = value pairs, made only by the compiler (__d.N), never seen by a script
M.NBOX = {__name = "options"}
-- a range {a, b, incl, s}: s the step (1 when absent; negative for downTo, which includes b). rb: first, last bound,
-- step
-- (a until -2^63 is empty: 1, 0 stands for it)
local function rb(r)
  local s = r.s or 1
  if s > 0 then
    if r.incl then return r.a, r.b, s end
    if r.b == math.mininteger then return 1, 0, s end
    return r.a, r.b - 1, s
  end
  return r.a, r.b, s
end
M.rb = rb
-- stream function -> its closer, never seen by scripts
local STREAMCLOSE = setmetatable({}, {__mode = "k"})
M.STREAMCLOSE = STREAMCLOSE
-- run { }.stream(): the command's lines as a Sequence (spec/16 §15.3), owned: leaving a loop early, a terminal
-- operation's end or the script's end closes it, which ends the command
function M.streamseq(f)
  local close = STREAMCLOSE[f]
  local SQ = M.ext("dseq")
  return SQ.seq(
    SQ.source(function()
      local l = f()
      if l == nil then return nil end
      return true, l
    end, close
      and function()
        local mt = getmetatable(close)
        if mt and mt.__close then
          mt.__close(close)
        elseif type(close) == "function" then
          close()
        end
      end)
  )
end
local CONTROL = {sig = true, exit = true, cancel = true, ret = true}
-- memory(n): a string of n bytes fits, or it fails
local untrusted, where, hostcontrol, iter, memory = host.untrusted, host.where, host.control, host.iter, host.memory
-- registered object types: metatable -> {name, get = {p = f(o)}, any = f(o, n), set = {p = f(o, n, v)}, setany = f(o,
-- n, v), m = {n = f(o, …)}, str = f(o)}.
-- Script code reaches members of objects only through these lists; other tables and userdata are opaque when untrusted.
local OBJ = setmetatable({}, {__mode = "k"})
M.objects = OBJ
function M.register(mt, s)
  OBJ[mt] = s
  return mt
end
-- the host's handles, then this state's own (stdin)
local spec = host.spec and function(o, m) return host.spec(o, m) or OBJ[m] end or function(_, m) return OBJ[m] end
-- a value whose metatable names the module that registers it (__ext), and that came here before the module was
-- loaded (a Table or a Row copied from a strand): the module is loaded, then asked again
do
  local spec0 = spec
  spec = function(o, m)
    local s = spec0(o, m)
    if s or type(m) ~= "table" then return s end
    local e = rawget(m, "__ext")
    if type(e) ~= "string" or M.EXT[e] then return nil end
    M.ext(e)
    return spec0(o, m)
  end
end
local MAXSTR = 1 << 26                           -- the longest string repeat, pad, replace and format make (and SQLite when untrusted)
M.MAXSTR = MAXSTR
local function control(e)
  return type(e) == "table" and CONTROL[e.k] or hostcontrol ~= nil and hostcontrol(e)
end
M.control = control

-- messages raised here carry the script's line
local function fail(m)
  local s, l = where()
  error((s and s .. ":" .. l .. ": " or "") .. m, 0)
end
local function failat(line, m)
  local s = where()
  error((s and s .. ":" .. line .. ": " or "") .. m, 0)
end
-- the steps from a to z of a range that is not empty, and the remainder: z - a, read unsigned, by |s| (z - a of two
-- Ints passes 63 bits but never 64); nil, nil for an empty one
local function rsteps(a, z, s)
  if (s > 0 and z < a) or (s < 0 and z > a) then return nil end
  local d
  if s > 0 then
    d = z - a
  else
    d, s = a - z, -s
  end
  if d >= 0 then return d // s, d % s end
  local q = ((d >> 1) // s) << 1
  local r = d - q * s
  if not math.ult(r, s) then q, r = q + 1, r - s end
  return q, r
end
M.rsteps = rsteps
local function rsize(r)
  local q = rsteps(rb(r))
  if not q then return 0 end
  if not math.ult(q, math.maxinteger) then
    fail("the range has more elements than fit in 64 bits, so no size; loop over it with for")
  end
  return q + 1
end
local function room(n, what)
  if n > MAXSTR then fail(what .. ": the result would be longer than " .. MAXSTR .. " bytes") end
end
M.room = room
-- a part of this file kept in lib/pure/<n>.lua (CODE-SHAPE.md: the file is split by topic): loaded at once, where its
-- code was, as an extension is, with M and I, the locals of this file it uses (host.libchunk(n, text)(M, I)); its
-- text is kept for ARITY, which reads it after this file's
local PARTS = {}
local function part(n, I)
  local t = host.libtext(n)
  PARTS[#PARTS + 1] = t
  return host.libchunk(n, t)(M, I)
end

-- numbers (spec/10 "Numbers"): exact by default. An Int is a Lua integer, the full signed 64 bits (-2^63 to 2^63 - 1).
-- A Rational p/q is a box {neg, |p|, q}: reduced, 1 <= |p| <= 2^63 - 1 (so negation never fails), 2 <= q <= 2^63 - 1.
-- Boxes are interned per state (INTERN[signed p][q]), so raw == and map keys see one form per value, and an Int never
-- equals a Rational. Every constructor goes through pack, which gives an Int for a whole value. -2^63 is the one Int
-- with no fraction form (its magnitude does not fit): where it would need one the result is past the range anyway,
-- except a product or quotient, which halves it first (mulx). A Double (a Lua float) comes only by request
-- (toDouble()). A result that does not fit is an error, never a rounding.
local MAXI, MININT = math.maxinteger, math.mininteger
-- private: only pack makes one
local BOX = {__name = "rational"}
-- getmetatable still answers BOX; setmetatable on a box fails
BOX.__metatable = BOX
-- signed p -> a row {q -> its box}, both weak in their values; BOX.rows[box] (weak keys: an ephemeron) holds its row,
-- so the row lives while one of its boxes does and goes with the last. The box itself is only {neg, |p|, q}: it crosses
-- to a strand as that (vp.xtype "dshnum.Rational", lib/rt/dsh.lua) and is interned again there (__xintern)
local INTERN = setmetatable({}, {__mode = "v"})
BOX.rows = setmetatable({}, {__mode = "k"})
local function isint(x) return mtype(x) == "integer" end
local function israt(x) return getmetatable(x) == BOX end
local function isexact(x) return mtype(x) == "integer" or getmetatable(x) == BOX end
-- an Int or a Rational
local function isnum(x) return type(x) == "number" or getmetatable(x) == BOX end
local function bitlen(x)
  local n = 0
  if x >= 1 << 32 then
    x = x >> 32
    n = 32
  end
  if x >= 1 << 16 then
    x = x >> 16
    n = n + 16
  end
  while x > 0 do
    x = x >> 1
    n = n + 1
  end
  return n
end
local function gcd(a, b)
  while b ~= 0 do
    a, b = b, a % b
  end
  return a
end
local function umul(x, y)
  if y ~= 0 and x > MAXI // y then return nil end
  return x * y
end
-- x, y >= 0; nil past 2^63 - 1
-- the overflow error (below)
local numover
-- an exact value -> neg, |p|, q; -2^63 has no |p|: an overflow
local function parts(x)
  if type(x) == "table" then return x[1], x[2], x[3] end
  if x < 0 then
    if x == MININT then numover(nil, x) end
    return true, -x, 1
  end
  return false, x, 1
end
-- neg, |p|, q (reduced, 0 <= p, 1 <= q, both at most 2^63 - 1) -> the exact value: an Int or a box
local function pack(neg, p, q)
  if q == 1 then return neg and -p or p end
  if p == 0 then return 0 end
  local s = neg and -p or p
  local row = INTERN[s]
  if not row then
    row = setmetatable({}, {__mode = "v"})
    INTERN[s] = row
  end
  local b = row[q]
  if not b then
    b = setmetatable({neg, p, q}, BOX)
    row[q] = b
    BOX.rows[b] = row
  end
  return b
end
local function ratio(neg, p, q)
  if p == 0 then return 0 end
  local g = gcd(p, q)
  return pack(neg, p // g, q // g)
end
-- p, q >= 0, q > 0
-- a copy of a box from another state (core/vp.c xtset): this state's own box of that value, or an error for a copy
-- that is no Rational
function BOX.__xintern(c)
  local neg, p, q = rawget(c, 1), rawget(c, 2), rawget(c, 3)
  if type(neg) ~= "boolean" or mtype(p) ~= "integer" or mtype(q) ~= "integer" or p < 1 or q < 2 or gcd(p, q) ~= 1 then
    error("a value from another strand has a bad form", 0)
  end
  return pack(neg, p, q)
end
M.isint, M.israt, M.parts, M.pack, M.ratio, M.isexact, M.isnum, M.BOX = isint, israt, parts, pack, ratio, isexact, isnum, BOX
-- NUMM: members of numbers; dectext: the text of a number with n places (below); NT: helpers of numbers (shortest,
-- sci, glayout, widesum, wholeidx, textdouble, reader), one table because this chunk is at Lua's limit of 200 locals
local NUMM, dectext, NT = {}, nil, {}
-- wide numbers, exact comparison, the nearest Double, the shortest text of a Double: lib/pure/dwide.lua, a part
local big, btrim, bmul, badd, bsub, bcmp, bdiv, bdivw, bint, addp, mulp, todouble, ncmp
do
  local r = part("dwide", {
    NT = NT, MAXI = MAXI, MININT = MININT, isint = isint, bitlen = bitlen, gcd = gcd, umul = umul, parts = parts,
    pack = pack, ratio = ratio
  })
  big, btrim, bmul, badd, bsub, bcmp, bdiv, bdivw, bint = r.big, r.btrim, r.bmul, r.badd, r.bsub, r.bcmp, r.bdiv, r.bdivw, r.bint
  addp, mulp, todouble, ncmp = r.addp, r.mulp, r.todouble, r.ncmp
end
-- the text of a number: an integer as itself; a rational with a finite decimal form as that (1/2 is 0.5), else p/q
local function numstr(x)
  if mtype(x) == "integer" or getmetatable(x) == BOX then
    if mtype(x) == "integer" then return tostring(x) end
    local neg, p, q = parts(x)
    local s = neg and "-" or ""
    local q2, k2, k5 = q, 0, 0
    while q2 % 2 == 0 do
      q2 = q2 // 2
      k2 = k2 + 1
    end
    while q2 % 5 == 0 do
      q2 = q2 // 5
      k5 = k5 + 1
    end
    if q2 ~= 1 then return s .. p .. "/" .. q end
    if q > MAXI // 10 then return dectext(x, math.max(k2, k5)) end
    -- exactly that many places; r * 10 below would pass 64 bits
    local o, r = {s, tostring(p // q), "."}, p % q
    while r ~= 0 do
      r = r * 10
      o[#o + 1] = tostring(r // q)
      r = r % q
    end
    return concat(o)
  end
  if x ~= x then
    return "NaN"
  elseif x == math.huge then
    return "Infinity"
  elseif x == -math.huge then
    return "-Infinity"
  end
  local s = NT.shortest(x)
  if not s:find("[%.eEn]") then s = s .. ".0" end
  return s
end
M.numstr = numstr
-- where an integer must be and a fraction came: name Kotlin's integer division and rounding
local function fracway(x)
  if israt(x) then
    return "; '/' is exact: for integer division write a div b (a.floorDiv(b) rounds down), or round: x.roundToInt()"
  end
  return ""
end
-- does a rational have a finite decimal form?
function M.finite(x)
  if not israt(x) then return true end
  local _, _, q = parts(x)
  while q % 2 == 0 do
    q = q // 2
  end
  while q % 5 == 0 do
    q = q // 5
  end
  return q == 1
end
-- an integer from outside (text, JSON, SQL, a Double): within dsh's integers, or an error that says so
local function int64(n, what)
  if mtype(n) == "float" then
    local i = n == math.floor(n) and n >= -2.0 ^ 63 and n < 2.0 ^ 63 and math.tointeger(n)
    if i then return i end
  elseif mtype(n) == "integer" then
    return n
  end
  fail((what and what .. ": " or "") .. numstr(n)
    .. " does not fit in dialectsh's integers (64 bits, -9223372036854775808 to 9223372036854775807); keep it as text, or x.toDouble()")
end
M.int64 = int64
-- text -> the exact number: the compiler's reader for literals (lib/pure/numtext.lua, from the host), so a literal and
-- its
-- text read alike; the bounds are on the reduced value
-- text shaped as a number, whatever its size (and a/0 too): the grammar of lib/pure/numtext.lua's shape, which M.parse
-- and the compiler's hints read too
-- (the reader, asked for on first use)
function NT.text()
  local X = NT.reader or host.numtext()
  NT.reader = X
  return X
end
function M.numshape(t) return NT.text().shape(t) ~= nil end
-- -> the value, or nil and whether the text reads as a number all the same, one too large or too small to keep exactly
-- ("1e20", "1e400", 99999999999999999999/3): such text is still a number to '+' and '==' (spec/10); a/0 is none
function M.parse(t)
  -- an Int as Lua reads it (-2^63 too, whose magnitude no fraction holds); one past 64 bits Lua reads as a Double
  local w = t:match("^%s*([+-]?%d+)%s*$")
  if w then
    local n = tonumber(w)
    if mtype(n) == "integer" then return n end
  end
  local X = NT.text()
  local k, sign, a, b, ex = X.shape(t)
  if k == "fraction" then
    local p, q = X.fraction(a, b, sign == "-")
    if not p then return nil, b:find("[1-9]") ~= nil end
    return ratio(sign == "-", p, q)
  end
  if not k then return nil end
  local p, q = X.decimal(a, b, ex, sign == "-")
  if not p then return nil, true end
  return ratio(sign == "-", p, q)
end
-- (op nil: -2^63 where an exact result needs its fraction form)
function numover(op, a, b, rat)
  if op == nil then
    fail("number overflow: " .. tostring(a)
      .. " (-2^63) has no fraction form (a numerator is at most 2^63 - 1), so this exact result does not fit; for an approximate value convert first: x.toDouble()")
  end
  if not rat and isint(a) and (b == nil or isint(b)) then
    fail("integer overflow: the result of '" .. op
      .. "' does not fit in 64 bits (-9223372036854775808 to 9223372036854775807); for an approximate value convert first: x.toDouble()")
  end
  fail("number overflow: the exact result of "
    .. (b == nil and op .. numstr(a) or numstr(a) .. " " .. op .. " " .. numstr(b))
    .. " is too large to keep exactly (dialectsh keeps a numerator and a denominator of 64 bits each); convert one operand first: x.toDouble() (approximate), or round: x.decimal(n)")
end
M.overflow = function(op) numover(op, 0) end
-- an operand beside a Double: the nearest Double (Kotlin's 1 + 0.5 is a Double too)
local function asdouble(x) return todouble(x) end
M.asdouble = asdouble

local function kind(x)
  local t = type(x)
  if x == nil then return "null" end
  if t == "table" or t == "userdata" then
    local m = getmetatable(x)
    local s = m ~= nil and spec(x, m)
    if s then
      return (s.name:find("^[aeiouAEIOU]") and "an " or s.name:find("^http") and "an " or "a ") .. s.name
    end
    return m == LIST and "a list"
      or m == MAP and (x.cls and (x.cls:find("^[AEIOU]") and "an " or "a ") .. x.cls or "a map")
      or m == RANGE and "a range"
      or type(m) == "table" and type(rawget(m, "__name")) == "string" and "a " .. rawget(m, "__name") or "an object"
  end
  if t == "number" then
    return isint(x) and "an integer" or mtype(x) == "integer" and "a rational" or "a Double"
  end
  if t == "string" then return "a string" end
  if t == "boolean" then return "a Boolean" end
  return "a " .. t
end
M.kind = kind
M.fail, M.failat = fail, failat

-- values --------------------------------------------------------------------
local function newlist(n) return setmetatable({n = n or 0}, LIST) end
local function L(...)
  local t = {n = select("#", ...), ...}
  return setmetatable(t, LIST)
end
local function newmap() return setmetatable({k = {}, v = {}, i = {}}, MAP) end
-- a whole Double as a map key is the integer (1.0 is 1), as before; another Double stays a Double key
-- a lookup key no map holds
local NOKEY = {}
local function keyof(k, lookup)
  if lookup and ((type(k) == "table" and getmetatable(k) ~= BOX) or type(k) == "userdata" or type(k) == "function") then
    -- no key is one: null would be a quiet answer
    local entry = getmetatable(k) == MAP and k.entry
    if lookup == "has" and not entry then return NOKEY end
    -- k in m, containsKey: false is exact, but an entry was meant as its key
    fail("a map key is a string, number or Boolean, not " .. kind(k)
      .. (entry and "; for (e in m) gives entries: e.key and e.value, or for ((k, v) in m)"
        or getmetatable(k) == LIST and "; for a list, a joined string can be the key: k.joinToString(\",\")" or ""))
  end
  if mtype(k) == "float" and k == math.floor(k) then
    if k >= -2.0 ^ 63 and k < 2.0 ^ 63 then return math.tointeger(k) end
    if lookup then return NOKEY end
    if k == k and k ~= math.huge and k ~= -math.huge then
      fail("a map key cannot be the Double " .. numstr(k)
        .. " (a whole number past the Ints, 2^63 or more); use a string key")
    end
  end
  if mtype(k) == "float" then
    -- 0.5 from JSON and the literal 0.5 (exact) are equal but would be two keys
    fail("a map key cannot be the Double " .. numstr(k)
      .. ": it has a fraction part, and an equal exact number (the literal " .. numstr(k)
      .. ") would be another key; make it exact: x.decimal(n), or a string key: x.toString()")
  end
  return k
end
M.keyof = keyof
local function put(m, k, v)
  if k == nil then fail("a map key cannot be null") end
  if k ~= k then fail("a map key cannot be NaN") end
  if (type(k) == "table" and getmetatable(k) ~= BOX) or type(k) == "userdata" or type(k) == "function" then
    -- they would compare by identity: refused
    fail("a map key is a string, number or Boolean, not " .. kind(k)
      .. (getmetatable(k) == LIST and "; for a list, a joined string can be the key: k.joinToString(\",\")" or ""))
  end
  if mtype(k) == "float" then k = keyof(k) end
  if not m.i[k] then
    local n = #m.k + 1
    m.k[n] = k
    m.i[k] = n
  end
  m.v[k] = v
end
-- the characters of a string (clen, csub, cindex, cfind ...): lib/pure/dchar.lua, a part of this file
local sbyte, cend, clen, csub, cindex, cstart, cfind
do
  local r = part("dchar", {})
  sbyte, cend, clen, csub, cindex, cstart, cfind = r.sbyte, r.cend, r.clen, r.csub, r.cindex, r.cstart, r.cfind
end
-- members of lists, maps, strings (filled below)
local LM, MMETH, SM, MPROP = {}, {}, {}, {}
local mapget, mapset
-- keyed reads of maps, islist, ismap, tolist, and str, the text of a value: lib/pure/dval.lua, a part of this file
local mget, twin, uget, mdel, MM, str, islist, ismap, tolist
do
  local r = part("dval", {
    untrusted = untrusted, spec = spec, BOX = BOX, LIST = LIST, MAP = MAP, RANGE = RANGE, THROWN = THROWN,
    NOKEY = NOKEY, fail = fail, isint = isint, keyof = keyof, kind = kind, numstr = numstr, put = put,
    newlist = newlist, newmap = newmap, rb = rb, rsize = rsize, room = room
  })
  mget, twin, uget, mdel, MM, str = r.mget, r.twin, r.uget, r.mdel, r.MM, r.str
  islist, ismap, tolist = r.islist, r.ismap, r.tolist
end

-- operators -------------------------------------------------------------------
local function num(x, op)
  if type(x) ~= "number" and getmetatable(x) ~= BOX then
    fail("'" .. op .. "' needs numbers, not " .. kind(x)
      .. (type(x) == "string" and op == "*" and "; a repeated string is s.repeat(n)"
        or type(x) == "string" and op == "%" and "; to format write \"%s\".format(x)" or ""))
  end
  return x
end
-- a Groovy, Python, JavaScript or old Kotlin name's dialectsh spelling (lib/pure/othername.lua, which the compiler
-- reads too), else the closest member name ("did you mean"), for "has no method"
local function othername(n, k)
  local h = M.purelib("othername")[k][n]
  if h then return "; dialectsh script says " .. h end
  local t = k == "string" and SM or k == "list" and LM or k == "map" and MMETH or k == "number" and NUMM
  local w = t and M.purelib("suggest").near(n, t)
  return w and "; did you mean '" .. w .. "'?" or ""
end
-- the part every script shares; each script gets a copy with its own I/O
local D = {}
-- run { }.stream() in generated code (lib/dsh/run.lua); level 3 hands it the Sequence lib/rt/dprelude.lua made already
function D.streamseq(f)
  if type(f) == "function" then return M.streamseq(f) end
  return f
end
function D.L(...) return L(...) end
function D.M(...) return MM(...) end
function D.Lx(...)
  local o = newlist()
  for i = 1, select("#", ...) do
    local l = select(i, ...)
    for j = 1, l.n do
      o.n = o.n + 1
      o[o.n] = l[j]
    end
  end
  return o
end
function D.Mx(...)
  local o = newmap()
  for i = 1, select("#", ...) do
    local m = select(i, ...)
    for _, k in ipairs(m.k) do put(o, k, m.v[k]) end
  end
  return o
end
-- json { } objects are maps read from data (spec/10): no member properties, as parseJson's
function D.JM(...)
  local m = MM(...)
  m.data = true
  return m
end
function D.JMx(...)
  local m = D.Mx(...)
  m.data = true
  return m
end
function D.P(x) return setmetatable({x}, PBOX) end
-- a sql value that is the whole of an IN ( ) list: a list there is bound as one JSON text (lib/rt/dsh.lua sqltext)
function D.PI(x) return setmetatable({x, true}, PBOX) end
function M.unbox(x)
  if getmetatable(x) == PBOX then return true, x[1] end
  return false
end
function D.nop() end
-- the parts of spec/16 that have a name but no body yet (blocks cli and sel, prelude stubs)
function D.notbuilt(what)
  local w, h = what:match("^(.-)(;.*)$")
  fail((w or what) .. ": not built yet" .. (h or ""))
end
-- the lazy extension loader (spec/16 §12): lib/pure/<n>.lua returns function(M) -> its module, loaded on first use by
-- a member or a prelude name, so start-up does not grow. host.lib(n) gives the chunk's function (level 3: through the
-- bridge)
M.EXT = {}
function M.ext(n)
  local e = M.EXT[n]
  if not e then
    e = host.lib(n)(M)
    M.EXT[n] = e
  end
  return e
end
-- a pure module that is no extension of M (the table store, lib/pure/tstore.lua and its parts): loaded once per state
do
  local PL = {}
  function M.purelib(n)
    local e = PL[n]
    if e == nil then
      e = host.lib(n)
      PL[n] = e
    end
    return e
  end
end
-- owned objects (spec/16 L3): what a script opened and must close (a Sequence source with a close). One registry per
-- script (M.owner, set by its environment), drained at every end of it: after tasks and onExit, on exit(), an error, a
-- signal.
-- at: each object's order of owning, so the drain closes the newest first (spec/16 §3, §6.7)
function M.newowner() return {set = {}, at = {}, n = 0, k = 0} end
M.owner = M.newowner()
function M.own(o, close)
  local r = M.owner
  r.set[o] = close
  r.n = r.n + 1
  r.k = r.k + 1
  r.at[o] = r.k
  return r
end
function M.disown(r, o)
  local c = r.set[o]
  if c then
    r.set[o] = nil
    r.at[o] = nil
    r.n = r.n - 1
  end
  return c
end
-- close all, newest first (each close under pcall); -> how many were open, the first close's error
function M.drain(r)
  local l, at = {}, r.at
  for o in pairs(r.set) do l[#l + 1] = o end
  local first
  table.sort(l, function(a, b) return at[a] > at[b] end)
  for i = 1, #l do
    local c = M.disown(r, l[i])
    if c then
      local ok, e = pcall(c)
      if not ok and first == nil then first = e end
    end
  end
  return #l, first
end
-- databases, Bytes, File, async tasks, prelude objects, data classes, hoisted functions: lib/pure/dobjs.lua, a part
local CLS, regclass
do
  local r = part("dobjs", {
    host = host, where = where, D = D, OBJ = OBJ, fail = fail, failat = failat, islist = islist, ismap = ismap,
    isnum = isnum, kind = kind, newmap = newmap, put = put, room = room, cindex = cindex
  })
  CLS, regclass = r.CLS, r.regclass
end
-- arithmetic, comparison, equality and 'in': lib/pure/darith.lua, a part of this file
local uparts, eq, mixed
do
  local r = part("darith", {
    memory = memory, spec = spec, D = D, NT = NT, OBJ = OBJ, BOX = BOX, LIST = LIST, MAP = MAP, RANGE = RANGE,
    NOKEY = NOKEY, MAXI = MAXI, MININT = MININT, fail = fail, numover = numover, isexact = isexact, isint = isint,
    israt = israt, isnum = isnum, islist = islist, ismap = ismap, kind = kind, numstr = numstr, str = str,
    keyof = keyof, twin = twin, num = num, parts = parts, pack = pack, ratio = ratio, gcd = gcd, asdouble = asdouble,
    ncmp = ncmp, addp = addp, mulp = mulp, umul = umul, rb = rb, rsteps = rsteps, cfind = cfind, newlist = newlist,
    newmap = newmap, put = put, big = big, bcmp = bcmp, bdiv = bdiv, bdivw = bdivw, bint = bint, bmul = bmul,
    bsub = bsub, btrim = btrim
  })
  uparts, eq, mixed = r.uparts, r.eq, r.mixed
end
-- sets of values, ranges, templates, 'is', declared types, abs ... ln: lib/pure/dops.lua, a part of this file
local CMDT = part("dops", {
  where = where, control = control, memory = memory, spec = spec, D = D, LM = LM, BOX = BOX, LIST = LIST, MAP = MAP,
  RANGE = RANGE, THROWN = THROWN, MININT = MININT, fail = fail, numover = numover, isexact = isexact, isint = isint,
  israt = israt, isnum = isnum, islist = islist, kind = kind, numstr = numstr, str = str, fracway = fracway, num = num,
  ratio = ratio, asdouble = asdouble, todouble = todouble, ncmp = ncmp, rb = rb, rsteps = rsteps, eq = eq, mixed = mixed
}).CMDT
-- members -----------------------------------------------------------------------
-- an index: an integer, or a whole Double (as [i] takes one: a JSON number); the same rule for every index
function NT.wholeidx(i)
  if mtype(i) == "float" and i == math.floor(i) and math.tointeger(i) then return math.tointeger(i) end
  return i
end
local function idx0(i, n, what)
  i = NT.wholeidx(i)
  if not isint(i) then
    fail("an index is an integer, not " .. kind(i) .. (isnum(i) and " (" .. numstr(i) .. ")" or "") .. fracway(i))
  end
  if i < 0 or i >= n then
    fail("index " .. i .. " is out of range (" .. (what or "size") .. " " .. n .. ")"
      .. (i < 0
          and "; use xs.last() for the last element or xs[xs." .. (what or "size") .. " - n] to count from the end"
        or ""))
  end
  return i + 1
end
function D.idx(o, i)
  local m = getmetatable(o)
  if m == LIST then return o[idx0(i, o.n)] end
  if m == MAP then
    if o.cls then return mapget(o, i) end
    return uget(o, i)
  end
  -- a record: its fields only, as with '.'
  if type(o) == "string" then
    local p = idx0(i, clen(o), "length")
    return csub(o, p - 1, p)
  end
  if o == nil then fail("null cannot be indexed; use ?.") end
  local s = m ~= nil and spec(o, m)
  if s and s.idx then return s.idx(o, i) end
  -- env["X"], with a string index
  if s and s.any and type(i) == "string" then return D.get(o, i) end
  fail(kind(o) .. " cannot be indexed")
end
-- a list or map read from a Row (spec/16 §15.2) is read-only at every depth (o.ro): a change
-- would be lost, so the writers below and the methods that change one (M.ROLM, M.ROMM) refuse it
M.ROMSG = "a Row's values are read-only: this change would be lost (the Row keeps its own data); r.toMap() gives a copy you can change, r.copy(name = …) a new Row, t.update(\"name\") { … } a new Table"
M.ROLM = {
  add = true, addAll = true, remove = true, removeAll = true, removeIf = true, retainAll = true, removeAt = true,
  removeLast = true, removeFirst = true, clear = true, set = true, sort = true, sortBy = true, sortDescending = true,
  sortByDescending = true, sortWith = true, reverse = true, shuffle = true, fill = true
}
M.ROMM = {put = true, remove = true, getOrPut = true, putAll = true, clear = true, putIfAbsent = true}
function D.seti(o, i, v)
  local m = getmetatable(o)
  if (m == LIST or m == MAP) and o.ro then fail(M.ROMSG) end
  if m == LIST then
    o[idx0(i, o.n)] = v
    return
  end
  if m == MAP then
    if o.entry and (i == "key" or i == "value") then fail(M.ENTRYSET:format(i)) end
    if o.cls then
      mapset(o, i, v)
      return
    end
    put(o, i, v)
    return
  end
  local s = m ~= nil and spec(o, m)
  if s and s.setany and type(i) == "string" then
    D.setf(o, i, v)
    return
  end
  -- env["X"] = …
  fail(kind(o) .. " cannot be changed by index")
end
function D.get(o, n)
  if o == nil then fail("null has no '" .. n .. "'; use ?." .. n) end
  local t, m = type(o), getmetatable(o)
  if t == "string" then
    if n == "length" then
      return clen(o)
    elseif n == "byteLength" then
      return #o
    elseif n == "message" then
      return o
    end
    fail("a string has no property '" .. n .. "'"
      .. (SM[n] and "; it is a method: write ." .. n .. "()" or n == "size" and "; its length is .length"
        or (n == "key" or n == "value") and "; a map's lambda gets two names: { k, v -> … }, or use m.entries"
        or M.thrownway(n) ~= "" and M.thrownway(n) or othername(n, "string")))
  end
  if m == LIST then
    if n == "size" then
      return o.n
    elseif n == "lastIndex" then
      return o.n - 1
    elseif n == "indices" then
      return D.range(0, o.n, false)
    end
    fail("a list has no property '" .. n .. "'"
      .. (LM[n] and "; it is a method: write ." .. n .. "()" or n == "length" and "; its length is .size" or ""))
  end
  if m == MAP then return mapget(o, n) end
  if m == RANGE then
    if n == "first" then
      return o.a
    elseif n == "size" then
      return rsize(o)
    elseif n == "last" then
      local a, z, s = rb(o)
      local q = rsteps(a, z, s)
      if not q then fail("the range " .. str(o) .. " is empty: it has no last") end
      return a + q * s
    end
    fail("a range has no property '" .. n .. "'")
  end
  if m == THROWN then
    if n == "message" then return str(o.value) end
    return D.get(o.value, n)
  end
  local s = spec(o, m)
  if s then
    local g = s.get and s.get[n]
    if g then return g(o) end
    if s.any then return s.any(o, n) end
    fail(kind(o) .. " has no property '" .. n .. "'")
  end
  fail(kind(o) .. " has no property '" .. n .. "'" .. M.thrownway(n))
end
function D.sget(o, n)
  if o == nil then return nil end
  return D.get(o, n)
end
M.ENTRYSET = "an entry is a copy: setting its %s would not change the map (Kotlin's MutableEntry writes through); write m[e.key] = …"
function D.setf(o, n, v)
  local m = getmetatable(o)
  if m == MAP then
    if o.ro then fail(M.ROMSG) end
    if o.entry and (n == "key" or n == "value") then fail(M.ENTRYSET:format(n)) end
    mapset(o, n, v)
    return
  end
  local s = spec(o, m)
  if s then
    local f = s.set and s.set[n] or s.setany
    if f then
      f(o, n, v)
      return
    end
  end
  -- one access path in both modes
  fail(kind(o) .. " has no property '" .. n .. "' to set")
end
local ops = {add = D.add, sub = D.sub, mul = D.mul, div = D.div, mod = D.mod}
function D.upd(o, i, op, v) D.seti(o, i, ops[op](D.idx(o, i), v)) end
function D.updf(o, n, op, v) D.setf(o, n, ops[op](D.get(o, n), v)) end
-- a default is for an omitted argument only (spec/10): a given null comes to a defaulted parameter as NUL (a direct
-- call: D.giv;
-- the fun as a value, D.fv, one per fun: by DEFP, its defaulted positions, for every caller, library methods too)
do
  local NUL, DEFP, FV = setmetatable({}, {
    __name = "absent"
  }), setmetatable({}, {__mode = "k"}), setmetatable({}, {__mode = "k"})
  D.NUL = NUL
  function D.giv(x)
    if x == nil then return NUL end
    return x
  end
  function D.defs(f, m)
    DEFP[f] = m
    return f
  end
  local function marked(m, ...)
    local n, a = select("#", ...), table.pack(...)
    for i = 1, n do
      if a[i] == nil and m[i] then a[i] = NUL end
    end
    return table.unpack(a, 1, n)
  end
  function D.fv(f)
    local w = FV[f]
    if w then return w end
    local m = DEFP[f]
    if not m then return f end
    local m1, m2, m3 = m[1], m[2], m[3]
    w = function(...)
      local n = select("#", ...)
      if n == 1 then
        local a = ...
        if a == nil and m1 then a = NUL end
        return f(a)
      end
      if n == 2 then
        local a, b = ...
        if a == nil and m1 then a = NUL end
        if b == nil and m2 then b = NUL end
        return f(a, b)
      end
      if n == 3 then
        local a, b, c = ...
        if a == nil and m1 then a = NUL end
        if b == nil and m2 then b = NUL end
        if c == nil and m3 then c = NUL end
        return f(a, b, c)
      end
      return f(marked(m, ...))
    end
    FV[f] = w
    return M.fnlike(w, f)
  end
end
function D.call(f, ...)
  if type(f) ~= "function" then fail(kind(f) .. " is not a function") end
  return f(...)
end

-- the methods that use the lambda's value: the compiler's list too (lib/pure/lamuse.lua), read at the first marked
-- lambda
local VALUSE
-- x.let(f) whose own value is used (the compiler knows that, and asks): f ending in a command alone is refused
function D.cmduse(f, what)
  local b = CMDT[f]
  if b then
    fail(what .. " uses the lambda's value, but the lambda ends in " .. b
      .. " { }, which runs the command and gives null; write " .. b
      .. " { … }.ok() for a test, .text() for the output, .status() for the exit status")
  end
  return f
end
-- a lambda that ends in x.let(g): it ends in a command alone when g does (the compiler asks when the lambda is made)
function D.cmdfrom(f, g)
  local b = CMDT[g]
  if b and not CMDT[f] then CMDT[f] = b end
  return f
end
function M.cmdcheck(f, what)
  if CMDT[f] then
    if not VALUSE then
      VALUSE = {}
      for w in M.purelib("lamuse"):gmatch("%S+") do VALUSE[w] = true end
    end
    if VALUSE[what] then D.cmduse(f, what) end
  end
  return f
end
local function fn(f, what)
  if type(f) ~= "function" then fail(what .. " needs a function { … }") end
  return M.cmdcheck(f, what)
end
-- the members of lists (isEmpty ... associate): lib/pure/dlist.lua, a part of this file
local grew, count
do
  local r = part("dlist", {
    D = D, NT = NT, LM = LM, LIST = LIST, MAP = MAP, RANGE = RANGE, MININT = MININT, fail = fail, fn = fn, idx0 = idx0,
    isint = isint, islist = islist, isnum = isnum, kind = kind, numstr = numstr, str = str, room = room,
    fracway = fracway, L = L, mget = mget, newlist = newlist, newmap = newmap, put = put, tolist = tolist, num = num,
    mixed = mixed, eq = eq, pack = pack, uparts = uparts, gcd = gcd, badd = badd, bcmp = bcmp, bdiv = bdiv,
    bdivw = bdivw, big = big, bint = bint, bmul = bmul, bsub = bsub, btrim = btrim
  })
  grew, count = r.grew, r.count
end
-- the members of maps (size ... filter), and a record's fields: lib/pure/dmap.lua, a part of this file
do
  local r = part("dmap", {
    host = host, D = D, NT = NT, CLS = CLS, CMDT = CMDT, MAP = MAP, MMETH = MMETH, MPROP = MPROP, fail = fail, fn = fn,
    grew = grew, keyof = keyof, mdel = mdel, mget = mget, uget = uget, twin = twin, put = put, str = str,
    newlist = newlist, newmap = newmap
  })
  mapget, mapset = r.mapget, r.mapset
end
-- the members of strings (isBlank ... padEnd; format below): lib/pure/dstr.lua, a part of this file
part("dstr", {
  host = host, memory = memory, D = D, NT = NT, LM = LM, SM = SM, MAXSTR = MAXSTR, MININT = MININT, fail = fail,
  fn = fn, count = count, isint = isint, isnum = isnum, kind = kind, numstr = numstr, str = str, room = room,
  newlist = newlist, sbyte = sbyte, clen = clen, cend = cend, cstart = cstart, cfind = cfind, cindex = cindex,
  csub = csub
})
function SM.format(s, ...)
  -- the text of dsh values; never a foreign __tostring
  local t, raw = table.pack(...), table.pack(...)
  for i = 1, t.n do
    local x = t[i]
    if not isnum(x) and type(x) ~= "string" then t[i] = str(x) end
  end
  do
    -- %-6s and %.3s count characters, as padStart does (Lua's count bytes: "Zoë" would be one short)
    local k = 0
    local function group(d)
      -- Kotlin's ',' flag: 1,234,567.5
      local sg, i, r = d:match("^([+ -]?)(%d+)(.*)$")
      return sg .. i:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "") .. r
    end
    local function signpad(d, flags, w)
      if flags:find("+", 1, true) and d:sub(1, 1) ~= "-" then
        d = "+" .. d
      elseif flags:find(" ", 1, true) and d:sub(1, 1) ~= "-" then
        d = " " .. d
      end
      if flags:find(",", 1, true) then d = group(d) end
      local gap = (tonumber(w) or 0) - #d
      if gap > 0 then
        if flags:find("-", 1, true) then
          d = d .. (" "):rep(gap)
        elseif flags:find("0", 1, true) then
          local sg = d:match("^[+ -]") or ""
          d = sg .. ("0"):rep(gap) .. d:sub(#sg + 1)
        else
          d = (" "):rep(gap) .. d
        end
      end
      return d
    end
    s = s:gsub("%%([-+ #0,]*)(%d*)(%.?%d*)([%a%%])", function(flags, w, p, c)
      if c == "%" then return nil end
      if c == "n" and flags == "" and w == "" and p == "" then return "\n" end
      -- Java's line end
      k = k + 1
      local x = t[k]
      if c == "q" or c == "i" or c == "u" then
        fail("format: '%" .. c .. "' is not a directive ("
          .. (c == "q" and "Lua's quoting; for quoted text write x.toJson()" or "write %d") .. ")")
      end
      -- NaN and Infinity as dialectsh shows them, not C's -nan and inf; a width and '-' still apply
      if M.nonfinite(x) and c:find("[eEfFgGaAdxXo]") then
        t[k] = str(x)
        return "%" .. (flags:find("-", 1, true) and "-" or "") .. w .. "s"
      end
      if (c == "b" or c == "B") and flags:find("[^-]") then
        fail("format: %" .. c .. " takes only '-' and a width, not '" .. flags .. "'")
      end
      if c == "b" or c == "B" then
        -- Java's %b: null and false are false
        local v = (raw[k] ~= nil and raw[k] ~= false) and "true" or "false"
        t[k] = c == "B" and v:upper() or v
        return "%" .. flags:gsub(",", "") .. w .. p .. "s"
      end
      if p ~= "" and (tonumber(p:sub(2)) or 0) > 100 and c:find("[diouxXeEfFgGaA]") then
        fail("format: the precision " .. p:sub(2) .. " is more than 100 places")
      end
      if flags:find(",", 1, true) and not ((c == "d" or c == "f" or c == "F") and isnum(x)) then
        fail("format: ',' groups the digits of a number for %d and %f, not " .. (isnum(x) and "%" .. c or kind(x)))
      end
      if c == "c" and type(x) == "string" then
        -- a character is a one-character string (Kotlin's '%c'.format('a'))
        if clen(x) ~= 1 then
          fail("format: %c takes one character or a code point, not a string of " .. clen(x) .. " characters")
        end
        if p ~= "" or flags:find("[^-]") then fail("format: %c takes only '-' and a width") end
        local gap = (tonumber(w) or 0) - 1
        if gap > 0 then x = flags:find("-", 1, true) and x .. (" "):rep(gap) or (" "):rep(gap) .. x end
        t[k] = x
        return "%s"
      end
      if type(x) == "string" and c:find("[diouxXeEfFgGaA]") then
        -- Kotlin refuses; Lua would read "0x10" or " 7 " as a number
        if type(raw[k]) ~= "string" then
          fail("format: value " .. k .. " is " .. kind(raw[k]) .. "; %" .. c .. " needs a number")
        end
        fail("format: value " .. k .. " is a string; %" .. c
          .. " needs a number: convert it first (x.toInt(), x.toRational(), x.toDouble())")
      end
      if isnum(x) then
        -- exact numbers by their value: never a packed rational's bits
        if c == "s" then
          t[k] = str(x)
          x = t[k]
        elseif israt(x) and c:find("[diouxXc]") then
          fail("format: value " .. k .. " (" .. numstr(x) .. ") is not a whole number, and %" .. c
            .. " needs one ('/' is exact in dialectsh script): for integer division write a.floorDiv(b), or round: x.roundToInt(), or %.0f")
        elseif c == "f" or c == "F" then
          -- rounded as decimal(n), half up on the exact value or a Double's shortest decimal, as Kotlin
          local d = (isexact(x) or (x == x and x ~= math.huge and x ~= -math.huge))
            and dectext(x, tonumber(p:sub(2)) or 6)
          if d and isexact(x) and d:sub(1, 1) ~= "-" and ncmp(x, 0) < 0 then d = "-" .. d end
          -- -0.001 is -0.00, as Java
          if not d then
            if flags:find(",", 1, true) then fail("format: ',' needs a finite number") end
            return nil
          end
          if flags:find("#", 1, true) and not d:find(".", 1, true) then d = d .. "." end
          t[k] = signpad(d, flags, w)
          return "%s"
        elseif c == "c" then
          -- a code point, written as UTF-8 (Java's %c), not Lua's one byte
          if not isint(x) or x < 0 or x > 0x10FFFF or (x >= 0xD800 and x <= 0xDFFF) then
            fail("format: %c needs a Unicode code point (0 to 0x10FFFF, not a surrogate), not " .. numstr(x))
          end
          if p ~= "" or flags:find("[^-]") then fail("format: %c takes only '-' and a width") end
          local ch, gap = utf8.char(x), (tonumber(w) or 0) - 1
          if gap > 0 then ch = flags:find("-", 1, true) and ch .. (" "):rep(gap) or (" "):rep(gap) .. ch end
          t[k] = ch
          return "%s"
        elseif c == "d" and flags:find(",", 1, true) then
          if p ~= "" then fail("format: %d takes no precision (" .. p .. ") with ','") end
          if mtype(x) == "float" and x == math.floor(x) and x >= -2.0 ^ 63 and x < 2.0 ^ 63 then
            x = math.tointeger(x)
          end
          -- as %d takes a whole Double
          if not isint(x) then
            fail("format: value " .. k
              .. " is not a whole number, and its directive needs one: x.roundToInt(), or %.0f to round")
          end
          t[k] = signpad(string.format("%d", x), flags, w)
          return "%s"
        elseif isexact(x) and c:find("[eEgG]") then
          -- the exact value, half up as %f (not the nearest Double's digits)
          local d = NT.sci(x, c:lower(), tonumber(p:sub(2)) or 6, flags:find("#", 1, true))
          if c == "E" or c == "G" then d = d:upper() end
          t[k] = signpad(d, flags, w)
          return "%s"
        elseif israt(x) then
          t[k] = todouble(x)
          return nil
        else
          return nil
        end
      end
      if c ~= "s" or (w == "" and p == "") or type(x) ~= "string" or not x:find("[\128-\255]") then
        return nil
      end
      if p ~= "" then
        local n = tonumber(p:sub(2)) or 0
        x = csub(x, 0, math.min(n, clen(x)))
      end
      local gap = (tonumber(w) or 0) - clen(x)
      if gap > 0 then x = flags:find("-", 1, true) and x .. (" "):rep(gap) or (" "):rep(gap) .. x end
      t[k] = x
      return "%s"
    end)
    if s:find("%%%d+%$") then
      fail("format: positional directives (%1$s) are not supported; give the values in order")
    end
    if t.n > k then
      fail("format: " .. t.n .. " values for " .. k .. " directive" .. (k == 1 and "" or "s")
        .. "; the rest would be dropped")
    end
  end
  local ok, r = pcall(fmt, s, table.unpack(t, 1, t.n))
  if not ok then
    -- Lua's text, said in dsh words
    r = tostring(r)
    local k, why = r:match("#(%d+) to '[^']*' %((.-)%)")
    k = k and tonumber(k) - 1
    local want, got = (why or ""):match("^(%a+) expected, got (%a+)")
    if want then
      fail("format: value " .. k .. " is " .. (got == "string" and "a string" or got == "no" and "missing" or got)
        .. "; its directive needs a " .. want)
    end
    if why == "no value" then fail("format: value " .. k .. " is missing (more directives than values)") end
    if why and why:find("no integer representation", 1, true) then
      fail("format: value " .. k
        .. " is not a whole number, and its directive needs one: x.roundToInt(), or %.0f to round")
    end
    local d = r:match("invalid conversion '([^']*)'")
    if d then
      fail("format: '" .. d .. "' is not a directive (%s %d %f %x %5.2f %,d …; %% for a percent sign)"
        .. (d:find("%$") and "; values go in order: positional %1$s is not supported"
          or d:find("v$") and "; %s shows any value"
          or d:find("T$") and "; for a value's kind test x is String, x is Int …" or ""))
    end
    fail("format: " .. (why or r))
  end
  room(#r, "format")
  return r
end
-- JSON and CSV (v.toJson(), s.parseJson(), s.parseCsv(), l.toCsv() ...): lib/pure/djson.lua, a part of this file
local tojson = part("djson", {
  host = host, NT = NT, OBJ = OBJ, LIST = LIST, MAP = MAP, RANGE = RANGE, THROWN = THROWN, BOX = BOX, LM = LM,
  MMETH = MMETH, SM = SM, fail = fail, isint = isint, isnum = isnum, israt = israt, kind = kind, numstr = numstr,
  str = str, room = room, MAXSTR = MAXSTR, newlist = newlist, newmap = newmap, put = put, tolist = tolist
}).tojson
-- the members of numbers, decimal(n) and the text of a number with n places: lib/pure/dnumm.lua, a part of this file
dectext = part("dnumm", {
  D = D, NT = NT, NUMM = NUMM, SM = SM, MININT = MININT, fail = fail, numover = numover, isint = isint, isnum = isnum,
  kind = kind, numstr = numstr, str = str, todouble = todouble, ncmp = ncmp, parts = parts, uparts = uparts,
  ratio = ratio, int64 = int64, bitlen = bitlen, badd = badd, bcmp = bcmp, bdiv = bdiv, bdivw = bdivw, big = big,
  bint = bint, bmul = bmul, bsub = bsub, btrim = btrim
}).dectext
local ARITY = {LM = {}, SM = {}, MMETH = {}, NUMM = {}}
-- a definition may be indented (inside a do block of a part, one statement per line), as an alias may.
-- The text is read a line at a time (a match takes the whole line, so no other place is tried): the definitions
-- "function X.y(...)" first, then X["y"] = function(...) (SM["repeat"]: a Lua keyword), then the aliases X.y = Z.w,
-- each kind in the order of the text, as three passes over it would find them, in a quarter of the time
if host.source then
  local src = host.source
  for _, t in ipairs(PARTS) do src = src .. "\n" .. t end
  local sbyte, match = string.byte, string.match
  local DEF, KEY, ALIAS = {}, {}, {}
  for p in src:gmatch("\n[ ]*()[^\n]*") do
    local c = sbyte(src, p)
    if c == 102 then
      local t, n, ps = match(src, "^function (%u+)%.([%w_]+)%(([^)]*)%)", p)
      if t then DEF[#DEF + 1] = {t, n, ps} end
    elseif c and c >= 65 and c <= 90 then
      local t, n, ps = match(src, '^(%u+)%["([%w_]+)"%] = function%(([^)]*)%)', p)
      if t then KEY[#KEY + 1] = {t, n, ps} end
      local t1, n1, t2, n2 = match(src, "^(%u+)%.([%w_]+) = (%u+)%.([%w_]+)", p)
      if t1 then ALIAS[#ALIAS + 1] = {t1, n1, t2, n2} end
    end
  end
  local function each(f)
    for _, d in ipairs(DEF) do f(d[1], d[2], d[3]) end
    for _, d in ipairs(KEY) do f(d[1], d[2], d[3]) end
  end
  each(function(t, n, ps)
    if ARITY[t] then
      local k = 0
      for p in ps:gmatch("[^,%s]+") do
        if p == "..." then
          k = nil
          break
        end
        k = k + 1
      end
      ARITY[t][n] = k and k - 1 or false
    end
  end)
  for _, a in ipairs(ALIAS) do
    local t, n, t2, n2 = a[1], a[2], a[3], a[4]
    if ARITY[t] and ARITY[t2] then ARITY[t][n] = ARITY[t2][n2] end
  end
end
local AL, AS, AM, AN = ARITY.LM, ARITY.SM, ARITY.MMETH, ARITY.NUMM
-- These overloads use varargs to distinguish add(null) from add(i, null).
AL.add, AL.addAll = 2, 2
-- Groovy's sum { }, max { }
local BLOCKWAY = {
  sum = "sumOf { … }", max = "maxBy { … } (or map { … }.max())", min = "minBy { … } (or map { … }.min())"
}
local function arity(a, n, k)
  if k > a then
    fail(n .. " takes " .. (a == 0 and "no arguments" or a == 1 and "one argument" or a .. " arguments") .. ", not "
      .. k
      .. (BLOCKWAY[n] and "; with a block it is " .. BLOCKWAY[n]
        or n == "toJson" and "; for indented JSON: x.toJson(indent = 2)" or ""))
  end
end
M.ARITY = ARITY
function D.m(o, n, ...)
  local k = select("#", ...)
  if k > 0 and n ~= "toJson" then
    local b = select(k, ...)
    if k > 1 and type(b) == "function" then b = select(k - 1, ...) end
    if type(b) == "table" and getmetatable(b) == M.NBOX then M.checkopts(o, n, b) end
  end
  if n == "toString" then
    local k = select("#", ...)
    if k == 0 and mtype(o) == "integer" then return tostring(o) end
    if k == 1 and isnum(o) then return NT.radixstr(o, ...) end
    if k > 0 then arity(0, n, k) end
    return str(o)
  end
  if n == "let" then
    local f = ...
    if select("#", ...) > 1 then arity(1, n, select("#", ...)) end
    fn(f, "let")
    return f(o)
  end
  -- x.let { … }, x?.let { … } (Kotlin): any value
  if n == "also" then
    local f = ...
    if select("#", ...) > 1 then arity(1, n, select("#", ...)) end
    fn(f, "also")
    f(o)
    return o
  end
  -- x.also { … }: x after the lambda saw it
  if n == "toJson" then
    local k = select("#", ...)
    local b = ...
    if k == 1 and getmetatable(b) == M.NBOX then
      for x in pairs(b) do
        if x ~= "indent" then fail("toJson has no option '" .. tostring(x) .. "'; its options are indent") end
      end
      return tojson(o, b.indent)
    end
    if k > 0 then arity(0, n, k) end
    return tojson(o)
  end
  local t, m = type(o), getmetatable(o)
  if t == "string" then
    local f = SM[n]
    if f then
      local a = AS[n]
      if a and select("#", ...) > a then arity(a, n, select("#", ...)) end
      return f(o, ...)
    end
    fail("a string has no method '" .. n .. "'"
      .. (n == "length" and "; it is a property: write .length" or n == "size" and "; its length is .length"
        or othername(n, "string")))
  end
  if m == LIST then
    local f = LM[n]
    if f then
      local a = AL[n]
      if o.ro and M.ROLM[n] then fail(M.ROMSG) end
      if a and select("#", ...) > a then arity(a, n, select("#", ...)) end
      return f(o, ...)
    end
    fail("a list has no method '" .. n .. "'"
      .. ((n == "size" or n == "lastIndex") and "; it is a property: write ." .. n
        or n == "length" and "; its length is .size"
        or (n == "toSet" or n == "toMutableSet")
          and "; dialectsh script has no sets: distinct() drops repeats, and a map's keys are a set"
        or othername(n, "list")))
  end
  if m == RANGE then
    if n == "contains" and select("#", ...) == 1 then return D.has(o, ...) end
    if n == "asSequence" then
      if select("#", ...) > 0 then arity(0, n, select("#", ...)) end
      return M.ext("dseq").ofrange(o)
    end
    local f = LM[n]
    if f then
      local a = AL[n]
      if a and select("#", ...) > a then arity(a, n, select("#", ...)) end
      return f(tolist(o), ...)
    end
    fail("a range has no method '" .. n .. "'" .. othername(n, "list"))
  end
  if m == MAP then
    if o.cls and n ~= "copy" then
      local v = o.v[n]
      if type(v) == "function" then return v(...) end
      fail(o.cls .. " has no method '" .. n .. "'"
        .. (o.cls == "HttpFailure" and (n == "text" or n == "json" or n == "bytes")
            and "; the body the server sent is e.body (Bytes, or null): e.body?.toText(), e.body?.toText()?.parseJson()"
          or o.cid == "error" and SM[n] and "; an Error is not a string: write e.message." .. n .. "(…)"
          or n == "equals" and "; dialectsh script says a == b (data class values compare by their fields)" or ""))
    end
    local f = MMETH[n]
    if f then
      local a = AM[n]
      if o.ro and M.ROMM[n] then fail(M.ROMSG) end
      if a and select("#", ...) > a then arity(a, n, select("#", ...)) end
      return f(o, ...)
    end
    if MPROP[n] then fail("'" .. n .. "' is a property of maps: write m." .. n) end
    local v = o.v[n]
    if type(v) == "function" then return v(...) end
    fail("a map has no method '" .. n .. "'" .. othername(n, "map"))
  end
  if m == THROWN then return D.m(o.value, n, ...) end
  if t == "number" or m == BOX then
    local f = NUMM[n]
    if f then
      local a = AN[n]
      if a and select("#", ...) > a then arity(a, n, select("#", ...)) end
      return f(o, ...)
    end
    fail("a number has no method '" .. n .. "'" .. othername(n, "number"))
  end
  if o == nil then
    if n == "isNullOrEmpty" or n == "isNullOrBlank" then
      if select("#", ...) > 0 then arity(0, n, select("#", ...)) end
      return true
    end
    fail("null has no method '" .. n .. "'; use ?." .. n .. "()")
  end
  local s = spec(o, m)
  if s then
    local f = s.m and s.m[n]
    if f then
      local a = s.arity and s.arity[n]
      if a and select("#", ...) > a then arity(a, n, select("#", ...)) end
      return f(o, ...)
    end
    fail(kind(o) .. " has no method '" .. n .. "'" .. (s.hint and s.hint(n) or ""))
  end
  fail(kind(o) .. " has no method '" .. n .. "'")
end
function D.sm(o, n, ...)
  if o == nil then return nil end
  return D.m(o, n, ...)
end
-- x.map { } with the lambda's shape seen by the compiler (spec/16 §15.1): a
-- Table or TableStream gets the shape ("same", or a list of column names); anything else is the plain map (one: the
-- lambda has one parameter, __d.m1's map entry)
function D.tmap(o, shape, one, ...)
  local s = type(o) == "table" and spec(o, getmetatable(o))
  if s and s.tmap then
    local k = select("#", ...)
    local b = k > 1 and select(k - 1, ...)
    if type(b) == "table" and getmetatable(b) == M.NBOX then M.checkopts(o, "map", b) end
    return s.tmap(o, shape, ...)
  end
  if one then return D.m1(o, "map", ...) end
  return D.m(o, "map", ...)
end
-- options of methods (spec/16 L1): the names each method takes, per kind; a registered type says them in its spec
-- (opts)
M.OPTS = {
  LM = {joinToString = {"separator", "prefix", "postfix"}, toJson = {"indent"}},
  SM = {toJson = {"indent"}, zstd = {"level", "ultra"}, gzip = {"level"}},
  MMETH = {toJson = {"indent"}},
  NUMM = {toJson = {"indent"}}
}
M.OPTS.LM.toYaml, M.OPTS.LM.toYamlAll, M.OPTS.MMETH.toYaml, M.OPTS.MMETH.toToml, M.OPTS.SM.yamlSet = {
  "lossy"
}, {"lossy"}, {"lossy"}, {"lossy"}, {"document"}
-- xs.mapAsync(limit = n) { }, tasks.awaitAll() (spec/16 §8): lib/pure/dasync.lua
M.OPTS.LM.mapAsync = {"limit"}
M.OPTS.SM.parseYaml, M.OPTS.SM.parseYamlAll = {"leadingZero"}, {"leadingZero"}
M.OPTS.SM.parseCsv, M.OPTS.SM.parseCsvRows, M.OPTS.LM.toCsv = {"sep"}, {"sep"}, {"sep"}
function LM.mapAsync(l, ...) return M.ext("dasync").mapAsync(l, ...) end
function LM.awaitAll(l, ...)
  if select("#", ...) > 0 then fail("awaitAll takes no arguments on a list: tasks.awaitAll()") end
  return M.ext("dasync").awaitAll(l)
end
-- the names given as null are kept apart (M.NNULL[box][name]): for most options null means absent; json = null is a
-- value
M.NNULL = setmetatable({}, {__mode = "k"})
function D.N(...)
  local b = setmetatable({}, M.NBOX)
  for i = 1, select("#", ...), 2 do
    local k, v = select(i, ...)
    if v ~= nil then
      b[k] = v
    else
      local z = M.NNULL[b] or {}
      z[k] = true
      M.NNULL[b] = z
    end
  end
  return b
end
-- a box's names against the method's (D.m, for every call: also one a level-3 state sends); a handle's spec with
-- anyopts leaves the check to its own side (a stub: the call says it is not built)
function M.checkopts(o, n, b)
  local t, m = type(o), getmetatable(o)
  local acc
  if t == "string" then
    acc = M.OPTS.SM[n]
  elseif m == LIST or m == RANGE then
    acc = M.OPTS.LM[n]
  elseif m == MAP and not o.cls then
    acc = M.OPTS.MMETH[n]
  elseif t == "number" or m == BOX then
    acc = M.OPTS.NUMM[n]
  elseif m ~= nil then
    local s = spec(o, m)
    if s and s.anyopts then return end
    acc = s and s.opts and s.opts[n]
  end
  if o == nil then fail("null has no method '" .. n .. "'; use ?." .. n .. "()") end
  if not acc then fail(n .. " takes no options (no name = value) on " .. kind(o)) end
  for x in pairs(b) do
    local ok = false
    for _, y in ipairs(acc) do
      if x == y then ok = true end
    end
    if not ok then
      fail(n .. " has no option '" .. tostring(x) .. "'; its options are " .. concat(acc, ", "))
    end
  end
end
function D.sm1(o, n, f)
  if o == nil then return nil end
  return D.m1(o, n, f)
end
-- m?.forEach { it }
function D.smt(o, n, args)
  if o == nil then return nil end
  return D.m(o, n, args())
end
-- for the prompt's completion
M.LM, M.MMETH, M.MPROP, M.SM, M.NUMM = LM, MMETH, MPROP, SM, NUMM

-- stdin and loops, values for the sh library, errors, try / catch / finally: lib/pure/dflow.lua, a part of this file
part("dflow", {
  host = host, where = where, control = control, iter = iter, spec = spec, D = D, OBJ = OBJ, SM = SM, BOX = BOX,
  LIST = LIST, MAP = MAP, RANGE = RANGE, THROWN = THROWN, STREAMCLOSE = STREAMCLOSE, fail = fail, isnum = isnum,
  israt = israt, kind = kind, numstr = numstr, str = str, todouble = todouble, cend = cend, newlist = newlist,
  newmap = newmap, put = put, tolist = tolist, rb = rb, rsteps = rsteps, regclass = regclass, tojson = tojson
})
M.D = D
return M
