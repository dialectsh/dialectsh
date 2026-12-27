-- SPDX-License-Identifier: MIT
-- nice [-n N | -N] [COMMAND [ARG]...] adjusts a private strand, leaving the shell strand untouched.
local R,NAME=...
local function parse(a)
  local o={inc=10} local i=2
  while a[i] do local x,v=a[i]
    if x=="--" then i=i+1 break
    elseif x=="-n" or x=="--adjustment" then i=i+1 v=a[i] if not v then return nil end
    elseif x:match("^%-n.") then v=x:sub(3)
    elseif x:match("^%-%-adjustment=") then v=x:match("=(.*)$")
    elseif x:match("^%-%-?%d") or x:match("^%+%d+$") then v=x:sub(2)
    elseif x:sub(1,1)=="-" and #x>1 then return nil
    else break end
    if not v:match("^%s*[+-]?%d+$") then o.invalid=v return o end
    -- A change of 39 spans the full range from -20 to 19.
    o.inc=math.max(-39,math.min(39,tonumber(v)))
    i=i+1 end
  o.cmd=R.subargv(a,i) return o end
return {wraps=true,accepts=function(a) return parse(a)~=nil end,
  run=function(S,a)
    local o=parse(a) if not o then vp.write(2,"nice: invalid option\n") return 125 end
    if o.invalid then vp.write(2,"nice: invalid adjustment "..R.lquote(S,o.invalid).."\n") return 125 end
    local dfs=require "dfs"
    if #o.cmd==0 then local n,e=dfs.nice(0) vp.write(1,tostring(n).."\n") return 0 end
    if not R.resolve(S,o.cmd[1],"util") then vp.write(2,"nice: "..R.lquote(S,o.cmd[1])..": No such file or directory\n") return 127 end
    -- timeout already gave this command a private strand. Keep it as the sole waiter. A process that is this nice
    -- becomes the command, as the system's nice execs it.
    if S.timeoutcmd==a or R.isown(a) then
      local n,e=dfs.nice(o.inc)
      if not n then vp.write(2,"nice: cannot set niceness: "..tostring(e).."\n") end
      if S.timeoutcmd==a then S.timeoutcmd=o.cmd end
      if R.isown(a) then S.execreal=true end
      return R.exec(S,o.cmd,nil,"util")
    end
    local id=R.strand(S,R.worker[[local S,a=... local dfs=require "dfs" local n,e=dfs.nice(a.inc) if not n then vp.write(2,"nice: cannot set niceness: "..tostring(e).."\n") end S.becomes=true S.st=R.exec(S,a.cmd,nil,"util")]],nil,false,{inc=o.inc,cmd=o.cmd})
    return (R.waitfor(S,id)) end}
