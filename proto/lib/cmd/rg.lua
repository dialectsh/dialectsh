-- rg: ripgrep-compatible search on PCRE2 (module pcre) for the common flags. SPDX-License-Identifier: MIT
-- Flags it cannot reproduce exactly make accepts() false: the real rg runs when there is one, otherwise the
-- command fails loudly (exit 2). Output is ripgrep's for a non-tty stdout.
-- Known gaps (not silent: see t/cli/README): no parallel walk, no UTF-16 BOM transcoding, no core.excludesFile
-- from ~/.gitconfig, \w follows PCRE2 UCP (not Rust's), binary detection is per file, not per 64K buffer.
local R,NAME=...
local pcre=require "pcre"
local dfs=require "dfs"
local M={}
local function load_types() local f=vp.libload((DSH_LIB or ".").."/cmd/_rgtypes.lua",_ENV) return f and f() or {} end

-- option table: kind = flag (no value) | val (takes a value); the handler stores into o
local function setf(k,v) return function(o) o[k]=(v==nil) and true or v end end
local SHORT,LONG={},{}
local function def(short,long,kind,fn) local d={kind=kind,fn=fn} if short then SHORT[short]=d end for l in (long or ""):gmatch("[^,]+") do LONG[l]=d end end
def("n","line-number","flag",setf("n",true)) def("N","no-line-number","flag",setf("n",false))
def("H","with-filename","flag",setf("H",true)) def("I","no-filename","flag",setf("H",false))
def("i","ignore-case","flag",function(o)
  o.case="i"
end) def("s","case-sensitive","flag",function(o)
  o.case="s"
end) def("S","smart-case","flag",function(o)
  o.case="S"
end)
def("v","invert-match","flag",setf("v")) def("w","word-regexp","flag",setf("w")) def("x","line-regexp","flag",setf("x")) def("F","fixed-strings","flag",setf("F"))
def(nil,"no-fixed-strings","flag",setf("F",false))
def("l","files-with-matches","flag",setf("l")) def(nil,"files-without-match","flag",setf("L")) def("c","count","flag",setf("c")) def(nil,"count-matches","flag",setf("cm"))
def("q","quiet","flag",setf("q")) def("o","only-matching","flag",setf("o")) def("a","text","flag",setf("a")) def("P","pcre2","flag",setf("P")) def(nil,"no-pcre2","flag",setf("P",false))
def("u","unrestricted","flag",function(o) o.u=(o.u or 0)+1 end) def(".","hidden","flag",setf("hidden")) def(nil,"no-hidden","flag",setf("hidden",false))
def(nil,"no-ignore","flag",setf("noignore")) def(nil,"no-ignore-vcs","flag",setf("noignore_vcs")) def(nil,"no-ignore-parent","flag",setf("noignore_parent")) def(nil,"no-ignore-dot","flag",setf("noignore_dot"))
def(nil,"no-ignore-global","flag",setf("noignore_global")) def(nil,"no-ignore-exclude","flag",setf("noignore_exclude")) def(nil,"no-require-git","flag",setf("norequire_git"))
def(nil,"heading","flag",setf("heading",true)) def(nil,"no-heading","flag",setf("heading",false))
def(nil,"files","flag",setf("files")) def(nil,"type-list","flag",setf("typelist")) def(nil,"trim","flag",setf("trim")) def(nil,"no-trim","flag",setf("trim",false))
def("0","null","flag",setf("null")) def(nil,"no-messages","flag",setf("nomsg")) def(nil,"line-buffered,block-buffered,mmap,no-mmap,no-config,no-unicode-x","flag",function()
end)
def(nil,"sort","val",function(o,v) if v~="path" then o.bad="--sort "..v end end)
def("e","regexp","val",function(o,v)
  o.pats=o.pats or {} o.pats[#o.pats+1]=v
end) def("f","file","val",function(o,v)
  o.pfiles=o.pfiles or {} o.pfiles[#o.pfiles+1]=v
end)
def("g","glob","val",function(o,v)
  o.globs=o.globs or {} o.globs[#o.globs+1]={v}
end) def(nil,"iglob","val",function(o,v)
  o.globs=o.globs or {} o.globs[#o.globs+1]={v,true}
end)
def("t","type","val",function(o,v)
  o.types=o.types or {} o.types[#o.types+1]=v
end) def("T","type-not","val",function(o,v)
  o.ntypes=o.ntypes or {} o.ntypes[#o.ntypes+1]=v
end)
def("m","max-count","val",function(o,v) o.max=tonumber(v) if not o.max or o.max<0 or o.max~=math.floor(o.max) then o.usage="invalid --max-count" end end)
def("A","after-context","val",function(o,v)
  o.A=tonumber(v) if not o.A then
    o.usage="invalid context"
  end
end) def("B","before-context","val",function(o,v)
  o.B=tonumber(v) if not o.B then
    o.usage="invalid context"
  end
end)
def("C","context","val",function(o,v) o.C=tonumber(v) if not o.C then o.usage="invalid context" end end)
def("d","max-depth,maxdepth","val",function(o,v) o.depth=tonumber(v) if not o.depth then o.usage="invalid depth" end end)
def("j","threads","val",function() end)
def(nil,"color","val",function(o,v) if v~="never" and v~="auto" then o.bad="--color "..v end end)
def(nil,"glob-case-insensitive","flag",setf("gci")) def(nil,"no-glob-case-insensitive","flag",setf("gci",false))
def(nil,"max-columns-x","flag",function() end)

-- parse -> o | nil, reason (unsupported flag) ; o.usage = usage error text
function M.parse(a)
  local o={paths={}} local i=2 local pos={}
  while a[i] do local x=a[i]
    if x=="--" then for j=i+1,#a do pos[#pos+1]=a[j] end break
    elseif x:sub(1,2)=="--" then local nm,eq,val=x:match("^%-%-([^=]+)(=?)(.*)$") local d=LONG[nm]
      if not d then return nil,x end
      if d.kind=="val" then if eq=="" then i=i+1 val=a[i] if val==nil then o.usage="option --"..nm.." requires a value" return o end end d.fn(o,val)
      else if eq~="" then o.usage="option --"..nm.." takes no value" return o end d.fn(o) end
    elseif x:match("^%-.") then local k=2
      while k<=#x do local ch=x:sub(k,k) local d=SHORT[ch] if not d then return nil,"-"..ch end
        if d.kind=="val" then local v=x:sub(k+1) if v=="" then i=i+1 v=a[i] if v==nil then o.usage="option -"..ch.." requires a value" return o end end
          if v:sub(1,1)=="=" and false then v=v:sub(2) end d.fn(o,v) break else d.fn(o) end k=k+1 end
    else pos[#pos+1]=x end
    i=i+1 end
  o.pos=pos
  if o.bad then return nil,o.bad end
  return o end

-- Rust-regex constructs that PCRE2 would treat differently (or accept where rg errors): leave them to the real rg
local function rust_ok(p)
  local i,n,cls=1,#p,false
  while i<=n do local c=p:sub(i,i)
    if c=="\\" then local d=p:sub(i+1,i+1)
      if d=="n" or d=="r" or d=="<" or d==">" or d:match("[1-9]") or d=="Z" or d=="G" or d=="K" or d=="R" or d=="X" or d=="h" or d=="H" or d=="N"
          or d=="Q" or d=="E" or d=="g" or d=="k" then
        return false
      end
      if d=="b" and p:sub(i+2,i+2)=="{" then return false end
      i=i+2
    elseif cls then
      if c=="]" then
        cls=false
      elseif c=="[" and p:sub(i+1,i+1)~=":" then
        return false
      elseif (c=="&" and p:sub(i+1,i+1)=="&") or (c=="~" and p:sub(i+1,i+1)=="~") or (c=="-" and p:sub(i+1,i+1)=="-") then
        return false
      end
      if c=="[" and p:sub(i+1,i+1)==":" then local e=p:find(":]",i+2,true) if not e then return false end i=e+1 end
      i=i+1
    else
      if c=="[" then cls=true if p:sub(i+1,i+1)=="^" then i=i+1 end if p:sub(i+1,i+1)=="]" then i=i+1 end
      elseif c=="(" and p:sub(i+1,i+1)=="?" then local r=p:sub(i+2,i+4)
        if r:match("^[=!]") or r:match("^<[=!]") or r:match("^[>|&R%d%+%-]") and not r:match("^%-?[imsxU]*[:%)]") or r:match("^#") or r:match("^%(")
            or r:match("^'") or r:match("^C") then
          return false
        end
        local fl=p:match("^%(%?([%a%-]*)[:%)]",i) if fl and fl:find("U",1,true) then return false end
        if fl and fl:find("[^imsxU%-]") then return false end end
      i=i+1 end end
  return not cls end
function M.accepts(a)
  local o=M.parse(a) if not o then return false end
  if o.usage then return true end -- usage errors are reported by us with exit 2
  do local c=R.cur and R.get(R.cur,"RIPGREP_CONFIG_PATH") if c and c~="" then return false end end
  if vp.isatty(1) then return false end
  if not (o.P or o.F) then for _,p in ipairs(o.pats or {}) do if not rust_ok(p) then return false end end
    if not o.pats and not o.pfiles and not o.files and not o.typelist and o.pos[1] and not rust_ok(o.pos[1]) then return false end end
  if o.types or o.ntypes then
    local T=load_types()
    for _,l in ipairs({o.types or {},o.ntypes or {}}) do
      for _,t in ipairs(l) do
        if t~="all" and not T[t] then
          return false
        end
      end
    end
  end
  return true end

-- globs (gitignore syntax) -> compiled matcher ---------------------------------------------------------------
local function glob2re(g,anch)
  local out,i,n={},1,#g
  while i<=n do local c=g:sub(i,i)
    if c=="*" then
      if g:sub(i+1,i+1)=="*" then
        local prev=(i==1) or g:sub(i-1,i-1)=="/" local nxt=g:sub(i+2,i+2)
        if prev and nxt=="/" then out[#out+1]="(?:.*/)?" i=i+3 goto cont
        elseif prev and nxt=="" then out[#out+1]=".*" i=i+2 goto cont
        else out[#out+1]="[^/]*" i=i+2 goto cont end end
      out[#out+1]="[^/]*"
    elseif c=="?" then out[#out+1]="[^/]"
    elseif c=="[" then local j=i+1 if g:sub(j,j)=="!" or g:sub(j,j)=="^" then j=j+1 end if g:sub(j,j)=="]" then j=j+1 end
      local e=g:find("]",j,true)
      if not e then
        out[#out+1]="\\["
      else
        local body=g:sub(i+1,e-1)
        if body:sub(1,1)=="!" then
          body="^"..body:sub(2)
        end out[#out+1]="["..body:gsub("\\","\\\\").."]" i=e
      end
    elseif c=="\\" then i=i+1 local d=g:sub(i,i) out[#out+1]=d:match("%w") and d or ("\\"..d)
    elseif c:match("[%w_/]") or c:byte()>=128 then out[#out+1]=c
    else out[#out+1]="\\"..c end
    i=i+1 ::cont:: end
  return out end
-- one pattern line -> entry or nil
local function mkentry(line,ci)
  line=line:gsub("\r$","") if line=="" or line:sub(1,1)=="#" then return nil end
  -- (without the blanks at its end; one after a "\" stays, without the "\")
  if line:sub(-1)==" " then line=line:match("^.*[^ ]") or "" if line:sub(-1)=="\\" then line=line:sub(1,-2).." " end end
  if line=="" then return nil end
  local e={} if line:sub(1,1)=="!" then e.neg=true line=line:sub(2) elseif line:sub(1,2)=="\\!" or line:sub(1,2)=="\\#" then line=line:sub(2) end
  if line:sub(-1)=="/" then e.dir=true line=line:sub(1,-2) end
  if line=="" then return nil end
  local anch=line:find("/",1,true)~=nil if line:sub(1,1)=="/" then line=line:sub(2) end
  if not line:find("[%*%?%[\\]") and not anch then e.lit=line return e end
  local body=table.concat(glob2re(line))
  local re=(anch and "^" or "(?:^|/)")..body.."$"
  local c=pcre.compile(re,(ci and "i" or "")..(ci and "u" or "u")) if not c then return nil end e.re=c return e end
local function newset(base) return {base=base,ent={},lit={}} end
local function addlines(set,text,ci) for line in text:gmatch("[^\n]+") do local e=mkentry(line,ci) if e then local k=#set.ent+1 e.idx=k set.ent[k]=e
    if e.lit then local l=set.lit[e.lit] if not l then l={} set.lit[e.lit]=l end l[#l+1]=e end end end end
-- decision of one set for a relative path: "ignore" | "white" | nil
local function setmatch(set,rel,isdir)
  local best
  local base=rel:match("[^/]*$") local l=set.lit[base]
  if l then for _,e in ipairs(l) do if (not e.dir or isdir) and (not best or e.idx>best.idx) then best=e end end end
  for k=#set.ent,(best and best.idx+1 or 1),-1 do local e=set.ent[k]
    if e.re and (not e.dir or isdir) and e.re:find(rel) then best=e break end end
  if best then return best.neg and "white" or "ignore" end end

local function readall(path)
  local fd,err=vp.open(path,"r") if not fd then return nil,err end
  local t,n={},0 while true do local d,e=vp.read(fd,1<<20) if not d then vp.close(fd) return nil,e end if d=="" then break end n=n+1 t[n]=d end
  vp.close(fd) return n==1 and t[1] or table.concat(t) end
local function readstr(path) return readall(path) end

local function pathjoin(d,n) if d=="" then return n end if d:sub(-1)=="/" then return d..n end return d.."/"..n end
local function absdir(p) if p:sub(1,1)=="/" then return p end local c=vp.getcwd() return pathjoin(c,p) end
local function normabs(p)
  local t={}
  for c in p:gmatch("[^/]+") do
    if c==".." then
      t[#t]=nil
    elseif c~="." then
      t[#t+1]=c
    end
  end
  return "/"..table.concat(t,"/")
end

-- walk ------------------------------------------------------------------------------------------------------
local function walker(o,T,say)
  local W={}
  local tinc,texc
  local function tglobs(names)
    local l={}
    for _,nm in ipairs(names) do
      if nm=="all" then
        for _,gs in pairs(T) do
          for _,g in ipairs(gs) do
            l[#l+1]=g
          end
        end
      else
        for _,g in ipairs(T[nm]) do
          l[#l+1]=g
        end
      end
    end
    local s=newset("")
    for _,g in ipairs(l) do
      local e=mkentry(g)
      if e then
        e.idx=#s.ent+1 s.ent[e.idx]=e
        if e.lit then
          s.lit[e.lit]={e}
        end
      end
    end
    return s
  end
  if o.types then tinc=tglobs(o.types) end if o.ntypes then texc=tglobs(o.ntypes) end
  local ov
  if o.globs then
    ov=newset("") ov.pos=false
    for _,g in ipairs(o.globs) do
      local before=#ov.ent
      local e=mkentry(g[1],g[2] or o.gci)
      if e then
        e.idx=#ov.ent+1 ov.ent[e.idx]=e
        if e.lit then
          local l=ov.lit[e.lit] or {} l[#l+1]=e ov.lit[e.lit]=l
        end
        if not e.neg then
          ov.pos=true
        end
      end
    end
  end
  local function over(rel,isdir) -- "ignore" | "white" | nil
    if not ov then return nil end local r=setmatch(ov,rel,isdir)
    if r then return r=="ignore" and "white" or "ignore" end -- override globs: a plain glob includes, "!glob" excludes
    if ov.pos and not isdir then return "ignore" end end
  local noign=o.noignore or (o.u and o.u>=1)
  local hidden=o.hidden or (o.u and o.u>=2)
  local home=R.get(R.cur,"HOME")
  local function loadset(dir,name,ci) local t=readstr(pathjoin(dir,name)) if t then local s=newset(dir) addlines(s,t) return s end end
  -- ignore files that apply in dir: list ordered from highest priority
  local function dirsets(dir,ingit)
    local l={}
    if not noign then
      if not o.noignore_dot then local s=loadset(dir,".rgignore") if s then l[#l+1]=s end s=loadset(dir,".ignore") if s then l[#l+1]=s end end
      if (ingit or o.norequire_git) and not o.noignore_vcs then local s=loadset(dir,".gitignore") if s then l[#l+1]=s end end end
    return l end
  local function decide(stack,rel_from_root_abs,isdir)
    for k=#stack,1,-1 do local frame=stack[k] local rel=rel_from_root_abs:sub(#frame.dir+2)
      for _,s in ipairs(frame.sets) do local r=setmatch(s,rel,isdir) if r then return r end end end
    return nil end
  -- walk(rootpath, display prefix, callback(path)) ; the callback receives the display path
  function W.run(root,disp,cb)
    local aroot=normabs(absdir(root)) local stack={} local ingit=false
    -- ancestors up to the git root: their ignore files apply
    local gitroot do
      local d=aroot
      while true do
        if vp.stat(d.."/.git") then
          gitroot=d
          break
        end
        if d=="/" or d=="" then
          break
        end d=d:match("^(.*)/[^/]*$")
        if d=="" then
          d="/"
        end
      end
    end
    if gitroot and not noign and not o.noignore_parent then
      local chain={} local d=aroot while d~=gitroot do d=d:match("^(.*)/[^/]*$") if d=="" then d="/" end chain[#chain+1]=d if d==gitroot then break end end
      for k=#chain,1,-1 do stack[#stack+1]={dir=chain[k],sets=dirsets(chain[k],true)} end end
    if gitroot then ingit=true
      if not noign and not o.noignore_vcs and not o.noignore_exclude then
        local t=readstr(gitroot.."/.git/info/exclude")
        if t then
          local s=newset(gitroot) addlines(s,t) table.insert(stack,1,{dir=gitroot,sets={s},low=true})
        end
      end
    end
    if not noign and not o.noignore_vcs and not o.noignore_global then
      local xdg=R.get(R.cur,"XDG_CONFIG_HOME")
      local gi=(xdg and xdg~="" and xdg or (home and home.."/.config" or nil))
      if gi then
        local t=readstr(gi.."/git/ignore")
        if t then
          local s=newset("") addlines(s,t) table.insert(stack,1,{dir="",sets={s},low=true})
        end
      end
    end
    local function frame_rel(abs) return abs end
    local function visit(adir,ddir,depth,ingit2)
      if o.depth and depth>o.depth then return end
      local ents,err=dfs.readdir(adir) if not ents then say(ddir..": "..tostring(err)) return end
      table.sort(ents,function(x,y) return x[1]<y[1] end)
      local pushed=false
      local hasgit=false for _,e in ipairs(ents) do if e[1]==".git" then hasgit=true break end end
      if hasgit then ingit2=true end
      local sets=dirsets(adir,ingit2) if #sets>0 then stack[#stack+1]={dir=adir,sets=sets} pushed=true end
      for _,e in ipairs(ents) do local nm,ty=e[1],e[2]
        local apath=pathjoin(adir,nm) local dpath=pathjoin(ddir,nm)
        if ty=="?" or ty=="o" then goto next end
        do local isdir=ty=="d"
          if ty=="l" then goto next end -- symlinks are not followed
          local relcwd=dpath:gsub("^%./","")
          local ovr=over(relcwd,isdir)
          local skip=false
          if ovr=="ignore" then skip=true
          elseif ovr=="white" then skip=false
          else
            if not hidden and nm:sub(1,1)=="." then skip=true
            elseif not noign and decide(stack,apath,isdir)=="ignore" then skip=true end end
          if not skip then
            if isdir then if not o.depth or depth<o.depth then visit(apath,dpath,depth+1,ingit2) end
            else
              if tinc and not (setmatch(tinc,nm,false)=="ignore") then skip=true end
              if texc and setmatch(texc,nm,false)=="ignore" then skip=true end
              if not skip then cb(dpath) end end end end
        ::next:: end
      if pushed then stack[#stack]=nil end end
    visit(aroot,disp,1,ingit)
  end
  return W end

-- searching -------------------------------------------------------------------------------------------------
local function esc(p) return (p:gsub("[^%w_\128-\255]",function(c) if c=="\n" then return "\\n" end return "\\"..c end)) end
-- smart case: case-insensitive unless the pattern has an uppercase letter outside escapes (ASCII, plus any non-ASCII byte pair that is not lowercase)
local function has_upper(p,lit) if not lit then p=p:gsub("\\.","") end return p:find("%u")~=nil end

function M.run(S,a)
  local say=function(m) vp.write(2,"rg: "..m.."\n") end
  local o=M.parse(a)
  if not o then say("unsupported option and no external rg to hand it to") return 2 end
  if o.usage then say(o.usage) return 2 end
  if not M.accepts(a) then say("unsupported pattern or option (needs the real rg, which is not available)") return 2 end
  local T=load_types()
  if o.typelist then
    local names={}
    for k in pairs(T) do
      names[#names+1]=k
    end table.sort(names)
    local b={}
    for _,k in ipairs(names) do
      b[#b+1]=k..": "..table.concat(T[k],", ").."\n"
    end vp.write(1,table.concat(b))
    return 0
  end
  local pats,paths=o.pats,o.pos
  if not o.files then
    if not pats and not o.pfiles then if #paths==0 then say("no pattern given") return 2 end pats={paths[1]} paths={table.unpack(paths,2)} end
    if o.pfiles then pats=pats or {}
      for _,f in ipairs(o.pfiles) do local t,e
        if f=="-" then local b={} while true do local d=vp.read(0) if not d or d=="" then break end b[#b+1]=d end t=table.concat(b) else t,e=readstr(f) end
        if not t then say(f..": "..tostring(e)) return 2 end
        for l in t:gmatch("[^\n]*\n?") do if l~="" then pats[#pats+1]=(l:gsub("\r?\n$","")) end end end end
  end
  -- test knob: tiny chunks exercise the chunk boundaries (development builds only)
  local CHUNK=not vp.libembedded() and tonumber(R.get(S,"DSH_RG_CHUNK") or "") or (1<<20)
  local ob,on,osz={},0,0
  local function flush()
    if on>0 then
      local d=table.concat(ob,"",1,on) ob={} on=0 osz=0
      local ok,e,en=vp.write(1,d)
      if not ok then
        if en==32 then
          error({k="exit",n=141},0)
        end say("write error: "..tostring(e)) error({k="exit",n=2},0)
      end
    end
  end
  local function out(s) on=on+1 ob[on]=s osz=osz+#s if osz>65536 then flush() end end
  local nul_z=(o.null) and "\0" or nil
  local ok,rc=pcall(function()
    local anymatch,haserr=false,false
    local function warn(m) haserr=true if not o.nomsg then say(m) end end
    local W=walker(o,T,warn)
    local re
    -- the matcher of a long LINE and the flags of its find: with valid UTF-8 one that does not check the rest of the
    -- line again for every match in it ("u" always does, as it takes invalid UTF-8 too). Not for a pattern with \C, whose
    -- match may end inside a character
    local pattern,flags,strict
    local function matcher(line)
      if #line<4096 or re:anybyte() or not utf8.len(line) then return re,"" end
      strict=strict or pcre.compile(pattern,(flags:gsub("u","U")))
      return strict,"V"
    end
    if o.pfiles and #pats==0 and not o.files then return 1 end -- an empty pattern file matches nothing
    if not o.files then
      local lit=o.F and not o.P local fl="u" local plist={table.unpack(pats)} if #plist==0 then plist={""} end
      local ci=false
      if o.case=="i" then ci=true elseif o.case=="S" then ci=true for _,p in ipairs(plist) do if has_upper(p,lit) then ci=false end end end
      local src
      if lit and #plist==1 and not o.w and not o.x then src=plist[1] fl=fl.."L"
      else
        local parts={} for i,p in ipairs(plist) do parts[i]=lit and esc(p) or p end
        src=#parts==1 and parts[1] or ("(?:"..table.concat(parts,")|(?:")..")")
        if o.w then src="(?<!\\w)(?:"..src..")(?!\\w)" end if o.x then src="^(?:"..src..")$" end end
      if ci then fl=fl.."i" end
      pattern,flags=src,fl
      local e,off re,e,off=pcre.compile(src,fl)
      if not re then say("regex parse error:\n    "..src.."\nerror: "..tostring(e)) return 2 end
    end
    local A=o.A or o.C or 0 local B=o.B or o.C or 0
    if o.o and o.c then o.c=nil o.cm=true end -- rg: -o -c counts matches
    if (o.c or o.cm) and o.l then o.l=nil end
    local quiet=o.c or o.l or o.L or o.q or o.cm
    local ctx=(A>0 or B>0) and not quiet
    local text=o.a local binmode=o.u and o.u>=3
    local heading=o.heading
    local printed_any=false
    local function nz(s) return s end

    local function search_chunk(buf,dpath,explicit,fname,st) -- one chunk of whole lines; st carries the state of a file across chunks
      local binoff=st.binoff
      local nul=buf:find("\0",1,true)
      if nul and not text then
        if explicit or binmode then if not binoff then binoff=st.base+nul-1 st.binoff=binoff end buf=buf:gsub("%z","\n")
        else if nul<=65536 and st.base==0 then return nil end
          buf=buf:sub(1,nul-1) local p=#buf while p>0 and buf:byte(p)~=10 do p=p-1 end buf=buf:sub(1,p) st.done=true end end
      local n=#buf local count,pos,maxm=st.count,0,o.max
      local hdr=st.hdr
      local function header()
        if fname and heading and not hdr then
          if printed_any then
            out("\n")
          end out(dpath..(nul_z or "\n")) hdr=true st.hdr=true
        end printed_any=true
      end
      local lcur,loff=st.lines+1,0
      local function lineno(off) if off>loff then lcur=lcur+pcre.countnl(buf,loff,off) loff=off end return lcur end
      local function emit(ls,le,sepch,text_override)
        local b={} if fname and not heading then b[#b+1]=fname b[#b+1]=nul_z or sepch end
        if o.n then b[#b+1]=lineno(ls) b[#b+1]=sepch end
        local line=text_override or buf:sub(ls+1,le) if o.trim then line=line:gsub("^[ \t]+","") end
        b[#b+1]=line b[#b+1]="\n" out(table.concat(b)) end
      local function each_match(line,fn) -- Rust find_iter rules: an empty match right after a match is skipped
        local init,lastend=1,-1
        local finder,known=matcher(line)
        while init<=#line+1 do local ms,me=finder:find(line,init,known)
          if not ms then if me then error(me,0) end break end
          if me<ms then
            if ms~=lastend then
              fn(ms,me)
            end
            local c=line:byte(ms) init=ms+1
            while c and c>=0xC0 and (line:byte(init) or 0)>=0x80 and (line:byte(init) or 0)<0xC0 do
              init=init+1
            end
          else fn(ms,me) lastend=me+1 init=me+1 end end end
      local function emit_o(ls,le)
        local line=buf:sub(ls+1,le)
        local pre={}
        if fname and not heading then
          pre[#pre+1]=fname pre[#pre+1]=nul_z or ":"
        end
        if o.n then
          pre[#pre+1]=lineno(ls) pre[#pre+1]=":"
        end pre=table.concat(pre)
        each_match(line,function(ms,me) out(pre) out(o.trim and line:sub(ms,me):gsub("^[ \t]+","") or line:sub(ms,me)) out("\n") end) end
      local function binmsg()
        out((fname and (dpath..": ") or "").."binary file matches (found \"\\0\" byte around offset "..binoff..")\n") printed_any=true st.done=true
      end
      local function eol(p) local e=buf:find("\n",p+1,true) return e and e-1 or n end
      if maxm==0 then return 0 end
      local printed_upto,pend_after,file_has=0,0,st.has
      local function print_ctx(from,to) local p=from while p<to and p<n do local le=eol(p) emit(p,le,"-") p=le+1 end end
      while pos<n do
        local m,np=re:lines(buf,pos,o.v,1024) pos=np
        for k=1,#m,2 do local ls,le=m[k],m[k+1]
          count=count+1
          if o.q or o.l then return count end
          if o.cm then
            local line=buf:sub(ls+1,le) count=count-1
            if o.v then count=count+1 else each_match(line,function() count=count+1 end) end
          elseif not quiet then
            if binoff then binmsg() return count end
            if ctx then
              if pend_after>printed_upto then local to=math.min(pend_after,ls) print_ctx(printed_upto,to) if to>printed_upto then printed_upto=to end end
              local ws=math.max(pcre.back(buf,ls,B),printed_upto)
              if printed_any and ((file_has and ws>printed_upto) or (not file_has and not heading)) then out("--\n") end
              header() print_ctx(ws,ls)
            else header() end
            if o.o and not o.v then emit_o(ls,le) else emit(ls,le,":") end file_has=true st.has=true
            if ctx then printed_upto=le+1 pend_after=pcre.fwd(buf,le+1,A) end
          end
          if maxm and count>=maxm then pos=n if ctx then print_ctx(printed_upto,pend_after) end return count end
        end end
      if ctx and pend_after>printed_upto and not binoff then print_ctx(printed_upto,pend_after) end
      return count end
    -- src: a string (whole file) or a descriptor, read in 1 MiB chunks of whole lines (no context lines: those need the whole file)
    local function search(src,dpath,explicit,fname)
      local st={count=0,lines=0,base=0,hdr=false,has=false}
      local function step(chunk)
        local c=search_chunk(chunk,dpath,explicit,fname,st) if c==nil then return nil end
        st.count=c st.lines=st.lines+pcre.countnl(chunk,0,#chunk) st.base=st.base+#chunk
        if ((o.q or o.l) and c>0) or (o.max and c>=o.max) then st.done=true end
        return c end
      if type(src)=="string" then return step(src) end
      local carry=""
      while not st.done do
        local d,e=vp.read(src,CHUNK) if not d then warn(dpath..": "..tostring(e)) break end
        if d=="" then break end
        local buf=carry..d local last=pcre.lastnl(buf)
        if st.base==0 and not explicit and not text and not binmode and #buf<65536 then
          carry=buf last=0 -- binary detection looks at the first 64 KiB of a file, as rg does
        elseif last==0 then carry=buf if #carry>(1<<30) then warn(dpath..": line too long") return nil end
        else carry=buf:sub(last+1) if step(buf:sub(1,last))==nil then return nil end end end
      if carry~="" and not st.done then if step(carry)==nil then return nil end end
      return st.count end

    local list={} local implicit=false
    local function stdin_ok() local st=dfs.fstat(0) return st and (st.type=="f" or st.type=="p" or st.type=="s") end
    if #paths==0 then if (not o.files) and stdin_ok() then list={"-"} else list={"."} implicit=true end else list=paths end
    local withfn=o.H
    if withfn==nil then
      if #list==1 and not implicit then local st=list[1]~="-" and vp.stat(list[1]) withfn=(st and st.type=="d") or false else withfn=true end end
    local stop=false local searched=0
    local function source(path) -- string when context needs the whole text, else a descriptor
      if ctx then return readall(path) end
      local fd,e=vp.open(path,"r") return fd,e end
    local function handle(dpath,buf,explicit)
      searched=searched+1
      local c=search(buf,dpath,explicit,withfn and dpath or nil)
      if c==nil then return end -- binary file skipped
      if c>0 and not o.L then anymatch=true end
      if o.q then if c>0 then stop=true end return end
      if o.l and c>0 then out(dpath..(nul_z or "\n")) end
      if o.L and c==0 then out(dpath..(nul_z or "\n")) anymatch=true end
      if (o.c or o.cm) and c>0 then out((withfn and (dpath..(nul_z or ":")) or "")..c.."\n") end
    end
    for _,p in ipairs(list) do if stop then break end
      if p=="-" and #paths>0 or (p=="-" and not implicit) then
        if ctx then local b={} while true do local d=vp.read(0) if not d or d=="" then break end b[#b+1]=d end handle("<stdin>",table.concat(b),true)
        else handle("<stdin>",0,true) end
      else
        local st=vp.stat(p)
        if not st then warn(p..": No such file or directory (os error 2)")
        elseif st.type=="d" then
          local disp=implicit and "" or p
          W.run(p,disp,function(f) if stop then return end
            if o.files then out(f..(nul_z or "\n")) anymatch=true return end
            local buf,e=source(f) if not buf then warn(f..": "..tostring(e)) return end
            handle(f,buf,false) if type(buf)=="number" then vp.close(buf) end end)
        else
          if o.files then out(p..(nul_z or "\n")) anymatch=true
        else
          local buf,e=source(p)
          if not buf then
            warn(p..": "..tostring(e))
          else
            handle(p,buf,true)
            if type(buf)=="number" then
              vp.close(buf)
            end
          end
        end
      end
    end
  end
    flush()
    if searched==0 and not o.files and not o.q and (o.globs or o.types or o.ntypes or o.depth) and not haserr then
      say("No files were searched, which means ripgrep probably applied a filter you didn't expect.\nRunning with --debug will show why files are being skipped.")
      return 2
    end
    if haserr and not (o.q and anymatch) then return 2 end
    return anymatch and 0 or 1
  end)
  if not ok then flush() if type(rc)=="table" then error(rc,0) end say(tostring(rc)) return 2 end
  return rc
end
return M
