-- SPDX-License-Identifier: MIT
-- UTF-7 shifts UTF-16 code units through a six-bit alphabet.
local alphabet="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local digits={}
for i=1,64 do digits[alphabet:byte(i)]=i-1 end
local M={}

function M.encode(s)
  local out,bits,count,shifted={},0,0,false
  local function emit(value)
    local i=(value & 63)+1
    out[#out+1]=alphabet:sub(i,i)
  end
  local function unit(value)
    bits,count=(bits << 16) | value,count+16
    while count>=6 do
      count=count-6
      emit(bits >> count)
    end
  end
  local function finish(nextbyte)
    if count>0 then emit(bits << (6-count)) end
    if not nextbyte or digits[nextbyte] or nextbyte==45 then out[#out+1]="-" end
    shifted,bits,count=false,0,0
  end
  for _,cp in utf8.codes(s,true) do
    if cp==43 and not shifted then out[#out+1]="+-"
    elseif cp==9 or cp==10 or cp==13 or cp>=32 and cp<=125 and cp~=43 and cp~=92 then
      if shifted then finish(cp) end
      out[#out+1]=string.char(cp)
    else
      if not shifted then
        shifted=true
        out[#out+1]="+"
      end
      if cp<65536 then unit(cp)
      else
        local n=cp-65536
        unit(0xd800+(n >> 10))
        unit(0xdc00+(n & 1023))
      end
    end
  end
  if shifted then finish() end
  return table.concat(out)
end

function M.decode(P,s,mode,final)
  local out,i={},1
  local function bad(first,last,reason)
    if mode=="replace" then out[#out+1]=utf8.char(0xfffd)
    elseif mode=="backslashreplace" then
      for j=first,last do out[#out+1]=P.codec.escape(s:byte(j)) end
    elseif mode=="surrogateescape" and s:byte(first)>=128 then
      out[#out+1]=utf8.char(0xdc00+s:byte(first))
    elseif mode~="ignore" then
      P.codec.invalid(mode,"UnicodeDecodeError","utf7",P.bytes(s),first-1,last,reason)
    end
  end
  while i<=#s do
    local b=s:byte(i)
    if b~=43 then
      if b<128 then out[#out+1]=string.char(b)
      else bad(i,i,"unexpected special character") end
      i=i+1
    elseif s:byte(i+1)==45 then
      out[#out+1]="+"
      i=i+2
    else
      local first,bits,n,high=i,0,0,nil
      i=i+1
      local stop=s:find("[^A-Za-z0-9+/]",i) or #s+1
      if stop>#s and not final then return table.concat(out),first-1,0 end
      while i<stop do
        bits,n=(bits << 6) | digits[s:byte(i)],n+6
        if n>=16 then
          n=n-16
          local cp=(bits >> n) & 65535
          if high then
            if cp>=0xdc00 and cp<0xe000 then cp=0x10000+(high-0xd800)*1024+cp-0xdc00
            else out[#out+1]=utf8.char(high) end
            high=nil
          end
          if cp>=0xd800 and cp<0xdc00 then high=cp
          else out[#out+1]=utf8.char(cp) end
        end
        i=i+1
      end
      local padding=bits & ((1 << n)-1)
      if i>#s then
        if high or n>=6 or padding~=0 then bad(first,#s,"unterminated shift sequence") end
      else
        local reason
        if i==first+1 then reason="ill-formed sequence"
        elseif n>=6 then reason="partial character in shift sequence"
        elseif padding~=0 then reason="non-zero padding bits in shift sequence" end
        if reason then bad(first,i,reason)
        elseif high and s:byte(i)<128 then out[#out+1]=utf8.char(high) end
        if reason or s:byte(i)==45 then i=i+1 end
      end
    end
  end
  return table.concat(out),#s,0
end
return M
