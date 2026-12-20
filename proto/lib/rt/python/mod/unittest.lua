-- SPDX-License-Identifier: MIT
-- Test cases, suites and results for unittest discovery and execution.
local helpers = R.need("python/mod/native-helpers")
local checkPositional = helpers.checkPositional
local raiseConstructed = helpers.raiseConstructed
local M = {package = true}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local bindOptions=R.need("python/testargs")(P)
  local B,N,nativeMethod=P.builtins,P.none,P.native_method
  local sys=P.import_module("sys",0)
  local call,method=H.call,H.method
  local function attr(obj,name,default)
    return call(B.getattr,obj,name,default)
  end
  local caseMethods,baseSuiteMethods,loaderMethods,resultMethods,runnerMethods={},{},{},{},{}
  caseMethods.__module__="unittest.case"
  G.TestCase=H.class("TestCase",caseMethods)
  G.BaseTestSuite=H.class("BaseTestSuite",baseSuiteMethods)
  local suiteMethods={}
  G.TestSuite=P.class("TestSuite",{G.BaseTestSuite},suiteMethods)
  G.TestLoader=H.class("TestLoader",loaderMethods)
  G.TestResult=H.class("TestResult",resultMethods)
  G.TextTestResult=P.class("TextTestResult",{G.TestResult},{})
  G.TextTestResult.has_dict=true
  G.TextTestRunner=H.class("TextTestRunner",runnerMethods)
  G.SkipTest=P.class("SkipTest",{B.Exception},{})
  R.need("python/assertions")(P,caseMethods)
  local function noop() return N end
  for _,key in ipairs({"setUp","tearDown"}) do caseMethods[key]=nativeMethod(noop) end
  for _,key in ipairs({"setUpClass","tearDownClass"}) do caseMethods[key]=call(B.classmethod,P.native(noop)) end
  local function full(cls) return P.attr(cls,"__module__").."."..cls.qualname end
  local function name(t) return P.attr(t,"_testMethodName") end
  local function identity(t)
    local f=t.functions
    if not f then return P.tuple({t.cls,name(t)}) end
    return P.tuple({t.cls,f.testFunc,H.optional(f.setUp,N),H.optional(f.tearDown,N),H.optional(f.description,N)})
  end
  caseMethods.__eq__=nativeMethod(function(a)
    if P.typeof(a[2])~=a[1].cls then return P.notimpl end
    return P.eq(identity(a[1]),identity(a[2]))
  end)
  caseMethods.__hash__=nativeMethod(function(a) return call(B.hash,identity(a[1])) end)
  baseSuiteMethods.__eq__=nativeMethod(function(a)
    if P.typeof(a[2])~=a[1].cls then return P.notimpl end
    return P.eq(call(B.list,a[1]),call(B.list,a[2]))
  end)
  baseSuiteMethods.__hash__=N
  caseMethods.__init__=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self methodName",1)
    local t,key=a[1],H.optional(o.methodName,"runTest")
    if type(key)~="string" then P.fail("TypeError") end
    if key~="runTest" and not call(B.hasattr,t,key) then P.fail("ValueError","no such test method: "..key) end
    t.attrs._subtest=N
    t.attrs._testMethodName=key
    t.attrs._cleanups=P.list({})
    return N
  end)
  caseMethods.id=nativeMethod(function(a) return full(a[1].cls).."."..name(a[1]) end)
  caseMethods.__str__=nativeMethod(function(a) return name(a[1]).." ("..method(a[1],"id")..")" end)
  caseMethods.__repr__=nativeMethod(function(a) return "<"..full(a[1].cls).." testMethod="..name(a[1])..">" end)
  caseMethods.shortDescription=nativeMethod(function(a)
    local doc=H.get(H.get(a[1],name(a[1])),"__doc__")
    if type(doc)=="string" and doc~="" then return H.method(doc:match("^[^\n]*"),"strip") end
    return N
  end)
  caseMethods.countTestCases=nativeMethod(function() return 1 end)
  caseMethods.skipTest=nativeMethod(function(a,k) raiseConstructed(P,H,G.SkipTest,bindOptions(a,k,"self reason",2).reason) end)
  local finish,pop,prepare=R.need("python/mod/unittest/context").install(P,G,H,bindOptions,caseMethods)
  local function invoke(t,f,...)
    return finish(t,f(...))
  end
  local function decorator(active,reason)
    return P.native(function(a,k)
      local f=bindOptions(a,k,"test",1).test
      if active then
        P.setattr(f,"__unittest_skip__",true)
        P.setattr(f,"__unittest_skip_why__",reason)
      end
      return f
    end)
  end
  G.skip=P.native(function(a,k) return decorator(true,bindOptions(a,k,"reason",1).reason) end)
  for _,key in ipairs({"skipIf","skipUnless"}) do
    G[key]=P.native(function(a,k)
      local o=bindOptions(a,k,"condition reason",2)
      return decorator(P.truth(o.condition)==(key=="skipIf"),o.reason)
    end)
  end
  G.expectedFailure=P.native(function(a,k)
    local f=bindOptions(a,k,"test",1).test
    P.setattr(f,"__unittest_expecting_failure__",true)
    return f
  end)
  local categories={"errors","failures","skipped","expectedFailures","unexpectedSuccesses"}
  local labels={errors={"E","ERROR"},failures={"F","FAIL"},skipped={"s","skipped"},
    expectedFailures={"x","expected failure"},unexpectedSuccesses={"u","unexpected success"},success={".","ok"}}
  resultMethods.__init__=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self stream descriptions verbosity",1)
    local r=a[1]
    for _,key in ipairs(categories) do r.attrs[key]=P.list({}) end
    r.attrs.testsRun,r.attrs.shouldStop,r.attrs.failfast=0,false,false
    P.write_attribute(r,"buffer",false)
    P.write_attribute(r,"tb_locals",false)
    for _,key in ipairs({"stdout","stderr"}) do
      P.write_attribute(r,"_original_"..key,P.get(P.sys,key))
    end
    r.attrs._stdout_buffer,r.attrs._stderr_buffer=N,N
    r.stream,r.verbose,r.desc=o.stream,H.optional(o.verbosity,0),H.enabled(o.descriptions)
    return N
  end)
  local channels={"stdout","stderr"}
  local function capture(r)
    local x=r.attrs
    if not P.truth(attr(r,"buffer",false)) then return end
    local io=P.import_module("io",0)
    for _,key in ipairs(channels) do
      local stream=method(io,"StringIO")
      x["_"..key.."_buffer"]=stream
      P.set(P.sys,key,stream)
    end
    r.capturing=true
  end
  local function output(x,key)
    local data=method(x["_"..key.."_buffer"],"getvalue")
    if data=="" then return "" end
    if data:sub(-1)~="\n" then data=data.."\n" end
    return (key=="stdout" and "\nStdout:\n" or "\nStderr:\n")..data
  end
  local function restore(r)
    if not r.capturing then return end
    r.capturing=nil
    local x=r.attrs
    for _,key in ipairs(channels) do P.set(P.sys,key,P.attr(r,"_original_"..key)) end
    local mirror=x._mirrorOutput
    x._mirrorOutput=false
    for _,key in ipairs(channels) do
      local stream=x["_"..key.."_buffer"]
      local text=mirror and output(x,key) or ""
      method(stream,"seek",0)
      method(stream,"truncate",0)
      if text~="" then method(P.attr(r,"_original_"..key),"write",text) end
    end
  end
  local function captureFixture(r)
    capture(r)
    if r.capturing then return setmetatable({}, {__close=function() restore(r) end}) end
  end
  local function count(r,key) return #r.attrs[key].data end
  resultMethods.wasSuccessful=nativeMethod(function(a)
    local r=a[1]
    return count(r,"failures")+count(r,"errors")+count(r,"unexpectedSuccesses")==0
  end)
  resultMethods.stop=nativeMethod(function(a)
    a[1].attrs.shouldStop=true
    return N
  end)
  local function write(r,line)
    if r.stream then method(r.stream,"write",line) end
  end
  local function description(r,t)
    if type(t)=="string" then return t end
    local doc=r.desc and method(t,"shortDescription") or N
    return P.show(t)..(doc==N and "" or "\n"..doc)
  end
  G.TextTestResult.namespace.getDescription=nativeMethod(function(a) return description(a[1],a[2]) end)
  local sub=H.class("_SubTest",{})
  local function record(r,key,t,detail,extra)
    if r.verbose==nil then P.fail("AttributeError","uninitialized test result") end
    local x=r.attrs
    if key~="success" then
      if key~="skipped" and key~="expectedFailures" and P.truth(x.failfast) then x.shouldStop=true end
      local item=t
      if key~="unexpectedSuccesses" then
        if key~="skipped" then
          local tb=detail.trace or N
          if not P.isinstance(t,sub) and tb~=N and tb.frame==P.current_frame() then tb=tb.next end
          local lines=method(P.import_module("traceback",0),"format_exception",detail.cls,detail,tb)
          detail=table.concat(H.array(lines))
          if r.capturing then
            detail=detail..output(x,"stdout")..output(x,"stderr")
            if key~="expectedFailures" then x._mirrorOutput=true end
          end
        end
        item=P.tuple({t,detail})
      end
      method(x[key],"append",item)
    end
    if r.verbose>1 then
      if extra or r.newline then
        if not r.newline then write(r,"\n") end
        write(r,(P.isinstance(t,sub) and "  " or "")..description(r,t).." ... ")
      end
      write(r,labels[key][2]..(key=="skipped" and " "..P.repr(detail) or "").."\n")
      r.newline=true
    elseif r.verbose==1 then write(r,labels[key][1]) end
    if r.verbose>0 and r.stream then method(r.stream,"flush") end
  end
  local callbacks={skipped="addSkip",expectedFailures="addExpectedFailure",unexpectedSuccesses="addUnexpectedSuccess",
    success="addSuccess",errors="addError",failures="addFailure"}
  local holder=H.class("_ErrorHolder",{
    __str__=nativeMethod(function(a) return a[1].attrs.description end),
    shortDescription=nativeMethod(noop),
    countTestCases=nativeMethod(function() return 0 end),
  })
  holder.namespace.id=holder.namespace.__str__
  local function report(r,key,t,detail,extra)
    if type(t)=="string" then
      local item=P.instance(holder)
      item.attrs.description=t
      t=item
    end
    if extra and P.isinstance(r,G.TestResult) then return record(r,key,t,detail,true) end
    if detail and key~="skipped" then detail=P.tuple({detail.cls,detail,detail.trace or N}) end
    method(r,callbacks[key],t,detail)
  end
  for key,callback in pairs(callbacks) do
    resultMethods[callback]=nativeMethod(function(a,k)
      local n=(key=="success" or key=="unexpectedSuccesses") and 2 or 3
      checkPositional(P, a, k, n)
      local detail=a[3]
      if n==3 and key~="skipped" then
        detail=P.get(detail,1)
        if not P.is_exception(detail) then P.fail("TypeError") end
      end
      record(a[1],key,a[2],detail)
      return N
    end)
  end
  resultMethods.startTest=nativeMethod(function(a,k)
    local r=bindOptions(a,k,"self test",2).self
    capture(r)
    r.attrs.testsRun=P.bin("Add",P.attr(r,"testsRun"),1)
    return N
  end)
  resultMethods.stopTest=nativeMethod(function(a,k)
    restore(bindOptions(a,k,"self test",2).self)
    return N
  end)
  resultMethods.startTestRun,resultMethods.stopTestRun=nativeMethod(noop),nativeMethod(noop)
  local function classify(t,e)
    if not P.is_exception(e) or P.matches(e,B.KeyboardInterrupt) then error(e,0) end
    if P.matches(e,G.SkipTest) then return "skipped",P.show(e) end
    if P.matches(e,P.attr(t,"failureException")) then return "failures",e end
    return "errors",e
  end
  R.need("python/unittest_subtests")(P,caseMethods,sub,classify,report)
  local function attempt(t,f,...)
    local ok,e=pcall(invoke,t,f,...)
    if ok then return true end
    if not t.result then error(e,0) end
    local key,detail=classify(t,e)
    if t.expecting and key~="skipped" then t.expected=e
    else
      t.failed=true
      report(t.result,key,t,detail)
    end
    return false
  end
  caseMethods.doCleanups=nativeMethod(function(a)
    local t=a[1]
    local q=P.attr(t,"_cleanups")
    while P.truth(q) do attempt(t,pop,q) end
    return not t.failed
  end)
  local function flag(x,key) return P.truth(attr(x,"__unittest_"..key.."__",false)) end
  caseMethods.defaultTestResult=nativeMethod(function() return call(G.TestResult) end)
  caseMethods.run=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self result",1)
    local t,r=a[1],o.result
    local own=r==nil or r==N
    if own then
      r=method(t,"defaultTestResult")
      local start=H.get(r,"startTestRun")
      if start~=N then call(start) end
    end
    local f=P.attr(t.cls,name(t))
    method(r,"startTest",t)
    local finish <close> = setmetatable({}, {__close=function()
      t.result=nil
      method(r,"stopTest",t)
      if own then
        local stop=H.get(r,"stopTestRun")
        if stop~=N then call(stop) end
      end
    end})
    if r.verbose and r.verbose>1 then
      write(r,description(r,t).." ... ")
      r.newline=false
    end
    local skip=flag(t.cls,"skip") and t.cls or flag(f,"skip") and f
    if skip then
      report(r,"skipped",t,P.attr(skip,"__unittest_skip_why__"))
      return r
    end
    t.result,t.failed,t.expected=r,false,nil
    local expected=flag(t.cls,"expecting_failure") or flag(f,"expecting_failure")
    prepare(t)
    if attempt(t,method,t,"setUp") and (not t.asyncLoop or attempt(t,method,t,"asyncSetUp")) then
      t.expecting=expected
      attempt(t,method,t,name(t))
      t.expecting=false
      if t.asyncLoop then attempt(t,method,t,"asyncTearDown") end
      attempt(t,method,t,"tearDown")
    end
    method(t,"doCleanups")
    if t.asyncLoop then method(t.asyncLoop,"close") end
    if not t.failed then
      report(r,expected and (t.expected and "expectedFailures" or "unexpectedSuccesses") or "success",t,t.expected)
    end
    return r
  end)
  caseMethods.__call__=nativeMethod(function(a,k) return P.call(P.attr(a[1],"run"),{table.unpack(a,2)},k) end)
  baseSuiteMethods.__init__=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self tests",1)
    o.self.attrs._tests=P.list({})
    if o.tests~=nil then method(o.self,"addTests",o.tests) end
    return N
  end)
  baseSuiteMethods.addTest=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self test",2)
    if not call(B.callable,o.test) or P.kind(o.test)=="class" then P.fail("TypeError") end
    return method(o.self.attrs._tests,"append",o.test)
  end)
  baseSuiteMethods.addTests=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self tests",2)
    local tests=H.array(o.tests)
    for _,t in ipairs(tests) do
      if not call(B.callable,t) or P.kind(t)=="class" then P.fail("TypeError") end
    end
    for _,t in ipairs(tests) do method(o.self,"addTest",t) end
    return N
  end)
  baseSuiteMethods.__iter__=nativeMethod(function(a) return call(B.iter,a[1].attrs._tests) end)
  baseSuiteMethods.countTestCases=nativeMethod(function(a)
    local n=0
    for t in P.iter(a[1]) do n=n+method(t,"countTestCases") end
    return n
  end)
  local function fixture(r,cls,key)
    if flag(cls,"skip") then return true end
    local streams <close> = captureFixture(r)
    local ok,e=pcall(method,cls,key)
    if not ok then
      if not P.is_exception(e) or P.matches(e,B.KeyboardInterrupt) then error(e,0) end
      local skip=P.matches(e,G.SkipTest)
      report(r,skip and "skipped" or "errors",key.." ("..full(cls)..")",skip and P.show(e) or e,true)
    end
    if key=="tearDownClass" or not ok then
      method(cls,"doClassCleanups")
      for info in P.iter(P.attr(cls,"tearDown_exceptions")) do
        report(r,"errors",key.." ("..full(cls)..")",info.data[2],true)
      end
    end
    return ok
  end
  baseSuiteMethods.debug=nativeMethod(function(a)
    for t in P.iter(a[1]) do method(t,"debug") end
    return N
  end)
  baseSuiteMethods.run=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self result",2)
    for t in P.iter(a[1]) do
      if P.truth(P.attr(o.result,"shouldStop")) then break end
      call(t,o.result)
    end
    return o.result
  end)
  suiteMethods.run=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self result debug",2)
    local r,last,ready=o.result
    local debug=o.debug~=nil and P.truth(o.debug)
    local current,active
    local function module_fixture(key,cleanup)
      local mod=P.lookup(P.modules,current)
      local fn=mod and H.get(mod,key)
      if cleanup then fn=G.doModuleCleanups end
      if not fn or fn==N then return true end
      local ok,e=pcall(call,fn)
      if ok then return true end
      if not P.is_exception(e) or P.matches(e,B.KeyboardInterrupt) then error(e,0) end
      local skip=P.matches(e,G.SkipTest)
      report(r,skip and "skipped" or "errors",key.." ("..current..")",skip and P.show(e) or e,true)
      return false
    end
    local function leave()
      if last and ready then fixture(r,last,"tearDownClass") end
      if active then
        local streams <close> = captureFixture(r)
        module_fixture("tearDownModule")
        module_fixture("tearDownModule",true)
      end
    end
    local function run(s)
      for t in P.iter(s) do
        if P.truth(r.attrs.shouldStop) then break end
        if P.isinstance(t,G.TestSuite) then run(t)
        else
          if last~=t.cls then
            local name=P.attr(t.cls,"__module__")
            if name~=current then
              leave()
              current=name
              local streams <close> = captureFixture(r)
              active=module_fixture("setUpModule")
              if not active then module_fixture("setUpModule",true) end
            elseif last and ready then fixture(r,last,"tearDownClass") end
            last=t.cls
            ready=active and fixture(r,last,"setUpClass")
          end
          if ready then
            if debug then method(t,"debug") else call(t,r) end
          end
        end
      end
    end
    run(a[1])
    leave()
    return r
  end)
  baseSuiteMethods.__call__=caseMethods.__call__
  caseMethods.debug=nativeMethod(function(a)
    local t=a[1]
    prepare(t)
    method(t,"setUp")
    if t.asyncLoop then invoke(t,method,t,"asyncSetUp") end
    invoke(t,method,t,name(t))
    if t.asyncLoop then invoke(t,method,t,"asyncTearDown") end
    method(t,"tearDown")
    method(t,"doCleanups")
    if t.asyncLoop then method(t.asyncLoop,"close") end
    return N
  end)
  R.need("python/mod/unittest/functions").install(P,G,H,bindOptions,caseMethods)
  R.need("python/mod/unittest-loader").install(P,G,H,bindOptions,loaderMethods,full)
  G.loader=P.import_module("unittest.loader",0)
  G.runner=P.import_module("unittest.runner",0)
  R.need("python/mod/unittest-runner").install(P,G,H,bindOptions,runnerMethods,{
    sys=sys, write=write, description=description, labels=labels, count=count,
  })

end
return M
