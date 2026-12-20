-- SPDX-License-Identifier: MIT
-- Python imports uuid for UUID construction, parsing and formatting.
local function swap(s)
  return s:sub(1,4):reverse()..s:sub(5,6):reverse()..s:sub(7,8):reverse()..s:sub(9)
end
local function canonical(h)
  return table.concat({h:sub(1,8),h:sub(9,12),h:sub(13,16),h:sub(17,20),h:sub(21)},"-")
end
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local M = {}
function M.init(P, G)
  local H,I,N=R.need("python/stdlib")(P),P.ints,P.none
  local ns={__module__="uuid"}
  ns.__setattr__=P.native_method(function() P.fail("TypeError","UUID objects are immutable") end)
  local safety=P.dict()
  P.set(safety,"safe",0)
  P.set(safety,"unsafe",-1)
  P.set(safety,"unknown",N)
  G.SafeUUID=H.method(P.import_module("enum",0),"Enum","SafeUUID",safety)
  local unknown=P.attr(G.SafeUUID,"unknown")
  G.UUID=P.class("UUID",{},ns)
  G.RESERVED_NCS="reserved for NCS compatibility"
  G.RFC_4122="specified in RFC 4122"
  G.RESERVED_MICROSOFT="reserved for Microsoft compatibility"
  G.RESERVED_FUTURE="reserved for future definition"
  local function value(msg) P.fail("ValueError",msg) end
  local function integer(n,bytes,msg)
    n=P.wide_index(n)
    if I.cmp(n,0)<0 or I.bit_length(n)>bytes*8 then value(msg) end
    return P.buffer(H.method(n,"to_bytes",bytes,"big"))
  end
  local function parse(v)
    local count=0
    for i=1,5 do
      if v[i]==N then v[i]=nil end
      if v[i]~=nil then count=count+1 end
    end
    if count~=1 then P.fail("TypeError","one of the hex, bytes, bytes_le, fields, or int arguments must be given") end
    if v[1]~=nil then
      if type(v[1])~="string" then P.fail("AttributeError","'"..P.typeof(v[1]).name.."' object has no attribute 'replace'") end
      local s=v[1]:gsub("urn:",""):gsub("uuid:",""):gsub("^[{}]+",""):gsub("[{}]+$",""):gsub("%-","")
      if #s~=32 then value("badly formed hexadecimal UUID string") end
      if s:find("%X") then value("invalid literal for int() with base 16: "..P.repr(s)) end
      return (s:gsub("..",function(x) return string.char(tonumber(x,16)) end))
    end
    if v[2] or v[3] then
      if P.length(v[2] or v[3])~=16 then value("UUID byte string must have length 16") end
      local raw=P.buffer(v[2] or v[3])
      if #raw~=16 then value((v[2] and "bytes" or "bytes_le").." is not a 16-char string") end
      return v[2] and raw or swap(raw)
    end
    if v[4] then
      local fields=H.array(v[4])
      if #fields~=6 then value("fields is not a 6-tuple") end
      local out={}
      for i,w in ipairs({4,2,2,1,1,6}) do
        out[i]=integer(fields[i],w,"field "..i.." out of range")
      end
      return table.concat(out)
    end
    return integer(v[5],16,"int is out of range (need a 128-bit value)")
  end
  local function make(s,version,safe)
    if version~=nil and version~=N then
      version=P.index(version)
      if version<1 or version>5 then value("illegal version number") end
      s=s:sub(1,6)..string.char((s:byte(7)&15)|(version<<4))..s:sub(8,8)..string.char((s:byte(9)&63)|128)..s:sub(10)
    end
    local obj=P.instance(G.UUID)
    local t=obj.attrs
    t.is_safe=H.optional(safe,unknown)
    t.bytes,t.bytes_le=P.bytes(s),P.bytes(swap(s))
    t.hex=H.method(t.bytes,"hex")
    t.int=H.method(P.builtins.int,"from_bytes",t.bytes,"big")
    obj.text=canonical(t.hex)
    t.urn="urn:uuid:"..obj.text
    local a,b,c,d,e,f=string.unpack(">I4I2I2BBI6",s)
    t.fields=P.tuple({a,b,c,d,e,f})
    t.time_low,t.time_mid,t.time_hi_version=a,b,c
    t.clock_seq_hi_variant,t.clock_seq_low,t.node=d,e,f
    t.clock_seq=((d&63)<<8)|e
    t.time=((c&4095)<<48)|(b<<32)|a
    t.variant=d<128 and G.RESERVED_NCS or d<192 and G.RFC_4122 or d<224 and G.RESERVED_MICROSOFT or G.RESERVED_FUTURE
    t.version=t.variant==G.RFC_4122 and c>>12 or N
    return obj
  end
  G.UUID.constructor=P.native(function(a,k)
    local v=P.bind_slots(a,k,6,{hex=1,bytes=2,bytes_le=3,fields=4,int=5,version=6,is_safe=7})
    return make(parse(v),v[6],v[7])
  end)
  ns.__getstate__=P.native_method(function(a)
    local out=P.dict()
    P.set(out,"int",a[1].attrs.int)
    local safe=a[1].attrs.is_safe
    if safe~=unknown then P.set(out,"is_safe",P.attr(safe,"value")) end
    return out
  end)
  ns.__setstate__=P.native_method(function(a)
    local safe=P.lookup(a[2],"is_safe")
    local obj=make(integer(P.get(a[2],"int"),16,"invalid UUID"))
    if safe~=nil then obj.attrs.is_safe=H.call(G.SafeUUID,safe) end
    a[1].attrs,a[1].text=obj.attrs,obj.text
    return N
  end)
  ns.__copy__=P.native_method(function(a) return make(P.buffer(a[1].attrs.bytes),nil,a[1].attrs.is_safe) end)
  ns.__deepcopy__=ns.__copy__
  ns.__str__=P.native_method(function(a) return a[1].text end)
  ns.__repr__=P.native_method(function(a) return "UUID('"..(a[1].text or "").."')" end)
  ns.__int__=P.native_method(function(a) return a[1].attrs.int end)
  ns.__hash__=P.native_method(function(a) return H.call(P.builtins.hash,a[1].attrs.int) end)
  for key,op in pairs({eq="Eq",lt="Lt",le="LtE",gt="Gt",ge="GtE"}) do
    ns["__"..key.."__"]=P.native_method(function(a)
      if P.typeof(a[2])~=G.UUID then return P.notimpl end
      return P.compare(op,a[1].text,a[2].text)
    end)
  end
  G._GETTERS=P.list({})
  G._has_stable_extractable_node=false
  G._generate_time_safe=N
  for _,name in ipairs({"arp","ip","netstat","lanscan","ifconfig","unix","windll"}) do
    G["_"..name.."_getnode"]=P.native(function() return N end)
  end
  G._random_getnode=P.native(function()
    local bytes=H.method(P.import_module("os",0),"urandom",6)
    return string.unpack(">I6",P.buffer(bytes)) | (1<<40)
  end)
  local node
  G.getnode=P.native(function(a,k)
    checkPositional(P, a, k, 0)
    node=node or H.call(G._random_getnode)
    return node
  end)
  for version,alg in pairs({[3]="md5",[5]="sha1"}) do
    G["uuid"..version]=P.native(function(a,k)
      local v=P.bind_slots(a,k,2,{namespace=1,name=2})
      local name=type(v[2])=="string" and v[2] or P.buffer(v[2])
      local data=P.buffer(P.attr(v[1],"bytes"))..name
      local hash=H.method(P.import_module("hashlib",0),alg,P.bytes(data))
      return make(P.buffer(H.method(hash,"digest")):sub(1,16),version)
    end)
  end
  G._last_timestamp=N
  G.uuid1=P.native(function(a,k)
    local v=P.bind_slots(a,k,2,{node=1,clock_seq=2})
    local id,seq=v[1],v[2]
    if id~=nil and id~=N then
      id=P.index(id)
      if id<0 or id>=1<<48 then value("field 6 out of range") end
    end
    if seq~=nil and seq~=N then seq=P.index(seq) end
    local stamp=H.method(P.import_module("time",0),"time_ns")//100+0x01b21dd213814000
    if G._last_timestamp~=N then stamp=math.max(stamp,G._last_timestamp+1) end
    if seq==nil or seq==N then seq=H.method(P.import_module("random",0),"getrandbits",14) end
    if id==nil or id==N then id=H.call(G.getnode) end
    local bytes=string.pack(">I4I2I2I2I6",stamp&0xffffffff,(stamp>>32)&65535,(stamp>>48)&4095,seq&16383,id)
    G._last_timestamp=stamp
    return make(bytes,1)
  end)
  G.uuid4=P.native(function(a,k)
    checkPositional(P, a, k, 0)
    return make(P.buffer(H.method(P.import_name("os",nil,0),"urandom",16)),4)
  end)
  for name,id in pairs({DNS="10",URL="11",OID="12",X500="14"}) do
    G["NAMESPACE_"..name]=H.call(G.UUID,"6ba7b8"..id.."-9dad-11d1-80b4-00c04fd430c8")
  end
  G.main=P.native(function(a,k)
    checkPositional(P, a, k, 0)
    local parser=H.method(P.import_module("argparse",0),"ArgumentParser")
    local add=P.attr(parser,"add_argument")
    P.call(add,{"-u","--uuid"},{{"choices",P.list({"uuid1","uuid3","uuid4","uuid5"})},{"default","uuid4"}})
    H.call(add,"-n","--namespace")
    H.call(add,"-N","--name")
    local args=H.method(parser,"parse_args")
    local alg=P.attr(args,"uuid")
    if alg=="uuid3" or alg=="uuid5" then
      local space,name=P.attr(args,"namespace"),P.attr(args,"name")
      if space==N or name==N then H.method(parser,"error","Incorrect number of arguments. Namespace and name are required.") end
      if space:sub(1,1)=="@" then
        space=G["NAMESPACE_"..space:sub(2):upper()]
        if not space then H.method(parser,"error","unknown namespace") end
      else space=H.call(G.UUID,space) end
      return H.call(P.builtins.print,H.call(G[alg],space,name))
    end
    return H.call(P.builtins.print,H.call(G[alg]))
  end)
end
return M
