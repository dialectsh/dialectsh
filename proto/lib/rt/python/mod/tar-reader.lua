-- SPDX-License-Identifier: MIT
-- Decode members for tarfile.open, including PAX overrides and GNU sparse data.
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed

return function(P,G,H,limits)
  local BLOCK_SIZE = limits.blockSize
  local CHECKSUM_SPACES = limits.checksumSpaces
  local POSIX_MAGIC = limits.posixMagic

  local function bad()
    raiseConstructed(P,H,G.ReadError,"invalid header")
  end
  local function readNumber(block,start,len)
    local first=block:byte(start)
    if first==128 or first==255 then
      local n=first==255 and -1 or 0
      for j=start+1,start+len-1 do
        if n>math.maxinteger//256 or n<math.mininteger//256 then bad() end
        n=n*256+block:byte(j)
      end
      return n
    end
    local text=block:sub(start,start+len-1):match("^[^%z]*")
    local n=tonumber(text,8)
    if not n or n<0 then bad() end
    return n
  end
  local function checkChecksum(block)
    -- The checksum field contributes eight ASCII spaces.
    local sum,signed=CHECKSUM_SPACES,CHECKSUM_SPACES
    for j=1,BLOCK_SIZE do
      if j<149 or j>156 then
        local b=block:byte(j)
        sum=sum+b
        signed=signed+(b>=128 and b-256 or b)
      end
    end
    local checksum=readNumber(block,149,8)
    if sum~=checksum and signed~=checksum then bad() end
  end
  local function readPax(payload,pax,map,global,kind)
    local pos=1
    while pos<=#payload do
      local len=tonumber(payload:match("^(%d+) ",pos))
      if not len or len<5 or len>#payload-pos+1 then bad() end
      local key,val=payload:sub(pos,pos+len-1):match("^%d+ ([^=]+)=(.*)\n$")
      if not key then bad() end
      if key=="GNU.sparse.offset" or key=="GNU.sparse.numbytes" then
        if not val:match("^%d+$") then bad() end
        map[#map+1]=tonumber(val)
      end
      if kind=="g" then global[key]=val end
      pax[key]=val
      pos=pos+len
    end
  end
  local function readSparseHeaders(sparse,map,block,data,i,size)
    local total=readNumber(block,484,12)
    sparse.old(map,block,387,4,bad)
    local more=block:byte(483)
    while more~=0 do
      i=i+BLOCK_SIZE
      if size<0 or size>#data-i-(BLOCK_SIZE - 1) then bad() end
      sparse.old(map,data,i,21,bad)
      more=data:byte(i+504)
    end
    return i,total
  end

  local function buildMember(archive,header)
    local data,encoding=archive.data,archive.encoding
    local block,name,kind,size=header.block,header.name,header.kind,header.size
    local pax,map,i=header.pax,header.map,header.index
    if block:sub(258,265)==POSIX_MAGIC then
      local prefix=block:sub(346,500):match("^[^%z]*")
      if prefix~="" then name=prefix.."/"..name end
    end
    if pax.size then
      size=tonumber(pax.size)
      if math.type(size)~="integer" or size<0 or size>#data-i-(BLOCK_SIZE - 1) then bad() end
    end
    if pax.path and not utf8.len(pax.path) then pax.path=P.codec.decode(pax.path,encoding or "utf-8","surrogateescape") end
    name=pax["GNU.sparse.name"] or pax.path or name
    local link=pax.linkpath or block:sub(158,257):match("^[^%z]*")
    if pax["GNU.sparse.size"] or pax["GNU.sparse.realsize"] then kind="S" end
    if kind=="5" then name=name:gsub("/+$","") end
    local obj=H.call(G.TarInfo,name)
    local o=obj.attrs
    o.size,o.type=size,P.bytes(kind)
    o.mode,o.uid,o.gid,o.mtime=readNumber(block,101,8),readNumber(block,109,8),readNumber(block,117,8),readNumber(block,137,12)
    o.linkname=link
    if kind=="3" or kind=="4" then
      o.devmajor,o.devminor=readNumber(block,330,8),readNumber(block,338,8)
    end
    o.uname=block:sub(266,297):match("^[^%z]*")
    o.gname=block:sub(298,329):match("^[^%z]*")
    for key,value in pairs(pax) do
      P.set(o.pax_headers,key,value)
      if key=="uid" or key=="gid" or key=="mtime" then o[key]=tonumber(value) or 0
      elseif key=="uname" or key=="gname" then o[key]=value end
    end
    o.offset,o.offset_data=header.offset,i+(BLOCK_SIZE - 1)
    if kind:match("^[1-6]$") then size=0 end
    local nextOffset=i+(BLOCK_SIZE - 1)+size+(-size)%BLOCK_SIZE
    obj.data=data:sub(i+BLOCK_SIZE,i+(BLOCK_SIZE - 1)+size)
    obj.next_offset=nextOffset
    if kind=="S" then
      local skip
      obj.data,skip=archive.sparse.expand(obj.data,pax,map,header.total,archive.remaining,bad)
      o.size,o.offset_data=#obj.data,o.offset_data+skip
      obj.extents=map
      archive.remaining=archive.remaining-o.size
    end
    return obj,size
  end

  local function read(t,data,encoding)
    t.members={}
    -- Lua indexes data from one. Tar member offsets count bytes from zero.
    local i,pax,offset=1,{},0
    local global={}
    local archive={
      data=data, encoding=encoding, sparse=R.need("python/tarsparse"),
      remaining=limits.sparseLimit,
    }
    local map={}
    while i+(BLOCK_SIZE - 1)<=#data do
      local block=data:sub(i,i+(BLOCK_SIZE - 1))
      if t.attrs.ignore_zeros and t.attrs.mode=="r" then
        local ok,err=pcall(checkChecksum,block)
        if not ok then
          if not P.matches(err,G.ReadError) then error(err,0) end
          i=i+BLOCK_SIZE
          offset=i-1
          goto continue
        end
      else
        if block==("\0"):rep(BLOCK_SIZE) then return i-1 end
        checkChecksum(block)
      end
      local size=readNumber(block,125,12)
      if size<0 or size>#data-i-(BLOCK_SIZE - 1) then bad() end
      local name=block:sub(1,100):match("^[^%z]*")
      if encoding then name=P.codec.decode(name,encoding,"strict") end
      local kind=block:sub(157,157)
      if kind=="\0" then kind=name:sub(-1)=="/" and "5" or "0" end
      local total
      if kind=="S" then
        i,total=readSparseHeaders(archive.sparse,map,block,data,i,size)
      end
      if kind=="L" or kind=="K" then
        local value=data:sub(i+BLOCK_SIZE,i+(BLOCK_SIZE - 1)+size):match("^[^%z]*")
        pax[kind=="L" and "path" or "linkpath"]=encoding and P.codec.decode(value,encoding,"strict") or value
      elseif kind=="x" or kind=="g" or kind=="X" then
        local payload=data:sub(i+BLOCK_SIZE,i+(BLOCK_SIZE - 1)+size)
        readPax(payload,pax,map,global,kind)
      else
        local obj
        -- Sparse blocks advance the data index without moving the first header offset.
        obj,size=buildMember(archive,{
          block=block, name=name, kind=kind, size=size, pax=pax,
          index=i, offset=offset, map=map, total=total,
        })
        offset=obj.next_offset
        pax,map={},{}
        for key,value in pairs(global) do pax[key]=value end
        t.members[#t.members+1]=obj
      end
      i=i+BLOCK_SIZE+size+(-size)%BLOCK_SIZE
      ::continue::
    end
    if i==1 then bad() end
  end
  return read
end
