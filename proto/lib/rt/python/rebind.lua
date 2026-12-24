-- SPDX-License-Identifier: MIT
-- Support FunctionType and __code__ replacement for the function installer.
-- Functions own globals, defaults and closure cells. Code owns the body and layout.
local M = {}

function M.install(P)
  local kind, fail, N = P.kind, P.fail, P.none
  local layout = {"names", "positional_count", "posonly_count", "body", "vararg", "kwarg", "generator", "byname", "is_async", "arity"}

  function P.record_body(fn, env, context, owners)
    fn.global_env, fn.context, fn.owners = env, context, owners
    -- Exact positional calls depend only on the code layout, never on defaults.
    if not fn.generator and not fn.is_async and not fn.vararg and not fn.kwarg and #fn.names == fn.positional_count then
      fn.arity = fn.positional_count
    end
    if fn.code.template then return end
    local template = {doc=fn.doc}
    for _, key in ipairs(layout) do template[key] = fn[key] end
    fn.code.template = template
  end

  -- Normal functions use direct lexical tables. Only explicit code rebinding
  -- needs indirection from the new co_freevars names to the old cells.
  local function redirect(code, closure)
    local aliases = {}
    local env = setmetatable({}, {
      __index = function(_, key)
        local cell = aliases[key]
        if cell then return P.cell_value(cell) end
      end,
      __newindex = function(_, key, value) P.cell_write(aliases[key], value) end,
    })
    local owners = {}
    for i, key in ipairs(code.free.data) do
      local cell = closure.data[i]
      P.cell_value(cell)
      aliases[key] = cell
      owners[i] = env
    end
    P.share_cells(env, aliases)
    return owners
  end

  function P.replace_code(fn, code)
    if kind(code) ~= "code" or not code.template then fail("TypeError", "expected function code") end
    local closure = fn.closure and P.payload(fn.closure)
    if code.free.n ~= (closure and closure.n or 0) then fail("ValueError", "incompatible free variable count") end
    local owners
    if code.free.n > 0 then owners = redirect(code, closure) end
    for _, key in ipairs(layout) do fn[key] = code.template[key] end
    fn.owners, fn.code = owners, code
    local old = fn.context
    fn.context = {globals=old.globals, builtins=old.builtins, filename=code.filename, future_flags=code.future_flags}
    return N
  end

  local function make(code, globals, name, defaults, closure, kwdefaults, builtins)
    local function invalid(argument, expected, actual)
      local got = actual == N and "None" or P.typeof(actual).name
      fail("TypeError", "function() argument '" .. argument .. "' must be " .. expected .. ", not " .. got)
    end
    if code == nil or globals == nil then
      fail("TypeError",
        "function() missing required argument '" .. (code == nil and "code' (pos 1)" or "globals' (pos 2)"))
    end
    if kind(code) ~= "code" then invalid("code", "code", code) end
    if kind(P.payload(globals)) ~= "dict" then invalid("globals", "dict", globals) end
    if not code.template then fail("TypeError", "expected function code") end
    if name == N or name == nil then name = code.name end
    if type(P.payload(name)) ~= "string" then fail("TypeError", "arg 3 (name) must be None or string") end
    if defaults == N then defaults = nil end
    if kwdefaults == N then kwdefaults = nil end
    if closure == N then closure = nil end
    if defaults ~= nil and kind(P.payload(defaults)) ~= "tuple" then
      fail("TypeError", "arg 4 (defaults) must be None or tuple")
    end
    if kwdefaults ~= nil and kind(P.payload(kwdefaults)) ~= "dict" then
      fail("TypeError", "arg 6 (kwdefaults) must be None or dict")
    end
    if closure ~= nil and kind(P.payload(closure)) ~= "tuple" then
      fail("TypeError", "arg 5 (closure) must be None or tuple")
    end
    if closure == nil and code.free.n > 0 then fail("TypeError", "closure required") end
    local module = P.lookup(P.payload(globals), "__name__")
    if module == nil then module = N end
    local env, context = P.function_context(globals, builtins)
    local fn = {tag="function", name=name, qualname=code.qualname, doc=code.template.doc, module=module,
      global_env=env, context=context, defaults=defaults, kwdefaults=kwdefaults, closure=closure}
    P.replace_code(fn, code)
    return fn
  end

  local fill_keywords = P.fill_keywords
  local slots = {code=1, globals=2, name=3, argdefs=4, closure=5, kwdefaults=6}
  P.function_type = P.native(function(args, kw)
    if #args > 5 then P.bad_call(args, nil, 0, 5) end
    local values = table.move(args, 1, #args, 1, {})
    fill_keywords(values, kw, function(name) return slots[name] end)
    return make(table.unpack(values, 1, 6))
  end)
  P.function_type.name = "function"
  P.function_new = P.native(function(args, kw)
    if args[1] ~= P.function_type then fail("TypeError", "expected function type") end
    return P.call(P.function_type, table.move(args, 2, #args, 1, {}), kw)
  end)

  P.function_new.parameters = function(add)
    add("args", 2)
    add("kwargs", 4)
  end

  function P.execute_body(code, globals, builtins, closure, mode)
    if not code.template then fail("TypeError", "expected executable code") end
    if closure == N then closure = nil end
    if mode == "eval" and code.free.n > 0 then fail("TypeError", "cannot evaluate code with free variables") end
    if code.free.n == 0 then
      if closure ~= nil then fail("TypeError", "cannot use closure with this code") end
    elseif kind(closure) ~= "tuple" or closure.n ~= code.free.n then
      fail("TypeError", "closure size does not match code")
    end
    local fn = make(code, globals, nil, nil, closure, nil, builtins)
    return P.call(fn, {}, {})
  end
end

return M
