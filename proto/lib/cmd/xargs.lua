-- SPDX-License-Identifier: MIT
-- xargs [-0] [-E EOF] [--process-slot-var=NAME] [-d DELIM] [-n N] [-L N] [-I REPL] [-P N] [-r] [-t] [-s SIZE] [-a FILE] [COMMAND [INITIAL-ARGS]...]
-- Streams stdin (so `yes | xargs -n1 cmd | head` terminates), runs each batch through R.exec (thread or one child; -P N runs batches
-- concurrently as strands). Commands see EOF on stdin unless -a names a file other than "-".
-- Exit status as GNU: 123 any status 1-254, 124 status 255, 125 killed by a
-- signal; a command that cannot be found or run (127/126) is told when it first would run. -L N (-l[N], --max-lines) takes N
-- non-blank input lines a command, a line ending in a blank going on to the next; the last of -L and -n wins (GNU). Not
-- supported (-> external xargs): -L with -0 or -d, -p, -o (-e[EOF] and -i[REPL], the deprecated forms, are accepted). Blanks are space, tab and newline only (GNU).
-- Gaps: default size limit is 131072 bytes of arguments, not GNU's computed one.
local R,NAME=...
local dfs=require "dfs"
local worker=R.worker[[
  local S,a=...
  S.quietsig=true S.wsig=nil
  S.st=R.exec(S,a.argv,a.assigns,"util")
  if S.wsig and S.wsig>0 and S.st==128+S.wsig then vp.died(S.wsig) end
]]
-- -d's argument: one character or a backslash escape (\n \t \xHH \0NNN \NNN ...), as GNU xargs
local ESC={n="\n",t="\t",r="\r",a="\a",b="\b",f="\f",v="\v",["\\"]="\\"}
local function delimiter(d)
  if #d==1 then return d end
  if d:sub(1,1)~="\\" then return nil end
  if #d==2 and ESC[d:sub(2)] then return ESC[d:sub(2)] end
  local h=d:match("^\\x(%x%x?)$") if h then return string.char(tonumber(h,16)) end
  local oc=d:match("^\\([0-7][0-7]?[0-7]?[0-7]?)$")
  if oc and tonumber(oc,8)<256 then return string.char(tonumber(oc,8)) end
end
-- a numeric option's value, or a usage error as GNU xargs words it
local function count(o,v,flag)
  local n=v and v:match("^%s*%d+$") and tonumber(v)
  if not n then o.usage='invalid number "'..tostring(v)..'" for -'..flag..' option' return nil end
  if n<1 and flag~="P" then o.usage="value "..n.." for -"..flag.." option should be >= 1" return nil end
  return n
