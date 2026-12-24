-- SPDX-License-Identifier: MIT
-- PROVISIONAL. Workers retire when there is no queued work.
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
local M = {}
function M.init(P, G)
  local H,S = R.need("python/stdlib")(P),R.need("python/scheduler")(P)
  local B,N,nativeMethod = P.builtins,P.none,P.native_method
  local Thread = P.attr(P.import_module("threading",0),"Thread")
  local named = P.attr(P.import_module("collections",0),"namedtuple")
  local Result = H.call(named,"DoneAndNotDoneFutures","done not_done")
  G.ALL_COMPLETED,G.FIRST_COMPLETED,G.FIRST_EXCEPTION = "ALL_COMPLETED","FIRST_COMPLETED","FIRST_EXCEPTION"
  G.TimeoutError = B.TimeoutError
  G.CancelledError = P.class("CancelledError",{B.Exception},{})
  local future,pool = {},{}
  G.Future = H.class("Future",future)
  G.ThreadPoolExecutor = H.class("ThreadPoolExecutor",pool)
  G.ProcessPoolExecutor = G.ThreadPoolExecutor
  local sequence = 0
  future.__init__ = S.unary(function(a)
    a[1].callbacks = {}
    return N
  end)
  local function callback(fn,x)
    local ok,err = P.pcall(H.call,fn,x)
    if not ok and not P.is_exception(err) then error(err,0) end
  end
  local function complete(x)
    sequence = sequence+1
    x.order,x.running = sequence,false
    for _,fn in ipairs(x.callbacks) do callback(fn,x) end
    x.callbacks = {}
  end
  future.cancel = S.unary(function(a)
    local x = a[1]
    if x.running or x.order then return x.cancelled or false end
    x.cancelled = true
    complete(x)
    return true
  end)
  future.done = S.unary(function(a) return a[1].order ~= nil end)
  future.running = S.unary(function(a) return a[1].running or false end)
  future.cancelled = S.unary(function(a) return a[1].cancelled or false end)
  future.add_done_callback = nativeMethod(function(a,k)
    local x,fn = S.args(a,k,{"self","fn"},2)
    if x.order then callback(fn,x) else table.insert(x.callbacks,fn) end
    return N
  end)
  local function result(x,t,exception)
    if not S.wait(function() return x.order end,t) then P.fail("TimeoutError") end
    if x.cancelled then raiseConstructed(P,H,G.CancelledError) end
    if exception then return x.err or N end
    if x.err then P.raise(x.err) end
    return x.value
  end
  future.result = nativeMethod(function(a,k) return result(S.args(a,k,{"self","timeout"},1)) end)
  future.exception = nativeMethod(function(a,k)
    local x,t = S.args(a,k,{"self","timeout"},1)
    return result(x,t,true)
  end)
  pool.__init__ = nativeMethod(function(a,k)
    local p,n,prefix = S.args(a,k,{"self","max_workers","thread_name_prefix"},1)
    if n == nil or n == N then n = 5 end
    if math.type(n) ~= "integer" then P.fail("TypeError", P.must_be("max_workers","an int",n)) end
    if n <= 0 then P.fail("ValueError","max_workers must be greater than 0") end
    if prefix ~= nil and type(prefix) ~= "string" then
      P.fail("TypeError", P.must_be("thread_name_prefix","str",prefix))
    end
    p.limit,p.prefix,p.pending,p.active = n,prefix or "",{},0
    return N
  end)
  local function submit(p,fn,args,kw)
    if p.closed then P.fail("RuntimeError","cannot schedule new futures after shutdown") end
    local x = H.call(G.Future)
    local function run()
      if x.cancelled then return end
      x.running = true
      local ok,v = P.pcall(P.call,fn,args,kw)
      if ok then x.value = v
      elseif P.is_exception(v) then x.err = v
      else error(v,0) end
      complete(x)
    end
    table.insert(p.pending,{future=x,run=run})
    if p.active < p.limit then
      local worker = P.native(function()
        while #p.pending > 0 do table.remove(p.pending,1).run() end
        p.active = p.active-1
        return N
      end)
      local t = P.call(Thread,{N,worker,p.prefix.."_"..p.active},{{"daemon",false}})
      p.active = p.active+1
      H.method(t,"start")
    end
    return x
  end
  pool.submit = nativeMethod(function(a,k)
    if #a < 2 then P.bad_call(a, nil, 2) end
    return submit(a[1],a[2],{table.unpack(a,3)},k)
  end)
  pool.map = nativeMethod(function(a,k)
    if #a < 3 then P.bad_call(a, nil, 3) end
    local timeout = S.args({},k,{"timeout","chunksize"})
    local deadline = S.deadline(timeout)
    local fs,i = {},0
    for row in P.iter(H.call(B.zip,table.unpack(a,3))) do
      fs[#fs+1] = submit(a[1],a[2],H.array(row),{})
    end
    return P.iterator(function()
      i = i+1
      if fs[i] then return result(fs[i],deadline-vp.now()) end
    end)
  end)
  local function shutdown(p,wait,cancel)
    wait,cancel = H.enabled(wait),cancel ~= nil and P.truth(cancel)
    p.closed = true
    if cancel then
      local pending = p.pending
      p.pending = {}
      for _,work in ipairs(pending) do H.method(work.future,"cancel") end
    end
    if wait then S.wait(function() return p.active == 0 end) end
    return N
  end
  pool.shutdown = nativeMethod(function(a,k) return shutdown(S.args(a,k,{"self","wait","cancel_futures"},1,2)) end)
  pool.__enter__ = S.unary(function(a) return a[1] end)
  pool.__exit__ = nativeMethod(function(a) return shutdown(a[1]) end)

  local function collect(fs)
    local items,seen = {},{}
    for x in P.iter(fs) do
      if not P.isinstance(x,G.Future) then
        P.fail("TypeError", "'"..P.type_name(x).."' object has no attribute '_condition'")
      end
      if not seen[x] then items[#items+1] = x end
      seen[x] = true
    end
    return items
  end
  G.wait = P.native(function(a,k)
    local fs,t,mode = S.args(a,k,{"fs","timeout","return_when"},1)
    local items = collect(fs)
    S.wait(function()
      local all = true
      for _,x in ipairs(items) do
        if not x.order then all = false
        elseif mode == G.FIRST_COMPLETED or mode == G.FIRST_EXCEPTION and x.err then return true end
      end
      return all
    end,t)
    local done,pending = {},{}
    for _,x in ipairs(items) do table.insert(x.order and done or pending,x) end
    return H.call(Result,H.call(B.set,P.list(done)),H.call(B.set,P.list(pending)))
  end)
  G.as_completed = P.native(function(a,k)
    local fs,t = S.args(a,k,{"fs","timeout"},1)
    local items,deadline = collect(fs),S.deadline(t)
    return P.iterator(function()
      if #items == 0 then return end
      local index
      local function ready()
        for i,x in ipairs(items) do
          if x.order and (not index or x.order < items[index].order) then index = i end
        end
        return index
      end
      if not S.wait(ready,deadline-vp.now()) then
        P.fail("TimeoutError", "not all of the futures finished in time")
      end
      return table.remove(items,index)
    end)
  end)
end
return M
