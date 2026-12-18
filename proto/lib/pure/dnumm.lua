-- SPDX-License-Identifier: MIT
-- pure/dnumm.lua: the members of numbers of dialectsh script (spec/10 "Numbers"): toInt, toDouble, roundToInt,
-- floorDiv and mod, compareTo and coerceIn, the time stubs (now, toEpoch, utcText ...), decimal(n) and the text of a
-- number with n places (dectext). A part of lib/rt/dshcore.lua, which loads it at once, where this code was
-- (part("dnumm", I)), at both levels; I holds the locals of dshcore.lua it uses. Returns dectext, which dshcore.lua
-- declares earlier and its number text and format call.
return function(M, I)
local type, select, tostring, getmetatable, setmetatable = type, select, tostring, getmetatable, setmetatable
local rawequal, rawget, concat, mtype, fmt = rawequal, rawget, table.concat, math.type, string.format
local D, NT, NUMM, SM, MININT, fail, numover, isint, isnum, kind = I.D, I.NT, I.NUMM, I.SM, I.MININT, I.fail, I.numover, I.isint, I.isnum, I.kind
local numstr, str, todouble, ncmp, parts, uparts, ratio, int64, bitlen = I.numstr, I.str, I.todouble, I.ncmp, I.parts, I.uparts, I.ratio, I.int64, I.bitlen
local badd, bcmp, bdiv, bdivw, big, bint, bmul, bsub, btrim = I.badd, I.bcmp, I.bdiv, I.bdivw, I.big, I.bint, I.bmul, I.bsub, I.btrim
local dectext
-- members of numbers: exact stays exact; toDouble() is the one way to a Double
local function nfail(n, x, want)
  fail(n .. " needs " .. want .. ", not " .. kind(x) .. (isnum(x) and " (" .. numstr(x) .. ")" or ""))
