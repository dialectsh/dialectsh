-- SPDX-License-Identifier: MIT
-- Supply mathematical operations to decimal_ops.lua.
return function(P,G,D,unary,binary,divide)
  local I,H=P.ints,D.H
  local make,num,str,zeros,adj,zero,invalid,inf=D.make,D.num,D.str,D.zeros,D.adj,D.zero,D.invalid,D.inf
  local finish,nan,propagate=D.finish,D.nan,D.propagate
  local even=G.ROUND_HALF_EVEN
  local one=make(1,"1")
  unary("sqrt",function(c,x)
    if nan(x) then return propagate(c,x) end
    local ideal=x.e//2
    if zero(x) then return finish(c,make(x.s,"0",ideal)) end
    if x.s<0 then return invalid(c) end
    if x.k then return x end
    local e=math.min(ideal,adj(x)//2-c.prec-1)
    local n=num(x.d..zeros(x.e-2*e))
    local q=H.method(P.import_module("math",0),"isqrt",n)
    local d=str(q)
    local lost=I.cmp(I.mul(q,q),n)~=0
    if not lost then
      local count=math.min(ideal-e,#d-#(d:match("^(.*[^0])") or ""))
      d,e=d:sub(1,#d-count),e+count
    end
    return finish(c,make(1,d,e),lost,even)
  end)

  -- Fixed point, with one common scale. Reduce logarithms to [1,2]
  -- so the odd series for 2 atanh((x-1)/(x+1)) contracts by at least 9.
  local add,sub,mul,div=I.add,I.sub,I.mul,I.divmod
  local cache={}
  local function workspace(n)
    if cache.n==n then return cache end
    local unit=I.pow(10,n)
    local function times(a,b) return (div(mul(a,b),unit)) end
    local function ratio(a,b) return (div(mul(a,unit),b)) end
    local function series(a,b)
      local t=ratio(sub(a,b),add(a,b))
      local square=times(t,t)
      local sum,i=t,3
      while t~=0 do
        t=times(t,square)
        sum=add(sum,div(t,i))
        i=i+2
      end
      return mul(sum,2)
    end
    local two=series(2,1)
    local ten=add(mul(two,3),series(5,4))
    local function log(x)
      local a,b=num(x.d),I.pow(10,#x.d-1)
      local k=0
      while I.cmp(a,mul(b,2))>=0 do
        b,k=mul(b,2),k+1
      end
      return add(add(mul(adj(x),ten),mul(k,two)),series(a,b))
    end
    local function scale(a,x)
      if adj(x)<-n-32 then return 0 end
      local z=mul(a,mul(x.s,num(x.d)))
      if x.e>=0 then return mul(z,I.pow(10,x.e)) end
      return (div(z,I.pow(10,-x.e)))
    end
    local function exp(a)
      local e,r=div(a,ten)
      if I.cmp(e,G.MAX_EMAX)>0 then return make(1,"1",G.MAX_EMAX+1) end
      if I.cmp(e,G.MIN_ETINY)<0 then return make(1,"1",G.MIN_ETINY-1) end
      local sum,t,i=unit,unit,1
      while t~=0 do
        t=div(times(t,r),i)
        sum,i=add(sum,t),i+1
      end
      return make(1,str(sum),e-n)
    end
    cache={n=n,log=log,scale=scale,exp=exp,unit=unit,ten=ten,ratio=ratio}
    return cache
  end
  local function extreme(c,sign,s,mode)
    local e=sign>0 and c.Emax+1 or c.Emin-c.prec-2
    return finish(c,make(s,"1",e),true,mode)
  end
  local function transcend(c,name,x,y,s)
    local mode=y and c.rounding or even
    local extra=0
    if name~="exp" and (adj(x)==0 or adj(x)==-1) then
      extra=#(x.d:match("^10*") or x.d:match("^9*"))
    end
    if name=="exp" and adj(x)>19 then return extreme(c,x.s,1,mode) end
    if y and adj(y)>extra+22 and D.magnitude(x,one)~=0 then
      return extreme(c,D.magnitude(x,one)*y.s,s,mode)
    end
    -- Allow for cancellation near one and for the multiple of ln(10)
    -- removed in exp. Recompute near a half-way rounding boundary.
    local n=c.prec+extra+30
    while true do
      D.check(n<4300,"OverflowError","the precision is too large")
      local w=workspace(n)
      local z
      if name=="exp" then z=w.exp(w.scale(w.unit,x))
      elseif y then
        local l=w.log(x)
        local exponent=w.scale(l,y)
        -- Preserve the side of one when a tiny negative exponent vanishes.
        if exponent==0 and D.magnitude(x,one)*y.s<0 then
          z=make(1,("9"):rep(n),-n)
        else
          z=w.exp(exponent)
        end
        z.s=s
      else
        local l=w.log(x)
        if name=="log10" then l=w.ratio(l,w.ten) end
        z=make(I.negative(l) and -1 or 1,str(l),-n)
      end
      if adj(z)>c.Emax or adj(z)<c.Emin-c.prec-1 then return finish(c,z,true,mode) end
      local retained=math.min(c.prec,adj(z)-c.Emin+c.prec)
      local tail=z.d:sub(math.max(0,retained)+1)
      local guard=tail:sub(1,math.max(1,#tail//2))
      if retained>=0 and not y and (guard:match("^50*$") or guard:match("^49*$")) then
        n=n+math.max(24,#tail//2)
      else
        return finish(c,z,true,mode)
      end
    end
  end
  for _,name in ipairs({"ln","log10","exp"}) do
    unary(name,function(c,x)
      if nan(x) then return propagate(c,x) end
      if name=="exp" then
        if x.k then return x.s>0 and x or make(1,"0") end
        if zero(x) then return one end
      else
        if zero(x) then return inf(-1) end
        if x.s<0 then return invalid(c) end
        if x.k then return x end
        if name=="log10" and x.d:match("^10*$") then return finish(c,D.integer(adj(x)),false,even) end
        if D.compare(x,one)==0 then return make(1,"0") end
      end
      return transcend(c,name,x)
    end)
  end
  local function integral(x)
    return not x.k and (zero(x) or x.e>=0 or adj(x)>=0 and not x.d:find("[1-9]",adj(x)+2))
  end
  local function power(c,x,y,mod)
    if mod~=nil and mod~=P.none then
      local z=D.coerce(mod)
      D.check(z,"TypeError","conversion from "..P.type_name(mod).." to Decimal is not supported")
      if nan(x) or nan(y) or nan(z) then
        -- A signalling NaN in any of the three operands wins over quiet ones.
        for _,v in ipairs({x,y,z}) do
          if v.k=="N" then return propagate(c,v) end
        end
        return propagate(c,x,y) or propagate(c,z)
      end
      if not integral(x) or not integral(y) or not integral(z) or zero(z) or y.s<0 and not zero(y)
          or zero(x) and zero(y) or adj(z)>=c.prec then return invalid(c) end
      local function int(v) return H.call(D.ns.__int__,v) end
      local modulus=I.abs(int(z))
      local base=0
      if not zero(x) then
        if x.e>0 then
          base=I.mod(I.mul(num(x.d),I.powmod(10,x.e,modulus)),modulus)
        else
          base=I.abs(int(x))
        end
      end
      local n=0
      if not zero(y) then
        n=y.e>0 and I.mul(num(y.d),I.pow(10,y.e)) or int(y)
      end
      local sign=I.mod(n,2)==1 and x.s or 1
      return make(sign,str(I.powmod(base,n,modulus)))
    end
    if nan(x) or nan(y) then return propagate(c,x,y) end
    if zero(y) then
      if zero(x) then return invalid(c) end
      return one
    end
    local whole=integral(y)
    local odd=whole and y.e<=0 and y.d:byte(adj(y)+1)%2==1
    local s=odd and x.s or 1
    if zero(x) then return y.s<0 and inf(s) or make(s,"0") end
    if x.s<0 and not whole then return invalid(c) end
    if x.k then return y.s>0 and inf(s) or make(s,"0") end
    local r=D.magnitude(x,one)
    if y.k and r~=0 then return r*y.s>0 and inf(1) or make(1,"0") end
    if r==0 and not whole then
      local d="1"..zeros(c.prec-1)
      D.signal(c,{"Inexact","Rounded"})
      return make(1,d,1-c.prec)
    end
    if whole then
      if D.compare(y,one)==0 then return finish(c,x) end
      local n=adj(y)<9 and math.abs(H.call(D.ns.__int__,y)) or math.huge
      if r==0 then
        local count=y.s<0 and 0 or x.e==0 and 0 or math.min(c.prec,-x.e*n)
        return finish(c,make(s,"1"..zeros(count),-count))
      end
      -- Powers of ten only move the decimal point. Preserve as many
      -- trailing coefficient zeros as the preferred exponent allows.
      if n*#x.d>4200 and x.d:match("^10*$") then
        if adj(y)>19 then return extreme(c,r*y.s,s,c.rounding) end
        local exponent=I.mul(adj(x),H.call(D.ns.__int__,y))
        if I.cmp(exponent,c.Emax)>0 then return extreme(c,1,s,c.rounding) end
        if I.cmp(exponent,c.Emin-c.prec-3)<0 then return extreme(c,-1,s,even) end
        local count=y.s<0 and 0 or #x.d==1 and 0 or math.min(c.prec,(#x.d-1)*n)
        return finish(c,make(s,"1"..zeros(count),exponent-count))
      end
      if n*#x.d<=4200 and math.abs(x.e)<=G.MAX_EMAX//n then
        -- A power far below Etiny can already round to zero at
        -- intermediate precision, before applying the caller's mode.
        local z=make(s,str(I.pow(num(x.d),n)),x.e*n)
        local cutoff=c.Emin-c.prec-3
        if y.s>0 then
          if D.magnitude(z,make(1,"5",cutoff))<=0 then return finish(c,z,true,even) end
          return finish(c,z)
        end
        if D.magnitude(z,make(1,"2",-cutoff))>=0 then return extreme(c,-1,s,even) end
        local d=z.d:match("^(.*[^0])") or ""
        z.e=math.max(z.e,math.min(0,z.e+#z.d-#d))
        z.d=d..zeros(math.max(0,x.e*n+#z.d-#d-z.e))
        return divide(c,one,z)
      end
    end
    return transcend(c,"power",x,y,s)
  end
  binary("power",power)
  D.ctx.power=P.native_method(function(a,k)
    local c,x,y,z=D.bind(a,k,{"self","a","b","modulo"},3)
    local left,right=D.coerce(x),D.coerce(y)
    if not left or not right then
      P.fail("TypeError","conversion from "..P.type_name(left and y or x).." to Decimal is not supported")
    end
    x,y=left,right
    return power(c,x,y,z)
  end)
end
