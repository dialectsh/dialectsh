-- SPDX-License-Identifier: MIT
-- Python imports fractions for rational number construction and arithmetic.
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local trim = R.need("trim")
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N = P.builtins,P.none
  local I,nativeMethod = P.ints,P.native_method
  local gcd = P.attr(P.import_module("math",0),"gcd")
  local ns = {__module__="fractions"}
  local F = P.class("Fraction",{},ns)
  G.Fraction = F
  local numbers=P.import_module("numbers",0)
  local rational=P.attr(numbers,"Rational")
  H.method(rational,"register",F)
  local function registered(x,cls)
    return P.kind(x)=="instance" and H.call(B.isinstance,x,cls)
  end
  local function make(n,d)
    if d == 0 then P.fail("ZeroDivisionError","Fraction("..P.repr(n)..", 0)") end
    local g = H.call(gcd,n,d)
    if I.cmp(d,0)<0 then g = I.neg(g) end
    local x = P.instance(F)
    x.n,x.d = I.divmod(n,g),I.divmod(d,g)
    return x
  end
  local function parse(s)
    local text = trim.both(s)
    if text:find("^_") or text:find("_$") or text:find("%D_") or text:find("_%D") then
      P.fail("ValueError","Invalid literal for Fraction: "..P.repr(s))
    end
    text=text:gsub("_","")
    local n,d = text:match("^([+-]?%d[%d_]*)%s*/%s*(%d[%d_]*)$")
    if n then return make(H.call(B.int,n),H.call(B.int,d)) end
    local mantissa,exp = text:match("^(.+)[eE]([+-]?%d+)$")
    mantissa = mantissa or text
    -- (two patterns: with "%.?" a long line of digits before another character is cut into two at every place)
    local sign,left,right = mantissa:match("^([+-]?)(%d*)%.(%d*)$")
    if not sign then
      sign,left = mantissa:match("^([+-]?)(%d+)$")
      right = ""
    end
    if not sign or left..right == "" then P.fail("ValueError","Invalid literal for Fraction: "..P.repr(s)) end
    local power = #right-tonumber(exp or 0)
    if math.abs(power)>100000 then P.fail("OverflowError", "the exponent is too large") end
    n = H.call(B.int,sign..left..right)
    if power < 0 then return make(I.mul(n,I.pow(10,-power)),1) end
    return make(n,I.pow(10,power))
  end
  local function parts(x,allow_registered)
    x = P.payload(x)
    if I.isint(x) then return x,1 end
    if P.isinstance(x,F) then return x.n,x.d end
    if type(x) == "boolean" then return x and 1 or 0,1 end
    if allow_registered and registered(x,rational) then
      return P.wide_index(P.attr(x,"numerator")),P.wide_index(P.attr(x,"denominator"))
    end
  end
  F.constructor = P.native(function(a,k)
    local opts = H.bind(a,k,{"numerator","denominator"})
    local x,y = P.payload(H.optional(opts.numerator,0)),opts.denominator
    if y == nil or y == N then
      if type(x) == "string" then return parse(x) end
      if math.type(x) == "float" or P.kind(x)=="instance" and not P.isinstance(x,F)
          and P.isinstance(x,P.attr(P.import_module("decimal",0),"Decimal")) then
        local pair = H.method(x,"as_integer_ratio").data
        return make(pair[1],pair[2])
      end
      y = 1
    end
    local n,d = parts(x,true)
    local p,q = parts(y,true)
    if not n or not p then
      P.fail("TypeError",
        y==1 and "argument should be a string or a Rational instance" or "both arguments should be Rational instances")
    end
    return make(I.mul(n,q),I.mul(d,p))
  end)
  ns.__new__=P.native(function(a,k)
    local cls=a[1]
    if P.kind(cls)~="class" or not P.issubclass(cls,F) then
      P.fail("TypeError", P.bad_allocation("Fraction",cls))
    end
    local x=P.call(F.constructor,{table.unpack(a,2)},k)
    x.cls=cls
    return x
  end)
  ns.__init__=nativeMethod(function() return N end)
  ns.__reduce__=nativeMethod(function(a)
    local x=a[1]
    return P.tuple({x.cls,P.tuple({x.n,x.d})})
  end)
  ns.__copy__=nativeMethod(function(a)
    local x=a[1]
    if x.cls==F then return x end
    return H.call(x.cls,x.n,x.d)
  end)
  ns.__deepcopy__=ns.__copy__
  for name,param in pairs({from_float="f",from_decimal="dec"}) do
    ns[name]=H.call(B.classmethod,P.native(function(a,k)
      local o=H.bind(a,k,{"cls",param})
      local x=o[param]
      local cls=name=="from_float" and B.float or P.attr(P.import_module("decimal",0),"Decimal")
      if x==nil or not (H.call(B.isinstance,x,cls) or H.call(B.isinstance,x,B.int)) then
        P.fail("TypeError",
          x==nil and "Fraction."..name.."() missing 1 required positional argument: '"..param.."'" or "Fraction."..name.."() only takes "..(name=="from_float" and "floats" or "Decimals")..", not "..P.repr(x).." ("..P.type_name(x)..")")
      end
      return H.call(o.cls,x)
    end))
  end
  for key,field in pairs({numerator="n",denominator="d",_numerator="n",_denominator="d"}) do
    ns[key] = H.call(B.property,P.native(function(a) return a[1][field] end))
  end
  ns.as_integer_ratio = nativeMethod(function(a) return P.tuple({a[1].n,a[1].d}) end)
  ns.__hash__ = nativeMethod(function(a)
    local x,modulus = a[1],2305843009213693951
    local d = I.mod(x.d,modulus)
    local h = 314159
    if d ~= 0 then
      local factor = I.powmod(d,-1,modulus)
      h = I.mod(I.mul(I.mod(I.abs(x.n),modulus),factor),modulus)
    end
    if I.negative(x.n) then h = -h end
    return h == -1 and -2 or h
  end)
  ns.limit_denominator = nativeMethod(function(a,k)
    local x = a[1]
    local limit = P.index(a[2] or H.options(k).max_denominator or 1000000)
    if limit < 1 then P.fail("ValueError","max_denominator should be at least 1") end
    if I.cmp(x.d,limit) <= 0 then return x end
    local n,d = x.n,x.d
    local p,q,r,s = 0,1,1,0
    -- Consecutive continued fraction convergents bracket the target.
    -- Stop before the next denominator exceeds the bound.
    while true do
      local term,rem = I.divmod(n,d)
      local denominator = I.add(q,I.mul(term,s))
      if I.cmp(denominator,limit) > 0 then break end
      p,q,r,s = r,s,I.add(p,I.mul(term,r)),denominator
      n,d = d,rem
    end
    local steps = (limit-q)//s
    p,q = I.add(p,I.mul(steps,r)),q+steps*s
    local function error_numerator(num,den)
      return I.abs(I.sub(I.mul(x.n,den),I.mul(x.d,num)))
    end
    local cmp = I.cmp(I.mul(error_numerator(p,q),s),I.mul(error_numerator(r,s),q))
    if cmp < 0 or cmp == 0 and q == s and I.cmp(p,r)<0 then return make(p,q) end
    return make(r,s)
  end)
  ns.__repr__ = nativeMethod(function(a) return "Fraction("..P.repr(a[1].n)..", "..P.repr(a[1].d)..")" end)
  ns.__format__ = R.need("python/fraction_format")(P)
  ns.__str__ = nativeMethod(function(a)
    local x = a[1]
    return P.repr(x.n)..(x.d == 1 and "" or "/"..P.repr(x.d))
  end)
  ns.__float__ = nativeMethod(function(a) return I.ratio(a[1].n,a[1].d) end)
  ns.__int__ = nativeMethod(function(a)
    local n = I.divmod(I.abs(a[1].n),a[1].d)
    return I.cmp(a[1].n,0)<0 and I.neg(n) or n
  end)
  ns.__trunc__ = ns.__int__
  ns.__floor__ = nativeMethod(function(a) return (I.divmod(a[1].n,a[1].d)) end)
  ns.__ceil__ = nativeMethod(function(a) return I.neg(I.divmod(I.neg(a[1].n),a[1].d)) end)
  ns.is_integer = nativeMethod(function(a,k)
    checkPositional(P, a, k, 1)
    return a[1].d==1
  end)
  ns.__round__ = nativeMethod(function(a,k)
    local o=H.bind(a,k,{"self","ndigits"})
    local n,d=o.self.n,o.self.d
    local whole=o.ndigits==nil or o.ndigits==N
    local places=whole and 0 or P.index(o.ndigits)
    local scale=I.pow(10,math.abs(places))
    if places<0 then d=I.mul(d,scale) else n=I.mul(n,scale) end
    local q,r=I.divmod(n,d)
    local cmp=I.cmp(I.mul(r,2),d)
    if cmp>0 or cmp==0 and I.mod(q,2)==1 then q=I.add(q,1) end
    if whole then return q end
    if places<0 then return make(I.mul(q,scale),1) end
    return make(q,scale)
  end)
  ns.__pos__ = nativeMethod(function(a) return make(a[1].n,a[1].d) end)
  ns.__neg__ = nativeMethod(function(a) return make(I.neg(a[1].n),a[1].d) end)
  ns.__abs__ = nativeMethod(function(a) return make(I.abs(a[1].n),a[1].d) end)
  ns.__bool__ = nativeMethod(function(a) return a[1].n ~= 0 end)
  ns.__pow__ = nativeMethod(function(a)
    local x,e = a[1],a[2]
    if a[3]~=nil and a[3]~=N then return P.notimpl end
    local p,q=parts(e,true)
    if q==1 then e=p
    elseif p then e=H.call(B.float,e) end
    if math.type(e)=="float" or P.is_complex(e) then return P.bin("Pow",I.ratio(x.n,x.d),e) end
    if math.type(e) ~= "integer" then return P.notimpl end
    if e < 0 then return make(I.pow(x.d,-e),I.pow(x.n,-e)) end
    return make(I.pow(x.n,e),I.pow(x.d,e))
  end)
  ns.__rpow__=nativeMethod(function(a)
    local x,b=a[1],a[2]
    if x.d==1 and not I.negative(x.n) then return P.bin("Pow",b,x.n) end
    if I.isint(b) or registered(b,rational) then b=H.call(F,b) end
    if x.d~=1 then return P.bin("Pow",b,I.ratio(x.n,x.d)) end
    return P.bin("Pow",b,x.n)
  end)
  for name,op in pairs({divmod="Divmod",add="Add",sub="Sub",mul="Mult",truediv="Div",floordiv="FloorDiv",mod="Mod"}) do
    for _,prefix in ipairs({"","r"}) do
      ns["__"..prefix..name.."__"] = nativeMethod(function(a)
        local x,y = a[1],a[2]
        if prefix=="r" and P.kind(y)=="instance" and not registered(y,rational) then
          if registered(y,P.attr(numbers,"Real")) then y=H.call(B.float,y)
          elseif registered(y,P.attr(numbers,"Complex")) and name~="mod" and name~="divmod" and name~="floordiv" then
            y=H.call(B.complex,y)
          end
        end
        if math.type(y) == "float" or P.is_complex(y) then
          if P.is_complex(y) and (name=="floordiv" or name=="mod" or name=="divmod") then return P.notimpl end
          local v = I.ratio(x.n,x.d)
          if name=="divmod" then
            if prefix=="r" then return P.divmod(y,v) end
            return P.divmod(v,y)
          end
          if prefix == "r" then return P.bin(op,y,v) end
          return P.bin(op,v,y)
        end
        local n,d = x.n,x.d
        local p,q = parts(y,prefix=="r")
        if not p then return P.notimpl end
        if prefix == "r" then n,d,p,q = p,q,n,d end
        if name == "mul" then return make(I.mul(n,p),I.mul(d,q)) end
        local l,r = I.mul(n,q),I.mul(p,d)
        if name == "truediv" then return make(l,r) end
        if name == "floordiv" then return (I.divmod(l,r)) end
        if name=="divmod" then
          local quotient,rem=I.divmod(l,r)
          return P.tuple({quotient,make(rem,I.mul(d,q))})
        end
        local f = ({add=I.add,sub=I.sub,mod=I.mod})[name]
        return make(f(l,r),I.mul(d,q))
      end)
    end
  end
  for key,op in pairs({eq="Eq",lt="Lt",le="LtE",gt="Gt",ge="GtE"}) do
    ns["__"..key.."__"] = nativeMethod(function(a)
      local x,y = a[1],a[2]
      if key=="eq" and P.is_complex(y) then
        if y.imag~=0 then return false end
        y=y.real
      end
      if math.type(y) == "float" then
        if y~=y or math.abs(y)==math.huge then return P.compare(op,0,y) end
        y = H.call(F,y)
      end
      local p,q = parts(y,true)
      if not p then return P.notimpl end
      return P.compare(op,I.mul(x.n,q),I.mul(p,x.d))
    end)
  end
end
return M