end
local function parse(a)
  local o={n=nil,P=1,limit=131072} local i=2
  local function val() i=i+1 return a[i] end
  while a[i] do local x=a[i]
    if x=="--" then i=i+1 break
    elseif x=="-0" or x=="--null" then o.delim="\0"
    elseif x=="-E" or x:match("^%-E.") or x:match("^%-%-eof=") then
      o.eof=x:match("^%-E(.+)$") or x:match("^%-%-eof=(.*)$") or val()
      if not o.eof then return nil end
    elseif x:match("^%-e") then o.eof=x:sub(3)
    elseif x=="--process-slot-var" or x:match("^%-%-process%-slot%-var=") then
      o.slot=x:match("=(.*)$") or val()
      if not o.slot or not o.slot:match("^[%a_][%w_]*$") then return nil end
    elseif x=="-r" or x=="--no-run-if-empty" then o.r=true
    elseif x=="-t" or x=="--verbose" then o.t=true
    elseif x=="-x" or x=="--exit" then o.x=true
    elseif x=="-d" or x:match("^%-%-delimiter") or x:match("^%-d.") then
      local d=x=="-d" and val() or x:match("^%-%-delimiter=(.*)$") or x:match("^%-d(.+)$") if x=="--delimiter" then d=val() end
      if not d then return nil end
      o.delim=delimiter(d)
      if not o.delim then o.usage="invalid input delimiter "..d..": give one character or a backslash escape" o.badd=true return o end
    elseif x=="-n" or x:match("^%-n.") or x:match("^%-%-max%-args") then
      local v=x=="-n" and val() or x:match("^%-n(.+)$") or x:match("=(.*)$") or (x=="--max-args" and val()) o.n=count(o,v,"n")
      if not o.n then return o end
      if o.I then o.n=nil end
      if o.L then o.L=nil o.warn="--max-lines" end
    elseif x=="-L" or x:match("^%-L.") or x:match("^%-l%d*$") or x:match("^%-%-max%-lines") then
      local v=x=="-L" and val() or x:match("^%-[Ll](.+)$") or x:match("=(.*)$") or "1" o.L=count(o,v,"L")
      if not o.L then return o end
      if o.n then o.n=nil o.warn="--max-args/-n" end
    elseif x=="-P" or x:match("^%-P.") or x:match("^%-%-max%-procs") then
      local v=x=="-P" and val() or x:match("^%-P(.+)$") or x:match("=(.*)$") or (x=="--max-procs" and val()) o.P=count(o,v,"P")
      if not o.P then return o end
      if o.P==0 then
        o.P=64
      end
    elseif x=="-s" or x:match("^%-s%d") or x:match("^%-%-max%-chars") then
      local v=x=="-s" and val() or x:match("^%-s(%d+)$") or x:match("=(.*)$") or (x=="--max-chars" and val()) o.limit=tonumber(v)
      if not o.limit then
        return nil
      end
    elseif x=="-I" or x:match("^%-I.") or x:match("^%-%-replace") then
      o.I=(x=="-I" and val()) or x:match("^%-I(.+)$") or x:match("^%-%-replace=(.*)$") or (x=="--replace" and "{}") if not o.I or o.I=="" then return nil end
      if o.n then o.n=nil o.warnn=true end
    elseif x=="-i" or x:match("^%-i.") then o.I=#x>2 and x:sub(3) or "{}" if o.n then o.n=nil o.warnn=true end
    elseif x=="-a" or x:match("^%-%-arg%-file") then o.file=x=="-a" and val() or x:match("=(.*)$") or val() if not o.file then return nil end
    elseif x:sub(1,1)=="-" and #x>1 then return nil
    else break end
    i=i+1 end
  if o.L and (o.delim or o.I) then return nil end
  o.cmd=R.subargv(a,i) if #o.cmd==0 then o.cmd[1]="echo" if o.cmd.ins then o.cmd.ins[1]=false end end
  return o end
