-- SPDX-License-Identifier: MIT
-- Supply protocol checks to the typing installer.
return function(P,G,H)
  local B,N,m=P.builtins,P.none,P.native_method
  local abc=P.attr(P.import_module("abc",0),"ABCMeta")
  local ns={__module__="typing"}
  local meta=P.class("_ProtocolMeta",{abc},ns)
  G.Protocol.meta=meta
  local function protocol(cls)
    if P.kind(cls)~="class" then return false end
    for _,base in ipairs(cls.bases) do
      if base==G.Protocol then return true end
    end
    return false
  end
  local ignored={}
  local metadata=[[
    __module__ __doc__ __annotations__ __dict__ __weakref__ __slots__
    __init__ __new__ __subclasshook__ __class_getitem__ __orig_bases__
    __parameters__ __type_params__ __firstlineno__ __static_attributes__ __match_args__
    __abstractmethods__ __protocol_attrs__ __non_callable_proto_members__
    _is_protocol _is_runtime_protocol
  ]]
  for name in metadata:gmatch("%S+") do ignored[name]=true end
  local function members(cls)
    local names=P.setof({})
    for _,base in ipairs(cls.mro) do
      if base~=B.object and base~=G.Generic and base~=G.Protocol then
        for key in pairs(base.namespace) do
          if not ignored[key] and not key:match("^_abc_") then P.push(names,key) end
        end
        local hints=base.namespace.__annotations__
        if hints then for key in P.iter(hints) do P.push(names,key) end end
      end
    end
    return names
  end
  local allowed={[B.object]=true,[G.Generic]=true,[G.Protocol]=true}
  local abc_module=P.import_module("collections.abc",0)
  local interfaces=[[
    Callable Awaitable Iterable Iterator AsyncIterable AsyncIterator Hashable Sized
    Container Collection Reversible Buffer
  ]]
  for name in interfaces:gmatch("%S+") do allowed[P.attr(abc_module,name)]=true end
  allowed[G.ContextManager.typing_origin],allowed[G.AsyncContextManager.typing_origin]=true,true
  local function initialize(cls)
    local attrs=cls.namespace
    attrs._is_protocol=protocol(cls)
    if attrs._is_protocol then
      attrs.__protocol_attrs__=members(cls)
      attrs._is_runtime_protocol=false
    end
    return N
  end
  ns.__new__=P.native(function(a,k)
    local bases=a[3].data
    for _,base in ipairs(bases) do
      if base==G.Protocol then
        for _,other in ipairs(bases) do
          if not allowed[other] and not protocol(other) then
            P.fail("TypeError","Protocols can only inherit from other protocols, got "..P.repr(other))
          end
        end
      end
    end
    return P.call(B.type.namespace.__new__,a,k)
  end)
  ns.__init__=m(function(a) return initialize(a[1]) end)
  local function check(cls,obj,subclass)
    local structural=protocol(cls)
    if structural and not cls.runtime_members then
      P.fail("TypeError","Instance and class checks can only be used with @runtime_checkable protocols")
    end
    if cls.namespace.__subclasshook__ then
      local result=H.method(cls,"__subclasshook__",subclass and obj or P.typeof(obj))
      if result~=P.notimpl then return P.truth(result) end
    end
    if not structural then return false end
    if subclass and #cls.data_members>0 then
      local names=table.concat(cls.data_members,", ")
      P.fail("TypeError","Protocols with non-method members don't support issubclass(). Non-method members: "..names..".")
    end
    local absent=H.call(B.object)
    local static=P.attr(P.import_module("inspect",0),"getattr_static")
    for key in P.iter(cls.runtime_members) do
      local v=H.call(static,obj,key,absent)
      if v==absent then
        if not (subclass and protocol(obj) and P.contains(obj.namespace.__protocol_attrs__,key)) then return false end
      elseif v==N and cls.methods[key] then return false end
    end
    return true
  end
  ns.__instancecheck__=m(function(a)
    if check(a[1],a[2],false) then return true end
    return P.call(abc.namespace.__instancecheck__,a,{})
  end)
  ns.__subclasscheck__=m(function(a)
    if not P.is_type(a[2]) then P.fail("TypeError","issubclass() arg 1 must be a class") end
    if check(a[1],a[2],true) then return true end
    return P.call(abc.namespace.__subclasscheck__,a,{})
  end)
  ns.__call__=m(function(a,k)
    if protocol(a[1]) then P.fail("TypeError","Protocols cannot be instantiated") end
    return P.call(abc.namespace.__call__,a,k)
  end)
  G.is_protocol=P.native(function(a,k)
    if #a~=1 or #k>0 then P.bad_call(a, k, 1, 1) end
    return protocol(a[1])
  end)
  G._get_protocol_attrs=P.native(function(a,k)
    if #a~=1 or #k>0 or P.kind(a[1])~="class" then
      if #a~=1 or #k>0 then P.bad_call(a,k,1,1) end
      P.fail("TypeError",P.must_be("argument","a type",a[1]))
    end
    return members(a[1])
  end)
  G.get_protocol_members=P.native(function(a,k)
    if #a~=1 or #k>0 then P.bad_call(a, k, 1, 1) end
    local cls=a[1]
    if not protocol(cls) then P.fail("TypeError",P.repr(cls).." is not a Protocol") end
    return H.call(B.frozenset,cls.namespace.__protocol_attrs__)
  end)
  G.runtime_checkable=P.native(function(a,k)
    local cls=a[1]
    if #a~=1 or #k>0 or not protocol(cls) then P.fail("TypeError","@runtime_checkable can be only applied to protocol classes") end
    local names,methods,data=cls.namespace.__protocol_attrs__,{},{}
    for key in P.iter(names) do
      local ok,value=pcall(H.get,cls,key)
      if not ok then
        if not P.matches(value,B.Exception) then error(value,0) end
        local msg="Failed to determine whether protocol member "..P.repr(key).." is a method member"
        P.raise(H.call(B.TypeError,msg),value)
      end
      if H.call(B.callable,value) then methods[key]=true else data[#data+1]=P.repr(key) end
    end
    table.sort(data)
    cls.namespace._is_runtime_protocol=true
    cls.runtime_members,cls.methods,cls.data_members=names,methods,data
    return cls
  end)
  for suffix in ("Abs Bytes Complex Float Index Int Round"):gmatch("%S+") do
    local name="Supports"..suffix
    local key="__"..suffix:lower().."__"
    local body={__module__="typing",[key]=m(function() return N end)}
    body[key].parameters=function(add)
      add("self",1)
      if suffix=="Round" then add("ndigits",1,0,B.int) end
      return B[suffix:lower()]
    end
    local cls=P.class(name,{G.Protocol},body,nil,meta)
    initialize(cls)
    G[name]=H.call(G.runtime_checkable,cls)
  end
end
