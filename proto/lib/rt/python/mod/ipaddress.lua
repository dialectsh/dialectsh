-- SPDX-License-Identifier: MIT
-- Python imports ipaddress for IPv4 and IPv6 addresses, networks and interfaces.
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local N,B,nativeMethod = P.none,P.builtins,P.native_method
  local I=P.ints
  G.AddressValueError=P.class("AddressValueError",{B.ValueError},{})
  G.NetmaskValueError=P.class("NetmaskValueError",{B.ValueError},{})
  local function invalid(message)
    raiseConstructed(P,H,G.AddressValueError,message)
  end
  local function bounds(value,reason,bits)
    invalid(P.repr(value).." ("..reason..") is not permitted as an IPv"..(bits==32 and 4 or 6).." address")
  end
  local function v4(s,outer)
    local function fail(reason)
      local context=outer and " in "..P.repr(outer) or ""
      invalid(reason.." in "..P.repr(s)..context)
    end
    local _,dots=s:gsub("%.","")
    if dots~=3 then fail("Expected 4 octets") end
    local bytes={}
    for part in (s.."."):gmatch("(.-)%.") do
      if part=="" then fail("Empty octet not permitted") end
      if not part:match("^%d+$") then fail("Only decimal digits permitted in "..P.repr(part)) end
      if #part>3 then fail("At most 3 characters permitted in "..P.repr(part)) end
      if part:match("^0%d") then fail("Leading zeros are not permitted in "..P.repr(part)) end
      if tonumber(part)>255 then fail("Octet "..part.." (> 255) not permitted") end
      bytes[#bytes+1]=string.char(tonumber(part))
    end
    return table.concat(bytes)
  end
  local function v6(s)
    local original=s
    local function fail(reason) invalid(reason.." in "..P.repr(original)) end
    if #s>45 then fail("At most 45 characters expected") end
    local _,colons=s:gsub(":","")
    if colons<2 then fail("At least 3 parts expected") end
    if s:match("[^:]*%.[^:]*$") then
      local first,last=s:match("^(.*:)([^:]+)$")
      local a,b=string.unpack(">I2I2",v4(last,s))
      s=first..string.format("%x:%x",a,b)
      colons=colons+1
    end
    if colons>8 then fail("At most 8 colons permitted") end
    local left,right=s:match("^(.-)::(.*)$")
    if left and (right:find("::") or right:sub(1,1)==":" and (#right>1 or left=="")) then fail("At most one '::' permitted") end
    if s:match("^:[^:]") then fail("Leading ':' only permitted as part of '::'") end
    if s:match("[^:]:$") or right==":" then fail("Trailing ':' only permitted as part of '::'") end
    local count=0
    for _ in s:gmatch("[^:]+") do count=count+1 end
    if left and count>=8 then fail("Expected at most 7 other parts with '::'") end
    if not left and count~=8 then fail("Exactly 8 parts expected without '::'") end
    local bytes={}
    for part in s:gmatch("[^:]+") do
      if not part:match("^%x+$") then fail("Only hex digits permitted in "..P.repr(part)) end
      if #part>4 then fail("At most 4 characters permitted in "..P.repr(part)) end
      bytes[#bytes+1]=string.pack(">I2",tonumber(part,16))
    end
    if left then
      local _,n=left:gsub("[^:]+","")
      table.insert(bytes,n+1,string.rep("\0",16-2*count))
    end
    return table.concat(bytes)
  end
  local function render(raw)
    if #raw==4 then return table.concat({raw:byte(1,4)},".") end
    local full,short={},{}
    local first,count,run=nil,1,0
    for i=1,8 do
      local n=string.unpack(">I2",raw,2*i-1)
      full[i],short[i]=string.format("%04x",n),string.format("%x",n)
      run=n==0 and run+1 or 0
      if run>count then first,count=i-run+1,run end
    end
    local text=table.concat(short,":")
    if first then text=table.concat(short,":",1,first-1).."::"..table.concat(short,":",first+count,8) end
    return text,table.concat(full,":")
  end
  local function number(raw) return H.method(B.int,"from_bytes",P.bytes(raw),"big") end
  local function pack(n,bits)
    if I.cmp(n,0)<0 then bounds(n,"< 0",bits) end
    if I.bit_length(n)>bits then bounds(n,">= 2**"..bits,bits) end
    return H.method(n,"to_bytes",bits//8,"big").raw
  end
  local function version(x)
    if I.isint(x) then return I.bit_length(x)>32 and 6 or 4 end
    if P.kind(x)=="bytes" then return #x.raw==16 and 6 or 4 end
    return P.show(x):find(":",1,true) and 6 or 4
  end
  local function ipv4Flags(d,raw)
    local a,b,c,z=raw:byte(1,4)
    d.is_loopback=a==127
    d.is_multicast=a>=224 and a<=239
    d.is_reserved=a>=240
    d.is_link_local=a==169 and b==254
    -- Shared space 100.64.0.0/10 is neither private nor global.
    local shared=a==100 and b>=64 and b<=127
    local private=d.is_loopback or d.is_link_local or d.is_reserved
      -- 0.0.0.0/8, 10.0.0.0/8 and 172.16.0.0/12
      or a==0 or a==10 or a==172 and b>=16 and b<=31
      -- 192.168.0.0/16 and 192.0.2.0/24
      or a==192 and (b==168 or b==0 and c==2)
      -- 192.0.0.0/24 except .9 and .10
      or a==192 and b==0 and c==0 and z~=9 and z~=10
      -- 198.18.0.0/15, 198.51.100.0/24 and 203.0.113.0/24
      or a==198 and (b==18 or b==19 or b==51 and c==100)
      or a==203 and b==0 and c==113
    return private,shared
  end

  local function ipv6Flags(d,raw)
    local a,b,c,z=raw:byte(1,4)
    d.is_loopback=raw==string.rep("\0",15).."\1"
    d.is_multicast=a==255
    d.is_link_local=a==254 and b>=128 and b<192
    d.is_site_local=a==254 and b>=192
    d.is_reserved=a<32 or a>=64 and a<252 or a==254 and b<128
    d.scope_id=N

    -- Exceptions within 2001::/23
    local exception=c==0 and (
      -- 2001:3::/32 and 2001:20::/27
      z==3 or z>=32 and z<=63
      -- 2001:4:112::/48
      or z==4 and raw:sub(5,6)=="\1\18"
      -- 2001:1::1 and 2001:1::2
      or z==1 and raw:sub(5,15)==string.rep("\0",11) and (raw:byte(16)==1 or raw:byte(16)==2))
    return d.is_loopback or d.is_link_local
      -- fc00::/7
      or a==252 or a==253
      -- 2001:db8::/32 and 2001::/23
      or a==32 and b==1 and (c==13 and z==184 or c<2 and not exception)
      -- 2002::/16 and 100::/64
      or a==32 and b==2 or raw:sub(1,8)=="\1"..string.rep("\0",7)
      -- 3fff::/20 and 64:ff9b:1::/48
      or a==63 and b==255 and c<16 or raw:sub(1,6)=="\0d\255\155\0\1"
  end

  local function flags(d,raw)
    local private,shared
    if #raw==4 then private,shared=ipv4Flags(d,raw)
    else private=ipv6Flags(d,raw) end
    d.is_unspecified=not raw:find("[^\0]")
    d.is_private=private or d.is_unspecified
    d.is_global=not d.is_private and not shared
  end
  local function address(ver,n,obj,scope)
    local bits=ver==4 and 32 or 128
    local raw=pack(n,bits)
    obj=obj or P.instance(G["IPv"..ver.."Address"])
    local d=obj.attrs
    obj.n,obj.bits,d._ip=n,bits,n
    d.version,d.max_prefixlen,d.packed=ver,bits,P.bytes(raw)
    d.compressed,d.exploded=render(raw)
    d.exploded=d.exploded or d.compressed
    if ver==4 then
      local a,b,c,e=raw:byte(1,4)
      d.reverse_pointer=table.concat({e,c,b,a,"in-addr.arpa"},".")
    else
      d.reverse_pointer=d.exploded:gsub(":",""):reverse():gsub(".","%0.").."ip6.arpa"
    end
    flags(d,raw)
    if ver==6 then
      d.ipv4_mapped=N
      if raw:sub(1,12)==string.rep("\0",10).."\255\255" then
        local mapped=address(4,number(raw:sub(13)))
        d.ipv4_mapped=mapped
        d.compressed="::ffff:"..mapped.attrs.compressed
        d.exploded="0000:0000:0000:0000:0000:ffff:"..mapped.attrs.compressed
        for key,value in pairs(mapped.attrs) do
          if key:match("^is_") then d[key]=value end
        end
      end
      d.sixtofour,d.teredo=N,N
      if raw:sub(1,2)=="\32\2" then d.sixtofour=address(4,number(raw:sub(3,6))) end
      if raw:sub(1,4)=="\32\1\0\0" then
        d.teredo=P.tuple({address(4,number(raw:sub(5,8))),address(4,0xffffffff-number(raw:sub(13)))})
      end
      if scope then
        d.exploded=d.exploded.."%"..scope
        d.scope_id=scope
        d.compressed=d.compressed.."%"..scope
      end
    end
    return obj
  end
  local function pow(n) return I.shift(1,n,true) end
  local function network(ver,n,prefix,obj,scope)
    obj=obj or P.instance(G["IPv"..ver.."Network"])
    local d=obj.attrs
    local bits=ver==4 and 32 or 128
    local size=pow(bits-prefix)
    local host=I.sub(size,1)
    local last=I.add(n,host)
    obj.n,obj.last,obj.bits=n,last,bits
    d.version,d.max_prefixlen,d.prefixlen,d.num_addresses=ver,bits,prefix,size
    d.network_address=address(ver,n,nil,scope)
    local broadcast=address(ver,last)
    d.netmask=address(ver,I.sub(pow(bits),size))
    local text=d.network_address.attrs.compressed
    d.compressed,d.exploded=text.."/"..prefix,d.network_address.attrs.exploded.."/"..prefix
    d.with_prefixlen=d.compressed
    d.with_netmask,d.with_hostmask=text.."/"..d.netmask.attrs.compressed,text.."/"..render(pack(host,bits))
    for key,v in pairs(d.network_address.attrs) do
      if key:find("^is_") then d[key]=v and broadcast.attrs[key] end
    end
    if prefix==0 then d.is_private=false end
    return obj
  end
  local function parsePrefix(prefix,version,bits)
    local original=prefix
    local function badmask()
      raiseConstructed(P,H,G.NetmaskValueError,P.repr(original).." is not a valid netmask")
    end
    if type(prefix)=="string" and version==4 and prefix:find(".",1,true) then
      local ok,raw=pcall(v4,prefix)
      if not ok then badmask() end
      local mask=number(raw)
      -- A nonzero dotted mask with a clear high bit is a host mask. Invert it before checking contiguity.
      if mask>0 and mask<2^31 then mask=0xffffffff-mask end
      prefix=32-I.bit_length(0xffffffff-mask)
      if mask~=0x100000000-(1<<(32-prefix)) then prefix=-1 end
    elseif type(prefix)=="string" then prefix=prefix:match("^%d+$") and tonumber(prefix) end
    if math.type(prefix)~="integer" or prefix<0 or prefix>bits then badmask() end
    return prefix
  end

  local function construct(obj,ver,kind,input,strict)
    local bits=ver==4 and 32 or 128
    if type(input)=="table" and input.bits then input=input.attrs.compressed end
    local x,prefix=input,bits
    if kind~="Address" then
      if type(input)=="string" and input:find("/.*/") then invalid("Only one '/' permitted in "..P.repr(input)) end
      if P.kind(input)=="tuple" then x,prefix=P.get(input,0),P.get(input,1)
      elseif type(input)=="string" and input:find("/") then x,prefix=input:match("^(.-)/(.*)$") end
    end
    local n,scope
    if I.isint(x) then n=x
    elseif P.kind(x)=="bytes" then
      if #x.raw~=bits//8 then bounds(x,"len "..#x.raw.." != "..bits//8,bits) end
      n=number(x.raw)
    else
      local s=P.show(x)
      if s=="" then invalid("Address cannot be empty") end
      if s:find("/") then invalid("Unexpected '/' in "..P.repr(s)) end
      if ver==6 and s:find("%",1,true) then
        s,scope=s:match("^([^%%]+)%%([^%%/]+)$")
        if not s then invalid('Invalid IPv6 address: "'..P.repr(x)..'"') end
      end
      n=number(ver==4 and v4(s) or v6(s))
    end
    if kind=="Address" then return address(ver,n,obj,scope) end
    pack(n,bits)
    prefix=parsePrefix(prefix,ver,bits)
    local base=I.sub(n,I.mod(n,pow(bits-prefix)))
    if kind=="Network" then
      if strict and I.cmp(base,n)~=0 then P.fail("ValueError",P.show(input).." has host bits set") end
      return network(ver,base,prefix,obj,I.cmp(base,n)==0 and scope)
    end
    address(ver,n,obj,scope)
    local d=obj.attrs
    d.network,d.ip=network(ver,base,prefix),address(ver,n)
    if ver==6 then
      d.is_loopback=d.is_loopback and d.network.attrs.is_loopback
      d.is_unspecified=d.is_unspecified and d.network.attrs.is_unspecified
    end
    d.netmask,d.hostmask=d.network.attrs.netmask,P.attr(d.network,"hostmask")
    d.with_netmask,d.with_hostmask=d.compressed.."/"..d.netmask.attrs.compressed,d.compressed.."/"..d.hostmask.attrs.compressed
    d.compressed,d.exploded=d.compressed.."/"..prefix,d.exploded.."/"..prefix
    d.with_prefixlen=d.ip.attrs.compressed.."/"..prefix
    return obj
  end
  local function iterate(obj,hosts)
    local first,last=obj.n,obj.last
    if hosts and obj.attrs.prefixlen<obj.bits-1 then
      first=I.add(first,1)
      if obj.bits==32 then last=I.sub(last,1) end
    end
    return P.iterator(function()
      if I.cmp(first,last)>0 then return nil end
      local item=address(obj.attrs.version,first)
      first=I.add(first,1)
      return item
    end)
  end
  local cached=P.attr(P.import_module("functools",0),"cached_property")
  local net={}
  net.broadcast_address=H.call(cached,P.native(function(a)
    return address(a[1].attrs.version,a[1].last)
  end))
  net.hostmask=H.call(cached,P.native(function(a)
    return address(a[1].attrs.version,I.sub(a[1].last,a[1].n))
  end))
  net.__iter__=nativeMethod(function(a) return iterate(a[1],false) end)
  net.hosts=nativeMethod(function(a) return iterate(a[1],true) end)
  net.__contains__=nativeMethod(function(a)
    local obj,x=a[1],a[2]
    return type(x)=="table" and x.bits==obj.bits and x.last==nil and I.cmp(x.n,obj.n)>=0 and I.cmp(x.n,obj.last)<=0
  end)
  net.__getitem__=nativeMethod(function(a)
    local obj,i=a[1],P.wide_index(a[2])
    local n=I.cmp(i,0)<0 and I.add(I.add(obj.last,1),i) or I.add(obj.n,i)
    if I.cmp(n,obj.n)<0 or I.cmp(n,obj.last)>0 then P.fail("IndexError","address out of range") end
    return address(obj.attrs.version,n)
  end)
  for _,op in ipairs({"subnet_of","supernet_of","overlaps"}) do
    net[op]=nativeMethod(function(a)
      local x,y=a[1],a[2]
      if type(y)~="table" or not y.last or x.bits~=y.bits then
        P.fail("TypeError",
          type(y)=="table" and y.last and P.show(x).." and "..P.show(y).." are not of the same version" or P.show(y).." is not a network")
      end
      if op=="overlaps" then return I.cmp(x.n,y.last)<=0 and I.cmp(y.n,x.last)<=0 end
      if op=="supernet_of" then x,y=y,x end
      return I.cmp(x.n,y.n)>=0 and I.cmp(x.last,y.last)<=0
    end)
  end
  net.supernet=nativeMethod(function(a,k)
    local obj,o=a[1],H.options(k)
    local old=obj.attrs.prefixlen
    if old==0 then return obj end
    local diff=P.index(a[2] or o.prefixlen_diff or 1)
    local prefix=a[3] or o.new_prefix
    if prefix==nil or prefix==N then prefix=old-diff
    elseif diff~=1 then P.fail("ValueError", "cannot set prefixlen_diff and new_prefix") end
    prefix=P.index(prefix)
    if prefix<0 or prefix>old then
      P.fail("ValueError", "current prefixlen is "..old..", cannot have a prefixlen_diff of "..diff)
    end
    local size=pow(obj.bits-prefix)
    return network(obj.attrs.version,I.sub(obj.n,I.mod(obj.n,size)),prefix)
  end)
  R.need("python/ipranges")(P,G,H,net,network,pow)
  net._get_networks_key=nativeMethod(function(a)
    local d=a[1].attrs
    return P.tuple({d.version,d.network_address,d.netmask})
  end)
  local function compare(x,y)
    if type(y)~="table" or not y.bits or (x.last==nil)~=(y.last==nil) then return nil end
    if x.bits~=y.bits then P.fail("TypeError","different IP versions") end
    local nx,ny=x.attrs.network,y.attrs.network
    if nx and ny then
      local order=compare(nx,ny)
      if order~=0 then return order end
    elseif nx or ny then return nx and 1 or -1 end
    local order=I.cmp(x.n,y.n)
    if order==0 and x.last then return x.attrs.prefixlen-y.attrs.prefixlen end
    return order
  end
  net.compare_networks=nativeMethod(function(a)
    local result=compare(a[1],a[2])
    if not result then
      P.fail("TypeError", P.show(a[1]).." and "..P.show(a[2]).." are not of the same type")
    end
    return result<0 and -1 or result>0 and 1 or 0
  end)
  G.get_mixed_type_key=P.native(function(a,k)
    local x=H.bind(a,k,{"obj"}).obj
    if x==nil then
      P.fail("TypeError", "get_mixed_type_key() missing 1 required positional argument: 'obj'")
    end
    if type(x)~="table" or not x.bits then return P.notimpl end
    local d=x.attrs
    if x.last then return P.tuple({d.version,d.network_address,d.netmask}) end
    return P.tuple({d.version,x})
  end)
  local function addressformat(a)
    local x,spec=a[1],a[2]
    if spec=="" or spec:sub(-1)=="s" then return H.call(B.format,x.attrs.compressed,spec) end
    local prefix,sep,kind=spec:match("^(#?)(_?)([bnxX])$")
    if not kind then P.fail("TypeError","unsupported format string") end
    if kind=="n" then kind=x.bits==32 and "b" or "x" end
    local raw=x.attrs.packed.raw
    local digits={}
    for i=1,#raw do
      local b=raw:byte(i)
      if kind=="b" then
        for bit=7,0,-1 do digits[#digits+1]=tostring((b>>bit)&1) end
      else digits[#digits+1]=string.format("%02"..kind,b) end
    end
    local value=table.concat(digits)
    if sep=="_" then value=value:gsub("....","%0_"):sub(1,-2) end
    return (prefix=="#" and "0"..kind or "")..value
  end
  for _,kind in ipairs({"Address","Network","Interface"}) do
    for _,ver in ipairs({4,6}) do
      local name="IPv"..ver..kind
      local bits=ver==4 and 32 or 128
      local ns={__module__="ipaddress",_ALL_ONES=I.sub(pow(bits),1)}
      if kind=="Address" then
        G["IPV"..ver.."LENGTH"]=bits
        G["v"..ver.."_int_to_packed"]=P.native(function(a,k)
          local n=H.bind(a,k,{"address"}).address
          if not I.isint(n) then
            P.fail("TypeError", "'"..P.type_name(n).."' object has no attribute 'to_bytes'")
          end
          return P.bytes(pack(n,bits))
        end)
      end
      ns.__reduce__=nativeMethod(function(a)
        return P.tuple({a[1].cls,P.tuple({a[1].attrs.compressed})})
      end)
      if kind=="Network" then for key,v in pairs(net) do ns[key]=v end
      else ns.__int__=nativeMethod(function(a) return a[1].n end) end
      ns.__init__=nativeMethod(function(a,k)
        local strict=kind=="Network" and H.enabled(H.optional(a[3],H.options(k).strict))
        construct(a[1],ver,kind,a[2],strict)
        return N
      end)
      ns.__str__=nativeMethod(function(a) return a[1].attrs.compressed end)
      ns.__repr__=nativeMethod(function(a) return name.."('"..(a[1].attrs.compressed or "?").."')" end)
      for _,op in ipairs({"eq","ne","lt","le","ge","gt"}) do
        ns["__"..op.."__"]=nativeMethod(function(a)
          local x,y=a[1],a[2]
          if type(y)~="table" or not y.bits then return P.notimpl end
          local same=x.cls==y.cls and x.attrs.compressed==y.attrs.compressed
          if op=="eq" then return same end
          if op=="ne" then return not same end
          local order=compare(x,y)
          if not order then return P.notimpl end
          if op=="lt" then return order<0 end
          if op=="le" then return order<0 or same end
          if op=="gt" then return order>=0 and not same end
          return order>=0
        end)
      end
      ns.__hash__=nativeMethod(function(a) return H.call(B.hash,a[1].attrs.compressed) end)
      if kind~="Network" then
        ns.__format__=nativeMethod(addressformat)
        for _,op in ipairs({"add","sub"}) do
          ns["__"..op.."__"]=nativeMethod(function(a)
            if not I.isint(a[2]) then return P.notimpl end
            return H.call(a[1].cls,I[op](a[1].n,a[2]))
          end)
        end
      end
      if ver==4 and kind=="Address" then
        ns.ipv6_mapped=H.call(B.property,P.native(function(a)
          return address(6,I.add(0xffff00000000,a[1].n))
        end))
      end
      ns._string_from_ip_int=H.call(B.classmethod,P.native(function(a)
        return address(ver,P.wide_index(a[2])).attrs.compressed
      end))
      ns._prefix_from_prefix_string=H.call(B.classmethod,P.native(function(a)
        local text=a[2]
        local n=type(text)=="string" and text:match("^%d+$") and tonumber(text)
        if not n or n>bits then raiseConstructed(P,H,G.NetmaskValueError,P.repr(text).." is not a valid netmask") end
        return n
      end))
      local order
      if kind=="Network" then
        order={}
        for key in pairs(ns) do order[#order+1]=key end
        table.sort(order)
      end
      G[name]=P.class(name,kind=="Interface" and {G["IPv"..ver.."Address"]} or {},ns,order)
    end
    G["ip_"..kind:lower()]=P.native(function(a,k)
      local x=a[1]
      local ver=version(P.kind(x)=="tuple" and P.get(x,0) or x)
      local ok,result=pcall(P.call,G["IPv"..ver..kind],a,k)
      if ok then return result end
      if P.is_exception(result) and (P.matches(result,G.AddressValueError) or P.matches(result,G.NetmaskValueError)) then
        P.fail("ValueError",P.repr(x).." does not appear to be an IPv4 or IPv6 "..kind:lower())
      end
      error(result,0)
    end)
  end
end
return M
