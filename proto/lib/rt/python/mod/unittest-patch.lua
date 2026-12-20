-- SPDX-License-Identifier: MIT
-- unittest.mock installs patch decorators and reversible replacements here.
local M = {}

function M.install(P,G,H,default,join)
  local bindOptions=R.need("python/testargs")(P)
  local B,N,nativeMethod=P.builtins,P.none,P.native_method
  local call,method=H.call,H.method
  local function resolve(name)
    local obj
    local prefix=""
    for part in name:gmatch("[^.]+") do
      prefix=join(prefix,part)
      if obj and call(B.hasattr,obj,part) then obj=P.attr(obj,part)
      else obj=P.import_module(prefix,0) end
    end
    if obj==nil then P.fail("ValueError","empty target") end
    return obj
  end
  local patcher={}
  local Patch=H.class("_patch",patcher)
  local function startMappingPatch(patch,target)
    local old=call(B.dict,target)
    patch.undo=function()
      method(target,"clear")
      method(target,"update",old)
    end
    if patch.clear then method(target,"clear") end
    local ok,e=pcall(method,target,"update",patch.values)
    if not ok then
      patch.undo()
      error(e,0)
    end
    return target
  end
  local function coroutineFunction(obj)
    if P.kind(obj)=="instance" and (obj.cls==B.staticmethod or obj.cls==B.classmethod) then obj=obj.callable end
    return method(P.import_module("inspect",0),"iscoroutinefunction",obj)
  end
  local function makeReplacement(patch,old)
    local replacement=patch.new
    if replacement==default then
      local kw={table.unpack(patch.kw)}
      if patch.autospec~=nil then
        local spec=patch.autospec
        if spec==true then spec=old end
        if patch.strict then kw[#kw+1]={"spec_set",true} end
        return P.call(G.create_autospec,{spec},kw)
      end
      local source=old
      if patch.spec~=nil then
        local spec=patch.spec
        if spec==true then spec=old end
        source=spec
        kw[#kw+1]={"spec",spec}
      end
      local factory=patch.factory
      if factory==N then factory=coroutineFunction(source) and G.AsyncMock or G.MagicMock end
      replacement=P.call(factory,{},kw)
    end
    return replacement
  end
  local function start(p)
    local target=p.target
    if p.lookup then target=resolve(target) end
    if p.dict then return startMappingPatch(p,target) end
    local key=p.key
    local attrs=H.get(target,"__dict__")
    local own=attrs~=N and P.contains(attrs,key)
    local old
    if own then old=P.get(attrs,key) else old=call(B.getattr,target,key,default) end
    if old==default and not p.create then P.fail("AttributeError",key) end
    if old==default and (p.spec~=nil or p.autospec~=nil) then P.fail("TypeError") end
    local replacement=makeReplacement(p,old)
    P.setattr(target,key,replacement)
    p.undo=function()
      if own then P.setattr(target,key,old)
      else
        P.delattr(target,key)
        if old~=default and not call(B.hasattr,target,key) then P.setattr(target,key,old) end
      end
    end
    return replacement
  end
  local function stop(p)
    if p.undo then
      p.undo()
      p.undo=nil
    end
    return false
  end
  patcher.__enter__=nativeMethod(function(a) return start(a[1]) end)
  patcher.__exit__=nativeMethod(function(a) return stop(a[1]) end)
  patcher.start=nativeMethod(function(a,k) return start(bindOptions(a,k,"self",1).self) end)
  patcher.stop=nativeMethod(function(a,k) return stop(bindOptions(a,k,"self",1).self) end)
  local wrapper={}
  local Wrapped=H.class("_patched",wrapper)
  wrapper.__get__=nativeMethod(function(a)
    if a[2]==N then return a[1] end
    return {tag="bound",fn=a[1],receiver=a[2]}
  end)
  wrapper.__call__=nativeMethod(function(a,k)
    local w=table.remove(a,1)
    local active={}
    local function run()
      for _,p in ipairs(w.patches) do
        local v=start(p)
        active[#active+1]=p
        if p.new==default then a[#a+1]=v end
      end
      local result=P.call(w.fn,a,k)
      if w.async_wrapper then return P.await(result) end
      return result
    end
    local function invoke()
      local ok,value=pcall(run)
      for i=#active,1,-1 do stop(active[i]) end
      if not ok then error(value,0) end
      return value
    end
    if w.async_wrapper then return P.native_coroutine(invoke) end
    return invoke()
  end)
  patcher.__call__=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self func",2)
    local w=o.func
    if not P.isinstance(w,Wrapped) then
      w=P.instance(Wrapped)
      w.fn,w.patches=o.func,{}
      w.async_wrapper=coroutineFunction(o.func)
      method(P.import_module("functools",0),"update_wrapper",w,o.func)
    end
    w.patches[#w.patches+1]=o.self
    return w
  end)
  local function make(a,k,object)
    local params,extras={},{}
    local names=(object and "target attribute" or "target").." new spec create spec_set autospec new_callable unsafe"
    local known,count={},0
    for key in names:gmatch("[%w_]+") do
      known[key]=true
      count=count+1
    end
    for _,v in ipairs(k) do
      local dest=known[v[1]] and params or extras
      dest[#dest+1]=v
    end
    -- Only unsafe is keyword-only.
    local o=bindOptions(a,params,names,object and 2 or 1,count-1)
    local p=P.instance(Patch)
    p.target,p.key=o.target,o.attribute
    if not object then
      if type(o.target)~="string" then P.fail("TypeError") end
      p.target,p.key=o.target:match("^(.+)%.([^.]+)$")
      p.lookup=true
    end
    if type(p.key)~="string" or object and type(p.target)=="string" then P.fail("TypeError") end
    p.create=o.create~=nil and P.truth(o.create)
    local function present(value) return value~=nil and value~=N and value~=false end
    if present(o.autospec) then
      if present(o.spec) or present(o.spec_set) and o.spec_set~=true then P.fail("TypeError") end
      p.autospec,p.strict=o.autospec,o.spec_set==true
    end
    if present(o.spec) then p.spec=o.spec end
    if not p.autospec and present(o.spec_set) then
      if p.spec~=nil and o.spec_set~=true then P.fail("TypeError") end
      p.spec=H.optional(p.spec,o.spec_set)
    end
    if o.unsafe==nil or not P.truth(o.unsafe) then
      for _,v in ipairs(extras) do
        if v[1]=="autospect" or v[1]=="auto_spec" or v[1]=="set_spec" then P.fail("RuntimeError","invalid patch option "..v[1]) end
      end
    end
    p.new=H.optional(o.new,default)
    p.factory=H.optional(o.new_callable,N)
    if p.new~=default and p.factory~=N then P.fail("ValueError","Cannot use 'new' and 'new_callable' together") end
    if p.new~=default and #extras>0 then P.fail("TypeError") end
    if p.autospec~=nil and p.new~=default then P.fail("TypeError") end
    if p.autospec~=nil and p.factory~=N then P.fail("ValueError") end
    if p.factory~=N and not call(B.callable,p.factory) then P.fail("TypeError") end
    p.kw=extras
    return p
  end
  local factory=H.class("_patch_factory",{
    __call__=nativeMethod(function(a,k) return make({table.unpack(a,2)},k,false) end)
  })
  G.patch=P.instance(factory)
  G.patch.attrs.object=P.native(function(a,k) return make(a,k,true) end)
  G.patch.attrs.dict=P.native(function(a,k)
    local fields,extras={},{}
    for _,v in ipairs(k) do
      local key=v[1]
      local dest=(key=="in_dict" or key=="values" or key=="clear") and fields or extras
      dest[#dest+1]=v
    end
    local o=bindOptions(a,fields,"in_dict values clear",1)
    local p=P.instance(Patch)
    p.dict,p.lookup,p.target=true,type(o.in_dict)=="string",o.in_dict
    p.clear=o.clear~=nil and P.truth(o.clear)
    p.values=P.call(B.dict,{H.optional(o.values,P.tuple({}))},extras)
    return p
  end)
  return Patch,resolve
end
return M
