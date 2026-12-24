-- SPDX-License-Identifier: MIT
-- Python imports hashlib for hash constructors and incremental digest objects.
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local function input(x)
    if type(x)=="string" then P.fail("TypeError","Strings must be encoded before hashing") end
    return P.buffer(x)
  end
  local names={}
  local function arguments(a,k,slot,options)
    local data,legacy,unknown
    for _,pair in ipairs(k) do
      local key=pair[1]
      if key=="data" then data=true
      elseif key=="string" then legacy=true
      elseif not options[key] then unknown=unknown or key end
    end
    if data and a[slot]~=nil then P.fail("TypeError","argument given by name ('data') and position") end
    if unknown then P.fail("TypeError","got an unexpected keyword argument '"..unknown.."'") end
    if legacy and (data or a[slot]~=nil) then
      P.fail("TypeError","'data' and 'string' are mutually exclusive and support for 'string' keyword parameter is slated for removal in a future version.")
    end
    options.data,options.string=slot,slot
    return P.bind_slots(a,k,slot,options)
  end
  for name,size in pairs({md5=16,sha1=20,sha224=28,sha256=32,sha384=48,sha512=64}) do
    names[#names+1]=name
    local init,update,copy,digest,block=R.need("python/digest")(name,size)
    local ns={name=name,digest_size=size,block_size=block,__module__="_hashlib"}
    local cls=H.class("HASH",ns)
    ns.__repr__=P.native_method(function() return "<"..name.." HASH object>" end)
    ns.update=P.native_method(function(a)
      update(a[1],input(a[2]))
      return P.none
    end)
    ns.copy=P.native_method(function(a) return copy(a[1],P.instance(cls)) end)
    ns.digest=P.native_method(function(a) return P.bytes(digest(a[1])) end)
    ns.hexdigest=P.native_method(function(a) return H.method(P.bytes(digest(a[1])),"hex") end)
    G[name]=P.native(function(a,k)
      local v=arguments(a,k,1,{usedforsecurity=2})
      if v[2]~=nil then P.truth(v[2]) end
      local obj=P.instance(cls)
      obj.count,obj.tail,obj.state=0,"",init(name)
      if v[1]~=nil then update(obj,input(v[1])) end
      return obj
    end)
  end
  local keccak=R.need("keccak")
  local blake=R.need("python/blake2")
  local sizes={sha3_224=28,sha3_256=32,sha3_384=48,sha3_512=64,shake_128=0,shake_256=0,blake2b=64,blake2s=32}
  for name,size in pairs(sizes) do
    names[#names+1]=name
    local shake,isblake=size==0,name:sub(1,5)=="blake"
    local rate=shake and (name=="shake_128" and 168 or 136) or 200-size*2
    local ns={name=name,block_size=isblake and size*2 or rate}
    local cls=H.class(name,ns)
    ns.__repr__=P.native_method(function() return "<"..name.." HASH object>" end)
    ns.update=P.native_method(function(a,k)
      checkPositional(P, a, k, 2)
      local data=input(a[2])
      local parts=a[1].parts
      parts[#parts+1]=data
      return P.none
    end)
    ns.copy=P.native_method(function(a,k)
      checkPositional(P, a, k, 1)
      local obj=P.instance(cls)
      obj.parts,obj.hash={table.concat(a[1].parts)},a[1].hash
      obj.attrs.digest_size=a[1].attrs.digest_size
      return obj
    end)
    local function digest(a,k)
      local length=size
      if shake then
        length=P.index(P.bind_slots(a,k,2,{length=2})[2])
        if length>0x1fffffff then P.fail("OverflowError","digest bit length exceeds 32 bits") end
        if length<0 then P.fail("ValueError","length must be non-negative") end
      else
        checkPositional(P, a, k, 1)
      end
      local data=table.concat(a[1].parts)
      if isblake then return P.bytes(a[1].hash(data)) end
      return P.bytes(keccak(data,rate,length,shake))
    end
    ns.digest=P.native_method(digest)
    ns.hexdigest=P.native_method(function(a,k) return H.method(digest(a,k),"hex") end)
    G[name]=P.native(function(a,k)
      local options={digest_size=2,key=3,salt=4,person=5,fanout=6,depth=7,leaf_size=8,node_offset=9,
        node_depth=10,inner_size=11,last_node=12,usedforsecurity=13}
      local v
      if isblake then v=arguments(a,k,1,options)
      else v=arguments(a,k,1,{usedforsecurity=13}) end
      if v[13]~=nil then P.truth(v[13]) end
      local obj=P.instance(cls)
      obj.parts={v[1]~=nil and input(v[1]) or ""}
      obj.attrs.digest_size=size
      if isblake then obj.attrs.digest_size,obj.hash=blake(P,name=="blake2b",v) end
      return obj
    end)
  end
  G.file_digest=P.native(function(a,k)
    local v=P.bind_slots(a,k,2,{fileobj=1,digest=2,_bufsize=3})
    local file,alg=v[1],v[2]
    local size=P.index(H.optional(v[3],262144))
    if size<=0 then P.fail("ValueError","invalid buffer size") end
    local h=type(alg)=="string" and H.call(G.new,alg) or H.call(alg)
    if P.isinstance(file,P.BytesIO) then
      H.method(h,"update",H.method(file,"getvalue"))
      return h
    end
    if H.get(file,"readable")==P.none or not P.truth(H.method(file,"readable")) then
      P.fail("ValueError","not a readable binary file")
    end
    if type(file)=="table" and file.stream and file.stream.binary then
      while true do
        local chunk=H.method(file,"read",size)
        if #P.buffer(chunk)==0 then break end
        H.method(h,"update",chunk)
      end
    else
      if H.get(file,"readinto")==P.none then P.fail("ValueError","not a binary file") end
      local buf=H.call(P.builtins.bytearray,size)
      while true do
        local n=H.method(file,"readinto",buf)
        if n==P.none then P.fail("BlockingIOError", "I/O operation would block.") end
        n=P.index(n)
        if n==0 then break end
        if n<0 or n>size then P.fail("ValueError", "readinto returned invalid length") end
        H.method(h,"update",P.bytes(P.buffer(buf):sub(1,n)))
      end
    end
    return h
  end)
  G.algorithms_available=H.call(P.builtins.set,P.list(names))
  G.algorithms_guaranteed=H.call(P.builtins.set,P.list(names))
  local constructors=P.dict()
  local known={}
  G.__builtin_constructor_cache=constructors
  for _,name in ipairs(names) do
    G[name].function_name=name
    known[name]=G[name]
    P.set(constructors,name,G[name])
    P.set(constructors,name:upper(),G[name])
  end
  local function constructor(name)
    if type(name)~="string" then P.fail("TypeError", P.must_be("name","str",name)) end
    local f=P.lookup(constructors,name) or P.lookup(constructors,name:lower()) or known[name:lower()]
    if not f then P.fail("ValueError","unsupported hash type "..name) end
    return f
  end
  G.__get_builtin_constructor=P.native(function(a) return constructor(a[1]) end)
  G.new=P.native(function(a,k)
    local v=arguments(a,k,2,{name=1,usedforsecurity=3})
    if v[3]~=nil then P.truth(v[3]) end
    if type(v[1])~="string" then
      P.fail("TypeError",
        v[1]==nil and "new() missing required argument 'name' (pos 1)" or P.must_be("new() argument 'name'","str",v[1]))
    end
    local name=v[1]:lower():gsub("^sha%-","sha")
    return P.call(constructor(name),{v[2]},{})
  end)
end
return M
