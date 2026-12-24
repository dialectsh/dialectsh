-- SPDX-License-Identifier: MIT
-- Python 3.13 type statements create runtime objects. Bounds, defaults and
-- alias bodies are independent lazy expressions. Only successful evaluations
-- are cached, so a forward reference can be retried after its name is bound.
local M = {}

function M.install(P)
  local B, kind, fail, N = P.builtins, P.kind, P.fail, P.none
  local empty = P.tuple({})
  local function typ(name, module)
    local cls = P.class(name, {B.object}, {__module__=module or "typing"})
    cls.final = true
    cls.constructor = P.native(function() fail("TypeError", "direct construction is unsupported") end)
    return cls
  end
  local function unary(cls, fn, name)
    return P.native_method(function(args, kw)
      if #kw ~= 0 or #args ~= 1 or not P.isinstance(args[1], cls) then
        P.bad_method_call(name or "__repr__", cls.name, args, kw, 1, 1)
      end
      return fn(args[1])
    end)
  end
  local function prop(cls, name, fn)
    cls.namespace[name] = P.call(B.property, {unary(cls, fn, name)}, {})
  end

  function P.annotation_name(ns, cells, globals, outer, name)
    local value
    if cells.__classdict__ then value = P.lookup(cells.__classdict__, name)
    else value = ns[name] end
    if value ~= nil then return value end
    if outer then return P.local_read(outer[name], true, name) end
    return P.global(globals, name)
  end

  local function compute(obj, key, fallback)
    local expr = obj[key]
    if not expr then return fallback end
    if expr.value == nil then
      if expr.active then fail("RecursionError", "recursive type expression") end
      expr.active = true
      local ok, value = pcall(expr.evaluate)
      expr.active = nil
      if not ok then error(value, 0) end
      expr.value, expr.evaluate = value, nil
    end
    return expr.value
  end
  local function deferred(body)
    if body then return {evaluate=body} end
  end
  local no_default = typ("NoDefaultType")
  no_default.namespace.__repr__ = unary(no_default, function() return "typing.NoDefault" end)
  local missing = P.instance(no_default)
  no_default.namespace.__reduce__ = unary(no_default, function() return "NoDefault" end)
  no_default.constructor = P.native(function(a,k)
    if #a+#k>0 then fail("TypeError","NoDefaultType takes no arguments") end
    return missing
  end)
  local types = {TypeVar=typ("TypeVar"), ParamSpec=typ("ParamSpec"), TypeVarTuple=typ("TypeVarTuple")}
  local function named(obj) return obj.attrs.__name__ end
  local function forbid_base(cls)
    cls.namespace.__mro_entries__ = P.native_method(function(args,kw)
      if #args ~= 2 or #kw ~= 0 then P.bad_call(args, kw, 2, 2) end
      fail("TypeError", "Cannot subclass an instance of "..cls.name)
    end)
  end
  for _, cls in pairs(types) do
    forbid_base(cls)
    cls.namespace.__repr__ = unary(cls, named)
    cls.namespace.has_default = unary(cls, function(obj) return obj.default ~= nil end)
    prop(cls, "__default__", function(obj) return compute(obj, "default", missing) end)
    if cls ~= types.TypeVarTuple then
      prop(cls, "__bound__", function(obj) return compute(obj, "bound", N) end)
    end
  end
  prop(types.TypeVar, "__constraints__", function(obj) return compute(obj, "constraints", empty) end)
  local unpack = typ("_UnpackGenericAlias")
  unpack.typing_internal = true
  unpack.namespace.__mro_entries__ = P.native_method(function(args,kw)
    if #args ~= 2 or #kw ~= 0 then P.bad_call(args, kw, 2, 2) end
    fail("TypeError","Cannot subclass "..P.repr(args[1]))
  end)
  unpack.namespace.__repr__ = unary(unpack, function(obj) return "typing.Unpack[" .. named(obj.param) .. "]" end)
  unpack.namespace.__reduce__ = unary(unpack, function(obj)
    local getitem = P.attr(P.import_module("operator", 0), "getitem")
    local form = P.attr(P.import_module("typing", 0), "Unpack")
    return P.tuple({getitem, P.tuple({form, obj.param})})
  end)
  types.TypeVarTuple.namespace.__iter__ = unary(types.TypeVarTuple, function(obj)
    return P.iter_object(P.tuple({obj.unpack}))
  end)
  local ps_args = typ("ParamSpecArgs")
  local ps_kwargs = typ("ParamSpecKwargs")
  ps_args.namespace.__repr__ = unary(ps_args, function(obj) return named(obj.origin) .. ".args" end)
  ps_kwargs.namespace.__repr__ = unary(ps_kwargs, function(obj) return named(obj.origin) .. ".kwargs" end)
  for _, pair in ipairs({{ps_args, "args"}, {ps_kwargs, "kwargs"}}) do
    local pcls, suffix = pair[1], pair[2]
    forbid_base(pcls)
    prop(pcls, "__origin__", function(obj) return obj.origin end)
    pcls.namespace.__reduce__ = unary(pcls, function(obj)
      return P.tuple({B.getattr, P.tuple({obj.origin, suffix})})
    end)
    pcls.namespace.__eq__ = P.native_method(function(args, kw)
      if #kw ~= 0 or #args ~= 2 or not P.isinstance(args[1], pcls) then
        P.bad_method_call("__eq__", pcls.name, args, kw, 2, 2)
      end
      if not P.isinstance(args[2], pcls) then return P.notimpl end
      return P.eq(args[1].origin, args[2].origin)
    end)
    prop(types.ParamSpec, suffix, function(obj)
      local attr = P.instance(pcls)
      attr.origin = obj
      return attr
    end)
  end

  function P.type_parameter(name, form, bound, constraints, default)
    local obj = P.instance(types[form])
    obj.parameter = true
    obj.attrs.__name__ = name
    obj.bound, obj.constraints, obj.default = deferred(bound), deferred(constraints), deferred(default)
    if form == "TypeVarTuple" then
      obj.unpack = P.instance(unpack)
      obj.unpack.param = obj
      obj.unpack.attrs.__args__ = P.tuple({obj})
    else
      obj.attrs.__infer_variance__ = true
      obj.attrs.__covariant__, obj.attrs.__contravariant__ = false, false
    end
    return obj
  end

  local Alias = typ("TypeAliasType")
  Alias.namespace.__repr__ = unary(Alias, named)
  prop(Alias, "__value__", function(obj) return compute(obj, "expression", N) end)
  Alias.namespace.__getitem__ = P.native_method(function(args, kw)
    if #kw ~= 0 or #args ~= 2 or not P.isinstance(args[1], Alias) then
      P.bad_method_call("__getitem__", "TypeAliasType", args, kw, 2, 2)
    end
    if args[1].params.n == 0 then fail("TypeError", "Only generic type aliases are subscriptable") end
    return P.alias(args[1], args[2])
  end)
  function P.type_alias(name, params, body, globals)
    local obj = P.instance(Alias)
    obj.type_alias, obj.expression, obj.params = true, deferred(body), params
    obj.attrs.__name__, obj.attrs.__type_params__ = name, params
    obj.attrs.__module__ = P.lookup(P.payload(globals), "__name__") or N
    local expanded = {}
    for i, param in ipairs(params.data) do expanded[i] = param.unpack or param end
    obj.attrs.__parameters__ = P.tuple(expanded)
    return obj
  end

  function P.type_parameters(args, protocol)
    local seen, found = {}, {}
    local function add(item)
      if item ~= item then
        -- A NaN returned by a user descriptor is not a valid Lua table key.
        found[#found+1] = item
      elseif not seen[item] then
        seen[item] = true
        found[#found+1] = item
      end
    end
    local function collect(item)
      local t = kind(item)
      if t == "instance" and item.cls == unpack then item = item.param end
      if t == "instance" and item.parameter then
        add(item)
      elseif t == "instance" and item.type_alias then
        for _, v in ipairs(item.params.data) do collect(v) end
      elseif t == "instance" then
        if P.optional_attr(item,"__typing_subst__") ~= nil then
          add(item)
        else
          local params = P.optional_attr(item,"__parameters__")
          if kind(params) == "tuple" then
            for _, v in ipairs(params.data) do add(v) end
          end
        end
      elseif t == "alias" or t == "union" then
        for _, v in ipairs(P.alias_parameters(item).data) do add(v) end
      elseif not protocol and (t == "tuple" or t == "list") then
        for _, v in ipairs(item.data) do collect(v) end
      end
    end
    for _, item in ipairs(args.data) do collect(item) end
    return P.tuple(found)
  end

  -- Parameter descriptors can re-enter lookup. Publish the outer result
  -- even after an inner success, and discard that success if lookup fails.
  local function generic_alias(expr)
    return kind(expr)=="alias" and P.typeexpr_type(expr)==P.typeexpr_types.alias
      and not (kind(expr.origin)=="class" and expr.origin.callable_alias)
  end
  function P.alias_parameters(expr)
    if expr.parameter_cache then return expr.parameter_cache end
    local depth = expr.parameter_depth or 0
    if depth >= 64 then fail("RecursionError","maximum recursion depth exceeded") end
    expr.parameter_depth = depth+1
    local ok, params = pcall(P.type_parameters,expr.args,generic_alias(expr))
    expr.parameter_depth = depth
    if not ok then
      expr.parameter_cache = nil
      error(params,0)
    end
    expr.parameter_cache = params
    return params
  end

  local generic = P.class("Generic", {B.object}, {__module__="typing", __slots__=empty})
  generic.generic_root=true
  function P.generic_base(bases, params)
    bases[#bases+1] = P.alias(generic, params)
    return bases
  end

  -- Decide from the resolved bases, never just from an attribute a user
  -- can add to an unrelated class.
  function P.generic_class(cls)
    if not P.issubclass(cls, generic) then return end
    local ns = cls.namespace
    local params = ns.__type_params__
    if kind(params) == "tuple" then
      local seen_variadic = false
      for _, item in ipairs(params.data) do
        if kind(item) ~= "instance" or not item.parameter then fail("TypeError", "invalid type parameter") end
        if seen_variadic and item.default ~= nil then
          fail("TypeError", "Type parameter with a default follows TypeVarTuple")
        end
        if item.unpack then seen_variadic = true end
      end
    elseif kind(ns.__orig_bases__) == "tuple" then
      params = P.type_parameters(ns.__orig_bases__)
      for _,base in ipairs(ns.__orig_bases__.data) do
        if kind(base)=="alias" and base.origin==generic then
          local declared=P.alias_parameters(base)
          local seen={}
          for _,item in ipairs(declared.data) do seen[item]=true end
          for _,item in ipairs(params.data) do
            if not seen[item] then fail("TypeError","Some type variables are not listed in Generic") end
          end
          params=declared
          break
        end
      end
    else
      params = empty
    end
    cls.parameters, ns.__parameters__ = params, params
    if params.n==0 then
      for _,base in ipairs(cls.mro) do
        if base.callable_alias then cls.callable_alias=true break end
      end
    end
  end

  -- Bound the cache per origin. Generic class aliases are normally shared,
  -- unlike the fresh objects returned by built-in list[int] and dict[K, V].
  local specializations=setmetatable({}, {__mode="k"})
  function P.clear_specializations()
    specializations=setmetatable({}, {__mode="k"})
  end
  local function cached(cls, items)
    local args = P.tuple(items)
    local cache = specializations[cls] or {}
    for _, alias in ipairs(cache) do
      if P.eq(args, alias.args) then return alias end
    end
    local result = P.alias(cls, args)
    if #cache == 128 then table.remove(cache, 1) end
    cache[#cache+1], specializations[cls] = result, cache
    return result
  end

  -- Reserve the fixed suffix before consuming a variadic parameter.
  -- Class subscription and substitution inside an alias use the same
  -- arity check so they cannot bind one argument to two parameters.
  local function concatenated(x)
    return kind(x)=="alias" and kind(x.origin)=="class" and x.origin.concatenate
  end
  local function unpacked_tuple(item)
    if kind(item) ~= "alias" then return end
    if kind(item.origin) == "class" and item.origin.unpack_form then
      item = item.args.data[1]
      if kind(item) ~= "alias" then return end
    elseif not item.unpacked then
      return
    end
    if item.origin == B.tuple or kind(item.origin) == "class" and item.origin.typing_origin == B.tuple then
      return item.args
    end
    fail("TypeError", "Unpack[...] must be used with a tuple type")
  end
  local function bind(params, key, expr, cls)
    if params.n == 0 then fail("TypeError", "not a generic class") end
    local supplied, spread, repeat_type, pack = {}
    for i, param in ipairs(params.data) do
      if kind(param)=="instance" and param.unpack then pack = i end
    end
    for _, item in ipairs(kind(key) == "tuple" and key.data or {key}) do
      local args = unpacked_tuple(item)
      if args then
        if args.n == 2 and args.data[2] == B.Ellipsis then
          if spread and pack then fail("TypeError", "multiple unbounded tuples") end
          spread, repeat_type = #supplied+1, args.data[1]
          supplied[spread] = item
        else
          table.move(args.data, 1, args.n, #supplied+1, supplied)
        end
      else
        supplied[#supplied+1] = item
      end
    end
    if not pack and params.n>1 then
      local min=params.n
      while min>0 and kind(params.data[min])=="instance" and params.data[min].default do min=min-1 end
      if #supplied>params.n or #supplied<min then
        local many=#supplied>params.n
        local count=many and "many" or "few"
        local expected=(many or min==params.n) and params.n or "at least "..min
        local message="Too "..count.." arguments for "..P.repr(expr or cls)
        fail("TypeError",message.."; actual "..#supplied..", expected "..expected)
      end
    end
    if pack and spread then
      local right = params.n-pack - (#supplied-spread)
      for _ = spread, pack-1 do table.insert(supplied, spread, repeat_type) end
      for _ = 1, right do supplied[#supplied+1] = repeat_type end
    end
    local items, replacements, next_item, variadic = {}, {}, 1, false
    for i, param in ipairs(params.data) do
      if kind(param)=="instance" and param.unpack then
        if variadic then fail("TypeError", "multiple variadic type parameters") end
        variadic = true
        local stop = #supplied - (params.n - i)
        if stop < next_item-1 then fail("TypeError", "too few type arguments") end
        local values = table.move(supplied, next_item, stop, 1, {})
        if #values == 0 and param.default then
          local default = compute(param, "default", missing)
          local args = unpacked_tuple(default)
          if args and args.data[args.n] ~= B.Ellipsis then
            values = args.data
          elseif kind(default) == "tuple" or kind(default) == "list" then
            values = default.data
          else
            values = {default}
          end
        end
        replacements[param.unpack] = values
        table.move(values, 1, #values, #items+1, items)
        next_item = stop+1
      else
        local value = supplied[next_item]
        if value == nil then
          if kind(param)~="instance" then fail("TypeError","too few type arguments") end
          value = compute(param, "default", missing)
        else next_item = next_item+1 end
        if value == missing then fail("TypeError", "too few type arguments") end
        if (kind(value) == "instance" and value.cls == unpack) or (expr and kind(value) == "alias" and value.unpacked) then
          fail("TypeError", "unpacked argument for a fixed parameter")
        end
        if kind(param)=="instance" and param.cls == types.ParamSpec then
          if kind(value) == "list" then
            value = P.tuple(table.move(value.data, 1, value.n, 1, {}))
          elseif params.n == 1 and #supplied > 0 and value ~= B.Ellipsis and kind(value) ~= "tuple"
            and not concatenated(value) and not P.isinstance(value, types.ParamSpec) then
            value = P.tuple(supplied)
            next_item = #supplied+1
          end
        end
        local subst=kind(param)=="instance" and param.parameter and param.cls.namespace.__typing_subst__
        if subst and (param.cls==types.ParamSpec or kind(value)~="tuple") then
          value=P.call(subst,{param,value},{})
        end
        if param ~= param then fail("TypeError","invalid type parameter") end
        replacements[param] = value
        items[#items+1] = value
      end
    end
    if next_item ~= #supplied+1 then
      local message="Too many arguments for "..P.repr(expr or cls)
      fail("TypeError",message.."; actual "..#supplied..", expected "..params.n)
    end
    return items, replacements
  end

  function P.specialize_class(cls, params, args)
    local items = bind(params, args, nil, cls)
    return cached(cls, items)
  end

  function P.substitute(expr, key)
    if expr.origin==generic then fail("TypeError","Cannot subscript already-subscripted typing.Generic") end
    local params=P.alias_parameters(expr)
    if params.n==0 then fail("TypeError",P.repr(expr).." is not a generic class") end
    local _, replacements = bind(params, key, expr)
    local protocol = generic_alias(expr)
    local function apply(item)
      if kind(item)=="instance" and item.unpack then fail("TypeError","Substitution of bare TypeVarTuple is not supported") end
      if kind(item)=="instance" and item.cls==unpack and replacements[item] then
        return P.tuple(replacements[item])
      end
      if kind(item)=="instance" and not item.parameter and not item.type_alias and protocol then
        local subst = P.optional_attr(item,"__typing_subst__")
        if subst ~= nil then
          if replacements[item] == nil then
            fail("TypeError","argument "..P.repr(item).." with __typing_subst__ was not found in __parameters__")
          end
          return P.call(subst,{replacements[item]},{})
        end
        local nested = P.optional_attr(item,"__parameters__")
        if kind(nested)=="tuple" and nested.n>0 then
          local args = {}
          for i,param in ipairs(nested.data) do
            args[i] = replacements[param]
            if args[i] == nil then args[i] = param end
          end
          return P.get(item,P.tuple(args))
        end
        return item
      end
      if replacements[item] ~= nil then return replacements[item] end
      if kind(item) == "instance" and item.type_alias and item.params.n > 0 then
        local args = {}
        for _, param in ipairs(item.params.data) do
          if param.unpack then
            for _, value in ipairs(replacements[param.unpack]) do args[#args+1] = value end
          else
            args[#args+1] = replacements[param]
          end
        end
        return P.alias(item, P.tuple(args))
      end
      if kind(item) == "tuple" or kind(item) == "list" then
        local elems = {}
        for _,v in ipairs(item.data) do
          if kind(v)=="instance" and v.cls==unpack and replacements[v] then
            for _,t in ipairs(replacements[v]) do elems[#elems+1]=t end
          else
            elems[#elems+1]=apply(v)
          end
        end
        return kind(item) == "tuple" and P.tuple(elems) or P.list(elems)
      end
      if kind(item) ~= "alias" and kind(item) ~= "union" then return item end
      local args = {}
      for _, value in ipairs(item.args.data) do
        if kind(value) == "instance" and value.cls == unpack then
          for _, v in ipairs(replacements[value]) do args[#args+1] = v end
        else
          args[#args+1] = apply(value)
        end
      end
      if concatenated(item) then
        local tail=args[#args]
        if kind(tail)=="tuple" or concatenated(tail) then
          local suffix=kind(tail)=="tuple" and tail or tail.args
          args[#args]=nil
          for _,t in ipairs(suffix.data) do args[#args+1]=t end
          if kind(tail)=="tuple" then return P.tuple(args) end
        end
      end
      if kind(item) == "union" then
        local result = args[1]
        for i = 2, #args do result = P.make_union(result, args[i], item.typing) end
        return result
      end
      if kind(item.origin)=="class" and item.origin.annotated then return P.class_subscription(item.origin,P.tuple(args)) end
      if kind(item.origin) == "class" and item.origin.parameters then return cached(item.origin, args) end
      return P.alias(item.origin, P.tuple(args), item.unpacked)
    end
    return apply(expr)
  end
end

return M
