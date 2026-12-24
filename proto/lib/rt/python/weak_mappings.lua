-- SPDX-License-Identifier: MIT
-- Install weak mapping types for weakref.
return function(P,G,H)
  local B,N,m=P.builtins,P.none,P.native_method
  local base=P.attr(P.import_module("collections.abc",0),"MutableMapping")
  for _,weakkey in ipairs({true,false}) do
    local name=weakkey and "WeakKeyDictionary" or "WeakValueDictionary"
    local ns={__module__="weakref",__hash__=N}
    G[name]=P.class(name,{base},ns)
    local function snapshot(obj)
      local d=P.dict()
      local expired={}
      for k in P.iter(obj.entries) do
        local v=P.get(obj.entries,k)
        local key,value=k,v
        if weakkey then key=H.call(k) else value=H.call(v) end
        if weakkey and key==N or not weakkey and value==N then table.insert(expired,k)
        else P.set(d,key,value) end
      end
      for _,k in ipairs(expired) do P.delete(obj.entries,k) end
      return d
    end
    ns.__init__=m(function(a,k)
      if #a>2 then P.bad_call(a, nil, 0, 2) end
      a[1].entries=P.dict()
      return P.call(P.attr(a[1],"update"),{a[2]},k)
    end)
    ns.clear=m(function(a,k)
      if #a~=1 or #k>0 then P.bad_call(a, k, 1, 1) end
      a[1].entries=P.dict()
      return N
    end)
    ns.__len__=m(function(a) return snapshot(a[1]).n end)
    ns.__iter__=m(function(a) return P.iter_object(snapshot(a[1])) end)
    ns.__setitem__=m(function(a)
      local key,value=a[2],a[3]
      if weakkey then key=H.call(G.ref,key) else value=H.call(G.ref,value) end
      P.set(a[1].entries,key,value)
      return N
    end)
    ns.__getitem__=m(function(a)
      if weakkey then return P.get(a[1].entries,H.call(G.ref,a[2])) end
      local v=H.call(P.get(a[1].entries,a[2]))
      if v==N then P.fail("KeyError",a[2]) end
      return v
    end)
    ns.__delitem__=m(function(a)
      P.delete(a[1].entries,weakkey and H.call(G.ref,a[2]) or a[2])
      return N
    end)
    ns.__eq__=m(function(a)
      if H.get(a[2],"keys")==N then return P.notimpl end
      return P.eq(snapshot(a[1]),H.call(B.dict,a[2]))
    end)
    ns.copy=m(function(a) return H.call(a[1].cls,snapshot(a[1])) end)
    ns.copy.parameters = function(add) add("self", 1) end
    ns.__copy__ = ns.copy
    ns.__deepcopy__=m(function(a)
      local out=H.call(a[1].cls)
      local deepcopy=P.attr(P.import_module("copy",0),"deepcopy")
      local items=snapshot(a[1])
      P.set(a[2],H.call(B.id,a[1]),out)
      for key in P.iter(items) do
        local k,v=key,P.get(items,key)
        if weakkey then v=H.call(deepcopy,v,a[2]) else k=H.call(deepcopy,k,a[2]) end
        P.set(out,k,v)
      end
      return out
    end)
  end
end
