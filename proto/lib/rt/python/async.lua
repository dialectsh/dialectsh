-- SPDX-License-Identifier: MIT
-- Await forwards suspensions to a manual caller or the provisional asyncio driver.
local F = R.need("python/codeflags")
local M = {}

function M.install(P)
  local B, fail, N = P.builtins, P.fail, P.none

  local function matches(err, cls)
    return P.is_exception(err) and P.matches(err, cls)
  end

  local function native_type(name)
    local cls = P.class(name, {B.object}, {__module__="builtins"})
    cls.final = true
    cls.namespace.__new__ = P.native(function() fail("TypeError", "cannot create " .. name .. " instances") end)
    return cls
  end

  local checked_method = P.checked_method
  local function install_method(cls, name, count, fn)
    cls.namespace[name] = checked_method(count + 1, fn, function(receiver)
      if not P.isinstance(receiver, cls) then
        fail("TypeError", P.wrong_receiver(name, cls.name, receiver))
      end
    end)
  end

  local function property(cls, name, read)
    local get = P.native(function(args)
      if not P.isinstance(args[1], cls) then fail("TypeError", P.wrong_receiver(name, cls.name, args[1])) end
      return read(args[1].driver)
    end)
    cls.namespace[name] = P.call(B.property, {get}, {})
  end

  local Coroutine = native_type("coroutine")
  local Wrapper = native_type("coroutine_wrapper")
  local Generator = native_type("async_generator")
  P.coroutine_type, P.async_generator_type = Coroutine, Generator
  local Default = native_type("anext_awaitable")

  function P.async_flags(code, generator)
    -- Native coroutines and asynchronous generators have distinct flags.
    local flags = code.flags or F.base(code.nested)
    code.flags = (flags & ~F.CO_GENERATOR) | (generator and F.CO_ASYNC_GENERATOR or F.CO_COROUTINE)
  end

  local function create(cls, driver, fn)
    local obj = P.instance(cls)
    obj.driver = driver
    if fn then
      obj.attrs.__name__ = fn.name
      obj.attrs.__qualname__ = fn.qualname or fn.name
    end
    return obj
  end

  function P.native_coroutine(fn,name)
    local driver = P.generator(fn)
    driver.flavor = "coroutine"
    driver.qualname=name
    return create(Coroutine,driver)
  end

  function P.async_generator(thunk, code, fn, env)
    local driver = P.generator(thunk, code, false, env, fn)
    driver.flavor = "async generator"
    P.async_flags(code, true)
    return create(Generator, driver, fn or code)
  end

  function P.async_call(fn, thunk, env)
    if fn.generator then return P.async_generator(thunk, fn.code, fn, env) end
    local driver = P.generator(thunk, fn.code, false, env, fn)
    driver.flavor = "coroutine"
    return create(Coroutine, driver, fn)
  end

  for cls, prefix in pairs({[Coroutine]="cr_", [Generator]="ag_"}) do
    property(cls, prefix .. "code", function(g) return g.code end)
    property(cls, prefix .. "frame", function(g) return g.state == "closed" and N or g.frame end)
    property(cls, prefix .. "await", function(g) return g.delegate or N end)
    property(cls, prefix .. "running", function(g)
      if cls == Generator then return g.operation ~= nil end
      return g.state == "running"
    end)
    property(cls, prefix .. "suspended", function(g) return g.state == "suspended" end)
  end
  property(Coroutine, "cr_origin", function() return N end)

  local function identity(obj) return obj end
  for _, cls in ipairs({Coroutine, Wrapper, Default}) do
    -- A coroutine itself has no synchronous iteration protocol. Its separate
    -- __await__ iterator shares exactly the same execution state.
    if cls ~= Coroutine then install_method(cls, "__iter__", 0, identity) end
    for _, name in ipairs({"send", "throw", "close", "__next__"}) do
      if cls ~= Coroutine or name ~= "__next__" then
        local arity = (name == "send" or name == "throw") and 1 or 0
        install_method(cls, name, arity, function(obj, value)
          return P.call(P.gen_attr(obj.driver, name), {value}, {})
        end)
      end
    end
  end
  install_method(Coroutine, "__await__", 0, function(obj) return create(Wrapper, obj.driver) end)
  install_method(Default, "__await__", 0, identity)

  function P.await(obj)
    if P.kind(obj) == "generator" and obj.code and ((obj.code.flags or 0) & F.CO_ITERABLE_COROUTINE) ~= 0 then
      return P.delegate(obj, obj)
    end
    local await = P.special(obj, "__await__")
    if not await then fail("TypeError", "object " .. P.type_name(obj) .. " can't be used in 'await' expression") end
    local iterator = P.call(await, {}, {})
    if P.isinstance(iterator, Coroutine) then fail("TypeError", "__await__ returned a coroutine") end
    if P.isinstance(obj, Coroutine) then
      if obj.driver.delegate then fail("RuntimeError", "coroutine is being awaited already") end
      return P.delegate(iterator, obj)
    end
    return P.delegate(iterator, iterator)
  end

  function P.aiter(obj)
    local method = P.special(obj, "__aiter__")
    if not method then fail("TypeError", "'async for' requires an object with __aiter__ method, got " .. P.type_name(obj)) end
    local result = P.call(method, {}, {})
    if not P.special_raw(result, "__anext__") then fail("TypeError", "'async for' received an object from __aiter__ that does not implement __anext__: " .. P.type_name(result)) end
    return result
  end

  local function anext(obj)
    local method = P.special(obj, "__anext__")
    if not method then fail("TypeError", "'" .. P.type_name(obj) .. "' object is not an async iterator") end
    return P.call(method, {}, {})
  end

  function P.aconsume(obj)
    local function step() return P.await(anext(obj)) end
    return function()
      local ok, value = pcall(step)
      if ok then return value end
      if not matches(value, B.StopAsyncIteration) then error(value, 0) end
    end
  end

  function P.async_iter(obj) return P.aconsume(P.aiter(obj)) end

  B.aiter = P.native(function(args, kw)
    if #kw ~= 0 or #args ~= 1 then P.bad_call(args, kw, 1, 1) end
    return P.aiter(args[1])
  end)
  B.anext = P.native(function(args, kw)
    if #kw ~= 0 or #args < 1 or #args > 2 then P.bad_call(args, kw, 1, 2) end
    local awaitable = anext(args[1])
    if #args == 1 then return awaitable end
    -- __anext__ runs immediately. The default applies only to exhaustion
    -- while awaiting its result, never to an exception in __anext__ itself.
    local driver = P.generator(function()
      local ok, value = pcall(P.await, awaitable)
      if ok then return value end
      if matches(value, B.StopAsyncIteration) then return args[2] end
      error(value, 0)
    end)
    return create(Default, driver)
  end)

  local Send = native_type("async_generator_asend")
  local Throw = native_type("async_generator_athrow")

  local function operation(obj, name, value)
    local cls = (name == "asend" or name == "anext") and Send or Throw
    local op = create(cls, obj.driver)
    op.action, op.input, op.state = name, value, "new"
    return op
  end
  install_method(Generator, "__aiter__", 0, identity)
  install_method(Generator, "__anext__", 0, function(obj) return operation(obj, "anext", N) end)
  install_method(Generator, "asend", 1, function(obj, value) return operation(obj, "asend", value) end)
  install_method(Generator, "athrow", 1, function(obj, value) return operation(obj, "athrow", value) end)
  install_method(Generator, "aclose", 0, function(obj) return operation(obj, "aclose", B.GeneratorExit) end)

  local function start_operation(op, operation_kind, value)
    local driver = op.driver
    if op.state == "closed" then
      local methods = op.cls == Send and "__anext__()/asend()" or "aclose()/athrow()"
      fail("RuntimeError", "cannot reuse already awaited " .. methods)
    end
    if op.state == "new" then
      if driver.operation then
        op.state = "closed"
        fail("RuntimeError", op.action .. "(): asynchronous generator is already running")
      end
      if operation_kind == "send" and op.cls == Throw then
        if driver.state == "closed" then
          op.state = "closed"
          fail("StopIteration")
        end
        if value ~= N then fail("RuntimeError", "can't send non-None value to a just-started coroutine") end
        operation_kind, value = "throw", op.input
      elseif operation_kind == "send" and value == N then
        value = op.input
      end
    end
    return operation_kind, value
  end

  -- An async yield completes this operation and releases the generator
  -- for a subsequent send, throw or close.
  local function finish_operation(op, ok, yielded, result)
    op.state, op.driver.operation = "closed", nil
    if not ok then
      local err = yielded
      if op.action == "aclose" and matches(err, B.GeneratorExit) then fail("StopIteration") end
      error(err, 0)
    end
    if op.action == "aclose" then
      if yielded then fail("RuntimeError", "async generator ignored GeneratorExit") end
      fail("StopIteration")
    end
    if yielded then fail("StopIteration", result) end
    fail("StopAsyncIteration")
  end

  local function drive(op, operation_kind, value)
    local driver = op.driver
    operation_kind, value = start_operation(op, operation_kind, value)
    op.state, driver.operation = "running", op
    local ok, yielded, result
    if operation_kind == "throw" then
      ok, yielded, result = pcall(P.throw_into, driver, value)
    else
      ok, yielded, result = pcall(P.resume_generator, driver, operation_kind, value)
    end
    -- A delegated await keeps this operation attached across suspension.
    if ok and yielded and driver.delegate then
      -- A recursive send may already have consumed the operation.
      if op.state == "running" then op.state = "suspended" end
      return result
    end
    return finish_operation(op, ok, yielded, result)
  end

  local function close(op)
    if op.state == "suspended" then
      local ok, err = pcall(drive, op, "throw", B.GeneratorExit)
      if ok then fail("RuntimeError", "coroutine ignored GeneratorExit") end
      if not matches(err, B.GeneratorExit) and not matches(err, B.StopIteration)
          and not matches(err, B.StopAsyncIteration) then error(err, 0) end
    end
    op.state = "closed"
    return N
  end
  for _, cls in ipairs({Send, Throw}) do
    install_method(cls, "__iter__", 0, identity)
    install_method(cls, "__await__", 0, identity)
    install_method(cls, "__next__", 0, function(op) return drive(op, "send", N) end)
    install_method(cls, "send", 1, function(op, value) return drive(op, "send", value) end)
    install_method(cls, "throw", 1, function(op, value) return drive(op, "throw", value) end)
    install_method(cls, "close", 0, close)
  end
end

return M
