-- SPDX-License-Identifier: MIT
-- Python imports weakref for weak references, proxies and finalizers.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N = P.builtins,P.none
  local nativeMethod = P.native_method
  local refs = setmetatable({},{__mode="kv"})
  P.weak_refs = refs
  local pending = setmetatable({},{__mode="k"})
  local targets = setmetatable({},{__mode="kv"})
  local serial = 0
  function P.collect_refs()
    local ready = {}
    for ref,order in pairs(pending) do
      if not targets[ref] then
        ready[#ready+1] = {ref=ref,order=order}
        pending[ref] = nil
      end
    end
    table.sort(ready,function(a,b) return a.order > b.order end)
    for _,item in ipairs(ready) do
      local ref = item.ref
      local callback = ref.attrs.__callback__
      ref.attrs.__callback__ = N
      local ok,err = pcall(H.call,callback,ref)
      if not ok then
        if not P.is_exception(err) then error(err,0) end
        P.unraisable(err,callback)
      end
    end
  end
  local ns = {}
  G.ref = P.class("ReferenceType",{},ns)
  G.ReferenceType = G.ref
  ns.__copy__ = nativeMethod(function(a) return a[1] end)
  ns.__deepcopy__ = ns.__copy__
  G.ref.constructor = P.native(function(a)
    local target,callback = a[1],a[2] or N
    local instance = P.kind(target) == "instance"
    local unsupported = instance and target.cls.order and not target.cls.weakref
    if unsupported or not instance and P.kind(target) ~= "function" and not P.is_type(target)
      and P.kind(target) ~= "set" then
      P.fail("TypeError","cannot create weak reference to '"..P.typeof(target).name.."' object")
    end
    if callback == N and refs[target] then return refs[target] end
    local obj = P.instance(G.ref)
    targets[obj],obj.attrs.__callback__ = target,callback
    if callback == N then refs[target] = obj
    else
      serial = serial+1
      pending[obj] = serial
    end
    return obj
  end)
  ns.__call__ = nativeMethod(function(a) return targets[a[1]] or N end)
  ns.__hash__ = nativeMethod(function(a)
    local obj = a[1]
    if obj.hash then return obj.hash end
    if not targets[obj] then P.fail("TypeError","weak object has gone away") end
    obj.hash = H.call(B.hash,targets[obj])
    return obj.hash
  end)
  ns.__eq__ = nativeMethod(function(a)
    if not P.isinstance(a[2],G.ref) then return P.notimpl end
    if not targets[a[1]] or not targets[a[2]] then return a[1] == a[2] end
    return P.eq(targets[a[1]],targets[a[2]])
  end)
  G.proxy = P.native(function(a) return targets[H.call(G.ref,a[1])] end)
  G.WeakSet = B.set
  R.need("python/weak_mappings")(P,G,H)
  local final = {}
  G.finalize = H.class("finalize",final)
  local function invoke(obj)
    if not obj.attrs.alive then return N end
    obj.attrs.alive = false
    local f,args,keys = obj.fn,obj.args,obj.kw
    obj.fn,obj.args,obj.kw,obj.target = nil,nil,nil,nil
    return P.call(f,args,keys)
  end
  final.__init__ = nativeMethod(function(a,k)
    local obj = a[1]
    obj.target = H.call(G.ref,a[2],P.native(function() return invoke(obj) end))
    obj.fn,obj.args,obj.kw = a[3],{table.unpack(a,4)},k
    obj.attrs.alive,obj.attrs.atexit = true,true
    H.method(P.import_module("atexit",0),"register",P.native(function()
      if obj.attrs.atexit then return invoke(obj) end
      return N
    end))
    return N
  end)
  final.__call__ = nativeMethod(function(a) return invoke(a[1]) end)
  final.peek = nativeMethod(function(a)
    local obj = a[1]
    if not obj.attrs.alive then return N end
    local target = targets[obj.target]
    if not target then return N end
    return P.tuple({target,obj.fn,P.tuple(obj.args),P.call(B.dict,{},obj.kw)})
  end)
  final.detach = nativeMethod(function(a)
    local obj = a[1]
    local result = H.method(obj,"peek")
    obj.attrs.alive = false
    obj.fn,obj.args,obj.kw,obj.target = nil,nil,nil,nil
    return result
  end)
end
return M
