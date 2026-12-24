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
  baseSuiteMethods.__module__="unittest.suite"
  baseSuiteMethods.__dict__=call(B.property,P.native(function(a) return P.attribute_dict(a[1]) end))
  caseMethods.__dict__,runnerMethods.__dict__=baseSuiteMethods.__dict__,baseSuiteMethods.__dict__
  G.BaseTestSuite=H.class("BaseTestSuite",baseSuiteMethods)
  local suiteMethods={__module__="unittest.suite"}
  G.TestSuite=P.class("TestSuite",{G.BaseTestSuite},suiteMethods)
  G.BaseTestSuite.has_dict=true
  G.TestSuite.has_dict=true
  G.TestLoader=H.class("TestLoader",loaderMethods)
  runnerMethods.__module__="unittest.runner"
  resultMethods.__module__="unittest.result"
  G.TestResult=H.class("TestResult",resultMethods)
  G.TextTestResult=P.class("TextTestResult",{G.TestResult},{__module__="unittest.runner"})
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
    if type(key)~="string" then
      P.fail("TypeError", "attribute name must be string, not '"..P.type_name(key).."'")
    end
    if key~="runTest" and not call(B.hasattr,t,key) then P.fail("ValueError","no such test method: "..key) end
    t.attrs._subtest=N
    P.write_attribute(t,"_testMethodName",key)
    P.write_attribute(t,"_cleanups",P.list({}))
    return N
  end)
  caseMethods.id=nativeMethod(function(a) return full(a[1].cls).."."..name(a[1]) end)
  caseMethods.__str__=nativeMethod(function(a) return name(a[1]).." ("..method(a[1],"id")..")" end)
  caseMethods.__repr__=nativeMethod(function(a) return "<"..full(a[1].cls).." testMethod="..name(a[1])..">" end)
  caseMethods.shortDescription=nativeMethod(function(a)
    local doc=H.get(H.get(a[1],name(a[1])),"__doc__")
    if type(doc)=="string" and doc~="" then return H.method(doc,"strip"):match("^[^\n]*") end
    return N
  end)
  caseMethods.countTestCases=nativeMethod(function() return 1 end)
  caseMethods.skipTest=nativeMethod(function(a,k) raiseConstructed(P,H,G.SkipTest,bindOptions(a,k,"self reason",2).reason) end)
  local finish,pop,prepare,unprepare=R.need("python/mod/unittest/context").install(P,G,H,bindOptions,caseMethods)
  local function invoke(t,f,...)
    return finish(t,f(...))
  end
  local function runTestMethod(t)
    local result=invoke(t,method,t,name(t))
    if result~=N then
      local text="It is deprecated to return a value that is not None from a test case ("..method(t,"id")..")"
      method(P.import_module("warnings",0),"warn",text,B.DeprecationWarning)
    end
    return N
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
  G.skip=P.native(function(a,k)
    local reason=bindOptions(a,k,"reason",1).reason
    if call(B.callable,reason) and type(P.payload(reason))~="string" then return call(decorator(true,""),reason) end
    return decorator(true,reason)
  end)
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
    local o=bindOptions(a,k,"self stream descriptions verbosity durations",1,4)
    local r=a[1]
    for _,key in ipairs(categories) do P.write_attribute(r,key,P.list({})) end
    P.write_attribute(r,"testsRun",0)
    P.write_attribute(r,"_testRunEntered",false)
    P.write_attribute(r,"collectedDurations",P.list({}))
    if P.isinstance(r,G.TextTestResult) then P.write_attribute(r,"durations",H.optional(o.durations,N)) end
    P.write_attribute(r,"shouldStop",false)
    P.write_attribute(r,"failfast",false)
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
  local function count(r,key)
    local items=H.get(r,key)
    if items==N then return 0 end
    return P.length(items)
  end
  resultMethods.wasSuccessful=nativeMethod(function(a)
    local r=a[1]
    return count(r,"failures")+count(r,"errors")+count(r,"unexpectedSuccesses")==0
  end)
  resultMethods.stop=nativeMethod(function(a)
    P.setattr(a[1],"shouldStop",true)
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
  local sub=P.class("_SubTest",{G.TestCase},{__module__="unittest.case"})
  resultMethods._is_relevant_tb_level=nativeMethod(function(a)
    local frame=P.attr(a[2],"tb_frame")
    return P.contains(P.attr(frame,"f_globals"),"__unittest")
  end)
  resultMethods._exc_info_to_string=nativeMethod(function(a)
    local r,info,t=a[1],a[2],a[3]
    local cls,err,tb=P.get(info,0),P.get(info,1),P.get(info,2)
    if not P.isinstance(t,sub) and tb~=N and tb.frame==P.current_frame() then tb=tb.next end
    local traceback=P.attr(G.result,"traceback")
    local formatter=H.get(traceback,"TracebackException")
    local lines
    if formatter~=N then
      local options={{"capture_locals",P.attr(r,"tb_locals")}}
      lines=method(P.call(formatter,{cls,err,tb},options),"format")
    else lines=method(traceback,"format_exception",cls,err,tb) end
    local text=table.concat(H.array(lines))
    if r.capturing then text=text..output(r.attrs,"stdout")..output(r.attrs,"stderr") end
    return text
  end)
  local function record(r,key,t,detail,extra)
    local verbose=r.verbose or 0
    local x=r.attrs
    if key~="success" then
      if key~="skipped" and key~="expectedFailures" and P.truth(attr(r,"failfast",false)) then method(r,"stop") end
      local item=t
      if key~="unexpectedSuccesses" then
        if key~="skipped" then
          if P.is_exception(detail) then detail=P.tuple({detail.cls,detail,detail.trace or N}) end
          detail=method(r,"_exc_info_to_string",detail,t)
          if r.capturing and key~="expectedFailures" then x._mirrorOutput=true end
        end
        item=P.tuple({t,detail})
      end
      method(P.attr(r,key),"append",item)
    end
    if verbose>1 then
      if extra or r.newline then
        if not r.newline then write(r,"\n") end
        write(r,(P.isinstance(t,sub) and "  " or "")..description(r,t).." ... ")
      end
      write(r,labels[key][2]..(key=="skipped" and " "..P.repr(detail) or "").."\n")
      r.newline=true
    elseif verbose==1 then write(r,labels[key][1]) end
    if verbose>0 and r.stream then method(r.stream,"flush") end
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
    local callback=callbacks[key]
    if (key=="skipped" or key=="expectedFailures" or key=="unexpectedSuccesses") and H.get(r,callback)==N then
      local failure=key=="unexpectedSuccesses"
      local fallback=failure and "addFailure" or "addSuccess"
      method(P.import_module("warnings",0),"warn","TestResult has no "..callback.." method, using "..fallback,B.RuntimeWarning)
      if not failure then return method(r,fallback,t) end
      local exc=call(B.AssertionError,"Unexpected success")
      return method(r,fallback,t,P.tuple({B.AssertionError,exc,N}))
    end
    method(r,callback,t,detail)
  end
  for key,callback in pairs(callbacks) do
    resultMethods[callback]=nativeMethod(function(a,k)
      local n=(key=="success" or key=="unexpectedSuccesses") and 2 or 3
      checkPositional(P, a, k, n)
      local detail=a[3]
      record(a[1],key,a[2],detail,P.isinstance(a[2],sub))
      return N
    end)
  end
  resultMethods.addDuration=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self test elapsed",3)
    local times=H.get(o.self,"collectedDurations")
    if times~=N then method(times,"append",P.tuple({P.show(o.test),o.elapsed})) end
    return N
  end)
  resultMethods.startTest=nativeMethod(function(a,k)
    local r=bindOptions(a,k,"self test",2).self
    capture(r)
    P.setattr(r,"testsRun",P.bin("Add",P.attr(r,"testsRun"),1))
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
  resultMethods.addSubTest=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self test subtest err",4)
    if o.err~=N then
      local e=P.get(o.err,1)
      local key,detail=classify(o.test,e)
      record(o.self,key,o.subtest,detail,true)
    end
    return N
  end)
  local stopSubtests=P.class("_ShouldStop",{B.Exception},{})
  R.need("python/unittest_subtests")(P,caseMethods,sub,classify,stopSubtests)
  local function attempt(t,f,...)
    local ok,e=P.pcall(invoke,t,f,...)
    if ok then return true end
    if not t.result then error(e,0) end
    if P.is_exception(e) and P.matches(e,stopSubtests) then return false end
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
    if t.result then
      while P.truth(q) do attempt(t,pop,q) end
      return not t.failed
    end
    local outcome=H.get(t,"_outcome")
    local result=H.get(outcome,"result")
    local success=true
    while P.truth(q) do
      local ok,e=P.pcall(invoke,t,pop,q)
      if not ok then
        local key,detail=classify(t,e)
        success=false
        if outcome~=N then P.setattr(outcome,"success",false) end
        if result~=N then report(result,key,t,detail) end
      end
    end
    return success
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
      if start~=N then call(start)
      else method(P.import_module("warnings",0),"warn","TestResult has no startTestRun method",B.RuntimeWarning) end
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
    local clock=P.attr(P.import_module("time",0),"perf_counter")
    local start=call(clock)
    t.result,t.failed,t.expected=r,false,nil
    local expected=flag(t.cls,"expecting_failure") or flag(f,"expecting_failure")
    prepare(t)
    if attempt(t,method,t,"setUp") and (not t.asyncLoop or attempt(t,method,t,"asyncSetUp")) then
      t.expecting=expected
      attempt(t,runTestMethod,t)
      t.expecting=false
      if t.asyncLoop then attempt(t,method,t,"asyncTearDown") end
      attempt(t,method,t,"tearDown")
    end
    method(t,"doCleanups")
    unprepare(t)
    local duration=H.get(r,"addDuration")
    if duration~=N then call(duration,t,call(clock)-start) end
    if not t.failed then
      report(r,expected and (t.expected and "expectedFailures" or "unexpectedSuccesses") or "success",t,t.expected)
    end
    return r
  end)
  caseMethods.__call__=nativeMethod(function(a,k) return P.call(P.attr(a[1],"run"),{table.unpack(a,2)},k) end)
  baseSuiteMethods._cleanup=true
  baseSuiteMethods.__init__=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self tests",1)
    P.write_attribute(o.self,"_tests",P.list({}))
    P.write_attribute(o.self,"_removed_tests",0)
    if o.tests~=nil then method(o.self,"addTests",o.tests) end
    return N
  end)
  baseSuiteMethods.addTest=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self test",2)
    if not call(B.callable,o.test) or P.kind(o.test)=="class" then
      P.fail("TypeError",
        not call(B.callable,o.test) and P.repr(o.test).." is not callable" or "TestCases and TestSuites must be instantiated before passing them to addTest()")
    end
    return method(P.attr(o.self,"_tests"),"append",o.test)
  end)
  baseSuiteMethods.addTests=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self tests",2)
    local tests=H.array(o.tests)
    for _,t in ipairs(tests) do
      if not call(B.callable,t) or P.kind(t)=="class" then
        P.fail("TypeError",
          not call(B.callable,t) and P.repr(t).." is not callable" or "TestCases and TestSuites must be instantiated before passing them to addTest()")
      end
    end
    for _,t in ipairs(tests) do method(o.self,"addTest",t) end
    return N
  end)
  baseSuiteMethods.__iter__=nativeMethod(function(a) return call(B.iter,P.attr(a[1],"_tests")) end)
  baseSuiteMethods.countTestCases=nativeMethod(function(a)
    local n=P.attr(a[1],"_removed_tests")
    for t in P.iter(a[1]) do
      if t~=N then n=n+method(t,"countTestCases") end
    end
    return n
  end)
  baseSuiteMethods._removeTestAtIndex=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self index",2)
    local tests=P.attr(o.self,"_tests")
    local ok,t=pcall(P.get,tests,o.index)
    if not ok then
      if P.matches(t,B.TypeError) then return N end
      error(t,0)
    end
    local count=H.get(t,"countTestCases")
    if count and count~=N then
      P.write_attribute(o.self,"_removed_tests",P.attr(o.self,"_removed_tests")+call(count))
    end
    P.set(tests,o.index,N)
    return N
  end)
  local function release(s,index)
    if P.truth(P.attr(s,"_cleanup")) then method(s,"_removeTestAtIndex",index) end
    return index+1
  end
  local function fixture(r,cls,key,debug)
    if flag(cls,"skip") then return true end
    local streams <close> = captureFixture(r)
    local ok,e=pcall(method,cls,key)
    if not ok then
      if debug or not P.is_exception(e) or P.matches(e,B.KeyboardInterrupt) then error(e,0) end
      local skip=P.matches(e,G.SkipTest)
      report(r,skip and "skipped" or "errors",key.." ("..full(cls)..")",skip and P.show(e) or e,true)
    end
    if key=="tearDownClass" or not ok then
      method(cls,"doClassCleanups")
      for info in P.iter(P.attr(cls,"tearDown_exceptions")) do
        if debug then P.raise(info.data[2]) end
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
    local index=0
    for t in P.iter(a[1]) do
      if P.truth(P.attr(o.result,"shouldStop")) then break end
      call(t,o.result)
      index=release(o.self,index)
    end
    return o.result
  end)
  suiteMethods.run=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self result debug",2)
    local r,last,ready=o.result
    if r.run_suite then
      r.run_suite(a[1])
      return r
    end
    local debug=o.debug~=nil and P.truth(o.debug)
    local current,active
    local function module_fixture(key,cleanup)
      local mod=P.lookup(P.modules,current)
      local fn=mod and H.get(mod,key)
      if cleanup then fn=G.doModuleCleanups end
      if not fn or fn==N then return true end
      local ok,e=P.pcall(call,fn)
      if ok then return true end
      if debug or not P.is_exception(e) or P.matches(e,B.KeyboardInterrupt) then error(e,0) end
      local skip=P.matches(e,G.SkipTest)
      report(r,skip and "skipped" or "errors",key.." ("..current..")",skip and P.show(e) or e,true)
      return false
    end
    local function leave()
      if last and ready then fixture(r,last,"tearDownClass",debug) end
      if active then
        local streams <close> = captureFixture(r)
        module_fixture("tearDownModule")
        module_fixture("tearDownModule",true)
      end
    end
    local function run(s)
      local index=0
      for t in P.iter(s) do
        if P.truth(P.attr(r,"shouldStop")) then break end
        if P.isinstance(t,G.TestSuite) then
          if debug then run(t) else call(t,r) end
        else
          if last~=t.cls then
            local name=P.attr(t.cls,"__module__")
            if name~=current then
              leave()
              current=name
              local streams <close> = captureFixture(r)
              active=module_fixture("setUpModule")
              if not active then module_fixture("setUpModule",true) end
            elseif last and ready then fixture(r,last,"tearDownClass",debug) end
            last=t.cls
            ready=active and fixture(r,last,"setUpClass",debug)
          end
          if ready then
            if debug then method(t,"debug") else call(t,r) end
          end
        end
        index=release(s,index)
      end
    end
    r.run_suite=run
    P.setattr(r,"_testRunEntered",true)
    local guard <close> = setmetatable({},{__close=function()
      r.run_suite=nil
      P.setattr(r,"_testRunEntered",false)
    end})
    run(a[1])
    leave()
    return r
  end)
  suiteMethods.debug=nativeMethod(function(a,k)
    local self=bindOptions(a,k,"self",1).self
    method(self,"run",call(G.TestResult),true)
    return N
  end)
  baseSuiteMethods.__call__=caseMethods.__call__
  caseMethods.debug=nativeMethod(function(a)
    local t=a[1]
    local f=P.attr(t.cls,name(t))
    local skip=flag(t.cls,"skip") and t.cls or flag(f,"skip") and f
    if skip then raiseConstructed(P,H,G.SkipTest,P.attr(skip,"__unittest_skip_why__")) end
    prepare(t)
    method(t,"setUp")
    if t.asyncLoop then invoke(t,method,t,"asyncSetUp") end
    invoke(t,method,t,name(t))
    if t.asyncLoop then invoke(t,method,t,"asyncTearDown") end
    method(t,"tearDown")
    local q=P.attr(t,"_cleanups")
    while P.truth(q) do invoke(t,pop,q) end
    unprepare(t)
    return N
  end)
  R.need("python/mod/unittest/functions").install(P,G,H,bindOptions,caseMethods)
  R.need("python/mod/unittest-loader").install(P,G,H,bindOptions,loaderMethods,full)
  G.loader=P.import_module("unittest.loader",0)
  G.result=P.import_module("unittest.result",0)
  local registered=setmetatable({},{__mode="k"})
  G.registerResult=P.native(function(a,k)
    local result=bindOptions(a,k,"result",1).result
    registered[result]=true
    return N
  end)
  G.removeResult=P.native(function(a,k)
    local result=bindOptions(a,k,"result",1).result
    local present=registered[result]
    registered[result]=nil
    return present==true
  end)
  G.runner=P.import_module("unittest.runner",0)
  R.need("python/mod/unittest-runner").install(P,G,H,bindOptions,runnerMethods,{
    sys=sys, write=write, description=description, labels=labels, count=count,
  })

end
return M
