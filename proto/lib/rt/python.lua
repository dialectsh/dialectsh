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
  "complex", "whole_writes", "typeexpr", "parameters", "dynamic", "async",
}

-- Let a closed stdout pipe reach Python as EPIPE, and a write past the file size limit as EFBIG. Restore the strand's
-- signal disposition even when the script exits by raising an exception.
local SIGINT, SIGPIPE, SIGXFSZ = 2, 13, 25
local function ignore(S, signal)
  for _, n in ipairs(vp.ignored()) do
    if n == signal then return end
  end
  local trap = S.traps[signal]
  -- (vp.realtrap does nothing for SIGPIPE: the strand's mask is enough there)
  local real = R.needsrealtrap(S, signal)
  vp.trapmask(signal, true, true)
  if real then vp.realtrap(signal, "i") end
  return setmetatable({}, {__close=function()
    if real then vp.realtrap(signal, trap and "h" or "d") end
    vp.trapmask(signal, trap ~= nil, false)
  end})
end

function M.new_state(S, args, parent)
  local P = core.new()
  P.shell = S
  P.identity = parent and parent.identity or {counter=0}
  P.ints.digit_limit = S.python_digit_limit or P.ints.digit_limit
  local restart = R.need("python/restart")(P)
  P.stdout_queue, P.stderr_queue = {}, {}
  P.finish_writes = restart.finish
  function P.sink(bytes)
    local ok, message, errno = restart.write(1, bytes, P.stdout_queue)
    if not ok then R.need("python/oshost").new(P).check(nil, nil, ok, message, errno) end
  end
  P.argv = table.move(S.pos, 1, #S.pos, 2, {S.file or S.script and "-c" or S.python_dash and "-" or ""})
  -- Use the text already read by the host. A file can be replaced while
  -- the program runs, and a filename supplied to compile is only a label.
  if S.file or S.script then P.source = args.source end
  P.filename = S.file and R.need("python/source").program_file(S.file)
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
  -- (not for -c and the prompt; -m sets the module's own)
  local own_file = not parent and not S.script and not S.python_repl and P.filename or nil
  if own_file then
    P.set(globals, "__file__", own_file)
    P.set(globals, "__cached__", P.none)
  end
  P.builtins.open = P.native(function(a,kw)
    -- not a tail call: messages about its arguments look for this function on the stack
    local stream=R.need("python/mod/io").open(P,a,kw)
    return stream
  end)
  P.setup_modules(globals, own_file)
  return P, globals
end

function M.environment(S, args)
  local P, globals = M.new_state(S, args)

  local function interrupted(err)
    return P.is_exception(err) and P.matches(err, P.builtins.KeyboardInterrupt)
  end
  -- A signal that ends the program ends it also in its last messages (KeyboardInterrupt is SIGINT's)
  local function ended_by_signal(err)
    if not P.is_exception(err) then error(err, 0) end
    if interrupted(err) then R.throw("sig", SIGINT) end
  end

  local function report(text)
    local stream = P.sys and P.lookup(P.sys, "stderr")
    if stream and stream ~= P.none then
      local ok, err = P.pcall(function()
        P.call(P.attr(stream, "write"), {text}, {})
      end)
      if ok then return end
      ended_by_signal(err)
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

  -- conclude(err): the message of the exception that ended the program. -> the exit status
  local function conclude(err)
    if not P.is_exception(err) then error(err, 0) end
    if P.matches(err, P.builtins.SystemExit) then return exit_status(err) end
    report(R.need("hints_python").add(P.diagnostic(err), S) .. "\n")
    return 1
  end

  -- SIGINT is KeyboardInterrupt also in a program that does not import signal: the first one loads the module.
  local function watch_interrupt()
    for _, signal in ipairs(vp.ignored()) do
      if signal == SIGINT then return end
    end
    -- (kept beside the state, not in it: a function there could not cross to a strand)
    R.oninterrupt = R.oninterrupt or setmetatable({}, {__mode="k"})
    R.oninterrupt[S] = function()
      function P.check_signals(frame)
        P.check_signals = nil
        P.import_module("signal", 0)
        __onsignal(SIGINT)
        P.check_signals(frame)
      end
    end
  end

  -- Compiled Lua sees only main. Host signals must escape Python handling.
  local function main(init)
    local pipe <close> = ignore(S, SIGPIPE)
    local limit <close> = ignore(S, SIGXFSZ)
    watch_interrupt()
    local cleanup <close> = setmetatable({}, {__close=function()
      if P.close_interpreters then P.close_interpreters() end
      P.detach_generators()
      if R.oninterrupt then R.oninterrupt[S] = nil end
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
    local status = not ok and conclude(err) or nil
    -- A daemon thread may have ended with the program while its write to a pipe waited for room: the rest is written.
    -- But an exception of a signal's handler ends the program at once, also when nobody reads the pipe
    if ok or not rawequal(err, P.signal_error) then
      local written, raised = P.pcall(P.finish_writes, {P.stdout_queue, P.stderr_queue})
      if not written then
        ended_by_signal(raised)
        status = conclude(raised)
      end
    end
    -- (the program ends of the signal, so that a shell's loop around it ends too)
    if not ok and interrupted(err) then R.throw("sig", SIGINT) end
    if status then R.throw("exit", status) end
  end
  return {main = main}
end

return M
