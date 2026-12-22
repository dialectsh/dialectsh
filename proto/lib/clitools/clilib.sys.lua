-- SPDX-License-Identifier: MIT
-- dialectsh adapter for the clilib subset used by join/numfmt. The strand runtime owns signals and cancellation.
local M = { E = { EINTR = 4, EPIPE = 32 }, SIG = { INT = 2, TERM = 15, HUP = 1 } }
function M.open(path, mode)
  local fd, msg, code = vp.open(path, mode)
  if not fd then return nil, msg, code end
  local f = { fd = fd }
  function f:read(n) return vp.read(self.fd, n) end
  function f:close() if self.fd then local n = self.fd; self.fd = nil; return vp.close(n) end return true end
  return f
end
function M.read(f, n) return vp.read(type(f) == 'table' and f.fd or f, n) end
function M.fileno(f) return assert(f.dsh_fd, 'expected a dialectsh stream') end
function M.stdopen() return true end
function M.trap() end
function M.untrap() end
function M.caught() return nil end
function M.finish(fd)
  local f = fd == 1 and io.stdout or io.stderr
  local ok, msg, code = f:flush()
  -- A utility shares the strand stdout; close a duplicate to check delayed errors.
  local copy, why, eno = vp.save(fd)
  local closed
  if copy then closed, why, eno = vp.close(copy) end
  if not ok then return ok, msg, code end
  return closed, why, eno
end
return M