end
function NUMM.toInt(x)
  -- toward zero, as Kotlin's toInt()
  if mtype(x) == "float" then
    if x ~= x then fail("NaN has no integer value") end
    return int64(x >= 0 and math.floor(x) or math.ceil(x), "toInt")
  end
  if mtype(x) == "integer" then return x end
  local neg, p, q = parts(x)
  return neg and -(p // q) or p // q
end
NUMM.toLong = NUMM.toInt
function NUMM.toDouble(x) return todouble(x) end
-- roundToInt(): half up, as Kotlin's roundToInt(): 2.5 is 3, -2.5 is -2. With a mode (spec/16 §6.2) as decimal(0, mode)
function NUMM.roundToInt(x, mode)
  if mode ~= nil then
    NT.mode(mode, "roundToInt")
    return NT.roundmode(x, mode)
  end
  if mtype(x) == "float" then
    if x ~= x then fail("NaN has no integer value") end
    local f = math.floor(x)
    return int64(x - f >= 0.5 and f + 1 or f, "roundToInt")
  end
  -- x - f is exact: no double rounding (2^52 + 1)
  if mtype(x) == "integer" then return x end
  -- floor(x + 1/2), in wide numbers: p and q may have 63 bits
  local neg, p, q = parts(x)
  if not neg then
    local r = bint(bdiv(bdiv(badd(bmul(big(p), {2}), big(q)), 2), q))
    if not r then numover("roundToInt", 0) end
    return r
  end
  -- (2^63 - 1)/2 rounds to 2^62: no overflow in fact
  if p <= q // 2 then return 0 end
  -- -1/2 <= x < 0
  -- -ceil((2p - q) / 2q), with 2p > q
  local A = bsub(bmul(big(p), {2}), big(q))
  return -bint((bdiv((bdiv(badd(A, bsub(bmul(big(q), {2}), {1})), 2)), q)))
end
NUMM.roundToLong = NUMM.roundToInt
function NT.roundmode(x, mode)
  if mtype(x) == "float" then
    if x ~= x or x == math.huge or x == -math.huge then fail(numstr(x) .. " has no integer value") end
    local f = math.floor(x)
    local r = x - f
    local up
    if r == 0 then
      up = false
    elseif mode == "floor" then
      up = false
    elseif mode == "ceiling" then
      up = true
    elseif mode == "down" then
      up = x < 0
    elseif mode == "up" then
      up = x > 0
    else
      -- the half modes look at the magnitude, whose fraction is exact (x - floor(x) of a negative x may round to 0.5)
      local a = math.abs(x)
      local fa = math.floor(a)
      local ra = a - fa
      local m = (ra > 0.5 or (ra == 0.5 and (mode == "half-up" or fa % 2 == 1))) and fa + 1 or fa
      return int64(x < 0 and -m or m, "roundToInt")
    end
    return int64(up and f + 1 or f, "roundToInt")
  end
  if isint(x) then return x end
  local neg, W = NT.decround(x, 0, mode)
  local w = bint(W)
  if not w then numover("roundToInt", 0) end
  return neg and -w or w
end
function NUMM.floorDiv(x, y) return D.floordiv(x, y) end
function NUMM.mod(x, y) return D.fmod(x, y) end
-- dates and times (spec/10): the calendar, toEpoch and the time texts are lib/pure/dtime.lua, loaded on first use
function SM.toEpoch(s, pattern) return M.ext("dtime").SM.toEpoch(s, pattern) end
function SM.toEpochLocal(s, pattern, pick) return M.ext("dtime").SM.toEpochLocal(s, pattern, pick) end
function NUMM.utcText(t, fmt) return M.ext("dtime").NUMM.utcText(t, fmt) end
function NUMM.localText(t, fmt) return M.ext("dtime").NUMM.localText(t, fmt) end
function NUMM.offsetText(t, off, fmt) return M.ext("dtime").NUMM.offsetText(t, off, fmt) end
-- .timeout(s) on a block of several commands: one budget for all; a command that starts after
-- it ran out gets a moment, and fails as timed out
function D.bdeadline(t)
  if type(t) ~= "number" or not (t > 0) then fail(".timeout needs seconds (a number above 0)") end
  local s, ms = M.hostwall()
  return {s + ms / 1000 + t, t}
end
function D.bleft(dl)
  local s, ms = M.hostwall()
  return math.max(dl[1] - (s + ms / 1000), 0.001)
end
function D.bbudget(dl) return dl[2] end
function D.now()
  local s, ms = M.hostwall()
  if ms == 0 then return s end
  return D.add(s, D.div(ms, 1000))
end
M.hostwall = function() fail("now() is not available here") end
M.hostlocaloff = function() fail("localText is not available here") end
-- compareTo: -1, 0 or 1, so one comparator { a, b -> a.compareTo(b) } sorts numbers and strings
function NUMM.compareTo(x, y)
  if not isnum(y) then nfail("compareTo", y, "a number") end
  if D.cmp("<", x, y) then
    return -1
  elseif D.cmp(">", x, y) then
    return 1
  end
  return 0
end
function NUMM.coerceIn(x, a, b)
  if not isnum(a) or not isnum(b) then nfail("coerceIn", not isnum(a) and a or b, "two numbers") end
  if ncmp(a, b) == 1 then
    fail("coerceIn: the minimum " .. str(a) .. " is more than the maximum " .. str(b))
  end
  if ncmp(x, a) == -1 then return a end
  if ncmp(x, b) == 1 then return b end
  return x
end
function NUMM.coerceAtLeast(x, a)
  if not isnum(a) then nfail("coerceAtLeast", a, "a number") end
  if ncmp(x, a) == -1 then return a end
  return x
end
function NUMM.coerceAtMost(x, b)
  if not isnum(b) then nfail("coerceAtMost", b, "a number") end
  if ncmp(x, b) == 1 then return b end
  return x
end
-- x.decimal(n): exact, rounded to n decimal places, half away from zero (2.675 is 2.68); a Double by its own digits
-- |x| rounded to n places, half up (so half away from zero for x), as a wide integer W = round(|x| * 10^n), and the
-- sign; x exact, or a Double by its shortest decimal (nil when that does not fit: a huge or tiny Double)
-- a finite Double with n places: its shortest decimal (the text dsh shows) rounded as text, as Java's %.nf does
-- (0.125 is 0.13; 1e-30 is 0.00; 1e300 is 1 and 300 zeros); the sign stays (-0.001 is -0.00, as Java). mode as
-- decround's (nil: half up): the first digit dropped, whether any later one is not 0, the sign and the last digit kept
-- decide, so only the result must fit in dialectsh's numbers (decimal(18, "floor") of 1/3000.0 as of 1/3)
local function floattext(x, n, mode)
  local s = NT.shortest(x)
  local neg = s:sub(1, 1) == "-"
  if neg then s = s:sub(2) end
  local m, e = s:match("^([%d%.]+)e([+-]%d+)$")
  if m then
    e = tonumber(e)
  else
    m, e = s, 0
  end
  local ip, fp = m:match("^(%d*)%.?(%d*)$")
  local digits, point = ip .. fp, #ip + e
  if point <= 0 then digits, point = ("0"):rep(1 - point) .. digits, 1 end
  if point > #digits then digits = digits .. ("0"):rep(point - #digits) end
  local frac = digits:sub(point + 1)
  if #frac < n then frac = frac .. ("0"):rep(n - #frac) end
  local keep = digits:sub(1, point) .. frac:sub(1, n)
  local d, sticky = frac:byte(n + 1) or 48, frac:find("[1-9]", n + 2) ~= nil
  local up
  if mode == nil or mode == "half-up" then
    up = d >= 53
  elseif mode == "half-even" then
    up = d > 53 or d == 53 and (sticky or keep:byte(#keep) % 2 == 1)
  elseif mode == "down" then
    up = false
  else
    local past = d > 48 or sticky
    if mode == "up" then
      up = past
    elseif mode == "ceiling" then
      up = past and not neg
    else
      up = past and neg
    end
  end
  if up then
    local i = #keep
    while keep:sub(i, i) == "9" do
      i = i - 1
    end
    keep = i == 0 and "1" .. ("0"):rep(#keep)
      or keep:sub(1, i - 1) .. string.char(keep:byte(i) + 1) .. ("0"):rep(#keep - i)
  end
  local int = keep:sub(1, #keep - n):gsub("^0+(%d)", "%1")
  return (neg and "-" or "") .. int .. (n > 0 and "." .. keep:sub(#keep - n + 1) or "")
end
-- |x| * 10^n rounded to a whole number W (wide), and the sign. mode (spec/16 §6.2, Java's RoundingMode): nil or
-- "half-up" (half away from zero), "half-even", "floor", "ceiling", "down" (toward zero), "up" (away from zero).
-- A Double is taken by its shortest decimal text (2.675 is 2.675, as people wrote it), rounded as text (floattext):
-- nil when the result does not fit
local function decround(x, n, mode)
  if mtype(x) == "float" then
    x = M.parse(floattext(x, n, mode))
    if not x then return nil end
  end
  -- p unsigned: -2^63 is 2^63 here
  local neg, p, q = uparts(x)
  local N = big(p)
  for _ = 1, n do N = bmul(N, {10}) end
  local W, R = bdiv(N, q)
  local up = false
  if R ~= 0 then
    if mode == "up" then
      up = true
    elseif mode == "ceiling" then
      up = not neg
    elseif mode == "floor" then
      up = neg
    elseif mode ~= "down" then
      local h = q - R
      -- R against q - R: past, below or at the half
      if R > h then
        up = true
      elseif R == h then
        up = mode ~= "half-even" or (W[1] & 1) == 1
      end
    end
  end
  if up then W = badd(W, {1}) end
  return neg, W
end
NT.decround = decround
NT.ROUNDING = {["half-up"] = true, ["half-even"] = true, floor = true, ceiling = true, down = true, up = true}
function NT.mode(mode, what)
  if mode ~= nil and not NT.ROUNDING[mode] then
    fail(what .. ": the rounding mode is \"half-up\", \"half-even\", \"floor\", \"ceiling\", \"down\" or \"up\", not "
      .. (type(mode) == "string" and "\"" .. mode .. "\"" or kind(mode)))
  end
  return mode
end
local function bigtext(W)
  local o = {}
  W = btrim(table.move(W, 1, #W, 1, {}))
  while #W > 1 or W[1] >= 1000000 do
    local r
    W, r = bdiv(W, 1000000)
    table.insert(o, 1, fmt("%06d", r))
  end
  table.insert(o, 1, tostring(W[1]))
  return concat(o)
end
-- the text of x with n places, rounded as decimal(n); nil for a Double without a fitting decimal
function dectext(x, n)
  if mtype(x) == "float" then return floattext(x, n) end
  local neg, W = decround(x, n)
  if not neg and W == nil then return nil end
  local t = bigtext(W)
  if n > 0 then
    if #t <= n then t = ("0"):rep(n - #t + 1) .. t end
    t = t:sub(1, #t - n) .. "." .. t:sub(#t - n + 1)
  end
  if neg and t:find("[1-9]") then t = "-" .. t end
  return t
end
-- "%.Pe" and "%.Pg" of an exact x: its digits rounded half up, as %f rounds (1.25 is 1.3e+00, 9007199254740993 keeps
-- its last digit); the layout is C's (and Lua's), as for a Double. c: "e" or "g"; keep: the '#' flag
function NT.sci(x, c, P, keep)
  local sig = c == "e" and P + 1 or math.max(P, 1)
  -- p unsigned: -2^63 is 2^63 here
  local neg, p, q = uparts(x)
  local D, X
  if p == 0 then
    D, X = ("0"):rep(sig), 0
  else
    local function pow10(n)
      local N = {1}
      for _ = 1, n do N = bmul(N, {10}) end
      return N
    end
    local function ge(e)
      if e >= 0 then return bcmp(big(p), bmul(big(q), pow10(e))) >= 0 end
      return bcmp(bmul(big(p), pow10(-e)), big(q)) >= 0
    end
    X = ((p == MININT and 64 or bitlen(p)) - bitlen(q)) * 30103 // 100000
    while ge(X + 1) do
      X = X + 1
    end
    while not ge(X) do
      X = X - 1
    end
    -- 10^X <= p/q < 10^(X+1)
    local s = sig - 1 - X
    local N, Q = big(p), big(q)
    if s >= 0 then
      N = bmul(N, pow10(s))
    else
      Q = bmul(Q, pow10(-s))
    end
    -- floor(N/Q + 1/2)
    local W = bdivw(badd(bmul(N, {2}), Q), bmul(Q, {2}))
    D = bigtext(W)
    if #D > sig then D, X = D:sub(1, sig), X + 1 end
  end
  if c == "g" then return NT.glayout(neg, D, X, keep) end
  return (neg and "-" or "") .. D:sub(1, 1) .. ((#D > 1 or keep) and "." .. D:sub(2) or "")
    .. fmt("e%s%02d", X < 0 and "-" or "+", X < 0 and -X or X)
end
-- x.decimal(n): exact, rounded to n places, half away from zero (2.675 is 2.68), as Kotlin's "%.2f"; a Double by its
-- shortest decimal
function NUMM.decimal(x, n, mode)
  if not isint(n) or n < 0 or n > 18 then nfail("decimal", n, "a number of places (0 to 18)") end
  mode = NT.mode(mode, "decimal")
  if isint(x) then return x end
  -- whole already (-2^63 too, which has no fraction form)
  if mtype(x) == "float" and (x ~= x or x == math.huge or x == -math.huge) then
    fail("decimal: " .. numstr(x) .. " has no decimal value")
  end
  local neg, W = decround(x, n, mode)
  if not W then
    fail("decimal: " .. numstr(x) .. " rounded to " .. n .. " places is too large to keep exactly; for text write \"%."
      .. n .. "f\".format(x)")
  end
  -- W / 10^n, reduced before it must fit: 100.017117585 with 18 places is the same number
  local k2, k5 = n, n
  if W then
    while k2 > 0 do
      local w2, r = bdiv(W, 2)
      if r ~= 0 then break end
      W, k2 = w2, k2 - 1
    end
    while k5 > 0 do
      local w5, r = bdiv(W, 5)
      if r ~= 0 then break end
      W, k5 = w5, k5 - 1
    end
  end
  local w = W and bint(W)
  local q = 1 << k2
  for _ = 1, k5 do q = q * 5 end
  local r = w and ratio(neg, w, q)
  if not r then
    fail("decimal: " .. numstr(x) .. " rounded to " .. n .. " places is too large to keep exactly; for text write \"%."
      .. n .. "f\".format(x)")
  end
  return r
end
return {dectext = dectext}
end
