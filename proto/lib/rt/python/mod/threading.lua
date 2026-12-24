-- SPDX-License-Identifier: MIT
-- PROVISIONAL green threads. Synchronization needs no atomic host operations.
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
local M = {}
function M.init(P, G)
  local S = R.need("python/scheduler")(P)
  local H = R.need("python/stdlib")(P)
  local N,B,nativeMethod,f = P.none,P.builtins,P.native_method,P.native
  local function check(ok,msg)
    if not ok then P.fail("RuntimeError",msg) end
  end
  local function noop() return N end
  local function defineClassNamespace(name)
    local ns = {}
    G[name] = H.class(name,ns)
    return ns
  end
  local thread = defineClassNamespace("Thread")
  for _,key in ipairs({"name","daemon","ident","native_id"}) do
    local get = f(function(a) return a[1].attrs[key] end)
    local set
    if key == "daemon" or key == "name" then
      set = f(function(a)
        if key == "daemon" then
          check(a[1].attrs.ident == N,"cannot set daemon status of active thread")
          a[1].attrs.daemon = a[2]
        else
          a[1].attrs.name = P.show(a[2])
        end
        return N
      end)
    end
    thread[key] = H.call(B.property,get,set)
  end
  local main = P.instance(G.Thread)
  main.attrs = {name="MainThread",ident=1,native_id=1,daemon=false}
  main.alive = true
  local live,serial,names = {main},1,0
  local function current()
    return S.current and S.current.thread or main
  end
  G.current_thread = f(current)
  G.main_thread = f(function() return main end)
  G.get_ident = f(function() return current().attrs.ident end)
  G.get_native_id = G.get_ident
  G.active_count = f(function() return #live end)
  G.enumerate = f(function() return P.list({table.unpack(live)}) end)
  G.settrace,G.setprofile = f(noop),f(noop)
  local Hook = H.class("ExceptHookArgs",{})
  G.excepthook = f(function(a)
    local info = a[1].attrs
    if not P.matches(info.exc_value,B.SystemExit) then
      vp.write(2,"Exception in thread "..info.thread.attrs.name..":\n"..P.diagnostic(info.exc_value).."\n")
    end
    return N
  end)
  local function init(t,group,target,name,args,kwargs,daemon)
    if group ~= nil and group ~= N then P.fail("AssertionError","group argument must be None for now") end
    if daemon == nil or daemon == N then daemon = current().attrs.daemon end
    if name == nil or not P.truth(name) then
      names = names+1
      name = "Thread-"..names
      if target and target ~= N then
        local label = H.get(target,"__name__")
        if label ~= N then name = name.." ("..label..")" end
      end
    end
    t.attrs.name,t.attrs.daemon = P.show(name),daemon
    t.attrs.ident,t.attrs.native_id = N,N
    t.target,t.args,t.kwargs = target,args,kwargs
    return N
  end
  thread.__init__ = nativeMethod(function(a,k)
    return init(S.args(a,k,{"self","group","target","name","args","kwargs","daemon"},1,6))
  end)
  thread.run = S.unary(function(a)
    local t = a[1]
    if t.target ~= nil and t.target ~= N then
      local kw = {}
      if t.kwargs ~= nil and t.kwargs ~= N then P.keyword(kw,nil,t.kwargs) end
      local args = {}
      if t.args ~= nil then args = H.array(t.args) end
      P.call(t.target,args,kw)
    end
    return N
  end)
  local function start(t)
    check(t.attrs.ident == N,"threads can only be started once")
    serial = serial+1
    t.attrs.ident,t.attrs.native_id,t.alive = serial,serial,true
    live[#live+1] = t
    S.spawn(function()
      local ok,err = P.pcall(H.method,t,"run")
      if not ok then
        if not P.is_exception(err) then error(err,0) end
        local info = P.instance(Hook)
        info.attrs = {exc_type=err.cls,exc_value=err,exc_traceback=P.attr(err,"__traceback__"),thread=t}
        H.call(P.attr(P.import_module("threading",0),"excepthook"),info)
      end
      t.alive = false
      for i,x in ipairs(live) do
        if x == t then
          table.remove(live,i)
          break
        end
      end
    end,t)
    return N
  end
  thread.start = nativeMethod(function(a,k) return start(S.args(a,k,{"self"},1)) end)
  thread.join = nativeMethod(function(a,k)
    local t,timeout = S.args(a,k,{"self","timeout"},1)
    check(t.attrs.ident ~= N,"cannot join thread before it is started")
    check(t ~= current(),"cannot join current thread")
    S.wait(function() return not t.alive end,timeout)
    return N
  end)
  thread.is_alive = S.unary(function(a) return a[1].alive or false end)

  local function context(ns)
    ns.__enter__ = S.unary(function(a) return H.method(a[1],"acquire") end)
    ns.__exit__ = nativeMethod(function(a) return H.method(a[1],"release") end)
  end
  local function acquire(a,k,ready,lock)
    local x,block,timeout = S.args(a,k,{"self","blocking","timeout"},1)
    block = H.enabled(block)
    if lock then
      if timeout == -1 then timeout = nil
      elseif timeout ~= nil then
        if type(timeout) ~= "number" then
          P.fail("TypeError", "'"..P.type_name(timeout).."' object cannot be interpreted as an integer")
        end
        if timeout < 0 then P.fail("ValueError","timeout value must be positive") end
      end
    end
    if not block then
      if timeout ~= nil and timeout ~= N then P.fail("ValueError","can't specify timeout for non-blocking acquire") end
      return ready()
    end
    return S.wait(ready,timeout)
  end
  for _,name in ipairs({"Lock","RLock"}) do
    local ns = defineClassNamespace(name)
    context(ns)
    ns.locked = S.unary(function(a) return a[1].owner ~= nil end)
    ns.acquire = nativeMethod(function(a,k)
      local x,who = a[1],current()
      local function ready() return not x.owner or name == "RLock" and x.owner == who end
      if not acquire(a,k,ready,true) then return false end
      x.owner,x.depth = who,(x.depth or 0)+1
      return true
    end)
    ns.release = S.unary(function(a)
      local x = a[1]
      check(x.owner and (name == "Lock" or x.owner == current()),name == "Lock" and "release unlocked lock" or "cannot release un-acquired lock")
      x.depth = x.depth-1
      if x.depth == 0 then x.owner = nil end
      return N
    end)
  end
  local sem = defineClassNamespace("Semaphore")
  G.BoundedSemaphore = P.class("BoundedSemaphore",{G.Semaphore},{})
  context(sem)
  sem.__init__ = nativeMethod(function(a,k)
    local x,v = S.args(a,k,{"self","value"},1)
    v = H.optional(v,1)
    if type(v) ~= "number" then
      P.fail("TypeError", "'<' not supported between instances of '"..P.type_name(v).."' and 'int'")
    end
    if v < 0 then P.fail("ValueError","semaphore initial value must be >= 0") end
    x.value,x.limit = v,v
    return N
  end)
  sem.acquire = nativeMethod(function(a,k)
    local x = a[1]
    if not acquire(a,k,function() return x.value > 0 end) then return false end
    x.value = x.value-1
    return true
  end)
  sem.release = nativeMethod(function(a,k)
    local x,n = S.args(a,k,{"self","n"},1)
    n = H.optional(n,1)
    if math.type(n) ~= "integer" then
      P.fail("TypeError", "'<' not supported between instances of '"..P.type_name(n).."' and 'int'")
    end
    if n < 1 then P.fail("ValueError","n must be one or more") end
    if P.isinstance(x,G.BoundedSemaphore) and x.value+n > x.limit then P.fail("ValueError","Semaphore released too many times") end
    x.value = x.value+n
    return N
  end)

  local event = defineClassNamespace("Event")
  event.is_set = S.unary(function(a) return a[1].flag or false end)
  event.set = S.unary(function(a)
    local x = a[1]
    x.flag,x.generation = true,(x.generation or 0)+1
    return N
  end)
  event.clear = S.unary(function(a)
    a[1].flag = false
    return N
  end)
  event.wait = nativeMethod(function(a,k)
    local x,t = S.args(a,k,{"self","timeout"},1)
    local gen = x.generation
    return S.wait(function() return x.flag or gen ~= x.generation end,t)
  end)
  local timer = {}
  G.Timer = P.class("Timer",{G.Thread},timer)
  timer.__init__ = nativeMethod(function(a,k)
    local x,delay,fn,args,kw = S.args(a,k,{"self","interval","function","args","kwargs"},3)
    S.deadline(delay)
    if args == N then args = nil end
    init(x,nil,nil,nil,args,kw)
    x.target = fn
    x.delay,x.attrs.finished = delay,H.call(G.Event)
    return N
  end)
  timer.cancel = S.unary(function(a) return H.method(a[1].attrs.finished,"set") end)
  timer.run = S.unary(function(a)
    local x = a[1]
    if not H.method(x.attrs.finished,"wait",x.delay) then H.call(thread.run,x) end
    return H.method(x.attrs.finished,"set")
  end)

  local cond = defineClassNamespace("Condition")
  context(cond)
  cond.__init__ = nativeMethod(function(a,k)
    local x,lock = S.args(a,k,{"self","lock"},1)
    if lock == nil or lock == N then lock = H.call(G.RLock) end
    if not P.isinstance(lock,G.Lock) and not P.isinstance(lock,G.RLock) then
      P.fail("TypeError", "'"..P.type_name(lock).."' object is not a lock")
    end
    x.lock,x.waiters = lock,{}
    x.attrs.acquire,x.attrs.release = P.attr(lock,"acquire"),P.attr(lock,"release")
    return N
  end)
  local function owned(x)
    return x.lock.owner == current() or P.isinstance(x.lock,G.Lock) and x.lock.owner
  end
  local function wait(x,t)
    check(owned(x),"cannot wait on un-acquired lock")
    S.deadline(t)
    local token,depth = {},x.lock.depth
    table.insert(x.waiters,token)
    x.lock.owner,x.lock.depth = nil,0
    local ok = S.wait(function() return token.done end,t)
    if not ok then
      for i,v in ipairs(x.waiters) do
        if v == token then
          table.remove(x.waiters,i)
          break
        end
      end
    end
    H.method(x.lock,"acquire")
    x.lock.depth = depth
    return ok
  end
  cond.wait = nativeMethod(function(a,k) return wait(S.args(a,k,{"self","timeout"},1)) end)
  cond.wait_for = nativeMethod(function(a,k)
    local x,p,t = S.args(a,k,{"self","predicate","timeout"},2)
    local endtime = S.deadline(t)
    local v = H.call(p)
    while not P.truth(v) and vp.now() < endtime do
      wait(x,endtime-vp.now())
      v = H.call(p)
    end
    return v
  end)
  local function notify(x,n)
    check(owned(x),"cannot notify on un-acquired lock")
    for i=1,math.min(#x.waiters,n) do table.remove(x.waiters,1).done = true end
    return N
  end
  cond.notify = nativeMethod(function(a,k)
    local x,n = S.args(a,k,{"self","n"},1)
    if n ~= nil and math.type(n) ~= "integer" then
      P.fail("TypeError", "'"..P.type_name(n).."' object cannot be interpreted as an integer")
    end
    return notify(x,n or 1)
  end)
  cond.notify_all = S.unary(function(a) return notify(a[1],math.huge) end)

  local barrier = defineClassNamespace("Barrier")
  G.BrokenBarrierError = P.class("BrokenBarrierError",{B.RuntimeError},{})
  barrier.__init__ = nativeMethod(function(a,k)
    local x,n,action,t = S.args(a,k,{"self","parties","action","timeout"},2)
    if math.type(n) ~= "integer" then
      P.fail("TypeError", "'<' not supported between instances of '"..P.type_name(n).."' and 'int'")
    end
    x.attrs.parties,x.attrs.n_waiting,x.attrs.broken = n,0,false
    x.round,x.action,x.timeout = {},action,t
    return N
  end)
  local function advance(x,failed,broken)
    x.round.done,x.round.failed = true,failed
    x.round,x.attrs.n_waiting,x.attrs.broken = {},0,broken
    return N
  end
  barrier.abort = S.unary(function(a) return advance(a[1],true,true) end)
  barrier.reset = S.unary(function(a) return advance(a[1],true,false) end)
  barrier.wait = nativeMethod(function(a,k)
    local x,t = S.args(a,k,{"self","timeout"},1)
    if t == nil or t == N then t = x.timeout end
    S.deadline(t)
    local r,i = x.round,x.attrs.n_waiting
    if x.attrs.broken then raiseConstructed(P,H,G.BrokenBarrierError) end
    x.attrs.n_waiting = i+1
    if i+1 == x.attrs.parties then
      if x.action ~= nil and x.action ~= N then
        local ok,err = pcall(H.call,x.action)
        if not ok then
          advance(x,true,true)
          error(err,0)
        end
      end
      advance(x,false,false)
    elseif not S.wait(function() return r.done end,t) then
      advance(x,true,true)
    end
    if r.failed then raiseConstructed(P,H,G.BrokenBarrierError) end
    return i
  end)

  local storage = defineClassNamespace("local")
  local function data(x)
    x.locals = x.locals or setmetatable({},{__mode="k"})
    local t = current()
    x.locals[t] = x.locals[t] or P.dict()
    return x.locals[t]
  end
  local missing = {}
  storage.__getattr__ = nativeMethod(function(a)
    local d = data(a[1])
    if a[2] == "__dict__" then return d end
    local v = P.lookup(d,a[2])
    if v == nil then P.fail("AttributeError",a[2]) end
    return v
  end)
  storage.__setattr__ = nativeMethod(function(a)
    if a[2] == "__dict__" then P.fail("AttributeError","attribute '__dict__' of 'local' objects is not writable") end
    P.set(data(a[1]),a[2],a[3])
    return N
  end)
  storage.__delattr__ = nativeMethod(function(a)
    if P.pop(data(a[1]),a[2],missing) == missing then P.fail("AttributeError",a[2]) end
    return N
  end)
end
return M
