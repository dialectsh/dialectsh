-- SPDX-License-Identifier: MIT
-- Combine flag members with Python integer masks.
return function(P,G,H,member,find,meta,flags)
  local I,B,N=P.ints,P.builtins,P.none
  local function both(a,b) return I.bitwise("BitAnd",a,b) end
  local function without(a,b) return both(a,I.sub(-1,b)) end
  local function allBits(mask) return I.sub(I.shift(1,I.bit_length(mask),true),1) end
  local function components(cls,v)
    local items={}
    if v~=N then
      for x in P.iter(cls.canonical) do
        if both(x.value,v)~=0 then items[#items+1]=x end
      end
    end
    return items
  end
  local function invalidFlag(cls,value)
    local width=math.max(1,I.bit_length(cls.mask),I.bit_length(I.negative(value) and I.sub(-1,value) or value))
    local function bits(n)
      local digits=H.call(B.bin,both(n,I.sub(I.shift(1,width,true),1))):sub(3)
      return (I.negative(n) and "0b1 " or "0b0 ")..string.rep("0",width-#digits)..digits
    end
    P.fail("ValueError",P.repr(cls).." invalid value "..P.show(value).."\n    given "..bits(value).."\n  allowed "..bits(cls.mask))
  end
  meta.__contains__=P.native_method(function(a)
    local cls,v=a[1],a[2]
    if find(cls,v) then return true end
    if not P.issubclass(cls,G.Flag) or not cls.combos or not I.isint(v) then return false end
    local policy=cls.namespace._boundary_
    if policy==G.KEEP or policy==G.CONFORM then return true end
    if I.negative(v) then
      local bits=allBits(cls.mask)
      if I.cmp(v,I.sub(-1,bits))<0 then return false end
      v=both(v,bits)
    end
    return without(v,cls.mask)==0
  end)
  local function combine(cls,v,source)
    local boundary=cls.namespace._boundary_
    if I.negative(v) then
      local bits=allBits(cls.mask)
      if boundary==G.CONFORM then return H.call(cls,both(v,cls.mask)) end
      local below=I.cmp(v,I.sub(-1,bits))<0
      if boundary==G.KEEP then
        if below then bits=allBits(I.neg(v)) end
      elseif below or without(both(v,bits),cls.mask)~=0 then
        if boundary==G.EJECT then return v end
        invalidFlag(cls,v)
      end
      return H.call(cls,both(v,bits))
    end
    local cacheKey=type(v)=="number" and v or H.call(B.hex,v)
    if cls.combos[cacheKey] then return cls.combos[cacheKey] end
    local extra=without(v,cls.mask)
    if extra~=0 and boundary==G.STRICT then invalidFlag(cls,v) end
    if extra~=0 and boundary==G.EJECT then return v end
    if extra~=0 and boundary==G.CONFORM then return H.call(cls,both(v,cls.mask)) end
    local names={}
    for i,part in ipairs(components(cls,v)) do names[i]=part.label end
    local unnamed=without(both(v,cls.mask),cls.namespace._singles_mask_)
    if unnamed~=0 then
      for key in P.iter(cls.members) do
        local part=P.get(cls.members,key)
        local n=part.value
        if part.label==key and n~=N and both(n,unnamed)~=0 and I.cmp(both(n,v),n)==0 then
          names[#names+1]=key
          unnamed=without(unnamed,n)
        end
      end
    end
    extra=I.bitwise("BitOr",extra,unnamed)
    if extra~=0 and #names>0 then
      local other=source and find(source,extra)
      names[#names+1]=other and P.repr(other) or P.show(extra)
    end
    local obj=member(cls,#names>0 and table.concat(names,"|") or N,v)
    cls.combos[cacheKey]=obj
    return obj
  end
  for key,op in pairs({__or__="BitOr",__and__="BitAnd",__xor__="BitXor"}) do
    flags[key] = P.native_method(function(a)
      local x,y = a[1],a[2]
      if x.value==N or P.isinstance(y,x.cls) and y.value==N then
        local symbol=({BitOr="|",BitAnd="&",BitXor="^"})[op]
        P.fail("TypeError",P.repr(P.show(x.value==N and x or y)).." cannot be combined with other flags with "..symbol)
      end
      if P.isinstance(y,x.cls) then y = y.value
      elseif x.cls.layout ~= B.int then return P.notimpl end
      return H.call(x.cls,P.bin(op,x.value,y))
    end)
    flags["__r"..key:sub(3)] = flags[key]
  end
  flags.__invert__ = P.native_method(function(a)
    if a[1].value==N then P.fail("TypeError",P.repr(P.show(a[1])).." cannot be inverted") end
    local cls=a[1].cls
    local policy=cls.namespace._boundary_
    local mask=(policy==G.KEEP or policy==G.EJECT) and cls.mask or cls.namespace._singles_mask_
    return H.call(cls,without(mask,a[1].value))
  end)
  flags.__bool__ = P.native_method(function(a) return P.truth(a[1].value) end)
  flags.__contains__ = P.native_method(function(a)
    if not P.isinstance(a[2],a[1].cls) then
      P.fail("TypeError",
        "unsupported operand type(s) for 'in': "..P.repr(P.type_name(a[2])).." and "..P.repr(P.type_name(a[1])))
    end
    if a[1].value==N or a[2].value==N then
      P.fail("TypeError",
        "unsupported operand type(s) for &: '"..P.type_name(a[2].value).."' and '"..P.type_name(a[1].value).."'")
    end
    return I.cmp(both(a[1].value,a[2].value),a[2].value)==0
  end)
  flags.__iter__ = P.native_method(function(a) return P.iter_object(P.list(components(a[1].cls,a[1].value))) end)
  flags.__len__ = P.native_method(function(a) return #components(a[1].cls,a[1].value) end)
  return combine
end
