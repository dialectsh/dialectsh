-- SPDX-License-Identifier: MIT
-- rt/utilout.lua: the standard output of the utilities written in Lua (lib/cmd/), checked in one place. A utility that
-- drops the result of a write to descriptor 1 would report success for output that is lost (a full disk), so the
-- runner in lib/rt/resolve.lua wraps each one here: vp.write remembers the first failure (vp.outfail, core/vp_stdio.c)
-- and the utility then fails with GNU's "NAME: write error: REASON". One that looks itself, says so on standard error
-- and fails is left alone. MIT
local M = {}

-- the status of a failed write, where the reference program's is not 1
local STATUS = {sed = 4, unzip = 50, zip = 14}
for name in ("cmp diff diff3 sdiff grep egrep fgrep rg patch jq dialectsh-jq tar cpio printenv"):gmatch("%S+") do
  STATUS[name] = 2
end
for name in ("env nice nohup stdbuf timeout"):gmatch("%S+") do STATUS[name] = 125 end

local EINTR, EPIPE, SIGPIPE = 4, 32, 13

-- whether a failed write is the utility's to tell: a signal that ends it tells itself, as does a closed pipe unless
-- SIGPIPE is ignored
local function mine(errno)
  if errno == EINTR then return false end
  if errno ~= EPIPE then return true end
  for _, n in ipairs(vp.ignored()) do
    if n == SIGPIPE then return true end
  end
  return false
end

-- the runner RUN(S, argv) -> status of utility NAME, with its standard output checked
function M.checked(name, run)
  return function(S, a)
    -- (a utility may run inside another one: that one's record is kept)
    local before, beforetold = vp.outfail()
    local result = table.pack(pcall(run, S, a))
    local errno, told, why = vp.outfail(before, beforetold)
    if not result[1] then error(result[2], 0) end
    local status = result[2]
    -- (a frontend's command line that gives no status goes on to run)
    local goeson = status ~= nil and math.type(status) ~= "integer"
    if errno == 0 or goeson then return table.unpack(result, 2, result.n) end
    local failed = status ~= nil and status ~= 0
    if not (failed and told) and mine(errno) then vp.write(2, name .. ": write error: " .. why .. "\n") end
    return failed and status or STATUS[name] or 1
  end
end

-- MAIN, the run of the frontend NAME (make, ninja), which writes its own lines with vp.write and goes on when one is
-- lost, as the build must: it says so at its end and does not succeed
function M.main(name, main)
  return function(...)
    local before, beforetold = vp.outfail()
    local ok, e = pcall(main, ...)
    local errno, _, why = vp.outfail(before, beforetold)
    local exit = type(e) == "table" and e.k == "exit"
    if errno ~= 0 and (ok or type(e) ~= "table" or e.k ~= "sig") and mine(errno) then
      vp.write(2, name .. ": write error: " .. why .. "\n")
      if ok or exit and e.n == 0 then error({k = "exit", n = 1, err = true}, 0) end
    end
    if not ok then error(e, 0) end
  end
end
return M
