-- SPDX-License-Identifier: MIT
-- Output radix and digit grouping for zsh arithmetic expansions.
local J = R.need("zsh_opts")
local X = J.X
local amarks = X.marks
-- Newly created arithmetic variables inherit the value's numeric type in native zsh.
function X.zassignnumber(S, name, value, plain)
  X.Z.warnvar(S, name, "numeric", not plain)
  local old = S.vars[name]
  local infer = not J.opt(S, "posixidentifiers") and
    (not old and X.scalar(S, name) == nil or old and old.a and not old.zpeer and not old.tied and not J.opt(S, "ksharrays"))
  if old and old.i then value = X.aint(value)
  elseif old and (old.E or old.F) then value = value + 0.0 end
  X.assign(S, name, nil, false, X.zfloat(value))
  local r = infer and S.vars[name]
  if r and r.v ~= nil then
    if math.type(value) == "float" then
      r.F = 10
      r.v = X.attrval(S, r, r.v)
    else
      r.i = true
    end
  end
  return value
end

local function group(s, size)
  if not size or size <= 0 or size >= #s then return s end
  local parts = {}
  for i = 1, #s, size do parts[#parts + 1] = s:sub(i, i + size - 1) end
  return table.concat(parts, "_")
end

function X.zbasefmt(S, v, b, omit, size)
  local sign = v < 0 and "-" or ""
  -- Keep the magnitude negative so the minimum integer is representable.
  if v > 0 then v = -v end
  local digits = {}
  repeat
    local d = (-(v % b)) % b
    digits[#digits + 1] = ("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"):sub(d + 1, d + 1)
    v = (v + d) // b
  until v == 0
  local prefix = ""
  if not omit and b ~= 10 then
    prefix = b .. "#"
    if J.opt(S, "cbases") then
      if b == 16 then prefix = "0x"
      elseif b == 8 and J.opt(S, "octalzeroes") then prefix = "0" end
    end
  end
  return sign .. prefix .. group(table.concat(digits), size):reverse()
end

function X.zabase(S, s, marks)
  local hashes, base, sep, width, rest = s:match("^%s*%[(##?)(%d*)(_?)(%d*)%](.*)$")
  if not hashes or base == "" and sep == "" then J.refuse(S, "arithmetic output base") end
  local b = base == "" and 10 or tonumber(base)
  if b < 2 or b > 36 then
    J.say(S, "invalid base: " .. b)
    error({k = "abort", n = 1}, 0)
  end
  local size = sep == "_" and (tonumber(width) or 3) or nil
  local v = X.arith(S, amarks.cut(S, s, marks, #s - #rest + 1, #s))
  if base == "" and math.type(v) == "float" then
    local text = X.zfloat(v)
    local sign, whole, frac, suffix = text:match("^(%-?)(%d+)%.(%d*)(.*)$")
    if not whole then return text end
    return sign .. group(whole:reverse(), size):reverse() .. "." .. group(frac, size) .. suffix
  end
  return X.zbasefmt(S, X.aint(v), b, hashes == "##", size)
end

-- functions -M name [min [max [implementation]]]. A single bound is exact.
function X.zmathdef(S, a)
  local name = a[3]
  S.zmath = S.zmath or {}
  if not name then
    local defs = {}
    for _, def in pairs(S.zmath) do defs[#defs + 1] = def end
    table.sort(defs, function(a, b) return a.seq > b.seq end)
    for _, def in ipairs(defs) do vp.write(1, def.text .. "\n") end
    return 0
  end
  if a[2] == "+M" then
    for i = 3, #a do S.zmath[a[i]] = nil end
    return 0
  end
  local raw = a[2] == "-Ms"
  local min = math.tointeger(a[4] or (raw and 1 or 0))
  local max = math.tointeger(a[5] or a[4] or (raw and 1 or -1))
  if #a > 6 or not name:match("^[%a_][%w_]*$") or not min or not max or min < 0 or max ~= -1 and max < min then
    J.say(S, "functions: -M: invalid math function definition")
    return 1
  end
  local text = "functions " .. a[2] .. " " .. name
  if min ~= 0 or max ~= -1 or a[6] then
    text = text .. " " .. min
    if max ~= min or min == 0 or a[6] then text = text .. " " .. max end
    if a[6] then text = text .. " " .. J.quote(a[6], "-", S) end
  end
  S.zmathseq = (S.zmathseq or 0) + 1
  S.zmath[name] = {impl = a[6] or name, min = min, max = max, raw = raw, seq = S.zmathseq, text = text}
  return 0
end

-- Use the same libm bindings as jq. Keep numeric arguments at full precision.
local unary, binary = {}, {}
for name in ("acos acosh asin asinh atan atanh cbrt ceil cos cosh erf erfc exp expm1 fabs floor " ..
    "j0 j1 log log10 log1p log2 logb rint sin sinh sqrt tan tanh y0 y1"):gmatch("%S+") do
  unary[name] = true
end
for name in ("copysign fmod hypot jn ldexp nextafter scalb yn"):gmatch("%S+") do
  binary[name] = true
end

local function mathfunc(S, name, args, aerr)
  local lm = require("jqmath")
  local x, y = args[1], args[2]
  if #args == 1 then
    if unary[name] then return lm.f1[name](x) end
    if name == "abs" then return math.abs(x) end
    if name == "int" then return X.aint(x) end
    if name == "float" then return x * 1.0 end
    if name == "ilogb" then return X.aint(lm.f1.logb(x)) end
    if name == "gamma" then return lm.f1.tgamma(x) end
    if name == "lgamma" then
      local value, sign = lm.lgamma_r(x)
      S.zsigngam = sign
      return value
    end
  elseif #args == 2 then
    if name == "atan" then return lm.f2.atan2(x, y) end
    if binary[name] then return lm.f2[name](x, y) end
  elseif #args == 0 and name == "signgam" then
    return S.zsigngam or 0
  end
  aerr(S, name, "unknown function or wrong number of arguments")
end

-- rand48 takes a variable name. Its three hexadecimal words are low word first.
local function rand48(S, raw, aerr)
  local name = raw:match("^%s*([%a_][%w_]*)%s*$")
  if not name and raw:find("%S") then aerr(S, "rand48", "invalid seed name") end
  local state
  if name then
    local seed = X.scalar(S, name) or ""
    if #seed == 12 and seed:match("^%x+$") then
      state = tonumber(seed:sub(9) .. seed:sub(5, 8) .. seed:sub(1, 4), 16)
    end
  else
    state = S.zrand48
  end
  state = ((state or math.random(0, 0xffffffffffff)) * 0x5deece66d + 11) & 0xffffffffffff
  if name then
    local seed = string.format("%04x%04x%04x", state & 65535, (state >> 16) & 65535, state >> 32)
    X.assign(S, name, nil, false, seed)
  else
    S.zrand48 = state
  end
  return state / 281474976710656
end

-- zsh words this one with the name last: "unknown function: int"
local function unknown(S, name)
  if not S.aquiet then J.say(S, "unknown function: " .. name) end
  error({k = "abort", n = 1, arith = true}, 0)
end

function X.zmathcall(S, e, aerr)
  local def = S.zmath and S.zmath[e.s]
  if not def and not (S.zmods and S.zmods["zsh/mathfunc"]) then unknown(S, e.s) end
  if not def and e.s == "rand48" then return rand48(S, e.raw, aerr) end
  local argv = {e.s}
  local args = {}
  if def and def.raw then
    argv[2] = e.raw
  elseif e.raw:find("%S") then
    local ends = X.acommas(e.raw, e.marks)
    ends[#ends + 1] = #e.raw + 1
    local start = 1
    for _, stop in ipairs(ends) do
      args[#args + 1] = X.arith(S, amarks.cut(S, e.raw, e.marks, start, stop - 1))
      start = stop + 1
    end
  end
  if not def then return mathfunc(S, e.s, args, aerr) end
  for _, value in ipairs(args) do argv[#argv + 1] = X.zfloat(value) end
  local count = #argv - 1
  if count < def.min or def.max >= 0 and count > def.max then
    aerr(S, e.s, "wrong number of arguments")
  end
  if not S.funcs[def.impl] and S.zauto and S.zauto[def.impl] then J.Z.autoload(S, def.impl) end
  if not S.funcs[def.impl] then unknown(S, e.s) end
  -- The value comes from the function's arithmetic, independently of its exit status.
  X.callfn(S, S.funcs[def.impl], argv)
  return S.zresult or 0
end
return true
