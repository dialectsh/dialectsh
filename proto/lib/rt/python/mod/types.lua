-- SPDX-License-Identifier: MIT
-- Python imports types for runtime type objects and SimpleNamespace.
local defineDictClass = R.need("python/mod/native-helpers").defineDictClass
local M = {}
function M.init(P, G)
  local fn, bindArgs = R.need("python/nativeargs")(P)
  local B,N = P.builtins,P.none
  local function check(ok,message)
    if not ok then P.fail("TypeError",message) end
  end
  local function check_text(value,what)
    check(type(value) == "string",P.must_be(what,"str",value))
  end
  local function check_callable(value,message)
    check(P.call(B.callable,{value},{}),message or "'"..P.type_name(value).."' object is not callable")
  end
  G.FunctionType,G.LambdaType = P.function_type,P.function_type
  G.CoroutineType,G.AsyncGeneratorType = P.coroutine_type,P.async_generator_type
  G.MappingProxyType = P.typeof(P.attr(B.object,"__dict__"))
  G.ModuleType = P.typeof(P.lookup(P.modules,"__main__"))
  G.ModuleType.constructor = fn({"name","doc"},1,function(name,doc)
    check_text(name,"module() argument 'name'")
    local obj = P.instance(G.ModuleType)
    obj.module_name,obj.attributes = name,P.dict()
    P.set(obj.attributes,"__name__",name)
    if doc == nil then doc = N end
    P.set(obj.attributes,"__doc__",doc)
    for _,key in ipairs({"__package__","__loader__","__spec__"}) do P.set(obj.attributes,key,N) end
    return obj
  end)
  G.NoneType,G.NotImplementedType = P.typeof(N),P.typeof(P.notimpl)
  G.UnionType,G.GenericAlias = P.typeexpr_types.union,P.typeexpr_types.alias
  G.BuiltinFunctionType = P.typeof(B.len)
  G.BuiltinMethodType = G.BuiltinFunctionType
  G.GetSetDescriptorType,G.MemberDescriptorType=P.getset_type,P.member_type
  G.MethodDescriptorType=P.typeof({tag="method_descriptor"})
  G.WrapperDescriptorType=P.typeof({tag="wrapper_descriptor"})
  G.MethodWrapperType=P.typeof({tag="method-wrapper"})
  G.ClassMethodDescriptorType=P.typeof({tag="classmethod_descriptor"})
  G.CellType = P.typeof(P.cell({},1))
  for name,tag in pairs({GeneratorType="generator",MethodType="bound",FrameType="frame",CodeType="code",TracebackType="traceback"}) do
    G[name] = P.typeof({tag=tag})
  end
  G.MethodType.constructor = fn({"function","instance"},2,function(f,obj)
    check_callable(f,"first argument must be callable")
    check(obj ~= N,"instance must not be None")
    return {tag="bound",fn=f,receiver=obj}
  end,2,2)

  local ns = {__module__="types",__hash__=N}
  local cls = defineDictClass(P, "SimpleNamespace",{},ns)
  ns.__dict__ = P.call(B.property,{P.native(function(a) return P.attribute_dict(a[1]) end)},{})
  G.SimpleNamespace = cls
  ns.__init__ = P.native_method(function(a,k)
    if #a > 2 then P.bad_call(a,nil,1,2) end
    local d = P.call(B.dict,{a[2]},k)
    for key in P.iter(d) do check(type(key) == "string","keywords must be strings") end
    P.update(P.attr(a[1],"__dict__"),d)
    return N
  end)
  local active = {}
  ns.__repr__ = P.native_method(function(a)
    local obj,parts = a[1],{}
    local name = obj.cls == cls and "namespace" or obj.cls.name
    if active[obj] then return name .. "(...)" end
    active[obj] = true
    local d = P.attr(obj,"__dict__")
    local ok,err = pcall(function()
      for key in P.iter(d) do
        if type(key) == "string" then parts[#parts+1] = key .. "=" .. P.repr(P.get(d,key)) end
      end
    end)
    active[obj] = nil
    if not ok then error(err,0) end
    return name .. "(" .. table.concat(parts,", ") .. ")"
  end)
  ns.__eq__ = P.native_method(function(a)
    if not P.isinstance(a[2],cls) then return P.notimpl end
    return P.eq(P.attr(a[1],"__dict__"),P.attr(a[2],"__dict__"))
  end)
  local function bases(t)
    check(P.kind(t) == "tuple",P.must_be("bases","a tuple",t))
    return t.data
  end
  G.resolve_bases = fn({"bases"},1,function(t)
    local values,original = P.resolve_bases(bases(t))
    return original and P.tuple(values) or t
  end)
  local function prepare(name,t,d)
    check_text(name,"type.__new__() argument 1")
    if t == nil then t = P.tuple({}) end
    local raw,kw = bases(t),{}
    if d ~= nil and d ~= N then
      P.merge_mapping(d,function(key,v) kw[#kw+1] = {key,v} end)
    end
    return P.prepare_class(name,raw,kw)
  end
  G.prepare_class = fn({"name","bases","kwds"},1,function(...)
    local plan = prepare(...)
    local d = P.dict()
    for _,pair in ipairs(plan.kw) do P.set(d,pair[1],pair[2]) end
    return P.tuple({plan.meta,plan.mapping,d})
  end)
  G.new_class = fn({"name","bases","kwds","exec_body"},1,function(name,t,d,body)
    if body ~= nil and body ~= N then check_callable(body) end
    local plan = prepare(name,t,d)
    if body ~= nil and body ~= N then P.call(body,{plan.mapping},{}) end
    return P.finish_class(plan)
  end)
  G.coroutine = fn({"func"},1,function(f)
    check_callable(f,"types.coroutine() expects a callable")
    if P.kind(f) == "function" and f.generator and not f.is_async then
      local code = {}
      for key,v in pairs(f.code) do code[key] = v end
      code.flags = code.flags | 256
      f.code = code
    end
    return f
  end)
  G.DynamicClassAttribute = P.class("DynamicClassAttribute",{B.property},{
    __get__=P.native_method(function(a,k)
      local _,obj = bindArgs(a,k,{"self","instance","owner"},2)
      if obj == N then P.fail("AttributeError") end
      return P.call(B.property.namespace.__get__,a,{})
    end)
  })
end
return M
