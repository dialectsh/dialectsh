-- grep: adds -P (PCRE2) to the toybox grep; without -P the toybox applet runs as before (same children count).
-- With -P: -e -f -i -v -c -l -L -n -H -h -o -w -x -q -s -m -A -B -C -r -R -a -I -Z --include --exclude --exclude-dir --binary-files --label.
-- Other unsupported -P options go to the external grep. SPDX-License-Identifier: MIT
local R,NAME=...
local pcre=require "pcre"
local dfs=require "dfs"
local M={}
local options=R.pure("grep_options")
local SUPPORTED_FLAG={H=1,h=1,i=1,y=1,c=1,L=1,l=1,n=1,o=1,v=1,w=1,x=1,q=1,s=1,a=1,I=1,P=1,r=1,R=1,Z=1,z=1}
local LONGF={["ignore-case"]="i",["no-ignore-case"]="noi",["invert-match"]="v",["count"]="c",["files-with-matches"]="l",["files-without-match"]="L",["line-number"]="n",["with-filename"]="H",["no-filename"]="h",["only-matching"]="o",["word-regexp"]="w",["line-regexp"]="x",["quiet"]="q",["silent"]="q",["no-messages"]="s",["recursive"]="r",["dereference-recursive"]="R",["perl-regexp"]="P",["text"]="a",["null"]="Z",["line-buffered"]="lb"}
local LONGV={regexp="e",file="f",["max-count"]="m",["after-context"]="A",["before-context"]="B",context="C",include="inc",exclude="exc",["exclude-dir"]="excd",["binary-files"]="bf",
  label="label"}
