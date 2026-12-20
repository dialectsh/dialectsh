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
    if n>0x10ffff then P.fail("ValueError") end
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
    if select("#",...)>0 then P.fail("TypeError") end
    init(o,c,"")
    if v~=nil then
      if P.byte_kind(P.kind(v)) then return frombytes(o,v) end
      if type(v)=="string" and o.field~=unicode then P.fail("TypeError","cannot use a str to initialize an array with typecode '"..c.."'") end
      extend(o,v)
    end
    return N
  end)
  bindMethod("__len__",length)
  bindMethod("__iter__",function(o)
    local i=0
    return P.iterator(function()
      if not o or i>=length(o) then
        o=nil
        return nil
      end
      i=i+1
      return read(o,i-1)
    end)
  end)
  bindMethod("frombytes",frombytes)
  bindMethod("tobytes",function(o) return P.bytes(o.storage.raw) end)
  bindMethod("append",function(o,x) return add(o,o.field.write(x)) end)
  bindMethod("extend",function(o,v)
    if array(v) then same(o,v) end
    return extend(o,v)
  end)
  bindMethod("fromlist",function(o,v)
    if P.kind(P.payload(v))~="list" then P.fail("TypeError","arg must be list") end
    return extend(o,v)
  end)
  bindMethod("fromunicode",function(o,v)
    if o.field~=unicode or type(v)~="string" then P.fail("ValueError") end
    return extend(o,v)
  end)
  local function values(o)
    local t={}
    for i=0,length(o)-1 do t[i+1]=read(o,i) end
    return t
  end
  local function list(o) return P.list(values(o)) end
  bindMethod("tolist",list)
  bindMethod("tounicode",function(o)
    if o.field~=unicode then P.fail("ValueError") end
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
      return P.compare(op,list(o),list(v))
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
    local i=P.position(o,k,"pop index out of range")
    local x=read(o,i-1)
    splice(o,i-1,i,"")
    return x
  end)
  bindMethod("count",function(o,x) return H.method(list(o),"count",x) end)
  bindMethod("index",function(o,...) return H.method(list(o),"index",...) end)
  bindMethod("remove",function(o,x) return assign(o,H.method(list(o),"index",x)) end)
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
