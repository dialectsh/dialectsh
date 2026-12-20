-- SPDX-License-Identifier: MIT
-- Install public typing helpers and type constructors for typing.
return function(P,G,H,param,dummy)
  local B,N,f=P.builtins,P.none,P.native
  local bind_named=R.need("python/testargs")(P)
  local function unary(fn)
    return f(function(a,k)
      if #a~=1 or #k>0 then P.fail("TypeError") end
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
    if type(o.name)~="string" or o.type_params~=nil and P.kind(o.type_params)~="tuple" then P.fail("TypeError") end
    return P.type_alias(o.name,o.type_params or P.tuple({}),function() return o.value end,P.current_context().globals)
  end)
  G.AnyStr=H.call(G.TypeVar,"AnyStr",B.bytes,B.str)
  G.assert_type=f(function(a,k)
    if #a~=2 or #k>0 then P.fail("TypeError") end
    return a[1]
  end)
  G.assert_never=unary(function(x)
    local s=P.repr(x)
    if #s>100 then s=s:sub(1,100).."..." end
    P.fail("AssertionError","Expected code to be unreachable, but got: "..s)
  end)
  G.reveal_type=unary(function(x)
    local err=P.attr(P.import_module("sys",0),"stderr")
    H.method(err,"write","Runtime type is '"..P.attr(P.typeof(x),"__name__").."'\n")
    return x
  end)
  local nt={}
  nt.__module__="typing"
  G.NewType=H.class("NewType",nt)
  nt.__init__=P.native_method(function(a,k)
    local o=bind_named(a,k,"self name tp",3)
    if type(o.name)~="string" then P.fail("TypeError") end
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
  nt.__call__=P.native_method(function(a,k)
    if #a~=2 or #k>0 then P.fail("TypeError") end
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
    return unary(function(fn) return H.call(G.no_type_check,H.call(deco,fn)) end)
  end)
  G.dataclass_transform=f(function(a,k)
    if #a>0 then P.fail("TypeError") end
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
  local overloads={}
  local function signature(fn)
    return P.show(H.get(fn,"__module__")).."."..P.show(H.get(fn,"__qualname__"))
  end
  G.overload=unary(function(fn)
    local key=signature(fn)
    overloads[key]=overloads[key] or {}
    table.insert(overloads[key],fn)
    return dummy
  end)
  G.get_overloads=unary(function(fn) return P.list({table.unpack(overloads[signature(fn)] or {})}) end)
  G.clear_overloads=f(function(a,k)
    if #a+#k>0 then P.fail("TypeError") end
    overloads={}
    return N
  end)
  G.is_typeddict=unary(function(x) return P.kind(x)=="class" and x.typed_dict==true end)
  R.need("python/typing_protocol")(P,G,H)
  local public={}
  for key in P.iter(P.import_module("typing",0).attributes) do
    if not key:match("^_") then table.insert(public,key) end
  end
  table.sort(public)
  G.__all__=P.list(public)
  for _,key in ipairs({"T","KT","VT"}) do G[key]=H.call(G.TypeVar,key) end
end
