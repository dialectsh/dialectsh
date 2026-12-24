-- SPDX-License-Identifier: MIT
-- Python imports weakref for weak references, proxies and finalizers.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N = P.builtins,P.none
  local nativeMethod = P.native_method
  local refs = setmetatable({},{__mode="kv"})
  local proxies = setmetatable({},{__mode="kv"})
  P.weak_refs = refs
  local pending = setmetatable({},{__mode="k"})
  local targets = setmetatable({},{__mode="kv"})
  local serial = 0
  function P.collect_refs()
    P.weak_dirty = false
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
      local callback = ref.callback
      ref.callback = N
      local ok,err = P.pcall(H.call,callback,ref)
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
  -- Collapse a batch of explicit deletions into one collection on the next
  -- observation. A callback can read its own reference during dispatch.
  local function refresh()
    if P.weak_dirty then
      collectgarbage("collect")
      P.collect_refs()
    end
  end
  ns.__callback__ = H.call(B.property,P.native(function(a)
    refresh()
    return a[1].callback
  end))
  local function register(a,k,proxy)
    if #k > 0 or #a < 1 or #a > 2 then P.bad_call(a, k, 1, 2) end
    local target,callback = a[1],H.optional(a[2],N)
    local instance = P.kind(target) == "instance"
    local unsupported = instance and target.cls.order and not target.cls.weakref
    if instance and (target.cls == B.object or target.cls == B.staticmethod or target.cls == B.classmethod or target.cls == B.property
        or target.cls == G.ProxyType or target.cls == G.CallableProxyType or target.cls == G.ref) then unsupported = true end
    if unsupported or not instance and P.kind(target) ~= "function" and not P.is_type(target)
      and P.kind(target) ~= "alias" and P.kind(target) ~= "set" and P.kind(target) ~= "generator"
      and not (P.kind(target) == "iterator" and target.weakref)
      and not (P.kind(target) == "union" and target.typing)
      and not (P.kind(target) == "native" and not target.descriptor) then
      P.fail("TypeError","cannot create weak reference to '"..P.typeof(target).name.."' object")
    end
    local cache = proxy and proxies or refs
    if callback == N and cache[target] then return cache[target] end
    local obj = P.instance(proxy or G.ref)
    targets[obj],obj.callback = target,callback
    if callback == N then
      cache[target] = obj
    else
      serial = serial+1
      pending[obj] = serial
    end
    return obj
  end
  -- Callback-free references precede proxies, followed by callback-bearing
  -- handles from newest to oldest. Do not retain the handles in a strong index.
  for _,name in ipairs({"getweakrefs","getweakrefcount"}) do
    G[name] = P.native(function(a,k)
      if #k ~= 0 or #a ~= 1 then P.bad_call(a, k, 1, 1) end
      refresh()
      local value,items = a[1],{}
      items[1] = refs[value]
      items[#items+1] = proxies[value]
      local callbacks = {}
      for handle in pairs(pending) do
        if targets[handle] == value then callbacks[#callbacks+1] = handle end
      end
      if name == "getweakrefcount" then return #items+#callbacks end
      table.sort(callbacks,function(x,y) return pending[x] > pending[y] end)
      table.move(callbacks,1,#callbacks,#items+1,items)
      return P.list(items)
    end)
  end
  G.ref.constructor = P.native(register)
  ns.__call__ = nativeMethod(function(a,k)
    if #a ~= 1 or #k > 0 then P.bad_call(a, k, 1, 1) end
    refresh()
    return targets[a[1]] or N
  end)
  ns.__hash__ = nativeMethod(function(a)
    refresh()
    local obj = a[1]
    if obj.hash then return obj.hash end
    if not targets[obj] then P.fail("TypeError","weak object has gone away") end
    obj.hash = H.call(B.hash,targets[obj])
    return obj.hash
  end)
  ns.__eq__ = nativeMethod(function(a)
    refresh()
    if not P.isinstance(a[2],G.ref) then return P.notimpl end
    if not targets[a[1]] or not targets[a[2]] then return a[1] == a[2] end
    return P.eq(targets[a[1]],targets[a[2]])
  end)
  local function target(proxy)
    refresh()
    local value = targets[proxy]
    if value == nil then P.fail("ReferenceError","weakly-referenced object no longer exists") end
    return value
  end
  local function proxy_class(name,callable)
    local methods = {
      __hash__=N,
      __getattribute__=P.checked_method(2,function(x,key) return P.attr(target(x),key) end),
      __setattr__=P.checked_method(3,function(x,key,v) P.setattr(target(x),key,v); return N end),
      __delattr__=P.checked_method(2,function(x,key) P.delattr(target(x),key); return N end),
      __str__=P.checked_method(1,function(x) return P.str_object(target(x)) end),
      __bool__=P.checked_method(1,function(x) return P.truth(target(x)) end),
      __len__=P.checked_method(1,function(x) return H.call(B.len,target(x)) end),
      __getitem__=P.checked_method(2,function(x,key) return P.get(target(x),key) end),
      __iter__=P.checked_method(1,function(x) return H.call(B.iter,target(x)) end),
      __eq__=P.checked_method(2,function(x,y) return P.eq(target(x),targets[y] or y) end),
    }
    if callable then
      methods.__call__=nativeMethod(function(a,k)
        return P.call(target(a[1]),{table.unpack(a,2)},k)
      end)
    end
    methods.__module__ = "weakref"
    methods.__qualname__ = name
    local cls=P.class(name,{},methods)
    cls.constructor=P.native(function() P.fail("TypeError", "cannot create 'weakref."..name.."' instances") end)
    return cls
  end
  G.ProxyType=proxy_class("ProxyType",false)
  G.CallableProxyType=proxy_class("CallableProxyType",true)
  P.weak_proxy_target = function(obj)
    if obj.cls == G.ProxyType or obj.cls == G.CallableProxyType then return target(obj) end
    return obj
  end
  G.ProxyTypes=P.tuple({G.ProxyType,G.CallableProxyType})
  G.proxy=P.native(function(a,k)
    if #a == 0 then P.bad_call(a, nil, 1) end
    return register(a,k,H.call(B.callable,a[1]) and G.CallableProxyType or G.ProxyType)
  end)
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
