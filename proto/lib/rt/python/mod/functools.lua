-- SPDX-License-Identifier: MIT
-- Python imports functools for callable wrappers, caching and argument binding.
local helpers = R.need("python/mod/native-helpers")
local checkPositional = helpers.checkPositional
local defineDictClass = helpers.defineDictClass
local M = {}
function M.init(P, G)
  local N,B,fail=P.none,P.builtins,P.fail
  local function single(f)
    return P.native(function(a,k)
      checkPositional(P,a,k,1)
      return f(a[1])
    end)
  end
  G.reduce=P.native(function(a,k)
    if #k>0 or #a<2 or #a>3 then fail("TypeError") end
    local src,total=P.iter(a[2]),a[3]
    if total==nil then total=src() end
    if total==nil then fail("TypeError","reduce() of empty iterable with no initial value") end
    for v in src do total=P.call(a[1],{total,v},{}) end
    return total
  end)
  local function callable(name,method)
    local ns={__module__="functools"}
    local cls=defineDictClass(P, name, {}, ns, {})
    ns.__call__=P.native_method(function(a,k)
      local obj=table.remove(a,1)
      return obj.invoke(a,k)
    end)
    if method then
      ns.__get__=P.native_method(function(a)
        if a[2]==N then return a[1] end
        return {tag="bound",fn=a[1],receiver=a[2]}
      end)
    end
    return cls
  end
  local partial=callable("partial")
  G.partial=partial
  partial.namespace.__new__=P.native(function(a,k)
    local cls=table.remove(a,1)
    if P.kind(cls)~="class" or not P.issubclass(cls,partial) then fail("TypeError") end
    local f=table.remove(a,1)
    if not f or not P.call(B.callable,{f},{}) then fail("TypeError","the first argument must be callable") end
    local obj,kw=P.instance(cls),P.dict()
    for _,p in ipairs(k) do P.set(kw,p[1],p[2]) end
    if P.isinstance(f,partial) and not f.attributes then
      local combined={table.unpack(f.args.data)}
      for _,v in ipairs(a) do combined[#combined+1]=v end
      local merged=P.dict_copy(f.keywords)
      P.update(merged,kw)
      f,a,kw=f.func,combined,merged
    end
    obj.func,obj.args,obj.keywords=f,P.tuple(a),kw
    obj.is_partial=true
    obj.invoke=function(args,keys)
      local all={table.unpack(obj.args.data)}
      for _,v in ipairs(args) do all[#all+1]=v end
      local merged=P.dict_copy(obj.keywords)
      for _,p in ipairs(keys) do P.set(merged,p[1],p[2]) end
      local out={}
      for key in P.iter(merged) do out[#out+1]={key,P.get(merged,key)} end
      return P.call(obj.func,all,out)
    end
    return obj
  end)
  partial.generic=true
  for _,key in ipairs({"func","args","keywords"}) do
    partial.namespace[key]=P.call(B.property,{single(function(obj) return obj[key] end)},{})
  end
  partial.namespace.__reduce__=P.native_method(function(a)
    local obj=a[1]
    local state=P.tuple({obj.func,obj.args,obj.keywords,obj.attributes or N})
    return P.tuple({obj.cls,P.tuple({obj.func}),state})
  end)
  partial.namespace.__setstate__=P.native_method(function(a,k)
    local obj,state=a[1],a[2]
    if #k>0 or #a~=2 or P.kind(state)~="tuple" or state.n~=4 then fail("TypeError") end
    local f,args,kw,d=table.unpack(state.data)
    if not P.call(B.callable,{f},{}) or P.kind(P.payload(args))~="tuple"
      or kw~=N and P.kind(P.payload(kw))~="dict" or d~=N and P.kind(d)~="dict" then fail("TypeError") end
    local values=P.payload(args)
    if kw==N then kw=P.dict() elseif P.kind(kw)~="dict" then kw=P.dict_copy(P.payload(kw)) end
    obj.func,obj.args,obj.keywords=f,values,kw
    obj.attributes=nil
    if d~=N then obj.attributes=d end
    return N
  end)
  partial.namespace.__repr__=P.native_method(function(a)
    local obj=a[1]
    if obj.rendering then return "..." end
    obj.rendering=true
    local guard <close> = setmetatable({}, {__close=function() obj.rendering=nil end})
    local args,kw=obj.args,obj.keywords
    local parts={P.repr(obj.func)}
    for _,v in ipairs(args.data) do parts[#parts+1]=P.repr(v) end
    for key in P.iter(kw) do parts[#parts+1]=P.call(B.str,{key},{}).."="..P.repr(P.get(kw,key)) end
    return P.attr(obj.cls,"__module__").."."..obj.cls.qualname.."("..table.concat(parts,", ")..")"
  end)
  G.WRAPPER_UPDATES=P.tuple({"__dict__"})
  G.WRAPPER_ASSIGNMENTS=P.tuple({"__module__","__name__","__qualname__","__doc__","__annotations__","__type_params__"})
  local fn=R.need("python/nativeargs")(P)
  local function update(wrapper,f,assigned,updated)
    if assigned==nil then assigned=G.WRAPPER_ASSIGNMENTS end
    if updated==nil then updated=G.WRAPPER_UPDATES end
    local absent=P.instance(B.object)
    for key in P.iter(assigned) do
      local value=P.call(B.getattr,{f,key,absent},{})
      if value~=absent then P.setattr(wrapper,key,value) end
    end
    for key in P.iter(updated) do
      local target
      if key=="__dict__" and P.kind(wrapper)=="instance" and wrapper.cls.has_dict and not wrapper.cls.order then
        target=P.attribute_dict(wrapper)
      else target=P.attr(wrapper,key) end
      local source=P.call(B.getattr,{f,key,P.dict()},{})
      P.call(P.attr(target,"update"),{source},{})
    end
    P.setattr(wrapper,"__wrapped__",f)
    return wrapper
  end
  G.update_wrapper=fn({"wrapper","wrapped","assigned","updated"},2,update)
  G.wraps=fn({"wrapped","assigned","updated"},1,function(f,assigned,updated)
    return single(function(w) return update(w,f,assigned,updated) end)
  end)
  local wrapper=callable("_lru_cache_wrapper",true)
  wrapper.namespace.__reduce__=P.native_method(function(a)
    return P.attr(a[1],"__qualname__")
  end)
  local info=P.class("CacheInfo",{B.tuple},{__module__="functools"})
  G._CacheInfo=info
  local H=R.need("python/stdlib")(P)
  local fields={"hits","misses","maxsize","currsize"}
  info.constructor=P.native(function(a,k)
    local opts=H.bind(a,k,fields)
    local result,data=P.instance(info),{}
    for i,key in ipairs(fields) do
      if opts[key]==nil then fail("TypeError") end
      data[i]=opts[key]
      P.write_attribute(result,key,data[i])
    end
    result.storage=P.tuple(data)
    return result
  end)
  info.namespace.__repr__=P.native_method(function(a)
    local data=a[1].storage.data
    return ("CacheInfo(hits=%d, misses=%d, maxsize=%s, currsize=%d)"):format(data[1],data[2],P.repr(data[3]),data[4])
  end)
  local function cache(f,max,typed)
    local obj=update(P.instance(wrapper),f)
    local entries,head,tail,hits,misses
    local function clear()
      entries,head,tail,hits,misses=P.dict(),nil,nil,0,0
      return N
    end
    clear()
    local function unlink(node)
      if node.prev then node.prev.next=node.next else head=node.next end
      if node.next then node.next.prev=node.prev else tail=node.prev end
    end
    local function append(node)
      node.prev,node.next=tail,nil
      if tail then tail.next=node else head=node end
      tail=node
    end
    local marker=P.instance(B.object)
    obj.invoke=function(a,k)
      local key={table.unpack(a)}
      if #k>0 then key[#key+1]=marker end
      for _,p in ipairs(k) do
        key[#key+1]=p[1]
        key[#key+1]=p[2]
      end
      if typed then
        for _,v in ipairs(a) do key[#key+1]=P.typeof(v) end
        for _,p in ipairs(k) do key[#key+1]=P.typeof(p[2]) end
      end
      if not typed and #key==1 and (P.ints.isint(key[1]) or type(key[1])=="string") then key=key[1]
      else key=P.tuple(key) end
      local node,hash
      if max~=0 then node,hash=P.lookup(entries,key) end
      if node then
        hits=hits+1
        unlink(node)
        append(node)
        return node.value
      end
      misses=misses+1
      local v=P.call(f,a,k)
      if max==0 then return v end
      node={key=key,value=v,known_hash=hash}
      if not P.lookup(entries,key,node) then
        P.insert_known(entries,key,node,node)
        append(node)
        if max~=N and entries.n>max then
          P.pop(entries,head.key,nil,head)
          unlink(head)
        end
      end
      return v
    end
    P.setattr(obj,"cache_clear",P.native(clear))
    P.setattr(obj,"cache_info",P.native(function()
      return H.call(info,hits,misses,max,entries.n)
    end))
    P.setattr(obj,"cache_parameters",P.native(function()
      local d=P.dict()
      P.set(d,"maxsize",max)
      P.set(d,"typed",typed)
      return d
    end))
    return obj
  end
  G.cache=single(function(f) return cache(f,N,false) end)
  G.lru_cache=P.native(function(a,k)
    local opts=H.bind(a,k,{"maxsize","typed"})
    local max,typed=opts.maxsize,opts.typed
    if max==nil then max=128 end
    if max~=N then
      if P.call(B.callable,{max},{}) then return cache(max,128,typed~=nil and P.truth(typed)) end
      max=math.max(0,P.index(max))
    end
    return single(function(f) return cache(f,max,typed~=nil and P.truth(typed)) end)
  end)
  local prop={__module__="functools"}
  G.cached_property=defineDictClass(P, "cached_property",{},prop)
  prop.__init__=P.native_method(function(a,k)
    checkPositional(P,a,k,2)
    a[1].fn=a[2]
    P.setattr(a[1],"attrname",N)
    P.setattr(a[1],"__doc__",H.get(a[2],"__doc__"))
    P.setattr(a[1],"__module__",H.get(a[2],"__module__"))
    P.setattr(a[1],"func",a[2])
    return N
  end)
  prop.__set_name__=P.native_method(function(a)
    if a[1].key and a[1].key~=a[3] then
      fail("TypeError","Cannot assign the same cached_property to two different names ("..P.repr(a[1].key).." and "..P.repr(a[3])..").")
    end
    a[1].key=a[3]
    P.setattr(a[1],"attrname",a[3])
    return N
  end)
  prop.__get__=P.native_method(function(a)
    local desc,obj=a[1],a[2]
    if obj==N then return desc end
    if not desc.key then fail("TypeError","Cannot use cached_property instance without calling __set_name__ on it.") end
    local d=H.get(obj,"__dict__")
    local name=P.repr(P.typeof(obj).name)
    if d==N then fail("TypeError","No '__dict__' attribute on "..name.." instance to cache "..P.repr(desc.key).." property.") end
    local value=H.method(d,"get",desc.key,desc)
    if value~=desc then return value end
    value=P.call(desc.fn,{obj},{})
    if P.kind(d)~="dict" and not P.special_raw(d,"__setitem__") then
      fail("TypeError","The '__dict__' attribute on "..name.." instance does not support item assignment for caching "..P.repr(desc.key).." property.")
    end
    P.set(d,desc.key,value)
    return value
  end)
  local ops={__lt__="Lt",__le__="LtE",__gt__="Gt",__ge__="GtE",__eq__="Eq",__ne__="NotEq"}
  G.cmp_to_key=single(function(cmp)
    local ns={}
    local cls=defineDictClass(P, "KeyWrapper",{},ns)
    for name,op in pairs(ops) do
      ns[name]=P.native_method(function(a)
        return P.compare(op,P.call(cmp,{a[1].item,a[2].item},{}),0)
      end)
    end
    return single(function(x)
      local obj=P.instance(cls)
      obj.item=x
      P.setattr(obj,"obj",x)
      return obj
    end)
  end)
  local order={"__lt__","__le__","__gt__","__ge__"}
  local derived={}
  for _,root in ipairs(order) do
    derived[root]={}
    for _,name in ipairs(order) do
      if root~=name then
        local key="_"..name:sub(3,4).."_from_"..root:sub(3,4)
        local fn=P.native_method(function(a,k)
          checkPositional(P,a,k,2)
          local x,y=a[1],a[2]
          local result=P.call(P.attr(x,root),{y},{})
          if result==P.notimpl then return result end
          local yes=P.truth(result)
          local reverse=root:sub(3,3)~=name:sub(3,3)
          if reverse then yes=not yes end
          if reverse and root:sub(4,4)~=name:sub(4,4) then return yes end
          if name:sub(4,4)=="e" then return yes or P.truth(P.eq(x,y)) end
          return yes and not P.truth(P.eq(x,y))
        end)
        G[key]=P.named_descriptor(fn,name)
        derived[root][name]=G[key]
      end
    end
  end
  G.total_ordering=single(function(cls)
    local root
    for _,name in ipairs(order) do
      if cls.namespace[name] then
        root=name
        break
      end
    end
    if not root then fail("ValueError","must define at least one ordering operation: < > <= >=") end
    for name,method in pairs(derived[root]) do
      if not cls.namespace[name] then
        P.setattr(cls,name,method)
      end
    end
    return cls
  end)
  G.singledispatch=single(function(f)
    local registry=P.dict()
    P.set(registry,B.object,f)
    local function dispatch(cls)
      local direct=P.lookup(registry,cls)
      if direct then return direct end
      if cls==B.bool and P.has(registry,B.int) then return P.get(registry,B.int) end
      for _,base in ipairs(cls.mro or {}) do
        local fn=P.lookup(registry,base)
        if base~=B.object and fn then return fn end
      end
      local best
      for candidate in P.iter(registry) do
        if candidate~=B.object and H.call(B.issubclass,cls,candidate) then
          if not best or H.call(B.issubclass,candidate,best) then best=candidate
          elseif not H.call(B.issubclass,best,candidate) then
            fail("RuntimeError","Ambiguous dispatch: "..P.repr(best).." or "..P.repr(candidate))
          end
        end
      end
      return P.get(registry,best or B.object)
    end
    local obj=update(P.instance(wrapper),f)
    obj.invoke=function(a,k)
      if #a==0 then fail("TypeError",P.attr(f,"__name__").." requires at least 1 positional argument") end
      return P.call(dispatch(P.typeof(a[1])),a,k)
    end
    P.setattr(obj,"registry",P.mapping_proxy(registry))
    P.setattr(obj,"dispatch",single(dispatch))
    P.setattr(obj,"register",P.native(function(a,k)
      if #a<1 or #a>2 or #k>0 then fail("TypeError") end
      local cls,fn,key=a[1],a[2]
      local target=cls
      if P.isinstance(cls,B.classmethod) or P.isinstance(cls,B.staticmethod) then target=cls.callable end
      if P.kind(target)=="function" and fn==nil then
        fn=cls
        local annotations=P.attr(target,"__annotations__")
        key=P.iter(annotations)()
        if not key then fail("TypeError","Invalid first argument to register()") end
        cls=P.get(annotations,key)
        if type(cls)=="string" then cls=P.get(H.method(P.import_module("typing",0),"get_type_hints",target),key) end
      end
      local classes=P.kind(cls)=="union" and cls.args.data or {cls}
      for _,item in ipairs(classes) do
        if not P.is_type(item) then
          if key then fail("TypeError","Invalid annotation for "..P.repr(key)..". "..P.repr(cls).." is not a class.") end
          fail("TypeError","Invalid first argument to register(). "..P.repr(cls).." is not a class.")
        end
      end
      local function register(g)
        for _,item in ipairs(classes) do P.set(registry,item,g) end
        return g
      end
      if fn then return register(fn) end
      return single(register)
    end))
    return obj
  end)
  R.need("python/functools_methods")(P,G)
end
return M
