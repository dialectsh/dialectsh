-- SPDX-License-Identifier: MIT
-- the exact value of number text, shared by the dsh compiler (literals, lib/fe_dsh.lua) and the runtime (s.toRational(),
-- lib/rt/dshcore.lua), so a literal and its text read alike: decimal text and p/q as a reduced p/q with p, q < 2^63
-- (spec/10-dsh.md "Numbers"). The bounds apply to the reduced value: 1/1073741824 printed as 30 decimal places reads back,
-- as does 10000000000000000000/10000000000000000000. Pure Lua (no I/O). MIT
--   decimal(ip, fr, ex, neg) -> p, q | nil   ip, fr: the digits before and after the point; ex: "" or the exponent text ([+-]digits)
--   fraction(a, b, neg) -> p, q | nil        a, b: digit strings; nil when b is 0 or the reduced value does not fit
--   neg: the text has a '-', so -2^63 fits as a whole number: math.mininteger, 1 (its magnitude as the word, unsigned)
--   shape(t) -> "decimal", sign, ip, fr, ex | "fraction", sign, a, b | nil   the grammar of number text, whatever its size
local M = {}
-- the one grammar of a number in text (the runtime's M.parse and M.numshape, the compiler's hints): spaces around; a
-- sign; digits, one optional .digits, at least one digit in these, an exponent with a digit; or a fraction a/b. Each
-- part is read once: one pattern with three optional digit runs would try every way to share a long run of digits
-- among them (cubic time on "000…0X")
function M.shape(t)
  local sg, a, b = t:match("^%s*([+-]?)(%d+)/(%d+)%s*$") if sg then return "fraction", sg, a, b end
  local sign = t:match("^%s*([+-]?)") local i = #t:match("^%s*[+-]?") + 1
  local ip = t:match("^%d*", i) i = i + #ip
  local fr = "" if t:byte(i) == 46 then fr = t:match("^%d*", i + 1) i = i + 1 + #fr end
  local ex = "" if t:find("^[eE]", i) then ex = t:match("^[+-]?%d*", i + 1) i = i + 1 + #ex
    if not ex:find("%d") then return nil end end
  if ip .. fr == "" or not t:find("^%s*$", i) then return nil end
  return "decimal", sign, ip, fr, ex end
