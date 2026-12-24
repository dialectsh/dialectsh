-- SPDX-License-Identifier: MIT
-- Memo views refer to the current session, while assignment snapshots its entries.
return function(P,H,writing)
  local B,N=P.builtins,P.none
  local methods={__module__="_pickle"}
  local proxy=P.class(writing and "PicklerMemoProxy" or "UnpicklerMemoProxy",{},methods)
  local function session(a,k)
    if #a~=1 or #k>0 then P.bad_call(a, k, 1, 1) end
    return a[1].owner.memo
  end
  local function copy(a,k)
    local memo=session(a,k).memo or {}
    local result=P.dict()
    if writing then
      for obj,index in pairs(memo) do
        P.set(result,H.call(B.id,obj),P.tuple({index,obj}))
      end
    else
      local keys={}
      for index in pairs(memo) do keys[#keys+1]=index end
      table.sort(keys)
      for _,index in ipairs(keys) do P.set(result,index,memo[index]) end
    end
    return result
  end
  methods.copy=P.native_method(copy)
  methods.clear=P.native_method(function(a,k)
    local state=session(a,k)
    state.memo,state.count={},0
    return N
  end)
  methods.__reduce__=P.native_method(function(a,k)
    return P.tuple({B.dict,P.tuple({copy(a,k)})})
  end)
  local function get(a)
    local view=P.instance(proxy)
    view.owner=a[1]
    return view
  end
  local function set(a)
    local source,state=a[2],a[1].memo
    local memo,count={},0
    if P.isinstance(source,proxy) then
      local old=source.owner.memo
      for key,value in pairs(old.memo or {}) do memo[key]=value end
      count=old.count or 0
    else
      source=P.payload(source)
      if P.kind(source)~="dict" then
        local expected=writing and "a PicklerMemoProxy" or "an UnpicklerMemoProxy"
        P.fail("TypeError","'memo' attribute must be "..expected.." object or dict, not "..P.typeof(source).name)
      end
      for key in P.iter(source) do
        local value=P.get(source,key)
        local index,obj=key,value
        if writing then
          local pair=P.payload(value)
          if P.kind(pair)~="tuple" or pair.n~=2 then P.fail("TypeError","memo values must be pairs") end
          index,obj=pair.data[1],pair.data[2]
        end
        index=P.index(index)
        if index<0 then P.fail("ValueError","negative memo index") end
        if writing then memo[obj]=index else memo[index]=obj end
        count=count+1
      end
    end
    state.memo,state.count=memo,count
    return N
  end
  local function remove() P.fail("TypeError","attribute deletion is not supported") end
  return H.call(B.property,P.native(get),P.native(set),P.native(remove))
end
