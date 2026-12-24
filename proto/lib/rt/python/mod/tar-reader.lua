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
    if text:match("^%s*$") then return 0 end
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
  local function readPax(payload,pax,map,global,kind,decode)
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
      if key=="path" or key=="linkpath" or key=="uname" or key=="gname" then
        if pax.hdrcharset=="BINARY" or not utf8.len(val) then val=decode(val) end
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
    local data,decode=archive.data,archive.decode
    local block,name,kind,size=header.block,header.name,header.kind,header.size
    local pax,map,i=header.pax,header.map,header.index
    if block:sub(258,265)==POSIX_MAGIC then
      local prefix=block:sub(346,500):match("^[^%z]*")
      if prefix~="" then name=decode(prefix).."/"..name end
    end
    if pax.size then
      size=tonumber(pax.size)
      if math.type(size)~="integer" or size<0 or size>#data-i-(BLOCK_SIZE - 1) then bad() end
    end
    name=pax["GNU.sparse.name"] or pax.path or name
    local link=pax.linkpath or decode(block:sub(158,257):match("^[^%z]*"))
    if pax["GNU.sparse.size"] or pax["GNU.sparse.realsize"] then kind="S" end
    if kind=="\0" and name:sub(-1)=="/" then kind="5" end
    if kind=="5" then name=name:gsub("/+$","") end
    local obj=H.call(G.TarInfo,name)
    local o=obj.attrs
    o.size,o.type=size,P.bytes(kind)
    o.mode,o.uid,o.gid,o.mtime=readNumber(block,101,8),readNumber(block,109,8),readNumber(block,117,8),readNumber(block,137,12)
    o.chksum=readNumber(block,149,8)
    o.linkname=link
    if kind=="3" or kind=="4" then
      o.devmajor,o.devminor=readNumber(block,330,8),readNumber(block,338,8)
    end
    o.uname=decode(block:sub(266,297):match("^[^%z]*"))
    o.gname=decode(block:sub(298,329):match("^[^%z]*"))
    for key,value in pairs(pax) do
      P.set(o.pax_headers,key,value)
      if key=="uid" or key=="gid" or key=="mtime" then o[key]=tonumber(value) or 0
      elseif key=="uname" or key=="gname" then o[key]=value end
    end
    if header.only then return obj end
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

  limits.info.frombuf=P.native(function(a,k)
    local v=H.bind(a,k,{"buf","encoding","errors"})
    if v.buf==nil or v.encoding==nil or v.errors==nil then P.missing_arguments(v, {"buf", "encoding", "errors"}, 3) end
    local block=P.buffer(v.buf)
    if #block==0 then raiseConstructed(P,H,G.EmptyHeaderError,"empty header") end
    if #block~=BLOCK_SIZE then raiseConstructed(P,H,G.TruncatedHeaderError,"truncated header") end
    if block==("\0"):rep(BLOCK_SIZE) then raiseConstructed(P,H,G.EOFHeaderError,"end of file header") end
    local function decode(raw) return P.codec.decode(raw,v.encoding,v.errors) end
    local ok,result=pcall(function()
      checkChecksum(block)
      return buildMember({decode=decode},{
        only=true, block=block, name=decode(block:sub(1,100):match("^[^%z]*")),
        kind=block:sub(157,157), size=readNumber(block,125,12), pax={},
      })
    end)
    if ok then return result end
    if P.matches(result,G.ReadError) then raiseConstructed(P,H,G.InvalidHeaderError,"invalid header") end
    error(result,0)
  end)

  local function checkedSize(block)
    checkChecksum(block)
    local size=readNumber(block,125,12)
    if size<0 then bad() end
    return size
  end
  local function read(t,data,encoding)
    t.members={}
    -- Lua indexes data from one. Tar member offsets count bytes from zero.
    local function decode(raw)
      return P.codec.decode(raw,encoding or "utf-8",t.attrs.errors)
    end
    local i,pax,offset=1,{},0
    local global={}
    local archive={
      data=data, decode=decode, sparse=R.need("python/tarsparse"),
      remaining=limits.sparseLimit,
    }
    local map={}
    while i+(BLOCK_SIZE - 1)<=#data do
      local block=data:sub(i,i+(BLOCK_SIZE - 1))
      local ignore=t.attrs.ignore_zeros and t.attrs.mode=="r"
      if not ignore and block==("\0"):rep(BLOCK_SIZE) then return i-1 end
      local ok,size=pcall(checkedSize,block)
      if not ok then
        if not P.is_exception(size) or not P.matches(size,G.ReadError) then error(size,0) end
        if not ignore then
          if t.attrs.mode=="r" and #t.members>0 and i==offset+1 then return offset end
          error(size,0)
        end
        i=i+BLOCK_SIZE
        offset=i-1
        goto continue
      end
      if size>math.maxinteger-#data-BLOCK_SIZE then bad() end
      local short=size>#data-i-(BLOCK_SIZE - 1)
      if short then
        local code=block:sub(157,157)
        if t.attrs.mode~="r" or (code~="0" and code~="\0") or next(pax) then bad() end
      end
      local name=block:sub(1,100):match("^[^%z]*")
      name=decode(name)
      local kind=block:sub(157,157)
      local total
      if kind=="S" then
        i,total=readSparseHeaders(archive.sparse,map,block,data,i,size)
      end
      if kind=="L" or kind=="K" then
        local value=data:sub(i+BLOCK_SIZE,i+(BLOCK_SIZE - 1)+size):match("^[^%z]*")
        pax[kind=="L" and "path" or "linkpath"]=decode(value)
      elseif kind=="x" or kind=="g" or kind=="X" then
        local payload=data:sub(i+BLOCK_SIZE,i+(BLOCK_SIZE - 1)+size)
        readPax(payload,pax,map,global,kind,decode)
        if kind=="g" then
          for key,value in pairs(global) do P.set(t.attrs.pax_headers,key,value) end
        end
      else
        local obj
        -- Sparse blocks advance the data index without moving the first header offset.
        obj,size=buildMember(archive,{
          block=block, name=name, kind=kind, size=size, pax=pax,
          index=i, offset=offset, map=map, total=total,
        })
        if short and size>0 then
          obj.truncated=true
          t.truncated=true
        end
        offset=obj.next_offset
        pax,map={},{}
        for key,value in pairs(global) do pax[key]=value end
        t.members[#t.members+1]=obj
      end
      i=i+BLOCK_SIZE+size+(-size)%BLOCK_SIZE
      if kind=="g" then offset=i-1 end
      ::continue::
    end
    if i==1 or i>offset+1 then bad() end
  end
  return read
end
