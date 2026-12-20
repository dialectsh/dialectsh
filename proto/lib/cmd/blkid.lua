-- SPDX-License-Identifier: MIT
-- Read common filesystem superblocks in regular disk images. Leave device
-- discovery, partition tables and other formats to the system blkid.
local function uuid(bytes)
  if not bytes:find("[^%z]") then return end
  local h=bytes:gsub(".",function(c) return string.format("%02x",c:byte()) end)
  return table.concat({h:sub(1,8),h:sub(9,12),h:sub(13,16),h:sub(17,20),h:sub(21)},"-")
end

local function probe(s)
  -- Offsets from the beginning of the image, in bytes.
  local function at(off,n)
    if off+n<=#s then return s:sub(off+1,off+n) end
  end
  local function volume(kind,label,id,secondary)
    if label then label=label:match("^[^%z]*"):gsub(" +$","") end
    return {TYPE=kind,LABEL=label~="" and label or nil,UUID=id,SEC_TYPE=secondary}
  end
  if at(1080,2)=="\x53\xef" and #s>=2048 then
    local compat,incompat,ro=string.unpack("<I4I4I4",s,1117)
    local kind="ext2"
    if incompat & ~0x16 ~= 0 or ro & ~7 ~= 0 then
      kind="ext4"
    elseif compat & 4 ~= 0 then
      kind="ext3"
    end
    return volume(kind,at(1144,16),uuid(at(1128,16)),kind=="ext3" and "ext2" or nil)
  elseif at(0,4)=="XFSB" and #s>=512 then
    return volume("xfs",at(108,12),uuid(at(32,16)))
  elseif at(0,4)=="hsqs" and #s>=96 then
    return volume("squashfs")
  elseif at(0,4)=="E=\xcd(" and #s>=64 then
    return volume("cramfs",at(48,16))
  elseif at(65588,9)=="ReIsEr2Fs" and #s>=65652 then
    return volume("reiserfs",at(65636,16),uuid(at(65620,16)))
  elseif at(1024,4)=="\x10\x20\xf5\xf2" and #s>=2172 then
    local label={}
    for pos=1149,2171,2 do
      local c=string.unpack("<I2",s,pos)
      if c==0 then break end
      if c>=0xd800 and c<=0xdfff then return end
      label[#label+1]=utf8.char(c)
    end
    return volume("f2fs",table.concat(label),uuid(at(1132,16)))
  elseif at(32768,6)=="\1CD001" and #s>=34816 then
    local stamp=at(33581,16)
    local id
    if stamp:match("^%d+$") and tonumber(stamp)~=0 then
      id=stamp:sub(1,4)..stamp:sub(5):gsub("..","-%0")
    end
    return volume("iso9660",at(32808,32),id)
  elseif at(510,2)=="\x55\xaa" then
    if at(3,8)=="NTFS    " then
      return volume("ntfs",nil,string.format("%016X",string.unpack("<I8",s,73)))
    end
    local fat32=at(82,8)=="FAT32   "
    if fat32 or at(54,8)=="FAT12   " or at(54,8)=="FAT16   " then
      local off=fat32 and 67 or 39
      local lo,hi=string.unpack("<I2I2",s,off+1)
      local label=at(off+4,11)
      if label=="NO NAME    " then label=nil end
      return volume("vfat",label,string.format("%04X-%04X",hi,lo),not fat32 and "msdos" or nil)
    end
  end
end

local function image(path)
  local st=vp.stat(path)
  if not st or st.type~="f" then return end
  local fd=vp.open(path,"r")
  if not fd then return end
  local data=vp.read(fd,66560)
  vp.close(fd)
  if data then return probe(data) end
end

local function parse(a)
  local format,tags,i="full",{},2
  while i<#a do
    local opt,value=a[i],a[i+1]
    if opt=="-o" and (value=="full" or value=="value" or value=="export") then
      format=value
    elseif opt=="-s" then
      tags[value]=true
    else
      return
    end
    i=i+2
  end
  if i==#a and not a[i]:match("^%-") then return format,tags,a[i] end
end

local function accepts(a)
  local _,_,path=parse(a)
  if not path then return false end
  local st=vp.stat(path)
  return st and st.type=="f" and (st.size==0 or image(path)~=nil)
end

local function run(S,a)
  local format,tags,path=parse(a)
  local info=image(path)
  if not info then return 2 end
  local out={}
  local function field(key,value)
    if not value then return end
    if format=="value" then
      out[#out+1]=value
    elseif format=="export" then
      out[#out+1]=key.."="..value:gsub("[^%w%+%._:/%-]",function(c) return string.format("\\x%02x",c:byte()) end)
    else
      out[#out+1]=key..'="'..value:gsub('["\\]', '\\%0')..'"'
    end
  end
  if format=="export" then field("DEVNAME",path) end
  local keys={"LABEL","UUID","SEC_TYPE","TYPE"}
  if info.TYPE=="vfat" then keys={"SEC_TYPE","LABEL","UUID","TYPE"} end
  for _,key in ipairs(keys) do
    if not next(tags) or tags[key] then field(key,info[key]) end
  end
  if #out==0 then return 0 end
  local line=format=="full" and path..": "..table.concat(out," ") or table.concat(out,"\n")
  return vp.write(1,line.."\n") and 0 or 2
end
return {accepts=accepts,run=run}
