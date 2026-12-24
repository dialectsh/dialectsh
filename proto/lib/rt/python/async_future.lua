-- SPDX-License-Identifier: MIT
-- PROVISIONAL asyncio futures: Future (the base of Task), done callbacks, loop.create_future,
-- ensure_future and isfuture. A future is done once it has an order number, like a task.
return function(P, G, A)
  local H = R.need("python/stdlib")(P)
  local S = P.scheduler
  local N, B, nativeMethod = P.none, P.builtins, P.native_method
  local Future, Loop = A.Future, A.Loop
  G.InvalidStateError = P.class("InvalidStateError", {B.Exception}, {__module__ = "asyncio"}, {})
  local function invalid(text) P.raise(H.call(G.InvalidStateError, text)) end
  local function finish(x)
    x.order = A.next_order()
    local callbacks = x.callbacks or {}
    x.callbacks = nil
    if x.loop.closed then return end
    for _, fn in ipairs(callbacks) do A.later(x.loop, 0, fn, x) end
  end
  Future._asyncio_future_blocking = false
  Future.__init__ = nativeMethod(function(a, k)
    local x, loop = S.args(a, k, {"self", "loop"}, 1, 1)
    if loop == nil or loop == N then loop = H.call(G.get_event_loop) end
    x.loop = loop
    return N
  end)
  Future.__iter__ = Future.__await__
  Future.get_loop = S.unary(function(a) return a[1].loop end)
  local function settle(x)
    if x.coro then P.fail("RuntimeError", "Task does not support set_result operation") end
    if x.order then invalid("invalid state") end
  end
  Future.set_result = nativeMethod(function(a, k)
    local x, value = S.args(a, k, {"self", "result"}, 2)
    settle(x)
    x.value = value
    finish(x)
    return N
  end)
  Future.set_exception = nativeMethod(function(a, k)
    local x, err = S.args(a, k, {"self", "exception"}, 2)
    settle(x)
    if P.exception_class(err) then err = P.call(err, {}, {}) end
    if not P.is_exception(err) then P.fail("TypeError", "invalid exception object") end
    if P.matches(err, B.StopIteration) then
      P.fail("TypeError", "StopIteration interacts badly with generators and cannot be raised into a Future")
    end
    x.err = err
    finish(x)
    return N
  end)
  Future.add_done_callback = nativeMethod(function(a, k)
    local x, fn = S.args(a, k, {"self", "fn", "context"}, 2, 2)
    if x.order then
      A.later(x.loop, 0, fn, x)
    else
      x.callbacks = x.callbacks or {}
      table.insert(x.callbacks, fn)
    end
    return N
  end)
  Future.remove_done_callback = nativeMethod(function(a, k)
    local x, fn = S.args(a, k, {"self", "fn"}, 2)
    local kept, removed = {}, 0
    for _, item in ipairs(x.callbacks or {}) do
      if P.eq(item, fn) then removed = removed + 1 else kept[#kept + 1] = item end
    end
    if x.callbacks then x.callbacks = kept end
    return removed
  end)
  Loop.create_future = S.unary(function(a)
    local x = P.instance(G.Future)
    x.loop = a[1]
    return x
  end)
  Loop.stop = S.unary(function(a)
    a[1].stopping = true
    return N
  end)
  G.isfuture = P.native(function(a)
    local obj = a[1]
    if obj == nil then P.bad_call(a,nil,1,1) end
    local cls = P.typeof(obj)
    local ok, flag = pcall(P.attr, cls, "_asyncio_future_blocking")
    if not ok then return false end
    return P.attr(obj, "_asyncio_future_blocking") ~= N
  end)
  G.ensure_future = P.native(function(a, k)
    local obj, loop = S.args(a, k, {"coro_or_future", "loop"}, 1, 1)
    if P.isinstance(obj, G.Future) then
      if loop ~= nil and loop ~= N and obj.loop ~= loop then
        P.fail("ValueError", "The future belongs to a different loop than the one specified as the loop argument")
      end
      return obj
    end
    local c = obj
    if not A.iscoroutine(obj) then
      if P.special(obj, "__await__") == nil then
        P.fail("TypeError", "An asyncio.Future, a coroutine or an awaitable is required")
      end
      -- Wrap any other awaitable in a coroutine that awaits it.
      local await = P.special(obj, "__await__")
      c = P.native_coroutine(function() return P.delegate(P.call(await, {}, {}), true) end)
    end
    if loop == nil or loop == N then loop = H.call(G.get_event_loop) end
    return A.schedule(loop, c)
  end)
  return finish
end
