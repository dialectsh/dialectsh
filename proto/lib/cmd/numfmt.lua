-- SPDX-License-Identifier: MIT
-- The GNU option parser in clitools owns abbreviations and option diagnostics.
local R, NAME = ...
local L = R.luacli or vp.libload((DSH_LIB or ".") .. "/luacli.lua", _ENV)()
R.luacli = L
return {
  run = function(S, a) return L("cmd.numfmt")(S, a) end,
  accepts = function(a)
    for i = 2, #a do
      local f = a[i]:match("^%-%-format=(.*)") or (a[i] == "--format" and a[i + 1])
      if a[i] == "--grouping" or a[i]:find("^%-%-unit%-sep") or (f and f:find("'", 1, true)) then return false end
    end
    return true
  end,
}
