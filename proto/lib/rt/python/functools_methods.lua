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
    if fn==nil or not H.call(B.callable,fn) and H.get(fn,"__get__")==N then
      P.fail("TypeError", P.repr(fn).." is not callable or a descriptor")
    end
  end
  local pm={__module__="functools"}
  local function abstract(a)
    local flag=H.get(a[1].attrs.func,"__isabstractmethod__")
    return P.truth(flag)
  end
  pm.__isabstractmethod__=H.call(B.property,P.native(abstract))
  pm.__repr__=m(function(a)
    local t=a[1].attrs
    local parts={P.repr(t.func)}
    for v in P.iter(t.args) do parts[#parts+1]=P.repr(v) end
    for key in P.iter(t.keywords) do parts[#parts+1]=key.."="..P.repr(P.get(t.keywords,key)) end
    return "functools.partialmethod("..table.concat(parts,", ")..")"
  end)
  G.partialmethod=H.class("partialmethod",pm)
  pm.__init__=m(function(a,k)
    local self,fn=a[1],a[2]
    check(fn)
    local args,kwargs={},P.dict()
    if P.isinstance(fn,G.partialmethod) then
      args=H.array(fn.attrs.args)
      kwargs=P.dict_copy(fn.attrs.keywords)
      fn=fn.attrs.func
    end
    for i=3,#a do args[#args+1]=a[i] end
    for _,pair in ipairs(k) do P.set(kwargs,pair[1],pair[2]) end
    self.attrs.func,self.attrs.args,self.attrs.keywords=fn,P.tuple(args),kwargs
    return N
  end)
  pm.__get__=m(function(a)
    local t,obj,owner=a[1].attrs,a[2],a[3]
    local fn=t.func
    if not (P.kind(fn)=="instance" and fn.is_partial) then fn=bind(fn,obj,owner) end
    local args,kw={fn},{}
    for v in P.iter(t.args) do table.insert(args,v) end
    for key in P.iter(t.keywords) do table.insert(kw,{key,P.get(t.keywords,key)}) end
    if fn~=t.func then
      local result=P.call(G.partial,args,kw)
      local receiver=H.get(fn,"__self__")
      if receiver~=N then P.write_attribute(result,"__self__",receiver) end
      return result
    end
    local function with_receiver(receiver)
      local all={fn,receiver}
      for i=2,#args do table.insert(all,args[i]) end
      return P.call(G.partial,all,kw)
    end
    if obj~=N then
      local result=with_receiver(obj)
      P.write_attribute(result,"__self__",obj)
      return result
    end
    local method=P.native(function(values,keys)
      if #values==0 then
        P.fail("TypeError", H.get(fn,"__name__").." requires at least 1 positional argument")
      end
      return P.call(with_receiver(table.remove(values,1)),values,keys)
    end)
    method.partial_method=t
    method.metadata={__isabstractmethod__=abstract(a)}
    return method
  end)
  local sd={__module__="functools",__isabstractmethod__=pm.__isabstractmethod__}
  G.singledispatchmethod=H.class("singledispatchmethod",sd)
  sd.__init__=m(function(a,k)
    if #a~=2 or #k>0 then P.bad_call(a, k, 2, 2) end
    check(a[2])
    local attrs=a[1].attrs
    attrs.func=a[2]
    attrs.dispatcher=H.call(G.singledispatch,a[2])
    attrs.register=P.attr(attrs.dispatcher,"register")
    return N
  end)
  sd.__get__=m(function(a)
    local attrs,obj,owner=a[1].attrs,a[2],a[3]
    local proxy=P.native(function(args,kw)
      if #args==0 then P.fail("TypeError",P.attr(attrs.func,"__name__").." requires at least 1 positional argument") end
      local fn=H.method(attrs.dispatcher,"dispatch",P.typeof(args[1]))
      return P.call(bind(fn,obj,owner),args,kw)
    end)
    return P.wrap_native(proxy,attrs.func,{register=attrs.register,__isabstractmethod__=abstract(a)})
  end)
end
