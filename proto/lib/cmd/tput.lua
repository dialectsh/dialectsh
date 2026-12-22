-- SPDX-License-Identifier: MIT
local R=...
local H=vp.libload(DSH_LIB.."/cmd/_misc.lua",_ENV)(R)
local caps={
  blink="\27[5m",cvvis="\27[?12;25h",dch1="\27[P",cbt="\27[Z",
  acsc="``aaffggiijjkkllmmnnooppqqrrssttuuvvwwxxyyzz{{||}}~~",
  clear="\27[H\27[2J",el="\27[K",ed="\27[J",home="\27[H",cr="\r",bel="\7",
  cub1="\8",cuf1="\27[C",cuu1="\27[A",cud1="\n",bold="\27[1m",smul="\27[4m",
  rmul="\27[24m",rev="\27[7m",smso="\27[7m",rmso="\27[27m",sgr0="\27(B\27[m",
  civis="\27[?25l",cnorm="\27[?12l\27[?25h",smcup="\27[?1049h\27[22;0;0t",
  rmcup="\27[?1049l\27[23;0;0t",op="\27[39;49m",ht="\t",am="",it="8\n"
}
local booleans={am=true,bce=true,km=true,mir=true,msgr=true,xenl=true,ccc=true,
  npc=true,mc5i=true,AX=true,XT=true,
  bw=false,eo=false,hc=false,hs=false,["in"]=false,os=false,xsb=false,da=false,db=false,ul=false,xon=false,
  nxon=false,xt=false,xhp=false,eslok=false,chts=false,cpix=false,lpix=false,
  nrrmc=false,ndscr=false,hls=false,daisy=false,xvpa=false,sam=false,crxm=false,OTbs=true,OTns=false,
  OTnc=false,OTMT=false,OTNL=false,OTpt=false}
local movement={cuu="A",cud="B",cuf="C",cub="D",hpa="G",vpa="d"}
local run
run=function(S,a)
  if a[2]=="--version" then vp.write(1,"tput (dialectsh) "..R.VERSION.."\n") return 0 end
  local i,term=2,R.get(S,"TERM")
  if a[i]=="-T" then term=a[3] i=4
  elseif a[i] and a[i]:match("^%-T.") then term=a[i]:sub(3) i=3 end
  if not term or term=="" then H.fail("tput: No value for $TERM and no -T specified",2) end
  local vt=term=="vt100"
  local dumb=term=="dumb"
  if not (vt or dumb or term:match("^xterm") or term:match("^screen") or term:match("^tmux") or term=="linux") then
    H.fail("tput: unknown terminal "..term,3)
  end
  local nextcap=i+1
  while tonumber(a[nextcap]) do nextcap=nextcap+1 end
  if a[nextcap] then
    local one=i==2 and {"tput"} or {"tput","-T",term}
    for j=i,nextcap-1 do one[#one+1]=a[j] end
    local status=run(S,one)
    local rest=i==2 and {"tput"} or {"tput","-T",term}
    for j=nextcap,#a do rest[#rest+1]=a[j] end
    local st=run(S,rest)
    return st~=0 and st or status
  end
  local k=a[i]
  if not k then H.fail("usage: tput capname [parameters]",2) end
  if booleans[k]~=nil then
    local present=booleans[k]
    if k=="bce" then present=not (vt or dumb or term:match("^screen")) end
    if k=="ccc" then present=term=="linux" or term:find("256")~=nil end
    return present and 0 or 1
  end
  local n,m=tonumber(a[i+1]) or 0,tonumber(a[i+2]) or 0
  local value=caps[k]
  local colors=(vt or dumb) and -1 or term:find("256") and 256 or 8
  if k=="cols" or k=="lines" then
    local size=i==2 and tonumber(R.get(S,k=="cols" and "COLUMNS" or "LINES") or "")
    value=(size and size>0 and size or k=="cols" and 80 or (dumb or term=="linux") and -1 or 24).."\n"
  elseif k=="colors" then value=colors.."\n"
  elseif k=="pairs" then value=(colors<0 and -1 or colors*colors).."\n"
  elseif k=="setaf" or k=="setab" then
    if colors<0 then return 1 end
    local base=k=="setaf" and 30 or 40
    local code=base+n
    if colors==256 and n>=8 then code=n<16 and base+52+n or (base+8)..";5;"..n end
    value="\27["..code.."m"
  elseif k=="sgr" then
    local codes={"7","4","7","5","2","1","8"}
    local selected={}
    for j,code in ipairs(codes) do if tonumber(a[i+j])~=0 and a[i+j] then selected[#selected+1]=code end end
    value="\27"..(tonumber(a[i+9])==1 and "(0" or "(B").."\27[0"
      ..(#selected>0 and ";"..table.concat(selected,";") or "").."m"
  elseif k=="cup" then
    value=a[i+1] and ("\27[%d;%dH"):format(n+1,m+1) or "\27[%i%p1%d;%p2%dH"
  elseif k=="csr" then
    value=a[i+1] and ("\27[%d;%dr"):format(n+1,m+1) or "\27[%i%p1%d;%p2%dr"
  elseif k=="dch" then value=a[i+1] and "\27["..n.."P" or "\27[%p1%dP"
  elseif movement[k] then
    if k=="hpa" or k=="vpa" then n=n+1 end
    value=a[i+1] and "\27["..n..movement[k]
      or "\27["..((k=="hpa" or k=="vpa") and "%i" or "").."%p1%d"..movement[k]
  elseif vt and k=="clear" then value="\27[H\27[J"
  elseif k=="clear" and not dumb then value=value.."\27[3J"
  elseif vt and k=="sgr0" then value="\27[m\15"
  elseif vt and (k=="civis" or k=="cnorm" or k=="smcup" or k=="rmcup") then return 1
  elseif not value then H.fail("tput: unknown terminfo capability '"..k.."'",4) end
  if dumb and not value:find("\n") and k~="am" and k~="bel" and k~="cr" then return 1 end
  return vp.write(1,value) and 0 or 1
end
return {run=run}
