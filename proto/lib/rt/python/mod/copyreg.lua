-- SPDX-License-Identifier: MIT
-- Python imports copyreg for pickle reduction functions and extension registries.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N = P.builtins,P.none
  G.dispatch_table = P.dict()
  local codes,keys,cache=P.dict(),P.dict(),P.dict()
  G._extension_registry,G._inverted_registry,G._extension_cache=codes,keys,cache
  local fn=R.need("python/nativeargs")(P)
  G.clear_extension_cache=fn({},0,function()
    return H.method(cache,"clear")
  end)
  for _,add in ipairs({true,false}) do
    local name=add and "add_extension" or "remove_extension"
    G[name]=fn({"module","name","code"},3,function(module,symbol,code)
      local key=P.tuple({module,symbol})
      if add then
        code=H.call(B.int,code)
        if P.ints.cmp(code,1)<0 or P.ints.cmp(code,2147483647)>0 then
          P.fail("ValueError","code out of range")
        end
      end
      local old,entry=P.lookup(codes,key),P.lookup(keys,code)
      local match=old==code and entry and P.compare("Eq",entry,key)
      if add then
        if match then return N end
        if old or entry then P.fail("ValueError","extension already registered") end
        P.set(codes,key,code)
        P.set(keys,code,key)
      else
        if not match then P.fail("ValueError","extension not registered") end
        P.delete(codes,key)
        P.delete(keys,code)
        if P.has(cache,code) then P.delete(cache,code) end
      end
      return N
    end)
  end
  local function check(f)
    if not H.call(B.callable,f) then P.fail("TypeError","object must be callable") end
  end
  G.constructor = P.native(function(a)
    check(a[1])
    return N
  end)
  G.pickle = P.native(function(a,k)
    check(a[2])
    local ctor = a[3] or H.options(k).constructor_ob
    if ctor and ctor ~= N then check(ctor) end
    P.set(G.dispatch_table,a[1],a[2])
    return N
  end)
  G.__newobj__ = P.native(function(a) return P.call(P.attr(a[1],"__new__"),a,{}) end)
  G.__newobj_ex__ = P.native(function(a)
    local kw = {}
    for key in P.iter(a[3]) do kw[#kw+1] = {key,P.get(a[3],key)} end
    return P.call(P.attr(a[1],"__new__"),{a[1],table.unpack(a[2].data)},kw)
  end)
  G._reconstructor = P.native(function(a)
    if a[2] == B.object then return H.method(B.object,"__new__",a[1]) end
    return H.method(a[2],"__new__",a[1],a[3])
  end)
  for _,key in ipairs({"__newobj__","__newobj_ex__","_reconstructor"}) do
    G[key].module,G[key].name = "copyreg",key
  end
end
return M
