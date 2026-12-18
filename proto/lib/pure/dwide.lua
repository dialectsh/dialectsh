-- SPDX-License-Identifier: MIT
-- pure/dwide.lua: wide numbers of dialectsh script (24-bit limbs, for sums and quotients past 64 bits), exact sums and
-- products of parts, comparison of exact numbers and Doubles (ncmp), the nearest Double of a Rational (todouble), the
-- layout of %g and the shortest text of a Double. A part of lib/rt/dshcore.lua, which loads it at once, where this
-- code was (part("dwide", I)), at both levels; I holds the locals of dshcore.lua it uses. Returns the locals of it that
-- the rest of dshcore.lua uses.
return function(M, I)
local type, select, tostring, getmetatable, setmetatable = type, select, tostring, getmetatable, setmetatable
local rawequal, rawget, concat, mtype, fmt = rawequal, rawget, table.concat, math.type, string.format
local NT, MAXI, MININT, isint, bitlen, gcd, umul, parts, pack, ratio = I.NT, I.MAXI, I.MININT, I.isint, I.bitlen, I.gcd, I.umul, I.parts, I.pack, I.ratio
-- wide numbers, for a sum whose terms pass 64 bits while its reduced result may fit: 24-bit limbs, little-endian
local BM = (1 << 24) - 1
local function big(n) return {n & BM, (n >> 24) & BM, n >> 48} end
local function btrim(r)
  while #r > 1 and r[#r] == 0 do
    r[#r] = nil
  end
  return r
end
local function bnorm(r)
  local c = 0
  for i = 1, #r do
    local v = r[i] + c
    r[i] = v & BM
    c = v >> 24
  end
  while c > 0 do
    r[#r + 1] = c & BM
    c = c >> 24
  end
  return btrim(r)
end
local function bmul(a, b)
  local r = {}
  for i = 1, #a + #b do r[i] = 0 end
  for i = 1, #a do
    local x = a[i]
    if x ~= 0 then
      for j = 1, #b do r[i + j - 1] = r[i + j - 1] + x * b[j] end
    end
  end
  return bnorm(r)
end
local function badd(a, b)
  local r = {}
  for i = 1, math.max(#a, #b) do r[i] = (a[i] or 0) + (b[i] or 0) end
  return bnorm(r)
end
local function bsub(a, b)
  -- a >= b
  local r, c = {}, 0
  for i = 1, #a do
    local v = a[i] - (b[i] or 0) - c
    if v < 0 then
      v, c = v + BM + 1, 1
    else
      c = 0
    end
    r[i] = v
  end
  return btrim(r)
end
local function bcmp(a, b)
  btrim(a)
  btrim(b)
  if #a ~= #b then return #a < #b and -1 or 1 end
  for i = #a, 1, -1 do
    if a[i] ~= b[i] then return a[i] < b[i] and -1 or 1 end
  end
  return 0
end
local function bdiv(a, d)
  -- a // d, a % d for 0 < d < 2^63
  local q, r = {}, 0
  if d < 1 << 56 then
    -- six bits at a time, so r << 6 stays below 2^62
    for i = #a, 1, -1 do
      local limb, ql = a[i], 0
      for s = 18, 0, -6 do
        r = (r << 6) | ((limb >> s) & 63)
        local k = r // d
        r = r - k * d
        ql = (ql << 6) | k
      end
      q[i] = ql
    end
  else
    -- a bit at a time: r < d < 2^63, so 2r + 1 fits 64 bits unsigned
    for i = #a, 1, -1 do
      local limb, ql = a[i], 0
      for s = 23, 0, -1 do
        r = (r << 1) | ((limb >> s) & 1)
        ql = ql << 1
        if not math.ult(r, d) then
          r = r - d
          ql = ql | 1
        end
      end
      q[i] = ql
    end
  end
  return btrim(q), r
end
local function bdivw(a, d)
  -- a // d, a % d for wide d > 0, a bit at a time (floorDiv of wide fractions)
  local q, r = {0}, {0}
  for i = #a, 1, -1 do
    for s = 23, 0, -1 do
      r = badd(bmul(r, {2}), {(a[i] >> s) & 1})
      q = bmul(q, {2})
      if bcmp(r, d) >= 0 then
        r = bsub(r, d)
        q = badd(q, {1})
      end
    end
  end
  return q, r
end
local function bint(a)
  btrim(a)
  if #a > 3 or (a[3] or 0) >= 1 << 15 then return nil end
  return ((a[3] or 0) << 48) | ((a[2] or 0) << 24) | a[1]
end
-- sums and products of parts: the exact value, or nil when the reduced result does not fit
local function addp(na, pa, qa, nb, pb, qb)
  local g = gcd(qa, qb)
  -- pa/qa + pb/qb = (pa*ub + pb*ua) / (ua*ub*g)
  local ua, ub = qa // g, qb // g
  local t1, t2, den = umul(pa, ub), umul(pb, ua), umul(ua, qb)
  if t1 and t2 and den and (na ~= nb or t1 <= MAXI - t2) then
    if na == nb then return ratio(na, t1 + t2, den) end
    if t1 >= t2 then return ratio(na, t1 - t2, den) end
    return ratio(nb, t2 - t1, den)
  end
  local A, B, N, neg = bmul(big(pa), big(ub)), bmul(big(pb), big(ua))
  if na == nb then
    N, neg = badd(A, B), na
  elseif bcmp(A, B) >= 0 then
    N, neg = bsub(A, B), na
  else
    N, neg = bsub(B, A), nb
  end
  local _, r = bdiv(N, g)
  -- gcd(N, ua*ub*g) = gcd(N, g): N is prime to ua and to ub
  local g2 = gcd(r, g)
  local p = bint((bdiv(N, g2)))
  if not p then return nil end
  local q = umul(ua, ub)
  q = q and umul(q, g // g2)
  if not q then return nil end
  return ratio(neg, p, q)
end
local function mulp(na, pa, qa, nb, pb, qb)
  -- the result is reduced, so pack sees it whole
  if pa == 0 or pb == 0 then return 0 end
  -- cancelled first, so the result is reduced
  local g1, g2 = gcd(pa, qb), gcd(pb, qa)
  local x, y = pa // g1, pb // g2
  local p, q = umul(x, y), umul(qa // g2, qb // g1)
  if not q then return nil end
  -- a whole negative product of 2^63 is -2^63, the one Int whose magnitude does not fit
  if not p then
    if q == 1 and na ~= nb and x & (x - 1) == 0 and y & (y - 1) == 0 and bitlen(x) + bitlen(y) == 65 then
      return MININT
    end
    return nil
  end
  return pack(na ~= nb, p, q)
end
-- sign(a/b - c/d) for a, c >= 0 and b, d > 0, by continued fractions: never past 64 bits
local function cmpfrac(a, b, c, d)
  while true do
    local i, j = a // b, c // d
    if i ~= j then return i < j and -1 or 1 end
    a, c = a - i * b, c - j * d
    if a == 0 or c == 0 then return a == c and 0 or a == 0 and -1 or 1 end
    a, b, c, d = d, c, b, a
  end
end
-- a/b - c/d has the sign of d/c - b/a
local function pcmp(na, pa, qa, nb, pb, qb)
  local sa, sb = pa == 0 and 0 or na and -1 or 1, pb == 0 and 0 or nb and -1 or 1
  if sa ~= sb then return sa < sb and -1 or 1 end
  if sa == 0 then return 0 end
  local c = cmpfrac(pa, qa, pb, qb)
  return sa < 0 and -c or c
end
-- the nearest Double (ties to even) of p/q: Lua's division when both are exact as Doubles, else a quotient of 55 to 57
-- bits by wide division, rounded to 53 with the remainder as a sticky bit, then scaled by a power of two (exact)
local function ratdouble(p, q)
  if p < 1 << 53 and q < 1 << 53 then return p / q end
  local k = 56 - (bitlen(p) - bitlen(q))
  if k < 0 then k = 0 end
  local N = big(p)
  for _ = 1, k // 20 do N = bmul(N, {1 << 20}) end
  N = bmul(N, big(1 << (k % 20)))
  local Q, r = bdiv(N, q)
  local v = bint(Q)
  local s = bitlen(v) - 53
  local low, half = v & ((1 << s) - 1), 1 << (s - 1)
  v = v >> s
  if low > half or (low == half and (r ~= 0 or v & 1 == 1)) then v = v + 1 end
  return v * 2.0 ^ (s - k)
end
local function todouble(x)
  if mtype(x) == "float" then return x end
  if mtype(x) == "integer" then return x + 0.0 end
  local neg, p, q = parts(x)
  local f = ratdouble(p, q)
  return neg and -f or f
end
M.todouble = todouble
-- an exact number against a finite Double, by exact values: a finite Double is a binary fraction
-- m * 2^k, so p/q against it is p * 2^-k against m * q, or p against m * q * 2^k, in wide numbers. Past the box's range
-- (|f| >= 2^63, or 0 < |f| < 2^-63) the magnitudes decide. -> -1, 0, 1 (the sign of x - f)
local ncmp
do
  local function xfcmp(x, f)
    local neg, p, q = parts(x)
    local sx, sf = p == 0 and 0 or neg and -1 or 1, f > 0 and 1 or f < 0 and -1 or 0
    if sx ~= sf then return sx < sf and -1 or 1 end
    if sx == 0 then return 0 end
    local af = f < 0 and -f or f
    local c
    if af >= 2.0 ^ 63 then
      c = -1
    elseif af < 2.0 ^ -63 then
      c = 1
    else
      -- af = m * 2^k with m of 53 bits: scaling by 2 is exact
      local v, k = af, 0
      while v >= 2.0 ^ 53 do
        v, k = v / 2, k + 1
      end
      while v < 2.0 ^ 52 do
        v, k = v * 2, k - 1
      end
      local m = math.tointeger(v)
      local function shl(N, n)
        for _ = 1, n // 20 do N = bmul(N, {1 << 20}) end
        return bmul(N, big(1 << (n % 20)))
      end
      if k >= 0 then
        c = bcmp(big(p), shl(bmul(big(m), big(q)), k))
      else
        c = bcmp(shl(big(p), -k), bmul(big(m), big(q)))
      end
    end
    return sx < 0 and -c or c
  end
  -- three-way comparison of two numbers: -1, 0, 1, or nil (NaN). A Double against an exact number compares exact values
  -- so ==, map keys, distinct() and sorting agree and the order is total on finite numbers;
  -- arithmetic still converts the exact one to the nearest Double, as Kotlin converts an Int
  function ncmp(a, b)
    local fa, fb = mtype(a) == "float", mtype(b) == "float"
    if fa or fb then
      if fa and fb or (fa and isint(b)) or (fb and isint(a)) then
        -- Lua compares an integer and a float exactly
        if a < b then
          return -1
        elseif a > b then
          return 1
        elseif a == b then
          return 0
        end
        return nil
      end
      local f = fa and a or b
      if f ~= f then return nil end
      if f == math.huge or f == -math.huge then
        local c = f > 0 and -1 or 1
        return fa and -c or c
      end
      if fa then return -xfcmp(b, a) end
      return xfcmp(a, b)
    end
    if a == b then return 0 end
    if mtype(a) == "integer" then
      if mtype(b) == "integer" then return a < b and -1 or 1 end
      if a == MININT then return -1 end
    elseif b == MININT then
      return 1
    end
    -- -2^63 is below every Rational
    local na, pa, qa = parts(a)
    local nb, pb, qb = parts(b)
    return pcmp(na, pa, qa, nb, pb, qb)
  end
end
M.ncmp = ncmp
-- digits D (a decimal value D[1].D[2..] × 10^X) in the layout of C's %g with precision #D: trailing zeros dropped
function NT.glayout(neg, D, X, keep)
  local P = #D
  if not keep then
    D = D:gsub("0+$", "")
    if D == "" then D = "0" end
  end
  local o
  if X < -4 or X >= P then
    o = D:sub(1, 1) .. (#D > 1 and "." .. D:sub(2) or "") .. fmt("e%s%02d", X < 0 and "-" or "+", X < 0 and -X or X)
  elseif X < 0 then
    o = "0." .. ("0"):rep(-X - 1) .. D
  else
    if #D < X + 1 then D = D .. ("0"):rep(X + 1 - #D) end
    o = D:sub(1, X + 1) .. (#D > X + 1 and "." .. D:sub(X + 2) or "")
  end
  return (neg and "-" or "") .. o
end
-- the shortest text of a finite Double that reads back as it, in %g's layout: the nearest k digits for k = 15, 16 (from
-- 1
-- for a subnormal, which keeps fewer); the nearest may miss where the Double's interval is lopsided (a power of two:
-- 2^-24 is 5.960464477539063e-08, not %.17g's 5.9604644775390625e-08), so its neighbours are tried too; then %.17g
function NT.shortest(x)
  local sub = x ~= 0 and x < 2.2250738585072014e-308 and x > -2.2250738585072014e-308
  for k = sub and 1 or 15, 16 do
    local s = fmt("%." .. k .. "g", x)
    if tonumber(s) == x then return s end
    -- (15 digits are coarser than a normal Double's interval: only the nearest can fall in it)
    if k == 15 and not sub then goto next end
    local neg, ds, es = fmt("%." .. k - 1 .. "e", x):match("^(%-?)(%d%.?%d*)e([+-]%d+)$")
    local M, E = math.tointeger(tonumber((ds:gsub("%.", "")))), math.tointeger(tonumber(es)) - (k - 1)
    for _, d in ipairs({1, -1}) do
      local D = tostring(M + d)
      if M + d > 0 and tonumber(neg .. D .. "e" .. E) == x then
        return NT.glayout(neg == "-", D, #D - 1 + E)
      end
    end
    ::next::
  end
  return fmt("%.17g", x)
end
return {
  big = big, btrim = btrim, bmul = bmul, badd = badd, bsub = bsub, bcmp = bcmp, bdiv = bdiv, bdivw = bdivw, bint = bint,
  addp = addp, mulp = mulp, todouble = todouble, ncmp = ncmp
}
end
