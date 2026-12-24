-- SPDX-License-Identifier: MIT
-- Supply digit arithmetic to decimal_ops.lua.
return function(P,G,D,unary,binary)
  local function neighbor(c,x,step)
    if D.nan(x) then return D.propagate(c,x) end
    local tiny=c.Emin-c.prec+1
    if D.zero(x) then return D.make(step,"1",tiny) end
    if x.k then
      if x.s==step then return x end
      D.check(c.prec<=10000000,"OverflowError","the precision is too large")
      return D.make(x.s,("9"):rep(c.prec),c.Emax-c.prec+1)
    end
    local work=D.H.method(c,"copy")
    D.H.method(work,"clear_traps")
    local y=D.finish(work,x,false,step==1 and G.ROUND_CEILING or G.ROUND_FLOOR)
    if D.compare(x,y)~=0 then return y end
    local exponent=D.adj(x)-c.prec+1
    if step~=x.s and y.d:match("^10*$") then exponent=exponent-1 end
    exponent=math.max(tiny,exponent)
    local scaled=D.rescale(y,exponent,c.rounding)
    local n=P.ints.add(D.num(scaled.d),step*x.s)
    return D.finish(work,D.make(x.s,D.str(n),exponent))
  end
  unary("next_plus",function(c,x) return neighbor(c,x,1) end)
  unary("next_minus",function(c,x) return neighbor(c,x,-1) end)
  binary("next_toward",function(c,x,y)
    if D.nan(x) or D.nan(y) then return D.propagate(c,x,y) end
    local step=D.compare(y,x)
    if step==0 then return D.make(y.s,x.d,x.e,x.k) end
    local v=neighbor(c,x,step)
    if v.k then D.signal(c,{"Overflow","Inexact","Rounded"})
    elseif D.zero(v) or D.adj(v)<c.Emin then
      local flags={"Underflow","Subnormal","Inexact","Rounded"}
      if D.zero(v) then flags[#flags+1]="Clamped" end
      D.signal(c,flags)
    end
    return v
  end)
  local function padded(c,x)
    local d=x.d:sub(-c.prec)
    return D.zeros(c.prec-#d)..d
  end
  local function logical(x)
    return not x.k and x.s==1 and x.e==0 and not x.d:find("[^01]")
  end
  local function result(s,d,e)
    return D.make(s,d:match("[1-9].*$") or "0",e)
  end
  unary("logical_invert",function(c,x)
    if not logical(x) then return D.invalid(c) end
    return result(1,(padded(c,x):gsub(".",{["0"]="1",["1"]="0"})),0)
  end)
  for _,op in ipairs({"and","or","xor"}) do
    binary("logical_"..op,function(c,x,y)
      if not logical(x) or not logical(y) then return D.invalid(c) end
      local a,b,out=padded(c,x),padded(c,y),{}
      for i=1,c.prec do
        local u,v=a:byte(i),b:byte(i)
        if op=="and" then out[i]=string.char(u&v)
        elseif op=="or" then out[i]=string.char(u|v)
        else out[i]=u==v and "0" or "1" end
      end
      return result(1,table.concat(out),0)
    end)
  end
  for _,op in ipairs({"shift","rotate","scaleb"}) do
    binary(op,function(c,x,y)
      if D.nan(x) or D.nan(y) then return D.propagate(c,x,y) end
      local n=math.tointeger(y.d)
      local limit=op=="scaleb" and 2*(c.prec+c.Emax) or c.prec
      if y.k or y.e~=0 or not n or n>limit then return D.invalid(c) end
      if x.k then return x end
      n=n*y.s
      if op=="scaleb" then return D.finish(c,D.make(x.s,x.d,x.e+n)) end
      local d=padded(c,x)
      if op=="rotate" then
        n=n%c.prec
        d=d:sub(n+1)..d:sub(1,n)
      elseif n<0 then d=d:sub(1,c.prec+n)
      else d=d:sub(n+1)..D.zeros(n) end
      return result(x.s,d,x.e)
    end)
  end
  unary("logb",function(c,x)
    if D.nan(x) then return D.propagate(c,x) end
    if x.k then return D.inf(1) end
    if D.zero(x) then
      D.signal(c,{"DivisionByZero"})
      return D.inf(-1)
    end
    return D.finish(c,D.integer(D.adj(x)))
  end)
  D.ctx.copy_decimal=P.native_method(function(a,k)
    if #a~=2 or #k>0 then P.bad_call(a, k, 2, 2) end
    local x=D.coerce(a[2])
    D.check(x,"TypeError","conversion from "..P.type_name(a[2]).." to Decimal is not supported")
    return x
  end)
  D.ctx._apply=P.native_method(function(a,k)
    if #a~=2 or #k>0 then P.bad_call(a, k, 2, 2) end
    D.check(P.isinstance(a[2],G.Decimal),"TypeError","argument must be a Decimal")
    return D.finish(a[1],a[2])
  end)
end
