-- SPDX-License-Identifier: MIT
-- Python imports array for typed arrays backed by packed binary storage.
local M = {}
function M.init(P, G)
  local H,N=R.need("python/stdlib")(P),P.none
  local ns={__module__="array",__hash__=N}
  local cls=P.class("array",{},ns)
  cls.native_name="array.array"
  G.array,G.ArrayType,G.typecodes=cls,cls,"bBuwhHiIlLqQfd"
  local field=R.need("python/binary")(P,function(msg)
    if msg:find("requires") then P.fail("OverflowError",msg) end
    P.fail("TypeError",msg)
  end)
  local unicode={width=4}
  function unicode.read(s,i)
    local n=string.unpack("I4",s,i)
    if n>0x10ffff then
      P.fail("ValueError", "character U+"..string.format("%x",n).." is not in range [U+0000; U+10ffff]")
    end
    return utf8.char(n)
  end
  function unicode.write(x)
    if type(x)~="string" or utf8.len(x,1,-1,true)~=1 then P.fail("TypeError","array item must be unicode character") end
    return string.pack("I4",utf8.codepoint(x,1,1,true))
  end
  local function init(o,c,raw)
    if type(c)~="string" or utf8.len(c)~=1 then P.fail("TypeError","array() argument 1 must be a unicode character, not str") end
    if not G.typecodes:find(c,1,true) then P.fail("ValueError","bad typecode (must be b, B, u, w, h, H, i, I, l, L, q, Q, f or d)") end
    local f=c:match("[uw]") and unicode or field(c,true,"<")
    o.field,o.code,o.width=f,c,f.width
    o.attrs.typecode,o.attrs.itemsize=c,f.width
    o.storage=P.bytearray(raw)
    o.storage.array_format,o.storage.width=c=="u" and "w" or c,f.width
    return o
  end
  local function array(o) return P.kind(o)=="instance" and o.code and o.field end
  local function same(o,v)
    if not array(v) or o.code~=v.code then P.fail("TypeError","can only assign array of same kind to array slice") end
    return v.storage.raw
  end
  local function length(o) return #o.storage.raw//o.width end
  local function read(o,i) return o.field.read(o.storage.raw,i*o.width+1) end
  local function replace(o,raw)
    if #raw~=#o.storage.raw then P.require_resizable(o.storage) end
    o.storage.raw=raw
    return N
  end
  local function add(o,s) return replace(o,o.storage.raw..s) end
  local function frombytes(o,v)
    local raw=P.buffer(v)
    if #raw%o.width~=0 then P.fail("ValueError","bytes length not a multiple of item size") end
    return add(o,raw)
  end
  local function extend(o,v)
    if array(v) and v.code==o.code then return add(o,v.storage.raw) end
    local parts={}
    for x in P.iter(v) do parts[#parts+1]=o.field.write(x) end
    return add(o,table.concat(parts))
  end
  local function bindMethod(name,fn)
    ns[name]=P.native_method(function(a) return fn(table.unpack(a)) end)
  end
  bindMethod("__init__",function(o,c,v,...)
    if select("#",...)>0 then
      P.fail("TypeError", "array() takes at most 2 arguments ("..2+select("#",...).." given)")
    end
    init(o,c,"")
    if v~=nil then
      if P.byte_kind(P.kind(v)) then return frombytes(o,v) end
      if type(v)=="string" and o.field~=unicode then P.fail("TypeError","cannot use a str to initialize an array with typecode '"..c.."'") end
      extend(o,v)
    end
    return N
  end)
  bindMethod("__len__",length)
  local iterator=P.class("arrayiterator",{},{
    __iter__=P.native_method(function(a) return a[1] end),
    __next__=P.native_method(function(a)
      local it=a[1]
      if not it.source or it.pos>=length(it.source) then
        it.source=nil
        P.fail("StopIteration")
      end
      local x=read(it.source,it.pos)
      it.pos=it.pos+1
      return x
    end)
  })
  bindMethod("__iter__",function(o)
    local it=P.instance(iterator)
    it.source,it.pos=o,0
    return it
  end)
  ns.fromfile=P.native_method(function(a,k)
    if #a~=3 or #k>0 then P.bad_call(a, k, 3, 3) end
    local o,n=a[1],P.index(a[3])
    if n<0 or n>math.maxinteger//o.width then P.fail("ValueError","negative count") end
    local size=n*o.width
    local data=P.payload(H.method(a[2],"read",size))
    if P.kind(data)~="bytes" then P.fail("TypeError","read() didn't return bytes") end
    frombytes(o,data)
    if #data.raw~=size then P.fail("EOFError","read() didn't return enough bytes") end
    return N
  end)
  bindMethod("tofile",function(o,file)
    local raw=o.storage.raw
    for i=1,#raw,65536 do H.method(file,"write",P.bytes(raw:sub(i,i+65535))) end
    return N
  end)
  bindMethod("clear",function(o) return replace(o,"") end)
  bindMethod("frombytes",frombytes)
  bindMethod("tobytes",function(o) return P.bytes(o.storage.raw) end)
  bindMethod("append",function(o,x) return add(o,o.field.write(x)) end)
  bindMethod("extend",function(o,v)
    if array(v) then return add(o,same(o,v)) end
    if P.kind(v)=="list" or P.kind(v)=="tuple" then
      local plain=true
      for i=1,v.n do
        if type(v.data[i])=="table" then
          plain=false
          break
        end
      end
      if plain then
        local parts={}
        local ok,err=pcall(function()
          for i=1,v.n do parts[i]=o.field.write(v.data[i]) end
        end)
        add(o,table.concat(parts))
        if not ok then error(err,0) end
        return N
      end
    end
    for x in P.iter(v) do add(o,o.field.write(x)) end
    return N
  end)
  bindMethod("fromunicode",function(o,v)
    if o.field~=unicode or type(v)~="string" then
      P.fail("TypeError",
        o.field~=unicode and "fromunicode() may only be called on unicode type arrays ('u' or 'w')" or P.must_be("fromunicode() argument","str",v))
    end
    return extend(o,v)
  end)
  local function values(o)
    local t={}
    for i=0,length(o)-1 do t[i+1]=read(o,i) end
    return t
  end
  local function list(o) return P.list(values(o)) end
  bindMethod("tolist",list)
  -- Pickle machine format codes. Multibyte formats come in little/big endian pairs.
  local formats={B=0,b=1,H=2,h=4,I=6,i=8,L=10,l=12,Q=10,q=12,f=14,d=16,u=20,w=20}
  local integers={[0]="B","b","H","H","h","h","I","I","i","i","Q","Q","q","q"}
  G._array_reconstructor=P.native(function(a,k)
    if #a~=4 or #k>0 then P.bad_call(a, k, 4, 4) end
    local target,c,fmt,data=a[1],a[2],P.index(a[3]),P.payload(a[4])
    if not P.issubclass(target,cls) or P.kind(data)~="bytes" then
      P.fail("TypeError",
        P.kind(data)~="bytes" and "fourth argument should be bytes, not "..P.type_name(data) or P.repr(target).." is not a subtype of array.array")
    end
    if type(c)~="string" or utf8.len(c)~=1 then
      P.fail("TypeError", "second parameter must be a valid type code")
    end
    if not formats[c] then P.fail("ValueError","second argument must be a valid type code") end
    if fmt<0 or fmt>21 then P.fail("ValueError","third argument must be a valid machine format code.") end
    if formats[c]==fmt then return H.call(target,c,data) end
    local big=fmt%2==1
    if fmt>=18 then
      local codec=(fmt<20 and "utf-16-" or "utf-32-")..(big and "be" or "le")
      return H.call(target,c,P.codec.decode(data.raw,codec,"strict"))
    end
    local code=integers[fmt] or (fmt<16 and "f" or "d")
    local f=field(code,true,big and ">" or "<")
    if #data.raw%f.width~=0 then P.fail("ValueError","bytes length not a multiple of item size") end
    local items={}
    for i=1,#data.raw,f.width do items[#items+1]=f.read(data.raw,i) end
    return H.call(target,integers[fmt] or c,P.list(items))
  end)
  bindMethod("__reduce_ex__",function(o,protocol)
    local state=o.cls~=cls and H.instance_state(o) or N
    if P.index(protocol)<3 then return P.tuple({o.cls,P.tuple({o.code,list(o)}),state}) end
    local args=P.tuple({o.cls,o.code,formats[o.code],P.bytes(o.storage.raw)})
    return P.tuple({G._array_reconstructor,args,state})
  end)
  bindMethod("tounicode",function(o)
    if o.field~=unicode then
      P.fail("ValueError", "tounicode() may only be called on unicode type arrays ('u' or 'w')")
    end
    return table.concat(values(o))
  end)
  bindMethod("__repr__",function(o)
    local s="array('"..o.code.."'"
    if length(o)>0 then s=s..", "..P.repr(o.field==unicode and table.concat(values(o)) or list(o)) end
    return s..")"
  end)
  local function bounds(o,k)
    local lo,hi,step=P.slice_bounds(length(o),P.unpack_slice(k))
    return lo,hi,P.clip_index(step)
  end
  local function chunk(o,i) return o.storage.raw:sub(i*o.width+1,(i+1)*o.width) end
  bindMethod("__getitem__",function(o,k)
    if P.kind(k)~="slice" then return read(o,P.position(o,k,"array index out of range")-1) end
    local lo,hi,step=bounds(o,k)
    local parts={}
    for i=lo,hi-(step>0 and 1 or -1),step do parts[#parts+1]=chunk(o,i) end
    return init(P.instance(cls),o.code,table.concat(parts))
  end)
  local function splice(o,lo,hi,s)
    local raw=o.storage.raw
    return replace(o,raw:sub(1,lo*o.width)..s..raw:sub(math.max(lo,hi)*o.width+1))
  end
  bindMethod("fromlist",function(o,v)
    v=P.payload(v)
    if P.kind(v)~="list" then P.fail("TypeError","arg must be list") end
    local start,n=length(o),v.n
    if n==0 then return N end
    -- Reserve the whole slice before invoking conversions. A callback can
    -- mutate either object or export a view that prevents rollback.
    add(o,string.rep("\0",n*o.width))
    local ok,err=pcall(function()
      local parts={}
      local function flush(pos)
        if #parts==0 then return end
        splice(o,pos-#parts,pos,table.concat(parts))
        parts={}
      end
      for i=1,n do
        local item=v.data[i]
        if type(item)=="table" then flush(start+i-1) end
        local packed=o.field.write(item)
        if length(o)<start+i then P.fail("IndexError","array assignment index out of range") end
        parts[#parts+1]=packed
        if v.n~=n then P.fail("RuntimeError","list changed size during iteration") end
      end
      flush(start+n)
    end)
    if not ok then
      local size=start*o.width
      local raw=o.storage.raw
      replace(o,raw:sub(1,size)..string.rep("\0",math.max(0,size-#raw)))
      error(err,0)
    end
    return N
  end)
  local function assign(o,k,v)
    if P.kind(k)~="slice" then
      local pos=P.position(o,k,"array assignment index out of range")
      return splice(o,pos-1,pos,v==nil and "" or o.field.write(v))
    end
    local s=v==nil and "" or same(o,v)
    local lo,hi,step=bounds(o,k)
    if step==1 then return splice(o,lo,hi,s) end
    local t,j={},0
    for i=0,length(o)-1 do t[i+1]=chunk(o,i) end
    for i=lo,hi-(step>0 and 1 or -1),step do
      t[i+1]=s:sub(j+1,j+o.width)
      j=j+o.width
    end
    if #s~=0 and #s~=j then P.fail("ValueError","attempt to assign array of size "..(#s//o.width).." to extended slice of size "..(j//o.width)) end
    return replace(o,table.concat(t))
  end
  bindMethod("__setitem__",assign)
  bindMethod("__delitem__",assign)
  bindMethod("__add__",function(o,v) return init(P.instance(cls),o.code,o.storage.raw..same(o,v)) end)
  bindMethod("__iadd__",function(o,v)
    add(o,same(o,v))
    return o
  end)
  bindMethod("__mul__",function(o,v)
    local raw=P.bin("Mult",P.bytes(o.storage.raw),v)
    return init(P.instance(cls),o.code,raw.raw)
  end)
  ns.__rmul__=ns.__mul__
  for key,op in pairs({eq="Eq",ne="NotEq",lt="Lt",le="LtE",gt="Gt",ge="GtE"}) do
    bindMethod("__"..key.."__",function(o,v)
      if not array(v) then return P.notimpl end
      local n,m=length(o),length(v)
      if n~=m and (op=="Eq" or op=="NotEq") then return op=="NotEq" end
      for i=0,math.min(n,m)-1 do
        local x,y=read(o,i),read(v,i)
        if not P.truth(P.eq(x,y)) then return P.compare(op,x,y) end
      end
      return P.compare(op,n,m)
    end)
  end
  bindMethod("insert",function(o,k,x)
    local i=P.index(k)
    if i<0 then i=math.max(0,i+length(o)) end
    i=math.min(i,length(o))
    return splice(o,i,i,o.field.write(x))
  end)
  bindMethod("pop",function(o,k)
    if k==nil then k=-1 end
    local i=P.position(o,k,length(o)==0 and "pop from empty array" or "pop index out of range")
    local x=read(o,i-1)
    splice(o,i-1,i,"")
    return x
  end)
  -- Equality can mutate the array. Read each item only when reached.
  local function search(o,x,mode,start,stop)
    local i=start~=nil and P.clip_index(P.wide_index(start)) or 0
    local last=stop~=nil and P.clip_index(P.wide_index(stop)) or math.maxinteger
    if i<0 then i=math.max(0,i+length(o)) end
    if last<0 then last=last+length(o) end
    local count=0
    while i<last and i<length(o) do
      if P.truth(P.eq(read(o,i),x)) then
        if mode=="__contains__" then return true end
        if mode=="index" then return i end
        if mode=="remove" then
          if i<length(o) then splice(o,i,i+1,"") end
          return N
        end
        count=count+1
      end
      i=i+1
    end
    if mode=="count" then return count end
    if mode=="__contains__" then return false end
    P.fail("ValueError","array."..mode.."(x): x not in array")
  end
  for _,mode in ipairs({"index","count","remove","__contains__"}) do
    bindMethod(mode,function(o,x,start,stop,...)
      if x==nil or (mode~="index" and start~=nil) or select("#",...)>0 then
        P.fail("TypeError",
          "array.array."..mode.."() takes "..(mode=="index" and "from 1 to 3 arguments" or "exactly one argument"))
      end
      return search(o,x,mode,start,stop)
    end)
  end
  for _,name in ipairs({"reverse","byteswap"}) do
    bindMethod(name,function(o)
      local t={}
      for i=1,length(o) do
        t[i]=name=="reverse" and chunk(o,length(o)-i) or chunk(o,i-1):reverse()
      end
      return replace(o,table.concat(t))
    end)
  end
end
return M
