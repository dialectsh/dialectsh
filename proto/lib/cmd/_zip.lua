-- _zip: ZIP container helpers shared by unzip.lua and zip.lua (read the central directory; DOS time; glob match). SPDX-License-Identifier: MIT
local M={}
local unpack=string.unpack
-- Only an open failure returns an errno. A failed read never means a missing archive.
function M.readfile(path)
  local fd,e,no=vp.open(path,"r")
  if not fd then
    return nil,e,no
  end
  return M.readfd(fd)
end
-- all that FD gives, which is closed then | nil, reason
function M.readfd(fd)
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
-- returns entries {name,method,flags,crc,csize,usize,time,date,mode,unix,lho,doff,extra,madeby,iattr,eattr,comment,raw_cd}, comment, the
-- number of the first entry that is damaged or not there (those before it are returned) | nil, reason
-- (stop, of the entries: how many bytes stand before the end record)
-- the time in EXTRA, an entry's extra fields | nil: no UT field has one. A field that goes on past the end is ignored
local function extratime(extra)
  local q=1
  while q+3<=#extra do
    local id,sz=unpack("<I2I2",extra,q)
    if q+3+sz>#extra then return nil end
    if id==0x5455 and sz>=5 and extra:byte(q+4)&1==1 then return (unpack("<i4",extra,q+5)) end
    q=q+4+sz
  end
end
function M.parse(data)
  local n=#data local e
  for i=n-21,math.max(1,n-65557),-1 do if data:sub(i,i+3)=="PK\5\6" then e=i break end end
  if not e then return nil,"nocd" end
  local disk,cdisk,nent,total,cdsize,cdoff,clen=unpack("<I2I2I2I2I4I4I2",data,e+4)
  if total==0xFFFF or cdoff==0xFFFFFFFF or cdsize==0xFFFFFFFF then return nil,"zip64" end
  local ents,p,note={stop=e-1},cdoff+1,data:sub(e+22,e+21+clen)
  -- (as Info-ZIP: every entry that is there counts, whatever number the end record gives)
  while data:sub(p,p+3)=="PK\1\2" do
    -- (an entry lies before the end record, all of it)
    if p+45>=e then return ents,note,#ents+1 end
    local madeby,need,flags,method,tm,dt,crc,csize,usize,nl,xl,cl,dsk,iattr,eattr,lho=unpack("<I2I2I2I2I2I2I4I4I4I2I2I2I2I2I4I4",data,p+4)
    if p+45+nl+xl+cl>=e then return ents,note,#ents+1 end
    local name=data:sub(p+46,p+45+nl) local extra=data:sub(p+46+nl,p+45+nl+xl) local comment=data:sub(p+46+nl+xl,p+45+nl+xl+cl)
    local ent={name=name,method=method,flags=flags,crc=crc,csize=csize,usize=usize,time=tm,date=dt,lho=lho,extra=extra,madeby=madeby,need=need,iattr=iattr,eattr=eattr,comment=comment,cd=data:sub(p,p+45+nl+xl+cl)}
    if (madeby>>8)==3 then ent.mode=eattr>>16 end
    ent.mtime=extratime(extra)
    ents[#ents+1]=ent p=p+46+nl+xl+cl end
  -- (the end record has 16 bits for the number. A directory that has a size and no entry is somewhere else)
  if #ents&0xFFFF~=total or #ents==0 and cdsize>0 then return ents,note,#ents+1 end
  return ents,note
end
function M.local_data(data,ent)
  local p=ent.lho+1 if data:sub(p,p+3)~="PK\3\4" or p+29>#data then return nil,"badlocal" end
  local nl,xl=unpack("<I2I2",data,p+26) local s=p+30+nl+xl
  if s+ent.csize-1>#data then return nil,"truncated" end
  return data:sub(s,s+ent.csize-1) end
function M.dos2str(dt,tm) return string.format("%04d-%02d-%02d %02d:%02d",(dt>>9)+1980,(dt>>5)&15,dt&31,tm>>11,(tm>>5)&63) end
function M.dos2time(dt,tm) return os.time{year=(dt>>9)+1980,month=(dt>>5)&15,day=dt&31,hour=tm>>11,min=(tm>>5)&63,sec=(tm&31)*2} end
-- what stands in DATA before the first of its members ENTS, as parse gave them (a self-extractor's program)
-- | nil: a member is not where the central directory says
function M.front(data,ents)
  local first=ents.stop
  for _,e in ipairs(ents) do
    if data:sub(e.lho+1,e.lho+4)~="PK\3\4" or e.lho+30>#data then return nil end
    first=math.min(first,e.lho)
  end
  return data:sub(1,first)
end
function M.time2dos(t)
  -- (the field has the years 1980 to 2107; a file's time can be any 64-bit number, which os.date refuses)
  local known,d=pcall(os.date,"*t",t)
  local year=known and d.year or t<0 and 1970 or 2108
  if year<1980 then
    return 0,33
  elseif year>2107 then
    return 23<<11|59<<5|29,127<<9|12<<5|31
  end
  return (d.hour<<11)|(d.min<<5)|(d.sec//2),((d.year-1980)<<9)|(d.month<<5)|d.day
end
-- the class at I of a wildcard -> its Lua pattern, the place of its ] | nil: no ]. As in Info-ZIP the first ] ends it,
-- \ takes the next character as it is, and an empty class matches nothing (with ! or ^: any character)
local function class(pat,i)
  local not_=pat:find("^[!^]",i+1)
  local set,from={},nil
  i=i+(not_ and 2 or 1)
  while i<=#pat do
    local c=pat:sub(i,i)
    if c=="]" then
      if from then set[#set+1]=from.."%-" end
      if #set==0 then return not_ and "." or "[^\0-\255]",i end
      return (not_ and "[^" or "[")..table.concat(set).."]",i
    end
    if c=="-" and not from and #set>0 then from=table.remove(set)
    else
      if c=="\\" and i<#pat then i=i+1 c=pat:sub(i,i) end
      if from then
        for b=from:byte(-1),c:byte() do set[#set+1]=string.char(b):gsub("%W","%%%0") end
        from=nil
      else set[#set+1]=c:gsub("%W","%%%0") end
    end
    i=i+1
  end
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
      local set,e=class(pat,i)
      re[#re+1]=set or "%["
      i=e or i
    elseif c=="\\" and i<#pat then i=i+1 re[#re+1]=pat:sub(i,i):gsub("%W","%%%0") else re[#re+1]=c:gsub("%W","%%%0") end
    i=i+1 end
  return s:find("^"..table.concat(re).."$")~=nil end
return M
