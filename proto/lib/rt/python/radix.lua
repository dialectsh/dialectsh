-- SPDX-License-Identifier: MIT
-- Share binary text encodings between base64 and binascii.
return function(P,Error)
  local C = {}
  C.b64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  function C.fail(msg) P.raise(P.make_exception(Error,{msg})) end
  function C.ascii(x)
    if type(x) ~= "string" then return P.buffer(x) end
    if x:find("[\128-\255]") then P.fail("ValueError","string argument should contain only ASCII characters") end
    return x
  end
  function C.encode(s,alphabet,width,group)
    local out,n,bits = {},0,0
    local function emit(v)
      local i = (v & ((1<<width)-1))+1
      out[#out+1] = alphabet:sub(i,i)
    end
    for i=1,#s do
      n,bits = n<<8 | s:byte(i),bits+8
      while bits >= width do
        bits = bits-width
        emit(n>>bits)
      end
    end
    if bits > 0 then emit(n<<(width-bits)) end
    return table.concat(out)..("="):rep(-#out%group)
  end
  function C.decode(s,alphabet,width,strict)
    local map,out,n,bits,count,pad = {},{},0,0,0,0
    for i=1,#alphabet do map[alphabet:byte(i)] = i-1 end
    for i=1,#s do
      local c = s:byte(i)
      local v = map[c]
      if v then
        if strict and pad>0 then C.fail("Discontinuous padding not allowed") end
        count,pad = count+1,0
        n,bits = n<<width | v,bits+width
        if bits>=8 then
          bits = bits-8
          out[#out+1] = string.char(n>>bits & 255)
        end
      elseif width==5 then C.fail("Non-base32 digit found")
      elseif c==61 then
        if strict and count==0 then C.fail("Leading padding not allowed") end
        if strict and count%4==1 then break end
        if strict and count%4==0 then C.fail("Excess padding not allowed") end
        pad = pad+1
        if strict and count%4>=2 and count%4+pad>=4 then
          if strict and i<#s then
            local nextbyte=s:byte(i+1)
            if nextbyte==61 then C.fail("Excess padding not allowed") end
            if not map[nextbyte] then C.fail("Only base64 data is allowed") end
            C.fail("Excess data after padding")
          end
          return P.bytes(table.concat(out))
        end
      elseif strict then C.fail("Only base64 data is allowed") end
    end
    if width==6 and count%4==1 then
      C.fail("Invalid base64-encoded string: number of data characters ("..count..") cannot be 1 more than a multiple of 4")
    end
    if width==6 and bits>0 and count%4+pad<4 then C.fail("Incorrect padding") end
    return P.bytes(table.concat(out))
  end
  return C
end
