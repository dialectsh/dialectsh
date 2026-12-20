-- SPDX-License-Identifier: MIT
-- Accumulate exact ratios for statistics sums and means.
return function(P,G,H,invalid)
  local I,B,N=P.ints,P.builtins,P.none
  local bind_named=R.need("python/testargs")(P)
  local call,method=H.call,H.method
  local function fraction() return P.attr(P.import_module("fractions",0),"Fraction") end
  local function finite(x)
    if I.isint(x) or type(x)=="boolean" then return true end
    if math.type(x)=="float" then return math.abs(x)<math.huge end
    if H.get(x,"is_finite")~=N then return method(x,"is_finite") end
    if P.isinstance(x,fraction()) then return true end
    return method(P.import_module("math",0),"isfinite",x)
  end
  local function ratio(x)
    local v=P.payload(x)
    if I.isint(v) then return v,1 end
    if type(v)=="boolean" then return v and 1 or 0,1 end
    if not finite(v) then return x,N end
    local fn=H.get(v,"as_integer_ratio")
    if fn==N then P.fail("TypeError","cannot convert to an exact ratio") end
    local pair=call(fn)
    return P.get(pair,0),P.get(pair,1)
  end
  local function coerce(x,y)
    if x==y or y==B.bool then return x end
    if x==B.int then return y end
    if y==B.int then return x end
    if P.issubclass(x,y) then return x end
    if P.issubclass(y,x) then return y end
    if P.issubclass(x,B.int) then return y end
    if P.issubclass(y,B.int) then return x end
    local F=fraction()
    if P.issubclass(x,F) and P.issubclass(y,B.float) then return y end
    if P.issubclass(y,F) and P.issubclass(x,B.float) then return x end
    P.fail("TypeError","incompatible numeric types")
  end
  local function convert(x,cls)
    if P.typeof(x)==cls then return x end
    if P.isinstance(x,fraction()) then
      if P.issubclass(cls,B.int) and x.d~=1 then return I.ratio(x.n,x.d) end
      if P.issubclass(cls,P.attr(P.import_module("decimal",0),"Decimal")) then
        return P.bin("Div",call(cls,x.n),call(cls,x.d))
      end
    end
    return call(cls,x)
  end
  local function sum(data)
    local cls,count,parts,special=B.int,0,P.dict()
    for x in P.iter(data) do
      cls=coerce(cls,P.typeof(x))
      local n,d=ratio(x)
      if d==N then special=P.bin("Add",special or 0,n)
      else P.set(parts,d,I.add(P.lookup(parts,d) or 0,n)) end
      count=count+1
    end
    if special then return cls,special,count end
    local F=fraction()
    local total=call(F,0)
    for d in P.iter(parts) do total=P.bin("Add",total,call(F,P.get(parts,d),d)) end
    return cls,total,count
  end
  G._exact_ratio=P.native(function(a,k) return P.tuple({ratio(bind_named(a,k,"x",1).x)}) end)
  G._isfinite=P.native(function(a,k) return finite(bind_named(a,k,"x",1).x) end)
  G._coerce=P.native(function(a,k)
    local o=bind_named(a,k,"T S",2)
    return coerce(o.T,o.S)
  end)
  G._convert=P.native(function(a,k)
    local o=bind_named(a,k,"value T",2)
    return convert(o.value,o.T)
  end)
  G._sum=P.native(function(a,k) return P.tuple({sum(bind_named(a,k,"data",1).data)}) end)
  G.mean=P.native(function(a,k)
    local cls,total,n=sum(bind_named(a,k,"data",1).data)
    if n==0 then invalid("mean requires at least one data point") end
    return convert(P.bin("Div",total,n),cls)
  end)
  return coerce,convert,finite
end
