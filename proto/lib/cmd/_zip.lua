-- _zip: ZIP container helpers shared by unzip.lua and zip.lua (read the central directory; DOS time; glob match). SPDX-License-Identifier: MIT
local M={}
local unpack=string.unpack
-- Only an open failure returns an errno. A failed read never means a missing archive.
function M.readfile(path)
  local fd,e,no=vp.open(path,"r")
  if not fd then
    return nil,e,no
  end
  local t={}
  while true do
    local d,er=vp.read(fd,1<<20)
    if not d then
      vp.close(fd)
      return nil,er
    end
    if d=="" then
      break
    end t[#t+1]=d
  end vp.close(fd)
  return table.concat(t)
end
-- returns entries {name,method,flags,crc,csize,usize,time,date,mode,unix,lho,doff,extra,madeby,iattr,eattr,comment,raw_cd}, comment | nil, reason
function M.parse(data)
  local n=#data local e
  for i=n-21,math.max(1,n-65557),-1 do if data:sub(i,i+3)=="PK\5\6" then e=i break end end
  if not e then return nil,"nocd" end
  local disk,cdisk,nent,total,cdsize,cdoff,clen=unpack("<I2I2I2I2I4I4I2",data,e+4)
  if total==0xFFFF or cdoff==0xFFFFFFFF or cdsize==0xFFFFFFFF then return nil,"zip64" end
  local ents,p={},cdoff+1
  for i=1,total do
    if data:sub(p,p+3)~="PK\1\2" then return nil,"badcd" end
    local madeby,need,flags,method,tm,dt,crc,csize,usize,nl,xl,cl,dsk,iattr,eattr,lho=unpack("<I2I2I2I2I2I2I4I4I4I2I2I2I2I2I4I4",data,p+4)
    local name=data:sub(p+46,p+45+nl) local extra=data:sub(p+46+nl,p+45+nl+xl) local comment=data:sub(p+46+nl+xl,p+45+nl+xl+cl)
    local ent={name=name,method=method,flags=flags,crc=crc,csize=csize,usize=usize,time=tm,date=dt,lho=lho,extra=extra,madeby=madeby,need=need,iattr=iattr,eattr=eattr,comment=comment,cd=data:sub(p,p+45+nl+xl+cl)}
    if (madeby>>8)==3 then ent.mode=eattr>>16 end
    -- UT extra: mtime
    local q=1
    while q+3<=#extra do
      local id,sz=unpack("<I2I2",extra,q)
      if id==0x5455 and sz>=5 then
        local fl=extra:byte(q+4)
        if fl&1==1 then
          ent.mtime=unpack("<i4",extra,q+5)
        end
      end q=q+4+sz
    end
    ents[i]=ent p=p+46+nl+xl+cl end
  return ents,data:sub(e+22,e+21+clen)
end
function M.local_data(data,ent)
  local p=ent.lho+1 if data:sub(p,p+3)~="PK\3\4" then return nil,"badlocal" end
  local nl,xl=unpack("<I2I2",data,p+26) local s=p+30+nl+xl
  if s+ent.csize-1>#data then return nil,"truncated" end
  return data:sub(s,s+ent.csize-1) end
function M.dos2str(dt,tm) return string.format("%04d-%02d-%02d %02d:%02d",(dt>>9)+1980,(dt>>5)&15,dt&31,tm>>11,(tm>>5)&63) end
function M.dos2time(dt,tm) return os.time{year=(dt>>9)+1980,month=(dt>>5)&15,day=dt&31,hour=tm>>11,min=(tm>>5)&63,sec=(tm&31)*2} end
function M.time2dos(t)
  local d=os.date("*t",t)
  if d.year<1980 then
    return 0,33
  end
  return (d.hour<<11)|(d.min<<5)|(d.sec//2),((d.year-1980)<<9)|(d.month<<5)|d.day
end
-- Info-ZIP wildcard: * matches any run incl. '/', ? one char, [..] class
function M.glob(pat,s)
  local re={} local i=1
  while i<=#pat do local c=pat:sub(i,i)
    if c=="*" then
      re[#re+1]=".*"
    elseif c=="?" then
      re[#re+1]="."
    elseif c=="[" then
      local e=pat:find("]",i+2,true)
      if e then
        local body=pat:sub(i+1,e-1):gsub("^!","^") re[#re+1]="["..body.."]" i=e
      else
        re[#re+1]="%["
      end
    elseif c=="\\" and i<#pat then i=i+1 re[#re+1]=pat:sub(i,i):gsub("%W","%%%0") else re[#re+1]=c:gsub("%W","%%%0") end
    i=i+1 end
  return s:find("^"..table.concat(re).."$")~=nil end
return M
