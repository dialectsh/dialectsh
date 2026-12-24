-- SPDX-License-Identifier: MIT
-- Python imports decimal for Decimal arithmetic and rounding using decimal_context.
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local D={H=H,ns={__module__="decimal"}}
  R.need("python/decimal_context")(P,G,D)
  local I,nativeMethod,B=P.ints,P.native_method,P.builtins
  local ns,check,signal=D.ns,D.check,D.signal
  local C=P.class("Decimal",{},ns)
  G.Decimal=C
  ns.real=H.call(B.property,P.native(function(a) return a[1] end))
  ns.imag=H.call(B.property,P.native(function() return H.call(C,0) end))
  ns.conjugate=nativeMethod(function(a,k)
    D.bind(a,k,{"self"},1)
    return a[1]
  end)
  ns.__complex__=nativeMethod(function(a,k)
    D.bind(a,k,{"self"},1)
    return H.call(B.complex,H.call(B.float,a[1]))
  end)
  ns.radix=nativeMethod(function(a,k)
    D.bind(a,k,{"self"},1)
    return H.call(C,10)
  end)
  D.ctx.radix=ns.radix
  ns.__reduce__=nativeMethod(function(a)
    return P.tuple({C,P.tuple({P.show(a[1])})})
  end)
  G.DecimalTuple=H.call(P.attr(P.import_module("collections",0),"namedtuple"),"DecimalTuple","sign digits exponent")
  H.method(P.attr(P.import_module("numbers",0),"Number"),"register",C)
  local function make(s,d,e,k)
    local x=P.instance(C)
    x.s,x.d,x.e,x.k=s,d,e or 0,k
    return x
  end
  local function trim(d) return (d:gsub("^0+","")) end
  local function digits(d) return d:match("[1-9].*$") or "0" end
  local function num(d) return I.parse(d,10,false) end
  local function str(n) return I.digits(I.abs(n),10) end
  local function integer(n)
    if type(n)=="boolean" then n=n and 1 or 0 end
    return make(I.negative(n) and -1 or 1,str(n))
  end
  local function zeros(n)
    check(n<=10000000,"OverflowError","the number has too many digits")
    return ("0"):rep(math.max(0,n))
  end
  local function inf(s) return make(s,"0",0,"F") end
  local function invalid(c,detail)
    signal(c,{"InvalidOperation"},detail)
    return make(1,"",0,"n")
  end
  local function nan(x) return x and (x.k=="n" or x.k=="N") end
  local function zero(x) return not x.k and x.d=="0" end
  local function adj(x) return x.k and 0 or x.e+#x.d-1 end
  local function propagate(c,x,y)
    local z
    if x.k=="N" then z=x elseif y and y.k=="N" then z=y
    elseif nan(x) then z=x elseif nan(y) then z=y else return end
    if z.k=="N" then signal(c,{"InvalidOperation"}) end
    return make(z.s,trim(z.d:sub(math.max(1,#z.d-c.prec+c.clamp+1))),0,"n")
  end
  D.make,D.num,D.str,D.zeros,D.adj,D.zero,D.invalid,D.inf=make,num,str,zeros,adj,zero,invalid,inf
  local function fromfloat(v)
    local s=(v<0 or v==0 and 1/v<0) and -1 or 1
    if v~=v then return make(1,"",0,"n") end
    if math.abs(v)==math.huge then return inf(s) end
    local pair=H.method(v,"as_integer_ratio").data
    local n=I.bit_length(pair[2])-1
    return make(s,str(I.mul(pair[1],I.pow(5,n))),-n)
  end
  local function parse(c,v)
    v=R.need("python/unicode").numeric_ascii(v)
    if not v then return invalid(c,"ConversionSyntax") end
    local sign,text=R.need("trim").both((v:lower():gsub("_",""))):match("^([+-]?)(.*)$")
    local s=sign=="-" and -1 or 1
    if text=="inf" or text=="infinity" then return inf(s) end
    local kind,payload=text:match("^(s?nan)(%d*)$")
    if kind then return make(s,trim(payload),0,kind=="nan" and "n" or "N") end
    local body,exp=text:match("^(.+)e([+-]?%d+)$")
    body=body or text
    -- (two patterns: with "%.?" a long line of digits before another character is cut into two at every place)
    local l,r=body:match("^(%d*)%.(%d*)$")
    if not l then l,r=body:match("^%d+$"),"" end
    if not l or l..r=="" then return invalid(c,"ConversionSyntax") end
    local power=math.tointeger(exp or 0)
    if not power or power<G.MIN_ETINY or power>G.MAX_EMAX+#r then return invalid(c) end
    local d,e=digits(l..r),power-#r
    if e<G.MIN_ETINY or e+#d-1>G.MAX_EMAX then return invalid(c) end
    return make(s,d,e)
  end
  local function component(v,message)
    check(I.isint(P.payload(v)) or type(v)=="boolean","ValueError",message)
    return P.wide_index(v)
  end
  local function tuple(c,v)
    local a=H.array(v)
    check(#a==3,"ValueError","argument must be a sequence of length 3")
    local bad_sign="sign must be an integer with the value 0 or 1"
    local s,e=component(a[1],bad_sign),a[3]
    check(s==0 or s==1,"ValueError",bad_sign)
    s=1-2*s
    local kind=P.kind(P.payload(a[2]))
    local bad_digits="coefficient must be a tuple of digits"
    check(kind=="tuple" or kind=="list","ValueError",bad_digits)
    if e=="F" then return inf(s) end
    local d=H.array(a[2])
    for i,n in ipairs(d) do
      n=component(n,bad_digits)
      check(math.type(n)=="integer" and n>=0 and n<=9,"ValueError",bad_digits)
      d[i]=n
    end
    d=table.concat(d)
    if e=="n" or e=="N" then return make(s,trim(d),0,e) end
    e=component(e,type(e)=="string" and "string argument in the third position must be 'F', 'n' or 'N'"
      or "exponent must be an integer")
    if type(e)=="table" then return invalid(c) end
    if e<G.MIN_ETINY or e>G.MAX_EMAX then return invalid(c) end
    return make(s,digits(d),e)
  end
  local function coerce(x)
    if P.isinstance(x,C) then return x end
    x=P.payload(x)
    if I.isint(x) or type(x)=="boolean" then return integer(x) end
  end
  local function convert(c,x,explicit)
    local v=coerce(x)
    if v then return v end
    x=P.payload(x)
    if math.type(x)=="float" then
      if not explicit then signal(c,{"FloatOperation"}) end
      return fromfloat(x)
    end
    if type(x)=="string" then return parse(c,x) end
    if P.kind(x)=="tuple" or P.kind(x)=="list" then return tuple(c,x) end
    P.fail("TypeError","conversion from "..P.type_name(x).." to Decimal is not supported")
  end
  local function construct(cls,a,k)
    local x,c=D.bind(a,k,{"value","context"})
    local value=convert(D.context(c),H.optional(x,0))
    if cls==C and value.cls==C then return value end
    local result=P.instance(cls)
    result.s,result.d,result.e,result.k=value.s,value.d,value.e,value.k
    return result
  end
  C.constructor=P.native(function(a,k) return construct(C,a,k) end)
  ns.__new__=P.native(function(a,k)
    check(P.kind(a[1])=="class" and P.issubclass(a[1],C),"TypeError",P.bad_allocation("decimal.Decimal",a[1]))
    return construct(a[1],{table.unpack(a,2)},k)
  end)
  ns.__init__=nativeMethod(function() return P.none end)
  ns.__copy__=nativeMethod(function(a)
    local x=a[1]
    if x.cls==C then return x end
    return H.call(x.cls,x)
  end)
  ns.__deepcopy__=ns.__copy__
  ns.from_float=H.call(B.classmethod,P.native(function(a,k)
    if #a~=2 or #k>0 then P.bad_call(a, k, 2, 2) end
    local v=P.payload(a[2])
    check(math.type(v) or I.isint(v) or type(v)=="boolean","TypeError","argument must be int or float")
    local value=convert(D.context(),v,true)
    if a[1]==C then return value end
    return H.call(a[1],value)
  end))
  ns.as_tuple=nativeMethod(function(a,k)
    local x=D.bind(a,k,{"self"},1)
    local d={}
    for i=1,#x.d do d[i]=x.d:byte(i)-48 end
    return H.call(G.DecimalTuple,x.s<0 and 1 or 0,P.tuple(d),x.k or x.e)
  end)
  ns.__bool__=nativeMethod(function(a) return not zero(a[1]) end)
  local function finite(x)
    if nan(x) then P.fail("ValueError","cannot convert NaN to integer") end
    if x.k then P.fail("OverflowError","cannot convert Infinity to integer") end
  end
  ns.__int__=nativeMethod(function(a)
    local x=a[1]
    finite(x)
    if zero(x) or adj(x)<0 then return 0 end
    return I.mul(x.s,num(x.d:sub(1,adj(x)+1)..zeros(x.e)))
  end)
  ns.__trunc__=ns.__int__
  ns.as_integer_ratio=nativeMethod(function(a,k)
    local x=D.bind(a,k,{"self"},1)
    if nan(x) then P.fail("ValueError","cannot convert NaN to integer ratio") end
    if x.k then P.fail("OverflowError","cannot convert Infinity to integer ratio") end
    if zero(x) then return P.tuple({0,1}) end
    local n,d=I.mul(x.s,num(x.d)),1
    if x.e>=0 then n=I.mul(n,I.pow(10,x.e))
    else
      d=I.pow(10,-x.e)
      local g=H.method(P.import_module("math",0),"gcd",n,d)
      n,d=I.divmod(n,g),I.divmod(d,g)
    end
    return P.tuple({n,d})
  end)
  ns.__hash__=nativeMethod(function(a)
    local x,mod=a[1],2305843009213693951
    if x.k=="N" then P.fail("TypeError","Cannot hash a signaling NaN value") end
    if nan(x) then return P.object_id(x) end
    if x.k then return x.s*314159 end
    local h=x.s*I.mod(I.mul(I.mod(num(x.d),mod),I.powmod(10,x.e,mod)),mod)
    return h==-1 and -2 or h
  end)

  -- Discard digits once, retaining a sticky bit for nonterminating quotients.
  local function rescale(x,e,mode,sticky)
    local d,s=x.d,x.s
    local n=#d+x.e-e
    if zero(x) then return make(s,"0",e),false end
    if n>=#d then return make(s,d..zeros(n-#d),e),false end
    local keep=n>0 and d:sub(1,n) or "0"
    local first=n<0 and 0 or d:byte(n+1)-48
    local tail=sticky or d:find("[1-9]",math.max(1,n+2))~=nil
    local lost=first>0 or tail
    local last=keep:byte(-1)-48
    local up=mode=="ROUND_UP" or mode=="ROUND_CEILING" and s>0 or mode=="ROUND_FLOOR" and s<0
      or mode=="ROUND_05UP" and last%5==0
      or mode:find("HALF") and (first>5 or first==5 and (tail or mode=="ROUND_HALF_UP" or mode=="ROUND_HALF_EVEN" and last%2==1))
    if lost and up then keep=str(I.add(num(keep),1)) end
    return make(s,keep,e),lost
  end
  D.rescale=rescale
  local function finish(c,x,sticky,mode)
    if not c.Emin or not c.Emax or not c.prec then P.fail("TypeError","invalid decimal context") end
    if x.k then return propagate(c,x) or x end
    local p,s=c.prec,x.s
    local tiny,top=c.Emin-p+1,c.Emax-p+1
    local limit=c.clamp==1 and top or c.Emax
    mode=mode or c.rounding
    if zero(x) then
      local e=math.max(tiny,math.min(limit,x.e))
      if e~=x.e then signal(c,{"Clamped"}) end
      return make(s,"0",e)
    end
    local sub=adj(x)<c.Emin
    local e=math.max(tiny,adj(x)-p+1,x.e)
    local y,lost=rescale(x,e,mode,sticky)
    if #y.d>p then y=make(s,y.d:sub(1,-2),e+1) end
    if adj(y)>c.Emax then
      signal(c,{"Overflow","Inexact","Rounded"})
      if mode=="ROUND_DOWN" or mode=="ROUND_05UP" or mode=="ROUND_FLOOR" and s>0 or mode=="ROUND_CEILING" and s<0 then
        check(p<=10000000,"OverflowError","the precision is too large")
        return make(s,("9"):rep(p),top)
      end
      return inf(s)
    end
    local flags={}
    if sub and lost then flags[#flags+1]="Underflow" end
    if sub then flags[#flags+1]="Subnormal" end
    if lost then flags[#flags+1]="Inexact" end
    if e>x.e then flags[#flags+1]="Rounded" end
    if zero(y) or y.e>limit then
      flags[#flags+1]="Clamped"
      if y.e>limit then y=rescale(y,limit,mode) end
    end
    signal(c,flags)
    return y
  end
  D.finish=finish
  local function cmp(a,b) return a==b and 0 or a<b and -1 or 1 end
  local function magnitude(x,y)
    if x.k or y.k then
      local rank={F=1,N=2,n=3}
      local r=cmp(rank[x.k] or 0,rank[y.k] or 0)
      if r~=0 then return r end
      return #x.d==#y.d and cmp(x.d,y.d) or cmp(#x.d,#y.d)
    end
    if zero(x) then return zero(y) and 0 or -1 end
    if zero(y) then return 1 end
    if adj(x)~=adj(y) then return cmp(adj(x),adj(y)) end
    return cmp(x.d..zeros(#y.d-#x.d),y.d..zeros(#x.d-#y.d))
  end
  local function compare(x,y,total)
    if not total and zero(x) and zero(y) then return 0 end
    if x.s~=y.s then return x.s end
    local r=magnitude(x,y)
    if total and r==0 then r=cmp(x.e,y.e) end
    return x.s*r
  end
  for key,op in pairs({eq="Eq",ne="NotEq",lt="Lt",le="LtE",gt="Gt",ge="GtE"}) do
    ns["__"..key.."__"]=nativeMethod(function(a)
      local x,v,c=a[1],a[2],D.context()
      local eq=key=="eq" or key=="ne"
      local y=coerce(v)
      if math.type(v)=="float" then
        if eq then P.set(c.flags,G.FloatOperation,true) else signal(c,{"FloatOperation"}) end
        y=fromfloat(v)
      elseif not y and P.kind(v)=="instance" and v.cls.name=="Fraction" and v.d and v.n then
        if not x.k then x=make(x.s,str(I.mul(num(x.d),v.d)),x.e) end
        y=integer(v.n)
      end
      if not y then return P.notimpl end
      if nan(x) or nan(y) then
        if not eq or x.k=="N" or y.k=="N" then signal(c,{"InvalidOperation"}) end
        return key=="ne"
      end
      return P.compare(op,compare(x,y),0)
    end)
  end
  D.compare,D.magnitude,D.integer,D.propagate,D.nan=compare,magnitude,integer,propagate,nan
  D.coerce,D.convert=coerce,convert
  R.need("python/decimal_ops")(P,G,D)
  R.need("python/decimal_format")(P,G,D)
end
return M
