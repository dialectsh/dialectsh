-- SPDX-License-Identifier: MIT
-- python.lua creates a runtime per script here. Bind Python calls before
-- handing off to function bodies or callable objects in objects.lua.
local M = {}
local integers = R.need("python/integers")

function M.new()
  -- One runtime per script environment. Internal nil means missing/end of iteration.
  local P = {none = {}, notimpl = {tag = "notimpl"}, builtins = {}}
  local N, B = P.none, P.builtins
  B.NotImplemented = P.notimpl
  local function kind(v)
    if v == N then return "none" end
    if type(v) == "table" then return v.tag end
    return type(v)
  end
  local function unsupported(reason)
    error("outside probe: " .. reason, 0)
  end

  local function fail(name, ...)
    P.raise(P.make_exception(assert(B[name], name), {...}))
  end
  P.fail = fail
  function P.exc_type(e) return e.cls end
  function P.matches(e, cls)
    if kind(cls) == "tuple" then
      -- Validate the entire exception tuple even when an early entry matches.
      local matched = false
      for _, c in ipairs(cls.data) do
        if not P.exception_class(c) then fail("TypeError", "invalid exception class") end
        if P.issubclass(e.cls, c) then matched = true end
      end
      return matched
    end
    if not P.exception_class(cls) then fail("TypeError", "catching classes that do not inherit from BaseException is not allowed") end
    return P.issubclass(e.cls, cls)
  end
  function P.chain(x)
    local active = P.active()
    if active and active ~= x then
      -- An explicitly assigned context may already be cyclic. Break only
      -- the link that would point back to the exception being raised.
      local current, seen = active, {}
      while current ~= N and not seen[current] do
        seen[current] = true
        if current.context == x then
          current.context = N
          break
        end
        current = current.context
      end
      x.context = active
    end
  end
  function P.raise(x, cause)
    if P.exception_class(x) then x = P.call(x, {}, {}) end
    if not P.is_exception(x) then fail("TypeError", "exceptions must derive from BaseException") end
    if cause ~= nil then
      if P.exception_class(cause) then cause = P.call(cause, {}, {}) end
      if cause ~= N and not P.is_exception(cause) then fail("TypeError") end
      x.cause = cause
      x.suppressed = true
    end
    P.chain(x)
    P.capture(x, true)
    error(x, 0)
  end

  function P.local_read(value, free)
    if value == nil then fail(free and "NameError" or "UnboundLocalError") end
    return value
  end
  local function builtin_or_name_error(env, name)
    local value = P.load_builtin(env, name)
    if value == nil then fail("NameError", "name '" .. name .. "' is not defined") end
    return value
  end

  function P.global(env, name)
    local value = env[name]
    if value == nil then return builtin_or_name_error(env, name) end
    return value
  end
  function P.class_free(ns, outer, name)
    local value = ns[name]
    if value ~= nil then return value end
    return P.local_read(outer[name], true)
  end
  function P.class_read(ns, env, name)
    local value = ns[name]
    if value ~= nil then return value end
    -- LOAD_NAME has already tried the local mapping. A globals subclass
    -- participates as a raw dictionary here, unlike LOAD_GLOBAL in a body.
    if ns ~= env then value = P.lookup(getmetatable(env).storage, name) end
    if value == nil then return builtin_or_name_error(env, name) end
    return value
  end
  P.ints = integers.new(P)
  local function integer(v)
    if kind(v) == "instance" then v = P.payload(v) end
    if v == true then return 1 end
    if v == false then return 0 end
    if not P.ints.isint(v) then fail("TypeError") end
    return v
  end
  function P.native(body) return {tag = "native", body = body} end
  function P.fn(names, positional_count, posonly_count, defaults, body, code, vararg, kwarg, generator)
    local byname = {}
    for i, name in ipairs(names) do byname[name] = i end
    local module = P.lookup(P.payload(P.current_context().globals), "__name__")
    if module == nil then module = N end
    local fn = {
      tag = "function", name = code.name, module = module,
      names = names, byname = byname, vararg = vararg, kwarg = kwarg,
      positional_count = positional_count, posonly_count = posonly_count,
      body = body, code = code, generator = generator,
    }
    P.function_defaults(fn, defaults)
    return fn
  end

  local function bindargs(fn, args, kw)
    local env = {}
    if #kw == 0 and #args == fn.positional_count and #fn.names == fn.positional_count and not fn.vararg and not fn.kwarg then
      for i = 1, fn.positional_count do env[fn.names[i]] = args[i] end
      return env
    end
    if #args > fn.positional_count and not fn.vararg then fail("TypeError") end
    for i = 1, math.min(#args, fn.positional_count) do env[fn.names[i]] = args[i] end
    if fn.vararg then
      local rest = {}
      for i = fn.positional_count + 1, #args do rest[#rest + 1] = args[i] end
      env[fn.vararg] = P.tuple(rest)
    end
    if fn.kwarg then env[fn.kwarg] = P.dict() end
    for _, entry in ipairs(kw) do
      local text, value, original_key = entry[1], entry[2], entry[3]
      local key = original_key or text
      local slot = fn.byname[key]
      -- A str subclass can override equality and must survive **kwargs forwarding.
      if original_key then
        for i = fn.posonly_count + 1, #fn.names do
          if P.truth(P.eq(fn.names[i], key)) then
            slot = i
            break
          end
        end
      end
      if slot and slot > fn.posonly_count then
        local name = fn.names[slot]
        if env[name] ~= nil then fail("TypeError") end
        env[name] = value
      elseif fn.kwarg then
        P.set(env[fn.kwarg], key, value)
      else
        fail("TypeError")
      end
    end
    for i, name in ipairs(fn.names) do
      if env[name] == nil then env[name] = P.default(fn, i, name) end
      if env[name] == nil then fail("TypeError") end
    end
    return env
  end

  -- Do not put a C protected call on every Python frame. Lua 5.4 closes this
  -- guard on return or unwind. Suspended generators own separate counters.
  local depths = setmetatable({}, {__mode = "k"})
  local DEPTH_OFFSET = 2
  local MAX_RECURSION_LIMIT = 10000
  P.recursion_limit = 1000
  function P.set_limit(limit)
    if limit < 1 then fail("ValueError") end
    if limit > MAX_RECURSION_LIMIT then
      fail("OverflowError", "dialectsh recursion limit exceeds " .. MAX_RECURSION_LIMIT)
    end
    local state = depths[coroutine.running()]
    if limit <= (state and state.depth or 0) + DEPTH_OFFSET then fail("RecursionError") end
    P.recursion_limit = limit
    return N
  end
  local frame_mt = {__close = function(frame) frame.depth = frame.depth - 1 end}
  local function invoke(fn, env)
    local thread = coroutine.running()
    local state = depths[thread]
    if not state then
      state = setmetatable({depth = 0}, frame_mt)
      depths[thread] = state
    end
    if state.depth >= P.recursion_limit - DEPTH_OFFSET then fail("RecursionError", "maximum recursion depth exceeded") end
    state.depth = state.depth + 1
    local guard <close> = state
    local flow = fn.body(env, fn)
    if flow then return flow.value end
    return N
  end

  -- Python values never use Lua nil. A missing receiver means the
  -- callable already has its final binding, including callable attributes.
  function P.positional(callable, receiver, a, b, c)
    if type(callable) == "function" then
      local zero = P.zero_methods[callable]
      if zero and a == nil then return (zero(receiver)) end
      return (callable(receiver, {a, b, c}, {}))
    end
    if receiver ~= nil then
      if c ~= nil then return P.call(callable, {receiver, a, b, c}, {}) end
      a, b, c = receiver, a, b
    end
    if type(callable) == "table" then
      if callable.tag == "class" and c == nil then return P.construct(callable, a, b) end
      if callable.tag == "native" and callable.unary and a ~= nil and b == nil then return (callable.unary(a)) end
    end
    if type(callable) == "table" and callable.tag == "function" and callable.name and not callable.generator and not callable.is_async
      and not callable.vararg and not callable.kwarg and #callable.names == callable.positional_count then
      local names = callable.names
      if c ~= nil then
        if callable.positional_count == 3 then return invoke(callable, {[names[1]] = a, [names[2]] = b, [names[3]] = c}) end
      elseif b ~= nil then
        if callable.positional_count == 2 then return invoke(callable, {[names[1]] = a, [names[2]] = b}) end
      elseif a ~= nil then
        if callable.positional_count == 1 then return invoke(callable, {[names[1]] = a}) end
      elseif callable.positional_count == 0 then
        return invoke(callable, {})
      end
    end
    return P.call(callable, {a, b, c}, {})
  end

  function P.call(callable, args, kw)
    local tag = kind(callable)
    if tag == "alias" then return P.alias_call(callable, args, kw) end
    if tag == "native" then return (callable.body(args, kw)) end
    if tag ~= "function" then return P.object_call(callable, args, kw) end
    local fn = callable
    local env = bindargs(fn, args, kw)
    -- direct Lua primitive
    if not fn.name then return (fn.body(env)) end
    if fn.is_async or fn.generator then
      -- A later assignment to fn.__code__ cannot replace an existing frame,
      -- even when the caller has yet to send the initial value.
      local active = {
        body = fn.body, global_env = fn.global_env,
        context = fn.context, owners = fn.owners,
      }
      local function run() return invoke(active, env) end
      if fn.is_async then return P.async_call(fn, run, env) end
      return P.generator(run, fn.code, false, env, fn)
    end
    return invoke(fn, env)
  end

  function P.buildclass(name, bases, ns, order, meta)
    if kind(ns.__new__) == "function" then
      ns.__new__ = P.call(B.staticmethod, {ns.__new__}, {})
    end
    if kind(ns.__class_getitem__) == "function" then
      ns.__class_getitem__ = P.call(B.classmethod, {ns.__class_getitem__}, {})
    end
    return P.class(name, bases, ns, order, meta)
  end
  function P.iterator(step) return {tag = "iterator", step = step} end
  P.kind, P.integer, P.unsupported = kind, integer, unsupported
  local _, _, _, fill_keywords, bind_slots, checked_method = R.need("python/nativeargs")(P)
  P.fill_keywords, P.bind_slots, P.checked_method = fill_keywords, bind_slots, checked_method
  return P
end

return M
