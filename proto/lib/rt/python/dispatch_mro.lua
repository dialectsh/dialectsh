-- SPDX-License-Identifier: MIT
-- Extend C3 with the virtual bases first introduced at each class.
return function(P,G,H)
  local B,N=P.builtins,P.none
  local meta=P.attr(P.import_module("abc",0),"ABCMeta")
  local function explicit(cls,base)
    if cls==base or base==B.object then return true end
    return P.kind(cls)=="class" and P.kind(base)=="class" and P.issubclass(cls,base)
  end
  local function subclass(cls,base) return H.call(B.issubclass,cls,base) end
  local function introduces(cls,base)
    if not subclass(cls,base) then return false end
    for _,parent in ipairs(cls.bases or {}) do
      if subclass(parent,base) then return false end
    end
    return cls~=base
  end
  local function extend(cls,candidates)
    if #candidates==0 then return cls.mro and {table.unpack(cls.mro)} or {cls,B.object} end
    local bases=cls.bases or {}
    local boundary=0
    for i,base in ipairs(bases) do
      if P.isinstance(base,meta) then boundary=i end
    end
    local early,added,late,rest={},{},{},{}
    for i,base in ipairs(bases) do table.insert(i<=boundary and early or late,base) end
    for _,base in ipairs(candidates) do
      if introduces(cls,base) then table.insert(added,base)
      else table.insert(rest,base) end
    end
    local seq={}
    local function push(values) table.insert(seq,{values=values,index=1}) end
    local groups={early,added,late}
    for _,group in ipairs(groups) do
      for _,parent in ipairs(group) do push(extend(parent,rest)) end
    end
    for _,group in ipairs(groups) do push(group) end
    return P.merge_mro({cls},seq)
  end
  local function compose(cls,types)
    local matches,extra={},{}
    for base in P.iter(types) do
      if P.is_type(base) and not explicit(cls,base) and subclass(cls,base) then
        table.insert(matches,base)
      end
    end
    for _,base in ipairs(matches) do
      local redundant=false
      for _,other in ipairs(matches) do
        if base~=other and explicit(other,base) then redundant=true break end
      end
      if not redundant then table.insert(extra,base) end
    end
    return extend(cls,extra)
  end
  G._c3_mro=P.native(function(a,k)
    local types=H.bind(a,k,{"cls","abcs"})
    if not types.cls then P.missing_arguments(types, {"cls"}, 1) end
    local bases=types.abcs or N
    return P.list(extend(types.cls,bases==N and {} or H.array(bases)))
  end)
  G._compose_mro=P.native(function(a,k)
    if #a~=2 or #k>0 then P.bad_call(a, k, 2, 2) end
    return P.list(compose(a[1],a[2]))
  end)
  local function find(cls,registry)
    local direct=P.lookup(registry,cls)
    if direct~=nil then return direct end
    if cls==B.bool and P.has(registry,B.int) then return P.get(registry,B.int) end
    local best
    for _,base in ipairs(compose(cls,registry)) do
      if best then
        if P.has(registry,base) and not explicit(cls,best) and not explicit(cls,base)
          and not subclass(best,base) then
          P.fail("RuntimeError","Ambiguous dispatch: "..P.repr(best).." or "..P.repr(base))
        end
        break
      end
      if P.has(registry,base) then best=base end
    end
    return best and P.get(registry,best) or N
  end
  G._find_impl=P.native(function(a,k)
    if #a~=2 or #k>0 then P.bad_call(a, k, 2, 2) end
    return find(a[1],H.call(B.dict,a[2]))
  end)
  return find
end
