-- SPDX-License-Identifier: MIT
-- Index native callables for inspect and __text_signature__. Only visit modules
-- already loaded in this interpreter, without invoking Python descriptors.
local data = R.need("python/signature_data")
return function(P, f)
  local cache = P.signature_cache
  if not cache then
    cache = {seen = {}, entries = {}}
    P.signature_cache = cache
  end
  local function register(value, text)
    local kind = P.kind(value)
    if kind == "instance" and (value.cls == P.builtins.classmethod or value.cls == P.builtins.staticmethod) then
      value = value.callable
      kind = P.kind(value)
    end
    if kind == "native" or kind == "class" or kind == "type" then
      cache.entries[value] = text
    end
  end

  local function register_names(namespace, names, text, lookup)
    for name in names:gmatch("%S+") do
      register(lookup(namespace, name), text)
    end
  end

  local function member(namespace, name)
    return P.named_descriptor(namespace[name], name)
  end

  local function index_module(module, attributes)
    for _, row in ipairs(data) do
      local module_name, owners, names, text = table.unpack(row)
      if module_name == module then
        if owners == "" then
          register_names(attributes, names, text, P.lookup)
        else
          for owner in owners:gmatch("%S+") do
            local cls = P.lookup(attributes, owner)
            if P.kind(cls) == "class" then
              register_names(cls.namespace, names, text, member)
            end
          end
        end
      end
    end
  end

  for _, module in ipairs({"builtins", "operator", "itertools", "collections", "functools"}) do
    local obj = P.lookup(P.modules, module)
    if type(obj) == "table" and obj.attributes and not obj.initializing and cache.seen[module] ~= obj then
      cache.seen[module] = obj
      index_module(module, obj.attributes)
    end
  end
  if f.method and f.receiver ~= nil then
    local cls = P.typeof(f.receiver)
    for _, base in ipairs(cls.mro or {}) do
      local item = base.namespace[f.method]
      if item then return cache.entries[P.named_descriptor(item, f.method)] end
    end
  end
  return cache.entries[f]
end
