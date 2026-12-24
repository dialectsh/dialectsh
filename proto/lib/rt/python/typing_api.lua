-- SPDX-License-Identifier: MIT
-- Install public typing helpers and type constructors for typing.
return function(P,G,H,param,dummy)
  local B,N,f=P.builtins,P.none,P.native
  local bind_named=R.need("python/testargs")(P)
  local function unary(fn)
    return f(function(a,k)
      if #a~=1 or #k>0 then P.bad_call(a, k, 1, 1) end
      return fn(a[1])
    end)
  end
  G.Text=B.str
  G.ParamSpecArgs=P.attr(param,"args").cls
  G.ParamSpecKwargs=P.attr(param,"kwargs").cls
  G.NoDefault=P.attr(param,"__default__")
  G.TypeAliasType=P.type_alias("",P.tuple({}),nil,P.current_context().globals).cls
  G.TypeAliasType.constructor=f(function(a,k)
    local o=bind_named(a,k,"name value type_params",2,2)
    if type(o.name)~="string" or o.type_params~=nil and P.kind(o.type_params)~="tuple" then
      P.fail("TypeError",
        type(o.name)~="string" and P.must_be("typealias() argument 'name'","str",o.name) or "type_params must be a tuple")
    end
    return P.type_alias(o.name,o.type_params or P.tuple({}),function() return o.value end,P.current_context().globals)
  end)
  G.AnyStr=H.call(G.TypeVar,"AnyStr",B.bytes,B.str)
  local function stream_type(name,base,param)
    local cls=P.class(name,{base},{__module__="typing",__slots__=P.tuple({})})
    cls.namespace.__orig_bases__=P.tuple({P.alias(base,param)})
    P.generic_class(cls)
    return cls
  end
  G.IO=stream_type("IO",G.Generic,G.AnyStr)
  G.BinaryIO=stream_type("BinaryIO",G.IO,B.bytes)
  G.TextIO=stream_type("TextIO",G.IO,B.str)
  G.assert_type=f(function(a,k)
    if #a~=2 or #k>0 then P.bad_call(a, k, 2, 2) end
    return a[1]
  end)
  G._ASSERT_NEVER_REPR_MAX_LENGTH=100
  G.assert_never=unary(function(x)
    local s=P.repr(x)
    local limit=G._ASSERT_NEVER_REPR_MAX_LENGTH
    if P.length(s)>limit then s=s:sub(1,utf8.offset(s,limit+1)-1).."..." end
    P.fail("AssertionError","Expected code to be unreachable, but got: "..s)
  end)
  G.reveal_type=unary(function(x)
    local err=P.attr(P.import_module("sys",0),"stderr")
    H.method(err,"write","Runtime type is '"..P.attr(P.typeof(x),"__name__").."'\n")
    return x
  end)
  local nt={}
  nt.__module__="typing"
  nt.__or__=G.ForwardRef.namespace.__or__
  nt.__ror__=G.ForwardRef.namespace.__ror__
  G.NewType=H.class("NewType",nt)
  nt.__init__=P.native_method(function(a,k)
    local o=bind_named(a,k,"self name tp",3)
    if type(o.name)~="string" then
      P.fail("TypeError", "'"..P.type_name(o.name).."' object has no attribute 'rpartition'")
    end
    local t=a[1].attrs
    t.__name__,t.__qualname__,t.__supertype__=o.name:match("[^.]*$"),o.name,o.tp
    t.__module__=P.lookup(P.current_context().globals,"__name__") or N
    return N
  end)
  nt.__reduce__=P.native_method(function(a) return a[1].attrs.__qualname__ end)
  nt.__repr__=P.native_method(function(a)
    local t=a[1].attrs
    return P.show(t.__module__).."."..t.__qualname__
  end)
  G._idfunc=unary(function(x) return x end)
  G._idfunc.function_name,G._idfunc.function_module="_idfunc","_typing"
  nt.__call__=P.native_method(function(a,k)
    if #a~=2 or #k>0 then P.bad_call(a, k, 2, 2) end
    return a[2]
  end)
  for name,key in pairs({override="__override__",final="__final__"}) do
    G[name]=unary(function(x)
      pcall(P.setattr,x,key,true)
      return x
    end)
  end
  local function unchecked(obj)
    if P.kind(obj)=="class" then
      local prefix=obj.qualname.."."
      local module=H.get(obj,"__module__")
      for _,member in pairs(obj.namespace) do
        if P.kind(member)=="instance" and (member.cls==B.staticmethod or member.cls==B.classmethod) then
          member=member.callable
        end
        if P.kind(member)=="class" or P.kind(member)=="function" then
          local name=H.get(member,"__qualname__")
          if type(name)=="string" and name:sub(1,#prefix)==prefix and H.get(member,"__module__")==module then
            unchecked(member)
          end
        end
      end
    end
    pcall(P.setattr,obj,"__no_type_check__",true)
    return obj
  end
  G.no_type_check=unary(unchecked)
  G.no_type_check_decorator=unary(function(deco)
    local message="'typing.no_type_check_decorator' is deprecated and slated for removal in Python 3.15"
    H.method(P.import_module("warnings",0),"warn",message,B.DeprecationWarning)
    local wrapper=f(function(a,k) return unchecked(P.call(deco,a,k)) end)
    return P.wrap_native(wrapper,deco)
  end)
  G.dataclass_transform=f(function(a,k)
    if #a>0 then P.bad_call(a, nil, 0, 0) end
    local opts=H.options(k)
    local defaults={eq_default=true,order_default=false,kw_only_default=false,frozen_default=false,field_specifiers=P.tuple({})}
    local data,extra=P.dict(),P.dict()
    for key,v in pairs(defaults) do P.set(data,key,H.optional(opts[key],v)) end
    for key,v in pairs(opts) do
      if defaults[key]==nil then P.set(extra,key,v) end
    end
    P.set(data,"kwargs",extra)
    return unary(function(x)
      P.setattr(x,"__dataclass_transform__",data)
      return x
    end)
  end)
  G._overload_registry=P.dict()
  local function overloads(fn,create)
    local inner=H.get(fn,"__func__")
    if inner~=N then fn=inner end
    local code=H.get(fn,"__code__")
    if P.kind(code)~="code" then return end
    local group=G._overload_registry
    for _,key in ipairs({P.attr(fn,"__module__"),P.attr(fn,"__qualname__")}) do
      local item=H.method(group,"get",key)
      if item==N then
        if not create then return end
        item=P.dict()
        P.set(group,key,item)
      end
      group=item
    end
    return group,code.firstline
  end
  G.overload=unary(function(fn)
    local group,line=overloads(fn,true)
    if group then P.set(group,line,fn) end
    return dummy
  end)
  G.get_overloads=unary(function(fn)
    local group=overloads(fn,false)
    if not group then return P.list({}) end
    return H.call(B.list,H.method(group,"values"))
  end)
  G.clear_overloads=f(function(a,k)
    if #a+#k>0 then P.bad_call(a,k,0,0) end
    H.method(G._overload_registry,"clear")
    return N
  end)
  G.is_typeddict=unary(function(x) return P.kind(x)=="class" and x.typed_dict==true end)
  R.need("python/typing_protocol")(P,G,H)
  G.__getattr__=unary(function(key)
    if key=="_collect_parameters" then
      local msg="The private _collect_parameters function is deprecated and will be removed in Python 3.15."
      H.method(P.import_module("warnings",0),"warn",msg,B.DeprecationWarning)
      return unary(function(items) return P.type_parameters(H.call(B.tuple,items)) end)
    end
    P.fail("AttributeError","module 'typing' has no attribute "..P.repr(key))
  end)
  local public={}
  for key in P.iter(P.import_module("typing",0).attributes) do
    if not key:match("^_") then table.insert(public,key) end
  end
  table.sort(public)
  G.__all__=P.list(public)
  for _,key in ipairs({"T","KT","VT"}) do G[key]=H.call(G.TypeVar,key) end
end
