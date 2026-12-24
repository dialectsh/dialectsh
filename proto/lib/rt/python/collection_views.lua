-- SPDX-License-Identifier: MIT
-- Concrete mapping views shared by collections.abc mapping mixins.
return function(P,G,H)
  local B,N,m=P.builtins,P.none,P.native_method
  local ns=G.MappingView.namespace
  ns.__init__=m(function(a,k)
    local v=H.bind(a,k,{"self","mapping"})
    if v.mapping==nil then P.missing_arguments(v, {"mapping"}, 1) end
    v.self.mapping=v.mapping
    return N
  end)
  ns.__len__=m(function(a) return P.length(a[1].mapping) end)
  ns.__repr__=m(function(a)
    return a[1].cls.name.."("..P.repr(a[1].mapping)..")"
  end)
  for _,name in ipairs({"KeysView","ItemsView","ValuesView"}) do
    local view=G[name].namespace
    -- keys() & other is a set
    if name~="ValuesView" then
      view._from_iterable=H.call(B.classmethod,P.native(function(a) return H.call(B.set,a[2]) end))
    end
    view.__iter__=m(function(a)
      local mapping=a[1].mapping
      local nextkey=P.iter(mapping)
      return P.iterator(function()
        local key=nextkey()
        if key==nil then return end
        if name=="KeysView" then return key end
        local value=P.get(mapping,key)
        if name=="ValuesView" then return value end
        return P.tuple({key,value})
      end)
    end)
    view.__contains__=m(function(a)
      local mapping,value=a[1].mapping,a[2]
      if name=="KeysView" then return P.contains(mapping,value) end
      if name=="ItemsView" then
        local key=P.get(value,0)
        local ok,found=pcall(P.get,mapping,key)
        if not ok then
          if P.is_exception(found) and P.matches(found,B.KeyError) then return false end
          error(found,0)
        end
        local expected=P.get(value,1)
        return P.identical(found,expected) or P.truth(P.eq(found,expected))
      end
      for key in P.iter(mapping) do
        local found=P.get(mapping,key)
        if P.identical(found,value) or P.truth(P.eq(found,value)) then return true end
      end
      return false
    end)
  end
end
