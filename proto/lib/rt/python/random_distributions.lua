-- SPDX-License-Identifier: MIT
-- Implement distribution sampling for random.
return function(P,G,method,draw)
  local H=R.need("python/stdlib")(P)
  local function num(x,default)
    if x==nil then x=default end
    if x==nil or type(x)=="string" then P.fail("TypeError") end
    if type(x)=="number" then return x*1.0 end
    return H.call(P.builtins.float,x)
  end
  local tau=2*math.pi
  local magic=math.sqrt(8/math.exp(1))
  G.BPF,G.TWOPI,G.NV_MAGICCONST=53,tau,magic
  G.LOG4,G.SG_MAGICCONST=math.log(4),1+math.log(4.5)
  local function divide(a,b)
    if b==0 then P.fail("ZeroDivisionError","float division by zero") end
    return a/b
  end
  local function exponential(s) return -math.log(1-draw(s)) end
  method("expovariate",{1,lambd=1},function(s,l)
    l=num(l,1)
    if l==0 then P.fail("ZeroDivisionError") end
    return exponential(s)/l
  end)
  method("paretovariate",{1,alpha=1},function(s,a)
    local power=divide(-1,num(a))
    return (1-draw(s))^power
  end)
  method("weibullvariate",{2,alpha=1,beta=2},function(s,a,b)
    a,b=num(a),divide(1,num(b))
    return a*exponential(s)^b
  end)
  method("triangular",{3,low=1,high=2,mode=3},function(s,l,h,m)
    l,h=num(l,0),num(h,1)
    local c=0.5
    if m~=nil and m~=P.none then
      m=num(m)
      if h~=l then c=(m-l)/(h-l) end
    end
    local u=draw(s)
    if u>c then return h+(l-h)*math.sqrt((1-u)*(1-c)) end
    return l+(h-l)*math.sqrt(u*c)
  end)
  -- Ratio of uniforms for a standard normal random variable.
  local function normal(s)
    while true do
      local v=magic*(draw(s)-0.5)
      local u=1-draw(s)
      local x=v/u
      if x*x<=-4*math.log(u) then return x end
    end
  end
  method("normalvariate",{2,mu=1,sigma=2},function(s,m,d)
    m,d=num(m,0),num(d,1)
    return m+d*normal(s)
  end)
  method("lognormvariate",{2,mu=1,sigma=2},function(s,m,d)
    m,d=num(m),num(d)
    return math.exp(m+d*normal(s))
  end)
  method("vonmisesvariate",{2,mu=1,kappa=2},function(s,m,k)
    m,k=num(m),num(k)
    if k<=1e-6 then return tau*draw(s) end
    if k~=k then return k end
    local r=1+math.sqrt(1+4*k*k)
    local b=(r-math.sqrt(2*r))/(2*k)
    if b>=1 or b~=b then return m%tau end
    local a=(1+b*b)/(2*b)
    if a==1 then return m%tau end
    while true do
      local z=math.cos(math.pi*draw(s))
      local f=(1+a*z)/(a+z)
      local c=k*(a-f)
      local u=draw(s)
      if u<c*(2-c) or u<=c*math.exp(1-c) then
        local angle=math.acos(math.max(-1,math.min(1,f)))
        return (m+(draw(s)>0.5 and angle or -angle))%tau
      end
    end
  end)
  -- Marsaglia and Tsang's rejection sampler, boosting small shapes by one.
  local function gamma(s,a)
    if a==1 then return exponential(s) end
    if a<1 then return gamma(s,a+1)*draw(s)^(1/a) end
    if a==math.huge then return a end
    local d=a-1/3
    local c=1/(3*math.sqrt(d))
    while true do
      local x=normal(s)
      local v=(1+c*x)^3
      if v>0 then
        local u=draw(s)
        if u<1-0.0331*x^4 or math.log(u)<x*x/2+d*(1-v+math.log(v)) then return d*v end
      end
    end
  end
  local function positive(a,b)
    a,b=num(a),num(b)
    if not (a>0 and b>0) then P.fail("ValueError","alpha and beta must be > 0.0") end
    return a,b
  end
  method("gammavariate",{2,alpha=1,beta=2},function(s,a,b)
    a,b=positive(a,b)
    return b*gamma(s,a)
  end)
  local function beta(s,a,b)
    local x=gamma(s,a)
    if x==0 then return 0.0 end
    return x/(x+gamma(s,b))
  end
  method("betavariate",{2,alpha=1,beta=2},function(s,a,b)
    a,b=positive(a,b)
    local x=H.method(s,"gammavariate",a,1.0)
    if x==0 then return 0.0 end
    return x/(x+H.method(s,"gammavariate",b,1.0))
  end)
  method("binomialvariate",{2,n=1,p=2},function(s,n,p)
    n,p=P.index(H.optional(n,1)),num(p,0.5)
    if n<0 or not (p>=0 and p<=1) then P.fail("ValueError") end
    local hits=0
    -- Split independent uniforms at their middle order statistic.
    while n>32 and p>0 and p<1 do
      local mid=n//2
      local pivot=beta(s,mid,n-mid+1)
      if p<pivot then
        n,p=mid-1,p/pivot
      else
        hits,n,p=hits+mid,n-mid,(p-pivot)/(1-pivot)
      end
    end
    if p==1 then return hits+n end
    if p==0 then return hits end
    for i=1,n do
      if draw(s)<p then hits=hits+1 end
    end
    return hits
  end)
end
