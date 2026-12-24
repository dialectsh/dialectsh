-- SPDX-License-Identifier: MIT
-- PROVISIONAL asyncio synchronization, sharing only the task wait protocol.
return function(P, G, wait)
  local H = R.need("python/stdlib")(P)
  local N, native_method, coroutine_method = P.none, P.native_method, P.native_coroutine
  local function install_event()
    local event_methods = {}
    G.Event = H.class("Event", event_methods)
    event_methods.is_set = P.scheduler.unary(function(args) return args[1].flag or false end)
    event_methods.set = P.scheduler.unary(function(args)
      -- A new token lets waiters observe set even after an immediate clear.
      args[1].flag, args[1].generation = true, {}
      return N
    end)
    event_methods.clear = P.scheduler.unary(function(args)
      args[1].flag = false
      return N
    end)
    event_methods.wait = P.scheduler.unary(function(args)
      return coroutine_method(function()
        local event = args[1]
        local gen = event.generation
        return wait(function() return event.flag or gen ~= event.generation end)
      end)
    end)
  end

  local function install_lock_and_semaphore()
    for _, name in ipairs({"Lock", "Semaphore"}) do
      local ns = {}
      G[name] = H.class(name, ns)
      ns.__init__ = native_method(function(args, kw)
        local lock_or_semaphore, v = P.scheduler.args(args, kw, {"self", "value"}, 1)
        if name == "Lock" and v ~= nil then P.bad_call(args, kw, 1, 1) end
        if v ~= nil and type(v) ~= "number" then
          P.fail("TypeError", "'<' not supported between instances of '" .. P.type_name(v) .. "' and 'int'")
        end
        if v and v < 0 then P.fail("ValueError", "Semaphore initial value must be >= 0") end
        lock_or_semaphore.value = v or 1
        return N
      end)
      ns.locked = P.scheduler.unary(function(args) return args[1].value == 0 end)
      local function acquire(lock_or_semaphore, return_value)
        return coroutine_method(function()
          wait(function() return lock_or_semaphore.value > 0 end)
          lock_or_semaphore.value = lock_or_semaphore.value - 1
          return return_value
        end)
      end
      local function release(lock_or_semaphore)
        if name == "Lock" and lock_or_semaphore.value > 0 then P.fail("RuntimeError", "Lock is not acquired.") end
        lock_or_semaphore.value = lock_or_semaphore.value + 1
        return N
      end
      ns.acquire = P.scheduler.unary(function(args) return acquire(args[1], true) end)
      ns.release = P.scheduler.unary(function(args) return release(args[1]) end)
      ns.__aenter__ = P.scheduler.unary(function(args) return acquire(args[1], N) end)
      ns.__aexit__ = native_method(function(args)
        return coroutine_method(function() return release(args[1]) end)
      end)
    end
  end

  local function install_queue()
    local queue_methods = {}
    G.Queue = H.class("Queue", queue_methods)
    G.QueueEmpty = P.class("QueueEmpty", {P.builtins.Exception}, {})
    G.QueueFull = P.class("QueueFull", {P.builtins.Exception}, {})
    queue_methods.__init__ = native_method(function(args, kw)
      local queue, size = P.scheduler.args(args, kw, {"self", "maxsize"}, 1)
      if size ~= nil and type(size) ~= "number" then
        P.fail("TypeError", "'<=' not supported between instances of '" .. P.type_name(size) .. "' and 'int'")
      end
      -- count tracks unfinished work. Only task_done decrements it.
      queue.items, queue.attrs.maxsize, queue.count = {}, size or 0, 0
      return N
    end)
    local function full(queue) return queue.attrs.maxsize > 0 and #queue.items >= queue.attrs.maxsize end
    queue_methods.full = P.scheduler.unary(function(args) return full(args[1]) end)
    queue_methods.empty = P.scheduler.unary(function(args) return #args[1].items == 0 end)
    queue_methods.qsize = P.scheduler.unary(function(args) return #args[1].items end)
    local function put(queue, v)
      if full(queue) then P.raise(H.call(G.QueueFull)) end
      table.insert(queue.items, v)
      queue.count = queue.count + 1
      return N
    end
    local function get(queue)
      if #queue.items == 0 then P.raise(H.call(G.QueueEmpty)) end
      return table.remove(queue.items, 1)
    end
    queue_methods.put_nowait = native_method(function(args, kw) return put(P.scheduler.args(args, kw, {"self", "item"}, 2)) end)
    queue_methods.get_nowait = P.scheduler.unary(function(args) return get(args[1]) end)
    queue_methods.put = native_method(function(args, kw)
      local queue, v = P.scheduler.args(args, kw, {"self", "item"}, 2)
      return coroutine_method(function()
        wait(function() return not full(queue) end)
        return put(queue, v)
      end)
    end)
    queue_methods.get = P.scheduler.unary(function(args)
      return coroutine_method(function()
        wait(function() return #args[1].items > 0 end)
        return get(args[1])
      end)
    end)
    queue_methods.task_done = P.scheduler.unary(function(args)
      if args[1].count == 0 then P.fail("ValueError", "task_done() called too many times") end
      args[1].count = args[1].count - 1
      return N
    end)
    queue_methods.join = P.scheduler.unary(function(args)
      return coroutine_method(function()
        wait(function() return args[1].count == 0 end)
        return N
      end)
    end)
  end

  install_event()
  install_lock_and_semaphore()
  install_queue()
end
