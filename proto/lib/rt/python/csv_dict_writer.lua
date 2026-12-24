-- SPDX-License-Identifier: MIT
-- Adapt dictionaries to rows for csv.DictWriter.
return function(P,G,H)
  local ns={}
  G.DictWriter=H.class("DictWriter",ns)
  ns.__init__=P.native_method(function(a,k)
    local names={"self","f","fieldnames","restval","extrasaction","dialect"}
    local args,fmt={},{}
    for _,pair in ipairs(k) do
      local dest=fmt
      for _,name in ipairs(names) do
        if name==pair[1] then dest=args end
      end
      dest[#dest+1]=pair
    end
    local o=H.bind(a,args,names)
    if o.f==nil or o.fieldnames==nil then P.missing_arguments(o, {"f", "fieldnames"}, 2) end
    local action=H.method(H.optional(o.extrasaction,"raise"),"lower")
    if action~="ignore" and action~="raise" then P.fail("ValueError","extrasaction must be 'raise' or 'ignore'") end
    local writer=P.call(G.writer,{o.f,o.dialect},fmt)
    local fields=o.fieldnames
    if H.call(P.builtins.iter,fields)==fields then fields=P.list(H.array(fields)) end
    local obj=a[1].attrs
    obj.fieldnames,obj.restval=fields,H.optional(o.restval,"")
    obj.extrasaction,obj.writer=action,writer
    return P.none
  end)
  local function write(obj,row)
    local fields=H.array(obj.fieldnames)
    if obj.extrasaction=="raise" then
      local known=P.dict()
      for _,key in ipairs(fields) do P.set(known,key,true) end
      local extras={}
      for key in P.iter(H.method(row,"keys")) do
        if not P.has(known,key) then extras[#extras+1]=P.repr(key) end
      end
      if #extras>0 then P.fail("ValueError","dict contains fields not in fieldnames: "..table.concat(extras,", ")) end
    end
    local values={}
    for i,key in ipairs(fields) do values[i]=H.method(row,"get",key,obj.restval) end
    return H.method(obj.writer,"writerow",P.list(values))
  end
  ns.writeheader=P.native_method(function(a,k)
    if #a~=1 or #k>0 then P.bad_call(a, k, 1, 1) end
    return H.method(a[1].attrs.writer,"writerow",a[1].attrs.fieldnames)
  end)
  ns.writerow=P.native_method(function(a,k)
    if #a~=2 or #k>0 then P.bad_call(a, k, 2, 2) end
    return write(a[1].attrs,a[2])
  end)
  ns.writerows=P.native_method(function(a,k)
    if #a~=2 or #k>0 then P.bad_call(a, k, 2, 2) end
    for row in P.iter(a[2]) do write(a[1].attrs,row) end
    return P.none
  end)
end
