-- SPDX-License-Identifier: MIT
-- Runtime type expressions in Python 3.13. These are ordinary values, so the
-- same operations work inside and outside annotations.
local M = {}

function M.install(P)
  local B, N, kind, fail = P.builtins, P.none, P.kind, P.fail
  local none_type = P.call(B.type, {N}, {})
  B.Ellipsis = {tag="ellipsis"}

  local singletons = {}
  for _,value in ipairs({N,B.Ellipsis,B.NotImplemented}) do
    local cls = P.typeof(value)
    singletons[cls] = value
    cls.constructor = P.native(function(a,k)
      if #a ~= 0 or #k ~= 0 then P.bad_call(a, k, 0, 0) end
      return value
    end)
  end

  local none_members=P.dict()
  none_type.members=none_members
  P.set(none_members,"__doc__","The type of the None singleton.")
  local function none_slot(name,n,fn)
    local descriptor=P.native_method(function(a,k)
      if #a~=n or #k~=0 or a[1]~=N then
        if #a~=n or #k~=0 then P.bad_call(a,k,n,n) end
        fail("TypeError",P.wrong_receiver(name,"NoneType",a[1]))
      end
      return fn(a[2])
    end)
    descriptor.slot_name,descriptor.slot_owner=name,none_type
    P.set(none_members,name,descriptor)
  end
  none_slot("__hash__",1,function() return P.call(B.hash,{N},{}) end)
  none_slot("__bool__",1,function() return false end)
  none_slot("__repr__",1,function() return "None" end)
  for _,name in ipairs({"__eq__","__ne__","__lt__","__le__","__gt__","__ge__"}) do
    none_slot(name,2,function(other)
      if other==N and (name=="__eq__" or name=="__ne__") then return name=="__eq__" end
      return P.notimpl
    end)
  end

  function P.singleton_attr(obj,name)
    local value = singletons[obj]
    local bound = value == nil
    if bound then
      if obj ~= N and obj ~= B.Ellipsis and obj ~= B.NotImplemented then return end
      value = obj
    end
    local cls = P.typeof(value)
    if value==N then
      local item=P.lookup(none_members,name)
      if item and item.descriptor then
        if bound then return {tag="bound",fn=item,receiver=N} end
        return item
      end
    end
    if name == "__new__" then
      return P.native(function(a,k)
        if #a ~= 1 or a[1] ~= cls or #k ~= 0 then
          if #a ~= 1 or #k ~= 0 then P.bad_call(a,k,1,1) end
          fail("TypeError",P.bad_allocation(cls.name, a[1]))
        end
        return value
      end)
    end
    if name ~= "__repr__" and (name ~= "__reduce__" or value == N) then return end
    return P.native(function(a,k)
      if #k ~= 0 or #a ~= (bound and 0 or 1) or (not bound and a[1] ~= value) then
        if #k ~= 0 or #a ~= (bound and 0 or 1) then P.bad_call(a,k,bound and 0 or 1,bound and 0 or 1) end
        fail("TypeError",P.wrong_receiver(name,P.type_name(value),a[1]))
      end
      return P.repr(value)
    end)
  end

  local function alias(origin, arguments, unpacked)
    if kind(arguments) ~= "tuple" then arguments = P.tuple({arguments}) end
    return {tag="alias", origin=origin, args=arguments, unpacked=unpacked or false}
  end

  P.alias = alias

  function P.parameter_expression(x)
    return x==B.Ellipsis or kind(x)=="instance" and x.cls.param_spec
      or kind(x)=="alias" and kind(x.origin)=="class" and x.origin.concatenate
  end

  function P.callable_alias(cls,key)
    if kind(key)~="tuple" or key.n~=2 then fail("TypeError","Callable requires two arguments") end
    local params,result=table.unpack(key.data)
    if kind(params)=="list" then
      local items={table.unpack(params.data)}
      if cls.typing_form then
        for i,v in ipairs(items) do
          if v==N then items[i]=none_type end
        end
      end
      params=P.tuple(items)
    end
    if kind(params)=="tuple" then
      if params.n==1 and P.parameter_expression(params.data[1]) then params=params.data[1] end
    elseif not P.parameter_expression(params) then
      if not cls.typing_form then fail("TypeError","Expected a parameter list, ellipsis, ParamSpec or Concatenate") end
      params=P.tuple({params})
    end
    return alias(cls,P.tuple({params,result}))
  end

  -- Internally keep the parameter tuple separate for substitution.
  function P.callable_args(value,flatten)
    if kind(value.origin)~="class" or not value.origin.callable_alias then return value.args end
    local params,result=table.unpack(value.args.data)
    if kind(params)~="tuple" then return value.args end
    local items={table.unpack(params.data)}
    if not flatten then return P.tuple({P.list(items),result}) end
    items[#items+1]=result
    return P.tuple(items)
  end

  local function unary(fn)
    return P.native(function(args, kw)
      if #args ~= 1 or #kw ~= 0 then P.bad_call(args, kw, 1, 1) end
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
      if #args ~= 2 or #kw ~= 0 then P.bad_call(args, kw, 2, 2) end
      return alias(args[1], args[2])
    end),
  }

  local function typing_type(name,base)
    local cls = P.class(name,{base},{__module__="typing"})
    cls.constructor = P.native(function() fail("TypeError", "cannot create '" .. name .. "' instances") end)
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
      if kind(v) == "instance" and (v.parameter or v.type_alias or v.forward or v.param and v.param.unpack == v) then return true end
      return v == N or kind(v) == "union" or kind(v) == "alias" or P.is_type(v)
    end
    if not typing and ((left == N and right == N) or not valid(left) or not valid(right)) then return P.notimpl end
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

  function P.literal_contains(items,value)
    for _,item in ipairs(items) do
      if P.typeof(item)==P.typeof(value) and (rawequal(item,value) or P.truth(P.eq(item,value))) then return true end
    end
    return false
  end

  function P.typeexpr_equal(a, b)
    if kind(a) == "alias" then
      if a.origin~=b.origin or a.unpacked~=b.unpacked then return false end
      if not a.origin.literal_form then return P.eq(a.args,b.args) end
      if a.args.n~=b.args.n then return false end
      for _,item in ipairs(a.args.data) do
        if not P.literal_contains(b.args.data,item) then return false end
      end
      return true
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
    if kind(value)=="alias" and value.origin.literal_form then
      for _,item in ipairs(value.args.data) do
        hash=hash ~ member_hash(P.tuple({P.typeof(item),item}))
      end
    elseif kind(value) == "alias" then
      hash = member_hash(value.origin) ~ member_hash(value.args)
    else
      -- Union hashes follow frozenset equality, including order independence.
      hash=member_hash(P.call(B.frozenset,{value.args},{}))
    end
    return hash == -1 and -2 or hash
  end

  -- A subclass inherits the generic constructor unless its MRO provides
  -- an explicit override. Calls through the alias still use the origin.
  function P.generic_method(cls)
    for _, base in ipairs(cls.mro or {cls}) do
      if base.namespace and base.namespace.__class_getitem__ ~= nil then return end
      if base.parameters and not (base.callable_alias and base.parameters.n==0) then
        return unary(function(args) return P.specialize_class(cls, base.parameters, args) end)
      end
      if base.generic or base == B.list or base == B.dict or base == B.tuple or base == B.set
        or base == B.frozenset or base == B.enumerate or base == B.BaseExceptionGroup then
        if cls.callable_alias then return unary(function(args) return P.callable_alias(cls,args) end) end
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
    if not method then fail("TypeError", "type '" .. cls.name .. "' is not subscriptable") end
    return P.call(method, {key}, {})
  end

  function P.alias_call(value, args, kw)
    local origin = value.origin
    if kind(origin) == "class" and origin.annotated then origin = value.args.data[1] end
    local result = P.call(origin, args, kw)
    if kind(result) == "instance" then
      local ok, err = pcall(P.setattr, result, "__orig_class__", value)
      if not ok and not matches(err, B.AttributeError) and not matches(err, B.TypeError) then
        if P.typeexpr_type(value)==P.typeexpr_types.alias or not matches(err, B.Exception) then error(err, 0) end
      end
    end
    return result
  end

  function P.alias_iterator(value)
    local origin=value.origin
    if kind(origin)=="class" and (origin.annotated or origin.callable_form) then
      local name=origin.annotated and "_AnnotatedAlias" or "_CallableGenericAlias"
      fail("TypeError","'"..name.."' object is not iterable")
    end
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
    local generic,after,explicit
    local direct={}
    for _,base in ipairs(bases) do
      if kind(base)=="class" then direct[base]=true end
    end
    for _, base in ipairs(bases) do
      local form = kind(base) == "alias" and base.origin or base
      local typing = kind(form) == "class" and form.typing_origin
      if kind(form)=="class" and form.generic_root then
        if form==base then fail("TypeError","Cannot inherit from plain Generic") end
        if explicit then fail("TypeError","Cannot inherit from Generic[...] multiple times") end
        explicit=form
      end
      local method
      if kind(base) == "class" then
        if base.special_form then fail("TypeError", "Cannot subclass "..P.repr(base)) end
        if base.typing_internal then fail("TypeError", "Cannot subclass special typing classes") end
        if base.typing_origin then
          original = original or P.tuple(bases)
          base = base.typing_origin
        end
      elseif not P.is_type(base) then
        method = optional(base, "__mro_entries__")
      end
      if typing and direct[typing] then
        original=original or P.tuple(bases)
      elseif method == nil then
        resolved[#resolved+1] = base
      else
        original = original or P.tuple(bases)
        local entries = P.call(method, {original}, {})
        if kind(entries) ~= "tuple" then fail("TypeError", "__mro_entries__ must return a tuple") end
        for _, cls in ipairs(entries.data) do resolved[#resolved+1] = cls end
      end
      if typing then generic,after=form.typing_generic,#resolved end
    end
    if explicit then
      local later=false
      for i=#resolved,1,-1 do
        local cls=resolved[i]
        if cls==explicit and later then table.remove(resolved,i)
        elseif kind(cls)=="class" and P.issubclass(cls,explicit) then later=true end
      end
    elseif generic then
      for i=after+1,#resolved do
        local cls=resolved[i]
        if kind(cls)=="class" and P.issubclass(cls,generic) then return resolved,original end
      end
      table.insert(resolved,after+1,generic)
    end
    return resolved, original
  end

  function P.typeexpr_attr(value, name)
    if value.typing then
      if name=="__mro_entries__" then
        return unary(function() fail("TypeError","Cannot subclass "..P.repr(value)) end)
      end
      if name=="__origin__" then return value.union_origin or P.typing_union end
      if name=="__module__" then return "typing" end
      if name=="__name__" or name=="__qualname__" then
        if value.args.n==2 and contains(value.args.data,none_type) then return "Optional" end
        return "Union"
      end
    end
    if kind(value) == "alias" and value.origin.annotated then
      if not name:match("^__.*__$") then return P.attr(value.args.data[1],name) end
      if name == "__origin__" then return value.args.data[1] end
      if name == "__args__" then return P.tuple({value.args.data[1]}) end
      if name == "__mro_entries__" then return unary(function() return P.tuple({value.args.data[1]}) end) end
      if name == "__metadata__" then return P.tuple({table.unpack(value.args.data,2)}) end
    end
    if name == "__args__" then return P.callable_args(value,true) end
    if name == "__parameters__" then return P.alias_parameters(value) end
    if kind(value) == "alias" then
      local origin = value.origin
      if name == "__origin__" then return origin.typing_origin or origin end
      if name == "__unpacked__" then return value.unpacked end
      if name == "__mro_entries__" then
        return unary(function(bases)
          if origin.generic_marker and kind(bases)=="tuple" then
            for _,base in ipairs(bases.data) do
              if kind(base)=="class" and base.generic_marker and base~=origin and P.issubclass(base,origin) then
                return P.tuple({})
              end
            end
          end
          if origin.special_form then fail("TypeError", "Cannot subclass "..P.repr(value)) end
          return P.tuple({origin.typing_origin or origin})
        end)
      end
      if name == "__typing_unpacked_tuple_args__" then return value.unpacked and origin == B.tuple and value.args or N end
      if name == "__bases__" then fail("AttributeError", name) end
      if P.is_type(origin) then
        if name == "__module__" then return origin.module or (origin.namespace and origin.namespace.__module__) or "builtins" end
        if name == "__qualname__" then return origin.qualname or origin.name end
      end
      return P.attr(origin, name)
    end
    if name == "__module__" then return "types" end
    fail("AttributeError", name)
  end

  local function type_name(value)
    local module = value.module or (value.namespace and value.namespace.__module__)
    local prefix = type(module) == "string" and module ~= "builtins" and module .. "." or ""
    return prefix .. (value.qualname or value.name)
  end

  function P.typeexpr_repr(value, render, active)
    local union = kind(value) == "union"
    local function part(item)
      if union and value.typing and kind(item)=="function" then return P.attr(item,"__name__") end
      if union and item == none_type then return value.typing and "NoneType" or "None" end
      if item == B.Ellipsis then return "..." end
      local generic = kind(value.origin) == "class" and (value.origin.parameters or value.origin.callable_alias)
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
