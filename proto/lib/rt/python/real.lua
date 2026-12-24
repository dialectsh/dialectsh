-- SPDX-License-Identifier: MIT
-- The VM stores floats as IEEE binary64. Decode once for both the canonical
-- hexadecimal representation and the exact rational used in decimal rounding.
local M = {}

local function parts(x)
  local bits = string.unpack(">i8", string.pack(">d", x))
  return bits < 0, (bits >> 52) & 0x7ff, bits & 0xfffffffffffff
end

local function hex(x)
  local negative, exponent, fraction = parts(x)
  local sign = negative and "-" or ""
  if exponent == 0x7ff then return fraction == 0 and sign .. "inf" or "nan" end
  if exponent == 0 and fraction == 0 then return sign .. "0x0.0p+0" end
  local prefix = exponent == 0 and "0x0." or "0x1."
  return sign .. prefix .. string.format("%013xp%+d", fraction, math.max(1, exponent) - 1023)
end

function M.install(P, method, unwrap)
  local B, I, fail = P.builtins, P.ints, P.fail
  local function ratio(x)
    local negative, exponent, m = parts(x)
    if exponent == 0x7ff then
      if m == 0 then fail("OverflowError", "cannot convert Infinity to integer ratio") end
      fail("ValueError", "cannot convert NaN to integer ratio")
    end
    if exponent ~= 0 then m = m + 0x10000000000000 end
    if m == 0 then return 0, 1 end
    local power = math.max(exponent, 1) - 1075
    while power < 0 and m & 1 == 0 do
      m = m >> 1
      power = power + 1
    end
    if negative then m = -m end
    if power >= 0 then return I.shift(m, power, true), 1 end
    return m, I.shift(1, -power, true)
  end

  local function invalid_hex()
    fail("ValueError", "invalid hexadecimal floating-point string")
  end

  local function fromhex(cls, text)
    local sign, s = text:lower():match("^%s*([+-]?)(.*)$")
    local value
    if s:match("^inf%s*$") or s:match("^infinity%s*$") then
      value = math.huge
    elseif s:match("^nan%s*$") then
      value = P.new_nan(false)
    else
      s = s:gsub("^0x", "")
      local mantissa, pos = s:match("^(%x*%.?%x*)()")
      if mantissa == "" or mantissa == "." then invalid_hex() end
      local exponent = "0"
      if s:sub(pos, pos) == "p" then
        exponent, pos = s:match("^p([+-]?%d+)()", pos)
        if not exponent then invalid_hex() end
      end
      -- A mandatory exponent forces float conversion even for long sequences
      -- of hex digits that Lua would otherwise wrap to a machine integer.
      value = tonumber("0x" .. mantissa .. "p" .. exponent)
      if not value then invalid_hex() end
      if value == math.huge then fail("OverflowError", "hexadecimal value too large to represent as a float") end
      -- CPython diagnoses overflow before trailing garbage.
      if s:find("%S", pos) then invalid_hex() end
    end
    if sign == "-" then value = -value end
    if cls == B.float then return value end
    return P.call(cls, {value}, {})
  end

  local function class_method(name, fn)
    local body = P.native(function(args, kw)
      if #kw ~= 0 or #args ~= 2 then P.bad_call(args, kw, 2, 2) end
      local text = P.payload(args[2])
      if type(text) ~= "string" then
        if name == "fromhex" then fail("TypeError", "bad argument type for built-in operation") end
        fail("TypeError", "__getformat__() argument must be str, not " .. P.typeof(args[2]).name)
      end
      return fn(args[1], text)
    end)
    B.float.namespace[name] = P.call(B.classmethod, {body}, {})
  end

  class_method("fromhex", fromhex)
  class_method("__getformat__", function(_, name)
    if name ~= "float" and name ~= "double" then fail("ValueError", "__getformat__() argument 1 must be 'double' or 'float'") end
    return string.pack("=I2", 1):byte(1) == 1 and "IEEE, little-endian" or "IEEE, big-endian"
  end)

  for _, key in ipairs({"real", "imag"}) do
    local getter = P.native(function(args)
      local x = unwrap(B.float, args[1])
      if key == "imag" then return 0.0 end
      return x
    end)
    B.float.namespace[key] = P.call(B.property, {getter}, {})
  end
  local function identity(x) return x end
  method(B.float, "conjugate", 0, 0, identity)
  method(B.float, "hex", 0, 0, hex)
  method(B.float, "as_integer_ratio", 0, 0, function(x) return P.tuple({ratio(x)}) end)
  method(B.float, "is_integer", 0, 0, function(x) return x % 1 == 0 end)
  method(B.float, "__floor__", 0, 0, function(x) return I.trunc(math.floor(x)) end)
  method(B.float, "__ceil__", 0, 0, function(x) return I.trunc(math.ceil(x)) end)
  method(B.float, "__trunc__", 0, 0, I.trunc)
  for _, name in ipairs({"__floor__", "__ceil__", "__trunc__"}) do
    method(B.int, name, 0, 0, identity)
  end
  for _, base in ipairs({B.float, B.int}) do
    method(base, "__getnewargs__", 0, 0, function(x) return P.tuple({x}) end)
    base.namespace.__format__ = P.native_method(function(args, kw)
      if #kw ~= 0 or #args ~= 2 then P.bad_call(args, kw, 2, 2) end
      local x = unwrap(base, args[1])
      local spec = P.payload(args[2])
      if type(spec) ~= "string" then fail("TypeError", P.must_be("__format__() argument", "str", spec)) end
      if spec == "" then return P.show(args[1]) end
      return P.format(x, -1, spec)
    end)
  end

  -- A positive divisor gives a nonnegative remainder even for negative a.
  -- On exact ties, choose the even neighbour on either side of zero.
  local function nearest(a, b)
    local q, r = I.divmod(a, b)
    local cmp = I.cmp(r, I.sub(b, r))
    if cmp > 0 or (cmp == 0 and I.mod(q, 2) ~= 0) then return I.add(q, 1) end
    return q
  end

  local function round_int(x, digits)
    if digits == nil then return x end
    local n = P.clip_index(P.wide_index(digits))
    if n >= 0 then return x end
    if n < -I.bit_length(x) then return 0 end
    local scale = I.pow(10, -n)
    return I.mul(nearest(x, scale), scale)
  end

  -- Without decimal scaling the fractional part is already exact. Above
  -- 2^52 every finite double is integral, possibly wider than a Lua integer.
  local function round_whole(x)
    if x ~= x or math.abs(x) >= 0x1p52 then return I.trunc(x) end
    local whole, part = math.modf(math.abs(x))
    if part > 0.5 or (part == 0.5 and whole & 1 ~= 0) then whole = whole + 1 end
    return x < 0 and -whole or whole
  end

  local function round_float(x, digits)
    if digits == nil or digits == P.none then return round_whole(x) end
    local n = P.clip_index(P.wide_index(digits))
    if x ~= x or math.abs(x) == math.huge or n > 323 or (n >= 0 and x % 1 == 0) then return x end
    if n < -308 then return x * 0.0 end
    if n == 0 then
      local q = round_whole(x)
      if q == 0 then return x * 0.0 end
      return q * 1.0
    end
    -- Scale the exact fraction to avoid an intermediate rounded product
    -- changing which side of a decimal midpoint the original float lies on.
    local a, b = ratio(x)
    local scale = I.pow(10, math.abs(n))
    if n >= 0 then
      local q = nearest(I.mul(a, scale), b)
      if q == 0 then return x * 0.0 end
      return I.ratio(q, scale)
    end
    local q = nearest(a, I.mul(b, scale))
    if q == 0 then return x * 0.0 end
    local value = I.mul(q, scale)
    -- Midpoint between the largest finite double and 2^1024.
    if math.abs(x) >= 0x1p1023 and I.cmp(I.abs(value), I.shift(0x3fffffffffffff, 970, true)) >= 0 then
      fail("OverflowError", "rounded value too large to represent")
    end
    return I.float(value)
  end

  method(B.float, "__round__", 0, 1, round_float)
  method(B.int, "__round__", 0, 1, round_int)
  function P.round_number(x, digits)
    if digits == P.none then digits = nil end
    if math.type(x) == "float" then return round_float(x, digits) end
    if I.isint(x) or type(x) == "boolean" then return round_int(P.integer(x), digits) end
    local op = P.special(x, "__round__")
    if op == nil then fail("TypeError", "type " .. P.typeof(x).name .. " doesn't define __round__ method") end
    return P.call(op, {digits}, {})
  end
end

return M
