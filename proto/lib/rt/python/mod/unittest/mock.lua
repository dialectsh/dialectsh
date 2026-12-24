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
    local name,args,kw=o.name or "",{},{}
    if o.value~=nil then
      for part in P.iter(o.value) do
        if type(part)=="string" then name=part
        elseif P.kind(part)=="tuple" then args=H.array(part)
        elseif P.kind(part)=="dict" then
          for key in P.iter(part) do kw[#kw+1]={key,P.get(part,key)} end
        else P.fail("TypeError", "a call is a tuple of a name, arguments and keywords, not "..P.type_name(part)) end
      end
    end
    return record(name,args,kw,o.two~=nil and P.truth(o.two))
  end)
  local function path(obj) return obj.path..(obj.parts and "()" or "") end
  C.__getattribute__=nativeMethod(function(a)
    local key=a[2]
    if key=="__getitem__" or key=="__iter__" or key=="__len__" then
      return record(join(path(a[1]),key),nil,nil,nil,a[1])
    end
    return method(B.object,"__getattribute__",a[1],key)
  end)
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
    local name,args,kwargs="",P.tuple({}),P.dict()
    if P.isinstance(y,Call) then
      if x.previous and y.previous and not P.eq(x.previous,y.previous) then return false end
      name,args,kwargs=y.path,y.attrs.args,y.attrs.kwargs
    elseif P.kind(y)=="tuple" then
      local parts=H.array(y)
      if #parts>3 then return false end
      local i=1
      if type(parts[i])=="string" then
        name=parts[i]
        i=i+1
      end
      if P.kind(parts[i])=="tuple" then
        args=parts[i]
        i=i+1
      end
      if P.kind(parts[i])=="dict" then
        kwargs=parts[i]
        i=i+1
      end
      if i<=#parts then return false end
    else
      return B.NotImplemented
    end
    if x.path~="" and x.path~=name then return false end
    return P.eq(args,x.attrs.args) and P.eq(kwargs,x.attrs.kwargs)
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
  ns.__dict__=call(B.property,P.native(function(a) return P.attribute_dict(a[1]) end))
  ns.__class__=call(B.property,P.native(function(a)
    return a[1].spec_class or a[1].cls
  end),P.native(function(a)
    a[1].spec_class=a[2]
    return N
  end))
  local function set_spec(s,spec,strict)
    if P.isinstance(spec,G.NonCallableMock) then
      P.raise(call(G.InvalidSpecError,"Cannot spec a Mock object."))
    end
    local allowed={}
    local names=P.kind(spec)=="list" or P.kind(spec)=="tuple"
    local seq=names and spec or call(B.dir,spec)
    s.async_members={}
    local inspect=P.import_module("inspect",0)
    for key in P.iter(seq) do
      allowed[key]=true
      if not names then
        local value=method(inspect,"getattr_static",spec,key,N)
        if P.isinstance(value,B.staticmethod) or P.isinstance(value,B.classmethod) then value=value.callable end
        if method(inspect,"iscoroutinefunction",value) then s.async_members[key]=true end
      end
    end
    for key,obj in pairs(s.children) do
      if not allowed[key] and key~="return_value" and P.read_attribute(s,key)==obj then
        method(B.object,"__delattr__",s,key)
      end
    end
    s.allowed=allowed
    s.strict=strict
    s.spec_class=nil
    if not names then s.spec_class=P.is_type(spec) and spec or call(B.type,spec) end
    P.write_attribute(s,"_mock_methods",seq)
    return N
  end
  G.FILTER_DIR=true
  ns.__dir__=nativeMethod(function(a)
    local s=a[1]
    local names=P.directory(s)
    if not P.truth(P.attr(P.import_module("unittest.mock",0),"FILTER_DIR")) then return call(B.list,names) end
    local result={}
    for name in pairs(s.allowed or {}) do P.set(names,name,true) end
    for name in P.iter(names) do
      if not s.deleted[name] and (name:sub(1,1)~="_" or name:sub(1,2)=="__" or s.allowed and s.allowed[name]) then
        result[#result+1]=name
      end
    end
    return P.list(result)
  end)
  ns.mock_add_spec=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self spec spec_set",2)
    return set_spec(o.self,o.spec,o.spec_set~=nil and P.truth(o.spec_set))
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
    if not s.mock_base then
      local base=s.cls
      s.cls=defineDictClass(P,base.name,{base},{__module__="unittest.mock"},{"__module__"})
      s.mock_base=base
    end
    s.label=type(o.name)=="string" and o.name or "mock"
    s.named=type(o.name)=="string" and o.name~=""
    P.write_attribute(s,"_mock_name",H.optional(o.name,N))
    P.write_attribute(s,"_mock_parent",H.optional(o.parent,N))
    if o.parent~=nil and o.parent~=N then
      if not P.isinstance(o.parent,G.NonCallableMock) then
        P.fail("TypeError", P.must_be("parent","a mock",o.parent))
      end
      s.parent=o.parent
    end
    P.write_attribute(s,"_mock_methods",N)
    s.children={}
    s.child_map=P.dict()
    P.write_attribute(s,"_mock_children",s.child_map)
    s.deleted={}
    s.wraps=H.optional(o.wraps,N)
    P.setattr(s,"_mock_wraps",s.wraps)
    s.unsafe=o.unsafe~=nil and P.truth(o.unsafe)
    local strict=o.spec_set~=nil and o.spec_set~=N
    local spec=o.spec
    if strict then spec=o.spec_set end
    if spec~=nil and spec~=N and method(P.import_module("inspect",0),"iscoroutinefunction",spec) then
      s.async_mock=true
    end
    reset(s)
    if spec~=nil and spec~=N then
      if call(B.callable,spec) then
        local ok,sig=pcall(method,P.import_module("inspect",0),"signature",spec)
        if ok then s.match_call=P.attr(sig,"bind")
        elseif not P.matches(sig,B.TypeError) and not P.matches(sig,B.ValueError) then error(sig,0) end
      end
      set_spec(s,spec,strict)
    end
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
      if P.isinstance(member,G.NonCallableMock) then
        P.raise(call(G.InvalidSpecError,"Cannot autospec attr "..P.repr(key).." from target "..P.repr(s)))
      end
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
      if obj.parent.children[old]==obj then
        obj.parent.children[old]=nil
        if P.has(obj.parent.child_map,old) then P.delete(obj.parent.child_map,old) end
      end
    end
    obj.parent,obj.key=s,key=="return_value" and "()" or key
    obj.label=join(s.label,obj.key)
    if key~="return_value" then
      P.set(s.child_map,key,obj)
      P.write_attribute(obj,"_mock_name",key)
      P.write_attribute(obj,"_mock_parent",s)
    end
    s.children[key]=obj
  end
  ns._extract_mock_name=nativeMethod(function(a) return a[1].label end)
  ns.attach_mock=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self mock attribute",3)
    if type(o.attribute)~="string" or not P.isinstance(o.mock,G.NonCallableMock) then
      P.fail("TypeError",
        type(o.attribute)~="string" and P.must_be("attribute","str",o.attribute) or P.must_be("mock","a mock",o.mock))
    end
    P.setattr(o.self,o.attribute,o.mock)
    adopt(o.self,o.attribute,o.mock)
    return N
  end)
  ns.__repr__=nativeMethod(function(a)
    local s=a[1]
    local name=(s.named or s.key) and " name="..P.repr(s.label) or ""
    if s.spec_class and P.is_type(s.spec_class) then
      name=name..(s.strict and " spec_set=" or " spec=")..P.repr(P.attr(s.spec_class,"__name__"))
    end
    return "<"..s.cls.name..name.." id='"..P.repr(call(B.id,s)).."'>"
  end)
  local function child(s,key)
    local cls=s.mock_base or s.cls
    if cls==G.NonCallableMock then cls=G.Mock end
    if cls==G.NonCallableMagicMock or cls==G.PropertyMock then cls=G.MagicMock end
    if asyncMethods[key] or s.async_members and s.async_members[key] then cls=G.AsyncMock
    elseif s.async_mock and (key:sub(1,2)=="__" or s.allowed and s.allowed[key]) then
      cls=G.MagicMock
    end
    local wrapped=N
    if s.wraps~=N and key~="return_value" and not methods[key] then wrapped=P.attr(s.wraps,key) end
    local obj=spec_child(s,key)
    if not obj then
      local factory=P.special(s,"_get_child_mock")
      if factory then
        local options={}
        if key~="return_value" then options={{"name",key},{"parent",s}} end
        obj=P.call(factory,{},options)
      else obj=call(cls) end
    end
    if wrapped~=N then
      obj.wraps=wrapped
      P.setattr(obj,"_mock_wraps",wrapped)
    end
    adopt(s,key,obj)
    if s.sealed then
      if obj.check_call and P.kind(obj.autospec)~="class" then P.attr(obj,"return_value") end
      call(G.seal,obj)
    end
    method(B.object,"__setattr__",s,key,obj)
    return obj
  end
  local explicit={__hash__=true,__repr__=true,__str__=true,__dir__=true,__eq__=true,__ne__=true,
                  __lt__=true,__le__=true,__gt__=true,__ge__=true}
  local restricted={__getattr__=true,__setattr__=true,__init__=true,__new__=true,__del__=true}
  ns.__setattr__=nativeMethod(function(a)
    local s,key,value=a[1],a[2],a[3]
    if s.sealed and P.read_attribute(s,key)==nil and P.optional_attr(s.cls,key)==nil then
      P.fail("AttributeError","Cannot set "..join(s.label,key))
    end
    if s.strict and not s.allowed[key] and key~="return_value" and key~="side_effect"
      and P.read_attribute(s,key)==nil and H.get(s.cls,key)==N then
      P.fail("AttributeError",key)
    end
    if restricted[key] then
      P.fail("AttributeError","Attempting to set unsupported magic method "..P.repr(key)..".")
    end
    if methods[key] or explicit[key] then
      if s.allowed and not s.allowed[key] then P.fail("AttributeError",key) end
      if P.read_attribute(s,key)~=nil then method(B.object,"__delattr__",s,key) end
      local slot=value
      if P.isinstance(value,G.NonCallableMock) then
        if not value.named and not value.parent then adopt(s,key,value) end
      else
        slot=nativeMethod(function(args,kw) return P.call(value,args,kw) end)
      end
      P.setattr(s.cls,key,slot)
      s.deleted[key]=nil
      return N
    end
    if key=="side_effect" then
      if value~=N and not P.is_exception(value) and not call(B.callable,value) then
        local ok,iter=pcall(call,B.iter,value)
        if ok then value=iter
        elseif not P.matches(iter,B.TypeError) then error(iter,0) end
      end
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
    if (methods[key] or explicit[key]) and s.mock_base and s.cls.namespace[key]~=nil then
      return P.delattr(s.cls,key)
    end
    if s.deleted[key] then P.fail("AttributeError",key) end
    if P.read_attribute(s,key)~=nil then method(B.object,"__delattr__",s,key) end
    s.children[key]=nil
    if P.has(s.child_map,key) then P.delete(s.child_map,key) end
    s.deleted[key]=true
    return N
  end)
  local function invalid_assertion(key)
    for _,prefix in ipairs({"assert","assret","asert","aseert","assrt"}) do
      if key:sub(1,#prefix)==prefix then return true end
    end
    return ns["assert_"..key]~=nil
  end
  ns.__getattr__=nativeMethod(function(a)
    local s,key=a[1],a[2]
    if s.sealed and not (s.autospec and s.allowed and s.allowed[key]) then
      P.fail("AttributeError",join(s.label,key))
    end
    if s.deleted and s.deleted[key] then P.fail("AttributeError",key) end
    if key~="return_value" and s.allowed then
      if not s.allowed[key] or methods[key] then P.fail("AttributeError","Mock object has no attribute "..P.repr(key)) end
    elseif key:sub(1,2)=="__" then P.fail("AttributeError",key)
    elseif not s.unsafe and invalid_assertion(key) then
      P.fail("AttributeError",P.repr(key).." is not a valid assertion. Use a spec for the mock if "..P.repr(key)
        .." is meant to be an attribute.")
    end
    if key=="return_value" and s.wraps~=N then return default end
    if key~="return_value" and s.children[key] then return s.children[key] end
    return child(s,key)
  end)
  local function increment(s,args,k)
    local item=record("",args,k,true)
    P.setattr(s,"called",true)
    P.setattr(s,"call_count",P.attr(s,"call_count")+1)
    P.setattr(s,"call_args",item)
    method(P.attr(s,"call_args_list"),"append",item)
    local cur,name=s,""
    while cur do
      local entry=record(name,args,k)
      method(P.attr(cur,"mock_calls"),"append",entry)
      if name~="" and not name:find("()",1,true) and not name:match("^__.-__") then
        method(P.attr(cur,"method_calls"),"append",entry)
      end
      name=join(cur.key or "",name)
      cur=cur.parent
    end
    return item
  end
  local function execute(s,args,k)
    local function run(fn)
      if s.async_mock and method(P.import_module("inspect",0),"iscoroutinefunction",fn) then
        return P.await(P.call(fn,args,k))
      end
      return P.call(fn,args,k)
    end
    local effect=P.attr(s,"side_effect")
    if effect~=N then
      if P.is_exception(effect) or P.exception_class(effect) then P.raise(effect) end
      local value
      if call(B.callable,effect) then value=run(effect)
      else
        if s.source~=effect then s.source,s.next=effect,P.iter(effect) end
        value=s.next()
        if value==nil then P.fail(s.async_mock and "StopAsyncIteration" or "StopIteration") end
        if P.is_exception(value) or P.exception_class(value) then P.raise(value) end
      end
      if value~=default then return value end
    end
    if s.wraps~=N and P.read_attribute(s,"return_value")==nil then return run(s.wraps) end
    return P.attr(s,"return_value")
  end
  ns._increment_mock_call=nativeMethod(function(a,k)
    increment(a[1],{table.unpack(a,2)},k)
    return N
  end)
  ns._mock_call=nativeMethod(function(a,k)
    return execute(a[1],{table.unpack(a,2)},k)
  end)
  local function invoke(a,k)
    local s,args=a[1],{table.unpack(a,2)}
    if s.check_call then P.call(s.check_call,args,k) end
    local item=increment(s,args,k)
    if s.async_mock then
      return P.native_coroutine(function()
        P.setattr(s,"await_count",P.attr(s,"await_count")+1)
        P.setattr(s,"await_args",item)
        method(P.attr(s,"await_args_list"),"append",item)
        return execute(s,args,k)
      end,"AsyncMockMixin._execute_mock_call")
    end
    return execute(s,args,k)
  end
  G.CallableMixin.namespace.__call__=nativeMethod(function(a,k)
    if a[1].async_mock and a[1].check_call then
      return P.native_coroutine(function() return P.await(invoke(a,k)) end)
    end
    return invoke(a,k)
  end)
  ns.configure_mock=nativeMethod(function(a,k)
    if #a~=1 then P.bad_call(a, nil, 1, 1) end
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
      if rv and P.read_attribute(s,"return_value")~=nil then
        if s.magic_default~=nil then P.setattr(s,"return_value",s.magic_default)
        else method(B.object,"__delattr__",s,"return_value") end
      end
      for _,v in pairs(s.children) do clear(v) end
    end
    clear(o.self)
    return N
  end)
  local function check(ok,msg)
    if not ok then P.fail("AssertionError",msg) end
    return N
  end
  local function display(s)
    return s.key and s.key~="()" and s.key or s.named and s.label or "mock"
  end
  local function wrong_count(s,expected)
    local n=P.attr(s,"call_count")
    local history=P.attr(s,"mock_calls")
    local calls=P.truth(history) and "\nCalls: "..P.repr(history).."." or ""
    P.fail("AssertionError","Expected '"..display(s).."' "..expected..". Called "..n.." times."..calls)
  end
  for key,expected in pairs({assert_called="to have been called",assert_called_once="to have been called once",assert_not_called="to not have been called"}) do
    ns[key]=nativeMethod(function(a,k)
      local s=bindOptions(a,k,"self",1).self
      local n=P.attr(s,"call_count")
      local ok=key=="assert_called" and n>0 or key=="assert_called_once" and n==1 or key=="assert_not_called" and n==0
      if not ok then wrong_count(s,expected) end
      return N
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
    return nil,result
  end
  local function mismatch(s,item,message)
    local bind=s.check_call or s.match_call
    if bind and P.isinstance(item,Call) and item.path=="" then
      local _,cause=arguments(bind,item)
      if cause then P.raise(call(B.AssertionError,message),cause) end
    end
    P.fail("AssertionError",message)
  end
  local function call_binder(s,path)
    for part in path:gsub("%(%)",".return_value."):gmatch("[^.]+") do
      s=s.children[part]
      if not s then return end
    end
    return s.check_call or s.match_call
  end
  local function matches(s,x,y)
    if P.kind(x)=="tuple" then x=call(Call,x) end
    if not P.isinstance(x,Call) then return P.eq(y,x) end
    if x.path~=y.path then
      if s.match_call or s.check_call then return false end
      return P.eq(y,x)
    end
    local bind=call_binder(s,x.path)
    if not bind then return P.eq(y,x) end
    local left,right=arguments(bind,x),arguments(bind,y)
    if left==nil or right==nil then return P.eq(y,x) end
    return P.eq(left,right)
  end
  for _,key in ipairs({"assert_called_with","assert_called_once_with","assert_any_call"}) do
    ns[key]=nativeMethod(function(a,k)
      local s=a[1]
      if key=="assert_called_once_with" and P.attr(s,"call_count")~=1 then wrong_count(s,"to be called once") end
      local label=display(s)
      local expected=record("",{table.unpack(a,2)},k,true)
      if key=="assert_any_call" then
        for item in P.iter(P.attr(s,"call_args_list")) do
          if matches(s,expected,item) then return N end
        end
        mismatch(s,expected,signature(expected,label).." call not found")
      end
      local actual=P.attr(s,"call_args")
      if actual~=N and matches(s,expected,actual) then return N end
      local got=actual==N and "not called." or signature(actual,label)
      mismatch(s,expected,"expected call not found.\nExpected: "..signature(expected,label).."\n  Actual: "..got)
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
    local errors,cause={}
    for i,item in ipairs(wanted) do
      local binding=P.isinstance(item,Call) and call_binder(o.self,item.path)
      local _,err
      if binding then _,err=arguments(binding,item) end
      errors[i]=err or N
      cause=cause or err
    end
    local awaits=history=="await_args_list"
    local message=awaits and "Awaits not found." or "Calls not found."
    if cause then message="Error processing expected "..(awaits and "awaits" or "calls")..".\nErrors: "..P.repr(P.list(errors)) end
    message=message.."\nExpected: "..P.repr(P.list(wanted))..(awaits and "\nActual: " or "\n  Actual: ")..P.repr(P.list(actual))
    if cause then P.raise(call(B.AssertionError,message),cause) end
    P.fail("AssertionError",message)
  end
  ns.assert_has_calls=nativeMethod(function(a,k) return check_history(a,k,"mock_calls") end)
  R.need("python/mock_magic")(P,G,H,methods,magic,child)
  local Patch,resolve=R.need("python/mod/unittest-patch").install(P,G,H,default,join)
  R.need("python/mock_helpers")(P,G,H,Call,Patch,resolve,methods)
  for key,fn in pairs(magic) do G.AsyncMock.namespace[key]=fn end
  G.AsyncMock.namespace.assert_has_awaits=nativeMethod(function(a,k)
    return check_history(a,k,"await_args_list")
  end)
end
return M
