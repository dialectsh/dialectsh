-- SPDX-License-Identifier: MIT
-- Python imports zlib for checksums and streaming compression and decompression.
local helpers = R.need("python/mod/native-helpers")
local checkPositional = helpers.checkPositional
local raiseConstructed = helpers.raiseConstructed
local M = {}
function M.init(P, G)
  G.error=P.class("error",{P.builtins.Exception},{__module__="zlib"})
  G.crc32 = P.attr(P.import_name("binascii",nil,0),"crc32")
  G.adler32 = P.native(function(a)
    local s,n = P.buffer(a[1]),P.ints.mod(P.wide_index(a[2] or 1),0x100000000)
    local x,y = (n&65535)%65521,(n>>16)%65521
    for i=1,#s do
      x = (x+s:byte(i))%65521
      y = (y+x)%65521
    end
    return y<<16 | x
  end)
  local raw=require("dgz")
  local H=R.need("python/stdlib")(P)
  G.ZLIB_VERSION=require("dgzc").version()
  G.ZLIB_RUNTIME_VERSION=G.ZLIB_VERSION
  G.MAX_WBITS,G.DEFLATED,G.DEF_BUF_SIZE,G.DEF_MEM_LEVEL=15,8,16384,8
  G.Z_NO_COMPRESSION,G.Z_BEST_SPEED,G.Z_BEST_COMPRESSION,G.Z_DEFAULT_COMPRESSION=0,1,9,-1
  G.Z_DEFAULT_STRATEGY,G.Z_FILTERED,G.Z_HUFFMAN_ONLY,G.Z_RLE,G.Z_FIXED=0,1,2,3,4
  G.Z_NO_FLUSH,G.Z_PARTIAL_FLUSH,G.Z_SYNC_FLUSH,G.Z_FULL_FLUSH,G.Z_FINISH,G.Z_BLOCK=0,1,2,3,4,5
  local function raiseZlibError(msg) raiseConstructed(P,H,G.error,msg) end
  local function valid(w,read)
    return (w>=8 and w<=15) or (w<=-8 and w>=-15) or (w>=24 and w<=31)
      or read and (w==0 or w>=40 and w<=47)
  end
  local function adler(s) return H.call(G.adler32,P.bytes(s)) end
  local function encode(s,l,w,dict)
    if l< -1 or l>9 or not valid(w,false) then raiseZlibError("Bad compression level") end
    local body,crc=raw.deflate_str(s,l)
    if not body then raiseZlibError(crc) end
    if w<0 then return body end
    if w>15 then
      local x=l==9 and 2 or l==1 and 4 or 0
      return "\31\139\8\0\0\0\0\0"..string.char(x,3)..body..string.pack("<I4I4",crc,#s&0xffffffff)
    end
    if l==-1 then l=6 end
    local flag=l<2 and 0 or l<6 and 1 or l==6 and 2 or 3
    local header=((math.max(w,9)-8)*16+8)*256+flag*64
    local id=""
    if dict and #dict>0 then
      header=header | 32
      id=string.pack(">I4",adler(dict))
    end
    return string.pack(">I2",header+31-header%31)..id..body..string.pack(">I4",adler(s))
  end
  -- Find the compressed prefix that supplies the next output symbol.
  -- dgzc accepts an incomplete gzip member, so a synthetic header lets
  -- us query output lengths for raw DEFLATE without a checksum trailer.
  local function consumed(s,start,last,history,limit)
    local header="\31\139\8\0\0\0\0\0\0\3"..history
    local low=start
    while low<last do
      local mid=(low+last)//2
      local ctx=require("dgzc").new("d")
      local data,why=ctx:feed(header..s:sub(start,mid),limit)
      if not data and why=="tooLarge" then last=mid
      else low=mid+1 end
    end
    return low
  end
  local function decode(s,w,partial,dict,limit)
    local gzip=w>15 and (w<32 or s:byte(1)==31)
    local start,tail=1,0
    if w>=0 then
      if #s<2 then return end
      if gzip then
        if s:sub(1,2)~="\31\139" then raiseZlibError("incorrect header check") end
        if #s<10 then return end
        local flags=s:byte(4)
        if flags>=32 or s:byte(3)~=8 then raiseZlibError("invalid gzip header") end
        start,tail=11,8
        if flags&4~=0 then
          if #s<12 then return end
          start=13+string.unpack("<I2",s,11)
        end
        for _,bit in ipairs({8,16}) do
          if flags&bit~=0 then
            local pos=s:find("\0",start,true)
            if not pos then return end
            start=pos+1
          end
        end
        if flags&2~=0 then
          if #s<start+1 then return end
          local crc=H.call(G.crc32,P.bytes(s:sub(1,start-1)))
          if crc&65535~=string.unpack("<I2",s,start) then raiseZlibError("header crc mismatch") end
          start=start+2
        end
      else
        local h=string.unpack(">I2",s)
        if h%31~=0 or (h>>8)&15~=8 then raiseZlibError("incorrect header check") end
        if (h>>12)+8>(w==0 and 15 or w%32) then raiseZlibError("invalid window size") end
        start,tail=3,4
        if h&32~=0 then
          if #s<6 then return end
          if not dict then raiseZlibError("Error 2 while decompressing data") end
          if string.unpack(">I4",s,3)~=adler(dict) then raiseZlibError("incorrect dictionary") end
          start=7
        else dict=nil end
      end
    end
    -- A nonfinal stored block supplies the initial history to the raw inflater.
    local history,skip="",0
    if not gzip and dict and #dict>0 then
      local bytes=dict:sub(-32768)
      skip=#bytes
      history=string.pack("<BI2I2",0,#bytes,65535-#bytes)..bytes
    end
    local function inflate(payload)
      local data,crc=raw.inflate_str(history..payload)
      if data and skip>0 then data=data:sub(skip+1) end
      return data,crc
    end
    if partial and s:sub(-4)=="\0\0\255\255" then
      local prefix=inflate(s:sub(start).."\1\0\0\255\255")
      if prefix then return prefix end
    end
    if #s<start+tail then return end
    local data,crc=inflate(s:sub(start,#s-tail))
    if not data then
      if crc=="unexpected end of data" then return end
      raiseZlibError(crc)
    end
    local check=""
    if gzip then check=string.pack("<I4I4",crc,#data&0xffffffff)
    elseif w>=0 then check=string.pack(">I4",adler(data)) end
    local last=#s-tail
    local low=start
    if last>start and not inflate(s:sub(start,last-1)) then low=last end
    while low<last do
      local mid=(low+last)//2
      if inflate(s:sub(start,mid)) then last=mid else low=mid+1 end
    end
    if s:sub(last+1,last+tail)~=check then raiseZlibError("incorrect data check") end
    if limit and #data>limit then
      local offset=consumed(s,start,last,history,limit+skip)
      if offset<#s then return data:sub(1,limit),nil,offset end
    end
    return data,s:sub(last+tail+1)
  end
  G.compress=P.native(function(a,k)
    local v=P.bind_slots(a,k,3,{level=2,wbits=3})
    return P.bytes(encode(P.buffer(v[1]),P.index(v[2] or -1),P.index(v[3] or 15)))
  end)
  G.decompress=P.native(function(a,k)
    local v=P.bind_slots(a,k,3,{wbits=2,bufsize=3})
    local w=P.index(v[2] or 15)
    if not valid(w,true) then raiseZlibError("invalid window size") end
    if P.index(v[3] or 16384)<0 then P.fail("ValueError", "bufsize must be non-negative") end
    local data=decode(P.buffer(v[1]),w)
    if not data then raiseZlibError("Error -5 while decompressing data: incomplete or truncated stream") end
    return P.bytes(data)
  end)
  local c,d={},{}
  local compressor,decompressor=H.class("Compress",c),H.class("Decompress",d)
  compressor.constructor=P.native(function() P.fail("TypeError","cannot create codec instances directly") end)
  decompressor.constructor=compressor.constructor
  G.compressobj=P.native(function(a,k)
    local v=P.bind_slots(a,k,6,{level=1,method=2,wbits=3,memLevel=4,strategy=5,zdict=6})
    local level,w,mem,strategy=P.index(v[1] or -1),P.index(v[3] or 15),P.index(v[4] or 8),P.index(v[5] or 0)
    if not valid(w,false) or level< -1 or level>9 or P.index(v[2] or 8)~=8 or mem<1 or mem>9 or strategy<0 or strategy>4 then
      P.fail("ValueError","Invalid initialization option")
    end
    local dict=v[6]~=nil and P.buffer(v[6])
    if dict and #dict>0 and w>15 then P.fail("ValueError","Invalid dictionary") end
    local obj=P.instance(compressor)
    obj.dict=dict
    obj.w,obj.level,obj.input=w,level,""
    return obj
  end)
  c.compress=P.native_method(function(a,k)
    checkPositional(P, a, k, 2)
    local obj=a[1]
    if not obj.input or obj.done then raiseZlibError("inconsistent stream state") end
    obj.input=obj.input..P.buffer(a[2])
    return P.bytes("")
  end)
  c.flush=P.native_method(function(a,k)
    local obj=a[1]
    local mode=P.index(P.bind_slots(a,k,2,{mode=2})[2] or 4)
    if not obj.input or obj.done then raiseZlibError("inconsistent stream state") end
    if mode==0 then return P.bytes("") end
    if mode<1 or mode>5 then raiseZlibError("unsupported flush mode") end
    local head=obj.w<0 and 0 or obj.w>15 and 10 or 2
    if obj.dict and #obj.dict>0 and head==2 then head=6 end
    if mode~=4 then
      local out={}
      if not obj.previous then out[1]=encode("",obj.level,obj.w,obj.dict):sub(1,head) end
      -- Byte-aligned nonfinal stored blocks let the next raw deflate stream
      -- start with a fresh dictionary without rewriting its bit offsets.
      for i=1,#obj.input,65535 do
        local part=obj.input:sub(i,i+65534)
        out[#out+1]=string.pack("<BI2I2",0,#part,65535-#part)..part
      end
      out[#out+1]="\0\0\0\255\255"
      obj.previous=(obj.previous or "")..obj.input
      obj.input=""
      return P.bytes(table.concat(out))
    end
    local out=encode(obj.input,obj.level,obj.w,obj.dict)
    if obj.previous then
      local all=obj.previous..obj.input
      if obj.w>15 then
        local crc=H.call(G.crc32,P.bytes(all))
        out=out:sub(head+1,-9)..string.pack("<I4I4",crc,#all&0xffffffff)
      elseif obj.w>0 then
        out=out:sub(head+1,-5)..string.pack(">I4",adler(all))
      end
      obj.previous=nil
    end
    obj.done,obj.input=true,""
    return P.bytes(out)
  end)
  G.decompressobj=P.native(function(a,k)
    local v=P.bind_slots(a,k,2,{wbits=1,zdict=2})
    local w=P.index(v[1] or 15)
    if not valid(w,true) then P.fail("ValueError","Invalid initialization option") end
    local obj=P.instance(decompressor)
    if v[2]~=nil then obj.dict=P.buffer(v[2]) end
    obj.w,obj.input,obj.pending=w,"",""
    obj.attrs.eof,obj.attrs.unconsumed_tail,obj.attrs.unused_data=false,P.bytes(""),P.bytes("")
    return obj
  end)
  d.decompress=P.native_method(function(a,k)
    local v=P.bind_slots(a,k,3,{max_length=3})
    local obj,s,n=a[1],P.buffer(v[2]),P.index(v[3] or 0)
    if n<0 then P.fail("ValueError", "max_length must be non-negative") end
    if not obj.input or obj.done then raiseZlibError("inconsistent stream state") end
    if obj.complete then
      obj.attrs.unused_data=P.bytes(P.buffer(obj.attrs.unused_data)..s)
    else
      local input=obj.input..s
      local emitted=obj.emitted or 0
      local limit
      if n>0 and not obj.incremental and n<math.maxinteger-emitted then limit=n+emitted end
      local data,extra,offset=decode(input,obj.w,true,obj.dict,limit)
      if offset then
        offset=math.max(offset,#obj.input)
        obj.attrs.unconsumed_tail=P.bytes(input:sub(offset+1))
        input=input:sub(1,offset)
      else
        obj.attrs.unconsumed_tail=P.bytes("")
      end
      if data then
        obj.pending=obj.pending..data:sub((obj.emitted or 0)+1)
        obj.emitted=#data
      end
      if extra then
        obj.complete,obj.input=true,""
        obj.attrs.unused_data=P.bytes(extra)
      else
        obj.input=input
      end
    end
    if n==0 then n=#obj.pending end
    local out=obj.pending:sub(1,n)
    obj.pending=obj.pending:sub(#out+1)
    obj.attrs.eof=obj.complete==true and obj.pending==""
    return P.bytes(out)
  end)
  d.flush=P.native_method(function(a,k)
    local obj=a[1]
    if P.index(P.bind_slots(a,k,2,{length=2})[2] or 16384)<=0 then
      P.fail("ValueError", "length must be greater than zero")
    end
    if not obj.pending then P.missing_arguments(obj, {"pending"}, 1) end
    local result=obj.pending
    local tail=obj.attrs.unconsumed_tail
    if #P.buffer(tail)>0 then result=P.buffer(H.method(obj,"decompress",tail)) end
    obj.pending=""
    if obj.complete then obj.done,obj.attrs.eof=true,true end
    return P.bytes(result)
  end)
  c.copy=P.native_method(function(a,k)
    checkPositional(P, a, k, 1)
    local src=a[1]
    if src.done then P.fail("ValueError","Inconsistent stream state") end
    local obj=P.instance(src.cls)
    obj.dict=src.dict
    obj.input,obj.w,obj.level=src.input,src.w,src.level
    obj.complete,obj.pending=src.complete,src.pending
    obj.previous,obj.emitted=src.previous,src.emitted
    for key,value in pairs(src.attrs) do obj.attrs[key]=value end
    return obj
  end)
  d.copy=c.copy
  local incremental={}
  G._ZlibDecompressor=H.class("_ZlibDecompressor",incremental)
  G._ZlibDecompressor.constructor=P.native(function(a,k)
    local obj=P.instance(G._ZlibDecompressor)
    obj.inner=P.call(G.decompressobj,a,k)
    obj.inner.incremental=true
    obj.attrs.eof,obj.attrs.needs_input,obj.attrs.unused_data=false,true,P.bytes("")
    return obj
  end)
  incremental.decompress=P.native_method(function(a,k)
    local v=H.bind(a,k,{"self","data","max_length"})
    local obj=v.self
    local limit=P.index(H.optional(v.max_length,-1))
    if v.data==nil or not P.buffer(v.data) then
      P.fail("TypeError", "decompress() missing required argument 'data' (pos 1)")
    end
    if obj.attrs.eof then P.fail("EOFError","End of stream already reached") end
    local inner=obj.inner
    local out=H.method(inner,"decompress",v.data,math.max(0,limit))
    if limit==0 then
      inner.pending=P.buffer(out)
      out=P.bytes("")
    end
    obj.attrs.eof=inner.complete==true and inner.pending==""
    obj.attrs.needs_input=not obj.attrs.eof and inner.pending==""
    if obj.attrs.eof then obj.attrs.unused_data=inner.attrs.unused_data end
    return out
  end)
  incremental.__reduce__=P.native_method(function() P.fail("TypeError","cannot pickle decompressor") end)
  for _,ns in ipairs({c,d}) do
    ns.__copy__=c.copy
    ns.__deepcopy__=P.native_method(function(a) return H.method(a[1],"copy") end)
  end
end
return M
