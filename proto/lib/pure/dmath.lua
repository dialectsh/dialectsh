-- SPDX-License-Identifier: MIT
-- math. of the dsh library (spec/16 §6.2): kotlin.math's names on the prelude object `math`. MIT
-- Pure: lib/rt/dshcore.lua loads it on first use (M.ext("dmath")). Doubles in and out, except sign, floor and ceil, which
-- keep an exact number exact, and gcd and lcm, which take Ints. abs, min, max, pow and ln stay in the prelude.
local pairs, setmetatable, mtype = pairs, setmetatable, math.type
local lm = math
return function(M)
  local fail, kind, isnum, isint, todouble, numstr, ncmp = M.fail, M.kind, M.isnum, M.isint, M.todouble, M.numstr, M.ncmp
  local D = M.D
  local function d(x, what) if not isnum(x) then fail("math." .. what .. " needs a number, not " .. kind(x)) end return todouble(x) end
  local MT = {__name = "math"}
  local m = {}
  local function one(n, f) m[n] = function(_, x) return f(d(x, n)) end end
  one("sqrt", lm.sqrt) one("exp", lm.exp) one("sin", lm.sin) one("cos", lm.cos) one("tan", lm.tan)
  one("asin", lm.asin) one("acos", lm.acos) one("atan", lm.atan)
  one("log10", function(x) return lm.log(x, 10) end)
  one("log2", function(x) return lm.log(x, 2) end)
  -- the real cube root: negative numbers too, and exact cubes stay whole (27 gives 3.0)
  one("cbrt", function(x) if x ~= x or x == 0 or x == lm.huge or x == -lm.huge then return x end
    local r = (x < 0 and -1 or 1) * lm.abs(x) ^ (1 / 3) local k = lm.floor(r + 0.5) if k * k * k == x then return k + 0.0 end return r end)
  function m.atan2(_, y, x) return lm.atan(d(y, "atan2"), d(x, "atan2")) end
  function m.hypot(_, x, y) x, y = lm.abs(d(x, "hypot")), lm.abs(d(y, "hypot"))
    if x == lm.huge or y == lm.huge then return lm.huge end if x ~= x or y ~= y then return 0 / 0 end
    if x < y then x, y = y, x end if x == 0 then return 0.0 end local r = y / x return x * lm.sqrt(1 + r * r) end
  -- sign: -1, 0 or 1; an exact number gives an Int, a Double a Double (NaN stays NaN, -0.0 stays -0.0)
  function m.sign(_, x) if not isnum(x) then fail("math.sign needs a number, not " .. kind(x)) end
    if mtype(x) == "float" then if x > 0 then return 1.0 elseif x < 0 then return -1.0 end return x end
    return ncmp(x, 0) end
  -- floor and ceil: an exact number gives an exact Int, a Double a Double (Kotlin's floor(Double))
  function m.floor(_, x) if not isnum(x) then fail("math.floor needs a number, not " .. kind(x)) end
    if mtype(x) == "float" then return lm.floor(x) + 0.0 end return D.floordiv(x, 1) end
  function m.ceil(_, x) if not isnum(x) then fail("math.ceil needs a number, not " .. kind(x)) end
    if mtype(x) == "float" then return lm.ceil(x) + 0.0 end
    -- an Int is its own ceiling: -(-2^63) would not fit; a fraction's negation always fits
    if isint(x) then return x end return D.neg(D.floordiv(D.neg(x), 1)) end
  -- the magnitudes; -2^63 has none (2^63 is past the Ints): its own word, which the callers take apart
  local MININT = lm.mininteger
  local function ints(what, a, b) if not isint(a) or not isint(b) then fail("math." .. what .. " needs two Ints, not " .. kind(a) .. " and " .. kind(b)) end
    return a < 0 and -a or a, b < 0 and -b or b end
  local function gcd(a, b) while b ~= 0 do a, b = b, a % b end return a end
  local function past(what, x, y) fail("math." .. what .. "(" .. numstr(x) .. ", " .. numstr(y) .. ") is past dialectsh's integers") end
  -- gcd(2^63, b) is b's lowest bit (2^63 itself for 0 or -2^63: one past the largest Int)
  function m.gcd(_, x, y) local a, b = ints("gcd", x, y)
    if a == MININT or b == MININT then local o = a == MININT and b or a if o == 0 or o == MININT then past("gcd", x, y) end return o & -o end
    return gcd(a, b) end
  -- a multiple of 2^63 is 0 or past the Ints
  function m.lcm(_, x, y) local a, b = ints("lcm", x, y) if a == 0 or b == 0 then return 0 end
    if a == MININT or b == MININT then past("lcm", x, y) end
    local q = a // gcd(a, b) if q > lm.maxinteger // b then past("lcm", x, y) end return q * b end
  local arity = {} for k in pairs(m) do arity[k] = 1 end arity.atan2, arity.hypot, arity.gcd, arity.lcm = 2, 2, 2, 2
  local HINT = {abs = "abs(x)", min = "min(a, b)", max = "max(a, b)", pow = "pow(x, n)", ln = "ln(x)", log = "ln(x), math.log10(x) or math.log2(x)",
    round = "x.roundToInt(), x.roundToInt(\"half-even\") or x.decimal(n, mode)", random = "Random.nextDouble() or Random.nextInt(a, b)", truncate = "x.toInt() (toward zero)"}
  local PRE = {abs = true, min = true, max = true, pow = true, ln = true}
  local function hint(n) local h = HINT[n] if h then return "; write " .. h .. (PRE[n] and " (the prelude has it)" or "") end
    return "; math has PI, E, sqrt, exp, log10, log2, sin, cos, tan, asin, acos, atan, atan2, hypot, cbrt, sign, floor, ceil, gcd, lcm" end
  M.register(MT, {name = "math", m = m, arity = arity, hint = hint,
    get = {PI = function() return lm.pi end, E = function() return lm.exp(1) end},
    any = function(_, n) fail("math has no constant '" .. tostring(n) .. "'" .. (m[n] and "; it is a function: math." .. n .. "(x)" or hint(n))) end,
    str = function() return "math" end})
  return setmetatable({}, MT)
end
