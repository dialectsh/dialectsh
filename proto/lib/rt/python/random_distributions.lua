-- SPDX-License-Identifier: MIT
-- Implement distribution sampling for random.
-- The C library's functions, as in CPython: Lua's own are correctly rounded here and differ in a last digit at times.
local libm=require("jqmath")
local log,log2,exp,cos,acos,lgamma=libm.f1.log,libm.f1.log2,libm.f1.exp,libm.f1.cos,libm.f1.acos,libm.f1.lgamma
local pow,sqrt,floor=libm.f2.pow,math.sqrt,math.floor
return function(P,G,method,draw)
  local H=R.need("python/stdlib")(P)
  local function num(x,default)
    if x==nil then x=default end
    if x==nil or type(x)=="string" then
      P.fail("TypeError", x==nil and "a required argument is missing" or P.must_be("argument","a real number",x))
    end
    if type(x)=="number" then return x*1.0 end
    return H.call(P.builtins.float,x)
  end
  local tau=2*math.pi
  local magic=sqrt(8/exp(1))
  G.BPF,G.TWOPI,G.NV_MAGICCONST=53,tau,magic
  G.LOG4,G.SG_MAGICCONST=log(4),1+log(4.5)
  local function divide(a,b)
    if b==0 then P.fail("ZeroDivisionError","float division by zero") end
    return a/b
  end
  local function exponential(s) return -log(1-draw(s)) end
  method("expovariate",{1,lambd=1},function(s,l)
    l=num(l,1)
    if l==0 then P.fail("ZeroDivisionError", "float division by zero") end
    return exponential(s)/l
  end)
  method("paretovariate",{1,alpha=1},function(s,a)
    local power=divide(-1,num(a))
    return pow(1-draw(s),power)
  end)
  method("weibullvariate",{2,alpha=1,beta=2},function(s,a,b)
    a,b=num(a),divide(1,num(b))
    return a*pow(exponential(s),b)
  end)
  method("triangular",{3,low=1,high=2,mode=3},function(s,l,h,m)
    l,h=num(l,0),num(h,1)
    local c=0.5
    if m~=nil and m~=P.none then
      m=num(m)
      if h~=l then c=(m-l)/(h-l) end
    end
    local u=draw(s)
    if u>c then return h+(l-h)*sqrt((1-u)*(1-c)) end
    return l+(h-l)*sqrt(u*c)
  end)
  -- Ratio of uniforms for a standard normal random variable.
  local function normal(s)
    while true do
      local v=magic*(draw(s)-0.5)
      local u=1-draw(s)
      local x=v/u
      if x*x<=-4*log(u) then return x end
    end
  end
  method("normalvariate",{2,mu=1,sigma=2},function(s,m,d)
    m,d=num(m,0),num(d,1)
    return m+d*normal(s)
  end)
  method("lognormvariate",{2,mu=1,sigma=2},function(s,m,d)
    m,d=num(m),num(d)
    return exp(m+d*normal(s))
  end)
  -- D. J. Best and N. I. Fisher, "Efficient Simulation of the von Mises Distribution", Applied Statistics 28 (1979),
  -- 152-157. The paper's r is s+sqrt(1+s*s) with s=1/(2k); its c is 1-d with d=z/(r+z), and its f is (1/r+z)/(1+z/r).
  method("vonmisesvariate",{2,mu=1,kappa=2},function(s,m,k)
    m,k=num(m),num(k)
    if k<=1e-6 then return tau*draw(s) end
    if k~=k then return k end
    local half=0.5/k
    local r=half+sqrt(1+half*half)
    local z,d,u
    repeat
      z=cos(math.pi*draw(s))
      d=z/(r+z)
      u=draw(s)
    until u<1-d*d or u<=(1-d)*exp(d)
    local q=1/r
    local angle=acos((q+z)/(1+q*z))
    if draw(s)>0.5 then return (m+angle)%tau end
    return (m-angle)%tau
  end)
  -- Shapes above 1: R. C. H. Cheng, "The Generation of Gamma Variables with Non-integral Shape Parameter", Applied
  -- Statistics 26 (1977), 71-75, algorithm GB. The bounds keep the logarithm and the quotient finite.
  local function gamma_cheng(s,a)
    local root=sqrt(2*a-1)
    local b,c=a-G.LOG4,a+root
    while true do
      local u=draw(s)
      if u>1e-7 and u<0.9999999 then
        local w=1-draw(s)
        local v=log(u/(1-u))/root
        local x=a*exp(v)
        local z=u*u*w
        local r=b+c*v-x
        if r+G.SG_MAGICCONST-4.5*z>=0 or r>=log(z) then return x end
      end
    end
  end
  -- Shapes below 1: J. H. Ahrens and U. Dieter, "Computer Methods for Sampling from Gamma, Beta, Poisson and Binomial
  -- Distributions", Computing 12 (1974), 223-246, algorithm GS.
  local function gamma_ahrens(s,a)
    local e=exp(1)
    local b=(e+a)/e
    while true do
      local p=b*draw(s)
      local x=p<=1 and pow(p,1/a) or -log((b-p)/a)
      local u=draw(s)
      if u<=(p>1 and pow(x,a-1) or exp(-x)) then return x end
    end
  end
  local function gamma(s,a)
    if a==1 then return exponential(s) end
    if a==math.huge then return a end
    return a>1 and gamma_cheng(s,a) or gamma_ahrens(s,a)
  end
  local function positive(a,b)
    a,b=num(a),num(b)
    if not (a>0 and b>0) then P.fail("ValueError","gammavariate: alpha and beta must be > 0.0") end
    return a,b
  end
  method("gammavariate",{2,alpha=1,beta=2},function(s,a,b)
    a,b=positive(a,b)
    return b*gamma(s,a)
  end)
  method("betavariate",{2,alpha=1,beta=2},function(s,a,b)
    a,b=positive(a,b)
    local x=H.method(s,"gammavariate",a,1.0)
    if x==0 then return 0.0 end
    return x/(x+H.method(s,"gammavariate",b,1.0))
  end)
  -- Few hits expected: L. Devroye, "Non-Uniform Random Variate Generation" (1986), X.4, the waiting times between
  -- hits, which are geometric.
  local function binomial_waiting(s,n,p)
    local scale=log2(1-p)
    if scale==0 then return 0 end
    local hits,trials=0,0
    while true do
      local u=draw(s)
      if u>0 then
        trials=trials+floor(log2(u)/scale)+1
        if trials>n then return hits end
        hits=hits+1
      end
    end
  end
  -- Many: W. Hormann, "The Generation of Binomial Random Variates", Journal of Statistical Computation and
  -- Simulation 46 (1993), 101-110, algorithm BTRS.
  local function binomial_rejection(s,n,p)
    local spread=sqrt(n*p*(1-p))
    local b=1.15+2.53*spread
    local a=-0.0873+0.0248*b+0.01*p
    local c=n*p+0.5
    local vr=0.92-4.2/b
    local alpha=(2.83+5.1/b)*spread
    local odds=log(p/(1-p))
    local mode=floor((n+1)*p)
    local h=lgamma(mode+1)+lgamma(n-mode+1)
    while true do
      local u=draw(s)-0.5
      local us=0.5-math.abs(u)
      local k=us>0 and floor((2*a/us+b)*u+c) or -1
      if k>=0 and k<=n then
        local v=draw(s)
        if us>=0.07 and v<=vr then return k end
        v=v*alpha/(a/(us*us)+b)
        if v==0 or log(v)<=h-lgamma(k+1)-lgamma(n-k+1)+(k-mode)*odds then return k end
      end
    end
  end
  local function binomial(s,n,p)
    if n==1 then return draw(s)<p and 1 or 0 end
    if p>0.5 then return n-binomial(s,n,1-p) end
    if n*p<10 then return binomial_waiting(s,n,p) end
    return binomial_rejection(s,n,p)
  end
  method("binomialvariate",{2,n=1,p=2},function(s,n,p)
    n,p=P.index(H.optional(n,1)),num(p,0.5)
    if n<0 then P.fail("ValueError","n must be non-negative") end
    if p==0 then return 0 end
    if p==1 then return n end
    if not (p>0 and p<1) then P.fail("ValueError","p must be in the range 0.0 <= p <= 1.0") end
    return binomial(s,n,p)
  end)
end
