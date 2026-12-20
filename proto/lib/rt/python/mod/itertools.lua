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
      if P.kind(sub)~="class" or not P.issubclass(sub,cls) then fail("TypeError") end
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
  local function def(name,low,high,keys,f,options)
    options=options or {}
    G[name]=P.native(function(a,k)
      if options.maxPositional and #a>options.maxPositional then fail("TypeError") end
      P.fill_keywords(a,k,function(name) return keys[name] end)
      for i=1,low do
        if a[i]==nil then fail("TypeError") end
      end
      if #a>high then fail("TypeError") end
      return f(table.unpack(a,1,high))
    end)
    if not options.asFunction then iterator_class(name,G[name],next(keys)~=nil) end
  end
  local function apply(f,x)
    if f==nil or f==N then return x end
    return P.call(f,{x},{})
  end
  local bindOptions=R.need("python/testargs")(P)
  local function stateful(name,params,required,init,advance,args)
    local ns={__module__="itertools"}
    local cls=P.class(name,{},ns)
    G[name]=cls
    ns.__new__=P.native(function(a,k)
      local sub=table.remove(a,1)
      if P.kind(sub)~="class" or not P.issubclass(sub,cls) then fail("TypeError") end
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
      local msg="Pickle, copy, and deepcopy support will be removed from itertools in Python 3.14."
      H.method(P.import_module("warnings",0),"warn",msg,P.builtins.DeprecationWarning)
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
    local source,cache,i=source_of(seq),{},0
    return lazy(function()
      if source then
        local x=source()
        if x~=nil then
          cache[#cache+1]=x
          return x
        end
        source=nil
      end
      if #cache>0 then
        i=i%#cache+1
        return cache[i]
      end
    end)
  end)
  local function chain(outer)
    local inner
    return lazy(function()
      while true do
        if inner then
          local x=inner()
          if x~=nil then return x end
        end
        local seq=outer()
        if seq==nil then return end
        inner=source_of(seq)
      end
    end)
  end
  local from=P.native(function(a) return chain(P.iter(a[1])) end)
  iterator_class("chain",P.native(function(a,k)
    if #k>0 then fail("TypeError") end
    return chain(P.iter(P.tuple(a)))
  end),false)
  G.chain.namespace.from_iterable=from
  def("compress",2,2,{data=1,selectors=2},function(data,sel)
    local src,flags=P.iter(data),P.iter(sel)
    return lazy(function()
      for x in src do
        local flag=flags()
        if flag==nil then return end
        if P.truth(flag) then return x end
      end
    end)
  end)
  for _,name in ipairs({"dropwhile","takewhile","filterfalse"}) do
    def(name,2,2,{},function(f,seq)
      local src,drop=source_of(seq),name=="dropwhile"
      return lazy(function()
        for x in src do
          if name=="dropwhile" and not drop then return x end
          local yes=P.truth(apply(f,x))
          if name=="takewhile" then
            if yes then return x end
            return
          end
          if not yes then
            drop=false
            return x
          end
        end
      end)
    end)
  end
  def("starmap",2,2,{},function(f,seq)
    local src=source_of(seq)
    return lazy(function()
      local x=src()
      if x==nil then return end
      return P.call(f,H.array(x),{})
    end)
  end)
  def("accumulate",1,3,{iterable=1,func=2,initial=3},function(seq,f,total)
    local src=source_of(seq)
    if total==N then total=nil end
    local initial=total~=nil
    return lazy(function()
      if initial then
        initial=false
        return total
      end
      local v=src()
      if v==nil then return end
      if total==nil then total=v
      elseif f==nil or f==N then total=P.bin("Add",total,v)
      else total=P.call(f,{total,v},{}) end
      return total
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
  def("islice",2,4,{},function(seq,start,stop,step)
    if stop==nil then start,stop=0,start end
    start=start==N and 0 or P.index(start)
    stop=stop==N and math.maxinteger or P.index(stop)
    step=(step==nil or step==N) and 1 or P.index(step)
    if step<1 then fail("ValueError","Step for islice() must be a positive integer or None.") end
    if stop<0 then fail("ValueError","Stop argument for islice() must be None or an integer: 0 <= x <= sys.maxsize.") end
    if start<0 then fail("ValueError","Indices for islice() must be None or an integer: 0 <= x <= sys.maxsize.") end
    local src,i=source_of(seq),0
    return lazy(function()
      while i<start do
        if src()==nil then return end
        i=i+1
      end
      if i>=stop then return end
      start=i+math.min(step,stop-i)
      i=i+1
      return src()
    end)
  end)
  G.zip_longest=P.native(function(a,k)
    local fill=N
    for _,p in ipairs(k) do
      if p[1]~="fillvalue" then fail("TypeError") end
      fill=p[2]
    end
    local src={}
    for i,x in ipairs(a) do src[i]=P.iter(x) end
    return lazy(function()
      local row,any={},false
      for i,f in ipairs(src) do
        local x
        if f then x=f() end
        if x==nil then
          src[i]=false
          row[i]=fill
        else
          row[i]=x
          any=true
        end
      end
      if any then return P.tuple(row) end
    end)
  end)
  -- Each copy owns a node pointer. Only the leading copy fills a node.
  def("tee",1,2,{},function(seq,n)
    if n==nil then n=2 end
    n=P.index(n)
    if n<0 then fail("ValueError","n must be >= 0") end
    local src,head,out=source_of(seq),{},{}
    local running=false
    for i=1,n do
      local node=head
      out[i]=lazy(function()
        if not node.next then
          if running then fail("RuntimeError","cannot re-enter the tee iterator") end
          running=true
          local ok,value=pcall(src)
          running=false
          if not ok then error(value,0) end
          node.value=value
          node.next={}
        end
        local v=node.value
        node=node.next
        return v
      end)
    end
    return P.tuple(out)
  end,{asFunction=true})
  -- Advancing the outer iterator invalidates older groups.
  def("groupby",1,2,{iterable=1,key=2},function(seq,key)
    local src,value,current,generation=source_of(seq),nil,nil,0
    local function advance()
      value=src()
      if value~=nil then current=apply(key,value) end
    end
    local previous
    return lazy(function()
      if value==nil then advance() end
      while previous~=nil and value~=nil and P.eq(current,previous) do advance() end
      if value==nil then return end
      generation=generation+1
      local groupGeneration,target=generation,current
      previous=current
      return P.tuple({target,lazy(function()
        if generation~=groupGeneration then return end
        if value==nil then advance() end
        if value~=nil and P.eq(target,current) then
          local v=value
          value=nil
          return v
        end
      end)})
    end)
  end)
  G.product=P.native(function(a,k)
    local copies=1
    for _,p in ipairs(k) do
      if p[1]~="repeat" then fail("TypeError") end
      copies=P.index(p[2])
    end
    if copies<0 then fail("ValueError","repeat argument cannot be negative") end
    local sets,idx={},{}
    if copies>0 then
      for i,seq in ipairs(a) do sets[i]=H.array(seq) end
    end
    for i=1,#a*copies do idx[i]=1 end
    local done=false
    return lazy(function()
      if done then return end
      local row={}
      for i,j in ipairs(idx) do
        row[i]=sets[(i-1)%#a+1][j]
        if row[i]==nil then return end
      end
      done=true
      for i=#idx,1,-1 do
        if idx[i]<#sets[(i-1)%#a+1] then
          idx[i]=idx[i]+1
          done=false
          break
        end
        idx[i]=1
      end
      return P.tuple(row)
    end)
  end)
  local function selectionIterator(pool,r,perm,replace)
    local choiceAtDepth,usedIndices,depth={},{},1
    if not replace and r>#pool then depth=0 end
    return lazy(function()
      while depth>0 do
        if depth>r then
          local row={}
          for i=1,r do row[i]=pool[choiceAtDepth[i]] end
          -- Keep the last choice so the next call releases it and advances.
          depth=depth-1
          return P.tuple(row)
        end
        local j=choiceAtDepth[depth]
        if j then
          usedIndices[j]=nil
          j=j+1
        elseif depth==1 or perm then j=1
        else j=choiceAtDepth[depth-1]+(replace and 0 or 1) end
        while perm and usedIndices[j] do j=j+1 end
        local last=#pool
        if not perm and not replace then last=last-(r-depth) end
        if j>last then
          choiceAtDepth[depth]=nil
          depth=depth-1
        else
          choiceAtDepth[depth],usedIndices[j]=j,true
          depth=depth+1
        end
      end
    end)
  end

  for _,name in ipairs({"combinations","combinations_with_replacement","permutations"}) do
    local perm=name=="permutations"
    local replace=name=="combinations_with_replacement"
    def(name,perm and 1 or 2,2,{iterable=1,r=2},function(seq,r)
      local pool=H.array(seq)
      if perm and (r==nil or r==N) then r=#pool end
      r=P.index(r)
      if r<0 then fail("ValueError","r must be non-negative") end
      return selectionIterator(pool,r,perm,replace)
    end)
  end
end
return M
