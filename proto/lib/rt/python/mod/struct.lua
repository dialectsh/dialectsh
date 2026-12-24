-- SPDX-License-Identifier: MIT
-- Python imports struct for binary format parsing and packing with the binary field codec.
local helpers = R.need("python/mod/native-helpers")
local checkPositional = helpers.checkPositional
local raiseDirect = helpers.raiseDirect
local M = {}
function M.init(P, G)
  local ns={__module__="_struct"}
  G.Struct=P.class("Struct",{},ns)
  local function initialized(x)
    if not P.isinstance(x,G.Struct) then
      P.fail("TypeError", P.wrong_receiver("__init__","_struct.Struct",x))
    end
    if not x.size then P.fail("RuntimeError","Struct object is not initialized") end
    return x
  end
  ns.size = -1
  ns.__getattr__ = P.native_method(function(a)
    if a[2]=="format" then initialized(a[1]) end
    P.fail("AttributeError",a[2])
  end)
  ns.__repr__ = P.native_method(function(a)
    return "Struct("..P.repr(initialized(a[1]).attrs.format)..")"
  end)
  ns.__sizeof__ = P.native_method(function(a)
    local x = initialized(a[1])
    local bytes = 88
    for _,field in ipairs(x.fields) do
      if field.code~="x" and (field.text or field.count>0) then bytes = bytes+32 end
    end
    return bytes
  end)
  G.error=P.class("error",{P.builtins.Exception},{__module__="struct"})
  local function raiseStructError(s) raiseDirect(P, G.error, s) end
  local field=R.need("python/binary")(P,raiseStructError)
  local function compile(s)
    if P.kind(s)=="bytes" then s=s.raw
    elseif type(s)=="string" then s=P.codec.encode(s,"ascii") end
    if type(s)~="string" then P.fail("TypeError","Struct() argument 1 must be a str or bytes object") end
    if s:find("\0") then raiseStructError("embedded null character") end
    local prefix=s:match("^[@=<>!]")
    local native=not prefix or prefix=="@"
    local order=(prefix==">" or prefix=="!") and ">" or "<"
    local fields,size,args={},0,0
    local i=prefix and 2 or 1
    while i<=#s do
      if s:sub(i,i):match("%s") then i=i+1
      else
        local digits,c=s:match("^(%d*)(.?)",i)
        if c=="" then raiseStructError("repeat count given without format specifier") end
        i=i+#digits+1
        local count=tonumber(digits) or 1
        local f=field(c,native,order)
        local pad=native and -size%f.width or 0
        if math.type(count)~="integer" or size>math.maxinteger-pad or count>(math.maxinteger-size-pad)//f.width then
          raiseStructError("total struct size too long")
        end
        f.offset,f.count,f.pad=size+pad,count,pad
        size=f.offset+count*f.width
        f.text=c=="s" or c=="p"
        if c~="x" then args=args+(f.text and 1 or count) end
        fields[#fields+1]=f
      end
    end
    local obj=P.instance(G.Struct)
    obj.attrs.format,obj.attrs.size=s,size
    obj.fields,obj.size,obj.args=fields,size,args
    return obj
  end
  ns.__init__=P.native_method(function(a,k)
    local x=compile(P.bind_slots(a,k,2,{format=2})[2])
    local obj=a[1]
    obj.attrs.format,obj.attrs.size=x.attrs.format,x.size
    obj.fields,obj.size,obj.args=x.fields,x.size,x.args
    return P.none
  end)
  G.Struct.constructor=P.native(function(a,k) return compile(P.bind_slots(a,k,1,{format=1})[1]) end)
  G.calcsize=P.native(function(a,k)
    checkPositional(P, a, k, 1)
    return compile(a[1]).size
  end)
  local function check_count(obj,a,start)
    local count=#a-start+1
    if count~=obj.args then
      local name=start==2 and "pack" or "pack_into"
      raiseStructError(name.." expected "..obj.args.." items for packing (got "..count..")")
    end
  end
  local function pack(obj,a,start)
    if obj.size>0x10000000 then P.fail("MemoryError") end
    local out={}
    for _,f in ipairs(obj.fields) do
      local n,c=f.count,f.code
      if f.pad>0 then out[#out+1]=("\0"):rep(f.pad) end
      if c=="x" then out[#out+1]=("\0"):rep(n)
      elseif f.text then
        local v=P.payload(a[start])
        if not P.byte_kind(P.kind(v)) then raiseStructError("argument for '"..c.."' must be a bytes object") end
        local raw=v.raw
        if c=="p" and n>0 then raw=string.char(math.min(n-1,#raw,255))..raw end
        out[#out+1]=raw:sub(1,n)..("\0"):rep(math.max(0,n-#raw))
        start=start+1
      else
        for i=1,n do
          out[#out+1]=f.write(a[start])
          start=start+1
        end
      end
    end
    return table.concat(out)
  end
  local function unpack(obj,raw,offset)
    local out={}
    for _,f in ipairs(obj.fields) do
      local pos=offset+f.offset+1
      if f.text then
        local len=f.count
        if f.code=="p" and len>0 then
          pos,len=pos+1,math.min(raw:byte(pos),len-1)
        end
        out[#out+1]=P.bytes(raw:sub(pos,pos+len-1))
      elseif f.code~="x" then
        for i=1,f.count do
          out[#out+1]=f.read(raw,pos)
          pos=pos+f.width
        end
      end
    end
    return P.tuple(out)
  end
  local function offset(obj,s,index,write)
    local n,size=P.index(index),obj.size
    local verb=write and "pack" or "unpack"
    if n<0 then
      if n > -size then
        local reason=write and "no space to pack " or "not enough data to unpack "
        raiseStructError(reason..size.." bytes at offset "..n)
      end
      if n < -#s then raiseStructError("offset "..n.." out of range for "..#s.."-byte buffer") end
      return #s+n
    end
    if n>#s-size then
      local name=write and "pack_into" or "unpack_from"
      raiseStructError(name.." requires a buffer of at least "..P.repr(P.ints.add(n,size))
        .." bytes for "..verb.."ing "..size.." bytes at offset "..n
        .." (actual buffer size is "..#s..")")
    end
    return n
  end
  local methods={}
  function methods.pack(a)
    check_count(a[1],a,2)
    return P.bytes(pack(a[1],a,2))
  end
  function methods.unpack(a)
    local s=P.buffer(a[2])
    if #s~=a[1].size then raiseStructError("unpack requires a buffer of "..a[1].size.." bytes") end
    return unpack(a[1],s,0)
  end
  function methods.unpack_from(a)
    local s=P.buffer(a[2])
    return unpack(a[1],s,offset(a[1],s,a[3] or 0,false))
  end
  function methods.pack_into(a)
    local obj,buf=a[1],a[2]
    if #a<2 then raiseStructError("pack_into expected buffer argument") end
    if #a<3 then raiseStructError("pack_into expected offset argument") end
    check_count(obj,a,4)
    local s,data,base=P.buffer(buf),P.payload(buf),1
    if P.is_memoryview(buf) then data,base=buf.data,buf.offset end
    if data.tag~="bytearray" or buf.readonly then
      P.fail("TypeError","argument must be read-write bytes-like object, not "..P.typeof(buf).name)
    end
    local pos=base+offset(obj,s,a[3],true)
    local bytes=pack(obj,a,4)
    data.raw=data.raw:sub(1,pos-1)..bytes..data.raw:sub(pos+#bytes)
    return P.none
  end
  function methods.iter_unpack(a)
    local obj,buf,pos=a[1],a[2],0
    local size=#P.buffer(buf)
    if obj.size==0 then raiseStructError("cannot iteratively unpack with a struct of length 0") end
    if size%obj.size~=0 then raiseStructError("iterative unpacking requires a buffer of a multiple of "..obj.size.." bytes") end
    local view=P.call(P.builtins.memoryview,{buf},{})
    return P.iterator(function()
      if pos>=size then
        view=nil
        return nil
      end
      pos=pos+obj.size
      return unpack(obj,view.data.raw,view.offset-1+pos-obj.size)
    end)
  end
  for name,fn in pairs(methods) do
    local function bindFormatArgs(a,k)
      if name=="unpack_from" then return P.bind_slots(a,k,3,{buffer=2,offset=3}) end
      if #k>0 then P.bad_call(a, k, 0) end
      if (name=="unpack" or name=="iter_unpack") and #a~=2 then
        P.fail("TypeError",name.." expected 2 arguments, got "..#a)
      end
      return a
    end
    ns[name]=P.native_method(function(a,k)
      initialized(a[1])
      return fn(bindFormatArgs(a,k))
    end)
    G[name]=P.native(function(a,k)
      a=bindFormatArgs(a,k)
      a[1]=compile(a[1])
      return fn(a)
    end)
  end
end
return M
