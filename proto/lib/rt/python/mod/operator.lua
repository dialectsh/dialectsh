-- SPDX-License-Identifier: MIT
-- Python imports operator for function forms of Python operators and lookup helpers.
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local M = {}
function M.init(P, G)
  local function define(name,n,fn,alias)
    local f = P.native(function(a,k)
      checkPositional(P, a, k, n)
      return fn(table.unpack(a))
    end)
    f.signature_names = n == 1 and "a" or n == 2 and "a b" or "a b c"
    G[name] = f
    if alias ~= false then G["__"..(alias or name).."__"] = f end
  end
  local binary = {add="Add",sub="Sub",mul="Mult",matmul="MatMult",mod="Mod",pow="Pow",
    truediv="Div",floordiv="FloorDiv",lshift="LShift",rshift="RShift",and_="BitAnd",or_="BitOr",xor="BitXor"}
  for name,op in pairs(binary) do
    local base = name:gsub("_$","")
    define(name,2,function(x,y) return P.bin(op,x,y) end,base)
    define("i"..base,2,function(x,y) return P.inplace(op,x,y) end)
  end
  for name,op in pairs({lt="Lt",le="LtE",eq="Eq",ne="NotEq",ge="GtE",gt="Gt",is_="Is",is_not="IsNot"}) do
    define(name,2,function(x,y) return P.compare(op,x,y) end)
  end
  for name,op in pairs({neg="USub",pos="UAdd",invert="Invert",not_="Not"}) do
    define(name,1,function(x) return P.unary(op,x) end,(name:gsub("_$","")))
  end
  G.inv,G.__inv__ = G.invert,G.invert
  define("abs",1,function(x) return P.call(P.builtins.abs,{x},{}) end)
  define("index",1,P.wide_index)
  define("truth",1,P.truth,false)
  define("contains",2,P.contains)
  define("getitem",2,P.get)
  define("setitem",3,function(x,k,v)
    P.set(x,k,v)
    return P.none
  end)
  define("delitem",2,function(x,k)
    P.delete(x,k)
    return P.none
  end)
  for _,name in ipairs({"concat","iconcat"}) do
    define(name,2,function(x,y)
      if type(x)=="number" or P.kind(x)=="dict" then
        P.fail("TypeError","'"..P.attr(P.typeof(x),"__name__").."' object can't be concatenated")
      end
      return (name=="concat" and P.bin or P.inplace)("Add",x,y)
    end)
  end
  for _,name in ipairs({"countOf","indexOf"}) do
    define(name,2,function(x,y)
      local i,count = 0,0
      for v in P.iter(x) do
        if P.identical(v,y) or P.truth(P.eq(v,y)) then
          if name=="indexOf" then return i end
          count=count+1
        end
        i=i+1
      end
      if name=="indexOf" then P.fail("ValueError","sequence.index(x): x not in sequence") end
      return count
    end,false)
  end
  G.length_hint=P.native(function(a,k)
    if #a<1 or #a>2 or #k>0 then P.bad_call(a, k, 1, 2) end
    if a[2]~=nil and not P.ints.isint(a[2]) and type(a[2])~="boolean" and not P.special(a[2],"__index__") then
      local name=P.attr(P.typeof(a[2]),"__name__")
      P.fail("TypeError","'"..name.."' object cannot be interpreted as an integer")
    end
    local default=P.index(a[2]==nil and 0 or a[2])
    local ok,n=pcall(P.length,a[1])
    if ok then return n end
    if not P.is_exception(n) or not P.matches(n,P.builtins.TypeError) then error(n,0) end
    if P.kind(a[1])=="iterator" then
      local hint=a[1].length_hint or a[1].remaining
      if hint then
        local success,value=pcall(hint)
        if not success then
          if P.is_exception(value) and P.matches(value,P.builtins.TypeError) then return default end
          error(value,0)
        end
        if value==P.notimpl then return default end
        return P.index(value)
      end
    end
    local f=P.special(a[1],"__length_hint__")
    if f then
      local success,v=pcall(P.call,f,{},{})
      if not success then
        if P.is_exception(v) and P.matches(v,P.builtins.TypeError) then return default end
        error(v,0)
      end
      if v~=P.notimpl then
        local size=P.index(v)
        if size<0 then P.fail("ValueError","__length_hint__() should return >= 0") end
        return size
      end
    end
    return default
  end)
  G.call=P.native(function(a,k)
    if #a==0 then P.bad_call(a, nil, 1) end
    return P.call(a[1],{table.unpack(a,2)},k)
  end)
  local H=R.need("python/stdlib")(P)
  G._method_with_keywords=P.native(function(a)
    local k={}
    for key in P.iter(a[2]) do k[#k+1]={key,P.get(a[2],key)} end
    return P.call(G.methodcaller,H.array(a[1]),k)
  end)
  G._method_with_keywords.module="operator"
  G._method_with_keywords.name="_method_with_keywords"
  for _,name in ipairs({"itemgetter","attrgetter","methodcaller"}) do
    local ns={__module__="operator"}
    local cls=H.class(name,ns)
    G[name]=cls
    cls.constructor=P.native(function(a,k)
      if #a==0 or (#k>0 and name~="methodcaller") then
        P.fail("TypeError",
          #a==0 and (name=="methodcaller" and "methodcaller needs at least one argument, the method name" or name.." expected at least 1 argument, got 0") or name.."() takes no keyword arguments")
      end
      for i,key in ipairs(a) do
        if (name=="attrgetter" or name=="methodcaller" and i==1) and type(key)~="string" then
          P.fail("TypeError","attribute name must be a string")
        end
      end
      local obj=P.instance(cls)
      obj.args,obj.kw=a,k
      return obj
    end)
    ns.__reduce__=P.native_method(function(a)
      local obj=a[1]
      local args=P.tuple(obj.args)
      if #obj.kw==0 then return P.tuple({cls,args}) end
      local kw=P.dict()
      for _,pair in ipairs(obj.kw) do P.set(kw,pair[1],pair[2]) end
      return P.tuple({G._method_with_keywords,P.tuple({args,kw})})
    end)
    ns.__repr__=P.native_method(function(a)
      local parts={}
      for i,v in ipairs(a[1].args) do parts[i]=P.repr(v) end
      for _,pair in ipairs(a[1].kw) do parts[#parts+1]=pair[1].."="..P.repr(pair[2]) end
      return "operator."..name.."("..table.concat(parts,", ")..")"
    end)
    ns.__call__=P.native_method(function(args,k)
      checkPositional(P, args, k, 2)
      local a,x=args[1].args,args[2]
      if name=="methodcaller" then return P.call(P.attr(x,a[1]),{table.unpack(a,2)},args[1].kw) end
      local out={}
      for i,key in ipairs(a) do
        if name=="itemgetter" then out[i]=P.get(x,key)
        else
          local v=x
          for part in (key.."."):gmatch("(.-)%.") do v=P.attr(v,part) end
          out[i]=v
        end
      end
      if #out==1 then return out[1] end
      return P.tuple(out)
    end)
  end
  local public={}
  for key in P.iter(P.import_module("operator",0).attributes) do
    if not key:match("^_") then
      if P.kind(G[key])=="native" then G[key].function_module="operator" end
      table.insert(public,key)
    end
  end
  table.sort(public)
  G.__all__=P.list(public)
end
return M
