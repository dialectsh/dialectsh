-- SPDX-License-Identifier: MIT
-- Python ints use ordinary Lua integers whenever possible. Wider values own
-- an immutable magnitude in little-endian 30-bit limbs. A limb product plus
-- two carries fits comfortably in a signed Lua integer.
local M = {}
local BITS = 30
local BASE = 1 << BITS
local MASK = BASE - 1
local MAX_BITS = 1 << 20
local MAX_PRODUCTS = 1 << 22

local function isint(x)
  return math.type(x) == "integer" or (type(x) == "table" and x.tag == "number")
end

function M.over_limit(limit, digits)
  return "Exceeds the limit (" .. limit .. " digits) for integer string conversion"
    .. (digits and ": value has " .. digits .. " digits" or "") .. "; use sys.set_int_max_str_digits() to increase the limit"
end

-- Below this point operands are already checked by the caller.
local function negative(x)
  if type(x) == "table" then return x.negative end
  return x < 0
end

local function limbs(x)
  if type(x) == "table" then return x.digits end
  -- MININT still has the correct unsigned bits.
  if x < 0 then x = -x end
  local d = {}
  while x ~= 0 do
    d[#d + 1] = x & MASK
    x = x >> BITS
  end
  return d
end

local function trim(d)
  while d[#d] == 0 do d[#d] = nil end
  return d
end

local function bits(d)
  if #d == 0 then return 0 end
  local n, top = (#d - 1) * BITS, d[#d]
  while top > 0 do
    top = top >> 1
    n = n + 1
  end
  return n
end

local function compare(x, y)
  if #x ~= #y then return #x < #y and -1 or 1 end
  for i = #x, 1, -1 do
    if x[i] ~= y[i] then return x[i] < y[i] and -1 or 1 end
  end
  return 0
end

local function sum(x, y)
  local z, carry = {}, 0
  for i = 1, math.max(#x, #y) do
    local v = (x[i] or 0) + (y[i] or 0) + carry
    z[i], carry = v & MASK, v >> BITS
  end
  if carry ~= 0 then z[#z + 1] = carry end
  return z
end

-- x >= y
local function difference(x, y)
  local z, borrow = {}, 0
  for i = 1, #x do
    local v = x[i] - (y[i] or 0) - borrow
    z[i], borrow = v & MASK, v < 0 and 1 or 0
  end
  return trim(z)
end

local function left(d, shift)
  if #d == 0 then return {} end
  local words, offset = shift // BITS, shift % BITS
  local z, carry = {}, 0
  for i = 1, words do z[i] = 0 end
  for i = 1, #d do
    local v = (d[i] << offset) | carry
    z[i + words], carry = v & MASK, v >> BITS
  end
  if carry ~= 0 then z[#z + 1] = carry end
  return z
end

local function right(d, shift)
  local words, offset = shift // BITS, shift % BITS
  local z, carry = {}, 0
  for i = #d, words + 1, -1 do
    z[i - words] = (d[i] >> offset) | carry
    carry = (d[i] << (BITS - offset)) & MASK
  end
  return trim(z)
end

-- Divide by one limb. Also used for decimal formatting in chunks of 9 digits.
local function short_div(x, y)
  local z, rem = {}, 0
  for i = #x, 1, -1 do
    local v = (rem << BITS) | x[i]
    z[i], rem = v // y, v % y
  end
  return trim(z), rem
end

-- Normalized long division. Make the top divisor limb at least BASE/2 so
-- the quotient estimate from two limbs is at most two too large. Borrow
-- through a spare high limb, adding the divisor back until non-negative.
local function long_div(x, y)
  local n = #y
  local shift = n * BITS - bits(y)
  local u, v = left(x, shift), left(y, shift)
  local q = {}
  u[#x + 1] = u[#x + 1] or 0
  for j = #x - n, 0, -1 do
    local high = j + n + 1
    local guess = math.min(MASK, (u[high] * BASE + u[high - 1]) // v[n])
    local borrow = 0
    for i = 1, n do
      local t = u[j + i] - guess * v[i] - borrow
      u[j + i], borrow = t & MASK, -(t // BASE)
    end
    u[high] = u[high] - borrow
    while u[high] < 0 do
      guess = guess - 1
      local carry = 0
      for i = 1, n do
        local t = u[j + i] + v[i] + carry
        u[j + i], carry = t & MASK, t >> BITS
      end
      u[high] = u[high] + carry
    end
    q[j + 1] = guess
  end
  return trim(q), right(trim(u), shift)
end

-- Convert between sign/magnitude and an extra sign-extended limb for
-- Python's infinite two's-complement Boolean operations.
local function complement(x, size)
  local z, carry = {}, 1
  for i = 1, size do
    local v = (MASK ~ (x[i] or 0)) + carry
    z[i], carry = v & MASK, v >> BITS
  end
  return z
end

local widths = {[2]=1, [4]=2, [8]=3, [16]=4, [32]=5}

function M.new(P)
  local fail = P.fail
  local I = {digit_limit=4300, isint=isint, negative=negative}

  -- Bound the allocations and quadratic work of a single operation in Lua.
  local function too_large()
    fail("OverflowError", "integer exceeds the Python frontend's arithmetic limit")
  end

  local function result(d, neg)
    if #d < 3 or (#d == 3 and d[3] < 8) then
      local v = 0
      for i = #d, 1, -1 do v = (v << BITS) | d[i] end
      return neg and -v or v
    end
    if neg and #d == 3 and d[3] == 8 and d[2] == 0 and d[1] == 0 then
      return math.mininteger
    end
    if #d * BITS > MAX_BITS and bits(d) > MAX_BITS then too_large() end
    return {tag="number", digits=d, negative=neg}
  end

  function I.neg(x)
    if type(x) == "number" and x ~= math.mininteger then return -x end
    return result(limbs(x), not negative(x))
  end

  function I.abs(x)
    if negative(x) then return I.neg(x) end
    return x
  end

  local function combine(a, b, sub)
    local x, y = limbs(a), limbs(b)
    local na, nb = negative(a), negative(b) ~= sub
    if na == nb then return result(sum(x, y), na) end
    if compare(x, y) < 0 then return result(difference(y, x), nb) end
    return result(difference(x, y), na)
  end

  function I.add(a, b)
    if type(a) == "number" and type(b) == "number" then
      -- Integer wraparound reverses the direction of the addition.
      local result = a + b
      if (b >= 0 and result >= a) or (b < 0 and result < a) then return result end
    end
    return combine(a, b, false)
  end

  function I.sub(a, b)
    if type(a) == "number" and type(b) == "number" then
      -- Check the direction of subtraction without negating math.mininteger.
      local result = a - b
      if (b <= 0 and result >= a) or (b > 0 and result < a) then return result end
    end
    return combine(a, b, true)
  end

  function I.mul(a, b)
    if a == 0 or b == 0 then return 0 end
    if type(a) == "number" and type(b) == "number" then
      -- Exact division recovers the first factor unless the division itself wraps.
      local result = a * b
      if not (a == math.mininteger and b == -1) and result // b == a and result % b == 0 then return result end
    end
    local x, y = limbs(a), limbs(b)
    if #x * #y > MAX_PRODUCTS or bits(x) + bits(y) - 1 > MAX_BITS then too_large() end
    local z = {}
    for i = 1, #x do
      local carry = 0
      for j = 1, #y do
        local k = i + j - 1
        local v = x[i] * y[j] + (z[k] or 0) + carry
        z[k], carry = v & MASK, v >> BITS
      end
      z[i + #y] = carry
    end
    return result(trim(z), negative(a) ~= negative(b))
  end

  local function divide(x, y)
    if compare(x, y) < 0 then return {}, x end
    if #y == 1 then
      local q, r = short_div(x, y[1])
      return q, r == 0 and {} or {r}
    end
    if (#x - #y + 1) * #y > MAX_PRODUCTS then too_large() end
    return long_div(x, y)
  end

  function I.divmod(a, b)
    if b == 0 then fail("ZeroDivisionError", "integer division or modulo by zero") end
    if type(a) == "number" and type(b) == "number" and not (a == math.mininteger and b == -1) then
      return a // b, a % b
    end
    local y = limbs(b)
    local q, r = divide(limbs(a), y)
    local neg = negative(a) ~= negative(b)
    if neg and #r ~= 0 then
      q = sum(q, {1})
      r = difference(y, r)
    end
    return result(q, neg), result(r, negative(b))
  end

  function I.mod(a, b)
    if b == 0 then fail("ZeroDivisionError", "integer modulo by zero") end
    local _, r = I.divmod(a, b)
    return r
  end

  function I.shift(a, b, up)
    if negative(b) then fail("ValueError", "negative shift count") end
    if a == 0 or b == 0 then return a end
    if type(b) == "table" or b >= MAX_BITS then
      if up then too_large() end
      return negative(a) and -1 or 0
    end
    if type(a) == "number" then
      if not up then return a < 0 and ~(~a >> b) or a >> b end
      local limit = math.maxinteger >> b
      if b < 64 and a <= limit and a >= ~limit then return a << b end
    end
    if up then return result(left(limbs(a), b), negative(a)) end
    if negative(a) then
      -- floor(-x/2**b) == -1 - ((x-1) >> b).
      return result(sum(right(difference(limbs(a), {1}), b), {1}), true)
    end
    return result(right(limbs(a), b), false)
  end

  local function bitop(op, a, b)
    if op == "BitAnd" then return a & b end
    if op == "BitOr" then return a | b end
    return a ~ b
  end

  function I.bitwise(op, a, b)
    if type(a) == "number" and type(b) == "number" then return bitop(op, a, b) end
    local x, y = limbs(a), limbs(b)
    local size = math.max(#x, #y) + 1
    if negative(a) then x = complement(x, size) end
    if negative(b) then y = complement(y, size) end
    local z = {}
    for i = 1, size do z[i] = bitop(op, x[i] or 0, y[i] or 0) end
    local neg = z[size] ~= 0
    if neg then z = complement(z, size) end
    return result(trim(z), neg)
  end

  function I.bit_length(x) return bits(limbs(x)) end

  function I.bit_count(x)
    local count = 0
    for _, word in ipairs(limbs(x)) do
      while word ~= 0 do
        count = count + 1
        word = word & (word - 1)
      end
    end
    return count
  end

  -- Nonnegative integer exponent. Short-circuit trivial bases even when
  -- the exponent itself is too large to fit in a Lua integer.
  function I.pow(a, b)
    if b == 0 then return 1 end
    if a == 1 or a == 0 then return a end
    if a == -1 then return I.bitwise("BitAnd", b, 1) == 1 and -1 or 1 end
    if type(b) == "table" or b >= MAX_BITS then too_large() end
    if a == 2 or a == -2 then return I.shift(a == -2 and b % 2 == 1 and -1 or 1, b, true) end
    local v = 1
    while b > 0 do
      if b & 1 ~= 0 then v = I.mul(v, a) end
      b = b >> 1
      if b > 0 then a = I.mul(a, a) end
    end
    return v
  end

  -- Three-argument pow reduces each product as it goes. For a negative
  -- exponent the extended Euclidean algorithm supplies the inverse first.
  function I.powmod(base, exponent, modulus)
    if modulus == 0 then fail("ValueError", "pow() 3rd argument cannot be 0") end
    local m = I.abs(modulus)
    if m == 1 then return 0 end
    if exponent == 0 then return I.mod(1, modulus) end
    local factor = I.mod(base, m)
    local budget = 4 * MAX_PRODUCTS
    if negative(exponent) then
      local a, b = m, factor
      local x, y = 0, 1
      while b ~= 0 do
        budget = budget - (#limbs(a) + #limbs(y))
        if budget < 0 then too_large() end
        local q, r = I.divmod(a, b)
        a, b = b, r
        x, y = y, I.sub(x, I.mul(q, y))
      end
      if a ~= 1 then fail("ValueError", "base is not invertible for the given modulus") end
      factor = I.mod(x, m)
    end
    if factor == 0 then return 0 end
    if factor == 1 then return I.mod(1, modulus) end
    local function product(a, b)
      budget = budget - #limbs(a) * #limbs(b)
      if budget < 0 then too_large() end
      return I.mod(I.mul(a, b), m)
    end
    local e, value = limbs(exponent), 1
    for bit = bits(e) - 1, 0, -1 do
      value = product(value, value)
      if e[1 + bit // BITS] & (1 << (bit % BITS)) ~= 0 then value = product(value, factor) end
    end
    if negative(modulus) and value ~= 0 then return I.sub(value, m) end
    return value
  end

  -- Round the *ratio* to the nearest double, ties to even. Rounding each
  -- operand first loses precision and may overflow even for x / x.
  function I.ratio(a, b)
    if b == 0 then fail("ZeroDivisionError", "division by zero") end
    if type(a) == "number" and type(b) == "number"
      and a >= -0x1p53 and a <= 0x1p53 and b >= -0x1p53 and b <= 0x1p53 then
      return a / b
    end
    local x, y = limbs(a), limbs(b)
    local neg = negative(a) ~= negative(b)
    local exponent = bits(x) - bits(y)
    if #x == 0 or exponent < -1075 then return neg and -0.0 or 0.0 end
    if exponent > 1024 then fail("OverflowError", "integer division result too large for a float") end
    if exponent >= 0 then
      if compare(x, left(y, exponent)) < 0 then exponent = exponent - 1 end
    elseif compare(left(x, -exponent), y) < 0 then
      exponent = exponent - 1
    end
    local scale = math.max(-1074, exponent - 52)
    if scale < 0 then x = left(x, -scale) else y = left(y, scale) end
    local q, r = divide(x, y)
    local significand = result(q, false)
    local cmp = compare(left(r, 1), y)
    if cmp > 0 or (cmp == 0 and significand & 1 ~= 0) then significand = significand + 1 end
    local value = significand * (2.0 ^ scale)
    if value == math.huge then fail("OverflowError", "integer division result too large for a float") end
    return neg and -value or value
  end

  function I.float(x)
    if type(x) == "number" then return x * 1.0 end
    return I.ratio(x, 1)
  end

  function I.trunc(x)
    if x ~= x then fail("ValueError", "cannot convert float NaN to integer") end
    if math.abs(x) == math.huge then fail("OverflowError", "cannot convert float infinity to integer") end
    local whole = x < 0 and math.ceil(x) or math.floor(x)
    if math.type(whole) == "integer" then return whole end
    local d, v = {}, math.abs(x)
    while v ~= 0 do
      d[#d + 1] = math.tointeger(v % BASE)
      v = math.floor(v / BASE)
    end
    return result(d, x < 0)
  end

  -- A double outside the signed integer range has no fractional bits.
  -- Comparing its exact integer to a wide value avoids rounding the latter.
  function I.cmp(a, b)
    if type(a) == "number" and type(b) == "number" then
      if a == b then return 0 end
      if a < b then return -1 end
      if a > b then return 1 end
      return nil
    end
    if a ~= a or b ~= b then return nil end
    if a == math.huge or b == -math.huge then return 1 end
    if a == -math.huge or b == math.huge then return -1 end
    local neg = negative(a)
    if neg ~= negative(b) then return neg and -1 or 1 end
    if math.type(a) == "float" then a = I.trunc(a) end
    if math.type(b) == "float" then b = I.trunc(b) end
    local order = compare(limbs(a), limbs(b))
    return neg and -order or order
  end

  local function digit(text, i, base, invalid)
    local c = text:byte(i)
    local v = c >= 97 and c - 87 or c - 48
    if v < 0 or v >= base then
      if invalid then invalid() end
      fail("ValueError", "invalid digit")
    end
    return v
  end

  -- Lowercase ASCII, without prefix, sign or underscores. Power-of-two
  -- bases bypass the decimal digit limit and pack directly into limbs.
  function I.parse(text, base, neg, invalid)
    local d = {}
    local width = widths[base]
    if width then
      local first = text:find("[^0]")
      if not first then return 0 end
      local packed, count = 0, 0
      for i = #text, first, -1 do
        packed = packed | (digit(text, i, base, invalid) << count)
        count = count + width
        if count >= BITS then
          d[#d + 1] = packed & MASK
          if #d * BITS > MAX_BITS + BITS then too_large() end
          packed, count = packed >> BITS, count - BITS
        end
      end
      if packed ~= 0 then d[#d + 1] = packed end
    else
      if I.digit_limit>0 and #text>I.digit_limit then fail("ValueError", M.over_limit(I.digit_limit, #text)) end
      local factor, chunk = 1, 0
      for i = 1, #text do
        chunk = chunk * base + digit(text, i, base, invalid)
        factor = factor * base
        if i == #text or factor * base >= BASE then
          for j = 1, #d do
            local v = d[j] * factor + chunk
            d[j], chunk = v & MASK, v >> BITS
          end
          if chunk ~= 0 then d[#d + 1] = chunk end
          factor, chunk = 1, 0
        end
      end
    end
    return result(trim(d), neg)
  end

  function I.digits(x, base, upper)
    local d = limbs(x)
    if #d == 0 then return "0" end
    local parts = {}
    if base == 10 then
      if I.digit_limit>0 and bits(d)>math.ceil(I.digit_limit*math.log(10,2)) then
        fail("ValueError", M.over_limit(I.digit_limit))
      end
      while #d > 0 do
        local q, r = short_div(d, 1000000000)
        parts[#parts + 1] = #q == 0 and tostring(r) or string.format("%09d", r)
        d = q
      end
      for i = 1, #parts // 2 do
        local j = #parts - i + 1
        parts[i], parts[j] = parts[j], parts[i]
      end
      local text = table.concat(parts)
      if I.digit_limit>0 and #text>I.digit_limit then fail("ValueError", M.over_limit(I.digit_limit, #text)) end
      return text
    end
    local width = widths[base]
    local letters = upper and "0123456789ABCDEF" or "0123456789abcdef"
    local packed, count = 0, 0
    for i = 1, #d do
      packed = packed | (d[i] << count)
      count = count + BITS
      while count >= width do
        local at = (packed & (base - 1)) + 1
        parts[#parts + 1] = letters:sub(at, at)
        packed, count = packed >> width, count - width
      end
    end
    if packed ~= 0 then parts[#parts + 1] = letters:sub(packed + 1, packed + 1) end
    while parts[#parts] == "0" do parts[#parts] = nil end
    return table.concat(parts):reverse()
  end

  return I
end

return M
