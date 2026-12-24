-- SPDX-License-Identifier: MIT
-- Implement the NormalDist API for statistics.
return function(P,G,H,invalid)
  local B,call=P.builtins,H.call
  local ns={__module__="statistics",__slots__=P.tuple({"_mu","_sigma"})}
  local D=P.class("NormalDist",{},ns)
  G.NormalDist=D
  local function num(v)
    if type(v)=="string" then P.fail("TypeError", P.must_be("argument","a real number",v)) end
    return call(B.float,v)
  end
  ns.__init__=P.native_method(function(a,k)
    local o=H.bind(a,k,{"self","mu","sigma"})
    local mu,s=num(H.optional(o.mu,0)),num(H.optional(o.sigma,1))
    if s<0 then invalid("sigma must be non-negative") end
    o.self.attrs._mu,o.self.attrs._sigma=mu,s
    return P.none
  end)
  local function method(name,arg,f)
    ns[name]=P.native_method(function(a,k)
      local o=H.bind(a,k,{"self",arg})
      if arg and o[arg]==nil then P.missing_arguments(o,{"self",arg},2) end
      local x=o.self
      return f(x.attrs._mu,x.attrs._sigma,o[arg],P.typeof(x))
    end)
  end
  for _,key in ipairs({"mean","median","mode","stdev","variance"}) do
    ns[key]=call(B.property,P.native(function(a)
      local x=a[1].attrs
      if key=="variance" then return x._sigma^2 end
      return key=="stdev" and x._sigma or x._mu
    end))
  end
  ns.from_samples=call(B.classmethod,P.native(function(a,k)
    local o=H.bind(a,k,{"cls","data"})
    if o.data==nil then P.missing_arguments(o, {"data"}, 1) end
    local data=P.list(H.array(o.data))
    return call(o.cls,call(G.fmean,data),call(G.stdev,data))
  end))
  local erfc=require("jqmath").f1.erfc
  local function z(m,s,x)
    if s==0 then invalid("sigma must be non-zero") end
    return (num(x)-m)/s
  end
  local function cdf(m,s,x) return erfc(-z(m,s,x)/math.sqrt(2))/2 end
  method("cdf","x",cdf)
  method("zscore","x",z)
  method("pdf","x",function(m,s,x)
    return math.exp(-0.5*z(m,s,x)^2)/(math.sqrt(2*math.pi)*s)
  end)
  local function inverse(m,s,p)
    p=num(p)
    if not (p>0 and p<1) then invalid("p must be in the range 0.0 < p < 1.0") end
    if p==0.5 then return m end
    local target=2*math.min(p,1-p)
    local lo,hi=0,40
    for i=1,64 do
      local mid=(lo+hi)/2
      if erfc(mid/math.sqrt(2))>target then lo=mid else hi=mid end
    end
    return m+s*(p<0.5 and -hi or hi)
  end
  method("inv_cdf","p",inverse)
  G._normal_dist_inv_cdf=P.native(function(a,k)
    if #k~=0 or #a~=3 then P.bad_call(a, k, 3, 3) end
    return inverse(num(a[2]),num(a[3]),a[1])
  end)
  G._normal_dist_inv_cdf.function_module="statistics"
  ns.quantiles=P.native_method(function(a,k)
    local o=H.bind(a,k,{"self","n"})
    local n,x,out=P.index(H.optional(o.n,4)),o.self.attrs,{}
    for i=1,n-1 do out[i]=inverse(x._mu,x._sigma,i/n) end
    return P.list(out)
  end)
  method("__repr__",nil,function(m,s,_,cls)
    return cls.name.."(mu="..P.repr(m)..", sigma="..P.repr(s)..")"
  end)
  method("__eq__","other",function(m,s,y)
    if not P.isinstance(y,D) then return B.NotImplemented end
    return m==y.attrs._mu and s==y.attrs._sigma
  end)
  method("__hash__",nil,function(m,s) return call(B.hash,P.tuple({m,s})) end)
  method("__reduce__",nil,function(m,s,_,cls) return P.tuple({cls,P.tuple({m,s})}) end)
  method("__pos__",nil,function(m,s,_,cls) return call(cls,m,s) end)
  method("__neg__",nil,function(m,s,_,cls) return call(cls,-m,s) end)
  for _,op in ipairs({"add","sub","rsub","mul","truediv"}) do
    method("__"..op.."__","other",function(m,s,y,cls)
      if P.isinstance(y,D) then
        if op~="add" and op~="sub" then return B.NotImplemented end
        s=math.sqrt(s*s+y.attrs._sigma^2)
        y=y.attrs._mu
      else
        y=num(y)
      end
      if op=="add" then return call(cls,m+y,s) end
      if op=="sub" then return call(cls,m-y,s) end
      if op=="rsub" then return call(cls,y-m,s) end
      if op=="mul" then return call(cls,m*y,s*math.abs(y)) end
      if y==0 then P.fail("ZeroDivisionError","float division by zero") end
      return call(cls,m/y,s/math.abs(y))
    end)
  end
  ns.__radd__,ns.__rmul__=ns.__add__,ns.__mul__
  method("overlap","other",function(m,s,y)
    if not P.isinstance(y,D) then P.fail("TypeError", "Expected another NormalDist instance") end
    local b,t=y.attrs._mu,y.attrs._sigma
    if s>t then m,b,s,t=b,m,t,s end
    if s==0 then invalid("overlap() not defined when sigma is zero") end
    if s==t then return erfc(math.abs(b-m)/(2*s*math.sqrt(2))) end
    -- Integrate the smaller density on each side of the two intersections.
    local d,v=b-m,(t-s)*(t+s)
    local center=m-d*s*s/v
    local radius=s*t*math.sqrt(d*d+2*v*math.log(t/s))/v
    local function gap(x) return cdf(m,s,x)-cdf(b,t,x) end
    return 1+gap(center-radius)-gap(center+radius)
  end)
  ns.samples=P.native_method(function(a,k)
    local o=H.bind(a,k,{"self","n"},{seed=true})
    if o.n==nil then P.missing_arguments(o, {"n"}, 1) end
    local n,x,out=P.index(o.n),o.self.attrs,{}
    local rng=P.import_module("random",0)
    if o.seed~=nil and o.seed~=P.none then rng=call(P.attr(rng,"Random"),o.seed) end
    local random=P.attr(rng,"random")
    for i=1,n do out[i]=inverse(x._mu,x._sigma,call(random)) end
    return P.list(out)
  end)
end
