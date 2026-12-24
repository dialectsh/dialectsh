-- SPDX-License-Identifier: MIT
-- Format rational numbers for fractions.Fraction.
return function(P)
  local I=P.ints
  local function scale(n,d,p)
    if p>=0 then return I.mul(n,I.pow(10,p)),d end
    return n,I.mul(d,I.pow(10,-p))
  end
  local function rounded(n,d,p)
    n,d=scale(n,d,p)
    local q,r=I.divmod(n,d)
    local c=I.cmp(I.mul(r,2),d)
    if c>0 or c==0 and I.mod(q,2)==1 then q=I.add(q,1) end
    return P.repr(q)
  end
  local function decimal(n,d,kind,p,alt)
    local exp,places=0,p
    if kind=="%" then n=I.mul(n,100) end
    if kind=="e" or kind=="g" then
      if n~=0 then
        exp=#P.repr(n)-#P.repr(d)
        if I.cmp(scale(n,d,-exp))<0 then exp=exp-1 end
      end
      if kind=="g" then p=math.max(p,1)-1 end
      places=p-exp
    end
    local digits=rounded(n,d,places)
    local zero=digits=="0"
    if kind=="e" or kind=="g" then
      if #digits>p+1 then
        digits=digits:sub(1,-2)
        exp,places=exp+1,places-1
      end
      if kind=="e" or exp < -4 or exp>p then places=p else exp=nil end
    else exp=nil end
    local suffix=kind=="%" and "%" or ""
    if exp then suffix=string.format("e%+03d",exp) end
    if places<0 then digits=digits..("0"):rep(-places) end
    local tail=""
    if places>0 then
      digits=("0"):rep(places+1-#digits)..digits
      tail=digits:sub(-places)
      digits=digits:sub(1,-places-1)
      if kind=="g" and not alt then tail=tail:match("^(.*[^0])") or "" end
    end
    if tail~="" or alt then tail="."..tail end
    return digits,tail..suffix,zero
  end
  return P.native_method(function(a,k)
    local x,s=a[1],a[2]
    if #a~=2 or #k>0 or type(s)~="string" then
      if #a~=2 or #k>0 then P.bad_call(a,k,2,2) end
      P.fail("TypeError",P.must_be("__format__() argument","str",s))
    end
    local function invalid() P.fail("ValueError","Invalid format specifier "..P.repr(a[2]).." for object of type 'Fraction'") end
    local fill,align,rest=s:match("^("..utf8.charpattern..")([<>=^])(.*)$")
    if align then s=rest else
      align=s:match("^[<>=^]")
      if align then s=s:sub(2) end
      fill=" "
    end
    local sign,z,hash,w,sep,prec,fmt=s:match("^([+ %-]?)(z?)(#?)(%d*)([,_]?)(%.?%d*)([eEfFgG%%]?)$")
    if not sign or prec=="." or prec:match("^%.0%d") then invalid() end
    if fmt=="" and (z~="" or prec~="") then invalid() end
    if w:match("^0%d") then
      if align or fmt=="" or w:match("^00%d") then invalid() end
      fill,align="0","="
    end
    local width,p=tonumber(w) or 0,tonumber(prec:sub(2)) or 6
    if width>1000000 or p>100000 then P.fail("OverflowError", "Too many decimal digits in format string") end
    local function group(v)
      if sep=="" then return v end
      return (v:reverse():gsub("(%d%d%d)","%1"..sep):reverse():gsub("^"..sep,""))
    end
    local n,d=I.abs(x.n),x.d
    local digits,tail,zero
    if fmt=="" then
      digits=P.repr(n)
      tail=(d==1 and hash=="") and "" or "/"..group(P.repr(d))
    else
      digits,tail,zero=decimal(n,d,fmt:lower(),p,hash~="")
      if fmt=="G" or fmt=="E" then tail=tail:upper() end
    end
    if I.negative(x.n) and not (zero and z=="z") then sign="-"
    elseif sign=="-" then sign="" end
    local target=width-#sign-#tail
    if align=="=" and fill=="0" and fmt~="" then
      if sep~="" then target=target-(target-1)//4 end
      digits=("0"):rep(target-#digits)..digits
    end
    local body=group(digits)..tail
    local pad=math.max(0,width-#sign-#body)
    if align=="=" then return sign..fill:rep(pad)..body end
    local left=align=="<" and 0 or align=="^" and pad//2 or pad
    return fill:rep(left)..sign..body..fill:rep(pad-left)
  end)
end
