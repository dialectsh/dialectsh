-- SPDX-License-Identifier: MIT
-- Python imports marshal for binary value encoding and decoding.
local M = {}
function M.init(P, G)
  local fn = R.need("python/nativeargs")(P)
  local I,N = P.ints,P.none
  G.version = 4
  local function invalid()
    P.fail("ValueError","unmarshallable object")
  end
  local function check(depth)
    if depth > 500 then P.fail("ValueError","object too deeply nested to marshal") end
  end
  local function word(n) return string.pack("<i4",n) end
  local function long(x)
    local parts = {}
    local hex = I.digits(x,16,false)
    local buffer,bits = 0,0
    for i = #hex,1,-1 do
      buffer = buffer | (tonumber(hex:sub(i,i),16) << bits)
      bits = bits+4
      if bits >= 15 then
        parts[#parts+1] = string.pack("<I2",buffer & 32767)
        buffer,bits = buffer >> 15,bits-15
      end
    end
    if buffer > 0 then parts[#parts+1] = string.pack("<I2",buffer) end
    return word(I.negative(x) and -#parts or #parts) .. table.concat(parts)
  end
  local function dumps(value,version,allow)
    allow = allow == nil or P.truth(allow)
    if version == nil then version = 4 end
    version = P.index(version)
    local out,refs,count = {},{},0
    local function emit(s) out[#out+1] = s end
    local function floating(x)
      if version >= 2 then return string.pack("<d",P.write_float(x)) end
      return string.pack("s1",string.format("%.17g",x))
    end
    local function write(x,depth)
      check(depth)
      if x == N then return emit("N") end
      if x == true then return emit("T") end
      if x == false then return emit("F") end
      if x == P.builtins.Ellipsis then return emit(".") end
      if x == P.builtins.StopIteration then return emit("S") end
      local k,flag = P.kind(x),0
      if version >= 3 and type(x) == "table" then
        if refs[x] then return emit("r"..word(refs[x])) end
        refs[x],count,flag = count,count+1,128
      end
      local function tag(c) emit(string.char(c:byte() | flag)) end
      if k == "number" then
        if not I.isint(x) then
          tag(version >= 2 and "g" or "f")
          emit(floating(x))
        elseif type(x) == "number" and x >= -2147483648 and x <= 2147483647 then
          tag("i")
          emit(word(x))
        else
          tag("l")
          emit(long(x))
        end
      elseif k == "instance" and x.cls == P.builtins.complex then
        tag(version >= 2 and "y" or "x")
        emit(floating(x.real)..floating(x.imag))
      elseif k == "code" then
        if not allow then P.fail("ValueError","marshalling code objects is disallowed") end
        tag("c")
        R.need("python/marshal_code").write(P,x,emit,write,depth+1,invalid)
      elseif k == "string" or k == "bytes" or k == "bytearray" or P.is_memoryview(x) then
        local c = "s"
        if k ~= "string" then x = P.buffer(x)
        elseif version >= 4 and not x:find("[\128-\255]") then c = #x < 256 and "z" or "a"
        else c = "u" end
        tag(c)
        emit(c == "z" and string.char(#x) or word(#x))
        emit(x)
      elseif k == "dict" then
        tag("{")
        for key in P.iter(x) do
          write(key,depth+1)
          write(P.get(x,key),depth+1)
        end
        emit("0")
      elseif k == "list" or k == "tuple" or k == "set" or k == "frozenset" then
        local short = k == "tuple" and version >= 4 and x.n < 256
        tag(short and ")" or ({list="[",tuple="(",set="<",frozenset=">"})[k])
        emit(short and string.char(x.n) or word(x.n))
        for item in P.iter(x) do write(item,depth+1) end
      else invalid() end
    end
    write(value,0)
    return P.bytes(table.concat(out))
  end

  local function loads(data,allow)
    local k = P.kind(data)
    if k ~= "bytes" and k ~= "bytearray" then
      P.fail("TypeError", "a bytes-like object is required, not '"..P.type_name(data).."'")
    end
    allow = allow == nil or P.truth(allow)
    local raw,pos,refs = data.raw,1,{}
    local function bad() P.fail("ValueError","bad marshal data") end
    local function take(n)
      if n < 0 then bad() end
      if n > #raw-pos+1 then P.fail("EOFError","marshal data too short") end
      pos = pos+n
      return raw:sub(pos-n,pos-1)
    end
    local function byte() return take(1):byte() end
    local function int() return (string.unpack("<i4",take(4))) end
    local function floating(binary)
      if binary then return P.read_float(string.unpack("<d",take(8))) end
      return P.call(P.builtins.float,{take(byte())},{})
    end
    local function readlong()
      local n = int()
      if math.abs(n) > 69906 then bad() end
      local digits = take(math.abs(n)*2)
      local parts,buffer,bits = {},0,0
      for i = #digits-1,1,-2 do
        local d = string.unpack("<I2",digits,i)
        if d >= 32768 then bad() end
        buffer,bits = (buffer << 15) | d,bits+15
        while bits >= 4 do
          bits = bits-4
          parts[#parts+1] = string.format("%x",buffer >> bits)
          buffer = buffer & ((1 << bits)-1)
        end
      end
      local x = #parts > 0 and I.parse(table.concat(parts),16,false,bad) or 0
      x = I.add(I.shift(x,bits,true),buffer)
      return n < 0 and I.neg(x) or x
    end
    local function read(depth,container)
      check(depth)
      local b = byte()
      local c = string.char(b & 127)
      local slot
      if b >= 128 then
        slot = #refs+1
        refs[slot] = false
      end
      local function save(v)
        if slot then refs[slot] = v end
        return v
      end
      if c == "0" then P.fail("TypeError","NULL object in marshal data for "..(container or "object")) end
      if c == "r" then return refs[int()+1] or bad() end
      if c == "N" then return N end
      if c == "F" then return false end
      if c == "T" then return true end
      if c == "." then return P.builtins.Ellipsis end
      if c == "S" then return P.builtins.StopIteration end
      if c == "i" then return save(int()) end
      if c == "l" then return save(readlong()) end
      if c == "g" or c == "f" then return save(floating(c == "g")) end
      if c == "y" or c == "x" then return save(P.complex(floating(c == "y"),floating(c == "y"))) end
      if c == "s" then return save(P.bytes(take(int()))) end
      if c:find("[zaAZut]") then
        local s = take((c == "z" or c == "Z") and byte() or int())
        if not utf8.len(s,1,-1,true) then bad() end
        return save(s)
      end
      if c == "{" then
        local d = save(P.dict())
        while raw:sub(pos,pos) ~= "0" do
          local key = read(depth+1)
          if raw:sub(pos,pos) == "0" then pos = pos+1
          else P.set(d,key,read(depth+1)) end
        end
        pos = pos+1
        return d
      end
      if c:find("[()<%[>]") then
        local n = c == ")" and byte() or int()
        if n < 0 then bad() end
        local set = c == "<" or c == ">"
        local name = set and "set" or c == "[" and "list" or "tuple"
        if name == "tuple" and n == 0 then return save(P.tuple({})) end
        -- A recursive tuple needs private storage before decoding its items.
        local obj = set and P.setof({}) or {tag=name,data={},n=0}
        if c ~= ">" then save(obj) end
        for i = 1,n do
          local item = read(depth+1,name)
          if set then P.push(obj,item)
          else obj.data[i],obj.n = item,i end
        end
        if c == ">" then obj.tag = "frozenset" end
        return save(obj)
      end
      if c == "c" then
        if not allow then P.fail("ValueError","unmarshalling code objects is disallowed") end
        return save(R.need("python/marshal_code").read(P,int,read,depth+1,bad))
      end
      bad()
    end
    return read(0)
  end
  G.dumps = fn({"value","version","allow_code"},1,dumps,2,2)
  G.loads = fn({"bytes","allow_code"},1,loads,1,1)
end
return M
