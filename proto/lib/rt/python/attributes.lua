-- SPDX-License-Identifier: MIT
-- User instance storage. Slot descriptors carry the declaring class and own
-- a distinct key, even when a derived class reuses the same attribute name.
local unicode = R.need("python/unicode")
local M = {}

function M.install(P)
  local B, kind, fail, N = P.builtins, P.kind, P.fail, P.none

  function P.missing_field(obj, name)
    local label = kind(obj) == "class" and "type object '" .. obj.name .. "'"
      or "'" .. P.type_name(obj) .. "' object"
    local msg = label .. " has no attribute '" .. name .. "'"
    local err = P.make_exception(B.AttributeError, {msg})
    err.missing, err.receiver = name, obj
    P.raise(err)
  end

  -- an attribute that its object's type lets nobody set or delete
  local MEMBERS = {range = true, slice = true, code = true, ["function"] = true}
  function P.refuse_write(obj, name)
    local owner = "'" .. P.type_name(obj) .. "' object"
    local ok, value = pcall(P.attr, obj, name)
    if not ok then
      fail("AttributeError", owner .. " has no attribute '" .. name .. "' and no __dict__ for setting new attributes")
    end
    if MEMBERS[kind(obj)] then fail("AttributeError", "readonly attribute") end
    if kind(value) == "bound" or type(value) == "function" or P.typeof(value).name == "builtin_function_or_method" then
      fail("AttributeError", owner .. " attribute '" .. name .. "' is read-only")
    end
    fail("AttributeError", "attribute '" .. name .. "' of '" .. P.type_name(obj) .. "' objects is not writable")
  end

  local nil_marker = {}
  local function dictionary(obj)
    if not obj.attributes then obj.attributes = P.dict() end
    return obj.attributes
  end
  P.attribute_dict = dictionary

  function P.replace_attributes(obj, value)
    if value ~= nil and kind(P.payload(value)) ~= "dict" then
      fail("TypeError", "__dict__ must be set to a dictionary, not a '" .. P.type_name(value) .. "'")
    end
    obj.attributes = value
    return N
  end

  -- A dict subclass supplied by the user keeps its identity. Python's
  -- attribute machinery operates on that dict without calling its overrides.
  function P.read_attribute(obj, name)
    if obj.attributes then return P.lookup(P.payload(obj.attributes), name) end
  end
  function P.write_attribute(obj, name, value)
    local attrs = P.payload(dictionary(obj))
    if value == nil then
      if P.pop(attrs, name, nil_marker) == nil_marker then P.missing_field(obj, name) end
    else
      P.set(attrs, name, value)
    end
    return N
  end

  local Member, GetSet
  local function receiver(desc, obj)
    if kind(desc) ~= "instance" or (desc.cls ~= Member and desc.cls ~= GetSet) then
      fail("TypeError", P.wrong_receiver("__get__", "member_descriptor", desc))
    end
    if desc.compact and P.typeof(obj)==desc.owner then return end
    if not P.isinstance(obj, desc.owner) then fail("TypeError", P.wrong_receiver(desc.field, desc.owner.name, obj)) end
  end
  local function get(args, kw)
    if #kw ~= 0 or #args < 2 or #args > 3 then P.bad_call(args, kw, 2, 3) end
    local desc, obj = args[1], args[2]
    if obj == N then
      if not args[3] or args[3] == N then fail("TypeError", "__get__(None, None) is invalid") end
      return desc
    end
    receiver(desc, obj)
    if desc.compact then
      if kind(desc.owner)=="class" then return obj[desc.field] end
      return P.attr(obj,desc.field)
    end
    if desc.cls == GetSet then
      if desc.field == "__dict__" then return dictionary(obj) end
      if desc.field == "__weakref__" and P.weak_refs then return P.weak_refs[obj] or N end
      return N
    end
    if not obj.slots or obj.slots[desc.index] == nil then P.missing_field(obj, desc.field) end
    return obj.slots[desc.index]
  end
  local function write(n)
    return function(args, kw)
      if #kw ~= 0 or #args ~= n then P.bad_call(args, kw, n, n) end
      local desc, obj, value = args[1], args[2], args[3]
      receiver(desc, obj)
      if desc.compact then fail("AttributeError",desc.field) end
      if desc.cls == GetSet then
        if desc.field == "__dict__" then return P.replace_attributes(obj, value) end
        fail("AttributeError", desc.field)
      end
      obj.slots = obj.slots or {}
      if value == nil and obj.slots[desc.index] == nil then fail("AttributeError", desc.field) end
      obj.slots[desc.index] = value
      return N
    end
  end

  local function descriptor_type(name, label)
    local cls = P.class(name, {B.object}, {
      __get__=P.native_method(get),
      __reduce__=P.native_method(function(a,k)
        if #k~=0 or #a~=1 or kind(a[1])~="instance" or not a[1].owner then
          fail("TypeError", P.wrong_receiver("__reduce__", name, a[1]))
        end
        return P.reduce_method(a[1].owner,a[1].field)
      end),
      __set__=P.native_method(write(3)),
      __delete__=P.native_method(write(2)),
      __repr__=P.native_method(function(args)
        local d = args[1]
        if kind(d) ~= "instance" or not d.owner then
          fail("TypeError", P.wrong_receiver("__repr__", name, d))
        end
        return "<" .. label .. " '" .. d.field .. "' of '" .. d.owner.name .. "' objects>"
      end),
    })
    cls.constructor = P.native(function() fail("TypeError", "cannot create '" .. name .. "' instances") end)
    return cls
  end
  Member = descriptor_type("member_descriptor", "member")
  GetSet = descriptor_type("getset_descriptor", "attribute")
  P.member_type,P.getset_type=Member,GetSet

  local function descriptor(cls, name, typ, index)
    local d = P.instance(typ)
    d.field, d.owner, d.index = name, cls, index
    d.attrs.__name__, d.attrs.__objclass__ = name, cls
    d.attrs.__doc__ = N
    d.attrs.__qualname__ = P.payload(cls.qualname or cls.name) .. "." .. name
    return d
  end
  function P.compact_descriptor(cls,name,member)
    local d=descriptor(cls,name,member and Member or GetSet)
    d.compact=true
    return d
  end
  local function install(cls,name,typ,index)
    local d=descriptor(cls,name,typ,index)
    if cls.namespace[name] == nil then
      cls.namespace[name] = d
      cls.order[#cls.order+1] = name
    end
  end

  local function mangle(cls, name)
    if name:sub(1,2) == "__" and name:sub(-2) ~= "__" then
      local owner = cls.name:gsub("^_+", "")
      if owner ~= "" then return "_" .. owner .. name end
    end
    return name
  end

  local function solid_base(cls)
    local root
    for _, base in ipairs(cls.bases) do
      if base.has_dict then cls.has_dict = true end
      if base.weakref then cls.weakref = true end
      local solid = base.solid or base.layout
      if solid then
        if not root or P.issubclass(solid, root) then root = solid
        elseif not P.issubclass(root, solid) then fail("TypeError", "multiple bases have instance lay-out conflict") end
      end
    end
    return root
  end

  -- Preserve the complete slot sequence, including shadowed slots. Changing
  -- a heap type must never expose an old value under an unrelated name.
  function P.change_class(obj, cls)
    local old = obj.cls
    if kind(cls) ~= "class" or not old.order or not cls.order or cls.layout ~= old.layout
      or cls.has_dict ~= old.has_dict or cls.weakref ~= old.weakref or cls.shape ~= old.shape
      or P.issubclass(cls, B.type) then
      fail("TypeError", kind(cls) == "class" and "incompatible __class__ assignment"
        or "__class__ must be set to a class, not '" .. P.type_name(cls) .. "' object")
    end
    obj.cls, obj.class = cls, cls
    return N
  end

  function P.define_attributes(cls)
    local ns, layout = cls.namespace, cls.layout
    local variable = layout == B.int or layout == B.tuple or (B.bytes and layout == B.bytes)
    local meta = P.issubclass(cls, B.type)
    cls.solid = solid_base(cls)
    local dict, weak
    local fields = {}
    if ns.__slots__ == nil then
      dict = not cls.has_dict and not meta
      weak = not cls.weakref and not variable and not meta
    else
      local names = ns.__slots__
      if type(P.payload(names)) == "string" then names = P.tuple({names}) end
      for key in P.iter(names) do
        if variable or meta then fail("TypeError", "nonempty __slots__ not supported") end
        local name = P.payload(key)
        if type(name) ~= "string" then
          fail("TypeError", "__slots__ items must be strings, not '" .. P.type_name(key) .. "'")
        end
        if not unicode.methods.isidentifier(name) then
          fail("TypeError", "__slots__ must be identifiers")
        end
        if name == "__dict__" then
          if cls.has_dict or dict then fail("TypeError", "__dict__ slot disallowed") end
          dict = true
        elseif name == "__weakref__" then
          if cls.weakref or weak then fail("TypeError", "__weakref__ slot disallowed") end
          weak = true
        else
          name = mangle(cls, name)
          if ns[name] ~= nil and name ~= "__classcell__" and name ~= "__qualname__" then
            fail("ValueError", "'" .. name .. "' in __slots__ conflicts with class variable")
          end
          fields[#fields+1] = name
        end
      end
    end
    cls.shape = cls.solid and cls.solid.shape or ""
    cls.slot_count = cls.solid and cls.solid.slot_count or 0
    if #fields > 0 then
      cls.solid = cls
      table.sort(fields)
      cls.shape = cls.shape .. "/" .. table.concat(fields, ",")
      for _, name in ipairs(fields) do
        cls.slot_count = cls.slot_count + 1
        install(cls, name, Member, cls.slot_count)
      end
    end
    if dict then
      cls.has_dict = true
      install(cls, "__dict__", GetSet)
    end
    if weak then
      cls.weakref = true
      install(cls, "__weakref__", GetSet)
    end
    if ns.__doc__ == nil then
      ns.__doc__ = N
      cls.order[#cls.order+1] = "__doc__"
    end
  end
end

return M
