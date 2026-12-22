-- SPDX-License-Identifier: MIT
-- Enum verification decorators and integer flag decomposition.
return function(P,G,H)
  local B,I=P.builtins,P.ints
  G._iter_bits_lsb=P.native(function(a,k)
    local value=H.bind(a,k,{"num"}).num
    local v
    return P.iterator(function()
      if v==nil then
        if P.isinstance(value,G.Flag) then value=value.value end
        v=P.integer(value)
        if I.negative(v) then P.fail("ValueError",P.show(v).." is not a positive integer") end
      end
      if v==0 then return end
      local bit=I.bitwise("BitAnd",v,I.neg(v))
      v=I.sub(v,bit)
      return bit
    end)
  end)
  G.show_flag_values=P.native(function(a,k)
    local value=H.bind(a,k,{"value"}).value
    return H.call(B.list,H.call(G._iter_bits_lsb,value))
  end)
  local function named(cls)
    local aliases,missing={},0
    local known=cls.namespace._singles_mask_
    for name in P.iter(cls.members) do
      local v=P.get(cls.members,name).value
      local extra=I.isint(v) and not I.negative(v) and I.bitwise("BitAnd",v,I.sub(-1,known)) or 0
      if extra~=0 then
        aliases[#aliases+1]=name
        missing=I.bitwise("BitOr",missing,extra)
      end
    end
    if missing==0 then return end
    local last=table.remove(aliases)
    local desc=#aliases==0 and "alias "..last.." is" or "aliases "..table.concat(aliases,", ").." and "..last.." are"
    local what=I.bit_count(missing)==1 and "value " or "combined values of "
    P.fail("ValueError","invalid Flag "..P.repr(cls.name)..": "..desc.." missing "..what..
      H.call(B.hex,missing).." [use enum.show_flag_values(value) for details]")
  end
  local function continuous(cls)
    local flag=P.issubclass(cls,G.Flag)
    local values,missing={},{}
    for x in P.iter(cls.canonical) do values[#values+1]=P.integer(x.value) end
    table.sort(values,function(a,b) return I.cmp(a,b)<0 end)
    for i=2,#values do
      local prev=values[i-1]
      local n=I.add(prev,flag and prev or 1)
      while I.cmp(n,values[i])<0 and #missing<100 do
        missing[#missing+1]=P.show(n)
        n=I.add(n,flag and n or 1)
      end
    end
    if #missing>0 then
      local kind=flag and "flag " or "enum "
      P.fail("ValueError","invalid "..kind..P.repr(cls.name)..": missing values "..table.concat(missing,", "))
    end
  end
  G.verify=P.native(function(checks)
    return P.native(function(a)
      local cls=a[1]
      for _,check in ipairs(checks) do
        if check==G.UNIQUE then H.call(G.unique,cls)
        elseif check==G.NAMED_FLAGS then named(cls)
        elseif check==G.CONTINUOUS then continuous(cls) end
      end
      return cls
    end)
  end)
end
