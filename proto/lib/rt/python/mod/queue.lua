-- SPDX-License-Identifier: MIT
-- Python imports queue for FIFO, LIFO and priority queues.
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N = P.builtins,P.none
  local S = R.need("python/scheduler")(P)
  local heap = P.import_module("heapq",0)
  local ns,nativeMethod = {},P.native_method
  G.Empty = P.class("Empty",{B.Exception},{})
  G.Full = P.class("Full",{B.Exception},{})
  G.Queue = H.class("Queue",ns)
  G.SimpleQueue = P.class("SimpleQueue",{G.Queue},{})
  G.LifoQueue = P.class("LifoQueue",{G.Queue},{})
  G.PriorityQueue = P.class("PriorityQueue",{G.Queue},{})
  ns.__init__ = nativeMethod(function(a,k)
    local q,size = S.args(a,k,{"self","maxsize"},1)
    if P.isinstance(q,G.SimpleQueue) and size ~= nil then
      P.fail("TypeError", "SimpleQueue() takes no arguments")
    end
    q.items = P.list({})
    q.attrs.maxsize = H.optional(size,0)
    q.attrs.unfinished_tasks = 0
    q.attrs.queue = q.items
    return N
  end)
  ns.qsize = S.unary(function(a) return a[1].items.n end)
  ns.empty = S.unary(function(a) return a[1].items.n == 0 end)
  local function full(q) return q.attrs.maxsize > 0 and q.items.n >= q.attrs.maxsize end
  ns.full = S.unary(function(a) return full(a[1]) end)
  local function block_until(ready,block,t,err)
    if H.enabled(block) then
      if t ~= nil and t ~= N then
        S.deadline(t)
        if t < 0 then P.fail("ValueError","'timeout' must be a non-negative number") end
      end
      if S.wait(ready,t) then return end
    elseif ready() then return end
    raiseConstructed(P,H,err)
  end
  local function put(q,x,block,t)
    if q.attrs.maxsize > 0 then block_until(function() return not full(q) end,block,t,G.Full) end
    if P.isinstance(q,G.PriorityQueue) then H.method(heap,"heappush",q.items,x)
    else H.method(q.items,"append",x) end
    q.attrs.unfinished_tasks = q.attrs.unfinished_tasks+1
    return N
  end
  local function get(q,block,t)
    block_until(function() return q.items.n > 0 end,block,t,G.Empty)
    if P.isinstance(q,G.PriorityQueue) then return H.method(heap,"heappop",q.items) end
    return H.method(q.items,"pop",P.isinstance(q,G.LifoQueue) and -1 or 0)
  end
  ns.put = nativeMethod(function(a,k) return put(S.args(a,k,{"self","item","block","timeout"},2)) end)
  ns.get = nativeMethod(function(a,k) return get(S.args(a,k,{"self","block","timeout"},1)) end)
  ns.put_nowait = nativeMethod(function(a,k)
    local q,x = S.args(a,k,{"self","item"},2)
    return put(q,x,false)
  end)
  ns.get_nowait = nativeMethod(function(a,k)
    local q = S.args(a,k,{"self"},1)
    return get(q,false)
  end)
  ns.task_done = S.unary(function(a)
    local attrs = a[1].attrs
    if attrs.unfinished_tasks == 0 then P.fail("ValueError","task_done() called too many times") end
    attrs.unfinished_tasks = attrs.unfinished_tasks-1
    return N
  end)
  ns.join = S.unary(function(a)
    S.wait(function() return a[1].attrs.unfinished_tasks == 0 end)
    return N
  end)
end
return M
