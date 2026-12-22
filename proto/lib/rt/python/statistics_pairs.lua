-- SPDX-License-Identifier: MIT
-- Supply weighted means and paired calculations to statistics.
return function(P,G,H,invalid)
  local bind_named=R.need("python/testargs")(P)
  local mathmod=P.import_module("math",0)
  local function sum(x) return H.method(mathmod,"fsum",x) end
  local function dot(x,y) return H.method(mathmod,"sumprod",x,y) end
  G.fmean=P.native(function(a,k)
    local o=bind_named(a,k,"data weights",1)
    local x=H.array(o.data)
    if #x==0 then invalid("fmean requires at least one data point") end
    if o.weights==nil or o.weights==P.none then return sum(P.list(x))/#x end
    local weights=H.array(o.weights)
    if #weights~=#x then invalid("data and weights must be the same length") end
    local w=P.list(weights)
    local total=sum(w)
    if total==0 then invalid("sum of weights must be non-zero") end
    return P.bin("Div",dot(P.list(x),w),total)
  end)
  local function ranks(values)
    local indices,out={},{}
    for i=1,#values do indices[i]=i end
    table.sort(indices,function(i,j) return P.truth(P.compare("Lt",values[i],values[j])) end)
    local i=1
    while i<=#values do
      local j=i
      while j<#values and P.truth(P.eq(values[indices[j+1]],values[indices[i]])) do j=j+1 end
      for pos=i,j do out[indices[pos]]=(i+j)/2 end
      i=j+1
    end
    return out
  end
  local function center(data,ranked,origin)
    local values=H.array(data)
    if ranked then values=ranks(values) end
    local mean=origin and 0.0 or sum(P.list(values))/#values
    local out={}
    for i,x in ipairs(values) do out[i]=H.call(P.builtins.float,x)-mean end
    return P.list(out),mean
  end
  local lm=require("jqmath")
  local function sqrtprod(x,y)
    local product=x*y
    if product<0 then P.fail("ValueError","math domain error") end
    if x==0 or y==0 or product~=product then return math.sqrt(product) end
    if math.abs(x)==math.huge or math.abs(y)==math.huge then return math.sqrt(product) end
    if product==math.huge or product<2.2250738585072014e-308 then
      local a,m=lm.frexp(x)
      local b,n=lm.frexp(y)
      local power=m+n
      if power%2~=0 then a=a*2 end
      return lm.f2.ldexp(sqrtprod(a,b),power//2)
    end
    local root=math.sqrt(product)
    return root+(lm.fma(x,y,-product)-lm.fma(root,root,-product))/(2*root)
  end
  G._sqrtprod=P.native(function(a,k)
    local o=bind_named(a,k,"x y",2)
    return sqrtprod(H.call(P.builtins.float,o.x),H.call(P.builtins.float,o.y))
  end)
  G.LinearRegression=H.method(P.import_module("collections",0),"namedtuple","LinearRegression","slope intercept")
  for name,keys in pairs({correlation="x y method",covariance="x y",linear_regression="x y proportional"}) do
    G[name]=P.native(function(a,k)
      local o=bind_named(a,k,keys,2,2)
      if o.method~=nil and o.method~="linear" and o.method~="ranked" then P.fail("ValueError","Unknown method") end
      local origin=o.proportional~=nil and P.truth(o.proportional)
      local n=P.length(o.x)
      if n~=P.length(o.y) then invalid(name.." requires that both inputs have same number of data points") end
      if n<2 then invalid(name.." requires at least two data points") end
      local x,mx=center(o.x,o.method=="ranked",origin)
      local y,my=center(o.y,o.method=="ranked",origin)
      local xy=dot(x,y)
      if name=="covariance" then return xy/(n-1) end
      local xx=dot(x,x)
      if name=="correlation" then
        local norm=sqrtprod(xx,dot(y,y))
        if norm==0 then invalid("at least one of the inputs is constant") end
        return xy/norm
      end
      if xx==0 then invalid("x is constant") end
      local slope=xy/xx
      return H.call(G.LinearRegression,slope,my-slope*mx)
    end)
  end
end
