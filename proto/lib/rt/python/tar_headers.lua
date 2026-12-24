-- SPDX-License-Identifier: MIT
-- Encode tar fields, base headers and extended records.
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
return function(P,G,H,info,POSIX_MAGIC,GNU_MAGIC,BLOCK_SIZE,CHECKSUM_SPACES)
  local USTAR_FORMAT,GNU_FORMAT,PAX_FORMAT=G.USTAR_FORMAT,G.GNU_FORMAT,G.PAX_FORMAT
  local function field(s,len)
    if #s > len then P.fail("ValueError","ustar field too long") end
    return s..string.rep("\0",len-#s)
  end
  local I,B=P.ints,P.builtins
  local function numberField(n,len,format)
    n=H.call(B.int,n)
    if len<2 or len>BLOCK_SIZE then P.fail("ValueError","invalid tar field width") end
    local width=len-1
    if not I.negative(n) and I.bit_length(n)<=3*width then
      local digits=H.call(B.oct,n):sub(3)
      return string.rep("0",width-#digits)..digits.."\0"
    end
    if format==GNU_FORMAT then
      local limit=I.pow(256,width)
      local negative=I.negative(n)
      if negative then n=I.add(n,limit) end
      if not I.negative(n) and I.cmp(n,limit)<0 then
        return (negative and "\255" or "\128")..P.buffer(H.method(n,"to_bytes",width,"big"))
      end
    end
    P.fail("ValueError","overflow in number field")
  end
  G.itn=P.native(function(a,k)
    local v=H.bind(a,k,{"n","digits","format"},{})
    if v.n==nil then P.missing_arguments(v, {"n"}, 1) end
    local len=P.index(H.optional(v.digits,8))
    if math.type(len)~="integer" then
      P.fail("OverflowError", "cannot fit 'int' into an index-sized integer")
    end
    return P.bytes(numberField(v.n,len,v.format))
  end)
  G.nti=P.native(function(a,k)
    local v=H.bind(a,k,{"s"},{})
    if v.s==nil then P.missing_arguments(v, {"s"}, 1) end
    local raw=P.buffer(v.s)
    local first=raw:byte()
    if first==128 or first==255 then
      local bytes=first==255 and raw or raw:sub(2)
      return P.call(P.attr(B.int,"from_bytes"),{P.bytes(bytes),"big"},{{"signed",first==255}})
    end
    local digits=raw:match("^[^%z]*")
    if digits:match("^%s*$") then return 0 end
    if not digits:match("^%s*[+-]?[0-7]+%s*$") then
      raiseConstructed(P,H,G.InvalidHeaderError,"invalid header")
    end
    return H.call(B.int,digits,8)
  end)
  local function header(name,st,size,dir,format)
    if dir then name = (name:match("^(.*[^/])") or "").."/" end
    if type(st.mtime)~="number" or math.type(st.mode)~="integer" then P.fail("ValueError","invalid tar metadata") end
    local prefix=""
    if format==USTAR_FORMAT and #name>100 then
      for i=2,math.min(156,#name) do
        if name:sub(i,i)=="/" and #name-i<=100 then
          prefix,name=name:sub(1,i-1),name:sub(i+1)
          break
        end
      end
    end
    local function oct(n,len) return numberField(n,len,format) end
    local left = field(name,100)..oct(st.mode & 4095,8)..oct(st.uid,8)..oct(st.gid,8)
      ..oct(size,12)..oct(math.floor(st.mtime),12)
    local tag=st.type and P.buffer(st.type) or (dir and "5" or "0")
    local right = field(tag,1)..field(st.linkname or "",100)..(format==GNU_FORMAT and GNU_MAGIC or POSIX_MAGIC)
    right=right..field(st.uname or "",32)..field(st.gname or "",32)
    if tag=="3" or tag=="4" then
      right=right..oct(st.devmajor,8)..oct(st.devminor,8)
    else
      right=right..string.rep("\0",16)
    end
    if prefix~="" then right=right..field(prefix,155) end
    local sum = CHECKSUM_SPACES
    local data = left..right
    for i=1,#data do sum = sum+data:byte(i) end
    return field(left..oct(sum,7).." "..right,BLOCK_SIZE)
  end
  local function extended(tag,raw)
    local attrs={mode=0,uid=0,gid=0,mtime=0,type=P.bytes(tag)}
    local name=tag~="L" and tag~="K" and "././@PaxHeader" or "././@LongLink"
    return header(name,attrs,#raw,false,tag~="L" and tag~="K" and PAX_FORMAT or GNU_FORMAT)..raw..string.rep("\0",(-#raw)%BLOCK_SIZE)
  end
  local function record(records,k,v)
    if type(k)~="string" or type(v)~="string" then
      P.fail("TypeError", P.must_be("a pax header's key and value","str",type(k)~="string" and k or v))
    end
    records[#records+1]={k,v}
  end
  -- Values that hold escaped bytes make the whole header binary, in the archive's encoding, as in CPython.
  local function pack(records,encoding)
    local binary=false
    for _,r in ipairs(records) do binary=binary or r[2]:find("\xed[\xb2\xb3][\x80-\xbf]")~=nil end
    local out={}
    local function add(k,v)
      local body=" "..k.."="..v.."\n"
      local len=#body+1
      while len~=#body+#tostring(len) do len=#body+#tostring(len) end
      out[#out+1]=len..body
    end
    if binary then add("hdrcharset","BINARY") end
    for _,r in ipairs(records) do
      add(r[1],binary and P.codec.encode(r[2],encoding or "utf-8","surrogateescape") or r[2])
    end
    return table.concat(out)
  end
  local function global(pax)
    local records={}
    for key in P.iter(pax) do record(records,key,P.get(pax,key)) end
    return extended("g",pack(records))
  end
  info.create_pax_global_header=P.native(function(a,k)
    local v=H.bind(a,k,{"pax_headers"})
    if not v.pax_headers then P.missing_arguments(v, {"pax_headers"}, 1) end
    return P.bytes(global(v.pax_headers))
  end)
  local function encode(name,attrs,size,dir,format,encoding,errors)
    for _,key in ipairs({"name","mode","uid","gid","mtime","uname","gname","linkname","size"}) do
      if attrs[key]==P.none then P.fail("ValueError",key.." may not be None") end
    end
    if type(name)~="string" then P.fail("TypeError", P.must_be("name","str",name)) end
    local st={}
    for k,v in pairs(attrs) do st[k]=v end
    local prefix=""
    local records={}
    local pax=st.pax_headers or P.dict()
    if format==PAX_FORMAT then
      for _,k in ipairs(H.array(pax)) do record(records,k,P.get(pax,k)) end
    end
    local function stringfield(key,s,n)
      if type(s)~="string" then P.fail("TypeError", P.must_be(key,"str",s)) end
      if format~=PAX_FORMAT then s=P.codec.encode(s,encoding or "utf-8",errors or "surrogateescape") end
      if format==PAX_FORMAT and (#s>n or s:find("[\128-\255]")) then
        if P.lookup(pax,key)==nil then record(records,key,s) end
        return P.codec.encode(s,"ascii","replace"):sub(1,n)
      elseif format==GNU_FORMAT and #s>n and (key=="path" or key=="linkpath") then
        prefix=prefix..extended(key=="path" and "L" or "K",s.."\0")
        return s:sub(1,n)
      end
      return s
    end
    st.linkname=stringfield("linkpath",st.linkname or "",100)
    name=stringfield("path",name,dir and 99 or 100)
    st.uname=stringfield("uname",st.uname or "",32)
    st.gname=stringfield("gname",st.gname or "",32)
    if format==PAX_FORMAT then
      local function numeric(key,bits)
        local value=st[key]
        local integer=H.call(B.round,value)
        local overflow=I.negative(integer) or I.bit_length(integer)>bits
        if (overflow or math.type(value)=="float") and P.lookup(pax,key)==nil then
          record(records,key,P.show(value))
        end
        return overflow and 0 or integer
      end
      st.uid=numeric("uid",21)
      st.gid=numeric("gid",21)
      size=numeric("size",33)
      st.mtime=numeric("mtime",33)
      st.size=size
    end
    if #records>0 then prefix=extended("x",pack(records,encoding)) end
    return prefix..header(name,st,size,dir,format),st
  end
  local fn=R.need("python/nativeargs")(P)
  G.stn=fn({"s","length","encoding","errors"},4,function(s,length,encoding,errors)
    if type(s)~="string" then P.fail("TypeError", P.must_be("argument","str",s)) end
    local n=P.index(length)
    local data=P.codec.encode(s,encoding,errors)
    if n<0 then return P.bytes(data:sub(1,n-1)) end
    return P.bytes(field(data:sub(1,n),n))
  end)
  G.nts=fn({"s","encoding","errors"},3,function(s,encoding,errors)
    local data=P.buffer(s):match("^[^%z]*")
    return P.codec.decode(data,encoding,errors)
  end)
  info.create_pax_header=P.native_method(function(a,k)
    local args=H.bind(a,k,{"self","info","encoding"})
    if not args.info or type(args.encoding)~="string" then
      P.fail("TypeError",
        not args.info and "create_pax_header() needs info" or P.must_be("encoding","str",args.encoding))
    end
    local attrs={pax_headers=args.self.attrs.pax_headers}
    for key in P.iter(args.info) do attrs[key]=P.get(args.info,key) end
    local raw,stored=encode(attrs.name,attrs,attrs.size,P.buffer(attrs.type)=="5",PAX_FORMAT,args.encoding)
    for _,key in ipairs({"uid","gid","size","mtime"}) do P.set(args.info,key,stored[key]) end
    return P.bytes(raw)
  end)
  return encode,global
end
