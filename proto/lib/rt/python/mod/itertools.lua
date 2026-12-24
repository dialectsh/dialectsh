-- SPDX-License-Identifier: MIT
-- Python imports itertools for lazy iterator constructors and iteration state.
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local nativeMethod=P.native_method
  local N,fail=P.none,P.fail
  local function lazy(step)
    local done=false
    return P.iterator(function()
      if done then return nil end
      local x=step()
      done=x==nil
      return x
    end)
  end
  local function iterator_class(name,ctor,accepts)
    local ns={__module__="itertools"}
    local cls=P.class(name,{},ns)
    cls.constructor=P.native(function(a,k)
      local it=P.call(ctor,a,k)
      it.cls=cls
      return it
    end)
    ns.__new__=P.native(function(a,k)
      local sub=table.remove(a,1)
      if P.kind(sub)~="class" or not P.issubclass(sub,cls) then
        fail("TypeError", P.bad_allocation("itertools."..name,sub))
      end
      if sub==cls then return P.call(cls.constructor,a,k) end
      local obj=P.instance(sub)
      if not accepts and P.special_raw(obj,"__init__")~=P.builtins.object.namespace.__init__ then k={} end
      obj.source=P.call(ctor,a,k)
      return obj
    end)
    ns.__iter__=nativeMethod(function(a) return a[1] end)
    ns.__next__=nativeMethod(function(a)
      return P.call(P.builtins.next,{a[1].source or a[1]},{})
    end)
    G[name]=cls
  end
  local function missing_argument(name,keys,low,given,place)
    for key,i in pairs(keys) do
      if i==place then fail("TypeError",name.."() missing required argument '"..key.."' (pos "..i..")") end
    end
    fail("TypeError",name.." expected "..low.." arguments, got "..given)
  end
  local function def(name,low,high,keys,f,options)
    options=options or {}
    G[name]=P.native(function(a,k)
      if options.maxPositional and #a>options.maxPositional then
        fail("TypeError",
          name.."() takes at most "..options.maxPositional.." positional argument"..(options.maxPositional==1 and "" or "s").." ("..#a.." given)")
      end
      P.fill_keywords(a,k,function(name) return keys[name] end)
      for i=1,low do
        if a[i]==nil then missing_argument(name,keys,low,#a,i) end
      end
      if #a>high then P.too_many(#a,low,high) end
      return f(table.unpack(a,1,high))
    end)
    if not options.asFunction then iterator_class(name,G[name],next(keys)~=nil) end
  end
  local function apply(f,x)
    if f==nil or f==N then return x end
    return P.call(f,{x},{})
  end
  local bindOptions=R.need("python/testargs")(P)
  local function deprecated()
    local msg="Pickle, copy, and deepcopy support will be removed from itertools in Python 3.14."
    H.method(P.import_module("warnings",0),"warn",msg,P.builtins.DeprecationWarning)
  end
  local function reducible(obj,save,restore)
    obj.reduce=function()
      deprecated()
      local args,state,factory=save()
      return P.tuple({factory or obj.cls,P.tuple(args),state})
    end
    if restore then
      obj.setstate=function(state)
        deprecated()
        restore(state)
        return N
      end
    end
    return obj
  end
  local function stateful(name,params,required,init,advance,args)
    local ns={__module__="itertools"}
    local cls=P.class(name,{},ns)
    G[name]=cls
    ns.__new__=P.native(function(a,k)
      local sub=table.remove(a,1)
      if P.kind(sub)~="class" or not P.issubclass(sub,cls) then
        fail("TypeError", P.bad_allocation("itertools."..name,sub))
      end
      local options=bindOptions(a,k,params,required)
      local obj=P.instance(sub)
      init(obj,options)
      return obj
    end)
    ns.__iter__=nativeMethod(function(a) return a[1] end)
    ns.__next__=nativeMethod(function(a)
      local value=advance(a[1])
      if value==nil then fail("StopIteration") end
      return value
    end)
    cls.advance=advance
    ns.__repr__=nativeMethod(function(a)
      local parts={}
      for i,x in ipairs(args(a[1])) do parts[i]=P.repr(x) end
      return a[1].cls.name.."("..table.concat(parts,", ")..")"
    end)
    ns.__reduce__=nativeMethod(function(a)
      deprecated()
      return P.tuple({a[1].cls,P.tuple(args(a[1]))})
    end)
    return ns
  end
  local function numeric(x)
    if x==nil or type(x)=="boolean" or P.kind(x)=="number" or P.is_complex(x) then return true end
    return P.special_raw(x,"__index__") or P.special_raw(x,"__float__") or P.special_raw(x,"__int__")
  end
  stateful("count","start step",0,function(obj,o)
    if not numeric(o.start) or not numeric(o.step) then fail("TypeError","a number is required") end
    obj.current,obj.delta=o.start,o.step
    if obj.current==nil then obj.current=0 end
    if obj.delta==nil then obj.delta=1 end
  end,function(obj)
    local v=obj.current
    obj.current=P.bin("Add",v,obj.delta)
    return v
  end,function(obj)
    if math.type(obj.delta)=="integer" and obj.delta==1 then return {obj.current} end
    return {obj.current,obj.delta}
  end)
  local rep=stateful("repeat","object times",1,function(obj,o)
    obj.item=o.object
    if o.times~=nil then obj.left=math.max(0,P.index(o.times)) end
  end,function(obj)
    if obj.left==0 then return end
    if obj.left then obj.left=obj.left-1 end
    return obj.item
  end,function(obj) return {obj.item,obj.left} end)
  rep.__length_hint__=nativeMethod(function(a)
    if not a[1].left then fail("TypeError","len() of unsized object") end
    return a[1].left
  end)
  local function source_of(seq)
    local cls=P.typeof(seq)
    if cls==G.count or cls==G["repeat"] then
      return function() return cls.advance(seq) end
    end
    return P.iter(seq)
  end
  def("cycle",1,1,{},function(seq)
    local input,cache,replay=P.iter_object(seq),P.list({}),false
    local source=P.consume(input)
    local i=0
    local obj=lazy(function()
      if source then
        local x=source()
        if x~=nil then
          if not replay then P.push(cache,x) end
          return x
        end
        source,input,replay=nil,nil,true
      end
      if cache.n>0 then
        i=i%cache.n+1
        return cache.data[i]
      end
    end)
    return reducible(obj,function()
      local it=input
      if not it then
        it=P.iter_object(cache)
        it.setstate(i)
      end
      return {it},P.tuple({cache,replay})
    end,function(state)
      if P.kind(state)~="tuple" or state.n~=2 or P.kind(state.data[1])~="list" then
        fail("TypeError", "state is not a pair of a list and a flag")
      end
      replay=P.index(state.data[2])~=0
      cache,i=state.data[1],0
    end)
  end)
  local function chain(outer)
    local inner,next_inner
    local next_outer=P.consume(outer)
    local obj=P.iterator(function()
      while true do
        if next_inner then
          local x=next_inner()
          if x~=nil then return x end
          inner,next_inner=nil,nil
        end
        local seq=next_outer()
        if seq==nil then return end
        inner=P.iter_object(seq)
        next_inner=P.consume(inner)
      end
    end)
    obj.cls=G.chain
    return reducible(obj,function()
      return {},P.tuple({outer,inner})
    end,function(state)
      if P.kind(state)~="tuple" or state.n<1 or state.n>2 then
        fail("TypeError", "argument must be a tuple of one or two iterators")
      end
      for _,it in ipairs(state.data) do
        if not P.has_next(it) then fail("TypeError","Arguments must be iterators.") end
      end
      outer,inner=table.unpack(state.data)
      next_outer=P.consume(outer)
      next_inner=inner and P.consume(inner)
    end)
  end
  iterator_class("chain",P.native(function(a,k)
    if #k>0 then P.bad_call(a, k, 0) end
    return chain(P.iter_object(P.tuple(a)))
  end),false)
  G.chain.namespace.from_iterable=P.native(function(a,k)
    if #a~=1 or #k>0 then P.bad_call(a, k, 1, 1) end
    return chain(P.iter_object(a[1]))
  end)
  def("compress",2,2,{data=1,selectors=2},function(data,sel)
    local inputs={P.iter_object(data),P.iter_object(sel)}
    local src,flags=P.consume(inputs[1]),P.consume(inputs[2])
    local obj=lazy(function()
      for x in src do
        local flag=flags()
        if flag==nil then return end
        if P.truth(flag) then return x end
      end
    end)
    return reducible(obj,function() return inputs end)
  end)
  for _,name in ipairs({"dropwhile","takewhile","filterfalse"}) do
    def(name,2,2,{},function(f,seq)
      local input=P.iter_object(seq)
      local src,switched=P.consume(input),false
      local obj=lazy(function()
        if switched then
          if name=="dropwhile" then return src() end
          return
        end
        for x in src do
          local yes=P.truth(apply(f,x))
          if name=="takewhile" then
            if yes then return x end
            switched=true
            return
          end
          if not yes then
            switched=name=="dropwhile"
            return x
          end
        end
      end)
      local function save()
        if name=="filterfalse" then return {f,input} end
        return {f,input},switched and 1 or 0
      end
      local function restore(state) switched=P.truth(state) end
      return reducible(obj,save,name~="filterfalse" and restore)
    end)
  end
  def("starmap",2,2,{},function(f,seq)
    local input=P.iter_object(seq)
    local src=P.consume(input)
    local obj=lazy(function()
      local x=src()
      if x==nil then return end
      return P.call(f,H.array(x),{})
    end)
    return reducible(obj,function() return {f,input} end)
  end)
  def("accumulate",1,3,{iterable=1,func=2,initial=3},function(seq,f,total)
    local input=P.iter_object(seq)
    local src=source_of(input)
    if f==nil then f=N end
    if total==N then total=nil end
    local initial=total~=nil
    local obj=lazy(function()
      if initial then
        initial=false
        return total
      end
      local v=src()
      if v==nil then return end
      if total==nil then total=v
      elseif f==N then total=P.bin("Add",total,v)
      else total=P.call(f,{total,v},{}) end
      return total
    end)
    return reducible(obj,function()
      if initial or total==N then
        local items=H.call(G.chain,P.tuple({total}),input)
        if initial then return {items,f},N end
        -- None as a running total cannot be a pickle BUILD state.
        return {H.call(G.accumulate,items,f),1,N},N,G.islice
      end
      return {input,f},H.optional(total,N)
    end,function(value)
      initial,total=false,value
    end)
  end,{maxPositional=2})
  def("pairwise",1,1,{},function(seq)
    local src,last=source_of(seq)
    return lazy(function()
      if last==nil then last=src() end
      if last==nil then return end
      local x=last
      last=src()
      if last~=nil then return P.tuple({x,last}) end
    end)
  end)
  def("batched",2,3,{n=2,strict=3},function(seq,n,strict)
    n=P.index(n)
    if n<1 then fail("ValueError","n must be at least one") end
    local src=source_of(seq)
    return lazy(function()
      local a={}
      for i=1,n do
        a[i]=src()
        if a[i]==nil then
          if i==1 then return end
          if strict~=nil and P.truth(strict) then fail("ValueError","batched(): incomplete batch") end
          break
        end
      end
      return P.tuple(a)
    end)
  end,{maxPositional=2})
  local function slice_index(x,default,min,message)
    if x==nil or x==N then return default end
    local ok,value=pcall(P.index,x)
    if not ok and not (P.matches(value,P.builtins.TypeError) or P.matches(value,P.builtins.OverflowError)) then
      error(value,0)
    end
    if not ok or value<min then fail("ValueError",message) end
    return value
  end
  def("islice",2,4,{},function(seq,start,stop,step)
    if stop==nil then start,stop=0,start end
    start=slice_index(start,0,0,"Indices for islice() must be None or an integer: 0 <= x <= sys.maxsize.")
    local bound=slice_index(stop,math.maxinteger,0,"Stop argument for islice() must be None or an integer: 0 <= x <= sys.maxsize.")
    step=slice_index(step,1,1,"Step for islice() must be a positive integer or None.")
    local input,i=P.iter_object(seq),0
    local src=source_of(input)
    local function finish() input,src=nil,nil end
    local obj=lazy(function()
      while i<start do
        if src()==nil then return finish() end
        i=i+1
      end
      if i>=bound then return finish() end
      local item=src()
      if item==nil then return finish() end
      start=i+math.min(step,bound-i)
      i=i+1
      return item
    end)
    return reducible(obj,function()
      if not input then return {P.iter_object(P.list({})),0},0 end
      return {input,start,stop==N and N or bound,step},i
    end,function(value) i=P.index(value) end)
  end)
  iterator_class("zip_longest",P.native(function(a,k)
    local fill=N
    for _,p in ipairs(k) do
      if p[1]~="fillvalue" then P.bad_keyword(p[1]) end
      fill=p[2]
    end
    local src,inputs={},{}
    for i,x in ipairs(a) do
      inputs[i]=P.iter_object(x)
      src[i]=P.consume(inputs[i])
    end
    local obj=lazy(function()
      local row,any={},false
      for i,f in ipairs(src) do
        local x
        if f then x=f() end
        if x==nil then
          if src[i] then inputs[i]=P.tuple({}) end
          src[i]=false
          row[i]=fill
        else
          row[i]=x
          any=true
        end
      end
      if any then return P.tuple(row) end
    end)
    return reducible(obj,function() return {table.unpack(inputs)},fill end,function(value) fill=value end)
  end),true)
  R.need("python/iterator_tee")(P,G,H,def,lazy,reducible,source_of,deprecated)
  -- Advancing the outer iterator invalidates older groups.
  def("_grouper",2,2,{},function(parent,target)
    if P.typeof(parent)~=G.groupby then
      fail("TypeError", "_grouper() argument 1 must be itertools.groupby, not "..P.type_name(parent))
    end
    return parent.group(target)
  end)
  def("groupby",1,2,{iterable=1,key=2},function(seq,key)
    if key==nil then key=N end
    local input=P.iter_object(seq)
    local src=source_of(input)
    local value,current,previous,active
    local function advance()
      local item=src()
      if item==nil then value,current=nil,nil return end
      current,value=apply(key,item),item
    end
    local function same(target)
      return rawequal(target,current) or P.truth(P.eq(target,current))
    end
    local parent
    parent=lazy(function()
      active=nil
      if value==nil then advance() end
      while previous~=nil and value~=nil and same(previous) do advance() end
      if value==nil then return end
      previous=current
      return P.tuple({current,parent.group(current)})
    end)
    parent.group=function(target)
      local child
      child=lazy(function()
        if active~=child then return end
        if value==nil then advance() end
        if value==nil or not same(target) or active~=child then return end
        local item=value
        value=nil
        return item
      end)
      child.cls=G._grouper
      active=child
      return reducible(child,function()
        if active~=child then return {P.tuple({})},nil,P.reduce_builtin("iter") end
        return {parent,target}
      end)
    end
    return reducible(parent,function()
      local args={input,key}
      if value==nil or previous==nil then return args end
      return args,P.tuple({current,value,previous})
    end,function(state)
      if P.kind(state)~="tuple" or state.n~=3 then fail("TypeError", "state must be a tuple of three") end
      current,value,previous=table.unpack(state.data)
    end)
  end)
  R.need("python/iterator_pools")(P,H,def,iterator_class,lazy,reducible)
end
return M
