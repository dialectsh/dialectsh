-- SPDX-License-Identifier: MIT
-- Built-in subclasses keep Python identity and an ordinary class dictionary.
-- Only the native descriptor that wins lookup may unwrap their private storage.
local M = {}

function M.install(P)
  local B, N, kind, fail = P.builtins, P.none, P.kind, P.fail

  function P.payload(value)
    if kind(value) == "instance" and value.storage ~= nil then return value.storage end
    return value
  end

  local function tail(args)
    return table.move(args, 2, #args, 1, {})
  end

  local function unwrap(base, obj, key)
    if obj == nil and key then
      fail("TypeError", "unbound method " .. base.name .. "." .. key .. "() needs an argument")
    end
    if obj == nil then fail("TypeError", "missing receiver") end
    if kind(obj) == "instance" and obj.cls.layout == base and obj.storage ~= nil then
      return obj.storage
    end
    if P.typeof(obj) == base then return obj end
    if base == B.int and type(obj) == "boolean" then return P.integer(obj) end
    if key then
      fail("TypeError", "descriptor '" .. key .. "' for '" .. base.name ..
        "' objects doesn't apply to a '" .. P.typeof(obj).name .. "' object")
    end
    fail("TypeError", "incompatible receiver for " .. base.name)
  end

  local function method(base, key, low, high, fn)
    local result = P.native_method(function(args, kw)
      if #kw ~= 0 or #args < low + 1 or #args > high + 1 then P.bad_call(args, kw, low + 1, high + 1) end
      return fn(unwrap(base, args[1]), table.unpack(args, 2))
    end)
    base.namespace[key] = result
    return result
  end

  local function simple(base, key, arity, fn)
    return method(base, key, arity, arity, fn)
  end

  local function promote(name, group, empty)
    local ctor = B[name]
    local ns = {}
    local base = P.class(name, {B.object}, ns)
    base.layout, base.constructor = base, ctor
    B[name] = base
    ns.__new__ = P.native(function(args, kw)
      local cls = args[1]
      if kind(cls) ~= "class" or cls.layout ~= base or cls == B.bool then fail("TypeError", "incompatible allocator") end
      local obj
      if cls ~= base then
        obj = P.instance(cls)
        -- A subclass with its own initializer consumes the keywords.
        if (base == B.float or base == B.map or base == B.filter) and #kw > 0
          and P.special_raw(obj, "__init__") ~= B.object.namespace.__init__ then kw = {} end
      end
      local value
      if empty then value = empty() else value = P.call(ctor, tail(args), kw) end
      if cls == base then return value end
      obj.storage = P.payload(value)
      return obj
    end)
    -- Methods receive base storage even when the most derived class replaces
    -- __iter__, __len__, or another slot. A direct list.append(x, y) bypasses
    -- x.append in exactly the same way as a call through super().
    for key, body in pairs(P.method_tables[group] or {}) do
      ns[key] = P.native_method(function(args, kw)
        local receiver = unwrap(base, args[1], key)
        if #kw > 0 and P.positional_only[body] then
          fail("TypeError", name .. "." .. key .. "() takes no keyword arguments")
        end
        return body(receiver, tail(args), kw)
      end)
    end
    return base
  end

  local function comparable(base, numeric)
    simple(base, "__repr__", 0, P.repr).storage_repr = true
    local function accepts(x, y)
      if numeric then
        if base == B.int then return P.ints.isint(y) or type(y) == "boolean" end
        return kind(y) == "number" or type(y) == "boolean"
      end
      if P.byte_kind(kind(x)) then return P.byte_kind(kind(y)) end
      return kind(x) == kind(y)
    end
    for op, key in pairs({Eq="eq", NotEq="ne", Lt="lt", LtE="le", Gt="gt", GtE="ge"}) do
      simple(base, "__" .. key .. "__", 1, function(x, other)
        local y = P.payload(other)
        if kind(x) == "bytes" and kind(y) == "bytearray" and y.array_format then return P.notimpl end
        if not accepts(x, y) then return P.notimpl end
        return P.compare(op, x, y)
      end)
    end
  end

  local function iterable(base)
    simple(base, "__len__", 0, P.length)
    simple(base, "__iter__", 0, P.iter_object)
    simple(base, "__contains__", 1, P.contains)
    simple(base, "__getitem__", 1, P.get)
  end

  local function sequence(base)
    comparable(base)
    iterable(base)
    local concat = simple(base, "__add__", 1, function(x, other)
      local y = P.payload(other)
      if P.byte_kind(kind(x)) and P.is_memoryview(y) then
        return P[kind(x)](x.raw .. P.buffer(y, "TypeError"))
      end
      if kind(x) ~= kind(y) and not (P.byte_kind(kind(x)) and P.byte_kind(kind(y))) then
        fail("TypeError","can only concatenate "..base.name..' (not "'..P.typeof(other).name..'") to '..base.name)
      end
      return P.bin("Add", x, y)
    end)
    concat.concat_base = base
    local function repeat_items(x, count)
      local raw = P.payload(count)
      if not P.ints.isint(raw) and type(raw) ~= "boolean" and not P.special_raw(count, "__index__") then
        return P.notimpl
      end
      return P.bin("Mult", x, P.index(count))
    end
    simple(base, "__mul__", 1, repeat_items)
    simple(base, "__rmul__", 1, repeat_items)
  end

  local operators = {
    Add="add", Sub="sub", Mult="mul", Div="truediv", FloorDiv="floordiv",
    Mod="mod", Pow="pow", Divmod="divmod", BitAnd="and", BitOr="or",
    BitXor="xor", LShift="lshift", RShift="rshift",
  }
  local function numeric(base)
    comparable(base, true)
    simple(base, "__bool__", 0, P.truth)
    simple(base, "__hash__", 0, function(x) return P.call(B.hash, {x}, {}) end)
    simple(base, "__int__", 0, function(x) return P.call(B.int, {x}, {}) end)
    simple(base, "__float__", 0, function(x) return P.call(B.float, {x}, {}) end)
    simple(base, "__abs__", 0, function(x) return P.call(B.abs, {x}, {}) end)
    simple(base, "__pos__", 0, function(x) return P.unary("UAdd", x) end)
    simple(base, "__neg__", 0, function(x) return P.unary("USub", x) end)
    if base == B.int then
      for _, name in ipairs({"numerator", "denominator", "real", "imag"}) do
        local get = P.native(function(args) return P.attr(unwrap(base, args[1]), name) end)
        base.namespace[name] = P.call(B.property, {get}, {})
      end
      simple(base, "__index__", 0, P.integer)
      simple(base, "__invert__", 0, function(x) return P.unary("Invert", x) end)
    end
    for op, key in pairs(operators) do
      local bits = op:match("^Bit") or op:match("Shift$")
      if base == B.int or not bits then
        local function apply(x, other, reverse)
          local y = P.payload(other)
          if type(y) ~= "boolean" and kind(y) ~= "number" then return P.notimpl end
          if math.type(y) == "float" and base == B.int then return P.notimpl end
          if reverse then x, y = y, x end
          if op == "Divmod" then return P.divmod(x, y) end
          return P.bin(op, x, y)
        end
        if op == "Pow" then
          local function power(reverse)
            return function(x, other, mod)
              if mod == nil or mod == N then return apply(x, other, reverse) end
              if base == B.float then fail("TypeError", "pow() 3rd argument not allowed unless all arguments are integers") end
              local y, m = P.payload(other), P.payload(mod)
              if not P.ints.isint(y) and type(y) ~= "boolean" then return P.notimpl end
              if not P.ints.isint(m) and type(m) ~= "boolean" then return P.notimpl end
              if reverse then x, y = y, x end
              return P.ints.powmod(P.integer(x), P.integer(y), P.integer(m))
            end
          end
          method(base, "__pow__", 1, 2, power(false))
          method(base, "__rpow__", 1, 2, power(true))
        else
          simple(base, "__" .. key .. "__", 1, function(x, other) return apply(x, other, false) end)
          simple(base, "__r" .. key .. "__", 1, function(x, other) return apply(x, other, true) end)
        end
      end
    end
  end

  local function mutable_list(base)
    base.namespace.__hash__ = N
    method(base, "__init__", 0, 1, function(x, source)
      x.data, x.n = {}, 0
      if source ~= nil then
        P.check_materialize(source)
        for item in P.iter(source) do P.push(x, item) end
      end
      return N
    end)
    simple(base, "__setitem__", 2, function(x, key, value)
      P.set(x, key, value)
      return N
    end)
    simple(base, "__delitem__", 1, function(x, key)
      P.delete(x, key)
      return N
    end)
    simple(base, "__reversed__", 0, function(x) return P.call(B.reversed, {x}, {}) end)
    for op, key in pairs({Add="__iadd__", Mult="__imul__"}) do
      base.namespace[key] = P.native_method(function(args, kw)
        if #args ~= 2 or #kw ~= 0 then P.bad_call(args, kw, 2, 2) end
        local obj, other = args[1], args[2]
        local data = unwrap(base, obj)
        if op == "Add" then
          if obj == other then other = data end
          P.call(P.method(data, "extend"), {other}, {})
        else
          P.inplace(op, data, P.index(other))
        end
        return obj
      end)
    end
  end

  function P.install_layouts()
    local list = promote("list", "list", function() return P.list({}) end)
    sequence(list)
    mutable_list(list)
    P.install_dict(promote, simple, unwrap)
    P.install_sets(promote, simple, unwrap)
    P.install_bytes(promote, simple, unwrap, sequence)
    local tuple = promote("tuple", "tuple")
    sequence(tuple)
    simple(tuple, "__hash__", 0, function(x) return P.call(B.hash, {x}, {}) end)
    local str = promote("str", "string")
    str.namespace.maketrans = P.call(P.builtins.staticmethod, {P.native(P.str_maketrans)}, {})
    sequence(str)
    simple(str, "__str__", 0, function(x) return x end)
    str.namespace.__format__ = P.native_method(function(args, kw)
      if #args ~= 2 or #kw ~= 0 then P.bad_call(args, kw, 2, 2) end
      local x, spec = unwrap(str, args[1]), P.payload(args[2])
      if type(spec) ~= "string" then fail("TypeError", P.must_be("__format__() argument", "str", spec)) end
      if spec == "" then return P.str_object(args[1]) end
      return P.format(x, -1, spec)
    end)
    simple(str, "__hash__", 0, function(x) return P.call(B.hash, {x}, {}) end)
    simple(str, "__mod__", 1, P.percent_format)
    numeric(promote("int", "int"))
    P.install_byte_conversions()
    numeric(promote("float"))
    R.need("python/real").install(P, method, unwrap)
    local boolean = P.class("bool", {B.int}, {})
    boolean.constructor, boolean.final = B.bool, true
    B.bool = boolean
    boolean.namespace.__new__ = P.native(function(args, kw)
      if args[1] ~= boolean then fail("TypeError", P.bad_allocation("bool", args[1])) end
      return P.call(boolean.constructor, tail(args), kw)
    end)
    simple(boolean, "__repr__", 0, P.repr)
    for op, key in pairs({BitAnd="and", BitOr="or", BitXor="xor"}) do
      local function bit(x, other, reverse)
        local y = P.payload(other)
        if type(y) ~= "boolean" and not P.ints.isint(y) then return P.notimpl end
        if reverse then x, y = y, x end
        return P.bin(op, x, y)
      end
      simple(boolean, "__" .. key .. "__", 1, function(x, other) return bit(x, other, false) end)
      simple(boolean, "__r" .. key .. "__", 1, function(x, other) return bit(x, other, true) end)
    end
    local slice = promote("slice", "slice")
    slice.final = true
    simple(slice, "__hash__", 0, function(x) return P.call(B.hash, {x}, {}) end)
    simple(slice, "__repr__", 0, P.repr)
    local range = promote("range", "range")
    range.final = true
    iterable(range)
    simple(range, "__hash__", 0, function(x) return P.call(B.hash, {x}, {}) end)
    simple(range, "__repr__", 0, P.repr)
    for _, name in ipairs({"map", "filter", "zip", "enumerate"}) do
      local base = promote(name)
      base.namespace.__iter__ = P.native_method(function(args, kw)
        if #args ~= 1 or #kw ~= 0 then P.bad_call(args, kw, 1, 1) end
        unwrap(base, args[1])
        return args[1]
      end)
      simple(base, "__next__", 0, function(x)
        return P.call(P.next_method(x), {}, {})
      end)
    end
  end
end

return M
