-- SPDX-License-Identifier: MIT
-- Manage defaults, code flags and writable attributes for runtime functions.
-- Lexical loads and stores remain Lua table accesses. When Python asks for a
-- closure, all functions capturing the same slot must share its cell object.
local F = R.need("python/codeflags")
local M = {}

function M.install(P)
  local B, kind, fail, N = P.builtins, P.kind, P.fail, P.none
  local Cell = P.class("cell", {B.object}, {__hash__=N})
  Cell.final = true
  local cells = setmetatable({}, {__mode="k"})

  function P.wrap_native(wrapper, fn, attrs)
    attrs = attrs or {}
    attrs.__wrapped__ = fn
    for _, key in ipairs({"__module__", "__name__", "__qualname__", "__doc__", "__annotations__", "__type_params__"}) do
      attrs[key] = P.optional_attr(fn, key)
    end
    wrapper.metadata = attrs
    return wrapper
  end

  function P.share_cells(env, aliases) cells[env] = aliases end

  function P.cell(env, name)
    local shared = cells[env]
    if not shared then
      shared = {}
      cells[env] = shared
    end
    if not shared[name] then
      local cell = P.instance(Cell)
      cell.env, cell.name = env, name
      shared[name] = cell
    end
    return shared[name]
  end
  function P.cell_value(cell)
    if kind(cell) ~= "instance" or cell.cls ~= Cell then fail("TypeError", "expected a cell") end
    return cell.env[cell.name]
  end
  function P.cell_write(cell, value)
    if kind(cell) ~= "instance" or cell.cls ~= Cell then fail("TypeError", "expected a cell") end
    cell.env[cell.name] = value
    return N
  end
  Cell.constructor = P.native(function(args, kw)
    if #kw ~= 0 or #args > 1 then P.bad_call(args, kw, 0, 1) end
    return P.cell({args[1]}, 1)
  end)
  Cell.namespace.cell_contents = P.call(B.property, {
    P.native(function(args)
      local value = P.cell_value(args[1])
      if value == nil then fail("ValueError", "Cell is empty") end
      return value
    end),
    P.native(function(args) return P.cell_write(args[1], args[2]) end),
    P.native(function(args) return P.cell_write(args[1], nil) end),
  }, {})
  for op, name in pairs({Eq="__eq__", Lt="__lt__", LtE="__le__", Gt="__gt__", GtE="__ge__"}) do
    Cell.namespace[name] = P.native_method(function(args, kw)
      if #kw ~= 0 or #args ~= 2 then P.bad_call(args, kw, 2, 2) end
      if kind(args[2]) ~= "instance" or args[2].cls ~= Cell then return P.notimpl end
      local x, y = P.cell_value(args[1]), P.cell_value(args[2])
      if x == nil or y == nil then
        local lx, ly = x == nil and 0 or 1, y == nil and 0 or 1
        if op == "Eq" then return lx == ly end
        if op == "Lt" then return lx < ly end
        if op == "LtE" then return lx <= ly end
        if op == "Gt" then return lx > ly end
        return lx >= ly
      end
      if op == "Eq" then return P.eq(x, y) end
      return P.compare(op, x, y)
    end)
  end

  function P.function_defaults(fn, values)
    local pos, kw = {}, nil
    for i, key in ipairs(fn.names) do
      local value = values[key]
      if value ~= nil then
        if i <= fn.positional_count then pos[#pos+1] = value
        else
          kw = kw or P.dict()
          P.set(kw, key, value)
        end
      end
    end
    if #pos > 0 then fn.defaults = P.tuple(pos) end
    fn.kwdefaults = kw
    local code = fn.code
    code.argcount, code.posonly, code.kwonly = fn.positional_count, fn.posonly_count, #fn.names - fn.positional_count
    code.flags = F.base(code.nested)
      | (fn.vararg and F.CO_VARARGS or 0)
      | (fn.kwarg and F.CO_VARKEYWORDS or 0)
      | (fn.generator and F.CO_GENERATOR or 0)
  end

  function P.default(fn, index, name)
    if index <= fn.positional_count then
      if fn.defaults then
        local defaults = P.payload(fn.defaults)
        return defaults.data[index - fn.positional_count + defaults.n]
      end
    elseif fn.kwdefaults then
      return P.lookup(P.payload(fn.kwdefaults), name)
    end
  end

  local writable = {
    __defaults__="defaults", __kwdefaults__="kwdefaults", __annotations__="annotations",
    __name__="name", __qualname__="qualname", __doc__="doc", __module__="module", __type_params__="type_params",
  }
  local function value_or_none(v)
    if v ~= nil then return v end
    return N
  end
  function P.function_attr(fn, name)
    if name == "__globals__" then return fn.context.globals end
    if name == "__builtins__" then return fn.context.builtins end
    if name == "__code__" then return fn.code end
    if name == "__closure__" then return fn.closure or N end
    if name == "__dict__" then return P.attribute_dict(fn) end
    if name == "__annotations__" and not fn.annotations then fn.annotations = P.dict() end
    if name == "__type_params__" and not fn.type_params then fn.type_params = P.tuple({}) end
    if name == "__get__" then
      return P.native(function(args, kw)
        if #kw > 0 or #args == 0 or #args > 2 then P.bad_call(args, kw, 1, 2) end
        if args[1] == N then
          if args[2] == nil or args[2] == N then fail("TypeError", "__get__(None, None) is invalid") end
          return fn
        end
        return {tag="bound", fn=fn, receiver=args[1]}
      end)
    end
    if writable[name] then return value_or_none(fn[writable[name]]) end
    return P.read_attribute(fn, name)
  end
  function P.function_write(fn, name, value)
    if name == "__dict__" then
      if value == nil then fail("TypeError", "cannot delete __dict__") end
      return P.replace_attributes(fn, value)
    end
    if name == "__code__" then return P.replace_code(fn, value) end
    if name == "__globals__" or name == "__class__"
      or name == "__closure__" or name == "__builtins__" then fail("AttributeError", "readonly attribute") end
    if not writable[name] then return P.write_attribute(fn, name, value) end
    if name == "__name__" or name == "__qualname__" then
      if type(P.payload(value)) ~= "string" then
        fail("TypeError", name .. " must be set to a string object")
      end
    elseif name == "__type_params__" then
      if kind(P.payload(value)) ~= "tuple" then
        fail("TypeError", "__type_params__ must be set to a tuple")
      end
    elseif name ~= "__doc__" and name ~= "__module__" then
      local required = name == "__defaults__" and "tuple" or "dict"
      if value == N then value = nil end
      if value ~= nil and kind(P.payload(value)) ~= required then fail("TypeError", name) end
    end
    fn[writable[name]] = value
    return N
  end
end

return M
