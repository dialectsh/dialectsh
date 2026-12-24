-- SPDX-License-Identifier: MIT
-- Capture member names while executing an enum class body.
return function(P,G,H,meta,wrapped,private,descriptor,resolver)
  local B,N,method=P.builtins,P.none,P.native_method
  local allowed={_generate_next_value_=true,_missing_=true,_ignore_=true,_order_=true,
    _numeric_repr_=true,_add_alias_=true,_add_value_alias_=true}
  local function check(key,cls)
    if wrapped(key,"_") and not private(cls,key) and not allowed[key] and not key:match("^_repr_") then
      P.fail("ValueError","_sunder_ names, such as "..P.repr(key)..", are reserved for future Enum use")
    end
  end
  local function isMember(cls,key,v)
    local t=P.kind(v)
    if wrapped(key,"__") or wrapped(key,"_") or private(cls,key) then return false end
    if t=="class" and v.qualname:sub(-#cls-#key-1)==cls.."."..key then return false end
    return t~="function" and t~="native" and not (G.nonmember and P.isinstance(v,G.nonmember)) and not descriptor(v)
  end
  local ns={}
  G.EnumDict=P.class("EnumDict",{B.dict},ns)
  G.EnumDict.has_dict=true
  ns.__init__=method(function(a,k)
    if #a>2 or #k>0 then P.bad_call(a, k, 0, 2) end
    local attrs=a[1].attrs
    attrs._cls_name=a[2] or N
    attrs._member_names=P.dict()
    attrs._ignore=P.list({})
    a[1].resolve=resolver(nil,attrs._member_names)
    return N
  end)
  ns.member_names=H.call(B.property,P.native(function(a)
    return H.call(B.list,a[1].attrs._member_names)
  end))
  ns.__setitem__=method(function(a)
    local obj,key,v=table.unpack(a)
    local attrs=obj.attrs
    local cls=attrs._cls_name~=N and attrs._cls_name or ""
    if type(key)~="string" then P.fail("TypeError", P.must_be("the name of a member","str",key)) end
    check(key,cls)
    local names=attrs._member_names
    local previous=P.lookup(obj.storage,key)
    if P.lookup(names,key) then
      P.fail("TypeError",P.repr(key).." already defined as "..P.repr(previous))
    end
    if key=="_generate_next_value_" then obj.resolve(key,v)
    elseif key=="_ignore_" then
      if type(v)=="string" then v=H.method((v:gsub(","," ")),"split")
      else v=H.call(B.list,v) end
      for name in P.iter(v) do
        if P.lookup(names,name) then P.fail("ValueError","_ignore_ specified already set names") end
      end
      attrs._ignore=v
    elseif not P.contains(attrs._ignore,key) and isMember(cls,key,v) then
      if previous~=nil then P.fail("TypeError",P.repr(key).." already defined as "..P.repr(previous)) end
      v=obj.resolve(key,v)
      P.set(names,key,N)
    end
    P.set(obj.storage,key,v)
    return N
  end)
  ns.update=method(function(a,k)
    if #a>2 then P.bad_call(a, nil, 0, 2) end
    if #a==2 then
      local items=H.call(B.dict,a[2])
      for key in P.iter(items) do P.set(a[1],key,P.get(items,key)) end
    end
    for _,pair in ipairs(k) do P.set(a[1],pair[1],pair[2]) end
    return N
  end)
  meta.__prepare__=H.call(B.classmethod,P.native(function(a)
    local obj=H.call(G.EnumDict,a[2])
    local bases=a[3].data
    obj.resolve=resolver(bases[#bases],obj.attrs._member_names)
    return obj
  end))
  local function validate(mapping,cls)
    local namespace=P.payload(mapping)
    local ignored=P.lookup(namespace,"_ignore_")
    if ignored~=nil then
      P.delete(namespace,"_ignore_")
      for key in P.iter(ignored) do
        if P.lookup(namespace,key)~=nil then P.delete(namespace,key) end
      end
    end
    for key in P.iter(namespace) do
      if key=="mro" or key=="" then P.fail("ValueError","invalid enum name: "..key) end
      check(key,cls)
    end
    local g=P.lookup(namespace,"_generate_next_value_")
    if P.kind(g)=="function" then P.set(namespace,"_generate_next_value_",H.call(B.staticmethod,g)) end
  end
  return validate,isMember
end
