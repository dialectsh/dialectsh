-- SPDX-License-Identifier: MIT
-- The TypeErrors of a call that a native function cannot bind, in CPython's words. The function's name is looked for
-- only here, when a call has failed: the Lua functions being run are compared with those the modules publish.
local MAX_LEVELS = 8

return function(P)
  local kind = P.kind
  -- Lua function -> {name, owner, class, method, c}; false for one that has two names
  local known = setmetatable({}, {__mode = "k"})
  local seen

  local function note(value, entry)
    local callable = kind(value) == "instance" and value.cls == P.builtins.classmethod and value.callable
    if callable then value = callable end
    if kind(value) ~= "native" then return end
    entry.method = value.descriptor or callable ~= false
    local old = known[value.body]
    if old == nil then known[value.body] = entry
    elseif old and old.name ~= entry.name then known[value.body] = false end
  end
  local function note_class(cls, c)
    note(cls.constructor, {name = cls.name, class = true, c = c})
    for name, value in pairs(cls.namespace or {}) do note(value, {name = name, owner = cls.name, c = c}) end
  end
  local function note_values(mapping, module, c)
    for _, key in ipairs(mapping.keys) do
      local value = P.lookup(mapping, key)
      if kind(value) == "class" then note_class(value, c)
      else note(value, {name = key, owner = c and module or nil, c = c}) end
    end
  end
  local TYPE_NAMES = {string = "str"}
  local function scan()
    for group, methods in pairs(P.method_tables) do
      for name, body in pairs(methods) do
        local old = known[body]
        known[body] = {name = name, owner = not old and (TYPE_NAMES[group] or group) or nil, c = true}
      end
    end
    for name, value in pairs(P.builtins) do
      if kind(value) == "class" then note_class(value, true) else note(value, {name = name, c = true}) end
    end
    for _, name in ipairs(P.modules.keys) do
      local module = P.lookup(P.modules, name)
      if name ~= "builtins" and kind(module) == "instance" and module.attributes then
        note_values(module.attributes, name, P.compiled_module(name))
      end
    end
  end
  -- the innermost Lua function that Python code knows by a name; `first`, its first argument, may be of a class that no
  -- module publishes
  local function callee(first)
    if not P.modules then return {} end
    local stops = {[P.call] = true, [P.positional] = true, [P.many_positional] = true}
    local running = {}
    for level = 3, MAX_LEVELS do
      local info = debug.getinfo(level, "f")
      if not info or stops[info.func] then break end
      running[#running + 1] = info.func
    end
    for pass = 1, 2 do
      for _, body in ipairs(running) do
        if known[body] then return known[body] end
      end
      local state = #P.modules.keys .. " " .. P.class_serial
      if pass == 2 or seen == state then break end
      seen = state
      scan()
    end
    local cls = kind(first) == "instance" and first.cls
    if cls then
      for _, base in ipairs(cls.mro) do
        note_class(base, P.compiled_module(type(base.namespace.__module__) == "string" and base.namespace.__module__ or "_io"))
      end
      for _, body in ipairs(running) do
        if known[body] then return known[body] end
      end
    end
    return {}
  end

  -- built-in functions whose one argument is counted in the other words
  local UNPACKED = {sorted = true, reversed = true}
  local function plural(n) return n == 1 and "argument" or "arguments" end
  local function label(who, qualified)
    if not who.name then return "function" end
    if who.class and not who.c then return who.name .. ".__init__" end
    if who.owner and (qualified or not who.c) then return who.owner .. "." .. who.name end
    return who.name
  end
  local function complain(who, qualified, text)
    P.fail("TypeError", label(who, qualified) .. (who.name and "() " or " ") .. text)
  end

  -- Python's own words for a function written in Python: n values were given for low to high places
  local function python_count(who, n, low, high)
    if n < low then return complain(who, true, "missing " .. low - n .. " required positional " .. plural(low - n)) end
    local range = low < high and "from " .. low .. " to " .. high or tostring(high)
    complain(who, true, "takes " .. range .. " positional " .. plural(high) .. " but " .. n
      .. (n == 1 and " was" or " were") .. " given")
  end

  -- args and kw do not fit a function of low to high positional arguments (no high: any number) and no keywords
  function P.bad_call(args, kw, low, high)
    local who, n = callee(args[1]), #args
    if kw and #kw > 0 then
      if who.name and not who.c then complain(who, true, "got an unexpected keyword argument " .. P.repr(kw[1][1])) end
      complain(who, true, "takes no keyword arguments")
    end
    if who.name and not who.c then python_count(who, n, low, high) end
    if who.method then n, low, high = n - 1, low - 1, high and high - 1 end
    if high == 0 and who.name then complain(who, true, "takes no arguments (" .. n .. " given)") end
    if low == 1 and high == 1 and who.name and not UNPACKED[who.name] then
      complain(who, true, "takes exactly one argument (" .. n .. " given)")
    end
    local bound = low == high and "" or n < low and "at least " or "at most "
    local wanted = n < low and low or high
    P.fail("TypeError", (who.name and who.name .. " " or "") .. "expected " .. bound .. wanted .. " " .. plural(wanted)
      .. ", got " .. n)
  end

  -- the same for one whose arguments may be named: more than high positional ones, a name it does not have or one that
  -- is given twice, and required ones without a value
  function P.too_many(n, low, high)
    local who = callee()
    if who.c or not who.name then
      complain(who, false, "takes at most " .. high .. " " .. plural(high) .. " (" .. n .. " given)")
    end
    -- the names leave self out, as the caller did
    local self = (who.method or who.class) and 1 or 0
    python_count(who, n + self, low + self, high + self)
  end
  function P.bad_keyword(name, twice)
    local who = callee()
    name = P.repr(name)
    if twice then complain(who, false, "got multiple values for argument " .. name) end
    complain(who, false, "got an unexpected keyword argument " .. name)
  end
  -- names: those of the parameters; `values` holds the ones given, by place or by name
  function P.missing_arguments(values, names, required)
    local who = callee()
    local lost = {}
    for i = 1, required do
      if values[i] == nil and values[names[i]] == nil then
        if who.c or not who.name then
          complain(who, false, "missing required argument " .. P.repr(names[i]) .. " (pos " .. i .. ")")
        end
        lost[#lost + 1] = P.repr(names[i])
      end
    end
    local n = #lost
    local last = table.remove(lost)
    if n == 2 then last = lost[1] .. " and " .. last
    elseif n > 2 then last = table.concat(lost, ", ") .. ", and " .. last end
    complain(who, true, "missing " .. n .. " required positional " .. plural(n) .. ": " .. last)
  end

  -- the texts of the usual complaints about one value
  -- The interpreter's messages name a type written in C with its module.
  local COMPILED = {
    datetime = true, decimal = true, re = true, _io = true, itertools = true, array = true, _thread = true, operator = true,
    collections = {deque = true, OrderedDict = true, defaultdict = true},
    functools = {partial = true}, types = {SimpleNamespace = true},
  }
  function P.type_name(value)
    local cls = P.typeof(value)
    local module = kind(cls) == "class" and cls.namespace.__module__
    local compiled = type(module) == "string" and COMPILED[module]
    if compiled and (compiled == true or compiled[cls.name]) then return module .. "." .. cls.name end
    return cls.name
  end
  function P.must_be(what, wanted, value)
    return what .. " must be " .. wanted .. ", not " .. (value == P.none and "None" or P.type_name(value))
  end
  function P.bad_attribute_name(name) return "attribute name must be string, not '" .. P.type_name(name) .. "'" end
  function P.not_exception(value)
    return "exceptions must be classes or instances deriving from BaseException, not " .. P.type_name(value)
  end
  -- NAME.__new__(cls) of a type that is not NAME's
  function P.bad_allocation(name, cls)
    if kind(cls) ~= "class" then
      return name .. ".__new__(X): X is not a type object (" .. (cls == nil and "nothing" or P.type_name(cls)) .. ")"
    end
    return name .. ".__new__(" .. cls.name .. "): " .. cls.name .. " is not a subtype of " .. name
  end
  -- a method taken from its class and called on an object of another one
  function P.wrong_receiver(name, owner, value)
    if value == nil then return "unbound method " .. owner .. "." .. name .. "() needs an argument" end
    return "descriptor '" .. name .. "' for '" .. owner .. "' objects doesn't apply to a '" .. P.type_name(value)
      .. "' object"
  end
  -- a method that wants low to high arguments, self among them, no keywords and an object of the owner's type
  function P.bad_method_call(name, owner, args, kw, low, high)
    if #kw > 0 or #args < low or high and #args > high then P.bad_call(args, kw, low, high) end
    P.fail("TypeError", P.wrong_receiver(name, owner, args[1]))
  end
end
