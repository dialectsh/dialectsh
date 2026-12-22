-- SPDX-License-Identifier: MIT
-- Implement timedelta arithmetic for datetime.
return function(P,G,T)
  local I,day,fmt=P.ints,86400000000,string.format
  local ns=T.class("timedelta")
  for _,field in ipairs({"days","seconds","microseconds"}) do
    ns[field]=P.compact_descriptor(G.timedelta,field,true)
  end
  local function delta(days,u)
    local extra,r=I.divmod(u,day)
    days=I.add(days,extra)
    if type(days)~="number" or math.abs(days)>999999999 then
      P.fail("OverflowError","days="..P.show(days).."; must have magnitude <= 999999999")
    end
    local x=P.instance(G.timedelta)
    x.days,x.seconds,x.microseconds=days,r//1000000,r%1000000
    return x
  end
  local function total(x)
    if not x or not x.days then P.fail("TypeError","expected timedelta") end
    return I.add(I.mul(x.days,day),x.seconds*1000000+x.microseconds)
  end
  T.delta,T.total=delta,total
  local function integer(n)
    return math.type(n)=="integer" or P.typeof(n)==P.builtins.int or type(n)=="boolean"
  end
  local units="days seconds microseconds milliseconds minutes hours weeks"
  local scale={day,1000000,1,1000,60000000,3600000000,7*day}
  ns.__reduce__ = P.native_method(function(a)
    local x = a[1]
    return P.tuple({x.cls,P.tuple({x.days,x.seconds,x.microseconds})})
  end)
  G.timedelta.constructor=T.func(units,function(...)
    local sum,frac,i=0,0,0
    for name in units:gmatch("%w+") do
      i=i+1
      local n=select(i,...)
      if n~=nil then
        n=P.payload(n)
        if math.type(n)=="float" then
          if n~=n then P.fail("ValueError","cannot convert float NaN to integer") end
          if math.abs(n)==math.huge then P.fail("OverflowError","cannot convert float infinity to integer") end
          local whole,part=math.modf(n)
          local a,b=math.modf(part*scale[i])
          sum=I.add(sum,I.add(I.mul(I.trunc(whole),scale[i]),a))
          frac=frac+b
        elseif integer(n) then
          sum=I.add(sum,I.mul(P.wide_index(n),scale[i]))
        else
          P.fail("TypeError","unsupported type for timedelta "..name.." component: "..P.typeof(n).name)
        end
      end
    end
    return delta(0,I.add(sum,T.round(frac+I.mod(sum,2))-I.mod(sum,2)))
  end)
  local function is(x) return P.isinstance(x,G.timedelta) end
  local function method(name,f) ns[name]=T.method("self other",f) end
  method("__repr__",function(x)
    local a={}
    for _,k in ipairs({"days","seconds","microseconds"}) do
      if x[k]~=0 then a[#a+1]=k.."="..x[k] end
    end
    return "datetime.timedelta("..(#a==0 and "0" or table.concat(a,", "))..")"
  end)
  method("__str__",function(x)
    local d,s,u=x.days,x.seconds,x.microseconds
    local prefix=d==0 and "" or d..(math.abs(d)==1 and " day, " or " days, ")
    return prefix..fmt("%d:%02d:%02d",s//3600,s//60%60,s%60)..(u==0 and "" or fmt(".%06d",u))
  end)
  method("__bool__",function(x) return total(x)~=0 end)
  method("__pos__",function(x) return delta(0,total(x)) end)
  method("__abs__",function(x) return delta(0,I.abs(total(x))) end)
  method("__neg__",function(x) return delta(0,I.neg(total(x))) end)
  method("total_seconds",function(x) return I.ratio(total(x),1000000) end)
  method("__hash__",function(x) return T.hash(total(x)) end)
  T.compare(ns,function(x,y)
    if is(y) then return I.cmp(total(x),total(y)) end
  end)
  for key,f in pairs({__add__=I.add,__sub__=I.sub}) do
    method(key,function(x,y)
      if not is(y) then return P.notimpl end
      return delta(0,f(total(x),total(y)))
    end)
  end
  local function quotient(a,b)
    local q,r=I.divmod(a,b)
    local cmp=I.cmp(I.mul(2,I.abs(r)),I.abs(b))
    if cmp>0 or cmp==0 and I.mod(q,2)==1 then q=I.add(q,1) end
    return delta(0,q)
  end
  local function factor(y)
    if math.type(y)=="float" then
      local pair=T.H.method(y,"as_integer_ratio").data
      return pair[1],pair[2]
    end
    if integer(y) then return P.wide_index(y),1 end
  end
  method("__mul__",function(x,y)
    local a,b=factor(y)
    if not a then return P.notimpl end
    return quotient(I.mul(total(x),a),b)
  end)
  ns.__rmul__=ns.__mul__
  method("__truediv__",function(x,y)
    if is(y) then return I.ratio(total(x),total(y)) end
    local a,b=factor(y)
    if not a then return P.notimpl end
    return quotient(I.mul(total(x),b),a)
  end)
  for _,k in ipairs({"__mod__","__divmod__","__floordiv__"}) do
    method(k,function(x,y)
      if is(y) then
        local q,r=I.divmod(total(x),total(y))
        if k=="__mod__" then return delta(0,r) end
        if k=="__divmod__" then return P.tuple({q,delta(0,r)}) end
        return q
      end
      if k=="__floordiv__" and integer(y) then
        return delta(0,(I.divmod(total(x),P.wide_index(y))))
      end
      return P.notimpl
    end)
  end
  ns.min,ns.max,ns.resolution=delta(-999999999,0),delta(999999999,day-1),delta(0,1)
end
