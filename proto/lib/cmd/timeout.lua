-- SPDX-License-Identifier: MIT
-- timeout [-s SIGNAL] [-k DURATION] [-v] [--foreground] [--preserve-status] DURATION COMMAND [ARG]...
-- The command runs as a strand (thread) or its own child; this strand polls it and sends the signal after the delay (vp.kill),
-- so a timeout costs no extra process. Cancelling timeout cancels the command (foreground subtree). The signal also goes to
-- the processes the command's processes started, as GNU timeout's to its process group (not with --foreground)
local R,NAME=...
local SIG={HUP=1,INT=2,QUIT=3,ILL=4,TRAP=5,ABRT=6,BUS=7,FPE=8,KILL=9,USR1=10,SEGV=11,USR2=12,PIPE=13,ALRM=14,TERM=15,CHLD=17,CONT=18,STOP=19,TSTP=20}
local function dur(s)
  if s==nil then
    return nil
  end
  local n,u=s:match("^(%d*%.?%d*)([smhd]?)$")
  if not n or n=="" or n=="." then
    return nil
  end n=tonumber(n)
  local m={[""]=1,s=1,m=60,h=3600,d=86400}
  return n*m[u]
end
local function signum(s)
  if s:match("^%d+$") then
    local n=tonumber(s)
    if n>=0 and n<=64 then
      return n
    end
    return nil
  end
  return SIG[s:upper():gsub("^SIG","")]
end
local function parse(a)
  local o={sig=15} local i=2
  local function val(x,short,long)
    if x==short then
      i=i+1
      return a[i]
    elseif x:sub(1,#short)==short and x:sub(1,2)~="--" then
      return x:sub(#short+1)
    elseif long and x:sub(1,#long+1)==long.."=" then
      return x:sub(#long+2)
    elseif long and x==long then
      i=i+1
      return a[i]
    end
  end
  while a[i] do local x=a[i]
    if x=="--" then i=i+1 break
    elseif x=="-v" or x=="--verbose" then o.v=true elseif x=="--foreground" then o.fg=true elseif x=="--preserve-status" then o.pres=true
  elseif x:sub(1,2)=="-s" or x:sub(1,8)=="--signal" then
    local v=val(x,"-s","--signal")
    if not v then
      return nil
    end o.sig=signum(v)
    if not o.sig then
      return nil,"'"..v.."': invalid signal"
    end
  elseif x:sub(1,2)=="-k" or x:sub(1,12)=="--kill-after" then
    local v=val(x,"-k","--kill-after") o.kill=dur(v)
    if not o.kill then
      return nil,"invalid time interval"
    end
    elseif x:sub(1,1)=="-" and #x>1 and not x:match("^%-%d") then return nil
    else break end
    i=i+1 end
  o.dur=dur(a[i]) if a[i]==nil then return o end
  if not o.dur then o.err="invalid time interval '"..a[i].."'" return o end
  o.cmd=R.subargv(a,i+1) return o end
return {wraps=true,accepts=function(a) local o,why=parse(a) return o~=nil or why~=nil end,
  run=function(S,a)
    local o,why=parse(a)
    if not o or not o.cmd or #o.cmd==0 then
      if o==nil and why then
        vp.write(2,"timeout: "..why.."\nTry 'timeout --help' for more information.\n")
      elseif o and o.err then
        vp.write(2,"timeout: "..o.err.."\nTry 'timeout --help' for more information.\n")
      else
        vp.write(2,"Try 'timeout --help' for more information.\n")
      end
      return 125
    end
    local kind=R.resolve(S,o.cmd[1],"util")
    if not kind then vp.write(2,"timeout: failed to run command "..R.lquote(S,o.cmd[1])..": No such file or directory\n") return 127 end
    -- a path to a file that cannot be run, in GNU's words (status 126)
    if o.cmd[1]:find("/",1,true) and vp.access(o.cmd[1],"f") and not vp.access(o.cmd[1],"x") then
      vp.write(2,"timeout: failed to run command "..R.lquote(S,o.cmd[1])..": Permission denied\n") return 126
    end
    -- Only env and nice forward the marked argument list in this private worker.
    -- It waits for the final command to report its status after the signal.
    local name=o.cmd[1]
    local forward=o.pres and kind=="lua" and (name=="env" or name=="nice")
    local preserve=forward or o.pres and (kind=="external" or kind=="lua" and (name=="sh" or name=="bash"))
    local worker=R.worker[[local S,o=... if o.forward then S.timeoutcmd=o.cmd end if o.away then vp.plain(false,true) end S.becomes=vp.now() S.st=R.exec(S,o.cmd,nil,"util")]]
    local scope,old=vp.scope()
    local okl,id=pcall(R.strand,S,worker,nil,false,{cmd=o.cmd,forward=forward,away=not o.fg}) vp.scope(old) if not okl then error(id,0) end
    local t0=vp.now() local deadline=o.dur>0 and t0+o.dur or nil
    local timedout,killed,st=false,false,nil
    local step=0.001
    while true do
      if not st then
        st=vp.wait(id,true)
      end
      if st and (not timedout or vp.scopelive(scope)==0) then
        break
      end -- after a signal, its processes may still be cleaning up
      local now=vp.now()
      if deadline and not timedout and now>=deadline then
        timedout=true
        if o.v then
          vp.write(2,"timeout: sending signal "..(o.signame or (function()
            for k,v in pairs(SIG) do
              if v==o.sig then
                return k
              end
            end return tostring(o.sig)
          end)()).." to command '"..o.cmd[1].."'\n")
        end
        if preserve then
          vp.scopekill(scope,o.sig,not o.fg,id)
        elseif o.fg then vp.kill(id,o.sig) else vp.scopekill(scope,o.sig,true) end
        if o.kill and o.kill>0 then deadline=now+o.kill end if not o.kill then deadline=nil end
      elseif timedout and deadline and not killed and now>=deadline then
        killed=true if o.v then vp.write(2,"timeout: sending signal KILL to command '"..o.cmd[1].."'\n") end vp.scopekill(scope,9,not o.fg) deadline=nil end
      vp.sleep(step) if step<0.02 then step=step*1.5 end
    end
    if timedout and not o.pres then return (killed or o.sig==9) and 137 or 124 end
    -- --preserve-status after KILL: the command's processes outlived the first signal (the strand that stands for it
    -- may have ended of it already) and died of KILL, as GNU's child does
    if killed then return 137 end
    return st end}
