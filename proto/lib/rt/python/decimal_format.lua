-- SPDX-License-Identifier: MIT
-- Render Decimal values for the decimal module.
return function(P,G,D)
  local m,ns=P.native_method,D.ns
  local zeros,adj,zero=D.zeros,D.adj,D.zero
  local function invalid() P.fail("ValueError","invalid format string") end
  local function fixed(d,point)
    if point<=0 then return "0."..zeros(-point)..d end
    if point>=#d then return d..zeros(point-#d) end
    return d:sub(1,point).."."..d:sub(point+1)
  end
  local function render(c,x,t,p,eng)
    if x.k then return ({F="Infinity",N="sNaN",n="NaN"})[x.k]..(x.k=="F" and "" or x.d) end
    local typ=t:lower()
    if typ=="%" then x=D.make(x.s,x.d,x.e+2) end
    if typ=="f" or typ=="%" then
      if p then x=D.rescale(x,-p,c.rounding) end
      if zero(x) and x.e>0 then return "0",x end
      return fixed(x.d,adj(x)+1),x
    end
    if p then
      local count=typ=="e" and p+1 or math.max(1,p)
      if typ=="e" and zero(x) then
        return fixed("0"..zeros(p),1)..t..string.format("%+d",x.e+p),x
      end
      if typ=="e" or #x.d>count then
        x=D.rescale(x,adj(x)-count+1,c.rounding)
        if #x.d>count then x=D.make(x.s,x.d:sub(1,count),x.e+1) end
      end
    end
    local e=adj(x)
    if typ~="e" and x.e<=0 and e>=-6 then return fixed(x.d,e+1),x end
    if eng then
      if zero(x) then e=e+(-e)%3 else e=e-e%3 end
    end
    local d=fixed(x.d,adj(x)-e+1)
    if eng and e==0 then return d,x end
    local marker=(t=="g" or t=="e") and "e" or "E"
    return d..marker..string.format("%+d",e),x
  end
  local function text(c,x,eng)
    local s=render(c,x,c.capitals==1 and "G" or "g",nil,eng)
    return (x.s<0 and "-" or "")..s
  end
  ns.__str__=m(function(a) return text(D.context(),a[1]) end)
  ns.__repr__=m(function(a) return "Decimal('"..text(D.context(),a[1]).."')" end)
  ns.__float__=m(function(a)
    local x=a[1]
    if x.k=="N" then P.fail("ValueError","cannot convert signaling NaN to float") end
    if x.k=="n" then return require("jqmath").f2.copysign(0/0,x.s) end
    if x.k then return x.s*math.huge end
    return x.s*tonumber(x.d.."e"..x.e)
  end)
  for _,name in ipairs({"to_eng_string","to_sci_string"}) do
    D.ctx[name]=m(function(a,k)
      if #a~=2 or #k>0 then P.bad_call(a, k, 2, 2) end
      local x=D.coerce(a[2])
      D.check(x,"TypeError","conversion from "..P.type_name(a[2]).." to Decimal is not supported")
      return text(a[1],x,name=="to_eng_string")
    end)
  end
  ns.to_eng_string=m(function(a,k)
    local x,c=D.bind(a,k,{"self","context"},1)
    return text(D.context(c),x,true)
  end)
  local function grouped(d)
    local left,right=d:match("^(%d+)(.*)$")
    return left:reverse():gsub("(%d%d%d)","%1,"):reverse():gsub("^,","")..right
  end
  ns.__format__=m(function(a)
    local x,f,c=a[1],P.payload(a[2]),D.context()
    if type(f)~="string" then P.fail("TypeError","format arg must be str") end
    local fill,align=f:match("^(.[\128-\191]*)([<>=^])")
    if align then f=f:sub(#fill+2)
    else
      align=f:match("^([<>=^])")
      if align then f=f:sub(2) end
      fill=" "
    end
    local sign,z,pad,w,comma,precision,t=f:match("^([+ %-]?)(z?)(0?)(%d*)(,?)(%.?%d*)([eEfFgGn%%]?)$")
    if not sign or precision~="" and not precision:match("^%.%d+$") then invalid() end
    if pad=="0" and align or t=="n" and comma=="," then invalid() end
    local width,p=tonumber(w) or 0,tonumber(precision:sub(2))
    if width>10000000 or p and p>10000000 then invalid() end
    if t=="" then t=c.capitals==1 and "G" or "g" elseif t=="n" then t="g" end
    local body,y=render(c,x,t,p)
    if t=="%" then body=body.."%" end
    if x.s<0 and not (z=="z" and y and zero(y)) then sign="-"
    elseif sign=="-" then sign="" end
    if pad=="0" and not x.k then align,fill="=","0" end
    if comma=="," and not x.k then
      if pad=="0" then
        local n=#body:match("^%d+")
        local size=width-#sign-#body+n
        body=zeros(size-(size-1)//4-n)..body
      end
      body=grouped(body)
    end
    local n=math.max(0,width-#body-#sign)
    if align=="=" then return sign..fill:rep(n)..body end
    local left=align=="<" and 0 or align=="^" and n//2 or n
    return fill:rep(left)..sign..body..fill:rep(n-left)
  end)
end
