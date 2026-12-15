-- uncompress: implemented in lib/clitools (MIT; originally written for Appubox).
-- SPDX-License-Identifier: MIT
local R,NAME=...
local L=R.luacli or vp.libload((DSH_LIB or ".").."/luacli.lua",_ENV)() R.luacli=L
return {run=function(S,a) return L("cmd."..NAME)(S,a) end,accepts=function() return true end}
