-- SPDX-License-Identifier: MIT
-- Install mapping mixins for collections.abc.
return function(P,G,H)
  local m,N=P.native_method,P.none
  local base,ns=G.Mapping.namespace,G.MutableMapping.namespace
  local function lookup(obj,key)
    local ok,v=pcall(P.get,obj,key)
    if ok then return v end
    if not P.is_exception(v) or not P.matches(v,P.builtins.KeyError) then error(v,0) end
  end
  base.get=m(function(a) return H.optional(lookup(a[1],a[2]),H.optional(a[3],N)) end)
  base.__contains__=m(function(a) return lookup(a[1],a[2])~=nil end)
  for _,key in ipairs({"keys","items","values"}) do
    base[key]=m(function(a)
      local d=P.dict()
      for k in P.iter(a[1]) do P.set(d,k,P.get(a[1],k)) end
      return H.method(d,key)
    end)
  end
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
  ns.pop=m(function(a)
    local v=lookup(a[1],a[2])
    if v~=nil then
      P.delete(a[1],a[2])
      return v
    end
    if a[3]~=nil then return a[3] end
    P.fail("KeyError",a[2])
  end)
  local missing = P.call(P.builtins.object,{}, {})
  ns.pop.parameters = function(add)
    add("self",1)
    add("key",1)
    add("default",1,missing)
  end
  ns.setdefault=m(function(a)
    local v=lookup(a[1],a[2])
    if v~=nil then return v end
    v=H.optional(a[3],N)
    P.set(a[1],a[2],v)
    return v
  end)
end
