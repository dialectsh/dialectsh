-- SPDX-License-Identifier: MIT
-- Python imports statistics for summary statistics and quantiles.
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N = P.builtins,P.none
  local E = P.class("StatisticsError",{B.ValueError},{__module__="statistics"})
  G.StatisticsError = E
  G.__all__=P.list({"NormalDist","StatisticsError","correlation","covariance","fmean","geometric_mean",
    "harmonic_mean","kde","kde_random","linear_regression","mean","median","median_grouped","median_high",
    "median_low","mode","multimode","pstdev","pvariance","quantiles","stdev","variance"})
  local function invalid(msg) raiseConstructed(P,H,E,msg) end
  R.need("python/statistics_means")(P,G,H,invalid)
  local decimal_root=R.need("python/statistics_roots")(P,G,H)
  local coerce,convert,finite=R.need("python/statistics_sum")(P,G,H,invalid)
  R.need("python/statistics_pairs")(P,G,H,invalid)
  R.need("python/normaldist")(P,G,H,invalid)
  R.need("python/statistics_kde")(P,G,H,invalid)
  local function sorted(seq) return H.call(B.sorted,seq).data end
  local function interpolate(x,y,i,n)
    return P.bin("Div",P.bin("Add",P.bin("Mult",x,n-i),P.bin("Mult",y,i)),n)
  end
  for _,name in ipairs({"median","median_low","median_high"}) do
    G[name] = P.native(function(a)
      local d = sorted(a[1])
      if #d == 0 then invalid("no median for empty data") end
      local mid = (#d+1)//2
      if #d%2 == 1 or name == "median_low" then return d[mid] end
      if name == "median_high" then return d[mid+1] end
      return interpolate(d[mid],d[mid+1],1,2)
    end)
  end
  for _,name in ipairs({"mode","multimode"}) do
    G[name] = P.native(function(a)
      local counts,top,res = P.dict(),0,{}
      for x in P.iter(a[1]) do
        local n = (P.lookup(counts,x) or 0)+1
        P.set(counts,x,n)
        top = math.max(top,n)
      end
      for x in P.iter(counts) do
        if P.get(counts,x) == top then res[#res+1] = x end
      end
      if name == "multimode" then return P.list(res) end
      if #res == 0 then invalid("no mode for empty data") end
      return res[1]
    end)
  end
  G.quantiles = P.native(function(a,k)
    local opts=R.need("python/testargs")(P)(a,k,"data n method",1,1)
    local n,method = P.index(H.optional(opts.n,4)),H.optional(opts.method,"exclusive")
    if n < 1 then invalid("n must be at least 1") end
    local d,out = sorted(opts.data),{}
    if #d == 0 then invalid("must have at least one data point") end
    if method ~= "exclusive" and method ~= "inclusive" then P.fail("ValueError","Unknown method: "..P.repr(method)) end
    for i=1,n-1 do
      if #d == 1 then out[i] = d[1]
      else
        local pos = method == "inclusive" and n+i*(#d-1) or i*(#d+1)
        local j = math.max(1,math.min(#d-1,pos//n))
        out[i] = interpolate(d[j],d[j+1],pos-j*n,n)
      end
    end
    return P.list(out)
  end)
  for _,name in ipairs({"variance","pvariance","stdev","pstdev"}) do
    G[name] = P.native(function(a,k)
      local minimum = name:sub(1,1)=="p" and 1 or 2
      local center = minimum==1 and "mu" or "xbar"
      local opts = R.need("python/testargs")(P)(a,k,"data "..center,1)
      local data = H.array(opts.data)
      if #data < minimum then
        invalid(name.." requires at least "..(minimum==1 and "one data point" or "two data points"))
      end
      local F = P.attr(P.import_module("fractions",0),"Fraction")
      local total,cls = 0,B.int
      for i,x in ipairs(data) do
        cls=coerce(cls,P.typeof(x))
        if name:find("stdev") and not finite(x) then P.fail("ValueError","non-finite data") end
        data[i] = H.call(F,x)
        total = P.bin("Add",total,data[i])
      end
      local result = P.bin("Div",total,#data)
      local avg=opts[center]
      if avg==nil or avg==N then
        avg=result
      else
        cls=coerce(cls,P.typeof(avg))
        avg=H.call(F,avg)
      end
      local squares = 0
      for _,x in ipairs(data) do
        local delta = P.bin("Sub",x,avg)
        squares = P.bin("Add",squares,P.bin("Mult",delta,delta))
      end
      result = P.bin("Div",squares,#data-minimum+1)
      if not name:find("stdev") then return convert(result,cls) end
      if cls==P.attr(P.import_module("decimal",0),"Decimal") then
        return decimal_root(result.n,result.d)
      end
      return math.sqrt(H.call(B.float,result))
    end)
  end
end
return M
