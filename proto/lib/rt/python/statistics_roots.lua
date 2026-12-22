-- SPDX-License-Identifier: MIT
-- Square roots of nonnegative exact ratios.
return function(P,G,H)
  local I=P.ints
  local bind=R.need("python/testargs")(P)
  local function integers(a,k)
    local o=bind(a,k,"n m",2)
    return P.wide_index(o.n),P.wide_index(o.m)
  end
  G._integer_sqrt_of_frac_rto=P.native(function(a,k)
    local n,m=integers(a,k)
    local q=I.divmod(n,m)
    local r
    if math.type(q)=="integer" and q>=0 and q<2^48 then
      r=math.floor(math.sqrt(q))
    else
      r=H.method(P.import_module("math",0),"isqrt",q)
    end
    if I.mod(r,2)==0 and I.cmp(I.mul(I.mul(r,r),m),n)~=0 then return I.add(r,1) end
    return r
  end)
  local function decimal_root(n,m)
    local decimal=P.import_module("decimal",0)
    local context=H.method(decimal,"getcontext")
    local precision=P.attr(context,"prec")
    local cls=P.attr(decimal,"Decimal")
    local function extended()
      local manager=H.method(decimal,"localcontext")
      local local_context=H.method(manager,"__enter__")
      local guard <close> = setmetatable({},{__close=function()
        H.method(manager,"__exit__",P.none,P.none,P.none)
      end})
      P.setattr(local_context,"prec",precision*2+8)
      local ratio=P.bin("Div",H.call(cls,n),H.call(cls,m))
      return H.method(ratio,"sqrt")
    end
    return H.method(context,"plus",extended())
  end
  G._decimal_sqrt_of_frac=P.native(function(a,k) return decimal_root(integers(a,k)) end)
  return decimal_root
end
