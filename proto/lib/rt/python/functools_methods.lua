-- SPDX-License-Identifier: MIT
-- Install method adapters for functools.
return function(P,G)
  local H=R.need("python/stdlib")(P)
  local B,N,m=P.builtins,P.none,P.native_method
  local function bind(fn,obj,owner)
    local get=H.get(fn,"__get__")
    if get~=N then return H.call(get,obj,owner) end
    if P.kind(fn)=="function" and obj~=N then return {tag="bound",fn=fn,receiver=obj} end
    return fn
  end
  local function check(fn)
    if fn==nil or not H.call(B.callable,fn) and H.get(fn,"__get__")==N then P.fail("TypeError") end
  end
  local pm={}
  G.partialmethod=H.class("partialmethod",pm)
  pm.__init__=m(function(a,k)
    local self,fn=a[1],a[2]
    check(fn)
    self.attrs.func=fn
    self.attrs.args=P.tuple({table.unpack(a,3)})
    self.attrs.keywords=P.call(B.dict,{},k)
    return N
  end)
  pm.__get__=m(function(a)
    local t,obj,owner=a[1].attrs,a[2],a[3]
    local fn=bind(t.func,obj,owner)
    local args,kw={fn},{}
    for v in P.iter(t.args) do table.insert(args,v) end
    for key in P.iter(t.keywords) do table.insert(kw,{key,P.get(t.keywords,key)}) end
    if fn~=t.func or H.get(t.func,"__get__")~=N and obj~=N then return P.call(G.partial,args,kw) end
    local function with_receiver(receiver)
      local all={fn,receiver}
      for i=2,#args do table.insert(all,args[i]) end
      return P.call(G.partial,all,kw)
    end
    if obj~=N then return with_receiver(obj) end
    local method=P.native(function(values,keys)
      if #values==0 then P.fail("TypeError") end
      return P.call(with_receiver(table.remove(values,1)),values,keys)
    end)
    method.partial_method=t
    return method
  end)
  local sd={}
  G.singledispatchmethod=H.class("singledispatchmethod",sd)
  sd.__init__=m(function(a,k)
    if #a~=2 or #k>0 then P.fail("TypeError") end
    check(a[2])
    local attrs=a[1].attrs
    attrs.func=a[2]
    attrs.dispatcher=H.call(G.singledispatch,a[2])
    attrs.register=P.attr(attrs.dispatcher,"register")
    return N
  end)
  sd.__get__=m(function(a)
    local attrs,obj,owner=a[1].attrs,a[2],a[3]
    local proxy=H.call(G.partial,P.native(function(args,kw)
      if #args==0 then P.fail("TypeError",P.attr(attrs.func,"__name__").." requires at least 1 positional argument") end
      local fn=H.method(attrs.dispatcher,"dispatch",P.typeof(args[1]))
      return P.call(bind(fn,obj,owner),args,kw)
    end))
    H.call(G.update_wrapper,proxy,attrs.func)
    P.setattr(proxy,"register",attrs.register)
    return proxy
  end)
end
