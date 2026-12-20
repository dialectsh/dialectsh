-- SPDX-License-Identifier: MIT
-- One runtime and one __main__ dictionary for the whole prompt session.
local M = {}

-- A syntax error found while compiling a prompt entry has no traceback of its own: show where it is, as CPython does,
-- rather than the exception's argument tuple.
local function syntax_report(P, err)
  local attrs = err.attrs or {}
  local msg, line = attrs.msg, attrs.lineno
  if type(msg) ~= "string" or math.type(line) ~= "integer" then return P.diagnostic(err) end
  return string.format('  File "%s", line %d\n%s: %s', P.filename, line, err.name, msg)
end

function M.run(P, globals, report)
  local sys = P.import_module("sys", 0)
  -- as in CPython's prompt, Ctrl-C raises KeyboardInterrupt in the running statement and the session goes on
  P.import_module("signal", 0)
  local input = P.attr(sys, "stdin")
  local exit = P.attr(sys, "exit")
  local builtins = P.default_builtins()
  P.set(builtins, "exit", exit)
  P.set(builtins, "quit", exit)

  local source, flags = "", 0
  -- At end of input an open block is complete (final), as in CPython's prompt; before that it waits for more lines.
  local function submit(final)
    local compiled, unit = pcall(P.compile_source, source, P.filename, "single", false, flags, 0, not final)
    if not compiled then
      source = ""
      if P.is_exception(unit) and P.matches(unit, P.builtins.SyntaxError) then
        report(syntax_report(P, unit) .. "\n")
        return
      end
      error(unit, 0)
    end
    if not unit then return end
    source, flags = "", unit.future_flags
    P.run_unit(unit.init, globals, globals, P.filename, nil, unit)
    if P.check_signals then P.check_signals(P.current_frame()) end
  end
  local function attempt(final)
    local ok, err = pcall(submit, final)
    if not ok then
      if not P.is_exception(err) or P.matches(err, P.builtins.SystemExit) then error(err, 0) end
      report(P.diagnostic(err) .. "\n")
      source = ""
    end
  end

  -- read(): the next line; Ctrl-C at the prompt drops the pending lines and asks again
  local function read()
    local ok, line = pcall(P.call, P.attr(input, "readline"), {}, {})
    if ok then return line end
    local taken, err = pcall(function() if P.check_signals then P.check_signals(P.current_frame()) end end)
    if taken then error(line, 0) end
    if not (P.is_exception(err) and P.matches(err, P.builtins.KeyboardInterrupt)) then error(err, 0) end
    report("\nKeyboardInterrupt\n")
    source = ""
    return nil
  end

  while true do
    report(source == "" and ">>> " or "... ")
    local line = read()
    if line == "" then
      if source ~= "" then
        source = source .. "\n"
        attempt(true)
      end
      return
    elseif line and (source ~= "" or not (line:match("^%s*$") or line:match("^%s*#"))) then
      if line:sub(-1) ~= "\n" then line = line .. "\n" end
      source = source .. line
      attempt(false)
    end
  end
end

return M
