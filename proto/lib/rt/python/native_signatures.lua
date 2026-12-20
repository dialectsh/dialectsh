-- SPDX-License-Identifier: MIT
-- Index native callables for inspect and __text_signature__. Only visit modules
-- already loaded in this interpreter, without invoking Python descriptors.
return function(P, f, extra)
  local key = extra and "module_signature_cache" or "signature_cache"
  local cache = P[key]
  if not cache then
    cache = {seen = {}, entries = {}}
    local data = R.need(extra and "python/module_signatures" or "python/signature_data")
    cache.modules = {}
    for _, row in ipairs(data) do
      local module = row[1]
      if not cache.modules[module] then
        cache.modules[module] = {}
        cache.modules[#cache.modules + 1] = module
      end
      table.insert(cache.modules[module], row)
    end
    P[key] = cache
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
    for _, row in ipairs(cache.modules[module]) do
      local _, owners, names, text = table.unpack(row)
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

  for _, module in ipairs(cache.modules) do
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
