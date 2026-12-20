-- SPDX-License-Identifier: MIT
-- Build a per-script Python runtime and expose main to compiled Lua.
-- Repeated R.eval calls share Lua modules but each gets fresh Python types,
-- lookup caches, globals and coroutine state.
local M = {}
local core = R.need("python/core")
-- Methods needs slice_indices from values and publishes the tables that
-- bytes extends. Bytemethods registers on the resulting bytes table.
local parts = {
  "frames", "objects", "control", "values", "iter", "ops",
  "methods", "display", "mappings", "sets", "layouts",
  "bytes", "byteconv", "bytefmt", "bytemethods", "builtins", "memoryview", "patterns",
  "metaclasses", "attributes", "exceptions", "functions", "inspection", "rebind",
  "complex", "typeexpr", "parameters", "dynamic", "async",
}

local function write(bytes)
  if not R.out(bytes) then error("python: stream write failed", 0) end
end

function M.environment(S, args)
  local P = core.new()
  P.shell = S
  P.sink = write
  P.argv = table.move(S.pos, 1, #S.pos, 2, {S.file or (S.script and "-c" or "")})
  -- Use the text already read by the host. A file can be replaced while
  -- the program runs, and a filename supplied to compile is only a label.
  if S.file or S.script then P.source = args.source end
  P.filename = S.file or (S.script and "<string>" or "<stdin>")
  for _, name in ipairs(parts) do
    R.need("python/" .. name).install(P)
  end
  P.path = R.need("python/source").path(P, S)
  R.need("python/imports").install(P)
  local globals = P.dict()
  P.set(globals, "__name__", "__main__")
  P.set(globals, "__doc__", P.none)
  P.set(globals, "__package__", P.none)
  P.set(globals, "__spec__", P.none)
  if S.file then P.set(globals, "__file__", S.file) end
  P.builtins.open = P.native(function(a,kw)
    return R.need("python/mod/io").open(P,a,kw)
  end)
  P.setup_modules(globals)

  local function report(text)
    local stream = P.sys and P.lookup(P.sys, "stderr")
    if stream and stream ~= P.none then
      local ok = pcall(function()
        P.call(P.attr(stream, "write"), {text}, {})
      end)
      if ok then return end
    end
    vp.write(2, text)
  end

  local EXIT_STATUS_MASK = 255
  local OVERFLOW_EXIT_STATUS = 255
  local function exit_status(err)
    -- Subclasses can replace code with a descriptor. A failed lookup
    -- falls back to printing the original exception.
    local found, value = pcall(P.attr, err, "code")
    if not found then value = err end
    if value == nil or value == P.none then return 0 end
    local raw = P.payload(value)
    if type(raw) == "boolean" then return raw and 1 or 0 end
    if P.ints.isint(raw) then
      if type(raw) == "table" then return OVERFLOW_EXIT_STATUS end
      return raw & EXIT_STATUS_MASK
    end
    local ok, message = pcall(P.show, value)
    report((ok and message or "") .. "\n")
    return 1
  end

  -- Compiled Lua sees only main. Host signals must escape Python handling.
  local function main(init)
    local cleanup <close> = setmetatable({}, {__close=function()
      P.detach_generators()
      if P.restore_signals then P.restore_signals() end
      if P.close_files then P.close_files() end
    end})
    if S.python_repl then
      init = function() R.need("python/repl").run(P, globals, report) end
    elseif S.python_module then
      init = function() P.run_module(S.python_module) end
    end
    local ok, err = pcall(P.run_unit, init, globals, globals, P.filename)
    if P.scheduler and (ok or P.is_exception(err)) then P.scheduler.finish() end
    if ok or P.is_exception(err) then
      if P.run_exit then P.run_exit() end
      P.finish_generators()
    end
    if ok then return end
    if P.is_exception(err) then
      if P.matches(err, P.builtins.SystemExit) then R.throw("exit", exit_status(err)) end
      report(P.diagnostic(err) .. "\n")
      R.throw("exit", 1)
    end
    error(err, 0)
  end
  return {main = main}
end

return M
