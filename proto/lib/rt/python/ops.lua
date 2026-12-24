-- SPDX-License-Identifier: MIT
-- Dispatch operators in compiled expressions to scalar operations and Python special methods.
local M = {}

function M.install(P)
  local kind, integer, fail, unsupported = P.kind, P.integer, P.fail, P.unsupported

  local I = P.ints
  local suffix = {
    Add="add", Sub="sub", Mult="mul", Div="truediv", FloorDiv="floordiv",
    Mod="mod", MatMult="matmul", Pow="pow", LShift="lshift", RShift="rshift", BitAnd="and",
    BitOr="or", BitXor="xor",
  }

  local symbol = {
    Add="+", Sub="-", Mult="*", Div="/", FloorDiv="//", Mod="%", MatMult="@",
    Pow="**", LShift="<<", RShift=">>", BitAnd="&", BitOr="|", BitXor="^",
  }

  local function slot_raw(obj, name)
    local k = kind(obj)
    if k == "instance" or k == "class" then return P.special_raw(obj, name) end
    local cls = P.typeof(obj)
    if kind(cls) == "class" and cls.layout and cls ~= P.builtins.type then
      for _, base in ipairs(cls.mro) do
        if base == P.builtins.object then break end
        local item = base.namespace[name]
        if item ~= nil then return item end
      end
    end
  end

  local function sequence(tag)
    return tag == "string" or tag == "list" or tag == "tuple" or P.byte_kind(tag)
  end

  local function builtin_repeat(obj, name)
    local raw = P.payload(obj)
    if not sequence(kind(raw)) then return false end
    return raw == obj or P.special_raw(obj, name) == P.typeof(raw).namespace[name]
  end

  local function invoke(obj, name, args, other)
    -- Native concatenation follows reflected arithmetic unless the class
    -- has installed a numeric addition slot.
    if name == "__add__" and sequence(kind(P.payload(obj))) then
      if kind(obj) ~= "instance" then return P.notimpl end
      local slot = P.special_raw(obj,name)
      if kind(slot) == "native" and slot.concat_base and slot.concat_base == obj.cls.layout then
        if not obj.cls.numeric_add then return P.notimpl end
      end
    end
    -- Sequence repetition runs only after both numeric slots decline.
    if (name == "__mul__" or name == "__rmul__") and builtin_repeat(obj, name) then
      return P.notimpl
    end
    local method = P.special(obj, name)
    -- Custom metaclasses do not inherit the internal type slots in
    -- special_raw. Use the same inequality default as ordinary objects.
    if method == nil and name == "__ne__" and kind(obj) == "class" then
      return P.default_ne(obj, args[1])
    end
    local ok = other ~= nil and (kind(other) == "instance" or kind(other) == "class")
    if method == nil and kind(obj) == "view" and P.view_slot then
      method = P.view_slot(obj, name)
    end
    if method == nil and ok and kind(obj) ~= "instance" and kind(obj) ~= "class" then
      local cls = P.typeof(obj)
      if kind(cls) == "class" and cls.layout and cls ~= P.builtins.type then
        method = P.primitive_method(cls, obj, name)
      end
    end
    if method == nil then return P.notimpl end
    return P.call(method, args, {})
  end

  local function dispatch(a, b, forward, reverse, comparison)
    local ta, tb = P.typeof(a), P.typeof(b)
    local same = ta == tb
    local first = not same and kind(ta) == "class" and kind(tb) == "class"
      and P.issubclass(tb, ta)
    if first and not comparison then
      first = slot_raw(a, reverse) ~= slot_raw(b, reverse)
    end
    if first then
      local result = invoke(b, reverse, {a}, a)
      if result ~= P.notimpl then return result end
    end
    local result = invoke(a, forward, {b}, b)
    if result ~= P.notimpl then return result end
    if not first and (comparison or not same) then
      return invoke(b, reverse, {a}, a)
    end
    return P.notimpl
  end

  local function number(v)
    v = P.payload(v)
    if type(v) == "boolean" then return integer(v) end
    if kind(v) == "number" then return v end
  end

  local function floating_divmod(a, b)
    local rem = math.fmod(a, b)
    local div = (a - rem) / b
    if rem ~= 0 then
      if (rem < 0) ~= (b < 0) then
        rem = rem + b
        div = div - 1
      end
    else
      rem = b < 0 and -0.0 or 0.0
    end
    if div == 0 then return 0.0 * (a / b), rem end
    local floor = math.floor(div)
    if div - floor > 0.5 then floor = floor + 1 end
    return floor + 0.0, rem
  end

  local function numeric(op, a, b)
    if I.isint(a) and I.isint(b) then
      if op == "Add" then return I.add(a, b) end
      if op == "Sub" then return I.sub(a, b) end
      if op == "Mult" then return I.mul(a, b) end
      if op == "Div" then return I.ratio(a, b) end
      if op == "FloorDiv" then return (I.divmod(a, b)) end
      if op == "Mod" then return I.mod(a, b) end
      if op == "LShift" or op == "RShift" then return I.shift(a, b, op == "LShift") end
      if op == "BitAnd" or op == "BitOr" or op == "BitXor" then return I.bitwise(op, a, b) end
      if op ~= "Pow" then unsupported("numeric operator " .. op) end
      if not I.negative(b) then return I.pow(a, b) end
    end
    if op == "LShift" or op == "RShift" or op == "BitAnd" or op == "BitOr" or op == "BitXor" then
      fail("TypeError", "unsupported operand type(s) for " .. symbol[op] .. ": '" .. P.type_name(a) .. "' and '" .. P.type_name(b) .. "'")
    end
    a, b = I.float(a), I.float(b)
    if op == "Add" then return a + b end
    if op == "Sub" then return a - b end
    if op == "Mult" then return a * b end
    if op == "Div" or op == "FloorDiv" or op == "Mod" then
      if b == 0 then
        local what = op == "Mod" and "float modulo" or op == "FloorDiv" and "float floor division" or "float division"
        fail("ZeroDivisionError", what .. " by zero")
      end
      if op == "Div" then return a / b end
      local quotient, remainder = floating_divmod(a, b)
      if op == "FloorDiv" then return quotient end
      return remainder
    end
    if op == "Pow" then
      if math.abs(b) == math.huge or math.abs(a) == math.huge then return a ^ b end
      if a == 0 and b < 0 then fail("ZeroDivisionError", "0.0 cannot be raised to a negative power") end
      if a < 0 and b % 1 ~= 0 and b == b then
        return P.bin("Pow", P.complex(a, 0.0), b)
      end
      local result = a ^ b
      if math.abs(result) == math.huge then
        P.raise(P.make_exception(P.builtins.OverflowError, {34, "Numerical result out of range"}))
      end
      return result
    end
    unsupported("numeric operator " .. op)
  end

  local function append(out, v)
    for i = 1, v.n do out[#out + 1] = v.data[i] end
  end

  local function repeat_sequence(v, count, tag)
    if P.byte_kind(tag) then
      if tag == "bytes" and count == 1 then return v end
      return P[tag](repeat_sequence(v.raw, count, "string"))
    end
    if tag == "tuple" and (count == 1 or v.n == 0) then return v end
    if tag == "string" then
      if #v == 0 or count <= 0 then return "" end
      if count > P.MAX_OUTPUT_BYTES // #v then fail("MemoryError") end
      return string.rep(v, count)
    end
    local out = {}
    if v.n ~= 0 then
      if count > 0x7fffffff // v.n then fail("MemoryError") end
      for _ = 1, count do append(out, v) end
    end
    return P[tag](out)
  end

  function P.divmod(a, b)
    local result = dispatch(a, b, "__divmod__", "__rdivmod__", false)
    if result ~= P.notimpl then return result end
    local x, y = number(a), number(b)
    if x == nil or y == nil then
      fail("TypeError",
        "unsupported operand type(s) for divmod(): '" .. P.type_name(a) .. "' and '" .. P.type_name(b) .. "'")
    end
    if I.isint(x) and I.isint(y) then return P.tuple({I.divmod(x, y)}) end
    x, y = I.float(x), I.float(y)
    if y == 0 then fail("ZeroDivisionError", "float divmod()") end
    return P.tuple({floating_divmod(x, y)})
  end

  -- Python subclasses have table storage and must reach slot dispatch.
  -- Unboxed numbers have no user slots. Keep overflow checks in numeric().
  local function exact_pair(op, a, b)
    return type(a) == "number" and type(b) == "number" and op ~= "MatMult"
  end

  local function unsupported_operands(op, a, b, assigning)
    local left, right = P.type_name(a), P.type_name(b)
    if op == "Add" and sequence(kind(P.payload(a))) then
      local raw = P.typeof(P.payload(a)).name
      if P.byte_kind(raw) then fail("TypeError", "can't concat " .. right .. " to " .. left) end
      fail("TypeError", "can only concatenate " .. raw .. ' (not "' .. right .. '") to ' .. raw)
    end
    local sign = symbol[op] .. (assigning and "=" or "")
    if sign == "**" then sign = "** or pow()" end
    fail("TypeError", "unsupported operand type(s) for " .. sign .. ": '" .. left .. "' and '" .. right .. "'")
  end

  local function repeat_count(value)
    if not I.isint(P.payload(value)) and type(value) ~= "boolean" and not P.special_raw(value, "__index__") then
      fail("TypeError", "can't multiply sequence by non-int of type '" .. P.type_name(value) .. "'")
    end
    return P.index(value)
  end

  function P.bin(op, a, b, assigning)
    if exact_pair(op, a, b) then return numeric(op, a, b) end
    if op == "Mod" then
      local ak = kind(a)
      if ak == "string" then
        if not (kind(b) == "instance" and P.issubclass(b.cls, P.builtins.str) and P.special_raw(b, "__rmod__") ~= nil) then
          return P.percent_format(a, b)
        end
      elseif P.byte_kind(ak) then
        if not (kind(b) == "instance" and P.issubclass(b.cls, P.builtins[ak]) and P.special_raw(b, "__rmod__") ~= nil) then
          return P.byte_format(a, b)
        end
      end
    end
    local method = suffix[op]
    local result = dispatch(a, b, "__" .. method .. "__", "__r" .. method .. "__", false)
    if result ~= P.notimpl then return result end
    if op == "MatMult" then unsupported_operands(op, a, b, assigning) end
    local ak, bk = kind(a), kind(b)
    local x, y = number(a), number(b)
    if x ~= nil and y ~= nil then
      if ak == "boolean" and bk == "boolean"
        and (op == "BitAnd" or op == "BitOr" or op == "BitXor") then
        return numeric(op, x, y) ~= 0
      end
      return numeric(op, x, y)
    end
    if P.setlike(a) or P.setlike(b) then
      local combined = P.set_binary(op, a, b)
      if combined ~= P.notimpl then return combined end
    end
    if op == "BitOr" and ak == "dict" and bk == "dict" then return P.dict_union(a, b) end
    if op == "Add" and ak == "instance" then
      local slot = P.special_raw(a,"__add__")
      if kind(slot) == "native" and slot.concat_base and slot.concat_base == a.cls.layout then
        return P.call(slot,{a,b},{})
      end
    end
    if op == "Add" and sequence(ak) then
      b = P.payload(b)
      bk = kind(b)
      if P.byte_kind(ak) and (P.byte_kind(bk) or P.is_memoryview(b)) then
        return P[ak](a.raw .. P.buffer(b, "TypeError"))
      end
    end
    if op == "BitOr" then
      local union = P.make_union(a, b)
      if union ~= P.notimpl then return union end
    end
    if op == "Add" and ak == bk and sequence(ak) then
      if ak == "string" then return a .. b end
      local out = {}
      append(out, a)
      append(out, b)
      return P[ak](out)
    end
    if op == "Mult" then
      if builtin_repeat(a, "__mul__") then
        local raw = P.payload(a)
        return repeat_sequence(raw, repeat_count(b), kind(raw))
      end
      if builtin_repeat(b, "__rmul__") then
        local raw = P.payload(b)
        return repeat_sequence(raw, repeat_count(a), kind(raw))
      end
    end
    unsupported_operands(op, a, b, assigning)
  end

  function P.inplace(op, a, b)
    if exact_pair(op, a, b) then return numeric(op, a, b) end
    local result = invoke(a, "__i" .. suffix[op] .. "__", {b})
    if result ~= P.notimpl then return result end
    if kind(a) == "set" then
      local updated = P.set_inplace(op, a, b)
      if updated ~= P.notimpl then return updated end
    end
    if kind(a) == "dict" and op == "BitOr" then
      P.update(a, b, true)
      return a
    end
    if (kind(a) == "list" or kind(a) == "bytearray") and (op == "Mult" or op == "Add") then
      -- A reflected numeric slot takes precedence over sequence fallback.
      result = invoke(b, "__r" .. suffix[op] .. "__", {a})
      if result ~= P.notimpl then return result end
      if kind(a) == "bytearray" then
        if op == "Mult" then
          local count = repeat_count(b)
          if count ~= 1 and #a.raw > 0 then P.require_resizable(a) end
          a.raw = repeat_sequence(a, count, "bytearray").raw
        else
          -- += holds a buffer from the right operand while resizing the left.
          if a == P.payload(b) and #a.raw > 0 then fail("BufferError", "Existing exports of data: object cannot be re-sized") end
          local part = P.buffer(b, "TypeError")
          if #part > 0 then P.require_resizable(a) end
          a.raw = a.raw .. part
        end
        return a
      end
      if op == "Mult" then
        local count = repeat_count(b)
        if count <= 0 then
          a.data, a.n = {}, 0
        elseif count > 1 and a.n > 0 then
          local original = a.n
          if count > 0x7fffffff // original then fail("MemoryError") end
          for _ = 2, count do
            table.move(a.data, 1, original, a.n + 1, a.data)
            a.n = a.n + original
          end
        end
        return a
      end
      local insert = function(value)
        a.n = a.n + 1
        a.data[a.n] = value
      end
      if rawequal(a, b) then
        for i = 1, a.n do insert(a.data[i]) end
      else
        for value in P.iter(b) do insert(value) end
      end
      return a
    end
    return P.bin(op, a, b, true)
  end

  local unary = {USub="__neg__", UAdd="__pos__", Invert="__invert__"}
  -- Only unboxed numbers can skip slot dispatch. Lua promotes mixed
  -- arithmetic to float. Retry integer overflow in the wide helpers.
  local number_type = math.type
  local function specialize(fallback)
    local function add(a, b)
      if number_type(a) and number_type(b) then
        -- A wrapped sum moves opposite to the sign of the addend.
        local result = a + b
        if b >= 0 then
          if result >= a then return result end
        elseif result < a then
          return result
        end
        if number_type(result) ~= "integer" then return result end
        return I.add(a, b)
      end
      -- Plain strings have no subclass hooks to override concatenation.
      if type(a) == "string" and type(b) == "string" then return a .. b end
      return fallback("Add", a, b)
    end
    local function sub(a, b)
      if number_type(a) and number_type(b) then
        -- Compare directly so the minimum integer never needs negating.
        local result = a - b
        if (b <= 0) == (result >= a) or number_type(result) ~= "integer" then return result end
        return I.sub(a, b)
      end
      return fallback("Sub", a, b)
    end
    local function mul(a, b)
      local left_type, right_type = number_type(a), number_type(b)
      if left_type and right_type then
        if left_type ~= "integer" or right_type ~= "integer" then return a * b end
        -- Two signed 32-bit factors always fit in a signed 64-bit product.
        if a >= -0x80000000 and a < 0x80000000 and b >= -0x80000000 and b < 0x80000000 then return a * b end
        return I.mul(a, b)
      end
      return fallback("Mult", a, b)
    end
    local function mod(a, b)
      -- Lua also uses floor remainder. Leave division by zero to Python.
      if number_type(a) == "integer" and number_type(b) == "integer" and b ~= 0 then return a % b end
      return fallback("Mod", a, b)
    end
    return add, sub, mul, mod
  end
  P.binAdd, P.binSub, P.binMult, P.binMod = specialize(P.bin)
  P.inplaceAdd, P.inplaceSub, P.inplaceMult, P.inplaceMod = specialize(P.inplace)

  function P.unary(op, a)
    if op == "Not" then return not P.truth(a) end
    local method = P.special(a, unary[op])
    if method ~= nil then return P.call(method, {}, {}) end
    local value = number(a)
    if value == nil or (op == "Invert" and not I.isint(value)) then
      local symbol = ({USub="-", UAdd="+", Invert="~"})[op]
      fail("TypeError", "bad operand type for unary "..symbol..": "..P.repr(P.type_name(a)))
    end
    if op == "USub" then
      if I.isint(value) then return I.neg(value) end
      return -value
    end
    if op == "UAdd" then return value end
    return I.bitwise("BitXor", integer(value), -1)
  end

  local order = {
    Lt={"__lt__", "__gt__", "<"}, Gt={"__gt__", "__lt__", ">"},
    LtE={"__le__", "__ge__", "<="}, GtE={"__ge__", "__le__", ">="},
  }

  local function ordering(op, a, b)
    if op == "Lt" then return a < b end
    if op == "Gt" then return a > b end
    if op == "LtE" then return a <= b end
    return a >= b
  end

  local function string_order(a, b)
    for i = 1, math.min(#a, #b) do
      local x, y = a:byte(i), b:byte(i)
      if x ~= y then return x - y end
    end
    return #a - #b
  end

  local function identical(a, b)
    if type(a) == "number" and type(b) == "number" then
      if math.type(a) ~= math.type(b) then return false end
      if math.type(a) == "float" then
        if a ~= a and b ~= b then return string.pack("d", a) == string.pack("d", b) end
        if a == 0 and b == 0 then return (1 / a < 0) == (1 / b < 0) end
      end
      return a == b
    end
    return rawequal(a, b)
  end
  P.identical = identical

  local cmp_depth = 0
  local function guarded_compare(fn)
    if cmp_depth >= 120 then fail("RecursionError", "maximum recursion depth exceeded in comparison") end
    cmp_depth = cmp_depth + 1
    local ok, res = pcall(fn)
    cmp_depth = cmp_depth - 1
    if not ok then error(res, 0) end
    return res
  end
  P.guarded_compare = guarded_compare

  function P.compare(op, a, b)
    if type(a) == "number" and type(b) == "number" then
      if op == "Eq" then return a == b end
      if op == "NotEq" then return a ~= b end
      if order[op] then return ordering(op, a, b) end
    end
    if op == "Eq" then return P.eq(a, b) end
    if op == "NotEq" then
      local result = dispatch(a, b, "__ne__", "__ne__", true)
      if result ~= P.notimpl then return result end
      if kind(a) == "instance" or kind(b) == "instance" or kind(a) == "class" or kind(b) == "class" then
        return not identical(a, b)
      end
      return not P.truth(P.eq(a, b))
    end
    if op == "Is" then return identical(a, b) end
    if op == "IsNot" then return not identical(a, b) end
    if op == "In" then return P.contains(b, a) end
    if op == "NotIn" then return not P.contains(b, a) end
    local methods = order[op]
    local result = dispatch(a, b, methods[1], methods[2], true)
    if result ~= P.notimpl then return result end
    local x, y = number(a), number(b)
    if x ~= nil and y ~= nil then
      local cmp = I.cmp(x, y)
      return cmp ~= nil and ordering(op, cmp, 0)
    end
    if P.setlike(a) and P.setlike(b) then return P.set_compare(op, a, b) end
    local ak = kind(a)
    if P.byte_kind(ak) and P.byte_kind(kind(b)) then return ordering(op, string_order(a.raw, b.raw), 0) end
    if ak == kind(b) then
      if ak == "slice" then return P.compare(op, P.slice_parts(a), P.slice_parts(b)) end
      if ak == "string" then return ordering(op, string_order(a, b), 0) end
      if ak == "tuple" or ak == "list" then
        return guarded_compare(function()
          local i = 1
          while i <= a.n and i <= b.n do
            local left, right = a.data[i], b.data[i]
            if not identical(left, right) and not P.truth(P.eq(left, right)) then
              return P.compare(op, left, right)
            end
            i = i + 1
          end
          return ordering(op, a.n, b.n)
        end)
      end
    end
    fail("TypeError", "'" .. methods[3] .. "' not supported between instances of '"
      .. P.type_name(a) .. "' and '" .. P.type_name(b) .. "'")
  end
end

return M
