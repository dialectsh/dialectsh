-- SPDX-License-Identifier: MIT
-- Keccak-f[1600], lanes indexed by x + 5*y.
local rc={
  1,0x8082,0x800000000000808a,0x8000000080008000,0x808b,0x80000001,
  0x8000000080008081,0x8000000000008009,0x8a,0x88,0x80008009,0x8000000a,
  0x8000808b,0x800000000000008b,0x8000000000008089,0x8000000000008003,
  0x8000000000008002,0x8000000000000080,0x800a,0x800000008000000a,
  0x8000000080008081,0x8000000000008080,0x80000001,0x8000000080008008
}
local rho={[0]=0,1,62,28,27,36,44,6,55,20,3,10,43,25,39,41,45,15,21,8,18,2,61,56,14}
local function permute(a)
  local b,c={},{}
  for _,constant in ipairs(rc) do
    for x=0,4 do c[x]=a[x]~a[x+5]~a[x+10]~a[x+15]~a[x+20] end
    for x=0,4 do
      local next=c[(x+1)%5]
      local delta=c[(x+4)%5]~(next<<1 | next>>63)
      for y=0,4 do
        local i=x+5*y
        local v,r=a[i]~delta,rho[i]
        b[y+5*((2*x+3*y)%5)]=v<<r | v>>(64-r)
      end
    end
    for j=0,20,5 do
      for x=0,4 do a[j+x]=b[j+x]~(~b[j+(x+1)%5]&b[j+(x+2)%5]) end
    end
    a[0]=a[0]~constant
  end
end
return function(s,rate,length,shake)
  local a,out={},{}
  for i=0,24 do a[i]=0 end
  local function absorb(data)
    local size=#data-#data%rate
    for i=1,size,rate do
      for j=0,rate//8-1 do a[j]=a[j]~string.unpack("<I8",data,i+j*8) end
      permute(a)
    end
    return data:sub(size+1)
  end
  -- A reader returns an empty string at EOF, or nil and an error.
  if type(s)=="function" then
    local read=s
    s=""
    while true do
      local chunk,err=read()
      if not chunk then return nil,err end
      if chunk=="" then break end
      s=absorb(s..chunk)
    end
  else
    s=absorb(s)
  end
  local n=rate-#s
  local suffix=shake and 31 or 6
  if n==1 then absorb(s..string.char(suffix+128))
  else absorb(s..string.char(suffix)..("\0"):rep(n-2).."\128") end
  while length>0 do
    for i=0,rate//8-1 do
      if length<=0 then break end
      out[#out+1]=string.pack("<I8",a[i]):sub(1,length)
      length=length-8
    end
    if length>0 then permute(a) end
  end
  return table.concat(out)
end
