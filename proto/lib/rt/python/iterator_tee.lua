-- SPDX-License-Identifier: MIT
-- A tee cursor only retains the unread blocks of the shared sequence.
return function(P,G,H,def,lazy,reducible,source_of,deprecated)
  local N,fail=P.none,P.fail
  local size=57
  local ns={__module__="itertools"}
  local block=P.class("_tee_dataobject",{},ns)
  G._tee_dataobject=block
  local function create(input,src,values,following)
    local obj=P.instance(block)
    obj.input,obj.src,obj.values,obj.following=input,src,values,following
    return obj
  end
  block.constructor=P.native(function(a,k)
    if #k~=0 or #a~=3 or P.kind(a[2])~="list" then
      if #k~=0 or #a~=3 then P.bad_call(a,k,3,3) end
      fail("TypeError",P.must_be("_tee_dataobject() argument 2","list",a[2]))
    end
    local input,values,following=table.unpack(a)
    if values.n>size or following~=N and (values.n<size or P.typeof(following)~=block) then
      fail("ValueError","Invalid arguments")
    end
    return create(input,source_of(input),H.array(values),following)
  end)
  ns.__reduce__=P.checked_method(1,function(obj)
    deprecated()
    local items=P.list({table.unpack(obj.values)})
    return P.tuple({block,P.tuple({obj.input,items,obj.following})})
  end)
  local function cursor(node,index)
    local obj
    obj=lazy(function()
      if index==size then
        if node.following==N then node.following=create(node.input,node.src,{},N) end
        node,index=node.following,0
      end
      if index>=#node.values then
        if node.running then fail("RuntimeError","cannot re-enter the tee iterator") end
        node.running=true
        local ok,value=pcall(node.src)
        node.running=false
        if not ok then error(value,0) end
        if value==nil then return end
        node.values[index+1]=value
      end
      index=index+1
      return node.values[index]
    end)
    obj.cls=G._tee
    obj.weakref=true
    obj.copy=function() return cursor(node,index) end
    return reducible(obj,function()
      return {P.tuple({})},P.tuple({node,index})
    end,function(state)
      if P.kind(state)~="tuple" or state.n~=2 or P.typeof(state.data[1])~=block then
        fail("TypeError", "the state must be a pair of a _tee_dataobject and a number")
      end
      local offset=P.index(state.data[2])
      if offset<0 or offset>#state.data[1].values then fail("ValueError","Index out of range") end
      node,index=state.data[1],offset
    end)
  end
  local function split(seq)
    local input=P.iter_object(seq)
    if P.kind(input)=="iterator" and input.cls==G._tee then return input.copy() end
    return cursor(create(input,source_of(input),{},N),0)
  end
  def("_tee",1,1,{},split)
  def("tee",1,2,{},function(seq,n)
    if n==nil then n=2 end
    n=P.index(n)
    if n<0 then fail("ValueError","n must be >= 0") end
    if n==0 then return P.tuple({}) end
    local copies={split(seq)}
    for i=2,n do copies[i]=copies[1].copy() end
    return P.tuple(copies)
  end,{asFunction=true})
end
