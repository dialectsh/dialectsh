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
  G._Call,G._patch,G._callable=Call,Patch,B.callable
  G._CallList=P.class("_CallList",{B.list},{})
  G.InvalidSpecError=P.class("InvalidSpecError",{B.Exception},{})
  local keys={}
  for key in pairs(methods) do table.insert(keys,key) end
  G._magics=call(B.set,P.list(keys))
  G._get_target=f(function(a,k)
    local target=bind_named(a,k,"target",1).target
    if type(target)~="string" then P.fail("TypeError") end
    local prefix,key=target:match("^(.+)%.([^.]+)$")
    if not prefix then P.fail("TypeError") end
    return P.tuple({f(function() return resolve(prefix) end),key})
  end)
  local sent=H.class("_SentinelObject",{
    __copy__=m(function(a) return a[1] end),
    __deepcopy__=m(function(a) return a[1] end),
    __repr__=m(function(a) return "sentinel."..P.attr(a[1],"name") end)
  })
  G.sentinel=P.instance(H.class("_Sentinel",{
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
      if not P.isinstance(obj,G.NonCallableMock) then P.fail("TypeError") end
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
      P.fail("AssertionError","await not found")
    end)
  end
  G.create_autospec=f(function(a,k)
    local spec=a[1]
    if spec==nil or #a>3 then P.fail("TypeError") end
    local cls=call(B.callable,spec) and G.MagicMock or G.NonCallableMagicMock
    if method(P.import_module("inspect",0),"iscoroutinefunction",spec) then cls=G.AsyncMock end
    local opts,kw=H.options(k),{}
    for _,pair in ipairs(k) do
      if pair[1]~="spec_set" and pair[1]~="instance" then table.insert(kw,pair) end
    end
    local strict=H.optional(a[2],opts.spec_set)
    table.insert(kw,{strict~=nil and P.truth(strict) and "spec_set" or "spec",spec})
    return P.call(cls,{},kw)
  end)
  G.mock_open=f(function(a,k)
    local o=bind_named(a,k,"mock read_data",0)
    local opener=o.mock
    if not opener or opener==N then opener=call(G.MagicMock) end
    local file=P.attr(opener,"return_value")
    local data=H.optional(o.read_data,"")
    local stream=method(P.import_module("io",0),P.kind(data)=="bytes" and "BytesIO" or "StringIO",data)
    for _,name in ipairs({"read","readline","readlines"}) do P.setattr(P.attr(file,name),"side_effect",P.attr(stream,name)) end
    P.setattr(P.attr(file,"__enter__"),"return_value",file)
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
