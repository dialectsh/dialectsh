-- SPDX-License-Identifier: MIT
-- Install class lookup, descriptors and callable objects for core.lua and attribute access.
local M = {}

function M.install(P)
  local kind, fail = P.kind, P.fail
  local N, B = P.none, P.builtins

  function P.optional_attr(obj, name)
    local ok, method = pcall(P.attr, obj, name)
    if ok then return method end
    if type(method) == "table" and method.python and P.matches(method, B.AttributeError) then return nil end
    error(method, 0)
  end

  local Object, MappingProxy, Super
  -- nil is uncached, MISSING caches a miss, and false is a valid hit.
  local MISSING = {}
  -- Any class write can change inherited hits or misses. A shared generation
  -- lets each class discard stale entries on its next lookup.
  local epoch = 0

  local function class_search(cls, name, first)
    for i = first, #cls.mro do
      local value = cls.mro[i].namespace[name]
      if value ~= nil then return value end
    end
    return MISSING
  end

  local function lookup(cls, name)
    if cls.epoch ~= epoch then
      cls.cache = {}
      cls.epoch = epoch
    end
    local value = cls.cache[name]
    if value == nil then
      value = class_search(cls, name, 1)
      cls.cache[name] = value
    end
    return value
  end

  local function in_mro(cls, base)
    for _, candidate in ipairs(cls.mro) do
      if candidate == base then return true end
    end
    return false
  end

  function P.issubclass(cls, base)
    if kind(cls) ~= "class" or kind(base) ~= "class" then
      fail("TypeError",
        kind(cls) ~= "class" and "issubclass() arg 1 must be a class" or "issubclass() arg 2 must be a class, a tuple of classes, or a union")
    end
    return in_mro(cls, base)
  end

  function P.isinstance(obj, cls)
    if kind(cls) ~= "class" then
      fail("TypeError", "isinstance() arg 2 must be a type, a tuple of types, or a union")
    end
    if kind(obj) == "class" then return in_mro(obj.meta or B.type, cls) end
    return kind(obj) == "instance" and in_mro(obj.cls, cls)
  end

  local has_finalizers = false
  local function instance(cls)
    -- Reserve room for the first field store without resizing the instance.
    local obj = {tag = "instance", cls = cls, class = cls, attrs = {}, attributes = nil}
    if P.gc_instances then P.gc_instances[obj] = 0 end
    if has_finalizers and cls.mro and lookup(cls, "__del__") ~= MISSING then
      if not P.track_finalizer then R.need("python/finalizers")(P) end
      P.track_finalizer(obj)
    end
    return obj
  end

  P.instance = instance

  -- A builtin function assigned by Python code is not a method descriptor.
  -- Descriptors installed by the runtime opt into receiver binding.
  function P.native_method(body)
    local method = P.native(body)
    method.descriptor = true
    return method
  end

  -- A native body can implement several slots. Keep a stable descriptor per
  -- spelling without changing the shared implementation or a Python alias.
  local descriptors = setmetatable({}, {__mode = "k"})
  function P.named_descriptor(value, name, cls)
    if kind(value) ~= "native" or not value.descriptor or value.slot_name then return value end
    local slots = descriptors[value]
    if not slots then
      slots = {}
      descriptors[value] = slots
    end
    if not slots[name] then
      slots[name] = setmetatable({slot_name = name}, {__index = value})
    end
    local slot=slots[name]
    if cls and not slot.slot_owner then
      for _,base in ipairs(cls.mro) do
        if base.namespace[name]==value then
          slot.slot_owner=base
          break
        end
      end
    end
    return slot
  end

  local function bound(fn, receiver)
    return {tag = "bound", fn = fn, receiver = receiver}
  end

  local bind
  local function slot(descriptor, name)
    if kind(descriptor) == "instance" then
      return lookup(descriptor.cls, name)
    elseif kind(descriptor) == "class" and descriptor.meta and descriptor.meta ~= B.type then
      local value = P.special_raw(descriptor, name)
      if value ~= nil then return value end
    end
    return MISSING
  end

  bind = function(value, obj, owner)
    if (kind(value) == "function" or (kind(value) == "native" and value.descriptor)) and obj ~= N then
      return bound(value, obj)
    end
    local getter = slot(value, "__get__")
    if getter ~= MISSING then
      return P.call(getter, {value, obj, owner}, {})
    end
    return value
  end

  local function data_descriptor(value)
    return slot(value, "__set__") ~= MISSING or slot(value, "__delete__") ~= MISSING
  end

  function P.merge_mro(mro, sequences)
    while true do
      local candidate, remaining
      for _, seq in ipairs(sequences) do
        local head = seq.values[seq.index]
        if head then
          remaining = true
          local blocked = false
          for _, other in ipairs(sequences) do
            for i = other.index + 1, #other.values do
              if other.values[i] == head then
                blocked = true
                break
              end
            end
            if blocked then break end
          end
          if not blocked then
            candidate = head
            break
          end
        end
      end
      if not remaining then break end
      if candidate == nil then fail("TypeError", "inconsistent MRO") end
      mro[#mro + 1] = candidate
      for _, seq in ipairs(sequences) do
        if seq.values[seq.index] == candidate then
          seq.index = seq.index + 1
        end
      end
    end
    return mro
  end

  local function compute_mro(cls, bases)
    local mro, sequences, seen = {cls}, {}, {}
    local layout
    for _, base in ipairs(bases) do
      if kind(base) ~= "class" or seen[base] then
        fail("TypeError", seen[base] and "duplicate base class " .. base.name or "bases must be types")
      end
      if base.final then
        local module = base.namespace.__module__
        local name = base.name
        if type(module) == "string" and module ~= "builtins" then name = module .. "." .. name end
        fail("TypeError", "type '" .. name .. "' is not an acceptable base type")
      end
      if base.layout then
        if layout and layout ~= base.layout then
          fail("TypeError", "multiple bases have instance lay-out conflict")
        end
        layout = base.layout
      end
      seen[base] = true
      sequences[#sequences + 1] = {values = base.mro, index = 1}
    end
    sequences[#sequences + 1] = {values = bases, index = 1}
    return P.merge_mro(mro, sequences), layout
  end

  local function best_base(bases)
    local winner, winner_solid
    for _, base in ipairs(bases) do
      local s = base.solid or base.layout
      if s then
        if not winner_solid or P.issubclass(s, winner_solid) then
          winner, winner_solid = base, s
        end
      end
    end
    return winner or bases[1] or N
  end

  local function register_subclass(cls, bases)
    for _, base in ipairs(bases) do
      if not base.subclasses then base.subclasses = setmetatable({}, {__mode = "k"}) end
      base.subclasses[cls] = true
    end
  end

  local function apply_custom_mro(cls, meta)
    if meta and meta ~= B.type then
      local custom = P.special_raw(cls, "mro")
      if custom ~= nil then
        local raw = {}
        P.extend(raw, P.call(bind(custom, cls, meta), {}, {}))
        for _, entry in ipairs(raw) do
          if kind(entry) ~= "class" then fail("TypeError", "mro() returned a non-class") end
        end
        cls.mro = raw
      end
    end
  end

  local function recompute_mro(cls)
    local mro = compute_mro(cls, cls.bases)
    cls.mro = mro
    apply_custom_mro(cls, cls.meta)
    if cls.subclasses then
      for sub in pairs(cls.subclasses) do
        recompute_mro(sub)
      end
    end
  end

  -- An override installs a numeric addition slot. Restoring the sequence
  -- descriptor later leaves this slot in place for the class and its children.
  local function mark_addition(cls, name, seen)
    if seen[cls] then return end
    seen[cls] = true
    cls.numeric_add = true
    -- A write only reaches subclasses inheriting this particular name.
    if cls.subclasses then
      for child in pairs(cls.subclasses) do
        if child.namespace[name] == nil then mark_addition(child, name, seen) end
      end
    end
  end

  local function note_addition(cls, name, value)
    if value == nil or not cls.layout then return end
    if name == "__radd__" or (name == "__add__" and
        (kind(value) ~= "native" or value.concat_base ~= cls.layout)) then
      mark_addition(cls, name, {})
    end
  end

  -- Classes are numbered so a module loader can tell which ones its module made.
  P.class_serial = 0
  function P.class(name, bases, namespace, ordered_names, meta)
    if #bases == 0 and Object then bases = {Object} end
    P.class_serial = P.class_serial + 1
    local dictcell = namespace.__classdictcell__
    namespace.__classdictcell__ = nil
    local cell, qualified = namespace.__classcell__, namespace.__qualname__
    if qualified ~= nil and type(P.payload(qualified)) ~= "string" then
      fail("TypeError", "type __qualname__ must be a str, not " .. P.type_name(qualified))
    end
    namespace.__classcell__, namespace.__qualname__ = nil, nil
    local cls = {tag = "class", name = name, namespace = namespace, order = ordered_names,
          meta = meta, qualname = qualified or name, serial = P.class_serial,
          epoch = epoch, cache = {}, bases = bases}
    local mro, layout = compute_mro(cls, bases)
    cls.layout = layout
    if layout then
      for _, base in ipairs(bases) do
        if base.numeric_add then cls.numeric_add = true end
      end
    end
    note_addition(cls, "__add__", namespace.__add__)
    note_addition(cls, "__radd__", namespace.__radd__)
    cls.mro = mro
    if namespace.__del__ ~= nil then has_finalizers = true end
    apply_custom_mro(cls, meta)
    register_subclass(cls, bases)
    if ordered_names then
      if P.generic_class then P.generic_class(cls) end
      P.define_attributes(cls)
    end
    if cell ~= nil then
      P.cell_write(cell, cls)
    end
    if namespace.__eq__ ~= nil and namespace.__hash__ == nil then namespace.__hash__ = N end
    for _, value in pairs(namespace) do
      if kind(value) == "function" and not value.qualname and value.name then
        value.qualname = name .. "." .. value.name
      end
    end

    if dictcell ~= nil then
      P.cell_write(dictcell, P.expose_namespace(cls))
    end
    -- __set_name__ may replace or delete descriptors yet to be visited.
    local pending = {}
    local function record(key)
      pending[#pending + 1] = {key, namespace[key]}
    end
    if ordered_names then
      for _, key in ipairs(ordered_names) do record(key) end
    else
      for key in pairs(namespace) do record(key) end
    end
    for _, pair in ipairs(pending) do
      local key, value = pair[1], pair[2]
      P.set_descriptor_name(cls, key, value)
    end
    return cls
  end

  function P.has_next_slot(obj, expected)
    local cls = obj.cls
    if cls.epoch == epoch then
      local entry = cls.cache.__next__
      if entry ~= nil then return entry == expected end
    end
    return lookup(cls, "__next__") == expected
  end

  function P.set_descriptor_name(cls, key, value)
    local callback = slot(value, "__set_name__")
    if callback ~= MISSING then
      local ok, err = pcall(P.call, bind(callback, value, value.cls or value.meta), {cls, key}, {})
      if not ok then
        if P.is_exception(err) then
          local note = "Error calling __set_name__ on '" .. P.typeof(value).name ..
            "' instance '" .. key .. "' in '" .. cls.name .. "'"
          pcall(P.call, B.BaseException.namespace.add_note, {err, note}, {})
        end
        error(err, 0)
      end
    end
  end

  function P.special_raw(obj, name)
    local tag = kind(obj)
    if tag == "class" and obj.meta and obj.meta ~= B.type then
      -- Only custom metaclass and mixin slots participate here. The default
      -- type and object slots implement ordinary class operations below.
      for _, base in ipairs(obj.meta.mro) do
        if base ~= B.type and base ~= Object then
          local value = base.namespace[name]
          if value ~= nil then return value end
        end
      end
      return nil
    end
    if tag ~= "instance" then return nil end
    local method = lookup(obj.cls, name)
    if method ~= MISSING then return method end
  end

  function P.special(obj, name, split)
    local method
    if split and type(obj) == "table" and obj.tag == "instance" then
      method = lookup(obj.cls, name)
      if method == MISSING then return end
    else
      method = P.special_raw(obj, name)
    end
    if split and type(method) == "table" and method.tag == "function" and obj ~= N then
      return method, obj
    end
    if method ~= nil then return bind(method, obj, obj.cls or obj.meta) end
  end

  -- A str subclass can have its own hash. Type lookup suppresses a
  -- failing hash, whereas lookup in the instance dictionary propagates it.
  local function attribute_entry(cls, name, key)
    if name ~= key then
      local ok, hash = pcall(P.call, B.hash, {key}, {})
      if not ok then
        if not P.is_exception(hash) then error(hash, 0) end
        return MISSING, true
      end
      if hash ~= P.call(B.hash, {name}, {}) then return MISSING, true end
    end
    return lookup(cls, name)
  end

  local function instance_attr(obj, key)
    local name = P.payload(key)
    if type(name) ~= "string" then fail("TypeError", P.bad_attribute_name(key)) end
    if kind(obj) ~= "instance" then
      if kind(obj) == "class" then return P.class_attr(obj, name) end
      return P.attr(obj, name)
    end
    local value, mismatch = attribute_entry(obj.cls, name, key)
    if not mismatch and name == "__class__" and value == MISSING then return obj.cls end
    if data_descriptor(value) and slot(value, "__get__") ~= MISSING then
      return bind(value, obj, obj.cls)
    end
    local own = obj.attrs[name]
    if own == nil then
      if key ~= name and obj.cls.has_dict and not obj.attributes then P.attribute_dict(obj) end
      own = P.read_attribute(obj, key)
    end
    if own ~= nil then return own end
    if value == MISSING then P.missing_field(obj, name) end
    return bind(P.named_descriptor(value, name, obj.cls), obj, obj.cls)
  end

  local function init_super(self, cls, obj)
    if cls == nil then
      local frame = P.current_frame()
      if not frame or not frame.code then fail("RuntimeError", "super(): no current frame") end
      local code = frame.code
      if (code.argcount or 0) == 0 then fail("RuntimeError", "super(): no arguments") end
      local first_name = code.fields.data[1]
      obj = frame.env and frame.env[first_name]
      if obj == nil and frame.free then
        for i, fname in ipairs(code.free.data) do
          if fname == first_name and frame.free[i] then
            obj = frame.free[i][first_name]
            break
          end
        end
      end
      if obj == nil then fail("RuntimeError", "super(): arg[0] deleted") end
      if frame.free then
        for i, fname in ipairs(code.free.data) do
          if fname == "__class__" and frame.free[i] then
            cls = frame.free[i].__class__
            break
          end
        end
      end
      if cls == nil and frame.env then cls = frame.env.__class__ end
      if cls == nil then fail("RuntimeError", "super(): __class__ cell not found") end
    end
    if kind(cls) ~= "class" then fail("TypeError", P.must_be("super() argument 1", "a type", cls)) end
    if obj == nil or obj == N then
      self.anchor, self.obj, self.owner, self.class_bound = cls, N, N, false
      return
    end
    local owner = kind(obj) == "class" and obj or P.typeof(obj)
    local class_bound = kind(obj) == "class"
    if class_bound and not in_mro(obj, cls) then
      owner, class_bound = obj.meta or B.type, false
    end
    if kind(owner) ~= "class" or not in_mro(owner, cls) then
      fail("TypeError", "super(type, obj): obj (" .. (kind(obj) == "class" and "type " or "instance of ")
        .. (kind(obj) == "class" and obj or P.typeof(obj)).name .. ") is not an instance or subtype of type ("
        .. cls.name .. ").")
    end
    self.anchor, self.obj, self.owner, self.class_bound = cls, obj, owner, class_bound
  end

  function P.super(cls, obj)
    local s = instance(Super)
    init_super(s, cls, obj)
    return s
  end

  -- Keep raw descriptor objects in the mapping. Regular attribute lookup
  -- binds them, while reads through the class namespace must leave them alone.
  local function class_storage(cls)
    if not cls.mapping then
      local mapping = P.dict()
      local function retain(name)
        local value = cls.namespace[name]
        if value ~= nil then P.set(mapping, name, P.named_descriptor(value, name, cls)) end
      end
      retain("__module__")
      for _, name in ipairs(cls.order or {}) do retain(name) end
      for name in pairs(cls.namespace) do retain(name) end
      cls.mapping = mapping
    end
    return cls.mapping
  end

  -- Python 3.13 supplies a cell for methods that reference __classdict__.
  -- Writes to its dictionary must also invalidate cached descriptor lookups.
  function P.expose_namespace(cls)
    local mapping = class_storage(cls)
    mapping.changed = function(key, value)
      key = P.payload(key)
      if type(key) == "string" then
        cls.namespace[key] = value
        epoch = epoch + 1
      end
    end
    return mapping
  end

  function P.mapping_proxy(mapping)
    local proxy = instance(MappingProxy)
    proxy.mapping = P.payload(mapping)
    if proxy.mapping ~= mapping then proxy.original = mapping end
    return proxy
  end

  -- A call made through a primitive, e.g. d.__ior__(x), binds the same
  -- descriptor that a subclass can reach via super().
  -- object's methods that work on any value; the attribute hooks act through the generic paths.
  local generic_methods = {__init__ = true, __str__ = true, __format__ = true, __dir__ = true, __init_subclass__ = true,
    __subclasshook__ = true, __lt__ = true, __le__ = true, __gt__ = true, __ge__ = true}
  local attribute_hooks = {
    __getattribute__ = function(obj, args) return P.attr(obj, P.payload(args[1])) end,
    __setattr__ = function(obj, args) return P.setattr(obj, args[1], args[2]) end,
    __delattr__ = function(obj, args) return P.delattr(obj, args[1]) end,
    __getstate__ = function() return N end,
  }
  -- Built-in values rebuild from their class and value (sets, lists and dicts from their items).
  local function primitive_reduce(obj, protocol)
    local reg, cls = P.import_module("copyreg", 0), P.typeof(obj)
    local tag = kind(obj)
    if tag == "set" or tag == "frozenset" then return P.tuple({cls, P.tuple({P.call(B.list, {obj}, {})}), N}) end
    if protocol < 2 then return P.tuple({P.attr(reg, "_reconstructor"), P.tuple({cls, cls, obj})}) end
    local newobj = P.attr(reg, "__newobj__")
    if tag == "list" then return P.tuple({newobj, P.tuple({cls}), N, P.call(B.iter, {obj}, {}), N}) end
    if tag == "dict" then
      local items = P.call(B.iter, {P.call(P.attr(obj, "items"), {}, {})}, {})
      return P.tuple({newobj, P.tuple({cls}), N, N, items})
    end
    return P.tuple({newobj, P.tuple({cls, obj}), N, N, N})
  end
  attribute_hooks.__reduce_ex__ = function(obj, args) return primitive_reduce(obj, P.index(args[1])) end
  attribute_hooks.__reduce__ = function(obj) return primitive_reduce(obj, 0) end
  function P.primitive_method(cls, obj, name)
    for _, base in ipairs(cls.mro) do
      if base == Object and attribute_hooks[name] then
        local hook = attribute_hooks[name]
        local arity = name == "__setattr__" and 2 or (name == "__getstate__" or name == "__reduce__") and 0 or 1
        return P.native(function(args, kw)
          if #kw ~= 0 or #args ~= arity then fail("TypeError", "expected " .. arity .. " arguments, got " .. #args) end
          return hook(obj, args)
        end)
      end
      if base == Object and not generic_methods[name] then break end
      local item = base.namespace[name]
      if item ~= nil then
        if kind(item) == "native" and item.descriptor then return bound(P.named_descriptor(item, name), obj) end
        if item == N or kind(item) == "native" then return item end
        if slot(item, "__get__") ~= MISSING then return bind(item, obj, cls) end
        return nil
      end
    end
  end

  function P.class_attr(obj, name)
    name = P.payload(name)
    if type(name) ~= "string" then fail("TypeError", P.bad_attribute_name(name)) end
    local meta = obj.meta or B.type
    local entry = lookup(meta, name)
    if data_descriptor(entry) and slot(entry, "__get__") ~= MISSING then
      return bind(entry, obj, meta)
    end
    local meta_override = meta ~= B.type and P.special_raw(obj, name) ~= nil
    if not meta_override then
      if name == "__name__" then return obj.name_object or obj.name end
      if name == "__class__" then return meta end
      if name == "__qualname__" then return obj.qualname end
      if name == "__mro__" then return P.tuple(obj.mro) end
      if name == "__type_params__" then return obj.namespace.__type_params__ or P.tuple({}) end
      if name == "__bases__" then return P.tuple(obj.bases) end
      if name == "__base__" then return best_base(obj.bases) end
      if name == "__dict__" then return P.mapping_proxy(class_storage(obj)) end
      -- A user class gets its own annotation mapping on first access, even
      -- when a base already has one. Keep existing mapping proxies live.
      if name == "__annotations__" and obj.order and obj.namespace[name] == nil then
        local ann = P.dict()
        obj.namespace[name] = ann
        if obj.mapping then P.set(obj.mapping, name, ann) end
        epoch = epoch + 1
      end
    end
    local value = lookup(obj, name)
    if value ~= MISSING then
      return bind(P.named_descriptor(value, name, obj), N, obj)
    end
    if entry ~= MISSING then return bind(entry, obj, meta) end
    P.missing_field(obj, name)
  end

  -- Compare against the original descriptors, even if object is later edited.
  local default_get, default_set, default_delete

  -- A current read epoch validates both hooks and the MRO cache.
  -- nil asks the caller to dispatch normally. MISSING is a cached miss.
  local function ordinary_entry(cls, name)
    if cls.read_epoch ~= epoch then
      if lookup(cls, "__getattribute__") ~= default_get or lookup(cls, "__getattr__") ~= MISSING then
        return nil
      end
      cls.read_epoch = epoch
    end
    local entry = cls.cache[name]
    if entry == nil then return lookup(cls, name) end
    return entry
  end

  -- Resolve before evaluating arguments. Only a plain function with
  -- no instance override can be split into function and receiver.
  function P.load_method(obj, name)
    local tag = type(obj)
    if tag == "table" then tag = obj.tag end
    -- These built-in values have no instance dictionary to shadow a method.
    if tag == "string" or tag == "list" or tag == "dict" or tag == "tuple" or tag == "set" then
      local method = P.method_tables[tag][name]
      if method then return method, obj end
    end
    if tag == "instance" and obj.attrs[name] == nil then
      local attrs = obj.attributes
      -- A hashed dictionary can run Python equality during lookup. Leave it
      -- to the full attribute path so side effects happen exactly once.
      if attrs and (attrs.tag ~= "dict" or attrs.hashes or attrs.data[name] ~= nil) then
        return (P.attr(obj, name))
      end
      local fn = ordinary_entry(obj.cls, name)
      if type(fn) == "table" and fn.tag == "function" then return fn, obj end
    end
    return (P.attr(obj, name))
  end

  -- Unboxed class constants cannot be descriptors. Always consult the
  -- live instance dictionary first, even for an inherited constant.
  local constants_key = {}
  function P.load_field(obj, name)
    if type(obj) == "table" then
      local tag = obj.tag
      -- Only plain type with no competing metaclass entry can use the class constant directly.
      if tag == "class" and obj.meta == B.type then
        local constants = obj.epoch == epoch and obj.cache[constants_key]
        if constants and constants[name] ~= nil then return constants[name] end
        if name:sub(1, 2) ~= "__" and lookup(B.type, name) == MISSING then
          local entry = lookup(obj, name)
          if type(entry) ~= "table" then
            if not constants then
              constants = {}
              obj.cache[constants_key] = constants
            end
            constants[name] = entry
            return entry
          end
        end
      elseif tag == "instance" and name ~= "__class__" then
        local cls = obj.cls
        local entry
        if cls.read_epoch == epoch then entry = cls.cache[name] end
        if entry == nil then entry = ordinary_entry(cls, name) end
        if entry == MISSING or (entry ~= nil and type(entry) ~= "table") then
          local value = obj.attrs[name]
          if value ~= nil then return value end
          local attrs = obj.attributes
          if attrs and attrs.tag ~= "dict" then return P.attr(obj, name) end
          if attrs then
            if attrs.hashes then value = P.lookup(attrs, name)
            else value = attrs.data[name] end
          end
          if value ~= nil then return value end
          if entry ~= MISSING then return entry end
          if attrs then P.missing_field(obj, name) end
        end
      end
    end
    return P.attr(obj, name)
  end

  function P.object_attr(obj, name)
    local t = kind(obj)
    if t == "instance" or t == "class" then
      -- During bootstrap default_get may still be unset. Once installed, both hooks must be ordinary.
      if t == "instance" and default_get and lookup(obj.cls, "__getattribute__") == default_get
        and lookup(obj.cls, "__getattr__") == MISSING then
        return instance_attr(obj, name)
      end
      local getter = P.special(obj, "__getattribute__")
      local fallback = P.special_raw(obj, "__getattr__")
      local function read()
        if getter ~= nil then return P.call(getter, {name}, {}) end
        if t == "class" then return P.class_attr(obj, name) end
        return instance_attr(obj, name)
      end
      if fallback == nil then return read() end
      local ok, value = pcall(read)
      if ok then return value end
      if not (type(value) == "table" and value.python and P.matches(value, B.AttributeError)) then error(value, 0) end
      return P.call(bind(fallback, obj, obj.cls or obj.meta), {name}, {})
    end
    fail("AttributeError", name)
  end

  local function instance_write(obj, key, value)
    local name = P.payload(key)
    if kind(obj) ~= "instance" or type(name) ~= "string" then fail("TypeError", P.bad_attribute_name(key)) end
    local descriptor, mismatch = attribute_entry(obj.cls, name, key)
    if not mismatch and name == "__class__" and descriptor == MISSING then return P.change_class(obj, value) end
    if data_descriptor(descriptor) then
      local setter = slot(descriptor, value == nil and "__delete__" or "__set__")
      if setter == MISSING then fail("AttributeError", name) end
      local args = value == nil and {obj} or {obj, value}
      P.call(bind(setter, descriptor, descriptor.cls or descriptor.meta), args, {})
    else
      if not obj.cls.has_dict then P.refuse_write(obj, name) end
      if key == name then P.write_attribute(obj, key, value)
      else
        local attrs = P.payload(P.attribute_dict(obj))
        local ok, err
        if value == nil then ok, err = pcall(P.pop, attrs, key, MISSING)
        else ok, err = pcall(P.set, attrs, key, value) end
        if err == MISSING then P.missing_field(obj, name) end
        if not ok then
          if P.is_exception(err) and P.matches(err, B.KeyError) then P.missing_field(obj, name) end
          error(err, 0)
        end
      end
    end
    return N
  end

  local function replace_bases(cls, value)
    if value == nil then fail("TypeError", "can't delete __bases__ attribute") end
    local raw = P.payload(value)
    if kind(raw) ~= "tuple" then fail("TypeError", "can only assign tuple to __bases__") end
    if raw.n == 0 then fail("TypeError", "can only assign non-empty tuple to " .. cls.name .. ".__bases__, not ()") end
    local new_bases = raw.data
    for _, base in ipairs(new_bases) do
      if kind(base) ~= "class" or base.final then fail("TypeError", "invalid base class") end
      if P.issubclass(base, cls) then fail("TypeError", "a __bases__ item causes an inheritance cycle") end
    end
    local _, layout = compute_mro(cls, new_bases)
    if layout ~= cls.layout then fail("TypeError", "__bases__ assignment: incompatible object layout") end
    local old_bases = cls.bases
    cls.bases = new_bases
    local ok, err = pcall(recompute_mro, cls)
    if not ok then
      cls.bases = old_bases
      recompute_mro(cls)
      error(err, 0)
    end
    register_subclass(cls, new_bases)
    epoch = epoch + 1
  end

  function P.class_write(obj, name, value)
    name = P.payload(name)
    if type(name) ~= "string" then fail("TypeError", P.bad_attribute_name(name)) end
    if name == "__del__" then has_finalizers = true end
    local entry = lookup(obj.meta or B.type, name)
    if data_descriptor(entry) then
      local setter = slot(entry, value == nil and "__delete__" or "__set__")
      if setter == MISSING then fail("AttributeError", name) end
      local args = value == nil and {obj} or {obj, value}
      P.call(bind(setter, entry, entry.cls or entry.meta), args, {})
      return N
    end
    if name == "__class__" then
      if value == nil or kind(value) ~= "class" or not P.issubclass(value, B.type) then
        fail("TypeError", "__class__ must be set to a class")
      end
      if not obj.order or not P.issubclass(value, obj.meta or B.type) then
        fail("TypeError", "__class__ assignment only supported for compatible mutable types")
      end
      obj.meta = value
      epoch = epoch + 1
      return N
    end
    if not obj.order then fail("TypeError", "cannot set " .. P.repr(name) .. " attribute of immutable type '" .. obj.name .. "'") end
    if name == "__name__" then
      local text = P.payload(value)
      if type(text) ~= "string" then
        fail("TypeError", "can only assign string to " .. obj.name .. ".__name__, not '" .. P.type_name(value) .. "'")
      end
      if text:find("\0", 1, true) then fail("ValueError", "type name must not contain null characters") end
      obj.name, obj.name_object = text, value
    elseif name == "__qualname__" then
      if type(P.payload(value)) ~= "string" then fail("TypeError", "can only assign string to __qualname__") end
      obj.qualname = value
    elseif name == "__bases__" then
      replace_bases(obj, value)
    elseif name == "__mro__" or name == "__dict__" then
      fail("AttributeError", "attribute '" .. name .. "' of 'type' objects is not writable")
    else
      if value == nil and obj.namespace[name] == nil then P.missing_field(obj, name) end
      -- The abstract flag is a side effect of assigning the type attribute.
      -- A namespace entry in a class body or inherited set does not set it.
      if name == "__abstractmethods__" then obj.abstract_type = value ~= nil and P.truth(value) end
      local mapping = class_storage(obj)
      if value == nil then P.delete(mapping, name) else P.set(mapping, name, P.named_descriptor(value, name)) end
      obj.namespace[name] = value
      note_addition(obj, name, value)
      -- Do not keep replaced attributes alive until the next lookup.
      obj.cache[name] = nil
      epoch = epoch + 1
    end
    return N
  end

  local function write(obj, name, value)
    local raw = P.payload(name)
    if type(raw) ~= "string" then fail("TypeError", P.bad_attribute_name(name)) end
    if kind(obj)=="alias" and value~=nil and not raw:match("^__.*__$") then
      local origin=obj.origin
      if kind(origin)=="class" then
        if origin.annotated then return write(obj.args.data[1],name,value) end
        if origin.parameters or origin.typing_origin then return write(origin.typing_origin or origin,name,value) end
      end
    end
    if kind(obj)=="native" and obj.metadata then
      if value==nil and obj.metadata[raw]==nil then P.missing_field(obj,raw) end
      obj.metadata[raw]=value
      return N
    end
    if kind(obj) == "function" then return P.function_write(obj, raw, value) end
    if kind(obj) == "generator" and (raw == "__name__" or raw == "__qualname__") then
      if type(P.payload(value)) ~= "string" then
        fail("TypeError", raw .. " must be set to a string object")
      end
      if raw == "__name__" then obj.name = value else obj.qualname = value end
      return N
    end
    if kind(obj) ~= "instance" and kind(obj) ~= "class" then P.refuse_write(obj, raw) end
    local method = value == nil and "__delattr__" or "__setattr__"
    local original = value == nil and default_delete or default_set
    if original and kind(obj) == "instance" and lookup(obj.cls, method) == original then
      return instance_write(obj, name, value)
    end
    local setter = P.special(obj, method)
    if setter ~= nil then return P.call(setter, value == nil and {name} or {name, value}, {}) end
    if kind(obj) == "class" then return P.class_write(obj, raw, value) end
    return instance_write(obj, name, value)
  end

  function P.store_field(obj, name, value)
    if type(obj) == "table" and obj.tag == "instance" and name ~= "__class__" then
      local cls = obj.cls
      local cache = cls.epoch == epoch and cls.cache
      if cls.has_dict and (cache and cache[name] or lookup(cls, name)) == MISSING
        and (cache and cache.__setattr__ or lookup(cls, "__setattr__")) == default_set then
        local attrs = obj.attributes
        if not attrs then
          obj.attributes = {tag="dict", data={[name]=value}, keys={name}, n=1}
          return
        end
        if attrs.tag == "dict" then return P.store_name(attrs, name, value) end
      end
    end
    return write(obj, name, value)
  end

  function P.setattr(obj, name, value) return write(obj, name, value) end
  function P.delattr(obj, name) return write(obj, name, nil) end

  local function call_with(fn, first, args, kw)
    local supplied = {first}
    for _, arg in ipairs(args) do supplied[#supplied + 1] = arg end
    return P.call(fn, supplied, kw)
  end

  local default_new
  local initializer_key = {}
  local function plain_initializer(cls)
    if cls.epoch == epoch and cls.cache[initializer_key] then return cls.cache[initializer_key] end
    if lookup(cls, "__new__") == default_new and Object.namespace.__new__ == default_new and not in_mro(cls, B.type) then
      local init = lookup(cls, "__init__")
      if type(init) == "table" and init.tag == "function" and init ~= Object.namespace.__init__ then
        cls.cache[initializer_key] = init
        return init
      end
    end
  end

  local function check_init(result)
    if result ~= N then fail("TypeError", "__init__() should return None, not '" .. P.type_name(result) .. "'") end
  end
  P.check_init = check_init

  function P.construct(cls, a, b)
    if not cls.abstract_type and not cls.constructor and cls.meta == B.type and not cls.layout then
      local init = plain_initializer(cls)
      if init then
        local obj = instance(cls)
        check_init(P.positional(init, obj, a, b))
        return obj
      end
    elseif cls.builtin_exception and not cls.constructor and not cls.meta
      and lookup(cls, "__new__") == P.exception_new and lookup(cls, "__init__") == P.exception_init then
      return P.make_exception(cls, {a, b})
    end
    return P.object_call(cls, {a, b}, {})
  end

  function P.instantiate(f, args, kw)
    if f.constructor then return P.call(f.constructor, args, kw) end
    local allocator = lookup(f, "__new__")
    local obj
    if allocator == MISSING then
      obj = instance(f)
    else
      obj = call_with(bind(allocator, N, f), f, args, kw)
    end
    if P.isinstance(obj, f) then
      local init = P.special(obj, "__init__")
      if init ~= nil then
        check_init(P.call(init, args, kw))
      elseif allocator == MISSING and (#args > 0 or #kw > 0) then
        fail("TypeError", f.name .. "() takes no arguments")
      end
    end
    return obj
  end

  function P.object_call(f, args, kw)
    local t = kind(f)
    if t == "type" and f.constructor then return P.call(f.constructor, args, kw) end
    if t == "bound" then return call_with(f.fn, f.receiver, args, kw) end
    if t == "class" then
      local call = P.special(f, "__call__")
      if call then return P.call(call, args, kw) end
      return P.instantiate(f, args, kw)
    elseif t == "instance" then
      local fn = P.special(f, "__call__")
      -- An instance used as __call__ dispatches again without a Python frame.
      local hops = 0
      while fn ~= nil and kind(fn) == "instance" do
        hops = hops + 1
        if hops > P.recursion_limit then fail("RecursionError", "maximum recursion depth exceeded") end
        fn = P.special(fn, "__call__")
      end
      if fn ~= nil then return P.call(fn, args, kw) end
    end
    fail("TypeError", "'" .. P.type_name(f) .. "' object is not callable")
  end

  local checked_method = P.checked_method

  Object = P.class("object", {}, {
    __getattribute__ = checked_method(2, instance_attr),
    __setattr__ = checked_method(3, instance_write),
    __delattr__ = checked_method(2, function(obj, name) return instance_write(obj, name, nil) end),
  })
  -- Direct lookup and super() must see the same defaults as the
  -- operators. In particular object.__repr__ bypasses user __repr__,
  -- while object.__str__ dispatches to it.
  local defaults = Object.namespace
  default_get, default_set, default_delete = defaults.__getattribute__, defaults.__setattr__, defaults.__delattr__
  defaults.__subclasshook__ = P.native(function(args, kw)
    if #kw ~= 0 then fail("TypeError", "__subclasshook__() takes no keyword arguments") end
    return P.notimpl
  end)
  defaults.__repr__ = checked_method(1, function(obj) return P.default_repr(obj) end)
  defaults.__str__ = checked_method(1, function(obj) return P.repr_object(obj) end)
  defaults.__hash__ = checked_method(1, function(obj) return P.object_id(obj) end)
  defaults.__format__ = checked_method(2, function(obj, spec)
    if P.payload(spec) ~= "" then fail("TypeError", "unsupported format string passed to " .. P.type_name(obj) .. ".__format__") end
    return P.str_object(obj)
  end)
  defaults.__eq__ = checked_method(2, function(obj, other)
    if P.compare("Is", obj, other) then return true end
    return P.notimpl
  end)
  function P.default_ne(obj, other)
    local method = P.special(obj, "__eq__")
    if method == nil then
      local cls = P.typeof(obj)
      if kind(cls) == "class" then method = P.primitive_method(cls, obj, "__eq__") end
    end
    if method ~= nil then
      local result = P.call(method, {other}, {})
      if result ~= P.notimpl then return not P.truth(result) end
    elseif P.compare("Is", obj, other) then
      return false
    end
    return P.notimpl
  end
  defaults.__ne__ = checked_method(2, P.default_ne)
  for _, name in ipairs({"__lt__", "__le__", "__gt__", "__ge__"}) do
    defaults[name] = checked_method(2, function() return P.notimpl end)
  end

  Object.namespace.__new__ = P.native(function(args, kw)
    local cls = args[1]
    if kind(cls) ~= "class" or cls.layout or (B.type and P.issubclass(cls, B.type)) then
      fail("TypeError", "unsafe object allocator for class layout")
    end
    if (#args > 1 or #kw ~= 0) and (lookup(cls, "__new__") ~= Object.namespace.__new__
      or lookup(cls, "__init__") == Object.namespace.__init__) then
      fail("TypeError", lookup(cls, "__new__") ~= Object.namespace.__new__
        and "object.__new__() takes exactly one argument (the type to instantiate)" or cls.name .. "() takes no arguments")
    end
    if cls.abstract_type then
      local methods = P.call(B.sorted, {cls.namespace.__abstractmethods__}, {})
      local names = {}
      for method in P.iter(methods) do names[#names+1] = P.repr(method) end
      local label = #names == 1 and "method " or "methods "
      fail("TypeError", "Can't instantiate abstract class " .. cls.name ..
        " without an implementation for abstract " .. label .. table.concat(names, ", "))
    end
    return instance(cls)
  end)
  default_new = Object.namespace.__new__
  Object.namespace.__init__ = P.native_method(function(args, kw)
    local obj = args[1]
    if #args == 0 then P.bad_call(args, nil, 1) end
    if kind(obj) ~= "instance" then
      local cls=P.typeof(obj)
      if kind(cls)=="class" and cls.layout and lookup(cls,"__init__")==Object.namespace.__init__
          and lookup(cls,"__new__")~=default_new then return N end
      if #args > 1 or #kw ~= 0 then fail("TypeError", "object.__init__() takes exactly one argument") end
      return N
    end
    if (#args > 1 or #kw ~= 0) and (lookup(obj.cls, "__init__") ~= Object.namespace.__init__
      or lookup(obj.cls, "__new__") == Object.namespace.__new__) then
      fail("TypeError", "object.__init__() takes exactly one argument")
    end
    return N
  end)
  Object.namespace.__init_subclass__ = P.native(function(args, kw)
    if #args ~= 0 or #kw ~= 0 then fail("TypeError", "__init_subclass__() takes no keyword arguments") end
    return N
  end)
  -- The slot-name cache belongs to the exact class. Preserve declaration
  -- order across the MRO, independently of the numeric storage layout.
  local function state_names(cls)
    local names = cls.namespace.__slotnames__
    if names == N then return end
    if names ~= nil then
      local raw = P.payload(names)
      if kind(raw) ~= "list" then
        fail("TypeError", cls.name .. ".__slotnames__ should be a list or None, not " .. P.typeof(names).name)
      end
      return raw
    end
    local fields = {}
    for _, base in ipairs(cls.mro) do
      local slots = base.namespace.__slots__
      if slots ~= nil then
        if type(P.payload(slots)) == "string" then slots = P.tuple({slots}) end
        for key in P.iter(slots) do
          local name = P.payload(key)
          if type(name) ~= "string" then
            fail("TypeError", "__slots__ items must be strings, not '" .. P.type_name(key) .. "'")
          end
          if name ~= "__weakref__" and name ~= "__dict__" then
            local owner = base.name:gsub("^_+", "")
            if owner ~= "" and name:sub(1,2) == "__" and name:sub(-2) ~= "__" then
              name = "_" .. owner .. name
            end
            fields[#fields+1] = name
          end
        end
      end
    end
    names = P.list(fields)
    if cls.order then P.class_write(cls, "__slotnames__", names) end
    return names
  end
  defaults.__getstate__ = checked_method(1, function(obj)
    if kind(obj) ~= "instance" then return N end
    local attrs = obj.attributes or N
    if attrs ~= N and P.payload(attrs).n == 0 then attrs = N end
    local names = state_names(obj.cls)
    if not names or names.n == 0 then return attrs end
    local slots, size = P.dict(), names.n
    for i=1,size do
      local key = names.data[i]
      if type(P.payload(key)) ~= "string" then
        fail("TypeError", P.bad_attribute_name(key))
      end
      local value = P.optional_attr(obj, key)
      if value ~= nil then P.set(slots, key, value) end
      if names.n ~= size then fail("RuntimeError", "__slotsname__ changed size during iteration") end
    end
    if slots.n == 0 then return attrs end
    return P.tuple({attrs, slots})
  end)
  -- Build the copyreg tuple exposed by object.__reduce__ and __reduce_ex__.
  -- pickle_write handles layout payloads, slots and __getnewargs_ex__ separately.
  local function default_reduce(obj, protocol)
    local reg = P.import_module("copyreg", 0)
    local cls = P.typeof(obj)
    local hook = P.call(B.getattr, {obj, "__getstate__", N}, {})
    if protocol < 2 and P.special_raw(obj, "__getstate__") == defaults.__getstate__
      and P.truth(P.optional_attr(cls, "__slots__") or N) then
      fail("TypeError", "a class that defines __slots__ without defining __getstate__ cannot be pickled")
    end
    local state = N
    if hook ~= N then state = P.call(hook, {}, {}) end
    if protocol < 2 then
      return P.tuple({P.attr(reg, "_reconstructor"), P.tuple({cls, Object, N}), state})
    end
    local args = {cls}
    hook = P.call(B.getattr, {obj, "__getnewargs__", N}, {})
    if hook ~= N then
      for v in P.iter(P.call(hook, {}, {})) do args[#args + 1] = v end
    end
    return P.tuple({P.attr(reg, "__newobj__"), P.tuple(args), state, N, N})
  end
  Object.namespace.__reduce__ = P.native_method(function(args, kw)
    if #args ~= 1 or #kw ~= 0 then fail("TypeError", "__reduce__() takes no arguments") end
    return default_reduce(args[1], 0)
  end)
  Object.namespace.__reduce_ex__ = P.native_method(function(args, kw)
    if #args ~= 2 or #kw ~= 0 then fail("TypeError", "__reduce_ex__() takes exactly one argument") end
    local plain = lookup(P.typeof(args[1]), "__reduce__")
    if plain ~= MISSING and plain ~= Object.namespace.__reduce__ then
      return P.call(P.attr(args[1], "__reduce__"), {}, {})
    end
    return default_reduce(args[1], P.index(args[2]))
  end)
  P.builtins.object = Object

  Super = P.class("super", {Object}, {
    __new__ = P.native(function(args, kw)
      local cls = args[1]
      if kind(cls) ~= "class" or not P.issubclass(cls, Super) then
        fail("TypeError", P.bad_allocation("super", cls))
      end
      local s = instance(cls)
      s.anchor, s.obj, s.owner, s.class_bound = N, N, N, false
      return s
    end),
    __init__ = P.native_method(function(args, kw)
      if #kw ~= 0 or #args < 1 or #args > 3 or not P.isinstance(args[1], Super) then
        fail("TypeError", "super() expected at most 2 arguments, got " .. #args - 1)
      end
      init_super(args[1], args[2], args[3])
      return N
    end),
    __get__ = P.native_method(function(args, kw)
      if #kw ~= 0 or #args < 2 or #args > 3 or not P.isinstance(args[1], Super) then
        fail("TypeError", P.wrong_receiver("__get__", "super", args[1]))
      end
      local s, obj = args[1], args[2]
      if obj == N or s.obj ~= N then return s end
      if s.cls == Super then return P.super(s.anchor, obj) end
      return P.call(s.cls, {s.anchor, obj}, {})
    end),
    __getattribute__ = checked_method(2, function(s, name)
      if not P.isinstance(s, Super) then
        fail("TypeError", P.wrong_receiver("__getattribute__", "super", s))
      end
      name = P.payload(name)
      if type(name) ~= "string" then fail("TypeError", P.bad_attribute_name(name)) end
      if name == "__thisclass__" then return s.anchor end
      if name == "__self__" then return s.obj end
      if name == "__self_class__" then return s.owner end
      if name == "__class__" then return s.cls end
      if s.owner ~= N then
        for i, candidate in ipairs(s.owner.mro) do
          if candidate == s.anchor then
            local value = class_search(s.owner, name, i + 1)
            if value ~= MISSING then
              local receiver = s.class_bound and N or s.obj
              return bind(P.named_descriptor(value, name), receiver, s.owner)
            end
            break
          end
        end
      end
      return instance_attr(s, name)
    end),
    __repr__ = checked_method(1, function(s)
      if not P.isinstance(s, Super) then fail("TypeError", P.wrong_receiver("__repr__", "super", s)) end
      local anchor = s.anchor ~= N and ("<class '" .. s.anchor.name .. "'>") or "None"
      if s.owner ~= N then
        return "<super: " .. anchor .. ", <" .. s.owner.name .. " object>>"
      end
      return "<super: " .. anchor .. ", NULL>"
    end),
  })
  P.builtins.super = Super

  local function backing(obj)
    local data = P.mapping_data(obj)
    if not data then fail("TypeError", "expected mappingproxy") end
    return data
  end

  local function read_only(name)
    fail("AttributeError", "'mappingproxy' object has no attribute " .. P.repr(name)
      .. " and no __dict__ for setting new attributes")
  end

  local proxy_methods = {
    __repr__ = checked_method(1, function(obj) return "mappingproxy("..P.repr(obj.original or backing(obj))..")" end),
    __str__ = checked_method(1, function(obj) return P.show(obj.original or backing(obj)) end),
    __new__ = checked_method(2, function(cls, mapping)
      local raw = P.payload(mapping)
      if cls ~= MappingProxy or kind(raw) ~= "dict" then
        fail("TypeError", "mappingproxy() argument must be a mapping, not " .. P.type_name(mapping))
      end
      return P.mapping_proxy(mapping)
    end),
    __len__ = checked_method(1, function(obj) return backing(obj).n end),
    __iter__ = checked_method(1, function(obj) return P.iter_object(backing(obj)) end),
    __reversed__ = checked_method(1, function(obj) return P.call(B.reversed, {backing(obj)}, {}) end),
    __getitem__ = checked_method(2, function(obj, key) return P.get(backing(obj), key) end),
    __contains__ = checked_method(2, function(obj, key) return P.has(backing(obj), key) end),
    __eq__ = checked_method(2, function(obj, other)
      local rhs = P.mapping_data(other) and other.original or other
      return P.eq(obj.original or backing(obj), rhs)
    end),
    __or__ = checked_method(2, function(obj, other)
      local rhs = P.mapping_data(other) or P.payload(other)
      if kind(rhs) ~= "dict" then return P.notimpl end
      return P.dict_union(backing(obj), rhs)
    end),
    __ror__ = checked_method(2, function(obj, other)
      local lhs = P.mapping_data(other) or P.payload(other)
      if kind(lhs) ~= "dict" then return P.notimpl end
      return P.dict_union(lhs, backing(obj))
    end),
    __setattr__ = checked_method(3, function(_, name) read_only(name) end),
    __delattr__ = checked_method(2, function(_, name) read_only(name) end),
  }
  for _, name in ipairs({"get", "keys", "items", "values", "copy"}) do
    proxy_methods[name] = P.native_method(function(args, kw)
      local obj = table.remove(args, 1)
      return P.call(P.attr(obj.original or backing(obj), name), args, kw)
    end)
  end
  MappingProxy = P.class("mappingproxy", {Object}, proxy_methods)
  function P.mapping_data(obj)
    if kind(obj) == "instance" and obj.cls == MappingProxy then return obj.mapping end
  end

  local function descriptor_constructors(class)
    local new = P.native(function(args, kw)
      local cls = args[1]
      if kind(cls) ~= "class" or not P.issubclass(cls, class()) then
        fail("TypeError", P.bad_allocation(class().name, cls))
      end
      local obj = instance(cls)
      obj.callable = N
      return obj
    end)
    local init = checked_method(2, function(obj, callable)
      if not P.isinstance(obj, class()) then
        fail("TypeError", P.wrong_receiver("__init__", class().name, obj))
      end
      obj.callable = callable
      if not P.attr then return N end
      for _, key in ipairs({"__module__", "__name__", "__qualname__", "__doc__", "__annotations__", "__type_params__"}) do
        local value = P.optional_attr(callable, key)
        if value ~= nil then P.setattr(obj, key, value) end
      end
      return N
    end)
    return new, init
  end

  local StaticMethod, ClassMethod
  local new_static, init_static = descriptor_constructors(function() return StaticMethod end)
  StaticMethod = P.class("staticmethod", {Object}, {
    __new__ = new_static,
    __init__ = init_static,
    __repr__ = checked_method(1, function(obj) return "<staticmethod("..P.repr(obj.callable)..")>" end),
    __get__ = P.native_method(function(args, kw)
      if #kw ~= 0 or #args < 2 or #args > 3 or not P.isinstance(args[1], StaticMethod) then
        fail("TypeError", P.wrong_receiver("__get__", "staticmethod", args[1]))
      end
      return args[1].callable
    end),
    __call__ = P.native_method(function(args, kw)
      local obj = args[1]
      if not P.isinstance(obj, StaticMethod) then
        fail("TypeError", P.wrong_receiver("__call__", "staticmethod", obj))
      end
      return P.call(obj.callable, table.move(args, 2, #args, 1, {}), kw)
    end),
  })
  local new_classmethod, init_classmethod = descriptor_constructors(function() return ClassMethod end)
  ClassMethod = P.class("classmethod", {Object}, {
    __new__ = new_classmethod,
    __init__ = init_classmethod,
    __repr__ = checked_method(1, function(obj) return "<classmethod("..P.repr(obj.callable)..")>" end),
    __get__ = P.native_method(function(args, kw)
      if #kw ~= 0 or #args < 2 or #args > 3 or not P.isinstance(args[1], ClassMethod) then
        fail("TypeError", P.wrong_receiver("__get__", "classmethod", args[1]))
      end
      local obj, inst, owner = args[1], args[2], args[3]
      if owner == nil or owner == N then
        if inst == N then fail("TypeError", "__get__(None, None) is invalid") end
        owner = P.typeof(inst)
      end
      return bound(obj.callable, owner)
    end),
  })
  StaticMethod.has_dict, ClassMethod.has_dict = true, true
  P.builtins.staticmethod = StaticMethod
  P.builtins.classmethod = ClassMethod

  R.need("python/properties").install(P, checked_method, Object, StaticMethod, ClassMethod)
end

return M
