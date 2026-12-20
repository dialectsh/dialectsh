-- SPDX-License-Identifier: MIT
-- Describe UTF-8 text or hexadecimal code points and ranges.
local controls={}
for name in ("NUL SOH STX ETX EOT ENQ ACK BEL BS HT LF VT FF CR SO SI DLE DC1 DC2 DC3 DC4 NAK SYN ETB CAN EM SUB ESC FS GS RS US"):gmatch("%S+") do
  controls[#controls+1]=name
end
controls[128]="DEL"

local function scalar(n)
  return n and n>=0 and n<=0x10ffff and (n<0xd800 or n>0xdfff)
end

local function emit(n)
  local text=controls[n+1] or utf8.char(n)
  local line=string.format("U+%04X : %s",n,text)
  if n>=128 then
    line=line.." :"
    for i=1,#text do
      line=line..string.format(" 0x%02x",text:byte(i))
    end
  end
  return vp.write(1,line.."\n")
end

local function run(S,a)
  for i=2,#a do
    local word=a[i]
    local first,last=word:match("^(%x+)%-(%x+)$")
    if word:match("^%x+$") then first,last=word,word end
    if first then
      local lo,hi=tonumber("0x"..first),tonumber("0x"..last)
      if #first>8 or #last>8 or not scalar(lo) or not scalar(hi) or hi<lo or lo<0xd800 and hi>=0xd800 then
        vp.write(2,"unicode: invalid code point or range: "..word.."\n")
        return 1
      end
      for n=lo,hi do
        if not emit(n) then return 1 end
      end
    else
      if not utf8.len(word) then
        vp.write(2,"unicode: invalid UTF-8\n")
        return 1
      end
      for _,n in utf8.codes(word) do
        if not emit(n) then return 1 end
      end
    end
  end
  return 0
end
return {run=run,accepts=function(a) return #a>1 and not a[2]:match("^%-") end}
