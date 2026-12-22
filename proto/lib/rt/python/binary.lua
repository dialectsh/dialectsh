-- SPDX-License-Identifier: MIT
-- Describe binary fields for struct and array.
local widths={b=1,B=1,h=2,H=2,i=4,I=4,l=8,L=8,q=8,Q=8,n=8,N=8,P=8,f=4,d=8,e=2,c=1,x=1,s=1,p=1,["?"]=1}
return function(P,fail)
  local H,I=R.need("python/stdlib")(P),P.ints
  local function field(c,native,order)
    local width=widths[c]
    if not width or not native and c:match("[nNP]") then fail("bad char in struct format") end
    if not native and c:match("[lL]") then width=4 end
    local signed=c:match("%l")~=nil
    local fmt=order..(signed and "i" or "I")..width
    if c=="e" then fmt=order.."I2"
    elseif c=="f" or c=="d" then fmt=order..c end
    local limit=I.shift(1,width*8-(signed and 1 or 0),true)
    local low=signed and I.neg(limit) or c=="P" and math.mininteger or 0
    local function read(raw,pos)
      if c=="c" then return P.bytes(raw:sub(pos,pos)) end
      if c=="?" then return raw:byte(pos)~=0 end
      local n=string.unpack(fmt,raw,pos)
      if c=="e" then n=P.unpack_f16(n) end
      if n~=n then return P.read_float(n) end
      if n<0 and not signed then return I.add(limit,n) end
      return n
    end
    local function write(x)
      if c=="?" then return P.truth(x) and "\1" or "\0" end
      if c=="c" then
        local v=P.payload(x)
        if P.kind(v)~="bytes" or #v.raw~=1 then fail("char format requires a bytes object of length 1") end
        return v.raw
      end
      if c:match("[efd]") then
        if type(x)=="string" or P.byte_kind(P.kind(x)) then fail("required argument is not a float") end
        local ok,n=pcall(H.call,P.builtins.float,x)
        if not ok then fail("required argument is not a float") end
        if c=="e" then
          if math.abs(n)>=65520 and math.abs(n)<math.huge then P.fail("OverflowError","float too large to pack with e format") end
          n=P.pack_f16(n)
        end
        local data=string.pack(fmt,P.write_float(n))
        if c=="f" and not native and math.abs(n)<math.huge and math.abs((string.unpack(fmt,data)))==math.huge then
          P.fail("OverflowError","float too large to pack with f format")
        end
        return data
      end
      if not I.isint(P.payload(x)) and type(x)~="boolean" and not P.special_raw(x,"__index__") then fail("required argument is not an integer") end
      local n=P.wide_index(x)
      if I.cmp(n,low)<0 or I.cmp(n,limit)>=0 then
        if c=="P" then fail("int too large to convert") end
        fail("'"..c.."' format requires "..P.repr(low).." <= number <= "..P.repr(I.sub(limit,1)))
      end
      if type(n)=="table" then n=I.sub(n,limit) end
      return string.pack(fmt,n)
    end
    return {code=c,width=width,read=read,write=write}
  end
  return field
end
