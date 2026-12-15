-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- clilib.cli: the frame of a tool: messages, exit status, checked output, signals.
--   local c = cli.new("name", { usage = 1, failure = 1 })      -- exit statuses for a wrong command line / other errors
--   return c:main(function(argv) ... return status end, { ... })       -- integer status; never os.exit in a tool
-- In the tool: c:out(...)  c:warn(fmt, ...)  c:die(fmt, ...)  c:fail(status, fmt, ...)  c:usage(message)  c:exit(status)
--              c:options(spec, argv [, how])  c:dispatch(table, argv)  c:badopt(message) (getopt's message, then usage)
-- c.argv0: argv[0] as the tool was started when it runs as itself (arg[0] ends in its name), else the name. glibc's
-- getopt prints argv[0] ("/usr/bin/column: option requires an argument -- 'c'"); o.try_full = true: the usage hint
-- names it too, as GNU coreutils and gettext ("Try '/usr/bin/join --help'"; util-linux and file use the short name).
-- What main adds: descriptors 0-2 exist; every byte written to stdout (also with io.write) is checked at the end, with
-- GNU's "write error: ..."; INT, TERM and HUP unwind the tool (<close> variables run) and then end it with that signal;
-- a temporary directory that could not be removed is a message (the status stays, as GNU sort);
-- SIGPIPE stays as it was inherited; a Lua error is "internal error" with a traceback on stderr and status 70.
local sys, text = require "clilib.sys", require "clilib.text"
local M, C = {}, {}
C.__index = C
local EXIT = {}

function M.new(name, o)
  o = o or {}
  local a0 = rawget(_G, "arg"); a0 = type(a0) == "table" and a0[0]
  if type(a0) ~= "string" or a0:match("[^/]*$") ~= name then a0 = name end
  return setmetatable({ name = name, argv0 = a0, try_full = o.try_full, st_usage = o.usage or 1, st_fail = o.failure or 1, status = 0 }, C)
end
local function msg(fmt, ...) if select("#", ...) == 0 then return fmt end return fmt:format(...) end
function C:exit(status) error(setmetatable({ status = status }, EXIT), 0) end
function C:err(s) io.stderr:write(s) end
function C:warn(fmt, ...) io.stdout:flush(); self:err(self.name .. ": " .. msg(fmt, ...) .. "\n") end
function C:fail(status, fmt, ...) self:warn(fmt, ...); self:exit(status) end
function C:die(fmt, ...) self:fail(self.st_fail, fmt, ...) end
function C:usage(m)
  if m then self:warn("%s", m) end
  self:err(("Try '%s --help' for more information.\n"):format(self.try_full and self.argv0 or self.name)); self:exit(self.st_usage)
end
function C:badopt(m) io.stdout:flush(); self:err(self.argv0 .. ": " .. m .. "\n"); self:usage() end
function C:out(...)
  local ok, m, code = io.stdout:write(...)
  if not ok then self.write_failed = true; self:err(self.name .. ": write error: " .. text.errno(code, m) .. "\n"); self:exit(self.st_fail) end
end
function C:options(spec, argv, how)
  local o, rest = require("clilib.opt").parse(spec, argv, how)
  if not o then self:badopt(rest) end
  return o, rest
end
-- subcommands: t[name](argv without the name); an alias is a string. Exact names only.
function C:dispatch(t, argv)
  local name = argv[1]
  if name == nil then self:usage("missing command") end
  local f = t[name]; if type(f) == "string" then f = t[f] end
  if type(f) ~= "function" then self:usage("unknown command " .. text.quote(name)) end
  return f(table.move(argv, 2, #argv, 1, {}), name)
end

local function handler(e)
  if type(e) == "table" then return e end
  return { internal = debug.traceback(tostring(e), 2) }
end
function C:main(fn, argv)
  assert(sys.stdopen())
  sys.trap(sys.SIG.INT, sys.SIG.TERM, sys.SIG.HUP)
  local ok, r = xpcall(fn, handler, argv)
  if not ok and type(r) == "table" and r.k then error(r, 0) end -- DSH: preserve runtime cancellation/exit
  local f = package.loaded["clilib.file"]
  if type(f) == "table" then for _, why in pairs(f.leftovers) do self:warn("%s", why) end end
  local sig = sys.caught()                  -- also when a pcall in the tool swallowed the error
  if sig then sys.die(sig); return 128 + sig end
  local status
  if ok then
    if r ~= nil and math.type(r) ~= "integer" then r = nil; self:warn("internal error: the tool did not return a status"); status = 70 end
    status = status or r or self.status
  elseif getmetatable(r) == EXIT then status = r.status
  elseif r.read then self:warn("%s: %s", r.literal and r.name or text.name(r.name), r.msg); status = self.st_fail
  elseif r.internal then self:warn("internal error: %s", r.internal); status = 70
  else self:warn("internal error: %s", tostring(r)); status = 70 end
  local good, m, code = sys.finish(1)
  if not good and not self.write_failed then
    self:err(self.name .. ": write error" .. (code and ": " .. text.errno(code, m) or "") .. "\n")
    status = self.st_fail                   -- close_stdout's _exit(exit_failure), whatever the tool's status was
  end
  if not sys.finish(2) and status == 0 then status = self.st_fail end
  sig = sys.caught(); if sig then sys.die(sig); return 128 + sig end
  sys.untrap(sys.SIG.INT, sys.SIG.TERM, sys.SIG.HUP)
  return status
end
return M
