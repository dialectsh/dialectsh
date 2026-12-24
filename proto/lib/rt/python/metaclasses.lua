-- SPDX-License-Identifier: MIT
-- Class statements first choose a metaclass and execute a body in a prepared
-- mapping. type.__new__ consumes that mapping only after the body succeeds.
local M = {}

function M.install(P)
  local kind, B, N, fail = P.kind, P.builtins, P.none, P.fail
  local Type = P.class("type", {B.object}, {})
  Type.solid = Type
  B.type = Type
  local ns = Type.namespace
  -- type.__or__ and type.__ror__ build int | str; an operand that is not a type gives NotImplemented.
  for _, name in ipairs({"__or__", "__ror__"}) do
    ns[name] = P.native_method(function(args, kw)
      if #args ~= 2 or #kw ~= 0 then P.bad_call(args, kw, 2, 2) end
      local left, right = args[1], args[2]
      if name == "__ror__" then left, right = right, left end
      -- Generic aliases and typing forms answer through their own __or__/__ror__.
      for _, v in ipairs({left, right}) do
        if not (v == N or P.is_type(v) or kind(v) == "union" and not v.typing) then return P.notimpl end
      end
      local ok, union = pcall(P.make_union, left, right)
      if ok then return union end
      if P.is_exception(union) and P.matches(union, B.TypeError) then return P.notimpl end
      error(union, 0)
    end)
  end

  local function select_meta(meta, bases)
    if meta ~= nil and kind(meta) ~= "class" then return meta end
    local winner = meta or Type
    for _, base in ipairs(bases) do
      if kind(base) ~= "class" then fail("TypeError", "bases must be types") end
      local candidate = base.meta or Type
      if P.issubclass(candidate, winner) then
        winner = candidate
      elseif not P.issubclass(winner, candidate) then
        fail("TypeError", "metaclass conflict")
      end
    end
    return winner
  end

  local function read(mapping, name)
    if kind(mapping) == "dict" then return P.lookup(mapping, name) end
    local ok, value = pcall(P.get, mapping, name)
    if ok then return value end
    if type(value) == "table" and value.python and P.matches(value, B.KeyError) then return nil end
    error(value, 0)
  end

  function P.prepare_class(name, bases, keywords)
    local args, meta = {}
    for _, pair in ipairs(keywords) do
      if pair[1] == "metaclass" then meta = pair[2]
      else args[#args + 1] = pair end
    end
    local resolved, original = P.resolve_bases(bases)
    meta = select_meta(meta, resolved)
    local tuple = P.tuple(resolved)
    local prep = P.optional_attr(meta, "__prepare__")
    local mapping = P.dict()
    if prep then mapping = P.call(prep, {name, tuple}, args) end
    if kind(mapping) ~= "dict" and not P.special_raw(mapping, "__getitem__") then
      fail("TypeError", "__prepare__() must return a mapping")
    end
    local plan = {name=name, bases=tuple, original=original, kw=args, meta=meta, mapping=mapping}
    -- Empty proxy so even repeated writes are seen by a custom mapping.
    return plan, setmetatable({}, {
      __index = function(_, key) return read(mapping, key) end,
      __newindex = function(_, key, value)
        if value == nil then P.delete(mapping, key) else P.set(mapping, key, value) end
      end,
    })
  end

  local function build(body,name,bases,kw)
    local plan, env = P.prepare_class(name,bases,kw)
    body(plan,env)
    return P.finish_class(plan)
  end

  local default_builder = P.native(function(a,k)
    if kind(a[1]) ~= "native" or not a[1].class_body or type(a[2]) ~= "string" then
      fail("TypeError",
        #a < 2 and "__build_class__: not enough arguments" or type(a[2]) ~= "string" and "__build_class__: name is not a string" or "__build_class__: func must be a function")
    end
    return build(a[1].class_body,a[2],table.move(a,3,#a,1,{}),k)
  end)
  B.__build_class__ = default_builder

  function P.class_builder(env)
    local builder = P.load_builtin(env,"__build_class__")
    if builder == nil then fail("NameError","__build_class__ not found") end
    return builder
  end

  function P.run_class(builder,name,bases,kw,body)
    if builder == default_builder then return build(body,name,bases,kw) end
    local fn = P.native(function() fail("TypeError","class body requires a prepared namespace") end)
    fn.class_body,fn.name = body,name
    return P.call(builder,table.move(bases,1,#bases,3,{fn,name}),kw)
  end

  function P.class_dict_cell(plan, cells)
    P.set(plan.mapping, "__classdictcell__", P.cell(cells, "__classdict__"))
  end

  function P.class_cell(plan, cells)
    plan.cell = P.cell(cells, "__class__")
    P.set(plan.mapping, "__classcell__", plan.cell)
  end

  local function namespace(mapping)
    local storage = P.payload(mapping)
    if kind(storage) ~= "dict" then fail("TypeError", "type.__new__() argument 3 must be dict") end
    local values, order = {}, {}
    for _, key in ipairs(storage.keys) do
      local raw_key = P.payload(key)
      if type(raw_key) ~= "string" then fail("TypeError", P.bad_attribute_name(raw_key)) end
      order[#order + 1] = raw_key
      values[raw_key] = P.stored(storage, key)
    end
    return values, order
  end

  function P.finish_class(plan)
    if plan.original then P.set(plan.mapping, "__orig_bases__", plan.original) end
    local result = P.call(plan.meta, {plan.name, plan.bases, plan.mapping}, plan.kw)
    if plan.cell and kind(result) == "class" and P.cell_value(plan.cell) ~= result then
      if P.cell_value(plan.cell) == nil then fail("RuntimeError", "__class__ not set defining '" .. plan.name .. "'") end
      fail("TypeError", "__class__ set to a different class")
    end
    return result
  end

  local function new_class(meta, name, bases, mapping, kw)
    if kind(meta) ~= "class" or not P.issubclass(meta, Type) then fail("TypeError", "expected metaclass") end
    local raw_name, raw_bases = P.payload(name), P.payload(bases)
    if type(raw_name) ~= "string" then fail("TypeError", P.must_be("type.__new__() argument 1", "str", name)) end
    if kind(raw_bases) ~= "tuple" then fail("TypeError", P.must_be("type.__new__() argument 2", "tuple", bases)) end
    local winner = select_meta(meta, raw_bases.data)
    if winner ~= meta then
      local make = P.attr(winner, "__new__")
      if make ~= ns.__new__ then return P.call(make, {winner, name, bases, mapping}, kw) end
    end
    local values, order = namespace(mapping)
    if values.__module__ == nil then
      local frame = P.current_frame()
      local mod = frame and P.lookup(P.payload(frame.context.globals), "__name__")
      values.__module__ = mod or "__main__"
    end
    if kind(values.__init_subclass__) == "function" then
      values.__init_subclass__ = P.call(B.classmethod, {values.__init_subclass__}, {})
    end
    local cls = P.buildclass(raw_name, raw_bases.data, values, order, winner)
    local init = P.optional_attr(P.super(cls, cls), "__init_subclass__")
    if init then P.call(init, {}, kw)
    elseif #kw ~= 0 then fail("TypeError", "__init_subclass__() takes no keyword arguments") end
    return cls
  end

  Type.constructor = P.native(function(args, kw)
    if #args == 1 and #kw == 0 then return P.typeof(args[1]) end
    if #args == 3 then
      local cls = new_class(Type, args[1], args[2], args[3], kw)
      if kind(cls) == "class" and cls.meta and cls.meta ~= Type then
        local init = P.special(cls, "__init__")
        if init ~= nil then
          P.check_init(P.call(init, {args[1], args[2], args[3]}, kw))
        end
      end
      return cls
    end
    fail("TypeError", "type() takes 1 or 3 arguments")
  end)
  ns.__prepare__ = P.native(function() return P.dict() end)
  ns.__new__ = P.native(function(args, kw)
    if #args ~= 4 then P.bad_call(args, nil, 4, 4) end
    return new_class(args[1], args[2], args[3], args[4], kw)
  end)
  ns.__init__ = P.native_method(function(args)
    if #args ~= 4 and #args ~= 2 then fail("TypeError", "type.__init__() takes 1 or 3 arguments") end
    return N
  end)
  ns.__call__ = P.native_method(function(args, kw)
    if kind(args[1]) ~= "class" then fail("TypeError", P.wrong_receiver("__call__", "type", args[1])) end
    return P.instantiate(args[1], table.move(args, 2, #args, 1, {}), kw)
  end)

  local function descriptor(arity, fn)
    return P.native_method(function(args, kw)
      if #args ~= arity or #kw ~= 0 or kind(args[1]) ~= "class" then
        if #args ~= arity or #kw ~= 0 then P.bad_call(args, kw, arity, arity) end
        fail("TypeError", "descriptor for 'type' objects doesn't apply to a '" .. P.type_name(args[1]) .. "' object")
      end
      return fn(table.unpack(args))
    end)
  end
  ns.__getattribute__ = descriptor(2, P.class_attr)
  ns.__setattr__ = descriptor(3, P.class_write)
  ns.__delattr__ = descriptor(2, P.class_write)
  ns.__instancecheck__ = descriptor(2, function(cls, obj)
    local actual = P.typeof(obj)
    return kind(actual) == "class" and P.issubclass(actual, cls)
  end)
  ns.__subclasscheck__ = descriptor(2, function(cls, sub) return P.issubclass(sub, cls) end)
  ns.mro = descriptor(1, function(cls)
    return P.list(table.move(cls.mro, 1, #cls.mro, 1, {}))
  end)
end

return M
