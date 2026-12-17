-- SPDX-License-Identifier: MIT
-- the pure part of the dsh runtime: values, operators, members of lists, maps, strings and ranges, JSON, loops, try. MIT
-- No R, vp, io, os, debug or load: it runs in the shell's state (lib/rt/dsh.lua: trusted and level 2) and inside the
-- separate state of an untrusted script (lib/rt/dprelude.lua: level 3). The host gives what differs:
--   where() -> source, line of the script now;  untrusted() -> Boolean;  json() -> lib/pure/jsontext.lua;  control(e) -> an error no catch takes
--   spec(o, mt) -> the registered type of an object (default: M.register's list);  iter(x, mt) -> f(x) giving a for loop's values, or nil
--   memory(n) (optional) -> fails when a string of n bytes would not fit (level 3: the state's cap)
--   ucase() -> lib/pure/ucase.lua (case tables, asked for on first use);  numtext() -> lib/pure/numtext.lua (exact number text)
--   source (optional) -> this file's text, from which the methods' numbers of arguments are read (ARITY)
--   trace(e, flags, [thread, line]...) (optional) -> records the script's frames now, for the trace of e if it ends the
--     script (M.traced); first the stacks of the async tasks e came through, each with the line where it started
local host = ...
local M = {}
local type, select, tostring, getmetatable, setmetatable, rawequal, rawget, concat, mtype, fmt = type, select, tostring, getmetatable, setmetatable, rawequal, rawget, table.concat, math.type, string.format
local LIST, MAP, RANGE, PBOX, THROWN = {__name = "list"}, {__name = "map"}, {__name = "range"}, {}, {__name = "thrown"}
M.LIST, M.MAP, M.RANGE, M.PBOX, M.THROWN = LIST, MAP, RANGE, PBOX, THROWN
-- the options box of a call (spec/16 L1): name = value pairs, made only by the compiler (__d.N), never seen by a script
M.NBOX = {__name = "options"}
-- a range {a, b, incl, s}: s the step (1 when absent; negative for downTo, which includes b). rb: first, last bound, step
-- (a until -2^63 is empty: 1, 0 stands for it)
local function rb(r) local s = r.s or 1 if s > 0 then if r.incl then return r.a, r.b, s end if r.b == math.mininteger then return 1, 0, s end return r.a, r.b - 1, s end return r.a, r.b, s end
M.rb = rb
local STREAMCLOSE = setmetatable({}, {__mode = "k"})   -- stream function -> its closer, never seen by scripts
M.STREAMCLOSE = STREAMCLOSE
-- run { }.stream(): the command's lines as a Sequence (spec/16 §15.3), owned: leaving a loop early, a terminal
-- operation's end or the script's end closes it, which ends the command
function M.streamseq(f)
  local close = STREAMCLOSE[f]
  local SQ = M.ext("dseq")
  return SQ.seq(SQ.source(function() local l = f() if l == nil then return nil end return true, l end,
    close and function() local mt = getmetatable(close) if mt and mt.__close then mt.__close(close) elseif type(close) == "function" then close() end end)) end
local CONTROL = {sig = true, exit = true, cancel = true, ret = true}
local untrusted, where, hostcontrol, iter, memory = host.untrusted, host.where, host.control, host.iter, host.memory   -- memory(n): a string of n bytes fits, or it fails
-- registered object types: metatable -> {name, get = {p = f(o)}, any = f(o, n), set = {p = f(o, n, v)}, setany = f(o, n, v), m = {n = f(o, …)}, str = f(o)}.
-- Script code reaches members of objects only through these lists; other tables and userdata are opaque when untrusted.
local OBJ = setmetatable({}, {__mode = "k"})
M.objects = OBJ
function M.register(mt, s) OBJ[mt] = s return mt end
local spec = host.spec and function(o, m) return host.spec(o, m) or OBJ[m] end or function(_, m) return OBJ[m] end   -- the host's handles, then this state's own (stdin)
-- a value whose metatable names the module that registers it (__ext), and that came here before the module was
-- loaded (a Table or a Row copied from a strand): the module is loaded, then asked again
do local spec0 = spec
  spec = function(o, m) local s = spec0(o, m) if s or type(m) ~= "table" then return s end
    local e = rawget(m, "__ext") if type(e) ~= "string" or M.EXT[e] then return nil end
    M.ext(e) return spec0(o, m) end end
local MAXSTR = 1 << 26                           -- the longest string repeat, pad, replace and format make (and SQLite when untrusted)
M.MAXSTR = MAXSTR
local function control(e) return type(e) == "table" and CONTROL[e.k] or hostcontrol ~= nil and hostcontrol(e) end
M.control = control

-- messages raised here carry the script's line
local function fail(m) local s, l = where() error((s and s .. ":" .. l .. ": " or "") .. m, 0) end
local function failat(line, m) local s = where() error((s and s .. ":" .. line .. ": " or "") .. m, 0) end
-- the steps from a to z of a range that is not empty, and the remainder: z - a, read unsigned, by |s| (z - a of two
-- Ints passes 63 bits but never 64); nil, nil for an empty one
local function rsteps(a, z, s)
  if (s > 0 and z < a) or (s < 0 and z > a) then return nil end
  local d if s > 0 then d = z - a else d, s = a - z, -s end
  if d >= 0 then return d // s, d % s end
  local q = ((d >> 1) // s) << 1 local r = d - q * s
  if not math.ult(r, s) then q, r = q + 1, r - s end return q, r end
M.rsteps = rsteps
local function rsize(r) local q = rsteps(rb(r)) if not q then return 0 end
  if not math.ult(q, math.maxinteger) then fail("the range has more elements than fit in 64 bits, so no size; loop over it with for") end return q + 1 end
local function room(n, what) if n > MAXSTR then fail(what .. ": the result would be longer than " .. MAXSTR .. " bytes") end end
M.room = room

-- numbers (spec/10 "Numbers"): exact by default. An Int is a Lua integer, the full signed 64 bits (-2^63 to 2^63 - 1).
-- A Rational p/q is a box {neg, |p|, q}: reduced, 1 <= |p| <= 2^63 - 1 (so negation never fails), 2 <= q <= 2^63 - 1.
-- Boxes are interned per state (INTERN[signed p][q]), so raw == and map keys see one form per value, and an Int never
-- equals a Rational. Every constructor goes through pack, which gives an Int for a whole value. -2^63 is the one Int
-- with no fraction form (its magnitude does not fit): where it would need one the result is past the range anyway,
-- except a product or quotient, which halves it first (mulx). A Double (a Lua float) comes only by request
-- (toDouble()). A result that does not fit is an error, never a rounding.
local MAXI, MININT = math.maxinteger, math.mininteger
local BOX = {__name = "rational"}                -- private: only pack makes one
BOX.__metatable = BOX                            -- getmetatable still answers BOX; setmetatable on a box fails
-- signed p -> a row {q -> its box}, both weak in their values; BOX.rows[box] (weak keys: an ephemeron) holds its row,
-- so the row lives while one of its boxes does and goes with the last. The box itself is only {neg, |p|, q}: it crosses
-- to a strand as that (vp.xtype "dshnum.Rational", lib/rt/dsh.lua) and is interned again there (__xintern)
local INTERN = setmetatable({}, {__mode = "v"})
BOX.rows = setmetatable({}, {__mode = "k"})
local function isint(x) return mtype(x) == "integer" end
local function israt(x) return getmetatable(x) == BOX end
local function isexact(x) return mtype(x) == "integer" or getmetatable(x) == BOX end   -- an Int or a Rational
local function isnum(x) return type(x) == "number" or getmetatable(x) == BOX end
local function bitlen(x) local n = 0 if x >= 1 << 32 then x = x >> 32 n = 32 end if x >= 1 << 16 then x = x >> 16 n = n + 16 end
  while x > 0 do x = x >> 1 n = n + 1 end return n end
local function gcd(a, b) while b ~= 0 do a, b = b, a % b end return a end
local function umul(x, y) if y ~= 0 and x > MAXI // y then return nil end return x * y end   -- x, y >= 0; nil past 2^63 - 1
local numover                                    -- the overflow error (below)
-- an exact value -> neg, |p|, q; -2^63 has no |p|: an overflow
local function parts(x)
  if type(x) == "table" then return x[1], x[2], x[3] end
  if x < 0 then if x == MININT then numover(nil, x) end return true, -x, 1 end return false, x, 1 end
-- neg, |p|, q (reduced, 0 <= p, 1 <= q, both at most 2^63 - 1) -> the exact value: an Int or a box
local function pack(neg, p, q)
  if q == 1 then return neg and -p or p end
  if p == 0 then return 0 end
  local s = neg and -p or p local row = INTERN[s]
  if not row then row = setmetatable({}, {__mode = "v"}) INTERN[s] = row end
  local b = row[q] if not b then b = setmetatable({neg, p, q}, BOX) row[q] = b BOX.rows[b] = row end return b end
local function ratio(neg, p, q) if p == 0 then return 0 end local g = gcd(p, q) return pack(neg, p // g, q // g) end   -- p, q >= 0, q > 0
-- a copy of a box from another state (core/vp.c xtset): this state's own box of that value, or an error for a copy
-- that is no Rational
function BOX.__xintern(c)
  local neg, p, q = rawget(c, 1), rawget(c, 2), rawget(c, 3)
  if type(neg) ~= "boolean" or mtype(p) ~= "integer" or mtype(q) ~= "integer" or p < 1 or q < 2 or gcd(p, q) ~= 1 then error("a value from another strand has a bad form", 0) end
  return pack(neg, p, q) end
M.isint, M.israt, M.parts, M.pack, M.ratio, M.isexact, M.isnum, M.BOX = isint, israt, parts, pack, ratio, isexact, isnum, BOX
-- NUMM: members of numbers; dectext: the text of a number with n places (below); NT: helpers of numbers (shortest,
-- sci, glayout, widesum, wholeidx, textdouble, reader), one table because this chunk is at Lua's limit of 200 locals
local NUMM, dectext, NT = {}, nil, {}
-- wide numbers, for a sum whose terms pass 64 bits while its reduced result may fit: 24-bit limbs, little-endian
local BM = (1 << 24) - 1
local function big(n) return {n & BM, (n >> 24) & BM, n >> 48} end
local function btrim(r) while #r > 1 and r[#r] == 0 do r[#r] = nil end return r end
local function bnorm(r) local c = 0 for i = 1, #r do local v = r[i] + c r[i] = v & BM c = v >> 24 end while c > 0 do r[#r + 1] = c & BM c = c >> 24 end return btrim(r) end
local function bmul(a, b) local r = {} for i = 1, #a + #b do r[i] = 0 end
  for i = 1, #a do local x = a[i] if x ~= 0 then for j = 1, #b do r[i + j - 1] = r[i + j - 1] + x * b[j] end end end return bnorm(r) end
local function badd(a, b) local r = {} for i = 1, math.max(#a, #b) do r[i] = (a[i] or 0) + (b[i] or 0) end return bnorm(r) end
local function bsub(a, b) local r, c = {}, 0   -- a >= b
  for i = 1, #a do local v = a[i] - (b[i] or 0) - c if v < 0 then v, c = v + BM + 1, 1 else c = 0 end r[i] = v end return btrim(r) end
local function bcmp(a, b) btrim(a) btrim(b) if #a ~= #b then return #a < #b and -1 or 1 end
  for i = #a, 1, -1 do if a[i] ~= b[i] then return a[i] < b[i] and -1 or 1 end end return 0 end
local function bdiv(a, d) local q, r = {}, 0   -- a // d, a % d for 0 < d < 2^63
  if d < 1 << 56 then                            -- six bits at a time, so r << 6 stays below 2^62
    for i = #a, 1, -1 do local limb, ql = a[i], 0
      for s = 18, 0, -6 do r = (r << 6) | ((limb >> s) & 63) local k = r // d r = r - k * d ql = (ql << 6) | k end q[i] = ql end
  else                                           -- a bit at a time: r < d < 2^63, so 2r + 1 fits 64 bits unsigned
    for i = #a, 1, -1 do local limb, ql = a[i], 0
      for s = 23, 0, -1 do r = (r << 1) | ((limb >> s) & 1) ql = ql << 1 if not math.ult(r, d) then r = r - d ql = ql | 1 end end q[i] = ql end end
  return btrim(q), r end
local function bdivw(a, d)                      -- a // d, a % d for wide d > 0, a bit at a time (floorDiv of wide fractions)
  local q, r = {0}, {0}
  for i = #a, 1, -1 do for s = 23, 0, -1 do
    r = badd(bmul(r, {2}), {(a[i] >> s) & 1}) q = bmul(q, {2})
    if bcmp(r, d) >= 0 then r = bsub(r, d) q = badd(q, {1}) end end end
  return q, r end
local function bint(a) btrim(a) if #a > 3 or (a[3] or 0) >= 1 << 15 then return nil end return ((a[3] or 0) << 48) | ((a[2] or 0) << 24) | a[1] end
-- sums and products of parts: the exact value, or nil when the reduced result does not fit
local function addp(na, pa, qa, nb, pb, qb)
  local g = gcd(qa, qb) local ua, ub = qa // g, qb // g          -- pa/qa + pb/qb = (pa*ub + pb*ua) / (ua*ub*g)
  local t1, t2, den = umul(pa, ub), umul(pb, ua), umul(ua, qb)
  if t1 and t2 and den and (na ~= nb or t1 <= MAXI - t2) then
    if na == nb then return ratio(na, t1 + t2, den) end
    if t1 >= t2 then return ratio(na, t1 - t2, den) end return ratio(nb, t2 - t1, den) end
  local A, B, N, neg = bmul(big(pa), big(ub)), bmul(big(pb), big(ua))
  if na == nb then N, neg = badd(A, B), na elseif bcmp(A, B) >= 0 then N, neg = bsub(A, B), na else N, neg = bsub(B, A), nb end
  local _, r = bdiv(N, g) local g2 = gcd(r, g)                    -- gcd(N, ua*ub*g) = gcd(N, g): N is prime to ua and to ub
  local p = bint((bdiv(N, g2))) if not p then return nil end
  local q = umul(ua, ub) q = q and umul(q, g // g2) if not q then return nil end
  return ratio(neg, p, q) end
local function mulp(na, pa, qa, nb, pb, qb)   -- the result is reduced, so pack sees it whole
  if pa == 0 or pb == 0 then return 0 end
  local g1, g2 = gcd(pa, qb), gcd(pb, qa)                          -- cancelled first, so the result is reduced
  local x, y = pa // g1, pb // g2
  local p, q = umul(x, y), umul(qa // g2, qb // g1)
  if not q then return nil end
  -- a whole negative product of 2^63 is -2^63, the one Int whose magnitude does not fit
  if not p then if q == 1 and na ~= nb and x & (x - 1) == 0 and y & (y - 1) == 0 and bitlen(x) + bitlen(y) == 65 then return MININT end return nil end
  return pack(na ~= nb, p, q) end
-- sign(a/b - c/d) for a, c >= 0 and b, d > 0, by continued fractions: never past 64 bits
local function cmpfrac(a, b, c, d)
  while true do local i, j = a // b, c // d
    if i ~= j then return i < j and -1 or 1 end
    a, c = a - i * b, c - j * d
    if a == 0 or c == 0 then return a == c and 0 or a == 0 and -1 or 1 end
    a, b, c, d = d, c, b, a end end                                -- a/b - c/d has the sign of d/c - b/a
local function pcmp(na, pa, qa, nb, pb, qb)
  local sa, sb = pa == 0 and 0 or na and -1 or 1, pb == 0 and 0 or nb and -1 or 1
  if sa ~= sb then return sa < sb and -1 or 1 end if sa == 0 then return 0 end
  local c = cmpfrac(pa, qa, pb, qb) return sa < 0 and -c or c end
-- the nearest Double (ties to even) of p/q: Lua's division when both are exact as Doubles, else a quotient of 55 to 57
-- bits by wide division, rounded to 53 with the remainder as a sticky bit, then scaled by a power of two (exact)
local function ratdouble(p, q)
  if p < 1 << 53 and q < 1 << 53 then return p / q end
  local k = 56 - (bitlen(p) - bitlen(q)) if k < 0 then k = 0 end
  local N = big(p) for _ = 1, k // 20 do N = bmul(N, {1 << 20}) end N = bmul(N, big(1 << (k % 20)))
  local Q, r = bdiv(N, q) local v = bint(Q)
  local s = bitlen(v) - 53 local low, half = v & ((1 << s) - 1), 1 << (s - 1)
  v = v >> s if low > half or (low == half and (r ~= 0 or v & 1 == 1)) then v = v + 1 end
  return v * 2.0 ^ (s - k) end
local function todouble(x) if mtype(x) == "float" then return x end if mtype(x) == "integer" then return x + 0.0 end
  local neg, p, q = parts(x) local f = ratdouble(p, q) return neg and -f or f end
M.todouble = todouble
-- an exact number against a finite Double, by exact values: a finite Double is a binary fraction
-- m * 2^k, so p/q against it is p * 2^-k against m * q, or p against m * q * 2^k, in wide numbers. Past the box's range
-- (|f| >= 2^63, or 0 < |f| < 2^-63) the magnitudes decide. -> -1, 0, 1 (the sign of x - f)
local ncmp
do local function xfcmp(x, f)
  local neg, p, q = parts(x)
  local sx, sf = p == 0 and 0 or neg and -1 or 1, f > 0 and 1 or f < 0 and -1 or 0
  if sx ~= sf then return sx < sf and -1 or 1 end if sx == 0 then return 0 end
  local af = f < 0 and -f or f
  local c
  if af >= 2.0 ^ 63 then c = -1 elseif af < 2.0 ^ -63 then c = 1
  else local v, k = af, 0   -- af = m * 2^k with m of 53 bits: scaling by 2 is exact
    while v >= 2.0 ^ 53 do v, k = v / 2, k + 1 end while v < 2.0 ^ 52 do v, k = v * 2, k - 1 end local m = math.tointeger(v)
    local function shl(N, n) for _ = 1, n // 20 do N = bmul(N, {1 << 20}) end return bmul(N, big(1 << (n % 20))) end
    if k >= 0 then c = bcmp(big(p), shl(bmul(big(m), big(q)), k)) else c = bcmp(shl(big(p), -k), bmul(big(m), big(q))) end end
  return sx < 0 and -c or c end
-- three-way comparison of two numbers: -1, 0, 1, or nil (NaN). A Double against an exact number compares exact values
-- so ==, map keys, distinct() and sorting agree and the order is total on finite numbers;
-- arithmetic still converts the exact one to the nearest Double, as Kotlin converts an Int
function ncmp(a, b)
  local fa, fb = mtype(a) == "float", mtype(b) == "float"
  if fa or fb then
    if fa and fb or (fa and isint(b)) or (fb and isint(a)) then   -- Lua compares an integer and a float exactly
      if a < b then return -1 elseif a > b then return 1 elseif a == b then return 0 end return nil end
    local f = fa and a or b if f ~= f then return nil end
    if f == math.huge or f == -math.huge then local c = f > 0 and -1 or 1 return fa and -c or c end
    if fa then return -xfcmp(b, a) end return xfcmp(a, b) end
  if a == b then return 0 end
  if mtype(a) == "integer" then if mtype(b) == "integer" then return a < b and -1 or 1 end if a == MININT then return -1 end
  elseif b == MININT then return 1 end           -- -2^63 is below every Rational
  local na, pa, qa = parts(a) local nb, pb, qb = parts(b) return pcmp(na, pa, qa, nb, pb, qb) end
end
M.ncmp = ncmp
-- digits D (a decimal value D[1].D[2..] × 10^X) in the layout of C's %g with precision #D: trailing zeros dropped
function NT.glayout(neg, D, X, keep)
  local P = #D
  if not keep then D = D:gsub("0+$", "") if D == "" then D = "0" end end
  local o
  if X < -4 or X >= P then o = D:sub(1, 1) .. (#D > 1 and "." .. D:sub(2) or "") .. fmt("e%s%02d", X < 0 and "-" or "+", X < 0 and -X or X)
  elseif X < 0 then o = "0." .. ("0"):rep(-X - 1) .. D
  else if #D < X + 1 then D = D .. ("0"):rep(X + 1 - #D) end o = D:sub(1, X + 1) .. (#D > X + 1 and "." .. D:sub(X + 2) or "") end
  return (neg and "-" or "") .. o end
-- the shortest text of a finite Double that reads back as it, in %g's layout: the nearest k digits for k = 15, 16 (from 1
-- for a subnormal, which keeps fewer); the nearest may miss where the Double's interval is lopsided (a power of two:
-- 2^-24 is 5.960464477539063e-08, not %.17g's 5.9604644775390625e-08), so its neighbours are tried too; then %.17g
function NT.shortest(x)
  local sub = x ~= 0 and x < 2.2250738585072014e-308 and x > -2.2250738585072014e-308
  for k = sub and 1 or 15, 16 do
    local s = fmt("%." .. k .. "g", x) if tonumber(s) == x then return s end
    -- (15 digits are coarser than a normal Double's interval: only the nearest can fall in it)
    if k == 15 and not sub then goto next end
    local neg, ds, es = fmt("%." .. k - 1 .. "e", x):match("^(%-?)(%d%.?%d*)e([+-]%d+)$")
    local M, E = math.tointeger(tonumber((ds:gsub("%.", "")))), math.tointeger(tonumber(es)) - (k - 1)
    for _, d in ipairs({1, -1}) do local D = tostring(M + d)
      if M + d > 0 and tonumber(neg .. D .. "e" .. E) == x then return NT.glayout(neg == "-", D, #D - 1 + E) end end
    ::next:: end
  return fmt("%.17g", x) end
-- the text of a number: an integer as itself; a rational with a finite decimal form as that (1/2 is 0.5), else p/q
local function numstr(x)
  if mtype(x) == "integer" or getmetatable(x) == BOX then
    if mtype(x) == "integer" then return tostring(x) end
    local neg, p, q = parts(x) local s = neg and "-" or ""
    local q2, k2, k5 = q, 0, 0 while q2 % 2 == 0 do q2 = q2 // 2 k2 = k2 + 1 end while q2 % 5 == 0 do q2 = q2 // 5 k5 = k5 + 1 end
    if q2 ~= 1 then return s .. p .. "/" .. q end
    if q > MAXI // 10 then return dectext(x, math.max(k2, k5)) end   -- exactly that many places; r * 10 below would pass 64 bits
    local o, r = {s, tostring(p // q), "."}, p % q
    while r ~= 0 do r = r * 10 o[#o + 1] = tostring(r // q) r = r % q end
    return concat(o) end
  if x ~= x then return "NaN" elseif x == math.huge then return "Infinity" elseif x == -math.huge then return "-Infinity" end
  local s = NT.shortest(x) if not s:find("[%.eEn]") then s = s .. ".0" end return s end
M.numstr = numstr
-- where an integer must be and a fraction came: name Kotlin's integer division and rounding
local function fracway(x) if israt(x) then return "; '/' is exact: for integer division write a div b (a.floorDiv(b) rounds down), or round: x.roundToInt()" end return "" end
-- does a rational have a finite decimal form?
function M.finite(x) if not israt(x) then return true end local _, _, q = parts(x)
  while q % 2 == 0 do q = q // 2 end while q % 5 == 0 do q = q // 5 end return q == 1 end
-- an integer from outside (text, JSON, SQL, a Double): within dsh's integers, or an error that says so
local function int64(n, what)
  if mtype(n) == "float" then local i = n == math.floor(n) and n >= -2.0^63 and n < 2.0^63 and math.tointeger(n) if i then return i end
  elseif mtype(n) == "integer" then return n end
  fail((what and what .. ": " or "") .. numstr(n) .. " does not fit in dialectsh's integers (64 bits, -9223372036854775808 to 9223372036854775807); keep it as text, or x.toDouble()") end
M.int64 = int64
-- text -> the exact number: the compiler's reader for literals (lib/pure/numtext.lua, from the host), so a literal and its
-- text read alike; the bounds are on the reduced value
-- text shaped as a number, whatever its size (and a/0 too): the grammar of lib/pure/numtext.lua's shape, which M.parse
-- and the compiler's hints read too
-- (the reader, asked for on first use)
function NT.text() local X = NT.reader or host.numtext() NT.reader = X return X end
function M.numshape(t) return NT.text().shape(t) ~= nil end
-- -> the value, or nil and whether the text reads as a number all the same, one too large or too small to keep exactly
-- ("1e20", "1e400", 99999999999999999999/3): such text is still a number to '+' and '==' (spec/10); a/0 is none
function M.parse(t)
  -- an Int as Lua reads it (-2^63 too, whose magnitude no fraction holds); one past 64 bits Lua reads as a Double
  local w = t:match("^%s*([+-]?%d+)%s*$") if w then local n = tonumber(w) if mtype(n) == "integer" then return n end end
  local X = NT.text()
  local k, sign, a, b, ex = X.shape(t)
  if k == "fraction" then local p, q = X.fraction(a, b, sign == "-") if not p then return nil, b:find("[1-9]") ~= nil end return ratio(sign == "-", p, q) end
  if not k then return nil end
  local p, q = X.decimal(a, b, ex, sign == "-") if not p then return nil, true end
  return ratio(sign == "-", p, q) end
-- (op nil: -2^63 where an exact result needs its fraction form)
function numover(op, a, b, rat)
  if op == nil then fail("number overflow: " .. tostring(a) .. " (-2^63) has no fraction form (a numerator is at most 2^63 - 1), so this exact result does not fit; for an approximate value convert first: x.toDouble()") end
  if not rat and isint(a) and (b == nil or isint(b)) then
    fail("integer overflow: the result of '" .. op .. "' does not fit in 64 bits (-9223372036854775808 to 9223372036854775807); for an approximate value convert first: x.toDouble()") end
  fail("number overflow: the exact result of " .. (b == nil and op .. numstr(a) or numstr(a) .. " " .. op .. " " .. numstr(b)) ..
    " is too large to keep exactly (dialectsh keeps a numerator and a denominator of 64 bits each); convert one operand first: x.toDouble() (approximate), or round: x.decimal(n)") end
M.overflow = function(op) numover(op, 0) end
-- an operand beside a Double: the nearest Double (Kotlin's 1 + 0.5 is a Double too)
local function asdouble(x) return todouble(x) end
M.asdouble = asdouble

local function kind(x)
  local t = type(x)
  if x == nil then return "null" end
  if t == "table" or t == "userdata" then local m = getmetatable(x) local s = m ~= nil and spec(x, m)
    if s then return (s.name:find("^[aeiouAEIOU]") and "an " or s.name:find("^http") and "an " or "a ") .. s.name end
    return m == LIST and "a list" or m == MAP and (x.cls and (x.cls:find("^[AEIOU]") and "an " or "a ") .. x.cls or "a map") or m == RANGE and "a range" or type(m) == "table" and type(rawget(m, "__name")) == "string" and "a " .. rawget(m, "__name") or "an object" end
  if t == "number" then return isint(x) and "an integer" or mtype(x) == "integer" and "a rational" or "a Double" end
  if t == "string" then return "a string" end
  if t == "boolean" then return "a Boolean" end
  return "a " .. t end
M.kind = kind
M.fail, M.failat = fail, failat

-- values --------------------------------------------------------------------
local function newlist(n) return setmetatable({n = n or 0}, LIST) end
local function L(...) local t = {n = select("#", ...), ...} return setmetatable(t, LIST) end
local function newmap() return setmetatable({k = {}, v = {}, i = {}}, MAP) end
-- a whole Double as a map key is the integer (1.0 is 1), as before; another Double stays a Double key
local NOKEY = {}                                 -- a lookup key no map holds
local function keyof(k, lookup)
  if lookup and ((type(k) == "table" and getmetatable(k) ~= BOX) or type(k) == "userdata" or type(k) == "function") then   -- no key is one: null would be a quiet answer
    local entry = getmetatable(k) == MAP and k.entry
    if lookup == "has" and not entry then return NOKEY end   -- k in m, containsKey: false is exact, but an entry was meant as its key
    fail("a map key is a string, number or Boolean, not " .. kind(k) .. (entry and "; for (e in m) gives entries: e.key and e.value, or for ((k, v) in m)"
      or getmetatable(k) == LIST and "; for a list, a joined string can be the key: k.joinToString(\",\")" or "")) end
  if mtype(k) == "float" and k == math.floor(k) then
    if k >= -2.0^63 and k < 2.0^63 then return math.tointeger(k) end
    if lookup then return NOKEY end
    if k == k and k ~= math.huge and k ~= -math.huge then fail("a map key cannot be the Double " .. numstr(k) .. " (a whole number past the Ints, 2^63 or more); use a string key") end end
  if mtype(k) == "float" then   -- 0.5 from JSON and the literal 0.5 (exact) are equal but would be two keys
    fail("a map key cannot be the Double " .. numstr(k) .. ": it has a fraction part, and an equal exact number (the literal " .. numstr(k) .. ") would be another key; make it exact: x.decimal(n), or a string key: x.toString()") end
  return k end
M.keyof = keyof
local function put(m, k, v)
  if k == nil then fail("a map key cannot be null") end
  if k ~= k then fail("a map key cannot be NaN") end
  if (type(k) == "table" and getmetatable(k) ~= BOX) or type(k) == "userdata" or type(k) == "function" then   -- they would compare by identity: refused
    fail("a map key is a string, number or Boolean, not " .. kind(k) .. (getmetatable(k) == LIST and "; for a list, a joined string can be the key: k.joinToString(\",\")" or "")) end
  if mtype(k) == "float" then k = keyof(k) end
  if not m.i[k] then local n = #m.k + 1 m.k[n] = k m.i[k] = n end
  m.v[k] = v end
-- characters (spec/10 "Strings"): a valid UTF-8 sequence is one character, an invalid byte one of its own, so any bytes
-- (file names, command output) keep their order and round-trip. ASCII text takes the byte path; for a few recent other
-- strings every 32nd character's byte is kept (half the string's size), so s[i] in a loop does not count from the start.
local sbyte = string.byte
local function cend(s, p)                       -- the last byte of the character at p
  local c = sbyte(s, p) if c < 0x80 then return p end
  local c2, c3, c4 = sbyte(s, p + 1, p + 3) c2, c3, c4 = c2 or 0, c3 or 0, c4 or 0
  if c >= 0xC2 and c <= 0xDF then if c2 >= 0x80 and c2 <= 0xBF then return p + 1 end
  elseif c >= 0xE0 and c <= 0xEF then
    local lo, hi = c == 0xE0 and 0xA0 or 0x80, c == 0xED and 0x9F or 0xBF
    if c2 >= lo and c2 <= hi and c3 >= 0x80 and c3 <= 0xBF then return p + 2 end
  elseif c >= 0xF0 and c <= 0xF4 then
    local lo, hi = c == 0xF0 and 0x90 or 0x80, c == 0xF4 and 0x8F or 0xBF
    if c2 >= lo and c2 <= hi and c3 >= 0x80 and c3 <= 0xBF and c4 >= 0x80 and c4 <= 0xBF then return p + 3 end end
  return p end
local STEP = 32
local function scan(s)                          -- false (ASCII), or {n = characters, [k] = the byte of character (k - 1) * STEP}
  if not s:find("[\128-\255]") then return false end
  local o, p, n, z = {}, 1, 0, #s
  while p <= z do if n % STEP == 0 then o[n // STEP + 1] = p end n = n + 1 p = cend(s, p) + 1 end
  o.n = n return o end
local CK, CV = {}, {}                           -- the 16 long strings used last, most recent first
local function starts(s)
  if #s <= 64 then return scan(s) or nil end
  for i = 1, #CK do if CK[i] == s then local o = CV[i]
    if i > 1 then table.remove(CK, i) table.remove(CV, i) table.insert(CK, 1, s) table.insert(CV, 1, o) end return o or nil end end
  local o = scan(s) table.insert(CK, 1, s) table.insert(CV, 1, o) if #CK > 16 then CK[17], CV[17] = nil, nil end return o or nil end
local LS, LI, LP                                -- the last position found: s[i] in order steps on from it
local function cpos(s, o, i)                    -- the byte where character i (0-based) starts; #s + 1 at the end
  if i >= o.n then return #s + 1 end
  local p, k
  if LS == s and LI <= i and i - LI < i % STEP + 1 then p, k = LP, i - LI else p, k = o[i // STEP + 1], i % STEP end
  for _ = 1, k do p = cend(s, p) + 1 end LS, LI, LP = s, i, p return p end
local function clen(s) local o = starts(s) return o and o.n or #s end
local function csub(s, a, b)                    -- characters a+1 .. b (0-based, b exclusive)
  local o = starts(s) if not o then return s:sub(a + 1, b) end
  if a >= b then return "" end return s:sub(cpos(s, o, a), cpos(s, o, b) - 1) end
local function cindex(s, bytepos)               -- the index of the character a byte belongs to
  local o = starts(s) if not o then return bytepos - 1 end
  local lo, hi = 1, #o while lo < hi do local m = (lo + hi + 1) // 2 if o[m] <= bytepos then lo = m else hi = m - 1 end end
  local p, c = o[lo], (lo - 1) * STEP while true do local q = cend(s, p) + 1 if q > bytepos then return c end p, c = q, c + 1 end end
local function cstart(s, bytepos)               -- does a character start at this byte (or the string end there)?
  if bytepos > #s then return true end local o = starts(s) if not o then return true end
  return cpos(s, o, cindex(s, bytepos)) == bytepos end
local function cfind(s, p)                      -- the character index of p in s, or -1: only a match of whole characters counts
  local init = 1 while true do local a = s:find(p, init, true) if not a then return -1 end
    if cstart(s, a) and cstart(s, a + #p) then return cindex(s, a) end init = a + 1 end end
M.clen, M.cend = clen, cend
function M.cindex(s, bytepos) if bytepos > #s then return clen(s) end return cindex(s, bytepos) end   -- for match positions
function M.cbyte(s, i) local o = starts(s) if not o then return i + 1 end return cpos(s, o, i) end   -- character i -> byte
local LM, MMETH, SM, MPROP = {}, {}, {}, {}          -- members of lists, maps, strings (filled below)
local mapget, mapset
local function mget(m, k) if type(k) ~= "string" and mtype(k) ~= "integer" then k = keyof(k, true) end return m.v[k] end
local function twin(m, k)                       -- a key not in m whose other spelling (1 / "1") is: an error, as 1 == "1" is
  if type(k) ~= "string" and not isint(k) or m.i[k] ~= nil then return k end
  if type(k) ~= "string" then local o = tostring(k) if m.i[o] ~= nil then fail("the map has the key \"" .. o .. "\" (text), not " .. o .. " (a number); look it up as k.toString()") end return k end
  if k:find("^%-?%d+$") then local o = math.tointeger(tonumber(k)) if o and tostring(o) == k and isint(o) and m.i[o] ~= nil then
    fail("the map has the key " .. k .. " (a number), not \"" .. k .. "\" (text); look it up as k.toInt()") end end
  return k end
-- a lookup the script wrote: the key as stored (1.0 is 1), and its text twin checked on that key, as 'in' does
-- m.fold: a map of HTTP headers (lower-case keys): a lookup folds the key's case
local function uget(m, k) if type(k) ~= "string" and mtype(k) ~= "integer" then k = keyof(k, true) elseif m.fold and type(k) == "string" then k = k:lower() end
  local v = m.v[k] if v == nil and k ~= NOKEY then twin(m, k) end return v end
-- Length catches growth. Count removals too, since an insertion can restore the length before the next iteration.
function M.removed(o) o.removals = (o.removals or 0) + 1 end
local function mdel(m, k) if type(k) ~= "string" and mtype(k) ~= "integer" then k = keyof(k, true) end local p = m.i[k] if not p then return nil end local v = m.v[k]
  M.removed(m) table.remove(m.k, p) m.i[k] = nil m.v[k] = nil for j = p, #m.k do m.i[m.k[j]] = j end return v end
M.mdel = mdel
local function MM(...) local m = newmap() local n = select("#", ...) for i = 1, n, 2 do local k, v = select(i, ...) put(m, k, v) end return m end
local str                                        -- the text of a value (below; tolist names a range with it)
local function islist(x) return getmetatable(x) == LIST end
local function ismap(x) return getmetatable(x) == MAP end
local function tolist(x)                        -- list from a list, range or plain array
  if islist(x) then return x end
  local m = getmetatable(x)
  if m == RANGE then local n = rsize(x)
    if n > 1 << 26 then fail("the range " .. str(x) .. " has " .. n .. " elements, too many to make a list; loop over it with for") end
    local o = newlist() local a, z, s = rb(x) for i = a, z, s do o.n = o.n + 1 o[o.n] = i end return o end
  if type(x) == "table" and m == nil then local o = newlist(#x) for i = 1, #x do o[i] = x[i] end return o end
  fail("expected a list, not " .. kind(x)) end
M.newlist, M.newmap, M.put, M.islist, M.ismap, M.tolist = newlist, newmap, put, islist, ismap, tolist
M.mget = mget

function str(x, depth, on)   -- on: the lists and maps being printed, so a cycle prints […]
  local t = type(x)
  if t == "string" then return x end
  if x == nil then return "null" end
  if t == "number" then return numstr(x) end
  if t == "boolean" then return x and "true" or "false" end
  if getmetatable(x) == BOX then return numstr(x) end
  depth = (depth or 0) + 1 if depth > 50 then return "…" end
  local m = getmetatable(x)
  if m == LIST or m == MAP then
    if on and on[x] then return "[…]" end
    -- on.n: the bytes of the whole text so far, kept as it grows, so a text past MAXSTR (one list many times) is
    -- refused before it is built. A part's text sets it exactly (put), whatever the part counted itself
    on = on or {n = 0} on[x] = true local r, start = nil, on.n
    local function part(y) local mark = on.n local s = str(y, depth, on) on.n = mark + #s room(on.n, "toString") return s end
    if m == LIST then local o = {} for i = 1, x.n do o[i] = part(x[i]) on.n = on.n + 2 end r = "[" .. concat(o, ", ") .. "]"
    elseif x.cid == "error" then local f, l = x.v.file, x.v.line r = (f ~= nil and l ~= nil and str(f) .. ":" .. str(l) .. ": " or "") .. part(x.v.message)
    elseif x.cls then local o = {} for i, k in ipairs(x.k) do o[i] = part(k) .. "=" .. part(x.v[k]) on.n = on.n + 3 end r = x.cls .. "(" .. concat(o, ", ") .. ")"
    elseif #x.k == 0 then r = "[:]"
    else local o = {} for i, k in ipairs(x.k) do o[i] = part(k) .. ": " .. part(x.v[k]) on.n = on.n + 4 end r = "[" .. concat(o, ", ") .. "]" end
    on[x] = nil on.n = start + #r room(on.n, "toString") return r end
  if m == RANGE then local s = x.s or 1
    return numstr(x.a) .. (s < 0 and " downTo " or x.incl and ".." or " until ") .. numstr(x.b) .. ((s ~= 1 and s ~= -1) and " step " .. math.abs(s) or "") end
  if m == THROWN then return str(x.value, depth, on) end
  if t == "function" then return "function" end
  local s = spec(x, m) if s then return s.str and s.str(x) or s.name end
  if untrusted() then return (kind(x):gsub("^an? ", "")) end   -- never a foreign __tostring
  local ok, r = pcall(tostring, x) return ok and r or "object" end
M.str = str

-- operators -------------------------------------------------------------------
local function num(x, op) if type(x) ~= "number" and getmetatable(x) ~= BOX then fail("'" .. op .. "' needs numbers, not " .. kind(x) ..
  (type(x) == "string" and op == "*" and "; a repeated string is s.repeat(n)" or type(x) == "string" and op == "%" and "; to format write \"%s\".format(x)" or "")) end return x end
-- names from Groovy and old Kotlin, for "has no method" (the compiler has the same table)
local OTHERNAME = {list = {indexOfFirst = "indices.firstOrNull { pred(xs[it]) } ?: -1", indexOfLast = "indices.reversed().firstOrNull { pred(xs[it]) } ?: -1", collect = "map { }", getOrElse = "getOrNull(i) ?: default", groupingBy = "groupBy { … } (then .mapValues { k, v -> v.size } for counts)", findAll = "filter { }", inject = "fold(start) { }", each = "forEach { }", eachWithIndex = "forEachIndexed { i, x -> }",
    every = "all { }", append = "add(x)", extend = "addAll(l)", pop = "removeLast() or removeAt(i)", push = "add(x)", includes = "contains(x), or x in xs", some = "any { }", concat = "xs + other", findIndex = "indexOfFirst { }", unshift = "add(0, x)", shift = "removeAt(0)", slice = "subList(a, b), or drop(n) / take(n)", index = "indexOf(x)", thenBy = "sortedBy { [first key, second key] }; a descending text key: sort twice, the other key first (sorts are stable): sortedBy { it.name }.sortedByDescending { it.dept }; a descending number: sortedBy { [it.dept, -it.n] }", thenByDescending = "sortedBy { [first key, second key] }; a descending text key: sort twice, the other key first (sorts are stable): sortedBy { it.name }.sortedByDescending { it.dept }; a descending number: sortedBy { [it.dept, -it.n] }", unique = "distinct()", join = "joinToString(sep)", collectEntries = "associateWith { } or associateBy { }", maxOf = "map { … }.max(), or maxBy { … } for the element", minOf = "map { … }.min(), or minBy { … } for the element"},
  string = {startswith = "startsWith(s)", endswith = "endsWith(s)", lower = "lowercase()", upper = "uppercase()", strip = "trim(), or removeSurrounding(s)", lstrip = "trimStart(), or removePrefix(s) for a given start", rstrip = "trimEnd(), or removeSuffix(s) for a given ending", replaceAll = "replace(re { … }, to); replace(text, to) takes text, as Java's replace", toInstant = "s.toEpoch() (ISO 8601 with a zone)", strptime = "s.toEpoch(\"%d/%b/%Y:%H:%M:%S %z\") with a zone field, s.toEpochLocal(pattern) for local time", toRationalOrNull = "try { s.toRational() } catch (e) { null }, or s.toDoubleOrNull() for a Double", toEpochSecond = "s.toEpoch()",
    join = "xs.joinToString(sep), on the list", find = "indexOf(s)", tokenize = "split(sep)", padLeft = "padStart(n)", padRight = "padEnd(n)", execute = "run { … }", toUpperCase = "uppercase()", toLowerCase = "lowercase()", includes = "contains(s)", charAt = "s[i]", trimIndent = "a \"\"\"…\"\"\" string already drops the common indentation", localeCompare = "compareTo(s), or a < b (by code point)", slice = "substring(a, b)", toInteger = "toInt()"},
  number = {pow = "pow(x, n)", toEpochSecond = "the number is the seconds already; text to seconds is s.toEpoch()", format = "\"%.2f\".format(x) for a number; for a time t.utcText(\"%Y-%m-%d\")", compareTo = "a < b, a == b", abs = "abs(x)", toInteger = "toInt()", toFixed = "\"%.2f\".format(x), or x.decimal(2)", toRational = "x.decimal(n): a Double rounded to n places, exact", toBigDecimal = "x.decimal(n): a Double rounded to n places, exact"},
  map = {items = "for ((k, v) in m), or m.entries", toList = "entries (a list of [key: k, value: v])", keySet = "keys (a list)", entrySet = "entries", containsValue = "values.contains(v)", maxByOrNull = "m.entries.maxByOrNull { it.value }", minByOrNull = "m.entries.minByOrNull { it.value }", maxBy = "m.entries.maxBy { it.value }", minBy = "m.entries.minBy { it.value }", each = "forEach { k, v -> }", collect = "map { k, v -> }", findAll = "filter { k, v -> }", sort = "m.keys.sorted() (maps keep their order of insertion)"}}
do -- Char methods (dsh has no Char: a character is a one-character string), equals, missing collection names
  local NOCHAR = "dialectsh script has no Char type: a character is a one-character string"
  local S, L, N, Mp = OTHERNAME.string, OTHERNAME.list, OTHERNAME.number, OTHERNAME.map
  S.toBigDecimal = "toRational() (exact), or toDouble()" S.isInteger = "toIntOrNull() != null" S.isNumber = "toDoubleOrNull() != null"
  L.collectEntries = "associate { [key, value] } (a two-element list for each element)"
  S.code = "c.bytes() for the UTF-8 bytes (an ASCII character's code: c.bytes()[0]), and \"%c\".format(n) for the character of a code (" .. NOCHAR .. ")"
  S.isDigit = "c.matches(re { [0-9] })" S.isLetter = "c.matches(re { \\p{L} })" S.isLetterOrDigit = "c.matches(re { [\\p{L}\\p{N}] })"
  S.isUpperCase = "c.matches(re { \\p{Lu} })" S.isLowerCase = "c.matches(re { \\p{Ll} })" S.isWhitespace = "c.isBlank()" S.digitToInt = "c.toInt()"
  S.equals = "a == b (for ignoreCase: a.lowercase() == b.lowercase())" S.map = "toList().map { } (a list of one-character strings)"
  S.filter = "toList().filter { }.joinToString(\"\")" S.count = "toList().count { }" S.all = "toList().all { }" S.any = "toList().any { }"
  S.replaceFirstChar = "s.take(1).uppercase() + s.drop(1)" S.capitalize = S.replaceFirstChar S.toCharArray = "toList() (one-character strings)"
  N.toChar = "\"%c\".format(n) (" .. NOCHAR .. ")" N.equals = "a == b" N.intdiv = "a div b (integer division toward zero, as Groovy's intdiv); a.floorDiv(b) rounds down" N.div = "a div b (an operator, as until is), or a / b for the exact quotient"
  L.equals = "a == b" L.zipWithNext = "windowed(2) (lists of two)" L.foldRight = "reversed().fold(start) { acc, x -> … }"
  L.filterIndexed = "indices.filter { p(it, xs[it]) }.map { xs[it] }" L.single = "first(), after assert(xs.size == 1)"
  L.takeWhile = "a loop that breaks: for (x in xs) { if (!p(x)) break; out.add(x) }" L.dropWhile = "drop(xs.indices.firstOrNull { !p(xs[it]) } ?: xs.size)"
  Mp.equals = "a == b" Mp.any = "entries.any { }" Mp.all = "entries.all { }" Mp.none = "entries.none { }" Mp.filterKeys = "filter { k, v -> p(k) }" Mp.filterValues = "filter { k, v -> p(v) }"
end
-- a Groovy or Kotlin name's dialectsh spelling, else the closest member name ("did you mean")
local function othername(n, k)
  local h = OTHERNAME[k][n]
  if h then return "; dialectsh script says " .. h end
  local t = k == "string" and SM or k == "list" and LM or k == "map" and MMETH or k == "number" and NUMM
  local w = t and M.purelib("suggest").near(n, t)
  return w and "; did you mean '" .. w .. "'?" or ""
end
local D = {}                                     -- the part every script shares; each script gets a copy with its own I/O
-- run { }.stream() in generated code (lib/dsh/run.lua); level 3 hands it the Sequence lib/rt/dprelude.lua made already
function D.streamseq(f) if type(f) == "function" then return M.streamseq(f) end return f end
function D.L(...) return L(...) end
function D.M(...) return MM(...) end
function D.Lx(...) local o = newlist() for i = 1, select("#", ...) do local l = select(i, ...) for j = 1, l.n do o.n = o.n + 1 o[o.n] = l[j] end end return o end
function D.Mx(...) local o = newmap() for i = 1, select("#", ...) do local m = select(i, ...) for _, k in ipairs(m.k) do put(o, k, m.v[k]) end end return o end
-- json { } objects are maps read from data (spec/10): no member properties, as parseJson's
function D.JM(...) local m = MM(...) m.data = true return m end
function D.JMx(...) local m = D.Mx(...) m.data = true return m end
function D.P(x) return setmetatable({x}, PBOX) end
-- a sql value that is the whole of an IN ( ) list: a list there is bound as one JSON text (lib/rt/dsh.lua sqltext)
function D.PI(x) return setmetatable({x, true}, PBOX) end
function M.unbox(x) if getmetatable(x) == PBOX then return true, x[1] end return false end
function D.nop() end
-- the parts of spec/16 that have a name but no body yet (blocks cli and sel, prelude stubs)
function D.notbuilt(what) local w, h = what:match("^(.-)(;.*)$") fail((w or what) .. ": not built yet" .. (h or "")) end
-- the lazy extension loader (spec/16 §12): lib/pure/<n>.lua returns function(M) -> its module, loaded on first use by
-- a member or a prelude name, so start-up does not grow. host.lib(n) gives the chunk's function (level 3: through the bridge)
M.EXT = {}
function M.ext(n) local e = M.EXT[n] if not e then e = host.lib(n)(M) M.EXT[n] = e end return e end
-- a pure module that is no extension of M (the table store, lib/pure/tstore.lua and its parts): loaded once per state
do local PL = {} function M.purelib(n) local e = PL[n] if e == nil then e = host.lib(n) PL[n] = e end return e end end
-- owned objects (spec/16 L3): what a script opened and must close (a Sequence source with a close). One registry per
-- script (M.owner, set by its environment), drained at every end of it: after tasks and onExit, on exit(), an error, a signal.
-- at: each object's order of owning, so the drain closes the newest first (spec/16 §3, §6.7)
function M.newowner() return {set = {}, at = {}, n = 0, k = 0} end
M.owner = M.newowner()
function M.own(o, close) local r = M.owner r.set[o] = close r.n = r.n + 1 r.k = r.k + 1 r.at[o] = r.k return r end
function M.disown(r, o) local c = r.set[o] if c then r.set[o] = nil r.at[o] = nil r.n = r.n - 1 end return c end
-- close all, newest first (each close under pcall); -> how many were open, the first close's error
function M.drain(r) local l, at = {}, r.at for o in pairs(r.set) do l[#l + 1] = o end local first
  table.sort(l, function(a, b) return at[a] > at[b] end)
  for i = 1, #l do local c = M.disown(r, l[i]) if c then local ok, e = pcall(c) if not ok and first == nil then first = e end end end
  return #l, first end
-- databases (spec/16 §6.7): db.use { } and db.transaction { }, run by the script's state at both levels. ops: close(db),
-- exec(db, line, sql), intx(db) (a transaction is open); at level 3 they cross the bridge, and the trusted side owns
-- every database it opened, so a signal (no finally runs there) still closes it, which rolls back an open transaction
-- the block runs under M.tpcall, so an error out of it keeps its call trace (spec/10 "Call traces")
function M.dbuse(db, f, ops)
  if type(f) ~= "function" then fail("use needs a block: db.use { db -> … }") end
  local r = table.pack(M.tpcall(f, db))
  local ok, e = pcall(ops.close, db)
  if not r[1] then error(r[2], 0) end
  if not ok then error(e, 0) end
  return r[2] end
-- the task whose transaction block is open on a database, and how deep (weak: the database or its handle)
do local TXOWN = setmetatable({}, {__mode = "k"})
local MAINTASK = {}
function M.dbtx(db, f, ops)
  if type(f) ~= "function" then fail("transaction needs a block: db.transaction { … }") end
  local cur = M.SCHED and M.SCHED.current() or MAINTASK
  local o = TXOWN[db]
  if o and o.n > 0 and o.task ~= cur then fail("db.transaction: the database is in a transaction block of another task, which its statements would join; give each task its own connection (sqlite.open)") end
  local line = select(2, where())
  -- inside a transaction (an outer block, or BEGIN in sql { }): a savepoint, rolled back alone
  local nested = ops.intx(db)
  ops.exec(db, line, nested and "SAVEPOINT dialectsh_tx" or "BEGIN")
  if not o or o.n == 0 then o = {task = cur, n = 0} TXOWN[db] = o end
  o.n = o.n + 1
  local r = table.pack(M.tpcall(f))
  o.n = o.n - 1
  local ok, e = r[1], r[2]
  if ok then local iok, open = pcall(ops.intx, db)
    if not iok then ok, e = false, open
    elseif not open then ok, e = pcall(failat, line, "db.transaction: the block ended the transaction itself (COMMIT or ROLLBACK in sql { }); the block commits when it ends and rolls back on an error: throw to roll back") end end
  if ok then
    local cok, ce = pcall(ops.exec, db, line, nested and "RELEASE dialectsh_tx" or "COMMIT")
    if cok then return r[2] end
    ok, e = false, ce end
  local iok, open = pcall(ops.intx, db)
  if iok and open then pcall(ops.exec, db, line, nested and "ROLLBACK TO dialectsh_tx; RELEASE dialectsh_tx" or "ROLLBACK") end
  error(e, 0) end end
-- Bytes (spec/16 L2): Bytes.of(…); the kind itself is lib/pure/dbytes.lua
do local BC = {__name = "Bytes"}
  M.register(BC, {name = "Bytes class", m = {of = function(_, ...) return M.ext("dbytes").of(...) end}, arity = {}, str = function() return "Bytes" end})
  D.Bytes = setmetatable({}, BC) end
-- prelude objects and functions of spec/16 (L5) that come with later packages: each is a name now, and any use of it
-- (a call, a member, a method) says so
-- File (spec/16 §3): File(p), File.createTemp(…), File.createTempDir(…), File.withTempDir { }; the kind itself is
-- lib/pure/dfile.lua. Effects go to M.hostfs(op, …): the trusted runtime (lib/rt/dsh_file.lua), or the bridge at level 3
M.hostfs = function() fail("files are not available here") end
do local FC = {__name = "File"}
  FC.__call = function(_, p, ...) if select("#", ...) > 0 then fail("File takes one path: File(\"dir\") / \"name\" joins more") end return M.ext("dfile").make(p) end
  M.register(FC, {name = "File class", str = function() return "File" end, anyopts = false,
    m = setmetatable({}, {__index = function(_, k) local f = M.ext("dfile").CM[k] return f end}),
    opts = setmetatable({}, {__index = function(_, k) return M.ext("dfile").copts[k] end}),
    hint = function(n) return n == "createTempFile" and "; dialectsh script says File.createTemp(prefix = …)" or "" end,
    members = function() return {m = M.ext("dfile").CM} end})
  D.File = setmetatable({}, FC) end
-- async tasks (spec/16 §8): lib/pure/dasync.lua over lib/pure/dsched.lua, loaded on first use. The host gives
-- M.hostschedio() and may give M.hostasyncok() (why async is refused here) and M.onsched(sched)
M.dschedlib = function() return host.lib("dsched") end
M.hostschedio = function() fail("async tasks are not available here") end
for n in ("async awaitAll scope withTimeout"):gmatch("%S+") do D[n] = function(...) return M.ext("dasync")[n](...) end end
-- the prelude objects of the small library (spec/16 §6): a name now, its module loaded on first use (lib/pure/drandom.lua,
-- dmath.lua); the object stands for the module's, whose registered members answer
do local function lazy(n, get, callable)
    local mt = {__name = n} local s = {name = n, str = function() return n end}
    local function real() local o = get() return o, OBJ[getmetatable(o)] end
    -- Only constructors forward calls. Other calls must fail at the script's own call site.
    if callable then mt.__call = function(_, ...) return (real())(...) end end
    s.m = setmetatable({}, {__index = function(_, k) local o, rs = real() local f = rs.m and rs.m[k] if f then return function(_, ...) return f(o, ...) end end end})
    s.arity = setmetatable({}, {__index = function(_, k) local _, rs = real() return rs.arity and rs.arity[k] end})
    s.opts = setmetatable({}, {__index = function(_, k) local _, rs = real() return rs.opts and rs.opts[k] end})
    s.any = function(_, k) return D.get((real()), k) end
    s.member = function(_, k) return M.member((real()), k) end
    s.hint = function(k) local _, rs = real() return rs.hint and rs.hint(k) or "" end
    -- the real module's spec, for the prompt's completion
    s.members = function() local _, rs = real() return rs end
    M.register(mt, s) D[n] = setmetatable({}, mt) end
  lazy("Random", function() return M.ext("drandom").Random end, true)
  lazy("SecureRandom", function() return M.ext("drandom").SecureRandom end)
  lazy("math", function() return M.ext("dmath") end)
  -- Table (spec/16 §15.3): its sources, lib/pure/dtable.lua
  lazy("Table", function() return M.ext("dtable").Table end)
  -- http, digest, hmac (spec/16 §5, §6.1): lib/pure/dnet.lua; effects through M.hosthttp (lib/rt/dsh_http.lua, or the bridge)
  lazy("http", function() return M.ext("dnet").http end)
  function D.digest(a, x) return M.ext("dnet").digest(a, x) end
  function D.hmac(a, k, x) return M.ext("dnet").hmac(a, k, x) end
  M.hosthttp = function() fail("http is not available here") end
  function D.uuid() return M.ext("drandom").uuid() end
  function D.uuid7() return M.ext("drandom").uuid7() end
  -- percent-encoding of one URL component (RFC 3986: the unreserved characters stay; a space is %20, '+' is %2B), as
  -- JavaScript's encodeURIComponent. A whole URL is not encoded (its '/', '?' and '&' would be); http's query and form
  -- options encode their parts already
  function D.urlEncode(x, ...)
    if select("#", ...) > 0 then fail("urlEncode takes one value: the text of one URL component") end
    if isnum(x) or type(x) == "boolean" then x = M.shown(x) end
    if type(x) ~= "string" then fail("urlEncode takes text (one URL component), not " .. kind(x)) end
    local _, k = x:gsub("[^A-Za-z0-9%-%._~]", "") room(#x + 2 * k, "urlEncode")
    return (x:gsub("[^A-Za-z0-9%-%._~]", function(c) return fmt("%%%02X", c:byte()) end)) end
  -- the reverse: every %XX becomes its byte; '+' stays '+' (form decoding is not guessed); a '%' without two hex digits
  -- is an error
  function D.urlDecode(x, ...)
    if select("#", ...) > 0 then fail("urlDecode takes one value: the text of one URL component") end
    if type(x) ~= "string" then fail("urlDecode takes text, not " .. kind(x)) end
    local i = x:find("%%") while i do
      if not x:sub(i + 1, i + 2):match("^%x%x$") then fail("urlDecode: the '%' at offset " .. cindex(x, i) .. " is not followed by two hex digits") end
      i = x:find("%%", i + 3) end
    return (x:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)) end
  -- isTty("stdin" | "stdout" | "stderr"): whether that stream of the script is a terminal (stdin.isTty() too)
  local TTYFD = {stdin = 0, stdout = 1, stderr = 2}
  function D.isTty(x, ...)
    if select("#", ...) > 0 or TTYFD[x] == nil then fail("isTty takes the stream to ask about: isTty(\"stdin\"), isTty(\"stdout\") or isTty(\"stderr\")") end
    return M.hoststdin("tty", TTYFD[x]) end
  -- readSecret(prompt): a line typed at the terminal without echo (a password); the prompt goes to standard error.
  -- Refused when standard input is no terminal: a secret from a pipe or a file is read as text (stdin.readLine())
  function D.readSecret(p, ...)
    if select("#", ...) > 0 then fail("readSecret takes one value: the prompt") end
    if p == nil then p = "" end
    if type(p) ~= "string" then fail("readSecret takes the prompt as text, not " .. kind(p)) end
    return M.hoststdin("secret", p) end
  -- cli(args) { … } (lib/dsh/cli.lua): its declarations, the arguments, and the script's print, eprintln and exit
  -- in a task script (spec.tasks) outside a task body, cli takes the options before the first task name and leaves the
  -- rest to the task runner (spec/16 §6.5): d.taskargs, which __d.finish gives it
  function D.cli(spec, argv, print, eprint, exit, d)
    local inside = d and (d.intask or 0) > 0
    local top = spec.tasks and d and not inside
    if inside and argv == d.args then argv = d.B.task.values() end
    local rec, rest = M.ext("dcli").run(spec, argv, print, eprint, exit, top)
    if top then d.taskargs = rest end return rec end
  -- the host's random bytes (getrandom): lib/rt/dsh.lua, and at level 3 the bridge
  M.hostrandom = function() fail("random numbers are not available here") end
  M.hostu7 = function() fail("uuid7 is not available here") end
  -- script: the running script's facts, from the host (M.hostscript() -> {file =, dir =, name =, pid =, ppid =}; level 3: copied in)
  local SC = {__name = "script"}
  local function fact(k) return function() return M.hostscript()[k] end end
  -- script.file and script.dir are Files (spec/16 §6.3); null for -c and the prompt
  local function ffact(k) return function() local p = M.hostscript()[k] if p == nil then return nil end return M.ext("dfile").new(p) end end
  M.hostscript = function() fail("script is not available here") end
  local SCH = "; script has the properties file, dir, name, pid and ppid"
  M.register(SC, {name = "script", get = {file = ffact("file"), dir = ffact("dir"), name = fact("name"), pid = fact("pid"), ppid = fact("ppid")},
    any = function(_, k) fail("script has no property '" .. tostring(k) .. "'" .. SCH .. (k == "path" and "; the file's path is script.file" or "")) end,
    hint = function(k) return (k == "dir" or k == "file" or k == "name" or k == "pid" or k == "ppid") and "; it is a property: write script." .. k or SCH end, str = function() return "script" end})
  D.script = setmetatable({}, SC) end
-- data classes: a record is a map with cls (the name, for messages), cid (the declaration: equality and copy go by it) and
-- the declaration's var fields (CLS[cid].var; the others are read-only). cid is a string the compiler makes unique per
-- declaration in this process, so it crosses to the other level and back unchanged.
local CLS = {}
-- ty: the declared types of the properties (name -> spec), checked when a var property changes and in copy()
local function regclass(cid, vars, ty)
  local c = CLS[cid] if c then if ty and not c.ty then c.ty = ty end return c end
  c = {var = {}, vars = vars, ty = ty} for f in vars:gmatch("%S+") do c.var[f] = true end CLS[cid] = c return c end
M.regclass = regclass
function M.classvars(cid) local c = CLS[cid] return c and c.vars or "" end
function D.rec(cls, cid, vars, keys, ...) regclass(cid, vars, keys.ty) local m = newmap() for i, k in ipairs(keys) do put(m, k, (select(i, ...))) end m.cls, m.cid = cls, cid return m end
-- a hoisted function that uses top-level vals: a stub until the line that gives the last of them its value has run
local EARLY = setmetatable({}, {__mode = "k"})
-- (the stub and D.define's are the function to a map's method and a declared type: M.fnlike)
function D.early(n, dep, line, fn) local e = {fn = fn}
  local function stub(...) if e.ok then return e.fn(...) end fail("'" .. n .. "' is called before line " .. line .. " has run: it uses '" .. dep .. "', which gets its value there") end
  EARLY[stub] = e return M.fnlike(stub, fn) end
-- a function of a block named by another before its definition: called before the definition has run, an error
-- (__d.define fills it in: a value taken before is the function afterwards, and === holds)
local LATER = setmetatable({}, {__mode = "k"})
-- (need, np: the arguments a call must give and the parameters, so a declared function type and a map's method see
-- them before the definition has run)
function D.notyet(n, line, need, np) local e = {}
  local function stub(...) if e.fn then return e.fn(...) end fail("'" .. n .. "' is called before its definition" .. (line and " on line " .. line or "") .. " has run") end
  LATER[stub] = e
  if need then D.need(stub, need) end
  if np == 1 then D.itl(stub) end
  return stub end
function D.define(stub, fn) LATER[stub].fn = fn return M.fnlike(stub, fn) end
function D.ready(f) local e = EARLY[f] if e then e.ok = true end return f end   -- the same function before and after: === holds
function D.same(a, b) return rawequal(a, b) and mtype(a) == mtype(b) end   -- 1 === 1.0 is false (Lua's raw equality is by value)
-- null is no Boolean either: a missing key or a misspelled option would be a quiet "no"
function D.b(x) if x == true or x == false then return x end
  if x == nil then fail("a condition needs a Boolean, not null; write x == true, x ?: false, or x != null") end
  fail("a condition needs a Boolean, not " .. kind(x) .. (isnum(x) and "; compare it: x != 0" or type(x) == "string" and "; test it: s.isEmpty()" or ismap(x) and x.cls and "; test it: x != null" or (islist(x) or ismap(x)) and "; test it: x.isEmpty()" or "")) end
-- arithmetic: Ints in 64 bits on the fast path; rationals exact; an overflow an error (numover); a Double only beside a Double or an integer
local exact = isexact
-- a * b, or a / b when inv, of two exact numbers, one of them a Rational: nil when the result does not fit. -2^63 has no
-- fraction form, so it goes in halved (-2^62) and the result is doubled (or halved, as the divisor): a result that fits
-- comes through the halved step too (its denominator is even where -2^63 cancels, so the step's fits)
local function mulx(a, b, inv)
  if not inv and mtype(a) == "integer" and mtype(b) == "integer" then local r = a * b
    if a == 0 or (r // a == b and (a ~= -1 or b ~= MININT)) then return r end return nil end
  if a == MININT then local r = mulx(-(1 << 62), b, inv) return r and mulx(r, 2) end
  if b == MININT then local r = mulx(a, -(1 << 62), inv) return r and (inv and mulx(r, 2, true) or mulx(r, 2)) end
  local na, pa, qa = parts(a) local nb, pb, qb = parts(b)
  if inv then pb, qb = qb, pb end
  return mulp(na, pa, qa, nb, pb, qb) end
-- parts for the wide paths: -2^63's magnitude as the word itself, which big() reads unsigned
local function uparts(x) if x == MININT then return true, MININT, 1 end return parts(x) end
-- text + a value: the text, then the value's text, as a template shows it (a fraction with no decimal form is refused)
function NT.join(a, b) if b == nil then fail("'+' joins text with null; to show the word null write s + x.toString(), if nothing is meant s + (x ?: \"\")") end
  local sa, sb = str(a), M.shown(b) if memory and #sa + #sb > 1048576 then memory(#sa + #sb) end return sa .. sb end
-- the advice of D.add for text that reads as a number: the conversion that takes this text, and a join that shows
-- this number (a template refuses a fraction with no decimal form)
-- (the conversion of text s that reads as the number v)
function NT.textnum(s, v) return not isint(v) and "s.toRational()" or s:find("^[+-]?%d+$") and "s.toInt()" or s:find("^%s*[+-]?%d+%s*$") and "s.trim().toInt()" or "s.toRational()" end
-- (v nil: text too large or small to read exactly, whose sum is a Double's; a fraction has none)
function NT.plusway(a, b, v)
  return (v ~= nil and "for the sum, if it fits, write " .. NT.textnum(a, v) .. " + n; " or a:find("/", 1, true) and "" or "for an approximate sum write s.toDouble() + n; ")
    .. "to join write " .. (M.finite(b) and "\"$s$n\" or " or "") .. "s + n.toString()" end
function D.add(a, b)
  if mtype(a) == "integer" and mtype(b) == "integer" then local r = a + b
    if (a ~ r) & (b ~ r) >= 0 then return r end return numover("+", a, b) end
  -- two strings join (NT.join without its checks, which pass)
  if type(a) == "string" and type(b) == "string" then if memory and #a + #b > 1048576 then memory(#a + #b) end return a .. b end
  if isnum(a) and isnum(b) then
    if exact(a) and exact(b) then local na, pa, qa = parts(a) local nb, pb, qb = parts(b) return addp(na, pa, qa, nb, pb, qb) or numover("+", a, b) end
    return asdouble(a, "+") + asdouble(b, "+") end
  local ta, tb = type(a), type(b)
  if ta == "table" then local s = OBJ[getmetatable(a)] if s and s.add then return s.add(a, b) end end
  if tb == "string" and ta ~= "string" and not islist(a) then   -- Kotlin's rule (a list on the left appends it): text joins only with a string on the left
    fail("'+' cannot join " .. kind(a) .. " and a string; " .. (a == nil and "to show the word null write x.toString() + s, if nothing is meant (x ?: \"\") + s"
      or "to join in this order write x.toString() + s" .. (M.finite(a) and " or \"$x$s\"" or "") .. (function() if not isnum(a) then return "" end local v, big = M.parse(b)
        if v ~= nil then return "; for the sum, if it fits, write x + " .. NT.textnum(b, v) end
        if big and not b:find("/", 1, true) then return "; for an approximate sum write x + s.toDouble()" end return "" end)())) end
  if ta == "string" then
    -- text that reads as a number, plus a number: a command's "8" + 1 would be "81" quietly; a string literal too
    -- ("10" + 5), so that naming the text changes nothing
    local v, big if isnum(b) then v, big = M.parse(a) end if v ~= nil or big then local t = #a > 40 and a:sub(1, 37) .. "..." or a
      -- (a fraction with no decimal form is not joined either: NT.join refuses it)
      fail("'+' " .. (M.finite(b) and "joins the text \"" .. t .. "\" with " .. str(b) .. ", giving \"" .. t .. str(b) .. "\"; " or "between the text \"" .. t .. "\" and " .. str(b) .. ", a fraction with no decimal form: ") .. NT.plusway(a, b, v)) end
    return NT.join(a, b) end
  if islist(a) then local o = newlist(a.n) for i = 1, a.n do o[i] = a[i] end
    if islist(b) then for i = 1, b.n do o[o.n + i] = b[i] end o.n = o.n + b.n else o.n = o.n + 1 o[o.n] = b end return o end
  if ismap(a) and ismap(b) then local o = newmap() for _, k in ipairs(a.k) do put(o, k, a.v[k]) end for _, k in ipairs(b.k) do put(o, k, b.v[k]) end return o end
  fail("'+' cannot join " .. kind(a) .. " and " .. kind(b) .. ((a == nil or b == nil) and "; a missing map key reads null: m[k] = (m[k] ?: 0) + 1, or m.getOrDefault(k, 0)" or "")) end
function D.sub(a, b)
  if mtype(a) == "integer" and mtype(b) == "integer" then local r = a - b
    if (a ~ b) & (a ~ r) >= 0 then return r end return numover("-", a, b) end
  -- a registered type's own '-' (a DateTime: dt - seconds, dt - dt2)
  if type(a) == "table" then local s = OBJ[getmetatable(a)] if s and s.sub then return s.sub(a, b) end end
  num(a, "-") num(b, "-")
  if exact(a) and exact(b) then local na, pa, qa = parts(a) local nb, pb, qb = parts(b) return addp(na, pa, qa, not nb, pb, qb) or numover("-", a, b) end
  return asdouble(a, "-") - asdouble(b, "-") end
function D.mul(a, b)
  if mtype(a) == "integer" and mtype(b) == "integer" then local r = a * b
    -- r // a is exact when nothing wrapped; -1 * -2^63 wraps to itself, and so does that test
    if a == 0 or (r // a == b and (a ~= -1 or b ~= MININT)) then return r end return numover("*", a, b) end
  num(a, "*") num(b, "*")
  if exact(a) and exact(b) then return mulx(a, b) or numover("*", a, b) end
  return asdouble(a, "*") * asdouble(b, "*") end
-- '/' is exact: 7 / 2 is 7/2, 6 / 3 is 2 (floorDiv for Kotlin's integer division)
function D.div(a, b)
  if type(a) == "table" then local s = OBJ[getmetatable(a)] if s and s.div then return s.div(a, b) end end
  if type(a) == "string" and type(b) == "string" then fail("'/' on two strings; paths join as File(\"" .. a .. "\") / \"" .. b .. "\"") end
  num(a, "/") num(b, "/")
  if exact(a) and exact(b) then
    if b == 0 then fail("division by zero") end
    if mtype(a) == "integer" and mtype(b) == "integer" then
      if a % b == 0 then if b == -1 and a == MININT then return numover("/", a, b) end return a // b end
      -- -2^63 has no magnitude: halved with the other while both are even; an odd partner leaves 2^63 in the result
      while a == MININT or b == MININT do if (a | b) & 1 == 1 then return numover("/", a, b, true) end a, b = a // 2, b // 2 end
      return ratio((a < 0) ~= (b < 0), a < 0 and -a or a, b < 0 and -b or b) end
    return mulx(a, b, true) or numover("/", a, b) end
  return asdouble(a, "/") / asdouble(b, "/") end
-- '%' is Kotlin's rem, on integers (and Doubles); x.mod(y) and x.floorDiv(y) are floored and take rationals too
-- a fraction is an error also beside a Double: the rule for '%' comes before the Double's (1.5 % 1.0 as 1.5 % 1)
function D.mod(a, b)
  -- two Ints, b not 0: the integer case first, as D.modk
  if mtype(a) == "integer" and mtype(b) == "integer" and b ~= 0 then return math.fmod(a, b) end
  num(a, "%") num(b, "%")
  if exact(a) and exact(b) or israt(a) or israt(b) then
    if not (isint(a) and isint(b)) then fail("'%' takes integers (it is Kotlin's rem), not " .. numstr(israt(a) and a or b) .. "; '/' is exact in dialectsh script: if that came from a division, write a.floorDiv(b) there; for the floored remainder of a fraction, a.mod(b)") end
    if b == 0 then fail("division by zero") end return math.fmod(a, b) end
  return math.fmod(asdouble(a, "%"), asdouble(b, "%")) end
local function floorof(x) if mtype(x) == "float" then return math.floor(x) end if mtype(x) == "integer" then return x end
  local neg, p, q = parts(x) if neg then return -((p - 1) // q + 1) end return p // q end
function D.floordiv(a, b) num(a, "floorDiv") num(b, "floorDiv")
  if isint(a) and isint(b) then if b == 0 then fail("division by zero") end if b == -1 and a == MININT then numover("floorDiv", a, b) end return a // b end
  if not (exact(a) and exact(b)) then local r = math.floor(asdouble(a) / asdouble(b))   -- beside a Double: still an Int, in range
    if mtype(r) ~= "integer" then numover("floorDiv", 0) end return r end
  if b == 0 then fail("division by zero") end
  local r = a ~= MININT and b ~= MININT and mulx(a, b, true) if r then return floorof(r) end
  -- a / b does not fit, its floor may: (pa qb) // (qa pb) in wide numbers (-2^63 as its magnitude: big() reads the
  -- word unsigned)
  local na, pa, qa = uparts(a) local nb, pb, qb = uparts(b)
  local Q, Rm = bdivw(bmul(big(pa), big(qb)), bmul(big(qa), big(pb)))
  local v = bint(Q)
  if na ~= nb then if not v then if bcmp(Q, big(MININT)) == 0 and #btrim(Rm) == 1 and Rm[1] == 0 then return MININT end numover("floorDiv", 0) end
    -- -(2^63 - 1) - 1 is -2^63 (the wrap of the last step is that value)
    if not (#Rm == 1 and Rm[1] == 0) then v = v + 1 end return -v end
  if not v then numover("floorDiv", 0) end return v end
-- a div b: integer division toward zero, as Kotlin's Int / Int, Groovy's intdiv and sh's $(( ))
function D.idiv(a, b) num(a, "div") num(b, "div")
  if not (isint(a) and isint(b)) then fail("div takes integers, not " .. numstr(isint(a) and b or a) .. "; for the exact quotient write a / b, rounded down a.floorDiv(b), or round first: x.roundToInt()") end
  if b == 0 then fail("division by zero") end
  if b == -1 and a == MININT then numover("div", a, b) end
  local r = a // b if r < 0 and r * b ~= a then r = r + 1 end return r end
function D.fmod(a, b) num(a, "mod") num(b, "mod")
  if isint(a) and isint(b) then if b == 0 then fail("division by zero") end return a % b end
  if not (exact(a) and exact(b)) then return asdouble(a, "mod") % asdouble(b, "mod") end
  if b == 0 then fail("division by zero") end
  if a == 0 then return 0 end
  local na, pa, qa = uparts(a) local nb, pb, qb = uparts(b)
  -- over the denominator ua*qb: x = pa*ub, y = pb*ua; Kotlin's mod has the sign of b. The remainder is prime to ua
  -- (it is -pa*ub mod ua), so gcd(R, ua*qb) = gcd(R, qb), which fits 64 bits
  local g = gcd(qa, qb) local ua, ub = qa // g, qb // g
  local x, y, h, R
  if a ~= MININT and b ~= MININT then x, y = umul(pa, ub), umul(pb, ua) end
  if x and y then R = x % y if R ~= 0 and na ~= nb then R = y - R end
    if R == 0 then return 0 end h = gcd(R, qb) R = R // h
  else local X, Y = bmul(big(pa), big(ub)), bmul(big(pb), big(ua))
    local _, Rm = bdivw(X, Y) if #btrim(Rm) == 1 and Rm[1] == 0 then return 0 end
    if na ~= nb then Rm = bsub(Y, Rm) end
    local _, rr = bdiv(Rm, qb) h = gcd(rr, qb) R = bint((bdiv(Rm, h))) end
  local q = umul(ua, qb // h)
  local v = R and q and R <= MAXI and ratio(nb, R, q)
  if not v then numover("mod", a, b) end return v end
-- with a positive integer literal k (the compiler's fast path): the integer case first
function D.addk(a, k) if mtype(a) == "integer" then local r = a + k if r > a then return r end end return D.add(a, k) end
function D.subk(a, k) if mtype(a) == "integer" then local r = a - k if r < a then return r end end return D.sub(a, k) end
function D.modk(a, k) if mtype(a) == "integer" then return math.fmod(a, k) end return D.mod(a, k) end
D.mtype = mtype
function D.Q(p, q, neg) return ratio(neg == true, p, q) end   -- a fraction literal, made once per chunk (the compiler's exactnum)
function D.neg(a) num(a, "-")
  if mtype(a) == "integer" then if a == MININT then numover("-", a) end return -a end
  if type(a) == "table" then return pack(not a[1], a[2], a[3]) end
  return -a end
function D.cmp(op, a, b)
  -- two Ints: Lua's comparison, as ncmp
  if mtype(a) == "integer" and mtype(b) == "integer" then
    if op == "<" then return a < b elseif op == ">" then return a > b elseif op == "<=" then return a <= b else return a >= b end end
  local ta, tb = type(a), type(b)
  if (ta == "number" or getmetatable(a) == BOX) and (tb == "number" or getmetatable(b) == BOX) then local c = ncmp(a, b) if c == nil then return false end
    if op == "<" then return c < 0 elseif op == ">" then return c > 0 elseif op == "<=" then return c <= 0 else return c >= 0 end end
  -- a registered type's own order (a DateTime: by the instant): s.cmp(a, b, op) -> -1, 0, 1
  if ta == "table" then local s = OBJ[getmetatable(a)] if s and s.cmp then local c = s.cmp(a, b, op)
    if op == "<" then return c < 0 elseif op == ">" then return c > 0 elseif op == "<=" then return c <= 0 else return c >= 0 end end end
  if not (ta == "string" and tb == "string") then fail("'" .. op .. "' compares two numbers or two strings, not " .. kind(a) .. " and " .. kind(b)) end
  if op == "<" then return a < b elseif op == ">" then return a > b elseif op == "<=" then return a <= b else return a >= b end end
local function eq(a, b)
  if rawequal(a, b) and mtype(a) == mtype(b) then return true end   -- (Lua's raw == takes 1 and 1.0 as equal)
  local ta, tb = type(a), type(b)
  if ta ~= tb then if (mtype(a) == "float" and getmetatable(b) == BOX) or (mtype(b) == "float" and getmetatable(a) == BOX) then return ncmp(a, b) == 0 end return false end
  if ta == "number" and (mtype(a) == "float" or mtype(b) == "float") then return ncmp(a, b) == 0 end
  if ta ~= "table" then return a == b end
  local ma, mb = getmetatable(a), getmetatable(b)
  if ma ~= mb then return false end
  if ma == LIST then if a.n ~= b.n then return false end for i = 1, a.n do if not eq(a[i], b[i]) then return false end end return true end
  if ma == MAP then if a.cid ~= b.cid or #a.k ~= #b.k then return false end for _, k in ipairs(a.k) do if b.i[k] == nil or not eq(a.v[k], b.v[k]) then return false end end return true end
  if ma == RANGE then return a.a == b.a and a.b == b.b and a.incl == b.incl and (a.s or 1) == (b.s or 1) end
  local s = ma ~= nil and OBJ[ma] if s and s.eq then return s.eq(a, b) end
  return a == b end
-- text against a number is false, as Kotlin's equals; but where the text reads as that number ("0" == 0: a CSV cell,
-- a command's output) a numeric reading would answer true, so dsh refuses rather than answer false quietly (Kotlin
-- refuses the comparison at compile time). Only at the top: [1] == ["1"] stays false. -> false, or raises
-- strict (==, !=, when): text that reads as a number against any number
-- is refused, equal or not, so the mistake shows on the common path; other text is unequal quietly ("auto" == 4);
-- 'in' and indexOf refuse only where the two read the same
local function mixed(a, b, how, strict)
  local s, n = a, b if type(s) ~= "string" then s, n = b, a end
  if type(s) ~= "string" or not isnum(n) then return false end
  local t = #s > 40 and s:sub(1, 37) .. "..." or s
  local v, big = M.parse(s)
  if strict and (v ~= nil or big) then fail((how or "'=='") .. " compares the text \"" .. t .. "\" with the number " .. str(n) .. ", which are never equal in dialectsh script (text is not read as a number): " .. (v ~= nil and "for the number write s.toInt() or s.toRational(), " or not s:find("/", 1, true) and "for the number write s.toDouble() (approximate), " or "") .. "for the text n.toString()") end
  if v == nil or not eq(v, n) then return false end
  fail((how or "'=='") .. " compares the text \"" .. t .. "\" with the number " .. str(n) .. ", which differ in dialectsh script (text is not read as a number); for the number write s.toInt() or s.toRational(), for the text s == \"" .. t .. "\"") end
-- the compiler's fast path, when a raw == said no
function D.eqs(a, b, how) return mixed(a, b, how, true) end
M.eqv = eq
function D.eq(a, b, how) if eq(a, b) then return true end if type(a) == "string" or type(b) == "string" then mixed(a, b, how, true) end return false end
-- a when (s) branch: equality, and a regex branch matches the whole subject (Groovy's switch, sh's case; spec/10 when)
function D.weq(a, b, how) if eq(a, b) then return true end
  if type(b) ~= "string" and kind(b) == "a regex" then
    if a == nil then return false end
    if type(a) ~= "string" then fail((how or "a when branch") .. " is a regex, which matches text, but the subject is " .. kind(a) .. "; write when (x.toString())") end
    return D.m(b, "matches", a) == true end
  if type(a) == "string" or type(b) == "string" then mixed(a, b, how, true) end return false end
function D.eqn(a, n, how) if a == n and mtype(a) == mtype(n) then return true end if type(a) == "string" then mixed(a, n, how, true) end return eq(a, n) end
D.ltype = type
function D.itarg(...) if select("#", ...) == 0 then fail("this lambda uses it, but was called with no argument (a function's f(), getOrPut, ifEmpty … pass none), so it would be null; to use an outer lambda's it, name that parameter (forEach { x -> … x … }); to pass null, call f(null); or give the lambda a parameter { x -> … }") end return (...) end
function D.has(c, x, what)                      -- what: the name for a mixed-kinds error (distinct() asks too)
  local m = getmetatable(c)
  -- an Int or a string: eq is Lua's == here (a Double element compares exactly with an Int, as ncmp; a table never equals
  -- them), so one plain pass; the text check below runs only where it can raise
  if m == LIST and (type(x) == "string" or isint(x)) then local n = c.n
    for i = 1, n do if c[i] == x then return true end end
    if type(x) == "string" then if M.parse(x) == nil then return false end
      for i = 1, n do mixed(c[i], x, what or "'in'") end return false end
    for i = 1, n do if type(c[i]) == "string" then mixed(c[i], x, what or "'in'") end end return false end
  if m == LIST then for i = 1, c.n do if eq(c[i], x) then return true end end
    if type(x) == "string" or isnum(x) then for i = 1, c.n do mixed(c[i], x, what or "'in'") end end return false end
  if m == MAP then if type(x) ~= "string" and mtype(x) ~= "integer" then x = keyof(x, "has") elseif c.fold and type(x) == "string" then x = x:lower() end if x ~= NOKEY then twin(c, x) end return c.i[x] ~= nil end
  if m == RANGE then if x == nil then return false end   -- a range holds integers: text or a fraction in it is an error, not false
    if type(x) == "string" then fail("'in' a range: a range holds integers, not a string; read the number first: x.toInt()") end
    if not isnum(x) then return false end
    local w = x if mtype(x) == "float" and x == math.floor(x) then x = math.tointeger(x) or x end
    if not isint(x) then fail("'in' a range: " .. str(w) .. " is not an integer, and a range holds integers only; compare the bounds (x >= a && x <= b), or round first: x.roundToInt()") end
    local a, z, s = rb(c)
    if (s > 0 and (x < a or x > z)) or (s < 0 and (x > a or x < z)) then return false end return select(2, rsteps(a, x, s)) == 0 end
  if type(c) == "string" then if type(x) ~= "string" then fail("'in' on a string needs a string") end return cfind(c, x) >= 0 end
  local so = getmetatable(c) ~= nil and spec(c, getmetatable(c)) if so and so.has then return so.has(c, x) end
  fail("'in' needs a list, map, range or string, not " .. kind(c)) end
-- a set of values under dsh's equality, for distinct(), distinctBy, minus, removeAll and retainAll:
-- numbers by value whatever their form (1 and 1.0, 0.5 and 1/2), lists and maps by structure. A string, Boolean, null
-- or number has one canonical key; a list, map, range or object goes into a bucket by a structural hash, and eq
-- decides inside the bucket. Text that reads as a number in the set (or a number that a text in it reads as) is refused
-- as D.has refuses it. A Decimal (spec/18 16.9: equal by value whatever the scale) would key by its exact value too
do
  local NILK, floor, tointeger = {}, math.floor, math.tointeger
  -- a finite Double with a fraction part -> the equal exact number, or nil when no exact number equals it
  local function exactof(x)
    local m, k = x < 0 and -x or x, 0
    while m ~= floor(m) do if k == 62 then return nil end m, k = m * 2, k + 1 end
    return ratio(x < 0, tointeger(m), 1 << k) end
  -- a primitive -> its table ("p": exact keys, text, Booleans, null; "d": Doubles no exact number equals) and key;
  -- nil for NaN, which equals nothing
  local function pkey(x)
    if x == nil then return "p", NILK end
    if mtype(x) ~= "float" then return "p", x end
    if x ~= x then return nil end
    if x == floor(x) then if x >= -2.0^63 and x < 2.0^63 then return "p", tointeger(x) end return "d", x end
    if x == math.huge or x == -math.huge then return "d", x end
    local e = exactof(x) if e ~= nil then return "p", e end return "d", x end
  local function isprim(x) local t = type(x) return (t ~= "table" and t ~= "userdata") or getmetatable(x) == BOX end
  local function id(S, k) local i = S.ids[k] if not i then i = S.nid + 1 S.nid = i S.ids[k] = i end return i end
  -- a hash that equal values share (a map's entries in any order)
  local function hash(S, x)
    if isprim(x) then local t, k = pkey(x) if not t then return 0 end return id(S, k) end
    local m = getmetatable(x)
    if m == LIST then local h = x.n for i = 1, x.n do h = h * 31 + hash(S, x[i]) end return h end
    if m == MAP then local h = id(S, x.cid or NILK) * 7 + #x.k
      for _, k in ipairs(x.k) do h = h + ((id(S, k) * 1000003) ~ hash(S, x.v[k])) end return h end
    if m == RANGE then local a, z, s = rb(x) return id(S, a) * 961 + id(S, z) * 31 + id(S, s) end
    return id(S, m or x) end
  -- the number a text reads as -> the first such text in the set (built when a number is first asked about)
  local function texts(S)
    if not S.txt then S.txt = {} for _, s in ipairs(S.strs) do local v = M.parse(s) if v ~= nil and S.txt[v] == nil then S.txt[v] = s end end end
    return S.txt end
  function M.newset() return {p = {}, d = {}, c = {}, ids = {}, nid = 0, nums = {}, strs = {}} end
  function M.setadd(S, x)
    if not isprim(x) then local h = hash(S, x) local b = S.c[h] if not b then b = {} S.c[h] = b end b[#b + 1] = x return end
    local t, k = pkey(x) if not t or S[t][k] then return end
    S[t][k] = true
    if type(x) == "string" then
      if S.txt then local v = M.parse(x) if v ~= nil and S.txt[v] == nil then S.txt[v] = x end else S.strs[#S.strs + 1] = x end
    elseif t == "p" and isnum(x) then S.nums[k] = x end end
  -- is x in the set? what: the name for a mixed-kinds error, as D.has
  function M.sethas(S, x, what)
    if not isprim(x) then local b = S.c[hash(S, x)] if b then for i = 1, #b do if eq(b[i], x) then return true end end end return false end
    local t, k = pkey(x) if not t then return false end
    if S[t][k] then return true end
    if type(x) == "string" then
      if next(S.nums) ~= nil then local v = M.parse(x) local n = v ~= nil and S.nums[v] if n then mixed(x, n, what or "'in'") end end
    elseif t == "p" and isnum(x) and (S.txt or #S.strs > 0) then local s = texts(S)[k] if s then mixed(s, x, what or "'in'") end end
    return false end
end
function D.range(a, b, incl, s)
  if not isint(a) or not isint(b) then fail("a range needs two integers, not " .. kind(a) .. " and " .. kind(b) .. fracway(isint(a) and b or a)) end
  return setmetatable({a = a, b = b, incl = incl, s = s}, RANGE) end
-- r step k (k > 0), a downTo b
function D.step(r, k)
  if getmetatable(r) ~= RANGE then fail("step follows a range (a..b step k), not " .. kind(r)) end
  if not isint(k) or k <= 0 then fail("step needs a positive integer, not " .. str(k) .. fracway(k)) end
  -- a progression stepped again keeps its own last element, as Kotlin's (0..1 step 2 step 1 is [0])
  local b, incl = r.b, r.incl
  -- (its last by rsteps: hi - a can pass 63 bits; an empty one stays as it is)
  if r.s and r.s ~= 1 and r.s ~= -1 then local a, z, s = rb(r) local n = rsteps(a, z, s) if n then b, incl = a + n * s, true end end
  return setmetatable({a = r.a, b = b, incl = incl, s = (r.s or 1) < 0 and -k or k}, RANGE) end
function D.ri(x) if not isint(x) then fail("a range needs two integers, not " .. kind(x) .. fracway(x)) end return x end   -- an end of a loop's inline range
-- the end of a loop's inline a until b: b - 1, or below every Int for b = -2^63 (Lua's for takes a Double limit as it is)
function D.ru(x) D.ri(x) if x == MININT then return -math.huge end return x - 1 end
-- a value in glob("$d/*"): its own characters, literally; null stays null for the template's check
function D.globq(x) if x == nil then return nil end return (D.cat(x):gsub("[%*%?%[%]\\]", "\\%0")) end
function D.elv(a, f) if a == nil then return f() end return a end
function D.nn(a) if a == nil then fail("null where a value is needed (!!)") end return a end
-- a number in text (a template, println): a fraction with no decimal form would show as p/q, which no reader takes for
-- the quotient a script meant; x.toString() shows it on purpose
function M.shown(x)
  if israt(x) and not M.finite(x) then fail(numstr(x) .. " is a fraction with no decimal form, so it is not put into text quietly ('/' is exact): for integer division write a div b, for a decimal x.decimal(2) or \"%.2f\".format(x), for the fraction itself x.toString()") end
  return str(x) end

-- a template: NAMES holds the source of each hole (empty for literal text), split by \1; a null hole is an error that
-- names it, as '+' refuses null; println(null) and x.toString() still show null
function D.tcat(names, ...) local n = select("#", ...) local o = {...}
  for i = 1, n do local x = o[i]
    -- text as it is, an Int as its digits (numstr's first case); the rest through shown
    if type(x) == "string" then
    elseif mtype(x) == "integer" then o[i] = tostring(x)
    elseif x == nil then local k = 0 local nm
      for s in (names .. "\1"):gmatch("([^\1]*)\1") do k = k + 1 if k == i then nm = s break end end
      nm = (nm and nm ~= "") and nm or "a value"
      fail("${" .. nm .. "} is null, and a template does not turn null into the text null; if nothing is meant write ${" .. nm .. " ?: \"\"}, to show the word ${" .. nm .. ".toString()}")
    else o[i] = M.shown(x) end end
  if memory then local k = 0 for i = 1, n do k = k + #o[i] end if k > 1048576 then memory(k) end end return concat(o) end
-- ${m.key} in a template: a key the map does not have is the cause to name, with the keys it has
function D.tget(o, k, nm)
  local v = D.get(o, k)
  if v == nil and getmetatable(o) == MAP and not o.cls and o.i[k] == nil then
    local ks = {} for i = 1, math.min(#o.k, 8) do ks[i] = str(o.k[i]) end
    fail("${" .. nm .. "} is null: the map has no key '" .. k .. "' (" .. (#o.k == 0 and "it is empty" or "it has " .. concat(ks, ", ") .. (#o.k > 8 and ", …" or "")) .. "); if nothing is meant write ${" .. nm .. " ?: \"\"}, to show the word ${" .. nm .. ".toString()}") end
  return v end
-- "$x.w": whether a built-in object x has the member w: "" a property, "()" a method (named as a call), nil none.
-- A registered type answers by its spec: its own member(o, w) where get and m do not tell (env, the lazy prelude
-- objects, a level-3 handle), else get and m
function M.member(v, w)
  local mt = getmetatable(v)
  if mt == nil or mt == BOX then return nil end
  if mt == RANGE then if w == "first" or w == "size" or w == "last" then return "" end
    if LM[w] or w == "contains" or w == "asSequence" then return "()" end return nil end
  if mt == THROWN then if w == "message" then return "" end return M.member(v.value, w) end
  local s = spec(v, mt)
  if not s then return nil end
  if s.member then return s.member(v, w) end
  if s.get and s.get[w] then return "" end
  if s.m and s.m[w] then return "()" end
  return nil end
-- "$m.key" in a template: $m, then the text ".key" (Kotlin's rule). When m is a map (a data class value and an Error
-- too) or a list, or a built-in object that has a member key ("$f.name", "$r.status", "$env.HOME", "$math.PI"),
-- ${m.key} was meant: an error that names both forms.
-- Text, numbers and an object without that member keep the rule ("$name.txt", "$f.tmp")
function D.tdot(v, w, nm)
  local mt = getmetatable(v)
  if mt == nil or mt == BOX then return v end
  local call = (mt == MAP or mt == LIST) and "" or M.member(v, w)
  -- a method is named as a call: ${f.size()}
  if call then fail("\"$" .. nm .. "." .. w .. "\" shows all of " .. nm .. " (" .. kind(v) .. "), then the text \"." .. w .. "\"; for the member write ${" .. nm .. "." .. w .. call .. "}, for the text after the value ${" .. nm .. "}." .. w) end
  return v end
function D.cat(...) local n = select("#", ...) local o = {} for i = 1, n do o[i] = M.shown((select(i, ...))) end if memory then local k = 0 for i = 1, n do k = k + #o[i] end if k > 1048576 then memory(k) end end return concat(o) end
-- val (a, b) = x: a list's first elements, an entry's key and value, a data class value's fields in their order (Kotlin's componentN)
do local function parts(n, x, what)
  if islist(x) then if x.n < n then fail("cannot take " .. n .. " values from a list of " .. x.n) end return table.unpack(x, 1, n) end
  if getmetatable(x) == MAP and (x.entry or x.cls) then local k = x.k
    if #k < n then fail("cannot take " .. n .. " values from " .. kind(x) .. ", which has " .. #k .. (x.entry and "" or " fields")) end
    local o = {} for i = 1, n do o[i] = x.v[k[i]] end return table.unpack(o, 1, n) end
  fail(what .. " needs a list, an entry or a data class value, not " .. kind(x) .. (getmetatable(x) == MAP and "; a map's keys and values: for ((k, v) in m), or e.key and e.value of an entry" or "")) end
function D.unpack(n, x) return parts(n, x, "destructuring") end
M.parts = parts end
-- x is T (spec/10 "is"): a built-in kind or a data class's declaration; nullable: T? takes null too
-- e.line on a caught "boom": a thrown value is caught as it is
function M.thrownway(n) if n == "kind" or n == "line" or n == "file" or n == "message" then return "; if this is a caught value: what a script throws (throw \"x\") is caught as it is, and only an error dialectsh raises is a record with message, file, line and kind (e.message works on a thrown string too)" end return "" end
local ISK = {String = function(x) return type(x) == "string" end, Int = isint, Rational = isexact,
  Double = function(x) if israt(x) then fail(numstr(x) .. " is an exact number (a Rational: decimal literals and '/' are exact), not a Double, so 'is Double' would be false; test 'is Rational', or 'is Number' for any number (a Double comes from toDouble() and math functions)") end return mtype(x) == "float" end, Number = isnum,
  Boolean = function(x) return type(x) == "boolean" end, List = function(x) return getmetatable(x) == LIST end,
  Map = function(x) return getmetatable(x) == MAP and not x.cid end, Range = function(x) return getmetatable(x) == RANGE end,
  Function = function(x) return type(x) == "function" end, Error = function(x) return getmetatable(x) == MAP and x.cid == "error" end,
  CommandFailure = function(x) local m = getmetatable(x) local s = m ~= nil and spec(x, m) return s and s.name == "command failure" or false end,
  Bytes = function(x) local e = M.EXT.dbytes return e ~= nil and getmetatable(x) == e.BYTES end,
  Sequence = function(x) local e = M.EXT.dseq return e ~= nil and getmetatable(x) == e.SEQ end,
  File = function(x) local e = M.EXT.dfile return e ~= nil and getmetatable(x) == e.FILE end,
  ParseFailure = function(x) return getmetatable(x) == MAP and x.cid == "error" and x.v.kind == "parse" end,
  IOFailure = function(x) return getmetatable(x) == MAP and x.cid == "error" and x.v.kind == "io" end,
  HttpFailure = function(x) return getmetatable(x) == MAP and x.cid == "error" and x.v.kind == "http" end,
  -- every "it took too long": withTimeout's, a request's own timeout (HttpFailure why "timeout") and a command's
  -- .timeout(s) (a command failure, why "timeout"); each keeps its kind (spec/16 §8.3)
  Timeout = function(x) local m = getmetatable(x)
    if m == MAP and x.cid == "error" then return x.v.kind == "timeout" or x.v.kind == "http" and x.v.why == "timeout" end
    local s = m ~= nil and spec(x, m) if s and s.name == "command failure" then local ok, w = pcall(D.get, x, "why") return ok and w == "timeout" end
    return false end,
  Cancelled = function(x) return getmetatable(x) == MAP and x.cid == "error" and x.v.kind == "cancelled" end,
  Any = function(x) return x ~= nil end}
ISK.XmlNode = function(x) local e = M.EXT.ddoc return e ~= nil and getmetatable(x) == e.XN end
ISK.DateTime = function(x) local e = M.EXT.ddoc return e ~= nil and getmetatable(x) == e.DTM end
-- tables (spec/16 §15): lib/pure/dtable.lua
for _, k in ipairs({"Table", "TableStream", "Row"}) do ISK[k] = function(x) local e = M.EXT.dtable return e ~= nil and e.is(x, k) end end
ISK.Deferred = function(x) local e = M.EXT.dasync return e ~= nil and getmetatable(x) == e.DEF end
ISK.Response = function(x) local e = M.EXT.dnet return e ~= nil and getmetatable(x) == e.RESP end
ISK.Query = function(x) local e = M.EXT.dsel return e ~= nil and getmetatable(x) == e.QV end
local CTOR = setmetatable({}, {__mode = "k"})    -- a prompt line's data class constructor -> its declaration
function D.ctor(cid, f) CTOR[f] = cid return f end
function D.cidof(f) return CTOR[f] or false end
function D.is(x, k, rec, nullable)
  if x == nil then return nullable == true end
  if rec then return getmetatable(x) == MAP and x.cid == k end
  return ISK[k](x) end
-- a declared type: __d.ty(v, spec, what) gives v, or fails naming the declaration.
-- spec is the compiler's text: a kind, =cid|Name for a data class, <…> for a list's or map's elements, ? for null
do local cache = {}
  local function parse(s) local i = 1
    local function one() local start = i local n = s:match("^[%w_:=|]+", i) i = i + #n local t = {k = n}
      if s:sub(i, i) == "<" then i = i + 1 t.a = {} repeat t.a[#t.a + 1] = one() local c = s:sub(i, i) i = i + 1 until c == ">" end
      if s:sub(i, i) == "?" then t.null = true i = i + 1 end
      if t.a then
        if n == "Function" then t.wrap = s:sub(start, i - 1)
        else local elem = t.a[n == "Map" and 2 or 1] t.wrap = elem and elem.wrap end end
      return t end
    return one() end
  local function ok(v, t)
    -- Unit is no value: a function that returns nothing, or return without a value
    if t.k == "Unit" then return v == nil end
    if v == nil then return t.null == true end
    local k = t.k
    if k:sub(1, 1) == "=" then return getmetatable(v) == MAP and v.cid == k:match("^=([^|]*)") end
    if k == "Double" then return mtype(v) == "float" end
    if not ISK[k](v) then return false end
    if t.a and k == "Function" then return true end
    if t.a and k == "List" then for i = 1, v.n do if not ok(v[i], t.a[1]) then return false, "element " .. (i - 1), v[i] end end end
    if t.a and k == "Map" then for _, key in ipairs(v.k) do
      if not ok(key, t.a[1]) then return false, "the key " .. str(key), key end
      if t.a[2] and not ok(v.v[key], t.a[2]) then return false, "the value of key " .. str(key), v.v[key] end end end
    return true end
  local function tname(t)
    if t.k == "Function" and t.a then local a = {} for i = 1, #t.a - 1 do a[i] = tname(t.a[i]) end
      return (t.null and "((" or "(") .. concat(a, ", ") .. ") -> " .. tname(t.a[#t.a]) .. (t.null and ")?" or "") end
    local n = t.k:gsub("^=[^|]*|", "")
    if t.a then local a = {} for i, x in ipairs(t.a) do a[i] = tname(x) end n = n .. "<" .. concat(a, ", ") .. ">" end
    return n .. (t.null and "?" or "") end
  -- a value of a function type (A) -> R: its arguments and its value are checked at each call; a Unit result is no
  -- value (the lambda's last expression is dropped, as in Kotlin)
  -- an argument or the result of a function type is wrapped in turn: ((Int) -> Int) -> Int checks the callback too
  -- Validate the whole value before replacing callbacks in a shared collection. Rebinding it to the same
  -- type reuses the whole chain even if another signature was added since the last binding.
  local checked = setmetatable({}, {__mode = "k"})
  local function wrap(f, t, what, element)
    if f == nil then return f end
    if t.k == "List" then
      for i = 1, f.n do f[i] = wrap(f[i], t.a[1], "element " .. (i - 1) .. " of " .. what, true) end
      return f end
    if t.k == "Map" then
      for _, k in ipairs(f.k) do f.v[k] = wrap(f.v[k], t.a[2], "the value of key " .. str(k) .. " of " .. what, true) end
      return f end
    if element then
      local check = checked[f]
      while check do
        if check.signature == t.wrap then return f end
        check = check.previous
      end
    end
    local np, rt = #t.a - 1, t.a[#t.a]
    -- a lambda with more parameters than the type: a call would leave the last ones null, a map's method would give
    -- it the entry and a null
    local need = type(f) == "function" and M.needs(f)
    if need and need > np then fail(what .. " is declared " .. tname(t) .. ", but its value is a function of " .. (need == 1 and "one parameter" or need .. " parameters") .. ", and the type gives "
      .. (np == 0 and "none" or np == 1 and "one" or np) .. "; declare the type with " .. (need == 1 and "one" or need) .. ", or give the function "
      .. (np == 0 and "none: { … }" or np == 1 and "one: { x -> … }" or np)) end
    local wrapa for i = 1, np do if t.a[i].wrap then wrapa = true end end
    local function call(...)
      local args = wrapa and table.pack(...)
      for i = 1, np do local a = select(i, ...) local good, part, x = ok(a, t.a[i])
        if not good then fail(what .. " is declared " .. tname(t) .. ", and its argument " .. i .. " is " .. (part and kind(a) .. " whose " .. part .. " is " .. kind(x) or kind(a)) .. ", not " .. tname(t.a[i])) end end
      if wrapa then for i = 1, np do if t.a[i].wrap then args[i] = wrap(args[i], t.a[i], "argument " .. i .. " of " .. what) end end end
      local r if wrapa then r = f(table.unpack(args, 1, args.n)) else r = f(...) end
      if rt.k == "Unit" then return nil end
      local good, part, x = ok(r, rt)
      if not good then fail(what .. " is declared " .. tname(t) .. ", but it gave " .. (part and kind(r) .. " whose " .. part .. " is " .. kind(x) or kind(r)) .. ", not " .. tname(rt)) end
      if rt.wrap then return wrap(r, rt, "the result of " .. what) end
      return r end
    if element then checked[call] = {signature = t.wrap, previous = checked[f]} end
    return M.fnlike(call, f, np) end
  function D.ty(v, s, what)
    local t = cache[s] if not t then t = parse(s) cache[s] = t end
    local good, part, x = ok(v, t)
    if good then if t.wrap then return wrap(v, t, what) end return v end
    local shown = s:gsub("=[^|]*|", "")
    fail(what .. " is declared " .. shown .. ", but " .. (part and part .. " of its value is " .. kind(x) or "its value is " .. kind(v) .. (isnum(v) and " (" .. numstr(v) .. ")" or "")) ..
      ((not part and israt(v) and t.k == "Double") and "; a decimal is exact in dialectsh script (a Rational): declare it Number or Rational, or convert: x.toDouble()" or
       (not part and israt(v) and t.k == "Int") and "; '/' is exact: for integer division write a div b, or round: x.roundToInt()" or
       (not part and v == nil) and "; declare it " .. shown .. "? if null is meant" or "")) end end
function D.throw(x)
  -- a caught error again: the same record (its kind, its fields, its own place, not this line's)
  if getmetatable(x) == MAP and x.cid == "error" then error(setmetatable({value = x}, THROWN), 0) end
  do local m = getmetatable(x) local s = m ~= nil and spec(x, m) if s and s.name == "command failure" then error(x, 0) end end
  local s, l = where()
  error(setmetatable({value = x, where = s and s .. ":" .. l}, THROWN), 0) end
-- abs, min, max, pow: integers stay integers, and overflow is an error as in '+'
function D.abs(x) num(x, "abs") if mtype(x) == "integer" and x == MININT then numover("abs", x) end if ncmp(x, 0) == -1 then return D.neg(x) end
  -- (-0.0: its sign goes too, as Kotlin's abs)
  if x == 0 and mtype(x) == "float" then return 0.0 end return x end
-- min and max with NaN are NaN, as Kotlin's (a failed calculation is not hidden)
function D.min(a, b, ...) num(a, "min") num(b, "min") if select("#", ...) > 0 then fail("min takes two numbers; for a list write xs.min()") end
  if a ~= a then return a elseif b ~= b then return b end if D.cmp("<", b, a) then return b end return a end
function D.max(a, b, ...) num(a, "max") num(b, "max") if select("#", ...) > 0 then fail("max takes two numbers; for a list write xs.max()") end
  if a ~= a then return a elseif b ~= b then return b end if D.cmp(">", b, a) then return b end return a end
-- ln: the natural logarithm, a Double; exp is pow(e, x), log10 ln(x) / ln(10)
function D.ln(x) num(x, "ln") local d = todouble(x)
  if not (d > 0) then fail("ln(" .. numstr(x) .. ") has no value: ln takes a number above 0") end return math.log(d) end
function D.pow(a, b) num(a, "pow") num(b, "pow")
  -- a negative Double to an Int power: the sign from the Int's parity, which its Double (past 2^53) may have lost
  if mtype(a) == "float" then if mtype(b) == "integer" and (a < 0 or 1 / a < 0) then local r = (-a) ^ todouble(b) if b & 1 == 1 then return -r end return r end
    return a ^ todouble(b) end
  if mtype(b) == "float" then return asdouble(a, "pow") ^ b end
  if not isint(b) then fail("pow of an exact number needs an integer exponent, not " .. numstr(b) .. "; for a root write pow(x.toDouble(), " .. numstr(b) .. ")") end
  if b < 0 and a == 0 then fail("division by zero") end
  local r, x, e = 1, b < 0 and D.div(1, a) or a, b < 0 and -b or b   -- by squaring, at most 64 steps; a negative power of
  -- the reciprocal, so pow(2, -62) is 1/2^62 although 2^62 is past the integers; e is read unsigned (-(-2^63) is 2^63)
  local ok, er = pcall(function() while e ~= 0 do if e & 1 == 1 then r = D.mul(r, x) end e = e >> 1 if e ~= 0 then x = D.mul(x, x) end end end)
  if not ok then if control(er) then error(er, 0) end fail("pow(" .. numstr(a) .. ", " .. numstr(b) .. ") is too large to keep exactly; for an approximate value: pow(" .. (isint(a) and numstr(a) or "x") .. ".toDouble(), " .. numstr(b) .. ")") end
  return r end
function D.assert(c, msg) if c ~= true then if type(msg) == "function" then msg = msg() end fail("assertion failed" .. (msg ~= nil and ": " .. str(msg) or (c == false and "" or " (" .. kind(c) .. ", not true)"))) end end
THROWN.__tostring = function(e) return (e.where and e.where .. ": " or "") .. str(e.value) end

-- members -----------------------------------------------------------------------
-- an index: an integer, or a whole Double (as [i] takes one: a JSON number); the same rule for every index
function NT.wholeidx(i) if mtype(i) == "float" and i == math.floor(i) and math.tointeger(i) then return math.tointeger(i) end return i end
local function idx0(i, n, what)
  i = NT.wholeidx(i)
  if not isint(i) then fail("an index is an integer, not " .. kind(i) .. (isnum(i) and " (" .. numstr(i) .. ")" or "") .. fracway(i)) end
  if i < 0 or i >= n then fail("index " .. i .. " is out of range (" .. (what or "size") .. " " .. n .. ")" .. (i < 0 and "; use xs.last() for the last element or xs[xs." .. (what or "size") .. " - n] to count from the end" or "")) end
  return i + 1 end
function D.idx(o, i)
  local m = getmetatable(o)
  if m == LIST then return o[idx0(i, o.n)] end
  if m == MAP then if o.cls then return mapget(o, i) end return uget(o, i) end   -- a record: its fields only, as with '.'
  if type(o) == "string" then local p = idx0(i, clen(o), "length") return csub(o, p - 1, p) end
  if o == nil then fail("null cannot be indexed; use ?.") end
  local s = m ~= nil and spec(o, m) if s and s.idx then return s.idx(o, i) end
  -- env["X"], with a string index
  if s and s.any and type(i) == "string" then return D.get(o, i) end
  fail(kind(o) .. " cannot be indexed") end
-- a list or map read from a Row (spec/16 §15.2) is read-only at every depth (o.ro): a change
-- would be lost, so the writers below and the methods that change one (M.ROLM, M.ROMM) refuse it
M.ROMSG = "a Row's values are read-only: this change would be lost (the Row keeps its own data); r.toMap() gives a copy you can change, r.copy(name = …) a new Row, t.update(\"name\") { … } a new Table"
M.ROLM = {add = true, addAll = true, remove = true, removeAll = true, removeIf = true, retainAll = true, removeAt = true, removeLast = true, removeFirst = true,
  clear = true, set = true, sort = true, sortBy = true, sortDescending = true, sortByDescending = true, sortWith = true, reverse = true, shuffle = true, fill = true}
M.ROMM = {put = true, remove = true, getOrPut = true, putAll = true, clear = true, putIfAbsent = true}
function D.seti(o, i, v)
  local m = getmetatable(o)
  if (m == LIST or m == MAP) and o.ro then fail(M.ROMSG) end
  if m == LIST then o[idx0(i, o.n)] = v return end
  if m == MAP then if o.entry and (i == "key" or i == "value") then fail(M.ENTRYSET:format(i)) end if o.cls then mapset(o, i, v) return end put(o, i, v) return end
  local s = m ~= nil and spec(o, m) if s and s.setany and type(i) == "string" then D.setf(o, i, v) return end   -- env["X"] = …
  fail(kind(o) .. " cannot be changed by index") end
function D.get(o, n)
  if o == nil then fail("null has no '" .. n .. "'; use ?." .. n) end
  local t, m = type(o), getmetatable(o)
  if t == "string" then if n == "length" then return clen(o) elseif n == "byteLength" then return #o elseif n == "message" then return o end
    fail("a string has no property '" .. n .. "'" .. (SM[n] and "; it is a method: write ." .. n .. "()" or n == "size" and "; its length is .length" or
      (n == "key" or n == "value") and "; a map's lambda gets two names: { k, v -> … }, or use m.entries" or M.thrownway(n) ~= "" and M.thrownway(n) or othername(n, "string"))) end
  if m == LIST then if n == "size" then return o.n elseif n == "lastIndex" then return o.n - 1 elseif n == "indices" then return D.range(0, o.n, false) end
    fail("a list has no property '" .. n .. "'" .. (LM[n] and "; it is a method: write ." .. n .. "()" or n == "length" and "; its length is .size" or "")) end
  if m == MAP then return mapget(o, n) end
  if m == RANGE then if n == "first" then return o.a elseif n == "size" then return rsize(o)
    elseif n == "last" then local a, z, s = rb(o) local q = rsteps(a, z, s) if not q then fail("the range " .. str(o) .. " is empty: it has no last") end return a + q * s end fail("a range has no property '" .. n .. "'") end
  if m == THROWN then if n == "message" then return str(o.value) end return D.get(o.value, n) end
  local s = spec(o, m)
  if s then local g = s.get and s.get[n] if g then return g(o) end if s.any then return s.any(o, n) end fail(kind(o) .. " has no property '" .. n .. "'") end
  fail(kind(o) .. " has no property '" .. n .. "'" .. M.thrownway(n)) end
function D.sget(o, n) if o == nil then return nil end return D.get(o, n) end
M.ENTRYSET = "an entry is a copy: setting its %s would not change the map (Kotlin's MutableEntry writes through); write m[e.key] = …"
function D.setf(o, n, v)
  local m = getmetatable(o)
  if m == MAP then if o.ro then fail(M.ROMSG) end if o.entry and (n == "key" or n == "value") then fail(M.ENTRYSET:format(n)) end mapset(o, n, v) return end
  local s = spec(o, m)
  if s then local f = s.set and s.set[n] or s.setany if f then f(o, n, v) return end end   -- one access path in both modes
  fail(kind(o) .. " has no property '" .. n .. "' to set") end
local ops = {add = D.add, sub = D.sub, mul = D.mul, div = D.div, mod = D.mod}
function D.upd(o, i, op, v) D.seti(o, i, ops[op](D.idx(o, i), v)) end
function D.updf(o, n, op, v) D.setf(o, n, ops[op](D.get(o, n), v)) end
function D.call(f, ...) if type(f) ~= "function" then fail(kind(f) .. " is not a function") end return f(...) end

local function fn(f, what) if type(f) ~= "function" then fail(what .. " needs a function { … }") end return f end
function LM.isEmpty(l) return l.n == 0 end
-- xs.asSequence() (spec/16 L3): lazy, single pass; lib/pure/dseq.lua
function LM.asSequence(l) return M.ext("dseq").oflist(l) end
function LM.isNotEmpty(l) return l.n > 0 end
-- first/last/firstOrNull take a predicate as in Kotlin (first { it > 1 })
function LM.first(l, f) if f ~= nil then f = NT.watch(l, fn(f, "first"), "first") for i = 1, l.n do if D.b(f(l[i])) then return l[i] end end fail("first { }: no element matches") end
  if l.n == 0 then fail("first() of an empty list") end return l[1] end
function LM.last(l, f) if f ~= nil then f = NT.watch(l, fn(f, "last"), "last") for i = l.n, 1, -1 do if D.b(f(l[i])) then return l[i] end end fail("last { }: no element matches") end
  if l.n == 0 then fail("last() of an empty list") end return l[l.n] end
-- A result with duplicate columns has a size but no row slots. Guard each read here, including reads
-- by list operations and nested serializers. Ordinary lists can still have null elements.
function M.dupcol(name, what)
  return "sql: " .. what .. ": the query gives more than one column named \"" .. name .. "\", and a row holds one value per name; name them apart with AS (select a.id as a_id, b.id as b_id …)" end
function M.nodup(l, what) if l.dup ~= nil then fail(M.dupcol(l.dup, what)) end end
function LIST.__index(l, i)
  if type(i) == "number" and rawget(l, "dup") and i >= 1 and i <= l.n then fail(M.dupcol(l.dup, "reading a row")) end
  return nil end
function LM.firstOrNull(l, f) if l.rows then M.nodup(l, "firstOrNull()") end if f ~= nil then f = NT.watch(l, fn(f, "firstOrNull"), "firstOrNull") for i = 1, l.n do if D.b(f(l[i])) then return l[i] end end return nil end return l[1] end
function LM.get(l, i) return l[idx0(i, l.n)] end
-- the rows of a sql { } expression (l.rows): one() the only row, scalar() the only value of the only row (spec/16 §6.7)
do local function onerow(l, what)
  if not l.rows then fail(what .. "() is a method of a sql { } result; for a list: first(), after assert(xs.size == 1)") end
  if l.n ~= 1 then fail("sql: " .. what .. "() needs exactly one row, and the query gave " .. (l.n == 0 and "none" or l.n) .. (l.n == 0 and "; for a row or null: firstOrNull()" or "")) end
  if what == "scalar" and l.dup then return l.columns end
  return l[1] end
function LM.one(l) M.nodup(l, "one()") return onerow(l, "one") end
function LM.scalar(l) local r = onerow(l, "scalar")
  if getmetatable(r) ~= MAP then fail("sql: scalar() needs a row, and the list holds " .. kind(r) .. " (it was changed after the query)") end
  -- n: the query's columns, more than the row's names when some share one; a row changed after the query (a key
  -- added or removed) is told so, and a key that is not text is shown as its text
  local n, c = mtype(l.rows) == "integer" and l.rows or #r.k, #r.k
  if n ~= 1 or c ~= 1 then local ks = {} for i, k in ipairs(r.k) do ks[i] = str(k) end
    local has
    if n > c and n > 1 then has = n .. ", some with the same name (" .. concat(ks, ", ") .. ")"
    else has = (c == 0 and "none" or c .. " (" .. concat(ks, ", ") .. ")") .. (n ~= c and " (it was changed after the query)" or "") end
    fail("sql: scalar() needs exactly one column, and the row has " .. has .. "; select one value, or use one()") end
  return r.v[r.k[1]] end end
-- add(x), or add(i, x) as in Kotlin: x goes in at index i (0 .. size)
local function at0(l, i, what) i = NT.wholeidx(i) if not isint(i) or i < 0 or i > l.n then fail(what .. ": index " .. str(i) .. " is out of range (0 to " .. l.n .. ")") end return i + 1 end
function LM.add(l, ...)
  if select("#", ...) >= 2 then local i, x = ... local p = at0(l, i, "add") for j = l.n, p, -1 do l[j + 1] = l[j] end l[p] = x l.n = l.n + 1 return nil end
  local x = ... l.n = l.n + 1 l[l.n] = x return true end
function LM.addAll(l, ...)
  local two, i, x = select("#", ...) >= 2, nil, nil if two then i, x = ... else x = ... end
  x = tolist(x) if x == l then x = LM.toList(l) end
  if not two then for k = 1, x.n do l[l.n + k] = x[k] end l.n = l.n + x.n return x.n > 0 end
  local p = at0(l, i, "addAll") for j = l.n, p, -1 do l[j + x.n] = l[j] end for k = 1, x.n do l[p + k - 1] = x[k] end l.n = l.n + x.n return x.n > 0 end
-- remove(x): the first x, true when there was one; removeAll / retainAll / removeIf: by a predicate or the elements of a list
function LM.remove(l, x) local i = LM.indexOf(l, x) if i < 0 then return false end LM.removeAt(l, i) return true end
-- a list or map that a lambda changed while a method went through it (another name for it: xs.map { xs.clear(); it }):
-- an error at once, as Kotlin's ConcurrentModificationException, never a skipped element, a null or a lost one. The
-- size alone misses a removal and an insertion together, so the removal count too (M.removed)
function NT.moved(o, n, removals) return o.removals ~= removals or (o.n or #o.k) ~= n end
local function grew(o, n, removals, what) if NT.moved(o, n, removals) then fail(("the %s changed size inside a loop over it, so an element would be skipped or seen twice (Kotlin throws); loop over a copy: %s"):format(what, what == "list" and "l.toList().forEach { }" or "m.keys.forEach { }")) end end
-- f as method calls it on the elements of o: checked after each call
function NT.movedfail(o, method) fail(method .. ": the lambda added or removed elements of the " .. (o.n and "list" or "map") .. " while " .. method .. " went through it; change a copy, or collect the changes and apply them after") end
function NT.watch(o, f, method) local n, removals = o.n or #o.k, o.removals
  return function(...) local r = f(...)
    if NT.moved(o, n, removals) then NT.movedfail(o, method) end
    return r end end
M.moved = NT.moved
local function keepif(l, f, keep, what)
  local test if type(f) == "function" then local g = NT.watch(l, f, what) test = function(x) return D.b(g(x)) end
  else local m = tolist(f) if not islist(m) then fail(what .. " needs a function { } or a list, not " .. kind(f)) end local S = M.newset() for i = 1, m.n do M.setadd(S, m[i]) end test = function(x) return M.sethas(S, x) end end
  -- every decision first, so a predicate that throws leaves the list as it was; d: one bit an element (kept)
  local n0 = l.n local d = {} for i = 1, n0 do local w = (i - 1) >> 6 if test(l[i]) == keep then d[w] = (d[w] or 0) | (1 << ((i - 1) & 63)) end end
  local j = 0 for i = 1, n0 do if (d[(i - 1) >> 6] or 0) & (1 << ((i - 1) & 63)) ~= 0 then j = j + 1 l[j] = l[i] end end
  for i = j + 1, l.n do l[i] = nil end if j < l.n then M.removed(l) end l.n = j return j ~= n0 end
function LM.removeAll(l, f) return keepif(l, f, false, "removeAll") end
function LM.removeIf(l, f) fn(f, "removeIf") return keepif(l, f, false, "removeIf") end
function LM.retainAll(l, f) return keepif(l, f, true, "retainAll") end
function LM.slice(l, r) local ix = tolist(r) if not islist(ix) then fail("slice needs a range or a list of indexes, not " .. kind(r)) end
  local o = newlist(ix.n) for k = 1, ix.n do o[k] = l[idx0(ix[k], l.n)] end return o end
function LM.plus(l, x) return D.add(l, x) end
function LM.minus(l, x) local o = LM.toList(l)
  if islist(x) or getmetatable(x) == RANGE then keepif(o, x, false, "minus") else LM.remove(o, x) end return o end
function LM.removeAt(l, i) local p = idx0(i, l.n) local v = l[p] for j = p, l.n - 1 do l[j] = l[j + 1] end l[l.n] = nil M.removed(l) l.n = l.n - 1 return v end
function LM.removeLast(l) return LM.removeAt(l, l.n - 1) end
function LM.clear(l) if l.n > 0 then M.removed(l) end for i = 1, l.n do l[i] = nil end l.n = 0 end
function LM.contains(l, x) return D.has(l, x, "contains()") end
function LM.indexOf(l, x) for i = 1, l.n do if eq(l[i], x) then return i - 1 end end
  if type(x) == "string" or isnum(x) then for i = 1, l.n do mixed(l[i], x, "indexOf") end end return -1 end
function LM.map(l, f) f = NT.watch(l, fn(f, "map"), "map") local o = newlist(l.n) for i = 1, l.n do o[i] = f(l[i]) end return o end
function LM.mapIndexed(l, f) f = NT.watch(l, fn(f, "mapIndexed"), "mapIndexed") local o = newlist(l.n) for i = 1, l.n do o[i] = f(i - 1, l[i]) end return o end
function LM.filter(l, f) f = NT.watch(l, fn(f, "filter"), "filter") local o = newlist() for i = 1, l.n do if D.b(f(l[i])) then o.n = o.n + 1 o[o.n] = l[i] end end return o end
function LM.forEach(l, f) fn(f, "forEach") local n, removals = l.n, l.removals for i = 1, n do grew(l, n, removals, "list") f(l[i]) end grew(l, n, removals, "list") end
function LM.forEachIndexed(l, f) fn(f, "forEachIndexed") local n, removals = l.n, l.removals for i = 1, n do grew(l, n, removals, "list") f(i - 1, l[i]) end grew(l, n, removals, "list") end
function LM.any(l, f) if f ~= nil and type(f) ~= "function" then fail("any needs a function { … }: for an element write any { it == " .. str(f) .. " }, or x in xs") end if f then f = NT.watch(l, f, "any") end for i = 1, l.n do if f == nil or D.b(f(l[i])) then return true end end return false end
function LM.all(l, f) f = NT.watch(l, fn(f, "all"), "all") for i = 1, l.n do if not D.b(f(l[i])) then return false end end return true end
function LM.count(l, f) if f == nil then return l.n end if type(f) ~= "function" then fail("count needs a function { … }: for how many are " .. str(f) .. " write count { it == " .. str(f) .. " }") end f = NT.watch(l, f, "count") local c = 0 for i = 1, l.n do if D.b(f(l[i])) then c = c + 1 end end return c end
function LM.find(l, f) f = NT.watch(l, fn(f, "find"), "find") for i = 1, l.n do if D.b(f(l[i])) then return l[i] end end return nil end
-- sum, sumOf, average: exact terms add in wide numbers, so only the result must fit ([n, n, -n].sum() and [n, n].average()
-- for n near 2^62 are n); with a Double among the terms, '+' in order, as Kotlin sums. -> the sum, or with div the sum / div
do local function bgcd(a, b)                        -- a, b > 0 (wide): binary gcd
  local function shr1(x) local r, c = {}, 0 for i = #x, 1, -1 do local v = x[i] r[i] = (v >> 1) | (c << 23) c = v & 1 end return btrim(r) end
  local k = 0
  while a[1] & 1 == 0 and b[1] & 1 == 0 do a, b, k = shr1(a), shr1(b), k + 1 end
  while a[1] & 1 == 0 do a = shr1(a) end
  repeat while b[1] & 1 == 0 do b = shr1(b) end
    if bcmp(a, b) > 0 then a, b = b, a end b = bsub(b, a) until #b == 1 and b[1] == 0
  for _ = 1, k do a = bmul(a, {2}) end return a end
-- NT.sumacc(what) -> add(x), result(div): a running exact sum, so a Sequence is summed as it comes and only the final
-- result must fit; from the first Double on, '+' in order (the exact sum so far, then each term)
function NT.sumacc(what)
  local s0, wide, neg, N, Q, flt = 0, false
  local function over(q) fail((q == 1 and "integer" or "number") .. " overflow: the exact " .. what .. " does not fit (dialectsh keeps an integer in 64 bits, a numerator and a denominator of 64 bits each); for an approximate value convert the terms first: map { it.toDouble() }") end
  local function exact(div)
    if not wide then if div then return D.div(s0, div) end return s0 end
    local n1, q1 = N, Q
    if div then q1 = bmul(q1, big(div)) end
    if #n1 == 1 and n1[1] == 0 then return 0 end
    local g = bgcd(n1, q1) if not (#g == 1 and g[1] == 1) then n1, q1 = bdivw(n1, g), bdivw(q1, g) end
    local p, q = bint(n1), bint(q1)
    if not p and neg and q == 1 and bcmp(n1, big(MININT)) == 0 then return MININT end   -- -2^63: an Int, no |p|
    local r = p and q and pack(neg, p, q)
    if not r then over(q) end
    return r end
  local function add(x)
    if flt ~= nil then flt = D.add(flt, x) return end
    if mtype(x) == "float" then flt = D.add(exact(), x) return end
    if not wide then
      if isint(x) then local r = s0 + x if (s0 ~ r) & (x ~ r) >= 0 then s0 = r return end end
      -- (-(-2^63) is the word itself, which big() reads unsigned: 2^63)
      wide, neg, N, Q = true, s0 < 0, big(s0 < 0 and -s0 or s0), {1} end
    local nt, pt, qt = uparts(x)
    if pt ~= 0 then
      local Qg, u = Q, 1
      if qt ~= 1 then local _, r = bdiv(Q, qt) local g = gcd(r, qt) u = qt // g if g ~= 1 then Qg = bdiv(Q, g) end end
      local T = bmul(big(pt), Qg)
      if u ~= 1 then N, Q = bmul(N, big(u)), bmul(Q, big(u)) end
      if neg == nt then N = badd(N, T) elseif bcmp(N, T) >= 0 then N = bsub(N, T) else N, neg = bsub(T, N), nt end
      if #Q > 64 then over() end end end
  local function result(div) if flt ~= nil then if div then return D.div(flt, div) end return flt end return exact(div) end
  return add, result end
function NT.widesum(t, n, what, div)
  for i = 1, n do if mtype(t[i]) == "float" then local s = 0 for j = 1, n do s = D.add(s, t[j]) end if div then return D.div(s, div) end return s end end
  local add, result = NT.sumacc(what)
  for i = 1, n do add(t[i]) end
  return result(div) end
end
function LM.sumOf(l, f) f = NT.watch(l, fn(f, "sumOf"), "sumOf") local t = {} for i = 1, l.n do t[i] = num(f(l[i]), "sumOf") end return NT.widesum(t, l.n, "sumOf") end
function LM.sum(l) local t = {} for i = 1, l.n do t[i] = num(l[i], "sum") end return NT.widesum(t, l.n, "sum") end
-- joinToString(sep, prefix, postfix) { transform }, as in Kotlin (the lambda is the last argument); the three also by
-- name: joinToString(prefix = "[", postfix = "]") (spec/16 L1)
-- M.join: the elements from pull() -> true, x | nil, each transformed as it comes (a Sequence reads them once)
function M.join(pull, ...)
  local a = table.pack(...) local f, o
  local function drop() local x = a[a.n] a[a.n] = nil a.n = a.n - 1 return x end
  if a.n > 0 and type(a[a.n]) == "function" then f = drop() end
  if a.n > 0 and getmetatable(a[a.n]) == M.NBOX then o = drop() end
  -- the function may stand before the options: joinToString({ it }, separator = ",")
  if not f and a.n > 0 and type(a[a.n]) == "function" then f = drop() end
  if a.n > 3 then fail("joinToString takes a separator, a prefix and a postfix (and a function { })") end
  if o then for i, k in ipairs{"separator", "prefix", "postfix"} do if o[k] ~= nil then
    if a[i] ~= nil then fail("joinToString: '" .. k .. "' is given twice, in order and by name") end a[i] = o[k] if i > a.n then a.n = i end end end end
  local sep, pre, post = a[1] == nil and ", " or str(a[1]), a[2] == nil and "" or str(a[2]), a[3] == nil and "" or str(a[3])
  -- the size is kept as the pieces come, so a text past MAXSTR is refused before it is built
  local t, i, size = {}, 0, #pre + #post - #sep
  while true do local ok, x = pull() if not ok then break end if f then x = f(x) end i = i + 1 local s = str(x) t[i] = s
    size = size + #s + #sep room(size, "joinToString") end
  return pre .. concat(t, sep) .. post end
-- (the transform may not change l: checked before each element and at the end, as NT.watch checks)
function LM.joinToString(l, ...) local i, n, removals = 0, l.n, l.removals
  return M.join(function() if NT.moved(l, n, removals) then NT.movedfail(l, "joinToString") end if i < n then i = i + 1 return true, l[i] end end, ...) end
-- M.sumpull: sumOf over pull(), a running exact sum (NT.sumacc), so a long Sequence is not kept
function M.sumpull(pull, f, what) fn(f, what) local add, result = NT.sumacc(what)
  while true do local ok, x = pull() if not ok then break end add(num(f(x), what)) end
  return result() end
function LM.reversed(l) local o = newlist(l.n) for i = 1, l.n do o[i] = l[l.n + 1 - i] end return o end
local function lt(a, b) return D.cmp("<", a, b) end
local function count(n, what) if not isint(n) or n < 0 then fail(what .. " needs a count (an integer, 0 or more), not " .. str(n) .. fracway(n)) end return n end
D["repeat"] = function(n, f) count(n, "repeat") fn(f, "repeat") for i = 0, n - 1 do f(i) end end   -- repeat(3) { println(it) }
-- a sort key: a number or a string, or a list of them compared in turn (sortedBy { [it.dept, it.name] }: several keys).
-- NaN sorts after every other number, as in Kotlin's sorted(): '<' is false both ways and would leave the order broken
local function keylt(a, b)
  if getmetatable(a) == LIST and getmetatable(b) == LIST then
    for i = 1, math.min(a.n, b.n) do if keylt(a[i], b[i]) then return true elseif keylt(b[i], a[i]) then return false end end return a.n < b.n end
  if a ~= a and mtype(a) == "float" then if not isnum(b) then lt(a, b) end return false end
  if b ~= b and mtype(b) == "float" then if not isnum(a) then lt(a, b) end return true end
  return lt(a, b) end
-- max/min: as sortedBy compares (a list key compares its parts in turn)
function M.nullkey(what) fail(what .. " { }: the selector gave null, and a key is a number, a string or a list of them; give a key for every element (it.x ?: 0), or filter first") end
local function extreme(l, op, what, f) if l.n == 0 then fail(what .. " of an empty list; check isEmpty() first") end
  -- a selector's answer is the key, never the element; null is no key
  local function key(x) if not f then return x end local k = f(x) if k == nil then M.nullkey(what) end return k end
  local best, bk = l[1], key(l[1]) for i = 2, l.n do local k = key(l[i]) if (op == ">" and keylt(bk, k)) or (op == "<" and keylt(k, bk)) then best, bk = l[i], k end end
  -- max() and min() with NaN are NaN, as Kotlin's (NaN sorts last, so max() finds it already)
  if not f and op == "<" then for i = 1, l.n do local x = l[i] if mtype(x) == "float" and x ~= x then return x end end end
  return best end
M.keylt = keylt
function LM.max(l) return extreme(l, ">", "max") end
function LM.min(l) return extreme(l, "<", "min") end
function LM.maxBy(l, f) return extreme(l, ">", "maxBy", NT.watch(l, fn(f, "maxBy"), "maxBy")) end
function LM.minBy(l, f) return extreme(l, "<", "minBy", NT.watch(l, fn(f, "minBy"), "minBy")) end
-- sorting (spec/16 §6.6): a stable merge sort of the indexes 1..n; before(i, j): element i goes before element j.
-- A tie keeps the left run's element first, so equal keys keep their order
function M.msort(n, before)
  local a, b = {}, {} for i = 1, n do a[i] = i end
  local w = 1
  while w < n do local lo = 1
    while lo <= n do local mid, hi = lo + w, math.min(lo + 2 * w - 1, n)
      if mid > n then for i = lo, n do b[i] = a[i] end
      else local i, j, o = lo, mid, lo
        while i < mid and j <= hi do if before(a[j], a[i]) then b[o] = a[j] j = j + 1 else b[o] = a[i] i = i + 1 end o = o + 1 end
        while i < mid do b[o] = a[i] i = i + 1 o = o + 1 end
        while j <= hi do b[o] = a[j] j = j + 1 o = o + 1 end end
      lo = lo + 2 * w end
    a, b = b, a w = w * 2 end
  return a end
-- the order of the keys k[1..n]: core/mod_sort.c when every key is an Int, every one a finite Double or every one a
-- string (M.sortperm, trusted only), else the merge sort with keylt; desc: largest first, equal ones in their order
M.sortperm = nil
function M.keyorder(k, n, desc)
  local p = M.sortperm and M.sortperm(k, desc, n) if p then return p end
  if desc then return M.msort(n, function(i, j) return keylt(k[j], k[i]) end) end
  return M.msort(n, function(i, j) return keylt(k[i], k[j]) end) end
-- the elements of l in a fixed snapshot: a selector or comparator may change l, the sort does not see it
function M.snap(l) local t = {n = l.n, removals = l.removals} for i = 1, l.n do t[i] = l[i] end return t end
-- the snapshot s in the order p -> a new list, or back into l for the in-place sorts; a lambda that added or removed
-- elements of l while it was being sorted is an error (Kotlin's ConcurrentModificationException), not a mixed list
function M.permute(s, p, into, what)
  if into then if NT.moved(into, s.n, s.removals) then fail(what .. ": the lambda added or removed elements of the list while it was being sorted; sort a copy (sortedBy, sortedWith)") end
    for i = 1, s.n do into[i] = s[p[i]] end return into end
  local o = newlist(s.n) for i = 1, s.n do o[i] = s[p[i]] end return o end
local function sortcopy(l, key, desc, into, what)
  local s = M.snap(l) local k = {} if key then for i = 1, s.n do k[i] = key(s[i]) end else for i = 1, s.n do k[i] = s[i] end end
  for i = 1, s.n do if k[i] == nil then fail(what .. ": " .. (key and "the selector gives null" or "the element is null") .. " at index " .. (i - 1) .. "; null has no order: filterNotNull() first, or a key with a value for it (it ?: 0)") end end
  if s.n < 2 then return M.permute(s, {1}, into, what) end
  return M.permute(s, M.keyorder(k, s.n, desc), into, what) end
-- sortedWith { a, b -> Int } (Kotlin's Comparator): negative when a goes first, 0 for a tie (the order stays), positive after
function M.cmpsort(l, f, what, into) fn(f, what)
  local s = M.snap(l)
  local function before(i, j) local c = f(s[i], s[j]) if not isint(c) then fail(what .. ": the lambda gives an Int (negative: a first, 0: equal, positive: b first), not " .. kind(c) .. (isnum(c) and " (" .. numstr(c) .. ")" or "") .. "; for a key write sortedBy { … }") end return c < 0 end
  if s.n < 2 then return M.permute(s, {1}, into, what) end
  return M.permute(s, M.msort(s.n, before), into, what) end
function LM.sortedWith(l, f) return M.cmpsort(l, f, "sortedWith") end
-- in place (Kotlin's sort, sortBy, sortDescending, sortWith): the list itself changes, the value is null
function LM.sort(l) sortcopy(l, nil, false, l, "sort") end
function LM.sortBy(l, f) sortcopy(l, fn(f, "sortBy"), false, l, "sortBy") end
function LM.sortDescending(l) sortcopy(l, nil, true, l, "sortDescending") end
function LM.sortWith(l, f) M.cmpsort(l, f, "sortWith", l) end
function LM.sorted(l) return sortcopy(l, nil, false, nil, "sorted") end
-- random(), shuffled(), shuffle() (spec/16 §6.1): the system's source, or a Random given (Random(seed): reproducible)
function LM.random(l, r) return M.ext("drandom").random(l, r) end
function LM.shuffled(l, r) local o = newlist(l.n) for i = 1, l.n do o[i] = l[i] end return M.ext("drandom").shuffle(o, r) end
function LM.shuffle(l, r) M.ext("drandom").shuffle(l, r) end
-- more of Kotlin's list functions, the ones scripts reach for
function LM.sortedDescending(l) return sortcopy(l, nil, true, nil, "sortedDescending") end
function LM.sortedByDescending(l, f) return sortcopy(l, fn(f, "sortedByDescending"), true, nil, "sortedByDescending") end
function LM.groupBy(l, f) f = NT.watch(l, fn(f, "groupBy"), "groupBy") local o = newmap() for i = 1, l.n do local k = f(l[i]) local g = mget(o, k)
  if g == nil then g = newlist() put(o, k, g) end g.n = g.n + 1 g[g.n] = l[i] end return o end
function LM.associateBy(l, f) f = NT.watch(l, fn(f, "associateBy"), "associateBy") local o = newmap() for i = 1, l.n do put(o, f(l[i]), l[i]) end return o end
function LM.associateWith(l, f) f = NT.watch(l, fn(f, "associateWith"), "associateWith") local o = newmap() for i = 1, l.n do put(o, l[i], f(l[i])) end return o end
function LM.fold(l, init, f) f = NT.watch(l, fn(f, "fold"), "fold") local a = init for i = 1, l.n do a = f(a, l[i]) end return a end
function LM.reduce(l, f) f = NT.watch(l, fn(f, "reduce"), "reduce") if l.n == 0 then fail("reduce of an empty list; use fold(start) { … }") end local a = l[1] for i = 2, l.n do a = f(a, l[i]) end return a end
local function addall(o, x, what) if getmetatable(x) == RANGE then x = tolist(x) end if not islist(x) then fail(what .. " needs lists, not " .. kind(x)) end for j = 1, x.n do o.n = o.n + 1 o[o.n] = x[j] end end
function LM.flatMap(l, f) f = NT.watch(l, fn(f, "flatMap"), "flatMap") local o = newlist() for i = 1, l.n do addall(o, f(l[i]), "flatMap") end return o end
function LM.flatten(l) local o = newlist() for i = 1, l.n do addall(o, l[i], "flatten") end return o end
function LM.zip(l, m) m = tolist(m) if not islist(m) then fail("zip needs a list, not " .. kind(m)) end
  local n = math.min(l.n, m.n) local o = newlist(n) for i = 1, n do o[i] = L(l[i], m[i]) end return o end
function LM.none(l, f) if f ~= nil then f = NT.watch(l, fn(f, "none"), "none") end for i = 1, l.n do if f == nil or D.b(f(l[i])) then return false end end return true end
function LM.partition(l, f) f = NT.watch(l, fn(f, "partition"), "partition") local y, n = newlist(), newlist()
  for i = 1, l.n do local t = D.b(f(l[i])) and y or n t.n = t.n + 1 t[t.n] = l[i] end return L(y, n) end
function LM.chunked(l, k) count(k, "chunked") if k == 0 then fail("chunked needs a size of 1 or more") end
  local o, c = newlist(), nil for i = 1, l.n do if not c or c.n == k then c = newlist() o.n = o.n + 1 o[o.n] = c end c.n = c.n + 1 c[c.n] = l[i] end return o end
function LM.mapNotNull(l, f) f = NT.watch(l, fn(f, "mapNotNull"), "mapNotNull") local o = newlist() for i = 1, l.n do local v = f(l[i]) if v ~= nil then o.n = o.n + 1 o[o.n] = v end end return o end
-- Kotlin's filterNotNull(): the elements that are not null
function LM.filterNotNull(l) local o = newlist() for i = 1, l.n do local v = l[i] if v ~= nil then o.n = o.n + 1 o[o.n] = v end end return o end
function LM.filterNot(l, f) f = NT.watch(l, fn(f, "filterNot"), "filterNot") local o = newlist() for i = 1, l.n do if not D.b(f(l[i])) then o.n = o.n + 1 o[o.n] = l[i] end end return o end
function LM.sortedBy(l, f) return sortcopy(l, fn(f, "sortedBy"), false, nil, "sortedBy") end
function LM.take(l, n) count(n, "take") local o = newlist() for i = 1, math.min(n, l.n) do o.n = i o[i] = l[i] end return o end
function LM.drop(l, n) count(n, "drop") local o = newlist() for i = math.min(n, l.n) + 1, l.n do o.n = o.n + 1 o[o.n] = l[i] end return o end
function LM.withIndex(l) local o = newlist(l.n) for i = 1, l.n do o[i] = L(i - 1, l[i]) end return o end
function LM.toList(l) return LM.take(l, l.n) end
LM.toMutableList = LM.toList                     -- every list can be changed; Kotlin code says it anyway
function LM.takeLast(l, n) count(n, "takeLast") return LM.drop(l, math.max(l.n - n, 0)) end
function LM.dropLast(l, n) count(n, "dropLast") return LM.take(l, math.max(l.n - n, 0)) end
function LM.getOrNull(l, i) i = NT.wholeidx(i) if not isint(i) then fail("getOrNull needs an integer index, not " .. kind(i)) end if i < 0 or i >= l.n then return nil end return l[i + 1] end
function LM.subList(l, a, b) a, b = NT.wholeidx(a), NT.wholeidx(b) if not isint(a) or not isint(b) or a < 0 or b > l.n or a > b then fail("subList(" .. str(a) .. ", " .. str(b) .. ") is out of range (size " .. l.n .. ")") end
  local o = newlist() for i = a + 1, b do o.n = o.n + 1 o[o.n] = l[i] end return o end
function LM.windowed(l, k, step, partial) count(k, "windowed") step = step == nil and 1 or step count(step, "windowed") if k == 0 or step == 0 then fail("windowed needs a size and a step of 1 or more") end
  if partial ~= nil and type(partial) ~= "boolean" then fail("windowed: the third argument (partial windows) is true or false, not " .. kind(partial)) end
  local o = newlist() for i = 1, partial and l.n or l.n - k + 1, step do local w = newlist() for j = i, k > l.n - i and l.n or i + k - 1 do w.n = w.n + 1 w[w.n] = l[j] end o.n = o.n + 1 o[o.n] = w end return o end
-- associate { [k, v] } (Kotlin's associate { k to v }: dsh has no pairs, so the lambda gives a list of two)
function LM.associate(l, f) f = NT.watch(l, fn(f, "associate"), "associate") local o = newmap()
  for i = 1, l.n do local p = f(l[i]) if not islist(p) or p.n ~= 2 then fail("associate { } gives a list of two, [key, value], not " .. kind(p)) end put(o, p[1], p[2]) end return o end
function LM.distinctBy(l, f) f = NT.watch(l, fn(f, "distinctBy"), "distinctBy") local seen, o = M.newset(), newlist()
  for i = 1, l.n do local k = f(l[i]) if not M.sethas(seen, k, "distinctBy { }") then M.setadd(seen, k) o.n = o.n + 1 o[o.n] = l[i] end end return o end
function LM.average(l) if l.n == 0 then fail("average of an empty list; check isEmpty() first") end local t = {} for i = 1, l.n do t[i] = num(l[i], "average") end return NT.widesum(t, l.n, "average", l.n) end
function LM.maxOrNull(l) if l.n == 0 then return nil end return LM.max(l) end
function LM.minOrNull(l) if l.n == 0 then return nil end return LM.min(l) end
function LM.maxByOrNull(l, f) if l.n == 0 then return nil end return LM.maxBy(l, f) end
function LM.minByOrNull(l, f) if l.n == 0 then return nil end return LM.minBy(l, f) end
function LM.isNullOrEmpty(l) return l.n == 0 end
function LM.ifEmpty(l, f) fn(f, "ifEmpty") if l.n == 0 then return f() end return l end
function LM.distinct(l) local S, o = M.newset(), newlist()
  for i = 1, l.n do local x = l[i] if not M.sethas(S, x, "distinct()") then M.setadd(S, x) o.n = o.n + 1 o[o.n] = x end end return o end
-- members of maps (spec/10 "Member access"): size, keys and values are properties, the rest methods; a member name is
-- never read as a key by '.', and a map that also has that key makes '.name' an error (m["name"] is the key). A record (a
-- data class value) has its fields instead, and of the map methods only copy.
function MPROP.size(m) return #m.k end
function MPROP.keys(m) local o = newlist(#m.k) for i, k in ipairs(m.k) do o[i] = k end return o end
-- an entry the runtime makes (entries, for (e in m), a map's one-parameter lambda): marked, so that `e in m` names the
-- mistake while a JSON object with the fields key and value stays a plain map
local function entry(k, v) local e = newmap() put(e, "key", k) put(e, "value", v) e.entry = true return e end
-- a lambda kept in a value (val f = { e -> ... }; m.map(f)) has no mark from the compiler (D.m1): one with one named
-- parameter gets the entry too, as Kotlin's does; host.arity(f) gives a Lua function's fixed number of parameters.
-- One that uses it takes ... (D.itarg), so the compiler registers it (D.itl): it has one parameter too
-- a lambda value with the static shape of a table map { } (fe_dsh's lamshape: "same" or a list of names), which a
-- Table's map(f) takes as map { … } written inline does
do local LSH = setmetatable({}, {__mode = "k"})
  function D.lshape(f, sh) LSH[f] = sh return f end
  function M.lshape(f) return LSH[f] end end
-- NEED: the arguments a call must give, where a function's own parameters do not tell: a fun with defaults (D.need,
-- from the compiler) and a wrapper of ... (a declared type's: its parameters; a stub: its function's)
do local ITL, NEED = setmetatable({}, {__mode = "k"}), setmetatable({}, {__mode = "k"})
  function D.itl(f) ITL[f] = true return f end
  local function unary(f) return ITL[f] or (host.arity and host.arity(f) == 1) end
  function NT.kvf(f) if unary(f) then return function(k, v) return f(entry(k, v)) end end return f end
  function D.need(f, n) NEED[f] = n return f end
  -- -> the number of arguments f needs, nil when unknown (a vararg one, a library function)
  function M.needs(f) if NEED[f] then return NEED[f] end if ITL[f] then return 1 end return host.arity and host.arity(f) end
  -- w, a wrapper that calls f (n: its declared parameters): what f is to a map's method, a declared type and a table's map
  function M.fnlike(w, f, n)
    if f == nil then return w end
    if n == nil and unary(f) or n == 1 then ITL[w] = true end
    NEED[w] = n or M.needs(f)
    local sh = M.lshape(f) if sh then D.lshape(w, sh) end
    return w end end
M.entry = entry
function MPROP.entries(m) local o = newlist(#m.k) for i, k in ipairs(m.k) do o[i] = entry(k, m.v[k]) end return o end   -- [key: k, value: v] each
function MPROP.values(m) local o = newlist(#m.k) for i, k in ipairs(m.k) do o[i] = m.v[k] end return o end
local OWN = {toString = true, toJson = true}
M.DATAWAY = {size = "m.count()", keys = "m.map { k, _ -> k }", values = "m.map { _, v -> v }", entries = "for ((k, v) in m)"}
local MEMBERWAY = {size = "m.entries.size", keys = "m.entries.map { it.key }", values = "m.entries.map { it.value }", entries = "m.keys.map { [key: it, value: m[it]] }"}
function mapget(o, n)
  if o.cls then if o.i[n] ~= nil then return o.v[n] end
    -- every error record answers why and status, null when it has none: catch (e) { log(e.why) } is safe
    if o.cid == "error" and (n == "why" or n == "status") then return nil end
    fail(o.cls .. " has no property '" .. str(n) .. "'" .. (n == "copy" and "; it is a method: write .copy(…)" or
    o.cid == "match" and "; a match has value, start, end and groups (groups[0] the whole match, groups[1] the first group)" .. (n == "named" and ", and named when the pattern names its groups: (?<year>…)" or "") or
    o.cid == "groups" and "; the pattern names " .. concat(o.k, ", ") or o.cid == "cli" and "; the options and arguments are " .. concat(o.k, ", ") or "")) end
  if o.cols and o.i[n] == nil and not MPROP[n] and not MMETH[n] and not OWN[n] then   -- a SQL row: its columns are known (Java's getString throws too)
    local c = {} for i = 1, math.min(#o.k, 12) do c[i] = str(o.k[i]) end
    fail("the row has no column '" .. str(n) .. "' (it has " .. concat(c, ", ") .. (#o.k > 12 and ", …" or "") .. "); r[\"" .. str(n) .. "\"] gives null for a column that may be missing") end
  local p = MPROP[n]
  -- a map read from data (JSON, CSV, a SQL row): its keys are not the script's, so m.size could be a field or the
  -- count, whatever this one holds; always an error, never the count for a missing field
  if p and (o.data or o.cols) then fail("'" .. n .. "' on a map read from data could be its field or its " .. (n == "size" and "count" or n) .. ": write m[\"" .. n .. "\"] for the field (null when missing), " .. M.DATAWAY[n] .. " for the " .. (n == "size" and "count" or n)) end
  if p then if o.i[n] ~= nil then fail("'" .. n .. "' is both a key of this map and its " .. (n == "size" and "count" or n) .. ": write m[\"" .. n .. "\"] for the key" .. (MEMBERWAY[n] and ", " .. MEMBERWAY[n] .. " for the " .. (n == "size" and "count" or n) or "")) end return p(o) end
  if MMETH[n] or OWN[n] then fail("'" .. n .. "' is a method of maps: write m." .. n .. "(…)" .. (o.i[n] ~= nil and "; for the key write m[\"" .. n .. "\"]" or "")) end
  return mget(o, n) end
function mapset(o, n, v)
  if o.cls then if o.i[n] == nil then fail(o.cls .. " has no property '" .. str(n) .. "'") end
    if o.cid == "error" then fail("an Error cannot be changed; throw a new value instead") end
    local c = CLS[o.cid] if not (c and c.var[n]) then fail(o.cls .. "." .. str(n) .. " is a val; declare it var to change it, or make a changed copy: .copy(" .. str(n) .. " = …)") end
    if c.ty and c.ty[n] then v = D.ty(v, c.ty[n], "property " .. n .. " of " .. o.cls) end
    put(o, n, v) return end
  if MPROP[n] or MMETH[n] or OWN[n] then fail("'" .. n .. "' is a member of maps, not a key: write m[\"" .. n .. "\"] = … for the key") end
  put(o, n, v) end
-- p.copy(y = 3): a record (or map) with some values replaced; a record keeps its class and refuses new keys
function MMETH.copy(m, ch)
  -- a row's copy is a row
  local o = newmap() for _, k in ipairs(m.k) do put(o, k, m.v[k]) end o.cls, o.cid, o.cols, o.data = m.cls, m.cid, m.cols, m.data
  if ch ~= nil then if getmetatable(ch) ~= MAP then fail("copy takes name = value arguments") end
    local c = m.cid and CLS[m.cid]
    for _, k in ipairs(ch.k) do if m.cls and not m.i[k] then fail(m.cls .. " has no property '" .. str(k) .. "'") end
      local v = ch.v[k]
      if c and c.ty and c.ty[k] then v = D.ty(v, c.ty[k], "property " .. k .. " of " .. m.cls) end
      put(o, k, v) end end
  return o end
function MMETH.isEmpty(m) return #m.k == 0 end
-- m.count() (Kotlin's): the number of keys, or of the entries a predicate takes { k, v -> … }
function MMETH.count(m, f) if f == nil then return #m.k end f = NT.watch(m, NT.kvf(fn(f, "count")), "count") local c = 0 for _, k in ipairs(m.k) do if D.b(f(k, m.v[k])) then c = c + 1 end end return c end
function MMETH.isNotEmpty(m) return #m.k > 0 end
function MMETH.containsKey(m, k) if type(k) ~= "string" and mtype(k) ~= "integer" then k = keyof(k, "has") elseif m.fold and type(k) == "string" then k = k:lower() end return twin(m, k) ~= nil and m.i[k] ~= nil end
function MMETH.get(m, k) return uget(m, k) end
function MMETH.getOrPut(m, k, f) fn(f, "getOrPut") local v = uget(m, k) if v ~= nil then return v end v = f() put(m, k, v) return v end
function MMETH.getOrElse(m, k, f) fn(f, "getOrElse") local v = uget(m, k) if v ~= nil then return v end return f() end   -- a stored null too (Kotlin)
function MMETH.mapValues(m, f) f = NT.watch(m, NT.kvf(fn(f, "mapValues")), "mapValues") local o = newmap() for _, k in ipairs(m.k) do put(o, k, f(k, m.v[k])) end return o end
function MMETH.getOrDefault(m, k, d) if type(k) ~= "string" and mtype(k) ~= "integer" then k = keyof(k, true) elseif m.fold and type(k) == "string" then k = k:lower() end twin(m, k) if m.i[k] ~= nil then return m.v[k] end return d end
function MMETH.put(m, k, v) local old = mget(m, k) put(m, k, v) return old end
function MMETH.remove(m, k) return mdel(m, k) end
function MMETH.toSortedMap(m) local ks = {} for i, k in ipairs(m.k) do ks[i] = k end
  table.sort(ks, function(a, b) return D.cmp("<", a, b) end) local o = newmap() for _, k in ipairs(ks) do put(o, k, m.v[k]) end return o end
-- the compiler's call for one of these with a one-parameter lambda: Kotlin's it would be an entry, dsh passes k, v
local MAPKV = {forEach = true, map = true, filter = true, mapValues = true, count = true}
-- the lambda gets the entry [key: k, value: v],
-- as for (e in m) does; a stored lambda (m.map(f)) is not marked: kvf reads its parameters
function D.m1(o, n, f) if getmetatable(o) == MAP and not o.cls and MAPKV[n] then fn(f, n)
    return D.m(o, n, function(k, v) return f(entry(k, v)) end) end
  return D.m(o, n, f) end
function MMETH.forEach(m, f) fn(f, "forEach") f = NT.kvf(f) local n, removals = #m.k, m.removals for i = 1, n do grew(m, n, removals, "map") local k = m.k[i] f(k, m.v[k]) end grew(m, n, removals, "map") end
function MMETH.map(m, f) f = NT.watch(m, NT.kvf(fn(f, "map")), "map") local o = newlist(#m.k) for i, k in ipairs(m.k) do o[i] = f(k, m.v[k]) end return o end
function MMETH.filter(m, f) f = NT.watch(m, NT.kvf(fn(f, "filter")), "filter") local o = newmap() for _, k in ipairs(m.k) do if D.b(f(k, m.v[k])) then put(o, k, m.v[k]) end end return o end
local function plain(s, what) if type(s) ~= "string" then fail(what .. " needs a string, not " .. kind(s)) end return s end
-- whitespace as Kotlin's isWhitespace: ASCII blanks, \28-\31, and the Unicode space and line separators (NBSP too)
local wsspan do
local function wslen(s, i)                      -- bytes of a whitespace character at byte i, or nil
  local b = s:byte(i) if not b then return nil end
  if b == 32 or (b >= 9 and b <= 13) or (b >= 28 and b <= 31) then return 1 end
  if b == 0xC2 then return s:byte(i + 1) == 0xA0 and 2 or nil end
  if b == 0xE2 and s:byte(i + 1) == 0x80 then local t = s:byte(i + 2) if t and (t <= 0x8A or t == 0xA8 or t == 0xA9 or t == 0xAF) and t >= 0x80 then return 3 end return nil end
  local c = s:sub(i, i + 2) if c == "\225\154\128" or c == "\226\129\159" or c == "\227\128\128" then return 3 end return nil end
function wsspan(s)                        -- byte range of s without whitespace at its ends: a, z (a nil: all blank)
  if not s:find("[\28-\31\128-\255]") then local a = s:find("%S") if not a then return nil, 0 end return a, s:find("%S%s*$") end
  local i, n, a, z = 1, #s, nil, 0
  while i <= n do local k = wslen(s, i) if k then i = i + k else a = a or i i = i + 1 while i <= n and (s:byte(i) & 0xC0) == 0x80 do i = i + 1 end z = i - 1 end end
  return a, z end
end
local function blank(s) return (wsspan(s)) == nil end
function SM.trim(s) local a, z = wsspan(s) if not a then return "" end return s:sub(a, z) end
function SM.compareTo(s, t) plain(t, "compareTo") return s < t and -1 or s > t and 1 or 0 end   -- by bytes, as < does
function SM.trimStart(s) local a = wsspan(s) if not a then return "" end return s:sub(a) end
function SM.trimEnd(s) local _, z = wsspan(s) return s:sub(1, z) end
function SM.removePrefix(s, p) plain(p, "removePrefix") if s:sub(1, #p) == p then return s:sub(#p + 1) end return s end
function SM.removeSuffix(s, p) plain(p, "removeSuffix") if #p > 0 and s:sub(-#p) == p then return s:sub(1, -#p - 1) end return s end
function SM.removeSurrounding(s, a, b) plain(a, "removeSurrounding") b = b == nil and a or b plain(b, "removeSurrounding")
  if #s >= #a + #b and s:sub(1, #a) == a and s:sub(#s - #b + 1) == b then return s:sub(#a + 1, #s - #b) end return s end
-- Kotlin's prependIndent: the indent before every line (lines split at LF, CRLF and CR, joined with LF); a blank
-- line shorter than the indent becomes the indent, a longer one stays
function SM.prependIndent(s, ind) if ind == nil then ind = "    " end plain(ind, "prependIndent")
  local o, n, size, indlen = {}, 0, 0, clen(ind)
  for l in (s:gsub("\r\n?", "\n") .. "\n"):gmatch("([^\n]*)\n") do n = n + 1
    if not blank(l) then o[n] = ind .. l elseif clen(l) < indlen then o[n] = ind else o[n] = l end
    size = size + #o[n] + 1 room(size, "prependIndent") end
  if memory and size > 1048576 then memory(size) end return concat(o, "\n") end
function SM.take(s, n) count(n, "take") return csub(s, 0, math.min(n, clen(s))) end
function SM.drop(s, n) count(n, "drop") local k = clen(s) return csub(s, math.min(n, k), k) end
function SM.takeLast(s, n) count(n, "takeLast") local k = clen(s) return csub(s, math.max(k - n, 0), k) end
function SM.dropLast(s, n) count(n, "dropLast") return csub(s, 0, math.max(clen(s) - n, 0)) end
function SM.isEmpty(s) return #s == 0 end
function SM.isNotEmpty(s) return #s > 0 end
function SM.isBlank(s) return blank(s) end
function SM.isNullOrEmpty(s) return #s == 0 end
function SM.isNullOrBlank(s) return blank(s) end
function SM.ifEmpty(s, f) fn(f, "ifEmpty") if #s == 0 then return f() end return s end
function SM.ifBlank(s, f) fn(f, "ifBlank") if blank(s) then return f() end return s end
function SM.toList(s) local o, n = newlist(), clen(s) for i = 0, n - 1 do o.n = o.n + 1 o[o.n] = csub(s, i, i + 1) end return o end   -- its characters, as strings
function SM.first(s, f) if f ~= nil then return LM.first(SM.toList(s), f) end if #s == 0 then fail("first of an empty string") end return csub(s, 0, 1) end
function SM.last(s, f) if f ~= nil then return LM.last(SM.toList(s), f) end local n = clen(s) if n == 0 then fail("last of an empty string") end return csub(s, n - 1, n) end
-- uppercase()/lowercase(): Unicode full case mapping, as Kotlin (Java's Locale.ROOT): "ß".uppercase() is "SS", a final
-- capital sigma becomes "ς". The table (lib/pure/ucase.lua) loads on the first text with a byte past ASCII; a stray byte stays.
local recase do
local UCT
local function inr(r, c) local lo, hi = 1, #r // 2 while lo <= hi do local m = (lo + hi) // 2 if c < r[2 * m - 1] then hi = m - 1 elseif c > r[2 * m] then lo = m + 1 else return true end end return false end
function recase(s, up)
  if not s:find("[\128-\255]") then if up then return s:upper() end return s:lower() end
  UCT = UCT or host.ucase()
  local map, cs, i, n = up and UCT.upper or UCT.lower, {}, 1, #s
  while i <= n do                                   -- code points, or a stray byte as its text
    local b, k = s:byte(i), 1
    if b >= 0xF0 then k = 4 elseif b >= 0xE0 then k = 3 elseif b >= 0xC0 then k = 2 end
    local ch = s:sub(i, i + k - 1)
    if b >= 0x80 and (k == 1 or utf8.len(ch) ~= 1) then k, ch = 1, s:sub(i, i) cs[#cs + 1] = ch else cs[#cs + 1] = utf8.codepoint(ch) end
    i = i + k
  end
  local function cased(j, d)                        -- a cased letter next to j in direction d, past case-ignorable ones
    j = j + d
    while cs[j] ~= nil do local c = cs[j] if type(c) ~= "number" then return false end
      if inr(UCT.ignorable, c) then j = j + d elseif inr(UCT.cased, c) then return true else return false end end
    return false
  end
  local o = {}
  for j, c in ipairs(cs) do
    if type(c) == "string" then o[j] = c
    elseif c == 0x3A3 and not up and cased(j, -1) and not cased(j, 1) then o[j] = "\u{3C2}"
    else local m = map[c] if m == nil then o[j] = utf8.char(c) elseif type(m) == "number" then o[j] = utf8.char(m) else o[j] = m end end
  end
  return concat(o)
end
end
function SM.uppercase(s) return recase(s, true) end
function SM.lowercase(s) return recase(s, false) end
function SM.startsWith(s, p) plain(p, "startsWith") return s:sub(1, #p) == p end
function SM.endsWith(s, p) plain(p, "endsWith") return p == "" or s:sub(-#p) == p end
function SM.contains(s, p) if kind(p) == "a regex" then return D.m(p, "containsMatchIn", s) end plain(p, "contains") return cfind(s, p) >= 0 end
function SM.indexOf(s, p) plain(p, "indexOf") return cfind(s, p) end
function SM.lastIndexOf(s, p) plain(p, "lastIndexOf") if p == "" then return clen(s) end local at = -1
  local init = 1 while true do local a = s:find(p, init, true) if not a then break end
    if cstart(s, a) and cstart(s, a + #p) then at = cindex(s, a) end init = a + 1 end return at end
function SM.bytes(s) local o = newlist(#s) for i = 1, #s do o[i] = sbyte(s, i) end return o end
function SM.reversed(s) if not s:find("[\128-\255]") then return s:reverse() end
  local r, p, z = {}, 1, #s while p <= z do local e = cend(s, p)
    if e == p and sbyte(s, p) >= 0x80 then fail("reversed() needs valid UTF-8: byte " .. (p - 1) .. " is not part of a character") end   -- reordered, a stray byte would join its neighbours
    r[#r + 1] = s:sub(p, e) p = e + 1 end
  local o, n = {}, #r for i = 1, n do o[i] = r[n + 1 - i] end return concat(o) end
function SM.matches(s, r) if kind(r) ~= "a regex" then fail("matches needs a regex: s.matches(re { … }), or s.matches(p.toRegex()) for a pattern held in a value") end return D.m(r, "matches", s) end
-- split("\\.") or replace("\\s+", …) of Java's habit: text with a regex escape that the string does not hold is refused
-- (Kotlin would quietly find nothing); the string holding it literally means the text was meant
-- refused only where the two readings differ here: the text is not in the string, the regex (a small one: escapes, '.',
-- '+ * ?') matches in it; anything else in the text, or no backslash, and it stays text
local ESC = {s = "%s", d = "%d", w = "[%w_]", S = "%S", D = "%D", W = "[^%w_]", t = "\t", n = "\n", r = "\r"}
local function aslua(t) local o, i = {}, 1
  while i <= #t do local c = t:sub(i, i)
    if c == "\\" then local x = t:sub(i + 1, i + 1) if x == "" then return nil end
      if ESC[x] then o[#o + 1] = ESC[x] elseif x:find("%p") then o[#o + 1] = "%" .. x else return nil end i = i + 2
    else if c:find("[%(%)%[%]{}|^$]") then return nil elseif c == "." or c == "+" or c == "*" or c == "?" then o[#o + 1] = c
      elseif c:find("%p") then o[#o + 1] = "%" .. c else o[#o + 1] = c end i = i + 1 end end
  return concat(o) end
-- split only (Java's split takes a regex; its replace takes text, as Kotlin's does)
local function regexlike(s, t, limit)
  if not t:find("\\", 1, true) or s:find(t, 1, true) then return end
  local lp = aslua(t) if not lp or not s:find(lp) then return end
  local shown = t:gsub("^ ", "\\x20"):gsub(" $", "\\x20")   -- re { } trims blanks at its ends
  local lim = limit ~= nil and limit ~= 1 and ", " .. str(limit) or ""
  fail("split takes text, not a regex: this string holds no \"" .. t:gsub("\\", "\\\\") .. "\", though the regex " .. t ..
    " matches in it; for the regex write split(re { " .. shown .. " }" .. lim .. "); for the text with its backslashes, split(re { " .. t:gsub("[\\.+*?()%[%]{}|^$]", "\\%0") .. " }" .. lim .. ")") end
function SM.replace(s, a, b) if kind(a) == "a regex" then return D.m(a, "replace", s, b) end plain(a, "replace") plain(b, "replace")
  -- an empty text matches before each character and at the end, as Kotlin's
  if a == "" then local c = SM.toList(s) room(#s + #b * (c.n + 1), "replace") local o = {b} for i = 1, c.n do o[#o + 1] = c[i] o[#o + 1] = b end return concat(o) end
  local o, p, size = {}, 1, #s while true do local x, y = s:find(a, p, true) if not x then o[#o + 1] = s:sub(p) break end
    size = size + #b - #a room(size, "replace") o[#o + 1] = s:sub(p, x - 1) o[#o + 1] = b p = y + 1 end return concat(o) end
-- the first occurrence only (Kotlin's replaceFirst); text or a regex, as replace
function SM.replaceFirst(s, a, b) if kind(a) == "a regex" then return D.m(a, "replaceFirst", s, b) end plain(a, "replaceFirst") plain(b, "replaceFirst") if a == "" then room(#s + #b, "replaceFirst") return b .. s end
  local x, y = s:find(a, 1, true) if not x then return s end
  room(#s + #b - #a, "replaceFirst") return s:sub(1, x - 1) .. b .. s:sub(y + 1) end
-- split(sep, limit): at most limit pieces, the last one the rest of the text (Kotlin's limit; 0 or none: no limit)
local function limitof(n) if n == nil then return 0 end if not isint(n) or n < 0 then fail("split: the limit is a count of pieces (0 for none), not " .. str(n)) end return n end
M.limitof = limitof
function SM.split(s, sep, limit) if sep == nil then fail("split needs a separator; for runs of whitespace: s.trim().split(re { \\s+ })") end if kind(sep) == "a regex" then return D.m(sep, "split", s, limit) end plain(sep, "split")
  regexlike(s, sep, limit)
  limit = limitof(limit)
  -- an empty separator splits between characters, with an empty piece at each end, as Kotlin's ("ab" -> "", a, b, "")
  if sep == "" then local c = SM.toList(s) local o = newlist() o.n = 1 o[1] = ""
    for i = 1, c.n do if limit > 0 and o.n == limit then o[o.n] = o[o.n] .. c[i] else o.n = o.n + 1 o[o.n] = c[i] end end
    if not (limit > 0 and o.n == limit) then o.n = o.n + 1 o[o.n] = "" end return o end
  local o, p = newlist(), 1 while true do local x, y = s:find(sep, p, true) if limit > 0 and o.n == limit - 1 then x = nil end
    o.n = o.n + 1 if not x then o[o.n] = s:sub(p) return o end o[o.n] = s:sub(p, x - 1) p = y + 1 end end
-- Kotlin's lines(): CRLF, LF and CR end lines
function SM.lines(s) if s == "" then return newlist() end local o = newlist() s = s:gsub("\r\n?", "\n") for l in (s .. "\n"):gmatch("([^\n]*)\n") do o.n = o.n + 1 o[o.n] = l end if o.n > 0 and o[o.n] == "" and s:sub(-1) == "\n" then o[o.n] = nil o.n = o.n - 1 end return o end
function SM.substring(s, a, b) local n = clen(s) b = b == nil and n or b
  if not isint(a) or not isint(b) then fail("substring takes integer positions (start, end), not " .. kind(isint(a) and b or a)) end
  if a < 0 or b > n or a > b then fail("substring(" .. str(a) .. ", " .. str(b) .. ") is out of range (length " .. n .. ")") end return csub(s, a, b) end
-- the text before or after the first (or last) sep; without sep, the whole string, as in Kotlin
function SM.substringBefore(s, sep) plain(sep, "substringBefore") local x = s:find(sep, 1, true) return x and s:sub(1, x - 1) or s end
function SM.substringAfter(s, sep) plain(sep, "substringAfter") local _, y = s:find(sep, 1, true) return y and s:sub(y + 1) or s end
local function lastfind(s, sep) local x, y, p = nil, nil, 1 while true do local a, b = s:find(sep, p, true) if not a then return x, y end x, y, p = a, b, a + 1 end end
function SM.substringBeforeLast(s, sep) plain(sep, "substringBeforeLast") local x = lastfind(s, sep) return x and s:sub(1, x - 1) or s end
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
function M.spanargs(n, k) if k ~= 2 then fail(n .. " takes two arguments, the query and the new value, not " .. k .. (k == 1 and "; for null write " .. n .. "(q, null)" or "")) end end
function SM.yamlSet(s, ...) local k = select("#", ...) local q, v, o = ...
  if k == 3 and getmetatable(o) == M.NBOX then return M.ext("ddoc").yamlSet(s, q, v, o) end
  M.spanargs("yamlSet", k) return M.ext("ddoc").yamlSet(s, ...) end
function SM.tomlSet(s, ...) M.spanargs("tomlSet", select("#", ...)) return M.ext("ddoc").tomlSet(s, ...) end
function SM.jsonSet(s, ...) M.spanargs("jsonSet", select("#", ...)) return M.ext("ddoc").jsonSet(s, ...) end
function SM.toQuery(s) if s:find("${", 1, true) then M.pfail("sel", "toQuery: '${' in query text; a hole is bound only in a sel { … } block, and text made at run time is not pasted into a query") end return M.ext("dsel").new(s) end
function D.sel(text, ...) local h = {...} for i = 1, select("#", ...) do local _, v = M.unbox(h[i]) h[i] = v end return M.ext("dsel").new(text, h) end
function D.XmlNode(...) return M.ext("ddoc").XmlNode(...) end
function D.DateTime(...) return M.ext("ddoc").DateTime(...) end
-- s.md5(), s.sha1(), s.sha256(), s.sha512(): lower-case hex of the text's bytes (spec/16 §6.1; checksums, not passwords)
function SM.md5(s) return M.ext("dnet").hexof("md5", s, "md5") end
function SM.sha1(s) return M.ext("dnet").hexof("sha1", s, "sha1") end
function SM.sha256(s) return M.ext("dnet").hexof("sha256", s, "sha256") end
function SM.sha512(s) return M.ext("dnet").hexof("sha512", s, "sha512") end
function SM.substringAfterLast(s, sep) plain(sep, "substringAfterLast") local _, y = lastfind(s, sep) return y and s:sub(y + 1) or s end
-- s.toRegex() (Kotlin): a pattern from a value, compiled when it runs; the regex half comes from the level (M.regex)
function SM.toRegex(s) if not M.regex then fail("toRegex is not available here") end return M.regex(s) end
-- as in Kotlin: digits with an optional sign, nothing around them (no blanks, 0x, 1e3 or 3.0); toDouble takes blanks (Java's
-- parseDouble), decimals and exponents, not hex
local function intof(s) if not s:find("^[+-]?%d+$") then return nil end local n = tonumber(s) if mtype(n) == "integer" then return n end return nil end   -- Lua reads one past 64 bits as a Double
-- s.toInt(radix), s.toIntOrNull(radix), n.toString(radix) (spec/16 §6.2): Kotlin's, radix 2 to 36, digits and letters
-- in either case after an optional sign; no prefix (0x)
function NT.radixint(s, radix, what)
  if not isint(radix) or radix < 2 or radix > 36 then fail(what .. "(radix): the radix is 2 to 36, not " .. str(radix)) end
  local sign, digits = s:match("^([+-]?)(%w+)$")
  if not digits then return nil end
  -- kept negative, which reaches -2^63, the least integer; a wrap of n * radix or of the step after shows
  local n = 0
  for i = 1, #digits do local c = digits:byte(i) local d = c <= 57 and c - 48 or (c | 32) - 87
    if d < 0 or d >= radix then return nil end
    local m = n * radix if m // radix ~= n then return nil, true end
    n = m - d if n > m then return nil, true end end
  if sign == "-" then return n end if n == MININT then return nil, true end return -n end
function NT.radixstr(n, radix)
  if not isint(radix) or radix < 2 or radix > 36 then fail("toString(radix): the radix is 2 to 36, not " .. str(radix)) end
  if not isint(n) then fail("toString(radix) takes an Int, not " .. kind(n) .. (isnum(n) and " (" .. numstr(n) .. ")" or "")) end
  if n == 0 then return "0" end
  local neg, o = n < 0, {}
  -- a negative one gives its last digit first (fmod has the sign of n), so -2^63 needs no magnitude
  if neg then local d = -math.fmod(n, radix) o[1] = ("0123456789abcdefghijklmnopqrstuvwxyz"):sub(d + 1, d + 1) n = -((n + d) // radix) end
  while n > 0 do local d = n % radix o[#o + 1] = ("0123456789abcdefghijklmnopqrstuvwxyz"):sub(d + 1, d + 1) n = n // radix end
  return (neg and "-" or "") .. concat(o):reverse() end
function SM.toInt(s, radix) if radix ~= nil then local n, big = NT.radixint(s, radix, "toInt") if n then return n end
    fail("'" .. s .. "' is not " .. (big and "an integer in dialectsh's 64 bits" or "an integer in base " .. radix)) end
  local n = intof(s) if not n then fail("'" .. s .. "' is not an integer" .. (s:find("^[+-]?%d+$") and " in dialectsh's 64 bits (-9223372036854775808 to 9223372036854775807); for an approximate value s.toDouble()" or s:find("^%s*[+-]?%d+%s*$") and "; trim() it first" or s:find("^[+-]?%d+%.0*$") and "; toDouble().toInt() takes a decimal" or "")) end return n end
function SM.toIntOrNull(s, radix) if radix ~= nil then return (NT.radixint(s, radix, "toIntOrNull")) end return intof(s) end
-- the exact number a text writes: 12, -0.5, 1e-3, 2/3 (spec/10 "Numbers"); an error when it is none, or does not fit
function SM.toRational(s) local n = M.parse(s) if n then return n end
  local k, _, _, b = NT.text().shape(s)
  if k == "fraction" and not b:find("[1-9]") then fail("'" .. s .. "' is not a number: its denominator is 0") end
  if k == "fraction" then fail("'" .. s .. "' is too large for an exact fraction (dialectsh's numbers keep a numerator and a denominator of 64 bits each)") end
  fail("'" .. s .. "' is not " .. (M.parse((s:gsub("_", ""))) and "a number (no _ in text)" or M.numshape(s) and "a number that fits exactly in 64 bits; for an approximate value s.toDouble()" or "a number (12, -0.5, 1e-3 or 2/3)")) end
SM.toLong = SM.toInt
-- an integer's text becomes a float; a float keeps its sign (-0.0 + 0.0 would be 0.0), and "-0" is -0.0 as Java's
function NT.textdouble(t) local n = not t:find("^[+-]?0[xX]") and t:find("%d") and tonumber(t) if not n then return nil end
  if mtype(n) == "integer" then n = n + 0.0 if n == 0 and t:find("^%-") then n = -0.0 end end return n end
function SM.toDouble(s) local n = NT.textdouble(SM.trim(s)) if not n then fail("'" .. s .. "' is not a number") end return n end
function SM.toDoubleOrNull(s) return NT.textdouble(SM.trim(s)) end
function SM.isNotBlank(s) return not blank(s) end
local function times(k, n, base, what) if k > 0 and n > (MAXSTR - base) // k then room(MAXSTR + 1, what) end end   -- base + k * n, without overflow
SM["repeat"] = function(s, n) if not isint(n) or n < 0 then fail("repeat needs a count") end times(#s, n, 0, "repeat") return s:rep(n) end
local function pad(s, n, c, what) c = c == nil and " " or plain(c, what) if not isint(n) then fail(what .. " needs a length") end
  if c ~= " " and clen(c) ~= 1 then fail(what .. " pads with one character, not " .. clen(c)) end
  local k = clen(s) if k >= n then return "" end times(#c, n - k, #s, what) return c:rep(n - k) end
function SM.padStart(s, n, c) return pad(s, n, c, "padStart") .. s end
function SM.padEnd(s, n, c) return s .. pad(s, n, c, "padEnd") end
function SM.format(s, ...) local t, raw = table.pack(...), table.pack(...)   -- the text of dsh values; never a foreign __tostring
  for i = 1, t.n do local x = t[i] if not isnum(x) and type(x) ~= "string" then t[i] = str(x) end end
  do local k = 0   -- %-6s and %.3s count characters, as padStart does (Lua's count bytes: "Zoë" would be one short)
    local function group(d) local sg, i, r = d:match("^([+ -]?)(%d+)(.*)$")   -- Kotlin's ',' flag: 1,234,567.5
      return sg .. i:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "") .. r end
    local function signpad(d, flags, w)
      if flags:find("+", 1, true) and d:sub(1, 1) ~= "-" then d = "+" .. d elseif flags:find(" ", 1, true) and d:sub(1, 1) ~= "-" then d = " " .. d end
      if flags:find(",", 1, true) then d = group(d) end
      local gap = (tonumber(w) or 0) - #d
      if gap > 0 then if flags:find("-", 1, true) then d = d .. (" "):rep(gap) elseif flags:find("0", 1, true) then local sg = d:match("^[+ -]") or "" d = sg .. ("0"):rep(gap) .. d:sub(#sg + 1) else d = (" "):rep(gap) .. d end end
      return d end
    s = s:gsub("%%([-+ #0,]*)(%d*)(%.?%d*)([%a%%])", function(flags, w, p, c)
      if c == "%" then return nil end
      if c == "n" and flags == "" and w == "" and p == "" then return "\n" end   -- Java's line end
      k = k + 1
      local x = t[k]
      if c == "q" or c == "i" or c == "u" then fail("format: '%" .. c .. "' is not a directive (" .. (c == "q" and "Lua's quoting; for quoted text write x.toJson()" or "write %d") .. ")") end
      -- NaN and Infinity as dialectsh shows them, not C's -nan and inf; a width and '-' still apply
      if M.nonfinite(x) and c:find("[eEfFgGaAdxXo]") then t[k] = str(x) return "%" .. (flags:find("-", 1, true) and "-" or "") .. w .. "s" end
      if (c == "b" or c == "B") and flags:find("[^-]") then fail("format: %" .. c .. " takes only '-' and a width, not '" .. flags .. "'") end
      if c == "b" or c == "B" then local v = (raw[k] ~= nil and raw[k] ~= false) and "true" or "false"   -- Java's %b: null and false are false
        t[k] = c == "B" and v:upper() or v return "%" .. flags:gsub(",", "") .. w .. p .. "s" end
      if p ~= "" and (tonumber(p:sub(2)) or 0) > 100 and c:find("[diouxXeEfFgGaA]") then fail("format: the precision " .. p:sub(2) .. " is more than 100 places") end
      if flags:find(",", 1, true) and not ((c == "d" or c == "f" or c == "F") and isnum(x)) then
        fail("format: ',' groups the digits of a number for %d and %f, not " .. (isnum(x) and "%" .. c or kind(x))) end
      if c == "c" and type(x) == "string" then   -- a character is a one-character string (Kotlin's '%c'.format('a'))
        if clen(x) ~= 1 then fail("format: %c takes one character or a code point, not a string of " .. clen(x) .. " characters") end
        if p ~= "" or flags:find("[^-]") then fail("format: %c takes only '-' and a width") end
        local gap = (tonumber(w) or 0) - 1 if gap > 0 then x = flags:find("-", 1, true) and x .. (" "):rep(gap) or (" "):rep(gap) .. x end t[k] = x return "%s" end
      if type(x) == "string" and c:find("[diouxXeEfFgGaA]") then   -- Kotlin refuses; Lua would read "0x10" or " 7 " as a number
        if type(raw[k]) ~= "string" then fail("format: value " .. k .. " is " .. kind(raw[k]) .. "; %" .. c .. " needs a number") end
        fail("format: value " .. k .. " is a string; %" .. c .. " needs a number: convert it first (x.toInt(), x.toRational(), x.toDouble())") end
      if isnum(x) then   -- exact numbers by their value: never a packed rational's bits
        if c == "s" then t[k] = str(x) x = t[k]
        elseif israt(x) and c:find("[diouxXc]") then fail("format: value " .. k .. " (" .. numstr(x) .. ") is not a whole number, and %" .. c .. " needs one ('/' is exact in dialectsh script): for integer division write a.floorDiv(b), or round: x.roundToInt(), or %.0f")
        elseif c == "f" or c == "F" then   -- rounded as decimal(n), half up on the exact value or a Double's shortest decimal, as Kotlin
          local d = (isexact(x) or (x == x and x ~= math.huge and x ~= -math.huge)) and dectext(x, tonumber(p:sub(2)) or 6)
          if d and isexact(x) and d:sub(1, 1) ~= "-" and ncmp(x, 0) < 0 then d = "-" .. d end   -- -0.001 is -0.00, as Java
          if not d then if flags:find(",", 1, true) then fail("format: ',' needs a finite number") end return nil end
          if flags:find("#", 1, true) and not d:find(".", 1, true) then d = d .. "." end
          t[k] = signpad(d, flags, w) return "%s"
        elseif c == "c" then   -- a code point, written as UTF-8 (Java's %c), not Lua's one byte
          if not isint(x) or x < 0 or x > 0x10FFFF or (x >= 0xD800 and x <= 0xDFFF) then fail("format: %c needs a Unicode code point (0 to 0x10FFFF, not a surrogate), not " .. numstr(x)) end
          if p ~= "" or flags:find("[^-]") then fail("format: %c takes only '-' and a width") end
          local ch, gap = utf8.char(x), (tonumber(w) or 0) - 1
          if gap > 0 then ch = flags:find("-", 1, true) and ch .. (" "):rep(gap) or (" "):rep(gap) .. ch end t[k] = ch return "%s"
        elseif c == "d" and flags:find(",", 1, true) then
          if p ~= "" then fail("format: %d takes no precision (" .. p .. ") with ','") end
          if mtype(x) == "float" and x == math.floor(x) and x >= -2.0 ^ 63 and x < 2.0 ^ 63 then x = math.tointeger(x) end   -- as %d takes a whole Double
          if not isint(x) then fail("format: value " .. k .. " is not a whole number, and its directive needs one: x.roundToInt(), or %.0f to round") end
          t[k] = signpad(string.format("%d", x), flags, w) return "%s"
        elseif isexact(x) and c:find("[eEgG]") then   -- the exact value, half up as %f (not the nearest Double's digits)
          local d = NT.sci(x, c:lower(), tonumber(p:sub(2)) or 6, flags:find("#", 1, true))
          if c == "E" or c == "G" then d = d:upper() end
          t[k] = signpad(d, flags, w) return "%s"
        elseif israt(x) then t[k] = todouble(x) return nil
        else return nil end end
      if c ~= "s" or (w == "" and p == "") or type(x) ~= "string" or not x:find("[\128-\255]") then return nil end
      if p ~= "" then local n = tonumber(p:sub(2)) or 0 x = csub(x, 0, math.min(n, clen(x))) end
      local gap = (tonumber(w) or 0) - clen(x) if gap > 0 then x = flags:find("-", 1, true) and x .. (" "):rep(gap) or (" "):rep(gap) .. x end
      t[k] = x return "%s" end)
    if s:find("%%%d+%$") then fail("format: positional directives (%1$s) are not supported; give the values in order") end
    if t.n > k then fail("format: " .. t.n .. " values for " .. k .. " directive" .. (k == 1 and "" or "s") .. "; the rest would be dropped") end end
  local ok, r = pcall(fmt, s, table.unpack(t, 1, t.n))
  if not ok then r = tostring(r)   -- Lua's text, said in dsh words
    local k, why = r:match("#(%d+) to '[^']*' %((.-)%)") k = k and tonumber(k) - 1
    local want, got = (why or ""):match("^(%a+) expected, got (%a+)")
    if want then fail("format: value " .. k .. " is " .. (got == "string" and "a string" or got == "no" and "missing" or got) .. "; its directive needs a " .. want) end
    if why == "no value" then fail("format: value " .. k .. " is missing (more directives than values)") end
    if why and why:find("no integer representation", 1, true) then fail("format: value " .. k .. " is not a whole number, and its directive needs one: x.roundToInt(), or %.0f to round") end
    local d = r:match("invalid conversion '([^']*)'") if d then fail("format: '" .. d .. "' is not a directive (%s %d %f %x %5.2f %,d …; %% for a percent sign)"
      .. (d:find("%$") and "; values go in order: positional %1$s is not supported" or d:find("v$") and "; %s shows any value" or d:find("T$") and "; for a value's kind test x is String, x is Int …" or "")) end
    fail("format: " .. (why or r)) end
  room(#r, "format") return r end
-- JSON: v.toJson(), s.parseJson()
local JT
local function jkind(v)
  local t, m = type(v), getmetatable(v)
  if v == nil then return "null" elseif t == "boolean" then return "bool" elseif t == "string" then return "string" end
  if t == "number" or getmetatable(v) == BOX then
    if mtype(v) == "float" and v == v and v ~= math.huge and v ~= -math.huge then return "raw", numstr(v) end   -- the text dsh shows: the shortest that reads back
    if not israt(v) then return "number" end
    if not M.finite(v) then error({m = numstr(v) .. " has no decimal form; round it: x.decimal(n), or x.toDouble()"}, 0) end return "raw", numstr(v) end
  if m == LIST and v.dup and v.n > 0 then error({m = M.dupcol(v.dup, "toJson()")}, 0) end
  if m == LIST or m == RANGE then local l = tolist(v) return "list", l.n, function(i) return l[i] end end
  if m == MAP then local ks, orig = {}, {}
    for i, k in ipairs(v.k) do local t = k if isnum(k) then if israt(k) and not M.finite(k) then error({m = "the key " .. numstr(k) .. " has no decimal form; round it: x.decimal(n)"}, 0) end t = str(k)
      elseif type(k) ~= "string" then t = str(k) end
      if orig[t] ~= nil then error({m = "two keys become the JSON name \"" .. t .. "\" (" .. kind(orig[t]) .. " and " .. kind(k) .. "); a JSON object's names are text"}, 0) end
      ks[i] = t orig[t] = k end
    return "map", ks, function(t) return v.v[orig[t]] end end
  if m == THROWN then return jkind(v.value) end
  if m ~= nil and OBJ[m] and OBJ[m].jtext then return "raw", JT.quote(OBJ[m].jtext(v)) end
  fail(kind(v) .. " cannot be JSON" .. (m ~= nil and OBJ[m] and OBJ[m].json or "")) end
-- toJson(indent = n) (spec/16 §6.4): 0 to 8 spaces, Python's json.dumps(indent=n) layout
local function tojson(v, indent) JT = JT or host.json()
  if indent ~= nil and (not isint(indent) or indent < 0 or indent > 8) then fail("toJson: indent is 0 to 8 spaces, not " .. str(indent)) end
  local ok, s if indent ~= nil then ok, s = pcall(JT.encodei, v, jkind, indent, MAXSTR) else ok, s = pcall(JT.encode, v, jkind, MAXSTR) end
  if not ok then fail("toJson: " .. tostring(type(s) == "table" and s.m or s)) end return s end
-- an integer past dsh's 64 bits is an
-- error (as a literal is): as a Double it would be rounded, and two ids would be equal
-- a JSON number with a point or an exponent is the exact number its decimal text says, as a literal is (0.1 from JSON
-- equals the literal 0.1); one whose exact value does not fit is a Double only when the Double says the same digits
-- (1e300) or the Double is that whole number, else an error: it would be rounded; -0.0 stays the Double, for its sign
function M.dnorm(s) local ip, fr, ex = s:match("^[+-]?(%d*)%.?(%d*)[eE]?([+-]?%d*)") local d, e = ip .. fr, (tonumber(ex) or 0) - #fr
  -- (the trailing zeros counted from the end once: "^(.-)0*$" retries every run of zeros inside the digits)
  local z = d:match("^0*(.-)$") local n = 0 while z:byte(#z - n) == 48 do n = n + 1 end
  if n == #z then return "0", 0 end return z:sub(1, #z - n), e + n end
local function jnum(n) if n:find("[.eE]") then local x = M.parse(n) if x and not (x == 0 and n:byte() == 45) then return x end local d = tonumber(n)
    if d == math.huge or d == -math.huge then return nil, "the number " .. n .. " is past the range of a Double (about 1.8e308); it would be Infinity" end
    local a, b = M.dnorm(n) if #a <= 17 and (d ~= 0 or a == "0") then return d end local c, e = M.dnorm(NT.shortest(d))
    if a ~= c or b ~= e then local f, g = M.dnorm(string.format("%.0f", d)) if a == f and b == g then return d end return nil, "the number " .. n .. " cannot be kept exactly (dialectsh's numbers keep a numerator and a denominator of 64 bits each, a Double about 17 digits); as a Double it would be rounded to " .. numstr(d) .. "; quote it in the document to keep it as a string, or round it where the document is made" end
    return d end
  local i = tonumber(n) if mtype(i) == "integer" then return i end
  return nil, M.bigint(n, "json") end
-- one wording for an integer of a document (JSON, YAML, TOML) past dsh's 64 bits; only the advice at the end is the
-- format's own (parked codec bug 5: the YAML error carried the JSON hint, TOML said only "integer out of range")
function M.bigint(n, fmt)
  local s = "the integer " .. n .. " does not fit in dialectsh's integers (64 bits, -9223372036854775808 to 9223372036854775807); as a Double it would be rounded"
  if fmt == "json" then return s .. [[. Best quote the id where the JSON is made; or quote it first: s.replace(re { ([:\[,]\s*)(-?\d{19,})(?=\s*[,\]}]) }) { it.groups[1] + "\"" + it.groups[2] + "\"" }]] end
  return s .. "; quote it in the " .. (fmt == "toml" and "TOML" or "YAML") .. " text to keep it as a string" end
M.jnum = jnum
local MK = {num = jnum, list = function() return newlist() end, push = function(l, v) l.n = l.n + 1 l[l.n] = v end, map = function() local m = newmap() m.data = true return m end, put = function(m, k, v) put(m, k, v) end, null = nil}
-- bad input to a parser is a ParseFailure record (spec/16 §1): an Error with kind "parse" and its format, raised where
-- the parser finds it; other failures (memory, a bad argument) stay what they are
-- ParseFailure: format, docLine and docColumn (the place in the document, 1-based, null when unknown; the readers'
-- messages start "name: line L[, column C]: "), and path (the file, from f.readJson() and the other File readers)
function M.pfail(format, text, dline, dcol)
  local _, e = pcall(fail, text)
  if type(e) ~= "string" then error(e, 0) end
  if not dline then local l, c = text:match("^[%w]+: line (%d+), column (%d+):") dline, dcol = l or text:match("^[%w]+: line (%d+):"), c end
  local r = M.errval(e, "parse") r.cls = "ParseFailure" put(r, "format", format)
  put(r, "docLine", dline and math.tointeger(tonumber(dline))) put(r, "docColumn", dcol and math.tointeger(tonumber(dcol))) put(r, "path", nil)
  error(setmetatable({value = r}, THROWN), 0) end
-- JSON Lines: one value per line (LF or CRLF), a last line end optional; an empty line is an error, as a value is missing
-- (empty lines at the end of the text are not values: an editor's last newline)
function SM.parseJsonLines(s) JT = JT or host.json() local o, ln = newlist(), 0 if s:sub(1, 3) == "\239\187\191" then s = s:sub(4) end
  s = s:gsub("[\r\n][%s]*$", "\n")
  if s == "" or s == "\n" then return o end
  for l in (s:sub(-1) == "\n" and s or s .. "\n"):gmatch("([^\n]*)\n") do ln = ln + 1 if l:sub(-1) == "\r" then l = l:sub(1, -2) end
    if l:find("^%s*$") then M.pfail("jsonl", "parseJsonLines: line " .. ln .. " is empty; JSON Lines has one value on each line") end
    local ok, v = pcall(JT.decode, l, MK)
    if not ok then if type(v) == "table" and v.pos then M.pfail("jsonl", "parseJsonLines: line " .. ln .. ", column " .. v.pos .. ": " .. tostring(v.m)) end
      fail("parseJsonLines: " .. tostring(type(v) == "table" and v.m or v)) end
    o.n = o.n + 1 o[o.n] = v end
  return o end
function LM.toYaml(l, ...) return M.ext("ddoc").toYaml(l, ...) end
function LM.toYamlAll(l, ...) return M.ext("ddoc").toYamlAll(l, ...) end
function MMETH.toYaml(m, ...) return M.ext("ddoc").toYaml(m, ...) end
function MMETH.toToml(m, ...) return M.ext("ddoc").toToml(m, ...) end
function MMETH.toIni(m) return M.ext("ddoc").toIni(m) end
function LM.toJsonLines(l) local o, size = {}, 0 for i = 1, l.n do local t = tojson(l[i]) size = size + #t + 1 room(size, "toJsonLines") o[i] = t end
  if l.n == 0 then return "" end return concat(o, "\n") .. "\n" end
function SM.parseJson(s) JT = JT or host.json() if s:sub(1, 3) == "\239\187\191" then s = s:sub(4) end local ok, v = pcall(JT.decode, s, MK)
  if not ok then
    if type(v) == "table" and v.pos then local pre = s:sub(1, v.pos - 1) local _, nl = pre:gsub("\n", "")
      M.pfail("json", "parseJson: line " .. (nl + 1) .. ", column " .. (#pre - (pre:match(".*\n()") or 1) + 2) .. ": " .. tostring(v.m)) end
    fail("parseJson: " .. tostring(type(v) == "table" and v.m or v)) end return v end
-- how many arguments each method takes, read from its definition in this file: a call with more is an error, not a
-- quiet drop (Kotlin's add(i, x) once lost x). A method with ... takes any number; an alias takes its original's
-- CSV: RFC 4180, strict, the same at both levels. s.parseCsv(sep?) gives
-- rows keyed by the header (strict like SQL rows: a misspelled column is an error), s.parseCsvRows(sep?) lists of
-- fields; values stay text. l.toCsv(sep?) writes maps (header from the first) or lists, quoting where needed, LF ends.
-- the separator is given as it is, ";", or by name, sep = ";" (spec/10)
local function csvsep(sep, what)
  if getmetatable(sep) == M.NBOX then sep = sep.sep end
  if sep == nil then return "," end
  if type(sep) ~= "string" or #sep ~= 1 or sep:byte() > 127 or sep == '"' or sep == "\r" or sep == "\n" then fail(what .. ": the separator is one ASCII character, not a quote or a line end, like \";\"") end
  return sep end
-- -> records (arrays of fields), the line each starts on; its failures are bad input (ParseFailure)
local function csvrecords(s, sep, what)
  local function fail(t) M.pfail("csv", t) end
  if s:sub(1, 3) == "\239\187\191" then s = s:sub(4) end   -- a UTF-8 BOM (Excel)
  local e = s:find("[\r\n]*$") local tail = s:sub(e)   -- blank lines at the end are dropped (an export's), as the table readers do
  if tail:find("\n.*\n") and not tail:gsub("\r\n", ""):find("\r") then s = s:sub(1, e - 1) .. "\n" end
  if s == "\n" or s == "\r\n" then s = "" end    -- one final line end is dropped, also when it is all there is
  local recs, at, n = newlist(), {}, #s
  if n == 0 then return recs, at end
  local stop = "[" .. sep:gsub("%p", "%%%0") .. "\r\n]"
  local p, line, rec, recline, quoted = 1, 1, newlist(), 1, false
  while true do
    local field
    if s:byte(p) == 34 then                       -- a quoted field: "" is a quote; line ends inside are text
      local buf, q, first = {}, p + 1, line
      while true do local a = s:find('"', q, true)
        if not a then fail(what .. ": the quoted field that starts on line " .. first .. " has no closing quote") end
        buf[#buf + 1] = s:sub(q, a - 1)
        if s:byte(a + 1) == 34 then buf[#buf + 1] = '"' q = a + 2 else p = a + 1 break end end
      quoted = true
      field = concat(buf) local _, nl = field:gsub("\n", "") line = line + nl
      local c = s:sub(p, p)
      if c ~= sep and c ~= "\n" and c ~= "\r" and c ~= "" then fail(what .. ": line " .. line .. ": text after a closing quote; a quote inside a quoted field is doubled: \"\"") end
    else
      local a = s:find(stop, p) or n + 1
      field = s:sub(p, a - 1) p = a
      if field:find('"', 1, true) then fail(what .. ": line " .. line .. ": a quote inside an unquoted field (" .. field .. "); quote the field and double the quote: \"5\"\" disk\"") end
    end
    rec.n = rec.n + 1 rec[rec.n] = field
    local c = s:sub(p, p)
    if c == sep then p = p + 1
    else
      if c == "\r" then if s:byte(p + 1) ~= 10 then fail(what .. ": line " .. line .. ": a CR that is not followed by LF") end p = p + 2
      elseif c == "\n" then p = p + 1 end
      if rec.n == 1 and field == "" and not quoted then   -- a blank line is no row (a row of one empty field is written "")
        fail(what .. ": line " .. recline .. " is blank; a row with one empty field is written \"\"") end
      recs.n = recs.n + 1 recs[recs.n], at[recs.n] = rec, recline
      line = line + 1 rec, recline, quoted = newlist(), line, false
      if p > n then break end
    end
  end
  return recs, at end
function SM.parseCsvRows(s, sep) sep = csvsep(sep, "parseCsvRows")
  return (csvrecords(s, sep, "parseCsvRows")) end   -- built as lists: no copy
function SM.parseCsv(s, sep) sep = csvsep(sep, "parseCsv")
  local recs, at = csvrecords(s, sep, "parseCsv") local o = newlist()
  local h = recs[1] if not h then return o end
  local seen = {}
  for j, name in ipairs(h) do
    if name == "" then M.pfail("csv", "parseCsv: header column " .. j .. " has no name; for a file without a header use parseCsvRows()") end
    if seen[name] then M.pfail("csv", "parseCsv: the header names '" .. name .. "' twice (columns " .. seen[name] .. " and " .. j .. "); parseCsvRows() reads it by position") end
    seen[name] = j end
  for i = 2, #recs do local r = recs[i]
    if #r ~= #h then M.pfail("csv", "parseCsv: line " .. at[i] .. " has " .. #r .. " field" .. (#r == 1 and "" or "s") .. ", the header " .. #h .. "") end
    local m = newmap() for j, name in ipairs(h) do put(m, name, r[j]) end m.cols = true
    o.n = o.n + 1 o[o.n] = m end
  return o end
local function csvfield(v, sep)
  local t
  if v == nil then return ""
  elseif type(v) == "string" then t = v
  elseif type(v) == "boolean" then t = tostring(v)
  elseif isnum(v) then t = numstr(v) if mtype(v) == "float" and (v ~= v or v == math.huge or v == -math.huge) then fail("toCsv: " .. t .. " is not a number a reader can take") end
    if t:find("/", 1, true) then fail("toCsv: " .. t .. " has no decimal form; round it: x.decimal(n), or x.toDouble()") end
  else fail("toCsv: a field is text, a number, a Boolean or null, not " .. kind(v) .. (getmetatable(v) == LIST and "; join it first: joinToString(\" \")" or "")) end
  if t:find('[' .. sep:gsub("%p", "%%%0") .. '"\r\n]') or t:sub(1, 3) == "\239\187\191" then t = '"' .. t:gsub('"', '""') .. '"' end   -- a leading BOM unquoted would be read as the file's
  return t end
function LM.toCsv(l, sep) sep = csvsep(sep, "toCsv")
  local out, size, keys = {}, 0, nil
  local function line(fields) local t = concat(fields, sep) .. "\n" size = size + #t room(size, "toCsv") out[#out + 1] = t end
  for i = 1, l.n do local x = l[i]
    if getmetatable(x) == MAP then
      if i == 1 then keys = x.k local h = {}
        if #keys == 0 then fail("toCsv: element 1 has no keys; a row with no fields cannot be read back") end
        for j, k in ipairs(keys) do if type(k) ~= "string" then fail("toCsv: a header name is text, not " .. kind(k) .. " (" .. str(k) .. "); a header is read back as text") end h[j] = csvfield(k, sep) end line(h)
      elseif not keys then fail("toCsv: element " .. i .. " is a map, the first a list; all rows are maps or all are lists") end
      if #x.k ~= #keys then fail("toCsv: element " .. i .. " has other keys than the first (" .. #x.k .. " for " .. #keys .. ")") end
      local f = {} for j, k in ipairs(keys) do if x.i[k] == nil then fail("toCsv: element " .. i .. " has no key '" .. str(k) .. "' (the header comes from the first)") end f[j] = csvfield(x.v[k], sep) end
      if #f == 1 and f[1] == "" then f[1] = '""' end line(f)
    elseif getmetatable(x) == LIST then
      if keys then fail("toCsv: element " .. i .. " is a list, the first a map; all rows are maps or all are lists") end
      if x.n == 0 then fail("toCsv: element " .. i .. " has no fields; a row with no fields cannot be read back") end
      if i > 1 and x.n ~= l[1].n then fail("toCsv: element " .. i .. " has " .. x.n .. " field" .. (x.n == 1 and "" or "s") .. ", the first " .. l[1].n .. "; rows of one file have one length") end
      local f = {} for j = 1, x.n do f[j] = csvfield(x[j], sep) end if x.n == 1 and f[1] == "" then f[1] = '""' end line(f)
    else fail("toCsv: each element is a row, a map or a list, not " .. kind(x)) end end
  return concat(out) end
-- members of numbers: exact stays exact; toDouble() is the one way to a Double
local function nfail(n, x, want) fail(n .. " needs " .. want .. ", not " .. kind(x) .. (isnum(x) and " (" .. numstr(x) .. ")" or "")) end
function NUMM.toInt(x)                          -- toward zero, as Kotlin's toInt()
  if mtype(x) == "float" then if x ~= x then fail("NaN has no integer value") end return int64(x >= 0 and math.floor(x) or math.ceil(x), "toInt") end
  if mtype(x) == "integer" then return x end local neg, p, q = parts(x) return neg and -(p // q) or p // q end
NUMM.toLong = NUMM.toInt
function NUMM.toDouble(x) return todouble(x) end
-- roundToInt(): half up, as Kotlin's roundToInt(): 2.5 is 3, -2.5 is -2. With a mode (spec/16 §6.2) as decimal(0, mode)
function NUMM.roundToInt(x, mode)
  if mode ~= nil then NT.mode(mode, "roundToInt") return NT.roundmode(x, mode) end
  if mtype(x) == "float" then if x ~= x then fail("NaN has no integer value") end local f = math.floor(x) return int64(x - f >= 0.5 and f + 1 or f, "roundToInt") end   -- x - f is exact: no double rounding (2^52 + 1)
  if mtype(x) == "integer" then return x end
  local neg, p, q = parts(x)                    -- floor(x + 1/2), in wide numbers: p and q may have 63 bits
  if not neg then local r = bint(bdiv(bdiv(badd(bmul(big(p), {2}), big(q)), 2), q))
    if not r then numover("roundToInt", 0) end return r end   -- (2^63 - 1)/2 rounds to 2^62: no overflow in fact
  if p <= q // 2 then return 0 end              -- -1/2 <= x < 0
  local A = bsub(bmul(big(p), {2}), big(q))     -- -ceil((2p - q) / 2q), with 2p > q
  return -bint((bdiv((bdiv(badd(A, bsub(bmul(big(q), {2}), {1})), 2)), q))) end
NUMM.roundToLong = NUMM.roundToInt
function NT.roundmode(x, mode)
  if mtype(x) == "float" then
    if x ~= x or x == math.huge or x == -math.huge then fail(numstr(x) .. " has no integer value") end
    local f = math.floor(x) local r = x - f local up
    if r == 0 then up = false elseif mode == "floor" then up = false elseif mode == "ceiling" then up = true
    elseif mode == "down" then up = x < 0 elseif mode == "up" then up = x > 0
    else
      -- the half modes look at the magnitude, whose fraction is exact (x - floor(x) of a negative x may round to 0.5)
      local a = math.abs(x) local fa = math.floor(a) local ra = a - fa
      local m = (ra > 0.5 or (ra == 0.5 and (mode == "half-up" or fa % 2 == 1))) and fa + 1 or fa
      return int64(x < 0 and -m or m, "roundToInt") end
    return int64(up and f + 1 or f, "roundToInt") end
  if isint(x) then return x end
  local neg, W = NT.decround(x, 0, mode) local w = bint(W)
  if not w then numover("roundToInt", 0) end
  return neg and -w or w end
function NUMM.floorDiv(x, y) return D.floordiv(x, y) end
function NUMM.mod(x, y) return D.fmod(x, y) end
-- dates and times: a time is a number of seconds since 1970 UTC, exact;
-- its text is ISO 8601. The calendar is computed here (proleptic Gregorian, years 1 to 9999), the same at both levels;
-- the host gives only now() (M.hostwall) and the local offset at a time (M.hostlocaloff: the zone's rule for that date)
local function daysof(y, m, d)                   -- days from 1970-01-01 (H. Hinnant's days_from_civil)
  y = m <= 2 and y - 1 or y
  local era = y // 400 local yoe = y - era * 400
  local doy = (153 * (m + (m > 2 and -3 or 9)) + 2) // 5 + d - 1
  return era * 146097 + yoe * 365 + yoe // 4 - yoe // 100 + doy - 719468 end
local function civil(z)                           -- the inverse: year, month, day
  z = z + 719468 local era = z // 146097 local doe = z - era * 146097
  local yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
  local doy = doe - (365 * yoe + yoe // 4 - yoe // 100) local mp = (5 * doy + 2) // 153
  local d, m = doy - (153 * mp + 2) // 5 + 1, mp < 10 and mp + 3 or mp - 9
  return yoe + era * 400 + (m <= 2 and 1 or 0), m, d end
local function leap(y) return y % 4 == 0 and (y % 100 ~= 0 or y % 400 == 0) end
local MDAYS = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31}
local TMIN, TMAX = daysof(1, 1, 1) * 86400, daysof(10000, 1, 1) * 86400 - 1
local offsetof
do
local ISOWAY = "write ISO 8601: 2026-11-29T10:15:00Z, or with its offset: 2026-11-29T10:15:00+01:00"
-- a zone of text: Z, ±hh:mm, ±hh:mm:ss (an old local mean time); colon = false for strftime's %z (±hhmm) -> seconds | nil, why
function offsetof(zone, colon)
  if zone == "Z" then return 0 end
  local sg, oh, om, os_
  if colon == false then sg, oh, om = zone:match("^([+-])(%d%d)(%d%d)$") else
    sg, oh, om = zone:match("^([+-])(%d%d):(%d%d)$") if not sg then sg, oh, om, os_ = zone:match("^([+-])(%d%d):(%d%d):(%d%d)$") end end
  if not sg then return nil, "has the zone '" .. zone .. "'; a zone is " .. (colon == false and "Z or ±hhmm here (%z; %:z reads ±hh:mm)" or "Z or ±hh:mm (±hh:mm:ss for an old local mean time)") end
  oh, om, os_ = math.tointeger(tonumber(oh)), math.tointeger(tonumber(om)), math.tointeger(tonumber(os_ or "0"))
  if om > 59 or os_ > 59 then return nil, "has the offset " .. zone .. ": minutes and seconds go to 59" end
  local off = oh * 3600 + om * 60 + os_ if off > 18 * 3600 then return nil, "has the offset " .. zone .. ", past ±18:00" end
  return sg == "-" and -off or off end
-- the wall-clock seconds of a date and a time (no zone), checked; frac: the digits after the point, or ""
local function wallof(Y, Mo, Dd, h, mi, sec, frac, bad)
  if frac == "." or #frac > 10 then bad("has a fraction of a second of " .. (#frac - 1) .. " digits (1 to 9)") end
  if Y < 1 or Mo < 1 or Mo > 12 or Dd < 1 or Dd > (Mo == 2 and leap(Y) and 29 or MDAYS[Mo]) then bad("is not a date of the calendar") end
  if h > 23 or mi > 59 or sec > 59 then bad("is not a time of day (00:00:00 to 23:59:59; POSIX time has no leap second)") end
  local f = 0 if frac ~= "" then f = D.div(math.tointeger(tonumber(frac:sub(2))), math.tointeger(tonumber("1" .. ("0"):rep(#frac - 1)))) end
  return daysof(Y, Mo, Dd) * 86400 + h * 3600 + mi * 60 + sec, f end
local function finish(t, f, bad, how)
  if t < TMIN or t > TMAX then bad("is outside the years 1 to 9999" .. how) end
  if f ~= 0 then t = D.add(t, f) end return t end
local function num(x) return math.tointeger(tonumber(x)) end
-- strftime's fields read back (s.toEpoch(pattern), s.toEpochLocal(pattern)): every field must match, nothing is guessed
local MONTHNO = {} local DAYNO = {}
local MNAMES = {"January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"}
local DNAMES = {"Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"}
for i, n in ipairs(MNAMES) do MONTHNO[n:lower()] = i MONTHNO[n:sub(1, 3):lower()] = i end
for i, n in ipairs(DNAMES) do DAYNO[n:lower()] = i DAYNO[n:sub(1, 3):lower()] = i end
local PFIELDS = "%Y %m %d %e %H %M %S %N %F %T %b %B %a %A %z %:z %%"
-- a pattern is checked on its own first (so a refusal does not depend on the text), then matched
local KEYOF = {Y = "Y", m = "m", b = "m", B = "m", d = "d", e = "d", H = "H", M = "M", S = "S", N = "N", a = "w", A = "w", z = "off", [":z"] = "off"}
local PARTNAME = {Y = "year", m = "month", d = "day", H = "hour", M = "minute", S = "second", N = "fraction", w = "weekday", off = "zone"}
local function patof(pat, what)
  if type(pat) ~= "string" then fail(what .. " takes a pattern string, like \"%d/%b/%Y:%H:%M:%S %z\"") end
  if not pat:find("%", 1, true) then fail(what .. ": the pattern \"" .. pat .. "\" has no % field; the fields are strftime's: " .. PFIELDS .. " (\"%Y-%m-%d\", not \"yyyy-MM-dd\")") end
  local toks, from, i = {}, {}, 1
  local function field(f, src) local k = KEYOF[f]
    if from[k] then fail(what .. ": the pattern \"" .. pat .. "\" gives the " .. PARTNAME[k] .. " twice: %" .. from[k] .. " and %" .. src) end
    from[k] = src toks[#toks + 1] = {f = f} end
  while i <= #pat do
    local c = pat:sub(i, i)
    if c ~= "%" then toks[#toks + 1] = {lit = c} i = i + 1
    else
      local f = pat:sub(i + 1, i + 1) if f == ":" then f = pat:sub(i + 1, i + 2) end i = i + 1 + #f
      if f == "F" then field("Y", "F (%Y)") toks[#toks + 1] = {lit = "-"} field("m", "F (%m)") toks[#toks + 1] = {lit = "-"} field("d", "F (%d)")
      elseif f == "T" then field("H", "T (%H)") toks[#toks + 1] = {lit = ":"} field("M", "T (%M)") toks[#toks + 1] = {lit = ":"} field("S", "T (%S)")
      elseif KEYOF[f] then field(f, f)
      elseif f == "%" then toks[#toks + 1] = {lit = "%"}
      elseif f == "y" then fail(what .. ": '%y' would guess the century; the text needs a four-digit year (%Y)")
      elseif f == "Z" then fail(what .. ": '%Z' (a zone's abbreviation) is not read: abbreviations are ambiguous (CST); the text needs an offset (%z, %:z)")
      elseif f == "I" or f == "p" then fail(what .. ": '%" .. f .. "' (12-hour clock) is not read; for 01:30 PM take the hour with a regex and add 12")
      else fail(what .. ": '%" .. f .. "' is not a field to read; the fields are " .. PFIELDS) end end end
  if not (from.Y and from.m and from.d) then fail(what .. ": the pattern \"" .. pat .. "\" lacks the " .. (not from.Y and "year (%Y)" or not from.m and "month (%m, %b)" or "day (%d, %e)") .. "; dialectsh does not guess it") end
  if not (from.H and from.M) then fail(what .. ": the pattern \"" .. pat .. "\" lacks the " .. (not from.H and "hour (%H)" or "minute (%M)") .. "; for a date alone add the time: (s + \" 00:00\")." .. what .. "(\"" .. pat .. " %H:%M\")") end
  if from.N and not from.S then fail(what .. ": '%N' (the fraction) goes after the seconds (%S.%N)") end
  return toks, from.off ~= nil end
local function strp(s, pat, toks, bad)
  local v, p = {}, 1
  local function at() return utf8.len(s:sub(1, p - 1)) or p - 1 end
  local TWO = {d = "; %d reads two digits, %e one or two", m = "; %m reads two digits", H = "; %H reads two digits"}
  local function take(re, f) local x = s:match("^" .. re, p) if not x then bad("does not match the pattern \"" .. pat .. "\" at '%" .. f .. "' (character " .. at() + 1 .. ")" .. (TWO[f] or "")) end p = p + #x return x end
  for _, t in ipairs(toks) do local f = t.f
    if t.lit then if s:sub(p, p) ~= t.lit then bad("does not match the pattern \"" .. pat .. "\" at character " .. at() + 1 .. " (the pattern has '" .. t.lit .. "')") end p = p + 1
    elseif f == "Y" then v.Y = num(take("%d%d%d%d", f))
    elseif f == "m" or f == "d" or f == "H" or f == "M" or f == "S" then v[f] = num(take("%d%d", f))
    elseif f == "e" then v.d = num((take(" ?%d%d?", f):gsub(" ", "")))
    elseif f == "N" then v.N = "." .. take("%d+", f)
    elseif f == "b" or f == "B" then local x = take("%a+", f) local m = MONTHNO[x:lower()]
      if not m or (f == "b" and #x ~= 3) or (f == "B" and x:lower() ~= MNAMES[m]:lower()) then bad("has the month '" .. x .. "'; %" .. f .. " reads " .. (f == "b" and "Jan to Dec (%B the full name)" or "January to December (%b the three letters)")) end v.m = m
    elseif f == "a" or f == "A" then local x = take("%a+", f) local w = DAYNO[x:lower()]
      if not w or (f == "a" and #x ~= 3) or (f == "A" and x:lower() ~= DNAMES[w]:lower()) then bad("has the weekday '" .. x .. "'; %" .. f .. " reads " .. (f == "a" and "Mon to Sun (%A the full name)" or "Monday to Sunday (%a the three letters)")) end v.w = w
    elseif f == "z" or f == ":z" then local x = take("[Z+-][%d:]*", f) local o, why = offsetof(x, f == ":z") if not o then bad(why) end v.off = o end end
  if p <= #s then bad("has more after the pattern \"" .. pat .. "\": '" .. s:sub(p) .. "'") end
  local t, f = wallof(v.Y, v.m, v.d, v.H, v.M, v.S or 0, v.N or "", bad)
  if v.w and v.w ~= (t // 86400 + 4) % 7 + 1 then bad("says " .. DNAMES[v.w] .. ", but that date is a " .. DNAMES[(t // 86400 + 4) % 7 + 1]) end
  return t, f, v.off end
-- the local wall time -> seconds: the offsets the zone had around it, each candidate checked (a DST gap has none, a
-- repeated hour two: then pick names one)
local function fromlocal(w, s, what, pick, pat)
  local seen, cands = {}, {}
  local function off(x) return M.hostlocaloff(math.max(TMIN, math.min(TMAX, x))) end   -- the probes stay in the years 1 to 9999
  for _, d in ipairs({-86400, 0, 86400}) do local o = off(w + d)
    if not seen[o] then seen[o] = true local c = w - o if c >= TMIN and c <= TMAX and off(c) == o then cands[#cands + 1] = {c, o} end end end
  table.sort(cands, function(a, b) return a[1] < b[1] end)
  local function ot(o) local a = math.abs(o) return string.format("%s%02d:%02d", o < 0 and "-" or "+", a // 3600, a // 60 % 60) end
  if #cands == 0 then local a, b = off(w - 86400), off(w + 86400)
    if a == b then fail(what .. ": \"" .. s .. "\" is outside the years 1 to 9999 in UTC") end
    fail(what .. ": \"" .. s .. "\" does not exist in the local zone: the clocks went from " .. ot(a) .. " to " .. ot(b) .. " that day, skipping it; if the text has an offset, read it with toEpoch (" .. ot(a) .. " or " .. ot(b) .. ")") end
  if #cands > 1 then
    if pick == "earlier" then return cands[1][1] elseif pick == "later" then return cands[#cands][1] end
    fail(what .. ": \"" .. s .. "\" happened twice in the local zone (at " .. ot(cands[1][2]) .. ", then at " .. ot(cands[#cands][2]) .. "); say which: " .. (pat and "toEpochLocal(\"" .. pat .. "\", \"earlier\") or (\"" .. pat .. "\", \"later\")" or "toEpochLocal(\"earlier\") or toEpochLocal(\"later\")")) end
  return cands[1][1] end
local function pickof(x, what) if x ~= nil and x ~= "earlier" and x ~= "later" then fail(what .. ": the choice for a repeated hour is \"earlier\" or \"later\", not " .. (type(x) == "string" and "\"" .. x .. "\"" or str(x))) end return x end
function SM.toEpoch(s, pattern)
  local function bad(why) fail("toEpoch: \"" .. s .. "\" " .. why) end
  if pattern ~= nil then local toks, zoned = patof(pattern, "toEpoch")
    if not zoned and pattern:find("Z", 1, true) then fail("toEpoch: the pattern \"" .. pattern .. "\" has Z as text, which reads no zone; %z reads Z (and ±hhmm), %:z Z and ±hh:mm") end
    if not zoned then fail("toEpoch: the pattern \"" .. pattern .. "\" has no zone (%z, %:z); for local time write s.toEpochLocal(\"" .. pattern .. "\")") end
    local t, f, off = strp(s, pattern, toks, bad)
    return finish(t - off, f, bad, " in UTC") end
  if s:match("^%d%d%d%d%-%d%d%-%d%d$") then bad("is a date alone: for its start in UTC write s + \"T00:00:00Z\"") end
  -- (a zone is at most 6 bytes, +01:00: the tail alone is looked at, as the digit runs in one pattern over the whole
  -- text took quadratic time)
  if s:match("^%d%d%d%d%-%d%d%-%d%d %d") then bad("has a space for T: write s.replace(\" \", \"T\")" .. (s:sub(-7):match("[Z+-]%d*:?%d*$") and "" or ", and its zone; or for local time s.toEpochLocal()")) end
  local Y, Mo, Dd, h, mi, sec, rest = s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)(.*)$")
  local frac, zone = (rest or ""):match("^(%.%d+)(.*)$") if not frac then frac, zone = "", rest end
  if not Y or zone:match("^[%d.]") then bad("is not ISO 8601 with a time and a zone; " .. ISOWAY) end
  if zone == "" then bad("has no zone, and dialectsh does not guess one: write s + \"Z\" if it is UTC, its offset (+01:00), or s.toEpochLocal() for the local zone") end
  local off, why = offsetof(zone) if not off then bad(why) end
  local t, f = wallof(num(Y), num(Mo), num(Dd), num(h), num(mi), num(sec), frac, bad)
  return finish(t - off, f, bad, " in UTC") end
-- local text without a zone: ISO (a space for T allowed: the common log form), or a pattern; pick for a repeated hour
function SM.toEpochLocal(s, pattern, pick)
  local function bad(why) fail("toEpochLocal: \"" .. s .. "\" " .. why) end
  if pattern == "earlier" or pattern == "later" then
    if pick ~= nil then fail("toEpochLocal: \"" .. pattern .. "\" is the choice for a repeated hour, so it comes after the pattern: toEpochLocal(pattern, \"" .. pattern .. "\")") end
    pattern, pick = nil, pattern
  elseif type(pattern) == "string" and pattern:match("^%a+$") then pickof(pattern, "toEpochLocal") end
  pick = pickof(pick, "toEpochLocal")
  local t, f
  if pattern ~= nil then local toks, zoned = patof(pattern, "toEpochLocal")
    if zoned then fail("toEpochLocal: the pattern \"" .. pattern .. "\" reads a zone; for text with its zone write s.toEpoch(\"" .. pattern .. "\")") end
    t, f = strp(s, pattern, toks, bad)
  else
    local Y, Mo, Dd, h, mi, sec, rest = s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)[T ](%d%d):(%d%d):(%d%d)(.*)$")
    local frac, zone = (rest or ""):match("^(%.%d+)(.*)$") if not frac then frac, zone = "", rest end
    if s:match("^%d%d%d%d%-%d%d%-%d%d$") then bad("is a date alone: for its start write s + \" 00:00:00\"") end
    if not Y or zone:match("^[%d.]") then bad("is not ISO 8601 with a time: 2026-01-15T10:15:00 or 2026-01-15 10:15:00; other layouts take a pattern: toEpochLocal(\"%d/%m/%Y %H:%M\")") end
    if zone ~= "" then bad("has a zone (" .. zone .. "); read it with s.toEpoch()") end
    t, f = wallof(num(Y), num(Mo), num(Dd), num(h), num(mi), num(sec), frac, bad) end
  return finish(fromlocal(t, s, "toEpochLocal", pick, pattern), f, bad, " in UTC") end
end
local function secsof(t, what)                    -- whole seconds and the exact fraction of a time
  if mtype(t) == "float" then
    if t ~= t then fail(what .. ": NaN is not a time") end
    if not (t >= TMIN and t <= TMAX + 1) then fail(what .. ": " .. numstr(t) .. " is outside the years 1 to 9999") end
    if t ~= math.floor(t) then fail(what .. " takes exact seconds, not the Double " .. numstr(t) .. "; write t.decimal(3)." .. what .. "()") end t = math.tointeger(t) end
  if not isexact(t) then fail(what .. " needs a number of seconds") end
  local s = floorof(t)
  if not s or s < TMIN or s > TMAX then
    local ms = s and s // 1000 >= TMIN and s // 1000 <= TMAX and math.abs(s) > 250000000000   -- Java's currentTimeMillis, a JSON "ts"
    fail(what .. ": " .. numstr(t) .. " is outside the years 1 to 9999" .. (ms and "; for milliseconds write (t / 1000)." .. what:match("%a+") .. "()" or "")) end
  return s, s == t and 0 or D.sub(t, s) end
local WDAY = {"Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"}
local MONTH = {"January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"}
local FIELDS = "%Y %m %d %e %H %M %S %F %T %j %a %A %b %B %z %:z %Z %s %%"
-- local_: true for the local zone, or a fixed offset in seconds (offsetText)
local function timetext(t, what, fmt, local_)
  local s, frac = secsof(t, what)
  local off, zname = 0, "UTC" if local_ == true then off, zname = M.hostlocaloff(s) if zname == "" then zname = nil end elseif local_ then off = local_ end
  local u = s + off local days = u // 86400 local r = u - days * 86400
  if u < TMIN or u > TMAX then fail(what .. ": " .. numstr(t) .. " is outside the years 1 to 9999 " .. (local_ == true and "in local time" or "at that offset")) end
  local y, m, d = civil(days) local H, Mi, S = r // 3600, r // 60 % 60, r % 60
  local ao = math.abs(off)                        -- an offset with seconds (local mean time before 1972) keeps them: the text reads back
  local zone = off == 0 and not local_ and "Z" or string.format("%s%02d:%02d", off < 0 and "-" or "+", ao // 3600, ao // 60 % 60) .. (ao % 60 ~= 0 and string.format(":%02d", ao % 60) or "")
  if fmt == nil then
    local ft = "" if frac ~= 0 then ft = numstr(frac) if ft:find("/") then fail(what .. ": " .. numstr(t) .. " has no decimal fraction of a second; round it: t.decimal(3)") end ft = ft:sub(2) end
    return string.format("%04d-%02d-%02dT%02d:%02d:%02d%s%s", y, m, d, H, Mi, S, ft, zone) end
  if type(fmt) ~= "string" then fail(what .. " takes a pattern string, like \"%Y-%m-%d\"") end
  if not fmt:find("%", 1, true) then fail(what .. ": the pattern \"" .. fmt .. "\" has no % field; dialectsh script's fields are strftime's: " .. FIELDS .. " (\"%Y-%m-%d\", not \"yyyy-MM-dd\")") end
  local v = {Y = string.format("%04d", y), m = string.format("%02d", m), d = string.format("%02d", d), H = string.format("%02d", H), M = string.format("%02d", Mi),
    S = string.format("%02d", S), j = string.format("%03d", days - daysof(y, 1, 1) + 1), a = WDAY[(days + 4) % 7 + 1]:sub(1, 3), A = WDAY[(days + 4) % 7 + 1],
    b = MONTH[m]:sub(1, 3), B = MONTH[m], z = zone == "Z" and "+0000" or (zone:gsub(":", "")), s = tostring(s), ["%"] = "%",
    e = string.format("%2d", d), [":z"] = zone == "Z" and "+00:00" or zone, Z = local_ == true and (zname or zone) or local_ and zone or "UTC"}
  v.F = v.Y .. "-" .. v.m .. "-" .. v.d v.T = v.H .. ":" .. v.M .. ":" .. v.S
  return (fmt:gsub("%%(:?.?)", function(c) local x = v[c] if not x then fail(what .. ": '%" .. c .. "' is not a field; the fields are " .. FIELDS) end return x end)) end
function NUMM.utcText(t, fmt) return timetext(t, "utcText", fmt, false) end
function NUMM.localText(t, fmt) return timetext(t, "localText", fmt, true) end
-- a time at a fixed offset ("+01:00", "Z": toEpoch's grammar): the text of a log's own zone, with no tz database
function NUMM.offsetText(t, off, fmt)
  if type(off) ~= "string" then fail("offsetText takes the offset as text, like \"+01:00\" or \"Z\"") end
  local o, why = offsetof(off) if not o or #off > 6 then fail("offsetText: \"" .. off .. "\" " .. (why or "has seconds; an offset here is Z or ±hh:mm")) end
  return timetext(t, "offsetText", fmt, off ~= "Z" and o) end
-- .timeout(s) on a block of several commands: one budget for all; a command that starts after
-- it ran out gets a moment, and fails as timed out
function D.bdeadline(t)
  if type(t) ~= "number" or not (t > 0) then fail(".timeout needs seconds (a number above 0)") end
  local s, ms = M.hostwall() return {s + ms / 1000 + t, t} end
function D.bleft(dl) local s, ms = M.hostwall() return math.max(dl[1] - (s + ms / 1000), 0.001) end
function D.bbudget(dl) return dl[2] end
function D.now() local s, ms = M.hostwall() if ms == 0 then return s end return D.add(s, D.div(ms, 1000)) end
M.hostwall = function() fail("now() is not available here") end
M.hostlocaloff = function() fail("localText is not available here") end
-- compareTo: -1, 0 or 1, so one comparator { a, b -> a.compareTo(b) } sorts numbers and strings
function NUMM.compareTo(x, y) if not isnum(y) then nfail("compareTo", y, "a number") end if D.cmp("<", x, y) then return -1 elseif D.cmp(">", x, y) then return 1 end return 0 end
function NUMM.coerceIn(x, a, b) if not isnum(a) or not isnum(b) then nfail("coerceIn", not isnum(a) and a or b, "two numbers") end
  if ncmp(a, b) == 1 then fail("coerceIn: the minimum " .. str(a) .. " is more than the maximum " .. str(b)) end
  if ncmp(x, a) == -1 then return a end if ncmp(x, b) == 1 then return b end return x end
function NUMM.coerceAtLeast(x, a) if not isnum(a) then nfail("coerceAtLeast", a, "a number") end if ncmp(x, a) == -1 then return a end return x end
function NUMM.coerceAtMost(x, b) if not isnum(b) then nfail("coerceAtMost", b, "a number") end if ncmp(x, b) == 1 then return b end return x end
-- x.decimal(n): exact, rounded to n decimal places, half away from zero (2.675 is 2.68); a Double by its own digits
-- |x| rounded to n places, half up (so half away from zero for x), as a wide integer W = round(|x| * 10^n), and the
-- sign; x exact, or a Double by its shortest decimal (nil when that does not fit: a huge or tiny Double)
-- a finite Double with n places: its shortest decimal (the text dsh shows) rounded as text, as Java's %.nf does
-- (0.125 is 0.13; 1e-30 is 0.00; 1e300 is 1 and 300 zeros); the sign stays (-0.001 is -0.00, as Java). mode as
-- decround's (nil: half up): the first digit dropped, whether any later one is not 0, the sign and the last digit kept
-- decide, so only the result must fit in dialectsh's numbers (decimal(18, "floor") of 1/3000.0 as of 1/3)
local function floattext(x, n, mode)
  local s = NT.shortest(x)
  local neg = s:sub(1, 1) == "-" if neg then s = s:sub(2) end
  local m, e = s:match("^([%d%.]+)e([+-]%d+)$") if m then e = tonumber(e) else m, e = s, 0 end
  local ip, fp = m:match("^(%d*)%.?(%d*)$")
  local digits, point = ip .. fp, #ip + e
  if point <= 0 then digits, point = ("0"):rep(1 - point) .. digits, 1 end
  if point > #digits then digits = digits .. ("0"):rep(point - #digits) end
  local frac = digits:sub(point + 1) if #frac < n then frac = frac .. ("0"):rep(n - #frac) end
  local keep = digits:sub(1, point) .. frac:sub(1, n)
  local d, sticky = frac:byte(n + 1) or 48, frac:find("[1-9]", n + 2) ~= nil
  local up
  if mode == nil or mode == "half-up" then up = d >= 53
  elseif mode == "half-even" then up = d > 53 or d == 53 and (sticky or keep:byte(#keep) % 2 == 1)
  elseif mode == "down" then up = false
  else local past = d > 48 or sticky
    if mode == "up" then up = past elseif mode == "ceiling" then up = past and not neg else up = past and neg end end
  if up then local i = #keep while keep:sub(i, i) == "9" do i = i - 1 end
    keep = i == 0 and "1" .. ("0"):rep(#keep) or keep:sub(1, i - 1) .. string.char(keep:byte(i) + 1) .. ("0"):rep(#keep - i) end
  local int = keep:sub(1, #keep - n):gsub("^0+(%d)", "%1")
  return (neg and "-" or "") .. int .. (n > 0 and "." .. keep:sub(#keep - n + 1) or "") end
-- |x| * 10^n rounded to a whole number W (wide), and the sign. mode (spec/16 §6.2, Java's RoundingMode): nil or
-- "half-up" (half away from zero), "half-even", "floor", "ceiling", "down" (toward zero), "up" (away from zero).
-- A Double is taken by its shortest decimal text (2.675 is 2.675, as people wrote it), rounded as text (floattext):
-- nil when the result does not fit
local function decround(x, n, mode)
  if mtype(x) == "float" then x = M.parse(floattext(x, n, mode)) if not x then return nil end end
  local neg, p, q = uparts(x)                    -- p unsigned: -2^63 is 2^63 here
  local N = big(p) for _ = 1, n do N = bmul(N, {10}) end
  local W, R = bdiv(N, q)
  local up = false
  if R ~= 0 then
    if mode == "up" then up = true elseif mode == "ceiling" then up = not neg elseif mode == "floor" then up = neg
    elseif mode ~= "down" then local h = q - R
      -- R against q - R: past, below or at the half
      if R > h then up = true elseif R == h then up = mode ~= "half-even" or (W[1] & 1) == 1 end end end
  if up then W = badd(W, {1}) end
  return neg, W end
NT.decround = decround
NT.ROUNDING = {["half-up"] = true, ["half-even"] = true, floor = true, ceiling = true, down = true, up = true}
function NT.mode(mode, what)
  if mode ~= nil and not NT.ROUNDING[mode] then fail(what .. ": the rounding mode is \"half-up\", \"half-even\", \"floor\", \"ceiling\", \"down\" or \"up\", not " .. (type(mode) == "string" and "\"" .. mode .. "\"" or kind(mode))) end
  return mode end
local function bigtext(W) local o = {} W = btrim(table.move(W, 1, #W, 1, {}))
  while #W > 1 or W[1] >= 1000000 do local r W, r = bdiv(W, 1000000) table.insert(o, 1, fmt("%06d", r)) end
  table.insert(o, 1, tostring(W[1])) return concat(o) end
-- the text of x with n places, rounded as decimal(n); nil for a Double without a fitting decimal
function dectext(x, n)
  if mtype(x) == "float" then return floattext(x, n) end
  local neg, W = decround(x, n) if not neg and W == nil then return nil end
  local t = bigtext(W) if n > 0 then if #t <= n then t = ("0"):rep(n - #t + 1) .. t end t = t:sub(1, #t - n) .. "." .. t:sub(#t - n + 1) end
  if neg and t:find("[1-9]") then t = "-" .. t end return t end
-- "%.Pe" and "%.Pg" of an exact x: its digits rounded half up, as %f rounds (1.25 is 1.3e+00, 9007199254740993 keeps
-- its last digit); the layout is C's (and Lua's), as for a Double. c: "e" or "g"; keep: the '#' flag
function NT.sci(x, c, P, keep)
  local sig = c == "e" and P + 1 or math.max(P, 1)
  local neg, p, q = uparts(x)                    -- p unsigned: -2^63 is 2^63 here
  local D, X
  if p == 0 then D, X = ("0"):rep(sig), 0
  else
    local function pow10(n) local N = {1} for _ = 1, n do N = bmul(N, {10}) end return N end
    local function ge(e) if e >= 0 then return bcmp(big(p), bmul(big(q), pow10(e))) >= 0 end return bcmp(bmul(big(p), pow10(-e)), big(q)) >= 0 end
    X = ((p == MININT and 64 or bitlen(p)) - bitlen(q)) * 30103 // 100000
    while ge(X + 1) do X = X + 1 end while not ge(X) do X = X - 1 end   -- 10^X <= p/q < 10^(X+1)
    local s = sig - 1 - X
    local N, Q = big(p), big(q) if s >= 0 then N = bmul(N, pow10(s)) else Q = bmul(Q, pow10(-s)) end
    local W = bdivw(badd(bmul(N, {2}), Q), bmul(Q, {2}))   -- floor(N/Q + 1/2)
    D = bigtext(W) if #D > sig then D, X = D:sub(1, sig), X + 1 end end
  if c == "g" then return NT.glayout(neg, D, X, keep) end
  return (neg and "-" or "") .. D:sub(1, 1) .. ((#D > 1 or keep) and "." .. D:sub(2) or "") .. fmt("e%s%02d", X < 0 and "-" or "+", X < 0 and -X or X) end
-- x.decimal(n): exact, rounded to n places, half away from zero (2.675 is 2.68), as Kotlin's "%.2f"; a Double by its shortest decimal
function NUMM.decimal(x, n, mode)
  if not isint(n) or n < 0 or n > 18 then nfail("decimal", n, "a number of places (0 to 18)") end
  mode = NT.mode(mode, "decimal")
  if isint(x) then return x end                  -- whole already (-2^63 too, which has no fraction form)
  if mtype(x) == "float" and (x ~= x or x == math.huge or x == -math.huge) then fail("decimal: " .. numstr(x) .. " has no decimal value") end
  local neg, W = decround(x, n, mode)
  if not W then fail("decimal: " .. numstr(x) .. " rounded to " .. n .. " places is too large to keep exactly; for text write \"%." .. n .. "f\".format(x)") end
  -- W / 10^n, reduced before it must fit: 100.017117585 with 18 places is the same number
  local k2, k5 = n, n
  if W then while k2 > 0 do local w2, r = bdiv(W, 2) if r ~= 0 then break end W, k2 = w2, k2 - 1 end
    while k5 > 0 do local w5, r = bdiv(W, 5) if r ~= 0 then break end W, k5 = w5, k5 - 1 end end
  local w = W and bint(W)
  local q = 1 << k2 for _ = 1, k5 do q = q * 5 end
  local r = w and ratio(neg, w, q)
  if not r then fail("decimal: " .. numstr(x) .. " rounded to " .. n .. " places is too large to keep exactly; for text write \"%." .. n .. "f\".format(x)") end
  return r end
local ARITY = {LM = {}, SM = {}, MMETH = {}, NUMM = {}}
if host.source then
  local function each(f) for t, n, ps in host.source:gmatch("\nfunction (%u+)%.([%w_]+)%(([^)]*)%)") do f(t, n, ps) end
    for t, n, ps in host.source:gmatch('\n(%u+)%["([%w_]+)"%] = function%(([^)]*)%)') do f(t, n, ps) end end   -- SM["repeat"]: a Lua keyword
  each(function(t, n, ps)
    if ARITY[t] then local k = 0 for p in ps:gmatch("[^,%s]+") do if p == "..." then k = nil break end k = k + 1 end ARITY[t][n] = k and k - 1 or false end end)
  for t, n, t2, n2 in host.source:gmatch("\n(%u+)%.([%w_]+) = (%u+)%.([%w_]+)") do if ARITY[t] and ARITY[t2] then ARITY[t][n] = ARITY[t2][n2] end end
end
local AL, AS, AM, AN = ARITY.LM, ARITY.SM, ARITY.MMETH, ARITY.NUMM
-- These overloads use varargs to distinguish add(null) from add(i, null).
AL.add, AL.addAll = 2, 2
local BLOCKWAY = {sum = "sumOf { … }", max = "maxBy { … } (or map { … }.max())", min = "minBy { … } (or map { … }.min())"}   -- Groovy's sum { }, max { }
local function arity(a, n, k)
  if k > a then fail(n .. " takes " .. (a == 0 and "no arguments" or a == 1 and "one argument" or a .. " arguments") .. ", not " .. k .. (BLOCKWAY[n] and "; with a block it is " .. BLOCKWAY[n] or n == "toJson" and "; for indented JSON: x.toJson(indent = 2)" or "")) end end
M.ARITY = ARITY
function D.m(o, n, ...)
  local k = select("#", ...)
  if k > 0 and n ~= "toJson" then local b = select(k, ...) if k > 1 and type(b) == "function" then b = select(k - 1, ...) end
    if type(b) == "table" and getmetatable(b) == M.NBOX then M.checkopts(o, n, b) end end
  if n == "toString" then local k = select("#", ...) if k == 0 and mtype(o) == "integer" then return tostring(o) end if k == 1 and isnum(o) then return NT.radixstr(o, ...) end if k > 0 then arity(0, n, k) end return str(o) end
  if n == "let" then local f = ... if select("#", ...) > 1 then arity(1, n, select("#", ...)) end fn(f, "let") return f(o) end   -- x.let { … }, x?.let { … } (Kotlin): any value
  if n == "also" then local f = ... if select("#", ...) > 1 then arity(1, n, select("#", ...)) end fn(f, "also") f(o) return o end   -- x.also { … }: x after the lambda saw it
  if n == "toJson" then local k = select("#", ...) local b = ...
    if k == 1 and getmetatable(b) == M.NBOX then for x in pairs(b) do if x ~= "indent" then fail("toJson has no option '" .. tostring(x) .. "'; its options are indent") end end return tojson(o, b.indent) end
    if k > 0 then arity(0, n, k) end return tojson(o) end
  local t, m = type(o), getmetatable(o)
  if t == "string" then local f = SM[n] if f then local a = AS[n] if a and select("#", ...) > a then arity(a, n, select("#", ...)) end return f(o, ...) end fail("a string has no method '" .. n .. "'" .. (n == "length" and "; it is a property: write .length" or n == "size" and "; its length is .length" or othername(n, "string"))) end
  if m == LIST then local f = LM[n] if f then local a = AL[n] if o.ro and M.ROLM[n] then fail(M.ROMSG) end if a and select("#", ...) > a then arity(a, n, select("#", ...)) end return f(o, ...) end fail("a list has no method '" .. n .. "'" .. ((n == "size" or n == "lastIndex") and "; it is a property: write ." .. n or n == "length" and "; its length is .size" or
    (n == "toSet" or n == "toMutableSet") and "; dialectsh script has no sets: distinct() drops repeats, and a map's keys are a set" or othername(n, "list"))) end
  if m == RANGE then if n == "contains" and select("#", ...) == 1 then return D.has(o, ...) end
    if n == "asSequence" then if select("#", ...) > 0 then arity(0, n, select("#", ...)) end return M.ext("dseq").ofrange(o) end local f = LM[n] if f then local a = AL[n] if a and select("#", ...) > a then arity(a, n, select("#", ...)) end return f(tolist(o), ...) end fail("a range has no method '" .. n .. "'" .. othername(n, "list")) end
  if m == MAP then
    if o.cls and n ~= "copy" then local v = o.v[n] if type(v) == "function" then return v(...) end
      fail(o.cls .. " has no method '" .. n .. "'" .. (o.cls == "HttpFailure" and (n == "text" or n == "json" or n == "bytes") and "; the body the server sent is e.body (Bytes, or null): e.body?.toText(), e.body?.toText()?.parseJson()" or o.cid == "error" and SM[n] and "; an Error is not a string: write e.message." .. n .. "(…)" or n == "equals" and "; dialectsh script says a == b (data class values compare by their fields)" or "")) end
    local f = MMETH[n] if f then local a = AM[n] if o.ro and M.ROMM[n] then fail(M.ROMSG) end if a and select("#", ...) > a then arity(a, n, select("#", ...)) end return f(o, ...) end
    if MPROP[n] then fail("'" .. n .. "' is a property of maps: write m." .. n) end
    local v = o.v[n] if type(v) == "function" then return v(...) end fail("a map has no method '" .. n .. "'" .. othername(n, "map")) end
  if m == THROWN then return D.m(o.value, n, ...) end
  if t == "number" or m == BOX then
    local f = NUMM[n] if f then local a = AN[n] if a and select("#", ...) > a then arity(a, n, select("#", ...)) end return f(o, ...) end
    fail("a number has no method '" .. n .. "'" .. othername(n, "number")) end
  if o == nil then if n == "isNullOrEmpty" or n == "isNullOrBlank" then if select("#", ...) > 0 then arity(0, n, select("#", ...)) end return true end fail("null has no method '" .. n .. "'; use ?." .. n .. "()") end
  local s = spec(o, m)
  if s then local f = s.m and s.m[n] if f then local a = s.arity and s.arity[n] if a and select("#", ...) > a then arity(a, n, select("#", ...)) end return f(o, ...) end fail(kind(o) .. " has no method '" .. n .. "'" .. (s.hint and s.hint(n) or "")) end
  fail(kind(o) .. " has no method '" .. n .. "'") end
function D.sm(o, n, ...) if o == nil then return nil end return D.m(o, n, ...) end
-- x.map { } with the lambda's shape seen by the compiler (spec/16 §15.1): a
-- Table or TableStream gets the shape ("same", or a list of column names); anything else is the plain map (one: the
-- lambda has one parameter, __d.m1's map entry)
function D.tmap(o, shape, one, ...)
  local s = type(o) == "table" and spec(o, getmetatable(o))
  if s and s.tmap then
    local k = select("#", ...) local b = k > 1 and select(k - 1, ...)
    if type(b) == "table" and getmetatable(b) == M.NBOX then M.checkopts(o, "map", b) end
    return s.tmap(o, shape, ...) end
  if one then return D.m1(o, "map", ...) end
  return D.m(o, "map", ...) end
-- options of methods (spec/16 L1): the names each method takes, per kind; a registered type says them in its spec (opts)
M.OPTS = {LM = {joinToString = {"separator", "prefix", "postfix"}, toJson = {"indent"}}, SM = {toJson = {"indent"}, zstd = {"level", "ultra"}, gzip = {"level"}}, MMETH = {toJson = {"indent"}}, NUMM = {toJson = {"indent"}}}
M.OPTS.LM.toYaml, M.OPTS.LM.toYamlAll, M.OPTS.MMETH.toYaml, M.OPTS.MMETH.toToml, M.OPTS.SM.yamlSet = {"lossy"}, {"lossy"}, {"lossy"}, {"lossy"}, {"document"}
-- xs.mapAsync(limit = n) { }, tasks.awaitAll() (spec/16 §8): lib/pure/dasync.lua
M.OPTS.LM.mapAsync = {"limit"}
M.OPTS.SM.parseYaml, M.OPTS.SM.parseYamlAll = {"leadingZero"}, {"leadingZero"}
M.OPTS.SM.parseCsv, M.OPTS.SM.parseCsvRows, M.OPTS.LM.toCsv = {"sep"}, {"sep"}, {"sep"}
function LM.mapAsync(l, ...) return M.ext("dasync").mapAsync(l, ...) end
function LM.awaitAll(l, ...) if select("#", ...) > 0 then fail("awaitAll takes no arguments on a list: tasks.awaitAll()") end return M.ext("dasync").awaitAll(l) end
-- the names given as null are kept apart (M.NNULL[box][name]): for most options null means absent; json = null is a value
M.NNULL = setmetatable({}, {__mode = "k"})
function D.N(...) local b = setmetatable({}, M.NBOX) for i = 1, select("#", ...), 2 do local k, v = select(i, ...) if v ~= nil then b[k] = v else local z = M.NNULL[b] or {} z[k] = true M.NNULL[b] = z end end return b end
-- a box's names against the method's (D.m, for every call: also one a level-3 state sends); a handle's spec with
-- anyopts leaves the check to its own side (a stub: the call says it is not built)
function M.checkopts(o, n, b)
  local t, m = type(o), getmetatable(o)
  local acc
  if t == "string" then acc = M.OPTS.SM[n] elseif m == LIST or m == RANGE then acc = M.OPTS.LM[n] elseif m == MAP and not o.cls then acc = M.OPTS.MMETH[n]
  elseif t == "number" or m == BOX then acc = M.OPTS.NUMM[n]
  elseif m ~= nil then local s = spec(o, m) if s and s.anyopts then return end acc = s and s.opts and s.opts[n] end
  if o == nil then fail("null has no method '" .. n .. "'; use ?." .. n .. "()") end
  if not acc then fail(n .. " takes no options (no name = value) on " .. kind(o)) end
  for x in pairs(b) do local ok = false for _, y in ipairs(acc) do if x == y then ok = true end end
    if not ok then fail(n .. " has no option '" .. tostring(x) .. "'; its options are " .. concat(acc, ", ")) end end end
function D.sm1(o, n, f) if o == nil then return nil end return D.m1(o, n, f) end   -- m?.forEach { it }
function D.smt(o, n, args) if o == nil then return nil end return D.m(o, n, args()) end
-- for the prompt's completion
M.LM, M.MMETH, M.MPROP, M.SM, M.NUMM = LM, MMETH, MPROP, SM, NUMM

-- loops -----------------------------------------------------------------------------
-- stdin: the script's standard input, through the host (M.hoststdin("line") -> the next line without its end, or nil;
-- ("all") -> the rest); for (line in stdin) reads as the lines come (design note item 7)
local STDIN = {__name = "stdin"}
local SIN = setmetatable({}, STDIN)
M.hoststdin = function() fail("stdin is not available here") end
local function stdintext() local t = M.hoststdin("all") local n = #t
  while n > 0 and t:byte(n) == 10 do n = n - 1 if t:byte(n) == 13 then n = n - 1 end end return t:sub(1, n) end
-- readText, readLines and lineSequence as a File's, so one function reads a File or stdin
do local function stdinlines() local o = newlist() while true do local l = M.hoststdin("line") if l == nil then return o end o.n = o.n + 1 o[o.n] = l end end
local function stdinseq() local S = M.ext("dseq") return S.seq(S.source(function() local l = M.hoststdin("line") if l == nil then return nil end return true, l end)) end
-- readText() and readBytes() are exact, as a File's; text() drops the final line ends, as $(cat) does
M.register(STDIN, {name = "stdin", m = {text = function() return stdintext() end, readText = function() return M.hoststdin("all") end,
  readBytes = function() return M.ext("dbytes").new(M.hoststdin("all")) end,
  lines = stdinlines, readLines = stdinlines, lineSequence = stdinseq,
  readLine = function() return M.hoststdin("line1") end, isTty = function() return M.hoststdin("tty", 0) end},
  arity = {text = 0, readText = 0, readBytes = 0, lines = 0, readLines = 0, lineSequence = 0, readLine = 0, isTty = 0}, str = function() return "stdin" end}) end
D.stdin = SIN
-- stdout and stderr: the script's output streams, as objects only to ask isTty() beside stdin.isTty();
-- writing stays println/eprintln
for fd, name in ipairs({"stdout", "stderr"}) do local mt = {__name = name}
  M.register(mt, {name = name, m = {isTty = function() return M.hoststdin("tty", fd) end}, arity = {isTty = 0}, str = function() return name end})
  D[name] = setmetatable({}, mt) end
function D.each(x, ...)
  local m = getmetatable(x)
  if m == STDIN then local i = 0 return function() local l = M.hoststdin("line") if l == nil then return nil end i = i + 1 return i, l end end
  local it = m ~= nil and iter and iter(x, m) if it then return it(x) end   -- a sql cursor
  -- a Sequence
  local so = m ~= nil and spec(x, m) if so and so.each then return so.each(x) end
  if type(x) == "function" then local close = select(3, ...) or STREAMCLOSE[x]   -- an iterator and its closing value (run { }.stream()): break ends the command
    return function() local v = x() if v ~= nil then return true, v end end, nil, nil, close end
  if m == LIST then local i, n, removals = 0, x.n, x.removals if x.dup ~= nil then fail(M.dupcol(x.dup, "a for loop over the rows")) end return function() if x.removals ~= removals or x.n ~= n then fail(("the %s changed size inside a loop over it, so an element would be skipped or seen twice (Kotlin throws); loop over a copy: %s"):format("list", "for (x in l.toList())")) end i = i + 1 if i <= x.n then return i, x[i] end end end
  if m == RANGE then local a, z, s = rb(x) local q = rsteps(a, z, s) local i, k, e = nil, 0, q and a + q * s   -- e: the last (i + s past it could wrap)
    return function() if not q or i == e then return nil end if i == nil then i = a else i = i + s end k = k + 1 return k, i end end
  if m == MAP then local i, n, removals = 0, #x.k, x.removals return function() if x.removals ~= removals or #x.k ~= n then fail(("the %s changed size inside a loop over it, so an element would be skipped or seen twice (Kotlin throws); loop over a copy: %s"):format("map", "for (k in m.keys)")) end i = i + 1 local k = x.k[i] if i <= #x.k then return i, M.entry(k, x.v[k]) end end end
  if type(x) == "string" then local i, p, z = 0, 1, #x return function() if p > z then return nil end i = i + 1 local e = cend(x, p) local c = x:sub(p, e) p = e + 1 return i, c end end
  if type(x) == "function" then local i = 0 return function() local v = x() if v == nil then return nil end i = i + 1 return i, v end end
  fail("a for loop needs a list, map, range, string or lines(), not " .. kind(x)) end
local function eachn(n)
  return function(x)
    local m = getmetatable(x)
    if m == MAP and n == 2 then local i, z, removals = 0, #x.k, x.removals return function() if x.removals ~= removals or #x.k ~= z then fail(("the %s changed size inside a loop over it, so an element would be skipped or seen twice (Kotlin throws); loop over a copy: %s"):format("map", "for (k in m.keys)")) end i = i + 1 local k = x.k[i] if i <= #x.k then return i, k, x.v[k] end end end
    local it, _, _, close = D.each(x)
    return function() local i, v = it() if i == nil then return nil end
      return i, M.parts(n, v, "a for loop with " .. n .. " names") end, nil, nil, close end end
-- for ((a, b, …) in x): any number of names
do local made = {}
  function D.eachn(n, x) local f = made[n] if not f then f = eachn(n) made[n] = f end return f(x) end end

-- to and from the sh library ------------------------------------------------------------
local function lua(x, depth)
  local m = getmetatable(x)
  if m == LIST then local o = {} for i = 1, x.n do if x[i] == nil then fail("element " .. (i - 1) .. " of a list for a command is null") end o[i] = (depth or 0) < 4 and lua(x[i], (depth or 0) + 1) or x[i] end return o end
  if m == MAP then local o = {} for _, k in ipairs(x.k) do o[k] = lua(x.v[k], (depth or 0) + 1) end return o end
  if m == RANGE then return lua(tolist(x)) end
  if israt(x) then return todouble(x) end   -- seconds and the like: the sh library knows Lua's numbers (a box too)
  -- Bytes: its text, exactly (.input(b))
  local s = m ~= nil and OBJ[m] if s and s.text then return s.text(x) end
  return x end
D.lua = lua
-- a number as text for another program (a command word, an awk variable): a rational needs a decimal form
-- NaN and Infinity are no command word, sleep or wait
function M.nonfinite(x) return type(x) == "number" and (x ~= x or x == math.huge or x == -math.huge) end
function M.finitesecs(s, what)
  if M.nonfinite(s) then fail(what .. " needs seconds (a finite number 0 or more), not " .. str(s)) end
  return s end
local function argtext(x, what)
  if M.nonfinite(x) then fail(str(x) .. " is not " .. (what or "a command argument") .. ": a Double that is NaN or infinite has no value to give; check it first") end
  if israt(x) then fail(numstr(x) .. " has a fraction part, so it is not " .. (what or "a command argument") .. " (an exact number, as '/' gives, is not turned into a decimal quietly): for a decimal write x.toDouble() (sleep ${d.toDouble()}) or \"%.2f\".format(x); for an integer a.floorDiv(b) or x.roundToInt()") end
  return str(x) end
M.argtext = argtext
-- a value for the sh library where text is meant (.input, .env, .cwd): numbers as dsh shows them, a fraction refused
function D.textnums(x) return M.textnums(x) end
function M.textnums(x)
  if isnum(x) then return argtext(x) end
  local m = getmetatable(x)
  if m == LIST then local o = newlist(x.n) for i = 1, x.n do local v = x[i] o[i] = isnum(v) and argtext(v) or v end return o end
  if m == MAP then local o = newmap()   -- a record too: .env(Vars(…)) is a map to the sh library
    for _, k in ipairs(x.k) do local v = x.v[k] put(o, k, isnum(v) and argtext(v) or v) end return o end
  return x end
-- an awk variable: a number awk can read (a fraction with a finite decimal form)
function M.awktext(x)
  if israt(x) and not M.finite(x) then fail(numstr(x) .. " has no decimal form for awk; round it: x.decimal(n), or x.toDouble()") end
  return str(x) end
-- a value as command arguments: numbers and Booleans as dsh shows them, a list one argument per element
function D.arg(x)
  local t = type(x)
  if t == "number" or t == "boolean" or getmetatable(x) == BOX then return argtext(x) end
  local m = getmetatable(x)
  if m == LIST or m == RANGE then local l = tolist(x) local o = {} for i = 1, l.n do local v = l[i] local tv = type(v)
      if getmetatable(v) == BOX then argtext(v) end
      if v == nil or tv == "table" then fail("element " .. (i - 1) .. " of a list for a command is " .. kind(v) .. (v == nil and "" or "; give strings")) end o[i] = (tv == "number" or tv == "boolean") and argtext(v) or v end return o end
  if m == MAP then fail("a map is not a command argument; give a string or a list") end
  local s = m ~= nil and OBJ[m] if s and s.noarg then fail(s.noarg) end
  return lua(x) end
-- a named value of sh(name = x) { }: one word (lib/dsh/sh.lua), so a list or null is an error naming the way
function D.shone(n, x)
  if x == nil then fail("sh(" .. n .. " = …): the value is null; a sh variable is one word, so give text (" .. n .. " = x ?: \"\")") end
  local m = getmetatable(x)
  if m == LIST or m == RANGE then fail("sh(" .. n .. " = …): a list is not one word; give its elements in order, sh(xs) { … \"$@\" … }, or join them: " .. n .. " = xs.joinToString(\" \")") end
  return D.arg(x) end
-- sh(a, b, n = x) { }: the values come worked out in the order written, the k named ones last; sh takes them first
function D.shfront(k, ...)
  local n = select("#", ...) local t, o = {...}, {}
  for i = 1, k do o[i] = t[n - k + i] end
  for i = 1, n - k do o[k + i] = t[i] end
  return table.unpack(o, 1, n) end
function D.collect(it) local o = newlist() for v in it do o.n = o.n + 1 o[o.n] = v end return o end
-- a json { } number with a point or an exponent: the exact number, as parseJson reads it
-- a number of a json { } block: exact, or the error parseJson gives (it was null)
function D.jn(t) local v, why = M.jnum(t) if v == nil then fail(why) end return v end

-- Lua's own runtime errors in dsh words: a name called that holds no function, a stack overflow.
-- file: the script, for a message whose place is in the runtime. Text that is not Lua's comes back as it is.
local LUATYPE = {["nil"] = "null", number = "a number", string = "a string", boolean = "a Boolean", table = "an object", ["function"] = "a function", userdata = "an object",
  list = "a list", map = "a map or a data class value", range = "a range", thrown = "a thrown value"}
local function luaerr(e, file)
  if type(e) ~= "string" then return e end
  local pre, body = e:match("^(.-:%d+: )(.*)$") if not pre then pre, body = "", e end
  if body:find("^stack overflow") or body:find("^C stack overflow") then
    if pre == "" or pre:find("/lib/rt/", 1, true) or pre:find("^dialectsh%a*:") or pre:find("^%.%.%.") then pre = file and file .. ": " or "" end
    return pre .. "too many nested calls (stack overflow); does a function call itself without end?" end
  local t, n = body:match("^attempt to call a (%a+) value %(%a+ '([^']*)'%)$")
  if n then n = n:gsub("^__p%d+_", ""):gsub("^__v_", ""):gsub("^__s%.", "") end   -- the compiler's Lua names (keywords, shadowing parameters, session)
  if t then return pre .. "'" .. n .. "' is " .. (LUATYPE[t] or "a " .. t) .. ", not a function" end
  t = body:match("^attempt to call a (%a+) value$")
  if t then return pre .. (LUATYPE[t] or "a " .. t) .. " is not a function" end
  return e end
M.luaerr = luaerr
-- what catch (e) gets: a thrown value, a command failure, or the text of any other error; never a runtime table
-- a runtime error as the catch sees it (spec/10 "Errors"): Error(message, file, line, kind); its text is "file:line: message"
regclass("error", "")
local function errval(text, k)
  local f, l, msg = text:match("^(.-):(%d+): (.*)$")
  local o = newmap() put(o, "message", msg or text) put(o, "file", f) put(o, "line", l and math.tointeger(tonumber(l)))
  put(o, "kind", k or "error") o.cls, o.cid = "Error", "error" return o end
M.errval = errval
-- for lib/pure/dnet.lua (json = x, r.json())
M.tojson = function(v) return tojson(v) end
M.parsejson = function(s) return SM.parseJson(s) end
local function caught(e)
  local m = getmetatable(e)
  if m == THROWN then return e.value end
  local t = type(e)
  if t == "string" then local s, l = where() return errval(luaerr(M.unclip(e, s), s and l and s .. ":" .. l)) end
  if t == "number" or t == "boolean" or m == BOX or (m ~= nil and spec(e, m)) then return e end
  if t == "table" then for _, k in ipairs{"m", "msg", "message"} do local v = rawget(e, k) if type(v) == "string" then return v end end end
  return "error" end
M.caught = caught
-- try { } catch (e) { } finally { }: pcall_ lets control (signals, exit) through
-- a stack overflow is raised wherever the stack ran out, often in the runtime: while the stack is still there, name the
-- script's line (a message handler of xpcall)
-- Lua's own message names a long source as "...tail" (LUA_IDSIZE): the script's whole name s comes back, the line kept
function M.unclip(e, s)
  if type(e) ~= "string" or not s then return e end
  local t, rest = e:match("^%.%.%.(.-)(:%d+: .*)$")
  if t and #t > 0 and #s > #t and s:sub(-#t) == t then return s .. rest end
  return e end
local function placed(e)
  if type(e) == "string" and e:find("stack overflow", 1, true) then local s, l = where() e = M.unclip(e, s)
    if s and l and not e:find("^" .. s:gsub("%p", "%%%0") .. ":%d+: ") then e = s .. ":" .. l .. ": stack overflow" end end
  return e end
M.placed = placed
-- call traces (spec/10 "Call traces"): an error on its way out is traced where it was raised, by the host (host.trace:
-- level 2 reads this state's frames, level 3 the C side reads the script's state). A try that lets the error through
-- (finally only, or no catch of its kind) traces it in its handler, as the frames are gone once it is raised again,
-- unless a try around it will take it; M.pendtr is the error traced last, so the raise again, seen by an outer handler,
-- keeps the first trace. A catch that takes the error forgets it
function M.traced(e)
  if host.trace == nil or control(e) then return end
  if M.pendtr ~= nil and rawequal(M.pendtr, e) then return end
  M.pendtr = e
  -- flags: 1 while the script's end runs its tasks (the top level's line there is not the script's), 2 when e is a
  -- task's failure nobody awaited (no stack of its own)
  local fl = M.infinish and 1 or 0
  -- in a task's own code (a try that lets the error through, a runtime block) the trace is the task's part: its
  -- frames are gone once the error goes on, so the host gives them back (flag 4) and they stay with the task (f.trs,
  -- for the error f.tre), where an await of it finds them
  local cur = M.SCHED and M.SCHED.current()
  if cur then fl = fl | 4 end
  local f, a = M.taskof, nil
  if f ~= nil and rawequal(M.taskerr, e) then
    -- the tasks e came through (M.taskerr), innermost first: the stack each failed on (dsched f.eco) and its line (below
    -- 0 when its failure ended the task that started it: f.lost); a task whose own part was kept starts there (its part
    -- has the tasks before it)
    local l = {} while f and #l < 64 do table.insert(l, 1, f) if f.trs and rawequal(f.tre, f.val) then break end f = f.from end
    a = {} for _, g in ipairs(l) do a[#a + 1] = g.trs and rawequal(g.tre, g.val) and g.trs or g.eco or false a[#a + 1] = g.lost and -(g.line or 0) or g.line or 0 end
    if M.tasknever then fl = fl | 2 end end
  local ok, snap
  if a then ok, snap = pcall(host.trace, e, fl, table.unpack(a)) else ok, snap = pcall(host.trace, e, fl) end
  if cur then cur.trs, cur.tre = ok and snap or nil, e end end
-- a catch took the error: the trace and the task it came from are forgotten
function M.untrace() M.pendtr = nil if M.taskof ~= nil then M.taskerr, M.taskof, M.tasknever = nil, nil, nil end end
-- the try bodies running, per coroutine, innermost last: true (a catch takes every error), the catches' test by kind
-- (takes), or false (finally only). An error one of them takes needs no trace: tracing it would cost each caught error
M.TS = setmetatable({}, {__mode = "k"})
function M.escapes(e)
  local st = M.TS[coroutine.running()]
  if st then for i = #st, 1, -1 do local t = st[i]
      if t == true then return false end
      if t then local ok, ce = pcall(caught, e) if ok then local ok2, y = pcall(t, ce) if ok2 and y then return false end end end end end
  return true end
function M.placedt(e) e = placed(e) if M.escapes(e) then M.traced(e) end return e end
-- as pcall, for a runtime block that runs the script's code, cleans up and raises its error again (db.use { },
-- useWriter { }, a task's body …): the error keeps the trace of where it was raised
function M.tpcall(f, ...) return xpcall(f, M.placedt, ...) end
-- exit and signals (control) go through catch at once, at both levels (spec/10). finally runs on them, in the main body
-- as in an async task, and on a task's cancellation (spec/16 §8.3); the main body's
-- finally blocks share the onExit budget (M.unwinding). At level 3 none runs on a signal (M.NOSIGFINALLY: the bridge is closed)
function M.runsfinally(e)
  if type(e) ~= "table" then return M.exitreq == true end
  if e.k == "cancel" then return true end
  if e.k == "exit" or e.k == "sig" and not M.NOSIGFINALLY then if M.unwinding then M.unwinding() end return true end
  return false end
-- the cancellation of another task, met by awaiting it, is catchable (as kotlinx's CancellationException): the catch
-- gets an Error of kind "cancelled"; the caller's own cancellation never is
function M.foreign(e) if type(e) == "table" and e.k == "cancel" and e.foreign then local f = M.SCHED and M.SCHED.current() return not (f and f.cancelreq) end end
-- a finally that runs on the way out of exit() or a signal: its own failure is told (as an onExit block's is) and the
-- exit goes on; a second signal takes over
M.hostewrite = function() end
-- exit() inside such a finally does not start a new exit: the first status wins
function M.finctl(finally, orig)
  local cs = M.cleanstate if cs then cs.n = cs.n + 1 end
  local ok, e = xpcall(finally, placed)
  if cs then cs.n = math.max(0, cs.n - 1) end
  if ok then return end
  if control(e) then
    if type(e) == "table" and e.k == "exit" and type(orig) == "table" and (orig.k == "exit" or orig.k == "sig") then return end
    error(e, 0) end
  local okm, t = pcall(tostring, luaerr(e)) M.hostewrite("finally: " .. (okm and t or "error") .. "\n") end
-- a finally run while an error goes on: an error of its own is traced afresh, even the same text (M.pendtr is set
-- aside, and back when the finally ends well); so is a task's kept part (f.trs, f.tre), which an error of the finally
-- with the same text would otherwise take as its own at the await
local function finerr(finally)
  local p, cur = M.pendtr, M.SCHED and M.SCHED.current()
  local trs, tre if cur then trs, tre = cur.trs, cur.tre cur.trs, cur.tre = nil, nil end
  M.pendtr = nil finally() M.pendtr = p
  if cur then cur.trs, cur.tre = trs, tre end end
function M.try(_)
  local running, TS, placedt = coroutine.running, M.TS, M.placedt
  return function(body, catch, finally, takes)  -- takes(e): one of the catch clauses (by kind) takes it
    -- e, v: a tag of return/break/continue from the body and the value. While the body runs this try is on M.TS
    local co = running() local st = TS[co] if not st then st = {} TS[co] = st end
    local n = #st + 1 st[n] = catch and (takes or true) or false
    local ok, e, v = xpcall(body, placedt)
    st[n] = nil
    if ok then if finally then finally() end return e, v end
    if catch and M.foreign(e) then local r = errval(e.msg, "cancelled") r.cls = "Cancelled" if takes and not takes(r) then if finally then finerr(finally) end error(e, 0) end
      M.untrace()
      local ok2, e2, v2 = xpcall(catch, M.placedt, r)
      if not ok2 and control(e2) then if finally and M.runsfinally(e2) then M.finctl(finally, e2) end error(e2, 0) end
      if finally then finerr(finally) end
      if not ok2 then error(e2, 0) end return e2, v2 end
    if control(e) then if finally and M.runsfinally(e) then M.finctl(finally, e) end error(e, 0) end
    local ce = catch and caught(e)               -- may be false or null: a thrown value is caught whatever it is
    if not catch or (takes and not takes(ce)) then if finally then finerr(finally) end error(e, 0) end
    M.untrace()
    local ok2, e2, v2 = xpcall(catch, M.placedt, ce)
    if not ok2 and control(e2) then if finally and M.runsfinally(e2) then M.finctl(finally, e2) end error(e2, 0) end
    if finally then finerr(finally) end
    if not ok2 then error(e2, 0) end return e2, v2 end end
M.D = D
return M
