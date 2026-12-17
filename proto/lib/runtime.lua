-- runtime.lua - the dialect-neutral ABI (experiment). SPDX-License-Identifier: MIT
-- S = shell state: plain data only, so it can be deep-copied into a new strand.
R = {}
local vp, R = vp, R
local concat, tostring, type = table.concat, tostring, type
local LIB = DSH_LIB or "."
local SIG={URG=23,WINCH=28,TTIN=21,TTOU=22,IO=29,XCPU=24,XFSZ=25,VTALRM=26,PROF=27,SYS=31,TRAP=5,BUS=7,STKFLT=16,PWR=30,HUP=1,INT=2,QUIT=3,ILL=4,ABRT=6,FPE=8,KILL=9,USR1=10,SEGV=11,USR2=12,PIPE=13,ALRM=14,TERM=15,CHLD=17,CONT=18,STOP=19,TSTP=20}
local SIGN={} for k,v in pairs(SIG) do SIGN[v]=k end

-- control flow: tagged tables, never strings
local function throw(k,n,lvl) error({k=k,n=n,lvl=lvl},0) end
R.throw=throw
function R.newstate(env) return {vars={},funcs={},opts={},traps={},pos={},arg0="dialectsh",st=0,jobs={},frames={},noerr=0,depth=0,dialect="sh"} end

-- variables ---------------------------------------------------------------
-- IFS's characters: in a multibyte locale (bash) a UTF-8 sequence is one character, which splits and joins whole
-- R.chat: the character at byte i of s (mbm: that locale); R.ifs1: the first character of IFS, which joins $*
local LEAD={} for b=0xC2,0xDF do LEAD[b]=2 end for b=0xE0,0xEF do LEAD[b]=3 end for b=0xF0,0xF4 do LEAD[b]=4 end
function R.chat(mbm,s,i) if mbm then local l=LEAD[s:byte(i) or 0] if l then local c=s:sub(i,i+l-1) if #c==l and utf8.len(c)==1 then return c end end end return s:sub(i,i) end
function R.ifs1(S,ifs) if ifs==nil then return " " end return R.chat(S.bash and R.bx.ismb(S),ifs,1) end
-- (bash: a name reference is followed: declare -n IFS=sep splits at $sep)
local function getv(S,n)
  local v=S.vars[n] if v and v.n and S.bash then return R.bx.scalar(S,n) end if v then local x=v.v if x==nil and v.a then return v.a[0] elseif x==nil and v.A then return v.A["0"] end return x end
