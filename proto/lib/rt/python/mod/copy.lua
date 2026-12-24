-- SPDX-License-Identifier: MIT
-- Python imports copy for shallow and recursive object copying.
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N = P.builtins,P.none
  G.Error=P.class("Error",{B.Exception},{__module__="copy"})
  G.error=G.Error
  G.__all__=P.list({"Error","copy","deepcopy","replace"})
  local registry=P.attr(P.import_module("copyreg",0),"dispatch_table")
  local clone
  local function construct(obj,memo,key)
    local tag = P.kind(obj)
    local function remember(value)
      if memo and value~=obj then
        P.set(memo,key,value)
      end
      return value
    end
    local function item(x)
      if memo then return clone(x,memo) end
      return x
    end
    if tag=="bound" and memo and P.kind(obj.fn)~="native" then
      return remember({tag="bound",fn=obj.fn,receiver=item(obj.receiver)})
    end
    if tag=="iterator" and obj.reduce then
      if obj.copy and not memo then return obj.copy() end
      local fn,args,state=table.unpack(obj.reduce().data)
      local result=remember(P.call(fn,H.array(item(args)),{}))
      if state~=nil and state~=N then H.method(result,"__setstate__",item(state)) end
      return result
    end
    if tag == "instance" then
      if obj.cls==B.complex or obj.cls==B.property then return obj end
      local hook = H.get(obj,memo and "__deepcopy__" or "__copy__")
      if hook ~= N then return remember(H.call(hook,memo)) end
      local reducer=P.lookup(registry,obj.cls)
      local ex=H.get(obj,"__reduce_ex__")
      local default=B.object.namespace
      local customnew=not (obj.storage or obj.slots) and not P.special_raw(obj,"__getnewargs_ex__")
          and P.special_raw(obj,"__new__")~=default.__new__
      if reducer or ex==N or P.special_raw(obj,"__reduce_ex__")~=default.__reduce_ex__
          or P.special_raw(obj,"__reduce__")~=default.__reduce__
          or P.special_raw(obj,"__getstate__")~=default.__getstate__
          or obj.slots and P.special_raw(obj,"__setattr__")~=default.__setattr__
          or customnew or P.special_raw(obj,"__getnewargs__") and not P.special_raw(obj,"__getnewargs_ex__") then
        local result
        if reducer then result=H.call(reducer,obj)
        elseif ex~=N then result=H.call(ex,4)
        else
          local plain=H.get(obj,"__reduce__")
          if plain==N then raiseConstructed(P,H,G.Error,"object cannot be copied") end
          result=H.call(plain)
        end
        if type(result)=="string" then return obj end
        if P.kind(result)~="tuple" or result.n<2 or result.n>5 then P.fail("TypeError","invalid reduction") end
        local fn,args,state,items,pairs=table.unpack(result.data)
        local out=remember(P.call(fn,H.array(item(args)),{}))
        if state~=nil and state~=N then
          state=item(state)
          local setter=H.get(out,"__setstate__")
          if setter~=N then H.call(setter,state)
          else
            local slots
            if P.kind(state)=="tuple" then state,slots=table.unpack(state.data) end
            if state~=N then H.method(P.attr(out,"__dict__"),"update",state) end
            if slots and slots~=N then
              for name in P.iter(slots) do P.setattr(out,name,P.get(slots,name)) end
            end
          end
        end
        if items and items~=N then
          for v in P.iter(items) do H.method(out,"append",item(v)) end
        end
        if pairs and pairs~=N then
          for pair in P.iter(pairs) do P.set(out,item(P.get(pair,0)),item(P.get(pair,1))) end
        end
        return out
      end
      local out = remember(P.instance(obj.cls))
      if obj.attributes then
        out.attributes = memo and clone(obj.attributes,memo) or P.dict_copy(obj.attributes)
      end
      if obj.storage then out.storage = clone(obj.storage,memo) end
      if obj.slots then
        out.slots = {}
        for k,v in pairs(obj.slots) do out.slots[k] = item(v) end
      end
      return out
    elseif tag == "dict" then
      local out = remember(P.dict())
      for k in P.iter(obj) do P.set(out,item(k),item(P.get(obj,k))) end
      return out
    elseif tag == "list" or tag == "set" then
      local out = remember(tag == "list" and P.list({}) or P.setof({}))
      for v in P.iter(obj) do P.push(out,item(v)) end
      return out
    elseif tag == "tuple" and memo then
      local data,changed = {},false
      for v in P.iter(obj) do
        local x = item(v)
        if x ~= v then changed = true end
        data[#data+1] = x
      end
      if P.has(memo,key) then return P.get(memo,key) end
      if changed then return remember(P.tuple(data)) end
    elseif tag == "bytearray" then return remember(H.call(B.bytearray,obj)) end
    return obj
  end
  function clone(obj,memo)
    local key=H.call(B.id,obj)
    if memo and P.has(memo,key) then return P.get(memo,key) end
    local out=construct(obj,memo,key)
    if memo and out~=obj then
      local id=H.call(B.id,memo)
      local keep=P.lookup(memo,id)
      if not keep then
        keep=P.list({})
        P.set(memo,id,keep)
      end
      P.push(keep,obj)
    end
    return out
  end
  G.replace = P.native(function(a,k)
    if #a ~= 1 then P.bad_call(a, nil, 1, 1) end
    local hook = P.special(a[1],"__replace__")
    if not hook then P.fail("TypeError","replace() does not support "..P.type_name(a[1]).." objects") end
    return P.call(hook,{},k)
  end)
  G.copy = P.native(function(a) return clone(a[1]) end)
  G.deepcopy = P.native(function(a,kw)
    local memo = H.options(kw).memo or a[2]
    if not memo or memo == N then memo = P.dict() end
    return clone(a[1],memo)
  end)
end
return M
