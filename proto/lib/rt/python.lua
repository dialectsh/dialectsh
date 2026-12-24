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

-- Let a closed stdout pipe reach Python as EPIPE. Restore the strand's
-- signal disposition even when the script exits by raising an exception.
local SIGPIPE = 13
local function ignore_pipe(S)
  for _, signal in ipairs(vp.ignored()) do
    if signal == SIGPIPE then return end
  end
  local trapped = S.traps[SIGPIPE] ~= nil
  vp.trapmask(SIGPIPE, true, true)
  return setmetatable({}, {__close=function() vp.trapmask(SIGPIPE, trapped, false) end})
end

function M.new_state(S, args, parent)
  local P = core.new()
  P.shell = S
  P.identity = parent and parent.identity or {counter=0}
  P.ints.digit_limit = S.python_digit_limit or P.ints.digit_limit
  function P.sink(bytes)
    local ok, message, errno = vp.write(1, bytes)
    if not ok then R.need("python/oshost").new(P).check(nil, nil, ok, message, errno) end
  end
  P.argv = table.move(S.pos, 1, #S.pos, 2, {S.file or (S.script and "-c" or "")})
  -- Use the text already read by the host. A file can be replaced while
  -- the program runs, and a filename supplied to compile is only a label.
  if S.file or S.script then P.source = args.source end
  P.filename = S.file and R.need("python/source").absolute_entry(S.file)
    or (S.script and "<string>" or "<stdin>")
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
  if S.file and not parent then P.set(globals, "__file__", S.file) end
  P.builtins.open = P.native(function(a,kw)
    -- not a tail call: messages about its arguments look for this function on the stack
    local stream=R.need("python/mod/io").open(P,a,kw)
    return stream
  end)
  P.setup_modules(globals)
  return P, globals
end

function M.environment(S, args)
  local P, globals = M.new_state(S, args)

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
    local pipe <close> = ignore_pipe(S)
    local cleanup <close> = setmetatable({}, {__close=function()
      if P.close_interpreters then P.close_interpreters() end
      P.detach_generators()
      if P.restore_signals then P.restore_signals() end
      if P.close_files then P.close_files() end
    end})
    if S.python_repl then
      init = function() R.need("python/repl").run(P, globals, report) end
    elseif S.python_module then
      init = function() P.run_module(S.python_module) end
    end
    local ok, err = P.pcall(P.run_unit, init, globals, globals, P.filename)
    if P.scheduler and (ok or P.is_exception(err)) then P.scheduler.finish() end
    if ok or P.is_exception(err) then
      if P.run_exit then P.run_exit() end
      P.finish_generators()
    end
    if ok then return end
    if P.is_exception(err) then
      if P.matches(err, P.builtins.SystemExit) then R.throw("exit", exit_status(err)) end
      report(P.diagnostic(err) .. "\n")
      R.throw("exit", P.matches(err, P.builtins.KeyboardInterrupt) and 130 or 1)
    end
    error(err, 0)
  end
  return {main = main}
end

return M
