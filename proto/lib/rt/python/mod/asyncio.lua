-- SPDX-License-Identifier: MIT
-- PROVISIONAL. Awaited primitives yield a predicate and a monotonic deadline.
local M = {}
function M.init(P, G)
  local H,S = R.need("python/stdlib")(P),R.need("python/scheduler")(P)
  local N,B,nativeMethod,f,coro = P.none,P.builtins,P.native_method,P.native,P.native_coroutine
  local Future,Task,Loop,Timeout,Handle = {},{},{},{},{}
  G.Future = H.class("Future",Future)
  G.Task = P.class("Task",{G.Future},Task)
  G.Task.has_dict = true
  G.AbstractEventLoop = H.class("AbstractEventLoop",Loop)
  G.Timeout = H.class("Timeout",Timeout)
  G.Handle = H.class("Handle",Handle)
  G.CancelledError = P.class("CancelledError",{B.BaseException},{})
  G.TimeoutError = B.TimeoutError
  G.ALL_COMPLETED,G.FIRST_COMPLETED,G.FIRST_EXCEPTION = "ALL_COMPLETED","FIRST_COMPLETED","FIRST_EXCEPTION"
  local default,sequence = nil,0
  local function current() return S.current and S.current.task end
  local function running()
    if not current() then P.fail("RuntimeError","no running event loop") end
    return current().loop
  end
  local function iscoroutine(x)
    return type(x) == "table" and x.driver ~= nil and x.driver.flavor == "coroutine" and P.special_raw(x,"__await__") ~= nil
  end
  G.iscoroutine = f(function(a) return iscoroutine(a[1]) end)
  G.iscoroutinefunction = P.attr(P.import_module("inspect",0),"iscoroutinefunction")
  G.get_running_loop = f(running)
  G.current_task = f(function() return current() or N end)
  local function new()
    local loop = P.instance(G.AbstractEventLoop)
    loop.tasks = {}
    return loop
  end
  G.AbstractEventLoop.constructor = f(new)
  G.EventLoop = G.AbstractEventLoop
  G.new_event_loop = f(new)
  G.set_event_loop = f(function(a)
    default = a[1]~=N and a[1] or nil
    return N
  end)
  local policy
  local Policy = H.class("_EventLoopPolicy",{})
  Policy.namespace.get_event_loop = nativeMethod(function()
    return H.call(G.get_event_loop)
  end)
  Policy.namespace.set_event_loop = nativeMethod(function(a)
    return H.call(G.set_event_loop,a[2])
  end)
  Policy.namespace.new_event_loop = nativeMethod(new)
  G.get_event_loop_policy = f(function()
    policy = policy or P.instance(Policy)
    return policy
  end)
  G.set_event_loop_policy = f(function(a)
    policy = a[1]~=N and a[1] or nil
    default = nil
    return N
  end)
  G.get_event_loop = f(function()
    if current() then return running() end
    default = default or new()
    return default
  end)
  local function suspend(ready,deadline)
    return P.yieldval({ready=ready,deadline=deadline})
  end
  local function wait(ready,deadline)
    deadline = deadline or math.huge
    while not ready() do
      if vp.now() >= deadline then return false end
      suspend(ready,deadline)
    end
    return true
  end
  local finish
  local function cancel(x)
    if x.order then return false end
    if not x.coro then
      -- A plain future is done as soon as it is cancelled.
      x.err = H.call(G.CancelledError)
      finish(x)
      return true
    end
    x.cancel = true
    return true
  end
  local function drive(x)
    local driver = x.coro.driver
    local ok,yielded,token
    repeat
      if x.cancel then
        x.cancel = nil
        ok,yielded,token = P.pcall(P.throw_into,driver,H.call(G.CancelledError))
      elseif x.timeout and vp.now() >= x.timeout.deadline then
        x.timeout.expired = true
        x.timeout.deadline = math.huge
        ok,yielded,token = P.pcall(P.throw_into,driver,H.call(G.CancelledError))
      else
        ok,yielded,token = P.pcall(P.resume_generator,driver,"send",N)
      end
      if ok and yielded then
        local delay = type(token) == "table" and token.deadline or 0
        if x.timeout then delay = math.min(delay,x.timeout.deadline) end
        local function ready()
          return x.loop.closed or x.cancel or type(token) ~= "table" or token.ready and token.ready()
        end
        S.pause(ready,delay)
        if not x.loop.running then
          S.wait(function() return x.loop.running or x.loop.closed end)
          if x.loop.closed then return end
        end
      end
    until not ok or not yielded
    if ok then x.value = token
    elseif P.is_exception(yielded) then x.err = yielded
    else error(yielded,0) end
    x.loop.tasks[x] = nil
    finish(x)
  end
  -- A task runs in a copy of the creating context unless it is given one (context=).
  local function schedule(loop,c,context)
    if loop.closed then P.fail("RuntimeError","Event loop is closed") end
    if not iscoroutine(c) then P.fail("TypeError","a coroutine was expected") end
    if context == nil or context == N then
      context = H.call(P.attr(P.import_module("contextvars",0),"copy_context"))
    end
    local x = P.instance(G.Task)
    x.coro,x.loop = c,loop
    loop.tasks[x] = true
    local thread = S.current and S.current.thread
    local job = S.spawn(function()
      local function active() return loop.running or loop.closed end
      while not active() do S.pause(active,math.huge) end
      if not loop.closed then drive(x) end
    end,thread,x)
    job.contextvars = context
    return x
  end
  local function ensure(c)
    if P.isinstance(c,G.Future) then return c end
    return schedule(running(),c)
  end
  G.create_task = f(function(a,k)
    local c,_,context = S.args(a,k,{"coro","name","context"},1,1)
    return schedule(running(),c,context)
  end)
  Loop.create_task = nativeMethod(function(a,k)
    local loop,c,_,context = S.args(a,k,{"self","coro","name","context"},2,2)
    return schedule(loop,c,context)
  end)
  local function result(x)
    if not x.order then P.fail("RuntimeError","Result is not set.") end
    if x.err then P.raise(x.err) end
    return x.value
  end
  local function join(x)
    if current() == x then P.fail("RuntimeError","Task cannot await on itself") end
    local ok,err = pcall(wait,function() return x.order end)
    if not ok then
      cancel(x)
      wait(function() return x.order end)
      error(err,0)
    end
    return result(x)
  end
  Future.__await__ = S.unary(function(a) return P.generator(function() return join(a[1]) end) end)
  Future.cancel = nativeMethod(function(a,k)
    return cancel(S.args(a,k,{"self","msg"},1))
  end)
  Future.cancelled = S.unary(function(a) return a[1].err ~= nil and P.matches(a[1].err,G.CancelledError) end)
  Future.done = S.unary(function(a) return a[1].order ~= nil end)
  Future.result = S.unary(function(a) return result(a[1]) end)
  Future.exception = S.unary(function(a)
    local x = a[1]
    if not x.order or x.err and P.matches(x.err,G.CancelledError) then return result(x) end
    return x.err or N
  end)
  local function run(loop,c,cleanup)
    if current() then P.fail("RuntimeError","This event loop is already running") end
    local x = P.isinstance(c,G.Future) and c or schedule(loop,c)
    if x.loop ~= loop or loop.closed then
      P.fail("RuntimeError",
        loop.closed and "Event loop is closed" or "The future belongs to a different loop than the one specified as the loop argument")
    end
    loop.running = true
    local ok,err = pcall(S.wait,function() return x.order end)
    if not ok then
      loop.running = false
      error(err,0)
    end
    if cleanup then
      for t in pairs(loop.tasks) do cancel(t) end
      S.wait(function() return next(loop.tasks) == nil end)
      loop.closed = true
    end
    loop.running = false
    return result(x)
  end
  G.run = f(function(a,k)
    local c = S.args(a,k,{"main","debug","loop_factory"},1,1)
    return run(new(),c,true)
  end)
  Loop.run_until_complete = nativeMethod(function(a,k)
    return run(S.args(a,k,{"self","future"},2))
  end)
  Loop.close = S.unary(function(a)
    if a[1].running then P.fail("RuntimeError", "Cannot close a running event loop") end
    a[1].closed = true
    return N
  end)
  Loop.is_closed = S.unary(function(a) return a[1].closed or false end)
  Loop.is_running = S.unary(function(a) return a[1].running or false end)
  Loop.time = nativeMethod(function() return vp.now() end)
  local function later(loop,delay,fn,...)
    local deadline,args = S.deadline(delay),{...}
    if not H.call(B.callable,fn) then
      P.fail("TypeError", "a callable object was expected by call_later(), got "..P.repr(fn))
    end
    local h = P.instance(G.Handle)
    h.task = schedule(loop,coro(function()
      wait(function() return false end,deadline)
      return P.call(fn,args,{})
    end))
    return h
  end
  Loop.call_soon = nativeMethod(function(a,k)
    if #a < 2 or #k ~= 0 then P.bad_call(a, k, 2) end
    return later(a[1],0,table.unpack(a,2))
  end)
  Loop.call_later = nativeMethod(function(a,k)
    if #a < 3 or #k ~= 0 or type(a[2]) ~= "number" then
      if #a < 3 or #k ~= 0 then P.bad_call(a, k, 3) end
      P.fail("TypeError","unsupported operand type(s) for +: 'float' and '"..P.type_name(a[2]).."'")
    end
    return later(table.unpack(a))
  end)
  Handle.cancel = S.unary(function(a)
    cancel(a[1].task)
    return N
  end)
  G.sleep = f(function(a,k)
    local delay,value = S.args(a,k,{"delay","result"},1)
    return coro(function()
      if type(delay) ~= "number" then
        P.fail("TypeError", "'<=' not supported between instances of '"..P.type_name(delay).."' and 'int'")
      end
      suspend(nil,S.deadline(delay))
      return H.optional(value,N)
    end)
  end)
  G.to_thread = f(function(a,k)
    if #a == 0 then P.bad_call(a, nil, 1) end
    return coro(function()
      local T = P.attr(P.import_module("threading",0),"Thread")
      local ok,value
      local fn = f(function()
        ok,value = pcall(P.call,a[1],{table.unpack(a,2)},k)
        return N
      end)
      H.method(H.call(T,N,fn),"start")
      wait(function() return ok ~= nil end)
      if not ok then error(value,0) end
      return value
    end)
  end)
  G.timeout = f(function(a,k)
    local delay = S.args(a,k,{"delay"},1)
    local t = P.instance(G.Timeout)
    t.deadline = S.deadline(delay)
    return t
  end)
  Timeout.__aenter__ = S.unary(function(a)
    return coro(function()
      local t,x = a[1],current()
      t.outer = x.timeout
      if not x.timeout or t.deadline < x.timeout.deadline then x.timeout = t end
      return t
    end)
  end)
  Timeout.__aexit__ = nativeMethod(function(a)
    return coro(function()
      current().timeout = a[1].outer
      if a[1].expired and a[2] == G.CancelledError then P.fail("TimeoutError") end
      return false
    end)
  end)
  Timeout.expired = S.unary(function(a) return a[1].expired or false end)
  G.wait_for = f(function(a,k)
    local c,seconds = S.args(a,k,{"fut","timeout"},2)
    return coro(function()
      local deadline = S.deadline(seconds)
      local x = ensure(c)
      local ok,done = pcall(wait,function() return x.order end,deadline)
      if not ok then
        cancel(x)
        wait(function() return x.order end)
        error(done,0)
      end
      if done then return result(x) end
      cancel(x)
      wait(function() return x.order end)
      if x.err and P.matches(x.err,G.CancelledError) then P.fail("TimeoutError") end
      return result(x)
    end)
  end)

  local function tasks(items,only)
    local seen,out = {},{}
    for _,v in ipairs(items) do
      if not P.isinstance(v,G.Future) and (only or not iscoroutine(v)) then
        P.fail("TypeError", "An asyncio.Future, a coroutine or an awaitable is required")
      end
    end
    for i,v in ipairs(items) do
      seen[v] = seen[v] or ensure(v)
      out[i] = seen[v]
    end
    return out
  end
  G.gather = f(function(a,k)
    local flag = S.args({},k,{"return_exceptions"})
    local errors = flag ~= nil and P.truth(flag)
    local items = tasks(a)
    return coro(function()
      wait(function()
        local done = true
        for _,x in ipairs(items) do
          if not x.order then done = false
          elseif x.err and not errors then return true end
        end
        return done
      end)
      local out = {}
      for i,x in ipairs(items) do
        if x.err and not errors then P.raise(x.err) end
        out[i] = x.err or x.value
      end
      return P.list(out)
    end)
  end)
  G.wait = f(function(a,k)
    local fs,t,mode = S.args(a,k,{"fs","timeout","return_when"},1,1)
    if mode ~= nil and mode ~= G.ALL_COMPLETED and mode ~= G.FIRST_COMPLETED and mode ~= G.FIRST_EXCEPTION then
      P.fail("ValueError","Invalid return_when value")
    end
    return coro(function()
      local items = tasks(H.array(fs),true)
      if #items == 0 then P.fail("ValueError","Set of Tasks/Futures is empty.") end
      wait(function()
        local done = true
        for _,x in ipairs(items) do
          if not x.order then done = false
          elseif mode == G.FIRST_COMPLETED or mode == G.FIRST_EXCEPTION and x.err then return true end
        end
        return done
      end,S.deadline(t))
      local done,pending = {},{}
      for _,x in ipairs(items) do table.insert(x.order and done or pending,x) end
      return P.tuple({H.call(B.set,P.list(done)),H.call(B.set,P.list(pending))})
    end)
  end)
  local Completed = {}
  local Iterator = H.class("_AsCompletedIterator",Completed)
  G.as_completed = f(function(a,k)
    local fs,t = S.args(a,k,{"fs","timeout"},1,1)
    local obj = P.instance(Iterator)
    obj.deadline = S.deadline(t)
    obj.items = tasks(H.array(H.call(B.set,fs)))
    obj.left = #obj.items
    return obj
  end)
  Completed.__iter__ = S.unary(function(a) return a[1] end)
  Completed.__aiter__ = Completed.__iter__
  local function take(obj,async)
    if obj.left == 0 then
      if not async then P.fail("StopIteration") end
      return coro(function() P.fail("StopAsyncIteration") end)
    end
    obj.left = obj.left-1
    return coro(function()
      local index
      local function ready()
        index = nil
        for i,x in ipairs(obj.items) do
          if x.order and (not index or x.order < obj.items[index].order) then index = i end
        end
        return index
      end
      if not wait(ready,obj.deadline) then P.fail("TimeoutError") end
      local x = table.remove(obj.items,index)
      if async then return x end
      return result(x)
    end)
  end
  Completed.__anext__ = S.unary(function(a) return take(a[1],true) end)
  Completed.__next__ = S.unary(function(a)
    return take(a[1],false)
  end)
  R.need("python/async_sync")(P,G,wait)
  -- finish(x) marks a task or future done and runs its done callbacks.
  finish = R.need("python/async_future")(P,G,{Future=Future,Loop=Loop,result=result,join=join,cancel=cancel,
    later=later,running=running,schedule=schedule,iscoroutine=iscoroutine,next_order=function()
      sequence = sequence+1
      return sequence
    end})
end
return M