-- returns o | nil (not for us: no -P) | false and the word refused (-P with something we cannot do; the word for
-- the host-fallback gate, lib/rt/fallback.lua, when there is one)
function M.parse(a)
  local o={group="--",pos={},inc={},exc={},excd={},pats={},pf={}} local i=2 local sawP=false
  local function val(k,v,w)
    if k=="e" then o.pats[#o.pats+1]=v elseif k=="f" then o.pf[#o.pf+1]=v
    elseif k=="m" then o.max=tonumber(v) if not o.max then o.err=o.err or "invalid max count" end
    -- (a context length is a whole number, one too large is the largest: .5 or 1e3 is GNU's error, status 2)
    elseif k=="A" or k=="B" or k=="C" then local n=type(v)=="string" and v:match("^%s*%+?(%d+)$")
      o[k]=n and (math.tointeger(tonumber(n)) or math.maxinteger)
      if not o[k] then o.err=o.err or tostring(v)..": invalid context length argument" end
    elseif k=="label" then o.label=v
    elseif k=="inc" then o.inc[#o.inc+1]=v elseif k=="exc" then o.exc[#o.exc+1]=v elseif k=="excd" then o.excd[#o.excd+1]=v
    elseif k=="bf" then if v=="text" then o.a=true elseif v=="without-match" then o.I=true elseif v~="binary" then o.bad=o.bad or w end end end
  while a[i] do local x=a[i]
    if x=="--" then for j=i+1,#a do o.pos[#o.pos+1]=a[j] end break
    elseif x:sub(1,2)=="--" then local nm,eq,v=x:match("^%-%-([^=]+)(=?)(.*)$")
      if LONGF[nm] then if eq~="" then o.unsup=o.unsup or x end o[LONGF[nm]]=true if nm=="perl-regexp" then sawP=true end
      elseif LONGV[nm] then if eq=="" then i=i+1 v=a[i] if v==nil then return false,x end end val(LONGV[nm],v,x)
      elseif nm=="initial-tab" then o.tab=true
      elseif nm=="directories" then o.skip=v=="skip"
      elseif nm=="no-group-separator" then o.group=false
      elseif nm=="group-separator" then
        if eq=="" then i=i+1 v=a[i] end
        o.group=v
      elseif nm=="color" or nm=="colour" then o.color=v
      else o.unsup=o.unsup or x end
    elseif x:match("^%-.") then local k=2
      while k<=#x do local ch=x:sub(k,k)
        if ch:match("[efmABC]") then local v=x:sub(k+1) if v=="" then i=i+1 v=a[i] if v==nil then return false,x end end val(ch,v,x) break
        elseif ch:match("%d") then local d=x:match("^%d+",k) o.C=tonumber(d) k=k+#d-1
        elseif SUPPORTED_FLAG[ch] then o[ch]=true if ch=="P" then sawP=true end
        else o.unsup=o.unsup or x end
        k=k+1 end
    else o.pos[#o.pos+1]=x end
    i=i+1 end
  if not sawP then return nil end
  -- (a bad -m, -A, -B or -C value: GNU grep's message from ours, whatever else the call asks)
  if o.err then return o end
  if o.unsup or o.bad then return false,o.unsup or o.bad end
  if o.E or o.F or o.G then return false end
  if o.R then o.r=true end
  if o.z and (o.A or o.B or o.C) then return false,"-Pz-context" end
  if #o.pats+#o.pf>1 then o.err="the -P option only supports a single pattern" end
  if #o.pats==0 and #o.pf==0 and #o.pos==0 then return false end
  return o end
function M.accepts(a)
  local err,info
  a,err,info=options.normalize(a)
  if err or info then return true end
  local o,w=M.parse(a)
  -- no -P: toybox grep decides (GNU's \| \+ \? of a basic regex too: its engine is third_party/freebsd-regex)
  if o==nil then local f=getmetatable(R.accepts).__index(R.accepts,"grep") return f(a) end
  if not o then return false,w end
  if vp.isatty(1) and not o.err then return false end
  return true end
-- Plain grep already dispatches to an applet. The Lua -P matcher also
-- needs a foreground process when its input includes the terminal.
function M.ttyreader(a)
  local o=M.parse(a)
  if not o then return false end
  if not o.pats[1] and not o.pf[1] then table.remove(o.pos,1) end
  if #o.pos==0 then return not o.r end
  for _,file in ipairs(o.pos) do if file=="-" then return true end end
  return false
end
-- without -P only the applet reads
function M.wraps(a)
  local b=options.normalize(a)
  return not b or M.parse(b)==nil
end
local function utf8loc(S)
  local function env(k)
    local v=R.get(S,k)
    return v and v~="" and v or nil
  end
  if not env("LC_ALL") then
    local checked
    for cat in ("COLLATE MESSAGES TIME NUMERIC MONETARY PAPER NAME ADDRESS TELEPHONE MEASUREMENT IDENTIFICATION"):gmatch("%S+") do
      local name=env("LC_"..cat) or env("LANG")
      if name and name~=checked and not vp.codeset(name) then return false end
      checked=name
    end
  end
  local loc=env("LC_ALL") or env("LC_CTYPE") or env("LANG") or "C"
  return vp.codeset(loc)=="UTF-8"
end
-- (path "-": standard input, left open)
local function readall(path) local fd,err if path=="-" then fd=0 else fd,err=vp.open(path,"r") end if not fd then return nil,err end
  local function done() if fd~=0 then vp.close(fd) end end
  local t={}
  while true do
    local d,e=vp.read(fd,1<<20)
    if not d then
      done()
      return nil,e
    end
    if d=="" then
      break
    end t[#t+1]=d
  end done()
  return table.concat(t)
end
function M.run(S,a)
  local err,info,status
  a,err,info,status=options.normalize(a,R.get(S,"POSIXLY_CORRECT"),function(s) vp.write(2,"grep: "..s.."\n") end)
  if err then vp.write(2,err) return status or 2 end
  if info then vp.write(1,info) return 0 end
  local term=R.get(S,"TERM")
  if a.color=="always" or a.color=="auto" and vp.isatty(1) and term and term~="dumb" then
    local w=options.colorwarning(R.get(S,"GREP_COLOR"),R.get(S,"GREP_COLORS"))
    if w then vp.write(2,w) end
  end
  local o=M.parse(a)
  if o==nil then
    local rangeerr=R.pure("grep_ranges").check(a,S,R)
    if rangeerr then vp.write(2,"grep: "..rangeerr.."\n") return 2 end
    -- no -P: the toybox applet, in this strand's fd table
    if not getmetatable(R.accepts).__index(R.accepts,"grep")(a) then
      local p=R.which(S,"grep",true)
      if p and R.nohost(S,"grep",a) then
        return 2
      end
      if p then
        return R.exec(S,a,nil,"util",{"external",p,fallback=true})
      end
    end
    return R.exec(S,a,nil,"util",{"applet"}) end -- (authorized as the applet that runs)
  local say=function(m) vp.write(2,"grep: "..m.."\n") end
  if not o then say("unsupported option combination for -P and no external grep") return 2 end
  if o.err then say(o.err) return 2 end
  local src
  if o.pf[1] then
    local t,e=readall(o.pf[1])
    if not t then say(o.pf[1]..": "..tostring(e)) return 2 end
    if t=="" and not o.v and not o.L then return 1 end
    src=t=="" and "(?!)" or t:gsub("\n$","")
  else src=o.pats[1] or table.remove(o.pos,1) end
  if src:find("\n",1,true) then
    say("the -P option only supports a single pattern")
    return 2
  end
  if o.w then src="(?<!\\w)(?:"..src..")(?!\\w)" end if o.x then src="^(?:"..src..")$" end
  local u=utf8loc(S)
  -- Tolerate invalid UTF subjects. In UTF-8 \w, \s, \b and [[:alpha:]] know every letter and \d is 0 to 9, as GNU grep
  local re,e=pcre.compile((u and "(?aD)" or "")..src,(u and "u" or "")..((o.i or o.y) and not o.noi and "i" or ""))
  if not re then say(tostring(e)) return 2 end
  if o.max==0 and not o.L then return 1 end
  local A=o.A or o.C or 0 local B=o.B or o.C or 0
  local files=o.pos if #files==0 then files={o.r and "." or "-"} end
  local withfn=o.H if o.h then withfn=false end if withfn==nil then withfn=(#files>1) or o.r and true or false end
  if o.r and o.h==nil and o.H==nil and #files==1 then local st=files[1]~="-" and vp.stat(files[1]) withfn=st and st.type=="d" or false end
  local ob,on,osz={},0,0
  local function flush()
    if on>0 then
      local d=table.concat(ob,"",1,on) ob={} on=0 osz=0
      local ok,er,en=vp.write(1,d)
      if not ok then
        if en==32 then
          error({k="exit",n=141},0)
        end say("write error: "..tostring(er)) error({k="exit",n=2},0)
      end
    end
  end
  local function out(s)
    on=on+1 ob[on]=s osz=osz+#s
    if osz>65536 or (o.lb and s:sub(-1)=="\n") then flush() end
  end
  local function plain(_,value) return value end
  local paint,highlight=plain,plain
  if o.color=="always" or o.color=="yes" or o.color=="force" then
    paint,highlight=options.colors(R.get(S,"GREP_COLORS"),R.get(S,"GREP_COLOR"),o.v)
  end
  local sep=o.Z and "\0" or paint("se",":")
  local width=0
  local function prefix(disp,line,sc)
    local delim=paint("se",sc)
    local file=withfn and (paint("fn",disp)..(o.Z and "\0" or delim)) or ""
    local num=o.n and (paint("ln",string.format("%"..width.."d",line))..delim) or ""
    local tab=o.tab and (withfn or o.n) and "\t" or ""
    return file..num..tab
  end
  local ok,rc=pcall(function()
    local anymatch,haserr=false,false local stop=false local printed_any=false
    -- --include, --exclude and --exclude-dir globs match as fnmatch does (a [ that closes nothing is itself)
    local excd={} for _,g in ipairs(o.excd) do excd[#excd+1]=g:gsub("/+$","") end
    local function glob(gs,nm) for _,g in ipairs(gs) do if vp.fnmatch(g,nm) then return true end end return false end
    local function allowed(path) local base=path:match("[^/]*$")
      if #o.inc>0 and not glob(o.inc,base) then return false end
      return not glob(o.exc,base) end
    -- Each chunk ends at a record boundary except the last. Retained context
    -- precedes the search offset so it can be printed but never matched twice.
    local function doit(buf,disp,st,last)
      -- Once -m is reached, count all further bytes as read-ahead, even
      -- when they supply trailing context. Zero also marks a reached limit.
      if st.unread then st.unread=st.unread+#buf end
      local pos=#st.before
      if pos>0 then buf=st.before..buf end
      local binary=st.binary
      -- (-I: a file binary from its first read matches nothing; one found binary later ends there, as GNU grep)
      if binary and o.I then st.done=true if not st.late then st.count=0 end buf="" end
      -- NUL ends a line in binary mode.
      if binary then buf=buf:gsub("%z","\n") end
      local n=#buf local count=st.count
      local lcur,loff=st.lines+1,0 local function lineno(off) if off>loff then lcur=lcur+pcre.countnl(buf,loff,off) loff=off end return lcur end
      local quiet=o.c or o.l or o.L or o.q
      local printed_upto,after=0,st.after local ctx=(o.A or o.B or o.C) and not quiet and not binary and not o.o
      local function eol(p) local e=buf:find("\n",p+1,true) return e and e-1 or n end
      local function lead(ls,sc)
        return prefix(disp,o.n and lineno(ls),sc)
      end
      local function pctx(p,t,left)
        while p<t and left>0 do
          local le=eol(p) out(lead(p,"-")) out(highlight(re,buf:sub(p+1,le),true)) out("\n")
          p=math.min(n,le+1) left=left-1
        end
        return p,left
      end
      local filehas=st.has
      while pos<n and not stop and not st.unread do
        local batch=o.max and math.max(1,math.min(1024,math.ceil(o.max-count))) or 1024
        local m,np=re:lines(buf,pos,o.v,batch) pos=np
        for k=1,#m,2 do local ls,le=m[k],m[k+1] count=count+1
          if o.q then stop=true anymatch=true st.done=true return end
          if o.l then break end
          if not quiet then
            if binary then flush() vp.write(2,"grep: "..disp..": binary file matches\n") anymatch=true st.done=true return count end
            if ctx then
              printed_upto,after=pctx(printed_upto,ls,after)
              local ws=math.max(pcre.back(buf,ls,B),printed_upto)
              if printed_any and (not filehas or st.gap or ws>printed_upto) and o.group then out(paint("se",o.group).."\n") end
              st.gap=false
              pctx(ws,ls,B)
            end
            if o.o then local line=buf:sub(ls+1,le) local init=1
              while not o.v and init<=#line do
                local s,e2=re:find(line,init)
                if not s then
                  if e2 then error(e2,0) end
                  break
                end
                if e2<s then
                  init=s+1
                else
                  out(lead(ls,":")) out(paint("ms",line:sub(s,e2))) out("\n") init=e2+1
                end
              end
            else out(lead(ls,":")) out(highlight(re,buf:sub(ls+1,le),false)) out("\n") end
            printed_any=true filehas=true
            if ctx then printed_upto=math.min(n,le+1) after=A end end
          if o.max and count>=o.max then
            st.unread=math.max(0,n-le-1)
            break
          end
        end
        if o.l and count>0 then break end end
      local keep=n
      if ctx then
        printed_upto,st.after=pctx(printed_upto,n,after)
        if not last and not st.unread then
          -- Dropping unprinted lines separates the next group, even if
          -- its preceding context starts at the next buffer's first byte.
          keep=math.max(printed_upto,pcre.back(buf,n,B))
          st.gap=st.gap or keep>printed_upto
        end
        st.before=buf:sub(keep+1)
      end
      st.count=count st.lines=st.lines+pcre.countnl(buf,0,keep) st.has=filehas
      if (o.l and count>0) or (st.unread and st.after==0) then st.done=true end
      if not last and not st.done then return end
      if count>0 then anymatch=true end
      if o.c and not o.l and not o.L then out((withfn and (paint("fn",disp)..sep) or "")..count.."\n") end
      if o.l and count>0 then out(paint("fn",disp)..(o.Z and "\0" or "\n")) end
      if o.L and count==0 then out(paint("fn",disp)..(o.Z and "\0" or "\n")) end
    end
    local dest
    if not (o.q or o.c or o.l or o.L or o.max==1) then dest=dfs.fstat(1) end
    local function stream(fd,disp)
      if o.tab then
        local stat=dfs.fstat(fd)
        width=#tostring(stat and stat.type=="f" and stat.size or math.maxinteger)
      end
      if dest and dest.type=="f" then
        local src=dfs.fstat(fd)
        if src and src.dev==dest.dev and src.ino==dest.ino then
          haserr=true
          if not o.s then say(disp..": input file is also the output") end
          return
        end
      end
      if o.z then
        local chunks={}
        while true do
          local d,e=vp.read(fd,98304)
          if not d then haserr=true if not o.s then say(disp..": "..tostring(e)) end return end
          if d=="" then break end
          chunks[#chunks+1]=d
        end
        local data=table.concat(chunks)
        local pos,count,line=1,0,0
        while pos<=#data do
          local last=data:find("\0",pos,true) or (#data+1)
          local record=data:sub(pos,last-1)
          line=line+1
          local at,why=re:find(record)
          if why and not at then error(why,0) end
          local hit=at~=nil
          if o.v then hit=not hit end
          if hit then
            count=count+1 anymatch=true
            if o.q then stop=true return end
            if not (o.c or o.l or o.L) then
              local head=prefix(disp,line,":")
              if o.o then
                local init=1
                while init<=#record do
                  local first,finish=re:find(record,init)
                  if finish and not first then error(finish,0) end
                  if not first then break end
                  if finish>=first then out(head..paint("ms",record:sub(first,finish)).."\0") end
                  init=math.max(first,finish)+1
                end
              else out(head..highlight(re,record,false).."\0") end
            end
            if o.l or (o.max and count>=o.max) then break end
          end
          pos=last+1
        end
        if o.c then out((withfn and (paint("fn",disp)..sep) or "")..count.."\n") end
        if (o.l and count>0) or (o.L and count==0) then out(paint("fn",disp)..(o.Z and "\0" or "\n")) end
        return
      end
      local st={count=0,lines=0,has=false,before="",after=0}
      local carry={}
      while not st.done and not stop do
        -- (the first read is 96 KiB, as GNU grep's first buffer, which decides whether the whole file is binary)
        local d,e=vp.read(fd,st.binary==nil and 98304 or nil)
        if not d then haserr=true if not o.s then say(disp..": "..tostring(e)) end end
        if not d or d=="" then doit(table.concat(carry),disp,st,true) break end
        -- (a NUL makes the file binary from the read it is in on, the first or a later one, as GNU grep: the lines
        -- before it are shown, a later match only told)
        if not o.a and not st.binary and d:find("\0",1,true) then st.late=st.binary==false st.binary=true
        elseif st.binary==nil then st.binary=false end
        local lastnl=pcre.lastnl(d)
        if lastnl==0 then carry[#carry+1]=d
        else
          carry[#carry+1]=d:sub(1,lastnl)
          doit(table.concat(carry),disp,st,false)
          if st.done and st.unread then st.unread=st.unread+#d-lastnl end
          carry={d:sub(lastnl+1)}
        end
      end
      if fd==0 and st.unread and st.unread>0 then vp.seek(0,-st.unread,"cur") end
    end
    local function search(path,disp)
      -- Only -L needs file names when the limit is zero.
      if o.max==0 then out(paint("fn",disp)..(o.Z and "\0" or "\n")) return end
      if not path then return stream(0,disp) end
      local fd,err=vp.open(path,"r")
      if not fd then haserr=true if not o.s then say(disp..": "..tostring(err)) end return end
      local ok,e=pcall(stream,fd,disp)
      vp.close(fd)
      if not ok then error(e,0) end
    end
    local function walk(dir,disp,parent,st)
      if o.R then
        local err
        if not st then st,err=vp.stat(dir) end
        if not st then haserr=true if not o.s then say(disp..": "..tostring(err)) end return end
        local up=parent
        while up do
          if up.dev==st.dev and up.ino==st.ino then
            if not o.s then say(disp..": warning: recursive directory loop") end
            return
          end
          up=up.parent
        end
        st.parent=parent
      end
      local ents,er=dfs.readdir(dir) if not ents then if not o.s then say(disp..": "..tostring(er)) end haserr=true return end
      table.sort(ents,function(x,y) return x[1]<y[1] end)
      for _,e in ipairs(ents) do
        if stop then
          return
        end
        local nm,ty=e[1],e[2]
        local p=(dir=="." and disp=="") and nm or (disp:sub(-1)=="/" and disp or disp.."/")..nm
        local real=dir.."/"..nm
        local target
        if ty=="l" then if o.R then target=vp.stat(real) ty=target and target.type or "?" else goto nxt end end
        if ty=="d" then if not glob(excd,nm) then walk(real,p,st,target) end
        elseif ty=="f" or ty=="p" or ty=="?" or ty=="c" then
          if allowed(nm) then search(real,p) end end
        ::nxt:: end end
    for _,f in ipairs(files) do if stop then break end
      if f=="-" then search(nil,o.label or "(standard input)")
      else local st=vp.stat(f)
        if not st then haserr=true if not o.s then say(f..": No such file or directory") end
        elseif st.type=="d" then if o.r then
          local base=f:match("[^/]+/*$") or f
          local skip=#o.pos>0 and glob(excd,base)
          if not skip then walk(f,f=="." and #o.pos==0 and "" or f,nil,st) end
        elseif not o.skip then haserr=true if not o.s then say(f..": Is a directory") end end
        -- (--include and --exclude hold for a file named on the command line too, GNU grep)
        elseif allowed(f) then search(f,f) end end end
    flush()
    if haserr and not (o.q and anymatch) then return 2 end
    return anymatch and 0 or 1 end)
  if not ok then flush() if type(rc)=="table" then error(rc,0) end say(tostring(rc)) return 2 end
  return rc end
return M
