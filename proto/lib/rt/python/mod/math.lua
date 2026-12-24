-- SPDX-License-Identifier: MIT
-- Python imports math for numeric functions and domain and range errors.
local M = {}
local lm=require("jqmath")
local abs,inf=math.abs,math.huge
local function finite(x) return abs(x)<inf end
function M.init(P, G)
  local I,N,fail=P.ints,P.none,P.fail
  G.pi,G.tau,G.e,G.inf,G.nan=math.pi,2*math.pi,math.exp(1),inf,math.abs(0/0)
  local function index(x)
    if not I.isint(P.payload(x)) and type(x)~="boolean" and not P.special(x,"__index__") then
      fail("TypeError","'"..P.typeof(x).name.."' object cannot be interpreted as an integer")
    end
    return P.wide_index(x)
  end
  local function num(x)
    if type(x)=="number" then return x*1.0 end
    if type(x)=="boolean" then return x and 1.0 or 0.0 end
    if not I.isint(P.payload(x)) and not P.special(x,"__float__") and not P.special(x,"__index__") then
      fail("TypeError","must be real number, not "..P.typeof(x).name)
    end
    return P.call(P.builtins.float,{x},{})
  end
  local function def(name,n,f,max)
    G[name]=P.native(function(a,k)
      if #k>0 then fail("TypeError","math."..name.."() takes no keyword arguments") end
      if #a<n or #a>(max or n) then
        if n==1 and (not max or max==1) then
          fail("TypeError","math."..name.."() takes exactly one argument ("..#a.." given)")
        end
        local count=tostring(n)
        if max and max~=n then count=#a<n and "at least "..n or "at most "..max end
        local suffix=count=="at least 1" and " argument" or " arguments"
        fail("TypeError",name.." expected "..count..suffix..", got "..#a)
      end
      return f(table.unpack(a))
    end)
  end
  local function domain() fail("ValueError","math domain error") end
  local function overflow() fail("OverflowError","math range error") end
  local function checked(v,x,y)
    if v~=v and x==x and y==y then domain() end
    if abs(v)==inf and finite(x) and (not y or finite(y)) then overflow() end
    return v
  end
  local names="acos acosh asin asinh atan atanh cbrt cos cosh erf erfc exp exp2 expm1 fabs gamma lgamma log1p sin sinh sqrt tan tanh"
  for name in names:gmatch("%w+") do
    local f=lm.f1[name=="gamma" and "tgamma" or name]
    def(name,1,function(x)
      x=num(x)
      if name=="log1p" and x<=-1 or name=="atanh" and abs(x)>=1 then domain() end
      if (name=="gamma" or name=="lgamma") and x<=0 and finite(x) and math.floor(x)==x then domain() end
      return checked(f(x),x)
    end)
  end
  for _,name in ipairs({"atan2","copysign","fmod","remainder","pow","ldexp"}) do
    def(name,2,function(x,y)
      x=num(x)
      if name=="ldexp" then
        if not I.isint(P.payload(y)) and type(y)~="boolean" then fail("TypeError","Expected an int as second argument to ldexp.") end
        y=math.max(-10000,math.min(10000,P.clip_index(index(y))))
      else y=num(y) end
      if name=="pow" and x==0 and y<0 and finite(y) then domain() end
      return checked(lm.f2[name](x,y),x,y)
    end)
  end
  def("fma",3,function(x,y,z)
    x,y,z=num(x),num(y),num(z)
    local v=lm.fma(x,y,z)
    if v~=v and x==x and y==y and z==z then fail("ValueError","invalid operation in fma") end
    if abs(v)==inf and finite(x) and finite(y) and finite(z) then fail("OverflowError","overflow in fma") end
    return v
  end)
  for _,name in ipairs({"floor","ceil","trunc"}) do
    def(name,1,function(x)
      if I.isint(x) then return x end
      local f=P.special(x,"__"..name.."__")
      if f then return P.call(f,{},{}) end
      if name=="trunc" and type(x)~="number" and type(x)~="boolean" then
        fail("TypeError","type "..P.typeof(x).name.." doesn't define __trunc__ method")
      end
      return I.trunc(lm.f1[name](num(x)))
    end)
  end
  for _,name in ipairs({"log","log10","log2"}) do
    local f=lm.f1[name]
    local function log(x)
      if I.isint(x) and I.bit_length(x)>1023 then
        if I.negative(x) then domain() end
        local n=I.bit_length(x)
        return f(I.ratio(x,I.shift(1,n,true)))+n*f(2)
      end
      x=num(x)
      if x<=0 then domain() end
      return f(x)
    end
    def(name,1,function(x,b)
      local r=log(x)
      if b==nil then return r end
      local d=log(b)
      if d==0 then fail("ZeroDivisionError","float division by zero") end
      return r/d
    end,name=="log" and 2 or 1)
  end
  def("isfinite",1,function(x) return finite(num(x)) end)
  def("isinf",1,function(x) return abs(num(x))==inf end)
  def("isnan",1,function(x)
    x=num(x)
    return x~=x
  end)
  def("degrees",1,function(x) return num(x)*(180/math.pi) end)
  def("radians",1,function(x) return num(x)*(math.pi/180) end)
  def("frexp",1,function(x)
    local m,e=lm.frexp(num(x))
    return P.tuple({m,math.tointeger(e)})
  end)
  def("modf",1,function(x) return P.tuple({lm.modf(num(x))}) end)
  def("ulp",1,function(x)
    x=abs(num(x))
    if x==inf then return x end
    local y=lm.f2.nextafter(x,inf)
    if y==inf then return x-lm.f2.nextafter(x,0) end
    return y-x
  end)
  G.nextafter=P.native(function(a,k)
    if #a~=2 then fail("TypeError","nextafter() takes exactly 2 positional arguments ("..#a.." given)") end
    local x,y=num(a[1]),num(a[2])
    if #k==0 then return lm.f2.nextafter(x,y) end
    if #k~=1 or k[1][1]~="steps" then P.bad_keyword(k[1][1]~="steps" and k[1][1] or k[2][1]) end
    local n=index(k[1][2])
    if I.negative(n) then fail("ValueError","steps must be a non-negative integer") end
    if n==0 then return x end
    if x~=x or y~=y or x==y then return lm.f2.nextafter(x,y) end
    local function bits(v) return (string.unpack("i8",string.pack("d",abs(v)))) end
    local u,v=bits(x),bits(y)
    local sign=x
    if lm.f2.copysign(1,x)~=lm.f2.copysign(1,y) then
      if I.cmp(n,u)>0 then
        n=I.sub(n,u)
        u,sign=0,y
      else v=0 end
    end
    local d=math.min(abs(v-u),P.clip_index(n))
    return lm.f2.copysign(string.unpack("d",string.pack("i8",u+(u<v and d or -d))),sign)
  end)
  G.isclose=P.native(function(a,k)
    if #a>2 then fail("TypeError","isclose() takes exactly 2 positional arguments ("..#a.." given)") end
    local opt={rel_tol=1e-9,abs_tol=0}
    for _,p in ipairs(k) do
      if p[1]=="a" or p[1]=="b" then
        local i=p[1]=="a" and 1 or 2
        if a[i]~=nil then P.bad_keyword(p[1],true) end
        a[i]=p[2]
      elseif opt[p[1]] then opt[p[1]]=num(p[2])
      else P.bad_keyword(p[1]) end
    end
    if a[1]==nil then fail("TypeError","isclose() missing required argument 'a' (pos 1)") end
    if a[2]==nil then fail("TypeError","isclose() missing required argument 'b' (pos 2)") end
    local r,t=opt.rel_tol,opt.abs_tol
    if r<0 or t<0 then fail("ValueError","tolerances must be non-negative") end
    local x,y=num(a[1]),num(a[2])
    return x==y or finite(x) and finite(y) and abs(x-y)<=math.max(t,r*abs(x),r*abs(y))
  end)
  local function gcd(a,b)
    while b~=0 do a,b=b,I.mod(a,b) end
    return a
  end
  for _,name in ipairs({"gcd","lcm"}) do
    G[name]=P.native(function(a,k)
      if #k>0 then fail("TypeError","math."..name.."() takes no keyword arguments") end
      local x=name=="gcd" and 0 or 1
      for _,v in ipairs(a) do
        local y=I.abs(index(v))
        if name=="gcd" then x=gcd(x,y)
        elseif x~=0 then x=I.mul(I.divmod(x,gcd(x,y)),y) end
      end
      return x
    end)
  end
  def("isqrt",1,function(x)
    x=index(x)
    if I.negative(x) then fail("ValueError","isqrt() argument must be nonnegative") end
    if x==0 then return 0 end
    local r=I.shift(1,(I.bit_length(x)+1)//2,true)
    while true do
      local s=I.shift(I.add(r,I.divmod(x,r)),1,false)
      if I.cmp(s,r)>=0 then return r end
      r=s
    end
  end)
  for _,name in ipairs({"factorial","comb","perm"}) do
    def(name,name=="comb" and 2 or 1,function(n,k)
      n=index(n)
      local factorial=k==nil or k==N and name=="perm"
      if factorial then k=n else k=index(k) end
      if I.negative(n) then
        fail("ValueError",factorial and "factorial() not defined for negative values" or "n must be a non-negative integer")
      end
      if I.negative(k) then fail("ValueError","k must be a non-negative integer") end
      if I.cmp(k,n)>0 then return 0 end
      if name=="comb" and I.cmp(I.sub(n,k),k)<0 then k=I.sub(n,k) end
      local r=1
      for i=1,P.index(k) do
        r=I.mul(r,I.sub(n,i-1))
        if name=="comb" then r=I.divmod(r,i) end
      end
      return r
    end,name=="factorial" and 1 or 2)
  end
  G.prod=P.native(function(a,k)
    if #a~=1 then fail("TypeError","prod() takes exactly 1 positional argument ("..#a.." given)") end
    local r=1
    if #k>0 then
      if #k~=1 or k[1][1]~="start" then P.bad_keyword(k[1][1]~="start" and k[1][1] or k[2][1]) end
      r=k[1][2]
    end
    for v in P.iter(a[1]) do r=P.bin("Mult",r,v) end
    return r
  end)
  -- Represent every finite double as an integer multiple of the smallest subnormal.
  local unit=I.shift(1,1074,true)
  local function scaled(x)
    local m,e=lm.frexp(x)
    return I.shift(I.trunc(m*2^53),abs(e+1021),e>=-1021)
  end
  local limit=I.sub(I.shift(1,2098,true),I.shift(1,2044,true))
  def("fsum",1,function(seq)
    local sum,special,pos,neg=0,0.0,false,false
    for v in P.iter(seq) do
      local x=num(v)
      if finite(x) then
        sum=I.add(sum,scaled(x))
        if I.cmp(I.abs(sum),limit)>=0 then fail("OverflowError","intermediate overflow in fsum") end
      else
        pos,neg=pos or x==inf,neg or x==-inf
        special=special+x
      end
    end
    if pos and neg then fail("ValueError","-inf + inf in fsum") end
    if special~=0 then return special end
    return I.ratio(sum,unit)
  end)
  local function norm(a)
    local scale=0.0
    local nan=false
    for i,x in ipairs(a) do
      x=abs(num(x))
      if x~=x then nan=true end
      scale=math.max(scale,x)
      a[i]=x
    end
    if scale==inf then return scale end
    if nan then return G.nan end
    if scale==0 then return scale end
    local _,e=lm.frexp(scale)
    local sum,err=0.0,0.0
    for _,x in ipairs(a) do
      local t=lm.f2.ldexp(x,-e)
      local s=t*t
      local nextsum=sum+s
      local large,small=math.max(sum,s),math.min(sum,s)
      err=err+lm.fma(t,t,-s)+((large-nextsum)+small)
      sum=nextsum
    end
    local r=math.sqrt(sum)
    return lm.f2.ldexp(r+(lm.fma(-r,r,sum)+err)/(2*r),e)
  end
  G.hypot=P.native(function(a,k)
    if #k>0 then fail("TypeError","math.hypot() takes no keyword arguments") end
    return norm(a)
  end)
  local function pairs_of(x,y,dist)
    local a,b=P.iter(x),P.iter(y)
    local out={}
    while true do
      local u,v=a(),b()
      if u==nil and v==nil then break end
      if u==nil or v==nil then
        fail("ValueError",dist and "both points must have the same number of dimensions" or "Inputs are not the same length")
      end
      if dist then out[#out+1]=num(u)-num(v)
      else
        local product=P.bin("Mult",u,v)
        out[#out+1]=product
        if type(u)=="number" and type(v)=="number" and math.type(product)=="float" and finite(product) then
          local residual=lm.fma(u,v,-product)
          if residual~=0 then out[#out+1]=residual end
        end
      end
    end
    if dist then return norm(out) end
    return P.call(P.builtins.sum,{P.list(out)},{})
  end
  def("dist",2,function(x,y) return pairs_of(x,y,true) end)
  def("sumprod",2,pairs_of)
end
return M