local BL={[" "]=1,["\t"]=1,["\n"]=1}
local QERR=" quote (quotes group words here; -0 or -d reads them as plain characters)\n"
return {accepts=function(a) return parse(a)~=nil end,
  run=function(S,a)
    local o=parse(a) if not o then vp.write(2,"xargs: unsupported option\n") return 125 end
    if o.usage then
      vp.write(2,"xargs: "..o.usage.."\n"..(o.badd and "" or "Try 'xargs --help' for more information.\n")) return 1
    end
    if o.warnn then vp.write(2,"xargs: warning: -I replaces one input line at a time, so the earlier -n is dropped\n") end
    if o.warn then vp.write(2,"xargs: warning: -L and -n are mutually exclusive, the earlier "..o.warn.." is dropped\n") end
    -- Keep the argument stream on an internal descriptor. Restore the caller's stdin even on a failed launch.
    if o.file=="-" then o.file=nil end
    local fd,e
    if o.file then fd,e=vp.open(o.file,"r") else fd,e=vp.save(0) end
    if not fd then
      vp.write(2,"xargs: "..(o.file and "Cannot open input file "..R.lquote(S,o.file) or "stdin")..": "..tostring(e).."\n")
      return 1
    end
    local input <close> = setmetatable({},{__close=function()
      if not o.file then vp.dup2(fd,0) end
      vp.close(fd) end})
    if not o.file then
      local r,w=vp.pipe()
      if not r then vp.write(2,"xargs: pipe: "..tostring(w).."\n") return 1 end
      vp.close(w)
      local ok,err=vp.dup2(r,0) vp.close(r)
      if not ok then vp.write(2,"xargs: stdin: "..tostring(err).."\n") return 1 end end
    local status,stop=0,false
    local running,slots={},{}
    -- one command's end, as GNU: 255 and a signal stop xargs (124, 125), any other failure makes the status 123
    local function ended(st,sig,cmd)
      if st==255 then status=124 stop=true vp.write(2,"xargs: "..cmd..": exited with status 255; aborting\n")
      elseif sig then status=125 stop=true vp.write(2,"xargs: "..cmd..": terminated by signal "..sig.."\n")
      elseif st~=0 and status==0 then status=123 end end
    local function reap(block)
      while true do
        for k=#running,1,-1 do local st,_,sig=vp.wait(running[k].id,true)
          if st then
            slots[table.remove(running,k).slot]=nil
            ended(st,sig,o.cmd[1]) end end
        if not block or #running<o.P then return end vp.sleep(0.002) end end
    local nruns=0
    -- the command is looked for when it first runs, so -r with no input never needs it (as GNU xargs)
    local found=false
    local function run(argv)
      if stop then return end
      if not found then local kind,impl=R.resolve(S,o.cmd[1],"util")
        if not kind then vp.write(2,"xargs: failed to run command "..R.lquote(S,o.cmd[1])..": No such file or directory\n") status=127 stop=true return end
        local st=kind=="external" and type(impl)=="string" and dfs.stat(impl)
        if st and (st.type=="d" or not vp.access(impl,"x")) then
          vp.write(2,"xargs: failed to run command "..R.lquote(S,o.cmd[1])..": Permission denied\n") status=126 stop=true
          return
        end
        found=true end
      if o.t then local q={} for i,w in ipairs(argv) do q[i]=w end vp.write(2,table.concat(q," ").."\n") end
      nruns=nruns+1
      if o.P<=1 then
        S.wsig=nil
        local oq=S.quietsig S.quietsig=true
        local ok,st=pcall(R.exec,S,argv,o.slot and {{o.slot,"0"}},"util") S.quietsig=oq
        if not ok then
          error(st,0)
        end
        local sg=S.wsig
        ended(st,sg and sg>0 and st==128+sg and sg or nil,argv[1]) return end
      reap(true) if stop then return end
      local slot=0
      while slots[slot] do slot=slot+1 end
      slots[slot]=true
      local args={argv=argv,assigns=o.slot and {{o.slot,tostring(slot)}}}
      running[#running+1]={id=R.strand(S,worker,nil,false,args),slot=slot}
    end
    local base=0 for _,w in ipairs(o.cmd) do base=base+#w+1 end
    if base>o.limit then
      vp.write(2,"xargs: command cannot fit within the argument list size limit\n")
      return 1
    end
    local batch,size={},base
    local function flush()
      if #batch==0 then return end
      local argv=R.subargv(o.cmd,1) table.move(batch,1,#batch,#argv+1,argv)
      if argv.ins then for i=#o.cmd+1,#argv do argv.ins[i]=true end end
      batch={} size=base run(argv) end
    local finished=false
    local function item(tok)
      if not o.delim and o.eof~="" and tok==o.eof then
        finished=true
        return
      end
      if tok:find("\0",1,true) then
        vp.write(2,"xargs: NUL byte in argument (use -0 for NUL-delimited input)\n")
        status=1 stop=true return end
      if o.I then local argv=R.subargv(o.cmd,1) local bytes=0
        for k,w in ipairs(o.cmd) do local n
          argv[k],n=w:gsub(o.I:gsub("%p","%%%0"),(tok:gsub("%%","%%%%")))
          bytes=bytes+#argv[k]+1
          if argv.ins and n>0 then argv.ins[k]=true end end
        if bytes>o.limit then vp.write(2,"xargs: argument list too long\n") status=1 stop=true return end
        run(argv) return end
      if o.n and #batch>=o.n then flush() end
      -- (-x: a batch of -n arguments that does not fit is an error, not two commands)
      if #batch>0 and size+#tok+1>o.limit then if o.x and o.n then vp.write(2,"xargs: argument list too long\n") status=1 stop=true return end flush() end
      -- an argument that fits in no command line ends xargs, as GNU's does (it ran what came before)
      if base+#tok+1>o.limit then
        vp.write(2,base>o.limit and "xargs: one argument alone is longer than the command line limit\n" or "xargs: argument line too long\n") status=1 stop=true
        return
      end
      batch[#batch+1]=tok size=size+#tok+1
      if o.n and #batch>=o.n then flush() end end
    -- tokenizer state across chunks
    local cur,inq,esc=nil,nil,false
    -- With -I, skip leading blanks and keep everything up to an unescaped newline.
    local special=o.I and "[\n'\"\\]" or "[ \t\n'\"\\]"
    local any=false
    -- -L: lines with an argument so far (lhad: the current one), and the last byte of the previous chunk
    local nl,lhad,lastc=0,false,""
    local function eol(chunk,e)
      local pc=e>1 and chunk:sub(e-1,e-1) or lastc
      if lhad and pc~=" " and pc~="\t" then nl=nl+1 lhad=false if nl>=o.L then nl=0 flush() end end end
    local function feed(chunk,eof)
      if o.delim then
        local pos=1 local d=o.delim
        while true do local e=chunk:find(d,pos,true) if not e then cur=(cur or "")..chunk:sub(pos) break end
          item((cur or "")..chunk:sub(pos,e-1)) any=true cur=nil pos=e+1 if stop then return end end
        if eof and cur and cur~="" then item(cur) any=true cur=nil end return end
      local i,n=1,#chunk
      while i<=n do
        if esc then cur=(cur or "")..chunk:sub(i,i) esc=false i=i+1
        elseif inq then local e=chunk:find("[\\"..inq.."\n]",i)
          if not e then cur=cur..chunk:sub(i) i=n+1
          else cur=cur..chunk:sub(i,e-1) local c=chunk:sub(e,e)
            if c==inq then
              inq=nil i=e+1
            elseif c=="\n" then
              vp.write(2,"xargs: unmatched "..(inq=="'" and "single" or "double")..QERR) flush() stop=true status=1
              return
            else
              cur=cur..c i=e+1
            end
          end
        else
          if o.I and not cur then i=chunk:find("[^ \t]",i) if not i then return end end
          local e=chunk:find(special,i)
          if not e then cur=(cur or "")..chunk:sub(i) i=n+1
          else if e>i then cur=(cur or "")..chunk:sub(i,e-1) end local c=chunk:sub(e,e)
            if BL[c] then if cur then item(cur) any=true cur=nil lhad=true if stop or finished then return end end
              if o.L and c=="\n" then eol(chunk,e) end
            elseif c=="\\" then esc=true cur=cur or "" else inq=c cur=cur or "" end
            i=e+1 end end end
      lastc=chunk:sub(-1)
      if eof then if inq then vp.write(2,"xargs: unmatched "..(inq=="'" and "single" or "double")..QERR) flush() stop=true status=1 return end
        if cur then item(cur) any=true cur=nil end end end
    while not stop and not finished do
      local d,e=vp.read(fd,65536) if not d then vp.write(2,"xargs: read error: "..tostring(e).."\n") status=1 break end
      if d=="" then feed("",true) break end
      feed(d,false) end
    if not stop then flush() end
    if not stop and nruns==0 and not o.r and not o.I then run(R.subargv(o.cmd,1)) end
    while #running>0 do reap(false) if #running>0 then vp.sleep(0.002) end end
    return status end}
