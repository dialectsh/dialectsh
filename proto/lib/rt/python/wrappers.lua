-- SPDX-License-Identifier: MIT
-- Implement the UserDict, UserList and UserString wrappers for collections.
local M = {}
function M.init(P,G)
  local H = R.need("python/stdlib")(P)
  local B,N,m = P.builtins,P.none,P.native_method
  for name,base in pairs({UserDict=B.dict,UserList=B.list,UserString=B.str}) do
    local ns = {__module__="collections"}
    local cls = H.class(name,ns)
    G[name] = cls
    ns.__dict__ = H.call(B.property,P.native(function(a) return P.attribute_dict(a[1]) end))
    ns.__hash__ = N
    local function data(obj) return P.attr(obj,"data") end
    ns.__init__ = m(function(a,kw)
      P.write_attribute(a[1],"data",P.call(base,{table.unpack(a,2)},kw))
      return N
    end)
    ns.__len__ = m(function(a) return P.length(data(a[1])) end)
    ns.__iter__ = m(function(a) return P.iter_object(data(a[1])) end)
    ns.__repr__ = m(function(a) return P.repr(data(a[1])) end)
    ns.__getitem__ = m(function(a)
      local d,k = data(a[1]),a[2]
      if base == B.dict and not P.has(d,k) then
        local missing = P.special(a[1],"__missing__")
        if missing then return H.call(missing,k) end
      end
      local x = P.get(d,k)
      if P.kind(k) == "slice" then return H.call(a[1].cls,x) end
      return x
    end)
    ns.__setitem__ = m(function(a)
      P.set(data(a[1]),a[2],a[3])
      return N
    end)
    ns.__delitem__ = m(function(a)
      P.delete(data(a[1]),a[2])
      return N
    end)
    ns.__eq__ = m(function(a)
      local x = a[2]
      if P.isinstance(x,cls) then x = data(x) end
      return P.eq(data(a[1]),x)
    end)
    ns.copy = m(function(a) return H.call(a[1].cls,data(a[1])) end)
    ns.__copy__ = m(function(a)
      local copy=H.method(a[1],"copy")
      local attrs=P.attribute_dict(a[1])
      for key in P.iter(attrs) do
        if key~="data" then P.setattr(copy,key,P.get(attrs,key)) end
      end
      return copy
    end)
    local methods = base == B.str and "count index upper lower strip split join replace"
      or base == B.list and "append insert extend pop remove clear count index reverse sort"
      or "get keys values items clear popitem setdefault update"
    for key in methods:gmatch("%w+") do
      ns[key] = m(function(a,kw) return P.call(P.attr(data(a[1]),key),{table.unpack(a,2)},kw) end)
    end
    if base == B.dict then
      local absent=H.call(B.object)
      local bind=R.need("python/testargs")(P)
      ns.pop=m(function(a,k)
        local o=bind(a,k,"self key default",2)
        local d=data(o.self)
        if o.default==nil or o.default==absent then return H.method(d,"pop",o.key) end
        return H.method(d,"pop",o.key,o.default)
      end)
      ns.pop.parameters=function(add)
        add("self",1)
        add("key",1)
        add("default",1,absent)
      end
    elseif base == B.str then
      ns.maketrans=B.str.namespace.maketrans
      ns.copy.parameters=function(add) add("self",1) end
      ns.__str__ = m(function(a) return data(a[1]) end)
      ns.__hash__ = m(function(a) return H.call(B.hash,data(a[1])) end)
      ns.__setitem__,ns.__delitem__ = nil,nil
    end
    if base == B.list then
      ns.__add__ = m(function(a) return H.call(a[1].cls,P.bin("Add",data(a[1]),H.call(B.list,a[2]))) end)
    end
  end
  local ns = {__module__="collections"}
  G.ChainMap = H.class("ChainMap",ns)
  ns.__hash__ = N
  local function maps(obj) return P.attr(obj,"maps").data end
  local function merged(obj)
    local layers,d = maps(obj),P.dict()
    for i = #layers,1,-1 do P.update(d,layers[i]) end
    return d
  end
  ns.__init__ = m(function(a)
    local layers = {table.unpack(a,2)}
    if #layers == 0 then layers[1] = P.dict() end
    P.write_attribute(a[1],"maps",P.list(layers))
    return N
  end)
  ns.__repr__ = m(function(a)
    local out = {}
    for i,d in ipairs(maps(a[1])) do out[i] = P.repr(d) end
    return "ChainMap("..table.concat(out,", ")..")"
  end)
  local function merged_keys(obj)
    local layers,keys=maps(obj),P.dict()
    for i=#layers,1,-1 do
      for key in P.iter(layers[i]) do P.set(keys,key,N) end
    end
    return keys
  end
  ns.__len__ = m(function(a) return merged_keys(a[1]).n end)
  ns.__iter__ = m(function(a) return P.iter_object(merged_keys(a[1])) end)
  ns.__contains__ = m(function(a)
    for _,layer in ipairs(maps(a[1])) do
      if P.contains(layer,a[2]) then return true end
    end
    return false
  end)
  ns.get=m(function(a,k)
    local o=H.bind(a,k,{"self","key","default"})
    if o.key==nil then P.missing_arguments(o, {"key"}, 1) end
    if P.contains(o.self,o.key) then return P.get(o.self,o.key) end
    return H.optional(o.default,N)
  end)
  ns.keys=m(function(a,k)
    if #a~=1 or #k>0 then P.bad_call(a, k, 1, 1) end
    return H.method(merged_keys(a[1]),"keys")
  end)
  ns.__getitem__ = m(function(a)
    for _,d in ipairs(maps(a[1])) do
      local ok,x = pcall(P.get,d,a[2])
      if ok then return x end
      if not P.is_exception(x) or not P.matches(x,B.KeyError) then error(x,0) end
    end
    local missing=P.special(a[1],"__missing__")
    if missing then return H.call(missing,a[2]) end
    P.fail("KeyError",a[2])
  end)
  ns.__setitem__ = m(function(a)
    P.set(maps(a[1])[1],a[2],a[3])
    return N
  end)
  ns.__delitem__ = m(function(a)
    P.delete(maps(a[1])[1],a[2])
    return N
  end)
  for _,key in ipairs({"items","values","pop","popitem","update","clear"}) do
    ns[key] = m(function(a,kw)
      local read = key == "items" or key == "values"
      local target = read and merged(a[1]) or maps(a[1])[1]
      return P.call(P.attr(target,key),{table.unpack(a,2)},kw)
    end)
  end
  ns.copy=m(function(a)
    local layers=maps(a[1])
    return H.call(a[1].cls,H.method(layers[1],"copy"),table.unpack(layers,2))
  end)
  ns.copy.parameters = function(add) add("self", 1) end
  ns.__copy__ = ns.copy
  ns.__ior__=m(function(a)
    H.method(maps(a[1])[1],"update",a[2])
    return a[1]
  end)
  ns.__or__=m(function(a)
    if H.get(a[2],"keys")==N then return P.notimpl end
    return H.call(ns.__ior__,H.method(a[1],"copy"),a[2])
  end)
  ns.__ror__=m(function(a)
    if H.get(a[2],"keys")==N then return P.notimpl end
    local layer=H.call(B.dict,a[2])
    P.update(layer,merged(a[1]))
    return H.call(a[1].cls,layer)
  end)
  ns.__reduce__=m(function(a) return P.tuple({a[1].cls,P.tuple({table.unpack(maps(a[1]))})}) end)
  ns.parents = H.call(B.property,P.native(function(a) return H.call(a[1].cls,table.unpack(maps(a[1]),2)) end))
  ns.new_child = m(function(a,kw)
    local first = a[2]
    if not first or first == N then first = P.dict() end
    P.call(P.attr(first,"update"),{},kw)
    return H.call(a[1].cls,first,table.unpack(maps(a[1])))
  end)
  ns.__eq__ = m(function(a)
    if H.get(a[2],"keys") == N then return false end
    return P.eq(merged(a[1]),H.call(B.dict,a[2]))
  end)
end
return M
