-- SPDX-License-Identifier: MIT
-- Random version 4 UUIDs. Leave time and namespace based UUIDs to util-linux.
local function accepts(a)
  return not a[2] or not a[3] and (a[2]=="-r" or a[2]=="--random")
end

local function run()
  local fd,e=vp.open("/dev/urandom","r")
  local bytes
  if fd then
    bytes,e=vp.read(fd,16)
    vp.close(fd)
  end
  if not bytes or #bytes~=16 then
    vp.write(2,"uuidgen: "..(e or "short read from /dev/urandom").."\n")
    return 1
  end
  local out={}
  for i=1,16 do
    local b=bytes:byte(i)
    if i==7 then b=(b & 15) | 64 end
    if i==9 then b=(b & 63) | 128 end
    if i==5 or i==7 or i==9 or i==11 then out[#out+1]="-" end
    out[#out+1]=string.format("%02x",b)
  end
  return vp.write(1,table.concat(out).."\n") and 0 or 1
end
return {accepts=accepts,run=run}
