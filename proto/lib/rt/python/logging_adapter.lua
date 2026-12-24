-- SPDX-License-Identifier: MIT
-- Contextual logging, including nested adapters.
return function(P,G,H)
  local m,N=P.native_method,P.none
  local bind=R.need("python/testargs")(P)
  local ns={}
  G.LoggerAdapter=H.class("LoggerAdapter",ns)
  ns.__init__=m(function(a,k)
    local o=bind(a,k,"self logger extra merge_extra",2)
    P.setattr(o.self,"logger",o.logger)
    P.setattr(o.self,"extra",H.optional(o.extra,N))
    P.setattr(o.self,"merge_extra",H.optional(o.merge_extra,false))
    return N
  end)
  local function target(x) return P.attr(x,"logger") end
  for _,key in ipairs({"name","manager"}) do
    ns[key]=H.call(P.builtins.property,P.native(function(a) return P.attr(target(a[1]),key) end))
  end
  for _,key in ipairs({"isEnabledFor","getEffectiveLevel","setLevel","hasHandlers","_log"}) do
    ns[key]=m(function(a,k)
      return P.call(P.attr(target(a[1]),key),{table.unpack(a,2)},k)
    end)
  end
  ns.process=m(function(a,k)
    local o=bind(a,k,"self msg kwargs",3)
    local extra=P.attr(o.self,"extra")
    local other=P.lookup(o.kwargs,"extra")
    if P.truth(P.attr(o.self,"merge_extra")) and other~=nil then
      local merged=P.dict()
      P.update(merged,extra)
      P.update(merged,other)
      extra=merged
    end
    P.set(o.kwargs,"extra",extra)
    return P.tuple({o.msg,o.kwargs})
  end)
  ns.log=m(function(a,k)
    if #a<3 then P.bad_call(a, nil, 3) end
    if not P.truth(H.method(a[1],"isEnabledFor",a[2])) then return N end
    local opts=P.dict()
    for _,pair in ipairs(k) do P.set(opts,pair[1],pair[2]) end
    local result=H.method(a[1],"process",a[3],opts)
    local kw={}
    P.merge_mapping(P.get(result,1),function(key,v) kw[#kw+1]={key,v} end)
    return P.call(P.attr(target(a[1]),"log"),{a[2],P.get(result,0),table.unpack(a,4)},kw)
  end)
  for _,key in ipairs({"debug","info","warning","error","critical","exception"}) do
    ns[key]=m(function(a,k)
      local level=key=="exception" and G.ERROR or G[key:upper()]
      if key=="exception" and H.options(k).exc_info==nil then k[#k+1]={"exc_info",true} end
      return P.call(P.attr(a[1],"log"),{level,table.unpack(a,2)},k)
    end)
  end
  ns.warn=ns.warning
end
