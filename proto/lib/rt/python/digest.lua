-- SPDX-License-Identifier: MIT
-- SHA-2 constants are the fractional parts of square and cube roots of primes.
local iv = {
  0x6a09e667f3bcc908, 0xbb67ae8584caa73b, 0x3c6ef372fe94f82b, 0xa54ff53a5f1d36f1,
  0x510e527fade682d1, 0x9b05688c2b3e6c1f, 0x1f83d9abfb41bd6b, 0x5be0cd19137e2179,
  0xcbbb9d5dc1059ed8, 0x629a292a367cd507, 0x9159015a3070dd17, 0x152fecd8f70e5939,
  0x67332667ffc00b31, 0x8eb44a8768581511, 0xdb0c2e0d64f98fa7, 0x47b5481dbefa4fa4,
}
local rounds = {
  0x428a2f98d728ae22, 0x7137449123ef65cd, 0xb5c0fbcfec4d3b2f, 0xe9b5dba58189dbbc,
  0x3956c25bf348b538, 0x59f111f1b605d019, 0x923f82a4af194f9b, 0xab1c5ed5da6d8118,
  0xd807aa98a3030242, 0x12835b0145706fbe, 0x243185be4ee4b28c, 0x550c7dc3d5ffb4e2,
  0x72be5d74f27b896f, 0x80deb1fe3b1696b1, 0x9bdc06a725c71235, 0xc19bf174cf692694,
  0xe49b69c19ef14ad2, 0xefbe4786384f25e3, 0x0fc19dc68b8cd5b5, 0x240ca1cc77ac9c65,
  0x2de92c6f592b0275, 0x4a7484aa6ea6e483, 0x5cb0a9dcbd41fbd4, 0x76f988da831153b5,
  0x983e5152ee66dfab, 0xa831c66d2db43210, 0xb00327c898fb213f, 0xbf597fc7beef0ee4,
  0xc6e00bf33da88fc2, 0xd5a79147930aa725, 0x06ca6351e003826f, 0x142929670a0e6e70,
  0x27b70a8546d22ffc, 0x2e1b21385c26c926, 0x4d2c6dfc5ac42aed, 0x53380d139d95b3df,
  0x650a73548baf63de, 0x766a0abb3c77b2a8, 0x81c2c92e47edaee6, 0x92722c851482353b,
  0xa2bfe8a14cf10364, 0xa81a664bbc423001, 0xc24b8b70d0f89791, 0xc76c51a30654be30,
  0xd192e819d6ef5218, 0xd69906245565a910, 0xf40e35855771202a, 0x106aa07032bbd1b8,
  0x19a4c116b8d2d0c8, 0x1e376c085141ab53, 0x2748774cdf8eeb99, 0x34b0bcb5e19b48a8,
  0x391c0cb3c5c95a63, 0x4ed8aa4ae3418acb, 0x5b9cca4f7763e373, 0x682e6ff3d6b2b8a3,
  0x748f82ee5defb2fc, 0x78a5636f43172f60, 0x84c87814a1f0ab72, 0x8cc702081a6439ec,
  0x90befffa23631e28, 0xa4506cebde82bde9, 0xbef9a3f7b2c67915, 0xc67178f2e372532b,
  0xca273eceea26619c, 0xd186b8c721c0c207, 0xeada7dd6cde0eb1e, 0xf57d4f7fee6ed178,
  0x06f067aa72176fba, 0x0a637dc5a2c898a6, 0x113f9804bef90dae, 0x1b710b35131c471b,
  0x28db77f523047d84, 0x32caab7b40c72493, 0x3c9ebe0a15c9bebc, 0x431d67c49c100d4c,
  0x4cc5d4becb3e42b6, 0x597f299cfc657e2a, 0x5fcb6fab3ad6faec, 0x6c44198c4a475817,
}
local mask = 0xffffffff
local function left(n,k)
  n = n & mask
  return ((n<<k) | (n>>(32-k))) & mask
end
local function choose(x,y,z) return (x & y) ~ (~x & z) end
local function majority(x,y,z) return (x & y) ~ (z & (x ~ y)) end

