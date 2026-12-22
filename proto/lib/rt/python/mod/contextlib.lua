-- SPDX-License-Identifier: MIT
-- Python imports contextlib for context managers and exit stacks.
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N,nativeMethod = P.builtins,P.none,P.native_method
  local meta = P.attr(P.import_module("abc",0),"ABCMeta")
  for _,async in ipairs({false,true}) do
    local name = async and "AbstractAsyncContextManager" or "AbstractContextManager"
    local enter = async and "__aenter__" or "__enter__"
    local exit = async and "__aexit__" or "__exit__"
    local function result(value,key)
      if async then return P.async_call({name=key},function() return value end) end
      return value
    end
    local ns = {__module__="contextlib"}
    ns[enter] = nativeMethod(function(a) return result(a[1],enter) end)
    ns[exit] = nativeMethod(function() return result(N,exit) end)
    ns[exit].abstract = true
    ns.__class_getitem__ = H.call(B.classmethod,P.native(function(a) return P.alias(a[1],a[2]) end))
    local cls = P.class(name,{},ns,nil,meta)
    cls.protocol = function(c) return H.get(c,enter) ~= N and H.get(c,exit) ~= N end
    G[name] = cls
  end
  local function manager(name,enter,exit,init)
    local ns = {__enter__=nativeMethod(enter),__exit__=nativeMethod(exit)}
    ns.__init__ = nativeMethod(function(a,kw)
      a[1].args = {table.unpack(a,2)}
      if init then init(a,kw) end
      return N
    end)
    G[name] = H.class(name,ns)
    return ns
  end
  local function first(a)
    local x = a[1].args[1]
    if x == nil then return N end
    return x
  end
  manager("nullcontext",first,function() return N end,function(a,kw)
    for _,pair in ipairs(kw) do a[1].args[1] = pair[2] end
  end)
  manager("closing",first,function(a)
    H.method(first(a),"close")
    return N
  end)
  manager("suppress",function() return N end,function(a)
    return a[2] ~= N and H.call(B.issubclass,a[2],P.tuple(a[1].args))
  end)
  for _,channel in ipairs({"stdout","stderr"}) do
    manager("redirect_"..channel,function(a)
      if not P.sys then H.call(B.__import__,"sys") end
      local stack = a[1].stack
      stack[#stack+1] = P.get(P.sys,channel)
      P.set(P.sys,channel,first(a))
      return first(a)
    end,function(a)
      P.set(P.sys,channel,table.remove(a[1].stack))
      return N
    end,function(a) a[1].stack = {} end)
  end
  local gen = H.class("_GeneratorContextManager",{})
  gen.namespace.__enter__ = nativeMethod(function(a)
    local marker = P.dict()
    local x = H.call(B.next,a[1].gen,marker)
    if x == marker then P.fail("RuntimeError","generator didn't yield") end
    return x
  end)
  gen.namespace.__exit__ = nativeMethod(function(a)
    local g,e = a[1].gen,a[3]
    local ok,result
    if e == N then ok,result = pcall(H.call,B.next,g)
    else ok,result = pcall(H.method,g,"throw",e) end
    if ok then
      H.method(g,"close")
      P.fail("RuntimeError","generator didn't stop")
    end
    if result == e then return false end
    if P.is_exception(result) and P.matches(result,B.StopIteration) then return e ~= N end
    error(result,0)
  end)
  gen.namespace.__call__ = nativeMethod(function(a,k)
    checkPositional(P, a, k, 2)
    local source,fn=a[1],a[2]
    return nativeMethod(function(args,kw)
      local obj=P.instance(gen)
      obj.gen=source.create()
      local result=P.with({},obj,function() return P.call(fn,args,kw) end)
      return H.optional(result,N)
    end)
  end)
  G.contextmanager = P.native(function(a)
    return P.wrap_native(nativeMethod(function(args,kw)
      local obj = P.instance(gen)
      obj.create = function() return P.call(a[1],args,kw) end
      obj.gen = obj.create()
      return obj
    end),a[1])
  end)
  local function unwind(a)
    local stack,raised,suppressed = a[1].stack,nil,false
    local typ,err,tb = a[2],a[3],a[4]
    while #stack > 0 do
      local ok,x = pcall(table.remove(stack),typ,err,tb)
      if not ok then
        if not P.is_exception(x) then error(x,0) end
        typ,err,tb,raised = x.cls,x,P.attr(x,"__traceback__"),x
      elseif P.truth(x) then
        typ,err,tb,raised,suppressed = N,N,N,nil,true
      end
    end
    if raised then P.raise(raised) end
    return suppressed and a[2] ~= N
  end
  local stack = manager("ExitStack",function(a) return a[1] end,unwind,function(a) a[1].stack = {} end)
  stack.callback = nativeMethod(function(a,kw)
    table.insert(a[1].stack,function()
      P.call(a[2],{table.unpack(a,3)},kw)
      return false
    end)
    return a[2]
  end)
  stack.push = nativeMethod(function(a)
    local f = P.special(a[2],"__exit__") or a[2]
    table.insert(a[1].stack,function(...) return H.call(f,...) end)
    return a[2]
  end)
  stack.enter_context = nativeMethod(function(a)
    local x = H.method(a[2],"__enter__")
    H.method(a[1],"push",a[2])
    return x
  end)
  stack.close = nativeMethod(function(a)
    unwind({a[1],N,N,N})
    return N
  end)
  stack.pop_all = nativeMethod(function(a)
    local out = H.call(G.ExitStack)
    out.stack,a[1].stack = a[1].stack,{}
    return out
  end)
end
return M
