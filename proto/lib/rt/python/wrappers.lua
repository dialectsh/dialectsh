-- SPDX-License-Identifier: MIT
-- Install UserDict, UserList and UserString (user_*.lua) and implement ChainMap for collections.
local M = {}
function M.init(P,G)
  local H = R.need("python/stdlib")(P)
  local B,N,m = P.builtins,P.none,P.native_method
  local module = P.import_module("collections.abc",0)
  local abc = setmetatable({},{__index=function(_,name) return P.attr(module,name) end})
  for _,name in ipairs({"user_dict","user_list","user_string"}) do R.need("python/"..name)(P,G,H,abc) end
  local ns = {__module__="collections"}
  G.ChainMap = P.class("ChainMap",{abc.MutableMapping},ns)
  G.ChainMap.has_dict = true
  ns.__dict__ = H.call(B.property,P.native(function(a) return P.attribute_dict(a[1]) end))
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
  -- a method of the first mapping; its KeyError gets the text
  local function first(obj,text,name,...)
    local ok,value = pcall(H.method,maps(obj)[1],name,...)
    if ok then return value end
    if P.is_exception(value) and P.matches(value,B.KeyError) then P.fail("KeyError",text) end
    error(value,0)
  end
  ns.__setitem__ = m(function(a)
    P.set(maps(a[1])[1],a[2],a[3])
    return N
  end)
  ns.__delitem__ = m(function(a)
    first(a[1],"Key not found in the first mapping: "..P.repr(a[2]),"__delitem__",a[2])
    return N
  end)
  ns.pop = m(function(a)
    return first(a[1],"Key not found in the first mapping: "..P.repr(a[2]),"pop",table.unpack(a,2))
  end)
  ns.popitem = m(function(a) return first(a[1],"No keys found in the first mapping.","popitem") end)
  ns.clear = m(function(a) return H.method(maps(a[1])[1],"clear") end)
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
end
return M
