-- SPDX-License-Identifier: MIT
-- Implement section and option changes for configparser.
return function(P,H,ns,proxy,key,section)
  local m=P.native_method
  local function remove(d,x)
    if not P.has(d,x) then return false end
    P.delete(d,x)
    return true
  end
  ns.remove_option=m(function(a,k)
    local o=H.bind(a,k,{"self","section","option"})
    if o.section==nil or o.option==nil then P.missing_arguments(o, {"section", "option"}, 2) end
    return remove(section(o.self,o.section),key(o.self,o.option))
  end)
  ns.remove_section=m(function(a,k)
    local o=H.bind(a,k,{"self","section"})
    if o.section==nil then P.missing_arguments(o, {"section"}, 1) end
    return o.section~=o.self.default and remove(o.self.data,o.section)
  end)
  ns.__delitem__=m(function(a)
    if a[2]==a[1].default then P.fail("ValueError","Cannot remove the default section.") end
    if not remove(a[1].data,a[2]) then P.fail("KeyError",a[2]) end
    return P.none
  end)
  proxy.__delitem__=m(function(a)
    local obj=a[1]
    if not H.method(obj.parser,"remove_option",obj.section,a[2]) then P.fail("KeyError",a[2]) end
    return P.none
  end)
  ns.clear=m(function(a,k)
    if #a~=1 or #k>0 then P.bad_call(a, k, 1, 1) end
    for _,s in ipairs(H.array(a[1].data)) do
      if s~=a[1].default then P.delete(a[1].data,s) end
    end
    return P.none
  end)
  proxy.clear=m(function(a,k)
    if #a~=1 or #k>0 then P.bad_call(a, k, 1, 1) end
    return H.method(section(a[1].parser,a[1].section),"clear")
  end)
  proxy.__eq__=m(function(a)
    if P.kind(a[2])~="dict" and H.get(a[2],"items")==P.none then return P.builtins.NotImplemented end
    local function mapping(obj) return H.call(P.builtins.dict,H.method(obj,"items")) end
    return P.eq(mapping(a[1]),mapping(a[2]))
  end)
end
