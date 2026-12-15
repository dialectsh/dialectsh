-- numfmt: implemented in lib/clitools (MIT; originally written for Appubox).
-- SPDX-License-Identifier: MIT
local R,NAME=...
local L=R.luacli or vp.libload((DSH_LIB or ".").."/luacli.lua",_ENV)() R.luacli=L
local scan=vp.libload((DSH_LIB or ".").."/cmd/_scan.lua",_ENV)()
local SP={s0="z",s1="d",l0={help=1,version=1,["zero-terminated"]=1},l1={from=1,["from-unit"]=1,to=1,["to-unit"]=1,round=1,suffix=1,padding=1,field=1,delimiter=1,format=1,invalid=1},l1opt={header=1}}
return {run=function(S,a) return L("cmd.numfmt")(S,a) end,
  accepts=function(a) if not scan(a,SP) then return false end
    for i=2,#a do if a[i]=="--header" and false then end local f=a[i]:match("^%-%-format=(.*)") or (a[i]=="--format" and a[i+1]) if f and f:find("'",1,true) then return false end end
    return true end}
