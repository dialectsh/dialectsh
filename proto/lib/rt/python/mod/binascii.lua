-- SPDX-License-Identifier: MIT
-- Python imports binascii for binary-to-text conversion and checksums.
local crc = {}
for i=0,255 do
  local x = i
  for j=1,8 do x = (x>>1) ~ (x&1==1 and 0xedb88320 or 0) end
  crc[i] = x
end
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local M = {}
function M.init(P, G)
  G.Error = P.class("Error",{P.builtins.ValueError},{__module__="binascii"})
  G.Incomplete = P.class("Incomplete",{P.builtins.Exception},{__module__="binascii"})
  local C = R.need("python/radix")(P,G.Error)
  G.crc32 = P.native(function(a)
    local s,x = P.buffer(a[1]),P.ints.mod(P.wide_index(a[2] or 0),0x100000000) ~ 0xffffffff
    for i=1,#s do x = (x>>8) ~ crc[(x ~ s:byte(i))&255] end
    return x ~ 0xffffffff
  end)
  G.hexlify = P.native(function(a,k)
    return P.bytes(P.method_tables.bytes.hex(P.bytes(P.buffer(a[1])),{table.unpack(a,2)},k))
  end)
  G.unhexlify = P.native(function(a)
    local s = C.ascii(a[1])
    if #s%2~=0 then C.fail("Odd-length string") end
    if s:find("%X") then C.fail("Non-hexadecimal digit found") end
    return P.bytes((s:gsub("..",function(x) return string.char(tonumber(x,16)) end)))
  end)
  G.a2b_hex,G.b2a_hex = G.unhexlify,G.hexlify
  G.b2a_base64 = P.native(function(a,k)
    local v = P.bind_slots(a,k,2,{data=1,newline=2})
    local tail = v[2]==nil or P.truth(v[2])
    return P.bytes(C.encode(P.buffer(v[1]),C.b64,6,4)..(tail and "\n" or ""))
  end)
  G.a2b_base64 = P.native(function(a,k)
    local v = P.bind_slots(a,k,2,{data=1,strict_mode=2})
    return C.decode(C.ascii(v[1]),C.b64,6,P.truth(v[2] or false))
  end)
  G.crc_hqx=P.native(function(a,k)
    checkPositional(P, a, k, 2)
    local x=P.ints.mod(P.wide_index(a[2]),65536)
    for c in P.buffer(a[1]):gmatch(".") do
      x=x ~ (c:byte()<<8)
      for i=1,8 do x=((x<<1) ~ (x>=32768 and 0x1021 or 0)) & 65535 end
    end
    return x
  end)
  G.b2a_uu=P.native(function(a,k)
    local v=P.bind_slots(a,k,1,{backtick=2})
    local s,tick=P.buffer(v[1]),P.truth(v[2] or false)
    if #s>45 then C.fail("At most 45 bytes at once") end
    local function digit(n)
      n=n&63
      return string.char(n==0 and tick and 96 or n+32)
    end
    local out={digit(#s)}
    for i=1,#s,3 do
      local x,y,z=s:byte(i,i+2)
      local n=x<<16 | (y or 0)<<8 | (z or 0)
      for j=18,0,-6 do out[#out+1]=digit(n>>j) end
    end
    return P.bytes(table.concat(out).."\n")
  end)
  G.a2b_uu=P.native(function(a,k)
    checkPositional(P, a, k, 1)
    local s=C.ascii(a[1])
    if s=="" then C.fail("Missing length byte") end
    local len=(s:byte()-32)&63
    local out,x,bits,i={},0,0,2
    while #out<len do
      local n=s:byte(i) or 32
      if n==10 or n==13 then n=32 end
      if n<32 or n>96 then C.fail("Illegal char") end
      x,bits,i=x<<6 | ((n-32)&63),bits+6,i+1
      if bits>=8 then
        bits=bits-8
        out[#out+1]=string.char((x>>bits)&255)
      end
    end
    if s:find("[^ `\r\n]",i) then C.fail("Trailing garbage") end
    return P.bytes(table.concat(out))
  end)
  G.a2b_qp=P.native(function(a,k)
    local v=P.bind_slots(a,k,2,{data=1,header=2})
    local s,header=C.ascii(v[1]),P.truth(v[2] or false)
    local out,i={},1
    while i<=#s do
      local c=s:sub(i,i)
      i=i+1
      if c=="=" then
        local d=s:sub(i,i)
        if d=="" then break
        elseif d=="\r" or d=="\n" then
          i=(s:find("\n",i,true) or #s)+1
          c=""
        elseif d=="=" then i=i+1
        elseif s:match("^%x%x",i) then
          c=string.char(tonumber(s:sub(i,i+1),16))
          i=i+2
        end
      elseif header and c=="_" then c=" " end
      out[#out+1]=c
    end
    return P.bytes(table.concat(out))
  end)
  G.b2a_qp=P.native(function(a,k)
    local v=P.bind_slots(a,k,4,{data=1,quotetabs=2,istext=3,header=4})
    local s,tabs=P.buffer(v[1]),P.truth(v[2] or false)
    local text,header=v[3]==nil or P.truth(v[3]),P.truth(v[4] or false)
    local nl=s:match("^[^\n]*\r\n") and "\r\n" or "\n"
    if text then s=s:gsub("\r\n","\n") end
    local out,col={},0
    for i=1,#s do
      local c=s:sub(i,i)
      local last=i==#s or text and s:byte(i+1)==10
      if text and c=="\n" then
        out[#out+1],col=nl,0
      else
        local quote=c=="=" or c:byte()>126 or c:byte()<32 or header and c=="_"
        if c==" " or c=="\t" then quote=tabs or last end
        if text and c=="\r" then quote=false end
        if c=="." and col==0 and (last or s:byte(i+1)==0 or s:byte(i+1)==13) then quote=true end
        if quote then c=string.format("=%02X",c:byte())
        elseif header and c==" " then c="_" end
        if col+#c>75 and (#c>1 or not last) then
          out[#out+1],col="="..nl,0
        end
        out[#out+1],col=c,col+#c
      end
    end
    return P.bytes(table.concat(out))
  end)
end
return M
