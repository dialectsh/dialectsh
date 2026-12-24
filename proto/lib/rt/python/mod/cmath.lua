-- SPDX-License-Identifier: MIT
-- Python imports cmath for complex arithmetic and mathematical constants.
local lm = require("jqmath")
local f,hypot,atan = lm.f1,lm.f2.hypot,lm.f2.atan2
local inf,pi = math.huge,math.pi
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local C = P.complex
  G.pi,G.e,G.tau,G.inf,G.nan = pi,math.exp(1),2*pi,inf,0/0
  G.infj,G.nanj = C(0.0,inf),C(0.0,G.nan)
  local function convert(v,cls)
    if type(P.payload(v))=="string" then P.fail("TypeError", "must be real number, not str") end
    return H.call(cls or P.builtins.complex,v)
  end
  local function unary(name,fn)
    G[name] = P.native(function(a,k)
      checkPositional(P, a, k, 1)
      local z = convert(a[1])
      return fn(z.real,z.imag)
    end)
  end
  local function rect(r,t) return C(r*f.cos(t),r*f.sin(t)) end
  G.rect = P.native(function(a,k)
    checkPositional(P, a, k, 2)
    return rect(convert(a[1],P.builtins.float),convert(a[2],P.builtins.float))
  end)
  unary("phase",function(x,y) return atan(y,x) end)
  unary("polar",function(x,y) return P.tuple({hypot(x,y),atan(y,x)}) end)
  unary("isfinite",function(x,y) return math.abs(x)<inf and math.abs(y)<inf end)
  unary("isinf",function(x,y) return math.abs(x)==inf or math.abs(y)==inf end)
  unary("isnan",function(x,y) return x~=x or y~=y end)
  local function sign(y) return (y<0 or y==0 and 1/y<0) and -1 or 1 end
  local function sqrt(x,y)
    if x==0 and y==0 then return C(0.0,y) end
    if math.abs(y)==inf then return C(inf,y) end
    local v = math.sqrt(hypot(x,y)/2+math.abs(x)/2)
    if x<0 then return C(math.abs(y)/(2*v),sign(y)*v) end
    return C(v,y/(2*v))
  end
  local function log(x,y)
    if x==0 and y==0 then P.fail("ValueError","math domain error") end
    return C(math.log(hypot(x,y)),atan(y,x))
  end
  unary("sqrt",sqrt)
  unary("exp",function(x,y) return rect(f.exp(x),y) end)
  unary("log10",function(x,y) return P.bin("Div",log(x,y),math.log(10)) end)
  G.log = P.native(function(a,k)
    if #a<1 or #a>2 or #k>0 then P.bad_call(a, k, 1, 2) end
    local z = convert(a[1])
    local result = log(z.real,z.imag)
    if #a==1 then return result end
    local base = convert(a[2])
    return P.bin("Div",result,log(base.real,base.imag))
  end)
  local function sin(x,y) return C(f.sin(x)*f.cosh(y),f.cos(x)*f.sinh(y)) end
  local function cos(x,y) return C(f.cos(x)*f.cosh(y),-f.sin(x)*f.sinh(y)) end
  local function tan(x,y) return P.bin("Div",sin(x,y),cos(x,y)) end
  local function asin(x,y)
    local r = hypot(x+1,y)/2+hypot(x-1,y)/2
    return C(f.asin(x/r),sign(y)*f.acosh(math.max(1,r)))
  end
  local function acos(x,y)
    local a = asin(x,y)
    return C(pi/2-a.real,-a.imag)
  end
  local function tangent_inverse(x,y)
    if x==0 and math.abs(y)==1 then P.fail("ValueError","math domain error") end
    return C(atan(2*x,1-x*x-y*y)/2,math.log(hypot(x,y+1)/hypot(x,y-1))/2)
  end
  for name,fn in pairs({sin=sin,cos=cos,tan=tan,asin=asin,acos=acos,atan=tangent_inverse}) do
    unary(name,fn)
    unary(name.."h",function(x,y)
      if name=="acos" then
        local a = acos(x,y)
        return C(math.abs(a.imag),sign(y)*a.real)
      end
      local a = fn(-y,x)
      if name=="cos" then return a end
      return C(a.imag,-a.real)
    end)
  end
  G.isclose = P.native(function(a,k)
    if #a~=2 then P.bad_call(a, nil, 2, 2) end
    local z,w = convert(a[1]),convert(a[2])
    local opts = {rel_tol=1e-9,abs_tol=0}
    for _,pair in ipairs(k) do
      if not opts[pair[1]] then P.bad_keyword(pair[1]) end
      opts[pair[1]] = convert(pair[2],P.builtins.float)
    end
    if opts.rel_tol<0 or opts.abs_tol<0 then P.fail("ValueError", "tolerances must be non-negative") end
    if z.real==w.real and z.imag==w.imag then return true end
    local r = math.max(hypot(z.real,z.imag),hypot(w.real,w.imag))
    return r<inf and hypot(z.real-w.real,z.imag-w.imag)<=math.max(opts.abs_tol,opts.rel_tol*r)
  end)
end
return M
