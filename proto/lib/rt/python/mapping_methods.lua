-- SPDX-License-Identifier: MIT
-- Install mapping mixins for collections.abc.
return function(P,G,H)
  local m,N=P.native_method,P.none
  local base,ns=G.Mapping.namespace,G.MutableMapping.namespace
  local bind=R.need("python/testargs")(P)
  local function lookup(obj,key)
    local ok,v=pcall(P.get,obj,key)
    if ok then return v end
    if not P.is_exception(v) or not P.matches(v,P.builtins.KeyError) then error(v,0) end
  end
  base.get=m(function(a,k)
    local o=bind(a,k,"self key default",2)
    return H.optional(lookup(o.self,o.key),H.optional(o.default,N))
  end)
  base.__contains__=m(function(a) return lookup(a[1],a[2])~=nil end)
  for key,view in pairs({keys="KeysView",items="ItemsView",values="ValuesView"}) do
    base[key]=m(function(a,k)
      if #a~=1 or #k>0 then P.bad_call(a,k,1,1) end
      return H.call(G[view],a[1])
    end)
  end
  base.__reversed__,base.__hash__=N,N
  local function items(obj) return H.call(P.builtins.dict,H.method(obj,"items")) end
  base.__eq__=m(function(a)
    if not H.call(P.builtins.isinstance,a[2],G.Mapping) then return P.notimpl end
    return P.eq(items(a[1]),items(a[2]))
  end)
  ns.update=m(function(a,k)
    if a[2] then
      if H.get(a[2],"keys")~=N then
        for key in P.iter(H.method(a[2],"keys")) do P.set(a[1],key,P.get(a[2],key)) end
      else
        for pair in P.iter(a[2]) do P.set(a[1],P.get(pair,0),P.get(pair,1)) end
      end
    end
    for _,pair in ipairs(k) do P.set(a[1],pair[1],pair[2]) end
    return N
  end)
  ns.pop=m(function(a,k)
    local o=bind(a,k,"self key default",2)
    local v=lookup(o.self,o.key)
    if v~=nil then
      P.delete(o.self,o.key)
      return v
    end
    if o.default~=nil then return o.default end
    P.fail("KeyError",o.key)
  end)
  local missing = P.call(P.builtins.object,{}, {})
  ns.pop.parameters = function(add)
    add("self",1)
    add("key",1)
    add("default",1,missing)
  end
  ns.setdefault=m(function(a,k)
    local o=bind(a,k,"self key default",2)
    local v=lookup(o.self,o.key)
    if v~=nil then return v end
    v=H.optional(o.default,N)
    P.set(o.self,o.key,v)
    return v
  end)
  ns.popitem=m(function(a,k)
    if #a~=1 or #k>0 then P.bad_call(a,k,1,1) end
    local key=P.iter(a[1])()
    if key==nil then P.fail("KeyError") end
    local value=P.get(a[1],key)
    P.delete(a[1],key)
    return P.tuple({key,value})
  end)
  ns.clear=m(function(a,k)
    if #a~=1 or #k>0 then P.bad_call(a,k,1,1) end
    while P.length(a[1])>0 do H.method(a[1],"popitem") end
    return N
  end)
end
