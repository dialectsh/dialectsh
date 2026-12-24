-- SPDX-License-Identifier: MIT
-- The Python mapping is a snapshot. Direct putenv calls only change exports.
-- Python sees names and values as os.fsdecode gives them, the exported variables hold the system's bytes.
local fsname = R.need("python/fsname")
local function install(P,G,H)
  local N, vars = P.none, R.cur.vars
  local data, ns = P.dict(), {}
  for key,entry in pairs(vars) do
    if entry.x and type(entry.v) == "string" then P.set(data,fsname.decode(P,key),fsname.decode(P,entry.v)) end
  end
  local function string_arg(x)
    x = P.payload(x)
    if type(x) ~= "string" then P.fail("TypeError","str expected, not " .. P.type_name(x)) end
    return x
  end
  local function export(key,value)
    if key:find("%z") or key:find("=") or value and value:find("%z") then
      P.fail("ValueError",
        (key:find("=") or key == "") and "illegal environment variable name" or "embedded null byte")
    end
    if key == "" then H.check(nil,nil,nil,vp.strerror(22),22) end
    key,value = fsname.encode(P,key),value and fsname.encode(P,value)
    if value then vars[key] = {v=value,x=true} else vars[key] = nil end
    return N
  end
  local function put(k,v)
    k,v = string_arg(k),string_arg(v)
    export(k,v)
    P.set(data,k,v)
    return N
  end
  local function required(k)
    local key=string_arg(k)
    if not P.has(data,key) then P.raise(P.make_exception(P.builtins.KeyError,{k}),N) end
    return key
  end
  local function remove(k)
    local key=string_arg(k)
    export(key)
    P.delete(data,required(k))
    return N
  end
  local function get(k,default)
    local v = P.lookup(data,string_arg(k))
    if v ~= nil then return v end
    if default ~= nil then return default end
    return N
  end
  local function method(name,min,max,fn)
    ns[name] = P.native_method(function(a,k)
      if #a <= min or #a > max+1 or #k > 0 then P.bad_call(a, k, min + 1, max + 1) end
      return fn(a[2],a[3])
    end)
  end
  method("__repr__",0,0,function() return "environ("..P.repr(data)..")" end)
  method("__getitem__",1,1,function(k) return P.get(data,required(k)) end)
  method("__setitem__",2,2,put)
  method("__delitem__",1,1,remove)
  method("__iter__",0,0,function() return P.iter_object(P.dict_copy(data)) end)
  method("__len__",0,0,function() return data.n end)
  method("__contains__",1,1,function(k) return P.has(data,string_arg(k)) end)
  method("copy",0,0,function() return P.dict_copy(data) end)
  method("get",1,2,get)
  method("setdefault",1,2,function(k,v)
    if not P.has(data,k) then put(k,v) end
    return get(k)
  end)
  method("pop",1,2,function(k,v)
    if v ~= nil and not P.has(data,k) then return v end
    local old = P.get(data,k)
    remove(k)
    return old
  end)
  method("clear",0,0,function()
    for k in P.iter(P.dict_copy(data)) do remove(k) end
    return N
  end)
  for _,name in ipairs({"keys","values","items"}) do
    method(name,0,0,function() return P.call(P.attr(P.dict_copy(data),name),{},{}) end)
  end
  method("popitem",0,0,function()
    for key in P.iter(data) do
      local value=P.get(data,key)
      remove(key)
      return P.tuple({key,value})
    end
    P.fail("KeyError","mapping is empty")
  end)
  local function mapping(x)
    return x==G.environ or P.kind(P.payload(x))=="dict"
      or P.isinstance(x,P.attr(P.import_module("collections.abc",0),"Mapping"))
  end
  for _,key in ipairs({"__or__","__ror__"}) do
    method(key,1,1,function(other)
      if not mapping(other) then return P.notimpl end
      local first,last=data,other
      if key=="__ror__" then first,last=other,data end
      local result=P.dict()
      P.update(result,first)
      P.update(result,last)
      return result
    end)
  end
  method("__ior__",1,1,function(other)
    P.merge_mapping(other,put,nil,true)
    return G.environ
  end)
  method("__eq__",1,1,function(other)
    if other==G.environ then return true end
    if not mapping(other) then return P.notimpl end
    local result=P.dict()
    P.update(result,other)
    return P.compare("Eq",data,result)
  end)
  ns.update = P.native_method(function(a,k)
    if #a > 2 then P.bad_call(a, nil, 0, 2) end
    if a[2] ~= nil then P.merge_mapping(a[2],put,nil,true) end
    for _,pair in ipairs(k) do put(pair[1],pair[2]) end
    return N
  end)
  G.environ = P.instance(P.class("_Environ",{},ns))
  P.osenv = data
  H.define("getenv",1,2,function(a) return get(a[1],a[2]) end,{key=1,default=2})
  H.define("putenv",2,2,function(a) return export(string_arg(a[1]),string_arg(a[2])) end)
  H.define("unsetenv",1,1,function(a) return export(string_arg(a[1])) end)
end
return {install=install}
