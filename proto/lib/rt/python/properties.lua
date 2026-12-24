-- SPDX-License-Identifier: MIT
-- Bootstrap property and method accessors for the object installer.
local M = {}

function M.install(P, checked_method, Object, StaticMethod, ClassMethod)
  local kind, fail, N = P.kind, P.fail, P.none
  local Property
  local function check_prop(obj)
    if not P.isinstance(obj, Property) then
      fail("TypeError", P.wrong_receiver("__get__", "property", obj))
    end
    return obj
  end
  local function copy_doc(getter)
    if getter == N then return N end
    local ok, d = pcall(P.attr, getter, "__doc__")
    if ok then return d end
    return N
  end
  local function init_property(obj, args, kw)
    local options = P.bind_slots(args, kw, 5, {fget = 2, fset = 3, fdel = 4, doc = 5})
    local getter, setter, deleter, doc = table.unpack(options, 2, 5)
    if getter == nil then getter = N end
    if setter == nil then setter = N end
    if deleter == nil then deleter = N end
    obj.getter, obj.setter, obj.deleter = getter, setter, deleter
    if doc == nil or doc == N then
      obj.prop_doc = copy_doc(getter)
      obj.doc_from_getter = true
    else
      obj.prop_doc = doc
      obj.doc_from_getter = false
    end
    return N
  end

  local function prop_ro(field)
    return P.native(function(args, kw)
      if #args ~= 1 or #kw ~= 0 then P.bad_call(args, kw, 1, 1) end
      return check_prop(args[1])[field]
    end)
  end

  local function copy_property(prop, getter, setter, deleter)
    if getter == N then getter = prop.getter end
    if setter == N then setter = prop.setter end
    if deleter == N then deleter = prop.deleter end
    local doc = prop.doc_from_getter and N or prop.prop_doc
    return P.call(prop.cls, {getter, setter, deleter, doc}, {})
  end

  local function method(total_arity, body)
    return checked_method(total_arity, body, check_prop)
  end

  local function prop_name(prop)
    if prop.prop_name~=nil then return prop.prop_name end
    if prop.getter~=N then
      local ok,name=pcall(P.attr,prop.getter,"__name__")
      if ok then return name end
      if not P.matches(name,P.builtins.AttributeError) then error(name,0) end
    end
  end
  local function missing(prop,obj,operation)
    local name=prop_name(prop)
    local label=name~=nil and " "..P.repr(name) or ""
    fail("AttributeError","property"..label.." of '"..P.typeof(obj).name.."' object has no "..operation)
  end

  Property = P.class("property", {Object}, {
    __new__ = P.native(function(args, kw)
      local cls = args[1]
      if kind(cls) ~= "class" or not P.issubclass(cls, Property) then
        fail("TypeError", P.bad_allocation("property", cls))
      end
      local obj = P.instance(cls)
      obj.getter, obj.setter, obj.deleter, obj.prop_doc = N, N, N, N
      return obj
    end),
    __init__ = P.native_method(function(args, kw)
      check_prop(args[1])
      return init_property(args[1], args, kw)
    end),
    __set_name__ = method(3,function(prop,owner,name)
      prop.prop_name=name
      return N
    end),
    __get__ = P.native_method(function(args, kw)
      if #kw ~= 0 or #args < 2 or #args > 3 then P.bad_call(args, kw, 2, 3) end
      local prop = check_prop(args[1])
      local obj = args[2]
      if obj == N then return prop end
      if prop.getter == N then missing(prop,obj,"getter") end
      return P.call(prop.getter, {obj}, {})
    end),
    __set__ = method(3, function(prop, obj, value)
      if prop.setter == N then missing(prop,obj,"setter") end
      P.call(prop.setter, {obj, value}, {})
      return N
    end),
    __delete__ = method(2, function(prop, obj)
      if prop.deleter == N then missing(prop,obj,"deleter") end
      P.call(prop.deleter, {obj}, {})
      return N
    end),
    getter = method(2, function(prop, getter)
      return copy_property(prop, getter, prop.setter, prop.deleter)
    end),
    setter = method(2, function(prop, setter)
      return copy_property(prop, prop.getter, setter, prop.deleter)
    end),
    deleter = method(2, function(prop, deleter)
      return copy_property(prop, prop.getter, prop.setter, deleter)
    end),
  })
  local function make_prop(getter, setter)
    local p = P.instance(Property)
    p.getter, p.setter, p.deleter, p.prop_doc = getter, setter or N, N, N
    return p
  end
  Property.namespace.__name__=make_prop(P.checked_method(1,function(prop)
    local name=prop_name(prop)
    if name==nil then fail("AttributeError","'property' object has no attribute '__name__'") end
    return name
  end),P.checked_method(2,function(prop,name)
    prop.prop_name=name
    return N
  end))
  Property.namespace.fget = make_prop(prop_ro("getter"))
  Property.namespace.fset = make_prop(prop_ro("setter"))
  Property.namespace.fdel = make_prop(prop_ro("deleter"))
  Property.namespace.__doc__ = make_prop(
    prop_ro("prop_doc"),
    P.native(function(args, kw)
      if #args ~= 2 or #kw ~= 0 then P.bad_call(args, kw, 2, 2) end
      local p = check_prop(args[1])
      p.prop_doc, p.doc_from_getter = args[2], false
      return N
    end)
  )
  local function callable_property(cls)
    return make_prop(P.native(function(args, kw)
      if #args ~= 1 or #kw ~= 0 or not P.isinstance(args[1], cls) then
        P.bad_method_call("__name__", cls.name, args, kw, 1, 1)
      end
      return args[1].callable
    end))
  end
  StaticMethod.namespace.__func__ = callable_property(StaticMethod)
  ClassMethod.namespace.__func__ = callable_property(ClassMethod)
  StaticMethod.namespace.__wrapped__ = callable_property(StaticMethod)
  ClassMethod.namespace.__wrapped__ = callable_property(ClassMethod)
  P.builtins.property = Property
end

return M
