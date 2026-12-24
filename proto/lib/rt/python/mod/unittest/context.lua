-- SPDX-License-Identifier: MIT
-- unittest installs cleanup hooks and asynchronous test support here.
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local M = {}
function M.install(P, G, H, bindOptions, methods)
  local B,N,nativeMethod=P.builtins,P.none,P.native_method
  local function classmethod(f) return H.call(B.classmethod,P.native(f)) end
  local module=P.list({})
  G._module_cleanups=module
  methods._class_cleanups=P.list({})
  methods.__init_subclass__=classmethod(function(a,k)
    bindOptions(a,k,"cls",1)
    a[1].namespace._class_cleanups=P.list({})
    return N
  end)
  local function queue(owner)
    if owner==module then return module end
    if P.kind(owner)=="class" then
      local ns=owner.namespace
      ns._class_cleanups=ns._class_cleanups or P.list({})
      return ns._class_cleanups
    end
    return P.attr(owner,"_cleanups")
  end
  local function push(a,k)
    if #a<2 then P.bad_call(a, nil, 2) end
    local entry=P.tuple({a[2],P.tuple({table.unpack(a,3)}),P.call(B.dict,{},k)})
    return H.method(queue(a[1]),"append",entry)
  end
  local function pop(q)
    local f,args,opts=table.unpack(H.method(q,"pop").data)
    local k={}
    for key in P.iter(opts) do table.insert(k,{key,P.get(opts,key)}) end
    return P.call(f,H.array(args),k)
  end
  local function drain(owner)
    local q,errors=queue(owner),{}
    while P.truth(q) do
      local ok,e=P.pcall(pop,q)
      if not ok then
        if not P.is_exception(e) or P.matches(e,B.KeyboardInterrupt) then error(e,0) end
        table.insert(errors,P.tuple({P.typeof(e),e,H.get(e,"__traceback__")}))
      end
    end
    return errors
  end
  methods.addCleanup=nativeMethod(push)
  methods.addClassCleanup=classmethod(push)
  methods.doClassCleanups=classmethod(function(a,k)
    bindOptions(a,k,"cls",1)
    local owner=a[1]
    local errors=P.list(drain(owner))
    if owner.order then P.setattr(owner,"tearDown_exceptions",errors)
    else
      owner.namespace.tearDown_exceptions=errors
      owner.cache.tearDown_exceptions=nil
    end
    return N
  end)
  G.addModuleCleanup=P.native(function(a,k) return push({module,table.unpack(a)},k) end)
  G.doModuleCleanups=P.native(function(a,k)
    checkPositional(P, a, k, 0)
    local errors=drain(module)
    if errors[1] then P.raise(errors[1].data[2]) end
    return N
  end)
  local function asyncio() return P.import_module("asyncio",0) end
  local function finish(t,x)
    if t.asyncLoop and H.call(P.attr(asyncio(),"iscoroutine"),x) then
      -- Every coroutine of an asynchronous test runs in the test's one context, as CPython's runner does.
      local task=P.call(P.attr(t.asyncLoop,"create_task"),{x},{{"context",t.asyncContext or N}})
      return H.method(t.asyncLoop,"run_until_complete",task)
    end
    return x
  end
  local function enter(a,k,async)
    local cm=bindOptions(a,k,"owner cm",2,2).cm
    if #a~=2 then P.bad_call(a, nil, 2, 2) end
    local cls=P.typeof(cm)
    local start=H.get(cls,async and "__aenter__" or "__enter__")
    local stop=H.get(cls,async and "__aexit__" or "__exit__")
    if start==N or stop==N then
      local protocol=async and "asynchronous context manager" or "context manager"
      P.fail("TypeError","object does not support the "..protocol.." protocol")
    end
    local value=H.call(start,cm)
    if async then value=P.await(value) end
    push({a[1],stop,cm,N,N,N},{})
    return value
  end
  G.enterModuleContext=P.native(function(a,k) return enter({module,table.unpack(a)},k) end)
  methods.enterContext=nativeMethod(enter)
  methods.enterClassContext=classmethod(enter)
  local A={addAsyncCleanup=nativeMethod(push),loop_factory=N}
  G.IsolatedAsyncioTestCase=P.class("IsolatedAsyncioTestCase",{G.TestCase},A)
  A._tearDownAsyncioRunner=nativeMethod(function(a)
    if a[1].asyncLoop then H.method(a[1].asyncLoop,"close") end
    return N
  end)
  A.enterAsyncContext=nativeMethod(function(a,k)
    return P.native_coroutine(function() return enter(a,k,true) end)
  end)
  for _,key in ipairs({"asyncSetUp","asyncTearDown"}) do
    A[key]=nativeMethod(function() return N end)
  end
  return finish,pop,function(t)
    if P.isinstance(t,G.IsolatedAsyncioTestCase) then
      local factory=P.attr(t,"loop_factory")
      if factory==N then factory=P.attr(asyncio(),"new_event_loop") end
      t.asyncLoop=H.call(factory)
      t.asyncContext=H.call(P.attr(P.import_module("contextvars",0),"copy_context"))
      t.outerContext=P.swap_context(t.asyncContext)
    end
  end,function(t)
    if t.asyncLoop then H.method(t.asyncLoop,"close") end
    if t.asyncContext then
      P.swap_context(t.outerContext)
      t.asyncContext,t.outerContext=nil,nil
    end
  end
end
return M
