-- SPDX-License-Identifier: MIT
-- Handle exceptions, cleanup and generator suspension for compiled Python code.
local F = R.need("python/codeflags")
local faults = R.need("python/lua_faults")
local M = {}

function M.install(P)
  local kind, fail = P.kind, P.fail

  local active = setmetatable({}, {__mode = "k"})
  -- Inherited exceptions last one resume. Active handlers survive suspension.
  local inherited = setmetatable({}, {__mode = "k"})

  local function python_error(err)
    return type(err) == "table" and err.python == true
  end

  function P.active()
    local thread = coroutine.running()
    return active[thread] or inherited[thread]
  end

  function P.reraise()
    local err = P.active()
    if err == nil then fail("RuntimeError", "No active exception to reraise") end
    P.reraise_frame(err)
    error(err, 0)
  end

  local function protected_with_exception(err, body, ...)
    local thread = coroutine.running()
    local previous = active[thread]
    active[thread] = err
    local ok, result = pcall(body, ...)
    active[thread] = previous
    return ok, result
  end

  -- Lua raises these as strings where its stacks or memory run out (deep repr, nested generators), and where the
  -- library itself is at fault: a native function that did not expect its input. A Python handler sees
  -- RecursionError, MemoryError or SystemError, CPython's class for an internal error.
  -- Everything else stays out of Python's reach: signals, exits and cancellation are tables; a limit, a refusal or a
  -- failure of the system is a string that Lua itself does not write.
  local function host_error(err)
    if type(err) ~= "string" then return err end
    local cls, text
    local body = faults.body(err)
    if body == "stack overflow" or body == "C stack overflow" then
      cls, text = "RecursionError", "maximum recursion depth exceeded"
    elseif err == "not enough memory" then
      cls = "MemoryError"
    elseif faults.is(body) then
      cls, text = "SystemError", "internal error: " .. err:gsub("^[^:\n]*/lib/", "")
    end
    if not cls then return err end
    local _, obj = pcall(fail, cls, text)
    return obj
  end

  -- pcall for native code that hands every Python exception on (a test runner, a thread, a task)
  local function settle(ok, ...)
    if ok then return true, ... end
    return false, host_error((...))
  end
  function P.pcall(body, ...) return settle(pcall(body, ...)) end

  local function dispatch_handlers(caught, handlers, starred)
    if starred then
      -- A later handler's type expression sees the last matched subgroup.
      -- protected_with_exception restores the caller's state on every exit.
      local thread = coroutine.running()
      return P.handle_group(caught, handlers, function(part) active[thread] = part end)
    end
    for _, handler in ipairs(handlers) do
      if handler[1] == nil or P.matches(caught, handler[1]()) then
        return handler[2](caught)
      end
    end
    error(caught, 0)
  end

  -- On success nil means fall-through. Other completions carry a return or
  -- loop exit. A pending host error takes priority over cleanup results.
  function P.protect(body, handlers, otherwise, cleanup, starred)
    local ok, result = pcall(body)
    if not ok then result = host_error(result) end
    if ok then
      if result == nil and otherwise then ok, result = pcall(otherwise) end
    elseif python_error(result) and handlers then
      ok, result = protected_with_exception(result, dispatch_handlers, result, handlers, starred)
    end
    if cleanup then
      local clean_ok, replacement
      if not ok and python_error(result) then
        clean_ok, replacement = protected_with_exception(result, cleanup)
      else
        clean_ok, replacement = pcall(cleanup)
      end
      if not ok and not python_error(result) then error(result, 0) end
      if not clean_ok then error(replacement, 0) end
      if replacement ~= nil then return replacement end
    end
    if not ok then error(result, 0) end
    return result
  end

  function P.with(frame, manager, body, async)
    local line = frame.line
    local enter = P.special(manager, async and "__aenter__" or "__enter__")
    local exit = P.special(manager, async and "__aexit__" or "__exit__")
    if not enter or not exit then
      fail("TypeError", "'" .. P.type_name(manager) .. "' object does not support the " .. (async and "asynchronous " or "") .. "context manager protocol")
    end
    local function invoke(method, args)
      local value = P.call(method, args, {})
      if async then return P.await(value) end
      return value
    end
    local value = invoke(enter, {})
    local ok, result = pcall(body, value)
    frame.line = line
    if not ok then result = host_error(result) end
    if ok then
      invoke(exit, {P.none, P.none, P.none})
      return result
    end
    if not python_error(result) then
      -- As in protect, preserve the pending host error across cleanup.
      pcall(invoke, exit, {P.none, P.none, P.none})
      error(result, 0)
    end
    local exit_ok, suppress = protected_with_exception(result, function()
      return P.truth(invoke(exit, {P.exc_type(result), result, result.trace or P.none}))
    end)
    if not exit_ok then error(suppress, 0) end
    if not suppress then error(result, 0) end
  end

  local function is_exception(err, name)
    return python_error(err) and P.matches(err, P.builtins[name])
  end

  local function exception(name, ...)
    local _, err = pcall(fail, name, ...)
    return err
  end

  local drivers = setmetatable({}, {__mode="k"})
  local serial = 0
  local generator_mt = {}

  function P.generator(thunk, code, async, env, fn)
    if async then return P.async_generator(thunk, code, fn, env) end
    local gen = {tag = "generator", thread = coroutine.create(thunk), state = "new", code = code}
    if code then
      gen.name = fn and fn.name or code.name
      gen.qualname = fn and fn.qualname or code.qualname
      gen.frame = P.reserve_frame(gen, env, fn)
      if not code.flags then
        code.flags, code.argcount = F.base(code.nested) | F.CO_GENERATOR, 1
      end
    end
    serial = serial + 1
    drivers[gen] = serial
    return setmetatable(gen, generator_mt)
  end

  local function resume_generator(gen, operation, value)
    local state, thread = gen.state, gen.thread
    if state ~= "suspended" then
      local flavor = gen.flavor or "generator"
      if state == "running" then fail("ValueError", flavor .. " already executing") end
      if state == "closed" then
        if flavor == "coroutine" then fail("RuntimeError", "cannot reuse already awaited coroutine") end
        if operation == "throw" then
          P.capture(value)
          error(value, 0)
        end
        return false, P.none
      end
      if state == "new" then
        if operation == "throw" then
          gen.state = "closed"
          if gen.code then P.capture_start(gen, value) end
          P.capture(value)
          error(value, 0)
        end
        if value ~= P.none then
          fail("TypeError", "can't send non-None value to a just-started " .. flavor)
        end
      end
    end
    gen.state = "running"
    gen.delegate = nil
    local caller = P.active()
    if caller then inherited[thread] = caller end
    if gen.frame then gen.frame.caller = P.current_frame() end
    local ok, result, delegate = coroutine.resume(thread, operation, value)
    if gen.frame then gen.frame.caller = nil end
    if caller then inherited[thread] = nil end
    if ok and coroutine.status(thread) ~= "dead" then
      gen.state = "suspended"
      gen.delegate = delegate
      if result == nil then result = P.none end
      return true, result
    end
    gen.state = "closed"
    if not ok then
      -- A failed resume leaves to-be-closed variables on the coroutine.
      coroutine.close(gen.thread)
      if python_error(result) then P.capture(result) end
      local flavor = gen.flavor or "generator"
      if is_exception(result, "StopIteration") or (flavor == "async generator" and is_exception(result, "StopAsyncIteration")) then
        local stop = is_exception(result, "StopIteration") and "StopIteration" or "StopAsyncIteration"
        local converted = exception("RuntimeError", flavor .. " raised " .. stop)
        converted.context, converted.cause, converted.suppressed = result, result, true
        error(converted, 0)
      end
      error(result, 0)
    end
    if result == nil then result = P.none end
    return false, result
  end

  P.resume_generator = resume_generator

  -- When a throw crosses multiple yield-from/await links, its traceback
  -- starts at the innermost suspension. Only exceptions being handled in
  -- that suspended frame (not the caller) supply the initial context.
  local function inject(err)
    if active[coroutine.running()] then P.chain(err) end
    P.capture(err)
    error(err, 0)
  end

  function P.yieldval(value, delegate)
    -- The driver receives value and delegate. The body resumes with operation
    -- and input. Forward carries a method and argument vector, inject an exception.
    local operation, input = coroutine.yield(value, delegate)
    if delegate and (operation == "forward" or operation == "inject") then return input, operation end
    if operation == "throw" then
      if delegate then error(input, 0) end
      inject(input)
    end
    return input
  end

  function P.gen_next(gen)
    local yielded, value = resume_generator(gen, "send", P.none)
    if yielded then return value end
  end

  local function close_generator(gen)
    if gen.state == "new" then gen.state = "closed" end
    if gen.state == "closed" then return P.none end
    local ok, yielded, value = pcall(resume_generator, gen, "throw", P.make_exception(P.builtins.GeneratorExit, {}))
    if not ok then
      if is_exception(yielded, "GeneratorExit") then return P.none end
      error(yielded, 0)
    end
    if yielded then fail("RuntimeError", (gen.flavor or "generator") .. " ignored GeneratorExit") end
    return value
  end

  -- Implicit cleanup must preserve the loop's return or pending exception.
  local function finalize(gen)
    if gen.state ~= "suspended" then return end
    local ok, err = pcall(close_generator, gen)
    if not ok then
      if not python_error(err) then error(err, 0) end
      P.unraisable(err, gen)
    end
  end
  generator_mt.__close = finalize
  -- Never invoke a Python warning filter from a Lua collector callback.
  local warnings={}
  function P.queue_gc_warning(category,message)
    local counts=warnings[category]
    if not counts then
      counts={}
      warnings[category]=counts
    end
    counts[message]=(counts[message] or 0)+1
  end
  generator_mt.__gc = function(gen)
    if gen.state=="new" and gen.flavor=="coroutine" then
      local name=gen.qualname or gen.name or "<native>"
      P.queue_gc_warning("RuntimeWarning","coroutine '"..name.."' was never awaited")
    end
    finalize(gen)
  end

  function P.flush_gc_warnings()
    if not next(warnings) then return end
    local pending=warnings
    warnings={}
    local warn=P.attr(P.import_module("warnings",0),"warn")
    for category,counts in pairs(pending) do
      for msg,count in pairs(counts) do
        for _=1,count do
          local ok,err=pcall(P.call,warn,{msg,P.builtins[category]},{})
          if not ok then
            if not python_error(err) then error(err,0) end
            P.unraisable(err,P.none)
          end
        end
      end
    end
  end

  function P.finish_generators()
    local pending = {}
    for gen in pairs(drivers) do
      if gen.state == "suspended" then pending[#pending + 1] = gen end
    end
    table.sort(pending, function(a, b) return drivers[a] > drivers[b] end)
    for _, gen in ipairs(pending) do finalize(gen) end
  end

  -- A later GC in a shared Lua state must not re-enter this Python run.
  function P.detach_generators()
    generator_mt.__gc = nil
  end

  function P.thrown(value, args)
    if P.exception_class(value) then
      local cls = value
      value = P.call(cls, args or {}, {})
      if not python_error(value) then
        fail("TypeError", "calling " .. P.repr(cls) ..
          " should have returned an instance of BaseException, not " .. P.typeof(value).name)
      end
    end
    if not python_error(value) then fail("TypeError", P.not_exception(value)) end
    return value
  end

  local function delegated_method(iterator, name)
    if kind(iterator) == "generator" then return P.gen_attr(iterator, name) end
    local ok, value = pcall(P.attr, iterator, name)
    if ok then return value end
    if not is_exception(value, "AttributeError") then error(value, 0) end
  end

  -- A delegated throw receives the original argument, even an exception
  -- class or a non-exception. Resolve the method before resuming so a bad
  -- argument with no receiving method leaves the suspension intact.
  function P.throw_into(gen, arg, args)
    local function normalize()
      local value, trace = args and args[2], args and args[3]
      if trace ~= nil and trace ~= P.none and kind(trace) ~= "traceback" then
        fail("TypeError", "throw() third argument must be a traceback object")
      end
      local err = arg
      if value ~= nil and value ~= P.none then
        if not P.exception_class(arg) then
          fail("TypeError", "instance exception may not have a separate value")
        end
        if python_error(value) and P.issubclass(value.cls, arg) then
          err = value
        else
          local raw = P.payload(value)
          err = P.thrown(arg, kind(raw) == "tuple" and raw.data or {value})
        end
      end
      err = P.thrown(err)
      if trace ~= nil and trace ~= P.none then err.trace = trace end
      return err
    end
    local delegate = gen.delegate
    if delegate ~= nil then
      if is_exception(arg, "GeneratorExit")
        or (P.exception_class(arg) and P.issubclass(arg, P.builtins.GeneratorExit)) then
        return resume_generator(gen, "throw", normalize())
      end
      local method = delegated_method(delegate, "throw")
      if method ~= nil and gen.delegate == delegate then
        return resume_generator(gen, "forward", {method, args or {arg}})
      end
    end
    -- Lookup and exception construction may run a nested send or close.
    -- Inject at the current suspension. A newly reached delegate was
    -- never the recipient of the original throw.
    local err = normalize()
    local operation = gen.delegate ~= nil and "inject" or "throw"
    return resume_generator(gen, operation, err)
  end

  function P.gen_attr(gen, name)
    if name ~= "send" and name ~= "throw" and name ~= "close"
      and name ~= "__iter__" and name ~= "__next__" then
      return nil
    end
    return P.native(function(args, keywords)
      local needed = (name == "send" or name == "throw") and 1 or 0
      if name == "throw" and #args >= 2 and #args <= 3 then needed = #args end
      if #args ~= needed or #keywords ~= 0 then
        fail("TypeError", "invalid arguments to generator." .. name)
      end
      if name == "__iter__" then return gen end
      if name == "close" then return close_generator(gen) end
      local yielded, value
      if name == "throw" then
        yielded, value = P.throw_into(gen, args[1], args)
      else
        yielded, value = resume_generator(gen, "send", needed == 0 and P.none or args[1])
      end
      if yielded then return value end
      if value == P.none then fail("StopIteration") end
      fail("StopIteration", value)
    end)
  end

  local function close_delegate(iterator)
    -- Lookup errors are unraisable during close. An error from
    -- actually calling the method still propagates to the caller.
    local found, close = pcall(delegated_method, iterator, "close")
    if not found then
      if not python_error(close) then error(close, 0) end
      P.unraisable(close, iterator)
    elseif close ~= nil then
      P.call(close, {}, {})
    end
  end

  -- Await receives an iterator directly from __await__ and must not
  -- invoke __iter__. Preserve the underlying coroutine for cr_await.
  function P.delegate(iterable, awaited)
    local iterator = awaited and iterable or P.iter_object(iterable)
    if awaited and not P.has_next(iterator) then fail("TypeError", "__await__ returned a non-iterator") end
    local next_value, next_args
    if kind(iterator) == "iterator" or kind(iterator) == "generator" then
      next_value, next_args = P.next_method(iterator), {}
    else
      next_value, next_args = P.builtins.next, {iterator}
    end

    local function step(method, args)
      local ok, value = pcall(P.call, method, args, {})
      if ok then return true, value end
      if not is_exception(value, "StopIteration") then
        if python_error(value) and active[coroutine.running()] then
          local arg = args[1]
          -- Inner generators can materialize the exception from its class.
          if arg == value or (P.exception_class(arg) and P.matches(value, arg)) then P.chain(value) end
        end
        error(value, 0)
      end
      return false, P.attr(value, "value")
    end

    local function method(name)
      return delegated_method(iterator, name)
    end

    local yielded, value = step(next_value, next_args)
    while yielded do
      local ok, sent, operation = pcall(P.yieldval, value, awaited or iterator)
      if operation == "forward" then
        yielded, value = step(sent[1], sent[2])
      elseif operation == "inject" then
        inject(sent)
      elseif not ok then
        if not python_error(sent) then error(sent, 0) end
        if is_exception(sent, "GeneratorExit") then
          close_delegate(iterator)
          inject(sent)
        end
        local throw = method("throw")
        if not throw then inject(sent) end
        yielded, value = step(throw, {sent})
      elseif sent == P.none then
        yielded, value = step(next_value, next_args)
      else
        local send = method("send")
        if not send then fail("AttributeError", "iterator has no attribute 'send'") end
        yielded, value = step(send, {sent})
      end
    end
    return value
  end
end

return M
