-- SPDX-License-Identifier: MIT
-- Python imports unittest.mock for mock objects, call tracking and reversible patches.
local defineDictClass = R.need("python/mod/native-helpers").defineDictClass
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local bindOptions=R.need("python/testargs")(P)
  local B,N,nativeMethod=P.builtins,P.none,P.native_method
  local call,method=H.call,H.method
  local default=P.instance(H.class("_DEFAULT",{}))
  G.DEFAULT=default
  G.ANY=P.instance(H.class("_ANY",{
    __eq__=nativeMethod(function() return true end),
    __ne__=nativeMethod(function() return false end),
    __repr__=nativeMethod(function() return "<ANY>" end)
  }))
  local C={}
  local Call=H.class("_Call",C)
  local function join(left,right)
    if left=="" then return right end
    if right=="" then return left end
    if right:sub(1,2)=="()" then return left..right end
    return left.."."..right
  end
  local function record(name,args,kw,pair)
    local obj=P.instance(Call)
    obj.path,obj.pair=name,pair
    if args then
      local fields=P.dict()
      for _,v in ipairs(kw) do P.set(fields,v[1],v[2]) end
      obj.attrs.args,obj.attrs.kwargs=P.tuple(args),fields
      obj.parts=P.tuple(pair and {obj.attrs.args,fields} or {name,obj.attrs.args,fields})
    end
    return obj
  end
  G.call=record("")
  Call.constructor=P.native(function(a,k)
    local o=bindOptions(a,k,"value name parent two from_kall",0)
    local name,args,kw="",{},{}
    if o.value~=nil then
      for part in P.iter(o.value) do
        if type(part)=="string" then name=part
        elseif P.kind(part)=="tuple" then args=H.array(part)
        elseif P.kind(part)=="dict" then
          for key in P.iter(part) do kw[#kw+1]={key,P.get(part,key)} end
        else P.fail("TypeError") end
      end
    end
    return record(name,args,kw,o.two~=nil and P.truth(o.two))
  end)
  local function path(obj) return obj.path..(obj.parts and "()" or "") end
  C.__getattr__=nativeMethod(function(a)
    if a[2]:sub(1,2)=="__" then P.fail("AttributeError",a[2]) end
    return record(join(path(a[1]),a[2]))
  end)
  C.__call__=nativeMethod(function(a,k) return record(path(a[1]),{table.unpack(a,2)},k) end)
  C.__getitem__=nativeMethod(function(a) return P.get(a[1].parts,a[2]) end)
  C.__iter__=nativeMethod(function(a) return call(B.iter,a[1].parts) end)
  C.__len__=nativeMethod(function(a) return a[1].pair and 2 or 3 end)
  C.__eq__=nativeMethod(function(a)
    local x,y=a[1],a[2]
    if P.isinstance(y,Call) then
      return (x.pair or y.pair or x.path==y.path) and P.eq(x.attrs.args,y.attrs.args) and P.eq(x.attrs.kwargs,y.attrs.kwargs)
    end
    return P.eq(x.parts,y)
  end)
  local function signature(obj,base)
    local args={}
    if not obj.parts then return base end
    for v in P.iter(obj.attrs.args) do args[#args+1]=P.repr(v) end
    for key in P.iter(obj.attrs.kwargs) do args[#args+1]=key.."="..P.repr(P.get(obj.attrs.kwargs,key)) end
    return base.."("..table.concat(args,", ")..")"
  end
  C.__repr__=nativeMethod(function(a) return signature(a[1],join("call",a[1].path)) end)
  local ns,magic={},{}
  G.NonCallableMock=H.class("NonCallableMock",ns)
  G.CallableMixin=H.class("CallableMixin",{})
  G.Mock=defineDictClass(P, "Mock",{G.NonCallableMock,G.CallableMixin},{})
  G.NonCallableMagicMock=defineDictClass(P, "NonCallableMagicMock",{G.NonCallableMock},magic)
  G.MagicMock=defineDictClass(P, "MagicMock",{G.Mock},magic)
  local function reset(s)
    if s.async_mock then
      P.setattr(s,"await_count",0)
      P.setattr(s,"await_args",N)
      P.setattr(s,"await_args_list",P.list({}))
    end
    P.setattr(s,"called",false)
    P.setattr(s,"call_count",0)
    P.setattr(s,"call_args",N)
    for _,key in ipairs({"call_args_list","mock_calls","method_calls"}) do P.setattr(s,key,P.list({})) end
  end
  local function configure(s,k)
    for _,v in ipairs(k) do
      local target,key=s,v[1]
      for part in key:gmatch("([^.]+)%.") do target=P.attr(target,part) end
      P.setattr(target,key:match("[^.]+$"),v[2])
    end
    return N
  end
  ns.__init__=nativeMethod(function(a,k)
    local fields,extras={},{}
    local known={spec=true,side_effect=true,return_value=true,wraps=true,name=true,spec_set=true,unsafe=true}
    for _,v in ipairs(k) do
      local dest=known[v[1]] and fields or extras
      dest[#dest+1]=v
    end
    local o=bindOptions(a,fields,"self spec side_effect return_value wraps name spec_set unsafe",1,7)
    local s=a[1]
    s.label=type(o.name)=="string" and o.name or "mock"
    s.children={}
    s.wraps=H.optional(o.wraps,N)
    s.unsafe=o.unsafe~=nil and P.truth(o.unsafe)
    local spec=H.optional(o.spec_set,o.spec)
    if spec~=nil and spec~=N then
      s.allowed={}
      local seq=P.kind(spec)=="list" and spec or call(B.dir,spec)
      for key in P.iter(seq) do s.allowed[key]=true end
    end
    reset(s)
    P.setattr(s,"side_effect",H.optional(o.side_effect,N))
    if o.return_value~=nil and o.return_value~=default then P.setattr(s,"return_value",o.return_value) end
    return configure(s,extras)
  end)
  local function child(s,key)
    local obj=call(s.cls)
    obj.parent,obj.key=s,key=="return_value" and "()" or key
    obj.label=join(s.label,obj.key)
    s.children[key]=obj
    P.setattr(s,key,obj)
    return obj
  end
  ns.__setattr__=nativeMethod(function(a)
    local s,key,value=a[1],a[2],a[3]
    if key=="side_effect" then
      s.source=nil
    elseif key=="return_value" and value==default then
      if P.read_attribute(s,key)~=nil then P.delattr(s,key) end
      return N
    end
    return method(B.object,"__setattr__",s,key,value)
  end)
  ns.__getattr__=nativeMethod(function(a)
    local s,key=a[1],a[2]
    if s.sealed then P.fail("AttributeError",key) end
    if key~="return_value" and (key:sub(1,2)=="__" or not s.unsafe and key:match("^assert") or s.allowed and not s.allowed[key]) then
      P.fail("AttributeError",key)
    end
    return child(s,key)
  end)
  G.CallableMixin.namespace.__call__=nativeMethod(function(a,k)
    local s,args=a[1],{table.unpack(a,2)}
    local item=record("",args,k,true)
    P.setattr(s,"called",true)
    P.setattr(s,"call_count",P.attr(s,"call_count")+1)
    P.setattr(s,"call_args",item)
    method(P.attr(s,"call_args_list"),"append",item)
    local cur,name=s,""
    while cur do
      local entry=record(name,args,k)
      method(P.attr(cur,"mock_calls"),"append",entry)
      if name~="" and not name:find("()",1,true) then method(P.attr(cur,"method_calls"),"append",entry) end
      name=join(cur.key or "",name)
      cur=cur.parent
    end
    local function execute()
      local effect=P.attr(s,"side_effect")
      if effect~=N then
        if P.is_exception(effect) or P.exception_class(effect) then P.raise(effect) end
        local value
        if call(B.callable,effect) then value=P.call(effect,args,k)
        else
          if s.source~=effect then s.source,s.next=effect,P.iter(effect) end
          value=s.next()
          if value==nil then P.fail("StopIteration") end
          if P.is_exception(value) or P.exception_class(value) then P.raise(value) end
        end
        if value~=default then return value end
      end
      if s.wraps~=N and P.read_attribute(s,"return_value")==nil then return P.call(s.wraps,args,k) end
      return P.attr(s,"return_value")
    end
    if s.async_mock then
      return P.native_coroutine(function()
        P.setattr(s,"await_count",P.attr(s,"await_count")+1)
        P.setattr(s,"await_args",item)
        method(P.attr(s,"await_args_list"),"append",item)
        return execute()
      end)
    end
    return execute()
  end)
  ns.configure_mock=nativeMethod(function(a,k)
    if #a~=1 then P.fail("TypeError") end
    return configure(a[1],k)
  end)
  ns.reset_mock=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self return_value side_effect",1,1)
    local rv,se=o.return_value~=nil and P.truth(o.return_value),o.side_effect~=nil and P.truth(o.side_effect)
    local function clear(s)
      reset(s)
      if se then
        P.setattr(s,"side_effect",N)
        s.source=nil
      end
      if rv and P.read_attribute(s,"return_value")~=nil then P.delattr(s,"return_value") end
      for _,v in pairs(s.children) do clear(v) end
    end
    clear(o.self)
    return N
  end)
  local function check(ok,msg)
    if not ok then P.fail("AssertionError",msg) end
    return N
  end
  for key,expected in pairs({assert_called="to have been called",assert_called_once="to have been called once",assert_not_called="to not have been called"}) do
    ns[key]=nativeMethod(function(a,k)
      local s=bindOptions(a,k,"self",1).self
      local n=P.attr(s,"call_count")
      local ok=key=="assert_called" and n>0 or key=="assert_called_once" and n==1 or key=="assert_not_called" and n==0
      return check(ok,"Expected '"..s.label.."' "..expected..". Called "..n.." times.")
    end)
  end
  for _,key in ipairs({"assert_called_with","assert_called_once_with","assert_any_call"}) do
    ns[key]=nativeMethod(function(a,k)
      local s=a[1]
      if key=="assert_called_once_with" then method(s,"assert_called_once") end
      local expected=record("",{table.unpack(a,2)},k,true)
      if key=="assert_any_call" then
        for item in P.iter(P.attr(s,"call_args_list")) do
          if P.eq(expected,item) then return N end
        end
        P.fail("AssertionError",signature(expected,s.label).." call not found")
      end
      local actual=P.attr(s,"call_args")
      if actual~=N and P.eq(expected,actual) then return N end
      local got=actual==N and "not called." or signature(actual,s.label)
      P.fail("AssertionError","expected call not found.\nExpected: "..signature(expected,s.label).."\n  Actual: "..got)
    end)
  end
  ns.assert_has_calls=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self calls any_order",2)
    local any=o.any_order~=nil and P.truth(o.any_order)
    local wanted,actual=H.array(o.calls),H.array(P.attr(o.self,"mock_calls"))
    if any then
      for _,v in ipairs(wanted) do
        local found
        for j,u in ipairs(actual) do
          if P.eq(v,u) then
            found=j
            break
          end
        end
        check(found,"Calls not found.")
        table.remove(actual,found)
      end
      return N
    end
    for i=0,#actual-#wanted do
      local ok=true
      for j,v in ipairs(wanted) do
        if not P.eq(v,actual[i+j]) then
          ok=false
          break
        end
      end
      if ok then return N end
    end
    P.fail("AssertionError","Calls not found.")
  end)
  local methods={}
  magic.__getattribute__=nativeMethod(function(a)
    local get=methods[a[2]]
    if get then return get(a[1]) end
    return method(B.object,"__getattribute__",a[1],a[2])
  end)
  for _,key in ipairs({"__len__","__bool__","__contains__","__iter__","__enter__","__exit__","__getitem__","__setitem__","__delitem__"}) do
    local defaults={__len__=0,__bool__=true,__contains__=false,__exit__=false}
    methods[key]=function(s)
      local fn=P.read_attribute(s,key)
      if fn==nil then
        fn=child(s,key)
        if defaults[key]~=nil then P.setattr(fn,"return_value",defaults[key]) end
        if key=="__iter__" then P.setattr(fn,"return_value",P.list({})) end
      end
      return fn
    end
    magic[key]=nativeMethod(function(a,k)
      local value=P.call(methods[key](a[1]),{table.unpack(a,2)},k)
      if key=="__iter__" then return call(B.iter,value) end
      return value
    end)
  end
  local Patch,resolve=R.need("python/mod/unittest-patch").install(P,G,H,default,join)
  R.need("python/mock_helpers")(P,G,H,Call,Patch,resolve,methods)
end
return M
