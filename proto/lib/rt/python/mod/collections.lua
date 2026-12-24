-- SPDX-License-Identifier: MIT
-- Python imports collections for container types and the wrappers and sequences installers.
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local M = {package = true}
function M.init(P, G)
  R.need("python/wrappers").init(P,G)
  R.need("python/sequences").init(P,G)
  local H = R.need("python/stdlib")(P)
  H.method(P.attr(P.import_module("collections.abc",0),"MutableSequence"),"register",G.deque)
  local B,N,nativeMethod = P.builtins,P.none,P.native_method
  local ordered,default,counter = {},{},{}
  ordered.__module__,default.__module__,counter.__module__="collections","collections","collections"
  G._count_elements = P.native(function(a,k)
    checkPositional(P, a, k, 2)
    local iter = P.iter(a[2])
    local get = P.attr(a[1],"get")
    for key in iter do P.set(a[1],key,P.bin("Add",H.call(get,key,0),1)) end
    return N
  end)
  G.OrderedDict = P.class("OrderedDict",{B.dict},ordered)
  G.defaultdict = P.class("defaultdict",{B.dict},default)
  G.Counter = P.class("Counter",{B.dict},counter)
  for _,ns in ipairs({ordered,default,counter}) do
    ns.copy = nativeMethod(function(a)
      local d = a[1]
      if ns == default then return H.call(d.cls,P.attr(d,"default_factory"),d) end
      return H.call(d.cls,d)
    end)
    ns.__copy__ = ns.copy
  end
  for _,view in ipairs({"keys","values","items"}) do
    ordered[view] = nativeMethod(function(a,k)
      checkPositional(P,a,k,1)
      return {tag="view",view=view,source=a[1].storage,ordered=true}
    end)
  end
  ordered.__repr__ = nativeMethod(function(a)
    local d = a[1].storage
    return "OrderedDict("..(d.n > 0 and P.repr(d) or "")..")"
  end)
  ordered.__eq__ = nativeMethod(function(a)
    if P.isinstance(a[2],G.OrderedDict) and not P.eq(H.call(B.list,a[1]),H.call(B.list,a[2])) then return false end
    return P.eq(a[1].storage,P.payload(a[2]))
  end)
  ordered.__ne__ = nativeMethod(function(a) return not P.call(ordered.__eq__,a,{}) end)
  local function last(a,kw,i)
    local flag = H.options(kw).last
    if flag == nil then flag = a[i] end
    return flag == nil or P.truth(flag)
  end
  ordered.move_to_end = nativeMethod(function(a,kw)
    local d,k = a[1].storage,a[2]
    local v = P.get(d,k)
    P.delete(d,k)
    if last(a,kw,3) then P.set(d,k,v)
    else
      local old = P.dict_copy(d)
      P.dict_clear(d)
      P.set(d,k,v)
      P.update(d,old)
    end
    return N
  end)
  ordered.popitem = nativeMethod(function(a,kw)
    local d = a[1].storage
    if d.n == 0 then P.fail("KeyError","dictionary is empty") end
    if last(a,kw,2) then return H.method(d,"popitem") end
    local k = H.call(B.next,H.call(B.iter,d))
    return P.tuple({k,H.method(d,"pop",k)})
  end)
  default.default_factory=H.call(B.property,P.native(function(a)
    return H.optional(P.read_attribute(a[1],"default_factory"),N)
  end),P.native(function(a)
    return P.write_attribute(a[1],"default_factory",a[2])
  end),P.native(function(a)
    return P.write_attribute(a[1],"default_factory",N)
  end))
  default.__init__ = nativeMethod(function(a,kw)
    local f = a[2] or N
    if f ~= N and not H.call(B.callable,f) then P.fail("TypeError","first argument must be callable or None") end
    P.write_attribute(a[1],"default_factory",f)
    return P.call(P.attr(a[1].storage,"update"),{table.unpack(a,3)},kw)
  end)
  for _,name in ipairs({"__or__","__ror__"}) do
    default[name] = nativeMethod(function(a,k)
      checkPositional(P,a,k,2)
      if P.kind(P.payload(a[2])) ~= "dict" then return P.notimpl end
      local left,right = a[1],a[2]
      if name == "__ror__" then left,right = right,left end
      local result = H.call(a[1].cls,P.attr(a[1],"default_factory"),left)
      if P.kind(P.payload(result)) ~= "dict" then
        P.fail("SystemError", "defaultdict.__ror__() did not make a dict")
      end
      P.update(P.payload(result),P.payload(right))
      return result
    end)
  end
  default.__reduce__ = nativeMethod(function(a,k)
    checkPositional(P,a,k,1)
    local obj = a[1]
    local factory = P.attr(obj,"default_factory")
    local args = factory == N and P.tuple({}) or P.tuple({factory})
    return P.tuple({obj.cls,args,N,N,P.iter_object(H.method(obj,"items"))})
  end)
  default.__missing__ = nativeMethod(function(a)
    local f = P.attr(a[1],"default_factory")
    if f == N then P.fail("KeyError",a[2]) end
    local value = H.call(f)
    P.set(a[1].storage,a[2],value)
    return value
  end)
  default.__repr__ = nativeMethod(function(a)
    return "defaultdict("..P.repr(P.attr(a[1],"default_factory"))..", "..P.repr(a[1].storage)..")"
  end)
  for key,op in pairs({__eq__="Eq",__ne__="NotEq",__lt__="Lt",__gt__="Gt",__le__="LtE",__ge__="GtE"}) do
    counter[key] = nativeMethod(function(a)
      local left,right = a[1],a[2]
      if not P.isinstance(right,G.Counter) then
        if op == "Eq" or op == "NotEq" then return P.compare(op,left.storage,P.payload(right)) end
        return P.notimpl
      end
      local equal = true
      for k in P.iter(P.dict_union(left,right)) do
        local x,y = P.get(left,k),P.get(right,k)
        if not P.eq(x,y) then
          equal = false
          if op ~= "NotEq" and not P.compare(op,x,y) then return false end
        end
      end
      if op == "NotEq" or op == "Lt" or op == "Gt" then return not equal end
      return true
    end)
  end
  counter.__reduce__=nativeMethod(function(a)
    return P.tuple({a[1].cls,P.tuple({P.dict_copy(a[1].storage)})})
  end)
  counter.__missing__ = nativeMethod(function() return 0 end)
  counter.__delitem__=nativeMethod(function(a)
    local data=a[1].storage
    if P.has(data,a[2]) then P.delete(data,a[2]) end
    return N
  end)
  local function change(op)
    return nativeMethod(function(a,kw)
      local d,src = a[1],a[2]
      if #a<1 or #a>2 or not P.isinstance(d,G.Counter) then P.bad_method_call(op,"Counter",a,kw,1,2) end
      local function add(k,v)
        if op=="Add" and not P.has(d.storage,k) then P.set(d,k,v)
        else P.set(d,k,P.bin(op,P.get(d,k),v)) end
      end
      if src~=nil and src~=N then
        local mapping = H.get(src,"items") ~= N
        for k in P.iter(src) do
          if mapping then add(k,P.get(src,k)) else add(k,1) end
        end
      end
      for _,pair in ipairs(kw) do add(pair[1],pair[2]) end
      return N
    end)
  end
  counter.update,counter.subtract = change("Add"),change("Sub")
  counter.__init__ = counter.update
  counter.total = nativeMethod(function(a) return H.call(B.sum,H.method(a[1],"values")) end)
  counter.elements = nativeMethod(function(a)
    local keys = P.iter(a[1])
    local k,n = nil,0
    return P.iterator(function()
      while n <= 0 do
        k = keys()
        if k == nil then return nil end
        n = P.index(P.get(a[1],k))
      end
      n = n-1
      return k
    end)
  end)
  counter.most_common = nativeMethod(function(a,kw)
    local key = P.native(function(args) return P.get(args[1],1) end)
    local out = P.call(B.sorted,{H.method(a[1],"items")},{{"key",key},{"reverse",true}})
    local n = a[2] or H.options(kw).n
    if n and n ~= N then return P.get(out,P.slice(N,math.max(0,P.index(n)),N)) end
    return out
  end)
  counter.fromkeys=H.call(B.classmethod,P.native(function()
    P.fail("NotImplementedError","Counter.fromkeys() is undefined. Use Counter(iterable) instead.")
  end))
  counter.__repr__ = nativeMethod(function(a)
    local ok,items=pcall(H.method,a[1],"most_common")
    if not ok and not P.matches(items,B.TypeError) then error(items,0) end
    local d=ok and H.call(B.dict,items) or a[1].storage
    return a[1].cls.name.."("..(d.n > 0 and P.repr(d) or "")..")"
  end)
  for key,op in pairs({__add__="Add",__sub__="Sub",__or__="max",__and__="min",__pos__="pos",__neg__="neg"}) do
    counter[key] = nativeMethod(function(a)
      local left,right = a[1],a[2] or H.call(G.Counter)
      if not P.isinstance(right,G.Counter) then return P.notimpl end
      local out = H.call(G.Counter)
      for k in P.iter(P.dict_union(left.storage,right.storage)) do
        local x,y = P.get(left,k),P.get(right,k)
        local v
        if op == "max" or op == "min" then v = H.call(B[op],x,y)
        elseif op == "pos" then v = x
        elseif op == "neg" then v = P.bin("Sub",0,x)
        else v = P.bin(op,x,y) end
        if P.compare("Gt",v,0) then P.set(out,k,v) end
      end
      return out
    end)
    if op ~= "pos" and op ~= "neg" then
      counter["__i"..key:sub(3)] = nativeMethod(function(a)
        local result = P.call(counter[key],a,{})
        if result == P.notimpl then return result end
        P.dict_clear(a[1].storage)
        P.update(a[1].storage,result.storage)
        return a[1]
      end)
    end
  end
end
return M
