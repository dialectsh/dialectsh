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
  local terminal = vp.isatty(0)
  local helpers = R.need("python/repl_helpers").install(P, globals, sys, terminal)

  local source, flags = "", 0
  local function compile(text, final)
    local name = text:match("^(%a+)%s*$")
    -- Only unshadowed prompt helpers accept a bare name as a call.
    if terminal and helpers[name] and P.read_name(globals, name) == nil
        and P.read_name(P.default_builtins(), name) == helpers[name] then
      text = name .. "()\n"
    end
    return pcall(P.compile_source, text, P.filename, "single", false, flags, 0, not final)
  end
  local function check_signals()
    if P.check_signals then P.check_signals(P.current_frame()) end
  end
  local function submit(compiled, unit)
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
    check_signals()
  end
  local function attempt(...)
    local ok, err = P.pcall(submit, ...)
    if not ok then
      if not P.is_exception(err) or P.matches(err, P.builtins.SystemExit) then error(err, 0) end
      report(R.need("hints_python").add(P.diagnostic(err)) .. "\n")
      source = ""
    end
  end

  if terminal then
    local edit = R.need("python/repl_editor").new(P, globals, compile)
    while true do
      local action, result = edit()
      if action == "eof" then return end
      if action == "cancel" then report("KeyboardInterrupt\n")
      elseif result then attempt(table.unpack(result)) end
    end
  end

  -- read(): the next line; Ctrl-C at the prompt drops the pending lines and asks again
  local function read()
    local ok, line = pcall(P.call, P.attr(input, "readline"), {}, {})
    if ok then return line end
    local signals_ok, err = pcall(check_signals)
    if signals_ok then error(line, 0) end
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
        attempt(compile(source, true))
      end
      report("\n")
      return
    elseif line and (source ~= "" or not (line:match("^%s*$") or line:match("^%s*#"))) then
      if line:sub(-1) ~= "\n" then line = line .. "\n" end
      source = source .. line
      attempt(compile(source))
    end
  end
end

return M
