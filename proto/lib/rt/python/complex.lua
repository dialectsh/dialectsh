-- SPDX-License-Identifier: MIT
-- Complex numbers are immutable instances. Both components are binary64,
-- including the sign of a zero that determines the branch of a power.
-- Match the local Python oracle through the same libm functions used by jq.
local libm = require("jqmath")
local one, two = libm.f1, libm.f2
local hypot = two.hypot
local numeric_ascii = R.need("python/unicode").numeric_ascii
local M = {}

local function add(a, b, c, d) return a+c, b+d end
local function sub(a, b, c, d) return a-c, b-d end
local function mul(a, b, c, d) return a*c - b*d, a*d + b*c end

function M.install(P)
  local B, kind, fail, I = P.builtins, P.kind, P.fail, P.ints
  local ns = {}
  local C = P.class("complex", {B.object}, ns)
  C.layout, B.complex = C, C

  local function value(x, y, cls)
    local obj = P.instance(cls or C)
    obj.real, obj.imag = x, y
    return obj
  end
  P.complex = value

  local function is_complex(x)
    return kind(x) == "instance" and x.cls.layout == C
  end

  P.is_complex = is_complex

  -- A method can be called unbound, so check the receiver as well as arity.
  local function method(name, arity, body)
    ns[name] = P.native_method(function(args, kw)
      if #kw ~= 0 or not is_complex(args[1]) then
        P.bad_method_call(name, "complex", args, kw, arity + 1, arity + 1)
      end
      if #args == 3 and (name == "__pow__" or name == "__rpow__") then
        if args[3] ~= P.none then fail("ValueError", "complex modulo") end
        return body(args[1], args[2])
      end
      if #args ~= arity+1 then P.bad_call(args, kw, arity + 1, arity + 1) end
      return body(table.unpack(args))
    end)
  end

  for _, field in ipairs({"real", "imag"}) do
    local get = P.native(function(args)
      if not is_complex(args[1]) then fail("TypeError", P.wrong_receiver(field, "complex", args[1])) end
      return args[1][field]
    end)
    ns[field] = P.call(B.property, {get}, {})
  end

  local function parse(text)
    local function invalid() fail("ValueError", "complex() arg is a malformed string") end
    text = numeric_ascii(text)
    if not text then invalid() end
    text = text:lower():gsub("^%s+", ""):gsub("%s+$", "")
    if text:sub(1,1) == "(" and text:sub(-1) == ")" then
      text = text:sub(2,-2):gsub("^%s+", ""):gsub("%s+$", "")
    end
    if text:find("%s") then invalid() end
    local function number(s)
      local ok, x = pcall(P.call, B.float, {s}, {})
      if not ok then
        if type(x) == "table" and x.python and P.matches(x, B.ValueError) then invalid() end
        error(x, 0)
      end
      return x
    end
    if text:sub(-1) ~= "j" then return number(text), 0.0 end
    text = text:sub(1,-2)
    -- Separate the components at a sign outside a decimal exponent.
    local real = 0.0
    local cut = text:find("[^e][+-]")
    if cut then
      real = number(text:sub(1,cut))
      text = text:sub(cut+1)
    end
    if text == "" or text == "+" then return real, 1.0 end
    if text == "-" then return real, -1.0 end
    return real, number(text)
  end

  -- float() also parses text and binary buffers. Only numeric conversion
  -- protocols apply to constructor components once string parsing is done.
  local function as_float(x)
    if kind(x) ~= "number" and type(x) ~= "boolean" and P.special_raw(x, "__float__") == nil
      and P.special_raw(x, "__index__") == nil then fail("TypeError", P.must_be("complex() argument", "a string or a number", x)) end
    return P.call(B.float, {x}, {})
  end

  local function construct(cls, args, kw)
    if #args > 2 then P.bad_call(args, nil, 0, 2) end
    local x, y = args[1], args[2]
    for _, pair in ipairs(kw) do
      if pair[1] == "real" and x == nil then x = pair[2]
      elseif pair[1] == "imag" and y == nil then y = pair[2]
      else P.bad_keyword(pair[1], pair[1] == "real" or pair[1] == "imag") end
    end
    if x == nil then x = 0.0 end
    if type(P.payload(x)) == "string" then
      if y ~= nil then fail("TypeError", "complex() can't take second arg if first is a string") end
      local a, b = parse(P.payload(x))
      return value(a, b, cls)
    end
    if type(P.payload(y)) == "string" then fail("TypeError", "complex() second arg can't be a string") end
    local convert = P.special(x, "__complex__")
    if convert then
      x = P.call(convert, {}, {})
      if not is_complex(x) then fail("TypeError", "__complex__ returned non-complex") end
    end
    local a, b
    if is_complex(x) then
      if y == nil and cls == C and x.cls == C then return x end
      a, b = x.real, x.imag
    else
      a = as_float(x)
    end
    if y ~= nil then
      if is_complex(y) then
        a, y = a - y.imag, y.real
      else
        y = as_float(y)
      end
      b = b and b+y or y
    end
    return value(a, b or 0.0, cls)
  end

  C.constructor = P.native(function(args, kw) return construct(C, args, kw) end)
  ns.__new__ = P.native(function(args, kw)
    if kind(args[1]) ~= "class" or args[1].layout ~= C then
      fail("TypeError", P.bad_allocation("complex", args[1]))
    end
    return construct(args[1], table.move(args, 2, #args, 1, {}), kw)
  end)
  local function positive(z)
    if z.cls == C then return z end
    return value(z.real, z.imag)
  end
  method("__complex__", 0, positive)
  method("__pos__", 0, positive)
  method("__neg__", 0, function(z) return value(-z.real, -z.imag) end)
  method("__bool__", 0, function(z) return z.real ~= 0 or z.imag ~= 0 end)
  method("__getnewargs__", 0, function(z) return P.tuple({z.real, z.imag}) end)
  method("conjugate", 0, function(z) return value(z.real, -z.imag) end)
  method("__abs__", 0, function(z)
    local length = hypot(z.real, z.imag)
    if length == math.huge and math.abs(z.real) ~= math.huge and math.abs(z.imag) ~= math.huge then
      fail("OverflowError", "absolute value too large")
    end
    return length
  end)
  method("__hash__", 0, function(z)
    local function component(n)
      if n ~= n then return P.object_id(z) end
      return P.call(B.hash, {n}, {})
    end
    local h = component(z.real) + component(z.imag) * 1000003
    return h == -1 and -2 or h
  end)

  local function number(y)
    y = P.payload(y)
    if type(y) == "boolean" then return P.integer(y) end
    if kind(y) == "number" then return y end
  end

  local function equal(z, other)
    if is_complex(other) then return z.real == other.real and z.imag == other.imag end
    local n = number(other)
    if not n then return P.notimpl end
    -- A large integer may compare unequal even if it rounds to z.real.
    return z.imag == 0 and I.cmp(z.real, n) == 0
  end
  method("__eq__", 1, equal)
  method("__ne__", 1, function(z, other)
    local same = equal(z, other)
    if same == P.notimpl then return same end
    return not same
  end)

  -- Divide by the larger component first to avoid squaring the denominator.
  local function divide(a, b, c, d)
    if math.abs(c) >= math.abs(d) then
      if c == 0 then fail("ZeroDivisionError", "complex division by zero") end
      local r = d / c
      local denom = c + d*r
      return (a+b*r)/denom, (b-a*r)/denom
    end
    local r = c / d
    local denom = d + c*r
    return (a*r+b)/denom, (b*r-a)/denom
  end

  local function power(a, b, c, d)
    if c == 0 and d == 0 then return 1.0, 0.0 end
    local function domain() fail("ZeroDivisionError", "0.0 to a negative or complex power") end
    local x, y
    if d == 0 and math.abs(c) <= 100 and c % 1 == 0 then
      local n = math.abs(math.tointeger(c))
      x, y = 1.0, 0.0
      while n > 0 do
        if n & 1 == 1 then x, y = mul(x, y, a, b) end
        n = n >> 1
        if n > 0 then a, b = mul(a, b, a, b) end
      end
      if c < 0 then
        if x == 0 and y == 0 then domain() end
        x, y = divide(1.0, 0.0, x, y)
      end
    elseif a == 0 and b == 0 then
      if d ~= 0 or c < 0 then domain() end
      return 0.0, 0.0
    else
      local radius, angle = hypot(a, b), two.atan2(b, a)
      local length, phase = two.pow(radius, c), angle*c
      if d ~= 0 then
        length = length * one.exp(-angle*d)
        phase = phase + d*one.log(radius)
      end
      if math.abs(phase) == math.huge then domain() end
      x, y = length*one.cos(phase), length*one.sin(phase)
    end
    if math.abs(x) == math.huge or math.abs(y) == math.huge then
      fail("OverflowError", "complex exponentiation")
    end
    return x, y
  end

  for op, fn in pairs({add=add, sub=sub, mul=mul, truediv=divide, pow=power}) do
    local function binary(z, other, reverse)
      local x, y
      if is_complex(other) then
        x, y = other.real, other.imag
      else
        local n = number(other)
        if not n then return P.notimpl end
        x, y = I.float(n), 0.0
      end
      if reverse then return value(fn(x, y, z.real, z.imag)) end
      return value(fn(z.real, z.imag, x, y))
    end
    method("__" .. op .. "__", 1, binary)
    method("__r" .. op .. "__", 1, function(z, other) return binary(z, other, true) end)
  end

  -- The implicit presentation omits a positive zero real part. Explicit
  -- presentation types always emit both components without parentheses.
  local function format(z, spec)
    spec = P.payload(spec)
    if type(spec) ~= "string" then fail("TypeError", P.must_be("__format__() argument", "str", spec)) end
    local fill, align, sign, alt, zero, width, precision, typ, grouping, normalize = P.format_parts(spec)
    if fill == "0" or zero ~= "" or align == "=" then
      fail("ValueError",
        align == "=" and "'=' alignment flag is not allowed in complex format specifier" or "Zero padding is not allowed in complex format specifier")
    end
    if typ == "n" then typ = "g" end
    if not typ:match("^[eEfFgG]?$") then
      fail("ValueError", "Unknown format code '" .. typ .. "' for object of type 'complex'")
    end
    local function component(n, prefix)
      local fmt = prefix .. normalize .. alt .. grouping
      if precision then fmt = fmt .. "." .. precision end
      if typ ~= "" or precision then return P.format(n, -1, fmt .. (typ == "" and "g" or typ)) end
      local text = P.format(n, -1, prefix .. normalize .. grouping):gsub("%.0$", "")
      if alt == "#" and not text:find("%.") then
        text = text:gsub("^(%D*%d+)", "%1.")
      end
      return text
    end
    local text
    if typ == "" and z.real == 0 and 1/z.real > 0 then
      text = component(z.imag, sign) .. "j"
    else
      text = component(z.real, sign) .. component(z.imag, "+") .. "j"
      if typ == "" then text = "(" .. text .. ")" end
    end
    if width == 0 then return text end
    return P.format(text, -1, fill .. (align or ">") .. width)
  end
  method("__format__", 1, format)
  method("__repr__", 0, function(z) return format(z, "") end)
end

return M
