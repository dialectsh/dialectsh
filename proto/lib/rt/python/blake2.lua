-- SPDX-License-Identifier: MIT
-- BLAKE2 message permutations, zero-based indices written in hexadecimal.
local sigma={
  "0123456789abcdef","ea489fd61c02b753","b8c052fdae367194","7931dcbe265a40f8",
  "905724afe1bc683d","2c6a0b834d75fe19","c51fed4a0763928b","db7ec13950f4862a",
  "6fe9b308c2d714a5","a2847615fb9e3cd0"
}
local iv={
  0x6a09e667f3bcc908,0xbb67ae8584caa73b,0x3c6ef372fe94f82b,0xa54ff53a5f1d36f1,
  0x510e527fade682d1,0x9b05688c2b3e6c1f,0x1f83d9abfb41bd6b,0x5be0cd19137e2179
}
local function pad(s,n) return s..("\0"):rep(n-#s) end
return function(P,wide,v)
  local width=wide and 8 or 4
  local block,bits,mask=16*width,width*8,wide and -1 or 0xffffffff
  local fmt="<I"..width
  local function num(i,default,min,max)
    local x=v[i]==nil and default or P.index(v[i])
    if x<min or x>max then P.fail("ValueError","invalid BLAKE2 parameter") end
    return x
  end
  local function bytes(i,max)
    local s=v[i]==nil and "" or P.buffer(v[i])
    if #s>max then P.fail("ValueError","parameter too long") end
    return s
  end
  local size=num(2,width*8,1,width*8)
  local key=bytes(3,width*8)
  local params=string.char(size,#key,num(6,1,0,255),num(7,1,1,255))
  params=params..string.pack("<I4",num(8,0,0,0xffffffff))
  params=params..string.pack(wide and "<I8" or "<I6",num(9,0,0,wide and math.maxinteger or 0xffffffffffff))
  params=params..string.char(num(10,0,0,255),num(11,0,0,width*8))
  params=pad(params,width*4)..pad(bytes(4,width*2),width*2)..pad(bytes(5,width*2),width*2)
  local last=P.truth(v[12] or false)
  local rotations=wide and {32,24,16,63} or {16,12,8,7}
  local function rotate(x,i)
    local r=rotations[i]
    return (x>>r | x<<(bits-r))&mask
  end
  local function hash(s)
    if #key>0 then s=pad(key,block)..s end
    local h,t,m={},{},{}
    for i=1,8 do h[i]=iv[i]>>(64-bits) ~ string.unpack(fmt,params,1+(i-1)*width) end
    local function mix(a,b,c,d,x,y)
      t[a]=(t[a]+t[b]+x)&mask
      t[d]=rotate(t[d]~t[a],1)
      t[c]=(t[c]+t[d])&mask
      t[b]=rotate(t[b]~t[c],2)
      t[a]=(t[a]+t[b]+y)&mask
      t[d]=rotate(t[d]~t[a],3)
      t[c]=(t[c]+t[d])&mask
      t[b]=rotate(t[b]~t[c],4)
    end
    for start=1,math.max(#s,1),block do
      local chunk=pad(s:sub(start,start+block-1),block)
      for i=0,15 do m[string.format("%x",i)]=string.unpack(fmt,chunk,1+i*width) end
      for i=1,8 do t[i],t[i+8]=h[i],iv[i]>>(64-bits) end
      local count=math.min(start+block-1,#s)
      t[13],t[14]=t[13]~(count&mask),t[14]~(count>>bits)
      if count==#s then
        t[15]=t[15]~mask
        if last then t[16]=t[16]~mask end
      end
      for round=0,wide and 11 or 9 do
        local order=sigma[round%10+1]
        for j=0,7 do
          local d=j//4
          local i=j*2+1
          mix(j%4+1,(j+d)%4+5,(j+2*d)%4+9,(j+3*d)%4+13,m[order:sub(i,i)],m[order:sub(i+1,i+1)])
        end
      end
      for i=1,8 do h[i]=h[i]~t[i]~t[i+8] end
    end
    for i=1,8 do h[i]=string.pack(fmt,h[i]) end
    return table.concat(h):sub(1,size)
  end
  return size,hash
end
