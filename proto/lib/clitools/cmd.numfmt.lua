-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- numfmt: convert numbers to and from human-readable sizes, with Debian 13's numfmt(1) behaviour (coreutils 9.7).
-- Written from a behaviour description and black-box runs of Debian's tool; the code is our own.
--
-- Values are computed in the arithmetic Debian's results depend on: binary floating point with a 64-bit significand
-- (IEEE 754 extended format: exponents down to 2^-16445 with gradual underflow, overflow beyond 2^16384), rounded to
-- nearest, ties to even, after every + - * /. It is implemented below on small unsigned big integers (24-bit limbs),
-- so every result is exact before its one rounding. Printing is exact: the decimal digits of a binary value, rounded
-- half to even. Rounding a value to an integer (--round) is exact too.
local cli = require "clilib.cli"
local opt = require "clilib.opt"
local stream = require "clilib.stream"
local text = require "clilib.text"
local Q = require "clilib.quote"
local loc = require "clilib.locale"

local c = cli.new("numfmt", { usage = 1, failure = 1, try_full = true })

---------------------------------------------------------------------------------------------------------------------
-- unsigned big integers: little-endian arrays of 24-bit limbs, no leading zero limbs ({} is zero)
local LB = 24
local LBASE = 1 << LB
local LMASK = LBASE - 1

local function trim(a)
  local n = #a
  while n > 0 and a[n] == 0 do a[n] = nil; n = n - 1 end
  return a
