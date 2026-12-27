-- SPDX-License-Identifier: MIT
-- env: env [-i|-] [-u NAME] [-0] [NAME=VALUE]... [COMMAND [ARG]...] over R.exec: the command runs as a thread/applet or one child, no extra process for env itself.
-- -C/--chdir, -S/--split-string (quotes, backslash escapes, ${NAME}, # comments), -v/--debug and --default-signal
-- as GNU env. Unsupported: --ignore-signal and --block-signal (the command's signal state) -> external env.
local R,NAME=...
-- GNU env -S: split a string into words
local function split(str)
  local words,w,i,n=nil,nil,1,#str
  words={}
  local function add(c) w=(w or "")..c end
  while i<=n do
    local c=str:sub(i,i)
    if c==" " or c=="\t" or c=="\n" then
      if w then words[#words+1]=w w=nil end
    elseif c=="#" and not w then
      break
    elseif c=="'" then
      local e=str:find("'",i+1,true) if not e then return nil,"no terminating quote in -S string" end
      add(str:sub(i+1,e-1)) i=e
    elseif c=="\\" or c=="\"" or c=="$" then
      local q=c=="\""
      if q then w=w or "" i=i+1 end
      repeat
        c=str:sub(i,i)
        if q and c=="\"" then break end
        if i>n then return nil,"no terminating quote in -S string" end
        if c=="\\" then
          local d=str:sub(i+1,i+1) i=i+1
          local m={t="\t",n="\n",r="\r",v="\v",f="\f",_=q and " " or nil,["\\"]="\\",["\""]="\"",["'"]="'",["$"]="$",["#"]="#"}
          if d=="_" and not q then
            if w then words[#words+1]=w w=nil end
          elseif d=="c" then
            if w then words[#words+1]=w end return words
          elseif m[d] then add(m[d])
          else return nil,"invalid backslash at end of string in -S" end
        elseif c=="$" then
          local name=str:match("^%${([%a_][%w_]*)}",i)
          if not name then return nil,"only ${VARNAME} expansion is supported, error at: "..str:sub(i) end
          add(os.getenv(name) or "") i=i+#name+2
        else add(c) end
        i=i+1
      until not q
      if not q then i=i-1 end
    else add(c) end
    i=i+1
  end
  if w then words[#words+1]=w end
  return words
end
local function parse(a)
  local o={unset={},assign={}} local i=2
  -- (a copy that -S edits, with a policy's flags for the inserted words: ev.ins, one for each word)
  local ins=a.ins and table.move(a.ins,1,#a,1,{})
  a=table.move(a,1,#a,1,{})
  a.ins=ins
  while a[i] do local x=a[i]
    local sv=x=="-S" and a[i+1] or x:match("^%-%-split%-string=(.*)$") or x:match("^%-S(.+)$")
    if x=="--split-string" then sv=a[i+1] end
    if sv then
      local w,e=split(sv) if not w then return {err=e,bare=true} end
      local skip=(x=="-S" or x=="--split-string") and 2 or 1
      -- (a word split from an inserted string was inserted)
      local given=ins and ins[i+skip-1]
      for _=1,skip do table.remove(a,i) if ins then table.remove(ins,i) end end
      for k=#w,1,-1 do table.insert(a,i,w[k]) if ins then table.insert(ins,i,given) end end
      x=a[i] if not x then break end
    end
    if x=="--" then i=i+1 break
    elseif x=="-v" or x=="--debug" then o.debug=true
    elseif x=="-C" or x=="--chdir" then i=i+1 if not a[i] then return nil end o.chdir=a[i]
    elseif x:match("^%-C.") then o.chdir=x:sub(3)
    elseif x:match("^%-%-chdir=") then o.chdir=x:match("=(.*)$")
    elseif x=="--default-signal" or x:match("^%-%-default%-signal=") then o.defsig=true
    elseif x=="-" or x=="-i" or x=="--ignore-environment" then o.clear=true
    elseif x=="-0" or x=="--null" then o.null=true
    elseif x=="-u" then i=i+1 if not a[i] then return {err="option requires an argument -- 'u'"} end o.unset[#o.unset+1]=a[i]
    elseif x:match("^%-u.") then o.unset[#o.unset+1]=x:sub(3)
    elseif x:match("^%-%-unset=") then o.unset[#o.unset+1]=x:match("=(.*)$")
    elseif x=="--unset" then i=i+1 if not a[i] then return nil end o.unset[#o.unset+1]=a[i]
    elseif x:match("^%-[i0v]+[^i0v-]") then
      -- (a cluster of flags: GNU's error for the first letter env has not, as getopt reads it)
      local bad=x:match("^%-[i0v]+([^i0v])")
      if not bad:match("[uCS]") then return {err="invalid option -- '"..bad.."'"} end
      return nil
    elseif x:sub(1,1)=="-" and #x>1 then return nil
    else break end
    i=i+1 end
  while a[i] and a[i]:match("^[^=]*=") do local k,v=a[i]:match("^([^=]*)=(.*)$") o.assign[#o.assign+1]={k,v} i=i+1 end
  o.cmd=R.subargv(a,i) return o end
return {wraps=true,unsupported_status=125,accepts=function(a) return parse(a)~=nil end,
  run=function(S,a)
    local o,perr=parse(a)
    if not o then vp.write(2,"env: "..(perr or "unsupported option").."\n") return 125 end
    if o.err then vp.write(2,"env: "..o.err.."\n"..(o.bare and "" or "Try 'env --help' for more information.\n")) return 125 end
    if o.chdir and #o.cmd==0 then
      vp.write(2,"env: must specify command with --chdir (-C)\nTry 'env --help' for more information.\n") return 125
    end
    if o.debug and #o.cmd>0 then
      local t={"executing: "..o.cmd[1].."\n"}
      for k,v in ipairs(o.cmd) do t[#t+1]="   arg["..(k-1).."]= '"..v.."'\n" end
      vp.write(2,table.concat(t))
    end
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
    local why,st=R.cannotrun(N,o.cmd[1]) N.bash=ob
    -- (told in env's own locale, the caller's)
    if why then
      N.vars.PATH=op
      vp.write(2,"env: "..R.lquote(S,o.cmd[1])..": "..why.."\n")
      return st
    end
    N.vars.PATH=op if not op or not op.x then N.vars.PATH={v="/bin:/usr/bin"} end
    local as={} for _,p in ipairs(o.assign) do as[#as+1]={p[1],p[2]} end
    local xt=N.opts.xtrace N.opts.xtrace=nil -- the shell traced the env command; the command it runs is not traced again
    -- a process that is this env: it becomes the command, as the system's env execs it
    if R.isown(a) then N.execreal=true end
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
    local back
    if o.chdir then
      back=vp.getcwd()
      local okc,ce=vp.chdir(o.chdir)
      if not okc then
        N.opts.xtrace=xt N.vars.PATH=op N.cmdpath,N.nounder=ocp,onu N.execreal=nil
        vp.write(2,"env: cannot change directory to "..R.lquote(S,o.chdir)..": "..tostring(ce).."\n") return 125
      end
    end
    local ok,r=pcall(R.exec,N,o.cmd,#as>0 and as or nil,"util") N.opts.xtrace=xt
    if back then vp.chdir(back) end N.vars.PATH=op N.cmdpath,N.nounder=ocp,onu N.execreal=nil
    if not ok then
      error(r,0)
    end
    return r
  end}
