-- SPDX-License-Identifier: MIT
-- The GNU option parser in clitools owns abbreviations and option diagnostics.
local R, NAME = ...
local L = R.luacli or vp.libload((DSH_LIB or ".") .. "/luacli.lua", _ENV)()
R.luacli = L
return {
  run = function(S, a) return L("cmd.join")(S, a) end,
  accepts = function() return true end,
}
