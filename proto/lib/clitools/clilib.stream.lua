-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- clilib.stream: reading input without losing read errors, records with any separator, checked output.
-- Reads are short: what a pipe holds is delivered at once. They go to the descriptor (clilib.sys), not through stdio, so
-- a Lua file given to wrap() must not be read with io.read too.
--   local f <close> = stream.open("path")      "-" = stdin when given { dash = true };  nil, "No such file or directory", errno
--   for chunk in f:chunks([size]) do ... end
--   for rec, terminated in f:records(sep) do ... end     sep: one byte, "\n" by default, "\0" allowed; without it
--   f:all()  f:close()
-- A read error is raised as a table { read = true, name =, msg =, errno = } (clilib.cli prints it); it is never an end
-- of file. max (records): a longer record is an error, not an endless buffer. cut (records): as glibc's getdelim, a
-- record a read error cut short is returned first (unterminated) and the error is raised at the next call.
-- close() of a stream on a Lua file the tool does not own (stdin): what records() read ahead and did not return is given
-- back to a seekable file (the offset goes back), as glibc's fclose(stdin) does, so that the next command of a
-- "{ tool; next; } <file" reads on from the last record the tool used.
local sys, text = require "clilib.sys", require "clilib.text"
local M, F = {}, {}
F.__index = F

local function raise(f, msg, code)
  error(setmetatable({ read = true, name = f.name, literal = f.literal, msg = text.errno(code, msg), errno = code }, { __tostring = function(e)
    return e.name .. ": " .. e.msg end }), 0)
end
-- wrap(Lua file or an object with read(n), label): label is printed as it is; a path given to open() is printed with text.name
function M.wrap(h, label) return setmetatable({ h = h, name = label, literal = true, lua = io.type(h) ~= nil or (type(h) == "table" and h.dsh_fd ~= nil) }, F) end
function M.open(path, o)
  if path == "-" and o and o.dash then return M.wrap(io.stdin, "-") end
  if path:find("\0", 1, true) then return nil, "Invalid argument", 22 end
  local h, msg, code
  repeat h, msg, code = sys.open(path, "r") until h or code ~= sys.E.EINTR
  if not h then return nil, text.errno(code, msg), code end
  return setmetatable({ h = h, fd = h, name = path, own = true }, F)
end
function F:read(n)                       -- 1 to n bytes, nil at the end
  if self.eof then return nil end
  if not self.h then error("the stream is closed", 2) end
  local s, msg, code
  -- the number of a handle we do not own is asked for each time: closed, it may by now be another file's
  if self.fd or self.lua then repeat s, msg, code = sys.read(self.fd or sys.fileno(self.h), n or 65536) until s or code ~= sys.E.EINTR
  else s, msg, code = self.h:read(n or 65536) end
  if s == nil and code then raise(self, msg, code) end
  if s == "" then s = nil end
  if not s then self.eof = true end
  return s
end
function F:chunks(n) return function() return self:read(n) end end
function F:all()
  local t = {}
  for c in self:chunks() do t[#t + 1] = c end
  return table.concat(t)
end
function F:records(sep, max, cut)
  sep = sep or "\n"
  if #sep ~= 1 then error("separator must be one byte", 2) end
  local buf, pos, parts, plen, eof, late = "", 1, nil, 0, false, nil
  return function()
    if late then local e = late; late = nil; error(e, 0) end
    while true do
      local e = buf:find(sep, pos, true)
      if e then
        local r = buf:sub(pos, e - 1); pos = e + 1; self.ahead = #buf - pos + 1
        if parts then parts[#parts + 1] = r; r = table.concat(parts); parts = nil; plen = 0 end
        if max and #r > max then error(self.name .. ": record longer than " .. max .. " bytes", 0) end
        return r, true
      end
      if pos <= #buf then parts = parts or {}; parts[#parts + 1] = buf:sub(pos); plen = plen + #buf - pos + 1 end
      if max and plen > max then error(self.name .. ": record longer than " .. max .. " bytes", 0) end
      if cut and parts and not eof then
        local ok, r = pcall(self.read, self)
        if not ok then
          if type(r) ~= "table" or not r.read then error(r, 0) end
          late, eof = r, true
          local s = table.concat(parts); parts = nil; plen = 0; buf, pos = "", 1; self.ahead = 0
          return s, false
        end
        buf, pos = r, 1
      else buf, pos = (not eof) and self:read() or nil, 1 end
      if not buf then
        eof = true; buf = ""; self.ahead = 0
        if parts then local r = table.concat(parts); parts = nil; return r, false end
        return nil
      end
    end
  end
end
function F:close()
  if self.own and self.h then local h = self.h; self.h = nil; return h:close() end
  local n = self.ahead or 0; self.ahead = 0
  if n > 0 and self.lua and self.h then pcall(self.h.seek, self.h, "cur", -n) end   -- a pipe cannot: as glibc, no error
  return true
end
F.__close = F.close
return M
