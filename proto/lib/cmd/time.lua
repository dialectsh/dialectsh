-- SPDX-License-Identifier: MIT
-- time [-p] COMMAND [ARG]...: wall time from the monotonic clock; user/sys from getrusage deltas (process-wide, so approximate while other
-- strands run). Output on stderr like bash's/POSIX: -p gives "real 0.00", default "real\t0m0.000s". Other flags (-v, -f, -o) -> external time.
local R,NAME=...
local function parse(a) local i,p=2,false while a[i] and a[i]:sub(1,1)=="-" and a[i]~="--" do if a[i]=="-p" or a[i]=="--portability" then p=true else return nil end i=i+1 end if a[i]=="--" then i=i+1 end return p,R.subargv(a,i) end
return {accepts=function(a) return parse(a)~=nil end,
  run=function(S,a)
    local p,cmd=parse(a) if p==nil then return 125 end
    if #cmd==0 then vp.write(2,"time: missing command\n") return 125 end
    local dfs=require "dfs"
    if not R.resolve(S,cmd[1],"util") then vp.write(2,"time: cannot run "..cmd[1]..": No such file or directory\n") return 127 end
    local t0=vp.now() local u0,s0,cu0,cs0=dfs.times()
    local st=R.exec(S,cmd,nil,"util")
    local t1=vp.now() local u1,s1,cu1,cs1=dfs.times()
    local real,user,sys=t1-t0,(u1-u0)+(cu1-cu0),(s1-s0)+(cs1-cs0)
    local function f(x) if p then return string.format("%.2f",x) end return string.format("%dm%.3fs",x//60,x%60) end
    if p then vp.write(2,string.format("real %s\nuser %s\nsys %s\n",f(real),f(user),f(sys)))
    else vp.write(2,string.format("\nreal\t%s\nuser\t%s\nsys\t%s\n",f(real),f(user),f(sys))) end
    return st end}
