-- SPDX-License-Identifier: MIT
-- Implement subtest handling for unittest.
return function(P,T,sub,classify,stopSubtests)
  local N,m=P.none,P.native_method
  local method=R.need("python/stdlib")(P).method
  local function suffix(s)
    local params={}
    for i,pair in ipairs(s.params) do params[i]=pair[1].."="..P.repr(pair[2]) end
    local text=s.msg~=nil and " ["..P.show(s.msg).."]" or ""
    if #params>0 or s.msg==nil then text=text.." ("..(params[1] and table.concat(params,", ") or "<subtest>")..")" end
    return text
  end
  sub.namespace.__str__=m(function(a) return P.show(a[1].test)..suffix(a[1]) end)
  sub.namespace.id=m(function(a) return method(a[1].test,"id")..suffix(a[1]) end)
  sub.namespace.shortDescription=m(function(a) return method(a[1].test,"shortDescription") end)
  sub.namespace.__enter__=m(function(a)
    local s=a[1]
    if not s.test.result or P.optional_attr(s.test.result,"addSubTest")==nil then return N end
    local outer=s.test.attrs._subtest
    s.outer=outer
    if outer and outer~=N then
      local seen={}
      for _,pair in ipairs(s.params) do seen[pair[1]]=true end
      for _,pair in ipairs(outer.params) do
        if not seen[pair[1]] then table.insert(s.params,pair) end
      end
    end
    s.test.attrs._subtest=s
    return N
  end)
  sub.namespace.__exit__=m(function(a)
    local s,e=a[1],a[3]
    local t=s.test
    if not s.outer then return false end
    t.attrs._subtest=s.outer
    local result=t.result
    if e==N then
      if not s.failed then method(result,"addSubTest",t,s,N) end
      return false
    end
    if P.matches(e,stopSubtests) then return false end
    local key,detail=classify(t,e)
    if t.expecting and key~="skipped" then return false end
    t.failed=true
    local parent=s.outer
    while parent~=N do
      parent.failed=true
      parent=parent.outer
    end
    if key=="skipped" then method(result,"addSkip",s,detail)
    else method(result,"addSubTest",t,s,P.tuple({a[2],e,a[4]})) end
    if P.truth(P.attr(result,"failfast")) then P.raise(P.make_exception(stopSubtests,{})) end
    return true
  end)
  T.subTest=m(function(a,k)
    if #a>2 then P.bad_call(a, nil, 0, 2) end
    local s,params,msg=P.instance(sub),{},a[2]
    for _,pair in ipairs(k) do
      if pair[1]=="msg" then
        if msg~=nil then P.bad_keyword("msg",true) end
        msg=pair[2]
      else params[#params+1]=pair end
    end
    s.test=a[1]
    s.attrs.test_case=a[1]
    s.attrs.failureException=P.attr(a[1],"failureException")
    s.params,s.msg=params,msg
    return s
  end)
end
