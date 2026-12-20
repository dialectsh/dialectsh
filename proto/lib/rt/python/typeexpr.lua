-- SPDX-License-Identifier: MIT
-- Runtime type expressions in Python 3.13. These are ordinary values, so the
-- same operations work inside and outside annotations.
local M = {}

function M.install(P)
  local B, N, kind, fail = P.builtins, P.none, P.kind, P.fail
  local none_type = P.call(B.type, {N}, {})
  B.Ellipsis = {tag="ellipsis"}

  local function alias(origin, arguments, unpacked)
    if kind(arguments) ~= "tuple" then arguments = P.tuple({arguments}) end
    return {tag="alias", origin=origin, args=arguments, unpacked=unpacked or false}
  end

  P.alias = alias

  local function unary(fn)
    return P.native(function(args, kw)
      if #args ~= 1 or #kw ~= 0 then fail("TypeError") end
      return fn(args[1])
    end)
  end

  local function runtime_type(name, constructor)
    local cls = P.native(constructor)
    cls.name, cls.module = name, "types"
    return cls
  end

  P.typeexpr_types = {
    union=runtime_type("UnionType", function() fail("TypeError", "cannot create 'types.UnionType' instances") end),
    alias=runtime_type("GenericAlias", function(args, kw)
      if #args ~= 2 or #kw ~= 0 then fail("TypeError") end
      return alias(args[1], args[2])
    end),
  }

  local function typing_type(name,base)
    local cls = P.class(name,{base},{__module__="typing"})
    cls.constructor = P.native(function() fail("TypeError") end)
    return cls
  end
  local typing_alias = typing_type("_GenericAlias",B.object)
  local typing_union = typing_type("_UnionGenericAlias",typing_alias)
  local annotated = typing_type("_AnnotatedAlias",typing_alias)
  P.typing_alias = typing_alias
  function P.typeexpr_type(v)
    if v.typing then return typing_union end
    if kind(v.origin) == "class" and v.origin.annotated then return annotated end
    if kind(v.origin) == "class" and (v.origin.parameters or v.origin.typing_form) then return typing_alias end
    return P.typeexpr_types[kind(v)]
  end

  function P.is_type(v)
    local t = kind(v)
    return t == "class" or t == "type" or (t == "native" and v.name ~= nil)
  end

  local function contains(values, item)
    for _, value in ipairs(values) do
      if rawequal(value, item) or P.truth(P.eq(value, item)) then return true end
    end
    return false
  end

  function P.make_union(left, right, typing)
    local function valid(v)
      if kind(v) == "instance" and (v.parameter or v.type_alias or v.forward) then return true end
      return v == N or kind(v) == "union" or kind(v) == "alias" or P.is_type(v)
    end
    if (left == N and right == N) or not valid(left) or not valid(right) then fail("TypeError") end
    local items = {}
    local function add(value)
      if value == N then value = none_type end
      if kind(value) == "instance" and value.parameter then typing = true end
      if kind(value) == "union" then
        typing = typing or value.typing
        for _, member in ipairs(value.args.data) do add(member) end
      elseif not contains(items, value) then
        items[#items+1] = value
      end
    end
    add(left)
    add(right)
    if #items == 1 then return items[1] end
    return {tag="union", args=P.tuple(items), typing=typing}
  end

  function P.typeexpr_equal(a, b)
    if kind(a) == "alias" then
      return a.origin == b.origin and a.unpacked == b.unpacked and P.eq(a.args, b.args)
    end
    if a.args.n ~= b.args.n then return false end
    for _, member in ipairs(a.args.data) do
      if not contains(b.args.data, member) then return false end
    end
    return true
  end

  local function member_hash(item)
    return P.call(B.hash, {item}, {})
  end

  function P.typeexpr_hash(value)
    local hash = 0
    if kind(value) == "alias" then
      hash = member_hash(value.origin) ~ member_hash(value.args)
    else
      -- Union equality is independent of order.
      for _, item in ipairs(value.args.data) do hash = hash ~ (member_hash(item) * 1000003) end
    end
    return hash == -1 and -2 or hash
  end

  -- A subclass inherits the generic constructor unless its MRO provides
  -- an explicit override. Calls through the alias still use the origin.
  function P.generic_method(cls)
    for _, base in ipairs(cls.mro or {cls}) do
      if base.namespace and base.namespace.__class_getitem__ ~= nil then return end
      if base.parameters then
        return unary(function(args) return P.specialize_class(cls, base.parameters, args) end)
      end
      if base.generic or base == B.list or base == B.dict or base == B.tuple or base == B.set
        or base == B.frozenset or base == B.enumerate or base == B.BaseExceptionGroup then
        return unary(function(args) return alias(cls, args) end)
      end
    end
  end

  local function matches(error, cls)
    return type(error) == "table" and error.python and P.matches(error, cls)
  end

  local function optional(obj, name)
    local method = P.optional_attr(obj, name)
    if method ~= nil then return method end
  end

  function P.class_subscription(cls, key)
    local get = P.special(cls, "__getitem__")
    if get then return P.call(get, {key}, {}) end
    if cls == B.type then return alias(cls, key) end
    local method = optional(cls, "__class_getitem__")
    if not method then fail("TypeError", "type is not subscriptable") end
    return P.call(method, {key}, {})
  end

  function P.alias_call(value, args, kw)
    local result = P.call(value.origin, args, kw)
    if kind(result) == "instance" then
      local ok, err = pcall(P.setattr, result, "__orig_class__", value)
      if not ok and not matches(err, B.AttributeError) and not matches(err, B.TypeError) then error(err, 0) end
    end
    return result
  end

  function P.alias_iterator(value)
    local item = alias(value.origin, value.args, true)
    return P.iterator(function()
      local result = item
      item = nil
      return result
    end)
  end

  -- Resolve bases before executing the class body. All replacement hooks
  -- receive the same original tuple, retained as __orig_bases__ on success.
  function P.resolve_bases(bases)
    local resolved, original = {}, nil
    for _, base in ipairs(bases) do
      local method
      if not P.is_type(base) then method = optional(base, "__mro_entries__") end
      if method == nil then
        resolved[#resolved+1] = base
      else
        original = original or P.tuple(bases)
        local entries = P.call(method, {original}, {})
        if kind(entries) ~= "tuple" then fail("TypeError", "__mro_entries__ must return a tuple") end
        for _, cls in ipairs(entries.data) do resolved[#resolved+1] = cls end
      end
    end
    return resolved, original
  end

  function P.typeexpr_attr(value, name)
    if value.typing and name == "__origin__" then return P.typing_union end
    if kind(value) == "alias" and value.origin.annotated then
      if name == "__origin__" then return value.args.data[1] end
      if name == "__args__" then return P.tuple({value.args.data[1]}) end
      if name == "__metadata__" then return P.tuple({table.unpack(value.args.data,2)}) end
    end
    if name == "__args__" then return value.args end
    if name == "__parameters__" then return P.type_parameters(value.args) end
    if kind(value) == "alias" then
      local origin = value.origin
      if name == "__origin__" then return origin.typing_origin or origin end
      if name == "__unpacked__" then return value.unpacked end
      if name == "__mro_entries__" then return unary(function() return P.tuple({origin.typing_origin or origin}) end) end
      if name == "__typing_unpacked_tuple_args__" then return value.unpacked and origin == B.tuple and value.args or N end
      if name == "__bases__" then fail("AttributeError", name) end
      if P.is_type(origin) then
        if name == "__module__" then return origin.module or (origin.namespace and origin.namespace.__module__) or "builtins" end
        if name == "__qualname__" then return origin.name end
      end
      return P.attr(origin, name)
    end
    if name == "__module__" then return "types" end
    fail("AttributeError", name)
  end

  local function type_name(value)
    local module = value.module or (value.namespace and value.namespace.__module__)
    local prefix = type(module) == "string" and module ~= "builtins" and module .. "." or ""
    return prefix .. value.name
  end

  function P.typeexpr_repr(value, render, active)
    local union = kind(value) == "union"
    local function part(item)
      if union and item == none_type then return "None" end
      if item == B.Ellipsis then return "..." end
      local generic = kind(value.origin) == "class" and value.origin.parameters
      if (generic and kind(item) == "tuple") or (not generic and kind(item) == "list") then
        if active[item] then return "[...]" end
        active[item] = true
        local fields = {}
        for i, v in ipairs(item.data) do fields[i] = part(v) end
        active[item] = nil
        return "[" .. table.concat(fields, ", ") .. "]"
      end
      if P.is_type(item) then return type_name(item) end
      return render(item, true, active)
    end
    local parts = {}
    for i, item in ipairs(value.args.data) do
      parts[i] = part(item)
    end
    if union and value.typing then
      if #parts == 2 then
        if value.args.data[1] == none_type then return "typing.Optional[" .. parts[2] .. "]" end
        if value.args.data[2] == none_type then return "typing.Optional[" .. parts[1] .. "]" end
      end
      return "typing.Union[" .. table.concat(parts, ", ") .. "]"
    end
    if union then return table.concat(parts, " | ") end
    local args = #parts > 0 and table.concat(parts, ", ") or "()"
    return (value.unpacked and "*" or "") .. part(value.origin) .. "[" .. args .. "]"
  end
end

return M