end
function R.get(S,n) -- value or nil if unset
  local c=n:byte() if not c then return nil end
  if c>=48 and c<=57 then local i=tonumber(n) if i==0 then return S.arg0 end return S.pos[i] end
  if n=="?" then return tostring(S.st) elseif n=="#" then return tostring(#S.pos) elseif n=="$" then return tostring(S.pid)
  elseif n=="!" then return S.bang and tostring(S.bang) or nil
  elseif n=="-" and S.bash then return R.bx.dashflags(S)
  elseif n=="-" then local o={} for k,f in pairs({errexit="e",nounset="u",noglob="f",xtrace="x",noexec="n",allexport="a",noclobber="C",verbose="v"}) do if S.opts[k] then o[#o+1]=f end end if S.inter then o[#o+1]="i" end table.sort(o) return concat(o)
  elseif n=="*" or n=="@" then if #S.pos==0 then return nil end local ifs=getv(S,"IFS") return concat(S.pos,R.ifs1(S,ifs))
  elseif n=="status" and S.zsh then return tostring(S.st)
  elseif n=="LINENO" and not S.vars.LINENO and not (S.undyn and S.undyn.LINENO) then return tostring(S.line or 1) end
  return getv(S,n)
end
-- the start of a message of sh (dash's form): "$0: LINE: " while a line of the script runs, else "$0: "
function R.shpfx(S) local l=S.dialect=="sh" and not S.inter and S.line return (S.arg0 or "sh")..": "..(l and l..": " or "") end
function R.die(S,msg,code) if S.bash then R.bx.say(S,msg) error({k="exit",n=code or 2,err=true},0) end vp.write(2,R.shpfx(S)..msg.."\n") error({k="exit",n=code or 2,err=true},0) end
function R.set(S,n,v)
  local x=S.vars[n]
  if S.bash then return R.bx.assign(S,n,nil,false,v) end
  if n=="PATH" then S.owncache=nil end
  if x then if x.ro then R.die(S,n..": is read only",2) end x.v=v if S.opts.allexport then x.x=true end else S.vars[n]={v=v,x=S.opts.allexport or nil} end
end
function R.sv(S,n) local v=R.get(S,n) if v==nil then if S.opts.nounset and n~="@" and n~="*" then R.die(S,n..": parameter not set",2) end return "" end return v end
local function environ(S,extra)
  local e,i={},0
  -- (not a global variable a function's reference to its own name holds meanwhile, hidden by that local: bx.upref)
  for k,v in pairs(S.vars) do if k:sub(1,1)=="\0" then v={} end if v.x and v.v~=nil and not (extra and extra[k]) and not (k=="_" and S.bash) then local t=v.s or (type(v.v)~="table" and tostring(v.v)) if t then i=i+1 e[i]=k.."="..t end end end
  -- (bash: the environment takes, for each name, the innermost variable that is exported and set: a local that is
  -- not exported, or declared and not set, hides nothing; one that is an array, empty too, is passed as nothing)
  if S.bash and S.frames and #S.frames>0 then
    local function isset(o) return o.v~=nil or (o.a and (next(o.a) or not o.decl)) or (o.A and (next(o.A) or not o.decl)) end
    for k,v in pairs(S.vars) do if not (v.x and isset(v)) and not (extra and extra[k]) and not (k=="_") then
    for f=#S.frames,1,-1 do local o=S.frames[f][k] if o~=nil then if not o then break end
      if o.x and isset(o) then if o.v~=nil and type(o.v)~="table" then i=i+1 e[i]=k.."="..(o.s or tostring(o.v)) end break end end end end end end
  if S.bash and S.dynx then for k,on in pairs(S.dynx) do if on and not S.vars[k] and not (extra and extra[k]) then local t=R.bx.dynv(S,k) if t then i=i+1 e[i]=k.."="..t end end end end
  if extra then for k,v in pairs(extra) do i=i+1 e[i]=k.."="..v end end
  -- bash: a utility of ours that runs now has its own path as _ (over a variable or assignment named _); what it
  -- starts gets its own (extra._, from R.launch)
  if S.bash and S.cmdpath and not (extra and extra._) then local j=nil for n=1,i do if e[n]:sub(1,2)=="_=" then j=n break end end
    if not j then i=i+1 j=i end e[j]="_="..S.cmdpath end
  if S.bash then for k,on in pairs(S.fexp or {}) do if on and S.funcs[k] and S.ftext and S.ftext[k] then i=i+1 e[i]="BASH_FUNC_"..k.."%%=() "..(S.fetext and S.fetext[k] or S.ftext[k]) end end end
  if S.fenv then for k,b in pairs(S.fenv) do if not (S.bash and S.fexp and S.fexp[k]) then i=i+1 e[i]="BASH_FUNC_"..k.."%%="..b end end end
  -- (what came in the environment under a name no variable can have: passed on as it came, bash)
  if S.envraw then for _,kv in ipairs(S.envraw) do local k=kv:match("^([^=]*)") if not (extra and extra[k]) then i=i+1 e[i]=kv end end end
  return e
end
-- Only our own dispatchers receive this entry. Without an '=' it cannot be
-- a variable assignment and is never exported to the command they start.
local bashpath="@dialectsh:bash-path"
local dispatches={env=true,timeout=true,xargs=true,find=true}
local function hasbashpath(list)
  for _,e in ipairs(list) do if e==bashpath then return true end end
end
local function utilenv(S,name,extra)
  local e=environ(S,extra)
  if (S.bash or S.bashpath) and dispatches[name] then e[#e+1]=bashpath end
  return e
end
-- an environment taken in by a fresh state: variables, exported; functions passed as BASH_FUNC_name%%; what names
-- neither, kept to pass on
function R.importenv(N,list) for _,kv in ipairs(list) do local k,v=kv:match("^([^=]*)=(.*)$") if k then
  if k:match("^[%a_][%w_]*$") then N.vars[k]={v=v,x=true} else local f=k:match("^BASH_FUNC_(.-)%%%%$") if f then N.fenv=N.fenv or {} N.fenv[f]=v else N.envraw=N.envraw or {} N.envraw[#N.envraw+1]=kv end end end end end
function R.envstate(S,extra) local N=R.newstate() R.importenv(N,environ(S,extra)) return N end
-- what a shell sets at startup over its environment: IFS and OPTIND (exported still when they came so), PWD when it
-- does not name the directory it is in (cwd)
function R.startvars(N,cwd)
  -- A fresh shell inherits the current ignores. Subshells copy this snapshot even across a process launch.
  N.startign={} for _,n in ipairs(vp.ignored()) do N.startign[n]=true end
  local function set(n,v) local o=N.vars[n] N.vars[n]={v=v,x=o and o.x or nil} end
  set("IFS"," \t\n") set("OPTIND","1") set("DIALECTSH_VERSION",R.VERSION)
  local pw=N.vars.PWD and N.vars.PWD.v
  -- (what was inherited, for bash: R.bashpwd)
  N.pwdin=pw N.pwdcwd=cwd N.pwdset=nil
  if not (pw and pw:sub(1,1)=="/" and not (pw.."/"):find("/%.%.?/") and (function() local x,y=vp.stat(pw),vp.stat(cwd or ".") return x and y and x.ino==y.ino and x.dev==y.dev end)()) then N.vars.PWD={v=cwd or vp.getcwd(),x=true} end
  N.cwd=N.vars.PWD.v
end
-- bash: an inherited PWD that names the working directory is kept, as it came, the shell's own name for it its canonical
-- form; one that does not gives way to the directory's real path
function R.bashpwd(N)
  if N.pwdset or N.pwdin==nil and N.pwdcwd==nil then return end N.pwdset=true
  local pw,cwd=N.pwdin,N.pwdcwd
  local function same(p) local x,y=vp.stat(p),vp.stat(cwd or ".") return x and y and x.ino==y.ino and x.dev==y.dev end
  -- (checked as written, /bin/.. the system's walk; known then by its canonical name, ., .. and repeated / gone)
  local pn=pw if pw and pw:sub(1,1)=="/" then local t={} for c in pw:gmatch("[^/]+") do if c==".." then t[#t]=nil elseif c~="." then t[#t+1]=c end end pn="/"..concat(t,"/") end
  if pn and pn:sub(1,1)=="/" and same(pw) then local o=N.vars.PWD N.vars.PWD={v=pw,x=o and o.x or true} N.cwd=pn
  else local d=(cwd and vp.realpath(cwd)) or vp.getcwd() if d then N.vars.PWD={v=d,x=true} N.cwd=d end end
end
R.environ=environ -- what a command started now gets (exported functions too)

-- word expansion -----------------------------------------------------------
-- fragments: {1,text} literal unquoted; {2,text} unquoted expansion; {3,text} quoted; {4,list} "$@"; {5,list} unquoted $@/$*
local function esc(s) return (s:gsub("[%*%?%[%]\\%-%^!]","\\%0")) end
R.esc=esc
-- (zsh: its pattern characters ~ # < > too, so quoted text stays literal under EXTENDED_GLOB and in <->)
local function zesc(s) return (s:gsub("[%*%?%[%]\\%(%)|@!%+%-%^:%.=~#<>]","\\%0")) end
local function besc(s) return (s:gsub("[%*%?%[%]\\%(%)|@!%+%-%^:%.=]","\\%0")) end -- bash: extglob operators too; : . = (no [:class:], [.x.], [=x=] made of quoted text)
local function unesc(s) return (s:gsub("\\(.)","%1")) end
local function flat(fr)
  local nest for i=1,#fr do if fr[i][1]==6 then nest=true end end
  if not nest then return fr end
  local o={} for i=1,#fr do local f=fr[i] if f[1]==6 then local g=flat(f[2]) for j=1,#g do o[#o+1]=g[j] end else o[#o+1]=f end end return o
end
-- a "..." group ({6,frags,true}) holding "$@" of no words, the rest of it empty, is nothing (bash)
local function atnone(g) local none=false local h=flat(g) for i=1,#h do local x=h[i] local t=x[1]
    if t==4 then if #x[2]>0 then return false end none=true elseif t==5 then if #x[2]>0 then return false end elseif x[2]~="" then return false end end
  return none end
function R.pword(S,n,op,colon,w,q) -- ${n-word} and friends with fragment provenance kept
  local v if n=="@" or n=="*" then if #S.pos>0 then v=R.get(S,n) end else v=R.get(S,n) end
  local null=v==nil or (colon and v=="")
  -- (quoted, an empty result is still a field: "${x:+a}" with x empty is one empty argument)
  local function qw() local r=w(S) if q then table.insert(r,1,{3,""}) end return r end
  if op=="-" then if null then return qw() end elseif op=="+" then if null then return q and {{3,""}} or {} end return qw()
  elseif op=="=" then if null then if not n:match("^[%a_][%w_]*$") then R.die(S,n..": bad variable name",2) end v=R.str(S,w(S)) R.set(S,n,v) end
  elseif null then local m=R.str(S,w(S)) R.die(S,n..": "..(m~="" and m or "parameter not set"),2) end
  if n=="@" then return {{q and 4 or 5,S.pos}} end
  return {{q and 3 or 2,v}}
end
-- bash: a word is a pattern when it has * or ?, an extglob group, or a [ with its closing ] (a lone [ is text:
-- no failglob, no nullglob); \ quotes the next character
function R.ispat(p,ext)
  local i,n=1,#p
  while i<=n do local c=p:sub(i,i)
    if c=="\\" then i=i+2
    elseif c=="*" or c=="?" then return true
    elseif ext and c:find("[+@!]") and p:sub(i+1,i+1)=="(" then return true
    elseif c=="[" then local j=i+1 -- (any ] after it: [] and [!] are patterns too)
      -- (a / before the ] ends it: in a pathname the [ is text, bash)
      while j<=n do local d=p:sub(j,j) if d=="\\" then j=j+2 elseif d=="]" then return true elseif d=="/" then break
        elseif d=="[" and p:sub(j+1,j+1):find("[:.=]") then local e=p:find(p:sub(j+1,j+1).."]",j+2,true) j=e and e+2 or j+1 else j=j+1 end end
      i=i+1
    else i=i+1 end end
  return false
end
-- glob(3) can return a bare file for a literal component after a wildcard (*/build/).
function R.shellglob(S,pat,flags)
  local g=vp.glob(pat,flags)
  if pat:sub(-1)~="/" or (S.dialect~="sh" and S.dialect~="bash") then return g end
  local dirs={}
  for _,p in ipairs(g) do
    if p:sub(-1)=="/" then dirs[#dirs+1]=p
    elseif (vp.stat(p) or {}).type=="d" then dirs[#dirs+1]=p.."/" end
  end
  return dirs
end
function R.fields(S,out,frags)
  local f1=frags[1]
  if f1 and not frags[2] and f1[1]<3 then local v=f1[2] local ifs=S.vars.IFS if ifs and ifs.n and S.bash then ifs={v=getv(S,"IFS")} end
    if v~="" and (f1[1]==1 or ifs==nil or ifs.v==" \t\n" or ifs.v==nil) and not v:find(f1[1]==1 and "[%*%?%[]" or "[%s%*%?%[]") and not (S.bash and S.shopt.extglob and v:find("[+@!]%(")) then out[#out+1]=v return out end
    if v=="[" and not ((getv(S,"IFS") or ""):find("[",1,true)) then out[#out+1]=v return out end end
  do local drop for i=1,#frags do local f=frags[i] if f[1]==6 and f[3]==true and atnone(f[2]) then drop=true end end
    if drop then local o={} for i=1,#frags do local f=frags[i] if not (f[1]==6 and f[3]==true and atnone(f[2])) then o[#o+1]=f end end frags=o end end
  frags=flat(frags)
  -- cur: list of {text,quoted}; present: field exists
  local cur,present={},false
  local function flush() if not present then return end
    local pat,plain,hasglob={}, {},false
    local ext=S.bash and S.shopt.extglob
    for i=1,#cur do local f=cur[i] plain[i]=f[1] if f[2] then pat[i]=(S.bash and besc or esc)(f[1]) else pat[i]=f[1] if f[1]:find("[%*%?%[]") or (ext and f[1]:find("[+@!]%(")) then hasglob=true end end end
    local pl=concat(plain)
    if not hasglob and ext and concat(pat):find("[+@!%*%?]%(") then hasglob=true end
    if hasglob and S.bash and not R.ispat(concat(pat),ext) then hasglob=false end
    if hasglob and not S.opts.noglob then local sh=S.bash and S.shopt local pt=concat(pat) local dot=sh and sh.dotglob and "." or nil -- (a GLOBIGNORE assignment set dotglob)
      local g if sh and R.bx.needwalk(S,pt) then g=R.bx.walkglob(S,pt,dot) else g=R.shellglob(S,pt,(dot or "")..((S.bash and not R.bx.ismb(S)) and "c" or "")) end
      if sh then g=R.bx.globpost(S,g,pt) end
      if #g>0 then for i=1,#g do out[#out+1]=g[i] end elseif sh and sh.failglob then R.bx.say(S,"no match: "..pl) error({k="abort",n=1},0) elseif not (sh and sh.nullglob) then out[#out+1]=pl end else out[#out+1]=pl end
    cur,present={},false end
  -- wsend: a field was just ended by IFS whitespace alone, at the end of an expansion: a non-whitespace IFS character
  -- that starts the next expansion belongs to the same delimiter (bash: "x " then "::y" is x, "", y)
  local wsend=false
  -- (lastsawn: the last list element ended with a non-whitespace IFS character: the boundary after it is no more)
  local lastsawn=false
  local function add(t,q) cur[#cur+1]={t,q} if q or t~="" then present=true wsend=false lastsawn=false end end
  -- lead: a list's words (unquoted $@, ${a[@]}); IFS whitespace that starts the word takes the separator after it
  -- into the same delimiter, where a string's would end an empty field (bash: " " and x with IFS=": " are one
  -- field, x; the string " :x" is two)
  local function split(s,lead)
    lastsawn=false
    local ifs=getv(S,"IFS") if ifs==nil then ifs=" \t\n" end
    if ifs=="" then if s~="" then add(s,false) end return end
    local ws,nws={},{}
    local mbm=S.bash and R.bx.ismb(S)
    -- (bash: IFS whitespace is any space character, carriage return, vertical tab and form feed too)
    do local k=1 while k<=#ifs do local c=R.chat(mbm,ifs,k) if c==" " or c=="\t" or c=="\n" or S.bash and (c=="\r" or c=="\v" or c=="\f") then ws[c]=true else nws[c]=true end k=k+#c end end
    local i,n=1,#s
    local function isws(i) return ws[s:sub(i,i)] end -- (whitespace is one byte)
    local st=i while i<=n and isws(i) do i=i+1 end
    if i>st then local had=present or #cur>0 or wsend flush() wsend=had or lead and not had end
    if wsend and i<=n then local c=R.chat(mbm,s,i) if nws[c] then i=i+#c while i<=n and isws(i) do i=i+1 end lastsawn=i>n end wsend=false end
    while i<=n do
      local a=i while i<=n do local c=R.chat(mbm,s,i) if ws[c] or nws[c] then break end i=i+#c end
      if i>a then add(s:sub(a,i-1),false) end
      if i<=n then local sawn=false
        while i<=n and isws(i) do i=i+1 end
        if i<=n then local c=R.chat(mbm,s,i) if nws[c] then sawn=true i=i+#c while i<=n and isws(i) do i=i+1 end end end
        if sawn then present=true end
        flush() wsend=not sawn lastsawn=sawn
      end
    end
  end
  for i=1,#frags do local f=frags[i] local t,v=f[1],f[2]
    if t==1 then add(v,false) elseif t==3 then add(v,true) elseif t==2 then split(v)
    elseif t==4 then for j=1,#v do if j>1 then present=true flush() end add(v[j],true) end
      if #v==0 and f[3]==nil then end
    else local c1=(S.bash or S.dialect=="sh") and #v>1 and getv(S,"IFS") c1=c1 and R.ifs1(S,c1)
      -- Keep the separators across empty elements, including when IFS starts with whitespace: with " :",
      -- the list ":", "", ":" splits like ":  :" and yields two empty fields.
      if c1 and c1~="" then split(concat(v,c1),true)
      else for j=1,#v do if j>1 then flush() wsend=not lastsawn end split(v[j],j==1) end end end end
  flush() return out
end
-- a list where one string is wanted: joined with spaces; bash joins an unquoted $* or ${a[*]} with IFS's first character
-- (f[3]: $*, joined with IFS's first character where it is not split: an assignment, a case word, a pattern; sh and bash)
local function jl(S,f) if f[3] and (S.bash or S.dialect=="sh") then local ifs=R.get(S,"IFS") return concat(f[2],R.ifs1(S,ifs)) end return concat(f[2]," ") end
function R.str(S,frags) frags=flat(frags) local o={} for i=1,#frags do local f=frags[i] if f[1]>=4 then o[i]=jl(S,f) else o[i]=f[2] end end return concat(o) end
-- the replacement of ${x/p/r}: quoted text has \ and & escaped, so an unquoted & alone stands for the match
-- (bash without patsub_replacement: the text as it is)
function R.rep(S,frags) frags=flat(frags) if S.bash and S.shopt and S.shopt.patsub_replacement==false then return R.str(S,frags) end local o={} for i=1,#frags do local f=frags[i] local v=f[1]>=4 and jl(S,f) or f[2] if f[1]==3 or f[1]==4 then o[i]=(v:gsub("[\\&]","\\%0")) else o[i]=v end end return concat(o) end
-- (third result: whether any of it was quoted)
function R.pat(S,frags,cs) frags=flat(frags) local o={} local e=S.zsh and zesc or S.bash and besc or esc local anc local hq=false for i=1,#frags do local f=frags[i] if f[1]==3 or f[1]==4 then hq=true end
    -- (case's "$@": its first word; with IFS empty or unset, the words joined by spaces, bash)
    if cs and f[1]==4 and not f[3] and type(f[2])=="table" and #f[2]>=2 and (getv(S,"IFS") or "")~="" then o[i]=e(f[2][1]) break end
    local v=f[1]>=4 and jl(S,f) or f[2] if f[1]==3 or f[1]==4 then o[i]=e(v) else o[i]=v end
    if anc==nil and v~="" then anc=(f[1]==1 or f[1]==2 or f[1]==5) and v:match("^[#%%]") or false end end
  return concat(o),anc or nil,hq end
-- an assignment's value: a list an operator made (${a[@]#p}, ${!x@}) is joined with IFS's first character, as bash does
-- (IFS empty: a [@] list is joined with spaces all the same)
local function opsep(S,f) local c=R.ifs1(S,R.get(S,"IFS")) if c=="" and not f[3] then return " " end return c end
function R.astr(S,frags) frags=flat(frags) local o={} for i=1,#frags do local f=frags[i] if f[1]>=4 then o[i]=(f.op and S.bash) and concat(f[2],opsep(S,f)) or jl(S,f) else o[i]=f[2] end end return concat(o) end
function R.pos(S) return S.pos end
function R.tilde(S,u,arg) local get=S.bash and R.bx.scalar or R.get if arg and S.opts.posix then return "~"..u end if u=="" then return get(S,"HOME") or (S.bash and vp.homedir()) or "~" end -- bash: HOME unset, the user's home from the password database
  if S.bash and (u=="+" or u=="-") then return get(S,u=="+" and "PWD" or "OLDPWD") or "~"..u end -- bash: ~+ $PWD, ~- $OLDPWD
  if S.bash and u:match("^[+-]?%d+$") then return R.bx.tildedir(S,u) or "~"..u end -- bash: the directory stack
  return vp.homedir(u) or "~"..u end
-- (bash, with no command left: each assignment traced as it is made)
function R.setall(S,l) for i=1,#l do local v=l[i][2] if type(v)=="function" then v=v(S) end if S.bash and S.opts.xtrace and type(v)=="string" then R.bx.xtasg(S,l[i][1],v) end R.set(S,l[i][1],v) end end
function R.assigns(S,l) local sv,o={},{} for i=1,#l do local n=l[i][1] local v=l[i][2] if type(v)=="function" then v=v(S) end o[i]={n,v} if sv[n]==nil then sv[n]=S.vars[n] or false end S.vars[n]={v=v,x=true} end for n,v in pairs(sv) do S.vars[n]=v or nil end return o end
-- ${n op word}: w is a thunk returning string/pattern. Returns string or nil->use word fragments
function R.param(S,n,op,colon,w)
  local v
  if n=="@" or n=="*" then v=R.get(S,n) else v=R.get(S,n) end
  local null=v==nil or (colon and v=="")
  if op=="-" then if null then return w(S) end return v
  elseif op=="=" then if null then if not n:match("^[%a_][%w_]*$") then R.die(S,n..": bad variable name",2) end v=w(S) R.set(S,n,v) end return v
  elseif op=="?" then if null then local m=w(S) R.die(S,n..": "..(m~="" and m or "parameter not set"),2) end return v
  elseif op=="+" then if null then return "" end return w(S) end
  if v==nil then if S.opts.nounset then R.die(S,n..": parameter not set",2) end v="" end
  if op=="len" then
    local loc=getv(S,"LC_ALL")
    if not loc or loc=="" then loc=getv(S,"LC_CTYPE") end
    if not loc or loc=="" then loc=getv(S,"LANG") end
    if not loc or loc=="" or loc=="C" or loc=="POSIX" then return tostring(#v) end
    return tostring(utf8.len(v) or #v)
  end
  return R.trimv(v,op,w(S))
end
function R.trimv(v,op,p)
  if op=="#" then for i=0,#v do if vp.fnmatch(p,v:sub(1,i)) then return v:sub(i+1) end end
  elseif op=="##" then for i=#v,0,-1 do if vp.fnmatch(p,v:sub(1,i)) then return v:sub(i+1) end end
  elseif op=="%" then for i=#v,0,-1 do if vp.fnmatch(p,v:sub(i+1)) then return v:sub(1,i) end end
  elseif op=="%%" then for i=0,#v do if vp.fnmatch(p,v:sub(i+1)) then return v:sub(1,i) end end end
  return v
end
-- ${@#pat} and ${*#pat}: the operator applies to each positional parameter; the fields stay apart
-- "$@" style (tag 4), unquoted (tag 5), "${*#pat}" joined by the first IFS character (tag 3)
function R.ptrim(S,n,op,w,q)
  local l={} if #S.pos>0 then local p=w(S) for i=1,#S.pos do l[i]=R.trimv(S.pos[i],op,p) end end
  if n=="@" then return {q and 4 or 5,l} end
  if q then return {3,concat(l,R.ifs1(S,getv(S,"IFS")))} end
  return {5,l,true}
end
function R.case(S,w,p) return vp.fnmatch(p,w) end

-- arithmetic: text -> closure, cached -------------------------------------
local acache,acount={},0
local function acompile(src)
  local i=1
  local function ws() i=src:find("[^ \t\n]",i) or #src+1 end
  local function peek(s) ws() return src:sub(i,i+#s-1)==s end
  local expr
  local function fail(m) error({k="arith",m=m},0) end
  local function num(S,v,d) if v==nil or v=="" then return 0 end local x=tostring(v):match("^%s*(.-)%s*$")
    local sg=1 local y=x:match("^%-(.*)") if y then sg=-1 x=y else y=x:match("^%+(.*)") if y then x=y end end
    if x:match("^0%d+$") and x:find("[89]") then fail("invalid number: "..v) end if x:match("^0[xX]%x+$") then return sg*math.tointeger(tonumber(x)) elseif x:match("^0[0-7]*$") then return sg*(tonumber(x,8) or 0) elseif x:match("^%d+$") then return sg*(math.tointeger(tonumber(x)) or math.maxinteger) end
    if d>20 then fail("variable recursion too deep: "..v) end
    return R.arith(S,tostring(v),d+1) end
  local function prim()
    ws() local c=src:sub(i,i)
    if c=="(" then i=i+1 local e=expr(0) ws() if src:sub(i,i)~=")" then fail() end i=i+1 return e end
    if c=="-" or c=="+" or c=="!" or c=="~" then i=i+1 local e=prim() if c=="-" then return function(S,d) return -e(S,d) end elseif c=="+" then return e elseif c=="!" then return function(S,d) return e(S,d)==0 and 1 or 0 end else return function(S,d) return ~e(S,d) end end end
    local t=src:match("^%d%w*",i) if t then i=i+#t if not (t:match("^0[xX]%x+$") or t:match("^%d+$")) then fail() end local n=num(nil,t) return function() return n end end
    t=src:match("^[%a_][%w_]*",i) if not t then fail() end i=i+#t ws()
    local a3,a2=src:sub(i,i+2),src:sub(i,i+1)
    local op if a3=="<<=" or a3==">>=" then op=a3 elseif a2:match("^[%+%-%*/%%&|%^]=$") then op=a2 elseif src:sub(i,i)=="=" and a2~="==" then op="=" end
    if op then i=i+#op local e=expr(1) local o=op:sub(1,-2) local f=o~="" and R.aop[o]
      return function(S,d) local r=e(S,d) if f then r=f(num(S,R.get(S,t),d),r) end R.set(S,t,tostring(r)) return r end end
    return function(S,d) local v=R.get(S,t) if v==nil and S.opts.nounset then R.die(S,t..": parameter not set",2) end return num(S,v,d) end
  end
  local prec={["||"]=2,["&&"]=3,["|"]=4,["^"]=5,["&"]=6,["=="]=7,["!="]=7,["<"]=8,[">"]=8,["<="]=8,[">="]=8,["<<"]=9,[">>"]=9,["+"]=10,["-"]=10,["*"]=11,["/"]=11,["%"]=11}
  local function op() ws() local a=src:sub(i,i+1) if prec[a] then return a end a=src:sub(i,i) if prec[a] then return a end end
  function expr(min)
    local l=prim()
    while true do local o=op()
      if o and prec[o]>=math.max(min,2) then i=i+#o local r=expr(prec[o]+1) local a=l local f=R.aop[o]
        if o=="&&" then l=function(S,d) return a(S,d)~=0 and r(S,d)~=0 and 1 or 0 end elseif o=="||" then l=function(S,d) return (a(S)~=0 or r(S,d)~=0) and 1 or 0 end else l=function(S,d) local x=a(S,d) return f(x,r(S,d)) end end
      elseif peek("?") and min<=1 then i=i+1 local a=l local y=expr(0) ws() if src:sub(i,i)~=":" then fail() end i=i+1 local z=expr(1) l=function(S,d) if a(S,d)~=0 then return y(S,d) else return z(S,d) end end
      else return l end end
  end
  ws() if i>#src then return function() return 0 end end
  local e=expr(0) ws() if i<=#src then fail() end return e
end
local function tdiv(a,b) if b==0 then error({k="arith",m="division by zero"},0) end if b==-1 then return -a end local q=a//b if q<0 and q*b~=a then q=q+1 end return q end
local function b(x) return x and 1 or 0 end
R.aop={["+"]=function(a,c) return a+c end,["-"]=function(a,c) return a-c end,["*"]=function(a,c) return a*c end,["/"]=tdiv,["%"]=function(a,c) return a-tdiv(a,c)*c end,["<<"]=function(a,c) return a<<(c&63) end,[">>"]=function(a,c) c=c&63 local r=a>>c if a<0 and c>0 then r=r|~(-1>>c) end return r end,["&"]=function(a,c) return a&c end,["|"]=function(a,c) return a|c end,["^"]=function(a,c) return a~c end,["=="]=function(a,c) return b(a==c) end,["!="]=function(a,c) return b(a~=c) end,["<"]=function(a,c) return b(a<c) end,[">"]=function(a,c) return b(a>c) end,["<="]=function(a,c) return b(a<=c) end,[">="]=function(a,c) return b(a>=c) end}
function R.arith(S,src,d)
  local f=acache[src]
  if not f then local ok ok,f=pcall(acompile,src) if not ok then R.die(S,"arithmetic syntax error: "..src,2) end if acount>=4096 then acache,acount={},0 end acount=acount+1 acache[src]=f end
  local ok,r=pcall(f,S,d or 0) if ok then return r end
  if type(r)=="table" and r.k~="arith" then error(r,0) end
  R.die(S,"arithmetic: "..(type(r)=="table" and r.m or "invalid expression: "..src),2)
end

-- hooks: every command passes here after expansion, whatever the dialect
R.hooks={} local hooks={} -- the policy file fills R.hooks while it loads; then the list is fixed for the process
local strictinterp=false -- R.strictinterp=true in the policy: refuse a script whose foreign interpreter opens it by name
-- R.hostfallback=true in the policy: a call a built-in utility does not support may go to the host's program of that
-- name, asked as an external command with ev.fallback set; without it such a call fails (R.nohost)
local hostfallback=false
-- event kinds (spec/16 §9.1); events: the ones the policy declares
local EVKINDS={exec=true,open=true,look=true,fs=true,net=true}
local events={}
-- R.limits (spec/16 §1, §6.7): the library write budget of untrusted scripts, their number of live strands, the memory
-- untrusted code or code under a policy may hold besides the main state (the run account, core/acct.h) and SQLite's
-- part of it, checked at load, kept here (strands and memory: in C), removed from R
local writelimit,sqlmemory=1<<30,256<<20
local function limitsload(text)
  local l=R.limits R.limits=nil
  if not text or l==nil then return end
  if type(l)~="table" then error("R.limits is a table: R.limits = {write = 1 << 30, memory = 512 << 20, sqlmemory = 256 << 20, strands = 1000}",0) end
  for k,v in pairs(l) do
    if k~="write" and k~="memory" and k~="sqlmemory" and k~="strands" then error("R.limits: unknown limit '"..tostring(k).."'; the limits are write, memory, sqlmemory and strands",0) end
    if (k=="write" or k=="memory" or k=="sqlmemory") and (math.type(v)~="integer" or v<0) then error("R.limits."..k.." is a number of bytes (an integer, 0 or more)",0) end
    if k=="strands" and (math.type(v)~="integer" or v<1 or v>0x7fffffff) then error("R.limits.strands is a number of live strands (an integer, 1 or more)",0) end end
  if l.write then writelimit=l.write end
  if l.sqlmemory then sqlmemory=l.sqlmemory end
  if l.strands then vp.strandlimit(l.strands) end
  if l.memory then vp.memlimit(l.memory) end end
-- the byte budget of what the library writes for an untrusted script (File API, codec streams), every strand together
function R.writelimit() return writelimit end
-- the bytes SQLite may hold at once for untrusted code or code under a policy, every connection and strand together
function R.sqlmemory() return sqlmemory end
-- R.net (spec/16 §5.3): the declarative network list, checked at load (lib/rt/netpol.lua), kept here, removed from R
local netrules
local function netload(text)
  local t=R.net R.net=nil
  if not text or t==nil then return end
  if not events.net then error("R.net is set, but \"net\" is not in R.events: declare it, R.events = {\"exec\", \"open\", \"net\"}",0) end
  netrules=R.need("netpol").load(t) end
function R.netrules() return netrules end
-- R.env = {startonly = {"NAME", "PREFIX*"}} (spec/06): more names a child gets only with our start value, beside
-- the built-in ones; checked at load, handed to C once, removed from R
local function envload(text)
  local t=R.env R.env=nil
  if not text or t==nil then return end
  if type(t)~="table" then error("R.env is a table: R.env = {startonly = {\"MY_PROXY\", \"CORP_*\"}}",0) end
  for k in pairs(t) do if k~="startonly" then error("R.env: unknown key '"..tostring(k).."'; the keys are startonly",0) end end
  local s=t.startonly if s==nil then return end
  if type(s)~="table" then error("R.env.startonly is a list of names: {\"MY_PROXY\", \"CORP_*\"}",0) end
  local n=0 for _ in pairs(s) do n=n+1 end
  for i=1,n do local x=s[i]
    if type(x)~="string" or not x:match("^[%a_][%w_]*%*?$") then error(x==nil and "R.env.startonly is a list without holes" or "R.env.startonly: '"..tostring(x).."' is not a variable name or a prefix ending in *",0) end end
  vp.startonly(s) end
-- how an operation of a kind is treated: "ask" (the hooks), "allow" (without asking) or "deny" (with the reason)
function R.eventmode(kind)
  if not EVKINDS[kind] then error("unknown event kind '"..tostring(kind).."'",2) end
  if #hooks==0 then if kind=="net" and vp.untrusted() then return "deny","denied: an untrusted session without a policy has no network" end return "allow" end
  if events[kind] then return "ask" end
  if R.trustmode=="cooperative" or kind=="look" then return "allow" end
  return "deny","denied: the policy does not declare '"..kind.."' (R.events)" end
-- under a policy a call our built-in utility does not support is refused, not handed to the host's program of that
-- name: that program's opens and launches are outside the hooks, so the rules the policy sets for the built-in would
-- not hold (R.hostfallback=true opts in). -> true after the message: the caller fails with status 2
function R.nohost(S,name) if #hooks==0 or hostfallback then return false end
  vp.write(2,name..": option or input not supported by the built-in "..name.." (under a policy the host's "..name.." is not run in its place; run it by its path if the policy allows that)\n") return true end
function __policy(text,name) __policy=nil
  if text then local f,e=load(text,"@"..name,"t") if not f then error(e,0) end f() end
  local n=0 for k,f in pairs(R.hooks) do n=n+1 if math.type(k)~="integer" or type(f)~="function" then error("hooks are a list of functions",0) end end
  if text and n==0 then error("the policy has no hook",0) end
  if text and R.dshlevel~=nil and R.dshlevel~=2 and R.dshlevel~=3 then error("R.dshlevel is 2 or 3",0) end R.dshlevel=text and R.dshlevel or nil -- level of untrusted dsh the policy asks for (spec/10-dsh.md)
  for i=1,n do hooks[i]=R.hooks[i] or error("hooks are a list without holes",0) end
  strictinterp=text~=nil and R.strictinterp==true R.strictinterp=nil
  if text and R.hostfallback~=nil and type(R.hostfallback)~="boolean" then error("R.hostfallback is true or false",0) end
  hostfallback=text~=nil and R.hostfallback==true R.hostfallback=nil
  -- the event kinds the hooks understand (spec/16 §9.1): read once, kept here, removed from R; none given is the old set
  if text and R.events~=nil then if type(R.events)~="table" then error("R.events is a list of event kinds",0) end
    local k=0 for _ in pairs(R.events) do k=k+1 end
    for i=1,k do local e=R.events[i] if not EVKINDS[e] then error(e==nil and "R.events is a list of names, without holes: {\"exec\", \"open\"}" or "R.events: unknown event kind '"..tostring(e).."'; the kinds are exec, open, look, fs, net",0) end events[e]=true end
    -- every command, a builtin too, is an exec event: a list without it would refuse them all
    if not events.exec then error("R.events: declare \"exec\": every command is an exec event, and the hooks are asked for it",0) end
  elseif text then events.exec,events.open=true,true end
  R.events=nil
  limitsload(text)
  netload(text)
  envload(text)
  -- the trust mode is chosen here, once, before any prompt, script or dialect is picked: a policy makes the session
  -- untrusted (no Lua dialect, no dsh prompt, dsh at the policy's level) unless it says R.cooperative = true: trusted
  -- code runs and the hooks audit what passes R.exec (spec/06). A child loads the same sealed policy: the same choice
  if text then local coop=R.cooperative==true R.cooperative=nil R.trustmode=coop and "cooperative" or "untrusted"
    if not coop then vp.untrusted(R.dshlevel==3 and 3 or true) end end
  R.hooks=setmetatable({},{__len=function() return #hooks end,__newindex=function() error("policy is fixed",2) end,__metatable=false}) end
-- the fields of each event kind (docs/architecture.md, Event fields). A field that the event does not carry this time, or that only
-- another kind has (ev.name on an open), reads as nil, so a hook may test any field of any kind; a name no event has
-- (a misspelt or guessed field: ev.resolved for ev.real) is an error, and a failing hook denies, so the rule fails
-- closed and says why instead of never matching
local EVFIELDS={exec="kind name argv cmd path real interp fallback ins cwd env",open="kind path real mode excl tmp utility cwd",
  look="kind op path real cwd",fs="kind op path real to toReal mode cwd",net="kind phase method url scheme host port path ip proxy cwd"}
local EVANY={} for k,v in pairs(EVFIELDS) do local t={list=v:gsub(" ",", ")} for f in v:gmatch("%S+") do t[f]=true EVANY[f]=true end EVFIELDS[k]=t end
-- cwd and env are built when a hook looks: the directory, and for an exec the environment the command gets
local function lazy(S,extra,rec) return {__index=function(t,k) local v
  if k=="cwd" then v=vp.getcwd() elseif k=="env" and t.kind=="exec" then
    -- A shell script run in a strand keeps the shell environment. A process gets childenv's adjustments.
    if rec then
      local kind=rec.unread and "elf" or R.shebang(t.path,rec.head,S)
      if kind~="sh" and kind~="bash" and kind~="text" then
        rec.env=rec.env or (S.execopt and S.execopt.c and {} or environ(S,extra))
        v=vp.childenv(rec.ipath or t.path,nil,rec.env,rec.ifd or rec.fd)
      end
    end
    if not v then v={} for _,x in ipairs(environ(S,extra)) do local n,y=x:match("^([^=]*)=(.*)$") v[n]=y end end
  else
    local f=EVFIELDS[rawget(t,"kind")] if not f or EVANY[k] then return nil end
    local w=debug.getinfo(2,"Sl") w=w and w.currentline>0 and w.short_src..":"..w.currentline..": " or ""
    error({k="evfield",msg=w.."the "..t.kind.." event has no field '"..tostring(k).."'; its fields are "..f.list},0) end
  rawset(t,k,v) return v end} end
-- a field no event has is told once per message where the denial itself does not carry the reason
-- (an open by a utility or a redirection, a glob); an exec's and the File API's denials name it already (told)
local hooksaid={}
-- every hook is asked, each with its own copy; any deny wins, then a status, then the last rewrite
local function hook(S,ev,extra,told,rec)
  if #hooks==0 then return end local mt=lazy(S,extra,rec) if not ev.name and ev.argv then ev.name=tostring(ev.argv[1]):match("[^/]*$") end
  local st,av for i=1,#hooks do local c={} for k,v in pairs(ev) do c[k]=v end if ev.argv then c.argv=table.move(ev.argv,1,#ev.argv,1,{}) end
    if ev.ins then c.ins=table.move(ev.ins,1,#ev.ins,1,{}) end setmetatable(c,mt)
    -- a hook is charged to the run account but never refused for memory (core/acct.h)
    local mf=vp.memforce(true) local ok,r=pcall(hooks[i],S,c) vp.memforce(mf)
    if not ok then if type(r)=="table" and (r.k=="sig" or r.k=="cancel") then error(r,0) end
      local why="hook failed: "..(type(r)=="table" and tostring(r.msg or r.m or r.k) or tostring(r))
      if type(r)=="table" and r.k=="evfield" and not told and ev.kind~="exec" and not hooksaid[why] then hooksaid[why]=true vp.write(2,"dialectsh: policy "..why.."\n") end
      return {deny=true,why=why} end
    if r then -- an answer that is not understood is a denial
      local known=type(r)=="table" and (r.deny~=nil or math.type(r.status)=="integer" or (type(r.argv)=="table" and #r.argv>0))
      if known and r.argv then for _,x in ipairs(r.argv) do if type(x)~="string" or x:find("\0",1,true) then known=false end end end
      if not known then return {deny=true,why="answer not understood"} end
      if r.deny then return r elseif r.status then st=st or r elseif r.argv then av=r end end end
  return st or av end
R.hook=hook
-- the File API's events (spec/16 §3.2: open, look, fs; the caller asked R.eventmode first): nil when it may go on,
-- else the text of the denial
function R.fileask(S,ev) local em,why=R.eventmode(ev.kind) if em=="allow" then return nil end if em=="deny" then return why end
  local v=hook(S,ev,nil,true) if not v then return nil end
  if v.deny then return "denied by policy"..(type(v.why)=="string" and ": "..v.why or "") end
  return "denied: the policy answered a file event with a status or argv (a file event is allowed or denied)" end

-- open record: with a policy, a path is followed once; the hook sees where it leads and exactly that is opened. nil,true = denied
-- a copy of a descriptor; false when it is closed. No room is an error, never "closed"
local function save(S,n) local h,e,no=vp.save(n) if h then return h end if no==9 then return false end R.die(S or {},"descriptor "..n..": "..tostring(e),2) end
-- a utility opens a file (called from its thread, in a state of its own): true = denied
function __openhook(path,real,mode,excl) local em=R.eventmode("open") if em~="ask" then return em=="deny" end return hook(R.cur or R.newstate(),{kind="open",path=path,real=real,mode=mode,excl=excl or nil,utility=true})~=nil end
-- the event's mode for each open mode of vp.open: x (exclusive) and p (private, new) create, so they are writes; a
-- mode not listed opens for reading and writing (vp.c openm), so it is asked as "<>"; a policy never sees no mode
local OPN={r="<",w=">",a=">>",C=">",x=">",p=">",["+"]="<>"}
local function opmode(m,op) return op or OPN[m] or "<>" end
-- a path that does not resolve (a missing directory, a file where a directory should be): the policy is asked about
-- where it would lead before the failure shows (nil,true when denied), so a denied tree reads as denied throughout;
-- vp.lexreal false (where it leads cannot be told) is refused, nil (the path names nothing) has nothing to ask
local function askfail(S,path,op,e,no) local real=vp.lexreal(path)
  if real == false or (real and hook(S,{kind="open",path=path,real=real,mode=op})) then return nil,true end return nil,e,no end
-- an open interrupted by a signal (a fifo waiting for its other end): the traps run, then it is tried again (bash)
local function vopen(S,path,m) while true do local h,e,no=vp.open(path,m) if h or no~=4 or not S then return h,e,no end R.checksig(S) end end
function R.open(S,path,m,op)
  if #hooks==0 then return vopen(S,path,m) end
  -- a kind the policy does not declare (R.events): refused untrusted, not asked in a cooperative session
  local em=R.eventmode("open") if em=="deny" then return nil,true elseif em=="allow" then return vopen(S,path,m) end
  op=opmode(m,op)
  -- (an exclusive create never goes through a link: the name itself is asked about, and exists)
  local d,base,real=vp.openrec(path,(m=="x" or m=="p") and "n" or m=="C")
  if d==nil then return askfail(S,path,op,base,real) end
  local okh,v=pcall(hook,S,{kind="open",path=path,real=real or path,mode=op,excl=(m=="x" or m=="p") or nil})
  if not okh then if d then vp.close(d) end error(v,0) end
  if v then if d then vp.close(d) end return nil,true end
  if not d then return vopen(S,path,m) end
  local h,e,no if base then h,e,no=vp.openat(d,base,m) else h,e,no=vp.openheld(d,m) end vp.close(d) return h,e,no end
-- an open event for path with no open after it (op: "<", ">", "<>"); a link there is the name, not its target.
-- true, nil,true when denied, or nil and the reason
function R.askopen(S,path,op)
  if #hooks==0 then return true end
  op=op or "<>"
  local em=R.eventmode("open") if em=="deny" then return nil,true elseif em=="allow" then return true end
  local par,bn=path:match("^(.*)/([^/]*)$") if not par then par,bn=".",path elseif par=="" then par="/" end
  local d,e,real=vp.openrec(par) if d==nil then return askfail(S,path,op,e) end if d then vp.close(d) end
  if hook(S,{kind="open",path=path,real=(real and real:gsub("/$","").."/"..bn) or path,mode=op}) then return nil,true end
  return true end
-- a utility will remove or replace what is at path (unzip -o, zstd -f, zip's new archive): with a policy, asked first
-- as a write of that name. true, or nil and the reason
function R.askreplace(S,path) local ok,e=R.askopen(S,path,">") if e==true then return nil,"Permission denied",13 end return ok,e end
-- a new file without a name (O_TMPFILE, 0600) in directory dir, open for reading and writing: a descriptor, nil,true
-- when denied, or nil and the reason. With a policy (ask = true: io.tmpfile) the directory is held and asked about
-- once, as an exclusive write {path = dir/, real = where it leads/, mode = ">", excl = true, tmp = true}, and the file
-- is made in the held directory. No name is made, so nothing is removed by name. Under a policy a file system that
-- cannot hold unnamed files is an error, never a named file; without one the runtime's own spool files fall back to a
-- named file removed at once (vp.tmpopen)
local NOTMP={[95]=true,[21]=true,[22]=true}
function R.opentmp(S,dir,ask)
  local pol=#hooks>0
  local function bad(e,no) if pol and NOTMP[no] then return nil,dir.." cannot hold unnamed files (O_TMPFILE); set TMPDIR to a local file system",no end return nil,e,no end
  local em=pol and ask and R.eventmode("open")
  if em=="deny" then return nil,true end
  if em~="ask" then local h,e,no=vp.tmpopen(dir,not pol) if h then return h end return bad(e,no) end
  local d,base,real=vp.openrec(dir,true)
  if d==nil then return askfail(S,dir.."/",">",base,real) end
  if d==false then return nil,"Not a directory",20 end
  local okh,v=pcall(hook,S,{kind="open",path=dir:gsub("/*$","").."/",real=real:gsub("/*$","").."/",mode=">",excl=true,tmp=true})
  if not okh then vp.close(d) error(v,0) end
  if v then vp.close(d) return nil,true end
  if base then vp.close(d) return nil,"No such file or directory",2 end
  local h,e,no=vp.tmpopen(d) vp.close(d) if h then return h end return bad(e,no) end
-- the runtime's own spool file (a funsub's output, a captured job's): a write and a read descriptor of one new file
-- without a name in dir, each with its own offset, made by the runtime and not asked about. nil and the reason
function R.tmpfds(dir) local w,e,no=R.opentmp(nil,dir,false) if not w then return nil,e,no end
  local r r,e,no=vp.openheld(w,"r") if not r then vp.close(w) return nil,e,no end return w,r end

-- redirections --------------------------------------------------------------
-- rd: {{fd,op,target}...}; ops: < > >> >| <> <& >& heredoc
local function redir1(S,r,undo)
  local fd,op,t=r[1],r[2],r[3]
  if type(t)=="function" then local e t,e=t(S) if t==nil then return nil,e end end -- nil,message: the word was refused (ambiguous)
  -- (a {var} one's descriptor, found once its word is expanded: see fdvars in rt/bash.lua)
  if type(fd)=="function" then local e fd,e=fd(S,t,r) if not fd then return nil,e end end
  -- (bash's >&word, its word expanded only now, after the redirections before it: a number is a descriptor
  -- (blanks around it allowed; none: a bad descriptor), another word a file for the output and the errors)
  if op==">&?" then
    -- (a number and -: the descriptor moved, bash)
    if t:match("^%s*%d+%s*$") or t:match("^%d+%-$") or t=="-" or t=="" then op=">&"
    else local ok,e=redir1(S,{1,">",t},undo) if not ok then return ok,e end return redir1(S,{2,">&","1"},undo) end end
  if fd>=512 then return nil,fd..": descriptors from 512 are reserved" end
  do local so=vp.rlimit(7) if so>=0 then -- the open-files limit ulimit set
    local dup=op=="<&" or op==">&"
    if S.bash and not dup and op~="<<" and so<=3 then return nil,tostring(t)..": Too many open files" end
    if fd>=so then return nil,((S.bash and dup and t~="-" and not t:match("%-$")) and t or fd)..": Bad file descriptor" end end end
  if undo and not r.keep then local s=save(R.cur,fd) undo[#undo+1]={fd,s} end -- (keep: a {var} descriptor, open after the command)
  if op=="<&" or op==">&" then
    if t=="-" then vp.close(fd) return true end
    -- bash: a word written as not one literal names the descriptor redirected when it is bad, but the word for >& on 1
    -- and <& on 0 (r[4]: as written; not a {var}'s)
    local function bad() if not S.bash then return t end if r[4] and not r.vn and not (op==">&" and fd==1 or op=="<&" and fd==0) then return fd end return not r.vn and r[4] or t end
    local mv=S.bash and t:match("^(%d+)%-$") -- bash: >&N- moves N, also when N came from an expansion; - itself must be written
    if mv and r[4] and not r[4]:match("%-$") then return nil,(r.vn or t)..": ambiguous redirect" end
    -- (a number past what a descriptor can be: bad; bash names the one being moved then, else the one it came from)
    if mv then local m=math.tointeger(tonumber(mv)) if not m or m>2147483647 then return nil,fd..": Bad file descriptor" end
      if m==fd then return true end
      -- (bash puts N back after the command, also when it was moved to a {var}'s)
      if undo and vp.dup2(m,m) then undo[#undo+1]={m,save(R.cur,m)} end
      if not vp.dup2(m,fd) then return nil,(S.bash and mv or fd)..": Bad file descriptor" end vp.close(m) return true end
    -- bash: a word other than a number is ambiguous, blanks around one too (none: a bad descriptor); a bad
    -- descriptor is named as its word was written
    local n if S.bash then n=tonumber(t:match("^%d+$")) else n=tonumber(t) end
    if not n then if not S.bash then return nil,t..": bad file descriptor" end
      if t=="" then return nil,bad()..": Bad file descriptor" end return nil,(r.vn or t)..": ambiguous redirect" end
    -- (a number past what a descriptor can be: bad; bash names the descriptor redirected, but the word for >& on 1 and <& on 0)
    if n and (math.type(n)~="integer" or n>2147483647) then
      if not S.bash then return nil,t..": bad file descriptor" end
      if t:find("%s") then return nil,t..": ambiguous redirect" end
      return nil,((op==">&" and fd==1 or op=="<&" and fd==0) and (r[4] or t) or fd)..": Bad file descriptor" end
    if n==fd then if not vp.save then end return true end
    if not vp.dup2(n,fd) then return nil,bad()..": Bad file descriptor" end return true end
  local h,e
  -- (an empty document: /dev/null, bash)
  if op=="<<" and t=="" and S.bash then h,e=vp.open("/dev/null","r")
  elseif op=="<<" then local rr,ww=vp.pipe()
    -- (a pipe when the text fits it, as bash makes: up to its capacity, 64 KiB; one that takes less, never waited on,
    -- gives way to a file)
    local put=rr and #t<=65536 and vp.nonblock(ww) and (#t==0 or vp.writesome(ww,t)==#t)
    if put then vp.close(ww) h=rr
    else if rr then vp.close(rr) vp.close(ww) end h,e=vp.textfd(t) end
  else
    local m=op=="<" and "r" or op==">" and S.opts.noclobber and "C" or op==">>" and "a" or op=="<>" and "+" or "w"
    
    -- (bash: /dev/tcp/HOST/PORT and /dev/udp/HOST/PORT are a connected socket; not under a policy)
    local net,nh,np=nil if S.bash then net,nh,np=t:match("^/dev/(%l%l%l)/([^/]+)/([^/]+)$") if net~="tcp" and net~="udp" then net=nil end end
    if net and #hooks>0 then return nil,t..": denied by policy" elseif net then local _,unres h,e,_,unres=vp.inet(nh,np,net=="udp")
      -- (bash tells what failed first: the name, with its line, or the connection, without)
      if unres then R.bx.say(S,unres..": "..tostring(e)) e="Invalid argument" elseif not h and e~=true and not vp.untrusted() then vp.write(2,S.arg0..": connect: "..tostring(e).."\n") end
    else h,e=R.open(S,t,m,op) end
    if e==true then return nil,t..": denied by policy" end if not h and m=="C" and S.bash and tostring(e):find("exists") then e="cannot overwrite existing file" end end
  if not h then return nil,t..": "..tostring(e) end
  if h==fd then vp.adopt(fd) return true end
  vp.dup2(h,fd) vp.close(h) return true
end
R.redir1=redir1
local function undoall(u) for i=#u,1,-1 do local f,s=u[i][1],u[i][2] if s then vp.dup2(s,f) vp.close(s) else vp.close(f) end end end
-- redirections in force: R.simple and R.with push their undo lists. In a bash string context (S.sctx, see rt/bash.lua)
-- exit undoes those made at the current function depth before the EXIT trap runs
local function rdpush(S,u,cmd) local st=S.rdu if not st then st={} S.rdu=st end st[#st+1]={u=u,d=S.frames and #S.frames or 0,cmd=cmd} return #st end
local function rdpop(S,n) local st=S.rdu if st then for i=#st,n,-1 do st[i]=nil end end end
-- (all: set -e leaving from inside a function: the calls' own redirections are undone too, not a group's, bash)
function R.exitundo(S,all) local st,d=S.rdu,#S.frames if not (st and S.sctx and (d==0 or all)) then return end -- inside a function bash keeps them
  for i=#st,1,-1 do local e=st[i] if (all and e.cmd) or (not all and e.d==d) then undoall(e.u) for k=#e.u,1,-1 do e.u[k]=nil end end end end
-- (a failure already told: e false; its status in S.rdst, which R.rdfail takes, else 1)
-- (an error raised in expanding a redirection's word is marked inrd: bash contains it in a command it forks)
local function redir1m(S,r,undo) local okp,ok,e=pcall(redir1,S,r,undo) if not okp then if type(ok)=="table" then ok.inrd=true end error(ok,0) end return ok,e end
-- (bash: a redirection's word is expanded without the exemption from set -e of a tested command: < <(false; x)
-- stops at false there, as a substitution in a here-string does under inherit_errexit)
function R.redirs(S,list,undo) if S.bash and (S.noerr or 0)>0 then local ne=S.noerr S.noerr=0 local ok,a,b=pcall(R.redirs0,S,list,undo) S.noerr=ne if not ok then error(a,0) end return a,b end return R.redirs0(S,list,undo) end
-- (after: what follows a redirection made, a {var}'s assignment; false,message: it failed)
function R.redirs0(S,list,undo) S.rdst=nil for i=1,#list do local ok,e=redir1m(S,list[i],undo) if ok and list[i].after then local a,m=list[i].after(S) if a==false then ok,e=false,m end end if not ok then if e==false then elseif S.bash then R.bx.say(S,e) else vp.write(2,R.shpfx(S)..e.."\n") end return false end end return true end
function R.rdfail(S) local n=S.rdst or 1 S.rdst=nil return n end
function R.with(S,list,fn) -- compound command with redirections
  -- (S.wordless: the redirections of a command of no words, whose failure leaves _ empty before an ERR trap, bash)
  local wl=S.wordless S.wordless=nil
  local u={} local okr,res=pcall(R.redirs,S,list,u) if not okr then undoall(u) error(res,0) end if not res then undoall(u) if wl then S.lastarg=nil S.pendlast=nil end return R.status(S,R.rdfail(S)) end
  local k=rdpush(S,u) local ok,e=pcall(fn,S) rdpop(S,k) undoall(u) if not ok then error(e,0) end return S.st
end

-- status & errexit ----------------------------------------------------------
-- (zsh: ERR_RETURN in a function counts from where the function was called: a function tested by if still returns at a
-- failure, S.zerrbase)
function R.status(S,n) local pf=S.psfresh S.st=n S.nost=nil local pl=S.pendlast if pl then S.lastarg=pl[2] S.pendlast=nil end local ne=S.noerrst S.noerrst=nil if n~=0 and S.traps.ERR and not ne and S.noerr==0 and not S.inerr and S.noerrt~=S.depth and (S.depth==0 or S.bash) then S.inerr=true if pl then S.errfor=pl[1] end local l=S.traps.ERR local tp,ps,ots=S.trapping,S.pipestatus,S.trapst S.trapst={n,S.depth} if not S.psfresh then S.pipestatus=nil end S.trapping=true S.xlev=(S.xlev or 0)+1 local ok,e=pcall(R.eval,S,l,nil,"trap",S.line) S.xlev=S.xlev-1 S.trapping=tp S.pipestatus=ps S.trapst=ots S.inerr=nil S.st=n if not ok and not (S.bash and type(e)=="table" and (e.k=="break" or e.k=="cont") and S.opts.errexit and S.noerr==0) then error(e,0) end end S.psfresh=nil if n~=0 and S.zsh and S.noerr==(S.zerrbase or 0) and not S.trapping and R.bx.Z.opt(S,"errreturn") then if S.depth>0 then error({k="ret",n=n},0) end error({k="exit",n=n,ee=true},0) end if n~=0 and S.opts.errexit and S.noerr==0 then if S.bash and S.depth>0 then if not pf then S.pipestatus=nil end n=R.bx.errexittrap(S,n) end error({k="exit",n=n,ee=true},0) end if S.trapq then R.runtraps(S) end return n end
function R.cond(S,fn) S.noerr=S.noerr+1 local ok,e=pcall(fn,S) S.noerr=S.noerr-1 if not ok then error(e,0) end return S.st==0 end
-- a builtin's output: a failed write is kept for the command (bash reports it once the builtin is done)
function R.out(t) local ok,e,no=vp.write(1,t) if not ok then local S=R.cur if S and not S.wfail then S.wfail={e,no} end end return ok,e,no end
-- sh: a builtin's output that could not be written is told, and the builtin fails (a closed pipe: as before, the signal tells)
function R.shwfail(S,name) local w=S.wfail S.wfail=nil if w[2]==32 then return 1 end R.say(S,name..": write error: "..tostring(w[1])) return 1 end
function R.loop(S,body) -- returns true to stop
  S.loops=(S.loops or 0)+1 local ok,e=pcall(body,S) S.loops=S.loops-1
  if ok then return false end
  -- (a jump out of every loop by a failed break or continue, bash: the loop fails, errexit as for a command, no ERR trap)
  if type(e)=="table" and (e.k=="break" or e.k=="cont") and e.fail and not (e.n>1 and S.loops>0) then S.noerrst=true R.status(S,S.st or 1) return true end
  if type(e)=="table" then if e.k=="break" then if e.n>1 and S.loops>0 then throw("break",e.n-1) end return true
    elseif e.k=="cont" then if e.n>1 and S.loops>0 then throw("cont",e.n-1) end return false end end
  error(e,0)
end

-- strands ---------------------------------------------------------------------
-- (ptraps: the traps trap -p shows in a subshell until one is set there; a nested one keeps showing the first's)
local function statecopy(S) -- what a subshell inherits
  -- (an ignored signal stays ignored; DEBUG, ERR and RETURN are no signals: only errtrace and functrace keep them, bash)
  local tr={} for k,v in pairs(S.traps) do if v=="" and not (S.bash and (k=="ERR" or k=="DEBUG" or k=="RETURN")) then tr[k]="" end end
  if S.bash then if S.opts.errtrace then tr.ERR=S.traps.ERR end if S.opts.functrace then tr.DEBUG=S.traps.DEBUG tr.RETURN=S.traps.RETURN end end
  -- (trap -p there shows the parent's until a trap is set; in a function not traced, without its DEBUG and RETURN, bash)
  local keep,pt=S.traps,S.ptraps local ptab=pt or keep
  -- (what the function sees: X.trapview, a RETURN trap it set itself among them)
  if S.bash and not pt and S.dbgoff and (keep.DEBUG or keep.RETURN) then ptab=R.bx.trapview(S) end
  S.ptraps=not S.noptraps and ptab or nil S.noptraps=nil S.traps=tr local j=S.jobs S.jobs={} local tq=S.trapq S.trapq=nil
  local pj,nj,pc,pp,jc,jp=S.pjobs,S.nojobs,S.pjcur,S.pjprev,S.jcur,S.jprev S.nojobs=nil S.jcur=nil S.jprev=nil
  local psj,psl,cps,bgs=S.psubj,S.psublast,S.coprocs,S.bgst S.psubj=nil S.psublast=nil S.coprocs=nil S.bgst=nil -- the parent's process substitutions, coprocs and ended jobs are not the subshell's children (a coproc's variables stay)
  local da,il=S.darr,S.inlast S.darr=nil S.inlast=nil
  -- (a ( ) in a trap is no trap's: $BASH_COMMAND is its commands'; a $( )'s stays the trap's, bash)
  local trg=S.trapping if S.inparen then S.trapping=nil end
  local itr,its=S.intrap,S.trapst S.intrap=nil if S.droptrapst then S.trapst=nil end S.droptrapst=nil -- (trapst stays but in ( ): exit there gives the status before the trap, bash) the running command's deferred declare arguments (closures) stay with it
  if nj then S.pjobs=nil elseif #j>0 then S.pjobs=j S.pjcur=jc S.pjprev=jp for _,x in ipairs(j) do if not x.st then local st,_,sg=vp.wait(x.id,true) if st then x.st,x.sig=st,sg end end x.pstop=not x.st and vp.stopped(x.id) end end -- bash: `jobs` in $( ) or a pipe lists the parent's jobs (stopped as they are now)
  return S,function() S.traps=keep S.ptraps=pt S.jobs=j S.trapq=tq S.pjobs=pj S.pjcur=pc S.pjprev=pp S.jcur=jc S.jprev=jp S.darr=da S.inlast=il S.psubj=psj S.psublast=psl S.coprocs=cps S.bgst=bgs S.intrap=itr S.trapst=its S.trapping=trg end
end
-- strand code is a function (generated or runtime code: dumped, loaded in the generated-code environment) or a
-- runtime worker made by R.worker(text), which runs with the runtime's globals. Plain text is refused: what
-- generated code hands over (a faulty frontend's string) must not run with more than generated code may
-- need: what the worker uses, loaded while the strand sets itself up (no memory for it is a failed launch, not a
-- strand that started and failed): names of runtime libraries (R.need), "fe:NAME" a dialect's frontend, "fe" the
-- frontend of the state's own dialect
local WORKERS=setmetatable({},{__mode="k"}) local WTEXT,WNEED={},setmetatable({},{__mode="k"})
function R.worker(text,need) local w=WTEXT[text] if not w then w={} WORKERS[w]=text WTEXT[text]=w WNEED[w]=need end return w end
-- reserve: a pipeline stage; the launch also takes a strand slot for its command and charges its environment, so
-- nothing the stage does after can fail the launch (spec/16 S6): a later failure is the stage's outcome, at wait
-- pg: a job of monitor mode, in its own process group; fds: list of {from,to}; code must be upvalue-free; hold: it waits for vp.go(id)
function R.strand(S,fn,fds,bg,args,hold,pg,reserve)
  local code if type(fn)=="function" then code=string.dump(fn) elseif type(fn)=="table" and WORKERS[fn] then code=WORKERS[fn] else error("strand code must be a function or a runtime worker",2) end
  local nup=type(fn)=="function" and debug.getinfo(fn,"u").nups or 0
  if nup>1 or (nup==1 and debug.getupvalue(fn,1)~="_ENV") then error("strand body captures locals",2) end
  -- statecopy swaps the traps out until restore: a trapped signal taken meanwhile would find none, so signals wait
  -- (KILL excepted) and are taken at the next hook after. What can fail runs before the state is changed, or under
  -- pcall, so an error leaves the caller's traps and mask as they were
  R.chunkflush()
  local m=vp.mask(1)
  -- (S.bgnull: only the job being launched takes it; a strand it starts for an expansion does not)
  local bn=S.bgnull S.bgnull=bn=="launch" or nil
  local oks,_,restore=pcall(statecopy,S)
  if not oks then S.bgnull=bn vp.mask(m) error(_,0) end
  -- the strand's own redirections start empty: the copied undo lists name descriptors of the parent's commands
  local rdu=S.rdu S.rdu=nil S.strandfds=fds S.strandneed=WNEED[fn] local okc,id,e=pcall(vp.strand,code,S,bg,args,hold,pg,reserve and environ or nil,S.keeploops=="c" and not bg) S.strandfds=nil S.strandneed=nil S.rdu=rdu restore() S.bgnull=bn vp.mask(m)
  if not okc then error(id,0) end
  -- R.softstrand (the dsh library's commands): no strand is the command's failure, raised to the script (catchable)
  if not id then if R.softstrand then error({k="nostrand",msg=e},0) end R.die(S,e,2) end return id
end
-- (make -f -: its temporary copy of standard input goes however the run ends, a makefile that fails to load too)
function R.runexit(S) local mk=S.make if mk and mk.owner and mk.owner==vp.self() and mk.tempstdin then if R.askreplace(S,mk.tempstdin) then os.remove(mk.tempstdin) end mk.tempstdin=nil end local t=S.traps[0] if t and t~="" and not S.intrap then if not S.bash then S.traps[0]=nil end local st,tp,ne,ots=S.st,S.trapping,S.noerr,S.trapst S.intrap=st S.trapst={st,S.depth} S.noerr=0 S.trapping=true local ok,e=pcall(R.eval,S,t) S.intrap=nil S.trapping=tp S.noerr=ne S.trapst=ots if S.bash then S.traps[0]=nil end -- bash: an EXIT trap set by the EXIT trap does not run
    if not ok and type(e)=="table" and (e.k=="exit" or (S.bash and e.k=="ret")) then return e.n end
    if not ok and type(e)=="table" and e.k=="sig" then vp.died(e.n) return 128+e.n end -- a signal in the trap: the shell dies of it
    S.st=st end return S.st end
local function toplevel(S,fn)
  local ok,e=pcall(fn,S)
  if not ok then if type(e)=="table" then
      if e.k=="exit" or e.k=="ret" then S.st=e.n elseif e.k=="sig" then S.st=128+e.n S.diedof=e.n vp.died(e.n) if e.n==9 then return S.st end -- no trap outlives SIGKILL
      elseif e.k=="err" then R.report(S,e) S.st=R.errstatus(e) elseif e.k=="abort" then S.st=e.n or 1 elseif e.k=="break" or e.k=="cont" then else S.st=2 vp.write(2,tostring(e.k).."\n") end
    else if type(e)=="string" and e:find("^[^\n]*:%d+: not enough memory$") then e="not enough memory" end
      local mo=e=="not enough memory" and vp.memout() if mo then vp.write(2,mo.."\n") S.st=1 return R.runexit(S) end
      -- (the process itself out of memory, not a run account: status 2, as bash's failed xmalloc; at start-up too, W7-43)
      local proc if e=="not enough memory" then collectgarbage() local w=vp.memwhy() proc=not w e=w or "not enough memory: the process may allocate no more (its address space limit, ulimit -v)" end
      -- Lua's own "C stack overflow" names no Lua internals to the user: it is a recursion too deep, told where it was
      if type(e)=="string" and e:find("stack overflow",1,true) and (S.bash or S.dialect=="sh") then R.say(S,"function nesting too deep (a function or a source that calls itself without end?)")
      elseif type(e)=="string" and e:find("^not enough memory") and (S.bash or S.dialect=="sh") then R.say(S,e)
      else vp.write(2,"dialectsh: "..tostring(e).."\n") end S.st=proc and 2 or 125 end end
  -- a signal that comes once the main part is over (a terminal's SIGHUP just after the input ended) ends the shell
  -- here too: it is noted as what the shell died of, never an internal error
  local ok2,r=pcall(R.runexit,S) if ok2 then return r end
  if type(r)=="table" and r.k=="sig" then S.diedof=r.n vp.died(r.n) return 128+r.n end error(r,0)
end
-- a new strand: __strand(code,S,args) sets it up and returns the function that runs it. The set-up (its state, the
-- libraries its code needs, the code itself) runs before its launcher goes on (core/vp.c strand_main): a failure there
-- is the launcher's "cannot create strand", and nothing of the strand has run
function __strand(code,S,args)
  if code=="@sh" then local P=S S=R.newstate() for i=1,#P.env do local k,v=P.env[i]:match("^([^=]*)=(.*)$") if k then S.vars[k]={v=v,x=true} end end S.pid=vp.self() R.cur=S S.startign={} for _,n in ipairs(vp.ignored()) do S.startign[n]=true S.traps[n]="" end
    return function()
      if P.argv then
        S.bashpath=hasbashpath(P.env)
        if P.in_ then vp.dup2(P.in_,0) vp.close(P.in_) end if P.out then vp.dup2(P.out,1) vp.close(P.out) end return toplevel(S,function(S) S.st=R.exec(S,P.argv,nil,S.bashpath and "util" or true) end) end
      if P.rep then vp.dup2(P.fd,P.rep) vp.close(P.fd) end return toplevel(S,function(S) R.eval(S,P.cmd) end) end end
  -- (S.forkone: bash's child for one simple command, or for a command substitution: a builtin's usage error there
  -- ends it with status 1, as under -c)
  S.chldq=nil
  S.jobpipefail=nil
  local kl=S.keeploops R.cur=S S.sub=true S.rseed=nil if not kl then S.loops=S.bgloops or 0 end S.keeploops=nil S.bgloops=nil S.forkone=kl=="c" and "c" or kl and #S.frames or nil
  -- Substitutions have their own final command, independent of the command being expanded.
  if kl=="c" then S.tail=nil S.oneshot=nil end
  -- (bash: a pipeline stage that is one simple command is no subshell deeper for BASH_SUBSHELL)
  -- (a stage of a pipeline that is a job itself is at the job's depth, whatever it is: S.bgstage, bash)
  if S.bash and kl==true and (S.subdepth or 0)>0 and not S.bgstage then S.subdepth=S.subdepth-1 S.stagefn=true end S.bgstage=nil
  -- (S.simpledepth: the subshell depth of a child made for one simple command, a pipeline stage or one run with &)
  S.simpledepth=((kl and kl~="c") or S.bgsimple) and (S.subdepth or 0) or nil S.bgsimple=nil for _,n in ipairs(vp.ignored()) do if not (S.bgign and S.bgign[n]) then S.traps[n]=S.traps[n] or "" end end
  local fds,need=S.strandfds,S.strandneed S.strandfds=nil S.strandneed=nil
  local f,e if code:byte()==27 then f,e=load(code,"=strand","b",R.genv) else f,e=load(code,"=strand","t") end if not f then error(e,0) end
  if need then for _,n in ipairs(need) do local d=n=="fe" and S.dialect or n:match("^fe:(.*)") if n=="fe" or d then if d and d~="bash" then R.frontend(d) end else R.need(n) end end end
  -- bash's runtime, loaded before the job's code runs
  if S.bash then local _=R.bx.say end
  return function()
    if fds then for i=1,#fds do vp.dup2(fds[i][1],fds[i][2]) end for i=1,#fds do if fds[i][1]>2 and fds[i][3]~="keep" then vp.close(fds[i][1]) end end end
    -- a job's process: its code runs now (the shell's exit no longer waits)
    vp.started()
    local res local st=toplevel(S,function(S) res=f(S,args) end) return st,res end
end
-- bash's CHLD trap runs once for each child the shell had that ended. Ours: once for each launch bash would have
-- forked, as the shell waits for it (R.waitfor, a utility of ours run in place: R.chld) and once for each job and
-- process substitution, when its end is noticed (a real SIGCHLD, wait, jobs: R.chldjob). A ( ) has no trap of its own.
-- (what a utility of ours starts is not counted: bash's child would have been the utility, which counts as one)
-- A CHLD handler's own children do not trigger it. Jobs already running can finish during the handler:
-- append those notifications to the queue being drained so they run after the handler returns.
function R.chld(S,j)
  local t=S.bash and not S.inutil and S.traps[17]
  if not t or t=="" then return end
  if S.chldq then if j then S.chldq[#S.chldq+1]=17 end return end
  S.trapq=S.trapq or {} S.trapq[#S.trapq+1]=17
end
function R.chldjob(S,j) if j.st and not j.chld then j.chld=true R.chld(S,j) end end
local function chldpoll(S)
  local function one(j) if not j.st then local st,_,sg=vp.wait(j.id,true) if st then j.st,j.sig=st,sg end end R.chldjob(S,j) end
  for _,j in ipairs(S.jobs) do one(j) end for _,j in pairs(S.psubj or {}) do one(j) end end
-- bash takes the end of a background job in its SIGCHLD handler, without a word: after a foreground child, the
-- jobs that ended meanwhile are taken so (wait then reports none of them)
function R.bgtake(S) if not S.bash or not S.jobs then return end
  for _,j in ipairs(S.jobs) do if not j.st and not j.gone and not j.stray then local st,_,sg=vp.wait(j.id,true) if st then j.st,j.sig,j.untold=st,sg,true end end end end -- (wait for it by name still reports it)
R.chldpoll=function(S) if S.bash and S.traps[17] and not S.inutil then chldpoll(S) end end
-- (a signal while a library's main chunk runs is held, then taken once it is loaded: a pcall there must not catch it)
function __onsignal(n) if R.holdsig then local h=R.heldsig for _,x in ipairs(h) do if x==n then return end end h[#h+1]=n return end local S=R.cur
  if n==17 and S and S.bash then chldpoll(S) return end
  -- an input mode between lines (lib/edit/session.lua S.idle): a terminal INT that comes late (the command it was for
  -- is over: sigwake was slow under load, or a foreground strand held it) belongs to no line; it never ends the shell
  if n==2 and S and S.idle and S.traps[2]==nil then return end
  -- a command of the sh library (dsh): while it runs in the foreground, Ctrl-C is the command's. In-process stages are told, an external one has it from the terminal
  if n==2 and S and S.inter and S.traps[2]==nil then -- at a prompt: an external command has Ctrl-C from the terminal and may handle it; our own are told
    if S.waitext then if vp.inttime()<S.waitext then vp.kill(S.waitpid,2) end return end vp.cancelkids(2) if S.waitkid then S.gotint=true return end end
  -- a dialectsh script's foreground command (sh.lua foreground): the group's INT (a terminal's) is the command's too, bash's
  -- rule there; one sent to the script's process alone (kill -INT pid) is the script's, as TERM: it is cancelled (spec/10)
  if n==2 and S and S.lshfg and (S.inter or select(2,vp.inttime())) then S.lshint=true for _,id in ipairs(S.lshfg) do vp.kill(id,2) end return elseif n==2 and S and S.lsh and S.lsh.pid then if vp.inttime()<S.lsh.at then vp.kill(S.lsh.pid,2) end return end -- it came before the command was there: the terminal could not tell it
  local t=S and S.traps[n]
  if n==2 and t==nil and S and S.wcehold then S.wceint=true return end -- (held while a command runs: waitfor1)
  -- (an interactive bash ignores them, any main bash SIGQUIT; its children do not)
  if t==nil and (n==15 or n==3) and S and S.bash and not S.sub and (S.inter and S.isig or n==3 and S.qign) then return end
  -- (a signal already waiting for its trap is not waiting twice: the system keeps one of each pending, bash)
  if t==nil then if S and S.bash and n~=9 and S.traps[0] and S.traps[0]~="" and not S.intrap then R.exitundo(S) R.runexit(S) end throw("sig",n) elseif t~="" then S.trapq=S.trapq or {} for _,x in ipairs(S.trapq) do if x==n then return end end S.trapq[#S.trapq+1]=n end end
function R.runtraps(S) local q=S.trapq S.trapq=nil if not q then return end S.lasttrap=q[#q] -- trapping: $BASH_COMMAND stays the interrupted command
  for _,sig in ipairs(q) do local t=S.traps[sig] if t and t~="" then
    local st,tp,ots,cq=S.st,S.trapping,S.trapst,S.chldq
    local ps,nost=S.pipestatus,S.nost
    S.trapping=true S.trapst={S.st,S.depth} S.xlev=(S.xlev or 0)+1 local ne=S.noerr if S.bash then S.noerr=0 end
    if S.bash and sig==17 then S.chldq=q end
    local ok,e=pcall(R.eval,S,t)
    if S.bash and sig==17 then S.pipestatus,S.nost=ps,nost end
    S.chldq=cq S.noerr=ne S.xlev=S.xlev-1 S.trapping=tp S.trapst=ots S.st=st
    if not ok then error(e,0) end
  end end end
-- (trapdefer: a signal taken while a command's words are expanded, by a substitution, waits for the command: its trap
-- runs after it, bash)
local function checksig(S) local n=vp.pending() while n~=0 do __onsignal(n) n=vp.pending() end if S.trapq and not S.trapdefer then R.runtraps(S) end end
-- a signal that ends the shell (no trap) acts before a report of the command it killed too: the shell goes first (bash).
-- A trapped one taken here is queued as usual: its trap runs after the report
local function fatalfirst(S) local n=vp.pending() if n~=0 then __onsignal(n) end end
R.checksig=checksig
-- rep(st,sig,core): reports a command a signal killed, before any trap runs (bash's order)
local waitfor1
-- (a coproc that ended is noticed where the shell waits, as bash notices it when it reaps)
-- (bash: before it waits for a foreground child, it tells of the killed jobs whose end it had taken silently)
function R.waitfor(S,id,rep) if S.bash and S.jobs then R.bx.bgnote(S) end local st,e=waitfor1(S,id,rep) if S.coprocs then R.bx.coprocnote(S) end R.bgtake(S)
  if S.bash and S.traps[17] then local j for _,x in ipairs(S.jobs) do if x.id==id then j=x break end end j=j or S.psubj and S.psubj[id]
    if j then if not j.chld then j.chld=true R.chld(S,j) end elseif not S.wstop then R.chld(S) end R.chldpoll(S) end
  return st,e end
function waitfor1(S,id,rep)
  S.wstop=nil
  if S.inter and S.traps[2]==nil then -- interactive: Ctrl-C belongs to the command; the line is cancelled when the command died from it
    local ext=id<8388608 if ext then S.waitext,S.waitpid=S.extat or 0,id else S.waitkid=true end vp.trapmask(2,true,false)
    -- (a trapped signal meanwhile is queued: its trap runs once the command is done and the terminal is the shell's
    -- again, as bash; run now, it would find the terminal still the command's)
    local st,e,sg,co while true do st,e,sg,co=vp.wait(id) if e==-4 then S.wstop=true end if st or (e~=-3 and e~="Interrupted system call") then break end local n=vp.pending() while n~=0 do __onsignal(n) n=vp.pending() end end
    S.waitext,S.waitkid=nil,nil vp.trapmask(2,false,false) S.wsig=sg S.wcore=co if st and sg and rep then fatalfirst(S) rep(st,sg,co) end
    local got=S.gotint S.gotint=nil local n=vp.pending() if n~=0 and n~=2 then __onsignal(n) end
    if not st then return 127 end if sg==2 or (got and st~=0) then throw("sig",2) end
    return st,e end
  -- a trapped signal that comes meanwhile is queued; its trap runs once the command is done (bash). An untrapped one
  -- ends the shell at once (__onsignal throws). The wait builtin has its own loop, which a trap interrupts.
  -- bash: an untrapped SIGINT that comes while it waits for a command is held; it ends the shell only when the
  -- command died of it too (a command that handled it lets the shell go on)
  local function queue() local n=vp.pending() while n~=0 do __onsignal(n) n=vp.pending() end end
  -- (the shell's own process, SIGINT neither trapped nor ignored from the start: __onsignal holds it, S.wceint)
  local hw=S.wcehold local hold=S.bash and not S.sub and not hw and S.traps[2]==nil and not R.startign(S,2)
  if hold then S.wcehold=true vp.trapmask(2,true,false) vp.realtrap(2,"h") end
  local function done() if hold then S.wcehold=hw vp.trapmask(2,false,false) vp.realtrap(2,(S.traps[0] and S.traps[0]~="") and "h" or "d") end local h=S.wceint S.wceint=nil return h end
  while true do local ok,st,e,sg,co=pcall(vp.wait,id) if not ok then done() error(st,0) end S.wsig=sg S.wcore=co
    if e==-4 then S.wstop=true done() checksig(S) return 128+(vp.stopped(id) or 20) end
    if st and hold then vp.settle() pcall(queue) end -- (a SIGINT the command sent us before it ended is taken as held)
    if st then if done() and sg==2 then __onsignal(2) end if sg and rep then fatalfirst(S) rep(st,sg,co) end local o=S.st if S.bash then S.st=st end checksig(S) S.st=o return st,e end
    local qok,qe=pcall(queue) if not qok then done() error(qe,0) end
    if e~=-3 and e~="Interrupted system call" then done() checksig(S) return 127 end end end

-- end children for good: signal, grace, KILL; always takes every status. Signals to us wait meanwhile
function R.reap(ids,sig,grace)
  if #ids==0 then return {} end
  local m=vp.mask(1) local got={}   -- -> {[id]={status,info,signal}}: what each stage ended with
  local ok,e=pcall(function()
    for _,id in ipairs(ids) do vp.kill(id,sig or 15) end
    local left,stop,hard,step={table.unpack(ids)},vp.now()+(grace or 2),false,0.0005
    while #left>0 do
      for i=#left,1,-1 do local st,e,sg=vp.wait(left[i],true) if st then got[left[i]]={st,e,sg} end if st or e==-1 then table.remove(left,i) end end
      if #left>0 then if not hard and vp.now()>stop then hard=true for _,id in ipairs(left) do vp.kill(id,9) end end
        vp.sleep(step) if step<0.01 then step=step*2 end end end end)
  vp.mask(m) if not ok then error(e,0) end return got end
function R.subshell(S,fn) local id=R.strand(S,fn) return R.status(S,R.waitfor(S,id)) end
-- inlast (bash lastpipe): the last stage runs in this shell, reading the pipe; inlast() is called to run it
function R.pipeline(S,stages,neg,inlast,defer) local pf=S.opts.pipefail
  local last=S.tail S.tail=nil if last and (not S.sub or next(S.traps) or S.inlast) or inlast then last=nil end
  local n=#stages local ids,prev={},nil
  for i=1,inlast and n-1 or n do local r,w
    local ok,id=true if i<n then r,w=vp.pipe() if not r then ok,id=false,"pipe: "..tostring(w) w=nil end end
    -- (bash: a stage that is a simple command is still in the loop around it: break or continue ends the stage)
    if ok then S.keeploops=S.simplest and S.simplest[i] or nil ok,id=pcall(R.stage,S,stages[i],prev,w) S.keeploops=nil end
    if prev then vp.close(prev) end if w then vp.close(w) end prev=r
    if not ok then if r then vp.close(r) end R.reap(ids) if type(id)=="string" then R.die(S,id,2) end error(id,0) end -- no stage is left behind
    ids[i]=id
  end
  if last then vp.dropstd() end
  local lst
  if inlast then local s0=save(S,0) local pst=S.bgstage and vp.stat("/dev/fd/"..prev) or nil vp.dup2(prev,0) vp.close(prev)
    local ok,e=pcall(inlast,stages[n])
    if s0 then vp.dup2(s0,0) vp.close(s0) elseif s0==false then vp.close(0) end
    -- a background pipeline's job only waits from here: user descriptors still on the pipe (exec 3<&0) would keep the producers writing
    if pst then for f=3,511 do local st=vp.stat("/dev/fd/"..f) if st and st.type=="p" and st.ino==pst.ino and st.dev==pst.dev then vp.close(f) end end end
    if not ok then for i=1,n-1 do pcall(R.waitfor,S,ids[i]) end error(e,0) end lst=S.st end
  local ps,sgs={},{} local st=0
  for i=1,n do if i==n and inlast then ps[i]=lst else ps[i]=R.waitfor(S,ids[i]) sgs[i]=S.wsig and {S.wsig,S.wcore} end if pf then if ps[i]~=0 then st=ps[i] end end end
  S.pipekill=sgs[n] and {ids=ids,ps=ps,sgs=sgs} or nil -- the last stage was killed: bash reports the pipeline
  if not pf then st=ps[n] end
  S.pipestatus=ps
  if neg then S.st=st==0 and 1 or 0 return S.st end
  if defer then return st end
  return R.status(S,st)
end
-- a stage: the new strand inherits fds 0/1 as they are when it is launched
function R.stage(S,fn,i,o,bg,own) -- bg: not waited for (a process substitution: a process, as a job is); own: it closes its copies of i and o, keeping 0 and 1
  local s0,s1
  if i then s0=save(S,0) vp.dup2(i,0) end
  if o then s1=save(S,1) vp.dup2(o,1) end
  -- Bash (including bash --posix) lets a job in a pipeline stage keep the pipe as standard input.
  local pin=S.pipein if i and S.bash then S.pipein=true end
  local ok,id=pcall(R.strand,S,fn,own and i and o and {{i,0},{o,1}} or nil,bg) S.pipein=pin
  if i then if s0 then vp.dup2(s0,0) vp.close(s0) else vp.close(0) end end
  if o then if s1 then vp.dup2(s1,1) vp.close(s1) else vp.close(1) end end
  if not ok then error(id,0) end return id
end
-- launch a strand with fds {[0]=,[1]=,[2]=,...} installed while it is created
function R.launchfds(S,code,fds,args,bg,reserve)
  local sv={} for n,f in pairs(fds) do sv[n]=save(S,n) vp.dup2(f,n) end
  local ok,id=pcall(R.strand,S,code,nil,bg,args,nil,nil,reserve)
  for n,o in pairs(sv) do if o then vp.dup2(o,n) vp.close(o) else vp.close(n) end end
  if not ok then error(id,0) end return id end
-- process object: {read()->chunk|nil, finish(natural)->status, errbuf}. spec: argv | code | src+dialect; state, args, rd;
-- input: function()->chunk|nil (pulled lazily, close in `inclose`), out/err: capture. pipeerr swaps the two
-- capture destinations for Nu's e>|. One poll loop, no extra threads.
-- wait: as vp.waitset (cond -> ready list), for the descriptors and the end of the process; a caller with async tasks
-- passes its scheduler's (dsh: M.hostwait), so a task suspends there instead of blocking every task. Nil: vp.poll.
-- errmax: the most bytes of captured stderr (default 64 MiB); past it the process is stopped and read() raises.
-- A write the process no longer reads (it ended, or closed its input) ends the input, and the SIGPIPE it posted is
-- taken, as sh.lua does: the reader of its output goes on
local ARGV="local S,a=... if a.rd and not R.redirs(S,a.rd) then R.throw('exit',R.rdfail(S)) end S.wsig=nil local st=R.exec(S,a.argv,nil,true) if S.wsig and S.wsig>0 and st==128+S.wsig then vp.died(S.wsig) end R.throw('exit',st)"
local SRC="local S,a=... R.eval(S,a.src,a.dialect)"
local ERRMAX=64<<20
function R.proc(S,sp)
  local r1,w1,r2,w2,r3,w3 local fds={}
  local function pipe() local r,w=vp.pipe() if not r then for _,f in pairs({r1,w1,r2,w2,r3,w3}) do vp.close(f) end error("pipe: "..tostring(w),0) end return r,w end
  if sp.input then r1,w1=pipe() vp.nonblock(w1) fds[0]=r1 end
  if sp.out then r2,w2=pipe() fds[sp.pipeerr and 2 or 1]=w2 end
  if sp.err then r3,w3=pipe() fds[sp.pipeerr and 1 or 2]=w3 end
  local code=sp.code or R.worker(sp.argv and ARGV or SRC)
  local okl,id=pcall(R.launchfds,sp.state or S,code,fds,sp.args or {argv=sp.argv,rd=sp.rd,src=sp.src,dialect=sp.dialect})
  if not okl then for _,f in ipairs{r1 or -1,w1 or -1,r2 or -1,w2 or -1,r3 or -1,w3 or -1} do if f>=0 then vp.close(f) end end error(id,0) end
  if r1 then vp.close(r1) end if w2 then vp.close(w2) end if w3 then vp.close(w3) end
  local P={id=id,out=r2,err=r3,errcap=sp.err} local nx,cl,wbuf,wpos=sp.input,sp.inclose,"",0
  local wait,errmax,errt,errn=sp.wait,sp.errmax or ERRMAX,{},0
  local function closew() if w1 then vp.close(w1) w1=nil end end
  local function closein() if cl then local c=cl cl=nil c() end nx=nil end
  local function errdone() if errn>0 then P.errbuf=table.concat(errt) errt={} errn=-1 end end
  -- Propagate side-pipe readiness through upstream readers. Only nil
  -- without the readiness flag ends the input.
  function P.read(side)
    while P.out or P.err or w1 do
      -- Empty chunks leave nothing to poll for on stdin. Pull through to data or EOF.
      while w1 and wpos>=#wbuf do
        local chunk,ready=nx(side)
        if ready then return nil,true end
        wbuf,wpos=chunk or "",0
        if not chunk then closew() closein() end
      end
      local ps,m={},{} if P.out then ps[1]={fd=P.out} m[1]="out" end
      if P.err then ps[#ps+1]={fd=P.err} m[#ps]="err" end
      if side then ps[#ps+1]={fd=side} m[#ps]="side" end
      if w1 and wpos<#wbuf then ps[#ps+1]={fd=w1,w=true} m[#ps]="w" end
      if #ps>0 then local r if wait then r=wait{fds=ps} if r and not next(r) then r=nil end else r=vp.poll(ps,-1) end
        if not r then checksig(S) else for k=1,#ps do if r[k] then
          if m[k]=="side" then return nil,true
          elseif m[k]=="w" then local n=vp.writesome(w1,wbuf,wpos)
            if not n then vp.pending(13) wbuf,wpos="",0 closew() closein() else wpos=wpos+n end
          else local d=vp.read(P[m[k]]) if not d or d=="" then vp.close(P[m[k]]) P[m[k]]=nil if m[k]=="err" then errdone() end
            elseif m[k]=="out" then return d
            else errn=errn+#d errt[#errt+1]=d
              if errn>errmax then errt,errn={},0 P.finish(false) error("the command's error output is larger than "..errmax.." bytes",0) end end end end end end
      end end end
  function P.finish(natural) closew() closein() for _,k in ipairs{"out","err"} do if P[k] then vp.close(P[k]) P[k]=nil end end errdone()
    if P.id then if not natural then vp.kill(P.id,S.traps[15]=="" and 9 or 15) end
      -- the end of the process through the caller's wait first: R.waitfor then returns at once
      if wait then while true do local _,e=wait{jobs={P.id}} if e and e[1] then break end checksig(S) end end
      P.status,P.result=R.waitfor(S,P.id) P.sig=S.wsig P.id=nil end return P.status,P.result end
  return P
end
-- run body (upvalue-free code) over chunks in parallel strands; results in order. The first failure seen cancels the rest;
-- its message is kept. Which of several failures is seen first is not defined.
local PAR=[[local S,a=... local f,e=load(a.code,"=parallel","t",R.genv) if not f then return {err=e} end local ok,r=pcall(f,S,a.args) if ok then return {ok=r} end
  if type(r)=="table" and (r.k=="sig" or r.k=="exit") then error(r,0) end return {err=type(r)=="table" and tostring(r.msg or r.m or r.k) or tostring(r)}]]
function R.parallel(S,code,argslist) local ids,pos,o,err={},{},{},nil
  local function stop() for i=1,#ids do vp.kill(ids[i],S.traps[15]=="" and 9 or 15) end end
  local ok,e=pcall(function()
    for i=1,#argslist do ids[i]=R.strand(S,R.worker(PAR),nil,false,{code=code,args=argslist[i]}) pos[i]=i end
    while #ids>0 do local k=vp.waitany(ids)
      if not k then checksig(S) else
        local id,at=table.remove(ids,k),table.remove(pos,k) local st,r=R.waitfor(S,id) local f
        if type(r)=="table" then f=r.__xerr or r.err or (type(r.ok)=="table" and r.ok.err) end
        if not f and st~=0 then f="worker exited with status "..st end
        if f then if not err then err=f stop() end elseif type(r)=="table" then o[at]=r.ok end end end end)
  if not ok then stop() for i=1,#ids do R.waitfor(S,ids[i]) end error(e,0) end
  return o,err end
-- a trap is set (not only ignored): the shell stays around its last command to run it (an ignored signal stays ignored across exec)
function R.trapset(S) for _,v in pairs(S.traps) do if v~="" then return true end end return false end
-- the name a strand takes when it runs argv as its last command (as exec would), known before it starts; nil when unsure
local function execname(S,argv)
  if not S.bash or #hooks>0 or R.isoall then return nil end
  if R.trapset(S) then return nil end
  local kind=R.resolve(S,argv[1]) if kind~="lua" and kind~="external" and kind~="applet" then return nil end
  return concat(argv," ")
end
-- `cmd args &` with literal words and nothing around it: the job is the command itself, spawned as bash's child
-- would exec it (no shell process in between); a utility of ours runs as our binary under its name. Anything else,
-- or a launch that fails (its message is the job's), goes through a process of the shell
local function bgdirect(S,ew,pg)
  if not ew or not DSH_CHILD or #hooks>0 or R.isoall or R.trapset(S) then return nil end
  local kind,impl=R.resolve(S,ew[1]) local av=table.move(ew,1,#ew,1,{})
  -- A direct C utility process would skip the runtime's option checks.
  if kind=="applet" and (ew[1]=="awk" or ew[1]=="find" or ew[1]=="dd") and not R.accepts[ew[1]](av) then return nil end
  -- bash's forked child execs it: SHLVL one lower, and _ its path (R.launch); ex is environ's extra
  local ex if S.bash then ex={_=kind=="external" and impl or R.which(S,ew[1]) or ew[1]} local l=R.shlvlexec(S) if l then ex.SHLVL=l end end
  if kind=="external" then local st=vp.stat(impl) if not st or st.type~="f" or not vp.access(impl,"x") then return nil end
    local k=R.shebang(impl,nil,S) if k=="sh" or k=="text" or k=="bash" then return nil end -- a script of ours runs in our shell
    return (vp.spawn(impl,av,environ(S,ex),nil,nil,nil,pg,true)) end
  if kind=="applet" or (kind=="lua" and ew[1]~="sh" and ew[1]~="bash") then return (vp.spawn("/proc/self/exe",av,utilenv(S,ew[1],ex),nil,nil,true,pg,true)) end
end
function R.bg(S,fn,text,ew,keep0,late) -- a process (a job); ew: its words when it is one simple command (launched directly)
  -- keep0: standard input was redirected for it (bash): it keeps it instead of /dev/null; so does a bash job in a stage reading a pipe
  -- late (bash, a simple command with words to expand): the job expands them on the standard input it inherited and
  -- takes /dev/null for the command (R.simple, after prefix assignments)
  local s0 local nul=not S.opts.monitor and not keep0 and not S.pipein
  if nul and late then S.bgnull="launch" elseif nul then s0=save(S,0) local n=vp.open("/dev/null","r") if n then vp.dup2(n,0) vp.close(n) end end
  local pg=S.opts.monitor or nil
  -- (bash: a simple command started in a loop is in it still: break there ends the job; a group or subshell not)
  -- (S.injob: inside a job with a group of its own, its commands stay in that group, as bash runs a job's subshell
  -- without job control)
  local ok,id=true,bgdirect(S,ew,pg) if not id then S.bgloops=S.bash and S.bgsimple and S.loops or nil local oij=S.injob S.injob=S.injob or pg ok,id=pcall(R.strand,S,fn,nil,true,nil,nil,pg) S.injob=oij S.bgloops=nil end
  if ok and ew then local nm=execname(S,ew) if nm then vp.setname(nm,id) end end
  S.bgnull=nil
  if s0 then vp.dup2(s0,0) vp.close(s0) elseif s0==false then vp.close(0) end
  if not ok then error(id,0) end S.bang=id R.addjob(S,{id=id,pg=S.opts.monitor or nil,text=text}) S.st=0 return 0
end
-- around a job's launch without job control: SIGINT and SIGQUIT ignored, as an asynchronous list starts (POSIX 2.11);
-- S.bgign: the shell's own doing, which a trap in the job undoes. The function it returns puts them back
function R.bgignore(S)
  if S.opts.monitor then return function() end end
  local obg=S.bgign
  for n=2,3 do if S.traps[n]~="" then vp.trapmask(n,true,true)
    if not R.startign(S,n) then S.bgign=S.bgign==obg and setmetatable({},{__index=obg}) or S.bgign S.bgign[n]=true end end end
  return function() S.bgign=obg
    for n=2,3 do local t=S.traps[n] if t==nil then vp.trapmask(n,false,false) elseif t~="" then vp.trapmask(n,true,false) end end end
end
-- sh's asynchronous list
function R.shbg(S,fn,text) local undo=R.bgignore(S) local ok,e=pcall(R.bg,S,fn,text) undo() if not ok then error(e,0) end return e end
function R.csub(S,fn)
  -- (bash: a command substitution is still in the loop around it: break or continue ends it)
  local r,w=vp.pipe() if not r then R.die(S,"pipe: "..tostring(w),2) end S.keeploops=S.bash and "c" or nil local ia=S.inasg S.inasg=nil
  -- (the command being expanded is not the substitution's final command: its strand starts with none marked)
  local tl,os=S.tail,S.oneshot S.tail=nil S.oneshot=nil
  -- In sh the outer test exempts the parent command from errexit. Tests inside the substitution start afresh.
  local ne=S.noerr if not S.bash then S.noerr=0 end
  local ok,id=pcall(R.stage,S,fn,nil,w) S.noerr=ne S.tail=tl S.oneshot=os S.inasg=ia S.keeploops=nil vp.close(w) if not ok then vp.close(r) error(id,0) end
  local td=S.trapdefer S.trapdefer=true
  local t={} while true do local d=vp.read(r,65536) if not d then local okc,ec=pcall(checksig,S) if not okc then S.trapdefer=td error(ec,0) end elseif d=="" then break else t[#t+1]=d end end
  vp.close(r) local okw,cst=pcall(R.waitfor,S,id) S.trapdefer=td if not okw then error(cst,0) end S.csubst=cst if not (S.inasg and S.opts.posix) then S.st=cst end
  -- (bash, not interactive: a substitution SIGINT killed is as if the shell had it, its trap runs or it dies of it)
  if S.bash and not S.inter and S.wsig==2 then __onsignal(2) end
  local o=concat(t)
  -- bash drops a NUL and tells so, once for the substitution
  if o:find("\0",1,true) then if S.bash then R.bx.say(S,"warning: command substitution: ignored null byte in input") end o=o:gsub("%z","") end
  return (o:gsub("\n+$",""))
end
-- process substitution building block: returns a /dev/fd path that applets and externals both understand
-- the highest free descriptor at or below 63 (where bash puts process substitutions and coprocs)
-- Under an open-files limit at or below 64 (bash's own, which for us is the one ulimit set for this strand's commands,
-- or the process's) bash cannot go there and keeps the lowest free one, as do we
function R.hifd()
  local so=vp.rlimit(7)
  if so<0 or so>64 then
    for t=63,10,-1 do if not vp.dup2(t,t) then return t end end
  end
  -- The preferred range can be full even with a large open-files limit.
  local t=3 while vp.dup2(t,t) do t=t+1 end
  return t,so
end
-- a process substitution outlives the command (exec > >(tee log) keeps draining after the shell is gone): a
-- process, not a strand
-- (bash: a process substitution is still in the loop around it, as a command substitution is)
function R.psub(S,fn,mode) local r,w=vp.pipe() if not r then R.die(S,"pipe: "..tostring(w),2) end local id,fd,ok S.keeploops=S.bash and "c" or nil if mode=="<" then ok,id=pcall(R.stage,S,fn,nil,w,true) vp.close(w) fd=r else ok,id=pcall(R.stage,S,fn,r,nil,true) vp.close(r) fd=w end S.keeploops=nil if not ok then vp.close(fd) error(id,0) end
  local t,limit=R.hifd()
  local moved,err
  if limit and limit>=0 and t>=limit then err="Too many open files" else moved,err=vp.dup2(fd,t) end
  vp.close(fd)
  if not moved then R.die(S,"process substitution: "..err,2) end
  return "/dev/fd/"..t,t,id end

-- eval / source in any dialect -------------------------------------------------
R.frontends={}
-- a frontend is a pure compiler: it is loaded in a sealed environment without R, vp, io, os or load
--   units(src,opts) -> next() -> lua text | nil     raises {k="syntax",m=,line=,eof=}
--   opts: aliases() -> table|nil, line, strict, commands (signatures only), const (operators for folding)
--   optional: word(txt,opts) -> lua text of one quoted word; program=true (stdin is one unit); message(e); analyze; parse
-- a library file of ours: compiled once per process tree (vp.chunk keeps the bytecode; a child strand gets the
-- parent's). Only files under LIB, loaded here as text, go in. The bytecode is made (string.dump) only when another
-- state may want it: before a strand starts (R.strand), when the compile cache takes the library's fingerprint,
-- or when the file is asked for again; a shell that starts none (most) does not pay for it
local pend,npend={},0
function R.chunkflush() if npend==0 then return end for p,f in pairs(pend) do vp.chunk(p,string.dump(f)) end pend,npend={},0 end
-- env nil: the global one (an explicit nil would be taken)
local function libload(path,env) if pend[path] then R.chunkflush() end local bc=vp.chunk(path)
  if bc then if env then return load(bc,"@"..path,"b",env) end return load(bc,"@"..path,"b") end
  local f,e=vp.libload(path,env) if f then pend[path]=f npend=npend+1 end return f,e end
R.libload=libload
-- R.loadmain(f): f() with signals held; those that came are taken after, in order
function R.loadmain(f) if R.holdsig then return f() end R.holdsig=true R.heldsig={} local ok,m=pcall(f) R.holdsig=nil local h=R.heldsig R.heldsig=nil
  for _,n in ipairs(h) do __onsignal(n) end if not ok then error(m,0) end return m end
local SAFE={} for _,n in ipairs{"string","table","math","utf8","pairs","ipairs","next","select","type","tostring","tonumber","error","pcall","assert","setmetatable","getmetatable","rawget","rawset","rawequal","rawlen"} do SAFE[n]=_G[n] end
function R.frontend(d) if d=="lua" and vp.untrusted() then vp.write(2,"dialectsh: the Lua dialect is trusted code; this session runs only untrusted code\n") error({k="exit",n=2,err=true},0) end local f=R.frontends[d] if f then return f end
  if type(d)~="string" or not string.match(d,"^[%w_]+$") then error("bad dialect name",0) end
  -- parts: the library files this compiler was loaded from (rt/ccache: the cache is kept per compiler)
  local parts={} local function libload(p,env) local m,e=R.libload(p,env) if m then parts[#parts+1]=p end return m,e end
  local E,mods={},{} for k,v in pairs(SAFE) do E[k]=type(v)=="table" and table.move(v,1,0,1,(function() local c={} for kk,vv in pairs(v) do c[kk]=vv end return c end)()) or v end E._G=E
  E.getmetatable=function(x) if type(x)=="string" then return nil end return getmetatable(x) end -- a compiler (library blocks too) cannot reach the shared string library
  -- a module name is a plain string checked with the host's own string library (never a method of the argument:
  -- a table can answer :match one way and concatenate another)
  function E.require(n) if type(n)~="string" or not string.match(n,"^[%w_]+$") then error("bad module name "..(type(n)=="string" and n or type(n)),2) end
    if mods[n]==nil then
      local m,e=libload(LIB.."/"..d.."/"..n..".lua",E) if not m then m=libload(LIB.."/pure/"..n..".lua",E) end
      if not m and n=="shtool" then m=libload(LIB.."/sh/tool.lua",E) end -- the sh prompt's scanner (pure): colours inside sh { }
      -- library blocks (block_*) from DSH_BLOCK_PATH, sealed like ours, only when no built-in has the name
      if not m and d=="dsh" and n:match("^block_") then m=R.blockfile(n,E) end if not m then error(e,2) end mods[n]=m() or true end return mods[n] end
  local m,e=libload(LIB.."/fe_"..d..".lua",E) if not m and e=="not enough memory" then error(e,0) end if not m then error({k="exit",n=2,err=true,m="unknown dialect "..d..": "..tostring(e)},0) end
  f=R.loadmain(m) R.frontends[d]=f R.feparts[d]=parts return f end
R.feparts={}
-- shared value library (typed pipelines, operators, commands); loaded on first use
local rtmods={}
function R.need(n) local m=rtmods[n] if m==nil then m=R.loadmain(assert(libload(LIB.."/rt/"..n..".lua"))) rtmods[n]=m or true end return rtmods[n] end
function R.readlib(n) return assert(vp.libread(LIB.."/"..n)) end
function R.pure(n) return R.need("../pure/"..n) end
function R.values() local N=R.need("value") if not N.C then R.need("vproc") R.need("vcmds") R.need("vops") end return N end
-- what a compiler is given of the runtime: read-only views, fresh for each compile session (a view cannot be changed;
-- rawset on one changes only that session's copy of the view), so a compiler cannot change what later compilations
-- or the running shell see. cache: the session's views, by table
function R.roview(t,cache) local p=cache[t] if p then return p end
  local function w(v) if type(v)=="table" then return R.roview(v,cache) end return v end
  p=setmetatable({},{__index=function(_,k) return w(t[k]) end,__newindex=function() error("read-only",2) end,__len=function() return #t end,
    __pairs=function() local k return function() local v k,v=next(t,k) return k,w(v) end end,__metatable=false})
  cache[t]=p return p end
local function feopts(S,fe,line,strict) local views={}
  local o={line=line,strict=strict,aliases=function() local a=S.aliases return a and R.roview(a,views) end}
  -- operators: a pure type check of two literals; null is a sentinel of this session (the runtime's NULL stays out)
  if fe.values then local N=R.values() local null={} o.commands=R.roview(N.signatures(),views)
    o.const={NULL=null,optype=function(op,a,b) if a==null then a=N.NULL end if b==null then b=N.NULL end return N.optype(op,a,b) end}
    -- nu reads `source`d and `use`d files while parsing: the type of a path ("f", "d" or nil), its text (through the
    -- policy, as `open` reads), the current directory and the directories of $env.NU_LIB_DIRS
    o.files={cwd=S.cwd or (S.vars.PWD and S.vars.PWD.v) or vp.getcwd(),stat=function(p) local st=type(p)=="string" and vp.stat(p) return st and st.type or nil end,
      read=function(p) if type(p)~="string" then return nil end return R.source(S,p) end,real=function(p) return type(p)=="string" and vp.realpath(p) or nil end,libdirs={}}
    local function var(n) local x=S.vars[n] return x and x.v~="" and x.v or nil end
    local ld,h=var("NU_LIB_DIRS"),var("HOME") o.files.home=h
    -- unset: nu's default, the scripts directory of its configuration and the completions directory of its data
    if not ld and h then ld=(var("XDG_CONFIG_HOME") or h.."/.config").."/nushell/scripts:"..(var("XDG_DATA_HOME") or h.."/.local/share").."/nushell/completions" end
    for d in ((ld or "")..":"):gmatch("([^:]*):") do if d~="" then o.files.libdirs[#o.files.libdirs+1]=d end end end
  return o end
function R.errstatus(e) local v=e.value local c=type(v)=="table" and v.t=="rec" and v.v.exit_code or e.status return math.type(c)=="integer" and c~=0 and c or 1 end
function R.report(S,e) local fe=R.frontends[S.dialect] if fe and fe.message then vp.write(2,fe.message(e)) else local m=tostring(e.m or e.msg) if e.k=="syntax" then m="Syntax error: "..(m:match("^syntax error: (.*)") or m) end vp.write(2,S.arg0..": "..(e.line and e.line..": " or "")..m.."\n") end end
function R.compile(d,src,S,check) local fe=R.frontend(d) local o=feopts(S or R.cur or R.newstate(),fe) o.check=check local n=fe.units(src,o) local o={} for c in n do o[#o+1]=c end return concat(o,"\n") end
-- dialectsh --check: a block's own text (lib/dsh/*.lua verify), checked as the script's load checks it (sh, make, a
-- literal re) or as it runs (jq, a re with values), without running it. A value's place holds what the runtime puts
-- there: an empty group in a re, the variable $__dN in jq. -> list of {pos = byte in the dsh file} or {line =}, with m
function R.blockcheck(S,b)
  if b.lang=="sh" or b.lang=="make" then
    local ok,e=pcall(R.compile,b.lang,string.rep("\n",b.nline-1)..b.text:gsub("\r\n","\n"),S,true)
    if ok then return {} end
    if type(e)~="table" or e.k~="syntax" then error(e,0) end
    return {{line=e.line or b.line,m=b.lang..": "..tostring(e.m or e.msg)}} end
  -- the text with a value's place filled; at(k): the dsh byte of the text's byte k
  local t,segs,n,vars={},{},0,{}
  for _,x in ipairs(b.parts) do segs[#segs+1]={o=n+1,at=x.at,lit=x.t=="lit"}
    local s=x.s if x.t~="lit" then vars[#vars+1]="__d"..(#vars+1) s=b.lang=="re" and "(?:)" or "$"..vars[#vars] end
    t[#t+1]=s n=n+#s end
  t=concat(t)
  local function at(k) local g=segs[1] for _,s in ipairs(segs) do if s.o<=k then g=s end end
    if not g then return nil end return g.lit and g.at+k-g.o or g.at end
  local out={}
  if b.lang=="re" then
    if #vars==0 and t=="" then return {{line=b.line,m="re { } is empty, which matches between every two characters; the blanks at its ends are not part of it: a space is [ ] or \\x20"}} end
    local m,off=R.need("dsh_re").syntax(t,b.flags)
    if m then local p=off and at(math.min(off+1,math.max(n,1))) out[1]=p and {pos=p,m=m} or {line=b.line,m=m} end
  else
    for _,e in ipairs(R.need("jq").syntax(t,vars)) do local p=at(math.min(e.pos,math.max(n,1))) out[#out+1]=p and {pos=p,m="jq: "..e.msg} or {line=b.line,m="jq: "..e.msg} end end
  return out end
-- dialectsh --check FILE... (spec/10 "Checking a script"): compiles each, runs nothing, and prints every error found as
-- file:line:col: message on stdout. -> 0 clean, 1 an error, 2 a file that cannot be read
function R.check(S,files)
  if #files==0 then vp.write(2,"dialectsh: --check needs a file\n") return 2 end
  local st=0
  for _,f in ipairs(files) do
    local d=S.dialect if d=="sh" and f:find("%.dsh$") then d="dsh" end
    -- a file that is not dialectsh script is not read (a FIFO would block)
    local src,e if d=="dsh" then src,e=R.source(S,f) end
    if d~="dsh" then vp.write(2,"dialectsh: "..f..": --check reads dialectsh script (a .dsh file, or dialectsh run as itself)\n") st=2
    elseif not src then vp.write(2,"dialectsh: "..f..": cannot open"..(e and ": "..tostring(e) or "").."\n") st=2
    else local fe=R.frontend("dsh") local errs,code,onexit
      local nul=src:find("\0",1,true)
      -- columns count characters (UTF-8 lead bytes), as the check's own do
      if nul then local l=1 for _ in src:sub(1,nul):gmatch("\n") do l=l+1 end local s0=src:sub(1,nul):match(".*\n()") or 1 errs={{line=l,col=select(2,src:sub(s0,nul-1):gsub("[^\128-\191]",""))+1,m="holds a NUL byte"}}
      else local o=feopts(S,fe) o.verify=function(b) return R.blockcheck(S,b) end errs,code,onexit=fe.check(src,o) end
      -- Lua's own limits (200 names in a function, its registers) show when the code is loaded: so load it, run nothing
      if code and #errs==0 then local ok,le=load(code,"=c","t",{})
        if not ok then local m=R.need("sh").loaderr(le) local l=tonumber(m:match("^c:(%d+): ")) or 1 m=m:gsub("^c:%d+: ","")
          local text,k="",0 for ln in (src.."\n"):gmatch("([^\n]*)\n") do k=k+1 if k==l then text=ln break end end
          errs[#errs+1]={line=l,col=(text:find("%S") or 1),m=m} end end
      -- level 3 refuses onExit before the script starts (lib/rt/sh.lua main): so does the check, beside the other errors
      -- (after the load, which a script with no other error gets)
      if onexit and select(2,vp.untrusted())==3 then local at=tonumber(onexit) local k=#errs+1 for j,x in ipairs(errs) do if x.line>at then k=j break end end table.insert(errs,k,{line=at,col=1,m="onExit (anywhere in the script) is not available to untrusted scripts (level 3): after a signal they get no more time to run; clean up in try { } finally { } (it runs on exit(), not on a signal)"}) end
      for _,x in ipairs(errs) do vp.write(1,f..":"..x.line..":"..x.col..": "..x.m.."\n") end
      if #errs>0 and st==0 then st=1 end end end
  return st end
function R.analyze(d,src) local fe=R.frontend(d) return fe.analyze and fe.analyze(src,feopts(R.cur or R.newstate(),fe)) end
-- compile and run one unit at a time (aliases and syntax errors take effect in order)
function R.eval(S,src,d,name,line)
  if (d or S.dialect)=="bash" then if src:find("\0",1,true) then src=src:gsub("%z","") end return R.bx.eval(S,src,name,line) end
  if (d or S.dialect)=="lua" then R.dirty=true end
  d=d or S.dialect local fe=R.frontend(d) if d~="nu" and src:find("\0",1,true) then if d=="sh" then src=src:gsub("%z","") else R.die(S,(name or "source")..": holds a NUL byte",2) end end local od=S.dialect
  -- sh -c TEXT: its last command is the strand's last one, as the shell would exec it
  local o=feopts(S,fe,line) o.tail=S.ctail S.ctail=nil o.name=name
  local ok,nx=pcall(fe.units,src,o) local lead=ok local units=0
  while true do local code if lead then ok,code=pcall(nx) else code=nx end
    if not ok then if type(code)=="table" and code.k=="syntax" then code.name=fe.chunk and (name or "eval") or nil S.dialect=d R.report(S,code) S.dialect=od error({k="exit",n=fe.values and 1 or 2,syn=true},0) end error(code,0) end
    if not code then break end units=units+1
    if R.dump then vp.write(2,code.."\n") end
    if fe.chunk then if S.opts.noexec then return end local a=table.move(S.pos,1,#S.pos,1,{}) a[0]=S.arg0 S.dialect=d local st=R.need("sh").main(S,code,name or "eval",a,fe.environment) S.st=st if st~=0 then R.throw("exit",st) end return end
    if not S.opts.noexec then local f,e if d=="lua" then f,e=load(code,"="..(name or "eval"),"t") else f,e=load(code,"="..(name or "eval"),"t",R.genv) end if not f then R.report(S,{k="syntax",m="unsupported: script too large or bad code ("..e..")"}) R.throw("exit",2) end
      if fe.values then S.dialect=d local okr,er=pcall(f(),S) S.dialect=od if not okr then error(er,0) end S.st=0 else f()(S) end end
  end
  return units
end
-- untrusted, a script's source (a file, stdin, a launch record's text) is at most R.MAXSRC bytes, checked while it
-- is read: it is read and compiled in the runtime's state, charged to the run account at level 3 (spec/16 §1)
R.MAXSRC=1<<26
local function srcbig(S,what) R.die(S,what..": larger than "..(R.MAXSRC>>20).." MiB, the most an untrusted script's source may be",2) end
-- can line l finish a text whose shallowest open compound command is k (fe_sh's P.outer)? Only a line with its closer
local function closes(w) return function(l) return l:find("%f[%w_]"..w.."%f[^%w_]") end end
local STDCLOSE={["("]=function(l) return l:find(")",1,true) end,["{"]=function(l) return l:find("^%s*}") or l:find("[%s;&)]}") end,
  ["if"]=closes("fi"),["while"]=closes("done"),["until"]=closes("done"),["for"]=closes("done"),["case"]=closes("esac")}
local function stdquote(l) return l:find("['\"]") end
local function stdbq(l) return l:find("`",1,true) end
function R.stdin(S) -- feed stdin unit by unit without over-reading; program dialects read it whole
  local fe=R.frontend(S.dialect) local cap=vp.untrusted() and R.MAXSRC
  if fe.program then local t,n={},0 while true do local x=vp.read(0) if not x or x=="" then break end n=n+#x if cap and n>cap then srcbig(S,"stdin") end t[#t+1]=x end return R.eval(S,concat(t),nil,"stdin") end
  -- the open unit is parsed again only when the new line can finish it (else a long function read from a pipe costs
  -- a parse of all of it per line): inside a compound command only a line with its closer can, inside a quote only
  -- one with a quote. Otherwise (after && or |, inside $( ), a here-document, a line continued, an alias that may
  -- stand for a closer) every line can
  -- a trapped signal while waiting for a line (EINTR): its trap runs now and the line is read on, as bash
  local t,size,line,n,need,pre={},0,1,1,nil,""
  while true do local l,ok,_,en=vp.readline(0)
    if ok==nil and en==4 then pre=pre..l R.checksig(S) goto more end
    l=pre..l pre="" if ok then n=n+1 end size=size+#l+1 if cap and size>=cap then srcbig(S,"stdin") end t[#t+1]=l..(ok and "\n" or "")
    if not ok then local buf=concat(t) if buf~="" then R.eval(S,buf,nil,"stdin",line) end return end
    if not need or need(l) then local buf=concat(t)
      local good,e=pcall(function() for _ in fe.units((buf:gsub("%z","")),feopts(S,fe,line,true)) do end end)
      if good or type(e)~="table" or not e.eof then t,size,need={},0,nil local ln=line line=n R.eval(S,buf,nil,"stdin",ln)
      else local m=tostring(e.m or "") t={buf}
        if S.aliases and next(S.aliases) then need=nil
        elseif e.outer then need=STDCLOSE[e.outer]
        elseif m:find("Unterminated quoted string",1,true) then need=stdquote
        elseif m:find("backquote",1,true) then need=stdbq else need=nil end end end
    ::more::
  end
end
-- expand a string as one double-quoted word of the sh dialect (PS4)
function R.word(S,txt) return load(R.frontend("sh").word(txt,feopts(S,{})),"=word","t",R.genv)()(S) end
function R.readfd(fd) local t,n,cap={},0,vp.untrusted() and R.MAXSRC while true do local d=vp.read(fd) if not d or d=="" then break end n=n+#d if cap and n>cap then vp.close(fd) return nil end t[#t+1]=d end vp.close(fd) return concat(t) end
-- a library block's file (block_NAME.lua for the compiler, rt_NAME.lua for its runtime half) from DSH_BLOCK_PATH, the one
-- extension point that reads code from disk (spec/01, spec/10 "Library blocks"). Only absolute directories; each file
-- is read through the open event, so a policy sees it. -> the chunk and its path, or nil when no directory holds the
-- file; a relative entry, a denial, another failure or a syntax error is an error naming DSH_BLOCK_PATH
function R.blockfile(n,env)
  for dir in (os.getenv("DSH_BLOCK_PATH") or ""):gmatch("[^:]+") do
    if dir:sub(1,1)~="/" then error("DSH_BLOCK_PATH: '"..dir.."' is not an absolute directory; library blocks are read only from absolute ones",0) end
    local p=dir.."/"..n..".lua" local fd,e,no=R.open(R.cur or R.newstate(),p,"r")
    if fd then local t={} while true do local d,re=vp.read(fd) if not d and re then vp.close(fd) error("DSH_BLOCK_PATH: "..p..": "..tostring(re),0) end if not d or d=="" then break end t[#t+1]=d end vp.close(fd)
      local f,le if env then f,le=load(concat(t),"@"..p,"t",env) else f,le=load(concat(t),"@"..p,"t") end if not f then error("DSH_BLOCK_PATH: "..tostring(le),0) end return f,p end
    if e==true then error("DSH_BLOCK_PATH: "..p..": denied by policy",0) end
    if no~=2 and no~=20 then error("DSH_BLOCK_PATH: "..p..": "..tostring(e),0) end
  end end
function R.source(S,path) local fd,e,no=R.open(S,path,"r") if not fd then return nil,e==true and "denied by policy" or e,nil,no end local t,n,cap={},0,vp.untrusted() and R.MAXSRC while true do local d,re=vp.read(fd) if not d and re then vp.close(fd) return nil,re,true end if not d or d=="" then break end n=n+#d if cap and n>cap then vp.close(fd) return nil,"larger than "..(cap>>20).." MiB, the most an untrusted script's source may be",true end t[#t+1]=d end vp.close(fd) return concat(t) end

-- commands -----------------------------------------------------------------------
R.builtin={} local B=R.builtin
R.special={[":"]=1,["."]=1,["break"]=1,["continue"]=1,eval=1,exec=1,exit=1,export=1,readonly=1,["return"]=1,set=1,shift=1,times=1,trap=1,unset=1}
R.isoall=DSH_CHILD and (not DSH_EMBED or os.getenv("DSH_ISOLATE")=="all")
-- the applet registry (lib/applets.lua; spec/03 "Applets in-process", spec/01 "Phasing out subprocesses"): name ->
-- {stage=, ev={token=true}}. An applet runs in this process, as a thread, only when its row's stage is thread (or test,
-- the runtime's own test applets); any other stage, or no row, runs it as a child: dsh --applet NAME
R.applets={}
do local text=load(R.readlib("applets.lua"),"=applets.lua","t",{})()
  for l in text:gmatch("[^\n]+") do local n,st,ev=l:match("^%s*([^%s#]%S*)%s+(%S+)%s*(.-)%s*$")
    if n then local e={} for w in ev:gmatch("%S+") do e[w]=true end R.applets[n]={stage=st,ev=e} end end end
function R.inproc(name) local r=R.applets[name] return r~=nil and (r.stage=="thread" or r.stage=="test") end
-- demo applets are partial: argv they cannot honour goes to the real program, never silently ignored
local function noopts(a) for i=2,#a do if a[i]:match("^%-.") then return false end end return true end
local function only(pat,max) return function(a) local n=0 for i=2,#a do if a[i]:match("^%-.") and not a[i]:match(pat) then return false elseif not a[i]:match("^%-.") then n=n+1 end end return n<=(max or 1e9) end end
-- toybox option strings say what a utility understands; anything else goes to the real program
local optcache={}
-- (toybox lib/args.c: a "(long)" belongs to the option letter before it, its modifiers after it: e(expression)*;
-- the bare ones lead the string; ";" after ":" makes the argument optional, attached: -iSUFFIX, --in-place=SUFFIX)
local function optset(name) local c=optcache[name] if c then return c end local o=vp.tbopts(name) if not o then return nil end
  local sh,lo,cur={},{},nil local i,n=1,#o
  local function done() if cur then local arg=cur.arg and (cur.opt and "opt" or true) or false if cur.l then sh[cur.l]=arg end for _,x in ipairs(cur.longs) do lo[x]=arg end end cur=nil end
  while i<=n do local ch=o:sub(i,i)
    if ch=="[" then i=(o:find("]",i,true) or n)+1
    elseif ch=="<" or ch==">" or ch=="=" then i=i+1+#o:match("^%-?[%d%.]*",i+1)
    elseif ch=="(" then local e=o:find(")",i,true) or n if not cur or not cur.l then done() cur={longs={}} end cur.longs[#cur.longs+1]=o:sub(i+1,e-1) i=e+1
    elseif ch:match("%w") then done() cur={l=ch,longs={}} i=i+1
    elseif ch:match("[:%*#%%%.]") then if cur then cur.arg=true end i=i+1
    elseif ch==";" then if cur then cur.opt=true end i=i+1
    else i=i+1 end end
  done() c={sh=sh,lo=lo} optcache[name]=c return c end
local function tbaccepts(a) local c=optset(a[1]) if not c then return true end local i=2
  while a[i] do local x=a[i] if x=="--" then return true end
    if x:sub(1,2)=="--" then local nm,eq=x:match("^%-%-([^=]+)(=?)") if nm==nil or c.lo[nm]==nil then return false end if c.lo[nm]==true and eq=="" then i=i+1 end
    elseif x:match("^%-.") then local k=2 while k<=#x do local ch=x:sub(k,k) local t=c.sh[ch] if t==nil then if ch:match("%d") and (a[1]=="head" or a[1]=="tail" or a[1]=="nice") then break end return false end if t then if t==true and k==#x then i=i+1 end break end k=k+1 end end
    i=i+1 end return true end
-- toybox date keeps its zone to itself (core/tz.c: -u, TZ="..." and Z or +hh:mm in a date string change only its
-- own TZ); -D is not GNU date's, so GNU date's own answer (an invalid option) comes from the host's
-- toybox sort keeps every line in memory and has no temporary files: -S (--buffer-size), the memory bound GNU sort
-- keeps by spilling to TMPDIR, goes to the host's sort, or is refused (B5 wave 6; spec/01 rule 6)
local function sortok(a) for i=2,#a do local x=a[i] if x=="--" then break end
  if x:match("^%-%-b") or x:match("^%-[^-ktoTS]*S") then return false end end return true end
local function dateok(a) for i=2,#a do local x=a[i] if x=="--" then break end if x:match("^%-[^-dDrsI]*D") then return false end end return true end
-- the command's TZ (an assignment before it, or the shell's) is the process's: awk's time functions see that one
local function sametz(as) local tz=R.get(R.cur,"TZ")
  if as then for i=1,#as do if as[i][1]=="TZ" then tz=as[i][2] end end end
  return tz==os.getenv("TZ") end
-- upstream toybox 0.8.15 bugs, confirmed with a pristine build: fold prints files twice (cut's line without a
-- delimiter, printed again for each field, is fixed in our cut.c)
R.accepts={fold=function(a) return false end,diff=function(a) return false end,cal=function(a) return false end,
  yes=function(a) return #a<=2 and noopts(a) end,
  date=function(a) return dateok(a) and tbaccepts(a) end,sort=function(a) return sortok(a) and tbaccepts(a) end,
  gzip=function(a) for i=2,#a do if a[i]~="-d" and a[i]~="-c" and a[i]~="-dc" then return false end end return true end,gunzip=function(a) return #a==1 end,zcat=function(a) return #a==1 end,
  env=function(a) return not (a[2] or ""):match("^%-") end,xargs=function(a) local i=2 while a[i] and a[i]:match("^%-") do if a[i]=="-n" or a[i]=="-I" then i=i+2 else return false end end return true end}
-- These utilities parse options outside toybox's option table. Check names
-- before launch, leaving operand syntax and missing values to the utility.
do
  local function names(s) local t={} for n in s:gmatch("%S+") do t[n]=true end return t end
  local awkinfo=names("-version --version --help --usage")
  R.accepts.awk=function(a,as)
    if not sametz(as) then return false end
    local i=2
    while a[i] do local x=a[i]
      if not x:match("^%-.") or x=="--" or awkinfo[x] then break end
      if x:match("^%-[fFv]") then if #x==2 then i=i+1 end
      elseif x:match("^%-W") then local w=#x==2 and a[i+1] or x:sub(3)
        return w=="version" or w=="v" or w=="usage" or w=="help"
      elseif x~="--csv" and x~="-safe" and not x:match("^%-d%d*$") then return false end
      i=i+1
    end
    return true
  end
  local findplain=names([[xdev follow delete depth d o or not true false a and noleaf print print0 empty
    nouser nogroup prune executable readable writable quit]])
  local findarg=names([[name iname wholename iwholename path ipath lname ilname regextype regex iregex perm
    type xtype atime ctime mtime amin cmin mmin uid gid size links inum mindepth maxdepth user group newer samefile printf]])
  local findexec=names("exec execdir ok okdir")
  R.accepts.find=function(a)
    local i=2
    while a[i] and a[i]:match("^%-[HLP]+$") do i=i+1 end
    if a[i]=="--" then i=i+1 end
    while a[i] do local n=a[i]:match("^%-(.+)")
      if n then
        if findarg[n] or n:match("^newer[Bmac][tBmac]$") then i=i+1
        elseif findexec[n] then
          repeat i=i+1 until not a[i] or a[i]==";" or a[i]=="+" and a[i-1]=="{}"
        elseif not findplain[n] then return false end
      end
      i=i+1
    end
    return true
  end
  local ddargs=names("bs ibs obs count if of seek skip")
  local ddflags={conv=names("fsync noerror notrunc sync nocreat"),iflag=names("count_bytes direct skip_bytes"),
    oflag=names("append direct seek_bytes")}
  R.accepts.dd=function(a)
    for i=2,#a do local k,v=a[i]:match("^([^=]+)=(.*)$")
      if ddflags[k] then
        for flag in (v..","):gmatch("([^,]*),") do if not ddflags[k][flag] then return false end end
      elseif k=="status" then if v~="none" and v~="noxfer" then return false end
      elseif not ddargs[k] and a[i]~="--" then return false end
    end
    return tbaccepts(a)
  end
end
setmetatable(R.accepts,{__index=function() return tbaccepts end})
R.never={sh=true,nohup=true,watch=true,chroot=true} -- not as threads
-- with a policy, utilities written in Lua open files through the open record
-- (io.open by the open record: the file is opened with the mode's first letter, asked as a read and write when the
-- mode has +, then reopened through its descriptor with the mode itself)
local function xopen(p,m) m=m or "r"
  if type(m)~="string" or not m:match("^[rwa]%+?b*$") then error("bad argument #2 to 'open' (invalid mode)",2) end
  local k=m:sub(1,1) local h,e,no=R.open(R.cur,p,k,m:find("+",1,true) and "<>" or nil)
  if not h then return nil,p..": "..(e==true and "Permission denied" or tostring(e)),e==true and 13 or no end
  local f,e2,n2=io.open("/proc/thread-self/fd/"..h,m) vp.close(h) return f,e2,n2 end
-- (io.tmpfile: a new file without a name in TMPDIR, asked once as an exclusive write in that directory; R.opentmp)
local function xtmpfile() local d=R.get(R.cur,"TMPDIR") if not d or d=="" then d="/tmp" end
  local h,e,no=R.opentmp(R.cur,d,true)
  if not h then if e==true then e,no="Permission denied",13 end
    return nil,"io.tmpfile: "..(NOTMP[no] and e or d..": "..tostring(e)),no end
  local f,e2,n2=io.open("/proc/thread-self/fd/"..h,"w+b") vp.close(h) return f,e2,n2 end
-- (io.input and io.output with a file name open it as io.open does; a file or nothing passes through)
local function xstd(fn,m) return function(x,...) if type(x)~="string" then return fn(x,...) end
  local f,e=xopen(x,m) if not f then error(e,2) end return fn(f) end end
local function cmdload(path) if #hooks==0 then return libload(path) end
  local E E=setmetatable({vp=setmetatable({open=function(p,m) local h,e,no=R.open(R.cur,p,m) if e==true then return nil,"Permission denied",13 end return h,e,no end,
      askreplace=function(p) return R.askreplace(R.cur,p) end},{__index=vp}),
    io=setmetatable({open=xopen,tmpfile=xtmpfile,input=xstd(io.input,"r"),output=xstd(io.output,"w"),
      lines=function(p,...) if p==nil then return io.lines(nil,...) end local h,e=R.open(R.cur,p,"r") if not h then error(p..": "..(e==true and "Permission denied" or tostring(e)),2) end
        local ok,a,b,c,d=pcall(io.lines,"/proc/thread-self/fd/"..h,...) vp.close(h) if not ok then error(a,2) end return a,b,c,d end},{__index=io}),
    loadfile=function(p,m,e) return loadfile(p,m,e or E) end},{__index=_G}) return vp.libload(path,E) end
R.luacmd={} -- utilities written in Lua: fn(S,argv)->status
local ttyreader={}
do local none={} -- lazy: lib/cmd/NAME.lua returns {run=fn(S,argv)->status, accepts=fn(argv)->bool}; loaded on first use
  setmetatable(R.luacmd,{__index=function(t,k) if none[k] or type(k)~="string" or not k:match("^[%w_%-]+$") then return nil end
    local path=LIB.."/cmd/"..k..".lua" local f,e=cmdload(path)
    if not f then if not vp.libhas(path) then none[k]=true return nil end
      -- ours, but broken: it fails loudly, never quietly replaced by another implementation
      local run=function() vp.write(2,"dialectsh: "..k..": built-in utility cannot load: "..tostring(e).."\n") return 126 end rawset(t,k,run) return run end
    local m=f(R,k) if type(m)~="table" or not m.run then none[k]=true return nil end
    ttyreader[k]=m.ttyreader
    local run=m.run
    if m.accepts then R.accepts[k]=m.accepts
      -- reached only when R.exec found no external program to hand an unsupported call to: fail loudly, never differ silently
      run=function(S,a) local ok,acc=pcall(m.accepts,a) if ok and not acc then vp.write(2,k..": option or input not supported by the built-in "..k.." (and no external "..k.." found)\n") return 2 end return m.run(S,a) end end
    -- an exit raised inside a command line is that command's status, not the shell's; an error of the utility's own
    -- (a string: damaged input it did not foresee) ends the utility with status 2 and a message, not the shell
    local inner=run run=function(S,a) local ok,r=pcall(inner,S,a) if ok then return r end if type(r)=="table" and r.k=="exit" and not r.lvl then return r.n end
      if type(r)~="table" then vp.write(2,k..": "..tostring(r):gsub("^.-/lib/cmd/[%w_]+%.lua:%d+: ","").."\n") return 2 end error(r,0) end
    rawset(t,k,run) return run end}) end
-- -> the path, and (bash) whether an entry naming the working directory came before the one it was found in, and
-- whether that one does
-- (bash: EXECIGNORE's patterns, : between them, name files a search passes over)
function R.execignored(S,p) local xi=S.bash and R.get(S,"EXECIGNORE") if xi and xi~="" then for pt in (xi..":"):gmatch("([^:]*):") do if pt~="" and R.bx.patmatch(S,pt,p) then return true end end end return false end
-- (bash: a PATH or CDPATH entry starting with ~ names a home directory, as when assigned unquoted)
function R.tildep(S,d) if not S.bash then return d end local u,rest=d:match("^~([^/]*)(.*)$") if not u then return d end local h=R.tilde(S,u) if h==nil or h=="~"..u then return d end return h..rest end
-- (a PATH entry: not in posix mode, bash)
function R.tildepath(S,d) if S.opts.posix then return d end return R.tildep(S,d) end
-- the binary this process runs, as stat sees it: a PATH entry with its device and inode is this program (a symlink or
-- a hard link to it)
function R.selfstat() local s=R.self if s==nil then s=vp.stat("/proc/self/exe") or false R.self=s end return s end
function R.isself(p,st) local s,me=st or vp.stat(p),R.selfstat() return (s and me and s.ino==me.ino and s.dev==me.dev) or false end
-- -> the path, (bash) the two working-directory flags below, whether the file is this program, and whether
-- the search crossed a relative directory. other: pass over
-- files that are this program (an implementation other than ours, to hand a call over to)
function R.which(S,name,other)
  if name:find("/",1,true) then return vp.access(name,"f") and name end
  local dot,relative=false,false
  local function isdot(b) if b=="." then return true end local x,y=vp.stat(b),vp.stat(".") return (x and y and x.ino==y.ino and x.dev==y.dev) or false end
  local unset=R.get(S,"PATH")==nil
  local function ign(p) return R.execignored(S,p) end
  for d in ((R.get(S,"PATH") or (S.bash and "" or "/usr/bin:/bin"))..":"):gmatch("([^:]*):") do
    -- (bash: dir/ gives dir/name; with PATH unset the name itself, found in the working directory)
    d=R.tildepath(S,d) local b=d=="" and "." or d local p=(S.bash and unset) and name or b..((S.bash and b:sub(-1)=="/") and "" or "/")..name
    if b:sub(1,1)~="/" then relative=true end
    if vp.access(p,"x") then local s=vp.stat(p) if s and s.type=="f" and not ign(p) then local me=R.selfstat() me=me and s.ino==me.ino and s.dev==me.dev
      if not (me and other) then return p,dot,S.bash and b:sub(1,1)~="/" and isdot(b),me,relative end end end
    if S.bash and not dot and b:sub(1,1)~="/" then dot=isdot(b) end
  end
end
-- a name quoted as GNU utilities quote it in messages: ‘x’ under a UTF-8 locale, else 'x'
function R.lquote(S,s) local l=(R.get(S,"LC_ALL") or R.get(S,"LC_MESSAGES") or R.get(S,"LANG") or ""):upper() if l:match("UTF%-?8") then return "\u{2018}"..s.."\u{2019}" end return "'"..s.."'" end
local function sysp(p) return p:match("^/usr/s?bin/+[^/]+$")~=nil or p:match("^/s?bin/+[^/]+$")~=nil end
-- (spec/01, "Finding a shipped utility on PATH") a name we ship a utility for: the first file of that name on PATH -> its path, and
-- whether ours runs in its place (the file is this program, or the system's own copy in /usr/bin or /bin); nil: none
-- on PATH; third, whether it is this program. A bash hash entry h stands for the search; other shells keep the answer
-- per PATH value until a PATH change or hash -r (a search crossing a relative entry is not kept)
function R.ownpath(S,name,h)
  if h then if h.me==nil then local s,me=vp.stat(h.p),R.selfstat() h.me=(s and me and s.ino==me.ino and s.dev==me.dev) or false end return h.p,h.me or sysp(h.p),h.me end
  -- (bash: its hash table; nu has none and writes $env.PATH itself: searched each time, as nu does)
  if S.bash or S.bashpath or S.dialect=="nu" then local p,_,_,me=R.which(S,name) if not p then return nil end return p,me or sysp(p),me end
  local path=R.get(S,"PATH") local c=S.owncache
  if not c or c.path~=path then c={path=path,t={}} S.owncache=c end
  local e=c.t[name]
  if e and S.dialect=="sh" then
    local st=vp.stat(e[1])
    if not st or st.type~="f" or not vp.access(e[1],"x") then c.t[name]=nil e=nil
    else
      -- A replacement at the cached path can change whether our utility runs.
      local me=R.isself(e[1],st)
      return e[1],me or sysp(e[1]),me
    end
  end
  if e then return e[1],e[2],e[3] end
  local p,_,_,me,relative=R.which(S,name) if not p then return nil end
  e={p,me or sysp(p),me} if not relative then c.t[name]=e end return p,e[2],me end
-- pluggable order. nofunc: no function; "exec": the exec builtin's (no function or builtin of the shell); "util": a
-- command a utility starts (env, nohup: as exec, and found on the PATH it has, never through the shell's hash table)
function R.resolve(S,name,nofunc,assigns)
  local util=nofunc=="util" or nofunc=="exec"
  local off=S.bash and S.bdisabled and S.bdisabled[name]
  -- env can build a separate state for the command, even an empty one with -i.
  if nofunc=="util" and S~=R.cur and R.cur then S.bashpath=R.cur.bash or R.cur.bashpath end
  local bashlookup=S.bash or util and S.bashpath
  if bashlookup then if S.opts.posix and not util and not off and R.bx.PSPECIAL[name] and (R.bx.BB[name] or B[name]) then return "builtin",R.bx.BB[name] or B[name] end
    -- (zsh: a function marked for autoload is read from $fpath when first called; zsh's own builtins come first)
    if S.zsh and not nofunc and not S.funcs[name] and S.zauto and S.zauto[name] then R.bx.Z.autoload(S,name)
      -- (marked, and no file for it: told as zsh tells it, or refused for the completion and prompt systems)
      if not S.funcs[name] and S.zauto[name] and not R.bx.ZB[name] then return "builtin",R.bx.Z.nofile end end
    if not nofunc and S.funcs[name] and not (S.opts.posix and name:find("/",1,true)) then return "function",S.funcs[name] end local bb=not util and not off and (S.zsh and R.bx.ZB[name] or R.bx.BB[name]) if bb then return "builtin",bb end
    local h=S.hashed and nofunc~="util" and R.bx.optset(S,"hashall") and not (not util and not off and (B[name] or R.special[name])) and S.hashed.A[name]
    -- (bash: found after an entry naming the working directory, ./NAME is looked at again each time; found in
    -- one, and gone after a cd, it is searched for again)
    if h and not h.set then
      h=R.bx.checkdot(h,name)
      if not h then R.bx.aput(S.hashed.A,name,nil) R.bx.adel(S.hashed,name) end end
    if h and (S.shopt.checkhash or S.opts.posix) and not vp.access(h.p,"x") then R.bx.aput(S.hashed.A,name,nil) R.bx.adel(S.hashed,name) h=nil end
    -- (bash: a fresh bash state here, hashed or not, for the system's bash or a link to this program; one hash -p
    -- set goes to that program, as does a bash of another place first on PATH)
    if name=="bash" and not (h and h.set) and not os.getenv("DSH_REALBASH") then local p,ours=R.ownpath(S,name,h) if p then if ours then return "lua",R.bx.bashcmd end return "external",p end end
    local ship=R.luacmd[name] or vp.isapplet(name)
    if h and (h.set or not ship) then return "external",h.p end if name=="ps" then local p=R.which(S,"ps") if p and (p:match("^/usr/s?bin/ps$") or p:match("^/s?bin/ps$")) then return "lua",function(S,a) return R.bx.pscmd(S,a,p) end end end
    -- bash finds utilities on PATH: a built-in one stands in only for the system's own copy, or for a link to this
    -- program. A utility only (exec, env) is looked for so also when it is a builtin's name too
    -- (none on PATH: a file there that is not executable is the one named, and says why it does not run, bash)
    if ship and ((not R.special[name] and not B[name]) or off or util) then local p,ours,me=R.ownpath(S,name,h) if not p then p=R.bx.bwhich(S,name,"exec") return p and "external" or nil,p end if not ours then return "external",p end
      if not me and R.bx.collates(S,name,assigns) and (#hooks==0 or hostfallback) then return "external",p,#hooks>0 or nil end end end
  if R.special[name] and not util and not off then return "special",B[name] end
  if not nofunc and S.funcs[name] and not (S.bash and S.opts.posix and name:find("/",1,true)) then return "function",S.funcs[name] end
  if B[name] and not util and not off then return "builtin",B[name] end
  -- without child mode a quarantined utility is not served
  local own=not os.getenv("DSH_NOAPPLET") and (R.luacmd[name] and "lua" or vp.isapplet(name) and (DSH_CHILD or R.inproc(name)) and "applet")
  if own then
    -- (bash decided above) a file of that name earlier on PATH than ours, and not this program, runs instead
    if not bashlookup then local p,ours=R.ownpath(S,name) if p and not ours then return "external",p end end
    if own=="lua" then return "lua",R.luacmd[name] end return "applet" end
  -- ours not served: a link to this program serves it no better (it would start itself again and again)
  local noself=name~="sh" and (R.luacmd[name] or vp.isapplet(name)) and true or nil
  local p=R.which(S,name,noself) if p then return "external",p end
  if S.bash then p=R.bx.bwhich(S,name,"exec") if p and not (noself and R.isself(p)) then return "external",p end end
end
local function say(S,m) if S.bash then return R.bx.say(S,m) end vp.write(2,R.shpfx(S)..m.."\n") end
R.say=say
-- a command could not be launched: a message, or (the sh library) a record for the parent, which raises
local function lfail(S,n,m) S.execmiss=true if S.lsh then S.lsh.fail=m else if S.zsh and n and m then say(S,(m=="not found" and "command not found" or m:sub(1,1):lower()..m:sub(2))..": "..n) return end if S.bash and m=="not found" then m="command not found" if n and not n:find("/") and (n:find("[%c\127]") or n:find("[\128-\255]") and not (R.bx.ismb(S) and utf8.len(n))) then n=R.bx.quote(n) end end
  -- sh: bash's test command named, the way out told
  if n=="[[" and m=="not found" and not S.bash then m=m.." ([[ is bash syntax: write [ ... ] in sh, or run the script with bash)" end
  say(S,(n and n..": " or "")..m) end end
R.fncache={}
function R.callfn(S,f,argv)
  if S.bash then return R.bx.callfn(S,f,argv) end
  S.depth=S.depth+1 local cc,cmax=vp.ccalls() if S.depth>1000 or cc>cmax-250 then S.depth=0 R.die(S,"function nesting too deep",2) end
  local fn=R.fncache[f] if not fn then fn=load(vp.code(f),"=fn","b",R.genv) R.fncache[f]=fn end
  local sp=S.pos S.pos=table.move(argv,2,#argv,1,{}) S.frames[#S.frames+1]={} local l=S.loops S.loops=0
  local ok,e=pcall(fn,S)
  local fr=table.remove(S.frames) for k,v in pairs(fr) do S.vars[k]=v or nil end
  S.pos=sp S.depth=S.depth-1 S.loops=l
  if not ok then if type(e)=="table" and e.k=="ret" then S.st=e.n return e.n end error(e,0) end return S.st
end
-- interpreters we stand in for: the system's own shells (by real path) and our own binary; anything else (a private
-- bash, another env) runs as itself
local SYSSH={bash=true,sh=true,dash=true,ash=true}
local ourexe
local function standin(p) local r=p and vp.realpath(p) if not r then return false end
  ourexe=ourexe or vp.realpath("/proc/self/exe") if r==ourexe then return true end
  local d,b=r:match("^(.*)/([^/]*)$") return (d=="/usr/bin" or d=="/bin") and SYSSH[b]==true end
-- env: /usr/bin/env or /bin/env wherever they lead (uutils coreutils' lead into /usr/lib/cargo/bin/coreutils/), a path
-- named env that leads to one of them, or one that leads to a file of another name (a multicall binary such as
-- busybox or ours, which acts as env by the name it is called by); an env of its own elsewhere runs as itself
local function sysenv(p) local r=p and p:match("/env$") and vp.realpath(p) if not r then return false end
  return r=="/usr/bin/env" or r=="/bin/env" or p=="/usr/bin/env" or p=="/bin/env" or r:match("[^/]*$")~="env" end
-- #!/usr/bin/env NAME (no options): the program env would run, found as env finds it (PATH); nil if not that form
local function envprog(S,prog)
  if prog=="" or prog:find("^%-") or prog:find("[ \t]") then return nil end
  if prog:find("/",1,true) then return prog end return S and R.which(S,prog) end
local function shebang(path,h,S) if not h then local f=vp.open(path,"r") if not f then return end h=vp.read(f,200) or "" vp.close(f) end
  if h:sub(1,4)=="\127ELF" then return "elf" end
  -- Linux separates the interpreter and its one argument with spaces and tabs. A CR is part of the name or argument.
  local i=h:match("^#!([^\n]*)")
  if i and i:find("[^ \t]") then
    local prog,o=i:match("^[ \t]*([^ \t]+)[ \t]*(.-)[ \t]*$")
    local viaenv=sysenv(prog)
    local lead=viaenv and o or prog
    if viaenv then prog,o=envprog(S,o),nil elseif o=="" then o=nil end
    local bn=prog and prog:match("[^/]*$")
    if not standin(prog) then return "other" end
    -- (third: the interpreter's words as ps would show them before the script's path; env passes the name as written)
    if o then lead=lead.." "..o end
    if bn=="bash" and not os.getenv("DSH_REALBASH") then return "bash",o,lead end
    if bn=="sh" or bn=="dash" or bn=="ash" or bn=="dialectsh-sh" then if o and not o:find("^%-[aefnuvxC]+$") then return "other" end return "sh",o,lead end
    return "other" end
  return "text" end
R.shebang=shebang
-- a utility as a process of our own binary
-- tail: the strand's last command or an exec: a signal that kills it kills the strand (whose death is reported),
-- as for an external
-- fg: a foreground command of a prompt with job control: its own group and the terminal, and Ctrl-Z makes it a job, as
-- an external command's (R.fgwait)
function R.appletproc(S,argv,envx,rdl,tail,fg) local av={"dsh",vp.nounshare() and not fg and "--applet-c" or "--applet",table.unpack(argv)} local ev=utilenv(S,argv[1],envx)
  local pid,e=vp.spawn("/proc/self/exe",av,ev,nil,fg and S.inter,true) if not pid then lfail(S,nil,e) return 126 end if S.lsh then S.lsh.ran=true end if rdl and not rdl.done then rdl.done=true undoall(rdl.u) for k=#rdl.u,1,-1 do rdl.u[k]=nil end end
  if fg then S.extat=vp.now() local st=R.fgwait(S,pid,argv,nil,rdl) if st==1 and argv[1]=="ls" then st=2 end return st end
  local st=R.waitfor(S,pid,S.bash and function(st,sg,co) if sg>0 and st==128+sg and not tail then R.bx.sigreport(S,pid,sg,co,S.bashcmd or concat(argv," ")) end end)
  local sg=S.wsig if tail and sg and sg>0 and st==128+sg then error({k="sig",n=sg},0) end
  if st==1 and argv[1]=="ls" then st=2 end return st end
-- run a resolved external/applet in this strand's fd table; wait
-- A command's redirections belong to the child, as after fork: once it is launched (it owns its copy of the descriptor
-- table when vp.applet/vp.spawn/R.strand return) the shell's own table is put back, so while it runs the shell holds
-- no saved copies (ls /proc/$BASHPID/fd >file lists what the shell has open)
-- launched(l, id): the child id waits (hold) until the shell's table is back, then runs (vp.go). The undo list is
-- emptied in place, so S.rdu (R.exitundo) holds nothing stale while the child runs
local function launched(l,id) if l and not l.done then l.done=true local m=vp.mask(1) local ok,e=pcall(undoall,l.u) vp.mask(m) for k=#l.u,1,-1 do l.u[k]=nil end if id then vp.go(id) end if not ok then error(e,0) end elseif id then vp.go(id) end end -- signals wait until the table is back
-- a held launch: no signal is taken between the launch and launched(), so the child is always let go
local function held(rdl,f) if not rdl or rdl.done then return f() end local m=vp.mask(1) local ok,a,b=pcall(f) if ok and a then pcall(launched,rdl,a) end vp.mask(m) if not ok then error(a,0) end return a,b end
-- A job still collecting pipeline statuses uses the same fallback as a busy process.
local function tryexec(S,...)
  if not S.jobpipefail then return vp.execve(...) end
end
-- Give a shell reading the terminal the same process group and stop handling as an external command.
local function fgshell(S,av,envx,rdl,argv)
  local pid,e=vp.spawn("/proc/self/exe",av,environ(S,envx),nil,S.inter)
  if not pid then lfail(S,argv[1],e) return 126 end
  launched(rdl)
  S.extat=vp.now()
  return R.fgwait(S,pid,argv,nil,rdl)
end
function R.launch(S,kind,impl,argv,envx,direct,rec)
  local last=S.last S.last=nil local rdl=S.rdnow S.rdnow=nil
  local lp=S.limitproc S.limitproc=nil
  if kind=="applet" and not direct and R.utilname~=argv[1] and (not R.inproc(argv[1]) or R.isoall or lp) or vp.nounshare() and kind=="applet" then return R.appletproc(S,argv,envx,rdl,S.bash and (last or S.execreal)) end
  -- a utility in the foreground of a prompt with job control and terminal input: a child process
  -- as an external command is (a thread cannot be stopped: Ctrl-Z would do nothing while it runs)
  if kind=="applet" and not direct and not last and not S.execreal and R.utilname~=argv[1] and S.prompt and vp.jobctl() and vp.isatty(0) then return R.appletproc(S,argv,envx,rdl,nil,true) end
  if kind=="applet" then local id,e=held(rdl,function() return vp.applet(argv[1],argv,utilenv(S,argv[1],envx),rdl~=nil and not rdl.done,last and S.bash) end) if not id and vp.nounshare() then return R.appletproc(S,argv,envx,rdl) end if not id then if S.lsh then S.lsh.fail=tostring(e) return 126 end R.die(S,argv[1]..": "..tostring(e),126) end if S.lsh then S.lsh.ran=true end launched(rdl,id) if last then vp.dropstd() end local st=R.waitfor(S,id,S.bash and not last and function(st,sg,co) if sg>0 and st==128+sg then R.bx.sigreport(S,id,sg,co,S.bashcmd or concat(argv," ")) end end) if st==1 and argv[1]=="ls" then st=2 end
    local sg=S.wsig if last and sg and sg>0 and st==128+sg then error({k="sig",n=sg},0) end -- as for a process killed (below)
    return st end -- GNU ls exits 2 for a missing operand
  if kind=="external" then
    if rec then if rec.type~="f" or not rec.x then rec.close() lfail(S,argv[1],"Permission denied") return 126 end else local st0=vp.stat(impl) if not st0 and S.bash then lfail(S,impl,"No such file or directory") return 127 end if (st0 and st0.type~="f") or not vp.access(impl,"x") then lfail(S,S.bash and impl or argv[1],(st0 and st0.type=="d") and "Is a directory" or "Permission denied") return 126 end end
    local k,so,lead if rec and rec.unread then k="elf" else k,so,lead=shebang(impl,rec and rec.head,S) end
    -- A held script stays on the descriptor-backed path below.
    if not rec and (k=="sh" or k=="text" or k=="bash") and (S.execreal or last or S.prompt and vp.isatty(0) and vp.jobctl()) then
      local sn=(k=="bash" or k=="text" and S.bash) and "bash" or "sh"
      local av={sn} if so then av[2]=so end
      local fg=not (S.execreal or last)
      if fg then
        if so=="-" or so=="--" then av[2]=nil
        elseif so and k=="bash" and R.bx.badshebang(so) then say(S,so..": shebang option not supported") return 2 end
        if impl:match("^[-+]") then av[#av+1]="--" end
      end
      av[#av+1]=impl table.move(argv,2,#argv,#av+1,av)
      if fg then return fgshell(S,av,envx,rdl,argv) end
      S.execreal=nil
      tryexec(S,"/proc/self/exe",av,environ(S,envx))
    end
    if k=="bash" or (k=="text" and S.bash) then -- a bash script: a strand with a fresh bash state
      local N=R.envstate(S,envx) R.startvars(N,S.cwd)
      N.arg0=impl N.pos=table.move(argv,2,#argv,1,{}) N.argv0pos=table.move(argv,2,#argv,1,{}) N.pid=S.pid N.file=impl if k=="bash" then N.sbopt=so end N.ppid=R.bx.bashpid(S) N.lead=lead
      if rec then local f=vp.reopen(rec.fd) rec.close() if not f then lfail(S,argv[1],"cannot open") return 126 end N.scripttext=R.readfd(f) end
      local id=held(rdl,function() return R.strand(N,R.worker'local S=... R.bx.newpid(S,{[0]=S.lead or "bash",S.arg0,table.unpack(S.pos)}) S.lead=nil S.st=R.bx.runfile(S)',nil,nil,nil,rdl~=nil) end) if S.lsh then S.lsh.ran=true end launched(rdl,id) return R.waitfor(S,id) end
    if k=="sh" or k=="text" then -- scripts run as a strand with a fresh state: no child
      local N=R.envstate(S,envx) R.startvars(N)
      N.arg0=impl N.pos=table.move(argv,2,#argv,1,{}) N.pid=S.pid N.script=impl N.shopts=so N.vars.PPID={v=tostring(select(4,vp.self()))} N.lead=lead or "/bin/sh"
      if rec then local f=vp.reopen(rec.fd) rec.close() if not f then lfail(S,argv[1],"cannot open") return 126 end N.scripttext=R.readfd(f) end
      local id=held(rdl,function() return R.strand(N,R.worker('local S=... S.pid=vp.self() vp.setname(table.concat({S.lead,S.arg0,table.unpack(S.pos)}," ")) S.lead=nil local t=S.scripttext or R.source(S,S.script) S.scripttext=nil if not t then return R.die(S,S.script..": cannot open",126) end if S.shopts then R.builtin.set(S,{"set",S.shopts}) end R.eval(S,t,"sh",S.script)',{"fe:sh"}),nil,nil,nil,rdl~=nil) end) if S.lsh then S.lsh.ran=true end launched(rdl,id) return R.waitfor(S,id) end
    local xo=S.execopt S.execopt=nil local env=rec and rec.env or xo and xo.c and {} or environ(S,envx)
    if xo and xo.a0 then argv=table.move(argv,2,#argv,2,{xo.a0})
      -- exec -a NAME on this program by a path (dialectsh-sh): argv[0] no longer says which frontend, DSH_AS does
      if R.isself(impl) then env[#env+1]="DSH_AS="..impl:match("[^/]*$") end end
    local wasexec=S.execreal
    -- a foreign interpreter opens the script by its name, after the hook approved the file we hold: refused when the
    -- policy asks for exact mediation (R.strictinterp), else the name must still be that file now (a narrower window)
    if rec and rec.iargv then
      if strictinterp then rec.close() lfail(S,argv[1],"denied by policy: "..tostring(rec.interp).." would open the script by its name") return 126 end
      local a,b=vp.stat(impl),vp.stat("/proc/thread-self/fd/"..rec.fd)
      if not a or not b or a.ino~=b.ino or a.dev~=b.dev then rec.close() lfail(S,argv[1],"denied: the script changed after it was approved") return 126 end end
    if last and not S.execreal and not xo then -- the last thing a job process does: become the command (busy elsewhere: no-op)
      if rec then tryexec(S,rec.ipath or impl,rec.iargv and rec.iargv(argv) or argv,env,rec.ifd or rec.fd) else tryexec(S,impl,argv,env) end end
    if S.execreal then S.execreal=nil -- the main shell becomes the command; returns only when it cannot
      if rec then tryexec(S,rec.ipath or impl,rec.iargv and rec.iargv(argv) or argv,env,rec.ifd or rec.fd) else tryexec(S,impl,argv,env) end end
    if S.lsh and S.traps[2]~="" then vp.trapmask(2,true,false) end
    -- bash's monitor mode without a prompt: a foreground command has its own group too, and its stop makes it a job
    local mpg=S.bash and S.opts.monitor and not S.prompt and not last and not S.injob or nil
    local pid,e,no if rec then pid,e,no=vp.spawn(rec.ipath or impl,rec.iargv and rec.iargv(argv) or argv,env,rec.ifd or rec.fd,S.inter,nil,mpg) rec.close() else pid,e,no=vp.spawn(impl,argv,env,nil,S.inter,nil,mpg) end
    -- (bash: a script whose interpreter is missing is named with it, as the child that tried says it: no line)
    if not pid and no==2 and S.bash and not S.lsh then local h=R.bx.headline(impl) local ip=h and h:match("^#![ \t]*([^ \t\n]+)")
      if ip then local n=S.arg0 or "bash" if S.inter then n=n:match("[^/]*$") elseif S.srcfile and S.srcfile~="main" then n=S.srcfile end
        vp.write(2,n..": "..argv[1]..": "..ip..": bad interpreter: "..e.."\n") return 126 end end
    -- (sh: the same cause named; found but not runnable is 126, POSIX and bash)
    if not pid and no==2 and not S.bash and not S.lsh and vp.stat(impl) then local h=R.bx.headline(impl) local ip=h and h:match("^#![ \t]*([^ \t\n]+)")
      if ip then lfail(S,argv[1],ip..": bad interpreter: "..e) return 126 end end
    if not pid then S.execmiss=true lfail(S,argv[1],e) return no==2 and 127 or 126 end
    if S.lsh then S.lsh.ran=true end
    launched(rdl)
    if S.lsh then S.lsh.at=vp.now() if S.traps[2]~="" and vp.pending(2)~=0 then vp.kill(pid,2) end S.lsh.pid=pid end
    if last then vp.dropstd() end
    S.extat=vp.now()
    if S.prompt and vp.jobctl() then return R.fgwait(S,pid,argv,nil,rdl) end
    -- killed: the last command of a subshell (or a relayed exec) takes the (sub)shell with it, as bash's exec'd
    -- process would; any other is reported by bash (non-interactive)
    local st,e=R.waitfor(S,pid,S.bash and function(st,sg,co) if not (sg>0 and st==128+sg and (last or wasexec)) then R.bx.sigreport(S,pid,sg,co,S.bashcmd or concat(argv," ")) end end) local sg=S.wsig
    if S.wstop then S.wstop=nil if mpg then R.addjob(S,{id=pid,pg=true,text=S.bashcmd or concat(argv," ")}) return st,e end end
    if sg and sg>0 and st==128+sg and (last or wasexec) then error({k="sig",n=sg},0) end
    return st,e end
end
-- the prompt waits for a command that has the terminal; a stopped one becomes a job
function R.fgwait(S,pid,argv,job,rdl)
  local ok,st=pcall(R.waitfor,S,pid) local stopped=S.wstop S.wstop=nil vp.termfg(pid)
  -- (the terminal is the shell's again: the traps that came meanwhile run now, with the command's status)
  if ok and S.trapq then local o=S.st S.st=st R.runtraps(S) S.st=o end
  -- (a job that died of Ctrl-C was reaped before the error: it leaves the table as one that ended does)
  if not ok then if job and not stopped and type(st)=="table" and st.k=="sig" then job.told=true R.dropjob(S,job) end error(st,0) end
  if not stopped then if job then job.st=st job.told=true R.dropjob(S,job) end return st end
  if not job then job={id=pid,text=rdl and rdl.jobtext or argv.jobtext or concat(argv," "),fg=true} R.addjob(S,job)
  else R.curjobs(S,S.jobs) end
  vp.write(2,"\n["..job.n.."] stopped  "..(job.text or "").."\n") return 148 end
-- launch record: the file is opened once; hooks see where it is (and its interpreter) and exactly that file is executed
local function record(path,S)
  local fd,real,ty,x,head=vp.execrec(path) if not fd then return nil end
  local r={fd=fd,real=real,type=ty,x=x,head=head} function r.close() if r.fd then vp.close(r.fd) r.fd=nil end if r.ifd then vp.close(r.ifd) r.ifd=nil end end
  if not head then r.unread=true return r end -- may be executed, not read
  if head:sub(1,2)=="#!" and ty=="f" and x then
    local line=head:match("^#!([^\n]*)\n") or (#head<256 and head:match("^#!([^\n]*)$")) -- the kernel would look the interpreter up again
    local ip,arg=(line or ""):match("^[ \t]*([^ \t]+)[ \t]*(.-)[ \t]*$")
    if not ip then return r end -- (#! alone: the kernel refuses it as it refuses a file without one; a shell runs it itself)
    -- #!/usr/bin/env NAME: the program env would run is what is held, shown and executed (env would look it up again)
    local viaenv if sysenv(ip) then local p=envprog(S,arg) if p then viaenv=ip ip,arg=p,"" end end
    local f,ir,it,ix,ih=vp.execrec(ip)
    if not f or it~="f" or not ix then if f then vp.close(f) end r.bad="interpreter "..ip.." cannot be held" return r end
    if ih and ih:sub(1,2)=="#!" then vp.close(f) r.bad="interpreter "..ip.." is a script" return r end
    r.ifd,r.interp,r.ipath,r.viaenv=f,ir,ip,viaenv
    r.iargv=function(argv) local o={ip} if arg~="" then o[2]=arg end o[#o+1]=path return table.move(argv,2,#argv,#o+1,o) end end
  return r end
-- force: {kind, impl}: what runs was chosen already (a utility that hands over to an applet or the system's program,
-- `builtin NAME`); it is authorized as what it is, with the held record of a file, like any other command
-- (forced: not traced again; the command that chose it was)
-- SHLVL as bash passes it to a command it execs in its own place (exported only)
-- SHLVL moved by d as bash does: a decimal number (else 0) taken as a C int, negative as 0; 1000 or more is too
-- high, and 1 (warn: how that is told)
function R.shlvl(v,d,warn)
  local n=type(v)=="string" and v:match("^%s*[-+]?%d+%s*$") and math.tointeger(tonumber(v)) or 0
  n=(n+d)&0xffffffff if n>=0x80000000 then n=n-0x100000000 end
  if n<0 then n=0 end
  if n>=1000 then if warn then warn("warning: shell level ("..n..") too high, resetting to 1") end n=1 end
  return tostring(n)
end
function R.shlvlexec(S) local v=S.vars.SHLVL if v and v.x then return R.shlvl(v.v,-1,function(m) say(S,m) end) end end
-- Keep insertion flags on the argument list they describe. A policy rewrite supplies a fresh list.
function R.subargv(a,i)
  local cmd=table.move(a,i,#a,1,{})
  if a.ins then cmd.ins=table.move(a.ins,i,#a,1,{}) end
  return cmd end
function R.exec(S,argv,assigns,nofunc,force,lookup)
  lookup=lookup or S
  local name=argv[1] local direct=R.direct R.direct=nil -- direct: this process is that utility
  local one=S.oneshot S.oneshot=nil -- bash: the last command, which bash execs without a fork (fe_bash)
  local rdl=S.rdl S.rdl=nil -- redirections R.simple made for this command: undone once its child is launched
  local xd=S.xtdone S.xtdone=nil
  if S.stagefn then R.bx.stagebump(S) end
  if force or xd then elseif S.opts.xtrace and S.bash then R.bx.xtcmd(S,argv,assigns) elseif S.opts.xtrace then local o={} for i=1,#argv do local w=argv[i] o[i]=w:match("^[%w%%+,%-%./:=@_]+$") and w or R.quote(w) end local ps=R.get(S,"PS4") or "+ " if ps:find("[$`]") then S.opts.xtrace=nil local ok,f=pcall(R.word,S,ps) if ok then ps=f end S.opts.xtrace=true end vp.write(2,ps..concat(o," ").."\n") end
  -- bash: an assignment before a command to a name reference is one to the variable it names
  if S.bash and assigns then local c for i=1,#assigns do local x=S.vars[assigns[i][1]] if x and x.n then local d,dix=R.bx.deref(S,assigns[i][1])
      if d and d~="\0" and not dix then c=c or table.move(assigns,1,#assigns,1,{}) c[i]={d,assigns[i][2]} end end end assigns=c or assigns end
  -- bash: an assignment to a readonly variable before a command is reported and dropped (the command runs, the
  -- variable keeps its value, in its environment too); in posix mode the shell exits
  if S.bash and assigns then local keep,bad={},false for i=1,#assigns do if R.bx.isro(S,assigns[i][1]) then say(S,assigns[i][1]..": readonly variable") bad=true else keep[#keep+1]=assigns[i] end end
    if bad then if S.opts.errexit then error({k="exit",n=1,err=true},0) end if S.opts.posix then if R.bx.PSPECIAL[argv[1]] and not S.inter then error({k="exit",n=1,err=true},0) end error({k="abort",n=1,soft=true},0) end assigns=#keep>0 and keep or nil end end
  -- (bash: PATH assigned for the command empties the hash table, as any assignment to it does)
  local pp if assigns then for i=1,#assigns do if assigns[i][1]=="PATH" then if pp==nil then pp=S.vars.PATH or false end S.vars.PATH={v=assigns[i][2],x=true} if S.bash then S.hashed=nil end end end end
  local kind,impl,rec,eenv,level,fgreader
  local argv0=argv local fb,termshell
  local em,emwhy=R.eventmode("exec")
  for try=1,5 do name=argv[1] fb=force and argv==argv0 and force.fallback or nil
    if force and argv==argv0 then kind,impl=force[1],force[2] else local fc kind,impl,fc=R.resolve(lookup,name,nofunc,assigns) if fc then fb=true end end
    -- force[3]: the file found for it (command -p). A command a utility starts is not the shell's to remember
    if S.bash and pp==nil and nofunc~="util" and not (S.vars.PATH and S.vars.PATH.tmp) and (kind=="external" or kind=="lua" or kind=="applet") and try==1 then R.bx.hashuse(S,name,kind=="external" and impl or force and force[3] or nil) end
    -- a call ours does not support goes to another program of that name (force.check: one chosen already, as by
    -- command -p or a link to this program, is checked too); with none, ours refuses rather than differ quietly
    if not (force and argv==argv0 and not force.check) and (kind=="applet" or (kind=="lua" and rawget(R.accepts,name))) and not (kind=="applet" and name=="toybox" and argv[2] and vp.tbopts(argv[2])) and not R.accepts[name](argv,assigns) then
      local p=force and argv==argv0 and force[3] if p and R.isself(p) then p=nil end p=p or R.which(lookup,name,true)
      if p and R.nohost(S,name) then if pp~=nil then S.vars.PATH=pp or nil end return 2 end
      if p then kind,impl,fb="external",p,true elseif kind=="applet" then if pp~=nil then S.vars.PATH=pp or nil end vp.write(2,name..": option or input not supported by the built-in "..name.." (and no external "..name.." found)\n") return 2 end end
    -- Each rewrite has its own command environment. The hook and launch share its overrides.
    eenv,level=nil,nil
    fgreader=kind=="lua" and S.prompt and ttyreader[name] and DSH_CHILD and not direct and not S.sub
      and not S.execreal and vp.isatty(0) and vp.jobctl() and ttyreader[name](argv)
    -- A shell started with flags alone needs the terminal startup path. Keep -c and script operands on strands.
    termshell=kind=="lua" and (name=="sh" or name=="bash") and S.prompt and not S.sub and not direct
      and not S.execreal and vp.isatty(0) and vp.isatty(name=="bash" and 2 or 1) and vp.jobctl()
    if termshell then
      local i=2
      while argv[i] do
        local x=argv[i]
        if x=="--" or x=="-" then termshell=not argv[i+1] break end
        if not x:match("^[-+]") or x:match("^[-+][^-]*c") then termshell=false break end
        if x=="--rcfile" or x=="--init-file" or x:match("^[-+][^-]*[oO]") then i=i+1 end
        i=i+1
      end
    end
    local child=kind=="external" or kind=="applet" or kind=="lua" and (fgreader or termshell or R.isoall or vp.limited())
    if assigns and (#hooks>0 or child) then
      eenv={} for i=1,#assigns do eenv[assigns[i][1]]=assigns[i][2] end
    end
    if S.bash and (kind=="external" or kind=="lua" or kind=="applet") then
      -- Bash lowers SHLVL for exec outside parentheses and for a final command it can exec in place.
      if S.execreal and not S.inparen or not S.execreal and one and not (S.trapq or R.trapset(S) or R.jobrunning(S)) then
        level=R.shlvlexec(S)
      end
      if child or #hooks>0 then
        eenv=eenv or {} if level then eenv.SHLVL=level end
        -- A utility's children inherit its path. Explicit exec keeps only an inherited underscore.
        if not S.execreal and not S.nounder then eenv._=S.cmdpath or kind=="external" and impl or R.which(S,name) or name
        elseif S.inhunder and not eenv._ then eenv._=S.inhunder end
      end
    end
    -- rules match ev.name (what runs, without directory), ev.real (the file) and ev.interp, never only argv[1]
    if #hooks==0 or em=="allow" then break end
    if em=="deny" then if pp~=nil then S.vars.PATH=pp or nil end lfail(S,name,emwhy) return 126 end
    rec=kind=="external" and record(impl,S) or nil
    local d=hook(S,{kind="exec",argv=argv,cmd=kind,path=kind=="external" and impl or nil,real=rec and rec.real,interp=rec and rec.interp,fallback=fb,ins=argv.ins},eenv,nil,rec)
    if not d and kind=="external" and not (rec and not rec.bad) then d={deny=true,why=rec and rec.bad or "the file cannot be held"} if not vp.stat(impl) then d={status=127} lfail(S,name,"not found") end end
    if d then if rec then rec.close() end rec=nil end
    if not d then break end
    if d.deny or d.status then if pp~=nil then S.vars.PATH=pp or nil end if d.status and not d.deny then return d.status end lfail(S,name,"denied by policy"..(d.why and (": "..d.why) or "")) return 126 end
    if try==5 then if pp~=nil then S.vars.PATH=pp or nil end lfail(S,name,"denied by policy: rewritten too often") return 126 end
    argv=table.move(d.argv,1,#d.argv,1,{}) end -- what a hook writes is resolved and shown again
  if pp~=nil then S.vars.PATH=pp or nil end
  -- the toybox multiplexer runs toybox's NAME: it is run as that applet, asked again under NAME, so a rule on rm
  -- holds for toybox rm (also for a link named toybox to this program, which runs this as its command); its options
  -- are that applet's, checked by it (toybox's own are not asked about above)
  if kind=="applet" and name=="toybox" and argv[2] and vp.tbopts(argv[2]) then return R.exec(S,R.subargv(argv,2),assigns,nofunc,{"applet"}) end
  -- Restore the prompt's descriptors before reporting a stopped terminal reader.
  if termshell then S.tail=nil return fgshell(S,argv,eenv,rdl,argv) end
  if fgreader then S.tail=nil return R.appletproc(S,argv,eenv,rdl,nil,true) end
  -- Child mode covers Lua utilities. Shell evaluators stay in process.
  if kind=="lua" and R.isoall and not direct and name~="sh" and name~="bash" then kind="applet" end
  -- limits set by ulimit apply to processes: a utility of ours runs as one then (our shells stay strands; their
  -- children get the limits)
  if (kind=="lua" or kind=="applet") and not direct and name~="sh" and name~="bash" and vp.limited() then kind="applet" S.limitproc=true end
  -- a pipeline stage's command that runs here, in place: the strand slot and charge kept for a launch go
  if S.lsh and kind~="applet" and kind~="external" then vp.unreserve() S.lsh.ran=true end
  if not kind then S.execmiss=true
    if S.execreal and S.bash and name:find("/",1,true) then -- (bash: a path, made whole from where the shell is)
      local p=name if p:sub(1,1)~="/" then local c=S.cwd or vp.getcwd() p=(c=="/" and "" or c).."/"..p:gsub("^%./","") end
      local _,e,no=vp.stat(name) say(S,p..": "..(e or "No such file or directory")) return (no and no~=2) and 126 or 127 end
    if S.execreal and S.bash then say(S,"exec: "..name..": not found") S.execmiss="nf" return 127 end
    if S.bash and name:find("/",1,true) then local _,e,no=vp.stat(name) lfail(S,name,e or "No such file or directory") return (no and no~=2) and 126 or 127 end -- a path: why it is not there
    if S.bash and R.get(S,"PATH")==nil then local st,e,no=vp.stat("./"..name) if st then lfail(S,name,st.type=="d" and "Is a directory" or "Permission denied") return 126 end lfail(S,name,e or "No such file or directory") return (no and no~=2) and 126 or 127 end -- (bash without PATH: the name is a file here)
    -- bash: command_not_found_handle, when defined, runs in a subshell with the command and its arguments; its status is the command's
    -- (zsh names it command_not_found_handler)
    local cnf=S.zsh and "command_not_found_handler" or "command_not_found_handle"
    if S.bash and not S.execreal and S.funcs[cnf] then
      -- (a strand body takes no upvalues: a worker, the arguments in the state it copies)
      -- (called through R.exec: the policy is asked for the handler as for any function)
      S.cnfargs={cnf,table.unpack(argv)}
      -- (it runs where the command would have: BASH_SUBSHELL as here, the command's assignments its exported variables, bash)
      S.cnfas={sd=S.subdepth or 0,as=assigns}
      local ok,st=pcall(R.bx.subshell,S,R.worker("local S=... local a,c=S.cnfargs,S.cnfas S.cnfargs=nil S.cnfas=nil S.subdepth=c.sd for _,p in ipairs(c.as or {}) do S.vars[p[1]]={v=p[2],x=true} end S.st=R.exec(S,a)"))
      S.cnfargs=nil S.cnfas=nil if not ok then error(st,0) end return st end
    lfail(S,name,"not found") return 127 end
  if level then
    local a={} if assigns then table.move(assigns,1,#assigns,1,a) end
    a[#a+1]={"SHLVL",level} assigns=a end
  if one and kind=="builtin" and name=="command" then S.oneshot=true end -- `command env` last: env is it
  local last=S.tail S.tail=nil
  -- bash -c: the last command of the string, a simple one without redirections, becomes the shell (exec) when no
  -- trap is set and no job is running
  -- Keep the session and its stderr until the dispatch counts have been printed.
  local mainc=last and one and S.bash and not S.sub and S.cname and not S.inter and not (S.trapq or R.trapset(S) or S.inlast or os.getenv("DSH_STATS"))
  if mainc then for _,j in ipairs(S.jobs or {}) do if not j.st then mainc=false break end end end
  if last and not mainc and (not S.sub or S.trapq or R.trapset(S) or S.inlast) then last=nil end -- inlast: a lastpipe stage run by this shell, which goes on
  -- bash: our bash as the last command of a process (a job's, or the -c string's) is that process, as bash execs
  -- it: a signal sent to it reaches the nested shell and its traps. A real execve; in a strand it stays a fresh state
  if (last or mainc) and S.bash and kind=="lua" and name=="bash" and not S.execreal then local _,pid,_,shown=vp.self() if shown==pid then S.execreal=true end end
  if S.execreal and kind=="lua" and (name=="sh" or name=="bash") then S.execreal=nil -- our own shell: this process becomes a fresh one
    -- argv[0] is what exec -a / -l asked for; which of our shells it is goes in DSH_AS (scripts cannot set DSH_*)
    local ex if assigns then ex={} for i=1,#assigns do ex[assigns[i][1]]=assigns[i][2] end end
    local xo=S.execopt local env=xo and xo.c and {} or environ(S,ex) env[#env+1]="DSH_AS="..name
    tryexec(S,"/proc/self/exe",table.move(argv,2,#argv,2,{xo and xo.a0 or name}),env) end
  if (mainc or S.execreal) and (kind=="lua" or kind=="applet") and name=="ps" and not R.luacmd.ps and #hooks==0 then -- the ps front (for strands) as the last command or exec:
    -- no strand is left to show, so the system's ps it stands for is what the shell becomes (busy: no-op, run here)
    local p=R.which(S,"ps") if p then local ex={} for i=1,#(assigns or {}) do ex[assigns[i][1]]=assigns[i][2] end
      if S.bash and not S.execreal then ex._=p end tryexec(S,p,argv,environ(S,ex)) end end
  -- (not a dsh sh { } block: that shell is part of the script and keeps its $$ and $PPID)
  -- exec of a utility that runs as a process of ours (ulimit set, or isolated): this process becomes it, as for an
  -- external (busy: launched as a child, below)
  if last and not S.execreal and not S.shblock and (DSH_CHILD or mainc) and (kind=="applet" or kind=="lua" and R.luacmd[name]) or S.execreal and kind=="applet" and not S.shblock then
    -- the last thing a job process does is a utility or a shell of ours: become it, by name (ps and /proc show
    -- `sleep 3`, as for bash's exec'd child; a shell gets its own signals and traps); a utility is authorized
    -- already. Busy (a thread, or other strands live): no-op, run it here
    local ex={} for i=1,#(assigns or {}) do ex[assigns[i][1]]=assigns[i][2] end
    if S.bash and S.execreal then ex._=S.inhunder elseif S.bash then ex._=S.cmdpath or R.which(S,name) or name end local env=utilenv(S,name,ex)
    local shell=name=="sh" or name=="bash"
    tryexec(S,"/proc/self/exe",table.move(argv,2,#argv,2,{name}),env,nil,nil,not shell) end
  -- a special builtin's assignments stay (POSIX); bash's are exported then, and outside posix mode they last only
  -- for the command, as a builtin's do (`x=1 exec env` passes x)
  if (kind=="special" or kind=="builtin" and S.bash and (R.special[name] or name=="source")) and not (S.bash and not S.opts.posix) then
    if assigns then
      local export=S.bash or S.dialect=="sh" and name=="exec" and #argv>(argv[2]=="--" and 2 or 1)
      for i=1,#assigns do
        local n=assigns[i][1]
        R.set(S,n,assigns[i][2])
        if export and S.vars[n] then S.vars[n].x=true end
      end
    end
    if not S.bash then S.wfail=nil local r=impl(S,argv) or 0 if S.wfail then r=R.shwfail(S,name) end return r end
    -- (bash, posix mode: the assignments stay, and while the builtin runs they are its temporary ones too: a local
    -- made under eval starts with the value)
    local lay,recs if assigns then lay={sv={},depth=S.depth,keep=true} recs={} for i=1,#assigns do local n=assigns[i][1] local x=S.vars[n] if x and not x.tmp then lay.sv[n]=false x.tmp=lay recs[#recs+1]=x end end end
    S.wfail=nil S.pfatal=nil local okb,r=pcall(impl,S,argv)
    if recs then for _,x in ipairs(recs) do if x.tmp==lay then x.tmp=nil end end end
    -- (posix mode, bash: export's readonly variable ends the shell even where tested; through command, status 1)
    if not okb and S.bash and type(r)=="table" and r.k=="abort" and (r.ro or r.badix) and R.bx.ROSOFT[name] then if nofunc or S.inter then okb,r=true,1 else error({k="exit",n=1,err=true},0) end end
    if not okb then error(r,0) end
    if S.wfail then local w=S.wfail S.wfail=nil r=R.bx.wfail(S,name,w[1],w[2]) end
    if S.pfatal then local pfl=S.pfatal S.pfatal=nil if S.opts.posix and not S.inter and R.bx.PSPECIAL[name] and not nofunc and (pfl==2 or (S.noerr or 0)==0) and not (pfl~=2 and S.bash and S.traps.ERR and S.traps.ERR~="") then error({k="exit",n=r or 1,err=true},0) end end -- (posix mode)
    return r or 0 end
  if kind=="function" or kind=="builtin" or kind=="lua" or kind=="special" then -- (a special one here: bash's, outside posix mode)
    local sv,lay if assigns then sv={} lay=S.bash and {sv=sv,fn=kind=="function",depth=S.depth,cmd=name} or nil for i=1,#assigns do local n=assigns[i][1] if sv[n]==nil then local o=S.vars[n] sv[n]=o or false if o and o.ro then R.die(S,n..": is read only",2) end end S.vars[n]={v=assigns[i][2],x=true,tmp=lay} end
      -- (posix mode follows POSIXLY_CORRECT, also one for the command only, bash)
      if S.bash and sv.POSIXLY_CORRECT~=nil then R.bx.posixsync(S) end end
    if last and kind=="lua" and S.bash then vp.setname(concat(argv," ")) end -- the strand's last command: bash would have exec'd it (ps shows it so)
    local ox,ol=S.asexec,S.aslast S.asexec=last and kind=="lua" and S.bash or nil S.aslast=last and kind=="lua" or nil -- (and its children see the strand's parent as theirs)
    -- _ for a utility of ours (bash): its path; one started by another utility of ours keeps that one's (as it would
    -- inherit it from a separate utility's environment); exec passes the inherited one while no command has completed (R.launch)
    local ocp=S.cmdpath if kind=="lua" and S.bash then if S.execreal then S.cmdpath=S.inhunder else S.cmdpath=S.cmdpath or R.which(S,argv[1]) or argv[1] end elseif kind=="function" then S.cmdpath=nil end
    local oiu=S.inutil if kind=="lua" and S.bash then S.inutil=true end
    -- A utility such as grep can dispatch the same arguments again. Keep the job text with them.
    if kind=="lua" and rdl and rdl.jobtext then argv.jobtext=rdl.jobtext end
    local wb=S.bash and (kind=="builtin" or kind=="special") if wb then S.wfail=nil S.pfatal=nil end
    local ws=not S.bash and S.dialect=="sh" and kind=="builtin" if ws then S.wfail=nil end
    local ob=S.bltn S.bltn=kind~="function" and name or nil -- (the builtin running: an assignment it makes reports under its name)
    local ok,r if kind=="function" then ok,r=pcall(R.callfn,S,impl,argv) else ok,r=pcall(impl,S,argv) end S.bltn=ob S.asexec=ox S.aslast=ol S.cmdpath=ocp S.inutil=oiu
    if wb and S.wfail then local w=S.wfail S.wfail=nil if ok then r=R.bx.wfail(S,name,w[1],w[2]) end end
    if ws and S.wfail then if ok then r=R.shwfail(S,name) else S.wfail=nil end end
    -- (bash: an assignment a builtin makes to a readonly variable, or with a bad subscript, fails that builtin; the line goes on)
    if wb and not ok and type(r)=="table" and r.k=="abort" and (r.ro or r.badix or r.badnm) and R.bx.ROSOFT[name] then ok,r=true,1 if R.bx.PSPECIAL[name] then S.pfatal=S.pfatal or 1 end end
    if wb and S.pfatal then local pfl=S.pfatal S.pfatal=nil if ok and S.opts.posix and not S.inter and R.bx.PSPECIAL[name] and not nofunc and (pfl==2 or (S.noerr or 0)==0) and not (pfl~=2 and S.bash and S.traps.ERR and S.traps.ERR~="") then error({k="exit",n=r or 1,err=true},0) end end
    if kind=="lua" and ok then R.chld(S) R.chldpoll(S) R.bgtake(S) end -- bash ran it as its child
    -- (bash: export and readonly of a name assigned before them make it stay, x=v export x)
    -- (through builtin and command too: builtin export x)
    -- (declare and typeset too when they give an attribute; export -n only a name it assigns; export -f none)
    local en,ei=name,2 while S.bash and (en=="builtin" or en=="command") and argv[ei] do if en=="command" and (argv[ei]=="-p" or argv[ei]=="--") then ei=ei+1 elseif argv[ei]:find("^%-") then break else en=argv[ei] ei=ei+1 end end
    if sv and ok and S.bash and (en=="export" or en=="readonly" or en=="declare" or en=="typeset") then
      local fl="" for i=ei,#argv do if argv[i]=="--" then break end if argv[i]:find("^%-.") then fl=fl..argv[i]:sub(2) end end
      local attr=(en~="declare" and en~="typeset") or fl:find("[^pfFgI]")
      local only=en=="export" and fl:find("n")
      if attr and not fl:find("[fF]") then for i=ei,#argv do local nm=not argv[i]:find("^[-+]") and argv[i]:match("^([%a_][%w_]*)") if nm and sv[nm]~=nil and (not only or argv[i]:find("=")) then sv[nm]=nil end end end end
    -- (posix mode on since, bash keeps a special builtin's assignments as posix mode does)
    if sv and S.bash and S.opts.posix and R.bx.PSPECIAL[name] then sv=nil end
    -- (bash: what printf -v, getopts and let assign to a variable given for the command only goes on to the variable
    -- itself, through its attributes: x=1 printf -v x 2 leaves x=2)
    local prop if sv and ok and S.bash and (en=="printf" or en=="getopts" or en=="let" or en=="cd" or en=="pushd" or en=="popd") then for k in pairs(sv) do local c=S.vars[k] if c and c.tw and c.v~=nil and not c.a and not c.A then prop=prop or {} prop[k]=c.v end end end
    if sv then for k,v in pairs(sv) do S.vars[k]=v or nil end if S.bash and sv.POSIXLY_CORRECT~=nil then R.bx.posixsync(S) end end
    if prop then for k,v in pairs(prop) do R.bx.assign(S,k,nil,false,v) end end
    if not ok then error(r,0) end return r or 0 end
  S.last=last S.rdnow=rdl return R.launch(S,kind,impl,argv,eenv,direct,rec)
end
-- A Bash CHLD trap sees the pipeline result before errexit. For !, keep the
-- original status in PIPESTATUS and let the enclosing pipeline negate it once.
local function simpledone(S,st,neg)
  if S.bash then
    S.st=st
    if neg then S.pipestatus={st} S.st=st==0 and 1 or 0 end
  end
  checksig(S)
  return R.status(S,st)
end
function R.simple(S,argv,assigns,rd,line,neg)
  S.line=line
  if #argv==0 then
    -- (bash: the assignments are made first, and stay when a redirection fails, as with no words at all)
    if rd and assigns and S.bash then R.setall(S,assigns) assigns=nil end
    if rd then local u={} local okp,ok=pcall(R.redirs,S,rd,u) if okp and ok and assigns then local e okp,e=pcall(R.setall,S,assigns) if not okp then ok=e end end undoall(u) if not okp then error(ok,0) end if not ok then return R.status(S,R.rdfail(S)) end
    elseif assigns then R.setall(S,assigns) end
    -- (bash: a redirection of descriptor 0, or one naming a {var}, leaves status 0, not the substitution's)
    if rd and S.bash then if rd.fdv then S.csubst=nil end for i=1,#rd do if rd[i][1]==0 then S.csubst=nil end end end
    local st=S.csubst or 0 S.csubst=nil return R.status(S,st) end
  S.csubst=nil
  -- A background command expands its prefix assignments on the inherited input too.
  local bgnull=S.bgnull
  if bgnull then S.bgnull=nil end
  if assigns and (S.bash or not rd) then assigns=R.assigns(S,assigns) end
  if bgnull then local n=vp.open("/dev/null","r") if n then vp.dup2(n,0) vp.close(n) end end
  if not rd then return simpledone(S,R.exec(S,argv,assigns),neg) end
  -- bash expands a command's assignments, then shows it (xtrace), then makes its redirections
  if S.bash and S.opts.xtrace then R.bx.xtcmd(S,argv,assigns) S.xtdone=true end
  if (argv[1]=="exec" and not (S.bash and S.funcs.exec and not S.opts.posix)) or (S.bash and argv[1]=="command" and not S.funcs.command and (function() -- command [-p] [--] ... exec: exec's redirections stay
    -- (a failed redirection undoes those before it, as bash does)
    local i=1 while argv[i]=="command" do i=i+1 while argv[i] and argv[i]:match("^%-.") and not argv[i]:match("[vV]") and argv[i]~="--" do i=i+1 end if argv[i]=="--" then i=i+1 end end
    return argv[i]=="exec" end)()) then local u={} local okr=R.redirs(S,rd,u) if not okr then undoall(u) S.xtdone=nil if S.bash and not S.opts.posix then return R.status(S,R.rdfail(S)) end throw("exit",R.rdfail(S)) end if assigns then assigns=R.assigns(S,assigns) end
    -- (a command exec could not run, the shell going on (execfail): its redirections were the command's, undone, bash)
    S.execback=nil local okx,st=pcall(R.exec,S,argv,assigns) if not okx then for k=1,#u do if u[k][2] then vp.close(u[k][2]) end end error(st,0) end if S.execback then S.execback=nil undoall(u) else for k=1,#u do if u[k][2] then vp.close(u[k][2]) end end end return R.status(S,st) end
  local u={} local okr,res=pcall(R.redirs,S,rd,u) if not okr then S.xtdone=nil undoall(u) error(res,0) end if not res then S.xtdone=nil undoall(u) if (R.special[argv[1]] or S.bash and argv[1]=="source") and not (S.bash and not S.opts.posix) then error({k="exit",n=S.bash and 1 or 2,err=true},0) end return R.status(S,R.rdfail(S)) end -- bash: fatal only in posix mode
  local ok,r=true,nil if assigns then ok,r=pcall(R.assigns,S,assigns) if ok then assigns=r end end if ok then local l={u=u,jobtext=S.prompt and (rd.jobtext or S.bashcmd)} S.rdl=l local k=rdpush(S,u,true) ok,r=pcall(R.exec,S,argv,assigns) rdpop(S,k) S.rdl=nil if l.done then u={} end end undoall(u) if not ok then error(r,0) end
  return simpledone(S,r,neg)
end
-- after a tail the strand does nothing but wait, so undoing redirections is pointless and harmless
function R.defun(S,n,fn) S.funcs[n]=vp.intern(string.dump(fn)) S.st=0 end

-- builtins -----------------------------------------------------------------------
B[":"]=function() return 0 end B["true"]=B[":"] B["false"]=function() return 1 end
B.eval=function(S,a) if a[2]=="--" then table.remove(a,2) end if #a==1 then return 0 end
  -- (a syntax error in the text is the special builtin's error: command eval goes on after it)
  local ok,n=pcall(R.eval,S,concat(a," ",2)) if not ok then if type(n)=="table" and n.syn then n.err=true end error(n,0) end if n==0 then S.st=0 end return S.st end -- ($? in the text: the status before eval)
B["."]=function(S,a) if a[2]=="--" then table.remove(a,2) end local p=a[2] if not p then say(S,".: filename argument required") return 2 end if not p:find("/") then local hit for d in ((R.get(S,"PATH") or "")..":"):gmatch("([^:]*):") do local f=d=="" and p or d.."/"..p local fs=vp.access(f,"r") and vp.stat(f) if fs and fs.type=="f" then hit=f break end end if not hit then R.die(S,".: "..p..": not found",2) end p=hit end
  local ds=vp.stat(p) if ds and ds.type=="d" then S.st=0 return 0 end -- (a directory: nothing read, as dash)
  local t,e=R.source(S,p) if not t then say(S,p..": "..tostring(e)) error({k="exit",n=2,err=true},0) end local l=S.loops
  local ok,er=pcall(R.eval,S,t,nil,p) S.loops=l if ok and er==0 then S.st=0 end if not ok then if type(er)=="table" and er.k=="ret" then S.st=er.n return er.n end error(er,0) end return S.st end
local function nn(S,a,d) local x=a and math.tointeger(tonumber(a)) if a and (not x or x<0 or not a:match("^%d+$")) then say(S,"Illegal number: "..a) error({k="exit",n=2,err=true},0) end return x or d end
B["break"]=function(S,a) local n=nn(S,a[2],1) if n<1 then R.die(S,"break: Illegal number: "..a[2],2) end if (S.loops or 0)>0 then S.st=0 throw("break",n) end if S.bash then say(S,"break: only meaningful in a `for', `while', or `until' loop") end return 0 end
B["continue"]=function(S,a) local n=nn(S,a[2],1) if n<1 then R.die(S,"continue: Illegal number: "..a[2],2) end if (S.loops or 0)>0 then S.st=0 throw("cont",n) end if S.bash then say(S,"continue: only meaningful in a `for', `while', or `until' loop") end return 0 end
-- (return or exit with no number in a trap's own commands: the status before the trap)
B["return"]=function(S,a) local ts=S.trapst throw("ret",nn(S,a[2],ts and ts[2]==S.depth and ts[1] or S.st)&255) end
-- an interactive shell's exit (or end of input) with a job stopped: said once, and the shell goes on; the exit that
-- follows it (the next command, as bash's and dash's) ends the shell. S.jobwarn: 2 when said, 1 for the next command
-- (pre: written before the message, bash's "exit"; eof: bash's end of input, which ends the shell only right after
-- the exit or end of input that was said no to, not a command later)
function R.stoppedjobs(S,pre,eof) if (S.jobwarn and not (eof and S.jobwarn==1)) or S.sub or (S.subdepth or 0)>0 or not S.jobs then return false end
  for _,j in ipairs(S.jobs) do if not j.st and vp.stopped(j.id) then S.jobwarn=2 vp.write(2,(pre or "")..(S.bash and "There are stopped jobs.\n" or "You have stopped jobs.\n")) return true end end
  return false end
function R.jobwarnstep(S) S.jobwarn=S.jobwarn==2 and 1 or nil end
B.exit=function(S,a) local ts=S.trapst if S.prompt and S.dialect=="sh" and R.stoppedjobs(S) then return 0 end throw("exit",nn(S,a[2],S.intrap or ts and ts[2]==S.depth and ts[1] or S.st)&255) end
-- exec CMD: the main shell becomes CMD when it can (vp.execve: no other strand live); else CMD runs and the shell
-- ends with its status. bash: -a NAME (argv[0]), -c (empty environment), -l (argv[0] with a leading dash)
B.exec=function(S,a) local i,o=2,{}
  -- (bash: grouped options and -a's name attached or not, as getopt reads them)
  if S.bash then local opts,j=R.bx.getopt(S,a,2,"a:cl","exec [-cl] [-a name] [command [argument ...]] [redirection ...]") if not opts then S.pfatal=true return j end
    for _,p in ipairs(opts) do if p[1]=="a" then o.a=p[2] elseif p[1]=="c" then o.c=true else o.l=true end end i=j
  elseif a[i]=="--" then i=i+1 end if not a[i] then return 0 end local n=table.move(a,i,#a,1,{})
  if o.a or o.l then o.a0=(o.l and "-" or "")..(o.a or n[1]) end S.execopt=o
  local xs if o.c then xs={} for k,v in pairs(S.vars) do if v.x then xs[k]=v end v.x=nil end xs[0]={S.fenv,S.fexp,S.inhunder,S.envraw} S.fenv=nil S.fexp=nil S.inhunder=nil S.envraw=nil end
  -- (the command was traced as exec's words: not again)
  S.execreal=true S.wsig=nil S.execmiss=nil if S.bash then S.xtdone=true end local ok,st=pcall(R.exec,S,n,nil,"exec") S.execreal=nil S.execopt=nil if not ok then error(st,0) end
  local miss=S.execmiss S.execmiss=nil
  if miss and xs then for _,v in pairs(xs) do if v.x==nil and v~=xs[0] then v.x=true end end S.fenv,S.fexp,S.inhunder,S.envraw=xs[0][1],xs[0][2],xs[0][3],xs[0][4] end
  if miss and S.bash then if (S.shopt.execfail and (S.subdepth or 0)==0 and not S.sub) or S.inter then S.execback=true return st end
    if miss=="nf" then if S.traps[0] and S.traps[0]~="" and not S.intrap then R.exitundo(S) S.st=st st=R.runexit(S) end error({k="exit",n=st,exec=true},0) end end -- (execfail: the shell goes on; a name not found ends it as a shell ends, its EXIT trap
  -- run; a file that would not run ends it with no trap, as when the exec was tried)
  if S.bash or not miss then S.traps[0]=nil end
  -- relayed: dies of what the command died of, as the command itself would
  if S.wsig and S.wsig>0 and st==128+S.wsig then error({k="sig",n=S.wsig},0) end
  -- (exec: the shell is the command now; nothing of its own follows, time's report neither)
  error({k="exit",n=st,exec=true},0) end
-- bash names a directory with control characters in $'...' form
local function cdq(d) if d:find("[%c\127]") then return R.bx.quote(d) end return d end
-- (bash: a CDPATH candidate is looked at by its logical name, its .. taken off the text, unless -P)
local function cdlog(S,c,phys) if S.bash and not phys and c:sub(1,1)=="/" then local o={} for x in c:gmatch("[^/]+") do if x==".." then o[#o]=nil elseif x~="." then o[#o+1]=x end end return "/"..table.concat(o,"/") end return c end
-- (bash: what comes before a .. in it is a directory, as cd's own walk wants)
local function cdprefok(c) local o={} for x in c:gmatch("[^/]+") do if x==".." then if #o>0 then local st=vp.stat("/"..concat(o,"/")) if not st or st.type~="d" then return false end end o[#o]=nil elseif x~="." then o[#o+1]=x end end return true end
local function cddir(S,p) return (vp.stat(p) or {}).type=="d" and (not S.bash or vp.access(p,"x")) end
-- (what is missing under a path: a file where a directory should be is "Not a directory")
local function cdmiss(p) local q="" for x in p:gmatch("[^/]+") do q=q.."/"..x local st=vp.stat(q) if not st then return "No such file or directory" end if st.type~="d" then return "Not a directory" end end return "No such file or directory" end
B.cd=function(S,a,who) local phys=false local i=2 while a[i]=="-L" or a[i]=="-P" do phys=a[i]=="-P" i=i+1 end if a[i]=="--" then i=i+1 end if a[i+1] then say(S,(who or "cd")..": too many arguments") return S.bash and 1 or 2 end local d,sh=a[i],false if not d then d=R.get(S,"HOME") if not d then say(S,(who or "cd")..": HOME not set") return S.bash and 1 or 2 end elseif d=="-" then d=R.get(S,"OLDPWD") if not d then say(S,(who or "cd")..": OLDPWD not set") return S.bash and 1 or 2 end sh=S.bash and d or true end
  -- (CDPATH: an empty entry is the working directory, and a directory found there is not printed)
  -- (bash: a directory there it cannot enter is passed over for the next)
  if d:sub(1,1)~="/" and not d:match("^%.%.?/") and d~="." and d~=".." then local cp=R.get(S,"CDPATH") if cp then for p in (cp..":"):gmatch("([^:]*):") do if p=="" then if (vp.stat(d) or {}).type=="d" then break end else p=R.tildep(S,p) local c=(p:sub(-1)=="/" and p or p.."/")..d local lc=cdlog(S,c,phys)
      -- (one whose logical name fails is gone into by the path as written, if that is a directory, bash; what is shown
      -- is the directory then entered, under -P the name it was found by)
      if cddir(S,lc) and (lc==c or cdprefok(c)) or S.bash and not S.opts.posix and lc~=c and cddir(S,c) then d=c sh=phys and S.bash and lc or true break end end end end end
  -- (bash: from a directory it no longer knows, gone from under it, a relative cd is told so; PWD is the name as
  -- given; ours then knows the directory by getcwd again, where bash keeps that name)
  if S.bash and not S.cwd and not vp.getcwd() then
    if d:sub(1,1)=="/" then vp.write(2,"chdir: error retrieving current directory: getcwd: cannot access parent directories: No such file or directory\n")
    else local ok,e=vp.chdir(d) if not ok then say(S,(who or "cd")..": "..cdq(d)..": "..(e or "No such file or directory")) return 1 end
      vp.write(2,"chdir: error retrieving current directory: getcwd: cannot access parent directories: No such file or directory\n") R.set(S,"OLDPWD",R.get(S,"PWD") or "") R.set(S,"PWD",d) return 0 end end
  local old=S.cwd or vp.getcwd()
  local t=d local n0=0
  if t:sub(1,1)~="/" then
    if old then
      for _ in old:gmatch("[^/]+") do n0=n0+1 end
      t=(old:sub(-1)=="/" and old or old.."/")..t
    else
      -- A removed directory can still have a reachable parent.
      phys=true
    end
  end
  local raw=t
  -- bash: what comes before a .. must be a directory (nonexistent/.. does not cancel out); what $PWD gave is not looked at
  local physfb
  local o,fa={},{} for c in t:gmatch("[^/]+") do if c==".." then
      if S.bash and not phys and #o>0 and fa[#o] then local st=vp.stat("/"..concat(o,"/")) if not st or st.type~="d" then
        -- (not in posix mode: the path as written is gone into then, the system's walk, and its failure is the one told)
        if not S.opts.posix then physfb=true break end
        say(S,(who or "cd")..": "..cdq(d)..": "..(st and "Not a directory" or cdmiss("/"..concat(o,"/")))) return 1 end end
      fa[#o]=nil o[#o]=nil elseif c~="." then o[#o+1]=c fa[#o]=n0<=0 or nil end n0=n0-1 end t="/"..concat(o,"/")
  if physfb then t=raw end
  if S.bash and (raw:match("^//[^/]") or raw=="//") then t="/"..t end -- (bash: a leading // stays: POSIX leaves it to the system)
  -- a path too long for the system is gone into relative to where we are (the logical name is kept)
  -- Resolve -P from the open working directory even if its logical name now points elsewhere.
  -- (bash: a logical name with .. that is not there: the path as written, PWD then its physical name)
  local ok,e,no=vp.chdir(phys and d or t) if ok and physfb then t=vp.getcwd() or t end
  -- A rename can leave the logical base missing while the working directory is still open.
  if not ok and no==2 and S.bash and not S.opts.posix and not phys and d:sub(1,1)~="/" and old and not vp.stat(old) then
    if vp.chdir(d) then ok=true t=vp.getcwd() or t end
  end
  if not ok and S.bash and not phys and not S.opts.posix and (raw:find("/%.%./") or raw:find("/%.%.$")) and vp.chdir(raw) then ok=true t=vp.getcwd() or t end if not ok and not phys and no==36 and d:sub(1,1)~="/" then ok,e=vp.chdir(d) end if not ok then if S.bash then say(S,(who or "cd")..": "..cdq(d)..": "..(e or "No such file or directory")) return 1 end say(S,(who or "cd")..": can't cd to "..d) return 2 end
  -- -P: the physical name; when it cannot be had (a path past PATH_MAX), the logical one stays, and with -e (bash) cd fails
  local st=0
  if phys then
    local g=vp.getcwd()
    if g then t=g
    elseif not old and d:sub(1,1)~="/" then t=nil
    elseif S.cde then st=1 end
  end
  if S.bash then
    -- (bash: with PWD unset, OLDPWD is left with no value, its attributes kept; a readonly one is told and fails cd,
    -- which has gone there all the same; what -/CDPATH show is shown first)
    old=R.get(S,"PWD") S.cwd=t
    local function bset(n,v) local ok,e=pcall(R.set,S,n,v) if not ok then if type(e)=="table" and e.ro then st=1 else error(e,0) end end end
    if old then bset("OLDPWD",old) else local r=S.vars.OLDPWD if r then if r.ro then say(S,"OLDPWD: readonly variable") st=1 else r.v=nil end else S.vars.OLDPWD={x=S.opts.allexport or nil} end end
    if sh then R.out((type(sh)=="string" and sh or t).."\n") end
    bset("PWD",t) return st end
  if old then R.set(S,"OLDPWD",old) else S.vars.OLDPWD=nil end
  -- (bash shows the name it went by: OLDPWD as it was, a CDPATH directory without its .., not the physical one)
  S.cwd=t R.set(S,"PWD",t) if sh and t then R.out((type(sh)=="string" and sh or t).."\n") end return st end
B.pwd=function(S,a) local d=a[2]=="-P" and vp.getcwd() or S.cwd or vp.getcwd()
  if not d then vp.write(2,"pwd: error retrieving current directory: getcwd: cannot access parent directories: No such file or directory\n") return 1 end
  R.out(d.."\n") return 0 end
B.echo=function(S,a) local n=a[2]=="-n" local t=concat(a," ",n and 3 or 2) if t:find("\\",1,true) then local stop t,stop=R.bslash(t,true) if stop then n=true end end
  local ok,e,no=vp.write(1,n and t or t.."\n")
  -- a failed write is told (dash: "echo: I/O error"), a closed pipe is not
  if not ok and not S.bash and no~=32 then say(S,"echo: write error: "..tostring(e)) end
  return ok and 0 or 1 end
local bs={a="\a",b="\b",f="\f",n="\n",r="\r",t="\t",v="\v",["\\"]="\\"}
function R.bslash(t,echo) local o,i={},1 while i<=#t do local c=t:sub(i,i) if c~="\\" then o[#o+1]=c i=i+1 else local d=t:sub(i+1,i+1)
    if bs[d] then o[#o+1]=bs[d] i=i+2 elseif d=="c" and echo then return concat(o),true elseif echo and d=="0" then local n=t:match("^[0-7]?[0-7]?[0-7]?",i+2) o[#o+1]=string.char((tonumber(n,8) or 0)&255) i=i+2+#n elseif not echo and d:match("[0-7]") then local n=t:match("^[0-7][0-7]?[0-7]?",i+1) o[#o+1]=string.char(tonumber(n,8)&255) i=i+1+#n else o[#o+1]="\\" i=i+1 end end end return concat(o) end
B.printf=function(S,a) local f=a[2] if f=="--" then table.remove(a,2) f=a[2] end if not f then say(S,"printf: usage") return 2 end local ai,st=3,0 local out={} local stop=false
  -- an integer operand as strtoimax reads it (base 0): what a bad one starts with is used, and printf fails (08: 0).
  -- uns: %u %o %x %X, which take up to 2^64-1 (the integer wraps, and is written as unsigned)
  local function num(x,uns) if x==nil or x=="" then return 0 end local c=x:match("^['\"](.)") if c then return c:byte() end local v=x:match("^%s*([-+]?0[xX]%x+)$") or x:match("^%s*([-+]?%d+)$") local r
    if v and v:match("^[-+]?0%d+$") and v:match("[89]") then v=nil end
    -- Check the magnitude before decimal conversion can round or hex and octal can wrap.
    if v and not uns and #v>=18 then
      local neg=v:sub(1,1)=="-"
      local digits=v:gsub("^[-+]","")
      local bound="9223372036854775808"
      if digits:match("^0[xX]") then digits=digits:sub(3) bound="8000000000000000"
      elseif digits:sub(1,1)=="0" then bound="1000000000000000000000" end
      digits=digits:gsub("^0+","")
      if #digits>#bound or #digits==#bound and (digits>bound or digits==bound and not neg) then
        say(S,"printf: "..x..": Numerical result out of range") st=1
        return neg and math.mininteger or math.maxinteger
      end
    end
    if v then if v:match("^[-+]?0[0-7]+$") then r=tonumber(v,8) else r=math.tointeger(tonumber(v))
        if not r and uns and v:match("^%+?%d+$") then local d=v:gsub("^%+?0*","") if #d<20 or #d==20 and d<="18446744073709551615" then r=0 for k=1,#d do r=r*10+(d:byte(k)-48) end else say(S,"printf: "..x..": Numerical result out of range") st=1 r=-1 end end
        r=r or (v:sub(1,1)=="-" and math.mininteger or math.maxinteger) end end
    if not r then local p=x:match("^%s*([-+]?0[xX]%x+)") or x:match("^%s*([-+]?0[0-7]*)") or x:match("^%s*([-+]?%d+)") say(S,"printf: "..x..(p and ": not completely converted" or ": expected numeric value")) st=1 r=p and (p:match("^[-+]?0[0-7]+$") and tonumber(p,8) or math.tointeger(tonumber(p))) or 0 end return r end
  -- a floating operand: a character constant ('A: 65), nan and inf, or a number; a bad one as num
  local function fnum(x) if x==nil or x=="" then return 0 end local c=x:match("^['\"](.)") if c then return c:byte() end
    local t=x:match("^%s*(.-)$") local sg,w=t:match("^([-+]?)(%a+)$") if w then w=w:lower() if w=="nan" then local n=math.abs(0/0) return sg=="-" and -n or n elseif w=="inf" or w=="infinity" then return sg=="-" and -math.huge or math.huge end end
    local r=tonumber(t) if r then return r end
    local p=t:match("^[-+]?%d*%.?%d*[eE][-+]?%d+") or t:match("^[-+]?%d*%.?%d*") local v=p and tonumber(p) say(S,"printf: "..x..(v and ": not completely converted" or ": expected numeric value")) st=1 return v or 0 end
  repeat local used=false local i=1
    while i<=#f and not stop do local c=f:sub(i,i)
      if c=="\\" then local oct=f:match("^\\([0-7][0-7]?[0-7]?)",i) if oct then out[#out+1]=string.char(tonumber(oct,8)&255) i=i+1+#oct else local d=f:sub(i+1,i+1) out[#out+1]=bs[d] or (d=='"' and '"') or (d=="'" and "'") or ("\\"..d) i=i+2 end
      elseif c~="%" then local s=f:match("^[^%%\\]+",i) out[#out+1]=s i=i+#s
      else local fl,w,p,cv=f:match("^%%([-+ #0]*)([%d%*]*)(%.?[%d%*]*)(.)",i) if not cv then say(S,"printf: bad format") return 2 end local len=1+#fl+#w+#p+1
        if cv=="%" then out[#out+1]="%" else used=true
          if w=="*" then w=tostring(num(a[ai])) ai=ai+1 if w:sub(1,1)=="-" then fl=fl.."-" w=w:sub(2) end end if p==".*" then p="."..num(a[ai]) ai=ai+1 end
          local x=a[ai] ai=ai+1
          if cv=="s" or cv=="b" or cv=="c" then x=x or "" if cv=="b" then x,stop=R.bslash(x,true) elseif cv=="c" then x=x~="" and x:sub(1,1) or "\0" end if cv~="c" and p~="" then x=x:sub(1,tonumber(p:sub(2)) or 0) end local wn=tonumber(w) or 0 if #x<wn then x=fl:find("-",1,true) and x..(" "):rep(wn-#x) or (" "):rep(wn-#x)..x end out[#out+1]=x
          elseif cv:match("[diouxX]") then out[#out+1]=vp.cfmt("%"..fl..w..p..cv,num(x,cv:match("[ouxX]")))
          elseif cv:match("[eEfFgGaA]") then out[#out+1]=vp.cfmt("%"..fl..w..p..cv,fnum(x)) else say(S,"printf: %"..cv..": invalid directive") return 2 end end
        i=i+len end end
  until stop or not used or ai>#a
  local ok,e,no=vp.write(1,concat(out)) if ok then return st end if not S.bash and no~=32 then say(S,"printf: write error: "..tostring(e)) end return 1 end
B.export=function(S,a) if a[2]=="-p" then local k={} for n,v in pairs(S.vars) do if v.x then k[#k+1]=n end end table.sort(k) for _,n in ipairs(k) do R.out("export "..n..(S.vars[n].v and "="..R.quote(S.vars[n].v) or "").."\n") end return 0 end
  for i=2,#a do local n,v=a[i]:match("^([%a_][%w_]*)=(.*)$") if n then R.set(S,n,v) else n=a[i] if n~="--" and not n:match("^[%a_][%w_]*$") then say(S,"export: "..n..": bad variable name") error({k="exit",n=2,err=true},0) end end if n~="--" then S.vars[n]=S.vars[n] or {} S.vars[n].x=true end end return 0 end
B.readonly=function(S,a) if a[2]=="-p" or not a[2] then local k={} for n,v in pairs(S.vars) do if v.ro then k[#k+1]=n end end table.sort(k) for _,n in ipairs(k) do R.out("readonly "..n..(S.vars[n].v and "="..R.quote(S.vars[n].v) or "").."\n") end return 0 end for i=2,#a do local n,v=a[i]:match("^([%a_][%w_]*)=(.*)$") if n then R.set(S,n,v) else n=a[i] if n=="--" then goto nx end if not n:match("^[%a_][%w_]*$") then say(S,"readonly: "..n:match("^[^=]*")..": bad variable name") error({k="exit",n=2,err=true},0) end end S.vars[n]=S.vars[n] or {} S.vars[n].ro=true ::nx:: end return 0 end
B["local"]=function(S,a) local fr=S.frames[#S.frames] if not fr then say(S,"local: not in a function") error({k="exit",n=2,err=true},0) end for i=2,#a do local n,v=a[i]:match("^([%a_][%w_]*)=(.*)$") n=n or a[i] if fr[n]==nil then fr[n]=S.vars[n] or false local o=S.vars[n] S.vars[n]={v=o and o.v,x=o and o.x} end if v then R.set(S,n,v) end end return 0 end
B.unset=function(S,a) local i,m=2,"v" if a[2]=="-f" then m="f" i=3 elseif a[2]=="-v" then i=3 elseif a[2]=="--" then i=3 elseif a[2] and a[2]:match("^%-.") then say(S,"unset: Illegal option "..a[2]:sub(1,2)) error({k="exit",n=2,err=true},0) end for j=i,#a do if m=="f" then S.funcs[a[j]]=nil else local v=S.vars[a[j]] if v and v.ro then say(S,"unset: "..a[j]..": is read only") error({k="exit",n=2,err=true},0) end S.vars[a[j]]=nil if a[j]=="PATH" then S.owncache=nil end end end return 0 end
B.shift=function(S,a) local n=nn(S,a[2],1) if n>#S.pos then say(S,"shift: can't shift that many") error({k="exit",n=2,err=true},0) end S.pos=table.move(S.pos,n+1,#S.pos,1,{}) return 0 end
local optc={e="errexit",u="nounset",f="noglob",x="xtrace",n="noexec",a="allexport",C="noclobber",v="verbose",b="notify",m="monitor",h="hashall"}
-- the names set -o takes in sh: dash's and bash's (a bash script run as sh keeps working), and the ones above
local SHOPTN={}
for n in ("pipefail ignoreeof interactive stdin vi emacs nolog debug posix braceexpand errtrace functrace histexpand history interactive-comments keyword onecmd physical privileged"):gmatch("%S+") do SHOPTN[n]=true end
for _,v in pairs(optc) do SHOPTN[v]=true end
function R.quote(s) return "'"..s:gsub("'","'\\''").."'" end
B.set=function(S,a) if #a==1 then local k={} for n in pairs(S.vars) do k[#k+1]=n end table.sort(k) for _,n in ipairs(k) do if S.vars[n].v then R.out(n.."="..R.quote(S.vars[n].v).."\n") end end return 0 end
  local i=2 while a[i] do local x=a[i] if x=="--" then S.pos=table.move(a,i+1,#a,1,{}) return 0 elseif x=="-" then S.opts.xtrace=nil S.opts.verbose=nil i=i+1 break elseif x=="+" and i==#a then return 0 end local s,fl=x:match("^([-+])(.+)$") if not s then break end
    local on=s=="-" for c in fl:gmatch(".") do if c=="o" then local n=a[i+1] if not n then local k={} for q,v in pairs(optc) do k[#k+1]=v end k[#k+1]="pipefail" table.sort(k) for _,v in ipairs(k) do R.out(on and string.format("%-16s%s\n",v,S.opts[v] and "on" or "off") or ("set "..(S.opts[v] and "-o " or "+o ")..v.."\n")) end else i=i+1 if not S.bash and not SHOPTN[n] then say(S,"set: Illegal option -o "..n) error({k="exit",n=2,err=true},0) end S.opts[n]=on or nil end elseif optc[c] then S.opts[optc[c]]=on or nil else say(S,"set: Illegal option -"..c) error({k="exit",n=2,err=true},0) end end i=i+1 end
  if i<=#a then S.pos=table.move(a,i,#a,1,{}) end return 0 end
-- A non-interactive shell cannot change an ignore inherited at shell startup.
function R.startign(S,n) if S.startign then return S.startign[n] end return vp.startign(n) end
-- A job launched as a process may also have inherited a later ignore as SIG_IGN.
-- Only its main strand can change that process disposition.
function R.needsrealtrap(S,n)
  if not S.sub then return true end
  if not vp.startign(n) then return false end
  local _,pid,_,shown=vp.self() return shown==pid
end
local function signum(s) if s=="EXIT" or s=="0" then return 0 end if s=="ERR" then return "ERR" end local n=s:match("^%d+$") and tonumber(s) if n then return n>0 and n<=64 and n or nil end return SIG[(s:upper():gsub("^SIG",""))] end
B.trap=function(S,a) local i=2 if a[i]=="--" then i=i+1 elseif a[i] and a[i]:match("^%-.") and a[i]~="-" and a[i]~="-l" and a[i]~="-p" then say(S,"trap: Illegal option "..a[i]:sub(1,2)) error({k="exit",n=2,err=true},0) end if not a[i] then local T=S.ptraps or S.traps local k={} for n in pairs(T) do k[#k+1]=n end table.sort(k,function(x,y) return (tonumber(x) or 99)<(tonumber(y) or 99) end) for _,n in ipairs(k) do R.out("trap -- "..R.quote(T[n]).." "..(n==0 and "EXIT" or SIGN[n] or n).."\n") end return 0 end
  S.ptraps=nil local act=a[i] if act=="-" or act:match("^%d+$") and (i==#a or not S.bash) or i==#a and not S.bash then for j=(act=="-" and i+1 or i),#a do local n=signum(a[j]) if not n then say(S,"trap: "..a[j]..": bad trap") return 1 end if tonumber(n) and not S.inter and R.startign(S,n) then goto next end S.traps[n]=nil if tonumber(n) then vp.trapmask(n,false) end if n~="ERR" and n>0 and R.needsrealtrap(S,n) then if R.drops(S,n) then vp.trapmask(n,true,false) vp.realtrap(n,"h") else vp.realtrap(n,"d") end end ::next:: end return 0 end
  for j=i+1,#a do local n=signum(a[j]) if not n then say(S,"trap: "..a[j]..": bad trap") return 1 end if tonumber(n) and not S.inter and R.startign(S,n) then goto skip end if tonumber(n) then vp.trapmask(n,true,act=="") end if n==9 or n==19 then if S.bash then S.traps[n]=act end goto skip end S.traps[n]=act if n~="ERR" and n>0 and R.needsrealtrap(S,n) then vp.realtrap(n,act=="" and "i" or "h") end ::skip:: end return 0 end
-- bash: a fatal signal the main shell does not trap still runs its EXIT trap (then it dies of the signal), so while
-- one is set the shell catches the signals whose default is to end it; __onsignal runs the trap and rethrows
local EXITSIGS={1,2,3,10,12,13,14,15}
-- R.drops(S,n): the main shell catches and drops n while it has no trap (SIGQUIT; SIGTERM too when interactive)
function R.drops(S,n) return S.bash and not S.sub and (n==3 and S.qign or n==15 and S.inter and S.isig or n==2 and S.tty) end
function R.exitsigs(S) if not S.bash or S.sub or S.inter then return end local id,pid,_,shown=vp.self() if shown~=pid then return end
  local on=S.traps[0] and S.traps[0]~="" for _,n in ipairs(EXITSIGS) do if S.traps[n]==nil and not R.startign(S,n) and not R.drops(S,n) then vp.realtrap(n,on and "h" or "d") end end end
B.kill=function(S,a) local i,sig=2,15 if a[2]=="-l" then if a[3] then local st=0 for j=3,#a do local x=a[j] local n=x:match("^%d+$") and tonumber(x) local o if n then n=n>128 and n-128 or n o=n==0 and "EXIT" or SIGN[n] else n=signum(x) o=math.type(n)=="integer" and tostring(n) end if o then R.out(o.."\n") else say(S,S.bash and "kill: "..x..": invalid signal specification" or "kill: invalid signal number or name: "..x) st=S.bash and 1 or 2 end end return st else local k={} for n in pairs(SIGN) do k[#k+1]=n end table.sort(k) for _,n in ipairs(k) do R.out(SIGN[n].."\n") end end return 0 end
  local sn if a[2]=="-s" then sn=a[3] or "" sig=signum(sn) i=4 elseif a[2] and a[2]:match("^%-.") and a[2]~="--" then sn=a[2]:sub(2) sig=signum(sn) i=3 end if a[i]=="--" then i=i+1 end if math.type(sig)~="integer" then sig=nil end if not sig then say(S,S.bash and "kill: "..sn..": invalid signal specification" or "kill: invalid signal number or name: "..sn) return S.bash and 1 or 2 end local st=0 local sent
  -- a job that ended but is still in the table is a zombie: a signal to it is no error (bash: by its job spec only;
  -- sh as dash: it was reaped, so kill fails). bash continues a stopped job only after TERM or HUP sent by its job
  -- spec; to a pid, or another signal, the job stays stopped with the signal pending (kill -INT %1 is 130 after a CONT)
  for j=i,#a do local id=a[j] local jn=id:match("^%%") local amb if jn then local jb jb,amb=R.jobspec(S,id,(#S.jobs>0 or not S.pjobs) and S.jobs or S.pjobs,"kill") id=jb and jb.id else id=id:match("^%s*[-+]?%d+%s*$") and tonumber(id) if id and (math.type(id)~="integer" or id>2147483647 or id<-2147483648) then id=nil end end local grp if id and id<0 and -id>=8388608 then id=-id for _,j in ipairs(S.jobs) do if j.id==id and j.pg then grp=true end end if not grp then id=-id end end if not id then if not S.bash then say(S,"kill: illegal pid") st=2 elseif jn then if not amb then say(S,"kill: "..a[j]..": no such job") end st=1 else say(S,"kill: `"..a[j].."': not a pid or valid job spec") st=1 end else local ended for _,x in ipairs(S.jobs) do if x.id==math.abs(id) and jn and S.bash and R.jpoll(S,x) then ended=true end end
      local ok,e=true if not ended then ok,e=vp.kill(id,sig,grp,S.bash,S.bash and (jn and 2 or 1) or nil) end if not ok then say(S,S.bash and "kill: ("..a[j]..") - "..e or "kill: "..e) st=1 else sent=true end end end local r=S.bash and sent and 0 or st S.st=r checksig(S) return r end -- bash: 0 if any was signalled; a trap for a signal sent to the shell runs after, with that status
-- the job table: S.jobs in the order started; j.n is the job's number: one more than the highest in the table (bash).
-- A job leaves the table when it was waited for or reported done; the status of a pid stays for `wait PID` (S.bgst)
-- S.jcur, S.jprev: the current (%+) and previous (%-) jobs. A new job becomes current; the one it replaces becomes
-- previous only while it still runs (bash)
local function injobs(S,j) if j then for _,x in ipairs(S.jobs) do if x==j then return true end end end return false end
local jpoll
local function jfix(S)
  -- a job gone from the table is replaced by the newest one still running (a stopped one first); one that has ended
  -- keeps its mark but never takes one
  local function pick(not1) local run for k=#S.jobs,1,-1 do local j=S.jobs[k] if j~=not1 and not jpoll(S,j) then if vp.stopped(j.id) then return j end run=run or j end end return run end
  if not injobs(S,S.jcur) then S.jcur=injobs(S,S.jprev) and S.jprev or nil S.jprev=nil end
  if not S.jcur then S.jcur=pick() end
  -- A background reader can stop again between two polls. Use the reaper's stop order, independent of job numbers.
  local sj,latest=nil,0
  for _,j in ipairs(S.jobs) do if not jpoll(S,j) then
    local stopped,seq=vp.stopped(j.id)
    if stopped and seq>latest then sj,latest=j,seq end
  end end
  if sj and S.jcur~=sj then S.jprev=S.jcur S.jcur=sj S.jstopcur=sj
  elseif not sj and S.jstopcur then if S.jcur==S.jstopcur then S.jcur=pick() S.jprev=nil end S.jstopcur=nil end
  if not injobs(S,S.jprev) or S.jprev==S.jcur then S.jprev=pick(S.jcur) end
end
function R.addjob(S,j) local n=0 for _,x in ipairs(S.jobs) do if x.n>n then n=x.n end end j.n=n+1
  if S.chldq then j.chld=true end
  local c=injobs(S,S.jcur) and S.jcur S.jobs[#S.jobs+1]=j
  if c and not jpoll(S,c) then S.jprev=c end S.jcur=j jfix(S) return j.n end
function R.dropjob(S,j) for i,x in ipairs(S.jobs) do if x==j then table.remove(S.jobs,i) break end end jfix(S) R.chldjob(S,j)
  if j.st then local b=S.bgst if not b then b={} S.bgst=b end if not b[j.id] then b[#b+1]=j.id if #b>1024 then b[table.remove(b,1)]=nil end end b[j.id]=j.st end end
-- a job spec: %N %% %+ %- %name %?text (list: the table looked in)
function R.jobspec(S,spec,list) list=list or S.jobs local n=#list
  if spec=="%%" or spec=="%+" or spec=="%" or spec=="%-" then local c,p=R.curjobs(S,list) if spec=="%-" then return p or c end return c end
  local num=tonumber(spec:match("^%%(%d+)$")) if num then for _,j in ipairs(list) do if j.n==num then return j end end return nil end
  local q,t=spec:match("^%%(%??)(.+)$") if not t then return nil end local hit for _,j in ipairs(list) do local x=j.text or "" if (q=="?" and x:find(t,1,true)) or (q=="" and x:sub(1,#t)==t) then if hit then return nil,"ambiguous",t end hit=j end end return hit end
-- (who: the builtin that says an ambiguous spec)
do local js=R.jobspec R.jobspec=function(S,spec,list,who) local j,e,t=js(S,spec,list) if e and who and S.bash then say(S,who..": "..t..": ambiguous job spec") end return j,e,t end end
-- the current and previous jobs of a table (the parent's, as a copy sees it: its own marks)
function R.curjobs(S,list) if list==S.jobs then jfix(S) return S.jcur,S.jprev end local c,p=S.pjcur,S.pjprev
  local function same(j) if not j then return nil end for _,x in ipairs(list) do if x==j or x.n==j.n then return x end end end -- the parent's list may be a copy: by number
  if c then c=same(c) end if p then p=same(p) end return c or list[#list],p or (list[#list-1]) end
function R.jpoll(S,j) return jpoll(S,j) end
function jpoll(S,j) if not j.st then local st,_,sg=vp.wait(j.id,true) if st then j.st,j.sig=st,sg end end return j.st end
-- a job of the table still running (not one that ended, nor one disowned)
function R.jobrunning(S) for _,j in ipairs(S.jobs or {}) do if not jpoll(S,j) then return true end end return false end
local SIGDESC={[1]="Hangup",[2]="Interrupt",[3]="Quit",[4]="Illegal instruction",[6]="Aborted",[7]="Bus error",[8]="Floating point exception",[9]="Killed",[10]="User defined signal 1",[11]="Segmentation fault",[12]="User defined signal 2",[13]="Broken pipe",[14]="Alarm clock",[15]="Terminated",
  [5]="Trace/breakpoint trap",[16]="Stack fault",[24]="CPU time limit exceeded",[25]="File size limit exceeded",[26]="Virtual timer expired",
  [27]="Profiling timer expired",[29]="I/O possible",[30]="Power failure",[31]="Bad system call"}
for n=34,64 do SIGDESC[n]="Real-time signal "..(n-34) end -- (glibc's names, as bash shows them)
R.sigdesc=function(n) return SIGDESC[n] or "Signal "..n end
-- a signal that interrupts wait is no status of the job: it can be waited for again
B.wait=function(S,a)
  local fstop
  -- wait for job j; a trapped signal that came meanwhile ends the wait with 128+n, even when the job ended at the same
  -- time (bash takes the signal first): its status stays with the job for the next wait
  -- (bash: a CHLD trap runs and the wait goes on)
  local function traps() if not S.trapq then return false end local c,sg=true for _,n in ipairs(S.trapq) do if n~=17 then c=false sg=n end end
    local o=S.st if sg and S.bash then S.st=128+sg end R.runtraps(S) S.st=o return not c end
  -- bash: a job that a signal killed is reported by the wait that takes its end, as a killed foreground command is
  -- (not TERM); one whose end was taken before (between commands, as bash's SIGCHLD handler does) is not
  -- (at wait's own line, not its frame's)
  local function bgrep(j,sg,co) if S.bash and sg and sg>0 and j.st==128+sg and sg~=15 then local fl=S.frameline S.frameline=nil R.bx.sigreport(S,j.id,sg,co,((j.text or ""):gsub("%s*&$",""))) S.frameline=fl end end
  local function w(j) do local st,_,sg,co=vp.wait(j.id,true) if st then j.st,j.sig=st,sg bgrep(j,sg,co) return st,nil,sg end end -- (wait took its end: reported)
    while true do if traps() then return nil,128+(S.lasttrap or 0) end local st,e,sg,co=vp.wait(j.id)
      if st then j.st,j.sig=st,sg bgrep(j,sg,co) local n=vp.pending() if n~=0 then __onsignal(n) if traps() then return nil,128+n end end return st,nil,sg end
      if e==-1 then return 127 end if e==-4 and not fstop then return 128+(vp.stopped(j.id) or 20) end
      local n=vp.pending() if n~=0 then __onsignal(n) if traps() then return nil,128+n end end end end
  local i,anyn,pv=2
  -- (bash: options as getopt reads them: -npid, -fp var)
  if S.bash then local opts,j=R.bx.getopt(S,a,2,"fnp:","wait [-fn] [-p var] [id ...]") if not opts then return j end
    for _,p in ipairs(opts) do if p[1]=="n" then anyn=true elseif p[1]=="f" then fstop=true else pv=p[2] end end i=j
  elseif a[i]=="--" then i=i+1 end
  -- -p: the variable is unset first; it is set only to the id of a job whose end wait takes
  if pv and S.bash and not R.bx.lvname(pv) then say(S,"wait: `"..pv.."': not a valid identifier") return 1 end
  if pv then local r=S.vars[pv] if r and r.ro then say(S,"wait: "..pv..": cannot unset: readonly variable") return 1 end if not pv:find("[",1,true) then R.bx.BB.unset(S,{"unset","-v",pv}) end end
  local function setp(id) local en,ex if pv then en,ex=pv:match("^([%a_][%w_]*)%[(.*)%]$") end if en and id then R.bx.assign(S,en,R.bx.aindex(S,en,ex,nil,true),false,tostring(id)) elseif pv and id then R.bx.assign(S,pv,nil,false,tostring(id)) elseif pv and not en then R.bx.BB.unset(S,{"unset","-v",pv}) end end -- (each operand: its id, or none)
  -- the jobs named (none: all of them)
  local sel,st={},127 local named=a[i]~=nil
  for k=i,#a do local x=a[k] local j if x:match("^%%") then local amb,at j,amb,at=R.jobspec(S,x,nil,anyn and "wait") if not j then if S.bash and anyn then say(S,"wait: "..x..": no such job") elseif S.bash then j={msg="wait: "..(amb and at..": ambiguous job spec" or x..": no such job"),st=127} end st=127 end
    else local id=x:match("^%-?%d+$") and tonumber(x)
      if S.bash then local d=x:match("^(%d+)%s*$") id=d and math.tointeger(tonumber(d)) if id and id>2147483647 then id=nil end end -- (bash: digits, blanks after them, a C int)
      if not id and S.bash and anyn then say(S,"wait: warning: "..x..": job specification requires leading `%'") say(S,"wait: `"..x.."': not a pid or valid job spec")
      elseif not id and S.bash then j={msg="wait: `"..x.."': not a pid or valid job spec",st=1}
      elseif not id then say(S,"wait: "..x..": bad pid") return 2 end
      if id then
      for _,y in ipairs(S.jobs) do if y.id==id then j=y break end end
      if not j and S.psubj then j=S.psubj[id] end -- bash: a process substitution can be waited for (its status stays)
      if not j then if S.bgst and S.bgst[id] then j={id=id,st=S.bgst[id],gone=true} else j={id=id,stray=true} if S.bash and anyn then say(S,"wait: `"..x.."': not a pid or valid job spec") end end end end end
    if j then sel[#sel+1]=j end end
  if anyn then -- the next job to end (of those named, or of all): its status
    if not named then sel={} for _,j in ipairs(S.jobs) do sel[#sel+1]=j end if S.psublast and not S.psublast.st then sel[#sel+1]=S.psublast end end
    local live={} for _,j in ipairs(sel) do if not j.gone and not j.stray and not j.msg and not (not j.st and vp.stopped(j.id)) then live[#live+1]=j end end -- a stopped job is not waited for
    -- (none running, a pid named whose status was saved: the one saved first, bash)
    if named and #live==0 and S.bgst then local g={} for _,j in ipairs(sel) do if j.gone then g[j.id]=j end end
      for _,id in ipairs(S.bgst) do local j=g[id] if j then if S.bash and S.opts.posix then S.bgst[j.id]=nil end setp(j.id) return j.st end end end
    -- (bash: while another job of the table runs, a stopped one named may be continued meanwhile: the wait goes on
    -- until one named ends, or none named runs once no job of the table does)
    local function others() local o={} if named and S.bash then for _,j in ipairs(S.jobs) do if not jpoll(S,j) and not vp.stopped(j.id) then o[#o+1]=j end end end return o end
    local oth=others()
    if #live==0 and #oth==0 then setp(nil) return 127 end
    while true do
      for _,j in ipairs(live) do if not j.st then local st,_,sg,co=vp.wait(j.id,true) if st then j.st,j.sig=st,sg bgrep(j,sg,co) end end
        if j.st then R.dropjob(S,j) if S.bash and S.opts.posix and S.bgst then S.bgst[j.id]=nil end setp(j.id) return j.st end end
      local ids,seen={},{} for _,j in ipairs(live) do ids[#ids+1]=j.id seen[j.id]=true end
      for _,j in ipairs(oth) do if not seen[j.id] then ids[#ids+1]=j.id end end
      local k=vp.waitany(ids) if not k then local n=vp.pending() if n~=0 then __onsignal(n) end if traps() then return 128+(S.lasttrap or n) end end
      if #oth>0 then live={} for _,j in ipairs(sel) do if not j.gone and not j.stray and not j.msg and (j.st or not vp.stopped(j.id)) then live[#live+1]=j end end
        oth=others() if #live==0 and #oth==0 then setp(nil) return 127 end end end end
  if named then
    for _,j in ipairs(sel) do
      if j.msg then say(S,j.msg) st=j.st
      elseif j.stray and S.disowned and S.disowned[j.id] then st=0
      elseif j.stray then if S.bash then say(S,"wait: pid "..j.id.." is not a child of this shell") end st=127
      elseif j.gone then st=j.st if S.bash and S.opts.posix and S.bgst then S.bgst[j.id]=nil end
      else local e if not j.st then st,e=w(j) if not st then return e end elseif j.untold then j.untold=nil bgrep(j,j.sig) end if j.st then st=j.st R.dropjob(S,j) if S.bash and S.opts.posix and S.bgst then S.bgst[j.id]=nil end if j.psub and S.bash and S.opts.posix and S.psubj then S.psubj[j.id]=nil end end end -- stopped (128+its signal): still a job
      setp(not j.msg and not j.stray and j.id) end
    return st end
  -- bash keeps the job of $! when it had ended before the wait: it is reported (jobs) once
  local keep for _,j in ipairs(S.jobs) do local was=j.st if j.id==S.bang and jpoll(S,j) and S.bash then keep=j if not was then bgrep(j,j.sig) end end end -- (taken here: wait reports it)
  local k=1 while S.jobs[k] do local j=S.jobs[k] if j==keep then k=k+1 else if not j.st then local st,e=w(j) if not st then return e end end
      if j.st then R.dropjob(S,j) else if S.bash then say(S,"wait: warning: job "..j.n.."["..j.id.."] stopped") end k=k+1 end end end -- stopped: it stays a job
  if S.psublast and not S.psublast.st and S.bang==S.psublast.id then local st,e=w(S.psublast) if not st then return e end end -- bash: and the last process substitution, while $! is it
  -- (and process substitutions that have ended are forgotten: waited for by pid then, none is a child, bash)
  if S.bash and S.psubj then for k,j in pairs(S.psubj) do if not j.st then local st,_,sg=vp.wait(k,true) if st then j.st,j.sig=st,sg end end if j.st then S.psubj[k]=nil if S.psublast==j then S.psublast=nil end end end end
  S.bgst=nil if keep then S.jcur=nil S.jprev=nil end return 0 end -- bash: after waiting for all, no pid is known (and the job kept has no mark)
do local w0=B.wait B.wait=function(S,a)
  local r=w0(S,a)
  if S.coprocs then R.bx.coprocnote(S) end
  R.chldpoll(S)
  -- A job reaped by wait can queue CHLD just as wait finishes. Run it with
  -- the same status as during the wait, before simpledone applies any !.
  if S.bash and S.trapq then
    for _,sig in ipairs(S.trapq) do if sig~=SIG.CHLD then return r end end
    R.runtraps(S)
  end
  return r
end end
-- (bash: an exit right after jobs ends the shell with jobs stopped, they have been seen: S.jobwarn)
B.jobs=function(S,a) a=a or {} if S.bash then S.jobwarn=2 end local o,i,rc={},2,0 if S.coprocs then R.bx.coprocnote(S) end
  if S.bash and a[2]=="-x" then if not a[3] then say(S,"jobs: -x: option requires an argument") return 2 end
    local argv={} for k=3,#a do local x=a[k] if x:match("^%%") then local j=R.jobspec(S,x) if j then x=tostring(j.id) end end argv[#argv+1]=x end
    return R.exec(S,argv) end
  while a[i] and a[i]:match("^%-.") and a[i]~="--" do for c in a[i]:sub(2):gmatch(".") do if ("lprsn"):find(c,1,true) then o[c]=true if c=="l" then o.p=nil elseif c=="p" then o.l=nil end else say(S,"jobs: -"..c..": invalid option") return 2 end end i=i+1 end
  if a[i]=="--" then i=i+1 end
  local own=#S.jobs>0 or not S.pjobs local list=own and S.jobs or S.pjobs
  local sel=list if a[i] then sel={} for k=i,#a do local x=a[k] if S.bash and not x:match("^%%") then say(S,"jobs: warning: "..x..": job specification requires leading `%'") x="%"..x end local j=R.jobspec(S,x,list,"jobs") if j then sel[#sel+1]=j else say(S,"jobs: "..a[k]..": no such job") rc=1 end end end
  local cur,prev=R.curjobs(S,list) local told={}
  for _,j in ipairs(sel) do if own then jpoll(S,j) end
    local stopped=not j.st and (own and vp.stopped(j.id) or not own and j.pstop)
    local stopd=stopped and o.l and ({[19]="Stopped (signal)",[21]="Stopped (tty input)",[22]="Stopped (tty output)"})[stopped] or "Stopped" -- bash: the stop signal in the long form
    local state=j.st and (j.sig and (SIGDESC[j.sig] or "Signal "..j.sig) or j.st==0 and "Done" or "Exit "..j.st) or stopped and stopd or "Running"
    if (o.r and (j.st or stopped)) or (o.s and not stopped) or (o.n and j.shown==state) then goto next end
    j.shown=state
    if o.p then R.out(j.id.."\n")
    else local m=j==cur and "+" or j==prev and "-" or " "
      R.out("["..j.n.."]"..m.." "..(o.l and string.format(S.bash and "%5d " or "%d ",j.id) or " ")..string.format("%-27s",state)..(j.text or "")..((not j.st and not stopped and j.text) and " &" or "").."\n") end
    -- (-p: only pids, the jobs stay, bash)
    if j.st and own and not o.p then told[#told+1]=j end
    ::next:: end
  for _,j in ipairs(told) do R.dropjob(S,j) end return rc end
local function pickjob(S,a)
  if a[2] then return R.jobspec(S,a[2]:match("^%%") and a[2] or "%"..a[2]) end
  local function ok(j) return (j.fg or j.pg) and not j.st end
  local cur=R.curjobs(S,S.jobs)
  if cur and ok(cur) then return cur end
  -- The current job can keep its mark until its end is reported.
  for i=#S.jobs,1,-1 do if ok(S.jobs[i]) then return S.jobs[i] end end
end
-- with a terminal (a prompt), or monitor mode on (jobs in groups of their own, as bash allows in a script)
local function jobcmd(S,a) if not ((S.prompt and vp.jobctl()) or (S.bash and S.opts.monitor)) then say(S,a[1]..": no job control") return nil end local j=pickjob(S,a) if not j or j.st then say(S,a[1]..": "..(S.bash and (a[2] or "current")..": " or "").."no such job") return nil end if not (j.fg or j.pg) then say(S,a[1]..": not a job with a terminal") return nil end return j end
B.fg=function(S,a) local j=jobcmd(S,a) if not j then return 1 end R.out(j.text.."\n") if not vp.termfg(j.id,true) then vp.kill(j.id,18) j.st=R.waitfor(S,j.id) if S.wstop then j.st=nil end return j.st or 128+(vp.stopped(j.id) or 20) end return R.fgwait(S,j.id,nil,j) end
B.bg=function(S,a) local rc=0 for k=2,math.max(#a,2) do local j=jobcmd(S,{a[1],a[k]}) if not j then rc=1 elseif S.bash and not vp.stopped(j.id) then say(S,"bg: job "..j.n.." already in background") else vp.kill(j.id,18) S.bang=j.id local cur,prev=R.curjobs(S,S.jobs) R.out("["..j.n.."]"..(j==cur and "+" or j==prev and "-" or " ").." "..j.text.." &\n") end end return rc end -- each job named (none: the current one)
B.umask=function(S,a) if a[2]=="-S" then local m=vp.umask() local function p(n) local x=7&~(m>>n) return ((x&4)>0 and "r" or "")..((x&2)>0 and "w" or "")..((x&1)>0 and "x" or "") end R.out("u="..p(6)..",g="..p(3)..",o="..p(0).."\n") return 0 end if a[2] then local n=tonumber(a[2],8) if not n or a[2]:match("[89]") then local m=(~vp.umask())&511 local m0=m if (","..a[2]..","):find(",,",1,true) then say(S,"umask: Illegal mode: "..a[2]) return 1 end for cl in a[2]:gmatch("[^,]+") do local who,ops=cl:match("^([ugoa]*)([-+=].*)$") if not who then say(S,"umask: Illegal mode: "..a[2]) return 2 end if who=="" or who:find("a") then who="ugo" end
        for op,pm in ops:gmatch("([-+=])([^-+=]*)") do local bits=0 for c in pm:gmatch(".") do local sh={u=6,g=3,o=0} if c=="r" then bits=bits|4 elseif c=="w" then bits=bits|2 elseif c=="x" or c=="X" then bits=bits|1 elseif sh[c] then bits=bits|((m0>>sh[c])&7) elseif c~="s" and c~="t" then say(S,"umask: Illegal mode: "..a[2]) return 2 end end
          for w in who:gmatch(".") do local sh=({u=6,g=3,o=0})[w] if op=="+" then m=m|(bits<<sh) elseif op=="-" then m=m&~(bits<<sh) else m=(m&~(7<<sh))|(bits<<sh) end end end end
      n=(~m)&511 end vp.umask(n) else R.out(string.format("%04o\n",vp.umask())) end return 0 end
B.read=function(S,a) local i,raw=2,false while a[i] and a[i]:match("^%-") do if a[i]=="-r" then raw=true elseif a[i]=="--" then i=i+1 break else say(S,"read: unsupported option "..a[i]) return 2 end i=i+1 end local names=table.move(a,i,#a,1,{}) if #names==0 then names={"REPLY"} end for _,n in ipairs(names) do if not n:match("^[%a_][%w_]*$") then say(S,"read: "..n..": bad variable name") return 2 end end
  -- q marks escaped byte positions in the assembled line; ordinary text stays in whole pieces.
  local buf,q={},{} local eof=false local len=0
  -- NUL bytes are dropped, as dash and bash do: a value never holds one
  -- A regular file is read in blocks and sought back past the consumed newline. Pipes and terminals consume
  -- only the current line, so a following builtin or child can read the remaining input from the same fd.
  while true do local l,ok=vp.readdelim(0,"\n",false) if not ok then eof=true checksig(S) end
    if l:find("\0",1,true) then l=l:gsub("%z","") end
    if raw or not l:find("\\",1,true) then buf[#buf+1]=l break end
    local k,cont=1,false
    while k<=#l do local b=l:find("\\",k,true) local s=l:sub(k,b and b-1 or -1)
      buf[#buf+1]=s len=len+#s
      if not b then break end
      if b==#l then cont=ok break end
      buf[#buf+1]=l:sub(b+1,b+1) len=len+1 q[len]=true k=b+2
    end
    if not cont then break end end
  local line=concat(buf)
  if i>#a then R.set(S,"REPLY",line) return eof and 1 or 0 end
  local ifs=getv(S,"IFS") if ifs==nil then ifs=" \t\n" end
  local function isw(k) local c=line:sub(k,k) return c~="" and not q[k] and ifs:find(c,1,true) and (c==" " or c=="\t" or c=="\n") end
  local function iss(k) local c=line:sub(k,k) return c~="" and not q[k] and ifs:find(c,1,true) end
  local p,n=1,#line
  local cls=ifs~="" and "["..ifs:gsub("(%W)","%%%1").."]"
  -- Find delimiters in C for ordinary text; an escaped delimiter is skipped by its byte position.
  local function nextsep(k)
    if not cls then return n+1 end
    while k<=n do local d=line:find(cls,k) if not d then return n+1 end if not q[d] then return d end k=d+1 end
    return n+1
  end
  while isw(p) do p=p+1 end
  -- (the last name takes the rest, less trailing IFS whitespace; a final delimiter goes too when the rest holds no
  -- other one: "a:" is a, "a b:" stays a b:, bash and POSIX)
  for vi=1,#names do local v
    if vi<#names then local s=p p=nextsep(p) v=line:sub(s,p-1) while isw(p) do p=p+1 end if p<=n and iss(p) and not isw(p) then p=p+1 while isw(p) do p=p+1 end end
    else local e=n while e>=p and isw(e) do e=e-1 end
      if e>=p and iss(e) and not isw(e) then local t=e-1 while t>=p and isw(t) do t=t-1 end if nextsep(p)>t then e=t end end
      v=line:sub(p,e) end
    R.set(S,names[vi],v) end
  return eof and 1 or 0 end
-- a shipped utility is the file on PATH it stands in for (spec/01 "Finding a shipped utility on PATH"): type and
-- command -v name that file; with none there, ours is a builtin
local SHRES={["if"]=1,["then"]=1,["else"]=1,["elif"]=1,fi=1,["do"]=1,done=1,case=1,esac=1,["while"]=1,["until"]=1,["for"]=1,["{"]=1,["}"]=1,["!"]=1,["in"]=1}
local function kindof(S,name) local k,im=R.resolve(S,name)
  if not S.bash and (k=="applet" or k=="lua") then local p=R.ownpath(S,name) if p then return "external",p end end
  if not k and not S.bash and SHRES[name] then return "keyword" end
  return k,im end
local function cmdv(S,o,n) local k,im=kindof(S,n) if S.aliases and S.aliases[n] then R.out(o=="-v" and "alias "..n.."="..R.quote(S.aliases[n]).."\n" or n.." is an alias for "..S.aliases[n].."\n") return 0 end if not k then if o=="-V" then say(S,n..": not found") end return 127 end R.out((o=="-V" and (k=="external" and n.." is " or "") or "")..(k=="external" and im or n)..(o=="-V" and k~="external" and " is a "..(k=="special" and "special shell builtin" or k=="builtin" and "shell builtin" or k=="keyword" and "shell keyword" or k) or "").."\n") return 0 end
B.command=function(S,a)
  local i,dp,query=2
  while a[i] and a[i]:match("^%-[pvV]+$") do
    for opt in a[i]:gmatch("[pvV]") do if opt=="p" then dp=true else query="-"..opt end end
    i=i+1
  end
  if a[i]=="--" then i=i+1 end
  if not a[i] then return 0 end
  -- command -p changes the search path only. The command keeps the caller's variables.
  local lookup=S
  if dp then
    local vars=setmetatable({PATH={v="/usr/bin:/bin"}},{__index=S.vars})
    lookup=setmetatable({vars=vars},{__index=S})
  end
  if query then
    local st=0
    for j=i,#a do local r=cmdv(lookup,query,a[j]) if r~=0 then st=r end end
    return st
  end
  local n=table.move(a,i,#a,1,{}) local ok,r=pcall(R.exec,S,n,nil,true,nil,lookup) if ok then return r end if type(r)=="table" and r.k=="exit" and r.err and R.special[n[1]] then return r.n end error(r,0) end
B.type=function(S,a) local st=0 for i=2,#a do local k,im=kindof(S,a[i]) if S.aliases and S.aliases[a[i]] then R.out(a[i].." is an alias for "..S.aliases[a[i]].."\n") elseif k then R.out(a[i].." is "..(k=="external" and im or "a "..(k=="special" and "special shell builtin" or (k=="builtin" or k=="lua" or k=="applet") and "shell builtin" or k=="function" and "shell function" or k=="keyword" and "shell keyword" or k)).."\n") else R.out(a[i]..": not found\n") st=127 end end return st end
B.alias=function(S,a) S.aliases=S.aliases or {} S.aliasgen=(S.aliasgen or 0)+1 local st=0 local i=2 local pf=S.bash and "alias " or "" local all=false
  -- (bash: options as getopt takes them: -p, repeated or not; another letter is refused with the usage)
  if S.bash then while a[i] and a[i]:sub(1,1)=="-" and #a[i]>1 and a[i]~="--" do local bad=a[i]:match("[^p]",2) if bad then say(S,"alias: -"..bad..": invalid option") vp.write(2,"alias: usage: alias [-p] [name[=value] ... ]\n") return 2 end all=true i=i+1 end
    if not all and S.opts.posix then pf="" end end
  if a[i]=="--" then i=i+1 end -- (bash in posix mode: no "alias " but with -p)
  -- (bash: a name starting with - after "alias --"; a lone ' as \')
  local function show(n) local v=S.aliases[n] local q=(S.bash and v=="'") and "\\'" or R.quote(v) R.out(pf..((S.bash and pf~="" and n:sub(1,1)=="-") and "-- " or "")..n.."="..q.."\n") end
  -- (bash: by the first character as a signed char, then bytewise: é before B)
  if not a[i] or all then local k={} for n in pairs(S.aliases) do k[#k+1]=n end
    if S.bash then local function sg(c) c=c or 0 return c>127 and c-256 or c end
      table.sort(k,function(x,y) local p,q=sg(x:byte(1)),sg(y:byte(1)) if p~=q then return p<q end for j=2,math.max(#x,#y) do local u,v=x:byte(j) or -1,y:byte(j) or -1 if u~=v then return u<v end end return false end)
    else table.sort(k) end
    for _,n in ipairs(k) do show(n) end return 0 end
  for j=i,#a do local n,v=a[j]:match("^([^=]+)=(.*)$") if n and S.bash and n:find("[%s;|&()<>'\"`\\%$/]") then say(S,"alias: `"..n.."': invalid alias name") st=1 elseif n then if S.bash then R.bx.aliasdef(S,n,v) else S.aliases[n]=v end elseif S.aliases[a[j]] then show(a[j]) else say(S,"alias: "..a[j]..": not found") st=1 end end return st end
B.unalias=function(S,a) S.aliasgen=(S.aliasgen or 0)+1 if a[2]=="-a" then S.aliases={} return 0 end local st=0 for j=a[2]=="--" and 3 or 2,#a do if true then if S.aliases and S.aliases[a[j]] then S.aliases[a[j]]=nil else say(S,"unalias: "..a[j]..": not found") st=1 end end end return st end
-- ulimit: the limits of the processes this shell starts (vp.rlimit: kept per strand and set in each child; the shell's
-- own process keeps its limits, as a low -v or -s would take the runtime's threads). Options and texts are bash's:
-- each option may take its value (the rest of its word, or the next word that is not an option), several options
-- or -a show descriptions, setting changes both limits unless -H or -S
-- letter = {resource, description, unit, factor}; -c and -f count 512-byte blocks in POSIX (sh), 1024 in bash
local ULIM={R={15,"real-time non-blocking time","microseconds",1},c={4,"core file size","blocks",1024},d={2,"data seg size","kbytes",1024},
  e={13,"scheduling priority",nil,1},f={1,"file size","blocks",1024},i={11,"pending signals",nil,1},l={8,"max locked memory","kbytes",1024},
  m={5,"max memory size","kbytes",1024},n={7,"open files",nil,1},p={nil,"pipe size","512 bytes",512},q={12,"POSIX message queues","bytes",1},
  r={14,"real-time priority",nil,1},s={3,"stack size","kbytes",1024},t={0,"cpu time","seconds",1},u={6,"max user processes",nil,1},
  v={9,"virtual memory","kbytes",1024},x={10,"file locks",nil,1}}
local ULORD={"R","c","d","e","f","i","l","m","n","p","q","r","s","t","u","v","x"}
B.ulimit=function(S,a)
  local function usage(o) say(S,"ulimit: "..o..": invalid option") vp.write(2,"ulimit: usage: ulimit [-SHabcdefiklmnpqrstuvxPRT] [limit]\n") return 2 end
  local hard,soft,all,ops=false,false,false,{} local i=2
  while a[i] and a[i]:match("^%-.") do local w=a[i] i=i+1 if w=="--" then break end
    local j=2 while j<=#w do local c=w:sub(j,j) j=j+1
      if c=="H" then hard=true elseif c=="S" then soft=true elseif c=="a" then all=true
      elseif ULIM[c] then local v if j<=#w then v=w:sub(j) j=#w+1 elseif a[i] and not a[i]:match("^%-") then v=a[i] i=i+1 end ops[#ops+1]={c,v}
      else return usage("-"..c) end end end
  if a[i] then if #ops==0 then ops[1]={"f",a[i]} elseif ops[#ops][2]==nil then ops[#ops][2]=a[i] end end
  if #ops==0 and not all then ops[1]={"f"} end
  local function fac(c) return (c=="c" or c=="f") and (not S.bash or S.opts.posix) and 512 or ULIM[c][4] end
  local function get(c) local u=ULIM[c] if not u[1] then return 8,8 end local so,ha=vp.rlimit(u[1]) return so,ha end
  -- limits are unsigned: -1 is unlimited, other negative integers are 2^63 and up
  local function ustr(v) if v>=0 then return tostring(v) end local q=(v>>1)//5 return tostring(q)..tostring(v-q*10) end
  local function udiv(v,f) local s=0 while f>1 do f=f>>1 s=s+1 end return v>>s end -- (the units are powers of two)
  local function show(c,desc) local so,ha=get(c) local v=(hard and not soft) and ha or so
    local t=v==-1 and "unlimited" or ustr(c=="p" and v or udiv(v,fac(c)))
    if desc then local u=ULIM[c] local us=u[3] and "("..u[3]..", -"..c..") " or "(-"..c..") " t=string.format("%-20s %20s",u[2],us)..t end
    R.out(t.."\n") end
  if all then for _,c in ipairs(ULORD) do show(c,true) end return 0 end
  local rc,many=0,#ops>1
  for _,o in ipairs(ops) do local c,v=o[1],o[2] local u=ULIM[c]
    if v==nil then show(c,many)
    else local n
      if v=="unlimited" then n=-1 elseif v=="hard" or v=="soft" then local so,ha=get(c) n=v=="hard" and ha or so
      elseif v:match("^%d+$") then n=0 -- unsigned, times the unit; what does not fit (or is unlimited's value) is out of range
        for d in v:gmatch("%d") do local m=n*10+tonumber(d) if math.ult(0x1999999999999999,n) or (n~=0 and math.ult(m,n*10)) then n=nil break end n=m end
        local f=fac(c) if n and c~="p" then local s=0 while f>1 do f=f>>1 s=s+1 end if s>0 and (n>>(64-s))~=0 then n=nil else n=n<<s end end
        if not n and S.bash then say(S,"ulimit: "..v..": limit out of range") rc=1 break end
      elseif v:match(S.bash and "^0x" or "^0[xX]") then say(S,"ulimit: "..v..": invalid hex number") return 1
      elseif S.bash and v:match("^0%d") then say(S,"ulimit: "..v..": invalid octal number") return 1
      else say(S,"ulimit: "..v..": invalid number") return 1 end
      local ok,e
      if not n then ok,e=nil,"Numerical result out of range" elseif not u[1] then ok,e=nil,"Invalid argument"
      else local so,ha=get(c)
        -- (bash: unlimited for the soft limit alone is as far as the hard one goes)
        if S.bash and n==-1 and soft and not hard and ha~=-1 then n=ha end
        if hard or not soft then ha=n end if soft or not hard then so=n end ok,e=vp.rlimit(u[1],so,ha) end
      if not ok then say(S,"ulimit: "..u[2]..": cannot modify limit: "..e) rc=1 break end end end
  return rc end
B.hash=function(S,a) S.owncache=nil local st=0 for i=2,#a do local n=a[i] if n~="-r" and not n:find("/",1,true) and not R.resolve(S,n) then say(S,"hash: "..n..": not found") st=1 end end return st end
local function mins(t) return string.format("%dm%.6fs",t//60,t%60) end
B.times=function() local u,s,cu,cs=vp.rusage() R.out(mins(u).." "..mins(s).."\n"..mins(cu).." "..mins(cs).."\n") return 0 end
B.getopts=function(S,a) local spec,name=a[2],a[3] if not name then if S.bash then vp.write(2,"getopts: usage: getopts optstring name [arg ...]\n") else say(S,"getopts: usage") end return 2 end if not S.bash and not name:match("^[%a_][%w_]*$") then say(S,"getopts: "..name..": bad variable name") return 2 end local args=a[4] and table.move(a,4,#a,1,{}) or S.pos local ov=R.get(S,"OPTIND") local ind=tonumber(ov or "1") or 1 local orec=S.vars.OPTIND local go=orec and orec.go
  -- (bash: the index is read as atoi reads it, into a C int: its leading whole number, 0 for none, strtol's bound past
  -- 64 bits, then its low 32 bits; OPTIND that could not be set, readonly, leaves getopts at the place it reached, which
  -- it keeps for itself: go.failed, as the value it was left with may be none)
  if S.bash then local w=ov and (ov:match("^%s*([-+]?%d+)") or "0") or "1"
    ind=math.tointeger(tonumber(w)) or (w:sub(1,1)=="-" and math.mininteger or math.maxinteger)
    ind=((ind+0x80000000)&0xffffffff)-0x80000000
    if go and go.failed and go.stuck==ov then ind=go.ind end end
  -- (bash: OPTIND below 1 or no whole number starts the parse again; OPTIND keeps its attributes and is set as any
  -- assignment sets it, so a readonly one is told and stays)
  if S.bash and (math.tointeger(ind)==nil or ind<1) then ind=1 go=nil end
  -- (new arguments: the place in a word starts again; bash keeps it while OPTIND is not assigned, whatever the words)
  local src=a[4] and table.concat(args,"\0") or S.pos
  local off=(go and go.ind==ind and (go.src==src or S.bash)) and go.off or 1
  local quiet=spec:sub(1,1)==":" local arg=args[ind]
  -- (a place past the end of a word that has changed under it: the word from its start)
  if S.bash and arg and off>#arg then off=1 end
  -- (bash: inside a word, getopts goes on in it whatever OPTIND was set to since, but 1)
  if S.bash and go and go.src==src and go.word and go.off>1 and ind<=#args then arg=go.word off=go.off end
  -- (bash: OPTARG unset keeps its attributes: declare -x OPTARG)
  -- (bash: unset as unset -v does it, a caller's local taken away and the one beneath shown)
  local function noarg() local r=S.vars.OPTARG if S.bash and r and r.ro then r.v=nil elseif S.bash and r then R.bx.BB.unset(S,{"unset",r.n and "-n" or "-v","OPTARG"}) else S.vars.OPTARG=nil end end
  -- (bash: an option that takes no argument leaves OPTARG there with no value, its attributes kept)
  local function flagarg() if not S.bash then return noarg() end local r=S.vars.OPTARG if not r then S.vars.OPTARG={x=S.opts.allexport or nil} elseif not r.a and not r.A and not r.ro then r.v=r.i and "0" or nil end end
  -- (bash: a readonly OPTARG is told, getopts goes on)
  local function optarg(v) local ok,e=pcall(R.set,S,"OPTARG",v) if not ok and not (S.bash and type(e)=="table" and e.k=="abort") then error(e,0) end end
  -- bash: getopt(3)'s wording under $0, silenced by OPTERR=0
  local function gomsg(sh,bm) if S.bash then local oe=R.get(S,"OPTERR") if not (oe and oe~="" and (tonumber(oe:match("^%s*([-+]?%d*)")) or 0)==0) then vp.write(2,(S.arg0 or "bash")..": "..bm.."\n") end else say(S,sh) end end local function fin(c,st) local ok,e=pcall(R.set,S,name,c) local ok2,e2=pcall(R.set,S,"OPTIND",tostring(ind)) local rr=S.vars.OPTIND if rr then rr.go={ind=ind,off=off,src=src,word=off>1 and arg or nil,failed=not ok2 or nil,stuck=not ok2 and R.get(S,"OPTIND") or nil} end
    -- bash: a readonly name fails getopts (1 at the end of the options, else 2); a readonly OPTIND is only told
    if not ok2 and not (S.bash and type(e2)=="table" and e2.k=="abort") then error(e2,0) end
    if not ok then if S.bash and type(e)=="table" and e.k=="abort" then return st==1 and 1 or 2 end error(e,0) end return st end
  if not arg or (off==1 and (arg:sub(1,1)~="-" or arg=="-")) then noarg() if S.bash and ind>#args+1 then ind=#args+1 end return fin("?",1) end if off==1 and arg=="--" then ind=ind+1 noarg() return fin("?",1) end
  if off==1 then off=2 end local c=arg:sub(off,off) off=off+1 local at=c~=":" and spec:find(c,1,true) local rest=arg:sub(off) if off>#arg then ind=ind+1 off=1 end
  if not at then if quiet then optarg(c) else noarg() gomsg("Illegal option -"..c,"illegal option -- "..c) end return fin("?",0) end
  if spec:sub(at+1,at+1)==":" then if off~=1 then optarg(rest) ind=ind+1 off=1 else if rest=="" then local v=args[ind] if not v then ind=ind if quiet then optarg(c) return fin(":",0) end noarg() gomsg("No arg for -"..c.." option","option requires an argument -- "..c) return fin("?",0) end ind=ind+1 optarg(v) else optarg(rest) end end else flagarg() end
  -- (bash: ? in the optstring is found, and then taken as the error it stands for: OPTARG ? when quiet, else unset)
  -- (one taking an argument keeps it)
  if S.bash and c=="?" and spec:sub(at+1,at+1)~=":" then if quiet then optarg("?") else noarg() end end
  return fin(c,0) end
-- test
local un={["-e"]=function(x) return vp.stat(x) end,["-f"]=function(x) return (vp.stat(x) or {}).type=="f" end,["-d"]=function(x) return (vp.stat(x) or {}).type=="d" end,["-h"]=function(x) return (vp.stat(x,true) or {}).type=="l" end,["-p"]=function(x) return (vp.stat(x) or {}).type=="p" end,["-S"]=function(x) return (vp.stat(x) or {}).type=="s" end,["-b"]=function(x) return (vp.stat(x) or {}).type=="b" end,["-c"]=function(x) return (vp.stat(x) or {}).type=="c" end,["-s"]=function(x) return ((vp.stat(x) or {}).size or 0)>0 end,["-r"]=function(x) return vp.access(x,"r") end,["-w"]=function(x) return vp.access(x,"w") end,["-x"]=function(x) return vp.access(x,"x") end,["-n"]=function(x) return x~="" end,["-o"]=function(x) return R.cur and R.cur.opts[x] end,["-z"]=function(x) return x=="" end,["-u"]=function(x) return ((vp.stat(x) or {mode=0}).mode&2048)>0 end,["-g"]=function(x) return ((vp.stat(x) or {mode=0}).mode&1024)>0 end,["-k"]=function(x) return ((vp.stat(x) or {mode=0}).mode&512)>0 end} un["-L"]=un["-h"]
un["-O"]=function(x) return (vp.stat(x) or {}).own end
un["-G"]=function(x) return (vp.stat(x) or {}).grp end
local function int(S,x) local v=x:match("^%s*([-+]?%d+)%s*$") if not v or not math.tointeger(tonumber(v)) then say(S,"test: Illegal number: "..x) error({k="test"},0) end return math.tointeger(tonumber(v)) end
un["-t"]=function(x,S)
  local fd=int(S,x)
  return fd>=0 and fd<=2147483647 and vp.isatty(fd)
end
local bi={["="]=function(S,a,c) return a==c end,["=="]=function(S,a,c) return a==c end,["!="]=function(S,a,c) return a~=c end,["<"]=function(S,a,c) return a<c end,[">"]=function(S,a,c) return a>c end,["-eq"]=function(S,a,c) return int(S,a)==int(S,c) end,["-ne"]=function(S,a,c) return int(S,a)~=int(S,c) end,["-lt"]=function(S,a,c) return int(S,a)<int(S,c) end,["-le"]=function(S,a,c) return int(S,a)<=int(S,c) end,["-gt"]=function(S,a,c) return int(S,a)>int(S,c) end,["-ge"]=function(S,a,c) return int(S,a)>=int(S,c) end,["-nt"]=function(S,a,c) local x,y=vp.stat(a),vp.stat(c) return x and (not y or x.mtime>y.mtime) end,["-ot"]=function(S,a,c) local x,y=vp.stat(a),vp.stat(c) return y and (not x or x.mtime<y.mtime) end}
bi["-ef"]=function(S,a,c) local x,y=vp.stat(a),vp.stat(c) return x and y and x.ino==y.ino and x.dev==y.dev end
local function testx(S,t) local n=#t local function ev(l,h) local k=h-l+1
    if k<=0 then return false elseif k==1 then return t[l]~="" end
    if k==2 then if t[l]=="!" then return t[h]=="" end local u=un[t[l]] if u then return u(t[h],S) end say(S,"test: "..t[l]..": unexpected operator") error({k="test"},0) end
    if k==3 then local o=bi[t[l+1]] if o then return o(S,t[l],t[h]) end if t[l+1]=="-a" then return t[l]~="" and t[h]~="" elseif t[l+1]=="-o" then return t[l]~="" or t[h]~="" end if t[l]=="!" then return not ev(l+1,h) end if t[l]=="(" and t[h]==")" then return ev(l+1,h-1) end say(S,"test: unexpected operator") error({k="test"},0) end
    if k==4 and t[l]=="!" then return not ev(l+1,h) end
    local i,orx=l local function prim() if t[i]=="!" then i=i+1 return not prim() end if t[i]=="(" then i=i+1 local r=orx() if t[i]==")" then i=i+1 end return r end
      if i+2<=h and bi[t[i+1]] then local r=bi[t[i+1]](S,t[i],t[i+2]) i=i+3 return r end if un[t[i]] and i+1<=h then local r=un[t[i]](t[i+1],S) i=i+2 return r end local r=t[i]~="" i=i+1 return r end
    local function andx() local r=prim() while t[i]=="-a" and i<=h do i=i+1 local s=prim() r=r and s end return r end
    orx=function() local r=andx() while t[i]=="-o" and i<=h do i=i+1 local s=andx() r=r or s end return r end
    local r=orx() if i<=h then say(S,"test: syntax error") error({k="test"},0) end return r end
  return ev(1,n) end
B.test=function(S,a) local n=#a if n==4 then local f=bi[a[3]] if f and a[3]:byte()~=45 then return f(S,a[2],a[4]) and 0 or 1 end elseif n==3 and un[a[2]] and a[2]~="-t" then return un[a[2]](a[3]) and 0 or 1 elseif n==2 then return a[2]~="" and 0 or 1 end local ok,r=pcall(testx,S,table.move(a,2,#a,1,{})) if not ok then if type(r)=="table" and r.k=="test" then return 2 end error(r,0) end return r and 0 or 1 end
B["["]=function(S,a) if a[#a]~="]" then say(S,"[: missing ]") return 2 end a=table.move(a,1,#a-1,1,{}) return B.test(S,a) end

-- utilities in Lua that start commands: no child needed for the wrapper itself
-- env and xargs moved to lib/cmd/{env,xargs}.lua
local function shc(S,a) if a[2]~="-c" then if not a[2] then return nil end end end
-- PPID: the caller as ps shows it (its parent when the caller has, as it were, exec'd sh)
R.luacmd.sh=function(S,a) local aslast=S.aslast S.aslast=nil local N=R.envstate(S) N.dshauto=nil N.mkline=S.mkjob R.startvars(N) N.pid=S.pid N.vars.PPID={v=tostring(select(S.asexec and 5 or 4,vp.self()))}
  -- a dsh sh { } block is part of the script: its $$ and $PPID are the script's (as a subshell's); a shell run as a
  -- command is a process of its own, with its strand's virtual pid
  if S.shblock then local b=S.shblock S.shblock=nil N.keeppid=true if b.ppid then N.vars.PPID={v=b.ppid} end end
  -- options before -c, which may be one word with it: sh -cu TEXT, sh -ec TEXT; -o NAME and +o NAME are two words.
  -- -s reads the script from standard input, the words after it are its arguments (curl ... | sh -s -- ARG); -i is
  -- taken and does nothing in a shell run as a command. A bad option is the child's status 2, not the caller's error
  local i,stdin,dd=2
  local okp,pe=pcall(function() while a[i] and a[i]:match("^[-+]%a") and a[i]~="-c" do local x=a[i]
    if x:byte()==45 and x:find("[si]",2) then if x:find("s",2,true) then stdin=true end x=x:gsub("[si]","") end
    if x=="-" then i=i+1
    elseif x:byte()==45 and x:find("c",2,true) then a=table.move(a,1,#a,1,{}) local rest=x:gsub("c","") if rest~="-" then B.set(N,{"set",rest}) end a[i]="-c" break
    elseif (x=="-o" or x=="+o") and a[i+1] and a[i+1]~="-c" then B.set(N,{"set",x,a[i+1]}) i=i+2 else B.set(N,{"set",x}) i=i+1 end end end)
  if not okp then if type(pe)=="table" and pe.k=="exit" then return pe.n end error(pe,0) end
  if a[i]=="--" and a[i-1]~="-c" then i=i+1 dd=true end
  -- bash reports a shell child that a signal killed, as it reports any other command
  local function waited(id) local st=R.waitfor(S,id)
    -- this process is the utility that ran it, or sh is the last command of a strand (a recipe's sh -c running sh -c):
    -- it dies so, as the shell it would have exec'd. Not when xargs ran it (S.quietsig): xargs takes its status, a
    -- signal's too (125), in a utility process as in a strand
    if (R.utilproc and not S.quietsig or aslast) and S.wsig and st==128+S.wsig then error({k="sig",n=S.wsig},0) end
    -- make's job script (rt/make.lua, -j) runs each recipe line so: how the line ended, for make's message
    if S.mkline then R.set(S,"dsh_make_sig",S.wsig and st==128+S.wsig and R.sigdesc(S.wsig) or "") end
    if S.bash and S.wsig then R.bx.sigreport(S,id,S.wsig,S.wcore,S.bashcmd or concat(a," ")) end return st end
  if stdin then N.arg0=a[1] N.pos=table.move(a,i,#a,1,{}) return waited(R.strand(N,R.worker("local S=... S.pid=vp.self() R.main(S)",{"fe"}))) end
  if a[i]=="-c" and not dd and not a[i+1] then vp.write(2,"sh: 0: -c requires an argument\n") return 2 end
  if a[i]=="-c" and not dd then N.script=a[i+1] N.arg0=a[i+2] or "sh" N.pos=table.move(a,i+3,#a,1,{}) N.ctail=true return waited(R.strand(N,R.worker("local S=... if not S.keeppid then S.pid=vp.self() end R.eval(S,S.script)",{"fe"}))) end
  N.file=a[i] N.arg0=a[i] or "sh" N.pos=table.move(a,i+1,#a,1,{})
  return waited(R.strand(N,R.worker("local S=... S.pid=vp.self() R.main(S)",{"fe"}))) end
-- a login sh (-l, or a name that starts with '-') first reads /etc/profile, then $HOME/.profile, as dash does; one not
-- there or not readable is passed over (B4 wave 6: su -, sudo -i, sshd)
-- an interactive sh then reads the file $ENV names (expanded; POSIX, dash), when its real and effective ids are the same
local function sameids() local f=R.rawopen("/proc/self/status") if not f then return false end local t=f:read("a") f:close()
  local u1,u2=t:match("\nUid:%s*(%d+)%s+(%d+)") local g1,g2=t:match("\nGid:%s*(%d+)%s+(%d+)") return u1~=nil and u1==u2 and g1==g2 end
local function shprofiles(S) if S.dialect~="sh" then return end
  if S.shlogin then local h=R.get(S,"HOME") for _,f in ipairs{"/etc/profile",h and h~="" and h.."/.profile" or nil} do
    local st=vp.stat(f) if st and st.type=="f" and vp.access(f,"r") then B["."](S,{".",f}) end end end
  local e=S.inter and R.get(S,"ENV")
  if e and e~="" and sameids() then local st=S.st local ok,f=pcall(R.word,S,e) S.st=st
    if ok and f~="" and vp.stat(f) and vp.access(f,"r") then B["."](S,{".",f}) end end end
function R.main(S) if S.bash then return R.bx.main(S) end shprofiles(S) local src if S.dialect=="dsh" and not S.prompt then vp.acct3() end if S.script then src=S.script elseif S.file then if S.dshauto and S.file:find("%.dsh$") and S.dialect=="sh" then S.dialect="dsh" end if S.dialect=="dsh" then vp.acct3() end local re,rd src,re,rd=R.source(S,S.file) if not src then vp.write(2,(S.self0 or "sh")..": "..S.file..": "..(rd and tostring(re) or "cannot open"..(re and ": "..tostring(re) or "")).."\n") error({k="exit",n=2,err=true},0) end elseif S.prompt then return R.need(S.dialect=="dsh" and "../dsh/prompt" or "../sh/prompt").run(S) else return R.stdin(S) end R.eval(S,src,nil,S.file) end
-- the version (spec/00-naming.md): dialectsh first, then what it is compatible with. DIALECTSH_VERSION holds it in every
-- dialect; BASH_VERSION, BASH_VERSINFO and MAKE_VERSION keep the values scripts test
R.VERSION="0.1.0"
-- each name this binary answers to that is another name of a frontend (the old dsh-NAME ones are kept as aliases)
local NAMES={["dialectsh-sh"]="dsh-sh",["dialectsh-bash"]="bash",["dialectsh-make"]="make",["dsh-make"]="make",["dialectsh-just"]="just",["dsh-just"]="just",
  ["dialectsh-ninja"]="ninja",["dialectsh-task"]="task",["dialectsh-zsh"]="zsh",["dialectsh-nu"]="nu"}
-- every name argv[0] selects a frontend by, after NAMES (a utility's name runs that utility)
local FRONTS={dialectsh=true,dsh=true,["dsh-sh"]=true,["dsh-dsh"]=true,sh=true,bash=true,zsh=true,nu=true,make=true,just=true,ninja=true,task=true}
-- the names --dialect takes (lua, the runtime's own, is not listed in the help)
local DIALECTS={sh=true,dsh=true,bash=true,nu=true,make=true,just=true,ninja=true,task=true,lua=true}
local COMPAT={sh="POSIX sh",["dsh-sh"]="POSIX sh",nu="nu 0.117 compatible subset",bash="GNU bash 5.3 compatible",make="GNU make 4.4.1 compatible",
  just="just 1.59.0 compatible subset",task="go-task 3.55.0 compatible subset",zsh="zsh 5.9 compatible script mode, non-interactive",jq="jq 1.8 compatible"}
-- the --version line for a frontend name, or nil for one whose frontend answers itself
function R.version(base) if base=="dialectsh" or base=="dsh" or base=="dsh-dsh" then return "dialectsh "..R.VERSION end
  local c=COMPAT[base] if c then return "dialectsh "..R.VERSION.." ("..c..")" end end
function R.usage(own,base)
  if base=="dsh-dsh" then return "Usage: "..own.." [option...] [-c COMMAND [NAME [ARG...]] | FILE [ARG...]]\n"..[[
Runs dialectsh script only. With no file or command, reads standard input or starts the prompt at a terminal.
  -c COMMAND             run COMMAND
  --untrusted[=2|3]      experimental restricted mode for cooperative scripts
  --check FILE...        check dialectsh script files without running them
  --version, --help
]] end
  if base=="nu" then return "Usage: "..own.." [option...] [-c COMMAND [ARG...] | FILE [ARG...]]\nthe ARGs go to the script's def main\n"..R.version(base).."; dialectsh --help tells more\n" end
  if base=="dsh-sh" or base=="sh" then return "Usage: "..own.." [option...] [-c COMMAND [NAME [ARG...]] | FILE [ARG...]]\n"..R.version(base).."; dialectsh --help tells more\n" end
  return "Usage: "..own.." [option...] [-c COMMAND [NAME [ARG...]] | FILE [ARG...]]\n"..
  (base=="dialectsh" and "Runs dialectsh script (.dsh files), a Kotlin-like shell script language; at a terminal, its prompt.\n" or
   "Runs POSIX sh, or dialectsh script for a .dsh file (dsh is an old name: dialectsh runs dialectsh script by default).\n")..[[
  -c COMMAND             run COMMAND
  --dialect NAME         run another language: sh, dsh (dialectsh script), bash, zsh, nu, make,
                         just, ninja, task
  --untrusted[=2|3]      experimental restricted mode for cooperative scripts; not a sandbox
  --check FILE...        compile dialectsh script files without running them; print every error found
                         as FILE:LINE:COLUMN: MESSAGE; status 0 when there is none
  --dump TEXT            print the compiled Lua of TEXT without running it (put --dialect NAME
                         first for another language); TEXT is required, status 2 without it
  --install-links DIR [NAME...]
                         make the compatibility names (sh bash make just ninja jq task nu; zsh, which is early,
                         only when named) in DIR, as symbolic links to this binary; an entry that is not already one
                         is never replaced
  --version, --help
The frontends are the same binary under another name: dialectsh-sh, dialectsh-bash, dialectsh-make,
dialectsh-just, dialectsh-ninja, dialectsh-jq, dialectsh-task, dialectsh-nu, dialectsh-zsh.
]]..(vp.libembedded() and "Its Lua library is inside the binary (a release build); $DSH_LIB is not read.\n" or [[
Its Lua library is read from $DSH_LIB when set, else from ../lib beside the real binary (symbolic
links resolved), so a link to it in another directory still finds lib/.
]]) end
function __main(argv)
  local S=R.newstate() R.cur=S S.pid=select(2,vp.self())
  R.importenv(S,vp.environ())
  R.startvars(S) S.vars.PPID={v=tostring(select(5,vp.self()))}
  -- self0: the name it was started by; a script that cannot be opened is told under it
  S.arg0=argv[0] S.self0=argv[0]

  -- a shipped utility as its own process: `dsh --applet NAME args`, or called by its name (argv[0]) from outside
  local util={} for n in ("[ echo false kill printf pwd test true"):gmatch("%S+") do util[n]=B[n] end -- builtins that POSIX also wants as utilities
  local base=(argv[0] or ""):match("[^/]*$") if base:match("^%-.") then base=base:sub(2) end if __as then base=__as __as=nil end local as=(argv[1]=="--applet" or argv[1]=="--applet-c") and argv[2]
  -- the names (spec/00-naming.md): dialectsh-NAME and the old dsh-NAME are the frontend NAME; dsh-sh and dsh-dsh stay
  -- one-language input modes; plain dialectsh is the dialectsh script mode, dsh (old) the sh mode
  local own=base base=NAMES[base] or base
  -- a name that is neither a frontend nor a utility (a renamed copy: dialectsh-0.1, mytool) is the main binary, plain
  -- dialectsh, never sh (spec/00-naming.md)
  if not FRONTS[base] and not (R.luacmd[base] or vp.isapplet(base) or util[base]) then base="dialectsh" end
  -- --untrusted[=2|3] may come first on dialectsh: the level is set as DSH_UNTRUSTED sets it, and a --dialect after
  -- it still selects the frontend (it refuses what cannot run untrusted)
  local lead=1 if base=="dialectsh" then while argv[lead]=="--untrusted" or argv[lead]=="--untrusted=2" or argv[lead]=="--untrusted=3" do lead=lead+1 end end
  -- --dialect=NAME is --dialect NAME
  if argv[lead] and argv[lead]:match("^%-%-dialect=") then local d=argv[lead]:sub(11) table.insert(argv,lead+1,d) argv[lead]="--dialect" end
  -- A leading --dialect on dialectsh selects the named frontend before it parses its options.
  -- The old dsh keeps its file-first form for build tools.
  if argv[lead]=="--dialect" and argv[lead+1] and (base=="dialectsh" or base=="dsh" and argv[lead+1]=="zsh") then
    local name="dialectsh-"..argv[lead+1]
    local front=NAMES[name]
    if argv[lead+1]=="dsh" then name,front="dialectsh","dialectsh" end
    -- Keep --dump TEXT with the compiler option parser. Zsh has its own entry.
    if front and (argv[lead+2]~="--dump" or front=="zsh") then
      for k=1,lead-1 do vp.untrusted(argv[k]=="--untrusted=3" and 3 or true) end
      own,base=name,front
      argv=table.move(argv,lead+2,#argv,1,{[0]=argv[0]})
      -- make and ninja restart with argv[0] after rebuilding their input.
      if base=="ninja" then argv[0]=name end
      if base=="make" then
        local self=vp.realpath("/proc/self/exe") or argv[0]
        local link=self:gsub("[^/]+$",name)
        if R.isself(link) then argv[0]=link else argv.makecmd=R.quote(self).." --dialect make" end
      end
    end
  end
  -- only the old name dsh guesses the language from a .dsh suffix (spec/00-naming.md); sh, dialectsh-sh and a
  -- nested sh run sh, whatever the file is called
  if base=="dsh" then S.dshauto=true end
  if (base=="dialectsh" or base=="dsh") and argv[1]=="--install-links" then return R.need("install").run(table.move(argv,2,#argv,1,{})) end
  -- GNU make's command line (spec/11-make.md)
  if base=="make" then local r=R.need("make").cli(S,argv) if type(r)=="number" then return r end argv=r base="dsh" end
  -- just 1.59's command line (spec/12-just.md)
  if base=="just" then local r=R.need("just").cli(S,argv) if type(r)=="number" then return r end argv=r base="dsh" end
  -- ninja 1.13's command line (spec/13-ninja.md)
  if base=="ninja" then local r=R.need("ninja").cli(S,argv) if type(r)=="number" then return r end argv=r base="dsh" end
  -- go-task 3's command line (spec/15-task.md)
  if base=="task" then local r=R.need("task").cli(S,argv) if type(r)=="number" then return r end argv=r base="dsh" end
  -- zsh scripts (spec/17-zsh.md): the bash runtime with the zsh dialect
  if base=="zsh" then local r=R.need("zsh").cli(S,argv) if type(r)=="number" then return r end argv=r base="bash" end
  -- nu 0.117's command line (lib/rt/nucli.lua): it sets the script, its arguments and the dialect itself
  local nucli if base=="nu" then local r=R.need("nucli").cli(S,argv,own) if r then return r end nucli=true end
  if not as and base~="sh" and (R.luacmd[base] or vp.isapplet(base) or util[base]) then as=base end
  if as then
    if not DSH_CHILD then vp.write(2,as..": this build runs its utilities only inside the shell\n") return 127 end
    local av=as==base and argv[1]~="--applet" and argv[1]~="--applet-c" and table.move(argv,1,#argv,2,{base}) or table.move(argv,2,#argv,1,{})
    if dispatches[as] then S.bashpath=hasbashpath(vp.environ()) end
    -- we are the child already
    S.arg0=as R.direct=true R.utilname=as vp.utilproc()
    vp.rlapply() R.utilproc=true -- the limits a shell's ulimit gave it are this utility's own now
    if not (R.luacmd[as] or vp.isapplet(as) or util[as]) then vp.write(2,"dialectsh: "..as..": no such utility\n") return 127 end
    -- the program chosen is this one: its utility runs, not one found on PATH again (a call it does not support
    -- goes to another of that name). With ours turned off (DSH_NOAPPLET), another of that name runs, never this one
    local k if util[as] then k={"builtin",util[as]} elseif os.getenv("DSH_NOAPPLET") then local p=R.which(S,as,true) if not p then vp.write(2,as..": the built-in "..as.." is turned off (DSH_NOAPPLET) and no other "..as.." is on PATH\n") return 127 end k={"external",p}
    else k={R.luacmd[as] and "lua" or "applet",R.luacmd[as],check=true} end
    return toplevel(S,function(S) S.st=R.exec(S,av,nil,true,k) end) end
  if base~="bash" and (argv[1]=="--version" or argv[1]=="--help") then local v=R.version(base) if v then vp.write(1,argv[1]=="--help" and R.usage(own,base) or v.."\n") return 0 end end
  R.dump=not vp.libembedded() and os.getenv("DSH_DUMP")
  -- (--dialect bash first: as if run as bash; its runtime sets up what the bash state needs. dsh-sh and dsh-dsh speak
  -- one dialect only, which the checks below hold them to)
  if base~="bash" and base~="dsh-sh" and base~="dsh-dsh" and argv[1]=="--dialect" and argv[2]=="bash" then base="bash" argv=table.move(argv,3,#argv,1,{}) end
  -- nu scripts: the nu dialect, as --dialect nu
  if base=="nu" then S.dialect="nu" elseif base=="dialectsh" then S.dialect="dsh" end
  if nucli then elseif base=="bash" then local r=R.bx.args(S,argv) if r then return r end else local i,dashc=1,false
  -- an option set refuses (told by set): the shell does not start, status 2
  local d0=S.dialect local clibad local function cliset(t) if clibad then return end local ok,r=pcall(B.set,S,t) if not ok then if type(r)=="table" and r.k=="exit" then clibad=2 return end error(r,0) end if r and r~=0 then clibad=2 end end
  while argv[i] do local x=argv[i] if dashc and not x:match("^[-+][%a]") and x~="--" and x~="--dialect" and not x:match("^%-%-dialect=") then break end if x=="--untrusted" or x=="--untrusted=2" then vp.untrusted(true) i=i+1 elseif x=="--check" then S.check=true i=i+1 elseif x=="--untrusted=3" then vp.untrusted(3) i=i+1 elseif x=="--dialect" then S.dialect=argv[i+1] i=i+2 elseif x:match("^%-%-dialect=") then S.dialect=x:sub(11) i=i+1 elseif x=="--dump" then break elseif x=="--" or x=="-" then i=i+1 break elseif not x:match("^[-+].") then break
    elseif x=="--version" or x=="--help" then
      -- an option refused before it fails the start, as bash -Z --version does
      if clibad then return clibad end
      -- --dialect NAME before it: NAME's frontend answers, as dialectsh --dialect NAME --version does
      local d=S.dialect local front=d~=d0 and (d=="dsh" and "dialectsh" or d and NAMES["dialectsh-"..d])
      if front and front~=base and base~="dsh-sh" and base~="dsh-dsh" then __as="dialectsh" return __main({[0]=argv[0],"--dialect",d,x}) end
      vp.write(1,x=="--help" and R.usage(own,base) or (R.version(base) or R.version("dialectsh")).."\n") return 0
    elseif x:match("^%-%-") then vp.write(2,own..": "..x..": invalid option\n"..R.usage(own,base)) return 2
    else local on=x:sub(1,1)=="-" local skip=false for c in x:sub(2):gmatch(".") do if c=="c" then dashc=true elseif c=="o" then cliset({"set",x:sub(1,1).."o",argv[i+1]}) i=i+1 elseif c=="s" then S.forcestdin=true elseif c=="l" then if on then S.shlogin=true end elseif c=="i" then else cliset({"set",x:sub(1,1)..c}) end end i=i+(skip and 2 or 1) end end
  if clibad then return clibad end
  if not DIALECTS[S.dialect] or S.dialect=="lua" and vp.libembedded() and not os.getenv("DSH_TEST_LUA") then -- lua is the runtime's own, for tests: a release build refuses it unless DSH_TEST_LUA is set (t/check.sh, t/release.sh)
    local d=S.dialect local why=d==nil and "--dialect needs a name" or d=="zsh" and "--dialect zsh must be the first option" or "unknown dialect '"..d.."'"
    vp.write(2,own..": "..why.."; the dialects are sh, dsh (dialectsh script), bash, zsh, nu, make, just, ninja and task; jq is dialectsh-jq\n") return 2 end
  if (argv[0] or ""):match("^%-") then S.shlogin=true end
  if argv[i]=="--" then i=i+1 end
  -- input modes are exclusive: a prompt takes one language. Today only sh has one; `dsh-sh` is that mode and nothing else
  -- (before --check, which holds to them too)
  if base=="dsh-sh" and S.dialect~="sh" then vp.write(2,own..": this program speaks only sh\n") return 2 end
  if base=="dsh-dsh" then if S.dialect~="sh" and S.dialect~="dsh" then vp.write(2,own..": this program speaks only dialectsh script\n") return 2 end S.dialect="dsh" end
  -- --check takes files (dsh-dsh reads each as dialectsh script, as it runs one); -c text is not one
  if S.check then if dashc then vp.write(2,own..": --check takes files, not -c: put the code in a .dsh file\n") return 2 end
    return R.check(S,table.move(argv,i,#argv,1,{})) end
  if argv[i]=="--dump" then
    if argv[i+1]==nil then vp.write(2,own..": --dump requires TEXT\n") return 2 end
    local ok,c=pcall(R.compile,S.dialect,argv[i+1],S) if not ok then if type(c)=="table" and c.k=="syntax" then R.report(S,c) return 2 end error(c,0) end io.write(c,"\n") return 0 end
  if dashc then if not argv[i] then vp.write(2,"dialectsh: -c requires an argument\n") return 2 end S.script=argv[i] if argv[i+1] then S.arg0=argv[i+1] end S.pos=table.move(argv,i+2,#argv,1,{}) elseif S.forcestdin then S.pos=table.move(argv,i,#argv,1,{}) elseif argv[i] then S.file=argv[i] S.arg0=argv[i] S.pos=table.move(argv,i+1,#argv,1,{}) end
  if (S.dialect=="sh" or S.dialect=="dsh") and not S.script and not S.file and not S.forcestdin and vp.isatty(0) and vp.isatty(1) then S.prompt=true S.inter=true end
  end
  local st=toplevel(S,R.main)
  -- the jobs hear the hangup: of the dsh prompt's on any end (sh's never, as dash's); of interactive bash when it hung
  -- up itself (its SIGHUP, or a terminal gone: a read failed, or the terminal of fds 0 and 2 answers no more, as the
  -- input may end before the signal is in), or a login shell that exits with huponexit set (a stopped one is continued
  -- to take it); disown -h keeps one out
  -- (the terminal's SIGHUP may come in meanwhile, in any call: it is what the shell dies of, then the jobs are told)
  local function hupall()
    local hung=S.bash and S.inter and not S.sub and (S.diedof==1 or R.hungup or S.tty and not vp.isatty(0) and not vp.isatty(2))
    local hup=(S.prompt and not S.bash and S.dialect~="sh") or hung or (S.bash and S.inter and not S.sub and S.loginsh and S.shopt and S.shopt.huponexit)
    if hup then for _,j in ipairs(S.jobs) do if not j.st and not j.nohup and not j.hupd then vp.kill(j.id,1) j.hupd=true if vp.stopped(j.id) then vp.kill(j.id,18) end end end end end
  for _=1,3 do local ok,e=pcall(hupall) if ok then break end
    if type(e)=="table" and e.k=="sig" then st=128+e.n S.diedof=S.diedof or e.n vp.died(e.n) else error(e,0) end end
  -- background strands live on until they end, as processes would; a signal meanwhile ends the shell
  while true do local done
    local ok,e=pcall(function() if S.trapq then R.runtraps(S) end done=vp.drain() checksig(S) end)
    if not ok then if type(e)=="table" and e.k=="sig" then st=128+e.n vp.died(e.n) break elseif type(e)=="table" and e.k=="exit" and not e.err then st=e.n break elseif type(e)=="table" and e.k=="exit" then st=e.n end end
    if done and not S.trapq then break end end
  if os.getenv("DSH_STATS") then local c=vp.counts() vp.write(2,string.format("[stats] children=%d strands=%d applets=%d\n",c.spawn,c.strand,c.applet)) end
  return st
end

-- (R.rawopen: the shell's own reads of a system file, opened, read and closed at once: the state stays fit for reuse)
do local o=io.open R.rawopen=o io.open=function(...) R.dirty=true return o(...) end local i,u,l=io.input,io.output,io.lines io.input=function(f) if f then R.dirty=true end return i(f) end io.output=function(f) if f then R.dirty=true end return u(f) end io.lines=function(...) R.dirty=true return l(...) end end
-- What generated code sees: the functions frontends may emit, and pure Lua. Frontend output is loaded with this environment;
-- only the trusted `lua` dialect and the runtime's own strand code (always text) get full globals.
R.bx=setmetatable({},{__index=function(t,k) local m=R.need("bash") R.need("bash_b") setmetatable(t,{__index=m}) return m[k] end})
local ABI={} for n in ("arith bg shbg bx case cond csub defun die fields loop param pat ptrim pipeline pos pword rep set simple status str astr subshell sv tilde values with"):gmatch("%S+") do ABI[n]=assert(R[n],n) end
local GENV={R=setmetatable({},{__index=ABI,__newindex=function() error("the ABI table is read-only",2) end,__metatable=false})} for n in ("assert error ipairs next pairs pcall rawequal rawget rawlen select tonumber tostring type"):gmatch("%S+") do GENV[n]=_G[n] end
for _,n in ipairs{"math","string","table","utf8"} do local c={} for k,v in pairs(_G[n]) do c[k]=v end GENV[n]=c end GENV.string.dump=nil
setmetatable(GENV,{__index=function(_,k) error("generated code uses '"..tostring(k).."', which is not in the ABI",2) end,__newindex=function(_,k) error("generated code sets global '"..tostring(k).."'",2) end})
setmetatable(ABI,{__index=function(_,k) error("generated code uses R."..tostring(k)..", which is not in the ABI",3) end})
R.genv=GENV
-- a state that loaded a policy is not reused: a hook's own state (a counter in a closure) would carry from one strand
-- to the next by pool history. Each strand starts from the policy's initial state
-- Budget tokens (vp.membudget) still holding bytes: a collection gives back the dead ones; a live one closes the state
-- R.onreset(fn): fn() runs when this state is given back to the pool, before the verdict on its reuse (a module
-- closes what a script left open, e.g. the SQLite sinks of lib/rt/dsh.lua); a hook that fails closes the state
local resets={}
function R.onreset(fn) if type(fn)~="function" then error("R.onreset takes a function",2) end resets[#resets+1]=fn end
function __reset() R.cur=nil
  for i=1,#resets do resets[i]() end
  if vp.memheld()>0 then collectgarbage() if vp.memheld()>0 then return false end end
  return not R.dirty and #hooks==0 end
