-- SPDX-License-Identifier: MIT
-- Kernel density estimates over a live sequence of observations.
return function(P,G,H,invalid)
  local B,N=P.builtins,P.none
  local bind=R.need("python/testargs")(P)
  local pi,exp,abs=math.pi,math.exp,math.abs
  local erfc=require("jqmath").f1.erfc
  local kernels={}
  local function add(name,pdf,cdf,inverse)
    kernels[name]={pdf=pdf,cdf=cdf,inverse=inverse}
  end
  add("normal",function(x) return exp(-x*x/2)/math.sqrt(2*pi) end,
    function(x) return erfc(-x/math.sqrt(2))/2 end,
    function(p) return H.call(G._normal_dist_inv_cdf,p,0,1) end)
  add("logistic",function(x)
    local t=exp(-abs(x))
    return t/(1+t)^2
  end,function(x) return 1/(1+exp(-x)) end,function(p) return math.log(p/(1-p)) end)
  add("sigmoid",function(x)
    local t=exp(-abs(x))
    return 2*t/(pi*(1+t*t))
  end,function(x) return 2*math.atan(exp(x))/pi end,
    function(p) return math.log(math.tan(pi*p/2)) end)

  local function bounded(name,density,mass)
    local function pdf(x)
      if abs(x)>1 then return 0.0 end
      return density(x)
    end
    local function cdf(x)
      if x<=-1 then return 0.0 end
      if x>=1 then return 1.0 end
      return 0.5+mass(x)
    end
    local function inverse(p)
      if p<=0 then return -1.0 end
      if p>=1 then return 1.0 end
      local lo,hi=-1,1
      for i=1,55 do
        local x=(lo+hi)/2
        if mass(x)<p-0.5 then lo=x else hi=x end
      end
      return hi
    end
    add(name,pdf,cdf,inverse)
  end
  bounded("rectangular",function() return 0.5 end,function(x) return x/2 end)
  bounded("triangular",function(x) return 1-abs(x) end,function(x) return x*(1-abs(x)/2) end)
  bounded("cosine",function(x) return pi/4*math.cos(pi*x/2) end,
    function(x) return math.sin(pi*x/2)/2 end)
  -- Integrate the coefficients of (1-x^2)^k and normalize on [-1,1].
  for k,name in ipairs({"parabolic","quartic","triweight"}) do
    local coeff={1}
    for i=1,k do coeff[i+1]=-coeff[i]*(k+1-i)/i end
    local function integral(x)
      local sum=0
      for i=k+1,1,-1 do sum=sum*x*x+coeff[i]/(2*i-1) end
      return x*sum
    end
    local norm=2*integral(1)
    bounded(name,function(x) return (1-x*x)^k/norm end,function(x) return integral(x)/norm end)
  end
  kernels.gauss,kernels.uniform=kernels.normal,kernels.rectangular
  kernels.epanechnikov,kernels.biweight=kernels.parabolic,kernels.quartic

  G._kernel_invcdfs=P.dict()
  for name,kernel in pairs(kernels) do
    P.set(G._kernel_invcdfs,name,P.native(function(a,k)
      local p=bind(a,k,"p",1).p
      return kernel.inverse(H.call(B.float,p))
    end))
  end
  local function generated(name,params,description,fn)
    local globals,builtins=P.dict(),P.default_builtins()
    P.set(globals,"__name__","statistics")
    local env,context=P.function_context(globals,builtins)
    local code=P.code(name,1,{},{},params,context,name)
    local func=P.fn(params,#params,0,{},function(locals) return {value=fn(locals.x)} end,code)
    func.module,func.doc="statistics",description
    P.record_body(func,env,context,{})
    return func
  end
  local function number(value)
    if not P.ints.isint(P.payload(value)) and math.type(P.payload(value))~="float" and type(value)~="boolean" then
      P.fail("TypeError","expected a real number")
    end
    return H.call(B.float,value)
  end
  local function options(a,k,flag)
    local o=bind(a,k,"data h kernel "..flag,2,3)
    if H.call(B.len,o.data)==0 then invalid("Empty data sequence") end
    number(P.get(o.data,0))
    local h=number(o.h)
    if h<=0 then invalid("Bandwidth h must be positive") end
    local name=H.optional(o.kernel,"normal")
    if not kernels[name] then invalid("Unknown kernel: "..P.repr(name)) end
    return o,h,kernels[name],name.." kernel with bandwidth "..P.repr(o.h)
  end
  G.kde=P.native(function(a,k)
    local o,h,kernel,doc=options(a,k,"cumulative")
    local cumulative=P.truth(H.optional(o.cumulative,false))
    local evaluate=cumulative and kernel.cdf or kernel.pdf
    return generated(cumulative and "cdf" or "pdf",{"x"},doc,function(value)
      local x=number(value)
      local total,n,err=0.0,0,0.0
      for item in P.iter(o.data) do
        local term=evaluate((x-number(item))/h)-err
        local sum=total+term
        err,total,n=(sum-total)-term,sum,n+1
      end
      if n==0 then P.fail("ZeroDivisionError","division by zero") end
      return total/(cumulative and n or n*h)
    end)
  end)
  G.kde_random=P.native(function(a,k)
    local o,h,kernel,doc=options(a,k,"seed")
    local rng=H.method(P.import_module("random",0),"Random",H.optional(o.seed,N))
    return generated("rand",{},doc,function()
      local sample=number(H.method(rng,"choice",o.data))
      return sample+h*kernel.inverse(H.method(rng,"random"))
    end)
  end)
end
