-- SPDX-License-Identifier: MIT
-- Install arithmetic operations for decimal.Decimal.
return function(P,G,D)
  local H,I,m,N=D.H,P.ints,P.native_method,P.none
  local make,num,str,zeros,adj,zero,invalid,inf=D.make,D.num,D.str,D.zeros,D.adj,D.zero,D.invalid,D.inf
  local signal,finish,nan,propagate,check=D.signal,D.finish,D.nan,D.propagate,D.check
  local ns,ctx,coerce=D.ns,D.ctx,D.coerce
  local functions={}
  local function operand(v)
    local x=coerce(v)
    check(x,"TypeError","conversion from "..P.type_name(v).." to Decimal is not supported")
    return x
  end
  local plain={adjusted=true,copy_abs=true,copy_negate=true,canonical=true}
  local function unary(name,f)
    local simple=plain[name] or name:match("^is_") and name~="is_normal" and name~="is_subnormal"
    ns[name]=m(function(a,k)
      if simple then
        if #a~=1 or #k>0 then P.bad_call(a, k, 1, 1) end
        return f(D.context(),a[1])
      end
      local x,c=D.bind(a,k,{"self","context"},1)
      return f(D.context(c),x)
    end)
    ctx[name]=m(function(a,k)
      if #a~=2 or #k>0 then P.bad_call(a, k, 2, 2) end
      return f(a[1],operand(a[2]))
    end)
  end
  local function binary(name,f)
    functions[name]=f
    ns[name]=m(function(a,k)
      local x,y,c=D.bind(a,k,{"self","other","context"},2)
      return f(D.context(c),x,operand(y))
    end)
    ctx[name]=m(function(a,k)
      if #a~=3 or #k>0 then P.bad_call(a, k, 3, 3) end
      return f(a[1],operand(a[2]),operand(a[3]))
    end)
  end
  local function signed(x,s) return make(s,x.d,x.e,x.k) end
  unary("copy_abs",function(c,x) return signed(x,1) end)
  unary("copy_negate",function(c,x) return signed(x,-x.s) end)
  unary("adjusted",function(c,x) return adj(x) end)
  unary("canonical",function(c,x) return x end)
  unary("is_canonical",function() return true end)
  unary("is_finite",function(c,x) return not x.k end)
  unary("is_nan",function(c,x) return nan(x) end)
  unary("is_qnan",function(c,x) return x.k=="n" end)
  unary("is_snan",function(c,x) return x.k=="N" end)
  unary("is_infinite",function(c,x) return x.k=="F" end)
  unary("is_signed",function(c,x) return x.s<0 end)
  unary("is_zero",function(c,x) return zero(x) end)
  unary("is_normal",function(c,x) return not x.k and not zero(x) and adj(x)>=c.Emin end)
  unary("is_subnormal",function(c,x) return not x.k and not zero(x) and adj(x)<c.Emin end)
  unary("number_class",function(c,x)
    if nan(x) then return x.k=="n" and "NaN" or "sNaN" end
    return (x.s<0 and "-" or "+")..(x.k and "Infinity" or zero(x) and "Zero" or adj(x)<c.Emin and "Subnormal" or "Normal")
  end)
  binary("copy_sign",function(c,x,y) return signed(x,y.s) end)
  binary("same_quantum",function(c,x,y) return (nan(x) and nan(y)) or x.k==y.k and x.e==y.e end)
  for _,name in ipairs({"compare","compare_signal","compare_total","compare_total_mag"}) do
    binary(name,function(c,x,y)
      local total=name:find("total")
      if not total and (nan(x) or nan(y)) then
        if name=="compare_signal" and x.k~="N" and y.k~="N" then signal(c,{"InvalidOperation"}) end
        return propagate(c,x,y)
      end
      if name=="compare_total_mag" then x,y=signed(x,1),signed(y,1) end
      return D.integer(D.compare(x,y,total))
    end)
  end
  for _,name in ipairs({"min","max","min_mag","max_mag"}) do
    binary(name,function(c,x,y)
      if x.k=="N" or y.k=="N" or nan(x) and nan(y) then return propagate(c,x,y) end
      if nan(x) then return finish(c,y) end
      if nan(y) then return finish(c,x) end
      local r=name:find("mag") and D.magnitude(x,y) or 0
      if r==0 then r=D.compare(x,y,true) end
      return finish(c,(r<0)==(name:sub(1,3)=="min") and x or y)
    end)
  end
  local function strip(x,limit)
    if zero(x) then return make(x.s,"0") end
    local n=math.min(#x.d-#(x.d:match("^(.*[^0])") or ""),limit-x.e)
    return make(x.s,x.d:sub(1,#x.d-n),x.e+n)
  end
  unary("normalize",function(c,x)
    local y=finish(c,x)
    if y.k then return y end
    return strip(y,c.Emax-(c.clamp==1 and c.prec-1 or 0))
  end)
  local function quant(c,x,y,mode)
    if nan(x) or nan(y) then return propagate(c,x,y) end
    if x.k and y.k then return x end
    if x.k or y.k or y.e<c.Emin-c.prec+1 or y.e>c.Emax or not zero(x) and adj(x)-y.e>=c.prec then return invalid(c) end
    local z,lost=D.rescale(x,y.e,mode)
    if #z.d>c.prec or adj(z)>c.Emax then return invalid(c) end
    local flags={}
    if not zero(z) and adj(z)<c.Emin then flags[1]="Subnormal" end
    if lost then flags[#flags+1]="Inexact" end
    if x.e<y.e and not zero(x) then flags[#flags+1]="Rounded" end
    if c.clamp==1 and z.e>c.Emax-c.prec+1 then
      z=D.rescale(z,c.Emax-c.prec+1,mode)
      flags[#flags+1]="Clamped"
    end
    signal(c,flags)
    return z
  end
  local function rounding(c,v)
    if v==nil or v==N then return c.rounding end
    return D.mode(v)
  end
  ns.quantize=m(function(a,k)
    local x,y,r,c=D.bind(a,k,{"self","exp","rounding","context"},2)
    c=D.context(c)
    return quant(c,x,operand(y),rounding(c,r))
  end)
  ctx.quantize=m(function(a,k)
    if #a~=3 or #k>0 then P.bad_call(a, k, 3, 3) end
    return quant(a[1],operand(a[2]),operand(a[3]),a[1].rounding)
  end)
  for _,name in ipairs({"to_integral","to_integral_value","to_integral_exact"}) do
    local function integral(c,x,mode)
      if x.k or x.e>=0 then return propagate(c,x) or x end
      local z,lost=D.rescale(x,0,mode)
      if name=="to_integral_exact" and not zero(x) then signal(c,lost and {"Inexact","Rounded"} or {"Rounded"}) end
      return z
    end
    ns[name]=m(function(a,k)
      local x,r,c=D.bind(a,k,{"self","rounding","context"},1)
      c=D.context(c)
      return integral(c,x,rounding(c,r))
    end)
    ctx[name]=m(function(a,k)
      if #a~=2 or #k>0 then P.bad_call(a, k, 2, 2) end
      return integral(a[1],operand(a[2]),a[1].rounding)
    end)
  end
  for name,mode in pairs({__floor__=G.ROUND_FLOOR,__ceil__=G.ROUND_CEILING,__round__=G.ROUND_HALF_EVEN}) do
    ns[name]=m(function(a,k)
      local most=name=="__round__" and 2 or 1
      if #k>0 or #a<1 or #a>most then P.bad_call(a, k, 1, most) end
      local x=a[1]
      check(a[2]==nil or I.isint(P.payload(a[2])),"TypeError","optional arg must be an integer")
      if a[2]~=nil then return quant(D.context(),x,make(1,"1",-P.index(a[2])),D.context().rounding) end
      if not x.k and x.e<0 then x=D.rescale(x,0,mode) end
      return H.call(ns.__int__,x)
    end)
  end
  for name,op in pairs({plus="pos",minus="neg",abs="abs"}) do
    local function f(c,x)
      if nan(x) then return propagate(c,x) end
      local s=op=="abs" and 1 or op=="neg" and -x.s or x.s
      if zero(x) and c.rounding~=G.ROUND_FLOOR then s=1 end
      return finish(c,signed(x,s))
    end
    unary(name,f)
    ns["__"..op.."__"]=ns[name]
  end
  local function add(c,x,y)
    if nan(x) or nan(y) then return propagate(c,x,y) end
    if x.k and y.k and x.s~=y.s then return invalid(c) end
    if x.k or y.k then return x.k and x or y end
    if x.e<y.e then x,y=y,x end
    local e=y.e
    if zero(x) then
      if zero(y) and x.s~=y.s then return finish(c,make(c.rounding==G.ROUND_FLOOR and -1 or 1,"0",e)) end
      return finish(c,y)
    end
    -- Replace a distant addend by one sticky digit below both the
    -- coefficient and the rounding position, including a possible borrow.
    local cut=math.min(x.e,adj(x)-c.prec)-2
    if e<cut and (zero(y) or adj(y)<cut) then
      y=make(y.s,zero(y) and "0" or "1",cut)
      e=cut
    end
    local n=I.add(I.mul(x.s,num(x.d..zeros(x.e-e))),I.mul(y.s,num(y.d)))
    local s=I.negative(n) and -1 or 1
    if n==0 then s=x.s==y.s and x.s or c.rounding==G.ROUND_FLOOR and -1 or 1 end
    return finish(c,make(s,str(n),e))
  end
  binary("add",add)
  binary("subtract",function(c,x,y)
    if nan(y) then return propagate(c,x,y) end
    return add(c,x,signed(y,-y.s))
  end)
  local function product(c,x,y)
    if nan(x) or nan(y) then return propagate(c,x,y) end
    if x.k or y.k then
      if zero(x) or zero(y) then return invalid(c) end
      return inf(x.s*y.s)
    end
    return make(x.s*y.s,str(I.mul(num(x.d),num(y.d))),x.e+y.e)
  end
  binary("multiply",function(c,x,y) return finish(c,product(c,x,y)) end)
  ns.fma=m(function(a,k)
    local x,y,z,c=D.bind(a,k,{"self","other","third","context"},3)
    c,y,z=D.context(c),operand(y),operand(z)
    if x.k=="N" or y.k=="N" then return propagate(c,x,y) end
    if x.k=="F" and zero(y) or y.k=="F" and zero(x) then return invalid(c) end
    return add(c,product(c,x,y),z)
  end)
  ctx.fma=m(function(a,k)
    if #a~=4 or #k>0 then P.bad_call(a, k, 4, 4) end
    return H.call(ns.fma,operand(a[2]),a[3],a[4],a[1])
  end)
  local function divide(c,x,y)
    if nan(x) or nan(y) then return propagate(c,x,y) end
    local s=x.s*y.s
    if x.k and y.k then return invalid(c) end
    if x.k then return inf(s) end
    if y.k then
      signal(c,{"Clamped"})
      return make(s,"0",c.Emin-c.prec+1)
    end
    if zero(y) then
      if zero(x) then return invalid(c,"DivisionUndefined") end
      signal(c,{"DivisionByZero"})
      return inf(s)
    end
    local ideal=x.e-y.e
    if zero(x) then return finish(c,make(s,"0",ideal)) end
    local shift=math.max(0,c.prec+2+#y.d-#x.d)
    local q,r=I.divmod(num(x.d..zeros(shift)),num(y.d))
    local z=make(s,str(q),ideal-shift)
    if r==0 then z=strip(z,ideal) end
    return finish(c,z,r~=0)
  end
  binary("divide",divide)
  local function pair(c,x,y,which)
    local s=x.s*y.s
    if nan(x) or nan(y) then
      local z=propagate(c,x,y)
      return z,z
    end
    if x.k and y.k or zero(x) and zero(y) then
      local z=invalid(c,zero(x) and "DivisionUndefined" or nil)
      return z,z
    end
    local function quotient(d)
      local q=make(s,d)
      if which=="r" then return q end
      return finish(c,q)
    end
    if y.k then return quotient("0"),which~="q" and finish(c,x) or x end
    if x.k or zero(y) then
      if not x.k and not which then
        signal(c,{"InvalidOperation","DivisionByZero"})
        return inf(s),make(1,"",0,"n")
      end
      local r
      if which~="q" then r=invalid(c) end
      if not x.k and which~="r" then signal(c,{"DivisionByZero"}) end
      return inf(s),r
    end
    local e=math.min(x.e,y.e)
    if zero(x) or D.magnitude(x,y)<0 then
      local r=x
      if which~="q" then
        if zero(x) then r=finish(c,make(x.s,"0",e))
        else r=finish(c,D.rescale(x,math.max(e,math.min(x.e,adj(x)-c.prec)),c.rounding)) end
      end
      return quotient("0"),r
    end
    if adj(x)-adj(y)<=c.prec then
      local q,r=I.divmod(num(x.d..zeros(x.e-e)),num(y.d..zeros(y.e-e)))
      if #str(q)<=c.prec then
        local rem=make(x.s,str(r),e)
        if which~="q" then rem=finish(c,rem) end
        return quotient(str(q)),rem
      end
    end
    local z=invalid(c,"DivisionImpossible")
    return z,z
  end
  binary("divide_int",function(c,x,y) return (pair(c,x,y,"q")) end)
  binary("remainder",function(c,x,y)
    local _,r=pair(c,x,y,"r")
    return r
  end)
  binary("remainder_near",function(c,x,y)
    if nan(x) or nan(y) then return propagate(c,x,y) end
    if x.k or zero(y) then return invalid(c) end
    if y.k then return finish(c,x) end
    local e=math.min(x.e,y.e)
    if zero(x) then return finish(c,make(x.s,"0",e)) end
    local gap=adj(x)-adj(y)
    if gap>c.prec then return invalid(c,"DivisionImpossible") end
    if gap< -1 then
      local _,r=pair(c,x,y,"r")
      return r
    end
    local divisor=num(y.d..zeros(y.e-e))
    local q,r=I.divmod(num(x.d..zeros(x.e-e)),divisor)
    local half=I.cmp(I.mul(r,2),divisor)
    local sign=x.s
    if half>0 or half==0 and I.mod(q,2)==1 then
      q,r=I.add(q,1),I.sub(divisor,r)
      sign=-sign
    end
    if #str(q)>c.prec then return invalid(c,"DivisionImpossible") end
    return finish(c,make(sign,str(r),e))
  end)
  binary("divmod",function(c,x,y) return P.tuple({pair(c,x,y)}) end)
  R.need("python/decimal_digits")(P,G,D,unary,binary)
  R.need("python/decimal_math")(P,G,D,unary,binary,divide)
  local ops={add="add",sub="subtract",mul="multiply",truediv="divide",floordiv="divide_int",mod="remainder",divmod="divmod",pow="power"}
  for op,name in pairs(ops) do
    for _,prefix in ipairs({"","r"}) do
      ns["__"..prefix..op.."__"]=m(function(a,k)
        if #a<2 then P.bad_call(a,k,2,op=="pow" and 3 or 2) end
        local x,y=a[1],coerce(a[2])
        if not y then return P.notimpl end
        if prefix=="r" then x,y=y,x end
        return functions[name](D.context(),x,y,a[3])
      end)
    end
    ns[name]=nil
  end
  ctx.create_decimal=m(function(a,k)
    if #a>2 or #k>0 then P.bad_call(a, k, 1, 2) end
    local v=H.optional(a[2],0)
    if type(v)=="string" and v:find("[%s_]") then return invalid(a[1],"ConversionSyntax") end
    local x=D.convert(a[1],v)
    if nan(x) then
      if #x.d>a[1].prec-a[1].clamp then return invalid(a[1],"ConversionSyntax") end
      return x
    end
    return finish(a[1],x)
  end)
  ctx.create_decimal_from_float=m(function(a,k)
    if #a~=2 or #k>0 then P.bad_call(a, k, 2, 2) end
    return finish(a[1],H.method(G.Decimal,"from_float",a[2]))
  end)
end
