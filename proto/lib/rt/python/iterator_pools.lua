-- SPDX-License-Identifier: MIT
-- Iterators over combinations, permutations and Cartesian products.
return function(P,H,def,iterator_class,lazy,reducible)
  local N,fail=P.none,P.fail
  iterator_class("product",P.native(function(a,k)
    local copies=1
    for _,p in ipairs(k) do
      if p[1]~="repeat" then P.bad_keyword(p[1]) end
      copies=P.index(p[2])
    end
    if copies<0 then fail("ValueError","repeat argument cannot be negative") end
    if #a>0 and copies>math.maxinteger//#a then fail("OverflowError", "repeat argument too large") end
    if #a*copies>16777216 then fail("MemoryError") end
    local sets,idx={},{}
    if copies>0 then
      for i,seq in ipairs(a) do sets[i]=P.tuple(H.array(seq)) end
    end
    for i=1,#a*copies do
      if i>#a then sets[i]=sets[(i-1)%#a+1] end
      idx[i]=0
    end
    local started,done=false,false
    local obj=lazy(function()
      if started then
        local i=#idx
        while i>0 and idx[i]+1>=sets[i].n do
          idx[i]=0
          i=i-1
        end
        if i==0 then done=true return end
        idx[i]=idx[i]+1
      end
      local row={}
      for i,j in ipairs(idx) do
        if sets[i].n==0 then done=true return end
        row[i]=sets[i].data[j+1]
      end
      started=true
      return P.tuple(row)
    end)
    return reducible(obj,function()
      if done then return {P.tuple({})} end
      return {table.unpack(sets)},started and P.tuple({table.unpack(idx)}) or nil
    end,function(state)
      if P.kind(state)~="tuple" or state.n~=#sets then fail("ValueError","invalid arguments") end
      local next_idx={}
      for i,n in ipairs(state.data) do
        next_idx[i]=math.max(0,math.min(P.index(n),sets[i].n-1))
      end
      idx,started=next_idx,true
    end)
  end),true)
  local function selectionIterator(pool,r,perm,replace)
    local choiceAtDepth,usedIndices,depth={},{},1
    if not replace and r>#pool then depth=0 end
    local started,done=false,false
    local obj=lazy(function()
      while depth>0 do
        if depth>r then
          started=true
          local row={}
          for i=1,r do row[i]=pool[choiceAtDepth[i]] end
          -- Keep the last choice so the next call releases it and advances.
          depth=depth-1
          return P.tuple(row)
        end
        local j=choiceAtDepth[depth]
        if j then
          usedIndices[j]=nil
          j=j+1
        elseif depth==1 or perm then j=1
        else j=choiceAtDepth[depth-1]+(replace and 0 or 1) end
        while perm and usedIndices[j] do j=j+1 end
        local last=#pool
        if not perm and not replace then last=last-(r-depth) end
        if j>last then
          choiceAtDepth[depth]=nil
          depth=depth-1
        else
          choiceAtDepth[depth],usedIndices[j]=j,true
          depth=depth+1
        end
      end
      done=true
    end)
    local function save()
      if done then return {P.tuple({}),math.max(r,1)} end
      local args={P.tuple(pool),r}
      if not started then return args end
      local indices,cycles={},{}
      for i=1,r do
        local index=choiceAtDepth[i]
        indices[i]=index-1
        if perm then
          local remaining=#pool-index+1
          for j=1,i-1 do
            if choiceAtDepth[j]>index then remaining=remaining-1 end
          end
          cycles[i]=remaining
        end
      end
      if not perm then return args,P.tuple(indices) end
      for i=1,#pool do
        if not usedIndices[i] then indices[#indices+1]=i-1 end
      end
      return args,P.tuple({P.tuple(indices),P.tuple(cycles)})
    end
    local function restore(state)
      if P.kind(state)~="tuple" then fail("TypeError", P.must_be("the state","a tuple",state)) end
      if perm then
        local indices,cycles=table.unpack(state.data)
        if state.n~=2 or P.kind(indices)~="tuple" or indices.n~=#pool
            or P.kind(cycles)~="tuple" or cycles.n~=r then fail("ValueError","invalid permutation state") end
        state=indices
      elseif state.n~=r then fail("ValueError","invalid combination state") end
      if #pool==0 or not replace and r>#pool then depth=0 return end
      local choices,used={},{}
      for i=1,r do
        local last=(perm or replace) and #pool or #pool-r+i
        local index=math.max(0,math.min(P.index(state.data[i]),last-1))+1
        choices[i],used[index]=index,true
      end
      choiceAtDepth,usedIndices,depth,started=choices,used,r,true
    end
    return reducible(obj,save,restore)
  end

  for _,name in ipairs({"combinations","combinations_with_replacement","permutations"}) do
    local perm=name=="permutations"
    local replace=name=="combinations_with_replacement"
    def(name,perm and 1 or 2,2,{iterable=1,r=2},function(seq,r)
      local pool=H.array(seq)
      if perm and (r==nil or r==N) then r=#pool end
      r=P.index(r)
      if r<0 then fail("ValueError","r must be non-negative") end
      return selectionIterator(pool,r,perm,replace)
    end)
  end
end