end
local function bint(n)                       -- from a Lua integer >= 0
  local a = {}
  while n > 0 do a[#a + 1] = n & LMASK; n = n >> LB end
  return a
end
local function bcmp(a, b)
  if #a ~= #b then return #a < #b and -1 or 1 end
  for i = #a, 1, -1 do
    if a[i] ~= b[i] then return a[i] < b[i] and -1 or 1 end
  end
  return 0
end
local function badd(a, b)
  local r, carry = {}, 0
  for i = 1, math.max(#a, #b) do
    local t = (a[i] or 0) + (b[i] or 0) + carry
    r[i] = t & LMASK; carry = t >> LB
  end
  if carry > 0 then r[#r + 1] = carry end
  return r
end
local function bsub(a, b)                    -- a - b, a >= b
  local r, borrow = {}, 0
  for i = 1, #a do
    local t = a[i] - (b[i] or 0) - borrow
    if t < 0 then t = t + LBASE; borrow = 1 else borrow = 0 end
    r[i] = t
  end
  return trim(r)
end
local function bmuladd(a, k, add)            -- a * k + add, 0 <= k, add < 2^24
  local r, carry = {}, add or 0
  for i = 1, #a do
    local t = a[i] * k + carry
    r[i] = t & LMASK; carry = t >> LB
  end
  while carry > 0 do r[#r + 1] = carry & LMASK; carry = carry >> LB end
  return trim(r)
end
local function bmul(a, b)
  if #a == 0 or #b == 0 then return {} end
  local r = {}
  for i = 1, #a + #b do r[i] = 0 end
  for i = 1, #a do
    local ai = a[i]
    if ai ~= 0 then
      local carry = 0
      for j = 1, #b do
        local t = r[i + j - 1] + ai * b[j] + carry
        r[i + j - 1] = t & LMASK; carry = t >> LB
      end
      local k = i + #b
      while carry > 0 do
        local t = r[k] + carry
        r[k] = t & LMASK; carry = t >> LB; k = k + 1
      end
    end
  end
  return trim(r)
end
local function bshl(a, n)
  if #a == 0 then return {} end
  local w, s = n // LB, n % LB
  local r = {}
  for i = 1, w do r[i] = 0 end
  if s == 0 then
    for i = 1, #a do r[w + i] = a[i] end
  else
    local carry = 0
    for i = 1, #a do
      local t = (a[i] << s) | carry
      r[w + i] = t & LMASK; carry = t >> LB
    end
    if carry > 0 then r[w + #a + 1] = carry end
  end
  return r
end
local function bshr(a, n)
  local w, s = n // LB, n % LB
  local r = {}
  for i = w + 1, #a do
    local v = a[i] >> s
    if s > 0 then v = v | (((a[i + 1] or 0) << (LB - s)) & LMASK) end
    r[i - w] = v
  end
  return trim(r)
end
local function bbitlen(a)
  local n = #a
  if n == 0 then return 0 end
  local t, k = a[n], 0
  while t > 0 do k = k + 1; t = t >> 1 end
  return (n - 1) * LB + k
end
local function bbit(a, i)                    -- bit i (0 = lowest)
  if i < 0 then return 0 end
  return ((a[i // LB + 1] or 0) >> (i % LB)) & 1
end
local function blowzero(a, n)                -- bits 0 .. n-1 all zero
  local w = n // LB
  for i = 1, math.min(w, #a) do if a[i] ~= 0 then return false end end
  local s = n % LB
  return s == 0 or ((a[w + 1] or 0) & ((1 << s) - 1)) == 0
end
local function bdivsmall(a, d)               -- quotient, remainder; 0 < d < 2^24
  local q, r = {}, 0
  for i = #a, 1, -1 do
    local t = (r << LB) | a[i]
    q[i] = t // d; r = t % d
  end
  return trim(q), r
end
local function bdivmod(a, b)                 -- quotient, remainder; b > 0 (shift and subtract)
  if bcmp(a, b) < 0 then return {}, a end
  local sh = bbitlen(a) - bbitlen(b)
  local d, r, q = bshl(b, sh), a, {}
  for s = sh, 0, -1 do
    if bcmp(r, d) >= 0 then
      r = bsub(r, d)
      local w = s // LB + 1
      for k = #q + 1, w do q[k] = 0 end
      q[w] = q[w] | (1 << (s % LB))
    end
    if s > 0 then d = bshr(d, 1) end
  end
  return trim(q), r
end
local function bdec(a)                       -- decimal digits
  if #a == 0 then return "0" end
  local parts, x, r = {}, a, nil
  while #x > 0 do x, r = bdivsmall(x, 10000000); parts[#parts + 1] = r end
  local out = { tostring(parts[#parts]) }
  for i = #parts - 1, 1, -1 do out[#out + 1] = ("%07d"):format(parts[i]) end
  return table.concat(out)
end
local function bfromdec(s)                   -- decimal digits -> big integer
  local a = {}
  for i = 1, #s, 6 do
    local chunk = s:sub(i, i + 5)
    a = bmuladd(a, 10 ^ #chunk // 1 | 0, tonumber(chunk))
  end
  return a
end
local powcache = { [5] = {}, [10] = {} }
local function bpow(base, n)                 -- base^n (base 5 or 10), by squaring
  local t = powcache[base]
  if t[n] then return t[n] end
  local r, b, k = { 1 }, bint(base), n
  while k > 0 do
    if k & 1 == 1 then r = bmul(r, b) end
    k = k >> 1
    if k > 0 then b = bmul(b, b) end
  end
  t[n] = r
  return r
end

---------------------------------------------------------------------------------------------------------------------
-- extended binary floating point: { neg = bool, m = significand (big integer, 64 bits when normal), q = exponent of
-- its lowest bit } (value (-1)^neg * m * 2^q), or { neg = bool, inf = true }
local QMIN = -16445                          -- the lowest bit a value can have (smallest subnormal)
local QMAX = 16384 - 64                      -- a 64-bit significand with a higher lowest bit is >= 2^16384

local function enew(neg, m, q) return { neg = neg, m = m, q = q } end
-- the value (-1)^neg * M * 2^e, rounded to the format (to nearest, ties to even)
local function eround(neg, M, e)
  if #M == 0 then return enew(neg, {}, 0) end
  local q = e + bbitlen(M) - 64
  if q < QMIN then q = QMIN end
  local m
  if q <= e then
    m = bshl(M, e - q)
  else
    local sh = q - e
    m = bshr(M, sh)
    if bbit(M, sh - 1) == 1 and (bbit(m, 0) == 1 or not blowzero(M, sh - 1)) then
      m = badd(m, { 1 })
      if bbitlen(m) > 64 then m = bshr(m, 1); q = q + 1 end
    end
  end
  if #m == 0 then return enew(neg, {}, 0) end
  if q > QMAX then return { neg = neg, inf = true } end
  return enew(neg, m, q)
end
local function eint(n) return eround(false, bint(n), 0) end
local function eiszero(x) return not x.inf and #x.m == 0 end
local NOTNUM = {}                            -- raised for inf - inf, 0 * inf, x / 0
local function eadd(x, y)
  if x.inf or y.inf then
    if x.inf and y.inf and x.neg ~= y.neg then error(NOTNUM, 0) end
    return x.inf and x or y
  end
  local xz, yz = #x.m == 0, #y.m == 0
  if xz and yz then return enew(x.neg and y.neg, {}, 0) end
  if xz then return y end
  if yz then return x end
  if x.q < y.q then x, y = y, x end
  local my, ey = y.m, y.q
  -- a far smaller y only decides the rounding direction: any tiny non-zero stand-in rounds the same way
  if x.q - ey > 200 then my, ey = { 1 }, x.q - 200 end
  local mx = bshl(x.m, x.q - ey)
  if x.neg == y.neg then return eround(x.neg, badd(mx, my), ey) end
  local cmp = bcmp(mx, my)
  if cmp == 0 then return enew(false, {}, 0) end
  if cmp > 0 then return eround(x.neg, bsub(mx, my), ey) end
  return eround(y.neg, bsub(my, mx), ey)
end
local function eneg(x) return { neg = not x.neg, m = x.m, q = x.q, inf = x.inf } end
local function eabs(x) return { neg = false, m = x.m, q = x.q, inf = x.inf } end
local function esub(x, y) return eadd(x, eneg(y)) end
local function emul(x, y)
  local neg = x.neg ~= y.neg
  if x.inf or y.inf then
    if eiszero(x) or eiszero(y) then error(NOTNUM, 0) end
    return { neg = neg, inf = true }
  end
  if #x.m == 0 or #y.m == 0 then return enew(neg, {}, 0) end
  return eround(neg, bmul(x.m, y.m), x.q + y.q)
end
local function ediv(x, y)
  local neg = x.neg ~= y.neg
  if y.inf then
    if x.inf then error(NOTNUM, 0) end
    return enew(neg, {}, 0)
  end
  if #y.m == 0 then error(NOTNUM, 0) end
  if x.inf then return { neg = neg, inf = true } end
  if #x.m == 0 then return enew(neg, {}, 0) end
  -- a quotient of at least 67 bits, plus one sticky bit for a non-zero remainder
  local s = math.max(0, 67 + bbitlen(y.m) - bbitlen(x.m))
  local qt, r = bdivmod(bshl(x.m, s), y.m)
  local e = x.q - y.q - s
  if #r > 0 then qt = bmuladd(qt, 2, 1); e = e - 1 end
  return eround(neg, qt, e)
end
local function ecmpabs(x, y)                 -- finite values
  local xz, yz = #x.m == 0, #y.m == 0
  if xz or yz then return (xz and 0 or 1) - (yz and 0 or 1) end
  local tx, ty = bbitlen(x.m) + x.q, bbitlen(y.m) + y.q
  if tx ~= ty then return tx < ty and -1 or 1 end
  local q = math.min(x.q, y.q)
  return bcmp(bshl(x.m, x.q - q), bshl(y.m, y.q - q))
end

local E1, E10 = eint(1), eint(10)
local epowcache = {}
local function epow(base, n)                 -- base^n as n factors multiplied left to right, each product rounded
  local t = epowcache[base]
  if not t then t = { [0] = E1 }; epowcache[base] = t end
  if t[n] then return t[n] end
  local k = #t
  local b = eint(base)
  while k < n do
    if t[k].inf then return t[k] end
    t[k + 1] = emul(t[k], b); k = k + 1
  end
  return t[n]
end

local ROUND = {}                             -- the --round methods: whether to add 1 to the magnitude
ROUND["up"] = function(neg) return not neg end
ROUND["down"] = function(neg) return neg end
ROUND["from-zero"] = function() return true end
ROUND["towards-zero"] = function() return false end
-- an integer near x by METHOD, exactly (nearest: halves away from zero)
local function eroundint(x, method)
  if x.inf then return x end
  if #x.m == 0 then return enew(false, {}, 0) end   -- an integer result of zero is +0
  if x.q >= 0 then return x end
  local k = -x.q
  local ip = bshr(x.m, k)
  local up
  if blowzero(x.m, k) then up = false
  elseif method == "nearest" then up = bbit(x.m, k - 1) == 1
  else up = ROUND[method](x.neg) end
  if up then ip = badd(ip, { 1 }) end
  return eround(x.neg and #ip > 0, ip, 0)
end

-- the exact decimal value of x with N digits after the point, rounded half to even, as three parts: the sign and
-- integer digits, the fraction digits worked out, the number of zeros that follow them (N - #fraction)
local function efixed(x, N)
  local sign = x.neg and "-" or ""
  if x.inf then return sign .. "inf", "", 0, true end
  if #x.m == 0 then return sign .. "0", "", N end
  if x.q >= 0 then return sign .. bdec(bshl(x.m, x.q)), "", N end
  local k = -x.q
  local n = math.min(N, k)                   -- beyond k digits the decimal expansion is all zeros
  local z = bmul(x.m, bpow(5, n))            -- x * 10^n = m * 5^n / 2^(k - n)
  local sh = k - n
  local ip = bshr(z, sh)
  if sh > 0 and bbit(z, sh - 1) == 1 and (bbit(ip, 0) == 1 or not blowzero(z, sh - 1)) then ip = badd(ip, { 1 }) end
  local d = bdec(ip)
  if n == 0 then return sign .. d, "", N end
  if #d <= n then d = ("0"):rep(n - #d + 1) .. d end
  return sign .. d:sub(1, #d - n), d:sub(#d - n + 1), N - n
end
local function efixedstr(x, N)
  local ip, fr, zeros, inf = efixed(x, N)
  if inf or N == 0 then return ip end
  return ip .. "." .. fr .. ("0"):rep(zeros)
end
-- x with 6 significant digits, as C's %g shows it
local function eshort(x)
  local sign = x.neg and "-" or ""
  if x.inf then return sign .. "inf" end
  if #x.m == 0 then return sign .. "0" end
  local num, den = x.m, { 1 }
  if x.q >= 0 then num = bshl(num, x.q) else den = bshl(den, -x.q) end
  local function ge10(d)                     -- |x| >= 10^d
    if d >= 0 then return bcmp(num, bmul(den, bpow(10, d))) >= 0 end
    return bcmp(bmul(num, bpow(10, -d)), den) >= 0
  end
  local d = (bbitlen(num) - bbitlen(den)) * 30103 // 100000
  while not ge10(d) do d = d - 1 end
  while ge10(d + 1) do d = d + 1 end
  local p = 5 - d
  local nn, dd = num, den
  if p >= 0 then nn = bmul(nn, bpow(10, p)) else dd = bmul(dd, bpow(10, -p)) end
  local qt, r = bdivmod(nn, dd)
  local cmp = bcmp(bshl(r, 1), dd)
  if cmp > 0 or (cmp == 0 and bbit(qt, 0) == 1) then qt = badd(qt, { 1 }) end
  local ds = bdec(qt)
  if #ds > 6 then ds = ds:sub(1, 6); d = d + 1 end
  local s
  if d < -4 or d >= 6 then
    s = (ds:sub(1, 1) .. "." .. ds:sub(2)):gsub("0+$", ""):gsub("%.$", "")
    s = s .. ("e%s%02d"):format(d < 0 and "-" or "+", math.abs(d))
  elseif d >= 0 then
    s = (ds:sub(1, d + 1) .. "." .. ds:sub(d + 2)):gsub("0+$", ""):gsub("%.$", "")
  else
    s = ("0." .. ("0"):rep(-d - 1) .. ds):gsub("0+$", ""):gsub("%.$", "")
  end
  return sign .. s
end

---------------------------------------------------------------------------------------------------------------------
-- settings
local UNIT_LETTERS = "KMGTPEZYRQ"            -- powers 1 .. 10; "k" is also power 1
local function unit_power(ch)
  if ch == "k" then return 1 end
  if ch == "" or not ch:find("^%u$") then return nil end
  return UNIT_LETTERS:find(ch, 1, true)
end

local S = {
  from = "none", to = "none", round = "from-zero", invalid = "abort",
  from_unit = E1, to_unit = E1, padding = nil, suffix = nil, grouping = false, delim = nil, fields = nil,
  debug = false, header = 0, format = nil, zero = false,
}

local CHOICES = {
  from = { "none", "auto", "si", "iec", "iec-i" },
  to = { "none", "si", "iec", "iec-i" },
  round = { "up", "down", "from-zero", "towards-zero", "nearest" },
  invalid = { "abort", "fail", "warn", "ignore" },
}
local function q(s) return text.quote(s) end

-- an exact name or a unique prefix of one; else the error with the list of valid names
local function choose(value, key)
  local list, hit, n = CHOICES[key], nil, 0
  for _, name in ipairs(list) do
    if name == value then return name end
    if value ~= "" and name:sub(1, #value) == value then hit = name; n = n + 1 end
  end
  if n == 1 then return hit end
  io.stdout:flush()
  local lines = { ("numfmt: %s argument %s for %s\nValid arguments are:\n"):format(n == 0 and value ~= "" and "invalid" or "ambiguous",
    q(value), q("--" .. key)) }
  for _, name in ipairs(list) do lines[#lines + 1] = "  - " .. q(name) .. "\n" end
  c:err(table.concat(lines))
  c:usage()
end

-- decimal digits as an unsigned 64-bit number: value (wrapped Lua integer) and whether it is >= 2^64 - 1
local MAXU = "18446744073709551615"
local function digits_value(d)
  local s = d:gsub("^0+", "")
  local big = #s > #MAXU or (#s == #MAXU and s >= MAXU)
  local v = 0
  for i = 1, #s do v = v * 10 + (s:byte(i) - 48) end
  return v, big
end
local function isspace(ch) return ch == " " or ch == "\t" or ch == "\n" or ch == "\v" or ch == "\f" or ch == "\r" end

-- --from-unit / --to-unit: [blanks][digits][letter[i]], 1 .. 2^64-1 -> extended value
local function parse_unit_size(s)
  local i = 1
  while isspace(s:sub(i, i)) do i = i + 1 end
  if s:sub(i, i) == "+" then i = i + 1 end
  local d, letter, ii = s:match("^(%d*)(%a?)(i?)$", i)
  if i > 1 and d == "" then d = nil end      -- a letter alone only as the whole text: blanks or a sign need digits
  local n
  if d then
    if d == "" then n = { 1 } else n = bfromdec(d) end
    if letter ~= "" then
      local p = unit_power(letter)
      if not p then d = nil
      else n = bmul(n, ii == "i" and bshl({ 1 }, 10 * p) or bpow(10, 3 * p)) end
    elseif ii ~= "" then d = nil end
  end
  if not d or (d == "" and letter == "") or #n == 0 or bcmp(n, bfromdec(MAXU)) > 0 then
    c:die("invalid unit size: %s", q(s))
  end
  return eround(false, n, 0)
end

-- a signed decimal with leading blanks, saturated to the 64-bit range: value | nil
local function parse_signed(s)
  local sign, d = s:match("^[ \t\n\v\f\r]*([+-]?)(%d+)$")
  if not d then return nil end
  local v, big = digits_value(d)
  local huge = big or v < 0
  if sign == "-" then
    if huge then return math.mininteger end
    return -v
  end
  if huge then return math.maxinteger end
  return v
end

---------------------------------------------------------------------------------------------------------------------
-- --field: N, N-, N-M, -M, - separated by "," space or tab -> list of { lo, hi } (hi nil: to the end)
local FIELD_CAP = 1 << 62                   -- no line has as many fields: larger numbers act the same
local function parse_field_list(s)
  local function bad(fmt, ...) c:warn(fmt, ...); c:usage() end
  if s == "" then bad("fields are numbered from 1") end
  local ranges = {}
  local i, n = 1, #s
  while true do
    -- one item up to the next separator
    local j = i
    while j <= n and not s:sub(j, j):find("[, \t]") do j = j + 1 end
    local item = s:sub(i, j - 1)
    if item == "" then bad("fields are numbered from 1") end
    local k, lo, hi, dash = 1, nil, nil, false
    local function number()
      local d = item:match("^%d+", k)
      if not d then return nil end
      k = k + #d
      local v, big = digits_value(d)
      if big then bad("field number %s is too large", q(d)) end
      return v
    end
    lo = number()
    if item:sub(k, k) == "-" then
      dash = true; k = k + 1
      hi = number()
    end
    if k <= #item then
      if item:sub(k, k) == "-" then bad("invalid field range") end
      bad("invalid field value %s", q(item:sub(k) .. s:sub(j)))
    end
    if lo == 0 or (not dash and lo == nil) then bad("fields are numbered from 1") end
    if dash and hi == 0 then bad("invalid decreasing range") end
    if lo and hi and math.ult(hi, lo) then bad("invalid decreasing range") end
    local function cap(v) if v and (v < 0 or v > FIELD_CAP) then return FIELD_CAP end return v end
    if dash then ranges[#ranges + 1] = { cap(lo) or 1, cap(hi) }
    else ranges[#ranges + 1] = { cap(lo), cap(lo) } end
    if j > n then break end
    i = j + 1
    if i > n then bad("fields are numbered from 1") end
  end
  return ranges
end
local function selected(idx)
  for _, r in ipairs(S.fields) do
    if idx >= r[1] and (r[2] == nil or idx <= r[2]) then return true end
  end
  return false
end

---------------------------------------------------------------------------------------------------------------------
-- --format: PREFIX %[flags][width][.precision]f SUFFIX
local function parse_format(f)
  local i, n, kept = 1, #f, 0
  while i <= n do
    if f:sub(i, i) == "%" then
      if f:sub(i + 1, i + 1) ~= "%" then break end
      i = i + 2
    else i = i + 1 end
    kept = kept + 1
  end
  if i > n then c:die("format %s has no %% directive", q(f)) end
  local F = { prefix = f:sub(1, kept) }
  i = i + 1
  while true do
    local ch = f:sub(i, i)
    if ch == "'" then F.grouping = true
    elseif ch == "0" then F.zero = true
    elseif ch ~= " " then break end
    i = i + 1
  end
  -- width, as strtol: blanks, a sign, digits; saturated
  local ws, wsign, wd = f:match("^([ \t\n\v\f\r]*)([+-]?)(%d+)", i)
  if wd then
    local v, big = digits_value(wd)
    big = big or v < 0
    if wsign == "-" then F.width = big and math.mininteger or -v else F.width = big and math.maxinteger or v end
    i = i + #ws + #wsign + #wd
    if S.debug and S.padding then c:warn("--format padding overriding --padding") end
  end
  if i > n then c:die("format %s ends in %%", q(f)) end
  if f:sub(i, i) == "." then
    i = i + 1
    local ch = f:sub(i, i)
    if ch == " " or ch == "\t" or ch == "+" then c:die("invalid precision in format %s", q(f)) end
    local ps, psign, pd = f:match("^([\n\v\f\r]*)(%-?)(%d*)", i)
    if pd == "" then
      F.precision = 0; i = i + #ps          -- no digits: strtol read nothing
      if psign ~= "" then F.precision = 0 end
    else
      local v, big = digits_value(pd)
      if big or v < 0 then c:die("invalid precision in format %s", q(f)) end
      if psign == "-" and v ~= 0 then c:die("invalid precision in format %s", q(f)) end
      F.precision = v; i = i + #ps + #psign + #pd
    end
  end
  if f:sub(i, i) ~= "f" then c:die("invalid format %s, directive must be %%[0]['][-][N][.][N]f", q(f)) end
  i = i + 1
  local j = i
  while j <= n do
    if f:sub(j, j) == "%" then
      if f:sub(j + 1, j + 1) ~= "%" then c:die("format %s has too many %% directives", q(f)) end
      j = j + 2
    else j = j + 1 end
  end
  F.suffix = f:sub(i)
  return F
end

---------------------------------------------------------------------------------------------------------------------
-- output, buffered by stdio; a failed write is remembered (clilib.cli reports it at the end)
local wfailed = false
local function out(s)
  if s ~= "" and not wfailed then
    if not io.stdout:write(s) then wfailed = true end
  end
end
local function outrep(ch, count)            -- count copies of ch; stops at a failed write
  local chunk = ch:rep(65536)
  while count > 0 and not wfailed do
    local k = math.min(count, 65536)
    out(k == 65536 and chunk or ch:rep(k))
    count = count - k
  end
end

local utf8_locale = loc.codeset() == "UTF-8"
-- display width of the unit letter and --suffix text; nil when it has a character the locale cannot print
local function text_width(s)
  local w, i = 0, 1
  while i <= #s do
    if utf8_locale then
      local len, cp = Q.mbrtoc32(s, i, #s)
      if not len then return nil end
      local cw = Q.width(cp)
      if cw < 0 then return nil end
      w = w + cw; i = i + len
    else
      local b = s:byte(i)
      if b < 32 or b >= 127 then return nil end
      w = w + 1; i = i + 1
    end
  end
  return w
end

---------------------------------------------------------------------------------------------------------------------
-- conversion of one field. A failure returns nil and the message.
local DEC_LIMIT, DEC_WARN = 33, 18

-- the number in text t (a field, any --suffix removed). more(): what follows the field's end in memory, for the case
-- of a number followed by blanks up to that end. -> value, precision | nil, msg
local function parse_number(t, more)
  local i = 1
  while true do
    local ch = t:sub(i, i)
    if ch ~= " " and ch ~= "\t" then break end
    i = i + 1
  end
  local shown = t:sub(i)                     -- messages show the field without its leading blanks
  local neg = false
  if t:sub(i, i) == "-" then neg = true; i = i + 1 end
  local ip = t:match("^%d*", i); i = i + #ip
  local fp
  local point = false
  if t:sub(i, i) == "." then
    fp = t:match("^%d*", i + 1)
    if fp ~= "" then i = i + 1 + #fp
    elseif t:sub(i + 1, i + 1) == "." then fp = nil; point = true; i = i + 1   -- "1..": the second point is a suffix
    else return nil, ("invalid number: %s"):format(q(shown)) end
  end
  if ip == "" and not fp and not point then return nil, ("invalid number: %s"):format(q(shown)) end
  local sig_i, sig_f = #ip:gsub("^0+", ""), fp and #fp:gsub("^0+", "") or 0
  if sig_i > DEC_LIMIT or sig_f > DEC_LIMIT then return nil, ("value too large to be converted: %s"):format(q(shown)) end
  -- the value: the integer part digit by digit, then the fraction digits as an integer over 10^count
  local I = enew(false, {}, 0)
  for k = 1, #ip do I = eadd(emul(I, E10), eint(ip:byte(k) - 48)) end
  local v
  if fp then
    local F = enew(false, {}, 0)
    for k = 1, #fp do F = eadd(emul(F, E10), eint(fp:byte(k) - 48)) end
    F = ediv(F, epow(10, #fp))
    if neg then v = esub(eneg(I), F) else v = eadd(I, F) end
  else
    v = neg and eneg(I) or I
  end
  local prec = fp and #fp or 0
  local warn = sig_i > DEC_WARN or sig_f > DEC_WARN
  -- a unit suffix
  if i > #t then return v, prec, warn end
  local j = i
  while t:sub(j, j) == " " or t:sub(j, j) == "\t" do j = j + 1 end
  local power, rest, follow
  if j > #t then
    -- blanks up to the field's end
    if S.from == "none" then return nil, ("input %s has a suffix; select its units with --from"):format(q(shown)) end
    follow = more()
    if not follow then return nil, ("invalid suffix in input: %s"):format(q(shown)) end
    power, rest = 0, follow
  else
    local ch = t:sub(j, j)
    power = unit_power(ch)
    if not power then return nil, ("invalid suffix in input: %s"):format(q(shown)) end
    if S.from == "none" then return nil, ("input %s has a suffix; select its units with --from"):format(q(shown)) end
    rest = t:sub(j + 1)
  end
  local base = 1000
  if S.from == "iec" then base = 1024
  elseif S.from == "auto" then
    if rest:sub(1, 1) == "i" then base = 1024; rest = rest:sub(2) end
  elseif S.from == "iec-i" then
    if rest:sub(1, 1) ~= "i" then return nil, ("input %s needs an 'i' after its unit letter"):format(q(shown)) end
    base = 1024; rest = rest:sub(2)
  end
  if rest ~= "" then return nil, ("invalid suffix in input %s: %s"):format(q(shown), q(rest)) end
  return emul(v, epow(base, power)), 0, warn
end

-- the converted text of value v: list of pieces (strings, or { char, count })
local function render(v, prec_in)
  local F = S.format or {}
  local v_in = v
  local P_user = F.precision
  local pieces, numtext
  local unit = ""
  if S.to == "none" then
    local X, t = 0, eabs(v)
    while ecmpabs(t, E10) >= 0 do t = ediv(t, E10); X = X + 1 end
    local P = P_user or prec_in
    if P > 18 - X then
      if P ~= 0 then
        return nil, ("cannot print '%s' at decimal precision %d for this magnitude; scale it with --to"):format(eshort(v), P)
      end
      return nil, ("cannot print '%s' without scaling; choose units with --to"):format(eshort(v))
    end
    local scale = epow(10, P)
    v = ediv(eroundint(emul(v, scale), S.round), scale)
    numtext = { efixed(v, P) }
    numtext.prec = P
  else
    local X, t = 0, eabs(v)
    while ecmpabs(t, E10) >= 0 do t = ediv(t, E10); X = X + 1 end
    if X > 32 then
      return nil, ("cannot scale '%s': supported magnitudes end at 999Q"):format(eshort(v))
    end
    local base = S.to == "si" and 1000 or 1024
    local B = eint(base)
    local power = 0
    while ecmpabs(v, B) >= 0 do v = ediv(v, B); power = power + 1 end
    local A
    if P_user then A = math.min(3 * power, P_user)
    else A = ecmpabs(v, E10) < 0 and 1 or 0 end
    local scale = epow(10, A)
    v = ediv(eroundint(emul(v, scale), S.round), scale)
    if ecmpabs(v, B) >= 0 then v = ediv(v, B); power = power + 1 end
    local P
    if P_user then
      P = P_user & 0xffffffff
      if P >= 0x80000000 then P = 6 end
    else
      P = (not eiszero(v) and ecmpabs(v, E10) < 0 and power > 0) and 1 or 0
    end
    numtext = { efixed(v, P) }
    numtext.prec = P
    if power == 1 and S.to == "si" then unit = "k"
    elseif power >= 1 and power <= 10 then unit = UNIT_LETTERS:sub(power, power)
    elseif power > 10 then unit = "(error)" end
    if S.to == "iec-i" and power > 0 then unit = unit .. "i" end
  end
  -- the number's text: sign and integer digits, fraction, zeros
  local ip, fr, zeros = numtext[1], numtext[2], numtext[3]
  local P = numtext.prec
  local len = #ip + (P > 0 and 1 + P or 0)
  local zpad = 0
  if F.zero and F.width and F.width > 0 then
    zpad = math.max(0, math.min(F.width, 0x7fffffff) - len)
  end
  if len + zpad + #unit > 0x7fffffff then
    c:die("failed to prepare value '%s' for printing", efixedstr(v_in, 6))
  end
  pieces = {}
  local sign = ip:sub(1, 1) == "-" and "-" or ""
  if zpad > 0 then
    pieces[#pieces + 1] = sign
    pieces[#pieces + 1] = { "0", zpad }
    ip = ip:sub(#sign + 1)
  end
  pieces[#pieces + 1] = ip
  if P > 0 then
    pieces[#pieces + 1] = "." .. fr
    if zeros > 0 then pieces[#pieces + 1] = { "0", zeros } end
  end
  pieces.len = len + zpad
  pieces.unit = unit
  return pieces
end

---------------------------------------------------------------------------------------------------------------------
local status = 0
local any_failed = false

-- convert field text `raw` (field number idx); more(): see parse_number. Writes the result, or the field unchanged.
local function convert_field(raw, t, idx, more, on_suffix)
  if S.suffix and #t > #S.suffix and t:sub(-#S.suffix) == S.suffix then
    t = t:sub(1, #t - #S.suffix)
    raw = raw:sub(1, #raw - #S.suffix)
    if on_suffix then on_suffix(#t) end
  end
  local v, prec, warn = parse_number(t, more)
  local shown = t:match("^[ \t]*(.*)$")
  local pieces, msg
  if v then
    v = ediv(emul(v, S.from_unit), S.to_unit)
    if v.inf then c:die("the value of %s is not finite", q(shown)) end
    if warn and S.debug then c:warn("large input value %s: possible precision loss", q(shown)) end
    pieces, msg = render(v, prec)
  else
    msg = prec
  end
  if not pieces then
    any_failed = true
    if S.invalid == "abort" then c:fail(2, "%s", msg) end
    if S.invalid ~= "ignore" then c:warn("%s", msg) end
    if S.invalid == "fail" then status = 2 end
    out(raw)
    return
  end
  -- padding: the width of the whole (number, unit, --suffix)
  local tail = pieces.unit .. (S.suffix or "")
  local width = 0
  local F = S.format or {}
  if F.width then width = F.width
  elseif S.padding then width = S.padding
  elseif not S.delim and (idx > 1 or t:find("^[ \t]")) then width = #t end
  local pad = 0
  if width ~= 0 then
    local tw = text_width(tail)
    if tw then
      local total = pieces.len + tw
      local w = width < 0 and (width == math.mininteger and math.maxinteger or -width) or width
      if w > total then pad = w - total end
    end
  end
  out(F.prefix or "")
  if pad > 0 and width > 0 then outrep(" ", pad) end
  for _, p in ipairs(pieces) do
    if type(p) == "table" then outrep(p[1], p[2]) else out(p) end
  end
  out(tail)
  if pad > 0 and width < 0 then outrep(" ", pad) end
  out(F.suffix or "")
end

---------------------------------------------------------------------------------------------------------------------
-- splitting a line into fields
local UBLANK = { ["\xe1\x9a\x80"] = true, ["\xe2\x81\x9f"] = true, ["\xe3\x80\x80"] = true }
for cp = 0x2000, 0x200a do if cp ~= 0x2007 then UBLANK[utf8.char(cp)] = true end end
local function blank_at(s, i)               -- length of the blank character at s[i], or nil
  local b = s:byte(i)
  if b == 32 or b == 9 or b == 10 then return 1 end
  if utf8_locale and b >= 0xe1 and b <= 0xe3 and UBLANK[s:sub(i, i + 2)] then return 3 end
  return nil
end

-- memory model for a number that ends in blanks (with -d and --from other than none): mem is the bytes the line
-- lies in, from position base + 1 on; what follows the line is what Debian's tool finds there (see decisions.md)
local mem, membase, memlimit
local function memset_nul(pos)              -- position in the line (1-based) becomes a NUL byte
  if not mem then return end
  local p = membase + pos
  mem = mem:sub(1, p - 1) .. "\0" .. mem:sub(p + 1)
end
local function memfrom(pos)                 -- the bytes from position pos of the line up to the next NUL; nil: unknown
  local p = membase + pos
  if p > memlimit then return nil end
  local e = mem:find("\0", p, true) or #mem + 1
  return mem:sub(p, e - 1)
end

-- Plain IEC sizes use powers of two and round away from zero. With at most
-- 15 digits, even the numerator for tenths fits in a signed integer.
local function iec_size(n)
  if n < 1024 then return tostring(n) end
  local div, power = 1024, 1
  while n >= div * 1024 do div, power = div * 1024, power + 1 end
  if n < 10 * div then
    local tenths = (10 * n + div - 1) // div
    if tenths < 100 then
      return (tenths // 10) .. "." .. (tenths % 10) .. UNIT_LETTERS:sub(power, power)
    end
  end
  local whole = (n + div - 1) // div
  if whole == 1024 then return "1.0" .. UNIT_LETTERS:sub(power + 1, power + 1) end
  return whole .. UNIT_LETTERS:sub(power, power)
end

local function process_line(line, term)
  if S.plain_iec and #line <= 15 and line:find("^%d+$") then
    out(iec_size(tonumber(line)) .. (term or ""))
    return
  end
  local cut = line:find("\0", 1, true)
  local txt = cut and line:sub(1, cut - 1) or line
  local idx, pos, n = 1, 1, #txt
  local quirk = S.delim and S.from ~= "none" and mem
  while true do
    local fstart, fend               -- field text txt[fstart .. fend - 1]; fend: the separator or the end
    local columns, first = 0, pos
    fstart = pos
    if S.delim then
      fend = txt:find(S.delim, pos, true) or n + 1
    else
      while first <= n do
        local len = blank_at(txt, first)
        if not len then break end
        columns = columns + (len == 1 and 1 or Q.width(utf8.codepoint(txt, first)))
        first = first + len
      end
      fend = first
      while fend <= n and not blank_at(txt, fend) do fend = fend + 1 end
    end
    local sepwidth = fend <= n and (S.delim and #S.delim or blank_at(txt, fend)) or 1
    if idx > 1 then out(S.delim or " ") end
    local raw = txt:sub(fstart, fend - 1)
    if quirk and fend <= n then memset_nul(fend) end
    if selected(idx) then
      local cutpos = fend + sepwidth - 1
      local function more()
        if not quirk then return "" end
        return memfrom(cutpos + 1)
      end
      local function on_suffix(len)
        cutpos = fstart + len
        if quirk then memset_nul(cutpos) end
      end
      -- Preserve the display width of leading blanks and keep raw for an invalid field.
      local t = raw
      convert_field(raw, t, idx, more, on_suffix)
    else
      out(raw)
    end
    if fend > n then break end
    -- Only an ASCII separator is consumed; a wide blank belongs to the
    -- following field and is rejected by the numeric parser.
    pos = fend + (S.delim and sepwidth or (sepwidth == 1 and 1 or 0))
    idx = idx + 1
  end
  if term then out(term) end
end

---------------------------------------------------------------------------------------------------------------------
local HELP = [[
Usage: numfmt [OPTION]... [NUMBER]...
Rewrite numbers to and from human-readable form: 1500000 as 1.5M, 4K as 4096 and so on.
Convert each NUMBER argument, or read standard input if no NUMBER is given.

  -d, --delimiter=X    split fields at the character X (default: runs of blanks)
      --field=FIELDS   convert these fields (default: 1); see FIELDS below
      --format=FORMAT  print with a printf-like FORMAT with one %f (see below);
                         any width, including a zero-filled width, overrides --padding
      --grouping       group digits using the current locale
      --from=UNIT      read numbers scaled by UNIT (default: none)
      --from-unit=N    one input number counts N (default: 1)
      --header[=N]     copy the first N lines unchanged (standard input only,
                         default N: 1), without their NUL terminators with -z
      --invalid=MODE   on a number that cannot be converted: abort (default),
                         fail, warn or ignore; see MODE below
      --padding=N      pad the output to N columns: right-aligned when N > 0,
                         left-aligned when N < 0 (default: as wide as the input
                         field when it was aligned with blanks)
      --round=METHOD   round with up, down, from-zero (default), towards-zero
                         or nearest
      --suffix=SUFFIX  append SUFFIX to the output; input numbers may end in it
      --to=UNIT        print numbers scaled to UNIT (default: none)
      --to-unit=N      one output number counts N (default: 1)
  -z, --zero-terminated  lines end with a NUL byte, not a newline
      --debug          print warnings about the conversion
      --help           show this help and exit
      --version        show the version and exit

UNIT is one of:
  none     no scaling; a suffix in the input is an error
  auto     (--from only) 1K = 1000, 1Ki = 1024, 1M = 1000000, 1Mi = 1048576 ...
  si       1K = 1000, 1M = 1000000 ... (K M G T P E Z Y R Q)
  iec      1K = 1024, 1M = 1048576 ...
  iec-i    1Ki = 1024, 1Mi = 1048576 ... (the "i" is written and required)
N for --from-unit and --to-unit may carry such a letter too (--to-unit=Ki).

FIELDS is a list of N (field N), N- (N to the last), N-M (N to M), -M (first to
M) or - (all), separated by commas or blanks.

FORMAT is text around one %f directive: %f, %10f (width 10, right-aligned),
%-10f (left-aligned), %010f (zero-filled), %.1f (one
decimal); they combine, e.g. %-8.2f.

MODE: abort stops at the first invalid number with exit status 2; fail goes on
and exits with status 2; warn goes on, reports and exits with status 0; ignore
goes on silently with status 0. The modes that continue print invalid fields
with the specified input suffix removed.

Examples:
  numfmt --to=iec 5242880                  prints 5.0M
  numfmt --from=si 2.5G                    prints 2500000000
  numfmt --from=iec --to=si 4K             prints 4.1k
  numfmt --to=iec-i --suffix=B 1536        prints 1.5KiB
  numfmt --round=down --to=si 1999         prints 1.9k
  numfmt --to=si --padding=8 72000         prints "     72k"
  numfmt --format=%08.2f 3.14159           prints 00003.15
  ls -l | numfmt --header --field=5 --to=iec
                                           shows the size column of ls -l in K, M, G
]]

local function main(argv)
  local spec = opt.spec {
    { "from", arg = true }, { "from-unit", arg = true }, { "to", arg = true }, { "to-unit", arg = true },
    { "round", arg = true }, { "padding", arg = true }, { "suffix", arg = true }, { "grouping" },
    { "d", "delimiter", arg = true }, { "field", arg = true }, { "debug" }, { "-debug" }, { "header", arg = "?" },
    { "format", arg = true }, { "invalid", arg = true }, { "z", "zero-terminated" }, { "help" }, { "version" },
  }
  -- operands with their place in argv: they are yielded in order; those after "--" (or, with POSIXLY_CORRECT, from
  -- the first operand on) are collected at the end and are the last arguments
  local operands, late = {}, {}
  local format_text
  local how = { mode = os.getenv("POSIXLY_CORRECT") and "+" or "-" }
  for row, value, _, at in opt.each(spec, argv, how, late) do
    if row == false then c:badopt(value) end
    local k = row.key
    if row.operand then operands[#operands + 1] = { value, at }
    elseif k == "from" or k == "to" or k == "round" or k == "invalid" then S[k] = choose(value, k)
    elseif k == "from-unit" then S.from_unit = parse_unit_size(value)
    elseif k == "to-unit" then S.to_unit = parse_unit_size(value)
    elseif k == "padding" then
      local v = parse_signed(value)
      if not v or v == 0 then c:die("invalid padding value %s", q(value)) end
      S.padding = v
    elseif k == "suffix" then S.suffix = value
    elseif k == "grouping" then S.grouping = true
    elseif k == "delimiter" then
      if #value > 1 and (not utf8_locale or utf8.len(value) ~= 1) then
        c:die("the delimiter must be a single character")
      end
      S.delim = value == "" and "\0" or value
    elseif k == "field" then
      if S.fields then c:die("multiple field specifications") end
      S.fields = parse_field_list(value)
    elseif k == "debug" or k == "-debug" then S.debug = true
    elseif k == "header" then
      if value == nil then S.header = 1
      else
        local d = value:match("^[ \t\n\v\f\r]*%+?(%d+)$")
        local v, big, digits
        if d then v, big = digits_value(d); digits = d:gsub("^0+", "") end
        if not d or v == 0 or (big and digits ~= MAXU) then c:die("invalid header value %s", q(value)) end
        S.header = (big or v < 0) and math.maxinteger or v
      end
    elseif k == "format" then format_text = value
    elseif k == "zero-terminated" then S.zero = true
    elseif k == "help" then io.stdout:write(HELP); c:exit(0)
    elseif k == "version" then io.stdout:write("numfmt (dialectsh) 9.7-compatible\n"); c:exit(0)
    end
  end
  S.plain_iec = S.to == "iec" and S.from == "none" and S.round == "from-zero"
    and S.from_unit == E1 and S.to_unit == E1 and not S.fields and not S.delim
    and not S.padding and not S.suffix and not format_text
  S.fields = S.fields or { { 1, 1 } }
  for j, o in ipairs(late) do operands[#operands + 1] = { o, #argv - #late + j } end

  if S.grouping and format_text then c:die("--grouping cannot be combined with --format") end
  local locale_ok = loc.set_all() ~= nil
  if S.debug and not locale_ok then c:warn("failed to set locale") end
  if S.debug and S.from == "none" and S.to == "none" and not S.grouping and not S.padding and not format_text then
    c:warn("no conversion option specified")
  end
  if format_text then S.format = parse_format(format_text) end
  if S.debug and S.padding and S.format then c:warn("--padding is ignored when --format is specified") end
  if S.format and S.format.grouping then S.grouping = true end
  if S.grouping and S.to ~= "none" then c:die("grouping cannot be combined with --to") end
  if S.debug and S.grouping then c:warn("grouping has no effect in this locale") end
  if S.debug and S.header > 0 and #operands > 0 then c:warn("--header ignored with command-line input") end

  local term = S.zero and "\0" or "\n"
  if #operands > 0 then
    -- the operands' memory: every argument after argv[0], each ended by a NUL, in the order given
    local offs, acc = {}, {}
    local total = 0
    for k, a in ipairs(argv) do offs[k] = total; acc[#acc + 1] = a .. "\0"; total = total + #a + 1 end
    local opmem = table.concat(acc)
    for _, o in ipairs(operands) do
      mem, membase, memlimit = opmem, offs[o[2]], total
      process_line(o[1], term)
      opmem = mem
    end
  else
    local f = stream.wrap(io.stdin, "error reading input")
    local header = S.header
    local buf = ""
    for rec, terminated in f:records(term, nil, true) do
      if header > 0 then
        header = header - 1
        local nul = rec:find("\0", 1, true)
        out(nul and rec:sub(1, nul - 1) or rec)
        if terminated and not S.zero and not nul then out(term) end
      else
        if S.delim and S.from ~= "none" then
          -- the line's bytes, its terminator as a NUL, a NUL after it, then what earlier lines left
          local nl = #rec + (terminated and 1 or 0)
          buf = rec .. (terminated and "\0" or "") .. "\0" .. buf:sub(nl + 2)
          mem, membase, memlimit = buf, 0, math.maxinteger
        end
        process_line(rec, terminated and term or nil)
        if mem then buf = mem end
      end
    end
  end
  if S.debug and any_failed then c:warn("conversion errors occurred in the input") end
  return status
end

return c:main(function(argv)
  local ok, e = pcall(main, argv)
  if not ok then
    if e == NOTNUM then c:die("a value is not a number (an internal limit was reached)") end
    error(e, 0)
  end
  return e
end, { ... })
