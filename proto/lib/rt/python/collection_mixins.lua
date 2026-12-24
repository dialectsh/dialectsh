-- SPDX-License-Identifier: MIT
-- Install collection mixins for collections.abc.
return function(P,G,H)
  local B,N,m=P.builtins,P.none,P.native_method
  local call,method=H.call,H.method
  local required={
    Iterable="__iter__",Iterator="__next__",Container="__contains__",Sized="__len__",
    Reversible="__reversed__",Hashable="__hash__",Callable="__call__",Awaitable="__await__",
    Coroutine="send throw",Generator="send throw",AsyncGenerator="asend athrow",
    AsyncIterable="__aiter__",AsyncIterator="__anext__",Buffer="__buffer__",
    Mapping="__getitem__",MutableMapping="__setitem__ __delitem__",Sequence="__getitem__",
    MutableSequence="__setitem__ __delitem__ insert",MutableSet="add discard"
  }
  for name,methods in pairs(required) do
    for key in methods:gmatch("%S+") do
      local abstract=m(function() P.fail("NotImplementedError") end)
      abstract.abstract=true
      G[name].namespace[key]=abstract
    end
  end
  G.Buffer.namespace.__buffer__.parameters = function(add)
    add("self",0)
    add("flags",0,nil,B.int)
    return B.memoryview
  end
  local function abstractDefault(cls,key,fn)
    local value=m(fn)
    value.abstract=true
    G[cls].namespace[key]=value
  end
  abstractDefault("Iterable","__iter__",function() return P.iterator(function() end) end)
  abstractDefault("Iterator","__next__",function() P.fail("StopIteration") end)
  abstractDefault("Sized","__len__",function() return 0 end)
  abstractDefault("Container","__contains__",function() return false end)
  abstractDefault("Generator","send",function() P.fail("StopIteration") end)
  abstractDefault("Generator","throw",function(a,k)
    local v=H.bind(a,k,{"self","typ","val","tb"})
    if v.typ==nil then P.missing_arguments(v, {"typ"}, 1) end
    if v.tb~=nil and v.tb~=N and P.kind(v.tb)~="traceback" then
      P.fail("TypeError", "throw() third argument must be a traceback object")
    end
    local err=v.val~=nil and v.val~=N and v.val or v.typ
    if P.exception_class(err) then err=P.call(err,{},{}) end
    if v.tb~=nil and v.tb~=N then
      err=method(err,"with_traceback",v.tb)
    end
    P.raise(err)
  end)
  G.Generator.namespace.close=m(function(a,k)
    H.bind(a,k,{"self"})
    local ok,err=pcall(method,a[1],"throw",B.GeneratorExit)
    if ok then P.fail("RuntimeError","generator ignored GeneratorExit") end
    if P.is_exception(err) and (P.matches(err,B.GeneratorExit) or P.matches(err,B.StopIteration)) then return N end
    error(err,0)
  end)
  G.Iterator.namespace.__iter__=m(function(a) return a[1] end)
  G.AsyncIterator.namespace.__aiter__=m(function(a) return a[1] end)
  G.Generator.namespace.__next__=m(function(a) return method(a[1],"send",N) end)
  G.AsyncGenerator.namespace.__anext__=m(function(a) return method(a[1],"asend",N) end)
  local set,mutable=G.Set.namespace,G.MutableSet.namespace
  set.__hash__=N
  set._from_iterable=call(B.classmethod,P.native(function(a) return call(a[1],a[2]) end))
  set._hash=m(function(a) return call(B.hash,call(B.frozenset,a[1])) end)
  set.isdisjoint=m(function(a)
    for v in P.iter(a[2]) do
      if P.contains(a[1],v) then return false end
    end
    return true
  end)
  for key,op in pairs({eq="Eq",ne="NotEq",lt="Lt",le="LtE",gt="Gt",ge="GtE"}) do
    set["__"..key.."__"]=m(function(a)
      if not call(B.isinstance,a[2],G.Set) then return P.notimpl end
      return P.compare(op,call(B.set,a[1]),call(B.set,a[2]))
    end)
  end
  for key,op in pairs({["and"]="BitAnd",["or"]="BitOr",xor="BitXor",sub="Sub"}) do
    local function combine(x,y,reverse)
      if not call(B.isinstance,y,G.Iterable) then return P.notimpl end
      local left,right=call(B.set,x),call(B.set,y)
      if reverse then left,right=right,left end
      return method(x,"_from_iterable",P.bin(op,left,right))
    end
    set["__"..key.."__"]=m(function(a) return combine(a[1],a[2],false) end)
    set["__r"..key.."__"]=m(function(a) return combine(a[1],a[2],true) end)
    mutable["__i"..key.."__"]=m(function(a)
      local x=a[1]
      local result=combine(x,a[2],false)
      if result==P.notimpl then return result end
      method(x,"clear")
      for v in P.iter(result) do method(x,"add",v) end
      return x
    end)
  end
  mutable.remove=m(function(a)
    if not P.contains(a[1],a[2]) then P.fail("KeyError",a[2]) end
    return method(a[1],"discard",a[2])
  end)
  mutable.pop=m(function(a)
    local v=P.iter(a[1])()
    if v==nil then P.fail("KeyError") end
    method(a[1],"discard",v)
    return v
  end)
  mutable.clear=m(function(a)
    while P.length(a[1])>0 do method(a[1],"pop") end
    return N
  end)
  local seq,mut=G.Sequence.namespace,G.MutableSequence.namespace
  seq.__iter__=m(function(a)
    local i=0
    return P.iterator(function()
      local ok,v=pcall(P.get,a[1],i)
      if not ok then
        if P.is_exception(v) and P.matches(v,B.IndexError) then return end
        error(v,0)
      end
      i=i+1
      return v
    end)
  end)
  seq.__reversed__=m(function(a)
    local i=P.length(a[1])
    return P.iterator(function()
      if i>0 then
        i=i-1
        return P.get(a[1],i)
      end
    end)
  end)
  seq.__contains__=m(function(a)
    for x in P.iter(a[1]) do
      if P.identical(x,a[2]) or P.truth(P.eq(x,a[2])) then return true end
    end
    return false
  end)
  for _,key in ipairs({"index","count"}) do
    seq[key]=m(function(a,k)
      if key=="index" and a[4]==N then a[4]=nil end
      return P.call(P.attr(call(B.list,a[1]),key),{table.unpack(a,2)},k)
    end)
  end
  mut.append=m(function(a) return method(a[1],"insert",P.length(a[1]),a[2]) end)
  mut.extend=m(function(a)
    local source=a[1]==a[2] and call(B.list,a[1]) or a[2]
    for v in P.iter(source) do method(a[1],"append",v) end
    return N
  end)
  mut.__iadd__=m(function(a)
    method(a[1],"extend",a[2])
    return a[1]
  end)
  mut.pop=m(function(a)
    local i=H.optional(a[2],-1)
    local x=P.get(a[1],i)
    P.delete(a[1],i)
    return x
  end)
  mut.remove=m(function(a)
    P.delete(a[1],method(a[1],"index",a[2]))
    return N
  end)
  mut.clear=m(function(a)
    while P.length(a[1])>0 do method(a[1],"pop") end
    return N
  end)
  mut.reverse=m(function(a)
    local x,n=a[1],P.length(a[1])
    for i=0,n//2-1 do
      local first,last=P.get(x,i),P.get(x,n-i-1)
      P.set(x,i,last)
      P.set(x,n-i-1,first)
    end
    return N
  end)
end
