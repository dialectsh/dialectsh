-- SPDX-License-Identifier: MIT
-- Class hierarchy and documentation lookup for inspect.
return function(P,G,clean)
  local H=R.need("python/stdlib")(P)
  local fn,_,get=R.need("python/nativeargs")(P)
  local N,B=P.none,P.builtins
  local function owner(func)
    local obj=P.lookup(P.modules,get(func,"__module__"))
    local qual=get(func,"__qualname__")
    if type(qual)~="string" or not obj then return end
    for part in qual:gmatch("([^.]+)%.") do
      obj=get(obj,part)
      if obj==N then return end
    end
    if P.kind(obj)=="class" then return obj end
  end
  local function inherited(x)
    if P.kind(x)=="class" then
      for _,base in ipairs(x.mro) do
        if base==B.object then break end
        local doc=base.namespace.__doc__
        if doc and doc~=N then return doc end
      end
      return N
    end
    local cls,key
    if P.isinstance(x,P.member_type) then
      cls,key=x.owner,x.field
      local slots=cls.namespace.__slots__
      if P.kind(slots)=="dict" then return P.lookup(slots,key) or N end
    elseif P.isinstance(x,B.property) then
      cls=owner(x.getter)
      if cls then
        for name,value in pairs(cls.namespace) do
          if value==x then key=name break end
        end
      end
    elseif P.kind(x)=="function" or P.kind(x)=="bound" then
      local f=x.fn or x
      cls,key=owner(f),get(f,"__name__")
    end
    if cls and key then
      for _,base in ipairs(cls.mro) do
        local value=base.namespace[key]
        if value then
          local doc=get(value,"__doc__")
          if doc~=N then return doc end
        end
      end
    end
    return N
  end
  G._finddoc=fn({"obj"},1,inherited)
  G.getdoc=fn({"object"},1,function(x)
    local doc=get(x,"__doc__")
    if doc==N then doc=inherited(x) end
    return type(doc)=="string" and clean(doc) or N
  end)
end