local shifts = {7,12,17,22,5,9,14,20,4,11,16,23,6,10,15,21}
local sine = {}
for i=1,64 do sine[i] = math.floor(math.abs(math.sin(i))*0x100000000) end
local function md5(h,w)
  local a,b,c,d = table.unpack(h)
  for i=0,63 do
    local f,j
    if i<16 then f,j=choose(b,c,d),i
    elseif i<32 then f,j=choose(d,b,c),(5*i+1)%16
    elseif i<48 then f,j=b~c~d,(3*i+5)%16
    else f,j=c~(b | ~d),(7*i)%16 end
    local x=left(a+f+w[j]+sine[i+1],shifts[(i//16)*4+i%4+1])
    a,b,c,d=d,(b+x)&mask,b,c
  end
  return {a,b,c,d}
end
local function sha1(h,w)
  local a,b,c,d,e=table.unpack(h)
  for i=0,79 do
    if i>=16 then w[i]=left(w[i-3]~w[i-8]~w[i-14]~w[i-16],1) end
    local f
    if i<20 then f=choose(b,c,d)+0x5a827999
    elseif i<40 then f=(b~c~d)+0x6ed9eba1
    elseif i<60 then f=majority(b,c,d)+0x8f1bbcdc
    else f=(b~c~d)+0xca62c1d6 end
    a,b,c,d,e=(left(a,5)+f+e+w[i])&mask,a,left(b,30),c,d
  end
  return {a,b,c,d,e}
end
local function sha2(bits)
  local wide=bits==64
  local m=wide and -1 or mask
  local function r(x,k) return ((x>>k) | (x<<(bits-k))) & m end
  local function expand(x,y)
    if wide then return (r(x,1)~r(x,8)~(x>>7))+(r(y,19)~r(y,61)~(y>>6)) end
    return (r(x,7)~r(x,18)~(x>>3))+(r(y,17)~r(y,19)~(y>>10))
  end
  return function(state,w)
    local a,b,c,d,e,f,g,h=table.unpack(state)
    for i=0,wide and 79 or 63 do
      if i>=16 then w[i]=(expand(w[i-15],w[i-2])+w[i-7]+w[i-16])&m end
      local s0=wide and (r(a,28)~r(a,34)~r(a,39)) or (r(a,2)~r(a,13)~r(a,22))
      local s1=wide and (r(e,14)~r(e,18)~r(e,41)) or (r(e,6)~r(e,11)~r(e,25))
      local t=h+s1+choose(e,f,g)+(rounds[i+1]>>(64-bits))+w[i]
      a,b,c,d,e,f,g,h=(t+s0+majority(a,b,c))&m,a,b,c,(d+t)&m,e,f,g
    end
    return {a,b,c,d,e,f,g,h}
  end
end

local function initial(name)
  if name=="md5" or name=="sha1" then
    local h={0x67452301,0xefcdab89,0x98badcfe,0x10325476}
    if name=="sha1" then h[5]=0xc3d2e1f0 end
    return h
  end
  local h={}
  for i=1,8 do
    if name=="sha224" then h[i]=iv[i+8]&mask
    elseif name=="sha256" then h[i]=iv[i]>>32
    elseif name=="sha384" then h[i]=iv[i+8]
    else h[i]=iv[i] end
  end
  return h
end

return function(name,size)
  local wide=size>32
  local block=wide and 128 or 64
  local order=name=="md5" and "<" or ">"
  local fmt=order..(wide and "I8" or "I4")
  local compress=name=="md5" and md5 or name=="sha1" and sha1 or sha2(block//2)
  local function update(obj,data)
    obj.count=obj.count+#data
    data=obj.tail..data
    local w,h={},obj.state
    for pos=1,#data-block+1,block do
      local index=pos
      for i=0,15 do w[i],index=string.unpack(fmt,data,index) end
      for i,v in ipairs(compress(h,w)) do h[i]=(h[i]+v)&(wide and -1 or mask) end
    end
    obj.tail=data:sub(#data-#data%block+1)
  end
  local function copy(obj,target)
    target=target or {}
    target.state={table.unpack(obj.state)}
    target.count,target.tail=obj.count,obj.tail
    return target
  end
  local function digest(obj)
    local tmp=copy(obj)
    local zeros=(-(obj.count+1+block//8))%block
    update(tmp,"\128"..("\0"):rep(zeros+(wide and 8 or 0))..string.pack(order.."I8",obj.count*8))
    local parts={}
    for i,v in ipairs(tmp.state) do parts[i]=string.pack(fmt,v) end
    return table.concat(parts):sub(1,size)
  end
  return initial,update,copy,digest,block
end
