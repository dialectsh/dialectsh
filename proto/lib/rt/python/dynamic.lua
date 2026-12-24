-- SPDX-License-Identifier: MIT
-- Runtime compilation goes through the same sealed Python compiler used for
-- a file. Only generated text reaches Lua's loader. Each call chooses its own
-- namespaces, which nested definitions retain even after the caller returns.
local M = {}

function M.install(P)
  local B, kind, fail, N = P.builtins, P.kind, P.fail, P.none
  local builtin_table

  local function defaults()
    if not builtin_table then
      builtin_table = P.dict()
      for key, value in pairs(B) do
        if kind(value) == "native" and not value.name then
          value.function_name = value.function_name or key
          value.function_module = "builtins"
        end
        P.set(builtin_table, key, value)
      end
      P.set(builtin_table, "__debug__", true)
      P.set(builtin_table, "__name__", "builtins")
      P.set(builtin_table, "None", N)
      P.set(builtin_table, "True", true)
      P.set(builtin_table, "False", false)
    end
    return builtin_table
  end

  P.default_builtins = defaults

  local function name_writer(storage, direct)
    if not direct then
      return function(_, key, value)
        if value ~= nil then P.set(storage, key, value)
        elseif kind(storage) == "dict" then P.pop(storage, key, false)
        else P.delete(storage, key) end
      end
    end
    return function(_, key, value)
      local data = storage.data
      if value == nil then
        P.pop(storage, key, false)
      elseif not storage.hashes and not storage.changed and not storage.positions and data[key] ~= nil then
        data[key] = value
      else
        P.store_name(storage, key, value)
      end
    end
  end

  -- A module's code writes to locals unless the compiler marked a name
  -- global. A function created in the module always closes over globals.
  local function namespace(mapping, builtins)
    local direct = kind(mapping) == "dict"
    -- LOAD_GLOBAL honors a dict subclass lookup. STORE_GLOBAL and
    -- DELETE_GLOBAL operate on the underlying dictionary directly.
    local storage = builtins ~= nil and P.payload(mapping) or mapping
    return setmetatable({}, {
      builtins = builtins, storage = storage,
      __index = function(_, key)
        if direct then
          if not mapping.hashes then return mapping.data[key] end
          return (P.lookup(mapping, key))
        end
        local ok, value = pcall(P.get, mapping, key)
        if ok then return value end
        if P.is_exception(value) and P.matches(value, B.KeyError) then return nil end
        error(value, 0)
      end,
      __newindex = name_writer(storage, direct),
    })
  end

  function P.delete_name(key, global)
    local frame = P.current_frame()
    local mapping = global and P.payload(frame.context.globals) or frame.mapping
    local ok, err = pcall(P.delete, mapping, key)
    if not ok then
      if not P.is_exception(err) then error(err, 0) end
      fail("NameError", "name '" .. key .. "' is not defined")
    end
  end

  function P.load_builtin(env, name)
    local table = getmetatable(env).builtins
    if table == N then fail("TypeError", "invalid builtins mapping") end
    if kind(table) == "dict" then return P.read_name(table, name) end
    return namespace(table)[name]
  end

  local function subscriptable(value)
    local tag = kind(P.payload(value))
    return tag == "dict" or tag == "list" or tag == "tuple" or tag == "range"
      or tag == "string" or P.byte_kind(tag) or P.is_memoryview(value)
      or P.special_raw(value, "__getitem__") ~= nil
  end

  local function prepare(globals, locals, mode)
    local raw = P.payload(globals)
    if mode == "eval" and kind(raw) ~= "dict" and subscriptable(globals) then
      fail("TypeError", "globals must be a real dict; try eval(expr, {}, mapping)")
    end
    if kind(raw) ~= "dict" then fail("TypeError", "globals must be a dict") end
    if not subscriptable(locals) then
      fail("TypeError", "locals must be a mapping")
    end
    local builtins = P.lookup(raw, "__builtins__")
    if builtins == nil then
      local frame = P.current_frame()
      if frame then builtins = frame.context.builtins else builtins = defaults() end
      P.set(raw, "__builtins__", builtins)
    end
    if kind(builtins) == "instance" and builtins.module_name then builtins = builtins.attributes end
    return builtins
  end

  function P.function_context(globals, builtins)
    local raw = P.payload(globals)
    if builtins == nil then builtins = P.lookup(raw, "__builtins__") end
    if builtins == nil then builtins = P.current_context().builtins end
    if kind(builtins) == "instance" and builtins.module_name then builtins = builtins.attributes end
    return namespace(globals, builtins), {globals=globals, builtins=builtins}
  end

  -- Choose the lookup protocol once, but read both dictionaries live.
  -- A new non-string key may enable Python hashing during execution.
  local function module_reader(locals, globals, context)
    local d, builtins = context.globals, context.builtins
    if locals == globals and kind(d) == "dict" and kind(builtins) == "dict" then
      context.names = d
      return function(name)
        if not d.hashes then
          local value = d.data[name]
          if value ~= nil then return value end
          if not builtins.hashes then
            value = builtins.data[name]
            if value ~= nil then return value end
          end
        end
        return P.class_read(locals, globals, name)
      end
    end
    return function(name) return P.class_read(locals, globals, name) end
  end

  function P.run_unit(init, globals, locals, filename, builtins, unit, called)
    if builtins == nil then builtins = prepare(globals, locals) end
    local raw = P.payload(globals)
    local context = {globals=globals, locals=locals, builtins=builtins, filename=filename, unit=unit, called=called}
    local G = namespace(globals, builtins)
    local L = raw == locals and G or namespace(locals)
    context.read_name = module_reader(L, G, context)
    context.store = getmetatable(L).__newindex
    local value = init(P, G, L, context)
    if value == nil then return N end
    return value
  end

  function P.interactive(value)
    if not P.sys then P.import_module("sys", 0) end
    -- Interactive display reads the dictionary directly, bypassing __getattr__.
    local hook = P.lookup(P.sys, "displayhook")
    if hook == nil then P.fail("RuntimeError", "lost sys.displayhook") end
    P.call(hook, {value}, {})
  end

  local function syntax(err, filename)
    local indent = err.m and err.m:find("indent")
    local cls = indent and B.IndentationError or B.SyntaxError
    local obj = P.make_exception(cls, {err.m, P.tuple({filename, err.line or 1, err.col or 1, N})})
    obj.attrs.msg, obj.attrs.filename = err.m, filename
    obj.attrs.lineno, obj.attrs.offset = err.line or 1, err.col or 1
    obj.attrs.text = N
    P.raise(obj)
  end

  local function compile(source, filename, mode, strip, inherited, optimize, interactive, explicit, only_ast)
    local text = P.payload(source)
    if type(text) == "string" and text:find("\237[\160-\191]") then
      P.codec.encode(text,"utf-8","strict")
    end
    if P.is_memoryview(text) then text = P.view_bytes(text, "TypeError") end
    if P.byte_kind(kind(text)) then text = text.raw end
    if type(text) ~= "string" then fail("TypeError", mode .. "() arg 1 must be a string, bytes or code object") end
    if text:find("\0", 1, true) then fail("SyntaxError", "source code string cannot contain null bytes") end
    if strip then text = text:gsub("^[ \t]+", "") end
    if mode ~= "eval" and mode ~= "exec" and mode ~= "single" then fail("ValueError", "compile() mode must be 'exec', 'eval' or 'single'") end
    if inherited == nil then inherited = P.current_context().future_flags end
    local frontend = R.frontend("python")
    local ok, code, flags
    if only_ast then
      ok, code = pcall(frontend.parse, text, mode, nil, P.ints.digit_limit)
    else
      ok, code, flags = pcall(frontend.compile, text, mode, inherited, optimize, interactive, P.ints.digit_limit)
    end
    if not ok then
      if type(code) == "table" and code.k == "syntax" then
        if code.parser_stack then fail("MemoryError", code.m) end
        if code.recursion then
          local phase = only_ast and "ast construction" or "compilation"
          fail("RecursionError", "maximum recursion depth exceeded during " .. phase)
        end
        if interactive and code.incomplete then return nil end
        syntax(code, filename)
      end
      error(code, 0)
    end
    if only_ast then
      if not P.ast_from_body then P.import_module("ast", 0) end
      if not P.ast_from_body then fail("ImportError", "ast unavailable") end
      return P.ast_from_body(code, mode)
    end
    -- A compile() label need not point to the source passed by the caller.
    if not explicit then P.remember_source(filename, text) end
    local unit = P.code("<module>", 1, {}, {}, {}, {filename=filename, future_flags=flags})
    local function main(init, layout)
      unit.init = init
      -- Introspection before the first exec must not run user statements.
      unit.info = function()
        unit.info = nil
        if unit.codes then return end
        layout(P, {filename=filename, future_flags=flags, unit=unit})
        return unit.info and unit.info()
      end
    end
    local chunk, err = load(code, "=python", "t", {main=main})
    if not chunk then syntax({m=err}, filename) end
    chunk()
    -- A module code object can also be installed on a zero-argument
    -- function. In that case both namespaces refer to its globals.
    unit.qualname = "<module>"
    unit.template = {names={}, positional_count=0, posonly_count=0, byname={}, body=function(_, fn)
      local g = fn.context.globals
      local result = P.run_unit(unit.init, g, g, unit.filename, fn.context.builtins, unit, true)
      return {why="return", value=result}
    end}
    return unit
  end

  P.compile_source = compile

  local fill_keywords = P.fill_keywords
  local function bind(args, kw, names, max_positional)
    if #args > max_positional then P.too_many(#args + #kw, 0, max_positional) end
    local values = table.move(args, 1, #args, 1, {})
    fill_keywords(values, kw, function(name) return names[name] end)
    return values
  end

  local ONLY_AST = 0x400
  local ACCEPTED_COMPILE_FLAGS = 0x1fe0010 | ONLY_AST
  local IGNORED_COMPILE_FLAGS = 0x10
  local INT32_MIN, INT32_MAX = -2147483648, 2147483647
  local function compiler_int(value)
    local n = P.index(value)
    if n < INT32_MIN or n > INT32_MAX then fail("OverflowError", "compiler option out of range") end
    return n
  end

  B.compile = P.native(function(args, kw)
    local values = bind(args, kw, {source=1, filename=2, mode=3, flags=4, dont_inherit=5, optimize=6}, 6)
    if values[1] == nil or values[2] == nil or values[3] == nil then
      P.missing_arguments(values, {"source", "filename", "mode"}, 3)
    end
    local filename, mode = P.payload(values[2]), P.payload(values[3])
    if kind(filename) == "bytes" then filename = filename.raw end
    if type(filename) ~= "string" or type(mode) ~= "string" then
      fail("TypeError",
        type(filename) ~= "string" and "expected str, bytes or os.PathLike object, not " .. P.type_name(values[2]) or P.must_be("compile() argument 'mode'", "str", values[3]))
    end
    if filename:find("\0", 1, true) then fail("ValueError", "source code string cannot contain null bytes") end
    local flags = values[4] ~= nil and compiler_int(values[4]) or 0
    if flags & ~ACCEPTED_COMPILE_FLAGS ~= 0 then fail("ValueError", "unsupported compiler flags") end
    local isolated = values[5] ~= nil and P.truth(values[5])
    local optimize = values[6] ~= nil and compiler_int(values[6]) or -1
    if optimize < -1 or optimize > 2 then fail("ValueError", "invalid optimization level") end
    -- Filter accepted options before inheriting the caller’s future flags.
    flags = flags & ~IGNORED_COMPILE_FLAGS
    if not isolated then flags = flags | (P.current_context().future_flags or 0) end
    return compile(values[1], filename, mode, false, flags, optimize, nil, true, flags & ONLY_AST ~= 0)
  end)

  local function execute(mode)
    return P.native(function(args, kw)
      if #args == 0 then fail("TypeError", mode .. "() takes at least 1 positional argument (0 given)") end
      local values = bind(args, kw, {globals=2, locals=3, closure=mode == "exec" and 4 or nil}, 3)
      local unit, globals, locals = values[1], values[2], values[3]
      local caller = globals == nil or globals == N
      if caller then globals = P.current_context().globals end
      if locals == nil or locals == N then locals = caller and P.locals() or globals end
      local builtins = prepare(globals, locals, mode)
      if kind(unit) ~= "code" then unit = compile(unit, "<string>", mode, mode == "eval") end
      local value
      if unit.init then
        if values[4] ~= nil and values[4] ~= N then fail("TypeError", "unexpected closure") end
        value = P.run_unit(unit.init, globals, locals, unit.filename, builtins, unit)
      else
        value = P.execute_body(unit, globals, builtins, values[4], mode)
      end
      if mode == "eval" then return value end
      return N
    end)
  end
  B.eval, B.exec = execute("eval"), execute("exec")
end

return M
