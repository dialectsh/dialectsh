-- SPDX-License-Identifier: MIT
-- Shared mapping operations for **, dict.update, dictionary displays and unions.
local M = {}

function M.install(P)
  local B, kind, fail = P.builtins, P.kind, P.fail

  -- Check the key (including ** duplicate detection) before invoking a custom
  -- __getitem__. Exhaust a generic mapping's key iterator before any reads.
  function P.merge_mapping(source, put, check, pairs_allowed)
    local raw = P.mapping_data(source) or P.payload(source)
    if kind(raw) == "dict" and (kind(source) ~= "instance" or P.mapping_data(source)
      or P.special_raw(source, "__iter__") == B.dict.namespace.__iter__) then
      local size = raw.n
      for _, key in ipairs(raw.keys) do
        if check then check(key) end
        put(key, P.stored(raw, key), raw)
        if raw.n ~= size then fail("RuntimeError", "dict mutated during update") end
      end
      return
    end
    local get_keys = P.optional_attr(source, "keys")
    if get_keys == nil then
      if not pairs_allowed then fail("TypeError", "'" .. P.type_name(source) .. "' object is not a mapping") end
      local index = -1
      for pair in P.iter(source) do
        index = index + 1
        local parts = {}
        local ok, err = pcall(P.extend, parts, pair)
        if not ok then
          if not P.is_exception(err, "TypeError") then error(err, 0) end
          fail("TypeError", "cannot convert dictionary update sequence element #" .. index .. " to a sequence")
        end
        if #parts ~= 2 then
          fail("ValueError",
            "dictionary update sequence element #" .. index .. " has length " .. #parts .. "; 2 is required")
        end
        put(parts[1], parts[2])
      end
      return
    end
    local keys = {}
    P.extend(keys, P.call(get_keys, {}, {}))
    for _, key in ipairs(keys) do
      if check then check(key) end
      put(key, P.get(source, key))
    end
  end

  function P.update(target, source, pairs_allowed)
    P.merge_mapping(source, function(key, value, origin)
      P.insert_known(target, key, value, origin)
    end, nil, pairs_allowed)
  end

  local function call_name(callable)
    local fn = kind(callable) == "bound" and callable.fn or callable
    if kind(fn) == "function" then
      local module = type(fn.module) == "string" and fn.module .. "." or ""
      return module .. P.payload(fn.qualname or fn.name) .. "() "
    end
    local label = kind(fn) == "native" and (fn.function_name or fn.method or fn.name)
    return label and label .. "() " or ""
  end

  -- f(*value)
  function P.spread(args, value, callable)
    if not P.iterable(value) then
      fail("TypeError", call_name(callable) .. "argument after * must be an iterable, not " .. P.type_name(value))
    end
    P.extend(args, value)
  end

  -- Each keyword is {text, value, original_key_if_distinct}.
  function P.keyword(kw, name, value, callable)
    local function check(key)
      for _, entry in ipairs(kw) do
        local first = entry[3] or entry[1]
        if rawequal(first, key) or P.truth(P.eq(first, key)) then
          fail("TypeError", call_name(callable) .. "got multiple values for keyword argument '" .. P.show(key) .. "'")
        end
      end
    end
    local function put(key, item)
      local text = P.payload(key)
      if type(text) ~= "string" then fail("TypeError", "keywords must be strings") end
      -- Keep the original key for Python binding and **kwargs forwarding.
      kw[#kw+1] = {text, item, key ~= text and key or nil}
    end
    if name == nil then
      if kind(P.payload(value)) ~= "dict" and P.optional_attr(value, "keys") == nil then
        fail("TypeError", call_name(callable) .. "argument after ** must be a mapping, not " .. P.type_name(value))
      end
      return P.merge_mapping(value, put, check)
    end
    check(name)
    put(name, value)
  end

  function P.dict_union(a, b)
    a, b = P.payload(a), P.payload(b)
    if kind(a) ~= "dict" or kind(b) ~= "dict" then return P.notimpl end
    local result = P.dict_copy(a)
    P.update(result, b)
    return result
  end

  function P.install_dict(promote, simple, unwrap)
    local base = promote("dict", "dict", P.dict)
    local ns = base.namespace
    ns.__hash__ = P.none
    ns.__init__ = P.native_method(function(args, kw) return P.call(ns.update, args, kw) end)
    ns.__getitem__ = P.native_method(function(args, kw)
      if #args ~= 2 or #kw ~= 0 then P.bad_call(args, kw, 2, 2) end
      local obj, key = args[1], args[2]
      local result = P.lookup(unwrap(base, obj), key)
      if result ~= nil then return result end
      local missing = P.special(obj, "__missing__")
      if missing then return P.call(missing, {key}, {}) end
      fail("KeyError", key)
    end)
    ns.fromkeys = P.call(B.classmethod, {P.native(function(args, kw)
      if #args < 2 or #args > 3 or #kw ~= 0 then P.bad_call(args, kw, 2, 3) end
      local result = P.call(args[1], {}, {})
      local value = args[3]
      if value == nil then value = P.none end
      for key in P.iter(args[2]) do P.set(result, key, value) end
      return result
    end)}, {})
    ns.fromkeys.callable.function_name="fromkeys"
    simple(base, "__len__", 0, P.length)
    simple(base, "__iter__", 0, P.iter_object)
    simple(base, "__reversed__", 0, P.reversed_dict)
    simple(base, "__repr__", 0, P.repr).storage_repr = true
    for _, name in ipairs({"__eq__", "__ne__"}) do
      simple(base, name, 1, function(x, y)
        y = P.payload(y)
        if kind(y) ~= "dict" then return P.notimpl end
        return P.eq(x, y) == (name == "__eq__")
      end)
    end
    simple(base, "__or__", 1, P.dict_union)
    simple(base, "__ror__", 1, function(x, y) return P.dict_union(y, x) end)
    ns.__ior__ = P.native_method(function(args, kw)
      if #args ~= 2 or #kw ~= 0 then P.bad_call(args, kw, 2, 2) end
      P.update(unwrap(base, args[1]), args[2], true)
      return args[1]
    end)
  end
end

return M
