-- SPDX-License-Identifier: MIT
-- Implement subtest handling for unittest.
return function(P,T,sub,classify,report)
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
    t.attrs._subtest=s.outer
    if not t.result or e==N or t.expecting then return false end
    local key,detail=classify(t,e)
    report(t.result,key,s,detail,true)
    t.failed=true
    return true
  end)
  T.subTest=m(function(a,k)
    if #a>2 then P.fail("TypeError") end
    local s,params,msg=P.instance(sub),{},a[2]
    for _,pair in ipairs(k) do
      if pair[1]=="msg" then
        if msg~=nil then P.fail("TypeError") end
        msg=pair[2]
      else params[#params+1]=pair end
    end
    s.test=a[1]
    s.params,s.msg=params,msg
    return s
  end)
end
