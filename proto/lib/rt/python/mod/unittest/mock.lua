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
  local C,methods={},{}
  local Call=H.class("_Call",C)
  local function join(left,right)
    if left=="" then return right end
    if right=="" then return left end
    if right:sub(1,2)=="()" then return left..right end
    return left.."."..right
  end
  local function record(name,args,kw,pair,previous)
    local obj=P.instance(Call)
    obj.path,obj.pair,obj.previous=name,pair,previous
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
    if a[2]:sub(1,2)=="__" and not methods[a[2]] then P.fail("AttributeError",a[2]) end
    return record(join(path(a[1]),a[2]),nil,nil,nil,a[1])
  end)
  C.__call__=nativeMethod(function(a,k) return record(path(a[1]),{table.unpack(a,2)},k,false,a[1]) end)
  C.call_list=nativeMethod(function(a,k)
    local item=bindOptions(a,k,"self",1).self
    local chain={}
    while item do
      if item.parts then chain[#chain+1]=item end
      item=item.previous
    end
    local result=call(G._CallList)
    for i=#chain,1,-1 do method(result,"append",chain[i]) end
    return result
  end)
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
      P.setattr(s,"await_args_list",call(G._CallList))
    end
    P.setattr(s,"called",false)
    P.setattr(s,"call_count",0)
    P.setattr(s,"call_args",N)
    for _,key in ipairs({"call_args_list","mock_calls","method_calls"}) do P.setattr(s,key,call(G._CallList)) end
  end
  local function configure(s,k)
    local ordered={}
    for i,v in ipairs(k) do
      local _,depth=v[1]:gsub("%.","")
      ordered[i]={pair=v,depth=depth,index=i}
    end
    table.sort(ordered,function(x,y)
      if x.depth==y.depth then return x.index<y.index end
      return x.depth<y.depth
    end)
    for _,entry in ipairs(ordered) do
      local v=entry.pair
      local target,key=s,v[1]
      for part in key:gmatch("([^.]+)%.") do target=P.attr(target,part) end
      P.setattr(target,key:match("[^.]+$"),v[2])
    end
    return N
  end
  local function set_spec(s,spec)
    local allowed={}
    local seq=P.kind(spec)=="list" and spec or call(B.dir,spec)
    for key in P.iter(seq) do allowed[key]=true end
    s.allowed=allowed
    P.write_attribute(s,"_mock_methods",seq)
    return N
  end
  ns.mock_add_spec=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self spec spec_set",2)
    return set_spec(o.self,o.spec)
  end)
  ns.__init__=nativeMethod(function(a,k)
    local fields,extras={},{}
    local known={spec=true,side_effect=true,return_value=true,wraps=true,name=true,parent=true,spec_set=true,unsafe=true}
    for _,v in ipairs(k) do
      local dest=known[v[1]] and fields or extras
      dest[#dest+1]=v
    end
    local o=bindOptions(a,fields,"self spec side_effect return_value wraps name spec_set parent unsafe",1,8)
    local s=a[1]
    s.label=type(o.name)=="string" and o.name or "mock"
    s.named=type(o.name)=="string" and o.name~=""
    P.write_attribute(s,"_mock_name",H.optional(o.name,N))
    P.write_attribute(s,"_mock_parent",H.optional(o.parent,N))
    if o.parent~=nil and o.parent~=N then
      if not P.isinstance(o.parent,G.NonCallableMock) then P.fail("TypeError") end
      s.parent=o.parent
    end
    s.children={}
    s.deleted={}
    s.wraps=H.optional(o.wraps,N)
    P.setattr(s,"_mock_wraps",s.wraps)
    s.unsafe=o.unsafe~=nil and P.truth(o.unsafe)
    local spec=H.optional(o.spec_set,o.spec)
    if spec~=nil and spec~=N then
      if call(B.callable,spec) then
        local ok,sig=pcall(method,P.import_module("inspect",0),"signature",spec)
        if ok then s.match_call=P.attr(sig,"bind")
        elseif not P.matches(sig,B.TypeError) and not P.matches(sig,B.ValueError) then error(sig,0) end
      end
      set_spec(s,spec)
    end
    reset(s)
    P.setattr(s,"side_effect",H.optional(o.side_effect,N))
    if o.return_value~=nil and o.return_value~=default then P.setattr(s,"return_value",o.return_value) end
    return configure(s,extras)
  end)
  local asyncMethods={__aenter__=true,__aexit__=true,__anext__=true}
  local function spec_child(s,key)
    local spec=s.autospec
    if not spec then return end
    local as_instance=false
    if key=="return_value" then
      if s.as_instance or P.kind(spec)~="class" then return end
      as_instance=true
    elseif key:sub(1,2)=="__" then return
    else
      local member=H.get(spec,key)
      if member==N or method(P.import_module("inspect",0),"isdatadescriptor",member) then return end
      if P.kind(member)=="native" then return P.call(G.MagicMock,{},{{"spec",member}}) end
      if P.kind(spec)=="class" and P.kind(member)=="function" then
        for _,base in ipairs(spec.mro) do
          local raw=base.namespace[key]
          if raw~=nil then
            if raw==member then member={tag="bound",fn=member,receiver=s} end
            break
          end
        end
      end
      spec=member
    end
    return P.call(G.create_autospec,{spec},{{"spec_set",s.strict},{"instance",as_instance}})
  end
  local function adopt(s,key,obj)
    local ancestor=s
    while ancestor do
      if ancestor==obj then return end
      ancestor=ancestor.parent
    end
    if obj.parent and obj.key then
      local old=obj.key=="()" and "return_value" or obj.key
      if obj.parent.children[old]==obj then obj.parent.children[old]=nil end
    end
    obj.parent,obj.key=s,key=="return_value" and "()" or key
    obj.label=join(s.label,obj.key)
    if key~="return_value" then
      P.write_attribute(obj,"_mock_name",key)
      P.write_attribute(obj,"_mock_parent",s)
    end
    s.children[key]=obj
  end
  ns.attach_mock=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self mock attribute",3)
    if type(o.attribute)~="string" or not P.isinstance(o.mock,G.NonCallableMock) then P.fail("TypeError") end
    P.setattr(o.self,o.attribute,o.mock)
    adopt(o.self,o.attribute,o.mock)
    return N
  end)
  ns.__repr__=nativeMethod(function(a)
    local s=a[1]
    local name=(s.named or s.key) and " name="..P.repr(s.label) or ""
    return "<"..s.cls.name..name.." id='"..P.repr(call(B.id,s)).."'>"
  end)
  local function child(s,key)
    local cls=s.mock_base or s.cls
    if cls==G.NonCallableMock then cls=G.Mock end
    if cls==G.NonCallableMagicMock then cls=G.MagicMock end
    if asyncMethods[key] then cls=G.AsyncMock
    elseif s.async_mock and key:sub(1,2)=="__" then cls=G.MagicMock end
    local wrapped=N
    if s.wraps~=N and key~="return_value" then wrapped=H.get(s.wraps,key) end
    local obj=spec_child(s,key) or call(cls)
    if wrapped~=N then
      obj.wraps=wrapped
      P.setattr(obj,"_mock_wraps",wrapped)
    end
    adopt(s,key,obj)
    method(B.object,"__setattr__",s,key,obj)
    return obj
  end
  ns.__setattr__=nativeMethod(function(a)
    local s,key,value=a[1],a[2],a[3]
    if methods[key] or key=="__hash__" then
      if s.allowed and not s.allowed[key] then P.fail("AttributeError",key) end
      if not s.mock_base then
        local base=s.cls
        s.cls=defineDictClass(P,base.name,{base},{__module__="unittest.mock"},{"__module__"})
        s.mock_base=base
      end
      if P.read_attribute(s,key)~=nil then method(B.object,"__delattr__",s,key) end
      local slot=value
      if not P.isinstance(value,G.NonCallableMock) then
        slot=nativeMethod(function(args,kw) return P.call(value,args,kw) end)
      end
      P.setattr(s.cls,key,slot)
      s.deleted[key]=nil
      return N
    end
    if key=="side_effect" then
      s.source=nil
    elseif key=="return_value" and value==default then
      if P.read_attribute(s,key)~=nil then method(B.object,"__delattr__",s,key) end
      return N
    end
    method(B.object,"__setattr__",s,key,value)
    if s.deleted then s.deleted[key]=nil end
    if P.kind(value)=="instance" and value.children and not value.named and not value.parent
      and P.isinstance(value,G.NonCallableMock) then
      adopt(s,key,value)
    end
    return N
  end)
  ns.__delattr__=nativeMethod(function(a)
    local s,key=a[1],a[2]
    if (methods[key] or key=="__hash__") and s.mock_base and s.cls.namespace[key]~=nil then
      return P.delattr(s.cls,key)
    end
    if s.deleted[key] then P.fail("AttributeError",key) end
    if P.read_attribute(s,key)~=nil then method(B.object,"__delattr__",s,key) end
    s.children[key]=nil
    s.deleted[key]=true
    return N
  end)
  ns.__getattr__=nativeMethod(function(a)
    local s,key=a[1],a[2]
    if s.sealed or s.deleted and s.deleted[key] then P.fail("AttributeError",key) end
    if key~="return_value" and (key:sub(1,2)=="__" or not s.unsafe and key:match("^assert") or s.allowed and not s.allowed[key]) then
      P.fail("AttributeError",key)
    end
    return child(s,key)
  end)
  local function invoke(a,k)
    local s,args=a[1],{table.unpack(a,2)}
    if s.check_call then P.call(s.check_call,args,k) end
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
          if value==nil then P.fail(s.async_mock and "StopAsyncIteration" or "StopIteration") end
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
  end
  G.CallableMixin.namespace.__call__=nativeMethod(function(a,k)
    if a[1].async_mock and a[1].check_call then
      return P.native_coroutine(function() return P.await(invoke(a,k)) end)
    end
    return invoke(a,k)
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
      if rv and P.read_attribute(s,"return_value")~=nil then method(B.object,"__delattr__",s,"return_value") end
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
  local function arguments(bind,item)
    local kw={}
    for key in P.iter(item.attrs.kwargs) do
      kw[#kw+1]={key,P.get(item.attrs.kwargs,key)}
    end
    local ok,result=pcall(P.call,bind,item.attrs.args.data,kw)
    if ok then return result.arguments end
    if not P.matches(result,B.TypeError) then error(result,0) end
  end
  local function matches(s,x,y)
    local bind=s.check_call or s.match_call
    if not bind or not P.isinstance(x,Call) or x.path~="" or y.path~="" then return P.eq(x,y) end
    local left,right=arguments(bind,x),arguments(bind,y)
    if left==nil or right==nil then return P.eq(x,y) end
    return P.eq(left,right)
  end
  for _,key in ipairs({"assert_called_with","assert_called_once_with","assert_any_call"}) do
    ns[key]=nativeMethod(function(a,k)
      local s=a[1]
      if key=="assert_called_once_with" then method(s,"assert_called_once") end
      local expected=record("",{table.unpack(a,2)},k,true)
      if key=="assert_any_call" then
        for item in P.iter(P.attr(s,"call_args_list")) do
          if matches(s,expected,item) then return N end
        end
        P.fail("AssertionError",signature(expected,s.label).." call not found")
      end
      local actual=P.attr(s,"call_args")
      if actual~=N and matches(s,expected,actual) then return N end
      local got=actual==N and "not called." or signature(actual,s.label)
      P.fail("AssertionError","expected call not found.\nExpected: "..signature(expected,s.label).."\n  Actual: "..got)
    end)
  end
  local function check_history(a,k,history)
    local o=bindOptions(a,k,"self calls any_order",2)
    local any=o.any_order~=nil and P.truth(o.any_order)
    local wanted,actual=H.array(o.calls),H.array(P.attr(o.self,history))
    if any then
      for _,v in ipairs(wanted) do
        local found
        for j,u in ipairs(actual) do
          if matches(o.self,v,u) then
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
        if not matches(o.self,v,actual[i+j]) then
          ok=false
          break
        end
      end
      if ok then return N end
    end
    P.fail("AssertionError","Calls not found.")
  end
  ns.assert_has_calls=nativeMethod(function(a,k) return check_history(a,k,"mock_calls") end)
  magic.__getattribute__=nativeMethod(function(a)
    local get=methods[a[2]]
    if get and a[1].deleted[a[2]] then P.fail("AttributeError",a[2]) end
    if get then return get(a[1]) end
    return method(B.object,"__getattribute__",a[1],a[2])
  end)
  local AsyncIterator=H.class("_AsyncIterator",{
    __aiter__=nativeMethod(function(a) return a[1] end),
    __anext__=nativeMethod(function(a)
      return P.native_coroutine(function()
        local value=a[1].nextItem()
        if value==nil then P.fail("StopAsyncIteration") end
        return value
      end)
    end)
  })
  local defaults={__len__=0,__bool__=true,__contains__=false,__exit__=false,__aexit__=false}
  defaults.__int__,defaults.__index__,defaults.__float__,defaults.__complex__=1,1,1.0,P.complex(0,1)
  local keys={
    "__round__","__divmod__","__rdivmod__",
    "__int__","__index__","__float__","__complex__","__abs__","__neg__","__pos__","__invert__",
    "__len__","__bool__","__contains__","__iter__","__enter__","__exit__","__getitem__","__setitem__","__delitem__",
    "__aiter__","__anext__","__aenter__","__aexit__"
  }
  local operators="add sub mul matmul truediv floordiv mod pow lshift rshift and xor or"
  for op in operators:gmatch("%S+") do
    for _,prefix in ipairs({"","r","i"}) do table.insert(keys,"__"..prefix..op.."__") end
  end
  for _,key in ipairs(keys) do
    methods[key]=function(s)
      if s.mock_base and s.cls.namespace[key]~=nil then
        return method(B.object,"__getattribute__",s,key)
      end
      local fn=P.read_attribute(s,key)
      if fn==nil then
        fn=child(s,key)
        if defaults[key]~=nil then P.setattr(fn,"return_value",defaults[key]) end
        if key=="__iter__" or key=="__aiter__" then P.setattr(fn,"return_value",P.list({})) end
      end
      return fn
    end
    magic[key]=nativeMethod(function(a,k)
      if a[1].deleted[key] then P.fail("TypeError","unsupported mock operation "..key) end
      if a[1].allowed and not a[1].allowed[key] then
        if key=="__bool__" then
          if not a[1].allowed.__len__ then return true end
          return call(B.len,a[1])~=0
        end
        P.fail("TypeError","unsupported mock operation "..key)
      end
      local value=P.call(methods[key](a[1]),{table.unpack(a,2)},k)
      if key=="__iter__" then return call(B.iter,value) end
      if key=="__aiter__" then
        local iterator=P.instance(AsyncIterator)
        iterator.nextItem=P.iter(value)
        return iterator
      end
      return value
    end)
  end
  local Patch,resolve=R.need("python/mod/unittest-patch").install(P,G,H,default,join)
  R.need("python/mock_helpers")(P,G,H,Call,Patch,resolve,methods)
  for key,fn in pairs(magic) do G.AsyncMock.namespace[key]=fn end
  G.AsyncMock.namespace.assert_has_awaits=nativeMethod(function(a,k)
    return check_history(a,k,"await_args_list")
  end)
end
return M
