-- join: implemented in lib/clitools (MIT; originally written for Appubox).
-- SPDX-License-Identifier: MIT
local R,NAME=...
local L=R.luacli or vp.libload((DSH_LIB or ".").."/luacli.lua",_ENV)() R.luacli=L
local scan=vp.libload((DSH_LIB or ".").."/cmd/_scan.lua",_ENV)()
local SP={s0="i",s1="aveoj12t",l0={help=1,version=1,header=1,["check-order"]=1,["nocheck-order"]=1,["ignore-case"]=1}}
return {run=function(S,a) return L("cmd.join")(S,a) end,
  accepts=function(a) -- -1/-2/-a... take their value attached or as the next word
    for i=2,#a do if a[i]=="-" then end end
    return scan(a,SP) end}
