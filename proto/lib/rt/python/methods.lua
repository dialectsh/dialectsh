-- SPDX-License-Identifier: MIT
-- Populate builtin method tables for attribute lookup during runtime setup.
local M = {}

function M.install(P)
  local kind, integer, fail = P.kind, P.integer, P.fail
  local N, B = P.none, P.builtins
  local I = P.ints

  local methods = {list = {}, tuple = {}, dict = {}, set = {}, string = {}, slice = {}, range = {}, int = {}}

  P.direct_methods = {[0]={}, {}, {}, {}}
  P.positional_only = {}
  function P.fixed_method(minimum, maximum, body)
    local function method(obj, args, kw)
      if #args < minimum or #args > maximum or #kw ~= 0 then P.bad_call(args, kw, minimum, maximum) end
      return body(obj, table.unpack(args))
    end
    P.positional_only[method] = true
    return method
  end

  P.MAX_OUTPUT_BYTES = 0x7fffffff
  P.MIN_TABSIZE, P.MAX_TABSIZE = -2147483648, 2147483647
  function P.left_padding(mode, pad, width)
    if mode == "rjust" then return pad end
    -- An odd extra space goes left only when the width is odd.
    if mode == "center" then return pad // 2 + (pad & width & 1) end
    return 0
  end

  -- P.positional can call these bodies without packing arguments.
  local function fixed(minimum, maximum, body)
    local method = P.fixed_method(minimum, maximum, body)
    for n = minimum, math.min(3, maximum) do P.direct_methods[n][method] = body end
    return method
  end

  local function bounded_index(i, n)
    i = P.clip_index(P.wide_index(i))
    if i < 0 then i = n + i end
    return math.max(0, math.min(i, n))
  end

  methods.slice.indices = fixed(1, 1, P.slice_indices)
  methods.int.bit_length = fixed(0, 0, function(x) return I.bit_length(integer(x)) end)
  methods.int.bit_count = fixed(0, 0, function(x) return I.bit_count(integer(x)) end)

  methods.int.as_integer_ratio = fixed(0, 0, function(x) return P.tuple({integer(x), 1}) end)
  methods.int.is_integer = fixed(0, 0, function() return true end)
  methods.int.conjugate = fixed(0, 0, integer)

  local function range_search(obj, needle, count_all)
    if type(needle) == "boolean" or I.isint(needle) then
      if P.contains(obj, needle) then
        if count_all then return 1 end
        return (I.divmod(I.sub(integer(needle), obj.start), obj.step))
      end
      if count_all then return 0 end
    else
      -- A non-integer can compare equal to multiple elements.
      local i, total = 0, 0
      for value in P.iter(obj) do
        if P.truth(P.eq(value, needle)) then
          if not count_all then return i end
          total = I.add(total, 1)
        end
        i = I.add(i, 1)
      end
      if count_all then return total end
    end
    local number = I.isint(P.payload(needle)) or type(needle) == "boolean"
    fail("ValueError", number and P.repr(needle) .. " is not in range" or "sequence.index(x): x not in sequence")
  end
  for _,name in ipairs({"__eq__","__ne__","__lt__","__le__","__gt__","__ge__"}) do
    methods.range[name] = fixed(1,1,function(obj, other)
      if kind(other) ~= "range" then return P.notimpl end
      if name == "__eq__" then return P.eq(obj,other) end
      if name == "__ne__" then return not P.eq(obj,other) end
      return P.notimpl
    end)
  end
  methods.range.__reduce__ = fixed(0,0,function(obj)
    return P.tuple({B.range,P.tuple({obj.start,obj.stop,obj.step})})
  end)
  methods.range.count = fixed(1, 1, function(obj, value) return range_search(obj, value, true) end)
  methods.range.index = fixed(1, 1, function(obj, value) return range_search(obj, value, false) end)

  methods.list.append = fixed(1, 1, function(obj, value)
    P.push(obj, value)
    return N
  end)

  methods.list.insert = fixed(2, 2, function(obj, i, value)
    i = P.index(i)
    table.insert(obj.data, bounded_index(i, obj.n) + 1, value)
    obj.n = obj.n + 1
    return N
  end)

  methods.list.extend = fixed(1, 1, function(obj, values)
    P.check_materialize(values)
    local iterable = values
    if obj == P.payload(values) then
      local copy = {}
      for i = 1, obj.n do copy[i] = obj.data[i] end
      iterable = P.list(copy)
    end
    for value in P.iter(iterable) do P.push(obj, value) end
    return N
  end)

  methods.list.pop = fixed(0, 1, function(obj, i)
    i = i == nil and obj.n - 1 or P.index(i)
    if i < 0 then i = obj.n + i end
    if i < 0 or i >= obj.n then
      fail("IndexError", obj.n == 0 and "pop from empty list" or "pop index out of range")
    end
    obj.n = obj.n - 1
    return table.remove(obj.data, i + 1)
  end)

  methods.list.sort = function(obj, args, kw)
    if #args ~= 0 then fail("TypeError", "sort() takes no positional arguments") end
    -- CPython temporarily exposes an empty list to keys and comparators.
    local original = P.list(obj.data)
    local touched = false
    local temp = setmetatable({}, {
      __newindex = function(t, k, v)
        touched = true
        rawset(t, k, v)
      end,
    })
    obj.data, obj.n = temp, 0
    local ok, sorted = pcall(P.call, B.sorted, {original}, kw)
    local modified = touched or obj.n ~= 0 or obj.data ~= temp
    local restored = ok and sorted or original
    obj.data, obj.n = restored.data, restored.n
    if not ok then error(sorted, 0) end
    if modified then fail("ValueError", "list modified during sort") end
    return N
  end

  methods.list.reverse = fixed(0, 0, function(obj)
    local data, n = obj.data, obj.n
    for i = 1, n // 2 do data[i], data[n + 1 - i] = data[n + 1 - i], data[i] end
    return N
  end)

  local function count(obj, needle)
    local total, i = 0, 1
    while i <= obj.n do
      if P.identical(obj.data[i], needle) or P.truth(P.eq(obj.data[i], needle)) then total = total + 1 end
      i = i + 1
    end
    return total
  end

  local function index(obj, needle, start, stop)
    start = start == nil and 0 or P.clip_index(P.wide_index(start))
    stop = stop == nil and math.maxinteger or P.clip_index(P.wide_index(stop))
    if start < 0 then start = math.max(0, obj.n + start) end
    if stop < 0 then stop = math.max(0, obj.n + stop) end
    while start < stop and start < obj.n do
      local item = obj.data[start + 1]
      if P.identical(item, needle) or P.truth(P.eq(item, needle)) then return start end
      start = start + 1
    end
    fail("ValueError", kind(obj) == "tuple" and "tuple.index(x): x not in tuple" or P.repr(needle) .. " is not in list")
  end
  methods.list.count = fixed(1, 1, count)
  methods.tuple.count = methods.list.count
  methods.list.index = fixed(1, 3, index)
  methods.tuple.index = methods.list.index
  methods.list.copy = fixed(0, 0, function(obj)
    return P.list(table.move(obj.data, 1, obj.n, 1, {}))
  end)
  methods.list.clear = fixed(0, 0, function(obj)
    obj.data, obj.n = {}, 0
    return N
  end)
  methods.list.remove = fixed(1, 1, function(obj, needle)
    local i = 1
    while i <= obj.n do
      local item = obj.data[i]
      if P.identical(item, needle) or P.truth(P.eq(item, needle)) then
        -- Equality can mutate the list before the matching slice is removed.
        if i <= obj.n then
          table.remove(obj.data, i)
          obj.n = obj.n - 1
        end
        return N
      end
      i = i + 1
    end
    fail("ValueError", "list.remove(x): x not in list")
  end)

  methods.dict.get = fixed(1, 2, function(obj, key, fallback)
    local value=P.lookup(obj,key)
    if value~=nil then return value end
    if fallback==nil then return N end
    return fallback
  end)

  methods.dict.setdefault = fixed(1, 2, function(obj, key, fallback)
    if fallback==nil then fallback=N end
    return P.setdefault(obj,key,fallback)
  end)
  methods.dict.pop = fixed(1, 2, P.pop)
  methods.dict.clear = fixed(0, 0, P.dict_clear)
  methods.dict.copy = fixed(0, 0, P.dict_copy)
  methods.dict.popitem = fixed(0, 0, P.dict_popitem)
  methods.dict.__contains__ = fixed(1, 1, P.has)
  methods.dict.__getitem__ = fixed(1, 1, P.get)
  methods.dict.__setitem__ = fixed(2, 2, function(obj, key, value)
    P.set(obj, key, value)
    return N
  end)
  methods.dict.__delitem__ = fixed(1, 1, function(obj, key)
    P.delete(obj, key)
    return N
  end)
  methods.dict.fromkeys = fixed(1, 2, function(_, keys, value)
    if value == nil then value = N end
    local result = P.dict()
    for key in P.iter(keys) do P.set(result, key, value) end
    return result
  end)

  for _, view in ipairs({"keys","values","items"}) do
    methods.dict[view] = fixed(0, 0, function(obj)
      return {tag="view",view=view,source=obj}
    end)
  end

  methods.dict.update = function(obj, args, kw)
    if #args > 1 then P.bad_call(args, nil, 0, 1) end
    if #args == 1 then P.update(obj, args[1], true) end
    for _, entry in ipairs(kw) do
      local text, value, original_key = entry[1], entry[2], entry[3]
      P.set(obj, original_key or text, value)
    end
    return N
  end

  methods.set.add = fixed(1, 1, function(obj, value)
    P.push(obj, value)
    return N
  end)

  R.need("python/strings").install(P, methods, fixed, bounded_index)

  P.method_tables = methods

  local view_binops = {
    __or__="BitOr", __and__="BitAnd", __sub__="Sub", __xor__="BitXor",
  }
  local view_rbinops = {
    __ror__="BitOr", __rand__="BitAnd", __rsub__="Sub", __rxor__="BitXor",
  }
  local view_cmps = {
    __eq__="Eq", __ne__="NotEq", __lt__="Lt", __le__="LtE", __gt__="Gt", __ge__="GtE",
  }
  local function view_operation(arity, body)
    return P.native(function(args, kw)
      if #args ~= arity or #kw ~= 0 then P.bad_call(args, kw, arity, arity) end
      return body(table.unpack(args))
    end)
  end

  function P.view_slot(obj, name)
    if kind(obj) ~= "view" then return nil end
    if name == "__len__" then
      return view_operation(0, function()
        return obj.source.n
      end)
    elseif name == "__iter__" then
      return view_operation(0, function()
        return P.iter_object(obj)
      end)
    elseif name == "__reversed__" then
      return view_operation(0, function()
        return P.call(B.reversed, {obj}, {})
      end)
    elseif name == "__repr__" then
      return view_operation(0, function()
        return P.repr(obj)
      end)
    end
    if obj.view == "values" then return nil end
    if name == "isdisjoint" then
      return P.native(function(args, kw) return P.view_disjoint(obj, args, kw) end)
    elseif name == "__contains__" then
      return view_operation(1, function(other)
        return P.contains(obj, other)
      end)
    elseif view_binops[name] then
      local op = view_binops[name]
      return view_operation(1, function(other)
        return P.set_binary(op, obj, other)
      end)
    elseif view_rbinops[name] then
      local op = view_rbinops[name]
      return view_operation(1, function(other)
        return P.set_binary(op, other, obj)
      end)
    elseif view_cmps[name] then
      local op = view_cmps[name]
      return view_operation(1, function(other)
        return P.set_compare(op, obj, other)
      end)
    end
  end

  function P.method(obj, name)
    if kind(obj) == "view" then return P.view_slot(obj, name) end
    local group = methods[kind(obj)]
    if I.isint(obj) or type(obj) == "boolean" then group = methods.int end
    local method = group and group[name]
    if method then
      return P.native(function(args, kw)
        if #kw > 0 and P.positional_only[method] then
          fail("TypeError", P.typeof(obj).name .. "." .. name .. "() takes no keyword arguments")
        end
        return method(obj, args, kw)
      end)
    end
  end
end

return M
