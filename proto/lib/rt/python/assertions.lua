-- SPDX-License-Identifier: MIT
-- Install TestCase assertions for unittest.
return function(P,T)
  local H=R.need("python/stdlib")(P)
  local bind_named=R.need("python/testargs")(P)
  local B,N,m=P.builtins,P.none,P.native_method
  T._formatMessage=m(function(a,k)
    local o=bind_named(a,k,"self msg standardMsg",3)
    if not P.truth(P.attr(o.self,"longMessage")) then
      if P.truth(o.msg) then return o.msg end
      return o.standardMsg
    end
    if o.msg==N then return o.standardMsg end
    return P.show(o.standardMsg).." : "..P.show(o.msg)
  end)
  local function fail(s,text,msg)
    local message=H.method(s,"_formatMessage",H.optional(msg,N),text)
    P.raise(H.call(P.attr(s,"failureException"),message))
  end
  T.longMessage,T.failureException,T.maxDiff=true,B.AssertionError,640
  T.fail=m(function(a,k)
    local o=bind_named(a,k,"self msg",1)
    P.raise(H.call(P.attr(o.self,"failureException"),H.optional(o.msg,N)))
  end)
  local function check(name,params,n,test)
    T["assert"..name]=m(function(a,k)
      local o=bind_named(a,k,"self "..params.." msg",n+1)
      local text=test(o)
      if text then fail(o.self,text,o.msg) end
      return N
    end)
  end
  for _,positive in ipairs({true,false}) do
    check(positive and "True" or "False","expr",1,function(o)
      if P.truth(o.expr)~=positive then return P.repr(o.expr).." is not "..(positive and "true" or "false") end
    end)
    check(positive and "IsNone" or "IsNotNone","obj",1,function(o)
      if (o.obj==N)~=positive then return positive and P.repr(o.obj).." is not None" or "unexpectedly None" end
    end)
    check(positive and "IsInstance" or "NotIsInstance","obj cls",2,function(o)
      if H.call(B.isinstance,o.obj,o.cls)~=positive then
        return P.repr(o.obj)..(positive and " is not an instance of " or " is an instance of ")..P.repr(o.cls)
      end
    end)
    check(positive and "Regex" or "NotRegex","text "..(positive and "expected_regex" or "unexpected_regex"),2,function(o)
      local re=P.import_module("re",0)
      local regex=H.method(re,"compile",H.optional(o.expected_regex,o.unexpected_regex))
      local match=H.method(regex,"search",o.text)
      if (match~=N)~=positive then
        local pat=P.repr(P.attr(regex,"pattern"))
        if positive then return "Regex didn't match: "..pat.." not found in "..P.repr(o.text) end
        return "Regex matched: "..P.repr(H.method(match,"group")).." matches "..pat.." in "..P.repr(o.text)
      end
    end)
    T[positive and "assertAlmostEqual" or "assertNotAlmostEqual"]=m(function(a,k)
      local o=bind_named(a,k,"self first second places msg delta",3)
      local x,y=o.first,o.second
      local delta,places=o.delta,o.places
      if delta~=nil and delta~=N and places~=nil and places~=N then P.fail("TypeError","specify delta or places not both") end
      local same=P.truth(P.eq(x,y))
      if same and positive then return N end
      local diff=H.call(B.abs,P.bin("Sub",x,y))
      local desc
      if delta~=nil and delta~=N then
        same=same or P.truth(P.compare("LtE",diff,delta))
        desc=P.repr(delta).." delta"
      else
        if places==nil or places==N then places=7 end
        same=same or P.truth(P.eq(H.call(B.round,diff,places),0))
        desc=P.show(places).." places"
      end
      if same~=positive then
        local text=P.repr(x)..(positive and " != " or " == ")..P.repr(y).." within "..desc
        if positive then text=text.." ("..P.repr(diff).." difference)" end
        fail(o.self,text,o.msg)
      end
      return N
    end)
  end
  local ops={NotEqual={"NotEq","=="},Is={"Is","is not"},IsNot={"IsNot","unexpectedly identical"},
    In={"In","not found in"},NotIn={"NotIn","unexpectedly found in"},Less={"Lt","not less than"},
    LessEqual={"LtE","not less than or equal to"},Greater={"Gt","not greater than"},GreaterEqual={"GtE","not greater than or equal to"}}
  for name,v in pairs(ops) do
    local contains=name=="In" or name=="NotIn"
    check(name,contains and "member container" or "first second",2,function(o)
      local x,y=H.optional(o.first,o.member),H.optional(o.second,o.container)
      if not P.truth(P.compare(v[1],x,y)) then
        if name=="IsNot" then return "unexpectedly identical: "..P.repr(x) end
        return P.repr(x).." "..v[2].." "..P.repr(y)
      end
    end)
  end
  check("CountEqual","first second",2,function(o)
    local util=P.import_module("unittest.util",0)
    local rows=H.method(util,"_count_diff_all_purpose",o.first,o.second)
    local lines={}
    for row in P.iter(rows) do
      lines[#lines+1]=("First has %d, Second has %d:  %s"):format(P.get(row,0),P.get(row,1),P.repr(P.get(row,2)))
    end
    if #lines>0 then return "Element counts were not equal:\n"..table.concat(lines,"\n") end
  end)
  R.need("python/unittest_logs")(P,T)
  T.addTypeEqualityFunc=m(function(a,k)
    local o=bind_named(a,k,"self typeobj function",3)
    o.self.equality=o.self.equality or {}
    o.self.equality[o.typeobj]=o["function"]
    return N
  end)
  local summary=R.need("python/unittest_diff")
  T._diffThreshold=65536
  T._baseAssertEqual=m(function(a,k)
    local o=bind_named(a,k,"self first second msg",3)
    if not P.truth(P.eq(o.first,o.second)) then
      fail(o.self,summary(P,o.first,o.second),o.msg)
    end
    return N
  end)
  T._truncateMessage=m(function(a,k)
    local o=bind_named(a,k,"self message diff",3)
    local max=P.attr(o.self,"maxDiff")
    local size=P.length(o.diff)
    if max~=N and size>max then
      return o.message.."\nDiff is "..size.." characters long. Set self.maxDiff to None to see it."
    end
    return o.message..o.diff
  end)
  local function equality(o,x,y,kind,sequence,reason)
    if kind and (not H.call(B.isinstance,x,kind) or not H.call(B.isinstance,y,kind)) then return "Expected two "..kind.name.." objects" end
    if not reason and P.truth(P.eq(x,y)) then return end
    local text=reason or summary(P,x,y)
    local diff
    if not sequence and type(x)=="string" and type(y)=="string" then
      local limit=P.attr(o.self,"_diffThreshold")
      if P.length(x)>limit or P.length(y)>limit then return text end
      if x:sub(-1)~="\n" or y:sub(-1)~="\n" then
        if x~="" then x=x.."\n" end
        if y~="" then y=y.."\n" end
      end
      local lines=H.method(P.import_module("difflib",0),"ndiff",H.method(x,"splitlines",true),H.method(y,"splitlines",true))
      diff="\n"..table.concat(H.array(lines))
    elseif sequence or H.call(B.isinstance,x,B.dict) and H.call(B.isinstance,y,B.dict) then
      local pretty=P.import_module("pprint",0)
      local left=H.method(H.method(pretty,"pformat",x),"splitlines")
      local right=H.method(H.method(pretty,"pformat",y),"splitlines")
      diff="\n"..table.concat(H.array(H.method(P.import_module("difflib",0),"ndiff",left,right)),"\n")
    end
    if not diff then return text end
    return H.method(o.self,"_truncateMessage",text,diff)
  end
  for name,params in pairs({Equal="first second",MultiLineEqual="first second",DictEqual="d1 d2",SetEqual="set1 set2",
      ListEqual="list1 list2",TupleEqual="tuple1 tuple2"}) do
    local l,r=params:match("(%w+) (%w+)")
    local kind=({MultiLineEqual=B.str,DictEqual=B.dict,ListEqual=B.list,TupleEqual=B.tuple})[name]
    check(name,params,2,function(o)
      if name=="Equal" and o.self.equality and P.typeof(o[l])==P.typeof(o[r]) then
        local fn=o.self.equality[P.typeof(o[l])]
        if fn~=nil then
          if type(fn)=="string" then fn=P.attr(o.self,fn) end
          P.call(fn,{o[l],o[r]},{{"msg",H.optional(o.msg,N)}})
          return
        end
      end
      if name=="SetEqual" then
        local first,second=o[l],o[r]
        if H.get(first,"difference")==N or H.get(second,"difference")==N then return "Expected two sets" end
        local lines={}
        for i,set in ipairs({H.method(first,"difference",second),H.method(second,"difference",first)}) do
          if P.truth(set) then
            lines[#lines+1]=i==1 and "Items in the first set but not the second:" or "Items in the second set but not the first:"
            for v in P.iter(set) do lines[#lines+1]=P.repr(v) end
          end
        end
        if #lines>0 then return table.concat(lines,"\n") end
        return
      end
      return equality(o,o[l],o[r],kind)
    end)
  end
  T.assertSequenceEqual=m(function(a,k)
    local o=bind_named(a,k,"self seq1 seq2 msg seq_type",3)
    local kind=o.seq_type
    if kind==N then kind=nil end
    for i,seq in ipairs({o.seq1,o.seq2}) do
      local ok,err=pcall(H.call,B.len,seq)
      if not ok then
        if not P.matches(err,B.TypeError) then error(err,0) end
        local which=i==1 and "First" or "Second"
        local reason=which.." sequence has no length.    Non-sequence?"
        fail(o.self,equality(o,o.seq1,o.seq2,kind,true,reason),o.msg)
      end
    end
    local text=equality(o,o.seq1,o.seq2,kind,true)
    if text and (kind or not P.truth(P.eq(H.call(B.list,o.seq1),H.call(B.list,o.seq2)))) then fail(o.self,text,o.msg) end
    return N
  end)
  local ctx=H.class("_AssertContext",{})
  local function enter(s)
    if s.warn then
      local w=P.import_module("warnings",0)
      s.capture=P.call(P.attr(w,"catch_warnings"),{},{{"record",true}})
      s.log=H.method(s.capture,"__enter__")
      local function filter(cls)
        if P.kind(cls)=="tuple" then
          for item in P.iter(cls) do filter(item) end
        else H.method(w,"simplefilter","always",cls) end
      end
      filter(s.expected)
    end
    return s
  end
  ctx.namespace.__enter__=m(function(a) return enter(a[1]) end)
  local function finish(s,err)
    local function matches(e)
      return not s.regex or H.method(s.regex,"search",P.show(e))~=N
    end
    local first
    if s.warn then
      H.method(s.capture,"__exit__",N,N,N)
      if err~=N then return false end
      for item in P.iter(s.log) do
        local e=P.attr(item,"message")
        if P.matches(e,s.expected) then
          first=first or e
          if s.negative then fail(s.test,P.attr(P.typeof(e),"__name__").." triggered",s.msg) end
          if matches(e) then
            s.attrs.warning,s.attrs.filename,s.attrs.lineno=e,P.attr(item,"filename"),P.attr(item,"lineno")
            return false
          end
        end
      end
      if s.negative then return false end
    elseif err~=N then
      if not P.is_exception(err) or not P.matches(err,s.expected) then return false end
      if matches(err) then
        s.attrs.exception=err
        return true
      end
      first=err
    end
    if first then fail(s.test,'"'..P.attr(s.regex,"pattern")..'" does not match "'..P.show(first)..'"',s.msg) end
    local name=H.get(s.expected,"__name__")
    fail(s.test,(name==N and P.repr(s.expected) or name).." not "..(s.warn and "triggered" or "raised")..(s.by or ""),s.msg)
  end
  ctx.namespace.__exit__=m(function(a) return finish(a[1],a[3]) end)
  T._assertNotWarns=m(function(a,k)
    local s=P.call(T.assertWarns,a,k)
    s.negative=true
    return s
  end)
  for _,warn in ipairs({false,true}) do
    for _,regex in ipairs({false,true}) do
      T["assert"..(warn and "Warns" or "Raises")..(regex and "Regex" or "")]=m(function(a,k)
        local pos=regex and 4 or 3
        local extra={}
        local key=warn and "expected_warning" or "expected_exception"
        for _,pair in ipairs(k) do
          local i=pair[1]==key and 2 or regex and pair[1]=="expected_regex" and 3
          if i then
            if a[i]~=nil then P.bad_keyword(pair[1],true) end
            a[i]=pair[2]
          else table.insert(extra,pair) end
        end
        k=extra
        local expected=a[2]
        local function validate(cls)
          if P.kind(cls)=="tuple" then
            for c in P.iter(cls) do validate(c) end
          elseif not H.call(B.issubclass,cls,warn and B.Warning or B.BaseException) then
            P.fail("TypeError",
              (warn and "assertWarns" or "assertRaises")..(regex and "Regex" or "").."() arg 1 must be "..(warn and "a warning type or tuple of warning types" or "an exception type or tuple of exception types"))
          end
        end
        if expected==nil or regex and a[3]==nil then
          P.missing_arguments(a,{"self",key,"expected_regex"},regex and 3 or 2)
        end
        validate(expected)
        local s=P.instance(ctx)
        s.test,s.warn,s.expected=a[1],warn,expected
        if regex and a[3]~=N then s.regex=H.method(P.import_module("re",0),"compile",a[3]) end
        if #a<pos then
          s.msg=bind_named({},k,"msg",0).msg
          return s
        end
        local fn=a[pos]
        local name=H.get(fn,"__name__")
        s.by=" by "..(type(name)=="string" and name or P.show(fn))
        enter(s)
        local ok,err=P.pcall(P.call,fn,{table.unpack(a,pos+1)},k)
        if ok then err=N end
        if not finish(s,err) and not ok then error(err,0) end
        return N
      end)
    end
  end
end
