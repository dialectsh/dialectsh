-- SPDX-License-Identifier: MIT
-- Python 3.13 optimized frames expose a fresh write-through mapping per
-- f_locals access. locals() still returns an independent snapshot.
local M = {}

function M.install(P)
  local B, kind, fail, N = P.builtins, P.kind, P.fail, P.none
  B.id = P.native(function(args, kw)
    if #kw ~= 0 then fail("TypeError", "id() takes no keyword arguments") end
    if #args ~= 1 then fail("TypeError", "id() takes exactly one argument (" .. #args .. " given)") end
    return P.object_id(args[1])
  end)
  B.ascii = P.native(function(args, kw)
    if #args ~= 1 or #kw ~= 0 then P.bad_call(args, kw, 1, 1) end
    return P.ascii_object(args[1])
  end)

  local function sorted(values)
    return P.call(B.sorted, {values}, {})
  end
  -- Completion also uses this list directly, bypassing the __dir__ hooks in dir().
  function P.directory(obj)
    local names = P.dict()
    local function add(name) P.set(names, name, true) end
    local function include(values)
      for name in pairs(values or {}) do add(name) end
    end
    local tag = kind(obj)
    if tag == "alias" or tag == "union" then
      add("__args__")
      add("__parameters__")
      if tag == "alias" or obj.typing then add("__origin__") end
      if tag == "alias" and obj.origin.annotated then add("__metadata__") end
      if tag == "alias" and kind(obj.origin)=="class" then
        local origin=obj.origin.typing_origin or obj.origin
        for _,base in ipairs(origin.mro or {}) do
          for name in pairs(base.namespace) do
            if not name:match("^__.*__$") then add(name) end
          end
        end
      end
    end
    if tag == "instance" and obj.module_name then
      return obj.attributes
    end
    if tag == "instance" or tag == "function" then
      if obj.attributes then
        for _, name in ipairs(P.payload(obj.attributes).keys) do add(name) end
      end
      include(obj.attrs)
    end
    local cls = tag == "class" and obj or P.typeof(obj)
    for _, base in ipairs(cls.mro or {}) do include(base.namespace) end
    include(P.method_tables[tag])
    add("__class__")
    if tag == "function" then
      for _, key in ipairs({"__annotations__", "__builtins__", "__closure__", "__code__", "__defaults__", "__dict__",
        "__doc__", "__globals__", "__kwdefaults__", "__module__", "__name__", "__qualname__", "__type_params__"}) do
        add(key)
      end
    end
    return names
  end
  B.dir = P.native(function(args, kw)
    if #args > 1 or #kw ~= 0 then P.bad_call(args, kw, 0, 1) end
    if #args == 0 then
      local mapping = P.locals()
      return sorted(P.call(P.attr(mapping, "keys"), {}, {}))
    end
    -- A module's own __dir__ function comes first, as module.__dir__ does it.
    if kind(args[1]) == "instance" and args[1].module_name then
      local hook = P.read_attribute(args[1], "__dir__")
      if hook ~= nil and hook ~= B.object.namespace.__dir__ then return sorted(P.call(hook, {}, {})) end
      return sorted(P.directory(args[1]))
    end
    local hook = P.special(args[1], "__dir__")
    if hook ~= nil then return sorted(P.call(hook, {}, {})) end
    return sorted(P.directory(args[1]))
  end)
  -- object.__dir__, reached through super().__dir__() in a class's own __dir__.
  B.object.namespace.__dir__ = P.checked_method(1, function(obj)
    local names = {}
    for _, key in ipairs(P.payload(P.directory(obj)).keys) do names[#names + 1] = key end
    return P.list(names)
  end)

  local Proxy = P.class("FrameLocalsProxy", {B.object}, {__hash__=N})
  Proxy.final = true
  Proxy.constructor = P.native(function() fail("TypeError", "cannot create 'FrameLocalsProxy' instances") end)
  function P.frame_locals(frame)
    if frame.mapping then return frame.mapping end
    local obj = P.instance(Proxy)
    obj.frame = frame
    return obj
  end

  local function contains_name(names, name)
    for _, key in ipairs(names) do
      if key == name then return true end
    end
    return false
  end

  -- A cell can also have a local slot. Both refer to the same table key.
  local function owner(frame, name)
    if type(name) ~= "string" then return end
    local overlay = frame.overlay
    while overlay do
      if contains_name(overlay.names, name) then return overlay.env end
      overlay = overlay.parent
    end
    if contains_name(frame.code.fields.data, name) or contains_name(frame.code.cells.data, name) then
      return frame.env
    end
    for i, key in ipairs(frame.code.free.data) do
      if key == name and frame.free then return frame.free[i] end
    end
  end
  local function put(frame, key, value)
    local name = P.payload(key)
    local env = owner(frame, name)
    if env then
      env[name] = value
    else
      if not frame.extra then frame.extra = P.dict() end
      P.set(frame.extra, key, value)
    end
    return N
  end
  local function get(frame, key, default)
    local value = P.lookup(P.snapshot(frame), key)
    if value ~= nil then return value end
    if default ~= nil then return default end
    fail("KeyError", key)
  end
  local function pop(frame, key, default)
    if owner(frame, P.payload(key)) then fail("ValueError", "cannot remove local variables") end
    if not frame.extra then frame.extra = P.dict() end
    return P.pop(frame.extra, key, default)
  end

  local function method(name, low, high, fn)
    Proxy.namespace[name] = P.native_method(function(args, kw)
      if #kw > 0 or #args < low+1 or #args > high+1 or not P.isinstance(args[1], Proxy) then
        P.bad_method_call(name, "FrameLocalsProxy", args, kw, low + 1, high + 1)
      end
      return fn(args[1].frame, table.unpack(args, 2))
    end)
  end
  method("__getitem__", 1, 1, get)
  method("__setitem__", 2, 2, put)
  method("__delitem__", 1, 1, function(frame, key)
    pop(frame, key)
    return N
  end)
  method("__iter__", 0, 0, function(frame) return P.iter_object(P.snapshot(frame)) end)
  method("__reversed__", 0, 0, function(frame) return P.call(B.reversed, {P.snapshot(frame)}, {}) end)
  method("__contains__", 1, 1, function(frame, key) return P.has(P.snapshot(frame), key) end)
  method("__len__", 0, 0, function(frame) return P.snapshot(frame).n end)
  method("__eq__", 1, 1, function(frame, other)
    if P.isinstance(other, Proxy) then other = P.snapshot(other.frame) end
    return P.eq(P.snapshot(frame), other)
  end)
  method("copy", 0, 0, P.snapshot)
  for _, name in ipairs({"keys", "items", "values"}) do
    method(name, 0, 0, function(frame)
      local view = P.call(P.attr(P.snapshot(frame), name), {}, {})
      return P.call(B.list, {view}, {})
    end)
  end
  method("pop", 1, 2, pop)
  method("get", 1, 2, function(frame, key, default)
    if default == nil then default = N end
    return get(frame, key, default)
  end)
  method("setdefault", 1, 2, function(frame, key, default)
    local value = P.lookup(P.snapshot(frame), key)
    if value ~= nil then return value end
    if default == nil then default = N end
    put(frame, key, default)
    return default
  end)
  method("update", 1, 1, function(frame, mapping)
    P.merge_mapping(mapping, function(k, v) put(frame, k, v) end)
    return N
  end)
  method("__or__", 1, 1, function(frame, other) return P.dict_union(P.snapshot(frame), other) end)
  method("__ror__", 1, 1, function(frame, other) return P.dict_union(other, P.snapshot(frame)) end)
end

return M
