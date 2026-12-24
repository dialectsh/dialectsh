-- SPDX-License-Identifier: MIT
-- Implement address range operations for ipaddress.
return function(P,G,H,net,network,pow)
  local I=P.ints
  local function zeros(n,bits)
    local count=0
    while count<bits and I.cmp(I.mod(n,pow(count+1)),0)==0 do count=count+1 end
    return count
  end
  G._count_righthand_zero_bits=P.native(function(a,k)
    local v=H.bind(a,k,{"number","bits"})
    if not I.isint(v.number) then P.fail("TypeError", P.must_be("number","int",v.number)) end
    return zeros(v.number,P.index(v.bits))
  end)
  G._find_address_range=P.native(function(a,k)
    local items=H.bind(a,k,{"addresses"}).addresses
    return P.generator(function()
      local start,last
      for x in P.iter(items) do
        if last and I.cmp(x.n,I.add(last.n,1))~=0 then
          P.yieldval(P.tuple({start,last}))
          start=nil
        end
        start,last=start or x,x
      end
      if start then P.yieldval(P.tuple({start,last})) end
      return P.none
    end)
  end)
  local function blocks(first,last,bits,existing)
    local ver=bits==32 and 4 or 6
    while I.cmp(first,last)<=0 do
      local count=I.add(I.sub(last,first),1)
      local exp=math.min(zeros(first,bits),I.bit_length(count)-1)
      local prior=existing and existing[P.show(first)]
      if prior and prior.attrs.prefixlen==bits-exp then P.yieldval(prior)
      else P.yieldval(network(ver,first,bits-exp)) end
      first=I.add(first,pow(exp))
    end
  end
  local function check(x)
    if type(x)~="table" or not x.bits or not x.n then
      P.fail("TypeError", P.repr(x).." is not an IP address or network")
    end
    local v=P.attr(x,"version")
    if v~=4 and v~=6 then P.fail("ValueError", "unknown IP version") end
  end
  G.summarize_address_range=P.native(function(a,k)
    local v=H.bind(a,k,{"first","last"})
    local x,y=v.first,v.last
    if x==nil or y==nil then P.missing_arguments(v,{"first","last"},2) end
    return P.generator(function()
      check(x)
      check(y)
      if x.last or y.last or x.bits~=y.bits then
        P.fail("TypeError",
          (x.last or y.last) and "first and last must be IP addresses, not networks" or P.show(x).." and "..P.show(y).." are not of the same version")
      end
      if I.cmp(x.n,y.n)>0 then P.fail("ValueError", "last IP address must be greater than first") end
      blocks(x.n,y.n,x.bits)
      return P.none
    end)
  end)
  G.collapse_addresses=P.native(function(a,k)
    local items=H.array(H.bind(a,k,{"addresses"}).addresses)
    local bits,existing=nil,{}
    for _,x in ipairs(items) do
      check(x)
      if bits and bits~=x.bits then
        P.fail("TypeError", P.show(x).." and "..P.show(items[1]).." are not of the same version")
      end
      bits=x.bits
      if x.last then
        local key=P.show(x.n)
        if not existing[key] or existing[key].attrs.prefixlen>x.attrs.prefixlen then existing[key]=x end
      end
    end
    table.sort(items,function(x,y) return I.cmp(x.n,y.n)<0 end)
    return P.generator(function()
      local first,last
      for _,x in ipairs(items) do
        if first and I.cmp(x.n,I.add(last,1))>0 then
          blocks(first,last,bits,existing)
          first,last=nil,nil
        end
        local stop=x.last or x.n
        first=first or x.n
        if not last or I.cmp(last,stop)<0 then last=stop end
      end
      if first then blocks(first,last,bits,existing) end
      return P.none
    end)
  end)
  net.address_exclude=P.native_method(function(a,k)
    local v=H.bind(a,k,{"self","other"})
    local x,y=v.self,v.other
    if y==nil then P.missing_arguments(v,{"self","other"},2) end
    return P.generator(function()
      if type(y)~="table" or not y.last then P.fail("TypeError", P.show(y).." is not a network object") end
      if not H.method(y,"subnet_of",x) then
        P.fail("ValueError", P.show(y).." not contained in "..P.show(x))
      end
      local start=x.n
      for prefix=x.attrs.prefixlen+1,y.attrs.prefixlen do
        local mid=I.add(start,pow(x.bits-prefix))
        local upper=I.cmp(y.n,mid)>=0
        P.yieldval(network(x.attrs.version,upper and start or mid,prefix))
        if upper then start=mid end
      end
      return P.none
    end)
  end)
  net.subnets=P.native_method(function(a,k)
    local v=H.bind(a,k,{"self","prefixlen_diff","new_prefix"})
    local obj=v.self
    return P.generator(function()
      local start,old=obj.n,obj.attrs.prefixlen
      if old==obj.bits then
        P.yieldval(obj)
        return P.none
      end
      local diff=P.index(H.optional(v.prefixlen_diff,1))
      local prefix=v.new_prefix
      if prefix~=nil and prefix~=P.none then
        if diff~=1 then P.fail("ValueError", "cannot set prefixlen_diff and new_prefix") end
        prefix=P.index(prefix)
      else prefix=old+diff end
      if prefix<old or prefix>obj.bits then P.fail("ValueError","invalid prefix length") end
      local size=pow(obj.bits-prefix)
      while I.cmp(start,obj.last)<=0 do
        P.yieldval(network(obj.attrs.version,start,prefix))
        start=I.add(start,size)
      end
      return P.none
    end)
  end)
end
