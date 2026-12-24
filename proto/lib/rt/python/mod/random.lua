-- SPDX-License-Identifier: MIT
-- Python imports random for MT19937 state, seeding and the shared generator used by random_distributions.
local defineDictClass = R.need("python/mod/native-helpers").defineDictClass
local libm = require("jqmath").f1
local M = {}
-- MT19937 uses zero-based words. Python tuple storage starts at one.
local STATE_WORDS = 624
local TWIST_OFFSET = 397
local mask=0xffffffff
local function mix(x) return x ~ (x>>30) end
local function initialize(s,key)
  s[0]=19650218
  for i=1,STATE_WORDS - 1 do s[i]=(1812433253*mix(s[i-1])+i)&mask end
  local i=1
  for pass=1,2 do
    local multiplier=pass==1 and 1664525 or 1566083941
    for j=0,(pass==1 and math.max(STATE_WORDS,#key) or STATE_WORDS - 1)-1 do
      local k=j%#key
      local delta=pass==1 and key[k+1]+k or -i
      s[i]=((s[i] ~ (mix(s[i-1])*multiplier))+delta)&mask
      i=i+1
      if i==STATE_WORDS then
        s[0]=s[STATE_WORDS - 1]
        i=1
      end
    end
  end
  s[0],s.pos,s.spare=0x80000000,STATE_WORDS,nil
end
local function word(s)
  if s.entropy then return (string.unpack("<I4",s.entropy(4))) end
  if s.pos==STATE_WORDS then
    for i=0,STATE_WORDS - 1 do
      local y=(s[i]&0x80000000)|(s[(i+1)%STATE_WORDS]&0x7fffffff)
      s[i]=s[(i+TWIST_OFFSET)%STATE_WORDS] ~ (y>>1) ~ ((y&1)*0x9908b0df)
    end
    s.pos=0
  end
  local y=s[s.pos]
  s.pos=s.pos+1
  y=y ~ (y>>11)
  y=y ~ ((y<<7)&0x9d2c5680)
  y=y ~ ((y<<15)&0xefc60000)
  return y ~ (y>>18)
end
local function random(s)
  local x=word(s)>>5
  return (x*67108864+(word(s)>>6))/9007199254740992
end
function M.init(P, G)
  local I,N,fail=P.ints,P.none,P.fail
  local ns={__module__="random",gauss_next=N}
  G.Random=defineDictClass(P, "Random", {}, ns, {})
  local H=R.need("python/stdlib")(P)
  local function seedwords(n,version)
    if n==nil or n==N then n=math.floor(vp.now()*1e9) end
    n=P.payload(n)
    local text=type(n)=="string"
    if text or P.kind(n)=="bytes" or P.kind(n)=="bytearray" then
      local raw=text and n or P.buffer(n)
      if version==1 then
        local v,length=0,0
        local function mixchar(c)
          if length==0 then v=c<<7 end
          v=(v*1000003)~c
          length=length+1
        end
        if text then
          for _,c in utf8.codes(raw,true) do mixchar(c) end
        else
          for i=1,#raw do mixchar(raw:byte(i)) end
        end
        v=v~length
        if v>>32==0 then return {v} end
        return {v&mask,v>>32}
      end
      if version~=nil and version~=2 then fail("TypeError", "seed() got an unsupported version") end
      if text then raw=P.buffer(H.method(n,"encode")) end
      local hash=H.method(P.import_module("hashlib",0),"sha512",P.bytes(raw))
      raw=raw..P.buffer(H.method(hash,"digest"))
      raw=("\0"):rep((-#raw)%4)..raw
      local key={}
      for i=#raw-3,1,-4 do key[#key+1]=string.unpack(">I4",raw,i) end
      while #key>1 and key[#key]==0 do key[#key]=nil end
      return key
    end
    if math.type(n)=="float" then n=H.call(P.builtins.hash,n) end
    if not I.isint(n) and type(n)~="boolean" then
      fail("TypeError","The only supported seed types are:\nNone, int, float, str, bytes, and bytearray.")
    end
    n=I.abs(P.wide_index(n))
    local key={}
    repeat
      key[#key+1]=I.mod(n,4294967296)
      n=I.shift(n,32,false)
    until n==0
    return key
  end
  local function seed(s,n,version)
    local key=seedwords(n,version)
    initialize(s,key)
    if s.attrs then s.attrs.gauss_next=N end
    return N
  end
  local default=P.instance(G.Random)
  G._inst=default
  seed(default)
  local public={"Random","SystemRandom"}
  local function bindMethod(name,params,f)
    public[#public+1]=name
    local count=params[1]
    local function run(s,a,k)
      if #a>count then P.bad_call(a,nil,0,count) end
      if not s.pos and not s.entropy and name~="seed" and name~="setstate" then fail("ValueError","generator is not initialized") end
      P.fill_keywords(a,k,function(key) return params[key] end)
      return f(s,table.unpack(a,1,count))
    end
    G[name]=P.native(function(a,k) return run(default,a,k) end)
    ns[name]=P.native_method(function(a,k)
      local obj=table.remove(a,1)
      return run(obj,a,k)
    end)
    G[name].name,ns[name].name=name,name
  end
  bindMethod("seed",{2,a=1,version=2},seed)
  ns.__init__=ns.seed
  bindMethod("getstate",{0},function(s)
    if not s.pos then fail("ValueError","generator is not initialized") end
    local words={}
    for i=0,STATE_WORDS - 1 do words[i+1]=s[i] end
    words[STATE_WORDS + 1]=s.pos
    return P.tuple({3,P.tuple(words),s.attrs and s.attrs.gauss_next or s.spare or N})
  end)
  bindMethod("setstate",{1},function(s,state)
    local version=P.get(state,0)
    if version~=2 and version~=3 then fail("ValueError","unsupported state version") end
    local words,spare=P.get(state,1),P.get(state,2)
    if P.kind(words)~="tuple" then fail("TypeError", "state vector must be a tuple") end
    if words.n~=STATE_WORDS + 1 then fail("ValueError","state vector is the wrong size") end
    local values={}
    for i=0,STATE_WORDS - 1 do
      local x=P.index(words.data[i+1])
      if version==3 and x<0 then fail("OverflowError", "can't convert negative value to unsigned int") end
      values[i]=x&mask
    end
    local pos=P.index(words.data[STATE_WORDS + 1])
    if pos<0 or pos>STATE_WORDS then fail("ValueError","invalid state") end
    for i=0,STATE_WORDS - 1 do s[i]=values[i] end
    s.pos,s.spare=pos,spare
    if s.attrs then s.attrs.gauss_next=spare end
    return N
  end)
  ns.__getstate__=ns.getstate
  ns.__setstate__=ns.setstate
  ns.__reduce__=P.native_method(function(a)
    local state=P.call(P.attr(a[1],"getstate"),{},{})
    return P.tuple({a[1].cls,P.tuple({}),state})
  end)
  local system={}
  G._urandom=P.attr(P.import_module("os",0),"urandom")
  G.SystemRandom=defineDictClass(P, "SystemRandom",{G.Random},system)
  system.__init__=P.native_method(function(a,k)
    P.bind_slots(a,k,2,{x=2})
    a[1].entropy=function(n) return P.buffer(H.call(G._urandom,n)) end
    return N
  end)
  system.seed=P.native_method(function() return N end)
  system.randbytes=P.native_method(function(a,k)
    local v=P.bind_slots(a,k,2,{n=2})
    return P.bytes(a[1].entropy(P.index(v[2])))
  end)
  system.getstate=P.native_method(function() fail("NotImplementedError","System entropy has no state") end)
  system.setstate=system.getstate
  system.__getstate__,system.__setstate__=system.getstate,system.setstate
  bindMethod("random",{0},random)
  local function bits(s,k)
    local r=0
    for i=0,k-1,32 do
      local x=word(s)>>math.max(0,32-k+i)
      r=I.add(r,I.shift(x,i,true))
    end
    return r
  end
  bindMethod("randbytes",{1,n=1},function(s,n)
    n=P.index(n)
    if n<0 then fail("ValueError","number of bits must be non-negative") end
    local chunks={}
    for i=1,n,4 do
      local count=math.min(4,n-i+1)
      chunks[#chunks+1]=string.pack("<I4",word(s)):sub(5-count)
    end
    return P.bytes(table.concat(chunks))
  end)
  bindMethod("getrandbits",{1},function(s,k)
    k=P.index(k)
    if k<0 then fail("ValueError","number of bits must be non-negative") end
    return bits(s,k)
  end)
  local function below(s,n)
    if I.cmp(n,0)<=0 then fail("ValueError","empty range for randrange()") end
    local k=I.bit_length(n)
    repeat
      local v=bits(s,k)
      if I.cmp(v,n)<0 then return v end
    until false
  end
  local function empty_range(a,b,d)
    local step=d and d~=1 and ", "..P.repr(d) or ""
    fail("ValueError","empty range in randrange("..P.repr(a)..", "..P.repr(b)..step..")")
  end
  bindMethod("randint",{2,a=1,b=2},function(s,a,b)
    a,b=P.wide_index(a),P.wide_index(b)
    if I.cmp(b,a)<0 then empty_range(a,I.add(b,1)) end
    return I.add(a,below(s,I.add(I.sub(b,a),1)))
  end)
  bindMethod("randrange",{3,start=1,stop=2,step=3},function(s,a,b,d)
    a=P.wide_index(a)
    d=P.wide_index(H.optional(d,1))
    local single=b==nil or b==N
    if single then
      if d~=1 then fail("TypeError","Missing a non-None stop argument") end
      a,b=0,a
    else
      b=P.wide_index(b)
    end
    if d==0 then fail("ValueError","zero step for randrange()") end
    local count=I.neg(I.divmod(I.sub(a,b),d))
    if I.cmp(count,0)<=0 and not single then empty_range(a,b,d) end
    return I.add(a,I.mul(d,below(s,count)))
  end)
  bindMethod("choice",{1,seq=1},function(s,x)
    local n=P.length(x)
    if n==0 then fail("IndexError","Cannot choose from an empty sequence") end
    return P.get(x,below(s,n))
  end)
  bindMethod("shuffle",{1,x=1},function(s,x)
    for i=P.length(x)-1,1,-1 do
      local j=below(s,i+1)
      local item=P.get(x,i)
      P.set(x,i,P.get(x,j))
      P.set(x,j,item)
    end
    return N
  end)
  bindMethod("choices",{4,population=1,weights=2,cum_weights=3,k=4},function(s,x,w,c,k)
    local n,total=P.length(x),0
    local sums,out={},{}
    if w==N then w=nil end
    if c==N then c=nil end
    if w and c then fail("TypeError","Cannot specify both weights and cumulative weights") end
    if w or c then
      for v in P.iter(w or c) do
        if type(v)~="number" then v=P.call(P.builtins.float,{v},{}) end
        total=c and v or total+v
        sums[#sums+1]=total
      end
      if #sums~=n then fail("ValueError","The number of weights does not match the population") end
      if n==0 then fail("IndexError","list index out of range") end
      if total<=0 then fail("ValueError","Total of weights must be greater than zero") end
      if not (total<math.huge) then fail("ValueError","Total of weights must be finite") end
    end
    for i=1,P.index(k or 1) do
      local r=random(s)
      local j=math.floor(r*n)
      if w or c then
        j=0
        while j<n-1 and sums[j+1]<=r*total do j=j+1 end
      end
      out[i]=P.get(x,j)
    end
    return P.list(out)
  end)
  bindMethod("sample",{3,population=1,k=2,counts=3},function(s,x,k,counts)
    if P.kind(x)=="dict" or P.kind(x)=="set" then fail("TypeError","Population must be a sequence.  For dicts or sets, use sorted(d).") end
    local n=P.length(x)
    local sums={}
    if counts~=nil and counts~=N then
      local total=0
      for count in P.iter(counts) do
        total=total+P.index(count)
        sums[#sums+1]=total
      end
      if #sums~=n then fail("ValueError","The number of counts does not match the population") end
      if total<0 then fail("ValueError","Total of counts must be greater than zero") end
      n=total
    end
    local function item(index)
      if #sums>0 then
        local low,high=1,#sums
        while low<high do
          local mid=(low+high)//2
          if index<sums[mid] then high=mid else low=mid+1 end
        end
        index=low-1
      end
      return P.get(x,index)
    end
    k=P.index(k)
    if k<0 or k>n then fail("ValueError","Sample larger than population or is negative") end
    local limit=21
    if k>5 then limit=limit+4^math.ceil(math.log(3*k,4)) end
    local out,used={},{}
    for i=1,k do
      local j
      if n<=limit then
        j=below(s,n-i+1)
        out[i]=item(used[j] or j)
        used[j]=used[n-i] or n-i
      else
        repeat j=below(s,n) until not used[j]
        used[j]=true
        out[i]=item(j)
      end
    end
    return P.list(out)
  end)
  local function draw(s)
    return P.call(P.attr(s,"random"),{},{})
  end
  R.need("python/random_distributions")(P,G,bindMethod,draw)
  bindMethod("uniform",{2,a=1,b=2},function(s,a,b)
    return P.bin("Add",a,P.bin("Mult",P.bin("Sub",b,a),draw(s)))
  end)
  bindMethod("gauss",{2,mu=1,sigma=2},function(s,m,d)
    local z=s.spare
    if s.attrs then z=s.attrs.gauss_next end
    if z==N then z=nil end
    s.spare=nil
    if not z then
      local t=draw(s)*2*math.pi
      local r=math.sqrt(-2*libm.log(1-draw(s)))
      z,s.spare=libm.cos(t)*r,libm.sin(t)*r
    end
    if s.attrs then s.attrs.gauss_next=s.spare or N end
    return P.bin("Add",m or 0.0,P.bin("Mult",z,d or 1.0))
  end)
  G.__all__=P.list(public)
end
return M
