-- SPDX-License-Identifier: MIT
-- Implement grouped medians and means for statistics.
return function(P,G,H,invalid)
  local B,N=P.builtins,P.none
  local bind_named=R.need("python/testargs")(P)
  G._fail_neg=P.native(function(a,k)
    local o=bind_named(a,k,"values errmsg",1)
    local step
    return P.iterator(function()
      if not step then step=P.iter(o.values) end
      local x=step()
      if x~=nil and P.truth(P.compare("Lt",x,0)) then
        invalid(H.optional(o.errmsg,"negative value"))
      end
      return x
    end)
  end)
  local function number(x)
    if type(x)=="string" or P.kind(x)=="bytes" then
      P.fail("TypeError", "can't convert type '"..P.type_name(x).."' to numerator/denominator")
    end
    return H.call(B.float,x)
  end
  G.median_grouped=P.native(function(a,k)
    local o=bind_named(a,k,"data interval",1)
    local d=H.call(B.sorted,o.data).data
    if #d==0 then invalid("no median for empty data") end
    local mid=#d//2+1
    local first,last=mid,mid
    while first>1 and P.eq(d[first-1],d[mid]) do first=first-1 end
    while last<#d and P.eq(d[last+1],d[mid]) do last=last+1 end
    local x,width=number(d[mid]),number(H.optional(o.interval,1))
    return x-width/2+width*(#d/2-first+1)/(last-first+1)
  end)
  G.geometric_mean=P.native(function(a,k)
    local o=bind_named(a,k,"data",1)
    local logs,zero,infinite,nan={},false,false,false
    for x in P.iter(o.data) do
      x=number(x)
      if x<0 then invalid("geometric mean requires a non-empty dataset containing positive numbers") end
      if x==0 then zero=true
      elseif x~=x then nan=true
      elseif x==math.huge then infinite=true
      else table.insert(logs,math.log(x)) end
    end
    if nan or zero and infinite then return 0/0 end
    if zero then return 0.0 end
    if infinite then return math.huge end
    if #logs==0 then invalid("geometric mean requires a non-empty dataset containing positive numbers") end
    return math.exp(H.method(P.import_module("math",0),"fsum",P.list(logs))/#logs)
  end)
  G.harmonic_mean=P.native(function(a,k)
    local o=bind_named(a,k,"data weights",1)
    local d=H.array(o.data)
    if #d==0 then invalid("harmonic_mean requires at least one data point") end
    local w
    if o.weights~=nil and o.weights~=N then
      w=H.array(o.weights)
      if #w~=#d then invalid("Number of weights does not match data size") end
      for _,v in ipairs(w) do
        if number(v)<0 then invalid("negative weights") end
      end
    end
    local terms,weights={},{}
    for i,x in ipairs(d) do
      local weight=1
      if w then weight=w[i] end
      if P.truth(P.compare("Lt",x,0)) then invalid("harmonic mean does not support negative values") end
      if #d==1 and not w then
        number(x)
        return x
      end
      if P.truth(weight) then
        if P.eq(x,0) then return 0 end
        terms[#terms+1]=P.bin("Div",weight,x)
        weights[#weights+1]=weight
      end
    end
    local cls,reciprocals=table.unpack(H.call(G._sum,P.list(terms)).data)
    local total=P.get(H.call(G._sum,P.list(weights)),1)
    if P.truth(P.compare("LtE",reciprocals,0)) then invalid("Weighted sum must be positive") end
    return H.call(G._convert,P.bin("Div",total,reciprocals),cls)
  end)
end
