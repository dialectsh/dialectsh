-- SPDX-License-Identifier: MIT
-- Supply call and object helpers to unittest.mock.
return function(P,G,H,Call,Patch,resolve,methods)
  local B,N,m,f=P.builtins,P.none,P.native_method,P.native
  local bind_named=R.need("python/testargs")(P)
  local call,method=H.call,H.method
  local function mock(name,base,ns)
    local cls=P.class(name,{base},ns)
    cls.has_dict=true
    G[name]=cls
  end
  G._Call,G._patch=Call,Patch
  G._callable=f(function(a)
    local obj=a[1]
    if P.kind(obj)=="bound" then obj=obj.fn end
    if P.isinstance(obj,B.classmethod) or P.isinstance(obj,B.staticmethod) then obj=obj.callable end
    return call(B.callable,obj)
  end)
  G._CallList=P.class("_CallList",{B.list},{
    __repr__=m(function(a)
      local items=call(B.list,a[1])
      local text=P.repr(items)
      if #text<=80 then return text end
      return method(P.import_module("pprint",0),"pformat",items)
    end),
    __contains__=m(function(a)
      local history,wanted=a[1],a[2]
      if P.kind(P.payload(wanted))~="list" then return method(B.list,"__contains__",history,wanted) end
      local items=H.array(wanted)
      for start=0,call(B.len,history)-#items do
        local match=true
        for j,item in ipairs(items) do
          if not P.eq(P.get(history,start+j-1),item) then
            match=false
            break
          end
        end
        if match then return true end
      end
      return false
    end)
  })
  G.InvalidSpecError=P.class("InvalidSpecError",{B.Exception},{})
  local keys={}
  for key in pairs(methods) do table.insert(keys,key) end
  G._magics=call(B.set,P.list(keys))
  G._get_target=f(function(a,k)
    local target=bind_named(a,k,"target",1).target
    if type(target)~="string" then
      P.fail("TypeError", "Need a valid target to patch. You supplied: "..P.repr(target))
    end
    local prefix,key=target:match("^(.+)%.([^.]+)$")
    if not prefix then P.fail("TypeError", "Need a valid target to patch. You supplied: "..P.repr(target)) end
    return P.tuple({f(function() return resolve(prefix) end),key})
  end)
  local sent=H.class("_SentinelObject",{
    __module__="unittest.mock",
    __reduce__=m(function(a) return "sentinel."..P.attr(a[1],"name") end),
    __copy__=m(function(a) return a[1] end),
    __deepcopy__=m(function(a) return a[1] end),
    __repr__=m(function(a) return "sentinel."..P.attr(a[1],"name") end)
  })
  G.sentinel=P.instance(H.class("_Sentinel",{
    __module__="unittest.mock",
    __reduce__=m(function() return "sentinel" end),
    __getattr__=m(function(a)
      if a[2]:match("^__") then P.fail("AttributeError",a[2]) end
      local obj=P.instance(sent)
      obj.attrs.name=a[2]
      P.setattr(a[1],a[2],obj)
      return obj
    end)
  }))
  G.sentinel.attrs.DEFAULT=G.DEFAULT
  G.seal=f(function(a,k)
    local function seal(obj)
      if not P.isinstance(obj,G.NonCallableMock) then
        P.fail("TypeError", P.must_be("seal() argument 'mock'","a mock",obj))
      end
      obj.sealed=true
      for _,child in pairs(obj.children) do seal(child) end
    end
    seal(bind_named(a,k,"mock",1).mock)
    return N
  end)
  mock("PropertyMock",G.Mock,{
    __get__=m(function(a) return call(a[1]) end),
    __set__=m(function(a) return call(a[1],a[3]) end)
  })
  local async={}
  mock("AsyncMock",G.Mock,async)
  async.__init__=m(function(a,k)
    a[1].async_mock=true
    return P.call(P.attr(G.Mock,"__init__"),a,k)
  end)
  for key,n in pairs({assert_not_awaited=0,assert_awaited_once=1,assert_awaited=-1}) do
    async[key]=m(function(a,k)
      local count=P.attr(bind_named(a,k,"self",1).self,"await_count")
      if n==-1 and count==0 or n>=0 and count~=n then P.fail("AssertionError","Unexpected await count: "..count) end
      return N
    end)
  end
  for _,key in ipairs({"assert_awaited_with","assert_awaited_once_with","assert_any_await"}) do
    async[key]=m(function(a,k)
      local args={table.unpack(a,2)}
      local calls=P.attr(a[1],"await_args_list")
      local expected=P.call(G.call,args,k)
      if key=="assert_awaited_once_with" then method(a[1],"assert_awaited_once") end
      for item in P.iter(calls) do
        if key~="assert_any_await" then item=P.attr(a[1],"await_args") end
        if P.eq(item,expected) then return N end
      end
      if key=="assert_awaited_with" and P.length(calls)==0 then P.fail("AssertionError","Not awaited") end
      P.fail("AssertionError","expected await not found")
    end)
  end
  G.create_autospec=f(function(a,k)
    local fields,kw={},{}
    for _,pair in ipairs(k) do
      local key=pair[1]
      local dest=(key=="spec" or key=="spec_set" or key=="instance" or key=="unsafe") and fields or kw
      dest[#dest+1]=pair
    end
    local opts=bind_named(a,fields,"spec spec_set instance unsafe",1,3)
    R.need("python/mod/unittest-patch").check_options(P,opts.unsafe,kw)
    local spec=opts.spec
    if P.isinstance(spec,B.classmethod) or P.isinstance(spec,B.staticmethod) then
      spec=method(spec,"__get__",N,B.object)
    end
    if P.kind(spec)=="list" or P.kind(spec)=="tuple" then spec=P.typeof(spec) end
    local instance=opts.instance~=nil and P.truth(opts.instance)
    local inspect=P.import_module("inspect",0)
    local target=spec
    if instance and P.kind(spec)=="class" then
      target=N
      for _,base in ipairs(spec.mro) do
        if base.namespace.__call__ then
          target=P.attr(spec,"__call__")
          break
        end
      end
    end
    local cls=call(B.callable,target) and G.MagicMock or G.NonCallableMagicMock
    if method(inspect,"iscoroutinefunction",target) then
      if instance then P.fail("RuntimeError","Instance can not be True when create_autospec is mocking an async function") end
      cls=G.AsyncMock
    end
    local strict=opts.spec_set~=nil and P.truth(opts.spec_set)
    kw[#kw+1]={strict and "spec_set" or "spec",spec}
    local sig
    if cls~=G.NonCallableMagicMock then
      local ok,result=pcall(method,inspect,"signature",target)
      if ok then
        sig=result
        if target~=spec and P.kind(target)=="function" and target.positional_count>0 then
          local params={table.unpack(sig.seq,2)}
          sig=P.call(P.attr(sig,"replace"),{},{{"parameters",P.list(params)}})
        end
      elseif not P.matches(result,B.ValueError) and not P.matches(result,B.TypeError) then
        error(result,0)
      end
    end
    local obj=P.call(cls,{},kw)
    obj.autospec,obj.strict,obj.as_instance=spec,strict,instance
    if P.kind(spec)=="function" then
      P.write_attribute(obj,"mock",obj)
      P.setattr(obj.cls,"__get__",m(function(args)
        if args[2]==N then return args[1] end
        return {tag="bound",fn=args[1],receiver=args[2]}
      end))
      local rv=obj.children.return_value
      if rv and rv.parent==obj then rv.parent,rv.key=nil,nil end
      local name=P.attr(spec,"__name__")
      P.write_attribute(obj,"__name__",name=="<lambda>" and "funcopy" or name)
    end
    if sig then
      obj.check_call=P.attr(sig,"bind")
      P.write_attribute(obj,"__signature__",sig)
    end
    return obj
  end)
  G.mock_open=f(function(a,k)
    local o=bind_named(a,k,"mock read_data",0)
    local data=H.optional(o.read_data,"")
    local io=P.import_module("io",0)
    local kind=P.kind(data)=="bytes" and "BytesIO" or "StringIO"
    local stream=method(io,kind,data)
    local opener=o.mock
    if opener==nil or opener==N then opener=call(G.MagicMock) end
    local file=P.attr(opener,"return_value")
    P.setattr(opener,"side_effect",f(function()
      stream=method(io,kind,data)
      return G.DEFAULT
    end))
    for _,name in ipairs({"read","readline","readlines"}) do
      local reader=P.attr(file,name)
      P.setattr(reader,"return_value",N)
      P.setattr(reader,"side_effect",f(function(args,kw)
        if P.attr(reader,"return_value")~=N then return G.DEFAULT end
        return P.call(P.attr(stream,name),args,kw)
      end))
    end
    local function line()
      local value=method(file,"readline")
      if not P.truth(value) then P.fail("StopIteration") end
      return value
    end
    P.setattr(P.attr(file,"__next__"),"side_effect",f(line))
    P.setattr(P.attr(file,"__iter__"),"side_effect",f(function()
      return call(B.iter,P.attr(file,"readline"),P.kind(data)=="bytes" and P.bytes("") or "")
    end))
    P.setattr(P.attr(file,"__enter__"),"return_value",file)
    P.setattr(P.attr(file,"__exit__"),"side_effect",f(function()
      method(file,"close")
      return false
    end))
    return opener
  end)
  local thread={DEFAULT_TIMEOUT=N}
  mock("ThreadingMock",G.MagicMock,thread)
  thread.wait_until_called=m(function(a,k)
    local o=bind_named(a,k,"self timeout",1,1)
    local t=H.optional(o.timeout,H.get(a[1],"timeout"))
    if P.isinstance(t,G.Mock) then t=P.attr(a[1],"DEFAULT_TIMEOUT") end
    local ready=function() return P.truth(P.attr(a[1],"called")) end
    if not R.need("python/scheduler")(P).wait(ready,t~=N and t or nil) then P.fail("AssertionError","call timed out") end
    return N
  end)
end
