-- SPDX-License-Identifier: MIT
-- env: env [-i|-] [-u NAME] [-0] [NAME=VALUE]... [COMMAND [ARG]...] over R.exec: the command runs as a thread/applet or one child, no extra process for env itself.
-- Unsupported: -C/--chdir, -S/--split-string, --block-signal and friends (exact GNU behaviour needed) -> external env.
local R,NAME=...
local function parse(a)
  local o={unset={},assign={}} local i=2
  while a[i] do local x=a[i]
    if x=="--" then i=i+1 break
    elseif x=="-" or x=="-i" or x=="--ignore-environment" then o.clear=true
    elseif x=="-0" or x=="--null" then o.null=true
    elseif x=="-u" then i=i+1 if not a[i] then return nil end o.unset[#o.unset+1]=a[i]
    elseif x:match("^%-u.") then o.unset[#o.unset+1]=x:sub(3)
    elseif x:match("^%-%-unset=") then o.unset[#o.unset+1]=x:match("=(.*)$")
    elseif x=="--unset" then i=i+1 if not a[i] then return nil end o.unset[#o.unset+1]=a[i]
    elseif x:sub(1,1)=="-" and #x>1 then return nil
    else break end
    i=i+1 end
  while a[i] and a[i]:match("^[^=]*=") do local k,v=a[i]:match("^([^=]*)=(.*)$") o.assign[#o.assign+1]={k,v} i=i+1 end
  o.cmd=R.subargv(a,i) return o end
return {unsupported_status=125,accepts=function(a) return parse(a)~=nil end,
  run=function(S,a)
    local o=parse(a) if not o then vp.write(2,"env: unsupported option\n") return 125 end
    if o.null and #o.cmd>0 then vp.write(2,"env: cannot use --null (-0) with a command\n") return 125 end
    -- (a name to unset with = in it, or none: refused, as the system's unsetenv does)
    for _,u in ipairs(o.unset) do if u=="" or u:find("=",1,true) then vp.write(2,"env: cannot unset "..R.lquote(S,u)..": Invalid argument\n") return 125 end end
    local N=S
    -- the command's environment: the one the shell would pass (a function's locals as they hide or not, exported
    -- functions, what names no variable), less what -u names; the shell's variables (readonly ones too) are not its
    if o.clear or #o.unset>0 or #o.assign>0 then
      N=o.clear and R.newstate() or R.envstate(S) N.pid=S.pid N.arg0=S.arg0 N.opts=S.opts N.funcs=S.funcs
      if not o.clear then
        N.bash=S.bash
      end
      for _,u in ipairs(o.unset) do N.vars[u]=nil local f=u:match("^BASH_FUNC_(.-)%%%%$") if f and N.fenv then N.fenv[f]=nil end
        if N.envraw then for k=#N.envraw,1,-1 do if N.envraw[k]:match("^([^=]*)")==u then table.remove(N.envraw,k) end end end end end
    if #o.cmd==0 then
      local list=R.environ(N) -- the environment a command would get: exported functions too
      table.sort(list)
      for _,p in ipairs(o.assign) do
        local f=false
        for i,l in ipairs(list) do
          if l:match("^([^=]*)=")==p[1] then
            list[i]=p[1].."="..p[2] f=true
          end
        end
        if not f then
          list[#list+1]=p[1].."="..p[2]
        end
      end
      -- (what it had sorted; then its assignments in their order, a name given again where it first was)
      local out=table.concat(list,o.null and "\0" or "\n")..((#list>0) and (o.null and "\0" or "\n") or "")
      if #out>0 then
        local ok,e=vp.write(1,out)
        if not ok then
          vp.write(2,"env: write error: "..tostring(e or "Bad file descriptor").."\n")
          return 125
        end
      end
      return 0
    end
    -- (the command is found with the PATH it is given, env PATH=/usr/sbin cmd, as the system's env execs it)
    for _,p in ipairs(o.assign) do if p[1]=="PATH" then N.vars.PATH={v=p[2],x=true} end end
    -- a utility only: env never runs a shell builtin or function (`env set -e` must not change the shell)
    -- (looked for as the calling shell would, bash's on PATH, also when -i leaves a state of no shell's)
    -- (with no PATH, execvp's own, /bin:/usr/bin: for the search only, the command's environment has none)
    -- (a PATH the shell does not export is not the one it is given: it is looked for as with none)
    local ob,op=N.bash,N.vars.PATH N.bash=S.bash if not op or not op.x then N.vars.PATH={v="/bin:/usr/bin"} end
    local found,fp=R.resolve(N,o.cmd[1],"util") N.bash=ob
    -- (a file found that the system would not run: as none found, the reason told below)
    if found=="external" and type(fp)=="string" and not vp.access(fp,"x") then found=nil end
    -- (told in env's own locale, the caller's)
    -- (one found that will not run, a directory or a file not executable, is the system's EACCES, 126; a path through a
    -- file that is no directory ENOTDIR, 126)
    if not found then local c,why,st=o.cmd[1],"No such file or directory",127
      if c:find("/",1,true) then
        if vp.stat(c) then
          why,st="Permission denied",126
        else
          local q=c:sub(1,1)=="/" and "" or "."
          for x in c:gmatch("[^/]+") do
            q=q.."/"..x
            local t=vp.stat(q)
            if not t then
              break
            end
            if t.type~="d" then
              why,st="Not a directory",126
              break
            end
          end
        end
    else
      for d in ((N.vars.PATH and N.vars.PATH.v or "").. ":"):gmatch("([^:]*):") do
        if vp.stat((d=="" and "." or d).."/"..c) then
          why,st="Permission denied",126
          break
        end
      end
    end
      N.vars.PATH=op
      vp.write(2,"env: "..R.lquote(S,c)..": "..why.."\n") return st end
    N.vars.PATH=op if not op or not op.x then N.vars.PATH={v="/bin:/usr/bin"} end
    local as={} for _,p in ipairs(o.assign) do as[#as+1]={p[1],p[2]} end
    local xt=N.opts.xtrace N.opts.xtrace=nil -- the shell traced the env command; the command it runs is not traced again
    -- a process of its own (R.utilproc): env becomes the command, as the system's env execs it
    if R.utilproc then N.execreal=true end
    -- (the command's $_ is what env was run by, as the shell gave env; one it sets or unsets is the command's)
    local ocp,onu=N.cmdpath,N.nounder
    if N~=S then
      local u=S.cmdpath
      for _,p in ipairs(o.assign) do
        if p[1]=="_" then
          u=p[2]
        end
      end
      for _,x in ipairs(o.unset) do
        if x=="_" then
          u=false
        end
      end N.cmdpath=u or nil N.nounder=u==false or nil
    end
    if S.timeoutcmd==a then N.timeoutcmd=o.cmd end
    local ok,r=pcall(R.exec,N,o.cmd,#as>0 and as or nil,"util") N.opts.xtrace=xt N.vars.PATH=op N.cmdpath,N.nounder=ocp,onu N.execreal=nil
    if not ok then
      error(r,0)
    end
    return r
  end}