local MAXI = math.maxinteger
-- wide numbers: 24-bit limbs, little-endian
local BM = (1 << 24) - 1
local function trim(r) while #r > 1 and r[#r] == 0 do r[#r] = nil end return r end
local function fromdec(s)                        -- digits -> limbs, six digits at a time
  local r = {0}
  for i = 1, #s, 6 do local chunk = s:sub(i, i + 5) local m, c = math.tointeger(10 ^ #chunk), math.tointeger(tonumber(chunk))
    for j = 1, #r do local v = r[j] * m + c r[j] = v & BM c = v >> 24 end
    while c > 0 do r[#r + 1] = c & BM c = c >> 24 end end
  return trim(r) end
local function iszero(a) return #a == 1 and a[1] == 0 end
local function cmp(a, b) if #a ~= #b then return #a < #b and -1 or 1 end
  for i = #a, 1, -1 do if a[i] ~= b[i] then return a[i] < b[i] and -1 or 1 end end return 0 end
local function sub(a, b) local r, c = {}, 0          -- a >= b
  for i = 1, #a do local v = a[i] - (b[i] or 0) - c if v < 0 then v, c = v + BM + 1, 1 else c = 0 end r[i] = v end return trim(r) end
local function shr1(a) local r, c = {}, 0 for i = #a, 1, -1 do local v = a[i] r[i] = (v >> 1) | (c << 23) c = v & 1 end return trim(r) end
local function shl(a, n) local r = {} for i = 1, #a do r[i] = a[i] end
  for _ = 1, n do local c = 0 for i = 1, #r do local v = (r[i] << 1) | c r[i] = v & BM c = v >> 24 end if c > 0 then r[#r + 1] = c end end return r end
local TWO63 = {0, 0, 1 << 15}                   -- 2^63 in limbs: the magnitude of -2^63
local function toint(a) if #a > 3 or (a[3] or 0) >= 1 << 15 then return nil end return ((a[3] or 0) << 48) | ((a[2] or 0) << 24) | a[1] end   -- nil past 2^63 - 1
local function gcd(a, b)                         -- binary gcd (a, b > 0)
  local k = 0
  while a[1] & 1 == 0 and b[1] & 1 == 0 do a, b, k = shr1(a), shr1(b), k + 1 end
  while a[1] & 1 == 0 do a = shr1(a) end
  repeat while b[1] & 1 == 0 do b = shr1(b) end
    if cmp(a, b) > 0 then a, b = b, a end b = sub(b, a) until iszero(b)
  return shl(a, k) end
local function div(a, d)                         -- a // d for wide d > 0, a bit at a time (d divides a here)
  local q, r = {0}, {0}
  for i = #a, 1, -1 do for s = 23, 0, -1 do
    r = shl(r, 1) r[1] = r[1] | ((a[i] >> s) & 1) q = shl(q, 1)
    if cmp(r, d) >= 0 then r = sub(r, d) q[1] = q[1] | 1 end end end
  return trim(q) end
local LONG = 120                                 -- digits a component may have before the gcd: past it, a refusal (loud)
function M.fraction(a, b, neg)
  a, b = a:gsub("^0+", ""), b:gsub("^0+", "")
  if b == "" then return nil end if a == "" then return 0, 1 end
  if #a <= 18 and #b <= 18 then local x, y = math.tointeger(tonumber(a)), math.tointeger(tonumber(b))   -- both below 2^63
    local g, h = x, y while h ~= 0 do g, h = h, g % h end return x // g, y // g end
  if #a > LONG or #b > LONG then return nil end
  local A, B = fromdec(a), fromdec(b)
  local g = gcd(A, B)
  if not (#g == 1 and g[1] == 1) then A, B = div(A, g), div(B, g) end
  local p, q = toint(A), toint(B)
  if neg and not p and q == 1 and cmp(A, TWO63) == 0 then return math.mininteger, 1 end
  if not p or not q then return nil end
  return p, q end
-- digits × 10^e: trailing zeros go to e; a zero significand is 0 whatever the exponent ("0e1000000"); the exponent counts
-- its significant digits only ("1e+000001" is 10). With e >= 0 the integer must fit; with e < 0 the reduced denominator
-- 10^-e / gcd(d, 10^-e) is at least 2^-e (d is not a multiple of 10), so -e <= 62, and the numerator d / gcd is at most
-- 2^63 with gcd up to 5^62, so d has at most 63 digits: both are checked before any wide work
function M.decimal(ip, fr, ex, neg)
  local digits = (ip .. fr):gsub("^0+", "") if digits == "" then return 0, 1 end
  local e = 0
  if ex ~= "" then local sg, ed = ex:match("^([+-]?)(%d+)$") if not sg then return nil end
    ed = ed:gsub("^0+", "") if #ed > 9 then return nil end
    e = (math.tointeger(tonumber(ed ~= "" and ed or "0"))) * (sg == "-" and -1 or 1) end
  e = e - #fr
  -- (the trailing zeros counted from the end once: an unanchored "0*$" retries each run of zeros inside the digits)
  local z = 0 while digits:byte(#digits - z) == 48 do z = z + 1 end digits, e = digits:sub(1, #digits - z), e + z
  if e >= 0 then if #digits + e > 19 then return nil end
    local t = digits .. ("0"):rep(e) local p = math.tointeger(tonumber(t))
    if not p then if neg and t == "9223372036854775808" then return math.mininteger, 1 end return nil end return p, 1 end
  if -e > 62 or #digits > 63 then return nil end
  return M.fraction(digits, "1" .. ("0"):rep(-e)) end
return M
