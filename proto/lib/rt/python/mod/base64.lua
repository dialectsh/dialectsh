-- SPDX-License-Identifier: MIT
-- Python imports base64 for base encodings and decoding.
local function base85(P,G,C,ascii,z85)
  local alphabet = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz!#$%&()*+-;<=>?@^_`{|}~"
  if z85 then alphabet="0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ.-:+=^!/*?&<>()[]{}@%$#" end
  local name = z85 and "z85" or ascii and "a85" or "b85"
  local function char(i)
    if ascii then return string.char(33+i) end
    return alphabet:sub(i+1,i+1)
  end
  G[name.."encode"] = P.native(function(a,k)
    local opts=ascii and {b=1,pad=2,foldspaces=3,wrapcol=4,adobe=5} or {b=1,pad=2}
    local v=P.bind_slots(a,k,ascii and 1 or 2,opts)
    for _,i in ipairs({2,3,5}) do v[i]=P.truth(v[i] or false) end
    if v[4]~=nil then v[4]=P.index(v[4]) end
    local s,out = P.buffer(v[1]),{}
    for i=1,#s,4 do
      local part = s:sub(i,i+3)
      local n = string.unpack(">I4",part..("\0"):rep(4-#part))
      local full = #part==4 or v[2]
      if ascii and full and n==0 then out[#out+1]="z"
      elseif ascii and full and v[3] and n==0x20202020 then out[#out+1]="y"
      else
        local group = ""
        for j=1,5 do
          group = char(n%85)..group
          n = n//85
        end
        out[#out+1] = full and group or group:sub(1,#part+1)
      end
    end
    local data = (v[5] and "<~" or "")..table.concat(out)
    if v[4] and v[4]>0 then
      local lines,w = {},math.max(v[4],v[5] and 2 or 1)
      for i=1,#data,w do lines[#lines+1]=data:sub(i,i+w-1) end
      if v[5] and #lines>0 and #lines[#lines]+2>w then lines[#lines+1]="" end
      data = table.concat(lines,"\n")
    end
    return P.bytes(data..(v[5] and "~>" or ""))
  end)
  G[name.."decode"] = P.native(function(a,k)
    local opts=ascii and {b=1,foldspaces=2,adobe=3,ignorechars=4} or {b=1}
    local v=P.bind_slots(a,k,1,opts)
    v[2],v[3]=P.truth(v[2] or false),P.truth(v[3] or false)
    local s = C.ascii(v[1])
    local ignore = v[4] and P.buffer(v[4]) or " \t\n\r\v"
    if v[3] then
      if s:sub(-2)~="~>" then P.fail("ValueError", "Ascii85 encoded byte sequences must end with b'~>'") end
      s = s:sub(1,-3):gsub("^<~","")
    end
    local out,n,j = {},0,0
    local function flush()
      local len = j-1
      for i=j+1,5 do n=n*85+84 end
      if n>0xffffffff then P.fail("ValueError","Ascii85 overflow") end
      out[#out+1]=string.pack(">I4",n):sub(1,len)
      n,j=0,0
    end
    for i=1,#s do
      local c=s:sub(i,i)
      local index = ascii and c:byte()-32 or alphabet:find(c,1,true)
      if index and index>=1 and index<=85 then
        n,j=n*85+index-1,j+1
        if j==5 then flush() end
      elseif ascii and (c=="z" or c=="y" and v[2]) then
        if j>0 then P.fail("ValueError", "'"..c.."' inside Ascii85 5-tuple") end
        out[#out+1]=(c=="z" and "\0" or " "):rep(4)
      elseif not ascii or not ignore:find(c,1,true) then P.fail("ValueError","bad base85 character at position "..(i-1)) end
    end
    if j>0 then flush() end
    return P.bytes(table.concat(out))
  end)
end

local M = {}
function M.init(P, G)
  local B = P.import_name("binascii",nil,0)
  G.binascii = B
  local C = R.need("python/radix")(P,P.attr(B,"Error"))
  local function alt(x,decode)
    if x==nil or x==P.none then return end
    local s=decode and C.ascii(x) or P.buffer(x)
    if #s~=2 then P.fail("AssertionError",P.repr(x)) end
    return s
  end
  local function encode(s,x)
    local data=C.encode(P.buffer(s),C.b64,6,4)
    if x then data=data:gsub(".",{["+"]=x:sub(1,1),["/"]=x:sub(2)}) end
    return P.bytes(data)
  end
  local function decode(s,x,strict)
    local data=C.ascii(s)
    if x then data=data:gsub(".",{[x:sub(1,1)]="+",[x:sub(2)]="/"}) end
    return C.decode(data,C.b64,6,P.truth(strict or false))
  end
  G.b64encode=P.native(function(a,k)
    local v=P.bind_slots(a,k,2,{s=1,altchars=2})
    return encode(v[1],alt(v[2]))
  end)
  G.b64decode=P.native(function(a,k)
    local v=P.bind_slots(a,k,3,{s=1,altchars=2,validate=3})
    return decode(v[1],alt(v[2],true),v[3])
  end)
  G.standard_b64encode,G.standard_b64decode=G.b64encode,G.b64decode
  G.urlsafe_b64encode=P.native(function(a) return encode(a[1],"-_") end)
  G.urlsafe_b64decode=P.native(function(a) return decode(a[1],"-_") end)
  local function legacy(x)
    if P.is_memoryview(x) and (#x.shape~=1 or P.attr(x,"itemsize")~=1) then
      P.fail("TypeError", "expected single byte elements, not 'I' from memoryview")
    end
    return P.buffer(x)
  end
  local H=R.need("python/stdlib")(P)
  for _,name in ipairs({"encode","decode"}) do
    G[name]=P.native(function(a,k)
      local v=P.bind_slots(a,k,2,{input=1,output=2})
      local write=P.attr(v[2],"write")
      local raw=H.method(v[1],"read")
      H.call(write,H.call(G[name.."bytes"],raw))
      return P.none
    end)
  end
  G.encodebytes=P.native(function(a)
    local s,out=legacy(a[1]),{}
    for i=1,#s,57 do out[#out+1]=C.encode(s:sub(i,i+56),C.b64,6,4).."\n" end
    return P.bytes(table.concat(out))
  end)
  G.decodebytes=P.native(function(a) return C.decode(legacy(a[1]),C.b64,6,false) end)
  G.b16encode=P.native(function(a) return P.bytes(C.encode(P.buffer(a[1]),"0123456789ABCDEF",4,2)) end)
  G.b16decode=P.native(function(a,k)
    local v=P.bind_slots(a,k,2,{s=1,casefold=2})
    local s=C.ascii(v[1])
    if P.truth(v[2] or false) then s=s:upper() end
    if s:find("[^0-9A-F]") then C.fail("Non-base16 digit found") end
    return P.call(P.attr(B,"unhexlify"),{s},{})
  end)
  for name,alphabet in pairs({b32="ABCDEFGHIJKLMNOPQRSTUVWXYZ234567",b32hex="0123456789ABCDEFGHIJKLMNOPQRSTUV"}) do
    G[name.."encode"]=P.native(function(a) return P.bytes(C.encode(P.buffer(a[1]),alphabet,5,8)) end)
    G[name.."decode"]=P.native(function(a,k)
      local v=P.bind_slots(a,k,3,{s=1,casefold=2,map01=3})
      local s=C.ascii(v[1])
      if #s%8~=0 then C.fail("Incorrect padding") end
      if v[3] and v[3]~=P.none then
        local one=C.ascii(v[3])
        if #one~=1 then P.fail("AssertionError", P.repr(v[3])) end
        s=s:gsub(".",{["0"]="O",["1"]=one})
      end
      if P.truth(v[2] or false) then s=s:upper() end
      local data=s:match("^(.*[^=])") or ""
      if not tostring(#s-#data):match("^[01346]$") then C.fail("Incorrect padding") end
      return C.decode(data,alphabet,5,true)
    end)
  end
  base85(P,G,C,true)
  base85(P,G,C,false)
  base85(P,G,C,false,true)
end
return M
